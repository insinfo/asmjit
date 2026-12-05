// Port of blend2d/pipeline/jit/pipecompiler_p.h and pipecompiler.cpp.

part of 'jit.dart';

/// Pipeline compiler (`PipeCompiler`).
class PipeCompiler extends UniCompiler {
  /// Function end hook (to add 'unlikely' branches).
  BaseNode? _funcEnd;

  /// Empty predicate, used in cases where a predicate is required, but it's
  /// empty.
  final PixelPredicate _emptyPredicate = PixelPredicate();

  /// `PipeCompiler(cc, features, cpu_hints)`: a UniCompiler that uses the
  /// Blend2D constant table ([JitCommonTable], `common_table`) of the
  /// target architecture.
  PipeCompiler(BaseCompiler cc, CpuFeatures features, int cpuHints)
      : super(cc,
            features: features,
            cpuHints: cpuHints,
            ctRef: VecConstTableRef(cc.environment.arch.isX86Family
                ? JitCommonTable.x86
                : JitCommonTable.a64));

  /// `ct<CommonTable>()`.
  @override
  JitCommonTable get ct => super.ct as JitCommonTable;

  /// `kMaxPlatformWidth`: 512 bits on x86, 128 bits on AArch64.
  VecWidth get kMaxPlatformWidth => isX86Family ? VecWidth.k512 : VecWidth.k128;

  /// The layout of the pipeline data structures (`BL_OFFSET_OF()`).
  PipeLayout get layout => is64Bit ? PipeLayout.p64 : PipeLayout.p32;

  /// `_gp_none`: an invalid GP register.
  BaseReg? get _gpNone => null;

  /// The x86 compiler (`cc` of an x86 build).
  X86Compiler get x86cc => cc as X86Compiler;

  /// The AArch64 compiler (`cc` of an AArch64 build).
  A64Compiler get a64cc => cc as A64Compiler;

  /// `cc->gpz(reg)`: [reg] as a native-sized GP register.
  BaseReg gpz(BaseReg reg) => is64Bit ? reg.r64 : reg.r32;

  // GP operations accepting `int` immediates and `Label` targets
  // ------------------------------------------------------------
  //
  // Upstream's operands convert implicitly from integers (`Imm`) and labels;
  // these overrides accept them too, so ported code reads as upstream.

  static Operand _op(Object o) => switch (o) {
        int() => Imm(o),
        Label() => LabelOp(o),
        _ => o as Operand,
      };

  /// `j(target[, condition])`: [target] is a [Label] or an operand.
  @override
  void j(Object target, [UniCondition? condition]) =>
      super.j(_op(target), condition);

  @override
  void mov(BaseReg dst, Object src) => super.mov(dst, _op(src));
  @override
  void and_(BaseReg dst, Object src1, Object src2) =>
      super.and_(dst, _op(src1), _op(src2));
  @override
  void or_(BaseReg dst, Object src1, Object src2) =>
      super.or_(dst, _op(src1), _op(src2));
  @override
  void xor_(BaseReg dst, Object src1, Object src2) =>
      super.xor_(dst, _op(src1), _op(src2));
  @override
  void bic(BaseReg dst, Object src1, Object src2) =>
      super.bic(dst, _op(src1), _op(src2));
  @override
  void add(BaseReg dst, Object src1, Object src2) =>
      super.add(dst, _op(src1), _op(src2));
  @override
  void sub(BaseReg dst, Object src1, Object src2) =>
      super.sub(dst, _op(src1), _op(src2));
  @override
  void mul(BaseReg dst, Object src1, Object src2) =>
      super.mul(dst, _op(src1), _op(src2));
  @override
  void udiv(BaseReg dst, Object src1, Object src2) =>
      super.udiv(dst, _op(src1), _op(src2));
  @override
  void umod(BaseReg dst, Object src1, Object src2) =>
      super.umod(dst, _op(src1), _op(src2));
  @override
  void smin(BaseReg dst, Object src1, Object src2) =>
      super.smin(dst, _op(src1), _op(src2));
  @override
  void smax(BaseReg dst, Object src1, Object src2) =>
      super.smax(dst, _op(src1), _op(src2));
  @override
  void umin(BaseReg dst, Object src1, Object src2) =>
      super.umin(dst, _op(src1), _op(src2));
  @override
  void umax(BaseReg dst, Object src1, Object src2) =>
      super.umax(dst, _op(src1), _op(src2));
  @override
  void shl(BaseReg dst, Object src1, Object src2) =>
      super.shl(dst, _op(src1), _op(src2));
  @override
  void shr(BaseReg dst, Object src1, Object src2) =>
      super.shr(dst, _op(src1), _op(src2));
  @override
  void sar(BaseReg dst, Object src1, Object src2) =>
      super.sar(dst, _op(src1), _op(src2));
  @override
  void rol(BaseReg dst, Object src1, Object src2) =>
      super.rol(dst, _op(src1), _op(src2));
  @override
  void ror(BaseReg dst, Object src1, Object src2) =>
      super.ror(dst, _op(src1), _op(src2));
  @override
  void sbound(BaseReg dst, Object src1, Object src2) =>
      super.sbound(dst, _op(src1), _op(src2));
  @override
  void cmov(BaseReg dst, Object sel, UniCondition condition) =>
      super.cmov(dst, _op(sel), condition);
  @override
  void select(BaseReg dst, Object sel1, Object sel2, UniCondition condition) =>
      super.select(dst, _op(sel1), _op(sel2), condition);

  // CPU SIMD Width and SIMD Width Utilities
  // ---------------------------------------

  /// `vec_width_of(data_width, pixel_count)`.
  VecWidth vecWidthOfPixels(DataWidth dataWidth, PixelCount pixelCount) =>
      vecWidthOfN(vecWidth, dataWidth, pixelCount);

  /// `vec_count_of(data_width, n)`.
  int vecCountOf_(DataWidth dataWidth, int n) =>
      vecCountOf(vecWidth, dataWidth, n);

  // Utilities
  // ---------

  PixelPredicate emptyPredicate() => _emptyPredicate;

  void vInv255U16(Object dst, Object src) {
    final u16_255 = simdConstSimilarTo(ct.p_00FF00FF00FF00FF, Bcst.k32, dst);
    vXorI32(dst, src, u16_255);
  }

  void vMul257HiU16(Object dst, Object src) {
    if (isX86Family) {
      vMulhU16(
          dst, src, simdConstSimilarTo(ct.p_0101010101010101, Bcst.kNA, dst));
    } else {
      vSrliAccU16(dst, src, 8);
      vSrliU16(dst, dst, 8);
    }
  }

  // TODO: [JIT] Consolidate this to only one implementation.
  void vDiv255U16(Object x) {
    if (isX86Family) {
      final p_0080008000800080 =
          simdConstSimilarTo(ct.p_0080008000800080, Bcst.kNA, x);

      vAddI16(x, x, p_0080008000800080);
      vMul257HiU16(x, x);
    } else {
      vSrliRndAccU16(x, x, 8);
      vSrliRndU16(x, x, 8);
    }
  }

  void vDiv255U16_2x(Object v0, Object v1) {
    if (isX86Family) {
      final p_0080008000800080 =
          simdConstSimilarTo(ct.p_0080008000800080, Bcst.kNA, v0);
      final p_0101010101010101 =
          simdConstSimilarTo(ct.p_0101010101010101, Bcst.kNA, v0);

      vAddI16(v0, v0, p_0080008000800080);
      vAddI16(v1, v1, p_0080008000800080);

      vMulhU16(v0, v0, p_0101010101010101);
      vMulhU16(v1, v1, p_0101010101010101);
    } else {
      vSrliRndAccU16(v0, v0, 8);
      vSrliRndAccU16(v1, v1, 8);
      vSrliRndU16(v0, v0, 8);
      vSrliRndU16(v1, v1, 8);
    }
  }

  /// `d = int(floor(a / b) * b)`.
  void vModPd(BaseReg d, BaseReg a, Object b) {
    if (isX86Family && !hasSse41) {
      final t = newVec128('vModTmp');

      vDivF64(d, a, b);
      vCvtTruncF64ToI32Lo(t, d);
      vCvtI32LoToF64(d, t);
      vMulF64(d, d, b);
    } else {
      vDivF64(d, a, b);
      vTruncF64(d, d);
      vMulF64(d, d, b);
    }
  }

  // Memory Loads & Stores with Predicate (X86)
  // ------------------------------------------

  /// `make_mask_predicate(predicate, last_n[, adjusted_count])`.
  BaseReg? makeMaskPredicate(PixelPredicate predicate, int lastN,
          [BaseReg? adjustedCount]) =>
      _pipeCompilerMakeMaskPredicate(this, predicate, lastN, adjustedCount);

  /// `make_vec_predicate32(predicate, last_n[, adjusted_count])`.
  BaseReg? makeVecPredicate32(PixelPredicate predicate, int lastN,
      [BaseReg? adjustedCount]) {
    assert(lastN <= 8);
    assert(lastN > 0 && (lastN & (lastN - 1)) == 0);

    BaseReg? vPred;
    if (!hasAvx) return vPred;

    final materializedCount = predicate._materializedCount;
    for (var i = 0; i < materializedCount; i++) {
      final p = predicate._materializedMasks[i];
      if (p.lastN == lastN && p.elementSize == 4) {
        // If the record was created it has to provide a mask register, not
        // any other register type.
        assert(p.mask!.isVec);
        return p.mask;
      }
    }

    if (materializedCount >= PixelPredicate.kMaterializedMaskCapacity) {
      return vPred;
    }

    if (lastN <= 4) {
      vPred = newVec128('@vPred128');
    } else if (lastN <= 8) {
      vPred = newVec256('@vPred256');
    } else {
      throw StateError('not reached');
    }

    final p = predicate._materializedMasks[materializedCount];
    p.lastN = lastN;
    p.elementSize = 4;
    p.mask = vPred;

    var gpCount = predicate.count;

    if (adjustedCount != null) {
      gpCount = adjustedCount;
    } else if (lastN < predicate.size) {
      gpCount = newGpz('@gp_count');
      and_(gpCount.cloneAs(predicate.count), predicate.count, Imm(lastN - 1));
    }

    final mem =
        getMemConst(ct.loadstore_msk8_data, ct.loadstore16_lo8_msk8_offset)
            .cloneWithIndex(gpz(gpCount), 3);
    x86cc.vpmovsxbd(vPred, mem);

    predicate._materializedCount++;
    return vPred;
  }

  void vLoadPredicatedU8(
      BaseReg dst, BaseMem src, int n, PixelPredicate predicate) {
    if (hasAvx512) {
      final kPred = makeMaskPredicate(predicate, n)!;
      x86cc.k(kPred as X86KReg).z().vmovdqu8(dst, src);
    } else {
      throw StateError('not reached');
    }
  }

  void vStorePredicatedU8(
      BaseMem dst, BaseReg src, int n, PixelPredicate predicate) {
    if (hasAvx512) {
      final kPred = makeMaskPredicate(predicate, n)!;
      x86cc.k(kPred as X86KReg).vmovdqu8(dst, src);
    } else {
      throw StateError('not reached');
    }
  }

  void vLoadPredicatedU32(
      BaseReg dst, BaseMem src, int n, PixelPredicate predicate) {
    if (hasAvx512) {
      final kPred = makeMaskPredicate(predicate, n)!;
      x86cc.k(kPred as X86KReg).z().vmovdqu32(dst, src);
    } else if (hasAvx) {
      final vPred = makeVecPredicate32(predicate, n)!;
      final instId = hasAvx2 ? X86InstId.kVpmaskmovd : X86InstId.kVmaskmovps;
      cc.inst(instId, [dst, vPred, src]);
    } else {
      throw StateError('not reached');
    }
  }

  void vStorePredicatedU32(
      BaseMem dst, BaseReg src, int n, PixelPredicate predicate) {
    if (hasAvx512) {
      final kPred = makeMaskPredicate(predicate, n)!;
      x86cc.k(kPred as X86KReg).vmovdqu32(dst, src);
    } else if (hasAvx) {
      final vPred = makeVecPredicate32(predicate, n)!;
      final instId = hasAvx2 ? X86InstId.kVpmaskmovd : X86InstId.kVmaskmovps;
      cc.inst(instId, [dst, vPred, src]);
    } else {
      throw StateError('not reached');
    }
  }

  // Emit - 'X' High Level Functionality
  // -----------------------------------

  /// Kind of a hack - if we don't have SSE4.1 we have to load the byte into
  /// GP register first and then we use 'PINSRW', which is provided by
  /// baseline SSE2. If we have SSE4.1 then it's much easier as we can load
  /// the byte by 'PINSRB'.
  void xInsertWordOrByte(BaseReg dst, BaseMem src, int wordIndex) {
    if (isX86Family) {
      if (hasSse41) {
        final m = src.cloneWithSize(1);
        vInsertU8(dst, m, wordIndex * 2);
      } else {
        final tmp = newGp32('@tmp');
        loadU8(tmp, src);
        sInsertU16(dst, tmp, wordIndex);
      }
    } else {
      vInsertU8(dst, src, wordIndex * 2);
    }
  }

  // Emit - Pixel Processing Utilities
  // ---------------------------------

  /// Pack 16-bit integers to unsigned 8-bit integers in an AVX2 and AVX512
  /// aware way.
  void xPacksI16U8(Object d, Object s1, Object s2) {
    if (isX86Family) {
      final first = s1 is VecArray ? s1[0] : s1 as BaseReg;
      if (first.isVec128) {
        vPacksI16U8(d, s1, s2);
      } else {
        final vType = VecWidthUtils.vecWidthOf(first);
        vPacksI16U8(d, s1, s2);
        final dv = d is VecArray
            ? d.cloneAs(vType)
            : (d as BaseReg).cloneAsWidth(vType);
        vSwizzleU64x4(dv, dv, swizzle4(3, 1, 2, 0));
      }
    } else {
      vPacksI16U8(d, s1, s2);
    }
  }

  void xStorePixel(
      BaseReg dPtr, BaseReg vSrc, int count, int bpp, Alignment alignment) {
    vStoreIany(memPtr(dPtr), vSrc, count * bpp, alignment);
  }

  void xStore32_ARGB(BaseMem dst, BaseReg vSrc) => vStorea32(dst, vSrc);

  void xMovzxBW_LoHi(BaseReg d0, BaseReg d1, BaseReg s) {
    assert(d0.id != d1.id);

    if (isX86Family) {
      if (hasSse41) {
        if (d0.id == s.id) {
          vSwizzleU32x4(d1, d0, swizzle4(1, 0, 3, 2));
          vCvtU8LoToU16(d0, d0);
          vCvtU8LoToU16(d1, d1);
        } else {
          vCvtU8LoToU16(d0, s);
          vSwizzleU32x4(d1, s, swizzle4(1, 0, 3, 2));
          vCvtU8LoToU16(d1, d1);
        }
      } else {
        final zero = simdVecConstSimilarTo(ct.p_0000000000000000, Bcst.k32, s);
        if (d1.id != s.id) {
          vInterleaveHiU8(d1, s, zero);
          vInterleaveLoU8(d0, s, zero);
        } else {
          vInterleaveLoU8(d0, s, zero);
          vInterleaveHiU8(d1, s, zero);
        }
      }
    } else {
      if (d0.id == s.id) {
        a64cc.sshll2(d1 as A64Vec, s as A64Vec, 0);
        a64cc.sshll(d0 as A64Vec, s, 0);
      } else {
        a64cc.sshll(d0 as A64Vec, s as A64Vec, 0);
        a64cc.sshll2(d1 as A64Vec, s, 0);
      }
    }
  }

  void vExpandAlphaLo16(Object d, Object s) =>
      vSwizzleLoU16x4(d, s, swizzle4(3, 3, 3, 3));

  void vExpandAlphaHi16(Object d, Object s) =>
      vSwizzleHiU16x4(d, s, swizzle4(3, 3, 3, 3));

  void vExpandAlpha16(Object d, Object s, [int useHiPart = 1]) {
    if (isX86Family) {
      if (useHiPart != 0) {
        if (hasAvx || (hasSsse3 && _sameOperand(d, s))) {
          vSwizzlevU8(
              d,
              s,
              simdConstSimilarTo(
                  ct.swizu8_32xxxxxx10xxxxxx_to_3232323210101010, Bcst.kNA, d));
        } else {
          vExpandAlphaHi16(d, s);
          vExpandAlphaLo16(d, d);
        }
      } else {
        vExpandAlphaLo16(d, s);
      }
    } else {
      vSwizzleU16x4(d, s, swizzle4(3, 3, 3, 3));
    }
  }

  /// `d == s` of upstream's templates (registers or operand arrays).
  static bool _sameOperand(Object a, Object b) {
    if (a is OpArray && b is OpArray) return a.equals(b);
    if (a is BaseReg && b is BaseReg) {
      return a.id == b.id && a.type == b.type;
    }
    return a == b;
  }

  void vExpandAlphaPS(Object d, Object s) =>
      vSwizzleU32x4(d, s, swizzle4(3, 3, 3, 3));

  void vFillAlpha255B(Object dst, Object src) => vOrI32(
      dst, src, simdConstSimilarTo(ct.p_FF000000FF000000, Bcst.k32, dst));

  void vFillAlpha255W(Object dst, Object src) => vOrI64(
      dst, src, simdConstSimilarTo(ct.p_00FF000000000000, Bcst.k64, dst));

  void vZeroAlphaB(Object dst, Object src) => vAndI32(
      dst, src, simdMemConstSimilarTo(ct.p_00FFFFFF00FFFFFF, Bcst.k32, dst));

  void vZeroAlphaW(Object dst, Object src) => vAndI64(
      dst, src, simdMemConstSimilarTo(ct.p_0000FFFFFFFFFFFF, Bcst.k64, dst));

  void vNegAlpha8B(Object dst, Object src) => vXorI32(
      dst, src, simdConstSimilarTo(ct.p_FF000000FF000000, Bcst.k32, dst));

  void vNegAlpha8W(Object dst, Object src) => vXorI64(
      dst, src, simdConstSimilarTo(ct.p_00FF000000000000, Bcst.k64, dst));

  void vNegRgb8B(Object dst, Object src) => vXorI32(
      dst, src, simdConstSimilarTo(ct.p_00FFFFFF00FFFFFF, Bcst.k32, dst));

  void vNegRgb8W(Object dst, Object src) => vXorI64(
      dst, src, simdConstSimilarTo(ct.p_000000FF00FF00FF, Bcst.k64, dst));

  /// Performs 32-bit unsigned modulo of 32-bit `a` (hi DWORD) with 32-bit
  /// `b` (lo DWORD).
  void xModI64HIxU64LO(BaseReg d, Object a, Object b) {
    final t0 = newVec128('t0');
    final t1 = newVec128('t1');

    vSwizzleU32x4(t1, b, swizzle4(3, 3, 2, 0));
    vSwizzleU32x4(d, a, swizzle4(2, 0, 3, 1));

    vCvtI32LoToF64(t1, t1);
    vCvtI32LoToF64(t0, d);
    vModPd(t0, t0, t1);
    vCvtTruncF64ToI32Lo(t0, t0);

    vSubI32(d, d, t0);
    vSwizzleU32x4(d, d, swizzle4(1, 3, 0, 2));
  }

  /// Performs 32-bit unsigned modulo of 32-bit `a` (hi DWORD) with 64-bit
  /// `b` (DOUBLE).
  void xModI64HIxDouble(BaseReg d, Object a, Object b) {
    final t0 = newVec128('t0');

    vSwizzleU32x4(d, a, swizzle4(2, 0, 3, 1));
    vCvtI32LoToF64(t0, d);
    vModPd(t0, t0, b);
    vCvtTruncF64ToI32Lo(t0, t0);

    vSubI32(d, d, t0);
    vSwizzleU32x4(d, d, swizzle4(1, 3, 0, 2));
  }

  void xExtractUnpackedAFromPackedARGB32_1(BaseReg d, BaseReg s) {
    vSwizzleLoU16x4(d, s, swizzle4(1, 1, 1, 1));
    vSrliU16(d, d, 8);
  }

  void xExtractUnpackedAFromPackedARGB32_2(BaseReg d, BaseReg s) {
    if (isX86Family && !hasSsse3) {
      vSwizzleLoU16x4(d, s, swizzle4(3, 3, 1, 1));
      vSwizzleU32x4(d, d, swizzle4(1, 1, 0, 0));
      vSrliU16(d, d, 8);
      return;
    }

    vSwizzlevU8(
        d,
        s,
        simdConstSimilarTo(
            ct.swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0, Bcst.kNA, d));
  }

  void xExtractUnpackedAFromPackedARGB32_4(BaseReg d0, BaseReg d1, BaseReg s) {
    assert(d0.id != d1.id);

    if (isX86Family && !hasSsse3) {
      if (d1.id != s.id) {
        vSwizzleHiU16x4(d1, s, swizzle4(3, 3, 1, 1));
        vSwizzleLoU16x4(d0, s, swizzle4(3, 3, 1, 1));

        vSwizzleU32x4(d1, d1, swizzle4(3, 3, 2, 2));
        vSwizzleU32x4(d0, d0, swizzle4(1, 1, 0, 0));

        vSrliU16(d1, d1, 8);
        vSrliU16(d0, d0, 8);
      } else {
        vSwizzleLoU16x4(d0, s, swizzle4(3, 3, 1, 1));
        vSwizzleHiU16x4(d1, s, swizzle4(3, 3, 1, 1));

        vSwizzleU32x4(d0, d0, swizzle4(1, 1, 0, 0));
        vSwizzleU32x4(d1, d1, swizzle4(3, 3, 2, 2));

        vSrliU16(d0, d0, 8);
        vSrliU16(d1, d1, 8);
      }
      return;
    }

    if (d0.id == s.id) {
      vSwizzlevU8(
          d1,
          s,
          simdConstSimilarTo(
              ct.swizu8_1xxx0xxxxxxxxxxx_to_z1z1z1z1z0z0z0z0, Bcst.kNA, d1));
      vSwizzlevU8(
          d0,
          s,
          simdConstSimilarTo(
              ct.swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0, Bcst.kNA, d0));
    } else {
      vSwizzlevU8(
          d0,
          s,
          simdConstSimilarTo(
              ct.swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0, Bcst.kNA, d0));
      vSwizzlevU8(
          d1,
          s,
          simdConstSimilarTo(
              ct.swizu8_1xxx0xxxxxxxxxxx_to_z1z1z1z1z0z0z0z0, Bcst.kNA, d1));
    }
  }

  /// `xPackU32ToU16Lo(d0, s0)`: [d0] and [s0] are both a `Vec` or both a
  /// `VecArray`.
  void xPackU32ToU16Lo(Object d0, Object s0) {
    if (d0 is VecArray) {
      s0 as VecArray;
      for (var i = 0; i < d0.size; i++) {
        xPackU32ToU16Lo(d0[i], s0[i]);
      }
      return;
    }
    d0 as BaseReg;
    s0 as BaseReg;
    if (isX86Family) {
      if (hasSse41) {
        vPacksI32U16(d0, s0, s0);
      } else if (hasSsse3) {
        vSwizzlevU8(
            d0,
            s0,
            simdConstSimilarTo(
                ct.swizu8_xx76xx54xx32xx10_to_7654321076543210, Bcst.kNA, d0));
      } else {
        // Sign extend and then use `packssdw()`.
        vSlliI32(d0, s0, 16);
        vSraiI32(d0, d0, 16);
        vPacksI32I16(d0, d0, d0);
      }
    } else {
      a64cc.sqxtun(d0.h4, s0.s4);
    }
  }

  /// `PipeInjectAtTheEnd`: runs [body] at the function end hook
  /// (`_func_end`), where 'unlikely' branches are placed.
  void injectAtTheEnd(void Function() body) =>
      scopedInject(cc, () => _funcEnd, (n) => _funcEnd = n, body);
}

// bl::Pipeline::PipeCompiler - Predicate Helpers
// ==============================================

BaseReg? _pipeCompilerMakeMaskPredicate(PipeCompiler pc,
    PixelPredicate predicate, int lastN, BaseReg? adjustedCount) {
  assert(lastN <= 64);
  assert(lastN > 0 && (lastN & (lastN - 1)) == 0);

  BaseReg? kPred;
  if (!pc.hasAvx512) return kPred;

  final materializedCount = predicate._materializedCount;
  for (var i = 0; i < materializedCount; i++) {
    final p = predicate._materializedMasks[i];
    if (p.lastN == lastN && p.elementSize == 0) {
      // If the record was created it has to provide a mask register, not
      // any other register type.
      assert(p.mask is X86KReg);
      return p.mask;
    }
  }

  if (materializedCount >= PixelPredicate.kMaterializedMaskCapacity) {
    return kPred;
  }

  final cc = pc.x86cc;
  final useBzhi = lastN <= 32 || pc.is64Bit;

  if (lastN <= 32) {
    kPred = cc.newKd('@k_pred');
  } else {
    kPred = cc.newKq('@k_pred');
  }

  final p = predicate._materializedMasks[materializedCount];
  p.lastN = lastN;
  p.elementSize = 0;
  p.mask = kPred;

  var gpCount = predicate.count;

  if (adjustedCount != null) {
    gpCount = adjustedCount;
  } else if (lastN < predicate.size) {
    gpCount = pc.newGpz('@gp_count');
    pc.and_(gpCount.cloneAs(predicate.count), predicate.count, Imm(lastN - 1));
  }

  if (useBzhi) {
    var gpPred = pc.newGpz('@gp_pred');

    if (lastN <= 32) gpPred = gpPred.r32;

    cc.mov(gpPred as X86Gp, -1);
    cc.bzhi(gpPred, gpPred, gpCount.cloneAs(gpPred) as X86Gp);

    if (lastN <= 32) {
      cc.kmovd(kPred, gpPred);
    } else {
      cc.kmovq(kPred, gpPred);
    }
  } else {
    final mem =
        pc.getMemConst(pc.ct.k_msk64_data).cloneWithIndex(pc.gpz(gpCount), 3);

    if (lastN <= 8) {
      cc.kmovb(kPred, mem);
    } else if (lastN <= 16) {
      cc.kmovw(kPred, mem);
    } else if (lastN <= 32) {
      cc.kmovd(kPred, mem);
    } else {
      cc.kmovq(kPred, mem);
    }
  }

  predicate._materializedCount++;
  return kPred;
}
