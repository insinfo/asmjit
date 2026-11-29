// Port of blend2d/support/bitops_p.h (bl::BitOrder, bl::BitOperator,
// bl::ParametrizedBitOps, bl::BitWordIterator).
//
// Upstream templates `ParametrizedBitOps<BitOrder, T>` on the bit order and
// the word type. The port has one class with the four instances used by
// Blend2D: [ParametrizedBitOps.lsb32], [ParametrizedBitOps.msb32] (32-bit
// words, `uint32_t`) and [ParametrizedBitOps.lsb64],
// [ParametrizedBitOps.msb64] (64-bit words, `uint64_t`, also `BLBitWord`
// which is `uintptr_t` upstream - the port uses the 64-bit model, see
// api.dart). 32-bit words are values in `[0, 2^32)` (results are masked);
// 64-bit words are two's complement Dart ints. Bit arrays are `List<int>`
// (`Uint32List` for 32-bit words) with an explicit word offset where
// upstream passes a pointer.

import 'intops.dart';

/// `bl::BitOrder`.
abstract final class BitOrder {
  static const int kLSB = 0;
  static const int kMSB = 1;

  /// `BitOrder::kPublic`.
  static const int kPublic = kMSB;

  /// `BitOrder::kPrivate` - upstream uses LSB on X86 and MSB elsewhere. The
  /// port follows the X86 choice on every host so results never depend on
  /// the host (private bit words are never observable).
  static const int kPrivate = kLSB;
}

/// `bl::BitOperator::*` - binary operators used by bit-array functions.
abstract base class BitOperator {
  const BitOperator();

  int op(int a, int b);
  int opMasked(int a, int b, int mask);

  static const BitOperator assign = _Assign();
  static const BitOperator assignNot = _AssignNot();
  static const BitOperator and = _And();
  static const BitOperator andNot = _AndNot();
  static const BitOperator notAnd = _NotAnd();
  static const BitOperator or = _Or();
  static const BitOperator xor = _Xor();
}

final class _Assign extends BitOperator {
  const _Assign();
  @override
  int op(int a, int b) => b;
  @override
  int opMasked(int a, int b, int mask) => (a & ~mask) | (b & mask);
}

final class _AssignNot extends BitOperator {
  const _AssignNot();
  @override
  int op(int a, int b) => ~b;
  @override
  int opMasked(int a, int b, int mask) => (a & ~mask) | (~b & mask);
}

final class _And extends BitOperator {
  const _And();
  @override
  int op(int a, int b) => a & b;
  @override
  int opMasked(int a, int b, int mask) => a & (b | ~mask);
}

final class _AndNot extends BitOperator {
  const _AndNot();
  @override
  int op(int a, int b) => a & ~b;
  @override
  int opMasked(int a, int b, int mask) => a & ~(b & mask);
}

final class _NotAnd extends BitOperator {
  const _NotAnd();
  @override
  int op(int a, int b) => ~a & b;
  @override
  int opMasked(int a, int b, int mask) => (a ^ mask) & (b | ~mask);
}

final class _Or extends BitOperator {
  const _Or();
  @override
  int op(int a, int b) => a | b;
  @override
  int opMasked(int a, int b, int mask) => a | (b & mask);
}

final class _Xor extends BitOperator {
  const _Xor();
  @override
  int op(int a, int b) => a ^ b;
  @override
  int opMasked(int a, int b, int mask) => a ^ (b & mask);
}

/// `bl::ParametrizedBitOps<BitOrder, T>`.
final class ParametrizedBitOps {
  /// `kBitOrder`.
  final int bitOrder;

  /// `kNumBits` (32 or 64).
  final int numBits;

  const ParametrizedBitOps._(this.bitOrder, this.numBits);

  static const ParametrizedBitOps lsb32 =
      ParametrizedBitOps._(BitOrder.kLSB, 32);
  static const ParametrizedBitOps msb32 =
      ParametrizedBitOps._(BitOrder.kMSB, 32);
  static const ParametrizedBitOps lsb64 =
      ParametrizedBitOps._(BitOrder.kLSB, 64);
  static const ParametrizedBitOps msb64 =
      ParametrizedBitOps._(BitOrder.kMSB, 64);

  /// `PublicBitWordOps` (`BLBitWord` = 64-bit).
  static const ParametrizedBitOps publicBitWordOps = msb64;

  /// `PrivateBitWordOps` (`BLBitWord` = 64-bit, LSB, see
  /// [BitOrder.kPrivate]).
  static const ParametrizedBitOps privateBitWordOps = lsb64;

  int get reverseBitOrder => bitOrder ^ 1;
  bool get isLSB => bitOrder == BitOrder.kLSB;
  bool get isMSB => bitOrder == BitOrder.kMSB;

  /// `kBitMask`.
  int get bitMask => numBits - 1;

  bool get _is32 => numBits == 32;

  int _w(int x) => _is32 ? x & 0xFFFFFFFF : x;

  int zero() => 0;

  int ones() => _is32 ? 0xFFFFFFFF : -1;

  int _shl(int x, int y) => _is32 ? (x << y) & 0xFFFFFFFF : x << y;

  int _shr(int x, int y) => _is32 ? (x & 0xFFFFFFFF) >>> y : x >>> y;

  // Shift counts are masked to the word size like x86/AArch64 shifts by a
  // register do: upstream computes masks of 0 bits (`n == 0`, a shift by the
  // full width - UB in C++) in a few places, which then give all ones on both
  // architectures (verified by running upstream).
  int _lsbMask(int n) =>
      _is32 ? 0xFFFFFFFF >>> ((32 - n) & 31) : -1 >>> ((64 - n) & 63);

  int _msbMask(int n) => _is32
      ? (((0x80000000 << 32) >> ((n - 1) & 31)) >>> 32)
      : (1 << 63) >> ((n - 1) & 63);

  bool hasBit(int x, int index) => isLSB
      ? ((_shr(x, index)) & 0x1) != 0
      : ((_shr(x, index ^ bitMask)) & 0x1) != 0;

  int shiftToStart(int x, int y) => isLSB ? _shr(x, y) : _shl(x, y);

  int shiftToEnd(int x, int y) => isLSB ? _shl(x, y) : _shr(x, y);

  /// `non_zero_start_mask(count)`.
  int nonZeroStartMask([int count = 1]) =>
      isLSB ? _lsbMask(count) : _msbMask(count);

  /// `non_zero_start_mask(count, index)`.
  int nonZeroStartMaskAt(int count, int index) =>
      shiftToEnd(nonZeroStartMask(count), index);

  /// `non_zero_end_mask(n)`.
  int nonZeroEndMask([int n = 1]) => isLSB ? _msbMask(n) : _lsbMask(n);

  /// `non_zero_end_mask(count, index)`.
  int nonZeroEndMaskAt(int count, int index) =>
      shiftToStart(nonZeroEndMask(count), index);

  /// `index_as_mask(index)`.
  int indexAsMask(int index) =>
      isLSB ? _shl(1, index) : _shr(_msbMask(1), index);

  /// `index_as_mask(index, value)`.
  int indexAsMaskValue(int index, int value) =>
      isLSB ? _shl(value, index) : _shr(_shl(value, bitMask), index);

  int countZerosFromStart(int x) => isLSB
      ? (_is32 ? IntOps.ctz32(x) : IntOps.ctz64(x))
      : (_is32 ? IntOps.clz32(x) : IntOps.clz64(x));

  int countZerosFromEnd(int x) => isLSB
      ? (_is32 ? IntOps.clz32(x) : IntOps.clz64(x))
      : (_is32 ? IntOps.ctz32(x) : IntOps.ctz64(x));

  int compare(int x, int y) {
    int xv = x;
    int yv = y;
    if (isLSB) {
      xv = _is32 ? IntOps.bitSwap32(x) : IntOps.bitSwap64(x);
      yv = _is32 ? IntOps.bitSwap32(y) : IntOps.bitSwap64(y);
    }
    if (!_is32) {
      xv ^= 1 << 63;
      yv ^= 1 << 63;
    }
    return (xv > yv ? 1 : 0) - (xv < yv ? 1 : 0);
  }

  // Bit Array Operations
  // --------------------

  bool bitArrayTestBit(List<int> buf, int index, [int offset = 0]) {
    final int wordIndex = index ~/ numBits;
    final int bitIndex = index % numBits;
    return (buf[offset + wordIndex] & indexAsMask(bitIndex)) != 0;
  }

  void bitArraySetBit(List<int> buf, int index, [int offset = 0]) {
    final int wordIndex = offset + index ~/ numBits;
    final int bitIndex = index % numBits;
    buf[wordIndex] = _w(buf[wordIndex] | indexAsMask(bitIndex));
  }

  void bitArrayOrBit(List<int> buf, int index, bool value, [int offset = 0]) {
    final int wordIndex = offset + index ~/ numBits;
    final int bitIndex = index % numBits;
    buf[wordIndex] =
        _w(buf[wordIndex] | indexAsMaskValue(bitIndex, value ? 1 : 0));
  }

  void bitArrayClearBit(List<int> buf, int index, [int offset = 0]) {
    final int wordIndex = offset + index ~/ numBits;
    final int bitIndex = index % numBits;
    buf[wordIndex] = _w(buf[wordIndex] & ~indexAsMask(bitIndex));
  }

  /// `bit_array_op<BitOp, FullOp>()`.
  void bitArrayOp(BitOperator bitOp, BitOperator fullOp, List<int> buf,
      int index, int count,
      [int offset = 0]) {
    if (count == 0) return;

    int wordIndex = offset + index ~/ numBits; // T[]
    final int bitIndex = index % numBits; // T[][]

    final int firstNBits =
        numBits - bitIndex < count ? numBits - bitIndex : count;
    final int firstNBitsMask =
        shiftToEnd(nonZeroStartMask(firstNBits), bitIndex);

    buf[wordIndex] = _w(bitOp.op(buf[wordIndex], firstNBitsMask));
    count -= firstNBits;
    if (count == 0) return;

    wordIndex++;
    while (count >= numBits) {
      buf[wordIndex] = _w(fullOp.op(buf[wordIndex], ones()));
      wordIndex++;
      count -= numBits;
    }

    if (count != 0) {
      final int lastNBitsMask = nonZeroStartMask(count);
      buf[wordIndex] = _w(bitOp.op(buf[wordIndex], lastNBitsMask));
    }
  }

  /// `bit_array_combine_words<BitOp>()`.
  void bitArrayCombineWords(BitOperator bitOp, List<int> dst, int dstOffset,
      List<int> src, int srcOffset, int count) {
    for (int i = 0; i < count; i++) {
      dst[dstOffset + i] = _w(bitOp.op(dst[dstOffset + i], src[srcOffset + i]));
    }
  }

  void bitArrayFill(List<int> buf, int index, int count, [int offset = 0]) =>
      bitArrayOp(BitOperator.or, BitOperator.assign, buf, index, count, offset);

  void bitArrayAnd(List<int> buf, int index, int count, [int offset = 0]) =>
      bitArrayOp(
          BitOperator.and, BitOperator.assign, buf, index, count, offset);

  void bitArrayClear(List<int> buf, int index, int count, [int offset = 0]) =>
      bitArrayOp(
          BitOperator.andNot, BitOperator.assignNot, buf, index, count, offset);

  void bitArrayNotAnd(List<int> buf, int index, int count, [int offset = 0]) =>
      bitArrayOp(
          BitOperator.notAnd, BitOperator.assign, buf, index, count, offset);

  /// `bit_array_first_bit()` - returns the index or -1 (upstream stores
  /// `all_ones<IndexType>()` to `index_out` and returns false).
  int bitArrayFirstBit(List<int> data, int count, [int offset = 0]) {
    for (int i = 0; i < count; i++) {
      final int bits = data[offset + i];
      if (bits != 0) return countZerosFromStart(bits) + i * numBits;
    }
    return -1;
  }

  /// `bit_array_last_bit()` - returns the index or -1.
  int bitArrayLastBit(List<int> data, int count, [int offset = 0]) {
    int i = count;
    while (i != 0) {
      final int bits = data[offset + --i];
      if (bits != 0) {
        return (bitMask - countZerosFromEnd(bits)) + i * numBits;
      }
    }
    return -1;
  }
}

/// `ParametrizedBitOps<...>::BitIterator`.
final class BitIterator {
  final ParametrizedBitOps ops;
  int _bitWord;

  BitIterator(this.ops, [int bitWord = 0]) : _bitWord = bitWord;

  void init(int bitWord) => _bitWord = bitWord;

  bool hasNext() => _bitWord != 0;

  int next() {
    assert(_bitWord != 0);
    final int index = ops.countZerosFromStart(_bitWord);
    _bitWord ^= ops.indexAsMask(index);
    return index;
  }
}

/// `ParametrizedBitOps<...>::BitChunkIterator<kBitsPerChunkShift>`.
final class BitChunkIterator {
  final ParametrizedBitOps ops;
  final int bitsPerChunkShift;
  int _bitWord;

  BitChunkIterator(this.ops, this.bitsPerChunkShift, [int bitWord = 0])
      : _bitWord = bitWord;

  void init(int bitWord) => _bitWord = bitWord;

  bool hasNext() => _bitWord != 0;

  int next() {
    assert(_bitWord != 0);
    final int index = ops.countZerosFromStart(_bitWord);
    _bitWord ^= ops.indexAsMask(index);
    return index >> bitsPerChunkShift;
  }
}

/// `ParametrizedBitOps<...>::BitVectorIterator`.
final class BitVectorIterator {
  final ParametrizedBitOps ops;
  late List<int> _data;
  int _ptr = 0;
  int _idx = 0;
  int _end = 0;
  int _current = 0;

  /// [dataOffset] is the word index of the first word (upstream `data`).
  BitVectorIterator(this.ops, List<int> data, int numBitWords,
      [int start = 0, int dataOffset = 0]) {
    init(data, numBitWords, start, dataOffset);
  }

  void init(List<int> data, int numBitWords,
      [int start = 0, int dataOffset = 0]) {
    final int numBits = ops.numBits;
    int ptr = dataOffset + start ~/ numBits;
    int idx = IntOps.alignDown(start, numBits);
    final int end = numBitWords * numBits;

    int bitWord = 0;
    if (idx < end) {
      final int firstNBitsMask = ops.shiftToEnd(ops.ones(), start % numBits);
      bitWord = data[ptr++] & firstNBitsMask;
      while (bitWord == 0 && (idx += numBits) < end) {
        bitWord = data[ptr++];
      }
    }

    _data = data;
    _ptr = ptr;
    _idx = idx;
    _end = end;
    _current = bitWord;
  }

  bool hasNext() => _current != 0;

  int next() {
    assert(_current != 0);
    final int cnt = ops.countZerosFromStart(_current);
    int bitWord = _current ^ ops.indexAsMask(cnt);

    final int n = _idx + cnt;
    while (bitWord == 0 && (_idx += ops.numBits) < _end) {
      bitWord = _data[_ptr++];
    }

    _current = bitWord;
    return n;
  }

  int peekNext() {
    assert(_current != 0);
    return _idx + ops.countZerosFromStart(_current);
  }
}

/// `ParametrizedBitOps<...>::BitVectorFlipIterator`.
final class BitVectorFlipIterator {
  final ParametrizedBitOps ops;
  late List<int> _data;
  int _ptr = 0;
  int _idx = 0;
  int _end = 0;
  int _current = 0;
  int _xorMask = 0;

  BitVectorFlipIterator(this.ops, List<int> data, int numBitWords,
      [int start = 0, int xorMask = 0, int dataOffset = 0]) {
    init(data, numBitWords, start, xorMask, dataOffset);
  }

  void init(List<int> data, int numBitWords,
      [int start = 0, int xorMask = 0, int dataOffset = 0]) {
    final int numBits = ops.numBits;
    int ptr = dataOffset + start ~/ numBits;
    int idx = IntOps.alignDown(start, numBits);
    final int end = numBitWords * numBits;

    int bitWord = 0;
    if (idx < end) {
      final int firstNBitsMask = ops.shiftToEnd(ops.ones(), start % numBits);
      bitWord = ops._w((data[ptr++] ^ xorMask) & firstNBitsMask);
      while (bitWord == 0 && (idx += numBits) < end) {
        bitWord = ops._w(data[ptr++] ^ xorMask);
      }
    }

    _data = data;
    _ptr = ptr;
    _idx = idx;
    _end = end;
    _current = bitWord;
    _xorMask = xorMask;
  }

  int get xorMask => _xorMask;

  bool hasNext() => _current != 0;

  int next() {
    assert(_current != 0);
    final int cnt = ops.countZerosFromStart(_current);
    int bitWord = _current ^ ops.indexAsMask(cnt);

    final int n = _idx + cnt;
    while (bitWord == 0 && (_idx += ops.numBits) < _end) {
      bitWord = ops._w(_data[_ptr++] ^ _xorMask);
    }

    _current = bitWord;
    return n;
  }

  int nextAndFlip() {
    assert(_current != 0);
    final int cnt = ops.countZerosFromStart(_current);
    int bitWord = ops._w(_current ^ ops.shiftToEnd(ops.ones(), cnt));
    _xorMask = ops._w(_xorMask ^ ops.ones());

    final int n = _idx + cnt;
    while (bitWord == 0 && (_idx += ops.numBits) < _end) {
      bitWord = ops._w(_data[_ptr++] ^ _xorMask);
    }

    _current = bitWord;
    return n;
  }

  int peekNext() {
    assert(_current != 0);
    return _idx + ops.countZerosFromStart(_current);
  }
}

/// `bl::BitWordIterator<T>` - iterates set bits from the LSB (`ctz`); works
/// for 32-bit and 64-bit words.
final class BitWordIterator {
  int _bitWord;

  BitWordIterator(int bitWord) : _bitWord = bitWord;

  void init(int bitWord) => _bitWord = bitWord;

  bool hasNext() => _bitWord != 0;

  int next() {
    assert(_bitWord != 0);
    final int index = IntOps.ctz64(_bitWord);
    _bitWord ^= 1 << index;
    return index;
  }
}
