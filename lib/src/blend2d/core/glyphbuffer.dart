// Port of blend2d/core/glyphbuffer.h, glyphbuffer_p.h and glyphbuffer.cpp.
//
// Storage: each of the two buffers of upstream (`buffer[2]`, capacity items
// of `BL_GLYPH_BUFFER_ANY_ITEM_SIZE` (16) bytes) is a `Uint32List` of
// `capacity * 4` words. Glyph (or UCS-4) content occupies words
// `[0, capacity)` and `BLGlyphInfo` records (cluster, reserved) the
// following `2 * capacity` words, exactly like upstream's byte layout.
// Placement data (`BLGlyphPlacement`, 4 ints per item) is an `Int32List`
// view of buffer 1. [BLGlyphBufferPrivateImpl.content],
// [BLGlyphBufferPrivateImpl.infoData] and
// [BLGlyphBufferPrivateImpl.placementData] are typed views of the current
// buffers (upstream's raw pointers into them).
//
// Text setters take the encoded text as bytes (UTF-16 / UTF-32 in host
// (little-endian) order, like upstream's `uint16_t*` / `uint32_t*`); the
// convenience setters accept Dart lists.

import 'dart:typed_data';

import '../support/intops.dart';
import '../unicode/unicode.dart';
import 'api.dart';
import 'result.dart';
import 'glyphrun.dart';

/// `BLDebugMessageSinkFunc`.
typedef BLDebugMessageSinkFunc = void Function(
    Uint8List message, int size, Object? userData);

/// `BLGlyphBufferFlags` (private).
abstract final class BLGlyphBufferFlags {
  static const int kGlyphAdvances = 0x00000001;
  static const int kBoundingBox = 0x00000002;
}

/// `BL_GLYPH_BUFFER_ANY_ITEM_SIZE`.
const int blGlyphBufferAnyItemSize = 16;

/// `BL_GLYPH_BUFFER_INITIAL_CAPACITY`.
const int blGlyphBufferInitialCapacity = 256;

final Uint32List _emptyWords = Uint32List(0);

/// `BLGlyphBufferPrivateImpl` (also `BLGlyphBufferImpl` and its
/// `BLGlyphRun`).
final class BLGlyphBufferPrivateImpl {
  /// The glyph run (`content`, `placement_data`, `size`, `flags` alias it).
  final BLGlyphRun glyphRun = BLGlyphRun();

  /// `info_data`.
  Uint32List infoData = _emptyWords;

  /// `buffer[2]`.
  final List<Uint32List?> buffer = <Uint32List?>[null, null];

  /// `capacity[2]`.
  final List<int> capacity = <int>[0, 0];

  BLDebugMessageSinkFunc? debugSink;
  Object? debugSinkUserData;

  final bool _isNone;

  BLGlyphBufferPrivateImpl._(this._isNone);

  /// `create()`.
  static BLGlyphBufferPrivateImpl create() {
    final BLGlyphBufferPrivateImpl d = BLGlyphBufferPrivateImpl._(false);
    d.glyphRun.glyphData = _emptyWords;
    d.glyphRun.placementData = null;
    d.glyphRun.size = 0;
    d.glyphRun.reserved = 0;
    d.glyphRun.placementType = BLGlyphPlacementType.kNone;
    d.glyphRun.glyphAdvance = 1;
    d.glyphRun.placementAdvance = 4;
    d.glyphRun.flags = 0;
    d.infoData = _emptyWords;
    return d;
  }

  /// `content` (glyph ids or UCS-4 text).
  Uint32List get content => glyphRun.glyphData ?? _emptyWords;

  set content(Uint32List value) => glyphRun.glyphData = value;

  /// `placement_data` (4 ints per glyph) or null.
  Int32List? get placementData => glyphRun.placementData as Int32List?;

  set placementData(Int32List? value) => glyphRun.placementData = value;

  int get size => glyphRun.size;

  set size(int value) => glyphRun.size = value;

  int get flags => glyphRun.flags;

  set flags(int value) => glyphRun.flags = value;

  void destroy() {
    resetBuffers();
  }

  void resetBuffers() {
    buffer[0] = null;
    buffer[1] = null;
  }

  void clear() {
    size = 0;
    glyphRun.placementType = BLGlyphPlacementType.kNone;
    glyphRun.flags = 0;
    placementData = null;
    getGlyphDataPtrs(0);
  }

  /// `ensure_buffer()`.
  BLResult ensureBuffer(int bufferId, int copySize, int minCapacity) {
    final int oldCapacity = capacity[bufferId];
    assert(copySize <= oldCapacity);

    if (minCapacity <= oldCapacity) return BLResultCode.kSuccess;

    int newCapacity = minCapacity;
    if (newCapacity < blGlyphBufferInitialCapacity) {
      newCapacity = blGlyphBufferInitialCapacity;
    } else if (newCapacity < blSizeMax - 256) {
      newCapacity = IntOps.alignUp(minCapacity, 64);
    }

    final Uint32List newData = Uint32List(newCapacity * 4);
    final Uint32List? oldData = buffer[bufferId];

    if (copySize != 0) {
      newData.setRange(0, copySize, oldData!);
      newData.setRange(
          newCapacity, newCapacity + copySize * 2, oldData, oldCapacity);
    }

    buffer[bufferId] = newData;
    capacity[bufferId] = newCapacity;

    if (bufferId == 0) getGlyphDataPtrs(0);

    return BLResultCode.kSuccess;
  }

  /// `ensure_placement()`.
  BLResult ensurePlacement() {
    final BLResult r = ensureBuffer(1, 0, size);
    if (r != BLResultCode.kSuccess) return r;
    placementData = buffer[1]!.buffer.asInt32List();
    return BLResultCode.kSuccess;
  }

  void flip() {
    final Uint32List? b = buffer[0];
    buffer[0] = buffer[1];
    buffer[1] = b;
    final int c = capacity[0];
    capacity[0] = capacity[1];
    capacity[1] = c;
  }

  /// `get_glyph_data_ptrs(buffer_id, &content, &info_data)` storing to
  /// [content] and [infoData].
  void getGlyphDataPtrs(int bufferId) {
    final (Uint32List g, Uint32List i) = glyphDataPtrs(bufferId);
    content = g;
    infoData = i;
  }

  /// `get_glyph_data_ptrs()` returning the views.
  (Uint32List, Uint32List) glyphDataPtrs(int bufferId) {
    final Uint32List? b = buffer[bufferId];
    if (b == null) return (_emptyWords, _emptyWords);
    final int cap = capacity[bufferId];
    return (
      Uint32List.sublistView(b, 0, cap),
      Uint32List.sublistView(b, cap, cap * 3)
    );
  }
}

/// `bl_copy_glyph_data()` (indexes are in glyphs).
void blCopyGlyphData(Uint32List glyphDst, Uint32List infoDst, int dstIndex,
    Uint32List glyphSrc, Uint32List infoSrc, int srcIndex, int n) {
  for (int i = 0; i < n; i++) {
    glyphDst[dstIndex + i] = glyphSrc[srcIndex + i];
    infoDst[(dstIndex + i) * 2] = infoSrc[(srcIndex + i) * 2];
    infoDst[(dstIndex + i) * 2 + 1] = infoSrc[(srcIndex + i) * 2 + 1];
  }
}

/// `bl_glyph_buffer_internal_impl_none`.
final BLGlyphBufferPrivateImpl _implNone = BLGlyphBufferPrivateImpl._(true)
  ..glyphRun.glyphData = null;

/// `BLGlyphBufferCore` / `BLGlyphBuffer`.
final class BLGlyphBuffer {
  BLGlyphBufferPrivateImpl impl;

  /// `bl_glyph_buffer_init()`.
  BLGlyphBuffer() : impl = _implNone;

  /// `bl_glyph_buffer_init_move()`.
  BLGlyphBuffer.move(BLGlyphBuffer other) : impl = other.impl {
    other.impl = _implNone;
  }

  bool get isEmpty => impl.glyphRun.isEmpty;
  int get size => impl.size;
  int get flags => impl.flags;
  Uint32List get content => impl.content;
  Uint32List get infoData => impl.infoData;
  Int32List? get placementData => impl.placementData;
  BLGlyphRun get glyphRun => impl.glyphRun;

  bool hasFlag(int flag) => (impl.flags & flag) != 0;
  bool get hasText => hasFlag(BLGlyphRunFlags.kUcs4Content);
  bool get hasGlyphs => !hasFlag(BLGlyphRunFlags.kUcs4Content);
  bool get hasInvalidChars => hasFlag(BLGlyphRunFlags.kInvalidText);
  bool get hasUndefinedChars => hasFlag(BLGlyphRunFlags.kUndefinedGlyphs);
  bool get hasInvalidFontData => hasFlag(BLGlyphRunFlags.kInvalidFontData);

  /// Cluster of the glyph at [index].
  int clusterAt(int index) => impl.infoData[index * 2];

  /// `bl_glyph_buffer_destroy()`.
  BLResult destroy() {
    final BLGlyphBufferPrivateImpl i = impl;
    impl = _implNone;
    if (!identical(i, _implNone)) i.destroy();
    return BLResultCode.kSuccess;
  }

  /// `bl_glyph_buffer_reset()`.
  BLResult reset() {
    final BLGlyphBufferPrivateImpl i = impl;
    impl = _implNone;
    if (!identical(i, _implNone)) i.destroy();
    return BLResultCode.kSuccess;
  }

  /// `bl_glyph_buffer_clear()`.
  BLResult clear() {
    if (impl.size == 0) return BLResultCode.kSuccess;
    impl.clear();
    return BLResultCode.kSuccess;
  }

  BLGlyphBufferPrivateImpl _ensureData() {
    if (!impl._isNone) return impl;
    impl = BLGlyphBufferPrivateImpl.create();
    return impl;
  }

  /// `bl_glyph_buffer_set_text()` - [textData] holds the encoded text
  /// starting at [offset]; [size] is in code units (`blSizeMax` means null
  /// terminated, like upstream's `SIZE_MAX`).
  BLResult setText(Uint8List textData, int offset, int size, int encoding) {
    if (encoding < 0 || encoding > BLTextEncoding.kMaxValue) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    final BLGlyphBufferPrivateImpl d = _ensureData();
    BLResult r;

    switch (encoding) {
      case BLTextEncoding.kLatin1:
        if (size == blSizeMax) size = _strlen8(textData, offset);
        r = d.ensureBuffer(0, 0, size);
        if (r != BLResultCode.kSuccess) return r;
        return _setLatin1Text(d, textData, offset, size);

      case BLTextEncoding.kUtf8:
        if (size == blSizeMax) size = _strlen8(textData, offset);
        r = d.ensureBuffer(0, 0, size);
        if (r != BLResultCode.kSuccess) return r;
        return _setUnicodeText(d, Utf8Reader(textData, offset, size), offset);

      case BLTextEncoding.kUtf16:
        if (size == blSizeMax) size = _strlen16(textData, offset);
        r = d.ensureBuffer(0, 0, size);
        if (r != BLResultCode.kSuccess) return r;
        return _setUnicodeText(
            d, Utf16Reader(textData, offset, size * 2), offset);

      case BLTextEncoding.kUtf32:
        if (size == blSizeMax) size = _strlen32(textData, offset);
        r = d.ensureBuffer(0, 0, size);
        if (r != BLResultCode.kSuccess) return r;
        return _setUnicodeText(
            d, Utf32Reader(textData, offset, size * 4), offset);

      default:
        return blMakeError(BLResultCode.kErrorInvalidValue);
    }
  }

  /// `set_latin1_text()`.
  BLResult setLatin1Text(Uint8List text, [int size = blSizeMax]) =>
      setText(text, 0, size, BLTextEncoding.kLatin1);

  /// `set_utf8_text()` (bytes or a Dart string, which is UTF-8 encoded).
  BLResult setUtf8Text(Object text, [int size = blSizeMax]) {
    final Uint8List b = text is String
        ? Uint8List.fromList(_utf8Encode(text))
        : text as Uint8List;
    return setText(b, 0, size == blSizeMax && text is String ? b.length : size,
        BLTextEncoding.kUtf8);
  }

  /// `set_utf16_text()`.
  BLResult setUtf16Text(Uint16List text, [int size = blSizeMax]) => setText(
      text.buffer.asUint8List(text.offsetInBytes, text.lengthInBytes),
      0,
      size == blSizeMax ? text.length : size,
      BLTextEncoding.kUtf16);

  /// `set_utf32_text()`.
  BLResult setUtf32Text(Uint32List text, [int size = blSizeMax]) => setText(
      text.buffer.asUint8List(text.offsetInBytes, text.lengthInBytes),
      0,
      size == blSizeMax ? text.length : size,
      BLTextEncoding.kUtf32);

  /// `bl_glyph_buffer_set_glyphs()`.
  ///
  /// Upstream reads the `uint32_t` input with a 2-byte advance
  /// (`intptr_t(sizeof(uint16_t))`), i.e. it combines halves of adjacent
  /// glyph ids; the port reads one id per `uint32_t` (see
  /// tool/upstream_blend2d/font_dump.cpp, `proof set_glyphs`).
  BLResult setGlyphs(Uint32List glyphData, [int? size]) {
    final int n = size ?? glyphData.length;
    if (n > 0xFFFFFFFF) return blMakeError(BLResultCode.kErrorDataTooLarge);

    final BLGlyphBufferPrivateImpl d = _ensureData();
    final BLResult r = d.ensureBuffer(0, 0, n);
    if (r != BLResultCode.kSuccess) return r;

    return _setGlyphIds(d, (int i) => glyphData[i], n);
  }

  /// `bl_glyph_buffer_set_glyphs_from_struct()` - [glyphData] holds the
  /// structs as bytes; [glyphIdSize] is 2 or 4 and [glyphIdAdvance] the
  /// struct size in bytes.
  BLResult setGlyphsFromStruct(
      Uint8List glyphData, int size, int glyphIdSize, int glyphIdAdvance) {
    if (glyphIdSize != 2 && glyphIdSize != 4) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    if (size > 0xFFFFFFFF) return blMakeError(BLResultCode.kErrorDataTooLarge);

    final BLGlyphBufferPrivateImpl d = _ensureData();
    final BLResult r = d.ensureBuffer(0, 0, size);
    if (r != BLResultCode.kSuccess) return r;

    final ByteData bd = ByteData.sublistView(glyphData);
    if (glyphIdSize == 2) {
      return _setGlyphIds(
          d, (int i) => bd.getUint16(i * glyphIdAdvance, Endian.little), size);
    } else {
      return _setGlyphIds(
          d, (int i) => bd.getUint32(i * glyphIdAdvance, Endian.little), size);
    }
  }

  /// `bl_glyph_buffer_set_debug_sink()`.
  BLResult setDebugSink(BLDebugMessageSinkFunc? sink, [Object? userData]) {
    if (sink == null) return resetDebugSink();
    final BLGlyphBufferPrivateImpl d = _ensureData();
    d.debugSink = sink;
    d.debugSinkUserData = userData;
    return BLResultCode.kSuccess;
  }

  /// `bl_glyph_buffer_reset_debug_sink()`.
  BLResult resetDebugSink() {
    if (impl.debugSink == null) return BLResultCode.kSuccess;
    final BLGlyphBufferPrivateImpl d = _ensureData();
    d.debugSink = null;
    d.debugSinkUserData = null;
    return BLResultCode.kSuccess;
  }
}

/// `bl_glyph_buffer_get_impl()`.
BLGlyphBufferPrivateImpl blGlyphBufferGetImpl(BLGlyphBuffer self) => self.impl;

BLResult _setGlyphIds(
    BLGlyphBufferPrivateImpl d, int Function(int i) src, int size) {
  final Uint32List glyphData = d.content;
  final Uint32List infoData = d.infoData;

  for (int i = 0; i < size; i++) {
    glyphData[i] = src(i) & 0xFFFFFFFF;
    infoData[i * 2] = i;
    infoData[i * 2 + 1] = 0;
  }

  d.size = size;
  d.flags = 0;
  return BLResultCode.kSuccess;
}

BLResult _setLatin1Text(
    BLGlyphBufferPrivateImpl d, Uint8List src, int offset, int size) {
  final Uint32List textData = d.content;
  final Uint32List infoData = d.infoData;

  for (int i = 0; i < size; i++) {
    textData[i] = src[offset + i];
    infoData[i * 2] = i;
    infoData[i * 2 + 1] = 0;
  }

  d.size = size;
  d.flags = 0;

  if (d.size != 0) d.flags |= BLGlyphRunFlags.kUcs4Content;

  return BLResultCode.kSuccess;
}

int _nativeIndex(UnicodeReader reader, int start) => switch (reader) {
      Utf8Reader r => r.nativeIndex(start),
      Utf16Reader r => r.nativeIndex(start),
      Utf32Reader r => r.nativeIndex(start),
      _ => throw StateError('unknown reader'),
    };

BLResult _setUnicodeText(
    BLGlyphBufferPrivateImpl d, UnicodeReader reader, int start) {
  final Uint32List textData = d.content;
  final Uint32List infoData = d.infoData;
  int n = 0;

  while (reader.hasNext) {
    final int cluster = _nativeIndex(reader, start) & 0xFFFFFFFF;
    final BLResult result = reader.next();

    textData[n] = reader.uc;
    infoData[n * 2] = cluster;
    infoData[n * 2 + 1] = 0;
    n++;

    if (result == BLResultCode.kSuccess) continue;

    textData[n - 1] = CharCode.kCharReplacement;
    d.flags |= BLGlyphRunFlags.kInvalidText;
    reader.skipOneUnit();
  }

  d.size = n;
  // Upstream resets the flags here (dropping BL_GLYPH_RUN_FLAG_INVALID_TEXT
  // set above); kept as is.
  d.flags = 0;

  if (d.size != 0) d.flags |= BLGlyphRunFlags.kUcs4Content;

  return BLResultCode.kSuccess;
}

int _strlen8(Uint8List data, int offset) {
  int i = offset;
  while (i < data.length && data[i] != 0) {
    i++;
  }
  return i - offset;
}

int _strlen16(Uint8List data, int offset) {
  int i = offset;
  while (i + 1 < data.length && (data[i] | data[i + 1]) != 0) {
    i += 2;
  }
  return (i - offset) >> 1;
}

int _strlen32(Uint8List data, int offset) {
  int i = offset;
  while (i + 3 < data.length &&
      (data[i] | data[i + 1] | data[i + 2] | data[i + 3]) != 0) {
    i += 4;
  }
  return (i - offset) >> 2;
}

List<int> _utf8Encode(String s) {
  final List<int> out = <int>[];
  final Runes runes = s.runes;
  for (final int c in runes) {
    if (c < 0x80) {
      out.add(c);
    } else if (c < 0x800) {
      out
        ..add(0xC0 | (c >> 6))
        ..add(0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
      out
        ..add(0xE0 | (c >> 12))
        ..add(0x80 | ((c >> 6) & 0x3F))
        ..add(0x80 | (c & 0x3F));
    } else {
      out
        ..add(0xF0 | (c >> 18))
        ..add(0x80 | ((c >> 12) & 0x3F))
        ..add(0x80 | ((c >> 6) & 0x3F))
        ..add(0x80 | (c & 0x3F));
    }
  }
  return out;
}
