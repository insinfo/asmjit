// Port of the reference ("Generic Operations") section of
// asmjit-testing/tests/asmjit_test_unicompiler.cpp, line by line: every
// `vec_op_xxx` / `scalar_op_xxx` struct is a function that computes the
// expected vector. Templated ops take the element type `T` ([VecElementType]
// for integers, [FloatT] for floats). The 256/512-bit layouts are exactly
// those of upstream (including the index arithmetic of the conversions).
import 'package:asmjit/asmjit.dart';

import 'upstream_unicompiler_data.dart';

typedef VVOp = VecOverlay Function(VecOverlay a);
typedef VVIOp = VecOverlay Function(VecOverlay a, int imm);
typedef VVVOp = VecOverlay Function(VecOverlay a, VecOverlay b);
typedef VVVIOp = VecOverlay Function(VecOverlay a, VecOverlay b, int imm);
typedef VVVVOp = VecOverlay Function(VecOverlay a, VecOverlay b, VecOverlay c);

typedef _VE = VecElementType;

// ujit::UniCompiler - Tests - SIMD - Float To Int - Machine Behavior
// ==================================================================

const int _int32Min = -0x80000000;
const int _int32Max = 0x7FFFFFFF;

/// `cvt_float_to_int_trunc<behavior, int32_t, FloatT>()`.
int cvtFloatToIntTrunc(
    FloatToIntOutsideRangeBehavior behavior, FloatT t, double x) {
  const minValue = _int32Min;
  const maxValue = _int32Max;
  const zero = 0;

  if (x.isNaN) {
    return behavior == FloatToIntOutsideRangeBehavior.smallestValue
        ? minValue
        : zero;
  }

  if (x < t.r(minValue.toDouble())) {
    return minValue;
  }

  if (x > t.r(maxValue.toDouble())) {
    return behavior == FloatToIntOutsideRangeBehavior.smallestValue
        ? minValue
        : maxValue;
  }

  // `IntT(x)`; for float, x == 2^31 passes the checks above (undefined in
  // C++); the random data never produces it.
  return x.truncate().toSigned(32);
}

/// `cvt_float_to_int_round<behavior, int32_t, FloatT>()`.
int cvtFloatToIntRound(
    FloatToIntOutsideRangeBehavior behavior, FloatT t, double x) {
  const minValue = _int32Min;
  const maxValue = _int32Max;
  const zero = 0;

  if (x.isNaN) {
    return behavior == FloatToIntOutsideRangeBehavior.smallestValue
        ? minValue
        : zero;
  }

  if (x < t.r(minValue.toDouble())) {
    return minValue;
  }

  if (x > t.r(maxValue.toDouble())) {
    return behavior == FloatToIntOutsideRangeBehavior.smallestValue
        ? minValue
        : maxValue;
  }

  return nearbyint(x).toInt().toSigned(32);
}

// ujit::UniCompiler - Tests - Generic Operations
// ==============================================

int saturateI16ToI8(int x) => x < -128 ? -128 : (x > 127 ? 127 : x & 0xFF);

int saturateI16ToU8(int x) => x < 0x00 ? 0x00 : (x > 0xFF ? 0xFF : x & 0xFF);

int saturateI32ToI16(int x) =>
    x < -32768 ? -32768 : (x > 32767 ? 32767 : x & 0xFFFF);

int saturateI32ToU16(int x) =>
    x < 0x0000 ? 0x0000 : (x > 0xFFFF ? 0xFFFF : x & 0xFFFF);

/// `op_each_vv<T, Derived>` for integers.
VVOp opEachVV(_VE t, int Function(int a) applyOne) => (a) {
      final out = VecOverlay(a.w);
      for (var i = 0; i < a.w ~/ t.size; i++) {
        out.set(t, i, applyOne(a.get(t, i)));
      }
      return out;
    };

/// `op_each_vv<T, Derived>` for floats.
VVOp opEachVVF(FloatT t, double Function(double a) applyOne) => (a) {
      final out = VecOverlay(a.w);
      for (var i = 0; i < a.w ~/ t.size; i++) {
        out.setF(t, i, applyOne(a.getF(t, i)));
      }
      return out;
    };

/// `op_each_vvi<T, Derived>`.
VVIOp opEachVVI(_VE t, int Function(int a, int imm) applyOne) => (a, imm) {
      final out = VecOverlay(a.w);
      for (var i = 0; i < a.w ~/ t.size; i++) {
        out.set(t, i, applyOne(a.get(t, i), imm));
      }
      return out;
    };

/// `op_each_vvv<T, Derived>` for integers.
VVVOp opEachVVV(_VE t, int Function(int a, int b) applyOne) => (a, b) {
      final out = VecOverlay(a.w);
      for (var i = 0; i < a.w ~/ t.size; i++) {
        out.set(t, i, applyOne(a.get(t, i), b.get(t, i)));
      }
      return out;
    };

/// `op_each_vvv<T, Derived>` for floats.
VVVOp opEachVVVF(FloatT t, double Function(double a, double b) applyOne) =>
    (a, b) {
      final out = VecOverlay(a.w);
      for (var i = 0; i < a.w ~/ t.size; i++) {
        out.setF(t, i, applyOne(a.getF(t, i), b.getF(t, i)));
      }
      return out;
    };

/// `op_each_vvv<T, Derived>` of a float comparison: `apply_one()` returns
/// `cmp_result<T>::Result` (uint32 / uint64), stored as that type.
VVVOp opEachVVVFCmp(FloatT t, bool Function(double a, double b) applyOne) =>
    (a, b) {
      final out = VecOverlay(a.w);
      final rt = t.isF32 ? _VE.uint32 : _VE.uint64;
      for (var i = 0; i < a.w ~/ t.size; i++) {
        out.set(rt, i, cmpResultMake(applyOne(a.getF(t, i), b.getF(t, i))));
      }
      return out;
    };

/// `op_each_vvvv<T, Derived>` for integers.
VVVVOp opEachVVVV(_VE t, int Function(int a, int b, int c) applyOne) =>
    (a, b, c) {
      final out = VecOverlay(a.w);
      for (var i = 0; i < a.w ~/ t.size; i++) {
        out.set(t, i, applyOne(a.get(t, i), b.get(t, i), c.get(t, i)));
      }
      return out;
    };

/// `op_each_vvvv<T, Derived>` for floats.
VVVVOp opEachVVVVF(
        FloatT t, double Function(double a, double b, double c) applyOne) =>
    (a, b, c) {
      final out = VecOverlay(a.w);
      for (var i = 0; i < a.w ~/ t.size; i++) {
        out.setF(t, i, applyOne(a.getF(t, i), b.getF(t, i), c.getF(t, i)));
      }
      return out;
    };

/// `op_scalar_vv<kB, T, Derived>`.
VVOp opScalarVV(ScalarOpBehavior kB, FloatT t, double Function(double a) f) =>
    (a) {
      final out = VecOverlay(a.w);
      if (kB == ScalarOpBehavior.preservingVec128) {
        out.copy16bFrom(a);
      }
      out.setF(t, 0, f(a.getF(t, 0)));
      return out;
    };

/// `op_scalar_vvi<kB, T, Derived>`.
VVIOp opScalarVVI(
        ScalarOpBehavior kB, FloatT t, double Function(double a, int imm) f) =>
    (a, imm) {
      final out = VecOverlay(a.w);
      if (kB == ScalarOpBehavior.preservingVec128) {
        out.copy16bFrom(a);
      }
      out.setF(t, 0, f(a.getF(t, 0), imm));
      return out;
    };

/// `op_scalar_vvv<kB, T, Derived>`.
VVVOp opScalarVVV(
        ScalarOpBehavior kB, FloatT t, double Function(double a, double b) f) =>
    (a, b) {
      final out = VecOverlay(a.w);
      if (kB == ScalarOpBehavior.preservingVec128) {
        out.copy16bFrom(a);
      }
      out.setF(t, 0, f(a.getF(t, 0), b.getF(t, 0)));
      return out;
    };

/// `op_scalar_vvvv<kB, T, Derived>`.
VVVVOp opScalarVVVV(ScalarOpBehavior kB, FloatT t,
        double Function(double a, double b, double c) f) =>
    (a, b, c) {
      final out = VecOverlay(a.w);
      if (kB == ScalarOpBehavior.preservingVec128) {
        out.copy16bFrom(a);
      }
      out.setF(t, 0, f(a.getF(t, 0), b.getF(t, 0), c.getF(t, 0)));
      return out;
    };

// ujit::UniCompiler - Tests - Generic Operations - VV
// ===================================================

final VVOp vecOpMov = opEachVV(_VE.uint32, (a) => a);

VecOverlay vecOpMovU64(VecOverlay a) {
  final out = VecOverlay(a.w);
  out.i64[0] = a.i64[0];
  return out;
}

VecOverlay vecOpBroadcastU8(VecOverlay a) {
  final out = VecOverlay(a.w);
  for (var i = 0; i < a.w; i++) {
    out.u8[i] = a.u8[0];
  }
  return out;
}

VecOverlay vecOpBroadcastU16(VecOverlay a) {
  final out = VecOverlay(a.w);
  for (var i = 0; i < a.w ~/ 2; i++) {
    out.u16[i] = a.u16[0];
  }
  return out;
}

VecOverlay vecOpBroadcastU32(VecOverlay a) {
  final out = VecOverlay(a.w);
  for (var i = 0; i < a.w ~/ 4; i++) {
    out.u32[i] = a.u32[0];
  }
  return out;
}

VecOverlay vecOpBroadcastU64(VecOverlay a) {
  final out = VecOverlay(a.w);
  for (var i = 0; i < a.w ~/ 8; i++) {
    out.i64[i] = a.i64[0];
  }
  return out;
}

VecOverlay vecOpBroadcastU128(VecOverlay a) {
  final out = VecOverlay(a.w);
  for (var i = 0; i < a.w ~/ 8; i += 2) {
    out.i64[i + 0] = a.i64[0];
    out.i64[i + 1] = a.i64[1];
  }
  return out;
}

VecOverlay vecOpBroadcastU256(VecOverlay a) {
  final out = VecOverlay(a.w);
  if (a.w < 32) {
    out.copyFrom(a);
  } else {
    for (var i = 0; i < a.w ~/ 8; i += 4) {
      out.i64[i + 0] = a.i64[0];
      out.i64[i + 1] = a.i64[1];
      out.i64[i + 2] = a.i64[2];
      out.i64[i + 3] = a.i64[3];
    }
  }
  return out;
}

/// `vec_op_abs<T>`: `a < 0 ? T(cast_uint(T(0)) - cast_uint(a)) : a`.
VVOp vecOpAbs(_VE t) => opEachVV(t, (a) => a < 0 ? t.cast(0 - a) : a);

/// `vec_op_neg<T>`.
VVOp vecOpNeg(_VE t) => opEachVV(t, (a) => t.cast(0 - a));

/// `vec_op_not<T>`.
VVOp vecOpNot(_VE t) => opEachVV(t, (a) => t.cast(~a));

VecOverlay vecOpCvtI8LoToI16(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 8; k++) {
      out.i16[off ~/ 2 + k] = a.i8[off ~/ 2 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtI8HiToI16(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 8; k++) {
      out.i16[off ~/ 2 + k] = a.i8[kW ~/ 2 + off ~/ 2 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtU8LoToU16(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 8; k++) {
      out.u16[off ~/ 2 + k] = a.u8[off ~/ 2 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtU8HiToU16(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 8; k++) {
      out.u16[off ~/ 2 + k] = a.u8[kW ~/ 2 + off ~/ 2 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtI8ToI32(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.i32[off ~/ 4 + k] = a.i8[off ~/ 4 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtU8ToU32(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.u32[off ~/ 4 + k] = a.u8[off ~/ 4 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtI16LoToI32(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.i32[off ~/ 4 + k] = a.i16[off ~/ 4 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtI16HiToI32(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.i32[off ~/ 4 + k] = a.i16[kW ~/ 4 + off ~/ 4 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtU16LoToU32(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.u32[off ~/ 4 + k] = a.u16[off ~/ 4 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtU16HiToU32(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.u32[off ~/ 4 + k] = a.u16[kW ~/ 4 + off ~/ 4 + k];
    }
  }
  return out;
}

VecOverlay vecOpCvtI32LoToI64(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = a.i32[off ~/ 8 + 0];
    out.i64[off ~/ 8 + 1] = a.i32[off ~/ 8 + 1];
  }
  return out;
}

VecOverlay vecOpCvtI32HiToI64(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = a.i32[kW ~/ 8 + off ~/ 8 + 0];
    out.i64[off ~/ 8 + 1] = a.i32[kW ~/ 8 + off ~/ 8 + 1];
  }
  return out;
}

VecOverlay vecOpCvtU32LoToU64(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = a.u32[off ~/ 8 + 0];
    out.i64[off ~/ 8 + 1] = a.u32[off ~/ 8 + 1];
  }
  return out;
}

VecOverlay vecOpCvtU32HiToU64(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = a.u32[kW ~/ 8 + off ~/ 8 + 0];
    out.i64[off ~/ 8 + 1] = a.u32[kW ~/ 8 + off ~/ 8 + 1];
  }
  return out;
}

/// `vec_op_fabs<T>`: `std::fabs()`.
VVOp vecOpFabs(FloatT t) => opEachVVF(t, (a) => a.abs());

/// `vec_op_trunc<T>`: `std::trunc()`.
VVOp vecOpTrunc(FloatT t) => opEachVVF(t, (a) => a.truncateToDouble());

/// `vec_op_floor<T>`: `std::floor()`.
VVOp vecOpFloor(FloatT t) => opEachVVF(t, (a) => a.floorToDouble());

/// `vec_op_ceil<T>`: `std::ceil()`.
VVOp vecOpCeil(FloatT t) => opEachVVF(t, (a) => a.ceilToDouble());

/// `vec_op_round_even<T>`: `std::nearbyint()`.
VVOp vecOpRoundEven(FloatT t) => opEachVVF(t, nearbyint);

/// `vec_op_round_half_away<T>`:
/// `std::trunc(fadd(a, fxor(half_minus_1ulp_const<T>::value, fsign(a))))`.
VVOp vecOpRoundHalfAway(FloatT t) => opEachVVF(t,
    (a) => t.fadd(a, t.fxor(t.halfMinus1Ulp, t.fsign(a))).truncateToDouble());

/// `vec_op_round_half_up<T>`:
/// `std::floor(fadd(a, half_minus_1ulp_const<T>::value))`.
VVOp vecOpRoundHalfUp(FloatT t) =>
    opEachVVF(t, (a) => t.fadd(a, t.halfMinus1Ulp).floorToDouble());

/// `vec_op_sqrt<T>`: `fsqrt(a)`.
VVOp vecOpSqrt(FloatT t) => opEachVVF(t, t.fsqrt);

/// `vec_op_rcp<T>`: `fdiv(T(1), a)`.
VVOp vecOpRcp(FloatT t) => opEachVVF(t, (a) => t.fdiv(1.0, a));

VecOverlay vecOpCvtI32ToF32(VecOverlay a) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.f32[off ~/ 4 + k] = a.i32[off ~/ 4 + k].toDouble();
    }
  }
  return out;
}

/// `vec_op_cvt_f32_to_f64_impl<kHi>`.
VecOverlay _vecOpCvtF32ToF64Impl(VecOverlay a, bool kHi) {
  final kW = a.w;
  final out = VecOverlay(kW);
  final adj = kHi ? kW ~/ 8 : 0;
  for (var off = 0; off < kW; off += 16) {
    out.f64[off ~/ 8 + 0] = a.f32[off ~/ 8 + adj + 0];
    out.f64[off ~/ 8 + 1] = a.f32[off ~/ 8 + adj + 1];
  }
  return out;
}

VecOverlay vecOpCvtF32LoToF64(VecOverlay a) => _vecOpCvtF32ToF64Impl(a, false);
VecOverlay vecOpCvtF32HiToF64(VecOverlay a) => _vecOpCvtF32ToF64Impl(a, true);

/// `vec_op_cvt_f64_to_f32_impl<kHi>`.
VecOverlay _vecOpCvtF64ToF32Impl(VecOverlay a, bool kHi) {
  final kW = a.w;
  final out = VecOverlay(kW);
  final adj = kHi ? kW ~/ 8 : 0;
  for (var off = 0; off < kW; off += 16) {
    out.f32[off ~/ 8 + adj + 0] = a.f64[off ~/ 8 + 0];
    out.f32[off ~/ 8 + adj + 1] = a.f64[off ~/ 8 + 1];
  }
  return out;
}

VecOverlay vecOpCvtF64ToF32Lo(VecOverlay a) => _vecOpCvtF64ToF32Impl(a, false);
VecOverlay vecOpCvtF64ToF32Hi(VecOverlay a) => _vecOpCvtF64ToF32Impl(a, true);

/// `vec_op_cvt_i32_to_f64_impl<kHi>`.
VecOverlay _vecOpCvtI32ToF64Impl(VecOverlay a, bool kHi) {
  final kW = a.w;
  final out = VecOverlay(kW);
  final adj = kHi ? kW ~/ 8 : 0;
  for (var off = 0; off < kW; off += 16) {
    out.f64[off ~/ 8 + 0] = a.i32[off ~/ 8 + adj + 0].toDouble();
    out.f64[off ~/ 8 + 1] = a.i32[off ~/ 8 + adj + 1].toDouble();
  }
  return out;
}

VecOverlay vecOpCvtI32LoToF64(VecOverlay a) => _vecOpCvtI32ToF64Impl(a, false);
VecOverlay vecOpCvtI32HiToF64(VecOverlay a) => _vecOpCvtI32ToF64Impl(a, true);

/// `vec_op_cvt_trunc_f32_to_i32<behavior>`.
VVOp vecOpCvtTruncF32ToI32(FloatToIntOutsideRangeBehavior behavior) => (a) {
      final kW = a.w;
      final out = VecOverlay(kW);
      for (var off = 0; off < kW; off += 16) {
        for (var k = 0; k < 4; k++) {
          out.i32[off ~/ 4 + k] =
              cvtFloatToIntTrunc(behavior, FloatT.f32, a.f32[off ~/ 4 + k]);
        }
      }
      return out;
    };

/// `vec_op_cvt_trunc_f64_to_i32_impl<behavior, kHi>`.
VVOp _vecOpCvtTruncF64ToI32Impl(
        FloatToIntOutsideRangeBehavior behavior, bool kHi) =>
    (a) {
      final kW = a.w;
      final out = VecOverlay(kW);
      final adj = kHi ? kW ~/ 8 : 0;
      for (var off = 0; off < kW; off += 16) {
        out.i32[off ~/ 8 + adj + 0] =
            cvtFloatToIntTrunc(behavior, FloatT.f64, a.f64[off ~/ 8 + 0]);
        out.i32[off ~/ 8 + adj + 1] =
            cvtFloatToIntTrunc(behavior, FloatT.f64, a.f64[off ~/ 8 + 1]);
      }
      return out;
    };

VVOp vecOpCvtTruncF64ToI32Lo(FloatToIntOutsideRangeBehavior behavior) =>
    _vecOpCvtTruncF64ToI32Impl(behavior, false);
VVOp vecOpCvtTruncF64ToI32Hi(FloatToIntOutsideRangeBehavior behavior) =>
    _vecOpCvtTruncF64ToI32Impl(behavior, true);

/// `vec_op_cvt_round_f32_to_i32<behavior>`.
VVOp vecOpCvtRoundF32ToI32(FloatToIntOutsideRangeBehavior behavior) => (a) {
      final kW = a.w;
      final out = VecOverlay(kW);
      for (var off = 0; off < kW; off += 16) {
        for (var k = 0; k < 4; k++) {
          out.i32[off ~/ 4 + k] =
              cvtFloatToIntRound(behavior, FloatT.f32, a.f32[off ~/ 4 + k]);
        }
      }
      return out;
    };

/// `vec_op_cvt_round_f64_to_i32_impl<behavior, kHi>`.
VVOp _vecOpCvtRoundF64ToI32Impl(
        FloatToIntOutsideRangeBehavior behavior, bool kHi) =>
    (a) {
      final kW = a.w;
      final out = VecOverlay(kW);
      final adj = kHi ? kW ~/ 8 : 0;
      for (var off = 0; off < kW; off += 16) {
        out.i32[off ~/ 8 + adj + 0] =
            cvtFloatToIntRound(behavior, FloatT.f64, a.f64[off ~/ 8 + 0]);
        out.i32[off ~/ 8 + adj + 1] =
            cvtFloatToIntRound(behavior, FloatT.f64, a.f64[off ~/ 8 + 1]);
      }
      return out;
    };

VVOp vecOpCvtRoundF64ToI32Lo(FloatToIntOutsideRangeBehavior behavior) =>
    _vecOpCvtRoundF64ToI32Impl(behavior, false);
VVOp vecOpCvtRoundF64ToI32Hi(FloatToIntOutsideRangeBehavior behavior) =>
    _vecOpCvtRoundF64ToI32Impl(behavior, true);

VecOverlay scalarOpCvtF32ToF64(VecOverlay a) {
  final out = VecOverlay(a.w);
  out.f64[0] = a.f32[0];
  return out;
}

VecOverlay scalarOpCvtF64ToF32(VecOverlay a) {
  final out = VecOverlay(a.w);
  out.f32[0] = a.f64[0];
  return out;
}

VVOp scalarOpTrunc(ScalarOpBehavior kB, FloatT t) =>
    opScalarVV(kB, t, (a) => a.truncateToDouble());

VVOp scalarOpFloor(ScalarOpBehavior kB, FloatT t) =>
    opScalarVV(kB, t, (a) => a.floorToDouble());

VVOp scalarOpCeil(ScalarOpBehavior kB, FloatT t) =>
    opScalarVV(kB, t, (a) => a.ceilToDouble());

VVOp scalarOpRoundEven(ScalarOpBehavior kB, FloatT t) =>
    opScalarVV(kB, t, nearbyint);

VVOp scalarOpRoundHalfAway(ScalarOpBehavior kB, FloatT t) => opScalarVV(kB, t,
    (a) => t.fadd(a, t.fxor(t.halfMinus1Ulp, t.fsign(a))).truncateToDouble());

VVOp scalarOpRoundHalfUp(ScalarOpBehavior kB, FloatT t) =>
    opScalarVV(kB, t, (a) => t.fadd(a, t.halfMinus1Ulp).floorToDouble());

VVOp scalarOpSqrt(ScalarOpBehavior kB, FloatT t) => opScalarVV(kB, t, t.fsqrt);

// ujit::UniCompiler - Tests - Generic Operations - VVI
// ====================================================

/// `vec_op_slli<T>`: `T(cast_uint(a) << imm)`.
VVIOp vecOpSlli(_VE t) => opEachVVI(t, (a, imm) => t.cast(a << imm));

/// `vec_op_srli<T>`: `T(cast_uint(a) >> imm)`.
VVIOp vecOpSrli(_VE t) =>
    opEachVVI(t, (a, imm) => t.cast(_castUint(t, a) >>> imm));

/// `vec_op_rsrli<T>`.
VVIOp vecOpRsrli(_VE t) => opEachVVI(t, (a, imm) {
      final add = (a & t.cast(1 << (imm - 1))) != 0 ? 1 : 0;
      return t.cast((_castUint(t, a) >>> imm) + add);
    });

/// `vec_op_srai<T>`: `T(cast_int(a) >> imm)`.
VVIOp vecOpSrai(_VE t) =>
    opEachVVI(t, (a, imm) => t.cast(_castInt(t, a) >> imm));

/// `cast_uint()`: the unsigned value of [a] (uint64 stays as int64 bits).
int _castUint(_VE t, int a) => switch (t.size) {
      1 => a & 0xFF,
      2 => a & 0xFFFF,
      4 => a & 0xFFFFFFFF,
      _ => a,
    };

/// `cast_int()`: the signed value of [a].
int _castInt(_VE t, int a) => switch (t.size) {
      1 => a.toSigned(8),
      2 => a.toSigned(16),
      4 => a.toSigned(32),
      _ => a,
    };

VecOverlay vecOpSllbU128(VecOverlay a, int imm) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 16; i++) {
      out.u8[off + i] = i < imm ? 0 : a.u8[off + i - imm];
    }
  }
  return out;
}

VecOverlay vecOpSrlbU128(VecOverlay a, int imm) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 16; i++) {
      out.u8[off + i] = i + imm < 16 ? a.u8[off + i + imm] : 0;
    }
  }
  return out;
}

VecOverlay vecOpSwizzleU16(VecOverlay a, int imm) {
  final d = (imm >> 24) & 0x3;
  final c = (imm >> 16) & 0x3;
  final b = (imm >> 8) & 0x3;
  final aa = (imm >> 0) & 0x3;

  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.u16[off ~/ 2 + 0] = a.u16[off ~/ 2 + 0 + aa];
    out.u16[off ~/ 2 + 1] = a.u16[off ~/ 2 + 0 + b];
    out.u16[off ~/ 2 + 2] = a.u16[off ~/ 2 + 0 + c];
    out.u16[off ~/ 2 + 3] = a.u16[off ~/ 2 + 0 + d];
    out.u16[off ~/ 2 + 4] = a.u16[off ~/ 2 + 4 + aa];
    out.u16[off ~/ 2 + 5] = a.u16[off ~/ 2 + 4 + b];
    out.u16[off ~/ 2 + 6] = a.u16[off ~/ 2 + 4 + c];
    out.u16[off ~/ 2 + 7] = a.u16[off ~/ 2 + 4 + d];
  }
  return out;
}

VecOverlay vecOpSwizzleLoU16x4(VecOverlay a, int imm) {
  final d = (imm >> 24) & 0x3;
  final c = (imm >> 16) & 0x3;
  final b = (imm >> 8) & 0x3;
  final aa = (imm >> 0) & 0x3;

  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.u16[off ~/ 2 + 0] = a.u16[off ~/ 2 + aa];
    out.u16[off ~/ 2 + 1] = a.u16[off ~/ 2 + b];
    out.u16[off ~/ 2 + 2] = a.u16[off ~/ 2 + c];
    out.u16[off ~/ 2 + 3] = a.u16[off ~/ 2 + d];
    out.u8.setRange(off + 8, off + 16, a.u8, off + 8);
  }
  return out;
}

VecOverlay vecOpSwizzleHiU16x4(VecOverlay a, int imm) {
  final d = (imm >> 24) & 0x3;
  final c = (imm >> 16) & 0x3;
  final b = (imm >> 8) & 0x3;
  final aa = (imm >> 0) & 0x3;

  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.u8.setRange(off, off + 8, a.u8, off);
    out.u16[off ~/ 2 + 4] = a.u16[off ~/ 2 + 4 + aa];
    out.u16[off ~/ 2 + 5] = a.u16[off ~/ 2 + 4 + b];
    out.u16[off ~/ 2 + 6] = a.u16[off ~/ 2 + 4 + c];
    out.u16[off ~/ 2 + 7] = a.u16[off ~/ 2 + 4 + d];
  }
  return out;
}

VecOverlay vecOpSwizzleU32x4(VecOverlay a, int imm) {
  final d = (imm >> 24) & 0x3;
  final c = (imm >> 16) & 0x3;
  final b = (imm >> 8) & 0x3;
  final aa = (imm >> 0) & 0x3;

  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.u32[off ~/ 4 + 0] = a.u32[off ~/ 4 + aa];
    out.u32[off ~/ 4 + 1] = a.u32[off ~/ 4 + b];
    out.u32[off ~/ 4 + 2] = a.u32[off ~/ 4 + c];
    out.u32[off ~/ 4 + 3] = a.u32[off ~/ 4 + d];
  }
  return out;
}

VecOverlay vecOpSwizzleU64x2(VecOverlay a, int imm) {
  final b = (imm >> 8) & 0x1;
  final aa = (imm >> 0) & 0x1;

  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = a.i64[off ~/ 8 + aa];
    out.i64[off ~/ 8 + 1] = a.i64[off ~/ 8 + b];
  }
  return out;
}

// ujit::UniCompiler - Tests - SIMD - Generic Operations - VVV
// ===========================================================

VVVOp vecOpAnd(_VE t) => opEachVVV(t, (a, b) => t.cast(a & b));

VVVOp vecOpOr(_VE t) => opEachVVV(t, (a, b) => t.cast(a | b));

VVVOp vecOpXor(_VE t) => opEachVVV(t, (a, b) => t.cast(a ^ b));

VVVOp vecOpAndn(_VE t) => opEachVVV(t, (a, b) => t.cast(~a & b));

VVVOp vecOpBic(_VE t) => opEachVVV(t, (a, b) => t.cast(a & ~b));

VVVOp vecOpAdd(_VE t) => opEachVVV(t, (a, b) => t.cast(a + b));

/// `vec_op_adds<T>`: `Support::add_overflow()`, saturated on overflow.
VVVOp vecOpAdds(_VE t) => opEachVVV(t, (a, b) {
      final r = a + b;
      final of = r < t.minValue || r > t.maxValue;

      if (!of) {
        return r;
      }

      if (!t.isSigned) {
        return t.maxValue;
      } else {
        return b > 0 ? t.maxValue : t.minValue;
      }
    });

VVVOp vecOpSub(_VE t) => opEachVVV(t, (a, b) => t.cast(a - b));

/// `vec_op_subs<T>`: `Support::sub_overflow()`, saturated on overflow.
VVVOp vecOpSubs(_VE t) => opEachVVV(t, (a, b) {
      final r = a - b;
      final of = r < t.minValue || r > t.maxValue;

      if (!of) {
        return r;
      }

      if (!t.isSigned) {
        return t.minValue;
      } else {
        return b > 0 ? t.minValue : t.maxValue;
      }
    });

/// `vec_op_mul<T>`: `T((uint64_t(a) * uint64_t(b)) & uint64_t(~T(0)))`.
VVVOp vecOpMul(_VE t) => opEachVVV(t, (a, b) => t.cast(a * b));

/// `vec_op_mulhi<T>`.
VVVOp vecOpMulhi(_VE t) => opEachVVV(t, (a, b) {
      final result = _castInt(t, a) * _castInt(t, b);
      return t.cast(result >>> (t.size * 8));
    });

/// `vec_op_mulhu<T>`.
VVVOp vecOpMulhu(_VE t) => opEachVVV(t, (a, b) {
      final result = _castUint(t, a) * _castUint(t, b);
      return t.cast(result >>> (t.size * 8));
    });

final VVVOp vecOpMulU64LoU32 =
    opEachVVV(_VE.uint64, (a, b) => a * (b & 0xFFFFFFFF));

final VVVOp vecOpMhaddI16I32 = opEachVVV(_VE.uint32, (a, b) {
  final al = (a & 0xFFFF).toSigned(16);
  final ah = (a >>> 16).toSigned(16);

  final bl = (b & 0xFFFF).toSigned(16);
  final bh = (b >>> 16).toSigned(16);

  return (al * bl + ah * bh) & 0xFFFFFFFF;
});

/// `vec_op_madd<T>`.
VVVVOp vecOpMadd(_VE t) => opEachVVVV(t, (a, b, c) => t.cast(a * b + c));

VVVOp vecOpMin(_VE t) => opEachVVV(t, (a, b) => t.lt(a, b) ? a : b);

VVVOp vecOpMax(_VE t) => opEachVVV(t, (a, b) => t.lt(b, a) ? a : b);

VVVOp vecOpCmpEq(_VE t) => opEachVVV(t, (a, b) => a == b ? -1 : 0);

VVVOp vecOpCmpNe(_VE t) => opEachVVV(t, (a, b) => a != b ? -1 : 0);

VVVOp vecOpCmpGt(_VE t) => opEachVVV(t, (a, b) => t.lt(b, a) ? -1 : 0);

VVVOp vecOpCmpGe(_VE t) => opEachVVV(t, (a, b) => !t.lt(a, b) ? -1 : 0);

VVVOp vecOpCmpLt(_VE t) => opEachVVV(t, (a, b) => t.lt(a, b) ? -1 : 0);

VVVOp vecOpCmpLe(_VE t) => opEachVVV(t, (a, b) => !t.lt(b, a) ? -1 : 0);

VVVOp scalarOpFadd(ScalarOpBehavior kB, FloatT t) => opScalarVVV(kB, t, t.fadd);

VVVOp scalarOpFsub(ScalarOpBehavior kB, FloatT t) => opScalarVVV(kB, t, t.fsub);

VVVOp scalarOpFmul(ScalarOpBehavior kB, FloatT t) => opScalarVVV(kB, t, t.fmul);

VVVOp scalarOpFdiv(ScalarOpBehavior kB, FloatT t) => opScalarVVV(kB, t, t.fdiv);

VVVOp scalarOpFminTernary(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVV(kB, t, (a, b) => a < b ? a : b);

VVVOp scalarOpFmaxTernary(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVV(kB, t, (a, b) => a > b ? a : b);

/// `Support::min()`: `b < a ? b : a`.
double _supportMin(double a, double b) => b < a ? b : a;

/// `Support::max()`: `a < b ? b : a`.
double _supportMax(double a, double b) => a < b ? b : a;

VVVOp scalarOpFminFinite(ScalarOpBehavior kB, FloatT t) => opScalarVVV(
    kB, t, (a, b) => a.isNaN ? b : (b.isNaN ? a : _supportMin(a, b)));

VVVOp scalarOpFmaxFinite(ScalarOpBehavior kB, FloatT t) => opScalarVVV(
    kB, t, (a, b) => a.isNaN ? b : (b.isNaN ? a : _supportMax(a, b)));

VVVVOp scalarOpFmaddNofma(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVVV(kB, t, (a, b, c) => t.fmaddNofmaRef(a, b, c));

VVVVOp scalarOpFmsubNofma(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVVV(kB, t, (a, b, c) => t.fmaddNofmaRef(a, b, -c));

VVVVOp scalarOpFnmaddNofma(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVVV(kB, t, (a, b, c) => t.fmaddNofmaRef(-a, b, c));

VVVVOp scalarOpFnmsubNofma(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVVV(kB, t, (a, b, c) => t.fmaddNofmaRef(-a, b, -c));

VVVVOp scalarOpFmaddFma(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVVV(kB, t, (a, b, c) => t.fmaddFmaRef(a, b, c));

VVVVOp scalarOpFmsubFma(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVVV(kB, t, (a, b, c) => t.fmaddFmaRef(a, b, -c));

VVVVOp scalarOpFnmaddFma(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVVV(kB, t, (a, b, c) => t.fmaddFmaRef(-a, b, c));

VVVVOp scalarOpFnmsubFma(ScalarOpBehavior kB, FloatT t) =>
    opScalarVVVV(kB, t, (a, b, c) => t.fmaddFmaRef(-a, b, -c));

VVVOp vecOpFadd(FloatT t) => opEachVVVF(t, t.fadd);

VVVOp vecOpFsub(FloatT t) => opEachVVVF(t, t.fsub);

VVVOp vecOpFmul(FloatT t) => opEachVVVF(t, t.fmul);

VVVOp vecOpFdiv(FloatT t) => opEachVVVF(t, t.fdiv);

VVVOp vecOpFminTernary(FloatT t) => opEachVVVF(t, (a, b) => a < b ? a : b);

VVVOp vecOpFmaxTernary(FloatT t) => opEachVVVF(t, (a, b) => a > b ? a : b);

VVVOp vecOpFminFinite(FloatT t) =>
    opEachVVVF(t, (a, b) => a.isNaN ? b : (b.isNaN ? a : _supportMin(a, b)));

VVVOp vecOpFmaxFinite(FloatT t) =>
    opEachVVVF(t, (a, b) => a.isNaN ? b : (b.isNaN ? a : _supportMax(a, b)));

VVVVOp vecOpFmaddNofma(FloatT t) =>
    opEachVVVVF(t, (a, b, c) => t.fmaddNofmaRef(a, b, c));

VVVVOp vecOpFmsubNofma(FloatT t) =>
    opEachVVVVF(t, (a, b, c) => t.fmaddNofmaRef(a, b, -c));

VVVVOp vecOpFnmaddNofma(FloatT t) =>
    opEachVVVVF(t, (a, b, c) => t.fmaddNofmaRef(-a, b, c));

VVVVOp vecOpFnmsubNofma(FloatT t) =>
    opEachVVVVF(t, (a, b, c) => t.fmaddNofmaRef(-a, b, -c));

VVVVOp vecOpFmaddFma(FloatT t) =>
    opEachVVVVF(t, (a, b, c) => t.fmaddFmaRef(a, b, c));

VVVVOp vecOpFmsubFma(FloatT t) =>
    opEachVVVVF(t, (a, b, c) => t.fmaddFmaRef(a, b, -c));

VVVVOp vecOpFnmaddFma(FloatT t) =>
    opEachVVVVF(t, (a, b, c) => t.fmaddFmaRef(-a, b, c));

VVVVOp vecOpFnmsubFma(FloatT t) =>
    opEachVVVVF(t, (a, b, c) => t.fmaddFmaRef(-a, b, -c));

/// `cmp_result<T>::make()`: all ones or zero.
int cmpResultMake(bool result) => result ? -1 : 0;

VVVOp vecOpFcmpoEq(FloatT t) => opEachVVVFCmp(t, (a, b) => a == b);

VVVOp vecOpFcmpuNe(FloatT t) => opEachVVVFCmp(t, (a, b) => !(a == b));

VVVOp vecOpFcmpoGt(FloatT t) => opEachVVVFCmp(t, (a, b) => a > b);

VVVOp vecOpFcmpoGe(FloatT t) => opEachVVVFCmp(t, (a, b) => a >= b);

VVVOp vecOpFcmpoLt(FloatT t) => opEachVVVFCmp(t, (a, b) => a < b);

VVVOp vecOpFcmpoLe(FloatT t) => opEachVVVFCmp(t, (a, b) => a <= b);

VVVOp vecOpFcmpOrd(FloatT t) =>
    opEachVVVFCmp(t, (a, b) => !a.isNaN && !b.isNaN);

VVVOp vecOpFcmpUnord(FloatT t) =>
    opEachVVVFCmp(t, (a, b) => a.isNaN || b.isNaN);

VecOverlay vecOpHaddF64(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.f64[off ~/ 8 + 0] = a.f64[off ~/ 8 + 0] + a.f64[off ~/ 8 + 1];
    out.f64[off ~/ 8 + 1] = b.f64[off ~/ 8 + 0] + b.f64[off ~/ 8 + 1];
  }
  return out;
}

VecOverlay vecOpCombineLoHiU64(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = b.i64[off ~/ 8 + 1];
    out.i64[off ~/ 8 + 1] = a.i64[off ~/ 8 + 0];
  }
  return out;
}

VecOverlay vecOpCombineHiLoU64(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = b.i64[off ~/ 8 + 0];
    out.i64[off ~/ 8 + 1] = a.i64[off ~/ 8 + 1];
  }
  return out;
}

VecOverlay vecOpInterleaveLoU8(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 8; i++) {
      out.u8[off + i * 2 + 0] = a.u8[off + i];
      out.u8[off + i * 2 + 1] = b.u8[off + i];
    }
  }
  return out;
}

VecOverlay vecOpInterleaveHiU8(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 8; i++) {
      out.u8[off + i * 2 + 0] = a.u8[off + 8 + i];
      out.u8[off + i * 2 + 1] = b.u8[off + 8 + i];
    }
  }
  return out;
}

VecOverlay vecOpInterleaveLoU16(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 4; i++) {
      out.u16[off ~/ 2 + i * 2 + 0] = a.u16[off ~/ 2 + i];
      out.u16[off ~/ 2 + i * 2 + 1] = b.u16[off ~/ 2 + i];
    }
  }
  return out;
}

VecOverlay vecOpInterleaveHiU16(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 4; i++) {
      out.u16[off ~/ 2 + i * 2 + 0] = a.u16[off ~/ 2 + 4 + i];
      out.u16[off ~/ 2 + i * 2 + 1] = b.u16[off ~/ 2 + 4 + i];
    }
  }
  return out;
}

VecOverlay vecOpInterleaveLoU32(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 2; i++) {
      out.u32[off ~/ 4 + i * 2 + 0] = a.u32[off ~/ 4 + i];
      out.u32[off ~/ 4 + i * 2 + 1] = b.u32[off ~/ 4 + i];
    }
  }
  return out;
}

VecOverlay vecOpInterleaveHiU32(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 2; i++) {
      out.u32[off ~/ 4 + i * 2 + 0] = a.u32[off ~/ 4 + 2 + i];
      out.u32[off ~/ 4 + i * 2 + 1] = b.u32[off ~/ 4 + 2 + i];
    }
  }
  return out;
}

VecOverlay vecOpInterleaveLoU64(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = a.i64[off ~/ 8 + 0];
    out.i64[off ~/ 8 + 1] = b.i64[off ~/ 8 + 0];
  }
  return out;
}

VecOverlay vecOpInterleaveHiU64(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = a.i64[off ~/ 8 + 1];
    out.i64[off ~/ 8 + 1] = b.i64[off ~/ 8 + 1];
  }
  return out;
}

// ujit::UniCompiler - Tests - SIMD - Generic Operations - VVVI
// ============================================================

VecOverlay vecOpAlignrU128(VecOverlay a, VecOverlay b, int imm) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 16; i++) {
      out.u8[off + i] =
          i + imm < 16 ? b.u8[off + i + imm] : a.u8[off + i + imm - 16];
    }
  }
  return out;
}

VecOverlay vecOpInterleaveShuffleU32x4(VecOverlay a, VecOverlay b, int imm) {
  final dd = (imm >> 24) & 0x3;
  final cc = (imm >> 16) & 0x3;
  final bb = (imm >> 8) & 0x3;
  final aa = (imm >> 0) & 0x3;

  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.u32[off ~/ 4 + 0] = a.u32[off ~/ 4 + aa];
    out.u32[off ~/ 4 + 1] = a.u32[off ~/ 4 + bb];
    out.u32[off ~/ 4 + 2] = b.u32[off ~/ 4 + cc];
    out.u32[off ~/ 4 + 3] = b.u32[off ~/ 4 + dd];
  }
  return out;
}

VecOverlay vecOpInterleaveShuffleU64x2(VecOverlay a, VecOverlay b, int imm) {
  final bb = (imm >> 8) & 0x1;
  final aa = (imm >> 0) & 0x1;

  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    out.i64[off ~/ 8 + 0] = a.i64[off ~/ 8 + aa];
    out.i64[off ~/ 8 + 1] = b.i64[off ~/ 8 + bb];
  }
  return out;
}

VecOverlay vecOpPacksI16I8(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 8; k++) {
      out.i8[off + k] = saturateI16ToI8(a.i16[off ~/ 2 + k]);
    }
    for (var k = 0; k < 8; k++) {
      out.i8[off + 8 + k] = saturateI16ToI8(b.i16[off ~/ 2 + k]);
    }
  }
  return out;
}

VecOverlay vecOpPacksI16U8(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 8; k++) {
      out.u8[off + k] = saturateI16ToU8(a.i16[off ~/ 2 + k]);
    }
    for (var k = 0; k < 8; k++) {
      out.u8[off + 8 + k] = saturateI16ToU8(b.i16[off ~/ 2 + k]);
    }
  }
  return out;
}

VecOverlay vecOpPacksI32I16(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.i16[off ~/ 2 + k] = saturateI32ToI16(a.i32[off ~/ 4 + k]);
    }
    for (var k = 0; k < 4; k++) {
      out.i16[off ~/ 2 + 4 + k] = saturateI32ToI16(b.i32[off ~/ 4 + k]);
    }
  }
  return out;
}

VecOverlay vecOpPacksI32U16(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var k = 0; k < 4; k++) {
      out.u16[off ~/ 2 + k] = saturateI32ToU16(a.i32[off ~/ 4 + k]);
    }
    for (var k = 0; k < 4; k++) {
      out.u16[off ~/ 2 + 4 + k] = saturateI32ToU16(b.i32[off ~/ 4 + k]);
    }
  }
  return out;
}

// ujit::UniCompiler - Tests - SIMD - Generic Operations - VVVV
// ============================================================

final VVVVOp vecOpBlendvBits =
    opEachVVVV(_VE.uint32, (a, b, c) => (a & ~c) | (b & c));

VecOverlay vecOpSwizzlevU8(VecOverlay a, VecOverlay b) {
  final kW = a.w;
  final out = VecOverlay(kW);
  for (var off = 0; off < kW; off += 16) {
    for (var i = 0; i < 16; i++) {
      final sel = b.u8[off + i] & 0x8F; // 3 bits ignored.
      out.u8[off + i] = sel & 0x80 != 0 ? 0 : a.u8[off + sel];
    }
  }
  return out;
}

final VVOp vecOpDiv255U16 = opEachVV(_VE.uint16, (a) {
  final x = a + 0x80;
  return ((x + (x >> 8)) >> 8) & 0xFFFF;
});

final VVOp vecOpDiv65535U32 = opEachVV(_VE.uint32, (a) {
  final x = (a + 0x8000) & 0xFFFFFFFF;
  return ((x + (x >> 16)) & 0xFFFFFFFF) >> 16;
});
