// Port of blend2d/compression/checksum_test.cpp. The loops over growing
// sizes use a coarser step unless BLEND2D_FULL_TESTS=1 (the full loops hash
// gigabytes, which is too slow for the emulated CI hosts).

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/compression/checksum.dart';
import 'package:test/test.dart';

final bool _full = Platform.environment['BLEND2D_FULL_TESTS'] == '1';

const int kCheckSumInputSize = 1024 * 256;
const int kCheckSumLargeInputSize = 1024 * 1024 * 4;

Uint8List fillArrayForChecksum(int n) {
  final arr = Uint8List(n);
  for (var i = 0; i < n; i++) {
    arr[i] = (i * 17) & 0xFF;
  }
  return arr;
}

Uint8List fillArrayWithSameValue(int b, int n) =>
    Uint8List(n)..fillRange(0, n, b);

/// `i += (i >> 10) + 1u` (or `(i >> 4) + 1` when not running the full test).
int _step(int i) => i + (i >> (_full ? 10 : 4)) + 1;

String _h(int v) => '0x${v.toRadixString(16).toUpperCase().padLeft(8, '0')}';

void main() {
  final lowercaseLetters =
      Uint8List.fromList('abcdefghijklmnopqrstuvwxyz'.codeUnits);

  test('compression_checksum_adler32', () {
    const expected = <int>[
      0x00000001, 0x00620062, 0x012600C4, 0x024D0127, 0x03D8018B, //
      0x05C801F0, 0x081E0256, 0x0ADB02BD, 0x0E000325, 0x118E038E, //
      0x158603F8, 0x19E90463, 0x1EB804CF, 0x23F4053C, 0x299E05AA, //
      0x2FB70619, 0x36400689, 0x3D3A06FA, 0x44A6076C, 0x4C8507DF, //
      0x54D80853, 0x5DA008C8, 0x66DE093E, 0x709309B5, 0x7AC00A2D, //
      0x85660AA6, 0x90860B20
    ];
    expect(_h(adler32(Uint8List(0), 0, 0)), _h(expected[0]));
    for (var n = 1; n <= 26; n++) {
      expect(_h(adler32(lowercaseLetters, 0, n)), _h(expected[n]),
          reason: 'n=$n');
    }

    var input = fillArrayForChecksum(kCheckSumInputSize);
    for (var i = 1; i < kCheckSumInputSize; i = _step(i)) {
      final checksum = adler32(input, 0, i);
      final exp = adler32UpdateRef(kAdler32Initial, input, 0, i);
      expect(checksum, exp,
          reason: 'ADLER32 checksum of $i random bytes doesn\'t match '
              '(checksum=${_h(checksum)} expected=${_h(exp)}');
    }

    input = fillArrayWithSameValue(0xFF, kCheckSumInputSize);
    for (var i = 1; i < kCheckSumInputSize; i = _step(i)) {
      final checksum = adler32(input, 0, i);
      final exp = adler32UpdateRef(kAdler32Initial, input, 0, i);
      expect(checksum, exp,
          reason: 'ADLER32 checksum of $i \'0xFF\' bytes doesn\'t match '
              '(checksum=${_h(checksum)} expected=${_h(exp)}');
    }

    input = fillArrayWithSameValue(0xFF, kCheckSumLargeInputSize);
    {
      final checksum = adler32(input, 0, kCheckSumLargeInputSize);
      final exp =
          adler32UpdateRef(kAdler32Initial, input, 0, kCheckSumLargeInputSize);
      expect(checksum, exp,
          reason: 'ADLER32 checksum of $kCheckSumLargeInputSize \'0xFF\' '
              'bytes doesn\'t match');
    }
  });

  test('compression_checksum_crc32', () {
    const expected = <int>[
      0x00000000, 0xE8B7BE43, 0x9E83486D, 0x352441C2, 0xED82CD11, //
      0x8587D865, 0x4B8E39EF, 0x312A6AA6, 0xAEEF2A50, 0x8DA988AF, //
      0x3981703A, 0xCE570F9F, 0xF6781B24, 0xDDF46EA2, 0x400D9578, //
      0x519167DF, 0x943AC093, 0x9C925619, 0x08FEC50B, 0x8CD4E846, //
      0x1A596AE5, 0x221725A3, 0x2499DEF3, 0x38F3316A, 0x21836DF4, //
      0x412A937D, 0x4C2750BD
    ];
    expect(_h(crc32(Uint8List(0), 0, 0)), _h(expected[0]));
    for (var n = 1; n <= 26; n++) {
      expect(_h(crc32(lowercaseLetters, 0, n)), _h(expected[n]),
          reason: 'n=$n');
    }

    var input = fillArrayForChecksum(kCheckSumInputSize);
    for (var i = 1; i < kCheckSumInputSize; i = _step(i)) {
      final checksum = crc32(input, 0, i);
      final exp = crc32Finalize(crc32UpdateRef(kCrc32Initial, input, 0, i));
      expect(checksum, exp,
          reason: 'CRC32 checksum of $i random bytes doesn\'t match '
              '(checksum=${_h(checksum)} expected=${_h(exp)}');
    }

    input = fillArrayForChecksum(kCheckSumLargeInputSize);
    {
      final checksum = crc32(input, 0, kCheckSumLargeInputSize);
      final exp = crc32Finalize(
          crc32UpdateRef(kCrc32Initial, input, 0, kCheckSumLargeInputSize));
      expect(checksum, exp,
          reason: 'CRC32 checksum of $kCheckSumLargeInputSize random bytes '
              'doesn\'t match');
    }
  });

  test('checksums of unaligned slices and chained updates', () {
    final input = fillArrayForChecksum(4096);
    for (var offset = 0; offset < 9; offset++) {
      for (final size in [0, 1, 7, 8, 9, 15, 16, 17, 100, 1000, 4000]) {
        expect(adler32(input, offset, size),
            adler32UpdateRef(kAdler32Initial, input, offset, size));
        expect(crc32(input, offset, size),
            crc32Finalize(crc32UpdateRef(kCrc32Initial, input, offset, size)));
      }
    }
    // Updating in two parts gives the checksum of the whole.
    for (final split in [0, 1, 5, 8, 13, 2048, 4096]) {
      final a = adler32Update(adler32Update(kAdler32Initial, input, 0, split),
          input, split, 4096 - split);
      expect(a, adler32(input));
      final c = crc32Finalize(crc32Update(
          crc32Update(kCrc32Initial, input, 0, split),
          input,
          split,
          4096 - split));
      expect(c, crc32(input));
    }
  });
}
