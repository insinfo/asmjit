// Decodes the hand-crafted PNG/BMP corpus of codec_corpus.dart with the port
// and compares every line with test/data/blend2d_codec_corpus.txt
// (tool/upstream_blend2d/codec_corpus_dump.cpp, see its file comment for the
// line format):
//
//   - lines of files hit by upstream's `deinterlace_bits<2|4>` bugs are
//     compared with test/data/blend2d_codec_corpus_patched.txt (upstream
//     built with tool/upstream_blend2d/patches/pngcodec_deinterlace_bits.diff,
//     see `_deinterlaceBits` in pngcodec.dart);
//   - every Adam7 PNG must decode like its non-interlaced twin;
//   - `ub_` files (undefined upstream) have their own expectations.

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';
import 'package:test/test.dart';

import 'codec_corpus.dart';

int _fnv1a(Uint8List p, int offset, int n, [int h = 0x811C9DC5]) {
  for (int i = 0; i < n; i++) {
    h ^= p[offset + i];
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

String _hex8(int v) => v.toRadixString(16).toUpperCase().padLeft(8, '0');

/// `image_hash()` of the dump.
int _imageHash(BLImage img) {
  if (img.isEmpty) return 0;
  final BLImageData d = BLImageData();
  img.getData(d);
  final int bpp = img.depth ~/ 8;
  int h = 0x811C9DC5;
  for (int y = 0; y < d.size.h; y++) {
    h = _fnv1a(d.pixelData!, d.pixelOffset + y * d.stride, d.size.w * bpp, h);
  }
  return h;
}

/// `decode_case()` of the dump.
String decodeCase(CorpusFile c) {
  final Uint8List data = c.data;
  final int size = data.length;
  if (c.name.startsWith('ub_')) {
    return 'u ${c.name} $size ${_hex8(_fnv1a(data, 0, size))}';
  }

  final BLImageCodec codec = BLImageCodec();
  codec.findByName(c.name.startsWith('bmp') ? 'BMP' : 'PNG');

  final BLImageDecoder decoder = BLImageDecoder();
  codec.createDecoder(decoder);

  final BLImageInfo info = BLImageInfo();
  final int rInfo = decoder.readInfo(info, data, size);

  final StringBuffer sb =
      StringBuffer('d ${c.name} $size ${_hex8(_fnv1a(data, 0, size))} $rInfo '
          '${info.size.w} ${info.size.h} ${info.depth} ${info.planeCount} '
          '${info.frameCount} ${info.repeatCount} ${info.flags} '
          '${info.format.isEmpty ? '-' : info.format} '
          '${info.compression.isEmpty ? '-' : info.compression}');

  final BLImage img = BLImage();
  for (int i = 0; i < c.frames + 1; i++) {
    final int r = decoder.readFrame(img, data, size);
    sb.write(' ${r.toRadixString(16).toUpperCase()}:${img.format}:'
        '${_hex8(r == BLResultCode.kSuccess ? _imageHash(img) : 0)}');
  }
  return sb.toString();
}

/// The `<result>:<format>:<hash>` fields of a `d` line.
List<String> frameFields(String line) => line.split(' ').sublist(14);

void main() {
  final List<CorpusFile> corpus = codecCorpus();

  final List<String> lines =
      File('test/data/blend2d_codec_corpus.txt').readAsLinesSync();
  final Map<String, String> patched = <String, String>{
    for (final String l in File('test/data/blend2d_codec_corpus_patched.txt')
        .readAsLinesSync()
        .where((String l) => l.startsWith('d ')))
      l.split(' ')[1]: l,
  };

  final Map<String, String> actual = <String, String>{};
  String decoded(CorpusFile c) => actual[c.name] ??= decodeCase(c);

  test('corpus header', () {
    expect(lines.first, '=== corpus ${corpus.length}');
    expect(lines.length, corpus.length + 1);
  });

  group('upstream', () {
    for (int i = 0; i < corpus.length; i++) {
      final CorpusFile c = corpus[i];
      test(c.name, () {
        final String upstream = lines[i + 1];
        expect(upstream.split(' ')[1], c.name);
        final String expected = patched[c.name] ?? upstream;
        expect(decoded(c), expected);
      });
    }
  });

  test('interlaced PNGs decode like non-interlaced ones', () {
    int n = 0;
    final Map<String, CorpusFile> byName = <String, CorpusFile>{
      for (final CorpusFile c in corpus) c.name: c
    };
    for (final CorpusFile c in corpus) {
      if (!c.name.startsWith('png_') || !c.name.endsWith('_i')) continue;
      final CorpusFile? plain = byName[c.name.substring(0, c.name.length - 2)];
      if (plain == null) continue;
      expect(frameFields(decoded(c)), frameFields(decoded(plain)),
          reason: c.name);
      n++;
    }
    expect(n, greaterThan(140));
  });

  test('upstream deinterlace_bits bugs (proof)', () {
    // Upstream's interlaced lines differ from its non-interlaced twins
    // exactly for the files of the patched data (except files without a
    // twin), and the patched upstream agrees with the twins.
    final Map<String, String> up = <String, String>{
      for (final String l in lines.skip(1)) l.split(' ')[1]: l
    };
    for (final String name in patched.keys) {
      final String? twin = up[name.substring(0, name.length - 2)];
      if (!name.endsWith('_i') || twin == null) continue;
      expect(frameFields(up[name]!), isNot(frameFields(twin)), reason: name);
      expect(frameFields(patched[name]!), frameFields(twin), reason: name);
    }
    expect(patched.length, 18);
  });

  test('ub_apng_first_dispose_previous decodes like dispose background', () {
    final CorpusFile c = corpus.firstWhere(
        (CorpusFile c) => c.name == 'ub_apng_first_dispose_previous');
    final String bg =
        lines.firstWhere((String l) => l.startsWith('d apng_rgba_dispose_bg '));
    final String port =
        decodeCase(CorpusFile('apng_first_dispose_previous', c.data, c.frames));
    expect(frameFields(port), frameFields(bg));
  });

  test('ub_png_pal_missing decodes with a zeroed palette', () {
    final CorpusFile c =
        corpus.firstWhere((CorpusFile c) => c.name == 'ub_png_pal_missing');
    final String port = decodeCase(CorpusFile('png_pal_missing', c.data));
    // 4x4 transparent black pixels (upstream in a fresh process).
    expect(frameFields(port), <String>['0:1:DFDE6AC5', '10019:1:00000000']);
  });
}
