// Compares the reference pipeline of the port (PipeStaticRuntime) with
// upstream's: test/data/blend2d_pipeline.txt is the output of
// tool/upstream_blend2d/pipeline_dump.cpp (see its header). Each case is
// regenerated from the same LCG and the whole line (drawn parameters, the
// signature and the hashes of the destination, cells and bits after the
// fill) must be identical.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart';
import 'package:asmjit/src/blend2d/pipeline/piperuntime.dart';
import 'package:asmjit/src/blend2d/pipeline/reference/fixedpiperuntime.dart';
import 'package:asmjit/src/blend2d/pixelops/interpolation.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';

final class Lcg {
  int s;
  Lcg(this.s);
  int next() => s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
  int below(int n) => (next() * n) >>> 32;
  double unit() => (next() >>> 8) / 16777216.0;
  double range(double a, double b) => a + (b - a) * unit();
}

String x32(int v) =>
    (v & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0');

int fnvBytes(Uint8List p, int n) {
  int h = 2166136261;
  for (int i = 0; i < n; i++) {
    h = ((h ^ p[i]) * 16777619) & 0xFFFFFFFF;
  }
  return h;
}

BLMatrix2D genMatrix(Lcg r) {
  final int kind = r.below(5);
  if (kind == 0) {
    final double tx = r.range(-20.0, 20.0);
    final double ty = r.range(-20.0, 20.0);
    return BLMatrix2D(1.0, 0.0, 0.0, 1.0, tx, ty);
  } else if (kind == 1) {
    final double sx = r.range(-3.0, 3.0);
    final double sy = r.range(-3.0, 3.0);
    final double tx = r.range(-20.0, 20.0);
    final double ty = r.range(-20.0, 20.0);
    return BLMatrix2D(sx, 0.0, 0.0, sy, tx, ty);
  } else {
    final List<double> v = <double>[
      for (final (double a, double b) in const <(double, double)>[
        (-2.0, 2.0),
        (-1.5, 1.5),
        (-1.5, 1.5),
        (-2.0, 2.0),
        (-30.0, 30.0),
        (-30.0, 30.0)
      ])
        r.range(a, b)
    ];
    return BLMatrix2D(v[0], v[1], v[2], v[3], v[4], v[5]);
  }
}

const List<int> kFormats = <int>[
  BLFormat.kPRGB32,
  BLFormat.kXRGB32,
  BLFormat.kA8
];

final Uint8List dst = Uint8List(320 * 16 * 4);
final Uint8List src = Uint8List(16 * 16 * 4);
final Uint32List lut = Uint32List(2048);
final Uint64List bits = Uint64List(16 * 8);
final Uint32List cells = Uint32List(16 * 320);

/// Makes the pixels of a [format] image valid: PRGB32 components are at
/// most the alpha, XRGB32 alpha is 0xFF.
void makeValidPixels(Uint8List p, int format, int w, int h, int stride) {
  if (format == BLFormat.kA8) return;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final int i = y * stride + x * 4;
      if (format == BLFormat.kXRGB32) {
        p[i + 3] = 0xFF;
      } else {
        for (int c = 0; c < 3; c++) {
          if (p[i + c] > p[i + 3]) p[i + c] = p[i + 3];
        }
      }
    }
  }
}

/// Runs case [k] with the reference runtime, or with [runtime] (the JIT
/// execution test, test/blend2d/jit/). With [validPixels] the random
/// pixels are made valid for their format after they are drawn
/// (premultiplied PRGB32, opaque XRGB32), as JIT and reference pipelines
/// only agree on valid pixels.
String runCase(int k, {PipeRuntime? runtime, bool validPixels = false}) {
  final Lcg r = Lcg(1000 + k);
  final List<Object> o = <Object>['f'];

  final int dstFmt = kFormats[r.below(3)];
  final int compOp = r.below(2) != 0 ? 0 : 1; // SrcOver : SrcCopy
  final int fillType = 1 + r.below(3);
  // Cases from 3000 (JIT tests only) are wider and their analytic boxes
  // don't start at zero (tool/upstream_blend2d/pipeline_dump.cpp `jit`).
  final bool wide = k >= 3000;
  final int w = 1 + r.below(wide ? 300 : 40);
  final int h = 1 + r.below(10);
  final int dstBpp = dstFmt == BLFormat.kA8 ? 1 : 4;
  final int dstStride = w * dstBpp + r.below(4);
  for (int i = 0; i < dstStride * h; i++) {
    dst[i] = r.next() >>> 24;
  }
  if (validPixels) makeValidPixels(dst, dstFmt, w, h, dstStride);
  o.addAll(<Object>[k, dstFmt, compOp, fillType, w, h, dstStride]);

  final ContextData ctx = ContextData();
  ctx.dst.pixelData = dst;
  ctx.dst.pixelOffset = 0;
  ctx.dst.stride = dstStride;
  ctx.dst.size.reset(w, h);
  ctx.dst.format = dstFmt;
  final int ox = r.below(16);
  final int oy = r.below(16);
  ctx.pixelOrigin.reset(ox, oy);

  final FetchData fetchData = FetchData();
  final int fetchKind = r.below(3);
  int srcFmt = 0;
  Signature sig = Signature();
  o.add(fetchKind);

  if (fetchKind == 0) {
    fetchData.solid.prgb32 = r.next();
    if (validPixels) {
      final Uint8List c = Uint8List(4)
        ..buffer
            .asByteData()
            .setUint32(0, fetchData.solid.prgb32, Endian.little);
      makeValidPixels(c, BLFormat.kPRGB32, 1, 1, 4);
      fetchData.solid.prgb32 =
          c.buffer.asByteData().getUint32(0, Endian.little);
    }
    o.add(x32(fetchData.solid.prgb32));
  } else if (fetchKind == 1) {
    srcFmt = kFormats[r.below(3)];
    final int sbpp = srcFmt == BLFormat.kA8 ? 1 : 4;
    final int sw = 1 + r.below(9);
    final int sh = 1 + r.below(9);
    final int sstride = sw * sbpp + r.below(3);
    for (int i = 0; i < sstride * sh; i++) {
      src[i] = r.next() >>> 24;
    }
    if (validPixels) makeValidPixels(src, srcFmt, sw, sh, sstride);
    final int em = r.below(9);
    final int quality = r.below(2);
    final int sub = r.below(3);
    o.addAll(<Object>[srcFmt, sw, sh, sstride, em, quality, sub]);

    FetchUtils.initImageSource(fetchData.pattern, src, 0, sstride, sw, sh);
    if (sub == 0) {
      final int x = r.below(41) - 20;
      final int y = r.below(41) - 20;
      sig = FetchUtils.initPatternAxAy(fetchData.pattern, em, x, y);
    } else if (sub == 1) {
      final int tx64 = r.below(20000) - 10000;
      final int ty64 = r.below(20000) - 10000;
      sig = FetchUtils.initPatternFxFy(
          fetchData.pattern, em, quality, sbpp, tx64, ty64);
    } else {
      final BLMatrix2D m = genMatrix(r);
      sig =
          FetchUtils.initPatternAffine(fetchData.pattern, em, quality, sbpp, m);
    }
  } else {
    final int type = r.below(2);
    final int em = r.below(3);
    final int quality = r.below(3);
    final int lutSize = r.below(2) != 0 ? 256 : 512;
    final int n = 2 + r.below(3);
    final List<BLGradientStop> stops = <BLGradientStop>[];
    for (int i = 0; i < n; i++) {
      final int hi = r.next();
      final int lo = r.next();
      stops.add(BLGradientStop(i / (n - 1), (hi << 32) | lo));
    }
    final bool dither = quality == BLGradientQuality.kDither;
    if (dither) {
      interpolatePrgb64(lut, lutSize, stops, n);
    } else {
      interpolatePrgb32(lut, lutSize, stops, n);
    }

    final List<double> values;
    if (type == 0) {
      final double a = r.range(-20.0, 60.0);
      final double b = r.range(-20.0, 30.0);
      final double c = r.range(-20.0, 60.0);
      final double e = r.range(-20.0, 30.0);
      values = <double>[a, b, c, e, 0.0, 0.0];
    } else {
      final double cx = r.range(0.0, 40.0);
      final double cy = r.range(0.0, 10.0);
      final double cr = r.range(2.0, 30.0);
      final double d = r.range(0.0, 0.7) * cr;
      final double fr = r.below(2) != 0 ? r.range(0.0, cr * 0.2) : 0.0;
      values = <double>[cx, cy, cx + d * 0.6, cy - d * 0.6, cr, fr];
    }
    final BLMatrix2D m = r.below(2) != 0 ? BLMatrix2D() : genMatrix(r);
    o.addAll(<Object>[type, em, quality, lutSize, n]);
    sig = FetchUtils.initGradient(
        fetchData.gradient, type, em, quality, values, lut, lutSize, m);
  }

  o.add('=');
  o.add(x32(sig.value));
  if (sig.hasPendingFlag) return '${o.join(' ')} pending';

  sig.addDstFormat(dstFmt);
  // The rendering context gives solid and gradient fills a PRGB32 source
  // (the JIT compiler rejects `FormatExt::kNone`); A8 destinations with
  // XRGB32 pattern sources are simplified to a solid fill by the rendering
  // context and are skipped, as pipeline_dump.cpp `jit` does.
  if (runtime != null && srcFmt == 0) srcFmt = BLFormat.kPRGB32;
  if (runtime != null &&
      dstFmt == BLFormat.kA8 &&
      fetchKind == 1 &&
      srcFmt == BLFormat.kXRGB32) {
    return '${o.join(' ')} skip';
  }
  sig.addSrcFormat(srcFmt);
  sig.addCompOp(compOp);
  sig.addFillType(fillType);

  final FillData fillData = FillData();
  final BoxUToMaskData maskData = BoxUToMaskData();
  final int alpha = r.below(2) != 0 ? 255 : r.below(256);
  o.add(alpha);

  bool doFill = true;
  int anaBitWords = 0;
  int anaCells = 0;

  if (fillType == FillType.kBoxA) {
    final int x0 = r.below(w);
    final int x1 = x0 + 1 + r.below(w - x0);
    final int y0 = r.below(h);
    final int y1 = y0 + 1 + r.below(h - y0);
    o.addAll(<Object>[x0, y0, x1, y1]);
    fillData.initBoxA8bpc(alpha, x0, y0, x1, y1);
  } else if (fillType == FillType.kMask) {
    final int x0 = r.below(w * 256);
    final int x1 = x0 + 1 + r.below(w * 256 - x0);
    final int y0 = r.below(h * 256);
    final int y1 = y0 + 1 + r.below(h * 256 - y0);
    o.addAll(<Object>[x0, y0, x1, y1]);
    doFill = fillData.initBoxU8bpc24x8(alpha, x0, y0, x1, y1, maskData);
  } else {
    final int fillRule = r.below(2);
    final int x1 = 1 + r.below(w);
    final int y0 = r.below(h);
    final int y1 = y0 + 1 + r.below(h - y0);
    final int x0 = wide ? r.below(x1) : 0;
    o.addAll(<Object>[fillRule, x1, y0, y1]);
    if (wide) o.add(x0);

    final int requiredWidth = (w + 1 + 4 + 3) & ~3;
    final int bitWords = ((requiredWidth ~/ 4) + 63) >> 6;
    anaBitWords = bitWords * h;
    anaCells = requiredWidth * h;
    bits.fillRange(0, bits.length, 0);
    cells.fillRange(0, cells.length, 0);
    for (int y = y0; y < y1; y++) {
      for (int g = x0 ~/ 4; g <= x1 ~/ 4; g++) {
        if (r.below(2) != 0) {
          bits[y * bitWords + g ~/ 64] |= 1 << (g % 64);
          for (int c = 0; c < 4; c++) {
            cells[y * requiredWidth + g * 4 + c] = r.below(2 * 131072) - 131072;
          }
        }
      }
    }
    fillData.initAnalytic(
        alpha, fillRule, bits, 0, bitWords * 8, cells, 0, requiredWidth * 4);
    fillData.box.reset(x0, y0, x1, y1);
  }

  final DispatchData dd = DispatchData();
  final PipeRuntime rt = runtime ?? PipeStaticRuntime.global;
  final int res = rt.funcs.get!(rt, sig.value, dd, null);
  if (res != 0) {
    o.add('NI');
  } else {
    if (doFill) dd.fillFunc!(ctx, fillData, fetchData);
    o.add(x32(fnvBytes(dst, dstStride * h)));
    if (fillType == FillType.kAnalytic) {
      o.add(x32(fnvBytes(bits.buffer.asUint8List(), anaBitWords * 8)));
      o.add(x32(fnvBytes(cells.buffer.asUint8List(), anaCells * 4)));
    }
  }
  return o.join(' ');
}

void main() {
  final List<String> lines = readData('blend2d_pipeline.txt');

  test('reference pipeline: ${lines.length} fills match upstream', () {
    int failures = 0;
    for (int k = 0; k < lines.length; k++) {
      String actual;
      try {
        actual = runCase(k);
      } catch (e) {
        actual = 'exception $e';
      }
      if (actual != lines[k]) {
        if (failures++ < 5) {
          printOnFailure('expected: ${lines[k]}\nactual:   $actual');
        }
      }
    }
    expect(failures, 0);
  });
}
