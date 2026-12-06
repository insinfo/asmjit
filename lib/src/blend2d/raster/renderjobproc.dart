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
// Text jobs shape the text and build its edges in the worker that takes
// them; worker isolates rebuild the job's font (see [TextJobFonts]).

import 'dart:ffi';

import '../core/font.dart';
import '../core/fontdata.dart';
import '../core/fontface.dart';
import '../core/fontfeaturesettings.dart';
import '../core/fontvariationsettings.dart';
import '../core/glyphbuffer.dart';
import '../core/glyphrun.dart';

import '../core/geometry.dart';
import '../core/matrix.dart';
import '../core/path.dart';
import '../core/result.dart';
import '../support/math.dart';
import '../support/nativememory.dart';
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

  /// The fonts the batch retains (set for the user thread, see
  /// [TextJobFonts]).
  List<BLFont>? fontHandles;

  /// The fonts of text jobs of a worker isolate.
  final TextJobFonts fonts = TextJobFonts();

  /// The glyph run of a job with a glyph run payload.
  final BLGlyphRun glyphRun = BLGlyphRun();

  /// Forgets what was decoded from the previous batch.
  void resetBatch() {
    accessor.reset();
    fonts.resetBatch();
  }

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

/// Reverts the edge builder when the edge region of the worker is
/// exhausted while building edges (`BL_ERROR_OUT_OF_MEMORY`).
///
/// The builders are called inside `try` blocks in each job processor rather
/// than through a closure (a closure per job would be allocated in the
/// job phase, doc/design_multithread.md "GC e alocação").
BLResult _edgesExhausted(WorkData workData) {
  workData.revertEdgeBuilder();
  return workData.accumulateError(BLResultCode.kErrorOutOfMemory);
}

// bl::RasterEngine - Job Processor - Fill Geometry Job
// ====================================================

void _processFillGeometryJob(WorkData workData, JobProcData pd, int job) {
  final BLPath? path = _getGeometryAsPath(workData, pd, job);
  if (path == null) return;

  final JobStateAccessor accessor = pd.accessor;
  _prepareEdgeBuilder(workData, accessor);
  BLResult result;
  try {
    result = addFilledPathEdges(
        workData,
        path.view,
        accessor.finalTransformFixed(pd.originFixed),
        accessor.finalTransformFixedType);
  } on EdgeArenaExhausted {
    result = _edgesExhausted(workData);
  }

  if (result == BLResultCode.kSuccess) _assignEdges(workData, job);
}

// bl::RasterEngine - Job Processor - Stroke Geometry Job
// ======================================================

void _processStrokeGeometryJob(WorkData workData, JobProcData pd, int job) {
  final BLPath? path = _getGeometryAsPath(workData, pd, job);
  if (path == null) return;

  final JobStateAccessor accessor = pd.accessor;
  _prepareEdgeBuilder(workData, accessor);

  BLResult result;
  try {
    result = addStrokedPathEdges(workData, accessor, pd.originFixed, path);
  } on EdgeArenaExhausted {
    result = _edgesExhausted(workData);
  }
  if (result == BLResultCode.kSuccess) _assignEdges(workData, job);
}

// bl::RasterEngine - Job Processor - Text Jobs
// ============================================

/// The fonts of text jobs in a worker (the port's addition, see
/// renderjob.dart): the user thread uses the `BLFont` objects the batch
/// retains ([JobProcData.fontHandles]); a worker isolate rebuilds them
/// from the native font records - the face from the native copy of the font
/// data (cached by the face's unique id, which is never reused), the font
/// from the face, the size and the feature and variation settings (cached
/// per record and batch).
final class TextJobFonts {
  static const int kMaxCachedFaces = 32;

  final Map<int, BLFontFace> _faces = <int, BLFontFace>{};
  final Map<int, BLFont> _fonts = <int, BLFont>{};

  /// Forgets the fonts of the previous batch (records are batch memory).
  void resetBatch() {
    if (_fonts.isEmpty) return;
    for (final BLFont f in _fonts.values) {
      f.reset();
    }
    _fonts.clear();
  }

  /// The font of the record at [rec].
  BLFont fontOf(int rec) {
    final BLFont? cached = _fonts[rec];
    if (cached != null) return cached;

    final int uniqueId = NativeMem.u64(rec + TextFontLayout.kFaceUniqueId);
    BLFontFace? face = _faces[uniqueId];
    if (face == null) {
      if (_faces.length >= kMaxCachedFaces) {
        for (final BLFontFace f in _faces.values) {
          f.reset();
        }
        _faces.clear();
      }
      final BLFontData data = BLFontData();
      data.createFromData(NativeMemory.view(
          NativeMem.u64(rec + TextFontLayout.kData),
          NativeMem.u64(rec + TextFontLayout.kDataSize)));
      face = BLFontFace();
      face.createFromData(data, NativeMem.u32(rec + TextFontLayout.kFaceIndex));
      data.reset();
      _faces[uniqueId] = face;
    }

    final int featureCount = NativeMem.u32(rec + TextFontLayout.kFeatureCount);
    final int variationCount =
        NativeMem.u32(rec + TextFontLayout.kVariationCount);
    BLFontFeatureSettings? fs;
    BLFontVariationSettings? vs;
    int p = rec + TextFontLayout.kItems;
    if (featureCount != 0) {
      fs = BLFontFeatureSettings();
      for (int i = 0; i < featureCount; i++) {
        fs.setValue(NativeMem.u32(p), NativeMem.u32(p + 4));
        p += 8;
      }
    }
    if (variationCount != 0) {
      vs = BLFontVariationSettings();
      for (int i = 0; i < variationCount; i++) {
        vs.setValue(NativeMem.u64(p), NativeMem.f64(p + 8));
        p += 16;
      }
    }
    final BLFont font = BLFont();
    font.createFromFace(
        face, NativeMem.f64(rec + TextFontLayout.kSize), fs, vs);
    _fonts[rec] = font;
    return font;
  }
}

BLFont _textJobFont(JobProcData pd, int job) {
  final int rec = NativeMem.u64(job + RenderJobLayout.kTextFont);
  final List<BLFont>? handles = pd.fontHandles;
  if (handles != null) {
    return handles[NativeMem.u32(rec + TextFontLayout.kHandle)];
  }
  return pd.fonts.fontOf(rec);
}

/// The glyph run of a job with a glyph run payload (views of the batch
/// memory).
BLGlyphRun _jobGlyphRun(JobProcData pd, int job) {
  final BLGlyphRun run = pd.glyphRun..reset();
  final int size = NativeMem.u64(job + RenderJobLayout.kGlyphRunSize);
  run.size = size;
  run.placementType =
      NativeMem.u8(job + RenderJobLayout.kGlyphRunPlacementType);
  run.flags = NativeMem.u32(job + RenderJobLayout.kGlyphRunFlags);
  if (size == 0) return run;
  run.setGlyphData(Pointer<Uint32>.fromAddress(
          NativeMem.u64(job + RenderJobLayout.kGlyphRunGlyphData))
      .asTypedList(size));
  final int placement =
      NativeMem.u64(job + RenderJobLayout.kGlyphRunPlacementData);
  switch (NativeMem.u8(job + RenderJobLayout.kGlyphRunReserved)) {
    case RenderJobPlacementKind.kInt32:
      run.setPlacementData(
          Pointer<Int32>.fromAddress(placement).asTypedList(size * 4));
    case RenderJobPlacementKind.kFloat64:
      run.setPlacementData(
          Pointer<Double>.fromAddress(placement).asTypedList(size * 2));
  }
  return run;
}

/// `process_fill_text_job()` and `process_stroke_text_job()`.
void _processTextJob(WorkData workData, JobProcData pd, int job, bool stroke) {
  BLResult result = BLResultCode.kSuccess;
  final int dataType = NativeMem.u8(job + RenderJobLayout.kPayloadType);

  final BLFont font = _textJobFont(pd, job);
  final BLGlyphRun glyphRun;

  if (dataType != RenderJobTextData.kGlyphRun) {
    // `kTextDataGlyphBuffer` jobs are not created by the port.
    final BLGlyphBuffer glyphBuffer = workData.glyphBuffer;
    final int size = NativeMem.u64(job + RenderJobLayout.kTextSize);
    final int bytes = size << textByteSizeShiftByEncoding[dataType];
    // A plain view (`NativeMemory.view()` would also record its address in
    // an `Expando`, an allocation per job).
    glyphBuffer.setText(
        Pointer<Uint8>.fromAddress(
                NativeMem.u64(job + RenderJobLayout.kTextData))
            .asTypedList(bytes),
        0,
        size,
        dataType);

    result = font.shape(glyphBuffer);
    glyphRun = glyphBuffer.glyphRun;
  } else {
    glyphRun = _jobGlyphRun(pd, job);
  }

  if (result == BLResultCode.kSuccess) {
    final JobStateAccessor accessor = pd.accessor;
    _prepareEdgeBuilder(workData, accessor);

    try {
      result = stroke
          ? addStrokedGlyphRunEdges(
              workData, accessor, pd.originFixed, font, glyphRun)
          : addFilledGlyphRunEdges(
              workData, accessor, pd.originFixed, font, glyphRun);
    } on EdgeArenaExhausted {
      result = _edgesExhausted(workData);
    }
    if (result == BLResultCode.kSuccess) _assignEdges(workData, job);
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
    case RenderJobType.kFillText:
      _processTextJob(workData, pd, job, false);
    case RenderJobType.kStrokeGeometry:
      _processStrokeGeometryJob(workData, pd, job);
    case RenderJobType.kStrokeText:
      _processTextJob(workData, pd, job, true);
    default:
      throw StateError('not reached');
  }
}
