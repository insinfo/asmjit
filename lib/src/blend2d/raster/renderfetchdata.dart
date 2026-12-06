// Port of blend2d/raster/renderfetchdata_p.h and renderfetchdata.cpp.
//
// Upstream's `RenderFetchDataHeader` is followed in memory by the pipeline
// data (`get_pipeline_data()` returns the address right after the header);
// the port keeps the pipeline data in a `FetchData` member of the header
// ([RenderFetchDataHeader.pipelineData]). `RenderFetchDataSolid` only uses
// its `solid` part.

import '../core/format.dart' show FormatExt;
import '../core/gradient.dart';
import '../core/image.dart';
import '../core/matrix.dart';
import '../core/object.dart';
import '../core/pattern.dart';
import '../core/result.dart';
import '../core/geometry.dart';
import '../pipeline/pipedefs.dart';
import 'rastercontext.dart' show BLRasterContextImpl;

/// `bl::RasterEngine::RenderFetchDataHeader`.
class RenderFetchDataHeader {
  /// Signature if the fetch data is initialized, otherwise a Signature with
  /// PendingFlag bit set (last MSB).
  final Signature signature = Signature();

  /// Batch id.
  int batchId = 0;

  /// Non-atomic reference count (never manipulated concurrently by multiple
  /// threads, usually the user thread only).
  int refCount = 0;

  /// `extra.format` - pixel format of the source (possibly resolved to
  /// FRGB/ZERO, etc).
  int extraFormat = 0;

  /// `extra.custom[0]` - extra bits, which can be used by the rendering
  /// engine to store some essential information required to materialize the
  /// FetchData (only `custom[0]` is used upstream).
  int extraCustom0 = 0;

  /// The pipeline data that follows the header (`get_pipeline_data()`).
  final FetchData pipelineData = FetchData();

  /// The address of the native copy of this fetch data written to the arena
  /// of the batch [batchId] (asynchronous rendering, the port's addition,
  /// see mtfetchdata.dart).
  int nativeAddress = 0;

  /// `init_header(rc, format)` - initializes the fetch data header by
  /// resetting all header members and initializing the reference count to
  /// [rc].
  void initHeader(int rc, [int format = FormatExt.kNone]) {
    signature.reset();
    batchId = 0;
    refCount = rc;
    extraCustom0 = 0;
    extraFormat = format;
  }

  /// `is_solid()`.
  bool get isSolid => signature.isSolid;

  /// `retain(n)`.
  void retain([int n = 1]) => refCount += n;

  /// `get_pipeline_data()`.
  FetchData getPipelineData() => pipelineData;
}

/// `bl::RasterEngine::RenderFetchDataSolid`.
class RenderFetchDataSolid extends RenderFetchDataHeader {
  /// Copies the solid header and pipeline data of [other] (`*this = other`
  /// of the solid part).
  void copySolidFrom(RenderFetchDataHeader other) {
    signature.value = other.signature.value;
    batchId = other.batchId;
    refCount = other.refCount;
    extraFormat = other.extraFormat;
    extraCustom0 = other.extraCustom0;
    pipelineData.solid.prgb64 = other.pipelineData.solid.prgb64;
  }
}

/// `RenderFetchData::DestroyFunc`.
typedef RenderFetchDataDestroyFunc = void Function(
    BLRasterContextImpl ctxImpl, RenderFetchData fetchData);

/// `bl::RasterEngine::RenderFetchData`.
final class RenderFetchData extends RenderFetchDataHeader {
  /// Link to the external object holding the style data (BLImage or
  /// BLGradient).
  final BLObjectCore style = BLObjectCore();

  /// Releases this fetch_data to the rendering context, can only be called
  /// if the reference count is decreased to zero. Don't use manually.
  RenderFetchDataDestroyFunc? destroyFunc;

  /// `is_pending()`.
  bool get isPending => signature.hasPendingFlag;

  /// `fetch_type()`.
  int get fetchType => signature.fetchType;

  /// `image()`.
  BLImage get image => BLImage.view(style.d);

  /// `pattern()`.
  BLPattern get pattern => BLPattern.view(style.d);

  /// `gradient()`.
  BLGradient get gradient => BLGradient.view(style.d);

  /// `init_style_object(src)`.
  void initStyleObject(BLObjectCore src) => style.d.copyFrom(src.d);

  /// `init_destroy_func(fn)`.
  void initDestroyFunc(RenderFetchDataDestroyFunc fn) => destroyFunc = fn;

  /// `init_style_object_and_destroy_func(src, fn)`.
  void initStyleObjectAndDestroyFunc(
      BLObjectCore src, RenderFetchDataDestroyFunc fn) {
    initStyleObject(src);
    initDestroyFunc(fn);
  }

  /// `init_image_source(image_impl, area)`.
  void initImageSource(BLImagePrivateImpl imageImpl, BLRectI area) {
    assert(area.x >= 0);
    assert(area.y >= 0);
    assert(area.w >= 0);
    assert(area.h >= 0);

    final int srcStride = imageImpl.stride;
    final int srcBytesPerPixel = imageImpl.depth ~/ 8;

    FetchUtils.initImageSource(
        pipelineData.pattern,
        imageImpl.pixelData,
        imageImpl.pixelOffset + area.y * srcStride + area.x * srcBytesPerPixel,
        imageImpl.stride,
        area.w,
        area.h);
    // The port's addition: the image knows the native address of its pixels
    // (JIT pipelines read them in place).
    pipelineData.pattern.src
        .setDataAddress(imageImpl.pixelData, imageImpl.dataAddress);
  }

  /// `setup_pattern_blit(tx, ty)` - initializes the fetch data for a blit.
  /// Blits are never repeating and are always 1:1 (no scaling, no fractional
  /// translation).
  bool setupPatternBlit(int tx, int ty) {
    signature.value =
        FetchUtils.initPatternBlit(pipelineData.pattern, tx, ty).value;
    return true;
  }

  /// `setup_pattern_fx_fy(extend_mode, quality, bytes_per_pixel, tx_fixed,
  /// ty_fixed)`.
  bool setupPatternFxFy(int extendMode, int quality, int bytesPerPixel,
      int txFixed, int tyFixed) {
    signature.value = FetchUtils.initPatternFxFy(pipelineData.pattern,
            extendMode, quality, bytesPerPixel, txFixed, tyFixed)
        .value;
    return true;
  }

  /// `setup_pattern_affine(extend_mode, quality, bytes_per_pixel,
  /// transform)`.
  bool setupPatternAffine(
      int extendMode, int quality, int bytesPerPixel, BLMatrix2D transform) {
    signature.value = FetchUtils.initPatternAffine(
            pipelineData.pattern, extendMode, quality, bytesPerPixel, transform)
        .value;
    return !signature.hasPendingFlag;
  }

  /// `release(ctx_impl)`.
  void release(BLRasterContextImpl ctxImpl) {
    if (--refCount == 0) destroyFunc!(ctxImpl, this);
  }
}

/// `bl::RasterEngine::compute_pending_fetch_data()`.
BLResult computePendingFetchData(RenderFetchData fetchData) {
  // At the moment only gradients have support for pending fetch data
  // calculation.
  assert(fetchData.signature.isGradient);

  final BLGradientPrivateImpl gradientImpl =
      GradientInternal.getImpl(fetchData.style);
  final int lutSize = fetchData.pipelineData.gradient.lut.size;
  final int quality = fetchData.extraCustom0;

  // NOTE: Upstream returns `BL_ERROR_OUT_OF_MEMORY` if the LUT cannot be
  // allocated; Dart allocations don't fail that way.
  final BLGradientLUT lut = quality < BLGradientQuality.kDither
      ? GradientInternal.ensureLut32(gradientImpl, lutSize)
      : GradientInternal.ensureLut64(gradientImpl, lutSize);

  fetchData.signature.clearPendingBit();
  fetchData.pipelineData.gradient.lut.data = lut.data;
  fetchData.pipelineData.gradient.lut.owner = lut;
  return BLResultCode.kSuccess;
}
