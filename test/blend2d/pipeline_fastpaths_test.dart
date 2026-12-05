// Checks the shortcuts the port takes in the reference pipeline and in
// support/ (math.dart, intops.dart) for speed (they are not upstream code): each one is
// compared with the straightforward computation over many random inputs.
// The upstream comparisons (pipeline_upstream_test.dart, ...) cover them
// too, but only on the inputs upstream recorded.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/compop.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart';
import 'package:asmjit/src/blend2d/pipeline/reference/compopgeneric.dart';
import 'package:asmjit/src/blend2d/pipeline/reference/fixedpiperuntime.dart';
import 'package:asmjit/src/blend2d/pixelops/interpolation.dart';
import 'package:asmjit/src/blend2d/support/intops.dart';
import 'package:asmjit/src/blend2d/support/math.dart';
import 'package:test/test.dart';

/// 64-bit LCG (deterministic).
final class _Rng {
  int s;
  _Rng(this.s);

  int next32() {
    s = (s * 6364136223846793005 + 1442695040888963407) & 0xFFFFFFFFFFFFFFFF;
    return (s >>> 32) & 0xFFFFFFFF;
  }

  int next64() => (next32() << 32) | next32();
}

final Float32List _f32 = Float32List(1);
final Float64List _f64 = Float64List(1);
final Uint64List _u64 = Uint64List.view(_f64.buffer);

double _viaFloat32List(double x) {
  _f32[0] = x;
  return _f32[0];
}

int _bits(double x) {
  _f64[0] = x;
  return _u64[0];
}

double _fromBits(int bits) {
  _u64[0] = bits;
  return _f64[0];
}

/// `rint()` as the port computed it before the shortcut.
double _nearbyRef(double x) {
  if (!x.isFinite || x.abs() >= 4503599627370496.0) return x;
  final double r = x.roundToDouble();
  if ((r - x).abs() == 0.5 && (r % 2.0) != 0.0) {
    return Math.copySign(r - Math.copySign(1.0, x), x);
  }
  return r == 0.0 ? Math.copySign(0.0, x) : r;
}

int _nearbyToIntRef(double x) {
  final double r = _nearbyRef(x);
  if (!(r >= -2147483648.0 && r <= 2147483647.0)) return -2147483648;
  return r.toInt();
}

/// Doubles around interesting values: random bit patterns, random values
/// of several magnitudes, halves and specials.
List<double> _doubles(int seed, int n) {
  final _Rng r = _Rng(seed);
  final List<double> out = <double>[
    0.0, -0.0, 0.5, -0.5, 1.5, -1.5, 2.5, -2.5, double.infinity, //
    double.negativeInfinity, Math.nan, 2147483647.5, -2147483648.5,
    2251799813685247.5, 2251799813685248.0, -2251799813685248.5,
    4503599627370495.5, 4503599627370496.0, 1e300, -1e-300, 5e-324,
    3.4028235677973366e38, 3.4028235677973370e38, 1.1754942807573643e-38,
    1.401298464324817e-45, 7.006492321624085e-46, 7.006492321624087e-46,
  ];
  for (int i = 0; i < n; i++) {
    switch (i % 4) {
      case 0:
        out.add(_fromBits(r.next64()));
      case 1:
        final double scale = Math.copySign(1.0, (r.next32() & 1) - 0.5) *
            (1 << (r.next32() % 40)).toDouble();
        out.add(scale * (r.next32() / 4294967296.0));
      case 2:
        out.add((r.next32() - 2147483648) / 2.0);
      default:
        out.add((r.next64() >> (r.next32() % 64)) / 4.0);
    }
  }
  return out;
}

int _srcOverRef(int d, int s) => srcOverOpP32(d, s);

// `blCbrtImpl()` before it used a 64-bit view (hi/lo 32-bit words).
final Float64List _refF64 = Float64List(1);
final Uint32List _refU32 = _refF64.buffer.asUint32List();
final int _refHi = Endian.host == Endian.little ? 1 : 0;
final int _refLo = Endian.host == Endian.little ? 0 : 1;

double _cbrtRef(double x) {
  const int b1 = 715094163; // (1023-1023/3-0.03306235651)*2**20
  const int b2 = 696219795; // (1023-1023/3-54/3-0.03306235651)*2**20
  const double p0 = 1.87595182427177009643;
  const double p1 = -1.88497979543377169875;
  const double p2 = 1.621429720105354466140;
  const double p3 = -0.758397934778766047437;
  const double p4 = 0.145996192886612446982;

  final f = _refF64;
  final u = _refU32;
  final hi = _refHi;
  final lo = _refLo;

  f[0] = x;
  var hx = u[hi];
  final low = u[lo];
  final sign = hx & 0x80000000;
  hx ^= sign;
  if (hx >= 0x7ff00000) return x + x;

  double t;
  if (hx < 0x00100000) {
    if ((hx | low) == 0) return x;
    u[hi] = 0x43500000;
    u[lo] = 0;
    t = f[0] * x;
    f[0] = t;
    final high = u[hi];
    u[hi] = sign | ((high & 0x7fffffff) ~/ 3 + b2);
    u[lo] = 0;
    t = f[0];
  } else {
    u[hi] = sign | (hx ~/ 3 + b1);
    u[lo] = 0;
    t = f[0];
  }

  var r = (t * t) * (t / x);
  t = t * ((p0 + r * (p1 + r * p2)) + ((r * r) * r) * (p3 + r * p4));

  // Round t away from zero to 23 bits.
  f[0] = t;
  var l = u[lo] + 0x80000000;
  var h = u[hi];
  if (l > 0xFFFFFFFF) {
    l &= 0xFFFFFFFF;
    h = (h + 1) & 0xFFFFFFFF;
  }
  u[hi] = h;
  u[lo] = l & 0xC0000000;
  t = f[0];

  // One step Newton iteration to 53 bits with error < 0.667 ulps.
  final s = t * t;
  r = x / s;
  final w = t + t;
  r = (r - t) / (w + r);
  t = t + t * r;
  return t;
}

void main() {
  test('Float32x4.splat(x).x rounds like a Float32List', () {
    for (final double x in _doubles(1, 200000)) {
      final double a = Float32x4.splat(x).x;
      final double b = _viaFloat32List(x);
      if (b.isNaN) {
        expect(a.isNaN, isTrue, reason: '$x');
      } else {
        expect(_bits(a), _bits(b), reason: '$x');
      }
    }
  });

  test('Math.nearby / nearbyToInt shortcut', () {
    for (final double x in _doubles(2, 200000)) {
      final double a = Math.nearby(x);
      final double b = _nearbyRef(x);
      if (b.isNaN) {
        expect(a.isNaN, isTrue, reason: '$x');
      } else {
        expect(_bits(a), _bits(b), reason: '$x');
      }
      expect(Math.nearbyToInt(x), _nearbyToIntRef(x), reason: '$x');
    }
  });

  test('blCbrtImpl with a 64-bit view equals the 32-bit word version', () {
    for (final double x in _doubles(8, 300000)) {
      final double a = blCbrtImpl(x);
      final double b = _cbrtRef(x);
      if (b.isNaN) {
        expect(a.isNaN, isTrue, reason: '$x');
      } else {
        expect(_bits(a), _bits(b), reason: '$x');
      }
    }
  });

  test('IntOps.ctz32 / ctz64 (de Bruijn)', () {
    int ref(int x) {
      if (x == 0) return -1;
      final int lsb = x & -x;
      return lsb < 0 ? 63 : lsb.bitLength - 1;
    }

    final _Rng r = _Rng(7);
    for (int i = 0; i < 200000; i++) {
      final int x = r.next64() >> (r.next32() % 64);
      final int y = x << (r.next32() % 64);
      for (final int v in <int>[x, y, x & 0xFFFFFFFF, -x]) {
        expect(IntOps.ctz64(v), ref(v), reason: '$v');
        expect(IntOps.ctz32(v), ref(v & 0xFFFFFFFF), reason: '$v');
      }
    }
    expect(IntOps.ctz64(0), -1);
    expect(IntOps.ctz32(1 << 32), -1);
    expect(IntOps.ctz64(-9223372036854775807 - 1), 63);
  });

  test('SrcOver with a valid solid source, two pixels per word', () {
    final _Rng r = _Rng(3);
    final Uint32List d = Uint32List(37);
    final Uint32List e = Uint32List(37);
    for (int iter = 0; iter < 20000; iter++) {
      final int a = r.next32() & 0xFF;
      // Valid premultiplied colors, many with components equal to alpha.
      int c() {
        final int v = r.next32();
        return (v & 3) == 0 ? a : (v >>> 8) % (a + 1);
      }

      final int s = (a << 24) | (c() << 16) | (c() << 8) | c();
      expect(isValidPrgb32(s), isTrue);
      for (int i = 0; i < d.length; i++) {
        d[i] = e[i] = r.next32();
      }
      final int q = r.next32() % 5;
      final int w = 1 + r.next32() % (d.length - q - 1);
      srcOverSolidP32x2(d, q, w, s);
      for (int i = q; i < q + w; i++) {
        e[i] = _srcOverRef(e[i], s);
      }
      expect(d, e, reason: 's=${s.toRadixString(16)}');
    }
    expect(isValidPrgb32(0x80810000), isFalse);
    expect(isValidPrgb32(0x00000001), isFalse);
  });

  test('op(d, s, 255) == op(d, s)', () {
    final _Rng r = _Rng(4);
    for (int i = 0; i < 200000; i++) {
      final int d = r.next32();
      final int s = r.next32();
      expect(srcOverOpP32M(d, s, 255), srcOverOpP32(d, s));
      expect(srcCopyOpP32M(d, s, 255), s);
      expect(plusOpP32M(d, s, 255), plusOpP32(d, s));
    }
  });

  group('fills', () {
    const int w = 61;
    const int h = 7;

    final Uint32List lut = Uint32List(256);
    interpolatePrgb32(
        lut,
        256,
        <BLGradientStop>[
          BLGradientStop.rgba32(0.0, BLRgba32(0xFF102030)),
          BLGradientStop.rgba32(1.0, BLRgba32(0x80F0A050))
        ],
        2);

    /// Fills the `w x h` destination at [dstOffset] of [dst] (stride
    /// [stride]) with the workload [k] and comp op [compOp]; false if the
    /// reference pipeline doesn't implement the combination.
    bool fill(Uint8List dst, int dstOffset, int stride, int k, int compOp,
        int alpha, Uint8List src, int srcOffset,
        [int tx = 3, int ty = 5]) {
      final FetchData fd = FetchData();
      Signature sig = Signature();
      int srcFmt = 0;
      if (k == 0) {
        fd.solid.prgb32 = 0x80402010;
      } else if (k == 1) {
        fd.solid.prgb32 = 0x80FF2010; // Invalid premultiplied color.
      } else if (k == 2) {
        FetchUtils.initImageSource(fd.pattern, src, srcOffset, w * 4, w, h);
        srcFmt = BLFormat.kPRGB32;
        sig = FetchUtils.initPatternAxAy(
            fd.pattern, BLExtendMode.kRepeat, tx, ty);
      } else {
        sig = FetchUtils.initGradient(
            fd.gradient,
            k - 3,
            BLExtendMode.kPad,
            BLGradientQuality.kNearest,
            k == 3
                ? <double>[1.0, 2.0, 50.0, 6.0, 0.0, 0.0]
                : k == 4
                    ? <double>[30.0, 3.0, 20.0, 2.0, 40.0, 0.0]
                    : <double>[30.0, 3.0, 0.3, 1.0, 0.0, 0.0],
            lut,
            256,
            BLMatrix2D());
      }
      sig.addDstFormat(FormatExt.kPRGB32);
      sig.addSrcFormat(srcFmt);
      sig.addCompOp(compOp);
      sig.addFillType(FillType.kBoxA);

      final ContextData ctx = ContextData();
      ctx.dst.pixelData = dst;
      ctx.dst.pixelOffset = dstOffset;
      ctx.dst.stride = stride;
      ctx.dst.size.reset(w, h);
      ctx.dst.format = BLFormat.kPRGB32;

      final PipeStaticRuntime rt = PipeStaticRuntime.global;
      final DispatchData dd = DispatchData();
      if (rt.funcs.get!(rt, sig.value, dd, null) != 0) return false;
      final FillData fillData = FillData()..initBoxA8bpc(alpha, 0, 0, w, h);
      dd.fillFunc!(ctx, fillData, fd);
      return true;
    }

    test('unaligned destinations give the same pixels', () {
      final _Rng r = _Rng(5);
      final Uint8List src = Uint8List(w * h * 4);
      for (int i = 0; i < src.length; i++) {
        src[i] = r.next32() & 0xFF;
      }
      int filled = 0;
      for (int k = 0; k < 6; k++) {
        for (final int compOp in <int>[
          BLCompOp.kSrcOver,
          BLCompOp.kSrcCopy,
          BLCompOp.kPlus
        ]) {
          for (final int alpha in <int>[255, 77]) {
            final Uint8List init = Uint8List(w * h * 4 + 8);
            for (int i = 0; i < init.length; i++) {
              init[i] = r.next32() & 0xFF;
            }
            final Uint8List aligned = Uint8List.fromList(init);
            if (!fill(aligned, 4, w * 4, k, compOp, alpha, src, 0)) continue;
            filled++;
            final Uint8List unaligned = Uint8List(init.length + 1)
              ..setRange(1, init.length + 1, init);
            fill(unaligned, 5, w * 4, k, compOp, alpha, src, 0);
            expect(unaligned.sublist(1), aligned,
                reason: 'workload $k comp op $compOp alpha $alpha');
          }
        }
      }
      expect(filled, greaterThanOrEqualTo(24));
    });

    test('pattern read from the destination itself', () {
      // Upstream fetches each source pixel right before compositing it, so
      // a pattern that is the destination sees the pixels already written.
      for (final (int tx, int ty) in <(int, int)>[(1, 0), (-1, 0), (2, 1)]) {
        final _Rng r = _Rng(6);
        final Uint8List buf = Uint8List(w * h * 4);
        for (int i = 0; i < buf.length; i++) {
          buf[i] = r.next32() & 0xFF;
        }

        // Source pixel of each destination pixel: fill from a copy whose
        // pixels are their own indexes.
        final Uint8List ids = Uint8List(w * h * 4);
        final ByteData idsBd = ByteData.sublistView(ids);
        for (int i = 0; i < w * h; i++) {
          idsBd.setUint32(i * 4, i, Endian.little);
        }
        final Uint8List map = Uint8List(w * h * 4);
        expect(fill(map, 0, w * 4, 2, BLCompOp.kSrcCopy, 255, ids, 0, tx, ty),
            isTrue);
        final ByteData mapBd = ByteData.sublistView(map);

        final Uint8List expected = Uint8List.fromList(buf);
        final ByteData eBd = ByteData.sublistView(expected);
        for (int i = 0; i < w * h; i++) {
          final int from = mapBd.getUint32(i * 4, Endian.little);
          eBd.setUint32(
              i * 4, eBd.getUint32(from * 4, Endian.little), Endian.little);
        }

        fill(buf, 0, w * 4, 2, BLCompOp.kSrcCopy, 255, buf, 0, tx, ty);
        expect(buf, expected, reason: 'tx $tx ty $ty');
      }
    });
  });
}
