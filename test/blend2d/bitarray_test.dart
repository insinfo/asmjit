// Port of blend2d/core/bitarray_test.cpp.

import 'package:asmjit/src/blend2d/core/bitarray.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:test/test.dart';

const int kSuccess = BLResultCode.kSuccess;

void main() {
  const int kSSOBitCapacity = BLBitArray.kSSOWordCount * 32;
  final BLBitArray empty = BLBitArray();

  test('[SSO] Basic functionality', () {
    final BLBitArray ba = BLBitArray();
    expect(ba.d.sso, isTrue);
    expect(ba.isEmpty, isTrue);
    expect(ba.size, 0);
    expect(ba.capacity, kSSOBitCapacity);
    expect(ba.equals(empty), isTrue);

    for (int i = 0; i < kSSOBitCapacity; i++) {
      expect(ba.appendBit(true), kSuccess);
      expect(ba.size, i + 1);
      expect(ba.d.sso, isTrue);
      expect(ba.equals(ba), isTrue);
      expect(ba.equals(empty), isFalse);
      expect(ba.cardinality, i + 1);
      expect(ba.cardinalityInRange(0, i + 1), i + 1);
    }

    ba.clear();
    expect(ba.d.sso, isTrue);
    expect(ba.isEmpty, isTrue);
    expect(ba.size, 0);
    expect(ba.capacity, kSSOBitCapacity);
    expect(ba.equals(empty), isTrue);

    for (int i = 0; i < kSSOBitCapacity; i++) {
      expect(ba.appendBit((i & 1) != 0), kSuccess);
      expect(ba.size, i + 1);
      expect(ba.d.sso, isTrue);
      expect(ba.equals(ba), isTrue);
      expect(ba.equals(empty), isFalse);
    }

    expect(ba.cardinality, kSSOBitCapacity ~/ 2);
    expect(ba.cardinalityInRange(0, kSSOBitCapacity), kSSOBitCapacity ~/ 2);

    for (int i = 0; i < kSSOBitCapacity; i++) {
      expect(ba.setBit(i), kSuccess);
    }

    expect(ba.cardinality, kSSOBitCapacity);
    expect(ba.cardinalityInRange(0, kSSOBitCapacity), kSSOBitCapacity);

    for (int i = 0; i < kSSOBitCapacity; i++) {
      expect(ba.clearBit(i), kSuccess);
    }

    expect(ba.cardinality, 0);
    expect(ba.cardinalityInRange(0, kSSOBitCapacity), 0);
  });

  test('[SSO] Using word quantities', () {
    final BLBitArray ba = BLBitArray();
    expect(ba.d.sso, isTrue);

    final List<int> words = <int>[0x80000000, 0x40000000, 0x20000000];
    expect(ba.appendWords(words, 3), kSuccess);
    expect(ba.d.sso, isTrue);
    expect(ba.size, 96);
    expect(ba.hasBit(0), isTrue);
    expect(ba.hasBit(33), isTrue);
    expect(ba.hasBit(66), isTrue);
    expect(ba.hasBit(1), isFalse);
    expect(ba.hasBit(32), isFalse);
    expect(ba.hasBit(34), isFalse);
    expect(ba.hasBit(65), isFalse);
    expect(ba.hasBit(67), isFalse);
    ba.clear();
    expect(ba.d.sso, isTrue);

    // Appends words to a BitArray that has 1 bit, thus the words need to be
    // shifted.
    ba.appendBit(false);
    expect(ba.appendWords(words, 2), kSuccess);
    expect(ba.hasBit(1), isTrue);
    expect(ba.hasBit(34), isTrue);
    expect(ba.hasBit(0), isFalse);
    expect(ba.hasBit(2), isFalse);
    expect(ba.hasBit(33), isFalse);
    expect(ba.hasBit(35), isFalse);
    expect(ba.hasBit(66), isFalse);
    expect(ba.hasBit(68), isFalse);
    expect(ba.clear(), kSuccess);
  });

  test('[Dynamic] Basic functionality', () {
    const int kCount = 100000 & -64;
    final BLBitArray ba = BLBitArray();

    for (int i = 0; i < kCount; i++) {
      expect(ba.appendBit(true), kSuccess);
      expect(ba.size, i + 1);
      expect(ba.equals(ba), isTrue);
    }

    expect(ba.cardinality, kCount);
    expect(ba.cardinalityInRange(0, kCount), kCount);

    for (int i = 0; i < kCount; i += 2) {
      expect(ba.clearBit(i), kSuccess);
      expect(ba.size, kCount);
    }

    expect(ba.cardinality, kCount ~/ 2);
    expect(ba.cardinalityInRange(0, kCount), kCount ~/ 2);

    for (int i = 0; i < kCount; i += 2) {
      expect(ba.replaceBit(i, true), kSuccess);
      expect(ba.size, kCount);
    }

    expect(ba.cardinality, kCount);
    expect(ba.cardinalityInRange(0, kCount), kCount);

    int pattern = 0;
    for (int i = 0; i < kCount; i += 32) {
      expect(ba.replaceWord(i, pattern), kSuccess);
      pattern ^= 0xFFFFFFFF;
    }

    expect(ba.cardinality, kCount ~/ 2);
    expect(ba.cardinalityInRange(0, kCount), kCount ~/ 2);

    for (int i = 0; i < kCount; i += 32) {
      expect(ba.clearWord(i, 0x33333333), kSuccess);
    }

    expect(ba.cardinality, kCount ~/ 4);
    expect(ba.cardinalityInRange(0, kCount), kCount ~/ 4);
  });
}
