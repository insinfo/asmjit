// Throughput of the native band phase (doc/design_multithread.md, phases
// 3 and 4) on the workloads of tool/bench_blend2d_context.dart (render
// calls per second into a 512x512 PRGB32 image, JIT pipelines):
//
//   sync     the synchronous context (Dart rasterizer, JIT pipelines)
//   nsync    the synchronous context with the native analytic fill
//            (NativeBandConfig.syncAnalyticFill: generated rasterizer and
//            band loop, commands still executed one by one)
//   bands1   commands recorded into native batches (10240 commands per
//            batch, as upstream) and processed by the native band phase on
//            the calling thread
//   bandsN   the same with N workers (the calling thread plus N - 1 native
//            threads; band b on worker b mod N)
//
// The context is created with `thread_count = N` for bandsN (upstream's
// band height for N threads); the batches are flushed before end().
// Each number is the best of 3 runs after a warm-up run.
//
//   dart compile exe tool/bench_blend2d_native_bands.dart -o /tmp/bench_nb
//   /tmp/bench_nb [modes...]   (from the repository root; default: all)

import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';
import 'package:asmjit/src/blend2d/raster/native/nativebands.dart';
import 'package:asmjit/src/blend2d/raster/native/nativesync.dart';
import 'package:asmjit/src/blend2d/raster/rastercontext.dart';

final class _Lcg {
  int s;
  _Lcg(this.s);
  int next() {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    return s;
  }

  double unit() => (next() >>> 8) / 16777216.0;
}

const int w = 512;
const int h = 512;

const List<String> kShapeNames = <String>[
  'FillRectA', 'FillRectU', 'FillRectRot', 'FillRoundRect', 'FillTriangle', //
  'FillPolygon', 'FillCircle', 'StrokeRect', 'StrokeCircle', 'FillText',
  'BlitA', 'BlitU', 'BlitScaled',
];

const List<String> kStyleNames = <String>[
  'solid',
  'linear',
  'radial',
  'pattern'
];

const List<String> kAllModes = <String>[
  'sync',
  'nsync',
  'bands1',
  'bands2',
  'bands4',
  'bands8'
];

late final BLFont font;
late final BLImage sprite;
final Uint8List text = Uint8List.fromList('Hello World!'.codeUnits);

/// Runs one workload in [mode]; returns render calls per second.
double run(String mode, int style, int shape, BLImage img) {
  final int threads =
      mode.startsWith('bands') ? int.parse(mode.substring(5)) : 0;
  final BLContext ctx = BLContext.forImage(
      img, BLContextCreateInfo(threadCount: threads > 1 ? threads : 0));
  NativeBandConfig.syncAnalyticFill = mode == 'nsync';
  NativeBandRenderer? bands;
  if (threads > 0) {
    bands = NativeBandRenderer.attach(ctx.d.impl! as BLRasterContextImpl,
        threadCount: threads);
    if (bands == null) throw StateError('no native band support');
  }

  ctx.clearAll();
  ctx.setStrokeWidth(2.0);

  final BLGradient lin =
      BLGradient.linear(BLLinearGradientValues(0, 0, w * 1.0, h * 1.0));
  lin.addStopRgba32(0.0, BLRgba32(0xFF0000FF));
  lin.addStopRgba32(0.5, BLRgba32(0x80FF0000));
  lin.addStopRgba32(1.0, BLRgba32(0xFF00FF00));
  final BLGradient rad = BLGradient.radial(
      BLRadialGradientValues(w / 2, h / 2, w / 3, h / 3, w / 2));
  rad.addStopRgba32(0.0, BLRgba32(0xFFFFFFFF));
  rad.addStopRgba32(1.0, BLRgba32(0x80000000));
  final BLPattern pat =
      BLPattern.withImage(sprite, extendMode: BLExtendMode.kRepeat);

  if (style == 1) {
    ctx.setFillStyle(lin);
    ctx.setStrokeStyle(lin);
  }
  if (style == 2) {
    ctx.setFillStyle(rad);
    ctx.setStrokeStyle(rad);
  }
  if (style == 3) {
    ctx.setFillStyle(pat);
    ctx.setStrokeStyle(pat);
  }

  const double size = 32.0;
  const int kCount = 20000;
  final int count = shape == 9 ? kCount ~/ 10 : kCount;
  final _Lcg r = _Lcg(1234);
  final List<BLPoint> poly = List<BLPoint>.generate(8, (_) => BLPoint());
  final Stopwatch sw = Stopwatch()..start();
  for (int i = 0; i < count; i++) {
    final double x = r.unit() * (w - size);
    final double y = r.unit() * (h - size);
    if (style == 0) {
      final BLRgba32 c = BLRgba32(r.next() | 0x80000000);
      ctx.setFillStyle(c);
      ctx.setStrokeStyle(c);
    }
    switch (shape) {
      case 0:
        ctx.fillRect(BLRectI(x.toInt(), y.toInt(), size.toInt(), size.toInt()));
      case 1:
        ctx.fillRect(BLRect(x, y, size, size));
      case 2:
        ctx.save();
        ctx.rotate(0.3, x + size / 2, y + size / 2);
        ctx.fillRect(BLRect(x, y, size, size));
        ctx.restore();
      case 3:
        ctx.fillRoundRect(BLRoundRect(x, y, size, size, 6.0, 6.0));
      case 4:
        ctx.fillTriangle(
            BLTriangle(x, y + size, x + size / 2, y, x + size, y + size));
      case 5:
        for (int k = 0; k < 8; k++) {
          poly[k] = BLPoint(x + r.unit() * size, y + r.unit() * size);
        }
        ctx.fillPolygon(poly);
      case 6:
        ctx.fillCircle(BLCircle(x + size / 2, y + size / 2, size / 2));
      case 7:
        ctx.strokeRect(BLRect(x, y, size, size));
      case 8:
        ctx.strokeCircle(BLCircle(x + size / 2, y + size / 2, size / 2));
      case 9:
        ctx.fillUtf8Text(BLPoint(x, y + size), font,
            BLContextTextView(text, 0, text.length));
      case 10:
        ctx.blitImage(BLPointI(x.toInt(), y.toInt()), sprite);
      case 11:
        ctx.blitImage(BLPoint(x, y), sprite);
      case 12:
        ctx.blitScaledImage(BLRect(x, y, size * 1.5, size * 1.5), sprite);
    }
  }
  bands?.flush();
  final double t = sw.elapsedMicroseconds / 1e6;
  bands?.detach();
  ctx.end();
  NativeBandConfig.syncAnalyticFill = false;
  return count / t;
}

/// FNV-1a of the pixels (to check that all modes render the same).
int hashImage(BLImage img) {
  final BLImageData d = BLImageData();
  img.getData(d);
  int hsh = 0xcbf29ce484222325;
  final Uint8List px = d.pixelData!;
  for (int y = 0; y < d.size.h; y++) {
    final int row = d.pixelOffset + y * d.stride;
    for (int x = 0; x < d.size.w * 4; x++) {
      hsh = (hsh ^ px[row + x]) * 0x100000001b3;
    }
  }
  return hsh;
}

void main(List<String> args) {
  final List<String> modes = args.isEmpty ? kAllModes : args;
  final BLFontFace face = BLFontFace();
  if (face.createFromFile('test/data/fonts/ABeeZee-Regular.ttf') !=
      BLResultCode.kSuccess) {
    throw StateError('run from the repository root');
  }
  font = BLFont();
  font.createFromFace(face, 20.0);

  sprite = BLImage.withSize(32, 32, BLFormat.kPRGB32);
  {
    final BLImageData d = BLImageData();
    sprite.makeMutable(d);
    final ByteData bd = ByteData.sublistView(d.pixelData!);
    final _Lcg r = _Lcg(7);
    for (int y = 0; y < 32; y++) {
      for (int x = 0; x < 32; x++) {
        bd.setUint32(d.pixelOffset + y * d.stride + x * 4,
            r.next() | 0xFF000000, Endian.little);
      }
    }
  }

  final BLImage img = BLImage.withSize(w, h, BLFormat.kPRGB32);
  print('${'workload'.padRight(22)}'
      '${modes.map((String m) => m.padLeft(11)).join()}  (ops/s)');
  for (int style = 0; style < kStyleNames.length; style++) {
    for (int shape = 0; shape < kShapeNames.length; shape++) {
      if (shape >= 10 && style != 0) continue;
      final StringBuffer line = StringBuffer(
          '${kShapeNames[shape].padRight(14)}${kStyleNames[style].padRight(8)}');
      final Set<int> hashes = <int>{};
      // Warm-up (compiles the pipelines), then the best of 3 runs.
      run('sync', style, shape, img);
      for (final String mode in modes) {
        double best = 0;
        for (int k = 0; k < 3; k++) {
          final double ops = run(mode, style, shape, img);
          if (ops > best) best = ops;
        }
        hashes.add(hashImage(img));
        line.write(best.toStringAsFixed(0).padLeft(11));
      }
      if (hashes.length > 1) line.write('  (images differ)');
      print(line);
    }
  }
}
