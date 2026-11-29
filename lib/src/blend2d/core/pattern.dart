// Port of blend2d/core/pattern.h, pattern_p.h and pattern.cpp (`BLPattern`).

import 'geometry.dart';
import 'api.dart';
import 'image.dart';
import 'matrix.dart';
import 'object.dart';
import 'result.dart';
import 'runtime.dart';
import 'var.dart' show blVarEqualsFuncs;

/// `BLPatternQuality`.
abstract final class BLPatternQuality {
  /// Nearest neighbor interpolation.
  static const int kNearest = 0;

  /// Bilinear interpolation.
  static const int kBilinear = 1;

  static const int kMaxValue = 1;
}

/// `BLPatternImpl` + `BLPatternPrivateImpl`.
class BLPatternPrivateImpl extends BLObjectImpl {
  /// Image used by the pattern.
  final BLImage image = BLImage.view(BLObjectDetail());

  /// Image area.
  final BLRectI area = BLRectI();

  /// Pattern transformation matrix.
  final BLMatrix2D transform = BLMatrix2D();

  @override
  BLResult freeImpl() => PatternInternal.freeImpl(this);
}

/// `bl::PatternInternal`.
abstract final class PatternInternal {
  // Common Functionality (Impl)
  // ---------------------------

  static bool isImplMutable(BLPatternPrivateImpl impl) =>
      ObjectInternal.isImplMutable(impl);

  /// `free_impl()`.
  static BLResult freeImpl(BLPatternPrivateImpl impl) {
    blImageDestroy(impl.image);
    return ObjectInternal.freeImpl(impl);
  }

  /// `release_impl<RCMode::kMaybe>()`.
  static BLResult releaseImpl(BLPatternPrivateImpl impl) =>
      ObjectInternal.derefImplAndTestMaybe(impl)
          ? freeImpl(impl)
          : BLResultCode.kSuccess;

  // Common Functionality (Instance)
  // -------------------------------

  static BLPatternPrivateImpl getImpl(BLObjectCore self) =>
      self.d.impl! as BLPatternPrivateImpl;

  static bool isInstanceMutable(BLObjectCore self) =>
      isImplMutable(getImpl(self));

  static BLResult retainInstance(BLObjectCore self, [int n = 1]) =>
      ObjectInternal.retainInstance(self, n);

  static BLResult releaseInstance(BLObjectCore self) =>
      releaseImpl(getImpl(self));

  static BLResult replaceInstance(BLObjectCore self, BLObjectCore other) {
    final BLPatternPrivateImpl impl = getImpl(self);
    self.d.copyFrom(other.d);
    return releaseImpl(impl);
  }

  // Accessors
  // ---------

  static int getExtendMode(BLObjectCore self) => self.d.info.bField;
  static int getTransformType(BLObjectCore self) => self.d.info.cField;

  static void setExtendMode(BLObjectCore self, int extendMode) =>
      self.d.info = self.d.info
          .withField(BLObjectInfoShift.kB, BLObjectInfoBits.kBMask, extendMode);

  static void setTransformType(BLObjectCore self, int transformType) =>
      self.d.info = self.d.info.withField(
          BLObjectInfoShift.kC, BLObjectInfoBits.kCMask, transformType);

  /// `is_area_valid(area, size)` (unsigned comparisons).
  static bool isAreaValid(BLRectI area, BLSizeI size) {
    const int m = 0xFFFFFFFF;
    final int ax = area.x & m;
    final int ay = area.y & m;
    final int aw = area.w & m;
    final int ah = area.h & m;
    final int sw = size.w & m;
    final int sh = size.h & m;
    return (ax < sw) &
        (ay < sh) &
        (aw <= ((sw - ax) & m)) &
        (ah <= ((sh - ay) & m));
  }

  /// `is_area_valid_and_non_zero(area, size)` (unsigned comparisons).
  static bool isAreaValidAndNonZero(BLRectI area, BLSizeI size) {
    const int m = 0xFFFFFFFF;
    final int ax = area.x & m;
    final int ay = area.y & m;
    final int aw = area.w & m;
    final int ah = area.h & m;
    final int sw = size.w & m;
    final int sh = size.h & m;
    return (ax < sw) &
        (ay < sh) &
        (((aw - 1) & m) < ((sw - ax) & m)) &
        (((ah - 1) & m) < ((sh - ay) & m));
  }
}

// bl::Pattern - Globals
// =====================

/// `default_impl` (eternal impl, not reference counted).
final BLPatternPrivateImpl _defaultImpl = BLPatternPrivateImpl();

/// `bl::TransformInternal::identity_transform`.
final BLMatrix2D _identityTransform = BLMatrix2D();

// bl::Pattern - Internals
// =======================

BLResult _allocImpl(BLObjectCore self, BLObjectCore image, BLRectI area,
    int extendMode, BLMatrix2D transform, int transformType) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kPattern);
  final BLPatternPrivateImpl impl = BLPatternPrivateImpl();
  final BLResult r = blObjectAllocImpl(self, info.bits, impl);
  if (r != BLResultCode.kSuccess) return r;

  PatternInternal.setExtendMode(self, extendMode);
  PatternInternal.setTransformType(self, transformType);

  blImageInitWeak(impl.image, image);
  impl.transform.resetTo(transform);
  impl.area.resetTo(area);

  return BLResultCode.kSuccess;
}

BLResult _makeMutableCopyOf(BLObjectCore self, BLObjectCore other) {
  final BLPatternPrivateImpl otherImpl = PatternInternal.getImpl(other);

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = _allocImpl(
      newO,
      otherImpl.image,
      otherImpl.area,
      PatternInternal.getExtendMode(self),
      otherImpl.transform,
      PatternInternal.getTransformType(self));
  if (r != BLResultCode.kSuccess) return r;

  return PatternInternal.replaceInstance(self, newO);
}

BLResult _makeMutable(BLObjectCore self) {
  if (!PatternInternal.isImplMutable(PatternInternal.getImpl(self))) {
    return _makeMutableCopyOf(self, self);
  } else {
    return BLResultCode.kSuccess;
  }
}

BLObjectCore _defaultImageObject() => blObjectDefaults[BLObjectType.kImage];

BLImagePrivateImpl _imageImpl(BLObjectCore image) =>
    ImageInternal.getImpl(image);

// bl::Pattern - API - Init & Destroy
// ==================================

/// `bl_pattern_init()`.
BLResult blPatternInit(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kPattern].d);
  return BLResultCode.kSuccess;
}

/// `bl_pattern_init_move()`.
BLResult blPatternInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isPattern);

  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kPattern].d);
  return BLResultCode.kSuccess;
}

/// `bl_pattern_init_weak()`.
BLResult blPatternInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isPattern);

  self.d.copyFrom(other.d);
  return PatternInternal.retainInstance(self);
}

/// `bl_pattern_init_as()`.
BLResult blPatternInitAs(BLObjectCore self, BLObjectCore? image, BLRectI? area,
    int extendMode, BLMatrix2D? transform) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kPattern].d);

  final BLObjectCore img = image ?? _defaultImageObject();

  final BLImagePrivateImpl imageImpl = _imageImpl(img);
  final BLRectI imageArea = BLRectI(0, 0, imageImpl.size.w, imageImpl.size.h);

  if (extendMode < 0 || extendMode > BLExtendMode.kComplexMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLRectI a;
  if (area == null) {
    a = imageArea;
  } else if (!area.equals(imageArea) &&
      !PatternInternal.isAreaValid(area, imageImpl.size)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  } else {
    a = area;
  }

  int transformType = BLTransformType.kIdentity;
  final BLMatrix2D t;
  if (transform == null) {
    t = _identityTransform;
  } else {
    t = transform;
    transformType = transform.type();
  }

  return _allocImpl(self, img, a, extendMode, t, transformType);
}

/// `bl_pattern_destroy()`.
BLResult blPatternDestroy(BLObjectCore self) {
  assert(self.d.isPattern);
  return PatternInternal.releaseInstance(self);
}

// bl::Pattern - API - Reset
// =========================

/// `bl_pattern_reset()`.
BLResult blPatternReset(BLObjectCore self) {
  assert(self.d.isPattern);
  return PatternInternal.replaceInstance(
      self, blObjectDefaults[BLObjectType.kPattern]);
}

// bl::Pattern - API - Assign
// ==========================

/// `bl_pattern_assign_move()`.
BLResult blPatternAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isPattern);
  assert(other.d.isPattern);

  final BLObjectCore tmp = BLObjectCore.view(other.d.clone());
  other.d.copyFrom(blObjectDefaults[BLObjectType.kPattern].d);
  return PatternInternal.replaceInstance(self, tmp);
}

/// `bl_pattern_assign_weak()`.
BLResult blPatternAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isPattern);
  assert(other.d.isPattern);

  PatternInternal.retainInstance(other);
  return PatternInternal.replaceInstance(self, other);
}

/// `bl_pattern_assign_deep()`.
BLResult blPatternAssignDeep(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isPattern);
  assert(other.d.isPattern);

  if (!PatternInternal.isInstanceMutable(self)) {
    return _makeMutableCopyOf(self, other);
  }

  final BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);
  final BLPatternPrivateImpl otherImpl = PatternInternal.getImpl(other);

  PatternInternal.setExtendMode(self, other.d.info.bField);
  PatternInternal.setTransformType(self, other.d.info.cField);
  selfImpl.transform.resetTo(otherImpl.transform);
  selfImpl.area.resetTo(otherImpl.area);
  return blImageAssignWeak(selfImpl.image, otherImpl.image);
}

// bl::Pattern - API - Create
// ==========================

/// `bl_pattern_create()`.
BLResult blPatternCreate(BLObjectCore self, BLObjectCore? image, BLRectI? area,
    int extendMode, BLMatrix2D? transform) {
  assert(self.d.isPattern);

  final BLObjectCore img = image ?? _defaultImageObject();

  final BLImagePrivateImpl imageImpl = _imageImpl(img);
  final BLRectI imageArea = BLRectI(0, 0, imageImpl.size.w, imageImpl.size.h);

  if (extendMode < 0 || extendMode > BLExtendMode.kComplexMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLRectI a;
  if (area == null) {
    a = imageArea;
  } else if (!area.equals(imageArea) &&
      !PatternInternal.isAreaValid(area, imageImpl.size)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  } else {
    a = area;
  }

  int transformType = BLTransformType.kIdentity;
  final BLMatrix2D t;
  if (transform == null) {
    t = _identityTransform;
  } else {
    t = transform;
    transformType = transform.type();
  }

  if (!PatternInternal.isInstanceMutable(self)) {
    final BLObjectCore newO = BLObjectCore();
    final BLResult r = _allocImpl(newO, img, a, extendMode, t, transformType);
    if (r != BLResultCode.kSuccess) return r;

    return PatternInternal.replaceInstance(self, newO);
  } else {
    final BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);

    PatternInternal.setExtendMode(self, extendMode);
    PatternInternal.setTransformType(self, transformType);
    selfImpl.area.resetTo(a);
    selfImpl.transform.resetTo(t);

    return blImageAssignWeak(selfImpl.image, img);
  }
}

// bl::Pattern - API - Image & Area
// ================================

/// `bl_pattern_get_image()`.
BLResult blPatternGetImage(BLObjectCore self, BLObjectCore image) {
  assert(self.d.isPattern);

  final BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);
  return blImageAssignWeak(image, selfImpl.image);
}

/// `bl_pattern_set_image()`.
BLResult blPatternSetImage(
    BLObjectCore self, BLObjectCore? image, BLRectI? area) {
  assert(self.d.isPattern);

  final BLObjectCore img = image ?? _defaultImageObject();

  final BLImagePrivateImpl imageImpl = _imageImpl(img);
  final BLRectI imageArea = BLRectI(0, 0, imageImpl.size.w, imageImpl.size.h);

  final BLRectI a;
  if (area == null) {
    a = imageArea;
  } else if (!area.equals(imageArea) &&
      !PatternInternal.isAreaValid(area, imageImpl.size)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  } else {
    a = area;
  }

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;
  final BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);

  selfImpl.area.resetTo(a);
  return blImageAssignWeak(selfImpl.image, img);
}

/// `bl_pattern_reset_image()`.
BLResult blPatternResetImage(BLObjectCore self) {
  assert(self.d.isPattern);
  return blPatternSetImage(self, null, null);
}

/// `bl_pattern_get_area()`.
BLResult blPatternGetArea(BLObjectCore self, BLRectI areaOut) {
  assert(self.d.isPattern);

  final BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);
  areaOut.resetTo(selfImpl.area);
  return BLResultCode.kSuccess;
}

/// `bl_pattern_set_area()`.
BLResult blPatternSetArea(BLObjectCore self, BLRectI area) {
  assert(self.d.isPattern);

  BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);
  final BLImagePrivateImpl imageImpl = _imageImpl(selfImpl.image);

  if (!PatternInternal.isAreaValid(area, imageImpl.size)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;
  selfImpl = PatternInternal.getImpl(self);
  selfImpl.area.resetTo(area);
  return BLResultCode.kSuccess;
}

/// `bl_pattern_reset_area()`.
BLResult blPatternResetArea(BLObjectCore self) {
  assert(self.d.isPattern);

  BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);
  final BLSizeI size = _imageImpl(selfImpl.image).size;

  if (selfImpl.area.equals(BLRectI(0, 0, size.w, size.h))) {
    return BLResultCode.kSuccess;
  }

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;
  selfImpl = PatternInternal.getImpl(self);
  selfImpl.area.reset(0, 0, size.w, size.h);
  return BLResultCode.kSuccess;
}

// bl::Pattern - API - Extend Mode
// ===============================

/// `bl_pattern_get_extend_mode()`.
int blPatternGetExtendMode(BLObjectCore self) {
  assert(self.d.isPattern);
  return PatternInternal.getExtendMode(self);
}

/// `bl_pattern_set_extend_mode()`.
BLResult blPatternSetExtendMode(BLObjectCore self, int extendMode) {
  assert(self.d.isPattern);

  if (extendMode < 0 || extendMode > BLExtendMode.kComplexMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  PatternInternal.setExtendMode(self, extendMode);
  return BLResultCode.kSuccess;
}

// bl::Pattern - API - Transform
// =============================

/// `bl_pattern_get_transform()`.
BLResult blPatternGetTransform(BLObjectCore self, BLMatrix2D transformOut) {
  assert(self.d.isPattern);

  if (PatternInternal.getTransformType(self) == BLTransformType.kIdentity) {
    transformOut.reset();
  } else {
    final BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);
    transformOut.resetTo(selfImpl.transform);
  }

  return BLResultCode.kSuccess;
}

/// `bl_pattern_get_transform_type()`.
int blPatternGetTransformType(BLObjectCore self) {
  assert(self.d.isPattern);
  return PatternInternal.getTransformType(self);
}

/// `bl_pattern_apply_transform_op()` (see [blMatrix2DApplyOp] for
/// [opData]).
BLResult blPatternApplyTransformOp(
    BLObjectCore self, int opType, Object? opData) {
  assert(self.d.isPattern);

  if (opType < 0 || opType > BLTransformOp.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  if (opType == BLTransformOp.kReset &&
      PatternInternal.getTransformType(self) == BLTransformType.kIdentity) {
    return BLResultCode.kSuccess;
  }

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;
  final BLPatternPrivateImpl selfImpl = PatternInternal.getImpl(self);

  blMatrix2DApplyOp(selfImpl.transform, opType, opData);
  PatternInternal.setTransformType(self, selfImpl.transform.type());

  return BLResultCode.kSuccess;
}

// bl::Pattern - API - Equality & Comparison
// =========================================

/// `bl_pattern_equals()`.
bool blPatternEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isPattern);
  assert(b.d.isPattern);

  final bool eq =
      (PatternInternal.getExtendMode(a) == PatternInternal.getExtendMode(b)) &
          (PatternInternal.getTransformType(a) ==
              PatternInternal.getTransformType(b));

  if (!eq) return false;

  final BLPatternPrivateImpl aImpl = PatternInternal.getImpl(a);
  final BLPatternPrivateImpl bImpl = PatternInternal.getImpl(b);

  if (identical(aImpl, bImpl)) return true;

  if (!(aImpl.transform.equals(bImpl.transform) &
      aImpl.area.equals(bImpl.area))) {
    return false;
  }

  return blImageEquals(aImpl.image, bImpl.image);
}

// bl::Pattern - Runtime Registration
// ==================================

/// `bl_pattern_rt_init()`.
void blPatternRtInit(BLRuntimeContext rt) {
  blImageInit(_defaultImpl.image);
  _defaultImpl.transform.reset();

  blObjectDefaultsRaw[BLObjectType.kPattern].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kPattern) |
          BLObjectInfo.packAbcp(0, BLExtendMode.kRepeat),
      _defaultImpl);
  // `bl_var_equals()` calls `bl_pattern_equals()` (see var.dart).
  blVarEqualsFuncs[BLObjectType.kPattern] = blPatternEquals;
}

// BLPattern - C++ API
// ===================

/// `BLPatternCore` / `BLPattern`.
final class BLPattern extends BLObjectCore {
  /// `kDefaultSignature`.
  static final int kDefaultSignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kPattern) |
          BLObjectInfo.packAbcp(0, BLExtendMode.kRepeat) |
          BLObjectInfoBits.kDFlag;

  /// `BLPattern()`.
  BLPattern() {
    blPatternInit(this);
  }

  /// `BLPattern(const BLPattern&)` - weak copy.
  BLPattern.from(BLPattern other) {
    blPatternInitWeak(this, other);
  }

  /// `BLPattern(BLPattern&&)`.
  BLPattern.move(BLPattern other) {
    blPatternInitMove(this, other);
  }

  /// `BLPattern(const BLImage&, [const BLRectI& area], extend_mode,
  /// [transform])`.
  BLPattern.withImage(BLImage image,
      {BLRectI? area,
      int extendMode = BLExtendMode.kRepeat,
      BLMatrix2D? transform}) {
    blPatternInitAs(this, image, area, extendMode, transform);
  }

  /// A `BLPattern` view of the given detail (upstream's `dcast()`).
  BLPattern.view(super.d) : super.view();

  /// `~BLPattern()`.
  BLResult destroy() => blPatternDestroy(this);

  BLResult reset() => blPatternReset(this);

  void swap(BLPattern other) => d.swap(other.d);

  BLResult assign(BLPattern other) => blPatternAssignWeak(this, other);
  BLResult assignMove(BLPattern other) => blPatternAssignMove(this, other);
  BLResult assignDeep(BLPattern other) => blPatternAssignDeep(this, other);

  bool equals(BLPattern other) => blPatternEquals(this, other);

  @override
  bool operator ==(Object other) => other is BLPattern && equals(other);

  @override
  int get hashCode => d.infoBits;

  BLResult create(BLImage image,
          {BLRectI? area,
          int extendMode = BLExtendMode.kRepeat,
          BLMatrix2D? transform}) =>
      blPatternCreate(this, image, area, extendMode, transform);

  /// `get_image()` - a weak copy of the pattern's image.
  BLImage getImage() {
    final BLImage imageOut = BLImage();
    blPatternGetImage(this, imageOut);
    return imageOut;
  }

  BLRectI get area {
    final BLRectI areaOut = BLRectI();
    blPatternGetArea(this, areaOut);
    return areaOut;
  }

  BLResult setImage(BLImage image, [BLRectI? area]) =>
      blPatternSetImage(this, image, area);
  BLResult resetImage() => blPatternResetImage(this);

  BLResult setArea(BLRectI area) => blPatternSetArea(this, area);
  BLResult resetArea() => blPatternResetArea(this);

  int get extendMode => d.info.bField;

  BLResult setExtendMode(int extendMode) {
    if (extendMode < 0 || extendMode > BLExtendMode.kComplexMaxValue) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    PatternInternal.setExtendMode(this, extendMode);
    return BLResultCode.kSuccess;
  }

  BLResult resetExtendMode() {
    PatternInternal.setExtendMode(this, BLExtendMode.kRepeat);
    return BLResultCode.kSuccess;
  }

  BLMatrix2D get transform {
    final BLMatrix2D transformOut = BLMatrix2D();
    blPatternGetTransform(this, transformOut);
    return transformOut;
  }

  int get transformType => d.info.cField;
  bool get hasTransform => transformType != BLTransformType.kIdentity;

  BLResult applyTransformOp(int opType, Object? opData) =>
      blPatternApplyTransformOp(this, opType, opData);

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
