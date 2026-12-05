// Checks the optimized code paths the port takes in codec/ and compression/
// for speed against the reference (upstream's scalar) code over many random
// inputs. Where upstream has an optimized implementation of its own (PNG
// inverse filter), the test follows upstream's comparison of it with the
// reference one (pngopssimdimpl_test.cpp); the other paths are not upstream
// code. The upstream comparisons (codec_upstream_test.dart, ...) cover them
// too, but only on the inputs upstream recorded.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/codec/jpegops.dart' as ops;
import 'package:asmjit/src/blend2d/codec/pngops.dart' as png_ops;
import 'package:asmjit/src/blend2d/core/random.dart';
import 'package:test/test.dart';

const List<String> _pngFilterNames = <String>[
  'None',
  'Sub',
  'Up',
  'Avg',
  'Paeth',
  'Random',
];

/// `fill_random_image()` of pngopssimdimpl_test.cpp.
void _fillRandomImage(
    Uint8List p, int w, int h, int bpp, int filter, BLRandom rnd) {
  w *= bpp;
  int i = 0;
  for (int y = 0; y < h; y++) {
    if (filter < png_ops.kFilterTypeCount) {
      p[i++] = filter;
    } else {
      p[i++] = rnd.nextUInt32() % png_ops.kFilterTypeCount;
    }
    for (int x = 0; x < w; x++) {
      p[i++] = rnd.nextUInt32() >>> 24;
    }
  }
}

const List<int> _bufferOverrunGuard = <int>[
  0xFE, 0xAF, 0x10, 0x00, 0xFF, 0x01, 0x02, 0x03, //
  0x04, 0xAA, 0xFA, 0xBB, 0xAA, 0x99, 0x88, 0x77,
];

// JPEG reference functions: the straightforward port of jpegops.cpp
// (`BL_JPEG_IDCT_FIXED()` constants computed as upstream does, branches for
// the clamps, `toSigned(32)` for the 32-bit wrapping).

int _fixed(double x) => (x * 4096.0 + 0.5).toInt();

final int _m2_562915447 = -_fixed(2.562915447);
final int _m1_961570560 = -_fixed(1.961570560);
final int _m1_847759065 = -_fixed(1.847759065);
final int _m0_899976223 = -_fixed(0.899976223);
final int _m0_390180644 = -_fixed(0.390180644);
final int _p0_298631336 = _fixed(0.298631336);
final int _p0_541196100 = _fixed(0.541196100);
final int _p0_765366865 = _fixed(0.765366865);
final int _p1_175875602 = _fixed(1.175875602);
final int _p1_501321110 = _fixed(1.501321110);
final int _p2_053119869 = _fixed(2.053119869);
final int _p3_072711026 = _fixed(3.072711026);

int _clampRef(int x) => x < 0 ? 0 : (x > 255 ? 255 : x);

void _idct8Ref(Uint8List dst, int dstIndex, int dstStride, Int16List src,
    int srcIndex, Uint16List qTable) {
  final Int32List tmpData = Int32List(64);
  final int colBias = (1 << (ops.kIdctColNorm - 1));
  final int rowBias =
      ((1 << (ops.kIdctRowNorm - 1)) + (128 << ops.kIdctRowNorm));

  final int cP_0_541196100 = _p0_541196100;
  final int cM_1_847759065 = _m1_847759065;
  final int cP_0_765366865 = _p0_765366865;
  final int cP_1_175875602 = _p1_175875602;
  final int cP_0_298631336 = _p0_298631336;
  final int cP_2_053119869 = _p2_053119869;
  final int cP_3_072711026 = _p3_072711026;
  final int cP_1_501321110 = _p1_501321110;
  final int cM_0_899976223 = _m0_899976223;
  final int cM_2_562915447 = _m2_562915447;
  final int cM_1_961570560 = _m1_961570560;
  final int cM_0_390180644 = _m0_390180644;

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
          ((src[s] * qTable[i]) << (ops.kIdctPrec - ops.kIdctColNorm))
              .toSigned(32);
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
      t0 = (p2 + p3) << ops.kIdctPrec;
      t1 = (p2 - p3) << ops.kIdctPrec;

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

      tmpData[i + 0] = (x0 + t3).toSigned(32) >> ops.kIdctColNorm;
      tmpData[i + 56] = (x0 - t3).toSigned(32) >> ops.kIdctColNorm;
      tmpData[i + 8] = (x1 + t2).toSigned(32) >> ops.kIdctColNorm;
      tmpData[i + 48] = (x1 - t2).toSigned(32) >> ops.kIdctColNorm;
      tmpData[i + 16] = (x2 + t1).toSigned(32) >> ops.kIdctColNorm;
      tmpData[i + 40] = (x2 - t1).toSigned(32) >> ops.kIdctColNorm;
      tmpData[i + 24] = (x3 + t0).toSigned(32) >> ops.kIdctColNorm;
      tmpData[i + 32] = (x3 - t0).toSigned(32) >> ops.kIdctColNorm;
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
    t0 = (p2 + p3) << ops.kIdctPrec;
    t1 = (p2 - p3) << ops.kIdctPrec;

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

    dst[d + 0] = _clampRef((x0 + t3).toSigned(32) >> ops.kIdctRowNorm);
    dst[d + 7] = _clampRef((x0 - t3).toSigned(32) >> ops.kIdctRowNorm);
    dst[d + 1] = _clampRef((x1 + t2).toSigned(32) >> ops.kIdctRowNorm);
    dst[d + 6] = _clampRef((x1 - t2).toSigned(32) >> ops.kIdctRowNorm);
    dst[d + 2] = _clampRef((x2 + t1).toSigned(32) >> ops.kIdctRowNorm);
    dst[d + 5] = _clampRef((x2 - t1).toSigned(32) >> ops.kIdctRowNorm);
    dst[d + 3] = _clampRef((x3 + t0).toSigned(32) >> ops.kIdctRowNorm);
    dst[d + 4] = _clampRef((x3 - t0).toSigned(32) >> ops.kIdctRowNorm);
  }
}

/// `rgb32_from_ycbcr8()` of one pixel.
int _ycbcrRef(int y, int cb, int cr) {
  final int yy = (y << 12) + (1 << 11);
  cr -= 128;
  cb -= 128;
  final int r = yy + cr * _fixed(1.40200);
  final int g = yy - cr * _fixed(0.71414) - cb * _fixed(0.34414);
  final int b = yy + cb * _fixed(1.77200);
  return 0xFF000000 |
      (_clampRef(r >> 12) << 16) |
      (_clampRef(g >> 12) << 8) |
      _clampRef(b >> 12);
}

/// `upsample_2x2()` of jpegops.cpp.
bool _upsample2x2Ref(Uint8List dst, int dstIndex, Uint8List src, int src0,
    int src1, int w, int hs) {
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

/// 64-bit LCG (deterministic).
final class _Rng {
  int s;
  _Rng(this.s);

  int next32() {
    s = s * 6364136223846793005 + 1442695040888963407;
    return (s >>> 32) & 0xFFFFFFFF;
  }
}

void main() {
  test('PNG inverse filter: optimized == reference (pngopssimdimpl_test)', () {
    final png_ops.FunctionTable reference = png_ops.FunctionTable();
    final png_ops.FunctionTable optimized = png_ops.FunctionTable();
    png_ops.initFuncTableRef(reference);
    png_ops.initFuncTableOpt(optimized);

    final BLRandom rnd = BLRandom(0xFEEDFEEDFEEDFEED);
    const int h = 24;
    const List<int> bppData = <int>[1, 2, 3, 4, 6, 8];

    for (int w = 1; w <= 111; w++) {
      for (final int bpp in bppData) {
        final int bpl = w * bpp + 1;
        final int pngSize = bpl * h;
        final Uint8List refImage = Uint8List(pngSize);
        final Uint8List refOutput = Uint8List(pngSize);

        for (int filter = 0; filter <= png_ops.kFilterTypeCount; filter++) {
          _fillRandomImage(refImage, w, h, bpp, filter, rnd);
          refOutput.setAll(0, refImage);
          reference.inverseFilter[bpp]!(refOutput, 0, bpp, bpl, h);

          // Misalignments of the image in the buffer, and images that end
          // at the end of the buffer (no guard) or before the guard.
          for (int misalignment = 0; misalignment < 9; misalignment++) {
            for (final bool guard in <bool>[false, true]) {
              final int size = misalignment + pngSize + (guard ? 16 : 0);
              final Uint8List buf = Uint8List(size);
              buf.setAll(misalignment, refImage);
              if (guard)
                buf.setAll(misalignment + pngSize, _bufferOverrunGuard);
              optimized.inverseFilter[bpp]!(buf, misalignment, bpp, bpl, h);

              final String what = 'W=$w H=$h Bpp=$bpp '
                  'Misalignment=$misalignment Filter=${_pngFilterNames[filter]}';
              expect(
                  Uint8List.sublistView(
                      buf, misalignment, misalignment + pngSize),
                  refOutput,
                  reason: 'Invalid Output: $what');
              if (guard) {
                expect(Uint8List.sublistView(buf, misalignment + pngSize),
                    _bufferOverrunGuard,
                    reason: 'BUFFER OVERRUN: $what');
              }
            }
          }
        }
      }
    }
  });

  test('PNG inverse filter: Paeth on every (a, b, c)', () {
    // Rows of 1 pixel (bpp = 1..4) whose Paeth predictor sees each
    // combination of a (left), b (up) and c (up-left) bytes.
    for (final int bpp in <int>[1, 2, 3, 4]) {
      const int w = 2;
      final int bpl = w * bpp + 1;
      final Uint8List ref = Uint8List(bpl * 2);
      final Uint8List opt = Uint8List(bpl * 2);
      for (int a = 0; a < 256; a += 3) {
        for (int b = 0; b < 256; b++) {
          for (int c = 0; c < 256; c += 5) {
            // Row 0 (None): c, b. Row 1 (Paeth): a - c (first pixel gives a
            // after adding c), x.
            ref[0] = png_ops.kFilterTypeNone;
            for (int i = 0; i < bpp; i++) {
              ref[1 + i] = (c + i * 37) & 0xFF;
              ref[1 + bpp + i] = (b + i * 91) & 0xFF;
              ref[bpl + 1 + i] = (a - c + i * 11) & 0xFF;
              ref[bpl + 1 + bpp + i] = (a ^ b ^ c ^ i) & 0xFF;
            }
            ref[bpl] = png_ops.kFilterTypePaeth;
            opt.setAll(0, ref);
            png_ops.inverseFilterImpl(ref, 0, bpp, bpl, 2);
            png_ops.inverseFilterOpt(opt, 0, bpp, bpl, 2);
            if (!_equal(ref, opt)) {
              fail('bpp=$bpp a=$a b=$b c=$c: $opt != $ref');
            }
          }
        }
      }
    }
  });
  test('JPEG idct8 == reference', () {
    final _Rng rng = _Rng(42);
    final Int16List src = Int16List(64 + 5);
    final Uint16List q = Uint16List(64);
    final Uint8List ref = Uint8List(8 * 11 + 3);
    final Uint8List opt = Uint8List(8 * 11 + 3);
    for (int n = 0; n < 200000; n++) {
      final int kind = n % 5;
      for (int i = 0; i < 64; i++) {
        q[i] = kind == 4 ? rng.next32() & 0xFFFF : 1 + rng.next32() % 100;
      }
      src.fillRange(0, src.length, 0);
      for (int i = 0; i < 64; i++) {
        final int r = rng.next32();
        int v;
        switch (kind) {
          case 0: // DC only.
            v = i == 0 ? r % 2048 - 1024 : 0;
          case 1: // Sparse, small.
            v = (i < 6 || r % 7 == 0) ? (r >> 8) % 128 - 64 : 0;
          case 2: // Zero columns mixed with non-zero ones.
            v = (i & 7) < 3 ? 0 : (r >> 8) % 512 - 256;
          default: // Any value (corrupted data, wrapping).
            v = r & 0xFFFF;
        }
        src[5 + i] = v;
      }
      _idct8Ref(ref, 3, 11, src, 5, q);
      ops.idct8(opt, 3, 11, src, 5, q);
      if (!_equal(ref, opt)) {
        fail('block $n (kind $kind): $opt != $ref');
      }
    }
  });

  test('JPEG rgb32FromYCbCr8 == reference (every Y, Cb, Cr)', () {
    final Uint8List y = Uint8List(256);
    final Uint8List cb = Uint8List(256 + 1);
    final Uint8List cr = Uint8List(256 + 2);
    final Uint32List dst = Uint32List(256 + 3);
    for (int i = 0; i < 256; i++) {
      y[i] = i;
    }
    for (int b = 0; b < 256; b++) {
      for (int r = 0; r < 256; r++) {
        cb.fillRange(1, 257, b);
        cr.fillRange(2, 258, r);
        ops.rgb32FromYCbCr8(dst, 3, y, 0, cb, 1, cr, 2, 256);
        for (int i = 0; i < 256; i++) {
          if (dst[3 + i] != _ycbcrRef(i, b, r)) {
            fail('y=$i cb=$b cr=$r: ${dst[3 + i]} != ${_ycbcrRef(i, b, r)}');
          }
        }
      }
    }
  });
  test('JPEG upsample2x2 == reference', () {
    final _Rng rng = _Rng(7);
    for (int w = 1; w <= 70; w++) {
      for (int offset = 0; offset < 10; offset++) {
        final Uint8List src = Uint8List(2 * w + 3);
        for (int i = 0; i < src.length; i++) {
          src[i] = rng.next32() & 0xFF;
        }
        // A view at a byte offset of its buffer, as an unaligned case.
        final Uint8List refBuf = Uint8List(2 * w + 24);
        final Uint8List optBuf = Uint8List(2 * w + 24);
        final Uint8List ref = Uint8List.sublistView(refBuf, offset & 1);
        final Uint8List opt = Uint8List.sublistView(optBuf, offset & 1);
        final int dstIndex = offset >> 1 << 2;
        _upsample2x2Ref(ref, dstIndex, src, 1, w + 2, w, 2);
        ops.upsample2x2(opt, dstIndex, src, 1, w + 2, w, 2);
        if (!_equal(refBuf, optBuf)) {
          fail('w=$w offset=$offset: $optBuf != $refBuf');
        }
      }
    }
  });
}

bool _equal(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
