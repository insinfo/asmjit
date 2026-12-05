// Port of blend2d/pipeline/jit/fetchutilsinlineloops_p.h and
// fetchutilsinlineloops.cpp (namespace `FetchUtils`).

part of 'jit.dart';

// Memory operand helpers (upstream mutates `Mem` in place)
// --------------------------------------------------------

/// `m.has_offset()`.
bool _ilMemHasOffset(BaseMem m) => m.displacement != 0;

/// `m.set_offset_mode(OffsetMode::kPostIndex); m.set_offset_lo32(off)`
/// (AArch64).
BaseMem _ilMemPostIndex(BaseMem m, int off) {
  final a = m as A64Mem;
  return A64Mem.raw(
      base: a.base,
      displacement: off,
      index: a.index,
      shift: a.shift,
      addrMode: A64AddrMode.postIndex,
      size: a.size,
      extend: a.extend,
      label: a.label,
      regHome: a.regHome);
}

/// `m.base_reg().as<Gp>()`.
BaseReg _ilMemBase(BaseMem m) => m.base!;

// bl::Pipeline::JIT::FetchUtils - FillSpan & FillRect Loops
// =========================================================

void _emitMemFillSequence(PipeCompiler pc, BaseMem dPtr, BaseReg sVec,
    int numBytes, AdvanceMode advanceMode) {
  var n = numBytes;

  if (pc.isX86Family) {
    if (sVec.size > 32 && n <= 32) sVec = sVec.ymm;

    if (sVec.size > 16 && n <= 16) sVec = sVec.xmm;

    final vecSize = sVec.size;
    for (var i = 0; i < n; i += vecSize) {
      pc.vStoreuvec(dPtr, sVec);
      dPtr = dPtr.cloneAdjusted(vecSize);
    }

    if (advanceMode == AdvanceMode.kAdvance) {
      final dPtrBase = _ilMemBase(dPtr);
      pc.add(dPtrBase, dPtrBase, numBytes);
    }
  } else {
    final cc = pc.a64cc;

    final postIndex =
        advanceMode == AdvanceMode.kAdvance && !_ilMemHasOffset(dPtr);
    if (postIndex) {
      dPtr = _ilMemPostIndex(dPtr, dPtr.displacement);
    }

    while (n >= 32) {
      if (postIndex) dPtr = _ilMemPostIndex(dPtr, 32);

      cc.stp(sVec, sVec, dPtr as A64Mem);
      if (!postIndex) dPtr = dPtr.cloneAdjusted(32);

      n -= 32;
    }

    for (var count = 16; count != 0; count >>= 1) {
      if (n >= count) {
        final v = sVec;

        if (postIndex) {
          dPtr = _ilMemPostIndex(dPtr, count);
        }

        pc.vStoreIany(dPtr, v, count, Alignment.byte1);
        if (!postIndex) dPtr = dPtr.cloneAdjusted(count);

        n -= count;
      }
    }

    // In case that any of the two pointers had an offset, we have to advance
    // here...
    if (advanceMode == AdvanceMode.kAdvance && !postIndex) {
      final dPtrBase = _ilMemBase(dPtr);
      pc.add(dPtrBase, dPtrBase, numBytes);
    }
  }
}

/// `FetchUtils::inline_fill_span_loop()`.
void inlineFillSpanLoop(PipeCompiler pc, BaseReg dst, BaseReg src, BaseReg i,
    int mainLoopSize, int itemSize, int itemGranularity) {
  assert(itemSize > 0 && (itemSize & (itemSize - 1)) == 0);
  assert(itemSize <= 16);

  final granularityInBytes = itemSize * itemGranularity;
  final mainStepInItems = mainLoopSize ~/ itemSize;

  assert(granularityInBytes > 0 &&
      (granularityInBytes & (granularityInBytes - 1)) == 0);
  assert(mainStepInItems * itemSize == mainLoopSize);

  assert(mainLoopSize >= 16);
  assert(mainLoopSize >= granularityInBytes);

  int k;
  final vecSize = src.size;

  // Granularity >= 16 Bytes
  // -----------------------

  if (granularityInBytes >= 16) {
    final L_End = pc.newLabel();

    // MainLoop
    // --------

    {
      final L_MainIter = pc.newLabel();
      final L_MainSkip = pc.newLabel();

      pc.j(L_MainSkip, subC(i, mainStepInItems));
      pc.bind(L_MainIter);
      _emitMemFillSequence(
          pc, memPtr(dst), src, mainLoopSize, AdvanceMode.kAdvance);
      pc.j(L_MainIter, subNc(i, mainStepInItems));

      pc.bind(L_MainSkip);
      pc.j(L_End, addZ(i, mainStepInItems));
    }

    // TailLoop / TailSequence
    // -----------------------

    if (mainLoopSize * 2 > granularityInBytes) {
      final L_TailIter = pc.newLabel();

      pc.bind(L_TailIter);
      _emitMemFillSequence(
          pc, memPtr(dst), src, granularityInBytes, AdvanceMode.kAdvance);
      pc.j(L_TailIter, subNz(i, itemGranularity));
    } else if (mainLoopSize * 2 == granularityInBytes) {
      _emitMemFillSequence(
          pc, memPtr(dst), src, granularityInBytes, AdvanceMode.kAdvance);
    }

    pc.bind(L_End);
    return;
  }

  // Granularity == 4 Bytes
  // ----------------------

  if (granularityInBytes == 4) {
    assert(itemSize <= 4);

    final sizeShift = _ctz32(itemSize);
    final alignPattern = ((vecSize - 1) * itemSize) & (vecSize - 1);

    final oneStepInItems = 4 >> sizeShift;
    final tailStepInItems = 16 >> sizeShift;

    if (vecSize >= 32) {
      // Make `i` contain the number of 32-bit units to fill.
      final iPtr = i.cloneAs(dst);
      if (itemSize != 4) pc.shr(i, i, 2 - sizeShift);

      if (pc.isX86Family &&
          pc.hasMaskedAccessOf(4) &&
          pc.hasCpuHint(CpuHints.kVecMaskedStore)) {
        final L_MainIter = pc.newLabel();
        final L_MainSkip = pc.newLabel();
        final L_TailIter = pc.newLabel();
        final L_TailSkip = pc.newLabel();
        final L_End = pc.newLabel();

        pc.j(L_MainSkip, subC(iPtr, vecSize));

        pc.bind(L_MainIter);
        _emitMemFillSequence(
            pc, memPtr(dst), src, vecSize * 4, AdvanceMode.kAdvance);
        pc.j(L_MainIter, subNc(iPtr, vecSize));

        pc.bind(L_MainSkip);
        pc.j(L_TailSkip, addS(iPtr, vecSize - vecSize ~/ 4));

        pc.bind(L_TailIter);
        _emitMemFillSequence(
            pc, memPtr(dst), src, vecSize, AdvanceMode.kAdvance);
        pc.j(L_TailIter, subNc(iPtr, vecSize ~/ 4));

        pc.bind(L_TailSkip);
        pc.j(L_End, addZ(iPtr, vecSize ~/ 4));

        final predicate =
            PixelPredicate.of(vecSize ~/ 4, PredicateFlags.kNeverFull, i);
        pc.vStorePredicatedU32(memPtr(dst), src, vecSize ~/ 4, predicate);

        pc.lea(dst, memPtrIndex(dst, iPtr, 2));
        pc.bind(L_End);
      } else {
        final L_LargeIter = pc.newLabel();
        final L_SmallIter = pc.newLabel();
        final L_SmallCheck = pc.newLabel();
        final L_TinyCase16 = pc.newLabel();
        final L_TinyCase8 = pc.newLabel();
        final L_TinyCase4 = pc.newLabel();
        final L_TinyCase2 = pc.newLabel();
        final L_End = pc.newLabel();

        pc.j(vecSize == 64 ? L_TinyCase16 : L_TinyCase8,
            subC(iPtr, vecSize ~/ 4));
        pc.j(L_SmallIter, ucmpLt(iPtr, vecSize));

        // Align to a vec_size, but keep two LSB bits in case the alignment is
        // unfixable.
        pc.vStoreuvec(memPtr(dst), src);
        pc.add(dst, dst, vecSize);
        pc.lea(iPtr, memPtrIndex(dst, iPtr, 2));
        pc.and_(dst, dst, -vecSize | 0x3);
        pc.sub(iPtr, iPtr, dst);
        pc.sar(iPtr, iPtr, 2);
        pc.sub(iPtr, iPtr, vecSize);

        pc.bind(L_LargeIter);
        _emitMemFillSequence(
            pc, memPtr(dst), src, vecSize * 4, AdvanceMode.kAdvance);
        pc.j(L_LargeIter, subUgt(iPtr, vecSize));

        pc.add(iPtr, iPtr, vecSize);
        pc.j(L_SmallCheck);

        pc.bind(L_SmallIter);
        pc.vStoreuvec(memPtr(dst), src);
        pc.add(dst, dst, vecSize);
        pc.bind(L_SmallCheck);
        pc.j(L_SmallIter, subUgt(iPtr, vecSize ~/ 4));

        pc.addExt(dst, dst, iPtr, 4, vecSize);
        pc.vStoreuvec(memPtr(dst, -vecSize), src);
        pc.j(L_End);

        if (vecSize == 64) {
          pc.bind(L_TinyCase16);
          pc.j(L_TinyCase8, btZ(i, 3));
          pc.vStoreu256(memPtr(dst), src);
          pc.add(dst, dst, 32);
        }

        pc.bind(L_TinyCase8);
        pc.j(L_TinyCase4, btZ(i, 2));
        pc.vStoreu128(memPtr(dst), src);
        pc.add(dst, dst, 16);

        pc.bind(L_TinyCase4);
        pc.j(L_TinyCase2, btZ(i, 1));
        pc.vStoreu64(memPtr(dst), src);
        pc.add(dst, dst, 8);

        pc.bind(L_TinyCase2);
        pc.and_(i, i, 0x1);
        pc.shl(i, i, 2);
        pc.add(dst, dst, iPtr);
        pc.vStorea32(memPtr(dst, -4), src);

        pc.bind(L_End);
      }
    } else {
      final L_Finalize = pc.newLabel();
      final L_End = pc.newLabel();

      // Preparation / Alignment
      // -----------------------

      {
        pc.j(L_Finalize, ucmpLt(i, oneStepInItems * (vecSize ~/ 4)));

        final iPtr = i.cloneAs(dst);
        if (sizeShift != 0) pc.shl(iPtr, iPtr, sizeShift);
        pc.add(iPtr, iPtr, dst);

        pc.vStoreuvec(memPtr(dst), src);

        pc.add(dst, dst, src.size);
        pc.and_(dst, dst, -1 ^ alignPattern);

        if (sizeShift == 0) {
          pc.j(L_End, subZ(iPtr, dst));
        } else {
          pc.sub(iPtr, iPtr, dst);
          pc.j(L_End, shrZ(iPtr, sizeShift));
        }
      }

      // MainLoop
      // --------

      {
        final L_MainIter = pc.newLabel();
        final L_MainSkip = pc.newLabel();

        pc.j(L_MainSkip, subC(i, mainStepInItems));

        pc.bind(L_MainIter);
        _emitMemFillSequence(
            pc, memPtr(dst), src.v128, mainLoopSize, AdvanceMode.kAdvance);
        pc.j(L_MainIter, subNc(i, mainStepInItems));

        pc.bind(L_MainSkip);
        pc.j(L_End, addZ(i, mainStepInItems));
      }

      // TailLoop / TailSequence
      // -----------------------

      if (mainLoopSize > vecSize * 2) {
        final L_TailIter = pc.newLabel();
        final L_TailSkip = pc.newLabel();

        pc.j(L_TailSkip, subC(i, tailStepInItems));

        pc.bind(L_TailIter);
        pc.vStoreavec(memPtr(dst), src);
        pc.add(dst, dst, vecSize);
        pc.j(L_TailIter, subNc(i, tailStepInItems));

        pc.bind(L_TailSkip);
        pc.j(L_End, addZ(i, tailStepInItems));
      } else if (mainLoopSize >= vecSize * 2) {
        pc.j(L_Finalize, ucmpLt(i, tailStepInItems));

        pc.vStoreavec(memPtr(dst), src);
        pc.add(dst, dst, vecSize);
        pc.j(L_End, subZ(i, tailStepInItems));
      }

      // Finalize
      // --------

      {
        final L_Store1 = pc.newLabel();

        pc.bind(L_Finalize);
        pc.j(L_Store1, ucmpLt(i, 8 ~/ itemSize));

        pc.vStoreu64(memPtr(dst), src);
        pc.add(dst, dst, 8);
        pc.j(L_End, subZ(i, 8 ~/ itemSize));

        pc.bind(L_Store1);
        pc.vStorea32(memPtr(dst), src);
        pc.add(dst, dst, 4);
      }

      pc.bind(L_End);
    }

    return;
  }

  // Granularity == 1 Byte
  // ---------------------

  if (granularityInBytes == 1) {
    assert(itemSize == 1);

    final L_Finalize = pc.newLabel();
    final L_End = pc.newLabel();

    // Preparation / Alignment
    // -----------------------

    {
      final L_Small = pc.newLabel();
      final L_Large = pc.newLabel();
      final srcGp = pc.newGp32('src_gp');

      pc.j(L_Large, ucmpGt(i, 15));
      pc.sMovU32(srcGp, src);

      pc.bind(L_Small);
      pc.storeU8(memPtr(dst), srcGp);
      pc.inc(dst);
      pc.j(L_Small, subNz(i, 1));
      pc.j(L_End);

      pc.bind(L_Large);
      final iPtr = i.cloneAs(dst);
      pc.add(iPtr, iPtr, dst);

      pc.vStoreu128(memPtr(dst), src);
      pc.add(dst, dst, 16);
      pc.and_(dst, dst, -16);

      pc.j(L_End, subZ(iPtr, dst));
    }

    // MainLoop
    // --------

    {
      final L_MainIter = pc.newLabel();
      final L_MainSkip = pc.newLabel();

      pc.j(L_MainSkip, subC(i, mainLoopSize));

      pc.bind(L_MainIter);
      for (k = 0; k < mainLoopSize; k += 16) {
        pc.vStorea128(memPtr(dst, k), src);
      }
      pc.add(dst, dst, mainLoopSize);
      pc.j(L_MainIter, subNc(i, mainLoopSize));

      pc.bind(L_MainSkip);
      pc.j(L_End, addZ(i, mainLoopSize));
    }

    // TailLoop / TailSequence
    // -----------------------

    if (mainLoopSize > 32) {
      final L_TailIter = pc.newLabel();
      final L_TailSkip = pc.newLabel();

      pc.j(L_TailSkip, subC(i, 16));

      pc.bind(L_TailIter);
      pc.vStorea128(memPtr(dst), src);
      pc.add(dst, dst, 16);
      pc.j(L_TailIter, subNc(i, 16));

      pc.bind(L_TailSkip);
      pc.j(L_End, addZ(i, 16));
    } else if (mainLoopSize >= 32) {
      pc.j(L_Finalize, scmpLt(i, 16));
      // NOTE: Upstream stores at `dst + k`, where `k` is the final value of
      // the main loop counter (`main_loop_size`); kept as upstream.
      pc.vStorea128(memPtr(dst, k), src);
      pc.add(dst, dst, 16);
      pc.j(L_End, subZ(i, 16));
    }

    // Finalize
    // --------

    {
      pc.add(dst, dst, i.cloneAs(dst));
      pc.vStoreu128(memPtr(dst, -16), src);
    }

    pc.bind(L_End);
    return;
  }

  throw StateError('not reached');
}

/// `FetchUtils::inline_fill_rect_loop()`.
///
/// Inlines a whole FillRect loop that uses axis-aligned (AA) coordinates,
/// taking advantage of the width of the rectangle. In many cases the
/// rendering context has to deal with axis aligned rectangles of various
/// sizes. When the width is large it pays off to align the destination
/// pointer, however, when the size is relatively small, it doesn't matter
/// whether the destination pointer is aligned or not, and aligning it
/// explicitly can be a waste of cycles as all the instructions to align it
/// can be much more expensive than few unaligned stores.
///
/// Additionally, when filling a rectangle it pays off to specialize for
/// various widths before we enter the scanline loop, because if we don't do
/// that then each scanline iteration would require to do the same checks
/// again and again. Based on testing if the number of bytes per iteration is
/// less than 192 or 256 (this depends on target architecture and
/// micro-architecture) then it pays off to specialize. Widths larger than 256
/// bytes don't need width specialization and generally benefit from aligning
/// the destination pointer to native vector width.
void inlineFillRectLoop(PipeCompiler pc, BaseReg dstPtr, BaseReg stride,
    BaseReg w, BaseReg h, BaseReg src, int itemSize, Label? end) {
  var L_End = end;
  final L_Width_LE_256 = pc.newLabel();
  final L_Width_LE_192 = pc.newLabel();
  final L_Width_LE_160 = pc.newLabel();
  final L_Width_LE_128 = pc.newLabel();
  final L_Width_LE_96 = pc.newLabel();
  final L_Width_LE_64 = pc.newLabel();
  final L_Width_LE_32 = pc.newLabel();
  final L_Width_LE_16 = pc.newLabel();
  final L_Width_LT_8 = pc.newLabel();

  // Only used if necessary unit size is less than 4 bytes.
  Label? L_Width_LT_4;
  // Only used if necessary unit size is less than 2 bytes.
  Label? L_Width_LT_2;

  assert(itemSize > 0 && (itemSize & (itemSize - 1)) == 0);
  final sizeShift = _ctz32(itemSize);
  final sizeMask = itemSize - 1;

  final storeAlignment = src.size;
  final storeAlignmentMask = storeAlignment - 1;

  L_End ??= pc.newLabel();

  final endIndexA = pc.newGpz('end_index_a');
  final endIndexB = pc.newGpz('end_index_b');
  final src32b = pc.newGp32('src32');

  final src256b = VecArray();
  final src512b = VecArray();
  final srcAlignSize = VecArray();

  if (pc.isX86Family) {
    if (src.isVec128) {
      src256b.init([src, src]);
      src512b.init([src, src, src, src]);
    } else {
      src256b.init([src.ymm]);
      if (src.isVec256) {
        src512b.init([src, src]);
      } else {
        src512b.init([src]);
      }
    }
    src = src.v128;
  } else {
    src256b.init([src, src]);
    src512b.init([src, src, src, src]);
  }

  if (storeAlignment <= 16) {
    srcAlignSize.init([src]);
  } else if (storeAlignment <= 32) {
    srcAlignSize.initFrom(src256b);
  } else {
    srcAlignSize.initFrom(src512b);
  }

  pc.mul(endIndexA.r32, w, itemSize);

  pc.j(L_Width_LE_32, ucmpLe(w, 32 >> sizeShift));
  pc.j(L_Width_LE_256, ucmpLe(w, 256 >> sizeShift));

  // Fill Rect - Width > 256 Bytes
  // -----------------------------

  {
    final L_ScanlineLoop = pc.newLabel();
    final L_ScanlineEnd = pc.newLabel();
    final L_MainLoop = pc.newLabel();
    final L_MainLoop4x = pc.newLabel();
    final L_MainSkip4x = pc.newLabel();

    final dstAligned = pc.newGpz('dst_aligned');
    final i = pc.newGpz('i');

    pc.bind(L_ScanlineLoop);
    pc.add(i, dstPtr, endIndexA);
    pc.add(dstAligned, dstPtr, storeAlignment);
    pc.vStoreuvec(memPtr(dstPtr), srcAlignSize);
    pc.and_(dstAligned, dstAligned, ~(storeAlignmentMask ^ sizeMask));

    if (storeAlignment == 64) {
      pc.vStoreuvec(memPtr(i, -64), src512b);
    } else {
      pc.vStoreuvec(memPtr(i, -32), src256b);
    }

    pc.sub(i, i, dstAligned);
    pc.shr(i, i, storeAlignment == 64 ? 6 : 5);
    pc.j(L_MainSkip4x, subC(i.r32, 4));

    pc.bind(L_MainLoop4x);
    if (storeAlignment == 64) {
      pc.vStoreuvec(memPtr(dstAligned), src512b);
      pc.vStoreuvec(memPtr(dstAligned, 64), src512b);
      pc.vStoreuvec(memPtr(dstAligned, 128), src512b);
      pc.vStoreuvec(memPtr(dstAligned, 192), src512b);
      pc.add(dstAligned, dstAligned, 256);
    } else {
      pc.vStoreuvec(memPtr(dstAligned), src512b);
      pc.vStoreuvec(memPtr(dstAligned, 64), src512b);
      pc.add(dstAligned, dstAligned, 128);
    }
    pc.j(L_MainLoop4x, subNc(i.r32, 4));

    pc.bind(L_MainSkip4x);
    pc.j(L_ScanlineEnd, addZ(i.r32, 4));

    pc.bind(L_MainLoop);
    if (storeAlignment == 64) {
      pc.vStoreuvec(memPtr(dstAligned), src512b);
      pc.add(dstAligned, dstAligned, 64);
    } else {
      pc.vStoreuvec(memPtr(dstAligned), src256b);
      pc.add(dstAligned, dstAligned, 32);
    }
    pc.j(L_MainLoop, subNz(i.r32, 1));

    pc.bind(L_ScanlineEnd);
    pc.add(dstPtr, dstPtr, stride);
    pc.j(L_ScanlineLoop, subNz(h, 1));

    pc.j(L_End);
  }

  // Fill Rect - Width > 192 && Width <= 256 Bytes
  // ---------------------------------------------

  pc.bind(L_Width_LE_256);

  pc.sub(endIndexB, endIndexA, 32);
  pc.sub(endIndexA, endIndexA, 16);

  pc.j(L_Width_LE_128, ucmpLe(w, 128 >> sizeShift));
  pc.j(L_Width_LE_192, ucmpLe(w, 192 >> sizeShift));

  {
    final L_ScanlineLoop = pc.newLabel();
    final dstEnd = pc.newGpz('dst_end');

    pc.bind(L_ScanlineLoop);
    pc.vStoreuvec(memPtr(dstPtr), src512b);
    pc.add(dstEnd, dstPtr, endIndexB);
    pc.vStoreuvec(memPtr(dstPtr, 64), src512b);
    pc.vStoreuvec(memPtr(dstPtr, 128), src512b);
    pc.add(dstPtr, dstPtr, stride);
    pc.vStoreuvec(memPtr(dstEnd, -32), src512b);
    pc.j(L_ScanlineLoop, subNz(h, 1));

    pc.j(L_End);
  }

  // Fill Rect - Width > 160 && Width <= 192 Bytes
  // ---------------------------------------------

  // NOTE: This one was added as it seems that memory store pressure is
  // bottlenecking more than an additional branch, especially if the height
  // is not super small.
  pc.bind(L_Width_LE_192);
  pc.j(L_Width_LE_160, ucmpLe(w, 160 >> sizeShift));

  {
    final L_ScanlineLoop = pc.newLabel();
    final dstEnd = pc.newGpz('dst_end');

    pc.bind(L_ScanlineLoop);
    pc.vStoreuvec(memPtr(dstPtr), src512b);
    pc.add(dstEnd, dstPtr, endIndexB);
    pc.vStoreuvec(memPtr(dstPtr, 64), src512b);
    pc.add(dstPtr, dstPtr, stride);
    pc.vStoreuvec(memPtr(dstEnd, -32), src512b);
    pc.j(L_ScanlineLoop, subNz(h, 1));

    pc.j(L_End);
  }

  // Fill Rect - Width > 128 && Width <= 160 Bytes
  // ---------------------------------------------

  // NOTE: This one was added as it seems that memory store pressure is
  // bottlenecking more than an additional branch, especially if the height
  // is not super small.
  pc.bind(L_Width_LE_160);

  {
    final L_ScanlineLoop = pc.newLabel();
    final dstEnd = pc.newGpz('dst_end');

    pc.bind(L_ScanlineLoop);
    pc.vStoreuvec(memPtr(dstPtr), src512b);
    pc.add(dstEnd, dstPtr, endIndexB);
    pc.vStoreuvec(memPtr(dstPtr, 64), src512b);
    pc.add(dstPtr, dstPtr, stride);
    pc.vStoreuvec(memPtr(dstEnd), src256b);
    pc.j(L_ScanlineLoop, subNz(h, 1));

    pc.j(L_End);
  }

  // Fill Rect - Width > 96 && Width <= 128 Bytes
  // --------------------------------------------

  pc.bind(L_Width_LE_128);
  pc.j(L_Width_LE_64, ucmpLe(w, 64 >> sizeShift));
  pc.j(L_Width_LE_96, ucmpLe(w, 96 >> sizeShift));

  {
    final L_ScanlineLoop2x = pc.newLabel();
    final dstAlt = pc.newGpz('dst_alt');
    final dstEnd = pc.newGpz('dst_end');

    pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
    pc.add(dstEnd, dstPtr, endIndexB);
    pc.vStoreuvec(memPtr(dstPtr, 0), src512b);
    pc.vStoreuvec(memPtr(dstPtr, 64), src256b);
    pc.add(dstPtr, dstPtr, stride);
    pc.vStoreuvec(memPtr(dstEnd), src256b);
    pc.j(L_End, subZ(h, 1));

    pc.bind(L_ScanlineLoop2x);
    pc.add(dstAlt, dstPtr, stride);
    pc.vStoreuvec(memPtr(dstPtr, 0), src512b);
    pc.add(dstEnd, dstPtr, endIndexB);
    pc.vStoreuvec(memPtr(dstPtr, 64), src256b);
    pc.addScaled(dstPtr, stride, 2);
    pc.vStoreuvec(memPtr(dstEnd), src256b);
    pc.add(dstEnd, dstAlt, endIndexB);
    pc.vStoreuvec(memPtr(dstAlt, 0), src512b);
    pc.vStoreuvec(memPtr(dstAlt, 64), src256b);
    pc.vStoreuvec(memPtr(dstEnd), src256b);
    pc.j(L_ScanlineLoop2x, subNz(h, 2));

    pc.j(L_End);
  }

  // Fill Rect - Width > 64 && Width <= 96 Bytes
  // --------------------------------------------

  pc.bind(L_Width_LE_96);

  {
    final L_ScanlineLoop2x = pc.newLabel();
    final dstAlt = pc.newGpz('dst_alt');
    final dstEnd = pc.newGpz('dst_end');

    pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
    pc.add(dstEnd, dstPtr, endIndexB);
    pc.vStoreuvec(memPtr(dstPtr), src512b);
    pc.add(dstPtr, dstPtr, stride);
    pc.vStoreuvec(memPtr(dstEnd), src256b);
    pc.j(L_End, subZ(h, 1));

    pc.bind(L_ScanlineLoop2x);
    pc.add(dstAlt, dstPtr, stride);
    pc.vStoreuvec(memPtr(dstPtr), src512b);
    pc.add(dstEnd, dstPtr, endIndexB);
    pc.addScaled(dstPtr, stride, 2);
    pc.vStoreuvec(memPtr(dstAlt), src512b);
    pc.add(dstAlt, dstAlt, endIndexB);
    pc.vStoreuvec(memPtr(dstEnd), src256b);
    pc.vStoreuvec(memPtr(dstAlt), src256b);
    pc.j(L_ScanlineLoop2x, subNz(h, 2));

    pc.j(L_End);
  }

  // Fill Rect - Width > 32 && Width <= 64 Bytes
  // -------------------------------------------

  pc.bind(L_Width_LE_64);

  {
    final L_ScanlineLoop2x = pc.newLabel();
    final dstAlt = pc.newGpz('dst_alt');

    pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
    pc.vStoreu128(memPtrIndex(dstPtr, endIndexA), src);
    pc.vStoreu128(memPtrIndex(dstPtr, endIndexB), src);
    pc.vStoreuvec(memPtr(dstPtr), src256b);
    pc.add(dstPtr, dstPtr, stride);
    pc.j(L_End, subZ(h, 1));

    pc.bind(L_ScanlineLoop2x);
    pc.add(dstAlt, dstPtr, stride);
    pc.vStoreu128(memPtrIndex(dstPtr, endIndexA), src);
    pc.vStoreu128(memPtrIndex(dstPtr, endIndexB), src);
    pc.vStoreuvec(memPtr(dstPtr), src256b);
    pc.add(dstPtr, dstAlt, stride);
    pc.vStoreu128(memPtrIndex(dstAlt, endIndexA), src);
    pc.vStoreu128(memPtrIndex(dstAlt, endIndexB), src);
    pc.vStoreuvec(memPtr(dstAlt), src256b);
    pc.j(L_ScanlineLoop2x, subNz(h, 2));

    pc.j(L_End);
  }

  // Fill Rect - Width > 16 && Width <= 32 Bytes
  // -------------------------------------------

  pc.bind(L_Width_LE_32);
  pc.j(L_Width_LE_16, ucmpLe(w, 16 >> sizeShift));

  {
    final L_ScanlineLoop2x = pc.newLabel();
    final dstAlt = pc.newGpz('dst_alt');

    pc.sub(endIndexA, endIndexA, 16);

    pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
    pc.vStoreu128(memPtrIndex(dstPtr, endIndexA), src);
    pc.vStoreu128(memPtr(dstPtr), src);
    pc.add(dstPtr, dstPtr, stride);
    pc.j(L_End, subZ(h, 1));

    pc.bind(L_ScanlineLoop2x);
    pc.add(dstAlt, dstPtr, stride);
    pc.vStoreu128(memPtr(dstPtr), src);
    pc.vStoreu128(memPtrIndex(dstPtr, endIndexA), src);
    pc.add(dstPtr, dstAlt, stride);
    pc.vStoreu128(memPtr(dstAlt), src);
    pc.vStoreu128(memPtrIndex(dstAlt, endIndexA), src);
    pc.j(L_ScanlineLoop2x, subNz(h, 2));

    pc.j(L_End);
  }

  // Fill Rect - Width >= 8 && Width <= 16 Bytes
  // ------------------------------------------

  pc.bind(L_Width_LE_16);
  pc.j(L_Width_LT_8, ucmpLt(w, 8 >> sizeShift));

  {
    final L_ScanlineLoop2x = pc.newLabel();
    final dstAlt = pc.newGpz('dst_alt');

    pc.sub(endIndexA, endIndexA, 8);

    pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
    pc.vStoreu64(memPtrIndex(dstPtr, endIndexA), src);
    pc.vStoreu64(memPtr(dstPtr), src);
    pc.add(dstPtr, dstPtr, stride);
    pc.j(L_End, subZ(h, 1));

    pc.bind(L_ScanlineLoop2x);
    pc.add(dstAlt, dstPtr, stride);
    pc.vStoreu64(memPtrIndex(dstPtr, endIndexA), src);
    pc.vStoreu64(memPtr(dstPtr), src);
    pc.add(dstPtr, dstAlt, stride);
    pc.vStoreu64(memPtrIndex(dstAlt, endIndexA), src);
    pc.vStoreu64(memPtr(dstAlt), src);
    pc.j(L_ScanlineLoop2x, subNz(h, 2));

    pc.j(L_End);
  }

  // Fill Rect - Width < 8 Bytes
  // ---------------------------

  if (itemSize <= 4) {
    pc.bind(L_Width_LT_8);
    pc.sMovU32(src32b, src);

    if (itemSize == 4) {
      // We know that if the unit size is 4 bytes or more it's only one item
      // at a time.
      final L_ScanlineLoop2x = pc.newLabel();

      pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
      pc.storeU32(memPtr(dstPtr), src32b);
      pc.add(dstPtr, dstPtr, stride);
      pc.j(L_End, subZ(h, 1));

      pc.bind(L_ScanlineLoop2x);
      pc.storeU32(memPtr(dstPtr), src32b);
      pc.storeU32(memPtrIndex(dstPtr, stride), src32b);
      pc.addExt(dstPtr, dstPtr, stride, 2);
      pc.j(L_ScanlineLoop2x, subNz(h, 2));

      pc.j(L_End);
    } else {
      // Fill Rect - Width >= 4 && Width < 8 Bytes
      final L_ScanlineLoop2x = pc.newLabel();
      L_Width_LT_4 = pc.newLabel();

      final dstAlt = pc.newGpz('dst_alt');

      pc.j(L_Width_LT_4, ucmpLt(w, 4 >> sizeShift));
      pc.sub(endIndexA, endIndexA, 4);

      pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
      pc.storeU32(memPtr(dstPtr), src32b);
      pc.storeU32(memPtrIndex(dstPtr, endIndexA), src32b);
      pc.add(dstPtr, dstPtr, stride);
      pc.j(L_End, subZ(h, 1));

      pc.bind(L_ScanlineLoop2x);
      pc.add(dstAlt, dstPtr, stride);
      pc.storeU32(memPtrIndex(dstPtr, endIndexA), src32b);
      pc.storeU32(memPtr(dstPtr), src32b);
      pc.add(dstPtr, dstAlt, stride);
      pc.storeU32(memPtrIndex(dstAlt, endIndexA), src32b);
      pc.storeU32(memPtr(dstAlt), src32b);
      pc.j(L_ScanlineLoop2x, subNz(h, 2));

      pc.j(L_End);
    }
  }

  // Fill Rect - Width < 4 Bytes
  // ---------------------------

  if (itemSize <= 2) {
    assert(L_Width_LT_4 != null);

    pc.bind(L_Width_LT_4!);

    if (itemSize == 2) {
      // We know that if the unit size is 2 bytes or more it's only one item
      // at a time.
      final L_ScanlineLoop2x = pc.newLabel();

      pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
      pc.storeU16(memPtr(dstPtr), src32b);
      pc.add(dstPtr, dstPtr, stride);
      pc.j(L_End, subZ(h, 1));

      pc.bind(L_ScanlineLoop2x);
      pc.storeU16(memPtr(dstPtr), src32b);
      pc.storeU16(memPtrIndex(dstPtr, stride), src32b);
      pc.addExt(dstPtr, dstPtr, stride, 2);
      pc.j(L_ScanlineLoop2x, subNz(h, 2));

      pc.j(L_End);
    } else {
      // Fill Rect - Width >= 2 && Width < 4 Bytes
      final L_ScanlineLoop2x = pc.newLabel();
      L_Width_LT_2 = pc.newLabel();

      final dstAlt = pc.newGpz('dst_alt');

      pc.j(L_Width_LT_2, ucmpLt(w, 2));
      pc.sub(endIndexA, endIndexA, 2);

      pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
      pc.storeU16(memPtr(dstPtr), src32b);
      pc.storeU16(memPtrIndex(dstPtr, endIndexA), src32b);
      pc.add(dstPtr, dstPtr, stride);
      pc.j(L_End, subZ(h, 1));

      pc.bind(L_ScanlineLoop2x);
      pc.add(dstAlt, dstPtr, stride);
      pc.storeU16(memPtrIndex(dstPtr, endIndexA), src32b);
      pc.storeU16(memPtr(dstPtr), src32b);
      pc.add(dstPtr, dstAlt, stride);
      pc.storeU16(memPtrIndex(dstAlt, endIndexA), src32b);
      pc.storeU16(memPtr(dstAlt), src32b);
      pc.j(L_ScanlineLoop2x, subNz(h, 2));

      pc.j(L_End);
    }
  }

  // Fill Rect - Width < 2 Bytes
  // ---------------------------

  if (itemSize == 1) {
    assert(L_Width_LT_2 != null);

    final L_ScanlineLoop2x = pc.newLabel();

    pc.bind(L_Width_LT_2!);
    pc.j(L_ScanlineLoop2x, testZ(h, 0x1));
    pc.storeU8(memPtr(dstPtr), src32b);
    pc.add(dstPtr, dstPtr, stride);
    pc.j(L_End, subZ(h, 1));

    pc.bind(L_ScanlineLoop2x);
    pc.storeU8(memPtr(dstPtr), src32b);
    pc.storeU8(memPtrIndex(dstPtr, stride), src32b);
    pc.addExt(dstPtr, dstPtr, stride, 2);
    pc.j(L_ScanlineLoop2x, subNz(h, 2));

    pc.j(L_End);
  }

  // Fill Rect - End
  // ---------------

  if (end != null) {
    pc.j(end);
  } else {
    pc.bind(L_End);
  }
}

// bl::Pipeline::JIT::FetchUtils - CopySpan & CopyRect Loops
// =========================================================

void _emitMemCopySequence(
    PipeCompiler pc,
    BaseMem dPtr,
    bool dstAligned,
    BaseMem sPtr,
    bool srcAligned,
    int numBytes,
    BaseReg? fillMask,
    AdvanceMode advanceMode) {
  if (pc.isX86Family) {
    final cc = pc.cc;

    final t = VecArray();

    var n = numBytes ~/ 16;
    const limit = 2;
    pc.newVec128Array(t, math.min(n, limit), 't');

    var fetchInst = pc.hasAvx ? X86InstId.kVmovaps : X86InstId.kMovaps;
    var storeInst = pc.hasAvx ? X86InstId.kVmovaps : X86InstId.kMovaps;

    if (!srcAligned) {
      fetchInst = pc.hasAvx ? X86InstId.kVmovups : X86InstId.kMovups;
    }
    if (!dstAligned) {
      storeInst = pc.hasAvx ? X86InstId.kVmovups : X86InstId.kMovups;
    }

    do {
      int i;
      final count = math.min(n, limit);

      if (pc.hasAvx && fillMask != null) {
        // Shortest code for this use case. AVX allows to read from unaligned
        // memory, so if we use VEC instructions we are generally safe here.
        for (i = 0; i < count; i++) {
          pc.vOrI32(t[i], fillMask, sPtr);
          sPtr = sPtr.cloneAdjusted(16);
        }

        for (i = 0; i < count; i++) {
          cc.inst(storeInst, [dPtr, t[i]]);
          dPtr = dPtr.cloneAdjusted(16);
        }
      } else {
        for (i = 0; i < count; i++) {
          cc.inst(fetchInst, [t[i], sPtr]);
          sPtr = sPtr.cloneAdjusted(16);
        }

        for (i = 0; i < count; i++) {
          if (fillMask != null) pc.vOrI32(t[i], t[i], fillMask);
        }

        for (i = 0; i < count; i++) {
          cc.inst(storeInst, [dPtr, t[i]]);
          dPtr = dPtr.cloneAdjusted(16);
        }
      }

      n -= count;
    } while (n > 0);

    if (advanceMode == AdvanceMode.kAdvance) {
      final sPtrBase = _ilMemBase(sPtr);
      final dPtrBase = _ilMemBase(dPtr);

      pc.add(sPtrBase, sPtrBase, numBytes);
      pc.add(dPtrBase, dPtrBase, numBytes);
    }
  } else {
    final cc = pc.a64cc;
    var n = numBytes;

    final t = VecArray();
    pc.newVec128Array(t, math.min((n + 15) ~/ 16, 4), 't');

    final postIndex = (advanceMode == AdvanceMode.kAdvance) &&
        !_ilMemHasOffset(dPtr) &&
        !_ilMemHasOffset(sPtr);
    if (postIndex) {
      dPtr = _ilMemPostIndex(dPtr, dPtr.displacement);
      sPtr = _ilMemPostIndex(sPtr, sPtr.displacement);
    }

    while (n >= 32) {
      var vecCount = math.min(n ~/ 32, 2) * 2;

      if (postIndex) {
        // Always emit a pair of ldp/stp if we are using post-index as this
        // seems to be faster on many CPUs (the dependency of post-indexing is
        // hidden in this case).
        vecCount = 2;
        dPtr = _ilMemPostIndex(dPtr, 32);
        sPtr = _ilMemPostIndex(sPtr, 32);
      }

      for (var i = 0; i < vecCount; i += 2) {
        cc.ldp(t[i + 0], t[i + 1], sPtr as A64Mem);
        if (!postIndex) {
          sPtr = sPtr.cloneAdjusted(32);
        }
      }

      if (fillMask != null) {
        for (var i = 0; i < vecCount; i++) {
          pc.vOrI32(t[i], t[i], fillMask);
        }
      }

      for (var i = 0; i < vecCount; i += 2) {
        cc.stp(t[i + 0], t[i + 1], dPtr as A64Mem);
        if (!postIndex) {
          dPtr = dPtr.cloneAdjusted(32);
        }
      }

      n -= vecCount * 16;
    }

    for (var count = 16; count != 0; count >>= 1) {
      if (n >= count) {
        final v = t[0];

        if (postIndex) {
          dPtr = _ilMemPostIndex(dPtr, count);
          sPtr = _ilMemPostIndex(sPtr, count);
        }

        pc.vLoadIany(v, sPtr, count, Alignment.byte1);
        if (!postIndex) {
          sPtr = sPtr.cloneAdjusted(count);
        }

        if (fillMask != null) {
          pc.vOrI32(t[0], t[0], fillMask);
        }

        pc.vStoreIany(dPtr, v, count, Alignment.byte1);
        if (!postIndex) {
          dPtr = dPtr.cloneAdjusted(count);
        }

        n -= count;
      }
    }

    // In case that any of the two pointers had an offset, we have to advance
    // here...
    if (advanceMode == AdvanceMode.kAdvance && !postIndex) {
      final sPtrBase = _ilMemBase(sPtr);
      final dPtrBase = _ilMemBase(dPtr);

      pc.add(sPtrBase, sPtrBase, numBytes);
      pc.add(dPtrBase, dPtrBase, numBytes);
    }
  }
}

/// `FetchUtils::inline_copy_span_loop()`.
void inlineCopySpanLoop(PipeCompiler pc, BaseReg dst, BaseReg src, BaseReg i,
    int mainLoopSize, int itemSize, int itemGranularity, int format) {
  assert(itemSize > 0 && (itemSize & (itemSize - 1)) == 0);
  assert(itemSize <= 16);

  final granularityInBytes = itemSize * itemGranularity;
  final mainStepInItems = mainLoopSize ~/ itemSize;

  assert(granularityInBytes > 0 &&
      (granularityInBytes & (granularityInBytes - 1)) == 0);
  assert(mainStepInItems * itemSize == mainLoopSize);

  assert(mainLoopSize >= 16);
  assert(mainLoopSize >= granularityInBytes);

  final t0 = pc.newVec128('t0');
  BaseReg? fillMask;

  if (format == FormatExt.kXRGB32) {
    fillMask = pc.simdVecConstSimilarTo(pc.ct.p_FF000000FF000000, Bcst.k64, t0);
  }

  // Granularity >= 16 Bytes
  // -----------------------

  if (granularityInBytes >= 16) {
    final L_End = pc.newLabel();

    // MainLoop
    // --------

    {
      final L_MainIter = pc.newLabel();
      final L_MainSkip = pc.newLabel();

      pc.j(L_MainSkip, subC(i, mainStepInItems));

      pc.bind(L_MainIter);
      _emitMemCopySequence(pc, memPtr(dst), false, memPtr(src), false,
          mainLoopSize, fillMask, AdvanceMode.kAdvance);
      pc.j(L_MainIter, subNc(i, mainStepInItems));

      pc.bind(L_MainSkip);
      pc.j(L_End, addZ(i, mainStepInItems));
    }

    // TailLoop / TailSequence
    // -----------------------

    if (mainLoopSize * 2 > granularityInBytes) {
      final L_TailIter = pc.newLabel();

      pc.bind(L_TailIter);
      _emitMemCopySequence(pc, memPtr(dst), false, memPtr(src), false,
          granularityInBytes, fillMask, AdvanceMode.kAdvance);
      pc.j(L_TailIter, subNz(i, itemGranularity));
    } else if (mainLoopSize * 2 == granularityInBytes) {
      _emitMemCopySequence(pc, memPtr(dst), false, memPtr(src), false,
          granularityInBytes, fillMask, AdvanceMode.kAdvance);
    }

    pc.bind(L_End);
    return;
  }

  // Granularity == 4 Bytes
  // ----------------------

  if (granularityInBytes == 4) {
    assert(itemSize <= 4);
    final sizeShift = _ctz32(itemSize);
    final alignPattern = (15 * itemSize) & 15;

    final oneStepInItems = 4 >> sizeShift;
    final tailStepInItems = 16 >> sizeShift;

    final L_Finalize = pc.newLabel();
    final L_End = pc.newLabel();

    // Preparation / Alignment
    // -----------------------

    {
      pc.j(L_Finalize, ucmpLt(i, oneStepInItems * 4));

      final iPtr = i.cloneAs(dst);
      pc.vLoadu128(t0, memPtr(src));
      if (sizeShift != 0) pc.shl(iPtr, iPtr, sizeShift);

      pc.add(iPtr, iPtr, dst);
      pc.sub(src, src, dst);
      pc.vStoreu128(memPtr(dst), t0);
      pc.add(dst, dst, 16);
      pc.and_(dst, dst, -1 ^ alignPattern);
      pc.add(src, src, dst);

      if (sizeShift == 0) {
        pc.j(L_End, subZ(iPtr, dst));
      } else {
        pc.sub(iPtr, iPtr, dst);
        pc.j(L_End, shrZ(iPtr, sizeShift));
      }
    }

    // MainLoop
    // --------

    {
      final L_MainIter = pc.newLabel();
      final L_MainSkip = pc.newLabel();

      pc.j(L_MainSkip, subC(i, mainStepInItems));

      pc.bind(L_MainIter);
      _emitMemCopySequence(pc, memPtr(dst), true, memPtr(src), false,
          mainLoopSize, fillMask, AdvanceMode.kAdvance);
      pc.j(L_MainIter, subNc(i, mainStepInItems));

      pc.bind(L_MainSkip);
      pc.j(L_End, addZ(i, mainStepInItems));
    }

    // TailLoop / TailSequence
    // -----------------------

    if (mainLoopSize > 32) {
      final L_TailIter = pc.newLabel();
      final L_TailSkip = pc.newLabel();

      pc.j(L_TailSkip, subC(i, tailStepInItems));

      pc.bind(L_TailIter);
      _emitMemCopySequence(pc, memPtr(dst), true, memPtr(src), false, 16,
          fillMask, AdvanceMode.kAdvance);
      pc.j(L_TailIter, subNc(i, tailStepInItems));

      pc.bind(L_TailSkip);
      pc.j(L_End, addZ(i, tailStepInItems));
    } else if (mainLoopSize >= 32) {
      pc.j(L_Finalize, ucmpLt(i, tailStepInItems));

      _emitMemCopySequence(pc, memPtr(dst), true, memPtr(src), false, 16,
          fillMask, AdvanceMode.kAdvance);
      pc.j(L_End, subZ(i, tailStepInItems));
    }

    // Finalize
    // --------

    {
      final L_Store1 = pc.newLabel();

      pc.bind(L_Finalize);
      pc.j(L_Store1, ucmpLt(i, 8 ~/ itemSize));

      pc.vLoadu64(t0, memPtr(src));
      pc.add(src, src, 8);
      pc.vStoreu64(memPtr(dst), t0);
      pc.add(dst, dst, 8);
      pc.j(L_End, subZ(i, 8 ~/ itemSize));

      pc.bind(L_Store1);
      pc.vLoada32(t0, memPtr(src));
      pc.add(src, src, 4);
      pc.vStorea32(memPtr(dst), t0);
      pc.add(dst, dst, 4);
    }

    pc.bind(L_End);
    return;
  }

  // Granularity == 1 Byte
  // ---------------------

  if (granularityInBytes == 1) {
    assert(itemSize == 1);

    final L_Finalize = pc.newLabel();
    final L_End = pc.newLabel();

    // Preparation / Alignment
    // -----------------------

    {
      final L_Small = pc.newLabel();
      final L_Large = pc.newLabel();

      final iPtr = i.cloneAs(dst);
      final byteVal = pc.newGp32('@byte_val');

      pc.j(L_Large, ucmpGt(i, 15));

      pc.bind(L_Small);
      pc.loadU8(byteVal, memPtr(src));
      pc.inc(src);
      pc.storeU8(memPtr(dst), byteVal);
      pc.inc(dst);
      pc.j(L_Small, subNz(i, 1));
      pc.j(L_End);

      pc.bind(L_Large);
      pc.vLoadu128(t0, memPtr(src));
      pc.add(iPtr, iPtr, dst);
      pc.sub(src, src, dst);

      pc.vStoreu128(memPtr(dst), t0);
      pc.add(dst, dst, 16);
      pc.and_(dst, dst, -16);

      pc.add(src, src, dst);
      pc.j(L_End, subZ(iPtr, dst));
    }

    // MainLoop
    // --------

    {
      final L_MainIter = pc.newLabel();
      final L_MainSkip = pc.newLabel();

      pc.j(L_MainSkip, subC(i, mainLoopSize));

      pc.bind(L_MainIter);
      _emitMemCopySequence(pc, memPtr(dst), true, memPtr(src), false,
          mainLoopSize, fillMask, AdvanceMode.kAdvance);
      pc.j(L_MainIter, subNc(i, mainLoopSize));

      pc.bind(L_MainSkip);
      pc.j(L_End, addZ(i, mainLoopSize));
    }

    // TailLoop / TailSequence
    // -----------------------

    if (mainLoopSize > 32) {
      final L_TailIter = pc.newLabel();
      final L_TailSkip = pc.newLabel();

      pc.j(L_TailSkip, subC(i, 16));

      pc.bind(L_TailIter);
      _emitMemCopySequence(pc, memPtr(dst), true, memPtr(src), false, 16,
          fillMask, AdvanceMode.kAdvance);
      pc.j(L_TailIter, subNc(i, 16));

      pc.bind(L_TailSkip);
      pc.j(L_End, addZ(i, 16));
    } else if (mainLoopSize >= 32) {
      pc.j(L_Finalize, ucmpLt(i, 16));

      _emitMemCopySequence(pc, memPtr(dst), true, memPtr(src), false, 16,
          fillMask, AdvanceMode.kAdvance);
      pc.j(L_End, subZ(i, 16));
    }

    // Finalize
    // --------

    {
      // NOTE: `L_Finalize` is bound nowhere upstream (only referenced when
      // `main_loop_size == 32`); kept as upstream.
      pc.add(src, src, i.cloneAs(src));
      pc.add(dst, dst, i.cloneAs(dst));
      _emitMemCopySequence(pc, memPtr(dst, -16), false, memPtr(src, -16), false,
          16, fillMask, AdvanceMode.kNoAdvance);
    }

    pc.bind(L_End);
    return;
  }
}
