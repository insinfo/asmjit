// Port of blend2d/core/fontface.h, fontface_p.h and fontface.cpp
// (BLFontFace).
//
// Function table: `BLFontFacePrivateFuncs` holds Dart closures with the
// port's data conventions (see core/glyphrun.dart): glyph data is a
// `Uint32List` + start index + advance in elements, placement data an
// `Int32List` of `BLGlyphPlacement` records (4 ints per glyph: placement
// x/y, advance x/y) and glyph bounds a list of [BLBoxI].
//
// The default (null) face impl is an `OTFaceImpl` with null functions so
// that code reading OpenType data of a default face (upstream reads the
// zeroed eternal impl) sees empty data.

import 'dart:typed_data';
import 'api.dart';

import '../opentype/otcmap.dart' as otcmap;
import '../opentype/otface.dart';
import '../support/scopedbuffer.dart';
import 'array.dart';
import 'bitset.dart';
import 'fontdata.dart';
import 'fontdefs.dart';
import 'fonttagset.dart';
import 'geometry.dart';
import 'glyphbuffer.dart';
import 'matrix.dart';
import 'object.dart';
import 'path.dart';
import 'result.dart';
import 'string.dart';
import '../threading/uniqueidgenerator.dart';

/// `BLFontFaceFlags`.
abstract final class BLFontFaceFlags {
  static const int kNoFlags = 0;
  static const int kTypographicNames = 0x00000001;
  static const int kTypographicMetrics = 0x00000002;
  static const int kCharToGlyphMapping = 0x00000004;
  static const int kHorizontalMetrics = 0x00000010;
  static const int kVerticalMetrics = 0x00000020;
  static const int kHorizontalKerning = 0x00000040;
  static const int kVerticalKerning = 0x00000080;
  static const int kOpenTypeFeatures = 0x00000100;
  static const int kPanoseInfo = 0x00000200;
  static const int kCoverageInfo = 0x00000400;
  static const int kBaselineYEquals0 = 0x00001000;
  static const int kLsbPointXEquals0 = 0x00002000;
  static const int kVariationSequences = 0x10000000;
  static const int kOpenTypeVariations = 0x20000000;
  static const int kSymbolFont = 0x40000000;
  static const int kLastResortFont = 0x80000000;
}

/// `BLFontFaceDiagFlags`.
abstract final class BLFontFaceDiagFlags {
  static const int kNoFlags = 0;
  static const int kWrongNameData = 0x00000001;
  static const int kFixedNameData = 0x00000002;
  static const int kWrongKernData = 0x00000004;
  static const int kFixedKernData = 0x00000008;
  static const int kWrongCMapData = 0x00000010;
  static const int kWrongCMapFormat = 0x00000020;
}

/// `BLFontOutlineType`.
abstract final class BLFontOutlineType {
  static const int kNone = 0;
  static const int kTrueType = 1;
  static const int kCff = 2;
  static const int kCff2 = 3;
  static const int kMaxValue = 3;
}

/// `BLFontFaceInfo`.
final class BLFontFaceInfo {
  int faceType = 0;
  int outlineType = 0;
  int glyphCount = 0;
  int revision = 0;
  int faceIndex = 0;
  int faceFlags = 0;
  int diagFlags = 0;

  void reset() {
    faceType = 0;
    outlineType = 0;
    glyphCount = 0;
    revision = 0;
    faceIndex = 0;
    faceFlags = 0;
    diagFlags = 0;
  }

  void assign(BLFontFaceInfo o) {
    faceType = o.faceType;
    outlineType = o.outlineType;
    glyphCount = o.glyphCount;
    revision = o.revision;
    faceIndex = o.faceIndex;
    faceFlags = o.faceFlags;
    diagFlags = o.diagFlags;
  }
}

/// `map_text_to_glyphs`.
typedef BLMapTextToGlyphsFunc = BLResult Function(BLFontFacePrivateImpl impl,
    Uint32List content, int count, BLGlyphMappingState state);

/// `get_glyph_bounds`.
typedef BLGetGlyphBoundsFunc = BLResult Function(
    BLFontFacePrivateImpl impl,
    Uint32List glyphData,
    int glyphIndex,
    int glyphAdvance,
    List<BLBoxI> boxes,
    int count);

/// `get_glyph_advances` - writes `BLGlyphPlacement` records (4 ints each)
/// to [placementData].
typedef BLGetGlyphAdvancesFunc = BLResult Function(
    BLFontFacePrivateImpl impl,
    Uint32List glyphData,
    int glyphIndex,
    int glyphAdvance,
    Int32List placementData,
    int count);

/// `get_glyph_outlines` - `contourCountOut[0]` receives the contour count.
typedef BLGetGlyphOutlinesFunc = BLResult Function(
    BLFontFacePrivateImpl impl,
    int glyphId,
    BLMatrix2D userTransform,
    BLPath out,
    List<int> contourCountOut,
    ScopedBuffer tmpBuffer);

/// `apply_kern`.
typedef BLApplyKernFunc = BLResult Function(BLFontFacePrivateImpl impl,
    Uint32List glyphData, Int32List placementData, int count);

/// `apply_gsub` / `apply_gpos`.
typedef BLApplyLookupsFunc = BLResult Function(BLFontFacePrivateImpl impl,
    BLGlyphBuffer gb, Uint32List bitWords, int bitWordCount);

/// `position_glyphs`.
typedef BLPositionGlyphsFunc = BLResult Function(BLFontFacePrivateImpl impl,
    Uint32List glyphData, Int32List placementData, int count);

/// `BLFontFacePrivateFuncs`.
final class BLFontFacePrivateFuncs {
  BLMapTextToGlyphsFunc mapTextToGlyphs;
  BLGetGlyphBoundsFunc getGlyphBounds;
  BLGetGlyphAdvancesFunc getGlyphAdvances;
  BLGetGlyphOutlinesFunc getGlyphOutlines;
  BLApplyKernFunc applyKern;
  BLApplyLookupsFunc applyGSub;
  BLApplyLookupsFunc applyGPos;
  BLPositionGlyphsFunc positionGlyphs;

  BLFontFacePrivateFuncs({
    required this.mapTextToGlyphs,
    required this.getGlyphBounds,
    required this.getGlyphAdvances,
    required this.getGlyphOutlines,
    required this.applyKern,
    required this.applyGSub,
    required this.applyGPos,
    required this.positionGlyphs,
  });

  BLFontFacePrivateFuncs copy() => BLFontFacePrivateFuncs(
        mapTextToGlyphs: mapTextToGlyphs,
        getGlyphBounds: getGlyphBounds,
        getGlyphAdvances: getGlyphAdvances,
        getGlyphOutlines: getGlyphOutlines,
        applyKern: applyKern,
        applyGSub: applyGSub,
        applyGPos: applyGPos,
        positionGlyphs: positionGlyphs,
      );
}

// bl::FontFace - Default Impl
// ===========================

BLResult _nullImplDestroy(BLObjectImpl impl) => BLResultCode.kSuccess;

BLResult _nullMapTextToGlyphs(BLFontFacePrivateImpl impl, Uint32List content,
    int count, BLGlyphMappingState state) {
  state.reset();
  return blMakeError(BLResultCode.kErrorFontNotInitialized);
}

BLResult _nullGetGlyphBounds(BLFontFacePrivateImpl impl, Uint32List glyphData,
        int glyphIndex, int glyphAdvance, List<BLBoxI> boxes, int count) =>
    blMakeError(BLResultCode.kErrorFontNotInitialized);

BLResult _nullGetGlyphAdvances(BLFontFacePrivateImpl impl, Uint32List glyphData,
        int glyphIndex, int glyphAdvance, Int32List placementData, int count) =>
    blMakeError(BLResultCode.kErrorFontNotInitialized);

BLResult _nullGetGlyphOutlines(
    BLFontFacePrivateImpl impl,
    int glyphId,
    BLMatrix2D userTransform,
    BLPath out,
    List<int> contourCountOut,
    ScopedBuffer tmpBuffer) {
  contourCountOut[0] = 0;
  return blMakeError(BLResultCode.kErrorFontNotInitialized);
}

BLResult _nullApplyKern(BLFontFacePrivateImpl impl, Uint32List glyphData,
        Int32List placementData, int count) =>
    blMakeError(BLResultCode.kErrorFontNotInitialized);

BLResult _nullApplyLookups(BLFontFacePrivateImpl impl, BLGlyphBuffer gb,
        Uint32List bitWords, int bitWordCount) =>
    blMakeError(BLResultCode.kErrorFontNotInitialized);

BLResult _nullPositionGlyphs(BLFontFacePrivateImpl impl, Uint32List glyphData,
        Int32List placementData, int count) =>
    blMakeError(BLResultCode.kErrorFontNotInitialized);

/// `bl_null_font_face_funcs`.
final BLFontFacePrivateFuncs blNullFontFaceFuncs = BLFontFacePrivateFuncs(
  mapTextToGlyphs: _nullMapTextToGlyphs,
  getGlyphBounds: _nullGetGlyphBounds,
  getGlyphAdvances: _nullGetGlyphAdvances,
  getGlyphOutlines: _nullGetGlyphOutlines,
  applyKern: _nullApplyKern,
  applyGSub: _nullApplyLookups,
  applyGPos: _nullApplyLookups,
  positionGlyphs: _nullPositionGlyphs,
);

/// `BLFontFaceVirt` of the default impl.
const BLObjectVirt _defaultVirt = BLObjectVirt(destroy: _nullImplDestroy);

/// `BLFontFacePrivateImpl` (`BLFontFaceImpl` + private data).
class BLFontFacePrivateImpl extends BLObjectVirtImpl {
  int weight = 0;
  int stretch = 0;
  int style = 0;
  final BLFontFaceInfo faceInfo = BLFontFaceInfo();
  int uniqueId = 0;
  final BLFontData data = BLFontData();
  final BLString fullName = BLString();
  final BLString familyName = BLString();
  final BLString subfamilyName = BLString();
  final BLString postScriptName = BLString();
  final BLFontDesignMetrics designMetrics = BLFontDesignMetrics();
  final BLFontCoverageInfo coverageInfo = BLFontCoverageInfo();
  final BLFontPanoseInfo panoseInfo = BLFontPanoseInfo();

  /// `funcs`.
  BLFontFacePrivateFuncs funcs;

  /// `character_coverage` (null until computed; upstream's atomic content).
  BLBitSet? characterCoverage;

  final ScriptTagSet scriptTagSet = ScriptTagSet();
  final FeatureTagSet featureTagSet = FeatureTagSet();
  final VariationTagSet variationTagSet = VariationTagSet();

  /// `bl_font_face_impl_ctor()`.
  BLFontFacePrivateImpl(super.virt, BLFontFacePrivateFuncs funcs)
      : funcs = funcs.copy();

  /// `bl_font_face_impl_dtor()`.
  void dtor() {
    characterCoverage?.reset();
    characterCoverage = null;
    variationTagSet.reset();
    featureTagSet.reset();
    scriptTagSet.reset();
    postScriptName.reset();
    subfamilyName.reset();
    familyName.reset();
    fullName.reset();
    data.reset();
  }
}

/// `bl_font_face_default_impl` (see the file comment).
final OTFaceImpl _defaultImpl = OTFaceImpl(_defaultVirt, blNullFontFaceFuncs);

/// `BLUniqueIdGenerator::generate_id(kAny)`.
int blGenerateUniqueId() =>
    BLUniqueIdGenerator.generateId(BLUniqueIdDomain.kAny);

/// `bl::FontFaceInternal::get_impl()`.
BLFontFacePrivateImpl blFontFaceGetImpl(BLObjectCore self) =>
    self.d.impl! as BLFontFacePrivateImpl;

/// `BLFontFaceCore` / `BLFontFace`.
final class BLFontFace extends BLObjectCore {
  /// `bl_font_face_init()`.
  BLFontFace() {
    blFontFaceInit(this);
  }

  /// A view of the given detail.
  BLFontFace.view(super.d) : super.view();

  /// `BLFontFace(const BLFontFace&)` - weak copy.
  BLFontFace.from(BLFontFace other) {
    blFontFaceInitWeak(this, other);
  }

  BLFontFacePrivateImpl get impl => blFontFaceGetImpl(this);

  BLResult reset() => blFontFaceReset(this);

  void swap(BLFontFace other) => d.swap(other.d);

  BLResult assignMove(BLFontFace other) => blFontFaceAssignMove(this, other);

  BLResult assign(BLFontFace other) => blFontFaceAssignWeak(this, other);

  bool get isValid => impl.faceInfo.faceType != BLFontFaceType.kNone;

  bool get isEmpty => !isValid;

  bool equals(BLFontFace other) => blFontFaceEquals(this, other);

  BLResult createFromFile(String fileName, [int readFlags = 0]) =>
      blFontFaceCreateFromFile(this, fileName, readFlags);

  BLResult createFromData(BLFontData fontData, int faceIndex) =>
      blFontFaceCreateFromData(this, fontData, faceIndex);

  int get weight => impl.weight;
  int get stretch => impl.stretch;
  int get style => impl.style;
  BLFontFaceInfo get faceInfo => impl.faceInfo;
  int get faceType => impl.faceInfo.faceType;
  int get outlineType => impl.faceInfo.outlineType;
  int get glyphCount => impl.faceInfo.glyphCount;
  int get faceIndex => impl.faceInfo.faceIndex;
  int get faceFlags => impl.faceInfo.faceFlags;

  bool hasFaceFlag(int flag) => (impl.faceInfo.faceFlags & flag) != 0;

  bool get hasTypographicNames =>
      hasFaceFlag(BLFontFaceFlags.kTypographicNames);
  bool get hasTypographicMetrics =>
      hasFaceFlag(BLFontFaceFlags.kTypographicMetrics);
  bool get hasCharToGlyphMapping =>
      hasFaceFlag(BLFontFaceFlags.kCharToGlyphMapping);
  bool get hasHorizontalMetrics =>
      hasFaceFlag(BLFontFaceFlags.kHorizontalMetrics);
  bool get hasVerticalMetrics => hasFaceFlag(BLFontFaceFlags.kVerticalMetrics);
  bool get hasHorizontalKerning =>
      hasFaceFlag(BLFontFaceFlags.kHorizontalKerning);
  bool get hasVerticalKerning => hasFaceFlag(BLFontFaceFlags.kVerticalKerning);
  bool get hasOpenTypeFeatures =>
      hasFaceFlag(BLFontFaceFlags.kOpenTypeFeatures);
  bool get hasPanoseInfo => hasFaceFlag(BLFontFaceFlags.kPanoseInfo);
  bool get hasCoverageInfo => hasFaceFlag(BLFontFaceFlags.kCoverageInfo);
  bool get hasBaselineYAt0 => hasFaceFlag(BLFontFaceFlags.kBaselineYEquals0);
  bool get hasLsbPointXAt0 => hasFaceFlag(BLFontFaceFlags.kLsbPointXEquals0);
  bool get hasVariationSequences =>
      hasFaceFlag(BLFontFaceFlags.kVariationSequences);
  bool get hasOpenTypeVariations =>
      hasFaceFlag(BLFontFaceFlags.kOpenTypeVariations);
  bool get isSymbolFont => hasFaceFlag(BLFontFaceFlags.kSymbolFont);
  bool get isLastResortFont => hasFaceFlag(BLFontFaceFlags.kLastResortFont);

  int get diagFlags => impl.faceInfo.diagFlags;
  int get uniqueId => impl.uniqueId;
  BLFontData get data => impl.data;
  BLString get fullName => impl.fullName;
  BLString get familyName => impl.familyName;
  BLString get subfamilyName => impl.subfamilyName;
  BLString get postScriptName => impl.postScriptName;
  BLFontDesignMetrics get designMetrics => impl.designMetrics;
  int get unitsPerEm => impl.designMetrics.unitsPerEm;
  BLFontPanoseInfo get panoseInfo => impl.panoseInfo;
  BLFontCoverageInfo get coverageInfo => impl.coverageInfo;

  BLResult getCharacterCoverage(BLBitSet out) =>
      blFontFaceGetCharacterCoverage(this, out);

  bool hasScriptTag(int scriptTag) => blFontFaceHasScriptTag(this, scriptTag);

  bool hasFeatureTag(int featureTag) =>
      blFontFaceHasFeatureTag(this, featureTag);

  bool hasVariationTag(int variationTag) =>
      blFontFaceHasVariationTag(this, variationTag);

  BLResult getScriptTags(BLArray<int> out) =>
      blFontFaceGetScriptTags(this, out);

  BLResult getFeatureTags(BLArray<int> out) =>
      blFontFaceGetFeatureTags(this, out);

  BLResult getVariationTags(BLArray<int> out) =>
      blFontFaceGetVariationTags(this, out);
}

// bl::FontFace - Init & Destroy
// =============================

BLResult blFontFaceInit(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kFontFace].d);
  return BLResultCode.kSuccess;
}

BLResult blFontFaceInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontFace);
  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFontFace].d);
  return BLResultCode.kSuccess;
}

BLResult blFontFaceInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontFace);
  return blObjectPrivateInitWeakTagged(self, other);
}

BLResult blFontFaceDestroy(BLObjectCore self) {
  assert(self.d.isFontFace);
  return ObjectInternal.releaseVirtualInstance(self);
}

// bl::FontFace - Reset & Assign
// =============================

BLResult blFontFaceReset(BLObjectCore self) {
  assert(self.d.isFontFace);
  return ObjectInternal.replaceVirtualInstance(
      self, blObjectDefaults[BLObjectType.kFontFace]);
}

BLResult blFontFaceAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontFace);
  assert(other.d.isFontFace);
  final BLObjectCore tmp = BLObjectCore()..d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFontFace].d);
  return ObjectInternal.replaceVirtualInstance(self, tmp);
}

BLResult blFontFaceAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontFace);
  assert(other.d.isFontFace);
  return ObjectInternal.assignVirtualInstance(self, other);
}

bool blFontFaceEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isFontFace);
  assert(b.d.isFontFace);
  return identical(a.d.impl, b.d.impl);
}

// bl::FontFace - Create
// =====================

BLResult blFontFaceCreateFromFile(
    BLObjectCore self, String fileName, int readFlags) {
  assert(self.d.isFontFace);

  final BLFontData fontData = BLFontData();
  BLResult r = fontData.createFromFile(fileName, readFlags);
  if (r == BLResultCode.kSuccess) {
    r = blFontFaceCreateFromData(self, fontData, 0);
  }
  fontData.reset();
  return r;
}

BLResult blFontFaceCreateFromData(
    BLObjectCore self, BLFontData fontData, int faceIndex) {
  assert(self.d.isFontFace);
  assert(fontData.d.isFontData);

  if (!fontData.isValid) return blMakeError(BLResultCode.kErrorNotInitialized);

  if (faceIndex >= fontData.faceCount) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = createOpenTypeFace(newO, fontData, faceIndex);
  if (r != BLResultCode.kSuccess) return r;

  (newO.d.impl! as OTFaceImpl).uniqueId = blGenerateUniqueId();
  return ObjectInternal.replaceVirtualInstance(self, newO);
}

// bl::FontFace - Accessors
// ========================

BLResult blFontFaceGetFullName(BLObjectCore self, BLString out) =>
    blStringAssignWeak(out, blFontFaceGetImpl(self).fullName);

BLResult blFontFaceGetFamilyName(BLObjectCore self, BLString out) =>
    blStringAssignWeak(out, blFontFaceGetImpl(self).familyName);

BLResult blFontFaceGetSubfamilyName(BLObjectCore self, BLString out) =>
    blStringAssignWeak(out, blFontFaceGetImpl(self).subfamilyName);

BLResult blFontFaceGetPostScriptName(BLObjectCore self, BLString out) =>
    blStringAssignWeak(out, blFontFaceGetImpl(self).postScriptName);

BLResult blFontFaceGetFaceInfo(BLObjectCore self, BLFontFaceInfo out) {
  out.assign(blFontFaceGetImpl(self).faceInfo);
  return BLResultCode.kSuccess;
}

BLResult blFontFaceGetDesignMetrics(
    BLObjectCore self, BLFontDesignMetrics out) {
  out.assign(blFontFaceGetImpl(self).designMetrics);
  return BLResultCode.kSuccess;
}

BLResult blFontFaceGetCoverageInfo(BLObjectCore self, BLFontCoverageInfo out) {
  out.assign(blFontFaceGetImpl(self).coverageInfo);
  return BLResultCode.kSuccess;
}

BLResult blFontFaceGetPanoseInfo(BLObjectCore self, BLFontPanoseInfo out) {
  out.assign(blFontFaceGetImpl(self).panoseInfo);
  return BLResultCode.kSuccess;
}

BLResult blFontFaceGetCharacterCoverage(BLObjectCore self, BLBitSet out) {
  assert(self.d.isFontFace);

  final BLFontFacePrivateImpl selfImpl = blFontFaceGetImpl(self);
  if (selfImpl.characterCoverage == null) {
    if (selfImpl.faceInfo.faceType != BLFontFaceType.kOpenType) {
      return blMakeError(BLResultCode.kErrorNotImplemented);
    }

    final BLBitSet tmpBitSet = BLBitSet();
    final BLResult r =
        otcmap.populateCharacterCoverage(selfImpl as OTFaceImpl, tmpBitSet);
    if (r != BLResultCode.kSuccess) return r;

    tmpBitSet.shrink();
    selfImpl.characterCoverage = tmpBitSet;
  }

  return out.assign(selfImpl.characterCoverage!);
}

bool blFontFaceHasScriptTag(BLObjectCore self, int scriptTag) =>
    blFontFaceGetImpl(self).scriptTagSet.hasTag(scriptTag);

bool blFontFaceHasFeatureTag(BLObjectCore self, int featureTag) =>
    blFontFaceGetImpl(self).featureTagSet.hasTag(featureTag);

bool blFontFaceHasVariationTag(BLObjectCore self, int variationTag) =>
    blFontFaceGetImpl(self).variationTagSet.hasTag(variationTag);

BLResult blFontFaceGetScriptTags(BLObjectCore self, BLArray<int> out) =>
    blFontFaceGetImpl(self).scriptTagSet.flattenTo(out);

BLResult blFontFaceGetFeatureTags(BLObjectCore self, BLArray<int> out) =>
    blFontFaceGetImpl(self).featureTagSet.flattenTo(out);

BLResult blFontFaceGetVariationTags(BLObjectCore self, BLArray<int> out) =>
    blFontFaceGetImpl(self).variationTagSet.flattenTo(out);

/// `bl_font_face_rt_init()`.
void blFontFaceRtInit(Object? rt) {
  blObjectDefaultsRaw[BLObjectType.kFontFace].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kFontFace), _defaultImpl);
}
