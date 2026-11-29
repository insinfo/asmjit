// Port of blend2d/core/pixelconverter_test.cpp (UNIT pixel_converter).

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/pixelconverter.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/tables/tables.dart';
import 'package:test/test.dart';

/// Test-local port of `BLRandom` (blend2d/core/random_p.h: `reset_seed()` and
/// `next_uint32()`), used by the premultiply test like upstream.
final class _BLRandom {
  final List<int> data = <int>[0, 0];

  _BLRandom(int seed) {
    const int kZeroSeed = 0x1F0A2BE71D163FA0;
    for (int i = 0; i < 2; i++) {
      seed += 0x9E3779B97F4A7C15;
      int x = seed;
      x = (x ^ (x >>> 30)) * 0xBF58476D1CE4E5B9;
      x = (x ^ (x >>> 27)) * 0x94D049BB133111EB;
      x = x ^ (x >>> 31);
      data[i] = x != 0 ? x : kZeroSeed;
    }
  }

  int nextUInt64() {
    int x = data[0];
    int y = data[1];
    x ^= x << 23;
    y ^= y >>> 5;
    x ^= x >>> 18;
    x ^= y;
    data[0] = y;
    data[1] = x;
    return x + y;
  }

  int nextUInt32() => nextUInt64() >>> 32;
}

int _udiv255(int x) => ((x + 0x80) * 0x101) >> 16;

int _unpremultiply(int c, int a) =>
    (c * commonTable.unpremultiplyRcp[a] + 0x8000) >> 16;

Uint8List _bytes(Uint32List l) => l.buffer.asUint8List();

void _testRgb32A8Conversions() {
  // Pixel formats.
  final BLFormatInfo a8Format = blFormatInfo[BLFormat.kA8].clone();
  final BLFormatInfo xrgb32Format = blFormatInfo[BLFormat.kXRGB32].clone();
  final BLFormatInfo argb32Format = blFormatInfo[BLFormat.kPRGB32].clone();
  final BLFormatInfo prgb32Format = blFormatInfo[BLFormat.kPRGB32].clone();

  argb32Format.clearFlags(BLFormatFlags.kPremultiplied);

  // Pixel buffers.
  final Uint8List srcX8 = Uint8List(256);
  final Uint8List dstX8 = Uint8List(256);
  final Uint32List rgb32 = Uint32List(256);

  for (int i = 0; i < 256; i++) {
    srcX8[i] = i;
  }

  final BLPixelConverter cvtXrgb32FromA8 = BLPixelConverter();
  final BLPixelConverter cvtArgb32FromA8 = BLPixelConverter();
  final BLPixelConverter cvtPrgb32FromA8 = BLPixelConverter();
  final BLPixelConverter cvtA8FromPrgb32 = BLPixelConverter();

  expect(cvtXrgb32FromA8.create(xrgb32Format, a8Format), BLResultCode.kSuccess);
  expect(cvtArgb32FromA8.create(argb32Format, a8Format), BLResultCode.kSuccess);
  expect(cvtPrgb32FromA8.create(prgb32Format, a8Format), BLResultCode.kSuccess);
  expect(cvtA8FromPrgb32.create(a8Format, prgb32Format), BLResultCode.kSuccess);

  for (int n = 1; n < 256; n++) {
    rgb32.fillRange(0, 256, 0);
    expect(cvtXrgb32FromA8.convertSpan(_bytes(rgb32), 0, srcX8, 0, n),
        BLResultCode.kSuccess);
    for (int i = 0; i < 256; i++) {
      if (i < n) {
        final int p1 = ((srcX8[i] * 0x01010101) | 0xFF000000) & 0xFFFFFFFF;
        expect(rgb32[i], p1, reason: '[$i] XRGB32<-A8 conversion error');
      } else {
        expect(rgb32[i], 0, reason: '[$i] buffer overrun (XRGB32<-A8)');
      }
    }

    rgb32.fillRange(0, 256, 0);
    expect(cvtArgb32FromA8.convertSpan(_bytes(rgb32), 0, srcX8, 0, n),
        BLResultCode.kSuccess);
    for (int i = 0; i < 256; i++) {
      if (i < n) {
        final int p1 = ((srcX8[i] * 0x01010101) | 0x00FFFFFF) & 0xFFFFFFFF;
        expect(rgb32[i], p1, reason: '[$i] ARGB32<-A8 conversion error');
      } else {
        expect(rgb32[i], 0, reason: '[$i] buffer overrun (ARGB32<-A8)');
      }
    }

    rgb32.fillRange(0, 256, 0);
    expect(cvtPrgb32FromA8.convertSpan(_bytes(rgb32), 0, srcX8, 0, n),
        BLResultCode.kSuccess);
    for (int i = 0; i < 256; i++) {
      if (i < n) {
        final int p1 = (srcX8[i] * 0x01010101) & 0xFFFFFFFF;
        expect(rgb32[i], p1, reason: '[$i] PRGB32<-A8 conversion error');
      } else {
        expect(rgb32[i], 0, reason: '[$i] buffer overrun (PRGB32<-A8)');
      }
    }
  }

  for (int n = 1; n < 256; n++) {
    dstX8.fillRange(0, 256, 0);
    expect(cvtA8FromPrgb32.convertSpan(dstX8, 0, _bytes(rgb32), 0, n),
        BLResultCode.kSuccess);
    for (int i = 0; i < 256; i++) {
      if (i < n) {
        expect(dstX8[i], srcX8[i], reason: '[$i] A8<-PRGB32 conversion error');
      } else {
        expect(dstX8[i], 0, reason: '[$i] buffer overrun (A8<-PRGB32)');
      }
    }
  }
}

void _testRgb32Rgb24Conversions() {
  // Pixel formats.
  final BLFormatInfo rgb32Format = blFormatInfo[BLFormat.kXRGB32].clone();
  final BLFormatInfo rgb24Format = BLFormatInfo.of(
      24,
      BLFormatFlags.kRGB | BLFormatFlags.kBE,
      <int>[8, 8, 8, 0],
      <int>[16, 8, 0, 0]);
  final BLFormatInfo bgr24Format = BLFormatInfo.of(
      24,
      BLFormatFlags.kRGB | BLFormatFlags.kLE,
      <int>[8, 8, 8, 0],
      <int>[16, 8, 0, 0]);

  // Pixel buffers.
  final Uint8List srcRgb24 = Uint8List(256 * 3);
  final Uint8List dstRgb24 = Uint8List(256 * 3);
  final Uint32List rgb32 = Uint32List(256);

  for (int i = 0; i < 256 * 3; i += 3) {
    srcRgb24[i] = (i + 0) & 0xFF;
    srcRgb24[i + 1] = (i + 1) & 0xFF;
    srcRgb24[i + 2] = (i + 2) & 0xFF;
  }

  final BLPixelConverter cvtRgb32FromRgb24 = BLPixelConverter();
  final BLPixelConverter cvtRgb32FromBgr24 = BLPixelConverter();
  final BLPixelConverter cvtBgr24FromRgb32 = BLPixelConverter();
  final BLPixelConverter cvtRgb24FromRgb32 = BLPixelConverter();

  expect(cvtRgb32FromRgb24.create(rgb32Format, rgb24Format),
      BLResultCode.kSuccess);
  expect(cvtRgb32FromBgr24.create(rgb32Format, bgr24Format),
      BLResultCode.kSuccess);
  expect(cvtRgb24FromRgb32.create(rgb24Format, rgb32Format),
      BLResultCode.kSuccess);
  expect(cvtBgr24FromRgb32.create(bgr24Format, rgb32Format),
      BLResultCode.kSuccess);

  for (int n = 1; n < 256; n++) {
    rgb32.fillRange(0, 256, 0);
    expect(cvtRgb32FromRgb24.convertSpan(_bytes(rgb32), 0, srcRgb24, 0, n),
        BLResultCode.kSuccess);
    for (int i = 0; i < 256; i++) {
      if (i < n) {
        final int p1 = RgbaInternal.packRgba32(
            srcRgb24[i * 3 + 0], srcRgb24[i * 3 + 1], srcRgb24[i * 3 + 2]);
        expect(rgb32[i], p1, reason: '[$i] RGB32<-RGB24 conversion error');
      } else {
        expect(rgb32[i], 0, reason: '[$i] buffer overrun (RGB32<-RGB24)');
      }
    }
  }

  for (int n = 1; n < 256; n++) {
    dstRgb24.fillRange(0, dstRgb24.length, 0);
    expect(cvtRgb24FromRgb32.convertSpan(dstRgb24, 0, _bytes(rgb32), 0, n),
        BLResultCode.kSuccess);
    for (int i = 0; i < 256; i++) {
      for (int k = 0; k < 3; k++) {
        expect(dstRgb24[i * 3 + k], i < n ? srcRgb24[i * 3 + k] : 0,
            reason: '[$i] RGB24<-RGB32 conversion error / overrun');
      }
    }
  }

  for (int n = 1; n < 256; n++) {
    rgb32.fillRange(0, 256, 0);
    expect(cvtRgb32FromBgr24.convertSpan(_bytes(rgb32), 0, srcRgb24, 0, n),
        BLResultCode.kSuccess);
    for (int i = 0; i < 256; i++) {
      if (i < n) {
        final int p1 = RgbaInternal.packRgba32(
            srcRgb24[i * 3 + 2], srcRgb24[i * 3 + 1], srcRgb24[i * 3 + 0]);
        expect(rgb32[i], p1, reason: '[$i] RGB32<-BGR24 conversion error');
      } else {
        expect(rgb32[i], 0, reason: '[$i] buffer overrun (RGB32<-BGR24)');
      }
    }
  }

  for (int n = 1; n < 256; n++) {
    dstRgb24.fillRange(0, dstRgb24.length, 0);
    expect(cvtBgr24FromRgb32.convertSpan(dstRgb24, 0, _bytes(rgb32), 0, n),
        BLResultCode.kSuccess);
    for (int i = 0; i < 256; i++) {
      for (int k = 0; k < 3; k++) {
        expect(dstRgb24[i * 3 + k], i < n ? srcRgb24[i * 3 + k] : 0,
            reason: '[$i] BGR24<-RGB32 conversion error / overrun');
      }
    }
  }
}

void _testPremultiplyConversions() {
  const int n = 1024;

  final Uint32List src = Uint32List(n);
  final Uint32List dst = Uint32List(n);
  final Uint32List unp = Uint32List(n);

  const int defaultSeed = 0x1234;

  // Shifts in host byte-order.
  const List<List<int>> formatShifts = <List<int>>[
    <int>[16, 8, 0, 24], // 0x[AA|RR|GG|BB]
    <int>[0, 8, 16, 24], // 0x[AA|BB|GG|RR]
    <int>[24, 16, 8, 0], // 0x[RR|GG|BB|AA]
    <int>[8, 16, 24, 0], // 0x[BB|GG|RR|AA]
  ];

  final List<BLFormatInfo> unpremultipliedFmt = <BLFormatInfo>[];
  final List<BLFormatInfo> premultipliedFmt = <BLFormatInfo>[];

  for (int f = 0; f < 4; f++) {
    final List<int> s = formatShifts[f];
    final BLFormatInfo u = BLFormatInfo(32, BLFormatFlags.kRGBA);
    u.setSizes(8, 8, 8, 8);
    u.setShifts(s[0], s[1], s[2], s[3]);
    unpremultipliedFmt.add(u);
    premultipliedFmt.add(u.clone()..addFlags(BLFormatFlags.kPremultiplied));
  }

  final _BLRandom r = _BLRandom(defaultSeed);
  for (int i = 0; i < n; i++) {
    src[i] = r.nextUInt32();
  }

  for (int f = 0; f < 4; f++) {
    final bool leadingAlpha = formatShifts[f][3] == 24;
    final BLPixelConverter cvt1 = BLPixelConverter();
    final BLPixelConverter cvt2 = BLPixelConverter();

    expect(cvt1.create(premultipliedFmt[f], unpremultipliedFmt[f]),
        BLResultCode.kSuccess);
    expect(cvt2.create(unpremultipliedFmt[f], premultipliedFmt[f]),
        BLResultCode.kSuccess);

    for (int count = 1; count < n; count++) {
      dst.fillRange(0, n, 0);
      unp.fillRange(0, n, 0);

      expect(cvt1.convertSpan(_bytes(dst), 0, _bytes(src), 0, count),
          BLResultCode.kSuccess);
      expect(cvt2.convertSpan(_bytes(unp), 0, _bytes(dst), 0, count),
          BLResultCode.kSuccess);

      String? failure;
      for (int i = 0; i < count && failure == null; i++) {
        final int sp = src[i];
        final int dp = dst[i];
        final int up = unp[i];

        int s0 = (sp >> 24) & 0xFF;
        final int s1 = (sp >> 16) & 0xFF;
        final int s2 = (sp >> 8) & 0xFF;
        int s3 = sp & 0xFF;

        final int a = leadingAlpha ? s0 : s3;
        if (leadingAlpha) {
          s0 = 0xFF;
        } else {
          s3 = 0xFF;
        }

        int e0 = _udiv255(s0 * a);
        int e1 = _udiv255(s1 * a);
        int e2 = _udiv255(s2 * a);
        int e3 = _udiv255(s3 * a);
        int ep = (e0 << 24) | (e1 << 16) | (e2 << 8) | e3;

        if (dp != ep) {
          failure = '[$i] OUT[$dp] != EXP[$ep] <- Premultiply(SRC[$sp])';
          break;
        }

        if (leadingAlpha) {
          e1 = _unpremultiply(e1, e0);
          e2 = _unpremultiply(e2, e0);
          e3 = _unpremultiply(e3, e0);
        } else {
          e0 = _unpremultiply(e0, e3);
          e1 = _unpremultiply(e1, e3);
          e2 = _unpremultiply(e2, e3);
        }

        ep = (e0 << 24) | (e1 << 16) | (e2 << 8) | e3;
        if (up != ep) {
          failure = '[$i] OUT[$up] != EXP[$ep] <- Unpremultiply(DST[$dp])';
        }
      }
      for (int i = count; i < n && failure == null; i++) {
        if (dst[i] != 0) failure = '[$i] Detected buffer overrun';
      }
      expect(failure, isNull, reason: 'f=$f n=$count');
    }
  }
}

/// `BL_PIXEL_TEST(FORMAT, DEPTH, R_MASK, G_MASK, B_MASK, A_MASK)`.
final class _PixelTest {
  final String name;
  final int depth;
  final int r, g, b, a;
  const _PixelTest(this.name, this.depth, this.r, this.g, this.b, this.a);
}

const List<_PixelTest> _pixelTests = <_PixelTest>[
  _PixelTest('XRGB_0555', 16, 0x00007C00, 0x000003E0, 0x0000001F, 0x00000000),
  _PixelTest('XBGR_0555', 16, 0x0000001F, 0x000003E0, 0x00007C00, 0x00000000),
  _PixelTest('XRGB_0565', 16, 0x0000F800, 0x000007E0, 0x0000001F, 0x00000000),
  _PixelTest('XBGR_0565', 16, 0x0000001F, 0x000007E0, 0x0000F800, 0x00000000),
  _PixelTest('ARGB_4444', 16, 0x00000F00, 0x000000F0, 0x0000000F, 0x0000F000),
  _PixelTest('ABGR_4444', 16, 0x0000000F, 0x000000F0, 0x00000F00, 0x0000F000),
  _PixelTest('RGBA_4444', 16, 0x0000F000, 0x00000F00, 0x000000F0, 0x0000000F),
  _PixelTest('BGRA_4444', 16, 0x000000F0, 0x00000F00, 0x0000F000, 0x0000000F),
  _PixelTest('XRGB_0888', 24, 0x00FF0000, 0x0000FF00, 0x000000FF, 0x00000000),
  _PixelTest('XBGR_0888', 24, 0x000000FF, 0x0000FF00, 0x00FF0000, 0x00000000),
  _PixelTest('XRGB_8888', 32, 0x00FF0000, 0x0000FF00, 0x000000FF, 0x00000000),
  _PixelTest('XBGR_8888', 32, 0x000000FF, 0x0000FF00, 0x00FF0000, 0x00000000),
  _PixelTest('RGBX_8888', 32, 0xFF000000, 0x00FF0000, 0x0000FF00, 0x00000000),
  _PixelTest('BGRX_8888', 32, 0x0000FF00, 0x00FF0000, 0xFF000000, 0x00000000),
  _PixelTest('ARGB_8888', 32, 0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000),
  _PixelTest('ABGR_8888', 32, 0x000000FF, 0x0000FF00, 0x00FF0000, 0xFF000000),
  _PixelTest('RGBA_8888', 32, 0xFF000000, 0x00FF0000, 0x0000FF00, 0x000000FF),
  _PixelTest('BGRA_8888', 32, 0x0000FF00, 0x00FF0000, 0xFF000000, 0x000000FF),
  _PixelTest('BRGA_8888', 32, 0x00FF0000, 0x0000FF00, 0xFF000000, 0x000000FF),
];

void _testPrgb32(_PixelTest t) {
  final BLPixelConverter from = BLPixelConverter();
  final BLPixelConverter back = BLPixelConverter();

  final BLFormatInfo fi = BLFormatInfo();
  FormatInternal.assignAbsoluteMasks(fi, <int>[t.r, t.g, t.b, t.a]);
  fi.depth = t.depth;
  fi.flags = fi.sizes[3] != 0
      ? BLFormatFlags.kRGBA | BLFormatFlags.kPremultiplied
      : BLFormatFlags.kRGB;

  expect(from.create(fi, blFormatInfo[BLFormat.kPRGB32]), BLResultCode.kSuccess,
      reason: '${t.name}: Failed to create from');
  expect(back.create(blFormatInfo[BLFormat.kPRGB32], fi), BLResultCode.kSuccess,
      reason: '${t.name}: Failed to create to');

  const int kCount = 8;
  final Uint32List src = Uint32List.fromList(<int>[
    0xFF000000, 0xFF0000FF, 0xFF00FF00, 0xFF00FFFF, //
    0xFFFF0000, 0xFFFF00FF, 0xFFFFFF00, 0xFFFFFFFF,
  ]);
  final Uint32List dst = Uint32List(kCount);
  final Uint8List buf = Uint8List(kCount * 16);

  from.convertSpan(buf, 0, _bytes(src), 0, kCount);
  back.convertSpan(_bytes(dst), 0, buf, 0, kCount);

  for (int i = 0; i < kCount; i++) {
    expect(dst[i], src[i], reason: '${t.name}: [$i]');
  }
}

void main() {
  test('pixel_converter: ?RGB32 <-> A8 conversions', _testRgb32A8Conversions);
  test('pixel_converter: ?RGB32 <-> RGB24 conversions',
      _testRgb32Rgb24Conversions);
  test('pixel_converter: premultiply & unpremultiply conversions',
      _testPremultiplyConversions);
  test('pixel_converter: generic conversions', () {
    for (final _PixelTest t in _pixelTests) {
      _testPrgb32(t);
    }
  });

  test('pixel_converter: not initialized / reset / assign', () {
    final BLPixelConverter cvt = BLPixelConverter();
    expect(cvt.isInitialized, isFalse);
    expect(cvt.convertSpan(Uint8List(4), 0, Uint8List(4), 0, 1),
        BLResultCode.kErrorNotInitialized);

    expect(
        cvt.create(blFormatInfo[BLFormat.kA8], blFormatInfo[BLFormat.kPRGB32]),
        BLResultCode.kSuccess);
    expect(cvt.isInitialized, isTrue);

    final BLPixelConverter copy = BLPixelConverter.from(cvt);
    expect(copy.isInitialized, isTrue);
    expect(cvt.reset(), BLResultCode.kSuccess);
    expect(cvt.isInitialized, isFalse);
    expect(copy.assign(cvt), BLResultCode.kSuccess);
    expect(copy.isInitialized, isFalse);

    // Indexed destination is not supported.
    final BLFormatInfo indexed =
        BLFormatInfo.indexed(8, BLFormatFlags.kRGBA, Uint32List(256));
    expect(cvt.create(indexed, blFormatInfo[BLFormat.kPRGB32]),
        BLResultCode.kErrorNotImplemented);
  });

  test('pixel_converter: indexed palettes (embedded, dynamic, external)', () {
    final Uint32List palette = Uint32List(256);
    for (int i = 0; i < 256; i++) {
      palette[i] = 0xFF000000 | (i * 0x010203);
    }
    final BLFormatInfo i8 =
        BLFormatInfo.indexed(8, BLFormatFlags.kRGBA, palette);
    final Uint8List src =
        Uint8List.fromList(List<int>.generate(256, (int i) => 255 - i));

    // PRGB32 <- I8 copies the palette (dynamic data shared by copies).
    final BLPixelConverter cvt = BLPixelConverter();
    expect(
        cvt.create(blFormatInfo[BLFormat.kPRGB32], i8), BLResultCode.kSuccess);
    expect(cvt.dynamicDataRefCount, 1);
    final Uint32List out = Uint32List(256);
    cvt.convertSpan(_bytes(out), 0, src, 0, 256);
    for (int i = 0; i < 256; i++) {
      expect(out[i], palette[255 - i]);
    }

    // A8 <- I8 without a palette copy reads the palette directly.
    final BLPixelConverter a8 = BLPixelConverter();
    expect(
        a8.create(blFormatInfo[BLFormat.kA8], i8,
            BLPixelConverterCreateFlags.kDontCopyPalette),
        BLResultCode.kSuccess);
    expect(a8.dynamicDataRefCount, 0);
    final Uint8List a8out = Uint8List(256);
    a8.convertSpan(a8out, 0, src, 0, 256);
    expect(a8out.every((int v) => v == 0xFF), isTrue);
  });
}
