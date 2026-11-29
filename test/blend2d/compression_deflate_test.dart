// Port of blend2d/compression/deflate_test.cpp, plus a cross-check of the
// decoder and encoder against zlib (dart:io ZLibCodec).
//
// The round-trip loops of upstream's UNIT test (sizes 1..2000 step 1 and up
// to 5 MB, for every level and strategy) take minutes in Dart; by default a
// sparser subset of the same sizes runs, BLEND2D_FULL_TESTS=1 runs all of
// them.

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/compression/bytearray.dart';
import 'package:asmjit/src/blend2d/compression/deflatedecoder.dart';
import 'package:asmjit/src/blend2d/compression/deflatedefs.dart';
import 'package:asmjit/src/blend2d/compression/deflateencoder.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:test/test.dart';

import 'compression_corpus.dart';

final bool _full = Platform.environment['BLEND2D_FULL_TESTS'] == '1';

/// `TestStrategy`.
enum TestStrategy { wholeData, chunkedData, bytePerByte }

/// `TestRandomMode`.
enum TestRandomMode {
  /// Random data where there are repeat sequences, to test both literals and
  /// lengths.
  repeats,

  /// Random data that only uses nibbles, but don't have repeat sequences - to
  /// test Huffman literals.
  nibbles,

  /// Random data contains only two values (0x00 and 0xFF).
  twoLiterals,

  /// The whole input data contains zeros
  zeros,
}

/// `SimpleBitWriter`.
final class SimpleBitWriter {
  final ByteArray dst;
  int bitWord = 0;
  int bitLength = 0;

  SimpleBitWriter(this.dst);

  void alignToByte() {
    bitLength = (bitLength + 7) & ~7;
  }

  void flush() {
    while (bitLength >= 8) {
      dst.append(bitWord & 0xFF);
      bitWord >>>= 8;
      bitLength -= 8;
    }
  }

  void finalize() {
    alignToByte();
    flush();
  }

  void append(int bits, int n) {
    bitWord |= bits << bitLength;
    bitLength += n;
    flush();
  }

  /// Appends `[bits, n]` pairs.
  void appendAll(List<List<int>> items) {
    for (final item in items) {
      append(item[0], item[1]);
    }
  }
}

/// `compare_decoded_data()` (-1 is `SIZE_MAX`).
int compareDecodedData(Uint8List a, Uint8List b, int n) {
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return i;
  }
  return -1;
}

/// The block header and precode lengths of the libdeflate test streams:
/// [bfinal], DYNAMIC_HUFFMAN, the counts and the 18 precode lengths (in the
/// permutation order).
List<List<int>> _header(int bfinal, int litlen, int offset, List<int> lens) => [
      [bfinal, 1], // BFINAL
      [2, 2], // BTYPE: DYNAMIC_HUFFMAN
      [litlen, 5], // num litlen symbols: litlen + 257
      [offset, 5], // num offset symbols: offset + 1
      [14, 4], // num explicit precode lens: 14 + 4
      for (final l in lens) [l, 3],
    ];

Uint8List _write(List<List<int>> items) {
  final input = ByteArray();
  SimpleBitWriter(input)
    ..appendAll(items)
    ..finalize();
  return input.toBytes();
}

void _expectDecoded(Uint8List input, List<int> expected) {
  final output = ByteArray();
  final decoder = Decoder()..init(FormatType.kRaw);
  expect(decoder.decode(output, input), BLResultCode.kSuccess);
  expect(output.size, expected.length);
  expect(output.toBytes(), expected);
}

/// `test_deflate_invalid_stream_with_data()`.
void testDeflateInvalidStreamWithData(
    String testName, int format, int expectedResult, Uint8List compressed) {
  final output = ByteArray();
  final decoder = Decoder()..init(format);
  final result = decoder.decode(output, compressed);
  expect(result, expectedResult,
      reason: "Decompressing invalid stream '$testName' didn't fail "
          '(0x${result.toRadixString(16)} returned, '
          '0x${expectedResult.toRadixString(16)} expected)');
}

/// `test_deflate_roundtrip()`.
void testDeflateRoundtrip(
    Uint8List input, int format, int compressionLevel, String testDataName) {
  final encoded = ByteArray();
  {
    final encoder = Encoder();
    expect(encoder.init(format, compressionLevel), BLResultCode.kSuccess,
        reason: 'Failed to initialize the encoder');
    expect(encoder.compress(encoded, BLModifyOp.kAppendGrow, input),
        BLResultCode.kSuccess);
  }
  final enc = encoded.view();

  for (final strategy in TestStrategy.values) {
    final decoder = Decoder();
    expect(decoder.init(format), BLResultCode.kSuccess,
        reason: 'Failed to initialize the decoder');

    final decoded = ByteArray();

    switch (strategy) {
      case TestStrategy.wholeData:
        final r = decoder.decode(decoded, enc);
        expect(r, BLResultCode.kSuccess,
            reason: 'Decompression failed ($strategy/$testDataName): '
                'input.size=${input.length} encoded.size=${enc.length} '
                'decoded.size=${decoded.size}');
      case TestStrategy.chunkedData:
      case TestStrategy.bytePerByte:
        final maxChunkSize =
            strategy == TestStrategy.chunkedData ? (enc.length + 15) ~/ 16 : 1;
        var i = 0;

        for (;;) {
          final chunkSize =
              enc.length - i < maxChunkSize ? enc.length - i : maxChunkSize;
          final result = decoder.decode(decoded, enc, i, chunkSize);

          if (result == BLResultCode.kSuccess) break;

          if (result == BLResultCode.kErrorDataTruncated) {
            i += chunkSize;
            if (i < enc.length) continue;
          }

          fail('Decompression failed ($strategy/$testDataName): '
              'result=0x${result.toRadixString(16)} input.size=${input.length} '
              'encoded.size=${enc.length} decoded.size=${decoded.size}');
        }
    }

    final n = input.length < decoded.size ? input.length : decoded.size;
    final mismatchIndex = compareDecodedData(input, decoded.data, n);
    expect(decoded.size, input.length,
        reason: "Input size and decoded size don't match "
            '($strategy/$testDataName): input.size=${input.length} '
            'encoded.size=${enc.length} decoded.size=${decoded.size} '
            '(first mismatching byte at $mismatchIndex)');
    expect(mismatchIndex, -1,
        reason: 'Decoded data is invalid ($strategy/$testDataName) at '
            'offset=$mismatchIndex');
  }
}

/// `test_deflate_litrunlen()`.
void testDeflateLitrunlen(int compressionLevel) {
  // Try to compress a file longer than 65535 bytes where no 2-byte sequence
  // (3 would be sufficient) is repeated <= 32768 bytes apart, and the
  // distribution of bytes remains constant throughout, and yet not all bytes
  // are used so the data is still slightly compressible. There will be no
  // matches in this data, but the compressor should still output a
  // compressed block, and this block should contain more than 65535
  // consecutive literals, which triggered the bug.
  testDeflateRoundtrip(
      gen('litrun', 0, 0), FormatType.kRaw, compressionLevel, 'litrunlen');
}

/// `test_deflate_random_data()`.
void testDeflateRandomData(int minBytes, int maxBytes, int sizeIncrement,
    int compressionLevel, TestRandomMode randomMode) {
  for (var n = minBytes; n <= maxBytes; n += sizeIncrement) {
    final rnd = BLRandom(0x1234 + n * 33);
    final b = BytesBuilder(copy: false);
    appendRandomBytes(b, rnd, n, randomMode.index);
    testDeflateRoundtrip(
        b.takeBytes(), FormatType.kRaw, compressionLevel, randomMode.name);
  }
}

void main() {
  test('test_deflate_empty_offset_code', () {
    // The content of this test comes from a libdeflate test -
    // `test_incomplete_codes.c`. Generate a DEFLATE stream containing a
    // "dynamic Huffman" block containing literals, but no offsets; and having
    // an empty offset code (all codeword lengths set to 0).
    final input = _write([
      ..._header(
          1, 0, 0, [0, 0, 1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 3]),
      // Litlen and offset codeword lengths:
      [0x0, 1], [54, 7], // presym_18, 11 + 54 zeroes
      [0x7, 3], // presym_1
      [0x1, 2], // presym_2
      [0x0, 1], [89, 7], // presym_18, 11 + 89 zeroes
      [0x0, 1], [78, 7], // presym_18, 11 + 78 zeroes
      [0x1, 2], // presym_2
      [0x3, 3], // presym_0
      // Litlen symbols:
      [0x0, 1], // litlensym_A
      [0x1, 2], // litlensym_B
      [0x0, 1], // litlensym_A
      [0x0, 1], // litlensym_A
      [0x3, 2], // litlensym_256 (end-of-block)
    ]);
    _expectDecoded(input, 'ABAA'.codeUnits);
  });

  test('test_deflate_singleton_litrunlen_code', () {
    // Test that a litrunlen code containing only one symbol is accepted.
    final input = _write([
      ..._header(
          1, 0, 0, [0, 0, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2]),
      [0, 1], [117, 7], // presym_18, 11 + 117 zeroes
      [0, 1], [117, 7], // presym_18, 11 + 117 zeroes
      [0x3, 2], // presym_1
      [0x1, 2], // presym_0
      [0x0, 1], // litlensym_256 (end-of-block)
    ]);
    _expectDecoded(input, const <int>[]);
  });

  test('test_deflate_singleton_offset_code', () {
    // Test that an offset code containing only one symbol is accepted.
    final input = _write([
      ..._header(
          1, 1, 0, [0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 2]),
      [0x0, 1], [117, 7], // presym_18, 11 + 117 zeroes
      [0x0, 1], [116, 7], // presym_18, 11 + 116 zeroes
      [0x1, 2], // presym_1
      [0x3, 2], // presym_2
      [0x3, 2], // presym_2
      [0x1, 2], // presym_1
      [0x0, 1], // litlensym_255
      [0x3, 2], // litlensym_257
      [0x0, 1], // offsetsym_0
      [0x1, 2], // litlensym_256
    ]);
    _expectDecoded(input, const <int>[255, 255, 255, 255]);
  });

  test('test_deflate_singleton_offset_code_notsymzero', () {
    // Test that an offset code containing only one symbol is accepted, even
    // if that symbol is not symbol 0. The codeword should be '0' in either
    // case.
    final input = _write([
      ..._header(
          1, 1, 1, [0, 0, 2, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 2]),
      [0x3, 2], [117, 7], // presym_18, 11 + 117 zeroes
      [0x3, 2], [115, 7], // presym_18, 11 + 115 zeroes
      [0x1, 2], // presym_2
      [0x1, 2], // presym_2
      [0x1, 2], // presym_2
      [0x1, 2], // presym_2
      [0x0, 2], // presym_0
      [0x2, 2], // presym_1
      [0x0, 2], // litlensym_254
      [0x2, 2], // litlensym_255
      [0x3, 2], // litlensym_257
      [0x0, 1], // offsetsym_1
      [0x1, 2], // litlensym_256
    ]);
    _expectDecoded(input, const <int>[254, 255, 254, 255, 254]);
  });

  test('test_deflate_too_many_codeword_lengths', () {
    // Test that DEFLATE decompression returns an error if a block header
    // contains too many encoded litlen and offset codeword lengths.
    final input = _write([
      ..._header(
          1, 0, 0, [0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]),
      [0x1, 1], [117, 7], // presym_18, 11 + 117 zeroes
      [0x1, 1], [116, 7], // presym_18, 11 + 116 zeroes
      [0x0, 1], // presym_1
      [0x0, 1], // presym_1
      [0x1, 1], [117, 7], // presym_18, 11 + 117 zeroes [!!! TOO MANY !!!]
      [0x0, 0], // litlensym_255
      [0x1, 1], // litlensym_256
    ]);
    testDeflateInvalidStreamWithData('too many codeword lengths',
        FormatType.kRaw, BLResultCode.kErrorDecompressionFailed, input);
  });

  test('test_deflate_overread', () {
    // The content of this test comes from a libdeflate test -
    // `test_overread.c`.
    final input = _write([
      ..._header(
          0, 0, 0, [0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]),
      [0, 1], // presym_1
      [1, 1], [117, 7], // presym_18, 11 + 117 zeroes
      [1, 1], [116, 7], // presym_18, 11 + 116 zeroes
      [0, 1], // presym_1
      [0, 1], // presym_1
    ]);
    // NOTE: The difference between Blend2D and libdeflate is that Blend2D
    // allows chunking, so if the data is incomplete Blend2D returns
    // `BL_ERROR_DATA_TRUNCATED` and expects used to provide the missing data.
    testDeflateInvalidStreamWithData('too many codeword lengths',
        FormatType.kRaw, BLResultCode.kErrorDataTruncated, input);
  });

  test('test_deflate_invalid_streams', () {
    final stream1 = Uint8List.fromList(const <int>[
      0x78, 0x9C, 0x15, 0xCA, 0xC1, 0x0D, 0xC3, 0x20, 0x0C, 0x00, 0xC0, 0x7F, //
      0xA6, 0xF0, 0x02, 0x40, 0xD2, 0x77, 0xE9, 0x2A, 0xC8, 0xA1, 0xA0, 0x5A, //
      0x4A, 0x89, 0x65, 0x1B, 0x29, 0xF2, 0xF4, 0x51, 0xEE, 0x3D, 0x31, 0x3D, //
      0x3A, 0x7C, 0xB6, 0xC4, 0xE0, 0x9C, 0xD4, 0x0E, 0x00, 0x00, 0x00, 0x3D, //
      0x85, 0xA7, 0x26, 0x08, 0x33, 0x87, 0xDE, 0xD7, 0xFA, 0x80, 0x80, 0x62, //
      0xD4, 0xB1, 0x32, 0x87, 0xE6, 0xD7, 0xFA, 0x80, 0x80, 0x62, 0xD4, 0xB1, //
      0x26, 0x61, 0x69, 0x9D, 0xAE, 0x1C, 0x53, 0x15, 0xD4, 0x5F, 0x7B, 0x22, //
      0x0B, 0x0D, 0x2B, 0x9D, 0x12, 0x32, 0x56, 0x0D, 0x4D, 0xFF, 0xB6, 0xDC, //
      0x8A, 0x02, 0x27, 0x38
    ]);

    final stream2 = Uint8List.fromList(const <int>[
      0x78, 0x9C, 0x15, 0xCA, 0xC1, 0x0D, 0xC3, 0x20, 0x0C, 0x00, 0xC0, 0x7F, //
      0xA6, 0xF0, 0x02, 0x40, 0xD2, 0x77, 0xE9, 0x2A, 0xC8, 0xA1, 0xA0, 0x5A, //
      0x4A, 0x89, 0x65, 0x1B, 0x29, 0xF2, 0xF4, 0x51, 0xEE, 0xFF, 0xFF, 0xFF, //
      0x03, 0x37, 0x08, 0x5F, 0x78, 0xC3, 0x16, 0xFC, 0xA0, 0x3D, 0x3A, 0x7C, //
      0x9D, 0xAE, 0x1C, 0x53, 0x15, 0xD4, 0x5F, 0x7B, 0x22, 0x0B, 0x0D, 0x2B, //
      0x9D, 0x12, 0x34, 0x56, 0x0D, 0x4D, 0xFF, 0xB6, 0xDC, 0x4E, 0xC9, 0x14, //
      0x67, 0x9C, 0x3E, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xBA, 0xEC, //
      0x0B, 0x1D
    ]);

    final stream3 = Uint8List.fromList(const <int>[
      0x78, 0x9C, 0xEA, 0xCA, 0xC1, 0x0D, 0xC3, 0x00, 0x5B, 0x2D, 0xEE, 0x7D, //
      0x31, 0x78, 0x9C, 0x15, 0xCA, 0xC1, 0x0D, 0xC3, 0x20, 0x0C, 0x00, 0x18, //
      0x31, 0x85, 0x07, 0x02, 0x40, 0x39, 0x13
    ]);

    final stream4 = Uint8List.fromList(const <int>[
      0x78, 0x9C, 0x15, 0xC6, 0xC1, 0x0D, 0xC3, 0x20, 0x0C, 0x00, 0xC0, 0x7F, //
      0xA6, 0xF0, 0x02, 0x40, 0xD2, 0x77, 0xE9, 0x2A, 0xC8, 0xA1, 0xA0, 0x5A, //
      0x4A, 0x89, 0x65, 0x1B, 0x29, 0xF2, 0xF4, 0x51, 0xEE, 0x7D, 0x30, 0x39, //
      0x13, 0x37, 0x08, 0x5F, 0x78, 0xC3, 0x16, 0xFC, 0xA0, 0x3D, 0x3A, 0x7C, //
      0xE0, 0x9C, 0x1B, 0x29, 0xF2, 0xF4, 0x51, 0xEE, 0xDF, 0xD2, 0x0C, 0x4E, //
      0x26, 0x08, 0x32, 0x87, 0x53, 0x15, 0xD4, 0x4D, 0xFF, 0xB6, 0xDC, 0x45, //
      0x8D, 0xC0, 0x3B, 0xA6, 0xF0, 0x40, 0xEE, 0x51, 0x02, 0x7D, 0x45, 0x8D, //
      0x2B, 0xCA
    ]);

    testDeflateInvalidStreamWithData('stream1', FormatType.kZlib,
        BLResultCode.kErrorDecompressionFailed, stream1);
    testDeflateInvalidStreamWithData('stream2', FormatType.kZlib,
        BLResultCode.kErrorDecompressionFailed, stream2);
    testDeflateInvalidStreamWithData('stream3', FormatType.kZlib,
        BLResultCode.kErrorDecompressionFailed, stream3);
    testDeflateInvalidStreamWithData('stream4', FormatType.kZlib,
        BLResultCode.kErrorDecompressionFailed, stream4);
  });

  group('compression_deflate round-trip', () {
    // `UNIT(compression_deflate)`: the sizes and increments of upstream,
    // multiplied by [k] (sparser) unless running the full test.
    final k = _full ? 1 : 37;
    for (var level = 0; level <= kMaxCompressionLevel; level++) {
      test('level $level', () {
        // The 125500 bytes of the litrunlen test are decoded byte per byte
        // too; without BLEND2D_FULL_TESTS only every 4th level runs it.
        if (_full || level % 4 == 0) testDeflateLitrunlen(level);
        testDeflateRandomData(1, 2000, 1 * k, level, TestRandomMode.repeats);
        testDeflateRandomData(1, 2000, 1 * k, level, TestRandomMode.nibbles);
        testDeflateRandomData(
            1, 2000, 1 * k, level, TestRandomMode.twoLiterals);
        testDeflateRandomData(1, 2000, 1 * k, level, TestRandomMode.zeros);

        testDeflateRandomData(
            2000, 5000, 13 * k, level, TestRandomMode.repeats);
        testDeflateRandomData(
            2000, 5000, 17 * k, level, TestRandomMode.nibbles);
        testDeflateRandomData(
            2000, 5000, 23 * k, level, TestRandomMode.twoLiterals);
        testDeflateRandomData(2000, 5000, 27 * k, level, TestRandomMode.zeros);

        testDeflateRandomData(
            5000, 10000, 133 * (_full ? 1 : 9), level, TestRandomMode.repeats);
        testDeflateRandomData(
            5000, 10000, 187 * (_full ? 1 : 9), level, TestRandomMode.nibbles);
        testDeflateRandomData(5000, 10000, 571 * (_full ? 1 : 9), level,
            TestRandomMode.twoLiterals);
        testDeflateRandomData(
            5000, 10000, 666 * (_full ? 1 : 9), level, TestRandomMode.zeros);

        // Without BLEND2D_FULL_TESTS only 10000 and 50000 bytes (upstream:
        // up to 500000 bytes in steps of 33333..99999).
        final maxBytes = _full ? 500000 : 50000;
        testDeflateRandomData(10000, maxBytes, _full ? 33333 : 40000, level,
            TestRandomMode.repeats);
        testDeflateRandomData(10000, maxBytes, _full ? 36666 : 40000, level,
            TestRandomMode.nibbles);
        testDeflateRandomData(10000, maxBytes, _full ? 76643 : 40000, level,
            TestRandomMode.twoLiterals);
        testDeflateRandomData(10000, maxBytes, _full ? 99999 : 40000, level,
            TestRandomMode.zeros);

        if (_full) {
          testDeflateRandomData(
              1000000, 5000000, 1691939, level, TestRandomMode.repeats);
          testDeflateRandomData(
              1000000, 5000000, 1491931, level, TestRandomMode.nibbles);
        }
      }, timeout: const Timeout.factor(8));
    }
  });

  group('zlib cross-check (dart:io)', () {
    final inputs = <String, Uint8List>{
      'text 40000': gen('text', 40000, 3),
      'rep 50000': gen('rep', 50000, 4),
      'mixed 70000': gen('mixed', 70000, 5),
      'rnd 3000': gen('rnd', 3000, 6),
      'zero 70000': gen('zero', 70000, 7),
      'nib 9000': gen('nib', 9000, 8),
      'text 61': gen('text', 61, 9),
    };

    test('decoder inflates zlib streams of every zlib level', () {
      for (final e in inputs.entries) {
        for (var level = 0; level <= 9; level++) {
          for (final raw in [true, false]) {
            final z = Uint8List.fromList(
                ZLibCodec(level: level, raw: raw).encode(e.value));
            final out = ByteArray();
            final decoder = Decoder()
              ..init(raw ? FormatType.kRaw : FormatType.kZlib);
            expect(decoder.decode(out, z), BLResultCode.kSuccess,
                reason: '${e.key} level $level raw=$raw');
            expect(out.toBytes(), e.value,
                reason: '${e.key} level $level raw=$raw');
          }
        }
      }
    });

    test('zlib inflates the streams of every encoder level', () {
      for (final e in inputs.entries) {
        for (var level = 0; level <= kMaxCompressionLevel; level++) {
          for (final format in [FormatType.kRaw, FormatType.kZlib]) {
            final encoder = Encoder()..init(format, level);
            final dst = ByteArray();
            expect(encoder.compress(dst, BLModifyOp.kAppendGrow, e.value),
                BLResultCode.kSuccess);
            final decoded =
                ZLibCodec(raw: format == FormatType.kRaw).decode(dst.toBytes());
            expect(decoded, e.value, reason: '${e.key} level $level');
          }
        }
      }
    });

    test('decoder and zlib agree on truncated zlib streams', () {
      final data = inputs['text 40000']!;
      final z = Uint8List.fromList(ZLibCodec(level: 6).encode(data));
      for (var len = 0; len < z.length; len += 97) {
        final out = ByteArray();
        final decoder = Decoder()..init(FormatType.kZlib);
        final r = decoder.decode(out, Uint8List.sublistView(z, 0, len));
        // A prefix of a valid stream is either incomplete or (when only the
        // ADLER32 is missing - not verified by the decoder) complete.
        expect(r == BLResultCode.kErrorDataTruncated || len >= z.length - 4,
            isTrue,
            reason: 'len=$len r=0x${r.toRadixString(16)}');
        // Whatever was decoded is a prefix of the data.
        expect(out.view(), data.sublist(0, out.size), reason: 'len=$len');
      }
    });
  });

  group('deviations from upstream (proven bugs)', () {
    test('compress() appends to a non-empty array', () {
      final input = gen('text', 1000, 1);
      final alone = ByteArray();
      Encoder()
        ..init(FormatType.kRaw, 6)
        ..compress(alone, BLModifyOp.kAppendGrow, input);

      final dst = ByteArray();
      for (var i = 0; i < 100; i++) {
        dst.append(i);
      }
      final encoder = Encoder()..init(FormatType.kRaw, 6);
      expect(encoder.compress(dst, BLModifyOp.kAppendGrow, input),
          BLResultCode.kSuccess);
      // Upstream truncates the array to the stream size (359 bytes here).
      expect(dst.size, 100 + alone.size);
      expect(dst.view().sublist(100), alone.view());
    });

    test('invalid offset symbol 30 in the fast decode loop', () {
      // compression_dump.cpp proof 2: a static Huffman block of 300 literals
      // 'a', a match (length 3) with the invalid offset symbol 30, then 400
      // literals 'b' and the end of block.
      final w = ByteArray();
      final bits = SimpleBitWriter(w);
      int rev(int code, int n) {
        var r = 0;
        for (var i = 0; i < n; i++) {
          r |= ((code >> i) & 1) << (n - 1 - i);
        }
        return r;
      }

      bits.append(1, 1);
      bits.append(1, 2);
      for (var i = 0; i < 300; i++) {
        bits.append(rev(0x30 + 0x61, 8), 8);
      }
      bits.append(rev(1, 7), 7);
      bits.append(rev(30, 5), 5);
      for (var i = 0; i < 400; i++) {
        bits.append(rev(0x30 + 0x62, 8), 8);
      }
      bits.append(0, 7);
      bits.finalize();
      final s = w.toBytes();
      expect('${s.length} ${fnv32(s).toRadixString(16)}', '703 62699b4c');

      for (final chunk in [0, 1]) {
        final out = ByteArray();
        final decoder = Decoder()..init(FormatType.kRaw);
        var r = 0;
        if (chunk == 0) {
          r = decoder.decode(out, s);
        } else {
          for (var i = 0; i < s.length; i++) {
            r = decoder.decode(out, s, i, 1);
            if (r != BLResultCode.kErrorDataTruncated) break;
          }
        }
        // Upstream: the same as the tail loops when the memory past the
        // decoder reads as an invalid entry, a garbage match otherwise.
        expect(r, BLResultCode.kErrorDecompressionFailed);
        expect('${out.size} ${fnv32(out.data, 0, out.size).toRadixString(16)}',
            '300 279e8f01');
      }
    });

    test('decode() after the stream was decoded', () {
      final input = gen('text', 1000, 1);
      final stream = ByteArray();
      Encoder()
        ..init(FormatType.kRaw, 6)
        ..compress(stream, BLModifyOp.kAppendGrow, input);

      // Upstream: kNeverReallocOutputBuffer reports an out of memory error.
      final d1 = Decoder()
        ..init(FormatType.kRaw, DecoderOptions.kNeverReallocOutputBuffer);
      final out1 = ByteArray()..reserve(input.length);
      expect(d1.decode(out1, stream.view()), BLResultCode.kSuccess);
      expect(d1.decode(out1, stream.view()), BLResultCode.kErrorOutOfMemory);

      // Upstream loops forever.
      final d2 = Decoder()..init(FormatType.kRaw);
      final out2 = ByteArray();
      expect(d2.decode(out2, stream.view()), BLResultCode.kSuccess);
      expect(d2.decode(out2, stream.view()), BLResultCode.kSuccess);
      expect(out2.view(), input);
    });
  });
}
