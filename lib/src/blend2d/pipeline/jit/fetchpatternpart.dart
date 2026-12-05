// Port of blend2d/pipeline/jit/fetchpatternpart_p.h and fetchpatternpart.cpp.

part of 'jit.dart';

// bl::Pipeline::JIT::FetchPadRoRContext
// =====================================

class _FetchPadRoRContext {
  final PipeCompiler pc;
  final FetchSimplePatternPart _fetchPart;

  /// Whether the pattern fetcher has fractional X.
  final bool _hasFracX;

  /// Whether the pattern fetcher has fractional Y.
  // ignore: unused_field
  final bool _hasFracY;

  /// Horizontal extend mode.
  final int _extendX;

  /// Describes the current pixel index.
  int _fetchIndex = 0;

  /// Describes the current index related to advancing.
  ///
  /// Fetch index and advance index could be different. In Fx and FxFy case,
  /// the fetcher needs to advance before a next index is calculated, because
  /// the current index was already either pre-fetched or fetched by previous
  /// loop iteration, which implies that we never want to fetch the current
  /// index again. The reason we use two counters is actually simplicity -
  /// `next_index()` uses `_fetch_index` and `_advance_pad_x()` uses
  /// `_advance_index`.
  int _advanceIndex = 0;

  /// Index extractor used to extract indexes from a vector so we can use them
  /// in regular [base + index] address.
  final IndexExtractor _indexExtractor;

  BaseReg? _x;
  BaseReg? _w;
  late BaseReg _idx;
  BaseReg? _predicateCount;

  _FetchPadRoRContext(
      FetchSimplePatternPart fetchPart, PixelPredicate predicate)
      : pc = fetchPart.pc,
        _fetchPart = fetchPart,
        _hasFracX = fetchPart.hasFracX,
        _hasFracY = fetchPart.hasFracY,
        _extendX = fetchPart.extendX,
        _indexExtractor = IndexExtractor(fetchPart.pc) {
    if (!predicate.isEmpty) {
      _predicateCount = predicate.count;
    }

    final f = _fetchPart.f;

    if (_extendX == ExtendMode.kPad) {
      _x = f.x;
      _w = f.w;
      _idx = f.xPadded;
    } else {
      _idx = pc.newGpz('@idx');
    }
  }

  bool get hasPredicate => _predicateCount != null;

  void begin() {
    if (_extendX == ExtendMode.kPad) {
      // Nothing to setup here as each index is calculated by advancing `x` and
      // then padding to `x_padded`.
    } else {
      final f = _fetchPart.f;
      final vIdx = pc.newVec128('@v_idx');
      var vSrc = f.xVec4;

      if (hasPredicate) {
        final gpOff = pc.gpz(_predicateCount!);
        final vOff = pc.newVec128('@v_off');

        var m = pc.tmpStack(StackId.kCustom, 16);
        vSrc = pc.newVec128('@v_src');

        pc.vStorea128(m, f.xSet4);

        if (pc.isX86Family) {
          m = m.cloneWithIndex(gpOff, 2);
        } else {
          final gpBase = pc.newGpz('@base');
          // `cc->load_address_of(gp_base, m)` (a64::Compiler emits `adr`).
          pc.cc.inst(A64InstId.kAdr, [gpBase, m]);
          m = memPtrIndex(gpBase, gpOff, 2);
        }
        pc.vBroadcastU32(vOff, m);

        pc.shiftOrRotateLeft(vSrc, f.xVec4, 4);
        pc.vAddI32(f.xVec4, f.xVec4, vOff);
        _fixupReflectedX();
        pc.vAlignrU128(vSrc, f.xVec4, vSrc, 4);
      }

      pc.vSraiI32(vIdx, vSrc, 31);
      pc.vXorI32(vIdx, vIdx, vSrc);

      if (!hasPredicate) {
        pc.vAddI32(f.xVec4, f.xVec4, f.xInc4);
      }

      _indexExtractor.begin(IndexExtractor.kTypeUInt32, vIdx);
    }
  }

  void end() {
    if (_extendX == ExtendMode.kPad) {
      if (!_hasFracX) {
        _advancePadX();
      }
    } else {
      if (!hasPredicate) {
        _fixupReflectedX();
      }
    }
  }

  BaseReg nextIndex() {
    if (_extendX == ExtendMode.kPad) {
      if (_hasFracX || _fetchIndex != 0) {
        _advancePadX();
      }

      _fetchIndex++;
      return _idx;
    } else {
      _indexExtractor.extract(_idx.r32, _fetchIndex);

      _fetchIndex++;
      return _idx;
    }
  }

  void _advancePadX() {
    final x = _x!;
    final w = _w!;
    if (hasPredicate && _advanceIndex >= 2) {
      // Make the last fetch point to the last predicated value, which would be
      // correct if the pattern gets advanced.
      if (_advanceIndex == 2) {
        pc.addExt(x, x, _predicateCount!.cloneAs(x), 1, -2);
        pc.cmov(_idx.r32, x.r32, ucmpLe(x, w));
      }
    } else {
      pc.inc(x);
      pc.cmov(_idx.r32, x.r32, ucmpLe(x, w));
    }

    _advanceIndex++;
  }

  void _fixupReflectedX() {
    final f = _fetchPart.f;
    final vTmp = pc.newVec128('v_tmp');

    pc.vCmpGtI32(vTmp, f.xVec4, f.xMax4);
    pc.vAndI32(vTmp, vTmp, f.xNrm4);
    pc.vSubI32(f.xVec4, f.xVec4, vTmp);
  }
}

// bl::Pipeline::JIT::FetchPatternPart
// ===================================

/// Base class for all pattern fetch parts (`FetchPatternPart`).
class FetchPatternPart extends FetchPart {
  /// How many bits to shift the `x` index to get the address to the pixel. If
  /// this value is 0xFF it means that shifting is not possible or that the
  /// pixel was already pre-shifted.
  int _idxShift = 0xFF;

  /// Extend in X direction, used only by `FetchSimplePatternPart`.
  int _extendX = 0;

  FetchPatternPart(super.pc, super.fetchType, super.format);

  /// Tests whether the fetch-type is simple pattern {axis-aligned or
  /// axis-unaligned}.
  bool get isSimple => isFetchTypeRange(
      FetchType.kPatternSimpleFirst, FetchType.kPatternSimpleLast);

  /// Tests whether the fetch-type is an affine pattern style.
  bool get isAffine => isFetchTypeRange(
      FetchType.kPatternAffineFirst, FetchType.kPatternAffineLast);
}

/// Aligned and fractional blits (`FetchSimplePatternPart::SimpleRegs`).
///
/// Upstream resets all registers (`reset_var_struct`); the port's fields are
/// `late`, so reading a register that was never created fails as upstream
/// would by using an invalid operand.
final class SimpleRegs {
  /// Pointer to the previous scanline and/or pixel (fractional).
  late BaseReg srcp0;

  /// Pointer to the current scanline and/or pixel (aligned).
  late BaseReg srcp1;

  /// Pattern stride, used only by aligned blits.
  late BaseReg stride;

  /// Vertical extend data.
  late BaseMem vExtendData;

  /// X position.
  late BaseReg x;

  /// Y position (counter, decreases to zero).
  late BaseReg y;

  /// Pattern width (32-bit).
  late BaseReg w;

  /// Pattern height (32-bit).
  late BaseReg h;

  /// X repeat/reflect.
  late BaseReg rx;

  /// Y repeat/reflect.
  late BaseReg ry;

  /// X padded to [0-W) range.
  late BaseReg xPadded;

  /// X origin, assigned to `x` at the beginning of each scanline.
  late BaseReg xOrigin;

  /// X restart (used by scalar implementation, points to either -W or 0).
  late BaseReg xRestart;

  /// Last loaded pixel (or combined pixel) of the first (srcp0) scanline.
  late BaseReg pixL;

  // Weights used in RGBA mode.
  late BaseReg wa, wb, wc, wd;
  late BaseReg waWb;
  late BaseReg wcWd;

  // Weights used in alpha-only mode.
  late BaseReg wdWb;
  late BaseReg waWc;
  late BaseReg wbWd;

  /// X position vector  `[  x, x+1, x+2, x+3]`.
  late BaseReg xVec4;

  /// X setup vector     `[  0,   1,   2,   3]`.
  late BaseReg xSet4;

  /// X increment vector `[  4,   4,   4,   4]`.
  late BaseReg xInc4;

  /// X normalize vector.
  late BaseReg xNrm4;

  /// X maximum vector   `[max, max, max, max]`.
  late BaseReg xMax4;
}

/// Simple pattern fetch part (`FetchSimplePatternPart`).
///
/// Simple pattern fetch doesn't do scaling or affine transformations,
/// however, can perform fractional pixel translation described as Fx and Fy
/// values.
class FetchSimplePatternPart extends FetchPatternPart {
  final SimpleRegs f = SimpleRegs();

  static const List<int> _fExtendTable = [ExtendMode.kPad, ExtendMode.kRoR];

  FetchSimplePatternPart(super.pc, super.fetchType, super.format) {
    _partFlags |= PipePartFlags.kAdvanceXNeedsDiff;
    _idxShift = 0;
    _maxPixels = 4;

    // Setup registers, extend mode, and the maximum number of pixels that can
    // be fetched at once.
    switch (fetchType) {
      case FetchType.kPatternAlignedBlit:
        _partFlags |= PipePartFlags.kAdvanceXIsSimple;
        _maxVecWidthSupported = pc.kMaxPlatformWidth;
        _maxPixels = FetchPart.kUnlimitedMaxPixels;

        if (pc.hasMaskedAccessOf(bpp)) {
          _partFlags |= PipePartFlags.kMaskedAccess;
        }

      case FetchType.kPatternAlignedPad:
        // TODO: [JIT] OPTIMIZATION: We have removed fetch2x4, so `_max_pixels`
        // cannot be raised to 8.
        // _max_pixels = 8;
        _extendX = ExtendMode.kPad;

      case FetchType.kPatternAlignedRepeat:
        _extendX = ExtendMode.kRepeat;
        if (pc.isX86Family) {
          _maxVecWidthSupported = VecWidth.k256;
        }

      case FetchType.kPatternAlignedRoR:
        _extendX = ExtendMode.kRoR;

      case FetchType.kPatternFxPad:
      case FetchType.kPatternFxRoR:
        _extendX = _fExtendTable[fetchType - FetchType.kPatternFxPad];

      case FetchType.kPatternFyPad:
      case FetchType.kPatternFyRoR:
        _extendX = _fExtendTable[fetchType - FetchType.kPatternFyPad];

      case FetchType.kPatternFxFyPad:
      case FetchType.kPatternFxFyRoR:
        _extendX = _fExtendTable[fetchType - FetchType.kPatternFxFyPad];
        addPartFlags(PipePartFlags.kExpensive);

      default:
        throw StateError('not reached');
    }

    if (extendX == ExtendMode.kPad || extendX == ExtendMode.kRoR) {
      if (_bpp > 0 && (_bpp & (_bpp - 1)) == 0) {
        _idxShift = _ctz32(_bpp);
      }
    }
  }

  /// Tests whether the fetch-type is axis-aligned blit (no extend modes, no
  /// overflows).
  bool get isAlignedBlit => isFetchType(FetchType.kPatternAlignedBlit);

  /// Tests whether the fetch-type is axis-aligned pattern.
  bool get isPatternAligned => isFetchTypeRange(
      FetchType.kPatternAlignedFirst, FetchType.kPatternAlignedLast);

  /// Tests whether the fetch-type is a "FracBi" pattern style.
  bool get isPatternUnaligned => isFetchTypeRange(
      FetchType.kPatternUnalignedFirst, FetchType.kPatternUnalignedLast);

  /// Tests whether the fetch-type is a "FracBiX" pattern style.
  bool get isPatternFx =>
      isFetchTypeRange(FetchType.kPatternFxFirst, FetchType.kPatternFxLast);

  /// Tests whether the fetch-type is a "FracBiY" pattern style.
  bool get isPatternFy =>
      isFetchTypeRange(FetchType.kPatternFyFirst, FetchType.kPatternFyLast);

  /// Tests whether the fetch-type is a "FracBiXY" pattern style.
  bool get isPatternFxFy =>
      isFetchTypeRange(FetchType.kPatternFxFyFirst, FetchType.kPatternFxFyLast);

  /// Tests whether the fetch is pattern style that has fractional `x` or
  /// `x & y`.
  bool get hasFracX => isPatternFx || isPatternFxFy;

  /// Tests whether the fetch is pattern style that has fractional `y` or
  /// `x & y`.
  bool get hasFracY => isPatternFy || isPatternFxFy;

  /// Returns the extend-x mode.
  int get extendX => _extendX;

  // bl::Pipeline::JIT::FetchSimplePatternPart - Init & Fini
  // =======================================================

  @override
  void _initPart(PipeFunction fn, BaseReg? x, BaseReg? y) {
    final layout = pc.layout;

    if (isAlignedBlit) {
      // This is a special-case designed only for rectangular blits that never
      // go out of image bounds (this implies that no extend mode is applied).
      assert(isRectFill);

      // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
      f.stride = pc.newGpz('f.stride'); // Mem.
      f.srcp1 = pc.newGpz('f.srcp1'); // Reg.
      // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

      pc.load(f.stride, memPtr(fn.fetchData, layout.pattern('src.stride')));
      pc.sub(f.srcp1.r32, y!.r32,
          memPtr(fn.fetchData, layout.pattern('simple.ty')));
      pc.mul(f.srcp1, f.srcp1, f.stride);

      pc.add(f.srcp1, f.srcp1,
          memPtr(fn.fetchData, layout.pattern('src.pixel_data')));
      pc.prefetch(memPtr(f.srcp1));

      final cut = pc.newGpz('@stride_cut');
      pc.mul(cut.r32, memPtr(fn.fetchData, layout.pattern('src.size.w')), bpp);
      pc.sub(f.stride, f.stride, cut);
    } else {
      // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
      f.srcp0 = pc.newGpz('f.srcp0'); // Reg.
      f.srcp1 = pc.newGpz('f.srcp1'); // Reg (Fy|FxFy).
      f.w = pc.newGp32('f.w'); // Mem.
      f.h = pc.newGp32('f.h'); // Mem.
      f.y = pc.newGp32('f.y'); // Reg.

      f.stride = pc.newGpz('f.stride'); // Init only.
      f.ry = pc.newGp32('f.ry'); // Init only.
      // `sizeof(FetchData::Pattern::VertExtendData)` (6 pointer-sized words).
      f.vExtendData = pc.newStack(6 * pc.registerSize, 16, 'f.v_extend_data');
      // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

      // Apply alpha offset to source pointers.
      if (_alphaFetch && extendX != ExtendMode.kRepeat) {
        _fetchInfo.applyAlphaOffset();
      }

      pc.add(f.y, y!, memPtr(fn.fetchData, layout.pattern('simple.ty')));

      // The idea is that both Fx and Fy are compatible with FxFy so we
      // increment Y if this is Fx only fetch.
      if (isPatternFx) {
        pc.inc(f.y);
      }

      pc.loadU32(f.h, memPtr(fn.fetchData, layout.pattern('src.size.h')));
      pc.loadU32(f.ry, memPtr(fn.fetchData, layout.pattern('simple.ry')));
      pc.load(f.stride, memPtr(fn.fetchData, layout.pattern('src.stride')));

      // Vertical Extend
      // ---------------
      //
      // Vertical extend modes are not hardcoded in the generated pipeline to
      // decrease the number of possible pipeline combinations. This means that
      // the compiled pipeline supports all vertical extend modes. The amount
      // of code that handles vertical extend modes has been minimized so
      // runtime overhead during `advance_y()` should be negligible.

      {
        // Vertical Extend - Prepare
        // -------------------------

        final lVertRoR = pc.newLabel();
        final lVertSwap = pc.newLabel();
        final lVertDone = pc.newLabel();

        final yMod = pc.newGpz('f.y_mod').r32;
        final hMinus1 = pc.newGpz('f.hMinus1').r32;
        final yModReg = yMod.cloneAs(f.stride);

        final vStrideStopVec = VecArray();
        final vRewindDataVec = pc.newVec128('f.vRewindData');

        if (pc.is32Bit) {
          pc.newVecArray(vStrideStopVec, 1, VecWidth.k128, 'f.vStrideStopVec');

          const kRewindDataOffset = 16;
          pc.vLoadu64(
              vRewindDataVec,
              memPtr(fn.fetchData,
                  layout.pattern('simple.v_extend_data') + kRewindDataOffset));
          pc.vStoreu64(
              f.vExtendData.cloneAdjusted(kRewindDataOffset), vRewindDataVec);
        } else {
          const kRewindDataOffset = 32;

          if (pc.isX86Family && pc.hasAvx2) {
            pc.newVecArray(
                vStrideStopVec, 1, VecWidth.k256, 'f.vStrideStopVec');
          } else {
            pc.newVecArray(
                vStrideStopVec, 2, VecWidth.k128, 'f.vStrideStopVec');
          }

          pc.vLoadu128(
              vRewindDataVec,
              memPtr(fn.fetchData,
                  layout.pattern('simple.v_extend_data') + kRewindDataOffset));
          pc.vStorea128(
              f.vExtendData.cloneAdjusted(kRewindDataOffset), vRewindDataVec);
        }

        pc.vLoadavec(
            vStrideStopVec,
            memPtr(fn.fetchData, layout.pattern('simple.v_extend_data')),
            Alignment.byte8);

        // Don't do anything if we are within bounds as this is the case
        // v_extend_data was prepared for.
        pc.mov(yMod, f.y);
        pc.j(lVertDone, ucmpLt(f.y, f.h));

        // Decide between PAD and RoR.
        pc.j(lVertRoR, testNz(f.ry));

        // Handle PAD - we know that we are outside of bounds, so y_mod would
        // become either 0 or h-1.
        pc.sar(yMod, yMod, 31);
        pc.sub(hMinus1, f.h, 1);

        pc.bic(yMod, hMinus1, yMod);
        pc.j(lVertSwap);

        // Handle RoR - we have to repeat to `ry`, which is double the height
        // in reflect case.
        pc.bind(lVertRoR);
        pc.umod(f.y, f.y, f.ry);
        pc.mov(yMod, f.y);

        // If we are within bounds already it means this is either repeat or
        // reflection, which is in repeat part.
        pc.j(lVertDone, ucmpLt(f.y, f.h));

        // We are reflecting at the moment, `y_mod` has to be updated.
        pc.sub(yMod, yMod, f.ry);
        pc.sub(f.y, f.y, f.h);
        pc.not_(yMod, yMod);

        // Vertical Extend - Done
        // ----------------------

        pc.bind(lVertSwap);
        swapStrideStopData(vStrideStopVec);

        pc.bind(lVertDone);
        pc.mul(yModReg, yModReg, f.stride);
        pc.vStoreavec(f.vExtendData, vStrideStopVec, Alignment.byte16);
        pc.add(f.srcp1, yMod.cloneAs(f.srcp1),
            memPtr(fn.fetchData, layout.pattern('src.pixel_data')));

        if (_fetchInfo.appliedOffset != 0) {
          pc.add(f.srcp1, f.srcp1, _fetchInfo.appliedOffset);
        }
      }

      // Horizontal Extend
      // -----------------
      //
      // Horizontal extend modes are hardcoded for performance reasons. Every
      // extend mode requires different strategy to make horizontal advancing
      // as fast as possible.

      if (extendX == ExtendMode.kPad) {
        // Horizontal Pad
        // --------------
        //
        // There is not much to invent to clamp horizontally. The `f->x` is a
        // raw coordinate that is clamped each time it's used as an index. To
        // make it fast we use two variables `x` and `x_padded`, which always
        // contains `x` clamped to `[x, w]` range. The advantage of this
        // approach is that every time we increment `1` to `x` we need only 2
        // instructions to calculate new `x_padded` value as it was already
        // padded to the previous index, and it could only get greater by `1`
        // or stay where it was in a case we already reached the width `w`.

        // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
        f.x = pc.newGp32('f.x'); // Reg.
        f.xPadded = pc.newGpz('f.x_padded'); // Reg.
        f.xOrigin = pc.newGp32('f.x_origin'); // Mem.
        // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

        pc.loadU32(f.w, memPtr(fn.fetchData, layout.pattern('src.size.w')));
        pc.loadU32(
            f.xOrigin, memPtr(fn.fetchData, layout.pattern('simple.tx')));

        // Fy pattern falls to Fx/Fy/FxFy category, which means that it's
        // compatible with FxFy, we must increment the X origin in that case as
        // we know that weights for the first pixel are all zeros
        // (compatibility with FxFy).
        if (isPatternFy) {
          pc.inc(f.xOrigin);
        }

        if (isRectFill) {
          pc.add(f.xOrigin, f.xOrigin, x!);
        }

        pc.dec(f.w);
      }

      if (extendX == ExtendMode.kRepeat) {
        // Horizontal Repeat - AA-Only, Large Fills
        // ----------------------------------------
        //
        // This extend mode is only used to blit patterns that are tiled and
        // that exceed some predefined width-limit (like 16|32|etc). It's
        // specialized for larger patterns because it contains a condition in
        // fetchN() that jumps if `f->x` is at the end or near of the patterns
        // end. That's why the pattern width should be large enough that this
        // branch is not mispredicted often. For smaller patterns RoR more is
        // more suitable as there is no branch required and the repeat|reflect
        // is handled by SIMD instructions.
        //
        // This implementation generally uses two tricks to make the tiling
        // faster:
        //
        //   1. It changes row indexing from [0..width) to [-width..0). The
        //      reason for such change is that when ADD instruction is executed
        //      it updates processor FLAGS register, if SIGN flag is zero it
        //      means that repeat is needed. This saves us one condition.
        //
        //   2. It multiplies X coordinates (all of them) by pattern's BPP
        //      (bytes per pixel). The reason is to completely eliminate
        //      `index * scale` in memory addressing (and in case of weird BPP
        //      to eliminate IMUL).

        // NOTE: These all must be `intptr_t` because of memory indexing and
        // the use of the sign (when f->x is used as an index it's always
        // negative).

        // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
        f.x = pc.newGpz('f.x'); // Reg.
        f.xOrigin = pc.newGpz('f.x_origin'); // Mem.
        f.xRestart = pc.newGpz('f.x_restart'); // Mem.
        // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

        pc.loadU32(f.w, memPtr(fn.fetchData, layout.pattern('src.size.w')));
        pc.loadU32(
            f.xOrigin.r32, memPtr(fn.fetchData, layout.pattern('simple.tx')));

        if (isPatternFy) pc.inc(f.xOrigin.r32);

        if (isRectFill) {
          pc.add(f.xOrigin.r32, f.xOrigin.r32, x!);
          pc.umod(f.xOrigin.r32, f.xOrigin.r32, f.w);
        }

        pc.mul(f.w, f.w, bpp);
        pc.mul(f.xOrigin, f.xOrigin, bpp);

        pc.sub(f.xOrigin, f.xOrigin, f.w.cloneAs(f.xOrigin));
        pc.add(f.srcp1, f.srcp1, f.w.cloneAs(f.srcp1));
        pc.neg(f.xRestart, f.w.cloneAs(f.xRestart));
      }

      if (extendX == ExtendMode.kRoR) {
        // Horizontal RoR [Repeat or Reflect]
        // ----------------------------------
        //
        // This mode handles both Repeat and Reflect cases. It uses the
        // following formula to either REPEAT or REFLECT X coordinate:
        //
        //   int index = (x >> 31) ^ x;
        //
        // The beauty of this method is that if X is negative it reflects, if
        // it's positive it's kept as is. Then the implementation handles both
        // modes the following way:
        //
        //   1. REPEAT - X is always bound to interval [0...Width), so when the
        //      index is calculated it never reflects. When `f->x` reaches the
        //      pattern width it's simply corrected as `f->x -= f->rx`, where
        //      `f->rx` is equal to `pattern.size.w`.
        //
        //   2. REFLECT - X is always bound to interval [-Width...Width) so it
        //      can reflect. When `f->x` reaches the pattern width it's simply
        //      corrected as `f->x -= f->rx`, where `f->rx` is equal to
        //      `pattern.size.w * 2` so it goes negative.

        // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
        f.x = pc.newGp32('f.x'); // Reg.
        f.xOrigin = pc.newGp32('f.x_origin'); // Mem.
        f.xRestart = pc.newGp32('f.x_restart'); // Mem.
        f.rx = pc.newGp32('f.rx'); // Mem.

        if (maxPixels >= 4) {
          f.xVec4 = pc.newVec128('f.x_vec_4'); // Reg (fetchN).
          f.xSet4 = pc.newVec128('f.x_set_4'); // Mem (fetchN).
          f.xInc4 = pc.newVec128('f.x_inc_4'); // Mem (fetchN).
          f.xNrm4 = pc.newVec128('f.x_nrm_4'); // Mem (fetchN).
          f.xMax4 = pc.newVec128('f.x_max_4'); // Mem (fetchN).
        }
        // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

        pc.loadU32(f.w, memPtr(fn.fetchData, layout.pattern('src.size.w')));
        pc.loadU32(f.rx, memPtr(fn.fetchData, layout.pattern('simple.rx')));

        if (maxPixels >= 4) {
          pc.vCvtU8ToU32(
              f.xSet4, memPtr(fn.fetchData, layout.pattern('simple.ix')));
          pc.vSwizzleU32x4(f.xInc4, f.xSet4, swizzle4(3, 3, 3, 3));

          if (!hasFracX) {
            pc.vSllbU128(f.xSet4, f.xSet4, 4);
          }
        }

        pc.sub(f.xRestart, f.w, f.rx);
        pc.dec(f.w);

        if (maxPixels >= 4) {
          pc.vBroadcastU32(f.xMax4, f.w);
          pc.vBroadcastU32(f.xNrm4, f.rx);
        }

        pc.loadU32(
            f.xOrigin, memPtr(fn.fetchData, layout.pattern('simple.tx')));

        if (isPatternFy) {
          pc.inc(f.xOrigin);
        }

        if (isRectFill) {
          final norm = pc.newGp32('@norm');

          pc.add(f.xOrigin, f.xOrigin, x!);
          pc.umod(f.xOrigin, f.xOrigin, f.rx);

          pc.select(norm, 0, f.rx, ucmpLe(f.xOrigin, f.w));
          pc.sub(f.xOrigin, f.xOrigin, norm);
        }
      }

      // Fractional - Fx|Fy|FxFy
      // -----------------------

      if (isPatternUnaligned) {
        // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
        f.pixL = pc.newVec128('f.pix_l'); // Reg (Fx|FxFy).

        f.wa = pc.newVec128('f.wa'); // Reg/Mem (RGBA mode).
        f.wb = pc.newVec128('f.wb'); // Reg/Mem (RGBA mode).
        f.wc = pc.newVec128('f.wc'); // Reg/Mem (RGBA mode).
        f.wd = pc.newVec128('f.wd'); // Reg/Mem (RGBA mode).

        f.wcWd = pc.newVec128('f.wc_wd'); // Reg/Mem (RGBA mode).
        f.waWb = pc.newVec128('f.wa_wb'); // Reg/Mem (RGBA mode).

        f.wdWb = pc.newVec128('f.wd_wb'); // Reg/Mem (Alpha mode).
        f.waWc = pc.newVec128('f.wa_wc'); // Reg/Mem (Alpha mode).
        f.wbWd = pc.newVec128('f.wb_wd'); // Reg/Mem (Alpha mode).
        // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

        final weights = pc.newVec128('weights');
        final wPtr = memPtr(fn.fetchData, layout.pattern('simple.wa'));

        // [00 Wd 00 Wc 00 Wb 00 Wa]
        pc.vLoadu128(weights, wPtr);
        // [Wd Wc Wb Wa Wd Wc Wb Wa]
        pc.vPacksI32I16(weights, weights, weights);

        if (isAlphaFetch) {
          if (isPatternFy) {
            pc.vSwizzleLoU16x4(f.wdWb, weights, swizzle4(3, 1, 3, 1));
            if (maxPixels >= 4) {
              pc.vSwizzleU32x4(f.wdWb, f.wdWb, swizzle4(1, 0, 1, 0));
            }
          } else if (isPatternFx) {
            pc.vSwizzleU32x4(f.wcWd, weights, swizzle4(3, 3, 3, 3));
          } else {
            pc.vSwizzleLoU16x4(f.waWc, weights, swizzle4(2, 0, 2, 0));
            pc.vSwizzleLoU16x4(f.wbWd, weights, swizzle4(3, 1, 3, 1));
            if (maxPixels >= 4) {
              pc.vSwizzleU32x4(f.waWc, f.waWc, swizzle4(1, 0, 1, 0));
              pc.vSwizzleU32x4(f.wbWd, f.wbWd, swizzle4(1, 0, 1, 0));
            }
          }
        } else {
          // [Wd Wd Wc Wc Wb Wb Wa Wa]
          pc.vInterleaveLoU16(weights, weights, weights);

          if (isPatternFy) {
            pc.vSwizzleU32x4(f.wb, weights, swizzle4(1, 1, 1, 1));
            pc.vSwizzleU32x4(f.wd, weights, swizzle4(3, 3, 3, 3));
          } else if (isPatternFx) {
            pc.vSwizzleU32x4(f.wcWd, weights, swizzle4(3, 3, 2, 2));
            if (maxPixels >= 4) {
              pc.vSwizzleU32x4(f.wc, weights, swizzle4(2, 2, 2, 2));
              pc.vSwizzleU32x4(f.wd, weights, swizzle4(3, 3, 3, 3));
            }
          } else {
            pc.vSwizzleU32x4(f.waWc, weights, swizzle4(0, 0, 2, 2));
            pc.vSwizzleU32x4(f.wbWd, weights, swizzle4(1, 1, 3, 3));

            if (maxPixels >= 4) {
              pc.vSwizzleU32x4(f.wa, weights, swizzle4(0, 0, 0, 0));
              pc.vSwizzleU32x4(f.wb, weights, swizzle4(1, 1, 1, 1));
              pc.vSwizzleU32x4(f.wc, weights, swizzle4(2, 2, 2, 2));
              pc.vSwizzleU32x4(f.wd, weights, swizzle4(3, 3, 3, 3));
            }
          }
        }
      }

      // If the pattern has a fractional Y then advance in vertical direction.
      // This ensures that both `srcp0` and `srcp1` are initialized, otherwise
      // `srcp0` would contain undefined content.
      if (hasFracY) {
        advanceY();
      }
    }
  }

  @override
  void _finiPart() {}

  // bl::Pipeline::JIT::FetchSimplePatternPart - Utilities
  // =====================================================

  void swapStrideStopData(VecArray v) {
    if (pc.is32Bit) {
      pc.vSwapU32(v, v);
    } else {
      pc.vSwapU64(v, v);
    }
  }

  // bl::Pipeline::JIT::FetchSimplePatternPart - Advance
  // ===================================================

  @override
  void advanceY() {
    if (isAlignedBlit) {
      // Blit AA
      // -------

      // That's the beauty of AABlit - no checks needed, no extend modes used.
      pc.add(f.srcp1, f.srcp1, f.stride);
    } else {
      // Vertical Extend Mode Handling
      // -----------------------------

      const kStrideArrayOffset = 0;
      final kYStopArrayOffset = pc.registerSize * 2;
      final kYRewindOffset = pc.registerSize * 4;
      final kPixelPtrRewindOffset = pc.registerSize * 5;

      final lDone = pc.newLabel();
      final lYStop = pc.newLabel();

      pc.inc(f.y);

      // If this pattern fetch uses two source pointers (one for current
      // scanline and one for previous one) copy current to the previous so it
      // can be used (only fetchers that use Fy).
      if (hasFracY) {
        pc.mov(f.srcp0, f.srcp1);
      }

      pc.j(lYStop, cmpEq(f.y, f.vExtendData.cloneAdjusted(kYStopArrayOffset)));
      pc.add(f.srcp1, f.srcp1, f.vExtendData.cloneAdjusted(kStrideArrayOffset));
      pc.bind(lDone);

      pc.injectAtTheEnd(() {
        pc.bind(lYStop);

        // Swap stride and y_stop pairs.
        if (pc.is64Bit) {
          if (pc.isX86Family && pc.hasAvx2) {
            final v = pc.newVec256('f.v_tmp');
            pc.vSwapU64(v, f.vExtendData);
            pc.vStoreu256(f.vExtendData, v);
          } else {
            final v = pc.newVec128('f.v_tmp');
            final strideArray = f.vExtendData.cloneAdjusted(kStrideArrayOffset);
            final yStopArray = f.vExtendData.cloneAdjusted(kYStopArrayOffset);
            pc.vSwapU64(v, strideArray);
            pc.vStorea128(strideArray, v);
            pc.vSwapU64(v, yStopArray);
            pc.vStorea128(yStopArray, v);
          }
        } else {
          final v0 = pc.newVec128('f.v_tmp');
          pc.vSwapU32(v0, f.vExtendData);
          pc.vStorea128(f.vExtendData, v0);
        }

        // Rewind y and pixel-ptr.
        pc.sub(f.y, f.y, f.vExtendData.cloneAdjusted(kYRewindOffset));
        pc.sub(f.srcp1, f.srcp1,
            f.vExtendData.cloneAdjusted(kPixelPtrRewindOffset));
        pc.j(lDone);
      });
    }
  }

  @override
  void startAtX(BaseReg? x) {
    if (isAlignedBlit) {
      // Blit AA
      // -------

      // TODO: [JIT] OPTIMIZATION: Relax this constraint.
      // Rectangular blits only.
      assert(isRectFill);
    } else if (extendX == ExtendMode.kPad) {
      // Horizontal Pad
      // --------------

      if (!isRectFill) {
        pc.add(f.x, f.xOrigin, x!); // f->x = f->x_origin + x;
      } else {
        pc.mov(f.x, f.xOrigin); // f->x = f->x_origin;
      }
      // f->x_padded = signed_bound(f->x, f->w)
      pc.sbound(f.xPadded.r32, f.x, f.w);
    } else if (extendX == ExtendMode.kRepeat) {
      // Horizontal Repeat - AA-Only, Large Fills
      // ----------------------------------------

      pc.mov(f.x, f.xOrigin); // f->x = f->x_origin;
      if (!isRectFill) {
        // if (!RectFill) {
        pc.addScaled(f.x, x!.cloneAs(f.x), bpp); //   f->x += x * pattern.bpp;
        repeatOrReflectX(); //   f->x = repeat_large(f->x);
      } // }
    } else if (extendX == ExtendMode.kRoR) {
      // Horizontal RoR [Repeat or Reflect]
      // ----------------------------------

      pc.mov(f.x, f.xOrigin); // f->x = f->x_origin;
      if (!isRectFill) {
        // if (!RectFill) {
        pc.add(f.x, f.x, x!); //   f->x += x;
        repeatOrReflectX(); //   f->x = repeat_or_reflect(f->x);
      } // }
    } else {
      throw StateError('not reached');
    }

    prefetchAccX();

    if (pixelGranularity > 1) enterN();
  }

  @override
  void advanceX(BaseReg? x, BaseReg? diff) {
    // NOTE: Upstream reads `f->x.r32()` here even for aligned blits (where
    // `f->x` is an invalid register); the port only creates the view when
    // `f.x` is used.
    BaseReg fx32() => f.x.r32;

    if (pixelGranularity > 1) {
      leaveN();
    }

    if (isAlignedBlit) {
      // Blit AA
      // -------

      pc.addScaled(f.srcp1, diff!.cloneAs(f.srcp1), bpp);
    } else if (extendX == ExtendMode.kPad) {
      // Horizontal Pad
      // --------------

      pc.add(fx32(), fx32(), diff!); // f->x += diff;
      // f->x_padded = signed_bound(f->x, f->w)
      pc.sbound(f.xPadded.r32, f.x, f.w);
    } else if (extendX == ExtendMode.kRepeat) {
      // Horizontal Repeat - AA-Only, Large Fills
      // ----------------------------------------

      pc.addScaled(f.x, diff!.cloneAs(f.x), bpp); // f->x += diff * pattern.bpp;
      repeatOrReflectX(); // f->x = repeat_large(f->x);
    } else if (extendX == ExtendMode.kRoR) {
      // Horizontal RoR [Repeat or Reflect]
      // ----------------------------------

      pc.add(fx32(), fx32(), diff!); // f->x += diff;
      repeatOrReflectX(); // f->x = repeat_or_reflect(f->x);
    }

    prefetchAccX();

    if (pixelGranularity > 1) {
      enterN();
    }
  }

  void advanceXByOne() {
    if (isAlignedBlit) {
      // Blit AA
      // -------

      pc.add(f.srcp1, f.srcp1, bpp);
    } else if (extendX == ExtendMode.kPad) {
      // Horizontal Pad
      // --------------

      pc.inc(f.x);
      pc.cmov(f.xPadded.r32, f.x, ucmpLe(f.x, f.w));
    } else if (extendX == ExtendMode.kRepeat) {
      // Horizontal Repeat - AA-Only, Large Fills
      // ----------------------------------------

      pc.cmov(f.x, f.xRestart, addZ(f.x, bpp));
    } else if (extendX == ExtendMode.kRoR) {
      // Horizontal RoR [Repeat or Reflect]
      // ----------------------------------

      pc.inc(f.x);
      pc.cmov(f.x, f.xRestart, scmpGt(f.x, f.w));
    }
  }

  void repeatOrReflectX() {
    if (isAlignedBlit) {
      // Blit AA
      // -------

      // Nothing...
    } else if (extendX == ExtendMode.kRepeat) {
      // Horizontal Repeat - AA-Only, Large Fills
      // ----------------------------------------

      final lHorzSkip = pc.newLabel();

      pc.j(lHorzSkip, scmpLt(f.x, 0)); // if (f->x >= 0 &&
      pc.j(lHorzSkip, addS(f.x, f.xRestart)); //     f->x -= f->w >= 0) {
      // `f->x` too large to be corrected by `f->w`, so do it the slow way:
      pc.umod(f.x.r32, f.x.r32, f.w.r32); //   f->x %= f->w;
      pc.add(f.x, f.x, f.xRestart); //   f->x -= f->w;
      pc.bind(lHorzSkip); // }
    } else if (extendX == ExtendMode.kRoR) {
      // Horizontal RoR [Repeat or Reflect]
      // ----------------------------------

      final lHorzSkip = pc.newLabel();
      final norm = pc.newGp32('@norm');

      pc.j(lHorzSkip, scmpLt(f.x, f.rx)); // if (f->x >= f->rx) {
      pc.umod(f.x, f.x, f.rx); //   f->x %= f->rx;
      pc.bind(lHorzSkip); // }
      // norm = (f->x < f->w) ? 0 : f->rx;
      pc.select(norm, 0, f.rx, scmpLe(f.x, f.w));
      pc.sub(f.x, f.x, norm); // f->x -= norm;
    }
  }

  void prefetchAccX() {
    if (!hasFracX) return;

    BaseReg? idx;

    // Horizontal Pad
    // --------------

    if (extendX == ExtendMode.kPad) {
      idx = f.xPadded;
    }

    // Horizontal Repeat - AA-Only, Large Fills
    // ----------------------------------------

    if (extendX == ExtendMode.kRepeat) {
      idx = f.x;
    }

    // Horizontal RoR [Repeat or Reflect]
    // ----------------------------------

    if (extendX == ExtendMode.kRoR) {
      idx = pc.newGpz('@idx');
      pc.reflect(idx.r32, f.x);
    }

    if (isAlphaFetch) {
      if (isPatternFx) {
        pc.vLoad8(f.pixL, memPtrIndex(f.srcp1, idx!, _idxShift));
      } else {
        pc.vLoad8(f.pixL, memPtrIndex(f.srcp0, idx!, _idxShift));
        pc.xInsertWordOrByte(f.pixL, memPtrIndex(f.srcp1, idx, _idxShift), 1);
      }
    } else {
      if (isPatternFx) {
        pc.vBroadcastU32(f.pixL, memPtrIndex(f.srcp1, idx!, _idxShift));
      } else {
        pc.vLoadu32(f.pixL, memPtrIndex(f.srcp1, idx!, _idxShift));
        fetchSecond32bitElement(
            pc, f.pixL, memPtrIndex(f.srcp0, idx, _idxShift));
      }
    }
  }

  // bl::Pipeline::JIT::FetchSimplePatternPart - Fetch
  // =================================================

  @override
  void enterN() {
    if (isAlignedBlit) {
      // Blit AA
      // -------

      // Nothing...
    } else if (extendX == ExtendMode.kPad) {
      // Horizontal Pad
      // --------------

      // Nothing...
    } else if (extendX == ExtendMode.kRoR) {
      // Horizontal RoR [Repeat or Reflect]
      // ----------------------------------

      final xFix4 = pc.newVec128('@xFix4');
      pc.vBroadcastU32(f.xVec4, f.x.r32);
      pc.vAddI32(f.xVec4, f.xVec4, f.xSet4);

      pc.vCmpGtI32(xFix4, f.xVec4, f.xMax4);
      pc.vAndI32(xFix4, xFix4, f.xNrm4);
      pc.vSubI32(f.xVec4, f.xVec4, xFix4);
    }
  }

  @override
  void leaveN() {
    if (isAlignedBlit) {
      // Blit AA
      // -------

      // Nothing...
    } else if (extendX == ExtendMode.kPad) {
      // Horizontal Pad
      // --------------

      // Nothing...
    } else if (extendX == ExtendMode.kRoR) {
      // Horizontal RoR [Repeat or Reflect]
      // ----------------------------------

      pc.sMovU32(f.x.r32, f.xVec4);

      if (hasFracX) {
        pc.dec(f.x);
        pc.cmov(f.x, f.w, scmpLt(f.x, f.xRestart));
      }
    }
  }

  @override
  void prefetchN() {}

  @override
  void postfetchN() {}

  @override
  void fetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    p.setCount(n);

    if ((flags & (PixelFlags.kPA_PI_UA_UI | PixelFlags.kPC_UC)) == 0) {
      if (p.isRGBA32) {
        flags |= PixelFlags.kPC;
      } else {
        flags |= PixelFlags.kPA;
      }
    }

    if (isAlignedBlit) {
      fetchPixels(pc, p, n, flags, fetchInfo, f.srcp1, Alignment.byte1,
          AdvanceMode.kAdvance, predicate);
      return;
    }

    if (!predicate.isEmpty) {
      flags |= PixelFlags.kLastPartial;
    }

    final gatherMode = predicate.gatherMode;

    switch (n) {
      case 1:
        assert(predicate.isEmpty);

        BaseReg? idx;

        // Pattern AA or Fx/Fy
        // -------------------

        if (hasFracX) {
          advanceXByOne();
        }

        if (extendX == ExtendMode.kPad) {
          idx = f.xPadded;
        } else if (extendX == ExtendMode.kRepeat) {
          idx = f.x;
        } else if (extendX == ExtendMode.kRoR) {
          idx = pc.newGpz('@idx');
          pc.reflect(idx.r32, f.x);
        }

        if (isPatternAligned) {
          fetchPixel(
              pc, p, flags, fetchInfo, memPtrIndex(f.srcp1, idx!, _idxShift));
          advanceXByOne();
        } else if (isPatternFy) {
          if (isAlphaFetch) {
            final pixA = pc.newVec128('@pixA');

            xFetchUnpackedA8_2x(
                pc,
                pixA,
                fetchInfo,
                memPtrIndex(f.srcp1, idx!, _idxShift),
                memPtrIndex(f.srcp0, idx, _idxShift));
            pc.vMhaddI16ToI32(pixA, pixA, f.wdWb);
            pc.vSrliU16(pixA, pixA, 8);

            advanceXByOne();

            xAssignUnpackedAlphaValues(pc, p, flags, pixA);
            satisfyPixels(pc, p, flags);
          } else if (p.isRGBA32) {
            final pix0 = pc.newVec128('@pix0');
            final pix1 = pc.newVec128('@pix1');

            pc.vLoadu32(pix0, memPtrIndex(f.srcp0, idx!, _idxShift));
            pc.vLoadu32(pix1, memPtrIndex(f.srcp1, idx, _idxShift));

            pc.vCvtU8LoToU16(pix0, pix0);
            pc.vCvtU8LoToU16(pix1, pix1);

            pc.vMulU16(pix0, pix0, f.wb);
            pc.vMulU16(pix1, pix1, f.wd);

            advanceXByOne();

            pc.vAddU16(pix0, pix0, pix1);
            pc.vSrliU16(pix0, pix0, 8);

            p.uc.init([pix0]);
            satisfyPixels(pc, p, flags);
          }
        } else if (isPatternFx) {
          if (isAlphaFetch) {
            final pixL = f.pixL;
            final pixA = pc.newVec128('@pixA');

            pc.xInsertWordOrByte(
                pixL, memPtrIndex(f.srcp1, idx!, _idxShift), 1);
            pc.vMhaddI16ToI32(pixA, pixL, f.wcWd);
            pc.vSrliU32(pixL, pixL, 16);
            pc.vSrliU16(pixA, pixA, 8);

            xAssignUnpackedAlphaValues(pc, p, flags, pixA);
            satisfyPixels(pc, p, flags);
          } else if (p.isRGBA32) {
            final pixL = f.pixL;
            final pix0 = pc.newVec128('@pix0');
            final pix1 = pc.newVec128('@pix1');

            pc.vInsertU32(pixL, memPtrIndex(f.srcp1, idx!, _idxShift), 1);
            pc.vCvtU8LoToU16(pix0, pixL);
            pc.vMulU16(pix0, pix0, f.wcWd);
            pc.vSwizzleU32x4(pixL, pixL, swizzle4(1, 1, 1, 1));
            pc.vSwapU64(pix1, pix0);

            pc.vAddU16(pix0, pix0, pix1);
            pc.vSrliU16(pix0, pix0, 8);

            p.uc.init([pix0]);
            satisfyPixels(pc, p, flags);
          }
        } else if (isPatternFxFy) {
          if (isAlphaFetch) {
            final pixL = f.pixL;
            final pixA = pc.newVec128('@pixA');
            final pixB = pc.newVec128('@pixB');

            pc.vLoadU8U16x2(pixB, memPtrIndex(f.srcp0, idx!, _idxShift),
                memPtrIndex(f.srcp1, idx, _idxShift));
            pc.vMhaddI16ToI32(pixA, pixL, f.waWc);
            pc.vMov(pixL, pixB);
            pc.vMhaddI16ToI32(pixB, pixB, f.wbWd);
            pc.vAddI32(pixA, pixA, pixB);
            pc.vSrliU16(pixA, pixA, 8);

            xAssignUnpackedAlphaValues(pc, p, flags, pixA);
            satisfyPixels(pc, p, flags);
          } else if (p.isRGBA32) {
            final pixL = f.pixL;
            final pix0 = pc.newVec128('@pix0');
            final pix1 = pc.newVec128('@pix1');

            pc.vCvtU8LoToU16(pix0, pixL);
            pc.vLoadu32(pixL, memPtrIndex(f.srcp1, idx!, _idxShift));
            fetchSecond32bitElement(
                pc, pixL, memPtrIndex(f.srcp0, idx, _idxShift));
            pc.vCvtU8LoToU16(pix1, pixL);

            pc.vMulU16(pix0, pix0, f.waWc);
            pc.vMulU16(pix1, pix1, f.wbWd);
            pc.vAddU16(pix0, pix0, pix1);
            pc.vSwapU64(pix1, pix0);
            pc.vAddU16(pix0, pix0, pix1);
            pc.vSrliU16(pix0, pix0, 8);

            p.uc.init([pix0]);
            satisfyPixels(pc, p, flags);
          }
        }

      case 4:
        final intermediateType =
            isAlphaFetch ? PixelType.kA8 : PixelType.kRGBA32;
        final intermediateFlags =
            isAlphaFetch ? PixelFlags.kUA : PixelFlags.kUC;

        // Horizontal Pad | RoR
        // --------------------

        if (extendX == ExtendMode.kPad || extendX == ExtendMode.kRoR) {
          final pCtx = _FetchPadRoRContext(this, predicate);
          pCtx.begin();

          // Horizontal Pad | RoR - Aligned
          // ------------------------------

          if (isPatternAligned) {
            final fCtx = FetchContext(pc, p, 4, flags, fetchInfo, gatherMode);

            fCtx.fetchPixel(memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
            fCtx.fetchPixel(memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
            fCtx.fetchPixel(memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));

            if (predicate.isEmpty) {
              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
            }

            pCtx.end();
            fCtx.end();

            satisfyPixels(pc, p, flags);
          }

          // Horizontal Pad | RoR - Fy
          // -------------------------

          if (isPatternFy) {
            BaseReg idx;

            if (isAlphaFetch) {
              final fPix = Pixel.named('fPix', intermediateType);
              final fCtx = FetchContext(pc, fPix, 8, intermediateFlags,
                  fetchInfo, GatherMode.kFetchAll);

              idx = pCtx.nextIndex();
              fCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              fCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              fCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              fCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              fCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              fCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              fCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              fCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              fCtx.end();
              pCtx.end();

              final pix0 = fPix.ua[0];

              pc.vMhaddI16ToI32(pix0, pix0, f.wdWb);
              pc.vSrliU16(pix0, pix0, 8);

              pc.vPacksI32I16(pix0, pix0, pix0);
              xAssignUnpackedAlphaValues(pc, p, flags, pix0);
              satisfyPixels(pc, p, flags);
            } else if (p.isRGBA32) {
              final pix0 = Pixel.named('pix0', intermediateType);
              final pix1 = Pixel.named('pix1', intermediateType);

              final aCtx = FetchContext(
                  pc, pix0, 4, intermediateFlags, fetchInfo, gatherMode);
              final bCtx = FetchContext(
                  pc, pix1, 4, intermediateFlags, fetchInfo, gatherMode);

              idx = pCtx.nextIndex();
              aCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              bCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              aCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              bCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              aCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              bCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              if (predicate.isEmpty) {
                idx = pCtx.nextIndex();
                aCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
                bCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));
              }

              aCtx.end();
              bCtx.end();
              pCtx.end();

              pc.vMulU16(pix0.uc, pix0.uc, f.wb);
              pc.vMulU16(pix1.uc, pix1.uc, f.wd);

              pc.vAddU16(pix0.uc, pix0.uc, pix1.uc);
              pc.vSrliU16(pix0.uc, pix0.uc, 8);

              p.uc.init([pix0.uc[0], pix0.uc[1]]);
              satisfyPixels(pc, p, flags);
            }
          }

          // Horizontal Pad | RoR - Fx
          // -------------------------

          if (isPatternFx) {
            if (isAlphaFetch) {
              final fPix = Pixel.named('fPix', intermediateType);
              final fCtx = FetchContext(pc, fPix, 4, intermediateFlags,
                  fetchInfo, GatherMode.kFetchAll);

              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));

              fCtx.end();
              pCtx.end();

              final pixA = fPix.ua[0];
              final pixL = f.pixL;

              pc.vInterleaveLoU16(pixA, pixA, pixA);
              pc.vSllbU128(pixA, pixA, 2);

              pc.vOrI32(pixL, pixL, pixA);
              pc.vMhaddI16ToI32(pixA, pixL, f.wcWd);

              pc.vSrlbU128(pixL, pixL, 14);
              pc.vSrliU32(pixA, pixA, 8);
              pc.vPacksI32I16(pixA, pixA, pixA);

              xAssignUnpackedAlphaValues(pc, p, flags, pixA);
              satisfyPixels(pc, p, flags);
            } else if (p.isRGBA32) {
              final fPix = Pixel.named('fPix', intermediateType);
              final fCtx = FetchContext(
                  pc, fPix, 4, PixelFlags.kPC, fetchInfo, GatherMode.kFetchAll);

              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));
              fCtx.fetchPixel(
                  memPtrIndex(f.srcp1, pCtx.nextIndex(), _idxShift));

              fCtx.end();
              pCtx.end();

              final pixL = f.pixL;
              final pix0 = pc.newVec128('@pix0');
              final pix1 = pc.newVec128('@pix1');
              final pix2 = fPix.pc[0];
              final pix3 = pc.newVec128('@pix3');

              pc.vAlignrU128(pix0, pix2, pixL, 12);
              pc.vSwizzleU32x4(pixL, pix2, swizzle4(3, 3, 3, 3));

              pc.vCvtU8HiToU16(pix1, pix0);
              pc.vMulU16(pix1, pix1, f.wc);

              pc.vCvtU8LoToU16(pix0, pix0);
              pc.vMulU16(pix0, pix0, f.wc);

              pc.vCvtU8HiToU16(pix3, pix2);
              pc.vMaddU16(pix1, pix3, f.wd, pix1);

              pc.vCvtU8LoToU16(pix2, pix2);
              pc.vMaddU16(pix0, pix2, f.wd, pix0);

              pc.vSrliU16(pix1, pix1, 8);
              pc.vSrliU16(pix0, pix0, 8);

              p.uc.init([pix0, pix1]);
              satisfyPixels(pc, p, flags);
            }
          }

          // Horizontal Pad | RoR - FxFy
          // ---------------------------

          if (isPatternFxFy) {
            BaseReg idx;

            if (isAlphaFetch) {
              final fPix = Pixel.named('fPix', intermediateType);
              final fCtx = FetchContext(pc, fPix, 8, intermediateFlags,
                  fetchInfo, GatherMode.kFetchAll);

              idx = pCtx.nextIndex();
              fCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              fCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              fCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              fCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              fCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              fCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              fCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              fCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              fCtx.end();
              pCtx.end();

              final pixL = f.pixL;
              final pixA = fPix.ua[0];
              final pixB = pc.newVec128('pixB');

              pc.vSllbU128(pixB, pixA, 4);
              pc.vOrI32(pixB, pixB, pixL);
              pc.vSrlbU128(pixL, pixA, 12);

              pc.vMhaddI16ToI32(pixA, pixA, f.wbWd);
              pc.vMhaddI16ToI32(pixB, pixB, f.waWc);

              pc.vAddI32(pixA, pixA, pixB);
              pc.vSrliU32(pixA, pixA, 8);
              pc.vPacksI32I16(pixA, pixA, pixA);

              xAssignUnpackedAlphaValues(pc, p, flags, pixA);
              satisfyPixels(pc, p, flags);
            } else if (p.isRGBA32) {
              final aPix = Pixel.named('a_pix', intermediateType);
              final bPix = Pixel.named('b_pix', intermediateType);

              final aCtx = FetchContext(
                  pc, aPix, 4, PixelFlags.kPC, fetchInfo, GatherMode.kFetchAll);
              final bCtx = FetchContext(
                  pc, bPix, 4, PixelFlags.kPC, fetchInfo, GatherMode.kFetchAll);

              idx = pCtx.nextIndex();
              aCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              bCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              aCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              bCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              aCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              bCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              idx = pCtx.nextIndex();
              aCtx.fetchPixel(memPtrIndex(f.srcp0, idx, _idxShift));
              bCtx.fetchPixel(memPtrIndex(f.srcp1, idx, _idxShift));

              aCtx.end();
              bCtx.end();
              pCtx.end();

              final pixL = f.pixL;
              final pix0 = pc.newVec128('@pix0');
              final pix1 = pc.newVec128('@pix1');
              final pix2 = pc.newVec128('@pix2');
              final pix3 = pc.newVec128('@pix3');

              final pixP = aPix.pc[0];
              final pixQ = bPix.pc[0];

              pc.vCvtU8LoToU16(pix0, pixP);
              pc.vMulU16(pix0, pix0, f.wb);
              pc.vCvtU8HiToU16(pix1, pixP);
              pc.vMulU16(pix1, pix1, f.wb);

              pc.vCvtU8LoToU16(pix2, pixQ);
              pc.vMulU16(pix2, pix2, f.wd);
              pc.vCvtU8HiToU16(pix3, pixQ);
              pc.vMulU16(pix3, pix3, f.wd);

              pc.vAddU16(pix0, pix0, pix2);
              pc.vSwizzleU32x4(pix2, f.pixL, swizzle4(1, 0, 1, 0));
              pc.vAddU16(pix1, pix1, pix3);

              pc.vInterleaveShuffleU32x4(
                  pixL, pixQ, pixP, swizzle4(3, 3, 3, 3));
              pc.vAlignrU128(pixP, pixP, pix2, 12);
              pc.vSwizzleU32x4(pix2, pix2, swizzle4(2, 2, 2, 2));

              pc.shiftOrRotateRight(pixL, pixL, 4);
              pc.vAlignrU128(pixQ, pixQ, pix2, 12);

              pc.vCvtU8LoToU16(pix2, pixP);
              pc.vMulU16(pix2, pix2, f.wa);
              pc.vCvtU8LoToU16(pix3, pixQ);
              pc.vMulU16(pix3, pix3, f.wc);

              pc.vCvtU8HiToU16(pixP, pixP);
              pc.vMulU16(pixP, pixP, f.wa);
              pc.vAddU16(pix2, pix2, pix3);

              pc.vCvtU8HiToU16(pixQ, pixQ);
              pc.vMulU16(pixQ, pixQ, f.wc);
              pc.vAddU16(pixP, pixP, pixQ);

              pc.vAddU16(pix0, pix0, pix2);
              pc.vAddU16(pix1, pix1, pixP);

              pc.vSrliU16(pix0, pix0, 8);
              pc.vSrliU16(pix1, pix1, 8);

              p.uc.init([pix0, pix1]);
              satisfyPixels(pc, p, flags);
            }
          }
        }

        // Horizontal Repeat - AA-Only (Large Fills)
        // -----------------------------------------

        if (extendX == ExtendMode.kRepeat) {
          // Only generated for AA patterns.
          assert(isPatternAligned);

          var overriddenFlags = flags;
          if (pc.use256BitSimd && p.isRGBA32) {
            overriddenFlags = PixelFlags.kPC;
          }

          final fCtx =
              FetchContext(pc, p, 4, overriddenFlags, fetchInfo, gatherMode);
          final x = f.x;

          if (predicate.isEmpty) {
            final lDone = pc.newLabel();
            final lRepeat = pc.newLabel();

            final offset = 4 * bpp;

            BaseMem mem;
            if (pc.isX86Family) {
              // This forms a pointer that takes advantage of X86 addressing
              // [base + index + offset]. What we want to do in the fast case is
              // to just read [base + x - offset], because we have just
              // incremented the offset, so we want to read the pointer
              // `srcp1 + x` pointer before x was incremented.
              mem = memPtrIndex(f.srcp1, x, 0, -offset);
            } else {
              // AArch64 addressing is more restricted than x86 one, so we can
              // form either a [base + index] or [base + offset] address.
              final srcBase = pc.newSimilarReg(f.srcp1, 'src_base');
              pc.sub(srcBase, f.srcp1, offset);
              mem = memPtrIndex(srcBase, x);
            }
            pc.j(lRepeat, addC(x, offset));

            // TODO: [JIT] This should use FetchUtils::fetch_pixels() instead -
            // it's identical.
            //
            // The problem here is only that we want the same registers where
            // the pixels are fetched, where pixels are allocated by
            // FetchUtils::FetchContext. However, if we tweak fetch_pixels() and
            // add a parameter to reuse the existing vector registers (or simply
            // fetch to existing ones, if provided) then this code could be
            // removed.
            if (p.isRGBA32) {
              if ((overriddenFlags & PixelFlags.kPC) != 0) {
                final reg = p.pc[0];

                switch (format) {
                  case FormatExt.kPRGB32:
                  case FormatExt.kXRGB32:
                    pc.vLoadu128(reg, mem);

                  case FormatExt.kA8:
                    pc.vLoadu32(reg, mem);
                    pc.vInterleaveLoU8(reg, reg, reg);
                    pc.vInterleaveLoU16(reg, reg, reg);

                  default:
                    throw StateError('not reached');
                }
              } else {
                final uc0 = p.uc[0];
                final uc1 = p.uc[1];

                switch (format) {
                  case FormatExt.kPRGB32:
                  case FormatExt.kXRGB32:
                    pc.vCvtU8LoToU16(uc0, mem);
                    pc.vCvtU8LoToU16(uc1, mem.cloneAdjusted(8));

                  case FormatExt.kA8:
                    pc.vLoadu32(uc0, mem);
                    pc.vInterleaveLoU8(uc0, uc0, uc0);
                    pc.vCvtU8LoToU16(uc0, uc0);
                    pc.vSwizzleU32x4(uc1, uc0, swizzle4(3, 3, 2, 2));
                    pc.vSwizzleU32x4(uc0, uc0, swizzle4(1, 1, 0, 0));

                  default:
                    throw StateError('not reached');
                }
              }
            } else {
              if ((overriddenFlags & PixelFlags.kPA) != 0) {
                final reg = p.pa[0];
                switch (format) {
                  case FormatExt.kPRGB32:
                  case FormatExt.kXRGB32:
                    pc.vLoadu128(reg, mem);

                    if (pc.isX86Family && !pc.hasSsse3) {
                      pc.vSrliU32(reg, reg, 24);
                      pc.vPacksI32I16(reg, reg, reg);
                      pc.vPacksI16U8(reg, reg, reg);
                    } else {
                      pc.vSwizzlevU8(
                          reg,
                          reg,
                          pc.simdConstSimilarTo(
                              ct.swizu8_3xxx2xxx1xxx0xxx_to_zzzzzzzzzzzz3210,
                              Bcst.kNA,
                              reg));
                    }

                  case FormatExt.kA8:
                    pc.vLoadu32(reg, mem);

                  default:
                    throw StateError('not reached');
                }
              } else {
                final reg = p.ua[0];
                switch (format) {
                  case FormatExt.kPRGB32:
                  case FormatExt.kXRGB32:
                    pc.vLoadu128(reg, mem);
                    pc.vSrliU32(reg, reg, 24);
                    pc.vPacksI32I16(reg, reg, reg);

                  case FormatExt.kA8:
                    pc.vLoadu32(reg, mem);
                    pc.vCvtU8LoToU16(reg, reg);

                  default:
                    throw StateError('not reached');
                }
              }
            }

            pc.bind(lDone);

            pc.injectAtTheEnd(() {
              pc.bind(lRepeat);

              fCtx.fetchPixel(mem);

              if (pc.isX86Family) {
                // `mem.add_offset_lo32(offset)`.
                mem = mem.cloneAdjusted(offset);
              } else {
                mem = memPtrIndex(f.srcp1, x);
              }

              pc.cmov(x, f.xRestart, subZ(x, offset - bpp));
              fCtx.fetchPixel(mem);

              pc.cmov(x, f.xRestart, addZ(x, bpp));
              fCtx.fetchPixel(mem);

              pc.cmov(x, f.xRestart, addZ(x, bpp));
              fCtx.fetchPixel(mem);

              pc.cmov(x, f.xRestart, addZ(x, bpp));
              fCtx.end();

              pc.j(lDone);
            });
          } else {
            // `predicate.count == 2` => always fetch 1, then 1 next.
            // `predicate.count == 3` => always fetch 1, then 2 next.
            final kMsk = ((bpp << 16) | ((bpp * 0x11) << 24)) & 0xFFFFFFFF;

            final t0 = pc.newGpz('@t0');
            final t1 = pc.newGpz('@t1');

            pc.mov(t0.r32, kMsk);
            pc.shl(t1.r32, predicate.count.r32, 3);
            pc.shr(t0.r32, t0.r32, t1.r32);

            final mem = memPtrIndex(f.srcp1, x);
            fCtx.fetchPixel(mem);
            pc.mov(t1.r32, 0x0F);
            pc.cmov(x, f.xRestart, addZ(x, bpp));
            pc.and_(t1.r32, t1.r32, t0.r32);

            fCtx.fetchPixel(mem);
            pc.shr(t0.r32, t0.r32, 4);
            pc.cmov(x, f.xRestart, addZ(x, t1));
            pc.and_(t1.r32, t1.r32, t0.r32);

            fCtx.fetchPixel(mem);
            pc.cmov(x, f.xRestart, addZ(x, t1));

            fCtx.end();
          }

          satisfyPixels(pc, p, flags);
        }

      default:
        throw StateError('not reached');
    }
  }
}

/// `FetchAffinePatternPart::AffineRegs`.
final class AffineRegs {
  /// Pattern pixels (pointer to the first scanline).
  late BaseReg srctop;

  /// Pattern stride.
  late BaseReg stride;

  /// Horizontal X/Y increments.
  late BaseReg xxXy;

  /// Vertical X/Y increments.
  late BaseReg yxYy;
  late BaseReg txTy;
  late BaseReg pxPy;
  late BaseReg oxOy;

  /// Normalization after `px_py` gets out of bounds.
  late BaseReg rxRy;

  /// Like `px_py` but one pixel ahead [fetch4].
  late BaseReg qxQy;

  /// Advance twice (like `xx_xy`, but doubled) [fetch4].
  late BaseReg xx2Xy2;

  /// Pad minimum coords.
  late BaseReg minxMiny;

  /// Pad maximum coords.
  late BaseReg maxxMaxy;

  /// Correction values (bilinear only).
  late BaseReg corxCory;

  /// Pattern width and height as doubles.
  late BaseReg twTh;

  /// Vector of pattern indexes.
  late BaseReg vIdx;

  /// Vector containing multipliers for Y/X pairs.
  late BaseReg vAddrMul;
}

/// `FetchAffinePatternPart::ClampStep`.
enum ClampStep {
  kClampStepA_NN,
  kClampStepA_BI,
  kClampStepB_NN,
  kClampStepB_BI,
  kClampStepC_NN,
  kClampStepC_BI,
}

/// Affine pattern fetch part (`FetchAffinePatternPart`).
class FetchAffinePatternPart extends FetchPatternPart {
  final AffineRegs f = AffineRegs();

  FetchAffinePatternPart(super.pc, super.fetchType, super.format) {
    _partFlags |= PipePartFlags.kAdvanceXNeedsDiff;
    _maxPixels = 4;

    switch (fetchType) {
      case FetchType.kPatternAffineNNAny:
      case FetchType.kPatternAffineNNOpt:
        addPartFlags(PipePartFlags.kExpensive);

      case FetchType.kPatternAffineBIAny:
      case FetchType.kPatternAffineBIOpt:
        // TODO: [JIT] OPTIMIZATION: Implement fetch4.
        _maxPixels = 1;
        addPartFlags(PipePartFlags.kExpensive);

      default:
        throw StateError('not reached');
    }

    if (_bpp > 0 && (_bpp & (_bpp - 1)) == 0) {
      _idxShift = _ctz32(_bpp);
    }
  }

  bool get isAffineNN =>
      isFetchType(FetchType.kPatternAffineNNAny) ||
      isFetchType(FetchType.kPatternAffineNNOpt);

  bool get isAffineBI =>
      isFetchType(FetchType.kPatternAffineBIAny) ||
      isFetchType(FetchType.kPatternAffineBIOpt);

  bool get isOptimized =>
      isFetchType(FetchType.kPatternAffineNNOpt) ||
      isFetchType(FetchType.kPatternAffineBIOpt);

  // bl::Pipeline::JIT::FetchAffinePatternPart - Init & Fini
  // =======================================================

  @override
  void _initPart(PipeFunction fn, BaseReg? x, BaseReg? y) {
    final layout = pc.layout;

    // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
    f.srctop = pc.newGpz('f.srctop'); // Mem.
    f.stride = pc.newGpz('f.stride'); // Mem.

    f.xxXy = pc.newVec128('f.xx_xy'); // Reg.
    f.yxYy = pc.newVec128('f.yx_yy'); // Reg/Mem.
    f.txTy = pc.newVec128('f.tx_ty'); // Reg/Mem.
    f.pxPy = pc.newVec128('f.px_py'); // Reg.
    f.oxOy = pc.newVec128('f.ox_oy'); // Reg/Mem.
    f.rxRy = pc.newVec128('f.rx_ry'); // Reg/Mem.
    f.qxQy = pc.newVec128('f.qx_qy'); // Reg     [fetch4].
    f.xx2Xy2 = pc.newVec128('f.xx2_xy2'); // Reg/Mem [fetch4].
    f.minxMiny = pc.newVec128('f.minx_miny'); // Reg/Mem.
    f.maxxMaxy = pc.newVec128('f.maxx_maxy'); // Reg/Mem.
    f.corxCory = pc.newVec128('f.corx_cory'); // Reg/Mem.
    f.twTh = pc.newVec128('f.tw_th'); // Reg/Mem.

    f.vIdx = pc.newVec128('f.v_idx'); // Reg/Tmp.
    f.vAddrMul = pc.newVec128('f.vAddrMul'); // Reg/Tmp.
    // ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

    pc.load(f.srctop, memPtr(fn.fetchData, layout.pattern('src.pixel_data')));
    pc.load(f.stride, memPtr(fn.fetchData, layout.pattern('src.stride')));

    if (pc.isArm64) {
      // Apply alpha offset to source pointers when on AArch64 as we cannot use
      // offsets together with indexes.
      if (_alphaFetch) {
        _fetchInfo.applyAlphaOffset();
        if (_fetchInfo.appliedOffset != 0) {
          pc.add(f.srctop, f.srctop, _fetchInfo.appliedOffset);
        }
      }
    }

    pc.vLoadu128(f.xxXy, memPtr(fn.fetchData, layout.pattern('affine.xx')));
    pc.vLoadu128(f.yxYy, memPtr(fn.fetchData, layout.pattern('affine.yx')));

    pc.sMovU32(f.txTy, y!);
    pc.vSwizzleU32x4(f.txTy, f.txTy, swizzle4(1, 0, 1, 0));
    pc.vMulU64LoU32(f.txTy, f.yxYy, f.txTy);
    pc.vAddI64(
        f.txTy, f.txTy, memPtr(fn.fetchData, layout.pattern('affine.tx')));

    // RoR: `tw_th` and `rx_ry` are only used by repeated or reflected
    // patterns.
    pc.vLoadu128(f.rxRy, memPtr(fn.fetchData, layout.pattern('affine.rx')));
    pc.vLoadu128(f.twTh, memPtr(fn.fetchData, layout.pattern('affine.tw')));

    pc.vLoadu128(f.oxOy, memPtr(fn.fetchData, layout.pattern('affine.ox')));
    pc.vLoadu128(f.xx2Xy2, memPtr(fn.fetchData, layout.pattern('affine.xx2')));

    // Pad: [MaxY | MaxX | MinY | MinX]
    pc.vLoadu128(
        f.minxMiny, memPtr(fn.fetchData, layout.pattern('affine.min_x')));
    pc.vLoadu64(
        f.corxCory, memPtr(fn.fetchData, layout.pattern('affine.cor_x')));

    if (isOptimized) {
      // [MaxY|MaxX|MinY|MinX|MaxY|MaxX|MinY|MinX]
      pc.vPacksI32I16(f.minxMiny, f.minxMiny, f.minxMiny);
      // [MaxY|MaxX|MaxY|MaxX|MaxY|MaxX|MaxY|MaxX]
      pc.vSwizzleU32x4(f.maxxMaxy, f.minxMiny, swizzle4(1, 1, 1, 1));
      // [MinY|MinX|MinY|MinX|MinY|MinX|MinY|MinX]
      pc.vSwizzleU32x4(f.minxMiny, f.minxMiny, swizzle4(0, 0, 0, 0));
    } else if (fetchType == FetchType.kPatternAffineNNAny) {
      // NOTE: This is a slightly different layout than others to match
      // [V]PMADDWD instruction on X86.
      // [MaxY|MaxX|MaxY|MaxX]
      pc.vSwizzleU32x4(f.maxxMaxy, f.minxMiny, swizzle4(3, 2, 3, 2));
      // [MinY|MinX|MinY|MinX]
      pc.vSwizzleU32x4(f.minxMiny, f.minxMiny, swizzle4(1, 0, 1, 0));
      // [CorY|CorX|CorY|CorX]
      pc.vSwizzleU32x4(f.corxCory, f.corxCory, swizzle4(1, 0, 1, 0));
    } else {
      // [MaxY|MaxY|MaxX|MaxX]
      pc.vSwizzleU32x4(f.maxxMaxy, f.minxMiny, swizzle4(3, 3, 2, 2));
      // [MinY|MinY|MinX|MinX]
      pc.vSwizzleU32x4(f.minxMiny, f.minxMiny, swizzle4(1, 1, 0, 0));
      // [CorY|CorY|CorX|CorX]
      pc.vSwizzleU32x4(f.corxCory, f.corxCory, swizzle4(1, 1, 0, 0));
    }

    if (isOptimized) {
      pc.vBroadcastU32(f.vAddrMul,
          memPtr(fn.fetchData, layout.pattern('affine.addr_mul16')));
    } else {
      pc.vBroadcastU64(f.vAddrMul,
          memPtr(fn.fetchData, layout.pattern('affine.addr_mul32')));
    }

    if (isRectFill) {
      advancePxPy(f.txTy, x!);
      normalizePxPy(f.txTy);
    }
  }

  @override
  void _finiPart() {}

  // bl::Pipeline::JIT::FetchAffinePatternPart - Advance
  // ===================================================

  @override
  void advanceY() {
    pc.vAddI64(f.txTy, f.txTy, f.yxYy);

    if (isRectFill) normalizePxPy(f.txTy);
  }

  @override
  void startAtX(BaseReg? x) {
    if (isRectFill) {
      pc.vMov(f.pxPy, f.txTy);
    } else {
      // Similar to `advance_px_py()`, however, we don't need a temporary
      // here...
      pc.sMovU32(f.pxPy, x!.r32);
      pc.vSwizzleU32x4(f.pxPy, f.pxPy, swizzle4(1, 0, 1, 0));
      pc.vMulU64LoU32(f.pxPy, f.xxXy, f.pxPy);
      pc.vAddI64(f.pxPy, f.pxPy, f.txTy);

      normalizePxPy(f.pxPy);
    }

    if (pixelGranularity > 1) enterN();
  }

  @override
  void advanceX(BaseReg? x, BaseReg? diff) {
    assert(!isRectFill);

    if (pixelGranularity > 1) leaveN();

    advancePxPy(f.pxPy, diff!);
    normalizePxPy(f.pxPy);

    if (pixelGranularity > 1) enterN();
  }

  void advancePxPy(BaseReg pxPy, BaseReg i) {
    final t = pc.newVec128('@t');

    pc.sMovU32(t, i.r32);
    pc.vSwizzleU32x4(t, t, swizzle4(1, 0, 1, 0));
    pc.vMulU64LoU32(t, f.xxXy, t);
    pc.vAddI64(pxPy, pxPy, t);
  }

  void normalizePxPy(BaseReg pxPy) {
    final v0 = pc.newVec128('v0');

    pc.vZeroI(v0);
    pc.xModI64HIxDouble(pxPy, pxPy, f.twTh);
    pc.vCmpGtI32(v0, v0, pxPy);
    pc.vAndI32(v0, v0, f.rxRy);
    pc.vAddI32(pxPy, pxPy, v0);

    pc.vCmpGtI32(v0, pxPy, f.oxOy);
    pc.vAndI32(v0, v0, f.rxRy);
    pc.vSubI32(pxPy, pxPy, v0);
  }

  void clampVecIdx32(BaseReg dst, BaseReg src, ClampStep step) {
    switch (step) {
      // Step A - Handle a possible underflow (PAD).
      //
      // We know that `minx_miny` can contain these values (per vector
      // element):
      //
      //   a) `minx_miny == 0`         to handle PAD case.
      //   b) `minx_miny == INT32_MIN` to handle REPEAT & REFLECT cases.
      //
      // This means that we either clamp to zero if `src` is negative and
      // `minx_miny == 0` or we don't clamp at all in case that
      // `minx_miny == INT32_MIN`. This means that we don't need a pure
      // `PMAXSD` replacement in pure SSE2 mode, just something that works for
      // the mentioned cases.
      case ClampStep.kClampStepA_NN:
      case ClampStep.kClampStepA_BI:
        if (pc.isX86Family && !pc.hasSse41) {
          if (dst.id == src.id) {
            final tmp = pc.newVec128('f.vIdxPad');
            pc.vMov(tmp, src);
            // `-1` if `src` is greater than `minx_miny`.
            pc.vCmpGtI32(dst, dst, f.minxMiny);
            pc.vAndI32(dst, dst, tmp); // Changes `dst` to `0` if clamped.
          } else {
            pc.vMov(dst, src);
            // `-1` if `src` is greater than `minx_miny`.
            pc.vCmpGtI32(dst, dst, f.minxMiny);
            pc.vAndI32(dst, dst, src); // Changes `dst` to `0` if clamped.
          }
          break;
        }

        pc.vMaxI32(dst, src, f.minxMiny);

      // Step B - Handle a possible overflow (PAD | Bilinear overflow).
      case ClampStep.kClampStepB_NN:
      case ClampStep.kClampStepB_BI:
        // Always performed on the same register.
        assert(dst.id == src.id);

        // TODO: [JIT] OPTIMIZATION: AVX-512 masking seems slower than AVX2.
        // if (pc->has_avx512()) {
        //   x86::KReg k = cc->new_kw("f.kTmp");
        //   cc->vpcmpgtd(k, dst, f->maxx_maxy);
        //   cc->k(k).vmovdqa32(dst, f->corx_cory);
        // }

        if (pc.isX86Family && !pc.hasSse41) {
          // Blend(a, b, cond) == a ^ ((a ^ b) &  cond)
          //                   == b ^ ((a ^ b) & ~cond)
          final tmp = pc.newVec128('f.v_tmp');
          pc.vXorI32(tmp, dst, f.corxCory);
          pc.vCmpGtI32(dst, dst, f.maxxMaxy);
          pc.vAndnI32(dst, dst, tmp);
          pc.vXorI32(dst, dst, f.corxCory);
          break;
        }

        final tmp = pc.newVec128('f.v_tmp');
        pc.vCmpGtI32(tmp, dst, f.maxxMaxy);
        pc.vBlendvU8(dst, dst, f.corxCory, tmp);

      // Step C - Handle a possible reflection (RoR).
      case ClampStep.kClampStepC_NN:
      case ClampStep.kClampStepC_BI:
        // Always performed on the same register.
        assert(dst.id == src.id);

        final tmp = pc.newVec128('f.vIdxRoR');
        pc.vSraiI32(tmp, dst, 31);
        pc.vXorI32(dst, dst, tmp);
    }
  }

  // bl::Pipeline::JIT::FetchAffinePatternPart - Fetch
  // =================================================

  @override
  void enterN() {
    final vMsk0 = pc.newVec128('vMsk0');

    pc.vAddI64(f.qxQy, f.pxPy, f.xxXy);
    pc.vCmpGtI32(vMsk0, f.qxQy, f.oxOy);
    pc.vAndI32(vMsk0, vMsk0, f.rxRy);
    pc.vSubI32(f.qxQy, f.qxQy, vMsk0);
  }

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

        switch (fetchType) {
          case FetchType.kPatternAffineNNAny:
            final texPtr = pc.newGpz('tex_ptr');
            final texOff = pc.newGpz('tex_off');

            final vIdx = f.vIdx;
            final vMsk = pc.newVec128('v_msk');

            clampVecIdx32(vIdx, f.pxPy, ClampStep.kClampStepA_NN);
            clampVecIdx32(vIdx, vIdx, ClampStep.kClampStepB_NN);
            clampVecIdx32(vIdx, vIdx, ClampStep.kClampStepC_NN);
            pc.vAddI64(f.pxPy, f.pxPy, f.xxXy);

            final iExt = IndexExtractor(pc);
            iExt.begin(IndexExtractor.kTypeUInt32, vIdx);
            iExt.extract(texPtr, 3);
            iExt.extract(texOff, 1);

            pc.vCmpGtI32(vMsk, f.pxPy, f.oxOy);
            pc.mul(texPtr, texPtr, f.stride);
            pc.vAndI32(vMsk, vMsk, f.rxRy);
            pc.vSubI32(f.pxPy, f.pxPy, vMsk);
            pc.add(texPtr, texPtr, f.srctop);

            fetchPixel(pc, p, flags, fetchInfo,
                memPtrIndex(texPtr, texOff, _idxShift));
            satisfyPixels(pc, p, flags);

          case FetchType.kPatternAffineNNOpt:
            final texPtr = pc.newGpz('tex_ptr');
            final vIdx = f.vIdx;
            final vMsk = pc.newVec128('v_msk');

            pc.vSwizzleU32x4(vIdx, f.pxPy, swizzle4(3, 1, 3, 1));
            pc.vPacksI32I16(vIdx, vIdx, vIdx);
            pc.vMaxI16(vIdx, vIdx, f.minxMiny);
            pc.vMinI16(vIdx, vIdx, f.maxxMaxy);

            pc.vSraiI16(vMsk, vIdx, 15);
            pc.vXorI32(vIdx, vIdx, vMsk);

            pc.vAddI64(f.pxPy, f.pxPy, f.xxXy);
            pc.vMhaddI16ToI32(vIdx, vIdx, f.vAddrMul);

            pc.vCmpGtI32(vMsk, f.pxPy, f.oxOy);
            pc.vAndI32(vMsk, vMsk, f.rxRy);
            pc.vSubI32(f.pxPy, f.pxPy, vMsk);
            pc.sMovU32(texPtr.r32, vIdx);
            pc.add(texPtr, texPtr, f.srctop);

            fetchPixel(pc, p, flags, fetchInfo, memPtr(texPtr));
            satisfyPixels(pc, p, flags);

          case FetchType.kPatternAffineBIAny:
            if (isAlphaFetch) {
              final vIdx = pc.newVec128('v_idx');
              final vMsk = pc.newVec128('v_msk');
              final vWeights = pc.newVec128('v_weights');

              pc.vSwizzleU32x4(vIdx, f.pxPy, swizzle4(3, 3, 1, 1));
              pc.vSubI32(vIdx, vIdx,
                  pc.simdConstSimilarTo(ct.p_FFFFFFFF00000000, Bcst.kNA, vIdx));

              pc.vSwizzleLoU16x4(vWeights, f.pxPy, swizzle4(1, 1, 1, 1));
              clampVecIdx32(vIdx, vIdx, ClampStep.kClampStepA_BI);

              pc.vAddI64(f.pxPy, f.pxPy, f.xxXy);
              clampVecIdx32(vIdx, vIdx, ClampStep.kClampStepB_BI);

              pc.vCmpGtI32(vMsk, f.pxPy, f.oxOy);
              pc.vSwizzleHiU16x4(vWeights, vWeights, swizzle4(1, 1, 1, 1));

              pc.vAndI32(vMsk, vMsk, f.rxRy);
              pc.vSrliU16(vWeights, vWeights, 8);

              pc.vSubI32(f.pxPy, f.pxPy, vMsk);
              pc.vXorI32(
                  vWeights,
                  vWeights,
                  pc.simdConstSimilarTo(
                      ct.p_FFFF0000FFFF0000, Bcst.k32, vWeights));

              clampVecIdx32(vIdx, vIdx, ClampStep.kClampStepC_BI);
              pc.vAddU16(
                  vWeights,
                  vWeights,
                  pc.simdConstSimilarTo(
                      ct.p_0101000001010000, Bcst.kNA, vWeights));

              final pixA = pc.newVec128('pixA');
              filterBilinearA8_1x(pc, pixA, f.srctop, f.stride, fetchInfo,
                  _idxShift, vIdx, vWeights);

              xAssignUnpackedAlphaValues(pc, p, flags, pixA);
              satisfyPixels(pc, p, flags);
            } else if (p.isRGBA32) {
              final vIdx = pc.newVec128('v_idx');
              final vMsk = pc.newVec128('v_msk');
              final vWeights = pc.newVec128('v_weights');

              pc.vSwizzleU32x4(vIdx, f.pxPy, swizzle4(3, 3, 1, 1));
              pc.vSubI32(vIdx, vIdx,
                  pc.simdConstSimilarTo(ct.p_FFFFFFFF00000000, Bcst.kNA, vIdx));

              if (pc.isX86Family && !pc.hasSsse3) {
                pc.vSwizzleU16x4(vWeights, f.pxPy, swizzle4(1, 1, 1, 1));
                pc.vSrliU16(vWeights, vWeights, 8);
              } else {
                pc.vSwizzlevU8(
                    vWeights,
                    f.pxPy,
                    pc.simdConstSimilarTo(
                        ct.swizu8_xxxx1xxxxxxx0xxx_to_z1z1z1z1z0z0z0z0,
                        Bcst.kNA,
                        vWeights));
              }

              pc.vAddI64(f.pxPy, f.pxPy, f.xxXy);
              clampVecIdx32(vIdx, vIdx, ClampStep.kClampStepA_BI);
              pc.vXorI64(
                  vWeights,
                  vWeights,
                  pc.simdConstSimilarTo(
                      ct.p_FFFFFFFF00000000, Bcst.k64, vWeights));
              pc.vCmpGtI32(vMsk, f.pxPy, f.oxOy);

              clampVecIdx32(vIdx, vIdx, ClampStep.kClampStepB_BI);
              pc.vAndI32(vMsk, vMsk, f.rxRy);

              pc.vAddU16(
                  vWeights,
                  vWeights,
                  pc.simdConstSimilarTo(
                      ct.p_0101010100000000, Bcst.kNA, vWeights));
              pc.vSubI32(f.pxPy, f.pxPy, vMsk);
              clampVecIdx32(vIdx, vIdx, ClampStep.kClampStepC_BI);

              p.uc.init([pc.newVec128('pix0')]);
              filterBilinearArgb32_1x(
                  pc, p.uc[0], f.srctop, f.stride, vIdx, vWeights);
              satisfyPixels(pc, p, flags);
            }

          case FetchType.kPatternAffineBIOpt:
            // TODO: [JIT] OPTIMIZATION: Not used at the moment.
            break;

          default:
            throw StateError('not reached');
        }

      case 4:
        switch (fetchType) {
          case FetchType.kPatternAffineNNAny:
            final fCtx = FetchContext(pc, p, 4, flags, fetchInfo);
            final iExt = IndexExtractor(pc);

            final texPtr0 = pc.newGpz('texPtr0');
            final texOff0 = pc.newGpz('texOff0');
            final texPtr1 = pc.newGpz('texPtr1');
            final texOff1 = pc.newGpz('texOff1');

            final vIdx0 = pc.newVec128('vIdx0');
            final vIdx1 = pc.newVec128('vIdx1');
            final vMsk0 = pc.newVec128('vMsk0');
            final vMsk1 = pc.newVec128('vMsk1');

            pc.vInterleaveShuffleU32x4(
                vIdx0, f.pxPy, f.qxQy, swizzle4(3, 1, 3, 1));
            pc.vAddI64(f.pxPy, f.pxPy, f.xx2Xy2);

            clampVecIdx32(vIdx0, vIdx0, ClampStep.kClampStepA_NN);
            pc.vAddI64(f.qxQy, f.qxQy, f.xx2Xy2);

            clampVecIdx32(vIdx0, vIdx0, ClampStep.kClampStepB_NN);
            pc.vCmpGtI32(vMsk0, f.pxPy, f.oxOy);
            clampVecIdx32(vIdx0, vIdx0, ClampStep.kClampStepC_NN);

            pc.vCmpGtI32(vMsk1, f.qxQy, f.oxOy);
            pc.vAndI32(vMsk0, vMsk0, f.rxRy);
            pc.vAndI32(vMsk1, vMsk1, f.rxRy);
            pc.vSubI32(f.pxPy, f.pxPy, vMsk0);
            pc.vSubI32(f.qxQy, f.qxQy, vMsk1);

            iExt.begin(IndexExtractor.kTypeUInt32, vIdx0);
            pc.vInterleaveShuffleU32x4(
                vIdx1, f.pxPy, f.qxQy, swizzle4(3, 1, 3, 1));
            iExt.extract(texPtr0, 1);
            iExt.extract(texOff0, 0);

            clampVecIdx32(vIdx1, vIdx1, ClampStep.kClampStepA_NN);
            clampVecIdx32(vIdx1, vIdx1, ClampStep.kClampStepB_NN);

            iExt.extract(texPtr1, 3);
            iExt.extract(texOff1, 2);

            pc.mul(texPtr0, texPtr0, f.stride);
            pc.mul(texPtr1, texPtr1, f.stride);

            clampVecIdx32(vIdx1, vIdx1, ClampStep.kClampStepC_NN);
            pc.vAddI64(f.pxPy, f.pxPy, f.xx2Xy2);
            pc.vAddI64(f.qxQy, f.qxQy, f.xx2Xy2);

            pc.add(texPtr0, texPtr0, f.srctop);
            pc.add(texPtr1, texPtr1, f.srctop);
            iExt.begin(IndexExtractor.kTypeUInt32, vIdx1);

            fCtx.fetchPixel(memPtrIndex(texPtr0, texOff0, _idxShift));
            iExt.extract(texPtr0, 1);
            iExt.extract(texOff0, 0);

            pc.vCmpGtI32(vMsk0, f.pxPy, f.oxOy);
            pc.vCmpGtI32(vMsk1, f.qxQy, f.oxOy);

            fCtx.fetchPixel(memPtrIndex(texPtr1, texOff1, _idxShift));
            iExt.extract(texPtr1, 3);
            iExt.extract(texOff1, 2);
            pc.mul(texPtr0, texPtr0, f.stride);

            pc.vAndI32(vMsk0, vMsk0, f.rxRy);
            pc.vAndI32(vMsk1, vMsk1, f.rxRy);

            pc.mul(texPtr1, texPtr1, f.stride);
            pc.vSubI32(f.pxPy, f.pxPy, vMsk0);

            pc.add(texPtr0, texPtr0, f.srctop);
            pc.add(texPtr1, texPtr1, f.srctop);
            fCtx.fetchPixel(memPtrIndex(texPtr0, texOff0, _idxShift));

            pc.vSubI32(f.qxQy, f.qxQy, vMsk1);
            fCtx.fetchPixel(memPtrIndex(texPtr1, texOff1, _idxShift));
            fCtx.end();

            satisfyPixels(pc, p, flags);

          case FetchType.kPatternAffineNNOpt:
            final vIdx = f.vIdx;
            final vMsk0 = pc.newVec128('vMsk0');
            final vMsk1 = pc.newVec128('vMsk1');

            pc.vInterleaveShuffleU32x4(
                vIdx, f.pxPy, f.qxQy, swizzle4(3, 1, 3, 1));
            pc.vAddI64(f.pxPy, f.pxPy, f.xx2Xy2);
            pc.vAddI64(f.qxQy, f.qxQy, f.xx2Xy2);

            pc.vCmpGtI32(vMsk0, f.pxPy, f.oxOy);
            pc.vCmpGtI32(vMsk1, f.qxQy, f.oxOy);

            pc.vAndI32(vMsk0, vMsk0, f.rxRy);
            pc.vAndI32(vMsk1, vMsk1, f.rxRy);

            pc.vSubI32(f.pxPy, f.pxPy, vMsk0);
            pc.vSubI32(f.qxQy, f.qxQy, vMsk1);

            pc.vInterleaveShuffleU32x4(
                vMsk0, f.pxPy, f.qxQy, swizzle4(3, 1, 3, 1));
            pc.vPacksI32I16(vIdx, vIdx, vMsk0);

            pc.vMaxI16(vIdx, vIdx, f.minxMiny);
            pc.vMinI16(vIdx, vIdx, f.maxxMaxy);

            pc.vSraiI16(vMsk0, vIdx, 15);
            pc.vXorI32(vIdx, vIdx, vMsk0);

            pc.vMhaddI16ToI32(vIdx, vIdx, f.vAddrMul);
            gatherPixels(pc, p, 4, flags, fetchInfo, memPtr(f.srctop), vIdx, 0,
                IndexLayout.kUInt32, gatherMode, (step) {
              switch (step) {
                case 0:
                  pc.vAddI64(f.pxPy, f.pxPy, f.xx2Xy2);
                  pc.vAddI64(f.qxQy, f.qxQy, f.xx2Xy2);
                case 1:
                  pc.vCmpGtI32(vMsk0, f.pxPy, f.oxOy);
                  pc.vCmpGtI32(vMsk1, f.qxQy, f.oxOy);
                case 2:
                  pc.vAndI32(vMsk0, vMsk0, f.rxRy);
                  pc.vAndI32(vMsk1, vMsk1, f.rxRy);
                case 3:
                  pc.vSubI32(f.pxPy, f.pxPy, vMsk0);
                  pc.vSubI32(f.qxQy, f.qxQy, vMsk1);
                default:
                  break;
              }
            });

            satisfyPixels(pc, p, flags);

          default:
            throw StateError('not reached');
        }

      default:
        throw StateError('not reached');
    }
  }
}

/// `IntOps::ctz()` of a non-zero 32-bit value.
int _ctz32(int x) {
  var n = 0;
  while ((x & 1) == 0) {
    x >>= 1;
    n++;
  }
  return n;
}
