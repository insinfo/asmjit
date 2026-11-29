// Port of blend2d/opentype/otlayoutcontext_p.h (GSUB and GPOS processing
// contexts).
//
// Work buffers are typed views: `glyphData` holds glyph ids, `infoData`
// `BLGlyphInfo` records (2 words per glyph: cluster, reserved) and
// `placementData` `BLGlyphPlacement` records (4 ints per glyph); upstream's
// pointers are these views with index 0 (all views start at the beginning
// of their buffer).

import 'dart:typed_data';

import '../core/api.dart';
import '../core/glyphbuffer.dart';
import '../core/result.dart';

final Uint32List _emptyWords = Uint32List(0);
final Int32List _emptyInts = Int32List(0);

/// `DebugSink`.
final class DebugSink {
  BLDebugMessageSinkFunc? _sink;
  Object? _userData;

  void init(BLDebugMessageSinkFunc? sink, Object? userData) {
    _sink = sink;
    _userData = userData;
  }

  bool get enabled => _sink != null;

  /// `message(const BLString&)` - [s] is ASCII.
  void message(String s) {
    final Uint8List bytes = Uint8List.fromList(s.codeUnits);
    _sink!(bytes, bytes.length, _userData);
  }
}

/// `GSubContext::AllocMode`.
abstract final class GSubContextAllocMode {
  /// Allocated buffer replaces the current primary buffer (is flipped), the
  /// existing buffer would still be valid after the allocation. This mode is
  /// used by multiple substitution, which calculates the final buffer first;
  /// and then allocates the buffer and fills it with glyphs / infos.
  static const int kCurrent = 0;

  /// Allocated buffer doesn't replace the current buffer. When multiple
  /// requests to a separate buffer are made within a single GSUB lookup, the
  /// content of the previous buffer is copied to the new one (this is to
  /// handle outputs where multiple substitution grows the buffer beyond the
  /// initial estimate).
  static const int kSeparate = 1;
}

/// `GSubContext` - a context used for OpenType glyph substitution (GSUB)
/// processing.
///
/// Upstream's `_prepare_output_buffer` function pointer is the virtual
/// [prepareOutputBuffer].
abstract class GSubContext {
  // `_work_buffer`.

  /// `_work_buffer.glyph_data`.
  Uint32List glyphData = _emptyWords;

  /// `_work_buffer.info_data` (2 words per glyph).
  Uint32List infoData = _emptyWords;

  /// `_work_buffer.size`.
  int size = 0;

  /// `_work_buffer.capacity`.
  int capacity = 0;

  /// `_debug_sink`.
  final DebugSink debugSink = DebugSink();

  bool get isEmpty => size == 0;

  void truncate(int newSize) {
    assert(newSize <= size);
    size = newSize;
  }

  /// Used by a substitution that substitutes a single glyph or a sequence of
  /// glyphs with a longer sequence.
  BLResult prepareOutputBuffer(int size);

  /// Makes sure that there is at least `size` bytes in the work buffer.
  ///
  /// If the capacity of work buffer is sufficient, it's size is set to
  /// `size` and nothing else happens, however, if the capacity of work
  /// buffer is not sufficient, a new buffer is created and set as the work
  /// buffer. The caller must remember the views of the previous buffer
  /// before the call as the buffers will be flipped.
  BLResult ensureWorkBuffer(int size) {
    if (size > capacity) {
      final BLResult r = prepareOutputBuffer(size);
      if (r != BLResultCode.kSuccess) return r;
    }

    this.size = size;
    return BLResultCode.kSuccess;
  }
}

/// `GSubContextNested` - a nested GSUB context that is used to process
/// nested lookups.
///
/// There can only be a single nested context to avoid recursion.
final class GSubContextNested extends GSubContext {
  /// Maximum buffer size of a nested GSUB context.
  static const int kNestedStorageSize = 64;

  /// `_nested_buffers[2]` (`glyph_data` of each; allocated on first use).
  final List<Uint32List?> _nestedGlyphData = <Uint32List?>[null, null];

  /// `_nested_buffers[2]` (`info_data` of each; allocated on first use).
  final List<Uint32List?> _nestedInfoData = <Uint32List?>[null, null];

  /// The id of the next nested buffers, for flipping - every time flip
  /// happens `_next_nested_buffer_id` is XORed by 1.
  int nextNestedBufferId = 0;

  void init(BLGlyphBufferPrivateImpl gbd) {
    // Initialize GSubContext.
    debugSink.init(gbd.debugSink, gbd.debugSinkUserData);

    // Initialize GSubContextNested.
    nextNestedBufferId = 0;
  }

  void initNested(Uint32List glyphData, Uint32List infoData, int size) {
    this.glyphData = glyphData;
    this.infoData = infoData;
    this.size = size;
    capacity = size;
  }

  @override
  BLResult prepareOutputBuffer(int size) {
    if (size > kNestedStorageSize) {
      return blMakeError(BLResultCode.kErrorGlyphSubstitutionTooLarge);
    }

    final int id = nextNestedBufferId;
    glyphData = _nestedGlyphData[id] ??= Uint32List(kNestedStorageSize);
    infoData = _nestedInfoData[id] ??= Uint32List(kNestedStorageSize * 2);
    this.size = size;
    capacity = kNestedStorageSize;
    nextNestedBufferId ^= 1;

    return BLResultCode.kSuccess;
  }
}

/// `GSubContextPrimary` - a primary GSUB context that is used to process
/// top-level lookups.
final class GSubContextPrimary extends GSubContext {
  late BLGlyphBufferPrivateImpl _gbd;
  final GSubContextNested nested = GSubContextNested();

  void init(BLGlyphBufferPrivateImpl gbd) {
    // Initialize GSubContext.
    debugSink.init(gbd.debugSink, gbd.debugSinkUserData);

    glyphData = gbd.content;
    infoData = gbd.infoData;
    size = gbd.size;
    capacity = gbd.capacity[0];

    // Initialize GSubContextPrimary.
    _gbd = gbd;
    nested.init(gbd);
  }

  void done() {
    _gbd.size = size;
  }

  @override
  BLResult prepareOutputBuffer(int size) {
    final BLGlyphBufferPrivateImpl gbd = _gbd;

    final BLResult r = gbd.ensureBuffer(1, 0, size);
    if (r != BLResultCode.kSuccess) return r;

    final (Uint32List g, Uint32List i) = gbd.glyphDataPtrs(1);
    glyphData = g;
    infoData = i;
    this.size = size;
    capacity = gbd.capacity[1];
    gbd.flip();

    return BLResultCode.kSuccess;
  }
}

/// `GPosContext` - a context used for OpenType glyph positioning.
final class GPosContext {
  // `_work_buffer`.

  /// `_work_buffer.glyph_data`.
  Uint32List glyphData = _emptyWords;

  /// `_work_buffer.info_data` (2 words per glyph).
  Uint32List infoData = _emptyWords;

  /// `_work_buffer.placement_data` (4 ints per glyph).
  Int32List placementData = _emptyInts;

  /// `_work_buffer.size`.
  int size = 0;

  /// `_debug_sink`.
  final DebugSink debugSink = DebugSink();

  void init(BLGlyphBufferPrivateImpl gbd) {
    debugSink.init(gbd.debugSink, gbd.debugSinkUserData);

    glyphData = gbd.content;
    infoData = gbd.infoData;
    placementData = gbd.placementData ?? _emptyInts;
    size = gbd.size;
  }

  void done() {}

  bool get isEmpty => size == 0;
}
