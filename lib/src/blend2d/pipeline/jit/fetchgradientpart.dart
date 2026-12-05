// Port of blend2d/pipeline/jit/fetchgradientpart_p.h and
// fetchgradientpart.cpp.

part of 'jit.dart';

// `Perm2x128` and `perm_2x128_imm()` of asmjit/ujit/ujitbase.h (not ported
// to the UJIT port yet; only the values used here).
const int _kPerm2x128ALo = 0;
const int _kPerm2x128Zero = 8;

/// `perm_2x128_imm(hi, lo)` (asmjit/ujit/ujitbase.h).
int _perm2x128Imm(int hi, int lo) => ((hi << 4) | lo) & 0xFF;

// bl::Pipeline::JIT::GradientDitheringContext
// ===========================================

void _rotateDitherBytesRight(PipeCompiler pc, BaseReg vec, BaseReg count) {
  final countAsIndex = pc.gpz(count);

  if (pc.isX86Family) {
    if (!pc.hasSsse3) {
      final lo = pc.tmpStack(StackId.kCustom, 32);
      final hi = lo.cloneAdjusted(16);

      pc.vStorea128(lo, vec);
      pc.vStorea128(hi, vec);

      final rotated = lo.cloneWithIndex(countAsIndex);
      pc.vLoadu128(vec, rotated);

      return;
    }
  }

  var mPred =
      pc.simdMemConstSimilarTo(pc.ct.swizu8_rotate_right[0], Bcst.kNA, vec);

  if (pc.isX86Family) {
    mPred = mPred.cloneWithIndex(countAsIndex);
    if (!pc.hasAvx) {
      final vPred = pc.newSimilarReg(vec, '@v_pred');
      pc.vLoadu128(vPred, mPred);
      pc.vSwizzlevU8(vec, vec, vPred);
      return;
    }
  } else {
    final base = pc.newGpz('@swizu8_rotate_base');
    // `cc->load_address_of(base, m_pred)` (`adr base, m_pred`).
    pc.cc.inst(A64InstId.kAdr, [base, mPred]);
    mPred = memPtrIndex(base, countAsIndex);
  }

  pc.vSwizzlevU8(vec, vec, mPred);
}

/// `GradientDitheringContext`.
final class GradientDitheringContext {
  final PipeCompiler pc;
  bool _isRectFill = false;
  BaseReg? _dmPosition;
  BaseReg? _dmOriginX;
  BaseReg? _dmValues;

  GradientDitheringContext(this.pc);

  /// Returns whether this dithering context is used in a rectangular fill.
  bool get isRectFill => _isRectFill;

  void initY(PipeFunction fn, BaseReg? x, BaseReg? y) {
    _dmPosition = pc.newGp32('dm.position');
    _dmOriginX = pc.newGp32('dm.origin_x');
    _dmValues = pc.newVecWithWidth(pc.vecWidth, 'dm.values');
    _isRectFill = x != null;

    final dmPosition = _dmPosition!;
    final dmOriginX = _dmOriginX!;

    pc.loadU32(dmPosition, memPtr(fn.ctxData, pc.layout.ctx('pixel_origin.y')));
    pc.loadU32(dmOriginX, memPtr(fn.ctxData, pc.layout.ctx('pixel_origin.x')));

    pc.add(dmPosition, dmPosition, y!.r32);
    if (isRectFill) pc.add(dmOriginX, dmOriginX, x!.r32);

    pc.and_(dmPosition, dmPosition, 15);
    if (isRectFill) pc.and_(dmOriginX, dmOriginX, 15);

    pc.shl(dmPosition, dmPosition, 5);
    if (isRectFill) pc.add(dmPosition, dmPosition, dmOriginX);
  }

  void advanceY() {
    pc.add(_dmPosition!, _dmPosition!, 16 * 2);
    pc.and_(_dmPosition!, _dmPosition!, 16 * 16 * 2 - 1);
  }

  void startAtX(BaseReg? x) {
    var dmPosition = _dmPosition!;

    if (!isRectFill) {
      // If not rectangular, we have to calculate the final position
      // according to `x`.
      dmPosition = pc.newGp32('dm.final_position');

      pc.mov(dmPosition, _dmOriginX!);
      pc.add(dmPosition, dmPosition, x!.r32);
      pc.and_(dmPosition, dmPosition, 15);
      pc.add(dmPosition, dmPosition, _dmPosition!);
    }

    final bayerMatrix16x16Offset = pc.ct.offsetOf(pc.ct.bayer_matrix_16x16);

    BaseMem m;
    if (pc.isX86Family) {
      if (pc.is32Bit) {
        m = X86Mem(
            index: dmPosition, displacement: pc.ctPtr + bayerMatrix16x16Offset);
      } else {
        pc.initVecConstTablePtr();
        m = memPtrIndex(pc.commonTablePtr!, dmPosition.r64, 0,
            bayerMatrix16x16Offset - pc.commonTableOffset);
      }
    } else {
      pc.initVecConstTablePtr();
      final ditherRow = pc.newGpz('@dither_row');
      pc.add(ditherRow, pc.commonTablePtr!,
          bayerMatrix16x16Offset - pc.commonTableOffset);
      m = memPtrIndex(ditherRow, dmPosition.r64);
    }

    if (_dmValues!.isVec128) {
      pc.vLoadu128(_dmValues!, m);
    } else {
      pc.vBroadcastV128U32(_dmValues!, m);
    }
  }

  void advanceX(BaseReg? x, BaseReg diff, bool diffWithinBounds) {
    if (diffWithinBounds) {
      _rotateDitherBytesRight(pc, _dmValues!, diff);
    } else {
      final diff0To15 = pc.newSimilarReg(diff, '@diff_0_to_15');
      pc.and_(diff0To15, diff, 0xF);
      _rotateDitherBytesRight(pc, _dmValues!, diff0To15);
    }
  }

  void advanceXAfterFetch(int n) {
    // The compiler would optimize this to a cheap shuffle whenever possible.
    pc.vAlignrU128(_dmValues!, _dmValues!, _dmValues!, n & 15);
  }

  void ditherUnpackedPixels(Pixel p, AdvanceMode advanceMode) {
    final vecWidth = VecWidthUtils.vecWidthOf(p.uc[0]);

    final shufflePredicate =
        pc.simdConst(pc.ct.swizu8_dither_rgba64_lo, Bcst.kNA_Unique, vecWidth);
    final ditherPredicate = pc.newSimilarReg(p.uc[0], 'dither_predicate');
    final ditherThreshold = pc.newSimilarReg(p.uc[0], 'dither_threshold');

    var dmValues = _dmValues!;

    switch (p.count) {
      case 1:
        if (pc.isX86Family && !pc.hasSsse3) {
          pc.vInterleaveLoU8(
              ditherPredicate,
              dmValues,
              pc.simdConstSimilarTo(
                  pc.ct.p_0000000000000000, Bcst.kNA, ditherPredicate));
          pc.vSwizzleLoU16x4(
              ditherPredicate, ditherPredicate, swizzle4(0, 0, 0, 0));
        } else {
          pc.vSwizzlevU8(ditherPredicate, dmValues.cloneAs(ditherPredicate),
              shufflePredicate);
        }

        pc.vSwizzleLoU16x4(ditherThreshold, p.uc[0], swizzle4(3, 3, 3, 3));
        pc.vAddsU16(p.uc[0], p.uc[0], ditherPredicate);
        pc.vMinU16(p.uc[0], p.uc[0], ditherThreshold);
        pc.vSrliU16(p.uc[0], p.uc[0], 8);

        if (advanceMode == AdvanceMode.kAdvance) {
          advanceXAfterFetch(1);
        }

      case 4:
      case 8:
      case 16:
        if (pc.isX86Family && !p.uc[0].isVec128) {
          for (var i = 0; i < p.uc.size; i++) {
            // At least AVX2: VPSHUFB is available...
            pc.vSwizzlevU8(ditherPredicate, dmValues.cloneAs(ditherPredicate),
                shufflePredicate);
            pc.vExpandAlpha16(ditherThreshold, p.uc[i]);
            pc.vAddsU16(p.uc[i], p.uc[i], ditherPredicate);
            pc.vMinU16(p.uc[i], p.uc[i], ditherThreshold);

            final swiz =
                p.uc[0].isVec256 ? swizzle4(0, 3, 2, 1) : swizzle4(1, 0, 3, 2);

            if (advanceMode == AdvanceMode.kNoAdvance) {
              if (i + 1 == p.uc.size) {
                break;
              }

              if (dmValues.id == _dmValues!.id) {
                dmValues = pc.newSimilarReg(ditherPredicate, 'dm.local');
                pc.vSwizzleU32x4(dmValues, _dmValues!.cloneAs(dmValues), swiz);
                continue;
              }
            }

            pc.vSwizzleU32x4(dmValues, dmValues, swiz);
          }
          pc.vSrliU16(p.uc, p.uc, 8);
        } else {
          for (var i = 0; i < p.uc.size; i++) {
            final dm =
                (i == 0) ? dmValues.cloneAs(ditherPredicate) : ditherPredicate;

            if (pc.isX86Family && !pc.hasSsse3) {
              pc.vInterleaveLoU8(
                  ditherPredicate,
                  dm,
                  pc.simdConstSimilarTo(
                      pc.ct.p_0000000000000000, Bcst.kNA, ditherPredicate));
              pc.vInterleaveLoU16(
                  ditherPredicate, ditherPredicate, ditherPredicate);
              pc.vSwizzleU32x4(
                  ditherPredicate, ditherPredicate, swizzle4(1, 1, 0, 0));
            } else {
              pc.vSwizzlevU8(ditherPredicate, dm, shufflePredicate);
            }

            pc.vExpandAlpha16(ditherThreshold, p.uc[i]);
            pc.vAddsU16(p.uc[i], p.uc[i], ditherPredicate);

            if (i + 1 < p.uc.size) {
              pc.vSwizzleLoU16x4(ditherPredicate,
                  dmValues.cloneAs(ditherPredicate), swizzle4(0, 3, 2, 1));
            }

            pc.vMinU16(p.uc[i], p.uc[i], ditherThreshold);
          }

          if (advanceMode == AdvanceMode.kAdvance) {
            final swiz =
                p.count == 4 ? swizzle4(0, 3, 2, 1) : swizzle4(1, 0, 3, 2);
            pc.vSwizzleU32x4(dmValues, dmValues, swiz);
          }

          pc.vSrliU16(p.uc, p.uc, 8);
        }

      default:
        throw StateError('not reached');
    }
  }
}

// bl::Pipeline::JIT::FetchGradientPart
// ====================================

/// Base class for all gradient fetch parts (`FetchGradientPart`).
class FetchGradientPart extends FetchPart {
  int _extendMode = ExtendMode.kPad;
  bool _ditheringEnabled = false;
  BaseReg? _tablePtr;
  final GradientDitheringContext _ditheringContext;

  FetchGradientPart(super.pc, super.fetchType, super.format)
      : _ditheringContext = GradientDitheringContext(pc);

  /// Returns the gradient extend mode.
  int get extendMode => _extendMode;

  /// Returns true if the gradient extend mode is Pad.
  bool get isPad => _extendMode == ExtendMode.kPad;

  /// Returns true if the gradient extend mode is RoR.
  bool get isRoR => _extendMode == ExtendMode.kRoR;

  bool get ditheringEnabled => _ditheringEnabled;

  void setDitheringEnabled(bool value) {
    _ditheringEnabled = value;
    if (value) _partFlags |= PipePartFlags.kAdvanceXNeedsX;
  }

  int get tablePtrShift => _ditheringEnabled ? 3 : 2;

  void fetchSinglePixel(Pixel dst, int flags, BaseReg idx) {
    final src = memPtrIndex(_tablePtr!, idx, tablePtrShift);
    if (ditheringEnabled) {
      pc.newVecArray(dst.uc, 1, VecWidth.k128, 'uc', prefix: dst.name);
      pc.vLoadu64(dst.uc[0], src);
      _ditheringContext.ditherUnpackedPixels(dst, AdvanceMode.kAdvance);
    } else {
      fetchPixel(
          pc, dst, flags, PixelFetchInfo.ofFormat(FormatExt.kPRGB32), src);
    }
  }

  /// `fetch_multiple_pixels()`: the overload without a callback passes
  /// `dummy_interleave_callback`; the lambda overload is a Dart closure.
  void fetchMultiplePixels(Pixel dst, PixelCount n, int flags, BaseReg idx,
      IndexLayout indexLayout, GatherMode mode,
      [InterleaveCallback cb = dummyInterleaveCallback]) {
    final src = memPtr(_tablePtr!);
    final idxShift = tablePtrShift;

    if (ditheringEnabled) {
      dst.setType(PixelType.kRGBA64);
      gatherPixels(
          pc,
          dst,
          n,
          PixelFlags.kUC,
          PixelFetchInfo.ofFormat(FormatExt.kPRGB64),
          src,
          idx,
          idxShift,
          indexLayout,
          mode,
          cb);
      _ditheringContext.ditherUnpackedPixels(
          dst,
          mode == GatherMode.kFetchAll
              ? AdvanceMode.kAdvance
              : AdvanceMode.kNoAdvance);

      dst.setType(PixelType.kRGBA32);
      satisfyPixels(pc, dst, flags);
    } else {
      gatherPixels(pc, dst, n, flags, fetchInfo, src, idx, idxShift,
          indexLayout, mode, cb);
    }
  }
}

// bl::Pipeline::JIT::FetchLinearGradientPart
// ==========================================

/// `FetchLinearGradientPart::LinearRegs`.
final class LinearRegs {
  late BaseReg dtGp;
  late BaseReg pt;
  late BaseReg dt;
  late BaseReg dtN;
  late BaseReg py;
  late BaseReg dy;
  late BaseReg maxi;
  late BaseReg rori;
  late BaseReg vIdx;
}

/// Linear gradient fetch part (`FetchLinearGradientPart`).
class FetchLinearGradientPart extends FetchGradientPart {
  final LinearRegs f = LinearRegs();

  FetchLinearGradientPart(super.pc, super.fetchType, super.format) {
    var dither = false;
    switch (fetchType) {
      case FetchType.kGradientLinearNNPad:
        _extendMode = ExtendMode.kPad;
      case FetchType.kGradientLinearNNRoR:
        _extendMode = ExtendMode.kRoR;
      case FetchType.kGradientLinearDitherPad:
        _extendMode = ExtendMode.kPad;
        dither = true;
      case FetchType.kGradientLinearDitherRoR:
        _extendMode = ExtendMode.kRoR;
        dither = true;
      default:
        throw StateError('not reached');
    }

    _maxVecWidthSupported = pc.kMaxPlatformWidth;

    addPartFlags(PipePartFlags.kExpensive |
        PipePartFlags.kMaskedAccess |
        PipePartFlags.kAdvanceXNeedsDiff);
    setDitheringEnabled(dither);
  }

  VecWidth get vecWidth =>
      VecWidth.values[math.min(pc.vecWidth.id, VecWidth.k256.id)];

  // Prepare
  // -------

  @override
  void preparePart() {
    if (pc.isX86Family) {
      _maxPixels = pc.hasSsse3 ? 8 : 4;
    } else {
      _maxPixels = 8;
    }
  }

  // Init & Fini
  // -----------

  @override
  void _initPart(PipeFunction fn, BaseReg? x, BaseReg? y) {
    final vw = vecWidth;

    // Local Registers
    // ---------------

    _tablePtr = pc.newGpz('f.table'); // Reg.
    f.pt = pc.newVecWithWidth(vw, 'f.pt'); // Reg.
    f.dt = pc.newVecWithWidth(vw, 'f.dt'); // Reg/Mem.
    f.dtN = pc.newVecWithWidth(vw, 'f.dt_n'); // Reg/Mem.
    f.py = pc.newVecWithWidth(vw, 'f.py'); // Reg/Mem.
    f.dy = pc.newVecWithWidth(vw, 'f.dy'); // Reg/Mem.
    f.maxi = pc.newVecWithWidth(vw, 'f.maxi'); // Reg/Mem.
    f.rori = pc.newVecWithWidth(vw, 'f.rori'); // Reg/Mem [RoR only].
    f.vIdx = pc.newVecWithWidth(vw, 'f.v_idx'); // Reg/Tmp.

    // In 64-bit mode it's easier to use IMUL for 64-bit multiplication
    // instead of SIMD, because we need to multiply a scalar anyway that we
    // then broadcast and add to our 'f.pt' vector.
    if (pc.is64Bit) {
      f.dtGp = pc.newGp64('f.dt_gp'); // Reg/Mem.
    }

    // Part Initialization
    // -------------------

    final l = pc.layout;
    pc.load(_tablePtr!, memPtr(fn.fetchData, l.gradient('lut.data')));

    if (ditheringEnabled) _ditheringContext.initY(fn, x, y);

    pc.sMovU32(f.py, y!);
    pc.vBroadcastU64(f.dy, memPtr(fn.fetchData, l.gradient('linear.dy.u64')));
    pc.vBroadcastU64(f.py, f.py);
    pc.vMulU64LoU32(f.py, f.dy, f.py);
    pc.vBroadcastU64(f.dt, memPtr(fn.fetchData, l.gradient('linear.dt.u64')));

    if (isPad) {
      pc.vBroadcastU16(f.maxi, memPtr(fn.fetchData, l.gradient('linear.maxi')));
    } else {
      pc.vBroadcastU32(f.maxi, memPtr(fn.fetchData, l.gradient('linear.maxi')));
      pc.vBroadcastU16(f.rori, memPtr(fn.fetchData, l.gradient('linear.rori')));
    }

    pc.vLoadu128(f.pt, memPtr(fn.fetchData, l.gradient('linear.pt')));
    pc.vSlliI64(f.dtN, f.dt, 1);

    if (pc.isX86Family) {
      if (pc.use256BitSimd) {
        pc.x86cc.vperm2i128(f.dtN, f.dtN, f.dtN,
            _perm2x128Imm(_kPerm2x128ALo, _kPerm2x128Zero));
        pc.x86cc.vperm2i128(
            f.pt, f.pt, f.pt, _perm2x128Imm(_kPerm2x128ALo, _kPerm2x128ALo));
        pc.vAddI64(f.pt, f.pt, f.dtN);
        pc.vSlliI64(f.dtN, f.dt, 2);
      }
    }

    pc.vAddI64(f.py, f.py, f.pt);

    if (pc.isX86Family) {
      // If we cannot use PACKUSDW, which was introduced by SSE4.1 we subtract
      // 32768 from the pointer and use PACKSSDW instead. However, if we do
      // this, we have to adjust everything else accordingly.
      if (isPad && !pc.hasSse41) {
        pc.vSubI32(f.py, f.py,
            pc.simdConstSimilarTo(ct.p_0000800000000000, Bcst.k32, f.py));
        pc.vSubI16(f.maxi, f.maxi,
            pc.simdConstSimilarTo(ct.p_8000800080008000, Bcst.kNA, f.maxi));
      }
    }

    if (pc.is64Bit) pc.sMovU64(f.dtGp, f.dt);

    if (isRectFill) {
      final adv = pc.newSimilarReg(f.dt, 'f.adv');
      calcAdvanceX(adv, x!);
      pc.vAddI64(f.py, f.py, adv);
    }

    if (pixelGranularity > 1) enterN();
  }

  @override
  void _finiPart() {}

  // Advance
  // -------

  @override
  void advanceY() {
    pc.vAddI64(f.py, f.py, f.dy);

    if (ditheringEnabled) _ditheringContext.advanceY();
  }

  @override
  void startAtX(BaseReg? x) {
    if (!isRectFill) {
      calcAdvanceX(f.pt, x!);
      pc.vAddI64(f.pt, f.pt, f.py);
    } else {
      pc.vMov(f.pt, f.py);
    }

    if (ditheringEnabled) _ditheringContext.startAtX(x);
  }

  /// `advance_x(x, diff)` calls `advance_x(x, diff, false)`.
  @override
  void advanceX(BaseReg? x, BaseReg? diff, [bool diffWithinBounds = false]) {
    final adv = pc.newSimilarReg(f.pt, 'f.adv');
    calcAdvanceX(adv, diff!);
    pc.vAddI64(f.pt, f.pt, adv);

    if (ditheringEnabled) {
      _ditheringContext.advanceX(x, diff, diffWithinBounds);
    }
  }

  void calcAdvanceX(BaseReg dst, BaseReg diff) {
    // Use 64-bit multiply on 64-bit targets as it's much shorter than doing
    // a vectorized 64x32 multiply.
    if (pc.is64Bit) {
      final advTmp = pc.newGp64('f.adv_tmp');
      pc.mul(advTmp, diff.r64, f.dtGp);
      pc.vBroadcastU64(dst, advTmp);
    } else {
      pc.vBroadcastU32(dst, diff);
      pc.vMulU64LoU32(dst, f.dt, dst);
    }
  }

  // Fetch
  // -----

  @override
  void enterN() {}

  @override
  void leaveN() {}

  @override
  void prefetchN() {}

  @override
  void postfetchN() {}

  @override
  void fetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    p.setCount(n);

    final gatherMode = predicate.gatherMode;

    switch (n) {
      case 1:
        assert(predicate.isEmpty);

        final rIdx = pc.newGp32('f.r_idx');
        final vIdx = pc.newVec128('f.v_idx');
        final vIdxLane = 1 + (!isPad ? 1 : 0);

        if (isPad) {
          if (pc.isX86Family && !pc.hasSse41) {
            pc.vPacksI32I16(vIdx, f.pt.v128, f.pt.v128);
            pc.vMinI16(vIdx, vIdx, f.maxi.v128);
            pc.vAddI16(vIdx, vIdx,
                pc.simdConstSimilarTo(ct.p_8000800080008000, Bcst.kNA, vIdx));
          } else {
            pc.vPacksI32U16(vIdx, f.pt.v128, f.pt.v128);
            pc.vMinU16(vIdx, vIdx, f.maxi.v128);
          }
        } else {
          final vTmp = pc.newVec128('f.v_tmp');
          pc.vAndI32(vIdx, f.pt.v128, f.maxi.v128);
          pc.vXorI32(vTmp, vIdx, f.rori.v128);
          pc.vMinI16(vIdx, vIdx, vTmp);
        }

        pc.vAddI64(f.pt, f.pt, f.dt);
        pc.sExtractU16(rIdx, vIdx, vIdxLane);
        fetchSinglePixel(p, flags, rIdx);
        satisfyPixels(pc, p, flags);

      case 4:
        final vIdx = f.vIdx;
        final vTmp = pc.newSimilarReg(vIdx, 'f.v_tmp');
        var vPt = f.pt;

        if (!predicate.isEmpty) {
          vPt = pc.newSimilarReg(vPt, '@pt');
        }

        if (pc.isX86Family && pc.use256BitSimd) {
          if (isPad) {
            pc.vPacksI32U16(vIdx, f.pt, f.pt);
            pc.vAddI64(vPt, f.pt, f.dtN);
            pc.vMinU16(vIdx, vIdx, f.maxi);
          } else {
            pc.vAndI32(vIdx, f.pt, f.maxi);
            pc.vAddI64(vPt, f.pt, f.dtN);
            pc.vAndI32(vTmp, vPt, f.maxi);
            pc.vPacksI32U16(vIdx, vIdx, vTmp);
            pc.vXorI32(vTmp, vIdx, f.rori);
            pc.vMinU16(vIdx, vIdx, vTmp);
          }
          pc.vSwizzleU64x4(vIdx, vIdx, swizzle4(3, 1, 2, 0));

          fetchMultiplePixels(
              p, n, flags, vIdx.v128, IndexLayout.kUInt32Hi16, gatherMode);
        } else {
          var indexLayout = IndexLayout.kUInt16;

          if (pc.hasNonDestructiveSrc) {
            pc.vAddI64(vTmp, f.pt, f.dtN);
            pc.vInterleaveShuffleU32x4(vIdx, f.pt, vTmp, swizzle4(3, 1, 3, 1));
            pc.vAddI64(vPt, vTmp, f.dtN);
          } else {
            pc.vMov(vIdx, f.pt);
            pc.vAddI64(vPt, f.pt, f.dtN);
            pc.vInterleaveShuffleU32x4(vIdx, vIdx, vPt, swizzle4(3, 1, 3, 1));
            pc.vAddI64(vPt, vPt, f.dtN);
          }

          if (isPad) {
            if (pc.isX86Family && !pc.hasSse41) {
              pc.vPacksI32I16(vIdx, vIdx, vIdx);
              pc.vMinI16(vIdx, vIdx, f.maxi);
              pc.vAddI16(vIdx, vIdx,
                  pc.simdConstSimilarTo(ct.p_8000800080008000, Bcst.kNA, vIdx));
            } else {
              pc.vPacksI32U16(vIdx, vIdx, vIdx);
              pc.vMinU16(vIdx, vIdx, f.maxi);
            }
          } else {
            indexLayout = IndexLayout.kUInt32Lo16;
            pc.vAndI32(vIdx, vIdx, f.maxi);
            pc.vXorI32(vTmp, vIdx, f.rori);
            pc.vMinI16(vIdx, vIdx, vTmp);
          }

          fetchMultiplePixels(p, n, flags, vIdx.v128, indexLayout, gatherMode);
        }

        satisfyPixels(pc, p, flags);

      case 8:
        final vIdx = f.vIdx;
        final vTmp = pc.newSimilarReg(vIdx, 'f.v_tmp');
        var vPt = f.pt;

        if (!predicate.isEmpty) {
          vPt = pc.newSimilarReg(vPt, '@pt');
        }

        if (pc.isX86Family && pc.vecWidth.id >= VecWidth.k256.id) {
          if (isPad) {
            pc.vAddI64(vTmp, f.pt, f.dtN);
            pc.vPacksI32U16(vIdx, f.pt, vTmp);

            if (predicate.isEmpty) {
              pc.vAddI64(vPt, vTmp, f.dtN);
            }

            pc.vMinU16(vIdx, vIdx, f.maxi);
            pc.vSwizzleU64x4(vIdx, vIdx, swizzle4(3, 1, 2, 0));
          } else {
            pc.vAndI32(vIdx, f.pt, f.maxi);
            pc.vAddI64(vPt, f.pt, f.dtN);
            pc.vAndI32(vTmp, vPt, f.maxi);
            pc.vPacksI32U16(vIdx, vIdx, vTmp);

            if (predicate.isEmpty) {
              pc.vAddI64(vPt, vPt, f.dtN);
            }

            pc.vXorI32(vTmp, vIdx, f.rori);
            pc.vMinU16(vIdx, vIdx, vTmp);
            pc.vSwizzleU64x4(vIdx, vIdx, swizzle4(3, 1, 2, 0));
          }

          fetchMultiplePixels(
              p, n, flags, vIdx, IndexLayout.kUInt32Hi16, gatherMode);
        } else {
          pc.vAddI64(vTmp, f.pt, f.dtN);
          pc.vInterleaveShuffleU32x4(vIdx, f.pt, vTmp, swizzle4(3, 1, 3, 1));
          pc.vAddI64(vTmp, vTmp, f.dtN);
          pc.vAddI64(vPt, vTmp, f.dtN);
          pc.vInterleaveShuffleU32x4(vTmp, vTmp, vPt, swizzle4(3, 1, 3, 1));

          if (predicate.isEmpty) {
            pc.vAddI64(vPt, vPt, f.dtN);
          }

          if (isPad) {
            if (pc.isX86Family && !pc.hasSse41) {
              pc.vPacksI32I16(vIdx, vIdx, vTmp);
              pc.vMinI16(vIdx, vIdx, f.maxi);
              pc.vAddI16(vIdx, vIdx,
                  pc.simdConstSimilarTo(ct.p_8000800080008000, Bcst.kNA, vIdx));
            } else {
              pc.vPacksI32U16(vIdx, vIdx, vTmp);
              pc.vMinU16(vIdx, vIdx, f.maxi);
            }
          } else {
            pc.vAndI32(vIdx, vIdx, f.maxi);
            pc.vAndI32(vTmp, vTmp, f.maxi);
            pc.vPacksI32I16(vIdx, vIdx, vTmp);
            pc.vXorI32(vTmp, vIdx, f.rori);
            pc.vMinI16(vIdx, vIdx, vTmp);
          }

          fetchMultiplePixels(
              p, n, flags, vIdx, IndexLayout.kUInt16, gatherMode);
        }

        satisfyPixels(pc, p, flags);

      default:
        throw StateError('not reached');
    }

    if (!predicate.isEmpty) {
      advanceX(pc._gpNone, predicate.count.r32);
    }
  }
}

// bl::Pipeline::JIT::FetchRadialGradientPart
// ==========================================

/// `FetchRadialGradientPart::RadialRegs`.
///
/// `d` - determinant, `dd` - determinant delta, `ddd` - determinant-delta
/// delta.
final class RadialRegs {
  late BaseReg tyTx;
  late BaseReg yyYx;
  late BaseReg dd0B0;
  late BaseReg ddyBy;
  late BaseReg vy;
  late BaseReg inv2a4a;
  late BaseReg sqinv2aSqfr;
  late BaseReg d;
  late BaseReg b;
  late BaseReg dd;
  late BaseReg vx;
  late BaseReg vxStart;
  late BaseReg value;
  late BaseReg bd;
  late BaseReg ddd;
  late BaseReg vmaxi;
  late BaseReg vrori;
}

/// Radial gradient fetch part (`FetchRadialGradientPart`).
class FetchRadialGradientPart extends FetchGradientPart {
  final RadialRegs f = RadialRegs();

  FetchRadialGradientPart(super.pc, super.fetchType, super.format) {
    _maxVecWidthSupported = pc.kMaxPlatformWidth;

    var dither = false;
    switch (fetchType) {
      case FetchType.kGradientRadialNNPad:
        _extendMode = ExtendMode.kPad;
      case FetchType.kGradientRadialNNRoR:
        _extendMode = ExtendMode.kRoR;
      case FetchType.kGradientRadialDitherPad:
        _extendMode = ExtendMode.kPad;
        dither = true;
      case FetchType.kGradientRadialDitherRoR:
        _extendMode = ExtendMode.kRoR;
        dither = true;
      default:
        throw StateError('not reached');
    }

    addPartFlags(PipePartFlags.kAdvanceXNeedsDiff |
        PipePartFlags.kMaskedAccess |
        PipePartFlags.kExpensive);
    setDitheringEnabled(dither);
  }

  VecWidth get vecWidth =>
      VecWidth.values[math.min(pc.vecWidth.id, VecWidth.k256.id)];

  // Prepare
  // -------

  @override
  void preparePart() {
    final vw = vecWidth;
    _maxPixels = 4 << vw.id;
  }

  // Init & Fini
  // -----------

  @override
  void _initPart(PipeFunction fn, BaseReg? x, BaseReg? y) {
    // Local Registers
    // ---------------

    final vw = vecWidth;

    _tablePtr = pc.newGpz('f.table'); // Reg.

    f.tyTx = pc.newVec128F64x2('f.ty_tx'); // Mem.
    f.yyYx = pc.newVec128F64x2('f.yy_yx'); // Mem.
    f.dd0B0 = pc.newVec128F64x2('f.dd0_b0'); // Mem.
    f.ddyBy = pc.newVec128F64x2('f.ddy_by'); // Mem.

    f.vy = pc.newVec128F64x2('f.vy'); // Reg/Mem.

    f.inv2a4a = pc.newVec128F64x2('f.inv2a_4a'); // Reg/Mem.
    f.sqinv2aSqfr = pc.newVec128F64x2('f.sqinv2a_sqfr'); // Reg/Mem.

    f.d = pc.newVecWithWidth(vw, 'f.d'); // Reg.
    f.b = pc.newVecWithWidth(vw, 'f.b'); // Reg.
    f.dd = pc.newVecWithWidth(vw, 'f.dd'); // Reg/Mem.
    f.vx = pc.newVecWithWidth(vw, 'f.vx'); // Reg.
    f.value = pc.newVecWithWidth(vw, 'f.value'); // Reg.

    f.bd = pc.newVecWithWidth(vw, 'f.bd'); // Reg/Mem.
    f.ddd = pc.newVecWithWidth(vw, 'f.ddd'); // Reg/Mem.

    f.vmaxi = pc.newVecWithWidth(vw, 'f.vmaxi'); // Reg/Mem.

    // Part Initialization
    // -------------------

    if (ditheringEnabled) _ditheringContext.initY(fn, x, y);

    final l = pc.layout;
    pc.load(_tablePtr!, memPtr(fn.fetchData, l.gradient('lut.data')));

    pc.vLoadu128F64(f.tyTx, memPtr(fn.fetchData, l.gradient('radial.tx')));
    pc.vLoadu128F64(f.yyYx, memPtr(fn.fetchData, l.gradient('radial.yx')));

    pc.vLoadu128F64(
        f.inv2a4a, memPtr(fn.fetchData, l.gradient('radial.amul4')));
    pc.vLoadu128F64(
        f.sqinv2aSqfr, memPtr(fn.fetchData, l.gradient('radial.sq_fr')));

    pc.vLoadu128F64(f.dd0B0, memPtr(fn.fetchData, l.gradient('radial.b0')));
    pc.vLoadu128F64(f.ddyBy, memPtr(fn.fetchData, l.gradient('radial.by')));
    pc.vBroadcastF32(f.bd, memPtr(fn.fetchData, l.gradient('radial.f32_bd')));
    pc.vBroadcastF32(f.ddd, memPtr(fn.fetchData, l.gradient('radial.f32_ddd')));

    pc.sCvtIntToF64(f.vy, y!);
    pc.vBroadcastF64(f.vy, f.vy);

    if (isPad) {
      if (pc.isX86Family && vw.id > VecWidth.k128.id) {
        pc.vBroadcastU32(
            f.vmaxi, memPtr(fn.fetchData, l.gradient('radial.maxi')));
      } else {
        pc.vBroadcastU16(
            f.vmaxi, memPtr(fn.fetchData, l.gradient('radial.maxi')));
      }
    } else {
      f.vrori = pc.newVecWithWidth(vw, 'f.vrori');
      pc.vBroadcastU32(
          f.vmaxi, memPtr(fn.fetchData, l.gradient('radial.maxi')));
      pc.vBroadcastU16(
          f.vrori, memPtr(fn.fetchData, l.gradient('radial.rori')));
    }

    if (isRectFill) {
      f.vxStart = pc.newSimilarReg(f.vx, 'f.vx_start');
      initVx(f.vxStart, x!);
    }
  }

  @override
  void _finiPart() {}

  // Advance
  // -------

  @override
  void advanceY() {
    pc.vAddF64(f.vy, f.vy, pc.simdConstSimilarTo(ct.f64_1, Bcst.k64, f.vy));

    if (ditheringEnabled) _ditheringContext.advanceY();
  }

  @override
  void startAtX(BaseReg? x) {
    final v0 = pc.newVec128F64x2('@v0');
    final v1 = pc.newVec128F64x2('@v1');
    final v2 = pc.newVec128F64x2('@v2');
    final v3 = pc.newVec128F64x2('@v3');

    // v1 = [ ty  + Y * yy      | tx + Y * yx          ] => [  py  |  px  ]
    pc.vMaddF64(v1, f.vy, f.yyYx, f.tyTx);
    // v0 = [ dd0 + Y * ddy     | b0 + Y * by          ] => [  dd  |   b  ]
    pc.vMaddF64(v0, f.vy, f.ddyBy, f.dd0B0);
    // v1 = [ (ty + Y * yy)^2   | (tx + Y * xx) ^ 2    ] => [ py^2 | px^2 ]
    pc.vMulF64(v1, v1, v1);
    // v2 = [ ?                 | b^2                  ]
    pc.sMulF64(v2, v0, v0);

    // v3 = [ 1 / 2a            | 1 / 2a               ]
    pc.vDupHiF64(v3, f.inv2a4a);
    // v1 = [ py^2 + px^2       | py^2 + px^2          ]
    pc.vHaddF64(v1, v1, v1);

    // v1 = [ ?                 | py^2 + px^2 - fr^2   ]
    pc.sSubF64(v1, v1, f.sqinv2aSqfr);
    // v2 = [ ?                 |b^2+4a(py^2+px^2-fr^2)] => [ ?    | d    ]
    pc.sMaddF64(v2, v1, f.inv2a4a, v2);
    // v2 = [ dd                | d                    ]
    pc.vCombineHiLoF64(v2, v0, v2);
    // v0 = [ ?                 | b * (1/2a)           ]
    pc.sMulF64(v0, v0, v3);
    // v3 = [ (1/2a)^2          | (1/2a)^2             ]
    pc.vDupHiF64(v3, f.sqinv2aSqfr);
    // v2 = [ dd * (1/2a)^2     | d * (1/2a)^2         ]
    pc.vMulF64(v2, v2, v3);

    pc.vCvtF64ToF32Lo(f.b.v128, v0);
    pc.vCvtF64ToF32Lo(f.d.v128, v2);

    pc.vBroadcastF32(f.b, f.b);
    pc.vSwizzleF32x4(f.dd, f.d, swizzle4(1, 1, 1, 1));
    pc.vBroadcastF32(f.d, f.d);
    pc.vBroadcastF32(f.dd, f.dd);

    if (isRectFill) {
      pc.vMov(f.vx, f.vxStart);
    } else {
      initVx(f.vx, x!);
    }

    if (ditheringEnabled) _ditheringContext.startAtX(x);
  }

  /// `advance_x(x, diff)` calls `advance_x(x, diff, false)`.
  @override
  void advanceX(BaseReg? x, BaseReg? diff, [bool diffWithinBounds = false]) {
    final vw = vecWidth;
    final vd = pc.newVecWithWidth(vw, '@vd');

    // `vd` is `diff` converted to f32 and broadcasted to all lanes.
    pc.sCvtIntToF32(vd, diff!);
    pc.vBroadcastF32(vd, vd);
    pc.vAddF32(f.vx, f.vx, vd);

    if (ditheringEnabled) {
      _ditheringContext.advanceX(x, diff, diffWithinBounds);
    }
  }

  // Fetch
  // -----

  @override
  void prefetchN() {
    final v0 = f.value;
    final v1 = pc.newSimilarReg(v0, 'v1');

    pc.vMulF32(v1, f.vx, f.vx);
    pc.vMaddF32(v0, f.dd, f.vx, f.d);
    pc.vMaddF32(v0, f.ddd, v1, v0);
    pc.vAbsF32(v0, v0);
    pc.vSqrtF32(v0, v0);
  }

  @override
  void postfetchN() {}

  @override
  void fetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    p.setCount(n);

    final vw = vecWidth;

    final gatherMode = predicate.gatherMode;

    switch (n) {
      case 1:
        assert(predicate.isEmpty);

        final rIdx = pc.newGpz('r_idx');
        final vIdx = pc.newVec128('v_idx');
        final v0 = pc.newVec128('v0');

        pc.vMov(v0, f.d.v128);
        pc.sMulF32(vIdx, f.vx, f.vx);
        pc.sMaddF32(v0, f.dd, f.vx, v0);
        pc.sMaddF32(v0, f.ddd, vIdx, v0);
        pc.vAbsF32(v0, v0);
        pc.sSqrtF32(v0, v0);
        pc.sMaddF32(vIdx, f.bd, f.vx, f.b);
        pc.vAddF32(f.vx, f.vx, pc.simdConstSimilarTo(ct.f32_1, Bcst.k32, f.vx));

        pc.vAddF32(vIdx, vIdx, v0);

        pc.vCvtTruncF32ToI32(vIdx, vIdx);

        applyExtend(vIdx, vIdx, v0);

        pc.sExtractU16(rIdx, vIdx, 0);
        fetchSinglePixel(p, flags, rIdx);

        satisfyPixels(pc, p, flags);

      case 4:
        final v0 = f.value;
        final v1 = pc.newSimilarReg(v0, 'v0');
        final vIdx = pc.newVec128('v_idx');

        pc.vMaddF32(vIdx, f.bd.v128, f.vx.v128, f.b.v128);

        if (predicate.isEmpty) {
          pc.vAddF32(
              f.vx, f.vx, pc.simdConstSimilarTo(ct.f32_4, Bcst.k32, f.vx));
        }

        pc.vAddF32(vIdx, vIdx, v0.v128);
        pc.vCvtTruncF32ToI32(vIdx, vIdx);

        final indexLayout = applyExtend(vIdx, vIdx, v0.v128);

        fetchMultiplePixels(p, n, flags, vIdx, indexLayout, gatherMode,
            (int step) {
          // Don't recalculate anything if this is a predicated load as it
          // won't be used.
          if (!predicate.isEmpty) return;

          switch (step) {
            case 0:
              pc.vMaddF32(v0, f.dd, f.vx, f.d);
            case 1:
              pc.vMulF32(v1, f.vx, f.vx);
            case 2:
              pc.vMaddF32(v0, f.ddd, v1, v0);
              pc.vAbsF32(v0, v0);
            case 3:
              pc.vSqrtF32(v0, v0);
            default:
              break;
          }
        });

        if (!predicate.isEmpty) {
          advanceX(pc._gpNone, predicate.count, true);
          prefetchN();
        }

        satisfyPixels(pc, p, flags);

      case 8:
        if (pc.isX86Family && vw.id >= VecWidth.k256.id) {
          final v0 = f.value;
          final v1 = pc.newSimilarReg(v0, 'v1');
          final vIdx = pc.newSimilarReg(v0, 'v_idx');

          pc.vMaddF32(vIdx, f.bd, f.vx, f.b);

          if (predicate.isEmpty) {
            pc.vAddF32(
                f.vx, f.vx, pc.simdConstSimilarTo(ct.f32_8, Bcst.k32, f.vx));
          }

          pc.vAddF32(vIdx, vIdx, v0);
          pc.vCvtTruncF32ToI32(vIdx, vIdx);

          final indexLayout = applyExtend(vIdx, vIdx, v0);

          if (predicate.isEmpty) {
            pc.vMov(v0, f.d);
            pc.vMulF32(v1, f.vx, f.vx);
          }

          fetchMultiplePixels(p, n, flags, vIdx, indexLayout, gatherMode,
              (int step) {
            // Don't recalculate anything if this is a predicated load as it
            // won't be used.
            if (!predicate.isEmpty) return;

            switch (step) {
              case 0:
                pc.vMaddF32(v0, f.dd, f.vx, v0);
              case 1:
                pc.vMaddF32(v0, f.ddd, v1, v0);
              case 2:
                pc.vAbsF32(v0, v0);
              case 3:
                pc.vSqrtF32(v0, v0);
              default:
                break;
            }
          });

          if (!predicate.isEmpty) {
            advanceX(pc._gpNone, predicate.count, true);
            prefetchN();
          }

          satisfyPixels(pc, p, flags);
          break;
        } else {
          final v0 = f.value;
          final vTmp = pc.newVec128('v0');
          final vIdx0 = pc.newVec128('vIdx0');
          final vIdx1 = pc.newVec128('vIdx1');

          pc.vAddF32(
              vTmp, f.vx, pc.simdConstSimilarTo(ct.f32_4, Bcst.k32, f.vx));
          pc.vMaddF32(vIdx1, f.dd, vTmp, f.d);
          pc.vMaddF32(vIdx0, f.bd.v128, f.vx.v128, f.b.v128);

          if (predicate.isEmpty) {
            pc.vAddF32(
                f.vx, vTmp, pc.simdConstSimilarTo(ct.f32_4, Bcst.k32, f.vx));
          }

          pc.vMulF32(vTmp, vTmp, vTmp);
          pc.vMaddF32(vIdx1, f.ddd, vTmp, vIdx1);
          pc.vAbsF32(vIdx1, vIdx1);
          pc.vSqrtF32(vIdx1, vIdx1);

          pc.vAddF32(vIdx0, vIdx0, v0.v128);
          pc.vCvtTruncF32ToI32(vIdx0, vIdx0);
          pc.vCvtTruncF32ToI32(vIdx1, vIdx1);

          final indexLayout = applyExtend(vIdx0, vIdx1, vTmp);

          fetchMultiplePixels(p, n, flags, vIdx0, indexLayout, gatherMode,
              (int step) {
            // Don't recalculate anything if this is a predicated load as it
            // won't be used.
            if (!predicate.isEmpty) return;

            switch (step) {
              case 0:
                pc.vMaddF32(v0, f.dd, f.vx, f.d);
              case 1:
                pc.vMulF32(vTmp, f.vx, f.vx);
              case 2:
                pc.vMaddF32(v0, f.ddd, vTmp, v0);
                pc.vAbsF32(v0, v0);
              case 3:
                pc.vSqrtF32(v0, v0);
              default:
                break;
            }
          });

          if (!predicate.isEmpty) {
            advanceX(pc._gpNone, predicate.count, true);
            prefetchN();
          }

          satisfyPixels(pc, p, flags);
          break;
        }

      default:
        throw StateError('not reached');
    }
  }

  void initVx(BaseReg vx, BaseReg x) {
    final increments =
        pc.simdMemConstSimilarTo(ct.f32_increments, Bcst.kNA_Unique, vx);
    pc.sCvtIntToF32(vx, x);
    pc.vBroadcastF32(vx, vx);
    pc.vAddF32(vx, vx, increments);
  }

  IndexLayout applyExtend(BaseReg idx0, BaseReg idx1, BaseReg tmp) {
    if (isPad) {
      if (pc.isX86Family) {
        if (!pc.hasSse41) {
          pc.vPacksI32I16(idx0, idx0, idx1);
          pc.vMinI16(idx0, idx0, f.vmaxi);
          pc.vMaxI16(idx0, idx0,
              pc.simdConstSimilarTo(ct.p_0000000000000000, Bcst.kNA, idx0));
          return IndexLayout.kUInt16;
        }

        if (vecWidth.id > VecWidth.k128.id) {
          // Must be the same when using AVX2 vectors (256-bit and wider).
          assert(idx0.id == idx1.id);

          pc.vMaxI32(idx0, idx0,
              pc.simdConstSimilarTo(ct.p_0000000000000000, Bcst.kNA, idx0));
          pc.vMinU32(idx0, idx0, f.vmaxi.cloneAs(idx0));
          return IndexLayout.kUInt32Lo16;
        }
      }

      pc.vPacksI32U16(idx0, idx0, idx1);
      pc.vMinU16(idx0, idx0, f.vmaxi.cloneAs(idx0));
      return IndexLayout.kUInt16;
    } else if (idx0.id == idx1.id) {
      pc.vAndI32(idx0, idx0, f.vmaxi.cloneAs(idx0));
      pc.vXorI32(tmp, idx0, f.vrori.cloneAs(idx0));
      pc.vMinI16(idx0, idx0, tmp);
      return IndexLayout.kUInt32Lo16;
    } else {
      pc.vAndI32(idx0, idx0, f.vmaxi.cloneAs(idx0));
      pc.vAndI32(idx1, idx1, f.vmaxi.cloneAs(idx1));
      pc.vPacksI32I16(idx0, idx0, idx1);
      pc.vXorI32(tmp, idx0, f.vrori.cloneAs(idx0));
      pc.vMinI16(idx0, idx0, tmp);
      return IndexLayout.kUInt16;
    }
  }
}

// bl::Pipeline::JIT::FetchConicGradientPart
// =========================================

/// `FetchConicGradientPart::ConicRegs`.
final class ConicRegs {
  late BaseReg tyTx;
  late BaseReg yyYx;
  late BaseReg tx;
  late BaseReg xx;
  late BaseReg vx;
  late BaseReg vxStart;
  late BaseReg ay;
  late BaseReg by;
  late BaseReg qCoeff;
  late BaseReg nCoeff;
  late BaseReg maxi;
  late BaseReg rori;
}

/// Conic gradient fetch part (`FetchConicGradientPart`).
class FetchConicGradientPart extends FetchGradientPart {
  static const int kQ0 = 0;
  static const int kQ1 = 1;
  static const int kQ2 = 2;
  static const int kQ3 = 3;

  static const int kNDiv1 = 0;
  static const int kNDiv2 = 1;
  static const int kNDiv4 = 2;
  static const int kAngleOffset = 3;

  final ConicRegs f = ConicRegs();

  FetchConicGradientPart(super.pc, super.fetchType, super.format) {
    _maxVecWidthSupported = pc.kMaxPlatformWidth;

    addPartFlags(PipePartFlags.kMaskedAccess | PipePartFlags.kExpensive);
    setDitheringEnabled(fetchType == FetchType.kGradientConicDither);
  }

  /// `vec_width(n_pixels)`.
  VecWidth vecWidth(int nPixels) =>
      VecWidth.values[math.min(pc.vecWidth.id, nPixels >> 3)];

  // Prepare
  // -------

  @override
  void preparePart() {
    _maxPixels = 4 * pc.vecMultiplier;
  }

  // Init & Fini
  // -----------

  @override
  void _initPart(PipeFunction fn, BaseReg? x, BaseReg? y) {
    final vw = vecWidth(maxPixels);

    // Local Registers
    // ---------------

    _tablePtr = pc.newGpz('f.table'); // Reg.

    f.tyTx = pc.newVec128F64x2('f.ty_tx'); // Reg/Mem.
    f.yyYx = pc.newVec128F64x2('f.yy_yx'); // Reg/Mem.

    f.tx = pc.newVecWithWidth(vw, 'f.tx'); // Reg/Mem.
    f.xx = pc.newVecWithWidth(vw, 'f.xx'); // Reg/Mem.
    f.vx = pc.newVecWithWidth(vw, 'f.vx'); // Reg.

    f.ay = pc.newVecWithWidth(vw, 'f.ay'); // Reg/Mem.
    f.by = pc.newVecWithWidth(vw, 'f.by'); // Reg/Mem.

    f.qCoeff = pc.newVecWithWidth(vw, 'f.q_coeff'); // Reg/Mem.
    f.nCoeff = pc.newVecWithWidth(vw, 'f.n_coeff'); // Reg/Mem.

    f.maxi = pc.newVecWithWidth(vw, 'f.maxi'); // Reg/Mem.
    f.rori = pc.newVecWithWidth(vw, 'f.rori'); // Reg/Mem.

    // Part Initialization
    // -------------------

    final l = pc.layout;
    pc.load(_tablePtr!, memPtr(fn.fetchData, l.gradient('lut.data')));

    if (ditheringEnabled) _ditheringContext.initY(fn, x, y);

    pc.sCvtIntToF64(f.tyTx, y!);
    pc.vLoadu128F64(f.yyYx, memPtr(fn.fetchData, l.gradient('conic.yx')));
    pc.vBroadcastF64(f.tyTx, f.tyTx);
    pc.vMaddF64(
        f.tyTx, f.tyTx, f.yyYx, memPtr(fn.fetchData, l.gradient('conic.tx')));

    pc.vBroadcastV128F32(
        f.qCoeff, memPtr(fn.fetchData, l.gradient('conic.q_coeff')));
    pc.vBroadcastV128F32(
        f.nCoeff, memPtr(fn.fetchData, l.gradient('conic.n_div_1_2_4')));
    pc.vBroadcastF32(f.xx, memPtr(fn.fetchData, l.gradient('conic.xx')));
    pc.vBroadcastU32(f.maxi, memPtr(fn.fetchData, l.gradient('conic.maxi')));
    pc.vBroadcastU32(f.rori, memPtr(fn.fetchData, l.gradient('conic.rori')));

    if (isRectFill) {
      f.vxStart = pc.newSimilarReg(f.vx, 'f.vx_start');
      initVx(f.vxStart, x!);
    }
  }

  @override
  void _finiPart() {}

  // Advance
  // -------

  @override
  void advanceY() {
    pc.vAddF64(f.tyTx, f.tyTx, f.yyYx);

    if (ditheringEnabled) _ditheringContext.advanceY();
  }

  @override
  void startAtX(BaseReg? x) {
    final nDiv1 = pc.newSimilarReg(f.by, '@n_div_1');

    pc.vCvtF64ToF32Lo(f.by.v128, f.tyTx);
    pc.vSwizzleF32x4(f.tx.v128, f.by.v128, swizzle4(0, 0, 0, 0));
    pc.vSwizzleF32x4(f.by.v128, f.by.v128, swizzle4(1, 1, 1, 1));

    if (!f.by.isVec128) {
      pc.vBroadcastV128F32(f.tx, f.tx.v128);
      pc.vBroadcastV128F32(f.by, f.by.v128);
    }

    pc.vSwizzleF32x4(nDiv1, f.nCoeff, swizzle4(0, 0, 0, 0));
    pc.vAbsF32(f.ay, f.by);
    pc.vSraiI32(f.by, f.by, 31);
    pc.vAndF32(f.by, f.by, nDiv1);

    if (isRectFill) {
      pc.vMov(f.vx, f.vxStart);
    } else {
      initVx(f.vx, x!);
    }

    if (ditheringEnabled) _ditheringContext.startAtX(x);
  }

  /// `advance_x(x, diff)` calls `advance_x(x, diff, false)`.
  @override
  void advanceX(BaseReg? x, BaseReg? diff, [bool diffWithinBounds = false]) {
    final vw = vecWidth(maxPixels);
    final vd = pc.newVecWithWidth(vw, '@vd');

    // `vd` is `diff` converted to f32 and broadcasted to all lanes.
    pc.sCvtIntToF32(vd, diff!);
    pc.vBroadcastF32(vd, vd);
    pc.vAddF32(f.vx, f.vx, vd);

    if (ditheringEnabled) {
      _ditheringContext.advanceX(x, diff, diffWithinBounds);
    }
  }

  // Fetch
  // -----

  @override
  void prefetchN() {}

  @override
  void fetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    p.setCount(n);

    final vw = vecWidth(n);
    final gatherMode = predicate.gatherMode;

    final ay = f.ay.cloneAsWidth(vw);
    final by = f.by.cloneAsWidth(vw);
    final tx = f.tx.cloneAsWidth(vw);
    final xx = f.xx.cloneAsWidth(vw);
    final qCoeff = f.qCoeff.cloneAsWidth(vw);
    final nCoeff = f.nCoeff.cloneAsWidth(vw);

    final t0 = pc.newVecWithWidth(vw, 't0');
    final t1 = pc.newVecWithWidth(vw, 't1');
    final t2 = pc.newVecWithWidth(vw, 't2');
    final t3 = pc.newVecWithWidth(vw, 't3');
    final t4 = pc.newVecWithWidth(vw, 't4');
    final t5 = pc.newVecWithWidth(vw, 't5');

    switch (n) {
      case 1:
        final idx = pc.newGpz('f.idx');

        pc.sMaddF32(t0, f.vx.cloneAs(t0), xx, tx);
        pc.vAbsF32(t1, t0);

        pc.sMaxF32(t3, t1, ay);
        pc.sMinF32(t2, t1, ay);
        pc.sCmpEqF32(t1, t1, t2);
        pc.sDivF32(t2, t2, t3);

        pc.vSwizzleF32x4(t4, nCoeff, swizzle4(kNDiv4, kNDiv4, kNDiv4, kNDiv4));
        pc.vSraiI32(t0, t0, 31);
        pc.vAndF32(t1, t1, t4);
        pc.sMulF32(t3, t2, t2);
        pc.vSwizzleF32x4(t5, qCoeff, swizzle4(kQ3, kQ3, kQ3, kQ3));
        pc.vSwizzleF32x4(t4, qCoeff, swizzle4(kQ2, kQ2, kQ2, kQ2));

        pc.sMaddF32(t4, t5, t3, t4);
        pc.vSwizzleF32x4(t5, qCoeff, swizzle4(kQ1, kQ1, kQ1, kQ1));
        pc.sMaddF32(t5, t4, t3, t5);
        pc.vSwizzleF32x4(t4, nCoeff, swizzle4(kNDiv2, kNDiv2, kNDiv2, kNDiv2));
        pc.vAndF32(t0, t0, t4);
        pc.vSwizzleF32x4(t4, qCoeff, swizzle4(kQ0, kQ0, kQ0, kQ0));
        pc.sMaddF32(t4, t5, t3, t4);
        pc.sMsubF32(t1, t4, t2, t1);

        pc.vAbsF32(t1, t1);
        pc.sSubF32(t1, t1, t0);
        pc.vAbsF32(t1, t1);

        pc.vSwizzleF32x4(t4, nCoeff,
            swizzle4(kAngleOffset, kAngleOffset, kAngleOffset, kAngleOffset));
        pc.sSubF32(t1, t1, by);
        pc.vAbsF32(t1, t1);
        pc.sAddF32(t1, t1, t4);

        pc.vCvtRoundF32ToI32(t1, t1);
        pc.vMinI32(t1, t1, f.maxi.cloneAs(t1));
        pc.vAndI32(t1, t1, f.rori.cloneAs(t1));
        pc.sExtractU16(idx, t1, 0);

        fetchSinglePixel(p, flags, idx);
        satisfyPixels(pc, p, flags);

        pc.vAddF32(f.vx, f.vx, pc.simdConstSimilarTo(ct.f32_1, Bcst.k32, f.vx));

      case 4:
      case 8:
      case 16:
        pc.vMaddF32(t0, f.vx.cloneAs(t0), xx, tx);
        pc.vAbsF32(t1, t0);

        pc.vMaxF32(t3, t1, ay);
        pc.vMinF32(t2, t1, ay);
        pc.vCmpEqF32(t1, t1, t2);
        pc.vDivF32(t2, t2, t3);

        pc.vSwizzleF32x4(t4, nCoeff, swizzle4(kNDiv4, kNDiv4, kNDiv4, kNDiv4));
        pc.vSraiI32(t0, t0, 31);
        pc.vAndF32(t1, t1, t4);
        pc.vMulF32(t3, t2, t2);
        pc.vSwizzleF32x4(t5, qCoeff, swizzle4(kQ3, kQ3, kQ3, kQ3));
        pc.vSwizzleF32x4(t4, qCoeff, swizzle4(kQ2, kQ2, kQ2, kQ2));

        pc.vMaddF32(t4, t5, t3, t4);
        pc.vSwizzleF32x4(t5, qCoeff, swizzle4(kQ1, kQ1, kQ1, kQ1));
        pc.vMaddF32(t5, t4, t3, t5);
        pc.vSwizzleF32x4(t4, nCoeff, swizzle4(kNDiv2, kNDiv2, kNDiv2, kNDiv2));
        pc.vAndF32(t0, t0, t4);
        pc.vSwizzleF32x4(t4, qCoeff, swizzle4(kQ0, kQ0, kQ0, kQ0));
        pc.vMaddF32(t4, t5, t3, t4);
        pc.vMsubF32(t1, t4, t2, t1);

        pc.vAbsF32(t1, t1);
        pc.vSubF32(t1, t1, t0);
        pc.vAbsF32(t1, t1);

        pc.vSwizzleF32x4(t4, nCoeff,
            swizzle4(kAngleOffset, kAngleOffset, kAngleOffset, kAngleOffset));
        pc.vSubF32(t1, t1, by);
        pc.vAbsF32(t1, t1);
        pc.vAddF32(t1, t1, t4);

        pc.vCvtRoundF32ToI32(t1, t1);
        pc.vMinI32(t1, t1, f.maxi.cloneAs(t1));
        pc.vAndI32(t1, t1, f.rori.cloneAs(t1));

        fetchMultiplePixels(
            p, n, flags, t1, IndexLayout.kUInt32Lo16, gatherMode);

        if (predicate.isEmpty) {
          if (n == 4) {
            pc.vAddF32(
                f.vx, f.vx, pc.simdConstSimilarTo(ct.f32_4, Bcst.k32, f.vx));
          } else if (n == 8) {
            pc.vAddF32(
                f.vx, f.vx, pc.simdConstSimilarTo(ct.f32_8, Bcst.k32, f.vx));
          } else if (n == 16) {
            pc.vAddF32(
                f.vx, f.vx, pc.simdConstSimilarTo(ct.f32_16, Bcst.k32, f.vx));
          }
        } else {
          advanceX(pc._gpNone, predicate.count, true);
        }

        satisfyPixels(pc, p, flags);

      default:
        throw StateError('not reached');
    }
  }

  void initVx(BaseReg vx, BaseReg x) {
    final increments =
        pc.simdMemConstSimilarTo(ct.f32_increments, Bcst.kNA_Unique, vx);
    pc.sCvtIntToF32(vx, x);
    pc.vBroadcastF32(vx, vx);
    pc.vAddF32(vx, vx, increments);
  }
}
