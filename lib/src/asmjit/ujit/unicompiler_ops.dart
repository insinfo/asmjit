part of 'unicompiler.dart';

/// The vector instruction helpers of upstream's UniCompiler (the
/// `DEFINE_OP_2V`, `DEFINE_OP_2VI`, `DEFINE_OP_VM_*`, `DEFINE_OP_MV_*`,
/// `DEFINE_OP_3V`, `DEFINE_OP_3VI` and `DEFINE_OP_4V` lists and the inline
/// helpers that follow them in ujit/unicompiler.h), in upstream order and
/// with upstream names in lower camel case (`v_add_i8` -> [vAddI8]).
///
/// The operands are a register, a memory operand or an [OpArray] (upstream's
/// template overloads); memory variants take an [Alignment] as upstream.
extension UniCompilerVecOps on UniCompiler {
  void vMov(Object dst, Object src) => emit2v(UniOpVV.mov, dst, src);
  void vMovU64(Object dst, Object src) => emit2v(UniOpVV.movU64, dst, src);
  void vBroadcastU8z(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastU8Z, dst, src);
  void vBroadcastU16z(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastU16Z, dst, src);
  void vBroadcastU8(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastU8, dst, src);
  void vBroadcastU16(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastU16, dst, src);
  void vBroadcastU32(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastU32, dst, src);
  void vBroadcastU64(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastU64, dst, src);
  void vBroadcastF32(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastF32, dst, src);
  void vBroadcastF64(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastF64, dst, src);
  void vBroadcastV128U32(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastV128U32, dst, src);
  void vBroadcastV128U64(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastV128U64, dst, src);
  void vBroadcastV128F32(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastV128F32, dst, src);
  void vBroadcastV128F64(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastV128F64, dst, src);
  void vBroadcastV256U32(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastV256U32, dst, src);
  void vBroadcastV256U64(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastV256U64, dst, src);
  void vBroadcastV256F32(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastV256F32, dst, src);
  void vBroadcastV256F64(Object dst, Object src) =>
      emit2v(UniOpVV.broadcastV256F64, dst, src);
  void vAbsI8(Object dst, Object src) => emit2v(UniOpVV.absI8, dst, src);
  void vAbsI16(Object dst, Object src) => emit2v(UniOpVV.absI16, dst, src);
  void vAbsI32(Object dst, Object src) => emit2v(UniOpVV.absI32, dst, src);
  void vAbsI64(Object dst, Object src) => emit2v(UniOpVV.absI64, dst, src);
  void vNotU32(Object dst, Object src) => emit2v(UniOpVV.notU32, dst, src);
  void vNotU64(Object dst, Object src) => emit2v(UniOpVV.notU64, dst, src);
  void vCvtI8LoToI16(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI8LoToI16, dst, src);
  void vCvtI8HiToI16(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI8HiToI16, dst, src);
  void vCvtU8LoToU16(Object dst, Object src) =>
      emit2v(UniOpVV.cvtU8LoToU16, dst, src);
  void vCvtU8HiToU16(Object dst, Object src) =>
      emit2v(UniOpVV.cvtU8HiToU16, dst, src);
  void vCvtI8ToI32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI8ToI32, dst, src);
  void vCvtU8ToU32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtU8ToU32, dst, src);
  void vCvtI16LoToI32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI16LoToI32, dst, src);
  void vCvtI16HiToI32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI16HiToI32, dst, src);
  void vCvtU16LoToU32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtU16LoToU32, dst, src);
  void vCvtU16HiToU32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtU16HiToU32, dst, src);
  void vCvtI32LoToI64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI32LoToI64, dst, src);
  void vCvtI32HiToI64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI32HiToI64, dst, src);
  void vCvtU32LoToU64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtU32LoToU64, dst, src);
  void vCvtU32HiToU64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtU32HiToU64, dst, src);
  void sAbsF32(Object dst, Object src) => emit2v(UniOpVV.absF32S, dst, src);
  void sAbsF64(Object dst, Object src) => emit2v(UniOpVV.absF64S, dst, src);
  void vAbsF32(Object dst, Object src) => emit2v(UniOpVV.absF32, dst, src);
  void vAbsF64(Object dst, Object src) => emit2v(UniOpVV.absF64, dst, src);
  void sNegF32(Object dst, Object src) => emit2v(UniOpVV.negF32S, dst, src);
  void sNegF64(Object dst, Object src) => emit2v(UniOpVV.negF64S, dst, src);
  void vNegF32(Object dst, Object src) => emit2v(UniOpVV.negF32, dst, src);
  void vNegF64(Object dst, Object src) => emit2v(UniOpVV.negF64, dst, src);
  void vNotF32(Object dst, Object src) => emit2v(UniOpVV.notF32, dst, src);
  void vNotF64(Object dst, Object src) => emit2v(UniOpVV.notF64, dst, src);
  void sTruncF32(Object dst, Object src) => emit2v(UniOpVV.truncF32S, dst, src);
  void sTruncF64(Object dst, Object src) => emit2v(UniOpVV.truncF64S, dst, src);
  void vTruncF32(Object dst, Object src) => emit2v(UniOpVV.truncF32, dst, src);
  void vTruncF64(Object dst, Object src) => emit2v(UniOpVV.truncF64, dst, src);
  void sFloorF32(Object dst, Object src) => emit2v(UniOpVV.floorF32S, dst, src);
  void sFloorF64(Object dst, Object src) => emit2v(UniOpVV.floorF64S, dst, src);
  void vFloorF32(Object dst, Object src) => emit2v(UniOpVV.floorF32, dst, src);
  void vFloorF64(Object dst, Object src) => emit2v(UniOpVV.floorF64, dst, src);
  void sCeilF32(Object dst, Object src) => emit2v(UniOpVV.ceilF32S, dst, src);
  void sCeilF64(Object dst, Object src) => emit2v(UniOpVV.ceilF64S, dst, src);
  void vCeilF32(Object dst, Object src) => emit2v(UniOpVV.ceilF32, dst, src);
  void vCeilF64(Object dst, Object src) => emit2v(UniOpVV.ceilF64, dst, src);
  void sRoundEvenF32(Object dst, Object src) =>
      emit2v(UniOpVV.roundEvenF32S, dst, src);
  void sRoundEvenF64(Object dst, Object src) =>
      emit2v(UniOpVV.roundEvenF64S, dst, src);
  void vRoundEvenF32(Object dst, Object src) =>
      emit2v(UniOpVV.roundEvenF32, dst, src);
  void vRoundEvenF64(Object dst, Object src) =>
      emit2v(UniOpVV.roundEvenF64, dst, src);
  void sRoundHalfAwayF32(Object dst, Object src) =>
      emit2v(UniOpVV.roundHalfAwayF32S, dst, src);
  void sRoundHalfAwayF64(Object dst, Object src) =>
      emit2v(UniOpVV.roundHalfAwayF64S, dst, src);
  void vRoundHalfAwayF32(Object dst, Object src) =>
      emit2v(UniOpVV.roundHalfAwayF32, dst, src);
  void vRoundHalfAwayF64(Object dst, Object src) =>
      emit2v(UniOpVV.roundHalfAwayF64, dst, src);
  void sRoundHalfUpF32(Object dst, Object src) =>
      emit2v(UniOpVV.roundHalfUpF32S, dst, src);
  void sRoundHalfUpF64(Object dst, Object src) =>
      emit2v(UniOpVV.roundHalfUpF64S, dst, src);
  void vRoundHalfUpF32(Object dst, Object src) =>
      emit2v(UniOpVV.roundHalfUpF32, dst, src);
  void vRoundHalfUpF64(Object dst, Object src) =>
      emit2v(UniOpVV.roundHalfUpF64, dst, src);
  void vRcpF32(Object dst, Object src) => emit2v(UniOpVV.rcpF32, dst, src);
  void vRcpF64(Object dst, Object src) => emit2v(UniOpVV.rcpF64, dst, src);
  void sSqrtF32(Object dst, Object src) => emit2v(UniOpVV.sqrtF32S, dst, src);
  void sSqrtF64(Object dst, Object src) => emit2v(UniOpVV.sqrtF64S, dst, src);
  void vSqrtF32(Object dst, Object src) => emit2v(UniOpVV.sqrtF32, dst, src);
  void vSqrtF64(Object dst, Object src) => emit2v(UniOpVV.sqrtF64, dst, src);
  void sCvtF32ToF64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtF32ToF64S, dst, src);
  void sCvtF64ToF32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtF64ToF32S, dst, src);
  void vCvtI32ToF32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI32ToF32, dst, src);
  void vCvtF32LoToF64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtF32LoToF64, dst, src);
  void vCvtF32HiToF64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtF32HiToF64, dst, src);
  void vCvtF64ToF32Lo(Object dst, Object src) =>
      emit2v(UniOpVV.cvtF64ToF32Lo, dst, src);
  void vCvtF64ToF32Hi(Object dst, Object src) =>
      emit2v(UniOpVV.cvtF64ToF32Hi, dst, src);
  void vCvtI32LoToF64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI32LoToF64, dst, src);
  void vCvtI32HiToF64(Object dst, Object src) =>
      emit2v(UniOpVV.cvtI32HiToF64, dst, src);
  void vCvtTruncF32ToI32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtTruncF32ToI32, dst, src);
  void vCvtTruncF64ToI32Lo(Object dst, Object src) =>
      emit2v(UniOpVV.cvtTruncF64ToI32Lo, dst, src);
  void vCvtTruncF64ToI32Hi(Object dst, Object src) =>
      emit2v(UniOpVV.cvtTruncF64ToI32Hi, dst, src);
  void vCvtRoundF32ToI32(Object dst, Object src) =>
      emit2v(UniOpVV.cvtRoundF32ToI32, dst, src);
  void vCvtRoundF64ToI32Lo(Object dst, Object src) =>
      emit2v(UniOpVV.cvtRoundF64ToI32Lo, dst, src);
  void vCvtRoundF64ToI32Hi(Object dst, Object src) =>
      emit2v(UniOpVV.cvtRoundF64ToI32Hi, dst, src);

  void vSlliI16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sllU16, dst, src, imm);
  void vSlliU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sllU16, dst, src, imm);
  void vSlliI32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sllU32, dst, src, imm);
  void vSlliU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sllU32, dst, src, imm);
  void vSlliI64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sllU64, dst, src, imm);
  void vSlliU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sllU64, dst, src, imm);
  void vSrliU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlU16, dst, src, imm);
  void vSrliU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlU32, dst, src, imm);
  void vSrliU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlU64, dst, src, imm);
  void vSraiI16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sraI16, dst, src, imm);
  void vSraiI32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sraI32, dst, src, imm);
  void vSraiI64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sraI64, dst, src, imm);
  void vSllbU128(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.sllbU128, dst, src, imm);
  void vSrlbU128(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlbU128, dst, src, imm);
  void vSwizzleU16x4(Object dst, Object src, Swizzle4 imm) =>
      emit2vi(UniOpVVI.swizzleU16x4, dst, src, imm.value);
  void vSwizzleLoU16x4(Object dst, Object src, Swizzle4 imm) =>
      emit2vi(UniOpVVI.swizzleLoU16x4, dst, src, imm.value);
  void vSwizzleHiU16x4(Object dst, Object src, Swizzle4 imm) =>
      emit2vi(UniOpVVI.swizzleHiU16x4, dst, src, imm.value);
  void vSwizzleU32x4(Object dst, Object src, Swizzle4 imm) =>
      emit2vi(UniOpVVI.swizzleU32x4, dst, src, imm.value);
  void vSwizzleU64x2(Object dst, Object src, Swizzle2 imm) =>
      emit2vi(UniOpVVI.swizzleU64x2, dst, src, imm.value);
  void vSwizzleF32x4(Object dst, Object src, Swizzle4 imm) =>
      emit2vi(UniOpVVI.swizzleF32x4, dst, src, imm.value);
  void vSwizzleF64x2(Object dst, Object src, Swizzle2 imm) =>
      emit2vi(UniOpVVI.swizzleF64x2, dst, src, imm.value);
  void vSwizzleU64x4(Object dst, Object src, Swizzle4 imm) =>
      emit2vi(UniOpVVI.swizzleU64x4, dst, src, imm.value);
  void vSwizzleF64x4(Object dst, Object src, Swizzle4 imm) =>
      emit2vi(UniOpVVI.swizzleF64x4, dst, src, imm.value);
  void vExtractV128(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV128I32, dst, src, imm);
  void vExtractV128I32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV128I32, dst, src, imm);
  void vExtractV128I64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV128I64, dst, src, imm);
  void vExtractV128F32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV128F32, dst, src, imm);
  void vExtractV128F64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV128F64, dst, src, imm);
  void vExtractV256(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV256I32, dst, src, imm);
  void vExtractV256I32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV256I32, dst, src, imm);
  void vExtractV256I64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV256I64, dst, src, imm);
  void vExtractV256F32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV256F32, dst, src, imm);
  void vExtractV256F64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.extractV256F64, dst, src, imm);

  // AArch64 only (upstream defines these for ASMJIT_UJIT_AARCH64).
  void vSrliRndU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlRndU16, dst, src, imm);
  void vSrliRndU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlRndU32, dst, src, imm);
  void vSrliRndU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlRndU64, dst, src, imm);
  void vSrliAccU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlAccU16, dst, src, imm);
  void vSrliAccU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlAccU32, dst, src, imm);
  void vSrliAccU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlAccU64, dst, src, imm);
  void vSrliRndAccU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlRndAccU16, dst, src, imm);
  void vSrliRndAccU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlRndAccU32, dst, src, imm);
  void vSrliRndAccU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlRndAccU64, dst, src, imm);

  void vSrlniLoU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnLoU16, dst, src, imm);
  void vSrlniHiU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnHiU16, dst, src, imm);
  void vSrlniLoU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnLoU32, dst, src, imm);
  void vSrlniHiU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnHiU32, dst, src, imm);
  void vSrlniLoU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnLoU64, dst, src, imm);
  void vSrlniHiU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnHiU64, dst, src, imm);

  void vSrlniRndLoU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnRndLoU16, dst, src, imm);
  void vSrlniRndHiU16(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnRndHiU16, dst, src, imm);
  void vSrlniRndLoU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnRndLoU32, dst, src, imm);
  void vSrlniRndHiU32(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnRndHiU32, dst, src, imm);
  void vSrlniRndLoU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnRndLoU64, dst, src, imm);
  void vSrlniRndHiU64(Object dst, Object src, int imm) =>
      emit2vi(UniOpVVI.srlnRndHiU64, dst, src, imm);

  void vLoad8(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load8, dst, src, alignment: Alignment.byte1);
  void vLoadu16(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load16U16, dst, src, alignment: Alignment.byte1);
  void vLoada16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte2]) =>
      emitVM(UniOpVM.load16U16, dst, src, alignment: alignment);
  void vLoadu32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load32U32, dst, src, alignment: Alignment.byte1);
  void vLoada32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.load32U32, dst, src, alignment: alignment);
  void vLoadu32U32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load32U32, dst, src, alignment: Alignment.byte1);
  void vLoada32U32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.load32U32, dst, src, alignment: alignment);
  void vLoadu32F32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load32F32, dst, src, alignment: Alignment.byte1);
  void vLoada32F32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.load32F32, dst, src, alignment: alignment);
  void vLoadu64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load64U32, dst, src, alignment: Alignment.byte1);
  void vLoada64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.load64U32, dst, src, alignment: alignment);
  void vLoadu64U32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load64U32, dst, src, alignment: Alignment.byte1);
  void vLoada64U32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.load64U32, dst, src, alignment: alignment);
  void vLoadu64U64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load64U64, dst, src, alignment: Alignment.byte1);
  void vLoada64U64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.load64U64, dst, src, alignment: alignment);
  void vLoadu64F32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load64F32, dst, src, alignment: Alignment.byte1);
  void vLoada64F32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.load64F32, dst, src, alignment: alignment);
  void vLoadu64F64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load64F64, dst, src, alignment: Alignment.byte1);
  void vLoada64F64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.load64F64, dst, src, alignment: alignment);
  void vLoadu128(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load128U32, dst, src, alignment: Alignment.byte1);
  void vLoada128(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.load128U32, dst, src, alignment: alignment);
  void vLoadu128U32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load128U32, dst, src, alignment: Alignment.byte1);
  void vLoada128U32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.load128U32, dst, src, alignment: alignment);
  void vLoadu128U64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load128U64, dst, src, alignment: Alignment.byte1);
  void vLoada128U64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.load128U64, dst, src, alignment: alignment);
  void vLoadu128F32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load128F32, dst, src, alignment: Alignment.byte1);
  void vLoada128F32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.load128F32, dst, src, alignment: alignment);
  void vLoadu128F64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load128F64, dst, src, alignment: Alignment.byte1);
  void vLoada128F64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.load128F64, dst, src, alignment: alignment);
  void vLoadu256(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load256U32, dst, src, alignment: Alignment.byte1);
  void vLoada256(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.load256U32, dst, src, alignment: alignment);
  void vLoadu256U32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load256U32, dst, src, alignment: Alignment.byte1);
  void vLoada256U32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.load256U32, dst, src, alignment: alignment);
  void vLoadu256U64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load256U64, dst, src, alignment: Alignment.byte1);
  void vLoada256U64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.load256U64, dst, src, alignment: alignment);
  void vLoadu256F32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load256F32, dst, src, alignment: Alignment.byte1);
  void vLoada256F32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.load256F32, dst, src, alignment: alignment);
  void vLoadu256F64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load256F64, dst, src, alignment: Alignment.byte1);
  void vLoada256F64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.load256F64, dst, src, alignment: alignment);
  void vLoadu512(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load512U32, dst, src, alignment: Alignment.byte1);
  void vLoada512(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte64]) =>
      emitVM(UniOpVM.load512U32, dst, src, alignment: alignment);
  void vLoadu512U32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load512U32, dst, src, alignment: Alignment.byte1);
  void vLoada512U32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte64]) =>
      emitVM(UniOpVM.load512U32, dst, src, alignment: alignment);
  void vLoadu512U64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load512U64, dst, src, alignment: Alignment.byte1);
  void vLoada512U64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte64]) =>
      emitVM(UniOpVM.load512U64, dst, src, alignment: alignment);
  void vLoadu512F32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load512F32, dst, src, alignment: Alignment.byte1);
  void vLoada512F32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte64]) =>
      emitVM(UniOpVM.load512F32, dst, src, alignment: alignment);
  void vLoadu512F64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.load512F64, dst, src, alignment: Alignment.byte1);
  void vLoada512F64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte64]) =>
      emitVM(UniOpVM.load512F64, dst, src, alignment: alignment);
  void vLoaduvec(Object dst, BaseMem src) =>
      emitVM(UniOpVM.loadNU32, dst, src, alignment: Alignment.byte1);
  void vLoadavec(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadNU32, dst, src, alignment: alignment);
  void vLoaduvecU32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.loadNU32, dst, src, alignment: Alignment.byte1);
  void vLoadavecU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadNU32, dst, src, alignment: alignment);
  void vLoaduvecU64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.loadNU64, dst, src, alignment: Alignment.byte1);
  void vLoadavecU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadNU64, dst, src, alignment: alignment);
  void vLoaduvecF32(Object dst, BaseMem src) =>
      emitVM(UniOpVM.loadNF32, dst, src, alignment: Alignment.byte1);
  void vLoadavecF32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadNF32, dst, src, alignment: alignment);
  void vLoaduvecF64(Object dst, BaseMem src) =>
      emitVM(UniOpVM.loadNF64, dst, src, alignment: Alignment.byte1);
  void vLoadavecF64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadNF64, dst, src, alignment: alignment);

  void vLoadu16U8ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt16U8ToU64, dst, src, alignment: alignment);
  void vLoada16U8ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte2]) =>
      emitVM(UniOpVM.loadCvt16U8ToU64, dst, src, alignment: alignment);
  void vLoadu32U8ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32U8ToU64, dst, src, alignment: alignment);
  void vLoada32U8ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte2]) =>
      emitVM(UniOpVM.loadCvt32U8ToU64, dst, src, alignment: alignment);
  void vLoadu64U8ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64U8ToU64, dst, src, alignment: alignment);
  void vLoada64U8ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte2]) =>
      emitVM(UniOpVM.loadCvt64U8ToU64, dst, src, alignment: alignment);

  void vLoadu32I8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32I8ToI16, dst, src, alignment: alignment);
  void vLoada32I8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.loadCvt32I8ToI16, dst, src, alignment: alignment);
  void vLoadu32U8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32U8ToU16, dst, src, alignment: alignment);
  void vLoada32U8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.loadCvt32U8ToU16, dst, src, alignment: alignment);
  void vLoadu32I8ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32I8ToI32, dst, src, alignment: alignment);
  void vLoada32I8ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.loadCvt32I8ToI32, dst, src, alignment: alignment);
  void vLoadu32U8ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32U8ToU32, dst, src, alignment: alignment);
  void vLoada32U8ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.loadCvt32U8ToU32, dst, src, alignment: alignment);
  void vLoadu32I16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32I16ToI32, dst, src, alignment: alignment);
  void vLoada32I16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.loadCvt32I16ToI32, dst, src, alignment: alignment);
  void vLoadu32U16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32U16ToU32, dst, src, alignment: alignment);
  void vLoada32U16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.loadCvt32U16ToU32, dst, src, alignment: alignment);
  void vLoadu32I32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32I32ToI64, dst, src, alignment: alignment);
  void vLoada32I32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.loadCvt32I32ToI64, dst, src, alignment: alignment);
  void vLoadu32U32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt32U32ToU64, dst, src, alignment: alignment);
  void vLoada32U32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte4]) =>
      emitVM(UniOpVM.loadCvt32U32ToU64, dst, src, alignment: alignment);
  void vLoadu64I8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64I8ToI16, dst, src, alignment: alignment);
  void vLoada64I8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.loadCvt64I8ToI16, dst, src, alignment: alignment);
  void vLoadu64U8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64U8ToU16, dst, src, alignment: alignment);
  void vLoada64U8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.loadCvt64U8ToU16, dst, src, alignment: alignment);
  void vLoadu64I8ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64I8ToI32, dst, src, alignment: alignment);
  void vLoada64I8ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.loadCvt64I8ToI32, dst, src, alignment: alignment);
  void vLoadu64U8ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64U8ToU32, dst, src, alignment: alignment);
  void vLoada64U8ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.loadCvt64U8ToU32, dst, src, alignment: alignment);
  void vLoadu64I16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64I16ToI32, dst, src, alignment: alignment);
  void vLoada64I16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.loadCvt64I16ToI32, dst, src, alignment: alignment);
  void vLoadu64U16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64U16ToU32, dst, src, alignment: alignment);
  void vLoada64U16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.loadCvt64U16ToU32, dst, src, alignment: alignment);
  void vLoadu64I32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64I32ToI64, dst, src, alignment: alignment);
  void vLoada64I32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.loadCvt64I32ToI64, dst, src, alignment: alignment);
  void vLoadu64U32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt64U32ToU64, dst, src, alignment: alignment);
  void vLoada64U32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte8]) =>
      emitVM(UniOpVM.loadCvt64U32ToU64, dst, src, alignment: alignment);
  void vLoadu128I8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt128I8ToI16, dst, src, alignment: alignment);
  void vLoada128I8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.loadCvt128I8ToI16, dst, src, alignment: alignment);
  void vLoadu128U8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt128U8ToU16, dst, src, alignment: alignment);
  void vLoada128U8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.loadCvt128U8ToU16, dst, src, alignment: alignment);
  void vLoadu128I8ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt128I8ToI32, dst, src, alignment: alignment);
  void vLoada128I8ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.loadCvt128I8ToI32, dst, src, alignment: alignment);
  void vLoadu128U8ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt128U8ToU32, dst, src, alignment: alignment);
  void vLoada128U8ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.loadCvt128U8ToU32, dst, src, alignment: alignment);
  void vLoadu128I16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt128I16ToI32, dst, src, alignment: alignment);
  void vLoada128I16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.loadCvt128I16ToI32, dst, src, alignment: alignment);
  void vLoadu128U16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt128U16ToU32, dst, src, alignment: alignment);
  void vLoada128U16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.loadCvt128U16ToU32, dst, src, alignment: alignment);
  void vLoadu128I32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt128I32ToI64, dst, src, alignment: alignment);
  void vLoada128I32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.loadCvt128I32ToI64, dst, src, alignment: alignment);
  void vLoadu128U32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt128U32ToU64, dst, src, alignment: alignment);
  void vLoada128U32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte16]) =>
      emitVM(UniOpVM.loadCvt128U32ToU64, dst, src, alignment: alignment);
  void vLoadu256I8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt256I8ToI16, dst, src, alignment: alignment);
  void vLoada256I8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.loadCvt256I8ToI16, dst, src, alignment: alignment);
  void vLoadu256U8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt256U8ToU16, dst, src, alignment: alignment);
  void vLoada256U8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.loadCvt256U8ToU16, dst, src, alignment: alignment);
  void vLoadu256I16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt256I16ToI32, dst, src, alignment: alignment);
  void vLoada256I16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.loadCvt256I16ToI32, dst, src, alignment: alignment);
  void vLoadu256U16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt256U16ToU32, dst, src, alignment: alignment);
  void vLoada256U16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.loadCvt256U16ToU32, dst, src, alignment: alignment);
  void vLoadu256I32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt256I32ToI64, dst, src, alignment: alignment);
  void vLoada256I32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.loadCvt256I32ToI64, dst, src, alignment: alignment);
  void vLoadu256U32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvt256U32ToU64, dst, src, alignment: alignment);
  void vLoada256U32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte32]) =>
      emitVM(UniOpVM.loadCvt256U32ToU64, dst, src, alignment: alignment);
  void vLoaduvecI8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNI8ToI16, dst, src, alignment: alignment);
  void vLoadavecI8ToI16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNI8ToI16, dst, src, alignment: alignment);
  void vLoaduvecU8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNU8ToU16, dst, src, alignment: alignment);
  void vLoadavecU8ToU16(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNU8ToU16, dst, src, alignment: alignment);
  void vLoaduvecI8ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNI8ToI32, dst, src, alignment: alignment);
  void vLoadavecI8ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNI8ToI32, dst, src, alignment: alignment);
  void vLoaduvecU8ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNU8ToU32, dst, src, alignment: alignment);
  void vLoadavecU8ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNU8ToU32, dst, src, alignment: alignment);
  void vLoaduvecU8ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNU8ToU64, dst, src, alignment: alignment);
  void vLoadavecU8ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNU8ToU64, dst, src, alignment: alignment);
  void vLoaduvecI16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNI16ToI32, dst, src, alignment: alignment);
  void vLoadavecI16ToI32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNI16ToI32, dst, src, alignment: alignment);
  void vLoaduvecU16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNU16ToU32, dst, src, alignment: alignment);
  void vLoadavecU16ToU32(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNU16ToU32, dst, src, alignment: alignment);
  void vLoaduvecI32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNI32ToI64, dst, src, alignment: alignment);
  void vLoadavecI32ToI64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNI32ToI64, dst, src, alignment: alignment);
  void vLoaduvecU32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.byte1]) =>
      emitVM(UniOpVM.loadCvtNU32ToU64, dst, src, alignment: alignment);
  void vLoadavecU32ToU64(Object dst, BaseMem src,
          [Alignment alignment = Alignment.natural]) =>
      emitVM(UniOpVM.loadCvtNU32ToU64, dst, src, alignment: alignment);

  void vInsertU8(Object dst, BaseMem src, int idx) =>
      emitVM(UniOpVM.loadInsertU8, dst, src,
          alignment: Alignment.byte1, idx: idx);
  void vInsertU16(Object dst, BaseMem src, int idx) =>
      emitVM(UniOpVM.loadInsertU16, dst, src,
          alignment: Alignment.byte1, idx: idx);
  void vInsertU32(Object dst, BaseMem src, int idx) =>
      emitVM(UniOpVM.loadInsertU32, dst, src,
          alignment: Alignment.byte1, idx: idx);
  void vInsertU64(Object dst, BaseMem src, int idx) =>
      emitVM(UniOpVM.loadInsertU64, dst, src,
          alignment: Alignment.byte1, idx: idx);
  void vInsertF32(Object dst, BaseMem src, int idx) =>
      emitVM(UniOpVM.loadInsertF32, dst, src,
          alignment: Alignment.byte1, idx: idx);
  void vInsertF32x2(Object dst, BaseMem src, int idx) =>
      emitVM(UniOpVM.loadInsertF32x2, dst, src,
          alignment: Alignment.byte1, idx: idx);
  void vInsertF64(Object dst, BaseMem src, int idx) =>
      emitVM(UniOpVM.loadInsertF64, dst, src,
          alignment: Alignment.byte1, idx: idx);

  void vStore8(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store8, dst, src, alignment: Alignment.byte1);
  void vStoreu16(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store16U16, dst, src, alignment: Alignment.byte1);
  void vStorea16(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte2]) =>
      emitMV(UniOpMV.store16U16, dst, src, alignment: alignment);
  void vStoreu32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store32U32, dst, src, alignment: Alignment.byte1);
  void vStorea32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte4]) =>
      emitMV(UniOpMV.store32U32, dst, src, alignment: alignment);
  void vStoreu32U32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store32U32, dst, src, alignment: Alignment.byte1);
  void vStorea32U32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte4]) =>
      emitMV(UniOpMV.store32U32, dst, src, alignment: alignment);
  void vStoreu32F32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store32F32, dst, src, alignment: Alignment.byte1);
  void vStorea32F32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte4]) =>
      emitMV(UniOpMV.store32F32, dst, src, alignment: alignment);
  void vStoreu64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store64U32, dst, src, alignment: Alignment.byte1);
  void vStorea64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte8]) =>
      emitMV(UniOpMV.store64U32, dst, src, alignment: alignment);
  void vStoreu64U32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store64U32, dst, src, alignment: Alignment.byte1);
  void vStorea64U32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte8]) =>
      emitMV(UniOpMV.store64U32, dst, src, alignment: alignment);
  void vStoreu64U64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store64U64, dst, src, alignment: Alignment.byte1);
  void vStorea64U64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte8]) =>
      emitMV(UniOpMV.store64U64, dst, src, alignment: alignment);
  void vStoreu64F32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store64F32, dst, src, alignment: Alignment.byte1);
  void vStorea64F32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte8]) =>
      emitMV(UniOpMV.store64F32, dst, src, alignment: alignment);
  void vStoreu64F64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store64F64, dst, src, alignment: Alignment.byte1);
  void vStorea64F64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte8]) =>
      emitMV(UniOpMV.store64F64, dst, src, alignment: alignment);
  void vStoreu128(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store128U32, dst, src, alignment: Alignment.byte1);
  void vStorea128(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte16]) =>
      emitMV(UniOpMV.store128U32, dst, src, alignment: alignment);
  void vStoreu128U32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store128U32, dst, src, alignment: Alignment.byte1);
  void vStorea128U32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte16]) =>
      emitMV(UniOpMV.store128U32, dst, src, alignment: alignment);
  void vStoreu128U64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store128U64, dst, src, alignment: Alignment.byte1);
  void vStorea128U64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte16]) =>
      emitMV(UniOpMV.store128U64, dst, src, alignment: alignment);
  void vStoreu128F32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store128F32, dst, src, alignment: Alignment.byte1);
  void vStorea128F32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte16]) =>
      emitMV(UniOpMV.store128F32, dst, src, alignment: alignment);
  void vStoreu128F64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store128F64, dst, src, alignment: Alignment.byte1);
  void vStorea128F64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte16]) =>
      emitMV(UniOpMV.store128F64, dst, src, alignment: alignment);
  void vStoreu256(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store256U32, dst, src, alignment: Alignment.byte1);
  void vStorea256(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte32]) =>
      emitMV(UniOpMV.store256U32, dst, src, alignment: alignment);
  void vStoreu256U32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store256U32, dst, src, alignment: Alignment.byte1);
  void vStorea256U32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte32]) =>
      emitMV(UniOpMV.store256U32, dst, src, alignment: alignment);
  void vStoreu256U64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store256U64, dst, src, alignment: Alignment.byte1);
  void vStorea256U64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte32]) =>
      emitMV(UniOpMV.store256U64, dst, src, alignment: alignment);
  void vStoreu256F32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store256F32, dst, src, alignment: Alignment.byte1);
  void vStorea256F32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte32]) =>
      emitMV(UniOpMV.store256F32, dst, src, alignment: alignment);
  void vStoreu256F64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store256F64, dst, src, alignment: Alignment.byte1);
  void vStorea256F64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte32]) =>
      emitMV(UniOpMV.store256F64, dst, src, alignment: alignment);
  void vStoreu512(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store512U32, dst, src, alignment: Alignment.byte1);
  void vStorea512(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte64]) =>
      emitMV(UniOpMV.store512U32, dst, src, alignment: alignment);
  void vStoreu512U32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store512U32, dst, src, alignment: Alignment.byte1);
  void vStorea512U32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte64]) =>
      emitMV(UniOpMV.store512U32, dst, src, alignment: alignment);
  void vStoreu512U64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store512U64, dst, src, alignment: Alignment.byte1);
  void vStorea512U64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte64]) =>
      emitMV(UniOpMV.store512U64, dst, src, alignment: alignment);
  void vStoreu512F32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store512F32, dst, src, alignment: Alignment.byte1);
  void vStorea512F32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte64]) =>
      emitMV(UniOpMV.store512F32, dst, src, alignment: alignment);
  void vStoreu512F64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.store512F64, dst, src, alignment: Alignment.byte1);
  void vStorea512F64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.byte64]) =>
      emitMV(UniOpMV.store512F64, dst, src, alignment: alignment);
  void vStoreuvec(BaseMem dst, Object src) =>
      emitMV(UniOpMV.storeNU32, dst, src, alignment: Alignment.byte1);
  void vStoreavec(BaseMem dst, Object src,
          [Alignment alignment = Alignment.natural]) =>
      emitMV(UniOpMV.storeNU32, dst, src, alignment: alignment);
  void vStoreuvecU32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.storeNU32, dst, src, alignment: Alignment.byte1);
  void vStoreavecU32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.natural]) =>
      emitMV(UniOpMV.storeNU32, dst, src, alignment: alignment);
  void vStoreuvecU64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.storeNU64, dst, src, alignment: Alignment.byte1);
  void vStoreavecU64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.natural]) =>
      emitMV(UniOpMV.storeNU64, dst, src, alignment: alignment);
  void vStoreuvecF32(BaseMem dst, Object src) =>
      emitMV(UniOpMV.storeNF32, dst, src, alignment: Alignment.byte1);
  void vStoreavecF32(BaseMem dst, Object src,
          [Alignment alignment = Alignment.natural]) =>
      emitMV(UniOpMV.storeNF32, dst, src, alignment: alignment);
  void vStoreuvecF64(BaseMem dst, Object src) =>
      emitMV(UniOpMV.storeNF64, dst, src, alignment: Alignment.byte1);
  void vStoreavecF64(BaseMem dst, Object src,
          [Alignment alignment = Alignment.natural]) =>
      emitMV(UniOpMV.storeNF64, dst, src, alignment: alignment);

  void vStoreExtractU16(BaseMem dst, Object src, int idx) =>
      emitMV(UniOpMV.storeExtractU16, dst, src,
          alignment: Alignment.byte1, idx: idx);
  void vStoreExtractU32(BaseMem dst, Object src, int idx) =>
      emitMV(UniOpMV.storeExtractU32, dst, src,
          alignment: Alignment.byte1, idx: idx);
  void vStoreExtractU64(BaseMem dst, Object src, int idx) =>
      emitMV(UniOpMV.storeExtractU64, dst, src,
          alignment: Alignment.byte1, idx: idx);

  void vAndI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andU32, dst, src1, src2);
  void vAndU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andU32, dst, src1, src2);
  void vAndI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andU64, dst, src1, src2);
  void vAndU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andU64, dst, src1, src2);
  void vOrI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.orU32, dst, src1, src2);
  void vOrU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.orU32, dst, src1, src2);
  void vOrI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.orU64, dst, src1, src2);
  void vOrU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.orU64, dst, src1, src2);
  void vXorI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.xorU32, dst, src1, src2);
  void vXorU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.xorU32, dst, src1, src2);
  void vXorI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.xorU64, dst, src1, src2);
  void vXorU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.xorU64, dst, src1, src2);
  void vAndnI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andnU32, dst, src1, src2);
  void vAndnU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andnU32, dst, src1, src2);
  void vAndnI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andnU64, dst, src1, src2);
  void vAndnU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andnU64, dst, src1, src2);
  void vBicI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.bicU32, dst, src1, src2);
  void vBicU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.bicU32, dst, src1, src2);
  void vBicI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.bicU64, dst, src1, src2);
  void vBicU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.bicU64, dst, src1, src2);
  void vAvgrU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.avgrU8, dst, src1, src2);
  void vAvgrU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.avgrU16, dst, src1, src2);
  void vAddI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addU8, dst, src1, src2);
  void vAddU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addU8, dst, src1, src2);
  void vAddI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addU16, dst, src1, src2);
  void vAddU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addU16, dst, src1, src2);
  void vAddI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addU32, dst, src1, src2);
  void vAddU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addU32, dst, src1, src2);
  void vAddI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addU64, dst, src1, src2);
  void vAddU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addU64, dst, src1, src2);
  void vSubI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subU8, dst, src1, src2);
  void vSubU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subU8, dst, src1, src2);
  void vSubI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subU16, dst, src1, src2);
  void vSubU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subU16, dst, src1, src2);
  void vSubI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subU32, dst, src1, src2);
  void vSubU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subU32, dst, src1, src2);
  void vSubI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subU64, dst, src1, src2);
  void vSubU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subU64, dst, src1, src2);
  void vAddsI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addsI8, dst, src1, src2);
  void vAddsI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addsI16, dst, src1, src2);
  void vAddsU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addsU8, dst, src1, src2);
  void vAddsU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addsU16, dst, src1, src2);
  void vSubsI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subsI8, dst, src1, src2);
  void vSubsI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subsI16, dst, src1, src2);
  void vSubsU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subsU8, dst, src1, src2);
  void vSubsU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subsU16, dst, src1, src2);
  void vMulI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulU16, dst, src1, src2);
  void vMulU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulU16, dst, src1, src2);
  void vMulI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulU32, dst, src1, src2);
  void vMulU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulU32, dst, src1, src2);
  void vMulI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulU64, dst, src1, src2);
  void vMulU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulU64, dst, src1, src2);
  void vMulU64LoU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulU64LoU32, dst, src1, src2);
  void vMulhI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulhI16, dst, src1, src2);
  void vMulhU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulhU16, dst, src1, src2);
  void vMhaddI16ToI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mHAddI16I32, dst, src1, src2);
  void vMinI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minI8, dst, src1, src2);
  void vMinI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minI16, dst, src1, src2);
  void vMinI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minI32, dst, src1, src2);
  void vMinI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minI64, dst, src1, src2);
  void vMinU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minU8, dst, src1, src2);
  void vMinU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minU16, dst, src1, src2);
  void vMinU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minU32, dst, src1, src2);
  void vMinU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minU64, dst, src1, src2);
  void vMaxI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxI8, dst, src1, src2);
  void vMaxI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxI16, dst, src1, src2);
  void vMaxI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxI32, dst, src1, src2);
  void vMaxI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxI64, dst, src1, src2);
  void vMaxU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxU8, dst, src1, src2);
  void vMaxU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxU16, dst, src1, src2);
  void vMaxU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxU32, dst, src1, src2);
  void vMaxU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxU64, dst, src1, src2);
  void vCmpEqI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqU8, dst, src1, src2);
  void vCmpEqU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqU8, dst, src1, src2);
  void vCmpEqI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqU16, dst, src1, src2);
  void vCmpEqU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqU16, dst, src1, src2);
  void vCmpEqI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqU32, dst, src1, src2);
  void vCmpEqU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqU32, dst, src1, src2);
  void vCmpEqI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqU64, dst, src1, src2);
  void vCmpEqU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqU64, dst, src1, src2);
  void vCmpGtI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtI8, dst, src1, src2);
  void vCmpGtU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtU8, dst, src1, src2);
  void vCmpGtI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtI16, dst, src1, src2);
  void vCmpGtU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtU16, dst, src1, src2);
  void vCmpGtI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtI32, dst, src1, src2);
  void vCmpGtU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtU32, dst, src1, src2);
  void vCmpGtI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtI64, dst, src1, src2);
  void vCmpGtU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtU64, dst, src1, src2);
  void vCmpGeI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeI8, dst, src1, src2);
  void vCmpGeU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeU8, dst, src1, src2);
  void vCmpGeI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeI16, dst, src1, src2);
  void vCmpGeU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeU16, dst, src1, src2);
  void vCmpGeI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeI32, dst, src1, src2);
  void vCmpGeU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeU32, dst, src1, src2);
  void vCmpGeI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeI64, dst, src1, src2);
  void vCmpGeU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeU64, dst, src1, src2);
  void vCmpLtI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtI8, dst, src1, src2);
  void vCmpLtU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtU8, dst, src1, src2);
  void vCmpLtI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtI16, dst, src1, src2);
  void vCmpLtU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtU16, dst, src1, src2);
  void vCmpLtI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtI32, dst, src1, src2);
  void vCmpLtU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtU32, dst, src1, src2);
  void vCmpLtI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtI64, dst, src1, src2);
  void vCmpLtU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtU64, dst, src1, src2);
  void vCmpLeI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeI8, dst, src1, src2);
  void vCmpLeU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeU8, dst, src1, src2);
  void vCmpLeI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeI16, dst, src1, src2);
  void vCmpLeU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeU16, dst, src1, src2);
  void vCmpLeI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeI32, dst, src1, src2);
  void vCmpLeU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeU32, dst, src1, src2);
  void vCmpLeI64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeI64, dst, src1, src2);
  void vCmpLeU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeU64, dst, src1, src2);
  void vAndF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andF32, dst, src1, src2);
  void vAndF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andF64, dst, src1, src2);
  void vOrF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.orF32, dst, src1, src2);
  void vOrF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.orF64, dst, src1, src2);
  void vXorF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.xorF32, dst, src1, src2);
  void vXorF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.xorF64, dst, src1, src2);
  void vAndnF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andnF32, dst, src1, src2);
  void vAndnF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.andnF64, dst, src1, src2);
  void vBicF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.bicF32, dst, src1, src2);
  void vBicF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.bicF64, dst, src1, src2);
  void sAddF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addF32S, dst, src1, src2);
  void sAddF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addF64S, dst, src1, src2);
  void vAddF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addF32, dst, src1, src2);
  void vAddF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.addF64, dst, src1, src2);
  void sSubF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subF32S, dst, src1, src2);
  void sSubF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subF64S, dst, src1, src2);
  void vSubF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subF32, dst, src1, src2);
  void vSubF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.subF64, dst, src1, src2);
  void sMulF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulF32S, dst, src1, src2);
  void sMulF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulF64S, dst, src1, src2);
  void vMulF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulF32, dst, src1, src2);
  void vMulF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulF64, dst, src1, src2);
  void sDivF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.divF32S, dst, src1, src2);
  void sDivF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.divF64S, dst, src1, src2);
  void vDivF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.divF32, dst, src1, src2);
  void vDivF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.divF64, dst, src1, src2);
  void sModF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.modF32S, dst, src1, src2);
  void sModF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.modF64S, dst, src1, src2);
  void vModF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.modF32, dst, src1, src2);
  void vModF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.modF64, dst, src1, src2);
  void sMinF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minF32S, dst, src1, src2);
  void sMinF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minF64S, dst, src1, src2);
  void vMinF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minF32, dst, src1, src2);
  void vMinF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.minF64, dst, src1, src2);
  void sMaxF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxF32S, dst, src1, src2);
  void sMaxF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxF64S, dst, src1, src2);
  void vMaxF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxF32, dst, src1, src2);
  void vMaxF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.maxF64, dst, src1, src2);
  void sCmpEqF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqF32S, dst, src1, src2);
  void sCmpEqF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqF64S, dst, src1, src2);
  void vCmpEqF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqF32, dst, src1, src2);
  void vCmpEqF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpEqF64, dst, src1, src2);
  void sCmpNeF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpNeF32S, dst, src1, src2);
  void sCmpNeF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpNeF64S, dst, src1, src2);
  void vCmpNeF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpNeF32, dst, src1, src2);
  void vCmpNeF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpNeF64, dst, src1, src2);
  void sCmpGtF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtF32S, dst, src1, src2);
  void sCmpGtF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtF64S, dst, src1, src2);
  void vCmpGtF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtF32, dst, src1, src2);
  void vCmpGtF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGtF64, dst, src1, src2);
  void sCmpGeF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeF32S, dst, src1, src2);
  void sCmpGeF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeF64S, dst, src1, src2);
  void vCmpGeF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeF32, dst, src1, src2);
  void vCmpGeF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpGeF64, dst, src1, src2);
  void sCmpLtF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtF32S, dst, src1, src2);
  void sCmpLtF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtF64S, dst, src1, src2);
  void vCmpLtF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtF32, dst, src1, src2);
  void vCmpLtF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLtF64, dst, src1, src2);
  void sCmpLeF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeF32S, dst, src1, src2);
  void sCmpLeF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeF64S, dst, src1, src2);
  void vCmpLeF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeF32, dst, src1, src2);
  void vCmpLeF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpLeF64, dst, src1, src2);
  void sCmpOrdF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpOrdF32S, dst, src1, src2);
  void sCmpOrdF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpOrdF64S, dst, src1, src2);
  void vCmpOrdF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpOrdF32, dst, src1, src2);
  void vCmpOrdF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpOrdF64, dst, src1, src2);
  void sCmpUnordF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpUnordF32S, dst, src1, src2);
  void sCmpUnordF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpUnordF64S, dst, src1, src2);
  void vCmpUnordF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpUnordF32, dst, src1, src2);
  void vCmpUnordF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.cmpUnordF64, dst, src1, src2);
  void vHaddF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.hAddF64, dst, src1, src2);
  void vCombineLoHiU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.combineLoHiU64, dst, src1, src2);
  void vCombineLoHiF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.combineLoHiF64, dst, src1, src2);
  void vCombineHiLoU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.combineHiLoU64, dst, src1, src2);
  void vCombineHiLoF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.combineHiLoF64, dst, src1, src2);
  void vInterleaveLoU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveLoU8, dst, src1, src2);
  void vInterleaveHiU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveHiU8, dst, src1, src2);
  void vInterleaveLoU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveLoU16, dst, src1, src2);
  void vInterleaveHiU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveHiU16, dst, src1, src2);
  void vInterleaveLoU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveLoU32, dst, src1, src2);
  void vInterleaveHiU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveHiU32, dst, src1, src2);
  void vInterleaveLoU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveLoU64, dst, src1, src2);
  void vInterleaveHiU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveHiU64, dst, src1, src2);
  void vInterleaveLoF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveLoF32, dst, src1, src2);
  void vInterleaveHiF32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveHiF32, dst, src1, src2);
  void vInterleaveLoF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveLoF64, dst, src1, src2);
  void vInterleaveHiF64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.interleaveHiF64, dst, src1, src2);
  void vPacksI16I8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.packsI16I8, dst, src1, src2);
  void vPacksI16U8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.packsI16U8, dst, src1, src2);
  void vPacksI32I16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.packsI32I16, dst, src1, src2);
  void vPacksI32U16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.packsI32U16, dst, src1, src2);
  void vSwizzlevU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.swizzlevU8, dst, src1, src2);

  // AArch64 only (upstream defines these for ASMJIT_UJIT_AARCH64).
  void vMulwLoI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwLoI8, dst, src1, src2);
  void vMulwLoU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwLoU8, dst, src1, src2);
  void vMulwHiI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwHiI8, dst, src1, src2);
  void vMulwHiU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwHiU8, dst, src1, src2);
  void vMulwLoI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwLoI16, dst, src1, src2);
  void vMulwLoU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwLoU16, dst, src1, src2);
  void vMulwHiI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwHiI16, dst, src1, src2);
  void vMulwHiU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwHiU16, dst, src1, src2);
  void vMulwLoI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwLoI32, dst, src1, src2);
  void vMulwLoU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwLoU32, dst, src1, src2);
  void vMulwHiI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwHiI32, dst, src1, src2);
  void vMulwHiU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mulwHiU32, dst, src1, src2);
  void vMaddwLoI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwLoI8, dst, src1, src2);
  void vMaddwLoU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwLoU8, dst, src1, src2);
  void vMaddwHiI8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwHiI8, dst, src1, src2);
  void vMaddwHiU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwHiU8, dst, src1, src2);
  void vMaddwLoI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwLoI16, dst, src1, src2);
  void vMaddwLoU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwLoU16, dst, src1, src2);
  void vMaddwHiI16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwHiI16, dst, src1, src2);
  void vMaddwHiU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwHiU16, dst, src1, src2);
  void vMaddwLoI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwLoI32, dst, src1, src2);
  void vMaddwLoU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwLoU32, dst, src1, src2);
  void vMaddwHiI32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwHiI32, dst, src1, src2);
  void vMaddwHiU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.mAddwHiU32, dst, src1, src2);

  // X86 only (upstream defines these for ASMJIT_UJIT_X86).
  void vPermuteU8(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.permuteU8, dst, src1, src2);
  void vPermuteU16(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.permuteU16, dst, src1, src2);
  void vPermuteU32(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.permuteU32, dst, src1, src2);
  void vPermuteU64(Object dst, Object src1, Object src2) =>
      emit3v(UniOpVVV.permuteU64, dst, src1, src2);

  void vAlignrU128(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.alignrU128, dst, src1, src2, imm);
  void vInterleaveShuffleU32x4(
          Object dst, Object src1, Object src2, Swizzle4 imm) =>
      emit3vi(UniOpVVVI.interleaveShuffleU32x4, dst, src1, src2, imm.value);
  void vInterleaveShuffleU64x2(
          Object dst, Object src1, Object src2, Swizzle2 imm) =>
      emit3vi(UniOpVVVI.interleaveShuffleU64x2, dst, src1, src2, imm.value);
  void vInterleaveShuffleF32x4(
          Object dst, Object src1, Object src2, Swizzle4 imm) =>
      emit3vi(UniOpVVVI.interleaveShuffleF32x4, dst, src1, src2, imm.value);
  void vInterleaveShuffleF64x2(
          Object dst, Object src1, Object src2, Swizzle2 imm) =>
      emit3vi(UniOpVVVI.interleaveShuffleF64x2, dst, src1, src2, imm.value);
  void vInsertV128(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV128U32, dst, src1, src2, imm);
  void vInsertV128U32(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV128U32, dst, src1, src2, imm);
  void vInsertV128F32(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV128F32, dst, src1, src2, imm);
  void vInsertV128U64(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV128U64, dst, src1, src2, imm);
  void vInsertV128F64(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV128F64, dst, src1, src2, imm);
  void vInsertV256(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV256U32, dst, src1, src2, imm);
  void vInsertV256U32(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV256U32, dst, src1, src2, imm);
  void vInsertV256F32(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV256F32, dst, src1, src2, imm);
  void vInsertV256U64(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV256U64, dst, src1, src2, imm);
  void vInsertV256F64(Object dst, Object src1, Object src2, int imm) =>
      emit3vi(UniOpVVVI.insertV256F64, dst, src1, src2, imm);

  void vBlendvU8(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.blendvU8, dst, src1, src2, src3);
  void vMaddI16(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mAddU16, dst, src1, src2, src3);
  void vMaddU16(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mAddU16, dst, src1, src2, src3);
  void vMaddI32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mAddU32, dst, src1, src2, src3);
  void vMaddU32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mAddU32, dst, src1, src2, src3);
  void sMaddF32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mAddF32S, dst, src1, src2, src3);
  void sMaddF64(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mAddF64S, dst, src1, src2, src3);
  void vMaddF32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mAddF32, dst, src1, src2, src3);
  void vMaddF64(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mAddF64, dst, src1, src2, src3);
  void sMsubF32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mSubF32S, dst, src1, src2, src3);
  void sMsubF64(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mSubF64S, dst, src1, src2, src3);
  void vMsubF32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mSubF32, dst, src1, src2, src3);
  void vMsubF64(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.mSubF64, dst, src1, src2, src3);
  void sNmaddF32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.nmAddF32S, dst, src1, src2, src3);
  void sNmaddF64(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.nmAddF64S, dst, src1, src2, src3);
  void vNmaddF32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.nmAddF32, dst, src1, src2, src3);
  void vNmaddF64(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.nmAddF64, dst, src1, src2, src3);
  void sNmsubF32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.nmSubF32S, dst, src1, src2, src3);
  void sNmsubF64(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.nmSubF64S, dst, src1, src2, src3);
  void vNmsubF32(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.nmSubF32, dst, src1, src2, src3);
  void vNmsubF64(Object dst, Object src1, Object src2, Object src3) =>
      emit4v(UniOpVVVV.nmSubF64, dst, src1, src2, src3);

  void vSwapU32(Object dst, Object src) =>
      vSwizzleU32x4(dst, src, swizzle4(2, 3, 0, 1));
  void vSwapU64(Object dst, Object src) =>
      vSwizzleU64x2(dst, src, swizzle2(0, 1));
  void vSwapF32(Object dst, Object src) =>
      vSwizzleF32x4(dst, src, swizzle4(2, 3, 0, 1));
  void vSwapF64(Object dst, Object src) =>
      vSwizzleF64x2(dst, src, swizzle2(0, 1));

  void vDupLoU32(Object dst, Object src) =>
      vSwizzleU32x4(dst, src, swizzle4(2, 2, 0, 0));
  void vDupHiU32(Object dst, Object src) =>
      vSwizzleU32x4(dst, src, swizzle4(3, 3, 1, 1));
  void vDupLoU64(Object dst, Object src) =>
      vSwizzleU64x2(dst, src, swizzle2(0, 0));
  void vDupHiU64(Object dst, Object src) =>
      vSwizzleU64x2(dst, src, swizzle2(1, 1));
  void vDupLoF64(Object dst, Object src) =>
      vSwizzleF64x2(dst, src, swizzle2(0, 0));
  void vDupHiF64(Object dst, Object src) =>
      vSwizzleF64x2(dst, src, swizzle2(1, 1));

  void vZeroI(Object dst) => vXorI32(dst, dst, dst);
  void vZeroF(Object dst) => vXorF32(dst, dst, dst);
  void vZeroD(Object dst) => vXorF64(dst, dst, dst);
  void vOnesI(Object dst) => vCmpEqU8(dst, dst, dst);
}
