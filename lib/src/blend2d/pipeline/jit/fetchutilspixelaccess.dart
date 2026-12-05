// Port of blend2d/pipeline/jit/fetchutilspixelaccess_p.h and
// fetchutilspixelaccess.cpp (namespace `FetchUtils`).

part of 'jit.dart';

// bl::Pipeline::Jit::FetchUtils - Fetch & Store
// =============================================

int _calculateVecCount(int vecSize, int n) {
  final shift = vecSize.bitLength - 1; // ctz() of a power of 2.
  return (n + vecSize - 1) >> shift;
}

/// `b(i)` element view of an AArch64 vector register.
A64Vec _a64B(BaseReg v, int i) => A64Vec(v.id, 128).at(1, i);

/// Provides a specialized AArch64 implementation of a byte granularity
/// vector fetch/store (`fetch_vec8_aarrch64`).
void _fetchVec8Aarrch64(PipeCompiler pc, VecArray dVec, BaseReg sPtr, int n,
    AdvanceMode advanceMode) {
  final cc = pc.a64cc;
  var i = 0;

  if (advanceMode == AdvanceMode.kNoAdvance) {
    while (i < n) {
      final idx = i ~/ 16;
      final remaining = n - i;

      if (remaining >= 32) {
        cc.ldp(dVec[idx], dVec[idx + 1], memPtr(sPtr, i) as A64Mem);
        i += 32;
      } else {
        final count = math.min(n - i, 16);
        pc.vLoadIany(dVec[idx], memPtr(sPtr, i), count, Alignment.byte1);
        i += count;
      }
    }
  } else {
    while (i < n) {
      final idx = i ~/ 16;
      final remaining = n - i;

      if (remaining >= 32) {
        cc.ldp(dVec[idx], dVec[idx + 1], A64Mem.postIndex(sPtr as A64Gp, 32));
        i += 32;
      } else {
        final count = math.min(n - i, 16);
        pc.vLoadIany(dVec[idx], memPtr(sPtr), count, Alignment.byte1);
        pc.add(sPtr, sPtr, count);

        i += count;
      }
    }
  }
}

/// `store_vec8_aarrch64`.
///
/// NOTE: Upstream uses `v_load_iany()` (not `v_store_iany()`) for the tail of
/// less than 32 bytes; kept as upstream.
void _storeVec8Aarrch64(PipeCompiler pc, BaseReg dPtr, VecArray sVec, int n,
    AdvanceMode advanceMode) {
  final cc = pc.a64cc;
  var i = 0;

  if (advanceMode == AdvanceMode.kNoAdvance) {
    while (i < n) {
      final idx = i ~/ 16;
      final remaining = n - i;

      if (remaining >= 32) {
        cc.stp(sVec[idx], sVec[idx + 1], memPtr(dPtr, i) as A64Mem);
        i += 32;
      } else {
        final count = math.min(n - i, 16);
        pc.vLoadIany(sVec[idx], memPtr(dPtr, i), count, Alignment.byte1);
        i += count;
      }
    }
  } else {
    while (i < n) {
      final idx = i ~/ 16;
      final remaining = n - i;

      if (remaining >= 32) {
        cc.stp(sVec[idx], sVec[idx + 1], A64Mem.postIndex(dPtr as A64Gp, 32));
        i += 32;
      } else {
        final count = math.min(n - i, 16);
        pc.vLoadIany(sVec[idx], memPtr(dPtr), count, Alignment.byte1);
        pc.add(dPtr, dPtr, count);

        i += count;
      }
    }
  }
}

/// `fetch_vec8(pc, d_vec, s_ptr, n, advance_mode[, predicate])`.
void fetchVec8(PipeCompiler pc, VecArray dVec_, BaseReg sPtr, int n,
    AdvanceMode advanceMode,
    [PixelPredicate? predicate]) {
  if (predicate != null && !predicate.isEmpty) {
    fetchPredicatedVec8(pc, dVec_, sPtr, n, advanceMode, predicate);
    return;
  }

  final dVec = VecArray()..initFrom(dVec_);
  dVec.truncate(_calculateVecCount(dVec[0].size, n));

  assert(!dVec.isEmpty);

  if (pc.isArm64) {
    _fetchVec8Aarrch64(pc, dVec, sPtr, n, advanceMode);
  } else {
    var offset = 0;

    for (var idx = 0; idx < dVec.size; idx++) {
      final remaining = n - offset;
      final fetchSize = math.min(dVec[idx].size, remaining);

      pc.vLoadIany(dVec[idx], memPtr(sPtr, offset), fetchSize, Alignment.byte1);
      offset += fetchSize;

      if (offset >= n) break;
    }

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, n);
    }
  }
}

/// `store_vec8(pc, d_ptr, s_vec, n, advance_mode[, predicate])`.
void storeVec8(PipeCompiler pc, BaseReg dPtr, VecArray sVec_, int n,
    AdvanceMode advanceMode,
    [PixelPredicate? predicate]) {
  if (predicate != null && !predicate.isEmpty) {
    storePredicatedVec8(pc, dPtr, sVec_, n, advanceMode, predicate);
    return;
  }

  final sVec = VecArray()..initFrom(sVec_);
  sVec.truncate(_calculateVecCount(sVec[0].size, n));

  assert(!sVec.isEmpty);

  if (pc.isArm64) {
    _storeVec8Aarrch64(pc, dPtr, sVec, n, advanceMode);
  } else {
    var offset = 0;

    for (var idx = 0; idx < sVec.size; idx++) {
      final remaining = n - offset;
      final storeSize = math.min(sVec[idx].size, remaining);

      pc.vStoreIany(
          memPtr(dPtr, offset), sVec[idx], storeSize, Alignment.byte1);
      offset += storeSize;

      if (offset >= n) break;
    }

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(dPtr, dPtr, n);
    }
  }
}

/// `fetch_vec32(pc, d_vec, s_ptr, n, advance_mode[, predicate])`.
void fetchVec32(PipeCompiler pc, VecArray dVec, BaseReg sPtr, int n,
    AdvanceMode advanceMode,
    [PixelPredicate? predicate]) {
  if (predicate != null && !predicate.isEmpty) {
    fetchPredicatedVec32(pc, dVec, sPtr, n, advanceMode, predicate);
    return;
  }
  fetchVec8(pc, dVec, sPtr, n * 4, advanceMode);
}

/// `store_vec32(pc, d_ptr, s_vec, n, advance_mode[, predicate])`.
void storeVec32(PipeCompiler pc, BaseReg dPtr, VecArray sVec, int n,
    AdvanceMode advanceMode,
    [PixelPredicate? predicate]) {
  if (predicate != null && !predicate.isEmpty) {
    storePredicatedVec32(pc, dPtr, sVec, n, advanceMode, predicate);
    return;
  }
  storeVec8(pc, dPtr, sVec, n * 4, advanceMode);
}

// bl::Pipeline::Jit::FetchUtils - Fetch Miscellaneous
// ===================================================

void fetchSecond32bitElement(PipeCompiler pc, BaseReg vec, BaseMem src) {
  if (pc.isX86Family && !pc.hasSse41) {
    final tmp = pc.newVec128('@tmp');
    pc.vLoadu32(tmp, src);
    pc.vInterleaveLoU32(vec, vec, tmp);
  } else {
    pc.vInsertU32(vec, src, 1);
  }
}

void fetchThird32bitElement(PipeCompiler pc, BaseReg vec, BaseMem src) {
  if (pc.isX86Family && !pc.hasSse41) {
    final tmp = pc.newVec128('@tmp');
    pc.vLoadu32(tmp, src);
    pc.vInterleaveLoU64(vec, vec, tmp);
  } else {
    pc.vInsertU32(vec, src, 2);
  }
}

// bl::Pipeline::Jit::FetchUtils - Predicated Fetch
// ================================================

void _addShifted(PipeCompiler pc, BaseReg dst, BaseReg src, int shift) {
  if (pc.isX86Family) {
    pc.shl(src, src, shift);
    pc.add(dst, dst, src);
  } else {
    pc.addScaled(dst, src, 1 << shift);
  }
}

void _fetchPredicatedVec8_1to3(PipeCompiler pc, BaseReg dVec, BaseReg sPtr,
    AdvanceMode advanceMode, BaseReg count) {
  if (pc.isArm64) {
    // Predicated load of 1-3 elements can be simplified to the following on
    // AArch64:
    //   - load the first element at [0]    (always valid).
    //   - load the last element at [i - 1] (always valid, possibly
    //     overlapping with the first element if count==2).
    //   - load the mid element by using CINC instruction (incrementing when
    //     count >= 2).
    final cc = pc.a64cc;

    final mid = pc.newGpz('@mid');
    final last = pc.newGpz('@last');

    cc.cmp(count as A64Gp, 2);
    cc.cinc(mid as A64Gp, sPtr as A64Gp, A64Cond.cs);

    if (advanceMode == AdvanceMode.kAdvance) {
      cc.ld1r(
          dVec.b16, A64Mem.postIndexReg(sPtr, count.cloneAs(sPtr) as A64Gp));
    } else {
      cc.ldr(dVec.b, memPtr(sPtr) as A64Mem);
    }

    cc.ld1(_a64B(dVec, 1), memPtr(mid));
    cc.cinc(last as A64Gp, mid, A64Cond.hi);
    cc.ld1(_a64B(dVec, 2), memPtr(last));
  } else {
    final acc = pc.newGp32('@acc');
    final tmp = pc.newGp32('@tmp');
    final mid = pc.newGpz('@mid');

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.loadU8(acc, memPtr(sPtr));
      pc.add(mid, sPtr, 2);
      pc.add(sPtr, sPtr, count.cloneAs(sPtr));
      pc.loadU8(tmp, memPtr(sPtr, -1));
      pc.umin(mid, mid, sPtr);
      _addShifted(pc, acc, tmp, 16);
      pc.loadU8(tmp, memPtr(mid, -1));
      _addShifted(pc, acc, tmp, 8);
    } else {
      final end = pc.newGpz('@end');

      pc.add(end, sPtr, count.cloneAs(sPtr));
      pc.loadU8(tmp, memPtr(end, -1));
      pc.loadU8(acc, memPtr(sPtr));
      _addShifted(pc, acc, tmp, 16);

      pc.add(mid, sPtr, 2);
      pc.umin(mid, mid, end);
      pc.loadU8(tmp, memPtr(mid, -1));
      _addShifted(pc, acc, tmp, 8);
    }

    pc.sMovU32(dVec, acc);
  }
}

/// Predicated load of 1-7 bytes.
void _fetchPredicatedVec8_1to7(PipeCompiler pc, BaseReg dVec, BaseReg sPtr,
    AdvanceMode advanceMode, BaseReg count) {
  if (pc.isX86Family && pc.is32Bit) {
    // Not optimized, probably not worth spending time on trying to optimize
    // this version as we don't expect 32-bit targets to be important.
    final lIter = pc.newLabel();
    final lDone = pc.newLabel();

    final i = pc.newGp32('@fetch_x');
    final acc = pc.newGp32('@fetch_acc');
    final tmp = pc.newVec128('@fetch_tmp');

    pc.mov(i, count);
    pc.mov(acc, 0);
    pc.vXorI32(dVec, dVec, dVec);
    pc.j(lIter, ucmpLt(i, 4));

    pc.vLoadu32(dVec, memPtrIndex(sPtr, i, 0, -4));
    pc.j(lDone, subZ(i, 4));

    pc.bind(lIter);
    pc.loadShiftU8(acc, memPtrIndex(sPtr, i, 0, -1));
    pc.vSlliU64(dVec, dVec, 8);
    pc.j(lIter, subNz(i, 1));

    pc.bind(lDone);
    pc.sMov(tmp, acc);
    pc.vOrI32(dVec, dVec, tmp);

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, count.cloneAs(sPtr));
    }

    return;
  }

  // This implementation uses a single branch to skip the loading of the rest
  // when `count == 1`. The reason is that we want to use 3x 16-bit fetches to
  // fetch 2..6 bytes, and combine that with the first byte if
  // `count & 1 == 1`. This approach seems to be good and it's also pretty
  // short. Since the branch depends on `count == 1` it should also make
  // branch predictor happier as we expect that `count == 2..7` case should be
  // much more likely than `count == 1`.
  final lDone = pc.newLabel();

  final acc = pc.newGpz('@fetch_acc');
  final index0 = pc.newGpz('@fetch_index0');
  final index1 = pc.newGpz('@fetch_index1');

  pc.loadU8(acc, memPtr(sPtr));
  pc.j(lDone, cmpEq(count.r32, 1));

  // This is how indexes are calculated for count:
  //   - count == 2 -> index0 = 0 | index0' = 0 | index1 = 0
  //   - count == 3 -> index0 = 1 | index0' = 1 | index1 = 1
  //   - count == 4 -> index0 = 2 | index0' = 2 | index1 = 0
  //   - count == 5 -> index0 = 3 | index0' = 3 | index1 = 1
  //   - count == 6 -> index0 = 4 | index0' = 2 | index1 = 0
  //   - count == 7 -> index0 = 5 | index0' = 3 | index1 = 1
  pc.shl(acc, acc, 24);
  pc.sub(index0.r32, count.r32, 2);
  pc.and_(index1.r32, count.r32, 0x1);
  pc.loadMergeU16(acc, memPtrIndex(sPtr, index0));

  pc.add(index1.r32, index1.r32, 2);
  pc.umin(index0.r32, index0.r32, index1.r32);
  pc.loadShiftU16(acc, memPtrIndex(sPtr, index0));

  pc.and_(index1.r32, index1.r32, 1);
  pc.loadShiftU16(acc, memPtrIndex(sPtr, index1));

  pc.shl(index1.r32, index1.r32, 3);
  pc.rol(acc, acc, index1.r64);

  pc.bind(lDone);
  pc.sMovU64(dVec, acc);

  if (advanceMode == AdvanceMode.kAdvance) {
    pc.add(sPtr, sPtr, count.cloneAs(sPtr));
  }
}

void _fetchPredicatedVec8_4to15(PipeCompiler pc, BaseReg dVec, BaseReg sPtr,
    AdvanceMode advanceMode, BaseReg count) {
  final end = pc.newGpz('@end');

  if (pc.isX86Family && !pc.hasSse3) {
    final cc = pc.x86cc;

    final acc = pc.newVec128('@acc');
    final tmp = pc.newVec128('@tmp');
    final shift = pc.newGp32('@shift');

    final lDone = pc.newLabel();
    final lLessThan8 = pc.newLabel();

    pc.neg(shift, count.cloneAs(shift));
    pc.shl(shift, shift, 3);
    pc.j(lLessThan8, ucmpLt(count, 8));

    pc.add(shift, shift, 16 * 8);
    pc.vLoadu64(dVec, memPtr(sPtr));
    pc.sMovU32(tmp, shift);

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, count.cloneAs(sPtr));
      pc.vLoadu64(acc, memPtr(sPtr, -8));
    } else {
      pc.vLoadu64(acc, memPtrIndex(sPtr, count.cloneAs(sPtr), 0, -8));
    }

    cc.psrlq(acc, tmp);
    pc.vInterleaveLoU64(dVec, dVec, acc);
    pc.j(lDone);

    pc.bind(lLessThan8);
    pc.add(shift, shift, 8 * 8);
    pc.vLoadu32(dVec, memPtr(sPtr));
    pc.sMovU32(tmp, shift);

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, count.cloneAs(sPtr));
      pc.vLoadu32(acc, memPtr(sPtr, -4));
    } else {
      pc.vLoadu32(acc, memPtrIndex(sPtr, count.cloneAs(sPtr), 0, -4));
    }

    cc.psrld(acc, tmp);
    pc.vInterleaveLoU32(dVec, dVec, acc);

    pc.bind(lDone);
    return;
  }

  // Common implementation that targets both X86 and AArch64.
  final vPred = pc.newVec128('@pred');
  // NOTE: As upstream, the table of 16-byte predicates is indexed by `count`
  // without a shift (`set_index(count)`).
  final mPred = pc
      .simdMemConstSimilarTo(
          pc.ct.swizu8_load_tail_0_to_16[0], Bcst.kNA_Unique, vPred)
      .cloneWithIndex(count.cloneAs(sPtr));

  // Temporaries needed to compose a single 128-bit vector from 4 32-bit
  // elements (X86).
  BaseReg? tmp0;
  BaseReg? tmp1;

  if (pc.isX86Family && !pc.hasSse41) {
    tmp0 = pc.newVec128('tmp0');
    tmp1 = pc.newVec128('tmp1');
  }

  void fetchNext32(BaseReg src, int i) {
    final p = memPtr(src);
    if (pc.isX86Family && !pc.hasSse41) {
      switch (i) {
        case 1:
          pc.vLoadu32(tmp0!, p);
          pc.vInterleaveLoU32(dVec, dVec, tmp0);
        case 2:
          pc.vLoadu32(tmp0!, p);
        case 3:
          pc.vLoadu32(tmp1!, p);
          pc.vInterleaveLoU32(tmp0!, tmp0, tmp1);
          pc.vInterleaveLoU64(dVec, dVec, tmp0);
      }
      return;
    }
    pc.vInsertU32(dVec, p, i);
  }

  pc.vLoadu32(dVec, memPtr(sPtr));
  pc.addExt(end, sPtr, count.cloneAs(sPtr), 1, -4);
  pc.vLoada128(vPred, mPred);

  if (advanceMode == AdvanceMode.kAdvance) {
    pc.add(sPtr, sPtr, 4);
    pc.umin(sPtr, sPtr, end);
    fetchNext32(sPtr, 1);

    pc.add(sPtr, sPtr, 4);
    pc.umin(sPtr, sPtr, end);
    fetchNext32(sPtr, 2);

    pc.add(sPtr, sPtr, 4);
    pc.umin(sPtr, sPtr, end);
    fetchNext32(sPtr, 3);

    pc.add(sPtr, sPtr, 4);
  } else {
    final mid = pc.newGpz('@mid');

    pc.add(mid, sPtr, 4);
    pc.umin(mid, mid, end);
    fetchNext32(mid, 1);

    pc.add(mid, sPtr, 8);
    pc.umin(mid, mid, end);
    fetchNext32(mid, 2);

    pc.add(mid, sPtr, 12);
    pc.umin(mid, mid, end);
    fetchNext32(mid, 3);
  }

  pc.vSwizzlevU8(dVec, dVec, vPred);
}

void _fetchPredicatedVec8_1to15(PipeCompiler pc, BaseReg dVec, BaseReg sPtr,
    AdvanceMode advanceMode, BaseReg count) {
  final lLessThan4 = pc.newLabel();
  final lDone = pc.newLabel();

  pc.j(lLessThan4, ucmpLt(count, 4));
  _fetchPredicatedVec8_4to15(pc, dVec, sPtr, advanceMode, count);
  pc.j(lDone);

  pc.bind(lLessThan4);
  _fetchPredicatedVec8_1to3(pc, dVec, sPtr, advanceMode, count);
  pc.bind(lDone);
}

void _fetchPredicatedVec8V128(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    int n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final vecCount = dVec.size;
  final count = predicate.count;

  // Handle small cases first.
  if (n <= 2) {
    // Never empty & never full -> there is exactly a single element to load.
    pc.vLoad8(dVec[0], memPtr(sPtr));

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, predicate.count.cloneAs(sPtr));
    }
  } else if (n <= 4) {
    _fetchPredicatedVec8_1to3(pc, dVec[0], sPtr, advanceMode, count);
  } else if (n <= 8) {
    _fetchPredicatedVec8_1to7(pc, dVec[0], sPtr, advanceMode, count);
  } else if (n <= 16) {
    _fetchPredicatedVec8_1to15(pc, dVec[0], sPtr, advanceMode, count);
  } else {
    assert(vecCount > 1);

    // TODO: [JIT] UNIMPLEMENTED: Predicated fetch - multiple vector registers.
    throw StateError('not reached');
  }
}

void _fetchPredicatedVec8Avx(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    int n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final vecCount = dVec.size;

  if (n <= 4) {
    _fetchPredicatedVec8_1to3(pc, dVec[0], sPtr, advanceMode, predicate.count);
    return;
  }

  if (n <= 8) {
    _fetchPredicatedVec8_1to7(pc, dVec[0], sPtr, advanceMode, predicate.count);
    return;
  }

  final cc = pc.x86cc;
  final loadInstId = pc.hasAvx2 ? X86InstId.kVpmaskmovd : X86InstId.kVmaskmovps;
  final vecElementCount = dVec[0].size ~/ 4;

  final lLessThan4 = pc.newLabel();
  final lDone = pc.newLabel();

  final count = predicate.count;
  final countDiv4 = pc.newGp32('@countDiv4');
  final tailPixels = pc.newGp32('@tail_pixels');
  final tailShift = pc.newGp32('@tail_shift');

  final vTail = pc.newSimilarReg(dVec[0], 'v_tail');
  final vPred = pc.newSimilarReg(dVec[0], 'v_pred');
  // NOTE: `simd_mem_const(loadstore16_lo8_msk8(), Bcst::kNA_Unique, v_pred)`
  // is the plain memory constant (`v_pred` is never a ZMM here).
  var mPred = pc
      .getMemConst(pc.ct.loadstore_msk8_data, pc.ct.loadstore16_lo8_msk8_offset)
      .cloneWithIndex(countDiv4.cloneAs(sPtr));

  pc.j(lLessThan4, ucmpLt(count, 4));
  pc.neg(tailShift, count.r32);
  pc.shl(tailShift, tailShift, 3);
  pc.loadU32(tailPixels, memPtrIndex(sPtr, count.cloneAs(sPtr), 0, -4));
  pc.shr(tailPixels, tailPixels, tailShift);
  pc.shr(countDiv4, count, 2);
  pc.vBroadcastU32(vTail, tailPixels);

  var sMem = memPtr(sPtr);
  for (var i = 0; i < vecCount; i++) {
    cc.vpmovsxbd(vPred, mPred);
    pc.cc.inst(loadInstId, [dVec[i], vPred, sMem]);
    cc.vpblendvb(dVec[i], vTail, dVec[i], vPred);

    sMem = sMem.cloneAdjusted(dVec[i].size);
    mPred = mPred.cloneAdjusted(-(vecElementCount * 8));
  }

  pc.j(lDone);

  pc.bind(lLessThan4);
  _fetchPredicatedVec8_1to3(pc, dVec[0], sPtr, AdvanceMode.kNoAdvance, count);
  for (var i = 1; i < vecCount; i++) {
    pc.vZeroI(dVec[i]);
  }

  pc.bind(lDone);

  if (advanceMode == AdvanceMode.kAdvance) {
    pc.add(sPtr, sPtr, count.cloneAs(sPtr));
  }
}

void _fetchPredicatedVec8Avx512(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    int n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final vecCount = dVec.size;
  final vecElementCount = dVec[0].size;

  final count = predicate.count;

  if (vecCount == 1) {
    pc.vLoadPredicatedU8(dVec[0], memPtr(sPtr), n, predicate);

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, count.cloneAs(sPtr));
    }
  } else {
    assert(n >= 64);
    assert(dVec[0].isVec512);

    final cc = pc.x86cc;

    final nMov = pc.newGpz('n_mov') as X86Gp;
    final nPred = pc.newGpz('n_pred') as X86Gp;
    final kPred = cc.newKq('kPred');

    if (vecElementCount <= 32 || pc.is64Bit) {
      // NOTE: BHZI instruction is used to create the load mask. It's a
      // pretty interesting instruction as unlike others it uses 8 bits of
      // index, which are basically saturated to OperandSize. This is great for
      // our use as the maximum registers we load is 4, which is 256-1 bytes
      // total (we decrement one byte as predicated is not intended to load ALL
      // bytes).
      //
      // Additionally, we use POPCNT to count bits in the mask, which are then
      // used to decrement n_pred and possibly increment the source pointer.
      final gpPred = pc.newGpz('gp_pred') as X86Gp;
      pc.mov(gpPred, -1);
      pc.mov(nPred.cloneAs(count), count);

      for (var i = 0; i < vecCount; i++) {
        var nDec = nPred;
        if (i != vecCount - 1) {
          nDec = nMov;
        }

        if (vecElementCount == 64) {
          cc.bzhi(gpPred, gpPred, nPred);
          cc.kmovq(kPred, gpPred);
          if (i != vecCount - 1) {
            cc.popcnt(nMov, gpPred);
          }
        } else if (vecElementCount == 32) {
          cc.bzhi(gpPred.as32, gpPred.as32, nPred.as32);
          cc.kmovd(kPred, gpPred.as32);
          if (i != vecCount - 1) {
            cc.popcnt(nMov.as32, gpPred.as32);
          }
        } else {
          cc.bzhi(gpPred.as32, gpPred.as32, nPred.as32);
          cc.kmovw(kPred, gpPred.as32);
          if (i != vecCount - 1) {
            cc.movzx(nMov.as32, gpPred.as16);
            cc.popcnt(nMov.as32, nMov.as32);
          }
        }

        if (advanceMode == AdvanceMode.kAdvance) {
          cc.k(kPred).z().vmovdqu8(dVec[i], memPtr(sPtr));
          cc.add(sPtr, nDec);
        } else {
          cc.k(kPred).z().vmovdqu8(dVec[i], memPtr(sPtr, i * vecElementCount));
        }

        if (i < vecCount - 1) {
          cc.sub(nPred, nDec);
        }
      }
    } else {
      final mem = pc.getMemConst(pc.ct.k_msk64_data).cloneWithIndex(nMov, 3);
      pc.mov(nPred.cloneAs(count), count);

      for (var i = 0; i < vecCount; i++) {
        pc.umin(nMov, nPred, vecElementCount);

        if (vecElementCount == 64) {
          cc.kmovq(kPred, mem);
        } else if (vecElementCount == 32) {
          cc.kmovd(kPred, mem);
        } else {
          cc.kmovw(kPred, mem);
        }

        if (advanceMode == AdvanceMode.kAdvance) {
          cc.k(kPred).z().vmovdqu8(dVec[i], memPtr(sPtr));
          cc.add(sPtr, nMov);
        } else {
          cc.k(kPred).z().vmovdqu8(dVec[i], memPtr(sPtr, i * vecElementCount));
        }

        if (i < vecCount - 1) {
          cc.sub(nPred, nMov);
        }
      }
    }
  }
}

void _fetchPredicatedVec32Avx(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    int n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final vecCount = dVec.size;
  final vecElementCount = dVec[0].size ~/ 4;

  final count = predicate.count;
  var sMem = memPtr(sPtr);

  if (vecCount == 1) {
    pc.vLoadPredicatedU32(dVec[0], sMem, n, predicate);
  } else {
    final cc = pc.x86cc;
    final loadInstId =
        pc.hasAvx2 ? X86InstId.kVpmaskmovd : X86InstId.kVmaskmovps;

    final vPred = pc.newSimilarReg(dVec[0], 'v_pred');
    // NOTE: `simd_mem_const(loadstore16_lo8_msk8(), Bcst::kNA_Unique, v_pred)`
    // is the plain memory constant (`v_pred` is never a ZMM here).
    var mPred = pc
        .getMemConst(
            pc.ct.loadstore_msk8_data, pc.ct.loadstore16_lo8_msk8_offset)
        .cloneWithIndex(count.cloneAs(sPtr), 3);

    for (var i = 0; i < vecCount; i++) {
      cc.vpmovsxbd(vPred, mPred);
      pc.cc.inst(loadInstId, [dVec[i], vPred, sMem]);

      sMem = sMem.cloneAdjusted(dVec[i].size);
      mPred = mPred.cloneAdjusted(-(vecElementCount * 8));
    }
  }

  if (advanceMode == AdvanceMode.kAdvance) {
    pc.addScaled(sPtr, count.cloneAs(sPtr), 4);
  }
}

void _fetchPredicatedVec32Avx512(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    int n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final vecCount = dVec.size;
  final vecElementCount = dVec[0].size ~/ 4;

  final count = predicate.count;
  var sMem = memPtr(sPtr);

  if (vecCount == 1) {
    pc.vLoadPredicatedU32(dVec[0], sMem, n, predicate);
  } else {
    final cc = pc.x86cc;
    final X86Gp gpPred;
    final X86KReg kPred;

    if (vecCount <= 2) {
      gpPred = pc.newGp32('gp_pred') as X86Gp;
      kPred = cc.newKd('kPred');
    } else {
      gpPred = pc.newGp64('gp_pred') as X86Gp;
      kPred = cc.newKq('kPred');
    }

    pc.mov(gpPred, -1);
    cc.bzhi(gpPred, gpPred, count.cloneAs(gpPred) as X86Gp);

    if (vecCount <= 2) {
      cc.kmovd(kPred, gpPred);
    } else {
      cc.kmovq(kPred, gpPred);
    }

    for (var i = 0; i < vecCount; i++) {
      cc.k(kPred).z().vmovdqu32(dVec[i], sMem);
      sMem = sMem.cloneAdjusted(dVec[i].size);

      if (i + 1 != vecCount) {
        if (vecCount <= 2) {
          cc.kshiftrd(kPred, kPred, vecElementCount);
        } else {
          cc.kshiftrq(kPred, kPred, vecElementCount);
        }
      }
    }
  }

  if (advanceMode == AdvanceMode.kAdvance) {
    pc.addScaled(sPtr, count.cloneAs(sPtr), 4);
  }
}

/// The following code implements fetching 128-bit vectors without any kind
/// of hardware support. We employ two strategies. If the number of vectors to
/// fetch is greater than 1 we branch to the implementation depending on
/// whether we can fetch at least one FULL vector - and then we fetch the rest
/// without branches. If we cannot fetch a FULL vector, we would use branches
/// to fetch individual lanes.
void _fetchPredicatedVec32V128(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    int n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final vecCount = dVec.size;

  final count = predicate.count;

  // Zero all vectors except the first, which is guaranteed to be modified by
  // the fetch.
  //
  // NOTE: We have to zero the registers as otherwise they would contain
  // garbage, which would then be processed. The garbage is actually only the
  // part of the problem - much bigger problem would be AsmJit not being to
  // compute exact liveness, which could possible make the life of d_vec[1..N]
  // to span across most of the function.
  for (var i = 1; i < vecCount; i++) {
    pc.vZeroI(dVec[i]);
  }

  Label? lDone;

  final adjusted1 = pc.newGpz('@adjusted1');
  final adjusted2 = pc.newGpz('@adjusted2');

  pc.addExt(adjusted2, sPtr, count.cloneAs(sPtr), 4, -4);

  if (vecCount > 1) {
    // TODO: [JIT] UNIMPLEMENTED: Not expected to have more than 2 - 2 vectors
    // would be unpacked to 4, which is the limit.
    assert(vecCount == 2);

    lDone = pc.newLabel();

    final lTailOnly = pc.newLabel();
    pc.j(lTailOnly, ucmpLt(count, 4));

    pc.add(adjusted1, sPtr, 16);
    pc.umin(adjusted1, adjusted1, adjusted2);

    pc.vLoadu128(dVec[0], memPtr(sPtr));
    pc.vLoadu32(dVec[1], memPtr(adjusted1));

    pc.add(adjusted1, sPtr, 20);
    pc.umin(adjusted1, adjusted1, adjusted2);
    fetchSecond32bitElement(pc, dVec[1], memPtr(adjusted1));
    fetchThird32bitElement(pc, dVec[1], memPtr(adjusted2));

    pc.j(lDone);
    pc.bind(lTailOnly);
  }

  {
    pc.vLoadu32(dVec[0], memPtr(sPtr));
    pc.add(adjusted1, sPtr, 4);
    pc.umin(adjusted1, adjusted1, adjusted2);
    fetchSecond32bitElement(pc, dVec[0], memPtr(adjusted1));
    fetchThird32bitElement(pc, dVec[0], memPtr(adjusted2));
  }

  if (lDone != null) {
    pc.bind(lDone);
  }

  if (advanceMode == AdvanceMode.kAdvance) {
    pc.add(sPtr, adjusted2, 4);
  }

  predicate.addMaterializedEndPtr(sPtr, adjusted1, adjusted2);
}

void fetchPredicatedVec8(PipeCompiler pc, VecArray dVec_, BaseReg sPtr, int n,
    AdvanceMode advanceMode, PixelPredicate predicate) {
  // Restrict the number of vectors to match `n` exactly.
  final dVec = VecArray()..initFrom(dVec_);
  dVec.truncate(_calculateVecCount(dVec[0].size, n));

  assert(!dVec.isEmpty);
  assert(n >= 2);

  if (pc.isX86Family) {
    if (n <= 16) {
      dVec[0] = dVec[0].v128;
    } else if (n <= 32 && dVec.size == 1) {
      dVec[0] = dVec[0].ymm;
    }

    // Don't spoil the generic implementation with 256-bit and 512-bit
    // vectors. In AVX/AVX2/AVX-512 cases we always want to use masked loads
    // as they are always relatively cheap and should be cheaper than
    // branching or scalar loads.
    if (pc.hasAvx512) {
      _fetchPredicatedVec8Avx512(pc, dVec, sPtr, n, advanceMode, predicate);
      return;
    }

    // Must be XMM/YMM if AVX-512 is not available.
    assert(!dVec[0].isVec512);

    if (pc.hasAvx) {
      _fetchPredicatedVec8Avx(pc, dVec, sPtr, n, advanceMode, predicate);
      return;
    }

    // Must be XMM if AVX is not available.
    assert(dVec[0].isVec128);
  }

  _fetchPredicatedVec8V128(pc, dVec, sPtr, n, advanceMode, predicate);
}

void fetchPredicatedVec32(PipeCompiler pc, VecArray dVec_, BaseReg sPtr, int n,
    AdvanceMode advanceMode, PixelPredicate predicate) {
  // Restrict the number of vectors to match `n` exactly.
  final dVec = VecArray()..initFrom(dVec_);
  dVec.truncate(_calculateVecCount(dVec[0].size, n * 4));

  assert(!dVec.isEmpty);
  assert(n >= 2);

  if (pc.isX86Family) {
    if (n <= 4) {
      dVec[0] = dVec[0].v128;
    } else if (n <= 8 && dVec.size == 1) {
      dVec[0] = dVec[0].ymm;
    }

    // Don't spoil the generic implementation with 256-bit and 512-bit
    // vectors. In AVX/AVX2/AVX-512 cases we always want to use masked loads
    // as they are always relatively cheap and should be cheaper than
    // branching or scalar loads.
    if (pc.hasAvx512) {
      _fetchPredicatedVec32Avx512(pc, dVec, sPtr, n, advanceMode, predicate);
      return;
    }

    // Must be XMM/YMM if AVX-512 is not available.
    assert(!dVec[0].isVec512);

    if (pc.hasAvx) {
      _fetchPredicatedVec32Avx(pc, dVec, sPtr, n, advanceMode, predicate);
      return;
    }

    // Must be XMM if AVX is not available.
    assert(dVec[0].isVec128);
  }

  _fetchPredicatedVec32V128(pc, dVec, sPtr, n, advanceMode, predicate);
}

// bl::Pipeline::Jit::FetchUtils - Predicated Store
// ================================================

void _storePredicatedVec8Avx512(PipeCompiler pc, BaseReg dPtr, VecArray sVec_,
    int n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final cc = pc.x86cc;
  final sVec = VecArray()..initFrom(sVec_);

  var vecCount = sVec.size;
  var vecElementCount = sVec[0].size;

  final count = predicate.count;

  // If there is a multiple of input vectors and they are not ZMMs, convert to
  // ZMMs first so we can use as little writes as possible. We are compiling
  // for AVX-512 machine so we have 512-bit SIMD.
  if (vecCount > 1) {
    if (sVec[0].isVec128) {
      final v256 = pc.newVec512('@store_256');
      if (vecCount == 4) {
        final v512 = pc.newVec512('@store_512');

        pc.vInsertV128(v512.ymm, sVec[0].ymm, sVec[1].xmm, 1);
        pc.vInsertV128(v256.ymm, sVec[2].ymm, sVec[3].xmm, 1);
        pc.vInsertV256(v512, v512, v256, 1);

        sVec.init([v512]);
        vecCount = 1;
        vecElementCount = 64;
      } else if (vecCount == 2) {
        pc.vInsertV128(v256, sVec[0].ymm, sVec[1].xmm, 1);

        sVec.init([v256]);
        vecCount = 1;
        vecElementCount = 32;
      } else {
        // 3 elements? No...
        throw StateError('not reached');
      }
    } else if (sVec[0].isVec256) {
      final newVec = VecArray();
      final newCount = (vecCount + 1) ~/ 2;

      pc.newVecArray(newVec, newCount, VecWidth.k512, '@store_vec');
      pc.vInsertV256(newVec, sVec.even(), sVec.odd(), 1);

      sVec.initFrom(newVec);
      vecCount = newCount;
      vecElementCount = 64;
    }
  }

  // Simplified case used when there is only one vector to store.
  if (vecCount == 1) {
    pc.vStorePredicatedU8(memPtr(dPtr), sVec[0], n, predicate);
    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(dPtr, dPtr, count.cloneAs(dPtr));
    }
    return;
  }

  // Predicated writes are very expensive on all modern HW due to store
  // forwarding. In general we want to minimize the number of write operations
  // that involve predication so we try to store as many vectors as possible
  // by using regular stores. This complicates the code a bit, but improved
  // the performance on all the hardware tested.
  final vTail = pc.newSimilarReg(sVec[0], '@v_tail');
  final remaining = pc.newGpz('@remaining');

  if (advanceMode == AdvanceMode.kNoAdvance) {
    final dPtrCopy = pc.newSimilarReg(dPtr, '@dPtrCopy');
    pc.mov(dPtrCopy, dPtr);
    dPtr = dPtrCopy;
  }

  final lTail = pc.newLabel();
  final lDone = pc.newLabel();

  pc.mov(remaining.r32, count.r32);
  for (var i = 0; i < vecCount - 1; i++) {
    pc.vMov(vTail, sVec[i]);
    pc.j(lTail, subC(remaining.r32, vecElementCount));
    pc.vStoreIany(memPtr(dPtr), sVec[i], vecElementCount, Alignment.byte1);
    pc.add(dPtr, dPtr, vecElementCount);
  }
  pc.vMov(vTail, sVec[vecCount - 1]);

  pc.bind(lTail);
  pc.j(lDone, addZ(remaining.r32, vecElementCount));
  final kPred = pc.makeMaskPredicate(predicate, vecElementCount, remaining)!;
  cc.k(kPred as X86KReg).vmovdqu8(memPtr(dPtr), vTail);

  pc.bind(lDone);
}

void storePredicatedVec8(PipeCompiler pc, BaseReg dPtr_, VecArray sVec_, int n,
    AdvanceMode advanceMode_, PixelPredicate predicate) {
  // Restrict the number of vectors to match `n` exactly.
  final sVec = VecArray()..initFrom(sVec_);
  sVec.truncate(_calculateVecCount(sVec[0].size, n));

  var advanceMode = advanceMode_;

  assert(!sVec.isEmpty);
  assert(n >= 2);

  if (pc.isX86Family) {
    if (n <= 16) {
      sVec[0] = sVec[0].v128;
    } else if (n <= 32 && sVec.size == 1) {
      sVec[0] = sVec[0].ymm;
    }

    if (pc.hasAvx512) {
      _storePredicatedVec8Avx512(pc, dPtr_, sVec, n, advanceMode, predicate);
      return;
    }
  }

  var dPtr = dPtr_;
  var count = predicate.count;

  // NOTE: As upstream, `d_mem` is created from the original pointer before
  // `makeDPtrCopy()` replaces `d_ptr` with a copy (which is then advanced).
  final dMem = memPtr(dPtr);
  final sizeMinusOne = sVec.size - 1;

  var vLast = sVec[sizeMinusOne];

  var remaining = n;
  final elementCount = vLast.size;

  void makeDPtrCopy() {
    assert(advanceMode == AdvanceMode.kNoAdvance);

    dPtr = pc.newSimilarReg(dPtr, '@dPtrCopy');
    advanceMode = AdvanceMode.kAdvance;

    pc.mov(dPtr, dPtr_);
  }

  if (sizeMinusOne != 0 || !vLast.isVec128) {
    count = pc.newSimilarReg(count, '@count');
    vLast = pc.newSimilarReg(vLast, '@v_last');

    pc.mov(count, predicate.count);
    pc.vMov(vLast, sVec[0]);

    if (advanceMode == AdvanceMode.kNoAdvance) makeDPtrCopy();
  }

  // Process whole vectors in case that there is more than one vector in
  // `s_vec`.
  if (sizeMinusOne != 0) {
    final lTail = pc.newLabel();
    var requiredCount = elementCount;

    for (var i = 0; i < sizeMinusOne; i++) {
      pc.j(lTail, ucmpLt(count, requiredCount));
      pc.vStoreuvecU32(dMem, sVec[i]);
      pc.add(dPtr, dPtr, vLast.size);
      pc.vMov(vLast, sVec[i + 1]);

      assert(remaining >= elementCount);
      remaining -= elementCount;
      requiredCount += elementCount;
    }

    pc.bind(lTail);
  }

  if (pc.isX86Family) {
    if (vLast.isVec512) {
      assert(remaining > 32);

      final lStoreSkip32 = pc.newLabel();
      pc.j(lStoreSkip32, btZ(count, 5));
      pc.vStoreu256(dMem, vLast.ymm);
      pc.vExtractV256(vLast.ymm, vLast, 1);
      pc.add(dPtr, dPtr, 32);
      pc.bind(lStoreSkip32);

      vLast = vLast.ymm;
      remaining -= 32;
    }

    if (vLast.isVec256) {
      assert(remaining > 16);

      final lStoreSkip16 = pc.newLabel();
      pc.j(lStoreSkip16, btZ(count, 4));
      pc.vStoreu128(dMem, vLast.xmm);
      pc.vExtractV128(vLast.xmm, vLast, 1);
      pc.add(dPtr, dPtr, 16);
      pc.bind(lStoreSkip16);

      vLast = vLast.xmm;
      remaining -= 16;
    }
  }

  if (remaining > 8) {
    final lStoreSkip8 = pc.newLabel();
    pc.j(lStoreSkip8, btZ(count, 3));
    pc.vStoreu64(dMem, vLast);
    pc.shiftOrRotateRight(vLast, vLast, 8);
    pc.add(dPtr, dPtr, 8);
    pc.bind(lStoreSkip8);

    remaining -= 8;
  }

  if (remaining > 4) {
    final lStoreSkip4 = pc.newLabel();
    pc.j(lStoreSkip4, btZ(count, 2));
    pc.vStoreu32(dMem, vLast);
    pc.add(dPtr, dPtr, 4);
    pc.shiftOrRotateRight(vLast, vLast, 4);
    pc.bind(lStoreSkip4);

    remaining -= 4;
  }

  final gpLast = pc.newGp32('@gp_last');
  pc.sMovU32(gpLast, vLast);

  if (remaining > 2) {
    final lStoreSkip2 = pc.newLabel();
    pc.j(lStoreSkip2, btZ(count, 1));
    pc.storeU16(dMem, gpLast);
    pc.add(dPtr, dPtr, 2);
    pc.shr(gpLast, gpLast, 16);
    pc.bind(lStoreSkip2);

    remaining -= 2;
  }

  final lStoreSkip1 = pc.newLabel();
  pc.j(lStoreSkip1, btZ(count, 0));
  pc.storeU8(dMem, gpLast);
  pc.add(dPtr, dPtr, 1);
  pc.bind(lStoreSkip1);
}

void storePredicatedVec32(PipeCompiler pc, BaseReg dPtr_, VecArray sVec_, int n,
    AdvanceMode advanceMode_, PixelPredicate predicate) {
  // Restrict the number of vectors to match `n` exactly.
  final sVec = VecArray()..initFrom(sVec_);
  sVec.truncate(_calculateVecCount(sVec[0].size, n * 4));

  assert(!sVec.isEmpty);
  assert(n >= 2);

  if (pc.isX86Family) {
    if (n <= 4) {
      sVec[0] = sVec[0].v128;
    } else if (n <= 8 && sVec.size == 1) {
      sVec[0] = sVec[0].ymm;
    }
  }

  var advanceMode = advanceMode_;

  var dPtr = dPtr_;
  var count = predicate.count;

  // NOTE: As upstream, `d_mem` is created from the original pointer before
  // `makeDPtrCopy()` replaces `d_ptr` with a copy (which is then advanced).
  final dMem = memPtr(dPtr);
  final sizeMinusOne = sVec.size - 1;

  var vLast = sVec[sizeMinusOne];
  var tailCanBeEmpty = false;

  var remaining = n;
  final elementCount = vLast.size ~/ 4;

  void makeDPtrCopy() {
    assert(advanceMode == AdvanceMode.kNoAdvance);

    dPtr = pc.newSimilarReg(dPtr, '@dPtrCopy');
    advanceMode = AdvanceMode.kAdvance;

    pc.mov(dPtr, dPtr_);
  }

  if (sizeMinusOne != 0 || !vLast.isVec128) {
    count = pc.newSimilarReg(count, '@count');
    vLast = pc.newSimilarReg(vLast, '@v_last');
    tailCanBeEmpty = true;

    pc.mov(count, predicate.count);
    pc.vMov(vLast, sVec[0]);

    if (advanceMode == AdvanceMode.kNoAdvance) makeDPtrCopy();
  }

  // Process whole vectors in case that there is more than one vector in
  // `s_vec`. It makes no sense to process ALL vectors with a predicate as that
  // would be unnecessarily complicated and possibly not that efficient
  // considering the high cost of predicated stores of tested
  // micro-architectures.
  if (sizeMinusOne != 0) {
    final lTail = pc.newLabel();
    var requiredCount = elementCount;

    for (var i = 0; i < sizeMinusOne; i++) {
      pc.j(lTail, ucmpLt(count, requiredCount));
      pc.vStoreuvecU32(dMem, sVec[i]);
      pc.add(dPtr, dPtr, vLast.size);
      pc.vMov(vLast, sVec[i + 1]);

      assert(remaining >= elementCount);
      remaining -= elementCount;
      requiredCount += elementCount;
    }

    pc.bind(lTail);
  }

  if (pc.isX86Family) {
    // Let's use AVX/AVX2/AVX-512 masking stores if fast store with mask is
    // enabled.
    if (pc.hasCpuHint(CpuHints.kVecMaskedStore)) {
      pc.vStorePredicatedU32(dMem, vLast, remaining, predicate);

      // Local advancing can be true, however, if we stored with predicate it
      // means that the initial pointer can be untouched. So check against the
      // passed `advance_mode_` instead of advance, which would be true if
      // there was multiple vector registers to store.
      if (advanceMode_ == AdvanceMode.kAdvance) {
        pc.addScaled(dPtr, count.cloneAs(dPtr), 4);
      }

      return;
    }

    if (vLast.isVec512) {
      assert(remaining > 8);

      final lStoreSkip8 = pc.newLabel();
      pc.j(lStoreSkip8, btZ(count, 3));
      pc.vStoreu256(dMem, vLast.ymm);
      pc.vExtractV256(vLast.ymm, vLast, 1);
      pc.add(dPtr, dPtr, 32);
      pc.bind(lStoreSkip8);

      vLast = vLast.ymm;
      remaining -= 8;
    }

    if (vLast.isVec256) {
      assert(remaining > 4);

      final lStoreSkip4 = pc.newLabel();
      pc.j(lStoreSkip4, btZ(count, 2));
      pc.vStoreu128(dMem, vLast.xmm);
      pc.vExtractV128(vLast.xmm, vLast, 1);
      pc.add(dPtr, dPtr, 16);
      pc.bind(lStoreSkip4);

      vLast = vLast.xmm;
      remaining -= 4;
    }
  }

  Label? lTailDone;

  if (tailCanBeEmpty) lTailDone = pc.newLabel();

  if (count.id != predicate.count.id) {
    if (!tailCanBeEmpty) {
      pc.and_(count, count, 0x3);
    } else {
      pc.j(lTailDone!, andZ(count, 0x3));
    }
  } else if (tailCanBeEmpty) {
    pc.j(lTailDone!, cmpEq(count, 0));
  }

  final BaseReg adjusted1;
  final BaseReg adjusted2;

  final materialized = predicate.findMaterializedEndPtr(dPtr_);
  if (materialized != null) {
    adjusted1 = materialized.adjusted1!;
    adjusted2 = materialized.adjusted2!;
  } else {
    adjusted1 = pc.newGpz('@adjusted1');
    adjusted2 = pc.newGpz('@adjusted2');

    pc.addExt(adjusted2, dPtr, count.cloneAs(dPtr), 4, -4);
    pc.add(adjusted1, dPtr, 4);
    pc.umin(adjusted1, adjusted1, adjusted2);
  }

  pc.vStoreExtractU32(memPtr(adjusted2), vLast, 2);
  pc.vStoreExtractU32(memPtr(adjusted1), vLast, 1);
  pc.vStoreu32U32(memPtr(dPtr), vLast);

  if (advanceMode_ == AdvanceMode.kAdvance) pc.add(dPtr, adjusted2, 4);

  if (tailCanBeEmpty) {
    pc.bind(lTailDone!);
  }
}

// bl::Pipeline::Jit::FetchUtils - Fetch Mask
// ==========================================

void _multiplyPackedMaskWithGlobalAlpha(
    PipeCompiler pc, VecArray vm_, int n, GlobalAlpha? ga) {
  assert(vm_.size > 0);
  assert(ga != null);

  final vm = VecArray()..initFrom(vm_);
  final vc = _calculateVecCount(vm[0].size, n);
  vm.truncate(vc);

  if (pc.isArm64) {
    final pa = ga!.pa();

    if (n <= 8) {
      pc.vMulwLoU8(vm, vm, pa);
      pc.vSrliRndAccU16(vm, vm, 8);
      pc.vSrlniRndLoU16(vm, vm, 8);
    } else {
      final vt = VecArray();
      pc.newVecArray(vt, vc, vm.vecWidth, '@vt0');

      pc.vMulwHiU8(vt, vm, pa);
      pc.vMulwLoU8(vm, vm, pa);

      pc.vSrliRndAccU16(vm, vm, 8);
      pc.vSrliRndAccU16(vt, vt, 8);

      pc.vSrlniRndLoU16(vm, vm, 8);
      pc.vSrlniRndHiU16(vm, vt, 8);
    }
  } else {
    final ua = ga!.ua().cloneAs(vm[0]);

    if (n <= 8) {
      pc.vCvtU8LoToU16(vm, vm);
      pc.vMulU16(vm, vm, ua);
      pc.vDiv255U16(vm);
      pc.vPacksI16U8(vm, vm, vm);
    } else {
      final zero =
          pc.simdConstSimilarTo(pc.ct.p_0000000000000000, Bcst.kNA, vm[0]);

      final vt = VecArray();
      pc.newVecArray(vt, vc, vm.vecWidth, '@vt0');

      pc.vInterleaveHiU8(vt, vm, zero);
      pc.vInterleaveLoU8(vm, vm, zero);
      pc.vMulU16(vt, vt, ua);
      pc.vMulU16(vm, vm, ua);
      pc.vDiv255U16(vt);
      pc.vDiv255U16(vm);
      pc.vPacksI16U8(vm, vm, vt);
    }
  }
}

void fetchMaskA8IntoPa(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate,
    [GlobalAlpha? ga]) {
  assert(dVec.size >= pc.vecCountOf_(DataWidth.k8, n) &&
      dVec.vecWidth == pc.vecWidthOfPixels(DataWidth.k8, n));

  fetchVec8(pc, dVec, sPtr, n, advanceMode, predicate);

  if (ga != null) {
    _multiplyPackedMaskWithGlobalAlpha(pc, dVec, n, ga);
  }
}

void fetchMaskA8IntoUa(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate,
    [GlobalAlpha? ga]) {
  assert(dVec.size >= pc.vecCountOf_(DataWidth.k16, n) &&
      dVec.vecWidth == pc.vecWidthOfPixels(DataWidth.k16, n));

  final vc = pc.vecCountOf_(DataWidth.k16, n);
  var m = memPtr(sPtr);

  if (predicate.isEmpty) {
    switch (n) {
      case 2:
        if (pc.isX86Family && pc.hasAvx2) {
          pc.vBroadcastU16(dVec[0], m);
        } else {
          pc.vLoadu16(dVec[0], m);
        }
        pc.vCvtU8LoToU16(dVec[0], dVec[0]);

      case 4:
        pc.vLoada32(dVec[0], m);
        pc.vCvtU8LoToU16(dVec[0], dVec[0]);

      case 8:
        pc.vCvtU8LoToU16(dVec[0], m);

      default:
        for (var i = 0; i < vc; i++) {
          pc.vCvtU8LoToU16(dVec[i], m);
          m = m.cloneAdjusted(dVec[i].size ~/ 2);
        }
    }

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, n);
    }
  } else {
    if (n <= 8) {
      fetchPredicatedVec8(pc, dVec, sPtr, n, advanceMode, predicate);
      pc.vCvtU8LoToU16(dVec[0], dVec[0]);
    } else if (pc.isX86Family && dVec[0].size > 16) {
      final lo = dVec.cloneAs(VecWidth.values[dVec.vecWidth.id - 1]);
      fetchPredicatedVec8(pc, lo, sPtr, n, advanceMode, predicate);
      pc.vCvtU8LoToU16(dVec, dVec);
    } else {
      final even = dVec.even();
      final odd = dVec.odd();

      fetchPredicatedVec8(pc, even, sPtr, n, advanceMode, predicate);

      pc.vCvtU8HiToU16(odd, even);
      pc.vCvtU8LoToU16(even, even);
    }
  }

  if (ga != null) {
    pc.vMulI16(dVec, dVec, ga.ua().cloneAs(dVec[0]));
    pc.vDiv255U16(dVec);
  }
}

/// Works for SSE4.1, AVX/AVX2, and AVX-512 cases (X86).
void _fetchMaskA8IntoPcByExpandingTo32bits(PipeCompiler pc, VecArray dVec,
    BaseReg sPtr, PixelCount n, AdvanceMode advanceMode, GlobalAlpha? ga) {
  pc.vLoaduvecU8ToU32(dVec, memPtr(sPtr));

  if (advanceMode == AdvanceMode.kAdvance) {
    pc.add(sPtr, sPtr, n);
  }

  // TODO: [JIT] We can save some multiplications if we only extend to 16
  // bits, then multiply, and then shuffle.
  if (ga != null) {
    pc.vMulU16(dVec, dVec, ga.ua());
    pc.vDiv255U16(dVec);
  }

  pc.vSwizzlevU8(
      dVec,
      dVec,
      pc.simdConstSimilarTo(
          pc.ct.swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000, Bcst.kNA, dVec));
}

/// AVX2 and AVX-512 code using YMM/ZMM registers require a different
/// approach compared to 128-bit registers as we are going to cross 128-bit
/// boundaries, which usually require either zero-extension or using one of
/// AVX2/AVX-512 permute instructions (X86).
void _expandA8MaskToPcYmmZmm(PipeCompiler pc, VecArray dVec, VecArray aVec) {
  // Number of 4-vec chunks for swizzling - each 4-vec chunk is
  // swizzled/unpacked independently.
  final qCount = (dVec.size + 3) ~/ 4;

  // AVX512_VBMI provides VPERMB, which we want to use - on modern
  // micro-architectures such as Zen4+ it's as fast as VPSHUFB.
  if (dVec.isVec512 && pc.hasAvx512Vbmi) {
    final predicate0 = pc.simdVecConstSimilarTo(
        pc.ct.permu8_a8_to_rgba32_pc, Bcst.kNA_Unique, dVec);
    BaseReg? predicate1;

    if (dVec.size >= 2) {
      predicate1 = pc.simdVecConstSimilarTo(
          pc.ct.permu8_a8_to_rgba32_pc_second, Bcst.kNA_Unique, dVec);
    }

    for (var q = 0; q < qCount; q++) {
      final d = q * 4;
      final remain = math.min(dVec.size - d, 4);

      if (remain >= 3) {
        pc.vExtractV256(dVec[d + 2], aVec[q], 1);
      }

      if (remain >= 2) {
        pc.vPermuteU8(dVec[d + 1], predicate1!, aVec[q]);
      }

      pc.vPermuteU8(dVec[d], predicate0, aVec[q]);

      if (remain >= 4) {
        pc.vPermuteU8(dVec[d + 3], predicate1!, dVec[d + 2]);
      }

      if (remain >= 3) {
        pc.vPermuteU8(dVec[d + 2], predicate0, dVec[d + 2]);
      }
    }
  } else if (dVec.isVec512) {
    final predicate = pc.simdVecConstSimilarTo(
        pc.ct.swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000, Bcst.kNA, dVec);

    for (var q = 0; q < qCount; q++) {
      final d = q * 4;
      final remain = math.min(dVec.size - d, 4);

      for (var i = 1; i < remain; i++) {
        final dv = dVec[d + i];
        pc.vExtractV128(dv, aVec[q], i);
      }

      for (var i = 0; i < remain; i++) {
        final dv = dVec[d + i];
        pc.vCvtU8ToU32(dv, i == 0 ? aVec[q] : dv);
        pc.vSwizzlevU8(dv, dv, predicate);
      }
    }
  } else {
    assert(dVec.isVec256);

    final predicate = pc.simdVecConstSimilarTo(
        pc.ct.swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000, Bcst.kNA, dVec);

    for (var q = 0; q < qCount; q++) {
      final d = q * 4;
      final remain = math.min(dVec.size - d, 4);

      if (remain >= 3) {
        pc.vSwizzleU64x4(dVec[d + 2], aVec[q], swizzle4(1, 0, 3, 2));
      }

      if (remain >= 2) {
        pc.vSwizzleU32x4(dVec[d + 1], aVec[q], swizzle4(1, 0, 3, 2));
      }

      if (remain >= 4) {
        pc.vSwizzleU32x4(dVec[d + 3], dVec[d + 2], swizzle4(1, 0, 3, 2));
      }

      for (var i = 0; i < remain; i++) {
        final dv = dVec[d + i];
        pc.vCvtU8ToU32(dv, i == 0 ? aVec[q] : dv);
        pc.vSwizzlevU8(dv, dv, predicate);
      }
    }
  }
}

void fetchMaskA8IntoPc(PipeCompiler pc, VecArray dVec_, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate,
    [GlobalAlpha? ga]) {
  final dVec = VecArray()..initFrom(dVec_);
  final vw = dVec.vecWidth;
  final vc = vecCountOf(vw, DataWidth.k32, n);

  assert(dVec.size >= vc);
  dVec.truncate(vc);

  // The easiest way to do this is to extend BYTE to DWORD and then to use a
  // single VPSHUFB predicate to expand alpha values to all required lanes.
  // This saves registers that would be otherwise used to hold more
  // predicates.
  //
  // NOTE: This approach is only suitable for X86 as we can zero extend BYTE
  // to DWORD during the load itself, which makes it the best approach as we
  // can use a single predicate to duplicate the alpha to all required lanes.
  if (pc.isX86Family && predicate.isEmpty && pc.hasSse41 && n >= 4) {
    _fetchMaskA8IntoPcByExpandingTo32bits(pc, dVec, sPtr, n, advanceMode, ga);
    return;
  }

  final aVec = dVec.everyNth(4);
  fetchVec8(pc, aVec, sPtr, n, advanceMode, predicate);

  // TODO: [JIT] This is not optimal in X86 case - we should zero extend to
  // U16, multiply, and then expand to U32.
  if (ga != null) {
    _multiplyPackedMaskWithGlobalAlpha(pc, aVec, n, ga);
  }

  if (pc.isX86Family && !dVec.isVec128) {
    // At least 8 pixels should be fetched in order to use YMM registers and
    // 16 pixels in order to use ZMM registers.
    assert(n >= dVec[0].size ~/ 4);

    _expandA8MaskToPcYmmZmm(pc, dVec, aVec);
    return;
  }

  // Number of 4-vec chunks for swizzling - each 4-vec chunk is
  // swizzled/unpacked independently.
  final qCount = (dVec.size + 3) ~/ 4;

  // We have two choices - use interleave sequences (2 interleaves are
  // required to expand one A8 to 4 channels) or use VPSHUFB/TBL (table
  // lookup) instructions to do only a single table lookup per register.
  var useInterleaveSequence = n <= 8;

  if (pc.isX86Family && !pc.hasSsse3) {
    useInterleaveSequence = true;
  }

  if (useInterleaveSequence) {
    for (var q = 0; q < qCount; q++) {
      final d = q * 4;
      final remain = vc - d;

      final a0 = aVec[q];

      if (remain >= 4) {
        pc.vInterleaveHiU8(dVec[d + 2], a0, a0);
      }

      pc.vInterleaveLoU8(dVec[d + 0], a0, a0);

      if (remain >= 2) {
        pc.vInterleaveHiU16(dVec[d + 1], dVec[d + 0], dVec[d + 0]);
      }

      pc.vInterleaveLoU16(dVec[d + 0], dVec[d + 0], dVec[d + 0]);

      if (remain >= 4) {
        pc.vInterleaveHiU16(dVec[d + 3], dVec[d + 2], dVec[d + 2]);
      }

      if (remain >= 3) {
        pc.vInterleaveLoU16(dVec[d + 2], dVec[d + 2], dVec[d + 2]);
      }
    }
  } else {
    // Maximum number of registers in VecArray is 8, thus we can have up to 2
    // valid registers in d_vec that we are going to shuffle to 1-8 registers
    // by using a table lookup (VPSHUFB or TBL).
    final limitPredicateCount = pc.vecRegCount < 32;

    final swiz = List<Operand?>.filled(4, null);
    swiz[0] = pc.simdConstSimilarTo(
        pc.ct.swizu8_xxxxxxxxxxxx3210_to_3333222211110000, Bcst.kNA, dVec);

    if (vc >= 2) {
      swiz[1] = pc.simdConstSimilarTo(
          pc.ct.swizu8_xxxxxxxx3210xxxx_to_3333222211110000, Bcst.kNA, dVec);
    }

    if (vc >= 3) {
      swiz[2] = limitPredicateCount
          ? swiz[0]
          : pc.simdConstSimilarTo(
              pc.ct.swizu8_xxxx3210xxxxxxxx_to_3333222211110000,
              Bcst.kNA,
              dVec);
    }

    if (vc >= 4) {
      swiz[3] = limitPredicateCount
          ? swiz[1]
          : pc.simdConstSimilarTo(
              pc.ct.swizu8_3210xxxxxxxxxxxx_to_3333222211110000,
              Bcst.kNA,
              dVec);
    }

    for (var q = 0; q < qCount; q++) {
      final d = q * 4;
      final remain = vc - d;

      final a0 = aVec[q];

      if (remain >= 3) {
        var a1 = a0;
        if (limitPredicateCount) {
          a1 = dVec[d + 2];
          pc.vSwizzleU32x4(a1, a0, swizzle4(3, 2, 3, 2));
        }

        if (remain >= 4) {
          pc.vSwizzlevU8(dVec[d + 3], a1, swiz[3]!);
        }

        pc.vSwizzlevU8(dVec[d + 2], a1, swiz[2]!);
      }

      if (remain >= 2) {
        pc.vSwizzlevU8(dVec[d + 1], a0, swiz[1]!);
      }

      pc.vSwizzlevU8(dVec[d], a0, swiz[0]!);
    }
  }
}

void fetchMaskA8IntoUc(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate,
    [GlobalAlpha? ga]) {
  assert(dVec.size >= pc.vecCountOf_(DataWidth.k64, n) &&
      dVec.vecWidth == pc.vecWidthOfPixels(DataWidth.k64, n));

  final vecWidth = pc.vecWidthOfPixels(DataWidth.k64, n);

  final vecCount = pc.vecCountOf_(DataWidth.k64, n);
  var m = memPtr(sPtr);

  switch (n) {
    case 1:
      assert(predicate.isEmpty);
      assert(vecCount == 1);

      if (pc.isX86Family && !pc.hasAvx2) {
        pc.vLoad8(dVec[0], m);
        if (advanceMode == AdvanceMode.kAdvance) {
          pc.add(sPtr, sPtr, n);
        }
        pc.vSwizzleLoU16x4(dVec[0], dVec[0], swizzle4(0, 0, 0, 0));
      } else {
        pc.vBroadcastU8(dVec[0], m);
        if (advanceMode == AdvanceMode.kAdvance) {
          pc.add(sPtr, sPtr, n);
        }
        pc.vCvtU8LoToU16(dVec[0], dVec[0]);
      }

      if (ga != null) {
        pc.vMulI16(dVec[0], dVec[0], ga.ua().cloneAs(dVec[0]));
        pc.vDiv255U16(dVec[0]);
      }

    case 2:
      assert(vecCount == 1);

      if (pc.isX86Family) {
        if (!predicate.isEmpty || !pc.hasAvx2) {
          fetchVec8(pc, dVec, sPtr, n, advanceMode, predicate);
          pc.vInterleaveLoU8(dVec[0], dVec[0], dVec[0]);
          pc.vInterleaveLoU16(dVec[0], dVec[0], dVec[0]);
          pc.vCvtU8LoToU16(dVec[0], dVec[0]);
        } else {
          pc.vLoadu16U8ToU64(dVec[0], m);
          if (advanceMode == AdvanceMode.kAdvance) {
            pc.add(sPtr, sPtr, n);
          }
          pc.vSwizzlevU8(
              dVec[0],
              dVec[0],
              pc.simdConstSimilarTo(
                  pc.ct.swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0,
                  Bcst.kNA,
                  dVec[0]));
        }
      } else {
        fetchVec8(pc, dVec, sPtr, n, advanceMode, predicate);
        pc.vSwizzlevU8(
            dVec[0],
            dVec[0],
            pc.simdConstSimilarTo(
                pc.ct.swizu8_xxxxxxxxxxxxxx10_to_z1z1z1z1z0z0z0z0,
                Bcst.kNA,
                dVec[0]));
      }

      if (ga != null) {
        pc.vMulI16(dVec[0], dVec[0], ga.ua().cloneAs(dVec[0]));
        pc.vDiv255U16(dVec[0]);
      }

    case 4:
      if (pc.isX86Family && vecWidth.id >= VecWidth.k256.id) {
        if (predicate.isEmpty) {
          pc.vLoadu32U8ToU64(dVec[0], m);
          if (advanceMode == AdvanceMode.kAdvance) {
            pc.add(sPtr, sPtr, n);
          }
        } else {
          fetchVec8(pc, dVec, sPtr, n, advanceMode, predicate);
          pc.x86cc.vpmovzxbq(dVec[0], dVec[0].xmm);
        }
        pc.vSwizzlevU8(
            dVec[0],
            dVec[0],
            pc.simdConstSimilarTo(
                pc.ct.swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0,
                Bcst.kNA,
                dVec[0]));

        if (ga != null) {
          pc.vMulI16(dVec[0], dVec[0], ga.ua().cloneAs(dVec[0]));
          pc.vDiv255U16(dVec[0]);
        }
      } else {
        fetchVec8(pc, dVec, sPtr, n, advanceMode, predicate);
        pc.vCvtU8LoToU16(dVec[0], dVec[0]);

        if (ga != null) {
          pc.vMulI16(dVec[0], dVec[0], ga.ua().cloneAs(dVec[0]));
          pc.vDiv255U16(dVec[0]);
        }

        // d_vec[0] = [M3 M3 M2 M2 M1 M1 M0 M0]
        pc.vInterleaveLoU16(dVec[0], dVec[0], dVec[0]);
        // d_vec[1] = [M3 M3 M3 M3 M2 M2 M2 M2]
        pc.vSwizzleU32x4(dVec[1], dVec[0], swizzle4(3, 3, 2, 2));
        // d_vec[0] = [M1 M1 M1 M1 M0 M0 M0 M0]
        pc.vSwizzleU32x4(dVec[0], dVec[0], swizzle4(1, 1, 0, 0));
      }

    default:
      if (pc.isX86Family && vecWidth.id >= VecWidth.k256.id) {
        if (predicate.isEmpty) {
          for (var i = 0; i < vecCount; i++) {
            pc.vLoaduvecU8ToU64(dVec[i], m);
            m = m.cloneAdjusted(dVec[i].size ~/ 8);
          }

          if (advanceMode == AdvanceMode.kAdvance) {
            pc.add(sPtr, sPtr, n);
          }

          if (ga != null) {
            final ua = ga.ua().cloneAs(dVec[0]);
            if (pc.hasCpuHint(CpuHints.kVecFastIntMul32)) {
              pc.vMulI32(dVec, dVec, ua);
              pc.vDiv255U16(dVec);
              pc.vSwizzleU32x4(dVec, dVec, swizzle4(2, 2, 0, 0));
            } else {
              pc.vMulI16(dVec, dVec, ua);
              pc.vDiv255U16(dVec);
              pc.vSwizzlevU8(
                  dVec,
                  dVec,
                  pc.simdConstSimilarTo(
                      pc.ct.swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0,
                      Bcst.kNA,
                      dVec[0]));
            }
          } else {
            pc.vSwizzlevU8(
                dVec,
                dVec,
                pc.simdConstSimilarTo(
                    pc.ct.swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0,
                    Bcst.kNA,
                    dVec[0]));
          }
        } else {
          final pm = VecArray();
          final um = VecArray();

          pc.newVecArray(pm, pc.vecCountOf_(DataWidth.k8, n),
              pc.vecWidthOfPixels(DataWidth.k8, n), 'pm');
          pc.newVecArray(um, pc.vecCountOf_(DataWidth.k16, n),
              pc.vecWidthOfPixels(DataWidth.k16, n), 'um');

          fetchVec8(pc, pm, sPtr, n, advanceMode, predicate);

          if (um.size == 1) {
            pc.vCvtU8LoToU16(um, pm);
          } else {
            pc.vCvtU8HiToU16(um.odd(), pm);
            pc.vCvtU8LoToU16(um.even(), pm);
          }

          if (ga != null) {
            pc.vMulI16(um, um, ga.ua().cloneAs(um[0]));
            pc.vDiv255U16(um);
          }

          if (dVec[0].isVec512) {
            if (pc.hasAvx512Vbmi) {
              // Extract 128-bit vectors and then use VPERMB to permute 8
              // elements to 512-bit width.
              final pred = pc.simdVecConstSimilarTo(
                  pc.ct.permu8_4xu8_lo_to_rgba32_uc, Bcst.kNA_Unique, dVec);

              for (var i = 1; i < dVec.size; i++) {
                pc.vExtractV128(dVec[i], um[0], i);
              }

              for (var i = 0; i < dVec.size; i++) {
                pc.vPermuteU8(
                    dVec[i], pred, (i == 0 ? um[0] : dVec[i]).cloneAs(dVec[i]));
              }
            } else {
              final pred = pc.simdVecConstSimilarTo(
                  pc.ct.swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0,
                  Bcst.kNA_Unique,
                  dVec);
              for (var i = 1; i < dVec.size; i++) {
                pc.vExtractV128(dVec[i], um[0], i);
              }

              for (var i = 0; i < dVec.size; i++) {
                pc.vCvtU8ToU32(dVec[i], i == 0 ? um[0] : dVec[i]);
                pc.vSwizzlevU8(dVec[i], dVec[i], pred);
              }
            }
          } else if (dVec[0].isVec256) {
            final pred = pc.simdVecConstSimilarTo(
                pc.ct.swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0,
                Bcst.kNA_Unique,
                dVec);

            if (dVec.size >= 2) {
              pc.vSwizzleU64x2(dVec[1].xmm, um[0].xmm, swizzle2(0, 1));
            }

            if (dVec.size >= 3) {
              pc.vExtractV128(dVec[2].xmm, um[0], 1);
            }

            if (dVec.size >= 4) {
              pc.vSwizzleU64x4(dVec[3], um[0], swizzle4(3, 3, 3, 3));
            }

            for (var i = 0; i < dVec.size; i++) {
              pc.vCvtU8ToU32(dVec[i], i == 0 ? um[0] : dVec[i]);
              pc.vSwizzlevU8(dVec[i], dVec[i], pred);
            }
          } else {
            throw StateError('not reached');
          }
        }
      } else {
        // Maximum pixels for 128-bit SIMD is 8 - there are no registers for
        // more...
        assert(n == 8);

        if (predicate.isEmpty) {
          pc.vCvtU8LoToU16(dVec[0], m);
          if (advanceMode == AdvanceMode.kAdvance) {
            pc.add(sPtr, sPtr, n);
          }
        } else {
          fetchVec8(
              pc, VecArray.from1(dVec[0]), sPtr, n, advanceMode, predicate);
          pc.vCvtU8LoToU16(dVec[0], dVec[0]);
        }

        if (ga != null) {
          pc.vMulI16(dVec[0], dVec[0], ga.ua().cloneAs(dVec[0]));
          pc.vDiv255U16(dVec[0]);
        }

        // d_vec[2] = [M7 M7 M6 M6 M5 M5 M4 M4]
        pc.vInterleaveHiU16(dVec[2], dVec[0], dVec[0]);
        // d_vec[0] = [M3 M3 M2 M2 M1 M1 M0 M0]
        pc.vInterleaveLoU16(dVec[0], dVec[0], dVec[0]);
        // d_vec[3] = [M7 M7 M7 M7 M6 M6 M6 M6]
        pc.vSwizzleU32x4(dVec[3], dVec[2], swizzle4(3, 3, 2, 2));
        // d_vec[1] = [M3 M3 M3 M3 M2 M2 M2 M2]
        pc.vSwizzleU32x4(dVec[1], dVec[0], swizzle4(3, 3, 2, 2));
        // d_vec[0] = [M1 M1 M1 M1 M0 M0 M0 M0]
        pc.vSwizzleU32x4(dVec[0], dVec[0], swizzle4(1, 1, 0, 0));
        // d_vec[2] = [M5 M5 M5 M5 M4 M4 M4 M4]
        pc.vSwizzleU32x4(dVec[2], dVec[2], swizzle4(1, 1, 0, 0));
      }
  }
}

void fetchMaskA8(
    PipeCompiler pc,
    VecArray dVec,
    BaseReg sPtr,
    PixelCount n,
    PixelType pixelType,
    PixelCoverageFormat coverageFormat,
    AdvanceMode advanceMode,
    PixelPredicate predicate,
    [GlobalAlpha? ga]) {
  switch (pixelType) {
    case PixelType.kA8:
      assert(n != 1);

      if (coverageFormat == PixelCoverageFormat.kPacked) {
        final vecWidth = pc.vecWidthOfPixels(DataWidth.k8, n);
        final vecCount = pc.vecCountOf_(DataWidth.k8, n);

        pc.newVecArray(dVec, vecCount, vecWidth, 'vm');
        fetchMaskA8IntoPa(pc, dVec, sPtr, n, advanceMode, predicate, ga);
      } else {
        final vecWidth = pc.vecWidthOfPixels(DataWidth.k16, n);
        final vecCount = pc.vecCountOf_(DataWidth.k16, n);

        pc.newVecArray(dVec, vecCount, vecWidth, 'vm');
        fetchMaskA8IntoUa(pc, dVec, sPtr, n, advanceMode, predicate, ga);
      }

    case PixelType.kRGBA32:
      if (coverageFormat == PixelCoverageFormat.kPacked) {
        final vecWidth = pc.vecWidthOfPixels(DataWidth.k32, n);
        final vecCount = pc.vecCountOf_(DataWidth.k32, n);

        pc.newVecArray(dVec, vecCount, vecWidth, 'vm');
        fetchMaskA8IntoPc(pc, dVec, sPtr, n, advanceMode, predicate, ga);
      } else {
        final vecWidth = pc.vecWidthOfPixels(DataWidth.k64, n);
        final vecCount = pc.vecCountOf_(DataWidth.k64, n);

        pc.newVecArray(dVec, vecCount, vecWidth, 'vm');
        fetchMaskA8IntoUc(pc, dVec, sPtr, n, advanceMode, predicate, ga);
      }

    default:
      throw StateError('not reached');
  }
}

// bl::Pipeline::Jit::FetchUtils - Fetch Pixel(s)
// ==============================================

/// `v_permute_op()` (X86): the operands are viewed as registers of
/// [byteQuantity] bytes.
void _vPermuteOp(PipeCompiler pc, BaseReg dst, BaseReg predicate, Operand src,
    UniOpVVV op, int byteQuantity) {
  final VecWidth vw;

  if (byteQuantity == 64) {
    vw = VecWidth.k512;
  } else if (byteQuantity == 32) {
    vw = VecWidth.k256;
  } else {
    vw = VecWidth.k128;
  }

  dst = dst.cloneAsWidth(vw);
  predicate = predicate.cloneAsWidth(vw);

  if (src is BaseReg) {
    src = src.cloneAsWidth(vw);
  }

  pc.emit3v(op, dst, predicate, src);
}

void _vPrgb32ToPaVpermb(PipeCompiler pc, BaseReg dst, BaseReg predicate,
        Operand src, PixelCount n) =>
    _vPermuteOp(pc, dst, predicate, src, UniOpVVV.permuteU8, n * 4);

void _vPrgb32ToUaVpermw(PipeCompiler pc, BaseReg dst, BaseReg predicate,
        Operand src, PixelCount n) =>
    _vPermuteOp(pc, dst, predicate, src, UniOpVVV.permuteU16, n * 4);

void _fetchPrgb32IntoPaAvx512(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final pcWidth = vecWidthOfN(VecWidth.k512, DataWidth.k32, n);
  final pcCount = vecCountOf(pcWidth, DataWidth.k32, n);

  final dShift = dVec.vecWidth.id;
  final dMask = (1 << dShift) - 1;

  var iter = 0;
  var remaining = n;

  if (pc.hasAvx512Vbmi) {
    // In AVX512_VBMI case we can use VPERMT2B to shuffle two registers at
    // once (and micro-architecturally the cost is either the same as VPERMB
    // [AMD] or 2xVPERMB [Intel]). This approach seems to be the most
    // efficient.
    final bytePerm =
        pc.simdVecConst(pc.ct.permu8_pc_to_pa, Bcst.kNA_Unique, pcWidth);

    if (predicate.isEmpty) {
      var m = memPtr(sPtr);

      if (pcWidth == VecWidth.k128 || pcCount == 1) {
        // If there is only a single register to load or all destination
        // registers are XMMs it's actually very simple.
        do {
          final quantity = math.min(remaining, 16);
          final dv = dVec[iter];

          _vPrgb32ToPaVpermb(pc, dv, bytePerm, m, quantity);
          m = m.cloneAdjusted(quantity * 4);

          iter++;
          remaining -= quantity;
        } while (remaining > 0);
      } else {
        do {
          final quantity = math.min(remaining, 64);
          final dv = dVec[iter];

          if (quantity >= 64) {
            // Four ZMM registers to permute.
            final tv = pc.newVecWithWidth(pcWidth, '@tmp_vec');
            pc.vLoadu512(dv.zmm, m);
            pc.x86cc.vpermt2b(dv.zmm, bytePerm.zmm, m.cloneAdjusted(64));

            pc.vLoadu512(tv.zmm, m.cloneAdjusted(128));
            pc.x86cc.vpermt2b(tv.zmm, bytePerm.zmm, m.cloneAdjusted(192));

            pc.vInsertV256(dv, dv, tv, 1);
          } else if (quantity >= 32) {
            // Two ZMM registers to permute.
            pc.vLoadu512(dv.zmm, m);
            pc.x86cc.vpermt2b(dv.zmm, bytePerm, m.cloneAdjusted(64));
          } else {
            _vPrgb32ToPaVpermb(pc, dv, bytePerm, m, quantity);
          }

          m = m.cloneAdjusted(quantity * 4);

          iter++;
          remaining -= quantity;
        } while (remaining > 0);
      }

      if (advanceMode == AdvanceMode.kAdvance) {
        pc.add(sPtr, sPtr, n * 4);
      }
    } else {
      final pcVec = VecArray();
      pc.newVecArray(pcVec, pcCount, pcWidth, '@tmp_pc_vec');

      // We really want each fourth register to point to the original d_vec
      // (so we don't have to move afterwards).
      for (var i = 0; i < pcCount; i += 4) {
        pcVec.reassign(i, dVec[i ~/ 4]);
      }

      fetchVec32(pc, pcVec, sPtr, n, advanceMode, predicate);

      if (pcWidth == VecWidth.k128 || pcCount == 1) {
        // If there is only a single register to load or all destination
        // registers are XMMs it's actually very simple.
        do {
          final quantity = math.min(remaining, 16);
          final dv = dVec[iter];

          _vPrgb32ToPaVpermb(pc, dv, bytePerm, pcVec[iter], quantity);

          iter++;
          remaining -= quantity;
        } while (remaining > 0);
      } else {
        var pcIdx = 0;
        do {
          final quantity = math.min(remaining, 64);
          final dv = dVec[iter];

          if (quantity >= 64) {
            // Four ZMM registers to permute.
            pc.x86cc.vpermt2b(
                pcVec[pcIdx + 0].zmm, bytePerm.zmm, pcVec[pcIdx + 1].zmm);
            pc.x86cc.vpermt2b(
                pcVec[pcIdx + 2].zmm, bytePerm.zmm, pcVec[pcIdx + 3].zmm);

            pc.vInsertV256(dv, pcVec[pcIdx + 0], pcVec[pcIdx + 2], 1);
            pcIdx += 4;
          } else if (quantity >= 32) {
            // Two ZMM registers to permute.
            pc.x86cc
                .vpermt2b(pcVec[pcIdx].zmm, bytePerm.zmm, pcVec[pcIdx + 1].zmm);
            assert(dv.id == pcVec[pcIdx].id);

            pcIdx += 2;
          } else {
            _vPrgb32ToPaVpermb(pc, dv, bytePerm, pcVec[pcIdx], quantity);
            pcIdx++;
          }

          iter++;
          remaining -= quantity;
        } while (remaining > 0);
      }
    }
  } else if (predicate.isEmpty) {
    var m = memPtr(sPtr);
    BaseReg? secondary;

    if (pcCount > 1) {
      secondary = pc.newVecWithWidth(pcWidth, '@tmp_vec');
    }

    do {
      final quantity = math.min(remaining, 16);
      final fraction = iter & dMask;

      final dv = dVec[iter >> dShift];
      final tv = fraction != 0 ? secondary! : dv;

      if (quantity >= 16) {
        pc.vSrliU32(tv.zmm, m, 24);
        pc.x86cc.vpmovdb(tv.xmm, tv.zmm);
      } else if (quantity >= 8) {
        pc.vSrliU32(tv.ymm, m, 24);
        pc.x86cc.vpmovdb(tv.xmm, tv.ymm);
      } else if (quantity >= 4) {
        pc.vSrliU32(tv.xmm, m, 24);
        pc.x86cc.vpmovdb(tv.xmm, tv.xmm);
      } else {
        throw StateError('not reached');
      }

      if (fraction == 1) {
        pc.vInsertV128(dv.ymm, dv.ymm, tv.xmm, fraction);
      } else if (fraction > 1) {
        pc.vInsertV128(dv.zmm, dv.zmm, tv.xmm, fraction);
      }

      m = m.cloneAdjusted(quantity * 4);

      iter++;
      remaining -= quantity;
    } while (remaining > 0);

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, n * 4);
    }
  } else {
    final tVec = VecArray();

    pc.newVecArray(tVec, pcCount, pcWidth, '@tmp_vec');
    fetchVec32(pc, tVec, sPtr, n, advanceMode, predicate);

    do {
      final quantity = math.min(remaining, 16);
      final fraction = iter & dMask;

      final dv = dVec[iter >> dShift];
      final tv = fraction != 0 ? tVec[iter] : dv;

      if (quantity >= 16) {
        pc.vSrliU32(tv.zmm, tv.zmm, 24);
        pc.x86cc.vpmovdb(tv.zmm, tVec[iter].zmm);
      } else if (quantity >= 8) {
        pc.vSrliU32(tv.ymm, tv.ymm, 24);
        pc.x86cc.vpmovdb(tv.ymm, tVec[iter].ymm);
      } else if (quantity >= 4) {
        pc.vSrliU32(tv.xmm, tv.xmm, 24);
        pc.x86cc.vpmovdb(tv.xmm, tVec[iter].xmm);
      } else {
        throw StateError('not reached');
      }

      if (fraction == 1) {
        pc.vInsertV128(dv.ymm, dv.ymm, tv.xmm, fraction);
      } else if (fraction > 1) {
        pc.vInsertV128(dv.zmm, dv.zmm, tv.xmm, fraction);
      }

      iter++;
      remaining -= quantity;
    } while (remaining > 0);
  }
}

void _fetchPrgb32IntoPaAvx2(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final pcWidth = vecWidthOfN(VecWidth.k256, DataWidth.k32, n);
  final pcCount = vecCountOf(pcWidth, DataWidth.k32, n);

  final tVec = VecArray();
  pc.newVecArray(tVec, pcCount, pcWidth, '@tmp_vec');
  fetchVec32(pc, tVec, sPtr, n, advanceMode, predicate);

  var dIdx = 0;
  var tIdx = 0;
  var remaining = n;

  pc.vSrliU32(tVec, tVec, 24);

  do {
    final dv = dVec[dIdx];
    final quantity = math.min(remaining, 32);

    if (quantity >= 16) {
      final vpermdPred = pc.simdVecConst(
          pc.ct.permu32_fix_2x_pack_avx2, Bcst.kNA_Unique, pcWidth);

      final sv0 = tVec[tIdx + 0];
      final sv1 = tVec[tIdx + 1];

      if (quantity == 32) {
        final sv2 = tVec[tIdx + 2];
        final sv3 = tVec[tIdx + 3];

        pc.vPacksI32U16(sv0, sv0, sv1);
        pc.vPacksI32U16(sv2, sv2, sv3);
        pc.vPacksI16U8(sv0, sv0, sv2);
        pc.x86cc.vpermd(dv, vpermdPred, sv0);

        tIdx += 4;
      } else if (quantity == 16) {
        pc.vPacksI32U16(sv0, sv0, sv1);
        pc.vPacksI16U8(sv0, sv0, sv0);
        pc.x86cc.vpermd(dv, vpermdPred, sv0);

        tIdx += 2;
      }
    } else {
      final sv = tVec[tIdx];

      if (quantity == 8) {
        pc.vPacksI32U16(sv, sv, sv);
        pc.vSwizzleU64x4(sv, sv, swizzle4(3, 1, 2, 0));
        pc.vPacksI16U8(dv.xmm, sv.xmm, sv.xmm);
      } else {
        pc.vPacksI32U16(dv.xmm, sv.xmm, sv.xmm);
        pc.vPacksI16U8(dv.xmm, dv.xmm, dv.xmm);
      }

      tIdx++;
    }

    dIdx++;
    remaining -= quantity;
  } while (remaining > 0);
}

void _fetchPrgb32IntoUaAvx512(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final pcWidth = vecWidthOfN(VecWidth.k512, DataWidth.k32, n);
  final pcCount = vecCountOf(pcWidth, DataWidth.k32, n);

  var iter = 0;
  var remaining = n;

  // A baseline AVX512 ISA offers VPERMT2W to shuffle two registers at once at
  // 16-bit quantities, which is sufficient for our case (converting a 32-bit
  // ARGB pixel into an unpacked 16-bit alpha). We always want to shift by 8
  // at the end as that means shifting half registers in case we load
  // multiple ones.
  final permutePredicate =
      pc.simdVecConst(pc.ct.permu16_pc_to_ua, Bcst.kNA_Unique, pcWidth);

  if (predicate.isEmpty) {
    var m = memPtr(sPtr);

    if (pcWidth == VecWidth.k128 || pcCount == 1) {
      // If there is only a single register to load or all destination
      // registers are XMMs it's actually very simple.
      do {
        final quantity = math.min(remaining, 16);
        final dv = dVec[iter];

        _vPrgb32ToUaVpermw(pc, dv, permutePredicate, m, quantity);
        m = m.cloneAdjusted(quantity * 4);

        iter++;
        remaining -= quantity;
      } while (remaining > 0);
    } else {
      do {
        final quantity = math.min(remaining, 64);
        final dv = dVec[iter];

        if (quantity >= 64) {
          // Four ZMM registers to permute.
          final tv = pc.newVecWithWidth(pcWidth, '@tmp_vec');
          pc.vLoadu512(dv.zmm, m);
          pc.x86cc.vpermt2w(dv.zmm, permutePredicate.zmm, m.cloneAdjusted(64));

          pc.vLoadu512(tv.zmm, m.cloneAdjusted(128));
          pc.x86cc.vpermt2w(tv.zmm, permutePredicate.zmm, m.cloneAdjusted(192));

          pc.vInsertV256(dv, dv, tv, 1);
        } else if (quantity >= 32) {
          // Two ZMM registers to permute.
          pc.vLoadu512(dv.zmm, m);
          pc.x86cc.vpermt2w(dv.zmm, permutePredicate, m.cloneAdjusted(64));
        } else {
          _vPrgb32ToUaVpermw(pc, dv, permutePredicate, m, quantity);
        }

        m = m.cloneAdjusted(quantity * 4);

        iter++;
        remaining -= quantity;
      } while (remaining > 0);
    }

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, n * 4);
    }
  } else {
    final pcVec = VecArray();
    pc.newVecArray(pcVec, pcCount, pcWidth, '@tmp_pc_vec');

    // We really want each second register to point to the original d_vec (so
    // we don't have to move afterwards).
    for (var i = 0; i < pcCount; i += 2) {
      pcVec.reassign(i, dVec[i ~/ 2]);
    }

    fetchVec32(pc, pcVec, sPtr, n, advanceMode, predicate);

    if (pcWidth == VecWidth.k128 || pcCount == 1) {
      // If there is only a single register to load or all destination
      // registers are XMMs it's actually very simple.
      do {
        final quantity = math.min(remaining, 16);
        final dv = dVec[iter];

        _vPrgb32ToUaVpermw(pc, dv, permutePredicate, pcVec[iter], quantity);

        iter++;
        remaining -= quantity;
      } while (remaining > 0);
    } else {
      var pcIdx = 0;
      do {
        final quantity = math.min(remaining, 64);
        final dv = dVec[iter];

        if (quantity >= 32) {
          // Two ZMM registers to permute.
          pc.x86cc.vpermt2w(
              pcVec[pcIdx].zmm, permutePredicate.zmm, pcVec[pcIdx + 1].zmm);
          assert(dv.id == pcVec[pcIdx].id);

          pcIdx += 2;
        } else {
          _vPrgb32ToUaVpermw(pc, dv, permutePredicate, pcVec[pcIdx], quantity);
          pcIdx++;
        }

        iter++;
        remaining -= quantity;
      } while (remaining > 0);
    }
  }

  // Apply the final shift by 8 to get unpacked alpha from [Ax] packed data.
  pc.vSrliU16(dVec, dVec, 8);
}

void _fetchPrgb32IntoUaAvx2(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate) {
  final pcWidth = vecWidthOfN(VecWidth.k256, DataWidth.k32, n);
  final pcCount = vecCountOf(pcWidth, DataWidth.k32, n);

  final tVec = VecArray();
  pc.newVecArray(tVec, pcCount, pcWidth, '@tmp_vec');
  fetchVec32(pc, tVec, sPtr, n, advanceMode, predicate);

  var dIdx = 0;
  var tIdx = 0;
  var remaining = n;

  pc.vSrliU32(tVec, tVec, 24);

  do {
    final quantity = math.min(remaining, 16);

    final dv = dVec[dIdx];
    final sv0 = tVec[tIdx + 0];

    if (quantity == 16) {
      final sv1 = tVec[tIdx + 1];

      pc.vPacksI32U16(sv0, sv0, sv1);
      pc.vSwizzleU64x4(dv.ymm, sv0, swizzle4(3, 1, 2, 0));

      tIdx += 2;
    } else if (quantity == 8) {
      pc.vPacksI32U16(sv0, sv0, sv0);
      pc.vSwizzleU64x4(dv.ymm, sv0, swizzle4(3, 1, 2, 0));

      tIdx++;
    } else {
      pc.vPacksI32U16(dv.xmm, sv0.xmm, sv0.xmm);

      tIdx++;
    }

    dIdx++;
    remaining -= quantity;
  } while (remaining > 0);
}

void fetchPrgb32IntoPa(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate) {
  if (pc.isX86Family) {
    if (pc.hasAvx512 && n >= 4) {
      _fetchPrgb32IntoPaAvx512(pc, dVec, sPtr, n, advanceMode, predicate);
      return;
    } else if (pc.hasAvx2 && dVec.isVec256 && n >= 8) {
      _fetchPrgb32IntoPaAvx2(pc, dVec, sPtr, n, advanceMode, predicate);
      return;
    }
  }

  final pcWidth = vecWidthOfN(VecWidth.k128, DataWidth.k32, n);
  final pcCount = vecCountOf(pcWidth, DataWidth.k32, n);

  final tVec = VecArray();
  pc.newVecArray(tVec, pcCount, pcWidth, '@tmp_vec');

  // We really want each fourth register to point to the original d_vec (so
  // we don't have to move afterwards).
  for (var i = 0; i < pcCount; i += 4) {
    tVec.reassign(i, dVec[i ~/ 4]);
  }

  fetchVec32(pc, tVec, sPtr, n, advanceMode, predicate);

  var dIdx = 0;
  var tIdx = 0;
  var remaining = n;

  pc.vSrliU32(tVec, tVec, 24);

  do {
    final dv = dVec[dIdx];
    final quantity = math.min(remaining, 16);

    if (quantity > 8) {
      pc.vPacksI32U16(tVec[tIdx + 0], tVec[tIdx + 0], tVec[tIdx + 1]);
      pc.vPacksI32U16(tVec[tIdx + 2], tVec[tIdx + 2], tVec[tIdx + 3]);
      pc.vPacksI16U8(dv, tVec[tIdx + 0], tVec[tIdx + 2]);

      tIdx += 4;
    } else if (quantity > 4) {
      pc.vPacksI32U16(dv, tVec[tIdx + 0], tVec[tIdx + 1]);
      pc.vPacksI16U8(dv, dv, dv);

      tIdx += 2;
    } else {
      pc.vPacksI32U16(dv, tVec[tIdx + 0], tVec[tIdx + 0]);
      pc.vPacksI16U8(dv, dv, dv);

      tIdx++;
    }

    dIdx++;
    remaining -= quantity;
  } while (remaining > 0);
}

void fetchPrgb32IntoUa(PipeCompiler pc, VecArray dVec, BaseReg sPtr,
    PixelCount n, AdvanceMode advanceMode, PixelPredicate predicate) {
  if (pc.isX86Family) {
    if (pc.hasAvx512 && n >= 8) {
      _fetchPrgb32IntoUaAvx512(pc, dVec, sPtr, n, advanceMode, predicate);
      return;
    } else if (pc.hasAvx2 && dVec.isVec256 && n >= 8) {
      _fetchPrgb32IntoUaAvx2(pc, dVec, sPtr, n, advanceMode, predicate);
      return;
    }
  }

  final pcWidth = vecWidthOfN(VecWidth.k128, DataWidth.k32, n);
  final pcCount = vecCountOf(pcWidth, DataWidth.k32, n);

  final tVec = VecArray();
  pc.newVecArray(tVec, pcCount, pcWidth, '@tmp_vec');

  // We really want each second register to point to the original d_vec (so
  // we don't have to move afterwards).
  for (var i = 0; i < pcCount; i += 2) {
    tVec.reassign(i, dVec[i ~/ 2]);
  }

  fetchVec32(pc, tVec, sPtr, n, advanceMode, predicate);

  var dIdx = 0;
  var tIdx = 0;
  var remaining = n;

  pc.vSrliU32(tVec, tVec, 24);

  do {
    final dv = dVec[dIdx];
    final quantity = math.min(remaining, 16);

    if (quantity > 4) {
      pc.vPacksI32U16(dv, tVec[tIdx + 0], tVec[tIdx + 1]);
      tIdx += 2;
    } else {
      pc.vPacksI32U16(dv, tVec[tIdx + 0], tVec[tIdx + 0]);
      tIdx++;
    }

    dIdx++;
    remaining -= quantity;
  } while (remaining > 0);
}

void _fetchPixelsA8(
    PipeCompiler pc,
    Pixel p,
    PixelCount n,
    int flags,
    PixelFetchInfo fInfo,
    BaseReg sPtr,
    Alignment alignment,
    AdvanceMode advanceMode,
    PixelPredicate predicate) {
  assert(p.isA8);
  assert(n > 1);

  p.setCount(n);

  // It's forbidden to use PA in single-pixel case (scalar mode) and SA in
  // multiple-pixel case (vector mode).
  assert((n != 1) != ((flags & PixelFlags.kSA) != 0));

  // It's forbidden to request both - PA and UA.
  assert((flags & (PixelFlags.kPA | PixelFlags.kUA)) !=
      (PixelFlags.kPA | PixelFlags.kUA));

  final paWidth = pc.vecWidthOfPixels(DataWidth.k8, n);
  final paCount = pc.vecCountOf_(DataWidth.k8, n);

  final uaWidth = pc.vecWidthOfPixels(DataWidth.k16, n);
  final uaCount = pc.vecCountOf_(DataWidth.k16, n);

  switch (fInfo.format) {
    // A8 <- PRGB32.
    case FormatExt.kPRGB32:
      if ((flags & PixelFlags.kPA) != 0) {
        pc.newVecArray(p.pa, paCount, paWidth, 'pa', prefix: p.name);
        fetchPrgb32IntoPa(pc, p.pa, sPtr, n, advanceMode, predicate);
      } else {
        pc.newVecArray(p.ua, uaCount, uaWidth, 'ua', prefix: p.name);
        fetchPrgb32IntoUa(pc, p.ua, sPtr, n, advanceMode, predicate);
      }

    // A8 <- A8.
    case FormatExt.kA8:
      if ((flags & PixelFlags.kPA) != 0) {
        pc.newVecArray(p.pa, paCount, paWidth, 'pa', prefix: p.name);
        fetchMaskA8IntoPa(pc, p.pa, sPtr, n, advanceMode, predicate);
      } else {
        pc.newVecArray(p.ua, uaCount, uaWidth, 'ua', prefix: p.name);
        fetchMaskA8IntoUa(pc, p.ua, sPtr, n, advanceMode, predicate);
      }

    default:
      throw StateError('not reached');
  }

  _satisfyPixelsA8(pc, p, flags);
}

void _fetchPixelsRgba32(
    PipeCompiler pc,
    Pixel p,
    PixelCount n,
    int flags,
    PixelFetchInfo fInfo,
    BaseReg sPtr,
    Alignment alignment,
    AdvanceMode advanceMode,
    PixelPredicate predicate) {
  assert(p.isRGBA32);
  assert(n > 1);

  p.setCount(n);

  var sMem = memPtr(sPtr);
  final srcBpp = fInfo.bpp;

  final pcWidth = pc.vecWidthOfPixels(DataWidth.k32, n);
  final pcCount = vecCountOf(pcWidth, DataWidth.k32, n);

  final ucWidth = pc.vecWidthOfPixels(DataWidth.k64, n);
  final ucCount = vecCountOf(ucWidth, DataWidth.k64, n);

  switch (fInfo.format) {
    // RGBA32 <- PRGB32 | XRGB32.
    case FormatExt.kPRGB32:
    case FormatExt.kXRGB32:
      if (!predicate.isEmpty) {
        pc.newVecArray(p.pc, pcCount, pcWidth, 'pc', prefix: p.name);
        fetchPredicatedVec32(pc, p.pc, sPtr, n, advanceMode, predicate);
      } else {
        switch (n) {
          case 1:
            pc.newVec128Array(p.pc, 1, 'pc', prefix: p.name);
            pc.vLoada32(p.pc[0], sMem);

          case 2:
            if (pc.isX86Family &&
                (flags & PixelFlags.kUC) != 0 &&
                pc.hasSse41) {
              pc.newVec128Array(p.uc, 1, 'uc', prefix: p.name);
              // NOTE: Upstream loads into `p.pc[0].xmm()` although `p.pc` is
              // empty here (it created `p.uc`): the default operand of an
              // empty OpArray has id 0, so the destination is the physical
              // register xmm0. Kept as upstream.
              pc.vCvtU8LoToU16(
                  p.pc.size > 0 ? p.pc[0].xmm : const X86Xmm(0), sMem);
            } else {
              pc.newVec128Array(p.pc, 1, 'pc', prefix: p.name);
              pc.vLoadu64(p.pc[0], sMem);
            }

          case 4:
            if (pc.isX86Family &&
                (flags & PixelFlags.kPC) == 0 &&
                pc.use256BitSimd) {
              pc.newVec256Array(p.uc, 1, 'uc', prefix: p.name);
              pc.vCvtU8LoToU16(p.uc[0].ymm, sMem);
            } else if (pc.isX86Family &&
                (flags & PixelFlags.kPC) == 0 &&
                pc.hasSse41) {
              pc.newVec128Array(p.uc, 2, 'uc', prefix: p.name);
              pc.vCvtU8LoToU16(p.uc[0].xmm, sMem);
              sMem = sMem.cloneAdjusted(8);
              pc.vCvtU8LoToU16(p.uc[1].xmm, sMem);
            } else {
              pc.newVec128Array(p.pc, 1, 'pc', prefix: p.name);
              pc.vLoada128(p.pc[0], sMem, alignment);
            }

          case 8:
          case 16:
          case 32:
            if (pc.isX86Family && pc.vecWidth.id >= VecWidth.k256.id) {
              if ((flags & PixelFlags.kPC) != 0) {
                pc.newVecArray(p.pc, pcCount, pcWidth, 'pc', prefix: p.name);
                for (var i = 0; i < pcCount; i++) {
                  pc.vLoadavec(p.pc[i], sMem, alignment);
                  sMem = sMem.cloneAdjusted(p.pc[i].size);
                }
              } else {
                pc.newVecArray(p.uc, ucCount, ucWidth, 'uc', prefix: p.name);
                for (var i = 0; i < ucCount; i++) {
                  pc.vCvtU8LoToU16(p.uc[i], sMem);
                  sMem = sMem.cloneAdjusted(p.uc[i].size ~/ 2);
                }
              }
            } else if (pc.isX86Family &&
                (flags & PixelFlags.kPC) == 0 &&
                pc.hasSse41) {
              pc.newVec128Array(p.uc, ucCount, 'uc', prefix: p.name);
              for (var i = 0; i < ucCount; i++) {
                pc.vCvtU8LoToU16(p.uc[i], sMem);
                sMem = sMem.cloneAdjusted(8);
              }
            } else {
              pc.newVec128Array(p.pc, pcCount, 'pc', prefix: p.name);
              pc.vLoadavec(p.pc, sMem, alignment);
            }

          default:
            throw StateError('not reached');
        }

        if (advanceMode == AdvanceMode.kAdvance) {
          pc.add(sPtr, sPtr, n * srcBpp);
        }
      }

      if (fInfo.format == FormatExt.kXRGB32) {
        fillAlphaChannel(pc, p);
      }

    // RGBA32 <- A8.
    case FormatExt.kA8:
      if ((flags & PixelFlags.kPC) != 0) {
        pc.newVecArray(p.pc, pcCount, pcWidth, 'pc', prefix: p.name);
        fetchMaskA8IntoPc(pc, p.pc, sPtr, n, advanceMode, predicate);
      } else {
        pc.newVecArray(p.uc, ucCount, ucWidth, 'uc', prefix: p.name);
        fetchMaskA8IntoUc(pc, p.uc, sPtr, n, advanceMode, predicate);
      }

    // RGBA32 <- Unknown?
    default:
      throw StateError('not reached');
  }

  _satisfyPixelsRgba32(pc, p, flags);
}

void fetchPixel(
    PipeCompiler pc, Pixel p, int flags, PixelFetchInfo fInfo, BaseMem sMem) {
  p.setCount(1);

  switch (p.type) {
    case PixelType.kA8:
      switch (fInfo.format) {
        case FormatExt.kPRGB32:
          final sa = pc.newGp32('a');
          p.sa = sa;
          if (pc.isX86Family) {
            sMem = sMem.cloneAdjusted(fInfo.fetchAlphaOffset);
            pc.loadU8(sa, sMem);
          } else {
            if (fInfo.fetchAlphaOffset == 0) {
              pc.loadU8(sa, sMem);
            } else {
              pc.loadU32(sa, sMem);
              pc.shr(sa, sa, 24);
            }
          }

        case FormatExt.kXRGB32:
          final sa = pc.newGp32('a');
          p.sa = sa;
          pc.mov(sa, 255);

        case FormatExt.kA8:
          final sa = pc.newGp32('a');
          p.sa = sa;
          pc.loadU8(sa, sMem);

        default:
          throw StateError('not reached');
      }

      _satisfyPixelsA8(pc, p, flags);
      return;

    case PixelType.kRGBA32:
      switch (fInfo.format) {
        case FormatExt.kA8:
          if ((flags & PixelFlags.kPC) != 0) {
            pc.newVec128Array(p.pc, 1, 'pc', prefix: p.name);

            if (pc.isX86Family) {
              if (!pc.hasAvx2) {
                final tmp = pc.newGp32('tmp');
                pc.loadU8(tmp, sMem);
                pc.mul(tmp, tmp, 0x01010101);
                pc.sMovU32(p.pc[0], tmp);
              } else {
                pc.vBroadcastU8(p.pc[0], sMem);
              }
            } else {
              pc.vLoad8(p.pc[0], sMem);
            }
          } else {
            pc.newVec128Array(p.uc, 1, 'uc', prefix: p.name);

            if (pc.isX86Family) {
              if (!pc.hasAvx2) {
                pc.vLoad8(p.uc[0], sMem);
                pc.vSwizzleLoU16x4(p.uc[0], p.uc[0], swizzle4(0, 0, 0, 0));
              } else {
                pc.vBroadcastU8(p.uc[0], sMem);
                pc.vCvtU8LoToU16(p.uc[0], p.uc[0]);
              }
            } else {
              // NOTE: Upstream uses `p.pc[0]` here although it created
              // `p.uc` (`p.pc` is empty); kept as upstream.
              pc.vLoad8(p.pc[0], sMem);
              pc.vBroadcastU16(p.pc[0], p.pc[0]);
            }
          }

        // RGBA32 <- PRGB32 | XRGB32.
        case FormatExt.kPRGB32:
        case FormatExt.kXRGB32:
          pc.newVec128Array(p.pc, 1, 'pc', prefix: p.name);
          pc.vLoada32(p.pc[0], sMem);

        default:
          throw StateError('not reached');
      }

      _satisfyPixelsRgba32(pc, p, flags);
      return;

    default:
      throw StateError('not reached');
  }
}

/// `fetch_pixels(pc, p, n, flags, f_info, s_ptr, alignment, advance_mode[,
/// predicate])`.
void fetchPixels(
    PipeCompiler pc,
    Pixel p,
    PixelCount n,
    int flags,
    PixelFetchInfo fInfo,
    BaseReg sPtr,
    Alignment alignment,
    AdvanceMode advanceMode,
    [PixelPredicate? predicate]) {
  predicate ??= pc.emptyPredicate();

  if (n == 1) {
    assert(predicate.isEmpty);
    fetchPixel(pc, p, flags, fInfo, memPtr(sPtr));

    if (advanceMode == AdvanceMode.kAdvance) {
      pc.add(sPtr, sPtr, fInfo.bpp);
    }
    return;
  }

  switch (p.type) {
    case PixelType.kA8:
      _fetchPixelsA8(
          pc, p, n, flags, fInfo, sPtr, alignment, advanceMode, predicate);

    case PixelType.kRGBA32:
      _fetchPixelsRgba32(
          pc, p, n, flags, fInfo, sPtr, alignment, advanceMode, predicate);

    default:
      throw StateError('not reached');
  }
}

// bl::Pipeline::Jit::FetchUtils - Satisfy Pixels
// ==============================================

void _satisfyPixelsA8(PipeCompiler pc, Pixel p, int flags) {
  assert(p.type == PixelType.kA8);
  assert(p.count != 0);

  // Scalar mode uses only SA.
  if (p.count == 1) {
    assert((flags & PixelFlags.kSA) != 0);
    assert((flags & (PixelFlags.kPA | PixelFlags.kUA)) == 0);

    return;
  }

  if ((flags & PixelFlags.kPA) != 0 && p.pa.isEmpty) {
    // Either PA or UA, but never both.
    assert((flags & PixelFlags.kUA) == 0);

    xPackPixel(pc, p.pa, p.ua, p.count, p.name, 'pa');
  } else if ((flags & PixelFlags.kUA) != 0 && p.ua.isEmpty) {
    // Either PA or UA, but never both.
    assert((flags & PixelFlags.kPA) == 0);

    xUnpackPixel(pc, p.ua, p.pa, p.count, p.name, 'ua');
  }

  if ((flags & PixelFlags.kPI) != 0 && p.pi.isEmpty) {
    if (!p.pa.isEmpty) {
      pc.newVecArrayLike(p.pi, p.pa.size, p.pa[0], 'pi', prefix: p.name);
      pc.vNotU32(p.pi, p.pa);
    } else {
      // TODO: [JIT] UNIMPLEMENTED: A8 pipeline - finalize satisfy-pixel.
      assert(false);
    }
  }

  if ((flags & (PixelFlags.kUA | PixelFlags.kUI)) != 0) {
    if (p.ua.isEmpty) {
      // TODO: [JIT] UNIMPLEMENTED: A8 pipeline - finalize satisfy-pixel.
      assert(false);
    }
  }
}

void _satisfyPixelsRgba32(PipeCompiler pc, Pixel p, int flags) {
  assert(p.type == PixelType.kRGBA32);
  assert(p.count != 0);

  if ((flags & (PixelFlags.kPA | PixelFlags.kPI)) != 0) {
    flags |= PixelFlags.kPC;
  }

  // Quick reject if all flags were satisfied already or no flags were given.
  if (((flags & PixelFlags.kPC) == 0 || !p.pc.isEmpty) &&
      ((flags & PixelFlags.kPA) == 0 || !p.pa.isEmpty) &&
      ((flags & PixelFlags.kPI) == 0 || !p.pi.isEmpty) &&
      ((flags & PixelFlags.kUC) == 0 || !p.uc.isEmpty) &&
      ((flags & PixelFlags.kUA) == 0 || !p.ua.isEmpty) &&
      ((flags & PixelFlags.kUI) == 0 || !p.ui.isEmpty)) {
    return;
  }

  // Only fetch unpacked alpha if we already have unpacked pixels. Wait
  // otherwise as fetch flags may contain `PixelFlags::kUC`, which is handled
  // below. This is an optimization for cases in which the caller wants
  // packed RGBA and unpacked alpha.
  if ((flags & (PixelFlags.kUA | PixelFlags.kUI)) != 0 &&
      p.ua.isEmpty &&
      !p.uc.isEmpty) {
    // Emit pshuflw/pshufhw sequence for every unpacked pixel.
    pc.newVecArrayLike(p.ua, p.uc.size, p.uc[0], 'ua', prefix: p.name);

    if (pc.isX86Family && !pc.hasAvx) {
      pc.vExpandAlpha16(p.ua, p.uc, 1);
    } else {
      pc.vSwizzlevU8(
          p.ua,
          p.uc,
          pc.simdConstSimilarTo(
              pc.ct.swizu8_32xxxxxx10xxxxxx_to_3232323210101010,
              Bcst.kNA,
              p.ua));
    }
  }

  // Pack or unpack a sequence.
  //
  // The following code handles packing or unpacking pixels. Typically,
  // depending on a fetcher, either packed or unpacked pixels are assigned to
  // a `Pixel`. Then, the consumer of that pixel decides which format to use.
  // So, if there is a mismatch, we have to emit a pack/unpack sequence.
  // Unpacked pixels are needed for almost everything except some special
  // cases like SRC_COPY and PLUS without a mask.

  // Either PC or UC, but never both.
  assert((flags & (PixelFlags.kPC | PixelFlags.kUC)) !=
      (PixelFlags.kPC | PixelFlags.kUC));

  if ((flags & PixelFlags.kPC) != 0 && p.pc.isEmpty) {
    xPackPixel(pc, p.pc, p.uc, p.count * 4, p.name, 'pc');
  } else if ((flags & PixelFlags.kUC) != 0 && p.uc.isEmpty) {
    xUnpackPixel(pc, p.uc, p.pc, p.count * 4, p.name, 'uc');
  }

  if ((flags & (PixelFlags.kPA | PixelFlags.kPI)) != 0) {
    if ((flags & PixelFlags.kPA) != 0 && p.pa.isEmpty) {
      pc.newVecArrayLike(p.pa, p.pc.size, p.pc[0], 'pa', prefix: p.name);
      pc.vSwizzlevU8(
          p.pa,
          p.pc,
          pc.simdConstSimilarTo(
              pc.ct.swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000,
              Bcst.kNA,
              p.pc));
    }

    if ((flags & PixelFlags.kPI) != 0 && p.pi.isEmpty) {
      pc.newVecArrayLike(p.pi, p.pc.size, p.pc[0], 'pi', prefix: p.name);
      if (p.pa.size != 0) {
        pc.vNotU32(p.pi, p.pa);
      } else {
        pc.vSwizzlevU8(
            p.pi,
            p.pc,
            pc.simdConstSimilarTo(
                pc.ct.swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000,
                Bcst.kNA,
                p.pc));
        pc.vNotU32(p.pi, p.pi);
      }
    }
  }

  // Unpack alpha from either packed or unpacked pixels.
  if ((flags & (PixelFlags.kUA | PixelFlags.kUI)) != 0 && p.ua.isEmpty) {
    // This time we have to really fetch A8/IA8, if we haven't before.
    assert(!p.pc.isEmpty || !p.uc.isEmpty);

    final uaCount = pc.vecCountOf_(DataWidth.k64, p.count);
    assert(uaCount <= OpArray.kMaxSize);

    if (!p.uc.isEmpty) {
      pc.newVecArrayLike(p.ua, uaCount, p.uc[0], 'ua', prefix: p.name);
      if (pc.isX86Family && !pc.hasAvx) {
        pc.vExpandAlpha16(p.ua, p.uc, p.count > 1 ? 1 : 0);
      } else {
        pc.vSwizzlevU8(
            p.ua,
            p.uc,
            pc.simdConstSimilarTo(
                pc.ct.swizu8_32xxxxxx10xxxxxx_to_3232323210101010,
                Bcst.kNA,
                p.ua));
      }
    } else {
      if (p.count <= 2) {
        pc.newVec128Array(p.ua, uaCount, 'ua', prefix: p.name);
        if (pc.isX86Family) {
          if (p.count == 1) {
            pc.vSwizzleLoU16x4(p.ua[0], p.pc[0], swizzle4(1, 1, 1, 1));
            pc.vSrliU16(p.ua[0], p.ua[0], 8);
          } else if (pc.hasAvx) {
            pc.vSwizzlevU8(
                p.ua[0],
                p.pc[0],
                pc.simdConstSimilarTo(
                    pc.ct.swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0,
                    Bcst.kNA,
                    p.ua[0]));
          } else {
            pc.vSwizzleLoU16x4(p.ua[0], p.pc[0], swizzle4(3, 3, 1, 1));
            pc.vSwizzleU32x4(p.ua[0], p.ua[0], swizzle4(1, 1, 0, 0));
            pc.vSrliU16(p.ua[0], p.ua[0], 8);
          }
        } else {
          pc.vSwizzlevU8(
              p.ua[0],
              p.pc[0],
              pc.simdConstSimilarTo(
                  pc.ct.swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0,
                  Bcst.kNA,
                  p.ua[0]));
        }
      } else {
        final ucWidth = pc.vecWidthOfPixels(DataWidth.k64, p.count);
        pc.newVecArray(p.ua, uaCount, ucWidth, 'ua', prefix: p.name);

        if (pc.isX86Family && ucWidth == VecWidth.k512) {
          if (uaCount == 1) {
            pc.vCvtU8LoToU16(p.ua[0], p.pc[0].ymm);
          } else {
            pc.vExtractV256(p.ua.odd().ymm, p.pc.zmm, 1);
            pc.vCvtU8LoToU16(p.ua.even(), p.pc.ymm);
            pc.vCvtU8LoToU16(p.ua.odd(), p.ua.odd().ymm);
          }

          pc.vSwizzlevU8(
              p.ua,
              p.ua,
              pc.simdConstSimilarTo(
                  pc.ct.swizu8_32xxxxxx10xxxxxx_to_3232323210101010,
                  Bcst.kNA,
                  p.ua));
        } else if (pc.isX86Family && ucWidth == VecWidth.k256) {
          if (uaCount == 1) {
            pc.vCvtU8LoToU16(p.ua[0], p.pc[0].xmm);
          } else {
            pc.vExtractV128(p.ua.odd().xmm, p.pc.ymm, 1);
            pc.vCvtU8LoToU16(p.ua.even(), p.pc.xmm);
            pc.vCvtU8LoToU16(p.ua.odd(), p.ua.odd().xmm);
          }

          pc.vSwizzlevU8(
              p.ua,
              p.ua,
              pc.simdConstSimilarTo(
                  pc.ct.swizu8_32xxxxxx10xxxxxx_to_3232323210101010,
                  Bcst.kNA,
                  p.ua));
        } else {
          for (var i = 0; i < p.pc.size; i++) {
            pc.xExtractUnpackedAFromPackedARGB32_4(
                p.ua[i * 2], p.ua[i * 2 + 1], p.pc[i]);
          }
        }
      }
    }
  }

  if ((flags & PixelFlags.kUI) != 0 && p.ui.isEmpty) {
    if (pc.hasNonDestructiveSrc || (flags & PixelFlags.kUA) != 0) {
      pc.newVecArrayLike(p.ui, p.ua.size, p.ua[0], 'ui', prefix: p.name);
      pc.vInv255U16(p.ui, p.ua);
    } else {
      p.ui.initFrom(p.ua);
      pc.vInv255U16(p.ui, p.ua);

      p.ua.reset();
      pc.rename(p.ui, 'ui', prefix: p.name);
    }
  }
}

void satisfyPixels(PipeCompiler pc, Pixel p, int flags) {
  assert(p.count != 0);

  switch (p.type) {
    case PixelType.kA8:
      _satisfyPixelsA8(pc, p, flags);

    case PixelType.kRGBA32:
      _satisfyPixelsRgba32(pc, p, flags);

    default:
      throw StateError('not reached');
  }
}

// bl::Pipeline::Jit::FetchUtils - Satisfy Solid Pixels
// ====================================================

void _satisfySolidPixelsA8(PipeCompiler pc, Pixel p, int flags) {
  assert(p.type == PixelType.kA8);
  assert(p.count != 0);

  final vw = pc.vecWidth;

  if ((flags & PixelFlags.kPA) != 0 && p.pa.isEmpty) {
    assert(!p.ua.isEmpty);
    pc.newVecArray(p.pa, 1, vw, 'pa', prefix: p.name);
    pc.vPacksI16U8(p.pa[0], p.ua[0], p.ua[0]);
  }

  if ((flags & PixelFlags.kPI) != 0 && p.pi.isEmpty) {
    if (!p.pa.isEmpty) {
      pc.newVecArray(p.pi, 1, vw, 'pi', prefix: p.name);
      pc.vNotU32(p.pi[0], p.pa[0]);
    } else {
      assert(!p.ua.isEmpty);
      pc.newVecArray(p.pi, 1, vw, 'pi', prefix: p.name);
      pc.vPacksI16U8(p.pi[0], p.ua[0], p.ua[0]);
      pc.vNotU32(p.pi[0], p.pi[0]);
    }
  }

  // TODO: [JIT] UNIMPLEMENTED: A8 pipeline - finalize solid-alpha.
}

void _satisfySolidPixelsRgba32(PipeCompiler pc, Pixel p, int flags) {
  assert(p.type == PixelType.kRGBA32);
  assert(p.count != 0);

  final vw = pc.vecWidth;

  if ((flags & PixelFlags.kPC) != 0 && p.pc.isEmpty) {
    assert(!p.uc.isEmpty);

    pc.newVecArray(p.pc, 1, vw, 'pc', prefix: p.name);
    pc.vMov(p.pc[0], p.uc[0]);
    pc.vPacksI16U8(p.pc[0], p.pc[0], p.pc[0]);
  }

  if ((flags & PixelFlags.kUC) != 0 && p.uc.isEmpty) {
    assert(!p.pc.isEmpty);

    pc.newVecArray(p.uc, 1, vw, 'uc', prefix: p.name);
    pc.vCvtU8LoToU16(p.uc[0], p.pc[0]);
  }

  if ((flags & (PixelFlags.kPA | PixelFlags.kPI)) != 0 && p.pa.isEmpty) {
    assert(!p.pc.isEmpty || !p.uc.isEmpty);

    // TODO: [JIT] PORTABILITY: Requires SSSE3 on X86.
    pc.newVecArray(p.pa, 1, vw, 'pa', prefix: p.name);
    if (!p.pc.isEmpty) {
      pc.vSwizzlevU8(
          p.pa[0],
          p.pc[0],
          pc.simdConstSimilarTo(
              pc.ct.swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000,
              Bcst.kNA,
              p.pa[0]));
    } else if (!p.uc.isEmpty) {
      pc.vSwizzlevU8(
          p.pa[0],
          p.uc[0],
          pc.simdConstSimilarTo(
              pc.ct.swizu8_x1xxxxxxx0xxxxxx_to_1111000011110000,
              Bcst.kNA,
              p.pa[0]));
    }
  }

  if ((flags & PixelFlags.kUA) != 0 && p.ua.isEmpty) {
    pc.newVecArray(p.ua, 1, vw, 'ua', prefix: p.name);

    if (!p.pa.isEmpty) {
      pc.vCvtU8LoToU16(p.ua[0], p.pa[0]);
    } else if (!p.uc.isEmpty) {
      pc.vSwizzleLoU16x4(p.ua[0], p.uc[0], swizzle4(3, 3, 3, 3));
      pc.vSwizzleU32x4(p.ua[0], p.ua[0], swizzle4(1, 0, 1, 0));
    } else {
      pc.vSwizzleLoU16x4(p.ua[0], p.pc[0], swizzle4(1, 1, 1, 1));
      pc.vSwizzleU32x4(p.ua[0], p.ua[0], swizzle4(1, 0, 1, 0));
      pc.vSrliU16(p.ua[0], p.ua[0], 8);
    }
  }

  if ((flags & PixelFlags.kPI) != 0) {
    if (!p.pa.isEmpty) {
      pc.newVecArray(p.pi, 1, vw, 'pi', prefix: p.name);
      pc.vNotU32(p.pi[0], p.pa[0]);
    }
  }

  if ((flags & PixelFlags.kUI) != 0 && p.ui.isEmpty) {
    pc.newVecArray(p.ui, 1, vw, 'ui', prefix: p.name);

    if (!p.ua.isEmpty) {
      pc.vInv255U16(p.ui[0], p.ua[0]);
    } else if (!p.uc.isEmpty) {
      pc.vSwizzleLoU16x4(p.ui[0], p.uc[0], swizzle4(3, 3, 3, 3));
      pc.vSwizzleU32x4(p.ui[0], p.ui[0], swizzle4(1, 0, 1, 0));
      pc.vInv255U16(p.ui[0], p.ui[0]);
    } else {
      pc.vSwizzleLoU16x4(p.ui[0], p.pc[0], swizzle4(1, 1, 1, 1));
      pc.vSwizzleU32x4(p.ui[0], p.ui[0], swizzle4(1, 0, 1, 0));
      pc.vSrliU16(p.ui[0], p.ui[0], 8);
      pc.vInv255U16(p.ui[0], p.ui[0]);
    }
  }
}

void satisfySolidPixels(PipeCompiler pc, Pixel p, int flags) {
  assert(p.count != 0);

  switch (p.type) {
    case PixelType.kA8:
      _satisfySolidPixelsA8(pc, p, flags);

    case PixelType.kRGBA32:
      _satisfySolidPixelsRgba32(pc, p, flags);

    default:
      throw StateError('not reached');
  }
}

// bl::Pipeline::Jit::FetchUtils - Miscellaneous
// =============================================

/// Emits a pixel packing sequence (`_x_pack_pixel`).
void xPackPixel(PipeCompiler pc, VecArray px, VecArray ux, int n, String prefix,
    String pxName) {
  assert(px.isEmpty);
  // NOTE: Upstream asserts `!ux.is_empty()` here, but its own AArch64
  // AffineBIOpt pipelines with a CMask loop (e.g. signature 000E4111) call
  // it with both `pc` and `uc` empty; a Release build (BL_ASSERT disabled)
  // emits nothing, which is what the port does (listings are identical).

  if (pc.isX86Family) {
    if (pc.hasAvx512 && ux[0].type.index >= RegType.vec256.index) {
      final pxWidth = pc.vecWidthOfPixels(DataWidth.k8, n);
      final pxCount = pc.vecCountOf_(DataWidth.k8, n);
      assert(pxCount <= OpArray.kMaxSize);

      pc.newVecArray(px, pxCount, pxWidth, pxName, prefix: prefix);

      if (ux.size == 1) {
        // Pack ZMM->YMM or YMM->XMM.
        assert(pxCount == 1);
        pc.x86cc.vpmovwb(px[0], ux[0]);
        ux.reset();
        return;
      } else if (ux[0].type.index >= RegType.vec512.index) {
        // Pack ZMM to ZMM.
        final pxTmp = VecArray();
        pc.newVec256Array(pxTmp, ux.size, 'px_tmp', prefix: prefix);

        for (var i = 0; i < ux.size; i++) {
          pc.x86cc.vpmovwb(pxTmp[i].ymm, ux[i]);
        }

        for (var i = 0; i < ux.size; i += 2) {
          pc.x86cc
              .vinserti32x8(px[i ~/ 2].zmm, pxTmp[i].zmm, pxTmp[i + 1].ymm, 1);
        }

        ux.reset();
        return;
      }
    }

    if (pc.hasAvx) {
      final pxCount = pc.vecCountOf_(DataWidth.k8, n);
      assert(pxCount <= OpArray.kMaxSize);

      if (ux[0].type.index >= RegType.vec256.index) {
        if (ux.size == 1) {
          // Pack YMM to XMM.
          assert(pxCount == 1);

          final pTmp = pc.newVec256('pTmp');
          pc.newVec128Array(px, pxCount, pxName, prefix: prefix);

          pc.vPacksI16U8(pTmp, ux[0], ux[0]);
          pc.vSwizzleU64x4(px[0].ymm, pTmp, swizzle4(3, 1, 2, 0));
        } else {
          pc.newVec256Array(px, pxCount, pxName, prefix: prefix);
          pc.vPacksI16U8(px, ux.even(), ux.odd());
          pc.vSwizzleU64x4(px, px, swizzle4(3, 1, 2, 0));
        }
      } else {
        pc.newVec128Array(px, pxCount, pxName, prefix: prefix);
        pc.vPacksI16U8(px, ux.even(), ux.odd());
      }
      ux.reset();
    } else {
      // NOTE: This is only used by a non-AVX pipeline. Renaming makes no
      // sense when in AVX mode. Additionally, we may need to pack to XMM
      // register from two YMM registers, so the register types don't have to
      // match if the pipeline is using 256-bit SIMD or higher.
      px.initFrom(ux.even());
      pc.rename(px, pxName, prefix: prefix);

      pc.vPacksI16U8(px, ux.even(), ux.odd());
      ux.reset();
    }
  } else {
    final pxCount = pc.vecCountOf_(DataWidth.k8, n);
    assert(pxCount <= OpArray.kMaxSize);

    pc.newVec128Array(px, pxCount, pxName, prefix: prefix);
    pc.vPacksI16U8(px, ux.even(), ux.odd());

    ux.reset();
  }
}

/// Emits a pixel unpacking sequence (`_x_unpack_pixel`).
void xUnpackPixel(PipeCompiler pc, VecArray ux, VecArray px, int n,
    String prefix, String uxName) {
  assert(ux.isEmpty);
  assert(!px.isEmpty);

  if (pc.isX86Family) {
    final uxWidth = pc.vecWidthOfPixels(DataWidth.k16, n);
    final uxCount = pc.vecCountOf_(DataWidth.k16, n);
    assert(uxCount <= OpArray.kMaxSize);

    if (pc.hasAvx) {
      pc.newVecArray(ux, uxCount, uxWidth, uxName, prefix: prefix);

      if (uxWidth == VecWidth.k512) {
        if (uxCount == 1) {
          pc.vCvtU8LoToU16(ux[0], px[0].ymm);
        } else {
          pc.vExtractV256(ux.odd().ymm, px, 1);
          pc.vCvtU8LoToU16(ux.even(), px.ymm);
          pc.vCvtU8LoToU16(ux.odd(), ux.odd().ymm);
        }
      } else if (uxWidth == VecWidth.k256 && n >= 16) {
        if (uxCount == 1) {
          pc.vCvtU8LoToU16(ux[0], px[0].xmm);
        } else {
          pc.vExtractV128(ux.odd().xmm, px, 1);
          pc.vCvtU8LoToU16(ux.even(), px.xmm);
          pc.vCvtU8LoToU16(ux.odd(), ux.odd().xmm);
        }
      } else {
        for (var i = 0; i < uxCount; i++) {
          if ((i & 1) != 0) {
            pc.vSwizzlevU8(
                ux[i],
                px[i ~/ 2],
                pc.simdConstSimilarTo(
                    pc.ct.swizu8_76543210xxxxxxxx_to_z7z6z5z4z3z2z1z0,
                    Bcst.kNA,
                    ux[i]));
          } else {
            pc.vCvtU8LoToU16(ux[i], px[i ~/ 2]);
          }
        }
      }
    } else {
      if (n <= 8) {
        ux.init([px[0]]);
        pc.vCvtU8LoToU16(ux[0], ux[0]);
      } else {
        final regs = <BaseReg>[];
        for (var i = 0; i < px.size; i++) {
          final lo = px[i];
          final hi = pc.newVec128();
          regs
            ..add(lo)
            ..add(hi);
          pc.xMovzxBW_LoHi(lo, hi, lo);
        }
        ux.init(regs);
      }

      px.reset();
      pc.rename(ux, uxName, prefix: prefix);
    }
  } else {
    final count = pc.vecCountOf_(DataWidth.k16, n);
    assert(count <= OpArray.kMaxSize);

    pc.newVecArray(ux, count, VecWidth.k128, uxName, prefix: prefix);

    for (var i = 0; i < count; i++) {
      if ((i & 1) != 0) {
        pc.vSwizzlevU8(
            ux[i],
            px[i ~/ 2],
            pc.simdConstSimilarTo(
                pc.ct.swizu8_76543210xxxxxxxx_to_z7z6z5z4z3z2z1z0,
                Bcst.kNA,
                ux[i]));
      } else {
        pc.vCvtU8LoToU16(ux[i], px[i ~/ 2]);
      }
    }
  }
}

void xFetchUnpackedA8_2x(PipeCompiler pc, BaseReg dst, PixelFetchInfo fInfo,
    BaseMem src1, BaseMem src0) {
  if (pc.isX86Family) {
    var m0 = src0;
    var m1 = src1;

    if (fInfo.format == FormatExt.kPRGB32) {
      m0 = m0.cloneAdjusted(fInfo.fetchAlphaOffset);
      m1 = m1.cloneAdjusted(fInfo.fetchAlphaOffset);
    }

    if (pc.hasSse41) {
      pc.vLoad8(dst, m0);
      pc.vInsertU8(dst, m1, 2);
    } else {
      final aGp = pc.newGp32('a_gp');
      pc.loadU8(aGp, m1);
      pc.shl(aGp, aGp, 16);
      pc.loadMergeU8(aGp, m0);
      pc.sMovU32(dst, aGp);
    }
  } else {
    final tmp = pc.newSimilarReg(dst, '@tmp');

    if (fInfo.format == FormatExt.kPRGB32 && fInfo.fetchAlphaOffset != 0) {
      pc.vLoadu32(dst, src0);
      pc.vLoadu32(tmp, src1);
      pc.vSrliU32(dst, dst, 24);
      pc.a64cc.ins(_a64B(dst, 2), _a64B(tmp, 3));
    } else {
      pc.vLoad8(dst, src0);
      pc.vLoad8(tmp, src1);
      pc.a64cc.ins(_a64B(dst, 2), _a64B(tmp, 0));
    }
  }
}

void xAssignUnpackedAlphaValues(
    PipeCompiler pc, Pixel p, int flags, BaseReg vec) {
  assert(p.type != PixelType.kNone);
  assert(p.count != 0);

  final v0 = vec;

  if (p.isRGBA32) {
    switch (p.count) {
      case 1:
        pc.vSwizzleLoU16x4(v0, v0, swizzle4(0, 0, 0, 0));

        p.uc.init([v0]);

      case 2:
        pc.vInterleaveLoU16(v0, v0, v0);
        pc.vSwizzleU32x4(v0, v0, swizzle4(1, 1, 0, 0));

        p.uc.init([v0]);

      case 4:
        final v1 = pc.newVec128('@v1');

        pc.vInterleaveLoU16(v0, v0, v0);
        pc.vSwizzleU32x4(v1, v0, swizzle4(3, 3, 2, 2));
        pc.vSwizzleU32x4(v0, v0, swizzle4(1, 1, 0, 0));

        p.uc.init([v0, v1]);

      case 8:
        final v1 = pc.newVec128('@v1');
        final v2 = pc.newVec128('@v2');
        final v3 = pc.newVec128('@v3');

        pc.vInterleaveHiU16(v2, v0, v0);
        pc.vInterleaveLoU16(v0, v0, v0);

        pc.vSwizzleU32x4(v1, v0, swizzle4(3, 3, 2, 2));
        pc.vSwizzleU32x4(v0, v0, swizzle4(1, 1, 0, 0));
        pc.vSwizzleU32x4(v3, v2, swizzle4(3, 3, 2, 2));
        pc.vSwizzleU32x4(v2, v2, swizzle4(1, 1, 0, 0));

        p.uc.init([v0, v1, v2, v3]);

      default:
        throw StateError('not reached');
    }

    pc.rename(p.uc, 'uc');
  } else {
    switch (p.count) {
      case 1:
        assert((flags & PixelFlags.kSA) != 0);

        final sa = pc.newGp32('sa');
        pc.sExtractU16(sa, vec, 0);

        p.sa = sa;

      default:
        p.ua.init([vec]);
        pc.rename(p.ua, 'ua', prefix: p.name);
    }
  }
}

void fillAlphaChannel(PipeCompiler pc, Pixel p) {
  switch (p.type) {
    case PixelType.kRGBA32:
      if (!p.pc.isEmpty) pc.vFillAlpha255B(p.pc, p.pc);
      if (!p.uc.isEmpty) pc.vFillAlpha255W(p.uc, p.uc);

    case PixelType.kA8:
      break;

    default:
      throw StateError('not reached');
  }
}

void storePixelsAndAdvance(PipeCompiler pc, BaseReg dPtr, Pixel p, PixelCount n,
    int bpp, Alignment alignment, PixelPredicate predicate) {
  var dMem = memPtr(dPtr);

  switch (bpp) {
    case 1:
      if (!predicate.isEmpty) {
        // Predicated pixel count must be greater than 1!
        assert(n != 1);

        satisfyPixels(pc, p, PixelFlags.kPA | PixelFlags.kImmutable);
        storePredicatedVec8(pc, dPtr, p.pa, n, AdvanceMode.kAdvance, predicate);
      } else {
        if (n == 1) {
          satisfyPixels(pc, p, PixelFlags.kSA | PixelFlags.kImmutable);
          pc.storeU8(dMem, p.sa!);
        } else {
          satisfyPixels(pc, p, PixelFlags.kPA | PixelFlags.kImmutable);

          if (n <= 16) {
            pc.vStoreIany(dMem, p.pa[0], n, alignment);
          } else {
            satisfyPixels(pc, p, PixelFlags.kPA | PixelFlags.kImmutable);

            // TODO: [JIT] OPTIMIZATION: AArch64 - Use v_storeavec with
            // multiple Vec registers to take advantage of STP where possible.
            var pcIndex = 0;
            final vecSize = p.pa[0].size;
            final pixelsPerReg = vecSize;

            for (var i = 0; i < n; i += pixelsPerReg) {
              pc.vStoreavec(dMem, p.pa[pcIndex], alignment);
              if (++pcIndex >= p.pa.size) pcIndex = 0;
              dMem = dMem.cloneAdjusted(vecSize);
            }
          }
        }

        pc.add(dPtr, dPtr, n);
      }

    case 4:
      if (!predicate.isEmpty) {
        satisfyPixels(pc, p, PixelFlags.kPC | PixelFlags.kImmutable);
        storePredicatedVec32(
            pc, dPtr, p.pc, n, AdvanceMode.kAdvance, predicate);
      } else if (pc.isX86Family &&
          pc.hasAvx512 &&
          n >= 2 &&
          !p.uc.isEmpty &&
          p.pc.isEmpty) {
        var ucIndex = 0;
        final vecSize = p.uc[0].size;
        final pixelsPerReg = vecSize ~/ 8;

        for (var i = 0; i < n; i += pixelsPerReg) {
          pc.x86cc.vpmovwb(dMem, p.uc[ucIndex]);
          if (++ucIndex >= p.uc.size) ucIndex = 0;
          dMem = dMem.cloneAdjusted(vecSize ~/ 2);
        }
        pc.add(dPtr, dPtr, n * 4);
      } else {
        satisfyPixels(pc, p, PixelFlags.kPC | PixelFlags.kImmutable);

        if (n <= 4) {
          pc.vStoreIany(dMem, p.pc[0], n * 4, alignment);
        } else {
          // TODO: [JIT] OPTIMIZATION: AArch64 - Use v_storeavec with multiple
          // Vec registers to take advantage of STP where possible.
          var pcIndex = 0;
          final vecSize = p.pc[0].size;
          final pixelsPerReg = vecSize ~/ 4;

          for (var i = 0; i < n; i += pixelsPerReg) {
            pc.vStoreavec(dMem, p.pc[pcIndex], alignment);
            if (++pcIndex >= p.pc.size) pcIndex = 0;
            dMem = dMem.cloneAdjusted(vecSize);
          }
        }
        pc.add(dPtr, dPtr, n * 4);
      }

    default:
      throw StateError('not reached');
  }
}
