// Port of blend2d/raster/rastercontextops.cpp and rastercontextops_p.h:
// edge building utilities and sinks used by the rendering context -
// `add_filled_polygon_edges()`, `add_filled_path_edges()`,
// `add_filled_glyph_run_edges()`, `add_stroked_path_edges()`,
// `add_stroked_glyph_run_edges()` and the path sinks they use.
//
// Upstream templates the functions that read the rendering context state on
// a `StateAccessor` type; the port uses the [StateAccessor] interface.
import 'dart:typed_data';

import '../core/font.dart';
import '../core/geometry.dart';
import '../core/glyphrun.dart';
import '../core/matrix.dart';
import '../core/path.dart';
import '../core/pathstroke.dart';
import '../core/result.dart';
import 'edgebuilder.dart';
import 'workdata.dart';

/// `isBoxAligned24x8(box)`.
bool isBoxAligned24x8(BLBoxI box) =>
    ((box.x0 | box.y0 | box.x1 | box.y1) & 0xFF) == 0;

/// The state accessed by the edge building functions (upstream's
/// `StateAccessor` template parameter).
abstract interface class StateAccessor {
  BLStrokeOptions get strokeOptions;
  BLApproximationOptions get approximationOptions;

  int get metaTransformFixedType;
  int get finalTransformFixedType;

  /// `user_transform()` - the user transform without translation.
  BLMatrix2D userTransform();

  /// `final_transform_fixed(origin_fixed)`.
  BLMatrix2D finalTransformFixed(BLPoint originFixed);

  /// `meta_transform_fixed(origin_fixed)`.
  BLMatrix2D metaTransformFixed(BLPoint originFixed);
}

/// `bl_raster_context_build_poly_edges_t()` / `add_filled_polygon_edges()`
/// (BLPoint[]: [size] points of interleaved coordinates at point index
/// [offset]).
BLResult addFilledPolygonEdges(WorkData workData, Float64List pts, int offset,
    int size, BLMatrix2D transform, int transformType) {
  final BLResult result = workData.edgeBuilder
      .initFromPoly(pts, offset, size, transform, transformType);
  if (result == BLResultCode.kSuccess) return result;

  workData.revertEdgeBuilder();
  return workData.accumulateError(result);
}

/// `add_filled_polygon_edges()` (BLPointI[]).
BLResult addFilledPolygonEdgesI(WorkData workData, Int32List pts, int offset,
    int size, BLMatrix2D transform, int transformType) {
  final BLResult result = workData.edgeBuilder
      .initFromPolyI(pts, offset, size, transform, transformType);
  if (result == BLResultCode.kSuccess) return result;

  workData.revertEdgeBuilder();
  return workData.accumulateError(result);
}

/// `add_filled_path_edges(work_data, path_view, transform, transform_type)`.
BLResult addFilledPathEdges(WorkData workData, BLPathView pathView,
    BLMatrix2D transform, int transformType) {
  final BLResult result = workData.edgeBuilder
      .initFromPath(pathView, true, transform, transformType);
  if (result == BLResultCode.kSuccess) return result;

  workData.revertEdgeBuilder();
  return workData.accumulateError(result);
}

/// `EdgeBuilderSink` - edge builder sink - acts as a base class for other
/// sinks, but can also be used as is, for example by
/// [addFilledGlyphRunEdges].
class EdgeBuilderSink {
  final EdgeBuilder edgeBuilder;

  EdgeBuilderSink(this.edgeBuilder);
}

/// `StrokeSink` - passes the stroked paths to `EdgeBuilder` and flips signs
/// where necessary. This is much better than using
/// `BLPath::add_stroked_path()` as no reversal of `b` path is necessary,
/// instead we flip sign of such path directly in the EdgeBuilder.
class StrokeSink extends EdgeBuilderSink {
  BLMatrix2D transform;
  int transformType;

  StrokeSink(super.edgeBuilder, this.transform, this.transformType);
}

/// `StrokeGlyphRunSink`.
final class StrokeGlyphRunSink extends StrokeSink {
  final List<BLPath> paths;
  final BLStrokeOptions strokeOptions;
  final BLApproximationOptions approximationOptions;

  StrokeGlyphRunSink(super.edgeBuilder, super.transform, super.transformType,
      this.paths, this.strokeOptions, this.approximationOptions);
}

/// `fill_glyph_run_sink(path, info, user_data)`.
BLResult fillGlyphRunSink(BLPath path, Object? info, Object? userData) {
  final EdgeBuilderSink sink = userData as EdgeBuilderSink;
  final EdgeBuilder edgeBuilder = sink.edgeBuilder;

  final BLResult r = edgeBuilder.addPath(
      path.view, true, identityTransform, BLTransformType.kIdentity);
  if (r != BLResultCode.kSuccess) return r;
  return path.clear();
}

/// `stroke_geometry_sink(a, b, c, figure_start, figure_end, user_data)`.
BLResult strokeGeometrySink(BLPath a, BLPath b, BLPath c, int figureStart,
    int figureEnd, Object? userData) {
  final StrokeSink self = userData as StrokeSink;
  final EdgeBuilder edgeBuilder = self.edgeBuilder;

  BLResult r =
      edgeBuilder.addPath(a.view, false, self.transform, self.transformType);
  if (r != BLResultCode.kSuccess) return r;
  r = edgeBuilder.addReversePathFromStrokeSink(
      b.view, self.transform, self.transformType);
  if (r != BLResultCode.kSuccess) return r;

  if (!c.isEmpty) {
    r = edgeBuilder.addPath(c.view, false, self.transform, self.transformType);
    if (r != BLResultCode.kSuccess) return r;
  }

  return a.clear();
}

/// `stroke_glyph_run_sink(path, info, user_data)`.
BLResult strokeGlyphRunSink(BLPath path, Object? info, Object? userData) {
  final StrokeGlyphRunSink sink = userData as StrokeGlyphRunSink;

  final BLPath a = sink.paths[0];
  final BLPath b = sink.paths[1];
  final BLPath c = sink.paths[2];

  a.clear();
  final BLResult localResult = strokePath(path.view, sink.strokeOptions,
      sink.approximationOptions, a, b, c, strokeGeometrySink, sink);

  // We must clear the input path, because glyph outlines are appended to it
  // and we just just consumed its content. If we haven't cleared it we would
  // process the same data that we have already processed the next time.
  path.clear();
  return localResult;
}

/// `add_filled_glyph_run_edges(work_data, accessor, origin_fixed, font,
/// glyph_run)`.
BLResult addFilledGlyphRunEdges(WorkData workData, StateAccessor accessor,
    BLPoint originFixed, BLFont font, BLGlyphRun glyphRun) {
  final BLMatrix2D transform = accessor.finalTransformFixed(originFixed);
  final BLPath path = workData.tmpPath[3];
  path.clear();

  final EdgeBuilderSink sink = EdgeBuilderSink(workData.edgeBuilder);
  sink.edgeBuilder.begin();

  BLResult result = font.getGlyphRunOutlines(glyphRun, path,
      userTransform: transform, sink: fillGlyphRunSink, userData: sink);

  // EdgeBuilder::done() can only fail on out of memory condition.
  if (result == BLResultCode.kSuccess) {
    result = workData.edgeBuilder.done();
    if (result == BLResultCode.kSuccess) return result;
  }

  workData.revertEdgeBuilder();
  return workData.accumulateError(result);
}

/// `add_stroked_path_edges(work_data, accessor, origin_fixed, path)`.
BLResult addStrokedPathEdges(WorkData workData, StateAccessor accessor,
    BLPoint originFixed, BLPath path) {
  final BLMatrix2D transform = accessor.finalTransformFixed(originFixed);
  final StrokeSink sink = StrokeSink(
      workData.edgeBuilder, transform, accessor.finalTransformFixedType);

  BLPath a = workData.tmpPath[0];
  final BLPath b = workData.tmpPath[1];
  final BLPath c = workData.tmpPath[2];

  if (accessor.strokeOptions.transformOrder != BLStrokeTransformOrder.kAfter) {
    a.clear();
    final BLResult r = a.addTransformedPath(path, accessor.userTransform());
    if (r != BLResultCode.kSuccess) return r;

    path = a;
    a = workData.tmpPath[3];

    sink.transform = accessor.metaTransformFixed(originFixed);
    sink.transformType = accessor.metaTransformFixedType;
  }

  a.clear();
  workData.edgeBuilder.begin();

  BLResult result = strokePath(path.view, accessor.strokeOptions,
      accessor.approximationOptions, a, b, c, strokeGeometrySink, sink);

  // EdgeBuilder::done() can only fail on out of memory condition.
  if (result == BLResultCode.kSuccess) {
    result = workData.edgeBuilder.done();
    if (result == BLResultCode.kSuccess) return result;
  }

  workData.revertEdgeBuilder();
  return workData.accumulateError(result);
}

/// `add_stroked_glyph_run_edges(work_data, accessor, origin_fixed, font,
/// glyph_run)`.
BLResult addStrokedGlyphRunEdges(WorkData workData, StateAccessor accessor,
    BLPoint originFixed, BLFont font, BLGlyphRun glyphRun) {
  final BLMatrix2D glyphRunTransform;
  final BLMatrix2D finalTransformFixed;
  final int transformType;

  if (accessor.strokeOptions.transformOrder == BLStrokeTransformOrder.kAfter) {
    glyphRunTransform = BLMatrix2D();
    finalTransformFixed = accessor.finalTransformFixed(originFixed);
    transformType = accessor.finalTransformFixedType;
  } else {
    glyphRunTransform = accessor.userTransform();
    finalTransformFixed = accessor.metaTransformFixed(originFixed);
    transformType = accessor.metaTransformFixedType;
  }

  final StrokeGlyphRunSink sink = StrokeGlyphRunSink(
      workData.edgeBuilder,
      finalTransformFixed,
      transformType,
      workData.tmpPath,
      accessor.strokeOptions,
      accessor.approximationOptions);

  final BLPath tmpPath = workData.tmpPath[3];
  tmpPath.clear();
  workData.edgeBuilder.begin();

  // EdgeBuilder::done() can only fail on out of memory condition.
  BLResult result = font.getGlyphRunOutlines(glyphRun, tmpPath,
      userTransform: glyphRunTransform,
      sink: strokeGlyphRunSink,
      userData: sink);
  if (result == BLResultCode.kSuccess) {
    result = workData.edgeBuilder.done();
    if (result == BLResultCode.kSuccess) return result;
  }

  workData.revertEdgeBuilder();
  return workData.accumulateError(result);
}
