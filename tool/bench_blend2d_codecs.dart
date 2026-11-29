// Decode throughput of the Blend2D image codecs port (lib/src/blend2d/codec).
//
//   dart compile exe tool/bench_blend2d_codecs.dart -o /tmp/bench_codecs
//   /tmp/bench_codecs [<image-file>...]
//
// Without arguments it decodes test/data/blend2d_codec/jpeg_leaves.jpg (the
// 512x512 progressive JPEG of upstream's blend2d-testing resources). Compare
// with upstream: `<build-dir>/codec_jpeg_dump bench <file> <iterations>`
// (tool/upstream_blend2d/codec_jpeg_dump.cpp).

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';

void _benchDecode(String path) {
  final Uint8List data = File(path).readAsBytesSync();
  final BLImage img = BLImage();

  // Warm up (JIT, caches) and pick an iteration count of ~1 second.
  final Stopwatch sw = Stopwatch()..start();
  int warmup = 0;
  while (sw.elapsedMilliseconds < 300) {
    final int r = img.readFromData(data);
    if (r != BLResultCode.kSuccess) {
      stderr.writeln('$path: decode failed: 0x${r.toRadixString(16)}');
      exit(1);
    }
    warmup++;
  }
  final int iterations = warmup * 3 + 1;

  sw
    ..reset()
    ..start();
  for (int i = 0; i < iterations; i++) {
    img.readFromData(data);
  }
  sw.stop();

  final double ms = sw.elapsedMicroseconds / 1000.0 / iterations;
  final double mpix = img.width * img.height / (ms * 1000.0);
  stdout.writeln('$path: ${img.width}x${img.height} '
      '${ms.toStringAsFixed(3)} ms/image ${mpix.toStringAsFixed(1)} MPix/s');
}

void main(List<String> args) {
  final List<String> files = args.isNotEmpty
      ? args
      : <String>['test/data/blend2d_codec/jpeg_leaves.jpg'];
  for (final String f in files) {
    _benchDecode(f);
  }
}
