// Port of blend2d/core/pixelconverter.h, pixelconverter_p.h and
// pixelconverter.cpp (`BLPixelConverter`).
//
// Pixel data is addressed as a `Uint8List` plus a byte index (upstream's
// `uint8_t*`), strides are in bytes and may be negative.
//
// Converter selection follows upstream builds without SSE2/SSSE3/AVX2
// (`BL_BUILD_OPT_*` undefined, e.g. upstream's AArch64 builds): only the
// generic converters exist. tool/upstream_blend2d/pixels_dump.cpp shows
// that upstream's x86_64 builds, which select SSE2/SSSE3/AVX2 converters
// for many pairs, compute different pixels for 225 (dst, src) format pairs
// even with valid inputs. Verified causes (running both builds):
//
// - Generic path: `bl_pixel_converter_init_foreign_from_8888()` ignores
//   whether the 32-bit source is premultiplied, and
//   `bl_pixel_converter_init_8888_from_foreign()` ignores whether the
//   destination is: e.g. ABGR32 <- ARGB32 (both unpremultiplied) gives
//   0x80204080 for 0x80402010 (the source is unpremultiplied again) and
//   ARGB32 <- ABGR32 premultiplies (0x80081020); x86 shuffles (0x80102040).
//   Undefined bits of XRGB-like destinations are 0 (or the source alpha)
//   in the generic path and 0xFF on x86.
// - x86 path: the SSSE3/AVX2 "shuffle + premultiply" converter used for
//   XRGB32 <- ABGR32-like conversions takes `di.shifts[3]` (0, the
//   destination has no alpha) as the alpha position and uses the blue byte
//   as alpha (0x00040840 for 0x80402010; the generic path gives the
//   correct RGB 0x081020).
// - Invalid premultiplied input (component > alpha): the scalar unpremultiply
//   lets the result overflow into the neighbor component, SIMD saturates.
//
// The port reproduces the generic path exactly (test data comes from an
// arm64 build) and keeps these behaviours.
//
// `BLPixelConverterCore::data[80]` is a union of per-converter structs
// upstream; the Dart class keeps one field per member of those structs.
//
// Deviations (upstream bugs, proven by running upstream):
//
// - `bl_pixel_converter_init_multi_step_internal()` initializes
//   `ctx->first` twice (the second call should initialize `ctx->second`), so
//   upstream multi-step converters (foreign <- foreign, e.g. RGB24 <- RGB565)
//   call the zeroed `second` converter and crash (pixels_dump.cpp, section
//   `multi_step_bug`). The port initializes `second` with `di <-
//   intermediate`.
// - `bl_pixel_converter_init_indexed()` converts the palette with an
//   uninitialized `BLPixelConverterCore pal_cvt;`, and
//   `bl_pixel_converter_init_foreign_from_8888()` doesn't set `fill_mask`,
//   which `bl_convert_xrgb_any_from_xrgb32` ORs into every pixel: RGB-only
//   palettes converted to foreign formats without alpha get stack garbage in
//   their pixels upstream. The port behaves as a zero-initialized
//   `pal_cvt` (fill mask 0).
//
// Indexed source formats read `1 << depth` palette entries (upstream reads
// them unchecked; the Dart palette must have that many entries).

import 'dart:typed_data';

import 'api.dart';
import 'format.dart';
import 'geometry.dart';
import 'result.dart';
import '../tables/tables.dart';

/// `BLPixelConverterFunc`.
typedef BLPixelConverterFunc = BLResult Function(
    BLPixelConverterCore self,
    Uint8List dstData,
    int dstIndex,
    int dstStride,
    Uint8List srcData,
    int srcIndex,
    int srcStride,
    int w,
    int h,
    BLPixelConverterOptions? options);

/// `BLPixelConverterCreateFlags`.
abstract final class BLPixelConverterCreateFlags {
  static const int kNoFlags = 0;

  /// Specifies that the source palette in `BLFormatInfo` doesn't have to be
  /// copied by the converter (it must outlive the converter).
  static const int kDontCopyPalette = 0x00000001;

  /// Specifies that the source palette can be altered by the converter.
  static const int kAlterablePalette = 0x00000002;

  /// Disables multi-step conversions.
  static const int kNoMultiStep = 0x00000004;
}

/// `BLPixelConverterInternalFlags`.
abstract final class BLPixelConverterInternalFlags {
  static const int kInitialized = 0x01;
  static const int kOptimized = 0x02;
  static const int kRawCopy = 0x04;
  static const int kMultiStep = 0x40;
  static const int kDynamicData = 0x80;
}

/// `BLPixelConverterOptions`.
final class BLPixelConverterOptions {
  /// Origin used by converters that dither (none at the moment).
  final BLPointI origin;

  /// Number of bytes to fill with zeros after each converted scanline.
  int gap;

  BLPixelConverterOptions({BLPointI? origin, this.gap = 0})
      : origin = origin ?? BLPointI();

  BLPixelConverterOptions clone() =>
      BLPixelConverterOptions(origin: origin.copy(), gap: gap);
}

/// `bl_pixel_converter_default_options`.
final BLPixelConverterOptions blPixelConverterDefaultOptions =
    BLPixelConverterOptions();

/// `BL_PIXEL_CONVERTER_MULTISTEP_BUFFER_SIZE`.
const int blPixelConverterMultiStepBufferSize = 2048 + 1024;

/// Shared reference count of dynamic converter data (`size_t* ref_count`).
final class _RefCount {
  int value = 1;
}

/// `BLPixelConverterMultiStepContext`.
final class BLPixelConverterMultiStepContext {
  final _RefCount _refCount = _RefCount();
  final BLPixelConverterCore first = BLPixelConverterCore._zero();
  final BLPixelConverterCore second = BLPixelConverterCore._zero();

  /// The intermediate buffer (upstream uses a stack buffer per call).
  final Uint8List intermediate = Uint8List(blPixelConverterMultiStepBufferSize);

  int get refCount => _refCount.value;
}

/// `BLPixelConverterCore` (with the members of `BLPixelConverterData`).
class BLPixelConverterCore {
  /// `convert_func`.
  BLPixelConverterFunc convertFunc = _blConvertFuncNotInitialized;

  /// `internal_flags`.
  int internalFlags = 0;

  // MemCopyData / X8FromRgb32Data.
  int bytesPerPixel = 0;
  int alphaShift = 0;

  // MemCopyData / Rgb32FromX8Data / ShufbData / PremultiplyData / ...
  int fillMask = 0;
  int zeroMask = 0;

  // IndexedData.
  int alphaMask = 0;

  /// `embedded.table8[64]`.
  final Uint8List embeddedTable = Uint8List(64);

  /// `dynamic.table` - a palette table not embedded in the converter.
  Uint8List? dynamicTable;

  /// `dynamic.table32` view used by `bl_convert_a8_from_indexed8_pal32`.
  Uint32List? dynamicTable32;

  // NativeFromForeign / ForeignFromNative / ShufbData.
  final Uint32List shufbPredicate = Uint32List(4);
  final Uint8List shifts = Uint8List(4);
  final Uint32List masks = Uint32List(4);
  final Uint32List scale = Uint32List(4);

  // MultiStepData.
  int dstBytesPerPixel = 0;
  int srcBytesPerPixel = 0;
  int intermediateBytesPerPixel = 0;
  int intermediatePixelCount = 0;
  BLPixelConverterMultiStepContext? ctx;

  /// `ref_count` of the dynamic data (indexed palette or multi-step ctx).
  _RefCount? _refCount;

  BLPixelConverterCore._zero();

  /// `bl_pixel_converter_init()`.
  BLPixelConverterCore() {
    blPixelConverterInit(this);
  }

  /// `memcpy(self, other, sizeof(BLPixelConverterCore))`.
  void _copyFrom(BLPixelConverterCore other) {
    convertFunc = other.convertFunc;
    internalFlags = other.internalFlags;
    bytesPerPixel = other.bytesPerPixel;
    alphaShift = other.alphaShift;
    fillMask = other.fillMask;
    zeroMask = other.zeroMask;
    alphaMask = other.alphaMask;
    embeddedTable.setAll(0, other.embeddedTable);
    dynamicTable = other.dynamicTable;
    dynamicTable32 = other.dynamicTable32;
    shufbPredicate.setAll(0, other.shufbPredicate);
    shifts.setAll(0, other.shifts);
    masks.setAll(0, other.masks);
    scale.setAll(0, other.scale);
    dstBytesPerPixel = other.dstBytesPerPixel;
    srcBytesPerPixel = other.srcBytesPerPixel;
    intermediateBytesPerPixel = other.intermediateBytesPerPixel;
    intermediatePixelCount = other.intermediatePixelCount;
    ctx = other.ctx;
    _refCount = other._refCount;
  }

  /// `memset(self, 0, sizeof(BLPixelConverterCore))`.
  void _zero() {
    convertFunc = _blConvertFuncNotInitialized;
    internalFlags = 0;
    bytesPerPixel = 0;
    alphaShift = 0;
    fillMask = 0;
    zeroMask = 0;
    alphaMask = 0;
    embeddedTable.fillRange(0, 64, 0);
    dynamicTable = null;
    dynamicTable32 = null;
    shufbPredicate.fillRange(0, 4, 0);
    shifts.fillRange(0, 4, 0);
    masks.fillRange(0, 4, 0);
    scale.fillRange(0, 4, 0);
    dstBytesPerPixel = 0;
    srcBytesPerPixel = 0;
    intermediateBytesPerPixel = 0;
    intermediatePixelCount = 0;
    ctx = null;
    _refCount = null;
  }

  /// Reference count of the dynamic data (0 if there is none).
  int get dynamicDataRefCount => _refCount?.value ?? 0;
}

/// `BLPixelConverter` - the C++ wrapper.
final class BLPixelConverter extends BLPixelConverterCore {
  BLPixelConverter() : super();

  /// `BLPixelConverter(const BLPixelConverter&)` (weak copy).
  BLPixelConverter.from(BLPixelConverterCore other) : super._zero() {
    blPixelConverterInitWeak(this, other);
  }

  /// `is_initialized()`.
  bool get isInitialized => internalFlags != 0;

  /// `reset()`.
  BLResult reset() => blPixelConverterReset(this);

  /// `destroy` (`~BLPixelConverter()`).
  BLResult destroy() => blPixelConverterDestroy(this);

  /// `assign(other)`.
  BLResult assign(BLPixelConverterCore other) =>
      blPixelConverterAssign(this, other);

  /// `create(dst_info, src_info, create_flags)`.
  BLResult create(BLFormatInfo dstInfo, BLFormatInfo srcInfo,
          [int createFlags = BLPixelConverterCreateFlags.kNoFlags]) =>
      blPixelConverterCreate(this, dstInfo, srcInfo, createFlags);

  /// `convert_span(dst_data, src_data, w, options)`.
  BLResult convertSpan(Uint8List dstData, int dstIndex, Uint8List srcData,
          int srcIndex, int w, [BLPixelConverterOptions? options]) =>
      convertFunc(
          this, dstData, dstIndex, 0, srcData, srcIndex, 0, w, 1, options);

  /// `convert_rect(dst_data, dst_stride, src_data, src_stride, w, h,
  /// options)`.
  BLResult convertRect(Uint8List dstData, int dstIndex, int dstStride,
          Uint8List srcData, int srcIndex, int srcStride, int w, int h,
          [BLPixelConverterOptions? options]) =>
      convertFunc(this, dstData, dstIndex, dstStride, srcData, srcIndex,
          srcStride, w, h, options);
}

// bl::PixelConverter - Tables
// ===========================

/// `bl_pixel_converter_native32_from_foreign_shift_table`.
const List<int> _native32FromForeignShiftTable = <int>[16, 8, 8, 24];

// bl::PixelConverter - Uninitialized
// ==================================

BLResult _blConvertFuncNotInitialized(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        BLPixelConverterOptions? options) =>
    blMakeError(BLResultCode.kErrorNotInitialized);

// bl::PixelConverter - Utilities
// ==============================

bool _isIndexedDepth(int depth) =>
    depth == 1 || depth == 2 || depth == 4 || depth == 8;

bool _paletteFormatFromFormatFlags(BLFormatInfo fi, int flags) {
  // `fi` is now ARGB32 (non-premultiplied).
  fi.assign(blFormatInfo[BLFormat.kPRGB32]);
  fi.clearFlags(BLFormatFlags.kPremultiplied);

  switch (flags & BLFormatFlags.kRGBA) {
    case BLFormatFlags.kAlpha:
      return true;

    case BLFormatFlags.kRGB:
      fi.clearFlags(BLFormatFlags.kAlpha);
      fi.sizes[3] = 0;
      fi.shifts[3] = 0;
      return true;

    case BLFormatFlags.kRGBA:
      fi.addFlags(flags & BLFormatFlags.kPremultiplied);
      return true;

    default:
      return false;
  }
}

// bl::PixelConverter - Memory Management
// ======================================

void _zeroInitialize(BLPixelConverterCore self) => self._zero();

void _addRef(BLPixelConverterCore self) {
  if ((self.internalFlags & BLPixelConverterInternalFlags.kDynamicData) == 0) {
    return;
  }
  self._refCount!.value++;
}

void _release(BLPixelConverterCore self) {
  final int flags = self.internalFlags;
  if ((flags & BLPixelConverterInternalFlags.kDynamicData) == 0) return;

  final _RefCount rc = self._refCount!;
  if (rc.value-- == 1) {
    if ((flags & BLPixelConverterInternalFlags.kMultiStep) != 0) {
      final BLPixelConverterMultiStepContext ctx = self.ctx!;
      blPixelConverterReset(ctx.first);
      blPixelConverterReset(ctx.second);
    }
    // free(data_ptr) - garbage collected.
  }
}

void _copyRef(BLPixelConverterCore self, BLPixelConverterCore other) {
  self._copyFrom(other);
  _addRef(self);
}

// bl::PixelConverter - Init & Destroy
// ===================================

/// `bl_pixel_converter_init()`.
BLResult blPixelConverterInit(BLPixelConverterCore self) {
  _zeroInitialize(self);
  return BLResultCode.kSuccess;
}

/// `bl_pixel_converter_init_weak()`.
BLResult blPixelConverterInitWeak(
    BLPixelConverterCore self, BLPixelConverterCore other) {
  _copyRef(self, other);
  return BLResultCode.kSuccess;
}

/// `bl_pixel_converter_destroy()`. Upstream sets `convert_func` to null; the
/// port uses the "not initialized" function instead.
BLResult blPixelConverterDestroy(BLPixelConverterCore self) {
  _release(self);
  self.convertFunc = _blConvertFuncNotInitialized;
  return BLResultCode.kSuccess;
}

/// `bl_pixel_converter_reset()`.
BLResult blPixelConverterReset(BLPixelConverterCore self) {
  _release(self);
  _zeroInitialize(self);
  return BLResultCode.kSuccess;
}

/// `bl_pixel_converter_assign()`.
BLResult blPixelConverterAssign(
    BLPixelConverterCore self, BLPixelConverterCore other) {
  if (identical(self, other)) return BLResultCode.kSuccess;
  _release(self);
  _copyRef(self, other);
  return BLResultCode.kSuccess;
}

/// `bl_pixel_converter_create()`.
BLResult blPixelConverterCreate(BLPixelConverterCore self, BLFormatInfo dstInfo,
    BLFormatInfo srcInfo, int createFlags) {
  final BLFormatInfo di = dstInfo.clone();
  final BLFormatInfo si = srcInfo.clone();

  BLResult r = di.sanitize();
  if (r != BLResultCode.kSuccess) return r;
  r = si.sanitize();
  if (r != BLResultCode.kSuccess) return r;

  // Always create a new one and then swap it if the initialization succeeded.
  final BLPixelConverterCore pc = BLPixelConverterCore._zero();
  r = blPixelConverterInitInternal(pc, di, si, createFlags);
  if (r != BLResultCode.kSuccess) return r;

  _release(self);
  self._copyFrom(pc);
  return BLResultCode.kSuccess;
}

/// `bl_pixel_converter_convert()`.
BLResult blPixelConverterConvert(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        [BLPixelConverterOptions? options]) =>
    self.convertFunc(self, dstData, dstIndex, dstStride, srcData, srcIndex,
        srcStride, w, h, options);

// bl::PixelConverter - Chunked Execution
// ======================================
//
// Upstream's converters are C++ templates instantiated per `PixelAccess`
// (pixel size and byte order), each a tight loop over `uint8_t*` rows. The
// port runs every converter (except the raw copy) through
// `_convertChunked()`: each row is processed in chunks of at most
// `_kChunkSize` pixels that are copied into a source scratch buffer, converted
// by a kernel into a destination scratch buffer and copied to the
// destination. The scratch buffers are concrete typed lists, so the
// per-pixel loads and stores of the kernels compile to plain memory accesses
// whatever `Uint8List` implementation the caller passes (views, external
// data), and kernels are specialized per pixel size and byte order (the
// `@pragma('vm:prefer-inline')` impls are called with constant arguments).
//
// The results are the same as upstream's pixel-by-pixel loops, including
// in-place conversions: when the source and destination share a buffer
// without having the same layout (same start, stride and pixel size), the
// chunk is reduced to what upstream reads before storing (one pixel, or one
// source byte of an indexed format), so every read sees the same data as
// upstream's sequential loop.

/// `_convertChunked()` kernel: converts `n` pixels from `_chunkSrc` to
/// `_chunkDst`.
typedef _ChunkKernel = void Function(BLPixelConverterCore self, int n);

/// Maximum number of pixels converted per kernel call.
const int _kChunkSize = 1024;

final Uint8List _chunkSrc = Uint8List(_kChunkSize * 4);
final Uint8List _chunkDst = Uint8List(_kChunkSize * 4);
final ByteData _chunkDstBD = ByteData.view(_chunkDst.buffer);
final Uint16List _chunkSrc16 = Uint16List.view(_chunkSrc.buffer);
final Uint32List _chunkSrc32 = Uint32List.view(_chunkSrc.buffer);
final Uint16List _chunkDst16 = Uint16List.view(_chunkDst.buffer);
final Uint32List _chunkDst32 = Uint32List.view(_chunkDst.buffer);

/// Copy of the palette table of indexed converters (256 entries of up to 4
/// bytes).
final Uint8List _chunkTable = Uint8List(256 * 4);
final ByteData _chunkTableBD = ByteData.view(_chunkTable.buffer);
final Uint32List _chunkTable32 = Uint32List.view(_chunkTable.buffer);

/// Converts a `w x h` rect with [kernel]; [dstBpp] is the destination pixel
/// size in bytes and [srcDepth] the source depth in bits. [table] (with
/// [tableSize] bytes) is copied to `_chunkTable` first.
BLResult _convertChunked(
    BLPixelConverterCore self,
    Uint8List dstData,
    int dstIndex,
    int dstStride,
    Uint8List srcData,
    int srcIndex,
    int srcStride,
    int w,
    int h,
    BLPixelConverterOptions? options,
    int dstBpp,
    int srcDepth,
    _ChunkKernel kernel,
    [Uint8List? table,
    int tableSize = 0]) {
  options ??= blPixelConverterDefaultOptions;
  final int gap = options.gap;

  if (table != null) {
    _chunkTable.setRange(0, tableSize, table);
  }

  int chunkSize = _kChunkSize;
  if (dstData.buffer == srcData.buffer &&
      (dstData.offsetInBytes + dstIndex != srcData.offsetInBytes + srcIndex ||
          dstStride != srcStride ||
          dstBpp * 8 != srcDepth)) {
    chunkSize = srcDepth >= 8 ? 1 : 8 ~/ srcDepth;
  }

  final Uint8List chunkSrc = _chunkSrc;
  final Uint8List chunkDst = _chunkDst;

  for (int y = h; y != 0; y--) {
    int d = dstIndex;
    int s = srcIndex;
    int i = w;

    while (i != 0) {
      final int n = i < chunkSize ? i : chunkSize;
      final int srcBytes = (n * srcDepth + 7) >> 3;
      final int dstBytes = n * dstBpp;

      chunkSrc.setRange(0, srcBytes, srcData, s);
      kernel(self, n);
      dstData.setRange(d, d + dstBytes, chunkDst);

      d += dstBytes;
      s += srcBytes;
      i -= n;
    }

    if (gap != 0) {
      dstData.fillRange(d, d + gap, 0);
    }

    dstIndex += dstStride;
    srcIndex += srcStride;
  }

  return BLResultCode.kSuccess;
}

// bl::PixelConverter - Pixel Access
// =================================

/// `BLPixelAccess{8,16,24,32}<ByteOrder>::fetch*()` (`size` in bytes, [be]
/// selects the swapped/big endian byte order) - [size] and [be] must be
/// constants so the switch folds.
@pragma('vm:prefer-inline')
int _fetch(Uint8List d, ByteData bd, int i, int size, bool be) {
  switch (size) {
    case 1:
      return d[i];
    case 2:
      return bd.getUint16(i, be ? Endian.big : Endian.little);
    case 3:
      return be
          ? (d[i] << 16) | (d[i + 1] << 8) | d[i + 2]
          : d[i] | (d[i + 1] << 8) | (d[i + 2] << 16);
    default:
      return bd.getUint32(i, be ? Endian.big : Endian.little);
  }
}

/// `BLPixelAccess{8,16,24,32}<ByteOrder>::store*()`.
@pragma('vm:prefer-inline')
void _store(Uint8List d, ByteData bd, int i, int v, int size, bool be) {
  switch (size) {
    case 1:
      d[i] = v;
    case 2:
      bd.setUint16(i, v & 0xFFFF, be ? Endian.big : Endian.little);
    case 3:
      if (be) {
        d[i] = v >> 16;
        d[i + 1] = v >> 8;
        d[i + 2] = v;
      } else {
        d[i] = v;
        d[i + 1] = v >> 8;
        d[i + 2] = v >> 16;
      }
    default:
      bd.setUint32(i, v & 0xFFFFFFFF, be ? Endian.big : Endian.little);
  }
}

/// Pixel [i] of a chunk buffer ([s8], [s16] and [s32] views of it) with
/// `BLPixelAccess{8,16,24,32}<ByteOrder>::fetch*()` semantics - [size] and
/// [be] must be constants.
@pragma('vm:prefer-inline')
int _fetchPx(
    Uint8List s8, Uint16List s16, Uint32List s32, int i, int size, bool be) {
  switch (size) {
    case 1:
      return s8[i];
    case 2:
      final int v = s16[i];
      return be ? ((v & 0xFF) << 8) | (v >> 8) : v;
    case 3:
      final int j = i * 3;
      return be
          ? (s8[j] << 16) | (s8[j + 1] << 8) | s8[j + 2]
          : s8[j] | (s8[j + 1] << 8) | (s8[j + 2] << 16);
    default:
      final int v = s32[i];
      return be ? _bswap32(v) : v;
  }
}

/// Stores pixel [i] of a chunk buffer with
/// `BLPixelAccess{8,16,24,32}<ByteOrder>::store*()` semantics.
@pragma('vm:prefer-inline')
void _storePx(Uint8List d8, Uint16List d16, Uint32List d32, int i, int v,
    int size, bool be) {
  switch (size) {
    case 1:
      d8[i] = v;
    case 2:
      d16[i] = be ? ((v & 0xFF) << 8) | ((v >> 8) & 0xFF) : v & 0xFFFF;
    case 3:
      final int j = i * 3;
      if (be) {
        d8[j] = v >> 16;
        d8[j + 1] = v >> 8;
        d8[j + 2] = v;
      } else {
        d8[j] = v;
        d8[j + 1] = v >> 8;
        d8[j + 2] = v >> 16;
      }
    default:
      d32[i] = be ? _bswap32(v & 0xFFFFFFFF) : v & 0xFFFFFFFF;
  }
}

@pragma('vm:prefer-inline')
int _bswap32(int v) =>
    ((v & 0xFF) << 24) |
    ((v & 0xFF00) << 8) |
    ((v >> 8) & 0xFF00) |
    ((v >> 24) & 0xFF);

// bl::PixelConverter - Copy
// =========================

/// `bl_convert_copy`.
BLResult blConvertCopy(
    BLPixelConverterCore self,
    Uint8List dstData,
    int dstIndex,
    int dstStride,
    Uint8List srcData,
    int srcIndex,
    int srcStride,
    int w,
    int h,
    BLPixelConverterOptions? options) {
  options ??= blPixelConverterDefaultOptions;

  final int bytesPerPixel = self.bytesPerPixel;
  final int byteWidth = w * bytesPerPixel;

  final int gap = options.gap;

  for (int y = h; y != 0; y--) {
    // The source and destination may be the same buffer (in-place convert):
    // the rows never partially overlap, so a forward copy is exact.
    dstData.setRange(dstIndex, dstIndex + byteWidth, srcData, srcIndex);
    if (gap != 0) {
      dstData.fillRange(dstIndex + byteWidth, dstIndex + byteWidth + gap, 0);
    }
    dstIndex += dstStride;
    srcIndex += srcStride;
  }

  return BLResultCode.kSuccess;
}

// bl::PixelConverter - Copy|Or
// ============================

/// `bl_convert_copy_or_8888`.
BLResult blConvertCopyOr8888(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        BLPixelConverterOptions? options) =>
    _convertChunked(self, dstData, dstIndex, dstStride, srcData, srcIndex,
        srcStride, w, h, options, 4, 32, _copyOr8888Kernel);

void _copyOr8888Kernel(BLPixelConverterCore self, int n) {
  final Uint32List src = _chunkSrc32;
  final Uint32List dst = _chunkDst32;
  final int fillMask = self.fillMask;

  int i = 0;
  for (; i + 4 <= n; i += 4) {
    dst[i] = src[i] | fillMask;
    dst[i + 1] = src[i + 1] | fillMask;
    dst[i + 2] = src[i + 2] | fillMask;
    dst[i + 3] = src[i + 3] | fillMask;
  }
  for (; i < n; i++) {
    dst[i] = src[i] | fillMask;
  }
}

// bl::PixelConverter - Premultiply & Unpremultiply
// ================================================

/// `bl_convert_premultiply_8888`.
BLResult _blConvertPremultiply8888(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        BLPixelConverterOptions? options) =>
    _convertChunked(self, dstData, dstIndex, dstStride, srcData, srcIndex,
        srcStride, w, h, options, 4, 32, _premultiply8888Kernel);

void _premultiply8888Kernel(BLPixelConverterCore self, int n) {
  final Uint32List src = _chunkSrc32;
  final Uint32List dst = _chunkDst32;

  final int alphaShift = self.alphaShift;
  final int alphaMask = (0xFF << alphaShift) & 0xFFFFFFFF;
  final int fillMask = self.fillMask;

  for (int i = 0; i < n; i++) {
    int pix = src[i];
    final int a = (pix >> alphaShift) & 0xFF;

    pix |= alphaMask;

    int c0 = ((pix) & 0x00FF00FF) * a + 0x00800080;
    int c1 = ((pix >> 8) & 0x00FF00FF) * a + 0x00800080;

    c0 = (c0 + ((c0 >> 8) & 0x00FF00FF)) & 0xFF00FF00;
    c1 = (c1 + ((c1 >> 8) & 0x00FF00FF)) & 0xFF00FF00;

    dst[i] = (c0 >> 8) | c1 | fillMask;
  }
}

/// `bl::PixelOps::Scalar::unpremultiply_rgb_8bit()` applied to one channel.
@pragma('vm:prefer-inline')
int _unpremultiply(int c, int recip) => (c * recip + 0x8000) >> 16;

/// `bl_convert_unpremultiply_8888<0>`.
BLResult _blConvertUnpremultiply8888A0(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        BLPixelConverterOptions? options) =>
    _convertChunked(self, dstData, dstIndex, dstStride, srcData, srcIndex,
        srcStride, w, h, options, 4, 32, _unpremultiply8888A0Kernel);

/// `bl_convert_unpremultiply_8888<24>`.
BLResult _blConvertUnpremultiply8888A24(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        BLPixelConverterOptions? options) =>
    _convertChunked(self, dstData, dstIndex, dstStride, srcData, srcIndex,
        srcStride, w, h, options, 4, 32, _unpremultiply8888A24Kernel);

void _unpremultiply8888A0Kernel(BLPixelConverterCore self, int n) =>
    _unpremultiply8888Impl(n, 0);

void _unpremultiply8888A24Kernel(BLPixelConverterCore self, int n) =>
    _unpremultiply8888Impl(n, 24);

@pragma('vm:prefer-inline')
void _unpremultiply8888Impl(int n, int aShift) {
  final int rShift = (aShift + 8) % 32;
  final int gShift = (aShift + 16) % 32;
  final int bShift = (aShift + 24) % 32;

  final Uint32List src = _chunkSrc32;
  final Uint32List dst = _chunkDst32;
  final Uint32List rcpTable = commonTable.unpremultiplyRcp;

  for (int i = 0; i < n; i++) {
    final int pix = src[i];
    final int a = (pix >> aShift) & 0xFF;
    final int recip = rcpTable[a];
    final int r = _unpremultiply((pix >> rShift) & 0xFF, recip);
    final int g = _unpremultiply((pix >> gShift) & 0xFF, recip);
    final int b = _unpremultiply((pix >> bShift) & 0xFF, recip);

    dst[i] = ((r << rShift) | (g << gShift) | (b << bShift) | (a << aShift)) &
        0xFFFFFFFF;
  }
}

// bl::PixelConverter - A8 From PRGB32/ARGB32
// ==========================================

/// `bl_convert_a8_from_8888`.
BLResult blConvertA8From8888(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        BLPixelConverterOptions? options) =>
    _convertChunked(self, dstData, dstIndex, dstStride, srcData, srcIndex,
        srcStride, w, h, options, 1, self.bytesPerPixel * 8, _a8From8888Kernel);

void _a8From8888Kernel(BLPixelConverterCore self, int n) {
  final Uint8List src = _chunkSrc;
  final Uint8List dst = _chunkDst;

  final int srcBpp = self.bytesPerPixel;
  final int srcAI = self.alphaShift ~/ 8; // Little endian host.

  int srcIndex = srcAI;
  for (int i = 0; i < n; i++) {
    dst[i] = src[srcIndex];
    srcIndex += srcBpp;
  }
}

// bl::PixelConverter - RGB32 From A8/L8
// =====================================

/// `bl_convert_8888_from_x8`.
BLResult blConvert8888FromX8(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        BLPixelConverterOptions? options) =>
    _convertChunked(self, dstData, dstIndex, dstStride, srcData, srcIndex,
        srcStride, w, h, options, 4, 8, _8888FromX8Kernel);

void _8888FromX8Kernel(BLPixelConverterCore self, int n) {
  final Uint8List src = _chunkSrc;
  final Uint32List dst = _chunkDst32;

  final int fillMask = self.fillMask;
  final int zeroMask = self.zeroMask;

  for (int i = 0; i < n; i++) {
    dst[i] = ((src[i] * 0x01010101) & zeroMask) | fillMask;
  }
}

// bl::PixelConverter - Any <- Indexed
// ===================================

/// Creates the converter of an indexed source of [srcDepth] bits per pixel
/// (`bl_convert_any_from_indexed{1,2,4,8}<PixelAccess>`); [kernel] reads the
/// palette copied to `_chunkTable`.
BLPixelConverterFunc _makeAnyFromIndexed(
    int srcDepth, int kPixelSize, _ChunkKernel kernel) {
  return (BLPixelConverterCore self,
          Uint8List dstData,
          int dstIndex,
          int dstStride,
          Uint8List srcData,
          int srcIndex,
          int srcStride,
          int w,
          int h,
          BLPixelConverterOptions? options) =>
      _convertChunked(
          self,
          dstData,
          dstIndex,
          dstStride,
          srcData,
          srcIndex,
          srcStride,
          w,
          h,
          options,
          kPixelSize,
          srcDepth,
          kernel,
          srcDepth == 8 ? self.dynamicTable! : self.embeddedTable,
          (1 << srcDepth) * kPixelSize);
}

// Instead of doing a table lookup each time we create a XOR mask that is used
// to get the second color value from the first one.

@pragma('vm:prefer-inline')
void _anyFromIndexed1Impl(int n, int kPixelSize) {
  final Uint8List src = _chunkSrc;
  final Uint8List dst = _chunkDst;
  final ByteData dbd = _chunkDstBD;

  final int c0 = _fetch(_chunkTable, _chunkTableBD, 0, kPixelSize, false);
  final int cm =
      _fetch(_chunkTable, _chunkTableBD, 1 * kPixelSize, kPixelSize, false) ^
          c0; // XOR mask.

  // NOTE: Upstream compares `cm` with `0xFFFFFFFF >> (32 - kPixelSize)`
  // (kPixelSize is in bytes), kept as is.
  final bool special = c0 == 0 && cm == (0xFFFFFFFF >> (32 - kPixelSize));

  int srcIndex = 0;
  int dstIndex = 0;
  int i = n;

  while (i >= 8) {
    final int b = src[srcIndex++];
    for (int k = 0; k < 8; k++) {
      // `sar(b << (24 + k), 31)` - all ones if the bit is set.
      final int m = ((b >> (7 - k)) & 1) != 0 ? 0xFFFFFFFF : 0;
      _store(dst, dbd, dstIndex + k * kPixelSize, special ? m : c0 ^ (cm & m),
          kPixelSize, false);
    }
    dstIndex += 8 * kPixelSize;
    i -= 8;
  }

  if (i != 0) {
    final int b = src[srcIndex];
    int k = 0;
    do {
      final int m = ((b >> (7 - k)) & 1) != 0 ? 0xFFFFFFFF : 0;
      _store(
          dst, dbd, dstIndex, special ? m : c0 ^ (cm & m), kPixelSize, false);
      dstIndex += kPixelSize;
      k++;
    } while (--i != 0);
  }
}

@pragma('vm:prefer-inline')
void _anyFromIndexed2Impl(int n, int kPixelSize) {
  final Uint8List src = _chunkSrc;
  final Uint8List dst = _chunkDst;
  final ByteData dbd = _chunkDstBD;
  final Uint8List table = _chunkTable;
  final ByteData tbd = _chunkTableBD;

  int srcIndex = 0;
  int dstIndex = 0;
  int i = n;

  while (i >= 4) {
    final int b0 = src[srcIndex++];

    final int p0 =
        _fetch(table, tbd, (b0 >> 6) * kPixelSize, kPixelSize, false);
    final int p1 =
        _fetch(table, tbd, ((b0 >> 4) & 3) * kPixelSize, kPixelSize, false);
    final int p2 =
        _fetch(table, tbd, ((b0 >> 2) & 3) * kPixelSize, kPixelSize, false);
    final int p3 = _fetch(table, tbd, (b0 & 3) * kPixelSize, kPixelSize, false);

    _store(dst, dbd, dstIndex + 0 * kPixelSize, p0, kPixelSize, false);
    _store(dst, dbd, dstIndex + 1 * kPixelSize, p1, kPixelSize, false);
    _store(dst, dbd, dstIndex + 2 * kPixelSize, p2, kPixelSize, false);
    _store(dst, dbd, dstIndex + 3 * kPixelSize, p3, kPixelSize, false);

    dstIndex += 4 * kPixelSize;
    i -= 4;
  }

  if (i != 0) {
    final int b0 = src[srcIndex];
    int shift = 6;
    do {
      _store(
          dst,
          dbd,
          dstIndex,
          _fetch(
              table, tbd, ((b0 >> shift) & 3) * kPixelSize, kPixelSize, false),
          kPixelSize,
          false);
      dstIndex += kPixelSize;
      shift -= 2;
    } while (--i != 0);
  }
}

@pragma('vm:prefer-inline')
void _anyFromIndexed4Impl(int n, int kPixelSize) {
  final Uint8List src = _chunkSrc;
  final Uint8List dst = _chunkDst;
  final ByteData dbd = _chunkDstBD;
  final Uint8List table = _chunkTable;
  final ByteData tbd = _chunkTableBD;

  int srcIndex = 0;
  int dstIndex = 0;
  int i = n;

  while (i >= 2) {
    final int b0 = src[srcIndex++];

    final int p0 =
        _fetch(table, tbd, (b0 >> 4) * kPixelSize, kPixelSize, false);
    final int p1 =
        _fetch(table, tbd, (b0 & 15) * kPixelSize, kPixelSize, false);

    _store(dst, dbd, dstIndex + 0 * kPixelSize, p0, kPixelSize, false);
    _store(dst, dbd, dstIndex + 1 * kPixelSize, p1, kPixelSize, false);

    dstIndex += 2 * kPixelSize;
    i -= 2;
  }

  if (i != 0) {
    final int b0 = src[srcIndex];
    _store(
        dst,
        dbd,
        dstIndex,
        _fetch(table, tbd, (b0 >> 4) * kPixelSize, kPixelSize, false),
        kPixelSize,
        false);
  }
}

@pragma('vm:prefer-inline')
void _anyFromIndexed8Impl(int n, int kPixelSize) {
  final Uint8List src = _chunkSrc;

  if (kPixelSize == 4) {
    final Uint32List dst = _chunkDst32;
    final Uint32List table = _chunkTable32;
    for (int i = 0; i < n; i++) {
      dst[i] = table[src[i]];
    }
    return;
  }

  final Uint8List dst = _chunkDst;
  final ByteData dbd = _chunkDstBD;
  final Uint8List table = _chunkTable;
  final ByteData tbd = _chunkTableBD;

  int dstIndex = 0;
  for (int i = 0; i < n; i++) {
    _store(
        dst,
        dbd,
        dstIndex,
        _fetch(table, tbd, src[i] * kPixelSize, kPixelSize, false),
        kPixelSize,
        false);
    dstIndex += kPixelSize;
  }
}

/// `bl_convert_a8_from_indexed8_pal32` - used when no copy of the palette
/// is required.
BLResult _blConvertA8FromIndexed8Pal32(
        BLPixelConverterCore self,
        Uint8List dstData,
        int dstIndex,
        int dstStride,
        Uint8List srcData,
        int srcIndex,
        int srcStride,
        int w,
        int h,
        BLPixelConverterOptions? options) =>
    _convertChunked(
        self,
        dstData,
        dstIndex,
        dstStride,
        srcData,
        srcIndex,
        srcStride,
        w,
        h,
        options,
        1,
        8,
        _a8FromIndexed8Pal32Kernel,
        self.dynamicTable!,
        256 * 4);

void _a8FromIndexed8Pal32Kernel(BLPixelConverterCore self, int n) {
  final Uint8List src = _chunkSrc;
  final Uint8List dst = _chunkDst;
  final Uint32List table = _chunkTable32;

  for (int i = 0; i < n; i++) {
    dst[i] = table[src[i]] >> 24;
  }
}

// Indexed converters by `[dstBytesPerPixel - 1]`.
final List<BLPixelConverterFunc> _anyFromIndexed1 = <BLPixelConverterFunc>[
  _makeAnyFromIndexed(1, 1, (_, int n) => _anyFromIndexed1Impl(n, 1)),
  _makeAnyFromIndexed(1, 2, (_, int n) => _anyFromIndexed1Impl(n, 2)),
  _makeAnyFromIndexed(1, 3, (_, int n) => _anyFromIndexed1Impl(n, 3)),
  _makeAnyFromIndexed(1, 4, (_, int n) => _anyFromIndexed1Impl(n, 4)),
];
final List<BLPixelConverterFunc> _anyFromIndexed2 = <BLPixelConverterFunc>[
  _makeAnyFromIndexed(2, 1, (_, int n) => _anyFromIndexed2Impl(n, 1)),
  _makeAnyFromIndexed(2, 2, (_, int n) => _anyFromIndexed2Impl(n, 2)),
  _makeAnyFromIndexed(2, 3, (_, int n) => _anyFromIndexed2Impl(n, 3)),
  _makeAnyFromIndexed(2, 4, (_, int n) => _anyFromIndexed2Impl(n, 4)),
];
final List<BLPixelConverterFunc> _anyFromIndexed4 = <BLPixelConverterFunc>[
  _makeAnyFromIndexed(4, 1, (_, int n) => _anyFromIndexed4Impl(n, 1)),
  _makeAnyFromIndexed(4, 2, (_, int n) => _anyFromIndexed4Impl(n, 2)),
  _makeAnyFromIndexed(4, 3, (_, int n) => _anyFromIndexed4Impl(n, 3)),
  _makeAnyFromIndexed(4, 4, (_, int n) => _anyFromIndexed4Impl(n, 4)),
];
final List<BLPixelConverterFunc> _anyFromIndexed8 = <BLPixelConverterFunc>[
  _makeAnyFromIndexed(8, 1, (_, int n) => _anyFromIndexed8Impl(n, 1)),
  _makeAnyFromIndexed(8, 2, (_, int n) => _anyFromIndexed8Impl(n, 2)),
  _makeAnyFromIndexed(8, 3, (_, int n) => _anyFromIndexed8Impl(n, 3)),
  _makeAnyFromIndexed(8, 4, (_, int n) => _anyFromIndexed8Impl(n, 4)),
];

// bl::PixelConverter - Native32 <- XRGB|ARGB|PRGB
// ===============================================

// The kernels read 24-bit pixels four at a time (three aligned 32-bit words
// of the chunk buffer) and convert each pixel with the same arithmetic as
// upstream's per-pixel loop.

/// The 24-bit pixel at bit [shift] of [v] (bytes in memory order) in the
/// byte order given by [be].
@pragma('vm:prefer-inline')
int _px24(int v, int shift, bool be) {
  final int p = (v >> shift) & 0xFFFFFF;
  return be ? ((p & 0xFF) << 16) | (p & 0xFF00) | (p >> 16) : p;
}

/// The memory bytes of a 24-bit pixel [p] in the byte order given by [be].
@pragma('vm:prefer-inline')
int _px24Bytes(int p, bool be) {
  p &= 0xFFFFFF;
  return be ? ((p & 0xFF) << 16) | (p & 0xFF00) | (p >> 16) : p;
}

/// `bl_convert_xrgb32_from_xrgb_any<PixelAccess>` (`size`/`be` select the
/// pixel access).
@pragma('vm:prefer-inline')
void _xrgb32FromXrgbAnyImpl(
    BLPixelConverterCore self, int n, int size, bool be) {
  final Uint8List src = _chunkSrc;
  final Uint16List src16 = _chunkSrc16;
  final Uint32List src32 = _chunkSrc32;
  final Uint32List dst = _chunkDst32;

  final int rMask = self.masks[0];
  final int gMask = self.masks[1];
  final int bMask = self.masks[2];

  final int rShift = self.shifts[0];
  final int gShift = self.shifts[1];
  final int bShift = self.shifts[2];

  final int rScale = self.scale[0];
  final int gScale = self.scale[1];
  final int bScale = self.scale[2];

  final int fillMask = self.fillMask;

  @pragma('vm:prefer-inline')
  int cvt(int pix) {
    final int r = (((pix >> rShift) & rMask) * rScale) & 0x00FF0000;
    final int g = (((pix >> gShift) & gMask) * gScale) & 0x0000FF00;
    final int b = ((((pix >> bShift) & bMask) * bScale) & 0xFFFFFFFF) >> 8;
    return (r | g | b | fillMask) & 0xFFFFFFFF;
  }

  int i = 0;
  if (size == 3) {
    if (gShift == 8 &&
        ((rShift == 16 && bShift == 0) || (rShift == 0 && bShift == 16)) &&
        rMask == 0xFF &&
        gMask == 0xFF &&
        bMask == 0xFF &&
        rScale == 0x10000 &&
        gScale == 0x100 &&
        bScale == 0x100) {
      // Port fast path (RGB24/BGR24): with 8-bit components `cvt(pix)` is
      // `pix | fillMask`, or the pixel with R and B swapped.
      i = rShift == 16
          ? _xrgb32FromRgb24(src32, dst, n, fillMask, be)
          : _xrgb32FromRgb24(src32, dst, n, fillMask, !be);
    }
    for (int j = i ~/ 4 * 3; i + 4 <= n; i += 4, j += 3) {
      final int w0 = src32[j];
      final int w1 = src32[j + 1];
      final int w2 = src32[j + 2];
      dst[i] = cvt(_px24(w0, 0, be));
      dst[i + 1] = cvt(_px24((w0 >> 24) | (w1 << 8), 0, be));
      dst[i + 2] = cvt(_px24((w1 >> 16) | (w2 << 16), 0, be));
      dst[i + 3] = cvt(_px24(w2, 8, be));
    }
  }
  for (; i < n; i++) {
    dst[i] = cvt(_fetchPx(src, src16, src32, i, size, be));
  }
}

/// Converts the 24-bit pixels of [src32] (four per three words) to
/// `pixel | fillMask`, returns the number of converted pixels.
@pragma('vm:prefer-inline')
int _xrgb32FromRgb24(
    Uint32List src32, Uint32List dst, int n, int fillMask, bool be) {
  int i = 0;
  for (int j = 0; i + 4 <= n; i += 4, j += 3) {
    final int w0 = src32[j];
    final int w1 = src32[j + 1];
    final int w2 = src32[j + 2];
    dst[i] = _px24(w0, 0, be) | fillMask;
    dst[i + 1] = _px24((w0 >> 24) | (w1 << 8), 0, be) | fillMask;
    dst[i + 2] = _px24((w1 >> 16) | (w2 << 16), 0, be) | fillMask;
    dst[i + 3] = _px24(w2, 8, be) | fillMask;
  }
  return i;
}

/// `bl_convert_prgb32_from_argb_any<PixelAccess>`.
@pragma('vm:prefer-inline')
void _prgb32FromArgbAnyImpl(
    BLPixelConverterCore self, int n, int size, bool be) {
  final Uint8List src = _chunkSrc;
  final Uint16List src16 = _chunkSrc16;
  final Uint32List src32 = _chunkSrc32;
  final Uint32List dst = _chunkDst32;

  final int rMask = self.masks[0];
  final int gMask = self.masks[1];
  final int bMask = self.masks[2];
  final int aMask = self.masks[3];

  final int rShift = self.shifts[0];
  final int gShift = self.shifts[1];
  final int bShift = self.shifts[2];
  final int aShift = self.shifts[3];

  final int rScale = self.scale[0];
  final int gScale = self.scale[1];
  final int bScale = self.scale[2];
  final int aScale = self.scale[3];

  @pragma('vm:prefer-inline')
  int cvt(int pix) {
    final int a = ((((pix >> aShift) & aMask) * aScale) & 0xFFFFFFFF) >> 24;
    int ag = ((((pix >> gShift) & gMask) * gScale) & 0xFFFFFFFF) >> 8;
    int rb = ((((pix >> rShift) & rMask) * rScale) & 0x00FF0000) |
        ((((pix >> bShift) & bMask) * bScale) & 0xFFFFFFFF) >> 8;

    ag |= 0x00FF0000;
    rb = (rb * a) & 0xFFFFFFFF;
    ag = (ag * a) & 0xFFFFFFFF;

    rb = (rb + 0x00800080) & 0xFFFFFFFF;
    ag = (ag + 0x00800080) & 0xFFFFFFFF;

    rb = (rb + ((rb >> 8) & 0x00FF00FF)) & 0xFF00FF00;
    ag = (ag + ((ag >> 8) & 0x00FF00FF)) & 0xFF00FF00;

    rb >>= 8;
    return ag | rb;
  }

  int i = 0;
  if (size == 3) {
    for (int j = 0; i + 4 <= n; i += 4, j += 3) {
      final int w0 = src32[j];
      final int w1 = src32[j + 1];
      final int w2 = src32[j + 2];
      dst[i] = cvt(_px24(w0, 0, be));
      dst[i + 1] = cvt(_px24((w0 >> 24) | (w1 << 8), 0, be));
      dst[i + 2] = cvt(_px24((w1 >> 16) | (w2 << 16), 0, be));
      dst[i + 3] = cvt(_px24(w2, 8, be));
    }
  }
  for (; i < n; i++) {
    dst[i] = cvt(_fetchPx(src, src16, src32, i, size, be));
  }
}

/// `bl_convert_prgb32_from_prgb_any<PixelAccess>`.
@pragma('vm:prefer-inline')
void _prgb32FromPrgbAnyImpl(
    BLPixelConverterCore self, int n, int size, bool be) {
  final Uint8List src = _chunkSrc;
  final Uint16List src16 = _chunkSrc16;
  final Uint32List src32 = _chunkSrc32;
  final Uint32List dst = _chunkDst32;

  final int rMask = self.masks[0];
  final int gMask = self.masks[1];
  final int bMask = self.masks[2];
  final int aMask = self.masks[3];

  final int rShift = self.shifts[0];
  final int gShift = self.shifts[1];
  final int bShift = self.shifts[2];
  final int aShift = self.shifts[3];

  final int rScale = self.scale[0];
  final int gScale = self.scale[1];
  final int bScale = self.scale[2];
  final int aScale = self.scale[3];

  @pragma('vm:prefer-inline')
  int cvt(int pix) {
    final int r = (((pix >> rShift) & rMask) * rScale) & 0xFFFFFFFF;
    final int g = (((pix >> gShift) & gMask) * gScale) & 0xFFFFFFFF;
    final int b = (((pix >> bShift) & bMask) * bScale) & 0xFFFFFFFF;
    final int a = (((pix >> aShift) & aMask) * aScale) & 0xFFFFFFFF;

    final int ag = (a + g) & 0xFF00FF00;
    final int rb = (r + (b >> 8)) & 0x00FF00FF;
    return ag | rb;
  }

  int i = 0;
  if (size == 3) {
    for (int j = 0; i + 4 <= n; i += 4, j += 3) {
      final int w0 = src32[j];
      final int w1 = src32[j + 1];
      final int w2 = src32[j + 2];
      dst[i] = cvt(_px24(w0, 0, be));
      dst[i + 1] = cvt(_px24((w0 >> 24) | (w1 << 8), 0, be));
      dst[i + 2] = cvt(_px24((w1 >> 16) | (w2 << 16), 0, be));
      dst[i + 3] = cvt(_px24(w2, 8, be));
    }
  }
  for (; i < n; i++) {
    dst[i] = cvt(_fetchPx(src, src16, src32, i, size, be));
  }
}

/// `bl_convert_argb32_from_prgb_any<PixelAccess>` (not selected by any
/// upstream initializer, ported for completeness).
BLPixelConverterFunc makeArgb32FromPrgbAny(int size, bool be) =>
    _makeFromAny(size, (BLPixelConverterCore self, int n) {
      switch ((size, be)) {
        case (1, false):
          _argb32FromPrgbAnyImpl(self, n, 1, false);
        case (1, true):
          _argb32FromPrgbAnyImpl(self, n, 1, true);
        case (2, false):
          _argb32FromPrgbAnyImpl(self, n, 2, false);
        case (2, true):
          _argb32FromPrgbAnyImpl(self, n, 2, true);
        case (3, false):
          _argb32FromPrgbAnyImpl(self, n, 3, false);
        case (3, true):
          _argb32FromPrgbAnyImpl(self, n, 3, true);
        case (_, false):
          _argb32FromPrgbAnyImpl(self, n, 4, false);
        case (_, true):
          _argb32FromPrgbAnyImpl(self, n, 4, true);
      }
    });

@pragma('vm:prefer-inline')
void _argb32FromPrgbAnyImpl(
    BLPixelConverterCore self, int n, int size, bool be) {
  final Uint8List src = _chunkSrc;
  final Uint16List src16 = _chunkSrc16;
  final Uint32List src32 = _chunkSrc32;
  final Uint32List dst = _chunkDst32;

  final int rMask = self.masks[0];
  final int gMask = self.masks[1];
  final int bMask = self.masks[2];
  final int aMask = self.masks[3];

  final int rShift = self.shifts[0];
  final int gShift = self.shifts[1];
  final int bShift = self.shifts[2];
  final int aShift = self.shifts[3];

  final int rScale = self.scale[0];
  final int gScale = self.scale[1];
  final int bScale = self.scale[2];
  final int aScale = self.scale[3];

  final Uint32List rcpTable = commonTable.unpremultiplyRcp;

  for (int i = 0; i < n; i++) {
    final int pix = _fetchPx(src, src16, src32, i, size, be);
    int r = ((((pix >> rShift) & rMask) * rScale) & 0xFFFFFFFF) >> 16;
    int g = ((((pix >> gShift) & gMask) * gScale) & 0xFFFFFFFF) >> 8;
    int b = ((((pix >> bShift) & bMask) * bScale) & 0xFFFFFFFF) >> 8;
    final int a = ((((pix >> aShift) & aMask) * aScale) & 0xFFFFFFFF) >> 24;

    final int recip = rcpTable[a];
    r = _unpremultiply(r, recip);
    g = _unpremultiply(g, recip);
    b = _unpremultiply(b, recip);
    dst[i] = ((a << 24) | (r << 16) | (g << 8) | b) & 0xFFFFFFFF;
  }
}

// bl::PixelConverter - XRGB|ARGB|PRGB <- Native32
// ===============================================

// The kernels write 24-bit pixels four at a time (three aligned 32-bit words
// of the chunk buffer).

/// `bl_convert_xrgb_any_from_xrgb32<PixelAccess>`.
@pragma('vm:prefer-inline')
void _xrgbAnyFromXrgb32Impl(
    BLPixelConverterCore self, int n, int size, bool be) {
  final Uint32List src = _chunkSrc32;
  final Uint8List dst = _chunkDst;
  final Uint16List dst16 = _chunkDst16;
  final Uint32List dst32 = _chunkDst32;

  final int rMask = self.masks[0];
  final int gMask = self.masks[1];
  final int bMask = self.masks[2];

  final int rShift = self.shifts[0];
  final int gShift = self.shifts[1];
  final int bShift = self.shifts[2];

  final int fillMask = self.fillMask;

  @pragma('vm:prefer-inline')
  int cvt(int pix) {
    final int r = ((pix >> 16) & 0xFF) * 0x01010101;
    final int g = ((pix >> 8) & 0xFF) * 0x01010101;
    final int b = ((pix) & 0xFF) * 0x01010101;

    return ((r >> rShift) & rMask) |
        ((g >> gShift) & gMask) |
        ((b >> bShift) & bMask) |
        fillMask;
  }

  int i = 0;
  if (size == 3) {
    for (int j = 0; i + 4 <= n; i += 4, j += 3) {
      final int p0 = _px24Bytes(cvt(src[i]), be);
      final int p1 = _px24Bytes(cvt(src[i + 1]), be);
      final int p2 = _px24Bytes(cvt(src[i + 2]), be);
      final int p3 = _px24Bytes(cvt(src[i + 3]), be);
      dst32[j] = (p0 | (p1 << 24)) & 0xFFFFFFFF;
      dst32[j + 1] = ((p1 >> 8) | (p2 << 16)) & 0xFFFFFFFF;
      dst32[j + 2] = ((p2 >> 16) | (p3 << 8)) & 0xFFFFFFFF;
    }
  }
  for (; i < n; i++) {
    _storePx(dst, dst16, dst32, i, cvt(src[i]), size, be);
  }
}

/// `bl_convert_argb_any_from_prgb32<PixelAccess>`.
@pragma('vm:prefer-inline')
void _argbAnyFromPrgb32Impl(
    BLPixelConverterCore self, int n, int size, bool be) {
  final Uint32List src = _chunkSrc32;
  final Uint8List dst = _chunkDst;
  final Uint16List dst16 = _chunkDst16;
  final Uint32List dst32 = _chunkDst32;

  final int rMask = self.masks[0];
  final int gMask = self.masks[1];
  final int bMask = self.masks[2];
  final int aMask = self.masks[3];

  final int rShift = self.shifts[0];
  final int gShift = self.shifts[1];
  final int bShift = self.shifts[2];
  final int aShift = self.shifts[3];

  final Uint32List unpremultiplyRcp = commonTable.unpremultiplyRcp;

  @pragma('vm:prefer-inline')
  int cvt(int pix) {
    int a = pix >> 24;
    final int rcp = unpremultiplyRcp[a];

    final int r =
        ((((pix >> 16) & 0xFF) * rcp + 0x8000) >> 16) * 0x01010101 & 0xFFFFFFFF;
    final int g =
        ((((pix >> 8) & 0xFF) * rcp + 0x8000) >> 16) * 0x01010101 & 0xFFFFFFFF;
    final int b =
        ((((pix) & 0xFF) * rcp + 0x8000) >> 16) * 0x01010101 & 0xFFFFFFFF;

    a *= 0x01010101;
    return ((r >> rShift) & rMask) |
        ((g >> gShift) & gMask) |
        ((b >> bShift) & bMask) |
        ((a >> aShift) & aMask);
  }

  int i = 0;
  if (size == 3) {
    for (int j = 0; i + 4 <= n; i += 4, j += 3) {
      final int p0 = _px24Bytes(cvt(src[i]), be);
      final int p1 = _px24Bytes(cvt(src[i + 1]), be);
      final int p2 = _px24Bytes(cvt(src[i + 2]), be);
      final int p3 = _px24Bytes(cvt(src[i + 3]), be);
      dst32[j] = (p0 | (p1 << 24)) & 0xFFFFFFFF;
      dst32[j + 1] = ((p1 >> 8) | (p2 << 16)) & 0xFFFFFFFF;
      dst32[j + 2] = ((p2 >> 16) | (p3 << 8)) & 0xFFFFFFFF;
    }
  }
  for (; i < n; i++) {
    _storePx(dst, dst16, dst32, i, cvt(src[i]), size, be);
  }
}

/// `bl_convert_prgb_any_from_prgb32<PixelAccess>`.
@pragma('vm:prefer-inline')
void _prgbAnyFromPrgb32Impl(
    BLPixelConverterCore self, int n, int size, bool be) {
  final Uint32List src = _chunkSrc32;
  final Uint8List dst = _chunkDst;
  final Uint16List dst16 = _chunkDst16;
  final Uint32List dst32 = _chunkDst32;

  final int rMask = self.masks[0];
  final int gMask = self.masks[1];
  final int bMask = self.masks[2];
  final int aMask = self.masks[3];

  final int rShift = self.shifts[0];
  final int gShift = self.shifts[1];
  final int bShift = self.shifts[2];
  final int aShift = self.shifts[3];

  @pragma('vm:prefer-inline')
  int cvt(int pix) {
    final int r = ((pix >> 16) & 0xFF) * 0x01010101;
    final int g = ((pix >> 8) & 0xFF) * 0x01010101;
    final int b = ((pix) & 0xFF) * 0x01010101;
    final int a = ((pix >> 24)) * 0x01010101;

    return ((r >> rShift) & rMask) |
        ((g >> gShift) & gMask) |
        ((b >> bShift) & bMask) |
        ((a >> aShift) & aMask);
  }

  int i = 0;
  if (size == 3) {
    for (int j = 0; i + 4 <= n; i += 4, j += 3) {
      final int p0 = _px24Bytes(cvt(src[i]), be);
      final int p1 = _px24Bytes(cvt(src[i + 1]), be);
      final int p2 = _px24Bytes(cvt(src[i + 2]), be);
      final int p3 = _px24Bytes(cvt(src[i + 3]), be);
      dst32[j] = (p0 | (p1 << 24)) & 0xFFFFFFFF;
      dst32[j + 1] = ((p1 >> 8) | (p2 << 16)) & 0xFFFFFFFF;
      dst32[j + 2] = ((p2 >> 16) | (p3 << 8)) & 0xFFFFFFFF;
    }
  }
  for (; i < n; i++) {
    _storePx(dst, dst16, dst32, i, cvt(src[i]), size, be);
  }
}

/// A converter from a source of `size` bytes per pixel to a 32-bit
/// destination.
BLPixelConverterFunc _makeFromAny(int size, _ChunkKernel kernel) =>
    (BLPixelConverterCore self,
            Uint8List dstData,
            int dstIndex,
            int dstStride,
            Uint8List srcData,
            int srcIndex,
            int srcStride,
            int w,
            int h,
            BLPixelConverterOptions? options) =>
        _convertChunked(self, dstData, dstIndex, dstStride, srcData, srcIndex,
            srcStride, w, h, options, 4, size * 8, kernel);

/// A converter from a 32-bit source to a destination of `size` bytes per
/// pixel.
BLPixelConverterFunc _makeToAny(int size, _ChunkKernel kernel) =>
    (BLPixelConverterCore self,
            Uint8List dstData,
            int dstIndex,
            int dstStride,
            Uint8List srcData,
            int srcIndex,
            int srcStride,
            int w,
            int h,
            BLPixelConverterOptions? options) =>
        _convertChunked(self, dstData, dstIndex, dstStride, srcData, srcIndex,
            srcStride, w, h, options, size, 32, kernel);

// Generic converters by `[size - 1][byteSwapped]` - one kernel per template
// instantiation of upstream.
final List<List<BLPixelConverterFunc>> _xrgb32FromXrgbAny =
    <List<BLPixelConverterFunc>>[
  <BLPixelConverterFunc>[
    _makeFromAny(1, (s, n) => _xrgb32FromXrgbAnyImpl(s, n, 1, false)),
    _makeFromAny(1, (s, n) => _xrgb32FromXrgbAnyImpl(s, n, 1, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(2, (s, n) => _xrgb32FromXrgbAnyImpl(s, n, 2, false)),
    _makeFromAny(2, (s, n) => _xrgb32FromXrgbAnyImpl(s, n, 2, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(3, (s, n) => _xrgb32FromXrgbAnyImpl(s, n, 3, false)),
    _makeFromAny(3, (s, n) => _xrgb32FromXrgbAnyImpl(s, n, 3, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(4, (s, n) => _xrgb32FromXrgbAnyImpl(s, n, 4, false)),
    _makeFromAny(4, (s, n) => _xrgb32FromXrgbAnyImpl(s, n, 4, true)),
  ],
];
final List<List<BLPixelConverterFunc>> _prgb32FromArgbAny =
    <List<BLPixelConverterFunc>>[
  <BLPixelConverterFunc>[
    _makeFromAny(1, (s, n) => _prgb32FromArgbAnyImpl(s, n, 1, false)),
    _makeFromAny(1, (s, n) => _prgb32FromArgbAnyImpl(s, n, 1, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(2, (s, n) => _prgb32FromArgbAnyImpl(s, n, 2, false)),
    _makeFromAny(2, (s, n) => _prgb32FromArgbAnyImpl(s, n, 2, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(3, (s, n) => _prgb32FromArgbAnyImpl(s, n, 3, false)),
    _makeFromAny(3, (s, n) => _prgb32FromArgbAnyImpl(s, n, 3, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(4, (s, n) => _prgb32FromArgbAnyImpl(s, n, 4, false)),
    _makeFromAny(4, (s, n) => _prgb32FromArgbAnyImpl(s, n, 4, true)),
  ],
];
final List<List<BLPixelConverterFunc>> _prgb32FromPrgbAny =
    <List<BLPixelConverterFunc>>[
  <BLPixelConverterFunc>[
    _makeFromAny(1, (s, n) => _prgb32FromPrgbAnyImpl(s, n, 1, false)),
    _makeFromAny(1, (s, n) => _prgb32FromPrgbAnyImpl(s, n, 1, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(2, (s, n) => _prgb32FromPrgbAnyImpl(s, n, 2, false)),
    _makeFromAny(2, (s, n) => _prgb32FromPrgbAnyImpl(s, n, 2, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(3, (s, n) => _prgb32FromPrgbAnyImpl(s, n, 3, false)),
    _makeFromAny(3, (s, n) => _prgb32FromPrgbAnyImpl(s, n, 3, true)),
  ],
  <BLPixelConverterFunc>[
    _makeFromAny(4, (s, n) => _prgb32FromPrgbAnyImpl(s, n, 4, false)),
    _makeFromAny(4, (s, n) => _prgb32FromPrgbAnyImpl(s, n, 4, true)),
  ],
];
final List<List<BLPixelConverterFunc>> _xrgbAnyFromXrgb32 =
    <List<BLPixelConverterFunc>>[
  <BLPixelConverterFunc>[
    _makeToAny(1, (s, n) => _xrgbAnyFromXrgb32Impl(s, n, 1, false)),
    _makeToAny(1, (s, n) => _xrgbAnyFromXrgb32Impl(s, n, 1, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(2, (s, n) => _xrgbAnyFromXrgb32Impl(s, n, 2, false)),
    _makeToAny(2, (s, n) => _xrgbAnyFromXrgb32Impl(s, n, 2, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(3, (s, n) => _xrgbAnyFromXrgb32Impl(s, n, 3, false)),
    _makeToAny(3, (s, n) => _xrgbAnyFromXrgb32Impl(s, n, 3, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(4, (s, n) => _xrgbAnyFromXrgb32Impl(s, n, 4, false)),
    _makeToAny(4, (s, n) => _xrgbAnyFromXrgb32Impl(s, n, 4, true)),
  ],
];
final List<List<BLPixelConverterFunc>> _argbAnyFromPrgb32 =
    <List<BLPixelConverterFunc>>[
  <BLPixelConverterFunc>[
    _makeToAny(1, (s, n) => _argbAnyFromPrgb32Impl(s, n, 1, false)),
    _makeToAny(1, (s, n) => _argbAnyFromPrgb32Impl(s, n, 1, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(2, (s, n) => _argbAnyFromPrgb32Impl(s, n, 2, false)),
    _makeToAny(2, (s, n) => _argbAnyFromPrgb32Impl(s, n, 2, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(3, (s, n) => _argbAnyFromPrgb32Impl(s, n, 3, false)),
    _makeToAny(3, (s, n) => _argbAnyFromPrgb32Impl(s, n, 3, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(4, (s, n) => _argbAnyFromPrgb32Impl(s, n, 4, false)),
    _makeToAny(4, (s, n) => _argbAnyFromPrgb32Impl(s, n, 4, true)),
  ],
];
final List<List<BLPixelConverterFunc>> _prgbAnyFromPrgb32 =
    <List<BLPixelConverterFunc>>[
  <BLPixelConverterFunc>[
    _makeToAny(1, (s, n) => _prgbAnyFromPrgb32Impl(s, n, 1, false)),
    _makeToAny(1, (s, n) => _prgbAnyFromPrgb32Impl(s, n, 1, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(2, (s, n) => _prgbAnyFromPrgb32Impl(s, n, 2, false)),
    _makeToAny(2, (s, n) => _prgbAnyFromPrgb32Impl(s, n, 2, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(3, (s, n) => _prgbAnyFromPrgb32Impl(s, n, 3, false)),
    _makeToAny(3, (s, n) => _prgbAnyFromPrgb32Impl(s, n, 3, true)),
  ],
  <BLPixelConverterFunc>[
    _makeToAny(4, (s, n) => _prgbAnyFromPrgb32Impl(s, n, 4, false)),
    _makeToAny(4, (s, n) => _prgbAnyFromPrgb32Impl(s, n, 4, true)),
  ],
];

// bl::PixelConverter - Init - Utilities
// =====================================

BLResult _initFuncGeneric(BLPixelConverterCore self, BLPixelConverterFunc func,
    [int flags = 0]) {
  self.convertFunc = func;
  self.internalFlags =
      (flags | BLPixelConverterInternalFlags.kInitialized) & 0xFF;
  return BLResultCode.kSuccess;
}

int _calcRgbMask32(BLFormatInfo fmtInfo) {
  int mask = 0;
  for (int i = 0; i < 3; i++) {
    if (fmtInfo.sizes[i] != 0) {
      mask |= ((1 << fmtInfo.sizes[i]) - 1) << fmtInfo.shifts[i];
    }
  }
  return mask & 0xFFFFFFFF;
}

int _calcFillMask32(BLFormatInfo fmtInfo) {
  int mask = 0;
  for (int i = 0; i < 4; i++) {
    if (fmtInfo.sizes[i] != 0) {
      mask |= ((1 << fmtInfo.sizes[i]) - 1) << fmtInfo.shifts[i];
    }
  }
  return ~mask & 0xFFFFFFFF;
}

/// `bl_pixel_converter_calc_pshufb_predicate_32_from_24()` (only used by
/// SSSE3/AVX2 converters upstream; kept for the JIT pipeline).
void blPixelConverterCalcPshufbPredicate32From24(
    Uint32List out, BLFormatInfo dstInfo, BLFormatInfo srcInfo) {
  final int rIndex = srcInfo.shifts[0] ~/ 8;
  final int gIndex = srcInfo.shifts[1] ~/ 8;
  final int bIndex = srcInfo.shifts[2] ~/ 8;

  int predicate = 0x80808080;
  predicate ^= (0x80 ^ rIndex) << dstInfo.shifts[0];
  predicate ^= (0x80 ^ gIndex) << dstInfo.shifts[1];
  predicate ^= (0x80 ^ bIndex) << dstInfo.shifts[2];
  predicate &= 0xFFFFFFFF;

  final int increment = (0x03 << dstInfo.shifts[0]) |
      (0x03 << dstInfo.shifts[1]) |
      (0x03 << dstInfo.shifts[2]);

  out[0] = predicate;
  predicate = (predicate + increment) & 0xFFFFFFFF;
  out[1] = predicate;
  predicate = (predicate + increment) & 0xFFFFFFFF;
  out[2] = predicate;
  predicate = (predicate + increment) & 0xFFFFFFFF;
  out[3] = predicate;
}

/// `bl_pixel_converter_calc_pshufb_predicate_32_from_32()` (only used by
/// SSSE3/AVX2 converters upstream; kept for the JIT pipeline).
void blPixelConverterCalcPshufbPredicate32From32(
    Uint32List out, BLFormatInfo dstInfo, BLFormatInfo srcInfo) {
  final int rIndex = srcInfo.shifts[0] ~/ 8;
  final int gIndex = srcInfo.shifts[1] ~/ 8;
  final int bIndex = srcInfo.shifts[2] ~/ 8;
  final int aIndex = srcInfo.shifts[3] ~/ 8;

  int predicate = 0x80808080;
  predicate ^= (0x80 ^ rIndex) << dstInfo.shifts[0];
  predicate ^= (0x80 ^ gIndex) << dstInfo.shifts[1];
  predicate ^= (0x80 ^ bIndex) << dstInfo.shifts[2];

  int increment = (0x04 << dstInfo.shifts[0]) |
      (0x04 << dstInfo.shifts[1]) |
      (0x04 << dstInfo.shifts[2]);

  if (srcInfo.sizes[3] != 0 && dstInfo.sizes[3] != 0) {
    predicate ^= (0x80 ^ aIndex) << dstInfo.shifts[3];
    increment |= 0x04 << dstInfo.shifts[3];
  }
  predicate &= 0xFFFFFFFF;

  out[0] = predicate;
  predicate = (predicate + increment) & 0xFFFFFFFF;
  out[1] = predicate;
  predicate = (predicate + increment) & 0xFFFFFFFF;
  out[2] = predicate;
  predicate = (predicate + increment) & 0xFFFFFFFF;
  out[3] = predicate;
}

// bl::PixelConverter - Init - Indexed
// ===================================

BLResult _initIndexed(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo si, int createFlags) {
  final BLPixelConverterCore d = self;

  // Bail if the source depth doesn't match any supported one.
  if (!_isIndexedDepth(si.depth)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLFormatInfo paletteFormatInfo = BLFormatInfo();
  if (!_paletteFormatFromFormatFlags(paletteFormatInfo, si.flags)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final bool dontCopyPalette =
      (createFlags & BLPixelConverterCreateFlags.kDontCopyPalette) != 0;
  final bool alterablePalette =
      (createFlags & BLPixelConverterCreateFlags.kAlterablePalette) != 0;

  final Uint32List srcPalette = si.palette!;
  final Uint8List srcPaletteBytes = srcPalette.buffer
      .asUint8List(srcPalette.offsetInBytes, srcPalette.lengthInBytes);

  // Special case - avoid making the copy of the palette for known conversions.
  if (di.depth == 8 && si.depth == 8 && dontCopyPalette) {
    if ((di.flags & (BLFormatFlags.kRGBA | BLFormatFlags.kByteAligned)) ==
        (BLFormatFlags.kAlpha | BLFormatFlags.kByteAligned)) {
      d.convertFunc = _blConvertA8FromIndexed8Pal32;
      d.internalFlags = BLPixelConverterInternalFlags.kInitialized;
      d.dynamicTable = srcPaletteBytes;
      d.dynamicTable32 = srcPalette;
      return BLResultCode.kSuccess;
    }
  }

  // We need a temporary pixel converter to convert the palette to the
  // destination pixel format.
  final BLPixelConverterCore palCvt = BLPixelConverterCore._zero();
  final BLResult r = blPixelConverterInitInternal(
      palCvt, di, paletteFormatInfo, BLPixelConverterCreateFlags.kNoFlags);
  if (r != BLResultCode.kSuccess) return r;

  Uint8List palette;
  final int paletteSize = 1 << si.depth;
  final int paletteSizeInBytes = paletteSize * (di.depth ~/ 8);
  int internalFlags = BLPixelConverterInternalFlags.kInitialized;

  if (paletteSizeInBytes > d.embeddedTable.length) {
    if (dontCopyPalette &&
        ((palCvt.internalFlags & BLPixelConverterInternalFlags.kRawCopy) != 0 ||
            alterablePalette)) {
      palette = srcPaletteBytes;
      d.dynamicTable = palette;
    } else {
      palette = Uint8List(paletteSizeInBytes);
      internalFlags |= BLPixelConverterInternalFlags.kDynamicData;
    }
  } else {
    palette = d.embeddedTable;
  }

  palCvt.convertFunc(
      palCvt, palette, 0, 0, srcPaletteBytes, 0, 0, paletteSize, 1, null);
  blPixelConverterReset(palCvt);

  BLPixelConverterFunc? func;
  final int dstSize = di.depth ~/ 8;
  if (di.depth == 8 || di.depth == 16 || di.depth == 24 || di.depth == 32) {
    switch (si.depth) {
      case 1:
        func = _anyFromIndexed1[dstSize - 1];
      case 2:
        func = _anyFromIndexed2[dstSize - 1];
      case 4:
        func = _anyFromIndexed4[dstSize - 1];
      case 8:
        func = _anyFromIndexed8[dstSize - 1];
    }
  }

  d.convertFunc = func ?? _blConvertFuncNotInitialized;
  d.internalFlags = internalFlags & 0xFF;

  if ((internalFlags & BLPixelConverterInternalFlags.kDynamicData) != 0) {
    d.dynamicTable = palette;
    d._refCount = _RefCount();
  }

  if (func == null) {
    blPixelConverterReset(self);
    return blMakeError(BLResultCode.kErrorNotImplemented);
  }

  return BLResultCode.kSuccess;
}

// bl::PixelConverter - Init - Simple
// ==================================

BLResult _initCopy8888WithFillMask(
    BLPixelConverterCore self, BLFormatInfo di, BLFormatInfo si) {
  final BLPixelConverterCore d = self;

  d.internalFlags = BLPixelConverterInternalFlags.kInitialized |
      BLPixelConverterInternalFlags.kRawCopy;
  d.bytesPerPixel = di.depth ~/ 8;

  // Required to handle Copy32, XRGB32<-PRGB32, and PRGB32<-XRGB32
  // conversions.
  final int commonFlags = di.flags & si.flags;
  if ((commonFlags & BLFormatFlags.kAlpha) == 0) {
    if ((di.flags & BLFormatFlags.kAlpha) != 0) {
      d.fillMask = (0xFF << di.shifts[3]) & 0xFFFFFFFF;
    } else {
      d.fillMask = _calcFillMask32(di);
    }
  }

  d.convertFunc = blConvertCopyOr8888;
  return BLResultCode.kSuccess;
}

BLResult _initPremultiply8888(
    BLPixelConverterCore self, BLFormatInfo di, BLFormatInfo si) {
  final BLPixelConverterCore d = self;

  final bool dstHasAlpha = (di.flags & BLFormatFlags.kAlpha) != 0;
  final int aShift = dstHasAlpha ? di.shifts[3] : si.shifts[3];
  final int fillMask = ((dstHasAlpha ? 0 : 0xFF) << aShift) & 0xFFFFFFFF;

  d.alphaShift = aShift;
  d.fillMask = fillMask;

  return _initFuncGeneric(self, _blConvertPremultiply8888);
}

BLResult _initUnpremultiply8888(
    BLPixelConverterCore self, BLFormatInfo di, BLFormatInfo si) {
  final BLPixelConverterCore d = self;

  final int aShift = di.shifts[3];
  d.alphaShift = aShift;

  if (aShift == 0) return _initFuncGeneric(self, _blConvertUnpremultiply8888A0);
  if (aShift == 24) {
    return _initFuncGeneric(self, _blConvertUnpremultiply8888A24);
  }

  return blResultNothing;
}

BLResult _initSimple(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo si, int createFlags) {
  final int depth = di.depth;
  final int commonFlags = di.flags & si.flags;

  const int kA = BLFormatFlags.kAlpha;
  const int kP = BLFormatFlags.kPremultiplied;

  if (FormatInternal.hasSameRgbLayout(di, si)) {
    if (FormatInternal.hasSameAlphaLayout(di, si)) {
      // Memory copy.
      if (di.flags == si.flags) {
        // Don't copy undefined bytes in 8888 formats, it's better to set them
        // to 0xFF.
        if (depth == 32 &&
            (di.flags & BLFormatFlags.kAlpha) == 0 &&
            (di.flags & BLFormatFlags.kUndefinedBits) != 0) {
          return _initCopy8888WithFillMask(self, di, si);
        }

        final BLPixelConverterCore d = self;
        d.internalFlags = BLPixelConverterInternalFlags.kInitialized |
            BLPixelConverterInternalFlags.kRawCopy;
        d.bytesPerPixel = di.depth ~/ 8;
        d.convertFunc = blConvertCopy;
        return BLResultCode.kSuccess;
      }

      // Premultiply / Unpremultiply.
      if (_bitMatch(
              commonFlags, BLFormatFlags.kRGBA | BLFormatFlags.kByteAligned) &&
          di.flags == (si.flags ^ kP)) {
        // Premultiply / Unpremultiply: 32-bit format where the alpha is
        // either first or last.
        if (depth == 32) {
          final BLResult r = (di.flags & kP) != 0
              ? _initPremultiply8888(self, di, si)
              : _initUnpremultiply8888(self, di, si);
          if (r != blResultNothing) return r;
        }
      }
    } else if (depth == 32 &&
        _bitMatch(
            commonFlags, BLFormatFlags.kRGB | BLFormatFlags.kByteAligned)) {
      // Copy:
      //   PRGB32 <- XRGB32 - Copy with or-mask.
      //   ARGB32 <- XRGB32 - Copy with or-mask.
      //   XRGB32 <- PRGB32 - Copy with or-mask.
      if (((di.flags & kA) == 0 && (si.flags & kP) != 0) ||
          ((si.flags & kA) == 0 && (di.flags & kA) != 0)) {
        return _initCopy8888WithFillMask(self, di, si);
      }

      // Premultiply:
      //   XRGB32 <- ARGB32 - Premultiply with or-mask.
      if ((di.flags & kA) == 0 && (si.flags & kA) != 0) {
        return _initPremultiply8888(self, di, si);
      }
    }
  }
  // else: only SSSE3/AVX2 converters upstream (PSHUFB), not in this build.

  return blResultNothing;
}

bool _bitMatch(int x, int y) => (x & y) == y;

// bl::PixelConverter - Init - 8 From 8888
// =======================================

BLResult _init8From8888(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo si, int createFlags) {
  final BLPixelConverterCore d = self;

  final int commonFlags = di.flags & si.flags;
  if (_bitMatch(
      commonFlags, BLFormatFlags.kAlpha | BLFormatFlags.kByteAligned)) {
    d.bytesPerPixel = si.depth ~/ 8;
    d.alphaShift = si.shifts[3];
    return _initFuncGeneric(self, blConvertA8From8888);
  }

  return blResultNothing;
}

// bl::PixelConverter - Init - 8888 From 8
// =======================================

BLResult _init8888From8(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo si, int createFlags) {
  final int rgbMask = _calcRgbMask32(di);

  final BLPixelConverterCore d = self;
  d.zeroMask = 0xFFFFFFFF;

  if ((si.flags & BLFormatFlags.kAlpha) == 0) {
    // ?RGB32 <- L8.
    d.fillMask = ~rgbMask & 0xFFFFFFFF;
  } else if (_bitMatch(
      di.flags, BLFormatFlags.kAlpha | BLFormatFlags.kPremultiplied)) {
    // PRGB32 <- A8 - RGB channels are set to A, alpha channel is kept.
  } else if (_bitMatch(di.flags, BLFormatFlags.kAlpha)) {
    // ARGB32 <- A8 - RGB channels are set to 255, alpha channel is kept.
    d.fillMask = rgbMask;
  } else {
    // XRGB32 <- A8 - RGB channels are set to A, alpha channel is set to 255.
    d.fillMask = ~rgbMask & 0xFFFFFFFF;
  }

  return _initFuncGeneric(self, blConvert8888FromX8);
}

// bl::PixelConverter - Init - 8888 From 888
// =========================================

BLResult _init8888From888(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo si, int createFlags) {
  // This is only possible with SSSE3 and AVX2 enabled converters.
  return blResultNothing;
}

// bl::PixelConverter - Init - NativeFromForeign
// =============================================

BLResult _init8888FromForeign(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo si, int createFlags) {
  assert(di.depth == 32);
  assert((di.flags & BLFormatFlags.kByteAligned) != 0);

  if (di.rShift != 16 || di.gShift != 8 || di.bShift != 0) {
    return blResultNothing;
  }

  final BLPixelConverterCore d = self;

  final bool isSrcRGBA = (si.flags & BLFormatFlags.kAlpha) != 0;
  final bool isSrcPremultiplied =
      (si.flags & BLFormatFlags.kPremultiplied) != 0;
  final bool hasSrcHostBO = (si.flags & BLFormatFlags.kByteSwap) == 0;

  if (!isSrcRGBA) d.fillMask = 0xFF000000;

  for (int i = 0; i < 4; i++) {
    int size = si.sizes[i];
    int shift = si.shifts[i];

    d.masks[i] = 0;
    d.shifts[i] = shift;
    d.scale[i] = 0;

    if (size == 0) continue;

    // Discard all bits that are below 8 most significant ones.
    if (size > 8) {
      shift += size - 8;
      size = 8;
    }

    d.masks[i] = (1 << size) - 1;
    d.shifts[i] = shift;

    // Calculate a scale constant that will be used to expand bits in case
    // that the source contains less than 8 bits.
    int scale = 0x1;
    int scaledSize = size;

    while (scaledSize < 8) {
      scale = (scale << size) | 1;
      scaledSize += size;
    }

    // Shift scale in a way that it contains MSB of the mask and the right
    // position.
    final int scaledShift =
        _native32FromForeignShiftTable[i] - (scaledSize - 8);
    scale = (scale << scaledShift) & 0xFFFFFFFF;
    d.scale[i] = scale;
  }

  // Special case of converting LUM to RGB (TODO upstream).

  // Generic conversion.
  final BLPixelConverterFunc func;
  switch (si.depth) {
    case 16:
    case 24:
    case 32:
      final int size = si.depth ~/ 8;
      final int bo = hasSrcHostBO ? 0 : 1;
      if (isSrcPremultiplied) {
        func = _prgb32FromPrgbAny[size - 1][bo];
      } else if (isSrcRGBA) {
        func = _prgb32FromArgbAny[size - 1][bo];
      } else {
        func = _xrgb32FromXrgbAny[size - 1][bo];
      }
    default:
      return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  return _initFuncGeneric(self, func);
}

// bl::PixelConverter - Init - ForeignFromNative
// =============================================

BLResult _initForeignFrom8888(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo si, int createFlags) {
  assert(si.depth == 32);
  assert((si.flags & BLFormatFlags.kByteAligned) != 0);

  if (si.rShift != 16 || si.gShift != 8 || si.bShift != 0) {
    return blResultNothing;
  }

  if ((di.flags & BLFormatFlags.kIndexed) != 0) {
    // TODO upstream.
    return blMakeError(BLResultCode.kErrorNotImplemented);
  }

  final BLPixelConverterCore d = self;

  final bool isDstRGBA = (di.flags & BLFormatFlags.kAlpha) != 0;
  final bool isDstPremultiplied =
      (di.flags & BLFormatFlags.kPremultiplied) != 0;
  final bool hasDstHostBO = (di.flags & BLFormatFlags.kByteSwap) == 0;

  for (int i = 0; i < 4; i++) {
    int mask = 0;
    final int size = di.sizes[i];
    int shift = di.shifts[i];

    if (size != 0) {
      mask = (((1 << size) - 1) << shift) & 0xFFFFFFFF;
      shift = 32 - size - shift;
    }

    d.masks[i] = mask;
    d.shifts[i] = shift;
  }

  final BLPixelConverterFunc func;
  switch (di.depth) {
    case 16:
    case 24:
    case 32:
      final int size = di.depth ~/ 8;
      final int bo = hasDstHostBO ? 0 : 1;
      if (isDstPremultiplied) {
        func = _prgbAnyFromPrgb32[size - 1][bo];
      } else if (isDstRGBA) {
        func = _argbAnyFromPrgb32[size - 1][bo];
      } else {
        func = _xrgbAnyFromXrgb32[size - 1][bo];
      }
    default:
      return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  return _initFuncGeneric(self, func);
}

// bl::PixelConverter - Init - Multi-Step
// ======================================

BLResult _blConvertMultiStep(
    BLPixelConverterCore self,
    Uint8List dstData,
    int dstIndex,
    int dstStride,
    Uint8List srcData,
    int srcIndex,
    int srcStride,
    int w,
    int h,
    BLPixelConverterOptions? options) {
  final int intermediatePixelCount = self.intermediatePixelCount;

  final BLPixelConverterMultiStepContext ctx = self.ctx!;
  final Uint8List intermediateData = ctx.intermediate;
  final BLPixelConverterFunc srcToIntermediate = ctx.first.convertFunc;
  final BLPixelConverterFunc intermediateToDst = ctx.second.convertFunc;

  options ??= blPixelConverterDefaultOptions;
  final BLPixelConverterOptions workOpt = options.clone();

  if (w > intermediatePixelCount) {
    // Process part of the scanline at a time.
    int dstLine = dstIndex;
    int srcLine = srcIndex;

    final int baseOriginX = workOpt.origin.x;
    final int dstBytesPerPixel = self.dstBytesPerPixel;
    final int srcBytesPerPixel = self.srcBytesPerPixel;

    for (int y = h; y != 0; y--) {
      int i = w;

      workOpt.origin.x = baseOriginX;
      dstIndex = dstLine;
      srcIndex = srcLine;

      while (i != 0) {
        final int n = i < intermediatePixelCount ? i : intermediatePixelCount;

        srcToIntermediate(ctx.first, intermediateData, 0, 0, srcData, srcIndex,
            srcStride, n, 1, null);
        intermediateToDst(ctx.second, dstData, dstIndex, dstStride,
            intermediateData, 0, 0, n, 1, workOpt);

        dstIndex += n * dstBytesPerPixel;
        srcIndex += n * srcBytesPerPixel;
        workOpt.origin.x += n;

        i -= n;
      }

      dstLine += dstStride;
      srcLine += srcStride;
      workOpt.origin.y++;
    }

    return BLResultCode.kSuccess;
  } else if (h > intermediatePixelCount || w * h > intermediatePixelCount) {
    // Process at least one scanline at a time.
    for (int y = h; y != 0; y--) {
      srcToIntermediate(ctx.first, intermediateData, 0, 0, srcData, srcIndex,
          srcStride, w, 1, null);
      intermediateToDst(ctx.second, dstData, dstIndex, dstStride,
          intermediateData, 0, 0, w, 1, workOpt);

      dstIndex += dstStride;
      srcIndex += srcStride;
      workOpt.origin.y++;
    }

    return BLResultCode.kSuccess;
  } else {
    // Process all scanlines as the `intermediate_buffer` is large enough.
    final int intermediateStride = w * self.intermediateBytesPerPixel;
    srcToIntermediate(ctx.first, intermediateData, 0, intermediateStride,
        srcData, srcIndex, srcStride, w, h, null);
    return intermediateToDst(ctx.second, dstData, dstIndex, dstStride,
        intermediateData, 0, intermediateStride, w, h, workOpt);
  }
}

BLResult _initMultiStepInternal(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo intermediate, BLFormatInfo si) {
  final BLPixelConverterMultiStepContext ctx =
      BLPixelConverterMultiStepContext();

  BLResult result;
  const int customFlags = BLPixelConverterCreateFlags.kNoMultiStep;

  // Deviation (upstream bug, see the file comment): upstream initializes
  // `ctx->first` twice, the second call is meant for `ctx->second`.
  if ((result = blPixelConverterInitInternal(
              ctx.first, intermediate, si, customFlags)) !=
          BLResultCode.kSuccess ||
      (result = blPixelConverterInitInternal(
              ctx.second, di, intermediate, customFlags)) !=
          BLResultCode.kSuccess) {
    blPixelConverterReset(ctx.first);
    blPixelConverterReset(ctx.second);
    return result;
  }

  final BLPixelConverterCore d = self;
  d.dstBytesPerPixel = di.depth ~/ 8;
  d.srcBytesPerPixel = si.depth ~/ 8;
  d.intermediateBytesPerPixel = intermediate.depth ~/ 8;
  d.intermediatePixelCount =
      blPixelConverterMultiStepBufferSize ~/ d.intermediateBytesPerPixel;

  d._refCount = ctx._refCount;
  d.ctx = ctx;

  const int internalFlags = BLPixelConverterInternalFlags.kMultiStep |
      BLPixelConverterInternalFlags.kDynamicData;
  return _initFuncGeneric(self, _blConvertMultiStep, internalFlags);
}

BLResult _initMultiStep(BLPixelConverterCore self, BLFormatInfo di,
    BLFormatInfo si, int createFlags) {
  // We have foreign pixel formats on both input and output. This means that
  // we will create two converters and convert through a native pixel format.
  const int kA = BLFormatFlags.kAlpha;
  const int kP = BLFormatFlags.kPremultiplied;

  final int commonFlags = di.flags & si.flags;
  if ((commonFlags & BLFormatFlags.kRGB) != 0) {
    // Temporary format information.
    BLFormatInfo intermediate = blFormatInfo[BLFormat.kPRGB32].clone();
    if ((di.flags & (kA | kP)) == kA) {
      intermediate.clearFlags(BLFormatFlags.kPremultiplied);
    }
    if ((di.flags & kA) == 0 || (si.flags & kA) == 0) {
      intermediate = blFormatInfo[BLFormat.kXRGB32].clone();
    }
    return _initMultiStepInternal(self, di, intermediate, si);
  }

  return blResultNothing;
}

// bl::PixelConverter - Init - Internal
// ====================================

/// `bl_pixel_converter_init_internal()` - [di] and [si] must be sanitized.
BLResult blPixelConverterInitInternal(BLPixelConverterCore self,
    BLFormatInfo di, BLFormatInfo si, int createFlags) {
  BLResult r;
  final int commonFlags = di.flags & si.flags;

  // Convert - Indexed destination is not supported.
  if ((di.flags & BLFormatFlags.kIndexed) != 0) {
    return blMakeError(BLResultCode.kErrorNotImplemented);
  }

  // Convert - Any from Indexed.
  if ((si.flags & BLFormatFlags.kIndexed) != 0) {
    return _initIndexed(self, di, si, createFlags);
  }

  // Convert - MemCopy | Native | ShufB | Premultiply | Unpremultiply.
  if (di.depth == si.depth) {
    r = _initSimple(self, di, si, createFlags);
    if (r != blResultNothing) return r;
  }

  if (di.depth == 8 && si.depth == 32) {
    // Convert - A8 <- ARGB32|PRGB32.
    if (_bitMatch(
        commonFlags, BLFormatFlags.kAlpha | BLFormatFlags.kByteAligned)) {
      r = _init8From8888(self, di, si, createFlags);
      if (r != blResultNothing) return r;
    }
  }

  // Convert - ?RGB32 <- A8|L8.
  if (di.depth == 32 && si.depth == 8) {
    if (_bitMatch(commonFlags, BLFormatFlags.kByteAligned) &&
        (di.flags & BLFormatFlags.kRGB) != 0) {
      r = _init8888From8(self, di, si, createFlags);
      if (r != blResultNothing) return r;
    }
  }

  // Convert - ?RGB32 <- RGB24.
  if (di.depth == 32 && si.depth == 24) {
    if (_bitMatch(
        commonFlags, BLFormatFlags.kByteAligned | BLFormatFlags.kRGB)) {
      r = _init8888From888(self, di, si, createFlags);
      if (r != blResultNothing) return r;
    }
  }

  // Convert - ?RGB32 <- Foreign.
  if (di.depth == 32 && _bitMatch(di.flags, BLFormatFlags.kByteAligned)) {
    r = _init8888FromForeign(self, di, si, createFlags);
    if (r != blResultNothing) return r;
  }

  // Convert - Foreign <- ?RGB32.
  if (si.depth == 32 && _bitMatch(si.flags, BLFormatFlags.kByteAligned)) {
    r = _initForeignFrom8888(self, di, si, createFlags);
    if (r != blResultNothing) return r;
  }

  // Convert - Foreign <- Foreign.
  if ((createFlags & BLPixelConverterCreateFlags.kNoMultiStep) == 0) {
    r = _initMultiStep(self, di, si, createFlags);
    if (r != blResultNothing) return r;
  }

  // Probably extreme case that is not implemented.
  return blMakeError(BLResultCode.kErrorNotImplemented);
}
