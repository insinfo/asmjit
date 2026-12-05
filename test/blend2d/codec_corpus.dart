// A deterministic corpus of hand-crafted PNG and BMP files covering decoder
// paths that encoded images of the codecs themselves don't reach (PNG gray/
// palette/gray+alpha color types with 1/2/4/8 bit samples, tRNS, Adam7
// interlacing of every depth, multiple IDAT chunks, APNG frames, CgBI; BMP
// OS/2 and Windows V1-V5 headers, 1/4/8/16/24/32-bit pixels, bit fields,
// top-down rows, and malformed variants).
//
// Used by test/blend2d/codec_corpus_test.dart and by
// tool/gen_codec_corpus.dart, which streams the files to
// tool/upstream_blend2d/codec_corpus_dump.cpp to record what upstream
// decodes (test/data/blend2d_codec_corpus.txt).
//
// The PNG writer only emits stored DEFLATE blocks (the inflater is covered by
// the compression tests); rows use all five filter types.

import 'dart:typed_data';

/// One corpus file.
final class CorpusFile {
  final String name;
  final Uint8List data;

  /// Number of frames to decode (APNG decodes more than `frame_count` to
  /// exercise the loop).
  final int frames;

  CorpusFile(this.name, this.data, [this.frames = 1]);
}

/// LCG shared by the generators.
final class CorpusLcg {
  int s;

  CorpusLcg(int seed) : s = seed & 0xFFFFFFFF;

  int next() {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    return s;
  }

  /// A byte from the upper bits.
  int byte() => next() >>> 24;
}

final class _Bytes {
  final BytesBuilder b = BytesBuilder(copy: false);

  void u8(int v) => b.addByte(v & 0xFF);

  void u16be(int v) {
    u8(v >> 8);
    u8(v);
  }

  void u32be(int v) {
    u8(v >> 24);
    u8(v >> 16);
    u8(v >> 8);
    u8(v);
  }

  void u16le(int v) {
    u8(v);
    u8(v >> 8);
  }

  void u32le(int v) {
    u8(v);
    u8(v >> 8);
    u8(v >> 16);
    u8(v >> 24);
  }

  void bytes(List<int> v) => b.add(v);

  int get length => b.length;

  Uint8List take() => b.takeBytes();
}

// CRC32 / Adler32
// ===============

final Uint32List _crcTable = () {
  final Uint32List t = Uint32List(256);
  for (int n = 0; n < 256; n++) {
    int c = n;
    for (int k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
    t[n] = c;
  }
  return t;
}();

int crc32(List<int> data) {
  int c = 0xFFFFFFFF;
  for (final int b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
  }
  return c ^ 0xFFFFFFFF;
}

int adler32(List<int> data) {
  int a = 1, b = 0;
  for (final int v in data) {
    a = (a + v) % 65521;
    b = (b + a) % 65521;
  }
  return (b << 16) | a;
}

// PNG
// ===

const List<int> _pngSignature = <int>[137, 80, 78, 71, 13, 10, 26, 10];

int pngTag(String s) =>
    (s.codeUnitAt(0) << 24) |
    (s.codeUnitAt(1) << 16) |
    (s.codeUnitAt(2) << 8) |
    s.codeUnitAt(3);

/// Appends a chunk with a correct CRC.
void _chunk(_Bytes out, String tag, List<int> data) {
  out.u32be(data.length);
  final List<int> td = <int>[...tag.codeUnits, ...data];
  out.bytes(td);
  out.u32be(crc32(td));
}

/// Stored DEFLATE blocks of at most [blockSize] bytes, wrapped in zlib unless
/// [raw].
Uint8List deflateStored(List<int> data,
    {int blockSize = 65535, bool raw = false}) {
  final _Bytes out = _Bytes();
  if (!raw) {
    out.u8(0x78);
    out.u8(0x01);
  }
  int i = 0;
  do {
    final int n = data.length - i < blockSize ? data.length - i : blockSize;
    final bool last = i + n == data.length;
    out.u8(last ? 1 : 0);
    out.u16le(n);
    out.u16le(~n & 0xFFFF);
    out.bytes(data.sublist(i, i + n));
    i += n;
  } while (i < data.length);
  if (!raw) out.u32be(adler32(data));
  return out.take();
}

/// Adam7 passes (x0, y0, dx, dy).
const List<List<int>> adam7 = <List<int>>[
  <int>[0, 0, 8, 8],
  <int>[4, 0, 8, 8],
  <int>[0, 4, 4, 8],
  <int>[2, 0, 4, 4],
  <int>[0, 2, 2, 4],
  <int>[1, 0, 2, 2],
  <int>[0, 1, 1, 2],
];

/// Samples per pixel of a PNG color type.
int pngSampleCount(int colorType) => switch (colorType) {
      0 => 1,
      2 => 3,
      3 => 1,
      4 => 2,
      6 => 4,
      _ => 1,
    };

int _paeth(int a, int b, int c) {
  final int p = a + b - c;
  final int pa = (p - a).abs();
  final int pb = (p - b).abs();
  final int pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

/// Packs and filters the rows of a (sub)image. [samples] holds `w * h * spp`
/// sample values of [depth] bits. The filter of row `y` is
/// `(y + filterSeed) % 5`.
List<int> _packRows(
    List<int> samples, int w, int h, int spp, int depth, int filterSeed) {
  final int bitsPerPixel = spp * depth;
  final int bpl = (w * bitsPerPixel + 7) >> 3;
  final int bpp = bitsPerPixel >= 8 ? bitsPerPixel >> 3 : 1;
  final List<int> out = <int>[];
  Uint8List prev = Uint8List(bpl);

  for (int y = 0; y < h; y++) {
    final Uint8List row = Uint8List(bpl);
    int bit = 0;
    for (int i = 0; i < w * spp; i++) {
      final int v = samples[y * w * spp + i];
      if (depth == 8) {
        row[i] = v;
      } else if (depth == 16) {
        row[i * 2] = v >> 8;
        row[i * 2 + 1] = v & 0xFF;
      } else {
        row[bit >> 3] |= (v & ((1 << depth) - 1)) << (8 - depth - (bit & 7));
        bit += depth;
      }
    }

    final int filter = (y + filterSeed) % 5;
    out.add(filter);
    for (int i = 0; i < bpl; i++) {
      final int a = i >= bpp ? row[i - bpp] : 0;
      final int b = prev[i];
      final int c = i >= bpp ? prev[i - bpp] : 0;
      final int x = row[i];
      final int f = switch (filter) {
        0 => x,
        1 => x - a,
        2 => x - b,
        3 => x - ((a + b) >> 1),
        _ => x - _paeth(a, b, c),
      };
      out.add(f & 0xFF);
    }
    prev = row;
  }
  return out;
}

/// The raw (filtered) PNG image data of `w x h` samples, interlaced with
/// Adam7 when [interlace].
List<int> pngImageData(List<int> samples, int w, int h, int colorType,
    int depth, bool interlace, int filterSeed) {
  final int spp = pngSampleCount(colorType);
  if (!interlace) {
    return _packRows(samples, w, h, spp, depth, filterSeed);
  }

  final List<int> out = <int>[];
  for (int p = 0; p < 7; p++) {
    final List<int> pass = adam7[p];
    final int pw = w > pass[0] ? (w - pass[0] + pass[2] - 1) ~/ pass[2] : 0;
    final int ph = h > pass[1] ? (h - pass[1] + pass[3] - 1) ~/ pass[3] : 0;
    if (pw == 0 || ph == 0) continue;

    final List<int> sub = <int>[];
    for (int y = 0; y < ph; y++) {
      for (int x = 0; x < pw; x++) {
        final int sx = pass[0] + x * pass[2];
        final int sy = pass[1] + y * pass[3];
        for (int s = 0; s < spp; s++) {
          sub.add(samples[(sy * w + sx) * spp + s]);
        }
      }
    }
    out.addAll(_packRows(sub, pw, ph, spp, depth, filterSeed + p));
  }
  return out;
}

/// Random samples (values below `1 << depth`, palette indices below
/// [maxIndex] when given).
List<int> pngSamples(int w, int h, int colorType, int depth, int seed,
    {int? maxIndex}) {
  final int spp = pngSampleCount(colorType);
  final CorpusLcg lcg = CorpusLcg(seed);
  final int range = maxIndex ?? (1 << depth);
  final List<int> s = List<int>.filled(w * h * spp, 0);
  // Mostly smooth content with noise so all filters see varied input.
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      for (int c = 0; c < spp; c++) {
        final int r = lcg.next();
        final int v = (r >>> 28) < 5 ? (r >>> 8) : (x * 7 + y * 13 + c * 29);
        s[(y * w + x) * spp + c] = v % range;
      }
    }
  }
  return s;
}

/// A palette of [n] RGB entries.
List<int> pngPalette(int n, int seed) {
  final CorpusLcg lcg = CorpusLcg(seed * 31 + 7);
  return List<int>.generate(n * 3, (int i) => lcg.byte());
}

Uint8List _ihdr(int w, int h, int depth, int colorType, int interlace,
    {int compression = 0, int filter = 0}) {
  final _Bytes b = _Bytes();
  b.u32be(w);
  b.u32be(h);
  b.u8(depth);
  b.u8(colorType);
  b.u8(compression);
  b.u8(filter);
  b.u8(interlace);
  return b.take();
}

/// Splits [z] into IDAT chunk payloads of the given sizes (the remainder goes
/// to the last chunk; 0 means an empty chunk).
List<List<int>> _split(List<int> z, List<int> sizes) {
  final List<List<int>> parts = <List<int>>[];
  int i = 0;
  for (final int s in sizes) {
    final int n = i + s <= z.length ? s : z.length - i;
    parts.add(z.sublist(i, i + n));
    i += n;
  }
  parts.add(z.sublist(i));
  return parts;
}

/// A complete PNG.
Uint8List makePng({
  required int w,
  required int h,
  required int colorType,
  required int depth,
  bool interlace = false,
  List<int>? samples,
  int seed = 1,
  List<int>? plte,
  List<int>? trns,
  List<int> idatSplit = const <int>[],
  int blockSize = 65535,
  bool cgbi = false,
  List<(String, List<int>)> beforeIdat = const <(String, List<int>)>[],
  List<(String, List<int>)> betweenIdat = const <(String, List<int>)>[],
  Uint8List? ihdr,
  bool iend = true,
  List<int> Function(List<int> raw)? editRaw,
}) {
  final _Bytes out = _Bytes();
  out.bytes(_pngSignature);
  if (cgbi) _chunk(out, 'CgBI', <int>[0x50, 0x00, 0x20, 0x06]);
  _chunk(out, 'IHDR', ihdr ?? _ihdr(w, h, depth, colorType, interlace ? 1 : 0));
  if (plte != null) _chunk(out, 'PLTE', plte);
  if (trns != null) _chunk(out, 'tRNS', trns);
  for (final (String, List<int>) c in beforeIdat) {
    _chunk(out, c.$1, c.$2);
  }

  final List<int> s =
      samples ?? pngSamples(w, h, colorType, depth, seed, maxIndex: null);
  List<int> raw = pngImageData(s, w, h, colorType, depth, interlace, seed);
  if (editRaw != null) raw = editRaw(raw);
  final Uint8List z = deflateStored(raw, blockSize: blockSize, raw: cgbi);
  final List<List<int>> parts = _split(z, idatSplit);
  for (int i = 0; i < parts.length; i++) {
    _chunk(out, 'IDAT', parts[i]);
    if (i == 0) {
      for (final (String, List<int>) c in betweenIdat) {
        _chunk(out, c.$1, c.$2);
      }
    }
  }
  if (iend) _chunk(out, 'IEND', const <int>[]);
  return out.take();
}

/// An APNG frame (`fcTL` + image data).
final class ApngFrame {
  final int w, h, x, y, dispose, blend;
  final int seed;

  /// Splits of the `fdAT` data.
  final List<int> split;

  const ApngFrame(
      this.w, this.h, this.x, this.y, this.dispose, this.blend, this.seed,
      [this.split = const <int>[]]);
}

List<int> _fctl(int seq, ApngFrame f) {
  final _Bytes b = _Bytes();
  b.u32be(seq);
  b.u32be(f.w);
  b.u32be(f.h);
  b.u32be(f.x);
  b.u32be(f.y);
  b.u16be(1);
  b.u16be(10);
  b.u8(f.dispose);
  b.u8(f.blend);
  return b.take();
}

/// An animated PNG: the default image (frame 0, part of the animation when
/// [defaultIsFrame]) and [frames].
Uint8List makeApng({
  required int w,
  required int h,
  required int colorType,
  required int depth,
  required List<ApngFrame> frames,
  bool defaultIsFrame = true,
  bool interlace = false,
  List<int>? plte,
  int? frameCount,
  int defaultDispose = 0,
}) {
  final _Bytes out = _Bytes();
  out.bytes(_pngSignature);
  _chunk(out, 'IHDR', _ihdr(w, h, depth, colorType, interlace ? 1 : 0));
  final _Bytes actl = _Bytes();
  actl.u32be(frameCount ?? frames.length + (defaultIsFrame ? 1 : 0));
  actl.u32be(0);
  _chunk(out, 'acTL', actl.take());
  if (plte != null) _chunk(out, 'PLTE', plte);

  int seq = 0;
  if (defaultIsFrame) {
    _chunk(
        out, 'fcTL', _fctl(seq++, ApngFrame(w, h, 0, 0, defaultDispose, 0, 1)));
  }
  final List<int> s0 = pngSamples(w, h, colorType, depth, 1,
      maxIndex: plte != null ? plte.length ~/ 3 : null);
  _chunk(out, 'IDAT',
      deflateStored(pngImageData(s0, w, h, colorType, depth, interlace, 1)));

  for (final ApngFrame f in frames) {
    _chunk(out, 'fcTL', _fctl(seq++, f));
    final List<int> s = pngSamples(f.w, f.h, colorType, depth, f.seed,
        maxIndex: plte != null ? plte.length ~/ 3 : null);
    final Uint8List z = deflateStored(
        pngImageData(s, f.w, f.h, colorType, depth, interlace, f.seed));
    for (final List<int> part in _split(z, f.split)) {
      final _Bytes fd = _Bytes();
      fd.u32be(seq++);
      fd.bytes(part);
      _chunk(out, 'fdAT', fd.take());
    }
  }
  _chunk(out, 'IEND', const <int>[]);
  return out.take();
}

const List<(int, int)> _pngColorDepths = <(int, int)>[
  (0, 1), (0, 2), (0, 4), (0, 8), (2, 8), //
  (3, 1), (3, 2), (3, 4), (3, 8), (4, 8), (6, 8), //
];

const List<(int, int)> _pngSizes = <(int, int)>[
  (1, 1), (2, 1), (1, 3), (3, 2), (5, 7), (8, 8), (9, 5), (13, 11), //
  (17, 9), (33, 6), (40, 10), (70, 9), //
];

List<CorpusFile> pngCorpus() {
  final List<CorpusFile> files = <CorpusFile>[];

  // Color types x depths x sizes, non-interlaced and interlaced (the pair
  // `<name>` / `<name>_i` must decode to the same pixels).
  for (final (int, int) cd in _pngColorDepths) {
    final int ct = cd.$1, depth = cd.$2;
    for (final (int, int) sz in _pngSizes) {
      final int w = sz.$1, h = sz.$2;
      final int seed = ct * 1000 + depth * 100 + w * 7 + h;
      List<int>? plte;
      List<int>? samples;
      if (ct == 3) {
        // Full palette for 1/2/4 bits, 200 entries for 8 bits (indices up
        // to 255 reach entries past the palette).
        final int n = depth == 8 ? 200 : 1 << depth;
        plte = pngPalette(n, seed);
        samples = pngSamples(w, h, ct, depth, seed);
      }
      for (final bool interlace in <bool>[false, true]) {
        files.add(CorpusFile(
            'png_ct${ct}_d${depth}_${w}x$h${interlace ? '_i' : ''}',
            makePng(
                w: w,
                h: h,
                colorType: ct,
                depth: depth,
                interlace: interlace,
                samples: samples,
                seed: seed,
                plte: plte)));
      }
    }
  }

  // tRNS.
  for (final int depth in <int>[1, 2, 4, 8]) {
    for (final bool interlace in <bool>[false, true]) {
      final String i = interlace ? '_i' : '';
      final int key = (1 << depth) - 2 < 0 ? 0 : (1 << depth) - 2;
      files.add(CorpusFile(
          'png_trns_gray_d$depth$i',
          makePng(
              w: 11,
              h: 7,
              colorType: 0,
              depth: depth,
              interlace: interlace,
              seed: depth,
              trns: <int>[key >> 8, key & 0xFF])));
      files.add(CorpusFile(
          'png_trns_gray_d${depth}_out$i',
          makePng(
              w: 11,
              h: 7,
              colorType: 0,
              depth: depth,
              interlace: interlace,
              seed: depth,
              trns: <int>[0x01, 0x00])));
      files.add(CorpusFile(
          'png_trns_pal_d$depth$i',
          makePng(
              w: 11,
              h: 7,
              colorType: 3,
              depth: depth,
              interlace: interlace,
              seed: depth,
              plte: pngPalette(1 << depth, depth),
              trns: List<int>.generate(
                  depth == 1 ? 1 : (1 << depth) ~/ 2, (int k) => k * 37))));
    }
  }
  files.add(CorpusFile(
      'png_trns_rgb',
      makePng(
          w: 9,
          h: 4,
          colorType: 2,
          depth: 8,
          seed: 77,
          trns: <int>[0, 7, 0, 14, 0, 21])));

  // Palettes smaller than the depth allows (indices past the palette).
  for (final int depth in <int>[2, 4, 8]) {
    files.add(CorpusFile(
        'png_pal_short_d$depth',
        makePng(
            w: 10,
            h: 5,
            colorType: 3,
            depth: depth,
            seed: 5,
            plte: pngPalette(3, depth))));
  }
  // Undefined upstream: no PLTE, so the palette is uninitialized memory (the
  // port's is zeroed, like upstream's in a fresh process).
  files.add(CorpusFile(
      'ub_png_pal_missing', makePng(w: 4, h: 4, colorType: 3, depth: 8)));

  // Chunk errors.
  files.add(CorpusFile('png_plte_empty',
      makePng(w: 4, h: 4, colorType: 3, depth: 8, plte: <int>[])));
  files.add(CorpusFile('png_plte_not3',
      makePng(w: 4, h: 4, colorType: 3, depth: 8, plte: <int>[1, 2, 3, 4])));
  files.add(CorpusFile(
      'png_plte_twice',
      makePng(
          w: 4,
          h: 4,
          colorType: 3,
          depth: 8,
          plte: pngPalette(4, 1),
          beforeIdat: <(String, List<int>)>[('PLTE', pngPalette(4, 2))])));
  files.add(CorpusFile(
      'png_trns_long',
      makePng(
          w: 4,
          h: 4,
          colorType: 3,
          depth: 2,
          plte: pngPalette(2, 1),
          trns: <int>[1, 2, 3])));
  files.add(CorpusFile(
      'png_trns_before_plte',
      makePng(
          w: 4,
          h: 4,
          colorType: 3,
          depth: 2,
          trns: <int>[1],
          beforeIdat: <(String, List<int>)>[('PLTE', pngPalette(4, 1))])));
  files.add(CorpusFile(
      'png_trns_twice',
      makePng(w: 4, h: 4, colorType: 0, depth: 8, trns: <int>[
        0,
        1
      ], beforeIdat: <(String, List<int>)>[
        ('tRNS', <int>[0, 2])
      ])));
  files.add(CorpusFile('png_trns_gray_size',
      makePng(w: 4, h: 4, colorType: 0, depth: 8, trns: <int>[0, 1, 2])));
  files.add(CorpusFile('png_trns_ga',
      makePng(w: 4, h: 4, colorType: 4, depth: 8, trns: <int>[0, 1])));
  files.add(CorpusFile('png_trns_rgba',
      makePng(w: 4, h: 4, colorType: 6, depth: 8, trns: <int>[0, 1])));

  // IHDR variants.
  for (final (String, Uint8List) v in <(String, Uint8List)>[
    ('png_ihdr_d16_gray', _ihdr(4, 4, 16, 0, 0)),
    ('png_ihdr_d16_rgba', _ihdr(4, 4, 16, 6, 0)),
    ('png_ihdr_ct2_d4', _ihdr(4, 4, 4, 2, 0)),
    ('png_ihdr_ct3_d16', _ihdr(4, 4, 16, 3, 0)),
    ('png_ihdr_ct5', _ihdr(4, 4, 8, 5, 0)),
    ('png_ihdr_d3', _ihdr(4, 4, 3, 0, 0)),
    ('png_ihdr_compression', _ihdr(4, 4, 8, 0, 0, compression: 1)),
    ('png_ihdr_filter', _ihdr(4, 4, 8, 0, 0, filter: 1)),
    ('png_ihdr_interlace2', _ihdr(4, 4, 8, 0, 2)),
    ('png_ihdr_w0', _ihdr(0, 4, 8, 0, 0)),
    ('png_ihdr_h0', _ihdr(4, 0, 8, 0, 0)),
    ('png_ihdr_wbig', _ihdr(0x80000000, 4, 8, 0, 0)),
  ]) {
    files.add(CorpusFile(
        v.$1, makePng(w: 4, h: 4, colorType: 0, depth: 8, ihdr: v.$2)));
  }

  // IDAT layouts.
  files.add(CorpusFile(
      'png_idat_split',
      makePng(
          w: 13,
          h: 11,
          colorType: 6,
          depth: 8,
          seed: 3,
          idatSplit: <int>[1, 0, 2, 7, 0, 100])));
  files.add(CorpusFile(
      'png_idat_split_pal_i',
      makePng(
          w: 13,
          h: 11,
          colorType: 3,
          depth: 4,
          interlace: true,
          seed: 4,
          plte: pngPalette(16, 4),
          idatSplit: <int>[3, 3, 3, 3])));
  files.add(CorpusFile('png_idat_blocks',
      makePng(w: 17, h: 9, colorType: 2, depth: 8, seed: 6, blockSize: 50)));
  files.add(CorpusFile(
      'png_idat_interrupted',
      makePng(
          w: 13,
          h: 11,
          colorType: 0,
          depth: 8,
          seed: 7,
          idatSplit: <int>[20],
          betweenIdat: <(String, List<int>)>[('tEXt', 'a\u0000b'.codeUnits)])));
  files.add(CorpusFile(
      'png_idat_missing_end',
      makePng(
          w: 13,
          h: 11,
          colorType: 0,
          depth: 8,
          seed: 8,
          idatSplit: <int>[30],
          editRaw: null,
          iend: false)));
  files.add(CorpusFile(
      'png_chunks_skipped',
      makePng(
          w: 6,
          h: 6,
          colorType: 4,
          depth: 8,
          seed: 9,
          beforeIdat: <(String, List<int>)>[
            ('gAMA', <int>[0, 0, 0xB1, 0x8F]),
            ('tEXt', 'Title\u0000x'.codeUnits),
            ('zzZZ', <int>[1, 2, 3]),
          ])));
  files.add(CorpusFile(
      'png_raw_short',
      makePng(
          w: 6,
          h: 6,
          colorType: 0,
          depth: 8,
          seed: 10,
          editRaw: (List<int> r) => r.sublist(0, r.length - 3))));
  files.add(CorpusFile(
      'png_raw_long',
      makePng(
          w: 6,
          h: 6,
          colorType: 0,
          depth: 8,
          seed: 10,
          editRaw: (List<int> r) => <int>[...r, 0, 0, 0])));
  files.add(CorpusFile(
      'png_bad_filter',
      makePng(
          w: 6,
          h: 6,
          colorType: 0,
          depth: 8,
          seed: 11,
          editRaw: (List<int> r) => <int>[...r]..[7 * 2] = 5)));

  // CgBI (raw DEFLATE, BGR(A) order, premultiplied alpha).
  for (final (int, bool) v in <(int, bool)>[
    (6, false),
    (6, true),
    (2, false),
    (2, true),
  ]) {
    files.add(CorpusFile(
        'png_cgbi_ct${v.$1}${v.$2 ? '_i' : ''}',
        makePng(
            w: 9,
            h: 7,
            colorType: v.$1,
            depth: 8,
            interlace: v.$2,
            seed: 12 + v.$1,
            cgbi: true)));
  }
  {
    final Uint8List bad =
        makePng(w: 4, h: 4, colorType: 6, depth: 8, seed: 13, cgbi: true);
    // CgBI chunk size 5.
    bad[11] = 5;
    files.add(CorpusFile('png_cgbi_size', bad));
  }

  // APNG.
  const List<ApngFrame> frames = <ApngFrame>[
    ApngFrame(6, 5, 2, 1, 0, 0, 21),
    ApngFrame(13, 11, 0, 0, 1, 1, 22, <int>[10, 0, 5]),
    ApngFrame(3, 4, 9, 6, 2, 0, 23),
    ApngFrame(5, 3, 1, 7, 0, 0, 24),
  ];
  files.add(CorpusFile('apng_rgba',
      makeApng(w: 13, h: 11, colorType: 6, depth: 8, frames: frames), 7));
  files.add(CorpusFile(
      'apng_rgba_dispose_bg',
      makeApng(
          w: 13,
          h: 11,
          colorType: 6,
          depth: 8,
          defaultDispose: 1,
          frames: frames),
      6));
  // Undefined upstream (`ub_` files aren't decoded by the dump): the first
  // frame uses APNG_DISPOSE_OP_PREVIOUS (see pngcodec.dart); the port must
  // decode it like `apng_rgba_dispose_bg`.
  files.add(CorpusFile(
      'ub_apng_first_dispose_previous',
      makeApng(
          w: 13,
          h: 11,
          colorType: 6,
          depth: 8,
          defaultDispose: 2,
          frames: frames),
      6));
  files.add(CorpusFile(
      'apng_pal_i',
      makeApng(
          w: 13,
          h: 11,
          colorType: 3,
          depth: 4,
          interlace: true,
          plte: pngPalette(16, 30),
          frames: frames),
      6));
  files.add(CorpusFile(
      'apng_gray_hidden_default',
      makeApng(
          w: 13,
          h: 11,
          colorType: 0,
          depth: 2,
          defaultIsFrame: false,
          frames: frames),
      6));
  files.add(CorpusFile(
      'apng_one_frame',
      makeApng(
          w: 13,
          h: 11,
          colorType: 2,
          depth: 8,
          frameCount: 1,
          frames: const <ApngFrame>[ApngFrame(4, 4, 0, 0, 0, 0, 25)]),
      3));
  files.add(CorpusFile(
      'apng_bad_window',
      makeApng(
          w: 13,
          h: 11,
          colorType: 6,
          depth: 8,
          frames: const <ApngFrame>[ApngFrame(6, 5, 9, 1, 0, 0, 26)]),
      3));
  files.add(CorpusFile(
      'apng_bad_dispose',
      makeApng(
          w: 13,
          h: 11,
          colorType: 6,
          depth: 8,
          frames: const <ApngFrame>[ApngFrame(6, 5, 1, 1, 3, 0, 27)]),
      3));

  return files;
}

// BMP
// ===

/// A BMP file. [header] is the info header (starting with its size),
/// [extra] follows it (bit masks of V1 headers), then the palette and the
/// pixel data at `14 + header + extra + palette`.
Uint8List makeBmpRaw(
    List<int> header, List<int> extra, List<int> palette, List<int> pixels,
    {int? imageOffset}) {
  final _Bytes out = _Bytes();
  final int offset =
      imageOffset ?? 14 + header.length + extra.length + palette.length;
  out.u8(0x42);
  out.u8(0x4D);
  out.u32le(14 + header.length + extra.length + palette.length + pixels.length);
  out.u32le(0);
  out.u32le(offset);
  out.bytes(header);
  out.bytes(extra);
  out.bytes(palette);
  out.bytes(pixels);
  return out.take();
}

/// Windows info header of [size] bytes (40, 52, 56, 108, 124).
List<int> bmpWinHeader(int size, int w, int h, int depth,
    {int compression = 0,
    int imageSize = 0,
    int clrUsed = 0,
    List<int> masks = const <int>[],
    int planes = 1}) {
  final _Bytes b = _Bytes();
  b.u32le(size);
  b.u32le(w);
  b.u32le(h);
  b.u16le(planes);
  b.u16le(depth);
  b.u32le(compression);
  b.u32le(imageSize);
  b.u32le(2835);
  b.u32le(2835);
  b.u32le(clrUsed);
  b.u32le(0);
  final Uint8List r = Uint8List(size);
  final Uint8List head = b.take();
  r.setRange(0, head.length < size ? head.length : size, head);
  for (int i = 0; i < masks.length && 40 + i * 4 + 4 <= size; i++) {
    final int m = masks[i];
    r[40 + i * 4] = m & 0xFF;
    r[40 + i * 4 + 1] = (m >> 8) & 0xFF;
    r[40 + i * 4 + 2] = (m >> 16) & 0xFF;
    r[40 + i * 4 + 3] = (m >> 24) & 0xFF;
  }
  return r;
}

/// OS/2 V1 info header (12 bytes, 16-bit width/height).
List<int> bmpOs2Header(int w, int h, int depth, {int planes = 1}) {
  final _Bytes b = _Bytes();
  b.u32le(12);
  b.u16le(w);
  b.u16le(h);
  b.u16le(planes);
  b.u16le(depth);
  return b.take();
}

/// Pixel rows of `w x |h|` pixels of [depth] bits (rows padded to 32 bits),
/// random content.
List<int> bmpPixels(int w, int h, int depth, int seed, {int? maxIndex}) {
  final CorpusLcg lcg = CorpusLcg(seed);
  final int rows = h.abs();
  final int stride = (((w * depth + 7) >> 3) + 3) & ~3;
  final Uint8List out = Uint8List(stride * rows);
  for (int y = 0; y < rows; y++) {
    int bit = 0;
    for (int x = 0; x < w; x++) {
      if (depth < 8) {
        final int range = maxIndex ?? (1 << depth);
        final int v = (lcg.next() >>> 16) % range;
        out[y * stride + (bit >> 3)] |= v << (8 - depth - (bit & 7));
        bit += depth;
      } else {
        for (int k = 0; k < depth >> 3; k++) {
          int v = lcg.byte();
          if (depth == 8 && maxIndex != null) v %= maxIndex;
          out[y * stride + (bit >> 3) + k] = v;
        }
        bit += depth;
      }
    }
    // Padding bytes keep random garbage (must be ignored).
    for (int i = (bit + 7) >> 3; i < stride; i++) {
      out[y * stride + i] = lcg.byte();
    }
  }
  return out;
}

List<int> bmpPalette(int n, int entrySize, int seed) {
  final CorpusLcg lcg = CorpusLcg(seed * 17 + 3);
  return List<int>.generate(n * entrySize, (int i) => lcg.byte());
}

List<int> _u32list(List<int> v) {
  final _Bytes b = _Bytes();
  for (final int x in v) {
    b.u32le(x);
  }
  return b.take();
}

const List<int> _bmpWidths = <int>[1, 2, 3, 5, 7, 8, 9, 13, 31, 33];

List<CorpusFile> bmpCorpus() {
  final List<CorpusFile> files = <CorpusFile>[];

  // Windows V1 (40 bytes), all depths, bottom-up and top-down.
  for (final int depth in <int>[1, 4, 8, 16, 24, 32]) {
    for (final int w in _bmpWidths) {
      for (final bool topDown in <bool>[false, true]) {
        const int hAbs = 3;
        final int h = topDown ? -hAbs : hAbs;
        final int seed = depth * 100 + w;
        final List<int> pal =
            depth <= 8 ? bmpPalette(1 << depth, 4, seed) : const <int>[];
        files.add(CorpusFile(
            'bmp_v1_d${depth}_w$w${topDown ? '_td' : ''}',
            makeBmpRaw(bmpWinHeader(40, w, h, depth), const <int>[], pal,
                bmpPixels(w, h, depth, seed))));
      }
    }
  }

  // OS/2 V1 (12 bytes, 3-byte palette entries).
  for (final int depth in <int>[1, 4, 8, 24]) {
    for (final int w in <int>[1, 5, 9, 33]) {
      for (final bool topDown in <bool>[false, true]) {
        final int h = topDown ? -4 : 4;
        final int seed = depth * 10 + w + 7;
        final List<int> pal =
            depth <= 8 ? bmpPalette(1 << depth, 3, seed) : const <int>[];
        files.add(CorpusFile(
            'bmp_os2_d${depth}_w$w${topDown ? '_td' : ''}',
            makeBmpRaw(bmpOs2Header(w, h & 0xFFFF, depth), const <int>[], pal,
                bmpPixels(w, h, depth, seed))));
      }
    }
  }
  files.add(CorpusFile(
      'bmp_os2_d16',
      makeBmpRaw(bmpOs2Header(5, 2, 16), const <int>[], const <int>[],
          bmpPixels(5, 2, 16, 3))));
  files.add(CorpusFile(
      'bmp_os2_planes2',
      makeBmpRaw(bmpOs2Header(5, 2, 24, planes: 2), const <int>[],
          const <int>[], bmpPixels(5, 2, 24, 3))));
  {
    // OS/2 V2 (64 bytes) is not supported upstream.
    final List<int> h = List<int>.filled(64, 0);
    h.setRange(0, 16, bmpWinHeader(40, 5, 2, 24).sublist(0, 16));
    h[0] = 64;
    files.add(CorpusFile('bmp_os2v2',
        makeBmpRaw(h, const <int>[], const <int>[], bmpPixels(5, 2, 24, 4))));
  }

  // Palettes shorter than the depth allows (by image offset) and `clrUsed`.
  for (final int depth in <int>[1, 4, 8]) {
    files.add(CorpusFile(
        'bmp_pal_short_d$depth',
        makeBmpRaw(bmpWinHeader(40, 9, 3, depth, clrUsed: 2), const <int>[],
            bmpPalette(2, 4, depth), bmpPixels(9, 3, depth, depth + 50))));
  }
  files.add(CorpusFile(
      'bmp_pal_big',
      makeBmpRaw(bmpWinHeader(40, 4, 2, 8), const <int>[],
          bmpPalette(300, 4, 9), bmpPixels(4, 2, 8, 9))));

  // Bit fields.
  const List<(String, int, List<int>, int)> fields =
      <(String, int, List<int>, int)>[
    ('565', 16, <int>[0xF800, 0x07E0, 0x001F], 3),
    ('555', 16, <int>[0x7C00, 0x03E0, 0x001F], 3),
    ('4444', 16, <int>[0x0F00, 0x00F0, 0x000F, 0xF000], 6),
    ('1555', 16, <int>[0x7C00, 0x03E0, 0x001F, 0x8000], 6),
    ('x888', 32, <int>[0x00FF0000, 0x0000FF00, 0x000000FF], 3),
    ('bgr', 32, <int>[0x000000FF, 0x0000FF00, 0x00FF0000], 3),
    ('10_10_10', 32, <int>[0x3FF00000, 0x000FFC00, 0x000003FF], 3),
    ('8888', 32, <int>[0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000], 6),
    ('rgba', 32, <int>[0xFF000000, 0x00FF0000, 0x0000FF00, 0x000000FF], 6),
    ('a2', 32, <int>[0x00FF0000, 0x0000FF00, 0x000000FF, 0x03000000], 6),
  ];
  for (final (String, int, List<int>, int) f in fields) {
    final int depth = f.$2;
    final List<int> px = bmpPixels(7, 3, depth, depth + f.$1.length);
    // V1 + masks after the header (BI_BITFIELDS / BI_ALPHABITFIELDS).
    files.add(CorpusFile(
        'bmp_bf_v1_${f.$1}',
        makeBmpRaw(bmpWinHeader(40, 7, 3, depth, compression: f.$4),
            _u32list(f.$3), const <int>[], px)));
    // V3 (56) and V4 (108): masks inside the header.
    for (final int hs in <int>[52, 56, 108, 124]) {
      files.add(CorpusFile(
          'bmp_bf_h${hs}_${f.$1}',
          makeBmpRaw(
              bmpWinHeader(hs, 7, -3, depth,
                  compression: f.$3.length == 4 ? 6 : 3, masks: f.$3),
              const <int>[],
              const <int>[],
              px)));
    }
  }
  files.add(CorpusFile(
      'bmp_bf_v1_d24',
      makeBmpRaw(
          bmpWinHeader(40, 7, 3, 24, compression: 3),
          _u32list(<int>[0xFF0000, 0xFF00, 0xFF]),
          const <int>[],
          bmpPixels(7, 3, 24, 1))));
  files.add(CorpusFile(
      'bmp_bf_v1_truncated',
      makeBmpRaw(
          bmpWinHeader(40, 7, 3, 16, compression: 3),
          _u32list(<int>[0xF800, 0x07E0]),
          const <int>[],
          const <int>[]).sublist(0, 14 + 40 + 8)));
  for (final (String, List<int>) m in <(String, List<int>)>[
    ('overlap', <int>[0xF800, 0x0FE0, 0x001F]),
    ('gap', <int>[0xF800, 0x07E0, 0x0019]),
    ('zero', <int>[0xF800, 0x0000, 0x001F]),
  ]) {
    files.add(CorpusFile(
        'bmp_bf_${m.$1}',
        makeBmpRaw(bmpWinHeader(40, 7, 3, 16, compression: 3), _u32list(m.$2),
            const <int>[], bmpPixels(7, 3, 16, 2))));
  }
  // V3/V4/V5 headers with BI_RGB (masks zero).
  for (final int hs in <int>[52, 56, 108, 124]) {
    for (final int depth in <int>[8, 24, 32]) {
      files.add(CorpusFile(
          'bmp_h${hs}_rgb_d$depth',
          makeBmpRaw(
              bmpWinHeader(hs, 5, 2, depth),
              const <int>[],
              depth <= 8 ? bmpPalette(256, 4, 1) : const <int>[],
              bmpPixels(5, 2, depth, hs + depth))));
    }
  }

  // Malformed headers.
  List<int> px24 = bmpPixels(5, 2, 24, 5);
  for (final (String, List<int>, int?) v in <(String, List<int>, int?)>[
    ('bmp_planes2', bmpWinHeader(40, 5, 2, 24, planes: 2), null),
    ('bmp_depth2', bmpWinHeader(40, 5, 2, 2), null),
    ('bmp_depth0', bmpWinHeader(40, 5, 2, 0), null),
    ('bmp_w0', bmpWinHeader(40, 0, 2, 24), null),
    ('bmp_wneg', bmpWinHeader(40, -5, 2, 24), null),
    ('bmp_hmin', bmpWinHeader(40, 5, -0x80000000, 24), null),
    ('bmp_h0', bmpWinHeader(40, 5, 0, 24), null),
    ('bmp_image_size_small', bmpWinHeader(40, 5, 2, 24, imageSize: 20), null),
    ('bmp_image_size_big', bmpWinHeader(40, 5, 2, 24, imageSize: 64), null),
    ('bmp_offset_small', bmpWinHeader(40, 5, 2, 24), 40),
    ('bmp_offset_big', bmpWinHeader(40, 5, 2, 24), 200),
    ('bmp_rgb_rle8_d4', bmpWinHeader(40, 5, 2, 4, compression: 1), null),
    ('bmp_jpeg', bmpWinHeader(40, 5, 2, 24, compression: 4), null),
    ('bmp_cmyk', bmpWinHeader(40, 5, 2, 32, compression: 11), null),
    ('bmp_compression99', bmpWinHeader(40, 5, 2, 24, compression: 99), null),
    ('bmp_header41', bmpWinHeader(41, 5, 2, 24), null),
  ]) {
    files.add(CorpusFile(
        v.$1,
        makeBmpRaw(v.$2, const <int>[], const <int>[], px24,
            imageOffset: v.$3)));
  }
  files.add(CorpusFile(
      'bmp_truncated_pixels',
      makeBmpRaw(bmpWinHeader(40, 5, 2, 24), const <int>[], const <int>[], px24)
          .sublist(0, 14 + 40 + 20)));
  files.add(CorpusFile(
      'bmp_truncated_palette',
      makeBmpRaw(bmpWinHeader(40, 5, 2, 8), const <int>[],
              bmpPalette(256, 4, 3), bmpPixels(5, 2, 8, 3))
          .sublist(0, 14 + 40 + 100)));
  return files;
}

/// The whole corpus.
List<CorpusFile> codecCorpus() => <CorpusFile>[...pngCorpus(), ...bmpCorpus()];
