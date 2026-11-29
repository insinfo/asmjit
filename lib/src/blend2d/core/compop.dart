// Port of blend2d/core/compop_p.h (bl::CompOpExt, bl::CompOpFlags,
// bl::CompOpSolidId) and of the public `BLCompOp` enum of
// blend2d/core/context.h.
//
// `BLCompOp` lives here because the rendering context is ported later: the
// context module must reuse (import/re-export) this definition instead of
// redefining it.

/// `BLCompOp` - composition & blending operator (blend2d/core/context.h).
abstract final class BLCompOp {
  /// Source-over [default].
  static const int kSrcOver = 0;

  /// Source-copy.
  static const int kSrcCopy = 1;

  /// Source-in.
  static const int kSrcIn = 2;

  /// Source-out.
  static const int kSrcOut = 3;

  /// Source-atop.
  static const int kSrcAtop = 4;

  /// Destination-over.
  static const int kDstOver = 5;

  /// Destination-copy [nop].
  static const int kDstCopy = 6;

  /// Destination-in.
  static const int kDstIn = 7;

  /// Destination-out.
  static const int kDstOut = 8;

  /// Destination-atop.
  static const int kDstAtop = 9;

  /// Xor.
  static const int kXor = 10;

  /// Clear.
  static const int kClear = 11;

  /// Plus.
  static const int kPlus = 12;

  /// Minus.
  static const int kMinus = 13;

  /// Modulate.
  static const int kModulate = 14;

  /// Multiply.
  static const int kMultiply = 15;

  /// Screen.
  static const int kScreen = 16;

  /// Overlay.
  static const int kOverlay = 17;

  /// Darken.
  static const int kDarken = 18;

  /// Lighten.
  static const int kLighten = 19;

  /// Color dodge.
  static const int kColorDodge = 20;

  /// Color burn.
  static const int kColorBurn = 21;

  /// Linear burn.
  static const int kLinearBurn = 22;

  /// Linear light.
  static const int kLinearLight = 23;

  /// Pin light.
  static const int kPinLight = 24;

  /// Hard-light.
  static const int kHardLight = 25;

  /// Soft-light.
  static const int kSoftLight = 26;

  /// Difference.
  static const int kDifference = 27;

  /// Exclusion.
  static const int kExclusion = 28;

  /// Count of composition & blending operators.
  static const int kMaxValue = 28;
}

/// `bl::CompOpExt` - composition operator that extends [BLCompOp] (used
/// internally by the pipeline).
abstract final class CompOpExt {
  static const int kSrcOver = BLCompOp.kSrcOver;
  static const int kSrcCopy = BLCompOp.kSrcCopy;
  static const int kSrcIn = BLCompOp.kSrcIn;
  static const int kSrcOut = BLCompOp.kSrcOut;
  static const int kSrcAtop = BLCompOp.kSrcAtop;
  static const int kDstOver = BLCompOp.kDstOver;
  static const int kDstCopy = BLCompOp.kDstCopy;
  static const int kDstIn = BLCompOp.kDstIn;
  static const int kDstOut = BLCompOp.kDstOut;
  static const int kDstAtop = BLCompOp.kDstAtop;
  static const int kXor = BLCompOp.kXor;
  static const int kClear = BLCompOp.kClear;
  static const int kPlus = BLCompOp.kPlus;
  static const int kMinus = BLCompOp.kMinus;
  static const int kModulate = BLCompOp.kModulate;
  static const int kMultiply = BLCompOp.kMultiply;
  static const int kScreen = BLCompOp.kScreen;
  static const int kOverlay = BLCompOp.kOverlay;
  static const int kDarken = BLCompOp.kDarken;
  static const int kLighten = BLCompOp.kLighten;
  static const int kColorDodge = BLCompOp.kColorDodge;
  static const int kColorBurn = BLCompOp.kColorBurn;
  static const int kLinearBurn = BLCompOp.kLinearBurn;
  static const int kLinearLight = BLCompOp.kLinearLight;
  static const int kPinLight = BLCompOp.kPinLight;
  static const int kHardLight = BLCompOp.kHardLight;
  static const int kSoftLight = BLCompOp.kSoftLight;
  static const int kDifference = BLCompOp.kDifference;
  static const int kExclusion = BLCompOp.kExclusion;

  static const int kAlphaInv = BLCompOp.kMaxValue + 1;

  static const int kMaxValue = kAlphaInv;
}

/// `bl::kCompOpExtCount`.
const int kCompOpExtCount = CompOpExt.kMaxValue + 1;

/// `bl::CompOpFlags` - composition operator flags.
abstract final class CompOpFlags {
  /// No flags.
  static const int kNone = 0;

  /// TypeA operator - "D*(1-M) + Op(D, S)*M" == "Op(D, S * M)".
  static const int kTypeA = 0x00000001;

  /// TypeB operator - "D*(1-M) + Op(D, S)*M" == "Op(D, S * M) + D * (1 - M)".
  static const int kTypeB = 0x00000002;

  /// TypeC operator - cannot be simplified.
  static const int kTypeC = 0x00000004;

  /// Non-separable operator.
  static const int kNonSeparable = 0x00000008;

  /// Uses `Dc` (destination color or luminance channel).
  static const int kDc = 0x00000010;

  /// Uses `Da` (destination alpha channel).
  static const int kDa = 0x00000020;

  /// Uses both `Dc` and `Da`.
  static const int kDc_Da = 0x00000030;

  /// Uses `Sc` (source color or luminance channel).
  static const int kSc = 0x00000040;

  /// Uses `Sa` (source alpha channel).
  static const int kSa = 0x00000080;

  /// Uses both `Sc` and `Sa`.
  static const int kSc_Sa = 0x000000C0;

  /// Destination is never changed (NOP).
  static const int kNop = 0x00000800;

  /// Destination is changed only if `Da != 0`.
  static const int kNopIfDaEq0 = 0x00001000;

  /// Destination is changed only if `Da != 1`.
  static const int kNopIfDaEq1 = 0x00002000;

  /// Destination is changed only if `Sa != 0`.
  static const int kNopIfSaEq0 = 0x00004000;

  /// Destination is changed only if `Sa != 1`.
  static const int kNopIfSaEq1 = 0x00008000;
}

/// `bl::CompOpSolidId` - a simplification of a composition operator that
/// leads to a solid fill.
abstract final class CompOpSolidId {
  /// Source pixels are used (must be zero, it's combined with rendering
  /// context flags).
  static const int kNone = 0;

  /// Source pixels are always treated as transparent zero (all 0).
  static const int kTransparent = 1;

  /// Source pixels are always treated as opaque black (R|G|B=0 A=1).
  static const int kOpaqueBlack = 2;

  /// Source pixels are always treated as opaque white (R|G|B=1 A=1).
  static const int kOpaqueWhite = 3;

  /// Source pixels are always treated as transparent zero (all 0) and this
  /// composition operator is also a NOP.
  static const int kAlwaysNop = 4;

  static const int kMaxValue = 4;
}
