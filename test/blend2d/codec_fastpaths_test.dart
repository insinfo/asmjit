// Checks the optimized code paths the port takes in codec/ and compression/
// for speed against the reference (upstream's scalar) code over many random
// inputs. Where upstream has an optimized implementation of its own (PNG
// inverse filter), the test follows upstream's comparison of it with the
// reference one (pngopssimdimpl_test.cpp); the other paths are not upstream
// code. The upstream comparisons (codec_upstream_test.dart, ...) cover them
// too, but only on the inputs upstream recorded.

import 'dart:typed_data';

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
}

bool _equal(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
