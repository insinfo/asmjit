// Port of blend2d/raster/rasterdefs_p.h and the constants of
// blend2d/raster/rastercontext_p.h.

import '../core/api.dart' show BLExtendMode;
import '../core/geometry.dart' show BLFillRule;

/// `bl::RasterEngine::TargetDepth` - the number of bits per a single color
/// channel, rounded up to 8 or 16.
abstract final class TargetDepth {
  static const int kU8 = 0;
  static const int kU16 = 1;
  static const int kF32 = 2;
}

/// `bl::RasterEngine::RenderingMode`.
abstract final class RenderingMode {
  static const int kSync = 0;
  static const int kAsync = 1;
}

/// `bl::RasterEngine::ContextFlags` - rendering context flags that represent
/// the following states:
///
///  - no flags - no flags describe a no-operation conditions used to quickly
///    reject render calls.
///
///  - fetch flags - fetch flags describe a fetch data state.
///
///  - shared flags - describe shared states used by multithreaded rendering.
///
///  - informative flags - other flags like integral translation.
///
///  - weak state flags - book keeping flags that describe which states must
///    be saved to `SavedState` before they can be modified. Used by
///    `save()`, `restore()`, and by all other functions that manipulate the
///    context state. When the rendering context is created, all WEAK state
///    flags are false, which means that there is no previous state where to
///    save.
abstract final class ContextFlags {
  /// No flags set.
  static const int kNoFlagsSet = 0;

  /// Reserved for solic color override - set during render call dispatching.
  static const int kSolidOverride = 0x00000003;

  /// The operation is always NOP regardless of the composition operator,
  /// source, etc...
  static const int kNoOperation = 0x00000004;

  /// Global alpha is zero.
  static const int kNoGlobalAlpha = 0x00000008;

  /// Start of fill/stroke 'no' alpha.
  static const int kNoBaseAlpha = 0x00000010;

  /// Fill alpha is zero.
  static const int kNoFillAlpha = kNoBaseAlpha << 0;

  /// Stroke alpha is zero.
  static const int kNoStrokeAlpha = kNoBaseAlpha << 1;

  /// Start of fill/stroke 'no' flags.
  static const int kNoBaseStyle = 0x00000040;

  /// Fill style is invalid or none.
  static const int kNoFillStyle = kNoBaseStyle << 0;

  /// Stroke style is invalid or none.
  static const int kNoStrokeStyle = kNoBaseStyle << 1;

  static const int kNoFillAndStrokeAlpha = kNoFillAlpha | kNoStrokeAlpha;
  static const int kNoFillAndStrokeStyle = kNoFillStyle | kNoStrokeStyle;

  /// User clip-rect is empty.
  static const int kNoClipRect = 0x00000100;

  /// User clip-mask is empty.
  static const int kNoClipMask = 0x00000200;

  /// Meta transform is invalid.
  static const int kNoMetaTransform = 0x00000400;

  /// User transform is invalid.
  static const int kNoUserTransform = 0x00000800;

  /// One or more stroke parameter is invalid (never set upstream).
  static const int kNoStrokeOptions = 0x00001000;

  /// All 'no' flags.
  static const int kNoAllFlags = 0x00003FFF;

  /// A combination of no-clear flags that would prevent a clear all
  /// operation.
  static const int kNoClearOpAll =
      kSolidOverride | kNoClipRect | kNoClipMask | kNoOperation;

  /// A combination of no-clear flags that would prevent a clear geometry
  /// operation.
  static const int kNoClearOp =
      kNoClearOpAll | kNoMetaTransform | kNoUserTransform;

  /// A combination of no-fill flags used by a fill-all render call with an
  /// explicit style.
  static const int kNoFillOpAllExplicit = kSolidOverride |
      kNoGlobalAlpha |
      kNoFillAlpha |
      kNoClipRect |
      kNoClipMask |
      kNoOperation;

  /// A combination of no-fill flags used by a fill-all render call with a
  /// default style.
  static const int kNoFillOpAllImplicit = kNoFillOpAllExplicit | kNoFillStyle;

  /// A combination of no-fill flags used by a geometry render call with an
  /// explicit style.
  static const int kNoFillOpExplicit =
      kNoFillOpAllExplicit | kNoMetaTransform | kNoUserTransform;

  /// A combination of no-fill flags used by a geometry render call with a
  /// default style.
  static const int kNoFillOpImplicit = kNoFillOpExplicit | kNoFillStyle;

  /// A combination of no-stroke flags used by a geometry render call with an
  /// explicit style.
  static const int kNoStrokeOpExplicit = kSolidOverride |
      kNoGlobalAlpha |
      kNoStrokeAlpha |
      kNoStrokeOptions |
      kNoClipRect |
      kNoClipMask |
      kNoOperation |
      kNoMetaTransform |
      kNoUserTransform;

  /// A combination of no-stroke flags used by a geometry render call with a
  /// default style.
  static const int kNoStrokeOpImplicit = kNoStrokeOpExplicit | kNoStrokeStyle;

  /// A combination of no-blit flags.
  static const int kNoBlitFlags = kSolidOverride |
      kNoGlobalAlpha |
      kNoClipRect |
      kNoClipMask |
      kNoMetaTransform |
      kNoUserTransform |
      kNoOperation;

  /// Start of non-solid fill/stroke flag.
  static const int kFetchDataBase = 0x00004000;

  /// Fill style is not solid nor none.
  static const int kFetchDataFill = kFetchDataBase << 0;

  /// Stroke style is not solid nor none.
  static const int kFetchDataStroke = kFetchDataBase << 1;

  /// Invalid style (only used for error checking).
  static const int kFetchDataInvalidStyle = kFetchDataBase << 2;

  static const int kFetchDataFillAndStroke = kFetchDataFill | kFetchDataStroke;

  /// Configuration (tolerance).
  ///
  /// NOTE: Upstream writes `0x001000000` (9 hex digits, i.e. `0x01000000`,
  /// the same bit as [kWeakStateInvalidStyle]). The value is kept.
  static const int kWeakStateConfig = 0x001000000;

  /// Clip state.
  static const int kWeakStateClip = 0x00200000;

  /// Start of fill/stroke style flags.
  static const int kWeakStateBaseStyle = 0x00400000;

  /// Fill style state.
  static const int kWeakStateFillStyle = kWeakStateBaseStyle << 0;

  /// Stroke style state.
  static const int kWeakStateStrokeStyle = kWeakStateBaseStyle << 1;

  /// Invalid style state (only used for error checking).
  static const int kWeakStateInvalidStyle = kWeakStateBaseStyle << 2;

  /// Stroke params state.
  static const int kWeakStateStrokeOptions = 0x02000000;

  /// Meta transform state.
  static const int kWeakStateMetaTransform = 0x04000000;

  /// User transform state.
  static const int kWeakStateUserTransform = 0x08000000;

  /// All states' flags.
  static const int kWeakStateAllFlags = 0x0FF00000;

  /// Final translation matrix is just a scale of `fp_scale_d()` and integral
  /// translation.
  static const int kInfoIntegralTranslation = 0x10000000;

  /// Shared fill-state has valid data.
  static const int kSharedStateFill = 0x00020000;

  /// Shared stroke-state has valid base-stroke data.
  static const int kSharedStateStrokeBase = 0x00040000;

  /// Shared stroke-state has valid extended-stroke data.
  static const int kSharedStateStrokeExt = 0x00080000;

  /// A combination of all `kShared...` flags.
  static const int kSharedStateAllFlags =
      kSharedStateFill | kSharedStateStrokeBase | kSharedStateStrokeExt;

  /// Marks command/job queues being full or pools exhausted (asynchronous
  /// rendering only).
  static const int kMTFullOrExhausted = 0x80000000;

  /// Flags that must always be preserved during state switching.
  static const int kPreservedFlags = kMTFullOrExhausted;
}

/// `BLRasterContextSolidFormatId` - indexes to
/// `BLRasterContextImpl::solid_format_table`, which describes pixel formats
/// used by solid fills.
abstract final class BLRasterContextSolidFormatId {
  static const int kArgb = 0;
  static const int kFrgb = 1;
  static const int kZero = 2;
  static const int kCount = 3;
}

/// `BL_RASTER_CONTEXT_PREFERRED_FILL_RULE` - preferred fill-rule (fastest)
/// to use when the fill-rule doesn't matter.
const int blRasterContextPreferredFillRule = BLFillRule.kEvenOdd;

/// `BL_RASTER_CONTEXT_PREFERRED_BLIT_EXTEND` - preferred extend mode
/// (fastest) to use when blitting images.
const int blRasterContextPreferredBlitExtend = BLExtendMode.kReflect;

/// `BL_RASTER_CONTEXT_MINIMUM_ASYNC_PATH_SIZE`.
const int blRasterContextMinimumAsyncPathSize = 10;

/// `BL_RASTER_CONTEXT_MAXIMUM_EMBEDDED_TEXT_SIZE`.
const int blRasterContextMaximumEmbeddedTextSize = 256;

/// `BL_RASTER_CONTEXT_DEFAULT_SAVED_STATE_LIMIT`.
const int blRasterContextDefaultSavedStateLimit = 4096;

/// `BL_RASTER_CONTEXT_DEFAULT_COMMAND_QUEUE_LIMIT`.
const int blRasterContextDefaultCommandQueueLimit = 10240;
