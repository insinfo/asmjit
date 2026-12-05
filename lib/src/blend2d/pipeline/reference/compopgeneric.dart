// Port of blend2d/pipeline/reference/compopgeneric_p.h (`CompOp_SrcCopy_Op`,
// `CompOp_SrcOver_Op`, `CompOp_Plus_Op` and `CompOp_Base`).
//
// Upstream's `CompOp_Base<Op, PixelT, FetchOp, kDstBPP>` is instantiated
// per operator, pixel type and fetcher. The port has one final class per
// operator and destination pixel type ([CompOpSrcCopyP32], ...,
// [CompOpPlusA8]) that holds its [FetchOp] (called through the base class)
// and inlines the operator in every composite loop. The destination is the
// [ContextData] image bound by [CompOpBase.bindDst]; pointers are byte
// indexes into it.
//
// When the fetcher is solid (`FetchOp::kIsSolid`) the loops fetch the source
// pixel once per span instead of once per pixel; `FetchSolid::fetch()` has
// no side effects and returns the same pixel, so the results are identical.
//
// `P8_Alpha` compositors take the alpha of the `P32_A8R8G8B8` pixels the
// fetchers produce (see pixelgeneric.dart).

import 'dart:typed_data';

import '../../core/compop.dart';
import '../../pixelops/scalar.dart';
import '../pipedefs.dart';
import 'fetchgeneric.dart';
import 'pixelgeneric.dart';

/// `CompOp_Base<OpT, PixelT, FetchOp, kDstBPP>` - the interface used by the
/// fill functions.
abstract base class CompOpBase {
  /// `kDstBPP`.
  final int dstBpp;

  /// `kCompOp`.
  final int compOp;

  /// `kOptimizeOpaque`.
  final bool optimizeOpaque;

  /// `FetchOp fetch_op`.
  final FetchOp fetchOp;

  /// Whether [fetchOp] is solid (`FetchOp::kIsSolid`).
  final bool _solid;

  CompOpBase(this.dstBpp, this.compOp, this.optimizeOpaque, this.fetchOp)
      : _solid = fetchOp.isSolid;

  /// Binds the destination pixel buffer of [ctxData] (upstream passes
  /// `uint8_t* dst_ptr` around).
  void bindDst(ContextData ctxData);

  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
          int yPos, int rectWidth) =>
      fetchOp.rectInitFetch(ctxData, fetchData, xPos, yPos, rectWidth);

  void rectStartX(int xPos) => fetchOp.rectStartX(xPos);

  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) =>
      fetchOp.spanInitY(ctxData, fetchData, yPos);

  void spanStartX(int xPos) => fetchOp.spanStartX(xPos);

  void spanAdvanceX(int xPos, int xDiff) => fetchOp.spanAdvanceX(xPos, xDiff);

  void spanEndX(int xPos) => fetchOp.spanEndX(xPos);

  void advanceY() => fetchOp.advanceY();

  /// `composite_pixel_opaque(dst_ptr)`.
  int compositePixelOpaque(int dstPtr);

  /// `composite_pixel_masked(dst_ptr, m)`.
  int compositePixelMasked(int dstPtr, int m);

  /// `compositeCSpanOpaque(dst_ptr, w)`.
  int compositeCSpanOpaque(int dstPtr, int w);

  /// `compositeCSpanMasked(dst_ptr, w, m)`.
  int compositeCSpanMasked(int dstPtr, int w, int m);

  /// `compositeCSpan(dst_ptr, w, m)`.
  int compositeCSpan(int dstPtr, int w, int m) {
    if (optimizeOpaque && m == 255) {
      return compositeCSpanOpaque(dstPtr, w);
    } else {
      return compositeCSpanMasked(dstPtr, w, m);
    }
  }

  /// `compositeVSpanWithGA(dst_ptr, mask_ptr, w)`.
  int compositeVSpanWithGA(int dstPtr, Uint8List mask, int maskPtr, int w);

  /// `compositeVSpanWithoutGA(dst_ptr, mask_ptr, global_alpha, w)`.
  int compositeVSpanWithoutGA(
      int dstPtr, Uint8List mask, int maskPtr, int globalAlpha, int w);
}

/// `CompOp_Base` specialization for `P32_A8R8G8B8` destinations (4 bytes
/// per pixel, `PixelIO<P32_A8R8G8B8, kPRGB32>` loads and stores).
///
/// The composite loops (`_pixel*`, `_cSpan*` and `_vSpan*` of the
/// subclasses) work on a `Uint32List` view of the destination, indexed by
/// pixel, when its pixels are 4-byte aligned (always the case for
/// [BLImage] data); otherwise each span is copied to an aligned scratch
/// buffer, composited and copied back. Non-solid sources are fetched in
/// batches ([FetchOp.fetchN]) into [_srcBuf], in the same order as
/// upstream's one `fetch()` per pixel.
abstract base class CompOpBaseP32 extends CompOpBase {
  /// Pixels fetched (and composited through the scratch buffer) per batch.
  static const int kBatchSize = 128;

  Uint8List _u8 = _emptyU8;
  Uint32List _d32 = _emptyD32;
  bool _aligned = false;

  /// Pixels per batch: [kBatchSize], or 1 when the source pixels are in the
  /// destination buffer (upstream reads each source pixel right before
  /// compositing it).
  int _batch = kBatchSize;

  /// Fetched source pixels.
  final Uint32List _srcBuf = Uint32List(kBatchSize);

  /// [kBatchSize] copies of [_fillPixel] (`-1`: none yet), copied by solid
  /// SrcCopy spans.
  final Uint32List _fillBuf = Uint32List(kBatchSize);
  int _fillPixel = -1;

  /// Destination pixels of an unaligned span.
  final Uint32List _tmp = Uint32List(kBatchSize);
  late final Uint8List _tmp8 = Uint8List.view(_tmp.buffer);

  CompOpBaseP32(int compOp, bool optimizeOpaque, FetchOp fetchOp)
      : super(4, compOp, optimizeOpaque, fetchOp);

  @override
  void bindDst(ContextData ctxData) {
    final Uint8List data = ctxData.dst.pixelData!;
    _u8 = data;
    _aligned = (data.offsetInBytes & 3) == 0 &&
        (ctxData.dst.pixelOffset & 3) == 0 &&
        (ctxData.dst.stride & 3) == 0;
    _d32 = _aligned
        ? data.buffer.asUint32List(data.offsetInBytes, data.lengthInBytes >> 2)
        : _emptyD32;
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    super.rectInitFetch(ctxData, fetchData, xPos, yPos, rectWidth);
    _initBatch();
  }

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    super.spanInitY(ctxData, fetchData, yPos);
    _initBatch();
  }

  void _initBatch() {
    final Uint8List? src = fetchOp.sourcePixels;
    _batch =
        src != null && src.buffer == _u8.buffer ? 1 : CompOpBaseP32.kBatchSize;
  }

  void _pixelOpaque(Uint32List d, int q);

  void _pixelMasked(Uint32List d, int q, int m);

  void _cSpanOpaque(Uint32List d, int q, int w);

  void _cSpanMasked(Uint32List d, int q, int w, int m);

  void _vSpanWithGA(Uint32List d, int q, Uint8List mask, int maskPtr, int w);

  void _vSpanWithoutGA(
      Uint32List d, int q, Uint8List mask, int maskPtr, int globalAlpha, int w);

  /// Copies [n] destination pixels at [dstPtr] to [_tmp].
  @pragma('vm:prefer-inline')
  void _tmpLoad(int dstPtr, int n) => _tmp8.setRange(0, n * 4, _u8, dstPtr);

  /// Copies [n] pixels of [_tmp] to the destination at [dstPtr].
  @pragma('vm:prefer-inline')
  void _tmpStore(int dstPtr, int n) =>
      _u8.setRange(dstPtr, dstPtr + n * 4, _tmp8);

  @override
  int compositePixelOpaque(int dstPtr) {
    if (_aligned) {
      _pixelOpaque(_d32, dstPtr >> 2);
    } else {
      _tmpLoad(dstPtr, 1);
      _pixelOpaque(_tmp, 0);
      _tmpStore(dstPtr, 1);
    }
    return dstPtr + 4;
  }

  @override
  int compositePixelMasked(int dstPtr, int m) {
    if (_aligned) {
      _pixelMasked(_d32, dstPtr >> 2, m);
    } else {
      _tmpLoad(dstPtr, 1);
      _pixelMasked(_tmp, 0, m);
      _tmpStore(dstPtr, 1);
    }
    return dstPtr + 4;
  }

  @override
  int compositeCSpanOpaque(int dstPtr, int w) {
    if (_aligned) {
      _cSpanOpaque(_d32, dstPtr >> 2, w);
      return dstPtr + w * 4;
    }
    do {
      final int n = w < _batch ? w : _batch;
      _tmpLoad(dstPtr, n);
      _cSpanOpaque(_tmp, 0, n);
      _tmpStore(dstPtr, n);
      dstPtr += n * 4;
      w -= n;
    } while (w != 0);
    return dstPtr;
  }

  @override
  int compositeCSpanMasked(int dstPtr, int w, int m) {
    if (_aligned) {
      _cSpanMasked(_d32, dstPtr >> 2, w, m);
      return dstPtr + w * 4;
    }
    do {
      final int n = w < _batch ? w : _batch;
      _tmpLoad(dstPtr, n);
      _cSpanMasked(_tmp, 0, n, m);
      _tmpStore(dstPtr, n);
      dstPtr += n * 4;
      w -= n;
    } while (w != 0);
    return dstPtr;
  }

  @override
  int compositeVSpanWithGA(int dstPtr, Uint8List mask, int maskPtr, int w) {
    if (_aligned) {
      _vSpanWithGA(_d32, dstPtr >> 2, mask, maskPtr, w);
      return dstPtr + w * 4;
    }
    do {
      final int n = w < _batch ? w : _batch;
      _tmpLoad(dstPtr, n);
      _vSpanWithGA(_tmp, 0, mask, maskPtr, n);
      _tmpStore(dstPtr, n);
      dstPtr += n * 4;
      maskPtr += n;
      w -= n;
    } while (w != 0);
    return dstPtr;
  }

  @override
  int compositeVSpanWithoutGA(
      int dstPtr, Uint8List mask, int maskPtr, int globalAlpha, int w) {
    if (_aligned) {
      _vSpanWithoutGA(_d32, dstPtr >> 2, mask, maskPtr, globalAlpha, w);
      return dstPtr + w * 4;
    }
    do {
      final int n = w < _batch ? w : _batch;
      _tmpLoad(dstPtr, n);
      _vSpanWithoutGA(_tmp, 0, mask, maskPtr, globalAlpha, n);
      _tmpStore(dstPtr, n);
      dstPtr += n * 4;
      maskPtr += n;
      w -= n;
    } while (w != 0);
    return dstPtr;
  }

  static final Uint8List _emptyU8 = Uint8List(0);
  static final Uint32List _emptyD32 = Uint32List(0);
}

/// `CompOp_Base` specialization for `P8_Alpha` destinations (1 byte per
/// pixel, `PixelIO<P8_Alpha, kA8>` loads and stores).
abstract base class CompOpBaseA8 extends CompOpBase {
  Uint8List _u8 = _emptyU8;

  CompOpBaseA8(int compOp, bool optimizeOpaque, FetchOp fetchOp)
      : super(1, compOp, optimizeOpaque, fetchOp);

  @override
  void bindDst(ContextData ctxData) {
    _u8 = ctxData.dst.pixelData!;
  }

  /// Stores the byte [v] at [dstPtr] (`*dst_ptr = v`).
  @pragma('vm:prefer-inline')
  void storeByte(int dstPtr, int v) => _u8[dstPtr] = v;

  static final Uint8List _emptyU8 = Uint8List(0);
}

// Operators
// =========

/// `CompOp_SrcCopy_Op<P32_A8R8G8B8>::op_prgb32_prgb32(d, s, m)`
/// (`op_prgb32_prgb32(d, s)` returns `s`).
@pragma('vm:prefer-inline')
int srcCopyOpP32M(int d, int s, int m) {
  final int im = m ^ 0xFF;
  return u32Pack(u32Div255(p32UnpackRB(d) * im + p32UnpackRB(s) * m),
      u32Div255(p32UnpackAG(d) * im + p32UnpackAG(s) * m));
}

/// `CompOp_SrcOver_Op<P32_A8R8G8B8>::op_prgb32_prgb32(d, s)`.
///
/// Dca' = Sca + Dca.(1 - Sa)
/// Da'  = Sa  + Da .(1 - Sa)
@pragma('vm:prefer-inline')
int srcOverOpP32(int d, int s) {
  final int ia = PixelOpsScalar.neg255(s >>> 24);
  return (s +
          u32Pack(
              u32Div255(p32UnpackRB(d) * ia), u32Div255(p32UnpackAG(d) * ia))) &
      0xFFFFFFFF;
}

/// The source of `srcOverOpP32M(d, s, m)` (`s.m`): `srcOverOpP32M(d, s, m)`
/// is `srcOverOpP32(d, srcOverMaskedSrc(s, m))`.
@pragma('vm:prefer-inline')
int srcOverMaskedSrc(int s, int m) =>
    u32Pack(u32Div255(p32UnpackRB(s) * m), u32Div255(p32UnpackAG(s) * m));

/// `CompOp_SrcOver_Op<P32_A8R8G8B8>::op_prgb32_prgb32(d, s, m)`.
///
/// Dca' = Sca.m + Dca.(1 - Sa.m)
/// Da'  = Sa .m + Da .(1 - Sa.m)
@pragma('vm:prefer-inline')
int srcOverOpP32M(int d, int s, int m) =>
    srcOverOpP32(d, srcOverMaskedSrc(s, m));

/// Whether the components of the `PRGB32` pixel [s] don't exceed its alpha.
/// Then no component of `srcOverOpP32(d, s)` overflows (each is at most
/// `Sca + 255 - Sa`), so two pixels can be composited at once in one 64-bit
/// word ([srcOverSolidP32x2]).
@pragma('vm:prefer-inline')
bool isValidPrgb32(int s) {
  final int a = s >>> 24;
  return ((s >>> 16) & 0xFF) <= a && ((s >>> 8) & 0xFF) <= a && (s & 0xFF) <= a;
}

/// `srcOverOpP32(d, s)` of [w] pixels of [d] at [q] (a port shortcut
/// computing two pixels per 64-bit word); [s] must be valid
/// ([isValidPrgb32]): the 16-bit lanes of `x * ia + 0x80` don't overflow
/// and no component sum carries into the next one, so every lane computes
/// exactly what [srcOverOpP32] computes.
@pragma('vm:prefer-inline')
void srcOverSolidP32x2(Uint32List d, int q, int w, int s) {
  const int m = 0x00FF00FF00FF00FF;
  const int r = 0x0080008000800080;
  final int ia = PixelOpsScalar.neg255(s >>> 24);
  final int s2 = s | (s << 32);
  final int end = q + (w & ~1);
  for (; q < end; q += 2) {
    final int dd = d[q] | (d[q + 1] << 32);
    int rb = (dd & m) * ia + r;
    int ag = ((dd >>> 8) & m) * ia + r;
    rb = ((rb + ((rb >>> 8) & m)) >>> 8) & m;
    ag = ((ag + ((ag >>> 8) & m)) >>> 8) & m;
    final int v = s2 + (rb | (ag << 8));
    d[q] = v & 0xFFFFFFFF;
    d[q + 1] = v >>> 32;
  }
  if ((w & 1) != 0) {
    d[q] = srcOverOpP32(d[q], s);
  }
}

/// `CompOp_Plus_Op<P32_A8R8G8B8>::op_prgb32_prgb32(d, s)`.
@pragma('vm:prefer-inline')
int plusOpP32(int d, int s) => u32Pack(
    u32Addus8(p32UnpackRB(d), p32UnpackRB(s)),
    u32Addus8(p32UnpackAG(d), p32UnpackAG(s)));

/// `CompOp_Plus_Op<P32_A8R8G8B8>::op_prgb32_prgb32(d, s, m)`.
@pragma('vm:prefer-inline')
int plusOpP32M(int d, int s, int m) => u32Pack(
    u32Addus8(p32UnpackRB(d), u32Div255(p32UnpackRB(s) * m)),
    u32Addus8(p32UnpackAG(d), u32Div255(p32UnpackAG(s) * m)));

/// `CompOp_SrcCopy_Op<P8_Alpha>::op_prgb32_prgb32(d, s, m)`
/// (`op_prgb32_prgb32(d, s)` returns `s`).
@pragma('vm:prefer-inline')
int srcCopyOpA8M(int d, int s, int m) =>
    u8Div255(((d * (m ^ 0xFF)) & 0xFFFF) + ((s * m) & 0xFFFF));

/// `CompOp_SrcOver_Op<P8_Alpha>::op_prgb32_prgb32(d, s)`.
@pragma('vm:prefer-inline')
int srcOverOpA8(int d, int s) =>
    (s + u8Div255((d * PixelOpsScalar.neg255(s)) & 0xFFFF)) & 0xFF;

/// `CompOp_SrcOver_Op<P8_Alpha>::op_prgb32_prgb32(d, s, m)`.
@pragma('vm:prefer-inline')
int srcOverOpA8M(int d, int s, int m) =>
    srcOverOpA8(d, u8Div255((s * m) & 0xFFFF));

/// `CompOp_Plus_Op<P8_Alpha>::op_prgb32_prgb32(d, s)`.
@pragma('vm:prefer-inline')
int plusOpA8(int d, int s) => u8Addus8(d, s);

/// `CompOp_Plus_Op<P8_Alpha>::op_prgb32_prgb32(d, s, m)`.
@pragma('vm:prefer-inline')
int plusOpA8M(int d, int s, int m) => u8Addus8(d, u8Div255((s * m) & 0xFFFF));

// Compositors
// ===========

/// `CompOp_Base<CompOp_SrcCopy_Op<P32_A8R8G8B8>, P32_A8R8G8B8, FetchOp, 4>`.
final class CompOpSrcCopyP32 extends CompOpBaseP32 {
  CompOpSrcCopyP32(FetchOp fetchOp) : super(BLCompOp.kSrcCopy, true, fetchOp);

  @override
  void _pixelOpaque(Uint32List d, int q) {
    d[q] = fetchOp.fetch();
  }

  @override
  void _pixelMasked(Uint32List d, int q, int m) {
    final int s = fetchOp.fetch();
    d[q] = srcCopyOpP32M(d[q], s, m);
  }

  @override
  void _cSpanOpaque(Uint32List d, int q, int w) {
    if (_solid) {
      // Copies of a buffer filled with the pixel (`fillRange()` of a view
      // stores one element at a time).
      final int s = fetchOp.fetch();
      final Uint32List src = _fillBuf;
      if (s != _fillPixel) {
        src.fillRange(0, CompOpBaseP32.kBatchSize, s);
        _fillPixel = s;
      }
      do {
        final int n =
            w < CompOpBaseP32.kBatchSize ? w : CompOpBaseP32.kBatchSize;
        d.setRange(q, q + n, src);
        q += n;
        w -= n;
      } while (w != 0);
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        d.setRange(q, q + n, src);
        q += n;
        w -= n;
      } while (w != 0);
    }
  }

  @override
  void _cSpanMasked(Uint32List d, int q, int w, int m) {
    if (_solid) {
      final int s = fetchOp.fetch();
      final int end = q + w;
      for (; q < end; q++) {
        d[q] = srcCopyOpP32M(d[q], s, m);
      }
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        if (m == 255) {
          // `op(d, s, 255)` is `op(d, s)` (`div255(c * 255) == c`).
          d.setRange(q, q + n, src);
        } else {
          for (int k = 0; k < n; k++) {
            d[q + k] = srcCopyOpP32M(d[q + k], src[k], m);
          }
        }
        q += n;
        w -= n;
      } while (w != 0);
    }
  }

  @override
  void _vSpanWithGA(Uint32List d, int q, Uint8List mask, int maskPtr, int w) {
    if (_solid) {
      final int s = fetchOp.fetch();
      final int end = q + w;
      for (; q < end; q++) {
        d[q] = srcCopyOpP32M(d[q], s, mask[maskPtr++]);
      }
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        for (int k = 0; k < n; k++) {
          d[q + k] = srcCopyOpP32M(d[q + k], src[k], mask[maskPtr + k]);
        }
        q += n;
        maskPtr += n;
        w -= n;
      } while (w != 0);
    }
  }

  @override
  void _vSpanWithoutGA(Uint32List d, int q, Uint8List mask, int maskPtr,
      int globalAlpha, int w) {
    final Uint32List src = _srcBuf;
    do {
      final int n = w < _batch ? w : _batch;
      fetchOp.fetchN(src, n);
      for (int k = 0; k < n; k++) {
        final int msk = PixelOpsScalar.udiv255(mask[maskPtr + k] * globalAlpha);
        d[q + k] = srcCopyOpP32M(d[q + k], src[k], msk);
      }
      q += n;
      maskPtr += n;
      w -= n;
    } while (w != 0);
  }
}

/// `CompOp_Base<CompOp_SrcOver_Op<P32_A8R8G8B8>, P32_A8R8G8B8, FetchOp, 4>`.
final class CompOpSrcOverP32 extends CompOpBaseP32 {
  CompOpSrcOverP32(FetchOp fetchOp) : super(BLCompOp.kSrcOver, false, fetchOp);

  @override
  void _pixelOpaque(Uint32List d, int q) {
    final int s = fetchOp.fetch();
    d[q] = srcOverOpP32(d[q], s);
  }

  @override
  void _pixelMasked(Uint32List d, int q, int m) {
    final int s = fetchOp.fetch();
    d[q] = srcOverOpP32M(d[q], s, m);
  }

  @override
  void _cSpanOpaque(Uint32List d, int q, int w) {
    if (_solid) {
      _solidSpan(d, q, w, fetchOp.fetch());
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        for (int k = 0; k < n; k++) {
          d[q + k] = srcOverOpP32(d[q + k], src[k]);
        }
        q += n;
        w -= n;
      } while (w != 0);
    }
  }

  @override
  void _cSpanMasked(Uint32List d, int q, int w, int m) {
    if (_solid) {
      _solidSpan(d, q, w, srcOverMaskedSrc(fetchOp.fetch(), m));
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        if (m == 255) {
          // `op(d, s, 255)` is `op(d, s)` (`div255(c * 255) == c`).
          for (int k = 0; k < n; k++) {
            d[q + k] = srcOverOpP32(d[q + k], src[k]);
          }
        } else {
          for (int k = 0; k < n; k++) {
            d[q + k] = srcOverOpP32M(d[q + k], src[k], m);
          }
        }
        q += n;
        w -= n;
      } while (w != 0);
    }
  }

  /// `srcOverOpP32(d, s)` of a span.
  @pragma('vm:prefer-inline')
  static void _solidSpan(Uint32List d, int q, int w, int s) {
    if (isValidPrgb32(s)) {
      srcOverSolidP32x2(d, q, w, s);
    } else {
      final int end = q + w;
      for (; q < end; q++) {
        d[q] = srcOverOpP32(d[q], s);
      }
    }
  }

  @override
  void _vSpanWithGA(Uint32List d, int q, Uint8List mask, int maskPtr, int w) {
    if (_solid) {
      // `srcOverOpP32M(d, s, m)` is `srcOverOpP32(d, s.m)`; `s.m` is
      // computed again only when the mask changes.
      final int s = fetchOp.fetch();
      final int end = q + w;
      int m = mask[maskPtr];
      int sm = srcOverMaskedSrc(s, m);
      for (; q < end; q++) {
        final int mi = mask[maskPtr++];
        if (mi != m) {
          m = mi;
          sm = srcOverMaskedSrc(s, m);
        }
        d[q] = srcOverOpP32(d[q], sm);
      }
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        for (int k = 0; k < n; k++) {
          d[q + k] = srcOverOpP32M(d[q + k], src[k], mask[maskPtr + k]);
        }
        q += n;
        maskPtr += n;
        w -= n;
      } while (w != 0);
    }
  }

  @override
  void _vSpanWithoutGA(Uint32List d, int q, Uint8List mask, int maskPtr,
      int globalAlpha, int w) {
    final Uint32List src = _srcBuf;
    do {
      final int n = w < _batch ? w : _batch;
      fetchOp.fetchN(src, n);
      for (int k = 0; k < n; k++) {
        final int msk = PixelOpsScalar.udiv255(mask[maskPtr + k] * globalAlpha);
        d[q + k] = srcOverOpP32M(d[q + k], src[k], msk);
      }
      q += n;
      maskPtr += n;
      w -= n;
    } while (w != 0);
  }
}

/// `CompOp_Base<CompOp_Plus_Op<P32_A8R8G8B8>, P32_A8R8G8B8, FetchOp, 4>`.
final class CompOpPlusP32 extends CompOpBaseP32 {
  CompOpPlusP32(FetchOp fetchOp) : super(BLCompOp.kPlus, false, fetchOp);

  @override
  void _pixelOpaque(Uint32List d, int q) {
    final int s = fetchOp.fetch();
    d[q] = plusOpP32(d[q], s);
  }

  @override
  void _pixelMasked(Uint32List d, int q, int m) {
    final int s = fetchOp.fetch();
    d[q] = plusOpP32M(d[q], s, m);
  }

  @override
  void _cSpanOpaque(Uint32List d, int q, int w) {
    if (_solid) {
      final int s = fetchOp.fetch();
      final int end = q + w;
      for (; q < end; q++) {
        d[q] = plusOpP32(d[q], s);
      }
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        for (int k = 0; k < n; k++) {
          d[q + k] = plusOpP32(d[q + k], src[k]);
        }
        q += n;
        w -= n;
      } while (w != 0);
    }
  }

  @override
  void _cSpanMasked(Uint32List d, int q, int w, int m) {
    if (_solid) {
      final int s = fetchOp.fetch();
      final int end = q + w;
      for (; q < end; q++) {
        d[q] = plusOpP32M(d[q], s, m);
      }
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        if (m == 255) {
          // `op(d, s, 255)` is `op(d, s)` (`div255(c * 255) == c`).
          for (int k = 0; k < n; k++) {
            d[q + k] = plusOpP32(d[q + k], src[k]);
          }
        } else {
          for (int k = 0; k < n; k++) {
            d[q + k] = plusOpP32M(d[q + k], src[k], m);
          }
        }
        q += n;
        w -= n;
      } while (w != 0);
    }
  }

  @override
  void _vSpanWithGA(Uint32List d, int q, Uint8List mask, int maskPtr, int w) {
    if (_solid) {
      final int s = fetchOp.fetch();
      final int end = q + w;
      for (; q < end; q++) {
        d[q] = plusOpP32M(d[q], s, mask[maskPtr++]);
      }
    } else {
      final Uint32List src = _srcBuf;
      do {
        final int n = w < _batch ? w : _batch;
        fetchOp.fetchN(src, n);
        for (int k = 0; k < n; k++) {
          d[q + k] = plusOpP32M(d[q + k], src[k], mask[maskPtr + k]);
        }
        q += n;
        maskPtr += n;
        w -= n;
      } while (w != 0);
    }
  }

  @override
  void _vSpanWithoutGA(Uint32List d, int q, Uint8List mask, int maskPtr,
      int globalAlpha, int w) {
    final Uint32List src = _srcBuf;
    do {
      final int n = w < _batch ? w : _batch;
      fetchOp.fetchN(src, n);
      for (int k = 0; k < n; k++) {
        final int msk = PixelOpsScalar.udiv255(mask[maskPtr + k] * globalAlpha);
        d[q + k] = plusOpP32M(d[q + k], src[k], msk);
      }
      q += n;
      maskPtr += n;
      w -= n;
    } while (w != 0);
  }
}

/// `CompOp_Base<CompOp_SrcCopy_Op<P8_Alpha>, P8_Alpha, FetchOp, 1>`.
final class CompOpSrcCopyA8 extends CompOpBaseA8 {
  CompOpSrcCopyA8(FetchOp fetchOp) : super(BLCompOp.kSrcCopy, true, fetchOp);

  @override
  int compositePixelOpaque(int dstPtr) {
    final int s = fetchOp.fetch() >>> 24;
    _u8[dstPtr] = s;
    return dstPtr + 1;
  }

  @override
  int compositePixelMasked(int dstPtr, int m) {
    final int s = fetchOp.fetch() >>> 24;
    _u8[dstPtr] = srcCopyOpA8M(_u8[dstPtr], s, m);
    return dstPtr + 1;
  }

  @override
  int compositeCSpanOpaque(int dstPtr, int w) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        _u8[p] = s;
        p += 1;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = s;
        p += 1;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeCSpanMasked(int dstPtr, int w, int m) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        _u8[p] = srcCopyOpA8M(_u8[p], s, m);
        p += 1;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = srcCopyOpA8M(_u8[p], s, m);
        p += 1;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeVSpanWithGA(int dstPtr, Uint8List mask, int maskPtr, int w) {
    int p = dstPtr;
    int mp = maskPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        final int msk = mask[mp];
        _u8[p] = srcCopyOpA8M(_u8[p], s, msk);
        p += 1;
        mp++;
      } while (--i != 0);
    } else {
      do {
        final int msk = mask[mp];
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = srcCopyOpA8M(_u8[p], s, msk);
        p += 1;
        mp++;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeVSpanWithoutGA(
      int dstPtr, Uint8List mask, int maskPtr, int globalAlpha, int w) {
    int p = dstPtr;
    int mp = maskPtr;
    int i = w;
    do {
      final int msk = PixelOpsScalar.udiv255(mask[mp] * globalAlpha);
      mp++;
      final int s = fetchOp.fetch() >>> 24;
      _u8[p] = srcCopyOpA8M(_u8[p], s, msk);
      p += 1;
    } while (--i != 0);
    return p;
  }
}

/// `CompOp_Base<CompOp_SrcOver_Op<P8_Alpha>, P8_Alpha, FetchOp, 1>`.
final class CompOpSrcOverA8 extends CompOpBaseA8 {
  CompOpSrcOverA8(FetchOp fetchOp) : super(BLCompOp.kSrcOver, false, fetchOp);

  @override
  int compositePixelOpaque(int dstPtr) {
    final int s = fetchOp.fetch() >>> 24;
    _u8[dstPtr] = srcOverOpA8(_u8[dstPtr], s);
    return dstPtr + 1;
  }

  @override
  int compositePixelMasked(int dstPtr, int m) {
    final int s = fetchOp.fetch() >>> 24;
    _u8[dstPtr] = srcOverOpA8M(_u8[dstPtr], s, m);
    return dstPtr + 1;
  }

  @override
  int compositeCSpanOpaque(int dstPtr, int w) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        _u8[p] = srcOverOpA8(_u8[p], s);
        p += 1;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = srcOverOpA8(_u8[p], s);
        p += 1;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeCSpanMasked(int dstPtr, int w, int m) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        _u8[p] = srcOverOpA8M(_u8[p], s, m);
        p += 1;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = srcOverOpA8M(_u8[p], s, m);
        p += 1;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeVSpanWithGA(int dstPtr, Uint8List mask, int maskPtr, int w) {
    int p = dstPtr;
    int mp = maskPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        final int msk = mask[mp];
        _u8[p] = srcOverOpA8M(_u8[p], s, msk);
        p += 1;
        mp++;
      } while (--i != 0);
    } else {
      do {
        final int msk = mask[mp];
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = srcOverOpA8M(_u8[p], s, msk);
        p += 1;
        mp++;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeVSpanWithoutGA(
      int dstPtr, Uint8List mask, int maskPtr, int globalAlpha, int w) {
    int p = dstPtr;
    int mp = maskPtr;
    int i = w;
    do {
      final int msk = PixelOpsScalar.udiv255(mask[mp] * globalAlpha);
      mp++;
      final int s = fetchOp.fetch() >>> 24;
      _u8[p] = srcOverOpA8M(_u8[p], s, msk);
      p += 1;
    } while (--i != 0);
    return p;
  }
}

/// `CompOp_Base<CompOp_Plus_Op<P8_Alpha>, P8_Alpha, FetchOp, 1>`.
final class CompOpPlusA8 extends CompOpBaseA8 {
  CompOpPlusA8(FetchOp fetchOp) : super(BLCompOp.kPlus, false, fetchOp);

  @override
  int compositePixelOpaque(int dstPtr) {
    final int s = fetchOp.fetch() >>> 24;
    _u8[dstPtr] = plusOpA8(_u8[dstPtr], s);
    return dstPtr + 1;
  }

  @override
  int compositePixelMasked(int dstPtr, int m) {
    final int s = fetchOp.fetch() >>> 24;
    _u8[dstPtr] = plusOpA8M(_u8[dstPtr], s, m);
    return dstPtr + 1;
  }

  @override
  int compositeCSpanOpaque(int dstPtr, int w) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        _u8[p] = plusOpA8(_u8[p], s);
        p += 1;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = plusOpA8(_u8[p], s);
        p += 1;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeCSpanMasked(int dstPtr, int w, int m) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        _u8[p] = plusOpA8M(_u8[p], s, m);
        p += 1;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = plusOpA8M(_u8[p], s, m);
        p += 1;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeVSpanWithGA(int dstPtr, Uint8List mask, int maskPtr, int w) {
    int p = dstPtr;
    int mp = maskPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch() >>> 24;
      do {
        final int msk = mask[mp];
        _u8[p] = plusOpA8M(_u8[p], s, msk);
        p += 1;
        mp++;
      } while (--i != 0);
    } else {
      do {
        final int msk = mask[mp];
        final int s = fetchOp.fetch() >>> 24;
        _u8[p] = plusOpA8M(_u8[p], s, msk);
        p += 1;
        mp++;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeVSpanWithoutGA(
      int dstPtr, Uint8List mask, int maskPtr, int globalAlpha, int w) {
    int p = dstPtr;
    int mp = maskPtr;
    int i = w;
    do {
      final int msk = PixelOpsScalar.udiv255(mask[mp] * globalAlpha);
      mp++;
      final int s = fetchOp.fetch() >>> 24;
      _u8[p] = plusOpA8M(_u8[p], s, msk);
      p += 1;
    } while (--i != 0);
    return p;
  }
}

/// Creates the compositor of [compOp] ([BLCompOp.kSrcCopy],
/// [BLCompOp.kSrcOver] or [BLCompOp.kPlus]) for a `P32_A8R8G8B8` ([a8] is
/// false) or `P8_Alpha` destination.
CompOpBase createCompOp(int compOp, bool a8, FetchOp fetchOp) {
  switch (compOp) {
    case BLCompOp.kSrcCopy:
      return a8 ? CompOpSrcCopyA8(fetchOp) : CompOpSrcCopyP32(fetchOp);
    case BLCompOp.kSrcOver:
      return a8 ? CompOpSrcOverA8(fetchOp) : CompOpSrcOverP32(fetchOp);
    case BLCompOp.kPlus:
      return a8 ? CompOpPlusA8(fetchOp) : CompOpPlusP32(fetchOp);
    default:
      throw ArgumentError.value(compOp, 'compOp');
  }
}
