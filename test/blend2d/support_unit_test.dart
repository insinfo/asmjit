// Ports of upstream's unit tests blend2d/support/intops_test.cpp,
// blend2d/support/math_test.cpp, blend2d/core/rgba_test.cpp and
// blend2d/core/random_test.cpp (same cases and expectations), plus checks of
// core/runtime.dart and of the BLVar equality registration of the modules.
//
// math_test compares `Math::trunc/floor/ceil/nearby` with the C library on
// 1M inputs; here the reference is dart:math (`truncateToDouble()`,
// `floorToDouble()`, `ceilToDouble()`) and, for `nearby()` (`rint`), an
// independent round-half-even computation. kRoundRandomCount is reduced to
// 100000 to keep test time modest (the inputs are the same BLRandom stream).

import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';
import 'package:asmjit/src/blend2d/support/intops.dart';
import 'package:asmjit/src/blend2d/support/math.dart';
import 'package:test/test.dart';

bool checkConsecutiveBitMask(int x) {
  if (x == 0) return false;
  int m = x;
  while ((m & 0x1) == 0) {
    m >>>= 1;
  }
  return ((m + 1) & m) == 0;
}

/// Reference `rint()` (round half to even) built from floor().
double refNearby(double x) {
  if (!x.isFinite) return x;
  final double f = x.floorToDouble();
  final double d = x - f;
  double r;
  if (d > 0.5) {
    r = f + 1.0;
  } else if (d < 0.5) {
    r = f;
  } else {
    r = (f % 2.0 == 0.0) ? f : f + 1.0;
  }
  return r == 0.0 ? (x.isNegative ? -0.0 : 0.0) : r;
}

void main() {
  group('support_intops', () {
    test('alignment', () {
      expect(IntOps.isAligned(0xFFFF, 4), isFalse);
      expect(IntOps.isAligned(0xFFF4, 4), isTrue);
      expect(IntOps.isAligned(0xFFF8, 8), isTrue);
      expect(IntOps.isAligned(0xFFF0, 16), isTrue);

      for (int i = 0; i < 64; i++) {
        expect(IntOps.isPowerOf2(1 << i), isTrue);
        expect(IntOps.isPowerOf2((1 << i) ^ 0x001101), isFalse);
      }

      expect(IntOps.alignUp(0xFFFF, 4), 0x10000);
      expect(IntOps.alignUp(0xFFF4, 4), 0x0FFF4);
      expect(IntOps.alignUp(0xFFF8, 8), 0x0FFF8);
      expect(IntOps.alignUp(0xFFF0, 16), 0x0FFF0);
      expect(IntOps.alignUp(0xFFF0, 32), 0x10000);

      expect(IntOps.alignUpDiff(0xFFFF, 4), 1);
      expect(IntOps.alignUpDiff(0xFFF4, 4), 0);
      expect(IntOps.alignUpDiff(0xFFF8, 8), 0);
      expect(IntOps.alignUpDiff(0xFFF0, 16), 0);
      expect(IntOps.alignUpDiff(0xFFF0, 32), 16);

      expect(IntOps.alignUpPowerOf2(0x0000), 0x00000);
      expect(IntOps.alignUpPowerOf2(0xFFFF), 0x10000);
      expect(IntOps.alignUpPowerOf2(0xF123), 0x10000);
      expect(IntOps.alignUpPowerOf2(0x0F00), 0x01000);
      expect(IntOps.alignUpPowerOf2(0x0100), 0x00100);
      expect(IntOps.alignUpPowerOf2(0x1001), 0x02000);
    });

    test('arithmetic', () {
      final OverflowFlag of = OverflowFlag();

      // add_overflow<int32_t>
      expect(IntOps.addOverflowI32(0, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.addOverflowI32(0, 1, of) == 1 && !of.isSet, isTrue);
      expect(IntOps.addOverflowI32(1, 0, of) == 1 && !of.isSet, isTrue);
      expect(
          IntOps.addOverflowI32(2147483647, 0, of) == 2147483647 && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowI32(0, 2147483647, of) == 2147483647 && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowI32(2147483647, -1, of) == 2147483646 && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowI32(-1, 2147483647, of) == 2147483646 && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowI32(-2147483647, 0, of) == -2147483647 && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowI32(0, -2147483647, of) == -2147483647 && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowI32(-2147483647, -1, of) == -2147483647 - 1 &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowI32(-1, -2147483647, of) == -2147483647 - 1 &&
              !of.isSet,
          isTrue);

      void expectOf(void Function() f) {
        f();
        expect(of.isSet, isTrue);
        of.reset();
      }

      expectOf(() => IntOps.addOverflowI32(2147483647, 1, of));
      expectOf(() => IntOps.addOverflowI32(1, 2147483647, of));
      expectOf(() => IntOps.addOverflowI32(-2147483647, -2, of));
      expectOf(() => IntOps.addOverflowI32(-2, -2147483647, of));

      // add_overflow<uint32_t>
      expect(IntOps.addOverflowU32(0, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.addOverflowU32(0, 1, of) == 1 && !of.isSet, isTrue);
      expect(IntOps.addOverflowU32(1, 0, of) == 1 && !of.isSet, isTrue);
      expect(
          IntOps.addOverflowU32(2147483647, 1, of) == 2147483648 && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowU32(1, 2147483647, of) == 2147483648 && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowU32(0xFFFFFFFF, 0, of) == 0xFFFFFFFF && !of.isSet,
          isTrue);
      expect(
          IntOps.addOverflowU32(0, 0xFFFFFFFF, of) == 0xFFFFFFFF && !of.isSet,
          isTrue);
      expectOf(() => IntOps.addOverflowU32(0xFFFFFFFF, 1, of));
      expectOf(() => IntOps.addOverflowU32(1, 0xFFFFFFFF, of));
      expectOf(() => IntOps.addOverflowU32(0x80000000, 0xFFFFFFFF, of));
      expectOf(() => IntOps.addOverflowU32(0xFFFFFFFF, 0x80000000, of));
      expectOf(() => IntOps.addOverflowU32(0xFFFFFFFF, 0xFFFFFFFF, of));

      // sub_overflow<int32_t>
      expect(IntOps.subOverflowI32(0, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.subOverflowI32(0, 1, of) == -1 && !of.isSet, isTrue);
      expect(IntOps.subOverflowI32(1, 0, of) == 1 && !of.isSet, isTrue);
      expect(IntOps.subOverflowI32(0, -1, of) == 1 && !of.isSet, isTrue);
      expect(IntOps.subOverflowI32(-1, 0, of) == -1 && !of.isSet, isTrue);
      expect(
          IntOps.subOverflowI32(2147483647, 1, of) == 2147483646 && !of.isSet,
          isTrue);
      expect(
          IntOps.subOverflowI32(2147483647, 2147483647, of) == 0 && !of.isSet,
          isTrue);
      expect(
          IntOps.subOverflowI32(-2147483647, 1, of) == -2147483647 - 1 &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.subOverflowI32(-2147483647, -1, of) == -2147483646 &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.subOverflowI32(-2147483647, -2147483647, of) == 0 && !of.isSet,
          isTrue);
      expect(
          IntOps.subOverflowI32(-2147483648, -2147483648, of) == 0 && !of.isSet,
          isTrue);
      expectOf(() => IntOps.subOverflowI32(-2, 2147483647, of));
      expectOf(() => IntOps.subOverflowI32(-2147483647, 2, of));
      expectOf(() => IntOps.subOverflowI32(-2147483647, 2147483647, of));
      expectOf(() => IntOps.subOverflowI32(-2147483648, 2147483647, of));
      expectOf(() => IntOps.subOverflowI32(2147483647, -2147483647, of));
      expectOf(() => IntOps.subOverflowI32(2147483647, -2147483648, of));

      // sub_overflow<uint32_t>
      expect(IntOps.subOverflowU32(0, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.subOverflowU32(1, 0, of) == 1 && !of.isSet, isTrue);
      expect(
          IntOps.subOverflowU32(0xFFFFFFFF, 0, of) == 0xFFFFFFFF && !of.isSet,
          isTrue);
      expect(
          IntOps.subOverflowU32(0xFFFFFFFF, 0xFFFFFFFF, of) == 0 && !of.isSet,
          isTrue);
      expectOf(() => IntOps.subOverflowU32(0, 1, of));
      expectOf(() => IntOps.subOverflowU32(1, 2, of));
      expectOf(() => IntOps.subOverflowU32(0, 0xFFFFFFFF, of));
      expectOf(() => IntOps.subOverflowU32(1, 0xFFFFFFFF, of));
      expectOf(() => IntOps.subOverflowU32(0, 0x7FFFFFFF, of));
      expectOf(() => IntOps.subOverflowU32(1, 0x7FFFFFFF, of));
      expectOf(() => IntOps.subOverflowU32(0x7FFFFFFE, 0x7FFFFFFF, of));
      expectOf(() => IntOps.subOverflowU32(0xFFFFFFFE, 0xFFFFFFFF, of));

      // mul_overflow<int32_t>
      expect(IntOps.mulOverflowI32(0, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI32(0, 1, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI32(1, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI32(1, 1, of) == 1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI32(1, -1, of) == -1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI32(-1, 1, of) == -1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI32(-1, -1, of) == 1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI32(32768, 65535, of) == 2147450880 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI32(32768, -65535, of) == -2147450880 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI32(-32768, 65535, of) == -2147450880 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI32(-32768, -65535, of) == 2147450880 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI32(2147483647, 1, of) == 2147483647 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI32(1, 2147483647, of) == 2147483647 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI32(-2147483648, 1, of) == -2147483648 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI32(1, -2147483648, of) == -2147483648 && !of.isSet,
          isTrue);
      expectOf(() => IntOps.mulOverflowI32(65535, 65535, of));
      expectOf(() => IntOps.mulOverflowI32(65535, -65535, of));
      expectOf(() => IntOps.mulOverflowI32(-65535, 65535, of));
      expectOf(() => IntOps.mulOverflowI32(-65535, -65535, of));
      expectOf(() => IntOps.mulOverflowI32(2147483647, 2147483647, of));
      expectOf(() => IntOps.mulOverflowI32(2147483647, -2147483648, of));
      expectOf(() => IntOps.mulOverflowI32(-2147483648, 2147483647, of));
      expectOf(() => IntOps.mulOverflowI32(-2147483648, -2147483648, of));

      // mul_overflow<uint32_t>
      expect(IntOps.mulOverflowU32(0, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowU32(0, 1, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowU32(1, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowU32(1, 1, of) == 1 && !of.isSet, isTrue);
      expect(
          IntOps.mulOverflowU32(0x10000000, 15, of) == 0xF0000000 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowU32(15, 0x10000000, of) == 0xF0000000 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowU32(0xFFFFFFFF, 1, of) == 0xFFFFFFFF && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowU32(1, 0xFFFFFFFF, of) == 0xFFFFFFFF && !of.isSet,
          isTrue);
      expectOf(() => IntOps.mulOverflowU32(0xFFFFFFFF, 2, of));
      expectOf(() => IntOps.mulOverflowU32(2, 0xFFFFFFFF, of));
      expectOf(() => IntOps.mulOverflowU32(0x80000000, 2, of));
      expectOf(() => IntOps.mulOverflowU32(2, 0x80000000, of));

      // mul_overflow<int64_t>
      expect(IntOps.mulOverflowI64(0, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI64(0, 1, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI64(1, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI64(1, 1, of) == 1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI64(1, -1, of) == -1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI64(-1, 1, of) == -1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI64(-1, -1, of) == 1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowI64(32768, 65535, of) == 2147450880 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(32768, -65535, of) == -2147450880 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(-32768, 65535, of) == -2147450880 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(-32768, -65535, of) == 2147450880 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(2147483647, 1, of) == 2147483647 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(1, 2147483647, of) == 2147483647 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(-2147483648, 1, of) == -2147483648 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(1, -2147483648, of) == -2147483648 && !of.isSet,
          isTrue);
      expect(IntOps.mulOverflowI64(65535, 65535, of) == 4294836225 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(65535, -65535, of) == -4294836225 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(-65535, 65535, of) == -4294836225 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(-65535, -65535, of) == 4294836225 && !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(2147483647, 2147483647, of) ==
                  4611686014132420609 &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(2147483647, -2147483648, of) ==
                  -4611686016279904256 &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(-2147483648, 2147483647, of) ==
                  -4611686016279904256 &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(-2147483648, -2147483648, of) ==
                  4611686018427387904 &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(0x7FFFFFFFFFFFFFFF, 1, of) ==
                  0x7FFFFFFFFFFFFFFF &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowI64(1, 0x7FFFFFFFFFFFFFFF, of) ==
                  0x7FFFFFFFFFFFFFFF &&
              !of.isSet,
          isTrue);
      expectOf(() => IntOps.mulOverflowI64(0x7FFFFFFFFFFFFFFF, 2, of));
      expectOf(() => IntOps.mulOverflowI64(2, 0x7FFFFFFFFFFFFFFF, of));
      expectOf(() =>
          IntOps.mulOverflowI64(0x7FFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF, of));
      expectOf(() =>
          IntOps.mulOverflowI64(0x7FFFFFFFFFFFFFFF, -0x7FFFFFFFFFFFFFFF, of));
      expectOf(() =>
          IntOps.mulOverflowI64(-0x7FFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF, of));
      expectOf(() =>
          IntOps.mulOverflowI64(-0x7FFFFFFFFFFFFFFF, -0x7FFFFFFFFFFFFFFF, of));

      // mul_overflow<uint64_t>
      expect(IntOps.mulOverflowU64(0, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowU64(0, 1, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowU64(1, 0, of) == 0 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowU64(1, 1, of) == 1 && !of.isSet, isTrue);
      expect(
          IntOps.mulOverflowU64(0x1000000000000000, 15, of) ==
                  -0x1000000000000000 &&
              !of.isSet,
          isTrue);
      expect(
          IntOps.mulOverflowU64(15, 0x1000000000000000, of) ==
                  -0x1000000000000000 &&
              !of.isSet,
          isTrue);
      expect(IntOps.mulOverflowU64(-1, 1, of) == -1 && !of.isSet, isTrue);
      expect(IntOps.mulOverflowU64(1, -1, of) == -1 && !of.isSet, isTrue);
      expectOf(() => IntOps.mulOverflowU64(-1, 2, of));
      expectOf(() => IntOps.mulOverflowU64(2, -1, of));
      expectOf(() => IntOps.mulOverflowU64(1 << 63, 2, of));
      expectOf(() => IntOps.mulOverflowU64(2, 1 << 63, of));
    });

    test('bit manipulation', () {
      expect(IntOps.shlI32(0x00001111, 16), 0x11110000);
      expect(IntOps.shl32(0x00001111, 16), 0x11110000);
      expect(IntOps.shrI32(0x11110000, 16), 0x00001111);
      expect(IntOps.shr32(0x11110000, 16), 0x00001111);
      expect(IntOps.sar32(0xFFFF0000, 16), 0xFFFFFFFF);

      expect(IntOps.rol32(0x00100000, 16), 0x00000010);
      expect(IntOps.ror32(0x00001000, 16), 0x10000000);

      for (final int Function(int) clz in <int Function(int)>[
        IntOps.clz32,
        IntOps.clzStatic32
      ]) {
        expect(clz(1), 31);
        expect(clz(2), 30);
        expect(clz(3), 30);
        expect(clz(0x80000000), 0);
        expect(clz(0x88888888), 0);
        expect(clz(0x11111111), 3);
        expect(clz(0x12345678), 3);
      }
      for (int i = 0; i < 32; i++) {
        expect(IntOps.clz32(1 << i), 31 - i);
        expect(IntOps.clz32(0xFFFFFFFF >>> i), i);
      }

      for (final int Function(int) ctz in <int Function(int)>[
        IntOps.ctz32,
        IntOps.ctzStatic32
      ]) {
        expect(ctz(1), 0);
        expect(ctz(2), 1);
        expect(ctz(3), 0);
        expect(ctz(0x80000000), 31);
        expect(ctz(0x88888888), 3);
        expect(ctz(0x11111111), 0);
        expect(ctz(0x12345678), 3);
      }
      for (int i = 0; i < 32; i++) {
        expect(IntOps.ctz32(1 << i), i);
        expect(IntOps.ctz32((0xFFFFFFFF << i) & 0xFFFFFFFF), i);
      }

      for (int i = 0; i <= 0xFFFF; i++) {
        expect(IntOps.isBitMaskConsecutive32(i), checkConsecutiveBitMask(i),
            reason: 'i=$i');
      }
    });

    test('byteswap', () {
      expect(IntOps.toI16(IntOps.byteSwap16(0x0102)), 0x0201);
      expect(IntOps.byteSwap16(0x0102), 0x0201);
      expect(IntOps.byteSwap24(0x00010203), 0x00030201);
      expect(IntOps.byteSwap32(0x01020304), 0x04030201);
      expect(IntOps.byteSwap64(0x0102030405060708), 0x0807060504030201);
    });

    test('clamp', () {
      expect(blClampInt(-1, 100, 1000), 100);
      expect(blClampInt(99, 100, 1000), 100);
      expect(blClampInt(1044, 100, 1000), 1000);
      expect(blClamp(-1.0, 100.0, 1000.0), 100.0);
      expect(blClamp(99.0, 100.0, 1000.0), 100.0);
      expect(blClamp(1044.0, 100.0, 1000.0), 1000.0);

      expect(IntOps.clampToByte(-1), 0);
      expect(IntOps.clampToByte(42), 42);
      expect(IntOps.clampToByte(255), 0xFF);
      expect(IntOps.clampToByte(256), 0xFF);
      expect(IntOps.clampToByte(0x7FFFFFFF), 0xFF);
      expect(IntOps.clampToByteU32(0x7FFFFFFF), 0xFF);
      expect(IntOps.clampToByteU32(0xFFFFFFFF), 0xFF);

      expect(IntOps.clampToWord(-1), 0);
      expect(IntOps.clampToWord(42), 42);
      expect(IntOps.clampToWord(0xFFFF), 0xFFFF);
      expect(IntOps.clampToWord(0x10000), 0xFFFF);
      expect(IntOps.clampToWordU32(0x10000), 0xFFFF);
      expect(IntOps.clampToWord(0x7FFFFFFF), 0xFFFF);
      expect(IntOps.clampToWordU32(0x7FFFFFFF), 0xFFFF);
      expect(IntOps.clampToWordU32(0xFFFFFFFF), 0xFFFF);
    });

    test('popcnt', () {
      const List<int> bitWordData = <int>[
        0xFFFFFFFF, 0x11881111, 0x10000000, 0x08000000, //
        0x00000001, 0x00000008, 0xFFFFFFFF, 0xFFFFFFFF,
        0xFEFEFEFE, 0xCCCCCCCC, 0xBACFE1D9, 0x11100111,
        0x12DFEAAA, 0xFE1290AA, 0xF1018021, 0x00000000,
        0x23467111, 0x11111111, 0x137F137F,
      ];
      for (int i = 1; i < bitWordData.length; i++) {
        final PopCounterSimple32 simple = PopCounterSimple32();
        final PopCounterHarleySeal32 harleySeal = PopCounterHarleySeal32();
        simple.addArray(bitWordData, 0, i);
        harleySeal.addArray(bitWordData, 0, i);
        expect(simple.get(), harleySeal.get());
      }
    });
  });

  test('math', () {
    const int kRoundRandomCount = 100000;

    final List<double> roundIntsF32 = <double>[
      -4503599627370496.0, -274877906944.0, -8589934592.0, -536870912.0, //
      -134217728.0, -8388608.0, -8388607.0, -7066973.0, -7066972.0,
      -6066973.0, -6066972.0, -60672.0, -60673.0, -1001.0, -100.0, -10.5,
      -2.5, -1.5, -1.3, -1.13, -1.0, -0.9, -0.5, -0.1, 0.0, 0.1, 0.5, 0.9,
      1.0, 1.13, 1.3, 1.5, 2.5, 10.5, 100.0, 1001.0, 60672.0, 60673.0,
      6066972.0, 6066973.0, 7066972.0, 7066973.0, 8388607.0, 8388608.0,
      134217728.0, 536870912.0, 8589934592.0, 274877906944.0,
      4503599627370496.0,
    ].map(Math.f32).toList();

    const List<double> roundIntsF64 = <double>[
      -4503599627370496.0, -4503599627370491.1, -2251799813685248.0, //
      -2251799813685247.0, -2251799813685246.0, -274877906944.1,
      -274877906944.0, -8589934592.3, -8589934592.0, -536870913.5,
      -536870912.0, -134217727.5, -134217728.0, -8388608.0, -8388607.0,
      -7066973.0, -7066972.0, -6066973.0, -6066972.0, -60672.0, -60673.0,
      -1001.0, -100.0, -1.0, 0.0, 1.0, 100.0, 1001.0, 60672.0, 60673.0,
      6066972.0, 6066973.0, 7066972.0, 7066973.0, 8388607.0, 8388608.0,
      8388608.3, 134217728.0, 536870912.0, 536870913.44, 8589934592.0,
      8589934592.99, 274877906944.0, 274877906944.1, 2251799813685246.0,
      2251799813685247.0, 2251799813685248.0, 3390239813685248.0,
      3693847462732321.0, 3693847462732322.0, 3893847462732319.0,
      3993847462732321.0, 3993847462732322.0, 4193847462732321.0,
      4193847462732322.0, 4393847462732321.0, 4393847462732322.0,
      4493847462732321.0, 4493847462732322.0, 4503599627370491.1,
      4503599627370496.0, 8.4499309581281154e+50,
    ];

    final BLRandom rnd = BLRandom(0x123456789ABCDEF);
    final double f1e25 = Math.f32(1e25);
    double rndF32() {
      final double sign = rnd.nextDouble() < 0.5 ? 1.0 : -1.0;
      return Math.f32(Math.f32(Math.f32(rnd.nextDouble()) * f1e25) * sign);
    }

    double rndF64() {
      final double sign = rnd.nextDouble() < 0.5 ? 1.0 : -1.0;
      return rnd.nextDouble() * 1e52 * sign;
    }

    void checkF32(double Function(double) a, double Function(double) b) {
      for (int i = 0; i < kRoundRandomCount; i++) {
        final double x = i < roundIntsF32.length ? roundIntsF32[i] : rndF32();
        expect(Math.f32ToBits(a(x)), Math.f32ToBits(b(x)), reason: 'x=$x');
      }
    }

    void checkF64(double Function(double) a, double Function(double) b) {
      for (int i = 0; i < kRoundRandomCount; i++) {
        final double x = i < roundIntsF64.length ? roundIntsF64[i] : rndF64();
        expect(Math.f64ToBits(a(x)), Math.f64ToBits(b(x)), reason: 'x=$x');
      }
    }

    checkF32(Math.trunc, (double x) => Math.f32(x.truncateToDouble()));
    checkF64(Math.trunc, (double x) => x.truncateToDouble());
    checkF32(Math.floor, (double x) => Math.f32(x.floorToDouble()));
    checkF64(Math.floor, (double x) => x.floorToDouble());
    checkF32(Math.ceil, (double x) => Math.f32(x.ceilToDouble()));
    checkF64(Math.ceil, (double x) => x.ceilToDouble());
    checkF32(Math.nearbyF32, refNearby);
    checkF64(Math.nearby, refNearby);

    // floor_to_int(): the float and double cases are the same values.
    const List<double> vals = <double>[
      -1.5, -0.9, -0.5, -0.1, 0.0, 0.1, 0.5, 0.9, 1.5, //
    ];
    const List<int> floorExp = <int>[-2, -1, -1, -1, 0, 0, 0, 0, 1];
    const List<int> ceilExp = <int>[-1, 0, 0, 0, 0, 1, 1, 1, 2];
    const List<int> truncExp = <int>[-1, 0, 0, 0, 0, 0, 0, 0, 1];
    const List<int> roundExp = <int>[-1, -1, 0, 0, 0, 0, 1, 1, 2];
    for (int i = 0; i < vals.length; i++) {
      for (final double v in <double>[Math.f32(vals[i]), vals[i]]) {
        expect(Math.floorToInt(v), floorExp[i]);
        expect(Math.ceilToInt(v), ceilExp[i]);
        expect(Math.truncToInt(v), truncExp[i]);
        expect(Math.roundToInt(v), roundExp[i]);
      }
    }

    expect(Math.frac(0.00), 0.00);
    expect(Math.frac(1.00), 0.00);
    expect(Math.frac(1.25), 0.25);
    expect(Math.frac(1.75), 0.75);
    expect(Math.frac(-1.00), 0.00);
    expect(Math.frac(-1.25), 0.75);
    expect(Math.frac(-1.75), 0.25);

    expect(Math.isBetween0And1(0.0), isTrue);
    expect(Math.isBetween0And1(0.5), isTrue);
    expect(Math.isBetween0And1(1.0), isTrue);
    expect(Math.isBetween0And1(-0.0), isTrue);
    expect(Math.isBetween0And1(-1.0), isFalse);
    expect(Math.isBetween0And1(1.001), isFalse);
    expect(Math.isBetween0And1(Math.f32(1.001)), isFalse);

    final Float64List roots = Float64List(3);
    // x^2 + 4x + 4 == 0
    int count = Math.quadRoots(roots, 1.0, 4.0, 4.0, BLMathConst.kDoubleLowest,
        BLMathConst.kDoubleMax);
    expect(count, 1);
    expect(roots[0], -2.0);

    // -4x^2 + 8x + 12 == 0
    count = Math.quadRoots(roots, -4.0, 8.0, 12.0, BLMathConst.kDoubleLowest,
        BLMathConst.kDoubleMax);
    expect(count, 2);
    expect(roots[0], -1.0);
    expect(roots[1], 3.0);

    // 64x^3 - 64 == 1
    count = Math.cubicRoots(
        roots,
        Float64List.fromList(<double>[64, 0, 0, -64]),
        BLMathConst.kDoubleLowest,
        BLMathConst.kDoubleMax);
    expect(count, 1);
    expect(roots[0], 1.0);
  });

  test('rgba', () {
    final BLRgba32 c32 = BLRgba32.fromComponents(0x01, 0x02, 0x03, 0xFF);
    final BLRgba64 c64 = BLRgba64.fromComponents(0x100, 0x200, 0x300, 0xFFFF);

    expect(c32.value, 0xFF010203);
    expect(c64.value, 0xFFFF010002000300);

    expect(BLRgba64.fromRgba32(c32).value, 0xFFFF010102020303);
    expect(BLRgba32.fromRgba64(c64).value, 0xFF010203);
  });

  test('random', () {
    const int kCount = 1000000;

    // Testing whether the random 32-bit integer is the HI part of the 64-bit one.
    {
      final BLRandom a = BLRandom(0);
      final BLRandom b = BLRandom(0);
      expect(a.nextUInt64() >>> 32, b.nextUInt32());
    }

    // Test whether returned double precision values satisfy [0..1) condition.
    {
      // Supply a low-entropy seed on purpose.
      final BLRandom rnd = BLRandom(3);
      int below = 0;
      int above = 0;
      for (int i = 0; i < kCount; i++) {
        final double x = rnd.nextDouble();
        if (x < 0.5) below++;
        if (x >= 0.5) above++;
        if (!(x >= 0.0 && x < 1.0)) fail('x=$x out of [0, 1)');
      }
      expect(below + above, kCount);
    }
  });

  group('runtime', () {
    test('build info', () {
      final BLRuntimeBuildInfo info = BLRuntimeBuildInfo();
      expect(blRuntimeQueryInfo(BLRuntimeInfoType.kBuild, info),
          BLResultCode.kSuccess);
      expect(info.majorVersion, 0);
      expect(info.minorVersion, 21);
      expect(info.patchVersion, 2);
      expect(info.maxImageSize, BLRuntimeLimits.kMaxImageSize);
      expect(info.maxThreadCount, BLRuntimeLimits.kMaxThreadCount);
    });

    test('system info', () {
      final BLRuntimeSystemInfo info = BLRuntimeSystemInfo();
      expect(blRuntimeQueryInfo(BLRuntimeInfoType.kSystem, info),
          BLResultCode.kSuccess);
      expect(info.threadCount, greaterThan(0));
      expect(info.threadStackSize, greaterThanOrEqualTo(128 * 1024));
      expect(blRuntimeQueryInfo(99, info), BLResultCode.kErrorInvalidValue);
    });

    test('defaults are registered', () {
      final List<BLObjectCore> defaults = blObjectDefaults;
      expect(defaults[BLObjectType.kString].d.isString, isTrue);
      expect(defaults[BLObjectType.kArrayUInt8].d.isArray, isTrue);
      expect(defaults[BLObjectType.kBitSet].d.isBitSet, isTrue);
      expect(defaults[BLObjectType.kBitArray].d.isBitArray, isTrue);
      expect(defaults[BLObjectType.kImage].d.isImage, isTrue);
      expect(defaults[BLObjectType.kPath].d.type, BLObjectType.kPath);
    });

    test('BLVar equality dispatches to the modules', () {
      final BLBitSet a = BLBitSet()..addRange(10, 20);
      final BLBitSet b = BLBitSet()..addRange(10, 20);
      expect(blVarEquals(a, b), isTrue);
      b.addBit(100);
      expect(blVarEquals(a, b), isFalse);

      final BLImage i1 = BLImage();
      final BLImage i2 = BLImage();
      expect(i1.create(4, 4, BLFormat.kPRGB32), BLResultCode.kSuccess);
      expect(i2.create(4, 4, BLFormat.kPRGB32), BLResultCode.kSuccess);
      expect(blVarEquals(i1, i2), blImageEquals(i1, i2));
    });
  });
}
