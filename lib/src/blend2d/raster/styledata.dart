// Port of blend2d/raster/styledata_p.h.
//
// Upstream's `StyleData` keeps `solid` and `non_solid` in a union; the port
// keeps both (only one of them is meaningful at a time, which is what the
// rendering context relies on).

import '../core/matrix.dart';
import '../core/rgba.dart';
import 'renderfetchdata.dart';

/// `StyleData::SolidData` - solid fetch data and the original color passed
/// to the `set_style()` API.
final class StyleSolidData extends RenderFetchDataSolid {
  /// `original.rgba` - solid color as passed to frontend (non-premultiplied
  /// RGBA float components).
  final BLRgba originalRgba = BLRgba.zero();

  /// `original.rgba32` - solid color as passed to frontend
  /// (non-premultiplied RGBA32 integer components).
  int originalRgba32 = 0;

  /// `original.rgba64` - solid color as passed to frontend
  /// (non-premultiplied RGBA64 integer components).
  int originalRgba64 = 0;

  void copyFrom(StyleSolidData other) {
    copySolidFrom(other);
    originalRgba.resetRgba(other.originalRgba);
    originalRgba32 = other.originalRgba32;
    originalRgba64 = other.originalRgba64;
  }

  /// Zeroes the solid data (part of `StyleData{}`).
  void zero() {
    signature.value = 0;
    batchId = 0;
    refCount = 0;
    extraFormat = 0;
    extraCustom0 = 0;
    pipelineData.solid.prgb64 = 0;
    originalRgba.reset();
    originalRgba32 = 0;
    originalRgba64 = 0;
  }
}

/// `bl::RasterEngine::StyleData`.
final class StyleData {
  /// Pointer to a fetch data - it points to either a separate
  /// `RenderFetchData` data or to [solid] data in this struct. Use
  /// [hasImplicitFetchData] to check whether fetch data points to external
  /// fetch data or to [solid].
  late RenderFetchDataHeader fetchData = solid;

  /// `solid`.
  final StyleSolidData solid = StyleSolidData();

  /// `non_solid.adjusted_transform` - style transformation matrix combined
  /// with the rendering context transformation matrix.
  final BLMatrix2D adjustedTransform = BLMatrix2D(0, 0, 0, 0, 0, 0);

  /// `make_fetch_data_implicit()`.
  void makeFetchDataImplicit() => fetchData = solid;

  /// `has_implicit_fetch_data()`.
  bool get hasImplicitFetchData => identical(fetchData, solid);

  /// `has_fetch_data()`.
  bool get hasFetchData => !hasImplicitFetchData;

  /// `get_render_fetch_data()`.
  RenderFetchData getRenderFetchData() => fetchData as RenderFetchData;

  /// `*this = StyleData{}`.
  void reset() {
    solid.zero();
    adjustedTransform.reset(0, 0, 0, 0, 0, 0);
    fetchData = solid;
  }

  /// `swap(other)`.
  void swap(StyleData other) {
    final StyleData tmp = StyleData()..copyFrom(this);
    copyFrom(other);
    other.copyFrom(tmp);
  }

  /// `copy_from(other)`.
  void copyFrom(StyleData other) {
    solid.copyFrom(other.solid);
    adjustedTransform.resetTo(other.adjustedTransform);
    fetchData = other.hasImplicitFetchData ? solid : other.fetchData;
  }
}
