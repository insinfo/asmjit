// Port of blend2d/pixelops/scalar_p.h (`bl::PixelOps::Scalar`).
//
// Upstream has SIMD variants of `cvt_prgb32_8888_from_argb32_8888()` and
// `cvt_prgb64_8888_from_argb64_8888()` (SSE2 / X86); they compute the same
// values as the scalar code (`div255` and `div65535` are exact for the
// products involved), so the port only has the scalar version. Values are
// unsigned 32-bit (or 64-bit two's complement) Dart ints.

import '../tables/tables.dart';

/// `bl::PixelOps::Scalar`.
abstract final class PixelOpsScalar {
  // Scalar Pixel Utilities
  // ----------------------

  /// `neg255(x)`.
  @pragma('vm:prefer-inline')
  static int neg255(int x) => x ^ 0xFF;

  /// `udiv255(x)` - integer division by 255 with correct rounding.
  @pragma('vm:prefer-inline')
  static int udiv255(int x) => (((x + 0x80) * 0x101) & 0xFFFFFFFF) >>> 16;

  /// `udiv65535(x)`.
  @pragma('vm:prefer-inline')
  static int udiv65535(int x) {
    final int t = (x + 0x8000) & 0xFFFFFFFF;
    return ((t + (t >>> 16)) & 0xFFFFFFFF) >>> 16;
  }

  /// `udiv65535_packed(x)`.
  static int udiv65535Packed(int x) {
    const int kHalfPacked = 0x0000800000008000;
    const int kMaskPacked = 0x0000FFFF0000FFFF;

    final int t = x + kHalfPacked;
    return ((t + ((t >>> 16) & kMaskPacked)) >>> 16) & kMaskPacked;
  }

  /// `unpremultiply_rgb_8bit(r, g, b, a)` - returns `[r, g, b]`.
  static List<int> unpremultiplyRgb8Bit(int r, int g, int b, int a) {
    final int recip = commonTable.unpremultiplyRcp[a];
    return <int>[
      ((r * recip + 0x8000) & 0xFFFFFFFF) >>> 16,
      ((g * recip + 0x8000) & 0xFFFFFFFF) >>> 16,
      ((b * recip + 0x8000) & 0xFFFFFFFF) >>> 16,
    ];
  }

  // Scalar Pixel Conversion
  // -----------------------

  /// `cvt_xrgb32_0888_from_xrgb16_0555(src)`.
  static int cvtXrgb32_0888FromXrgb16_0555(int src) {
    int t0 = src & 0xFFFFFFFF; // [00000000] [00000000] [XRRRRRGG] [GGGBBBBB]
    int t1;
    int t2;

    t0 = (t0 * 0x00080008) &
        0xFFFFFFFF; // [RRRGGGGG] [BBBBBXRR] [RRRGGGGG] [BBBBB000]
    t0 = t0 &
        0x1F03E0F8; //                [000GGGGG] [000000RR] [RRR00000] [BBBBB000]
    t0 = t0 |
        (t0 >>>
            5); //                [000GGGGG] [GGGGG0RR] [RRRRRRRR] [BBBBBBBB]

    t1 = t0 >>>
        13; //                      [00000000] [00000000] [GGGGGGGG] [GG0RRRRR]
    t2 = (t0 << 6) &
        0xFFFFFFFF; //         [GGGGGGG0] [RRRRRRRR] [RRBBBBBB] [BB000000]

    t0 &=
        0x000000FF; //                    [00000000] [00000000] [00000000] [BBBBBBBB]
    t1 &=
        0x0000FF00; //                    [00000000] [00000000] [GGGGGGGG] [00000000]
    t2 &=
        0x00FF0000; //                    [00000000] [RRRRRRRR] [00000000] [00000000]

    return 0xFF000000 | t0 | t1 | t2;
  }

  /// `cvt_xrgb32_0888_from_xrgb16_0565(src)`.
  static int cvtXrgb32_0888FromXrgb16_0565(int src) {
    int t0 = src & 0xFFFFFFFF; // [00000000] [00000000] [RRRRRGGG] [GGGBBBBB]
    int t1 = src & 0xFFFFFFFF;
    int t2;

    t0 = t0 & 0x0000F81F; // [00000000] [00000000] [RRRRR000] [000BBBBB]
    t1 = t1 & 0x000007E0; // [00000000] [00000000] [00000GGG] [GGG00000]

    t0 = t0 * 0x21; //       [00000000] [000RRRRR] [RRRRR0BB] [BBBBBBBB]
    t1 = t1 * 0x41; //       [00000000] [0000000G] [GGGGGGGG] [GGG00000]

    t2 = t0 << 3; //         [00000000] [RRRRRRRR] [RR0BBBBB] [BBBBB000]
    t0 = t0 >>> 2; //        [00000000] [00000RRR] [RRRRRRR0] [BBBBBBBB]
    t1 = t1 >>> 1; //        [00000000] [00000000] [GGGGGGGG] [GGGG0000]

    t0 = t0 & 0x000000FF; // [00000000] [00000000] [00000000] [BBBBBBBB]
    t1 = t1 & 0x0000FF00; // [00000000] [00000000] [GGGGGGGG] [00000000]
    t2 = t2 & 0x00FF0000; // [00000000] [RRRRRRRR] [00000000] [00000000]

    return 0xFF000000 | t0 | t1 | t2;
  }

  /// `cvt_argb32_8888_from_argb16_4444(src)`.
  static int cvtArgb32_8888FromArgb16_4444(int src) {
    int t0 = src & 0xFFFFFFFF; // [00000000] [00000000] [AAAARRRR] [GGGGBBBB]
    int t1;
    int t2;

    t1 = (t0 << 12) & 0xFFFFFFFF; // [0000AAAA] [RRRRGGGG] [BBBB0000] [00000000]
    t2 = (t0 << 4) & 0xFFFFFFFF; //  [00000000] [0000AAAA] [RRRRGGGG] [BBBB0000]

    t0 = t0 | t1; //                 [0000AAAA] [RRRRGGGG] [XXXXRRRR] [GGGGBBBB]
    t1 = (t2 << 4) & 0xFFFFFFFF; //  [00000000] [AAAARRRR] [GGGGBBBB] [00000000]

    t0 &= 0x0F00000F; //             [0000AAAA] [00000000] [00000000] [0000BBBB]
    t1 &= 0x000F0000; //             [00000000] [0000RRRR] [00000000] [00000000]
    t2 &= 0x00000F00; //             [00000000] [00000000] [0000GGGG] [00000000]

    t0 += t1; //                     [0000AAAA] [0000RRRR] [00000000] [0000BBBB]
    t0 += t2; //                     [0000AAAA] [0000RRRR] [0000GGGG] [0000BBBB]

    return (t0 * 0x11) &
        0xFFFFFFFF; // [AAAAAAAA] [RRRRRRRR] [GGGGGGGG] [BBBBBBBB]
  }

  /// `cvt_prgb32_8888_from_argb32_8888(val32, _a)`.
  @pragma('vm:prefer-inline')
  static int cvtPrgb32_8888FromArgb32_8888A(int val32, int a) {
    final int v = val32 | 0xFF000000;

    int rb = v & 0x00FF00FF;
    int ag = (v >>> 8) & 0x00FF00FF;

    rb = (rb * a + 0x00800080) & 0xFFFFFFFF;
    ag = (ag * a + 0x00800080) & 0xFFFFFFFF;

    rb = (rb + ((rb >>> 8) & 0x00FF00FF)) & 0xFF00FF00;
    ag = (ag + ((ag >>> 8) & 0x00FF00FF)) & 0xFF00FF00;

    return ag | (rb >>> 8);
  }

  /// `cvt_prgb32_8888_from_argb32_8888(val32)`.
  @pragma('vm:prefer-inline')
  static int cvtPrgb32_8888FromArgb32_8888(int val32) =>
      cvtPrgb32_8888FromArgb32_8888A(val32, (val32 & 0xFFFFFFFF) >>> 24);

  /// `cvt_argb32_8888_from_prgb32_8888(val32)`.
  static int cvtArgb32_8888FromPrgb32_8888(int val32) {
    final int a = (val32 >>> 24) & 0xFF;
    final int recip = commonTable.unpremultiplyRcp[a];
    final int r = (((val32 >>> 16) & 0xFF) * recip + 0x8000) >>> 16;
    final int g = (((val32 >>> 8) & 0xFF) * recip + 0x8000) >>> 16;
    final int b = ((val32 & 0xFF) * recip + 0x8000) >>> 16;
    return ((a << 24) | (r << 16) | (g << 8) | b) & 0xFFFFFFFF;
  }

  /// `cvt_abgr32_8888_from_prgb32_8888(val32)`.
  static int cvtAbgr32_8888FromPrgb32_8888(int val32) {
    final int a = (val32 >>> 24) & 0xFF;
    final int recip = commonTable.unpremultiplyRcp[a];
    final int r = (((val32 >>> 16) & 0xFF) * recip + 0x8000) >>> 16;
    final int g = (((val32 >>> 8) & 0xFF) * recip + 0x8000) >>> 16;
    final int b = ((val32 & 0xFF) * recip + 0x8000) >>> 16;
    return ((a << 24) | (b << 16) | (g << 8) | r) & 0xFFFFFFFF;
  }

  /// `cvt_prgb64_8888_from_argb64_8888(val64, _a)` (the 64-bit generic
  /// path; the X86 SIMD and the 32-bit paths compute the same value).
  static int cvtPrgb64_8888FromArgb64_8888A(int val64, int a) {
    final int rb = udiv65535Packed((val64 & 0x0000FFFF0000FFFF) * a);
    final int g = udiv65535(((val64 >>> 16) & 0xFFFF) * a);
    return (a << 48) | rb | (g << 16);
  }

  /// `cvt_prgb64_8888_from_argb64_8888(val64)`.
  static int cvtPrgb64_8888FromArgb64_8888(int val64) =>
      cvtPrgb64_8888FromArgb64_8888A(val64, val64 >>> 48);
}
