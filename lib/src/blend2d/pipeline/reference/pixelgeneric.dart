// Port of blend2d/pipeline/reference/pixelgeneric_p.h (`Pixel::P8_Alpha`,
// `Pixel::U8_Alpha`, `Pixel::P32_8888`, `Pixel::U32_8888`, `FormatMetadata`,
// `PixelTypeToFormat` and `PixelIO`).
//
// Upstream's pixel types are tiny structs with operator overloads; the port
// spells the same arithmetic out on Dart ints (the hot loops inline these
// helpers):
//
// - `P32_A8R8G8B8` is a packed 32-bit `0xAARRGGBB` value.
// - `U32_A8R8G8B8` (unpacked to 16 bits per component) is the 32-bit
//   upstream variant: two words, `u20` (`[.2.0]`, i.e. `0x00RR00BB` style
//   lanes) and `u31` (`[.3.1]`, `0x00AA00GG`). The 64-bit variant (`u3120`)
//   computes the same values: no operation of the reference pipeline
//   carries out of a 16-bit lane (the largest lane value is
//   `255 * 257 = 65535`, reached by the FxFy fetcher whose four weights sum
//   to at most 257).
// - `P8_Alpha` / `U8_Alpha` are plain ints (`uint8_t` / `uint16_t`
//   semantics, the results are masked like upstream).
//
// Fetchers always produce `P32_A8R8G8B8` pixels in the port. When the
// destination pixel type is `P8_Alpha` (A8 destination) the compositor takes
// the alpha byte (`p >>> 24`), which equals what upstream's `P8_Alpha`
// instantiation of the same fetcher computes: `PixelIO<P8_Alpha, F>::fetch()`
// is the alpha of `PixelIO<P32_A8R8G8B8, F>::fetch()` for every source
// format (`>> 24` of PRGB32, `0xFF` for XRGB32/FRGB32, the byte itself for
// A8), `make(r, g, b, a)` is `a`, and the interpolating fetchers perform the
// same per-lane operations on the alpha lane.

import 'dart:typed_data';

import '../../core/format.dart';

/// `Pixel::Type`.
abstract final class PixelType {
  static const int kRGBA = 0;
  static const int kRGBAPremultiplied = 1;
  static const int kRGB = 2;
  static const int kAlpha = 3;
}

/// `Pixel::Component`.
abstract final class PixelComponent {
  static const int kR = 0;
  static const int kG = 1;
  static const int kB = 2;
  static const int kA = 3;
  static const int kX = 0xFF;
}

/// `Pixel::Repeat::u16x2()`.
@pragma('vm:prefer-inline')
int repeatU16x2(int v) => (v | (v << 16)) & 0xFFFFFFFF;

/// `FormatMetadata<format>`.
abstract final class FormatMetadata {
  /// `kHasAlpha`.
  static bool hasAlpha(int format) => format != FormatExt.kXRGB32;

  /// `kHasRGB`.
  static bool hasRGB(int format) => format != FormatExt.kA8;

  /// `kIsPremultiplied`.
  static bool isPremultiplied(int format) =>
      format == FormatExt.kPRGB32 ||
      format == FormatExt.kFRGB32 ||
      format == FormatExt.kZERO32;

  /// `kBPP`.
  static int bpp(int format) => format == FormatExt.kA8 ? 1 : 4;
}

// P32_A8R8G8B8 / U32_A8R8G8B8 (32-bit unpacked variant)
// =====================================================

/// `P32_8888::unpack()` - the `u20` word (`p & 0x00FF00FF`).
@pragma('vm:prefer-inline')
int p32UnpackRB(int p) => p & 0x00FF00FF;

/// `P32_8888::unpack()` - the `u31` word (`(p >> 8) & 0x00FF00FF`).
@pragma('vm:prefer-inline')
int p32UnpackAG(int p) => (p >>> 8) & 0x00FF00FF;

/// `U32_8888::pack()` (`u20 | (u31 << 8)`).
@pragma('vm:prefer-inline')
int u32Pack(int rb, int ag) => (rb | (ag << 8)) & 0xFFFFFFFF;

/// `U32_8888::div255()` of one unpacked word.
@pragma('vm:prefer-inline')
int u32Div255(int x) {
  final int u = x + 0x00800080;
  return ((u + ((u >>> 8) & 0x00FF00FF)) >>> 8) & 0x00FF00FF;
}

/// `U32_8888::div256()` of one unpacked word.
@pragma('vm:prefer-inline')
int u32Div256(int x) => (x >>> 8) & 0x00FF00FF;

/// `U32_8888::addus8()` of one unpacked word.
@pragma('vm:prefer-inline')
int u32Addus8(int a, int b) {
  final int val = (a + b) & 0xFFFFFFFF;
  final int msk = ((val >>> 8) & 0x00010001) * 0xFF;
  return (val | msk) & 0x00FF00FF;
}

// U8_Alpha
// ========

/// `U8_Alpha::div255()`.
@pragma('vm:prefer-inline')
int u8Div255(int x) {
  final int u = (x + 0x80) & 0xFFFF;
  return (((u + ((u >>> 8) & 0xFF)) & 0xFFFF) >>> 8) & 0xFF;
}

/// `U8_Alpha::div256()`.
@pragma('vm:prefer-inline')
int u8Div256(int x) => (x >>> 8) & 0xFF;

/// `U8_Alpha::addus8()`.
@pragma('vm:prefer-inline')
int u8Addus8(int a, int b) {
  final int val = (a + b) & 0xFFFF;
  final int msk = (((val >>> 8) & 0x1) * 0xFF) & 0xFFFF;
  return (val | msk) & 0xFF;
}

// PixelIO
// =======

/// `PixelIO<P32_A8R8G8B8, kPRGB32>::make()` (also `kXRGB32` forces alpha).
@pragma('vm:prefer-inline')
int pixelIOMakeP32(int r, int g, int b, int a) =>
    ((a << 24) | (r << 16) | (g << 8) | b) & 0xFFFFFFFF;

/// Source pixel kinds of `PixelIO<P32_A8R8G8B8, kFormat>::fetch()`.
abstract final class PixelIOKind {
  /// PRGB32 / FRGB32 / ZERO32: `*(uint32_t*)src`.
  static const int kPRGB32 = 0;

  /// XRGB32: `*(uint32_t*)src | 0xFF000000`.
  static const int kXRGB32 = 1;

  /// A8: `*(uint8_t*)src * 0x01010101`.
  static const int kA8 = 2;

  static int fromFormat(int format) {
    switch (format) {
      case FormatExt.kXRGB32:
        return kXRGB32;
      case FormatExt.kA8:
        return kA8;
      default:
        return kPRGB32;
    }
  }
}

/// `PixelIO<P32_A8R8G8B8, kFormat>::fetch(src)` where [kind] is a
/// [PixelIOKind].
@pragma('vm:prefer-inline')
int pixelIOFetchP32(int kind, ByteData bd, Uint8List u8, int index) {
  if (kind == PixelIOKind.kA8) return u8[index] * 0x01010101;
  final int v = bd.getUint32(index, Endian.little);
  return kind == PixelIOKind.kXRGB32 ? (v | 0xFF000000) : v;
}
