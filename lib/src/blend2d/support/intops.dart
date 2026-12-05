// Port of blend2d/support/intops_p.h (bl::IntOps).
//
// Upstream is templated on the integer type; Dart has a single 64-bit `int`,
// so every function that depends on the width has explicit variants: `8`,
// `16`, `32` and `64` suffixes work on unsigned values of that width (inputs
// are masked, results are in `[0, 2^N)`; 64-bit unsigned values are stored
// in the two's complement `int`), `I32`/`I64` work on signed values. Values
// returned by the unsigned 64-bit variants may be negative Dart ints (that
// is the same bit pattern as upstream's `uint64_t`).

import 'dart:typed_data';

/// Overflow flag used by [IntOps.addOverflowI32] and friends (upstream
/// `bl::OverflowFlag`, an `unsigned char` accumulated with `|`).
final class OverflowFlag {
  int value = 0;

  bool get isSet => value != 0;

  void reset() => value = 0;
}

/// Port of `bl::IntOps`.
abstract final class IntOps {
  static const int kMask8 = 0xFF;
  static const int kMask16 = 0xFFFF;
  static const int kMask32 = 0xFFFFFFFF;

  // Casts
  // -----

  /// `int32_t(x)` - sign-extends the low 32 bits.
  static int toI32(int x) => (x & kMask32).toSigned(32);

  /// `int16_t(x)`.
  static int toI16(int x) => (x & kMask16).toSigned(16);

  /// `int8_t(x)`.
  static int toI8(int x) => (x & kMask8).toSigned(8);

  // Byte Swap
  // ---------

  static int byteSwap16(int x) => ((x & 0xFF) << 8) | ((x >> 8) & 0xFF);

  static int byteSwap24(int x) => byteSwap32(x) >>> 8;

  static int byteSwap32(int x) {
    x &= kMask32;
    return ((x << 24) & 0xFF000000) |
        ((x << 8) & 0x00FF0000) |
        ((x >> 8) & 0x0000FF00) |
        (x >>> 24);
  }

  static int byteSwap64(int x) =>
      (byteSwap32(x >>> 32)) | (byteSwap32(x & kMask32) << 32);

  // Blend2D only runs on little endian hosts in Dart (all Dart targets), so
  // the `LE` variants are identities and the `BE` variants swap.
  static int byteSwap16LE(int x) => x & kMask16;
  static int byteSwap24LE(int x) => x & 0xFFFFFF;
  static int byteSwap32LE(int x) => x & kMask32;
  static int byteSwap64LE(int x) => x;
  static int byteSwap16BE(int x) => byteSwap16(x);
  static int byteSwap24BE(int x) => byteSwap24(x);
  static int byteSwap32BE(int x) => byteSwap32(x);
  static int byteSwap64BE(int x) => byteSwap64(x);

  // Bit Manipulation
  // ----------------

  /// `negate<uint32_t>(x)`.
  static int negate32(int x) => (-x) & kMask32;

  /// `negate<uint64_t>(x)` / `negate<int64_t>(x)` (wrapping).
  static int negate64(int x) => -x;

  /// `bit_size_of<T>()` for the widths used by Blend2D.
  static const int kBitSize32 = 32;
  static const int kBitSize64 = 64;

  /// `word_count_from_bit_count<T>(n)` where `T` has [bitSize] bits.
  static int wordCountFromBitCount(int nBits, int bitSize) =>
      (nBits + bitSize - 1) ~/ bitSize;

  static int shl32(int x, int y) => (x << y) & kMask32;
  static int shr32(int x, int y) => (x & kMask32) >>> y;
  static int sar32(int x, int y) => (toI32(x) >> y) & kMask32;
  static int shlI32(int x, int y) => toI32(x << y);
  static int shrI32(int x, int y) => toI32((x & kMask32) >>> y);
  static int sarI32(int x, int y) => toI32(x) >> y;

  static int shl64(int x, int y) => x << y;
  static int shr64(int x, int y) => x >>> y;
  static int sar64(int x, int y) => x >> y;

  static int rol32(int x, int n) {
    x &= kMask32;
    n &= 31;
    return ((x << n) | (x >>> ((32 - n) & 31))) & kMask32;
  }

  static int ror32(int x, int n) {
    x &= kMask32;
    n &= 31;
    return ((x >>> n) | (x << ((32 - n) & 31))) & kMask32;
  }

  static int rol64(int x, int n) {
    n &= 63;
    return n == 0 ? x : (x << n) | (x >>> (64 - n));
  }

  static int ror64(int x, int n) {
    n &= 63;
    return n == 0 ? x : (x >>> n) | (x << (64 - n));
  }

  static int fillTrailingBits8(int x) {
    x &= kMask8;
    x |= x >> 1;
    x |= x >> 2;
    x |= x >> 4;
    return x;
  }

  static int fillTrailingBits16(int x) {
    x &= kMask16;
    x |= x >> 1;
    x |= x >> 2;
    x |= x >> 4;
    x |= x >> 8;
    return x;
  }

  static int fillTrailingBits32(int x) {
    x &= kMask32;
    x |= x >> 1;
    x |= x >> 2;
    x |= x >> 4;
    x |= x >> 8;
    x |= x >> 16;
    return x;
  }

  static int fillTrailingBits64(int x) {
    x |= x >>> 1;
    x |= x >>> 2;
    x |= x >>> 4;
    x |= x >>> 8;
    x |= x >>> 16;
    x |= x >>> 32;
    return x;
  }

  /// `non_zero_lsb_mask<uint32_t>(n)` - `n` in `[1, 32]`.
  static int nonZeroLsbMask32([int n = 1]) => kMask32 >>> (32 - n);

  /// `non_zero_lsb_mask<uint64_t>(n)` - `n` in `[1, 64]`.
  static int nonZeroLsbMask64([int n = 1]) => -1 >>> (64 - n);

  /// `non_zero_msb_mask<uint32_t>(n)` - `n` in `[1, 32]`.
  static int nonZeroMsbMask32([int n = 1]) =>
      ((0x80000000 << 32) >> (n - 1)) >>> 32;

  /// `non_zero_msb_mask<uint64_t>(n)` - `n` in `[1, 64]`.
  static int nonZeroMsbMask64([int n = 1]) => (1 << 63) >> (n - 1);

  /// `lsb_bit_at<T>(x)`.
  static int lsbBitAt(int x) => 1 << x;

  /// `bool_as_mask<uint32_t>(x)`.
  static int boolAsMask32(bool x) => x ? kMask32 : 0;

  /// `bool_as_mask<uint64_t>(x)`.
  static int boolAsMask64(bool x) => x ? -1 : 0;

  static bool bitTest(int x, int i) => (x & (1 << i)) != 0;

  static bool bitMatch(int x, int y) => (x & y) == y;

  static bool isBitMaskConsecutive32(int x) {
    x &= kMask32;
    return x != 0 && (x ^ ((x + (x & ((~x + 1) & kMask32))) & kMask32)) >= x;
  }

  static bool isBitMaskConsecutive64(int x) {
    if (x == 0) return false;
    final int y = x ^ (x + (x & -x));
    // Unsigned comparison `y >= x`.
    return (y ^ (1 << 63)) >= (x ^ (1 << 63));
  }

  static const int _m1_32 = 0x55555555;
  static const int _m2_32 = 0x33333333;
  static const int _m4_32 = 0x0F0F0F0F;

  static int bitSwap8(int x) {
    int v = x & kMask8;
    v = ((v >> 1) & 0x55) | ((v & 0x55) << 1);
    v = ((v >> 2) & 0x33) | ((v & 0x33) << 2);
    v = ((v >> 4) & 0x0F) | ((v & 0x0F) << 4);
    return v & kMask8;
  }

  static int bitSwap16(int x) {
    int v = x & kMask16;
    v = ((v >> 1) & 0x5555) | ((v & 0x5555) << 1);
    v = ((v >> 2) & 0x3333) | ((v & 0x3333) << 2);
    v = ((v >> 4) & 0x0F0F) | ((v & 0x0F0F) << 4);
    return byteSwap16(v);
  }

  static int bitSwap32(int x) {
    int v = x & kMask32;
    v = ((v >> 1) & _m1_32) | ((v & _m1_32) << 1);
    v = ((v >> 2) & _m2_32) | ((v & _m2_32) << 2);
    v = ((v >> 4) & _m4_32) | ((v & _m4_32) << 4);
    return byteSwap32(v);
  }

  static int bitSwap64(int x) =>
      (bitSwap32(x >>> 32)) | (bitSwap32(x & kMask32) << 32);

  // Bit Scanning
  // ------------

  /// `clz<uint32_t>(x)` - undefined (returns 32) when `x == 0`.
  static int clz32(int x) => 32 - (x & kMask32).bitLength;

  /// `clz<uint64_t>(x)` - undefined (returns 64) when `x == 0`.
  static int clz64(int x) => x < 0 ? 0 : 64 - x.bitLength;

  /// `ctz<uint32_t>(x)` - undefined (returns -1) when `x == 0`.
  @pragma('vm:prefer-inline')
  static int ctz32(int x) {
    x &= kMask32;
    return x == 0 ? -1 : _ctzDeBruijn[((x & -x) * _deBruijn64) >>> 58];
  }

  /// `ctz<uint64_t>(x)` - undefined (returns -1) when `x == 0`.
  ///
  /// `x & -x` isolates the lowest set bit; multiplying the de Bruijn
  /// sequence by it shifts a unique 6-bit pattern into the top bits
  /// (faster than `bitLength`).
  @pragma('vm:prefer-inline')
  static int ctz64(int x) =>
      x == 0 ? -1 : _ctzDeBruijn[((x & -x) * _deBruijn64) >>> 58];

  static const int _deBruijn64 = 0x03F79D71B4CB0A89;

  static final Uint8List _ctzDeBruijn = () {
    final Uint8List t = Uint8List(64);
    for (int i = 0; i < 64; i++) {
      t[((1 << i) * _deBruijn64) >>> 58] = i;
    }
    return t;
  }();

  /// `clz_static<uint32_t>()` (the constexpr fallback, same results).
  static int clzStatic32(int x) => clz32(x);

  /// `ctz_static<uint32_t>()` (the constexpr fallback, same results).
  static int ctzStatic32(int x) => ctz32(x);

  /// `bit_shift_of(x)`.
  static int bitShiftOf32(int x) => ctz32(x);

  /// `pop_count<uint32_t>(x)`.
  static int popCount32(int x) {
    int u = x & kMask32;
    u -= (u >> 1) & _m1_32;
    u = ((u >> 2) & _m2_32) + (u & _m2_32);
    u = ((u >> 4) + u) & _m4_32;
    return ((u * 0x01010101) & kMask32) >> 24;
  }

  /// `pop_count<uint64_t>(x)`.
  static int popCount64(int x) => popCount32(x >>> 32) + popCount32(x);

  /// `pop_count<uint8_t>(x)`.
  static int popCount8(int x) => popCount32(x & kMask8);

  /// `pop_count<uint16_t>(x)`.
  static int popCount16(int x) => popCount32(x & kMask16);

  // Alignment
  // ---------

  static bool isAligned(int x, int alignment) => (x % alignment) == 0;

  static bool isPowerOf2(int x) {
    final int xm1 = x - 1;
    // Unsigned comparison `(x ^ xm1) > xm1`.
    return ((x ^ xm1) ^ (1 << 63)) > (xm1 ^ (1 << 63));
  }

  static int alignUp(int x, int alignment) =>
      (x + (alignment - 1)) & ~(alignment - 1);

  static int alignUpDiff(int x, int alignment) => (-x) & (alignment - 1);

  /// `align_up_power_of_2<uint32_t>(x)`.
  static int alignUpPowerOf2_32(int x) =>
      (fillTrailingBits32((x - 1) & kMask32) + 1) & kMask32;

  /// `align_up_power_of_2<uint64_t>(x)` (also used for `size_t`).
  static int alignUpPowerOf2(int x) => fillTrailingBits64(x - 1) + 1;

  static int alignDown(int x, int alignment) => x & ~(alignment - 1);

  // Arithmetic With Overflow Check
  // ------------------------------

  static int addOverflowI32(int x, int y, OverflowFlag of) {
    final int r = x + y;
    if (r != toI32(r)) of.value |= 1;
    return toI32(r);
  }

  static int addOverflowU32(int x, int y, OverflowFlag of) {
    final int r = x + y;
    if (r > kMask32) of.value |= 1;
    return r & kMask32;
  }

  static int addOverflowI64(int x, int y, OverflowFlag of) {
    final int r = x + y;
    if (((x ^ ~y) & (x ^ r)) < 0) of.value |= 1;
    return r;
  }

  static int addOverflowU64(int x, int y, OverflowFlag of) {
    final int r = x + y;
    if ((r ^ (1 << 63)) < (x ^ (1 << 63))) of.value |= 1;
    return r;
  }

  static int subOverflowI32(int x, int y, OverflowFlag of) {
    final int r = x - y;
    if (r != toI32(r)) of.value |= 1;
    return toI32(r);
  }

  static int subOverflowU32(int x, int y, OverflowFlag of) {
    final int r = x - y;
    if (r < 0) of.value |= 1;
    return r & kMask32;
  }

  static int subOverflowI64(int x, int y, OverflowFlag of) {
    final int r = x - y;
    if (((x ^ y) & (x ^ r)) < 0) of.value |= 1;
    return r;
  }

  static int subOverflowU64(int x, int y, OverflowFlag of) {
    final int r = x - y;
    if ((r ^ (1 << 63)) > (x ^ (1 << 63))) of.value |= 1;
    return r;
  }

  static int mulOverflowI32(int x, int y, OverflowFlag of) {
    final int r = toI32(x) * toI32(y);
    if (r != toI32(r)) of.value |= 1;
    return toI32(r);
  }

  static int mulOverflowU32(int x, int y, OverflowFlag of) {
    x &= kMask32;
    y &= kMask32;
    if (x != 0 && y > kMask32 ~/ x) of.value |= 1;
    return (x * y) & kMask32;
  }

  /// Matches `__builtin_smulll_overflow` (what upstream uses on 64-bit
  /// GCC/Clang builds).
  static int mulOverflowI64(int x, int y, OverflowFlag of) {
    final int r = x * y;
    const int min = 1 << 63;
    final bool overflow;
    if (x == 0 || y == 0) {
      overflow = false;
    } else if (x == -1) {
      overflow = y == min;
    } else if (y == -1) {
      overflow = x == min;
    } else {
      overflow = r ~/ x != y || r.remainder(x) != 0;
    }
    if (overflow) of.value |= 1;
    return r;
  }

  static int mulOverflowU64(int x, int y, OverflowFlag of) {
    final int r = x * y;
    if (y != 0 && _udiv64(-1, y).compareUnsigned(x) < 0) of.value |= 1;
    return r;
  }

  // Saturating Arithmetic
  // ---------------------

  static int uaddSaturate32(int x, int y) {
    final int r = (x & kMask32) + (y & kMask32);
    return r > kMask32 ? kMask32 : r;
  }

  static int usubSaturate32(int x, int y) {
    final int r = (x & kMask32) - (y & kMask32);
    return r < 0 ? 0 : r;
  }

  static int umulSaturate32(int x, int y) {
    final OverflowFlag of = OverflowFlag();
    final int r = mulOverflowU32(x, y, of);
    return of.isSet ? kMask32 : r;
  }

  static int uaddSaturate64(int x, int y) {
    final OverflowFlag of = OverflowFlag();
    final int r = addOverflowU64(x, y, of);
    return of.isSet ? -1 : r;
  }

  static int usubSaturate64(int x, int y) {
    final OverflowFlag of = OverflowFlag();
    final int r = subOverflowU64(x, y, of);
    return of.isSet ? 0 : r;
  }

  static int umulSaturate64(int x, int y) {
    final OverflowFlag of = OverflowFlag();
    final int r = mulOverflowU64(x, y, of);
    return of.isSet ? -1 : r;
  }

  // Clamp
  // -----

  /// `clamp_to_byte(int32_t x)`.
  static int clampToByte(int x) => x < 0 ? 0 : (x > 0xFF ? 0xFF : x);

  /// `clamp_to_byte(uint32_t x)` (no negative values).
  static int clampToByteU32(int x) =>
      (x & kMask32) > 0xFF ? 0xFF : (x & kMask32);

  /// `clamp_to_word(int32_t x)`.
  static int clampToWord(int x) => x < 0 ? 0 : (x > 0xFFFF ? 0xFFFF : x);

  /// `clamp_to_word(uint32_t x)`.
  static int clampToWordU32(int x) =>
      (x & kMask32) > 0xFFFF ? 0xFFFF : (x & kMask32);

  /// `pmod<int32_t>(x, y)`, exactly as upstream computes it:
  /// `result = x % y; result + (y + (result >> 31))` (wrapping `int32_t`
  /// arithmetic). NOTE: despite its name this doesn't give `x mod y`: a
  /// non-negative remainder gets `y` added and a negative one `y - 1`
  /// (proven by tool/upstream_blend2d/support_dump.cpp); nothing in Blend2D
  /// calls it, the port keeps upstream's arithmetic.
  static int pmodI32(int x, int y) {
    final int result = toI32(x).remainder(toI32(y));
    return toI32(result + (toI32(y) + (result >> 31)));
  }

  /// `pmod<int64_t>(x, y)` (same arithmetic as [pmodI32] on 64 bits).
  static int pmod(int x, int y) {
    final int result = x.remainder(y);
    return result + (y + (result >> 63));
  }

  /// `pmod(x, y)` for unsigned values.
  static int pmodU(int x, int y) => x % y;
}

/// Unsigned 64-bit division (`uint64_t / uint64_t`).
int _udiv64(int a, int b) {
  if (b < 0) {
    return (a ^ (1 << 63)) >= (b ^ (1 << 63)) ? 1 : 0;
  }
  if (a >= 0) return a ~/ b;
  final int q = ((a >>> 1) ~/ b) << 1;
  final int r = a - q * b;
  return (r ^ (1 << 63)) >= (b ^ (1 << 63)) ? q + 1 : q;
}

extension on int {
  int compareUnsigned(int other) =>
      (this ^ (1 << 63)).compareTo(other ^ (1 << 63));
}

/// Port of `bl::IntOps::PopCounterSimple<uint32_t>`.
final class PopCounterSimple32 {
  int _counter = 0;

  void reset() => _counter = 0;

  int get() => _counter;

  void addPopulation(int v) => _counter += v;

  void addItem(int x) => _counter += IntOps.popCount32(x);

  void addArray(List<int> data, int offset, int n) {
    while (n != 0) {
      _counter += IntOps.popCount32(data[offset]);
      offset++;
      n--;
    }
  }
}

/// Port of `bl::IntOps::PopCounterHarleySeal<uint32_t>`.
final class PopCounterHarleySeal32 {
  int _counter = 0;
  int _ones = 0;
  int _twos = 0;
  int _fours = 0;

  void reset() {
    _counter = 0;
    _ones = 0;
    _twos = 0;
    _fours = 0;
  }

  int get() =>
      _counter +
      4 * IntOps.popCount32(_fours) +
      2 * IntOps.popCount32(_twos) +
      IntOps.popCount32(_ones);

  void addPopulation(int v) => _counter += v;

  void addItem(int x) => _counter += IntOps.popCount32(x);

  void addArray(List<int> data, int offset, int n) {
    int eightsCount = 0;

    while (n >= 8) {
      // csa(hi, lo, a, b, c): u = a ^ b; hi = (a & b) | (u & c); lo = u ^ c.
      int u, a = _ones, b = data[offset + 0], c = data[offset + 1];
      u = a ^ b;
      final int twosA = (a & b) | (u & c);
      _ones = u ^ c;

      a = _ones;
      b = data[offset + 2];
      c = data[offset + 3];
      u = a ^ b;
      final int twosB = (a & b) | (u & c);
      _ones = u ^ c;

      a = _twos;
      u = a ^ twosA;
      final int foursA = (a & twosA) | (u & twosB);
      _twos = u ^ twosB;

      a = _ones;
      b = data[offset + 4];
      c = data[offset + 5];
      u = a ^ b;
      final int twosA2 = (a & b) | (u & c);
      _ones = u ^ c;

      a = _ones;
      b = data[offset + 6];
      c = data[offset + 7];
      u = a ^ b;
      final int twosB2 = (a & b) | (u & c);
      _ones = u ^ c;

      a = _twos;
      u = a ^ twosA2;
      final int foursB = (a & twosA2) | (u & twosB2);
      _twos = u ^ twosB2;

      a = _fours;
      u = a ^ foursA;
      final int eights = (a & foursA) | (u & foursB);
      _fours = u ^ foursB;

      eightsCount += IntOps.popCount32(eights);
      offset += 8;
      n -= 8;
    }

    _counter += 8 * eightsCount;
    while (n != 0) {
      _counter += IntOps.popCount32(data[offset]);
      offset++;
      n--;
    }
  }
}
