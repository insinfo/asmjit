// Port of blend2d/core/font.h, font_p.h and font.cpp (BLFont).
//
// Data conventions of the low-level API follow core/glyphrun.dart (glyph
// data as `Uint32List` + index + advance in elements, placements as
// `Int32List` records of 4 ints).

import 'dart:typed_data';
import 'api.dart';

import '../opentype/otface.dart';
import '../opentype/otlayout.dart' as otlayout;
import '../support/math.dart';
import '../support/scopedbuffer.dart';
import 'bitarray.dart';
import 'fontdefs.dart';
import 'fontface.dart';
import 'fontfeaturesettings.dart';
import 'fontvariationsettings.dart';
import 'geometry.dart';
import 'glyphbuffer.dart';
import 'glyphrun.dart';
import 'matrix.dart';
import 'object.dart';
import 'path.dart';
import 'result.dart';

/// `BL_FONT_GET_GLYPH_OUTLINE_BUFFER_SIZE`.
const int blFontGetGlyphOutlineBufferSize = 2048;

/// `BLPathSinkFunc` (the `info` argument is a [BLGlyphOutlineSinkInfo]).
typedef BLPathSinkFunc = BLResult Function(
    BLPath path, Object? info, Object? userData);

/// `BLFontPrivateImpl` (`BLFontImpl`).
final class BLFontPrivateImpl extends BLObjectImpl {
  final BLFontFace face = BLFontFace();
  int weight = 0;
  int stretch = 0;
  int style = 0;
  int reserved = 0;
  final BLFontMetrics metrics = BLFontMetrics();
  final BLFontMatrix matrix = BLFontMatrix();
  final BLFontFeatureSettings featureSettings = BLFontFeatureSettings();
  final BLFontVariationSettings variationSettings = BLFontVariationSettings();

  @override
  BLResult freeImpl() => _freeImpl(this);
}

/// `bl_font_matrix_multiply(dst, const BLFontMatrix* a, const BLMatrix2D* b)`.
void blFontMatrixMultiplyFM(BLMatrix2D dst, BLFontMatrix a, BLMatrix2D b) {
  dst.reset(
      a.m00 * b.m00 + a.m01 * b.m10,
      a.m00 * b.m01 + a.m01 * b.m11,
      a.m10 * b.m00 + a.m11 * b.m10,
      a.m10 * b.m01 + a.m11 * b.m11,
      b.m20,
      b.m21);
}

/// `bl_font_matrix_multiply(dst, const BLMatrix2D* a, const BLFontMatrix* b)`.
void blFontMatrixMultiplyMF(BLMatrix2D dst, BLMatrix2D a, BLFontMatrix b) {
  dst.reset(
      a.m00 * b.m00 + a.m01 * b.m10,
      a.m00 * b.m01 + a.m01 * b.m11,
      a.m10 * b.m00 + a.m11 * b.m10,
      a.m10 * b.m01 + a.m11 * b.m11,
      a.m20 * b.m00 + a.m21 * b.m10,
      a.m20 * b.m01 + a.m21 * b.m11);
}

// bl::Font - Globals
// ==================

final BLFontPrivateImpl _defaultFont = BLFontPrivateImpl();

// bl::Font - Internal Utilities
// =============================

BLFontPrivateImpl _getImpl(BLObjectCore self) =>
    self.d.impl! as BLFontPrivateImpl;

void _calcProperties(
    BLFontPrivateImpl fontImpl, BLFontFacePrivateImpl faceImpl, double size) {
  final BLFontDesignMetrics dm = faceImpl.designMetrics;

  final double yScale = dm.unitsPerEm != 0 ? size / dm.unitsPerEm : 0.0;
  final double xScale = yScale;

  final BLFontMetrics m = fontImpl.metrics;
  m.size = size;
  m.ascent = Math.f32(dm.ascent * yScale);
  m.descent = Math.f32(dm.descent * yScale);
  m.lineGap = Math.f32(dm.lineGap * yScale);
  m.xHeight = Math.f32(dm.xHeight * yScale);
  m.capHeight = Math.f32(dm.capHeight * yScale);
  m.vAscent = Math.f32(dm.vAscent * yScale);
  m.vDescent = Math.f32(dm.vDescent * yScale);
  m.xMin = Math.f32(dm.glyphBoundingBox.x0 * xScale);
  m.yMin = Math.f32(dm.glyphBoundingBox.y0 * yScale);
  m.xMax = Math.f32(dm.glyphBoundingBox.x1 * xScale);
  m.yMax = Math.f32(dm.glyphBoundingBox.y1 * yScale);
  m.underlinePosition = Math.f32(dm.underlinePosition * yScale);
  m.underlineThickness = Math.f32(dm.underlineThickness * yScale);
  m.strikethroughPosition = Math.f32(dm.strikethroughPosition * yScale);
  m.strikethroughThickness = Math.f32(dm.strikethroughThickness * yScale);
  fontImpl.matrix.reset(xScale, 0.0, 0.0, -yScale);
}

BLResult _allocImpl(BLObjectCore self, BLFontFace face, double size) {
  final int info = BLObjectInfo.packTypeWithMarker(BLObjectType.kFont);
  final BLFontPrivateImpl impl = BLFontPrivateImpl();
  final BLResult r = blObjectAllocImpl(self, info, impl);
  if (r != BLResultCode.kSuccess) return r;

  impl.face.assign(face);
  impl.weight = 0;
  impl.stretch = 0;
  impl.style = 0;
  _calcProperties(impl, blFontFaceGetImpl(face), size);
  return BLResultCode.kSuccess;
}

BLResult _freeImpl(BLFontPrivateImpl impl) {
  impl.variationSettings.reset();
  impl.featureSettings.reset();
  impl.face.reset();
  return ObjectInternal.freeImpl(impl);
}

bool _isInstanceMutable(BLObjectCore self) =>
    ObjectInternal.isImplMutable(self.d.impl!);

BLResult _releaseImplMaybe(BLFontPrivateImpl impl) =>
    ObjectInternal.derefImplAndTestMaybe(impl)
        ? _freeImpl(impl)
        : BLResultCode.kSuccess;

BLResult _releaseInstance(BLObjectCore self) =>
    _releaseImplMaybe(_getImpl(self));

BLResult _replaceInstance(BLObjectCore self, BLObjectCore other) {
  final BLFontPrivateImpl impl = _getImpl(self);
  self.d.copyFrom(other.d);
  return _releaseImplMaybe(impl);
}

BLResult _makeMutableInternal(BLObjectCore self) {
  final BLFontPrivateImpl selfImpl = _getImpl(self);

  final BLObjectCore newO = BLObjectCore();
  final int info = BLObjectInfo.packTypeWithMarker(BLObjectType.kFont);
  final BLFontPrivateImpl newImpl = BLFontPrivateImpl();
  final BLResult r = blObjectAllocImpl(newO, info, newImpl);
  if (r != BLResultCode.kSuccess) return r;

  newImpl.face.assign(selfImpl.face);
  newImpl.weight = selfImpl.weight;
  newImpl.stretch = selfImpl.stretch;
  newImpl.style = selfImpl.style;
  newImpl.reserved = 0;
  newImpl.metrics.assign(selfImpl.metrics);
  newImpl.matrix.assign(selfImpl.matrix);
  newImpl.featureSettings.assign(selfImpl.featureSettings);
  newImpl.variationSettings.assign(selfImpl.variationSettings);

  return _replaceInstance(self, newO);
}

BLResult _makeMutable(BLObjectCore self) {
  if (_isInstanceMutable(self)) return BLResultCode.kSuccess;
  return _makeMutableInternal(self);
}

/// `BLFontCore` / `BLFont`.
final class BLFont extends BLObjectCore {
  /// `kDefaultSignature`.
  static final int kDefaultSignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kFont) |
          BLObjectInfoBits.kDFlag;

  BLFont() {
    blFontInit(this);
  }

  BLFont.view(super.d) : super.view();

  /// `BLFont(const BLFont&)` - weak copy.
  BLFont.from(BLFont other) {
    blFontInitWeak(this, other);
  }

  BLFontPrivateImpl get impl => _getImpl(this);

  BLResult reset() => blFontReset(this);

  void swap(BLFont other) => d.swap(other.d);

  BLResult assignMove(BLFont other) => blFontAssignMove(this, other);

  BLResult assign(BLFont other) => blFontAssignWeak(this, other);

  bool get isValid => impl.face.isValid;

  bool get isEmpty => !isValid;

  bool equals(BLFont other) => blFontEquals(this, other);

  BLResult createFromFace(BLFontFace face, double size,
      [BLFontFeatureSettings? featureSettings,
      BLFontVariationSettings? variationSettings]) {
    if (featureSettings == null && variationSettings == null) {
      return blFontCreateFromFace(this, face, size);
    }
    return blFontCreateFromFaceWithSettings(
        this, face, size, featureSettings, variationSettings);
  }

  BLFontFace get face => impl.face;
  int get weight => impl.weight;
  int get stretch => impl.stretch;
  int get style => impl.style;
  double get size => impl.metrics.size;
  BLResult setSize(double size) => blFontSetSize(this, size);
  BLFontMetrics get metrics => impl.metrics;
  BLFontMatrix get matrix => impl.matrix;
  BLFontDesignMetrics get designMetrics =>
      blFontFaceGetImpl(impl.face).designMetrics;
  int get unitsPerEm => designMetrics.unitsPerEm;
  BLFontFeatureSettings get featureSettings => impl.featureSettings;
  BLFontVariationSettings get variationSettings => impl.variationSettings;

  BLResult setFeatureSettings(BLFontFeatureSettings s) =>
      blFontSetFeatureSettings(this, s);
  BLResult resetFeatureSettings() => blFontResetFeatureSettings(this);
  BLResult setVariationSettings(BLFontVariationSettings s) =>
      blFontSetVariationSettings(this, s);
  BLResult resetVariationSettings() => blFontResetVariationSettings(this);

  BLResult shape(BLGlyphBuffer gb) => blFontShape(this, gb);

  BLResult mapTextToGlyphs(BLGlyphBuffer gb, [BLGlyphMappingState? stateOut]) =>
      blFontMapTextToGlyphs(this, gb, stateOut);

  BLResult positionGlyphs(BLGlyphBuffer gb) => blFontPositionGlyphs(this, gb);

  BLResult applyKerning(BLGlyphBuffer gb) => blFontApplyKerning(this, gb);

  BLResult applyGSub(BLGlyphBuffer gb, BLBitArray lookups) =>
      blFontApplyGSub(this, gb, lookups);

  BLResult applyGPos(BLGlyphBuffer gb, BLBitArray lookups) =>
      blFontApplyGPos(this, gb, lookups);

  BLResult getTextMetrics(BLGlyphBuffer gb, BLTextMetrics out) =>
      blFontGetTextMetrics(this, gb, out);

  BLResult getGlyphBounds(Uint32List glyphData, int glyphIndex,
          int glyphAdvance, List<BLBoxI> out, int count) =>
      blFontGetGlyphBounds(
          this, glyphData, glyphIndex, glyphAdvance, out, count);

  BLResult getGlyphAdvances(Uint32List glyphData, int glyphIndex,
          int glyphAdvance, Int32List out, int count) =>
      blFontGetGlyphAdvances(
          this, glyphData, glyphIndex, glyphAdvance, out, count);

  BLResult getGlyphOutlines(int glyphId, BLPath out,
          {BLMatrix2D? userTransform,
          BLPathSinkFunc? sink,
          Object? userData}) =>
      blFontGetGlyphOutlines(this, glyphId, userTransform, out, sink, userData);

  BLResult getGlyphRunOutlines(BLGlyphRun glyphRun, BLPath out,
          {BLMatrix2D? userTransform,
          BLPathSinkFunc? sink,
          Object? userData}) =>
      blFontGetGlyphRunOutlines(
          this, glyphRun, userTransform, out, sink, userData);
}

// bl::Font - Init & Destroy
// =========================

BLResult blFontInit(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kFont].d);
  return BLResultCode.kSuccess;
}

BLResult blFontInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFont);
  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFont].d);
  return BLResultCode.kSuccess;
}

BLResult blFontInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFont);
  self.d.copyFrom(other.d);
  return ObjectInternal.retainInstance(self);
}

BLResult blFontDestroy(BLObjectCore self) {
  assert(self.d.isFont);
  return _releaseInstance(self);
}

// bl::Font - Reset & Assign
// =========================

BLResult blFontReset(BLObjectCore self) {
  assert(self.d.isFont);
  return _replaceInstance(self, blObjectDefaults[BLObjectType.kFont]);
}

BLResult blFontAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFont);
  assert(other.d.isFont);
  final BLObjectCore tmp = BLObjectCore()..d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFont].d);
  return _replaceInstance(self, tmp);
}

BLResult blFontAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFont);
  assert(other.d.isFont);
  ObjectInternal.retainInstance(other);
  return _replaceInstance(self, other);
}

bool blFontEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isFont);
  assert(b.d.isFont);
  return identical(a.d.impl, b.d.impl);
}

// bl::Font - Create
// =================

BLResult blFontCreateFromFace(BLObjectCore self, BLFontFace face, double size) {
  assert(self.d.isFont);
  assert(face.d.isFontFace);

  size = Math.f32(size);

  if (!face.isValid) return blMakeError(BLResultCode.kErrorFontNotInitialized);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  if (ObjectInternal.isImplMutable(selfImpl)) {
    final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(face);

    selfImpl.featureSettings.clear();
    selfImpl.variationSettings.clear();
    selfImpl.weight = 0;
    selfImpl.stretch = 0;
    selfImpl.style = 0;
    _calcProperties(selfImpl, faceImpl, size);

    return ObjectInternal.assignVirtualInstance(selfImpl.face, face);
  } else {
    final BLObjectCore newO = BLObjectCore();
    final BLResult r = _allocImpl(newO, face, size);
    if (r != BLResultCode.kSuccess) return r;
    return _replaceInstance(self, newO);
  }
}

BLResult blFontCreateFromFaceWithSettings(
    BLObjectCore self,
    BLFontFace face,
    double size,
    BLFontFeatureSettings? featureSettings,
    BLFontVariationSettings? variationSettings) {
  assert(self.d.isFont);
  assert(face.d.isFontFace);

  size = Math.f32(size);

  featureSettings ??= BLFontFeatureSettings.view(
      blObjectDefaults[BLObjectType.kFontFeatureSettings].d);
  variationSettings ??= BLFontVariationSettings.view(
      blObjectDefaults[BLObjectType.kFontVariationSettings].d);

  if (!face.isValid) return blMakeError(BLResultCode.kErrorFontNotInitialized);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  if (ObjectInternal.isImplMutable(selfImpl)) {
    final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(face);

    selfImpl.featureSettings.assign(featureSettings);
    selfImpl.variationSettings.assign(variationSettings);
    selfImpl.weight = 0;
    selfImpl.stretch = 0;
    selfImpl.style = 0;
    _calcProperties(selfImpl, faceImpl, size);

    return ObjectInternal.assignVirtualInstance(selfImpl.face, face);
  } else {
    final BLObjectCore newO = BLObjectCore();
    final BLResult r = _allocImpl(newO, face, size);
    if (r != BLResultCode.kSuccess) return r;

    final BLFontPrivateImpl newImpl = _getImpl(newO);
    newImpl.featureSettings.assign(featureSettings);
    newImpl.variationSettings.assign(variationSettings);
    return _replaceInstance(self, newO);
  }
}

// bl::Font - Accessors
// ====================

BLResult blFontGetFace(BLObjectCore self, BLFontFace out) =>
    blFontFaceAssignWeak(out, _getImpl(self).face);

double blFontGetSize(BLObjectCore self) => _getImpl(self).metrics.size;

BLResult blFontSetSize(BLObjectCore self, double size) {
  assert(self.d.isFont);

  if (_getImpl(self).face.isEmpty) {
    return blMakeError(BLResultCode.kErrorFontNotInitialized);
  }

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  _calcProperties(selfImpl, blFontFaceGetImpl(selfImpl.face), Math.f32(size));
  return BLResultCode.kSuccess;
}

BLResult blFontGetMetrics(BLObjectCore self, BLFontMetrics out) {
  out.assign(_getImpl(self).metrics);
  return BLResultCode.kSuccess;
}

BLResult blFontGetMatrix(BLObjectCore self, BLFontMatrix out) {
  out.assign(_getImpl(self).matrix);
  return BLResultCode.kSuccess;
}

BLResult blFontGetDesignMetrics(BLObjectCore self, BLFontDesignMetrics out) {
  out.assign(blFontFaceGetImpl(_getImpl(self).face).designMetrics);
  return BLResultCode.kSuccess;
}

BLResult blFontGetFeatureSettings(
        BLObjectCore self, BLFontFeatureSettings out) =>
    blFontFeatureSettingsAssignWeak(out, _getImpl(self).featureSettings);

BLResult blFontSetFeatureSettings(
    BLObjectCore self, BLFontFeatureSettings featureSettings) {
  assert(self.d.isFont);
  assert(featureSettings.d.isFontFeatureSettings);

  if (_getImpl(self).face.isEmpty) {
    return blMakeError(BLResultCode.kErrorFontNotInitialized);
  }

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;

  return blFontFeatureSettingsAssignWeak(
      _getImpl(self).featureSettings, featureSettings);
}

BLResult blFontResetFeatureSettings(BLObjectCore self) {
  assert(self.d.isFont);

  // Don't make the font mutable if there are no feature settings set.
  if (_getImpl(self).featureSettings.isEmpty) return BLResultCode.kSuccess;

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;

  return blFontFeatureSettingsReset(_getImpl(self).featureSettings);
}

BLResult blFontGetVariationSettings(
        BLObjectCore self, BLFontVariationSettings out) =>
    blFontVariationSettingsAssignWeak(out, _getImpl(self).variationSettings);

BLResult blFontSetVariationSettings(
    BLObjectCore self, BLFontVariationSettings variationSettings) {
  assert(self.d.isFont);
  assert(variationSettings.d.isFontVariationSettings);

  if (_getImpl(self).face.isEmpty) {
    return blMakeError(BLResultCode.kErrorFontNotInitialized);
  }

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;

  return blFontVariationSettingsAssignWeak(
      _getImpl(self).variationSettings, variationSettings);
}

BLResult blFontResetVariationSettings(BLObjectCore self) {
  assert(self.d.isFont);

  // Don't make the font mutable if there are no variation settings set.
  if (_getImpl(self).variationSettings.isEmpty) return BLResultCode.kSuccess;

  final BLResult r = _makeMutable(self);
  if (r != BLResultCode.kSuccess) return r;

  return blFontVariationSettingsReset(_getImpl(self).variationSettings);
}

// bl::Font - Shaping
// ==================

BLResult blFontShape(BLObjectCore self, BLGlyphBuffer gb) {
  assert(self.d.isFont);

  BLResult r = blFontMapTextToGlyphs(self, gb, null);
  if (r != BLResultCode.kSuccess) return r;

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  final OTFaceImpl otFaceImpl = blFontFaceGetImpl(selfImpl.face) as OTFaceImpl;
  if (otFaceImpl.layout.gsub.lookupCount != 0) {
    final BLBitArray plan = BLBitArray();
    r = otlayout.calculateGSubPlan(otFaceImpl, selfImpl.featureSettings, plan);
    if (r != BLResultCode.kSuccess) return r;
    r = blFontApplyGSub(self, gb, plan);
    if (r != BLResultCode.kSuccess) return r;
  }

  return blFontPositionGlyphs(self, gb);
}

BLResult blFontMapTextToGlyphs(
    BLObjectCore self, BLGlyphBuffer gb, BLGlyphMappingState? stateOut) {
  assert(self.d.isFont);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(selfImpl.face);
  final BLGlyphBufferPrivateImpl gbImpl = blGlyphBufferGetImpl(gb);

  if (gbImpl.size == 0) return BLResultCode.kSuccess;

  if ((gbImpl.flags & BLGlyphRunFlags.kUcs4Content) == 0) {
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  stateOut ??= BLGlyphMappingState();

  final BLResult r = faceImpl.funcs
      .mapTextToGlyphs(faceImpl, gbImpl.content, gbImpl.size, stateOut);
  if (r != BLResultCode.kSuccess) return r;

  gbImpl.flags = gbImpl.flags & ~BLGlyphRunFlags.kUcs4Content;
  if (stateOut.undefinedCount > 0) {
    gbImpl.flags |= BLGlyphRunFlags.kUndefinedGlyphs;
  }

  return BLResultCode.kSuccess;
}

BLResult blFontPositionGlyphs(BLObjectCore self, BLGlyphBuffer gb) {
  assert(self.d.isFont);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(selfImpl.face);
  final BLGlyphBufferPrivateImpl gbImpl = blGlyphBufferGetImpl(gb);

  if (gbImpl.size == 0) return BLResultCode.kSuccess;

  if ((gbImpl.flags & BLGlyphRunFlags.kUcs4Content) != 0) {
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  if ((gbImpl.flags & BLGlyphBufferFlags.kGlyphAdvances) == 0) {
    final BLResult r = gbImpl.ensurePlacement();
    if (r != BLResultCode.kSuccess) return r;

    faceImpl.funcs.getGlyphAdvances(
        faceImpl, gbImpl.content, 0, 1, gbImpl.placementData!, gbImpl.size);
    gbImpl.glyphRun.placementType = BLGlyphPlacementType.kAdvanceOffset;
    gbImpl.flags |= BLGlyphBufferFlags.kGlyphAdvances;
  }

  final OTFaceImpl otFaceI = faceImpl as OTFaceImpl;
  if ((otFaceI.otFlags & OTFaceFlags.kGPosLookupList) != 0) {
    final BLBitArray plan = BLBitArray();
    BLResult r =
        otlayout.calculateGPosPlan(otFaceI, selfImpl.featureSettings, plan);
    if (r != BLResultCode.kSuccess) return r;
    r = blFontApplyGPos(self, gb, plan);
    if (r != BLResultCode.kSuccess) return r;
  }

  const int kKernFlags =
      OTFaceFlags.kGPosKernAvailable | OTFaceFlags.kLegacyKernAvailable;
  if ((otFaceI.otFlags & kKernFlags) == OTFaceFlags.kLegacyKernAvailable) {
    if (selfImpl.featureSettings.getValue(0x6B65726E /* 'kern' */) != 0) {
      final BLResult r = faceImpl.funcs.applyKern(
          faceImpl, gbImpl.content, gbImpl.placementData!, gbImpl.size);
      if (r != BLResultCode.kSuccess) return r;
    }
  }

  return BLResultCode.kSuccess;
}

BLResult blFontApplyKerning(BLObjectCore self, BLGlyphBuffer gb) {
  assert(self.d.isFont);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(selfImpl.face);
  final BLGlyphBufferPrivateImpl gbImpl = blGlyphBufferGetImpl(gb);

  if (gbImpl.size == 0) return BLResultCode.kSuccess;

  if (gbImpl.placementData == null) {
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  return faceImpl.funcs
      .applyKern(faceImpl, gbImpl.content, gbImpl.placementData!, gbImpl.size);
}

BLResult blFontApplyGSub(
    BLObjectCore self, BLGlyphBuffer gb, BLBitArray lookups) {
  assert(self.d.isFont);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(selfImpl.face);
  return faceImpl.funcs
      .applyGSub(faceImpl, gb, lookups.data, lookups.wordCount);
}

BLResult blFontApplyGPos(
    BLObjectCore self, BLGlyphBuffer gb, BLBitArray lookups) {
  assert(self.d.isFont);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(selfImpl.face);
  final BLGlyphBufferPrivateImpl gbImpl = blGlyphBufferGetImpl(gb);

  if (gbImpl.size == 0) return BLResultCode.kSuccess;

  if (gbImpl.placementData == null) {
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  return faceImpl.funcs
      .applyGPos(faceImpl, gb, lookups.data, lookups.wordCount);
}

BLResult blFontGetTextMetrics(
    BLObjectCore self, BLGlyphBuffer gb, BLTextMetrics out) {
  assert(self.d.isFont);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  BLGlyphBufferPrivateImpl gbImpl = blGlyphBufferGetImpl(gb);

  out.reset();

  if ((gbImpl.flags & BLGlyphBufferFlags.kGlyphAdvances) == 0) {
    final BLResult r = blFontShape(self, gb);
    if (r != BLResultCode.kSuccess) return r;
    gbImpl = blGlyphBufferGetImpl(gb);
  }

  final int size = gbImpl.size;
  if (size == 0) return BLResultCode.kSuccess;

  double advX = 0.0;
  double advY = 0.0;
  final Uint32List glyphData = gbImpl.content;
  final Int32List placementData = gbImpl.placementData!;

  for (int i = 0; i < size; i++) {
    advX += placementData[i * 4 + 2];
    advY += placementData[i * 4 + 3];
  }

  final List<BLBoxI> glyphBounds = <BLBoxI>[BLBoxI(), BLBoxI()];
  final Uint32List borderGlyphs =
      Uint32List.fromList(<int>[glyphData[0], glyphData[size - 1]]);
  final BLResult r =
      blFontGetGlyphBounds(self, borderGlyphs, 0, 1, glyphBounds, 2);
  if (r != BLResultCode.kSuccess) return r;

  out.advance.reset(advX, advY);

  final double lsb = glyphBounds[0].x0.toDouble();
  final double rsb =
      (placementData[(size - 1) * 4 + 2] - glyphBounds[1].x1).toDouble();

  out.leadingBearing.reset(lsb, 0);
  out.trailingBearing.reset(rsb, 0);
  out.boundingBox.reset(glyphBounds[0].x0.toDouble(), 0.0, advX - rsb, 0.0);

  final BLFontMatrix m = selfImpl.matrix;
  final double sx = m.m00;
  final double sy = m.m11;

  out.advance.reset(out.advance.x * sx, out.advance.y * sy);
  out.leadingBearing
      .reset(out.leadingBearing.x * sx, out.leadingBearing.y * sy);
  out.trailingBearing
      .reset(out.trailingBearing.x * sx, out.trailingBearing.y * sy);
  out.boundingBox.reset(out.boundingBox.x0 * sx, out.boundingBox.y0 * sy,
      out.boundingBox.x1 * sx, out.boundingBox.y1 * sy);

  return BLResultCode.kSuccess;
}

// bl::Font - Low-Level API
// ========================

BLResult blFontGetGlyphBounds(BLObjectCore self, Uint32List glyphData,
    int glyphIndex, int glyphAdvance, List<BLBoxI> out, int count) {
  assert(self.d.isFont);

  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(_getImpl(self).face);
  return faceImpl.funcs.getGlyphBounds(
      faceImpl, glyphData, glyphIndex, glyphAdvance, out, count);
}

BLResult blFontGetGlyphAdvances(BLObjectCore self, Uint32List glyphData,
    int glyphIndex, int glyphAdvance, Int32List out, int count) {
  assert(self.d.isFont);

  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(_getImpl(self).face);
  return faceImpl.funcs.getGlyphAdvances(
      faceImpl, glyphData, glyphIndex, glyphAdvance, out, count);
}

// bl::Font - Glyph Outlines
// =========================

BLResult _dummyPathSink(BLPath path, Object? info, Object? userData) =>
    BLResultCode.kSuccess;

BLResult blFontGetGlyphOutlines(
    BLObjectCore self,
    int glyphId,
    BLMatrix2D? userTransform,
    BLPath out,
    BLPathSinkFunc? sink,
    Object? userData) {
  assert(self.d.isFont);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(selfImpl.face);

  final BLMatrix2D finalTransform = BLMatrix2D(1, 0, 0, 1, 0, 0);
  final BLFontMatrix fMat = selfImpl.matrix;

  if (userTransform != null) {
    blFontMatrixMultiplyFM(finalTransform, fMat, userTransform);
  } else {
    finalTransform.reset(fMat.m00, fMat.m01, fMat.m10, fMat.m11, 0.0, 0.0);
  }

  final ScopedBufferTmp tmpBuffer =
      ScopedBufferTmp(blFontGetGlyphOutlineBufferSize);
  final BLGlyphOutlineSinkInfo sinkInfo = BLGlyphOutlineSinkInfo();
  final List<int> contourCount = <int>[0];

  final BLResult r = faceImpl.funcs.getGlyphOutlines(
      faceImpl, glyphId, finalTransform, out, contourCount, tmpBuffer);
  if (r != BLResultCode.kSuccess) return r;
  sinkInfo.contourCount = contourCount[0];

  if (sink == null) return BLResultCode.kSuccess;

  sinkInfo.glyphIndex = 0;
  return sink(out, sinkInfo, userData);
}

BLResult blFontGetGlyphRunOutlines(
    BLObjectCore self,
    BLGlyphRun glyphRun,
    BLMatrix2D? userTransform,
    BLPath out,
    BLPathSinkFunc? sink,
    Object? userData) {
  assert(self.d.isFont);

  final BLFontPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(selfImpl.face);

  if (glyphRun.size == 0) return BLResultCode.kSuccess;

  final BLMatrix2D finalTransform = BLMatrix2D(1, 0, 0, 1, 0, 0);
  final BLFontMatrix fMat = selfImpl.matrix;

  if (userTransform != null) {
    blFontMatrixMultiplyFM(finalTransform, fMat, userTransform);
  } else {
    userTransform = identityTransform;
    finalTransform.reset(fMat.m00, fMat.m01, fMat.m10, fMat.m11, 0.0, 0.0);
  }

  sink ??= _dummyPathSink;

  final ScopedBufferTmp tmpBuffer =
      ScopedBufferTmp(blFontGetGlyphOutlineBufferSize);
  final BLGlyphOutlineSinkInfo sinkInfo = BLGlyphOutlineSinkInfo();
  final List<int> contourCount = <int>[0];

  final int placementType = glyphRun.placementType;
  final BLGlyphRunIterator it = BLGlyphRunIterator(glyphRun);
  final BLGetGlyphOutlinesFunc getGlyphOutlinesFunc =
      faceImpl.funcs.getGlyphOutlines;

  if (it.hasPlacement && placementType != BLGlyphPlacementType.kNone) {
    final BLMatrix2D offsetTransform =
        BLMatrix2D(1.0, 0.0, 0.0, 1.0, finalTransform.m20, finalTransform.m21);

    switch (placementType) {
      case BLGlyphPlacementType.kAdvanceOffset:
      case BLGlyphPlacementType.kDesignUnits:
        offsetTransform.m00 = finalTransform.m00;
        offsetTransform.m01 = finalTransform.m01;
        offsetTransform.m10 = finalTransform.m10;
        offsetTransform.m11 = finalTransform.m11;
        break;

      case BLGlyphPlacementType.kUserUnits:
        offsetTransform.m00 = userTransform.m00;
        offsetTransform.m01 = userTransform.m01;
        offsetTransform.m10 = userTransform.m10;
        offsetTransform.m11 = userTransform.m11;
        break;
    }

    if (placementType == BLGlyphPlacementType.kAdvanceOffset) {
      double ox = finalTransform.m20;
      double oy = finalTransform.m21;
      double px;
      double py;

      final Int32List pd = it.placementData! as Int32List;
      while (!it.atEnd) {
        final int pos = it.placementPos;
        px = pd[pos + 0].toDouble();
        py = pd[pos + 1].toDouble();
        finalTransform.m20 =
            px * offsetTransform.m00 + py * offsetTransform.m10 + ox;
        finalTransform.m21 =
            px * offsetTransform.m01 + py * offsetTransform.m11 + oy;

        sinkInfo.glyphIndex = it.index;
        BLResult r = getGlyphOutlinesFunc(
            faceImpl, it.glyphId, finalTransform, out, contourCount, tmpBuffer);
        if (r != BLResultCode.kSuccess) return r;
        sinkInfo.contourCount = contourCount[0];
        r = sink(out, sinkInfo, userData);
        if (r != BLResultCode.kSuccess) return r;
        it.advance();

        px = pd[pos + 2].toDouble();
        py = pd[pos + 3].toDouble();
        ox += px * offsetTransform.m00 + py * offsetTransform.m10;
        oy += px * offsetTransform.m01 + py * offsetTransform.m11;
      }
    } else {
      final Float64List pd = it.placementData! as Float64List;
      while (!it.atEnd) {
        final double plx = pd[it.placementPos];
        final double ply = pd[it.placementPos + 1];
        finalTransform.m20 = plx * offsetTransform.m00 +
            ply * offsetTransform.m10 +
            offsetTransform.m20;
        finalTransform.m21 = plx * offsetTransform.m01 +
            ply * offsetTransform.m11 +
            offsetTransform.m21;

        sinkInfo.glyphIndex = it.index;
        BLResult r = getGlyphOutlinesFunc(
            faceImpl, it.glyphId, finalTransform, out, contourCount, tmpBuffer);
        if (r != BLResultCode.kSuccess) return r;
        sinkInfo.contourCount = contourCount[0];
        r = sink(out, sinkInfo, userData);
        if (r != BLResultCode.kSuccess) return r;
        it.advance();
      }
    }
  } else {
    while (!it.atEnd) {
      sinkInfo.glyphIndex = it.index;
      BLResult r = getGlyphOutlinesFunc(
          faceImpl, it.glyphId, finalTransform, out, contourCount, tmpBuffer);
      if (r != BLResultCode.kSuccess) return r;
      sinkInfo.contourCount = contourCount[0];
      r = sink(out, sinkInfo, userData);
      if (r != BLResultCode.kSuccess) return r;
      it.advance();
    }
  }

  return BLResultCode.kSuccess;
}

/// `bl_font_rt_init()`.
void blFontRtInit(Object? rt) {
  blObjectDefaultsRaw[BLObjectType.kFont].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kFont), _defaultFont);
}
