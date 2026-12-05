// [AnalyticMaskFill]: the reference pipeline's analytic fill
// (`FillAnalytic_Base<CompOp>::fill_func()`, see fillgeneric.dart) with a
// compositor that stores the mask (`msk`) of each composited pixel to an A8
// buffer instead of compositing a source. This is not an upstream type; the
// raster tests use it to compare the coverage the rasterizer and the
// analytic fill produce (cells and bits are cleared like upstream's fill
// does) with upstream.

import 'dart:typed_data';

import '../../core/compop.dart';
import '../../core/format.dart';
import '../../pixelops/scalar.dart';
import '../pipedefs.dart';
import 'compopgeneric.dart';
import 'fetchgeneric.dart';
import 'fillgeneric.dart';

/// A `P8_Alpha` compositor that writes the mask instead of compositing.
final class CompOpMaskStoreA8 extends CompOpBaseA8 {
  CompOpMaskStoreA8() : super(BLCompOp.kSrcCopy, false, FetchSolid());

  @override
  int compositePixelOpaque(int dstPtr) {
    _store(dstPtr, 255);
    return dstPtr + 1;
  }

  @override
  int compositePixelMasked(int dstPtr, int m) {
    _store(dstPtr, m);
    return dstPtr + 1;
  }

  @override
  int compositeCSpanOpaque(int dstPtr, int w) =>
      compositeCSpanMasked(dstPtr, w, 255);

  @override
  int compositeCSpanMasked(int dstPtr, int w, int m) {
    // Copies of a buffer filled with `m` (a byte loop otherwise).
    final Uint8List fill = _fill;
    if (_fillValue != m) {
      fill.fillRange(0, fill.length, m);
      _fillValue = m;
    }
    final int end = dstPtr + w;
    for (int p = dstPtr; p < end; p += fill.length) {
      final int n = end - p < fill.length ? end - p : fill.length;
      _dst.setRange(p, p + n, fill);
    }
    return end;
  }

  @override
  int compositeVSpanWithGA(int dstPtr, Uint8List mask, int maskPtr, int w) {
    _dst.setRange(dstPtr, dstPtr + w, mask, maskPtr);
    return dstPtr + w;
  }

  final Uint8List _fill = Uint8List(256);
  int _fillValue = 0;
  Uint8List _dst = Uint8List(0);

  @override
  void bindDst(ContextData ctxData) {
    super.bindDst(ctxData);
    _dst = ctxData.dst.pixelData!;
  }

  @override
  int compositeVSpanWithoutGA(
      int dstPtr, Uint8List mask, int maskPtr, int globalAlpha, int w) {
    for (int i = 0; i < w; i++) {
      _store(
          dstPtr + i, PixelOpsScalar.udiv255(mask[maskPtr + i] * globalAlpha));
    }
    return dstPtr + w;
  }

  @pragma('vm:prefer-inline')
  void _store(int p, int m) => storeByte(p, m);
}

/// The analytic fill of the reference pipeline writing its masks to [dst]
/// (A8 pixels, [dstStride] bytes per row).
final class AnalyticMaskFill {
  /// Destination A8 pixels.
  final Uint8List dst;

  /// Destination stride (bytes).
  final int dstStride;

  final ContextData _ctxData = ContextData();
  final FetchData _fetchData = FetchData();
  final CompOpMaskStoreA8 _compOp = CompOpMaskStoreA8();

  AnalyticMaskFill(this.dst, this.dstStride) {
    _ctxData.dst.pixelData = dst;
    _ctxData.dst.pixelOffset = 0;
    _ctxData.dst.stride = dstStride;
    _ctxData.dst.format = FormatExt.kA8;
  }

  /// `fill_func(ctx_data, fill_data, fetch_data)`.
  void fillFunc(FillData fillData) =>
      fillAnalytic(_compOp, _ctxData, fillData, _fetchData);
}
