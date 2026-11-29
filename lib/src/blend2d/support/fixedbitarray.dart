// Port of blend2d/support/fixedbitarray_p.h (bl::FixedBitArray<T, N>).
//
// Upstream's users instantiate it with `BLBitWord` (`uintptr_t`); the port
// follows the 64-bit size model (see api.dart) and defaults to 64-bit words
// (two's complement Dart ints); 32-bit words are available with
// `bitsPerWord: 32`. Bits are LSB first within a word, like upstream.

/// `bl::FixedBitArray<T, N>`.
final class FixedBitArray {
  /// `N` - number of bits.
  final int bitCount;

  /// `kSizeOfTInBits`.
  final int bitsPerWord;

  /// `data[kFixedArraySize]`.
  final List<int> data;

  FixedBitArray(this.bitCount, {this.bitsPerWord = 64})
      : assert(bitsPerWord == 32 || bitsPerWord == 64),
        data = List<int>.filled((bitCount + bitsPerWord - 1) ~/ bitsPerWord, 0,
            growable: false);

  int get _ones => bitsPerWord == 64 ? -1 : 0xFFFFFFFF;

  /// `size_in_words()`.
  int get sizeInWords => data.length;

  bool bitAt(int index) {
    assert(index < bitCount);
    return ((data[index ~/ bitsPerWord] >>> (index % bitsPerWord)) & 0x1) != 0;
  }

  void setAt(int index) {
    assert(index < bitCount);
    data[index ~/ bitsPerWord] |= 1 << (index % bitsPerWord);
  }

  /// `set_at(index, value)`.
  void setAtValue(int index, int value) {
    assert(index < bitCount);
    final int clrMask = 1 << (index % bitsPerWord);
    final int setMask = (value << (index % bitsPerWord)) & _ones;
    final int i = index ~/ bitsPerWord;
    data[i] = (data[i] & ~clrMask & _ones) | setMask;
  }

  void fillAt(int index, int value) {
    assert(index < bitCount);
    data[index ~/ bitsPerWord] |= (value << (index % bitsPerWord)) & _ones;
  }

  void clearAt(int index) {
    assert(index < bitCount);
    final int i = index ~/ bitsPerWord;
    data[i] &= ~(1 << (index % bitsPerWord)) & _ones;
  }

  void clearAll() {
    for (int i = 0; i < data.length; i++) {
      data[i] = 0;
    }
  }

  void setAll() {
    for (int i = 0; i < data.length; i++) {
      data[i] = _ones;
    }
  }
}
