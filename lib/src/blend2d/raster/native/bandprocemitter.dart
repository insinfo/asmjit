// Native (JIT) code of the band phase of an asynchronous batch: upstream's
// `WorkerProc::process_commands()` / `process_band()`
// (blend2d/raster/workerproc.cpp) and `CommandProcAsync` (fill_box_a,
// fill_box_u, fillBoxMaskA, fill_analytic of rendercommandprocasync_p.h)
// generated with the UJIT. A worker processes the bands `worker_id,
// worker_id + worker_count, ...` of the batch, the commands of each band
// in recording order, and calls the JIT `fill_func` of each command
// directly. Box fills initialize `FillData` natively, including
// `init_box_u_8bpc_24x8()` (pipedefs_p.h).
//
// The generated function is `uint32_t process_bands(NativeWorkData* wd)`
// (it returns the accumulated error flags, also stored in the work data).
// Layouts: nativebatchlayout.dart.

import 'package:asmjit/asmjit.dart';

import '../../pipeline/jit/jit.dart' show JitRegOps;
import 'bandemitter.dart';
import 'nativebatchlayout.dart';
import 'rasteremitter.dart';

typedef _C = NativeCommandLayout;
typedef _W = NativeWorkDataLayout;
typedef _M = NativeMaskCommandLayout;

// FillData offsets of a 64-bit build (pipelayout.dart).
const int _kFillBoxX0 = 0;
const int _kFillBoxY0 = 4;
const int _kFillBoxX1 = 8;
const int _kFillBoxY1 = 12;
const int _kFillAlpha = 16;
const int _kFillRuleMask = 20;
const int _kFillMaskCommandData = 24;
const int _kFillBitTopPtr = 24;
const int _kFillBitStride = 32;
const int _kFillCellTopPtr = 40;
const int _kFillCellStride = 48;

// MaskCommandType.
const int _kEndOrRepeat = 0;
const int _kCMask = 1;
const int _kVMaskA8WithGA = 2;
const int _kVMaskA8WithoutGA = 3;

/// `CommandStatus` of `CommandProcAsync`.
const int _kContinue = 0;
const int _kDone = 1;

/// Emits `process_bands()`.
void emitProcessBands(UniCompiler uc, FuncNode f) {
  _BandProcEmitter(uc).emit();
}

final class _BandProcEmitter {
  _BandProcEmitter(this.uc)
      : e = RasterizerEmitter(uc),
        g = NativeGpGen(uc);

  final UniCompiler uc;
  final RasterizerEmitter e;
  final NativeGpGen g;
  late final AnalyticFillEmitter a = AnalyticFillEmitter(e);

  // Function-level registers.
  late final BaseReg wd = g.g64('wd');
  late final BaseReg batch = g.g64('batch');
  late final BaseReg ctxData = g.g64('ctxData');
  late final BaseReg fillData = g.g64('fillData');
  late final BaseReg edgeBase = g.g64('edgeBase');
  late final BaseReg slots = g.g64('slots');
  late final BaseReg pending = g.g64('pending');
  late final BaseReg poolPtr = g.g64('poolPtr');
  late final BaseReg poolEnd = g.g64('poolEnd');
  late final BaseReg pooled = g.g64('pooled');
  late final BaseReg globalMask = g.g64('globalMask');
  late final BaseReg bitWordCount = g.g32('bitWordCount');
  late final BaseReg bandHeight = g.g32('bandHeight');
  late final BaseReg errorFlags = g.g32('errorFlags');

  // Band registers (`ProcData::init_band()`).
  late final BaseReg bandY0 = g.g32('bandY0');
  late final BaseReg bandY1 = g.g32('bandY1');
  late final BaseReg bandFixedY0 = g.g32('bandFixedY0');
  late final BaseReg bandFixedY1 = g.g32('bandFixedY1');
  late final BaseReg prevBandFy1 = g.g32('prevBandFy1');

  void emit() {
    uc.setArg(0, wd);
    final BaseReg t32 = g.g32('t32');
    final BaseReg t64 = g.g64('t64');
    final BaseReg commandCount = g.g32('commandCount');
    final BaseReg slotCount = g.g32('slotCount');
    final BaseReg workerId = g.g32('workerId');
    final BaseReg workerCount = g.g32('workerCount');
    final BaseReg bandCount = g.g32('bandCount');

    g.load64(batch, wd, _W.kBatch);
    g.load64(ctxData, wd, _W.kCtxData);
    g.add(fillData, wd, const Imm(_W.kFillData));
    g.load64(edgeBase, wd, _W.kEdgeBase);
    g.load32(bandHeight, wd, _W.kBandHeight);
    g.load32(workerId, wd, _W.kWorkerId);
    g.load32(commandCount, batch, NativeBatchLayout.kCommandCount);
    g.load32(slotCount, batch, NativeBatchLayout.kStateSlotCount);
    g.load32(workerCount, batch, NativeBatchLayout.kWorkerCount);
    g.load32(bandCount, batch, NativeBatchLayout.kBandCount);
    g.load32(errorFlags, wd, _W.kAccumulatedErrorFlags);

    // Rasterizer constants: the cell storage.
    g.load64(e.bitPtrTop, wd, _W.kZeroBits);
    g.load64(e.bitStride, wd, _W.kBitStride);
    g.load64(e.cellPtrTop, wd, _W.kZeroCells);
    g.load64(e.cellStride, wd, _W.kCellStride);

    final Label lReturn = g.newLabel();
    final Label lOutOfMemory = g.newLabel();

    // ProcData::init_proc_data().
    g.jIf(lReturn, UniCondition.cmp_eq(commandCount, const Imm(0)));
    g.add(bitWordCount, commandCount, const Imm(63));
    g.shr(bitWordCount, bitWordCount, const Imm(6));

    g.load64(slots, wd, _W.kScratch);
    g.load64(poolEnd, wd, _W.kScratchEnd);
    // _state_slot_data = alloc(state_slot_count * sizeof(SlotData));
    g.mov(t64.r32, slotCount);
    g.shl(t64, t64, const Imm(4));
    g.add(pending, slots, t64);
    g.add(pending, pending, const Imm(7));
    g.and_(pending, pending, const Imm(-8));
    g.mov(t64.r32, bitWordCount);
    g.shl(t64, t64, const Imm(3));
    g.add(poolPtr, pending, t64);
    g.add(poolPtr, poolPtr, const Imm(63));
    g.and_(poolPtr, poolPtr, const Imm(-64));
    g.jIf(lOutOfMemory, UniCondition.ucmp_gt(poolPtr, poolEnd));

    // The last BitWord is initialized to the remaining bits.
    {
      final BaseReg remaining = g.g32('remaining');
      final BaseReg mask = g.g64('mask');
      g.and_(remaining, commandCount, const Imm(63));
      g.mov(mask, const Imm(-1));
      final Label lFull = g.newLabel();
      g.jIf(lFull, UniCondition.cmp_eq(remaining, const Imm(0)));
      // non_zero_start_mask(remaining).
      g.mov(t32, const Imm(64));
      g.sub(t32, t32, remaining);
      if (g.msb) {
        g.shl(mask, mask, t32.r64);
      } else {
        g.shr(mask, mask, t32.r64);
      }
      g.bind(lFull);
      g.mov(t64.r32, bitWordCount);
      final BaseReg last = g.addr(pending, t64, 8);
      g.store64(last, -8, mask);
    }
    g.mov(globalMask, const Imm(0));
    {
      final Label l = g.newLabel();
      g.jIf(l, UniCondition.ucmp_le(bitWordCount, const Imm(1)));
      g.mov(globalMask, const Imm(-1));
      g.bind(l);
    }
    g.mov(pooled, const Imm(0));

    // process_commands(): bands `worker_id + k * worker_count`.
    final BaseReg bandId = g.g32('bandId');
    final BaseReg prevBandId = g.g32('prevBandId');
    final BaseReg nextBandId = g.g32('nextBandId');
    g.mov(bandId, workerId);
    g.mov(prevBandId, bandId);
    final Label lBandLoop = g.newLabel();
    final Label lBandsDone = g.newLabel();
    g.bind(lBandLoop);
    g.jIf(lBandsDone, UniCondition.ucmp_ge(bandId, bandCount));
    g.add(nextBandId, bandId, workerCount);
    _emitProcessBand(bandId, prevBandId, lOutOfMemory);
    g.mov(prevBandId, bandId);
    g.mov(bandId, nextBandId);
    g.jmp(lBandLoop);
    g.bind(lBandsDone);
    g.jmp(lReturn);

    g.bind(lOutOfMemory);
    g.or_(
        errorFlags, errorFlags, const Imm(kNativeContextErrorFlagOutOfMemory));

    g.bind(lReturn);
    g.store32(wd, _W.kAccumulatedErrorFlags, errorFlags);
    uc.ret(<Operand>[errorFlags]);
  }

  /// `process_band(proc_data, current_band_id, prev_band_id, ...)`.
  void _emitProcessBand(BaseReg bandId, BaseReg prevBandId, Label lOom) {
    final BaseReg t32 = g.g32('pb_t32');
    final BaseReg t64 = g.g64('pb_t64');

    // proc_data.init_band(current_band_id, band_height, fp_scale).
    g.mul(bandY0, bandId, bandHeight);
    g.add(bandY1, bandY0, bandHeight);
    g.shl(bandFixedY0, bandY0, const Imm(8));
    g.shl(bandFixedY1, bandY1, const Imm(8));

    // prevBandFy1 = (prev_band_id + 1) * band_height_fixed - 1, or -1.
    {
      final Label lFirst = g.newLabel();
      final Label lDone = g.newLabel();
      g.jIf(lFirst, UniCondition.cmp_eq(bandId, prevBandId));
      g.add(prevBandFy1, prevBandId, const Imm(1));
      g.mul(prevBandFy1, prevBandFy1, bandHeight);
      g.shl(prevBandFy1, prevBandFy1, const Imm(8));
      g.sub(prevBandFy1, prevBandFy1, const Imm(1));
      g.jmp(lDone);
      g.bind(lFirst);
      g.mov(prevBandFy1, const Imm(-1));
      g.bind(lDone);
    }

    final BaseReg bitSetPtr = g.g64('bitSetPtr');
    final BaseReg bitSetEndMinus1 = g.g64('bitSetEndMinus1');
    final BaseReg localGlobalMask = g.g64('pendingGlobalMask');
    final BaseReg queue = g.g64('queue');
    final BaseReg commandData = g.g64('commandData');
    final BaseReg commandDataEnd = g.g64('commandDataEnd');
    final BaseReg quantizedY0 = g.g64('quantizedY0');
    final BaseReg bandQy0 = g.g32('bandQy0');

    g.mov(bitSetPtr, pending);
    g.mov(t64.r32, bitWordCount);
    g.uc.addExt(bitSetEndMinus1, pending, t64, 8);
    g.sub(bitSetEndMinus1, bitSetEndMinus1, const Imm(8));
    g.mov(localGlobalMask, globalMask);

    void loadQueue() {
      g.add(commandData, queue, const Imm(NativeCommandQueueLayout.kCommands));
      g.load64(t64, queue, NativeCommandQueueLayout.kSizeField);
      g.shl(t64, t64, const Imm(6));
      g.add(commandDataEnd, commandData, t64);
      g.add(
          quantizedY0, queue, const Imm(NativeCommandQueueLayout.kQuantizedY0));
    }

    g.load64(queue, batch, NativeBatchLayout.kCommandListFirst);
    loadQueue();

    // bandQy0 = uint8_t(bandY0 >> command_quantization_shift_aa).
    g.load32(t32, wd, _W.kCommandQuantizationShiftAA);
    g.shr(bandQy0, bandY0, t32);
    g.and_(bandQy0, bandQy0, const Imm(0xFF));

    final Label lLoop = g.newLabel();
    final Label lDone = g.newLabel();
    g.bind(lLoop);
    {
      final BaseReg pendingMask = g.g64('pendingMask');
      final BaseReg it = g.g64('it');
      final BaseReg bitIndex = g.g32('bitIndex');
      final BaseReg bitMask = g.g64('bitMask');
      final BaseReg cmd = g.g64('cmd');
      final BaseReg status = g.g32('status');

      g.load64(t64, bitSetPtr);
      g.or_(pendingMask, localGlobalMask, t64);

      final Label lNoPending = g.newLabel();
      g.jIf(lNoPending, UniCondition.cmp_eq(pendingMask, const Imm(0)));
      g.mov(it, pendingMask);

      final Label lIt = g.newLabel();
      final Label lItDone = g.newLabel();
      g.bind(lIt);
      g.jIf(lItDone, UniCondition.cmp_eq(it, const Imm(0)));
      // bit_index = it.next();
      if (g.msb) {
        uc.clz(bitIndex.r64, it);
        g.mov(bitMask, const Imm(0x8000000000000000));
        g.shr(bitMask, bitMask, bitIndex.r64);
      } else {
        uc.ctz(bitIndex.r64, it);
        g.mov(bitMask, const Imm(1));
        g.shl(bitMask, bitMask, bitIndex.r64);
      }
      g.xor_(it, it, bitMask);

      // if (bandQy0 >= commandQuantizedY0[bit_index])
      g.mov(t64.r32, bitIndex.r32);
      final BaseReg qa = g.addr(quantizedY0, t64, 1);
      g.loadU8(t32, qa);
      g.jIf(lIt, UniCondition.ucmp_lt(bandQy0, t32));

      g.mov(t64.r32, bitIndex.r32);
      g.shl(t64, t64, const Imm(6));
      g.add(cmd, commandData, t64);
      _emitProcessCommand(cmd, status, lOom);
      // pending_mask ^= index_as_mask(bit_index, status);
      final Label lCont = g.newLabel();
      g.jIf(lCont, UniCondition.cmp_eq(status, const Imm(_kContinue)));
      g.xor_(pendingMask, pendingMask, bitMask);
      g.bind(lCont);
      g.jmp(lIt);
      g.bind(lItDone);
      g.store64(bitSetPtr, 0, pendingMask);
      g.bind(lNoPending);
    }

    // if (++bit_set_ptr >= bitSetEndMinus1) { ... }
    g.add(bitSetPtr, bitSetPtr, const Imm(8));
    {
      final Label lNotLast = g.newLabel();
      g.jIf(lNotLast, UniCondition.ucmp_lt(bitSetPtr, bitSetEndMinus1));
      g.mov(localGlobalMask, const Imm(0));
      g.jIf(lDone, UniCondition.ucmp_gt(bitSetPtr, bitSetEndMinus1));
      g.bind(lNotLast);
    }
    g.add(commandData, commandData, const Imm(64 * 64));
    g.add(quantizedY0, quantizedY0, const Imm(64));
    {
      final Label lSameQueue = g.newLabel();
      g.jIf(lSameQueue, UniCondition.cmp_ne(commandData, commandDataEnd));
      g.load64(queue, queue, NativeCommandQueueLayout.kNext);
      loadQueue();
      g.bind(lSameQueue);
    }
    g.jmp(lLoop);

    g.bind(lDone);
    // proc_data.clear_pending_command_bit_set_mask();
    g.mov(globalMask, const Imm(0));
  }

  /// `CommandProcAsync::process_command()` into [status].
  void _emitProcessCommand(BaseReg cmd, BaseReg status, Label lOom) {
    final BaseReg type = g.g32('type');
    final Label lEnd = g.newLabel();
    final Label lBoxU = g.newLabel();
    final Label lAnalytic = g.newLabel();
    final Label lMaskA = g.newLabel();

    g.loadU8(type, cmd, _C.kType);
    g.mov(status, const Imm(_kDone));
    g.jIf(lBoxU,
        UniCondition.cmp_eq(type, const Imm(NativeCommandType.kFillBoxU)));
    g.jIf(lAnalytic,
        UniCondition.cmp_eq(type, const Imm(NativeCommandType.kFillAnalytic)));
    g.jIf(lMaskA,
        UniCondition.cmp_eq(type, const Imm(NativeCommandType.kFillBoxMaskA)));
    g.jIf(lEnd,
        UniCondition.cmp_ne(type, const Imm(NativeCommandType.kFillBoxA)));
    _emitFillBoxA(cmd, status);
    g.jmp(lEnd);

    g.bind(lBoxU);
    _emitFillBoxU(cmd, status);
    g.jmp(lEnd);

    g.bind(lMaskA);
    _emitFillBoxMaskA(cmd, status);
    g.jmp(lEnd);

    g.bind(lAnalytic);
    _emitFillAnalytic(cmd, status, lOom);
    g.bind(lEnd);
  }

  /// `command.get_pipe_fetch_data()` into a new register.
  BaseReg _fetchData(BaseReg cmd) {
    final BaseReg fetch = g.g64('fetch');
    final BaseReg flags = g.g32('cmdFlags');
    final Label l = g.newLabel();
    g.add(fetch, cmd, const Imm(_C.kSource));
    g.loadU8(flags, cmd, _C.kFlags);
    g.jIf(
        l,
        UniCondition.test_z(
            flags, const Imm(NativeCommandFlags.kHasStyleFetchData)));
    g.load64(fetch, cmd, _C.kSource);
    g.bind(l);
    return fetch;
  }

  /// `fill_func(&ctx_data, &fill_data, fetch_data)`.
  void _callFillFunc(BaseReg cmd) {
    final BaseReg fn = g.g64('fillFunc');
    g.load64(fn, cmd, _C.kFillFunc);
    final BaseReg fetch = _fetchData(cmd);
    g.callPtrArgs(fn, <BaseReg>[ctxData, fillData, fetch]);
  }

  /// `status = CommandStatus(boxY1 <= limit)`.
  void _statusLe(BaseReg status, BaseReg boxY1, BaseReg limit) {
    final Label l = g.newLabel();
    g.mov(status, const Imm(_kDone));
    g.jIf(l, UniCondition.scmp_le(boxY1, limit));
    g.mov(status, const Imm(_kContinue));
    g.bind(l);
  }

  void _emitFillBoxA(BaseReg cmd, BaseReg status) {
    final BaseReg y0 = g.g32('y0');
    final BaseReg y1 = g.g32('y1');
    final BaseReg t = g.g32('t');
    final BaseReg boxY1 = g.g32('boxY1');
    g.load32(y0, cmd, _C.kBoxY0);
    g.smax(y0, y0, bandY0);
    g.load32(boxY1, cmd, _C.kBoxY1);
    g.smin(y1, boxY1, bandY1);

    final Label lSkip = g.newLabel();
    g.jIf(lSkip, UniCondition.scmp_ge(y0, y1));
    // fill_data.init_box_a_8bpc(alpha, x0, y0, x1, y1).
    g.load32(t, cmd, _C.kAlpha);
    g.store32(fillData, _kFillAlpha, t);
    g.load32(t, cmd, _C.kBoxX0);
    g.store32(fillData, _kFillBoxX0, t);
    g.load32(t, cmd, _C.kBoxX1);
    g.store32(fillData, _kFillBoxX1, t);
    g.store32(fillData, _kFillBoxY0, y0);
    g.store32(fillData, _kFillBoxY1, y1);
    _callFillFunc(cmd);
    g.bind(lSkip);
    _statusLe(status, boxY1, bandY1);
  }

  void _emitFillBoxU(BaseReg cmd, BaseReg status) {
    final BaseReg y0 = g.g32('y0');
    final BaseReg y1 = g.g32('y1');
    final BaseReg boxY1 = g.g32('boxY1');
    g.load32(y0, cmd, _C.kBoxY0);
    g.smax(y0, y0, bandFixedY0);
    g.load32(boxY1, cmd, _C.kBoxY1);
    g.smin(y1, boxY1, bandFixedY1);

    final Label lSkip = g.newLabel();
    g.jIf(lSkip, UniCondition.scmp_ge(y0, y1));
    final BaseReg alpha = g.g32('alpha');
    final BaseReg x0 = g.g32('x0');
    final BaseReg x1 = g.g32('x1');
    g.load32(alpha, cmd, _C.kAlpha);
    g.load32(x0, cmd, _C.kBoxX0);
    g.load32(x1, cmd, _C.kBoxX1);
    _BoxUEmitter(g, wd, fillData).emit(alpha, x0, y0, x1, y1, lSkip);
    _callFillFunc(cmd);
    g.bind(lSkip);
    _statusLe(status, boxY1, bandFixedY1);
  }

  /// [MaskCommand] `init_type_and_span()` + value + advance.
  void _initMaskCommand(BaseReg base, int index, int type, BaseReg? x0,
      BaseReg? x1, Operand x0Imm, BaseReg? value, BaseReg? advance) {
    final int o = index * _M.kSize;
    final BaseReg t = g.g32('mc_t');
    final BaseReg z = g.g64('mc_z');
    if (x0 != null) {
      g.store32(base, o + _M.kX0, x0);
    } else {
      g.mov(t, x0Imm);
      g.store32(base, o + _M.kX0, t);
    }
    if (x1 != null) {
      g.shl(t, x1, const Imm(3));
      g.or_(t, t, Imm(type));
    } else {
      g.mov(t, Imm(type));
    }
    g.store32(base, o + _M.kX1AndType, t);
    g.mov(z, const Imm(0));
    g.store64(base, o + _M.kValue, value ?? z);
    g.store64(base, o + _M.kMaskAdvance, advance ?? z);
  }

  void _emitFillBoxMaskA(BaseReg cmd, BaseReg status) {
    final BaseReg y0 = g.g32('y0');
    final BaseReg y1 = g.g32('y1');
    final BaseReg boxY0 = g.g32('boxY0');
    final BaseReg boxY1 = g.g32('boxY1');
    g.load32(boxY0, cmd, _C.kBoxY0);
    g.smax(y0, boxY0, bandY0);
    g.load32(boxY1, cmd, _C.kBoxY1);
    g.smin(y1, boxY1, bandY1);

    final Label lSkip = g.newLabel();
    g.jIf(lSkip, UniCondition.scmp_ge(y0, y1));
    {
      final BaseReg img = g.g64('maskImage');
      final BaseReg maskX = g.g32('maskX');
      final BaseReg maskY = g.g32('maskY');
      final BaseReg stride = g.g64('maskStride');
      final BaseReg data = g.g64('maskData');
      final BaseReg t32 = g.g32('t32');
      final BaseReg t64 = g.g64('t64');
      final BaseReg alpha = g.g32('alpha');
      final BaseReg x0 = g.g32('x0');
      final BaseReg x1 = g.g32('x1');

      g.load64(img, cmd, _C.kMaskImage);
      g.load32(maskX, cmd, _C.kMaskOffsetX);
      g.load32(maskY, cmd, _C.kMaskOffsetY);
      g.sub(t32, y0, boxY0);
      g.add(maskY, maskY, t32);
      // mask_data = pixel_data + intptr_t(maskY) * stride + maskX * depth / 8.
      g.load64(data, img, NativeMaskImageLayout.kPixelData);
      g.load64(stride, img, NativeMaskImageLayout.kStride);
      g.mov(t64.r32, maskY);
      g.mul(t64, t64, stride);
      g.add(data, data, t64);
      g.load32(t32, img, NativeMaskImageLayout.kDepth);
      g.shr(t32, t32, const Imm(3));
      g.mul(t32, t32, maskX);
      g.mov(t64.r32, t32);
      g.add(data, data, t64);

      g.load32(alpha, cmd, _C.kAlpha);
      g.load32(x0, cmd, _C.kBoxX0);
      g.load32(x1, cmd, _C.kBoxX1);

      final BaseReg cmds = g.g64('maskCmds');
      g.add(cmds, wd, const Imm(_W.kMaskACommands));
      // vMaskCmd = alpha >= 255 ? kVMaskA8WithoutGA : kVMaskA8WithGA.
      final Label lWithGA = g.newLabel();
      final Label lInit = g.newLabel();
      g.jIf(lWithGA, UniCondition.ucmp_lt(alpha, const Imm(255)));
      _initMaskCommand(
          cmds, 0, _kVMaskA8WithoutGA, x0, x1, const Imm(0), data, stride);
      g.jmp(lInit);
      g.bind(lWithGA);
      _initMaskCommand(
          cmds, 0, _kVMaskA8WithGA, x0, x1, const Imm(0), data, stride);
      g.bind(lInit);
      // init_repeat().
      _initMaskCommand(cmds, 1, _kEndOrRepeat, null, null,
          const Imm(0xFFFFFFFF), null, null);

      // fill_data.init_mask_a(alpha, x0, y0, x1, y1, mask_commands).
      g.store32(fillData, _kFillAlpha, alpha);
      g.store32(fillData, _kFillBoxX0, x0);
      g.store32(fillData, _kFillBoxY0, y0);
      g.store32(fillData, _kFillBoxX1, x1);
      g.store32(fillData, _kFillBoxY1, y1);
      g.store64(fillData, _kFillMaskCommandData, cmds);
      _callFillFunc(cmd);
    }
    g.bind(lSkip);
    _statusLe(status, boxY1, bandY1);
  }

  /// `CommandProcAsync::fill_analytic()`.
  void _emitFillAnalytic(BaseReg cmd, BaseReg status, Label lOom) {
    const int kNext = NativeRasterLayout.kActiveNext;
    final BaseReg slot = g.g64('slot');
    final BaseReg edges = g.g64('edges');
    final BaseReg active = g.g64('active');
    final BaseReg current = g.g64('current');
    final BaseReg prev = g.g64('prev');
    final BaseReg pts = g.g64('pts');
    final BaseReg end = g.g64('end');
    final BaseReg signBit = g.g32('signBit');
    final BaseReg cmdFy0 = g.g32('cmdFy0');
    final BaseReg t32 = g.g32('t32');
    final BaseReg t64 = g.g64('t64');

    final Label lEnd = g.newLabel();
    final Label lNotFirst = g.newLabel();
    final Label lInitialized = g.newLabel();

    // SlotData::Analytic& proc_state = state_data_at(state_slot_index).
    g.load32(t32, cmd, _C.kAnalyticStateSlot);
    g.mov(t64.r32, t32);
    g.uc.addExt(slot, slots, t64, 16);

    g.load32(cmdFy0, cmd, _C.kAnalyticFixedY0);
    g.jIf(lNotFirst, UniCondition.scmp_ge(prevBandFy1, cmdFy0));
    {
      // First band of the command: initialize the state.
      g.load64(t64, cmd, _C.kAnalyticEdges);
      g.mov(edges, const Imm(0));
      final Label lNull = g.newLabel();
      g.jIf(lNull, UniCondition.cmp_eq(t64, const Imm(0)));
      g.uc.addExt(edges, edgeBase, t64, 4);
      g.bind(lNull);
      g.mov(active, const Imm(0));
      g.store64(slot, 0, edges);
      g.store64(slot, 8, active);
      g.mov(status, const Imm(_kDone));
      g.jIf(lEnd, UniCondition.cmp_eq(edges, const Imm(0)));
      g.jmp(lInitialized);
    }
    g.bind(lNotFirst);
    g.load64(edges, slot, 0);
    g.load64(active, slot, 8);
    g.bind(lInitialized);

    // Don't do anything if we haven't advanced enough.
    g.mov(status, const Imm(_kContinue));
    g.jIf(lEnd, UniCondition.ucmp_ge(cmdFy0, bandFixedY1));

    // ras.init(...): bandY0, band_height.
    for (final BaseReg r in <BaseReg>[
      e.xErr, e.yErr, e.xDlt, e.yDlt, e.xRem, e.yRem, e.xLift, e.yLift, //
      e.flags, e.signMask
    ]) {
      g.mov(r, const Imm(0));
    }
    g.mov(e.bandOffset, bandY0);
    e.resetBounds();
    g.sub(e.bandEnd, bandY1, const Imm(1));

    // fill_data.init_analytic(alpha, fill_rule, cell storage).
    g.load32(t32, cmd, _C.kAlpha);
    g.store32(fillData, _kFillAlpha, t32);
    {
      final BaseReg rule = g.g32('rule');
      final Label l = g.newLabel();
      g.load32(rule, cmd, _C.kAnalyticFillRule);
      g.mov(t32, const Imm(0xFFFFFFFF)); // FillRuleMask::kNonZeroMask
      g.jIf(l, UniCondition.cmp_eq(rule, const Imm(0)));
      g.mov(t32, const Imm(0x1FF)); // FillRuleMask::kEvenOddMask
      g.bind(l);
      g.store32(fillData, _kFillRuleMask, t32);
    }
    g.store64(fillData, _kFillBitTopPtr, e.bitPtrTop);
    g.store64(fillData, _kFillBitStride, e.bitStride);
    g.store64(fillData, _kFillCellTopPtr, e.cellPtrTop);
    g.store64(fillData, _kFillCellStride, e.cellStride);

    final Label lActiveLoop = g.newLabel();
    final Label lActiveDone = g.newLabel();
    final Label lAdvanceY = g.newLabel();
    final Label lRasterize = g.newLabel();
    final Label lEdgeDone = g.newLabel();
    final Label lSaveState = g.newLabel();
    final Label lEdgesDone = g.newLabel();
    final Label lFinish = g.newLabel();

    // AnalyticActiveEdge<int>** pPrev = &active; current = *pPrev;
    g.mov(prev, const Imm(0));
    g.mov(current, active);

    g.bind(lActiveLoop);
    g.jIf(lActiveDone, UniCondition.cmp_eq(current, const Imm(0)));
    g.load32(signBit, current, NativeRasterLayout.kActiveSignBit);
    e.setSignMaskFromBit(signBit);
    // if (current->state._ey1 < int(bandY0)) goto EdgeDone;
    g.load32(t32, current, NativeRasterLayout.kActiveState + 12);
    g.jIf(lEdgeDone, UniCondition.scmp_lt(t32, bandY0));
    e.restoreState(current, NativeRasterLayout.kActiveState);

    g.bind(lAdvanceY);
    e.emitAdvanceToY(bandY0);

    g.bind(lRasterize);
    e.emitRasterize(kNativeBandingOptions, lEdgeDone, lSaveState);

    // The edge is fully rasterized.
    g.bind(lEdgeDone);
    {
      final Label lPts = g.newLabel();
      final Label lPtsDone = g.newLabel();
      g.load64(pts, current, NativeRasterLayout.kActiveCur);
      g.load64(end, current, NativeRasterLayout.kActiveEnd);
      g.bind(lPts);
      g.jIf(lPtsDone, UniCondition.cmp_eq(pts, end));
      g.add(pts, pts, const Imm(8));
      // if (pts[-1].y <= int(bandFixedY0) || !ras.prepare(...)) continue;
      g.load32(t32, pts, -4);
      g.jIf(lPts, UniCondition.scmp_le(t32, bandFixedY0));
      a.prepareAt(pts, lPts);
      g.store64(current, NativeRasterLayout.kActiveCur, pts);
      g.jIf(lSaveState, UniCondition.ucmp_gt(e.ey0, e.bandEnd));
      g.jIf(lAdvanceY, UniCondition.scmp_lt(e.ey0, bandY0));
      g.jmp(lRasterize);

      g.bind(lPtsDone);
      g.mov(t64, current);
      g.load64(current, current, kNext);
      g.store64(t64, kNext, pooled);
      g.mov(pooled, t64);
      g.jmp(lActiveLoop);
    }

    // The edge is not fully rasterized and crosses the band.
    g.bind(lSaveState);
    e.saveState(current, NativeRasterLayout.kActiveState);
    a.storePrev(prev, active, current);
    g.mov(prev, current);
    g.load64(current, current, kNext);
    g.jmp(lActiveLoop);

    g.bind(lActiveDone);
    g.jIf(lFinish, UniCondition.cmp_eq(edges, const Imm(0)));
    {
      // if (!pooled) pooled = work_zone->alloc(...).
      final Label lHavePooled = g.newLabel();
      g.jIf(lHavePooled, UniCondition.cmp_ne(pooled, const Imm(0)));
      g.add(t64, poolPtr, const Imm(NativeRasterLayout.kActiveEdgeSize));
      final Label lAlloc = g.newLabel();
      g.jIf(lAlloc, UniCondition.ucmp_le(t64, poolEnd));
      // Failed to allocate memory for the current edge.
      g.or_(errorFlags, errorFlags,
          const Imm(kNativeContextErrorFlagOutOfMemory));
      g.mov(status, const Imm(_kDone));
      g.jmp(lEnd);
      g.bind(lAlloc);
      g.mov(pooled, poolPtr);
      g.mov(poolPtr, t64);
      g.mov(t64, const Imm(0));
      g.store64(pooled, kNext, t64);
      g.bind(lHavePooled);

      final Label lVec = g.newLabel();
      final Label lVecCont = g.newLabel();
      final Label lPts = g.newLabel();
      final Label lPtsCont = g.newLabel();
      final Label lLong = g.newLabel();

      g.bind(lVec);
      // pts = edges->pts + 1; end = edges->pts + edges->count();
      g.add(pts, edges, const Imm(16 + 8));
      // if (pts[-1].y >= int(bandFixedY1)) break;
      g.load32(t32, pts, -4);
      g.jIf(lEdgesDone, UniCondition.scmp_ge(t32, bandFixedY1));
      g.load32(t32, edges, 8);
      g.and_(signBit, t32, const Imm(1));
      g.shr(t32, t32, const Imm(1));
      g.mov(t64.r32, t32);
      g.uc.addExt(end, edges, t64, 8);
      g.add(end, end, const Imm(16));
      e.setSignMaskFromBit(signBit);
      // edges = edges->next;
      g.load32(t32, edges, 0);
      g.edgeAddress(edges, t32, edgeBase);
      // if (end[-1].y <= int(bandFixedY0)) continue;
      g.load32(t32, end, -4);
      g.jIf(lVecCont, UniCondition.scmp_le(t32, bandFixedY0));

      g.bind(lPts);
      g.add(pts, pts, const Imm(8));
      g.load32(t32, pts, -4);
      g.jIf(lPtsCont, UniCondition.scmp_le(t32, bandFixedY0));
      a.prepareAt(pts, lPtsCont);
      e.emitAdvanceToY(bandY0);
      g.jIf(lLong, UniCondition.ucmp_gt(e.ey1, e.bandEnd));
      e.emitRasterize(kNativeRasterizerOptions, lPtsCont, lPtsCont);

      g.bind(lLong);
      g.mov(current, pooled);
      g.load64(pooled, current, kNext);
      g.store32(current, NativeRasterLayout.kActiveSignBit, signBit);
      g.store64(current, NativeRasterLayout.kActiveCur, pts);
      g.store64(current, NativeRasterLayout.kActiveEnd, end);
      g.mov(t64, const Imm(0));
      g.store64(current, kNext, t64);
      g.jIf(lSaveState, UniCondition.ucmp_gt(e.ey0, e.bandEnd));
      g.jIf(lAdvanceY, UniCondition.scmp_lt(e.ey0, bandY0));
      g.jmp(lRasterize);

      g.bind(lPtsCont);
      g.jIf(lPts, UniCondition.cmp_ne(pts, end));
      g.bind(lVecCont);
      g.jIf(lVec, UniCondition.cmp_ne(edges, const Imm(0)));
    }
    g.bind(lEdgesDone);

    g.bind(lFinish);
    // *pPrev = nullptr;
    g.mov(t64, const Imm(0));
    a.storePrev(prev, active, t64);

    // proc_state.edges = edges; proc_state.active = active;
    g.store64(slot, 0, edges);
    g.store64(slot, 8, active);

    {
      final Label lNoBounds = g.newLabel();
      g.jIf(lNoBounds, UniCondition.ucmp_gt(e.cellMinX, e.cellMaxX));
      final BaseReg dstWidth = g.g32('dstWidth');
      g.load32(dstWidth, wd, _W.kDstWidth);
      g.add(t32, e.cellMaxX, const Imm(4));
      g.and_(t32, t32, const Imm(0xFFFFFFFC));
      g.umin(t32, t32, dstWidth);
      g.store32(fillData, _kFillBoxX0, e.cellMinX);
      g.store32(fillData, _kFillBoxX1, t32);
      g.store32(fillData, _kFillBoxY0, e.bandOffset);
      g.add(t32, e.bandEnd, const Imm(1));
      g.store32(fillData, _kFillBoxY1, t32);
      _callFillFunc(cmd);
      g.bind(lNoBounds);
    }

    // return CommandStatus(!edges && !active);
    g.mov(status, const Imm(_kContinue));
    g.jIf(lEnd, UniCondition.cmp_ne(edges, const Imm(0)));
    g.jIf(lEnd, UniCondition.cmp_ne(active, const Imm(0)));
    g.mov(status, const Imm(_kDone));
    g.bind(lEnd);
  }
}

/// `FillData::init_box_u_8bpc_24x8()` (pipedefs_p.h): writes the box, the
/// alpha, the mask commands and the mask data; jumps to [lFalse] where it
/// returns false.
final class _BoxUEmitter {
  _BoxUEmitter(this.g, this.wd, this.fillData);

  final NativeGpGen g;
  final BaseReg wd;
  final BaseReg fillData;

  static const int kInnerAlignment = 8;
  static const int kMaskScanlineWidth = 32;
  static const int kMaxMaskOnlyWidth = 20;

  late final BaseReg cmds = g.g64('cmds');
  late final BaseReg maskBuf = g.g64('maskBuf');
  late final BaseReg cmdPtr = g.g64('cmdPtr');

  /// Box members kept in registers and stored at the end.
  late final BaseReg bx0 = g.g32('bx0');
  late final BaseReg by0 = g.g32('by0');
  late final BaseReg bx1 = g.g32('bx1');
  late final BaseReg by1 = g.g32('by1');

  void _cmd(int index, int type, Operand x0, Operand? x1, Operand value,
      {bool valueIsPtr = false}) {
    final int o = index * NativeMaskCommandLayout.kSize;
    final BaseReg t = g.g32('bu_t');
    final BaseReg v = g.g64('bu_v');
    if (x0 is BaseReg) {
      g.store32(cmdPtr, o + NativeMaskCommandLayout.kX0, x0);
    } else {
      g.mov(t, x0);
      g.store32(cmdPtr, o + NativeMaskCommandLayout.kX0, t);
    }
    if (x1 is BaseReg) {
      g.shl(t, x1, const Imm(3));
      g.or_(t, t, Imm(type));
    } else {
      g.mov(t, Imm(type | (((x1 as Imm?)?.value ?? 0) << 3)));
    }
    g.store32(cmdPtr, o + NativeMaskCommandLayout.kX1AndType, t);
    if (value is BaseReg) {
      if (valueIsPtr) {
        g.store64(cmdPtr, o + NativeMaskCommandLayout.kValue, value);
      } else {
        g.mov(v.r32, value.r32);
        g.store64(cmdPtr, o + NativeMaskCommandLayout.kValue, v);
      }
    } else {
      g.mov(v, value);
      g.store64(cmdPtr, o + NativeMaskCommandLayout.kValue, v);
    }
    g.mov(v, const Imm(0));
    g.store64(cmdPtr, o + NativeMaskCommandLayout.kMaskAdvance, v);
  }

  void _initCMask(int index, BaseReg x0, BaseReg x1, BaseReg m) =>
      _cmd(index, _kCMask, x0, x1, m);

  void _initVMask(int index, BaseReg x0, BaseReg x1, BaseReg ptr) =>
      _cmd(index, _kVMaskA8WithGA, x0, x1, ptr, valueIsPtr: true);

  void _initEnd(int index) =>
      _cmd(index, _kEndOrRepeat, const Imm(1), null, const Imm(0));

  void _initRepeat(int index, BaseReg n) =>
      _cmd(index, _kEndOrRepeat, n, null, const Imm(0));

  /// `cmdPtr += cond ? n * sizeof(MaskCommand) : 0` where cond is `m != 0`.
  void _advanceIfNz(BaseReg m, int n) {
    final Label l = g.newLabel();
    g.jIf(l, UniCondition.cmp_eq(m, const Imm(0)));
    g.add(cmdPtr, cmdPtr, Imm(n * NativeMaskCommandLayout.kSize));
    g.bind(l);
  }

  /// `box.y0 += m == 0 ? 1 : 0`.
  void _y0IfZero(BaseReg m) {
    final Label l = g.newLabel();
    g.jIf(l, UniCondition.cmp_ne(m, const Imm(0)));
    g.add(by0, by0, const Imm(1));
    g.bind(l);
  }

  /// `box.y1 -= m == 0 ? 1 : 0`.
  void _y1IfZero(BaseReg m) {
    final Label l = g.newLabel();
    g.jIf(l, UniCondition.cmp_ne(m, const Imm(0)));
    g.sub(by1, by1, const Imm(1));
    g.bind(l);
  }

  /// `cmdPtr += h > 2 ? n * sizeof(MaskCommand) : 0`.
  void _advanceIfH2(BaseReg h, int n) {
    final Label l = g.newLabel();
    g.jIf(l, UniCondition.ucmp_le(h, const Imm(2)));
    g.add(cmdPtr, cmdPtr, Imm(n * NativeMaskCommandLayout.kSize));
    g.bind(l);
  }

  /// `write_box_u_mask_to_mask_buffer(dst, m)`: 4 zero bytes, then 28
  /// bytes of `m`.
  void _writeMaskRow(int rowOffset, BaseReg m) {
    final BaseReg v = g.g64('mrow');
    final BaseReg t = g.g64('mrow_t');
    // Broadcast the byte to 8 bytes.
    g.mov(v.r32, m.r32);
    g.and_(v, v, const Imm(0xFF));
    g.mov(t, const Imm(0x0101010101010101));
    g.mul(v, v, t);
    g.store64(maskBuf, rowOffset + 0, v);
    g.store64(maskBuf, rowOffset + 8, v);
    g.store64(maskBuf, rowOffset + 16, v);
    g.store64(maskBuf, rowOffset + 24, v);
    final BaseReg z = g.g32('mrow_z');
    g.mov(z, const Imm(0));
    g.store32(maskBuf, rowOffset, z);
  }

  /// `maskBuf[ptr + off] = m` with `ptr` a register offset.
  void _storeByte(BaseReg ptr, int off, BaseReg m) {
    final BaseReg a = g.g64('sb_a');
    g.add(a, maskBuf, ptr);
    g.storeU8(a, off, m);
  }

  void emit(BaseReg alpha, BaseReg x0, BaseReg y0, BaseReg x1, BaseReg y1,
      Label lFalse) {
    final Label lDone = g.newLabel();
    final BaseReg ax0 = g.g32('ax0');
    final BaseReg ay0 = g.g32('ay0');
    final BaseReg ax1 = g.g32('ax1');
    final BaseReg ay1 = g.g32('ay1');
    final BaseReg fx0 = g.g32('fx0');
    final BaseReg fy0 = g.g32('fy0');
    final BaseReg fx1 = g.g32('fx1');
    final BaseReg fy1 = g.g32('fy1');
    final BaseReg w = g.g32('w');
    final BaseReg h = g.g32('h');
    final BaseReg fy0A = g.g32('fy0A');
    final BaseReg fy1A = g.g32('fy1A');
    final BaseReg t = g.g32('t');
    final BaseReg hm2 = g.g32('hm2');

    g.add(cmds, wd, const Imm(NativeWorkDataLayout.kBoxUMaskCommands));
    g.add(maskBuf, wd, const Imm(NativeWorkDataLayout.kBoxUMaskData));
    g.mov(cmdPtr, cmds);

    g.shr(ax0, x0, const Imm(8));
    g.shr(ay0, y0, const Imm(8));
    g.add(ax1, x1, const Imm(0xFF));
    g.shr(ax1, ax1, const Imm(8));
    g.add(ay1, y1, const Imm(0xFF));
    g.shr(ay1, ay1, const Imm(8));

    g.and_(fx0, x0, const Imm(0xFF));
    g.and_(fy0, y0, const Imm(0xFF));
    g.sub(fx1, x1, const Imm(1));
    g.and_(fx1, fx1, const Imm(0xFF));
    g.add(fx1, fx1, const Imm(1));
    g.sub(fy1, y1, const Imm(1));
    g.and_(fy1, fy1, const Imm(0xFF));
    g.add(fy1, fy1, const Imm(1));

    g.sub(w, ax1, ax0);
    g.sub(h, ay1, ay0);
    g.sub(hm2, h, const Imm(2));

    // fy0 = (h == 1 ? fy1 : 256) - fy0;
    {
      final Label l = g.newLabel();
      g.mov(t, const Imm(256));
      g.jIf(l, UniCondition.cmp_ne(h, const Imm(1)));
      g.mov(t, fy1);
      g.bind(l);
      g.sub(fy0, t, fy0);
    }
    g.mul(fy0A, fy0, alpha);
    g.mul(fy1A, fy1, alpha);

    // alpha = 0xFF; box.reset(ax0, ay0, ax0 + w, ay0 + h);
    g.mov(t, const Imm(0xFF));
    g.store32(fillData, _kFillAlpha, t);
    g.mov(bx0, ax0);
    g.mov(by0, ay0);
    g.add(bx1, ax0, w);
    g.add(by1, ay0, h);
    g.store64(fillData, _kFillMaskCommandData, cmds);

    final BaseReg m0 = g.g32('m0');
    final BaseReg m1 = g.g32('m1');
    final BaseReg m2 = g.g32('m2');

    // Special case: w == 1.
    final Label lWide = g.newLabel();
    g.jIf(lWide, UniCondition.cmp_ne(w, const Imm(1)));
    {
      g.sub(fx0, fx1, fx0);
      g.mul(m0, fx0, fy0A);
      g.shr(m0, m0, const Imm(16));
      _initCMask(0, ax0, ax1, m0);
      _initEnd(1);

      final Label lNotSingleRow = g.newLabel();
      g.jIf(lNotSingleRow, UniCondition.cmp_ne(h, const Imm(1)));
      g.jIf(lFalse, UniCondition.cmp_eq(m0, const Imm(0)));
      g.jmp(lDone);
      g.bind(lNotSingleRow);

      _advanceIfNz(m0, 2);
      _y0IfZero(m0);

      g.mul(m1, fx0, alpha);
      g.shr(m1, m1, const Imm(8));
      _initCMask(0, ax0, ax1, m1);
      _initRepeat(1, hm2);
      _advanceIfH2(h, 2);

      g.mul(m2, fx0, fy1A);
      g.shr(m2, m2, const Imm(16));
      _initCMask(0, ax0, ax1, m2);
      _initEnd(1);
      _y1IfZero(m2);
      // return box.y0 < box.y1 && m1 != 0;
      g.jIf(lFalse, UniCondition.scmp_ge(by0, by1));
      g.jIf(lFalse, UniCondition.cmp_eq(m1, const Imm(0)));
      g.jmp(lDone);
    }

    g.bind(lWide);
    final BaseReg m0x1 = g.g32('m0x1');
    final BaseReg m1x1 = alpha;
    final BaseReg m2x1 = g.g32('m2x1');
    g.shr(m0x1, fy0A, const Imm(8));
    g.shr(m2x1, fy1A, const Imm(8));
    // fx0 = 256 - fx0;
    g.mov(t, const Imm(256));
    g.sub(fx0, t, fx0);

    final Label lFractional = g.newLabel();
    g.and_(t, fx0, fx1);
    g.jIf(lFractional, UniCondition.cmp_ne(t, const Imm(256)));
    {
      _initCMask(0, ax0, ax1, m0x1);
      _initEnd(1);
      _advanceIfNz(m0x1, 2);
      _y0IfZero(m0x1);

      _initCMask(0, ax0, ax1, m1x1);
      _initRepeat(1, hm2);
      _advanceIfH2(h, 2);

      _initCMask(0, ax0, ax1, m2x1);
      _initEnd(1);
      _y1IfZero(m2x1);
      g.jIf(lFalse, UniCondition.scmp_ge(by0, by1));
      g.jmp(lDone);
    }

    g.bind(lFractional);
    final BaseReg m0x0 = g.g32('m0x0');
    final BaseReg m0x2 = g.g32('m0x2');
    final BaseReg m1x0 = g.g32('m1x0');
    final BaseReg m1x2 = g.g32('m1x2');
    final BaseReg m2x0 = g.g32('m2x0');
    final BaseReg m2x2 = g.g32('m2x2');
    g.mul(m0x0, fx0, fy0A);
    g.shr(m0x0, m0x0, const Imm(16));
    g.mul(m0x2, fx1, fy0A);
    g.shr(m0x2, m0x2, const Imm(16));
    _writeMaskRow(kMaskScanlineWidth * 0, m0x1);
    g.storeU8(maskBuf, kMaskScanlineWidth * 0 + 4, m0x0);

    g.mul(m1x0, fx0, alpha);
    g.shr(m1x0, m1x0, const Imm(8));
    g.mul(m1x2, fx1, alpha);
    g.shr(m1x2, m1x2, const Imm(8));
    _writeMaskRow(kMaskScanlineWidth * 1, m1x1);
    g.storeU8(maskBuf, kMaskScanlineWidth * 1 + 4, m1x0);

    g.mul(m2x0, fx0, fy1A);
    g.shr(m2x0, m2x0, const Imm(16));
    g.mul(m2x2, fx1, fy1A);
    g.shr(m2x2, m2x2, const Imm(16));
    _writeMaskRow(kMaskScanlineWidth * 2, m2x1);
    g.storeU8(maskBuf, kMaskScanlineWidth * 2 + 4, m2x0);

    // maskPtr = 4 (a byte offset into the mask buffer, 64-bit register).
    final BaseReg maskPtr = g.g64('maskPtr');
    g.mov(maskPtr, const Imm(4));

    // wAlign = align_up_diff(w, 4); if (wAlign > ax0) wAlign = 0;
    final BaseReg wAlign = g.g32('wAlign');
    g.neg(wAlign, w);
    g.and_(wAlign, wAlign, const Imm(3));
    {
      final Label l = g.newLabel();
      g.jIf(l, UniCondition.ucmp_le(wAlign, ax0));
      g.mov(wAlign, const Imm(0));
      g.bind(l);
    }
    g.sub(ax0, ax0, wAlign);
    g.add(w, w, wAlign);
    {
      final BaseReg t64 = g.g64('t64');
      g.mov(t64.r32, wAlign);
      g.sub(maskPtr, maskPtr, t64);
    }

    BaseReg rowPtr(int row) {
      final BaseReg p = g.g64('rowPtr');
      g.add(p, maskBuf, maskPtr);
      if (row != 0) g.add(p, p, Imm(kMaskScanlineWidth * row));
      return p;
    }

    final Label lInner = g.newLabel();
    g.jIf(lInner, UniCondition.ucmp_gt(w, const Imm(kMaxMaskOnlyWidth)));
    {
      // maskBuf[maskPtr + 32 * k + w - 1] = mkx2.
      final BaseReg idx = g.g64('idx');
      g.mov(idx.r32, w);
      g.sub(idx, idx, const Imm(1));
      g.add(idx, idx, maskPtr);
      _storeByte(idx, kMaskScanlineWidth * 0, m0x2);
      _storeByte(idx, kMaskScanlineWidth * 1, m1x2);
      _storeByte(idx, kMaskScanlineWidth * 2, m2x2);

      _initVMask(0, ax0, ax1, rowPtr(0));
      _initEnd(1);
      _advanceIfNz(m0x1, 2);
      _y0IfZero(m0x1);

      _initVMask(0, ax0, ax1, rowPtr(1));
      _initRepeat(1, hm2);
      _advanceIfH2(h, 2);

      _initVMask(0, ax0, ax1, rowPtr(2));
      _initEnd(1);
      _y1IfZero(m2x1);
      g.jIf(lFalse, UniCondition.scmp_ge(by0, by1));
      g.jmp(lDone);
    }

    g.bind(lInner);
    {
      final BaseReg innerWidth = g.g32('innerWidth');
      final BaseReg innerEnd = g.g32('innerEnd');
      final BaseReg tailWidth = g.g32('tailWidth');
      final BaseReg ax0p4 = g.g32('ax0p4');
      final BaseReg maskTail = g.g64('maskTail');
      g.sub(innerWidth, w, const Imm(5));
      g.and_(innerWidth, innerWidth,
          const Imm(~(kInnerAlignment - 1) & 0xFFFFFFFF));
      g.add(ax0p4, ax0, const Imm(4));
      g.add(innerEnd, ax0p4, innerWidth);
      g.sub(tailWidth, ax1, innerEnd);
      // maskTail = maskPtr + 16 - tailWidth.
      {
        final BaseReg t64 = g.g64('t64');
        g.add(maskTail, maskPtr, const Imm(16));
        g.mov(t64.r32, tailWidth);
        g.sub(maskTail, maskTail, t64);
      }

      _storeByte(maskPtr, kMaskScanlineWidth * 0 + 15, m0x2);
      _storeByte(maskPtr, kMaskScanlineWidth * 1 + 15, m1x2);
      _storeByte(maskPtr, kMaskScanlineWidth * 2 + 15, m2x2);

      BaseReg tailPtr(int row) {
        final BaseReg p = g.g64('tailPtr');
        g.add(p, maskBuf, maskTail);
        if (row != 0) g.add(p, p, Imm(kMaskScanlineWidth * row));
        return p;
      }

      _initVMask(0, ax0, ax0p4, rowPtr(0));
      _initCMask(1, ax0p4, innerEnd, m0x1);
      _initVMask(2, innerEnd, ax1, tailPtr(0));
      _initEnd(3);
      _advanceIfNz(m0x1, 4);
      _y0IfZero(m0x1);

      _initVMask(0, ax0, ax0p4, rowPtr(1));
      _initCMask(1, ax0p4, innerEnd, m1x1);
      _initVMask(2, innerEnd, ax1, tailPtr(1));
      _initRepeat(3, hm2);
      _advanceIfH2(h, 4);

      _initVMask(0, ax0, ax0p4, rowPtr(2));
      _initCMask(1, ax0p4, innerEnd, m2x1);
      _initVMask(2, innerEnd, ax1, tailPtr(2));
      _initEnd(3);
      _y1IfZero(m2x1);
      g.jIf(lFalse, UniCondition.scmp_ge(by0, by1));
    }

    g.bind(lDone);
    g.store32(fillData, _kFillBoxX0, bx0);
    g.store32(fillData, _kFillBoxY0, by0);
    g.store32(fillData, _kFillBoxX1, bx1);
    g.store32(fillData, _kFillBoxY1, by1);
  }
}
