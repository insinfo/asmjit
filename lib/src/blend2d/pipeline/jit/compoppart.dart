// Port of blend2d/pipeline/jit/compoppart_p.h and compoppart.cpp (the class,
// construction, loops, helpers and the A8 composition; the RGBA32
// composition is in compoppart_rgba32.dart).

part of 'jit.dart';

/// Pipeline combine part (`CompOpPart`).
class CompOpPart extends PipePart {
  static const int kIndexDstPart = 0;
  static const int kIndexSrcPart = 1;

  /// Composition operator.
  final int _compOp;

  /// Pixel type of the composition.
  final PixelType _pixelType;

  /// The current span mode.
  CMaskLoopType _cMaskLoopType = CMaskLoopType.kNone;

  /// Pixel coverage format expected by the compositor.
  PixelCoverageFormat _coverageFormat;

  /// Maximum pixels the compositor can handle at a time.
  int _maxPixels = 0;

  /// Pixel granularity.
  PixelCount _pixelGranularity = 0;

  /// Minimum alignment required to process `_max_pixels`.
  Alignment _minAlignment = Alignment.byte1;

  bool _isInPartialMode;

  /// Whether the destination format has an alpha component.
  final bool _hasDa;

  /// Whether the source format has an alpha component.
  final bool _hasSa;

  /// A hook that is used by the current loop.
  BaseNode? _cMaskLoopHook;

  /// Optimized solid pixel for operators that allow it.
  final SolidPixel _solidOpt = SolidPixel();

  /// Pre-processed solid pixel for TypeA operators that always use `v_mask_proc_?()`.
  final Pixel _solidPre;

  /// Partial fetch that happened at the end of the scanline (border case).
  final Pixel _partialPixel;

  /// Const mask.
  final PipeCMask _mask = PipeCMask();

  CompOpPart(
      PipeCompiler pc, this._compOp, FetchPart dstPart, FetchPart srcPart)
      : _pixelType = dstPart.hasRGB ? PixelType.kRGBA32 : PixelType.kA8,
        _coverageFormat = PixelCoverageFormat.kUnpacked,
        _isInPartialMode = false,
        _hasDa = dstPart.hasAlpha,
        _hasSa = srcPart.hasAlpha,
        _solidPre = Pixel.named(
            'solid', dstPart.hasRGB ? PixelType.kRGBA32 : PixelType.kA8),
        _partialPixel = Pixel.named(
            'partial', dstPart.hasRGB ? PixelType.kRGBA32 : PixelType.kA8),
        super(pc, PipePartType.kComposite) {
    _mask.reset();

    // Initialize the children of this part.
    _children[kIndexDstPart] = dstPart;
    _children[kIndexSrcPart] = srcPart;
    _childCount = 2;

    if (pc.isX86Family) {
      var maxVecWidth = VecWidth.k128;
      switch (pixelType) {
        case PixelType.kA8:
          maxVecWidth = VecWidth.k512;

        case PixelType.kRGBA32:
          switch (_compOp) {
            case CompOpExt.kSrcOver:
            case CompOpExt.kSrcCopy:
            case CompOpExt.kSrcIn:
            case CompOpExt.kSrcOut:
            case CompOpExt.kSrcAtop:
            case CompOpExt.kDstOver:
            case CompOpExt.kDstIn:
            case CompOpExt.kDstOut:
            case CompOpExt.kDstAtop:
            case CompOpExt.kXor:
            case CompOpExt.kClear:
            case CompOpExt.kPlus:
            case CompOpExt.kMinus:
            case CompOpExt.kModulate:
            case CompOpExt.kMultiply:
            case CompOpExt.kScreen:
            case CompOpExt.kOverlay:
            case CompOpExt.kDarken:
            case CompOpExt.kLighten:
            case CompOpExt.kLinearBurn:
            case CompOpExt.kPinLight:
            case CompOpExt.kHardLight:
            case CompOpExt.kDifference:
            case CompOpExt.kExclusion:
              maxVecWidth = VecWidth.k512;

            case CompOpExt.kColorDodge:
            case CompOpExt.kColorBurn:
            case CompOpExt.kLinearLight:
            case CompOpExt.kSoftLight:
              break;

            default:
              break;
          }

        default:
          throw StateError('not reached');
      }
      _maxVecWidthSupported = maxVecWidth;
    } else {
      // TODO: [JIT] OPTIMIZATION: Every composition mode should use packed in
      // the future (AArch64).
      if (isSrcCopy || isSrcOver || isScreen) {
        _coverageFormat = PixelCoverageFormat.kPacked;
      }
    }
  }

  // Accessors
  // ---------

  /// Returns the destination part.
  FetchPart get dstPart => _children[kIndexDstPart] as FetchPart;

  /// Returns the source part.
  FetchPart get srcPart => _children[kIndexSrcPart] as FetchPart;

  /// Returns the composition operator id.
  int get compOp => _compOp;

  bool get isSrcCopy => _compOp == CompOpExt.kSrcCopy;
  bool get isSrcOver => _compOp == CompOpExt.kSrcOver;
  bool get isSrcIn => _compOp == CompOpExt.kSrcIn;
  bool get isSrcOut => _compOp == CompOpExt.kSrcOut;
  bool get isSrcAtop => _compOp == CompOpExt.kSrcAtop;
  bool get isDstCopy => _compOp == CompOpExt.kDstCopy;
  bool get isDstOver => _compOp == CompOpExt.kDstOver;
  bool get isDstIn => _compOp == CompOpExt.kDstIn;
  bool get isDstOut => _compOp == CompOpExt.kDstOut;
  bool get isDstAtop => _compOp == CompOpExt.kDstAtop;
  bool get isXor => _compOp == CompOpExt.kXor;
  bool get isPlus => _compOp == CompOpExt.kPlus;
  bool get isMinus => _compOp == CompOpExt.kMinus;
  bool get isModulate => _compOp == CompOpExt.kModulate;
  bool get isMultiply => _compOp == CompOpExt.kMultiply;
  bool get isScreen => _compOp == CompOpExt.kScreen;
  bool get isOverlay => _compOp == CompOpExt.kOverlay;
  bool get isDarken => _compOp == CompOpExt.kDarken;
  bool get isLighten => _compOp == CompOpExt.kLighten;
  bool get isColorDodge => _compOp == CompOpExt.kColorDodge;
  bool get isColorBurn => _compOp == CompOpExt.kColorBurn;
  bool get isLinearBurn => _compOp == CompOpExt.kLinearBurn;
  bool get isLinearLight => _compOp == CompOpExt.kLinearLight;
  bool get isPinLight => _compOp == CompOpExt.kPinLight;
  bool get isHardLight => _compOp == CompOpExt.kHardLight;
  bool get isSoftLight => _compOp == CompOpExt.kSoftLight;
  bool get isDifference => _compOp == CompOpExt.kDifference;
  bool get isExclusion => _compOp == CompOpExt.kExclusion;
  bool get isAlphaInv => _compOp == CompOpExt.kAlphaInv;

  /// Returns the composition operator flags.
  int get compOpFlags => compOpInfoTable[_compOp];

  /// Returns the pixel coverage format expected by the compositor.
  PixelCoverageFormat get coverageFormat => _coverageFormat;

  /// Tests whether the destination pixel format has an alpha component.
  bool get hasDa => _hasDa;

  /// Tests whether the source pixel format has an alpha component.
  bool get hasSa => _hasSa;

  PixelType get pixelType => _pixelType;
  bool get isA8Pixel => _pixelType == PixelType.kA8;
  bool get isRgba32Pixel => _pixelType == PixelType.kRGBA32;

  /// Returns the current loop mode.
  CMaskLoopType get cMaskLoopType => _cMaskLoopType;

  /// Tests whether the current loop is fully opaque (no mask).
  bool get isLoopOpaque => _cMaskLoopType == CMaskLoopType.kOpaque;

  /// Tests whether the current loop is `CMask` (constant mask).
  bool get isLoopCMask => _cMaskLoopType == CMaskLoopType.kVariant;

  /// Returns the maximum pixels the composite part can handle at a time.
  ///
  /// This value is configured in a way that it's always one or the highest
  /// number of pixels that the CompOpPart can handle at a time. If the
  /// composition operator processes more than one pixel at a time the value
  /// is always a power of 2.
  int get maxPixels => _maxPixels;

  /// Returns the maximum pixels the children of this part can handle.
  int get maxPixelsOfChildren => math.min(dstPart.maxPixels, srcPart.maxPixels);

  void setMaxPixels(int maxPixels) {
    assert(maxPixels <= 0xFF);
    _maxPixels = maxPixels;
  }

  /// Returns pixel granularity passed to `init()`, otherwise the result
  /// should be zero.
  PixelCount get pixelGranularity => _pixelGranularity;

  /// Returns the minimum destination alignment required to the maximum
  /// number of pixels `_max_pixels`.
  Alignment get minAlignment => _minAlignment;

  bool get isUsingSolidPre => !_solidPre.pc.isEmpty || !_solidPre.uc.isEmpty;

  bool get isInPartialMode => _isInPartialMode;

  // Prepare
  // -------

  @override
  void preparePart() {
    final isSolid = srcPart.isSolid;
    var maxPixels = 0;
    var pixelLimit = 64;

    _partFlags |=
        (dstPart.partFlags | srcPart.partFlags) & PipePartFlags.kFetchFlags;

    if (srcPart.hasMaskedAccess && dstPart.hasMaskedAccess) {
      _partFlags |= PipePartFlags.kMaskedAccess;
    }

    // Limit the maximum pixel-step to 4 it the style is not solid and the
    // target is not 64-bit. There's not enough registers to process 8 pixels
    // in parallel in 32-bit mode.
    //
    // NOTE: Upstream tests the runtime (`bl_runtime_is_32bit()`), which is
    // the target of the pipeline; the port tests the target.
    if (pc.is32Bit && !isSolid && _pixelType != PixelType.kA8) {
      pixelLimit = 4;
    }

    // Decrease the maximum pixels to 4 if the source is expensive to fetch.
    // In such case fetching and processing more pixels would result in
    // emitting bloated pipelines that are not faster compared to pipelines
    // working with just 4 pixels at a time.
    if (dstPart.isExpensive || srcPart.isExpensive) {
      pixelLimit = 4;
    }

    switch (pixelType) {
      case PixelType.kA8:
        maxPixels = 8;

      case PixelType.kRGBA32:
        maxPixels = switch (compOp) {
          CompOpExt.kSrcOver => 8,
          CompOpExt.kSrcCopy => 8,
          CompOpExt.kSrcIn => 8,
          CompOpExt.kSrcOut => 8,
          CompOpExt.kSrcAtop => 8,
          CompOpExt.kDstOver => 8,
          CompOpExt.kDstIn => 8,
          CompOpExt.kDstOut => 8,
          CompOpExt.kDstAtop => 8,
          CompOpExt.kXor => 8,
          CompOpExt.kClear => 8,
          CompOpExt.kPlus => 8,
          CompOpExt.kMinus => 4,
          CompOpExt.kModulate => 8,
          CompOpExt.kMultiply => 8,
          CompOpExt.kScreen => 8,
          CompOpExt.kOverlay => 4,
          CompOpExt.kDarken => 8,
          CompOpExt.kLighten => 8,
          CompOpExt.kColorDodge => 1,
          CompOpExt.kColorBurn => 1,
          CompOpExt.kLinearBurn => 8,
          CompOpExt.kLinearLight => 1,
          CompOpExt.kPinLight => 4,
          CompOpExt.kHardLight => 4,
          CompOpExt.kSoftLight => 1,
          CompOpExt.kDifference => 4,
          CompOpExt.kExclusion => 4,
          _ => throw StateError('not reached'),
        };

      default:
        throw StateError('not reached');
    }

    if (maxPixels > 1) {
      maxPixels *= pc.vecMultiplier;
      pixelLimit *= pc.vecMultiplier;
    }

    // Decrease to N pixels at a time if the fetch part doesn't support more.
    // This is suboptimal, but can happen if the fetch part is not optimized.
    maxPixels = math.min(math.min(maxPixels, pixelLimit), srcPart.maxPixels);

    if (isRgba32Pixel) {
      if (maxPixels >= 4) {
        _minAlignment = Alignment.byte16;
      }
    }

    setMaxPixels(maxPixels);
  }

  // Init & Fini
  // -----------

  void init(PipeFunction fn, BaseReg? x, BaseReg? y, int pixelGranularity) {
    _pixelGranularity = pixelGranularity;

    dstPart.init(fn, x, y, pixelType, pixelGranularity);
    srcPart.init(fn, x, y, pixelType, pixelGranularity);
  }

  void fini() {
    dstPart.fini();
    srcPart.fini();

    _pixelGranularity = 0;
  }

  // Optimization Opportunities
  // --------------------------

  /// Tests whether the opaque fill should be optimized and placed into a
  /// separate loop.
  bool shouldOptimizeOpaqueFill() {
    // Should be always optimized if the source is not solid.
    if (!srcPart.isSolid) {
      return true;
    }

    // Do not optimize if the CompOp is TypeA. This operator doesn't need any
    // special handling as the source pixel is multiplied with mask before
    // it's passed to the compositor.
    if ((compOpFlags & CompOpFlags.kTypeA) != 0) {
      return false;
    }

    // Modulate operator just needs to multiply source with mask and add
    // (1 - m) to it.
    if (isModulate) {
      return false;
    }

    // We assume that in all other cases there is a benefit of using
    // optimized `c_mask` loop for a fully opaque mask.
    return true;
  }

  /// Tests whether the compositor should emit a specialized loop that
  /// contains an inlined version of `memcpy()` or `memset()`.
  bool shouldJustCopyOpaqueFill() {
    if (!isSrcCopy) {
      return false;
    }

    if (srcPart.isSolid) {
      return true;
    }

    if (srcPart.isFetchType(FetchType.kPatternAlignedBlit) &&
        srcPart.format == dstPart.format) {
      return true;
    }

    return false;
  }

  // Advance
  // -------

  void startAtX(BaseReg? x) {
    dstPart.startAtX(x);
    srcPart.startAtX(x);
  }

  void advanceX(BaseReg? x, BaseReg? diff) {
    dstPart.advanceX(x, diff);
    srcPart.advanceX(x, diff);
  }

  void advanceY() {
    dstPart.advanceY();
    srcPart.advanceY();
  }

  // Prefetch & Postfetch
  // --------------------

  void enterN() {
    dstPart.enterN();
    srcPart.enterN();
  }

  void leaveN() {
    dstPart.leaveN();
    srcPart.leaveN();
  }

  void prefetchN() {
    dstPart.prefetchN();
    srcPart.prefetchN();
  }

  void postfetchN() {
    dstPart.postfetchN();
    srcPart.postfetchN();
  }

  // Fetch
  // -----

  void dstFetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    dstPart.fetch(p, n, flags, predicate);
  }

  void srcFetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    // Pixels must match as we have already pre-configured the CompOpPart.
    assert(p.type == pixelType);

    if (p.count == 0) {
      p.setCount(n);
    }

    // Composition with a preprocessed solid color.
    if (isUsingSolidPre) {
      final s = _solidPre;

      // INJECT:
      scopedInject(cc, () => _cMaskLoopHook, (node) => _cMaskLoopHook = node,
          () {
        satisfySolidPixels(pc, s, flags);
      });

      if (p.isRGBA32) {
        final pcVecWidth = pc.vecWidthOfPixels(DataWidth.k32, n);
        final ucVecWidth = pc.vecWidthOfPixels(DataWidth.k64, n);

        final pcCount = pc.vecCountOf_(DataWidth.k32, n);
        final ucCount = pc.vecCountOf_(DataWidth.k64, n);

        if ((flags & PixelFlags.kImmutable) != 0) {
          if ((flags & PixelFlags.kPC) != 0) {
            p.pc.init([s.pc[0].cloneAsWidth(pcVecWidth)]);
          }

          if ((flags & PixelFlags.kUC) != 0) {
            p.uc.init([s.uc[0].cloneAsWidth(ucVecWidth)]);
          }

          if ((flags & PixelFlags.kUA) != 0) {
            p.ua.init([s.ua[0].cloneAsWidth(ucVecWidth)]);
          }

          if ((flags & PixelFlags.kUI) != 0) {
            p.ui.init([s.ui[0].cloneAsWidth(ucVecWidth)]);
          }
        } else {
          if ((flags & PixelFlags.kPC) != 0) {
            pc.newVecArray(p.pc, pcCount, pcVecWidth, 'pc', prefix: p.name);
            pc.vMov(p.pc, s.pc[0].cloneAsWidth(pcVecWidth));
          }

          if ((flags & PixelFlags.kUC) != 0) {
            pc.newVecArray(p.uc, ucCount, ucVecWidth, 'uc', prefix: p.name);
            pc.vMov(p.uc, s.uc[0].cloneAsWidth(ucVecWidth));
          }

          if ((flags & PixelFlags.kUA) != 0) {
            pc.newVecArray(p.ua, ucCount, ucVecWidth, 'ua', prefix: p.name);
            pc.vMov(p.ua, s.ua[0].cloneAsWidth(ucVecWidth));
          }

          if ((flags & PixelFlags.kUI) != 0) {
            pc.newVecArray(p.ui, ucCount, ucVecWidth, 'ui', prefix: p.name);
            pc.vMov(p.ui, s.ui[0].cloneAsWidth(ucVecWidth));
          }
        }
      } else if (p.isA8) {
        // TODO: [JIT] UNIMPLEMENTED: A8 pipepine.
        assert(false);
      }

      return;
    }

    // Partial mode is designed to fetch pixels on the right side of the
    // border one by one, so it's an error if the pipeline requests more than
    // 1 pixel at a time.
    if (isInPartialMode) {
      assert(n == 1);

      if (p.isRGBA32) {
        if ((flags & PixelFlags.kImmutable) == 0) {
          if ((flags & PixelFlags.kUC) != 0) {
            pc.newVec128Array(p.uc, 1, 'uc');
            pc.vCvtU8LoToU16(p.uc[0], _partialPixel.pc[0]);
          } else {
            pc.newVec128Array(p.pc, 1, 'pc');
            pc.vMov(p.pc[0], _partialPixel.pc[0]);
          }
        } else {
          p.pc.init([_partialPixel.pc[0]]);
        }
      } else if (p.isA8) {
        p.sa = pc.newGp32('sa');
        pc.sExtractU16(p.sa!, _partialPixel.ua[0], 0);
      }

      satisfyPixels(pc, p, flags);
      return;
    }

    srcPart.fetch(p, n, flags, predicate);
  }

  // PartialFetch
  // ------------

  void enterPartialMode([int partialFlags = PixelFlags.kNone]) {
    // Doesn't apply to solid fills.
    if (isUsingSolidPre) {
      return;
    }

    // TODO: [JIT] We only support partial fetch of 4 pixels at the moment.
    assert(!isInPartialMode);
    assert(pixelGranularity == 4);

    switch (pixelType) {
      case PixelType.kA8:
        srcFetch(_partialPixel, pixelGranularity, PixelFlags.kUA | partialFlags,
            pc.emptyPredicate());

      case PixelType.kRGBA32:
        srcFetch(_partialPixel, pixelGranularity, PixelFlags.kPC | partialFlags,
            pc.emptyPredicate());

      default:
        throw StateError('not reached');
    }

    _isInPartialMode = true;
  }

  void exitPartialMode() {
    // Doesn't apply to solid fills.
    if (isUsingSolidPre) {
      return;
    }

    assert(isInPartialMode);

    _isInPartialMode = false;
    _partialPixel.resetAllExceptTypeAndName();
  }

  void nextPartialPixel() {
    if (!isInPartialMode) return;

    switch (pixelType) {
      case PixelType.kA8:
        final pix = _partialPixel.ua[0];
        pc.shiftOrRotateRight(pix, pix, 2);

      case PixelType.kRGBA32:
        final pix = _partialPixel.pc[0];
        pc.shiftOrRotateRight(pix, pix, 4);

      default:
        throw StateError('not reached');
    }
  }

  // CMask - Init & Fini
  // -------------------

  /// `c_mask_init(const Mem& mem)` and `c_mask_init(const Gp& sm, const Vec&
  /// vm)`: [smOrMem] is the memory operand of the mask or its scalar
  /// register (which may be null when [vm] is given).
  void cMaskInit(Object? smOrMem, [BaseReg? vm_]) {
    if (smOrMem is BaseMem) {
      final mem = smOrMem;
      switch (pixelType) {
        case PixelType.kA8:
          final mGp = pc.newGp32('msk');
          pc.loadU8(mGp, mem);
          cMaskInitA8(mGp, null);

        case PixelType.kRGBA32:
          final vm = pc.newVec('vm');
          if (coverageFormat == PixelCoverageFormat.kPacked) {
            pc.vBroadcastU8z(vm, mem);
          } else {
            pc.vBroadcastU16z(vm, mem);
          }
          this.cMaskInitRgba32(vm);

        default:
          throw StateError('not reached');
      }
      return;
    }

    final sm = smOrMem as BaseReg?;
    var vm = vm_;

    switch (pixelType) {
      case PixelType.kA8:
        cMaskInitA8(sm, vm);

      case PixelType.kRGBA32:
        if (vm == null && sm != null) {
          vm = pc.newVec('vm');
          if (coverageFormat == PixelCoverageFormat.kPacked) {
            pc.vBroadcastU8z(vm, sm);
          } else {
            pc.vBroadcastU16z(vm, sm);
          }
        }

        this.cMaskInitRgba32(vm);

      default:
        throw StateError('not reached');
    }
  }

  void cMaskInitOpaque() {
    switch (pixelType) {
      case PixelType.kA8:
        cMaskInitA8(null, null);

      case PixelType.kRGBA32:
        this.cMaskInitRgba32(null);

      default:
        throw StateError('not reached');
    }
  }

  void cMaskFini() {
    switch (pixelType) {
      case PixelType.kA8:
        cMaskFiniA8();

      case PixelType.kRGBA32:
        this.cMaskFiniRgba32();

      default:
        throw StateError('not reached');
    }
  }

  void _cMaskLoopInit(CMaskLoopType loopType) {
    // Make sure `_c_mask_loop_init()` and `_c_mask_loop_fini()` are used as
    // a pair.
    assert(_cMaskLoopType == CMaskLoopType.kNone);
    assert(_cMaskLoopHook == null);

    _cMaskLoopType = loopType;
    _cMaskLoopHook = cc.cursor;
  }

  void _cMaskLoopFini() {
    // Make sure `_c_mask_loop_init()` and `_c_mask_loop_fini()` are used as
    // a pair.
    assert(_cMaskLoopType != CMaskLoopType.kNone);
    assert(_cMaskLoopHook != null);

    _cMaskLoopType = CMaskLoopType.kNone;
    _cMaskLoopHook = null;
  }

  // CMask - Generic Loop
  // --------------------

  void cMaskGenericLoop(BaseReg i) {
    if (isLoopOpaque && shouldJustCopyOpaqueFill()) {
      cMaskMemcpyOrMemsetLoop(i);
      return;
    }

    cMaskGenericLoopVec(i);
  }

  void cMaskGenericLoopVec(BaseReg i) {
    final n = maxPixels;

    final dPtr = (dstPart as FetchPixelPtrPart).ptr;

    // 1 pixel at a time.
    if (n == 1) {
      final L_Loop = pc.newLabel();

      pc.bind(L_Loop);
      cMaskProcStoreAdvance(dPtr, 1, Alignment.byte1);
      pc.j(L_Loop, subNz(i, 1));

      return;
    }

    assert(minAlignment.size >= Alignment.byte1.size);
    // uint32_t alignment_mask = min_alignment().value() - 1;

    // 4 pixels at a time.
    if (n == 4) {
      final L_Loop = pc.newLabel();
      final L_Tail = pc.newLabel();
      final L_Done = pc.newLabel();

      enterN();
      prefetchN();

      pc.j(L_Tail, subC(i, n));

      pc.bind(L_Loop);
      cMaskProcStoreAdvance(dPtr, n);
      pc.j(L_Loop, subNc(i, n));

      pc.bind(L_Tail);
      pc.j(L_Done, addZ(i, n));

      final predicate = PixelPredicate();
      predicate.init(n, PredicateFlags.kNeverFull, i);
      cMaskProcStoreAdvance(dPtr, n, Alignment.byte1, predicate);

      pc.bind(L_Done);

      postfetchN();
      leaveN();
      return;
    }

    // 8 pixels at a time.
    if (n == 8) {
      final L_LoopN = pc.newLabel();
      final L_SkipN = pc.newLabel();
      final L_Exit = pc.newLabel();

      enterN();
      prefetchN();

      pc.j(L_SkipN, subC(i, n));

      pc.bind(L_LoopN);
      cMaskProcStoreAdvance(dPtr, n, Alignment.byte1);
      pc.j(L_LoopN, subNc(i, n));

      pc.bind(L_SkipN);
      pc.j(L_Exit, addZ(i, n));

      if (pc.use512BitSimd) {
        final predicate = PixelPredicate.of(n, PredicateFlags.kNeverFull, i);
        cMaskProcStoreAdvance(dPtr, n, Alignment.byte1, predicate);
      } else {
        final L_Skip4 = pc.newLabel();
        pc.j(L_Skip4, ucmpLt(i, 4));
        cMaskProcStoreAdvance(dPtr, 4, Alignment.byte1);
        pc.j(L_Exit, subZ(i, 4));

        pc.bind(L_Skip4);
        final predicate = PixelPredicate.of(8, PredicateFlags.kNeverFull, i);
        cMaskProcStoreAdvance(dPtr, 4, Alignment.byte1, predicate);
      }

      pc.bind(L_Exit);

      postfetchN();
      leaveN();

      return;
    }

    // 16 pixels at a time.
    if (n == 16) {
      final L_LoopN = pc.newLabel();
      final L_SkipN = pc.newLabel();
      final L_Exit = pc.newLabel();

      enterN();
      prefetchN();

      pc.j(L_SkipN, subC(i, n));

      pc.bind(L_LoopN);
      cMaskProcStoreAdvance(dPtr, n, Alignment.byte1);
      pc.j(L_LoopN, subNc(i, n));

      pc.bind(L_SkipN);
      pc.j(L_Exit, addZ(i, n));

      if (pc.use512BitSimd) {
        final predicate = PixelPredicate.of(n, PredicateFlags.kNeverFull, i);
        cMaskProcStoreAdvance(dPtr, n, Alignment.byte1, predicate);
      } else {
        final L_Skip8 = pc.newLabel();
        pc.j(L_Skip8, ucmpLt(i, 8));
        cMaskProcStoreAdvance(dPtr, 8, Alignment.byte1);
        pc.j(L_Exit, subZ(i, 8));

        pc.bind(L_Skip8);
        final predicate = PixelPredicate.of(8, PredicateFlags.kNeverFull, i);
        cMaskProcStoreAdvance(dPtr, 8, Alignment.byte1, predicate);
      }

      pc.bind(L_Exit);

      postfetchN();
      leaveN();

      return;
    }

    // 32 pixels at a time.
    if (n == 32) {
      final L_LoopN = pc.newLabel();
      final L_SkipN = pc.newLabel();
      final L_Loop8 = pc.newLabel();
      final L_Skip8 = pc.newLabel();
      final L_Exit = pc.newLabel();

      enterN();
      prefetchN();

      pc.j(L_SkipN, subC(i, n));

      pc.bind(L_LoopN);
      cMaskProcStoreAdvance(dPtr, n, Alignment.byte1);
      pc.j(L_LoopN, subNc(i, n));

      pc.bind(L_SkipN);
      pc.j(L_Exit, addZ(i, n));
      pc.j(L_Skip8, subC(i, 8));

      pc.bind(L_Loop8);
      cMaskProcStoreAdvance(dPtr, 8, Alignment.byte1);
      pc.j(L_Loop8, subNc(i, 8));

      pc.bind(L_Skip8);
      pc.j(L_Exit, addZ(i, 8));

      final predicate = PixelPredicate.of(8, PredicateFlags.kNeverFull, i);
      cMaskProcStoreAdvance(dPtr, 8, Alignment.byte1, predicate);

      pc.bind(L_Exit);

      postfetchN();
      leaveN();

      return;
    }

    throw StateError('not reached');
  }

  // CMask - Granular Loop
  // ---------------------

  void cMaskGranularLoop(BaseReg i) {
    if (isLoopOpaque && shouldJustCopyOpaqueFill()) {
      cMaskMemcpyOrMemsetLoop(i);
      return;
    }

    cMaskGranularLoopVec(i);
  }

  void cMaskGranularLoopVec(BaseReg i) {
    assert(pixelGranularity == 4);

    final dPtr = (dstPart as FetchPixelPtrPart).ptr;
    if (pixelGranularity == 4) {
      // 1 pixel at a time.
      if (maxPixels == 1) {
        final L_Loop = pc.newLabel();
        final L_Step = pc.newLabel();

        pc.bind(L_Loop);
        enterPartialMode();

        pc.bind(L_Step);
        cMaskProcStoreAdvance(dPtr, 1);
        pc.dec(i);
        nextPartialPixel();

        pc.j(L_Step, testNz(i, 0x3));
        exitPartialMode();

        pc.j(L_Loop, testNz(i));
        return;
      }

      // 4 pixels at a time.
      if (maxPixels == 4) {
        final L_Loop = pc.newLabel();

        pc.bind(L_Loop);
        cMaskProcStoreAdvance(dPtr, 4);
        pc.j(L_Loop, subNz(i, 4));

        return;
      }

      // 8 pixels at a time.
      if (maxPixels == 8) {
        final L_Loop_Iter8 = pc.newLabel();
        final L_Skip = pc.newLabel();
        final L_End = pc.newLabel();

        pc.j(L_Skip, subC(i, 8));

        pc.bind(L_Loop_Iter8);
        cMaskProcStoreAdvance(dPtr, 8);
        pc.j(L_Loop_Iter8, subNc(i, 8));

        pc.bind(L_Skip);
        pc.j(L_End, addZ(i, 8));

        // 4 remaining pixels.
        cMaskProcStoreAdvance(dPtr, 4);

        pc.bind(L_End);
        return;
      }

      // 16 pixels at a time.
      if (maxPixels == 16) {
        final L_Loop_Iter16 = pc.newLabel();
        final L_Loop_Iter4 = pc.newLabel();
        final L_Skip = pc.newLabel();
        final L_End = pc.newLabel();

        pc.j(L_Skip, subC(i, 16));

        pc.bind(L_Loop_Iter16);
        cMaskProcStoreAdvance(dPtr, 16);
        pc.j(L_Loop_Iter16, subNc(i, 16));

        pc.bind(L_Skip);
        pc.j(L_End, addZ(i, 16));

        // 4 remaining pixels.
        pc.bind(L_Loop_Iter4);
        cMaskProcStoreAdvance(dPtr, 4);
        pc.j(L_Loop_Iter4, subNz(i, 4));

        pc.bind(L_End);
        return;
      }

      // 32 pixels at a time.
      if (maxPixels == 32) {
        final L_Loop_Iter32 = pc.newLabel();
        final L_Loop_Iter4 = pc.newLabel();
        final L_Skip = pc.newLabel();
        final L_End = pc.newLabel();

        pc.j(L_Skip, subC(i, 32));

        pc.bind(L_Loop_Iter32);
        cMaskProcStoreAdvance(dPtr, 32);
        pc.j(L_Loop_Iter32, subNc(i, 32));

        pc.bind(L_Skip);
        pc.j(L_End, addZ(i, 32));

        // 4 remaining pixels.
        pc.bind(L_Loop_Iter4);
        cMaskProcStoreAdvance(dPtr, 4);
        pc.j(L_Loop_Iter4, subNz(i, 4));

        pc.bind(L_End);
        return;
      }
    }

    throw StateError('not reached');
  }

  // CMask - MemCopy & MemSet Loop
  // -----------------------------

  void cMaskMemcpyOrMemsetLoop(BaseReg i) {
    assert(shouldJustCopyOpaqueFill());
    final dPtr = (dstPart as FetchPixelPtrPart).ptr;

    if (srcPart.isSolid) {
      // Optimized solid opaque fill -> MemSet.
      assert(_solidOpt.px != null);
      inlineFillSpanLoop(
          pc, dPtr, _solidOpt.px!, i, 64, dstPart.bpp, pixelGranularity);
    } else if (srcPart.isFetchType(FetchType.kPatternAlignedBlit)) {
      // Optimized solid opaque blit -> MemCopy.
      inlineCopySpanLoop(pc, dPtr, (srcPart as FetchSimplePatternPart).f.srcp1,
          i, 64, dstPart.bpp, pixelGranularity, dstPart.format);
    } else {
      throw StateError('not reached');
    }
  }

  // CMask - Composition Helpers
  // ---------------------------

  /// `c_mask_proc_store_advance(d_ptr, n[, alignment[, predicate]])`: the
  /// overload without a predicate uses a new (empty) predicate.
  void cMaskProcStoreAdvance(BaseReg dPtr, PixelCount n,
      [Alignment alignment = Alignment.byte1, PixelPredicate? predicate]) {
    predicate ??= PixelPredicate();

    final dPix = Pixel.named('d', pixelType);

    switch (pixelType) {
      case PixelType.kA8:
        if (n == 1) {
          cMaskProcA8Gp(dPix, PixelFlags.kSA | PixelFlags.kImmutable);
        } else {
          cMaskProcA8Vec(dPix, n, PixelFlags.kImmutable, predicate);
        }
        storePixelsAndAdvance(pc, dPtr, dPix, n, 1, alignment, predicate);

      case PixelType.kRGBA32:
        this.cMaskProcRgba32Vec(dPix, n, PixelFlags.kImmutable, predicate);
        storePixelsAndAdvance(pc, dPtr, dPix, n, 4, alignment, predicate);

      default:
        throw StateError('not reached');
    }
  }

  // VMask - Composition Helpers
  // ---------------------------

  void vMaskGenericLoop(
      BaseReg i, BaseReg dPtr, BaseReg mPtr, GlobalAlpha? ga, Label? done) {
    var strategy = _CompOpLoopStrategy.kLoop1;

    if (maxPixels >= 8) {
      strategy = _CompOpLoopStrategy.kLoopNTail4;
    } else if (maxPixels >= 4) {
      strategy = _CompOpLoopStrategy.kLoopNTailN;
    }

    switch (strategy) {
      case _CompOpLoopStrategy.kLoop1:
        final L_Loop1 = pc.newLabel();
        final L_Done = done ?? pc.newLabel();

        pc.bind(L_Loop1);
        vMaskGenericStep(dPtr, 1, mPtr, ga);
        pc.j(L_Loop1, subNz(i, 1));

        if (done != null) {
          pc.j(L_Done);
        } else {
          pc.bind(L_Done);
        }

      case _CompOpLoopStrategy.kLoopNTail4:
        final n = math.min(maxPixels, 8);

        final L_LoopN = pc.newLabel();
        final L_SkipN = pc.newLabel();
        final L_Skip4 = pc.newLabel();
        final L_Done = pc.newLabel();

        enterN();
        prefetchN();

        pc.j(L_SkipN, subC(i, n));

        pc.bind(L_LoopN);
        vMaskGenericStep(dPtr, n, mPtr, ga);
        pc.j(L_LoopN, subNc(i, n));

        pc.bind(L_SkipN);
        pc.j(L_Done, addZ(i, n));

        pc.j(L_Skip4, ucmpLt(i, 4));
        vMaskGenericStep(dPtr, 4, mPtr, ga);
        pc.j(L_Done, subZ(i, 4));

        pc.bind(L_Skip4);
        final predicate = PixelPredicate.of(n, PredicateFlags.kNeverFull, i);
        vMaskGenericStep(dPtr, 4, mPtr, ga, predicate);
        pc.bind(L_Done);

        postfetchN();
        leaveN();

        if (done != null) pc.j(done);

      case _CompOpLoopStrategy.kLoopNTailN:
        final n = math.min(maxPixels, 8);

        final L_LoopN = pc.newLabel();
        final L_SkipN = pc.newLabel();
        final L_Done = pc.newLabel();

        enterN();
        prefetchN();

        pc.j(L_SkipN, subC(i, n));

        pc.bind(L_LoopN);
        vMaskGenericStep(dPtr, n, mPtr, ga);
        pc.j(L_LoopN, subNc(i, n));

        pc.bind(L_SkipN);
        pc.j(L_Done, addZ(i, n));

        final predicate = PixelPredicate.of(n, PredicateFlags.kNeverFull, i);
        vMaskGenericStep(dPtr, n, mPtr, ga, predicate);

        pc.bind(L_Done);

        postfetchN();
        leaveN();

        if (done != null) pc.j(done);
    }
  }

  /// `v_mask_generic_step(d_ptr, n, mPtr, ga[, predicate])`: the overload
  /// without a predicate uses a new (empty) predicate.
  void vMaskGenericStep(
      BaseReg dPtr, PixelCount n, BaseReg mPtr, GlobalAlpha? ga,
      [PixelPredicate? predicate]) {
    predicate ??= PixelPredicate();

    switch (pixelType) {
      case PixelType.kA8:
        if (n == 1) {
          assert(predicate.isEmpty);

          final sm = pc.newGp32('sm');
          pc.loadU8(sm, memPtr(mPtr));
          pc.add(mPtr, mPtr, n);

          if (ga != null) {
            pc.mul(sm, sm, ga.sa().r32);
            pc.div255U32(sm, sm);
          }

          final dPix = Pixel.named('d', pixelType);
          vMaskProcA8Gp(dPix, PixelFlags.kSA | PixelFlags.kImmutable, sm,
              PixelCoverageFlags.kNone);
          storePixelsAndAdvance(
              pc, dPtr, dPix, n, 1, Alignment.byte1, pc.emptyPredicate());
        } else {
          final vm = VecArray();
          fetchMaskA8(pc, vm, mPtr, n, pixelType, coverageFormat,
              AdvanceMode.kAdvance, predicate, ga);
          vMaskProcStoreAdvance(dPtr, n, vm, PixelCoverageFlags.kNone,
              Alignment.byte1, predicate);
        }

      case PixelType.kRGBA32:
        final vm = VecArray();
        fetchMaskA8(pc, vm, mPtr, n, pixelType, coverageFormat,
            AdvanceMode.kAdvance, predicate, ga);
        vMaskProcStoreAdvance(
            dPtr, n, vm, PixelCoverageFlags.kNone, Alignment.byte1, predicate);

      default:
        throw StateError('not reached');
    }
  }

  /// `v_mask_proc_store_advance(d_ptr, n, vm, coverage_flags[, alignment[,
  /// predicate]])`: the overload without a predicate uses a new (empty)
  /// predicate.
  void vMaskProcStoreAdvance(
      BaseReg dPtr, PixelCount n, VecArray vm, int coverageFlags,
      [Alignment alignment = Alignment.byte1, PixelPredicate? predicate]) {
    predicate ??= PixelPredicate();

    final dPix = Pixel.named('d', pixelType);

    switch (pixelType) {
      case PixelType.kA8:
        assert(n != 1);

        vMaskProcA8Vec(dPix, n, PixelFlags.kPA | PixelFlags.kImmutable, vm,
            coverageFlags, predicate);
        storePixelsAndAdvance(pc, dPtr, dPix, n, 1, alignment, predicate);

      case PixelType.kRGBA32:
        this.vMaskProcRgba32Vec(
            dPix, n, PixelFlags.kImmutable, vm, coverageFlags, predicate);
        storePixelsAndAdvance(pc, dPtr, dPix, n, 4, alignment, predicate);

      default:
        throw StateError('not reached');
    }
  }

  void vMaskProc(Pixel out, int flags, BaseReg msk, int coverageFlags) {
    switch (pixelType) {
      case PixelType.kA8:
        vMaskProcA8Gp(out, flags, msk, coverageFlags);

      case PixelType.kRGBA32:
        final vm = pc.newVec128('c.vm');

        if (pc.isX86Family && !pc.hasAvx) {
          pc.sMovU32(vm, msk);
          pc.vSwizzleLoU16x4(vm, vm, swizzle4(0, 0, 0, 0));
        } else {
          pc.vBroadcastU16(vm, msk);
        }

        final vm_ = VecArray.from1(vm);
        this.vMaskProcRgba32Vec(
            out, 1, flags, vm_, PixelCoverageFlags.kNone, pc.emptyPredicate());

      default:
        throw StateError('not reached');
    }
  }

  // CMask - Init & Fini - A8
  // ------------------------

  void cMaskInitA8(BaseReg? sm_, BaseReg? vm_) {
    var sm = sm_;
    var vm = vm_;

    final hasMask = sm != null || vm != null;
    if (hasMask) {
      // SM must be 32-bit, so make it 32-bit if it's 64-bit for any reason.
      if (sm != null) {
        sm = sm.r32;
      }

      if (vm != null && sm == null) {
        sm = pc.newGp32('sm');
        pc.sExtractU16(sm, vm, 0);
      }

      _mask.sm = sm;
      _mask.vm = vm;
    }

    if (srcPart.isSolid) {
      final solidPart = srcPart as FetchSolidPart;
      final s = solidPart._pixel;
      final o = _solidOpt;
      var convertToVec = true;

      // CMaskInit - A8 - Solid - SrcCopy
      // --------------------------------

      if (isSrcCopy) {
        if (!hasMask) {
          // Xa = Sa
          solidPart.initSolidFlags(PixelFlags.kSA);
          o.sa = s.sa;

          if (maxPixels > 1) {
            solidPart.initSolidFlags(PixelFlags.kPA);
            o.px = s.pa[0];
          }

          convertToVec = false;
        } else {
          if (pc.isArm64) {
            // Xa  = (Sa * m)
            // Vn  = (1 - m)
            solidPart.initSolidFlags(PixelFlags.kSA);

            o.sx = pc.newGp32('p.sx');
            o.sy = pc.newGp32('p.sy');

            pc.mul(o.sx!, s.sa!, sm!);
            pc.invU8(o.sy!, sm);

            if (maxPixels > 1) {
              o.ux = pc.newVec('p.ux');
              o.vn = pc.newVec('p.vn');

              pc.vBroadcastU16(o.ux!, o.sx!);
              pc.vBroadcastU8(o.vn!, o.sy!);
            }

            convertToVec = false;
          } else {
            // Xa = (Sa * m) + <Rounding>
            // Ya = (1 - m)
            solidPart.initSolidFlags(PixelFlags.kSA);

            o.sx = pc.newGp32('p.sx');
            o.sy = sm;

            pc.mul(o.sx!, s.sa!, o.sy!);
            pc.add(o.sx!, o.sx!, Imm(0x80)); // Rounding
            pc.invU8(o.sy!, o.sy!);
          }
        }
      }

      // CMaskInit - A8 - Solid - SrcOver
      // --------------------------------

      else if (isSrcOver) {
        if (!hasMask) {
          // Xa = Sa * 1 + 0.5 <Rounding>
          // Ya = 1 - Sa
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = pc.newGp32('p.sx');
          o.sy = sm;

          pc.mov(o.sx!, s.sa!);
          pc.shl(o.sx!, o.sx!, 8);
          pc.sub(o.sx!, o.sx!, s.sa!);
          // NOTE: `o.sy` is `sm`, which is invalid when there is no mask
          // (kept as upstream).
          pc.invU8(o.sy!, o.sy!);
        } else {
          // Xa = Sa * m + 0.5 <Rounding>
          // Ya = 1 - (Sa * m)
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = pc.newGp32('p.sx');
          o.sy = sm;

          pc.mul(o.sy!, sm!, s.sa!);
          pc.div255U32(o.sy!, o.sy!);

          pc.shl(o.sx!, o.sy!, Imm(8));
          pc.sub(o.sx!, o.sx!, o.sy!);
          if (pc.isX86Family) {
            pc.add(o.sx!, o.sx!, Imm(0x80));
          }
          pc.invU8(o.sy!, o.sy!);
        }

        if (pc.isArm64) {
          if (maxPixels > 1) {
            o.ux = pc.newVec('p.ux');
            o.py = pc.newVec('p.py');

            pc.vBroadcastU16(o.ux!, o.sx!);
            pc.vBroadcastU8(o.py!, o.sy!);
          }

          convertToVec = false;
        }
      }

      // CMaskInit - A8 - Solid - SrcIn
      // ------------------------------

      else if (isSrcIn) {
        if (!hasMask) {
          // Xa = Sa
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = s.sa;
          if (maxPixels > 1) {
            solidPart.initSolidFlags(PixelFlags.kUA);
            o.ux = s.ua[0];
          }
        } else {
          // Xa = Sa * m + (1 - m)
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = pc.newGp32('o.sx');
          pc.mul(o.sx!, s.sa!, sm!);
          pc.div255U32(o.sx!, o.sx!);
          pc.invU8(sm, sm);
          pc.add(o.sx!, o.sx!, sm);
        }
      }

      // CMaskInit - A8 - Solid - SrcOut
      // -------------------------------

      else if (isSrcOut) {
        if (!hasMask) {
          // Xa = Sa
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = s.sa;
          if (maxPixels > 1) {
            solidPart.initSolidFlags(PixelFlags.kUA);
            o.ux = s.ua[0];
          }
        } else {
          // Xa = Sa * m
          // Ya = 1  - m
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = pc.newGp32('o.sx');
          o.sy = sm;

          pc.mul(o.sx!, s.sa!, o.sy!);
          pc.div255U32(o.sx!, o.sx!);
          pc.invU8(o.sy!, o.sy!);
        }
      }

      // CMaskInit - A8 - Solid - DstOut
      // -------------------------------

      else if (isDstOut) {
        if (!hasMask) {
          // Xa = 1 - Sa
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = pc.newGp32('o.sx');
          pc.invU8(o.sx!, s.sa!);

          if (maxPixels > 1) {
            solidPart.initSolidFlags(PixelFlags.kUI);
            o.ux = s.ui[0];
          }
        } else {
          // Xa = 1 - (Sa * m)
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = sm;
          pc.mul(o.sx!, sm!, s.sa!);
          pc.div255U32(o.sx!, o.sx!);
          pc.invU8(o.sx!, o.sx!);
        }
      }

      // CMaskInit - A8 - Solid - Xor
      // ----------------------------

      else if (isXor) {
        if (!hasMask) {
          // Xa = Sa
          // Ya = 1 - Xa (SIMD only)
          solidPart.initSolidFlags(PixelFlags.kSA);
          o.sx = s.sa;

          if (maxPixels > 1) {
            solidPart.initSolidFlags(PixelFlags.kUA | PixelFlags.kUI);

            o.ux = s.ua[0];
            o.uy = s.ui[0];
          }
        } else {
          // Xa = Sa * m
          // Ya = 1 - Xa (SIMD only)
          solidPart.initSolidFlags(PixelFlags.kSA);

          o.sx = pc.newGp32('o.sx');
          pc.mul(o.sx!, sm!, s.sa!);
          pc.div255U32(o.sx!, o.sx!);

          if (maxPixels > 1) {
            o.ux = pc.newVec('o.ux');
            o.uy = pc.newVec('o.uy');
            pc.vBroadcastU16(o.ux!, o.sx!);
            pc.vInv255U16(o.uy!, o.ux!);
          }
        }
      }

      // CMaskInit - A8 - Solid - Plus
      // -----------------------------

      else if (isPlus) {
        if (!hasMask) {
          // Xa = Sa
          solidPart.initSolidFlags(PixelFlags.kSA | PixelFlags.kPA);
          o.sa = s.sa;
          o.px = s.pa[0];
          convertToVec = false;
        } else {
          // Xca = Sca * m
          // Xa  = Sa  * m
          solidPart.initSolidFlags(PixelFlags.kSA);
          o.sx = sm;
          pc.mul(o.sx!, o.sx!, s.sa!);
          pc.div255U32(o.sx!, o.sx!);

          if (maxPixels > 1) {
            o.px = pc.newVec('o.px');
            pc.mul(o.sx!, o.sx!, 0x01010101);
            pc.vBroadcastU32(o.px!, o.sx!);
            pc.shr(o.sx!, o.sx!, Imm(24));
          }

          convertToVec = false;
        }
      }

      // CMaskInit - A8 - Solid - Extras
      // -------------------------------

      if (convertToVec && maxPixels > 1) {
        if (o.sx != null && o.ux == null) {
          if (coverageFormat == PixelCoverageFormat.kPacked) {
            o.px = pc.newVec('p.px');
            pc.vBroadcastU8(o.px!, o.sx!);
          } else {
            o.ux = pc.newVec('p.ux');
            pc.vBroadcastU16(o.ux!, o.sx!);
          }
        }

        if (o.sy != null && o.uy == null) {
          if (coverageFormat == PixelCoverageFormat.kPacked) {
            o.py = pc.newVec('p.py');
            pc.vBroadcastU8(o.py!, o.sy!);
          } else {
            o.uy = pc.newVec('p.uy');
            pc.vBroadcastU16(o.uy!, o.sy!);
          }
        }
      }
    } else {
      if (sm != null && vm == null && maxPixels > 1) {
        vm = pc.newVec('vm');
        if (coverageFormat == PixelCoverageFormat.kPacked) {
          pc.vBroadcastU8z(vm, sm);
        } else {
          pc.vBroadcastU16z(vm, sm);
        }
        _mask.vm = vm;
      }

      /*
      // CMaskInit - A8 - NonSolid - SrcCopy
      // -----------------------------------

      if (is_src_copy()) {
        if (has_mask) {
          Vec vn = pc->new_vec("vn");
          pc->v_inv255_u16(vn, m);
          _mask->vec.vn = vn;
        }
      }
      */
    }

    _cMaskLoopInit(hasMask ? CMaskLoopType.kVariant : CMaskLoopType.kOpaque);
  }

  void cMaskFiniA8() {
    if (srcPart.isSolid) {
      _solidOpt.reset();
      _solidPre.reset();
    } else {
      // TODO: [JIT] ???
    }

    _mask.reset();
    _cMaskLoopFini();
  }

  // CMask - Proc - A8
  // -----------------

  void cMaskProcA8Gp(Pixel out, int flags) {
    out.setCount(1);

    final hasMask = isLoopCMask;

    if (srcPart.isSolid) {
      final d = Pixel.named('d', pixelType);
      final o = _solidOpt;

      final sx = pc.newGp32('sx');

      // CMaskProc - A8 - SrcCopy
      // ------------------------

      if (isSrcCopy) {
        if (!hasMask) {
          // Da' = Xa
          out.sa = o.sa;
          out.makeImmutable();
        } else {
          // Da' = Xa  + Da .(1 - m)
          dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
          final da = d.sa!;

          pc.mul(da, da, o.sy!);
          pc.add(da, da, o.sx!);
          pc.mul257Hu16(da, da);

          out.sa = da;
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - SrcOver
      // ------------------------

      if (isSrcOver) {
        // Da' = Xa + Da .Ya
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
        final da = d.sa!;

        pc.mul(da, da, o.sy!);
        pc.add(da, da, o.sx!);
        pc.mul257Hu16(da, da);

        out.sa = da;

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - SrcIn & DstOut
      // -------------------------------

      if (isSrcIn || isDstOut) {
        // Da' = Xa.Da
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
        final da = d.sa!;

        pc.mul(da, da, o.sx!);
        pc.div255U32(da, da);
        out.sa = da;

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - SrcOut
      // -----------------------

      if (isSrcOut) {
        if (!hasMask) {
          // Da' = Xa.(1 - Da)
          dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
          final da = d.sa!;

          pc.invU8(da, da);
          pc.mul(da, da, o.sx!);
          pc.div255U32(da, da);
          out.sa = da;
        } else {
          // Da' = Xa.(1 - Da) + Da.Ya
          dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
          final da = d.sa!;

          pc.invU8(sx, da);
          pc.mul(da, da, o.sy!);
          pc.mul(sx, sx, o.sx!);
          pc.add(da, da, sx);
          pc.div255U32(da, da);
          out.sa = da;
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - Xor
      // --------------------

      if (isXor) {
        // Da' = Xa.(1 - Da) + Da.Ya
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
        final da = d.sa!;

        pc.mul(sx, da, o.sy!);
        pc.invU8(da, da);
        pc.mul(da, da, o.sx!);
        pc.add(da, da, sx);
        pc.div255U32(da, da);
        out.sa = da;

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - Plus
      // ---------------------

      if (isPlus) {
        // Da' = Clamp(Da + Xa)
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
        final da = d.sa!;

        pc.addsU8(da, da, o.sx!);
        out.sa = da;

        satisfyPixels(pc, out, flags);
        return;
      }
    }

    vMaskProcA8Gp(out, flags, _mask.sm, PixelCoverageFlags.kImmutable);
  }

  void cMaskProcA8Vec(
      Pixel out, PixelCount n, int flags, PixelPredicate predicate) {
    out.setCount(n);

    final hasMask = isLoopCMask;

    if (srcPart.isSolid) {
      final d = Pixel.named('d', pixelType);
      final o = _solidOpt;

      final paVecWidth = pc.vecWidthOfPixels(DataWidth.k8, n);
      final uaVecWidth = pc.vecWidthOfPixels(DataWidth.k16, n);
      final fullN = pc.vecCountOf_(DataWidth.k16, n);

      final xa = VecArray();
      pc.newVecArray(xa, fullN, uaVecWidth, 'x');

      // CMaskProc - A8 - SrcCopy
      // ------------------------

      if (isSrcCopy) {
        if (!hasMask) {
          // Da' = Xa
          out.pa.init([o.px!.cloneAsWidth(paVecWidth)]);
          out.makeImmutable();
        } else {
          if (pc.isArm64) {
            dstFetch(d, n, PixelFlags.kPA, predicate);

            mulU8Widen(pc, xa, d.pa, o.vn!, n);
            pc.vAddU16(xa, xa, o.ux!);
            combineDiv255AndOutA8(pc, out, flags, xa);
          } else {
            // Da' = Xa + Da .(1 - m)
            dstFetch(d, n, PixelFlags.kUA, predicate);

            final s_ux = o.ux!.cloneAs(d.ua[0]);
            final s_uy = o.uy!.cloneAs(d.ua[0]);

            pc.vMulI16(d.ua, d.ua, s_uy);
            pc.vAddI16(d.ua, d.ua, s_ux);
            pc.vMul257HiU16(d.ua, d.ua);

            out.ua.initFrom(d.ua);
          }
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - SrcOver
      // ------------------------

      if (isSrcOver) {
        if (pc.isArm64) {
          // Da' = Xa + Da.Ya
          dstFetch(d, n, PixelFlags.kPA, predicate);

          mulU8Widen(pc, xa, d.pa, o.py!, n);
          pc.vAddI16(xa, xa, o.ux!);
          combineDiv255AndOutA8(pc, out, flags, xa);
        } else {
          // Da' = Xa + Da.Ya
          dstFetch(d, n, PixelFlags.kUA, predicate);

          final s_ux = o.ux!.cloneAs(d.ua[0]);
          final s_uy = o.uy!.cloneAs(d.ua[0]);

          pc.vMulI16(d.ua, d.ua, s_uy);
          pc.vAddI16(d.ua, d.ua, s_ux);
          pc.vMul257HiU16(d.ua, d.ua);

          out.ua.initFrom(d.ua);
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - SrcIn & DstOut
      // -------------------------------

      if (isSrcIn || isDstOut) {
        // Da' = Xa.Da
        dstFetch(d, n, PixelFlags.kUA, predicate);

        final s_ux = o.ux!.cloneAs(d.ua[0]);

        pc.vMulU16(d.ua, d.ua, s_ux);
        pc.vDiv255U16(d.ua);
        out.ua.initFrom(d.ua);

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - SrcOut
      // -----------------------

      if (isSrcOut) {
        if (!hasMask) {
          // Da' = Xa.(1 - Da)
          dstFetch(d, n, PixelFlags.kUA, predicate);

          final s_ux = o.ux!.cloneAs(d.ua[0]);

          pc.vInv255U16(d.ua, d.ua);
          pc.vMulU16(d.ua, d.ua, s_ux);
          pc.vDiv255U16(d.ua);
          out.ua.initFrom(d.ua);
        } else {
          // Da' = Xa.(1 - Da) + Da.Ya
          dstFetch(d, n, PixelFlags.kUA, predicate);

          final s_ux = o.ux!.cloneAs(d.ua[0]);
          final s_uy = o.uy!.cloneAs(d.ua[0]);

          pc.vInv255U16(xa, d.ua);
          pc.vMulU16(xa, xa, s_ux);
          pc.vMulU16(d.ua, d.ua, s_uy);
          pc.vAddI16(d.ua, d.ua, xa);
          pc.vDiv255U16(d.ua);
          out.ua.initFrom(d.ua);
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - Xor
      // --------------------

      if (isXor) {
        // Da' = Xa.(1 - Da) + Da.Ya
        dstFetch(d, n, PixelFlags.kUA, predicate);

        final s_ux = o.ux!.cloneAs(d.ua[0]);
        final s_uy = o.uy!.cloneAs(d.ua[0]);

        pc.vMulU16(xa, d.ua, s_uy);
        pc.vInv255U16(d.ua, d.ua);
        pc.vMulU16(d.ua, d.ua, s_ux);
        pc.vAddI16(d.ua, d.ua, xa);
        pc.vDiv255U16(d.ua);
        out.ua.initFrom(d.ua);

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - A8 - Plus
      // ---------------------

      if (isPlus) {
        // Da' = Clamp(Da + Xa)
        dstFetch(d, n, PixelFlags.kPA, predicate);

        final s_px = o.px!.cloneAs(d.pa[0]);

        pc.vAddsU8(d.pa, d.pa, s_px);
        out.pa.initFrom(d.pa);

        satisfyPixels(pc, out, flags);
        return;
      }
    }

    final vm = VecArray();
    if (_mask.vm != null) vm.init([_mask.vm!]);
    vMaskProcA8Vec(
        out, n, flags, vm, PixelCoverageFlags.kRepeatedImmutable, predicate);
  }

  // VMask Proc - A8 (Scalar)
  // ------------------------

  void vMaskProcA8Gp(Pixel out, int flags, BaseReg? msk, int coverageFlags) {
    final hasMask = msk != null;

    final d = Pixel.named('d', PixelType.kA8);
    final s = Pixel.named('s', PixelType.kA8);

    final x = pc.newGp32('@x');
    final y = pc.newGp32('@y');

    // `Gp& da = d.sa` and `Gp& sa = s.sa` (assigned by the fetches).
    BaseReg da() => d.sa!;
    BaseReg sa() => s.sa!;

    out.setCount(1);

    // VMask - A8 - SrcCopy
    // --------------------

    if (isSrcCopy) {
      if (!hasMask) {
        // Da' = Sa
        srcFetch(out, 1, flags, pc.emptyPredicate());
      } else {
        // Da' = Sa.m + Da.(1 - m)
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.mul(sa(), sa(), msk);
        pc.invU8(msk, msk);
        pc.mul(da(), da(), msk);

        if ((coverageFlags & PixelCoverageFlags.kImmutable) != 0) {
          pc.invU8(msk, msk);
        }

        pc.add(da(), da(), sa());
        pc.div255U32(da(), da());

        out.sa = da();
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - SrcOver
    // --------------------

    if (isSrcOver) {
      if (!hasMask) {
        // Da' = Sa + Da.(1 - Sa)
        srcFetch(
            s, 1, PixelFlags.kSA | PixelFlags.kImmutable, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.invU8(x, sa());
        pc.mul(da(), da(), x);
        pc.div255U32(da(), da());
        pc.add(da(), da(), sa());
      } else {
        // Da' = Sa.m + Da.(1 - Sa.m)
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.mul(sa(), sa(), msk);
        pc.div255U32(sa(), sa());
        pc.invU8(x, sa());
        pc.mul(da(), da(), x);
        pc.div255U32(da(), da());
        pc.add(da(), da(), sa());
      }

      out.sa = da();
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - SrcIn
    // ------------------

    if (isSrcIn) {
      if (!hasMask) {
        // Da' = Sa.Da
        srcFetch(
            s, 1, PixelFlags.kSA | PixelFlags.kImmutable, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.mul(da(), da(), sa());
        pc.div255U32(da(), da());
      } else {
        // Da' = Da.(Sa.m) + Da.(1 - m)
        //     = Da.(Sa.m + 1 - m)
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.mul(sa(), sa(), msk);
        pc.div255U32(sa(), sa());
        pc.add(sa(), sa(), Imm(255));
        pc.sub(sa(), sa(), msk);
        pc.mul(da(), da(), sa());
        pc.div255U32(da(), da());
      }

      out.sa = da();
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - SrcOut
    // -------------------

    if (isSrcOut) {
      if (!hasMask) {
        // Da' = Sa.(1 - Da)
        srcFetch(
            s, 1, PixelFlags.kSA | PixelFlags.kImmutable, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.invU8(da(), da());
        pc.mul(da(), da(), sa());
        pc.div255U32(da(), da());
      } else {
        // Da' = Sa.m.(1 - Da) + Da.(1 - m)
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.mul(sa(), sa(), msk);
        pc.div255U32(sa(), sa());

        pc.invU8(x, da());
        pc.invU8(msk, msk);
        pc.mul(sa(), sa(), x);
        pc.mul(da(), da(), msk);

        if ((coverageFlags & PixelCoverageFlags.kImmutable) != 0) {
          pc.invU8(msk, msk);
        }

        pc.add(da(), da(), sa());
        pc.div255U32(da(), da());
      }

      out.sa = da();
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - DstOut
    // -------------------

    if (isDstOut) {
      if (!hasMask) {
        // Da' = Da.(1 - Sa)
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.invU8(sa(), sa());
        pc.mul(da(), da(), sa());
        pc.div255U32(da(), da());
      } else {
        // Da' = Da.(1 - Sa.m)
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.mul(sa(), sa(), msk);
        pc.div255U32(sa(), sa());
        pc.invU8(sa(), sa());
        pc.mul(da(), da(), sa());
        pc.div255U32(da(), da());
      }

      out.sa = da();
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - Xor
    // ----------------

    if (isXor) {
      if (!hasMask) {
        // Da' = Da.(1 - Sa) + Sa.(1 - Da)
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.invU8(y, sa());
        pc.invU8(x, da());

        pc.mul(da(), da(), y);
        pc.mul(sa(), sa(), x);
        pc.add(da(), da(), sa());
        pc.div255U32(da(), da());
      } else {
        // Da' = Da.(1 - Sa.m) + Sa.m.(1 - Da)
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.mul(sa(), sa(), msk);
        pc.div255U32(sa(), sa());

        pc.invU8(y, sa());
        pc.invU8(x, da());

        pc.mul(da(), da(), y);
        pc.mul(sa(), sa(), x);
        pc.add(da(), da(), sa());
        pc.div255U32(da(), da());
      }

      out.sa = da();
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - Plus
    // -----------------

    if (isPlus) {
      // Da' = Clamp(Da + Sa)
      // Da' = Clamp(Da + Sa.m)
      if (hasMask) {
        srcFetch(s, 1, PixelFlags.kSA, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());

        pc.mul(sa(), sa(), msk);
        pc.div255U32(sa(), sa());
      } else {
        srcFetch(
            s, 1, PixelFlags.kSA | PixelFlags.kImmutable, pc.emptyPredicate());
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
      }

      pc.addsU8(da(), da(), sa());

      out.sa = da();
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - Invert
    // -------------------

    if (isAlphaInv) {
      // Da' = 1 - Da
      // Da' = Da.(1 - m) + (1 - Da).m
      if (hasMask) {
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
        pc.invU8(x, msk);
        pc.mul(x, x, da());
        pc.invU8(da(), da());
        pc.mul(da(), da(), msk);
        pc.add(da(), da(), x);
        pc.div255U32(da(), da());
      } else {
        dstFetch(d, 1, PixelFlags.kSA, pc.emptyPredicate());
        pc.invU8(da(), da());
      }

      out.sa = da();
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - Invalid
    // --------------------

    throw StateError('not reached');
  }

  // VMask - Proc - A8 (Vec)
  // -----------------------

  void vMaskProcA8Vec(Pixel out, PixelCount n, int flags, VecArray vm_,
      int coverageFlags, PixelPredicate predicate) {
    final vw = pc.vecWidthOfPixels(DataWidth.k16, n);
    final fullN = pc.vecCountOf_(DataWidth.k16, n);

    final vm = vm_.cloneAs(vw);
    final hasMask = !vm.isEmpty;

    final d = Pixel.named('d', PixelType.kA8);
    final s = Pixel.named('s', PixelType.kA8);

    final da = d.ua;
    final sa = s.ua;

    final xv = VecArray();
    final yv = VecArray();
    pc.newVecArray(xv, fullN, vw, 'x');
    pc.newVecArray(yv, fullN, vw, 'y');

    out.setCount(n);

    // VMask - A8 - SrcCopy
    // --------------------

    if (isSrcCopy) {
      if (!hasMask) {
        // Da' = Sa
        srcFetch(out, n, flags, predicate);
      } else {
        if (pc.isArm64) {
          srcFetch(s, n, PixelFlags.kPA | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kPA, predicate);

          final vs = s.pa;
          final vd = d.pa;
          final vn = VecArray();

          mulU8Widen(pc, xv, vs, vm, n);
          this.vMaskProcRgba32InvertMask(vn, vm, coverageFlags);

          maddU8Widen(pc, xv, vd, vn, n);
          this.vMaskProcRgba32InvertDone(vn, vm, coverageFlags);

          combineDiv255AndOutA8(pc, out, flags, xv);
        } else {
          // Da' = Sa.m + Da.(1 - m)
          srcFetch(s, n, PixelFlags.kUA, predicate);
          dstFetch(d, n, PixelFlags.kUA, predicate);

          pc.vMulU16(sa, sa, vm);
          pc.vInv255U16(vm, vm);
          pc.vMulU16(da, da, vm);

          if ((coverageFlags & PixelCoverageFlags.kImmutable) != 0) {
            pc.vInv255U16(vm, vm);
          }

          pc.vAddI16(da, da, sa);
          pc.vDiv255U16(da);

          out.ua.initFrom(da);
        }
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - SrcOver
    // --------------------

    if (isSrcOver) {
      if (pc.isArm64) {
        if (!hasMask) {
          srcFetch(
              s,
              n,
              PixelFlags.kPA | PixelFlags.kPI | PixelFlags.kImmutable,
              predicate);
          dstFetch(d, n, PixelFlags.kPA, predicate);

          mulU8Widen(pc, xv, d.pa, s.pi, n);
          div255Pack(pc, d.pa, xv);
          pc.vAddU8(d.pa, d.pa, s.pa);
          out.pa.initFrom(d.pa);
        } else {
          final zv = VecArray();
          pc.newVecArray(zv, fullN, vw, 'z');

          srcFetch(s, n, PixelFlags.kPA | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kPA, predicate);

          final xvHalf = xv.half();
          final yvHalf = yv.half();

          mulU8Widen(pc, xv, s.pa, vm, n);
          div255Pack(pc, xvHalf, xv);

          pc.vNotU32(yvHalf, xvHalf);

          mulU8Widen(pc, zv, d.pa, yvHalf, n);
          div255Pack(pc, d.pa, zv);

          pc.vAddU8(d.pa, d.pa, xvHalf);
          out.pa.initFrom(d.pa);
        }
      } else {
        if (!hasMask) {
          // Da' = Sa + Da.(1 - Sa)
          srcFetch(s, n, PixelFlags.kUA | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kUA, predicate);

          pc.vInv255U16(xv, sa);
          pc.vMulU16(da, da, xv);
          pc.vDiv255U16(da);
          pc.vAddI16(da, da, sa);
          out.ua.initFrom(da);
        } else {
          // Da' = Sa.m + Da.(1 - Sa.m)
          srcFetch(s, n, PixelFlags.kUA, predicate);
          dstFetch(d, n, PixelFlags.kUA, predicate);

          pc.vMulU16(sa, sa, vm);
          pc.vDiv255U16(sa);
          pc.vInv255U16(xv, sa);
          pc.vMulU16(da, da, xv);
          pc.vDiv255U16(da);
          pc.vAddI16(da, da, sa);
          out.ua.initFrom(da);
        }
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - SrcIn
    // ------------------

    if (isSrcIn) {
      if (!hasMask) {
        // Da' = Sa.Da
        srcFetch(s, n, PixelFlags.kUA | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vMulU16(da, da, sa);
        pc.vDiv255U16(da);
      } else {
        // Da' = Da.(Sa.m) + Da.(1 - m)
        //     = Da.(Sa.m + 1 - m)
        srcFetch(s, n, PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vMulU16(sa, sa, vm);
        pc.vDiv255U16(sa);
        pc.vAddI16(
            sa, sa, pc.simdConstSimilarTo(ct.p_00FF00FF00FF00FF, Bcst.kNA, sa));
        pc.vSubI16(sa, sa, vm);
        pc.vMulU16(da, da, sa);
        pc.vDiv255U16(da);
      }

      out.ua.initFrom(da);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - SrcOut
    // -------------------

    if (isSrcOut) {
      if (!hasMask) {
        // Da' = Sa.(1 - Da)
        srcFetch(s, n, PixelFlags.kUA | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vInv255U16(da, da);
        pc.vMulU16(da, da, sa);
        pc.vDiv255U16(da);
      } else {
        // Da' = Sa.m.(1 - Da) + Da.(1 - m)
        srcFetch(s, n, PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vMulU16(sa, sa, vm);
        pc.vDiv255U16(sa);

        pc.vInv255U16(xv, da);
        pc.vInv255U16(vm, vm);
        pc.vMulU16(sa, sa, xv);
        pc.vMulU16(da, da, vm);

        if ((coverageFlags & PixelCoverageFlags.kImmutable) != 0) {
          pc.vInv255U16(vm, vm);
        }

        pc.vAddI16(da, da, sa);
        pc.vDiv255U16(da);
      }

      out.ua.initFrom(da);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - DstOut
    // -------------------

    if (isDstOut) {
      if (!hasMask) {
        // Da' = Da.(1 - Sa)
        srcFetch(s, n, PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vInv255U16(sa, sa);
        pc.vMulU16(da, da, sa);
        pc.vDiv255U16(da);
      } else {
        // Da' = Da.(1 - Sa.m)
        srcFetch(s, n, PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vMulU16(sa, sa, vm);
        pc.vDiv255U16(sa);
        pc.vInv255U16(sa, sa);
        pc.vMulU16(da, da, sa);
        pc.vDiv255U16(da);
      }

      out.ua.initFrom(da);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - Xor
    // ----------------

    if (isXor) {
      if (!hasMask) {
        // Da' = Da.(1 - Sa) + Sa.(1 - Da)
        srcFetch(s, n, PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vInv255U16(yv, sa);
        pc.vInv255U16(xv, da);

        pc.vMulU16(da, da, yv);
        pc.vMulU16(sa, sa, xv);
        pc.vAddI16(da, da, sa);
        pc.vDiv255U16(da);
      } else {
        // Da' = Da.(1 - Sa.m) + Sa.m.(1 - Da)
        srcFetch(s, n, PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vMulU16(sa, sa, vm);
        pc.vDiv255U16(sa);

        pc.vInv255U16(yv, sa);
        pc.vInv255U16(xv, da);

        pc.vMulU16(da, da, yv);
        pc.vMulU16(sa, sa, xv);
        pc.vAddI16(da, da, sa);
        pc.vDiv255U16(da);
      }

      out.ua.initFrom(da);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - Plus
    // -----------------

    if (isPlus) {
      if (!hasMask) {
        // Da' = Clamp(Da + Sa)
        srcFetch(s, n, PixelFlags.kPA | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kPA, predicate);

        pc.vAddsU8(d.pa, d.pa, s.pa);
        out.pa.initFrom(d.pa);
      } else {
        // Da' = Clamp(Da + Sa.m)
        srcFetch(s, n, PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        pc.vMulU16(s.ua, s.ua, vm);
        pc.vDiv255U16(s.ua);
        pc.vAddsU8(d.ua, d.ua, s.ua);
        out.ua.initFrom(d.ua);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - Invert
    // -------------------

    if (isAlphaInv) {
      if (!hasMask) {
        // Da' = 1 - Da
        dstFetch(d, n, PixelFlags.kUA, predicate);
        pc.vInv255U16(da, da);
      } else {
        // Da' = Da.(1 - m) + (1 - Da).m
        dstFetch(d, n, PixelFlags.kUA, predicate);
        pc.vInv255U16(xv, vm);
        pc.vMulU16(xv, xv, da);
        pc.vInv255U16(da, da);
        pc.vMulU16(da, da, vm);
        pc.vAddI16(da, da, xv);
        pc.vDiv255U16(da);
      }

      out.ua.initFrom(da);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMask - A8 - Invalid
    // --------------------

    throw StateError('not reached');
  }
}

/// `CompOpLoopStrategy`.
enum _CompOpLoopStrategy {
  kLoop1,
  kLoopNTail4,
  kLoopNTailN,
}
