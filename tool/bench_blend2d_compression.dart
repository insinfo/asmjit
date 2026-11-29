// Throughput of the Dart port of blend2d/compression (DEFLATE encoder and
// decoder per level, ADLER32, CRC32) on the inputs of `compression_dump
// bench` (tool/upstream_blend2d_compression/compression_dump.cpp), to compare
// with upstream on the same machine. Run from the repository root:
//
//   dart run tool/bench_blend2d_compression.dart
//
// (or compiled: dart compile exe tool/bench_blend2d_compression.dart).

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/compression/bytearray.dart';
import 'package:asmjit/src/blend2d/compression/checksum.dart';
import 'package:asmjit/src/blend2d/compression/deflatedecoder.dart';
import 'package:asmjit/src/blend2d/compression/deflatedefs.dart';
import 'package:asmjit/src/blend2d/compression/deflateencoder.dart';

import '../test/blend2d/compression_corpus.dart';

double _seconds(void Function() f) {
  final sw = Stopwatch()..start();
  f();
  return sw.elapsedMicroseconds / 1e6;
}

void main() {
  const inputs = <(String, int, int)>[
    ('text', 4000000, 1),
    ('mixed', 4000000, 2),
    ('rep', 4000000, 3),
  ];
  for (final (kind, n, seed) in inputs) {
    final input = gen(kind, n, seed);
    for (final level in [0, 1, 4, 6, 8, 12]) {
      late Uint8List enc;
      var bestEnc = 1e9;
      for (var rep = 0; rep < 3; rep++) {
        final t = _seconds(() {
          final encoder = Encoder()..init(FormatType.kRaw, level);
          final dst = ByteArray();
          encoder.compress(dst, BLModifyOp.kAppendGrow, input);
          enc = dst.toBytes();
        });
        if (t < bestEnc) bestEnc = t;
      }
      var bestDec = 1e9;
      for (var rep = 0; rep < 5; rep++) {
        final out = ByteArray();
        final decoder = Decoder()..init(FormatType.kRaw);
        final t = _seconds(() => decoder.decode(out, enc));
        if (t < bestDec) bestDec = t;
        if (out.size != n) throw StateError('decode failed');
      }
      print('${kind.padRight(6)} level=${level.toString().padLeft(2)} '
          'ratio=${(enc.length / n).toStringAsFixed(3)} '
          'encode=${(n / bestEnc / 1e6).toStringAsFixed(1).padLeft(8)} MB/s '
          'decode=${(n / bestDec / 1e6).toStringAsFixed(1).padLeft(8)} MB/s');
    }
  }

  final buf = gen('rnd', 16 * 1024 * 1024, 1);
  var a = 0;
  var c = 0;
  var ta = 1e9;
  var tc = 1e9;
  for (var rep = 0; rep < 3; rep++) {
    final t0 = _seconds(() => a = adler32(buf));
    final t1 = _seconds(() => c = crc32(buf));
    if (t0 < ta) ta = t0;
    if (t1 < tc) tc = t1;
  }
  print('adler32=${a.toRadixString(16).padLeft(8, '0')} '
      '${(buf.length / ta / 1e6).toStringAsFixed(1).padLeft(8)} MB/s '
      'crc32=${c.toRadixString(16).padLeft(8, '0')} '
      '${(buf.length / tc / 1e6).toStringAsFixed(1).padLeft(8)} MB/s');
}
