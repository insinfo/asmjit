// Compares the Dart port of blend2d/compression with upstream Blend2D: the
// checksums, the DEFLATE/ZLIB encoder output of every compression level
// (byte-identical) and the decoder results of intact, chunked, truncated and
// corrupted streams, recorded by
// tool/upstream_blend2d_compression/compression_dump.cpp in
// test/data/blend2d_compression_*.txt.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/compression/bytearray.dart';
import 'package:asmjit/src/blend2d/compression/checksum.dart';
import 'package:asmjit/src/blend2d/compression/deflatedecoder.dart';
import 'package:asmjit/src/blend2d/compression/deflatedefs.dart';
import 'package:asmjit/src/blend2d/compression/deflateencoder.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:test/test.dart';

import 'compression_corpus.dart';

int _format(String name) => name == 'zlib' ? FormatType.kZlib : FormatType.kRaw;

Uint8List _encode(Uint8List input, int format, int level, [List<int>? result]) {
  final encoder = Encoder()..init(format, level);
  final dst = ByteArray();
  final r = encoder.compress(dst, BLModifyOp.kAppendGrow, input);
  result?.add(r);
  return dst.toBytes();
}

/// `decode_with()` of compression_dump.cpp: decodes [data] in chunks of
/// [chunkSize] (0 = whole); [neverReallocCapacity] reserves the output and
/// sets `kNeverReallocOutputBuffer`.
String _decode(Uint8List data, int format, int chunkSize,
    [int? neverReallocCapacity]) {
  final decoder = Decoder();
  final output = ByteArray();
  int r;
  if (neverReallocCapacity != null) {
    output.reserve(neverReallocCapacity);
    decoder.init(format, DecoderOptions.kNeverReallocOutputBuffer);
  } else {
    decoder.init(format);
  }

  if (chunkSize == 0) {
    r = decoder.decode(output, data);
  } else {
    var i = 0;
    for (;;) {
      final n = data.length - i < chunkSize ? data.length - i : chunkSize;
      r = decoder.decode(output, data, i, n);
      if (r != BLResultCode.kErrorDataTruncated) break;
      i += n;
      if (i >= data.length) break;
    }
  }
  return '${r.toRadixString(16)} ${output.size} '
      '${fnv32(output.data, 0, output.size).toRadixString(16).padLeft(8, '0')}';
}

void main() {
  group('upstream checksums', () {
    final lines = readDataLines('blend2d_compression_checksum.txt');
    final bufs = <Uint8List>[
      gen('rnd', 70000, 1),
      Uint8List(70000)..fillRange(0, 70000, 0xFF),
      gen('seq', 70000, 0),
    ];

    test('${lines.length} buffers', () {
      for (final line in lines) {
        final f = line.split(' ');
        final buf = bufs[int.parse(f[1])];
        final offset = int.parse(f[2]);
        final size = int.parse(f[3]);
        final a = adler32(buf, offset, size);
        final c = crc32(buf, offset, size);
        expect(
            '${a.toRadixString(16).padLeft(8, '0')} '
                '${c.toRadixString(16).padLeft(8, '0')}',
            '${f[4]} ${f[5]}',
            reason: line);
        expect(adler32UpdateRef(kAdler32Initial, buf, offset, size), a);
        expect(
            crc32Finalize(crc32UpdateRef(kCrc32Initial, buf, offset, size)), c);
      }
    });
  });

  group('upstream encoder', () {
    final lines = readDataLines('blend2d_compression_encoder.txt');

    for (final line in lines) {
      final f = line.split(' ');
      if (f[0] == 'Z') {
        test('compress() of an empty input', () {
          final r = <int>[];
          final out = _encode(Uint8List(0), FormatType.kRaw, 6, r);
          expect('${r[0].toRadixString(16)} ${out.length}', '${f[1]} ${f[2]}');
        });
        continue;
      }

      final kind = f[1];
      final n = int.parse(f[2]);
      final seed = int.parse(f[3]);
      final format = _format(f[4]);
      test('$kind n=$n seed=$seed ${f[4]}', () {
        final input = gen(kind, n, seed);
        for (final entry in f.skip(5)) {
          final e = entry.split(':');
          final level = int.parse(e[0]);
          final r = <int>[];
          final out = _encode(input, format, level, r);
          final actual = StringBuffer('$level:${r[0].toRadixString(16)}:'
              '${out.length}:${fnv32(out).toRadixString(16).padLeft(8, '0')}');
          if (out.length <= 24) actual.write(':${hex(out)}');
          expect(actual.toString(), entry, reason: 'level $level');
        }
      });
    }
  });

  group('upstream decoder', () {
    final lines = readDataLines('blend2d_compression_decoder.txt');
    final streams = <int, Uint8List>{};
    final formats = <int, int>{};
    final inputs = <int, Uint8List>{};
    final cases = <int, List<String>>{};
    final garbage = <String>[];

    for (final line in lines) {
      final f = line.split(' ');
      if (f[0] == 'S') {
        final si = int.parse(f[1]);
        cases[si] = [line];
      } else if (f[0] == 'D') {
        cases[int.parse(f[1])]!.add(line);
      } else {
        garbage.add(line);
      }
    }

    for (final si in cases.keys) {
      final s = cases[si]![0].split(' ');
      test(
          'stream $si (${s.sublist(2, 7).join(' ')}): '
          '${cases[si]!.length - 1} decodes', () {
        final input = gen(s[2], int.parse(s[3]), int.parse(s[4]));
        final format = _format(s[6]);
        final stream = _encode(input, format, int.parse(s[5]));
        expect(
            '${stream.length} ${fnv32(stream).toRadixString(16).padLeft(8, '0')}',
            '${s[7]} ${s[8]}',
            reason: 'encoded stream');
        streams[si] = stream;
        formats[si] = format;
        inputs[si] = input;

        for (final line in cases[si]!.skip(1)) {
          final f = line.split(' ');
          final expected = f
              .sublist(f[2] == 'B' || f[2] == 'b' ? 5 : 4,
                  f[2] == 'B' || f[2] == 'b' ? 8 : 7)
              .join(' ');
          String actual;
          switch (f[2]) {
            case 'C':
              actual = _decode(stream, format, int.parse(f[3]));
            case 'N':
              actual = _decode(stream, format, 0, int.parse(f[3]));
            case 'T':
              actual = _decode(
                  Uint8List.sublistView(stream, 0, int.parse(f[3])), format, 0);
            case 'F':
              final bit = int.parse(f[3]);
              final s = Uint8List.fromList(stream);
              s[bit >> 3] ^= 1 << (bit & 7);
              actual = _decode(s, format, 0);
            case 'B':
            case 'b':
              final s = Uint8List.fromList(stream);
              s[int.parse(f[3])] = int.parse(f[4]);
              actual = _decode(s, format, f[2] == 'B' ? 0 : 7);
            default:
              throw StateError(line);
          }
          expect(actual, expected, reason: line);
        }
      });
    }

    test('${garbage.length} garbage streams', () {
      for (final line in garbage) {
        final f = line.split(' ');
        final k = int.parse(f[1]);
        final n = k < 100 ? k * 3 : 1000 + (k - 100) * 997;
        final g = gen('rnd', n, 5000 + k);
        expect(_decode(g, _format(f[2]), 0), f.sublist(3, 6).join(' '),
            reason: line);
      }
    });
  });
}
