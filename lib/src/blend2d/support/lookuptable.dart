// Port of blend2d/support/lookuptable_p.h.
//
// Upstream builds `LookupTable<T, N>` at compile time from a generator
// (`make_lookup_table<T, N, Gen>()`); in Dart the generator runs once when
// the (usually `final`, lazily initialized) table is created. Tables of
// integers should be stored in typed lists by the caller (see
// [makeLookupTableU8] etc.).

import 'dart:typed_data';

/// `make_lookup_table<T, N, Gen>()`.
List<T> makeLookupTable<T>(int n, T Function(int index) gen) =>
    List<T>.generate(n, gen, growable: false);

/// `make_lookup_table<uint8_t, N, Gen>()`.
Uint8List makeLookupTableU8(int n, int Function(int index) gen) {
  final Uint8List t = Uint8List(n);
  for (int i = 0; i < n; i++) {
    t[i] = gen(i);
  }
  return t;
}

/// `make_lookup_table<uint16_t, N, Gen>()`.
Uint16List makeLookupTableU16(int n, int Function(int index) gen) {
  final Uint16List t = Uint16List(n);
  for (int i = 0; i < n; i++) {
    t[i] = gen(i);
  }
  return t;
}

/// `make_lookup_table<uint32_t, N, Gen>()`.
Uint32List makeLookupTableU32(int n, int Function(int index) gen) {
  final Uint32List t = Uint32List(n);
  for (int i = 0; i < n; i++) {
    t[i] = gen(i);
  }
  return t;
}

/// `BitLookupTable<N>` (bits packed in 64-bit `BLBitWord`s, LSB first, the
/// layout of a 64-bit host).
final class BitLookupTable {
  static const int kBitsPerBitWord = 64;

  final int kBitCount;
  final Uint32List _data;

  BitLookupTable._(this.kBitCount, this._data);

  int get kWordCount => (kBitCount + kBitsPerBitWord - 1) ~/ kBitsPerBitWord;

  int get size => kBitCount;

  /// The 64-bit words (`data[i]`).
  int word(int i) => _data[i * 2] | (_data[i * 2 + 1] << 32);

  bool operator [](int i) {
    assert(i < kBitCount);
    return ((_data[i >> 5] >> (i & 31)) & 1) != 0;
  }
}

/// `make_bit_table<N, Generator>()`: the generator is called for every bit
/// of every word (`BitTableGeneratorAdapter`), including the bits past [n]
/// that fill the last word.
BitLookupTable makeBitTable(int n, bool Function(int index) gen) {
  final int wordCount = (n + BitLookupTable.kBitsPerBitWord - 1) ~/
      BitLookupTable.kBitsPerBitWord;
  final Uint32List data = Uint32List(wordCount * 2);
  for (int i = 0; i < wordCount * 64; i++) {
    if (gen(i)) data[i >> 5] |= 1 << (i & 31);
  }
  return BitLookupTable._(n, data);
}
