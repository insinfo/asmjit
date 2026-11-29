// Port of blend2d/support/math_p.h, math.cpp and mathconst_p.h (bl::Math)
// and the scalar `bl_min()`/`bl_max()`/`bl_abs()`/`bl_clamp()`/`bl_equals()`
// helpers of blend2d/core/api.h. This is the single definition used by the
// whole port (the geometry code used to have its own copy in
// geometry/math.dart).
//
// Two APIs over the same implementation:
// - top-level functions (`blMin`, `blSin`, `quadRoots(Float64List, index,
//   ...)`, `cubicRoots(...)`, [BLMathConst]) used by the geometry code;
// - the [Math] class (`bl::Math::xxx()` names: rounding, `*_to_int`,
//   float32 helpers [Math.f32]...), which delegates to them.
//
// Floating point semantics: every function is written exactly like upstream
// (same operations in the same order, `a * b + c` never fused - upstream's
// `madd()` is a plain multiply-add, and the reference data is generated with
// `-ffp-contract=off`). The transcendental functions go through [blSin],
// [blCos], ... which call dart:math (the platform libm, like upstream does)
// unless a test installed [blLibmOverride]. `cbrt()` and `hypot()` are not
// in dart:math: [blCbrtImpl] is msun's s_cbrt.c, [Math.hypot] a scaled
// sqrt; both may differ from the host libm in the last ulp.
//
// `float` versions: Dart has no 32-bit float arithmetic; [Math.f32] rounds
// a double to the nearest float (`float(x)`), which makes `float a * b`
// computed as `f32(a * b)` exact for products/sums of two floats.
//
// Rounding follows upstream's non-SSE fallbacks (`rint`, `trunc`, `floor`,
// `ceil`): the SSE2/SSE4.1 variants compute the same values.
import 'dart:math' as math;
import 'dart:typed_data';

// bl_min / bl_max / bl_abs / bl_clamp (blend2d/core/api.h)
// =======================================================

/// `bl_min(a, b)`: `b < a ? b : a` (NOT `math.min`: differs for NaN / -0.0).
@pragma('vm:prefer-inline')
double blMin(double a, double b) => b < a ? b : a;

/// `bl_max(a, b)`: `a < b ? b : a` (NOT `math.max`: differs for NaN / -0.0).
@pragma('vm:prefer-inline')
double blMax(double a, double b) => a < b ? b : a;

/// `bl_min(a, b, c)`.
@pragma('vm:prefer-inline')
double blMin3(double a, double b, double c) => blMin(blMin(a, b), c);

/// `bl_max(a, b, c)`.
@pragma('vm:prefer-inline')
double blMax3(double a, double b, double c) => blMax(blMax(a, b), c);

/// `bl_min(a, b, c, d)`.
@pragma('vm:prefer-inline')
double blMin4(double a, double b, double c, double d) =>
    blMin(blMin(blMin(a, b), c), d);

/// `bl_max(a, b, c, d)`.
@pragma('vm:prefer-inline')
double blMax4(double a, double b, double c, double d) =>
    blMax(blMax(blMax(a, b), c), d);

/// `bl_abs(a)`: `a < 0 ? -a : a` (keeps -0.0 and NaN as they are).
@pragma('vm:prefer-inline')
double blAbs(double a) => a < 0.0 ? -a : a;

/// `bl_clamp(a, b, c)`: `bl_min(c, bl_max(b, a))`.
@pragma('vm:prefer-inline')
double blClamp(double a, double b, double c) => blMin(c, blMax(b, a));

/// `bl_equals(a, b)` for doubles: equality *at binary level* (upstream
/// compares the bit patterns, so `0.0 != -0.0` and `NaN == NaN` when the
/// bits are the same). All `==` / `!=` of upstream's `BLPoint`, `BLBox`,
/// `BLMatrix2D`... use it.
@pragma('vm:prefer-inline')
bool blEquals(double a, double b) {
  if (a == b) return a != 0.0 || a.isNegative == b.isNegative;
  return a.isNaN && b.isNaN && _nanBitsEqual(a, b);
}

final Float64List _eqF64 = Float64List(2);
final Uint32List _eqU32 = _eqF64.buffer.asUint32List();

bool _nanBitsEqual(double a, double b) {
  final f = _eqF64;
  final u = _eqU32;
  f[0] = a;
  f[1] = b;
  return u[0] == u[2] && u[1] == u[3];
}

/// `bl_min()` for `size_t`/`int` values.
@pragma('vm:prefer-inline')
int blMinInt(int a, int b) => b < a ? b : a;

/// `bl_max()` for `size_t`/`int` values.
@pragma('vm:prefer-inline')
int blMaxInt(int a, int b) => a < b ? b : a;

// bl::Math constants (blend2d/support/mathconst_p.h)
// ==================================================

abstract final class BLMathConst {
  /// pi.
  static const double kPI = 3.14159265358979323846;

  /// pi * 1.5.
  static const double kPI_MUL_1p5 = 4.71238898038468985769;

  /// pi * 2.
  static const double kPI_MUL_2 = 6.28318530717958647692;

  /// pi / 2.
  static const double kPI_DIV_2 = 1.57079632679489661923;

  /// pi / 3.
  static const double kPI_DIV_3 = 1.04719755119659774615;

  /// pi / 4.
  static const double kPI_DIV_4 = 0.78539816339744830962;

  /// sqrt(0.5).
  static const double kSQRT_0p5 = 0.70710678118654746172;

  /// sqrt(2).
  static const double kSQRT_2 = 1.41421356237309504880;

  /// sqrt(3).
  static const double kSQRT_3 = 1.73205080756887729353;

  /// Safe value after 0.0 for root finding/intervals.
  static const double kAfter0 = 1e-40;

  /// Safe value before 1.0 for root finding/intervals.
  static const double kBefore1 = 0.999999999999999889;

  static const double kANGLE_EPSILON = 1e-8;

  static const double kKAPPA = 0.55228474983;

  /// `Math::epsilon<double>()`.
  static const double kEpsilon = 1e-14;

  /// `std::numeric_limits<double>::max()`.
  static const double kDoubleMax = 1.7976931348623157e308;

  /// `std::numeric_limits<double>::lowest()`.
  static const double kDoubleLowest = -1.7976931348623157e308;
}

// libm
// ====

/// The transcendental functions Blend2D takes from the C library. Tests can
/// install an implementation through [blLibmOverride] that replays the
/// values upstream's libm returned when the reference data was recorded,
/// which makes bit-exact comparisons independent of the host's libm (which
/// differs between macOS, glibc and the MSVC runtime in the last ulp).
abstract class BLLibm {
  double sin(double x);
  double cos(double x);
  double tan(double x);
  double acos(double x);
  double atan2(double y, double x);
  double pow(double x, double y);
  double cbrt(double x);
}

/// Test hook (see [BLLibm]); `null` in normal use.
BLLibm? blLibmOverride;

@pragma('vm:prefer-inline')
double blSin(double x) {
  final o = blLibmOverride;
  return o == null ? math.sin(x) : o.sin(x);
}

@pragma('vm:prefer-inline')
double blCos(double x) {
  final o = blLibmOverride;
  return o == null ? math.cos(x) : o.cos(x);
}

@pragma('vm:prefer-inline')
double blTan(double x) {
  final o = blLibmOverride;
  return o == null ? math.tan(x) : o.tan(x);
}

@pragma('vm:prefer-inline')
double blAcos(double x) {
  final o = blLibmOverride;
  return o == null ? math.acos(x) : o.acos(x);
}

@pragma('vm:prefer-inline')
double blAtan2(double y, double x) {
  final o = blLibmOverride;
  return o == null ? math.atan2(y, x) : o.atan2(y, x);
}

@pragma('vm:prefer-inline')
double blPow(double x, double y) {
  final o = blLibmOverride;
  return o == null ? math.pow(x, y).toDouble() : o.pow(x, y);
}

@pragma('vm:prefer-inline')
double blCbrt(double x) {
  final o = blLibmOverride;
  return o == null ? blCbrtImpl(x) : o.cbrt(x);
}

/// `sqrt()` is correctly rounded everywhere (IEEE 754), no override needed.
@pragma('vm:prefer-inline')
double blSqrt(double x) => math.sqrt(x);

final Float64List _cbrtF64 = Float64List(1);
final Uint32List _cbrtU32 = _cbrtF64.buffer.asUint32List();
final int _hiIdx = Endian.host == Endian.little ? 1 : 0;
final int _loIdx = Endian.host == Endian.little ? 0 : 1;

/// `cbrt()`: dart:math has none, so this is the well known FreeBSD/musl
/// implementation (msun s_cbrt.c, error < 0.667 ulp). It's not bit-identical
/// to every C library's `cbrt()`: Apple's libm differs in ~11% of the
/// inputs of the recorded test data by 1 ulp (the bit-exact tests replay
/// upstream's libm results, see test/blend2d/geometry_data.dart).
double blCbrtImpl(double x) {
  const int b1 = 715094163; // (1023-1023/3-0.03306235651)*2**20
  const int b2 = 696219795; // (1023-1023/3-54/3-0.03306235651)*2**20
  const double p0 = 1.87595182427177009643;
  const double p1 = -1.88497979543377169875;
  const double p2 = 1.621429720105354466140;
  const double p3 = -0.758397934778766047437;
  const double p4 = 0.145996192886612446982;

  final f = _cbrtF64;
  final u = _cbrtU32;
  final hi = _hiIdx;
  final lo = _loIdx;

  f[0] = x;
  var hx = u[hi];
  final low = u[lo];
  final sign = hx & 0x80000000;
  hx ^= sign;
  if (hx >= 0x7ff00000) return x + x;

  double t;
  if (hx < 0x00100000) {
    if ((hx | low) == 0) return x;
    u[hi] = 0x43500000;
    u[lo] = 0;
    t = f[0] * x;
    f[0] = t;
    final high = u[hi];
    u[hi] = sign | ((high & 0x7fffffff) ~/ 3 + b2);
    u[lo] = 0;
    t = f[0];
  } else {
    u[hi] = sign | (hx ~/ 3 + b1);
    u[lo] = 0;
    t = f[0];
  }

  var r = (t * t) * (t / x);
  t = t * ((p0 + r * (p1 + r * p2)) + ((r * r) * r) * (p3 + r * p4));

  // Round t away from zero to 23 bits.
  f[0] = t;
  var l = u[lo] + 0x80000000;
  var h = u[hi];
  if (l > 0xFFFFFFFF) {
    l &= 0xFFFFFFFF;
    h = (h + 1) & 0xFFFFFFFF;
  }
  u[hi] = h;
  u[lo] = l & 0xC0000000;
  t = f[0];

  // One step Newton iteration to 53 bits with error < 0.667 ulps.
  final s = t * t;
  r = x / s;
  final w = t + t;
  r = (r - t) / (w + r);
  t = t + t * r;
  return t;
}

// bl::Math (blend2d/support/math_p.h)
// ===================================

/// `Math::is_near(x, y, eps)`.
@pragma('vm:prefer-inline')
bool isNear(double x, double y, [double eps = BLMathConst.kEpsilon]) =>
    blAbs(x - y) <= eps;

/// `Math::is_near_zero(x, eps)`.
@pragma('vm:prefer-inline')
bool isNearZero(double x, [double eps = BLMathConst.kEpsilon]) =>
    blAbs(x) <= eps;

/// `Math::is_between_0_and_1(x)`.
@pragma('vm:prefer-inline')
bool isBetween0And1(double x) => x >= 0.0 && x <= 1.0;

/// `Math::copy_sign(x, y)`.
///
/// NOTE: The sign of a NaN `y` is not transferred (Dart has no portable
/// `signbit()` for NaN); all callers produce a NaN result in that case.
@pragma('vm:prefer-inline')
double copySign(double x, double y) => y.isNegative ? -x.abs() : x.abs();

/// `Math::lerp(a, b, t)`: `(a - t * a) + t * b`.
@pragma('vm:prefer-inline')
double lerp(double a, double b, double t) => (a - t * a) + t * b;

/// `Math::lerp(a, b)`: `0.5 * a + 0.5 * b`.
@pragma('vm:prefer-inline')
double lerpHalf(double a, double b) => 0.5 * a + 0.5 * b;

/// `Math::fast_lerp(a, b, t)`: `a + t * (b - a)`.
@pragma('vm:prefer-inline')
double fastLerp(double a, double b, double t) => a + t * (b - a);

/// `Math::square(x)`.
@pragma('vm:prefer-inline')
double square(double x) => x * x;

/// `Math::quad_roots(dst, a, b, c, t_min, t_max)` - returns the number of
/// roots within [tMin, tMax] (`0` to `2`) written to `dst[dstIndex...]`.
///
/// NOTE: Like upstream, it always writes two values (`dst[dstIndex + 0]` and
/// `dst[dstIndex + n]`).
int quadRoots(Float64List dst, int dstIndex, double a, double b, double c,
    double tMin, double tMax) {
  final d = blMax(b * b - 4.0 * a * c, 0.0);
  final s = blSqrt(d);
  final q = -0.5 * (b + copySign(s, b));

  final t0 = q / a;
  final t1 = c / q;

  final x0 = blMin(t0, t1);
  final x1 = blMax(t1, t0);

  dst[dstIndex] = x0;
  var n = (x0 >= tMin && x0 <= tMax) ? 1 : 0;

  dst[dstIndex + n] = x1;
  n += (x1 > x0 && x1 >= tMin && x1 <= tMax) ? 1 : 0;

  return n;
}

/// `Math::simplified_quad_roots(dst, a, b, c)` - always 2 roots, unsorted.
int simplifiedQuadRoots(
    Float64List dst, int dstIndex, double a, double b, double c) {
  final d = blMax(b * b - 4.0 * a * c, 0.0);
  final s = blSqrt(d);
  final q = -0.5 * (b + copySign(s, b));

  dst[dstIndex] = q / a;
  dst[dstIndex + 1] = c / q;
  return 2;
}

final Float64List _cubicPoly = Float64List(4);

/// `Math::cubic_roots(dst, a, b, c, d, t_min, t_max)`.
int cubicRoots4(Float64List dst, int dstIndex, double a, double b, double c,
    double d, double tMin, double tMax) {
  final poly = _cubicPoly;
  poly[0] = a;
  poly[1] = b;
  poly[2] = c;
  poly[3] = d;
  return cubicRoots(dst, dstIndex, poly, tMin, tMax);
}

/// `Math::cubic_roots(dst, poly, t_min, t_max)` (blend2d/support/math.cpp).
///
/// Ax^3 + Bx^2 + Cx + D = 0.
///
/// Roots3And4.c: Graphics Gems, original author Jochen Schwarze
/// (schwarze@isa.de). See also the wiki article at
/// <http://en.wikipedia.org/wiki/Cubic_function> for other equations.
int cubicRoots(
    Float64List dst, int dstIndex, Float64List poly, double tMin, double tMax) {
  const double k1Div3 = 1.0 / 3.0;
  const double k1Div6 = 1.0 / 6.0;
  const double k1Div9 = 1.0 / 9.0;
  const double k1Div27 = 1.0 / 27.0;

  var nRoots = 0;
  final norm = poly[0];
  var a = poly[1];
  var b = poly[2];
  var c = poly[3];

  if (norm == 0.0) return quadRoots(dst, dstIndex, a, b, c, tMin, tMax);

  // Convert to a normalized form `x^3 + Ax^2 + Bx + C == 0`.
  a /= norm;
  b /= norm;
  c /= norm;

  // Substitute x = y - A/3 to eliminate quadric term `x^3 + px + q = 0`.
  final sa = a * a;
  final p = -k1Div9 * sa + k1Div3 * b;
  final q = (k1Div27 * sa - k1Div6 * b) * a + 0.5 * c;

  // Use Cardano's formula.
  final p3 = p * p * p;
  final dd = q * q + p3;

  // Resubstitution constant.
  final sub = -k1Div3 * a;

  if (isNearZero(dd)) {
    // One triple solution.
    if (isNearZero(q)) {
      dst[dstIndex] = sub;
      return (sub >= tMin && sub <= tMax) ? 1 : 0;
    }

    // One single and one double solution.
    final u = blCbrt(-q);
    nRoots = 2;

    dst[dstIndex] = sub + 2.0 * u;
    dst[dstIndex + 1] = sub - u;

    // Sort.
    if (dst[dstIndex] > dst[dstIndex + 1]) _swap(dst, dstIndex, dstIndex + 1);
  } else if (dd < 0.0) {
    // Three real solutions.
    final phi = k1Div3 * blAcos(-q / blSqrt(-p3));
    final t = 2.0 * blSqrt(-p);

    nRoots = 3;
    dst[dstIndex] = sub + t * blCos(phi);
    dst[dstIndex + 1] = sub - t * blCos(phi + BLMathConst.kPI_DIV_3);
    dst[dstIndex + 2] = sub - t * blCos(phi - BLMathConst.kPI_DIV_3);

    // Sort.
    if (dst[dstIndex] > dst[dstIndex + 1]) _swap(dst, dstIndex, dstIndex + 1);
    if (dst[dstIndex + 1] > dst[dstIndex + 2]) {
      _swap(dst, dstIndex + 1, dstIndex + 2);
    }
    if (dst[dstIndex] > dst[dstIndex + 1]) _swap(dst, dstIndex, dstIndex + 1);
  } else {
    // One real solution.
    final sqrtD = blSqrt(dd);
    final u = blCbrt(sqrtD - q);
    final v = -blCbrt(sqrtD + q);

    nRoots = 1;
    dst[dstIndex] = sub + u + v;
  }

  var n = 0;
  for (var i = 0; i < nRoots; i++) {
    final r = dst[dstIndex + i];
    if (r >= tMin && r <= tMax) dst[dstIndex + n++] = r;
  }
  return n;
}

@pragma('vm:prefer-inline')
void _swap(Float64List a, int i, int j) {
  final t = a[i];
  a[i] = a[j];
  a[j] = t;
}

/// `bl::Math`.
abstract final class Math {
  // mathconst_p.h
  static const double kPI = 3.14159265358979323846;
  static const double kPI_MUL_1p5 = 4.71238898038468985769;
  static const double kPI_MUL_2 = 6.28318530717958647692;
  static const double kPI_DIV_2 = 1.57079632679489661923;
  static const double kPI_DIV_3 = 1.04719755119659774615;
  static const double kPI_DIV_4 = 0.78539816339744830962;
  static const double kSQRT_0p5 = 0.70710678118654746172;
  static const double kSQRT_2 = 1.41421356237309504880;
  static const double kSQRT_3 = 1.73205080756887729353;
  static const double kAfter0 = 1e-40;
  static const double kBefore1 = 0.999999999999999889;
  static const double kANGLE_EPSILON = 1e-8;
  static const double kKAPPA = 0.55228474983;

  static final Float32List _f32 = Float32List(1);
  static final Uint32List _f32Bits = Uint32List.view(_f32.buffer);
  static final Float64List _f64 = Float64List(1);
  static final Uint32List _f64Bits = Uint32List.view(_f64.buffer);

  /// `float(x)` - rounds [x] to the nearest 32-bit float.
  static double f32(double x) {
    _f32[0] = x;
    return _f32[0];
  }

  /// `bl_bit_cast<uint32_t>(float(x))`.
  static int f32ToBits(double x) {
    _f32[0] = x;
    return _f32Bits[0];
  }

  /// `bl_bit_cast<float>(uint32_t(bits))`.
  static double f32FromBits(int bits) {
    _f32Bits[0] = bits;
    return _f32[0];
  }

  /// `bl_bit_cast<uint64_t>(x)`.
  static int f64ToBits(double x) {
    _f64[0] = x;
    return _f64Bits[0] | (_f64Bits[1] << 32);
  }

  /// `bl_bit_cast<double>(uint64_t(bits))`.
  static double f64FromBits(int bits) {
    _f64Bits[0] = bits;
    _f64Bits[1] = bits >>> 32;
    return _f64[0];
  }

  static const double inf = double.infinity;
  static const double nan = double.nan;

  /// `epsilon<float>()`.
  static const double epsilonF32 = 1e-8;

  /// `epsilon<double>()`.
  static const double epsilon = 1e-14;

  static bool isNaN(double x) => x.isNaN;
  static bool isInf(double x) => x.isInfinite;
  static bool isFinite(double x) => x.isFinite;

  static bool isNaN4(double a, double b, double c, double d) =>
      a.isNaN || b.isNaN || c.isNaN || d.isNaN;

  static bool isFinite4(double a, double b, double c, double d) =>
      a.isFinite && b.isFinite && c.isFinite && d.isFinite;

  static bool isNear(double x, double y, [double eps = epsilon]) =>
      (x - y).abs() <= eps;

  static bool isNearZero(double x, [double eps = epsilon]) => x.abs() <= eps;

  static bool isNearZeroPositive(double x, [double eps = epsilon]) =>
      x >= 0.0 && x <= eps;

  static bool isNearOne(double x, [double eps = epsilon]) =>
      isNear(x, 1.0, eps);

  static bool isBetween0And1(double x) => x >= 0.0 && x <= 1.0;

  /// `copy_sign(x, y)` (sign of -0.0 and NaN respected).
  static double copySign(double x, double y) {
    final int xb = f64ToBits(x) & 0x7FFFFFFFFFFFFFFF;
    final int yb = f64ToBits(y) & (1 << 63);
    return f64FromBits(xb | yb);
  }

  /// `cut_off(double x, bits)`.
  static double cutOff(double x, int bits) =>
      f64FromBits(f64ToBits(x) & ~((1 << bits) - 1));

  /// `cut_off(float x, bits)`.
  static double cutOffF32(double x, int bits) =>
      f32FromBits(f32ToBits(x) & ~((1 << bits) - 1) & 0xFFFFFFFF);

  static double madd(double x, double y, double a) => x * y + a;
  static double msub(double x, double y, double a) => x * y - a;

  /// `nearby(x)` (`rint()`: round half to even).
  static double nearby(double x) {
    if (!x.isFinite || x.abs() >= 4503599627370496.0) return x;
    final double r = x.roundToDouble();
    // `roundToDouble()` rounds half away from zero; fix ties to even.
    if ((r - x).abs() == 0.5 && (r % 2.0) != 0.0) {
      return copySign(r - copySign(1.0, x), x);
    }
    return r == 0.0 ? copySign(0.0, x) : r;
  }

  static double trunc(double x) => x.truncateToDouble();
  static double floor(double x) => x.floorToDouble();
  static double ceil(double x) => x.ceilToDouble();

  /// `nearby(float)`.
  static double nearbyF32(double x) => f32(nearby(x));

  /// `round(x)` - rounds half up.
  static double round(double x) {
    final double y = floor(x);
    return y + (x - y >= 0.5 ? 1.0 : 0.0);
  }

  /// `round(float)`.
  static double roundF32(double x) {
    final double y = floor(x);
    return f32(y + (f32(x - y) >= 0.5 ? 1.0 : 0.0));
  }

  /// `nearby_to_int(double)` (`cvtsd2si` / `lrint`, `int` result). Out of
  /// range values give `INT_MIN` like x86's integer indefinite value.
  static int nearbyToInt(double x) {
    final double r = nearby(x);
    if (!(r >= -2147483648.0 && r <= 2147483647.0)) return -2147483648;
    return r.toInt();
  }

  /// `trunc_to_int(double)` (`int(x)`; out of range is UB upstream, the
  /// port returns `INT_MIN` like `cvttsd2si`).
  static int truncToInt(double x) {
    if (!(x > -2147483649.0 && x < 2147483648.0)) return -2147483648;
    return x.toInt();
  }

  static int floorToInt(double x) {
    final int y = nearbyToInt(x);
    return y - (y.toDouble() > x ? 1 : 0);
  }

  static int ceilToInt(double x) {
    final int y = nearbyToInt(x);
    return y + (y.toDouble() < x ? 1 : 0);
  }

  static int roundToInt(double x) {
    final int y = nearbyToInt(x);
    return y + (y.toDouble() - x == -0.5 ? 1 : 0);
  }

  /// `nearby_to_int64(double)`; out of range gives `INT64_MIN`.
  static int nearbyToInt64(double x) {
    final double r = nearby(x);
    if (!(r >= -9223372036854775808.0 && r < 9223372036854775808.0)) {
      return -9223372036854775807 - 1;
    }
    return r.toInt();
  }

  static int truncToInt64(double x) {
    if (!(x >= -9223372036854775808.0 && x < 9223372036854775808.0)) {
      return -9223372036854775807 - 1;
    }
    return x.toInt();
  }

  static int floorToInt64(double x) {
    final int y = truncToInt64(x);
    return y - (y.toDouble() > x ? 1 : 0);
  }

  /// `ceil_to_int64(double)` - note upstream subtracts (`y - (y < x)`),
  /// which the port keeps.
  static int ceilToInt64(double x) {
    final int y = truncToInt64(x);
    return y - (y.toDouble() < x ? 1 : 0);
  }

  static int roundToInt64(double x) {
    final int y = nearbyToInt64(x);
    return y + (y.toDouble() - x == -0.5 ? 1 : 0);
  }

  static double frac(double x) => x - floor(x);

  /// `repeat(x, y)`.
  static double repeat(double x, double y) {
    double a = x;
    if (a >= y || a <= -y) a = fmod(a, y);
    if (a < 0.0) a += y;
    return a;
  }

  /// C's `fmod()` (result has the sign of [x]).
  static double fmod(double x, double y) {
    final double r = x.remainder(y);
    return r;
  }

  static double square(double x) => x * x;
  static double cube(double x) => x * x * x;

  static double pow(double x, double y) => blPow(x, y);
  static double sqrt(double x) => blSqrt(x);

  /// `cbrt(x)`.
  static double cbrt(double x) => blCbrt(x);

  /// `hypot(x, y)`.
  static double hypot(double x, double y) {
    x = x.abs();
    y = y.abs();
    if (x.isInfinite || y.isInfinite) return double.infinity;
    if (x.isNaN || y.isNaN) return double.nan;
    if (x < y) {
      final double t = x;
      x = y;
      y = t;
    }
    if (x == 0.0) return 0.0;
    final double r = y / x;
    return x * math.sqrt(1.0 + r * r);
  }

  static double sin(double x) => blSin(x);
  static double cos(double x) => blCos(x);
  static double tan(double x) => blTan(x);
  static double asin(double x) => math.asin(x);
  static double acos(double x) => blAcos(x);
  static double atan(double x) => math.atan(x);
  static double atan2(double y, double x) => blAtan2(y, x);

  /// `lerp(a, b, t)`.
  static double lerp(double a, double b, double t) => (a - t * a) + t * b;

  /// `lerp(a, b)`.
  static double lerpHalf(double a, double b) => 0.5 * a + 0.5 * b;

  /// `fast_lerp(a, b, t)`.
  static double fastLerp(double a, double b, double t) => a + t * (b - a);

  /// `fast_lerp(a, b)`.
  static double fastLerpHalf(double a, double b) => 0.5 * (a + b);

  /// `quad_roots(dst, a, b, c, t_min, t_max)`.
  static int quadRoots(List<double> dst, double a, double b, double c,
      double tMin, double tMax) {
    final double d = _maxD(b * b - 4.0 * a * c, 0.0);
    final double s = sqrt(d);
    final double q = -0.5 * (b + copySign(s, b));

    final double t0 = q / a;
    final double t1 = c / q;

    final double x0 = _min(t0, t1);
    final double x1 = _max(t1, t0);

    dst[0] = x0;
    int n = (x0 >= tMin && x0 <= tMax) ? 1 : 0;

    dst[n] = x1;
    n += (x1 > x0 && x1 >= tMin && x1 <= tMax) ? 1 : 0;
    return n;
  }

  /// `simplified_quad_roots(dst, a, b, c)`.
  static int simplifiedQuadRoots(
      List<double> dst, double a, double b, double c) {
    final double d = _maxD(b * b - 4.0 * a * c, 0.0);
    final double s = sqrt(d);
    final double q = -0.5 * (b + copySign(s, b));
    dst[0] = q / a;
    dst[1] = c / q;
    return 2;
  }

  /// `cubic_roots(dst, poly, t_min, t_max)` (math.cpp).
  static int cubicRoots(
      List<double> dst, List<double> poly, double tMin, double tMax) {
    const double k1Div3 = 1.0 / 3.0;
    const double k1Div6 = 1.0 / 6.0;
    const double k1Div9 = 1.0 / 9.0;
    const double k1Div27 = 1.0 / 27.0;

    int nRoots = 0;
    final double norm = poly[0];
    double a = poly[1];
    double b = poly[2];
    double c = poly[3];

    if (norm == 0.0) return quadRoots(dst, a, b, c, tMin, tMax);

    // Convert to a normalized form `x^3 + Ax^2 + Bx + C == 0`.
    a /= norm;
    b /= norm;
    c /= norm;

    // Substitute x = y - A/3 to eliminate quadric term `x^3 + px + q = 0`.
    final double sa = a * a;
    final double p = -k1Div9 * sa + k1Div3 * b;
    final double q = (k1Div27 * sa - k1Div6 * b) * a + 0.5 * c;

    // Use Cardano's formula.
    final double p3 = p * p * p;
    final double d = q * q + p3;

    // Resubstitution constant.
    final double sub = -k1Div3 * a;

    if (isNearZero(d)) {
      // One triple solution.
      if (isNearZero(q)) {
        dst[0] = sub;
        return (sub >= tMin && sub <= tMax) ? 1 : 0;
      }

      // One single and one double solution.
      final double u = cbrt(-q);
      nRoots = 2;
      dst[0] = sub + 2.0 * u;
      dst[1] = sub - u;

      // Sort.
      if (dst[0] > dst[1]) _swap(dst, 0, 1);
    } else if (d < 0.0) {
      // Three real solutions.
      final double phi = k1Div3 * acos(-q / sqrt(-p3));
      final double t = 2.0 * sqrt(-p);

      nRoots = 3;
      dst[0] = sub + t * cos(phi);
      dst[1] = sub - t * cos(phi + kPI_DIV_3);
      dst[2] = sub - t * cos(phi - kPI_DIV_3);

      // Sort.
      if (dst[0] > dst[1]) _swap(dst, 0, 1);
      if (dst[1] > dst[2]) _swap(dst, 1, 2);
      if (dst[0] > dst[1]) _swap(dst, 0, 1);
    } else {
      // One real solution.
      final double sqrtD = sqrt(d);
      final double u = cbrt(sqrtD - q);
      final double v = -cbrt(sqrtD + q);

      nRoots = 1;
      dst[0] = sub + u + v;
    }

    int n = 0;
    for (int i = 0; i < nRoots; i++) {
      if (dst[i] >= tMin && dst[i] <= tMax) dst[n++] = dst[i];
    }
    return n;
  }

  static void _swap(List<double> a, int i, int j) {
    final double t = a[i];
    a[i] = a[j];
    a[j] = t;
  }

  // `bl_min` / `bl_max` of upstream: `b < a ? b : a` / `a < b ? b : a`.
  static double _min(double a, double b) => b < a ? b : a;
  static double _max(double a, double b) => a < b ? b : a;

  static double _maxD(double a, double b) => a < b ? b : a;
}

/// Integer `bl_clamp()`.
int blClampInt(int x, int lo, int hi) => blMinInt(hi, blMaxInt(lo, x));
