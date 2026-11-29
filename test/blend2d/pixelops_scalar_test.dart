// Port of blend2d/pixelops/scalar_test.cpp (the last test runs 1M instead
// of 10M iterations to keep the suite fast on emulated CI hosts).

import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/pixelops/scalar.dart';
import 'package:test/test.dart';

void main() {
  test('bl::PixelOps::Scalar::udiv255()', () {
    for (int i = 0; i < 255 * 255; i++) {
      final int result = PixelOpsScalar.udiv255(i);
      final int j = i + 128;

      // This version doesn't overflow 16 bits.
      final int expected = (j + (j >> 8)) >> 8;
      expect(result, expected, reason: 'udiv255($i)');
    }
  });

  test('cvt_xrgb32_0888_from_xrgb16_0555', () {
    for (int c = 0; c <= 0xFFFF; c++) {
      final int r = ((c >> 10) & 0x1F) << 3;
      final int g = ((c >> 5) & 0x1F) << 3;
      final int b = (c & 0x1F) << 3;

      final int result = PixelOpsScalar.cvtXrgb32_0888FromXrgb16_0555(c);
      final int expected = RgbaInternal.packRgba32(
          r + (r >> 5), g + (g >> 5), b + (b >> 5), 0xFF);
      if (result != expected) expect(result, expected, reason: '$c');
    }
  });

  test('cvt_xrgb32_0888_from_xrgb16_0565', () {
    for (int c = 0; c <= 0xFFFF; c++) {
      final int r = ((c >> 11) & 0x1F) << 3;
      final int g = ((c >> 5) & 0x3F) << 2;
      final int b = (c & 0x1F) << 3;

      final int result = PixelOpsScalar.cvtXrgb32_0888FromXrgb16_0565(c);
      final int expected = RgbaInternal.packRgba32(
          r + (r >> 5), g + (g >> 6), b + (b >> 5), 0xFF);
      if (result != expected) expect(result, expected, reason: '$c');
    }
  });

  test('cvt_argb32_8888_from_argb16_4444', () {
    for (int c = 0; c <= 0xFFFF; c++) {
      final int a = ((c >> 12) & 0xF) * 0x11;
      final int r = ((c >> 8) & 0xF) * 0x11;
      final int g = ((c >> 4) & 0xF) * 0x11;
      final int b = (c & 0xF) * 0x11;

      final int result = PixelOpsScalar.cvtArgb32_8888FromArgb16_4444(c);
      final int expected = RgbaInternal.packRgba32(r, g, b, a);
      if (result != expected) expect(result, expected, reason: '$c');
    }
  });

  test('cvt_prgb32_8888_from_argb32_8888', () {
    int c = 0;
    for (int i = 0; i < 1000000; i++) {
      final int a = (c >> 24) & 0xFF;
      final int r = (c >> 16) & 0xFF;
      final int g = (c >> 8) & 0xFF;
      final int b = c & 0xFF;

      final int result = PixelOpsScalar.cvtPrgb32_8888FromArgb32_8888(c);
      final int expected = RgbaInternal.packRgba32(
          PixelOpsScalar.udiv255(r * a),
          PixelOpsScalar.udiv255(g * a),
          PixelOpsScalar.udiv255(b * a),
          a);
      if (result != expected) expect(result, expected, reason: '$c');

      c = (c + 7919) & 0xFFFFFFFF;
    }
  });
}
