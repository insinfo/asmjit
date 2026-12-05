// Port of blend2d/pipeline/reference/fetchgeneric_p.h (solid, pattern and
// gradient fetchers of the reference pipeline).
//
// Upstream fetchers are templates instantiated per destination pixel type
// and source format, statically dispatched by the compositor. In the port
// they are final classes deriving from [FetchOp] (the compositor calls them
// through the base class); the source format is a [PixelIOKind] chosen at
// construction (one predictable branch per load) and every fetcher returns
// `P32_A8R8G8B8` pixels (see pixelgeneric.dart for why that equals the
// `P8_Alpha` instantiations for A8 destinations). Template parameters that
// select code paths (`CtxX`, pad vs. repeat-or-reflect, nearest vs. dither)
// become separate classes or final fields.
//
// Pointers are byte indexes into the source pixel buffer.

import 'dart:typed_data';

import '../../support/math.dart';
import '../../tables/tables.dart';
import '../pipedefs.dart';
import 'pixelgeneric.dart';

/// The fetcher interface used by the compositors (`FetchOp` template
/// parameter of `CompOp_Base`).
abstract base class FetchOp {
  /// `kIsSolid`.
  final bool isSolid;

  FetchOp(this.isSolid);

  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth);

  void rectStartX(int xPos);

  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos);

  void spanStartX(int xPos);

  void spanAdvanceX(int xPos, int xDiff);

  void spanEndX(int xPos);

  void advanceY();

  /// Fetches the next pixel (`P32_A8R8G8B8`).
  int fetch();

  /// Fetches the next [n] pixels (`n >= 1`) into [out] - the same as [n]
  /// calls of [fetch]. Every fetcher implements it with [fetch] inlined in
  /// the loop (upstream's compositor loops inline `fetch()` too).
  void fetchN(Uint32List out, int n);

  /// The source pixel buffer read by [fetch] (patterns), `null` if there is
  /// none. Valid after `rectInitFetch()` / `spanInitY()`.
  Uint8List? get sourcePixels => null;
}

// Fetch - Solid
// =============

/// `FetchSolid<PixelT>`.
final class FetchSolid extends FetchOp {
  int _src = 0;

  FetchSolid() : super(true);

  @pragma('vm:prefer-inline')
  void _initFetch(FetchData fetchData) {
    _src = fetchData.solid.prgb32;
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    _initFetch(fetchData);
  }

  @override
  void rectStartX(int xPos) {}

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    _initFetch(fetchData);
  }

  @override
  void spanStartX(int xPos) {}

  @override
  void spanAdvanceX(int xPos, int xDiff) {}

  @override
  void spanEndX(int xPos) {}

  @override
  void advanceY() {}

  @override
  int fetch() => _src;

  @override
  void fetchN(Uint32List out, int n) => out.fillRange(0, n, _src);
}

// Fetch - Pattern - Utilities
// ===========================

/// `FetchPatternVertAAExtendCtxAny`.
final class FetchPatternVertAAExtendCtxAny {
  int _pixelPtr = 0;

  int _stride0 = 0;
  int _stride1 = 0;

  int _yStop0 = 0;
  int _yStop1 = 0;

  int _yRewindOffset = 0;
  int _pixelPtrRewindOffset = 0;

  int _y = 0;

  void init(FetchPatternData pattern, int yPos) {
    _pixelPtr = pattern.src.pixelOffset;

    _stride0 = pattern.src.stride;
    _stride1 = _stride0;

    _yStop0 = pattern.src.size.h;
    _yStop1 = _yStop0;

    _yRewindOffset = pattern.simple.vExtendData.yRewindOffset;
    _pixelPtrRewindOffset = pattern.simple.vExtendData.pixelPtrRewindOffset;

    _y = (yPos & 0xFFFFFFFF) + pattern.simple.ty;

    final int ry = pattern.simple.ry;
    if (ry == 0) {
      // Vertical Extend - Pad
      // ---------------------

      final int clampedY = _clamp(_y, 0, _yStop0 - 1);
      _pixelPtr += clampedY * _stride0;

      if (_y != clampedY) {
        // The current Y is padded at the moment so we have to setup stride0
        // and yStop0. If we are padded before the first scanline, then we
        // may hit yStop0 at some point and then go non-padded for a while,
        // otherwise, if we are padded past the last scanline we would stay
        // there forever.
        _stride0 = 0;
        _yStop0 = 0;
      } else {
        // The current Y is within bounds, so setup stride1 and yStop1 as we
        // will go to the end and then after the end is matched we will stay
        // at the end (it would pad to the last scanline).
        _stride1 = 0;
        _yStop1 = 0;
      }
    } else {
      // Vertical Extend - Repeat or Reflect
      // -----------------------------------

      _y = (_y & 0xFFFFFFFF) % (ry & 0xFFFFFFFF);

      // If reflecting, we need few additional checks to reflect vertically.
      // We are either reflecting now (the first check) or we would be
      // reflecting after the initial repeat (the second condition).
      if (_y >= _yStop0) {
        _pixelPtr += (_yStop0 - 1) * _stride0;
        _stride0 = -_stride0;
        _y -= _yStop0;
      } else if (_yStop0 != ry) {
        _stride1 = -_stride0;
      }

      _pixelPtr += _y * _stride0;
    }
  }

  @pragma('vm:prefer-inline')
  void advance1() {
    if (++_y == _yStop0) {
      final int ys = _yStop0;
      _yStop0 = _yStop1;
      _yStop1 = ys;
      final int st = _stride0;
      _stride0 = _stride1;
      _stride1 = st;

      _y -= _yRewindOffset;
      _pixelPtr -= _pixelPtrRewindOffset;
    } else {
      _pixelPtr += _stride0;
    }
  }

  int get pixelPtr => _pixelPtr;
}

/// `bl_clamp<intptr_t>(a, b, c)` - `bl_min(c, bl_max(b, a))`.
@pragma('vm:prefer-inline')
int _clamp(int a, int b, int c) {
  final int t = a < b ? b : a;
  return c < t ? c : t;
}

/// `FetchPatternVertFyExtendCtxAny`.
final class FetchPatternVertFyExtendCtxAny {
  int _pixelPtr0 = 0;
  final FetchPatternVertAAExtendCtxAny _ctx = FetchPatternVertAAExtendCtxAny();

  void init(FetchPatternData pattern, int yPos) {
    _ctx.init(pattern, yPos);
    _pixelPtr0 = _ctx.pixelPtr;
    _ctx.advance1();
  }

  @pragma('vm:prefer-inline')
  void advance1() {
    _pixelPtr0 = _ctx.pixelPtr;
    _ctx.advance1();
  }

  int get pixelPtr0 => _pixelPtr0;
  int get pixelPtr1 => _ctx.pixelPtr;
}

/// `FetchPatternHorzExtendCtxPad<kBPP>`.
final class FetchPatternHorzExtendCtxPad {
  final int _bpp;

  int _x = 0;
  int _tx = 0;
  int _mx = 0;

  FetchPatternHorzExtendCtxPad(this._bpp);

  void _initPattern(FetchPatternData pattern) {
    _tx = pattern.simple.tx * _bpp;
    _mx = (pattern.src.size.w - 1) * _bpp;
  }

  void rectInit(FetchPatternData pattern, int xPos, int rectWidth) {
    _initPattern(pattern);
    _tx += (xPos & 0xFFFFFFFF) * _bpp;
  }

  void rectStart(int xPos) {
    _x = _tx;
  }

  void spanInit(FetchPatternData pattern) {
    _initPattern(pattern);
  }

  void spanStart(int xPos) {
    _x = (xPos & 0xFFFFFFFF) * _bpp + _tx;
  }

  void spanAdvance(int xPos, int xDiff) {
    _x += (xDiff & 0xFFFFFFFF) * _bpp;
  }

  void spanEnd(int xPos) {}

  @pragma('vm:prefer-inline')
  int index() => _clamp(_x, 0, _mx);

  @pragma('vm:prefer-inline')
  void advance1() {
    _x += _bpp;
  }
}

/// `FetchPatternHorzExtendCtxRepeat<kBPP>` (`uintptr_t` arithmetic).
final class FetchPatternHorzExtendCtxRepeat {
  final int _bpp;

  int _x = 0;
  int _tx = 0;
  int _w = 0;

  FetchPatternHorzExtendCtxRepeat(this._bpp);

  void _initPattern(FetchPatternData pattern) {
    _w = pattern.src.size.w * _bpp;
    _tx = pattern.simple.tx * _bpp;
  }

  void rectInit(FetchPatternData pattern, int xPos, int rectWidth) {
    _initPattern(pattern);
    _tx = ((xPos & 0xFFFFFFFF) * _bpp + _tx) % _w;
  }

  void rectStart(int xPos) {
    _x = _tx;
  }

  void spanInit(FetchPatternData pattern) {
    _initPattern(pattern);
  }

  void spanStart(int xPos) {
    _x = ((xPos & 0xFFFFFFFF) * _bpp + _tx) % _w;
  }

  void spanAdvance(int xPos, int xDiff) {
    _x += (xDiff & 0xFFFFFFFF) * _bpp;
    if (_x >= _w) _x = _x % _w;
  }

  void spanEnd(int xPos) {}

  @pragma('vm:prefer-inline')
  int index() => _x;

  @pragma('vm:prefer-inline')
  void advance1() {
    _x += _bpp;
    if (_x >= _w) _x = 0;
  }
}

/// `FetchPatternHorzExtendCtxRoR<kBPP>`.
final class FetchPatternHorzExtendCtxRoR {
  final int _bpp;

  int _x = 0;
  int _tx = 0;
  int _rx = 0;
  int _w = 0;

  FetchPatternHorzExtendCtxRoR(this._bpp);

  void _initPattern(FetchPatternData pattern) {
    _w = pattern.src.size.w;
    _rx = pattern.simple.rx;
    _tx = pattern.simple.tx;
  }

  void rectInit(FetchPatternData pattern, int xPos, int rectWidth) {
    _initPattern(pattern);
    _tx = ((xPos & 0xFFFFFFFF) + _tx) % _rx;
    if (_tx >= _w) _tx -= _rx;
  }

  void rectStart(int xPos) {
    _x = _tx;
  }

  void spanInit(FetchPatternData pattern) {
    _initPattern(pattern);
  }

  void spanStart(int xPos) {
    _x = ((xPos & 0xFFFFFFFF) + _tx) % _rx;
    if (_x >= _w) _x -= _rx;
  }

  void spanAdvance(int xPos, int xDiff) {
    _x += xDiff & 0xFFFFFFFF;
    if (_x >= _w) {
      _x = _x % _rx;
      if (_x >= _w) _x -= _rx;
    }
  }

  void spanEnd(int xPos) {}

  @pragma('vm:prefer-inline')
  int index() => (_x ^ (_x >> 63)) * _bpp;

  @pragma('vm:prefer-inline')
  void advance1() {
    if (++_x >= _w) _x -= _rx;
  }
}

/// `FetchPatternAffineCtx` (`Vec::u64x2` / `Vec::i32x2` members as pairs of
/// ints).
final class FetchPatternAffineCtx {
  int xx = 0, xy = 0;
  int yx = 0, yy = 0;
  int tx = 0, ty = 0;
  int px = 0, py = 0;
  int ox = 0, oy = 0;
  int rx = 0, ry = 0;
  int minX = 0, minY = 0;
  int maxX = 0, maxY = 0;
  int corX = 0, corY = 0;
  int tw = 0, th = 0;

  void _initPattern(FetchPatternData pattern) {
    final FetchPatternAffineData a = pattern.affine;
    xx = a.xx;
    xy = a.xy;
    yx = a.yx;
    yy = a.yy;
    tx = a.tx;
    ty = a.ty;
    ox = (a.ox >>> 32).toSigned(32);
    oy = (a.oy >>> 32).toSigned(32);
    rx = (a.rx >>> 32).toSigned(32);
    ry = (a.ry >>> 32).toSigned(32);
    minX = a.minX;
    minY = a.minY;
    maxX = a.maxX;
    maxY = a.maxY;
    corX = a.corX;
    corY = a.corY;

    tw = Math.truncToInt(a.tw);
    th = Math.truncToInt(a.th);
  }

  /// `normalize_px_py(v)` - stores the result to [px] / [py].
  @pragma('vm:prefer-inline')
  void _normalizePxPy(int vx, int vy) {
    int x = (vx >>> 32).toSigned(32).remainder(tw);
    int y = (vy >>> 32).toSigned(32).remainder(th);

    if (x < 0) x = (x + rx).toSigned(32);
    if (y < 0) y = (y + ry).toSigned(32);

    if (x > ox) x = (x - rx).toSigned(32);
    if (y > oy) y = (y - ry).toSigned(32);

    px = ((x & 0xFFFFFFFF) << 32) | (vx & 0xFFFFFFFF);
    py = ((y & 0xFFFFFFFF) << 32) | (vy & 0xFFFFFFFF);
  }

  void rectInitY(ContextData ctxData, FetchPatternData pattern, int xPos,
      int yPos, int rectWidth) {
    _initPattern(pattern);
    tx += yx * (yPos & 0xFFFFFFFF) + xx * (xPos & 0xFFFFFFFF);
    ty += yy * (yPos & 0xFFFFFFFF) + xy * (xPos & 0xFFFFFFFF);
  }

  void rectStartX(int xPos) {
    _normalizePxPy(tx, ty);
  }

  void spanInitY(ContextData ctxData, FetchPatternData pattern, int yPos) {
    _initPattern(pattern);
    tx += yx * (yPos & 0xFFFFFFFF);
    ty += yy * (yPos & 0xFFFFFFFF);
  }

  void spanStartX(int xPos) {
    _normalizePxPy(
        tx + xx * (xPos & 0xFFFFFFFF), ty + xy * (xPos & 0xFFFFFFFF));
  }

  void spanAdvanceX(int xPos, int xDiff) {
    _normalizePxPy(
        px + xx * (xDiff & 0xFFFFFFFF), py + xy * (xDiff & 0xFFFFFFFF));
  }

  void spanEndX(int xPos) {}

  void advanceY() {
    tx += yx;
    ty += yy;
  }

  @pragma('vm:prefer-inline')
  int fracX() => (px & 0xFFFFFFFF) >>> 24;

  @pragma('vm:prefer-inline')
  int fracY() => (py & 0xFFFFFFFF) >>> 24;

  /// `index(offX, offY).x`.
  @pragma('vm:prefer-inline')
  int indexX([int offX = 0]) {
    int x = ((px >>> 32) + offX).toSigned(32);

    // Step A - Handle a possible underflow (PAD).
    if (x < minX) x = minX;

    // Step B - Handle a possible overflow (PAD | Bilinear overflow).
    if (x > maxX) x = corX;

    // Step C - Handle a possible reflection (RoR).
    return (x ^ (x >> 31)) & 0xFFFFFFFF;
  }

  /// `index(offX, offY).y`.
  @pragma('vm:prefer-inline')
  int indexY([int offY = 0]) {
    int y = ((py >>> 32) + offY).toSigned(32);

    if (y < minY) y = minY;
    if (y > maxY) y = corY;

    return (y ^ (y >> 31)) & 0xFFFFFFFF;
  }

  @pragma('vm:prefer-inline')
  void advanceX() {
    px += xx;
    py += xy;

    int x = (px >>> 32).toSigned(32);
    int y = (py >>> 32).toSigned(32);

    if (x > ox) x = (x - rx).toSigned(32);
    if (y > oy) y = (y - ry).toSigned(32);

    px = ((x & 0xFFFFFFFF) << 32) | (px & 0xFFFFFFFF);
    py = ((y & 0xFFFFFFFF) << 32) | (py & 0xFFFFFFFF);
  }
}

// Fetch - Pattern - Base
// ======================

/// Common state of the pattern fetchers: the source buffer views and the
/// [PixelIOKind] of the source format.
abstract base class FetchPatternBase extends FetchOp {
  /// [PixelIOKind] of the source format.
  final int srcKind;

  /// `kSrcBPP`.
  final int srcBpp;

  ByteData _bd = _emptyBd;
  Uint8List _u8 = _emptyU8;

  FetchPatternBase(int srcFormat)
      : srcKind = PixelIOKind.fromFormat(srcFormat),
        srcBpp = FormatMetadata.bpp(srcFormat),
        super(false);

  @pragma('vm:prefer-inline')
  void _initSource(FetchPatternData pattern) {
    _u8 = pattern.src.pixelData;
    _bd = pattern.src.byteData;
  }

  /// `PixelIO<PixelType, kFormat>::fetch(ptr)`.
  @pragma('vm:prefer-inline')
  int _load(int ptr) => pixelIOFetchP32(srcKind, _bd, _u8, ptr);

  @override
  Uint8List? get sourcePixels => _u8;

  static final Uint8List _emptyU8 = Uint8List(0);
  static final ByteData _emptyBd = ByteData(0);
}

// Fetch - Pattern - Aligned
// =========================

/// `FetchPatternAlignedBlit<DstPixelT, kFormat>`.
final class FetchPatternAlignedBlit extends FetchPatternBase {
  int _pixelPtr = 0;
  int _stride = 0;

  FetchPatternAlignedBlit(super.srcFormat);

  void _initFetch(FetchPatternData pattern) {
    _initSource(pattern);
    _pixelPtr = pattern.src.pixelOffset;
    _stride = pattern.src.stride;
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    final FetchPatternData pattern = fetchData.pattern;
    _initFetch(pattern);

    final int tx = pattern.simple.tx & 0xFFFFFFFF;
    final int ty = pattern.simple.ty & 0xFFFFFFFF;

    _pixelPtr += ((yPos - ty) & 0xFFFFFFFF) * _stride +
        ((xPos - tx) & 0xFFFFFFFF) * srcBpp;
    _stride -= (rectWidth & 0xFFFFFFFF) * srcBpp;
  }

  @override
  void rectStartX(int xPos) {}

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchPatternData pattern = fetchData.pattern;
    _initFetch(pattern);

    final int tx = pattern.simple.tx & 0xFFFFFFFF;
    final int ty = pattern.simple.ty & 0xFFFFFFFF;

    _pixelPtr += ((yPos - ty) & 0xFFFFFFFF) * _stride;
    _pixelPtr -= tx * srcBpp;
  }

  @override
  void spanStartX(int xPos) {
    _pixelPtr += (xPos & 0xFFFFFFFF) * srcBpp;
  }

  @override
  void spanAdvanceX(int xPos, int xDiff) {
    _pixelPtr += (xDiff & 0xFFFFFFFF) * srcBpp;
  }

  @override
  void spanEndX(int xPos) {
    _pixelPtr -= (xPos & 0xFFFFFFFF) * srcBpp;
  }

  @override
  void advanceY() {
    _pixelPtr += _stride;
  }

  @override
  void fetchN(Uint32List out, int n) {
    for (int i = 0; i < n; i++) {
      out[i] = fetch();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    final int pixel = _load(_pixelPtr);
    _pixelPtr += srcBpp;
    return pixel;
  }
}

/// `FetchPatternAlignedPad<DstPixelT, kFormat>` (`FetchPatternAlignedAny`
/// with `FetchPatternHorzExtendCtxPad`).
final class FetchPatternAlignedPad extends FetchPatternBase {
  final FetchPatternVertAAExtendCtxAny _ctxY = FetchPatternVertAAExtendCtxAny();
  final FetchPatternHorzExtendCtxPad _ctxX;

  FetchPatternAlignedPad(super.srcFormat)
      : _ctxX = FetchPatternHorzExtendCtxPad(FormatMetadata.bpp(srcFormat));

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.rectInit(pattern, xPos, rectWidth);
  }

  @override
  void rectStartX(int xPos) => _ctxX.rectStart(xPos);

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.spanInit(pattern);
  }

  @override
  void spanStartX(int xPos) => _ctxX.spanStart(xPos);

  @override
  void spanAdvanceX(int xPos, int xDiff) => _ctxX.spanAdvance(xPos, xDiff);

  @override
  void spanEndX(int xPos) => _ctxX.spanEnd(xPos);

  @override
  void advanceY() => _ctxY.advance1();

  @override
  void fetchN(Uint32List out, int n) {
    for (int i = 0; i < n; i++) {
      out[i] = fetch();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    final int pixel = _load(_ctxY.pixelPtr + _ctxX.index());
    _ctxX.advance1();
    return pixel;
  }
}

/// `FetchPatternAlignedRepeat<DstPixelT, kFormat>`.
final class FetchPatternAlignedRepeat extends FetchPatternBase {
  final FetchPatternVertAAExtendCtxAny _ctxY = FetchPatternVertAAExtendCtxAny();
  final FetchPatternHorzExtendCtxRepeat _ctxX;

  FetchPatternAlignedRepeat(super.srcFormat)
      : _ctxX = FetchPatternHorzExtendCtxRepeat(FormatMetadata.bpp(srcFormat));

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.rectInit(pattern, xPos, rectWidth);
  }

  @override
  void rectStartX(int xPos) => _ctxX.rectStart(xPos);

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.spanInit(pattern);
  }

  @override
  void spanStartX(int xPos) => _ctxX.spanStart(xPos);

  @override
  void spanAdvanceX(int xPos, int xDiff) => _ctxX.spanAdvance(xPos, xDiff);

  @override
  void spanEndX(int xPos) => _ctxX.spanEnd(xPos);

  @override
  void advanceY() => _ctxY.advance1();

  @override
  void fetchN(Uint32List out, int n) {
    for (int i = 0; i < n; i++) {
      out[i] = fetch();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    final int pixel = _load(_ctxY.pixelPtr + _ctxX.index());
    _ctxX.advance1();
    return pixel;
  }
}

/// `FetchPatternAlignedRoR<DstPixelT, kFormat>`.
final class FetchPatternAlignedRoR extends FetchPatternBase {
  final FetchPatternVertAAExtendCtxAny _ctxY = FetchPatternVertAAExtendCtxAny();
  final FetchPatternHorzExtendCtxRoR _ctxX;

  FetchPatternAlignedRoR(super.srcFormat)
      : _ctxX = FetchPatternHorzExtendCtxRoR(FormatMetadata.bpp(srcFormat));

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.rectInit(pattern, xPos, rectWidth);
  }

  @override
  void rectStartX(int xPos) => _ctxX.rectStart(xPos);

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.spanInit(pattern);
  }

  @override
  void spanStartX(int xPos) => _ctxX.spanStart(xPos);

  @override
  void spanAdvanceX(int xPos, int xDiff) => _ctxX.spanAdvance(xPos, xDiff);

  @override
  void spanEndX(int xPos) => _ctxX.spanEnd(xPos);

  @override
  void advanceY() => _ctxY.advance1();

  @override
  void fetchN(Uint32List out, int n) {
    for (int i = 0; i < n; i++) {
      out[i] = fetch();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    final int pixel = _load(_ctxY.pixelPtr + _ctxX.index());
    _ctxX.advance1();
    return pixel;
  }
}

// Fetch - Pattern - FxFy
// ======================

/// `FetchPatternFxFyPad<DstPixelT, kFormat>` (`FetchPatternFxFyAny` with
/// `FetchPatternHorzExtendCtxPad`).
final class FetchPatternFxFyPad extends FetchPatternBase {
  final FetchPatternVertFyExtendCtxAny _ctxY = FetchPatternVertFyExtendCtxAny();
  final FetchPatternHorzExtendCtxPad _ctxX;

  /// `_pAcc` (unpacked: `u20`, `u31`).
  int _pAccRB = 0;
  int _pAccAG = 0;

  int _wa = 0;
  int _wb = 0;
  int _wc = 0;
  int _wd = 0;

  FetchPatternFxFyPad(super.srcFormat)
      : _ctxX = FetchPatternHorzExtendCtxPad(FormatMetadata.bpp(srcFormat));

  void _initAccX() {
    final int index = _ctxX.index();
    final int p0 = _load(_ctxY.pixelPtr0 + index);
    final int p1 = _load(_ctxY.pixelPtr1 + index);

    _pAccRB = p32UnpackRB(p0) * _wa + p32UnpackRB(p1) * _wc;
    _pAccAG = p32UnpackAG(p0) * _wa + p32UnpackAG(p1) * _wc;
  }

  void _initFxFy(FetchPatternData pattern) {
    _wa = pattern.simple.wa;
    _wb = pattern.simple.wb;
    _wc = pattern.simple.wc;
    _wd = pattern.simple.wd;
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.rectInit(pattern, xPos, rectWidth);
    _initFxFy(pattern);
  }

  @override
  void rectStartX(int xPos) {
    _ctxX.rectStart(xPos);
    _initAccX();
  }

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.spanInit(pattern);
    _initFxFy(pattern);
  }

  @override
  void spanStartX(int xPos) {
    _ctxX.spanStart(xPos);
    _initAccX();
  }

  @override
  void spanAdvanceX(int xPos, int xDiff) {
    _ctxX.spanAdvance(xPos, xDiff);
    _initAccX();
  }

  @override
  void spanEndX(int xPos) => _ctxX.spanEnd(xPos);

  @override
  void advanceY() => _ctxY.advance1();

  @override
  void fetchN(Uint32List out, int n) {
    for (int i = 0; i < n; i++) {
      out[i] = fetch();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    _ctxX.advance1();

    final int index = _ctxX.index();
    final int pixel0 = _load(_ctxY.pixelPtr0 + index);
    final int pixel1 = _load(_ctxY.pixelPtr1 + index);

    final int p0RB = p32UnpackRB(pixel0);
    final int p0AG = p32UnpackAG(pixel0);
    final int p1RB = p32UnpackRB(pixel1);
    final int p1AG = p32UnpackAG(pixel1);

    final int uRB = p0RB * _wb + p1RB * _wd + _pAccRB;
    final int uAG = p0AG * _wb + p1AG * _wd + _pAccAG;

    _pAccRB = p0RB * _wa + p1RB * _wc;
    _pAccAG = p0AG * _wa + p1AG * _wc;
    return u32Pack(u32Div256(uRB), u32Div256(uAG));
  }
}

/// `FetchPatternFxFyRoR<DstPixelT, kFormat>`.
final class FetchPatternFxFyRoR extends FetchPatternBase {
  final FetchPatternVertFyExtendCtxAny _ctxY = FetchPatternVertFyExtendCtxAny();
  final FetchPatternHorzExtendCtxRoR _ctxX;

  int _pAccRB = 0;
  int _pAccAG = 0;

  int _wa = 0;
  int _wb = 0;
  int _wc = 0;
  int _wd = 0;

  FetchPatternFxFyRoR(super.srcFormat)
      : _ctxX = FetchPatternHorzExtendCtxRoR(FormatMetadata.bpp(srcFormat));

  void _initAccX() {
    final int index = _ctxX.index();
    final int p0 = _load(_ctxY.pixelPtr0 + index);
    final int p1 = _load(_ctxY.pixelPtr1 + index);

    _pAccRB = p32UnpackRB(p0) * _wa + p32UnpackRB(p1) * _wc;
    _pAccAG = p32UnpackAG(p0) * _wa + p32UnpackAG(p1) * _wc;
  }

  void _initFxFy(FetchPatternData pattern) {
    _wa = pattern.simple.wa;
    _wb = pattern.simple.wb;
    _wc = pattern.simple.wc;
    _wd = pattern.simple.wd;
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.rectInit(pattern, xPos, rectWidth);
    _initFxFy(pattern);
  }

  @override
  void rectStartX(int xPos) {
    _ctxX.rectStart(xPos);
    _initAccX();
  }

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchPatternData pattern = fetchData.pattern;
    _initSource(pattern);
    _ctxY.init(pattern, yPos);
    _ctxX.spanInit(pattern);
    _initFxFy(pattern);
  }

  @override
  void spanStartX(int xPos) {
    _ctxX.spanStart(xPos);
    _initAccX();
  }

  @override
  void spanAdvanceX(int xPos, int xDiff) {
    _ctxX.spanAdvance(xPos, xDiff);
    _initAccX();
  }

  @override
  void spanEndX(int xPos) => _ctxX.spanEnd(xPos);

  @override
  void advanceY() => _ctxY.advance1();

  @override
  void fetchN(Uint32List out, int n) {
    for (int i = 0; i < n; i++) {
      out[i] = fetch();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    _ctxX.advance1();

    final int index = _ctxX.index();
    final int pixel0 = _load(_ctxY.pixelPtr0 + index);
    final int pixel1 = _load(_ctxY.pixelPtr1 + index);

    final int p0RB = p32UnpackRB(pixel0);
    final int p0AG = p32UnpackAG(pixel0);
    final int p1RB = p32UnpackRB(pixel1);
    final int p1AG = p32UnpackAG(pixel1);

    final int uRB = p0RB * _wb + p1RB * _wd + _pAccRB;
    final int uAG = p0AG * _wb + p1AG * _wd + _pAccAG;

    _pAccRB = p0RB * _wa + p1RB * _wc;
    _pAccAG = p0AG * _wa + p1AG * _wc;
    return u32Pack(u32Div256(uRB), u32Div256(uAG));
  }
}

// Fetch - Pattern - Affine
// ========================

/// `FetchPatternAffineNNBase<DstPixelT, kFormat>`.
abstract base class FetchPatternAffineBase extends FetchPatternBase {
  int _pixelData = 0;
  int _stride = 0;
  final FetchPatternAffineCtx _ctx = FetchPatternAffineCtx();

  FetchPatternAffineBase(super.srcFormat);

  void _initAffine(FetchPatternData pattern) {
    _initSource(pattern);
    _pixelData = pattern.src.pixelOffset;
    _stride = pattern.src.stride;
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    final FetchPatternData pattern = fetchData.pattern;
    _initAffine(pattern);
    _ctx.rectInitY(ctxData, pattern, xPos, yPos, rectWidth);
  }

  @override
  void rectStartX(int xPos) => _ctx.rectStartX(xPos);

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchPatternData pattern = fetchData.pattern;
    _initAffine(pattern);
    _ctx.spanInitY(ctxData, pattern, yPos);
  }

  @override
  void spanStartX(int xPos) => _ctx.spanStartX(xPos);

  @override
  void spanAdvanceX(int xPos, int xDiff) => _ctx.spanAdvanceX(xPos, xDiff);

  @override
  void spanEndX(int xPos) => _ctx.spanEndX(xPos);

  @override
  void advanceY() => _ctx.advanceY();
}

/// `FetchPatternAffineNNAny<DstPixelT, kFormat>`.
final class FetchPatternAffineNNAny extends FetchPatternAffineBase {
  FetchPatternAffineNNAny(super.srcFormat);

  @override
  void fetchN(Uint32List out, int n) {
    for (int i = 0; i < n; i++) {
      out[i] = fetch();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    final FetchPatternAffineCtx ctx = _ctx;
    final int ix = ctx.indexX();
    final int iy = ctx.indexY();
    ctx.advanceX();

    final int p = _pixelData + iy * _stride + ix * srcBpp;
    return _load(p);
  }
}

/// `FetchPatternAffineBIAny<DstPixelT, kFormat>`.
final class FetchPatternAffineBIAny extends FetchPatternAffineBase {
  FetchPatternAffineBIAny(super.srcFormat);

  @override
  void fetchN(Uint32List out, int n) {
    for (int i = 0; i < n; i++) {
      out[i] = fetch();
    }
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    final FetchPatternAffineCtx ctx = _ctx;
    final int index0x = ctx.indexX();
    final int index0y = ctx.indexY();
    final int index1x = ctx.indexX(1);
    final int index1y = ctx.indexY(1);

    final int wx = ctx.fracX();
    final int wy = ctx.fracY();

    ctx.advanceX();

    final int ix = 256 - wx;
    final int iy = 256 - wy;

    final int line0 = _pixelData + index0y * _stride;
    final int line1 = _pixelData + index1y * _stride;

    final int a = _load(line0 + index0x * srcBpp);
    final int b = _load(line1 + index0x * srcBpp);
    final int c = _load(line0 + index1x * srcBpp);
    final int d = _load(line1 + index1x * srcBpp);

    int p0RB = p32UnpackRB(a) * iy + p32UnpackRB(b) * wy;
    int p0AG = p32UnpackAG(a) * iy + p32UnpackAG(b) * wy;

    int p1RB = p32UnpackRB(c) * iy + p32UnpackRB(d) * wy;
    int p1AG = p32UnpackAG(c) * iy + p32UnpackAG(d) * wy;

    p0RB = u32Div256(p0RB) * ix;
    p0AG = u32Div256(p0AG) * ix;
    p1RB = u32Div256(p1RB) * wx;
    p1AG = u32Div256(p1AG) * wx;

    return u32Pack(u32Div256(p0RB + p1RB), u32Div256(p0AG + p1AG));
  }
}

/// `FetchPatternDispatch<kFetchType, DstPixelT, kSrcFormat>::Fetch` - a new
/// pattern fetcher of [fetchType] reading [srcFormat] pixels.
FetchOp? createFetchPattern(int fetchType, int srcFormat) {
  switch (fetchType) {
    case FetchType.kPatternAlignedBlit:
      return FetchPatternAlignedBlit(srcFormat);
    case FetchType.kPatternAlignedPad:
      return FetchPatternAlignedPad(srcFormat);
    case FetchType.kPatternAlignedRepeat:
      return FetchPatternAlignedRepeat(srcFormat);
    case FetchType.kPatternAlignedRoR:
      return FetchPatternAlignedRoR(srcFormat);
    case FetchType.kPatternFxPad:
    case FetchType.kPatternFyPad:
    case FetchType.kPatternFxFyPad:
      return FetchPatternFxFyPad(srcFormat);
    case FetchType.kPatternFxRoR:
    case FetchType.kPatternFyRoR:
    case FetchType.kPatternFxFyRoR:
      return FetchPatternFxFyRoR(srcFormat);
    case FetchType.kPatternAffineNNAny:
    case FetchType.kPatternAffineNNOpt:
      return FetchPatternAffineNNAny(srcFormat);
    case FetchType.kPatternAffineBIAny:
    case FetchType.kPatternAffineBIOpt:
      return FetchPatternAffineBIAny(srcFormat);
    default:
      return null;
  }
}

// Fetch - Gradient - Base
// =======================

/// `FetchGradientBase<PixelType, kQuality>` (`kQuality` is either
/// `BL_GRADIENT_QUALITY_NEAREST` or `BL_GRADIENT_QUALITY_DITHER`).
abstract base class FetchGradientBase extends FetchOp {
  /// Whether this is the `BL_GRADIENT_QUALITY_DITHER` specialization.
  final bool dither;

  Uint32List _table = _emptyTable;
  int _dmOffsetY = 0;
  int _dmOffsetX = 0;

  static const int kAdvanceYMask = (16 * 16 * 2) - 1;

  static final Uint32List _emptyTable = Uint32List(0);

  FetchGradientBase(this.dither) : super(false);

  void _initGradientBase(
      ContextData ctxData, FetchGradientData gradient, int yPos) {
    _table = gradient.lut.data;
    if (dither) {
      _dmOffsetY =
          (((ctxData.pixelOrigin.y & 0xFFFFFFFF) + yPos) & 15) * (16 * 2) +
              (ctxData.pixelOrigin.x & 15);
    }
  }

  @pragma('vm:prefer-inline')
  void _initGradientX(int xPos) {
    if (dither) _dmOffsetX = xPos & 15;
  }

  @pragma('vm:prefer-inline')
  void _advanceGradientY() {
    if (dither) _dmOffsetY = (_dmOffsetY + 16 * 2) & kAdvanceYMask;
  }

  @pragma('vm:prefer-inline')
  int _fetchPixel(int idx) {
    if (!dither) {
      // `PixelIO<PixelType, kPRGB32>::fetch(table + idx)`.
      return _table[idx];
    }

    // `BLRgba64 v{table[idx]}` (two words per entry).
    final int lo = _table[idx * 2];
    final int hi = _table[idx * 2 + 1];
    final int dd = commonTable.bayerMatrix16x16[_dmOffsetY + _dmOffsetX];

    final int a = (hi >>> 16) >>> 8;
    int r = ((hi & 0xFFFF) + dd) >>> 8;
    int g = ((lo >>> 16) + dd) >>> 8;
    int b = ((lo & 0xFFFF) + dd) >>> 8;
    if (r > a) r = a;
    if (g > a) g = a;
    if (b > a) b = a;

    _dmOffsetX = (_dmOffsetX + 1) & 15;
    return pixelIOMakeP32(r, g, b, a);
  }
}

// Fetch - Gradient - Linear
// =========================

/// `FetchLinearGradient<PixelType, kQuality, kIsPad>`.
final class FetchLinearGradient extends FetchGradientBase {
  /// `kIsPad`.
  final bool isPad;

  int _pt = 0;
  int _dt = 0;
  int _py = 0;
  int _dy = 0;
  int _maxi = 0;
  int _rori = 0;

  FetchLinearGradient(super.dither, this.isPad);

  void _initFetch(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchGradientData gradient = fetchData.gradient;
    final FetchGradientLinearData linear = gradient.linear;

    _initGradientBase(ctxData, gradient, yPos);
    _pt = 0;
    _py = linear.pt0;
    _dt = linear.dt;
    _dy = linear.dy;
    _maxi = linear.maxi;
    _rori = linear.rori;
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    _initFetch(ctxData, fetchData, yPos);
    _py += (yPos & 0xFFFFFFFF) * _dy + (xPos & 0xFFFFFFFF) * _dt;
  }

  @override
  void rectStartX(int xPos) {
    _initGradientX(xPos);
    _pt = _py;
  }

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    _initFetch(ctxData, fetchData, yPos);
    _py += (yPos & 0xFFFFFFFF) * _dy;
  }

  @override
  void spanStartX(int xPos) {
    _initGradientX(xPos);
    _pt = _py + (xPos & 0xFFFFFFFF) * _dt;
  }

  @override
  void spanAdvanceX(int xPos, int xDiff) {
    _initGradientX(xPos);
    _pt += (xDiff & 0xFFFFFFFF) * _dt;
  }

  @override
  void spanEndX(int xPos) {}

  @override
  void advanceY() {
    _py += _dy;
    _advanceGradientY();
  }

  @override
  void fetchN(Uint32List out, int n) {
    if (dither) {
      for (int i = 0; i < n; i++) {
        out[i] = fetch();
      }
      return;
    }

    // `fetch()` with the state in locals.
    final Uint32List table = _table;
    final int dt = _dt;
    final int maxi = _maxi;
    int pt = _pt;
    if (isPad) {
      for (int i = 0; i < n; i++) {
        int idx = (pt >>> 32).toSigned(32);
        if (idx < 0) idx = 0;
        if (idx > maxi) idx = maxi;
        pt += dt;
        out[i] = table[idx];
      }
    } else {
      final int rori = _rori;
      for (int i = 0; i < n; i++) {
        final int x = (pt >>> 32) & maxi;
        final int y = x ^ rori;
        pt += dt;
        out[i] = table[y < x ? y : x];
      }
    }
    _pt = pt;
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    int idx = _pt >>> 32;

    if (isPad) {
      idx = idx.toSigned(32);
      if (idx < 0) idx = 0;
      if (idx > _maxi) idx = _maxi;
    } else {
      final int i = idx & _maxi;
      final int j = i ^ _rori;
      idx = j < i ? j : i;
    }

    _pt += _dt;
    return _fetchPixel(idx);
  }
}

// Fetch - Gradient - Radial
// =========================

/// Rounds [x] to `float` (the same as storing it to a `Float32List` and
/// reading it back: both convert with the IEEE round-to-nearest-even
/// conversion instruction, without the memory round trip).
@pragma('vm:prefer-inline')
double _rf(double x) => Float32x4.splat(x).x;

/// `FetchRadialGradient<PixelType, kQuality, kIsPad>`.
final class FetchRadialGradient extends FetchGradientBase {
  /// `kIsPad`.
  final bool isPad;

  double _tpX = 0.0;
  double _tpY = 0.0;
  double _yyYxX = 0.0;
  double _yyYxY = 0.0;

  double _b0 = 0.0;
  double _by = 0.0;
  double _dd0 = 0.0;
  double _ddy = 0.0;

  double _inv2a = 0.0;
  double _amul4 = 0.0;
  double _sqInv2a = 0.0;
  double _sqFr = 0.0;

  double _y = 0.0;

  // `float` members.
  double _x = 0.0;
  double _b = 0.0;
  double _d = 0.0;
  double _dd = 0.0;

  double _bd = 0.0;
  double _ddd = 0.0;

  int _maxi = 0;
  int _rori = 0;

  FetchRadialGradient(super.dither, this.isPad);

  void _initFetch(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchGradientData gradient = fetchData.gradient;
    final FetchGradientRadialData radial = gradient.radial;

    _initGradientBase(ctxData, gradient, yPos);

    _tpX = radial.tx;
    _tpY = radial.ty;
    _yyYxX = radial.yx;
    _yyYxY = radial.yy;

    _b0 = radial.b0;
    _by = radial.by;
    _dd0 = radial.dd0;
    _ddy = radial.ddy;

    _inv2a = radial.inv2a;
    _amul4 = radial.amul4;
    _sqFr = radial.sqFr;
    _sqInv2a = radial.sqInv2a;

    _bd = radial.f32Bd;
    _ddd = radial.f32Ddd;

    _maxi = radial.maxi;
    _rori = radial.rori;

    _y = yPos.toSigned(32).toDouble();
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    _initFetch(ctxData, fetchData, yPos);
  }

  @override
  void rectStartX(int xPos) {
    spanStartX(xPos);
  }

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    _initFetch(ctxData, fetchData, yPos);
  }

  @override
  void spanStartX(int xPos) {
    _initGradientX(xPos);

    final double ptX = _yyYxX * _y + _tpX;
    final double ptY = _yyYxY * _y + _tpY;
    final double b = _y * _by + _b0;
    final double sqDist = ptX * ptX + ptY * ptY;

    _x = _rf(xPos.toSigned(32).toDouble());
    _b = _rf(b * _inv2a);
    _d = _rf((_amul4 * (sqDist - _sqFr) + b * b) * _sqInv2a);
    _dd = _rf((_y * _ddy + _dd0) * _sqInv2a);
  }

  @override
  void spanAdvanceX(int xPos, int xDiff) {
    _initGradientX(xPos);
    _x = _rf(_x + xDiff.toSigned(32).toDouble());
  }

  @override
  void spanEndX(int xPos) {}

  @override
  void advanceY() {
    _y += 1.0;
    _advanceGradientY();
  }

  @override
  void fetchN(Uint32List out, int n) {
    // `fetch()` with the state in locals.
    final double dd = _dd;
    final double d = _d;
    final double ddd = _ddd;
    final double bd = _bd;
    final double b = _b;
    final int maxi = _maxi;
    final int rori = _rori;
    final Uint32List table = _table;

    double x = _x;
    for (int i = 0; i < n; i++) {
      final double sqX = _rf(x * x);

      final double inner = _rf(_rf(x * dd) + d);
      final double t = _rf(_rf(sqX * ddd) + inner);
      final double a = _rf(Math.sqrt(blAbs(t)));
      final double v = _rf(_rf(_rf(x * bd) + b) + a);

      int idx = Math.truncToInt(v) & 0xFFFFFFFF;

      x = _rf(x + 1.0);

      if (isPad) {
        idx = idx.toSigned(32);
        if (idx < 0) idx = 0;
        if (idx > maxi) idx = maxi;
      } else {
        final int ii = idx & maxi;
        final int jj = ii ^ rori;
        idx = jj < ii ? jj : ii;
      }
      out[i] = dither ? _fetchPixel(idx) : table[idx];
    }
    _x = x;
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    final double x = _x;
    final double sqX = _rf(x * x);

    final double inner = _rf(_rf(x * _dd) + _d);
    final double t = _rf(_rf(sqX * _ddd) + inner);
    final double a = _rf(Math.sqrt(blAbs(t)));
    final double v = _rf(_rf(_rf(x * _bd) + _b) + a);

    int idx = Math.truncToInt(v) & 0xFFFFFFFF;

    _x = _rf(x + 1.0);

    if (isPad) {
      idx = idx.toSigned(32);
      if (idx < 0) idx = 0;
      if (idx > _maxi) idx = _maxi;
    } else {
      final int i = idx & _maxi;
      final int j = i ^ _rori;
      idx = j < i ? j : i;
    }
    return _fetchPixel(idx);
  }
}

// Fetch - Gradient - Conic
// ========================

/// `FetchConicGradient<PixelType, kQuality>`.
final class FetchConicGradient extends FetchGradientBase {
  double _tpX = 0.0;
  double _tpY = 0.0;
  double _yyYxX = 0.0;
  double _yyYxY = 0.0;

  // `float` members.
  double _q0 = 0.0;
  double _q1 = 0.0;
  double _q2 = 0.0;
  double _q3 = 0.0;
  double _nDiv1 = 0.0;
  double _nDiv2 = 0.0;
  double _nDiv4 = 0.0;
  double _angleOffset = 0.0;
  double _xx = 0.0;

  int _maxi = 0;
  int _rori = 0;

  double _x = 0.0;
  double _tx = 0.0;
  double _ay = 0.0;
  double _by = 0.0;

  FetchConicGradient(super.dither);

  void _initFetch(ContextData ctxData, FetchData fetchData, int yPos) {
    final FetchGradientData gradient = fetchData.gradient;
    final FetchGradientConicData conic = gradient.conic;

    _initGradientBase(ctxData, gradient, yPos);

    _yyYxX = conic.yx;
    _yyYxY = conic.yy;
    final double y = yPos.toSigned(32).toDouble();
    _tpX = conic.tx + _yyYxX * y;
    _tpY = conic.ty + _yyYxY * y;

    _q0 = conic.qCoeff[0];
    _q1 = conic.qCoeff[1];
    _q2 = conic.qCoeff[2];
    _q3 = conic.qCoeff[3];

    _nDiv1 = conic.nDiv124[0];
    _nDiv2 = conic.nDiv124[1];
    _nDiv4 = conic.nDiv124[2];
    _angleOffset = conic.offset;
    _xx = conic.xx;

    _maxi = conic.maxi.toSigned(32);
    _rori = conic.rori.toSigned(32);
  }

  @override
  void rectInitFetch(ContextData ctxData, FetchData fetchData, int xPos,
      int yPos, int rectWidth) {
    _initFetch(ctxData, fetchData, yPos);
  }

  void _beginScanline() {
    _tx = _rf(_tpX);
    _ay = _rf(_tpY);
    // `Vec::and_(Vec::msb_mask(_ay), _n_div_1)`.
    _by = _ay.isNegative ? _nDiv1 : 0.0;
    _ay = blAbs(_ay);
  }

  @override
  void rectStartX(int xPos) {
    _initGradientX(xPos);
    _x = _rf(xPos.toSigned(32).toDouble());
    _beginScanline();
  }

  @override
  void spanInitY(ContextData ctxData, FetchData fetchData, int yPos) {
    _initFetch(ctxData, fetchData, yPos);
  }

  @override
  void spanStartX(int xPos) {
    _initGradientX(xPos);
    _x = _rf(xPos.toSigned(32).toDouble());
    _beginScanline();
  }

  @override
  void spanAdvanceX(int xPos, int xDiff) {
    _initGradientX(xPos);
    _x = _rf(_x + xDiff.toSigned(32).toDouble());
  }

  @override
  void spanEndX(int xPos) {}

  @override
  void advanceY() {
    _tpX += _yyYxX;
    _tpY += _yyYxY;
    _advanceGradientY();
  }

  @override
  void fetchN(Uint32List out, int n) {
    // `fetch()` with the state in locals.
    final double xx = _xx;
    final double tx = _tx;
    final double ay = _ay;
    final double by = _by;
    final double q0 = _q0;
    final double q1 = _q1;
    final double q2 = _q2;
    final double q3 = _q3;
    final double nDiv2 = _nDiv2;
    final double nDiv4 = _nDiv4;
    final double angleOffset = _angleOffset;
    final int maxi = _maxi;
    final int rori = _rori & 0xFFFFFFFF;
    final Uint32List table = _table;

    double xPos = _x;
    for (int i = 0; i < n; i++) {
      final double x = _rf(_rf(xPos * xx) + tx);
      final double ax = blAbs(x);

      final double xyMin = blMin(ax, ay);
      final double xyMax = blMax(ax, ay);

      final double s = ax == xyMin ? nDiv4 : 0.0;
      final double p = _rf(xyMin / xyMax);
      final double pSq = _rf(p * p);

      double v = _rf(_rf(pSq * q3) + q2);
      v = _rf(_rf(v * pSq) + q1);
      v = _rf(_rf(v * pSq) + q0);
      v = blAbs(_rf(_rf(v * p) + -s));
      v = blAbs(_rf(v - (x.isNegative ? nDiv2 : 0.0)));
      v = _rf(blAbs(_rf(v - by)) + angleOffset);

      int nn = Math.nearbyToInt(v);
      if (maxi < nn) nn = maxi;
      final int idx = (nn & 0xFFFFFFFF) & rori;
      xPos = _rf(xPos + 1.0);
      out[i] = dither ? _fetchPixel(idx) : table[idx];
    }
    _x = xPos;
  }

  @override
  @pragma('vm:prefer-inline')
  int fetch() {
    final double x = _rf(_rf(_x * _xx) + _tx);
    final double ax = blAbs(x);

    final double xyMin = blMin(ax, _ay);
    final double xyMax = blMax(ax, _ay);

    final double s = ax == xyMin ? _nDiv4 : 0.0;
    final double p = _rf(xyMin / xyMax);
    final double pSq = _rf(p * p);

    double v = _rf(_rf(pSq * _q3) + _q2);
    v = _rf(_rf(v * pSq) + _q1);
    v = _rf(_rf(v * pSq) + _q0);
    v = blAbs(_rf(_rf(v * p) + -s));
    v = blAbs(_rf(v - (x.isNegative ? _nDiv2 : 0.0)));
    v = _rf(blAbs(_rf(v - _by)) + _angleOffset);

    int n = Math.nearbyToInt(v);
    if (_maxi < n) n = _maxi;
    final int idx = (n & 0xFFFFFFFF) & (_rori & 0xFFFFFFFF);
    _x = _rf(_x + 1.0);
    return _fetchPixel(idx);
  }
}

/// `FetchGradientDispatch<kFetchType, DstPixelT>::Fetch` - a new gradient
/// fetcher of [fetchType].
FetchOp? createFetchGradient(int fetchType) {
  switch (fetchType) {
    case FetchType.kGradientLinearNNPad:
      return FetchLinearGradient(false, true);
    case FetchType.kGradientLinearNNRoR:
      return FetchLinearGradient(false, false);
    case FetchType.kGradientLinearDitherPad:
      return FetchLinearGradient(true, true);
    case FetchType.kGradientLinearDitherRoR:
      return FetchLinearGradient(true, false);
    case FetchType.kGradientRadialNNPad:
      return FetchRadialGradient(false, true);
    case FetchType.kGradientRadialNNRoR:
      return FetchRadialGradient(false, false);
    case FetchType.kGradientRadialDitherPad:
      return FetchRadialGradient(true, true);
    case FetchType.kGradientRadialDitherRoR:
      return FetchRadialGradient(true, false);
    case FetchType.kGradientConicNN:
      return FetchConicGradient(false);
    case FetchType.kGradientConicDither:
      return FetchConicGradient(true);
    default:
      return null;
  }
}
