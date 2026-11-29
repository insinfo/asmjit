// Compares the port of the pixel modules (format, pixel converter, image,
// image scale, tables) with upstream Blend2D: test/data/blend2d_pixels.txt
// is the output of tool/upstream_blend2d/pixels_dump.cpp (arm64 build, see
// its header) and every line is recomputed here.

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry_int.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/pixelconverter.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/tables/tables.dart';
import 'package:test/test.dart';

// Deterministic generator shared with pixels_dump.cpp.
final class Lcg {
  int s;
  Lcg(int seed) : s = seed & 0xFFFFFFFF;
  int next() => s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
  int byte() => next() >>> 24;
}

int fnv1a(Uint8List p, [int start = 0, int? end, int h = 0x811C9DC5]) {
  end ??= p.length;
  for (int i = start; i < end; i++) {
    h ^= p[i];
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

String hex8(int v) =>
    (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0').toUpperCase();

String infoStr(BLFormatInfo f) =>
    '${f.depth} ${hex8(f.flags)} ${f.sizes[0]} ${f.sizes[1]} ${f.sizes[2]} ${f.sizes[3]} '
    '${f.shifts[0]} ${f.shifts[1]} ${f.shifts[2]} ${f.shifts[3]}';

Map<String, List<String>> loadSections() {
  final Map<String, List<String>> sections = <String, List<String>>{};
  List<String>? current;
  for (final String line
      in File('test/data/blend2d_pixels.txt').readAsLinesSync()) {
    if (line.startsWith('=== ')) {
      current = sections[line.substring(4)] = <String>[];
    } else {
      current!.add(line);
    }
  }
  return sections;
}

void expectLines(List<String> actual, List<String> expected) {
  int mismatches = 0;
  final StringBuffer sb = StringBuffer();
  for (int i = 0; i < expected.length; i++) {
    final String a = i < actual.length ? actual[i] : '<missing>';
    if (a != expected[i]) {
      if (mismatches < 10)
        sb.writeln('  expected: ${expected[i]}\n  actual:   $a');
      mismatches++;
    }
  }
  expect(actual.length, expected.length, reason: 'line count');
  expect(mismatches, 0,
      reason: '$mismatches of ${expected.length} lines differ:\n$sb');
}

// Palettes
// ========

final List<Uint32List> palettes = () {
  final List<Uint32List> p =
      List<Uint32List>.generate(4, (_) => Uint32List(256));

  final Lcg r0 = Lcg(0x1234);
  for (int i = 0; i < 256; i++) {
    p[0][i] = r0.next();
  }

  final Lcg r1 = Lcg(0x9876);
  for (int i = 0; i < 256; i++) {
    p[1][i] = r1.next();
  }
  p[1][0] = 0x00000000;
  p[1][1] = 0x01000000;

  final Lcg r2 = Lcg(0x5555);
  for (int i = 0; i < 256; i++) {
    p[2][i] = r2.next() | 0xFF000000;
  }

  final Lcg r3 = Lcg(0xABCD);
  for (int i = 0; i < 256; i++) {
    final int a = r3.byte();
    final int c0 = a != 0 ? r3.byte() % (a + 1) : 0;
    final int c1 = a != 0 ? r3.byte() % (a + 1) : 0;
    final int c2 = a != 0 ? r3.byte() % (a + 1) : 0;
    p[3][i] = (a << 24) | (c0 << 16) | (c1 << 8) | c2;
  }
  return p;
}();

final class Fmt {
  final BLFormatInfo info;
  final int palette;
  Fmt(this.info, this.palette);
}

BLFormatInfo prepareInfo(Fmt f) {
  final BLFormatInfo out = f.info.clone();
  if (f.palette >= 0) out.palette = palettes[f.palette];
  return out;
}

int bytesPerLine(BLFormatInfo fi, int w) => (w * fi.depth + 7) ~/ 8;

typedef ConvertFn = void Function(Uint8List dst, int dstStride, Uint8List src,
    int srcStride, int w, int h, BLPixelConverterOptions opt);

int runConversion(BLFormatInfo di, BLFormatInfo si, int w, int h, int gap,
    int seed, ConvertFn convert) {
  final int srcStride = bytesPerLine(si, w) + (h > 1 ? 5 : 0);
  final int dstStride = bytesPerLine(di, w) + gap + (h > 1 ? 4 : 0);

  final Uint8List src = Uint8List(srcStride * h);
  final Uint8List dst = Uint8List(dstStride * h + 16)
    ..fillRange(0, dstStride * h + 16, 0xCD);

  final Lcg r = Lcg(seed);
  for (int i = 0; i < src.length; i++) {
    src[i] = r.byte();
  }

  final BLPixelConverterOptions opt = BLPixelConverterOptions(gap: gap);
  convert(dst, h > 1 ? dstStride : 0, src, h > 1 ? srcStride : 0, w, h, opt);
  return fnv1a(dst);
}

int? runValidConversion(
    BLFormatInfo di, BLFormatInfo si, int seed, ConvertFn convert) {
  const int w = 13, h = 3, gap = 3;
  final BLPixelConverter toSrc = BLPixelConverter();
  if (toSrc.create(si, blFormatInfo[BLFormat.kPRGB32]) !=
      BLResultCode.kSuccess) {
    return null;
  }

  final int srcStride = bytesPerLine(si, w) + 5;
  final int dstStride = bytesPerLine(di, w) + gap + 4;

  final Uint32List prgb = Uint32List(w * h);
  final Uint8List src = Uint8List(srcStride * h);
  final Uint8List dst = Uint8List(dstStride * h + 16)
    ..fillRange(0, dstStride * h + 16, 0xCD);

  final Lcg r = Lcg(seed);
  for (int i = 0; i < prgb.length; i++) {
    final int a = r.byte();
    final int c0 = r.byte() % (a + 1);
    final int c1 = r.byte() % (a + 1);
    final int c2 = r.byte() % (a + 1);
    prgb[i] = (a << 24) | (c0 << 16) | (c1 << 8) | c2;
  }
  for (int i = 0; i < src.length; i++) {
    src[i] = r.byte();
  }

  toSrc.convertRect(
      src, 0, srcStride, prgb.buffer.asUint8List(), 0, w * 4, w, h);

  final BLPixelConverterOptions opt = BLPixelConverterOptions(gap: gap);
  convert(dst, dstStride, src, srcStride, w, h, opt);
  toSrc.reset();
  return fnv1a(dst);
}

bool manualMultiStep(BLPixelConverterCore first, BLPixelConverterCore second,
    BLFormatInfo di, BLFormatInfo si) {
  const int kA = BLFormatFlags.kAlpha;
  const int kP = BLFormatFlags.kPremultiplied;
  BLFormatInfo intermediate = blFormatInfo[BLFormat.kPRGB32].clone();
  if ((di.flags & (kA | kP)) == kA) {
    intermediate.clearFlags(BLFormatFlags.kPremultiplied);
  }
  if ((di.flags & kA) == 0 || (si.flags & kA) == 0) {
    intermediate = blFormatInfo[BLFormat.kXRGB32].clone();
  }

  const int f = BLPixelConverterCreateFlags.kNoMultiStep;
  return blPixelConverterInitInternal(first, intermediate, si, f) ==
          BLResultCode.kSuccess &&
      blPixelConverterInitInternal(second, di, intermediate, f) ==
          BLResultCode.kSuccess;
}

// Image helpers
// =============

int hashImage(BLImage img) {
  final BLImageData d = BLImageData();
  img.getData(d);
  if (d.format == BLFormat.kNone) return 0;
  final int bpl = (d.size.w * blFormatInfo[d.format].depth + 7) ~/ 8;
  int h = 0x811C9DC5;
  for (int y = 0; y < d.size.h; y++) {
    final int start = d.pixelOffset + y * d.stride;
    h = fnv1a(d.pixelData!, start, start + bpl, h);
  }
  return h;
}

void fillImage(BLImage img, int seed, bool validPrgb) {
  final BLImageData d = BLImageData();
  img.makeMutable(d);
  final int bpl = (d.size.w * blFormatInfo[d.format].depth + 7) ~/ 8;
  final Lcg r = Lcg(seed);
  final Uint8List p = d.pixelData!;
  for (int y = 0; y < d.size.h; y++) {
    final int row = d.pixelOffset + y * d.stride;
    if (validPrgb && d.format == BLFormat.kPRGB32) {
      for (int x = 0; x < bpl; x += 4) {
        final int a = r.byte();
        p[row + x + 3] = a;
        p[row + x + 2] = r.byte() % (a + 1);
        p[row + x + 1] = r.byte() % (a + 1);
        p[row + x + 0] = r.byte() % (a + 1);
      }
    } else {
      for (int x = 0; x < bpl; x++) {
        p[row + x] = r.byte();
      }
    }
  }
}

String imageStr(String name, BLImage img) {
  final BLImageData d = BLImageData();
  img.getData(d);
  return '$name ${d.size.w} ${d.size.h} ${d.format} ${d.stride} ${hex8(hashImage(img))}';
}

void main() {
  final Map<String, List<String>> sections = loadSections();

  test('tables', () {
    final List<String> out = <String>[];
    for (int i = 0; i < 256; i++) {
      out.add('rcp $i ${hex8(commonTable.unpremultiplyRcp[i])}');
    }
    out.add('bayer ${hex8(fnv1a(commonTable.bayerMatrix16x16))}');
    expectLines(out, sections['tables']!);
  });

  test('format_info and query', () {
    final List<String> out = <String>[];
    for (int i = 0; i <= FormatExt.kMaxValue; i++) {
      out.add('$i ${infoStr(blFormatInfo[i])}');
    }
    expectLines(out, sections['format_info']!);

    final List<String> q = <String>[];
    for (int i = 0; i <= 5; i++) {
      final BLFormatInfo fi = BLFormatInfo(0x55555555, 0x55555555);
      fi.sizes.fillRange(0, 4, 0x55);
      fi.shifts.fillRange(0, 4, 0x55);
      final BLResult r = fi.query(i);
      q.add('$i ${hex8(r)} ${infoStr(fi)}');
    }
    expectLines(q, sections['query']!);
  });

  test('sanitize', () {
    final List<String> out = <String>[];
    for (final String line in sections['sanitize']!) {
      final List<String> t = line.split(' ');
      if (t[0] == 'i') {
        final int depth = int.parse(t[1]);
        final int flags = int.parse(t[2], radix: 16);
        final bool hasPalette = t[3] == '1';
        final BLFormatInfo f = BLFormatInfo(depth, flags);
        if (hasPalette) f.palette = Uint32List(256);
        final BLResult r = f.sanitize();
        String s =
            'i $depth ${hex8(flags)} ${hasPalette ? 1 : 0} -> ${hex8(r)}';
        if (r == BLResultCode.kSuccess) s += ' ${f.depth} ${hex8(f.flags)}';
        out.add(s);
      } else {
        final int depth = int.parse(t[0]);
        final int flags = int.parse(t[1], radix: 16);
        final List<int> l = <int>[
          for (int i = 0; i < 8; i++) int.parse(t[2 + i])
        ];
        final BLFormatInfo f =
            BLFormatInfo.of(depth, flags, l.sublist(0, 4), l.sublist(4));
        final BLResult r = f.sanitize();
        String s = '$depth ${hex8(flags)} ${l.join(' ')} -> ${hex8(r)}';
        if (r == BLResultCode.kSuccess) s += ' ${infoStr(f)}';
        out.add(s);
      }
    }
    expectLines(out, sections['sanitize']!);
  });

  final List<Fmt> formats = <Fmt>[
    for (final String line in sections['formats']!)
      () {
        final List<String> t = line.split(' ');
        final int palette = int.parse(t[2]);
        final List<int> v = <int>[
          for (int i = 0; i < 8; i++) int.parse(t[5 + i])
        ];
        return Fmt(
            BLFormatInfo.of(int.parse(t[3]), int.parse(t[4], radix: 16),
                v.sublist(0, 4), v.sublist(4)),
            palette);
      }()
  ];

  test('convert (${sections['convert']!.length} cases)', () {
    final List<String> out = <String>[];
    int caseIndex = 0;
    for (int d = 0; d < formats.length; d++) {
      for (int s = 0; s < formats.length; s++) {
        final int flagVariants = formats[s].palette >= 0 ? 4 : 1;
        for (int cf = 0; cf < flagVariants; cf++) {
          caseIndex++;

          final BLFormatInfo di = prepareInfo(formats[d]);
          final BLFormatInfo si = prepareInfo(formats[s]);

          final BLPixelConverter cvt = BLPixelConverter();
          final BLResult r = cvt.create(di, si, cf);
          final StringBuffer sb = StringBuffer('c $d $s $cf ${hex8(r)}');

          if (r == BLResultCode.kSuccess) {
            final BLFormatInfo dis = di.clone()..sanitize();
            final BLFormatInfo sis = si.clone()..sanitize();
            final bool multiStep = (cvt.internalFlags &
                    BLPixelConverterInternalFlags.kMultiStep) !=
                0;
            final int seed = (caseIndex * 2654435761) & 0xFFFFFFFF;

            void conv(Uint8List dp, int ds, Uint8List sp, int ss, int w, int h,
                BLPixelConverterOptions o) {
              cvt.convertRect(dp, 0, ds, sp, 0, ss, w, h, o);
            }

            final int h0 = runConversion(dis, sis, 13, 3, 3, seed, conv);
            final int h1 = runConversion(dis, sis, 101, 1, 0, seed + 1, conv);
            sb.write(multiStep
                ? ' ms ${hex8(h0)} ${hex8(h1)}'
                : ' ${hex8(h0)} ${hex8(h1)}');
            if (formats[s].palette < 0) {
              final int? h2 = runValidConversion(dis, sis, seed + 2, conv);
              if (h2 != null) sb.write(' v ${hex8(h2)}');
            }
          }
          cvt.reset();
          out.add(sb.toString());
        }
      }
    }
    // Upstream bug (undefined behavior): `bl_pixel_converter_init_indexed()`
    // converts the palette with an uninitialized `BLPixelConverterCore
    // pal_cvt;` and `bl_pixel_converter_init_foreign_from_8888()` never sets
    // `fill_mask`, which `bl_convert_xrgb_any_from_xrgb32` ORs into every
    // pixel. So upstream's result of converting an RGB-only palette to a
    // foreign destination without alpha depends on stack garbage (proven by
    // running upstream with different stack contents). The port behaves as
    // a zero-initialized `pal_cvt` (fill mask 0); these lines are skipped.
    bool readsUninitialized(String line) {
      final List<String> t = line.split(' ');
      final Fmt dst = formats[int.parse(t[1])];
      final Fmt src = formats[int.parse(t[2])];
      if (src.palette < 0 ||
          (src.info.flags & BLFormatFlags.kRGBA) != BLFormatFlags.kRGB) {
        return false;
      }
      final BLFormatInfo di = dst.info.clone();
      if (di.sanitize() != BLResultCode.kSuccess) return false;
      if ((di.flags & BLFormatFlags.kAlpha) != 0) return false;
      if (di.depth != 16 && di.depth != 24 && di.depth != 32) return false;
      return !(di.depth == 32 &&
          di.rShift == 16 &&
          di.gShift == 8 &&
          di.bShift == 0);
    }

    final List<String> expected = sections['convert']!;
    expect(out.length, expected.length);
    final List<String> e2 = <String>[];
    final List<String> o2 = <String>[];
    int skipped = 0;
    for (int i = 0; i < expected.length; i++) {
      if (readsUninitialized(expected[i])) {
        skipped++;
        expect(out[i].split(' ').take(5), expected[i].split(' ').take(5));
        continue;
      }
      e2.add(expected[i]);
      o2.add(out[i]);
    }
    expect(skipped, 132);
    expectLines(o2, e2);
  });

  test('multi-step converters (upstream bug: second step uninitialized)', () {
    // Upstream crashes (it calls the zeroed `ctx->second`); the port
    // initializes the second step. The expected pixels come from upstream's
    // two steps run manually (the `ms` lines of `convert`).
    expect(sections['multi_step_bug']!, contains('convert crashed'));

    final BLFormatInfo di = BLFormatInfo.of(
        24, BLFormatFlags.kRGB, <int>[8, 8, 8, 0], <int>[16, 8, 0, 0]);
    final BLFormatInfo si = BLFormatInfo.of(
        16, BLFormatFlags.kRGB, <int>[5, 6, 5, 0], <int>[11, 5, 0, 0]);
    final BLPixelConverter cvt = BLPixelConverter();
    expect(cvt.create(di, si), BLResultCode.kSuccess);
    expect(sections['multi_step_bug']!.first,
        'create 00000000 multi_step=${(cvt.internalFlags & BLPixelConverterInternalFlags.kMultiStep) != 0 ? 1 : 0}');

    // Long scanlines (more than the intermediate buffer) and many rows.
    final BLFormatInfo dis = di.clone()..sanitize();
    final BLFormatInfo sis = si.clone()..sanitize();
    final BLPixelConverterCore first = BLPixelConverterCore();
    final BLPixelConverterCore second = BLPixelConverterCore();
    expect(manualMultiStep(first, second, dis, sis), isTrue);
    for (final List<int> wh in <List<int>>[
      <int>[1000, 3],
      <int>[30, 40],
      <int>[5, 7]
    ]) {
      final int w = wh[0], h = wh[1];
      final Uint8List src = Uint8List(w * 2 * h);
      final Lcg r = Lcg(w + h);
      for (int i = 0; i < src.length; i++) {
        src[i] = r.byte();
      }
      final Uint8List a = Uint8List(w * 3 * h + 8);
      final Uint8List b = Uint8List(w * 3 * h + 8);
      expect(cvt.convertRect(a, 0, w * 3, src, 0, w * 2, w, h),
          BLResultCode.kSuccess);
      final Uint8List tmp = Uint8List(w * 4 * h);
      first.convertFunc(first, tmp, 0, w * 4, src, 0, w * 2, w, h, null);
      second.convertFunc(second, b, 0, w * 3, tmp, 0, w * 4, w, h, null);
      expect(a, b, reason: '${w}x$h');
    }
    expect(cvt.dynamicDataRefCount, 1);
    final BLPixelConverter copy = BLPixelConverter.from(cvt);
    expect(cvt.dynamicDataRefCount, 2);
    copy.reset();
    expect(cvt.dynamicDataRefCount, 1);
  });

  test('image', () {
    final List<String> out = <String>[];

    const List<List<int>> sizes = <List<int>>[
      <int>[0, 0], <int>[1, 1], <int>[3, 7], <int>[64, 64], <int>[65, 2], //
      <int>[100, 3], <int>[300, 2], <int>[1000, 1], <int>[-1, 5], <int>[5, -1],
      <int>[0, 5], <int>[65535, 1], <int>[65536, 1], <int>[1, 65536],
      <int>[50000, 50000], <int>[65535, 40000],
    ];
    for (final List<int> s in sizes) {
      for (int format = 0; format <= 4; format++) {
        final BLImage img = BLImage();
        final BLResult r = img.create(s[0], s[1], format);
        final BLImageData d = BLImageData();
        img.getData(d);
        out.add(
            'create ${s[0]} ${s[1]} $format -> ${hex8(r)} ${d.size.w} ${d.size.h} '
            '${d.format} ${d.stride} ${img.depth}');
        img.destroy();
      }
    }

    const List<List<int>> convSizes = <List<int>>[
      <int>[1, 1],
      <int>[13, 5],
      <int>[70, 4]
    ];
    for (final List<int> s in convSizes) {
      for (int sf = 1; sf <= 3; sf++) {
        for (int df = 0; df <= 3; df++) {
          for (int valid = 0; valid < 2; valid++) {
            final BLImage img = BLImage();
            img.create(s[0], s[1], sf);
            fillImage(img, sf * 100 + df * 10 + valid + s[0], valid != 0);

            final BLImage shared = BLImage.from(img);
            final BLResult r = img.convert(df);
            out.add(
                'convert ${s[0]} ${s[1]} $sf $df $valid -> ${hex8(r)} ${imageStr('img', img)}');
            out.add(imageStr('  shared', shared));
            shared.destroy();
            img.destroy();
          }
        }
      }
    }

    {
      final BLImage a = BLImage.withSize(37, 11, BLFormat.kPRGB32);
      fillImage(a, 7, true);
      final BLImage b = BLImage();
      final BLResult r = b.assignDeep(a);
      out.add('assign_deep ${hex8(r)} ${a.equals(b) ? 1 : 0}');
      out.add(imageStr('b', b));

      final BLImageData d = BLImageData();
      b.makeMutable(d);
      d.pixelData![d.pixelOffset + 5] ^= 1;
      out.add('equals_after_change ${a.equals(b) ? 1 : 0}');

      final BLImage c = BLImage.from(a);
      out.add('equals_shared ${a.equals(c) ? 1 : 0}');
      final BLImage e = BLImage.withSize(37, 11, BLFormat.kXRGB32);
      out.add('equals_format ${a.equals(e) ? 1 : 0}');
    }

    {
      const int w = 9, h = 6;
      final Uint8List buf = Uint8List((w * 4 + 12) * h);
      final Lcg r = Lcg(77);
      for (int i = 0; i < buf.length; i++) {
        buf[i] = r.byte();
      }

      final BLImage img = BLImage();
      BLResult res = img.createFromData(
          w, h, BLFormat.kPRGB32, buf, 0, w * 4 + 12, BLDataAccessFlags.kRead);
      out.add('from_data ${hex8(res)} ${imageStr('img', img)}');

      final BLImage neg = BLImage();
      res = neg.createFromData(w, h, BLFormat.kPRGB32, buf,
          (w * 4 + 12) * (h - 1), -(w * 4 + 12), BLDataAccessFlags.kRW);
      out.add('from_data_neg ${hex8(res)} ${imageStr('neg', neg)}');

      res = neg.convert(BLFormat.kA8);
      out.add('from_data_neg_convert ${hex8(res)} ${imageStr('neg', neg)}');

      final BLImage ro = BLImage();
      ro.createFromData(
          w, h, BLFormat.kXRGB32, buf, 0, w * 4 + 12, BLDataAccessFlags.kRead);
      res = ro.convert(BLFormat.kPRGB32);
      out.add('from_data_ro_convert ${hex8(res)} ${imageStr('ro', ro)}');

      final BLImage small = BLImage();
      res = small.createFromData(
          w, h, BLFormat.kPRGB32, buf, 0, w * 4 - 1, BLDataAccessFlags.kRW);
      out.add('from_data_small ${hex8(res)}');
      res = small.createFromData(
          w, h, BLFormat.kNone, buf, 0, w * 4, BLDataAccessFlags.kRW);
      out.add('from_data_none ${hex8(res)}');
    }

    expectLines(out, sections['image']!);
  });

  test('scale', () {
    final List<String> expected = sections['scale']!;
    final List<String> out = <String>[];
    final List<String> exp = <String>[];

    const List<List<int>> dstSizes = <List<int>>[
      <int>[7, 5], <int>[40, 33], <int>[23, 40], <int>[50, 17], <int>[23, 4], //
      <int>[3, 3], <int>[1, 1], <int>[100, 2], <int>[16, 34],
    ];

    int line = 0;
    for (int format = 1; format <= 3; format++) {
      final BLImage src = BLImage.withSize(23, 17, format);
      fillImage(src, 1000 + format, true);

      for (final List<int> s in dstSizes) {
        for (int filter = 0; filter <= 5; filter++) {
          final BLImage dst = BLImage();
          final BLResult r =
              BLImage.scale(dst, src, BLSizeI(s[0], s[1]), filter);
          final String actual =
              'scale $format ${s[0]} ${s[1]} $filter -> ${hex8(r)} ${imageStr('dst', dst)}';
          final String e = expected[line++];
          if (e.endsWith(' crashed')) {
            // Upstream overflows in A8 vertical scaling here (see
            // imagescale.dart); the port computes the scanlines exactly.
            expect(e, startsWith('scale $format ${s[0]} ${s[1]} $filter'));
            expect(r, BLResultCode.kSuccess);
            continue;
          }
          out.add(actual);
          exp.add(e);
        }
      }
    }

    {
      final BLImage src = BLImage.withSize(4, 4, BLFormat.kPRGB32);
      final BLImage dst = BLImage();
      out.add(
          'scale_invalid ${hex8(BLImage.scale(dst, src, BLSizeI(0, 3), BLImageScaleFilter.kBilinear))}');
      final BLImage empty = BLImage();
      out.add(
          'scale_empty ${hex8(BLImage.scale(dst, empty, BLSizeI(3, 3), BLImageScaleFilter.kBilinear))}');
      exp.add(expected[line++]);
      exp.add(expected[line++]);
    }

    {
      final BLImage img = BLImage.withSize(23, 17, BLFormat.kPRGB32);
      fillImage(img, 55, true);
      final BLResult r =
          BLImage.scale(img, img, BLSizeI(23, 9), BLImageScaleFilter.kBicubic);
      out.add('scale_inplace ${hex8(r)} ${imageStr('img', img)}');
      exp.add(expected[line++]);
    }

    expect(line, expected.length);
    expectLines(out, exp);
    expect(sections['scale_a8_narrow']!, <String>['scale crashed']);
  });
}
