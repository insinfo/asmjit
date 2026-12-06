// Throughput of the port's rendering context (BLContext, synchronous raster
// context with the reference pipeline) - the same workloads as
// tool/upstream_blend2d/context_bench.cpp (render calls per second into a
// 512x512 PRGB32 image):
//
//   dart compile exe tool/bench_blend2d_context.dart -o /tmp/bench_ctx
//   /tmp/bench_ctx [jit] [threads=N] [backend=isolates|native|hybrid]
//       [pipelined] [size=S] [only=Shape,...] [styles=solid,...]
//   (from the repository root)
//
// `jit`: the context uses the JIT pipelines (the default of `BLContext`)
// instead of the reference pipeline (`kDisableJit`). `threads=N`:
// `BLContextCreateInfo.threadCount` (asynchronous rendering; the worker
// isolates are warmed up first), `backend`: its
// `BLContextThreadingBackend` (default: auto; `native` is mode B variant
// B1, `hybrid` variant B2), `pipelined`: `pipelinedBatches` (variant B3).
// `size=S`: the size of the shapes (32 by default). `only` / `styles`
// restrict the workloads. context_bench.cpp takes the same arguments
// (except `backend` and `pipelined`).

import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';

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

Future<void> main(List<String> args) async {
  final bool jit = args.contains('jit');
  int threads = 0;
  int backend = BLContextThreadingBackend.kAuto;
  double size = 32.0;
  final bool pipelined = args.contains('pipelined');
  Set<String>? only;
  Set<String>? styles;
  for (final String a in args) {
    if (a.startsWith('only=')) only = a.substring(5).split(',').toSet();
    if (a.startsWith('styles=')) styles = a.substring(7).split(',').toSet();
    if (a.startsWith('threads=')) threads = int.parse(a.substring(8));
    if (a.startsWith('size=')) size = double.parse(a.substring(5));
    if (a == 'backend=isolates') backend = BLContextThreadingBackend.kIsolates;
    if (a == 'backend=native') {
      backend = BLContextThreadingBackend.kNativeThreads;
    }
    if (a == 'backend=hybrid') backend = BLContextThreadingBackend.kHybrid;
  }
  if (threads > 1) await BLContext.warmUpThreads(threads);
  final BLFontFace face = BLFontFace();
  if (face.createFromFile('test/data/fonts/ABeeZee-Regular.ttf') !=
      BLResultCode.kSuccess) {
    throw StateError('run from the repository root');
  }
  final BLFont font = BLFont();
  font.createFromFace(face, 20.0);

  final BLImage sprite = BLImage.withSize(32, 32, BLFormat.kPRGB32);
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
  final BLContextCreateInfo cci = BLContextCreateInfo(
      flags: jit ? 0 : BLContextCreateFlags.kDisableJit,
      threadCount: threads,
      threadingBackend: backend,
      pipelinedBatches: pipelined);

  const int kCount = 20000;
  final Uint8List text = Uint8List.fromList('Hello World!'.codeUnits);

  for (int style = 0; style < kStyleNames.length; style++) {
    for (int shape = 0; shape < kShapeNames.length; shape++) {
      final bool blit = shape >= 10;
      if (blit && style != 0) continue;
      if (only != null && !only.contains(kShapeNames[shape])) continue;
      if (styles != null && !styles.contains(kStyleNames[style])) continue;

      final BLContext ctx = BLContext.forImage(img, cci);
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
            ctx.fillRect(
                BLRectI(x.toInt(), y.toInt(), size.toInt(), size.toInt()));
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
      ctx.end();
      final double t = sw.elapsedMicroseconds / 1e6;
      print(
          '${kShapeNames[shape].padRight(14)} ${kStyleNames[style].padRight(8)} '
          '${(count / t).toStringAsFixed(0).padLeft(10)} ops/s');
    }
  }
}
