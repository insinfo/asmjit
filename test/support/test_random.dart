// Port of asmjit-testing/commons/random.h (TestUtils::Random), shared by the
// ports of upstream's tests and benchmarks.
import 'dart:typed_data';

/// A pseudo random number generator based on a paper by Sebastiano Vigna
/// (xorshift128+), as `TestUtils::Random`.
final class TestRandom {
  // Constants suggested as `23/18/5`.
  static const int kStep1Shl = 23;
  static const int kStep2Shr = 18;
  static const int kStep3Shr = 5;

  int _s0 = 0;
  int _s1 = 0;

  TestRandom([int seed = 0]) {
    reset(seed);
  }

  /// A copy of [other] (`Random(const Random&)`).
  TestRandom.copy(TestRandom other)
      : _s0 = other._s0,
        _s1 = other._s1;

  void reset([int seed = 0]) {
    // The number is arbitrary, it means nothing.
    const kZeroSeed = 0x1F0A2BE71D163FA0;

    // Generate the state data by using splitmix64.
    final state = [0, 0];
    for (var i = 0; i < 2; i++) {
      seed += 0x9E3779B97F4A7C15;
      var x = seed;
      x = (x ^ (x >>> 30)) * 0xBF58476D1CE4E5B9;
      x = (x ^ (x >>> 27)) * 0x94D049BB133111EB;
      x = x ^ (x >>> 31);
      state[i] = x != 0 ? x : kZeroSeed;
    }
    _s0 = state[0];
    _s1 = state[1];
  }

  int nextUint32() => nextUint64() >>> 32;

  /// The next 64-bit value (as a Dart int, i.e. two's complement).
  int nextUint64() {
    var x = _s0;
    var y = _s1;

    x ^= x << kStep1Shl;
    y ^= y >>> kStep3Shr;
    x ^= x >>> kStep2Shr;
    x ^= y;

    _s0 = y;
    _s1 = x;
    return x + y;
  }

  double nextDouble() {
    const kMantissaShift = 64 - 52;
    const kExpMsk = 0x3FF0000000000000;

    final u = (nextUint64() >>> kMantissaShift) | kExpMsk;
    return (ByteData(8)..setUint64(0, u)).getFloat64(0) - 1.0;
  }
}
