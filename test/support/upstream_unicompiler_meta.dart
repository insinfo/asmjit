// Port of the "SIMD - Metadata" section of
// asmjit-testing/tests/asmjit_test_unicompiler.cpp: `vec_op_name_xxx()` and
// `vec_op_info_xxx()` of every op, as `op: (name, info)` tables (extracted
// from the upstream switches). The element types select the random data of
// each argument and the comparison of the result (floats compare NaN == NaN).
// Ops under `#if defined(ASMJIT_UJIT_AARCH64)` exist in the Dart enums on
// every target, so they are always listed.
import 'package:asmjit/asmjit.dart';

import 'upstream_unicompiler_data.dart';

const Map<UniOpVV, (String, VecOpInfo)> vecOpMetaVV = {
  UniOpVV.mov: ('v_mov', VecOpInfo(VecElementType.uint8, VecElementType.uint8)),
  UniOpVV.movU64: (
    'v_mov_u64',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVV.broadcastU8Z: (
    'v_broadcast_u8z',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVV.broadcastU16Z: (
    'v_broadcast_u16z',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVV.broadcastU8: (
    'v_broadcast_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVV.broadcastU16: (
    'v_broadcast_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVV.broadcastU32: (
    'v_broadcast_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVV.broadcastU64: (
    'v_broadcast_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVV.broadcastF32: (
    'v_broadcast_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.broadcastF64: (
    'v_broadcast_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.broadcastV128U32: (
    'v_broadcast_v128_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVV.broadcastV128U64: (
    'v_broadcast_v128_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVV.broadcastV128F32: (
    'v_broadcast_v128_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.broadcastV128F64: (
    'v_broadcast_v128_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.broadcastV256U32: (
    'v_broadcast_v256_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVV.broadcastV256U64: (
    'v_broadcast_v256_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVV.broadcastV256F32: (
    'v_broadcast_v256_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.broadcastV256F64: (
    'v_broadcast_v256_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.absI8: (
    'v_abs_i8',
    VecOpInfo(VecElementType.uint8, VecElementType.int8)
  ),
  UniOpVV.absI16: (
    'v_abs_i16',
    VecOpInfo(VecElementType.uint16, VecElementType.int16)
  ),
  UniOpVV.absI32: (
    'v_abs_i32',
    VecOpInfo(VecElementType.uint32, VecElementType.int32)
  ),
  UniOpVV.absI64: (
    'v_abs_i64',
    VecOpInfo(VecElementType.uint64, VecElementType.int64)
  ),
  UniOpVV.notU32: (
    'v_not_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.int32)
  ),
  UniOpVV.notU64: (
    'v_not_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.int64)
  ),
  UniOpVV.cvtI8LoToI16: (
    'v_cvt_i8_lo_to_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int8)
  ),
  UniOpVV.cvtI8HiToI16: (
    'v_cvt_i8_hi_to_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int8)
  ),
  UniOpVV.cvtU8LoToU16: (
    'v_cvt_u8_lo_to_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint8)
  ),
  UniOpVV.cvtU8HiToU16: (
    'v_cvt_u8_hi_to_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint8)
  ),
  UniOpVV.cvtI8ToI32: (
    'v_cvt_i8_to_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int8)
  ),
  UniOpVV.cvtU8ToU32: (
    'v_cvt_u8_to_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint8)
  ),
  UniOpVV.cvtI16LoToI32: (
    'v_cvt_i16_lo_to_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int16)
  ),
  UniOpVV.cvtI16HiToI32: (
    'v_cvt_i16_hi_to_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int16)
  ),
  UniOpVV.cvtU16LoToU32: (
    'v_cvt_u16_lo_to_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint16)
  ),
  UniOpVV.cvtU16HiToU32: (
    'v_cvt_u16_hi_to_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint16)
  ),
  UniOpVV.cvtI32LoToI64: (
    'v_cvt_i32_lo_to_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int32)
  ),
  UniOpVV.cvtI32HiToI64: (
    'v_cvt_i32_hi_to_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int32)
  ),
  UniOpVV.cvtU32LoToU64: (
    'v_cvt_u32_lo_to_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint32)
  ),
  UniOpVV.cvtU32HiToU64: (
    'v_cvt_u32_hi_to_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint32)
  ),
  UniOpVV.absF32S: (
    's_abs_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.absF64S: (
    's_abs_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.absF32: (
    'v_abs_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.absF64: (
    'v_abs_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.negF32S: (
    's_neg_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.negF64S: (
    's_neg_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.negF32: (
    'v_neg_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.negF64: (
    'v_neg_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.notF32: (
    'v_not_f32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVV.notF64: (
    'v_not_f64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVV.truncF32S: (
    'v_trunc_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.truncF64S: (
    'v_trunc_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.truncF32: (
    'v_trunc_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.truncF64: (
    'v_trunc_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.floorF32S: (
    'v_floor_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.floorF64S: (
    'v_floor_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.floorF32: (
    'v_floor_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.floorF64: (
    'v_floor_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.ceilF32S: (
    'v_ceil_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.ceilF64S: (
    'v_ceil_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.ceilF32: (
    'v_ceil_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.ceilF64: (
    'v_ceil_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.roundEvenF32S: (
    'v_round_even_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.roundEvenF64S: (
    'v_round_even_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.roundEvenF32: (
    'v_round_even_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.roundEvenF64: (
    'v_round_even_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.roundHalfAwayF32S: (
    'v_round_half_away_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.roundHalfAwayF64S: (
    'v_round_half_away_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.roundHalfAwayF32: (
    'v_round_half_away_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.roundHalfAwayF64: (
    'v_round_half_away_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.roundHalfUpF32S: (
    'v_round_half_up_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.roundHalfUpF64S: (
    'v_round_half_up_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.roundHalfUpF32: (
    'v_round_half_up_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.roundHalfUpF64: (
    'v_round_half_up_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.rcpF32: (
    'v_rcp_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.rcpF64: (
    'v_rcp_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.sqrtF32S: (
    'v_sqrt_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.sqrtF64S: (
    'v_sqrt_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.sqrtF32: (
    'v_sqrt_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVV.sqrtF64: (
    'v_sqrt_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVV.cvtF32ToF64S: (
    'v_cvt_f32_to_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float32)
  ),
  UniOpVV.cvtF64ToF32S: (
    'v_cvt_f64_to_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float64)
  ),
  UniOpVV.cvtI32ToF32: (
    'v_cvt_i32_to_f32',
    VecOpInfo(VecElementType.float32, VecElementType.int32)
  ),
  UniOpVV.cvtF32LoToF64: (
    'v_cvt_f32_lo_to_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float32)
  ),
  UniOpVV.cvtF32HiToF64: (
    'v_cvt_f32_hi_to_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float32)
  ),
  UniOpVV.cvtF64ToF32Lo: (
    'v_cvt_f64_to_f32_lo',
    VecOpInfo(VecElementType.float32, VecElementType.float64)
  ),
  UniOpVV.cvtF64ToF32Hi: (
    'v_cvt_f64_to_f32_hi',
    VecOpInfo(VecElementType.float32, VecElementType.float64)
  ),
  UniOpVV.cvtI32LoToF64: (
    'v_cvt_i32_lo_to_f64',
    VecOpInfo(VecElementType.float64, VecElementType.int32)
  ),
  UniOpVV.cvtI32HiToF64: (
    'v_cvt_i32_hi_to_f64',
    VecOpInfo(VecElementType.float64, VecElementType.int32)
  ),
  UniOpVV.cvtTruncF32ToI32: (
    'v_cvt_trunc_f32_to_i32',
    VecOpInfo(VecElementType.int32, VecElementType.float32)
  ),
  UniOpVV.cvtTruncF64ToI32Lo: (
    'v_cvt_trunc_f64_to_i32_lo',
    VecOpInfo(VecElementType.int32, VecElementType.float64)
  ),
  UniOpVV.cvtTruncF64ToI32Hi: (
    'v_cvt_trunc_f64_to_i32_hi',
    VecOpInfo(VecElementType.int32, VecElementType.float64)
  ),
  UniOpVV.cvtRoundF32ToI32: (
    'v_cvt_round_f32_to_i32',
    VecOpInfo(VecElementType.int32, VecElementType.float32)
  ),
  UniOpVV.cvtRoundF64ToI32Lo: (
    'v_cvt_round_f64_to_i32_lo',
    VecOpInfo(VecElementType.int32, VecElementType.float64)
  ),
  UniOpVV.cvtRoundF64ToI32Hi: (
    'v_cvt_round_f64_to_i32_hi',
    VecOpInfo(VecElementType.int32, VecElementType.float64)
  ),
};

const Map<UniOpVVI, (String, VecOpInfo)> vecOpMetaVVI = {
  UniOpVVI.sllU16: (
    'v_sll_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.sllU32: (
    'v_sll_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.sllU64: (
    'v_sll_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.srlU16: (
    'v_srl_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.srlU32: (
    'v_srl_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.srlU64: (
    'v_srl_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.sraI16: (
    'v_sra_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVI.sraI32: (
    'v_sra_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVI.sraI64: (
    'v_sra_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int64)
  ),
  UniOpVVI.sllbU128: (
    'v_sllb_u128',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVI.srlbU128: (
    'v_srlb_u128',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVI.swizzleU16x4: (
    'v_swizzle_u16x4',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.swizzleLoU16x4: (
    'v_swizzle_lo_u16x4',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.swizzleHiU16x4: (
    'v_swizzle_hi_u16x4',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.swizzleU32x4: (
    'v_swizzle_u32x4',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.swizzleU64x2: (
    'v_swizzle_u64x2',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.swizzleF32x4: (
    'v_swizzle_f32x4',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVI.swizzleF64x2: (
    'v_swizzle_f64x2',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVI.swizzleU64x4: (
    'v_swizzle_u64x4',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.swizzleF64x4: (
    'v_swizzle_f64x4',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVI.extractV128I32: (
    'v_extract_v128_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVI.extractV128I64: (
    'v_extract_v128_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int64)
  ),
  UniOpVVI.extractV128F32: (
    'v_extract_v128_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVI.extractV128F64: (
    'v_extract_v128_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVI.extractV256I32: (
    'v_extract_v256_i32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.extractV256I64: (
    'v_extract_v256_i64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.extractV256F32: (
    'v_extract_v256_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVI.extractV256F64: (
    'v_extract_v256_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64)
  ),
  // #if defined(ASMJIT_UJIT_AARCH64)
  UniOpVVI.srlRndU16: (
    'v_srl_rnd_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.srlRndU32: (
    'v_srl_rnd_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.srlRndU64: (
    'v_srl_rnd_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.srlAccU16: (
    'v_srl_acc_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.srlAccU32: (
    'v_srl_acc_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.srlAccU64: (
    'v_srl_acc_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.srlRndAccU16: (
    'v_srl_rnd_acc_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.srlRndAccU32: (
    'v_srl_rnd_acc_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.srlRndAccU64: (
    'v_srl_rnd_acc_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.srlnLoU16: (
    'v_srln_lo_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.srlnHiU16: (
    'v_srln_hi_u16',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.srlnLoU32: (
    'v_srln_lo_u32',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.srlnHiU32: (
    'v_srln_hi_u32',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVI.srlnLoU64: (
    'v_srln_lo_u64',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVI.srlnHiU64: (
    'v_srln_hi_u64',
    VecOpInfo(VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVI.srlnRndLoU16: (
    'v_srln_rnd_lo_u16',
    VecOpInfo(VecElementType.uint8, VecElementType.uint16)
  ),
  UniOpVVI.srlnRndHiU16: (
    'v_srln_rnd_hi_u16',
    VecOpInfo(VecElementType.uint8, VecElementType.uint16)
  ),
  UniOpVVI.srlnRndLoU32: (
    'v_srln_rnd_lo_u32',
    VecOpInfo(VecElementType.uint16, VecElementType.uint32)
  ),
  UniOpVVI.srlnRndHiU32: (
    'v_srln_rnd_hi_u32',
    VecOpInfo(VecElementType.uint16, VecElementType.uint32)
  ),
  UniOpVVI.srlnRndLoU64: (
    'v_srln_rnd_lo_u64',
    VecOpInfo(VecElementType.uint32, VecElementType.uint64)
  ),
  UniOpVVI.srlnRndHiU64: (
    'v_srln_rnd_hi_u64',
    VecOpInfo(VecElementType.uint32, VecElementType.uint64)
  ),
  // #endif // ASMJIT_UJIT_AARCH64
};

const Map<UniOpVVV, (String, VecOpInfo)> vecOpMetaVVV = {
  UniOpVVV.andU32: (
    'v_and_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.andU64: (
    'v_and_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.orU32: (
    'v_or_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.orU64: (
    'v_or_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.xorU32: (
    'v_xor_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.xorU64: (
    'v_xor_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.andnU32: (
    'v_andn_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.andnU64: (
    'v_andn_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.bicU32: (
    'v_bic_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.bicU64: (
    'v_bic_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.avgrU8: (
    'v_avgr_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.avgrU16: (
    'v_avgr_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.addU8: (
    'v_add_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.addU16: (
    'v_add_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.addU32: (
    'v_add_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.addU64: (
    'v_add_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.subU8: (
    'v_sub_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.subU16: (
    'v_sub_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.subU32: (
    'v_sub_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.subU64: (
    'v_sub_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.addsI8: (
    'v_adds_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.addsU8: (
    'v_adds_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.addsI16: (
    'v_adds_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.addsU16: (
    'v_adds_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.subsI8: (
    'v_subs_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.subsU8: (
    'v_subs_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.subsI16: (
    'v_subs_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.subsU16: (
    'v_subs_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.mulU16: (
    'v_mul_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.mulU32: (
    'v_mul_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.mulU64: (
    'v_mul_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.mulhI16: (
    'v_mulh_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.mulhU16: (
    'v_mulh_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.mulU64LoU32: (
    'v_mul_u64_lo_u32',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint32)
  ),
  UniOpVVV.mHAddI16I32: (
    'v_mhadd_i16_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.minI8: (
    'v_min_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.minU8: (
    'v_min_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.minI16: (
    'v_min_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.minU16: (
    'v_min_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.minI32: (
    'v_min_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.minU32: (
    'v_min_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.minI64: (
    'v_min_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int64, VecElementType.int64)
  ),
  UniOpVVV.minU64: (
    'v_min_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.maxI8: (
    'v_max_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.maxU8: (
    'v_max_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.maxI16: (
    'v_max_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.maxU16: (
    'v_max_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.maxI32: (
    'v_max_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.maxU32: (
    'v_max_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.maxI64: (
    'v_max_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int64, VecElementType.int64)
  ),
  UniOpVVV.maxU64: (
    'v_max_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.cmpEqU8: (
    'v_cmp_eq_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.cmpEqU16: (
    'v_cmp_eq_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.cmpEqU32: (
    'v_cmp_eq_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.cmpEqU64: (
    'v_cmp_eq_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.cmpGtI8: (
    'v_cmp_gt_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.cmpGtU8: (
    'v_cmp_gt_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.cmpGtI16: (
    'v_cmp_gt_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.cmpGtU16: (
    'v_cmp_gt_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.cmpGtI32: (
    'v_cmp_gt_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.cmpGtU32: (
    'v_cmp_gt_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.cmpGtI64: (
    'v_cmp_gt_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int64, VecElementType.int64)
  ),
  UniOpVVV.cmpGtU64: (
    'v_cmp_gt_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.cmpGeI8: (
    'v_cmp_ge_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.cmpGeU8: (
    'v_cmp_ge_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.cmpGeI16: (
    'v_cmp_ge_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.cmpGeU16: (
    'v_cmp_ge_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.cmpGeI32: (
    'v_cmp_ge_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.cmpGeU32: (
    'v_cmp_ge_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.cmpGeI64: (
    'v_cmp_ge_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int64, VecElementType.int64)
  ),
  UniOpVVV.cmpGeU64: (
    'v_cmp_ge_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.cmpLtI8: (
    'v_cmp_lt_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.cmpLtU8: (
    'v_cmp_lt_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.cmpLtI16: (
    'v_cmp_lt_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.cmpLtU16: (
    'v_cmp_lt_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.cmpLtI32: (
    'v_cmp_lt_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.cmpLtU32: (
    'v_cmp_lt_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.cmpLtI64: (
    'v_cmp_lt_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int64, VecElementType.int64)
  ),
  UniOpVVV.cmpLtU64: (
    'v_cmp_lt_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.cmpLeI8: (
    'v_cmp_le_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.cmpLeU8: (
    'v_cmp_le_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.cmpLeI16: (
    'v_cmp_le_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.cmpLeU16: (
    'v_cmp_le_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.cmpLeI32: (
    'v_cmp_le_i32',
    VecOpInfo(VecElementType.int32, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.cmpLeU32: (
    'v_cmp_le_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.cmpLeI64: (
    'v_cmp_le_i64',
    VecOpInfo(VecElementType.int64, VecElementType.int64, VecElementType.int64)
  ),
  UniOpVVV.cmpLeU64: (
    'v_cmp_le_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.andF32: (
    'v_and_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.andF64: (
    'v_and_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.orF32: (
    'v_or_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.orF64: (
    'v_or_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.xorF32: (
    'v_xor_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.xorF64: (
    'v_xor_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.andnF32: (
    'v_andn_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.andnF64: (
    'v_andn_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.bicF32: (
    'v_bic_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.bicF64: (
    'v_bic_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.addF32S: (
    'v_add_f32s',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.addF64S: (
    'v_add_f64s',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.addF32: (
    'v_add_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.addF64: (
    'v_add_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.subF32S: (
    'v_sub_f32s',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.subF64S: (
    'v_sub_f64s',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.subF32: (
    'v_sub_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.subF64: (
    'v_sub_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.mulF32S: (
    'v_mul_f32s',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.mulF64S: (
    'v_mul_f64s',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.mulF32: (
    'v_mul_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.mulF64: (
    'v_mul_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.divF32S: (
    'v_div_f32s',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.divF64S: (
    'v_div_f64s',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.divF32: (
    'v_div_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.divF64: (
    'v_div_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.modF32S: (
    'v_mod_f32s',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.modF64S: (
    'v_mod_f64s',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.modF32: (
    'v_mod_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.modF64: (
    'v_mod_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.minF32S: (
    'v_min_f32s',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.minF64S: (
    'v_min_f64s',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.minF32: (
    'v_min_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.minF64: (
    'v_min_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.maxF32S: (
    'v_max_f32s',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.maxF64S: (
    'v_max_f64s',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.maxF32: (
    'v_max_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.maxF64: (
    'v_max_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpEqF32S: (
    'v_cmp_eq_f32s',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpEqF64S: (
    'v_cmp_eq_f64s',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpEqF32: (
    'v_cmp_eq_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpEqF64: (
    'v_cmp_eq_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpNeF32S: (
    'v_cmp_ne_f32s',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpNeF64S: (
    'v_cmp_ne_f64s',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpNeF32: (
    'v_cmp_ne_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpNeF64: (
    'v_cmp_ne_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpGtF32S: (
    'v_cmp_gt_f32s',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpGtF64S: (
    'v_cmp_gt_f64s',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpGtF32: (
    'v_cmp_gt_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpGtF64: (
    'v_cmp_gt_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpGeF32S: (
    'v_cmp_ge_f32s',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpGeF64S: (
    'v_cmp_ge_f64s',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpGeF32: (
    'v_cmp_ge_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpGeF64: (
    'v_cmp_ge_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpLtF32S: (
    'v_cmp_lt_f32s',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpLtF64S: (
    'v_cmp_lt_f64s',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpLtF32: (
    'v_cmp_lt_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpLtF64: (
    'v_cmp_lt_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpLeF32S: (
    'v_cmp_le_f32s',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpLeF64S: (
    'v_cmp_le_f64s',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpLeF32: (
    'v_cmp_le_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpLeF64: (
    'v_cmp_le_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpOrdF32S: (
    'v_cmp_ord_f32s',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpOrdF64S: (
    'v_cmp_ord_f64s',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpOrdF32: (
    'v_cmp_ord_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpOrdF64: (
    'v_cmp_ord_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpUnordF32S: (
    'v_cmp_unord_f32s',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpUnordF64S: (
    'v_cmp_unord_f64s',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.cmpUnordF32: (
    'v_cmp_unord_f32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.cmpUnordF64: (
    'v_cmp_unord_f64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.hAddF64: (
    'v_hadd_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.combineLoHiU64: (
    'v_combine_lo_hi_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.combineLoHiF64: (
    'v_combine_lo_hi_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.combineHiLoU64: (
    'v_combine_hi_lo_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.combineHiLoF64: (
    'v_combine_hi_lo_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.interleaveLoU8: (
    'v_interleave_lo_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.interleaveHiU8: (
    'v_interleave_hi_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.interleaveLoU16: (
    'v_interleave_lo_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.interleaveHiU16: (
    'v_interleave_hi_u16',
    VecOpInfo(
        VecElementType.uint16, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.interleaveLoU32: (
    'v_interleave_lo_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.interleaveHiU32: (
    'v_interleave_hi_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.interleaveLoU64: (
    'v_interleave_lo_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.interleaveHiU64: (
    'v_interleave_hi_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVV.interleaveLoF32: (
    'v_interleave_lo_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.interleaveHiF32: (
    'v_interleave_hi_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVV.interleaveLoF64: (
    'v_interleave_lo_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.interleaveHiF64: (
    'v_interleave_hi_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVV.packsI16I8: (
    'v_packs_i16_i8',
    VecOpInfo(VecElementType.int8, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.packsI16U8: (
    'v_packs_i16_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.packsI32I16: (
    'v_packs_i32_i16',
    VecOpInfo(VecElementType.int16, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.packsI32U16: (
    'v_packs_i32_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.swizzlevU8: (
    'v_swizzlev_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  // #if defined(ASMJIT_UJIT_AARCH64)
  UniOpVVV.mulwLoI8: (
    'v_mulw_lo_i8',
    VecOpInfo(VecElementType.int16, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.mulwLoU8: (
    'v_mulw_lo_u8',
    VecOpInfo(VecElementType.uint16, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.mulwHiI8: (
    'v_mulw_hi_i8',
    VecOpInfo(VecElementType.int16, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.mulwHiU8: (
    'v_mulw_hi_u8',
    VecOpInfo(VecElementType.uint16, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.mulwLoI16: (
    'v_mulw_lo_i16',
    VecOpInfo(VecElementType.int32, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.mulwLoU16: (
    'v_mulw_lo_u16',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.mulwHiI16: (
    'v_mulw_hi_i16',
    VecOpInfo(VecElementType.int32, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.mulwHiU16: (
    'v_mulw_hi_u16',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.mulwLoI32: (
    'v_mulw_lo_i32',
    VecOpInfo(VecElementType.int64, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.mulwLoU32: (
    'v_mulw_lo_u32',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.mulwHiI32: (
    'v_mulw_hi_i32',
    VecOpInfo(VecElementType.int64, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.mulwHiU32: (
    'v_mulw_hi_u32',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.mAddwLoI8: (
    'v_maddw_lo_i8',
    VecOpInfo(VecElementType.int16, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.mAddwLoU8: (
    'v_maddw_lo_u8',
    VecOpInfo(VecElementType.uint16, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.mAddwHiI8: (
    'v_maddw_hi_i8',
    VecOpInfo(VecElementType.int16, VecElementType.int8, VecElementType.int8)
  ),
  UniOpVVV.mAddwHiU8: (
    'v_maddw_hi_u8',
    VecOpInfo(VecElementType.uint16, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVV.mAddwLoI16: (
    'v_maddw_lo_i16',
    VecOpInfo(VecElementType.int32, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.mAddwLoU16: (
    'v_maddw_lo_u16',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.mAddwHiI16: (
    'v_maddw_hi_i16',
    VecOpInfo(VecElementType.int32, VecElementType.int16, VecElementType.int16)
  ),
  UniOpVVV.mAddwHiU16: (
    'v_maddw_hi_u16',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVV.mAddwLoI32: (
    'v_maddw_lo_i32',
    VecOpInfo(VecElementType.int64, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.mAddwLoU32: (
    'v_maddw_lo_u32',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVV.mAddwHiI32: (
    'v_maddw_hi_i32',
    VecOpInfo(VecElementType.int64, VecElementType.int32, VecElementType.int32)
  ),
  UniOpVVV.mAddwHiU32: (
    'v_maddw_hi_u32',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint32, VecElementType.uint32)
  ),
  // #endif // ASMJIT_UJIT_AARCH64
  // #if defined(ASMJIT_UJIT_X86)
  // UniOpVVV::kPermuteU8: not part of the port (AVX-512 VBMI permutes).
  // UniOpVVV::kPermuteU16: not part of the port (AVX-512 VBMI permutes).
  // UniOpVVV::kPermuteU32: not part of the port (AVX-512 VBMI permutes).
  // UniOpVVV::kPermuteU64: not part of the port (AVX-512 VBMI permutes).
  // #endif // ASMJIT_UJIT_X86
};

const Map<UniOpVVVI, (String, VecOpInfo)> vecOpMetaVVVI = {
  UniOpVVVI.alignrU128: (
    'v_alignr_u128',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8)
  ),
  UniOpVVVI.interleaveShuffleU32x4: (
    'v_interleave_shuffle_u32x4',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVVI.interleaveShuffleU64x2: (
    'v_interleave_shuffle_u64x2',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVVI.interleaveShuffleF32x4: (
    'v_interleave_shuffle_f32x4',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVI.interleaveShuffleF64x2: (
    'v_interleave_shuffle_f64x2',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVI.insertV128U32: (
    'v_insert_v128_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVVI.insertV128F32: (
    'v_insert_v128_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVI.insertV128U64: (
    'v_insert_v128_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVVI.insertV128F64: (
    'v_insert_v128_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVI.insertV256U32: (
    'v_insert_v256_u32',
    VecOpInfo(
        VecElementType.uint32, VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVVI.insertV256F32: (
    'v_insert_v256_f32',
    VecOpInfo(
        VecElementType.float32, VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVI.insertV256U64: (
    'v_insert_v256_u64',
    VecOpInfo(
        VecElementType.uint64, VecElementType.uint64, VecElementType.uint64)
  ),
  UniOpVVVI.insertV256F64: (
    'v_insert_v256_f64',
    VecOpInfo(
        VecElementType.float64, VecElementType.float64, VecElementType.float64)
  ),
};

const Map<UniOpVVVV, (String, VecOpInfo)> vecOpMetaVVVV = {
  UniOpVVVV.blendvU8: (
    'v_blendv_u8',
    VecOpInfo(VecElementType.uint8, VecElementType.uint8, VecElementType.uint8,
        VecElementType.uint8)
  ),
  UniOpVVVV.mAddU16: (
    'v_madd_u16',
    VecOpInfo(VecElementType.uint16, VecElementType.uint16,
        VecElementType.uint16, VecElementType.uint16)
  ),
  UniOpVVVV.mAddU32: (
    'v_madd_u32',
    VecOpInfo(VecElementType.uint32, VecElementType.uint32,
        VecElementType.uint32, VecElementType.uint32)
  ),
  UniOpVVVV.mAddF32S: (
    'v_madd_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32,
        VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVV.mAddF64S: (
    'v_madd_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64,
        VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVV.mAddF32: (
    'v_madd_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32,
        VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVV.mAddF64: (
    'v_madd_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64,
        VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVV.mSubF32S: (
    'v_msub_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32,
        VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVV.mSubF64S: (
    'v_msub_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64,
        VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVV.mSubF32: (
    'v_msub_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32,
        VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVV.mSubF64: (
    'v_msub_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64,
        VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVV.nmAddF32S: (
    'v_nmadd_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32,
        VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVV.nmAddF64S: (
    'v_nmadd_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64,
        VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVV.nmAddF32: (
    'v_nmadd_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32,
        VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVV.nmAddF64: (
    'v_nmadd_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64,
        VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVV.nmSubF32S: (
    'v_nmsub_f32s',
    VecOpInfo(VecElementType.float32, VecElementType.float32,
        VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVV.nmSubF64S: (
    'v_nmsub_f64s',
    VecOpInfo(VecElementType.float64, VecElementType.float64,
        VecElementType.float64, VecElementType.float64)
  ),
  UniOpVVVV.nmSubF32: (
    'v_nmsub_f32',
    VecOpInfo(VecElementType.float32, VecElementType.float32,
        VecElementType.float32, VecElementType.float32)
  ),
  UniOpVVVV.nmSubF64: (
    'v_nmsub_f64',
    VecOpInfo(VecElementType.float64, VecElementType.float64,
        VecElementType.float64, VecElementType.float64)
  ),
};
