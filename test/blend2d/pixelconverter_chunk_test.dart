// The port runs BLPixelConverter's converters in chunks of pixels through
// scratch buffers, with 24-bit pixels loaded/stored four at a time
// (lib/src/blend2d/core/pixelconverter.dart, "Chunked Execution").
// pixels_upstream_test.dart compares 13x3 rects and 101-pixel spans with
// upstream; this test checks the parts those sizes don't reach, for every
// (dst, src) pair of the upstream test: rows wider than a chunk must give
// the same pixels as converting them pixel by pixel (one source byte at a
// time for indexed formats), and in-place conversions whose source and
// destination overlap with a different layout must read the source exactly
// when upstream's sequential loop does.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/pixelconverter.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:test/test.dart';

import 'pixels_upstream_test.dart' as up;

/// Pixels converted per call by the reference: one pixel, or the pixels of
/// one source byte.
int _step(BLFormatInfo si) => si.depth >= 8 ? 1 : 8 ~/ si.depth;

void main() {
  final Map<String, List<String>> sections = up.loadSections();
  final List<up.Fmt> formats = <up.Fmt>[
    for (final String line in sections['formats']!)
      () {
        final List<String> t = line.split(' ');
        final List<int> v = <int>[
          for (int i = 0; i < 8; i++) int.parse(t[5 + i])
        ];
        return up.Fmt(
            BLFormatInfo.of(int.parse(t[3]), int.parse(t[4], radix: 16),
                v.sublist(0, 4), v.sublist(4)),
            int.parse(t[2]));
      }()
  ];

  // Every pair with a converter: (dst info, src info, converter).
  final List<(int, int, BLFormatInfo, BLFormatInfo, BLPixelConverter)> pairs =
      <(int, int, BLFormatInfo, BLFormatInfo, BLPixelConverter)>[];
  for (int d = 0; d < formats.length; d++) {
    for (int s = 0; s < formats.length; s++) {
      final BLFormatInfo di = up.prepareInfo(formats[d]);
      final BLFormatInfo si = up.prepareInfo(formats[s]);
      final BLPixelConverter cvt = BLPixelConverter();
      if (cvt.create(di, si) != BLResultCode.kSuccess) continue;
      pairs.add((d, s, di.clone()..sanitize(), si.clone()..sanitize(), cvt));
    }
  }

  test('wide rows equal pixel-by-pixel conversion (${pairs.length} pairs)', () {
    const int w = 1100; // More than one chunk, not a multiple of 4 or 8.
    const int h = 2;
    const int gap = 3;
    int seed = 1;
    for (final (
          int d,
          int s,
          BLFormatInfo di,
          BLFormatInfo si,
          BLPixelConverter cvt
        ) in pairs) {
      final int dstBpl = up.bytesPerLine(di, w);
      final int srcStride = up.bytesPerLine(si, w) + 5;
      final int dstStride = dstBpl + gap + 4;

      final Uint8List src = Uint8List(srcStride * h);
      final up.Lcg r = up.Lcg(seed++);
      for (int i = 0; i < src.length; i++) {
        src[i] = r.byte();
      }

      final Uint8List actual = Uint8List(dstStride * h)
        ..fillRange(0, dstStride * h, 0xCD);
      final BLPixelConverterOptions opt = BLPixelConverterOptions(gap: gap);
      cvt.convertRect(actual, 0, dstStride, src, 0, srcStride, w, h, opt);

      final Uint8List expected = Uint8List(dstStride * h)
        ..fillRange(0, dstStride * h, 0xCD);
      final int step = _step(si);
      final int dstStepBytes = step * di.depth ~/ 8;
      final int srcStepBytes = si.depth >= 8 ? si.depth ~/ 8 : 1;
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x += step) {
          final int n = w - x < step ? w - x : step;
          cvt.convertRect(expected, y * dstStride + (x ~/ step) * dstStepBytes,
              0, src, y * srcStride + (x ~/ step) * srcStepBytes, 0, n, 1);
        }
        expected.fillRange(
            y * dstStride + dstBpl, y * dstStride + dstBpl + gap, 0);
      }

      expect(actual, expected, reason: 'dst format $d <- src format $s');
    }
  });

  test('overlapping in-place conversions read like upstream', () {
    const int w = 300;
    const int h = 3;
    int seed = 1000;
    for (final (
          int d,
          int s,
          BLFormatInfo di,
          BLFormatInfo si,
          BLPixelConverter cvt
        ) in pairs) {
      // Multi-step converters read whole rows into their intermediate buffer
      // first (as upstream) and the raw copy moves whole rows (memmove).
      if ((cvt.internalFlags & BLPixelConverterInternalFlags.kMultiStep) != 0 ||
          cvt.convertFunc == blConvertCopy) {
        continue;
      }
      final int step = _step(si);
      final int dstStepBytes = step * di.depth ~/ 8;
      final int srcStepBytes = si.depth >= 8 ? si.depth ~/ 8 : 1;
      final int stride = up.bytesPerLine(di, w) > up.bytesPerLine(si, w)
          ? up.bytesPerLine(di, w)
          : up.bytesPerLine(si, w);

      // Source behind, at and ahead of the destination.
      for (final int shift in <int>[-7, -1, 0, 1, 2, 3, 5, 64]) {
        final int dstIndex = shift < 0 ? 0 : shift;
        final int srcIndex = shift < 0 ? -shift : 0;
        final int size = stride * h + 80;

        final Uint8List init = Uint8List(size);
        final up.Lcg r = up.Lcg(seed++);
        for (int i = 0; i < size; i++) {
          init[i] = r.byte();
        }

        final Uint8List actual = Uint8List.fromList(init);
        cvt.convertRect(
            actual, dstIndex, stride, actual, srcIndex, stride, w, h);

        // Upstream reads each pixel (each source byte of indexed formats)
        // right before storing it.
        final Uint8List expected = Uint8List.fromList(init);
        for (int y = 0; y < h; y++) {
          for (int x = 0; x < w; x += step) {
            final int n = w - x < step ? w - x : step;
            cvt.convertRect(
                expected,
                dstIndex + y * stride + (x ~/ step) * dstStepBytes,
                0,
                expected,
                srcIndex + y * stride + (x ~/ step) * srcStepBytes,
                0,
                n,
                1);
          }
        }

        expect(actual, expected,
            reason: 'dst format $d <- src format $s, shift $shift');
      }
    }
  });

  test('RGB24 fast path (8-bit components) equals the generic formula', () {
    // The port converts 24-bit sources with 8-bit components at bit 8 (G)
    // and 0/16 (R/B) with a shortcut; every component permutation and byte
    // order is compared with the definition of the conversion.
    const List<List<int>> shifts = <List<int>>[
      <int>[16, 8, 0], <int>[0, 8, 16], <int>[8, 16, 0], //
      <int>[8, 0, 16], <int>[16, 0, 8], <int>[0, 16, 8],
    ];
    const int w = 1100;
    final up.Lcg r = up.Lcg(77);
    final Uint8List src = Uint8List(w * 3);
    for (int i = 0; i < src.length; i++) {
      src[i] = r.byte();
    }
    for (final List<int> sh in shifts) {
      for (final bool bs in <bool>[false, true]) {
        final BLFormatInfo si = BLFormatInfo.of(
            24,
            BLFormatFlags.kRGB | (bs ? BLFormatFlags.kByteSwap : 0),
            <int>[8, 8, 8, 0],
            <int>[sh[0], sh[1], sh[2], 0]);
        for (final int df in <int>[BLFormat.kXRGB32, BLFormat.kPRGB32]) {
          final BLPixelConverter cvt = BLPixelConverter();
          expect(cvt.create(blFormatInfo[df], si), BLResultCode.kSuccess);
          final Uint8List dst = Uint8List(w * 4);
          cvt.convertRect(dst, 0, 0, src, 0, 0, w, 1);
          final ByteData dbd = ByteData.sublistView(dst);
          for (int x = 0; x < w; x++) {
            final int b0 = src[x * 3], b1 = src[x * 3 + 1], b2 = src[x * 3 + 2];
            final int pix =
                bs ? (b0 << 16) | (b1 << 8) | b2 : b0 | (b1 << 8) | (b2 << 16);
            final int expected = 0xFF000000 |
                (((pix >> sh[0]) & 0xFF) << 16) |
                (((pix >> sh[1]) & 0xFF) << 8) |
                ((pix >> sh[2]) & 0xFF);
            expect(dbd.getUint32(x * 4, Endian.little), expected,
                reason: 'shifts $sh byte swap $bs format $df pixel $x');
          }
        }
      }
    }
  });
}
