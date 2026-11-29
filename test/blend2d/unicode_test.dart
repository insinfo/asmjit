// Port of blend2d/unicode/unicode_test.cpp, plus a comparison with the
// validation and conversion results of upstream Blend2D recorded by
// tool/upstream_blend2d_compression/compression_dump.cpp in
// test/data/blend2d_unicode.txt.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/unicode/unicode.dart';
import 'package:test/test.dart';

import 'compression_corpus.dart';

final bool _le = Endian.host == Endian.little;

/// A string of [s] with `\0`..`\xFF` characters as bytes.
List<int> _b(String s) => s.codeUnits;

/// UTF-16 (native endian) bytes of the code units [units].
List<int> _u16(List<int> units) => [
      for (final u in units) ...(_le ? [u & 0xFF, u >> 8] : [u >> 8, u & 0xFF])
    ];

/// UTF-32 (native endian) bytes of the code points [cps].
List<int> _u32(List<int> cps) => [
      for (final c in cps)
        ...(_le
            ? [c & 0xFF, (c >> 8) & 0xFF, (c >> 16) & 0xFF, c >> 24]
            : [c >> 24, (c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF])
    ];

final class _TestEntry {
  final List<int> dst;
  final int dstEncoding;
  final List<int> src;
  final int srcEncoding;
  final int result;

  _TestEntry(
      this.dst, this.dstEncoding, this.src, this.srcEncoding, this.result);
}

void main() {
  const latin1 = BLTextEncoding.kLatin1;
  const utf8 = BLTextEncoding.kUtf8;
  const utf16 = BLTextEncoding.kUtf16;
  const utf32 = BLTextEncoding.kUtf32;
  const ok = BLResultCode.kSuccess;
  const truncated = BLResultCode.kErrorDataTruncated;
  const invalid = BLResultCode.kErrorInvalidString;

  final test1 = _b('Test');
  final testU16 = _u16(test1);
  final testU32 = _u32(test1);
  // A Czech word (Rain in english) with diacritic marks, at most 2 BYTEs per
  // character.
  final rainU8 = _b('\x44\xC3\xA9\xC5\xA1\xC5\xA5');
  final rainU16 = _u16([0x44, 0xE9, 0x161, 0x165]);

  test('unicode', () {
    final testEntries = <_TestEntry>[
      _TestEntry(test1, latin1, test1, latin1, ok),
      _TestEntry(test1, utf8, test1, latin1, ok),
      _TestEntry(test1, utf8, test1, utf8, ok),
      _TestEntry(test1, utf8, testU16, utf16, ok),
      _TestEntry(testU16, utf16, test1, utf8, ok),

      _TestEntry(rainU8, utf8, rainU16, utf16, ok),
      _TestEntry(rainU16, utf16, rainU8, utf8, ok),

      // Tests full-width digit zero (3 BYTEs per UTF-8 character).
      _TestEntry(_b('\xEF\xBC\x90'), utf8, _u16([0xFF10]), utf16, ok),
      _TestEntry(_u16([0xFF10]), utf16, _b('\xEF\xBC\x90'), utf8, ok),

      // Tests `kCharMax` character (4 BYTEs per UTF-8 character, the highest
      // possible unicode code-point).
      _TestEntry(
          _b('\xF4\x8F\xBF\xBF'), utf8, _u16([0xDBFF, 0xDFFF]), utf16, ok),
      _TestEntry(
          _u16([0xDBFF, 0xDFFF]), utf16, _b('\xF4\x8F\xBF\xBF'), utf8, ok),

      _TestEntry(test1, utf8, testU32, utf32, ok),
      _TestEntry(testU16, utf16, testU32, utf32, ok),
      _TestEntry(testU32, utf32, testU32, utf32, ok),
      _TestEntry(testU32, utf32, testU16, utf16, ok),
      _TestEntry(testU32, utf32, test1, latin1, ok),
      _TestEntry(testU32, utf32, test1, utf8, ok),

      // Truncated characters.
      _TestEntry([], utf8, _b('\xC5'), utf8, truncated),
      _TestEntry([], utf8, _b('\xEF'), utf8, truncated),
      _TestEntry([], utf8, _b('\xEF\xBC'), utf8, truncated),
      _TestEntry([], utf8, _b('\xF4'), utf8, truncated),
      _TestEntry([], utf8, _b('\xF4\x8F'), utf8, truncated),
      _TestEntry([], utf8, _b('\xF4\x8F\xBF'), utf8, truncated),

      // Truncated character at the end (the converter must output the
      // content, which was correct).
      _TestEntry(_b('a'), utf8, _b('a\xF4\x8F\xBF'), utf8, truncated),
      _TestEntry(_b('ab'), utf8, _b('ab\xF4\x8F\xBF'), utf8, truncated),
      _TestEntry(_b('TestString'), utf8, _b('TestString\xC5'), utf8, truncated),
      _TestEntry(
          _u16(_b('TestString')), utf16, _b('TestString\xC5'), utf8, truncated),

      // Invalid UTf-8 characters.
      _TestEntry([], utf8, _b('\x80'), utf8, invalid),
      _TestEntry([], utf8, _b('\xC1'), utf8, invalid),
      _TestEntry([], utf8, _b('\xF5\x8F\xBF\xBF'), utf8, invalid),
      _TestEntry([], utf8, _b('\x91\x8F\xBF\xBF'), utf8, invalid),
      _TestEntry([], utf8, _b('\xF6\x8F\xBF\xBF'), utf8, invalid),
      _TestEntry([], utf8, _b('\xF4\xFF\xBF\xBF'), utf8, invalid),

      // Overlong UTF-8 characters.
      _TestEntry([], utf8, _b('\xC0\xA0'), utf8, invalid),
    ];

    for (var i = 0; i < testEntries.length; i++) {
      final entry = testEntries[i];
      final output = Uint8List(32);
      final src = Uint8List.fromList(entry.src);

      final state = ConversionState();
      final result = convertUnicode(output, 0, 32, entry.dstEncoding, src, 0,
          src.length, entry.srcEncoding, state);

      expect(result, entry.result, reason: 'Entry #$i: result');
      expect(state.dstIndex, entry.dst.length, reason: 'Entry #$i: dst index');
      expect(output.sublist(0, state.dstIndex), entry.dst,
          reason: 'Entry #$i: output');
    }
  });

  test('unicode_io', () {
    // bl::Unicode::Utf8Reader
    {
      final data = Uint8List.fromList([
        0xE2, 0x82, 0xAC, // U+0020AC
        0xF0, 0x90, 0x8D, 0x88 // U+010348
      ]);

      final it = Utf8Reader(data, 0, data.length);

      expect(it.hasNext, isTrue);
      expect(it.next(IOFlags.kCalcIndex), BLResultCode.kSuccess);
      expect(it.uc, 0x0020AC);

      expect(it.hasNext, isTrue);
      expect(it.next(IOFlags.kCalcIndex), BLResultCode.kSuccess);
      expect(it.uc, 0x010348);

      expect(it.hasNext, isFalse);

      // Verify that sizes were calculated correctly.
      expect(it.byteIndex(0), 7);
      expect(it.utf8Index(0), 7);
      expect(it.utf16Index(0), 3); // 3 code-points (1 BMP and 1 SMP).
      expect(it.utf32Index(0), 2); // 2 code-points.

      final invalidData = Uint8List.fromList([0xE2, 0x82]);
      it.reset(invalidData, 0, invalidData.length);

      expect(it.hasNext, isTrue);
      expect(it.next(), BLResultCode.kErrorDataTruncated);

      // After error the iterator should not move.
      expect(it.hasNext, isTrue);
      expect(it.byteIndex(0), 0);
      expect(it.utf8Index(0), 0);
      expect(it.utf16Index(0), 0);
      expect(it.utf32Index(0), 0);
    }

    // bl::Unicode::Utf16Reader
    {
      final data = Uint8List.fromList(_u16([
        0x20AC, // U+0020AC
        0xD800, 0xDF48 // U+010348
      ]));

      final it = Utf16Reader(data, 0, data.length);

      expect(it.hasNext, isTrue);
      expect(it.next(IOFlags.kCalcIndex), BLResultCode.kSuccess);
      expect(it.uc, 0x0020AC);

      expect(it.hasNext, isTrue);
      expect(it.next(IOFlags.kCalcIndex), BLResultCode.kSuccess);
      expect(it.uc, 0x010348);

      expect(it.hasNext, isFalse);

      // Verify that sizes were calculated correctly.
      expect(it.byteIndex(0), 6);
      expect(it.utf8Index(0), 7);
      expect(it.utf16Index(0), 3); // 3 code-points (1 BMP and 1 SMP).
      expect(it.utf32Index(0), 2); // 2 code-points.

      final invalidData = Uint8List.fromList(_u16([0xD800]));
      it.reset(invalidData, 0, invalidData.length);

      expect(it.hasNext, isTrue);
      expect(it.next(IOFlags.kCalcIndex | IOFlags.kStrict),
          BLResultCode.kErrorDataTruncated);

      // After an error the iterator should not move.
      expect(it.hasNext, isTrue);
      expect(it.byteIndex(0), 0);
      expect(it.utf8Index(0), 0);
      expect(it.utf16Index(0), 0);
      expect(it.utf32Index(0), 0);

      // However, this should pass in non-strict mode.
      expect(it.next(), BLResultCode.kSuccess);
      expect(it.hasNext, isFalse);
    }

    // bl::Unicode::Utf32Reader
    {
      final data = Uint8List.fromList(_u32([0x0020AC, 0x010348]));

      final it = Utf32Reader(data, 0, data.length);

      expect(it.hasNext, isTrue);
      expect(it.next(IOFlags.kCalcIndex), BLResultCode.kSuccess);
      expect(it.uc, 0x0020AC);

      expect(it.hasNext, isTrue);
      expect(it.next(IOFlags.kCalcIndex), BLResultCode.kSuccess);
      expect(it.uc, 0x010348);

      expect(it.hasNext, isFalse);

      // Verify that sizes were calculated correctly.
      expect(it.byteIndex(0), 8);
      expect(it.utf8Index(0), 7);
      expect(it.utf16Index(0), 3); // 3 code-points (1 BMP and 1 SMP).
      expect(it.utf32Index(0), 2); // 2 code-points.

      final invalidData = Uint8List.fromList(_u32([0xD800]));
      it.reset(invalidData, 0, invalidData.length);

      expect(it.hasNext, isTrue);
      expect(it.next(IOFlags.kCalcIndex | IOFlags.kStrict),
          BLResultCode.kErrorInvalidString);

      // After an error the iterator should not move.
      expect(it.hasNext, isTrue);
      expect(it.byteIndex(0), 0);
      expect(it.utf8Index(0), 0);
      expect(it.utf16Index(0), 0);
      expect(it.utf32Index(0), 0);

      // However, this should pass in non-strict mode.
      expect(it.next(), BLResultCode.kSuccess);
      expect(it.hasNext, isFalse);
    }

    // bl::Unicode::Utf8Writer
    {
      final dst = Uint8List(7);
      final writer = Utf8Writer(dst, 0, dst.length);

      expect(writer.write(0x20AC), BLResultCode.kSuccess);
      expect(dst.sublist(0, 3), [0xE2, 0x82, 0xAC]);

      expect(writer.write(0x010348), BLResultCode.kSuccess);
      expect(dst.sublist(3, 7), [0xF0, 0x90, 0x8D, 0x88]);
      expect(writer.atEnd, isTrue);

      writer.reset(0, 1);
      expect(writer.write(0x20AC), BLResultCode.kErrorNoSpaceLeft);
      expect(writer.write(0x0080), BLResultCode.kErrorNoSpaceLeft);
      expect(writer.write(0x00C1), BLResultCode.kErrorNoSpaceLeft);

      // We have only one byte left so this must pass...
      expect(writer.write(0x61), BLResultCode.kSuccess);
      expect(writer.atEnd, isTrue);

      writer.reset(0, 2);
      expect(writer.write(0x20AC), BLResultCode.kErrorNoSpaceLeft);
      expect(writer.write(0x00C1), BLResultCode.kSuccess);
      expect(dst.sublist(0, 2), [0xC3, 0x81]);
      expect(writer.atEnd, isTrue);
      expect(writer.write(0x61), BLResultCode.kErrorNoSpaceLeft);
    }

    // bl::Unicode::Utf16Writer
    {
      final dst = Uint8List(6);
      final view = ByteData.sublistView(dst);
      final writer = Utf16Writer(dst, 0, 3);

      expect(writer.write(0x010348), BLResultCode.kSuccess);
      expect(view.getUint16(0, Endian.host), 0xD800);
      expect(view.getUint16(2, Endian.host), 0xDF48);

      expect(writer.write(0x010348), BLResultCode.kErrorNoSpaceLeft);
      expect(writer.write(0x20AC), BLResultCode.kSuccess);
      expect(view.getUint16(4, Endian.host), 0x20AC);
      expect(writer.atEnd, isTrue);
    }
  });

  group('upstream', () {
    final lines = readDataLines('blend2d_unicode.txt');
    final inputs = <String, Uint8List>{};
    Uint8List input(String kind, String n, String seed) => inputs.putIfAbsent(
        '$kind $n $seed',
        () => unicodeInput(kind, int.parse(n), int.parse(seed)));
    int kindEncoding(String kind) => kind.startsWith('u8')
        ? utf8
        : kind.startsWith('u16')
            ? utf16
            : kind.startsWith('u32')
                ? utf32
                : latin1;

    test('validation of ${lines.where((l) => l[0] == 'V').length} inputs', () {
      for (final line in lines.where((l) => l[0] == 'V')) {
        final f = line.split(' ');
        final data = input(f[1], f[2], f[3]);
        final vs = ValidationState();
        final r = blValidateUnicode(data, 0, data.length, int.parse(f[4]), vs);
        expect(
            '${r.toRadixString(16)} ${vs.utf8Index} ${vs.utf16Index} '
            '${vs.utf32Index}',
            f.sublist(5).join(' '),
            reason: line);
      }
    });

    test('${lines.where((l) => l[0] == 'C').length} conversions', () {
      for (final line in lines.where((l) => l[0] == 'C')) {
        final f = line.split(' ');
        final data = input(f[1], f[2], f[3]);
        final dstEncoding = int.parse(f[4]);
        final dstSize = int.parse(f[5]);
        final dst = Uint8List(dstSize + 16)..fillRange(0, dstSize + 16, 0xEE);
        final cs = ConversionState();
        final r = convertUnicode(dst, 0, dstSize, dstEncoding, data, 0,
            data.length, kindEncoding(f[1]), cs);
        final shown = cs.dstIndex < dstSize ? cs.dstIndex : dstSize;
        expect(
            '${r.toRadixString(16)} ${cs.dstIndex} ${cs.srcIndex} '
                    '${hex(dst, 0, shown)}'
                .trimRight(),
            f.sublist(6).join(' ').trimRight(),
            reason: line);
      }
    });
  });
}
