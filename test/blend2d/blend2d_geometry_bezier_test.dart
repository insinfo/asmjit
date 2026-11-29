// The Bezier helpers of blend2d/geometry/bezier_p.h and the root finders of
// blend2d/support/math compared bit-exactly with upstream
// (test/data/blend2d_geometry_bezier.txt, recorded by
// tool/upstream_blend2d_geometry/geometry_dump.cpp `bezier`).
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/geometry/bezier.dart';
import 'package:asmjit/src/blend2d/geometry/math.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';

/// Runs one case, returns the computed values (compared with everything
/// after `=`, as doubles) or throws.
List<double> _run(String kind, Tokens t) {
  final out = <double>[];
  void pt(Float64List b, int i) {
    out.add(b[i * 2]);
    out.add(b[i * 2 + 1]);
  }

  void pts(Float64List b, int first, int count) {
    for (var k = 0; k < count; k++) {
      pt(b, first + k);
    }
  }

  final o = Float64List(64);
  if (kind.startsWith('q') || kind == 'kspline' || kind == 'conic') {
    final q = Float64List.fromList(t.ds(6));
    switch (kind) {
      case 'qcoef':
        final c = QuadCoefficients.of(q, 0);
        out.addAll([c.ax, c.ay, c.bx, c.by, c.cx, c.cy]);
      case 'qdcoef':
        final c = QuadDerivativeCoefficients.of(q, 0);
        out.addAll([c.ax, c.ay, c.bx, c.by]);
      case 'qeval':
        final tt = t.d(), tx = t.d(), ty = t.d();
        quadEvaluate(q, 0, tt, o, 0);
        quadEvaluateXy(q, 0, tx, ty, o, 1);
        quadEvaluatePrecise(q, 0, tt, o, 2);
        quadEvaluatePreciseXy(q, 0, tx, ty, o, 3);
        final c = QuadCoefficients.of(q, 0);
        quadEvaluateCoef(c, tt, o, 4);
        quadEvaluateCoefXy(c, tx, ty, o, 5);
        if (!sameD(o[0], o[8]) || !sameD(o[1], o[9]) || !sameD(o[2], o[10])) {
          throw StateError('evaluate(coef) != evaluate(curve)');
        }
        pts(o, 0, 4);
      case 'qext':
        quadExtremaPoint(q, 0, o, 0);
        pt(o, 0);
      case 'qangle':
        final m = t.d();
        out.add(quadParameterAtAngle(q, 0, m));
        out.add(quadCurvatureMetric(q, 0));
      case 'qcusp':
        final d = t.d();
        final ts = Float64List(2);
        final n = quadOffsetCuspTs(q, 0, d, ts);
        out.add(n.toDouble());
        for (var k = 0; k < n; k++) {
          out.add(ts[k]);
        }
      case 'qsplit':
        final tt = t.d(), t1 = t.d();
        quadSplit(q, 0, o, 0, o, 3);
        quadSplitAt(q, 0, o, 6, o, 9, tt);
        quadSplitBefore(q, 0, o, 12, tt);
        quadSplitAfter(q, 0, o, 15, tt);
        quadSplitBetween(q, 0, o, 18, tt, t1);
        pts(o, 0, 21);
      case 'qsplitts':
        final n = t.n();
        final ts = Float64List.fromList(t.ds(n));
        final end = quadSplitWithTs(q, 0, o, 0, ts, n);
        out.add((end + 1).toDouble());
        pts(o, 0, end + 1);
      case 'qiter':
        final n = t.n();
        final ts = Float64List.fromList(t.ds(n));
        final it = QuadCurveTsIter.of(q, 0, ts, n);
        var cnt = 0;
        do {
          pts(it.part, 0, 3);
          cnt++;
        } while (it.next());
        out.add(cnt.toDouble());
      case 'qsplitopt':
      case 'kspline':
        final opt = t.n();
        final end = kind == 'qsplitopt'
            ? quadSplitWithOptions(opt, q, 0, o, 0)
            : splitConicToSpline(opt, q, 0, o, 0);
        final np = end == 0 ? 0 : end + 1;
        out.add(np.toDouble());
        pts(o, 0, np);
      case 'conic':
        final w = t.d(), tx = t.d(), ty = t.d();
        final k4 = Float64List.fromList(
            [q[0], q[1], q[2], q[3], w, double.nan, q[4], q[5]]);
        final dc = Float64List(6);
        getConicDerivativeCoefficients(k4, 0, dc);
        out.addAll(dc);
        getConicExtremaPoints(k4, 0, o, 0);
        pts(o, 0, 2);
        getProjectivePoints(k4, 0, o, 2);
        pts(o, 2, 6);
        evalConicPrecise(k4, 0, tx, ty, o, 8);
        pt(o, 8);
      default:
        throw StateError('unknown case $kind');
    }
    return out;
  }

  if (kind == 'roots') {
    final a = t.d(), b = t.d(), c = t.d(), d = t.d();
    final tMin = t.d(), tMax = t.d();
    final dst = Float64List(4);
    final n3 = cubicRoots4(dst, 0, a, b, c, d, tMin, tMax);
    out.add(n3.toDouble());
    for (var k = 0; k < n3; k++) {
      out.add(dst[k]);
    }
    final n2 = quadRoots(dst, 0, b, c, d, tMin, tMax);
    out.add(n2.toDouble());
    for (var k = 0; k < n2; k++) {
      out.add(dst[k]);
    }
    simplifiedQuadRoots(dst, 0, b, c, d);
    out.add(dst[0]);
    out.add(dst[1]);
    return out;
  }

  final c = Float64List.fromList(t.ds(8));
  switch (kind) {
    case 'ccoef':
      final k = CubicCoefficients.of(c, 0);
      out.addAll([k.ax, k.ay, k.bx, k.by, k.cx, k.cy, k.dx, k.dy]);
      final dk = CubicDerivativeCoefficients.of(c, 0);
      out.addAll([dk.ax, dk.ay, dk.bx, dk.by, dk.cx, dk.cy]);
      cubicMidPoint(c, 0, o, 0);
      cubicIdentity(c, 0, o, 1);
      cubicStartTangent(c, 0, o, 2);
      cubicEndTangent(c, 0, o, 3);
      pts(o, 0, 4);
    case 'ceval':
      final tt = t.d(), tx = t.d(), ty = t.d();
      cubicEvaluate(c, 0, tt, o, 0);
      cubicEvaluateXy(c, 0, tx, ty, o, 1);
      cubicEvaluatePrecise(c, 0, tt, o, 2);
      cubicEvaluatePreciseXy(c, 0, tx, ty, o, 3);
      cubicDerivativeAt(c, 0, tt, o, 4);
      pts(o, 0, 5);
    case 'cext':
      final f = t.d();
      cubicExtremaPoints(c, 0, o, 0);
      pts(o, 0, 2);
      final tctl = Float64List(2);
      getCubicInflectionParameter(c, 0, tctl);
      out.addAll(tctl);
      out.add(isCubicFlat(c, 0, f) ? 1 : 0);
    case 'csplit':
      final tt = t.d();
      cubicSplit(c, 0, o, 0, o, 4);
      cubicSplitAt(c, 0, o, 8, o, 12, tt);
      cubicSplitBefore(c, 0, o, 16, tt);
      cubicSplitAfter(c, 0, o, 20, tt);
      pts(o, 0, 24);
    case 'cspline':
      final opt = t.n();
      final end = splitCubicToSpline(opt, c, 0, o, 0);
      final np = end == 0 ? 0 : end + 1;
      out.add(np.toDouble());
      pts(o, 0, np);
    case 'c2quads':
      approximateCubicWithTwoQuads(c, 0, o, 0);
      pts(o, 0, 5);
    case 'cquads':
      final tol = t.d();
      final qs = <double>[];
      var calls = 0;
      final r = approximateCubicWithQuads(c, 0, tol, (b, i) {
        if (++calls > 4000) return BLResultCode.kErrorInvalidState;
        for (var k = 0; k < 6; k++) {
          qs.add(b[i * 2 + k]);
        }
        return BLResultCode.kSuccess;
      });
      out.add(r.toDouble());
      out.add((qs.length ~/ 6).toDouble());
      out.addAll(qs);
    default:
      throw StateError('unknown case $kind');
  }
  return out;
}

void main() {
  final lines = readData('blend2d_geometry_bezier.txt');

  test('data', () => expect(lines.length, greaterThan(3000)));

  test('bezier cases match upstream bit-exactly', () {
    final failures = <String>[];
    final kinds = <String, int>{};
    for (final line in lines) {
      final part = casePart(line);
      final eq = part.indexOf(' = ');
      final t = Tokens(part.substring(0, eq));
      final expected = part.substring(eq + 3).split(' ');
      final replay = LibmReplay.ofLine(line);
      final kind = t.s();
      kinds[kind] = (kinds[kind] ?? 0) + 1;
      String? err;
      try {
        final got = withLibm(replay, () => _run(kind, t));
        if (got.length != expected.length) {
          err = 'got ${got.length} values, expected ${expected.length}';
        }
        for (var k = 0; k < got.length && err == null; k++) {
          final e = expected[k];
          // Counts and flags are decimal, values are 16 hex digits.
          final ev = e.length == 16 ? hd(e) : double.parse(e);
          if (!sameD(got[k], ev)) err = 'value[$k] ${got[k]} != $ev';
        }
      } catch (e) {
        err = 'threw $e';
      }
      if (replay.missing.isNotEmpty) {
        err ??= 'libm not recorded: ${replay.missing}';
      }
      if (err != null) failures.add('$err\n  $line');
    }
    expect(failures, isEmpty,
        reason: '${failures.length} of ${lines.length} cases differ, first:\n'
            '${failures.take(5).join('\n')}');
    expect(kinds.length, 20, reason: '$kinds');
  });

  test('cubicRoots / quadRoots basics', () {
    final dst = Float64List(4);
    // (x - 1)(x - 2)(x - 3)
    blLibmOverride = null;
    final n = cubicRoots4(dst, 0, 1, -6, 11, -6, 0, 10);
    expect(n, 3);
    expect(dst[0], closeTo(1, 1e-9));
    expect(dst[1], closeTo(2, 1e-9));
    expect(dst[2], closeTo(3, 1e-9));
    expect(quadRoots(dst, 0, 1, -3, 2, 0, 10), 2);
    expect(dst.sublist(0, 2), [1.0, 2.0]);
  });
}
