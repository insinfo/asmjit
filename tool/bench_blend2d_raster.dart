// Throughput of the Dart port of the analytic rasterization engine
// (lib/src/blend2d/raster: EdgeBuilder + fillAnalytic() + the reference
// coverage mask) on the workloads of
// tool/upstream_blend2d_raster/raster_bench.cpp, to compare with upstream on
// the same machine. Run from the repository root:
//
//   dart run tool/bench_blend2d_raster.dart
//
// (or compiled: dart compile exe tool/bench_blend2d_raster.dart).
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/path.dart';
import 'package:asmjit/src/blend2d/core/pathstroke.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/image.dart' show BLImageData;
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart'
    show ContextData, DispatchData, FetchData, FillData;
import 'package:asmjit/src/blend2d/pipeline/reference/analyticmaskfill.dart';
import 'package:asmjit/src/blend2d/raster/rendercommandprocsync.dart';
import 'package:asmjit/src/blend2d/raster/rastercontextops.dart';

/// The LCG of raster_bench.cpp.
final class _Lcg {
  int s;
  _Lcg(this.s);

  double next() {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    return (s >>> 8) / 16777216.0;
  }
}

final class _Bench {
  final int w, h;
  final int bh = 64;
  final WorkData workData = WorkData();
  final Uint8List mask;
  late final AnalyticMaskFill maskFill = AnalyticMaskFill(mask, w);
  final BLMatrix2D m = BLMatrix2D.makeScaling(256.0);
  late final DispatchData _dispatch = DispatchData()
    ..init((ContextData c, FillData fd, FetchData f) => maskFill.fillFunc(fd));
  final FetchData _fetch = FetchData();

  _Bench(this.w, this.h) : mask = Uint8List(w * h) {
    workData.initContextData(BLImageData()..size.reset(w, h), BLPointI());
    workData.initBandData(bh, (h + bh - 1) ~/ bh);
    workData.ensureZeroBuffer();
    workData.edgeBuilder.setClipBox(BLBox(0, 0, w * 256.0, h * 256.0));
    const t = 0.2 * 256.0;
    workData.edgeBuilder.setFlattenToleranceSq(t * t);
  }

  void fill(bool doFill) {
    final es = workData.edgeStorage;
    if (!doFill) {
      // Drop the edges (like fillAnalytic() does) without rasterizing.
      es.clear();
      workData.workZone.clear();
      return;
    }
    if (es.isEmpty || es.boundingBox.y0 >= es.boundingBox.y1) return;
    fillAnalytic(workData, _dispatch, 255, es, BLFillRule.kNonZero, _fetch);
    // Sync mode never resets the bounding box; keep runs independent.
    es.resetBoundingBox();
  }
}

void _makePoly(_Lcg r, int n, double w, double h, Float64List out) {
  for (var i = 0; i < n; i++) {
    out[i * 2] = r.next() * w;
    out[i * 2 + 1] = r.next() * h;
  }
}

void _makeCircles(_Lcg r, int n, double w, double h, BLPath p) {
  p.clear();
  for (var i = 0; i < n; i++) {
    final cx = r.next() * w;
    final cy = r.next() * h;
    final rr = 4.0 + r.next() * 76.0;
    p.addCircle(BLCircle(cx, cy, rr));
  }
}

void _makeGlyphs(_Lcg r, int n, double w, double h, BLPath p) {
  p.clear();
  for (var i = 0; i < n; i++) {
    final x = r.next() * (w - 8.0);
    final y = r.next() * (h - 8.0);
    p.moveTo(x, y + 8.0);
    p.quadTo(x + 1.0, y, x + 4.0, y + 0.5);
    p.quadTo(x + 8.0, y + 1.0, x + 7.0, y + 8.0);
    p.lineTo(x + 5.5, y + 8.0);
    p.quadTo(x + 5.0, y + 2.5, x + 3.5, y + 2.5);
    p.quadTo(x + 2.0, y + 2.5, x + 1.5, y + 8.0);
    p.close();
  }
}

void _run(String name, int iterations, int w, int h, int kind) {
  // Passes: edges only, edges + rasterization + coverage mask; the best of
  // 5 runs (the machine may be busy).
  for (var pass = 0; pass < 2; pass++) {
    final doFill = pass == 1;
    var best = 1 << 62;
    late _Bench b;
    for (var run = 0; run < 5; run++) {
      b = _Bench(w, h);
      final r = _Lcg(0x12345678);
      final pts = Float64List(5000 * 2);
      final path = BLPath();
      final a = BLPath(), bp = BLPath(), c = BLPath();
      final so = BLStrokeOptions()..width = 3.0;
      final approx = BLApproximationOptions();
      final sink =
          StrokeSink(b.workData.edgeBuilder, b.m, BLTransformType.kScale);
      final sw = Stopwatch()..start();
      for (var it = 0; it < iterations; it++) {
        int res;
        switch (kind) {
          case 0:
            _makePoly(r, 32, w.toDouble(), h.toDouble(), pts);
            res = addFilledPolygonEdges(
                b.workData, pts, 0, 32, b.m, BLTransformType.kScale);
          case 1:
            _makeCircles(r, 20, w.toDouble(), h.toDouble(), path);
            res = addFilledPathEdges(
                b.workData, path.view, b.m, BLTransformType.kScale);
          case 2:
            _makePoly(r, 5000, w.toDouble(), h.toDouble(), pts);
            res = addFilledPolygonEdges(
                b.workData, pts, 0, 5000, b.m, BLTransformType.kScale);
          case 3:
            _makeGlyphs(r, 500, w.toDouble(), h.toDouble(), path);
            res = addFilledPathEdges(
                b.workData, path.view, b.m, BLTransformType.kScale);
          default:
            _makeCircles(r, 10, w.toDouble(), h.toDouble(), path);
            a.clear();
            b.workData.edgeBuilder.begin();
            res = strokePath(
                path.view, so, approx, a, bp, c, strokeGeometrySink, sink);
            if (res == BLResultCode.kSuccess) {
              res = b.workData.edgeBuilder.done();
            }
        }
        if (res != BLResultCode.kSuccess) throw StateError('result $res');
        b.fill(doFill);
      }
      if (sw.elapsedMicroseconds < best) best = sw.elapsedMicroseconds;
    }
    final t = best;
    var sum = 0;
    for (final v in b.mask) {
      sum += v;
    }
    print('${name.padRight(8)} ${(doFill ? 'fill' : 'edges').padRight(5)} '
        '${iterations.toString().padLeft(5)} x ${w}x$h: '
        '${(t / 1e3).toStringAsFixed(2).padLeft(8)} ms '
        '(${(t / iterations).toStringAsFixed(1).padLeft(7)} us/iter) '
        '[mask sum $sum]');
  }
}

void main() {
  for (var round = 0; round < 2; round++) {
    if (round == 1) print('--- warm ---');
    _run('poly32', 4000, 512, 512, 0);
    _run('circles', 1000, 512, 512, 1);
    _run('zigzag', 100, 512, 512, 2);
    _run('glyphs', 400, 512, 512, 3);
    _run('stroke', 1000, 512, 512, 4);
  }
}
