// Tests of core/format.dart (upstream has no format_test.cpp; the full
// comparison with upstream is in pixels_upstream_test.dart).

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:test/test.dart';

void main() {
  test('bl_format_info table', () {
    expect(blFormatInfo.length, FormatExt.kMaxValue + 1);
    final BLFormatInfo prgb = blFormatInfo[BLFormat.kPRGB32];
    expect(prgb.depth, 32);
    expect(
        prgb.flags,
        BLFormatFlags.kRGBA |
            BLFormatFlags.kPremultiplied |
            BLFormatFlags.kByteAligned);
    expect(prgb.sizes, <int>[8, 8, 8, 8]);
    expect(prgb.shifts, <int>[16, 8, 0, 24]);
    expect(blFormatInfo[FormatExt.kFRGB32].flags & FormatFlagsExt.kFullAlpha,
        FormatFlagsExt.kFullAlpha);
    expect(blFormatInfo[BLFormat.kA8].sizes, <int>[0, 0, 0, 8]);
  });

  test('BLFormatInfo::query()', () {
    final BLFormatInfo fi = BLFormatInfo(1, 2);
    expect(fi.query(BLFormat.kXRGB32), BLResultCode.kSuccess);
    expect(fi, blFormatInfo[BLFormat.kXRGB32]);
    expect(fi.query(BLFormat.kNone), BLResultCode.kErrorInvalidValue);
    expect(fi.depth, 0);
    expect(fi.query(4), BLResultCode.kErrorInvalidValue);
  });

  test('BLFormatInfo::sanitize()', () {
    // RGB565 is not byte aligned and has no undefined bits.
    final BLFormatInfo rgb565 = BLFormatInfo.of(
        16, BLFormatFlags.kRGB, <int>[5, 6, 5, 0], <int>[11, 5, 0, 0]);
    expect(rgb565.sanitize(), BLResultCode.kSuccess);
    expect(rgb565.flags, BLFormatFlags.kRGB);

    // XRGB1555 has an undefined bit.
    final BLFormatInfo xrgb1555 = BLFormatInfo.of(
        16, BLFormatFlags.kRGB, <int>[5, 5, 5, 0], <int>[10, 5, 0, 0]);
    expect(xrgb1555.sanitize(), BLResultCode.kSuccess);
    expect(xrgb1555.flags, BLFormatFlags.kRGB | BLFormatFlags.kUndefinedBits);

    // Byte swapped formats without masks crossing bytes use host order.
    final BLFormatInfo rgb24be = BLFormatInfo.of(
        24,
        BLFormatFlags.kRGB | BLFormatFlags.kBE,
        <int>[8, 8, 8, 0],
        <int>[16, 8, 0, 0]);
    expect(rgb24be.sanitize(), BLResultCode.kSuccess);
    expect(rgb24be.flags, BLFormatFlags.kRGB | BLFormatFlags.kByteAligned);
    expect(rgb24be.shifts, <int>[0, 8, 16, 0]);

    // Premultiplied flag is removed from formats without alpha.
    final BLFormatInfo xrgb = BLFormatInfo.of(
        32,
        BLFormatFlags.kRGB | BLFormatFlags.kPremultiplied,
        <int>[8, 8, 8, 0],
        <int>[16, 8, 0, 0]);
    expect(xrgb.sanitize(), BLResultCode.kSuccess);
    expect(xrgb.flags, blFormatInfo[BLFormat.kXRGB32].flags);

    // Invalid: missing component, overlap without LUM, bad depth, size > 16.
    expect(
        BLFormatInfo.of(
                32, BLFormatFlags.kRGBA, <int>[8, 8, 8, 0], <int>[16, 8, 0, 0])
            .sanitize(),
        BLResultCode.kErrorInvalidValue);
    expect(
        BLFormatInfo.of(
                32, BLFormatFlags.kRGB, <int>[8, 8, 8, 0], <int>[0, 0, 0, 0])
            .sanitize(),
        BLResultCode.kErrorInvalidValue);
    expect(
        BLFormatInfo.of(
                12, BLFormatFlags.kRGB, <int>[4, 4, 4, 0], <int>[8, 4, 0, 0])
            .sanitize(),
        BLResultCode.kErrorInvalidValue);
    expect(
        BLFormatInfo.of(
                32, BLFormatFlags.kRGB, <int>[17, 8, 7, 0], <int>[15, 7, 0, 0])
            .sanitize(),
        BLResultCode.kErrorInvalidValue);

    // LUM formats must overlap and have equal RGB layouts.
    expect(
        BLFormatInfo.of(
                8, BLFormatFlags.kLUM, <int>[8, 8, 8, 0], <int>[0, 0, 0, 0])
            .sanitize(),
        BLResultCode.kSuccess);
    expect(
        BLFormatInfo.of(
                8, BLFormatFlags.kLUM, <int>[8, 8, 4, 0], <int>[0, 0, 0, 0])
            .sanitize(),
        BLResultCode.kErrorInvalidValue);

    // Indexed formats require a palette and depth <= 8.
    expect(
        BLFormatInfo.indexed(8, BLFormatFlags.kRGB, Uint32List(256)).sanitize(),
        BLResultCode.kSuccess);
    expect(
        BLFormatInfo(8, BLFormatFlags.kRGB | BLFormatFlags.kIndexed).sanitize(),
        BLResultCode.kErrorInvalidValue);
    expect(
        BLFormatInfo.indexed(16, BLFormatFlags.kRGB, Uint32List(256))
            .sanitize(),
        BLResultCode.kErrorInvalidValue);
  });

  test('FormatInternal helpers', () {
    final BLFormatInfo fi = BLFormatInfo();
    FormatInternal.assignAbsoluteMasks(
        fi, <int>[0x0000F800, 0x000007E0, 0x0000001F, 0xFFFF0000]);
    expect(fi.sizes, <int>[5, 6, 5, 16]);
    expect(fi.shifts, <int>[11, 5, 0, 16]);

    FormatInternal.assignAbsoluteMasks(fi, <int>[0xFFFFFFFF, 0, 0, 0]);
    expect(fi.sizes, <int>[32, 0, 0, 0]);
    expect(fi.shifts, <int>[0, 0, 0, 0]);

    expect(
        FormatInternal.hasSameRgbLayout(
            blFormatInfo[BLFormat.kPRGB32], blFormatInfo[BLFormat.kXRGB32]),
        isTrue);
    expect(
        FormatInternal.hasSameAlphaLayout(
            blFormatInfo[BLFormat.kPRGB32], blFormatInfo[BLFormat.kXRGB32]),
        isFalse);
    expect(
        FormatInternal.makeFlagsStatic(FormatExt.kZERO64),
        FormatFlagsExt.kRGBA |
            FormatFlagsExt.kByteAligned |
            FormatFlagsExt.kUndefinedBits |
            FormatFlagsExt.kZeroAlpha);
  });
}
