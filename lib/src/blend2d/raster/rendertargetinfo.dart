// Port of blend2d/raster/rendertargetinfo_p.h and rendertargetinfo.cpp.

/// `bl::RasterEngine::RenderTargetInfo`.
final class RenderTargetInfo {
  // Type of a pixel component (`PixelComponentType`).
  static const int kPixelComponentUInt8 = 0;
  static const int kPixelComponentUInt16 = 1;
  static const int kPixelComponentFloat32 = 2;
  static const int kPixelComponentCount = 3;

  /// Pixel component type, see `kPixelComponent...`.
  final int pixelComponentType;

  /// Reserved for future use.
  final int reserved;

  /// Full alpha value (255 or 65535).
  final int fullAlphaI;

  /// Fixed point shift (able to multiply / divide by fp_scale).
  final int fpShiftI;

  /// Fixed point scale as int (either 256 or 65536).
  final int fpScaleI;

  /// Fixed point mask calculated as `fpScaleI - 1`.
  final int fpMaskI;

  /// Full alpha (255 or 65535) stored as `double`.
  final double fullAlphaD;

  /// Fixed point scale as double (either 256.0 or 65536.0).
  final double fpScaleD;

  const RenderTargetInfo(
      this.pixelComponentType,
      this.reserved,
      this.fullAlphaI,
      this.fpShiftI,
      this.fpScaleI,
      this.fpMaskI,
      this.fullAlphaD,
      this.fpScaleD);

  /// The zero-initialized info (`render_target_info {}`).
  static const RenderTargetInfo empty =
      RenderTargetInfo(0, 0, 0, 0, 0, 0, 0.0, 0.0);

  /// `ROW(PixelComponentType, FpBits, FullAlpha)`.
  ///
  /// NOTE: Upstream stores `uint16_t(FullAlpha)` (1.0 truncates to 1 for
  /// floats) and `double(FullAlpha)`.
  const RenderTargetInfo._row(
      int type, int fpBits, int fullAlphaI, double fullAlphaD)
      : this(type, 0, fullAlphaI, fpBits, 1 << fpBits, (1 << fpBits) - 1,
            fullAlphaD, (1 << fpBits) * 1.0);
}

/// `bl::RasterEngine::render_target_info_by_component_type[]`.
const List<RenderTargetInfo> renderTargetInfoByComponentType =
    <RenderTargetInfo>[
  RenderTargetInfo._row(RenderTargetInfo.kPixelComponentUInt8, 8, 255, 255.0),
  RenderTargetInfo._row(
      RenderTargetInfo.kPixelComponentUInt16, 16, 65535, 65535.0),
  RenderTargetInfo._row(RenderTargetInfo.kPixelComponentFloat32, 16, 1, 1.0),
];
