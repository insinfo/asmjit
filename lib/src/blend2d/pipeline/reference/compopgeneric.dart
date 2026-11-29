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
abstract base class CompOpBaseP32 extends CompOpBase {
  ByteData _bd = _emptyBd;

  CompOpBaseP32(int compOp, bool optimizeOpaque, FetchOp fetchOp)
      : super(4, compOp, optimizeOpaque, fetchOp);

  @override
  void bindDst(ContextData ctxData) {
    _bd = ctxData.dstByteData;
  }

  static final ByteData _emptyBd = ByteData(0);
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

/// `CompOp_SrcOver_Op<P32_A8R8G8B8>::op_prgb32_prgb32(d, s, m)`.
///
/// Dca' = Sca.m + Dca.(1 - Sa.m)
/// Da'  = Sa .m + Da .(1 - Sa.m)
@pragma('vm:prefer-inline')
int srcOverOpP32M(int d, int s, int m) => srcOverOpP32(
    d, u32Pack(u32Div255(p32UnpackRB(s) * m), u32Div255(p32UnpackAG(s) * m)));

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
  int compositePixelOpaque(int dstPtr) {
    final int s = fetchOp.fetch();
    _bd.setUint32(dstPtr, s, Endian.little);
    return dstPtr + 4;
  }

  @override
  int compositePixelMasked(int dstPtr, int m) {
    final int s = fetchOp.fetch();
    _bd.setUint32(
        dstPtr,
        srcCopyOpP32M(_bd.getUint32(dstPtr, Endian.little), s, m),
        Endian.little);
    return dstPtr + 4;
  }

  @override
  int compositeCSpanOpaque(int dstPtr, int w) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch();
      do {
        _bd.setUint32(p, s, Endian.little);
        p += 4;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch();
        _bd.setUint32(p, s, Endian.little);
        p += 4;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeCSpanMasked(int dstPtr, int w, int m) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch();
      do {
        _bd.setUint32(p, srcCopyOpP32M(_bd.getUint32(p, Endian.little), s, m),
            Endian.little);
        p += 4;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch();
        _bd.setUint32(p, srcCopyOpP32M(_bd.getUint32(p, Endian.little), s, m),
            Endian.little);
        p += 4;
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
      final int s = fetchOp.fetch();
      do {
        final int msk = mask[mp];
        _bd.setUint32(p, srcCopyOpP32M(_bd.getUint32(p, Endian.little), s, msk),
            Endian.little);
        p += 4;
        mp++;
      } while (--i != 0);
    } else {
      do {
        final int msk = mask[mp];
        final int s = fetchOp.fetch();
        _bd.setUint32(p, srcCopyOpP32M(_bd.getUint32(p, Endian.little), s, msk),
            Endian.little);
        p += 4;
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
      final int s = fetchOp.fetch();
      _bd.setUint32(p, srcCopyOpP32M(_bd.getUint32(p, Endian.little), s, msk),
          Endian.little);
      p += 4;
    } while (--i != 0);
    return p;
  }
}

/// `CompOp_Base<CompOp_SrcOver_Op<P32_A8R8G8B8>, P32_A8R8G8B8, FetchOp, 4>`.
final class CompOpSrcOverP32 extends CompOpBaseP32 {
  CompOpSrcOverP32(FetchOp fetchOp) : super(BLCompOp.kSrcOver, false, fetchOp);

  @override
  int compositePixelOpaque(int dstPtr) {
    final int s = fetchOp.fetch();
    _bd.setUint32(dstPtr, srcOverOpP32(_bd.getUint32(dstPtr, Endian.little), s),
        Endian.little);
    return dstPtr + 4;
  }

  @override
  int compositePixelMasked(int dstPtr, int m) {
    final int s = fetchOp.fetch();
    _bd.setUint32(
        dstPtr,
        srcOverOpP32M(_bd.getUint32(dstPtr, Endian.little), s, m),
        Endian.little);
    return dstPtr + 4;
  }

  @override
  int compositeCSpanOpaque(int dstPtr, int w) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch();
      do {
        _bd.setUint32(
            p, srcOverOpP32(_bd.getUint32(p, Endian.little), s), Endian.little);
        p += 4;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch();
        _bd.setUint32(
            p, srcOverOpP32(_bd.getUint32(p, Endian.little), s), Endian.little);
        p += 4;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeCSpanMasked(int dstPtr, int w, int m) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch();
      do {
        _bd.setUint32(p, srcOverOpP32M(_bd.getUint32(p, Endian.little), s, m),
            Endian.little);
        p += 4;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch();
        _bd.setUint32(p, srcOverOpP32M(_bd.getUint32(p, Endian.little), s, m),
            Endian.little);
        p += 4;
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
      final int s = fetchOp.fetch();
      do {
        final int msk = mask[mp];
        _bd.setUint32(p, srcOverOpP32M(_bd.getUint32(p, Endian.little), s, msk),
            Endian.little);
        p += 4;
        mp++;
      } while (--i != 0);
    } else {
      do {
        final int msk = mask[mp];
        final int s = fetchOp.fetch();
        _bd.setUint32(p, srcOverOpP32M(_bd.getUint32(p, Endian.little), s, msk),
            Endian.little);
        p += 4;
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
      final int s = fetchOp.fetch();
      _bd.setUint32(p, srcOverOpP32M(_bd.getUint32(p, Endian.little), s, msk),
          Endian.little);
      p += 4;
    } while (--i != 0);
    return p;
  }
}

/// `CompOp_Base<CompOp_Plus_Op<P32_A8R8G8B8>, P32_A8R8G8B8, FetchOp, 4>`.
final class CompOpPlusP32 extends CompOpBaseP32 {
  CompOpPlusP32(FetchOp fetchOp) : super(BLCompOp.kPlus, false, fetchOp);

  @override
  int compositePixelOpaque(int dstPtr) {
    final int s = fetchOp.fetch();
    _bd.setUint32(dstPtr, plusOpP32(_bd.getUint32(dstPtr, Endian.little), s),
        Endian.little);
    return dstPtr + 4;
  }

  @override
  int compositePixelMasked(int dstPtr, int m) {
    final int s = fetchOp.fetch();
    _bd.setUint32(dstPtr,
        plusOpP32M(_bd.getUint32(dstPtr, Endian.little), s, m), Endian.little);
    return dstPtr + 4;
  }

  @override
  int compositeCSpanOpaque(int dstPtr, int w) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch();
      do {
        _bd.setUint32(
            p, plusOpP32(_bd.getUint32(p, Endian.little), s), Endian.little);
        p += 4;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch();
        _bd.setUint32(
            p, plusOpP32(_bd.getUint32(p, Endian.little), s), Endian.little);
        p += 4;
      } while (--i != 0);
    }
    return p;
  }

  @override
  int compositeCSpanMasked(int dstPtr, int w, int m) {
    int p = dstPtr;
    int i = w;
    if (_solid) {
      final int s = fetchOp.fetch();
      do {
        _bd.setUint32(p, plusOpP32M(_bd.getUint32(p, Endian.little), s, m),
            Endian.little);
        p += 4;
      } while (--i != 0);
    } else {
      do {
        final int s = fetchOp.fetch();
        _bd.setUint32(p, plusOpP32M(_bd.getUint32(p, Endian.little), s, m),
            Endian.little);
        p += 4;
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
      final int s = fetchOp.fetch();
      do {
        final int msk = mask[mp];
        _bd.setUint32(p, plusOpP32M(_bd.getUint32(p, Endian.little), s, msk),
            Endian.little);
        p += 4;
        mp++;
      } while (--i != 0);
    } else {
      do {
        final int msk = mask[mp];
        final int s = fetchOp.fetch();
        _bd.setUint32(p, plusOpP32M(_bd.getUint32(p, Endian.little), s, msk),
            Endian.little);
        p += 4;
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
      final int s = fetchOp.fetch();
      _bd.setUint32(p, plusOpP32M(_bd.getUint32(p, Endian.little), s, msk),
          Endian.little);
      p += 4;
    } while (--i != 0);
    return p;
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
