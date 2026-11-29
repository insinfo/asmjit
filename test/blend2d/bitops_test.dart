// Port of blend2d/support/bitops_test.cpp.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/support/bitops.dart';
import 'package:asmjit/src/blend2d/support/fixedbitarray.dart';
import 'package:test/test.dart';

const ParametrizedBitOps lsb = ParametrizedBitOps.lsb32;
const ParametrizedBitOps msb = ParametrizedBitOps.msb32;

void main() {
  test('bit_array_fill', () {
    final Uint32List bits = Uint32List(3);
    lsb.bitArrayFill(bits, 1, 94);
    expect(bits, <int>[0xFFFFFFFE, 0xFFFFFFFF, 0x7FFFFFFF]);

    bits.fillRange(0, 3, 0);
    msb.bitArrayFill(bits, 1, 94);
    expect(bits, <int>[0x7FFFFFFF, 0xFFFFFFFF, 0xFFFFFFFE]);
  });

  test('BitIterator', () {
    final BitIterator lsbIt = BitIterator(lsb, 0x40000010);
    expect(lsbIt.hasNext(), isTrue);
    expect(lsbIt.next(), 4);
    expect(lsbIt.hasNext(), isTrue);
    expect(lsbIt.next(), 30);
    expect(lsbIt.hasNext(), isFalse);

    final BitIterator msbIt = BitIterator(msb, 0x40000010);
    expect(msbIt.hasNext(), isTrue);
    expect(msbIt.next(), 1);
    expect(msbIt.hasNext(), isTrue);
    expect(msbIt.next(), 27);
    expect(msbIt.hasNext(), isFalse);
  });

  test('BitVectorIterator', () {
    final Uint32List lsbBits = Uint32List.fromList(<int>[1, 0x80000000]);
    final Uint32List msbBits = Uint32List.fromList(<int>[1, 0x80000000]);

    final BitVectorIterator lsbIt = BitVectorIterator(lsb, lsbBits, 2);
    expect(lsbIt.hasNext(), isTrue);
    expect(lsbIt.next(), 0);
    expect(lsbIt.hasNext(), isTrue);
    expect(lsbIt.next(), 63);
    expect(lsbIt.hasNext(), isFalse);

    final BitVectorIterator msbIt = BitVectorIterator(msb, msbBits, 2);
    expect(msbIt.hasNext(), isTrue);
    expect(msbIt.next(), 31);
    expect(msbIt.hasNext(), isTrue);
    expect(msbIt.next(), 32);
    expect(msbIt.hasNext(), isFalse);
  });

  test('BitVectorFlipIterator', () {
    final Uint32List lsbBits =
        Uint32List.fromList(<int>[0xFFFFFFF0, 0x00FFFFFF]);
    final Uint32List msbBits =
        Uint32List.fromList(<int>[0x0FFFFFFF, 0xFFFFFF00]);

    final BitVectorFlipIterator lsbIt = BitVectorFlipIterator(lsb, lsbBits, 2);
    expect(lsbIt.hasNext(), isTrue);
    expect(lsbIt.peekNext(), 4);
    expect(lsbIt.nextAndFlip(), 4);
    expect(lsbIt.hasNext(), isTrue);
    expect(lsbIt.peekNext(), 56);
    expect(lsbIt.nextAndFlip(), 56);
    expect(lsbIt.hasNext(), isFalse);

    final BitVectorFlipIterator msbIt = BitVectorFlipIterator(msb, msbBits, 2);
    expect(msbIt.hasNext(), isTrue);
    expect(msbIt.peekNext(), 4);
    expect(msbIt.nextAndFlip(), 4);
    expect(msbIt.hasNext(), isTrue);
    expect(msbIt.peekNext(), 56);
    expect(msbIt.nextAndFlip(), 56);
    expect(msbIt.hasNext(), isFalse);
  });

  // Not upstream (FixedBitArray has no upstream test).
  test('FixedBitArray', () {
    final FixedBitArray a = FixedBitArray(130);
    expect(a.sizeInWords, 3);
    a.setAt(0);
    a.setAt(63);
    a.setAt(129);
    expect(a.data, <int>[1 | (1 << 63), 0, 2]);
    expect(a.bitAt(63), isTrue);
    expect(a.bitAt(62), isFalse);
    a.clearAt(63);
    a.setAtValue(64, 1);
    a.setAtValue(0, 0);
    a.fillAt(65, 1);
    expect(a.data, <int>[0, 3, 2]);
    a.setAll();
    expect(a.data, <int>[-1, -1, -1]);
    a.clearAll();
    expect(a.data, <int>[0, 0, 0]);

    final FixedBitArray b = FixedBitArray(40, bitsPerWord: 32);
    b.setAll();
    b.clearAt(31);
    expect(b.data, <int>[0x7FFFFFFF, 0xFFFFFFFF]);
  });

  // Not upstream: the 64-bit (`BLBitWord`) variants.
  test('64-bit words', () {
    final List<int> bits = <int>[0, 0];
    ParametrizedBitOps.lsb64.bitArrayFill(bits, 1, 126);
    expect(bits, <int>[-2, 0x7FFFFFFFFFFFFFFF]);
    bits[0] = 0;
    bits[1] = 0;
    ParametrizedBitOps.msb64.bitArrayFill(bits, 1, 126);
    expect(bits, <int>[0x7FFFFFFFFFFFFFFF, -2]);
    expect(ParametrizedBitOps.msb64.indexAsMask(0), 1 << 63);
    expect(ParametrizedBitOps.msb64.countZerosFromStart(1 << 63), 0);
    expect(ParametrizedBitOps.msb64.bitArrayLastBit(bits, 2), 126);
    expect(ParametrizedBitOps.msb64.compare(-1, 1), 1);
    final BitWordIterator it = BitWordIterator((1 << 63) | 5);
    expect(<int>[it.next(), it.next(), it.next()], <int>[0, 2, 63]);
    expect(it.hasNext(), isFalse);
  });
}
