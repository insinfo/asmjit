// Port of blend2d/core/context.h, context_p.h and context.cpp (`BLContext`,
// the rendering context API).
//
// Upstream's C++ `BLContext` wrapper calls the virtual functions of the impl
// (`BLContextVirt`) directly; [BLContext] does the same. The C API functions
// that carry logic (`bl_context_init()`, `bl_context_begin()`, accessors,
// etc...) are ported as top-level functions. Overloads of the C++ API are
// mapped to Dart methods taking either a typed argument or one of several
// types (`Object`), see the documentation of each method.
//
// Styles passed to render calls (`StyleT`) can be [BLRgba32] (uses the
// `*_rgba32` virtual functions), [BLRgba], [BLRgba64] (converted to an
// inline style like `make_inline_style()`), or any style object
// ([BLVar], [BLPattern], [BLGradient], [BLObjectCore]).
//
// Text passed to text render calls is either a Dart [String] (UTF-8 encoded)
// or a [BLContextTextView] (`BLStringView` / `BLArrayView<uint16_t>` /
// `BLArrayView<uint32_t>`).

import 'dart:convert' show utf8;
import 'dart:typed_data';

import '../raster/rastercontext.dart'
    show
        blRasterContextFlushAsync,
        blRasterContextInitImpl,
        blRasterContextOnInit;
import 'api.dart';
import 'font.dart';
import 'geometry.dart';
import 'glyphrun.dart';
import 'image.dart';
import 'matrix.dart';
import 'object.dart';
import 'path.dart';
import 'result.dart';
import 'rgba.dart';
import 'runtime.dart' show BLRuntimeContext;
import 'var.dart';
import '../threading/threadpool.dart' show blThreadPoolGlobal;

// BLContext - Constants
// =====================

/// `BLContextType` - rendering context type.
abstract final class BLContextType {
  /// No rendering context.
  static const int kNone = 0;

  /// Dummy rendering context.
  static const int kDummy = 1;

  /// Software-accelerated rendering context.
  static const int kRaster = 3;

  static const int kMaxValue = 3;
}

/// `BLContextHint` - rendering context hint.
abstract final class BLContextHint {
  /// Rendering quality.
  static const int kRenderingQuality = 0;

  /// Gradient quality.
  static const int kGradientQuality = 1;

  /// Pattern quality.
  static const int kPatternQuality = 2;

  static const int kMaxValue = 7;
}

/// `BLContextStyleSlot` - describes a rendering context style slot - fill
/// or stroke.
abstract final class BLContextStyleSlot {
  static const int kFill = 0;
  static const int kStroke = 1;
  static const int kMaxValue = 1;
}

/// `BLContextRenderTextOp` - rendering text operation.
abstract final class BLContextRenderTextOp {
  static const int kUtf8 = BLTextEncoding.kUtf8;
  static const int kUtf16 = BLTextEncoding.kUtf16;
  static const int kUtf32 = BLTextEncoding.kUtf32;
  static const int kLatin1 = BLTextEncoding.kLatin1;
  static const int kWChar = BLTextEncoding.kWChar;
  static const int kGlyphRun = 4;
  static const int kMaxValue = 4;
}

/// `BLContextFlushFlags`.
abstract final class BLContextFlushFlags {
  static const int kNoFlags = 0;

  /// Flushes the command queue and waits for its completion (will block).
  static const int kSync = 0x80000000;
}

/// `BLContextCreateFlags`.
abstract final class BLContextCreateFlags {
  static const int kNoFlags = 0;

  /// Disables JIT pipeline generator.
  static const int kDisableJit = 0x00000001;

  /// Fallbacks to a synchronous rendering in case that the rendering engine
  /// wasn't able to acquire threads.
  static const int kFallbackToSync = 0x00100000;

  /// If this flag is specified and asynchronous rendering is enabled then
  /// the context would create its own isolated thread-pool.
  static const int kIsolatedThreadPool = 0x01000000;

  /// If this flag is specified the context would create its own isolated JIT
  /// runtime.
  static const int kIsolatedJitRuntime = 0x02000000;

  /// Enables logging to stderr of isolated runtime.
  static const int kIsolatedJitLogging = 0x04000000;

  /// Override CPU features when creating isolated context.
  static const int kOverrideCpuFeatures = 0x08000000;
}

/// `BLContextErrorFlags` - error flags that are accumulated during the
/// rendering context lifetime.
abstract final class BLContextErrorFlags {
  static const int kNoFlags = 0;
  static const int kInvalidValue = 0x00000001;
  static const int kInvalidState = 0x00000002;
  static const int kInvalidGeometry = 0x00000004;
  static const int kInvalidGlyph = 0x00000008;
  static const int kInvalidFont = 0x00000010;
  static const int kThreadPoolExhausted = 0x20000000;
  static const int kOutOfMemory = 0x40000000;
  static const int kUnknownError = 0x80000000;
}

/// `BLContextStyleSwapMode`.
abstract final class BLContextStyleSwapMode {
  /// Swap only fill and stroke styles without affecting fill and stroke
  /// alpha.
  static const int kStyles = 0;

  /// Swap both fill and stroke styles and their alpha values.
  static const int kStylesWithAlpha = 1;

  static const int kMaxValue = 1;
}

/// `BLContextStyleTransformMode` - specifies how style transformation
/// matrix is combined with the rendering context transformation matrix.
abstract final class BLContextStyleTransformMode {
  /// Style transformation matrix should be transformed with the rendering
  /// context user and meta matrix (default).
  static const int kUser = 0;

  /// Style transformation matrix should be transformed with the rendering
  /// context meta matrix.
  static const int kMeta = 1;

  /// Style transformation matrix is considered absolute.
  static const int kNone = 2;

  static const int kMaxValue = 2;
}

/// `BLClipMode` - clip mode.
abstract final class BLClipMode {
  /// Clipping to a rectangle that is aligned to the pixel grid.
  static const int kAlignedRect = 0;

  /// Clipping to a rectangle that is not aligned to pixel grid.
  static const int kUnalignedRect = 1;

  /// Clipping to a non-rectangular area that is defined by using mask.
  static const int kMask = 2;

  static const int kCount = 3;
}

/// `BLRenderingQuality` - rendering quality.
abstract final class BLRenderingQuality {
  /// Render using anti-aliasing.
  static const int kAntialias = 0;

  static const int kMaxValue = 0;
}

// BLContext - Structs
// ===================

/// Worker threads of the asynchronous rendering context (the port's
/// addition, doc/design_multithread.md "Integração com o BLContext"; see
/// [BLContextCreateInfo.threadingBackend]).
abstract final class BLContextThreadingBackend {
  /// Native threads when the context uses JIT pipelines and the host has the
  /// native band phase and native threads ([kHybrid] when the global thread
  /// pool has worker isolates warmed up by [BLContext.warmUpThreads],
  /// otherwise [kNativeThreads]), otherwise isolates.
  static const int kAuto = 0;

  /// Mode A: isolates of the global thread pool run the job phase and the
  /// band phase (Dart rasterizer, JIT or reference pipelines).
  static const int kIsolates = 1;

  /// Mode B (variant B1): the user thread processes the jobs, the band
  /// phase runs generated code (raster/native/) on the user thread and on
  /// native threads. Needs JIT pipelines; otherwise isolates are used.
  static const int kNativeThreads = 2;

  /// Mode B (variant B2, "hybrid"): worker isolates of the global thread
  /// pool process the jobs with the user thread (warm them up with
  /// [BLContext.warmUpThreads]), the band phase runs generated code on the
  /// user thread and on native threads. Needs JIT pipelines; otherwise
  /// isolates are used.
  static const int kHybrid = 3;

  static const int kMaxValue = 3;
}

/// `BLContextCreateInfo` - information that can be used to customize the
/// rendering context.
final class BLContextCreateInfo {
  /// Create flags, see [BLContextCreateFlags].
  int flags;

  /// Number of worker threads to use for asynchronous rendering, if
  /// non-zero.
  ///
  /// As upstream: 0 renders synchronously, 1 asynchronously with the user
  /// thread only, N with the user thread and N - 1 workers of the global
  /// thread pool (isolates in the port, see [BLContext.warmUpThreads] and
  /// doc/design_multithread.md). The destination must have its pixels in
  /// native memory (images created by the port do), otherwise the context
  /// renders synchronously.
  int threadCount;

  /// The workers of asynchronous rendering, see [BLContextThreadingBackend]
  /// (the port's addition; doesn't change what is rendered).
  int threadingBackend;

  /// Pipelined batches (the port's addition, doc/design_multithread.md
  /// variant B3; doesn't change what is rendered): with the native band
  /// phase ([BLContextThreadingBackend.kNativeThreads] or
  /// [BLContextThreadingBackend.kHybrid]) a flushed batch renders on
  /// `threadCount` native threads while the user thread records the next
  /// one; `flush(BL_CONTEXT_FLUSH_SYNC)`, `end()` and
  /// [BLContext.flushAsync] wait for it. Ignored by the other backends.
  bool pipelinedBatches;

  /// CPU features to use in isolated JIT runtime (if supported).
  int cpuFeatures;

  /// Maximum number of commands to be queued.
  int commandQueueLimit;

  /// Maximum number of saved states.
  int savedStateLimit;

  /// Pixel origin.
  final BLPointI pixelOrigin;

  BLContextCreateInfo(
      {this.flags = 0,
      this.threadCount = 0,
      this.threadingBackend = BLContextThreadingBackend.kAuto,
      this.pipelinedBatches = false,
      this.cpuFeatures = 0,
      this.commandQueueLimit = 0,
      this.savedStateLimit = 0,
      BLPointI? pixelOrigin})
      : pixelOrigin = pixelOrigin ?? BLPointI();

  /// `reset()`.
  void reset() {
    flags = 0;
    threadCount = 0;
    threadingBackend = BLContextThreadingBackend.kAuto;
    pipelinedBatches = false;
    cpuFeatures = 0;
    commandQueueLimit = 0;
    savedStateLimit = 0;
    pixelOrigin.reset();
  }
}

/// `BLContextCookie` - holds an arbitrary 128-bit value (cookie) that can
/// be used to match other cookies.
final class BLContextCookie {
  int data0 = 0;
  int data1 = 0;

  BLContextCookie();

  bool get isEmpty => data0 == 0 && data1 == 0;

  void reset([int data0Init = 0, int data1Init = 0]) {
    data0 = data0Init;
    data1 = data1Init;
  }

  void resetTo(BLContextCookie other) => reset(other.data0, other.data1);

  bool equals(BLContextCookie other) =>
      data0 == other.data0 && data1 == other.data1;

  @override
  bool operator ==(Object other) => other is BLContextCookie && equals(other);

  @override
  int get hashCode => Object.hash(data0, data1);
}

/// `BLContextHints` - rendering context hints.
final class BLContextHints {
  /// `hints[BL_CONTEXT_HINT_MAX_VALUE + 1]`.
  final Uint8List hints = Uint8List(BLContextHint.kMaxValue + 1);

  BLContextHints();

  int get renderingQuality => hints[BLContextHint.kRenderingQuality];
  set renderingQuality(int v) => hints[BLContextHint.kRenderingQuality] = v;

  int get gradientQuality => hints[BLContextHint.kGradientQuality];
  set gradientQuality(int v) => hints[BLContextHint.kGradientQuality] = v;

  int get patternQuality => hints[BLContextHint.kPatternQuality];
  set patternQuality(int v) => hints[BLContextHint.kPatternQuality] = v;

  /// `reset()`.
  void reset() => hints.fillRange(0, hints.length, 0);

  /// `*this = other`.
  void resetTo(BLContextHints other) => hints.setAll(0, other.hints);
}

/// `BLContextState` - rendering context state.
///
/// This state is not meant to be created by users, it's only provided for
/// users that want to introspect the rendering context state and for C++
/// API that accesses it directly for performance reasons.
class BLContextState {
  /// Target image or image object with nullptr impl in case that the
  /// rendering context doesn't render to an image.
  BLImage? targetImage;

  /// Current size of the target in abstract units, pixels if rendering to
  /// [targetImage].
  final BLSize targetSize = BLSize();

  /// Current rendering context hints.
  final BLContextHints hints = BLContextHints();

  /// Current composition operator.
  int compOp = 0;

  /// Current fill rule.
  int fillRule = 0;

  /// Current type of a style object of fill and stroke operations indexed
  /// by [BLContextStyleSlot].
  final Uint8List styleType = Uint8List(2);

  /// Count of saved states in the context.
  int savedStateCount = 0;

  /// Current global alpha value [0, 1].
  double globalAlpha = 0.0;

  /// Current fill or stroke alpha indexed by style slot.
  final Float64List styleAlpha = Float64List(2);

  /// Current stroke options.
  final BLStrokeOptions strokeOptions = BLStrokeOptions();

  /// Current approximation options.
  final BLApproximationOptions approximationOptions = BLApproximationOptions();

  /// Current meta transformation matrix.
  final BLMatrix2D metaTransform = BLMatrix2D();

  /// Current user transformation matrix.
  final BLMatrix2D userTransform = BLMatrix2D();

  /// Current final transformation matrix, which combines all transformation
  /// matrices.
  final BLMatrix2D finalTransform = BLMatrix2D();
}

/// `BLStringView` / `BLArrayView<uint16_t>` / `BLArrayView<uint32_t>` -
/// text passed to text render calls: [size] code units of the encoded text
/// stored in [data] at byte [offset] (`blSizeMax` means null terminated).
final class BLContextTextView {
  final Uint8List data;
  final int offset;
  final int size;

  const BLContextTextView(this.data, [this.offset = 0, int? size])
      : size = size ?? blSizeMax;
}

// BLContext - Virtual Function Table
// ==================================

/// `BLContextVirt` - rendering context virtual function table.
///
/// The `ext` functions take any style object; `origin` arguments of text
/// calls are [BLPointI] (`*I` functions) or [BLPoint] (`*D` functions); text
/// `data` is a [BLContextTextView] or a [BLGlyphRun] depending on the text
/// operation; geometry `data` is described by [blPathAddGeometry].
abstract class BLContextVirt extends BLObjectVirt {
  const BLContextVirt(
      {required super.destroy,
      super.getProperty = blObjectImplGetProperty,
      super.setProperty = blObjectImplSetProperty});

  BLResult applyTransformOp(BLContextImpl impl, int opType, Object? opData);

  BLResult fillRectI(BLContextImpl impl, BLRectI rect);
  BLResult fillRectIRgba32(BLContextImpl impl, BLRectI rect, int rgba32);
  BLResult fillRectIExt(BLContextImpl impl, BLRectI rect, BLObjectCore style);
  BLResult fillRectD(BLContextImpl impl, BLRect rect);
  BLResult fillRectDRgba32(BLContextImpl impl, BLRect rect, int rgba32);
  BLResult fillRectDExt(BLContextImpl impl, BLRect rect, BLObjectCore style);
  BLResult fillPathD(BLContextImpl impl, BLPoint origin, BLPath path);
  BLResult fillPathDRgba32(
      BLContextImpl impl, BLPoint origin, BLPath path, int rgba32);
  BLResult fillPathDExt(
      BLContextImpl impl, BLPoint origin, BLPath path, BLObjectCore style);
  BLResult blitImageI(
      BLContextImpl impl, BLPointI origin, BLImage img, BLRectI? imgArea);
  BLResult blitScaledImageI(
      BLContextImpl impl, BLRectI rect, BLImage img, BLRectI? imgArea);

  BLResult flush(BLContextImpl impl, int flags);

  BLResult save(BLContextImpl impl, BLContextCookie? cookie);
  BLResult restore(BLContextImpl impl, BLContextCookie? cookie);

  BLResult userToMeta(BLContextImpl impl);

  BLResult setHint(BLContextImpl impl, int hintType, int value);
  BLResult setHints(BLContextImpl impl, BLContextHints hints);

  BLResult setFlattenMode(BLContextImpl impl, int mode);
  BLResult setFlattenTolerance(BLContextImpl impl, double tolerance);
  BLResult setApproximationOptions(
      BLContextImpl impl, BLApproximationOptions options);

  BLResult getStyle(
      BLContextImpl impl, int slot, bool transformed, BLObjectCore styleOut);
  BLResult setStyle(
      BLContextImpl impl, int slot, BLObjectCore style, int transformMode);
  BLResult setStyleRgba(BLContextImpl impl, int slot, BLRgba rgba);
  BLResult setStyleRgba32(BLContextImpl impl, int slot, int rgba32);
  BLResult setStyleRgba64(BLContextImpl impl, int slot, int rgba64);
  BLResult disableStyle(BLContextImpl impl, int slot);
  BLResult setStyleAlpha(BLContextImpl impl, int slot, double alpha);
  BLResult swapStyles(BLContextImpl impl, int mode);

  BLResult setGlobalAlpha(BLContextImpl impl, double alpha);
  BLResult setCompOp(BLContextImpl impl, int compOp);

  BLResult setFillRule(BLContextImpl impl, int fillRule);
  BLResult setStrokeWidth(BLContextImpl impl, double width);
  BLResult setStrokeMiterLimit(BLContextImpl impl, double miterLimit);
  BLResult setStrokeCap(BLContextImpl impl, int position, int strokeCap);
  BLResult setStrokeCaps(BLContextImpl impl, int strokeCap);
  BLResult setStrokeJoin(BLContextImpl impl, int strokeJoin);
  BLResult setStrokeDashOffset(BLContextImpl impl, double dashOffset);
  BLResult setStrokeDashArray(BLContextImpl impl, List<double> dashArray);
  BLResult setStrokeTransformOrder(BLContextImpl impl, int transformOrder);
  BLResult setStrokeOptions(BLContextImpl impl, BLStrokeOptions options);

  BLResult clipToRectI(BLContextImpl impl, BLRectI rect);
  BLResult clipToRectD(BLContextImpl impl, BLRect rect);
  BLResult restoreClipping(BLContextImpl impl);

  BLResult clearAll(BLContextImpl impl);
  BLResult clearRectI(BLContextImpl impl, BLRectI rect);
  BLResult clearRectD(BLContextImpl impl, BLRect rect);

  BLResult fillAll(BLContextImpl impl);
  BLResult fillAllRgba32(BLContextImpl impl, int rgba32);
  BLResult fillAllExt(BLContextImpl impl, BLObjectCore style);

  BLResult fillGeometry(BLContextImpl impl, int type, Object? data);
  BLResult fillGeometryRgba32(
      BLContextImpl impl, int type, Object? data, int rgba32);
  BLResult fillGeometryExt(
      BLContextImpl impl, int type, Object? data, BLObjectCore style);

  BLResult fillTextOpI(
      BLContextImpl impl, BLPointI origin, BLFont font, int op, Object data);
  BLResult fillTextOpIRgba32(BLContextImpl impl, BLPointI origin, BLFont font,
      int op, Object data, int rgba32);
  BLResult fillTextOpIExt(BLContextImpl impl, BLPointI origin, BLFont font,
      int op, Object data, BLObjectCore style);
  BLResult fillTextOpD(
      BLContextImpl impl, BLPoint origin, BLFont font, int op, Object data);
  BLResult fillTextOpDRgba32(BLContextImpl impl, BLPoint origin, BLFont font,
      int op, Object data, int rgba32);
  BLResult fillTextOpDExt(BLContextImpl impl, BLPoint origin, BLFont font,
      int op, Object data, BLObjectCore style);

  BLResult fillMaskI(
      BLContextImpl impl, BLPointI origin, BLImage mask, BLRectI? maskArea);
  BLResult fillMaskIRgba32(BLContextImpl impl, BLPointI origin, BLImage mask,
      BLRectI? maskArea, int rgba32);
  BLResult fillMaskIExt(BLContextImpl impl, BLPointI origin, BLImage mask,
      BLRectI? maskArea, BLObjectCore style);
  BLResult fillMaskD(
      BLContextImpl impl, BLPoint origin, BLImage mask, BLRectI? maskArea);
  BLResult fillMaskDRgba32(BLContextImpl impl, BLPoint origin, BLImage mask,
      BLRectI? maskArea, int rgba32);
  BLResult fillMaskDExt(BLContextImpl impl, BLPoint origin, BLImage mask,
      BLRectI? maskArea, BLObjectCore style);

  BLResult strokePathD(BLContextImpl impl, BLPoint origin, BLPath path);
  BLResult strokePathDRgba32(
      BLContextImpl impl, BLPoint origin, BLPath path, int rgba32);
  BLResult strokePathDExt(
      BLContextImpl impl, BLPoint origin, BLPath path, BLObjectCore style);

  BLResult strokeGeometry(BLContextImpl impl, int type, Object? data);
  BLResult strokeGeometryRgba32(
      BLContextImpl impl, int type, Object? data, int rgba32);
  BLResult strokeGeometryExt(
      BLContextImpl impl, int type, Object? data, BLObjectCore style);

  BLResult strokeTextOpI(
      BLContextImpl impl, BLPointI origin, BLFont font, int op, Object data);
  BLResult strokeTextOpIRgba32(BLContextImpl impl, BLPointI origin, BLFont font,
      int op, Object data, int rgba32);
  BLResult strokeTextOpIExt(BLContextImpl impl, BLPointI origin, BLFont font,
      int op, Object data, BLObjectCore style);
  BLResult strokeTextOpD(
      BLContextImpl impl, BLPoint origin, BLFont font, int op, Object data);
  BLResult strokeTextOpDRgba32(BLContextImpl impl, BLPoint origin, BLFont font,
      int op, Object data, int rgba32);
  BLResult strokeTextOpDExt(BLContextImpl impl, BLPoint origin, BLFont font,
      int op, Object data, BLObjectCore style);

  BLResult blitImageD(
      BLContextImpl impl, BLPoint origin, BLImage img, BLRectI? imgArea);
  BLResult blitScaledImageD(
      BLContextImpl impl, BLRect rect, BLImage img, BLRectI? imgArea);
}

/// `BLContextImpl` - rendering context [Impl].
class BLContextImpl extends BLObjectVirtImpl {
  /// Current state of the context.
  BLContextState state;

  /// Type of the rendering context, see [BLContextType].
  int contextType = BLContextType.kNone;

  BLContextImpl(BLContextVirt super.virt, this.state);

  /// `virt` as the context virtual function table.
  BLContextVirt get contextVirt => virt as BLContextVirt;
}

// bl::ContextInternal (context_p.h)
// =================================

/// `bl::ContextInternal`.
abstract final class ContextInternal {
  static const double kMinimumTolerance = 0.01;
  static const double kMaximumTolerance = 0.50;

  /// `init_state()`.
  static void initState(BLContextState self) {
    self.targetImage = null;
    self.targetSize.reset();
    self.hints.reset();
    self.compOp = 0; // BL_COMP_OP_SRC_OVER.
    self.fillRule = BLFillRule.kNonZero;
    self.styleType[BLContextStyleSlot.kFill] = BLObjectType.kNull;
    self.styleType[BLContextStyleSlot.kStroke] = BLObjectType.kNull;
    self.savedStateCount = 0;

    self.globalAlpha = 1.0;
    self.styleAlpha[BLContextStyleSlot.kFill] = 1.0;
    self.styleAlpha[BLContextStyleSlot.kStroke] = 1.0;

    self.strokeOptions.reset();
    assignApproximationOptions(
        self.approximationOptions, makeDefaultApproximationOptions());

    self.metaTransform.reset();
    self.userTransform.reset();
  }

  /// `destroy_state()`.
  static void destroyState(BLContextState self) {
    self.strokeOptions.dashArray = const <double>[];
  }

  /// `dst = src` for [BLApproximationOptions].
  static void assignApproximationOptions(
      BLApproximationOptions dst, BLApproximationOptions src) {
    dst.flattenMode = src.flattenMode;
    dst.offsetMode = src.offsetMode;
    dst.flattenTolerance = src.flattenTolerance;
    dst.simplifyTolerance = src.simplifyTolerance;
    dst.offsetParameter = src.offsetParameter;
  }
}

// bl::Context - Null Context
// ==========================

BLResult _invalidState() => blMakeError(BLResultCode.kErrorInvalidState);

/// `NullContext` - the implementation does nothing. These functions
/// consistently return `BL_ERROR_INVALID_STATE` to inform the caller that
/// the context is not usable.
final class _NullContextVirt extends BLContextVirt {
  const _NullContextVirt() : super(destroy: _nullDestroyImpl);

  static BLResult _nullDestroyImpl(BLObjectImpl impl) => _invalidState();

  @override
  BLResult applyTransformOp(BLContextImpl impl, int opType, Object? opData) =>
      _invalidState();
  @override
  BLResult fillRectI(BLContextImpl impl, BLRectI rect) => _invalidState();
  @override
  BLResult fillRectIRgba32(BLContextImpl impl, BLRectI rect, int rgba32) =>
      _invalidState();
  @override
  BLResult fillRectIExt(BLContextImpl impl, BLRectI rect, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult fillRectD(BLContextImpl impl, BLRect rect) => _invalidState();
  @override
  BLResult fillRectDRgba32(BLContextImpl impl, BLRect rect, int rgba32) =>
      _invalidState();
  @override
  BLResult fillRectDExt(BLContextImpl impl, BLRect rect, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult fillPathD(BLContextImpl impl, BLPoint origin, BLPath path) =>
      _invalidState();
  @override
  BLResult fillPathDRgba32(
          BLContextImpl impl, BLPoint origin, BLPath path, int rgba32) =>
      _invalidState();
  @override
  BLResult fillPathDExt(BLContextImpl impl, BLPoint origin, BLPath path,
          BLObjectCore style) =>
      _invalidState();
  @override
  BLResult blitImageI(
          BLContextImpl impl, BLPointI origin, BLImage img, BLRectI? imgArea) =>
      _invalidState();
  @override
  BLResult blitScaledImageI(
          BLContextImpl impl, BLRectI rect, BLImage img, BLRectI? imgArea) =>
      _invalidState();
  @override
  BLResult flush(BLContextImpl impl, int flags) => _invalidState();
  @override
  BLResult save(BLContextImpl impl, BLContextCookie? cookie) => _invalidState();
  @override
  BLResult restore(BLContextImpl impl, BLContextCookie? cookie) =>
      _invalidState();
  @override
  BLResult userToMeta(BLContextImpl impl) => _invalidState();
  @override
  BLResult setHint(BLContextImpl impl, int hintType, int value) =>
      _invalidState();
  @override
  BLResult setHints(BLContextImpl impl, BLContextHints hints) =>
      _invalidState();
  @override
  BLResult setFlattenMode(BLContextImpl impl, int mode) => _invalidState();
  @override
  BLResult setFlattenTolerance(BLContextImpl impl, double tolerance) =>
      _invalidState();
  @override
  BLResult setApproximationOptions(
          BLContextImpl impl, BLApproximationOptions options) =>
      _invalidState();
  @override
  BLResult getStyle(BLContextImpl impl, int slot, bool transformed,
          BLObjectCore styleOut) =>
      _invalidState();
  @override
  BLResult setStyle(BLContextImpl impl, int slot, BLObjectCore style,
          int transformMode) =>
      _invalidState();
  @override
  BLResult setStyleRgba(BLContextImpl impl, int slot, BLRgba rgba) =>
      _invalidState();
  @override
  BLResult setStyleRgba32(BLContextImpl impl, int slot, int rgba32) =>
      _invalidState();
  @override
  BLResult setStyleRgba64(BLContextImpl impl, int slot, int rgba64) =>
      _invalidState();
  @override
  BLResult disableStyle(BLContextImpl impl, int slot) => _invalidState();
  @override
  BLResult setStyleAlpha(BLContextImpl impl, int slot, double alpha) =>
      _invalidState();
  @override
  BLResult swapStyles(BLContextImpl impl, int mode) => _invalidState();
  @override
  BLResult setGlobalAlpha(BLContextImpl impl, double alpha) => _invalidState();
  @override
  BLResult setCompOp(BLContextImpl impl, int compOp) => _invalidState();
  @override
  BLResult setFillRule(BLContextImpl impl, int fillRule) => _invalidState();
  @override
  BLResult setStrokeWidth(BLContextImpl impl, double width) => _invalidState();
  @override
  BLResult setStrokeMiterLimit(BLContextImpl impl, double miterLimit) =>
      _invalidState();
  @override
  BLResult setStrokeCap(BLContextImpl impl, int position, int strokeCap) =>
      _invalidState();
  @override
  BLResult setStrokeCaps(BLContextImpl impl, int strokeCap) => _invalidState();
  @override
  BLResult setStrokeJoin(BLContextImpl impl, int strokeJoin) => _invalidState();
  @override
  BLResult setStrokeDashOffset(BLContextImpl impl, double dashOffset) =>
      _invalidState();
  @override
  BLResult setStrokeDashArray(BLContextImpl impl, List<double> dashArray) =>
      _invalidState();
  @override
  BLResult setStrokeTransformOrder(BLContextImpl impl, int transformOrder) =>
      _invalidState();
  @override
  BLResult setStrokeOptions(BLContextImpl impl, BLStrokeOptions options) =>
      _invalidState();
  @override
  BLResult clipToRectI(BLContextImpl impl, BLRectI rect) => _invalidState();
  @override
  BLResult clipToRectD(BLContextImpl impl, BLRect rect) => _invalidState();
  @override
  BLResult restoreClipping(BLContextImpl impl) => _invalidState();
  @override
  BLResult clearAll(BLContextImpl impl) => _invalidState();
  @override
  BLResult clearRectI(BLContextImpl impl, BLRectI rect) => _invalidState();
  @override
  BLResult clearRectD(BLContextImpl impl, BLRect rect) => _invalidState();
  @override
  BLResult fillAll(BLContextImpl impl) => _invalidState();
  @override
  BLResult fillAllRgba32(BLContextImpl impl, int rgba32) => _invalidState();
  @override
  BLResult fillAllExt(BLContextImpl impl, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult fillGeometry(BLContextImpl impl, int type, Object? data) =>
      _invalidState();
  @override
  BLResult fillGeometryRgba32(
          BLContextImpl impl, int type, Object? data, int rgba32) =>
      _invalidState();
  @override
  BLResult fillGeometryExt(
          BLContextImpl impl, int type, Object? data, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult fillTextOpI(BLContextImpl impl, BLPointI origin, BLFont font, int op,
          Object data) =>
      _invalidState();
  @override
  BLResult fillTextOpIRgba32(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data, int rgba32) =>
      _invalidState();
  @override
  BLResult fillTextOpIExt(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult fillTextOpD(BLContextImpl impl, BLPoint origin, BLFont font, int op,
          Object data) =>
      _invalidState();
  @override
  BLResult fillTextOpDRgba32(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data, int rgba32) =>
      _invalidState();
  @override
  BLResult fillTextOpDExt(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult fillMaskI(BLContextImpl impl, BLPointI origin, BLImage mask,
          BLRectI? maskArea) =>
      _invalidState();
  @override
  BLResult fillMaskIRgba32(BLContextImpl impl, BLPointI origin, BLImage mask,
          BLRectI? maskArea, int rgba32) =>
      _invalidState();
  @override
  BLResult fillMaskIExt(BLContextImpl impl, BLPointI origin, BLImage mask,
          BLRectI? maskArea, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult fillMaskD(BLContextImpl impl, BLPoint origin, BLImage mask,
          BLRectI? maskArea) =>
      _invalidState();
  @override
  BLResult fillMaskDRgba32(BLContextImpl impl, BLPoint origin, BLImage mask,
          BLRectI? maskArea, int rgba32) =>
      _invalidState();
  @override
  BLResult fillMaskDExt(BLContextImpl impl, BLPoint origin, BLImage mask,
          BLRectI? maskArea, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult strokePathD(BLContextImpl impl, BLPoint origin, BLPath path) =>
      _invalidState();
  @override
  BLResult strokePathDRgba32(
          BLContextImpl impl, BLPoint origin, BLPath path, int rgba32) =>
      _invalidState();
  @override
  BLResult strokePathDExt(BLContextImpl impl, BLPoint origin, BLPath path,
          BLObjectCore style) =>
      _invalidState();
  @override
  BLResult strokeGeometry(BLContextImpl impl, int type, Object? data) =>
      _invalidState();
  @override
  BLResult strokeGeometryRgba32(
          BLContextImpl impl, int type, Object? data, int rgba32) =>
      _invalidState();
  @override
  BLResult strokeGeometryExt(
          BLContextImpl impl, int type, Object? data, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult strokeTextOpI(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data) =>
      _invalidState();
  @override
  BLResult strokeTextOpIRgba32(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data, int rgba32) =>
      _invalidState();
  @override
  BLResult strokeTextOpIExt(BLContextImpl impl, BLPointI origin, BLFont font,
          int op, Object data, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult strokeTextOpD(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data) =>
      _invalidState();
  @override
  BLResult strokeTextOpDRgba32(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data, int rgba32) =>
      _invalidState();
  @override
  BLResult strokeTextOpDExt(BLContextImpl impl, BLPoint origin, BLFont font,
          int op, Object data, BLObjectCore style) =>
      _invalidState();
  @override
  BLResult blitImageD(
          BLContextImpl impl, BLPoint origin, BLImage img, BLRectI? imgArea) =>
      _invalidState();
  @override
  BLResult blitScaledImageD(
          BLContextImpl impl, BLRect rect, BLImage img, BLRectI? imgArea) =>
      _invalidState();
}

// bl::Context - Globals
// =====================

/// `null_state`.
final BLContextState _nullState = BLContextState();

/// `default_context` (an eternal impl, not reference counted).
final BLContextImpl _defaultContextImpl =
    BLContextImpl(const _NullContextVirt(), _nullState);

/// `no_create_info`.
final BLContextCreateInfo _noCreateInfo = BLContextCreateInfo();

// bl::Context - API - Init & Destroy
// ==================================

/// `bl_context_init()`.
BLResult blContextInit(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kContext].d);
  return BLResultCode.kSuccess;
}

/// `bl_context_init_move()`.
BLResult blContextInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isContext);

  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kContext].d);
  return BLResultCode.kSuccess;
}

/// `bl_context_init_weak()`.
BLResult blContextInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isContext);

  self.d.copyFrom(other.d);
  return ObjectInternal.retainInstance(self);
}

/// `bl_context_init_as()`.
BLResult blContextInitAs(
    BLObjectCore self, BLImage image, BLContextCreateInfo? cci) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kContext].d);
  return blContextBegin(self, image, cci);
}

/// `bl_context_destroy()`.
BLResult blContextDestroy(BLObjectCore self) {
  assert(self.d.isContext);
  return ObjectInternal.releaseVirtualInstance(self);
}

// bl::Context - API - Reset
// =========================

/// `bl_context_reset()`.
BLResult blContextReset(BLObjectCore self) {
  assert(self.d.isContext);
  return ObjectInternal.replaceVirtualInstance(
      self, blObjectDefaults[BLObjectType.kContext]);
}

// bl::Context - API - Assign
// ==========================

/// `bl_context_assign_move()`.
BLResult blContextAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isContext);
  assert(other.d.isContext);

  final BLObjectCore tmp = BLObjectCore()..d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kContext].d);
  return ObjectInternal.replaceVirtualInstance(self, tmp);
}

/// `bl_context_assign_weak()`.
BLResult blContextAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isContext);
  assert(other.d.isContext);
  return ObjectInternal.assignVirtualInstance(self, other);
}

// bl::Context - API - Accessors
// =============================

BLContextImpl _getImpl(BLObjectCore self) => self.d.impl! as BLContextImpl;

/// `bl_context_get_type()`.
int blContextGetType(BLObjectCore self) {
  assert(self.d.isContext);
  return _getImpl(self).contextType;
}

/// `bl_context_get_target_size()`.
BLResult blContextGetTargetSize(BLObjectCore self, BLSize targetSizeOut) {
  assert(self.d.isContext);
  targetSizeOut.resetTo(_getImpl(self).state.targetSize);
  return BLResultCode.kSuccess;
}

/// `bl_context_get_target_image()`.
BLImage? blContextGetTargetImage(BLObjectCore self) {
  assert(self.d.isContext);
  return _getImpl(self).state.targetImage;
}

// bl::Context - API - Begin & End
// ===============================

/// `bl_context_begin()`.
BLResult blContextBegin(
    BLObjectCore self, BLImage image, BLContextCreateInfo? cci) {
  // Reject empty images.
  if (image.isEmpty) return blMakeError(BLResultCode.kErrorInvalidValue);

  cci ??= _noCreateInfo;

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = blRasterContextInitImpl(newO, image, cci);
  if (r != BLResultCode.kSuccess) return r;

  return ObjectInternal.replaceVirtualInstance(self, newO);
}

/// `bl_context_end()` - currently mapped to `BLContext::reset()`.
BLResult blContextEnd(BLObjectCore self) => blContextReset(self);

// bl::Context - API - Flush
// =========================

/// `bl_context_flush()`.
BLResult blContextFlush(BLObjectCore self, int flags) {
  assert(self.d.isContext);
  final BLContextImpl impl = _getImpl(self);
  return impl.contextVirt.flush(impl, flags);
}

// bl::Context - API - Save & Restore
// ==================================

/// `bl_context_save()`.
BLResult blContextSave(BLObjectCore self, BLContextCookie? cookie) {
  assert(self.d.isContext);
  final BLContextImpl impl = _getImpl(self);
  return impl.contextVirt.save(impl, cookie);
}

/// `bl_context_restore()`.
BLResult blContextRestore(BLObjectCore self, BLContextCookie? cookie) {
  assert(self.d.isContext);
  final BLContextImpl impl = _getImpl(self);
  return impl.contextVirt.restore(impl, cookie);
}

// bl::Context - API - Composition Options
// =======================================

/// `bl_context_set_comp_op()`.
BLResult blContextSetCompOp(BLObjectCore self, int compOp) {
  assert(self.d.isContext);
  final BLContextImpl impl = _getImpl(self);
  return impl.contextVirt.setCompOp(impl, compOp);
}

// bl::Context - API - Clear Operations
// ====================================

/// `bl_context_clear_all()`.
BLResult blContextClearAll(BLObjectCore self) {
  assert(self.d.isContext);
  final BLContextImpl impl = _getImpl(self);
  return impl.contextVirt.clearAll(impl);
}

// bl::Context - API - Fill Operations
// ===================================

/// `bl_context_fill_geometry_ext()`.
BLResult blContextFillGeometryExt(
    BLObjectCore self, int type, Object? data, BLObjectCore style) {
  assert(self.d.isContext);
  final BLContextImpl impl = _getImpl(self);
  return impl.contextVirt.fillGeometryExt(impl, type, data, style);
}

// bl::Context - API - Transformations
// ===================================

/// `bl_context_get_meta_transform()`.
BLResult blContextGetMetaTransform(BLObjectCore self, BLMatrix2D out) {
  assert(self.d.isContext);
  out.resetTo(_getImpl(self).state.metaTransform);
  return BLResultCode.kSuccess;
}

/// `bl_context_get_user_transform()`.
BLResult blContextGetUserTransform(BLObjectCore self, BLMatrix2D out) {
  assert(self.d.isContext);
  out.resetTo(_getImpl(self).state.userTransform);
  return BLResultCode.kSuccess;
}

/// `bl_context_get_final_transform()`.
BLResult blContextGetFinalTransform(BLObjectCore self, BLMatrix2D out) {
  assert(self.d.isContext);
  out.resetTo(_getImpl(self).state.finalTransform);
  return BLResultCode.kSuccess;
}

// bl::Context - API - Rendering Hints
// ===================================

/// `bl_context_get_hint()`.
int blContextGetHint(BLObjectCore self, int hintType) {
  assert(self.d.isContext);
  if (hintType < 0 || hintType > BLContextHint.kMaxValue) return 0;
  return _getImpl(self).state.hints.hints[hintType];
}

/// `bl_context_get_hints()`.
BLResult blContextGetHints(BLObjectCore self, BLContextHints hintsOut) {
  assert(self.d.isContext);
  hintsOut.resetTo(_getImpl(self).state.hints);
  return BLResultCode.kSuccess;
}

// bl::Context - API - Stroke Options
// ==================================

/// `bl_context_get_stroke_cap()`.
int blContextGetStrokeCap(BLObjectCore self, int position) {
  assert(self.d.isContext);
  if (position < 0 || position > BLStrokeCapPosition.kMaxValue) return 0;
  return _getImpl(self).state.strokeOptions.cap(position);
}

/// `bl_context_get_stroke_options()`.
BLResult blContextGetStrokeOptions(BLObjectCore self, BLStrokeOptions out) =>
    out.assign(_getImpl(self).state.strokeOptions);

// bl::Context - Runtime Registration
// ==================================

/// `bl_context_rt_init()`.
void blContextRtInit(BLRuntimeContext rt) {
  // Initialize a NullContextImpl.
  ContextInternal.initState(_nullState);

  // Initialize a default context object (that points to NullContextImpl).
  blObjectDefaultsRaw[BLObjectType.kContext].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kContext),
      _defaultContextImpl);

  // Initialize built-in rendering context implementations.
  blRasterContextOnInit(rt);
}

// BLContext - C++ API
// ===================

/// `BLContext` - rendering context.
final class BLContext extends BLObjectCore {
  /// `BLContext()` - creates a default constructed rendering context.
  BLContext() {
    blContextInit(this);
  }

  /// `BLContext(BLImageCore& target[, const BLContextCreateInfo&])` -
  /// creates a new rendering context for rendering to the image [target].
  ///
  /// Use [lastResult] to check whether the context was created.
  BLContext.forImage(BLImage target, [BLContextCreateInfo? createInfo]) {
    lastResult = blContextInitAs(this, target, createInfo);
  }

  /// `BLContext(const BLContext&)` - weak copy.
  BLContext.from(BLContext other) {
    blContextInitWeak(this, other);
  }

  /// `BLContext(BLContext&&)`.
  BLContext.move(BLContext other) {
    blContextInitMove(this, other);
  }

  /// The result of the constructor ([BLContext.forImage]).
  BLResult lastResult = BLResultCode.kSuccess;

  BLContextImpl get _impl => d.impl! as BLContextImpl;
  BLContextVirt get _virt => _impl.contextVirt;

  /// `~BLContext()`.
  BLResult destroy() => blContextDestroy(this);

  /// Tests whether the rendering context is valid (`explicit operator
  /// bool()`).
  bool get isValid => contextType != BLContextType.kNone;

  bool equals(BLContext other) => identical(d.impl, other.d.impl);

  BLResult reset() => blContextReset(this);

  BLResult assign(BLContext other) => blContextAssignWeak(this, other);

  BLResult assignMove(BLContext other) => blContextAssignMove(this, other);

  void swap(BLContext other) => d.swap(other.d);

  // Accessors
  // ---------

  /// Returns the type of this context, see [BLContextType].
  int get contextType => _impl.contextType;

  /// Returns the target size in abstract units (pixels in case of
  /// [BLImage]).
  BLSize get targetSize => _impl.state.targetSize.copy();

  double get targetWidth => _impl.state.targetSize.w;
  double get targetHeight => _impl.state.targetSize.h;

  /// Returns the target image or null if there is no target image.
  BLImage? get targetImage => _impl.state.targetImage;

  /// The public state of the context (`_impl()->state`).
  BLContextState get state => _impl.state;

  // Begin & End
  // -----------

  /// Begins rendering to the given [image].
  BLResult begin(BLImage image, [BLContextCreateInfo? createInfo]) =>
      blContextBegin(this, image, createInfo);

  /// Waits for completion of all render commands and detaches the rendering
  /// context from the rendering target.
  BLResult end() => blContextEnd(this);

  // Flush
  // -----

  /// Flushes the context, see [BLContextFlushFlags].
  BLResult flush(int flags) => _virt.flush(_impl, flags);

  /// Flushes the context and completes when everything recorded so far is
  /// rendered (the port's addition, doc/design_multithread.md §15). With
  /// pipelined batches ([BLContextCreateInfo.pipelinedBatches]) the batch
  /// renders on native threads while the returned future is pending and
  /// the event loop of this isolate keeps running (completion is posted by
  /// the last worker through a `NativeCallable.listener`); otherwise it is
  /// `flush(BL_CONTEXT_FLUSH_SYNC)`. Rendering calls made before the future
  /// completes are recorded into the next batch.
  Future<BLResult> flushAsync() => blRasterContextFlushAsync(_impl);

  // Properties
  // ----------

  int _propertyUInt32(String name) {
    final BLVar v = BLVar();
    final BLResult r = blObjectGetProperty(this, name, v);
    final int value = r == BLResultCode.kSuccess ? v.d.u64(0) : 0;
    v.reset();
    return value;
  }

  /// Queries the number of threads that the rendering context uses.
  int get threadCount => _propertyUInt32('thread_count');

  /// Creates the worker isolates that rendering contexts with
  /// `BLContextCreateInfo.threadCount` = [threadCount] use (`threadCount -
  /// 1` isolates of the global thread pool) and completes when they run
  /// (the port's addition, doc/design_multithread.md "Pool de isolates e
  /// custo de partida"). Returns the number of pooled threads.
  ///
  /// Isolates start asynchronously: a context created before its workers
  /// run still renders correctly (the output only depends on
  /// `threadCount`), but its first batch waits for them to start.
  static Future<int> warmUpThreads(int threadCount) =>
      blThreadPoolGlobal().warmUp(threadCount > 1 ? threadCount - 1 : 0);

  /// Queries accumulated errors as flags, see [BLContextErrorFlags].
  int get accumulatedErrorFlags => _propertyUInt32('accumulated_error_flags');

  // State Management
  // ----------------

  /// Returns the number of saved states in the context (0 means no saved
  /// states).
  int get savedStateCount => _impl.state.savedStateCount;

  /// Saves the current rendering context state (optionally creating a
  /// [cookie] that is required to restore it).
  BLResult save([BLContextCookie? cookie]) => _virt.save(_impl, cookie);

  /// Restores the top-most saved context-state (or the state matching the
  /// [cookie]).
  BLResult restore([BLContextCookie? cookie]) => _virt.restore(_impl, cookie);

  // Transformations
  // ---------------

  BLResult _applyTransformOp(int opType, Object? opData) =>
      _virt.applyTransformOp(_impl, opType, opData);

  /// Returns a meta transformation matrix.
  BLMatrix2D get metaTransform => _impl.state.metaTransform.copy();

  /// Returns a user transformation matrix.
  BLMatrix2D get userTransform => _impl.state.userTransform.copy();

  /// Returns a final transformation matrix.
  BLMatrix2D get finalTransform => _impl.state.finalTransform.copy();

  /// Sets user transformation matrix to [transform].
  BLResult setTransform(BLMatrix2D transform) =>
      _applyTransformOp(BLTransformOp.kAssign, transform);

  /// Resets user transformation matrix to identity.
  BLResult resetTransform() => _applyTransformOp(BLTransformOp.kReset, null);

  /// Translates the used transformation matrix by `[x, y]`.
  BLResult translate(double x, double y) =>
      _applyTransformOp(BLTransformOp.kTranslate, <double>[x, y]);

  /// Scales the user transformation matrix by `[x, y]` ([y] defaults to
  /// [x]).
  BLResult scale(double x, [double? y]) =>
      _applyTransformOp(BLTransformOp.kScale, <double>[x, y ?? x]);

  /// Skews the user transformation matrix by `[x, y]`.
  BLResult skew(double x, double y) =>
      _applyTransformOp(BLTransformOp.kSkew, <double>[x, y]);

  /// Rotates the user transformation matrix by [angle] (optionally around
  /// `[x, y]`).
  BLResult rotate(double angle, [double? x, double? y]) => x == null
      ? _applyTransformOp(BLTransformOp.kRotate, <double>[angle])
      : _applyTransformOp(BLTransformOp.kRotatePt, <double>[angle, x, y!]);

  /// Transforms the user transformation matrix by [transform].
  BLResult applyTransform(BLMatrix2D transform) =>
      _applyTransformOp(BLTransformOp.kTransform, transform);

  /// Post-translates the used transformation matrix by `[x, y]`.
  BLResult postTranslate(double x, double y) =>
      _applyTransformOp(BLTransformOp.kPostTranslate, <double>[x, y]);

  /// Post-scales the user transformation matrix by `[x, y]`.
  BLResult postScale(double x, [double? y]) =>
      _applyTransformOp(BLTransformOp.kPostScale, <double>[x, y ?? x]);

  /// Post-skews the user transformation matrix by `[x, y]`.
  BLResult postSkew(double x, double y) =>
      _applyTransformOp(BLTransformOp.kPostSkew, <double>[x, y]);

  /// Post-rotates the user transformation matrix by [angle] (optionally
  /// around `[x, y]`).
  BLResult postRotate(double angle, [double? x, double? y]) => x == null
      ? _applyTransformOp(BLTransformOp.kPostRotate, <double>[angle])
      : _applyTransformOp(BLTransformOp.kPostRotatePt, <double>[angle, x, y!]);

  /// Post-transforms the user transformation matrix by [transform].
  BLResult postTransform(BLMatrix2D transform) =>
      _applyTransformOp(BLTransformOp.kPostTransform, transform);

  /// Stores the result of combining the current `MetaTransform` and
  /// `UserTransform` to `MetaTransform` and resets `UserTransform` to
  /// identity.
  BLResult userToMeta() => _virt.userToMeta(_impl);

  // Rendering Hints
  // ---------------

  /// Returns rendering context hints.
  BLContextHints get hints => BLContextHints()..resetTo(_impl.state.hints);

  /// Sets the given rendering hint [hintType] to [value].
  BLResult setHint(int hintType, int value) =>
      _virt.setHint(_impl, hintType, value);

  /// Sets all rendering hints of this context to [hints].
  BLResult setHints(BLContextHints hints) => _virt.setHints(_impl, hints);

  int get renderingQuality => _impl.state.hints.renderingQuality;
  BLResult setRenderingQuality(int value) =>
      setHint(BLContextHint.kRenderingQuality, value);

  int get gradientQuality => _impl.state.hints.gradientQuality;
  BLResult setGradientQuality(int value) =>
      setHint(BLContextHint.kGradientQuality, value);

  int get patternQuality => _impl.state.hints.patternQuality;
  BLResult setPatternQuality(int value) =>
      setHint(BLContextHint.kPatternQuality, value);

  // Approximation Options
  // ---------------------

  /// Returns approximation options.
  BLApproximationOptions get approximationOptions =>
      _impl.state.approximationOptions.copy();

  /// Sets approximation options to [options].
  BLResult setApproximationOptions(BLApproximationOptions options) =>
      _virt.setApproximationOptions(_impl, options);

  /// Returns flattening mode, see [BLFlattenMode].
  int get flattenMode => _impl.state.approximationOptions.flattenMode;

  /// Sets flattening [mode].
  BLResult setFlattenMode(int mode) => _virt.setFlattenMode(_impl, mode);

  /// Returns tolerance used for curve flattening.
  double get flattenTolerance =>
      _impl.state.approximationOptions.flattenTolerance;

  /// Sets tolerance used for curve flattening.
  BLResult setFlattenTolerance(double tolerance) =>
      _virt.setFlattenTolerance(_impl, tolerance);

  // Composition Options
  // -------------------

  /// Returns a composition operator.
  int get compOp => _impl.state.compOp;

  /// Sets the composition operator to [compOp], see `BLCompOp`.
  BLResult setCompOp(int compOp) => _virt.setCompOp(_impl, compOp);

  /// Returns a global alpha value.
  double get globalAlpha => _impl.state.globalAlpha;

  /// Sets the global alpha value.
  BLResult setGlobalAlpha(double alpha) => _virt.setGlobalAlpha(_impl, alpha);

  // Style Options
  // -------------

  /// `_set_style_internal()` / `_set_style_with_mode()`.
  BLResult _setStyleInternal(int slot, Object style, int? transformMode) {
    if (transformMode == null) {
      if (style is BLRgba) return _virt.setStyleRgba(_impl, slot, style);
      if (style is BLRgba32) {
        return _virt.setStyleRgba32(_impl, slot, style.value);
      }
      if (style is BLRgba64) {
        return _virt.setStyleRgba64(_impl, slot, style.value);
      }
      transformMode = BLContextStyleTransformMode.kUser;
    }
    return _virt.setStyle(_impl, slot, _styleObject(style), transformMode);
  }

  /// Returns the type of a style associated with the given style [slot].
  int styleType(int slot) =>
      slot <= BLContextStyleSlot.kMaxValue ? _impl.state.styleType[slot] : 0;

  /// Reads a style state associated with the given style [slot] and writes
  /// it into [styleOut].
  BLResult getStyle(int slot, BLObjectCore styleOut) =>
      _virt.getStyle(_impl, slot, false, styleOut);

  /// Reads a style state associated with the given style [slot] and writes
  /// it into [styleOut] (with the transformation combined with the context
  /// transformation).
  BLResult getTransformedStyle(int slot, BLObjectCore styleOut) =>
      _virt.getStyle(_impl, slot, true, styleOut);

  /// Sets [style] to be used with the given style [slot] operation.
  BLResult setStyle(int slot, Object style, [int? transformMode]) =>
      _setStyleInternal(slot, style, transformMode);

  /// Sets the given style [slot] to NULL, which disables it.
  BLResult disableStyle(int slot) => _virt.disableStyle(_impl, slot);

  /// Returns fill or alpha value associated with the given style [slot].
  double styleAlpha(int slot) =>
      slot <= BLContextStyleSlot.kMaxValue ? _impl.state.styleAlpha[slot] : 0.0;

  /// Set fill or stroke [alpha] value associated with the given style
  /// [slot].
  BLResult setStyleAlpha(int slot, double alpha) =>
      _virt.setStyleAlpha(_impl, slot, alpha);

  /// Swaps fill and stroke styles, see [BLContextStyleSwapMode].
  BLResult swapStyles(int mode) => _virt.swapStyles(_impl, mode);

  // Fill Style & Options
  // --------------------

  int get fillStyleType => styleType(BLContextStyleSlot.kFill);

  BLResult getFillStyle(BLObjectCore out) =>
      getStyle(BLContextStyleSlot.kFill, out);

  BLResult getTransformedFillStyle(BLObjectCore out) =>
      getTransformedStyle(BLContextStyleSlot.kFill, out);

  BLResult setFillStyle(Object style, [int? transformMode]) =>
      _setStyleInternal(BLContextStyleSlot.kFill, style, transformMode);

  BLResult disableFillStyle() => disableStyle(BLContextStyleSlot.kFill);

  double get fillAlpha => _impl.state.styleAlpha[BLContextStyleSlot.kFill];

  BLResult setFillAlpha(double alpha) =>
      setStyleAlpha(BLContextStyleSlot.kFill, alpha);

  /// Returns fill-rule, see [BLFillRule].
  int get fillRule => _impl.state.fillRule;

  /// Sets fill-rule, see [BLFillRule].
  BLResult setFillRule(int fillRule) => _virt.setFillRule(_impl, fillRule);

  // Stroke Style & Options
  // ----------------------

  int get strokeStyleType => styleType(BLContextStyleSlot.kStroke);

  BLResult getStrokeStyle(BLObjectCore out) =>
      getStyle(BLContextStyleSlot.kStroke, out);

  BLResult getTransformedStrokeStyle(BLObjectCore out) =>
      getTransformedStyle(BLContextStyleSlot.kStroke, out);

  BLResult setStrokeStyle(Object style, [int? transformMode]) =>
      _setStyleInternal(BLContextStyleSlot.kStroke, style, transformMode);

  BLResult disableStrokeStyle() => disableStyle(BLContextStyleSlot.kStroke);

  double get strokeWidth => _impl.state.strokeOptions.width;
  double get strokeMiterLimit => _impl.state.strokeOptions.miterLimit;
  int get strokeJoin => _impl.state.strokeOptions.join;
  int get strokeStartCap => _impl.state.strokeOptions.startCap;
  int get strokeEndCap => _impl.state.strokeOptions.endCap;
  int get strokeTransformOrder => _impl.state.strokeOptions.transformOrder;
  double get strokeDashOffset => _impl.state.strokeOptions.dashOffset;
  List<double> get strokeDashArray => _impl.state.strokeOptions.dashArray;
  BLStrokeOptions get strokeOptions =>
      BLStrokeOptions.from(_impl.state.strokeOptions);

  BLResult setStrokeWidth(double width) => _virt.setStrokeWidth(_impl, width);

  BLResult setStrokeMiterLimit(double miterLimit) =>
      _virt.setStrokeMiterLimit(_impl, miterLimit);

  BLResult setStrokeJoin(int strokeJoin) =>
      _virt.setStrokeJoin(_impl, strokeJoin);

  BLResult setStrokeCap(int position, int strokeCap) =>
      _virt.setStrokeCap(_impl, position, strokeCap);

  BLResult setStrokeStartCap(int strokeCap) =>
      setStrokeCap(BLStrokeCapPosition.kStart, strokeCap);

  BLResult setStrokeEndCap(int strokeCap) =>
      setStrokeCap(BLStrokeCapPosition.kEnd, strokeCap);

  BLResult setStrokeCaps(int strokeCap) =>
      _virt.setStrokeCaps(_impl, strokeCap);

  BLResult setStrokeTransformOrder(int transformOrder) =>
      _virt.setStrokeTransformOrder(_impl, transformOrder);

  BLResult setStrokeDashOffset(double dashOffset) =>
      _virt.setStrokeDashOffset(_impl, dashOffset);

  BLResult setStrokeDashArray(List<double> dashArray) =>
      _virt.setStrokeDashArray(_impl, dashArray);

  BLResult setStrokeOptions(BLStrokeOptions options) =>
      _virt.setStrokeOptions(_impl, options);

  double get strokeAlpha => _impl.state.styleAlpha[BLContextStyleSlot.kStroke];

  BLResult setStrokeAlpha(double alpha) =>
      setStyleAlpha(BLContextStyleSlot.kStroke, alpha);

  // Clip Operations
  // ---------------

  /// Restores clipping to the last saved state or to the context default
  /// clipping if there is no saved state.
  BLResult restoreClipping() => _virt.restoreClipping(_impl);

  /// Clips to the rectangle [rect] ([BLRectI] or [BLRect]).
  BLResult clipToRect(Object rect) => rect is BLRectI
      ? _virt.clipToRectI(_impl, rect)
      : _virt.clipToRectD(_impl, rect as BLRect);

  /// `clip_to_rect(x, y, w, h)`.
  BLResult clipToRectD(double x, double y, double w, double h) =>
      _virt.clipToRectD(_impl, BLRect(x, y, w, h));

  // Clear Operations
  // ----------------

  /// Clear everything to a transparent black.
  BLResult clearAll() => _virt.clearAll(_impl);

  /// Clears a rectangle [rect] ([BLRectI] or [BLRect]).
  BLResult clearRect(Object rect) => rect is BLRectI
      ? _virt.clearRectI(_impl, rect)
      : _virt.clearRectD(_impl, rect as BLRect);

  /// `clear_rect(x, y, w, h)`.
  BLResult clearRectD(double x, double y, double w, double h) =>
      _virt.clearRectD(_impl, BLRect(x, y, w, h));

  // Fill Wrappers (Implicit / Explicit Style)
  // -----------------------------------------

  /// `_fill_geometry_op()`.
  BLResult _fillGeometryOp(int type, Object? data, Object? style) {
    if (style == null) return _virt.fillGeometry(_impl, type, data);
    if (style is BLRgba32) {
      return _virt.fillGeometryRgba32(_impl, type, data, style.value);
    }
    return _virt.fillGeometryExt(_impl, type, data, _styleObject(style));
  }

  /// `_stroke_geometry_op()`.
  BLResult _strokeGeometryOp(int type, Object? data, Object? style) {
    if (style == null) return _virt.strokeGeometry(_impl, type, data);
    if (style is BLRgba32) {
      return _virt.strokeGeometryRgba32(_impl, type, data, style.value);
    }
    return _virt.strokeGeometryExt(_impl, type, data, _styleObject(style));
  }

  /// `_fill_text_op_i()` / `_fill_text_op_d()`.
  BLResult _fillTextOp(
      Object origin, BLFont font, int op, Object data, Object? style) {
    if (origin is BLPointI) {
      if (style == null) {
        return _virt.fillTextOpI(_impl, origin, font, op, data);
      }
      if (style is BLRgba32) {
        return _virt.fillTextOpIRgba32(
            _impl, origin, font, op, data, style.value);
      }
      return _virt.fillTextOpIExt(
          _impl, origin, font, op, data, _styleObject(style));
    }
    final BLPoint o = origin as BLPoint;
    if (style == null) return _virt.fillTextOpD(_impl, o, font, op, data);
    if (style is BLRgba32) {
      return _virt.fillTextOpDRgba32(_impl, o, font, op, data, style.value);
    }
    return _virt.fillTextOpDExt(_impl, o, font, op, data, _styleObject(style));
  }

  /// `_stroke_text_op_i()` / `_stroke_text_op_d()`.
  BLResult _strokeTextOp(
      Object origin, BLFont font, int op, Object data, Object? style) {
    if (origin is BLPointI) {
      if (style == null) {
        return _virt.strokeTextOpI(_impl, origin, font, op, data);
      }
      if (style is BLRgba32) {
        return _virt.strokeTextOpIRgba32(
            _impl, origin, font, op, data, style.value);
      }
      return _virt.strokeTextOpIExt(
          _impl, origin, font, op, data, _styleObject(style));
    }
    final BLPoint o = origin as BLPoint;
    if (style == null) return _virt.strokeTextOpD(_impl, o, font, op, data);
    if (style is BLRgba32) {
      return _virt.strokeTextOpDRgba32(_impl, o, font, op, data, style.value);
    }
    return _virt.strokeTextOpDExt(
        _impl, o, font, op, data, _styleObject(style));
  }

  // Fill Operations
  // ---------------

  /// Fills everything non-clipped with the default fill style (or the
  /// explicit [style]).
  BLResult fillAll([Object? style]) {
    if (style == null) return _virt.fillAll(_impl);
    if (style is BLRgba32) return _virt.fillAllRgba32(_impl, style.value);
    return _virt.fillAllExt(_impl, _styleObject(style));
  }

  /// Fills a [box] ([BLBox] or [BLBoxI]).
  BLResult fillBox(Object box, [Object? style]) => _fillGeometryOp(
      box is BLBoxI ? BLGeometryType.kBoxI : BLGeometryType.kBoxD, box, style);

  /// `fill_box(x0, y0, x1, y1)`.
  BLResult fillBoxD(double x0, double y0, double x1, double y1,
          [Object? style]) =>
      fillBox(BLBox(x0, y0, x1, y1), style);

  /// Fills a rectangle [rect] ([BLRectI] or [BLRect]).
  BLResult fillRect(Object rect, [Object? style]) {
    if (rect is BLRectI) {
      if (style == null) return _virt.fillRectI(_impl, rect);
      if (style is BLRgba32) {
        return _virt.fillRectIRgba32(_impl, rect, style.value);
      }
      return _virt.fillRectIExt(_impl, rect, _styleObject(style));
    }
    final BLRect r = rect as BLRect;
    if (style == null) return _virt.fillRectD(_impl, r);
    if (style is BLRgba32) return _virt.fillRectDRgba32(_impl, r, style.value);
    return _virt.fillRectDExt(_impl, r, _styleObject(style));
  }

  /// `fill_rect(x, y, w, h)`.
  BLResult fillRectD(double x, double y, double w, double h, [Object? style]) =>
      fillRect(BLRect(x, y, w, h), style);

  /// Fills a [circle].
  BLResult fillCircle(BLCircle circle, [Object? style]) =>
      _fillGeometryOp(BLGeometryType.kCircle, circle, style);

  /// Fills an [ellipse].
  BLResult fillEllipse(BLEllipse ellipse, [Object? style]) =>
      _fillGeometryOp(BLGeometryType.kEllipse, ellipse, style);

  /// Fills a rounded rectangle [rr].
  BLResult fillRoundRect(BLRoundRect rr, [Object? style]) =>
      _fillGeometryOp(BLGeometryType.kRoundRect, rr, style);

  /// Fills a [chord].
  BLResult fillChord(BLArc chord, [Object? style]) =>
      _fillGeometryOp(BLGeometryType.kChord, chord, style);

  /// Fills a [pie].
  BLResult fillPie(BLArc pie, [Object? style]) =>
      _fillGeometryOp(BLGeometryType.kPie, pie, style);

  /// Fills a [triangle].
  BLResult fillTriangle(BLTriangle triangle, [Object? style]) =>
      _fillGeometryOp(BLGeometryType.kTriangle, triangle, style);

  /// Fills a polygon [poly] (`List<BLPoint>` or `List<BLPointI>`).
  BLResult fillPolygon(List<Object> poly, [Object? style]) => _fillGeometryOp(
      poly is List<BLPointI>
          ? BLGeometryType.kPolygonI
          : BLGeometryType.kPolygonD,
      poly,
      style);

  /// Fills an array of boxes (`List<BLBox>` or `List<BLBoxI>`).
  BLResult fillBoxArray(List<Object> array, [Object? style]) => _fillGeometryOp(
      array is List<BLBoxI>
          ? BLGeometryType.kArrayViewBoxI
          : BLGeometryType.kArrayViewBoxD,
      array,
      style);

  /// Fills an array of rectangles (`List<BLRect>` or `List<BLRectI>`).
  BLResult fillRectArray(List<Object> array, [Object? style]) =>
      _fillGeometryOp(
          array is List<BLRectI>
              ? BLGeometryType.kArrayViewRectI
              : BLGeometryType.kArrayViewRectD,
          array,
          style);

  /// Fills the given [path].
  BLResult fillPath(BLPath path, [Object? style]) =>
      _fillGeometryOp(BLGeometryType.kPath, path, style);

  /// Fills the given [path] translated by [origin].
  BLResult fillPathAt(BLPoint origin, BLPath path, [Object? style]) {
    if (style == null) return _virt.fillPathD(_impl, origin, path);
    if (style is BLRgba32) {
      return _virt.fillPathDRgba32(_impl, origin, path, style.value);
    }
    return _virt.fillPathDExt(_impl, origin, path, _styleObject(style));
  }

  /// Fills the passed geometry specified by geometry [type] and [data].
  BLResult fillGeometry(int type, Object? data, [Object? style]) =>
      _fillGeometryOp(type, data, style);

  /// Fills UTF-8 encoded [text] ([String] or [BLContextTextView]) by using
  /// the given [font] at [origin] ([BLPoint] or [BLPointI]).
  BLResult fillUtf8Text(Object origin, BLFont font, Object text,
          [Object? style]) =>
      _fillTextOp(
          origin, font, BLContextRenderTextOp.kUtf8, _utf8View(text), style);

  /// Fills UTF-16 encoded [text] ([Uint16List] or [BLContextTextView]).
  BLResult fillUtf16Text(Object origin, BLFont font, Object text,
          [Object? style]) =>
      _fillTextOp(
          origin, font, BLContextRenderTextOp.kUtf16, _utf16View(text), style);

  /// Fills UTF-32 encoded [text] ([Uint32List] or [BLContextTextView]).
  BLResult fillUtf32Text(Object origin, BLFont font, Object text,
          [Object? style]) =>
      _fillTextOp(
          origin, font, BLContextRenderTextOp.kUtf32, _utf32View(text), style);

  /// Fills a [glyphRun] by using the given [font] at [origin].
  BLResult fillGlyphRun(Object origin, BLFont font, BLGlyphRun glyphRun,
          [Object? style]) =>
      _fillTextOp(
          origin, font, BLContextRenderTextOp.kGlyphRun, glyphRun, style);

  /// Fills a source [mask] image at [origin] ([BLPoint] or [BLPointI]).
  BLResult fillMask(Object origin, BLImage mask,
      [BLRectI? maskArea, Object? style]) {
    if (origin is BLPointI) {
      if (style == null) return _virt.fillMaskI(_impl, origin, mask, maskArea);
      if (style is BLRgba32) {
        return _virt.fillMaskIRgba32(
            _impl, origin, mask, maskArea, style.value);
      }
      return _virt.fillMaskIExt(
          _impl, origin, mask, maskArea, _styleObject(style));
    }
    final BLPoint o = origin as BLPoint;
    if (style == null) return _virt.fillMaskD(_impl, o, mask, maskArea);
    if (style is BLRgba32) {
      return _virt.fillMaskDRgba32(_impl, o, mask, maskArea, style.value);
    }
    return _virt.fillMaskDExt(_impl, o, mask, maskArea, _styleObject(style));
  }

  // Stroke Operations
  // -----------------

  /// Strokes a [box] ([BLBox] or [BLBoxI]).
  BLResult strokeBox(Object box, [Object? style]) => _strokeGeometryOp(
      box is BLBoxI ? BLGeometryType.kBoxI : BLGeometryType.kBoxD, box, style);

  /// `stroke_box(x0, y0, x1, y1)`.
  BLResult strokeBoxD(double x0, double y0, double x1, double y1,
          [Object? style]) =>
      strokeBox(BLBox(x0, y0, x1, y1), style);

  /// Strokes a rectangle [rect] ([BLRectI] or [BLRect]).
  BLResult strokeRect(Object rect, [Object? style]) => _strokeGeometryOp(
      rect is BLRectI ? BLGeometryType.kRectI : BLGeometryType.kRectD,
      rect,
      style);

  /// `stroke_rect(x, y, w, h)`.
  BLResult strokeRectD(double x, double y, double w, double h,
          [Object? style]) =>
      strokeRect(BLRect(x, y, w, h), style);

  /// Strokes a [line].
  BLResult strokeLine(BLLine line, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kLine, line, style);

  /// `stroke_line(x0, y0, x1, y1)`.
  BLResult strokeLineD(double x0, double y0, double x1, double y1,
          [Object? style]) =>
      strokeLine(BLLine(x0, y0, x1, y1), style);

  /// Strokes a [circle].
  BLResult strokeCircle(BLCircle circle, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kCircle, circle, style);

  /// Strokes an [ellipse].
  BLResult strokeEllipse(BLEllipse ellipse, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kEllipse, ellipse, style);

  /// Strokes a rounded rectangle [rr].
  BLResult strokeRoundRect(BLRoundRect rr, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kRoundRect, rr, style);

  /// Strokes an [arc].
  BLResult strokeArc(BLArc arc, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kArc, arc, style);

  /// Strokes a [chord].
  BLResult strokeChord(BLArc chord, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kChord, chord, style);

  /// Strokes a [pie].
  BLResult strokePie(BLArc pie, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kPie, pie, style);

  /// Strokes a [triangle].
  BLResult strokeTriangle(BLTriangle triangle, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kTriangle, triangle, style);

  /// Strokes a polyline [poly] (`List<BLPoint>` or `List<BLPointI>`).
  BLResult strokePolyline(List<Object> poly, [Object? style]) =>
      _strokeGeometryOp(
          poly is List<BLPointI>
              ? BLGeometryType.kPolylineI
              : BLGeometryType.kPolylineD,
          poly,
          style);

  /// Strokes a polygon [poly] (`List<BLPoint>` or `List<BLPointI>`).
  BLResult strokePolygon(List<Object> poly, [Object? style]) =>
      _strokeGeometryOp(
          poly is List<BLPointI>
              ? BLGeometryType.kPolygonI
              : BLGeometryType.kPolygonD,
          poly,
          style);

  /// Strokes an array of boxes (`List<BLBox>` or `List<BLBoxI>`).
  BLResult strokeBoxArray(List<Object> array,
          [Object? style]) =>
      _strokeGeometryOp(
          array is List<BLBoxI>
              ? BLGeometryType.kArrayViewBoxI
              : BLGeometryType.kArrayViewBoxD,
          array,
          style);

  /// Strokes an array of rectangles (`List<BLRect>` or `List<BLRectI>`).
  BLResult strokeRectArray(List<Object> array, [Object? style]) =>
      _strokeGeometryOp(
          array is List<BLRectI>
              ? BLGeometryType.kArrayViewRectI
              : BLGeometryType.kArrayViewRectD,
          array,
          style);

  /// Strokes the given [path].
  BLResult strokePath(BLPath path, [Object? style]) =>
      _strokeGeometryOp(BLGeometryType.kPath, path, style);

  /// Strokes the given [path] translated by [origin].
  BLResult strokePathAt(BLPoint origin, BLPath path, [Object? style]) {
    if (style == null) return _virt.strokePathD(_impl, origin, path);
    if (style is BLRgba32) {
      return _virt.strokePathDRgba32(_impl, origin, path, style.value);
    }
    return _virt.strokePathDExt(_impl, origin, path, _styleObject(style));
  }

  /// Strokes the passed geometry specified by geometry [type] and [data].
  BLResult strokeGeometry(int type, Object? data, [Object? style]) =>
      _strokeGeometryOp(type, data, style);

  /// Strokes UTF-8 encoded [text] ([String] or [BLContextTextView]).
  BLResult strokeUtf8Text(Object origin, BLFont font, Object text,
          [Object? style]) =>
      _strokeTextOp(
          origin, font, BLContextRenderTextOp.kUtf8, _utf8View(text), style);

  /// Strokes UTF-16 encoded [text] ([Uint16List] or [BLContextTextView]).
  BLResult strokeUtf16Text(Object origin, BLFont font, Object text,
          [Object? style]) =>
      _strokeTextOp(
          origin, font, BLContextRenderTextOp.kUtf16, _utf16View(text), style);

  /// Strokes UTF-32 encoded [text] ([Uint32List] or [BLContextTextView]).
  BLResult strokeUtf32Text(Object origin, BLFont font, Object text,
          [Object? style]) =>
      _strokeTextOp(
          origin, font, BLContextRenderTextOp.kUtf32, _utf32View(text), style);

  /// Strokes a [glyphRun] by using the given [font] at [origin].
  BLResult strokeGlyphRun(Object origin, BLFont font, BLGlyphRun glyphRun,
          [Object? style]) =>
      _strokeTextOp(
          origin, font, BLContextRenderTextOp.kGlyphRun, glyphRun, style);

  // Image Blitting
  // --------------

  /// Blits [src] image at [origin] ([BLPoint] or [BLPointI]), optionally
  /// only [srcArea] of it.
  BLResult blitImage(Object origin, BLImage src, [BLRectI? srcArea]) =>
      origin is BLPointI
          ? _virt.blitImageI(_impl, origin, src, srcArea)
          : _virt.blitImageD(_impl, origin as BLPoint, src, srcArea);

  /// Blits [src] image scaled to fit [rect] ([BLRect] or [BLRectI]),
  /// optionally only [srcArea] of it.
  BLResult blitScaledImage(Object rect, BLImage src, [BLRectI? srcArea]) =>
      rect is BLRectI
          ? _virt.blitScaledImageI(_impl, rect, src, srcArea)
          : _virt.blitScaledImageD(_impl, rect as BLRect, src, srcArea);

  @override
  bool operator ==(Object other) => other is BLContext && equals(other);

  @override
  int get hashCode => d.impl.hashCode;
}

/// `BLInternal::make_inline_style()` for [BLRgba] / [BLRgba64], or the
/// style object itself.
BLObjectCore _styleObject(Object style) {
  if (style is BLObjectCore) return style;
  if (style is BLRgba) return BLVar.fromRgba(style);
  if (style is BLRgba64) return BLVar.fromRgba64(style);
  if (style is BLRgba32) return BLVar.fromRgba32(style);
  throw ArgumentError.value(style, 'style', 'not a style');
}

BLContextTextView _utf8View(Object text) {
  if (text is BLContextTextView) return text;
  if (text is String) {
    final Uint8List bytes = Uint8List.fromList(utf8.encode(text));
    return BLContextTextView(bytes, 0, bytes.length);
  }
  final Uint8List bytes = text as Uint8List;
  return BLContextTextView(bytes, 0, bytes.length);
}

BLContextTextView _utf16View(Object text) {
  if (text is BLContextTextView) return text;
  final Uint16List t = text as Uint16List;
  return BLContextTextView(
      t.buffer.asUint8List(t.offsetInBytes, t.lengthInBytes), 0, t.length);
}

BLContextTextView _utf32View(Object text) {
  if (text is BLContextTextView) return text;
  final Uint32List t = text as Uint32List;
  return BLContextTextView(
      t.buffer.asUint8List(t.offsetInBytes, t.lengthInBytes), 0, t.length);
}
