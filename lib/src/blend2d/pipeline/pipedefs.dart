// Port of blend2d/pipeline/pipedefs_p.h and pipedefs.cpp (`bl::Pipeline`:
// fill/fetch types, `Signature`, `DispatchData`, `MaskCommand`,
// `ContextData`, `FillData`, `FetchData` and `FetchUtils`).
//
// Representation (C++ pointers and unions → Dart):
//
// - Pointers into pixel buffers are a `Uint8List` plus a byte index; strides
//   are in bytes (may be negative). [FetchPatternSourceData] and the
//   destination image ([ContextData.dst]) cache a `ByteData` view used for
//   32-bit pixel access (pixels are native-endian `uint32_t` upstream, the
//   port reads them as little-endian, which is what every supported host
//   uses).
// - `FillData` and `FetchData` are unions upstream; the Dart classes keep
//   every member as a separate field. Members shared by all union variants
//   (`box`, `alpha`) are single fields.
// - Analytic fill buffers (the analytic rasterizer's output, see
//   raster/analyticrasterizer_p.h): `BLBitWord` is 64-bit in the port
//   (`uintptr_t` upstream, see api.dart), so the shadow bit buffer is a
//   `Uint64List` (+ word index) with one bit per
//   [BLPipeGlobalConsts.kPixelsPerOneBit] cells in LSB order
//   (`PrivateBitWordOps`); cells are 32-bit coverage accumulations in a
//   `Uint32List` (+ cell index, upstream `uint32_t*`; the values are signed
//   deltas stored as `uint32_t`). Strides stay in bytes
//   like upstream (`bit_stride` must be a multiple of 8, `cell_stride` of 4).
// - 64-bit fixed point values (`PipeValue64`) are Dart ints (two's
//   complement, wrapping arithmetic like `uint64_t`). `float` members are
//   doubles that always hold float values.

import 'dart:typed_data';

import '../core/geometry.dart';
import '../core/gradient.dart';
import '../core/image.dart';
import '../core/matrix.dart';
import '../core/pattern.dart';
import '../core/result.dart';
import '../core/api.dart';
import '../support/math.dart';
import '../support/nativememory.dart';
import '../tables/tables.dart';

/// `BL_PIPE_PIXELS_PER_ONE_BIT` (see [BLPipeGlobalConsts.kPixelsPerOneBit]).
const int kBLPipePixelsPerOneBit = BLPipeGlobalConsts.kPixelsPerOneBit;

/// `BLPipeGlobalConsts` - global constants used by pipeline and affecting
/// also rasterizers.
abstract final class BLPipeGlobalConsts {
  /// How many pixels are represented by a single bit of a `BLBitWord`.
  ///
  /// This is a hardcoded value as it's required by both rasterizer and
  /// compositor. Before establishing `4` the values [4, 8, 16, 32] were
  /// tested. Candidates were `4` and `8` where `8` sometimes surpassed `4` in
  /// specific workloads, but `4` was stable across all tests.
  static const int kPixelsPerOneBit = 4;
}

/// `bl::Pipeline::A8Info` - 8-bit alpha constants used by the pipeline and
/// rasterizers.
abstract final class A8Info {
  static const int kShift = 8;
  static const int kScale = 1 << kShift;
  static const int kMask = kScale - 1;
}

/// `bl::Pipeline::FillType` - a unique id describing how a mask of each
/// composited pixel is calculated.
abstract final class FillType {
  /// None or uninitialized.
  static const int kNone = 0;

  /// Fill axis-aligned box.
  static const int kBoxA = 1;

  /// Fill mask command list.
  static const int kMask = 2;

  /// Fill analytic non-zero/even-odd.
  static const int kAnalytic = 3;

  /// Maximum value FillType can have.
  static const int kMaxValue = 3;
}

/// `bl::Pipeline::ExtendMode` - pipeline extend modes (non-combined).
abstract final class ExtendMode {
  /// Pad, same as `BL_EXTEND_MODE_PAD`.
  static const int kPad = 0;

  /// Repeat, same as `BL_EXTEND_MODE_REPEAT`.
  static const int kRepeat = 1;

  /// Reflect, same as `BL_EXTEND_MODE_REFLECT`.
  static const int kReflect = 2;

  /// Repeat-or-reflect (the same code-path for both cases).
  static const int kRoR = 3;

  static const int kMaxValue = 3;
}

/// `bl::Pipeline::MaskCommandType` (CMask must have the value 0... upstream
/// comment; `kEndOrRepeat` is zero).
abstract final class MaskCommandType {
  /// End or repeat (whether it repeats actually depends on repeat count,
  /// which is 1 for end).
  static const int kEndOrRepeat = 0;

  /// Constant mask.
  static const int kCMask = 1;

  /// Variable mask, already multiplied with global alpha.
  static const int kVMaskA8WithGA = 2;

  /// Variable mask, which was not multiplied with global alpha.
  static const int kVMaskA8WithoutGA = 3;

  static const int kMaxValue = 3;
}

/// `bl::Pipeline::FillRuleMask` - fill rule mask used during composition of
/// mask produced by analytic-rasterizer.
abstract final class FillRuleMask {
  static const int kNonZeroMask = 0xFFFFFFFF;
  static const int kEvenOddMask = 0x000001FF;
}

/// `bl::Pipeline::FetchType` - a unique id describing how pixels are
/// fetched (solid, patterns and gradients; RoR is a shortcut for
/// repeat-or-reflect - a universal fetcher for both).
abstract final class FetchType {
  /// Solid fetch.
  static const int kSolid = 0;

  /// Pattern {aligned} (blit) [Base].
  static const int kPatternAlignedBlit = 1;

  /// Pattern {aligned} (pad-x) [Base].
  static const int kPatternAlignedPad = 2;

  /// Pattern {aligned} (repeat-large-x) [Optimized].
  static const int kPatternAlignedRepeat = 3;

  /// Pattern {aligned} (ror-x) [Base].
  static const int kPatternAlignedRoR = 4;

  /// Pattern {frac-x} (pad-x) [Optimized].
  static const int kPatternFxPad = 5;

  /// Pattern {frac-x} (ror-x) [Optimized].
  static const int kPatternFxRoR = 6;

  /// Pattern {frac-y} (pad-x) [Optimized].
  static const int kPatternFyPad = 7;

  /// Pattern {frac-x} (ror-x) [Optimized].
  static const int kPatternFyRoR = 8;

  /// Pattern {frac-xy} (pad-x) [Base].
  static const int kPatternFxFyPad = 9;

  /// Pattern {frac-xy} (ror-x) [Base].
  static const int kPatternFxFyRoR = 10;

  /// Pattern {affine-nearest} (any) [Base].
  static const int kPatternAffineNNAny = 11;

  /// Pattern {affine-nearest} (any) [Optimized].
  static const int kPatternAffineNNOpt = 12;

  /// Pattern {affine-bilinear} (any) [Base].
  static const int kPatternAffineBIAny = 13;

  /// Pattern {affine-bilinear} (any) [Optimized].
  static const int kPatternAffineBIOpt = 14;

  /// Linear gradient (pad) [Base].
  static const int kGradientLinearNNPad = 15;

  /// Linear gradient (repeat or reflect) [Base].
  static const int kGradientLinearNNRoR = 16;

  /// Linear gradient (pad) [Dither].
  static const int kGradientLinearDitherPad = 17;

  /// Linear gradient (repeat or reflect) [Dither].
  static const int kGradientLinearDitherRoR = 18;

  /// Radial gradient (pad) [Base].
  static const int kGradientRadialNNPad = 19;

  /// Radial gradient (repeat or reflect) [Base].
  static const int kGradientRadialNNRoR = 20;

  /// Radial gradient (pad) [Dither].
  static const int kGradientRadialDitherPad = 21;

  /// Radial gradient (repeat or reflect) [Dither].
  static const int kGradientRadialDitherRoR = 22;

  /// Conic gradient (any) [Base].
  static const int kGradientConicNN = 23;

  /// Conic gradient (any) [Dither].
  static const int kGradientConicDither = 24;

  /// Maximum value of a valid FetchType.
  static const int kMaxValue = kGradientConicDither;

  /// Pixel pointer (special value, not a valid fetch type).
  static const int kPixelPtr = 25;

  /// Invalid fetch type (special value, signalizes error).
  static const int kFailure = 0xFF;

  static const int kPatternAnyFirst = kPatternAlignedBlit;
  static const int kPatternAnyLast = kPatternAffineBIOpt;

  static const int kPatternAlignedFirst = kPatternAlignedBlit;
  static const int kPatternAlignedLast = kPatternAlignedRoR;

  static const int kPatternUnalignedFirst = kPatternFxPad;
  static const int kPatternUnalignedLast = kPatternFxFyRoR;

  static const int kPatternFxFirst = kPatternFxPad;
  static const int kPatternFxLast = kPatternFxRoR;

  static const int kPatternFyFirst = kPatternFyPad;
  static const int kPatternFyLast = kPatternFyRoR;

  static const int kPatternFxFyFirst = kPatternFxFyPad;
  static const int kPatternFxFyLast = kPatternFxFyRoR;

  static const int kPatternSimpleFirst = kPatternAlignedBlit;
  static const int kPatternSimpleLast = kPatternFxFyRoR;

  static const int kPatternAffineFirst = kPatternAffineNNAny;
  static const int kPatternAffineLast = kPatternAffineBIOpt;

  static const int kGradientAnyFirst = kGradientLinearNNPad;
  static const int kGradientAnyLast = kGradientConicDither;

  static const int kGradientLinearFirst = kGradientLinearNNPad;
  static const int kGradientLinearLast = kGradientLinearDitherRoR;

  static const int kGradientRadialFirst = kGradientRadialNNPad;
  static const int kGradientRadialLast = kGradientRadialDitherRoR;

  static const int kGradientConicFirst = kGradientConicNN;
  static const int kGradientConicLast = kGradientConicDither;
}

/// `bl::Pipeline::FillFunc`.
typedef FillFunc = void Function(
    ContextData ctxData, FillData fillData, FetchData fetchData);

/// `bl::Pipeline::FetchFunc`.
typedef FetchFunc = void Function(
    ContextData ctxData, FillData fillData, FetchData fetchData);

/// `bl::Pipeline::Signature` - pipeline signature packed to a single
/// `uint32_t` value.
final class Signature {
  // Masks used by the Signature.
  //
  // Each mask represents one value in a signature. Each value describes a
  // part in a signature like format, composition operator, etc. All parts
  // packed together form a 32-bit integer that can be used to uniquely
  // describe the whole pipeline and can act as a key or hash-code in
  // pipeline function caches.
  static const int kMaskDstFormat = 0x0000000F; // (4 bits)
  static const int kMaskSrcFormat = 0x000000F0; // (4 bits)
  static const int kMaskCompOp = 0x00003F00; // (6 bits)
  static const int kMaskFillType = 0x0000C000; // (2 bits)
  static const int kMaskFetchType = 0x001F0000; // (5 bits)
  static const int kMaskPendingFlag = 0x80000000; // (1 bit)

  /// `bit_shift_of()` of each mask.
  static const int kShiftDstFormat = 0;
  static const int kShiftSrcFormat = 4;
  static const int kShiftCompOp = 8;
  static const int kShiftFillType = 14;
  static const int kShiftFetchType = 16;
  static const int kShiftPendingFlag = 31;

  /// Signature as a 32-bit value.
  int value;

  Signature([this.value = 0]);

  // Static Construction
  // -------------------

  /// Returns a signature only containing a DstFormat.
  static Signature fromDstFormat(int format) =>
      Signature(format << kShiftDstFormat);

  /// Returns a signature only containing a SrcFormat.
  static Signature fromSrcFormat(int format) =>
      Signature(format << kShiftSrcFormat);

  /// Returns a signature only containing a CompOp.
  static Signature fromCompOp(int compOp) => Signature(compOp << kShiftCompOp);

  /// Returns a signature only containing a FillType.
  static Signature fromFillType(int fillType) =>
      Signature(fillType << kShiftFillType);

  /// Returns a signature only containing a FetchType.
  static Signature fromFetchType(int fetchType) =>
      Signature(fetchType << kShiftFetchType);

  /// Returns a signature only containing a PendingFlag.
  static Signature fromPendingFlag(int flag) =>
      Signature((flag << kShiftPendingFlag) & 0xFFFFFFFF);

  bool equals(Signature other) => value == other.value;

  @override
  bool operator ==(Object other) => other is Signature && value == other.value;

  @override
  int get hashCode => value;

  Signature operator |(Signature other) => Signature(value | other.value);
  Signature operator ^(Signature other) => Signature(value ^ other.value);

  static int _shiftOf(int mask) => (mask & -mask).bitLength - 1;

  int getField(int mask) => (value & mask) >>> _shiftOf(mask);

  void setField(int mask, int v) {
    assert(v <= (mask >>> _shiftOf(mask)));
    value = (value & ~mask & 0xFFFFFFFF) | (v << _shiftOf(mask));
  }

  void addField(int mask, int v) {
    assert(v <= (mask >>> _shiftOf(mask)));
    value |= v << _shiftOf(mask);
  }

  /// Reset all values to zero (or to [v]).
  void reset([int v = 0]) => value = v;

  /// Reset all values to the `other` signature.
  void resetTo(Signature other) => value = other.value;

  /// Set the signature from a packed 32-bit integer.
  void setValue(int v) => value = v;

  /// Extracts destination pixel format from the signature.
  int get dstFormat => (value & kMaskDstFormat) >>> kShiftDstFormat;

  /// Extracts source pixel format from the signature.
  int get srcFormat => (value & kMaskSrcFormat) >>> kShiftSrcFormat;

  /// Extracts composition operator from the signature.
  int get compOp => (value & kMaskCompOp) >>> kShiftCompOp;

  /// Extracts sweep type from the signature.
  int get fillType => (value & kMaskFillType) >>> kShiftFillType;

  /// Extracts fetch type from the signature.
  int get fetchType => (value & kMaskFetchType) >>> kShiftFetchType;

  /// Extracts pending flag from the signature.
  bool get hasPendingFlag => (value & kMaskPendingFlag) != 0;

  bool get isSolid => (value & kMaskFetchType) == 0;

  bool get isGradient =>
      fetchType >= FetchType.kGradientAnyFirst &&
      fetchType <= FetchType.kGradientAnyLast;

  /// Add destination pixel format.
  void setDstFormat(int v) => setField(kMaskDstFormat, v);

  /// Add source pixel format.
  void setSrcFormat(int v) => setField(kMaskSrcFormat, v);

  /// Add clip mode.
  void setCompOp(int v) => setField(kMaskCompOp, v);

  /// Add sweep type.
  void setFillType(int v) => setField(kMaskFillType, v);

  /// Add fetch type.
  void setFetchType(int v) => setField(kMaskFetchType, v);

  // The following methods are used to build the signature. They use '|'
  // operator which doesn't clear the previous value, each function is
  // expected to be called only once when building a new signature.

  /// Combine with other signature.
  void add(int v) => value |= v;

  /// Combine with other signature.
  void addSignature(Signature other) => value |= other.value;

  void addDstFormat(int v) => addField(kMaskDstFormat, v);
  void addSrcFormat(int v) => addField(kMaskSrcFormat, v);
  void addCompOp(int v) => addField(kMaskCompOp, v);
  void addFillType(int v) => addField(kMaskFillType, v);
  void addFetchType(int v) => addField(kMaskFetchType, v);

  void addPendingBit(int v) =>
      value = (value | (v << kShiftPendingFlag)) & 0xFFFFFFFF;
  void clearPendingBit() => value &= ~kMaskPendingFlag & 0xFFFFFFFF;

  @override
  String toString() =>
      'Signature(0x${value.toRadixString(16).padLeft(8, '0')})';
}

/// `bl::Pipeline::DispatchData`.
final class DispatchData {
  FillFunc? fillFunc;
  FetchFunc? fetchFunc;

  /// Initializes the dispatch data.
  ///
  /// If both `fill_func_init` and `fetch_func_init` are non-null the
  /// pipeline would be two-stage, if `fetch_func` is null the pipeline would
  /// be one-stage. Typically JIT compiled pipelines are one-stage only (the
  /// fetch phase is inlined into the pipeline, but it's not a hard
  /// requirement).
  void init(FillFunc? fillFuncInit, [FetchFunc? fetchFuncInit]) {
    fillFunc = fillFuncInit;
    fetchFunc = fetchFuncInit;
    nativeFillFunc = 0;
    nativeSignature = 0;
  }

  /// The port's addition: the address of the native (JIT) `fill_func` that
  /// [fillFunc] calls (0 for Dart pipelines), so that native code can call
  /// the pipeline directly (the native band phase,
  /// doc/design_multithread.md), and the signature it was compiled for.
  int nativeFillFunc = 0;
  int nativeSignature = 0;

  /// Tests whether the dispatch data contains a one-stage pipeline.
  bool get isOneStage => fetchFunc == null;

  void assign(DispatchData other) {
    fillFunc = other.fillFunc;
    fetchFunc = other.fetchFunc;
    nativeFillFunc = other.nativeFillFunc;
    nativeSignature = other.nativeSignature;
  }
}

/// `bl::Pipeline::MaskCommand`.
final class MaskCommand {
  static const int kTypeBits = 3;
  static const int kTypeMask = 0x7;

  /// Start of the span, inclusive.
  int x0Raw = 0;

  /// End of the span combined with command type, exclusive.
  ///
  /// Most people would add type into _x0 member, however, it's not good for
  /// most micro-architectures as today's CPUs are speculative and not
  /// knowing X0 would cause a lot of frontend cycle stalls due to not
  /// knowing the index on load.
  int x1AndType = 0;

  /// `_value.data` - the mask value (CMask) or the byte index into
  /// [maskData] (VMask, upstream's `_value.ptr`).
  int value = 0;

  /// The buffer `_value.ptr` points into (VMask only).
  Uint8List? maskData;

  /// Added to [value] each time this command is processed by the filler.
  int maskAdvanceRaw = 0;

  int get type => x1AndType & kTypeMask;
  int get x0 => x0Raw;
  int get x1 => x1AndType >>> kTypeBits;

  int get repeatCount => x0Raw;
  void updateRepeatCount(int v) => x0Raw = v & 0xFFFFFFFF;

  bool get isConstMask => type == MaskCommandType.kCMask;

  int get maskValue => value & 0xFFFFFFFF;

  int get maskAdvance => maskAdvanceRaw;

  void initTypeAndSpan(int type, int x0, int x1) {
    assert(((x1 << kTypeBits) & 0xFFFFFFFF) >>> kTypeBits == x1);
    x0Raw = x0 & 0xFFFFFFFF;
    x1AndType = (type | (x1 << kTypeBits)) & 0xFFFFFFFF;
  }

  void initCMask(int cmdType, int x0, int x1, int maskValue) {
    initTypeAndSpan(cmdType, x0, x1);
    value = maskValue;
    maskData = null;
    maskAdvanceRaw = 0;
  }

  void initVMask(int type, int x0, int x1, Uint8List data, int dataIndex,
      [int maskAdvance = 0]) {
    initTypeAndSpan(type, x0, x1);
    maskData = data;
    value = dataIndex;
    maskAdvanceRaw = maskAdvance;
  }

  void initCMaskA8(int x0, int x1, int maskValue) =>
      initCMask(MaskCommandType.kCMask, x0, x1, maskValue);

  void initVMaskA8WithGA(int x0, int x1, Uint8List data, int dataIndex,
          [int maskAdvance = 0]) =>
      initVMask(
          MaskCommandType.kVMaskA8WithGA, x0, x1, data, dataIndex, maskAdvance);

  void initVMaskA8WithoutGA(int x0, int x1, Uint8List data, int dataIndex,
          [int maskAdvance = 0]) =>
      initVMask(MaskCommandType.kVMaskA8WithoutGA, x0, x1, data, dataIndex,
          maskAdvance);

  void initEnd() => initTypeAndSpan(MaskCommandType.kEndOrRepeat, 1, 0);

  void initRepeat([int nRepeat = 0xFFFFFFFF]) =>
      initTypeAndSpan(MaskCommandType.kEndOrRepeat, nRepeat, 0);
}

/// `bl::Pipeline::BoxUToMaskData` - data that is required to decompose a
/// BoxU fill into mask commands.
final class BoxUToMaskData {
  /// At most 4 commands per scanline, at most 3 distinct scanlines.
  final List<MaskCommand> maskCmd =
      List<MaskCommand>.generate(4 * 3, (int i) => MaskCommand());

  /// At most 32 bytes per scanline, at most 3 distinct scanlines.
  final Uint8List maskData = Uint8List(32 * 3);

  /// [maskData] as 64-bit words (the port's addition: whole scanline masks
  /// are written a word at a time, see [writeBoxUMaskToMaskBuffer]).
  late final Uint64List maskData64 =
      maskData.buffer.asUint64List(maskData.offsetInBytes, 32 * 3 ~/ 8);
}

/// `bl::Pipeline::ContextData`.
final class ContextData {
  final BLImageData dst = BLImageData();
  final BLPointI pixelOrigin = BLPointI();

  Uint8List? _bdData;
  ByteData? _bd;

  /// A `ByteData` view of `dst.pixel_data` (32-bit pixel access).
  ByteData get dstByteData {
    final Uint8List data = dst.pixelData!;
    if (!identical(data, _bdData)) {
      _bdData = data;
      _bd = ByteData.sublistView(data);
    }
    return _bd!;
  }

  Uint8List? _addressData;
  int _address = 0;

  /// `NativeMemory.addressOf(dst.pixelData)` (0 when the pixels are not
  /// native memory or there are none), cached for the buffer (the port's
  /// addition: JIT pipelines are called with the native address).
  int get dstDataAddress {
    final Uint8List? data = dst.pixelData;
    if (data == null) return 0;
    if (!identical(data, _addressData)) {
      _addressData = data;
      _address = NativeMemory.addressOf(data);
    }
    return _address;
  }

  void reset() {
    dst.reset();
    pixelOrigin.reset();
    _bdData = null;
    _bd = null;
    _addressData = null;
    _address = 0;
  }
}

/// `writeBoxUMaskToMaskBuffer()` - writes 32 bytes at [index]: four zero
/// bytes followed by 28 bytes of [m].
void writeBoxUMaskToMaskBuffer(Uint8List dst, int index, int m) {
  final int v = m & 0xFF;
  for (int i = 0; i < 4; i++) {
    dst[index + i] = 0;
  }
  for (int i = 4; i < 32; i++) {
    dst[index + i] = v;
  }
}

/// [writeBoxUMaskToMaskBuffer] on little endian hosts, a word at a time:
/// [dst] is the 64-bit view of the buffer and [index] a multiple of 8.
@pragma('vm:prefer-inline')
void _writeBoxUMaskToMaskBuffer64(Uint64List dst, int index, int m) {
  final int vvvv = (m & 0xFF) * 0x01010101;
  final int w = index >> 3;
  dst[w] = vvvv << 32;
  dst[w + 1] = vvvv | (vvvv << 32);
  dst[w + 2] = vvvv | (vvvv << 32);
  dst[w + 3] = vvvv | (vvvv << 32);
}

final bool _hostIsLittleEndian = Endian.host == Endian.little;

/// `bl::Pipeline::FillData` (union of `Common`, `BoxA`, `BoxU`, `Mask` and
/// `Analytic`).
final class FillData {
  // Common / BoxA / BoxU / Mask / Analytic
  // --------------------------------------

  /// Rectangle to fill / fill boundary.
  final BLBoxI box = BLBoxI();

  /// Alpha value (range depends on target pixel format).
  int alpha = 0;

  // BoxU
  // ----

  /// Masks of top, middle and bottom part of the rect (`masks[3]` must be
  /// zero as it's a sentinel for the pipeline).
  final Uint32List masks = Uint32List(4);

  /// Height of the middle (1) and last (2) masks.
  final Uint32List heights = Uint32List(2);

  /// Start width (from 1 to 3).
  int startWidth = 0;

  /// Inner width (from 0 to width).
  int innerWidth = 0;

  // Mask
  // ----

  /// Reserved for future use (padding) - shares storage with
  /// [fillRuleMask].
  int get reserved => fillRuleMask;
  set reserved(int v) => fillRuleMask = v;

  /// The first mask command to process (`mask_command_data`): a list and
  /// the index of the first command.
  List<MaskCommand> maskCommandData = const <MaskCommand>[];
  int maskCommandIndex = 0;

  // Analytic
  // --------

  /// All ones if NonZero or 0x01FF if EvenOdd.
  int fillRuleMask = 0;

  /// Shadow bit-buffer (marks a group of cells which are non-zero).
  Uint64List bits = _emptyBits;

  /// `bit_top_ptr` (word index into [bits]).
  int bitTopPtr = 0;

  /// Bit-buffer stride (in bytes).
  int bitStride = 0;

  /// Cell buffer.
  Uint32List cells = _emptyCells;

  /// `cell_top_ptr` (index into [cells]).
  int cellTopPtr = 0;

  /// Cell stride (in bytes).
  int cellStride = 0;

  /// The port's addition: whether the words of [bits] are MSB-first (the
  /// rasterizer wrote them in the order of the JIT pipelines of non-x86
  /// hosts, see `AnalyticRasterizer.bitsMsb`); LSB-first otherwise.
  bool bitsMsb = false;

  static final Uint64List _emptyBits = Uint64List(0);
  static final Uint32List _emptyCells = Uint32List(0);

  Uint64List? _bitsAddressList;
  int _bitsAddress = 0;
  Uint32List? _cellsAddressList;
  int _cellsAddress = 0;

  /// `NativeMemory.addressOf(bits)`, cached for the buffer (the port's
  /// addition, see `ContextData.dstDataAddress`).
  int get bitsAddress {
    final Uint64List list = bits;
    if (!identical(list, _bitsAddressList)) {
      _bitsAddressList = list;
      _bitsAddress = NativeMemory.addressOf(list);
    }
    return _bitsAddress;
  }

  /// `NativeMemory.addressOf(cells)`, cached for the buffer.
  int get cellsAddress {
    final Uint32List list = cells;
    if (!identical(list, _cellsAddressList)) {
      _cellsAddressList = list;
      _cellsAddress = NativeMemory.addressOf(list);
    }
    return _cellsAddress;
  }

  /// `reset()` - zeroes all members.
  void reset() {
    box.reset();
    alpha = 0;
    masks.fillRange(0, 4, 0);
    heights.fillRange(0, 2, 0);
    startWidth = 0;
    innerWidth = 0;
    maskCommandData = const <MaskCommand>[];
    maskCommandIndex = 0;
    fillRuleMask = 0;
    bits = _emptyBits;
    bitTopPtr = 0;
    bitStride = 0;
    cells = _emptyCells;
    cellTopPtr = 0;
    cellStride = 0;
    bitsMsb = false;
  }

  // Init
  // ----

  /// `init_box_a_8bpc()`.
  bool initBoxA8bpc(int alpha, int x0, int y0, int x1, int y1) {
    // The rendering engine should never pass out-of-range alpha.
    assert(alpha <= 255);

    // The rendering engine should never pass invalid box to the pipeline.
    assert(x0 < x1);
    assert(y0 < y1);

    this.alpha = alpha;
    box.reset(x0, y0, x1, y1);

    return true;
  }

  /// `init_box_u_8bpc_t<double>()`.
  bool initBoxU8bpcT(int alpha, double x0, double y0, double x1, double y1,
          BoxUToMaskData maskData) =>
      initBoxU8bpc24x8(
          alpha,
          Math.truncToInt(x0 * 256.0),
          Math.truncToInt(y0 * 256.0),
          Math.truncToInt(x1 * 256.0),
          Math.truncToInt(y1 * 256.0),
          maskData);

  /// `init_box_u_8bpc_24x8()`.
  bool initBoxU8bpc24x8(
      int alpha, int x0, int y0, int x1, int y1, BoxUToMaskData maskData) {
    // The rendering engine should never pass out-of-range alpha.
    assert(alpha <= 255);

    // The rendering engine should never pass invalid box to the pipeline.
    assert(x0 < x1);
    assert(y0 < y1);

    const int kInnerAlignment = 8;
    const int kMaskScanlineWidth = 32;
    const int kMaxMaskOnlyWidth = 20;

    const int m32 = 0xFFFFFFFF;

    int ax0 = (x0 & m32) >>> 8;
    final int ay0 = (y0 & m32) >>> 8;
    final int ax1 = ((x1 + 0xFF) & m32) >>> 8;
    final int ay1 = ((y1 + 0xFF) & m32) >>> 8;

    int fx0 = x0 & 0xFF;
    int fy0 = y0 & 0xFF;
    final int fx1 = ((x1 - 1) & 0xFF) + 1;
    final int fy1 = ((y1 - 1) & 0xFF) + 1;

    int w = (ax1 - ax0) & m32;
    final int h = (ay1 - ay0) & m32;

    fy0 = ((h == 1 ? fy1 : 256) - fy0) & m32;

    final int fy0A = (fy0 * alpha) & m32;
    final int fy1A = (fy1 * alpha) & m32;

    final List<MaskCommand> cmds = maskData.maskCmd;
    int maskCmd = 0;
    final Uint8List maskBuf = maskData.maskData;
    int maskPtr = 0;

    this.alpha = 0xFF;
    box.reset(ax0, ay0, ax0 + w, ay0 + h);
    maskCommandData = cmds;
    maskCommandIndex = 0;

    // Special cases first - smaller the rectangle => greater the overhead
    // per pixel if we do unnecessary work.
    if (w == 1) {
      // If the rectangle has 1 pixel width, we have to sum fx0 and fx1 to
      // calculate the mask value. This is not needed for a regular case in
      // which the width is greater than 1 - in that case there are always
      // two bordering pixels, which masks are calculated separately.
      fx0 = (fx1 - fx0) & m32;

      final int m0 = ((fx0 * fy0A) & m32) >>> 16;
      cmds[maskCmd + 0].initCMaskA8(ax0, ax1, m0);
      cmds[maskCmd + 1].initEnd();

      if (h == 1) return m0 != 0;

      maskCmd += m0 != 0 ? 2 : 0;
      box.y0 += m0 == 0 ? 1 : 0;

      final int m1 = ((fx0 * alpha) & m32) >>> 8;
      cmds[maskCmd + 0].initCMaskA8(ax0, ax1, m1);
      cmds[maskCmd + 1].initRepeat(h - 2);
      maskCmd += h > 2 ? 2 : 0;

      final int m2 = ((fx0 * fy1A) & m32) >>> 16;
      cmds[maskCmd + 0].initCMaskA8(ax0, ax1, m2);
      cmds[maskCmd + 1].initEnd();

      box.y1 -= m2 == 0 ? 1 : 0;
      return box.y0 < box.y1 && m1 != 0;
    }

    // Common case - if width > 1 then we don't have to worry about fx0 and
    // fx1 - both represent a different pixel.
    final int m0x1 = fy0A >>> 8;
    final int m1x1 = alpha;
    final int m2x1 = fy1A >>> 8;

    fx0 = 256 - fx0;

    if ((fx0 & fx1) == 256) {
      // If the rectangle doesn't have a fractional X0/X1 then each scanline
      // would only need a single CMask command instead of either VMask or
      // [VMask, CMask, VMask] sequence.
      cmds[maskCmd + 0].initCMaskA8(ax0, ax1, m0x1);
      cmds[maskCmd + 1].initEnd();
      maskCmd += m0x1 != 0 ? 2 : 0;
      box.y0 += m0x1 == 0 ? 1 : 0;

      cmds[maskCmd + 0].initCMaskA8(ax0, ax1, m1x1);
      cmds[maskCmd + 1].initRepeat(h - 2);
      maskCmd += h > 2 ? 2 : 0;

      cmds[maskCmd + 0].initCMaskA8(ax0, ax1, m2x1);
      cmds[maskCmd + 1].initEnd();
      box.y1 -= m2x1 == 0 ? 1 : 0;

      return box.y0 < box.y1;
    }

    final int m0x0 = ((fx0 * fy0A) & m32) >>> 16;
    final int m0x2 = ((fx1 * fy0A) & m32) >>> 16;
    final int m1x0 = ((fx0 * alpha) & m32) >>> 8;
    final int m1x2 = ((fx1 * alpha) & m32) >>> 8;
    final int m2x0 = ((fx0 * fy1A) & m32) >>> 16;
    final int m2x2 = ((fx1 * fy1A) & m32) >>> 16;

    if (_hostIsLittleEndian) {
      // `maskPtr` is 0 here.
      final Uint64List maskBuf64 = maskData.maskData64;
      _writeBoxUMaskToMaskBuffer64(maskBuf64, kMaskScanlineWidth * 0, m0x1);
      _writeBoxUMaskToMaskBuffer64(maskBuf64, kMaskScanlineWidth * 1, m1x1);
      _writeBoxUMaskToMaskBuffer64(maskBuf64, kMaskScanlineWidth * 2, m2x1);
    } else {
      writeBoxUMaskToMaskBuffer(
          maskBuf, maskPtr + kMaskScanlineWidth * 0, m0x1);
      writeBoxUMaskToMaskBuffer(
          maskBuf, maskPtr + kMaskScanlineWidth * 1, m1x1);
      writeBoxUMaskToMaskBuffer(
          maskBuf, maskPtr + kMaskScanlineWidth * 2, m2x1);
    }
    maskBuf[maskPtr + kMaskScanlineWidth * 0 + 4] = m0x0;
    maskBuf[maskPtr + kMaskScanlineWidth * 1 + 4] = m1x0;
    maskBuf[maskPtr + kMaskScanlineWidth * 2 + 4] = m2x0;

    maskPtr += 4;
    // `IntOps::align_up_diff(w, 4)`.
    int wAlign = (-w) & 3;

    if (wAlign > ax0) wAlign = 0;

    ax0 -= wAlign;
    w += wAlign;
    maskPtr -= wAlign;

    if (w <= kMaxMaskOnlyWidth) {
      maskBuf[maskPtr + kMaskScanlineWidth * 0 + w - 1] = m0x2;
      maskBuf[maskPtr + kMaskScanlineWidth * 1 + w - 1] = m1x2;
      maskBuf[maskPtr + kMaskScanlineWidth * 2 + w - 1] = m2x2;

      cmds[maskCmd + 0].initVMaskA8WithGA(
          ax0, ax1, maskBuf, maskPtr + kMaskScanlineWidth * 0, 0);
      cmds[maskCmd + 1].initEnd();
      maskCmd += m0x1 != 0 ? 2 : 0;

      box.y0 += m0x1 == 0 ? 1 : 0;

      cmds[maskCmd + 0].initVMaskA8WithGA(
          ax0, ax1, maskBuf, maskPtr + kMaskScanlineWidth * 1, 0);
      cmds[maskCmd + 1].initRepeat(h - 2);
      maskCmd += h > 2 ? 2 : 0;

      cmds[maskCmd + 0].initVMaskA8WithGA(
          ax0, ax1, maskBuf, maskPtr + kMaskScanlineWidth * 2, 0);
      cmds[maskCmd + 1].initEnd();
      box.y1 -= m2x1 == 0 ? 1 : 0;

      return box.y0 < box.y1;
    } else {
      // `IntOps::align_down(w - 5, kInnerAlignment)`.
      final int innerWidth = ((w - 5) & m32) & ~(kInnerAlignment - 1);
      final int innerEnd = ax0 + 4 + innerWidth;
      final int tailWidth = ax1 - innerEnd;

      final int maskTail = maskPtr + 16 - tailWidth;

      maskBuf[maskPtr + kMaskScanlineWidth * 0 + 15] = m0x2;
      maskBuf[maskPtr + kMaskScanlineWidth * 1 + 15] = m1x2;
      maskBuf[maskPtr + kMaskScanlineWidth * 2 + 15] = m2x2;

      cmds[maskCmd + 0].initVMaskA8WithGA(
          ax0, ax0 + 4, maskBuf, maskPtr + kMaskScanlineWidth * 0, 0);
      cmds[maskCmd + 1].initCMaskA8(ax0 + 4, innerEnd, m0x1);
      cmds[maskCmd + 2].initVMaskA8WithGA(
          innerEnd, ax1, maskBuf, maskTail + kMaskScanlineWidth * 0, 0);
      cmds[maskCmd + 3].initEnd();
      maskCmd += m0x1 != 0 ? 4 : 0;
      box.y0 += m0x1 == 0 ? 1 : 0;

      cmds[maskCmd + 0].initVMaskA8WithGA(
          ax0, ax0 + 4, maskBuf, maskPtr + kMaskScanlineWidth * 1, 0);
      cmds[maskCmd + 1].initCMaskA8(ax0 + 4, innerEnd, m1x1);
      cmds[maskCmd + 2].initVMaskA8WithGA(
          innerEnd, ax1, maskBuf, maskTail + kMaskScanlineWidth * 1, 0);
      cmds[maskCmd + 3].initRepeat(h - 2);
      maskCmd += h > 2 ? 4 : 0;

      cmds[maskCmd + 0].initVMaskA8WithGA(
          ax0, ax0 + 4, maskBuf, maskPtr + kMaskScanlineWidth * 2, 0);
      cmds[maskCmd + 1].initCMaskA8(ax0 + 4, innerEnd, m2x1);
      cmds[maskCmd + 2].initVMaskA8WithGA(
          innerEnd, ax1, maskBuf, maskTail + kMaskScanlineWidth * 2, 0);
      cmds[maskCmd + 3].initEnd();
      box.y1 -= m2x1 == 0 ? 1 : 0;

      return box.y0 < box.y1;
    }
  }

  /// `init_mask_a()`.
  void initMaskA(int alpha, int x0, int y0, int x1, int y1,
      List<MaskCommand> maskCommandData,
      [int maskCommandIndex = 0]) {
    this.alpha = alpha;
    box.reset(x0, y0, x1, y1);
    this.maskCommandData = maskCommandData;
    this.maskCommandIndex = maskCommandIndex;
  }

  /// `init_analytic()`.
  bool initAnalytic(int alpha, int fillRule, Uint64List bits, int bitTopPtr,
      int bitStride, Uint32List cells, int cellTopPtr, int cellStride) {
    this.alpha = alpha;
    fillRuleMask = fillRule == BLFillRule.kNonZero
        ? FillRuleMask.kNonZeroMask
        : FillRuleMask.kEvenOddMask;
    this.bits = bits;
    this.bitTopPtr = bitTopPtr;
    this.bitStride = bitStride;
    this.cells = cells;
    this.cellTopPtr = cellTopPtr;
    this.cellStride = cellStride;
    bitsMsb = false;

    return true;
  }
}

// Pipeline - FetchData
// ====================

/// `FetchData::Solid`.
final class FetchSolidData {
  /// 64-bit ARGB, premultiplied (its low 32 bits are `prgb32`).
  int prgb64 = 0;

  /// 32-bit ARGB, premultiplied.
  int get prgb32 => prgb64 & 0xFFFFFFFF;
  set prgb32(int v) => prgb64 = (prgb64 & ~0xFFFFFFFF) | (v & 0xFFFFFFFF);

  /// Reserved in case 32-bit data is used.
  int get reserved32 => (prgb64 >>> 32) & 0xFFFFFFFF;
  set reserved32(int v) =>
      prgb64 = (prgb64 & 0xFFFFFFFF) | ((v & 0xFFFFFFFF) << 32);
}

/// `FetchData::Pattern::SourceData` - source image data.
final class FetchPatternSourceData {
  /// `pixel_data` (buffer and byte index of the first scanline).
  Uint8List pixelData = _emptyData;
  int pixelOffset = 0;

  /// Stride in bytes.
  int stride = 0;

  final BLSizeI size = BLSizeI();

  Uint8List? _bdData;
  ByteData? _bd;

  /// A `ByteData` view of [pixelData] (32-bit pixel access).
  ByteData get byteData {
    final Uint8List data = pixelData;
    if (!identical(data, _bdData)) {
      _bdData = data;
      _bd = ByteData.sublistView(data);
    }
    return _bd!;
  }

  Uint8List? _addressData;
  int _address = 0;

  /// Primes [dataAddress] with the known [address] of [data].
  void setDataAddress(Uint8List data, int address) {
    _addressData = data;
    _address = address;
  }

  /// `NativeMemory.addressOf(pixelData)` (0 when the pixels are not native
  /// memory), cached for the buffer (the port's addition, see
  /// `ContextData.dstDataAddress`).
  int get dataAddress {
    final Uint8List data = pixelData;
    if (!identical(data, _addressData)) {
      _addressData = data;
      _address = NativeMemory.addressOf(data);
    }
    return _address;
  }

  static final Uint8List _emptyData = Uint8List(0);
}

/// `FetchData::Pattern::VertExtendData` - extend data used by pipelines to
/// handle vertical PAD, REPEAT, and REFLECT extend modes dynamically.
final class FetchPatternVertExtendData {
  /// Stride and alternative stride:
  ///
  ///   - PAD    : [src.stride, 0]
  ///   - REPEAT : [src.stride, src.stride]
  ///   - REFLECT: [src.stride,-src.stride]
  final Int64List stride = Int64List(2);

  /// Y-stop and alternative y-stop:
  ///
  ///   - PAD    : [src.size.h, 0]
  ///   - REPEAT : [src.size.h, src.size.h]
  ///   - REFLECT: [src.size.h, src.size.h]
  final Int64List yStop = Int64List(2);

  /// Offset that is applied to Y variable when the scanline reaches a local
  /// y-stop (0 in PAD case and `src.size.h` in REPEAT or REFLECT case).
  int yRewindOffset = 0;

  /// Offset that is applied to pixel data when the scanline reaches a local
  /// y-stop (0 in PAD or REFLECT case, and `src.size.h - 1 * stride` in
  /// REPEAT case).
  int pixelPtrRewindOffset = 0;
}

/// `FetchData::Pattern::Simple` - simple pattern data (only identity or
/// translation matrix). `FetchData::Pattern::AlignedBlit` (`tx`, `ty`)
/// shares the first two members.
final class FetchPatternSimpleData {
  /// Translate by x/y (inverted).
  int tx = 0;
  int ty = 0;

  /// Repeat/Reflect w/h.
  int rx = 0;
  int ry = 0;

  /// Safe X increments by 1..16 (fetchN) - a `ModuloTable` (16 bytes).
  Uint8List ix = Uint8List(16);

  /// 9-bit or 17-bit weight at [0, 0] (A).
  int wa = 0;

  /// 9-bit or 17-bit weight at [1, 0] (B).
  int wb = 0;

  /// 9-bit or 17-bit weight at [0, 1] (C).
  int wc = 0;

  /// 9-bit or 17-bit weight at [1, 1] (D).
  int wd = 0;

  /// Vertical extend data.
  final FetchPatternVertExtendData vExtendData = FetchPatternVertExtendData();
}

/// `FetchData::Pattern::Affine` - affine pattern data.
final class FetchPatternAffineData {
  /// Single X/Y step in X direction.
  int xx = 0;
  int xy = 0;

  /// Single X/Y step in Y direction.
  int yx = 0;
  int yy = 0;

  /// Pattern offset at [0, 0].
  int tx = 0;
  int ty = 0;

  /// Pattern overflow check.
  int ox = 0;
  int oy = 0;

  /// Pattern overflow correction (repeat/reflect).
  int rx = 0;
  int ry = 0;

  /// Two X/Y steps in X direction, used by `fetch4()`.
  int xx2 = 0;
  int xy2 = 0;

  /// Pattern padding minimum (0 for PAD, INT32_MIN for other modes).
  int minX = 0;
  int minY = 0;

  /// Pattern padding maximum (width-1 and height-1).
  int maxX = 0;
  int maxY = 0;

  /// Correction X/Y values in case that max_x/max_y was exceeded (PAD,
  /// BILINEAR).
  int corX = 0;
  int corY = 0;

  /// Repeated tile width/height (doubled if reflected).
  double tw = 0.0;
  double th = 0.0;

  /// The union of `int16_t addr_mul16[2]` and `int32_t addr_mul32[2]` as
  /// two raw 32-bit words.
  final Uint32List addrMul = Uint32List(2);
}

/// `FetchData::Pattern` - pattern fetch data.
final class FetchPatternData {
  /// Source image data.
  final FetchPatternSourceData src = FetchPatternSourceData();

  /// Simple pattern data.
  final FetchPatternSimpleData simple = FetchPatternSimpleData();

  /// Affine pattern data.
  final FetchPatternAffineData affine = FetchPatternAffineData();
}

/// `FetchData::Gradient::LUT` - precomputed lookup table, used by all
/// gradient fetchers.
final class FetchGradientLut {
  /// Pixel data, array of either 32-bit or 64-bit pixels (see
  /// pixelops/interpolation.dart for the layout).
  Uint32List data = _emptyLut;

  /// Number of pixels stored in `data`, must be a power of 2.
  int size = 0;

  /// The gradient's `BLGradientLUT` that [data] belongs to, when known (the
  /// port's addition): such a LUT never changes, so JIT pipeline calls copy
  /// it to native memory only when it differs from the last one copied.
  BLGradientLUT? owner;

  static final Uint32List _emptyLut = Uint32List(0);
}

/// `FetchData::Gradient::Linear` - linear gradient data.
final class FetchGradientLinearData {
  /// Gradient offset of the pixel at [0, 0] (`pt[2]`).
  int pt0 = 0;
  int pt1 = 0;

  /// One Y step.
  int dy = 0;

  /// One X step.
  int dt = 0;

  /// Maximum index value taking into account pad, repeat, and reflection -
  /// `(repeated_or_reflected_size - 1)`.
  int maxi = 0;

  /// Repeat/Reflect mask to apply to index (either `reflected_size - 1` or
  /// `zero`).
  int rori = 0;
}

/// `FetchData::Gradient::Radial` - radial gradient data.
final class FetchGradientRadialData {
  /// Gradient X/Y offsets at [0, 0].
  double tx = 0.0;
  double ty = 0.0;

  /// Gradient X/Y increments (vertical).
  double yx = 0.0;
  double yy = 0.0;

  double amul4 = 0.0;
  double inv2a = 0.0;
  double sqFr = 0.0;
  double sqInv2a = 0.0;

  double b0 = 0.0;
  double dd0 = 0.0;
  double by = 0.0;
  double ddy = 0.0;

  /// `float f32_ddd`.
  double f32Ddd = 0.0;

  /// `float f32_bd`.
  double f32Bd = 0.0;

  int maxi = 0;
  int rori = 0;
}

/// `FetchData::Gradient::Conic` - conic gradient data.
final class FetchGradientConicData {
  /// Gradient X/Y offsets of the pixel at [0, 0].
  double tx = 0.0;
  double ty = 0.0;

  /// Gradient X/Y increments (vertical).
  double yx = 0.0;
  double yy = 0.0;

  /// Atan approximation coefficients (`float q_coeff[4]`).
  final Float64List qCoeff = Float64List(4);

  /// Table size divided by 1, 2, and 4 (`float n_div_1_2_4[3]`).
  final Float64List nDiv124 = Float64List(3);

  /// Angle offset (float).
  double offset = 0.0;

  /// Gradient X increment (horizontal, float).
  ///
  /// There is no Y increment in X direction as the transformation matrix has
  /// been rotated in a way to make it zero, which simplifies computation
  /// requirements per pixel.
  double xx = 0.0;

  /// Maximum index value - `lut.size - 1`.
  int maxi = 0;

  /// Repeat mask to apply to index.
  int rori = 0;
}

/// `FetchData::Gradient` - gradient fetch data.
final class FetchGradientData {
  /// Precomputed lookup table.
  final FetchGradientLut lut = FetchGradientLut();

  /// Linear gradient specific data.
  final FetchGradientLinearData linear = FetchGradientLinearData();

  /// Radial gradient specific data.
  final FetchGradientRadialData radial = FetchGradientRadialData();

  /// Conic gradient specific data.
  final FetchGradientConicData conic = FetchGradientConicData();
}

/// `bl::Pipeline::FetchData` - pipeline fetch data (union of solid, pattern
/// and gradient data).
final class FetchData {
  /// Solid fetch data.
  final FetchSolidData solid = FetchSolidData();

  /// Pattern fetch data.
  final FetchPatternData pattern = FetchPatternData();

  /// Gradient fetch data.
  final FetchGradientData gradient = FetchGradientData();
}

// Pipeline - FetchUtils
// =====================

/// `bl::Pipeline::FetchUtils`.
abstract final class FetchUtils {
  /// `init_image_source()`.
  static void initImageSource(FetchPatternData fetchData, Uint8List pixelData,
      int pixelOffset, int stride, int w, int h) {
    fetchData.src.pixelData = pixelData;
    fetchData.src.pixelOffset = pixelOffset;
    fetchData.src.stride = stride;
    fetchData.src.size.reset(w, h);
  }

  /// `init_pattern_blit()`.
  static Signature initPatternBlit(FetchPatternData fetchData, int x, int y) {
    fetchData.simple.tx = x;
    fetchData.simple.ty = y;
    fetchData.simple.rx = 0;
    fetchData.simple.ry = 0;
    return Signature.fromFetchType(FetchType.kPatternAlignedBlit);
  }

  // Pipeline - FetchData - Extend Modes
  // -----------------------------------

  static int _extendXFromExtendMode(int extendMode) {
    assert(extendMode <= BLExtendMode.kComplexMaxValue);

    const int kTable = (BLExtendMode.kPad << 0) | // [pad-x     pad-y    ]
        (BLExtendMode.kRepeat << 2) | //           [repeat-x  repeat-y ]
        (BLExtendMode.kReflect << 4) | //          [reflect-x reflect-y]
        (BLExtendMode.kPad << 6) | //              [pad-x     repeat-y ]
        (BLExtendMode.kPad << 8) | //              [pad-x     reflect-y]
        (BLExtendMode.kRepeat << 10) | //          [repeat-x  pad-y    ]
        (BLExtendMode.kRepeat << 12) | //          [repeat-x  reflect-y]
        (BLExtendMode.kReflect << 14) | //         [reflect-x pad-y    ]
        (BLExtendMode.kReflect << 16); //          [reflect-x repeat-y ]
    return (kTable >>> (extendMode * 2)) & 0x3;
  }

  static int _extendYFromExtendMode(int extendMode) {
    assert(extendMode <= BLExtendMode.kComplexMaxValue);

    const int kTable = (BLExtendMode.kPad << 0) | // [pad-x     pad-y    ]
        (BLExtendMode.kRepeat << 2) | //           [repeat-x  repeat-y ]
        (BLExtendMode.kReflect << 4) | //          [reflect-x reflect-y]
        (BLExtendMode.kRepeat << 6) | //           [pad-x     repeat-y ]
        (BLExtendMode.kReflect << 8) | //          [pad-x     reflect-y]
        (BLExtendMode.kPad << 10) | //             [repeat-x  pad-y    ]
        (BLExtendMode.kReflect << 12) | //         [repeat-x  reflect-y]
        (BLExtendMode.kPad << 14) | //             [reflect-x pad-y    ]
        (BLExtendMode.kRepeat << 16); //           [reflect-x repeat-y ]
    return (kTable >>> (extendMode * 2)) & 0x3;
  }

  // Pipeline - FetchData - Init Pattern
  // -----------------------------------

  /// C's `int %` (truncated) on 32-bit values.
  static int _rem32(int a, int b) => a.remainder(b);

  static Signature _initPatternTxTy(FetchPatternData fetchData, int fetchBase,
      int extendMode, int txIn, int tyIn, bool isFractional) {
    int tx = txIn;
    int ty = tyIn;
    int extendX = _extendXFromExtendMode(extendMode);
    int extendY = _extendYFromExtendMode(extendMode);
    int ixIndex = 17;

    int rx = 0;
    int ry = 0;

    // If the pattern width/height is 1 all extend modes produce the same
    // output. However, it's safer to just set it to PAD as FetchPatternPart
    // requires `width` to be equal or greater than 2 if the extend mode is
    // REPEAT or REFLECT.
    if (fetchData.src.size.w <= 1) extendX = BLExtendMode.kPad;
    if (fetchData.src.size.h <= 1) extendY = BLExtendMode.kPad;

    if (extendX >= BLExtendMode.kRepeat) {
      final bool isReflect = extendX == BLExtendMode.kReflect;

      rx = (fetchData.src.size.w << (isReflect ? 1 : 0)).toSigned(32);
      if ((tx & 0xFFFFFFFF) >= (rx & 0xFFFFFFFF)) tx = _rem32(tx, rx);
      if (tx < 0) tx += rx;

      // In extreme cases, when `rx` is very small, fetch4()/fetch8()
      // functions may overflow `x` if they increment more than they can fix
      // by subtracting `rw` in case of overflow (and overflow happens as it's
      // used to start over). To fix this and simplify the compiled code we
      // simply precalculate these constants so they are always safe.
      ixIndex = blMinInt(rx & 0xFFFFFFFF, 17);

      // Don't specialize `Repeat vs Reflect` when we are not pixel aligned.
      if (isFractional) extendX = 1; // TODO: Naming...
    }

    // Setup v_extend_data initially for PADding, then refine in
    // REPEAT|REFLECT case.
    final FetchPatternVertExtendData extData = fetchData.simple.vExtendData;
    extData.stride[0] = fetchData.src.stride;
    extData.stride[1] = 0;
    extData.yStop[0] = fetchData.src.size.h & 0xFFFFFFFF;
    extData.yStop[1] = 0;
    extData.yRewindOffset = 0;
    extData.pixelPtrRewindOffset =
        (extendY != BLExtendMode.kRepeat ? 0 : (fetchData.src.size.h - 1)) *
            fetchData.src.stride;

    if (extendY >= BLExtendMode.kRepeat) {
      ry = (fetchData.src.size.h << (extendY == BLExtendMode.kReflect ? 1 : 0))
          .toSigned(32);
      if ((ty & 0xFFFFFFFF) >= (ry & 0xFFFFFFFF)) ty = _rem32(ty, ry);
      if (ty < 0) ty += ry;

      extData.stride[1] = (extendY == BLExtendMode.kRepeat)
          ? fetchData.src.stride
          : -fetchData.src.stride;
      extData.yStop[1] = fetchData.src.size.h & 0xFFFFFFFF;
      extData.yRewindOffset = fetchData.src.size.h & 0xFFFFFFFF;
    }

    fetchData.simple.tx = tx;
    fetchData.simple.ty = ty;
    fetchData.simple.rx = rx;
    fetchData.simple.ry = ry;
    fetchData.simple.ix = moduloTable[ixIndex];

    return Signature.fromFetchType(fetchBase + extendX);
  }

  /// `init_pattern_ax_ay()`.
  static Signature initPatternAxAy(
          FetchPatternData fetchData, int extendMode, int x, int y) =>
      _initPatternTxTy(fetchData, FetchType.kPatternAlignedPad, extendMode,
          (-x).toSigned(32), (-y).toSigned(32), false);

  /// `init_pattern_fx_fy()`.
  static Signature initPatternFxFy(FetchPatternData fetchData, int extendMode,
      int quality, int bytesPerPixel, int tx64, int ty64) {
    int fetchBase = FetchType.kPatternAlignedPad;
    final int wx = tx64 & 0xFF;
    final int wy = ty64 & 0xFF;

    int tx = (-(tx64 >> 8).toSigned(32)).toSigned(32);
    int ty = (-(ty64 >> 8).toSigned(32)).toSigned(32);

    // If one or both `wx` or `wy` are non-zero it means that the translation
    // is fractional. In that case we must calculate weights of [x0 y0],
    // [x1 y0], [x0 y1], and [x1 y1] pixels.
    bool isFractional = (wx | wy) != 0;
    if (isFractional) {
      if (quality == BLPatternQuality.kNearest) {
        tx -= wx >= 128 ? 1 : 0;
        ty -= wy >= 128 ? 1 : 0;
        isFractional = false;
      } else {
        fetchData.simple.wa = ((wy) * (wx)) >>> 8; // [x0 y0]
        fetchData.simple.wb = ((wy) * (256 - wx) + 255) >>> 8; // [x1 y0]
        fetchData.simple.wc = ((256 - wy) * (wx)) >>> 8; // [x0 y1]
        fetchData.simple.wd = ((256 - wy) * (256 - wx) + 255) >>> 8; // [x1 y1]

        // The FxFy fetcher must work even when one or both `wx` or `wy` are
        // zero, so we always decrement `tx` and `ty`. In addition, Fx or Fy
        // fetcher can be replaced by FxFy if there is no Fx or Fy
        // implementation (typically this could happen if we are running
        // portable pipeline without any optimizations).
        tx--;
        ty--;

        if (wy == 0) {
          fetchBase = FetchType.kPatternFxPad;
        } else if (wx == 0) {
          fetchBase = FetchType.kPatternFyPad;
        } else {
          fetchBase = FetchType.kPatternFxFyPad;
        }
      }
    }

    return _initPatternTxTy(fetchData, fetchBase, extendMode, tx.toSigned(32),
        ty.toSigned(32), isFractional);
  }

  /// `init_pattern_affine()`.
  static Signature initPatternAffine(FetchPatternData fetchData, int extendMode,
      int quality, int bytesPerPixel, BLMatrix2D transform) {
    // Inverted transformation matrix.
    final BLMatrix2D inv = BLMatrix2D();
    if (BLMatrix2D.invertTo(inv, transform) != BLResultCode.kSuccess) {
      return Signature.fromPendingFlag(1);
    }

    // Pattern bounds.
    int tw = fetchData.src.size.w;
    int th = fetchData.src.size.h;

    if (tw == 0) return Signature.fromPendingFlag(1);

    double xx = inv.m00;
    double xy = inv.m01;
    double yx = inv.m10;
    double yy = inv.m11;

    if (Math.isNearOne(xx) &
        Math.isNearZero(xy) &
        Math.isNearZero(yx) &
        Math.isNearOne(yy)) {
      final int tx64 = Math.floorToInt64(-inv.m20 * 256.0);
      final int ty64 = Math.floorToInt64(-inv.m21 * 256.0);
      return initPatternFxFy(
          fetchData, extendMode, quality, bytesPerPixel, tx64, ty64);
    }

    int fetchType = quality == BLPatternQuality.kNearest
        ? FetchType.kPatternAffineNNAny
        : FetchType.kPatternAffineBIAny;

    // `#if 1 // BL_TARGET_ARCH_X86`.
    int opt = (blMaxInt(tw, th) < 32767 &&
            fetchData.src.stride >= 0 &&
            fetchData.src.stride <= 32767)
        ? 1
        : 0;

    // TODO: [JIT] OPTIMIZATION: Not implemented for bilinear yet.
    if (quality == BLPatternQuality.kBilinear) opt = 0;

    fetchType = fetchType + opt;

    // Pattern X/Y extends.
    final int extendX = _extendXFromExtendMode(extendMode);
    final int extendY = _extendYFromExtendMode(extendMode);

    // Translation.
    double tx = inv.m20;
    double ty = inv.m21;

    tx += 0.5 * (xx + yx);
    ty += 0.5 * (xy + yy);

    // 32x32 fixed point scale as double, equals to `pow(2, 32)`.
    const double fpScale = 4294967296.0;

    // Overflow check of X/Y. When this check passes we decrement rx/ry from
    // the overflown values.
    int ox = 0x7FFFFFFF;
    int oy = 0x7FFFFFFF;

    // Normalization of X/Y. These values are added to the current `px` and
    // `py` when they overflow the repeat|reflect bounds.
    int rx = 0;
    int ry = 0;

    final FetchPatternAffineData affine = fetchData.affine;
    affine.minX = 0;
    affine.minY = 0;

    affine.maxX = (tw - 1).toSigned(32);
    affine.maxY = (th - 1).toSigned(32);

    affine.corX = (tw - 1).toSigned(32);
    affine.corY = (th - 1).toSigned(32);

    if (extendX != BLExtendMode.kPad) {
      affine.minX = -0x80000000;
      if (extendX == BLExtendMode.kRepeat) affine.corX = 0;

      ox = tw;
      if (extendX == BLExtendMode.kReflect) tw = (tw * 2).toSigned(32);

      if (xx < 0.0) {
        xx = -xx;
        yx = -yx;
        tx = tw.toDouble() - tx;

        if (extendX == BLExtendMode.kRepeat) {
          ox = 0;
          affine.corX = affine.maxX;
          affine.maxX = -1;
        }
      }
      ox--;
    }

    if (extendY != BLExtendMode.kPad) {
      affine.minY = -0x80000000;
      if (extendY == BLExtendMode.kRepeat) affine.corY = 0;

      oy = th;
      if (extendY == BLExtendMode.kReflect) th = (th * 2).toSigned(32);

      if (xy < 0.0) {
        xy = -xy;
        yy = -yy;
        ty = th.toDouble() - ty;

        if (extendY == BLExtendMode.kRepeat) {
          oy = 0;
          affine.corY = affine.maxY;
          affine.maxY = -1;
        }
      }
      oy--;
    }

    // Keep the center of the pixel at [0.5, 0.5] if the filter is NEAREST so
    // it can properly round to the nearest pixel during the fetch phase.
    // However, if the filter is not NEAREST the `tx` and `ty` have to be
    // translated by -0.5 so the position starts at the beginning of the
    // pixel.
    if (quality != BLPatternQuality.kNearest) {
      tx -= 0.5;
      ty -= 0.5;
    }

    // Pattern boundaries converted to `double`.
    double twD = tw.toDouble();
    double thD = th.toDouble();

    // Normalize the matrix in a way that it won't overflow the pattern more
    // than once per a single iteration. Happens when scaling part is very
    // small. Only useful for repeated / reflected cases.
    if (extendX == BLExtendMode.kPad) {
      twD = 2147483647.0;
    } else {
      tx = Math.fmod(tx, twD);
      rx = tw;
      if (xx >= twD) xx = Math.fmod(xx, twD);
    }

    if (extendY == BLExtendMode.kPad) {
      thD = 2147483647.0;
    } else {
      ty = Math.fmod(ty, thD);
      ry = th;
      if (xy >= thD) xy = Math.fmod(xy, thD);
    }

    xx *= fpScale;
    xy *= fpScale;
    yx *= fpScale;
    yy *= fpScale;
    tx *= fpScale;
    ty *= fpScale;

    // To prevent undefined behavior and thus passing invalid integer
    // coordinates to the fetcher, we have to verify that double to int64
    // conversion is actually valid. To do that we simply combine min/max in
    // a way to always propagate NaNs in case there is any.
    double allMin = blMin(blMin(yy, yx), blMin(xy, xx));
    double allMax = blMax(blMax(xx, xy), blMax(yx, yy));

    allMin = blMin(allMin, blMin(ty, tx));
    allMax = blMax(blMax(tx, ty), allMax);

    // `double(INT64_MIN + 1)` and `double(INT64_MAX)`.
    if (allMin >= -9223372036854775807.0 && allMax <= 9223372036854775807.0) {
      affine.xx = Math.floorToInt64(xx);
      affine.xy = Math.floorToInt64(xy);
      affine.yx = Math.floorToInt64(yx);
      affine.yy = Math.floorToInt64(yy);
      affine.tx = Math.floorToInt64(tx);
      affine.ty = Math.floorToInt64(ty);
    } else {
      affine.xx = 0;
      affine.xy = 0;
      affine.yx = 0;
      affine.yy = 0;
      affine.tx = 0;
      affine.ty = 0;
    }

    affine.rx = rx << 32;
    affine.ry = ry << 32;

    affine.ox = (ox << 32) | 0x7FFFFFFF;
    affine.oy = (oy << 32) | 0x7FFFFFFF;

    affine.tw = twD;
    affine.th = thD;

    affine.xx2 = affine.xx << 1;
    affine.xy2 = affine.xy << 1;

    if (extendX >= BLExtendMode.kRepeat &&
        (affine.xx2 >>> 32) >= (tw & 0xFFFFFFFF)) {
      affine.xx2 = (affine.xx2 & 0xFFFFFFFF) |
          (((affine.xx2 >>> 32) % (tw & 0xFFFFFFFF)) << 32);
    }
    if (extendY >= BLExtendMode.kRepeat &&
        (affine.xy2 >>> 32) >= (th & 0xFFFFFFFF)) {
      affine.xy2 = (affine.xy2 & 0xFFFFFFFF) |
          (((affine.xy2 >>> 32) % (th & 0xFFFFFFFF)) << 32);
    }

    if (opt != 0) {
      // `addr_mul16[0..1]` (the high word, `addr_mul32[1]`, is untouched).
      affine.addrMul[0] =
          (bytesPerPixel & 0xFFFF) | ((fetchData.src.stride & 0xFFFF) << 16);
    } else {
      affine.addrMul[0] = bytesPerPixel & 0xFFFFFFFF;
      affine.addrMul[1] = fetchData.src.stride & 0xFFFFFFFF;
    }

    return Signature.fromFetchType(fetchType);
  }

  // FetchData - Init Gradient
  // -------------------------

  static Signature _initLinearGradient(
      FetchGradientData fetchData,
      BLLinearGradientValues values,
      int extendMode,
      int quality,
      BLMatrix2D transform) {
    assert(extendMode <= BLExtendMode.kSimpleMaxValue);
    assert(fetchData.lut.size > 0);

    // Inverted transformation matrix.
    final BLMatrix2D inv = BLMatrix2D();
    if (BLMatrix2D.invertTo(inv, transform) != BLResultCode.kSuccess) {
      return Signature.fromPendingFlag(1);
    }

    final BLPoint p0 = BLPoint(values.x0, values.y0);
    final BLPoint p1 = BLPoint(values.x1, values.y1);

    final int lutSize = fetchData.lut.size;
    final int maxi =
        extendMode == BLExtendMode.kReflect ? lutSize * 2 - 1 : lutSize - 1;
    final int rori = extendMode == BLExtendMode.kReflect ? maxi : 0;

    // Distance between [x0, y0] and [x1, y1], before transform.
    final double ax = p1.x - p0.x;
    final double ay = p1.y - p0.y;
    final double dist = ax * ax + ay * ay;

    // Invert origin and move it to the center of the pixel.
    final BLPoint o = BLPoint(0.5, 0.5) - transform.mapPoint(p0.x, p0.y);

    double dt = ax * inv.m00 + ay * inv.m01;
    double dy = ax * inv.m10 + ay * inv.m11;

    // `double(int64_t(uint64_t(lut_size) << 32)) / dist`.
    final double scale = (lutSize << 32).toDouble() / dist;
    double offset = o.x * dt + o.y * dy;

    dt *= scale;
    dy *= scale;
    offset *= scale;

    final FetchGradientLinearData linear = fetchData.linear;
    linear.dy = Math.floorToInt64(dy);
    linear.dt = Math.floorToInt64(dt);
    linear.pt0 = Math.floorToInt64(offset);
    linear.pt1 = linear.pt0 + linear.dt;

    linear.maxi = maxi;
    linear.rori = rori;

    final int fetchTypeBase = quality < BLGradientQuality.kDither
        ? FetchType.kGradientLinearNNPad
        : FetchType.kGradientLinearDitherPad;

    return Signature.fromFetchType(
        fetchTypeBase + (extendMode != BLExtendMode.kPad ? 1 : 0));
  }

  // The radial gradient uses the following equation:
  //
  //    b = x * fx + y * fy
  //    d = x^2 * (r^2 - fy^2) + y^2 * (r^2 - fx^2) + x*y * (2*fx*fy)
  //
  //    pos = ((b + sqrt(d))) * scale)
  //
  // Simplified to:
  //
  //    C1 = r^2 - fy^2
  //    C2 = r^2 - fx^2
  //    C3 = 2 * fx * fy
  //
  //    b = x*fx + y*fy
  //    d = x^2 * C1 + y^2 * C2 + x*y * C3
  //
  //    pos = ((b + sqrt(d))) * scale)
  //
  // Radial gradient function can be defined as follows:
  //
  //    D = C1*(x^2) + C2*(y^2) + C3*(x*y)
  //
  // Which could be rewritten as:
  //
  //    D = D1 + D2 + D3
  //
  //    Where: D1 = C1*(x^2)
  //           D2 = C2*(y^2)
  //           D3 = C3*(x*y)
  //
  // The variables `x` and `y` increase linearly, thus we can use multiple
  // differentiation to get delta (d) and delta-of-delta (dd).
  //
  // Deltas for `C*(x^2)` at `t`:
  //
  //   C*x*x: 1st delta `d`  at step `t`: C*(t^2) + 2*C*x
  //   C*x*x: 2nd delta `dd` at step `t`: 2*C *t^2
  //
  //   ( Hint, use Mathematica DifferenceDelta[x*x*C, {x, 1, t}] )
  //
  // Deltas for `C*(x*y)` at `t`:
  //
  //   C*x*y: 1st delta `d`  at step `tx/ty`: C*x*ty + C*y*tx + C*tx*ty
  //   C*x*y: 2nd delta `dd` at step `tx/ty`: 2*C * tx*ty
  static Signature _initRadialGradient(
      FetchGradientData fetchData,
      BLRadialGradientValues values,
      int extendMode,
      int quality,
      BLMatrix2D transform) {
    assert(extendMode <= BLExtendMode.kSimpleMaxValue);
    assert(fetchData.lut.size > 0);

    final BLMatrix2D inv = BLMatrix2D();
    if (BLMatrix2D.invertTo(inv, transform) != BLResultCode.kSuccess) {
      return Signature.fromPendingFlag(1);
    }

    final int lutSize = fetchData.lut.size;
    final int maxi =
        extendMode == BLExtendMode.kReflect ? lutSize * 2 - 1 : lutSize - 1;
    final int rori = extendMode == BLExtendMode.kReflect ? maxi : 0;

    final FetchGradientRadialData radial = fetchData.radial;
    radial.maxi = maxi;
    radial.rori = rori;

    final BLPoint cp = BLPoint(values.x0, values.y0);
    BLPoint fp = BLPoint(values.x1, values.y1);

    final double cr = values.r0;
    final double fr = values.r1;

    BLPoint dp = cp - fp;
    final double dr = cr - fr;

    double sqDxPlusDy = Math.square(dp.x) + Math.square(dp.y);
    final double dxPlusDy = Math.sqrt(sqDxPlusDy);

    // Numerical stability falls apart when the focal point is very close to
    // the border. So shift it slightly away from it to improve stability.
    final double distFromBorder = blAbs(dxPlusDy - dr);
    const double distLimit = 0.5;

    if (distFromBorder < distLimit) {
      final double s0 = dr - distLimit;
      final double s1 = dr + distLimit;
      final BLPoint dp0 =
          BLPoint((dp.x * s0) / dxPlusDy, (dp.y * s0) / dxPlusDy);
      final BLPoint dp1 =
          BLPoint((dp.x * s1) / dxPlusDy, (dp.y * s1) / dxPlusDy);

      final double dp0Dist =
          blAbs(Math.square(dp0.x) + Math.square(dp0.y) - sqDxPlusDy);
      final double dp1Dist =
          blAbs(Math.square(dp1.x) + Math.square(dp1.y) - sqDxPlusDy);

      dp = (dp0Dist < dp1Dist) ? dp0 : dp1;
      fp = cp - dp;
      sqDxPlusDy = Math.square(dp.x) + Math.square(dp.y);
    }

    final double a = Math.square(dr) - sqDxPlusDy;
    final double sqFr = Math.square(fr);
    final double scale = lutSize.toDouble();

    final double xx = inv.m00;
    final double xy = inv.m01;
    final double yx = inv.m10;
    final double yy = inv.m11;
    final BLPoint tp = BLPoint(
        inv.m20 + (xx + xy) * 0.5 - fp.x, inv.m21 + (yx + yy) * 0.5 - fp.y);

    radial.tx = tp.x;
    radial.ty = tp.y;
    radial.yx = yx;
    radial.yy = yy;

    final double aMul4 = a * 4.0;
    final double inv2a =
        (scale * 0.5) / a; // scale * (1 / 2a) => (scale * 0.5) / a
    final double sqInv2a = Math.square(inv2a);

    radial.amul4 = aMul4;
    radial.inv2a = inv2a;
    radial.sqInv2a = sqInv2a;
    radial.sqFr = sqFr;

    final double sqXxPlusSqYx = Math.square(xx) + Math.square(xy);
    final double b0 = 2.0 * (dr * fr + tp.x * dp.x + tp.y * dp.y);
    final double bx = 2.0 * (dp.x * xx + dp.y * xy);
    final double by = 2.0 * (dp.x * yx + dp.y * yy);

    radial.b0 = -b0;
    radial.by = -by;

    final double bxMul2 = bx * 2.0;
    final double sqBx = Math.square(bx);

    final double dd0 = sqBx +
        bxMul2 * b0 +
        aMul4 * (sqXxPlusSqYx + 2.0 * (tp.x * xx + tp.y * xy));
    final double ddy = bxMul2 * by + aMul4 * (2.0 * (xx * yx + yy * xy));

    final double dddHalf = (sqBx + aMul4 * sqXxPlusSqYx);
    final double dddHalfInv = dddHalf * sqInv2a;

    radial.dd0 = dd0 - dddHalf;
    radial.ddy = ddy;
    radial.f32Bd = Math.f32(-bx * inv2a);
    radial.f32Ddd = Math.f32(dddHalfInv);

    final int fetchTypeBase = quality < BLGradientQuality.kDither
        ? FetchType.kGradientRadialNNPad
        : FetchType.kGradientRadialDitherPad;

    return Signature.fromFetchType(
        fetchTypeBase + (extendMode != BLExtendMode.kPad ? 1 : 0));
  }

  // Coefficients used by conic gradient fetcher for 256 entry table. If the
  // table size is different or repeat is not 1 the values have to be scaled
  // by `init_conic_gradient()`. Fetcher always uses scaled values.
  //
  // Polynomial to approximate `atan(x) * N / 2PI`:
  //   `x * (Q0 + x^2 * (Q1 + x^2 * (Q2 + x^2 * Q3)))`
  //
  // The following numbers were obtained by `lolremez` (minmax tool for
  // approximations) for N==256 (see pipedefs.cpp for the derivation).
  static const List<double> _conicGradientQCoeff256 = <double>[
    4.071421038552e+1,
    -1.311160794048e+1,
    6.017670215625,
    -1.623253505085
  ];

  static Signature _initConicGradient(
      FetchGradientData fetchData,
      BLConicGradientValues values,
      int extendMode,
      int quality,
      BLMatrix2D transform) {
    BLPoint c = BLPoint(values.x0, values.y0);
    double angle = values.angle;
    final double repeat = values.repeat;

    final int lutSize = fetchData.lut.size;

    // Invert the origin and move it to the center of the pixel.
    c = BLPoint(0.5, 0.5) - transform.mapPoint(c.x, c.y);

    final BLPoint v = transform.mapVector(1.0, 0.0);
    final double matrixAngle = Math.atan2(v.y, v.x);

    final BLMatrix2D updatedTransform = transform.copy();
    updatedTransform.rotatePt(-matrixAngle, c.x, c.y);

    angle += matrixAngle;
    double off = Math.frac(angle / -Math.kPI_MUL_2);

    if (off != 0.0) off = -1.0 + off;

    final BLMatrix2D inv = BLMatrix2D();
    if (BLMatrix2D.invertTo(inv, updatedTransform) != BLResultCode.kSuccess) {
      return Signature.fromPendingFlag(1);
    }

    final FetchGradientConicData conic = fetchData.conic;
    conic.tx = c.x * inv.m00 + c.y * inv.m10;
    conic.ty = c.x * inv.m01 + c.y * inv.m11;
    conic.yx = inv.m10;
    conic.yy = inv.m11;

    final double lutSizeD = lutSize.toSigned(32).toDouble();
    final double repeatedLutSize = lutSizeD * repeat;
    final double qScale = repeatedLutSize / 256.0;

    conic.qCoeff[0] = Math.f32(_conicGradientQCoeff256[0] * qScale);
    conic.qCoeff[1] = Math.f32(_conicGradientQCoeff256[1] * qScale);
    conic.qCoeff[2] = Math.f32(_conicGradientQCoeff256[2] * qScale);
    conic.qCoeff[3] = Math.f32(_conicGradientQCoeff256[3] * qScale);

    conic.nDiv124[0] = Math.f32(repeatedLutSize);
    conic.nDiv124[1] = Math.f32(repeatedLutSize * 0.5);
    conic.nDiv124[2] = Math.f32(repeatedLutSize * 0.25);
    conic.offset = Math.f32(off * repeatedLutSize - 0.5);
    conic.xx = Math.f32(inv.m00);

    conic.maxi = 0x7FFFFFFF;
    conic.rori = lutSize - 1;

    final int fetchType = quality < BLGradientQuality.kDither
        ? FetchType.kGradientConicNN
        : FetchType.kGradientConicDither;

    return Signature.fromFetchType(fetchType);
  }

  /// `init_gradient()` - [values] are the gradient values
  /// (`BLGradientValue` order), [lutData] the LUT of [lutSize] entries.
  static Signature initGradient(
      FetchGradientData fetchData,
      int gradientType,
      int extendMode,
      int quality,
      List<double> values,
      Uint32List lutData,
      int lutSize,
      BLMatrix2D transform) {
    // Initialize LUT.
    fetchData.lut.data = lutData;
    fetchData.lut.size = lutSize;
    fetchData.lut.owner = null;

    // Initialize gradient by type.
    switch (gradientType) {
      case BLGradientType.kLinear:
        return _initLinearGradient(
            fetchData,
            BLLinearGradientValues.fromList(values),
            extendMode,
            quality,
            transform);

      case BLGradientType.kRadial:
        return _initRadialGradient(
            fetchData,
            BLRadialGradientValues.fromList(values),
            extendMode,
            quality,
            transform);

      case BLGradientType.kConic:
        return _initConicGradient(
            fetchData,
            BLConicGradientValues.fromList(values),
            extendMode,
            quality,
            transform);

      default:
        // Should not happen, but be defensive.
        return Signature.fromPendingFlag(1);
    }
  }
}
