// Port of blend2d/core/random.h, random_p.h and random.cpp (BLRandom, a
// xorshift128+ generator). The SSE2 `next_double()` variant computes the
// same value as the scalar one ported here.

import '../support/math.dart';
import 'result.dart';

/// `bl::RandomInternal` constants.
abstract final class RandomInternal {
  static const int kStep1Shift = 23;
  static const int kStep2Shift = 18;
  static const int kStep3Shift = 5;
  static const int kMantissaShift = 64 - 52;

  /// `reset_seed()`.
  static void resetSeed(BLRandom self, int seed) {
    const int kZeroSeed = 0x1F0A2BE71D163FA0;

    for (int i = 0; i < 2; i++) {
      seed += 0x9E3779B97F4A7C15;
      int x = seed;
      x = (x ^ (x >>> 30)) * 0xBF58476D1CE4E5B9;
      x = (x ^ (x >>> 27)) * 0x94D049BB133111EB;
      x = x ^ (x >>> 31);
      if (i == 0) {
        self.data0 = x != 0 ? x : kZeroSeed;
      } else {
        self.data1 = x != 0 ? x : kZeroSeed;
      }
    }
  }

  /// `next_uint64()`.
  @pragma('vm:prefer-inline')
  static int nextUInt64(BLRandom self) {
    int x = self.data0;
    int y = self.data1;

    x ^= x << kStep1Shift;
    y ^= y >>> kStep3Shift;
    x ^= x >>> kStep2Shift;
    x ^= y;

    self.data0 = y;
    self.data1 = x;
    return x + y;
  }

  /// `next_uint32()`.
  @pragma('vm:prefer-inline')
  static int nextUInt32(BLRandom self) => nextUInt64(self) >>> 32;

  /// `next_double()`.
  @pragma('vm:prefer-inline')
  static double nextDouble(BLRandom self) {
    const int kExpMsk = 0x3FF0000000000000;
    final int u = (nextUInt64(self) >>> kMantissaShift) | kExpMsk;
    return Math.f64FromBits(u) - 1.0;
  }
}

/// `BLRandom` - simple pseudo random number generator (xorshift128+).
final class BLRandom {
  /// `data[0]` (uint64 as a two's complement Dart int).
  int data0 = 0;

  /// `data[1]`.
  int data1 = 0;

  /// `BLRandom(uint64_t seed)`.
  BLRandom([int seed = 0]) {
    reset(seed);
  }

  /// `BLRandom(const BLRandom&)`.
  BLRandom.from(BLRandom other)
      : data0 = other.data0,
        data1 = other.data1;

  BLResult reset([int seed = 0]) => blRandomReset(this, seed);

  bool equals(BLRandom other) => data0 == other.data0 && data1 == other.data1;

  @pragma('vm:prefer-inline')
  int nextUInt64() => blRandomNextUInt64(this);
  @pragma('vm:prefer-inline')
  int nextUInt32() => blRandomNextUInt32(this);
  @pragma('vm:prefer-inline')
  double nextDouble() => blRandomNextDouble(this);

  @override
  bool operator ==(Object other) => other is BLRandom && equals(other);

  @override
  int get hashCode => Object.hash(data0, data1);
}

/// `bl_random_reset()`.
BLResult blRandomReset(BLRandom self, int seed) {
  RandomInternal.resetSeed(self, seed);
  return BLResultCode.kSuccess;
}

/// `bl_random_next_double()`.
@pragma('vm:prefer-inline')
double blRandomNextDouble(BLRandom self) => RandomInternal.nextDouble(self);

/// `bl_random_next_uint32()`.
@pragma('vm:prefer-inline')
int blRandomNextUInt32(BLRandom self) => RandomInternal.nextUInt32(self);

/// `bl_random_next_uint64()`.
@pragma('vm:prefer-inline')
int blRandomNextUInt64(BLRandom self) => RandomInternal.nextUInt64(self);
