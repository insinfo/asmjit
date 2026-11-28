// Port of the data model of asmjit-testing/tests/asmjit_test_unicompiler.cpp:
// the random generators (asmjit-testing/commons/random.h and `DataGenInt`),
// the vector overlay (`VecOverlay`, `VecElementType`, `VecOpInfo`), the
// comparison/stringification helpers and the float helpers of the MulAdd
// section (also asmjit_test_unicompiler_sse2.cpp / _avx2fma.cpp).
//
// Dart has no `float` arithmetic: float32 values are held in doubles and every
// float32 operation of upstream is computed in double precision and rounded to
// float32. For +, -, *, / and sqrt this gives the correctly rounded float32
// result (53 >= 2 * 24 + 2 bits), i.e. the same as SSE/NEON single precision.
// The fused multiply-add of upstream (`std::fma`, `_mm_fmadd_ss/sd`) is
// computed exactly with integers ([fmaF32], [fmaF64]).
import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

// ujit::UniCompiler - Tests - Constants
// =====================================

const int kRandomSeed = 0x1234;
const int kTestIterCount = 1000;

// Float helpers
// =============

final Float32List _f32Box = Float32List(1);
final Uint32List _f32BoxU = _f32Box.buffer.asUint32List();
final Float64List _f64Box = Float64List(1);
final Int64List _f64BoxI = _f64Box.buffer.asInt64List();

/// `float(x)`: rounds a double to the nearest float32 (ties to even).
double f32Round(double x) {
  _f32Box[0] = x;
  return _f32Box[0];
}

int f32Bits(double x) {
  _f32Box[0] = x;
  return _f32BoxU[0];
}

double f32FromBits(int bits) {
  _f32BoxU[0] = bits;
  return _f32Box[0];
}

int f64Bits(double x) {
  _f64Box[0] = x;
  return _f64BoxI[0];
}

double f64FromBits(int bits) {
  _f64BoxI[0] = bits;
  return _f64Box[0];
}

/// `std::nearbyint()` in the default rounding mode (to nearest, ties to even).
double nearbyint(double x) {
  if (!x.isFinite || x == 0.0) return x;
  final t = x.truncateToDouble();
  final d = (x - t).abs();
  final away = x < 0.0 ? t - 1.0 : t + 1.0;
  if (d < 0.5) return t;
  if (d > 0.5) return away;
  return t % 2.0 == 0.0 ? t : away;
}

double _pow2(int n) => f64FromBits((n + 1023) << 52);

/// `std::ldexp()` for results that are representable (no rounding).
double _ldexpExact(double x, int n) {
  while (n > 1000) {
    x *= _pow2(1000);
    n -= 1000;
  }
  while (n < -1000) {
    x *= _pow2(-1000);
    n += 1000;
  }
  return x * _pow2(n);
}

bool _signBit(double x) => f64Bits(x) < 0;

/// Fused multiply-add `a * b + c` with a single rounding to a binary format
/// of [precision] bits whose smallest exponent of the least significant bit is
/// [lsbMin] and whose values are below `2^expLimit` (IEEE 754
/// fusedMultiplyAdd, round to nearest even).
double _fma(
    double a, double b, double c, int precision, int lsbMin, int expLimit) {
  if (a.isNaN || b.isNaN || c.isNaN) return double.nan;
  final sp = _signBit(a) != _signBit(b);
  if (a.isInfinite || b.isInfinite) {
    if (a == 0.0 || b == 0.0) return double.nan;
    if (c.isInfinite && _signBit(c) != sp) return double.nan;
    return sp ? double.negativeInfinity : double.infinity;
  }
  if (c.isInfinite) return c;

  (BigInt, int) decompose(double x) {
    final bits = f64Bits(x) & 0x7FFFFFFFFFFFFFFF;
    final exp = bits >>> 52;
    final frac = bits & 0xFFFFFFFFFFFFF;
    if (exp == 0) return (BigInt.from(frac), -1074);
    return (BigInt.from(frac | (1 << 52)), exp - 1075);
  }

  final (ma, ea) = decompose(a);
  final (mb, eb) = decompose(b);
  final (mc, ec) = decompose(c);
  final sc = _signBit(c);
  final mp = ma * mb;
  final ep = ea + eb;

  if (mp == BigInt.zero && mc == BigInt.zero) {
    // Exact zero: -0 only when both addends are -0.
    return sp && sc ? -0.0 : 0.0;
  }

  final e = math.min(ep, ec);
  final p = (sp ? -mp : mp) << (ep - e);
  final q = (sc ? -mc : mc) << (ec - e);
  final s = p + q;
  if (s == BigInt.zero) return 0.0;

  final neg = s.isNegative;
  final m = s.abs();
  var lsb = e + m.bitLength - precision;
  if (lsb < lsbMin) lsb = lsbMin;
  final shift = lsb - e;
  BigInt r;
  if (shift > 0) {
    r = m >> shift;
    final rem = m - (r << shift);
    final half = BigInt.one << (shift - 1);
    final cmp = rem.compareTo(half);
    if (cmp > 0 || (cmp == 0 && r.isOdd)) r += BigInt.one;
  } else {
    r = m << -shift;
  }
  if (r.bitLength + lsb > expLimit) {
    return neg ? double.negativeInfinity : double.infinity;
  }
  final v = _ldexpExact(r.toDouble(), lsb);
  return neg ? -v : v;
}

/// `std::fma(float, float, float)` / `_mm_fmadd_ss()`.
double fmaF32(double a, double b, double c) => _fma(a, b, c, 24, -149, 128);

/// `std::fma(double, double, double)` / `_mm_fmadd_sd()`.
double fmaF64(double a, double b, double c) => _fma(a, b, c, 53, -1074, 1024);

/// The float type `T` of the templated reference operations (`float` or
/// `double`) with the MulAdd helpers of upstream (`fadd`, `fsub`, ...,
/// `fmadd_nofma_ref`, `fmadd_fma_ref`, `fsign`, `fxor`).
final class FloatT {
  final bool isF32;
  const FloatT._(this.isF32);

  static const FloatT f32 = FloatT._(true);
  static const FloatT f64 = FloatT._(false);

  VecElementType get elementType =>
      isF32 ? VecElementType.float32 : VecElementType.float64;

  /// Size of the element in bytes (`sizeof(T)`).
  int get size => isF32 ? 4 : 8;

  /// Rounds [x] to `T`.
  double r(double x) => isF32 ? f32Round(x) : x;

  /// `half_minus_1ulp_const<T>::value`.
  double get halfMinus1Ulp =>
      isF32 ? f32Round(0.49999997) : 0.49999999999999994;

  double fadd(double a, double b) => r(a + b);
  double fsub(double a, double b) => r(a - b);
  double fmul(double a, double b) => r(a * b);
  double fdiv(double a, double b) => r(a / b);
  double fsqrt(double a) => r(math.sqrt(a));

  /// `fmadd_nofma_ref()`: a multiplication and an addition, each rounded
  /// (`_mm_add_ss(_mm_mul_ss(a, b), c)` on x86).
  double fmaddNofmaRef(double a, double b, double c) => fadd(fmul(a, b), c);

  /// `fmadd_fma_ref()`: `std::fma()` (`_mm_fmadd_ss/sd()` on x86).
  double fmaddFmaRef(double a, double b, double c) =>
      isF32 ? fmaF32(a, b, c) : fmaF64(a, b, c);

  /// `fsign()`: the sign bit of [a] as a float.
  double fsign(double a) => isF32
      ? f32FromBits(f32Bits(a) & 0x80000000)
      : f64FromBits(f64Bits(a) & (1 << 63));

  /// `fxor()`: [a] XOR [b] at the bit level.
  double fxor(double a, double b) => isF32
      ? f32FromBits(f32Bits(a) ^ f32Bits(b))
      : f64FromBits(f64Bits(a) ^ f64Bits(b));
}

// TestUtils::Random (asmjit-testing/commons/random.h)
// ===================================================

/// A pseudo random number generator based on a paper by Sebastiano Vigna
/// (xorshift128+), as `TestUtils::Random`.
final class TestRandom {
  static const int kStep1Shl = 23;
  static const int kStep2Shr = 18;
  static const int kStep3Shr = 5;

  int _s0 = 0;
  int _s1 = 0;

  TestRandom([int seed = 0]) {
    reset(seed);
  }

  void reset([int seed = 0]) {
    // The number is arbitrary, it means nothing.
    const kZeroSeed = 0x1F0A2BE71D163FA0;

    // Generate the state data by using splitmix64.
    final state = [0, 0];
    for (var i = 0; i < 2; i++) {
      seed += 0x9E3779B97F4A7C15;
      var x = seed;
      x = (x ^ (x >>> 30)) * 0xBF58476D1CE4E5B9;
      x = (x ^ (x >>> 27)) * 0x94D049BB133111EB;
      x = x ^ (x >>> 31);
      state[i] = x != 0 ? x : kZeroSeed;
    }
    _s0 = state[0];
    _s1 = state[1];
  }

  int nextUint32() => nextUint64() >>> 32;

  int nextUint64() {
    var x = _s0;
    var y = _s1;

    x ^= x << kStep1Shl;
    y ^= y >>> kStep3Shr;
    x ^= x >>> kStep2Shr;
    x ^= y;

    _s0 = y;
    _s1 = x;
    return x + y;
  }

  double nextDouble() {
    const kMantissaShift = 64 - 52;
    const kExpMsk = 0x3FF0000000000000;

    final u = (nextUint64() >>> kMantissaShift) | kExpMsk;
    return f64FromBits(u) - 1.0;
  }
}

// ujit::UniCompiler - Tests - SIMD - Data Generators & Constraints
// ================================================================

/// Data generator, which is used to fill the content of SIMD registers.
final class DataGenInt {
  final TestRandom rng;
  int step = 0;

  DataGenInt(int seed) : rng = TestRandom(seed);

  int nextUint64() {
    if (++step >= 256) {
      step = 0;
    }

    // NOTE: Nothing really elaborate - sometimes we want to test also numbers
    // that random number generators won't return often, so we hardcode some.
    switch (step) {
      case 0:
        return 0;
      case 1:
        return 0;
      case 2:
        return 0;
      case 6:
        return 1;
      case 7:
        return 0;
      case 10:
        return 0;
      case 11:
        return 0xFF;
      case 15:
        return 0xFFFF;
      case 17:
        return 0xFFFFFFFF;
      case 21:
        return 0xFFFFFFFFFFFFFFFF;
      case 24:
        return 1;
      case 40:
        return 0xFF;
      case 55:
        return 0x8080808080808080;
      case 66:
        return 0x80000080;
      case 69:
        return 1;
      case 79:
        return 0x7F;
      case 122:
        return 0xFFFF;
      case 123:
        return 0xFFFF;
      case 124:
        return 0xFFFF;
      case 127:
        return 1;
      case 130:
        return 0xFF;
      case 142:
        return 0x7FFF;
      case 143:
        return 0x7FFF;
      case 144:
        return 0;
      case 145:
        return 0x7FFF;
      default:
        return rng.nextUint64();
    }
  }

  /// Returns a float32 value (held in a double).
  double nextFloat32() {
    if (++step >= 256) {
      step = 0;
    }

    switch (step) {
      case 0:
        return 0.0;
      case 1:
        return 0.0;
      case 2:
        return 0.0;
      case 6:
        return 1.0;
      case 7:
        return 0.0;
      case 10:
        return f32Round(0.00001);
      case 11:
        return 2.0;
      case 12:
        return double.negativeInfinity;
      case 15:
        return 3.0;
      case 17:
        return 256.0;
      case 21:
        return 0.5;
      case 23:
        return double.nan;
      case 24:
        return 0.25;
      case 27:
        return double.nan;
      case 29:
        return double.infinity;
      case 31:
        return double.nan;
      case 35:
        return double.nan;
      case 40:
        return f32Round(5.12323);
      case 45:
        return double.negativeInfinity;
      case 55:
        return 100.5;
      case 66:
        return f32Round(0.1);
      case 69:
        return f32Round(0.2);
      case 79:
        return f32Round(0.3);
      case 89:
        return -13005961.0;
      case 99:
        return double.negativeInfinity;
      case 100:
      case 102:
      case 104:
      case 106:
      case 108:
        return f32Round(rng.nextDouble());
      case 110:
      case 112:
      case 114:
      case 116:
      case 118:
        return -f32Round(rng.nextDouble());
      case 122:
        return f32Round(10.3);
      case 123:
        return f32Round(20.3);
      case 124:
        return f32Round(-100.3);
      case 127:
        return f32Round(1.3);
      case 130:
        return double.nan;
      case 135:
        return double.negativeInfinity;
      case 142:
        return 1.0;
      case 143:
        return 1.5;
      case 144:
        return 2.0;
      case 145:
        return double.infinity;
      case 155:
        return -1.5;
      case 165:
        return -0.5;
      case 175:
        return -1.0;
      case 245:
        return 2.5;

      default:
        final sign = rng.nextUint32() < 0x7FFFFFF ? 1.0 : -1.0;
        // C++ evaluates `rng.next_double() * double(rng.next_uint32() & ...)`
        // left to right (clang).
        final d = rng.nextDouble();
        final u = rng.nextUint32() & 0xFFFFFF;
        return f32Round(d * u.toDouble()) * sign;
    }
  }

  double nextFloat64() {
    if (++step >= 256) {
      step = 0;
    }

    switch (step) {
      case 0:
        return 0.0;
      case 1:
        return 0.0;
      case 2:
        return 0.0;
      case 6:
        return 1.0;
      case 7:
        return 0.0;
      case 10:
        return 0.00001;
      case 11:
        return 2.0;
      case 12:
        return double.negativeInfinity;
      case 15:
        return 3.0;
      case 17:
        return 256.0;
      case 21:
        return 0.5;
      case 23:
        return double.nan;
      case 24:
        return 0.25;
      case 27:
        return double.nan;
      case 29:
        return double.infinity;
      case 31:
        return double.nan;
      case 35:
        return double.nan;
      case 40:
        return 5.12323;
      case 45:
        return double.negativeInfinity;
      case 55:
        return 100.5;
      case 66:
        return 0.1;
      case 69:
        return 0.2;
      case 79:
        return 0.3;
      case 80:
        return 4503599627370495.5;
      case 99:
        return double.negativeInfinity;
      case 100:
      case 102:
      case 104:
      case 106:
      case 108:
        return rng.nextDouble();
      case 110:
      case 112:
      case 114:
      case 116:
      case 118:
        return -rng.nextDouble();
      case 122:
        return 10.3;
      case 123:
        return 20.3;
      case 124:
        return -100.3;
      case 125:
        return 4503599627370496.0;
      case 127:
        return 1.3;
      case 130:
        return double.nan;
      case 135:
        return double.negativeInfinity;
      case 142:
        return 1.0;
      case 143:
        return 1.5;
      case 144:
        return 2.0;
      case 145:
        return double.infinity;
      case 155:
        return -1.5;
      case 165:
        return -0.5;
      case 175:
        return -1.0;
      case 245:
        return 2.5;
      case 248:
        return -4503599627370495.5;

      default:
        final sign = rng.nextUint32() < 0x7FFFFFF ? 1.0 : -1.0;
        final d = rng.nextDouble();
        final u = rng.nextUint32() & 0x3FFFFFFF;
        return (d * u.toDouble()) * sign;
    }
  }
}

// ujit::UniCompiler - Tests - SIMD - Vector Overlay
// =================================================

enum VecElementType {
  int8,
  int16,
  int32,
  int64,
  uint8,
  uint16,
  uint32,
  uint64,
  float32,
  float64;

  /// `sizeof(T)`.
  int get size => switch (this) {
        int8 || uint8 => 1,
        int16 || uint16 => 2,
        int32 || uint32 || float32 => 4,
        int64 || uint64 || float64 => 8,
      };

  bool get isSigned =>
      this == int8 || this == int16 || this == int32 || this == int64;

  /// `std::numeric_limits<T>::lowest()` of an integer type (uint64 max is
  /// held as -1).
  int get minValue => switch (this) {
        int8 => -0x80,
        int16 => -0x8000,
        int32 => -0x80000000,
        int64 => -0x8000000000000000,
        _ => 0,
      };

  /// `std::numeric_limits<T>::max()` of an integer type (uint64 max is held
  /// as -1).
  int get maxValue => switch (this) {
        int8 => 0x7F,
        int16 => 0x7FFF,
        int32 => 0x7FFFFFFF,
        int64 => 0x7FFFFFFFFFFFFFFF,
        uint8 => 0xFF,
        uint16 => 0xFFFF,
        uint32 => 0xFFFFFFFF,
        uint64 => -1,
        _ => throw StateError('not an integer type'),
      };

  /// `T(x)` of an integer type (uint64 values are held as int64 bits).
  int cast(int x) => switch (this) {
        int8 => x.toSigned(8),
        int16 => x.toSigned(16),
        int32 => x.toSigned(32),
        uint8 => x & 0xFF,
        uint16 => x & 0xFFFF,
        uint32 => x & 0xFFFFFFFF,
        int64 || uint64 => x,
        _ => throw StateError('not an integer type'),
      };

  /// `a < b` for values of this integer type.
  bool lt(int a, int b) => this == uint64
      ? (a ^ 0x8000000000000000) < (b ^ 0x8000000000000000)
      : a < b;
}

/// `VecOpInfo`: the element types of the result and the arguments of an op.
/// Missing arguments are `VecElementType(0)` (int8), as in upstream.
final class VecOpInfo {
  final VecElementType ret;
  final VecElementType arg0;
  final VecElementType arg1;
  final VecElementType arg2;

  const VecOpInfo(this.ret, this.arg0,
      [this.arg1 = VecElementType.int8, this.arg2 = VecElementType.int8]);

  VecElementType arg(int i) => switch (i) {
        0 => arg0,
        1 => arg1,
        _ => arg2,
      };
}

/// `VecOverlay<kW>`: [w] bytes viewed as vectors of every element type.
final class VecOverlay {
  final int w;
  final Uint8List u8;
  final Int8List i8;
  final Uint16List u16;
  final Int16List i16;
  final Uint32List u32;
  final Int32List i32;

  /// 64-bit elements; uint64 values are held as int64 bits.
  final Int64List i64;
  final Float32List f32;
  final Float64List f64;

  VecOverlay._(this.w, this.u8)
      : i8 = u8.buffer.asInt8List(u8.offsetInBytes, w),
        u16 = u8.buffer.asUint16List(u8.offsetInBytes, w ~/ 2),
        i16 = u8.buffer.asInt16List(u8.offsetInBytes, w ~/ 2),
        u32 = u8.buffer.asUint32List(u8.offsetInBytes, w ~/ 4),
        i32 = u8.buffer.asInt32List(u8.offsetInBytes, w ~/ 4),
        i64 = u8.buffer.asInt64List(u8.offsetInBytes, w ~/ 8),
        f32 = u8.buffer.asFloat32List(u8.offsetInBytes, w ~/ 4),
        f64 = u8.buffer.asFloat64List(u8.offsetInBytes, w ~/ 8);

  /// A zeroed vector of [w] bytes (`VecOverlay<kW> out{}`).
  factory VecOverlay(int w) => VecOverlay._(w, Uint8List(w));

  /// A vector over native memory (16-byte aligned), passed to JIT code.
  factory VecOverlay.native(Pointer<Uint8> p, int w) =>
      VecOverlay._(w, p.asTypedList(w));

  void clear() => u8.fillRange(0, w, 0);

  void copyFrom(VecOverlay other) => u8.setAll(0, other.u8);

  /// `copy_16b_from()`.
  void copy16bFrom(VecOverlay other) {
    i64[0] = other.i64[0];
    i64[1] = other.i64[1];
  }

  /// `get<T>(index)` of an integer type.
  int get(VecElementType t, int i) => switch (t) {
        VecElementType.int8 => i8[i],
        VecElementType.int16 => i16[i],
        VecElementType.int32 => i32[i],
        VecElementType.int64 => i64[i],
        VecElementType.uint8 => u8[i],
        VecElementType.uint16 => u16[i],
        VecElementType.uint32 => u32[i],
        VecElementType.uint64 => i64[i],
        _ => throw StateError('float element'),
      };

  /// `set<T>(index, value)` of an integer type (truncates like `T(value)`).
  void set(VecElementType t, int i, int v) {
    switch (t) {
      case VecElementType.int8:
        i8[i] = v;
      case VecElementType.int16:
        i16[i] = v;
      case VecElementType.int32:
        i32[i] = v;
      case VecElementType.int64:
        i64[i] = v;
      case VecElementType.uint8:
        u8[i] = v;
      case VecElementType.uint16:
        u16[i] = v;
      case VecElementType.uint32:
        u32[i] = v;
      case VecElementType.uint64:
        i64[i] = v;
      default:
        throw StateError('float element');
    }
  }

  /// `get<T>(index)` of a float type.
  double getF(FloatT t, int i) => t.isF32 ? f32[i] : f64[i];

  /// `set<T>(index, value)` of a float type.
  void setF(FloatT t, int i, double v) {
    if (t.isF32) {
      f32[i] = v;
    } else {
      f64[i] = v;
    }
  }
}

/// `vec_eq()` without an element type: a byte comparison.
bool vecEqBytes(VecOverlay a, VecOverlay b) {
  for (var i = 0; i < a.w; i++) {
    if (a.u8[i] != b.u8[i]) return false;
  }
  return true;
}

/// `float_eq()`.
bool floatEq(double a, double b) => a == b || (a.isNaN && b.isNaN);

/// `vec_eq()` with an element type: floats compare equal when both are NaN.
bool vecEq(VecOverlay a, VecOverlay b, VecElementType elementType) {
  if (elementType == VecElementType.float32) {
    final count = a.w ~/ 4;
    for (var i = 0; i < count; i++) {
      if (!floatEq(a.f32[i], b.f32[i])) {
        return false;
      }
    }
    return true;
  } else if (elementType == VecElementType.float64) {
    final count = a.w ~/ 8;
    for (var i = 0; i < count; i++) {
      if (!floatEq(a.f64[i], b.f64[i])) {
        return false;
      }
    }
    return true;
  } else {
    return vecEqBytes(a, b);
  }
}

String _u64String(int v) => BigInt.from(v).toUnsigned(64).toString();

/// `vec_stringify()`.
String vecStringify(VecOverlay vec, VecElementType elementType) {
  final w = vec.w;
  final List<String> items = switch (elementType) {
    VecElementType.int8 => [for (var i = 0; i < w; i++) '${vec.i8[i]}'],
    VecElementType.int16 => [for (var i = 0; i < w ~/ 2; i++) '${vec.i16[i]}'],
    VecElementType.int32 => [for (var i = 0; i < w ~/ 4; i++) '${vec.i32[i]}'],
    VecElementType.int64 => [for (var i = 0; i < w ~/ 8; i++) '${vec.i64[i]}'],
    VecElementType.uint8 => [for (var i = 0; i < w; i++) '${vec.u8[i]}'],
    VecElementType.uint16 => [for (var i = 0; i < w ~/ 2; i++) '${vec.u16[i]}'],
    VecElementType.uint32 => [for (var i = 0; i < w ~/ 4; i++) '${vec.u32[i]}'],
    VecElementType.uint64 => [
        for (var i = 0; i < w ~/ 8; i++) _u64String(vec.i64[i])
      ],
    VecElementType.float32 => [
        for (var i = 0; i < w ~/ 4; i++) vec.f32[i].toStringAsFixed(20)
      ],
    VecElementType.float64 => [
        for (var i = 0; i < w ~/ 8; i++) vec.f64[i].toStringAsFixed(20)
      ],
  };
  return '{${items.join(', ')}}';
}

// Constraints
// ===========

/// Some SIMD operations are constrained, especially those higher level. So,
/// to successfully test these we have to model the constraints in a way that
/// the SIMD instruction we test actually gets the correct input. Note that a
/// constraint doesn't have to be always range based, it could be anything.
abstract class Constraint {
  const Constraint();
  void apply(VecOverlay v);
}

/// `ConstraintNone`.
final class ConstraintNone extends Constraint {
  const ConstraintNone();

  @override
  void apply(VecOverlay v) {}
}

/// `ConstraintBase<ElementT, Derived>`: applies [applyOne] to every element.
abstract class ConstraintBase extends Constraint {
  final VecElementType elementType;
  const ConstraintBase(this.elementType);

  int applyOne(int x);

  @override
  void apply(VecOverlay v) {
    for (var i = 0; i < v.w ~/ elementType.size; i++) {
      v.set(elementType, i, applyOne(v.get(elementType, i)));
    }
  }
}

int _clamp(int x, int lo, int hi) => x < lo ? lo : (hi < x ? hi : x);

/// `ConstraintRangeU8<kMin, kMax>`: as upstream, its elements are uint16
/// (`ConstraintBase<uint16_t, ...>`) passed through `apply_one(uint8_t)`.
final class ConstraintRangeU8 extends ConstraintBase {
  final int min;
  final int max;
  const ConstraintRangeU8(this.min, this.max) : super(VecElementType.uint16);

  @override
  int applyOne(int x) => _clamp(x & 0xFF, min, max);
}

/// `ConstraintRangeU16<kMin, kMax>`.
final class ConstraintRangeU16 extends ConstraintBase {
  final int min;
  final int max;
  const ConstraintRangeU16(this.min, this.max) : super(VecElementType.uint16);

  @override
  int applyOne(int x) => _clamp(x, min, max);
}

/// `ConstraintRangeU32<kMin, kMax>`.
final class ConstraintRangeU32 extends ConstraintBase {
  final int min;
  final int max;
  const ConstraintRangeU32(this.min, this.max) : super(VecElementType.uint32);

  @override
  int applyOne(int x) => _clamp(x, min, max);
}

// ujit::UniCompiler - Tests - SIMD - Utilities
// ============================================

void fillRandomBytes(DataGenInt dg, VecOverlay dst) {
  for (var i = 0; i < dst.w ~/ 8; i++) {
    dst.i64[i] = dg.nextUint64();
  }
}

void fillRandomF32(DataGenInt dg, VecOverlay dst) {
  for (var i = 0; i < dst.w ~/ 4; i++) {
    dst.f32[i] = dg.nextFloat32();
  }
}

void fillRandomF64(DataGenInt dg, VecOverlay dst) {
  for (var i = 0; i < dst.w ~/ 8; i++) {
    dst.f64[i] = dg.nextFloat64();
  }
}

void fillRandomData(DataGenInt dg, VecOverlay dst, VecElementType elementType) {
  switch (elementType) {
    case VecElementType.float32:
      fillRandomF32(dg, dst);
    case VecElementType.float64:
      fillRandomF64(dg, dst);
    default:
      fillRandomBytes(dg, dst);
  }
}
