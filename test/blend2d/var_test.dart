// Port of blend2d/core/var_test.cpp.
//
// Not ported yet: the BLGradient and BLPattern sections of `var_styles`
// (those types are ported by other modules).

import 'package:asmjit/src/blend2d/core/object.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/core/var.dart';
import 'package:test/test.dart';

const int kSuccess = BLResultCode.kSuccess;
const int kInt64Min = -9223372036854775807 - 1;
const int kInt64Max = 9223372036854775807;
const int kUInt64Max = -1;

void main() {
  group('var_basic_types', () {
    test('Verifying null value functionality', () {
      expect(BLVar().type, BLObjectType.kNull);
      expect(BLVar().equals(BLVar()), isTrue);

      // Null can be used as a style to disable drawing.
      expect(BLVar().isStyle, isTrue);
    });

    test('Verifying bool value functionality', () {
      expect(BLVar.fromBool(true).type, BLObjectType.kBool);
      expect(BLVar.fromBool(true).equals(true), isTrue);
      expect(BLVar.fromBool(true).equals(1), isTrue);
      expect(BLVar.fromBool(true).equalsUInt64(1), isTrue);
      expect(BLVar.fromBool(true).equals(1.0), isTrue);
      expect(BLVar.fromBool(true).equals(BLVar.fromBool(true)), isTrue);
      expect(BLVar.fromBool(true).equals(BLVar.fromInt64(1)), isTrue);
      expect(BLVar.fromBool(true).equals(BLVar.fromUInt64(1)), isTrue);
      expect(BLVar.fromBool(true).equals(BLVar.fromDouble(1.0)), isTrue);

      expect(BLVar.fromBool(false).type, BLObjectType.kBool);
      expect(BLVar.fromBool(false).equals(false), isTrue);
      expect(BLVar.fromBool(false).equals(0), isTrue);
      expect(BLVar.fromBool(false).equalsUInt64(0), isTrue);
      expect(BLVar.fromBool(false).equals(0.0), isTrue);
      expect(BLVar.fromBool(false).equals(BLVar.fromBool(false)), isTrue);
      expect(BLVar.fromBool(false).equals(BLVar.fromInt64(0)), isTrue);
      expect(BLVar.fromBool(false).equals(BLVar.fromUInt64(0)), isTrue);
      expect(BLVar.fromBool(false).equals(BLVar.fromDouble(0.0)), isTrue);
    });

    test('Verifying int/uint value functionality', () {
      expect(BLVar.fromInt64(0).type, BLObjectType.kInt64);
      expect(BLVar.fromInt64(1).type, BLObjectType.kInt64);
      expect(BLVar.fromUInt64(0).type, BLObjectType.kUInt64);
      expect(BLVar.fromUInt64(1).type, BLObjectType.kUInt64);
      expect(BLVar.fromInt64(kInt64Max).type, BLObjectType.kInt64);
      expect(BLVar.fromInt64(kInt64Min).type, BLObjectType.kInt64);
      expect(BLVar.fromUInt64(kUInt64Max).type, BLObjectType.kUInt64);

      expect(BLVar.fromInt64(0).equals(0), isTrue);
      expect(BLVar.fromUInt64(0).equalsUInt64(0), isTrue);
      expect(BLVar.fromInt64(0).equals(false), isTrue);
      expect(BLVar.fromInt64(1).equals(1), isTrue);
      expect(BLVar.fromUInt64(1).equalsUInt64(1), isTrue);
      expect(BLVar.fromInt64(1).equals(true), isTrue);
      expect(BLVar.fromInt64(-1).equals(-1), isTrue);
      expect(BLVar.fromInt64(1).equals(1), isTrue); // BLVar(char(1)) == 1
      expect(BLVar.fromInt64(0).equals(0), isTrue);
      expect(BLVar.fromInt64(1).equals(1), isTrue);
      expect(BLVar.fromInt64(-1).equals(-1), isTrue);
      expect(BLVar.fromInt64(kInt64Min).equals(kInt64Min), isTrue);
      expect(BLVar.fromInt64(kInt64Max).equals(kInt64Max), isTrue);
      expect(BLVar.fromUInt64(kUInt64Max).equalsUInt64(kUInt64Max), isTrue);
      expect(BLVar.fromUInt64(0).equalsUInt64(0), isTrue);
      expect(BLVar.fromUInt64(1).equalsUInt64(1), isTrue);
      expect(BLVar.fromInt64(1).equals(BLVar.fromUInt64(1)), isTrue);
      expect(BLVar.fromUInt64(1).equals(BLVar.fromInt64(1)), isTrue);
      expect(BLVar.fromDouble(1).equals(BLVar.fromInt64(1)), isTrue);
      expect(BLVar.fromDouble(1).equals(BLVar.fromUInt64(1)), isTrue);
      expect(BLVar.fromInt64(1).equals(BLVar.fromDouble(1)), isTrue);
      expect(BLVar.fromUInt64(1).equals(BLVar.fromDouble(1)), isTrue);
    });

    test('Verifying float/double value functionality', () {
      expect(BLVar.fromDouble(0.0).type, BLObjectType.kDouble);
      expect(BLVar.fromDouble(0.0).type, BLObjectType.kDouble);
      expect(BLVar.fromDouble(double.nan).type, BLObjectType.kDouble);
      expect(BLVar.fromDouble(double.nan).type, BLObjectType.kDouble);
      expect(BLVar.fromDouble(0).equals(0.0), isTrue);
      expect(BLVar.fromDouble(0.5).equals(0.5), isTrue);
      expect(BLVar.fromDouble(0).equals(0.0), isTrue);
      expect(BLVar.fromDouble(0.5).equals(0.5), isTrue);
    });

    test('Checking bool/int/uint/double value conversions', () {
      final BLOut<bool> b = BLOut<bool>(false);
      expect(
          BLVar.fromInt64(0).toBool(b) == kSuccess && b.value == false, isTrue);
      expect(
          BLVar.fromInt64(1).toBool(b) == kSuccess && b.value == true, isTrue);
      expect(BLVar.fromDouble(0.0).toBool(b) == kSuccess && b.value == false,
          isTrue);
      expect(
          BLVar.fromDouble(double.nan).toBool(b) == kSuccess &&
              b.value == false,
          isTrue);
      expect(BLVar.fromDouble(1.0).toBool(b) == kSuccess && b.value == true,
          isTrue);
      expect(
          BLVar.fromDouble(123456.0).toBool(b) == kSuccess && b.value == true,
          isTrue);
      expect(
          BLVar.fromDouble(-123456.0).toBool(b) == kSuccess && b.value == true,
          isTrue);

      final BLOut<int> i64 = BLOut<int>(0);
      expect(BLVar.fromInt64(0).toInt64(i64) == kSuccess && i64.value == 0,
          isTrue);
      expect(BLVar.fromInt64(1).toInt64(i64) == kSuccess && i64.value == 1,
          isTrue);
      expect(
          BLVar.fromInt64(kInt64Min).toInt64(i64) == kSuccess &&
              i64.value == kInt64Min,
          isTrue);
      expect(
          BLVar.fromInt64(kInt64Max).toInt64(i64) == kSuccess &&
              i64.value == kInt64Max,
          isTrue);
      expect(BLVar.fromDouble(0.0).toInt64(i64) == kSuccess && i64.value == 0,
          isTrue);
      expect(
          BLVar.fromDouble(double.nan).toInt64(i64) ==
                  BLResultCode.kErrorInvalidConversion &&
              i64.value == 0,
          isTrue);
      expect(BLVar.fromDouble(1.0).toInt64(i64) == kSuccess && i64.value == 1,
          isTrue);
      expect(
          BLVar.fromDouble(123456.0).toInt64(i64) == kSuccess &&
              i64.value == 123456,
          isTrue);
      expect(
          BLVar.fromDouble(-123456.0).toInt64(i64) == kSuccess &&
              i64.value == -123456,
          isTrue);
      expect(
          BLVar.fromDouble(123456.3).toInt64(i64) ==
                  BLResultCode.kErrorOverflow &&
              i64.value == 123456,
          isTrue);
      expect(
          BLVar.fromDouble(123456.9).toInt64(i64) ==
                  BLResultCode.kErrorOverflow &&
              i64.value == 123456,
          isTrue);

      final BLOut<int> u64 = BLOut<int>(0);
      expect(BLVar.fromInt64(0).toUInt64(u64) == kSuccess && u64.value == 0,
          isTrue);
      expect(BLVar.fromInt64(1).toUInt64(u64) == kSuccess && u64.value == 1,
          isTrue);
      expect(
          BLVar.fromInt64(kInt64Min).toUInt64(u64) ==
                  BLResultCode.kErrorOverflow &&
              u64.value == 0,
          isTrue);
      expect(
          BLVar.fromInt64(kInt64Max).toUInt64(u64) == kSuccess &&
              u64.value == kInt64Max,
          isTrue);
      expect(BLVar.fromDouble(0.0).toUInt64(u64) == kSuccess && u64.value == 0,
          isTrue);
      expect(
          BLVar.fromDouble(double.nan).toUInt64(u64) ==
                  BLResultCode.kErrorInvalidConversion &&
              u64.value == 0,
          isTrue);
      expect(BLVar.fromDouble(1.0).toUInt64(u64) == kSuccess && u64.value == 1,
          isTrue);
      expect(
          BLVar.fromDouble(123456.0).toUInt64(u64) == kSuccess &&
              u64.value == 123456,
          isTrue);
      expect(
          BLVar.fromDouble(-123456.0).toUInt64(u64) ==
                  BLResultCode.kErrorOverflow &&
              u64.value == 0,
          isTrue);
      expect(
          BLVar.fromDouble(123456.3).toUInt64(u64) ==
                  BLResultCode.kErrorOverflow &&
              u64.value == 123456,
          isTrue);
      expect(
          BLVar.fromDouble(123456.9).toUInt64(u64) ==
                  BLResultCode.kErrorOverflow &&
              u64.value == 123456,
          isTrue);

      final BLOut<double> f64 = BLOut<double>(0.0);
      expect(BLVar.fromBool(true).toDouble(f64) == kSuccess && f64.value == 1.0,
          isTrue);
      expect(
          BLVar.fromBool(false).toDouble(f64) == kSuccess && f64.value == 0.0,
          isTrue);
      expect(BLVar.fromInt64(0).toDouble(f64) == kSuccess && f64.value == 0.0,
          isTrue);
      expect(BLVar.fromInt64(1).toDouble(f64) == kSuccess && f64.value == 1.0,
          isTrue);
      expect(BLVar.fromUInt64(0).toDouble(f64) == kSuccess && f64.value == 0.0,
          isTrue);
      expect(BLVar.fromUInt64(1).toDouble(f64) == kSuccess && f64.value == 1.0,
          isTrue);
      expect(
          BLVar.fromDouble(0.0).toDouble(f64) == kSuccess && f64.value == 0.0,
          isTrue);
      expect(
          BLVar.fromDouble(1.0).toDouble(f64) == kSuccess && f64.value == 1.0,
          isTrue);
      expect(
          BLVar.fromDouble(double.nan).toDouble(f64) == kSuccess &&
              f64.value.isNaN,
          isTrue);
    });
  });

  group('var_styles', () {
    test('Verifying BLRgba[32|64] value functionality', () {
      final BLRgba32 rgba32 = BLRgba32(0xFF001122);
      expect(BLVar.fromRgba32(rgba32).type, BLObjectType.kRgba32);
      expect(BLVar.fromRgba32(rgba32).equals(BLVar.fromRgba32(rgba32)), isTrue);
      expect(BLVar.fromRgba32(rgba32).asRgba32(), rgba32);
      expect(BLVar.fromRgba32(rgba32).isRgba32, isTrue);
      expect(BLVar.fromRgba32(rgba32).isStyle, isTrue);

      final BLRgba64 rgba64 = BLRgba64(0xFFFF000011112222);
      expect(BLVar.fromRgba64(rgba64).type, BLObjectType.kRgba64);
      expect(BLVar.fromRgba64(rgba64).equals(BLVar.fromRgba64(rgba64)), isTrue);
      expect(BLVar.fromRgba64(rgba64).asRgba64(), rgba64);
      expect(BLVar.fromRgba64(rgba64).isRgba64, isTrue);
      expect(BLVar.fromRgba64(rgba64).isStyle, isTrue);

      final BLRgba rgba = BLRgba(0.1, 0.2, 0.3, 0.5);
      expect(BLVar.fromRgba(rgba).type, BLObjectType.kRgba);
      expect(BLVar.fromRgba(rgba).equals(BLVar.fromRgba(rgba)), isTrue);
      expect(BLVar.fromRgba(rgba).asRgba(), rgba);
      expect(BLVar.fromRgba(rgba).isRgba, isTrue);
      expect(BLVar.fromRgba(rgba).isStyle, isTrue);

      // Wrapped BLRgba is an exception - it doesn't form a valid BLObject signature.
      expect(BLVar.fromRgba(rgba).d.hasObjectSignature, isFalse);
    });

    test('Checking BLRgba[32|64] value conversions', () {
      final BLRgba32 rgba32 = BLRgba32();
      final BLRgba64 rgba64 = BLRgba64();

      expect(
          BLVar.fromRgba32(BLRgba32(0xFF008040)).toRgba32(rgba32) == kSuccess &&
              rgba32 == BLRgba32(0xFF008040),
          isTrue);
      expect(
          BLVar.fromRgba32(BLRgba32(0xFF008040)).toRgba64(rgba64) == kSuccess &&
              rgba64 == BLRgba64(0xFFFF000080804040),
          isTrue);
      expect(
          BLVar.fromRgba64(BLRgba64(0xFFEE00DD80CC40BB)).toRgba64(rgba64) ==
                  kSuccess &&
              rgba64 == BLRgba64(0xFFEE00DD80CC40BB),
          isTrue);
      expect(
          BLVar.fromRgba64(BLRgba64(0xFFEE00DD80CC40BB)).toRgba32(rgba32) ==
                  kSuccess &&
              rgba32 == BLRgba32(0xFF008040),
          isTrue);
    });
  });
}
