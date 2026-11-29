// Port of blend2d/core/gradient.h, gradient_p.h and gradient.cpp
// (`BLGradient`, `BLGradientStop`, `BLGradientLUT`, `BLGradientInfo`).
//
// Storage: the impl keeps its stops in a `List<BLGradientStop>` of
// `capacity` preallocated stops (upstream stores them after the impl);
// copying a stop copies its values. Impl sizes follow upstream's 64-bit size
// model (`sizeof(BLGradientPrivateImpl) == 144`, 16 bytes per stop), so the
// capacities match upstream. `const void* values` arguments are
// `List<double>` (the typed value structs convert with `toList()`).
//
// LUTs (`BLGradientLUT`) are `Uint32List`s: one word per PRGB32 entry, two
// words (low, high half) per PRGB64 entry; see pixelops/interpolation.dart.
// The reference counting of LUTs is kept (they are shared between impls by
// `deep_copy()`, `shrink()` and `reserve()` like upstream), but Dart frees
// the memory itself.

import 'dart:typed_data';

import '../pixelops/funcs.dart';
import '../support/math.dart';
import '../support/algorithm.dart';
import '../support/intops.dart';
import 'api.dart';
import 'format.dart';
import 'matrix.dart';
import 'object.dart';
import 'result.dart';
import 'rgba.dart';
import 'runtime.dart';
import 'var.dart' show blVarEqualsFuncs;

/// `BLGradientType`.
abstract final class BLGradientType {
  /// Linear gradient type.
  static const int kLinear = 0;

  /// Radial gradient type.
  static const int kRadial = 1;

  /// Conic gradient type.
  static const int kConic = 2;

  static const int kMaxValue = 2;
}

/// `BLGradientValue` - indexes of the gradient values.
abstract final class BLGradientValue {
  static const int kCommonX0 = 0;
  static const int kCommonY0 = 1;
  static const int kCommonX1 = 2;
  static const int kCommonY1 = 3;
  static const int kRadialR0 = 4;
  static const int kRadialR1 = 5;
  static const int kConicAngle = 2;
  static const int kConicRepeat = 3;
  static const int kMaxValue = 5;
}

/// `BLGradientQuality`.
abstract final class BLGradientQuality {
  /// Nearest neighbor.
  static const int kNearest = 0;

  /// Use smoothing, if available (currently never available).
  static const int kSmooth = 1;

  /// The renderer will use an implementation-specific dithering algorithm.
  static const int kDither = 2;

  static const int kMaxValue = 2;
}

/// `BLGradientStop` - offset and color.
final class BLGradientStop {
  double offset;
  final BLRgba64 rgba;

  BLGradientStop([this.offset = 0.0, int rgba64 = 0]) : rgba = BLRgba64(rgba64);

  /// `BLGradientStop(offset, const BLRgba32&)`.
  BLGradientStop.rgba32(this.offset, BLRgba32 rgba32)
      : rgba = BLRgba64.fromRgba32(rgba32);

  /// `BLGradientStop(offset, const BLRgba64&)`.
  BLGradientStop.rgba64(this.offset, BLRgba64 rgba64)
      : rgba = BLRgba64(rgba64.value);

  BLGradientStop copy() => BLGradientStop(offset, rgba.value);

  /// `*this = other`.
  void assign(BLGradientStop other) {
    offset = other.offset;
    rgba.value = other.rgba.value;
  }

  void reset([double offsetValue = 0.0, int rgba64 = 0]) {
    offset = offsetValue;
    rgba.value = rgba64;
  }

  /// `equals()` (`bl_equals()` of both members).
  bool equals(BLGradientStop other) =>
      blEquals(offset, other.offset) && rgba.value == other.rgba.value;

  @override
  bool operator ==(Object other) => other is BLGradientStop && equals(other);

  @override
  int get hashCode => Object.hash(offset, rgba.value);

  @override
  String toString() => 'BLGradientStop($offset, '
      '0x${(rgba.value >>> 32).toRadixString(16).padLeft(8, '0')}'
      '${(rgba.value & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')})';
}

/// `BLLinearGradientValues`.
final class BLLinearGradientValues {
  double x0;
  double y0;
  double x1;
  double y1;

  BLLinearGradientValues(
      [this.x0 = 0.0, this.y0 = 0.0, this.x1 = 0.0, this.y1 = 0.0]);

  /// `BLLinearGradientValues` read from `values[0..3]`.
  BLLinearGradientValues.fromList(List<double> v)
      : x0 = v[0],
        y0 = v[1],
        x1 = v[2],
        y1 = v[3];

  List<double> toList() => <double>[x0, y0, x1, y1];

  void reset() {
    x0 = 0.0;
    y0 = 0.0;
    x1 = 0.0;
    y1 = 0.0;
  }
}

/// `BLRadialGradientValues`.
final class BLRadialGradientValues {
  double x0;
  double y0;
  double x1;
  double y1;
  double r0;
  double r1;

  BLRadialGradientValues(
      [this.x0 = 0.0,
      this.y0 = 0.0,
      this.x1 = 0.0,
      this.y1 = 0.0,
      this.r0 = 0.0,
      this.r1 = 0.0]);

  /// `BLRadialGradientValues` read from `values[0..5]`.
  BLRadialGradientValues.fromList(List<double> v)
      : x0 = v[0],
        y0 = v[1],
        x1 = v[2],
        y1 = v[3],
        r0 = v[4],
        r1 = v[5];

  List<double> toList() => <double>[x0, y0, x1, y1, r0, r1];

  void reset() {
    x0 = 0.0;
    y0 = 0.0;
    x1 = 0.0;
    y1 = 0.0;
    r0 = 0.0;
    r1 = 0.0;
  }
}

/// `BLConicGradientValues`.
final class BLConicGradientValues {
  double x0;
  double y0;
  double angle;
  double repeat;

  BLConicGradientValues(
      [this.x0 = 0.0, this.y0 = 0.0, this.angle = 0.0, this.repeat = 1.0]);

  /// `BLConicGradientValues` read from `values[0..3]`.
  BLConicGradientValues.fromList(List<double> v)
      : x0 = v[0],
        y0 = v[1],
        angle = v[2],
        repeat = v[3];

  List<double> toList() => <double>[x0, y0, angle, repeat];

  /// `reset()` - `*this = BLConicGradientValues{}` zeroes all members
  /// (including `repeat`).
  void reset() {
    x0 = 0.0;
    y0 = 0.0;
    angle = 0.0;
    repeat = 0.0;
  }
}

// BLGradient - Private Structs
// ============================

/// `BLGradientLUT` - lookup table that contains interpolated pixels of the
/// gradient in either PRGB32 or PRGB64 format.
final class BLGradientLUT {
  /// Reference count.
  int refCount;

  /// Table size - must be a power of 2!
  final int size;

  /// Pixel data (one word per PRGB32 entry, two words per PRGB64 entry).
  final Uint32List data;

  BLGradientLUT._(this.size, this.data) : refCount = 1;

  /// `alloc(size, pixel_size)`.
  static BLGradientLUT alloc(int size, int pixelSize) =>
      BLGradientLUT._(size, Uint32List(size * (pixelSize ~/ 4)));

  /// `destroy()` (memory is reclaimed by Dart).
  static void destroy(BLGradientLUT self) {}

  BLGradientLUT retain() {
    refCount++;
    return this;
  }

  bool decRefAndTest() => refCount-- == 1;

  void release() {
    if (decRefAndTest()) destroy(this);
  }
}

/// `BLGradientInfo` - cached information that is useful when deciding how
/// to render the gradient and how big the LUT should be (packed in 32 bits:
/// `solid`, `format`, `_lut_size`).
final class BLGradientInfo {
  int packed;

  BLGradientInfo([this.packed = 0]);

  /// True if the gradient is a solid color.
  int get solid => packed & 0xFF;
  set solid(int v) => packed = (packed & ~0xFF) | (v & 0xFF);

  /// Gradient format (either 32-bit or 64-bit).
  int get format => (packed >>> 8) & 0xFF;
  set format(int v) => packed = (packed & ~0xFF00) | ((v & 0xFF) << 8);

  /// Optimal BLGradientLUT size.
  int get lutSizeRaw => packed >>> 16;
  set lutSizeRaw(int v) => packed = (packed & 0xFFFF) | ((v & 0xFFFF) << 16);

  bool get isEmpty => packed == 0;
  void reset() => packed = 0;

  /// `lut_size(high_quality)`.
  int lutSize(bool highQuality) {
    if (highQuality) {
      return blMinInt(lutSizeRaw * 2, 1024);
    } else {
      return lutSizeRaw;
    }
  }
}

/// `BLGradientImpl` + `BLGradientPrivateImpl`.
class BLGradientPrivateImpl extends BLObjectImpl {
  /// Gradient stop data (`capacity` stops, the first `size` are used).
  List<BLGradientStop> stops = const <BLGradientStop>[];

  /// Gradient stop count.
  int size = 0;

  /// Stop capacity.
  int capacity = 0;

  /// Gradient transformation matrix.
  final BLMatrix2D transform = BLMatrix2D();

  /// Gradient values (`BLGradientValue` indexes; the union of
  /// `BLLinearGradientValues`, `BLRadialGradientValues` and
  /// `BLConicGradientValues`).
  final Float64List values = Float64List(BLGradientValue.kMaxValue + 1);

  /// Gradient LUT cache (32-bit).
  BLGradientLUT? lut32;

  /// Gradient LUT cache (64-bit).
  BLGradientLUT? lut64;

  /// Information regarding gradient stops.
  final BLGradientInfo info32 = BLGradientInfo();

  BLLinearGradientValues get linear => BLLinearGradientValues.fromList(values);
  BLRadialGradientValues get radial => BLRadialGradientValues.fromList(values);
  BLConicGradientValues get conic => BLConicGradientValues.fromList(values);

  @override
  BLResult freeImpl() => GradientInternal.freeImpl(this);
}

/// `bl::GradientInternal`.
abstract final class GradientInternal {
  // Common Functionality (Container)
  // --------------------------------

  /// `sizeof(BLGradientPrivateImpl)` in the 64-bit size model.
  static const int kPrivateImplSize = 144;

  /// `sizeof(BLGradientStop)`.
  static const int kStopSize = 16;

  /// `impl_size_from_capacity(n)`.
  static int implSizeFromCapacity(int n) => kPrivateImplSize + n * kStopSize;

  /// `capacity_from_impl_size(impl_size)`.
  static int capacityFromImplSize(int implSize) =>
      (implSize - kPrivateImplSize) ~/ kStopSize;

  // Common Functionality (Impl)
  // ---------------------------

  static bool isImplMutable(BLGradientPrivateImpl impl) =>
      ObjectInternal.isImplMutable(impl);

  /// `free_impl()`.
  static BLResult freeImpl(BLGradientPrivateImpl impl) {
    _invalidateLutCache(impl);
    return ObjectInternal.freeImpl(impl);
  }

  /// `release_impl<RCMode::kMaybe>()`.
  static BLResult releaseImpl(BLGradientPrivateImpl impl) =>
      ObjectInternal.derefImplAndTestMaybe(impl)
          ? freeImpl(impl)
          : BLResultCode.kSuccess;

  // Common Functionality (Instance)
  // -------------------------------

  static BLGradientPrivateImpl getImpl(BLObjectCore self) =>
      self.d.impl! as BLGradientPrivateImpl;

  static BLResult retainInstance(BLObjectCore self, [int n = 1]) =>
      ObjectInternal.retainInstance(self, n);

  static BLResult releaseInstance(BLObjectCore self) =>
      releaseImpl(getImpl(self));

  static BLResult replaceInstance(BLObjectCore self, BLObjectCore other) {
    final BLGradientPrivateImpl impl = getImpl(self);
    self.d.copyFrom(other.d);
    return releaseImpl(impl);
  }

  // Accessors
  // ---------

  static int packAbcp(int type, int extendMode, int transformType) =>
      BLObjectInfo.packAbcp(type, extendMode, transformType);

  static int getGradientType(BLObjectCore self) => self.d.info.aField;
  static int getExtendMode(BLObjectCore self) => self.d.info.bField;
  static int getTransformType(BLObjectCore self) => self.d.info.cField;

  static void setGradientType(BLObjectCore self, int type) =>
      self.d.info = self.d.info
          .withField(BLObjectInfoShift.kA, BLObjectInfoBits.kAMask, type);

  static void setExtendMode(BLObjectCore self, int extendMode) =>
      self.d.info = self.d.info
          .withField(BLObjectInfoShift.kB, BLObjectInfoBits.kBMask, extendMode);

  static void setTransformType(BLObjectCore self, int transformType) =>
      self.d.info = self.d.info.withField(
          BLObjectInfoShift.kC, BLObjectInfoBits.kCMask, transformType);

  // LUT Cache
  // ---------

  /// `ensure_info()`.
  static BLGradientInfo ensureInfo(BLGradientPrivateImpl impl) {
    final BLGradientInfo info = BLGradientInfo(impl.info32.packed);

    const int kFlagAlphaNotOne = 0x1; // Has alpha that is not 1.0.
    const int kFlagAlphaNotZero = 0x2; // Has alpha that is not 0.0.
    const int kFlagTransition = 0x4; // Has transition.

    if (info.packed == 0) {
      final List<BLGradientStop> stops = impl.stops;
      final int stopCount = impl.size;

      if (stopCount != 0) {
        int flags = 0;
        // `prev` and `value` are unsigned 64-bit values, all comparisons
        // below are done on the top 32 bits (the low 32 bits of the
        // constants are either all zeros or all ones).
        int prev = stops[0].rgba.value & 0xFF00FF00FF00FF00;
        int lutSize = 0;

        if (_u64Less(prev, 0xFF00000000000000)) flags |= kFlagAlphaNotOne;
        if (_u64Greater(prev, 0x00FFFFFFFFFFFFFF)) flags |= kFlagAlphaNotZero;

        for (int i = 1; i < stopCount; i++) {
          final int value = stops[i].rgba.value & 0xFF00FF00FF00FF00;
          if (value == prev) continue;

          flags |= kFlagTransition;
          if (_u64Less(value, 0xFF00000000000000)) flags |= kFlagAlphaNotOne;
          if (_u64Greater(value, 0x00FFFFFFFFFFFFFF)) {
            flags |= kFlagAlphaNotZero;
          }
          prev = value;
        }

        // If all alpha values are zero then we consider this to be without
        // transition, because the whole transition would result in
        // transparent black.
        if ((flags & kFlagAlphaNotZero) == 0) flags &= ~kFlagTransition;

        if ((flags & kFlagTransition) == 0) {
          // Minimal LUT size for no transition. The engine should always
          // convert such style into solid fill, so such LUT should never be
          // used by the renderer.
          lutSize = 256;
        } else {
          // TODO: This is kinda adhoc, it would be much better if we base the
          // calculation on both stops and their offsets and estimate how big
          // the ideal table should be.
          switch (stopCount) {
            case 1:
              lutSize = 256;
            case 2:
              // 2 stops at endpoints only require 256 entries, more stops
              // will use 512.
              final double delta = stops[1].offset - stops[0].offset;
              lutSize = (delta >= 0.998) ? 256 : 512;
            case 3:
              lutSize = (stops[0].offset <= 0.002 &&
                      stops[1].offset == 0.5 &&
                      stops[2].offset >= 0.998)
                  ? 512
                  : 1024;
            default:
              lutSize = 1024;
          }
        }

        info.solid = (flags & kFlagTransition) != 0 ? 0 : 1;
        info.format = (flags & kFlagAlphaNotOne) != 0
            ? FormatExt.kPRGB32
            : FormatExt.kFRGB32;
        info.lutSizeRaw = lutSize;

        // Update the info. It doesn't have to be atomic.
        impl.info32.packed = info.packed;
      }
    }

    return info;
  }

  static bool _u64Less(int a, int b) =>
      (a ^ 0x8000000000000000) < (b ^ 0x8000000000000000);

  static bool _u64Greater(int a, int b) =>
      (a ^ 0x8000000000000000) > (b ^ 0x8000000000000000);

  /// `ensure_lut32()`.
  static BLGradientLUT ensureLut32(BLGradientPrivateImpl impl, int lutSize) {
    BLGradientLUT? lut = impl.lut32;
    if (lut != null) {
      assert(lut.size == lutSize);
      return lut;
    }

    lut = BLGradientLUT.alloc(lutSize, 4);
    pixelOpsFuncs.interpolatePrgb32(lut.data, lutSize, impl.stops, impl.size);

    // Upstream drops the LUT if another thread created it meanwhile (Dart
    // isolates don't share impls).
    impl.lut32 = lut;
    return lut;
  }

  /// `ensure_lut64()`.
  static BLGradientLUT ensureLut64(BLGradientPrivateImpl impl, int lutSize) {
    BLGradientLUT? lut = impl.lut64;
    if (lut != null) {
      assert(lut.size == lutSize);
      return lut;
    }

    lut = BLGradientLUT.alloc(lutSize, 8);
    pixelOpsFuncs.interpolatePrgb64(lut.data, lutSize, impl.stops, impl.size);

    impl.lut64 = lut;
    return lut;
  }

  /// `kInitialImplSize`.
  static final int kInitialImplSize =
      IntOps.alignUp(implSizeFromCapacity(2), blObjectImplAlignment);
}

// bl::Gradient - Globals
// ======================

/// `default_impl` (eternal impl, not reference counted).
final BLGradientPrivateImpl _defaultImpl = BLGradientPrivateImpl();

final Float64List _noValues = Float64List(BLGradientValue.kMaxValue + 1);
final BLMatrix2D _noMatrix = BLMatrix2D(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);

// bl::Gradient - Tables
// =====================

/// `value_count_table` - the number of values of each gradient type.
const List<int> _valueCountTable = <int>[4, 6, 4];

// bl::Gradient - Internals - Analysis
// ===================================

int _analyzeStopArray(List<BLGradientStop> stops, int n) {
  int result = BLDataAnalysis.kConforming;
  int wasSame = 0;
  double prev = -1.0;

  for (int i = 0; i < n; i++) {
    final double offset = stops[i].offset;
    if (!((offset >= 0.0) & (offset <= 1.0))) {
      return BLDataAnalysis.kInvalidValue;
    }

    final int isSame = offset == prev ? 1 : 0;
    result |= offset < prev ? 1 : 0;
    result |= isSame & wasSame;

    wasSame = isSame;
    prev = offset;
  }

  return result;
}

// bl::Gradient - Internals - AltStop
// ==================================

/// `GradientStopAlt` - alternative representation of `BLGradientStop` that
/// is used to sort an unknown stop array (`index` is an index to the
/// original stop array).
final class _GradientStopAlt {
  final double offset;
  final int index;

  _GradientStopAlt(this.offset, this.index);
}

// bl::Gradient - Internals - Utilities
// ====================================

void _initValues(Float64List dst, List<double> src, int n) {
  int i;
  for (i = 0; i < n; i++) {
    dst[i] = src[i];
  }
  while (i <= BLGradientValue.kMaxValue) {
    dst[i++] = 0.0;
  }
}

/// `memmove(dst + dIndex, src + sIndex, n * sizeof(BLGradientStop))`.
void _moveStops(List<BLGradientStop> dst, int dIndex, List<BLGradientStop> src,
    int sIndex, int n) {
  if (identical(dst, src) && dIndex > sIndex) {
    for (int i = n - 1; i >= 0; i--) {
      dst[dIndex + i].assign(src[sIndex + i]);
    }
  } else {
    for (int i = 0; i < n; i++) {
      dst[dIndex + i].assign(src[sIndex + i]);
    }
  }
}

int _copyStops(List<BLGradientStop> dst, int dIndex, List<BLGradientStop> src,
    int sIndex, int n) {
  for (int i = 0; i < n; i++) {
    dst[dIndex + i].assign(src[sIndex + i]);
  }
  return n;
}

int _copyUnsafeStops(
    List<BLGradientStop> dst, List<BLGradientStop> src, int n, int analysis) {
  assert(analysis == BLDataAnalysis.kConforming ||
      analysis == BLDataAnalysis.kNonConforming);

  if (analysis == BLDataAnalysis.kConforming || n == 0) {
    return _copyStops(dst, 0, src, 0, n);
  }

  // First copy source stops into the destination and index them.
  final List<_GradientStopAlt> stops = List<_GradientStopAlt>.generate(
      n, (int i) => _GradientStopAlt(src[i].offset, i),
      growable: false);

  // Now sort the stops and use both `offset` and `index` as a comparator.
  // After the sort is done we will have preserved the order of all stops
  // that have the same `offset`.
  quickSort<_GradientStopAlt>(stops, n,
      (_GradientStopAlt a, _GradientStopAlt b) {
    int result = 0;
    if (a.offset < b.offset) result = -1;
    if (a.offset > b.offset) result = 1;
    return result != 0 ? result : a.index - b.index;
  });

  // Now assign rgba value to the stop and remove all duplicates. If there are
  // 3 or more consecutive stops we remove all except the first/second to
  // make sharp transitions possible.
  int j = 0;
  double prev1 = -1.0; // Dummy, cannot be within [0..1] range.
  double prev2 = -1.0;

  // DEVIATION: upstream iterates `i < n - 1u` here, which drops the last
  // stop of every non-conforming (unsorted or 3+ equal offsets) stop array
  // (proven by `gradient_dump proof`: assigning the stops [1.0, 0.0, 0.5]
  // keeps only 0.0 and 0.5). The port processes all `n` stops.
  final int count = n;
  for (int i = 0; i < count; i++) {
    final double offset = stops[i].offset;
    final int rgba = src[stops[i].index].rgba.value;

    j -= ((prev1 == prev2) & (prev2 == offset)) ? 1 : 0;
    dst[j].offset = offset;
    dst[j].rgba.value = rgba;

    j++;
    prev1 = prev2;
    prev2 = offset;
  }

  // Returns the final number of stops kept. Could be the same as `n` or
  // less.
  return j;
}

BLGradientLUT? _copyMaybeNullLut(BLGradientLUT? lut) => lut?.retain();

// Cache invalidation means to remove the cached lut tables from `impl`.
// Since modification always means to either create a copy of it or to modify
// a unique instance (not shared) it also means that we don't have to worry
// about atomic operations here.
BLResult _invalidateLutCache(BLGradientPrivateImpl impl) {
  final BLGradientLUT? lut32 = impl.lut32;
  final BLGradientLUT? lut64 = impl.lut64;

  if (lut32 != null || lut64 != null) {
    lut32?.release();
    lut64?.release();

    impl.lut32 = null;
    impl.lut64 = null;
  }

  impl.info32.packed = 0;
  return BLResultCode.kSuccess;
}

// bl::Gradient - Internals - Alloc & Free Impl
// ============================================

BLResult _allocImpl(BLObjectCore self, int implSize, List<double> values,
    int valueCount, BLMatrix2D transform) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kGradient);
  final BLGradientPrivateImpl impl = BLGradientPrivateImpl();
  final BLResult r = blObjectAllocImpl(self, info.bits, impl, implSize);
  if (r != BLResultCode.kSuccess) return r;

  impl.capacity = GradientInternal.capacityFromImplSize(implSize);
  impl.stops = List<BLGradientStop>.generate(
      impl.capacity, (int i) => BLGradientStop(),
      growable: false);
  impl.size = 0;
  impl.transform.resetTo(transform);
  _initValues(impl.values, values, valueCount);
  impl.lut32 = null;
  impl.lut64 = null;
  impl.info32.packed = 0;
  return BLResultCode.kSuccess;
}

// bl::Gradient - Internals - Deep Copy & Mutation
// ===============================================

BLResult _deepCopy(BLObjectCore self, BLObjectCore other, bool copyCache) {
  final int fields = other.d.fields;
  final BLGradientPrivateImpl otherImpl = GradientInternal.getImpl(other);

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = _allocImpl(
      newO,
      GradientInternal.implSizeFromCapacity(otherImpl.capacity),
      otherImpl.values,
      _valueCountTable[GradientInternal.getGradientType(other)],
      otherImpl.transform);
  if (r != BLResultCode.kSuccess) return r;

  _setFields(newO, fields);
  final BLGradientPrivateImpl newImpl = GradientInternal.getImpl(newO);
  newImpl.size =
      _copyStops(newImpl.stops, 0, otherImpl.stops, 0, otherImpl.size);

  if (copyCache) {
    newImpl.lut32 = _copyMaybeNullLut(otherImpl.lut32);
    newImpl.lut64 = _copyMaybeNullLut(otherImpl.lut64);
    newImpl.info32.packed = otherImpl.info32.packed;
  }

  return GradientInternal.replaceInstance(self, newO);
}

BLResult _makeMutable(BLObjectCore self, bool copyCache) {
  // NOTE: `copy_cache` should be a constant so its handling should have zero
  // cost.
  if (!GradientInternal.isImplMutable(GradientInternal.getImpl(self))) {
    return _deepCopy(self, self, copyCache);
  }

  if (!copyCache) return _invalidateLutCache(GradientInternal.getImpl(self));

  return BLResultCode.kSuccess;
}

/// `_d.info.set_fields(fields)`.
void _setFields(BLObjectCore self, int fields) {
  self.d.infoBits = (self.d.infoBits & ~BLObjectInfoBits.kFieldsMask) |
      (fields & BLObjectInfoBits.kFieldsMask);
}

// bl::Gradient - API - Init & Destroy
// ===================================

/// `bl_gradient_init()`.
BLResult blGradientInit(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kGradient].d);
  return BLResultCode.kSuccess;
}

/// `bl_gradient_init_move()`.
BLResult blGradientInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isGradient);

  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kGradient].d);
  return BLResultCode.kSuccess;
}

/// `bl_gradient_init_weak()`.
BLResult blGradientInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isGradient);

  self.d.copyFrom(other.d);
  return GradientInternal.retainInstance(self);
}

/// `bl_gradient_init_as()`.
BLResult blGradientInitAs(BLObjectCore self, int type, List<double>? values,
    int extendMode, List<BLGradientStop>? stops, int n, BLMatrix2D? transform) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kGradient].d);
  return blGradientCreate(self, type, values, extendMode, stops, n, transform);
}

/// `bl_gradient_destroy()`.
BLResult blGradientDestroy(BLObjectCore self) {
  assert(self.d.isGradient);
  return GradientInternal.releaseInstance(self);
}

// bl::Gradient - API - Reset
// ==========================

/// `bl_gradient_reset()`.
BLResult blGradientReset(BLObjectCore self) {
  assert(self.d.isGradient);
  return GradientInternal.replaceInstance(
      self, blObjectDefaults[BLObjectType.kGradient]);
}

// bl::Gradient - API - Assign
// ===========================

/// `bl_gradient_assign_move()`.
BLResult blGradientAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isGradient);
  assert(other.d.isGradient);

  final BLObjectCore tmp = BLObjectCore.view(other.d.clone());
  other.d.copyFrom(blObjectDefaults[BLObjectType.kGradient].d);
  return GradientInternal.replaceInstance(self, tmp);
}

/// `bl_gradient_assign_weak()`.
BLResult blGradientAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isGradient);
  assert(other.d.isGradient);

  GradientInternal.retainInstance(other);
  return GradientInternal.replaceInstance(self, other);
}

/// `bl_gradient_create()`.
BLResult blGradientCreate(BLObjectCore self, int type, List<double>? values,
    int extendMode, List<BLGradientStop>? stops, int n, BLMatrix2D? transform) {
  assert(self.d.isGradient);

  if ((type < 0 || type > BLGradientType.kMaxValue) |
      (extendMode < 0 || extendMode > BLExtendMode.kSimpleMaxValue)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final List<double> valuesData = values ?? _noValues;

  int transformType = BLTransformType.kIdentity;
  final BLMatrix2D transformData;
  if (transform == null) {
    transformData = _noMatrix;
  } else {
    transformData = transform;
    transformType = transform.type();
  }

  int analysis = BLDataAnalysis.kConforming;
  if (n != 0) {
    if (stops == null) return blMakeError(BLResultCode.kErrorInvalidValue);

    analysis = _analyzeStopArray(stops, n);
    if (analysis >= BLDataAnalysis.kInvalidValue) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
  }

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final bool immutable = !GradientInternal.isImplMutable(selfImpl);

  // `(n | immutable_msk) > capacity`.
  if (immutable || n > selfImpl.capacity) {
    final int implSize = blMaxInt(GradientInternal.implSizeFromCapacity(n),
        GradientInternal.kInitialImplSize);

    final BLObjectCore newO = BLObjectCore();
    final BLResult r = _allocImpl(
        newO, implSize, valuesData, _valueCountTable[type], transformData);
    if (r != BLResultCode.kSuccess) return r;

    final BLGradientPrivateImpl newImpl = GradientInternal.getImpl(newO);
    newO.d.infoBits = newO.d.infoBits |
        GradientInternal.packAbcp(type, extendMode, transformType);
    newImpl.size = _copyUnsafeStops(
        newImpl.stops, stops ?? const <BLGradientStop>[], n, analysis);
    return GradientInternal.replaceInstance(self, newO);
  } else {
    _setFields(
        self, GradientInternal.packAbcp(type, extendMode, transformType));
    _initValues(selfImpl.values, valuesData, _valueCountTable[type]);
    selfImpl.size = _copyUnsafeStops(
        selfImpl.stops, stops ?? const <BLGradientStop>[], n, analysis);
    selfImpl.transform.resetTo(transformData);

    return _invalidateLutCache(selfImpl);
  }
}

// bl::Gradient - API - Storage
// ============================

/// `bl_gradient_shrink()`.
BLResult blGradientShrink(BLObjectCore self) {
  assert(self.d.isGradient);

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final int currentSize =
      GradientInternal.implSizeFromCapacity(selfImpl.capacity);
  final int fittingSize = GradientInternal.implSizeFromCapacity(selfImpl.size);

  if (currentSize - fittingSize < blObjectImplAlignment) {
    return BLResultCode.kSuccess;
  }

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = _allocImpl(newO, fittingSize, selfImpl.values,
      BLGradientValue.kMaxValue + 1, selfImpl.transform);
  if (r != BLResultCode.kSuccess) return r;

  final BLGradientPrivateImpl newImpl = GradientInternal.getImpl(newO);
  _setFields(newO, self.d.fields);
  newImpl.size = _copyStops(newImpl.stops, 0, selfImpl.stops, 0, selfImpl.size);
  newImpl.lut32 = _copyMaybeNullLut(selfImpl.lut32);
  newImpl.lut64 = _copyMaybeNullLut(selfImpl.lut64);

  return GradientInternal.replaceInstance(self, newO);
}

/// `bl_gradient_reserve()`.
BLResult blGradientReserve(BLObjectCore self, int n) {
  assert(self.d.isGradient);

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final bool immutable = !GradientInternal.isImplMutable(selfImpl);

  // `(n | immutable_msk) <= capacity`.
  if (!immutable && n <= selfImpl.capacity) return BLResultCode.kSuccess;

  final BLObjectCore newO = BLObjectCore();

  // DEVIATION: upstream allocates `n` stops even when the instance is shared
  // and `n < size()`, then copies all `size()` stops into it (a heap
  // overflow that aborts the X86_64 build, proven by `gradient_dump
  // proof`). The port reserves at least `size()` stops.
  final int implSize = blMaxInt(
      GradientInternal.implSizeFromCapacity(blMaxInt(n, selfImpl.size)),
      GradientInternal.kInitialImplSize);
  final BLResult r = _allocImpl(newO, implSize, selfImpl.values,
      BLGradientValue.kMaxValue + 1, selfImpl.transform);
  if (r != BLResultCode.kSuccess) return r;

  final BLGradientPrivateImpl newImpl = GradientInternal.getImpl(newO);
  _setFields(newO, self.d.fields);
  newImpl.size = _copyStops(newImpl.stops, 0, selfImpl.stops, 0, selfImpl.size);
  newImpl.lut32 = _copyMaybeNullLut(selfImpl.lut32);
  newImpl.lut64 = _copyMaybeNullLut(selfImpl.lut64);

  return GradientInternal.replaceInstance(self, newO);
}

// bl::Gradient - API - Accessors
// ==============================

/// `bl_gradient_get_type()`.
int blGradientGetType(BLObjectCore self) {
  assert(self.d.isGradient);
  return GradientInternal.getGradientType(self);
}

/// `bl_gradient_set_type()`.
BLResult blGradientSetType(BLObjectCore self, int type) {
  assert(self.d.isGradient);

  if (type < 0 || type > BLGradientType.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  GradientInternal.setGradientType(self, type);
  return BLResultCode.kSuccess;
}

/// `bl_gradient_get_extend_mode()`.
int blGradientGetExtendMode(BLObjectCore self) {
  assert(self.d.isGradient);
  return GradientInternal.getExtendMode(self);
}

/// `bl_gradient_set_extend_mode()`.
BLResult blGradientSetExtendMode(BLObjectCore self, int extendMode) {
  assert(self.d.isGradient);

  if (extendMode < 0 || extendMode > BLExtendMode.kSimpleMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  GradientInternal.setExtendMode(self, extendMode);
  return BLResultCode.kSuccess;
}

/// `bl_gradient_get_value()`.
double blGradientGetValue(BLObjectCore self, int index) {
  assert(self.d.isGradient);

  if (index < 0 || index > BLGradientValue.kMaxValue) return Math.nan;

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  return selfImpl.values[index];
}

/// `bl_gradient_set_value()`.
BLResult blGradientSetValue(BLObjectCore self, int index, double value) {
  assert(self.d.isGradient);

  if (index < 0 || index > BLGradientValue.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLResult r = _makeMutable(self, true);
  if (r != BLResultCode.kSuccess) return r;

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  selfImpl.values[index] = value;

  return BLResultCode.kSuccess;
}

/// `bl_gradient_set_values()`.
BLResult blGradientSetValues(
    BLObjectCore self, int index, List<double> values, int valueCount) {
  assert(self.d.isGradient);

  if (index < 0 ||
      index > BLGradientValue.kMaxValue ||
      valueCount > BLGradientValue.kMaxValue + 1 - index) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  if (valueCount == 0) return BLResultCode.kSuccess;

  final BLResult r = _makeMutable(self, true);
  if (r != BLResultCode.kSuccess) return r;

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  for (int i = 0; i < valueCount; i++) {
    selfImpl.values[index + i] = values[i];
  }

  return BLResultCode.kSuccess;
}

// bl::Gradient - API - Stops
// ==========================

/// `bl_gradient_get_size()`.
int blGradientGetSize(BLObjectCore self) {
  assert(self.d.isGradient);
  return GradientInternal.getImpl(self).size;
}

/// `bl_gradient_get_capacity()`.
int blGradientGetCapacity(BLObjectCore self) {
  assert(self.d.isGradient);
  return GradientInternal.getImpl(self).capacity;
}

/// `bl_gradient_get_stops()` - the impl's stop list (its first `size`
/// stops are used; don't modify them).
List<BLGradientStop> blGradientGetStops(BLObjectCore self) {
  assert(self.d.isGradient);
  return GradientInternal.getImpl(self).stops;
}

/// `bl_gradient_reset_stops()`.
BLResult blGradientResetStops(BLObjectCore self) {
  assert(self.d.isGradient);

  if (GradientInternal.getImpl(self).size == 0) return BLResultCode.kSuccess;

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  if (!GradientInternal.isImplMutable(selfImpl)) {
    final BLObjectCore newO = BLObjectCore();

    final int implSize = GradientInternal.kInitialImplSize;
    final BLResult r = _allocImpl(newO, implSize, selfImpl.values,
        BLGradientValue.kMaxValue + 1, selfImpl.transform);
    if (r != BLResultCode.kSuccess) return r;

    _setFields(newO, self.d.fields);
    return GradientInternal.replaceInstance(self, newO);
  } else {
    selfImpl.size = 0;
    return _invalidateLutCache(selfImpl);
  }
}

/// `bl_gradient_assign_stops()`.
BLResult blGradientAssignStops(
    BLObjectCore self, List<BLGradientStop> stops, int n) {
  assert(self.d.isGradient);

  if (n == 0) return blGradientResetStops(self);

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final bool immutable = !GradientInternal.isImplMutable(selfImpl);
  final int analysis = _analyzeStopArray(stops, n);

  if (analysis >= BLDataAnalysis.kInvalidValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  if (immutable || n > selfImpl.capacity) {
    final BLObjectCore newO = BLObjectCore();

    final int implSize = blMaxInt(GradientInternal.implSizeFromCapacity(n),
        GradientInternal.kInitialImplSize);
    final BLResult r = _allocImpl(newO, implSize, selfImpl.values,
        BLGradientValue.kMaxValue + 1, selfImpl.transform);
    if (r != BLResultCode.kSuccess) return r;

    final BLGradientPrivateImpl newImpl = GradientInternal.getImpl(newO);
    _setFields(newO, self.d.fields);
    newImpl.size = _copyUnsafeStops(newImpl.stops, stops, n, analysis);
    return GradientInternal.replaceInstance(self, newO);
  } else {
    selfImpl.size = _copyUnsafeStops(selfImpl.stops, stops, n, analysis);
    return _invalidateLutCache(selfImpl);
  }
}

/// `bl_gradient_add_stop_rgba32()`.
BLResult blGradientAddStopRgba32(BLObjectCore self, double offset, int rgba32) {
  assert(self.d.isGradient);
  return blGradientAddStopRgba64(
      self, offset, RgbaInternal.rgba64FromRgba32(rgba32));
}

/// `bl_gradient_add_stop_rgba64()`.
BLResult blGradientAddStopRgba64(BLObjectCore self, double offset, int rgba64) {
  assert(self.d.isGradient);

  if (!(offset >= 0.0 && offset <= 1.0)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final List<BLGradientStop> stops = selfImpl.stops;

  int i = 0;
  final int n = selfImpl.size;

  if (n != 0 && offset >= stops[0].offset) {
    i = _binarySearchClosestLast(stops, n, offset);

    // If there are two stops that have the same offset then we would replace
    // the second one. This is supported and it would make a sharp
    // transition.
    if (i > 0 && stops[i - 1].offset == offset) {
      return blGradientReplaceStopRgba64(self, i, offset, rgba64);
    }

    // Insert a new stop after `i`.
    i++;
  }

  // If we are here it means that we are going to insert a stop at `i`. All
  // other cases were handled at this point so focus on generic insert, which
  // could be just a special case of append operation, but we don't really
  // care.
  final bool immutable = !GradientInternal.isImplMutable(selfImpl);

  // `(n | immutable_msk) >= capacity`.
  if (immutable || n >= selfImpl.capacity) {
    final BLObjectCore newO = BLObjectCore();

    final int implSize =
        blObjectExpandImplSize(GradientInternal.implSizeFromCapacity(n + 1));
    final BLResult r = _allocImpl(newO, implSize, selfImpl.values,
        BLGradientValue.kMaxValue + 1, selfImpl.transform);
    if (r != BLResultCode.kSuccess) return r;

    final BLGradientPrivateImpl newImpl = GradientInternal.getImpl(newO);
    _setFields(newO, self.d.fields);

    final List<BLGradientStop> newStops = newImpl.stops;
    _copyStops(newStops, 0, stops, 0, i);

    newStops[i].reset(offset, rgba64);
    _copyStops(newStops, i + 1, stops, i, n - i);

    newImpl.size = n + 1;
    return GradientInternal.replaceInstance(self, newO);
  } else {
    _moveStops(stops, i + 1, stops, i, n - i);
    stops[i].reset(offset, rgba64);

    selfImpl.size = n + 1;
    return _invalidateLutCache(selfImpl);
  }
}

/// `bl::binary_search_closest_last()` on the stop offsets.
int _binarySearchClosestLast(List<BLGradientStop> array, int size, double v) {
  if (size == 0) return 0;

  int base = 0;
  int n = size;
  for (int half = n ~/ 2; half != 0; half = n ~/ 2) {
    final int middle = base + half;
    n -= half;
    if (array[middle].offset <= v) base = middle;
  }
  return base;
}

/// `bl::binary_search()` on the stop offsets (-1 is `SIZE_MAX`).
int _binarySearch(List<BLGradientStop> array, int size, double v) {
  if (size == 0) return -1;

  int base = 0;
  int n = size;
  for (int half = n ~/ 2; half != 0; half = n ~/ 2) {
    final int middle = base + half;
    n -= half;
    if (array[middle].offset <= v) base = middle;
  }
  return array[base].offset == v ? base : -1;
}

/// `bl_gradient_remove_stop()`.
BLResult blGradientRemoveStop(BLObjectCore self, int index) {
  assert(self.d.isGradient);
  return blGradientRemoveStopsByIndex(self, index, index + 1);
}

/// `bl_gradient_remove_stop_by_offset()`.
BLResult blGradientRemoveStopByOffset(
    BLObjectCore self, double offset, bool all) {
  assert(self.d.isGradient);

  if (!(offset >= 0.0 && offset <= 1.0)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final int size = selfImpl.size;
  final List<BLGradientStop> stops = selfImpl.stops;

  for (int a = 0; a < size; a++) {
    if (stops[a].offset > offset) break;

    if (stops[a].offset == offset) {
      int b = a + 1;

      if (all) {
        while (b < size) {
          if (stops[b].offset != offset) break;
          b++;
        }
      }
      return blGradientRemoveStopsByIndex(self, a, b);
    }
  }

  return BLResultCode.kSuccess;
}

/// `bl_gradient_remove_stops_by_index()` ([rEnd] may be [blSizeMax]-like
/// large values; negative values are treated as `SIZE_MAX`).
BLResult blGradientRemoveStopsByIndex(BLObjectCore self, int rStart, int rEnd) {
  assert(self.d.isGradient);

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final int size = selfImpl.size;

  // `size_t` arguments: negative ints stand for huge unsigned values.
  final int index = rStart < 0 ? blSizeMaxInt : rStart;
  final int end = blMinInt(rEnd < 0 ? blSizeMaxInt : rEnd, size);

  if (index > size || end < index) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  if (index == end) return BLResultCode.kSuccess;

  final List<BLGradientStop> stops = selfImpl.stops;

  final int removedCount = end - index;
  final int shiftedCount = size - end;
  final int afterCount = size - removedCount;

  if (!GradientInternal.isImplMutable(selfImpl)) {
    final BLObjectCore newO = BLObjectCore();
    final BLResult r = _allocImpl(
        newO,
        GradientInternal.implSizeFromCapacity(afterCount),
        selfImpl.values,
        BLGradientValue.kMaxValue + 1,
        selfImpl.transform);
    if (r != BLResultCode.kSuccess) return r;

    final BLGradientPrivateImpl newImpl = GradientInternal.getImpl(newO);
    _setFields(newO, self.d.fields);

    final List<BLGradientStop> newStops = newImpl.stops;
    _copyStops(newStops, 0, stops, 0, index);
    _copyStops(newStops, index, stops, end, shiftedCount);
    // DEVIATION: upstream never sets `new_impl->size` here, so removing
    // stops of a shared gradient leaves it empty (proven by `gradient_dump
    // proof`).
    newImpl.size = afterCount;
    return GradientInternal.replaceInstance(self, newO);
  } else {
    _moveStops(stops, index, stops, end, shiftedCount);
    selfImpl.size = afterCount;
    return _invalidateLutCache(selfImpl);
  }
}

/// The largest `size_t` the port uses for index arguments.
const int blSizeMaxInt = 0x7FFFFFFFFFFFFFFF;

/// `bl_gradient_remove_stops_by_offset()`.
BLResult blGradientRemoveStopsByOffset(
    BLObjectCore self, double offsetMin, double offsetMax) {
  assert(self.d.isGradient);

  if (offsetMax < offsetMin) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  if (GradientInternal.getImpl(self).size == 0) return BLResultCode.kSuccess;

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final List<BLGradientStop> stops = selfImpl.stops;

  final int size = selfImpl.size;
  int a;
  int b;

  for (a = 0; a < size && stops[a].offset < offsetMin; a++) {}
  for (b = a; b < size && stops[b].offset <= offsetMax; b++) {}

  if (a >= b) return BLResultCode.kSuccess;

  return blGradientRemoveStopsByIndex(self, a, b);
}

/// `bl_gradient_replace_stop_rgba32()`.
BLResult blGradientReplaceStopRgba32(
    BLObjectCore self, int index, double offset, int rgba32) {
  assert(self.d.isGradient);
  return blGradientReplaceStopRgba64(
      self, index, offset, RgbaInternal.rgba64FromRgba32(rgba32));
}

/// `bl_gradient_replace_stop_rgba64()`.
BLResult blGradientReplaceStopRgba64(
    BLObjectCore self, int index, double offset, int rgba64) {
  assert(self.d.isGradient);

  if (index < 0 || index >= GradientInternal.getImpl(self).size) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLResult r = _makeMutable(self, false);
  if (r != BLResultCode.kSuccess) return r;

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final List<BLGradientStop> stops = selfImpl.stops;

  if (stops[index].offset == offset) {
    stops[index].rgba.value = rgba64;
    return BLResultCode.kSuccess;
  } else {
    final BLResult r2 = blGradientRemoveStop(self, index);
    if (r2 != BLResultCode.kSuccess) return r2;
    return blGradientAddStopRgba64(self, offset, rgba64);
  }
}

/// `bl_gradient_index_of_stop()` (-1 is `SIZE_MAX`).
int blGradientIndexOfStop(BLObjectCore self, double offset) {
  assert(self.d.isGradient);

  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);
  final List<BLGradientStop> stops = selfImpl.stops;

  final int n = selfImpl.size;
  if (n == 0) return -1;

  int i = _binarySearch(stops, n, offset);
  if (i == -1) return -1;

  if (i > 0 && stops[i - 1].offset == offset) i--;

  return i;
}

// bl::Gradient - API - Transform
// ==============================

/// `bl_gradient_get_transform()`.
BLResult blGradientGetTransform(BLObjectCore self, BLMatrix2D transformOut) {
  assert(self.d.isGradient);

  transformOut.resetTo(GradientInternal.getImpl(self).transform);
  return BLResultCode.kSuccess;
}

/// `bl_gradient_get_transform_type()`.
int blGradientGetTransformType(BLObjectCore self) {
  assert(self.d.isGradient);
  return GradientInternal.getTransformType(self);
}

/// `bl_gradient_apply_transform_op()` (see [blMatrix2DApplyOp] for
/// [opData]).
BLResult blGradientApplyTransformOp(
    BLObjectCore self, int opType, Object? opData) {
  assert(self.d.isGradient);

  if (opType < 0 || opType > BLTransformOp.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  if (opType == BLTransformOp.kReset &&
      GradientInternal.getTransformType(self) == BLTransformType.kIdentity) {
    return BLResultCode.kSuccess;
  }

  final BLResult r = _makeMutable(self, true);
  if (r != BLResultCode.kSuccess) return r;
  final BLGradientPrivateImpl selfImpl = GradientInternal.getImpl(self);

  blMatrix2DApplyOp(selfImpl.transform, opType, opData);
  GradientInternal.setTransformType(self, selfImpl.transform.type());

  return BLResultCode.kSuccess;
}

// bl::Gradient - API - Equals
// ===========================

/// `bl_gradient_equals()`.
bool blGradientEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isGradient);
  assert(b.d.isGradient);

  final BLGradientPrivateImpl aImpl = GradientInternal.getImpl(a);
  final BLGradientPrivateImpl bImpl = GradientInternal.getImpl(b);

  if (a.d.infoBits != b.d.infoBits) return false;

  if (identical(aImpl, bImpl)) return true;

  final int size = aImpl.size;
  final bool eq = aImpl.transform.equals(bImpl.transform) && size == bImpl.size;
  if (!eq) return false;

  // `memcmp()` of the stops.
  for (int i = 0; i < size; i++) {
    final BLGradientStop sa = aImpl.stops[i];
    final BLGradientStop sb = bImpl.stops[i];
    if (Math.f64ToBits(sa.offset) != Math.f64ToBits(sb.offset) ||
        sa.rgba.value != sb.rgba.value) {
      return false;
    }
  }
  return true;
}

// bl::Gradient - Runtime Registration
// ===================================

/// `bl_gradient_rt_init()`.
void blGradientRtInit(BLRuntimeContext rt) {
  _defaultImpl.transform.reset();

  blObjectDefaultsRaw[BLObjectType.kGradient].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kGradient), _defaultImpl);
  // `bl_var_equals()` calls `bl_gradient_equals()` (see var.dart).
  blVarEqualsFuncs[BLObjectType.kGradient] = blGradientEquals;
}

// BLGradient - C++ API
// ====================

/// `BLGradientCore` / `BLGradient`.
final class BLGradient extends BLObjectCore {
  /// `kDefaultSignature`.
  static final int kDefaultSignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kGradient) |
          BLObjectInfoBits.kDFlag;

  /// `BLGradient()`.
  BLGradient() {
    blGradientInit(this);
  }

  /// `BLGradient(const BLGradient&)` - weak copy.
  BLGradient.from(BLGradient other) {
    blGradientInitWeak(this, other);
  }

  /// `BLGradient(BLGradient&&)`.
  BLGradient.move(BLGradient other) {
    blGradientInitMove(this, other);
  }

  /// `BLGradient(BLGradientType type, const double* values = nullptr)`.
  BLGradient.ofType(int type, [List<double>? values]) {
    blGradientInitAs(this, type, values, BLExtendMode.kPad, null, 0, null);
  }

  /// `BLGradient(const BLLinearGradientValues&, extend_mode, stops, n,
  /// transform)`.
  BLGradient.linear(BLLinearGradientValues values,
      [int extendMode = BLExtendMode.kPad,
      List<BLGradientStop>? stops,
      int n = 0,
      BLMatrix2D? transform]) {
    blGradientInitAs(this, BLGradientType.kLinear, values.toList(), extendMode,
        stops, stops == null ? 0 : n, transform);
  }

  /// `BLGradient(const BLRadialGradientValues&, ...)`.
  BLGradient.radial(BLRadialGradientValues values,
      [int extendMode = BLExtendMode.kPad,
      List<BLGradientStop>? stops,
      int n = 0,
      BLMatrix2D? transform]) {
    blGradientInitAs(this, BLGradientType.kRadial, values.toList(), extendMode,
        stops, stops == null ? 0 : n, transform);
  }

  /// `BLGradient(const BLConicGradientValues&, ...)`.
  BLGradient.conic(BLConicGradientValues values,
      [int extendMode = BLExtendMode.kPad,
      List<BLGradientStop>? stops,
      int n = 0,
      BLMatrix2D? transform]) {
    blGradientInitAs(this, BLGradientType.kConic, values.toList(), extendMode,
        stops, stops == null ? 0 : n, transform);
  }

  /// A `BLGradient` view of the given detail (upstream's `dcast()`).
  BLGradient.view(super.d) : super.view();

  BLGradientPrivateImpl get _impl => GradientInternal.getImpl(this);

  /// `~BLGradient()`.
  BLResult destroy() => blGradientDestroy(this);

  bool equals(BLGradient other) => blGradientEquals(this, other);

  @override
  bool operator ==(Object other) => other is BLGradient && equals(other);

  @override
  int get hashCode => d.infoBits;

  BLResult reset() => blGradientReset(this);

  void swap(BLGradient other) => d.swap(other.d);

  // Create Gradient
  // ---------------

  BLResult createLinear(BLLinearGradientValues values,
          [int extendMode = BLExtendMode.kPad,
          List<BLGradientStop>? stops,
          int n = 0,
          BLMatrix2D? transform]) =>
      blGradientCreate(this, BLGradientType.kLinear, values.toList(),
          extendMode, stops, stops == null ? 0 : n, transform);

  BLResult createRadial(BLRadialGradientValues values,
          [int extendMode = BLExtendMode.kPad,
          List<BLGradientStop>? stops,
          int n = 0,
          BLMatrix2D? transform]) =>
      blGradientCreate(this, BLGradientType.kRadial, values.toList(),
          extendMode, stops, stops == null ? 0 : n, transform);

  BLResult createConic(BLConicGradientValues values,
          [int extendMode = BLExtendMode.kPad,
          List<BLGradientStop>? stops,
          int n = 0,
          BLMatrix2D? transform]) =>
      blGradientCreate(this, BLGradientType.kConic, values.toList(), extendMode,
          stops, stops == null ? 0 : n, transform);

  // Accessors
  // ---------

  int get type => d.info.aField;
  BLResult setType(int type) => blGradientSetType(this, type);

  int get extendMode => d.info.bField;
  BLResult setExtendMode(int extendMode) =>
      blGradientSetExtendMode(this, extendMode);
  BLResult resetExtendMode() =>
      blGradientSetExtendMode(this, BLExtendMode.kPad);

  double value(int index) {
    assert(index >= 0 && index <= BLGradientValue.kMaxValue);
    return _impl.values[index];
  }

  BLLinearGradientValues get linear => _impl.linear;
  BLRadialGradientValues get radial => _impl.radial;
  BLConicGradientValues get conic => _impl.conic;

  BLResult setValue(int index, double value) =>
      blGradientSetValue(this, index, value);

  BLResult setValues(int index, List<double> values, int n) =>
      blGradientSetValues(this, index, values, n);

  BLResult setLinearValues(BLLinearGradientValues values) =>
      setValues(0, values.toList(), 4);
  BLResult setRadialValues(BLRadialGradientValues values) =>
      setValues(0, values.toList(), 6);
  BLResult setConicValues(BLConicGradientValues values) =>
      setValues(0, values.toList(), 4);

  double get x0 => _impl.values[BLGradientValue.kCommonX0];
  double get y0 => _impl.values[BLGradientValue.kCommonY0];
  double get x1 => _impl.values[BLGradientValue.kCommonX1];
  double get y1 => _impl.values[BLGradientValue.kCommonY1];
  double get r0 => _impl.values[BLGradientValue.kRadialR0];
  double get r1 => _impl.values[BLGradientValue.kRadialR1];
  double get angle => _impl.values[BLGradientValue.kConicAngle];
  double get conicAngle => _impl.values[BLGradientValue.kConicAngle];
  double get conicRepeat => _impl.values[BLGradientValue.kConicRepeat];

  BLResult setX0(double value) => setValue(BLGradientValue.kCommonX0, value);
  BLResult setY0(double value) => setValue(BLGradientValue.kCommonY0, value);
  BLResult setX1(double value) => setValue(BLGradientValue.kCommonX1, value);
  BLResult setY1(double value) => setValue(BLGradientValue.kCommonY1, value);
  BLResult setR0(double value) => setValue(BLGradientValue.kRadialR0, value);
  BLResult setR1(double value) => setValue(BLGradientValue.kRadialR1, value);
  BLResult setAngle(double value) =>
      setValue(BLGradientValue.kConicAngle, value);
  BLResult setConicAngle(double value) =>
      setValue(BLGradientValue.kConicAngle, value);
  BLResult setConicRepeat(double value) =>
      setValue(BLGradientValue.kConicRepeat, value);

  // Gradient Stops
  // --------------

  bool get isEmpty => _impl.size == 0;
  int get size => _impl.size;
  int get capacity => _impl.capacity;

  BLResult reserve(int n) => blGradientReserve(this, n);
  BLResult shrink() => blGradientShrink(this);

  /// `stops()` - the impl's stop list (only the first [size] are used).
  List<BLGradientStop> get stops => _impl.stops;

  /// `stop_at(i)`.
  BLGradientStop stopAt(int i) {
    assert(i < size);
    return _impl.stops[i];
  }

  BLResult assign(BLGradient other) => blGradientAssignWeak(this, other);
  BLResult assignMove(BLGradient other) => blGradientAssignMove(this, other);

  BLResult resetStops() => blGradientResetStops(this);
  BLResult assignStops(List<BLGradientStop> stops, [int? n]) =>
      blGradientAssignStops(this, stops, n ?? stops.length);

  BLResult addStopRgba32(double offset, BLRgba32 rgba32) =>
      blGradientAddStopRgba32(this, offset, rgba32.value);
  BLResult addStopRgba64(double offset, BLRgba64 rgba64) =>
      blGradientAddStopRgba64(this, offset, rgba64.value);

  BLResult removeStop(int index) => blGradientRemoveStop(this, index);
  BLResult removeStopByOffset(double offset, [bool all = true]) =>
      blGradientRemoveStopByOffset(this, offset, all);
  BLResult removeStops(BLRange range) =>
      blGradientRemoveStopsByIndex(this, range.start, range.end);
  BLResult removeStopsByOffset(double offsetMin, double offsetMax) =>
      blGradientRemoveStopsByOffset(this, offsetMin, offsetMax);

  BLResult replaceStopRgba32(int index, double offset, BLRgba32 rgba32) =>
      blGradientReplaceStopRgba32(this, index, offset, rgba32.value);
  BLResult replaceStopRgba64(int index, double offset, BLRgba64 rgba64) =>
      blGradientReplaceStopRgba64(this, index, offset, rgba64.value);

  /// `index_of_stop()` (-1 is `SIZE_MAX`).
  int indexOfStop(double offset) => blGradientIndexOfStop(this, offset);

  // Transformations
  // ---------------

  BLMatrix2D get transform => _impl.transform;
  int get transformType => d.info.cField;
  bool get hasTransform => transformType != BLTransformType.kIdentity;

  BLResult applyTransformOp(int opType, Object? opData) =>
      blGradientApplyTransformOp(this, opType, opData);

  BLResult setTransform(BLMatrix2D transform) =>
      applyTransformOp(BLTransformOp.kAssign, transform);
  BLResult resetTransform() => applyTransformOp(BLTransformOp.kReset, null);

  BLResult translate(double x, double y) =>
      applyTransformOp(BLTransformOp.kTranslate, <double>[x, y]);
  BLResult scale(double x, [double? y]) =>
      applyTransformOp(BLTransformOp.kScale, <double>[x, y ?? x]);
  BLResult skew(double x, double y) =>
      applyTransformOp(BLTransformOp.kSkew, <double>[x, y]);
  BLResult rotate(double angle) =>
      applyTransformOp(BLTransformOp.kRotate, <double>[angle]);
  BLResult rotatePt(double angle, double x, double y) =>
      applyTransformOp(BLTransformOp.kRotatePt, <double>[angle, x, y]);
  BLResult applyTransform(BLMatrix2D transform) =>
      applyTransformOp(BLTransformOp.kTransform, transform);

  BLResult postTranslate(double x, double y) =>
      applyTransformOp(BLTransformOp.kPostTranslate, <double>[x, y]);
  BLResult postScale(double x, [double? y]) =>
      applyTransformOp(BLTransformOp.kPostScale, <double>[x, y ?? x]);
  BLResult postSkew(double x, double y) =>
      applyTransformOp(BLTransformOp.kPostSkew, <double>[x, y]);
  BLResult postRotate(double angle) =>
      applyTransformOp(BLTransformOp.kPostRotate, <double>[angle]);
  BLResult postRotatePt(double angle, double x, double y) =>
      applyTransformOp(BLTransformOp.kPostRotatePt, <double>[angle, x, y]);
  BLResult postTransform(BLMatrix2D transform) =>
      applyTransformOp(BLTransformOp.kPostTransform, transform);
}
