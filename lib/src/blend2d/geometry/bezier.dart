// Port of blend2d/geometry/bezier_p.h: quadratic, cubic and conic Bezier
// curve operations (evaluation, splitting, extrema, inflections, cusps and
// the cubic -> quad approximation used by the stroker).
//
// Representation: upstream passes curves as `Quad<const BLPoint*>` (a
// pointer to 3 consecutive vertices) and returns `BLPoint`s by value. Here a
// curve is a `Float64List` of interleaved coordinates plus the index of its
// first *point* (`c[2 * ci]` is `curve[0].x`); results are written to an
// output buffer the same way, so the hot paths never allocate. All the
// arithmetic is per component exactly like upstream's `BLPoint` operators
// (same operations, same order, never fused), so results are bit-exact.
//
// Aliasing: every function reads all of its input vertices before writing
// any output, which matches upstream for all the overlapping uses upstream
// makes (e.g. `split(cubic + 3, cubic, cubic + 3)` in
// `approximate_cubic_with_quads()`).
import 'dart:typed_data';

import '../core/result.dart';
import '../support/math.dart';

// Quadratic Bezier Curve Operations
// =================================
//
// Quad Coefficients:
//
//   A =    p0 + 2*p1 + p2
//   B = -2*p0 + 2*p1
//   C =    p0
//
// Quad Evaluation at `t`:
//
//   V = A*t^2 + B*t + C => t(A*t + B) + C => FMA(FMA(A, t, B), t, C)

/// Coefficients of a quadratic curve that can be used to evaluate quad curve
/// at `t` (`QuadCoefficients`).
final class QuadCoefficients {
  double ax = 0.0, ay = 0.0;
  double bx = 0.0, by = 0.0;
  double cx = 0.0, cy = 0.0;

  QuadCoefficients();

  /// `coefficients_of(QuadRef curve)`.
  QuadCoefficients.of(Float64List c, int ci) {
    init(c, ci);
  }

  /// `coefficients_of(QuadRef curve)` into this object.
  @pragma('vm:prefer-inline')
  void init(Float64List c, int ci) {
    final i = ci * 2;
    final x0 = c[i], y0 = c[i + 1];
    final x1 = c[i + 2], y1 = c[i + 3];
    final x2 = c[i + 4], y2 = c[i + 5];
    final v1x = x1 - x0, v1y = y1 - y0;
    final v2x = x2 - x1, v2y = y2 - y1;
    ax = v2x - v1x;
    ay = v2y - v1y;
    bx = v1x + v1x;
    by = v1y + v1y;
    cx = x0;
    cy = y0;
  }

  /// `evaluate(const QuadCoefficients& coef, double t)` - x component.
  @pragma('vm:prefer-inline')
  double evaluateX(double t) => (ax * t + bx) * t + cx;

  /// `evaluate(const QuadCoefficients& coef, double t)` - y component.
  @pragma('vm:prefer-inline')
  double evaluateY(double t) => (ay * t + by) * t + cy;
}

/// Derivative coefficients of a quadratic curve
/// (`QuadDerivativeCoefficients`).
final class QuadDerivativeCoefficients {
  double ax = 0.0, ay = 0.0;
  double bx = 0.0, by = 0.0;

  QuadDerivativeCoefficients();

  /// `derivative_coefficients_of(QuadRef curve)`.
  QuadDerivativeCoefficients.of(Float64List c, int ci) {
    init(c, ci);
  }

  @pragma('vm:prefer-inline')
  void init(Float64List c, int ci) {
    final i = ci * 2;
    final x0 = c[i], y0 = c[i + 1];
    final x1 = c[i + 2], y1 = c[i + 3];
    final x2 = c[i + 4], y2 = c[i + 5];
    final v1x = x1 - x0, v1y = y1 - y0;
    final v2x = x2 - x1, v2y = y2 - y1;
    ax = 2.0 * v2x - 2.0 * v1x;
    ay = 2.0 * v2y - 2.0 * v1y;
    bx = 2.0 * v1x;
    by = 2.0 * v1y;
  }
}

/// Static options that can be used to split a quad curve
/// (`QuadSplitOptions`).
abstract final class QuadSplitOptions {
  static const int kNone = 0x0;

  /// Split at X extrema.
  static const int kExtremaX = 0x1;

  /// Split at Y extrema.
  static const int kExtremaY = 0x2;

  /// Split at X and Y extrema - combines `kExtremaX` and `kExtremaY`.
  static const int kExtremaXY = kExtremaX | kExtremaY;
}

/// `evaluate(const QuadCoefficients& coef, double t)`.
void quadEvaluateCoef(
    QuadCoefficients coef, double t, Float64List out, int oi) {
  out[oi * 2] = (coef.ax * t + coef.bx) * t + coef.cx;
  out[oi * 2 + 1] = (coef.ay * t + coef.by) * t + coef.cy;
}

/// `evaluate(const QuadCoefficients& coef, const BLPoint& t)`.
void quadEvaluateCoefXy(
    QuadCoefficients coef, double tx, double ty, Float64List out, int oi) {
  out[oi * 2] = (coef.ax * tx + coef.bx) * tx + coef.cx;
  out[oi * 2 + 1] = (coef.ay * ty + coef.by) * ty + coef.cy;
}

/// `evaluate(QuadRef curve, double t)`.
void quadEvaluate(Float64List c, int ci, double t, Float64List out, int oi) {
  quadEvaluateXy(c, ci, t, t, out, oi);
}

/// `evaluate(QuadRef curve, const BLPoint& t)`.
void quadEvaluateXy(
    Float64List c, int ci, double tx, double ty, Float64List out, int oi) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final v1x = x1 - x0, v1y = y1 - y0;
  final v2x = x2 - x1, v2y = y2 - y1;
  final ax = v2x - v1x, ay = v2y - v1y;
  final bx = v1x + v1x, by = v1y + v1y;
  out[oi * 2] = (ax * tx + bx) * tx + x0;
  out[oi * 2 + 1] = (ay * ty + by) * ty + y0;
}

/// `evaluate_precise(QuadRef curve, double t)`.
void quadEvaluatePrecise(
    Float64List c, int ci, double t, Float64List out, int oi) {
  quadEvaluatePreciseXy(c, ci, t, t, out, oi);
}

/// `evaluate_precise(QuadRef curve, const BLPoint& t)`:
/// `lerp(lerp(p0, p1, t), lerp(p1, p2, t), t)`.
void quadEvaluatePreciseXy(
    Float64List c, int ci, double tx, double ty, Float64List out, int oi) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  out[oi * 2] = lerp(lerp(x0, x1, tx), lerp(x1, x2, tx), tx);
  out[oi * 2 + 1] = lerp(lerp(y0, y1, ty), lerp(y1, y2, ty), ty);
}

/// `quad_extrema_point(QuadRef curve)`.
void quadExtremaPoint(Float64List c, int ci, Float64List out, int oi) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final v0x = x0 - x1, v0y = y0 - y1;
  final tx = blClamp(v0x / (v0x - x1 + x2), 0.0, 1.0);
  final ty = blClamp(v0y / (v0y - y1 + y2), 0.0, 1.0);
  out[oi * 2] = lerp(lerp(x0, x1, tx), lerp(x1, x2, tx), tx);
  out[oi * 2 + 1] = lerp(lerp(y0, y1, ty), lerp(y1, y2, ty), ty);
}

/// `quad_parameter_at_angle(QuadRef curve, double m)`.
double quadParameterAtAngle(Float64List c, int ci, double m) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final v1x = x1 - x0, v1y = y1 - y0;
  final v2x = x2 - x1, v2y = y2 - y1;
  final ax = 2.0 * v2x - 2.0 * v1x, ay = 2.0 * v2y - 2.0 * v1y;
  final bx = 2.0 * v1x, by = 2.0 * v1y;

  final aob = ax * bx + ay * by;
  final axb = ax * by - ay * bx;

  if (aob == 0.0) return 1.0;

  // m * (bx * bx + by * by) / (|ax * by - ay * bx| - m * (ax * bx + ay * by));
  return m * (bx * bx + by * by) / (blAbs(axb) - m * aob);
}

/// `quad_curvature_metric(QuadRef curve)`:
/// `cross(curve[2] - curve[1], curve[1] - curve[0])`.
double quadCurvatureMetric(Float64List c, int ci) {
  final i = ci * 2;
  final ax = c[i + 4] - c[i + 2], ay = c[i + 5] - c[i + 3];
  final bx = c[i + 2] - c[i], by = c[i + 3] - c[i + 1];
  return ax * by - ay * bx;
}

/// `quad_offset_cusp_ts(QuadRef curve, double d, double t_out[2])`.
///
/// NOTE: Like upstream, it always writes `tOut[0]` and `tOut[n]`.
int quadOffsetCuspTs(Float64List c, int ci, double d, Float64List tOut) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final v1x = x1 - x0, v1y = y1 - y0;
  final v2x = x2 - x1, v2y = y2 - y1;
  final ax = 2.0 * v2x - 2.0 * v1x, ay = 2.0 * v2y - 2.0 * v1y;
  final bx = 2.0 * v1x, by = 2.0 * v1y;

  final bxa = bx * ay - by * ax;
  final boa = bx * ax + by * ay;

  if (bxa == 0.0) return 0;

  final alen2 = ax * ax + ay * ay;
  final blen2 = bx * bx + by * by;

  final fac = -1.0 / alen2;
  final sqrt_ = blSqrt(boa * boa - alen2 * (blen2 - blCbrt(d * d * bxa * bxa)));

  var t0 = fac * (boa + sqrt_);
  final t1 = fac * (boa - sqrt_);

  // We are only interested in (0, 1) range.
  t0 = blMax(t0, 0.0);

  final n = (t0 > 0.0 && t0 < 1.0) ? 1 : 0;
  tOut[0] = t0;
  tOut[n] = t1;
  return n + ((t1 > t0 && t1 < 1.0) ? 1 : 0);
}

/// `split(QuadRef curve, QuadRefMut a_out, QuadRefMut b_out)` (at 0.5).
void quadSplit(
    Float64List c, int ci, Float64List a, int ai, Float64List b, int bi) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];

  final p01x = lerpHalf(x0, x1), p01y = lerpHalf(y0, y1);
  final p12x = lerpHalf(x1, x2), p12y = lerpHalf(y1, y2);
  final pmx = lerpHalf(p01x, p12x), pmy = lerpHalf(p01y, p12y);

  _set3(a, ai, x0, y0, p01x, p01y, pmx, pmy);
  _set3(b, bi, pmx, pmy, p12x, p12y, x2, y2);
}

/// `split(QuadRef curve, QuadRefMut a_out, QuadRefMut b_out, double t)`.
void quadSplitAt(Float64List c, int ci, Float64List a, int ai, Float64List b,
    int bi, double t) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];

  final p01x = lerp(x0, x1, t), p01y = lerp(y0, y1, t);
  final p12x = lerp(x1, x2, t), p12y = lerp(y1, y2, t);
  final pmx = lerp(p01x, p12x, t), pmy = lerp(p01y, p12y, t);

  _set3(a, ai, x0, y0, p01x, p01y, pmx, pmy);
  _set3(b, bi, pmx, pmy, p12x, p12y, x2, y2);
}

/// `split_before(QuadRef curve, QuadRefMut out, double t)`.
void quadSplitBefore(Float64List c, int ci, Float64List out, int oi, double t) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];

  final p01x = lerp(x0, x1, t), p01y = lerp(y0, y1, t);
  final p12x = lerp(x1, x2, t), p12y = lerp(y1, y2, t);

  _set3(out, oi, x0, y0, p01x, p01y, lerp(p01x, p12x, t), lerp(p01y, p12y, t));
}

/// `split_after(QuadRef curve, QuadRefMut out, double t)`.
void quadSplitAfter(Float64List c, int ci, Float64List out, int oi, double t) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];

  final p01x = lerp(x0, x1, t), p01y = lerp(y0, y1, t);
  final p12x = lerp(x1, x2, t), p12y = lerp(y1, y2, t);

  _set3(out, oi, lerp(p01x, p12x, t), lerp(p01y, p12y, t), p12x, p12y, x2, y2);
}

/// `split_between(QuadRef curve, QuadRefMut out, double t0, double t1)`.
void quadSplitBetween(
    Float64List c, int ci, Float64List out, int oi, double t0, double t1) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];

  final t0p01x = lerp(x0, x1, t0), t0p01y = lerp(y0, y1, t0);
  final t0p12x = lerp(x1, x2, t0), t0p12y = lerp(y1, y2, t0);
  final t1p01x = lerp(x0, x1, t1), t1p01y = lerp(y0, y1, t1);
  final t1p12x = lerp(x1, x2, t1), t1p12y = lerp(y1, y2, t1);

  _set3(
      out,
      oi,
      lerp(t0p01x, t0p12x, t0),
      lerp(t0p01y, t0p12y, t0),
      lerp(t0p01x, t0p12x, t1),
      lerp(t0p01y, t0p12y, t1),
      lerp(t1p01x, t1p12x, t1),
      lerp(t1p01y, t1p12y, t1));
}

/// `split_with_ts(QuadRef curve, BLPoint* out, Span<const double> ts)`:
/// splits the curve into a quad spline at `ts[0 .. tsCount - 1]` (all in
/// `(0, 1]`, the last should be `1.0`), writes it to `out[oi...]` (the
/// start point and 2 points per quad) and returns the point index of the
/// last written point (upstream's returned `out` pointer).
int quadSplitWithTs(Float64List c, int ci, Float64List out, int oi,
    Float64List ts, int tsCount) {
  final i0 = ci * 2;
  final x0 = c[i0], y0 = c[i0 + 1];
  final x1 = c[i0 + 2], y1 = c[i0 + 3];
  final x2 = c[i0 + 4], y2 = c[i0 + 5];

  var i = 0;
  var tCut = 0.0;

  out[oi * 2] = x0;
  out[oi * 2 + 1] = y0;
  final lastX = x2, lastY = y2;

  final v1x = x1 - x0, v1y = y1 - y0;
  final v2x = x2 - x1, v2y = y2 - y1;
  final ax = v2x - v1x, ay = v2y - v1y;
  final bx = v1x + v1x, by = v1y + v1y;
  final cx = x0, cy = y0;

  do {
    final tVal = ts[i];
    assert(tVal > 0.0);
    assert(tVal <= 1.0);

    final dt = (tVal - tCut) * 0.5;

    // Derivative: 2a*t + b.
    final cpx = (ax * (tVal * 2.0) + bx) * dt;
    final cpy = (ay * (tVal * 2.0) + by) * dt;
    var tpx = (ax * tVal + bx) * tVal + cx;
    var tpy = (ay * tVal + by) * tVal + cy;

    // The last point must be exact.
    if (++i == tsCount) {
      tpx = lastX;
      tpy = lastY;
    }

    final o = oi * 2;
    out[o + 2] = tpx - cpx;
    out[o + 3] = tpy - cpy;
    out[o + 4] = tpx;
    out[o + 5] = tpy;
    oi += 2;

    tCut = tVal;
  } while (i != tsCount);

  return oi;
}

final Float64List _quadSplitTs = Float64List(4);

/// `split_with_options<Opt>(QuadRef curve, BLPoint* out)`: splits the curve
/// at its X and/or Y extrema (see [QuadSplitOptions]). Returns the point
/// index after... more precisely the index of the last written point, or
/// [oi] when the curve doesn't need to be split (nothing is written then).
int quadSplitWithOptions(
    int opt, Float64List c, int ci, Float64List out, int oi) {
  assert(opt != 0, 'Split options cannot be empty');

  // 2 extrema and 1 terminating `1.0` value.
  final ts = _quadSplitTs;
  var tsSize = 0;

  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];

  // Find extrema.
  if ((opt & QuadSplitOptions.kExtremaXY) == QuadSplitOptions.kExtremaXY) {
    final extremaX = (x0 - x1) / (x0 - x1 * 2.0 + x2);
    final extremaY = (y0 - y1) / (y0 - y1 * 2.0 + y2);
    final extremaT0 = blMin(extremaX, extremaY);
    final extremaT1 = blMax(extremaX, extremaY);

    ts[tsSize] = extremaT0;
    tsSize += (extremaT0 > 0.0 && extremaT0 < 1.0) ? 1 : 0;
    ts[tsSize] = extremaT1;
    tsSize += (extremaT1 > blMax(extremaT0, 0.0) && extremaT1 < 1.0) ? 1 : 0;
  } else if ((opt & QuadSplitOptions.kExtremaX) != 0) {
    final extremaTx = (x0 - x1) / (x0 - x1 * 2.0 + x2);
    ts[tsSize] = extremaTx;
    tsSize += (extremaTx > 0.0 && extremaTx < 1.0) ? 1 : 0;
  } else if ((opt & QuadSplitOptions.kExtremaY) != 0) {
    final extremaTy = (y0 - y1) / (y0 - y1 * 2.0 + y2);
    ts[tsSize] = extremaTy;
    tsSize += (extremaTy > 0.0 && extremaTy < 1.0) ? 1 : 0;
  }

  // Split the curve into a spline, if necessary.
  if (tsSize != 0) {
    // The last T we want is `1.0`.
    ts[tsSize++] = 1.0;
    oi = quadSplitWithTs(c, ci, out, oi, ts, tsSize);
  }

  return oi;
}

/// `QuadCurveTsIter`: iterates the parts of a quad split at the given Ts
/// ([part] holds the current part as 3 points).
final class QuadCurveTsIter {
  late Float64List _ts;
  int _tsIndex = 0;
  int _tsEnd = 0;

  final Float64List input = Float64List(6);
  final Float64List part = Float64List(6);
  double pTmp01x = 0.0, pTmp01y = 0.0;
  double pTmp12x = 0.0, pTmp12y = 0.0;

  QuadCurveTsIter();

  /// `QuadCurveTsIter(QuadRef curve, Span<const double> ts_arr)`.
  QuadCurveTsIter.of(Float64List c, int ci, Float64List ts, int tsCount) {
    reset(c, ci, ts, tsCount);
  }

  /// `reset(QuadRef curve, Span<const double> ts_arr)`.
  void reset(Float64List c, int ci, Float64List ts, int tsCount) {
    // There must be always at least one T.
    assert(tsCount > 0);

    final i = ci * 2;
    final inp = input;
    for (var k = 0; k < 6; k++) {
      inp[k] = c[i + k];
    }
    _ts = ts;
    _tsIndex = 0;
    _tsEnd = tsCount;

    // The first iterated curve is the same as if we split left side at `t`.
    // This behaves identically to `split_quad_before()`, however, we keep
    // `p_tmp_01` and `p_tmp_12` for reuse in `next()` to make the iteration
    // faster.
    final t = ts[_tsIndex++];
    pTmp01x = lerp(inp[0], inp[2], t);
    pTmp01y = lerp(inp[1], inp[3], t);
    pTmp12x = lerp(inp[2], inp[4], t);
    pTmp12y = lerp(inp[3], inp[5], t);
    _set3(part, 0, inp[0], inp[1], pTmp01x, pTmp01y, lerp(pTmp01x, pTmp12x, t),
        lerp(pTmp01y, pTmp12y, t));
  }

  /// `next()`.
  bool next() {
    if (_tsIndex >= _tsEnd) return false;

    final t = _ts[_tsIndex++];
    final p = part;
    final inp = input;
    p[0] = p[4];
    p[1] = p[5];
    p[2] = lerp(pTmp01x, pTmp12x, t);
    p[3] = lerp(pTmp01y, pTmp12y, t);

    pTmp01x = lerp(inp[0], inp[2], t);
    pTmp01y = lerp(inp[1], inp[3], t);
    pTmp12x = lerp(inp[2], inp[4], t);
    pTmp12y = lerp(inp[3], inp[5], t);
    p[4] = lerp(pTmp01x, pTmp12x, t);
    p[5] = lerp(pTmp01y, pTmp12y, t);
    return true;
  }
}

// Cubic Bezier Curve Operations
// =============================
//
// Cubic Coefficients:
//
//   A =   -p0 + 3*p1 - 3*p2 + p3 => 3*(p1 - p2) + p3 - p0
//   B =  3*p0 - 6*p1 + 3*p2      => 3*(p0 - 2*p2 + p3)
//   C = -3*p0 + 3*p1             => 3*(p1 - p0)
//   D =    p0                    => p0
//
// Cubic Evaluation at `t`:
//
//   V = At^3 + Bt^2 + Ct + D     => t(t(At + B) + C) + D
//                                => FMA(FMA(FMA(A, t, B), t, C), t, D)

/// Coefficients of a cubic curve that can be used to evaluate it at `t`
/// (`CubicCoefficients`).
final class CubicCoefficients {
  double ax = 0.0, ay = 0.0;
  double bx = 0.0, by = 0.0;
  double cx = 0.0, cy = 0.0;
  double dx = 0.0, dy = 0.0;

  CubicCoefficients();

  /// `coefficients_of(CubicRef curve)`.
  CubicCoefficients.of(Float64List c, int ci) {
    init(c, ci);
  }

  @pragma('vm:prefer-inline')
  void init(Float64List c, int ci) {
    final i = ci * 2;
    final x0 = c[i], y0 = c[i + 1];
    final x1 = c[i + 2], y1 = c[i + 3];
    final x2 = c[i + 4], y2 = c[i + 5];
    final x3 = c[i + 6], y3 = c[i + 7];
    final v1x = x1 - x0, v1y = y1 - y0;
    final v2x = x2 - x1, v2y = y2 - y1;
    final v3x = x3 - x2, v3y = y3 - y2;
    ax = v3x - v2x - v2x + v1x;
    ay = v3y - v2y - v2y + v1y;
    bx = 3.0 * (v2x - v1x);
    by = 3.0 * (v2y - v1y);
    cx = 3.0 * v1x;
    cy = 3.0 * v1y;
    dx = x0;
    dy = y0;
  }

  /// `evaluate(const CubicCoefficients& coef, double t)` - x component.
  @pragma('vm:prefer-inline')
  double evaluateX(double t) => ((ax * t + bx) * t + cx) * t + dx;

  /// `evaluate(const CubicCoefficients& coef, double t)` - y component.
  @pragma('vm:prefer-inline')
  double evaluateY(double t) => ((ay * t + by) * t + cy) * t + dy;
}

/// Derivative coefficients of a cubic curve
/// (`CubicDerivativeCoefficients`).
final class CubicDerivativeCoefficients {
  double ax = 0.0, ay = 0.0;
  double bx = 0.0, by = 0.0;
  double cx = 0.0, cy = 0.0;

  CubicDerivativeCoefficients();

  /// `derivative_coefficients_of(CubicRef curve)`.
  CubicDerivativeCoefficients.of(Float64List c, int ci) {
    init(c, ci);
  }

  @pragma('vm:prefer-inline')
  void init(Float64List c, int ci) {
    final i = ci * 2;
    final x0 = c[i], y0 = c[i + 1];
    final x1 = c[i + 2], y1 = c[i + 3];
    final x2 = c[i + 4], y2 = c[i + 5];
    final x3 = c[i + 6], y3 = c[i + 7];
    final v1x = x1 - x0, v1y = y1 - y0;
    final v2x = x2 - x1, v2y = y2 - y1;
    final v3x = x3 - x2, v3y = y3 - y2;
    ax = 3.0 * (v3x - v2x - v2x + v1x);
    ay = 3.0 * (v3y - v2y - v2y + v1y);
    bx = 6.0 * (v2x - v1x);
    by = 6.0 * (v2y - v1y);
    cx = 3.0 * v1x;
    cy = 3.0 * v1y;
  }
}

/// `evaluate(const CubicCoefficients& coef, double t)`.
void cubicEvaluateCoef(
    CubicCoefficients coef, double t, Float64List out, int oi) {
  out[oi * 2] = ((coef.ax * t + coef.bx) * t + coef.cx) * t + coef.dx;
  out[oi * 2 + 1] = ((coef.ay * t + coef.by) * t + coef.cy) * t + coef.dy;
}

/// `evaluate(const CubicCoefficients& coef, const BLPoint& t)`.
void cubicEvaluateCoefXy(
    CubicCoefficients coef, double tx, double ty, Float64List out, int oi) {
  out[oi * 2] = ((coef.ax * tx + coef.bx) * tx + coef.cx) * tx + coef.dx;
  out[oi * 2 + 1] = ((coef.ay * ty + coef.by) * ty + coef.cy) * ty + coef.dy;
}

final CubicCoefficients _cubicCoef = CubicCoefficients();
final CubicDerivativeCoefficients _cubicDerivCoef =
    CubicDerivativeCoefficients();

/// `evaluate(CubicRef curve, double t)`.
void cubicEvaluate(Float64List c, int ci, double t, Float64List out, int oi) {
  final cc = _cubicCoef..init(c, ci);
  cubicEvaluateCoef(cc, t, out, oi);
}

/// `evaluate(CubicRef curve, const BLPoint& t)`.
void cubicEvaluateXy(
    Float64List c, int ci, double tx, double ty, Float64List out, int oi) {
  final cc = _cubicCoef..init(c, ci);
  cubicEvaluateCoefXy(cc, tx, ty, out, oi);
}

/// `evaluate_precise(CubicRef curve, double t)`.
void cubicEvaluatePrecise(
    Float64List c, int ci, double t, Float64List out, int oi) {
  cubicEvaluatePreciseXy(c, ci, t, t, out, oi);
}

/// `evaluate_precise(CubicRef curve, const BLPoint& t)`.
void cubicEvaluatePreciseXy(
    Float64List c, int ci, double tx, double ty, Float64List out, int oi) {
  final i = ci * 2;
  out[oi * 2] = _cubicPrecise1(c[i], c[i + 2], c[i + 4], c[i + 6], tx);
  out[oi * 2 + 1] = _cubicPrecise1(c[i + 1], c[i + 3], c[i + 5], c[i + 7], ty);
}

@pragma('vm:prefer-inline')
double _cubicPrecise1(double v0, double v1, double v2, double v3, double t) {
  final p01 = lerp(v0, v1, t);
  final p12 = lerp(v1, v2, t);
  final p23 = lerp(v2, v3, t);
  return lerp(lerp(p01, p12, t), lerp(p12, p23, t), t);
}

@pragma('vm:prefer-inline')
double _cubicDerivative1(double v0, double v1, double v2, double v3, double t) {
  final p01 = lerp(v0, v1, t);
  final p12 = lerp(v1, v2, t);
  final p23 = lerp(v2, v3, t);
  return 3.0 * (lerp(p12, p23, t) - lerp(p01, p12, t));
}

/// `derivative_at(CubicRef curve, double t)`.
void cubicDerivativeAt(
    Float64List c, int ci, double t, Float64List out, int oi) {
  final i = ci * 2;
  out[oi * 2] = _cubicDerivative1(c[i], c[i + 2], c[i + 4], c[i + 6], t);
  out[oi * 2 + 1] =
      _cubicDerivative1(c[i + 1], c[i + 3], c[i + 5], c[i + 7], t);
}

/// `cubic_extrema_points(CubicRef curve, BLPoint out[2])`.
void cubicExtremaPoints(Float64List c, int ci, Float64List out, int oi) {
  final dc = _cubicDerivCoef..init(c, ci);

  // Math::simplified_quad_roots(t, dc.a, dc.b, dc.c) (per component).
  final dX = blMax(dc.bx * dc.bx - 4.0 * dc.ax * dc.cx, 0.0);
  final dY = blMax(dc.by * dc.by - 4.0 * dc.ay * dc.cy, 0.0);
  final sX = blSqrt(dX);
  final sY = blSqrt(dY);
  final qX = -0.5 * (dc.bx + copySign(sX, dc.bx));
  final qY = -0.5 * (dc.by + copySign(sY, dc.by));

  final t0x = blClamp(qX / dc.ax, 0.0, 1.0);
  final t0y = blClamp(qY / dc.ay, 0.0, 1.0);
  final t1x = blClamp(dc.cx / qX, 0.0, 1.0);
  final t1y = blClamp(dc.cy / qY, 0.0, 1.0);

  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final x3 = c[i + 6], y3 = c[i + 7];

  final o = oi * 2;
  out[o] = _cubicPrecise1(x0, x1, x2, x3, t0x);
  out[o + 1] = _cubicPrecise1(y0, y1, y2, y3, t0y);
  out[o + 2] = _cubicPrecise1(x0, x1, x2, x3, t1x);
  out[o + 3] = _cubicPrecise1(y0, y1, y2, y3, t1y);
}

/// `cubic_mid_point(CubicRef curve)`.
void cubicMidPoint(Float64List c, int ci, Float64List out, int oi) {
  final i = ci * 2;
  out[oi * 2] = (c[i] + c[i + 6]) * 0.125 + (c[i + 2] + c[i + 4]) * 0.375;
  out[oi * 2 + 1] =
      (c[i + 1] + c[i + 7]) * 0.125 + (c[i + 3] + c[i + 5]) * 0.375;
}

/// `cubic_identity(CubicRef curve)`: `v3 - v2 - v2 + v1`.
void cubicIdentity(Float64List c, int ci, Float64List out, int oi) {
  final i = ci * 2;
  final v1x = c[i + 2] - c[i], v1y = c[i + 3] - c[i + 1];
  final v2x = c[i + 4] - c[i + 2], v2y = c[i + 5] - c[i + 3];
  final v3x = c[i + 6] - c[i + 4], v3y = c[i + 7] - c[i + 5];
  out[oi * 2] = v3x - v2x - v2x + v1x;
  out[oi * 2 + 1] = v3y - v2y - v2y + v1y;
}

/// `is_cubic_flat(CubicRef curve, double f)`.
bool isCubicFlat(Float64List c, int ci, double f) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final x3 = c[i + 6], y3 = c[i + 7];

  if (blEquals(x3, x0) && blEquals(y3, y0)) {
    final vx = x2 - x1, vy = y2 - y1;
    final a = vx * (y1 - y0) - vy * (x1 - x0);
    return 0.5625 * a * a <= f * f * (vx * vx + vy * vy);
  } else {
    final vx = x3 - x0, vy = y3 - y0;
    final a1 = vx * (y1 - y0) - vy * (x1 - x0);
    final a2 = vx * (y2 - y0) - vy * (x2 - x0);
    return 0.5625 * blMax(a1 * a1, a2 * a2) <= f * f * (vx * vx + vy * vy);
  }
}

/// `get_cubic_inflection_parameter(CubicRef curve, double& tc, double& tl)`:
/// writes `[tc, tl]` to `out[0..1]`.
void getCubicInflectionParameter(Float64List c, int ci, Float64List out) {
  final dc = _cubicDerivCoef..init(c, ci);

  // To get the inflections C'(t) cross C''(t) = at^2 + bt + c = 0 needs to be
  // solved for 't'. The first coefficient of the quadratic formula is also
  // the denominator.
  final den = dc.bx * dc.ay - dc.by * dc.ax;

  double tc;
  double tl;
  if (den != 0) {
    // Two roots might exist, solve with quadratic formula ('tl' is real).
    tc = (dc.ax * dc.cy - dc.ay * dc.cx) / den;
    tl = tc * tc + (dc.bx * dc.cy - dc.by * dc.cx) / den;

    // If 'tl < 0' there are two complex roots (no need to solve).
    // If 'tl == 0' there is a real double root at tc (cusp case).
    // If 'tl > 0' two real roots exist at 'tc - Sqrt(tl)' and
    // 'tc + Sqrt(tl)'.
    if (tl > 0) tl = blSqrt(tl);
  } else {
    // One real root might exist, solve linear case ('tl' is NaN).
    tc = -0.5 *
        (dc.cx * dc.by - dc.cy * dc.bx) /
        (dc.cx * dc.ay - dc.cy * dc.ax);
    tl = double.nan;
  }
  out[0] = tc;
  out[1] = tl;
}

/// `cubic_start_tangent(CubicRef curve)`.
void cubicStartTangent(Float64List c, int ci, Float64List out, int oi) {
  final i = ci * 2;
  var ox = c[i + 2] - c[i], oy = c[i + 3] - c[i + 1];
  final t20x = c[i + 4] - c[i], t20y = c[i + 5] - c[i + 1];
  final t30x = c[i + 6] - c[i], t30y = c[i + 7] - c[i + 1];

  if (ox == 0 && oy == 0) {
    ox = t20x;
    oy = t20y;
  }
  if (ox == 0 && oy == 0) {
    ox = t30x;
    oy = t30y;
  }

  out[oi * 2] = ox;
  out[oi * 2 + 1] = oy;
}

/// `cubic_end_tangent(CubicRef curve)`.
void cubicEndTangent(Float64List c, int ci, Float64List out, int oi) {
  final i = ci * 2;
  var ox = c[i + 6] - c[i + 4], oy = c[i + 7] - c[i + 5];
  final t31x = c[i + 6] - c[i + 2], t31y = c[i + 7] - c[i + 3];
  final t30x = c[i + 6] - c[i], t30y = c[i + 7] - c[i + 1];

  if (ox == 0 && oy == 0) {
    ox = t31x;
    oy = t31y;
  }
  if (ox == 0 && oy == 0) {
    ox = t30x;
    oy = t30y;
  }

  out[oi * 2] = ox;
  out[oi * 2 + 1] = oy;
}

/// `split(CubicRef curve, CubicRefMut a, CubicRefMut b)` (at 0.5).
void cubicSplit(
    Float64List c, int ci, Float64List a, int ai, Float64List b, int bi) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final x3 = c[i + 6], y3 = c[i + 7];

  final p01x = lerpHalf(x0, x1), p01y = lerpHalf(y0, y1);
  final p12x = lerpHalf(x1, x2), p12y = lerpHalf(y1, y2);
  final p23x = lerpHalf(x2, x3), p23y = lerpHalf(y2, y3);

  final a2x = lerpHalf(p01x, p12x), a2y = lerpHalf(p01y, p12y);
  final b1x = lerpHalf(p12x, p23x), b1y = lerpHalf(p12y, p23y);
  final a3x = lerpHalf(a2x, b1x), a3y = lerpHalf(a2y, b1y);

  _set4(a, ai, x0, y0, p01x, p01y, a2x, a2y, a3x, a3y);
  _set4(b, bi, a3x, a3y, b1x, b1y, p23x, p23y, x3, y3);
}

/// `split(CubicRef curve, CubicRefMut a, CubicRefMut b, double t)`.
void cubicSplitAt(Float64List c, int ci, Float64List a, int ai, Float64List b,
    int bi, double t) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final x3 = c[i + 6], y3 = c[i + 7];

  final p01x = lerp(x0, x1, t), p01y = lerp(y0, y1, t);
  final p12x = lerp(x1, x2, t), p12y = lerp(y1, y2, t);
  final p23x = lerp(x2, x3, t), p23y = lerp(y2, y3, t);

  final a2x = lerp(p01x, p12x, t), a2y = lerp(p01y, p12y, t);
  final b1x = lerp(p12x, p23x, t), b1y = lerp(p12y, p23y, t);
  final a3x = lerp(a2x, b1x, t), a3y = lerp(a2y, b1y, t);

  _set4(a, ai, x0, y0, p01x, p01y, a2x, a2y, a3x, a3y);
  _set4(b, bi, a3x, a3y, b1x, b1y, p23x, p23y, x3, y3);
}

/// `split_before(CubicRef curve, CubicRefMut a, double t)`.
void cubicSplitBefore(
    Float64List c, int ci, Float64List out, int oi, double t) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final x3 = c[i + 6], y3 = c[i + 7];

  final p01x = lerp(x0, x1, t), p01y = lerp(y0, y1, t);
  final p12x = lerp(x1, x2, t), p12y = lerp(y1, y2, t);
  final p23x = lerp(x2, x3, t), p23y = lerp(y2, y3, t);

  final a2x = lerp(p01x, p12x, t), a2y = lerp(p01y, p12y, t);
  final a3x = lerp(a2x, lerp(p12x, p23x, t), t);
  final a3y = lerp(a2y, lerp(p12y, p23y, t), t);

  _set4(out, oi, x0, y0, p01x, p01y, a2x, a2y, a3x, a3y);
}

/// `split_after(CubicRef curve, CubicRefMut b, double t)`.
void cubicSplitAfter(Float64List c, int ci, Float64List out, int oi, double t) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final x3 = c[i + 6], y3 = c[i + 7];

  final p01x = lerp(x0, x1, t), p01y = lerp(y0, y1, t);
  final p12x = lerp(x1, x2, t), p12y = lerp(y1, y2, t);
  final p23x = lerp(x2, x3, t), p23y = lerp(y2, y3, t);

  final b1x = lerp(p12x, p23x, t), b1y = lerp(p12y, p23y, t);
  final b0x = lerp(lerp(p01x, p12x, t), b1x, t);
  final b0y = lerp(lerp(p01y, p12y, t), b1y, t);

  _set4(out, oi, b0x, b0y, b1x, b1y, p23x, p23y, x3, y3);
}

/// `CubicSplitOptions`.
abstract final class CubicSplitOptions {
  static const int kExtremaX = 0x1;
  static const int kExtremaY = 0x2;
  static const int kInflections = 0x4;
  static const int kCusp = 0x8;

  static const int kExtremaXY = kExtremaX | kExtremaY;
  static const int kExtremaXYInflectionsCusp =
      kExtremaXY | kInflections | kCusp;
}

// 4 extrema, 2 inflections, 1 cusp, and 1 terminating `1.0` value (+2 as
// `quad_roots()` always writes two values).
final Float64List _cubicSplitTs = Float64List(10);

/// `split_cubic_to_spline<Options>(CubicRef curve, BLPoint* out)`: splits
/// the curve at its extrema / inflections / cusp (see [CubicSplitOptions]),
/// writes the spline to `out[oi...]` (the start point and 3 points per
/// cubic) and returns the index of the last written point, or [oi] when the
/// curve doesn't need to be split (nothing is written then).
int splitCubicToSpline(
    int options, Float64List c, int ci, Float64List out, int oi) {
  assert(options != 0, 'Split options cannot be empty');

  final ts = _cubicSplitTs;
  var tsSize = 0;

  final i0 = ci * 2;
  final x0 = c[i0], y0 = c[i0 + 1];
  final x1 = c[i0 + 2], y1 = c[i0 + 3];
  final x2 = c[i0 + 4], y2 = c[i0 + 5];
  final x3 = c[i0 + 6], y3 = c[i0 + 7];

  // coefficients_of(curve)
  final v1x = x1 - x0, v1y = y1 - y0;
  final v2x = x2 - x1, v2y = y2 - y1;
  final v3x = x3 - x2, v3y = y3 - y2;
  final ax = v3x - v2x - v2x + v1x, ay = v3y - v2y - v2y + v1y;
  final bx = 3.0 * (v2x - v1x), by = 3.0 * (v2y - v1y);
  final cx = 3.0 * v1x, cy = 3.0 * v1y;
  final dx = x0, dy = y0;

  // Find cusp and/or inflections.
  if ((options & (CubicSplitOptions.kCusp | CubicSplitOptions.kInflections)) !=
      0) {
    final q0 = bx * ay - by * ax;
    final q1 = cx * ay - cy * ax;
    final q2 = cx * by - cy * bx;

    // Find cusp.
    if ((options & CubicSplitOptions.kCusp) != 0) {
      final tCusp = (q1 / q0) * -0.5;
      ts[tsSize] = tCusp;
      tsSize += (tCusp > 0.0 && tCusp < 1.0) ? 1 : 0;
    }

    // Find inflections.
    if ((options & CubicSplitOptions.kInflections) != 0) {
      tsSize += quadRoots(ts, tsSize, q0 * 6.0, q1 * 6.0, q2 * 2.0,
          BLMathConst.kAfter0, BLMathConst.kBefore1);
    }
  }

  // Find extrema.
  if ((options & (CubicSplitOptions.kExtremaX | CubicSplitOptions.kExtremaY)) !=
      0) {
    // derivative_coefficients_of(curve)
    final dax = 3.0 * (v3x - v2x - v2x + v1x);
    final day = 3.0 * (v3y - v2y - v2y + v1y);
    final dbx = 6.0 * (v2x - v1x);
    final dby = 6.0 * (v2y - v1y);
    final dcx = 3.0 * v1x;
    final dcy = 3.0 * v1y;

    if ((options & CubicSplitOptions.kExtremaX) != 0) {
      tsSize += quadRoots(
          ts, tsSize, dax, dbx, dcx, BLMathConst.kAfter0, BLMathConst.kBefore1);
    }

    if ((options & CubicSplitOptions.kExtremaY) != 0) {
      tsSize += quadRoots(
          ts, tsSize, day, dby, dcy, BLMathConst.kAfter0, BLMathConst.kBefore1);
    }
  }

  // Split the curve into a spline, if necessary.
  if (tsSize != 0) {
    // If 2 or more flags were specified, sort Ts, otherwise we have them
    // sorted already.
    if ((options & (options - 1)) != 0) _insertionSort(ts, tsSize);

    // The last T we want is at 1.0.
    ts[tsSize++] = 1.0;

    out[oi * 2] = x0;
    out[oi * 2 + 1] = y0;
    final lastX = x3, lastY = y3;

    var i = 0;
    var tCut = 0.0;

    do {
      final tVal = ts[i++];
      assert(tVal > 0.0);
      assert(tVal <= 1.0);

      // Ignore all Ts which are the same as the previous one (border case).
      if (tVal == tCut) continue;

      const double k1Div3 = 1.0 / 3.0;
      final dt = (tVal - tCut) * k1Div3;

      var tpx = ((ax * tVal + bx) * tVal + cx) * tVal + dx;
      var tpy = ((ay * tVal + by) * tVal + cy) * tVal + dy;

      // The last point must be exact.
      if (i == tsSize) {
        tpx = lastX;
        tpy = lastY;
      }

      // Derivative: 3At^2 + 2Bt + c
      //             (3At + 2B)t + c
      final cp1x = ((ax * (tCut * 3.0) + bx * 2.0) * tCut + cx) * dt;
      final cp1y = ((ay * (tCut * 3.0) + by * 2.0) * tCut + cy) * dt;
      final cp2x = ((ax * (tVal * 3.0) + bx * 2.0) * tVal + cx) * dt;
      final cp2y = ((ay * (tVal * 3.0) + by * 2.0) * tVal + cy) * dt;

      final o = oi * 2;
      out[o + 2] = out[o] + cp1x;
      out[o + 3] = out[o + 1] + cp1y;
      out[o + 4] = tpx - cp2x;
      out[o + 5] = tpy - cp2y;
      out[o + 6] = tpx;
      out[o + 7] = tpy;
      oi += 3;

      tCut = tVal;
    } while (i != tsSize);
  }

  return oi;
}

/// `insertion_sort()` (blend2d/support/algorithm_p.h), ascending.
void _insertionSort(Float64List base, int size) {
  for (var pm = 1; pm < size; pm++) {
    for (var pl = pm; pl > 0 && base[pl - 1] > base[pl]; pl--) {
      final t = base[pl - 1];
      base[pl - 1] = base[pl];
      base[pl] = t;
    }
  }
}

/// `approximate_cubic_with_two_quads(CubicRef curve, BLPoint quads[7])`:
/// writes 5 points (2 quads sharing the middle point) to `quads[qi...]`.
void approximateCubicWithTwoQuads(
    Float64List c, int ci, Float64List quads, int qi) {
  final i = ci * 2;
  final x0 = c[i], y0 = c[i + 1];
  final x1 = c[i + 2], y1 = c[i + 3];
  final x2 = c[i + 4], y2 = c[i + 5];
  final x3 = c[i + 6], y3 = c[i + 7];

  var c1x = lerp(x0, x1, 0.75), c1y = lerp(y0, y1, 0.75);
  var c2x = lerp(x3, x2, 0.75), c2y = lerp(y3, y2, 0.75);
  final pmx = lerpHalf(c1x, c2x), pmy = lerpHalf(c1y, c2y);

  if (blEquals(c1x, x0) && blEquals(c1y, y0)) {
    // line_vector_intersection(curve[0], cubic_start_tangent(curve), pm,
    //                          derivative_at(curve, 0.5))
    var tx = x1 - x0, ty = y1 - y0;
    if (tx == 0 && ty == 0) {
      tx = x2 - x0;
      ty = y2 - y0;
    }
    if (tx == 0 && ty == 0) {
      tx = x3 - x0;
      ty = y3 - y0;
    }
    final dx = _cubicDerivative1(x0, x1, x2, x3, 0.5);
    final dy = _cubicDerivative1(y0, y1, y2, y3, 0.5);
    final f = ((pmx - x0) * dy - (pmy - y0) * dx) / (tx * dy - ty * dx);
    c1x = x0 + f * tx;
    c1y = y0 + f * ty;
  }

  if (blEquals(c2x, x3) && blEquals(c2y, y3)) {
    // line_vector_intersection(curve[3], cubic_end_tangent(curve), pm,
    //                          derivative_at(curve, 0.5))
    var tx = x3 - x2, ty = y3 - y2;
    if (tx == 0 && ty == 0) {
      tx = x3 - x1;
      ty = y3 - y1;
    }
    if (tx == 0 && ty == 0) {
      tx = x3 - x0;
      ty = y3 - y0;
    }
    final dx = _cubicDerivative1(x0, x1, x2, x3, 0.5);
    final dy = _cubicDerivative1(y0, y1, y2, y3, 0.5);
    final f = ((pmx - x3) * dy - (pmy - y3) * dx) / (tx * dy - ty * dx);
    c2x = x3 + f * tx;
    c2y = y3 + f * ty;
  }

  final o = qi * 2;
  quads[o] = x0;
  quads[o + 1] = y0;
  quads[o + 2] = c1x;
  quads[o + 3] = c1y;
  quads[o + 4] = pmx;
  quads[o + 5] = pmy;
  quads[o + 6] = c2x;
  quads[o + 7] = c2y;
  quads[o + 8] = x3;
  quads[o + 9] = y3;
}

/// Receives each quad (3 points at `quads[qi...]`) produced by
/// [approximateCubicWithQuads].
typedef CubicApproximateCallback = BLResult Function(Float64List quads, int qi);

/// `approximate_cubic_with_quads(CubicRef curve, double simplify_tolerance,
/// const Callback& callback)`.
///
/// [scratch] must hold at least 24 doubles (7 cubic points and 5 quad
/// points); it's passed in so recursion-free callers can reuse it.
BLResult approximateCubicWithQuads(Float64List c, int ci,
    double simplifyTolerance, CubicApproximateCallback callback,
    [Float64List? scratch]) {
  // Tolerance consists of a prefactor (27/4 * 2^3) combined with
  // `simplify_tolerance`.
  final toleranceSq = square(54.0 * simplifyTolerance);

  final i = ci * 2;
  final v1x = c[i + 2] - c[i], v1y = c[i + 3] - c[i + 1];
  final v2x = c[i + 4] - c[i + 2], v2y = c[i + 5] - c[i + 3];
  final v3x = c[i + 6] - c[i + 4], v3y = c[i + 7] - c[i + 5];
  final idx = v3x - v2x - v2x + v1x;
  final idy = v3y - v2y - v2y + v1y;

  // Smallest parameter step to satisfy tolerance condition.
  var t = blPow(toleranceSq / (idx * idx + idy * idy), 1.0 / 6.0);

  // cubic[0..6] at buf[0..13], quads[0..4] at buf[14..23].
  final buf = scratch ?? Float64List(24);
  for (var k = 0; k < 8; k++) {
    buf[6 + k] = c[i + k];
  }

  for (;;) {
    t = blMin(1.0, t);

    if (t >= 0.999) t = 1.0;

    // Split the cubic:
    //   - cubic[0:3] contains the part before `t`.
    //   - cubic[3:7] contains the part after `t`.
    cubicSplitAt(buf, 3, buf, 0, buf, 3, t);
    approximateCubicWithTwoQuads(buf, 0, buf, 7);

    for (var q = 0; q <= 2; q += 2) {
      final result = callback(buf, 7 + q);
      if (result != BLResultCode.kSuccess) return result;
    }

    if (t >= 1.0) return BLResultCode.kSuccess;

    // Recalculate the parameter.
    final oldT = t;
    t = t / (1.0 - t);

    if (oldT - t < 1e-3) t += 0.01;
  }
}

// Conic Bezier Curve Operations
// =============================

final Float64List _conicSplitTs = Float64List(4);

/// `split_conic_to_spline<Options>(const BLPoint p[3], BLPoint* out)`.
///
/// NOTE: Faithful to upstream, the curve is handled as a quad (the weight is
/// not involved).
int splitConicToSpline(
    int options, Float64List p, int pi, Float64List out, int oi) {
  assert(options != 0, 'Split options cannot be empty');

  // 2 extremas and 1 terminating `1.0` value.
  final ts = _conicSplitTs;
  var tsSize = 0;

  final i0 = pi * 2;
  final x0 = p[i0], y0 = p[i0 + 1];
  final x1 = p[i0 + 2], y1 = p[i0 + 3];
  final x2 = p[i0 + 4], y2 = p[i0 + 5];

  // coefficients_of(quad_ref(p))
  final v1x = x1 - x0, v1y = y1 - y0;
  final v2x = x2 - x1, v2y = y2 - y1;
  final ax = v2x - v1x, ay = v2y - v1y;
  final bx = v1x + v1x, by = v1y + v1y;
  final cx = x0, cy = y0;

  // Find extremas.
  if ((options & QuadSplitOptions.kExtremaXY) == QuadSplitOptions.kExtremaXY) {
    final extremaX = (x0 - x1) / (x0 - x1 * 2.0 + x2);
    final extremaY = (y0 - y1) / (y0 - y1 * 2.0 + y2);
    final extremaT0 = blMin(extremaX, extremaY);
    final extremaT1 = blMax(extremaX, extremaY);

    ts[tsSize] = extremaT0;
    tsSize += (extremaT0 > 0.0 && extremaT0 < 1.0) ? 1 : 0;
    ts[tsSize] = extremaT1;
    tsSize += (extremaT1 > blMax(extremaT0, 0.0) && extremaT1 < 1.0) ? 1 : 0;
  } else if ((options & QuadSplitOptions.kExtremaX) != 0) {
    final extremaTx = (x0 - x1) / (x0 - x1 * 2.0 + x2);
    ts[tsSize] = extremaTx;
    tsSize += (extremaTx > 0.0 && extremaTx < 1.0) ? 1 : 0;
  } else if ((options & QuadSplitOptions.kExtremaY) != 0) {
    final extremaTy = (y0 - y1) / (y0 - y1 * 2.0 + y2);
    ts[tsSize] = extremaTy;
    tsSize += (extremaTy > 0.0 && extremaTy < 1.0) ? 1 : 0;
  }

  // Split the curve into a spline, if necessary.
  if (tsSize != 0) {
    // The last T we want is at 1.0.
    ts[tsSize++] = 1.0;

    out[oi * 2] = x0;
    out[oi * 2 + 1] = y0;
    final lastX = x2, lastY = y2;

    var i = 0;
    var tCut = 0.0;

    do {
      final tVal = ts[i];
      assert(tVal > 0.0);
      assert(tVal <= 1.0);

      final dt = (tVal - tCut) * 0.5;

      // Derivative: 2a*t + b.
      final cpx = (ax * (tVal * 2.0) + bx) * dt;
      final cpy = (ay * (tVal * 2.0) + by) * dt;
      var tpx = (ax * tVal + bx) * tVal + cx;
      var tpy = (ay * tVal + by) * tVal + cy;

      // The last point must be exact.
      if (++i == tsSize) {
        tpx = lastX;
        tpy = lastY;
      }

      final o = oi * 2;
      out[o + 2] = tpx - cpx;
      out[o + 3] = tpy - cpy;
      out[o + 4] = tpx;
      out[o + 5] = tpy;
      oi += 2;

      tCut = tVal;
    } while (i != tsSize);
  }

  return oi;
}

/// `get_conic_derivative_coefficients(const BLPoint p[4], BLPoint& a,
/// BLPoint& b, BLPoint& c)`: `p` is `[p0, p1, (w, NaN), p2]`; writes
/// `[a.x, a.y, b.x, b.y, c.x, c.y]` to `out[0..5]`.
void getConicDerivativeCoefficients(Float64List p, int pi, Float64List out) {
  final i = pi * 2;
  final p0x = p[i], p0y = p[i + 1];
  final p1x = p[i + 2], p1y = p[i + 3];
  final w = p[i + 4];
  final p2x = p[i + 6], p2y = p[i + 7];

  // Note: These coefficients are missing magnitude (of the denominator)
  final v1x = p1x - p0x, v1y = p1y - p0y;
  final v2x = p2x - p0x, v2y = p2y - p0y;

  final fa = 2 * (w - 1);
  final fb = -4 * w;
  final fc = 2 * w;
  out[0] = fa * v2x;
  out[1] = fa * v2y;
  out[2] = fb * v1x + 2 * v2x;
  out[3] = fb * v1y + 2 * v2y;
  out[4] = fc * v1x;
  out[5] = fc * v1y;
}

/// `get_projective_points(const BLPoint p[4], BLPoint out[6])`.
void getProjectivePoints(Float64List p, int pi, Float64List out, int oi) {
  final i = pi * 2;
  final p0x = p[i], p0y = p[i + 1];
  final p1x = p[i + 2], p1y = p[i + 3];
  final w = p[i + 4];
  final p2x = p[i + 6], p2y = p[i + 7];

  final o = oi * 2;
  out[o] = p0x;
  out[o + 1] = 1;
  out[o + 2] = w * p1x;
  out[o + 3] = w;
  out[o + 4] = p2x;
  out[o + 5] = 1;

  out[o + 6] = p0y;
  out[o + 7] = 1;
  out[o + 8] = w * p1y;
  out[o + 9] = w;
  out[o + 10] = p2y;
  out[o + 11] = 1;
}

/// `eval_conic_precise(const BLPoint p[4], const BLPoint& t)`.
void evalConicPrecise(
    Float64List p, int pi, double tx, double ty, Float64List out, int oi) {
  final i = pi * 2;
  final p0x = p[i], p0y = p[i + 1];
  final p1x = p[i + 2], p1y = p[i + 3];
  final w = p[i + 4];
  final p2x = p[i + 6], p2y = p[i + 7];

  // get_projective_points(p, pp)
  final pp0x = p0x, pp0y = 1.0;
  final pp1x = w * p1x, pp1y = w;
  final pp2x = p2x, pp2y = 1.0;
  final pp3x = p0y, pp3y = 1.0;
  final pp4x = w * p1y, pp4y = w;
  final pp5x = p2y, pp5y = 1.0;

  final ppx01x = lerp(pp0x, pp1x, tx), ppx01y = lerp(pp0y, pp1y, tx);
  final ppy01x = lerp(pp3x, pp4x, ty), ppy01y = lerp(pp3y, pp4y, ty);

  final ppx12x = lerp(pp1x, pp2x, tx), ppx12y = lerp(pp1y, pp2y, tx);
  final ppy12x = lerp(pp4x, pp5x, ty), ppy12y = lerp(pp4y, pp5y, ty);

  final ppx012x = lerp(ppx01x, ppx12x, tx), ppx012y = lerp(ppx01y, ppx12y, tx);
  final ppy012x = lerp(ppy01x, ppy12x, ty), ppy012y = lerp(ppy01y, ppy12y, ty);

  out[oi * 2] = ppx012x / ppx012y;
  out[oi * 2 + 1] = ppy012x / ppy012y;
}

final Float64List _conicCoef = Float64List(6);

/// `get_conic_extrema_points(const BLPoint p[4], BLPoint out[2])`.
void getConicExtremaPoints(Float64List p, int pi, Float64List out, int oi) {
  final k = _conicCoef;
  getConicDerivativeCoefficients(p, pi, k);
  final ax = k[0], ay = k[1], bx = k[2], by = k[3], cx = k[4], cy = k[5];

  // Math::simplified_quad_roots(t, a, b, c) (per component).
  final dX = blMax(bx * bx - 4.0 * ax * cx, 0.0);
  final dY = blMax(by * by - 4.0 * ay * cy, 0.0);
  final sX = blSqrt(dX);
  final sY = blSqrt(dY);
  final qX = -0.5 * (bx + copySign(sX, bx));
  final qY = -0.5 * (by + copySign(sY, by));

  final t0x = blClamp(qX / ax, 0.0, 1.0);
  final t0y = blClamp(qY / ay, 0.0, 1.0);
  final t1x = blClamp(cx / qX, 0.0, 1.0);
  final t1y = blClamp(cy / qY, 0.0, 1.0);

  evalConicPrecise(p, pi, t0x, t0y, out, oi);
  evalConicPrecise(p, pi, t1x, t1y, out, oi + 1);
}

// Helpers
// =======

@pragma('vm:prefer-inline')
void _set3(Float64List out, int oi, double x0, double y0, double x1, double y1,
    double x2, double y2) {
  final o = oi * 2;
  out[o] = x0;
  out[o + 1] = y0;
  out[o + 2] = x1;
  out[o + 3] = y1;
  out[o + 4] = x2;
  out[o + 5] = y2;
}

@pragma('vm:prefer-inline')
void _set4(Float64List out, int oi, double x0, double y0, double x1, double y1,
    double x2, double y2, double x3, double y3) {
  final o = oi * 2;
  out[o] = x0;
  out[o + 1] = y0;
  out[o + 2] = x1;
  out[o + 3] = y1;
  out[o + 4] = x2;
  out[o + 5] = y2;
  out[o + 6] = x3;
  out[o + 7] = y3;
}
