// Port of blend2d/raster/renderjob_p.h (`RenderJob`, `RenderJob_BaseOp`,
// `RenderJob_GeometryOp`) and of the shared states of
// blend2d/raster/statedata_p.h (`SharedFillState`,
// `SharedBaseStrokeState`, `SharedExtendedStrokeState`) in native memory
// ([RenderJobLayout], [SharedStateLayout]).
//
// Deviations (doc/design_multithread.md, "Jobs nos isolates"):
//
//   - A path job holds a copy of the path in the batch arena (size and
//     addresses of the commands and vertices) instead of a weak reference to
//     the `BLPathImpl`: Dart objects can't be shared with other isolates.
//     Upstream retains the path until the job is done, so both see the same
//     data.
//   - Text jobs (`RenderJob_TextOp`) are not created: the user thread builds
//     the edges of text when the command is recorded (like small paths), as
//     fonts are Dart objects. The result is the same, only the thread that
//     builds the edges differs.
//   - The stroke options of shared stroke states don't copy the dash array
//     (the stroker doesn't implement dashes).

import 'dart:typed_data';

import '../core/api.dart' show BLTextEncoding;
import '../core/font.dart';
import '../core/fontdata.dart';
import '../core/fontface.dart';
import '../core/fontfeaturesettings.dart';
import '../core/fontvariationsettings.dart';
import '../core/geometry.dart';
import '../core/matrix.dart';
import '../core/path.dart';
import '../support/nativearena.dart';
import '../support/nativememory.dart';
import 'mtlayout.dart';

/// `RenderJobType`.
abstract final class RenderJobType {
  static const int kNone = 0;
  static const int kFillGeometry = 1;
  static const int kFillText = 2;
  static const int kStrokeGeometry = 3;
  static const int kStrokeText = 4;
  static const int kMaxValue = 4;
}

/// `RenderJobFlags`.
abstract final class RenderJobFlags {
  static const int kNoFlags = 0;
  static const int kComputePendingFetchData = 0x01;
}

/// `Geometry::geometry_type_size_table` (sizes of simple geometries).
const List<int> geometryTypeSizeTable = <int>[
  0, // None.
  16, // BoxI.
  32, // BoxD.
  16, // RectI.
  32, // RectD.
  24, // Circle.
  32, // Ellipse.
  48, // RoundRect.
  48, // Arc.
  48, // Chord.
  48, // Pie.
  32, // Line.
  48, // Triangle.
];

/// `Geometry::is_simple_geometry_type()`.
bool isSimpleGeometryType(int type) => type <= BLGeometryType.kTriangle;

/// `RenderJob::_init_internal()` + `init_states()` of a job at [job].
void renderJobInit(int job, int jobType, int commandQueue, int commandIndex,
    int sharedFillState, int sharedStrokeState) {
  NativeMem.setU8(job + RenderJobLayout.kJobType, jobType);
  NativeMem.setU8(job + RenderJobLayout.kJobFlags, RenderJobFlags.kNoFlags);
  NativeMem.setU8(job + RenderJobLayout.kPayloadType, 0);
  NativeMem.setU8(job + RenderJobLayout.kMetaTransformFixedType, 0);
  NativeMem.setU8(job + RenderJobLayout.kFinalTransformFixedType, 0);
  NativeMem.setU8(job + RenderJobLayout.kReserved, 0);
  NativeMem.setU16(job + RenderJobLayout.kCommandIndex, commandIndex);
  NativeMem.setU64(job + RenderJobLayout.kCommandQueue, commandQueue);
  NativeMem.setU64(job + RenderJobLayout.kSharedFillState, sharedFillState);
  NativeMem.setU64(job + RenderJobLayout.kSharedStrokeState, sharedStrokeState);
}

/// `set_origin_fixed()`, `set_meta_transform_fixed_type()` and
/// `set_final_transform_fixed_type()`.
void renderJobSetOriginAndTypes(int job, BLPoint originFixed,
    int metaTransformFixedType, int finalTransformFixedType) {
  NativeMem.setF64(job + RenderJobLayout.kOriginFixed, originFixed.x);
  NativeMem.setF64(job + RenderJobLayout.kOriginFixed + 8, originFixed.y);
  NativeMem.setU8(
      job + RenderJobLayout.kMetaTransformFixedType, metaTransformFixedType);
  NativeMem.setU8(
      job + RenderJobLayout.kFinalTransformFixedType, finalTransformFixedType);
}

/// The size of the path payload of a job holding [path] (job + copied
/// commands and vertices, 8-byte aligned).
int renderJobPathDataSize(BLPath path) {
  final int n = path.size;
  return RenderJobLayout.kPathPayloadSize + ((n + 7) & ~7) + n * 16;
}

/// `set_geometry_with_path()` - copies [path] after the job header (the
/// job was allocated with [renderJobPathDataSize] bytes of payload).
void renderJobSetGeometryWithPath(int job, BLPath path) {
  NativeMem.setU8(job + RenderJobLayout.kPayloadType, BLGeometryType.kPath);
  final int n = path.size;
  final int cmd =
      job + RenderJobLayout.kGeometryData + RenderJobLayout.kPathPayloadSize;
  final int vtx = cmd + ((n + 7) & ~7);
  NativeMem.setU64(job + RenderJobLayout.kPathSize, n);
  NativeMem.setU64(job + RenderJobLayout.kPathCommands, cmd);
  NativeMem.setU64(job + RenderJobLayout.kPathVertices, vtx);
  if (n != 0) {
    final BLPathView view = path.view;
    NativeMem.copyFrom(cmd, view.commandData, view.offset, n);
    NativeMem.copyFromF64(vtx, view.vertexData, view.offset * 2, n * 2);
  }
}

/// `set_geometry_with_shape()` - writes the simple geometry [data] of
/// [type] after the job header (upstream's struct layout).
void renderJobSetGeometryWithShape(int job, int type, Object data) {
  NativeMem.setU8(job + RenderJobLayout.kPayloadType, type);
  final int d = job + RenderJobLayout.kGeometryData;
  switch (type) {
    case BLGeometryType.kBoxI:
      final BLBoxI b = data as BLBoxI;
      _i32x4(d, b.x0, b.y0, b.x1, b.y1);
    case BLGeometryType.kRectI:
      final BLRectI r = data as BLRectI;
      _i32x4(d, r.x, r.y, r.w, r.h);
    case BLGeometryType.kBoxD:
      final BLBox b = data as BLBox;
      _f64x4(d, b.x0, b.y0, b.x1, b.y1);
    case BLGeometryType.kRectD:
      final BLRect r = data as BLRect;
      _f64x4(d, r.x, r.y, r.w, r.h);
    case BLGeometryType.kCircle:
      final BLCircle c = data as BLCircle;
      NativeMem.setF64(d, c.cx);
      NativeMem.setF64(d + 8, c.cy);
      NativeMem.setF64(d + 16, c.r);
    case BLGeometryType.kEllipse:
      final BLEllipse e = data as BLEllipse;
      _f64x4(d, e.cx, e.cy, e.rx, e.ry);
    case BLGeometryType.kRoundRect:
      final BLRoundRect r = data as BLRoundRect;
      _f64x4(d, r.x, r.y, r.w, r.h);
      NativeMem.setF64(d + 32, r.rx);
      NativeMem.setF64(d + 40, r.ry);
    case BLGeometryType.kArc:
    case BLGeometryType.kChord:
    case BLGeometryType.kPie:
      final BLArc a = data as BLArc;
      _f64x4(d, a.cx, a.cy, a.rx, a.ry);
      NativeMem.setF64(d + 32, a.start);
      NativeMem.setF64(d + 40, a.sweep);
    case BLGeometryType.kLine:
      final BLLine l = data as BLLine;
      _f64x4(d, l.x0, l.y0, l.x1, l.y1);
    case BLGeometryType.kTriangle:
      final BLTriangle t = data as BLTriangle;
      _f64x4(d, t.x0, t.y0, t.x1, t.y1);
      NativeMem.setF64(d + 32, t.x2);
      NativeMem.setF64(d + 40, t.y2);
    default:
      throw StateError('not a simple geometry type: $type');
  }
}

void _i32x4(int d, int a, int b, int c, int e) {
  NativeMem.setI32(d, a);
  NativeMem.setI32(d + 4, b);
  NativeMem.setI32(d + 8, c);
  NativeMem.setI32(d + 12, e);
}

void _f64x4(int d, double a, double b, double c, double e) {
  NativeMem.setF64(d, a);
  NativeMem.setF64(d + 8, b);
  NativeMem.setF64(d + 16, c);
  NativeMem.setF64(d + 24, e);
}

void _matrix2x2(int d, BLMatrix2D m) => _f64x4(d, m.m00, m.m01, m.m10, m.m11);

/// Writes a `SharedFillState` at [s].
void writeSharedFillState(
    int s, BLBox finalClipBoxFixedD, BLMatrix2D ftf, double toleranceFixedD) {
  final BLBox b = finalClipBoxFixedD;
  _f64x4(s + SharedStateLayout.kFinalClipBoxFixedD, b.x0, b.y0, b.x1, b.y1);
  _matrix2x2(s + SharedStateLayout.kFinalTransformFixed, ftf);
  NativeMem.setF64(s + SharedStateLayout.kToleranceFixedD, toleranceFixedD);
}

/// Writes a `SharedBaseStrokeState` at [s] (`SharedBaseStrokeState(
/// stroke_options, approximation_options)`).
void writeSharedBaseStrokeState(
    int s, BLStrokeOptions so, BLApproximationOptions ao) {
  NativeMem.setU8(s + SharedStateLayout.kStrokeStartCap, so.startCap);
  NativeMem.setU8(s + SharedStateLayout.kStrokeEndCap, so.endCap);
  NativeMem.setU8(s + SharedStateLayout.kStrokeJoin, so.join);
  NativeMem.setU8(
      s + SharedStateLayout.kStrokeTransformOrder, so.transformOrder);
  NativeMem.setF64(s + SharedStateLayout.kStrokeWidth, so.width);
  NativeMem.setF64(s + SharedStateLayout.kStrokeMiterLimit, so.miterLimit);
  NativeMem.setF64(s + SharedStateLayout.kStrokeDashOffset, so.dashOffset);
  NativeMem.setU64(s + SharedStateLayout.kStrokeDashArray, 0);
  NativeMem.setU64(s + SharedStateLayout.kStrokeDashArray + 8, 0);
  NativeMem.setU8(s + SharedStateLayout.kApproxFlattenMode, ao.flattenMode);
  NativeMem.setU8(s + SharedStateLayout.kApproxOffsetMode, ao.offsetMode);
  NativeMem.setF64(
      s + SharedStateLayout.kApproxFlattenTolerance, ao.flattenTolerance);
  NativeMem.setF64(
      s + SharedStateLayout.kApproxSimplifyTolerance, ao.simplifyTolerance);
  NativeMem.setF64(
      s + SharedStateLayout.kApproxOffsetParameter, ao.offsetParameter);
}

/// Writes the extra members of a `SharedExtendedStrokeState` at [s].
void writeSharedExtendedStrokeState(
    int s, BLMatrix2D userTransform, BLMatrix2D metaTransformFixed) {
  _matrix2x2(s + SharedStateLayout.kUserTransform, userTransform);
  _matrix2x2(s + SharedStateLayout.kMetaTransformFixed, metaTransformFixed);
}

// RenderJob_TextOp
// ================

/// `RenderJob::TextDataType` (the payload type of a text job; the port
/// never creates `kTextDataGlyphBuffer` jobs, see [renderJobSetTextData]).
abstract final class RenderJobTextData {
  static const int kRawUtf8 = BLTextEncoding.kUtf8;
  static const int kRawUtf16 = BLTextEncoding.kUtf16;
  static const int kRawUtf32 = BLTextEncoding.kUtf32;
  static const int kRawLatin1 = BLTextEncoding.kLatin1;
  static const int kGlyphRun = 0xFE;
  static const int kGlyphBuffer = 0xFF;
}

/// The kind of the placement data copied by [renderJobSetGlyphRun] (stored
/// in `_glyph_run.reserved`): none, `BLGlyphPlacement` records (4 int32)
/// or `BLPoint` records (2 doubles) - the Dart typed list to view them as.
abstract final class RenderJobPlacementKind {
  static const int kNone = 0;
  static const int kInt32 = 1;
  static const int kFloat64 = 2;
}

/// `text_byte_size_shift_by_encoding`.
const List<int> textByteSizeShiftByEncoding = <int>[0, 1, 2, 0];

/// Native copies of font data used by text jobs (one per font data object,
/// alive as long as it - a batch retains the fonts of its text jobs).
final Expando<Uint8List> _nativeFontData = Expando<Uint8List>('font_data');

/// The font data of [font] in native memory, or null when it isn't kept in
/// memory by the port (text is then rendered by the user thread).
Uint8List? nativeFontDataOf(BLFont font) {
  final BLFontDataPrivateImpl impl = font.face.data.impl;
  if (impl is! MemFontDataImpl) return null;
  final Uint8List src = impl.data;
  final int size = impl.dataSize;
  if (NativeMemory.isNative(src) && src.offsetInBytes == 0) return src;
  return _nativeFontData[impl] ??= NativeMemory.allocBytes(size)
    ..setRange(0, size, src);
}

final BLFontFeatureSettingsView _featureView = BLFontFeatureSettingsView();
final BLFontVariationSettingsView _variationView =
    BLFontVariationSettingsView();

/// Writes the font record ([TextFontLayout]) of [font] (retained by the
/// batch as handle [handle], its data at [data]) to [arena] and returns its
/// address (0 when out of memory).
int writeTextFontRecord(
    NativeArena arena, BLFont font, int handle, Uint8List data) {
  final BLFontFeatureSettingsView fs = _featureView;
  final BLFontVariationSettingsView vs = _variationView;
  font.featureSettings.getView(fs);
  font.variationSettings.getView(vs);
  final int featureCount = fs.size;
  final int variationCount = vs.size;
  final int rec = arena.alloc(
      TextFontLayout.kItems + featureCount * 8 + variationCount * 16, 8);
  if (rec == 0) return 0;
  final BLFontFace face = font.face;
  NativeMem.setU32(rec + TextFontLayout.kHandle, handle);
  NativeMem.setU32(rec + TextFontLayout.kFaceIndex, face.faceIndex);
  NativeMem.setU64(rec + TextFontLayout.kFaceUniqueId, face.uniqueId);
  NativeMem.setU64(rec + TextFontLayout.kData, NativeMemory.addressOf(data));
  NativeMem.setU64(rec + TextFontLayout.kDataSize, data.length);
  NativeMem.setF64(rec + TextFontLayout.kSize, font.size);
  NativeMem.setU32(rec + TextFontLayout.kFeatureCount, featureCount);
  NativeMem.setU32(rec + TextFontLayout.kVariationCount, variationCount);
  int p = rec + TextFontLayout.kItems;
  for (int i = 0; i < featureCount; i++) {
    final BLFontFeatureItem item = fs[i];
    NativeMem.setU32(p, item.tag);
    NativeMem.setU32(p + 4, item.value);
    p += 8;
  }
  for (int i = 0; i < variationCount; i++) {
    final BLFontVariationItem item = vs[i];
    NativeMem.setU64(p, item.tag);
    NativeMem.setF64(p + 8, item.value);
    p += 16;
  }
  return rec;
}

/// `init_font()` + `init_text_data()`: [rec] is the font record, the text
/// ([size] code units of [encoding]) was copied to [text].
void renderJobSetTextData(int job, int rec, int text, int size, int encoding) {
  NativeMem.setU8(job + RenderJobLayout.kPayloadType, encoding);
  NativeMem.setU64(job + RenderJobLayout.kTextFont, rec);
  NativeMem.setU64(job + RenderJobLayout.kTextFont + 8, 0);
  NativeMem.setU64(job + RenderJobLayout.kTextData, text);
  NativeMem.setU64(job + RenderJobLayout.kTextSize, size);
}

/// `init_font()` + `init_glyph_run()`: the glyph ids (32-bit) were copied to
/// [glyphData], the placements (16 bytes each, [placementKind]) to
/// [placementData].
void renderJobSetGlyphRun(int job, int rec, int glyphData, int placementData,
    int size, int placementKind, int placementType, int flags) {
  NativeMem.setU8(
      job + RenderJobLayout.kPayloadType, RenderJobTextData.kGlyphRun);
  NativeMem.setU64(job + RenderJobLayout.kTextFont, rec);
  NativeMem.setU64(job + RenderJobLayout.kTextFont + 8, 0);
  NativeMem.setU64(job + RenderJobLayout.kGlyphRunGlyphData, glyphData);
  NativeMem.setU64(job + RenderJobLayout.kGlyphRunPlacementData, placementData);
  NativeMem.setU64(job + RenderJobLayout.kGlyphRunSize, size);
  NativeMem.setU8(job + RenderJobLayout.kGlyphRunReserved, placementKind);
  NativeMem.setU8(job + RenderJobLayout.kGlyphRunPlacementType, placementType);
  NativeMem.setU8(job + RenderJobLayout.kGlyphRunGlyphAdvance, 4);
  NativeMem.setU8(job + RenderJobLayout.kGlyphRunPlacementAdvance, 16);
  NativeMem.setU32(job + RenderJobLayout.kGlyphRunFlags, flags);
}
