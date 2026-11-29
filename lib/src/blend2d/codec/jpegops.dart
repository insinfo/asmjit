// Port of blend2d/codec/jpegops_p.h and jpegops.cpp (JPEG IDCT, upsampling
// and YCbCr to RGB conversion).
//
// The JPEG codec is based on stb_image <https://github.com/nothings/stb>
// released into PUBLIC DOMAIN. Blend2D's JPEG codec can be distributed under
// Blend2D's ZLIB license or under STB's PUBLIC DOMAIN as well.
//
// Only the reference (scalar) functions are ported. Upstream x86 builds use
// `idct8_sse2()` and `rgb32_from_ycbcr8_sse2()` (jpegops_sse2.cpp) instead,
// see codec_jpeg_dump.cpp and test/blend2d/codec_jpeg_test.dart for how the
// outputs of both builds compare.
//
// The IDCT computes with C `int` (32-bit) arithmetic upstream, which wraps
// with corrupted coefficients; the port computes the same expressions with
// Dart integers (exact, the intermediate values stay far below 2^63) and
// truncates to 32 bits before every right shift and clamp, which gives the
// same results as the 32-bit wrapping arithmetic.

import 'dart:typed_data';

// Derived from jidctint's `jpeg_idct_islow`.
const int kIdctPrec = 12;

// `BL_JPEG_IDCT_FIXED(x)` = `int(double(x) * double(1 << 12) + 0.5)`
// (`BL_JPEG_IDCT_M_*` are the negated values), precomputed so that they are
// compile-time constants.
const int _kM_2_562915447 = -10498;
const int _kM_1_961570560 = -8035;
const int _kM_1_847759065 = -7568;
const int _kM_0_899976223 = -3686;
const int _kM_0_390180644 = -1598;
const int _kP_0_298631336 = 1223;
const int _kP_0_541196100 = 2217;
const int _kP_0_765366865 = 3135;
const int _kP_1_175875602 = 4816;
const int _kP_1_501321110 = 6149;
const int _kP_2_053119869 = 8410;
const int _kP_3_072711026 = 12586;

/// Keep 2 bits of extra precision for the intermediate results.
const int kIdctColNorm = kIdctPrec - 2;
const int _kIdctColBias = 1 << (kIdctColNorm - 1);

/// Consume 2 bits of an intermediate results precision and 3 bits that were
/// produced by `2 * sqrt(8)`. Also normalize to from `-128..127` to `0..255`.
const int kIdctRowNorm = kIdctPrec + 2 + 3;
const int _kIdctRowBias = (1 << (kIdctRowNorm - 1)) + (128 << kIdctRowNorm);

const int kYCbCrPrec = 12;

// `BL_JPEG_YCBCR_FIXED(x)` = `int(double(x) * double(1 << 12) + 0.5)`.
const int _kYCbCr_1_40200 = 5743;
const int _kYCbCr_0_71414 = 2925;
const int _kYCbCr_0_34414 = 1410;
const int _kYCbCr_1_77200 = 7258;

int _clampToByte(int x) => x < 0 ? 0 : (x > 255 ? 255 : x);

// bl::Jpeg::Opts - IDCT
// =====================

/// Temporary storage of [idct8] (`tmp_data[64]`).
final Int32List _idctTmp = Int32List(64);

/// `idct8()` - dequantizes and performs IDCT of the 8x8 block [src] at
/// [srcIndex] and stores clamped 8-bit results to [dst] at [dstIndex].
void idct8(Uint8List dst, int dstIndex, int dstStride, Int16List src,
    int srcIndex, Uint16List qTable) {
  final Int32List tmpData = _idctTmp;
  final int colBias = _kIdctColBias;
  final int rowBias = _kIdctRowBias;

  final int cP_0_541196100 = _kP_0_541196100;
  final int cM_1_847759065 = _kM_1_847759065;
  final int cP_0_765366865 = _kP_0_765366865;
  final int cP_1_175875602 = _kP_1_175875602;
  final int cP_0_298631336 = _kP_0_298631336;
  final int cP_2_053119869 = _kP_2_053119869;
  final int cP_3_072711026 = _kP_3_072711026;
  final int cP_1_501321110 = _kP_1_501321110;
  final int cM_0_899976223 = _kM_0_899976223;
  final int cM_2_562915447 = _kM_2_562915447;
  final int cM_1_961570560 = _kM_1_961570560;
  final int cM_0_390180644 = _kM_0_390180644;

  for (int i = 0; i < 8; i++) {
    final int s = srcIndex + i;

    // Avoid dequantizing and IDCTing zeros.
    if (src[s + 8] == 0 &&
        src[s + 16] == 0 &&
        src[s + 24] == 0 &&
        src[s + 32] == 0 &&
        src[s + 40] == 0 &&
        src[s + 48] == 0 &&
        src[s + 56] == 0) {
      final int dcTerm =
          ((src[s] * qTable[i]) << (kIdctPrec - kIdctColNorm)).toSigned(32);
      tmpData[i] = dcTerm;
      tmpData[i + 8] = dcTerm;
      tmpData[i + 16] = dcTerm;
      tmpData[i + 24] = dcTerm;
      tmpData[i + 32] = dcTerm;
      tmpData[i + 40] = dcTerm;
      tmpData[i + 48] = dcTerm;
      tmpData[i + 56] = dcTerm;
    } else {
      // BL_JPEG_IDCT_IDCT(s0..s7).
      final int s0 = src[s + 0] * qTable[i + 0];
      final int s1 = src[s + 8] * qTable[i + 8];
      final int s2 = src[s + 16] * qTable[i + 16];
      final int s3 = src[s + 24] * qTable[i + 24];
      final int s4 = src[s + 32] * qTable[i + 32];
      final int s5 = src[s + 40] * qTable[i + 40];
      final int s6 = src[s + 48] * qTable[i + 48];
      final int s7 = src[s + 56] * qTable[i + 56];

      int p1, p2, p3, p4, p5;
      int t0, t1, t2, t3;

      p2 = s2;
      p3 = s6;
      p1 = (p2 + p3) * cP_0_541196100;
      t2 = p3 * cM_1_847759065 + p1;
      t3 = p2 * cP_0_765366865 + p1;

      p2 = s0;
      p3 = s4;
      t0 = (p2 + p3) << kIdctPrec;
      t1 = (p2 - p3) << kIdctPrec;

      int x0 = t0 + t3;
      int x3 = t0 - t3;
      int x1 = t1 + t2;
      int x2 = t1 - t2;

      t0 = s7;
      t1 = s5;
      t2 = s3;
      t3 = s1;

      p3 = t0 + t2;
      p4 = t1 + t3;
      p1 = t0 + t3;
      p2 = t1 + t2;
      p5 = p3 + p4;

      p5 = p5 * cP_1_175875602;
      t0 = t0 * cP_0_298631336;
      t1 = t1 * cP_2_053119869;
      t2 = t2 * cP_3_072711026;
      t3 = t3 * cP_1_501321110;

      p1 = p1 * cM_0_899976223 + p5;
      p2 = p2 * cM_2_562915447 + p5;
      p3 = p3 * cM_1_961570560;
      p4 = p4 * cM_0_390180644;

      t3 += p1 + p4;
      t2 += p2 + p3;
      t1 += p2 + p4;
      t0 += p1 + p3;

      x0 += colBias;
      x1 += colBias;
      x2 += colBias;
      x3 += colBias;

      tmpData[i + 0] = (x0 + t3).toSigned(32) >> kIdctColNorm;
      tmpData[i + 56] = (x0 - t3).toSigned(32) >> kIdctColNorm;
      tmpData[i + 8] = (x1 + t2).toSigned(32) >> kIdctColNorm;
      tmpData[i + 48] = (x1 - t2).toSigned(32) >> kIdctColNorm;
      tmpData[i + 16] = (x2 + t1).toSigned(32) >> kIdctColNorm;
      tmpData[i + 40] = (x2 - t1).toSigned(32) >> kIdctColNorm;
      tmpData[i + 24] = (x3 + t0).toSigned(32) >> kIdctColNorm;
      tmpData[i + 32] = (x3 - t0).toSigned(32) >> kIdctColNorm;
    }
  }

  int d = dstIndex;
  for (int i = 0, tmp = 0; i < 8; i++, d += dstStride, tmp += 8) {
    // BL_JPEG_IDCT_IDCT(tmp[0..7]).
    int p1, p2, p3, p4, p5;
    int t0, t1, t2, t3;

    p2 = tmpData[tmp + 2];
    p3 = tmpData[tmp + 6];
    p1 = (p2 + p3) * cP_0_541196100;
    t2 = p3 * cM_1_847759065 + p1;
    t3 = p2 * cP_0_765366865 + p1;

    p2 = tmpData[tmp + 0];
    p3 = tmpData[tmp + 4];
    t0 = (p2 + p3) << kIdctPrec;
    t1 = (p2 - p3) << kIdctPrec;

    int x0 = t0 + t3;
    int x3 = t0 - t3;
    int x1 = t1 + t2;
    int x2 = t1 - t2;

    t0 = tmpData[tmp + 7];
    t1 = tmpData[tmp + 5];
    t2 = tmpData[tmp + 3];
    t3 = tmpData[tmp + 1];

    p3 = t0 + t2;
    p4 = t1 + t3;
    p1 = t0 + t3;
    p2 = t1 + t2;
    p5 = p3 + p4;

    p5 = p5 * cP_1_175875602;
    t0 = t0 * cP_0_298631336;
    t1 = t1 * cP_2_053119869;
    t2 = t2 * cP_3_072711026;
    t3 = t3 * cP_1_501321110;

    p1 = p1 * cM_0_899976223 + p5;
    p2 = p2 * cM_2_562915447 + p5;
    p3 = p3 * cM_1_961570560;
    p4 = p4 * cM_0_390180644;

    t3 += p1 + p4;
    t2 += p2 + p3;
    t1 += p2 + p4;
    t0 += p1 + p3;

    x0 += rowBias;
    x1 += rowBias;
    x2 += rowBias;
    x3 += rowBias;

    dst[d + 0] = _clampToByte((x0 + t3).toSigned(32) >> kIdctRowNorm);
    dst[d + 7] = _clampToByte((x0 - t3).toSigned(32) >> kIdctRowNorm);
    dst[d + 1] = _clampToByte((x1 + t2).toSigned(32) >> kIdctRowNorm);
    dst[d + 6] = _clampToByte((x1 - t2).toSigned(32) >> kIdctRowNorm);
    dst[d + 2] = _clampToByte((x2 + t1).toSigned(32) >> kIdctRowNorm);
    dst[d + 5] = _clampToByte((x2 - t1).toSigned(32) >> kIdctRowNorm);
    dst[d + 3] = _clampToByte((x3 + t0).toSigned(32) >> kIdctRowNorm);
    dst[d + 4] = _clampToByte((x3 - t0).toSigned(32) >> kIdctRowNorm);
  }
}

// bl::Jpeg::Opts - RGB32 From YCbCr8
// ==================================

/// `rgb32_from_ycbcr8()` - planar YCbCr to XRGB32: [dst] is a `Uint32List`
/// view of the destination ([dstIndex] in pixels).
void rgb32FromYCbCr8(Uint32List dst, int dstIndex, Uint8List pY, int y,
    Uint8List pCb, int cb0, Uint8List pCr, int cr0, int count) {
  final int c140200 = _kYCbCr_1_40200;
  final int c071414 = _kYCbCr_0_71414;
  final int c034414 = _kYCbCr_0_34414;
  final int c177200 = _kYCbCr_1_77200;

  for (int i = 0; i < count; i++) {
    final int yy = (pY[y + i] << kYCbCrPrec) + (1 << (kYCbCrPrec - 1));
    final int cr = pCr[cr0 + i] - 128;
    final int cb = pCb[cb0 + i] - 128;

    final int r = yy + cr * c140200;
    final int g = yy - cr * c071414 - cb * c034414;
    final int b = yy + cb * c177200;

    dst[dstIndex + i] = 0xFF000000 |
        (_clampToByte(r >> kYCbCrPrec) << 16) |
        (_clampToByte(g >> kYCbCrPrec) << 8) |
        _clampToByte(b >> kYCbCrPrec);
  }
}

// bl::Jpeg::Opts - Upsample
// =========================
//
// `uint8_t* upsample_*(dst, src0, src1, w, hs)`: [src] holds the two input
// rows at [src0] and [src1]; the functions write to [dst] at [dstIndex] and
// return true, except `upsample_1x1()`, which returns false (the result is
// `src0`, no copy is made).

/// `upsample_1x1()` - no upsampling (stub).
bool upsample1x1(Uint8List dst, int dstIndex, Uint8List src, int src0, int src1,
        int w, int hs) =>
    false;

/// `upsample_1x2()` - upsample row in vertical direction.
bool upsample1x2(Uint8List dst, int dstIndex, Uint8List src, int src0, int src1,
    int w, int hs) {
  for (int i = 0; i < w; i++) {
    dst[dstIndex + i] = (3 * src[src0 + i] + src[src1 + i] + 2) >> 2;
  }
  return true;
}

/// `upsample_2x1()` - upsample row in horizontal direction.
bool upsample2x1(Uint8List dst, int dstIndex, Uint8List src, int src0, int src1,
    int w, int hs) {
  // If only one sample, can't do any interpolation.
  if (w == 1) {
    dst[dstIndex + 0] = src[src0];
    dst[dstIndex + 1] = src[src0];
    return true;
  }

  dst[dstIndex + 0] = src[src0];
  dst[dstIndex + 1] = (src[src0] * 3 + src[src0 + 1] + 2) >> 2;

  int i;
  for (i = 1; i < w - 1; i++) {
    final int n = 3 * src[src0 + i] + 2;
    dst[dstIndex + i * 2 + 0] = (n + src[src0 + i - 1]) >> 2;
    dst[dstIndex + i * 2 + 1] = (n + src[src0 + i + 1]) >> 2;
  }

  dst[dstIndex + i * 2 + 0] =
      (src[src0 + w - 2] * 3 + src[src0 + w - 1] + 2) >> 2;
  dst[dstIndex + i * 2 + 1] = src[src0 + w - 1];
  return true;
}

/// `upsample_2x2()` - upsample row in vertical and horizontal direction.
bool upsample2x2(Uint8List dst, int dstIndex, Uint8List src, int src0, int src1,
    int w, int hs) {
  if (w == 1) {
    final int v = (3 * src[src0] + src[src1] + 2) >> 2;
    dst[dstIndex + 0] = v;
    dst[dstIndex + 1] = v;
    return true;
  }

  int t0;
  int t1 = 3 * src[src0] + src[src1];

  dst[dstIndex + 0] = (t1 + 2) >> 2;
  for (int i = 1; i < w; i++) {
    t0 = t1;
    t1 = 3 * src[src0 + i] + src[src1 + i];

    dst[dstIndex + i * 2 - 1] = (3 * t0 + t1 + 8) >> 4;
    dst[dstIndex + i * 2] = (3 * t1 + t0 + 8) >> 4;
  }
  dst[dstIndex + w * 2 - 1] = (t1 + 2) >> 2;
  return true;
}

/// `upsample_generic()` - upsample row any.
bool upsampleGeneric(Uint8List dst, int dstIndex, Uint8List src, int src0,
    int src1, int w, int hs) {
  for (int i = 0; i < w; i++) {
    final int v = src[src0 + i];
    for (int j = 0; j < hs; j++) {
      dst[dstIndex + i * hs + j] = v;
    }
  }
  return true;
}

/// Upsample function signature (see the section comment).
typedef UpsampleFunc = bool Function(Uint8List dst, int dstIndex, Uint8List src,
    int src0, int src1, int w, int hs);
