// Port of blend2d/core/bitset_test.cpp.

import 'package:asmjit/src/blend2d/core/bitset.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/support/intops.dart';
import 'package:test/test.dart';

const int kSuccess = BLResultCode.kSuccess;
const ops = bitSetOps;

/// `BLRandom` (blend2d/core/random_p.h: splitmix64 seeding + xorshift128+),
/// reimplemented here so that the randomized cases are identical.
final class _Random {
  final List<int> data = <int>[0, 0];

  _Random(int seed) {
    const int kZeroSeed = 0x1F0A2BE71D163FA0;
    for (int i = 0; i < 2; i++) {
      seed += 0x9E3779B97F4A7C15;
      int x = seed;
      x = (x ^ (x >>> 30)) * 0xBF58476D1CE4E5B9;
      x = (x ^ (x >>> 27)) * 0x94D049BB133111EB;
      x = x ^ (x >>> 31);
      data[i] = x != 0 ? x : kZeroSeed;
    }
  }

  int nextUInt64() {
    int x = data[0];
    int y = data[1];
    x ^= x << 23;
    y ^= y >>> 5;
    x ^= x >>> 18;
    x ^= y;
    data[0] = y;
    data[1] = x;
    return x + y;
  }

  int nextUInt32() => nextUInt64() >>> 32;
}

void testBits(BLBitSet bitSet, int wordIndex, List<int> wordData) {
  for (int i = 0; i < wordData.length; i++) {
    for (int j = 0; j < 32; j++) {
      final int bitIndex = (wordIndex + i) * 32 + j;
      final bool bitValue = ops.hasBit(wordData[i], j);
      expect(bitSet.hasBit(bitIndex), bitValue,
          reason: "Failed to test bit [$bitIndex] - the bit value is not "
              "'$bitValue'");
    }
  }
}

List<int> getRange(BLBitSet set, [bool expected = true]) {
  final List<int> out = <int>[0, 0];
  expect(set.getRange(out), expected);
  return out;
}

void main() {
  const int kNumBits = 1000000;
  const int kSSOLastWord = BitSetInternal.kSSOLastWord;

  test('SSO BitSet basics', () {
    final BLBitSet set = BLBitSet();
    expect(set.isEmpty, isTrue);

    expect(set.addBit(32), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isTrue);

    expect(set.addBit(33), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isTrue);

    expect(set.addBit(35), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isFalse);
    expect(BitSetInternal.getSsoDenseStartBit(set), 32);
    expect(set.d.u32[0],
        ops.indexAsMask(0) | ops.indexAsMask(1) | ops.indexAsMask(3));

    expect(set.clearBit(35), kSuccess);
    expect(set.clearBit(33), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isFalse);
    expect(BitSetInternal.getSsoDenseStartBit(set), 32);
    expect(set.d.u32[0], ops.indexAsMask(0));

    expect(set.clearBit(32), kSuccess);
    expect(set.isEmpty, isTrue);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isTrue);

    expect(set.addBit(0xFFFFFFFE), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isTrue);

    // Dense SSO representation shouldn't start with a word that would
    // overflow the data.
    expect(set.addBit(0xFFFFFFFA), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isFalse);
    expect(BitSetInternal.getSsoWordIndex(set), kSSOLastWord);
    expect(set.d.u32[0], 0);
    expect(set.d.u32[1], ops.indexAsMask(26) | ops.indexAsMask(30));

    expect(set.addBit(0xFFFFFFD0), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isFalse);
    expect(set.d.u32[0], ops.indexAsMask(16));
    expect(set.d.u32[1], ops.indexAsMask(26) | ops.indexAsMask(30));

    // Clearing the bit in the first word in this case won't shift the
    // offset, as it would overflow addressable words.
    expect(set.clearBit(0xFFFFFFD0), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.d.isBitSetRange, isFalse);
    expect(set.d.u32[0], 0);
    expect(set.d.u32[1], ops.indexAsMask(26) | ops.indexAsMask(30));

    // Adding a range that fully subsumes a dense SSO data should result in
    // SSO BitSet.
    expect(set.clear(), kSuccess);
    expect(set.addBit(64), kSuccess);
    expect(set.addBit(90), kSuccess);
    expect(set.addBit(33), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.hasBit(33), isTrue);
    expect(set.hasBit(64), isTrue);
    expect(set.hasBit(90), isTrue);
    expect(set.addRange(4, 112), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.hasBit(4), isTrue);
    expect(set.hasBit(111), isTrue);
    expect(set, BLBitSet.range(4, 112));

    expect(set.chop(5, 111), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.hasBit(4), isFalse);
    expect(set.hasBit(111), isFalse);
    expect(set, BLBitSet.range(5, 111));
  });

  test('SSO BitSet ranges', () {
    final BLBitSet set = BLBitSet();

    expect(set.d.isBitSet, isTrue);
    expect(set.d.sso, isTrue);
    expect(set.isEmpty, isTrue);

    // This index is invalid in BitSet.
    expect(set.addBit(0xFFFFFFFF), BLResultCode.kErrorInvalidValue);

    for (int i = 0; i < kNumBits; i++) {
      expect(set.addBit(i), kSuccess);
      expect(set.d.sso, isTrue);
      expect(set.equals(BLBitSet.range(0, i + 1)), isTrue);
    }

    expect(set.clear(), kSuccess);
    for (int i = 0; i < kNumBits; i++) {
      expect(set.addBit(kNumBits - i - 1), kSuccess);
      expect(set.d.sso, isTrue);
      expect(set.equals(BLBitSet.range(kNumBits - i - 1, kNumBits)), isTrue);
    }

    expect(set.assignRange(0, kNumBits), kSuccess);
    for (int i = 0; i < kNumBits; i++) {
      expect(set.clearBit(i), kSuccess);
      expect(set.d.sso, isTrue);
      expect(set.equals(BLBitSet.range(i + 1, kNumBits)), isTrue);
    }

    expect(set.assignRange(0, kNumBits), kSuccess);
    for (int i = 0; i < kNumBits; i++) {
      expect(set.clearBit(kNumBits - i - 1), kSuccess);
      expect(set.d.sso, isTrue);
      expect(set.equals(BLBitSet.range(0, kNumBits - i - 1)), isTrue);
    }

    expect(set.clear(), kSuccess);
    for (int i = 0; i < 65536; i++) {
      final int start = (i * 65536) & 0xFFFFFFFF;
      int end = (start + 65536) & 0xFFFFFFFF;
      if (end == 0) end = 0xFFFFFFFF;

      expect(set.addRange(start, end), kSuccess);
      expect(set.d.sso, isTrue);
      expect(set.equals(BLBitSet.range(0, end)), isTrue);
    }

    // Tests whether add_range() handles unions properly.
    expect(set.clear(), kSuccess);
    for (int i = 0; i < 65536; i++) {
      final int start = i * 13;
      int end = (i * 65536 + 65536) & 0xFFFFFFFF;
      if (end == 0) end = 0xFFFFFFFF;

      expect(set.addRange(start, end), kSuccess);
      expect(set.d.sso, isTrue);
      expect(set.equals(BLBitSet.range(0, end)), isTrue);
    }

    // Tests whether add_range() handles adding ranges from the end.
    expect(set.clear(), kSuccess);
    for (int i = 0; i < 65536; i++) {
      final int start = (65535 - i) * 65536;
      int end = (start + 65536) & 0xFFFFFFFF;
      if (end == 0) end = 0xFFFFFFFF;

      expect(set.addRange(start, end), kSuccess);
      expect(set.d.sso, isTrue);
      expect(set.equals(BLBitSet.range(start, 0xFFFFFFFF)), isTrue);
    }

    // Tests whether clear_range() handles clearing ranges from the end.
    expect(set.clear(), kSuccess);
    expect(set.assignRange(0, 0xFFFFFFFF), kSuccess);
    expect(set.cardinality, 0xFFFFFFFF);

    for (int i = 0; i < 65536; i++) {
      final int start = (65535 - i) * 65536;
      int end = (start + 65536) & 0xFFFFFFFF;
      if (end == 0) end = 0xFFFFFFFF;

      expect(set.clearRange(start, end), kSuccess);
      expect(set.d.sso, isTrue);
      expect(set.equals(BLBitSet.range(0, start)), isTrue);
    }
  });

  test('SSO BitSet assign_words()', () {
    final BLBitSet set = BLBitSet();

    void check(int startWord, List<int> words, int wordIndex, int w0, int w1,
        int cardinality) {
      expect(set.assignWords(startWord, words, words.length), kSuccess);
      expect(set.d.sso, isTrue);
      expect(BitSetInternal.getSsoWordIndex(set), wordIndex);
      expect(set.d.u32[0], w0);
      expect(set.d.u32[1], w1);
      expect(set.cardinality, cardinality);
    }

    check(0, <int>[0x80000000, 0x01010101], 0, 0x80000000, 0x01010101, 5);
    check(55, <int>[0x80000000, 0x01010101], 55, 0x80000000, 0x01010101, 5);
    check(0, <int>[0x00000000, 0x80000000, 0x01010101], 1, 0x80000000,
        0x01010101, 5);
    check(0, <int>[0x00000000, 0x80000000, 0x01010101, 0x00000000], 1,
        0x80000000, 0x01010101, 5);
    check(0, <int>[0, 0, 0x80000000, 0x01010101, 0, 0], 2, 0x80000000,
        0x01010101, 5);
    check(BitSetInternal.kLastWord, <int>[0xFFFF0000], kSSOLastWord, 0,
        0xFFFF0000, 16);
    check(BitSetInternal.kLastWord - 1, <int>[0x0000FFFF, 0xFFFF0000],
        kSSOLastWord, 0x0000FFFF, 0xFFFF0000, 32);

    // Last index of SSO Dense BitSet must be kSSOLastWord even when the first
    // word would be zero.
    check(BitSetInternal.kLastWord - 2, <int>[0, 0x0000FFFF, 0xFFFF0000],
        kSSOLastWord, 0x0000FFFF, 0xFFFF0000, 32);
    check(BitSetInternal.kLastWord - 3, <int>[0, 0, 0x0000FFFF, 0xFFFF0000],
        kSSOLastWord, 0x0000FFFF, 0xFFFF0000, 32);

    // BitSet should refuse words, which are outside of the addressable range.
    expect(
        set.assignWords(
            BitSetInternal.kLastWord, <int>[0x0000FFFF, 0xFFFF0000], 2),
        BLResultCode.kErrorInvalidValue);
  });

  test('SSO BitSet chop()', () {
    final BLBitSet set = BLBitSet();

    // Range BitSet.
    expect(set.addRange(0, 1000), kSuccess);

    expect(set.d.sso, isTrue);
    expect(set.cardinality, 1000);

    for (int i = 0; i < 1000; i++) {
      expect(set.chop(i, 1000), kSuccess);
      expect(set.cardinality, 1000 - i);

      final List<int> r = getRange(set);
      expect(r[0], i);
      expect(r[1], 1000);
    }

    expect(set.clear(), kSuccess);

    // Dense BitSet.
    for (int i = 0; i < 96; i += 2) {
      expect(set.addBit(i), kSuccess);
    }

    for (int i = 0; i < 96; i++) {
      expect(set.chop(i, 96), kSuccess);
      expect(set.cardinality, 96 ~/ 2 - ((i + 1) ~/ 2));
    }
  });

  test('SSO BitSet has_bits_in_range() & cardinality_in_range()', () {
    final BLBitSet set = BLBitSet();

    // Dense SSO range data will describe bits in range [992, 1088).
    expect(set.addRange(1000, 1022), kSuccess);
    expect(set.addRange(1029, 1044), kSuccess);
    expect(set.addBit(1055), kSuccess);

    expect(set.d.sso, isTrue);
    expect(set.cardinality, 38);

    expect(set.cardinalityInRange(0, 50), 0);
    expect(set.cardinalityInRange(0, 992), 0);
    expect(set.cardinalityInRange(0, 1000), 0);

    expect(set.cardinalityInRange(1000, 1001), 1);
    expect(set.cardinalityInRange(1000, 1010), 10);
    expect(set.cardinalityInRange(1000, 1029), 22);
    expect(set.cardinalityInRange(1000, 1040), 33);
    expect(set.cardinalityInRange(1000, 1100), 38);

    expect(set.cardinalityInRange(1050, 2000), 1);
  });

  test('dynamic BitSet basics', () {
    final BLBitSet set = BLBitSet();

    for (int i = 0; i < kNumBits; i += 2) {
      expect(set.hasBit(i), isFalse);
      expect(set.addBit(i), kSuccess);
      expect(set.hasBit(i), isTrue);
      expect(set.hasBit(i + 1), isFalse);
    }

    for (int i = 0; i < kNumBits; i += 2) {
      expect(set.hasBit(i), isTrue);
      expect(set.clearBit(i), kSuccess);
      expect(set.hasBit(i), isFalse);
    }

    for (int i = 0; i < kNumBits; i += 2) {
      expect(set.hasBit(kNumBits - i), isFalse);
      expect(set.addBit(kNumBits - i), kSuccess);
      expect(set.hasBit(kNumBits - i), isTrue);
    }

    for (int i = 0; i < kNumBits; i += 2) {
      expect(set.hasBit(kNumBits - i), isTrue);
      expect(set.clearBit(kNumBits - i), kSuccess);
      expect(set.hasBit(kNumBits - i), isFalse);
    }

    expect(set.reset(), kSuccess);

    for (int i = 0; i < kNumBits; i += 4) {
      expect(set.addRange(i, i + 3), kSuccess);
      expect(set.hasBit(i), isTrue);
      expect(set.hasBit(i + 1), isTrue);
      expect(set.hasBit(i + 2), isTrue);
      expect(set.hasBit(i + 3), isFalse);

      expect(set.clearBit(i), kSuccess);
      expect(set.hasBit(i), isFalse);
      expect(set.clearRange(i, i + 2), kSuccess);
      expect(set.hasBit(i), isFalse);
      expect(set.hasBit(i + 1), isFalse);
      expect(set.hasBit(i + 2), isTrue);
      expect(set.hasBit(i + 3), isFalse);

      expect(set.addRange(i + 1, i + 4), kSuccess);
      expect(set.hasBit(i), isFalse);
      expect(set.hasBit(i + 1), isTrue);
      expect(set.hasBit(i + 2), isTrue);
      expect(set.hasBit(i + 3), isTrue);
    }

    for (int i = 0; i < kNumBits; i += 4) {
      expect(set.hasBit(i), isFalse);
      expect(set.hasBit(i + 1), isTrue);
      expect(set.hasBit(i + 2), isTrue);
      expect(set.hasBit(i + 3), isTrue);
    }
  });

  test('dynamic BitSet add_range() & clear_range()', () {
    final BLBitSet set = BLBitSet();

    // Add {0-10000} and {20000-30000} range and then add overlapping range.
    expect(set.addRange(0, 10000), kSuccess);
    for (int i = 0; i < 10000; i++) {
      expect(set.hasBit(i), isTrue);
    }
    expect(set.hasBit(10000), isFalse);

    expect(set.addRange(20000, 30000), kSuccess);
    for (int i = 0; i < 10000; i++) {
      expect(set.hasBit(i), isTrue);
    }
    for (int i = 20000; i < 30000; i++) {
      expect(set.hasBit(i), isTrue);
    }
    expect(set.hasBit(30000), isFalse);
    expect(set.segmentCount, 5);

    expect(set.addRange(6001, 23999), kSuccess);
    for (int i = 0; i < 30000; i++) {
      expect(set.hasBit(i), isTrue);
    }
    expect(set.hasBit(30000), isFalse);
    expect(set.segmentCount, 2);

    // Turns dense segments into a range ending with a dense segment.
    expect(set.reset(), kSuccess);
    for (int i = 0; i < 10000; i += 2) {
      expect(set.addBit(i), kSuccess);
    }
    expect(set.segmentCount, 79);
    expect(set.addRange(0, 10000), kSuccess);
    for (int i = 0; i < 10000; i++) {
      expect(set.hasBit(i), isTrue);
    }
    expect(set.segmentCount, 2);

    // Sparse bits to ranges.
    expect(set.reset(), kSuccess);
    for (int i = 1000; i < 10000000; i += 100000) {
      expect(set.addBit(i), kSuccess);
    }
    for (int i = 1000; i < 10000000; i += 100000) {
      expect(set.hasBit(i), isTrue);
    }
    for (int i = 1000; i < 10000000; i += 100000) {
      expect(set.addRange(i - 500, i + 500), kSuccess);
    }

    // Verify that clear_range() correctly inserts 4 segments.
    expect(set.reset(), kSuccess);
    expect(set.addRange(0, 1024 * 1024), kSuccess);
    expect(set.clearRange(1023, 9999), kSuccess);
    expect(set.segmentCount, 4);

    // Verify that clear_range() correctly inserts 3 segments.
    expect(set.reset(), kSuccess);
    expect(set.addRange(0, 1024 * 1024), kSuccess);
    expect(set.clearRange(1024, 9999), kSuccess);
    expect(set.segmentCount, 3);

    // Verify that clear_range() correctly inserts 2 segments.
    expect(set.reset(), kSuccess);
    expect(set.addRange(0, 1024 * 1024), kSuccess);
    expect(set.clearRange(1024, 4096), kSuccess);
    expect(set.segmentCount, 2);

    // Verify that clear_range() correctly inserts 1 segment.
    expect(set.reset(), kSuccess);
    expect(set.addRange(0, 1024 * 1024), kSuccess);
    expect(set.clearRange(0, 4096), kSuccess);
    expect(set.segmentCount, 1);
  });

  test('dynamic BitSet assign_words()', () {
    final BLBitSet set = BLBitSet();

    {
      const List<int> words = <int>[
        0x80000000,
        0x01010101,
        0x02020202,
        0x04040404
      ];

      expect(set.assignWords(0, words, words.length), kSuccess);
      expect(set.d.sso, isFalse);
      expect(set.segmentCount, 1);
      expect(set.cardinality, 13);

      List<int> r = getRange(set);
      expect(r[0], 0);
      expect(r[1], 126);

      expect(set.assignWords(33311, words, words.length), kSuccess);
      expect(set.d.sso, isFalse);
      expect(set.segmentCount, 2);
      expect(set.cardinality, 13);

      r = getRange(set);
      expect(r[0], 1065952);
      expect(r[1], 1065952 + 126);
    }

    // Test whether assign_words() results in a Range segment, when possible.
    {
      final BLBitSet tmp = BLBitSet();
      final List<int> words = List<int>.filled(16, 0xFFFFFFFF);

      // NOTE: 'set' is already dynamic, assign_words() will not turn it to
      // SSO if it's mutable.
      expect(set.assignWords(0, words, words.length), kSuccess);
      expect(set.d.sso, isFalse);
      expect(set.segmentCount, 1);
      expect(set.cardinality, 512);

      // NOTE: 'tmp' is SSO, if assign_words() forms a range, it will be setup
      // as SSO range.
      expect(tmp.assignWords(0, words, words.length), kSuccess);
      expect(tmp.d.sso, isTrue);
      expect(tmp.cardinality, 512);

      expect(set.equals(tmp), isTrue);

      // Verify whether assign_words() works well with arguments not aligned
      // to a segment boundary.
      expect(set.assignWords(33, words, words.length), kSuccess);
      expect(set.d.sso, isFalse);
      expect(set.segmentCount, 3);
      expect(set.cardinality, 512);

      expect(tmp.assignWords(33, words, words.length), kSuccess);
      expect(tmp.d.sso, isTrue);
      expect(tmp.cardinality, 512);

      expect(set.equals(tmp), isTrue);
    }
  });

  test('dynamic BitSet add_words() - small BitSet', () {
    final BLBitSet set = BLBitSet();

    const List<int> words = <int>[
      0x80000000,
      0x01010101,
      0x02020202,
      0x04040404
    ];
    final List<int> range = List<int>.filled(8, 0xFFFFFFFF);

    const List<int> check1 = <int>[
      0x80000000,
      0x81010101,
      0x03030303,
      0x06060606,
      0x04040404
    ];
    const List<int> check2 = <int>[
      0x80000000,
      0x81010101,
      0x83030303,
      0x07070707,
      0x06060606,
      0x04040404
    ];

    expect(set.addWords(8, words, words.length), kSuccess);
    expect(set.addWords(9, words, words.length), kSuccess);

    expect(set.d.sso, isFalse);
    expect(set.segmentCount, 2);
    expect(set.cardinality, 26);
    testBits(set, 8, check1);

    expect(set.addWords(7, words, words.length), kSuccess);
    expect(set.segmentCount, 3);
    expect(set.cardinality, 39);
    testBits(set, 7, check2);

    // Adding a range of words that don't overlap with existing segments must
    // create a range segment.
    expect(set.addWords(32, range, range.length), kSuccess);
    expect(set.segmentCount, 4);
    expect(set.cardinality, 39 + 32 * 8);
    testBits(set, 7, check2);
    testBits(set, 32, range);
  });

  test('dynamic BitSet add_words() - large BitSet', () {
    final BLBitSet set = BLBitSet();
    final _Random rnd = _Random(0x1234);

    const int kIterationCount = 1000;
    const int kWordCount = 33;

    for (int i = 0; i < kIterationCount; i++) {
      final int wordIndex = rnd.nextUInt32() & 0xFFFF;

      // Random pattern... But we also want 0 and all bits set.
      int pattern = rnd.nextUInt32();
      if (pattern < 0x20000000) {
        pattern = 0;
      } else if (pattern > 0xF0000000) {
        pattern = 0xFFFFFFFF;
      }

      final List<int> wordData = List<int>.filled(kWordCount, pattern);
      set.addWords(wordIndex, wordData, kWordCount);
    }
  });

  test('dynamic BitSet add_words() - consecutive', () {
    final BLBitSet set = BLBitSet();
    final _Random rnd = _Random(0x1234);

    const int kIterationCount = 1000;
    const int kWordCount = 33;

    int cardinality = 0;

    for (int i = 0; i < kIterationCount; i++) {
      int pattern = rnd.nextUInt32();
      if (pattern < 0x20000000) {
        pattern = 0;
      } else if (pattern > 0xF0000000) {
        pattern = 0xFFFFFFFF;
      }

      final List<int> wordData = List<int>.filled(kWordCount, pattern);
      set.addWords(i * kWordCount, wordData, kWordCount);
      cardinality += IntOps.popCount32(pattern) * kWordCount;
    }

    expect(set.cardinality, cardinality);
  });

  test('dynamic BitSet chop()', () {
    final BLBitSet set = BLBitSet();

    for (int i = 0; i < kNumBits; i += 2) {
      expect(set.addBit(i), kSuccess);
    }
    expect(set.d.sso, isFalse);
    expect(set.cardinality, kNumBits ~/ 2);

    for (int i = 0; i < kNumBits ~/ 2; i += 2) {
      expect(set.hasBit(i), isTrue);
      expect(set.chop(i + 1, kNumBits), kSuccess);
      expect(set.hasBit(i), isFalse);
      expect(set.hasBit(i + 2), isTrue);
    }

    for (int i = kNumBits - 2; i > kNumBits ~/ 2; i -= 2) {
      expect(set.hasBit(i), isTrue);
      expect(set.chop(0, i), kSuccess);
      expect(set.hasBit(i), isFalse);
      expect(set.hasBit(i - 2), isTrue);
    }

    // BitSet should end up having a single segment having a single bit set.
    expect(set.hasBit(kNumBits ~/ 2), isTrue);
    expect(set.segmentCount, 1);
    expect(set.cardinality, 1);

    // Let's create a range segment and try to chop it.
    expect(set.clear(), kSuccess);
    expect(set.segmentCount, 0);
    expect(set.cardinality, 0);

    expect(set.addRange(0, 512), kSuccess);
    expect(set.addRange(1024, 2048), kSuccess);
    expect(set.addRange(4096, 8192), kSuccess);
    expect(set.segmentCount, 3);
    expect(set.cardinality, 512 + 1024 + 4096);

    expect(set.chop(1025, 2047), kSuccess);
    expect(set.segmentCount, 3);
    expect(set.cardinality, 1022);
  });

  test('dynamic BitSet has_bits_in_range() & cardinality_in_range()', () {
    final BLBitSet set = BLBitSet();

    expect(set.addRange(0, 512), kSuccess);
    expect(set.addRange(1024, 2048), kSuccess);
    expect(set.addRange(4096, 8192), kSuccess);

    expect(set.hasBitsInRange(0, 1), isTrue);
    expect(set.hasBitsInRange(0, 512), isTrue);
    expect(set.hasBitsInRange(0, 8192), isTrue);
    expect(set.hasBitsInRange(444, 600), isTrue);
    expect(set.hasBitsInRange(500, 600), isTrue);
    expect(set.hasBitsInRange(1000, 2000), isTrue);

    expect(set.hasBitsInRange(512, 600), isFalse);
    expect(set.hasBitsInRange(512, 1024), isFalse);
    expect(set.hasBitsInRange(2048, 4096), isFalse);
    expect(set.hasBitsInRange(3000, 4011), isFalse);

    for (int i = 0; i < 512; i++) {
      expect(set.cardinalityInRange(0, i), i);
      expect(set.hasBitsInRange(0, i), i > 0);
    }

    for (int i = 0; i < 512; i++) {
      expect(set.cardinalityInRange(i, 512), 512 - i);
      expect(set.hasBitsInRange(i, 512), isTrue);
    }

    for (int i = 0; i < 1024; i++) {
      expect(set.cardinalityInRange(1024, 1024 + i), i);
      expect(set.hasBitsInRange(1024, 1024 + i), i > 0);
    }

    for (int i = 0; i < 4096; i++) {
      expect(set.cardinalityInRange(4096, 4096 + i), i);
      expect(set.hasBitsInRange(4096, 4096 + i), i > 0);
    }

    for (int i = 0; i < 8192; i++) {
      int expectedCardinality;
      if (i < 1024) {
        expectedCardinality = 4096 + 1024 + 512 - (i < 512 ? i : 512);
      } else if (i < 4096) {
        expectedCardinality = 4096 + 1024 - (i - 1024 < 1024 ? i - 1024 : 1024);
      } else {
        expectedCardinality = 8192 - i;
      }

      expect(set.cardinalityInRange(i, 8192), expectedCardinality);
      expect(set.hasBitsInRange(i, 8192), isTrue);
    }
  });

  test('shrink() & optimize()', () {
    final BLBitSet set = BLBitSet();
    const int kCount = BitSetInternal.kSegmentBitCount * 100;

    for (int i = 0; i < kCount; i += 2) {
      expect(set.addBit(i), kSuccess);
    }

    expect(set.cardinality, kCount ~/ 2);

    for (int i = 0; i < kCount; i += 2) {
      expect(set.addBit(i + 1), kSuccess);
    }

    expect(set.d.sso, isFalse);
    expect(set.cardinality, kCount);
    expect(set.segmentCount, greaterThan(1));

    expect(set.optimize(), kSuccess);
    expect(set.segmentCount, 1);
    expect(set.d.sso, isFalse);
    expect(set.cardinality, kCount);

    expect(set.shrink(), kSuccess);
    expect(set.d.sso, isTrue);
    expect(set.cardinality, kCount);
  });

  test('subsumes() & intersects()', () {
    final BLBitSet a = BLBitSet();
    final BLBitSet b = BLBitSet();
    final BLBitSet c = BLBitSet();
    final BLBitSet empty = BLBitSet();

    expect(a.assignRange(10, 100), kSuccess);
    expect(b.assignRange(10, 100), kSuccess);
    expect(a.subsumes(b), isTrue);
    expect(b.subsumes(a), isTrue);
    expect(a.intersects(b), isTrue);
    expect(b.intersects(a), isTrue);

    expect(b.assignRange(11, 100), kSuccess);
    expect(a.subsumes(b), isTrue);
    expect(b.subsumes(a), isFalse);
    expect(a.intersects(b), isTrue);
    expect(b.intersects(a), isTrue);

    expect(b.assignRange(10, 99), kSuccess);
    expect(a.subsumes(b), isTrue);
    expect(b.subsumes(a), isFalse);
    expect(a.intersects(b), isTrue);
    expect(b.intersects(a), isTrue);

    expect(a.assignRange(10, 100), kSuccess);
    expect(b.assignRange(1000, 10000), kSuccess);
    expect(a.subsumes(b), isFalse);
    expect(b.subsumes(a), isFalse);
    expect(a.intersects(b), isFalse);
    expect(b.intersects(a), isFalse);

    const List<int> aSsoWords = <int>[0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFF8];
    const List<int> bSsoWords = <int>[0xFFFF0000, 0x0000FFFF, 0xFFFFFFF8];

    expect(a.assignWords(0, aSsoWords, aSsoWords.length), kSuccess);
    expect(b.assignWords(0, bSsoWords, bSsoWords.length), kSuccess);
    expect(c.assignRange(16, 32), kSuccess);

    expect(a.subsumes(empty), isTrue);
    expect(b.subsumes(empty), isTrue);
    expect(c.subsumes(empty), isTrue);

    expect(a.intersects(empty), isFalse);
    expect(b.intersects(empty), isFalse);
    expect(c.intersects(empty), isFalse);

    expect(a.subsumes(b), isTrue);
    expect(a.subsumes(c), isTrue);
    expect(b.subsumes(a), isFalse);
    expect(b.subsumes(c), isFalse);

    expect(a.intersects(b), isTrue);
    expect(a.intersects(c), isTrue);
    expect(b.intersects(a), isTrue);
    expect(b.intersects(c), isFalse);

    const List<int> aDynamicWords = <int>[
      0xFFFFFFFF,
      0xFFFFFFFF,
      0xFFFFFFF8,
      0x00000000,
      0xFFFF0000,
      0xFFFFFFFF,
      0xFFFFFFFF
    ];
    const List<int> bDynamicWords = <int>[
      0xFFFF0000,
      0x0000FFFF,
      0xFFFFFFF8,
      0x00000000,
      0x00FF0000,
      0xFF000000,
      0x00000000
    ];

    expect(a.assignWords(31, aDynamicWords, aDynamicWords.length), kSuccess);
    expect(b.assignWords(31, bDynamicWords, bDynamicWords.length), kSuccess);
    expect(c.assignRange(992, 1184), kSuccess);

    expect(a.subsumes(empty), isTrue);
    expect(b.subsumes(empty), isTrue);
    expect(c.subsumes(empty), isTrue);

    expect(a.intersects(empty), isFalse);
    expect(b.intersects(empty), isFalse);
    expect(c.intersects(empty), isFalse);

    expect(a.subsumes(b), isTrue);
    expect(a.subsumes(c), isFalse);
    expect(b.subsumes(a), isFalse);
    expect(b.subsumes(c), isFalse);

    expect(c.subsumes(a), isFalse);
    expect(c.subsumes(b), isTrue);
  });

  test('BLBitSetBuilder', () {
    final BLBitSet set = BLBitSet();

    {
      final BLBitSetBuilder builder = BLBitSetBuilder(set);
      expect(builder.addBit(1024), kSuccess);
      expect(builder.addBit(1025), kSuccess);
      expect(builder.addBit(1125), kSuccess);
      expect(builder.addBit(1126), kSuccess);
      expect(builder.addRange(1080, 1126), kSuccess);
      expect(builder.commit(), kSuccess);
    }

    expect(set.hasBit(1024), isTrue);
    expect(set.hasBit(1025), isTrue);
    expect(set.hasBit(1080), isTrue);
    expect(set.hasBit(1126), isTrue);
    expect(set.cardinality, 49);
    expect(set.cardinalityInRange(1024, 1127), 49);

    {
      final BLBitSetBuilder builder = BLBitSetBuilder(set);
      for (int i = 0; i < 4096; i += 2) {
        expect(builder.addBit(4096 + i), kSuccess);
      }
      expect(builder.commit(), kSuccess);
    }

    expect(set.cardinality, 49 + 2048);
    expect(set.cardinalityInRange(1024, 8192), 49 + 2048);
  });

  test('BLBitSetWordIterator', () {
    // SSO Range BitSet.
    {
      final BLBitSet set = BLBitSet();
      expect(set.addRange(130, 200), kSuccess);

      final BLBitSetWordIterator it = BLBitSetWordIterator(set);
      expect(it.nextWord(), 0x3FFFFFFF);
      expect(it.bitIndex, 128);
      expect(it.nextWord(), 0xFFFFFFFF);
      expect(it.bitIndex, 160);
      expect(it.nextWord(), 0xFF000000);
      expect(it.bitIndex, 192);
      expect(it.nextWord(), 0);
    }

    // SSO Dense BitSet.
    {
      final BLBitSet set = BLBitSet();
      expect(set.addRange(130, 140), kSuccess);
      expect(set.addRange(180, 200), kSuccess);

      final BLBitSetWordIterator it = BLBitSetWordIterator(set);
      expect(it.nextWord(), 0x3FF00000);
      expect(it.bitIndex, 128);
      expect(it.nextWord(), 0x00000FFF);
      expect(it.bitIndex, 160);
      expect(it.nextWord(), 0xFF000000);
      expect(it.bitIndex, 192);
      expect(it.nextWord(), 0);
    }

    // Dynamic BitSet.
    {
      final BLBitSet set = BLBitSet();
      expect(set.addRange(130, 140), kSuccess);
      expect(set.addRange(1024, 1025), kSuccess);
      expect(set.addRange(2050, 2060), kSuccess);

      final BLBitSetWordIterator it = BLBitSetWordIterator(set);
      expect(it.nextWord(), 0x3FF00000);
      expect(it.bitIndex, 128);
      expect(it.nextWord(), 0x80000000);
      expect(it.bitIndex, 1024);
      expect(it.nextWord(), 0x3FF00000);
      expect(it.bitIndex, 2048);
      expect(it.nextWord(), 0);
    }
  });
}
