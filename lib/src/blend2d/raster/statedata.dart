// Port of blend2d/raster/statedata_p.h (`RasterContextState`,
// `SavedState`). The shared fill/stroke states are only used by the
// asynchronous rendering context, which is not ported yet.

import 'dart:typed_data';

import '../core/context.dart';
import '../core/geometry.dart';
import '../core/matrix.dart';
import '../core/path.dart';
import 'styledata.dart';

/// `bl::RasterEngine::RasterContextState`.
final class RasterContextState extends BLContextState {
  /// The `transform_types_packed` union:
  ///
  ///   - `[0]` - `final_transform_fixed_type` - type of final transformation
  ///     matrix that scales to fixed point.
  ///   - `[1]` - `meta_transform_fixed_type` - type of meta transformation
  ///     matrix that scales to fixed point.
  ///   - `[2]` - `final_transform_type` - type of final transformation
  ///     matrix.
  ///   - `[3]` - `meta_transform_type` - type of meta transformation matrix.
  ///   - `[4]` - `identity_transform_type` - type of the identity
  ///     transformation matrix (used by Style API).
  ///
  /// `transform_types[mode]` (indexed by [BLContextStyleTransformMode]) is
  /// `[2 + mode]`.
  final Uint8List transformTypeData = Uint8List(5);

  int get finalTransformFixedType => transformTypeData[0];
  set finalTransformFixedType(int v) => transformTypeData[0] = v;

  int get metaTransformFixedType => transformTypeData[1];
  set metaTransformFixedType(int v) => transformTypeData[1] = v;

  int get finalTransformType => transformTypeData[2];
  set finalTransformType(int v) => transformTypeData[2] = v;

  int get metaTransformType => transformTypeData[3];
  set metaTransformType(int v) => transformTypeData[3] = v;

  int get identityTransformType => transformTypeData[4];
  set identityTransformType(int v) => transformTypeData[4] = v;

  /// `transform_types[mode]`.
  int transformTypes(int mode) => transformTypeData[2 + mode];

  /// `transform_types_packed` (the first 4 type bytes).
  int get transformTypesPacked =>
      transformTypeData[0] |
      (transformTypeData[1] << 8) |
      (transformTypeData[2] << 16) |
      (transformTypeData[3] << 24);

  set transformTypesPacked(int v) {
    transformTypeData[0] = v;
    transformTypeData[1] = v >>> 8;
    transformTypeData[2] = v >>> 16;
    transformTypeData[3] = v >>> 24;
  }

  /// Global alpha as integer (0..255 or 0..65535).
  int globalAlphaI = 0;

  /// Current fill or stroke alpha converted to integer indexed by style
  /// slot, see [BLContextStyleSlot].
  final Uint32List styleAlphaI = Uint32List(2);

  /// Curve flattening tolerance scaled by `fp_scale_d`.
  double toleranceFixedD = 0.0;

  /// Fill and stroke styles.
  final List<StyleData> style = <StyleData>[StyleData(), StyleData()];

  /// Integral offset to add to input coordinates in case integral transform
  /// is ok.
  final BLPointI translationI = BLPointI();

  /// Meta matrix scaled by `fp_scale`.
  final BLMatrix2D metaTransformFixed = BLMatrix2D();

  /// Result of `(meta_transform * user_transform) * fp_scale`.
  final BLMatrix2D finalTransformFixed = BLMatrix2D();

  /// Meta clip-box (int).
  final BLBoxI metaClipBoxI = BLBoxI();

  /// Final clip box (int).
  final BLBoxI finalClipBoxI = BLBoxI();

  /// Final clip-box (double).
  final BLBox finalClipBoxD = BLBox();
}

/// `bl::RasterEngine::SavedState`.
final class SavedState {
  /// Link to the previous state.
  SavedState? prevState;

  /// State ID (only valid if a cookie was used), an unsigned 64-bit value.
  int stateId = 0;

  /// Context hints.
  final BLContextHints hints = BLContextHints();

  /// Composition operator.
  int compOp = 0;

  /// Fill rule.
  int fillRule = 0;

  /// Current type of a style object of fill and stroke operations indexed
  /// by [BLContextStyleSlot].
  final Uint8List styleType = Uint8List(2);

  /// Clip mode.
  int clipMode = 0;

  /// Copy of previous `BLRasterContextImpl::_context_flags`.
  int prevContextFlags = 0;

  /// `transform_types_packed`.
  int transformTypesPacked = 0;

  /// Global alpha as integer (0..255 or 0..65535).
  int globalAlphaI = 0;

  /// Alpha value (0..255 or 0..65535).
  final Uint32List styleAlphaI = Uint32List(2);

  /// Global alpha value [0, 1].
  double globalAlpha = 0.0;

  /// Fill and stroke alpha values [0, 1].
  final Float64List styleAlpha = Float64List(2);

  /// Fill and stroke styles.
  final List<StyleData> style = <StyleData>[StyleData(), StyleData()];

  /// Approximation options.
  final BLApproximationOptions approximationOptions = BLApproximationOptions();

  /// Stroke options.
  final BLStrokeOptions strokeOptions = BLStrokeOptions();

  /// Final clip_box (double).
  final BLBox finalClipBoxD = BLBox();

  /// Integral translation, if possible.
  final BLPointI translationI = BLPointI();

  /// Meta or final transformation matrix (depending on flags).
  final BLMatrix2D altTransform = BLMatrix2D();

  /// User transformation matrix.
  final BLMatrix2D userTransform = BLMatrix2D();
}
