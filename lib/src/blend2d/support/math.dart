// Port of blend2d/support/math_p.h, math.cpp and mathconst_p.h (bl::Math),
// scalar `double` functions. Overloads taking geometry types (`BLPoint`,
// `BLBox`, `BLRect`) belong to the geometry module and are not here.
//
// `float` versions: Dart has no 32-bit float arithmetic; [Math.f32] rounds
// a double to the nearest float (`float(x)`), which makes `float a * b`
// computed as `f32(a * b)` exact for products/sums of two floats.
//
// Rounding follows upstream's non-SSE fallbacks (`rint`, `trunc`, `floor`,
// `ceil`): the SSE2/SSE4.1 variants compute the same values. `cbrt()` and
// `hypot()` are not in dart:math; the port uses accurate implementations
// that may differ from the host libm in the last ulp.

import 'dart:math' as dm;
import 'dart:typed_data';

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

  static double pow(double x, double y) => dm.pow(x, y).toDouble();
  static double sqrt(double x) => dm.sqrt(x);

  /// `cbrt(x)`.
  static double cbrt(double x) {
    if (x == 0.0 || !x.isFinite) return x;
    final double ax = x.abs();
    double y = dm.pow(ax, 1.0 / 3.0).toDouble();
    // One Newton step fixes the error of `pow(x, 1/3)`.
    y = y - (y * y * y - ax) / (3.0 * y * y);
    return x < 0.0 ? -y : y;
  }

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
    return x * dm.sqrt(1.0 + r * r);
  }

  static double sin(double x) => dm.sin(x);
  static double cos(double x) => dm.cos(x);
  static double tan(double x) => dm.tan(x);
  static double asin(double x) => dm.asin(x);
  static double acos(double x) => dm.acos(x);
  static double atan(double x) => dm.atan(x);
  static double atan2(double y, double x) => dm.atan2(y, x);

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
    final double d = dm.max(b * b - 4.0 * a * c, 0.0);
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
    final double d = dm.max(b * b - 4.0 * a * c, 0.0);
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
}

/// `bl_min(a, b)` - upstream's `b < a ? b : a` (NaN and -0.0 behaviour
/// differs from `dart:math`'s `min`).
double blMin(double a, double b) => b < a ? b : a;

/// `bl_max(a, b)` - upstream's `a < b ? b : a`.
double blMax(double a, double b) => a < b ? b : a;

/// `bl_clamp(x, lo, hi)` - upstream's `bl_min(hi, bl_max(lo, x))` (a NaN
/// [x] gives [lo]).
double blClamp(double x, double lo, double hi) => blMin(hi, blMax(lo, x));

/// Integer `bl_min()`.
int blMinI(int a, int b) => b < a ? b : a;

/// Integer `bl_max()`.
int blMaxI(int a, int b) => a < b ? b : a;

/// Integer `bl_clamp()`.
int blClampI(int x, int lo, int hi) => blMinI(hi, blMaxI(lo, x));
