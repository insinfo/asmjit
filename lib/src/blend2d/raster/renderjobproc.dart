// Port of blend2d/raster/renderjobproc_p.h (`JobProc`): processing of render
// jobs (the job phase of the asynchronous rendering context) - geometry
// jobs are turned into edges by the worker that takes them, and the edges
// are assigned to the job's command.
//
// Jobs, shared states and the command they complete are native memory
// (raster/renderjob.dart, raster/mtlayout.dart). The worker decodes the
// shared states into Dart objects (`JobStateAccessor`), copies the job's
// path into a path of its own and runs the same edge builder as the
// synchronous context (raster/rastercontextops.dart) on its `WorkData`,
// whose arena is the worker's slice of the context's edge region.
// Text jobs are not created by the port (see raster/renderjob.dart).

import 'dart:ffi';

import '../core/geometry.dart';
import '../core/matrix.dart';
import '../core/path.dart';
import '../core/result.dart';
import '../support/math.dart';
import 'edgestorage.dart';
import 'mtlayout.dart';
import 'rastercontextops.dart';
import 'renderjob.dart';
import 'workdata.dart';

/// `JobStateAccessor` - reads the shared states of a job (decoded from
/// native memory when the job's states differ from the previous job's).
final class JobStateAccessor implements StateAccessor {
  int _fillState = 0;
  int _strokeState = -1;
  int _finalTransformFixedType = 0;
  int _metaTransformFixedType = 0;

  final BLBox finalClipBoxFixedD = BLBox();
  final BLMatrix2D _ftf = BLMatrix2D();
  double toleranceFixedD = 0.0;

  final BLStrokeOptions _strokeOptions = BLStrokeOptions();
  final BLApproximationOptions _approximationOptions = BLApproximationOptions();
  final BLMatrix2D _ut = BLMatrix2D();
  final BLMatrix2D _mtf = BLMatrix2D();

  /// Forgets the decoded states (the arena is reused by the next batch).
  void reset() {
    _fillState = 0;
    _strokeState = -1;
  }

  /// `JobStateAccessor(job)`.
  void init(int job) {
    _finalTransformFixedType =
        NativeMem.u8(job + RenderJobLayout.kFinalTransformFixedType);
    _metaTransformFixedType =
        NativeMem.u8(job + RenderJobLayout.kMetaTransformFixedType);

    final int fs = NativeMem.u64(job + RenderJobLayout.kSharedFillState);
    if (fs != _fillState) {
      _fillState = fs;
      final int b = fs + SharedStateLayout.kFinalClipBoxFixedD;
      finalClipBoxFixedD.reset(NativeMem.f64(b), NativeMem.f64(b + 8),
          NativeMem.f64(b + 16), NativeMem.f64(b + 24));
      _readMatrix2x2(fs + SharedStateLayout.kFinalTransformFixed, _ftf);
      toleranceFixedD = NativeMem.f64(fs + SharedStateLayout.kToleranceFixedD);
    }

    final int ss = NativeMem.u64(job + RenderJobLayout.kSharedStrokeState);
    if (ss != _strokeState) {
      _strokeState = ss;
      if (ss != 0) {
        final BLStrokeOptions so = _strokeOptions;
        so.startCap = NativeMem.u8(ss + SharedStateLayout.kStrokeStartCap);
        so.endCap = NativeMem.u8(ss + SharedStateLayout.kStrokeEndCap);
        so.join = NativeMem.u8(ss + SharedStateLayout.kStrokeJoin);
        so.transformOrder =
            NativeMem.u8(ss + SharedStateLayout.kStrokeTransformOrder);
        so.width = NativeMem.f64(ss + SharedStateLayout.kStrokeWidth);
        so.miterLimit = NativeMem.f64(ss + SharedStateLayout.kStrokeMiterLimit);
        so.dashOffset = NativeMem.f64(ss + SharedStateLayout.kStrokeDashOffset);

        final BLApproximationOptions ao = _approximationOptions;
        ao.flattenMode =
            NativeMem.u8(ss + SharedStateLayout.kApproxFlattenMode);
        ao.offsetMode = NativeMem.u8(ss + SharedStateLayout.kApproxOffsetMode);
        ao.flattenTolerance =
            NativeMem.f64(ss + SharedStateLayout.kApproxFlattenTolerance);
        ao.simplifyTolerance =
            NativeMem.f64(ss + SharedStateLayout.kApproxSimplifyTolerance);
        ao.offsetParameter =
            NativeMem.f64(ss + SharedStateLayout.kApproxOffsetParameter);

        if (so.transformOrder != BLStrokeTransformOrder.kAfter) {
          _readMatrix2x2(ss + SharedStateLayout.kUserTransform, _ut);
          _readMatrix2x2(ss + SharedStateLayout.kMetaTransformFixed, _mtf);
        }
      }
    }
  }

  static void _readMatrix2x2(int a, BLMatrix2D m) {
    m.m00 = NativeMem.f64(a);
    m.m01 = NativeMem.f64(a + 8);
    m.m10 = NativeMem.f64(a + 16);
    m.m11 = NativeMem.f64(a + 24);
  }

  @override
  BLStrokeOptions get strokeOptions => _strokeOptions;

  @override
  BLApproximationOptions get approximationOptions => _approximationOptions;

  @override
  int get finalTransformFixedType => _finalTransformFixedType;

  @override
  int get metaTransformFixedType => _metaTransformFixedType;

  @override
  BLMatrix2D finalTransformFixed(BLPoint originFixed) => BLMatrix2D(
      _ftf.m00, _ftf.m01, _ftf.m10, _ftf.m11, originFixed.x, originFixed.y);

  @override
  BLMatrix2D metaTransformFixed(BLPoint originFixed) => BLMatrix2D(
      _mtf.m00, _mtf.m01, _mtf.m10, _mtf.m11, originFixed.x, originFixed.y);

  @override
  BLMatrix2D userTransform() =>
      BLMatrix2D(_ut.m00, _ut.m01, _ut.m10, _ut.m11, 0.0, 0.0);
}

/// Per-worker scratch of the job processor.
final class JobProcData {
  final JobStateAccessor accessor = JobStateAccessor();

  /// The path of a path job (upstream uses the job's `BLPath`).
  final BLPath jobPath = BLPath();

  final BLPoint originFixed = BLPoint();

  // Simple geometries decoded from jobs.
  final BLBoxI _boxI = BLBoxI();
  final BLRectI _rectI = BLRectI();
  final BLBox _boxD = BLBox();
  final BLRect _rectD = BLRect();
  final BLCircle _circle = BLCircle();
  final BLEllipse _ellipse = BLEllipse();
  final BLRoundRect _roundRect = BLRoundRect();
  final BLArc _arc = BLArc();
  final BLLine _line = BLLine();
  final BLTriangle _triangle = BLTriangle();

  Object _decodeShape(int type, int d) {
    double f(int i) => NativeMem.f64(d + i * 8);
    int i32(int i) => NativeMem.i32(d + i * 4);
    switch (type) {
      case BLGeometryType.kBoxI:
        return _boxI..reset(i32(0), i32(1), i32(2), i32(3));
      case BLGeometryType.kRectI:
        return _rectI
          ..x = i32(0)
          ..y = i32(1)
          ..w = i32(2)
          ..h = i32(3);
      case BLGeometryType.kBoxD:
        return _boxD..reset(f(0), f(1), f(2), f(3));
      case BLGeometryType.kRectD:
        return _rectD
          ..x = f(0)
          ..y = f(1)
          ..w = f(2)
          ..h = f(3);
      case BLGeometryType.kCircle:
        return _circle
          ..cx = f(0)
          ..cy = f(1)
          ..r = f(2);
      case BLGeometryType.kEllipse:
        return _ellipse
          ..cx = f(0)
          ..cy = f(1)
          ..rx = f(2)
          ..ry = f(3);
      case BLGeometryType.kRoundRect:
        return _roundRect
          ..x = f(0)
          ..y = f(1)
          ..w = f(2)
          ..h = f(3)
          ..rx = f(4)
          ..ry = f(5);
      case BLGeometryType.kArc:
      case BLGeometryType.kChord:
      case BLGeometryType.kPie:
        return _arc
          ..cx = f(0)
          ..cy = f(1)
          ..rx = f(2)
          ..ry = f(3)
          ..start = f(4)
          ..sweep = f(5);
      case BLGeometryType.kLine:
        return _line
          ..x0 = f(0)
          ..y0 = f(1)
          ..x1 = f(2)
          ..y1 = f(3);
      default:
        return _triangle
          ..x0 = f(0)
          ..y0 = f(1)
          ..x1 = f(2)
          ..y1 = f(3)
          ..x2 = f(4)
          ..y2 = f(5);
    }
  }
}

// bl::RasterEngine - Job Processor - Utilities
// ============================================

/// `prepare_edge_builder()`.
void _prepareEdgeBuilder(WorkData workData, JobStateAccessor accessor) {
  workData.saveState();
  workData.edgeBuilder.setClipBox(accessor.finalClipBoxFixedD);
  workData.edgeBuilder
      .setFlattenToleranceSq(Math.square(accessor.toleranceFixedD));
}

/// `get_geometry_as_path()`.
BLPath? _getGeometryAsPath(WorkData workData, JobProcData pd, int job) {
  final int geometryType = NativeMem.u8(job + RenderJobLayout.kPayloadType);

  if (geometryType == BLGeometryType.kPath) {
    final BLPath path = pd.jobPath;
    final int n = NativeMem.u64(job + RenderJobLayout.kPathSize);
    path.clear();
    if (path.reserve(n) != BLResultCode.kSuccess) {
      workData.accumulateError(BLResultCode.kErrorOutOfMemory);
      return null;
    }
    if (n != 0) {
      final impl = path.impl;
      impl.commandData.setRange(
          0,
          n,
          Pointer<Uint8>.fromAddress(
                  NativeMem.u64(job + RenderJobLayout.kPathCommands))
              .asTypedList(n));
      impl.vertexData.setRange(
          0,
          n * 2,
          Pointer<Double>.fromAddress(
                  NativeMem.u64(job + RenderJobLayout.kPathVertices))
              .asTypedList(n * 2));
      impl.size = n;
      impl.flags = BLPathFlags.kDirty;
    }
    return path;
  }

  final BLPath path = workData.tmpPath[3];
  path.clear();
  final BLResult result = path.addGeometry(geometryType,
      pd._decodeShape(geometryType, job + RenderJobLayout.kGeometryData));

  if (result != BLResultCode.kSuccess) {
    workData.accumulateError(result);
    return null;
  }

  return path;
}

/// `assign_edges()`.
void _assignEdges(WorkData workData, int job) {
  final EdgeStorage edgeStorage = workData.edgeStorage;
  if (!edgeStorage.isEmpty) {
    final int commandQueue = NativeMem.u64(job + RenderJobLayout.kCommandQueue);
    final int commandIndex = NativeMem.u16(job + RenderJobLayout.kCommandIndex);
    final int qy0 =
        (edgeStorage.boundingBox.y0 >> workData.commandQuantizationShiftFp) &
            0xFF;

    NativeMem.setU8(
        commandQueue + RenderCommandQueueLayout.kQuantizedY0 + commandIndex,
        qy0);

    // `set_analytic_edges(edge_storage)`.
    final int cmd = commandQueue +
        RenderCommandQueueLayout.kData +
        commandIndex * RenderCommandLayout.kSize;
    NativeMem.setU64(cmd + RenderCommandLayout.kAnalyticEdges,
        edgeStorage.flattenEdgeLinks(workData.workZone.mem));
    NativeMem.setI32(
        cmd + RenderCommandLayout.kAnalyticFixedY0, edgeStorage.boundingBox.y0);
    edgeStorage.resetBoundingBox();
  }
}

/// Builds edges with [build] and reverts the edge builder if the edge
/// region of the worker is exhausted (`BL_ERROR_OUT_OF_MEMORY`).
BLResult _withEdges(WorkData workData, BLResult Function() build) {
  try {
    return build();
  } on EdgeArenaExhausted {
    workData.revertEdgeBuilder();
    return workData.accumulateError(BLResultCode.kErrorOutOfMemory);
  }
}

// bl::RasterEngine - Job Processor - Fill Geometry Job
// ====================================================

void _processFillGeometryJob(WorkData workData, JobProcData pd, int job) {
  final BLPath? path = _getGeometryAsPath(workData, pd, job);
  if (path == null) return;

  final JobStateAccessor accessor = pd.accessor;
  _prepareEdgeBuilder(workData, accessor);
  final BLResult result = _withEdges(
      workData,
      () => addFilledPathEdges(
          workData,
          path.view,
          accessor.finalTransformFixed(pd.originFixed),
          accessor.finalTransformFixedType));

  if (result == BLResultCode.kSuccess) _assignEdges(workData, job);
}

// bl::RasterEngine - Job Processor - Stroke Geometry Job
// ======================================================

void _processStrokeGeometryJob(WorkData workData, JobProcData pd, int job) {
  final BLPath? path = _getGeometryAsPath(workData, pd, job);
  if (path == null) return;

  final JobStateAccessor accessor = pd.accessor;
  _prepareEdgeBuilder(workData, accessor);

  if (_withEdges(
          workData,
          () =>
              addStrokedPathEdges(workData, accessor, pd.originFixed, path)) ==
      BLResultCode.kSuccess) {
    _assignEdges(workData, job);
  }
}

// bl::RasterEngine - Job Processor - Dispatch
// ===========================================

/// `process_job()`.
void processJob(WorkData workData, JobProcData pd, int job) {
  pd.accessor.init(job);
  pd.originFixed.reset(NativeMem.f64(job + RenderJobLayout.kOriginFixed),
      NativeMem.f64(job + RenderJobLayout.kOriginFixed + 8));

  switch (NativeMem.u8(job + RenderJobLayout.kJobType)) {
    case RenderJobType.kFillGeometry:
      _processFillGeometryJob(workData, pd, job);
    case RenderJobType.kStrokeGeometry:
      _processStrokeGeometryJob(workData, pd, job);
    default:
      throw StateError('not reached');
  }
}
