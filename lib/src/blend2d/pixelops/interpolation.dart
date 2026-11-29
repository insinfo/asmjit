// Port of blend2d/pixelops/interpolation.cpp (gradient LUT interpolation).
//
// Upstream also has SSE2 and AVX2 versions of `interpolate_prgb32()`
// (interpolation_sse2.cpp, interpolation_avx2.cpp) which X86 builds select at
// runtime. They don't compute the same values as the generic version (they
// premultiply the interpolated 8-bit components with a different rounding
// and don't use `rgba32FromRgba64()`), so the port follows the generic code
// (what upstream uses on AArch64 and in builds without SIMD); the tests
// compare it with upstream's generic function.
//
// The LUTs are `Uint32List`s: PRGB32 tables hold one word per entry, PRGB64
// tables two words per entry (the low and the high half of the 64-bit pixel,
// i.e. the memory layout of a little-endian `uint64_t` array).
//
// The upstream functions jump around with `goto SolidInit` / `SolidLoop`;
// the port keeps the same order of operations with a small state variable.

import 'dart:typed_data';

import '../core/gradient.dart' show BLGradientStop;
import '../support/math.dart';
import 'scalar.dart';

const int _kLoopHead = 0;
const int _kSolidInit = 1;
const int _kSolidLoop = 2;

/// `RgbaInternal::rgba32FromRgba64()`.
@pragma('vm:prefer-inline')
int _rgba32FromRgba64(int v) =>
    (((v >>> 56) & 0xFF) << 24) |
    (((v >>> 40) & 0xFF) << 16) |
    (((v >>> 24) & 0xFF) << 8) |
    ((v >>> 8) & 0xFF);

/// `bl::PixelOps::Interpolation::interpolate_prgb32()`.
void interpolatePrgb32(
    Uint32List dPtr, int dSize, List<BLGradientStop> sPtr, int sSize) {
  assert(dSize > 0);
  assert(sSize > 0);

  int dSpanPtr = 0;
  int i = dSize;

  int c0 = _rgba32FromRgba64(sPtr[0].rgba.value);
  int c1 = c0;

  int p0 = 0;
  int p1;

  int sIndex = 0;
  final int dSizeM1 = dSize - 1;
  final double fWidth = (dSizeM1 << 8).toSigned(32).toDouble();

  int cp = PixelOpsScalar.cvtPrgb32_8888FromArgb32_8888(c0);
  final int cpFirst = cp;

  int mode = sSize == 1 ? _kSolidLoop : _kLoopHead;

  for (;;) {
    if (mode == _kLoopHead) {
      c1 = _rgba32FromRgba64(sPtr[sIndex].rgba.value);
      p1 = Math.roundToInt(sPtr[sIndex].offset * fWidth) & 0xFFFFFFFF;

      dSpanPtr = p0 >>> 8;
      i = ((p1 >>> 8) - (p0 >>> 8)) & 0xFFFFFFFF;

      if (i == 0) c0 = c1;

      p0 = p1;
      i = (i + 1) & 0xFFFFFFFF;
      mode = _kSolidInit;
    }

    if (mode == _kSolidInit) {
      cp = PixelOpsScalar.cvtPrgb32_8888FromArgb32_8888(c0);
      mode = c0 == c1 ? _kSolidLoop : _kLoopHead;
    }

    if (mode == _kSolidLoop) {
      do {
        dPtr[dSpanPtr] = cp;
        dSpanPtr++;
      } while (--i != 0);
    } else {
      dPtr[dSpanPtr] = cp;
      dSpanPtr++;

      if (--i != 0) {
        const int kShift = 23;
        const int kMask = 0xFF << kShift;

        int rPos = (c0 << 7) & kMask;
        int gPos = (c0 << 15) & kMask;
        int bPos = (c0 << 23) & kMask;

        int rInc = (c1 << 7) & kMask;
        int gInc = (c1 << 15) & kMask;
        int bInc = (c1 << 23) & kMask;

        rInc = ((rInc - rPos).toSigned(32) ~/ i) & 0xFFFFFFFF;
        gInc = ((gInc - gPos).toSigned(32) ~/ i) & 0xFFFFFFFF;
        bInc = ((bInc - bPos).toSigned(32) ~/ i) & 0xFFFFFFFF;

        rPos += 1 << (kShift - 1);
        gPos += 1 << (kShift - 1);
        bPos += 1 << (kShift - 1);

        if (((c0 & c1) & 0xFFFFFFFF) >= 0xFF000000) {
          // Both fully opaque, no need to premultiply.
          do {
            rPos = (rPos + rInc) & 0xFFFFFFFF;
            gPos = (gPos + gInc) & 0xFFFFFFFF;
            bPos = (bPos + bInc) & 0xFFFFFFFF;

            cp = 0xFF000000 +
                ((rPos & kMask) >>> 7) +
                ((gPos & kMask) >>> 15) +
                ((bPos & kMask) >>> 23);

            dPtr[dSpanPtr] = cp;
            dSpanPtr++;
          } while (--i != 0);
        } else {
          // One or both having alpha, have to be premultiplied.
          int aPos = (c0 >>> 1) & kMask;
          int aInc = (c1 >>> 1) & kMask;

          aInc = ((aInc - aPos).toSigned(32) ~/ i) & 0xFFFFFFFF;
          aPos += 1 << (kShift - 1);

          do {
            aPos = (aPos + aInc) & 0xFFFFFFFF;
            rPos = (rPos + rInc) & 0xFFFFFFFF;
            gPos = (gPos + gInc) & 0xFFFFFFFF;
            bPos = (bPos + bInc) & 0xFFFFFFFF;

            // `cp` contains red/blue components combined.
            int ca;
            int cg;
            cp = ((bPos & kMask) >>> 23) + ((rPos & kMask) >>> 7);
            ca = (aPos & kMask) >>> 23;
            cg = (gPos & kMask) >>> 23;

            cp = (cp * ca + 0x00800080) & 0xFFFFFFFF;
            cg = (cg * ca + 0x00000080) & 0xFFFFFFFF;
            ca = (ca << 24) & 0xFFFFFFFF;

            cp = (((cp + ((cp & 0xFF00FF00) >>> 8)) & 0xFF00FF00) >>> 8);
            cg = ((cg + ((cg & 0xFF00FF00) >>> 8)) & 0xFF00FF00);

            cp = (cp + cg + ca) & 0xFFFFFFFF;

            dPtr[dSpanPtr] = cp;
            dSpanPtr++;
          } while (--i != 0);
        }
      }

      c0 = c1;
    }

    if (++sIndex < sSize) {
      mode = _kLoopHead;
      continue;
    }

    // The last stop doesn't have to end at 1.0, in such case the remaining
    // space is filled by the last color stop (premultiplied). We jump to the
    // main loop instead of filling the buffer here.
    i = dSizeM1 + 1 - dSpanPtr;
    if (i != 0) {
      mode = _kSolidInit;
      continue;
    }
    break;
  }

  // The first pixel has to be always set to the first stop's color. The main
  // loop always honors the last color value of the stop colliding with the
  // previous offset index - for example if multiple stops have the same
  // offset [0.0] the first pixel will be the last stop's color. This is
  // easier to fix here as we don't need extra conditions in the main loop.
  dPtr[0] = cpFirst;
}

/// `bl::PixelOps::Interpolation::interpolate_prgb64()` - [dPtr] receives
/// `2 * dSize` words (low, high half of each 64-bit pixel).
void interpolatePrgb64(
    Uint32List dPtr, int dSize, List<BLGradientStop> sPtr, int sSize) {
  assert(dSize > 0);
  assert(sSize > 0);

  int dSpanPtr = 0;
  int i = dSize;

  int c0 = sPtr[0].rgba.value;
  int c1 = c0;

  int p0 = 0;
  int p1;

  int sIndex = 0;
  final int dSizeM1 = dSize - 1;
  final double fWidth = (dSizeM1 << 8).toSigned(32).toDouble();

  int cp = PixelOpsScalar.cvtPrgb64_8888FromArgb64_8888(c0);
  final int cpFirst = cp;

  int mode = sSize == 1 ? _kSolidLoop : _kLoopHead;

  for (;;) {
    if (mode == _kLoopHead) {
      c1 = sPtr[sIndex].rgba.value;
      p1 = Math.roundToInt(sPtr[sIndex].offset * fWidth) & 0xFFFFFFFF;

      dSpanPtr = p0 >>> 8;
      i = ((p1 >>> 8) - (p0 >>> 8)) & 0xFFFFFFFF;

      if (i == 0) c0 = c1;

      p0 = p1;
      i = (i + 1) & 0xFFFFFFFF;
      mode = _kSolidInit;
    }

    if (mode == _kSolidInit) {
      cp = PixelOpsScalar.cvtPrgb64_8888FromArgb64_8888(c0);
      mode = c0 == c1 ? _kSolidLoop : _kLoopHead;
    }

    if (mode == _kSolidLoop) {
      do {
        dPtr[dSpanPtr * 2] = cp & 0xFFFFFFFF;
        dPtr[dSpanPtr * 2 + 1] = cp >>> 32;
        dSpanPtr++;
      } while (--i != 0);
    } else {
      dPtr[dSpanPtr * 2] = cp & 0xFFFFFFFF;
      dPtr[dSpanPtr * 2 + 1] = cp >>> 32;
      dSpanPtr++;

      if (--i != 0) {
        const int kShift = 15;
        const int kMask = 0xFFFF << kShift;

        int rPos = (c0 >>> (32 - kShift)) & kMask;
        int gPos = (c0 >>> (16 - kShift)) & kMask;
        int bPos = (c0 << (0 + kShift)) & kMask;

        int rInc = (c1 >>> (32 - kShift)) & kMask;
        int gInc = (c1 >>> (16 - kShift)) & kMask;
        int bInc = (c1 << (0 + kShift)) & kMask;

        rInc = ((rInc - rPos).toSigned(32) ~/ i) & 0xFFFFFFFF;
        gInc = ((gInc - gPos).toSigned(32) ~/ i) & 0xFFFFFFFF;
        bInc = ((bInc - bPos).toSigned(32) ~/ i) & 0xFFFFFFFF;

        rPos += 1 << (kShift - 1);
        gPos += 1 << (kShift - 1);
        bPos += 1 << (kShift - 1);

        if (((c0 & c1) >>> 48) == 0xFFFF) {
          // Both fully opaque, no need to premultiply.
          do {
            rPos = (rPos + rInc) & 0xFFFFFFFF;
            gPos = (gPos + gInc) & 0xFFFFFFFF;
            bPos = (bPos + bInc) & 0xFFFFFFFF;

            cp = ((rPos & kMask) << (32 - kShift)) |
                ((gPos & kMask) << (16 - kShift)) |
                ((bPos & kMask) >>> (0 + kShift)) |
                (0xFFFF << 48);

            dPtr[dSpanPtr * 2] = cp & 0xFFFFFFFF;
            dPtr[dSpanPtr * 2 + 1] = cp >>> 32;
            dSpanPtr++;
          } while (--i != 0);
        } else {
          // One or both having alpha, have to be premultiplied.
          int aPos = (c0 >>> (48 - kShift)) & kMask;
          int aInc = (c1 >>> (48 - kShift)) & kMask;

          aInc = ((aInc - aPos).toSigned(32) ~/ i) & 0xFFFFFFFF;
          aPos += 1 << (kShift - 1);

          do {
            aPos = (aPos + aInc) & 0xFFFFFFFF;
            rPos = (rPos + rInc) & 0xFFFFFFFF;
            gPos = (gPos + gInc) & 0xFFFFFFFF;
            bPos = (bPos + bInc) & 0xFFFFFFFF;

            final int ca = aPos >>> kShift;
            final int cr = PixelOpsScalar.udiv65535((rPos >>> kShift) * ca);
            final int cg = PixelOpsScalar.udiv65535((gPos >>> kShift) * ca);
            final int cb = PixelOpsScalar.udiv65535((bPos >>> kShift) * ca);

            // `RgbaInternal::packRgba64(cr, cg, cb, ca)`.
            dPtr[dSpanPtr * 2] = ((cg << 16) | cb) & 0xFFFFFFFF;
            dPtr[dSpanPtr * 2 + 1] = ((ca << 16) | cr) & 0xFFFFFFFF;
            dSpanPtr++;
          } while (--i != 0);
        }
      }

      c0 = c1;
    }

    if (++sIndex < sSize) {
      mode = _kLoopHead;
      continue;
    }

    // The last stop doesn't have to end at 1.0, in such case the remaining
    // space is filled by the last color stop (premultiplied). We jump to the
    // main loop instead of filling the buffer here.
    i = dSizeM1 + 1 - dSpanPtr;
    if (i != 0) {
      mode = _kSolidInit;
      continue;
    }
    break;
  }

  // The first pixel has to be always set to the first stop's color (see
  // [interpolatePrgb32]).
  dPtr[0] = cpFirst & 0xFFFFFFFF;
  dPtr[1] = cpFirst >>> 32;
}
