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

/// `x < 0 ? 0 : (x > 255 ? 255 : x)` without branches.
@pragma('vm:prefer-inline')
int _clampToByte(int x) {
  x &= ~(x >> 63);
  return 255 ^ ((255 ^ x) & ((x - 256) >> 63));
}

// bl::Jpeg::Opts - IDCT
// =====================

/// Temporary storage of [idct8] (`tmp_data[64]`).
final Int32List _idctTmp = Int32List(64);

/// `idct8()` - dequantizes and performs IDCT of the 8x8 block [src] at
/// [srcIndex] and stores clamped 8-bit results to [dst] at [dstIndex].
///
/// `(v << 32) >> (32 + n)` is `int32_t(v) >> n` (see the file comment). The
/// coefficients of a column are loaded once, the stores of a column and of a
/// row start with the highest index.
void idct8(Uint8List dst, int dstIndex, int dstStride, Int16List src,
    int srcIndex, Uint16List qTable) {
  final Int32List tmpData = _idctTmp;
  for (int i = 0; i < 8; i++) {
    final int s = srcIndex + i;
    final int v7 = src[s + 56];
    final int v1 = src[s + 8];
    final int v2 = src[s + 16];
    final int v3 = src[s + 24];
    final int v4 = src[s + 32];
    final int v5 = src[s + 40];
    final int v6 = src[s + 48];
    final int v0 = src[s];
    if ((v1 | v2 | v3 | v4 | v5 | v6 | v7) == 0) {
      final int dcTerm =
          ((v0 * qTable[i]) << (32 + kIdctPrec - kIdctColNorm)) >> 32;
      tmpData[i] = dcTerm;
      tmpData[i + 8] = dcTerm;
      tmpData[i + 16] = dcTerm;
      tmpData[i + 24] = dcTerm;
      tmpData[i + 32] = dcTerm;
      tmpData[i + 40] = dcTerm;
      tmpData[i + 48] = dcTerm;
      tmpData[i + 56] = dcTerm;
      continue;
    }
    final int s7 = v7 * qTable[i + 56];
    final int s0 = v0 * qTable[i];
    final int s1 = v1 * qTable[i + 8];
    final int s2 = v2 * qTable[i + 16];
    final int s3 = v3 * qTable[i + 24];
    final int s4 = v4 * qTable[i + 32];
    final int s5 = v5 * qTable[i + 40];
    final int s6 = v6 * qTable[i + 48];

    int p1 = (s2 + s6) * _kP_0_541196100;
    int t2 = s6 * _kM_1_847759065 + p1;
    int t3 = s2 * _kP_0_765366865 + p1;
    int t0 = (s0 + s4) << kIdctPrec;
    int t1 = (s0 - s4) << kIdctPrec;
    final int x0 = t0 + t3 + _kIdctColBias;
    final int x3 = t0 - t3 + _kIdctColBias;
    final int x1 = t1 + t2 + _kIdctColBias;
    final int x2 = t1 - t2 + _kIdctColBias;

    t0 = s7;
    t1 = s5;
    t2 = s3;
    t3 = s1;
    int p3 = t0 + t2;
    int p4 = t1 + t3;
    p1 = t0 + t3;
    int p2 = t1 + t2;
    final int p5 = (p3 + p4) * _kP_1_175875602;
    t0 = t0 * _kP_0_298631336;
    t1 = t1 * _kP_2_053119869;
    t2 = t2 * _kP_3_072711026;
    t3 = t3 * _kP_1_501321110;
    p1 = p1 * _kM_0_899976223 + p5;
    p2 = p2 * _kM_2_562915447 + p5;
    p3 = p3 * _kM_1_961570560;
    p4 = p4 * _kM_0_390180644;
    t3 += p1 + p4;
    t2 += p2 + p3;
    t1 += p2 + p4;
    t0 += p1 + p3;

    tmpData[i + 56] = ((x0 - t3) << 32) >> (32 + kIdctColNorm);
    tmpData[i + 0] = ((x0 + t3) << 32) >> (32 + kIdctColNorm);
    tmpData[i + 8] = ((x1 + t2) << 32) >> (32 + kIdctColNorm);
    tmpData[i + 48] = ((x1 - t2) << 32) >> (32 + kIdctColNorm);
    tmpData[i + 16] = ((x2 + t1) << 32) >> (32 + kIdctColNorm);
    tmpData[i + 40] = ((x2 - t1) << 32) >> (32 + kIdctColNorm);
    tmpData[i + 24] = ((x3 + t0) << 32) >> (32 + kIdctColNorm);
    tmpData[i + 32] = ((x3 - t0) << 32) >> (32 + kIdctColNorm);
  }

  int d = dstIndex;
  for (int tmp = 0; tmp < 64; d += dstStride, tmp += 8) {
    final int a7 = tmpData[tmp + 7];
    final int a0 = tmpData[tmp + 0];
    final int a1 = tmpData[tmp + 1];
    final int a2 = tmpData[tmp + 2];
    final int a3 = tmpData[tmp + 3];
    final int a4 = tmpData[tmp + 4];
    final int a5 = tmpData[tmp + 5];
    final int a6 = tmpData[tmp + 6];

    int p1 = (a2 + a6) * _kP_0_541196100;
    int t2 = a6 * _kM_1_847759065 + p1;
    int t3 = a2 * _kP_0_765366865 + p1;
    int t0 = (a0 + a4) << kIdctPrec;
    int t1 = (a0 - a4) << kIdctPrec;
    final int x0 = t0 + t3 + _kIdctRowBias;
    final int x3 = t0 - t3 + _kIdctRowBias;
    final int x1 = t1 + t2 + _kIdctRowBias;
    final int x2 = t1 - t2 + _kIdctRowBias;

    t0 = a7;
    t1 = a5;
    t2 = a3;
    t3 = a1;
    int p3 = t0 + t2;
    int p4 = t1 + t3;
    p1 = t0 + t3;
    int p2 = t1 + t2;
    final int p5 = (p3 + p4) * _kP_1_175875602;
    t0 = t0 * _kP_0_298631336;
    t1 = t1 * _kP_2_053119869;
    t2 = t2 * _kP_3_072711026;
    t3 = t3 * _kP_1_501321110;
    p1 = p1 * _kM_0_899976223 + p5;
    p2 = p2 * _kM_2_562915447 + p5;
    p3 = p3 * _kM_1_961570560;
    p4 = p4 * _kM_0_390180644;
    t3 += p1 + p4;
    t2 += p2 + p3;
    t1 += p2 + p4;
    t0 += p1 + p3;

    dst[d + 7] = _clampToByte(((x0 - t3) << 32) >> (32 + kIdctRowNorm));
    dst[d + 0] = _clampToByte(((x0 + t3) << 32) >> (32 + kIdctRowNorm));
    dst[d + 1] = _clampToByte(((x1 + t2) << 32) >> (32 + kIdctRowNorm));
    dst[d + 6] = _clampToByte(((x1 - t2) << 32) >> (32 + kIdctRowNorm));
    dst[d + 2] = _clampToByte(((x2 + t1) << 32) >> (32 + kIdctRowNorm));
    dst[d + 5] = _clampToByte(((x2 - t1) << 32) >> (32 + kIdctRowNorm));
    dst[d + 3] = _clampToByte(((x3 + t0) << 32) >> (32 + kIdctRowNorm));
    dst[d + 4] = _clampToByte(((x3 - t0) << 32) >> (32 + kIdctRowNorm));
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

  // `bl_clamp(x >> kYCbCrPrec, 0, 255)` is `clamp[(x >> kYCbCrPrec) + 384]`
  // (the shifted values are in [-227, 480]).
  final Uint8List clamp = _clampTable;

  for (int i = 0; i < count; i++) {
    final int yy = (pY[y + i] << kYCbCrPrec) + (1 << (kYCbCrPrec - 1));
    final int cr = pCr[cr0 + i] - 128;
    final int cb = pCb[cb0 + i] - 128;

    final int r = yy + cr * c140200;
    final int g = yy - cr * c071414 - cb * c034414;
    final int b = yy + cb * c177200;

    dst[dstIndex + i] = 0xFF000000 |
        (clamp[(r >> kYCbCrPrec) + 384] << 16) |
        (clamp[(g >> kYCbCrPrec) + 384] << 8) |
        clamp[(b >> kYCbCrPrec) + 384];
  }
}

/// `_clampToByte(i - 384)` for `i` in [0, 1024).
final Uint8List _clampTable = () {
  final Uint8List table = Uint8List(1024);
  for (int i = 0; i < 1024; i++) {
    table[i] = _clampToByte(i - 384);
  }
  return table;
}();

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
///
/// With `t[i] = 3 * src0[i] + src1[i]`, `t[-1] = t[0]` and `t[w] = t[w - 1]`
/// the outputs are `dst[2i] = (3 * t[i] + t[i - 1] + 8) >> 4` and
/// `dst[2i + 1] = (3 * t[i] + t[i + 1] + 8) >> 4` (the first and the last
/// one, `(t + 2) >> 2` upstream, are the same values). When [dst] at
/// [dstIndex] is aligned to 8 bytes in its buffer, 8 outputs are stored at
/// once through a [Uint64List] view (`ByteData` setters are dispatched calls
/// in AOT code).
bool upsample2x2(Uint8List dst, int dstIndex, Uint8List src, int src0, int src1,
    int w, int hs) {
  if (w == 1) {
    final int v = (3 * src[src0] + src[src1] + 2) >> 2;
    dst[dstIndex + 0] = v;
    dst[dstIndex + 1] = v;
    return true;
  }

  int i = 0;
  int tPrev = 3 * src[src0] + src[src1]; // t[i - 1]
  int tCur = tPrev; // t[i]

  final int base = dst.offsetInBytes + dstIndex;
  final int groupCount = (w - 1) >> 2;
  if ((base & 7) == 0 && groupCount != 0) {
    final Uint64List words = dst.buffer.asUint64List(base, groupCount);
    for (int m = 0; m < groupCount; m++, i += 4) {
      final int t1 = 3 * src[src0 + i + 1] + src[src1 + i + 1];
      final int t2 = 3 * src[src0 + i + 2] + src[src1 + i + 2];
      final int t3 = 3 * src[src0 + i + 3] + src[src1 + i + 3];
      final int t4 = 3 * src[src0 + i + 4] + src[src1 + i + 4];
      final int c0 = 3 * tCur + 8;
      final int c1 = 3 * t1 + 8;
      final int c2 = 3 * t2 + 8;
      final int c3 = 3 * t3 + 8;
      words[m] = ((c0 + tPrev) >> 4) |
          (((c0 + t1) >> 4) << 8) |
          (((c1 + tCur) >> 4) << 16) |
          (((c1 + t2) >> 4) << 24) |
          (((c2 + t1) >> 4) << 32) |
          (((c2 + t3) >> 4) << 40) |
          (((c3 + t2) >> 4) << 48) |
          (((c3 + t4) >> 4) << 56);
      tPrev = t3;
      tCur = t4;
    }
  }

  for (; i < w; i++) {
    final int tNext =
        i + 1 < w ? 3 * src[src0 + i + 1] + src[src1 + i + 1] : tCur;
    final int c = 3 * tCur + 8;
    dst[dstIndex + i * 2] = (c + tPrev) >> 4;
    dst[dstIndex + i * 2 + 1] = (c + tNext) >> 4;
    tPrev = tCur;
    tCur = tNext;
  }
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
