// Port of blend2d/raster/rastercontext_p.h and rastercontext.cpp - the
// raster rendering context (`BLRasterContextImpl`), synchronous rendering
// mode.
//
// The asynchronous rendering mode (`BLContextCreateInfo.threadCount` > 0:
// render command queues, jobs, batches and worker isolates) is in
// rastercontext_async.dart and the files it refers to (see
// doc/design_multithread.md). The context uses the JIT pipelines when the
// host supports them and `BL_CONTEXT_CREATE_FLAG_DISABLE_JIT` is not set,
// otherwise the static (reference) pipeline runtime.
//
// Upstream passes `DispatchInfo` (signature + alpha) and `DispatchStyle`
// (fetch data) by value down the render call; the port passes them as
// `signature`, `alpha` and `fetchData` arguments. The `BL_CONTEXT_RESOLVE_*`
// macros are `_resolve*()` functions that store the resolved dispatch info
// in [BLRasterContextImpl] fields (synchronous rendering never re-enters a
// render call).

import 'dart:async' show Completer;
import 'dart:typed_data';

import '../core/api.dart' show blMakeError, blSizeMax, BLTextEncoding;
import '../core/compop.dart';
import '../core/compopinfo.dart';
import '../core/context.dart';
import '../core/font.dart';
import '../core/format.dart';
import '../core/geometry.dart';
import '../core/glyphbuffer.dart';
import '../core/glyphrun.dart';
import '../core/gradient.dart';
import '../core/image.dart';
import '../core/matrix.dart';
import '../core/object.dart';
import '../core/path.dart';
import '../core/pattern.dart';
import '../core/result.dart';
import '../core/rgba.dart';
import '../core/runtime.dart' show BLRuntimeContext;
import '../core/var.dart';
import '../geometry/commons.dart' show intersectBox;
import '../pipeline/pipedefs.dart';
import '../pipeline/jit/jit.dart' show PipeDynamicRuntime;
import '../pipeline/piperuntime.dart';
import '../pipeline/reference/fixedpiperuntime.dart';
import '../pixelops/scalar.dart';
import '../support/math.dart';
import '../support/nativearena.dart';
import '../support/nativememory.dart';
import '../threading/atomic.dart';
import 'edgestorage.dart';
import 'mtfetchdata.dart';
import 'mtlayout.dart';
import 'rasterdefs.dart';
import 'rastercontextops.dart';
import 'rendercommand.dart';
import 'rendercommandprocsync.dart' as cmd_proc_sync;
import 'renderfetchdata.dart';
import 'rendertargetinfo.dart';
import 'statedata.dart';
import 'styledata.dart';
import 'renderjob.dart';
import 'workdata.dart';
import 'workermanager.dart';
import 'workerproc.dart';
import 'native/nativebands.dart' show NativeBandCode, NativeBandPhase;
import '../threading/thread.dart' show BLThreadFunc;
import '../threading/threadpool.dart' show blThreadPoolGlobal;
import '../threading/nativethread.dart' show BLNativeThreadBackend;
import 'workersynchronization.dart';
import '../threading/uniqueidgenerator.dart';

part 'rastercontext_async.dart';

// bl::RasterEngine - ContextImpl - Tables
// =======================================

RenderFetchDataSolid _solidData(int prgb64) =>
    RenderFetchDataSolid()..pipelineData.solid.prgb64 = prgb64;

/// `solid_override_fill_u8[]` indexed by [CompOpSolidId].
final List<RenderFetchDataSolid> _solidOverrideFillU8 = <RenderFetchDataSolid>[
  _solidData(0x00000000), // kNotModified.
  _solidData(0x00000000), // kTransparent.
  _solidData(0xFF000000), // kOpaqueBlack.
  _solidData(0xFFFFFFFF), // kOpaqueWhite.
  _solidData(0x00000000), // kAlwaysNop.
];

/// `solid_override_fill_u16[]` indexed by [CompOpSolidId].
final List<RenderFetchDataSolid> _solidOverrideFillU16 = <RenderFetchDataSolid>[
  _solidData(0x0000000000000000), // kNotModified.
  _solidData(0x0000000000000000), // kTransparent.
  _solidData(-0x0001000000000000), // kOpaqueBlack (0xFFFF000000000000).
  _solidData(-1), // kOpaqueWhite (0xFFFFFFFFFFFFFFFF).
  _solidData(0x0000000000000000), // kAlwaysNop.
];

final Uint32List _noLutData = Uint32List(0);

// bl::RasterEngine - ContextImpl - Internals - Uncategorized Yet
// ==============================================================

int _formatFromRgba32(int rgba32) => rgba32 == 0x00000000
    ? FormatExt.kZERO32
    : rgba32 >= 0xFF000000
        ? FormatExt.kFRGB32
        : FormatExt.kPRGB32;

/// Unsigned 64-bit comparison `a <= b`.
bool _u64LessEqual(int a, int b) =>
    (a ^ 0x8000000000000000) <= (b ^ 0x8000000000000000);

/// `Traits::max_value<uint64_t>()`.
const int _kU64Max = -1;

int _minI(int a, int b) => a < b ? a : b;
int _maxI(int a, int b) => a > b ? a : b;
double _minD(double a, double b) => b < a ? b : a;
double _maxD(double a, double b) => a < b ? b : a;

// bl::RasterEngine - ContextImpl
// ==============================

/// `BLRasterContextImpl` - raster rendering context implementation (software
/// accelerated).
final class BLRasterContextImpl extends BLContextImpl {
  /// Context flags, see [ContextFlags].
  int contextFlags = ContextFlags.kNoFlagsSet;

  /// Rendering mode, see [RenderingMode].
  int renderingMode = RenderingMode.kSync;

  /// Whether worker_mgr has been initialized.
  bool workerMgrInitialized = false;

  /// Worker manager (asynchronous rendering).
  WorkerManager? workerMgr;

  /// The Dart state of the user thread as worker 0 (asynchronous rendering).
  WorkerContext? _worker0;

  /// Shared fill state (asynchronous rendering, the address in the batch
  /// arena).
  int sharedFillState = 0;

  /// Shared stroke state (asynchronous rendering).
  int sharedStrokeState = 0;

  /// The explicit fetch data of the current render call to finalize
  /// (`finalize_explicit_op<kAsync>()`).
  RenderFetchData? _explicitFetchData;

  /// The last pipeline signature resolved to a JIT function address (and
  /// the address).
  int _lastJitSignature = -1;
  int _lastJitAddress = 0;

  /// Precision information.
  RenderTargetInfo renderTargetInfo = RenderTargetInfo.empty;

  /// Work data used by synchronous rendering that also holds part of the
  /// current state.
  late final WorkData syncWorkData = WorkData(this);

  /// Pipeline lookup cache (always used before attempting to use
  /// [pipeProvider]).
  final PipeLookupCache pipeLookupCache = PipeLookupCache();

  /// Composition operator simplification that matches the destination
  /// format and current `comp_op` (`comp_op_simplify_info`: the record set
  /// and the index of the first record).
  Uint32List compOpSimplifyRecords = Uint32List(0);
  int compOpSimplifyIndex = 0;

  /// Solid format table used to select the best pixel format for solid
  /// fills.
  final Uint8List solidFormatTable =
      Uint8List(BLRasterContextSolidFormatId.kCount);

  /// Table that can be used to override a fill/stroke color by one from
  /// SolidId (after a simplification).
  List<RenderFetchDataSolid> solidOverrideFillTable = _solidOverrideFillU8;

  /// Solid fill override table indexed by [CompOpSolidId].
  final List<RenderFetchDataHeader?> solidFetchDataOverrideTable =
      List<RenderFetchDataHeader?>.filled(CompOpSolidId.kAlwaysNop + 1, null);

  /// The current state of the rendering context, the `BLContextState` part
  /// is public.
  final RasterContextState internalState;

  /// Link to the previous saved state that will be restored by
  /// `BLContext::restore()`.
  SavedState? savedState;

  /// Object pool used to allocate `RenderFetchData`.
  final List<RenderFetchData> _fetchDataPool = <RenderFetchData>[];

  /// Object pool used to allocate `SavedState`.
  final List<SavedState> _savedStatePool = <SavedState>[];

  /// Pipeline runtime (either global or isolated, depending on
  /// create-options).
  final PipeProvider pipeProvider = PipeProvider();

  /// Context origin ID used in `data0` member of `BLContextCookie`.
  final int contextOriginId =
      BLUniqueIdGenerator.generateId(BLUniqueIdDomain.kContext);

  /// Used to generate unique IDs of this context.
  int stateIdCounter = 0;

  /// The number of states that can be saved by `BLContext::save()` call.
  int savedStateLimit = 0;

  /// Destination image.
  final BLImage dstImage = BLImage.view(BLObjectDetail());

  /// Destination image data.
  final BLImageData dstData = BLImageData();

  /// Minimum safe coordinate for integral transformation (scaled by 256.0
  /// or 65536.0).
  double fpMinSafeCoordD = 0.0;

  /// Maximum safe coordinate for integral transformation (scaled by 256.0
  /// or 65536.0).
  double fpMaxSafeCoordD = 0.0;

  /// Pointers to essential transformations that can be applied to styles.
  late final List<BLMatrix2D> transformPtrs = <BLMatrix2D>[
    internalState.finalTransform,
    internalState.metaTransform,
    identityTransform,
  ];

  // Scratch data of render calls (upstream keeps them on the stack).
  final DispatchData _dispatchData = DispatchData();
  final RenderFetchData _syncFetchData = RenderFetchData();
  final RenderFetchDataSolid _explicitSolid = RenderFetchDataSolid();
  final RenderCommandFillBoxMaskA _boxMaskPayload = RenderCommandFillBoxMaskA();

  /// The resolved dispatch info and style of the current render call
  /// (`DispatchInfo di` and `DispatchStyle ds`).
  int _diSignature = 0;
  int _diAlpha = 0;
  RenderFetchDataHeader? _dsFetchData;

  /// The flags of the resolved operation (`resolved.flags`).
  int _resolvedFlags = 0;

  /// The result of a render call that bails out (`bail_result`, see
  /// `_resolveOp()`).
  BLResult _bailOut = BLResultCode.kSuccess;

  BLRasterContextImpl._(BLContextVirt virtIn, this.internalState)
      : super(virtIn, internalState) {
    // Initializes BLRasterContext2DImpl.
    contextType = BLContextType.kRaster;
  }

  factory BLRasterContextImpl(BLContextVirt virtIn) =>
      BLRasterContextImpl._(virtIn, RasterContextState());

  // Memory Management
  // -----------------

  /// `alloc_fetch_data()`.
  RenderFetchData allocFetchData() => _fetchDataPool.isNotEmpty
      ? _fetchDataPool.removeLast()
      : RenderFetchData();

  /// `free_fetch_data()`.
  void freeFetchData(RenderFetchData fetchData) {
    fetchData.style.d.initNull();
    _fetchDataPool.add(fetchData);
  }

  /// `alloc_saved_state()`.
  SavedState allocSavedState() =>
      _savedStatePool.isNotEmpty ? _savedStatePool.removeLast() : SavedState();

  /// `free_saved_state()`.
  void freeSavedState(SavedState state) {
    state.prevState = null;
    _savedStatePool.add(state);
  }

  // Context Accessors
  // -----------------

  bool get isSync => renderingMode == RenderingMode.kSync;
  int get format => dstData.format;
  double get fpScaleD => renderTargetInfo.fpScaleD;
  double get fullAlphaD => renderTargetInfo.fullAlphaD;
  int get bandCount => syncWorkData.bandCount;
  int get bandHeight => syncWorkData.bandHeight;
  int get commandQuantizationShiftAA => syncWorkData.commandQuantizationShiftAA;
  int get commandQuantizationShiftFp => syncWorkData.commandQuantizationShiftFp;

  // State Accessors
  // ---------------

  int get clipMode => syncWorkData.clipMode;
  int get compOp => internalState.compOp;
  int get fillRule => internalState.fillRule;
  BLContextHints get hints => internalState.hints;
  BLStrokeOptions get strokeOptions => internalState.strokeOptions;
  BLApproximationOptions get approximationOptions =>
      internalState.approximationOptions;
  int get globalAlphaI => internalState.globalAlphaI;
  double get globalAlphaD => internalState.globalAlpha;
  StyleData getStyle(int index) => internalState.style[index];
  BLMatrix2D get metaTransform => internalState.metaTransform;
  int get metaTransformType => internalState.metaTransformType;
  BLMatrix2D get metaTransformFixed => internalState.metaTransformFixed;
  int get metaTransformFixedType => internalState.metaTransformFixedType;
  BLMatrix2D get userTransform => internalState.userTransform;
  BLMatrix2D get finalTransform => internalState.finalTransform;
  int get finalTransformType => internalState.finalTransformType;
  BLMatrix2D get finalTransformFixed => internalState.finalTransformFixed;
  int get finalTransformFixedType => internalState.finalTransformFixedType;
  BLPointI get translationI => internalState.translationI;
  void setTranslationI(int x, int y) => internalState.translationI.reset(x, y);
  BLBoxI get metaClipBoxI => internalState.metaClipBoxI;
  BLBoxI get finalClipBoxI => internalState.finalClipBoxI;
  BLBox get finalClipBoxD => internalState.finalClipBoxD;
  BLBoxI get finalClipBoxFixedI => syncWorkData.edgeBuilder.clipBoxI;
  BLBox get finalClipBoxFixedD => syncWorkData.edgeBuilder.clipBoxD;
  void setFinalClipBoxFixedD(BLBox clipBox) =>
      syncWorkData.edgeBuilder.setClipBox(clipBox);

  /// `comp_op_simplify_info[format]`.
  CompOpSimplifyInfo compOpSimplifyInfoOf(int fmt) =>
      CompOpSimplifyInfo(compOpSimplifyRecords[compOpSimplifyIndex + fmt]);

  // Error Accumulation
  // ------------------

  BLResult accumulateError(BLResult error) =>
      syncWorkData.accumulateError(error);
}

// bl::RasterEngine - ContextImpl - Internals - DirectStateAccessor
// ================================================================

/// `DirectStateAccessor`.
final class DirectStateAccessor implements StateAccessor {
  final BLRasterContextImpl ctxImpl;

  DirectStateAccessor(this.ctxImpl);

  BLBox get finalClipBoxD => ctxImpl.finalClipBoxD;
  BLBox get finalClipBoxFixedD => ctxImpl.finalClipBoxFixedD;

  @override
  BLStrokeOptions get strokeOptions => ctxImpl.strokeOptions;

  @override
  BLApproximationOptions get approximationOptions =>
      ctxImpl.approximationOptions;

  @override
  int get metaTransformFixedType => ctxImpl.metaTransformFixedType;

  @override
  int get finalTransformFixedType => ctxImpl.finalTransformFixedType;

  @override
  BLMatrix2D userTransform() {
    final BLMatrix2D t = ctxImpl.userTransform;
    return BLMatrix2D(t.m00, t.m01, t.m10, t.m11, 0.0, 0.0);
  }

  @override
  BLMatrix2D finalTransformFixed(BLPoint originFixed) {
    final BLMatrix2D t = ctxImpl.finalTransformFixed;
    return BLMatrix2D(t.m00, t.m01, t.m10, t.m11, originFixed.x, originFixed.y);
  }

  @override
  BLMatrix2D metaTransformFixed(BLPoint originFixed) {
    final BLMatrix2D t = ctxImpl.metaTransformFixed;
    return BLMatrix2D(t.m00, t.m01, t.m10, t.m11, originFixed.x, originFixed.y);
  }
}

// bl::RasterEngine - ContextImpl - Internals - Core State
// =======================================================

void _onBeforeConfigChange(BLRasterContextImpl ctxImpl) {
  if ((ctxImpl.contextFlags & ContextFlags.kWeakStateConfig) != 0) {
    final SavedState state = ctxImpl.savedState!;
    ContextInternal.assignApproximationOptions(
        state.approximationOptions, ctxImpl.approximationOptions);
  }
}

void _onAfterFlattenToleranceChanged(BLRasterContextImpl ctxImpl) {
  ctxImpl.internalState.toleranceFixedD =
      ctxImpl.approximationOptions.flattenTolerance *
          ctxImpl.renderTargetInfo.fpScaleD;
  ctxImpl.syncWorkData.edgeBuilder.setFlattenToleranceSq(
      Math.square(ctxImpl.internalState.toleranceFixedD));
}

void _onAfterOffsetParameterChanged(BLRasterContextImpl ctxImpl) {}

void _onAfterCompOpChanged(BLRasterContextImpl ctxImpl) {
  final simplify = compOpSimplifyInfoArrayOf(ctxImpl.compOp, ctxImpl.format);
  ctxImpl.compOpSimplifyRecords = simplify.records;
  ctxImpl.compOpSimplifyIndex = simplify.index;
}

// bl::RasterEngine - ContextImpl - Internals - Style State
// ========================================================

void _initStyleToDefault(BLRasterContextImpl ctxImpl, int slot) {
  ctxImpl.internalState.styleType[slot] = BLObjectType.kRgba32;

  final StyleData style = ctxImpl.internalState.style[slot];
  style.reset();
  style.solid.initHeader(
      0, ctxImpl.solidFormatTable[BLRasterContextSolidFormatId.kFrgb]);
  style.solid.pipelineData.solid.prgb64 = ctxImpl
      .solidOverrideFillTable[CompOpSolidId.kOpaqueBlack]
      .pipelineData
      .solid
      .prgb64;
  style.solid.originalRgba32 = 0xFF000000;
  style.makeFetchDataImplicit();
}

/// `static_cast<RenderFetchData*>(fetch_data)->release(ctx_impl)`.
///
/// NOTE: Upstream can call this with a style that holds the implicit solid
/// fetch data: `set_style()` with a non-solid style, `save()`, then a solid
/// `set_style()` on the same slot copies the non-solid style to the saved
/// state and clears `kFetchData*` of the current state; `detach()` (or
/// `restore()`) then restores the saved flags with `kFetch*` set and calls
/// `release()` on the solid data. That only decrements its zero reference
/// count (`uint32_t`, no destroy call), which the port emulates; the
/// non-solid fetch data of the saved state is never released (a leak
/// upstream, harmless in Dart).
void _releaseFetchData(
    BLRasterContextImpl ctxImpl, RenderFetchDataHeader fetchData) {
  if (fetchData is RenderFetchData) {
    fetchData.release(ctxImpl);
  } else {
    fetchData.refCount = (fetchData.refCount - 1) & 0xFFFFFFFF;
  }
}

void _destroyValidStyle(BLRasterContextImpl ctxImpl, StyleData style) {
  _releaseFetchData(ctxImpl, style.fetchData);
}

void _onBeforeStyleChange(
    BLRasterContextImpl ctxImpl, int slot, StyleData style, int contextFlags) {
  if ((contextFlags & (ContextFlags.kFetchDataBase << slot)) != 0) {
    if ((contextFlags & (ContextFlags.kWeakStateBaseStyle << slot)) == 0) {
      _releaseFetchData(ctxImpl, style.fetchData);
      return;
    }
  } else {
    assert((contextFlags & (ContextFlags.kWeakStateBaseStyle << slot)) != 0);
  }

  assert(ctxImpl.savedState != null);
  ctxImpl.savedState!.style[slot].copyFrom(style);
}

// bl::RasterEngine - ContextImpl - Internals - Fetch Data Initialization
// ======================================================================

// Recycle means that the FetchData was allocated by the rendering context
// 'set_style()' function and it's pooled.
// ignore: unused_element
void _recycleFetchDataImage(
    BLRasterContextImpl ctxImpl, RenderFetchData fetchData) {
  ImageInternal.releaseInstance(fetchData.style);
  ctxImpl.freeFetchData(fetchData);
}

void _recycleFetchDataPattern(
    BLRasterContextImpl ctxImpl, RenderFetchData fetchData) {
  PatternInternal.releaseInstance(fetchData.style);
  ctxImpl.freeFetchData(fetchData);
}

void _recycleFetchDataGradient(
    BLRasterContextImpl ctxImpl, RenderFetchData fetchData) {
  GradientInternal.releaseInstance(fetchData.style);
  ctxImpl.freeFetchData(fetchData);
}

// Destroy is used exclusively by the multi-threaded rendering context
// implementation. This FetchData was allocated during a render call dispatch
// in which a Style has been passed explicitly to the call. This kind of
// FetchData is one-shot: only one reference to it exists.
void _destroyFetchDataImage(
    BLRasterContextImpl ctxImpl, RenderFetchData fetchData) {
  ImageInternal.releaseInstance(fetchData.style);
}

void _destroyFetchDataGradient(
    BLRasterContextImpl ctxImpl, RenderFetchData fetchData) {
  GradientInternal.releaseInstance(fetchData.style);
}

// Creating FetchData
// ------------------
//
// There are in general two ways FetchData can be created:
//
//   - using 'BLContext::set_style()'
//   - passing Style explicitly to the frontend function suffixed by 'Ext'
//   - passing an Image to a 'blit_image' frontend function
//
// When FetchData is created by set_style() it will become part of the
// rendering context State, which means that such FetchData can be saved,
// restored, reused, etc... The rendering context uses a reference count to
// keep track of such FetchData and must maintain additional properties to
// make get_style() working.
//
// On the other hand, when FetchData is created from an explicitly passed
// style / image to a render call, it's only used once and doesn't need
// anything to be able to get that style in the future, which means that it's
// much easier to manage.
//
// Applier is used with init_non_solid_fetch_data function to unify both
// concepts and to share code.

abstract class _NonSolidFetchApplier {
  bool get isExplicit;
  void initStyleType(BLRasterContextImpl ctxImpl, int styleType);
  void initComputedTransform(
      BLRasterContextImpl ctxImpl, BLMatrix2D transform, int transformType);
  void markAsNop();
  bool finalize(BLRasterContextImpl ctxImpl);
}

/// `NonSolidFetchStateApplier`.
final class _NonSolidFetchStateApplier implements _NonSolidFetchApplier {
  final int _contextFlags;
  int _styleFlags = ContextFlags.kFetchDataBase;
  final int _slot;

  _NonSolidFetchStateApplier(this._contextFlags, this._slot);

  @override
  bool get isExplicit => false;

  @override
  void initStyleType(BLRasterContextImpl ctxImpl, int styleType) {
    ctxImpl.internalState.styleType[_slot] = styleType;
  }

  @override
  void initComputedTransform(
      BLRasterContextImpl ctxImpl, BLMatrix2D transform, int transformType) {
    if (transformType >= BLTransformType.kInvalid) markAsNop();
    ctxImpl.internalState.style[_slot].adjustedTransform.resetTo(transform);
  }

  @override
  void markAsNop() {
    _styleFlags |= ContextFlags.kNoBaseStyle;
  }

  @override
  bool finalize(BLRasterContextImpl ctxImpl) {
    ctxImpl.contextFlags = _contextFlags | (_styleFlags << _slot);
    return true;
  }
}

/// `NonSolidFetchExplicitApplier`.
final class _NonSolidFetchExplicitApplier implements _NonSolidFetchApplier {
  const _NonSolidFetchExplicitApplier();

  @override
  bool get isExplicit => true;

  @override
  void initStyleType(BLRasterContextImpl ctxImpl, int styleType) {}

  @override
  void initComputedTransform(
      BLRasterContextImpl ctxImpl, BLMatrix2D transform, int transformType) {}

  @override
  void markAsNop() {}

  @override
  bool finalize(BLRasterContextImpl ctxImpl) => true;
}

/// `init_non_solid_fetch_data()`.
bool _initNonSolidFetchData(
    BLRasterContextImpl ctxImpl,
    RenderFetchData fetchData,
    BLObjectCore style,
    int styleType,
    int transformMode,
    _NonSolidFetchApplier applier) {
  BLMatrix2D transform = ctxImpl.transformPtrs[transformMode];
  final int transformType = ctxImpl.internalState.transformTypes(transformMode);
  final BLMatrix2D transformStorage = BLMatrix2D();

  applier.initStyleType(ctxImpl, styleType);
  int pendingBit = 0;

  switch (styleType) {
    case BLObjectType.kPattern:
      final BLPatternPrivateImpl patternImpl = PatternInternal.getImpl(style);
      final BLImage image = patternImpl.image;

      if (applier.isExplicit) {
        // Reinitialize this style to use the image instead of the pattern if
        // this is an explicit operation. The reason is that we don't need
        // the BLPattern data once the FetchData is initialized, so if the
        // user reinitializes the pattern for multiple calls we would save one
        // memory allocation each time the pattern is reinitialized.
        fetchData.initStyleObject(image);
        fetchData.initDestroyFunc(_destroyFetchDataImage);
      } else {
        fetchData.initDestroyFunc(_recycleFetchDataPattern);
      }

      // NOTE: The area comes from pattern, it means that it's the pattern's
      // responsibility to make sure that it's valid.
      final BLRectI area = patternImpl.area.copy();

      if (area.w == 0 || area.h == 0) {
        applier.markAsNop();
        if (applier.isExplicit) return false;
      }

      final int styleTransformType = PatternInternal.getTransformType(style);
      if (styleTransformType != BLTransformType.kIdentity) {
        multiply(transformStorage, patternImpl.transform, transform);
        transform = transformStorage;
      }
      applier.initComputedTransform(ctxImpl, transform, transformType);

      final int quality = ctxImpl.hints.patternQuality;
      final int extendMode = PatternInternal.getExtendMode(style);
      final BLImagePrivateImpl imageImpl = ImageInternal.getImpl(image);

      fetchData.extraFormat = imageImpl.format;
      fetchData.initImageSource(imageImpl, area);

      fetchData.signature.value = FetchUtils.initPatternAffine(
              fetchData.pipelineData.pattern,
              extendMode,
              quality,
              imageImpl.depth ~/ 8,
              transform)
          .value;

    case BLObjectType.kGradient:
      final BLGradientPrivateImpl gradientImpl =
          GradientInternal.getImpl(style);

      fetchData.initStyleObject(style);
      if (applier.isExplicit) {
        fetchData.initDestroyFunc(_destroyFetchDataGradient);
      } else {
        fetchData.initDestroyFunc(_recycleFetchDataGradient);
      }

      final int styleTransformType = GradientInternal.getTransformType(style);
      if (styleTransformType != BLTransformType.kIdentity) {
        multiply(transformStorage, gradientImpl.transform, transform);
        transform = transformStorage;
      }
      applier.initComputedTransform(ctxImpl, transform, transformType);

      final BLGradientInfo gradientInfo =
          GradientInternal.ensureInfo(gradientImpl);
      fetchData.extraFormat = gradientInfo.format;

      if (gradientInfo.isEmpty) {
        applier.markAsNop();
        if (applier.isExplicit) return false;
      } else if (gradientInfo.solid != 0) {
        // Using last color according to the SVG specification.
        final int rgba32 = PixelOpsScalar.cvtPrgb32_8888FromArgb32_8888(
            RgbaInternal.rgba32FromRgba64(
                gradientImpl.stops[gradientImpl.size - 1].rgba.value));
        fetchData.pipelineData.solid.prgb32 = rgba32;
      } else {
        final int type = GradientInternal.getGradientType(style);
        int quality = ctxImpl.hints.gradientQuality;
        final int extendMode = GradientInternal.getExtendMode(style);

        // Do not dither gradients when rendering into A8 targets.
        if (ctxImpl.syncWorkData.ctxData.dst.format == BLFormat.kA8) {
          quality = BLGradientQuality.kNearest;
        }

        Uint32List lutData = _noLutData;
        final int lutSize =
            gradientInfo.lutSize(quality >= BLGradientQuality.kDither);

        final BLGradientLUT? lut = quality >= BLGradientQuality.kDither
            ? gradientImpl.lut64
            : gradientImpl.lut32;
        if (lut != null) lutData = lut.data;

        // We have to store the quality somewhere as if this FetchData would
        // be lazily materialized we have to cache the desired quality and the
        // size of the LUT calculated (to avoid going over GradientInfo
        // again).
        fetchData.extraCustom0 = quality;
        pendingBit = Signature.fromPendingFlag(lut == null ? 1 : 0).value;

        fetchData.signature.value = FetchUtils.initGradient(
                fetchData.pipelineData.gradient,
                type,
                extendMode,
                quality,
                gradientImpl.values,
                lutData,
                lutSize,
                transform)
            .value;
        fetchData.pipelineData.gradient.lut.owner = lut;
      }

    default:
      // The caller must ensure that this is not a solid case and the style
      // type is valid.
      throw StateError('not reached');
  }

  if (fetchData.signature.hasPendingFlag) {
    applier.markAsNop();
    if (applier.isExplicit) return false;
  }

  fetchData.signature.value |= pendingBit;
  return applier.finalize(ctxImpl);
}

// bl::RasterEngine - ContextImpl - Frontend - Fill & Stroke Style
// ===============================================================

int _restrictedIndexFromSlot(int slot) =>
    _minI(slot & 0xFFFFFFFF, BLContextStyleSlot.kMaxValue + 1);

BLResult _getStyleImpl(BLRasterContextImpl ctxImpl, int slot, bool transformed,
    BLObjectCore varOut) {
  if (slot < 0 || slot > BLContextStyleSlot.kMaxValue) {
    blVarAssignNull(varOut);
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final int styleType = ctxImpl.internalState.styleType[slot];
  final StyleData style = ctxImpl.internalState.style[slot];

  if (styleType <= BLObjectType.kNull) {
    if (styleType == BLObjectType.kRgba32) {
      return blVarAssignRgba32(varOut, style.solid.originalRgba32);
    }

    if (styleType == BLObjectType.kRgba64) {
      return blVarAssignRgba64(varOut, style.solid.originalRgba64);
    }

    if (styleType == BLObjectType.kRgba) {
      return blVarAssignRgba(varOut, style.solid.originalRgba);
    }

    return blVarAssignNull(varOut);
  }

  final RenderFetchData fetchData = style.getRenderFetchData();
  blVarAssignWeak(varOut, fetchData.style);

  if (!transformed) return BLResultCode.kSuccess;

  switch (styleType) {
    case BLObjectType.kPattern:
      return BLPattern.view(varOut.d).setTransform(style.adjustedTransform);

    case BLObjectType.kGradient:
      return BLGradient.view(varOut.d).setTransform(style.adjustedTransform);

    default:
      return blMakeError(BLResultCode.kErrorInvalidState);
  }
}

BLResult _disableStyleImpl(BLRasterContextImpl ctxImpl, int slot) {
  final int contextFlags = ctxImpl.contextFlags;
  final int styleFlags =
      (ContextFlags.kWeakStateBaseStyle | ContextFlags.kFetchDataBase) <<
          _restrictedIndexFromSlot(slot);

  if ((contextFlags & styleFlags) != 0) {
    if (slot < 0 || slot > BLContextStyleSlot.kMaxValue) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    _onBeforeStyleChange(
        ctxImpl, slot, ctxImpl.internalState.style[slot], contextFlags);
  }

  ctxImpl.contextFlags =
      (contextFlags & ~styleFlags) | (ContextFlags.kNoBaseStyle << slot);
  ctxImpl.internalState.styleType[slot] = BLObjectType.kNull;
  return BLResultCode.kSuccess;
}

BLResult _setStyleRgba32Impl(
    BLRasterContextImpl ctxImpl, int slot, int rgba32) {
  final int contextFlags = ctxImpl.contextFlags;
  final int styleFlags =
      (ContextFlags.kWeakStateBaseStyle | ContextFlags.kFetchDataBase) <<
          _restrictedIndexFromSlot(slot);

  if ((contextFlags & styleFlags) != 0) {
    if (slot < 0 || slot > BLContextStyleSlot.kMaxValue) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    _onBeforeStyleChange(
        ctxImpl, slot, ctxImpl.internalState.style[slot], contextFlags);
  }

  final StyleData style = ctxImpl.internalState.style[slot];
  style.solid.originalRgba32 = rgba32;

  final int premultiplied =
      PixelOpsScalar.cvtPrgb32_8888FromArgb32_8888(rgba32);
  final int format = _formatFromRgba32(rgba32);

  ctxImpl.contextFlags =
      contextFlags & ~(styleFlags | (ContextFlags.kNoBaseStyle << slot));
  ctxImpl.internalState.styleType[slot] = BLObjectType.kRgba32;

  style.solid.initHeader(0, format);
  style.solid.pipelineData.solid.prgb32 = premultiplied;
  style.makeFetchDataImplicit();

  return BLResultCode.kSuccess;
}

BLResult _setStyleRgba64Impl(
    BLRasterContextImpl ctxImpl, int slot, int rgba64) {
  final int contextFlags = ctxImpl.contextFlags;
  final int styleFlags =
      (ContextFlags.kWeakStateBaseStyle | ContextFlags.kFetchDataBase) <<
          _restrictedIndexFromSlot(slot);

  if ((contextFlags & styleFlags) != 0) {
    if (slot < 0 || slot > BLContextStyleSlot.kMaxValue) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    _onBeforeStyleChange(
        ctxImpl, slot, ctxImpl.internalState.style[slot], contextFlags);
  }

  final StyleData style = ctxImpl.internalState.style[slot];
  style.solid.originalRgba64 = rgba64;

  final int rgba32 = RgbaInternal.rgba32FromRgba64(rgba64);
  final int premultiplied =
      PixelOpsScalar.cvtPrgb32_8888FromArgb32_8888(rgba32);
  final int format = _formatFromRgba32(rgba32);

  ctxImpl.contextFlags =
      contextFlags & ~(styleFlags | (ContextFlags.kNoBaseStyle << slot));
  ctxImpl.internalState.styleType[slot] = BLObjectType.kRgba64;

  style.solid.initHeader(0, format);
  style.solid.pipelineData.solid.prgb32 = premultiplied;
  style.makeFetchDataImplicit();

  return BLResultCode.kSuccess;
}

/// `bl_clamp(float, 0.0f, 1.0f)` (`bl_min(bl_max(x, lo), hi)`).
double _clampUnit(double x) => _minD(_maxD(x, 0.0), 1.0);

BLResult _setStyleRgbaImpl(BLRasterContextImpl ctxImpl, int slot, BLRgba rgba) {
  final int contextFlags = ctxImpl.contextFlags;
  final int styleFlags =
      (ContextFlags.kWeakStateBaseStyle | ContextFlags.kFetchDataBase) <<
          _restrictedIndexFromSlot(slot);

  final BLRgba norm = BLRgba(_clampUnit(rgba.r), _clampUnit(rgba.g),
      _clampUnit(rgba.b), _clampUnit(rgba.a));
  if (!RgbaInternal.isValid(rgba)) return _disableStyleImpl(ctxImpl, slot);

  if ((contextFlags & styleFlags) != 0) {
    if (slot < 0 || slot > BLContextStyleSlot.kMaxValue) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    _onBeforeStyleChange(
        ctxImpl, slot, ctxImpl.internalState.style[slot], contextFlags);
  }

  final StyleData style = ctxImpl.internalState.style[slot];
  style.solid.originalRgba.resetRgba(norm);

  // Premultiply and convert to RGBA32.
  final double aScale = Math.f32(norm.a * 255.0);
  final int r = Math.roundToInt(Math.f32(norm.r * aScale));
  final int g = Math.roundToInt(Math.f32(norm.g * aScale));
  final int b = Math.roundToInt(Math.f32(norm.b * aScale));
  final int a = Math.roundToInt(aScale);
  final int premultiplied = BLRgba32.fromComponents(r, g, b, a).value;
  final int format = _formatFromRgba32(premultiplied);

  ctxImpl.contextFlags =
      contextFlags & ~(styleFlags | (ContextFlags.kNoBaseStyle << slot));
  ctxImpl.internalState.styleType[slot] = BLObjectType.kRgba;

  style.solid.initHeader(0, format);
  style.solid.pipelineData.solid.prgb32 = premultiplied;
  style.makeFetchDataImplicit();

  return BLResultCode.kSuccess;
}

/// `BLRgba` stored in an object detail (`style->_d.rgba`).
BLRgba _detailRgba(BLObjectDetail d) =>
    BLRgba(d.f32(0), d.f32(1), d.f32(2), d.f32(3));

BLResult _setStyleImpl(BLRasterContextImpl ctxImpl, int slot,
    BLObjectCore style, int transformMode) {
  final int styleType = style.d.type;

  if (styleType <= BLObjectType.kNull) {
    if (styleType == BLObjectType.kRgba32) {
      return _setStyleRgba32Impl(ctxImpl, slot, style.d.u32[0]);
    }

    if (styleType == BLObjectType.kRgba64) {
      return _setStyleRgba64Impl(ctxImpl, slot, style.d.u64(0));
    }

    if (styleType == BLObjectType.kRgba) {
      return _setStyleRgbaImpl(ctxImpl, slot, _detailRgba(style.d));
    }

    return _disableStyleImpl(ctxImpl, slot);
  }

  if (slot < 0 ||
      slot > BLContextStyleSlot.kMaxValue ||
      styleType > BLObjectType.kMaxStyle) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  int contextFlags = ctxImpl.contextFlags;
  final int styleFlags =
      (ContextFlags.kFetchDataBase | ContextFlags.kWeakStateBaseStyle) << slot;
  final StyleData styleState = ctxImpl.internalState.style[slot];

  final RenderFetchData fetchData = ctxImpl.allocFetchData();

  if ((contextFlags & styleFlags) != 0) {
    _onBeforeStyleChange(ctxImpl, slot, styleState, contextFlags);
  }

  fetchData.initHeader(1);
  fetchData.initStyleObject(style);
  ObjectInternal.retainInstance(style);

  styleState.fetchData = fetchData;
  contextFlags &= ~(styleFlags | (ContextFlags.kNoBaseStyle << slot));

  final _NonSolidFetchStateApplier applier =
      _NonSolidFetchStateApplier(contextFlags, slot);
  _initNonSolidFetchData(
      ctxImpl, fetchData, style, styleType, transformMode, applier);

  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Internals - Stroke State
// =========================================================

void _onBeforeStrokeChange(BLRasterContextImpl ctxImpl) {
  if ((ctxImpl.contextFlags & ContextFlags.kWeakStateStrokeOptions) != 0) {
    final SavedState state = ctxImpl.savedState!;
    state.strokeOptions.assign(ctxImpl.strokeOptions);
  }
}

void _onBeforeStrokeChangeAndDestroyDashArray(BLRasterContextImpl ctxImpl) {
  if ((ctxImpl.contextFlags & ContextFlags.kWeakStateStrokeOptions) != 0) {
    final SavedState state = ctxImpl.savedState!;
    state.strokeOptions.assign(ctxImpl.strokeOptions);
  }
}

// bl::RasterEngine - ContextImpl - Internals - Transform State
// ============================================================

/// `Matrix2x2`.
final Float64List _before2x2 = Float64List(4);

// Called before `user_transform` is changed.
//
// This function is responsible for saving the current user_transform in case
// that the `ContextFlags::kWeakStateUserTransform` flag is set, which means
// that the user_transform must be saved before any modification.
void _onBeforeUserTransformChange(
    BLRasterContextImpl ctxImpl, Float64List before2x2) {
  before2x2[0] = ctxImpl.finalTransform.m00;
  before2x2[1] = ctxImpl.finalTransform.m01;
  before2x2[2] = ctxImpl.finalTransform.m10;
  before2x2[3] = ctxImpl.finalTransform.m11;

  if ((ctxImpl.contextFlags & ContextFlags.kWeakStateUserTransform) != 0) {
    // Weak MetaTransform state must be set together with weak UserTransform.
    assert((ctxImpl.contextFlags & ContextFlags.kWeakStateMetaTransform) != 0);

    final SavedState state = ctxImpl.savedState!;
    state.altTransform.resetTo(ctxImpl.finalTransform);
    state.userTransform.resetTo(ctxImpl.userTransform);
  }
}

void _updateFinalTransform(BLRasterContextImpl ctxImpl) {
  multiply(ctxImpl.internalState.finalTransform, ctxImpl.userTransform,
      ctxImpl.metaTransform);
}

void _updateMetaTransformFixed(BLRasterContextImpl ctxImpl) {
  ctxImpl.internalState.metaTransformFixed.resetTo(ctxImpl.metaTransform);
  ctxImpl.internalState.metaTransformFixed
      .postScale(ctxImpl.renderTargetInfo.fpScaleD);
}

void _updateFinalTransformFixed(BLRasterContextImpl ctxImpl) {
  ctxImpl.internalState.finalTransformFixed.resetTo(ctxImpl.finalTransform);
  ctxImpl.internalState.finalTransformFixed
      .postScale(ctxImpl.renderTargetInfo.fpScaleD);
}

// Called after `user_transform` has been modified.
//
// Responsible for updating `final_transform` and other matrix information.
void _onAfterUserTransformChanged(
    BLRasterContextImpl ctxImpl, Float64List before2x2) {
  int contextFlags = ctxImpl.contextFlags;

  contextFlags &= ~(ContextFlags.kNoUserTransform |
      ContextFlags.kInfoIntegralTranslation |
      ContextFlags.kWeakStateUserTransform);

  _updateFinalTransform(ctxImpl);
  _updateFinalTransformFixed(ctxImpl);

  final BLMatrix2D ft = ctxImpl.finalTransformFixed;
  final int finalTransformType = ctxImpl.finalTransform.type();

  ctxImpl.internalState.finalTransformType = finalTransformType;
  ctxImpl.internalState.finalTransformFixedType =
      _maxI(finalTransformType, BLTransformType.kScale);

  if (finalTransformType <= BLTransformType.kTranslate) {
    // No scaling - input coordinates have pixel granularity. Check if the
    // translation has pixel granularity as well and setup the
    // `translation_i` data for that case.
    if (ft.m20 >= ctxImpl.fpMinSafeCoordD &&
        ft.m20 <= ctxImpl.fpMaxSafeCoordD &&
        ft.m21 >= ctxImpl.fpMinSafeCoordD &&
        ft.m21 <= ctxImpl.fpMaxSafeCoordD) {
      // We need 64-bit ints here as we are already scaled. We also need a
      // `floor` function as we have to handle negative translations which
      // cannot be truncated (the default conversion).
      final int tx64 = Math.floorToInt64(ft.m20);
      final int ty64 = Math.floorToInt64(ft.m21);

      // Pixel to pixel translation is only possible when both fixed points
      // `tx64` and `ty64` have all zeros in their fraction parts.
      if (((tx64 | ty64) & ctxImpl.renderTargetInfo.fpMaskI) == 0) {
        final int tx = (tx64 >> ctxImpl.renderTargetInfo.fpShiftI).toSigned(32);
        final int ty = (ty64 >> ctxImpl.renderTargetInfo.fpShiftI).toSigned(32);

        ctxImpl.setTranslationI(tx, ty);
        contextFlags |= ContextFlags.kInfoIntegralTranslation;
      }
    }
  }

  // Shared states are not invalidated when the transformation is just
  // translated.
  final bool invalidateSharedState =
      before2x2[0] != ctxImpl.finalTransform.m00 ||
          before2x2[1] != ctxImpl.finalTransform.m01 ||
          before2x2[2] != ctxImpl.finalTransform.m10 ||
          before2x2[3] != ctxImpl.finalTransform.m11;

  // Mark NoUserTransform in case that the transformation matrix is invalid.
  if (finalTransformType >= BLTransformType.kInvalid) {
    contextFlags |= ContextFlags.kNoUserTransform;
  }

  // Clear shared state flags if the shared state has been invalidated by the
  // transformation.
  if (invalidateSharedState) {
    contextFlags &=
        ~(ContextFlags.kSharedStateFill | ContextFlags.kSharedStateStrokeExt);
  }

  ctxImpl.contextFlags = contextFlags;
}

// bl::RasterEngine - ContextImpl - Internals - Clip State
// =======================================================

void _onBeforeClipBoxChange(BLRasterContextImpl ctxImpl) {
  if ((ctxImpl.contextFlags & ContextFlags.kWeakStateClip) != 0) {
    final SavedState state = ctxImpl.savedState!;
    state.finalClipBoxD.resetTo(ctxImpl.finalClipBoxD);
  }
}

void _resetClippingToMetaClipBox(BLRasterContextImpl ctxImpl) {
  final BLBoxI meta = ctxImpl.metaClipBoxI;
  ctxImpl.internalState.finalClipBoxI.reset(meta.x0, meta.y0, meta.x1, meta.y1);
  ctxImpl.internalState.finalClipBoxD.reset(meta.x0.toDouble(),
      meta.y0.toDouble(), meta.x1.toDouble(), meta.y1.toDouble());
  ctxImpl.setFinalClipBoxFixedD(
      ctxImpl.finalClipBoxD.mulScalar(ctxImpl.renderTargetInfo.fpScaleD));
}

void _restoreClippingFromState(
    BLRasterContextImpl ctxImpl, SavedState savedState) {
  // TODO: [Rendering Context] Path-based clipping.
  ctxImpl.internalState.finalClipBoxD.resetTo(savedState.finalClipBoxD);
  ctxImpl.internalState.finalClipBoxI.reset(
      Math.truncToInt(ctxImpl.finalClipBoxD.x0),
      Math.truncToInt(ctxImpl.finalClipBoxD.y0),
      Math.ceilToInt(ctxImpl.finalClipBoxD.x1),
      Math.ceilToInt(ctxImpl.finalClipBoxD.y1));

  final double fpScale = ctxImpl.renderTargetInfo.fpScaleD;
  ctxImpl.setFinalClipBoxFixedD(BLBox(
      ctxImpl.finalClipBoxD.x0 * fpScale,
      ctxImpl.finalClipBoxD.y0 * fpScale,
      ctxImpl.finalClipBoxD.x1 * fpScale,
      ctxImpl.finalClipBoxD.y1 * fpScale));
}

// bl::RasterEngine - ContextImpl - Internals - Clip Utilities
// ===========================================================

/// `translateAndClipRectToFillI()` (the 64-bit code path - Dart integers
/// don't overflow at 32 bits).
bool _translateAndClipRectToFillI(
    BLRasterContextImpl ctxImpl, BLRectI srcRect, BLBoxI dstBoxOut) {
  final int rx = srcRect.x;
  final int ry = srcRect.y;
  final int rw = srcRect.w;
  final int rh = srcRect.h;

  int x0 = rx + ctxImpl.translationI.x;
  int y0 = ry + ctxImpl.translationI.y;
  int x1 = rw + x0;
  int y1 = rh + y0;

  x0 = _maxI(x0, ctxImpl.finalClipBoxI.x0);
  y0 = _maxI(y0, ctxImpl.finalClipBoxI.y0);
  x1 = _minI(x1, ctxImpl.finalClipBoxI.x1);
  y1 = _minI(y1, ctxImpl.finalClipBoxI.y1);

  // Clipped out or invalid rect.
  if ((x0 >= x1) | (y0 >= y1)) return false;

  dstBoxOut.reset(x0, y0, x1, y1);
  return true;
}

/// `translate_and_clip_rect_to_blit_i()` (the 64-bit code path). Returns
/// the result in [_blitResult].
bool _translateAndClipRectToBlitI(BLRasterContextImpl ctxImpl, BLPointI origin,
    BLRectI? area, BLSizeI sz, BLBoxI dstBoxOut, BLPointI srcOffsetOut) {
  int sizeW = sz.w;
  int sizeH = sz.h;
  srcOffsetOut.reset();

  if (area != null) {
    final int maxW = (sizeW - area.x) & 0xFFFFFFFF;
    final int maxH = (sizeH - area.y) & 0xFFFFFFFF;

    if ((maxW > (sizeW & 0xFFFFFFFF)) |
        ((area.w & 0xFFFFFFFF) > maxW) |
        (maxH > (sizeH & 0xFFFFFFFF)) |
        ((area.h & 0xFFFFFFFF) > maxH)) {
      _blitResult = blMakeError(BLResultCode.kErrorInvalidValue);
      return false;
    }

    srcOffsetOut.reset(area.x, area.y);
    sizeW = area.w;
    sizeH = area.h;
  }

  _blitResult = BLResultCode.kSuccess;

  final int dx = origin.x + ctxImpl.translationI.x;
  final int dy = origin.y + ctxImpl.translationI.y;

  int x0 = dx;
  int y0 = dy;
  int x1 = x0 + (sizeW & 0xFFFFFFFF);
  int y1 = y0 + (sizeH & 0xFFFFFFFF);

  x0 = _maxI(x0, ctxImpl.finalClipBoxI.x0);
  y0 = _maxI(y0, ctxImpl.finalClipBoxI.y0);
  x1 = _minI(x1, ctxImpl.finalClipBoxI.x1);
  y1 = _minI(y1, ctxImpl.finalClipBoxI.y1);

  // Clipped out.
  if ((x0 >= x1) | (y0 >= y1)) return false;

  dstBoxOut.reset(x0, y0, x1, y1);
  srcOffsetOut.x += (x0 - dx).toSigned(32);
  srcOffsetOut.y += (y0 - dy).toSigned(32);
  return true;
}

/// `BLResult* result_out` of [_translateAndClipRectToBlitI].
BLResult _blitResult = BLResultCode.kSuccess;

// bl::RasterEngine - ContextImpl - Internals - Render Call - Fetch And Dispatch Data
// ==================================================================================

// Slow path - if the pipeline is not in cache there is also a chance that
// FetchData has not been setup yet. In that case it would have PendingFlag
// set to 1, which would indicate the pending setup.
BLResult _ensureFetchAndDispatchDataSlow(BLRasterContextImpl ctxImpl,
    int signature, RenderFetchDataHeader fetchData, DispatchData out) {
  if ((signature & Signature.kMaskPendingFlag) != 0) {
    final BLResult r = computePendingFetchData(fetchData as RenderFetchData);
    if (r != BLResultCode.kSuccess) return r;

    signature &= ~Signature.kMaskPendingFlag & 0xFFFFFFFF;
    final PipeLookupIndexMatch m =
        cacheLookup(ctxImpl.pipeLookupCache, signature);

    if (m.matched) {
      out.assign(ctxImpl.pipeLookupCache.dispatchData(m.index));
      return BLResultCode.kSuccess;
    }
  }

  return ctxImpl.pipeProvider.get(signature, out, ctxImpl.pipeLookupCache);
}

// Fast path - if the signature is in the cache, which means that we have the
// dispatch data and that FetchData doesn't need initialization (it's either
// SOLID or it has been already initialized in case that it was used multiple
// times or this render call is a blit).
BLResult _ensureFetchAndDispatchData(BLRasterContextImpl ctxImpl, int signature,
    RenderFetchDataHeader fetchData, DispatchData out) {
  final PipeLookupIndexMatch m =
      cacheLookup(ctxImpl.pipeLookupCache, signature);

  // Likely if there is not a lot of diverse render commands.
  if (m.matched) {
    out.assign(ctxImpl.pipeLookupCache.dispatchData(m.index));
    return BLResultCode.kSuccess;
  }

  return _ensureFetchAndDispatchDataSlow(ctxImpl, signature, fetchData, out);
}

// bl::RasterEngine - ContextImpl - Internals - Render Call - Resolve
// ==================================================================
//
// These functions are intended to be used by the entry function (frontend).
// The purpose is to calculate the optimal pipeline signature and to perform
// the necessary initialization of the render command. Sync mode is pretty
// trivial as nothing survives the call, so nothing really needs any
// accounting.

const int _kNoOperationShift = 2; // `bit_shift_of(kNoOperation)`.

/// `resolve_clear_op<kSync>()` + `BL_CONTEXT_RESOLVE_CLEAR_OP()` - returns
/// true if the render call should proceed (the dispatch info is stored in
/// the context).
bool _resolveClearOp(BLRasterContextImpl ctxImpl, int nopFlags) {
  final CompOpSimplifyInfo simplifyInfo =
      compOpSimplifyInfo(CompOpExt.kSrcCopy, ctxImpl.format, FormatExt.kPRGB32);
  final int solidId = simplifyInfo.solidId;

  final int combinedFlags = ctxImpl.contextFlags | solidId;
  final int resolvedFlags = _resolveGenericFlags(
      ctxImpl, combinedFlags & (nopFlags | ContextFlags.kMTFullOrExhausted));

  // Bail if the resolved operation is NOP.
  if (resolvedFlags >= ContextFlags.kNoOperation) return false;

  ctxImpl._diSignature = simplifyInfo.signatureBits;
  ctxImpl._diAlpha = ctxImpl.renderTargetInfo.fullAlphaI;
  ctxImpl._dsFetchData = ctxImpl.solidOverrideFillTable[resolvedFlags];
  return true;
}

/// `resolve_implicit_style_op<kSync>()` +
/// `BL_CONTEXT_RESOLVE_IMPLICIT_STYLE_OP()`.
bool _resolveImplicitStyleOp(
    BLRasterContextImpl ctxImpl, int nopFlags, int slot, bool bail) {
  RenderFetchDataHeader fetchData = ctxImpl.internalState.style[slot].fetchData;

  final CompOpSimplifyInfo simplifyInfo =
      ctxImpl.compOpSimplifyInfoOf(fetchData.extraFormat);
  final int solidId = simplifyInfo.solidId;

  final int bailFlag = (bail ? 1 : 0) << _kNoOperationShift;
  final int resolvedFlags = _resolveGenericFlags(
      ctxImpl,
      (ctxImpl.contextFlags | solidId | bailFlag) &
          (nopFlags | ContextFlags.kMTFullOrExhausted));

  if (resolvedFlags >= ContextFlags.kNoOperation) return false;

  final RenderFetchDataHeader? overriddenFetchData =
      ctxImpl.solidFetchDataOverrideTable[resolvedFlags];

  if (resolvedFlags != ContextFlags.kNoFlagsSet) {
    fetchData = overriddenFetchData!;
  }

  ctxImpl._diSignature = simplifyInfo.signatureBits | fetchData.signature.value;
  ctxImpl._diAlpha = ctxImpl.internalState.styleAlphaI[slot];
  ctxImpl._dsFetchData = fetchData;
  return true;
}

/// `resolve_explicit_solid_op<kSync>()` +
/// `BL_CONTEXT_RESOLVE_EXPLICIT_SOLID_OP()`.
bool _resolveExplicitSolidOp(BLRasterContextImpl ctxImpl, int nopFlags,
    int slot, int rgba32, bool bail) {
  final RenderFetchDataSolid solid = ctxImpl._explicitSolid;

  final int fmt = _formatFromRgba32(rgba32);
  final CompOpSimplifyInfo simplifyInfo = ctxImpl.compOpSimplifyInfoOf(fmt);
  final int solidId = simplifyInfo.solidId;

  final int bailFlag = (bail ? 1 : 0) << _kNoOperationShift;
  final int resolvedFlagsIn = (ctxImpl.contextFlags | solidId | bailFlag) &
      (nopFlags | ContextFlags.kMTFullOrExhausted);

  solid.signature.reset();
  solid.pipelineData.solid.prgb32 =
      PixelOpsScalar.cvtPrgb32_8888FromArgb32_8888(rgba32);
  solid.pipelineData.solid.reserved32 = 0;

  final int resolvedFlags = _resolveGenericFlags(ctxImpl, resolvedFlagsIn);
  if (resolvedFlags >= ContextFlags.kNoOperation) return false;

  ctxImpl._diSignature = simplifyInfo.signatureBits;
  ctxImpl._diAlpha = ctxImpl.internalState.styleAlphaI[slot];
  ctxImpl._dsFetchData = solid;
  return true;
}

/// The return value of [_resolveExplicitStyleOp] when the render call should
/// proceed.
const int _kProceed = -1;

/// `resolve_explicit_style_op<kSync>()` +
/// `BL_CONTEXT_RESOLVE_EXPLICIT_STYLE_OP()` - returns [_kProceed] if the
/// render call should proceed, otherwise the result to return.
int _resolveExplicitStyleOp(BLRasterContextImpl ctxImpl, int nopFlags, int slot,
    BLObjectCore style, bool bail, BLResult bailResult) {
  final RenderFetchData fetchData;
  if (ctxImpl.isSync) {
    fetchData = ctxImpl._syncFetchData;
  } else {
    if ((ctxImpl.contextFlags & ContextFlags.kMTFullOrExhausted) != 0) {
      _handleQueuesFullOrPoolsExhaustedOrThrow(ctxImpl);
    }
    // `RenderFetchDataStorage<kAsync>`.
    fetchData = ctxImpl.workerMgr!.fetchDataPoolCurrent;
  }

  int format = FormatExt.kNone;
  final int styleType = style.d.type;
  fetchData.initHeader(0);

  int code = BLResultCode.kSuccess;
  int signature = 0;
  int resolvedFlags = ContextFlags.kNoOperation;

  if (styleType <= BLObjectType.kNull) {
    int rgba32;

    if (styleType == BLObjectType.kRgba32) {
      rgba32 = style.d.u32[0];
    } else if (styleType == BLObjectType.kRgba64) {
      rgba32 = RgbaInternal.rgba32FromRgba64(style.d.u64(0));
    } else if (styleType == BLObjectType.kRgba) {
      rgba32 = _detailRgba(style.d).toRgba32().value;
    } else {
      return bailResult;
    }

    format = _formatFromRgba32(rgba32);
    fetchData.pipelineData.solid.prgb32 =
        PixelOpsScalar.cvtPrgb32_8888FromArgb32_8888(rgba32);
  } else {
    if (styleType > BLObjectType.kMaxStyle) {
      code = BLResultCode.kErrorInvalidValue;
    } else {
      if (!_initNonSolidFetchData(
          ctxImpl,
          fetchData,
          style,
          styleType,
          BLContextStyleTransformMode.kUser,
          const _NonSolidFetchExplicitApplier())) {
        return bailResult;
      }
      format = fetchData.extraFormat;
    }
  }

  if (code == BLResultCode.kSuccess) {
    final CompOpSimplifyInfo simplifyInfo =
        ctxImpl.compOpSimplifyInfoOf(format);
    final int solidId = simplifyInfo.solidId;
    final int bailFlag = (bail ? 1 : 0) << _kNoOperationShift;

    resolvedFlags = (ctxImpl.contextFlags | solidId | bailFlag) & nopFlags;
    signature = simplifyInfo.signatureBits;
  }

  if (resolvedFlags >= ContextFlags.kNoOperation) {
    return code != BLResultCode.kSuccess ? code : bailResult;
  }

  RenderFetchDataHeader ds = fetchData;
  if (resolvedFlags != ContextFlags.kNoFlagsSet) {
    ds = ctxImpl.solidFetchDataOverrideTable[resolvedFlags]!;
  }

  ctxImpl._diSignature = signature | ds.signature.value;
  ctxImpl._diAlpha = ctxImpl.internalState.styleAlphaI[slot];
  ctxImpl._dsFetchData = ds;
  if (!ctxImpl.isSync) ctxImpl._explicitFetchData = fetchData;
  return _kProceed;
}

/// `resolve_blit_op<kSync>()` + `BL_CONTEXT_RESOLVE_BLIT_OP()` - the fetch
/// data is [BLRasterContextImpl._syncFetchData], `resolved.flags` is stored
/// in [BLRasterContextImpl._resolvedFlags].
bool _resolveBlitOp(
    BLRasterContextImpl ctxImpl, int nopFlags, int format, bool bail) {
  final CompOpSimplifyInfo simplifyInfo = ctxImpl.compOpSimplifyInfoOf(format);
  final int solidId = simplifyInfo.solidId;

  final int bailFlag = (bail ? 1 : 0) << _kNoOperationShift;
  final int resolvedFlags = _resolveGenericFlags(
      ctxImpl,
      (ctxImpl.contextFlags | solidId | bailFlag) &
          (nopFlags | ContextFlags.kMTFullOrExhausted));

  if (resolvedFlags >= ContextFlags.kNoOperation) return false;

  ctxImpl._resolvedFlags = resolvedFlags;
  ctxImpl._diSignature = simplifyInfo.signatureBits;
  ctxImpl._diAlpha = ctxImpl.globalAlphaI;
  return true;
}

// Prepare means to prepare an already resolved and initialized render call.
// We don't have to worry about memory allocations here, just to setup the
// render call object in the way it can be consumed by all the layers below.

void _prepareOverriddenFetch(BLRasterContextImpl ctxImpl, int solidId) {
  ctxImpl._dsFetchData = ctxImpl.solidFetchDataOverrideTable[solidId];
}

void _prepareNonSolidFetch(
    BLRasterContextImpl ctxImpl, RenderFetchDataHeader fetchData) {
  ctxImpl._diSignature |= fetchData.signature.value;
  ctxImpl._dsFetchData = fetchData;
}

// bl::RasterEngine - ContextImpl - Frontend - Flush
// =================================================

BLResult _flushImpl(BLRasterContextImpl ctxImpl, int flags) {
  // Nothing to flush if the rendering context is synchronous.
  if (ctxImpl.isSync) return BLResultCode.kSuccess;

  if ((flags & BLContextFlushFlags.kSync) != 0) {
    final BLResult r = _flushRenderBatch(ctxImpl);
    if (r != BLResultCode.kSuccess) return r;
  }

  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Properties
// ======================================================

BLResult _getPropertyImpl(
    BLObjectImpl impl, String name, BLObjectCore valueOut) {
  final BLRasterContextImpl ctxImpl = impl as BLRasterContextImpl;

  if (name == 'thread_count') {
    final int value = ctxImpl.isSync ? 0 : ctxImpl.workerMgr!.threadCount + 1;
    return blVarAssignUInt64(valueOut, value);
  }

  if (name == 'accumulated_error_flags') {
    final int value = ctxImpl.syncWorkData.accumulatedErrorFlags;
    return blVarAssignUInt64(valueOut, value);
  }

  return blObjectImplGetProperty(ctxImpl, name, valueOut);
}

BLResult _setPropertyImpl(BLObjectImpl impl, String name, BLObjectCore value) =>
    blObjectImplSetProperty(impl, name, value);

// bl::RasterEngine - ContextImpl - Save & Restore
// ===============================================

// Returns how many states have to be restored to match the `state_id`. It
// would return zero if there is no state that matches `state_id`.
int _getNumStatesToRestore(SavedState? savedState, int stateId) {
  int n = 1;
  do {
    final int savedId = savedState!.stateId;
    if (_u64LessEqual(savedId, stateId)) return savedId == stateId ? n : 0;
    n++;
    savedState = savedState.prevState;
  } while (savedState != null);

  return 0;
}

// "CoreState" consists of states that are always saved and restored to make
// the restoration simpler. All states saved/restored by CoreState should be
// cheap to copy.
void _saveCoreState(BLRasterContextImpl ctxImpl, SavedState state) {
  state.hints.resetTo(ctxImpl.hints);
  state.compOp = ctxImpl.compOp;
  state.fillRule = ctxImpl.fillRule;
  state.styleType[0] = ctxImpl.internalState.styleType[0];
  state.styleType[1] = ctxImpl.internalState.styleType[1];

  state.clipMode = ctxImpl.clipMode;
  state.prevContextFlags = ctxImpl.contextFlags & ~ContextFlags.kPreservedFlags;

  state.transformTypesPacked = ctxImpl.internalState.transformTypesPacked;
  state.globalAlphaI = ctxImpl.globalAlphaI;
  state.styleAlphaI[0] = ctxImpl.internalState.styleAlphaI[0];
  state.styleAlphaI[1] = ctxImpl.internalState.styleAlphaI[1];

  state.globalAlpha = ctxImpl.globalAlphaD;
  state.styleAlpha[0] = ctxImpl.internalState.styleAlpha[0];
  state.styleAlpha[1] = ctxImpl.internalState.styleAlpha[1];

  state.translationI.resetTo(ctxImpl.translationI);
}

void _restoreCoreState(BLRasterContextImpl ctxImpl, SavedState state) {
  ctxImpl.internalState.hints.resetTo(state.hints);
  ctxImpl.internalState.compOp = state.compOp;
  ctxImpl.internalState.fillRule = state.fillRule;
  ctxImpl.internalState.styleType[0] = state.styleType[0];
  ctxImpl.internalState.styleType[1] = state.styleType[1];
  ctxImpl.syncWorkData.clipMode = state.clipMode;
  ctxImpl.contextFlags = state.prevContextFlags;

  ctxImpl.internalState.transformTypesPacked = state.transformTypesPacked;
  ctxImpl.internalState.globalAlphaI = state.globalAlphaI;
  ctxImpl.internalState.styleAlphaI[0] = state.styleAlphaI[0];
  ctxImpl.internalState.styleAlphaI[1] = state.styleAlphaI[1];

  ctxImpl.internalState.globalAlpha = state.globalAlpha;
  ctxImpl.internalState.styleAlpha[0] = state.styleAlpha[0];
  ctxImpl.internalState.styleAlpha[1] = state.styleAlpha[1];

  ctxImpl.internalState.translationI.resetTo(state.translationI);

  _onAfterCompOpChanged(ctxImpl);
}

void _discardStates(BLRasterContextImpl ctxImpl, SavedState? topState) {
  SavedState? savedState = ctxImpl.savedState;
  if (identical(savedState, topState)) return;

  // NOTE: No need to handle parts of states that don't use dynamically
  // allocated memory.
  int contextFlags = ctxImpl.contextFlags;
  do {
    if ((contextFlags &
            (ContextFlags.kFetchDataFill | ContextFlags.kWeakStateFillStyle)) ==
        ContextFlags.kFetchDataFill) {
      const int kSlot = BLContextStyleSlot.kFill;
      if (savedState!.style[kSlot].hasFetchData) {
        final RenderFetchData fetchData =
            savedState.style[kSlot].getRenderFetchData();
        fetchData.release(ctxImpl);
      }
    }

    if ((contextFlags &
            (ContextFlags.kFetchDataStroke |
                ContextFlags.kWeakStateStrokeStyle)) ==
        ContextFlags.kFetchDataStroke) {
      const int kSlot = BLContextStyleSlot.kStroke;
      if (savedState!.style[kSlot].hasFetchData) {
        final RenderFetchData fetchData =
            savedState.style[kSlot].getRenderFetchData();
        fetchData.release(ctxImpl);
      }
    }

    if ((contextFlags & ContextFlags.kWeakStateStrokeOptions) == 0) {
      savedState!.strokeOptions.dashArray = const <double>[];
    }

    final SavedState? prevState = savedState!.prevState;
    contextFlags = savedState.prevContextFlags;

    ctxImpl.freeSavedState(savedState);
    savedState = prevState;
  } while (!identical(savedState, topState));

  // Make 'top_state' the current state.
  ctxImpl.savedState = topState;
  ctxImpl.contextFlags = contextFlags;
}

BLResult _saveImpl(BLRasterContextImpl ctxImpl, BLContextCookie? cookie) {
  if (ctxImpl.internalState.savedStateCount >= ctxImpl.savedStateLimit) {
    return blMakeError(BLResultCode.kErrorTooManySavedStates);
  }

  final SavedState newState = ctxImpl.allocSavedState();

  newState.prevState = ctxImpl.savedState;
  newState.stateId = _kU64Max;

  ctxImpl.savedState = newState;
  ctxImpl.internalState.savedStateCount++;

  _saveCoreState(ctxImpl, newState);
  ctxImpl.contextFlags |= ContextFlags.kWeakStateAllFlags;

  if (cookie == null) return BLResultCode.kSuccess;

  // Setup the given `cookie` and make the state cookie dependent.
  final int stateId = ++ctxImpl.stateIdCounter;
  newState.stateId = stateId;

  cookie.reset(ctxImpl.contextOriginId, stateId);
  return BLResultCode.kSuccess;
}

BLResult _restoreImpl(BLRasterContextImpl ctxImpl, BLContextCookie? cookie) {
  SavedState? savedState = ctxImpl.savedState;

  if (savedState == null) {
    return blMakeError(BLResultCode.kErrorNoStatesToRestore);
  }

  // By default there would be only one state to restore if `cookie` was not
  // provided.
  int n = 1;

  if (cookie != null) {
    // Verify context origin.
    if (cookie.data0 != ctxImpl.contextOriginId) {
      return blMakeError(BLResultCode.kErrorNoMatchingCookie);
    }

    // Verify cookie payload and get the number of states we have to restore
    // (if valid).
    n = _getNumStatesToRestore(savedState, cookie.data1);
    if (n == 0) return blMakeError(BLResultCode.kErrorNoMatchingCookie);
  } else {
    // A state that has a `state_id` assigned cannot be restored without a
    // matching cookie.
    if (savedState.stateId != _kU64Max) {
      return blMakeError(BLResultCode.kErrorNoMatchingCookie);
    }
  }

  const int kPreservedFlags =
      ContextFlags.kPreservedFlags | ContextFlags.kSharedStateAllFlags;
  int contextFlagsToKeep = ctxImpl.contextFlags & kPreservedFlags;
  ctxImpl.internalState.savedStateCount -= n;

  for (;;) {
    final int currentFlags = ctxImpl.contextFlags;
    _restoreCoreState(ctxImpl, savedState!);

    if ((currentFlags & ContextFlags.kWeakStateConfig) == 0) {
      ContextInternal.assignApproximationOptions(
          ctxImpl.internalState.approximationOptions,
          savedState.approximationOptions);
      _onAfterFlattenToleranceChanged(ctxImpl);
      _onAfterOffsetParameterChanged(ctxImpl);

      contextFlagsToKeep &= ~ContextFlags.kSharedStateFill;
    }

    if ((currentFlags & ContextFlags.kWeakStateClip) == 0) {
      _restoreClippingFromState(ctxImpl, savedState);
      contextFlagsToKeep &= ~ContextFlags.kSharedStateFill;
    }

    if ((currentFlags & ContextFlags.kWeakStateFillStyle) == 0) {
      final StyleData dst =
          ctxImpl.internalState.style[BLContextStyleSlot.kFill];
      final StyleData src = savedState.style[BLContextStyleSlot.kFill];

      if ((currentFlags & ContextFlags.kFetchDataFill) != 0) {
        _destroyValidStyle(ctxImpl, dst);
      }

      dst.copyFrom(src);
    }

    if ((currentFlags & ContextFlags.kWeakStateStrokeStyle) == 0) {
      final StyleData dst =
          ctxImpl.internalState.style[BLContextStyleSlot.kStroke];
      final StyleData src = savedState.style[BLContextStyleSlot.kStroke];

      if ((currentFlags & ContextFlags.kFetchDataStroke) != 0) {
        _destroyValidStyle(ctxImpl, dst);
      }

      dst.copyFrom(src);
    }

    if ((currentFlags & ContextFlags.kWeakStateStrokeOptions) == 0) {
      // NOTE: This code is unsafe, but since we know that `BLStrokeOptions`
      // is movable it's just fine. We destroy `BLStrokeOptions` first and
      // then move it into that destroyed instance from the saved state.
      ctxImpl.internalState.strokeOptions.assign(savedState.strokeOptions);
      contextFlagsToKeep &= ~(ContextFlags.kSharedStateStrokeBase |
          ContextFlags.kSharedStateStrokeExt);
    }

    // UserTransform state is unset when MetaTransform and/or UserTransform
    // were saved.
    if ((currentFlags & ContextFlags.kWeakStateUserTransform) == 0) {
      ctxImpl.internalState.userTransform.resetTo(savedState.userTransform);

      if ((currentFlags & ContextFlags.kWeakStateMetaTransform) == 0) {
        ctxImpl.internalState.metaTransform.resetTo(savedState.altTransform);
        _updateFinalTransform(ctxImpl);
        _updateMetaTransformFixed(ctxImpl);
        _updateFinalTransformFixed(ctxImpl);
      } else {
        ctxImpl.internalState.finalTransform.resetTo(savedState.altTransform);
        _updateFinalTransformFixed(ctxImpl);
      }

      contextFlagsToKeep &= ~(ContextFlags.kSharedStateFill |
          ContextFlags.kSharedStateStrokeBase |
          ContextFlags.kSharedStateStrokeExt);
    }

    final SavedState finishedSavedState = savedState;
    savedState = savedState.prevState;

    ctxImpl.savedState = savedState;
    ctxImpl.freeSavedState(finishedSavedState);

    if (--n == 0) break;
  }

  ctxImpl.contextFlags =
      (ctxImpl.contextFlags & ~kPreservedFlags) | contextFlagsToKeep;
  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Transformations
// ===========================================================

BLResult _applyTransformOpImpl(
    BLRasterContextImpl ctxImpl, int opType, Object? opData) {
  final Float64List before2x2 = _before2x2;
  _onBeforeUserTransformChange(ctxImpl, before2x2);
  final BLResult r =
      blMatrix2DApplyOp(ctxImpl.internalState.userTransform, opType, opData);
  if (r != BLResultCode.kSuccess) return r;

  _onAfterUserTransformChanged(ctxImpl, before2x2);
  return BLResultCode.kSuccess;
}

BLResult _userToMetaImpl(BLRasterContextImpl ctxImpl) {
  const int kUserAndMetaFlags = ContextFlags.kWeakStateMetaTransform |
      ContextFlags.kWeakStateUserTransform;

  if ((ctxImpl.contextFlags & kUserAndMetaFlags) != 0) {
    final SavedState state = ctxImpl.savedState!;

    // Always save both `meta_transform` and `user_transform` in case we have
    // to save the current state before we change the transform. In this case
    // the `alt_transform` of the state would store the current
    // `meta_transform` and on state restore the final transform would be
    // recalculated in-place.
    state.altTransform.resetTo(ctxImpl.metaTransform);

    // Don't copy it if it was already saved, we would have copied an altered
    // `user_transform`.
    if ((ctxImpl.contextFlags & ContextFlags.kWeakStateUserTransform) != 0) {
      state.userTransform.resetTo(ctxImpl.userTransform);
    }
  }

  ctxImpl.contextFlags &=
      ~(kUserAndMetaFlags | ContextFlags.kSharedStateStrokeExt);
  ctxImpl.internalState.userTransform.reset();
  ctxImpl.internalState.metaTransform.resetTo(ctxImpl.finalTransform);
  ctxImpl.internalState.metaTransformFixed.resetTo(ctxImpl.finalTransformFixed);
  ctxImpl.internalState.metaTransformType = ctxImpl.finalTransformType;
  ctxImpl.internalState.metaTransformFixedType =
      ctxImpl.finalTransformFixedType;

  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Rendering Hints
// ===========================================================

BLResult _setHintImpl(BLRasterContextImpl ctxImpl, int hintType, int value) {
  final int v = value & 0xFFFFFFFF;
  switch (hintType) {
    case BLContextHint.kRenderingQuality:
      if (v > BLRenderingQuality.kMaxValue) {
        return blMakeError(BLResultCode.kErrorInvalidValue);
      }

      ctxImpl.internalState.hints.renderingQuality = v;
      return BLResultCode.kSuccess;

    case BLContextHint.kGradientQuality:
      if (v > BLGradientQuality.kMaxValue) {
        return blMakeError(BLResultCode.kErrorInvalidValue);
      }

      ctxImpl.internalState.hints.gradientQuality = v;
      return BLResultCode.kSuccess;

    case BLContextHint.kPatternQuality:
      if (v > BLPatternQuality.kMaxValue) {
        return blMakeError(BLResultCode.kErrorInvalidValue);
      }

      ctxImpl.internalState.hints.patternQuality = v;
      return BLResultCode.kSuccess;

    default:
      return blMakeError(BLResultCode.kErrorInvalidValue);
  }
}

BLResult _setHintsImpl(BLRasterContextImpl ctxImpl, BLContextHints hints) {
  final int renderingQuality = hints.renderingQuality;
  final int patternQuality = hints.patternQuality;
  final int gradientQuality = hints.gradientQuality;

  if (renderingQuality > BLRenderingQuality.kMaxValue ||
      patternQuality > BLPatternQuality.kMaxValue ||
      gradientQuality > BLGradientQuality.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  ctxImpl.internalState.hints.renderingQuality = renderingQuality;
  ctxImpl.internalState.hints.patternQuality = patternQuality;
  ctxImpl.internalState.hints.gradientQuality = gradientQuality;
  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Approximation Options
// =================================================================

BLResult _setFlattenModeImpl(BLRasterContextImpl ctxImpl, int mode) {
  if ((mode & 0xFFFFFFFF) > BLFlattenMode.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  _onBeforeConfigChange(ctxImpl);
  ctxImpl.contextFlags &= ~ContextFlags.kWeakStateConfig;

  ctxImpl.internalState.approximationOptions.flattenMode = mode;
  return BLResultCode.kSuccess;
}

BLResult _setFlattenToleranceImpl(
    BLRasterContextImpl ctxImpl, double tolerance) {
  if (Math.isNaN(tolerance)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  _onBeforeConfigChange(ctxImpl);
  ctxImpl.contextFlags &=
      ~(ContextFlags.kWeakStateConfig | ContextFlags.kSharedStateFill);

  tolerance = _minD(_maxD(tolerance, ContextInternal.kMinimumTolerance),
      ContextInternal.kMaximumTolerance);
  assert(Math.isFinite(tolerance));

  ctxImpl.internalState.approximationOptions.flattenTolerance = tolerance;
  _onAfterFlattenToleranceChanged(ctxImpl);

  return BLResultCode.kSuccess;
}

BLResult _setApproximationOptionsImpl(
    BLRasterContextImpl ctxImpl, BLApproximationOptions options) {
  final int flattenMode = options.flattenMode & 0xFFFFFFFF;
  final int offsetMode = options.offsetMode & 0xFFFFFFFF;

  final double flattenTolerance = options.flattenTolerance;
  final double offsetParameter = options.offsetParameter;

  if (flattenMode > BLFlattenMode.kMaxValue ||
      offsetMode > BLOffsetMode.kMaxValue ||
      Math.isNaN(flattenTolerance) ||
      Math.isNaN(offsetParameter)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  _onBeforeConfigChange(ctxImpl);
  ctxImpl.contextFlags &=
      ~(ContextFlags.kWeakStateConfig | ContextFlags.kSharedStateFill);

  final BLApproximationOptions dst = ctxImpl.internalState.approximationOptions;
  dst.flattenMode = flattenMode;
  dst.offsetMode = offsetMode;
  dst.flattenTolerance = _minD(
      _maxD(flattenTolerance, ContextInternal.kMinimumTolerance),
      ContextInternal.kMaximumTolerance);
  dst.offsetParameter = offsetParameter;

  _onAfterFlattenToleranceChanged(ctxImpl);
  _onAfterOffsetParameterChanged(ctxImpl);

  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Style Alpha
// =======================================================

BLResult _setStyleAlphaImpl(
    BLRasterContextImpl ctxImpl, int slot, double alpha) {
  if (slot < 0 || slot > BLContextStyleSlot.kMaxValue || Math.isNaN(alpha)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  int noAlpha = ContextFlags.kNoBaseAlpha << slot;
  final int contextFlags = ctxImpl.contextFlags & ~noAlpha;

  alpha = _minD(_maxD(alpha, 0.0), 1.0);
  final int alphaI =
      Math.roundToInt(ctxImpl.globalAlphaD * ctxImpl.fullAlphaD * alpha) &
          0xFFFFFFFF;

  if (alphaI != 0) noAlpha = ContextFlags.kNoFlagsSet;

  ctxImpl.internalState.styleAlpha[slot] = alpha;
  ctxImpl.internalState.styleAlphaI[slot] = alphaI;
  ctxImpl.contextFlags = contextFlags | noAlpha;
  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Swap Styles
// =======================================================

BLResult _swapStylesImpl(BLRasterContextImpl ctxImpl, int mode) {
  int contextFlags = ctxImpl.contextFlags;

  if ((mode & 0xFFFFFFFF) > BLContextStyleSwapMode.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final RasterContextState state = ctxImpl.internalState;

  const int kFillSlot = BLContextStyleSlot.kFill;
  const int kStrokeSlot = BLContextStyleSlot.kStroke;
  const int kWeakFillAndStrokeStyle =
      ContextFlags.kWeakStateFillStyle | ContextFlags.kWeakStateStrokeStyle;

  if ((contextFlags & kWeakFillAndStrokeStyle) != 0) {
    assert(ctxImpl.savedState != null);

    if ((contextFlags & ContextFlags.kWeakStateFillStyle) != 0) {
      ctxImpl.savedState!.style[kFillSlot].copyFrom(state.style[kFillSlot]);
      if ((contextFlags & ContextFlags.kFetchDataFill) != 0) {
        state.style[kFillSlot].fetchData.refCount++;
      }
    }

    if ((contextFlags & ContextFlags.kWeakStateStrokeStyle) != 0) {
      ctxImpl.savedState!.style[kStrokeSlot].copyFrom(state.style[kStrokeSlot]);
      // NOTE: Upstream tests `kFetchDataFill` here (not `kFetchDataStroke`);
      // kept as is.
      if ((contextFlags & ContextFlags.kFetchDataFill) != 0) {
        state.style[kStrokeSlot].fetchData.refCount++;
      }
    }

    contextFlags &= ~kWeakFillAndStrokeStyle;
  }

  // Swap fill and stroke styles.
  {
    state.style[kFillSlot].swap(state.style[kStrokeSlot]);
    final int t = state.styleType[kFillSlot];
    state.styleType[kFillSlot] = state.styleType[kStrokeSlot];
    state.styleType[kStrokeSlot] = t;

    const int kSwapFlags = ContextFlags.kNoFillAndStrokeStyle |
        ContextFlags.kFetchDataFillAndStroke;
    contextFlags = (contextFlags & ~kSwapFlags) |
        ((contextFlags >>> 1) & kSwapFlags) |
        ((contextFlags << 1) & kSwapFlags);
  }

  // Swap fill and stroke alphas.
  if (mode == BLContextStyleSwapMode.kStylesWithAlpha) {
    final double a = state.styleAlpha[kFillSlot];
    state.styleAlpha[kFillSlot] = state.styleAlpha[kStrokeSlot];
    state.styleAlpha[kStrokeSlot] = a;

    final int ai = state.styleAlphaI[kFillSlot];
    state.styleAlphaI[kFillSlot] = state.styleAlphaI[kStrokeSlot];
    state.styleAlphaI[kStrokeSlot] = ai;

    const int kSwapFlags = ContextFlags.kNoFillAndStrokeAlpha;
    contextFlags = (contextFlags & ~kSwapFlags) |
        ((contextFlags >>> 1) & kSwapFlags) |
        ((contextFlags << 1) & kSwapFlags);
  }

  ctxImpl.contextFlags = contextFlags;
  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Composition Options
// ===============================================================

BLResult _setGlobalAlphaImpl(BLRasterContextImpl ctxImpl, double alpha) {
  if (Math.isNaN(alpha)) return blMakeError(BLResultCode.kErrorInvalidValue);

  alpha = _minD(_maxD(alpha, 0.0), 1.0);

  final double intAlphaD = alpha * ctxImpl.fullAlphaD;
  final double fillAlphaD =
      intAlphaD * ctxImpl.internalState.styleAlpha[BLContextStyleSlot.kFill];
  final double strokeAlphaD =
      intAlphaD * ctxImpl.internalState.styleAlpha[BLContextStyleSlot.kStroke];

  final int globalAlphaI = Math.roundToInt(intAlphaD) & 0xFFFFFFFF;
  final int styleAlphaI0 = Math.roundToInt(fillAlphaD) & 0xFFFFFFFF;
  final int styleAlphaI1 = Math.roundToInt(strokeAlphaD) & 0xFFFFFFFF;

  ctxImpl.internalState.globalAlpha = alpha;
  ctxImpl.internalState.globalAlphaI = globalAlphaI;
  ctxImpl.internalState.styleAlphaI[0] = styleAlphaI0;
  ctxImpl.internalState.styleAlphaI[1] = styleAlphaI1;

  int contextFlags = ctxImpl.contextFlags;
  contextFlags &= ~(ContextFlags.kNoGlobalAlpha |
      ContextFlags.kNoFillAlpha |
      ContextFlags.kNoStrokeAlpha);

  if (globalAlphaI == 0) contextFlags |= ContextFlags.kNoGlobalAlpha;
  if (styleAlphaI0 == 0) contextFlags |= ContextFlags.kNoFillAlpha;
  if (styleAlphaI1 == 0) contextFlags |= ContextFlags.kNoStrokeAlpha;

  ctxImpl.contextFlags = contextFlags;
  return BLResultCode.kSuccess;
}

BLResult _setCompOpImpl(BLRasterContextImpl ctxImpl, int compOp) {
  if ((compOp & 0xFFFFFFFF) > BLCompOp.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  ctxImpl.internalState.compOp = compOp;
  _onAfterCompOpChanged(ctxImpl);

  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Fill Options
// ========================================================

BLResult _setFillRuleImpl(BLRasterContextImpl ctxImpl, int fillRule) {
  if ((fillRule & 0xFFFFFFFF) > BLFillRule.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  ctxImpl.internalState.fillRule = fillRule;
  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Frontend - Stroke Options
// ==========================================================

BLResult _setStrokeWidthImpl(BLRasterContextImpl ctxImpl, double width) {
  _onBeforeStrokeChange(ctxImpl);
  ctxImpl.contextFlags &= ~(ContextFlags.kNoStrokeOptions |
      ContextFlags.kWeakStateStrokeOptions |
      ContextFlags.kSharedStateStrokeBase);
  ctxImpl.internalState.strokeOptions.width = width;
  return BLResultCode.kSuccess;
}

BLResult _setStrokeMiterLimitImpl(
    BLRasterContextImpl ctxImpl, double miterLimit) {
  _onBeforeStrokeChange(ctxImpl);
  ctxImpl.contextFlags &= ~(ContextFlags.kNoStrokeOptions |
      ContextFlags.kWeakStateStrokeOptions |
      ContextFlags.kSharedStateStrokeBase);
  ctxImpl.internalState.strokeOptions.miterLimit = miterLimit;
  return BLResultCode.kSuccess;
}

BLResult _setStrokeCapImpl(
    BLRasterContextImpl ctxImpl, int position, int strokeCap) {
  if ((position & 0xFFFFFFFF) > BLStrokeCapPosition.kMaxValue ||
      (strokeCap & 0xFFFFFFFF) > BLStrokeCap.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  _onBeforeStrokeChange(ctxImpl);
  ctxImpl.contextFlags &= ~ContextFlags.kSharedStateStrokeBase;

  ctxImpl.internalState.strokeOptions.setCap(position, strokeCap);
  return BLResultCode.kSuccess;
}

BLResult _setStrokeCapsImpl(BLRasterContextImpl ctxImpl, int strokeCap) {
  if ((strokeCap & 0xFFFFFFFF) > BLStrokeCap.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  _onBeforeStrokeChange(ctxImpl);
  ctxImpl.contextFlags &= ~ContextFlags.kSharedStateStrokeBase;

  for (int i = 0; i <= BLStrokeCapPosition.kMaxValue; i++) {
    ctxImpl.internalState.strokeOptions.setCap(i, strokeCap);
  }
  return BLResultCode.kSuccess;
}

BLResult _setStrokeJoinImpl(BLRasterContextImpl ctxImpl, int strokeJoin) {
  if ((strokeJoin & 0xFFFFFFFF) > BLStrokeJoin.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  _onBeforeStrokeChange(ctxImpl);
  ctxImpl.contextFlags &= ~ContextFlags.kSharedStateStrokeBase;

  ctxImpl.internalState.strokeOptions.join = strokeJoin;
  return BLResultCode.kSuccess;
}

BLResult _setStrokeDashOffsetImpl(
    BLRasterContextImpl ctxImpl, double dashOffset) {
  _onBeforeStrokeChange(ctxImpl);
  ctxImpl.contextFlags &= ~(ContextFlags.kNoStrokeOptions |
      ContextFlags.kWeakStateStrokeOptions |
      ContextFlags.kSharedStateStrokeBase);

  ctxImpl.internalState.strokeOptions.dashOffset = dashOffset;
  return BLResultCode.kSuccess;
}

/// `set_stroke_dash_array_impl()` - upstream rejects arrays that are not
/// `BLArray<double>`; the port's stroke options keep a `List<double>`.
BLResult _setStrokeDashArrayImpl(
    BLRasterContextImpl ctxImpl, List<double> dashArray) {
  _onBeforeStrokeChangeAndDestroyDashArray(ctxImpl);
  ctxImpl.contextFlags &= ~(ContextFlags.kNoStrokeOptions |
      ContextFlags.kWeakStateStrokeOptions |
      ContextFlags.kSharedStateStrokeBase);

  ctxImpl.internalState.strokeOptions.dashArray =
      List<double>.unmodifiable(dashArray);
  return BLResultCode.kSuccess;
}

BLResult _setStrokeTransformOrderImpl(
    BLRasterContextImpl ctxImpl, int transformOrder) {
  if ((transformOrder & 0xFFFFFFFF) > BLStrokeTransformOrder.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  _onBeforeStrokeChange(ctxImpl);
  ctxImpl.contextFlags &= ~(ContextFlags.kWeakStateStrokeOptions |
      ContextFlags.kSharedStateStrokeBase);

  ctxImpl.internalState.strokeOptions.transformOrder = transformOrder;
  return BLResultCode.kSuccess;
}

BLResult _setStrokeOptionsImpl(
    BLRasterContextImpl ctxImpl, BLStrokeOptions options) {
  if ((options.startCap & 0xFFFFFFFF) > BLStrokeCap.kMaxValue ||
      (options.endCap & 0xFFFFFFFF) > BLStrokeCap.kMaxValue ||
      (options.join & 0xFFFFFFFF) > BLStrokeJoin.kMaxValue ||
      (options.transformOrder & 0xFFFFFFFF) >
          BLStrokeTransformOrder.kMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  _onBeforeStrokeChange(ctxImpl);
  ctxImpl.contextFlags &= ~(ContextFlags.kNoStrokeOptions |
      ContextFlags.kWeakStateStrokeOptions |
      ContextFlags.kSharedStateStrokeBase);
  return ctxImpl.internalState.strokeOptions.assign(options);
}

// bl::RasterEngine - ContextImpl - Frontend - Clip Operations
// ===========================================================

BLResult _clipToFinalBox(BLRasterContextImpl ctxImpl, BLBox inputBox) {
  final BLBox b = BLBox();
  _onBeforeClipBoxChange(ctxImpl);

  if (intersectBox(b, ctxImpl.finalClipBoxD, inputBox)) {
    final int fpMaskI = ctxImpl.renderTargetInfo.fpMaskI;
    final int fpShiftI = ctxImpl.renderTargetInfo.fpShiftI;

    ctxImpl.setFinalClipBoxFixedD(b.mulScalar(ctxImpl.fpScaleD));
    final BLBoxI clipBoxFixedI = ctxImpl.finalClipBoxFixedI;

    ctxImpl.internalState.finalClipBoxD.resetTo(b);
    ctxImpl.internalState.finalClipBoxI.reset(
        clipBoxFixedI.x0 >> fpShiftI,
        clipBoxFixedI.y0 >> fpShiftI,
        (clipBoxFixedI.x1 + fpMaskI) >> fpShiftI,
        (clipBoxFixedI.y1 + fpMaskI) >> fpShiftI);

    final int bits = clipBoxFixedI.x0 |
        clipBoxFixedI.y0 |
        clipBoxFixedI.x1 |
        clipBoxFixedI.y1;

    if ((bits & fpMaskI) == 0) {
      ctxImpl.syncWorkData.clipMode = BLClipMode.kAlignedRect;
    } else {
      ctxImpl.syncWorkData.clipMode = BLClipMode.kUnalignedRect;
    }
  } else {
    ctxImpl.internalState.finalClipBoxD.reset();
    ctxImpl.internalState.finalClipBoxI.reset();
    ctxImpl.setFinalClipBoxFixedD(BLBox(0, 0, 0, 0));
    ctxImpl.contextFlags |= ContextFlags.kNoClipRect;
    ctxImpl.syncWorkData.clipMode = BLClipMode.kAlignedRect;
  }

  ctxImpl.contextFlags &=
      ~(ContextFlags.kWeakStateClip | ContextFlags.kSharedStateFill);
  return BLResultCode.kSuccess;
}

BLResult _clipToRectDImpl(BLRasterContextImpl ctxImpl, BLRect rect) {
  // TODO: [Rendering Context] Path-based clipping.
  final BLBox inputBox =
      BLBox(rect.x, rect.y, rect.x + rect.w, rect.y + rect.h);
  return _clipToFinalBox(ctxImpl, mapBox(ctxImpl.finalTransform, inputBox));
}

BLResult _clipToRectIImpl(BLRasterContextImpl ctxImpl, BLRectI rect) {
  // Don't bother if the current ClipBox is not aligned or the translation is
  // not integral.
  if (ctxImpl.syncWorkData.clipMode != BLClipMode.kAlignedRect ||
      (ctxImpl.contextFlags & ContextFlags.kInfoIntegralTranslation) == 0) {
    final BLRect rectD = BLRect(rect.x.toDouble(), rect.y.toDouble(),
        rect.w.toDouble(), rect.h.toDouble());
    return _clipToRectDImpl(ctxImpl, rectD);
  }

  final BLBoxI b = BLBoxI();
  _onBeforeClipBoxChange(ctxImpl);

  final int tx = ctxImpl.translationI.x;
  final int ty = ctxImpl.translationI.y;

  // We don't have to worry about overflow in 64-bit mode.
  final int x0 = tx + rect.x;
  final int y0 = ty + rect.y;
  final int x1 = x0 + rect.w;
  final int y1 = y0 + rect.h;

  b.x0 = _maxI(x0, ctxImpl.finalClipBoxI.x0).toSigned(32);
  b.y0 = _maxI(y0, ctxImpl.finalClipBoxI.y0).toSigned(32);
  b.x1 = _minI(x1, ctxImpl.finalClipBoxI.x1).toSigned(32);
  b.y1 = _minI(y1, ctxImpl.finalClipBoxI.y1).toSigned(32);

  if (b.x0 < b.x1 && b.y0 < b.y1) {
    ctxImpl.internalState.finalClipBoxI.resetTo(b);
    ctxImpl.internalState.finalClipBoxD.reset(
        b.x0.toDouble(), b.y0.toDouble(), b.x1.toDouble(), b.y1.toDouble());
    ctxImpl.setFinalClipBoxFixedD(
        ctxImpl.finalClipBoxD.mulScalar(ctxImpl.fpScaleD));
  } else {
    ctxImpl.internalState.finalClipBoxI.reset();
    ctxImpl.internalState.finalClipBoxD.reset(
        b.x0.toDouble(), b.y0.toDouble(), b.x1.toDouble(), b.y1.toDouble());
    ctxImpl.setFinalClipBoxFixedD(BLBox(0, 0, 0, 0));
    ctxImpl.contextFlags |= ContextFlags.kNoClipRect;
  }

  ctxImpl.contextFlags &=
      ~(ContextFlags.kWeakStateClip | ContextFlags.kSharedStateFill);
  return BLResultCode.kSuccess;
}

BLResult _restoreClippingImpl(BLRasterContextImpl ctxImpl) {
  final SavedState? state = ctxImpl.savedState;

  if ((ctxImpl.contextFlags & ContextFlags.kWeakStateClip) == 0) {
    if (state != null) {
      _restoreClippingFromState(ctxImpl, state);
      ctxImpl.syncWorkData.clipMode = state.clipMode;
      ctxImpl.contextFlags &= ~(ContextFlags.kNoClipRect |
          ContextFlags.kWeakStateClip |
          ContextFlags.kSharedStateFill);
      ctxImpl.contextFlags |= state.prevContextFlags & ContextFlags.kNoClipRect;
    } else {
      // If there is no state saved it means that we have to restore clipping
      // to the initial state, which is accessible through `meta_clip_box_i`
      // member.
      ctxImpl.contextFlags &=
          ~(ContextFlags.kNoClipRect | ContextFlags.kSharedStateFill);
      _resetClippingToMetaClipBox(ctxImpl);
    }
  }

  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Mask & Blit Utilities
// ======================================================

BLResult _checkImageArea(BLRectI out, BLImagePrivateImpl image, BLRectI? area) {
  out.reset(0, 0, image.size.w, image.size.h);

  if (area != null) {
    final int maxW = (out.w - area.x) & 0xFFFFFFFF;
    final int maxH = (out.h - area.y) & 0xFFFFFFFF;

    if ((maxW > (out.w & 0xFFFFFFFF)) |
        ((area.w & 0xFFFFFFFF) > maxW) |
        (maxH > (out.h & 0xFFFFFFFF)) |
        ((area.h & 0xFFFFFFFF) > maxH)) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    out.resetTo(area);
  }

  return BLResultCode.kSuccess;
}

// bl::RasterEngine - ContextImpl - Internals - Fill Clipped Box
// =============================================================

BLResult _fillClippedBoxA(BLRasterContextImpl ctxImpl, int signature, int alpha,
    RenderFetchDataHeader fetchData, BLBoxI boxA) {
  if (!ctxImpl.isSync) {
    return _fillClippedBoxAAsync(ctxImpl, signature, alpha, fetchData, boxA);
  }
  final DispatchData dispatchData = ctxImpl._dispatchData;
  signature |= FillType.kBoxA << Signature.kShiftFillType;
  final BLResult r =
      _ensureFetchAndDispatchData(ctxImpl, signature, fetchData, dispatchData);
  if (r != BLResultCode.kSuccess) return r;

  return cmd_proc_sync.fillBoxA(ctxImpl.syncWorkData, dispatchData, alpha, boxA,
      fetchData.getPipelineData());
}

BLResult _fillClippedBoxU(BLRasterContextImpl ctxImpl, int signature, int alpha,
    RenderFetchDataHeader fetchData, BLBoxI boxU) {
  if (!ctxImpl.isSync) {
    return _fillClippedBoxUAsync(ctxImpl, signature, alpha, fetchData, boxU);
  }
  final DispatchData dispatchData = ctxImpl._dispatchData;
  signature |= FillType.kMask << Signature.kShiftFillType;
  final BLResult r =
      _ensureFetchAndDispatchData(ctxImpl, signature, fetchData, dispatchData);
  if (r != BLResultCode.kSuccess) return r;

  return cmd_proc_sync.fillBoxU(ctxImpl.syncWorkData, dispatchData, alpha, boxU,
      fetchData.getPipelineData());
}

BLResult _fillClippedBoxF(BLRasterContextImpl ctxImpl, int signature, int alpha,
    RenderFetchDataHeader fetchData, BLBoxI boxU) {
  if (!ctxImpl.isSync) {
    return _fillClippedBoxFAsync(ctxImpl, signature, alpha, fetchData, boxU);
  }
  if (isBoxAligned24x8(boxU)) {
    return _fillClippedBoxA(
        ctxImpl,
        signature,
        alpha,
        fetchData,
        _tmpBoxA
          ..reset(boxU.x0 >> 8, boxU.y0 >> 8, boxU.x1 >> 8, boxU.y1 >> 8));
  } else {
    return _fillClippedBoxU(ctxImpl, signature, alpha, fetchData, boxU);
  }
}

// bl::RasterEngine - ContextImpl - Internals - Fill All
// =====================================================

BLResult _fillAll(BLRasterContextImpl ctxImpl, int signature, int alpha,
    RenderFetchDataHeader fetchData) {
  return ctxImpl.clipMode == BLClipMode.kAlignedRect
      ? _fillClippedBoxA(
          ctxImpl, signature, alpha, fetchData, ctxImpl.finalClipBoxI)
      : _fillClippedBoxU(
          ctxImpl, signature, alpha, fetchData, ctxImpl.finalClipBoxFixedI);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Clipped Edges
// ===============================================================

BLResult _fillClippedEdges(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, int fillRule) {
  if (!ctxImpl.isSync) {
    return _fillClippedEdgesAsync(
        ctxImpl, signature, alpha, fetchData, fillRule);
  }
  final WorkData workData = ctxImpl.syncWorkData;
  final edgeStorage = workData.edgeStorage;

  // NOTE: This doesn't happen often, but it's possible if for example the
  // data in bands is all horizontal lines or no data at all.
  if (edgeStorage.isEmpty ||
      edgeStorage.boundingBox.y0 >= edgeStorage.boundingBox.y1) {
    edgeStorage.resetFillBounds(); // The port's addition, see below.
    return BLResultCode.kSuccess;
  }

  final DispatchData dispatchData = ctxImpl._dispatchData;
  signature |= FillType.kAnalytic << Signature.kShiftFillType;
  final BLResult result =
      _ensureFetchAndDispatchData(ctxImpl, signature, fetchData, dispatchData);
  if (result != BLResultCode.kSuccess) {
    // Must revert the edge builder if we have failed here as we cannot
    // execute the render call.
    workData.revertEdgeBuilder();
    return result;
  }

  final BLResult r = cmd_proc_sync.fillAnalytic(workData, dispatchData, alpha,
      edgeStorage, fillRule, fetchData.getPipelineData());
  // The port's addition: the edges of the next fill start new fill bounds
  // (`EdgeStorage.fillY0`; upstream's bounding box keeps growing).
  edgeStorage.resetFillBounds();
  return r;
}

// bl::RasterEngine - ContextImpl - Internals - Fill Unclipped Path
// ================================================================

BLResult _fillUnclippedPathT(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPath path,
    int fillRule,
    BLMatrix2D transform,
    int transformType) {
  if (!ctxImpl.isSync) ctxImpl.syncWorkData.saveState();

  final BLResult r;
  try {
    r = addFilledPathEdges(
        ctxImpl.syncWorkData, path.view, transform, transformType);
  } on EdgeArenaExhausted {
    return _edgeSliceExhausted(ctxImpl);
  }
  if (r != BLResultCode.kSuccess) return r;
  return _fillClippedEdges(ctxImpl, signature, alpha, fetchData, fillRule);
}

BLResult _fillUnclippedPath(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, BLPath path, int fillRule) {
  return _fillUnclippedPathT(ctxImpl, signature, alpha, fetchData, path,
      fillRule, ctxImpl.finalTransformFixed, ctxImpl.finalTransformFixedType);
}

BLResult _fillUnclippedPathWithOrigin(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPoint originFixed,
    BLPath path,
    int fillRule) {
  if (!ctxImpl.isSync) {
    return _fillUnclippedPathWithOriginAsync(
        ctxImpl, signature, alpha, fetchData, originFixed, path, fillRule);
  }

  final BLMatrix2D ft = ctxImpl.finalTransformFixed;
  final BLMatrix2D transform =
      BLMatrix2D(ft.m00, ft.m01, ft.m10, ft.m11, originFixed.x, originFixed.y);

  final int transformType =
      _maxI(ctxImpl.finalTransformFixedType, BLTransformType.kTranslate);
  return _fillUnclippedPathT(ctxImpl, signature, alpha, fetchData, path,
      fillRule, transform, transformType);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Unclipped Polygon
// ===================================================================

BLResult _fillUnclippedPolygonD(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    Float64List pts,
    int size,
    int fillRule,
    BLMatrix2D transform,
    int transformType) {
  if (!ctxImpl.isSync) ctxImpl.syncWorkData.saveState();

  final BLResult r;
  try {
    r = addFilledPolygonEdges(
        ctxImpl.syncWorkData, pts, 0, size, transform, transformType);
  } on EdgeArenaExhausted {
    return _edgeSliceExhausted(ctxImpl);
  }
  if (r != BLResultCode.kSuccess) return r;
  return _fillClippedEdges(ctxImpl, signature, alpha, fetchData, fillRule);
}

BLResult _fillUnclippedPolygonI(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    Int32List pts,
    int size,
    int fillRule,
    BLMatrix2D transform,
    int transformType) {
  if (!ctxImpl.isSync) ctxImpl.syncWorkData.saveState();

  final BLResult r;
  try {
    r = addFilledPolygonEdgesI(
        ctxImpl.syncWorkData, pts, 0, size, transform, transformType);
  } on EdgeArenaExhausted {
    return _edgeSliceExhausted(ctxImpl);
  }
  if (r != BLResultCode.kSuccess) return r;
  return _fillClippedEdges(ctxImpl, signature, alpha, fetchData, fillRule);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Unclipped Box & Rect
// ======================================================================

final Float64List _boxPoly = Float64List(8);

// The port's scratch objects of the render calls (upstream keeps these
// boxes on the stack): render calls don't nest and the asynchronous path
// copies the values into its commands, so one instance of each is enough.
final BLBox _tmpBoxD = BLBox();
final BLBox _tmpMappedBoxD = BLBox();
final BLBox _tmpFinalBoxD = BLBox();
final BLBoxI _tmpBoxU = BLBoxI();
final BLBoxI _tmpBoxA = BLBoxI();
final BLBoxI _tmpDstBoxI = BLBoxI();
final BLBoxI _tmpBlitBoxI = BLBoxI();
final BLPointI _tmpBlitOffsetI = BLPointI();
final BLRectI _tmpBlitRectI = BLRectI();
Float64List _tmpPolyD = Float64List(64);
Int32List _tmpPolyI = Int32List(64);

BLResult _fillUnclippedBoxDT(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLBox boxD,
    BLMatrix2D transform,
    int transformType) {
  if (transformType <= BLTransformType.kSwap) {
    final BLBox finalBoxD = _tmpFinalBoxD;
    if (!intersectBox(
        finalBoxD,
        mapBoxScaledSwappedTo(_tmpMappedBoxD, transform, boxD),
        ctxImpl.finalClipBoxFixedD)) {
      return BLResultCode.kSuccess;
    }

    final BLBoxI boxU = _tmpBoxU
      ..reset(Math.truncToInt(finalBoxD.x0), Math.truncToInt(finalBoxD.y0),
          Math.truncToInt(finalBoxD.x1), Math.truncToInt(finalBoxD.y1));
    if (boxU.x0 >= boxU.x1 || boxU.y0 >= boxU.y1) return BLResultCode.kSuccess;

    return _fillClippedBoxF(ctxImpl, signature, alpha, fetchData, boxU);
  } else {
    final Float64List polyD = _boxPoly;
    polyD[0] = boxD.x0;
    polyD[1] = boxD.y0;
    polyD[2] = boxD.x1;
    polyD[3] = boxD.y0;
    polyD[4] = boxD.x1;
    polyD[5] = boxD.y1;
    polyD[6] = boxD.x0;
    polyD[7] = boxD.y1;
    return _fillUnclippedPolygonD(ctxImpl, signature, alpha, fetchData, polyD,
        4, blRasterContextPreferredFillRule, transform, transformType);
  }
}

BLResult _fillUnclippedBoxD(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, BLBox boxD) {
  return _fillUnclippedBoxDT(ctxImpl, signature, alpha, fetchData, boxD,
      ctxImpl.finalTransformFixed, ctxImpl.finalTransformFixedType);
}

BLResult _fillUnclippedRectI(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, BLRectI rectI) {
  final int rw = rectI.w;
  final int rh = rectI.h;

  if ((ctxImpl.contextFlags & ContextFlags.kInfoIntegralTranslation) == 0) {
    // Clipped out.
    if ((rw <= 0) | (rh <= 0)) return BLResultCode.kSuccess;

    final BLBox boxD = _tmpBoxD
      ..reset(
          rectI.x.toDouble(),
          rectI.y.toDouble(),
          rectI.x.toDouble() + rectI.w.toDouble(),
          rectI.y.toDouble() + rectI.h.toDouble());
    return _fillUnclippedBoxD(ctxImpl, signature, alpha, fetchData, boxD);
  }

  final BLBoxI dstBoxI = _tmpDstBoxI;
  if (!_translateAndClipRectToFillI(ctxImpl, rectI, dstBoxI)) {
    return BLResultCode.kSuccess;
  }

  return _fillClippedBoxA(ctxImpl, signature, alpha, fetchData, dstBoxI);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Unclipped Geometry
// ====================================================================

Float64List _pointsToFloat64List(List<BLPoint> pts) {
  final Float64List out = Float64List(pts.length * 2);
  for (int i = 0; i < pts.length; i++) {
    out[i * 2] = pts[i].x;
    out[i * 2 + 1] = pts[i].y;
  }
  return out;
}

Int32List _pointsToInt32List(List<BLPointI> pts) {
  final Int32List out = Int32List(pts.length * 2);
  for (int i = 0; i < pts.length; i++) {
    out[i * 2] = pts[i].x;
    out[i * 2 + 1] = pts[i].y;
  }
  return out;
}

/// [_pointsToFloat64List] into a scratch list (synchronous render calls).
Float64List _pointsToTmpFloat64List(List<BLPoint> pts) {
  final int n = pts.length * 2;
  if (_tmpPolyD.length < n) _tmpPolyD = Float64List(n);
  final Float64List out = _tmpPolyD;
  for (int i = 0; i < pts.length; i++) {
    final BLPoint p = pts[i];
    out[i * 2] = p.x;
    out[i * 2 + 1] = p.y;
  }
  return out;
}

/// [_pointsToInt32List] into a scratch list (synchronous render calls).
Int32List _pointsToTmpInt32List(List<BLPointI> pts) {
  final int n = pts.length * 2;
  if (_tmpPolyI.length < n) _tmpPolyI = Int32List(n);
  final Int32List out = _tmpPolyI;
  for (int i = 0; i < pts.length; i++) {
    final BLPointI p = pts[i];
    out[i * 2] = p.x;
    out[i * 2 + 1] = p.y;
  }
  return out;
}

BLResult _fillUnclippedGeometry(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, int type, Object? data) {
  // The most common primary geometry operation would be rendering rectangles
  // - so check these first.
  if (type <= BLGeometryType.kRectD) {
    final BLBox temporaryBox;

    if (type == BLGeometryType.kRectI) {
      return _fillUnclippedRectI(
          ctxImpl, signature, alpha, fetchData, data as BLRectI);
    }

    if (type == BLGeometryType.kRectD) {
      final BLRect r = data as BLRect;
      temporaryBox = _tmpBoxD..reset(r.x, r.y, r.x + r.w, r.y + r.h);
    } else if (type == BLGeometryType.kBoxI) {
      final BLBoxI boxI = data as BLBoxI;
      temporaryBox = _tmpBoxD
        ..reset(boxI.x0.toDouble(), boxI.y0.toDouble(), boxI.x1.toDouble(),
            boxI.y1.toDouble());
    } else if (type == BLGeometryType.kNone) {
      return BLResultCode.kSuccess;
    } else {
      temporaryBox = data as BLBox;
    }

    return _fillUnclippedBoxD(
        ctxImpl, signature, alpha, fetchData, temporaryBox);
  }

  if (!ctxImpl.isSync) {
    return _fillUnclippedGeometryAsync(
        ctxImpl, signature, alpha, fetchData, type, data);
  }

  // The most common second geometry operation would be rendering paths.
  if (type != BLGeometryType.kPath) {
    if (type == BLGeometryType.kPolygonI || type == BLGeometryType.kPolylineI) {
      final List<BLPointI> array = data as List<BLPointI>;
      if (array.length < 3) return BLResultCode.kSuccess;

      return _fillUnclippedPolygonI(
          ctxImpl,
          signature,
          alpha,
          fetchData,
          _pointsToTmpInt32List(array),
          array.length,
          ctxImpl.fillRule,
          ctxImpl.finalTransformFixed,
          ctxImpl.finalTransformFixedType);
    }

    if (type == BLGeometryType.kPolygonD || type == BLGeometryType.kPolylineD) {
      final List<BLPoint> array = data as List<BLPoint>;
      if (array.length < 3) return BLResultCode.kSuccess;

      return _fillUnclippedPolygonD(
          ctxImpl,
          signature,
          alpha,
          fetchData,
          _pointsToTmpFloat64List(array),
          array.length,
          ctxImpl.fillRule,
          ctxImpl.finalTransformFixed,
          ctxImpl.finalTransformFixedType);
    }

    final BLPath temporaryPath = ctxImpl.syncWorkData.tmpPath[3];
    temporaryPath.clear();
    final BLResult r = temporaryPath.addGeometry(type, data);
    if (r != BLResultCode.kSuccess) return r;
    data = temporaryPath;
  }

  final BLPath path = data as BLPath;
  if (path.isEmpty) return BLResultCode.kSuccess;

  return _fillUnclippedPath(
      ctxImpl, signature, alpha, fetchData, path, ctxImpl.fillRule);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Unclipped Text
// ================================================================

/// Returns the glyph run of a text render call (shaping text with [font]),
/// or null and the error in [_textResult].
BLGlyphRun? _glyphRunFromTextOp(
    BLRasterContextImpl ctxImpl, BLFont font, int opType, Object data) {
  _textResult = BLResultCode.kSuccess;

  if (opType <= BLTextEncoding.kMaxValue) {
    final int encoding = opType;
    final BLContextTextView view = data as BLContextTextView;

    final BLGlyphBuffer gb = ctxImpl.syncWorkData.glyphBuffer;
    BLResult r = gb.setText(view.data, view.offset, view.size, encoding);
    if (r == BLResultCode.kSuccess) r = font.shape(gb);
    if (r != BLResultCode.kSuccess) {
      _textResult = r;
      return null;
    }
    return gb.glyphRun;
  } else if (opType == BLContextRenderTextOp.kGlyphRun) {
    return data as BLGlyphRun;
  } else {
    _textResult = blMakeError(BLResultCode.kErrorInvalidValue);
    return null;
  }
}

BLResult _textResult = BLResultCode.kSuccess;

BLResult _fillUnclippedText(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPoint origin,
    BLFont font,
    int opType,
    Object data) {
  if (!ctxImpl.isSync) {
    return _unclippedTextAsync(ctxImpl, signature, alpha, fetchData, origin,
        font, opType, data, false);
  }

  final BLGlyphRun? glyphRun = _glyphRunFromTextOp(ctxImpl, font, opType, data);
  if (glyphRun == null) return _textResult;

  if (glyphRun.isEmpty) return BLResultCode.kSuccess;

  final BLPoint originFixed =
      ctxImpl.finalTransformFixed.mapPoint(origin.x, origin.y);
  final WorkData workData = ctxImpl.syncWorkData;

  final BLResult r = addFilledGlyphRunEdges(
      workData, DirectStateAccessor(ctxImpl), originFixed, font, glyphRun);
  if (r != BLResultCode.kSuccess) return r;
  return _fillClippedEdges(
      ctxImpl, signature, alpha, fetchData, BLFillRule.kNonZero);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Mask
// ======================================================

BLResult _fillClippedBoxMaskedA(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLBoxI boxA,
    BLImage mask,
    BLPointI maskOffsetI) {
  if (!ctxImpl.isSync) {
    return _fillClippedBoxMaskedAAsync(
        ctxImpl, signature, alpha, fetchData, boxA, mask, maskOffsetI);
  }

  final DispatchData dispatchData = ctxImpl._dispatchData;

  signature |= FillType.kMask << Signature.kShiftFillType;
  final BLResult r =
      _ensureFetchAndDispatchData(ctxImpl, signature, fetchData, dispatchData);
  if (r != BLResultCode.kSuccess) return r;

  final RenderCommandFillBoxMaskA payload = ctxImpl._boxMaskPayload;
  payload.maskImageI = ImageInternal.getImpl(mask);
  payload.maskOffsetI.resetTo(maskOffsetI);
  payload.boxI.resetTo(boxA);
  return cmd_proc_sync.fillBoxMaskedA(ctxImpl.syncWorkData, dispatchData, alpha,
      payload, fetchData.getPipelineData());
}

// bl::RasterEngine - ContextImpl - Internals - Stroke Unclipped Path
// ==================================================================

BLResult _strokeUnclippedPath(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPoint originFixed,
    BLPath path) {
  if (!ctxImpl.isSync) {
    return _strokeUnclippedPathAsync(
        ctxImpl, signature, alpha, fetchData, originFixed, path);
  }

  final WorkData workData = ctxImpl.syncWorkData;
  final BLResult r = addStrokedPathEdges(
      workData, DirectStateAccessor(ctxImpl), originFixed, path);
  if (r != BLResultCode.kSuccess) return r;

  return _fillClippedEdges(
      ctxImpl, signature, alpha, fetchData, BLFillRule.kNonZero);
}

// bl::RasterEngine - ContextImpl - Internals - Stroke Unclipped Geometry
// ======================================================================

BLResult _strokeUnclippedGeometry(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, int type, Object? data) {
  if (!ctxImpl.isSync) {
    return _strokeUnclippedGeometryAsync(
        ctxImpl, signature, alpha, fetchData, type, data);
  }

  final WorkData workData = ctxImpl.syncWorkData;
  BLPath path;

  if (type != BLGeometryType.kPath) {
    path = workData.tmpPath[3];
    path.clear();
    final BLResult r = path.addGeometry(type, data);
    if (r != BLResultCode.kSuccess) return r;
  } else {
    path = data as BLPath;
  }

  final BLPoint originFixed =
      BLPoint(ctxImpl.finalTransformFixed.m20, ctxImpl.finalTransformFixed.m21);
  final BLResult r = addStrokedPathEdges(
      workData, DirectStateAccessor(ctxImpl), originFixed, path);
  if (r != BLResultCode.kSuccess) return r;

  return _fillClippedEdges(
      ctxImpl, signature, alpha, fetchData, BLFillRule.kNonZero);
}

// bl::RasterEngine - ContextImpl - Internals - Stroke Unclipped Text
// ==================================================================

BLResult _strokeUnclippedText(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPoint origin,
    BLFont font,
    int opType,
    Object data) {
  if (!ctxImpl.isSync) {
    return _unclippedTextAsync(
        ctxImpl, signature, alpha, fetchData, origin, font, opType, data, true);
  }

  final BLGlyphRun? glyphRun = _glyphRunFromTextOp(ctxImpl, font, opType, data);
  if (glyphRun == null) return _textResult;

  if (glyphRun.isEmpty) return BLResultCode.kSuccess;

  final BLPoint originFixed =
      ctxImpl.finalTransformFixed.mapPoint(origin.x, origin.y);
  final WorkData workData = ctxImpl.syncWorkData;

  final BLResult r = addStrokedGlyphRunEdges(
      workData, DirectStateAccessor(ctxImpl), originFixed, font, glyphRun);
  if (r != BLResultCode.kSuccess) return r;
  return _fillClippedEdges(
      ctxImpl, signature, alpha, fetchData, BLFillRule.kNonZero);
}

// bl::RasterEngine - ContextImpl - Frontend - Clear All & Clear Rect
// ==================================================================

BLResult _clearAllImpl(BLRasterContextImpl ctxImpl) {
  if (!_resolveClearOp(ctxImpl, ContextFlags.kNoClearOpAll)) {
    return BLResultCode.kSuccess;
  }
  return _fillAll(
      ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha, ctxImpl._dsFetchData!);
}

BLResult _clearRectIImpl(BLRasterContextImpl ctxImpl, BLRectI rect) {
  if (!_resolveClearOp(ctxImpl, ContextFlags.kNoClearOp)) {
    return BLResultCode.kSuccess;
  }
  return _fillUnclippedRectI(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
      ctxImpl._dsFetchData!, rect);
}

BLResult _clearRectDImpl(BLRasterContextImpl ctxImpl, BLRect rect) {
  if (!_resolveClearOp(ctxImpl, ContextFlags.kNoClearOp)) {
    return BLResultCode.kSuccess;
  }
  final BLBox boxD = _tmpBoxD
    ..reset(rect.x, rect.y, rect.x + rect.w, rect.y + rect.h);
  return _fillUnclippedBoxD(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
      ctxImpl._dsFetchData!, boxD);
}

// bl::RasterEngine - ContextImpl - Frontend - Render Call Dispatching
// ===================================================================
//
// Every frontend render call has three variants - implicit style (the
// style of the slot), explicit solid color (`rgba32`) and explicit style
// (`ext`); the frontend functions take the style as null (implicit), an
// `int` (rgba32) or a [BLObjectCore]. [_resolveOp] runs the matching
// `BL_CONTEXT_RESOLVE_*_OP()` - if it returns false the render call returns
// [BLRasterContextImpl._bailOut], otherwise the resolved dispatch info is in
// the context (`finalize_explicit_op<kSync>()` just returns the result).

bool _resolveOp(
    BLRasterContextImpl ctxImpl,
    int implicitNopFlags,
    int explicitNopFlags,
    int slot,
    Object? style,
    bool bail,
    BLResult bailResult) {
  ctxImpl._explicitFetchData = null;
  if (style == null) {
    if (_resolveImplicitStyleOp(ctxImpl, implicitNopFlags, slot, bail)) {
      return true;
    }
    ctxImpl._bailOut = bailResult;
    return false;
  }

  if (style is int) {
    if (_resolveExplicitSolidOp(ctxImpl, explicitNopFlags, slot, style, bail)) {
      return true;
    }
    ctxImpl._bailOut = bailResult;
    return false;
  }

  final int r = _resolveExplicitStyleOp(
      ctxImpl, explicitNopFlags, slot, style as BLObjectCore, bail, bailResult);
  if (r == _kProceed) return true;
  ctxImpl._bailOut = r;
  return false;
}

// bl::RasterEngine - ContextImpl - Frontend - Fill All
// ====================================================

BLResult _fillAllImpl(BLRasterContextImpl ctxImpl, Object? style) {
  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoFillOpAllImplicit,
      ContextFlags.kNoFillOpAllExplicit,
      BLContextStyleSlot.kFill,
      style,
      false,
      BLResultCode.kSuccess)) {
    return ctxImpl._bailOut;
  }
  return _finalizeExplicitOp(
      ctxImpl,
      _fillAll(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!));
}

// bl::RasterEngine - ContextImpl - Frontend - Fill Rect
// =====================================================

BLResult _fillRectIImpl(
    BLRasterContextImpl ctxImpl, BLRectI rect, Object? style) {
  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoFillOpImplicit,
      ContextFlags.kNoFillOpExplicit,
      BLContextStyleSlot.kFill,
      style,
      false,
      BLResultCode.kSuccess)) {
    return ctxImpl._bailOut;
  }
  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedRectI(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, rect));
}

BLResult _fillRectDImpl(
    BLRasterContextImpl ctxImpl, BLRect rect, Object? style) {
  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoFillOpImplicit,
      ContextFlags.kNoFillOpExplicit,
      BLContextStyleSlot.kFill,
      style,
      false,
      BLResultCode.kSuccess)) {
    return ctxImpl._bailOut;
  }
  final BLBox boxD = _tmpBoxD
    ..reset(rect.x, rect.y, rect.x + rect.w, rect.y + rect.h);
  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedBoxD(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, boxD));
}

// bl::RasterEngine - ContextImpl - Frontend - Fill Path
// =====================================================

BLResult _fillPathDImpl(
    BLRasterContextImpl ctxImpl, BLPoint origin, BLPath path, Object? style) {
  final bool bail = path.isEmpty;
  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoFillOpImplicit,
      ContextFlags.kNoFillOpExplicit,
      BLContextStyleSlot.kFill,
      style,
      bail,
      BLResultCode.kSuccess)) {
    return ctxImpl._bailOut;
  }
  final BLPoint originFixed =
      ctxImpl.finalTransformFixed.mapPoint(origin.x, origin.y);
  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedPathWithOrigin(
          ctxImpl,
          ctxImpl._diSignature,
          ctxImpl._diAlpha,
          ctxImpl._dsFetchData!,
          originFixed,
          path,
          ctxImpl.fillRule));
}

// bl::RasterEngine - ContextImpl - Frontend - Fill Geometry
// =========================================================

BLResult _fillGeometryImpl(
    BLRasterContextImpl ctxImpl, int type, Object? data, Object? style) {
  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoFillOpImplicit,
      ContextFlags.kNoFillOpExplicit,
      BLContextStyleSlot.kFill,
      style,
      false,
      BLResultCode.kSuccess)) {
    return ctxImpl._bailOut;
  }
  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedGeometry(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, type, data));
}

// bl::RasterEngine - ContextImpl - Frontend - Fill Text
// =====================================================

BLResult _fillTextOpDImpl(BLRasterContextImpl ctxImpl, BLPoint origin,
    BLFont font, int opType, Object opData, Object? style) {
  final bool bail = !font.isValid;
  final BLResult bailResult = bail
      ? blMakeError(BLResultCode.kErrorFontNotInitialized)
      : BLResultCode.kSuccess;

  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoFillOpImplicit,
      ContextFlags.kNoFillOpExplicit,
      BLContextStyleSlot.kFill,
      style,
      bail,
      bailResult)) {
    return ctxImpl._bailOut;
  }
  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedText(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, origin, font, opType, opData));
}

// bl::RasterEngine - ContextImpl - Frontend - Fill Mask
// =====================================================

BLResult _fillUnclippedMaskD(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPoint dst,
    BLImage mask,
    BLRectI maskRect) {
  if (ctxImpl.finalTransformType <= BLTransformType.kTranslate) {
    final double startX = dst.x * ctxImpl.finalTransformFixed.m00 +
        ctxImpl.finalTransformFixed.m20;
    final double startY = dst.y * ctxImpl.finalTransformFixed.m11 +
        ctxImpl.finalTransformFixed.m21;

    final BLBox dstBoxD = BLBox(
        _maxD(startX, ctxImpl.finalClipBoxFixedD.x0),
        _maxD(startY, ctxImpl.finalClipBoxFixedD.y0),
        _minD(startX + maskRect.w.toDouble() * ctxImpl.finalTransformFixed.m00,
            ctxImpl.finalClipBoxFixedD.x1),
        _minD(startY + maskRect.h.toDouble() * ctxImpl.finalTransformFixed.m11,
            ctxImpl.finalClipBoxFixedD.y1));

    // Clipped out, invalid coordinates, or empty `mask_area`.
    if (!((dstBoxD.x0 < dstBoxD.x1) & (dstBoxD.y0 < dstBoxD.y1))) {
      return BLResultCode.kSuccess;
    }

    final int startFx = Math.floorToInt64(startX);
    final int startFy = Math.floorToInt64(startY);

    final BLBoxI dstBoxU = BLBoxI(
        Math.truncToInt(dstBoxD.x0),
        Math.truncToInt(dstBoxD.y0),
        Math.truncToInt(dstBoxD.x1),
        Math.truncToInt(dstBoxD.y1));

    if (((startFx | startFy) & ctxImpl.renderTargetInfo.fpMaskI) == 0) {
      // Pixel aligned mask.
      final int fpShiftI = ctxImpl.renderTargetInfo.fpShiftI;
      final int fpMaskI = ctxImpl.renderTargetInfo.fpMaskI;
      final int x0 = dstBoxU.x0 >> fpShiftI;
      final int y0 = dstBoxU.y0 >> fpShiftI;
      final int x1 = (dstBoxU.x1 + fpMaskI) >> fpShiftI;
      final int y1 = (dstBoxU.y1 + fpMaskI) >> fpShiftI;

      final int tx = (startFx >> fpShiftI).toSigned(32);
      final int ty = (startFy >> fpShiftI).toSigned(32);

      maskRect.x += x0 - tx;
      maskRect.y += y0 - ty;
      maskRect.w = x1 - x0;
      maskRect.h = y1 - y0;

      // Pixel aligned fill with a pixel aligned mask.
      if (isBoxAligned24x8(dstBoxU)) {
        return _fillClippedBoxMaskedA(ctxImpl, signature, alpha, fetchData,
            BLBoxI(x0, y0, x1, y1), mask, BLPointI(maskRect.x, maskRect.y));
      }

      // TODO: [Rendering Context] Masking support.
    } else {
      // TODO: [Rendering Context] Masking support.
    }
  }

  return blMakeError(BLResultCode.kErrorNotImplemented);
}

BLResult _fillMaskDImpl(BLRasterContextImpl ctxImpl, BLPoint origin,
    BLImage mask, BLRectI? maskArea, Object? style) {
  assert(mask.d.isImage);

  final BLRectI maskRect = BLRectI();
  final BLResult bailResult =
      _checkImageArea(maskRect, ImageInternal.getImpl(mask), maskArea);
  final bool bail = bailResult != BLResultCode.kSuccess;

  // NOTE: Upstream uses `kNoFillOpImplicit` for all three variants.
  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoFillOpImplicit,
      ContextFlags.kNoFillOpImplicit,
      BLContextStyleSlot.kFill,
      style,
      bail,
      bailResult)) {
    return ctxImpl._bailOut;
  }
  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedMaskD(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, origin, mask, maskRect));
}

BLResult _fillMaskIImpl(BLRasterContextImpl ctxImpl, BLPointI origin,
    BLImage mask, BLRectI? maskArea, Object? style) {
  assert(mask.d.isImage);

  if ((ctxImpl.contextFlags & ContextFlags.kInfoIntegralTranslation) == 0) {
    final BLPoint originD = BLPoint(origin.x.toDouble(), origin.y.toDouble());
    return _fillMaskDImpl(ctxImpl, originD, mask, maskArea, style);
  }

  final BLImagePrivateImpl maskImpl = ImageInternal.getImpl(mask);

  final BLBoxI dstBox = BLBoxI();
  final BLPointI srcOffset = BLPointI();

  final bool bail = !_translateAndClipRectToBlitI(
      ctxImpl, origin, maskArea, maskImpl.size, dstBox, srcOffset);
  final BLResult bailResult = _blitResult;

  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoFillOpImplicit,
      ContextFlags.kNoFillOpImplicit,
      BLContextStyleSlot.kFill,
      style,
      bail,
      bailResult)) {
    return ctxImpl._bailOut;
  }
  return _finalizeExplicitOp(
      ctxImpl,
      _fillClippedBoxMaskedA(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, dstBox, mask, srcOffset));
}

// bl::RasterEngine - ContextImpl - Frontend - Stroke Geometry
// ===========================================================

BLResult _strokeGeometryImpl(
    BLRasterContextImpl ctxImpl, int type, Object? data, Object? style) {
  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoStrokeOpImplicit,
      ContextFlags.kNoStrokeOpExplicit,
      BLContextStyleSlot.kStroke,
      style,
      false,
      BLResultCode.kSuccess)) {
    return ctxImpl._bailOut;
  }
  return _finalizeExplicitOp(
      ctxImpl,
      _strokeUnclippedGeometry(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, type, data));
}

// bl::RasterEngine - ContextImpl - Frontend - Stroke Path
// =======================================================

BLResult _strokePathDImpl(
    BLRasterContextImpl ctxImpl, BLPoint origin, BLPath path, Object? style) {
  final bool bail = path.isEmpty;
  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoStrokeOpImplicit,
      ContextFlags.kNoStrokeOpExplicit,
      BLContextStyleSlot.kStroke,
      style,
      bail,
      BLResultCode.kSuccess)) {
    return ctxImpl._bailOut;
  }
  final BLPoint originFixed =
      ctxImpl.finalTransformFixed.mapPoint(origin.x, origin.y);
  return _finalizeExplicitOp(
      ctxImpl,
      _strokeUnclippedPath(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, originFixed, path));
}

// bl::RasterEngine - ContextImpl - Frontend - Stroke Text
// =======================================================

BLResult _strokeTextOpDImpl(BLRasterContextImpl ctxImpl, BLPoint origin,
    BLFont font, int opType, Object opData, Object? style) {
  final bool bail = !font.isValid;
  final BLResult bailResult = bail
      ? blMakeError(BLResultCode.kErrorFontNotInitialized)
      : BLResultCode.kSuccess;

  if (!_resolveOp(
      ctxImpl,
      ContextFlags.kNoStrokeOpImplicit,
      ContextFlags.kNoStrokeOpExplicit,
      BLContextStyleSlot.kStroke,
      style,
      bail,
      bailResult)) {
    return ctxImpl._bailOut;
  }
  return _finalizeExplicitOp(
      ctxImpl,
      _strokeUnclippedText(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, origin, font, opType, opData));
}

// bl::RasterEngine - ContextImpl - Frontend - Blit Image
// ======================================================

BLResult _blitImageDImpl(BLRasterContextImpl ctxImpl, BLPoint origin,
    BLImage img, BLRectI? imgArea) {
  assert(img.d.isImage);

  final BLImagePrivateImpl imageImpl = ImageInternal.getImpl(img);

  final BLPoint dst = BLPoint(origin.x, origin.y);
  final BLRectI srcRect = BLRectI();

  final BLResult bailResult = _checkImageArea(srcRect, imageImpl, imgArea);
  final bool bail = bailResult != BLResultCode.kSuccess;
  if (!_resolveBlitOp(
      ctxImpl, ContextFlags.kNoBlitFlags, imageImpl.format, bail)) {
    return bailResult;
  }

  final RenderFetchData fetchData = _blitFetchData(ctxImpl);
  BLBox finalBox;

  if (ctxImpl._resolvedFlags == ContextFlags.kNoFlagsSet) {
    final int imgBytesPerPixel = imageImpl.depth ~/ 8;

    if (!ctxImpl.isSync) {
      fetchData.initStyleObjectAndDestroyFunc(img, _destroyFetchDataImage);
    }

    if (ctxImpl.finalTransformType <= BLTransformType.kTranslate) {
      final double startX = dst.x * ctxImpl.finalTransformFixed.m00 +
          ctxImpl.finalTransformFixed.m20;
      final double startY = dst.y * ctxImpl.finalTransformFixed.m11 +
          ctxImpl.finalTransformFixed.m21;

      final double dx0 = _maxD(startX, ctxImpl.finalClipBoxFixedD.x0);
      final double dy0 = _maxD(startY, ctxImpl.finalClipBoxFixedD.y0);
      final double dx1 = _minD(
          startX + srcRect.w.toDouble() * ctxImpl.finalTransformFixed.m00,
          ctxImpl.finalClipBoxFixedD.x1);
      final double dy1 = _minD(
          startY + srcRect.h.toDouble() * ctxImpl.finalTransformFixed.m11,
          ctxImpl.finalClipBoxFixedD.y1);

      // Clipped out, invalid coordinates, or empty `img_area`.
      if (!((dx0 < dx1) & (dy0 < dy1))) return BLResultCode.kSuccess;

      final int ix0 = Math.truncToInt(dx0);
      final int iy0 = Math.truncToInt(dy0);
      final int ix1 = Math.truncToInt(dx1);
      final int iy1 = Math.truncToInt(dy1);

      // Clipped out - this is required as the difference between x0 & x1
      // and y0 & y1 could be smaller than our fixed point.
      if (!((ix0 < ix1) & (iy0 < iy1))) return BLResultCode.kSuccess;

      final int startFx = Math.floorToInt64(startX);
      final int startFy = Math.floorToInt64(startY);

      if (((startFx | startFy) & ctxImpl.renderTargetInfo.fpMaskI) == 0) {
        // Pixel aligned blit. At this point we still don't know whether the
        // area where the pixels will be composited is aligned, but we know
        // for sure that the pixels of `src` image don't require any
        // interpolation.
        final int fpShiftI = ctxImpl.renderTargetInfo.fpShiftI;
        final int fpMaskI = ctxImpl.renderTargetInfo.fpMaskI;
        final int x0 = ix0 >> fpShiftI;
        final int y0 = iy0 >> fpShiftI;
        final int x1 = (ix1 + fpMaskI) >> fpShiftI;
        final int y1 = (iy1 + fpMaskI) >> fpShiftI;

        final int tx = (startFx >> fpShiftI).toSigned(32);
        final int ty = (startFy >> fpShiftI).toSigned(32);

        srcRect.x += x0 - tx;
        srcRect.y += y0 - ty;
        srcRect.w = x1 - x0;
        srcRect.h = y1 - y0;

        fetchData.initImageSource(imageImpl, srcRect);
        fetchData.setupPatternBlit(x0, y0);
      } else {
        fetchData.initImageSource(imageImpl, srcRect);
        fetchData.setupPatternFxFy(blRasterContextPreferredBlitExtend,
            ctxImpl.hints.patternQuality, imgBytesPerPixel, startFx, startFy);
      }

      _prepareNonSolidFetch(ctxImpl, fetchData);
      return _finalizeExplicitOp(
          ctxImpl,
          _fillClippedBoxF(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
              ctxImpl._dsFetchData!, BLBoxI(ix0, iy0, ix1, iy1)));
    }

    final BLMatrix2D ft = ctxImpl.finalTransform.copy();
    ft.translate(dst.x, dst.y);

    fetchData.initImageSource(imageImpl, srcRect);
    if (!fetchData.setupPatternAffine(blRasterContextPreferredBlitExtend,
        ctxImpl.hints.patternQuality, imgBytesPerPixel, ft)) {
      return BLResultCode.kSuccess;
    }

    _prepareNonSolidFetch(ctxImpl, fetchData);
    finalBox = BLBox(dst.x, dst.y, dst.x + srcRect.w.toDouble(),
        dst.y + srcRect.h.toDouble());
  } else {
    _prepareOverriddenFetch(ctxImpl, ctxImpl._resolvedFlags);
    finalBox = BLBox(dst.x, dst.y, dst.x + srcRect.w.toDouble(),
        dst.y + srcRect.h.toDouble());
  }

  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedBoxD(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, finalBox));
}

BLResult _blitImageIImpl(BLRasterContextImpl ctxImpl, BLPointI origin,
    BLImage img, BLRectI? imgArea) {
  assert(img.d.isImage);

  final BLImagePrivateImpl imageImpl = ImageInternal.getImpl(img);

  if ((ctxImpl.contextFlags & ContextFlags.kInfoIntegralTranslation) == 0) {
    final BLPoint originD = BLPoint(origin.x.toDouble(), origin.y.toDouble());
    return _blitImageDImpl(ctxImpl, originD, img, imgArea);
  }

  final BLBoxI dstBox = _tmpBlitBoxI;
  final BLPointI srcOffset = _tmpBlitOffsetI;

  final bool bail = !_translateAndClipRectToBlitI(
      ctxImpl, origin, imgArea, imageImpl.size, dstBox, srcOffset);
  final BLResult bailResult = _blitResult;

  if (!_resolveBlitOp(
      ctxImpl, ContextFlags.kNoBlitFlags, imageImpl.format, bail)) {
    return bailResult;
  }

  final RenderFetchData fetchData = _blitFetchData(ctxImpl);

  if (ctxImpl._resolvedFlags == ContextFlags.kNoFlagsSet) {
    if (!ctxImpl.isSync) {
      fetchData.initStyleObjectAndDestroyFunc(img, _destroyFetchDataImage);
    }
    fetchData.initImageSource(
        imageImpl,
        _tmpBlitRectI
          ..reset(srcOffset.x, srcOffset.y, dstBox.x1 - dstBox.x0,
              dstBox.y1 - dstBox.y0));
    fetchData.setupPatternBlit(dstBox.x0, dstBox.y0);

    _prepareNonSolidFetch(ctxImpl, fetchData);
  } else {
    _prepareOverriddenFetch(ctxImpl, ctxImpl._resolvedFlags);
  }

  return _finalizeExplicitOp(
      ctxImpl,
      _fillClippedBoxA(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, dstBox));
}

// bl::RasterEngine - ContextImpl - Frontend - Blit Scaled Image
// =============================================================

BLResult _blitScaledImageDImpl(
    BLRasterContextImpl ctxImpl, BLRect rect, BLImage img, BLRectI? imgArea) {
  assert(img.d.isImage);

  final BLImagePrivateImpl imageImpl = ImageInternal.getImpl(img);

  final BLRectI srcRect = BLRectI();
  final BLResult r = _checkImageArea(srcRect, imageImpl, imgArea);
  if (r != BLResultCode.kSuccess) return r;

  // OPTIMIZATION: Don't go over all the transformations if the destination
  // and source rects have the same size.
  if (rect.w == srcRect.w.toDouble() && rect.h == srcRect.h.toDouble()) {
    return _blitImageDImpl(ctxImpl, BLPoint(rect.x, rect.y), img, imgArea);
  }

  if (!_resolveBlitOp(
      ctxImpl, ContextFlags.kNoBlitFlags, imageImpl.format, false)) {
    return BLResultCode.kSuccess;
  }

  final RenderFetchData fetchData = _blitFetchData(ctxImpl);

  final BLBox finalBox =
      BLBox(rect.x, rect.y, rect.x + rect.w, rect.y + rect.h);
  if (ctxImpl._resolvedFlags == ContextFlags.kNoFlagsSet) {
    if (!ctxImpl.isSync) {
      fetchData.initStyleObjectAndDestroyFunc(img, _destroyFetchDataImage);
    }
    final BLMatrix2D ft = BLMatrix2D(rect.w / srcRect.w.toDouble(), 0.0, 0.0,
        rect.h / srcRect.h.toDouble(), rect.x, rect.y);
    multiply(ft, ft, ctxImpl.finalTransform);

    final int imgBytesPerPixel = imageImpl.depth ~/ 8;
    fetchData.initImageSource(imageImpl, srcRect);

    if (!fetchData.setupPatternAffine(blRasterContextPreferredBlitExtend,
        ctxImpl.hints.patternQuality, imgBytesPerPixel, ft)) {
      return BLResultCode.kSuccess;
    }

    _prepareNonSolidFetch(ctxImpl, fetchData);
  } else {
    _prepareOverriddenFetch(ctxImpl, ctxImpl._resolvedFlags);
  }

  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedBoxD(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, finalBox));
}

BLResult _blitScaledImageIImpl(
    BLRasterContextImpl ctxImpl, BLRectI rect, BLImage img, BLRectI? imgArea) {
  assert(img.d.isImage);

  final BLImagePrivateImpl imageImpl = ImageInternal.getImpl(img);

  final BLRectI srcRect = BLRectI();
  final BLResult r = _checkImageArea(srcRect, imageImpl, imgArea);
  if (r != BLResultCode.kSuccess) return r;

  // OPTIMIZATION: Don't go over all the transformations if the destination
  // and source rects have the same size.
  if (rect.w == srcRect.w && rect.h == srcRect.h) {
    return _blitImageIImpl(ctxImpl, BLPointI(rect.x, rect.y), img, imgArea);
  }

  if (!_resolveBlitOp(
      ctxImpl, ContextFlags.kNoBlitFlags, imageImpl.format, false)) {
    return BLResultCode.kSuccess;
  }

  final RenderFetchData fetchData = _blitFetchData(ctxImpl);

  final BLBox finalBox = BLBox(
      rect.x.toDouble(),
      rect.y.toDouble(),
      rect.x.toDouble() + rect.w.toDouble(),
      rect.y.toDouble() + rect.h.toDouble());
  if (ctxImpl._resolvedFlags == ContextFlags.kNoFlagsSet) {
    if (!ctxImpl.isSync) {
      fetchData.initStyleObjectAndDestroyFunc(img, _destroyFetchDataImage);
    }
    final BLMatrix2D transform = BLMatrix2D(
        rect.w.toDouble() / srcRect.w.toDouble(),
        0.0,
        0.0,
        rect.h.toDouble() / srcRect.h.toDouble(),
        rect.x.toDouble(),
        rect.y.toDouble());
    multiply(transform, transform, ctxImpl.finalTransform);

    final int imgBytesPerPixel = imageImpl.depth ~/ 8;
    fetchData.initImageSource(imageImpl, srcRect);
    if (!fetchData.setupPatternAffine(blRasterContextPreferredBlitExtend,
        ctxImpl.hints.patternQuality, imgBytesPerPixel, transform)) {
      return BLResultCode.kSuccess;
    }

    _prepareNonSolidFetch(ctxImpl, fetchData);
  } else {
    _prepareOverriddenFetch(ctxImpl, ctxImpl._resolvedFlags);
  }

  return _finalizeExplicitOp(
      ctxImpl,
      _fillUnclippedBoxD(ctxImpl, ctxImpl._diSignature, ctxImpl._diAlpha,
          ctxImpl._dsFetchData!, finalBox));
}

// bl::RasterEngine - ContextImpl - Attach & Detach
// ================================================

int _calculateBandHeight(
    int format, BLSizeI size, BLContextCreateInfo options) {
  // TODO: [Rendering Context] We should use the format and calculate how
  // many bytes are used by raster storage per band.

  // Maximum band height we start at is 64, then decrease to 16.
  const int kMinBandHeight = 8;
  const int kMaxBandHeight = 64;

  int bandHeight = kMaxBandHeight;

  // TODO: [Rendering Context] We should read this number from the CPU and
  // adjust.
  const int cacheSizeLimit = 1024 * 256;
  int pixelCount = (size.w & 0xFFFFFFFF) * bandHeight;

  do {
    final int cellStorage = pixelCount * 4;
    if (cellStorage <= cacheSizeLimit) break;

    bandHeight >>= 1;
    pixelCount >>= 1;
  } while (bandHeight > kMinBandHeight);

  final int threadCount = options.threadCount;
  if (bandHeight > kMinBandHeight && threadCount > 1) {
    int bandHeightShift = _ctz(bandHeight);
    final int minimumBandCount = threadCount;

    do {
      final int bandCount =
          ((size.h & 0xFFFFFFFF) + bandHeight - 1) >> bandHeightShift;
      if (bandCount >= minimumBandCount) break;

      bandHeight >>= 1;
      bandHeightShift--;
    } while (bandHeight > kMinBandHeight);
  }

  return bandHeight;
}

int _ctz(int x) => (x & -x).bitLength - 1;

int _clz32(int x) => 32 - (x & 0xFFFFFFFF).bitLength;

int _calculateCommandQuantizationShift(int bandHeight, int bandCount) {
  final int bandQuantization = _ctz(bandHeight);
  final int coordinateQuantization =
      _maxI(32 - _clz32(bandHeight * bandCount), 8) - 8;

  // We should never quantize to less than a band height.
  return _maxI(bandQuantization, coordinateQuantization);
}

/// The native band phase when the context should use it (mode B,
/// [BLContextThreadingBackend]): JIT pipelines, a host with the generated
/// band phase and native threads.
NativeBandCode? _nativeBandCodeFor(
    BLContextCreateInfo options, PipeRuntime? pipeRuntime) {
  final int backend = options.threadingBackend;
  if (backend != BLContextThreadingBackend.kNativeThreads &&
      backend != BLContextThreadingBackend.kHybrid &&
      !(backend == BLContextThreadingBackend.kAuto && nativeThreadsByDefault)) {
    return null;
  }
  if (pipeRuntime is! PipeDynamicRuntime) return null;
  if (!const BLNativeThreadBackend().isAvailable) return null;
  return NativeBandCode.instance;
}

/// Whether the native band phase gets its jobs processed by worker
/// isolates too (variant B2): [BLContextThreadingBackend.kHybrid], or
/// [BLContextThreadingBackend.kAuto] when [hybridByDefault] and the global
/// thread pool has running (warmed-up) isolates.
bool _hybridFor(BLContextCreateInfo options) {
  final int backend = options.threadingBackend;
  if (backend == BLContextThreadingBackend.kHybrid) return true;
  return backend == BLContextThreadingBackend.kAuto &&
      hybridByDefault &&
      (options.flags & BLContextCreateFlags.kIsolatedThreadPool) == 0 &&
      blThreadPoolGlobal().pooledThreadCount() > 0;
}

/// Whether [BLContextThreadingBackend.kAuto] selects native threads.
bool nativeThreadsByDefault = true;

/// Whether [BLContextThreadingBackend.kAuto] selects variant B2 (hybrid)
/// when worker isolates are warmed up (see [_hybridFor]).
bool hybridByDefault = true;

BLResult _attach(
    BLRasterContextImpl ctxImpl, BLImage image, BLContextCreateInfo options) {
  final int format = ImageInternal.getImpl(image).format;
  final BLSizeI size = ImageInternal.getImpl(image).size.copy();

  // TODO: [Rendering Context] Hardcoded for 8bpc.
  const int targetComponentType = RenderTargetInfo.kPixelComponentUInt8;

  final int bandHeight = _calculateBandHeight(format, size, options);
  final int bandCount =
      ((size.h & 0xFFFFFFFF) + bandHeight - 1) >> _ctz(bandHeight);
  final int commandQuantizationShift =
      _calculateCommandQuantizationShift(bandHeight, bandCount);

  // Initialization.
  BLResult result = BLResultCode.kSuccess;
  PipeRuntime? pipeRuntime;
  ctxImpl.renderingMode = RenderingMode.kSync;

  // Not a real loop, just a scope we can escape early via 'break'.
  do {
    // Step 1: Initialize edge storage of the sync worker.
    result = ctxImpl.syncWorkData
        .initBandData(bandHeight, bandCount, commandQuantizationShift);
    if (result != BLResultCode.kSuccess) break;

    // Step 2: Initialize the thread manager if multi-threaded rendering is
    // enabled.
    //
    // NOTE: Done after step 5 in the port: workers need the pixels of the
    // mutable destination in native memory (a destination created from
    // external Dart data renders synchronously).

    // Step 3: Initialize pipeline runtime (JIT or fixed).
    //
    // The JIT runtime is available on x86-64 and AArch64 hosts
    // (`PipeDynamicRuntime.isAvailable`); elsewhere the static runtime is
    // used, as in upstream builds without JIT.
    if ((options.flags & BLContextCreateFlags.kDisableJit) == 0 &&
        PipeDynamicRuntime.isAvailable) {
      pipeRuntime = PipeDynamicRuntime.global;

      if ((options.flags & BLContextCreateFlags.kIsolatedJitRuntime) != 0) {
        // Create an isolated `BLPipeGenRuntime` if specified. It will be
        // used to store all functions generated during the rendering and
        // will be destroyed together with the context.
        final PipeDynamicRuntime isolatedRT =
            PipeDynamicRuntime(PipeRuntimeFlags.kIsolated);

        // Enable logger if required.
        if ((options.flags & BLContextCreateFlags.kIsolatedJitLogging) != 0) {
          isolatedRT.setLoggerEnabled(true);
        }

        // Feature restrictions are related to JIT compiler - it allows us to
        // test the code generated by JIT with less features than the
        // current CPU has, to make sure that we support older hardware or to
        // compare between implementations.
        if ((options.flags & BLContextCreateFlags.kOverrideCpuFeatures) != 0) {
          isolatedRT.restrictFeatures(options.cpuFeatures);
        }

        pipeRuntime = isolatedRT;
      }
    }

    pipeRuntime ??= PipeStaticRuntime.global;

    // Step 5: Make the destination image mutable.
    result = image.makeMutable(ctxImpl.dstData);
    if (result != BLResultCode.kSuccess) break;

    // Step 2 (see above).
    final Uint8List? pixels = ctxImpl.dstData.pixelData;
    if (options.threadCount != 0 &&
        pixels != null &&
        NativeMemory.isNative(pixels)) {
      final WorkerManager mgr = ctxImpl.workerMgr ??= WorkerManager();
      ctxImpl.workerMgrInitialized = true;
      final NativeBandCode? nativeBandCode =
          _nativeBandCodeFor(options, pipeRuntime);
      result = mgr.init(
          options,
          bandHeight,
          bandCount,
          commandQuantizationShift,
          pipeRuntime is PipeDynamicRuntime,
          ctxImpl.syncWorkData.accumulateError,
          nativeBandCode: nativeBandCode,
          hybrid: nativeBandCode != null && _hybridFor(options),
          pipelined: options.pipelinedBatches);
      if (result != BLResultCode.kSuccess) break;

      if (mgr.isActive) ctxImpl.renderingMode = RenderingMode.kAsync;
    }
  } while (false);

  // Handle a possible initialization failure.
  if (result != BLResultCode.kSuccess) {
    // If we failed we don't want the pipeline runtime associated with the
    // context so we simply destroy it and pretend like nothing happened.
    if (pipeRuntime != null &&
        (pipeRuntime.runtimeFlags & PipeRuntimeFlags.kIsolated) != 0) {
      pipeRuntime.destroy();
    }
    return result;
  }

  ctxImpl.contextFlags = ContextFlags.kInfoIntegralTranslation;

  // Increase `writer_count` of the image, will be decreased by `detach()`.
  final BLImagePrivateImpl imageImpl = ImageInternal.getImpl(image);
  imageImpl.writerCount++;
  ctxImpl.dstImage.d.copyFrom(image.d);

  // Initialize the pipeline runtime and pipeline lookup cache.
  ctxImpl.pipeProvider.init(pipeRuntime!);
  ctxImpl.pipeLookupCache.reset();

  // Initialize the sync work data.
  ctxImpl.syncWorkData.initContextData(ctxImpl.dstData, options.pixelOrigin);

  // Step 4 (moved after the context data, the zero buffer size depends on
  // the destination width): allocate zeroed memory for the user thread
  // (worker threads allocate their own).
  ctxImpl.syncWorkData.ensureZeroBuffer();

  ctxImpl._lastJitSignature = -1;
  ctxImpl.sharedFillState = 0;
  ctxImpl.sharedStrokeState = 0;
  ctxImpl._explicitFetchData = null;

  if (!ctxImpl.isSync) {
    // The user thread is worker 0, its edges are in slice 0 of the region.
    final WorkerManager mgr = ctxImpl.workerMgr!;
    ctxImpl.syncWorkData.synchronization = mgr.synchronization;
    ctxImpl.syncWorkData.workZone
        .useRegion(mgr.regionView!, 0, mgr.sliceWords, mgr.region);
    ctxImpl._worker0 = WorkerContext(ctxImpl.syncWorkData);
  }

  // Initialize destination image information available in a public
  // rendering context state.
  ctxImpl.internalState.targetSize.reset(size.w.toDouble(), size.h.toDouble());
  ctxImpl.internalState.targetImage = ctxImpl.dstImage;

  // Initialize members that are related to target precision.
  ctxImpl.renderTargetInfo =
      renderTargetInfoByComponentType[targetComponentType];
  ctxImpl.fpMinSafeCoordD =
      Math.floor((-2147483648 + 1).toDouble() * ctxImpl.fpScaleD);
  ctxImpl.fpMaxSafeCoordD = Math.floor(
      (2147483647 - 1 - _maxI(size.w, size.h)).toDouble() * ctxImpl.fpScaleD);

  // Initialize members that are related to alpha blending and composition.
  ctxImpl.solidFormatTable[BLRasterContextSolidFormatId.kArgb] =
      FormatExt.kPRGB32;
  ctxImpl.solidFormatTable[BLRasterContextSolidFormatId.kFrgb] =
      FormatExt.kFRGB32;
  ctxImpl.solidFormatTable[BLRasterContextSolidFormatId.kZero] =
      FormatExt.kZERO32;

  final List<RenderFetchDataSolid> solidOverrideFillTable =
      targetComponentType == RenderTargetInfo.kPixelComponentUInt8
          ? _solidOverrideFillU8
          : _solidOverrideFillU16;

  ctxImpl.solidOverrideFillTable = solidOverrideFillTable;
  ctxImpl.solidFetchDataOverrideTable[CompOpSolidId.kNone] = null;
  ctxImpl.solidFetchDataOverrideTable[CompOpSolidId.kTransparent] =
      solidOverrideFillTable[CompOpSolidId.kTransparent];
  ctxImpl.solidFetchDataOverrideTable[CompOpSolidId.kOpaqueBlack] =
      solidOverrideFillTable[CompOpSolidId.kOpaqueBlack];
  ctxImpl.solidFetchDataOverrideTable[CompOpSolidId.kOpaqueWhite] =
      solidOverrideFillTable[CompOpSolidId.kOpaqueWhite];
  ctxImpl.solidFetchDataOverrideTable[CompOpSolidId.kAlwaysNop] =
      solidOverrideFillTable[CompOpSolidId.kAlwaysNop];

  // Initialize the rendering state to defaults.
  ctxImpl.stateIdCounter = 0;
  ctxImpl.savedState = null;

  // Initialize public state.
  final RasterContextState s = ctxImpl.internalState;
  s.hints.reset();
  s.hints.patternQuality = BLPatternQuality.kBilinear;
  s.compOp = BLCompOp.kSrcOver;
  s.fillRule = BLFillRule.kNonZero;
  s.styleType[BLContextStyleSlot.kFill] = BLObjectType.kRgba;
  s.styleType[BLContextStyleSlot.kStroke] = BLObjectType.kRgba;
  s.savedStateCount = 0;
  ContextInternal.assignApproximationOptions(
      s.approximationOptions, makeDefaultApproximationOptions());
  s.globalAlpha = 1.0;
  s.styleAlpha[0] = 1.0;
  s.styleAlpha[1] = 1.0;
  s.styleAlphaI[0] = ctxImpl.renderTargetInfo.fullAlphaI;
  s.styleAlphaI[1] = ctxImpl.renderTargetInfo.fullAlphaI;
  s.strokeOptions.reset();
  s.metaTransform.reset();
  s.userTransform.reset();

  // Initialize private state.
  s.finalTransformFixedType = BLTransformType.kScale;
  s.metaTransformFixedType = BLTransformType.kScale;
  s.metaTransformType = BLTransformType.kTranslate;
  s.finalTransformType = BLTransformType.kTranslate;
  s.identityTransformType = BLTransformType.kIdentity;
  s.globalAlphaI = ctxImpl.renderTargetInfo.fullAlphaI;

  s.finalTransform.reset();
  s.metaTransformFixed.resetToScaling(ctxImpl.renderTargetInfo.fpScaleD);
  s.finalTransformFixed.resetToScaling(ctxImpl.renderTargetInfo.fpScaleD);
  s.translationI.reset(0, 0);

  s.metaClipBoxI.reset(0, 0, size.w, size.h);
  // `final_clip_box_i` and `final_clip_box_d` are initialized by
  // `reset_clipping_to_meta_clip_box()`.

  if (options.savedStateLimit != 0) {
    ctxImpl.savedStateLimit = options.savedStateLimit;
  } else {
    ctxImpl.savedStateLimit = blRasterContextDefaultSavedStateLimit;
  }

  // Make sure the state is initialized properly.
  _onAfterCompOpChanged(ctxImpl);
  _onAfterFlattenToleranceChanged(ctxImpl);
  _onAfterOffsetParameterChanged(ctxImpl);
  _resetClippingToMetaClipBox(ctxImpl);

  // Initialize styles.
  _initStyleToDefault(ctxImpl, BLContextStyleSlot.kFill);
  _initStyleToDefault(ctxImpl, BLContextStyleSlot.kStroke);

  return BLResultCode.kSuccess;
}

BLResult _detach(BLRasterContextImpl ctxImpl) {
  // Release the ImageImpl.
  final BLImagePrivateImpl imageImpl = ImageInternal.getImpl(ctxImpl.dstImage);

  // The port's addition (doc/design_multithread.md §15): a flush that
  // throws (a bug, a watchdog) doesn't prevent the detach - the workers are
  // waited for (or their memory is leaked) by `WorkerManager.reset()` - and
  // the exception is rethrown once the context is detached.
  Object? flushError;
  StackTrace? flushStackTrace;
  try {
    _flushImpl(ctxImpl, BLContextFlushFlags.kSync);
  } catch (e, st) {
    flushError = e;
    flushStackTrace = st;
    ctxImpl.syncWorkData.accumulateErrorFlag(BLContextErrorFlags.kUnknownError);
  }
  try {
    _detachAfterFlush(ctxImpl, imageImpl);
  } finally {
    if (flushError != null) {
      Error.throwWithStackTrace(flushError, flushStackTrace!);
    }
  }
  return BLResultCode.kSuccess;
}

void _detachAfterFlush(
    BLRasterContextImpl ctxImpl, BLImagePrivateImpl imageImpl) {
  // Release Threads/WorkerContexts used by asynchronous rendering.
  if (ctxImpl.workerMgrInitialized) ctxImpl.workerMgr!.reset();
  ctxImpl._worker0?.dispose();
  ctxImpl._worker0 = null;
  ctxImpl.syncWorkData.synchronization = null;
  ctxImpl.syncWorkData.workZone.useList();
  ctxImpl.renderingMode = RenderingMode.kSync;

  // Release PipeRuntime.
  if ((ctxImpl.pipeProvider.runtime!.runtimeFlags &
          PipeRuntimeFlags.kIsolated) !=
      0) {
    ctxImpl.pipeProvider.runtime!.destroy();
  }
  ctxImpl.pipeProvider.reset();

  // Release all states.
  //
  // Important as the user doesn't have to restore all states, in that case
  // we basically need to iterate over all of them and release resources they
  // hold.
  _discardStates(ctxImpl, null);
  ctxImpl.internalState.strokeOptions.reset();

  final int contextFlags = ctxImpl.contextFlags;
  if ((contextFlags & ContextFlags.kFetchDataFill) != 0) {
    _destroyValidStyle(
        ctxImpl, ctxImpl.internalState.style[BLContextStyleSlot.kFill]);
  }

  if ((contextFlags & ContextFlags.kFetchDataStroke) != 0) {
    _destroyValidStyle(
        ctxImpl, ctxImpl.internalState.style[BLContextStyleSlot.kStroke]);
  }

  // Clear other important members. We don't have to clear everything as if
  // we re-attach an image again all members will be overwritten anyway.
  ctxImpl.contextFlags = ContextFlags.kNoFlagsSet;

  ctxImpl._fetchDataPool.clear();
  ctxImpl._savedStatePool.clear();
  ctxImpl.syncWorkData.ctxData.reset();
  ctxImpl.syncWorkData.workZone.clear();

  // If the image was dereferenced during rendering it's our responsibility
  // to destroy it. This is not useful from the consumer's perspective as the
  // resulting image can never be used again, but it can happen in some cases
  // (for example when an asynchronous rendering is terminated and the target
  // image released with it).
  if (imageImpl.writerCount-- == 1) {
    if (ObjectInternal.getImplRefCount(imageImpl) == 0) imageImpl.freeImpl();
  }

  ctxImpl.dstImage.d.impl = null;
  ctxImpl.dstData.reset();
}

// bl::RasterEngine - ContextImpl - Destroy
// ========================================

BLResult _destroyImpl(BLObjectImpl impl) {
  final BLRasterContextImpl ctxImpl = impl as BLRasterContextImpl;

  if (ctxImpl.dstImage.d.impl != null) _detach(ctxImpl);

  return blObjectFreeImpl(ctxImpl);
}

// bl::RasterEngine - ContextImpl - Virtual Function Table
// =======================================================

/// `raster_impl_virt_sync` - the virtual function table of the synchronous
/// raster rendering context (`init_virt<kSync>()`).
final class _RasterContextVirtSync extends BLContextVirt {
  const _RasterContextVirtSync()
      : super(
            destroy: _destroyImpl,
            getProperty: _getPropertyImpl,
            setProperty: _setPropertyImpl);

  static BLRasterContextImpl _c(BLContextImpl impl) =>
      impl as BLRasterContextImpl;

  @override
  BLResult flush(BLContextImpl impl, int flags) => _flushImpl(_c(impl), flags);

  @override
  BLResult save(BLContextImpl impl, BLContextCookie? cookie) =>
      _saveImpl(_c(impl), cookie);
  @override
  BLResult restore(BLContextImpl impl, BLContextCookie? cookie) =>
      _restoreImpl(_c(impl), cookie);

  @override
  BLResult applyTransformOp(BLContextImpl impl, int opType, Object? opData) =>
      _applyTransformOpImpl(_c(impl), opType, opData);
  @override
  BLResult userToMeta(BLContextImpl impl) => _userToMetaImpl(_c(impl));

  @override
  BLResult setHint(BLContextImpl impl, int hintType, int value) =>
      _setHintImpl(_c(impl), hintType, value);
  @override
  BLResult setHints(BLContextImpl impl, BLContextHints hints) =>
      _setHintsImpl(_c(impl), hints);

  @override
  BLResult setFlattenMode(BLContextImpl impl, int mode) =>
      _setFlattenModeImpl(_c(impl), mode);
  @override
  BLResult setFlattenTolerance(BLContextImpl impl, double tolerance) =>
      _setFlattenToleranceImpl(_c(impl), tolerance);
  @override
  BLResult setApproximationOptions(
          BLContextImpl impl, BLApproximationOptions options) =>
      _setApproximationOptionsImpl(_c(impl), options);

  @override
  BLResult getStyle(BLContextImpl impl, int slot, bool transformed,
          BLObjectCore styleOut) =>
      _getStyleImpl(_c(impl), slot, transformed, styleOut);
  @override
  BLResult setStyle(BLContextImpl impl, int slot, BLObjectCore style,
          int transformMode) =>
      _setStyleImpl(_c(impl), slot, style, transformMode);
  @override
  BLResult disableStyle(BLContextImpl impl, int slot) =>
      _disableStyleImpl(_c(impl), slot);
  @override
  BLResult setStyleRgba(BLContextImpl impl, int slot, BLRgba rgba) =>
      _setStyleRgbaImpl(_c(impl), slot, rgba);
  @override
  BLResult setStyleRgba32(BLContextImpl impl, int slot, int rgba32) =>
      _setStyleRgba32Impl(_c(impl), slot, rgba32);
  @override
  BLResult setStyleRgba64(BLContextImpl impl, int slot, int rgba64) =>
      _setStyleRgba64Impl(_c(impl), slot, rgba64);
  @override
  BLResult setStyleAlpha(BLContextImpl impl, int slot, double alpha) =>
      _setStyleAlphaImpl(_c(impl), slot, alpha);
  @override
  BLResult swapStyles(BLContextImpl impl, int mode) =>
      _swapStylesImpl(_c(impl), mode);

  @override
  BLResult setGlobalAlpha(BLContextImpl impl, double alpha) =>
      _setGlobalAlphaImpl(_c(impl), alpha);
  @override
  BLResult setCompOp(BLContextImpl impl, int compOp) =>
      _setCompOpImpl(_c(impl), compOp);

  @override
  BLResult setFillRule(BLContextImpl impl, int fillRule) =>
      _setFillRuleImpl(_c(impl), fillRule);
  @override
  BLResult setStrokeWidth(BLContextImpl impl, double width) =>
      _setStrokeWidthImpl(_c(impl), width);
  @override
  BLResult setStrokeMiterLimit(BLContextImpl impl, double miterLimit) =>
      _setStrokeMiterLimitImpl(_c(impl), miterLimit);
  @override
  BLResult setStrokeCap(BLContextImpl impl, int position, int strokeCap) =>
      _setStrokeCapImpl(_c(impl), position, strokeCap);
  @override
  BLResult setStrokeCaps(BLContextImpl impl, int strokeCap) =>
      _setStrokeCapsImpl(_c(impl), strokeCap);
  @override
  BLResult setStrokeJoin(BLContextImpl impl, int strokeJoin) =>
      _setStrokeJoinImpl(_c(impl), strokeJoin);
  @override
  BLResult setStrokeTransformOrder(BLContextImpl impl, int transformOrder) =>
      _setStrokeTransformOrderImpl(_c(impl), transformOrder);
  @override
  BLResult setStrokeDashOffset(BLContextImpl impl, double dashOffset) =>
      _setStrokeDashOffsetImpl(_c(impl), dashOffset);
  @override
  BLResult setStrokeDashArray(BLContextImpl impl, List<double> dashArray) =>
      _setStrokeDashArrayImpl(_c(impl), dashArray);
  @override
  BLResult setStrokeOptions(BLContextImpl impl, BLStrokeOptions options) =>
      _setStrokeOptionsImpl(_c(impl), options);

  @override
  BLResult clipToRectI(BLContextImpl impl, BLRectI rect) =>
      _clipToRectIImpl(_c(impl), rect);
  @override
  BLResult clipToRectD(BLContextImpl impl, BLRect rect) =>
      _clipToRectDImpl(_c(impl), rect);
  @override
  BLResult restoreClipping(BLContextImpl impl) =>
      _restoreClippingImpl(_c(impl));

  @override
  BLResult clearAll(BLContextImpl impl) => _clearAllImpl(_c(impl));
  @override
  BLResult clearRectI(BLContextImpl impl, BLRectI rect) =>
      _clearRectIImpl(_c(impl), rect);
  @override
  BLResult clearRectD(BLContextImpl impl, BLRect rect) =>
      _clearRectDImpl(_c(impl), rect);

  @override
  BLResult fillAll(BLContextImpl impl) => _fillAllImpl(_c(impl), null);
  @override
  BLResult fillAllRgba32(BLContextImpl impl, int rgba32) =>
      _fillAllImpl(_c(impl), rgba32);
  @override
  BLResult fillAllExt(BLContextImpl impl, BLObjectCore style) =>
      _fillAllImpl(_c(impl), style);

  @override
  BLResult fillRectI(BLContextImpl impl, BLRectI rect) =>
      _fillRectIImpl(_c(impl), rect, null);
  @override
  BLResult fillRectIRgba32(BLContextImpl impl, BLRectI rect, int rgba32) =>
      _fillRectIImpl(_c(impl), rect, rgba32);
  @override
  BLResult fillRectIExt(BLContextImpl impl, BLRectI rect, BLObjectCore style) =>
      _fillRectIImpl(_c(impl), rect, style);

  @override
  BLResult fillRectD(BLContextImpl impl, BLRect rect) =>
      _fillRectDImpl(_c(impl), rect, null);
  @override
  BLResult fillRectDRgba32(BLContextImpl impl, BLRect rect, int rgba32) =>
      _fillRectDImpl(_c(impl), rect, rgba32);
  @override
  BLResult fillRectDExt(BLContextImpl impl, BLRect rect, BLObjectCore style) =>
      _fillRectDImpl(_c(impl), rect, style);

  @override
  BLResult fillPathD(BLContextImpl impl, BLPoint origin, BLPath path) =>
      _fillPathDImpl(_c(impl), origin, path, null);
  @override
  BLResult fillPathDRgba32(
          BLContextImpl impl, BLPoint origin, BLPath path, int rgba32) =>
      _fillPathDImpl(_c(impl), origin, path, rgba32);
  @override
  BLResult fillPathDExt(BLContextImpl impl, BLPoint origin, BLPath path,
          BLObjectCore style) =>
      _fillPathDImpl(_c(impl), origin, path, style);

  @override
  BLResult fillGeometry(BLContextImpl impl, int type, Object? data) =>
      _fillGeometryImpl(_c(impl), type, data, null);
  @override
  BLResult fillGeometryRgba32(
          BLContextImpl impl, int type, Object? data, int rgba32) =>
      _fillGeometryImpl(_c(impl), type, data, rgba32);
  @override
  BLResult fillGeometryExt(
          BLContextImpl impl, int type, Object? data, BLObjectCore style) =>
      _fillGeometryImpl(_c(impl), type, data, style);

  static BLPoint _pd(BLPointI p) => BLPoint(p.x.toDouble(), p.y.toDouble());

  @override
  BLResult fillTextOpI(BLContextImpl impl, BLPointI origin, BLFont font, int op,
          Object data) =>
      _fillTextOpDImpl(_c(impl), _pd(origin), font, op, data, null);
  @override
  BLResult fillTextOpIRgba32(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data, int rgba32) =>
      _fillTextOpDImpl(_c(impl), _pd(origin), font, op, data, rgba32);
  @override
  BLResult fillTextOpIExt(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data, BLObjectCore style) =>
      _fillTextOpDImpl(_c(impl), _pd(origin), font, op, data, style);
  @override
  BLResult fillTextOpD(BLContextImpl impl, BLPoint origin, BLFont font, int op,
          Object data) =>
      _fillTextOpDImpl(_c(impl), origin, font, op, data, null);
  @override
  BLResult fillTextOpDRgba32(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data, int rgba32) =>
      _fillTextOpDImpl(_c(impl), origin, font, op, data, rgba32);
  @override
  BLResult fillTextOpDExt(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data, BLObjectCore style) =>
      _fillTextOpDImpl(_c(impl), origin, font, op, data, style);

  @override
  BLResult fillMaskI(BLContextImpl impl, BLPointI origin, BLImage mask,
          BLRectI? maskArea) =>
      _fillMaskIImpl(_c(impl), origin, mask, maskArea, null);
  @override
  BLResult fillMaskIRgba32(BLContextImpl impl, BLPointI origin, BLImage mask,
          BLRectI? maskArea, int rgba32) =>
      _fillMaskIImpl(_c(impl), origin, mask, maskArea, rgba32);
  @override
  BLResult fillMaskIExt(BLContextImpl impl, BLPointI origin, BLImage mask,
          BLRectI? maskArea, BLObjectCore style) =>
      _fillMaskIImpl(_c(impl), origin, mask, maskArea, style);
  @override
  BLResult fillMaskD(BLContextImpl impl, BLPoint origin, BLImage mask,
          BLRectI? maskArea) =>
      _fillMaskDImpl(_c(impl), origin, mask, maskArea, null);
  @override
  BLResult fillMaskDRgba32(BLContextImpl impl, BLPoint origin, BLImage mask,
          BLRectI? maskArea, int rgba32) =>
      _fillMaskDImpl(_c(impl), origin, mask, maskArea, rgba32);
  @override
  BLResult fillMaskDExt(BLContextImpl impl, BLPoint origin, BLImage mask,
          BLRectI? maskArea, BLObjectCore style) =>
      _fillMaskDImpl(_c(impl), origin, mask, maskArea, style);

  @override
  BLResult strokePathD(BLContextImpl impl, BLPoint origin, BLPath path) =>
      _strokePathDImpl(_c(impl), origin, path, null);
  @override
  BLResult strokePathDRgba32(
          BLContextImpl impl, BLPoint origin, BLPath path, int rgba32) =>
      _strokePathDImpl(_c(impl), origin, path, rgba32);
  @override
  BLResult strokePathDExt(BLContextImpl impl, BLPoint origin, BLPath path,
          BLObjectCore style) =>
      _strokePathDImpl(_c(impl), origin, path, style);

  @override
  BLResult strokeGeometry(BLContextImpl impl, int type, Object? data) =>
      _strokeGeometryImpl(_c(impl), type, data, null);
  @override
  BLResult strokeGeometryRgba32(
          BLContextImpl impl, int type, Object? data, int rgba32) =>
      _strokeGeometryImpl(_c(impl), type, data, rgba32);
  @override
  BLResult strokeGeometryExt(
          BLContextImpl impl, int type, Object? data, BLObjectCore style) =>
      _strokeGeometryImpl(_c(impl), type, data, style);

  @override
  BLResult strokeTextOpI(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data) =>
      _strokeTextOpDImpl(_c(impl), _pd(origin), font, op, data, null);
  @override
  BLResult strokeTextOpIRgba32(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data, int rgba32) =>
      _strokeTextOpDImpl(_c(impl), _pd(origin), font, op, data, rgba32);
  @override
  BLResult strokeTextOpIExt(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data, BLObjectCore style) =>
      _strokeTextOpDImpl(_c(impl), _pd(origin), font, op, data, style);
  @override
  BLResult strokeTextOpD(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data) =>
      _strokeTextOpDImpl(_c(impl), origin, font, op, data, null);
  @override
  BLResult strokeTextOpDRgba32(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data, int rgba32) =>
      _strokeTextOpDImpl(_c(impl), origin, font, op, data, rgba32);
  @override
  BLResult strokeTextOpDExt(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data, BLObjectCore style) =>
      _strokeTextOpDImpl(_c(impl), origin, font, op, data, style);

  @override
  BLResult blitImageI(
          BLContextImpl impl, BLPointI origin, BLImage img, BLRectI? imgArea) =>
      _blitImageIImpl(_c(impl), origin, img, imgArea);
  @override
  BLResult blitImageD(
          BLContextImpl impl, BLPoint origin, BLImage img, BLRectI? imgArea) =>
      _blitImageDImpl(_c(impl), origin, img, imgArea);

  @override
  BLResult blitScaledImageI(
          BLContextImpl impl, BLRectI rect, BLImage img, BLRectI? imgArea) =>
      _blitScaledImageIImpl(_c(impl), rect, img, imgArea);
  @override
  BLResult blitScaledImageD(
          BLContextImpl impl, BLRect rect, BLImage img, BLRectI? imgArea) =>
      _blitScaledImageDImpl(_c(impl), rect, img, imgArea);
}

const _RasterContextVirtSync _rasterImplVirtSync = _RasterContextVirtSync();

// bl::RasterEngine - ContextImpl - Runtime Registration
// =====================================================

/// `bl_raster_context_init_impl()`.
BLResult blRasterContextInitImpl(
    BLObjectCore self, BLImage image, BLContextCreateInfo options) {
  // NOTE: Initially static data was part of `BLRasterContextImpl`.
  const int kStaticDataSize = 2048;
  const int kContextImplSize = 1024 + kStaticDataSize;

  final BLRasterContextImpl ctxImpl = BLRasterContextImpl(_rasterImplVirtSync);
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kContext);
  final BLResult r =
      blObjectAllocImplAligned(self, info.bits, ctxImpl, kContextImplSize, 64);
  if (r != BLResultCode.kSuccess) return r;

  final BLResult result = _attach(ctxImpl, image, options);

  if (result != BLResultCode.kSuccess) ctxImpl.virt.destroy(ctxImpl);

  return result;
}

/// `bl_raster_context_on_init()`.
void blRasterContextOnInit(BLRuntimeContext rt) {}
