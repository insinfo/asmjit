// Port of `test_simd_ops<kVecWidth>()`, `test_gp_ops()`, `test_x86_ops()` and
// `test_a64_ops()` of asmjit-testing/tests/asmjit_test_unicompiler.cpp.
//
// Every "Testing ..." section of upstream is a Dart test; the x86 feature
// profiles are filtered by the host features and deduplicated exactly as
// upstream (a profile equal to the previous filtered one is skipped), so only
// instructions the host supports are executed.
import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import 'host.dart';
import 'upstream_unicompiler.dart';

typedef _VE = VecElementType;

const _f32 = FloatT.f32;
const _f64 = FloatT.f64;
const _zeroing = ScalarOpBehavior.zeroing;
const _preserving = ScalarOpBehavior.preservingVec128;

/// The behaviors that `test_simd_ops()` reads from a dummy UniCompiler.
final class SimdBehaviors {
  final ScalarOpBehavior scalarOpBehavior;
  final FMAddOpBehavior fmaddOpBehavior;
  final FloatToIntOutsideRangeBehavior floatToIntBehavior;

  /// `valgrind_fma_bug`: the port never runs under Valgrind.
  final bool valgrindFmaBug = false;

  SimdBehaviors(
      this.scalarOpBehavior, this.fmaddOpBehavior, this.floatToIntBehavior);
}

/// `ASMJIT_UJIT_X86` / `ASMJIT_UJIT_AARCH64` (the JIT target is the host).
final bool _ujitX86 = hostIsX64;
final bool _ujitA64 = hostIsA64;

typedef _Section = void Function(JitContext ctx, VecWidth vw, SimdBehaviors b);

/// `swizzle(d, c, b, a).value`.
int _swizzle4(int d, int c, int b, int a) =>
    (d << 24) | (c << 16) | (b << 8) | a;

/// `swizzle(b, a).value`.
int _swizzle2(int b, int a) => (b << 8) | a;

// ujit::UniCompiler - Tests - SIMD - Runner
// =========================================

void _testMov(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  testVecopVV(ctx, vw, UniOpVV.mov, vecOpMov);
  testVecopVV(ctx, vw, UniOpVV.movU64, vecOpMovU64);
}

void _testBroadcast(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  // Test all broadcasts - vector based, GP to vector, and memory to vector.
  for (var v = 0; v < kNumVariationsVVBroadcast; v++) {
    testVecopVV(ctx, vw, UniOpVV.broadcastU8Z, vecOpBroadcastU8, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastU16Z, vecOpBroadcastU16, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastU8, vecOpBroadcastU8, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastU16, vecOpBroadcastU16, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastU32, vecOpBroadcastU32, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastU64, vecOpBroadcastU64, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastF32, vecOpBroadcastU32, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastF64, vecOpBroadcastU64, v);

    testVecopVV(ctx, vw, UniOpVV.broadcastV128U32, vecOpBroadcastU128, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastV128U64, vecOpBroadcastU128, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastV128F32, vecOpBroadcastU128, v);
    testVecopVV(ctx, vw, UniOpVV.broadcastV128F64, vecOpBroadcastU128, v);

    if (vw.id > VecWidth.k256.id) {
      testVecopVV(ctx, vw, UniOpVV.broadcastV256U32, vecOpBroadcastU256, v);
      testVecopVV(ctx, vw, UniOpVV.broadcastV256U64, vecOpBroadcastU256, v);
      testVecopVV(ctx, vw, UniOpVV.broadcastV256F32, vecOpBroadcastU256, v);
      testVecopVV(ctx, vw, UniOpVV.broadcastV256F64, vecOpBroadcastU256, v);
    }
  }
}

void _testAbsInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVV; v++) {
    testVecopVV(ctx, vw, UniOpVV.absI8, vecOpAbs(_VE.int8), v);
    testVecopVV(ctx, vw, UniOpVV.absI16, vecOpAbs(_VE.int16), v);
    testVecopVV(ctx, vw, UniOpVV.absI32, vecOpAbs(_VE.int32), v);
    testVecopVV(ctx, vw, UniOpVV.absI64, vecOpAbs(_VE.int64), v);
  }
}

void _testNotInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVV; v++) {
    testVecopVV(ctx, vw, UniOpVV.notU32, vecOpNot(_VE.uint32), v);
    testVecopVV(ctx, vw, UniOpVV.notU64, vecOpNot(_VE.uint64), v);
  }
}

void _testCvtInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVV; v++) {
    testVecopVV(ctx, vw, UniOpVV.cvtI8LoToI16, vecOpCvtI8LoToI16, v);
    testVecopVV(ctx, vw, UniOpVV.cvtI8HiToI16, vecOpCvtI8HiToI16, v);
    testVecopVV(ctx, vw, UniOpVV.cvtU8LoToU16, vecOpCvtU8LoToU16, v);
    testVecopVV(ctx, vw, UniOpVV.cvtU8HiToU16, vecOpCvtU8HiToU16, v);
    testVecopVV(ctx, vw, UniOpVV.cvtI8ToI32, vecOpCvtI8ToI32, v);
    testVecopVV(ctx, vw, UniOpVV.cvtU8ToU32, vecOpCvtU8ToU32, v);
    testVecopVV(ctx, vw, UniOpVV.cvtI16LoToI32, vecOpCvtI16LoToI32, v);
    testVecopVV(ctx, vw, UniOpVV.cvtI16HiToI32, vecOpCvtI16HiToI32, v);
    testVecopVV(ctx, vw, UniOpVV.cvtU16LoToU32, vecOpCvtU16LoToU32, v);
    testVecopVV(ctx, vw, UniOpVV.cvtU16HiToU32, vecOpCvtU16HiToU32, v);
    testVecopVV(ctx, vw, UniOpVV.cvtI32LoToI64, vecOpCvtI32LoToI64, v);
    testVecopVV(ctx, vw, UniOpVV.cvtI32HiToI64, vecOpCvtI32HiToI64, v);
    testVecopVV(ctx, vw, UniOpVV.cvtU32LoToU64, vecOpCvtU32LoToU64, v);
    testVecopVV(ctx, vw, UniOpVV.cvtU32HiToU64, vecOpCvtU32HiToU64, v);
  }
}

void _testAbsFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVV; v++) {
    testVecopVV(ctx, vw, UniOpVV.absF32, vecOpFabs(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.absF64, vecOpFabs(_f64), v);
  }
}

void _testNotFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVV; v++) {
    testVecopVV(ctx, vw, UniOpVV.notF32, vecOpNot(_VE.uint32), v);
    testVecopVV(ctx, vw, UniOpVV.notF64, vecOpNot(_VE.uint64), v);
  }
}

void _testRoundingFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVV; v++) {
    // Variation 2 means that the source operand is memory, which would ALWAYS
    // zero the rest of the register.
    final kB =
        b.scalarOpBehavior == _zeroing || v == 2 ? _zeroing : _preserving;
    testVecopVV(ctx, vw, UniOpVV.truncF32S, scalarOpTrunc(kB, _f32), v);
    testVecopVV(ctx, vw, UniOpVV.truncF64S, scalarOpTrunc(kB, _f64), v);
    testVecopVV(ctx, vw, UniOpVV.floorF32S, scalarOpFloor(kB, _f32), v);
    testVecopVV(ctx, vw, UniOpVV.floorF64S, scalarOpFloor(kB, _f64), v);
    testVecopVV(ctx, vw, UniOpVV.ceilF32S, scalarOpCeil(kB, _f32), v);
    testVecopVV(ctx, vw, UniOpVV.ceilF64S, scalarOpCeil(kB, _f64), v);
    testVecopVV(ctx, vw, UniOpVV.roundEvenF32S, scalarOpRoundEven(kB, _f32), v);
    testVecopVV(ctx, vw, UniOpVV.roundEvenF64S, scalarOpRoundEven(kB, _f64), v);
    testVecopVV(
        ctx, vw, UniOpVV.roundHalfAwayF32S, scalarOpRoundHalfAway(kB, _f32), v);
    testVecopVV(
        ctx, vw, UniOpVV.roundHalfAwayF64S, scalarOpRoundHalfAway(kB, _f64), v);
    testVecopVV(
        ctx, vw, UniOpVV.roundHalfUpF32S, scalarOpRoundHalfUp(kB, _f32), v);
    testVecopVV(
        ctx, vw, UniOpVV.roundHalfUpF64S, scalarOpRoundHalfUp(kB, _f64), v);

    testVecopVV(ctx, vw, UniOpVV.truncF32, vecOpTrunc(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.truncF64, vecOpTrunc(_f64), v);
    testVecopVV(ctx, vw, UniOpVV.floorF32, vecOpFloor(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.floorF64, vecOpFloor(_f64), v);
    testVecopVV(ctx, vw, UniOpVV.ceilF32, vecOpCeil(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.ceilF64, vecOpCeil(_f64), v);
    testVecopVV(ctx, vw, UniOpVV.roundEvenF32, vecOpRoundEven(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.roundEvenF64, vecOpRoundEven(_f64), v);
    testVecopVV(ctx, vw, UniOpVV.roundHalfAwayF32, vecOpRoundHalfAway(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.roundHalfAwayF64, vecOpRoundHalfAway(_f64), v);
    testVecopVV(ctx, vw, UniOpVV.roundHalfUpF32, vecOpRoundHalfUp(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.roundHalfUpF64, vecOpRoundHalfUp(_f64), v);
  }
}

void _testRcpFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVV; v++) {
    testVecopVV(ctx, vw, UniOpVV.rcpF32, vecOpRcp(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.rcpF64, vecOpRcp(_f64), v);
  }
}

void _testSqrtFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  final kB = b.scalarOpBehavior == _zeroing ? _zeroing : _preserving;
  testVecopVV(ctx, vw, UniOpVV.sqrtF32S, scalarOpSqrt(kB, _f32));
  testVecopVV(ctx, vw, UniOpVV.sqrtF64S, scalarOpSqrt(kB, _f64));

  for (var v = 0; v < kNumVariationsVV; v++) {
    testVecopVV(ctx, vw, UniOpVV.sqrtF32, vecOpSqrt(_f32), v);
    testVecopVV(ctx, vw, UniOpVV.sqrtF64, vecOpSqrt(_f64), v);
  }
}

void _testCvtFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVV; v++) {
    // TODO: [JIT] Re-enable when the content of the remaining part of the
    // register is formalized (as upstream, kCvtF32ToF64S / kCvtF64ToF32S are
    // not tested).

    testVecopVV(ctx, vw, UniOpVV.cvtI32ToF32, vecOpCvtI32ToF32, v);
    testVecopVV(ctx, vw, UniOpVV.cvtF32LoToF64, vecOpCvtF32LoToF64, v);
    testVecopVV(ctx, vw, UniOpVV.cvtF32HiToF64, vecOpCvtF32HiToF64, v);
    testVecopVV(ctx, vw, UniOpVV.cvtF64ToF32Lo, vecOpCvtF64ToF32Lo, 0);
    testVecopVV(ctx, vw, UniOpVV.cvtF64ToF32Hi, vecOpCvtF64ToF32Hi, 0);
    testVecopVV(ctx, vw, UniOpVV.cvtI32LoToF64, vecOpCvtI32LoToF64, v);
    testVecopVV(ctx, vw, UniOpVV.cvtI32HiToF64, vecOpCvtI32HiToF64, v);

    final behavior =
        b.floatToIntBehavior == FloatToIntOutsideRangeBehavior.smallestValue
            ? FloatToIntOutsideRangeBehavior.smallestValue
            : FloatToIntOutsideRangeBehavior.saturatedValue;
    testVecopVV(
        ctx, vw, UniOpVV.cvtTruncF32ToI32, vecOpCvtTruncF32ToI32(behavior), v);
    testVecopVV(ctx, vw, UniOpVV.cvtTruncF64ToI32Lo,
        vecOpCvtTruncF64ToI32Lo(behavior), 0);
    testVecopVV(ctx, vw, UniOpVV.cvtTruncF64ToI32Hi,
        vecOpCvtTruncF64ToI32Hi(behavior), 0);
    testVecopVV(
        ctx, vw, UniOpVV.cvtRoundF32ToI32, vecOpCvtRoundF32ToI32(behavior), v);
    testVecopVV(ctx, vw, UniOpVV.cvtRoundF64ToI32Lo,
        vecOpCvtRoundF64ToI32Lo(behavior), 0);
    testVecopVV(ctx, vw, UniOpVV.cvtRoundF64ToI32Hi,
        vecOpCvtRoundF64ToI32Hi(behavior), 0);
  }
}

void _testBitShift(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVI; v++) {
    // (As upstream, the 8-bit shifts are not tested.)
    for (var i = 1; i < 16; i++) {
      testVecopVVI(ctx, vw, UniOpVVI.sllU16, vecOpSlli(_VE.uint16), i, v);
      testVecopVVI(ctx, vw, UniOpVVI.srlU16, vecOpSrli(_VE.uint16), i, v);
      testVecopVVI(ctx, vw, UniOpVVI.sraI16, vecOpSrai(_VE.int16), i, v);
    }

    for (var i = 1; i < 32; i++) {
      testVecopVVI(ctx, vw, UniOpVVI.sllU32, vecOpSlli(_VE.uint32), i, v);
      testVecopVVI(ctx, vw, UniOpVVI.srlU32, vecOpSrli(_VE.uint32), i, v);
      testVecopVVI(ctx, vw, UniOpVVI.sraI32, vecOpSrai(_VE.int32), i, v);
    }

    for (var i = 1; i < 64; i++) {
      testVecopVVI(ctx, vw, UniOpVVI.sllU64, vecOpSlli(_VE.uint64), i, v);
      testVecopVVI(ctx, vw, UniOpVVI.srlU64, vecOpSrli(_VE.uint64), i, v);
      testVecopVVI(ctx, vw, UniOpVVI.sraI64, vecOpSrai(_VE.int64), i, v);
    }
  }
}

void _testSllbSrlb(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVI; v++) {
    for (var i = 1; i < 16; i++) {
      testVecopVVI(ctx, vw, UniOpVVI.sllbU128, vecOpSllbU128, i, v);
      testVecopVVI(ctx, vw, UniOpVVI.srlbU128, vecOpSrlbU128, i, v);
    }
  }
}

void _testSwizzleU16x4(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVI; v++) {
    for (var i = 0; i < 256; i++) {
      final imm = _swizzle4((i >> 6) & 3, (i >> 4) & 3, (i >> 2) & 3, i & 3);

      testVecopVVI(
          ctx, vw, UniOpVVI.swizzleLoU16x4, vecOpSwizzleLoU16x4, imm, v);
      testVecopVVI(
          ctx, vw, UniOpVVI.swizzleHiU16x4, vecOpSwizzleHiU16x4, imm, v);
      testVecopVVI(ctx, vw, UniOpVVI.swizzleU16x4, vecOpSwizzleU16, imm, v);
    }
  }
}

void _testSwizzleU32x4(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVI; v++) {
    for (var i = 0; i < 256; i++) {
      final imm = _swizzle4((i >> 6) & 3, (i >> 4) & 3, (i >> 2) & 3, i & 3);

      testVecopVVI(ctx, vw, UniOpVVI.swizzleU32x4, vecOpSwizzleU32x4, imm, v);
      testVecopVVI(ctx, vw, UniOpVVI.swizzleF32x4, vecOpSwizzleU32x4, imm, v);
    }
  }
}

void _testSwizzleU64x2(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVI; v++) {
    for (var i = 0; i < 4; i++) {
      final imm = _swizzle2((i >> 1) & 1, i & 1);
      testVecopVVI(ctx, vw, UniOpVVI.swizzleU64x2, vecOpSwizzleU64x2, imm, v);
      testVecopVVI(ctx, vw, UniOpVVI.swizzleF64x2, vecOpSwizzleU64x2, imm, v);
    }
  }
}

void _testLogicalInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.andU32, vecOpAnd(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.andU64, vecOpAnd(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.orU32, vecOpOr(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.orU64, vecOpOr(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.xorU32, vecOpXor(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.xorU64, vecOpXor(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.andnU32, vecOpAndn(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.andnU64, vecOpAndn(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.bicU32, vecOpBic(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.bicU64, vecOpBic(_VE.uint64), v);
  }
}

void _testAddAdds(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.addU8, vecOpAdd(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.addU16, vecOpAdd(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.addU32, vecOpAdd(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.addU64, vecOpAdd(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.addsI8, vecOpAdds(_VE.int8), v);
    testVecopVVV(ctx, vw, UniOpVVV.addsI16, vecOpAdds(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.addsU8, vecOpAdds(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.addsU16, vecOpAdds(_VE.uint16), v);
  }
}

void _testSubSubs(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.subU8, vecOpSub(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.subU16, vecOpSub(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.subU32, vecOpSub(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.subU64, vecOpSub(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.subsI8, vecOpSubs(_VE.int8), v);
    testVecopVVV(ctx, vw, UniOpVVV.subsI16, vecOpSubs(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.subsU8, vecOpSubs(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.subsU16, vecOpSubs(_VE.uint16), v);
  }
}

void _testMulInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.mulU16, vecOpMul(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.mulU32, vecOpMul(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.mulU64, vecOpMul(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.mulhI16, vecOpMulhi(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.mulhU16, vecOpMulhu(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.mulU64LoU32, vecOpMulU64LoU32, v);
  }
}

void _testMhaddInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.mHAddI16I32, vecOpMhaddI16I32, v);
  }
}

void _testMaddInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVVV; v++) {
    testVecopVVVV(ctx, vw, UniOpVVVV.mAddU16, vecOpMadd(_VE.uint16), v);
    testVecopVVVV(ctx, vw, UniOpVVVV.mAddU32, vecOpMadd(_VE.uint32), v);
  }
}

void _testMinMaxInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.minI8, vecOpMin(_VE.int8), v);
    testVecopVVV(ctx, vw, UniOpVVV.minI16, vecOpMin(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.minI32, vecOpMin(_VE.int32), v);
    testVecopVVV(ctx, vw, UniOpVVV.minI64, vecOpMin(_VE.int64), v);
    testVecopVVV(ctx, vw, UniOpVVV.minU8, vecOpMin(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.minU16, vecOpMin(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.minU32, vecOpMin(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.minU64, vecOpMin(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.maxI8, vecOpMax(_VE.int8), v);
    testVecopVVV(ctx, vw, UniOpVVV.maxI16, vecOpMax(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.maxI32, vecOpMax(_VE.int32), v);
    testVecopVVV(ctx, vw, UniOpVVV.maxI64, vecOpMax(_VE.int64), v);
    testVecopVVV(ctx, vw, UniOpVVV.maxU8, vecOpMax(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.maxU16, vecOpMax(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.maxU32, vecOpMax(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.maxU64, vecOpMax(_VE.uint64), v);
  }
}

void _testCmpInt(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.cmpEqU8, vecOpCmpEq(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpEqU16, vecOpCmpEq(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpEqU32, vecOpCmpEq(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpEqU64, vecOpCmpEq(_VE.uint64), v);
    // (As upstream, kCmpNeU8..U64 are not tested.)
    testVecopVVV(ctx, vw, UniOpVVV.cmpGtI8, vecOpCmpGt(_VE.int8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGtI16, vecOpCmpGt(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGtI32, vecOpCmpGt(_VE.int32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGtI64, vecOpCmpGt(_VE.int64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpGtU8, vecOpCmpGt(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGtU16, vecOpCmpGt(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGtU32, vecOpCmpGt(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGtU64, vecOpCmpGt(_VE.uint64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpGeI8, vecOpCmpGe(_VE.int8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGeI16, vecOpCmpGe(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGeI32, vecOpCmpGe(_VE.int32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGeI64, vecOpCmpGe(_VE.int64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpGeU8, vecOpCmpGe(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGeU16, vecOpCmpGe(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGeU32, vecOpCmpGe(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGeU64, vecOpCmpGe(_VE.uint64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpLtI8, vecOpCmpLt(_VE.int8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLtI16, vecOpCmpLt(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLtI32, vecOpCmpLt(_VE.int32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLtI64, vecOpCmpLt(_VE.int64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpLtU8, vecOpCmpLt(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLtU16, vecOpCmpLt(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLtU32, vecOpCmpLt(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLtU64, vecOpCmpLt(_VE.uint64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpLeI8, vecOpCmpLe(_VE.int8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLeI16, vecOpCmpLe(_VE.int16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLeI32, vecOpCmpLe(_VE.int32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLeI64, vecOpCmpLe(_VE.int64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpLeU8, vecOpCmpLe(_VE.uint8), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLeU16, vecOpCmpLe(_VE.uint16), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLeU32, vecOpCmpLe(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLeU64, vecOpCmpLe(_VE.uint64), v);
  }
}

void _testLogicalFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.andF32, vecOpAnd(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.andF64, vecOpAnd(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.orF32, vecOpOr(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.orF64, vecOpOr(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.xorF32, vecOpXor(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.xorF64, vecOpXor(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.andnF32, vecOpAndn(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.andnF64, vecOpAndn(_VE.uint64), v);
    testVecopVVV(ctx, vw, UniOpVVV.bicF32, vecOpBic(_VE.uint32), v);
    testVecopVVV(ctx, vw, UniOpVVV.bicF64, vecOpBic(_VE.uint64), v);
  }
}

void _testArithmeticFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  final kB = b.scalarOpBehavior == _zeroing ? _zeroing : _preserving;
  testVecopVVV(ctx, vw, UniOpVVV.addF32S, scalarOpFadd(kB, _f32));
  testVecopVVV(ctx, vw, UniOpVVV.addF64S, scalarOpFadd(kB, _f64));
  testVecopVVV(ctx, vw, UniOpVVV.subF32S, scalarOpFsub(kB, _f32));
  testVecopVVV(ctx, vw, UniOpVVV.subF64S, scalarOpFsub(kB, _f64));
  testVecopVVV(ctx, vw, UniOpVVV.mulF32S, scalarOpFmul(kB, _f32));
  testVecopVVV(ctx, vw, UniOpVVV.mulF64S, scalarOpFmul(kB, _f64));
  testVecopVVV(ctx, vw, UniOpVVV.divF32S, scalarOpFdiv(kB, _f32));
  testVecopVVV(ctx, vw, UniOpVVV.divF64S, scalarOpFdiv(kB, _f64));

  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.addF32, vecOpFadd(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.addF64, vecOpFadd(_f64), v);
    testVecopVVV(ctx, vw, UniOpVVV.subF32, vecOpFsub(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.subF64, vecOpFsub(_f64), v);
    testVecopVVV(ctx, vw, UniOpVVV.mulF32, vecOpFmul(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.mulF64, vecOpFmul(_f64), v);
    testVecopVVV(ctx, vw, UniOpVVV.divF32, vecOpFdiv(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.divF64, vecOpFdiv(_f64), v);
  }
}

/// "Testing madd (no-fma) (float)" or "Testing madd (fma) (float)".
void _testMaddFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  final kB = b.scalarOpBehavior == _zeroing ? _zeroing : _preserving;
  if (b.fmaddOpBehavior == FMAddOpBehavior.noFMA) {
    testVecopVVVV(ctx, vw, UniOpVVVV.mAddF32S, scalarOpFmaddNofma(kB, _f32), 0);
    testVecopVVVV(ctx, vw, UniOpVVVV.mAddF64S, scalarOpFmaddNofma(kB, _f64), 0);
    testVecopVVVV(ctx, vw, UniOpVVVV.mSubF32S, scalarOpFmsubNofma(kB, _f32), 0);
    testVecopVVVV(ctx, vw, UniOpVVVV.mSubF64S, scalarOpFmsubNofma(kB, _f64), 0);
    testVecopVVVV(
        ctx, vw, UniOpVVVV.nmAddF32S, scalarOpFnmaddNofma(kB, _f32), 0);
    testVecopVVVV(
        ctx, vw, UniOpVVVV.nmAddF64S, scalarOpFnmaddNofma(kB, _f64), 0);
    testVecopVVVV(
        ctx, vw, UniOpVVVV.nmSubF32S, scalarOpFnmsubNofma(kB, _f32), 0);
    testVecopVVVV(
        ctx, vw, UniOpVVVV.nmSubF64S, scalarOpFnmsubNofma(kB, _f64), 0);

    for (var v = 0; v < kNumVariationsVVVV; v++) {
      testVecopVVVV(ctx, vw, UniOpVVVV.mAddF32, vecOpFmaddNofma(_f32), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.mAddF64, vecOpFmaddNofma(_f64), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.mSubF32, vecOpFmsubNofma(_f32), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.mSubF64, vecOpFmsubNofma(_f64), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.nmAddF32, vecOpFnmaddNofma(_f32), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.nmAddF64, vecOpFnmaddNofma(_f64), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.nmSubF32, vecOpFnmsubNofma(_f32), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.nmSubF64, vecOpFnmsubNofma(_f64), v);
    }
  } else {
    if (b.valgrindFmaBug) {
      // (scalar FMA tests ignored due to a Valgrind bug!)
    } else {
      testVecopVVVV(ctx, vw, UniOpVVVV.mAddF32S, scalarOpFmaddFma(kB, _f32), 0);
      testVecopVVVV(ctx, vw, UniOpVVVV.mAddF64S, scalarOpFmaddFma(kB, _f64), 0);
      testVecopVVVV(ctx, vw, UniOpVVVV.mSubF32S, scalarOpFmsubFma(kB, _f32), 0);
      testVecopVVVV(ctx, vw, UniOpVVVV.mSubF64S, scalarOpFmsubFma(kB, _f64), 0);
      testVecopVVVV(
          ctx, vw, UniOpVVVV.nmAddF32S, scalarOpFnmaddFma(kB, _f32), 0);
      testVecopVVVV(
          ctx, vw, UniOpVVVV.nmAddF64S, scalarOpFnmaddFma(kB, _f64), 0);
      testVecopVVVV(
          ctx, vw, UniOpVVVV.nmSubF32S, scalarOpFnmsubFma(kB, _f32), 0);
      testVecopVVVV(
          ctx, vw, UniOpVVVV.nmSubF64S, scalarOpFnmsubFma(kB, _f64), 0);
    }

    for (var v = 0; v < kNumVariationsVVVV; v++) {
      testVecopVVVV(ctx, vw, UniOpVVVV.mAddF32, vecOpFmaddFma(_f32), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.mAddF64, vecOpFmaddFma(_f64), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.mSubF32, vecOpFmsubFma(_f32), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.mSubF64, vecOpFmsubFma(_f64), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.nmAddF32, vecOpFnmaddFma(_f32), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.nmAddF64, vecOpFnmaddFma(_f64), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.nmSubF32, vecOpFnmsubFma(_f32), v);
      testVecopVVVV(ctx, vw, UniOpVVVV.nmSubF64, vecOpFnmsubFma(_f64), v);
    }
  }
}

void _testMinMaxFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  if (_ujitX86) {
    testVecopVVV(
        ctx, vw, UniOpVVV.minF32S, scalarOpFminTernary(_preserving, _f32));
    testVecopVVV(
        ctx, vw, UniOpVVV.minF64S, scalarOpFminTernary(_preserving, _f64));
    testVecopVVV(
        ctx, vw, UniOpVVV.maxF32S, scalarOpFmaxTernary(_preserving, _f32));
    testVecopVVV(
        ctx, vw, UniOpVVV.maxF64S, scalarOpFmaxTernary(_preserving, _f64));

    for (var v = 0; v < kNumVariationsVVV; v++) {
      testVecopVVV(ctx, vw, UniOpVVV.minF32, vecOpFminTernary(_f32), v);
      testVecopVVV(ctx, vw, UniOpVVV.minF64, vecOpFminTernary(_f64), v);
      testVecopVVV(ctx, vw, UniOpVVV.maxF32, vecOpFmaxTernary(_f32), v);
      testVecopVVV(ctx, vw, UniOpVVV.maxF64, vecOpFmaxTernary(_f64), v);
    }
  }

  if (_ujitA64) {
    testVecopVVV(ctx, vw, UniOpVVV.minF32S, scalarOpFminFinite(_zeroing, _f32));
    testVecopVVV(ctx, vw, UniOpVVV.minF64S, scalarOpFminFinite(_zeroing, _f64));
    testVecopVVV(ctx, vw, UniOpVVV.maxF32S, scalarOpFmaxFinite(_zeroing, _f32));
    testVecopVVV(ctx, vw, UniOpVVV.maxF64S, scalarOpFmaxFinite(_zeroing, _f64));

    for (var v = 0; v < kNumVariationsVVV; v++) {
      testVecopVVV(ctx, vw, UniOpVVV.minF32, vecOpFminFinite(_f32), v);
      testVecopVVV(ctx, vw, UniOpVVV.minF64, vecOpFminFinite(_f64), v);
      testVecopVVV(ctx, vw, UniOpVVV.maxF32, vecOpFmaxFinite(_f32), v);
      testVecopVVV(ctx, vw, UniOpVVV.maxF64, vecOpFmaxFinite(_f64), v);
    }
  }
}

void _testCmpFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.cmpEqF32, vecOpFcmpoEq(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpEqF64, vecOpFcmpoEq(_f64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpNeF32, vecOpFcmpuNe(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpNeF64, vecOpFcmpuNe(_f64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpGtF32, vecOpFcmpoGt(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGtF64, vecOpFcmpoGt(_f64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpGeF32, vecOpFcmpoGe(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpGeF64, vecOpFcmpoGe(_f64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpLtF32, vecOpFcmpoLt(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLtF64, vecOpFcmpoLt(_f64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpLeF32, vecOpFcmpoLe(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpLeF64, vecOpFcmpoLe(_f64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpOrdF32, vecOpFcmpOrd(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpOrdF64, vecOpFcmpOrd(_f64), v);

    testVecopVVV(ctx, vw, UniOpVVV.cmpUnordF32, vecOpFcmpUnord(_f32), v);
    testVecopVVV(ctx, vw, UniOpVVV.cmpUnordF64, vecOpFcmpUnord(_f64), v);
  }
}

void _testHaddFloat(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.hAddF64, vecOpHaddF64, v);
  }
}

void _testCombine(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.combineLoHiU64, vecOpCombineLoHiU64, v);
    testVecopVVV(ctx, vw, UniOpVVV.combineLoHiF64, vecOpCombineLoHiU64, v);
    testVecopVVV(ctx, vw, UniOpVVV.combineHiLoU64, vecOpCombineHiLoU64, v);
    testVecopVVV(ctx, vw, UniOpVVV.combineHiLoF64, vecOpCombineHiLoU64, v);
  }
}

void _testInterleave(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.interleaveLoU8, vecOpInterleaveLoU8, v);
    testVecopVVV(ctx, vw, UniOpVVV.interleaveHiU8, vecOpInterleaveHiU8, v);
    testVecopVVV(ctx, vw, UniOpVVV.interleaveLoU16, vecOpInterleaveLoU16, v);
    testVecopVVV(ctx, vw, UniOpVVV.interleaveHiU16, vecOpInterleaveHiU16, v);
    testVecopVVV(ctx, vw, UniOpVVV.interleaveLoU32, vecOpInterleaveLoU32, v);
    testVecopVVV(ctx, vw, UniOpVVV.interleaveHiU32, vecOpInterleaveHiU32, v);
    testVecopVVV(ctx, vw, UniOpVVV.interleaveLoU64, vecOpInterleaveLoU64, v);
    testVecopVVV(ctx, vw, UniOpVVV.interleaveHiU64, vecOpInterleaveHiU64, v);
  }
}

void _testPacks(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVV; v++) {
    testVecopVVV(ctx, vw, UniOpVVV.packsI16I8, vecOpPacksI16I8, v);
    testVecopVVV(ctx, vw, UniOpVVV.packsI16U8, vecOpPacksI16U8, v);
    testVecopVVV(ctx, vw, UniOpVVV.packsI32I16, vecOpPacksI32I16, v);
    testVecopVVV(ctx, vw, UniOpVVV.packsI32U16, vecOpPacksI32U16, v);
  }
}

void _testAlignr(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVVI; v++) {
    for (var i = 1; i < 16; i++) {
      testVecopVVVI(ctx, vw, UniOpVVVI.alignrU128, vecOpAlignrU128, i, v);
    }
  }
}

void _testInterleaveShuffle(JitContext ctx, VecWidth vw, SimdBehaviors b) {
  for (var v = 0; v < kNumVariationsVVVI; v++) {
    for (var i = 0; i < 256; i++) {
      final imm = _swizzle4((i >> 6) & 3, (i >> 4) & 3, (i >> 2) & 3, i & 3);

      testVecopVVVI(ctx, vw, UniOpVVVI.interleaveShuffleU32x4,
          vecOpInterleaveShuffleU32x4, imm, v);
      testVecopVVVI(ctx, vw, UniOpVVVI.interleaveShuffleF32x4,
          vecOpInterleaveShuffleU32x4, imm, v);
    }

    for (var i = 0; i < 4; i++) {
      final imm = _swizzle2((i >> 1) & 1, i & 1);

      testVecopVVVI(ctx, vw, UniOpVVVI.interleaveShuffleU64x2,
          vecOpInterleaveShuffleU64x2, imm, v);
      testVecopVVVI(ctx, vw, UniOpVVVI.interleaveShuffleF64x2,
          vecOpInterleaveShuffleU64x2, imm, v);
    }
  }
}

/// The sections of `test_simd_ops()`, in upstream order.
const List<(String, _Section)> _simdSections = [
  ('mov', _testMov),
  ('broadcast', _testBroadcast),
  ('abs (int)', _testAbsInt),
  ('not (int)', _testNotInt),
  ('cvt (int)', _testCvtInt),
  ('abs (float)', _testAbsFloat),
  ('not (float)', _testNotFloat),
  ('rounding (float)', _testRoundingFloat),
  ('rcp (float)', _testRcpFloat),
  ('sqrt (float)', _testSqrtFloat),
  ('cvt (float)', _testCvtFloat),
  ('bit shift', _testBitShift),
  ('sllb_u128 & srlb_u128', _testSllbSrlb),
  ('swizzle_[lo|hi]_u16x4', _testSwizzleU16x4),
  ('swizzle_u32x4', _testSwizzleU32x4),
  ('swizzle_u64x2', _testSwizzleU64x2),
  ('logical (int)', _testLogicalInt),
  ('add / adds (int)', _testAddAdds),
  ('sub / subs (int)', _testSubSubs),
  ('mul (int)', _testMulInt),
  ('mhadd (int)', _testMhaddInt),
  ('madd (int)', _testMaddInt),
  ('min / max (int)', _testMinMaxInt),
  ('cmp (int)', _testCmpInt),
  ('logical (float)', _testLogicalFloat),
  ('arithmetic (float)', _testArithmeticFloat),
  ('madd (float)', _testMaddFloat),
  ('min / max (float)', _testMinMaxFloat),
  ('cmp (float)', _testCmpFloat),
  ('hadd (float)', _testHaddFloat),
  ('combine', _testCombine),
  ('interleave', _testInterleave),
  ('packs', _testPacks),
  ('alignr_u128', _testAlignr),
  ('interleave_shuffle', _testInterleaveShuffle),
];

void _checkFailures(JitContext ctx) {
  if (ctx.failures.isNotEmpty) {
    final summary = [for (final f in ctx.failures) '  ${f.split('\n').first}'];
    fail('${ctx.failures.length} failure(s):\n${summary.join('\n')}\n\n'
        '${ctx.failures.take(8).join('\n\n')}');
  }
}

/// Registers `test_simd_ops<vw>()` with [features] (one test per section).
void defineSimdOps(CpuFeatures features, VecWidth vw, {Object? skip}) {
  for (final (name, body) in _simdSections) {
    test('Testing $name', () {
      final ctx = JitContext(features);
      try {
        // We need to know some behaviors in advance so we can select the
        // right test function, so create a dummy compiler and extract the
        // necessary information from it.
        ctx.prepare();
        final uc = ctx.newUniCompiler();
        final behaviors = SimdBehaviors(
            uc.scalarOpBehavior, uc.fMAddOpBehavior, uc.floatToIntBehavior);

        body(ctx, vw, behaviors);
        _checkFailures(ctx);
      } finally {
        ctx.dispose();
      }
    }, skip: skip, timeout: const Timeout.factor(8));
  }
}

/// Registers `test_gp_ops()` with [features].
void defineGpOps(CpuFeatures features, {Object? skip}) {
  for (final (name, body) in <(String, void Function(JitContext))>[
    ('cond', testCondOps),
    ('m', testMOps),
    ('rm', testRMOps),
    ('mr', testMROps),
    ('rr', testRROps),
    ('rrr', testRRROps),
  ]) {
    test('test_${name}_ops', () {
      final ctx = JitContext(features);
      try {
        body(ctx);
        _checkFailures(ctx);
      } finally {
        ctx.dispose();
      }
    }, skip: skip, timeout: const Timeout.factor(4));
  }
}

// CPU feature profiles (test_x86_ops)
// ===================================

/// The x86 features modeled by [CpuFeatures], as a set of names.
Set<String> featureSet(CpuFeatures f) => {
      if (f.sse3) 'SSE3',
      if (f.pclmulqdq) 'PCLMULQDQ',
      if (f.ssse3) 'SSSE3',
      if (f.fma) 'FMA',
      if (f.sse41) 'SSE4_1',
      if (f.sse42) 'SSE4_2',
      if (f.popcnt) 'POPCNT',
      if (f.aesni) 'AESNI',
      if (f.avx) 'AVX',
      if (f.f16c) 'F16C',
      if (f.rdrand) 'RDRAND',
      if (f.fpu) 'FPU',
      if (f.cmov) 'CMOV',
      if (f.mmx) 'MMX',
      if (f.fxsr) 'FXSR',
      if (f.sse) 'SSE',
      if (f.sse2) 'SSE2',
      if (f.bmi1) 'BMI',
      if (f.avx2) 'AVX2',
      if (f.bmi2) 'BMI2',
      if (f.erms) 'ERMS',
      if (f.avx512f) 'AVX512_F',
      if (f.avx512dq) 'AVX512_DQ',
      if (f.avx512cd) 'AVX512_CD',
      if (f.rdseed) 'RDSEED',
      if (f.adx) 'ADX',
      if (f.avx512bw) 'AVX512_BW',
      if (f.avx512vl) 'AVX512_VL',
      if (f.vaes) 'VAES',
      if (f.vpclmulqdq) 'VPCLMULQDQ',
      if (f.avx512vnni) 'AVX512_VNNI',
      if (f.lzcnt) 'LZCNT',
      if (f.abm) 'ABM',
      if (f.x64) 'X64',
    };

CpuFeatures featuresFromSet(Set<String> s) => CpuFeatures(
      sse3: s.contains('SSE3'),
      pclmulqdq: s.contains('PCLMULQDQ'),
      ssse3: s.contains('SSSE3'),
      fma: s.contains('FMA'),
      sse41: s.contains('SSE4_1'),
      sse42: s.contains('SSE4_2'),
      popcnt: s.contains('POPCNT'),
      aesni: s.contains('AESNI'),
      avx: s.contains('AVX'),
      f16c: s.contains('F16C'),
      rdrand: s.contains('RDRAND'),
      fpu: s.contains('FPU'),
      cmov: s.contains('CMOV'),
      mmx: s.contains('MMX'),
      fxsr: s.contains('FXSR'),
      sse: s.contains('SSE'),
      sse2: s.contains('SSE2'),
      bmi1: s.contains('BMI'),
      avx2: s.contains('AVX2'),
      bmi2: s.contains('BMI2'),
      erms: s.contains('ERMS'),
      avx512f: s.contains('AVX512_F'),
      avx512dq: s.contains('AVX512_DQ'),
      avx512cd: s.contains('AVX512_CD'),
      rdseed: s.contains('RDSEED'),
      adx: s.contains('ADX'),
      avx512bw: s.contains('AVX512_BW'),
      avx512vl: s.contains('AVX512_VL'),
      vaes: s.contains('VAES'),
      vpclmulqdq: s.contains('VPCLMULQDQ'),
      avx512vnni: s.contains('AVX512_VNNI'),
      lzcnt: s.contains('LZCNT'),
      abm: s.contains('ABM'),
      x64: s.contains('X64'),
    );

/// A feature profile after filtering by the host features.
final class FeatureProfile {
  /// Index of the profile in upstream's `profiles[]`.
  final int index;
  final Set<String> filtered;
  final bool isHost;
  FeatureProfile(this.index, this.filtered, this.isHost);

  CpuFeatures get features => featuresFromSet(filtered);

  /// The name printed by upstream (`[ALL]` for the host features).
  String get name => isHost ? '[ALL]' : (filtered.toList()..sort()).join(' ');
}

bool _setEq(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// Filters [profiles] by [host] and skips a profile equal to the previous
/// filtered one, as upstream.
List<FeatureProfile> _filterProfiles(
    List<Set<String>> profiles, Set<String> host) {
  final out = <FeatureProfile>[];
  var first = true;
  Set<String> lastFiltered = {};
  for (var i = 0; i < profiles.length; i++) {
    final filtered = profiles[i].intersection(host);
    if (!first && _setEq(filtered, lastFiltered)) {
      continue;
    }
    out.add(FeatureProfile(i, filtered, _setEq(filtered, host)));
    first = false;
    lastFiltered = filtered;
  }
  return out;
}

/// Features that must always be available (upstream also lists I486 and
/// CMPXCHG8B, which [CpuFeatures] does not model).
const Set<String> _base = {'CMOV', 'FPU', 'SSE', 'SSE2'};

/// The GP profiles of `test_x86_ops()` (MOVBE is not modeled).
List<FeatureProfile> x86GpProfiles(CpuFeatures hostFeatures) {
  final host = featureSet(hostFeatures);
  final p0 = {..._base};
  final p1 = {...p0, 'ADX', 'BMI'};
  final p2 = {...p1, 'BMI2', 'LZCNT', 'POPCNT'};
  return _filterProfiles([p0, p1, p2, host], host);
}

/// The SIMD profiles of `test_x86_ops()`. Extensions that [CpuFeatures] does
/// not model (MOVBE, AVX_IFMA, AVX_NE_CONVERT, AVX_VNNI*, AVX512_IFMA/VBMI/
/// BITALG/VBMI2/VPOPCNTDQ/BF16/FP16) are left out; the UniCompiler does not
/// use them, so those profiles reduce to the previous one and are skipped.
List<FeatureProfile> x86SimdProfiles(CpuFeatures hostFeatures) {
  final host = featureSet(hostFeatures);
  final p = List<Set<String>>.filled(15, const {});
  p[0] = {..._base};
  p[1] = {...p[0], 'SSE3'};
  p[2] = {...p[1], 'SSSE3'};
  p[3] = {...p[2], 'SSE4_1'};
  p[4] = {...p[3], 'SSE4_2', 'ADX', 'BMI', 'BMI2', 'LZCNT', 'POPCNT'};
  p[5] = {...p[4], 'PCLMULQDQ'};
  p[6] = {...p[5], 'AVX'};
  p[7] = {...p[6], 'AVX2'};
  p[8] = {...p[7], 'F16C', 'FMA', 'VAES', 'VPCLMULQDQ'};
  p[9] = {...p[8]};
  // We start deliberately from a profile that doesn't contains AVX_xxx
  // extensions as these didn't exist when the first AVX512 CPUs were shipped.
  p[10] = {
    ...p[8],
    'AVX512_F',
    'AVX512_BW',
    'AVX512_DQ',
    'AVX512_CD',
    'AVX512_VL',
  };
  p[11] = {...p[10]};
  p[12] = {...p[11], 'AVX512_VNNI'};
  p[13] = {...p[12]};
  p[14] = host;
  return _filterProfiles(p, host);
}

/// Registers the x86 SIMD tests of the profiles whose upstream index is in
/// `[first, last]` (`test_simd_ops<k128>`, `<k256>` with AVX2 and `<k512>`
/// with AVX512_F). Skipped unless the host is x86-64.
void defineX86SimdProfiles(int first, int last) {
  if (!hostIsX64) {
    group('x86', () {
      test('SIMD ops', () {}, skip: skipUnlessX64Host);
    });
    return;
  }
  final profiles = x86SimdProfiles(CpuInfo.host().features)
      .where((p) => p.index >= first && p.index <= last)
      .toList();
  if (profiles.isEmpty) {
    test('x86 SIMD profiles $first..$last', () {},
        skip: 'the host features reduce these profiles to earlier ones');
    return;
  }
  for (final profile in profiles) {
    final f = profile.filtered;
    group('x86 #${profile.index} [${profile.name}]', () {
      group('128-bit', () => defineSimdOps(profile.features, VecWidth.k128));
      if (f.contains('AVX2')) {
        group('256-bit', () => defineSimdOps(profile.features, VecWidth.k256));
      }
      if (f.contains('AVX512_F')) {
        group('512-bit', () => defineSimdOps(profile.features, VecWidth.k512));
      }
    });
  }
}
