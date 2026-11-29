// Throughput of the port's reference pipeline (PipeStaticRuntime) - the
// same workloads as tool/upstream_blend2d/pipeline_bench.cpp:
//
//   dart compile exe tool/bench_blend2d_pipeline.dart -o /tmp/bench_pipe
//   /tmp/bench_pipe

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/pattern.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart';
import 'package:asmjit/src/blend2d/pipeline/reference/fixedpiperuntime.dart';
import 'package:asmjit/src/blend2d/pixelops/interpolation.dart';

const int w = 512;
const int h = 512;

void main() {
  final Uint8List dst = Uint8List(w * h * 4);
  final ByteData dbd = ByteData.sublistView(dst);
  final Uint8List src = Uint8List(64 * 64 * 4);
  final ByteData sbd = ByteData.sublistView(src);
  int s = 1;
  for (int i = 0; i < w * h; i++) {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    dbd.setUint32(i * 4, s, Endian.little);
  }
  for (int i = 0; i < 64 * 64; i++) {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    sbd.setUint32(i * 4, s | 0xFF000000, Endian.little);
  }
  final Uint32List lut = Uint32List(256);
  interpolatePrgb32(
      lut,
      256,
      <BLGradientStop>[
        BLGradientStop.rgba32(0.0, BLRgba32(0xFF102030)),
        BLGradientStop.rgba32(1.0, BLRgba32(0x80F0A050))
      ],
      2);

  final Uint64List bits = Uint64List(h * 4);
  final Uint32List cells = Uint32List(h * (w + 8));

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
    'pattern-affine-bi',
    'linear',
    'radial',
    'analytic-solid'
  ];

  final PipeStaticRuntime rt = PipeStaticRuntime.global;

  for (int k = 0; k < names.length; k++) {
    final FetchData fd = FetchData();
    Signature sig = Signature();
    int compOp = 0; // SrcOver
    int alpha = 255;
    int srcFmt = 0;
    int fillType = FillType.kBoxA;

    if (k <= 2) {
      fd.solid.prgb32 = 0x80402010;
      if (k == 0) compOp = 1; // SrcCopy
      if (k == 2) alpha = 128;
    } else if (k <= 4) {
      FetchUtils.initImageSource(fd.pattern, src, 0, 64 * 4, 64, 64);
      srcFmt = BLFormat.kPRGB32;
      if (k == 3) {
        sig =
            FetchUtils.initPatternAxAy(fd.pattern, BLExtendMode.kRepeat, 3, 5);
      } else {
        sig = FetchUtils.initPatternAffine(
            fd.pattern,
            BLExtendMode.kReflect,
            BLPatternQuality.kBilinear,
            4,
            BLMatrix2D(0.9, 0.3, -0.3, 0.9, 10.0, 20.0));
      }
    } else if (k <= 6) {
      final List<double> values = k == 5
          ? <double>[10.0, 20.0, 400.0, 300.0, 0.0, 0.0]
          : <double>[256.0, 256.0, 200.0, 220.0, 300.0, 0.0];
      sig = FetchUtils.initGradient(fd.gradient, k - 5, BLExtendMode.kPad,
          BLGradientQuality.kNearest, values, lut, 256, BLMatrix2D());
    } else {
      fd.solid.prgb32 = 0x80402010;
      fillType = FillType.kAnalytic;
    }

    sig.addDstFormat(FormatExt.kPRGB32);
    sig.addSrcFormat(srcFmt);
    sig.addCompOp(compOp);
    sig.addFillType(fillType);

    final DispatchData dd = DispatchData();
    if (rt.funcs.get!(rt, sig.value, dd, null) != 0) {
      print('${names[k]}: NI');
      continue;
    }

    final FillData fill = FillData();
    int iters = 0;
    final Stopwatch sw = Stopwatch()..start();
    while (sw.elapsedMicroseconds < 500000) {
      if (fillType == FillType.kBoxA) {
        fill.initBoxA8bpc(alpha, 0, 0, w, h);
      } else {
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
      dd.fillFunc!(ctx, fill, fd);
      iters++;
    }
    final double mpix = iters * w * h / (sw.elapsedMicroseconds / 1e6) / 1e6;
    print(
        '${names[k].padRight(18)} ${mpix.toStringAsFixed(1).padLeft(8)} Mpix/s');
  }
}
