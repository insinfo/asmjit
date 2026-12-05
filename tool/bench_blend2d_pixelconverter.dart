// Throughput of the port's BLPixelConverter (lib/src/blend2d/core/
// pixelconverter.dart) on the pairs of `pixels_dump bench`
// (tool/upstream_blend2d/pixels_dump.cpp): same sizes and inputs, so the
// printed hashes must match upstream's. Run from the repository root:
//
//   dart compile exe tool/bench_blend2d_pixelconverter.dart -o /tmp/bench_pc
//   /tmp/bench_pc

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/pixelconverter.dart';
import 'package:asmjit/src/blend2d/core/result.dart';

/// The LCG of pixels_dump.cpp.
final class _Lcg {
  int s;
  _Lcg(this.s);

  int next() => s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
  int byte() => next() >>> 24;
}

int _fnv1a(Uint8List p) {
  int h = 0x811C9DC5;
  for (int i = 0; i < p.length; i++) {
    h = ((h ^ p[i]) * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

BLFormatInfo _fmt(int depth, int flags, int rs, int gs, int bs, int as, int rsh,
    int gsh, int bsh, int ash) {
  final BLFormatInfo f = BLFormatInfo(depth, flags);
  f.setSizes(rs, gs, bs, as);
  f.setShifts(rsh, gsh, bsh, ash);
  return f;
}

int _bpl(BLFormatInfo fi, int w) => (w * fi.depth + 7) ~/ 8;

void _benchPair(String name, BLFormatInfo di, BLFormatInfo si) {
  const int w = 1024, h = 256;
  final int srcStride = _bpl(si, w);
  final int dstStride = _bpl(di, w);
  final Uint8List src = Uint8List(srcStride * h);
  final Uint8List dst = Uint8List(dstStride * h);
  final _Lcg r = _Lcg(0x2468);
  for (int i = 0; i < src.length; i++) {
    src[i] = r.byte();
  }

  final BLPixelConverter cvt = BLPixelConverter();
  if (cvt.create(di, si) != BLResultCode.kSuccess) {
    print('${name.padRight(20)} create failed');
    return;
  }
  // Warm up, then report the best of 10 rounds of ~50 ms (the machine may
  // be busy).
  final Stopwatch sw = Stopwatch()..start();
  int n = 0;
  while (sw.elapsedMicroseconds < 100000) {
    cvt.convertRect(dst, 0, dstStride, src, 0, srcStride, w, h);
    n++;
  }
  final int iterations = n ~/ 2 + 1;
  double t = double.infinity;
  for (int round = 0; round < 10; round++) {
    sw
      ..reset()
      ..start();
    for (int i = 0; i < iterations; i++) {
      cvt.convertRect(dst, 0, dstStride, src, 0, srcStride, w, h);
    }
    final double rt = sw.elapsedMicroseconds / 1e6 / iterations;
    if (rt < t) t = rt;
  }
  final String mpix = (w * h / t / 1e6).toStringAsFixed(1).padLeft(8);
  final String hash =
      _fnv1a(dst).toRadixString(16).toUpperCase().padLeft(8, '0');
  print('${name.padRight(20)} $mpix MPix/s (hash $hash)');
}

void main() {
  const int kRGB = BLFormatFlags.kRGB;
  const int kRGBA = BLFormatFlags.kRGBA;
  const int kP = BLFormatFlags.kPremultiplied;
  const int kBS = BLFormatFlags.kByteSwap;

  final BLFormatInfo prgb32 = blFormatInfo[BLFormat.kPRGB32].clone();
  final BLFormatInfo xrgb32 = blFormatInfo[BLFormat.kXRGB32].clone();
  final BLFormatInfo a8 = blFormatInfo[BLFormat.kA8].clone();
  final BLFormatInfo argb32 = prgb32.clone()..clearFlags(kP);

  final BLFormatInfo bgr24 = _fmt(24, kRGB, 8, 8, 8, 0, 16, 8, 0, 0);
  final BLFormatInfo rgb24 = _fmt(24, kRGB | kBS, 8, 8, 8, 0, 16, 8, 0, 0);
  final BLFormatInfo rgb565 = _fmt(16, kRGB, 5, 6, 5, 0, 11, 5, 0, 0);
  final BLFormatInfo argb4444 = _fmt(16, kRGBA, 4, 4, 4, 4, 8, 4, 0, 12);
  final BLFormatInfo abgr32 = _fmt(32, kRGBA, 8, 8, 8, 8, 0, 8, 16, 24);
  final BLFormatInfo abgr32p = _fmt(32, kRGBA | kP, 8, 8, 8, 8, 0, 8, 16, 24);

  // Palette 0 of pixels_dump.cpp.
  final Uint32List palette = Uint32List(256);
  final _Lcg r0 = _Lcg(0x1234);
  for (int i = 0; i < 256; i++) {
    palette[i] = r0.next();
  }
  final BLFormatInfo idx8 = BLFormatInfo.indexed(8, kRGBA, palette);
  final BLFormatInfo idx4 = BLFormatInfo.indexed(4, kRGBA, palette);

  _benchPair('xrgb32<-bgr24', xrgb32, bgr24);
  _benchPair('xrgb32<-rgb24', xrgb32, rgb24);
  _benchPair('xrgb32<-rgb565', xrgb32, rgb565);
  _benchPair('prgb32<-argb4444', prgb32, argb4444);
  _benchPair('prgb32<-abgr32', prgb32, abgr32);
  _benchPair('prgb32<-abgr32p', prgb32, abgr32p);
  _benchPair('bgr24<-xrgb32', bgr24, xrgb32);
  _benchPair('rgb565<-xrgb32', rgb565, xrgb32);
  _benchPair('abgr32<-prgb32', abgr32, prgb32);
  _benchPair('abgr32p<-prgb32', abgr32p, prgb32);
  _benchPair('prgb32<-argb32', prgb32, argb32);
  _benchPair('argb32<-prgb32', argb32, prgb32);
  _benchPair('xrgb32<-prgb32', xrgb32, prgb32);
  _benchPair('prgb32<-prgb32', prgb32, prgb32);
  _benchPair('prgb32<-a8', prgb32, a8);
  _benchPair('a8<-prgb32', a8, prgb32);
  _benchPair('prgb32<-idx8', prgb32, idx8);
  _benchPair('prgb32<-idx4', prgb32, idx4);
}
