// Port of the edge building utilities and sinks of
// blend2d/raster/rastercontextops.cpp and rastercontextops_p.h:
// `add_filled_polygon_edges()`, `add_filled_path_edges()`,
// `stroke_geometry_sink()` and `add_stroked_path_edges()`.
//
// NOTE: Upstream's `add_stroked_path_edges()` reads the transforms and the
// stroke/approximation options from the rendering context state
// (`StateAccessor`); here they are parameters. `finalTransform` stands for
// `accessor.final_transform_fixed(origin_fixed)`, `metaTransform` for
// `accessor.meta_transform_fixed(origin_fixed)`.
import 'dart:typed_data';

import '../core/matrix.dart';
import '../core/path.dart';
import '../core/pathstroke.dart';
import '../core/result.dart';
import 'analyticfill.dart';
import 'edgebuilder.dart';

/// `bl_raster_context_build_poly_edges_t()` / `add_filled_polygon_edges()`
/// (BLPoint[]: [size] points of interleaved coordinates at point index
/// [offset]).
BLResult addFilledPolygonEdges(WorkData workData, Float64List pts, int offset,
    int size, BLMatrix2D transform, int transformType) {
  final result = workData.edgeBuilder
      .initFromPoly(pts, offset, size, transform, transformType);
  if (result == BLResultCode.kSuccess) return result;

  workData.revertEdgeBuilder();
  return result;
}

/// `add_filled_polygon_edges()` (BLPointI[]).
BLResult addFilledPolygonEdgesI(WorkData workData, Int32List pts, int offset,
    int size, BLMatrix2D transform, int transformType) {
  final result = workData.edgeBuilder
      .initFromPolyI(pts, offset, size, transform, transformType);
  if (result == BLResultCode.kSuccess) return result;

  workData.revertEdgeBuilder();
  return result;
}

/// `add_filled_path_edges(work_data, path_view, transform, transform_type)`.
BLResult addFilledPathEdges(WorkData workData, BLPathView pathView,
    BLMatrix2D transform, int transformType) {
  final result = workData.edgeBuilder
      .initFromPath(pathView, true, transform, transformType);
  if (result == BLResultCode.kSuccess) return result;

  workData.revertEdgeBuilder();
  return result;
}

/// Passes the stroked paths to `EdgeBuilder` and flips signs where
/// necessary (`StrokeSink`). This is much better than using
/// `BLPath::add_stroked_path()` as no reversal of `b` path is necessary,
/// instead we flip sign of such path directly in the EdgeBuilder.
final class StrokeSink {
  final EdgeBuilder edgeBuilder;
  BLMatrix2D transform;
  int transformType;

  StrokeSink(this.edgeBuilder, this.transform, this.transformType);
}

/// `stroke_geometry_sink(a, b, c, figure_start, figure_end, user_data)`.
BLResult strokeGeometrySink(BLPath a, BLPath b, BLPath c, int figureStart,
    int figureEnd, Object? userData) {
  final self = userData as StrokeSink;
  final edgeBuilder = self.edgeBuilder;

  var r =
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

/// Temporary paths of the work data (`WorkData::tmp_path[4]`).
final List<BLPath> _tmpPath = [BLPath(), BLPath(), BLPath(), BLPath()];

/// `add_stroked_path_edges(work_data, accessor, origin_fixed, path)`.
BLResult addStrokedPathEdges(
    WorkData workData,
    BLPath path,
    BLStrokeOptions strokeOptions,
    BLApproximationOptions approximationOptions,
    BLMatrix2D finalTransform,
    int finalTransformType,
    {BLMatrix2D? userTransform,
    BLMatrix2D? metaTransform,
    int metaTransformType = BLTransformType.kIdentity}) {
  final sink =
      StrokeSink(workData.edgeBuilder, finalTransform, finalTransformType);

  var a = _tmpPath[0];
  final b = _tmpPath[1];
  final c = _tmpPath[2];

  if (strokeOptions.transformOrder != BLStrokeTransformOrder.kAfter) {
    a.clear();
    final r = a.addTransformedPath(path, userTransform!);
    if (r != BLResultCode.kSuccess) return r;

    path = a;
    a = _tmpPath[3];

    sink.transform = metaTransform!;
    sink.transformType = metaTransformType;
  }

  a.clear();
  workData.edgeBuilder.begin();

  var result = strokePath(path.view, strokeOptions, approximationOptions, a, b,
      c, strokeGeometrySink, sink);

  // EdgeBuilder::done() can only fail on out of memory condition.
  if (result == BLResultCode.kSuccess) {
    result = workData.edgeBuilder.done();
    if (result == BLResultCode.kSuccess) return result;
  }

  workData.revertEdgeBuilder();
  return result;
}
