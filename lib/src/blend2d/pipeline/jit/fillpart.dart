// Port of blend2d/pipeline/jit/fillpart_p.h and fillpart.cpp.

part of 'jit.dart';

// bl::Pipeline::JIT::FillPart - Utilities
// =======================================

int _calculateCoverageByteCount(PixelCount pixelCount, PixelType pixelType,
    PixelCoverageFormat coverageFormat) {
  var dataWidth = DataWidth.k8;

  switch (coverageFormat) {
    case PixelCoverageFormat.kPacked:
      dataWidth = DataWidth.k8;

    case PixelCoverageFormat.kUnpacked:
      dataWidth = DataWidth.k16;

    default:
      throw StateError('not reached');
  }

  var count = pixelCount;
  switch (pixelType) {
    case PixelType.kA8:
      break;

    case PixelType.kRGBA32:
      count *= 4;

    default:
      throw StateError('not reached');
  }

  return (1 << dataWidth.id) * count;
}

void _initVecCoverage(
    PipeCompiler pc,
    VecArray dst,
    PixelCount maxPixelCount,
    VecWidth accVecWidth,
    VecWidth maxVecWidth,
    PixelType pixelType,
    PixelCoverageFormat coverageFormat) {
  final coverageByteCount =
      _calculateCoverageByteCount(maxPixelCount, pixelType, coverageFormat);
  final vecWidth = vecWidthForByteCount(maxVecWidth, coverageByteCount);
  final vecCount = vecCountForByteCount(vecWidth, coverageByteCount);

  pc.newVecArray(dst, vecCount,
      VecWidth.values[math.max(vecWidth.id, accVecWidth.id)], 'vm');

  // The width of the register must match the accumulator (as otherwise
  // AsmJit could spill and only load a part of it in case the vector width of
  // `dst` is smaller).
  dst.setVecWidth(vecWidth);
}

void _passVecCoverage(VecArray dst, VecArray src, PixelCount pixelCount,
    PixelType pixelType, PixelCoverageFormat coverageFormat) {
  final coverageByteCount =
      _calculateCoverageByteCount(pixelCount, pixelType, coverageFormat);
  final vecWidth =
      vecWidthForByteCount(vecWidthOfReg(src[0]), coverageByteCount);
  final vecCount = vecCountForByteCount(vecWidth, coverageByteCount);

  // We can use at most what was given to us, or less in case that the current
  // `pixel_count` is less than `max_pixel_count` passed to
  // `init_vec_coverage()`.
  assert(vecCount <= src.size);

  dst.init([for (var i = 0; i < vecCount; i++) src[i].cloneAsWidth(vecWidth)]);
}

/// `x86::shuffle_imm(a, b, c, d)`.
int _fillX86ShuffleImm(int a, int b, int c, int d) =>
    (a << 6) | (b << 4) | (c << 2) | d;

/// `Perm2x128` of ujitbase.h.
abstract final class _Perm2x128 {
  static const int kALo = 0;
  static const int kZero = 8;
}

/// `perm_2x128_imm(hi, lo)` of ujitbase.h.
int _fillPerm2x128Imm(int hi, int lo) => (hi << 4) | lo;

// bl::Pipeline::JIT::FillPart
// ===========================

/// Pipeline fill part (`FillPart`).
class FillPart extends PipePart {
  static const int kIndexDstPart = 0;
  static const int kIndexCompOpPart = 1;

  /// Fill type.
  final int _fillType;

  FillPart(PipeCompiler pc, this._fillType, FetchPixelPtrPart dstPart,
      CompOpPart compOpPart)
      : super(pc, PipePartType.kFill) {
    // Initialize the children of this part.
    _children[kIndexDstPart] = dstPart;
    _children[kIndexCompOpPart] = compOpPart;
    _childCount = 2;
  }

  /// Returns the destination pixel pointer fetch part.
  FetchPixelPtrPart get dstPart =>
      _children[kIndexDstPart]! as FetchPixelPtrPart;

  /// Sets the destination pixel pointer fetch part.
  void setDstPart(FetchPixelPtrPart part) => _children[kIndexDstPart] = part;

  /// Returns the composition part.
  CompOpPart get compOpPart => _children[kIndexCompOpPart]! as CompOpPart;

  /// Sets the composition part (upstream declares the parameter as
  /// `FetchPixelPtrPart*`).
  void setCompOpPart(PipePart part) => _children[kIndexCompOpPart] = part;

  /// Returns fill type.
  int get fillType => _fillType;

  /// Tests whether the fill type matches `fillType`.
  bool isFillType(int fillType) => _fillType == fillType;

  /// Tests whether fill-type is analytic.
  bool get isAnalyticFill => _fillType == FillType.kAnalytic;

  /// Compiles the fill part.
  void compile(PipeFunction fn) {
    throw StateError('not reached');
  }
}

// bl::Pipeline::JIT::FillBoxAPart
// ===============================

/// `FillBoxAPart`.
final class FillBoxAPart extends FillPart {
  FillBoxAPart(
      PipeCompiler pc, FetchPixelPtrPart dstPart, CompOpPart compOpPart)
      : super(pc, FillType.kBoxA, dstPart, compOpPart) {
    addPartFlags(PipePartFlags.kRectFill);
    _maxVecWidthSupported = pc.kMaxPlatformWidth;
  }

  @override
  void compile(PipeFunction fn) {
    // Prepare
    // -------

    _initGlobalHook(cc.cursor);

    final dstBpp = dstPart.bpp;
    final isSrcCopyFill = compOpPart.isSrcCopy && compOpPart.srcPart.isSolid;

    // Local Registers
    // ---------------

    final ctxData = fn.ctxData; // Reg/Init.
    final fillData = fn.fillData; // Reg/Init.

    final dstPtr = pc.newGpz('dst_ptr'); // Reg.
    final dstStride = pc.newGpz('dst_stride'); // Reg/Mem.

    final x = pc.newGp32('x'); // Reg.
    final y = pc.newGp32('y'); // Reg/Mem.
    final w = pc.newGp32('w'); // Reg/Mem.
    final gaSm = pc.newGp32('ga.sm'); // Reg/Tmp.

    final L = pc.layout;

    // Prolog
    // ------

    pc.load(dstStride, memPtr(ctxData, L.ctx('dst.stride')));
    pc.loadU32(y, memPtr(fillData, L.fillBoxA('box.y0')));
    pc.loadU32(w, memPtr(fillData, L.fillBoxA('box.x0')));

    pc.mul(dstPtr, dstStride, y.cloneAs(dstPtr));

    dstPart.initPtr(dstPtr);
    compOpPart.init(fn, w, y, 1);

    pc.addExt(dstPtr, dstPtr, w, dstBpp);
    pc.sub(w, memPtr(fillData, L.fillBoxA('box.x1')), w);
    pc.sub(y, memPtr(fillData, L.fillBoxA('box.y1')), y);
    pc.mul(x, w, dstBpp);
    pc.add(dstPtr, dstPtr, memPtr(ctxData, L.ctx('dst.pixel_data')));

    if (isSrcCopyFill) {
      final L_NotStride = pc.newLabel();

      pc.j(L_NotStride, cmpNe(x.cloneAs(dstStride), dstStride));
      pc.mul(w, w, y);
      pc.mov(y, 1);
      pc.bind(L_NotStride);
    } else {
      // Only subtract from destination stride if this is not a solid
      // rectangular fill.
      pc.sub(dstStride, dstStride, x.cloneAs(dstStride));
    }

    // Loop
    // ----

    if (compOpPart.shouldOptimizeOpaqueFill()) {
      final L_SemiAlphaInit = pc.newLabel();
      final L_End = pc.newLabel();

      pc.loadU32(gaSm, memPtr(fillData, L.fillBoxA('alpha')));
      pc.j(L_SemiAlphaInit, cmpNe(gaSm, 255));

      // Full Alpha
      // ----------

      if (isSrcCopyFill) {
        // Optimize fill rect if it can be implemented as a memset. The main
        // reason is that if the width is reasonably small we want to only
        // check that condition once.
        compOpPart.cMaskInitOpaque();
        assert(compOpPart._solidOpt.px != null);

        inlineFillRectLoop(pc, dstPtr, dstStride, w, y,
            compOpPart._solidOpt.px!, dstPart.bpp, L_End);
        compOpPart.cMaskFini();
      } else {
        final L_AdvanceY = pc.newLabel();
        final L_ProcessY = pc.newLabel();

        compOpPart.cMaskInitOpaque();
        pc.j(L_ProcessY);

        pc.bind(L_AdvanceY);
        compOpPart.advanceY();
        pc.add(dstPtr, dstPtr, dstStride);

        pc.bind(L_ProcessY);
        pc.mov(x, w);
        compOpPart.startAtX(pc._gpNone);
        compOpPart.cMaskGenericLoop(x);
        pc.j(L_AdvanceY, subNz(y, 1));

        compOpPart.cMaskFini();
        pc.j(L_End);
      }

      // Semi Alpha
      // ----------

      {
        final L_AdvanceY = pc.newLabel();
        final L_ProcessY = pc.newLabel();

        pc.bind(L_SemiAlphaInit);

        if (isSrcCopyFill) {
          // This was not accounted yet as `inline_fill_rect_loop()` expects
          // full stride, so we have to account this now.
          pc.sub(dstStride, dstStride, x.cloneAs(dstStride));
        }

        compOpPart.cMaskInit(gaSm, null);
        pc.j(L_ProcessY);

        pc.bind(L_AdvanceY);
        compOpPart.advanceY();
        pc.add(dstPtr, dstPtr, dstStride);

        pc.bind(L_ProcessY);
        pc.mov(x, w);
        compOpPart.startAtX(pc._gpNone);
        compOpPart.cMaskGenericLoop(x);
        pc.j(L_AdvanceY, subNz(y, 1));

        compOpPart.cMaskFini();
        pc.bind(L_End);
      }
    } else {
      final L_AdvanceY = pc.newLabel();
      final L_ProcessY = pc.newLabel();

      compOpPart.cMaskInit(memPtr(fillData, L.fillBoxA('alpha')));
      pc.j(L_ProcessY);

      pc.bind(L_AdvanceY);
      compOpPart.advanceY();
      pc.add(dstPtr, dstPtr, dstStride);

      pc.bind(L_ProcessY);
      pc.mov(x, w);
      compOpPart.startAtX(pc._gpNone);
      compOpPart.cMaskGenericLoop(x);
      pc.j(L_AdvanceY, subNz(y, 1));

      compOpPart.cMaskFini();
    }

    // Epilog
    // ------

    compOpPart.fini();
    _finiGlobalHook();
  }
}

// bl::Pipeline::JIT::FillMaskPart
// ===============================

/// `FillMaskPart`.
final class FillMaskPart extends FillPart {
  FillMaskPart(
      PipeCompiler pc, FetchPixelPtrPart dstPart, CompOpPart compOpPart)
      : super(pc, FillType.kMask, dstPart, compOpPart) {
    _maxVecWidthSupported = pc.kMaxPlatformWidth;
  }

  @override
  void compile(PipeFunction fn) {
    // EndOrRepeat is expected to be zero for fast termination of the
    // scanline.
    assert(MaskCommandType.kEndOrRepeat == 0);

    // Prepare
    // -------

    _initGlobalHook(cc.cursor);

    final L = pc.layout;
    final dstBpp = dstPart.bpp;
    final kMaskCmdSize = L.maskCommandSize;

    final labelAlignment = pc.isX86Family ? 8 : 4;

    // Local Labels
    // ------------

    final L_ScanlineInit = pc.newLabel();
    final L_ScanlineDone = pc.newLabel();
    final L_ScanlineSkip = pc.newLabel();

    final L_ProcessNext = pc.newLabel();
    final L_ProcessCmd = pc.newLabel();
    final L_CMaskInit = pc.newLabel();
    final L_VMaskA8WithoutGA = pc.newLabel();
    final L_End = pc.newLabel();

    // Local Registers
    // ---------------

    final ctxData = fn.ctxData; // Reg/Init.
    final fillData = fn.fillData; // Reg/Init.

    final dstPtr = pc.newGpz('dst_ptr'); // Reg.
    final dstStride = pc.newGpz('dst_stride'); // Reg/Mem.

    final i = pc.newGp32('i'); // Reg.
    final x = pc.newGp32('x'); // Reg.
    final y = pc.newGp32('y'); // Reg/Mem.

    final cmdType = pc.newGp32('cmd_type'); // Reg/Tmp.
    final cmdPtr = pc.newGpz('cmd_ptr'); // Reg/Mem.
    final cmdBegin = pc.newGpz('cmd_begin'); // Mem.
    final maskValue = pc.newGpz('mask_value'); // Reg.
    final maskAdvance = pc.newGpz('mask_advance'); // Reg/Tmp

    final ga = GlobalAlpha();

    // Prolog
    // ------

    // Initialize the destination.
    pc.load(dstStride, memPtr(ctxData, L.ctx('dst.stride')));
    pc.loadU32(y, memPtr(fillData, L.fill('mask.box.y0')));

    pc.mul(dstPtr, dstStride, y.cloneAs(dstPtr));
    pc.add(dstPtr, dstPtr, memPtr(ctxData, L.ctx('dst.pixel_data')));

    // Initialize pipeline parts.
    dstPart.initPtr(dstPtr);
    compOpPart.init(fn, pc._gpNone, y, 1);

    // Initialize mask pointers.
    pc.load(cmdPtr, memPtr(fillData, L.fill('mask.mask_command_data')));

    // Initialize global alpha.
    ga.initFromMem(pc, memPtr(fillData, L.fill('mask.alpha')));

    // y = fill_data->box.y1 - fill_data->box.y0;
    pc.sub(y, memPtr(fillData, L.fill('mask.box.y1')), y);
    pc.j(L_ScanlineInit);

    // Scanline Done
    // -------------

    final repeat = pc.newGp32('repeat');

    pc.align(AlignMode.code, labelAlignment);
    pc.bind(L_ScanlineDone);
    deadvanceDstPtr(dstPtr, x, dstBpp);

    pc.bind(L_ScanlineSkip);
    pc.loadU32(repeat, memPtr(cmdPtr, L.maskCommand('_x0')));
    pc.j(L_End, subZ(y, 1));

    pc.sub(repeat, repeat, 1);
    pc.add(dstPtr, dstPtr, dstStride);
    pc.storeU32(memPtr(cmdPtr, L.maskCommand('_x0')), repeat);
    pc.add(cmdPtr, cmdPtr, kMaskCmdSize);
    compOpPart.advanceY();
    pc.cmov(cmdPtr, cmdBegin, cmpNe(repeat, 0));

    // Scanline Init
    // -------------

    pc.bind(L_ScanlineInit);
    pc.loadU32(cmdType, memPtr(cmdPtr, L.maskCommand('_x1_and_type')));
    pc.mov(cmdBegin, cmdPtr);
    pc.loadU32(x, memPtr(cmdPtr, L.maskCommand('_x0')));
    // This is not really common, but it's possible to skip entire scanlines
    // with `kEndOrRepeat`.
    pc.j(L_ScanlineSkip, testZ(cmdType, MaskCommand.kTypeMask));

    pc.addScaled(dstPtr, x.cloneAs(dstPtr), dstBpp);
    compOpPart.startAtX(x);
    pc.j(L_ProcessCmd);

    // Process Command
    // ---------------

    pc.bind(L_ProcessNext);
    pc.loadU32(
        cmdType, memPtr(cmdPtr, kMaskCmdSize + L.maskCommand('_x1_and_type')));
    pc.loadU32(i, memPtr(cmdPtr, kMaskCmdSize + L.maskCommand('_x0')));
    pc.add(cmdPtr, cmdPtr, kMaskCmdSize);
    pc.j(L_ScanlineDone, testZ(cmdType, MaskCommand.kTypeMask));

    // Only emit the jump if there is something significant to skip.
    if (compOpPart.hasPartFlag(PipePartFlags.kAdvanceXIsSimple)) {
      pc.sub(i, i, x);
    } else {
      pc.j(L_ProcessCmd, subZ(i, x));
    }

    pc.add(x, x, i);
    pc.addScaled(dstPtr, i.cloneAs(dstPtr), dstBpp);
    compOpPart.advanceX(x, i);

    pc.bind(L_ProcessCmd);

    if (pc.isX86Family && pc.hasBmi2 && pc.is64Bit) {
      // This saves one instruction on X86_64 as RORX provides a
      // non-destructive destination.
      pc.ror(i.r64, cmdType.r64, MaskCommand.kTypeBits);
    } else {
      pc.shr(i, cmdType, MaskCommand.kTypeBits);
    }

    pc.and_(cmdType, cmdType, MaskCommand.kTypeMask);
    pc.sub(i, i, x);
    pc.load(maskValue, memPtr(cmdPtr, L.maskCommand('_value.data')));
    pc.add(x, x, i);

    // We know the command is not kEndOrRepeat, which allows this little
    // trick.
    pc.j(L_CMaskInit, cmpEq(cmdType, MaskCommandType.kCMask));

    // VMask Command
    // -------------

    // Increments the advance in the mask command in case it would be
    // repeated.
    pc.load(maskAdvance, memPtr(cmdPtr, L.maskCommand('_mask_advance')));
    pc.memAdd(memPtr(cmdPtr, L.maskCommand('_value.ptr')), maskAdvance);

    pc.j(L_VMaskA8WithoutGA, cmpEq(cmdType, MaskCommandType.kVMaskA8WithoutGA));
    compOpPart.vMaskGenericLoop(i, dstPtr, maskValue, null, L_ProcessNext);

    pc.bind(L_VMaskA8WithoutGA);
    compOpPart.vMaskGenericLoop(i, dstPtr, maskValue, ga, L_ProcessNext);

    // CMask Command
    // -------------

    pc.align(AlignMode.code, labelAlignment);
    pc.bind(L_CMaskInit);
    if (compOpPart.shouldOptimizeOpaqueFill()) {
      final L_CLoop_Msk = pc.newLabel();
      pc.j(L_CLoop_Msk, cmpNe(maskValue.r32, 255));

      compOpPart.cMaskInitOpaque();
      compOpPart.cMaskGenericLoop(i);
      compOpPart.cMaskFini();
      pc.j(L_ProcessNext);

      pc.align(AlignMode.code, labelAlignment);
      pc.bind(L_CLoop_Msk);
    }

    compOpPart.cMaskInit(maskValue.r32, null);
    compOpPart.cMaskGenericLoop(i);
    compOpPart.cMaskFini();
    pc.j(L_ProcessNext);

    // Epilog
    // ------

    pc.bind(L_End);
    compOpPart.fini();
    _finiGlobalHook();
  }

  void deadvanceDstPtr(BaseReg dstPtr, BaseReg x, int dstBpp) {
    final xAdv = x.cloneAs(dstPtr);

    if (dstBpp > 0 && (dstBpp & (dstBpp - 1)) == 0) {
      if (dstBpp > 1) pc.shl(xAdv, xAdv, _ctz32(dstBpp));
      pc.sub(dstPtr, dstPtr, xAdv);
    } else {
      final dstAdv = pc.newGpz('dst_adv');
      pc.mul(dstAdv, xAdv, dstBpp);
      pc.sub(dstPtr, dstPtr, dstAdv);
    }
  }
}

// bl::Pipeline::JIT::FillAnalyticPart
// ===================================

/// `FillAnalyticPart`.
final class FillAnalyticPart extends FillPart {
  FillAnalyticPart(
      PipeCompiler pc, FetchPixelPtrPart dstPart, CompOpPart compOpPart)
      : super(pc, FillType.kAnalytic, dstPart, compOpPart) {
    _maxVecWidthSupported = pc.kMaxPlatformWidth;
  }

  /// `vec_width()`.
  VecWidth get vecWidth =>
      VecWidth.values[math.min(pc.vecWidth.id, VecWidth.k256.id)];

  /// `BitOrder::kPrivate` of the target: LSB on X86, MSB elsewhere
  /// (blend2d/support/bitops_p.h).
  bool get _bitOrderPrivateIsLSB => pc.isX86Family;

  /// `count_zeros()`: CTZ (LSB bit order) or CLZ (MSB bit order).
  void countZeros(BaseReg dst, BaseReg src) {
    final op = _bitOrderPrivateIsLSB ? UniOpRR.ctz : UniOpRR.clz;
    pc.emit2i(op, dst, src);
  }

  /// `shift_mask()`: SLL (LSB bit order) or SRL (MSB bit order).
  void shiftMask(BaseReg dst, BaseReg src1, BaseReg src2) {
    final op = _bitOrderPrivateIsLSB ? UniOpRRR.sll : UniOpRRR.srl;
    pc.emit3i(op, dst, src1, src2);
  }

  @override
  void compile(PipeFunction fn) {
    // Prepare
    // -------

    _initGlobalHook(cc.cursor);

    final L = pc.layout;
    final pixelType = compOpPart.pixelType;
    final coverageFormat = compOpPart.coverageFormat;

    final dstBpp = dstPart.bpp;
    final maxPixels = compOpPart.maxPixels;

    // v_proc SIMD width describes SIMD width used to accumulate coverages and
    // then to calculate alpha masks. In general if we only calculate 4
    // coverages at once we only need 128-bit SIMD. However, 8 and more
    // coverages need 256-bit SIMD or higher, if available. At the moment we
    // use always a single register for this purpose, so SIMD width determines
    // how many pixels we can process in a v_mask loop at a time.
    var vProcPixelCount = 0;
    var vProcWidth = pc.vecWidth;

    if (pc.vecWidth.id >= VecWidth.k256.id && maxPixels >= 8) {
      vProcPixelCount = 8;
      vProcWidth = VecWidth.k256;
    } else {
      vProcPixelCount = math.min(maxPixels, 4);
      vProcWidth = VecWidth.k128;
    }

    // `sizeof(BLBitWord)` (`uintptr_t`).
    final bwSize = pc.registerSize;
    final bwSizeInBits = bwSize * 8;

    const pixelsPerOneBit = 4;
    final pixelsPerOneBitShift = _ctz32(pixelsPerOneBit);

    var pixelGranularity = pixelsPerOneBit;
    final pixelsPerBitWord = pixelsPerOneBit * bwSizeInBits;
    final pixelsPerBitWordShift = _ctz32(pixelsPerBitWord);

    if (compOpPart.maxPixelsOfChildren < 4) pixelGranularity = 1;

    // Local Labels
    // ------------

    final L_BitScan_Init = pc.newLabel();
    final L_BitScan_Iter = pc.newLabel();
    final L_BitScan_Match = pc.newLabel();
    final L_BitScan_End = pc.newLabel();

    final L_VLoop_Init = pc.newLabel();
    final L_CLoop_Init = pc.newLabel();

    Label? L_VTail_Init;

    if (maxPixels >= 4) {
      L_VTail_Init = pc.newLabel();
    }

    final L_Scanline_Done0 = pc.newLabel();
    final L_Scanline_Done1 = pc.newLabel();
    final L_Scanline_AdvY = pc.newLabel();
    final L_Scanline_Iter = pc.newLabel();
    final L_Scanline_Init = pc.newLabel();

    final L_End = pc.newLabel();

    // Local Registers
    // ---------------

    final ctxData = fn.ctxData; // Init.
    final fillData = fn.fillData; // Init.

    final dstPtr = pc.newGpz('dst_ptr'); // Reg.
    final dstStride = pc.newGpz('dst_stride'); // Mem.

    final bitPtr = pc.newGpz('bit_ptr'); // Reg.
    final bitPtrEnd = pc.newGpz('bit_ptr_end'); // Reg/Mem.

    final bitPtrRunLen = pc.newGpz('bit_ptr_run_len'); // Mem.
    final bitPtrSkipLen = pc.newGpz('bit_ptr_skip_len'); // Mem.

    final cellPtr = pc.newGpz('cell_ptr'); // Reg.
    final cellStride = pc.newGpz('cell_stride'); // Mem.

    final x0 = pc.newGp32('x0'); // Reg
    final xOff = pc.newGp32('x_off'); // Reg/Mem.
    final xEnd = pc.newGp32('x_end'); // Mem.
    final xStart = pc.newGp32('x_start'); // Mem.

    final y = pc.newGp32('y'); // Reg/Mem.
    final i = pc.newGp32('i'); // Reg.
    final cMaskAlpha = pc.newGp32('c_mask_alpha'); // Reg/Tmp.

    final bitWord = pc.newGpz('bit_word'); // Reg/Mem.
    final bitWordTmp = pc.newGpz('bit_word_tmp'); // Reg/Tmp.

    final acc = pc.newVecWithWidth(vProcWidth, 'acc'); // Reg.
    final globalAlpha = pc.newVecWithWidth(vProcWidth, 'global_alpha'); // Mem.
    final fillRuleMask =
        pc.newVecWithWidth(vProcWidth, 'fill_rule_mask'); // Mem.
    BaseReg vecZero; // Reg/Tmp.

    final dPix = Pixel.named('d', pixelType); // Reg.

    final m = VecArray(); // Reg.
    // Tmp (only for passing coverages to the compositor).
    final compCov = VecArray();
    _initVecCoverage(pc, m, maxPixels, vecWidthOfReg(acc), pc.vecWidth,
        pixelType, coverageFormat);

    // Prolog
    // ------

    // Initialize the destination.
    pc.loadU32(y, memPtr(fillData, L.fillAnalytic('box.y0')));
    pc.load(dstStride, memPtr(ctxData, L.ctx('dst.stride')));

    pc.mul(dstPtr, y.cloneAs(dstPtr), dstStride);
    pc.add(dstPtr, dstPtr, memPtr(ctxData, L.ctx('dst.pixel_data')));

    // Initialize cell pointers.
    pc.load(bitPtrSkipLen, memPtr(fillData, L.fillAnalytic('bit_stride')));
    pc.load(cellStride, memPtr(fillData, L.fillAnalytic('cell_stride')));

    pc.load(bitPtr, memPtr(fillData, L.fillAnalytic('bit_top_ptr')));
    pc.load(cellPtr, memPtr(fillData, L.fillAnalytic('cell_top_ptr')));

    // Initialize pipeline parts.
    dstPart.initPtr(dstPtr);
    compOpPart.init(fn, pc._gpNone, y, pixelGranularity);

    // y = fill_data->box.y1 - fill_data->box.y0;
    pc.sub(y, memPtr(fillData, L.fillAnalytic('box.y1')), y);

    // Decompose the original `bit_stride` to bit_ptr_run_len +
    // bit_ptr_skip_len, where:
    //   - `bit_ptr_run_len` - Number of BitWords (in byte units) active in
    //     this band.
    //   - `bit_ptr_run_skip` - Number of BitWords (in byte units) to skip for
    //     this band.
    pc.shr(xStart, memPtr(fillData, L.fillAnalytic('box.x0')),
        pixelsPerBitWordShift);
    pc.loadU32(xEnd, memPtr(fillData, L.fillAnalytic('box.x1')));
    pc.shr(bitPtrRunLen.r32, xEnd, pixelsPerBitWordShift);

    pc.sub(bitPtrRunLen.r32, bitPtrRunLen.r32, xStart);
    pc.inc(bitPtrRunLen.r32);
    pc.shl(bitPtrRunLen, bitPtrRunLen, _ctz32(bwSize));
    pc.sub(bitPtrSkipLen, bitPtrSkipLen, bitPtrRunLen);

    // Make `x_start` to become the X offset of the first active BitWord.
    pc.lea(bitPtr, memPtrIndex(bitPtr, xStart.cloneAs(bitPtr), _ctz32(bwSize)));
    pc.shl(xStart, xStart, pixelsPerBitWordShift);

    // Initialize global alpha and fill-rule.
    pc.vBroadcastU16(globalAlpha, memPtr(fillData, L.fillAnalytic('alpha')));
    pc.vBroadcastU32(
        fillRuleMask, memPtr(fillData, L.fillAnalytic('fill_rule_mask')));

    if (pc.isX86Family) {
      vecZero = pc.newVec128('vec_zero');
      // We shift left by 7 bits so we can use [V]PMULHUW in
      // `calc_masks_from_cells()` on X86 ISA. In order to make that work, we
      // have to also shift `fill_rule_mask` left by 1, so the total shift
      // left is 8, which is what we want for [V]PMULHUW.
      pc.vSlliI16(globalAlpha, globalAlpha, 7);
      pc.vSlliI16(fillRuleMask, fillRuleMask, 1);
    } else {
      // In non-x86 case we want to keep zero in `vec_zero` - no need to clear
      // it every time we want to clear memory.
      vecZero = pc.simdVecZero(acc);
    }

    pc.j(L_Scanline_Init);

    // BitScan
    // -------

    // Called by Scanline iterator on the first non-zero BitWord it matches.
    // The responsibility of BitScan is to find the first bit in the passed
    // BitWord followed by matching the bit that ends this match. This would
    // essentially produce the first [x0, x1) span that has to be composited
    // as 'VMask' loop.

    pc.bind(L_BitScan_Init); // L_BitScan_Init:

    //   x0 = ctz(bit_word) or clz(bit_word);
    countZeros(x0.cloneAs(bitWord), bitWord);
    //   bit_ptr[-1] = 0;
    pc.storeZeroReg(memPtr(bitPtr, -bwSize));
    //   bit_word_tmp = -1; (all ones).
    pc.mov(bitWordTmp, -1);
    //   bit_word_tmp = bit_word_tmp << x0 or bit_word_tmp >> x0
    shiftMask(bitWordTmp, bitWordTmp, x0);

    // Convert bit offset `x0` into a pixel offset. We must consider `x_off`
    // as it's only zero for the very first BitWord (all others are multiplies
    // of `pixels_per_bit_word`).

    //   x0 = x_off + (x0 << pixels_per_one_bit_shift);
    pc.addExt(x0, xOff, x0, 1 << pixelsPerOneBitShift);

    // Load the given cells to `m0` and clear the BitWord and all cells it
    // represents in memory. This is important as the compositor has to clear
    // the memory during composition. If this is a rare case where `x0` points
    // at the end of the raster there is still one cell that is non-zero. This
    // makes sure it's cleared.

    //   dst_ptr += x0 * dst_bpp;
    pc.addScaled(dstPtr, x0.cloneAs(dstPtr), dstBpp);
    //   cell_ptr += x0 * sizeof(uint32_t);
    pc.addScaled(cellPtr, x0.cloneAs(cellPtr), 4);

    // Rare case - line rasterized at the end of the raster boundary. In 99%
    // cases this is a clipped line that was rasterized as vertical-only line
    // at the end of the render box. This is a completely valid case that
    // produces nothing.

    //   if (x0 >= x_end) goto L_Scanline_Done0;
    pc.j(L_Scanline_Done0, ucmpGe(x0, xEnd));

    // Setup compositor and source/destination parts. This is required as the
    // fetcher needs to know where to start. And since `start_at_x()` can only
    // be called once per scanline we must do it here.

    compOpPart.startAtX(x0); //   <CompOpPart::StartAtX>

    if (maxPixels > 1) {
      compOpPart.prefetchN(); //   <CompOpPart::PrefetchN>
    } else if (pixelGranularity > 1) {
      compOpPart.srcPart.prefetchN();
    }

    pc.vLoada32(acc, pc.getMemConst(ct.p_0002000000020000));

    // If `bit_word ^ bit_word_tmp` results in non-zero value it means that
    // the current span ends within the same BitWord, otherwise the span
    // crosses multiple BitWords.

    //   if ((bit_word ^= bit_word_tmp) != 0) goto L_BitScan_Match;
    pc.j(L_BitScan_Match, xorNz(bitWord, bitWordTmp));

    // Okay, so the span crosses multiple BitWords. Firstly we have to make
    // sure this was not the last one. If that's the case we must terminate
    // the scanning immediately.

    pc.mov(i, bwSizeInBits); //   i = bw_size_in_bits;
    //   if (bit_ptr == bit_ptr_end) goto L_BitScan_End;
    pc.j(L_BitScan_End, cmpEq(bitPtr, bitPtrEnd));

    // A BitScan loop - iterates over all consecutive BitWords and finds those
    // that don't have all bits set to 1.

    pc.bind(L_BitScan_Iter); // L_BitScan_Iter:
    pc.load(bitWord, memPtr(bitPtr)); //   bit_word = bit_ptr[0];
    pc.storeZeroReg(memPtr(bitPtr)); //   bit_ptr[0] = 0;
    pc.add(xOff, xOff, pixelsPerBitWord); //   x_off += pixels_per_bit_word;
    pc.add(bitPtr, bitPtr, bwSize); //   bit_ptr += bw_size;
    //   if ((bit_word ^= -1) != 0) goto L_BitScan_Match;
    pc.j(L_BitScan_Match, xorNz(bitWord, -1));
    //   if (bit_ptr == bit_ptr_end) goto L_BitScan_End;
    pc.j(L_BitScan_End, cmpEq(bitPtr, bitPtrEnd));
    pc.j(L_BitScan_Iter); //   goto L_BitScan_Iter;

    pc.bind(L_BitScan_Match); // L_BitScan_Match:
    //   i = ctz(bit_word) or clz(bit_word);
    countZeros(i.cloneAs(bitWord), bitWord);

    pc.bind(L_BitScan_End); // L_BitScan_End:

    if (pc.isX86Family && vProcPixelCount == 8) {
      //   acc[7:0] += cell_ptr[7:0];
      pc.vAddI32(acc.ymm, acc.ymm, memPtr(cellPtr));
    } else {
      //   acc[3:0] += cell_ptr[3:0];
      pc.vAddI32(acc.v128, acc.v128, memPtr(cellPtr));
    }

    pc.mov(bitWordTmp, -1); //   bit_word_tmp = -1; (all ones).
    //   bit_word_tmp = bit_word_tmp << i or bit_word_tmp >> i;
    shiftMask(bitWordTmp, bitWordTmp, i);
    //   i <<= pixels_per_one_bit_shift;
    pc.shl(i, i, pixelsPerOneBitShift);

    pc.xor_(bitWord, bitWord, bitWordTmp); //   bit_word ^= bit_word_tmp;
    pc.add(i, i, xOff); //   i += x_off;

    // In cases where the raster width is not a multiply of
    // `pixels_per_one_bit` we must make sure we won't overflow it.

    pc.umin(i, i, xEnd); //   i = min(i, x_end);
    if (pc.isX86Family) {
      pc.vZeroI(vecZero); //   vec_zero = 0;
    }
    pc.vStorea128(memPtr(cellPtr), vecZero); //   cell_ptr[3:0] = 0;

    // `i` is now the number of pixels (and cells) to composite by using
    // `v_mask`.

    pc.sub(i, i, x0); //   i -= x0;
    pc.add(x0, x0, i); //   x0 += i;
    pc.j(L_VLoop_Init); //   goto L_VLoop_Init;

    if (pc.isX86Family && vProcPixelCount == 8) {
      // VMaskLoop - Main VMask Loop - 8 Pixels (256-bit SIMD)
      // -----------------------------------------------------

      final L_VLoop_Iter8 = pc.newLabel();
      final L_VLoop_End = pc.newLabel();

      pc.bind(L_VLoop_Iter8); // L_VLoop_Iter8:
      pc.vExtractV128(acc, acc, 1);

      _passVecCoverage(compCov, m, 8, pixelType, coverageFormat);
      compOpPart.vMaskProcStoreAdvance(
          dstPtr, 8, compCov, PixelCoverageFlags.kNone);

      //   cell_ptr += 8 * sizeof(uint32_t);
      pc.add(cellPtr, cellPtr, 8 * 4);
      //   acc[7:0] += cell_ptr[7:0]
      pc.vAddI32(acc, acc, memPtr(cellPtr));
      pc.vZeroI(vecZero); //   vec_zero = 0;
      //   cell_ptr[3:-4] = 0;
      pc.vStoreu256(memPtr(cellPtr, -16), vecZero.ymm);

      pc.bind(L_VLoop_Init); // L_VLoop_Init:
      accumulateCoverages(acc);
      calcMasksFromCells(m[0], acc, fillRuleMask, globalAlpha);
      normalizeCoverages(acc);
      expandMask(m, 8);

      //   if ((i -= 8) >= 0) goto L_VLoop_Iter8;
      pc.j(L_VLoop_Iter8, subNc(i, 8));
      //   if ((i += 8) == 0) goto L_VLoop_End;
      pc.j(L_VLoop_End, addZ(i, 8));
      //   if (i < 4) goto L_VTail_Init;
      pc.j(L_VTail_Init!, ucmpLt(i, 4));

      //   cell_ptr += 4 * sizeof(uint32_t);
      pc.add(cellPtr, cellPtr, 4 * 4);
      pc.vZeroI(vecZero); //   vec_zero = 0;
      //   cell_ptr[3:0] = 0;
      pc.vStorea128(memPtr(cellPtr), vecZero.v128);

      _passVecCoverage(compCov, m, 4, pixelType, coverageFormat);
      compOpPart.vMaskProcStoreAdvance(
          dstPtr, 4, compCov, PixelCoverageFlags.kImmutable);
      if (pixelType == PixelType.kRGBA32) {
        if (m[0].isVec512) {
          // m[0] = [a7 a7 a7 a7 a6 a6 a6 a6|a5 a5 a5 a5 a4 a4 a4 a4]
          pc.x86cc.vshufi32x4(m[0], m[0], m[0], _fillX86ShuffleImm(3, 2, 3, 2));
        } else {
          // m[0] = [a7 a7 a7 a7 a6 a6 a6 a6|a5 a5 a5 a5 a4 a4 a4 a4]
          pc.vMov(m[0], m[1]);
        }
      } else if (pixelType == PixelType.kA8) {
        // m[0] = [?? ?? ?? ?? ?? ?? ?? ??|a7 a6 a5 a4 a7 a6 a5 a4]
        pc.vSwizzleU32x4(m[0], m[0], swizzle4(3, 2, 3, 2));
      } else {
        throw StateError('not reached');
      }

      pc.vExtractV128(acc, acc, 1);
      //   if ((i -= 4) > 0) goto L_VTail_Init;
      pc.j(L_VTail_Init, subNz(i, 4));

      pc.bind(L_VLoop_End); // L_VLoop_End:
      pc.vExtractV128(acc, acc, 0);
      //   if (x0 >= x_end) goto L_Scanline_Done1;
      pc.j(L_Scanline_Done1, ucmpGe(x0, xEnd));
    } else if (vProcPixelCount == 4) {
      // VMask Loop - Main VMask Loop - 4 Pixels
      // ---------------------------------------

      final L_VLoop_Cont = pc.newLabel();

      pc.bind(L_VLoop_Cont); // L_VLoop_Cont:

      _passVecCoverage(compCov, m, 4, pixelType, coverageFormat);
      compOpPart.vMaskProcStoreAdvance(
          dstPtr, 4, compCov, PixelCoverageFlags.kNone);

      //   cell_ptr += 4 * sizeof(uint32_t);
      pc.add(cellPtr, cellPtr, 4 * 4);
      //   acc[3:0] += cell_ptr[3:0];
      pc.vAddI32(acc, acc, memPtr(cellPtr));
      if (pc.isX86Family) {
        pc.vZeroI(vecZero); //   vec_zero = 0;
      }
      pc.vStorea128(memPtr(cellPtr), vecZero); //   cell_ptr[3:0] = 0;
      dPix.resetAllExceptTypeAndName();

      pc.bind(L_VLoop_Init); // L_VLoop_Init:
      accumulateCoverages(acc);
      calcMasksFromCells(m[0], acc, fillRuleMask, globalAlpha);
      normalizeCoverages(acc);
      expandMask(m, 4);

      //   if ((i -= 4) >= 0) goto L_VLoop_Cont;
      pc.j(L_VLoop_Cont, subNc(i, 4));
      //   if ((i += 4) != 0) goto L_VTail_Init;
      pc.j(L_VTail_Init!, addNz(i, 4));
      //   if (x0 >= x_end) goto L_Scanline_Done1;
      pc.j(L_Scanline_Done1, ucmpGe(x0, xEnd));
    } else {
      // VMask Loop - Main VMask Loop - 1 Pixel
      // --------------------------------------

      final L_VLoop_Iter = pc.newLabel();
      final L_VLoop_Step = pc.newLabel();

      final n = pc.newGp32('n');

      pc.bind(L_VLoop_Iter); // L_VLoop_Iter:
      pc.umin(n, i, 4); //   n = umin(i, 4);
      pc.sub(i, i, n); //   i -= n;
      pc.addScaled(cellPtr, n, 4); //   cell_ptr += n * 4;

      if (pixelGranularity >= 4) {
        compOpPart.enterPartialMode(); //   <CompOpPart::enter_partial_mode>
      }

      if (pixelType == PixelType.kRGBA32) {
        const kPC_Immutable = PixelFlags.kPC | PixelFlags.kImmutable;

        if (pc.isX86Family && !pc.hasAvx2) {
          // Broadcasts were introduced by AVX2, so we generally don't want to
          // use code that relies on them as they would expand to more than a
          // single instruction. So instead of a broadcast, we pre-shift the
          // input in a way so we can use a single [V]PSHUFLW to shuffle the
          // components to places where the compositor needs them.

          //   m0[7:0] = [__ a3 a2 a1 a0 __ __ __]
          pc.vSllbU128(m[0], m[0], 6);

          pc.bind(L_VLoop_Step); // L_VLoop_Step:
          // m0[7:0] = [__ a3 a2 a1 a0 a0 a0 a0]
          pc.vSwizzleLoU16x4(m[0], m[0], swizzle4(3, 3, 3, 3));

          compCov.init([m[0].v128]);
          compOpPart.vMaskProcRgba32Vec(dPix, 1, kPC_Immutable, compCov,
              PixelCoverageFlags.kImmutable, pc.emptyPredicate());
        } else {
          final vmTmp = pc.newVec128('@vm_tmp');
          pc.bind(L_VLoop_Step); // L_VLoop_Step:

          if (coverageFormat == PixelCoverageFormat.kPacked) {
            // vm_tmp[15:0] = [a0 a0 a0 a0 a0 a0 a0 a0|a0 a0 a0 a0 a0 a0 a0 a0]
            pc.vBroadcastU8(vmTmp, m[0].v128);
          } else {
            // vm_tmp[15:0] = [_0 a0 _0 a0 _0 a0 _0 a0|_0 a0 _0 a0 _0 a0 _0 a0]
            pc.vBroadcastU16(vmTmp, m[0].v128);
          }

          compCov.init([vmTmp]);
          compOpPart.vMaskProcRgba32Vec(dPix, 1, kPC_Immutable, compCov,
              PixelCoverageFlags.kNone, pc.emptyPredicate());
        }

        pc.xStorePixel(dstPtr, dPix.pc[0], 1, dstBpp, Alignment.byte1);
        dPix.resetAllExceptTypeAndName();
      } else if (pixelType == PixelType.kA8) {
        pc.bind(L_VLoop_Step); // L_VLoop_Step:

        final msk = pc.newGp32('@msk');
        pc.sExtractU16(msk, m[0], 0);

        compOpPart.vMaskProcA8Gp(dPix, PixelFlags.kSA | PixelFlags.kImmutable,
            msk, PixelCoverageFlags.kNone);

        pc.storeU8(memPtr(dstPtr), dPix.sa!);
        dPix.resetAllExceptTypeAndName();
      }

      pc.add(dstPtr, dstPtr, dstBpp); //   dst_ptr += dst_bpp;
      //   m0[15:0] = [??, m[15:2]]
      pc.shiftOrRotateRight(m[0], m[0], 2);

      if (pixelGranularity >= 4) {
        //     <CompOpPart::next_partial_pixel>
        compOpPart.nextPartialPixel();
      }

      //   if (--n != 0) goto L_VLoop_Step;
      pc.j(L_VLoop_Step, subNz(n, 1));

      if (pixelGranularity >= 4) {
        //     <CompOpPart::exit_partial_mode>
        compOpPart.exitPartialMode();
      }

      if (pc.isX86Family && !pc.hasAvx) {
        // We must use unaligned loads here as we don't know whether we are at
        // the end of the scanline. In that case `cell_ptr` could already be
        // misaligned if the image width is not divisible by 4.
        final covTmp = pc.newVec128('@cov_tmp');
        //   cov_tmp[3:0] = cell_ptr[3:0];
        pc.vLoadu128(covTmp, memPtr(cellPtr));
        pc.vAddI32(acc, acc, covTmp); //   acc[3:0] += cov_tmp
      } else {
        //   acc[3:0] += cell_ptr[3:0]
        pc.vAddI32(acc, acc, memPtr(cellPtr));
      }

      if (pc.isX86Family) {
        pc.vZeroI(vecZero); //   vec_zero = 0;
      }
      pc.vStoreu128(memPtr(cellPtr), vecZero); //   cell_ptr[3:0] = 0;

      pc.bind(L_VLoop_Init); // L_VLoop_Init:

      accumulateCoverages(acc);
      calcMasksFromCells(m[0], acc, fillRuleMask, globalAlpha);
      normalizeCoverages(acc);

      //   if (i != 0) goto L_VLoop_Iter;
      pc.j(L_VLoop_Iter, testNz(i));
      //   if (x0 >= x_end) goto L_Scanline_Done1;
      pc.j(L_Scanline_Done1, ucmpGe(x0, xEnd));
    }

    // BitGap
    // ------

    // If we are here we are at the end of `v_mask` loop. There are two
    // possibilities:
    //
    //   1. There is a gap between bits in a single or multiple BitWords. This
    //      means that there is a possibility for a `c_mask` loop which could
    //      be fully opaque, semi-transparent, or fully transparent (a real
    //      gap).
    //
    //   2. This was the last span and there are no more bits in consecutive
    //      BitWords. We will not consider this as a special case and just
    //      process the remaining BitWords in a normal way (scanning until the
    //      end of the current scanline).

    final L_BitGap_Match = pc.newLabel();
    final L_BitGap_Cont = pc.newLabel();

    //   if (bit_word != 0) goto L_BitGap_Match;
    pc.j(L_BitGap_Match, testNz(bitWord));

    // Loop unrolled 2x as we could be inside a larger span.

    pc.bind(L_BitGap_Cont); // L_BitGap_Cont:
    pc.add(xOff, xOff, pixelsPerBitWord); //   x_off += pixels_per_bit_word;
    //   if (bit_ptr == bit_ptr_end) goto L_Scanline_Done1;
    pc.j(L_Scanline_Done1, cmpEq(bitPtr, bitPtrEnd));

    pc.load(bitWord, memPtr(bitPtr)); //   bit_word = bit_ptr[0];
    pc.add(bitPtr, bitPtr, bwSize); //   bit_ptr += bw_size;
    //   if (bit_word != 0) goto L_BitGap_Match;
    pc.j(L_BitGap_Match, testNz(bitWord));

    pc.add(xOff, xOff, pixelsPerBitWord); //   x_off += pixels_per_bit_word;
    //   if (bit_ptr == bit_ptr_end) goto L_Scanline_Done1;
    pc.j(L_Scanline_Done1, cmpEq(bitPtr, bitPtrEnd));

    pc.load(bitWord, memPtr(bitPtr)); //   bit_word = bit_ptr[0];
    pc.add(bitPtr, bitPtr, bwSize); //   bit_ptr += bw_size;
    //   if (bit_word == 0) goto L_BitGap_Cont;
    pc.j(L_BitGap_Cont, testZ(bitWord));

    pc.bind(L_BitGap_Match); // L_BitGap_Match:
    pc.storeZeroReg(memPtr(bitPtr, -bwSize)); //   bit_ptr[-1] = 0;
    //   i = ctz(bit_word) or clz(bit_word);
    countZeros(i.cloneAs(bitWord), bitWord);
    pc.mov(bitWordTmp, -1); //   bit_word_tmp = -1; (all ones)

    if (coverageFormat == PixelCoverageFormat.kPacked) {
      //   c_mask_alpha = s_extract_u8(m0, 0);
      pc.sExtractU8(cMaskAlpha, m[0], 0);
    } else {
      //   c_mask_alpha = s_extract_u16(m0, 0);
      pc.sExtractU16(cMaskAlpha, m[0], 0);
    }

    //   bit_word_tmp = bit_word_tmp << i or bit_word_tmp >> i;
    shiftMask(bitWordTmp, bitWordTmp, i);
    //   i <<= pixels_per_one_bit_shift;
    pc.shl(i, i, Imm(pixelsPerOneBitShift));

    pc.xor_(bitWord, bitWord, bitWordTmp); //   bit_word ^= bit_word_tmp;
    pc.add(i, i, xOff); //   i += x_off;
    pc.sub(i, i, x0); //   i -= x0;
    pc.add(x0, x0, i); //   x0 += i;
    //   cell_ptr += i * sizeof(uint32_t);
    pc.addScaled(cellPtr, i.cloneAs(cellPtr), 4);
    //   if (c_mask_alpha != 0) goto L_CLoop_Init;
    pc.j(L_CLoop_Init, testNz(cMaskAlpha));

    // Fully-Transparent span where `c_mask_alpha == 0`.

    //   dst_ptr += i * dst_bpp;
    pc.addScaled(dstPtr, i.cloneAs(dstPtr), dstBpp);

    if (vProcPixelCount >= 4) compOpPart.postfetchN();

    compOpPart.advanceX(x0, i);

    if (vProcPixelCount >= 4) compOpPart.prefetchN();

    //   if (bit_word != 0) goto L_BitScan_Match;
    pc.j(L_BitScan_Match, testNz(bitWord));
    pc.j(L_BitScan_Iter); //   goto L_BitScan_Iter;

    // CMask - Loop
    // ------------

    pc.bind(L_CLoop_Init); // L_CLoop_Init:
    if (compOpPart.shouldOptimizeOpaqueFill()) {
      final L_CLoop_Msk = pc.newLabel();
      //   if (c_mask_alpha != 255) goto L_CLoop_Msk
      pc.j(L_CLoop_Msk, cmpNe(cMaskAlpha, 255));

      compOpPart.cMaskInitOpaque();
      if (pixelGranularity >= 4) {
        compOpPart.cMaskGranularLoop(i);
      } else {
        compOpPart.cMaskGenericLoop(i);
      }
      compOpPart.cMaskFini();

      //   if (bit_word != 0) goto L_BitScan_Match;
      pc.j(L_BitScan_Match, testNz(bitWord));
      pc.j(L_BitScan_Iter); //   goto L_BitScan_Iter;

      pc.bind(L_CLoop_Msk); // L_CLoop_Msk:
    }

    if (coverageFormat == PixelCoverageFormat.kPacked) {
      //   m0 = [a0 a0 a0 a0 a0 a0 a0 a0|a0 a0 a0 a0 a0 a0 a0 a0]
      pc.vBroadcastU8(m[0], m[0]);
    } else if (pc.isX86Family && !pc.hasAvx2) {
      //   m0 = [_0 a0 _0 a0 _0 a0 _0 a0|_0 a0 _0 a0 _0 a0 _0 a0]
      pc.vSwizzleU32x4(m[0], m[0], swizzle4(0, 0, 0, 0));
    } else {
      //   m0 = [_0 a0 _0 a0 _0 a0 _0 a0|_0 a0 _0 a0 _0 a0 _0 a0]
      pc.vBroadcastU16(m[0], m[0]);
    }

    compOpPart.cMaskInit(cMaskAlpha, m[0]);
    if (pixelGranularity >= 4) {
      compOpPart.cMaskGranularLoop(i);
    } else {
      compOpPart.cMaskGenericLoop(i);
    }
    compOpPart.cMaskFini();

    //   if (bit_word != 0) goto L_BitScan_Match;
    pc.j(L_BitScan_Match, testNz(bitWord));
    pc.j(L_BitScan_Iter); //   goto L_BitScan_Iter;

    // VMask - Tail - Tail `v_mask` loop for pixels near the end of the
    // scanline
    // ----------------------------------------------------------------

    if (maxPixels >= 4) {
      final L_VTail_Cont = pc.newLabel();

      final m128 = m[0].v128;
      final msk = VecArray.from1(m128);

      // Tail loop can handle up to `pixels_per_one_bit - 1`.
      if (pixelType == PixelType.kRGBA32) {
        final hasV256Mask = m[0].size >= 32;

        pc.bind(L_VTail_Init!); // L_VTail_Init:
        //   cell_ptr += i * sizeof(uint32_t);
        pc.addScaled(cellPtr, i, 4);

        if (coverageFormat == PixelCoverageFormat.kUnpacked && !hasV256Mask) {
          pc.vSwapU64(m[1], m[1]);
        }
        compOpPart.enterPartialMode(); //   <CompOpPart::enter_partial_mode>

        pc.bind(L_VTail_Cont); // L_VTail_Cont:
        compOpPart.vMaskProcRgba32Vec(
            dPix,
            1,
            PixelFlags.kPC | PixelFlags.kImmutable,
            msk,
            PixelCoverageFlags.kImmutable,
            pc.emptyPredicate());

        pc.xStorePixel(dstPtr, dPix.pc[0], 1, dstBpp, Alignment.byte1);
        pc.add(dstPtr, dstPtr, dstBpp); //   dst_ptr += dst_bpp;

        if (coverageFormat == PixelCoverageFormat.kPacked) {
          //   m0[15:0] = [????, m[15:4]]
          pc.shiftOrRotateRight(m[0], m[0], 4);
        } else {
          if (pc.isX86Family && hasV256Mask) {
            // All 4 expanded masks for ARGB channels are in a single register,
            // so just permute.
            pc.vSwizzleU64x4(m[0], m[0], swizzle4(0, 3, 2, 1));
          } else {
            pc.vInterleaveHiU64(m[0], m[0], m[1]);
          }
        }

        //   <CompOpPart::next_partial_pixel>
        compOpPart.nextPartialPixel();
        dPix.resetAllExceptTypeAndName();
        //   if (--i) goto L_VTail_Cont;
        pc.j(L_VTail_Cont, subNz(i, 1));

        compOpPart.exitPartialMode(); //   <CompOpPart::exit_partial_mode>
      } else if (pixelType == PixelType.kA8) {
        final mScalar = pc.newGp32('mScalar');

        pc.bind(L_VTail_Init!); // L_VTail_Init:
        //   cell_ptr += i * sizeof(uint32_t);
        pc.addScaled(cellPtr, i, 4);
        compOpPart.enterPartialMode(); //   <CompOpPart::enter_partial_mode>

        pc.bind(L_VTail_Cont); // L_VTail_Cont:
        if (coverageFormat == PixelCoverageFormat.kPacked) {
          pc.sExtractU8(mScalar, m128, 0);
        } else {
          pc.sExtractU16(mScalar, m128, 0);
        }
        compOpPart.vMaskProcA8Gp(dPix, PixelFlags.kSA | PixelFlags.kImmutable,
            mScalar, PixelCoverageFlags.kNone);

        pc.storeU8(memPtr(dstPtr), dPix.sa!);
        pc.add(dstPtr, dstPtr, dstBpp); //   dst_ptr += dst_bpp;
        if (coverageFormat == PixelCoverageFormat.kPacked) {
          //   m0[15:0] = [?, m[15:1]]
          pc.shiftOrRotateRight(m128, m128, 1);
        } else {
          //   m0[15:0] = [??, m[15:2]]
          pc.shiftOrRotateRight(m128, m128, 2);
        }
        //   <CompOpPart::next_partial_pixel>
        compOpPart.nextPartialPixel();
        dPix.resetAllExceptTypeAndName();
        //   if (--i) goto L_VTail_Cont;
        pc.j(L_VTail_Cont, subNz(i, 1));

        compOpPart.exitPartialMode(); //   <CompOpPart::exit_partial_mode>
      }

      // Since this was a tail loop we know that there is nothing to be
      // processed afterwards, because tail loop is only possible at the end
      // of the scanline boundary / clip region.
    }

    // Scanline Iterator
    // -----------------

    // This loop is used to quickly test bit_words in `bit_ptr`. In some cases
    // the whole scanline could be empty, so this loop makes sure we won't
    // enter more complicated loops if this happens. It's also used to quickly
    // find the first bit, which is non-zero - in that case it jumps directly
    // to BitScan section.
    //
    // NOTE: Storing zeros to `cell_ptr` must be unaligned here as we may be
    // at the end of the scanline.

    pc.bind(L_Scanline_Done0); // L_Scanline_Done0:
    if (pc.isX86Family) {
      pc.vZeroI(vecZero); //   vec_zero = 0;
    }
    pc.vStoreu128(memPtr(cellPtr), vecZero); //   cell_ptr[3:0] = 0;

    pc.bind(L_Scanline_Done1); // L_Scanline_Done1:
    //   dst_ptr -= x0 * dst_bpp;
    //   cell_ptr -= x0 * sizeof(uint32_t);
    deadvanceDstPtrAndCellPtr(dstPtr, cellPtr, x0, dstBpp);
    pc.j(L_End, subZ(y, 1)); //   if (--y == 0) goto L_End;
    pc.mov(bitPtr, bitPtrEnd); //   bit_ptr = bit_ptr_end;

    pc.bind(L_Scanline_AdvY); // L_Scanline_AdvY:
    pc.add(dstPtr, dstPtr, dstStride); //   dst_ptr += dst_stride;
    pc.add(bitPtr, bitPtr, bitPtrSkipLen); //   bit_ptr += bit_ptr_skip_len;
    pc.add(cellPtr, cellPtr, cellStride); //   cell_ptr += cell_stride;
    compOpPart.advanceY(); //   <CompOpPart::AdvanceY>

    pc.bind(L_Scanline_Init); // L_Scanline_Init:
    pc.mov(xOff, xStart); //   x_off = x_start;
    //   bit_ptr_end = bit_ptr + bit_ptr_run_len;
    pc.add(bitPtrEnd, bitPtr, bitPtrRunLen);

    pc.bind(L_Scanline_Iter); // L_Scanline_Iter:
    pc.load(bitWord, memPtr(bitPtr)); //   bit_word = bit_ptr[0];
    pc.add(bitPtr, bitPtr, bwSize); //   bit_ptr += bw_size;
    //   if (bit_word != 0) goto L_BitScan_Init;
    pc.j(L_BitScan_Init, testNz(bitWord));

    pc.add(xOff, xOff, pixelsPerBitWord); //   x_off += pixels_per_bit_word;
    //   if (bit_ptr != bit_ptr_end) goto L_Scanline_Iter;
    pc.j(L_Scanline_Iter, cmpNe(bitPtr, bitPtrEnd));
    //   if (--y) goto L_Scanline_AdvY;
    pc.j(L_Scanline_AdvY, subNz(y, 1));

    // Epilog
    // ------

    pc.bind(L_End);
    compOpPart.fini();
    _finiGlobalHook();
  }

  void accumulateCoverages(BaseReg acc) {
    final tmp = pc.newSimilarReg(acc, 'vCovTmp');

    //   tmp[7:0]  = [  c6    c5    c4    0  |  c2    c1    c0    0  ];
    pc.vSllbU128(tmp, acc, 4);
    //   acc[7:0]  = [c7:c6 c6:c5 c5:c4   c4 |c3:c2 c2:c1 c1:c0   c0 ];
    pc.vAddI32(acc, acc, tmp);
    //   tmp[7:0]  = [c5:c4   c4    0     0  |c1:c0   c0    0     0  ];
    pc.vSllbU128(tmp, acc, 8);
    //   acc[7:0]  = [c7:c4 c6:c4 c5:c4   c4 |c3:c0 c2:c0 c1:c0   c0 ];
    pc.vAddI32(acc, acc, tmp);

    if (pc.isX86Family && acc.isVec256) {
      pc.vSwizzleU32x4(tmp.v128, acc.v128, swizzle4(3, 3, 3, 3));
      pc.x86cc.vperm2i128(
          tmp, tmp, tmp, _fillPerm2x128Imm(_Perm2x128.kALo, _Perm2x128.kZero));
      //   acc[7:0]  = [c7:c0 c6:c0 c5:c0 c4:c0|c3:c0 c2:c0 c1:c0   c0 ];
      pc.vAddI32(acc, acc, tmp);
    }
  }

  void normalizeCoverages(BaseReg acc) {
    //   acc[3:0]  = [  0     0     0     c0 ];
    pc.vSrlbU128(acc, acc, 12);
  }

  /// Calculate masks from cell and store them to a vector of the following
  /// layout:
  ///
  ///   [__ __ __ __ a7 a6 a5 a4|__ __ __ __ a3 a2 a1 a0]
  ///
  /// NOTE: Depending on the vector size the output mask is for either 4 or 8
  /// pixels.
  void calcMasksFromCells(
      BaseReg msk_, BaseReg acc, BaseReg fillRuleMask, BaseReg globalAlpha) {
    final msk = msk_.cloneAs(acc);

    if (pc.isX86Family) {
      // This implementation is a bit tricky. In the original AGG and FreeType
      // `A8_SHIFT + 1` is used. However, we don't do that and mask out the
      // last bit through `fill_rule_mask`. The reason we do this is that our
      // `global_alpha` is already pre-shifted by `7` bits left and we only
      // need to shift the final mask by one bit left after it's been
      // calculated. So instead of shifting it left later we clear the LSB bit
      // now and that's it, we saved one instruction.
      pc.vSraiI32(msk, acc, A8Info.kShift);
      pc.vAndI32(msk, msk, fillRuleMask);

      // We have to make sure that the cleared LSB bit stays zero. Since we
      // only use SUB with even value and abs we are fine. However, that
      // packing would not be safe if there was no "v_min_i16", which makes
      // sure we are always safe.
      final i_0x00000200 =
          pc.simdConstSimilarTo(ct.p_0000020000000200, Bcst.k32, msk);
      pc.vSubI32(msk, msk, i_0x00000200);
      pc.vAbsI32(msk, msk);

      if (pc.hasSse41) {
        // This is not really faster, but it uses the same constant as one of
        // the previous operations, potentially saving us a register.
        pc.vMinU32(msk, msk, i_0x00000200);
        pc.vPacksI32I16(msk, msk, msk);
      } else {
        pc.vPacksI32I16(msk, msk, msk);
        pc.vMinI16(msk, msk,
            pc.simdConstSimilarTo(ct.p_0200020002000200, Bcst.kNA, msk));
      }

      // Multiply masks by global alpha, this would output masks in [0, 255]
      // range.
      pc.vMulhU16(msk, msk, globalAlpha);
    } else {
      // This implementation doesn't need any tricks as a lot of SIMD
      // primitives are just provided natively.
      pc.vSraiI32(msk, acc, A8Info.kShift + 1);
      pc.vAndI32(msk, msk, fillRuleMask);

      pc.vSubI32(msk, msk,
          pc.simdConstSimilarTo(ct.p_0000010000000100, Bcst.k32, msk));
      pc.vAbsI32(msk, msk);
      pc.vMinU32(msk, msk,
          pc.simdConstSimilarTo(ct.p_0000010000000100, Bcst.kNA, msk));

      pc.vMulU16(msk, msk, globalAlpha);
      pc.a64cc.shrn(msk.h4, msk.s4, 8);
    }
  }

  void expandMask(VecArray msk, PixelCount pixelCount) {
    final pixelType = compOpPart.pixelType;
    final coverageFormat = compOpPart.coverageFormat;

    if (pixelType == PixelType.kRGBA32) {
      switch (coverageFormat) {
        case PixelCoverageFormat.kPacked when pc.isArm64:
          final nRegs = (pixelCount + 3) ~/ 4;
          for (var i = 0; i < nRegs; i++) {
            final v = msk[i].v128;
            pc.vSwizzlevU8(
                v,
                v,
                pc.simdConstSimilarTo(
                    ct.swizu8_xxxxxxxxx3x2x1x0_to_3333222211110000,
                    Bcst.kNA,
                    v));
          }
          return;

        case PixelCoverageFormat.kUnpacked:
          if (pixelCount == 4) {
            final cov0_128 = msk[0].v128;

            //   msk[0] = [a3 a3 a2 a2 a1 a1 a0 a0]
            pc.vInterleaveLoU16(cov0_128, cov0_128, cov0_128);
            if (pc.isX86Family && msk[0].isVec256) {
              //   msk[0] = [a3 a3 a2 a2 a3 a3 a2 a2|a1 a1 a0 a0 a1 a1 a0 a0]
              pc.vSwizzleU64x4(msk[0], msk[0], swizzle4(1, 1, 0, 0));
              //   msk[0] = [a3 a3 a3 a3 a2 a2 a2 a2|a1 a1 a1 a1 a0 a0 a0 a0]
              pc.vSwizzleU32x4(msk[0], msk[0], swizzle4(1, 1, 0, 0));
            } else {
              //   msk[0] = [a3 a3 a3 a3 a2 a2 a2 a2]
              pc.vSwizzleU32x4(msk[1], msk[0], swizzle4(3, 3, 2, 2));
              //   msk[0] = [a1 a1 a1 a1 a0 a0 a0 a0]
              pc.vSwizzleU32x4(msk[0], msk[0], swizzle4(1, 1, 0, 0));
            }

            return;
          }

          if (pc.isX86Family && pixelCount == 8) {
            if (msk[0].isVec512) {
              if (pc.hasAvx512Vbmi) {
                final pred = pc.simdVecConstSimilarTo(
                    ct.permu8_4xa8_lo_to_rgba32_uc, Bcst.kNA_Unique, msk[0]);
                //   msk[0] = [4x00a7 4x00a6 4x00a5 4x00a4|4x00a3 4x00a2 4x00a1 4x00a0]
                pc.vPermuteU8(msk[0], pred, msk[0]);
              } else {
                final msk_256 = msk[0].ymm;
                final pred = pc.simdConstSimilarTo(
                    ct.swizu8_xxxxxxxxx3x2x1x0_to_3333222211110000,
                    Bcst.kNA,
                    msk_256);
                //   msk[0] = [2xa7a7 3xa6a6 3xa5a5 2xa4a4|2xa3a3 2xa2a2 2xa1a1 2xa0a0]
                pc.vSwizzlevU8(msk_256, msk_256, pred);
                //   msk[0] = [4x00a7 4x00a6 4x00a5 4x00a4|4x00a3 4x00a2 4x00a1 4x00a0]
                pc.vCvtU8LoToU16(msk[0], msk_256);
              }
            } else {
              //   msk[0] = [__ __ __ __ a7 a6 a5 a4|__ __ __ __ a3 a2 a1 a0]
              //   msk[0] = [a7 a7 a6 a6 a5 a5 a4 a4|a3 a3 a2 a2 a1 a1 a0 a0]
              pc.vInterleaveLoU16(msk[0], msk[0], msk[0]);
              //   msk[1] = [a7 a7 a6 a6 a7 a7 a6 a6|a5 a5 a4 a4 a5 a5 a4 a4]
              pc.vSwizzleU64x4(msk[1], msk[0], swizzle4(3, 3, 2, 2));
              //   msk[0] = [a3 a3 a2 a2 a3 a3 a2 a2|a1 a1 a0 a0 a1 a1 a0 a0]
              pc.vSwizzleU64x4(msk[0], msk[0], swizzle4(1, 1, 0, 0));
              //   msk[0] = [a3 a3 a3 a3 a2 a2 a2 a2|a1 a1 a1 a1 a0 a0 a0 a0]
              pc.vInterleaveLoU32(msk[0], msk[0], msk[0]);
              //   msk[1] = [a7 a7 a7 a7 a6 a6 a6 a6|a5 a5 a5 a5 a4 a4 a4 a4]
              pc.vInterleaveLoU32(msk[1], msk[1], msk[1]);
            }
            return;
          }

        default:
          throw StateError('not reached');
      }
    } else if (pixelType == PixelType.kA8) {
      switch (coverageFormat) {
        case PixelCoverageFormat.kPacked:
          if (pixelCount <= 8) {
            final v = msk[0].v128;
            pc.vPacksI16U8(v, v, v);
            return;
          }

        case PixelCoverageFormat.kUnpacked:
          if (pixelCount <= 4) return;

          if (pc.isX86Family) {
            // We have to convert from:
            //   msk = [?? ?? ?? ?? a7 a6 a5 a4|?? ?? ?? ?? a3 a2 a1 a0]
            // To:
            //   msk = [a7 a6 a5 a4 a3 a2 a1 a0|a7 a6 a5 a4 a3 a2 a1 a0]
            pc.vSwizzleU64x4(msk[0].ymm, msk[0].ymm, swizzle4(2, 0, 2, 0));
          }

          return;

        default:
          throw StateError('not reached');
      }
    }

    throw StateError('not reached');
  }

  void deadvanceDstPtrAndCellPtr(
      BaseReg dstPtr, BaseReg cellPtr, BaseReg x, int dstBpp) {
    final xAdv = x.cloneAs(dstPtr);

    if (pc.isArm64) {
      pc.a64cc.sub(cellPtr, cellPtr, xAdv, A64ShiftOp(A64Shift.lsl, 2));
      if (dstBpp > 0 && (dstBpp & (dstBpp - 1)) == 0) {
        final shift = _ctz32(dstBpp);
        pc.a64cc.sub(dstPtr, dstPtr, xAdv, A64ShiftOp(A64Shift.lsl, shift));
      } else {
        pc.mul(xAdv, xAdv, dstBpp);
        pc.sub(dstPtr, dstPtr, xAdv);
      }
    } else {
      if (dstBpp == 1) {
        pc.sub(dstPtr, dstPtr, xAdv);
        pc.shl(xAdv, xAdv, 2);
        pc.sub(cellPtr, cellPtr, xAdv);
      } else if (dstBpp == 2) {
        pc.shl(xAdv, xAdv, 1);
        pc.sub(dstPtr, dstPtr, xAdv);
        pc.shl(xAdv, xAdv, 1);
        pc.sub(cellPtr, cellPtr, xAdv);
      } else if (dstBpp == 4) {
        pc.shl(xAdv, xAdv, 2);
        pc.sub(dstPtr, dstPtr, xAdv);
        pc.sub(cellPtr, cellPtr, xAdv);
      } else {
        final dstAdv = pc.newGpz('dst_adv');
        pc.mul(dstAdv, xAdv, dstBpp);
        pc.shl(xAdv, xAdv, 2);
        pc.sub(dstPtr, dstPtr, dstAdv);
        pc.sub(cellPtr, cellPtr, xAdv);
      }
    }
  }
}
