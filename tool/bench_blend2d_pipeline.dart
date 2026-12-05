// Throughput of the port's reference pipeline (PipeStaticRuntime) - the
// same workloads as tool/upstream_blend2d/pipeline_bench.cpp:
//
//   dart compile exe tool/bench_blend2d_pipeline.dart -o /tmp/bench_pipe
//   /tmp/bench_pipe [jit|jitcopy|jitnative]
//
// Each line prints the best of 10 rounds (the machine may be busy) and the
// FNV-1a hash of the destination after one fill of the initial image, which
// must match upstream's.
//
// `jit`: the port's JIT pipelines (PipeDynamicRuntime, host CPU) called as
// the rendering context calls them: the pipeline data is marshalled to
// native memory on every call, the pixels, the source and the analytic
// bit/cell buffers are native memory used in place (as images and the
// context's zero buffer); `jitcopy` uses Dart buffers instead, which are
// copied to native memory and back on every call (the path of external
// Dart pixel data);
// `jitnative`: the same pipelines called on native data (marshalled once),
// the pipeline alone (`pipeline_bench jit` measures upstream's).

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/pattern.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart';
import 'package:asmjit/src/blend2d/pipeline/piperuntime.dart';
import 'package:asmjit/src/blend2d/pipeline/reference/fixedpiperuntime.dart';
import 'package:asmjit/src/blend2d/pixelops/interpolation.dart';
import 'package:asmjit/src/blend2d/support/nativememory.dart';

const int w = 512;
const int h = 512;

int _fnv1a(Uint8List p) {
  int hash = 0x811C9DC5;
  for (int i = 0; i < p.length; i++) {
    hash = ((hash ^ p[i]) * 0x01000193) & 0xFFFFFFFF;
  }
  return hash;
}

void main(List<String> args) {
  final String mode = args.isEmpty ? 'ref' : args[0];
  final bool jit = mode != 'ref';
  // Native buffers (as BLImage pixels and the context's zero buffer).
  final bool native = mode != 'jitcopy';
  Uint8List bytes(int n) => native ? NativeMemory.allocBytes(n) : Uint8List(n);
  final Uint8List init = Uint8List(w * h * 4);
  final ByteData ibd = ByteData.sublistView(init);
  final Uint8List src = bytes(64 * 64 * 4);
  final ByteData sbd = ByteData.sublistView(src);
  int s = 1;
  for (int i = 0; i < w * h; i++) {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    ibd.setUint32(i * 4, s, Endian.little);
  }
  for (int i = 0; i < 64 * 64; i++) {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    sbd.setUint32(i * 4, s | 0xFF000000, Endian.little);
  }
  final Uint8List dst = bytes(init.length)..setAll(0, init);
  final Uint32List lut = Uint32List(256);
  interpolatePrgb32(
      lut,
      256,
      <BLGradientStop>[
        BLGradientStop.rgba32(0.0, BLRgba32(0xFF102030)),
        BLGradientStop.rgba32(1.0, BLRgba32(0x80F0A050))
      ],
      2);

  final Uint32List lut64 = Uint32List(256 * 2);
  interpolatePrgb64(
      lut64,
      256,
      <BLGradientStop>[
        BLGradientStop.rgba32(0.0, BLRgba32(0xFF102030)),
        BLGradientStop.rgba32(1.0, BLRgba32(0x80F0A050))
      ],
      2);

  final Uint64List bits =
      native ? NativeMemory.allocUint64(h * 4, slack: 512) : Uint64List(h * 4);
  final Uint32List cells = native
      ? NativeMemory.allocUint32(h * (w + 8), slack: 4096)
      : Uint32List(h * (w + 8));

  final ContextData ctx = ContextData();
  ctx.dst.pixelData = dst;
  ctx.dst.stride = w * 4;
  ctx.dst.size.reset(w, h);
  ctx.dst.format = BLFormat.kPRGB32;

  const List<String> names = <String>[
    'solid-copy',
    'solid-over',
    'solid-over-a128',
    'pattern-aligned',
    'pattern-fxfy-bi',
    'pattern-affine-nn',
    'pattern-affine-bi',
    'linear',
    'radial',
    'conic',
    'linear-dither',
    'analytic-solid'
  ];

  final PipeRuntime rt =
      jit ? PipeDynamicRuntime.global : PipeStaticRuntime.global;

  for (int k = 0; k < names.length; k++) {
    final String name = names[k];
    final FetchData fd = FetchData();
    Signature sig = Signature();
    int compOp = 0; // SrcOver
    int alpha = 255;
    int srcFmt = 0;
    int fillType = FillType.kBoxA;

    if (name.startsWith('solid')) {
      fd.solid.prgb32 = 0x80402010;
      if (name == 'solid-copy') compOp = 1; // SrcCopy
      if (name == 'solid-over-a128') alpha = 128;
    } else if (name.startsWith('pattern')) {
      FetchUtils.initImageSource(fd.pattern, src, 0, 64 * 4, 64, 64);
      srcFmt = BLFormat.kPRGB32;
      if (name == 'pattern-aligned') {
        sig =
            FetchUtils.initPatternAxAy(fd.pattern, BLExtendMode.kRepeat, 3, 5);
      } else if (name == 'pattern-fxfy-bi') {
        sig = FetchUtils.initPatternFxFy(fd.pattern, BLExtendMode.kRepeat,
            BLPatternQuality.kBilinear, 4, 3 * 256 + 77, 5 * 256 + 130);
      } else {
        sig = FetchUtils.initPatternAffine(
            fd.pattern,
            BLExtendMode.kReflect,
            name == 'pattern-affine-nn'
                ? BLPatternQuality.kNearest
                : BLPatternQuality.kBilinear,
            4,
            BLMatrix2D(0.9, 0.3, -0.3, 0.9, 10.0, 20.0));
      }
    } else if (name != 'analytic-solid') {
      final int type = name == 'radial'
          ? 1
          : name == 'conic'
              ? 2
              : 0;
      final List<double> values = switch (type) {
        0 => <double>[10.0, 20.0, 400.0, 300.0, 0.0, 0.0],
        1 => <double>[256.0, 256.0, 200.0, 220.0, 300.0, 0.0],
        _ => <double>[256.0, 256.0, 0.5, 1.0, 0.0, 0.0],
      };
      // Dithering reads a 64-bit LUT.
      final bool dither = name == 'linear-dither';
      sig = FetchUtils.initGradient(
          fd.gradient,
          type,
          BLExtendMode.kPad,
          dither ? BLGradientQuality.kDither : BLGradientQuality.kNearest,
          values,
          dither ? lut64 : lut,
          256,
          BLMatrix2D());
    } else {
      fd.solid.prgb32 = 0x80402010;
      fillType = FillType.kAnalytic;
    }

    sig.addDstFormat(FormatExt.kPRGB32);
    if (jit && srcFmt == 0) srcFmt = BLFormat.kPRGB32;
    sig.addSrcFormat(srcFmt);
    sig.addCompOp(compOp);
    sig.addFillType(fillType);

    final DispatchData dd = DispatchData();
    if (rt.funcs.get!(rt, sig.value, dd, null) != 0) {
      print('$name: NI');
      continue;
    }

    final FillData fill = FillData();
    // Returns the number of fills done.
    int run() {
      if (fillType == FillType.kBoxA) {
        fill.initBoxA8bpc(alpha, 0, 0, w, h);
      } else {
        // A full-width span per row: one cell pair at each end (the
        // compositor clears them, so set them again).
        for (int y = 0; y < h; y++) {
          bits[y * 4] = -1;
          bits[y * 4 + 1] = -1;
          final int row = y * (w + 8);
          cells[row + 3] = 128 << 9;
          cells[row + w - 3] = (-(128 << 9)) & 0xFFFFFFFF;
        }
        fill.initAnalytic(
            alpha, BLFillRule.kNonZero, bits, 0, 4 * 8, cells, 0, (w + 8) * 4);
        fill.box.reset(0, 0, w, h);
      }
      if (mode == 'jitnative') {
        // BoxA fills can be repeated on the native data (analytic fills
        // clear their cells, so they are measured once per marshalling).
        final int n = fillType == FillType.kBoxA ? 16 : 1;
        JitPipelineCall.runRepeated(
            PipeDynamicRuntime.global.fillFunc(sig.value)!,
            ctx,
            fill,
            fd,
            sig.value,
            n);
        return n;
      }
      dd.fillFunc!(ctx, fill, fd);
      return 1;
    }

    dst.setAll(0, init);
    run();
    final int hash = _fnv1a(dst);

    final Stopwatch sw = Stopwatch()..start();
    int iters = 0;
    while (sw.elapsedMicroseconds < 200000) {
      iters += run();
    }
    final int roundIters = iters ~/ 4 + 1;
    double best = 0.0;
    for (int round = 0; round < 10; round++) {
      sw
        ..reset()
        ..start();
      int fills = 0;
      while (fills < roundIters) {
        fills += run();
      }
      final double mpix = fills * w * h / (sw.elapsedMicroseconds / 1e6) / 1e6;
      if (mpix > best) best = mpix;
    }
    final String hex = hash.toRadixString(16).toUpperCase().padLeft(8, '0');
    print('${name.padRight(18)} ${best.toStringAsFixed(1).padLeft(8)} Mpix/s'
        ' (hash $hex)');
  }
}
