// Port of the parts of blend2d/raster/rendercommand_p.h used by the
// synchronous rendering context (the payloads passed to
// `CommandProcSync`). The render command queue itself is only used by the
// asynchronous rendering context, which is not ported yet.

import '../core/geometry.dart';
import '../core/image.dart' show BLImagePrivateImpl;

/// `bl::RasterEngine::RenderCommandType`.
abstract final class RenderCommandType {
  static const int kNone = 0;
  static const int kFillBoxA = 1;
  static const int kFillBoxU = 2;
  static const int kFillAnalytic = 3;
  static const int kFillBoxMaskA = 4;
}

/// `bl::RasterEngine::RenderCommandFlags`.
abstract final class RenderCommandFlags {
  /// No flags specified.
  static const int kNoFlags = 0x00;

  /// The command holds `_source.fetch_data` (the operation is non-solid,
  /// fetch-data is valid and used).
  static const int kHasStyleFetchData = 0x10;

  /// The command retains `_source.fetch_data`, which must be released during
  /// batch finalization.
  static const int kRetainsStyleFetchData = 0x20;

  /// The command retains `_payload.mask_raw.mask_image_i`, which must be
  /// released during batch finalization.
  static const int kRetainsMaskFetchData = 0x40;

  /// The command retains `_payload.mask_fetch_data`, which must be released
  /// during batch finalization.
  static const int kRetainsMaskImageData = 0x80;
}

/// `RenderCommand::FillBoxMaskA` - FillBoxWithMaskA payload, special case
/// for aligned fills with aligned mask.
final class RenderCommandFillBoxMaskA {
  /// `mask_image_i`.
  BLImagePrivateImpl? maskImageI;

  /// `mask_offset_i`.
  final BLPointI maskOffsetI = BLPointI();

  /// `box_i`.
  final BLBoxI boxI = BLBoxI();
}
