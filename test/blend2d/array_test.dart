// Port of blend2d/core/array_test.cpp.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/array.dart';
import 'package:asmjit/src/blend2d/core/object.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/string.dart';
import 'package:test/test.dart';

const int kSuccess = BLResultCode.kSuccess;

void main() {
  test('Basic functionality - BLArray<int>', () {
    final BLArray<int> a = BLArray.int32();
    expect(a.size, 0);
    expect(a.capacity, greaterThan(0));
    expect(a.d.sso, isTrue);

    // [42]
    expect(a.append(42), kSuccess);
    expect(a.size, 1);
    expect(a[0], 42);
    expect(a.d.sso, isTrue);

    // [42, 1, 2, 3]
    expect(a.appendV(<int>[1, 2, 3]), kSuccess);
    expect(a.size, 4);
    expect(a.capacity, greaterThanOrEqualTo(4));
    expect(a[0], 42);
    expect(a[1], 1);
    expect(a[2], 2);
    expect(a[3], 3);
    expect(a.d.sso, isFalse);

    // [10, 42, 1, 2, 3]
    expect(a.prepend(10), kSuccess);
    expect(a.size, 5);
    expect(a[0], 10);
    expect(a[1], 42);
    expect(a[2], 1);
    expect(a[3], 2);
    expect(a[4], 3);
    expect(a.indexOf(4), blSizeMax);
    expect(a.indexOf(3), 4);
    expect(a.lastIndexOf(4), blSizeMax);
    expect(a.lastIndexOf(10), 0);

    final BLArray<int> b = BLArray.int32();
    expect(b.appendV(<int>[10, 42, 1, 2, 3]), kSuccess);
    expect(a.equals(b), isTrue);
    expect(b.append(99), kSuccess);
    expect(a.equals(b), isFalse);

    // [10, 3]
    expect(a.removeRange(BLRange(1, 4)), kSuccess);
    expect(a.size, 2);
    expect(a[0], 10);
    expect(a[1], 3);

    // [10, 33, 3]
    expect(a.insert(1, 33), kSuccess);
    expect(a.size, 3);
    expect(a[0], 10);
    expect(a[1], 33);
    expect(a[2], 3);

    // [10, 33, 3, 999, 1010, 2293]
    expect(a.insertV(2, <int>[999, 1010, 2293]), kSuccess);
    expect(a.size, 6);
    expect(a[0], 10);
    expect(a[1], 33);
    expect(a[2], 999);
    expect(a[3], 1010);
    expect(a[4], 2293);
    expect(a[5], 3);

    expect(a.insert(6, 1), kSuccess);
    expect(a[6], 1);

    expect(a.clear(), kSuccess);
    expect(a.insert(0, 1), kSuccess);
    expect(a.insert(1, 2), kSuccess);
    expect(a[0], 1);
    expect(a[1], 2);
  });

  test('Basic functionality - BLArray<uint8_t>', () {
    int accumulate(BLArray<int> array) {
      int acc = 0;
      final Uint8List data = array.data as Uint8List;
      for (int i = 0; i < array.size; i++) {
        acc += data[i];
      }
      return acc;
    }

    final BLArray<int> a = BLArray.uint8();
    expect(a.isEmpty, isTrue);

    for (int i = 0; i < 256; i++) {
      expect(a.append(i & 0xFF), kSuccess);
      expect(a.size, i + 1);
    }
    expect(accumulate(a), 255 * 128);

    final BLArray<int> b = BLArray.uint8();
    for (int i = 0; i < 256; i++) {
      b.appendData(a.view());
    }
    expect(accumulate(b), 255 * 128 * 256);

    a.reset();
    expect(a.isEmpty, isTrue);
    expect(a.d.sso, isTrue);

    for (int i = 0; i < 256; i += 2) {
      a.appendV(<int>[i & 0xFF, (i + 1) & 0xFF]);
    }
    expect(accumulate(a), 255 * 128);

    for (int i = 0; i < 256 * 255; i += 2) {
      a.appendV(<int>[i & 0xFF, (i + 1) & 0xFF]);
    }
    expect(accumulate(b), 255 * 128 * 256);
  });

  test('Basic functionality - BLArray<uint64_t>', () {
    final BLArray<int> a = BLArray.uint64();

    expect(a.size, 0);
    expect(a.capacity, greaterThan(0));
    expect(a.d.sso, isTrue);

    for (int i = 0; i < 1000; i++) {
      expect(a.append(i), kSuccess);
    }

    // NOTE: AppendItem must work, but it's never called by C++ API (C++ API would call bl_array_append_u64 instead).
    final Uint8List item = Uint8List(8);
    final ByteData itemBD = item.buffer.asByteData();
    for (int i = 0; i < 1000; i++) {
      itemBD.setUint64(0, i, Endian.little);
      expect(blArrayAppendItem(a, item), kSuccess);
    }

    expect(a.size, 2000);
    for (int i = 0; i < 2000; i++) {
      expect(a[i], i % 1000);
    }
  });

  test('Basic functionality - C API', () {
    final BLArrayCore a = BLArrayCore();
    final BLArray<int> b = BLArray.uint64();

    expect(blArrayInit(a, BLObjectType.kArrayUInt64), kSuccess);
    expect(blArrayGetSize(a), b.size);
    expect(blArrayGetCapacity(a), b.capacity);

    final Uint64List items = Uint64List.fromList(<int>[1, 2, 3, 4, 5]);
    final Uint8List itemBytes = items.buffer.asUint8List();
    expect(blArrayAppendData(a, itemBytes, 0, items.length), kSuccess);
    expect(blArrayGetSize(a), 5);

    Uint64List dataOf(BLArrayCore a) {
      final Uint8List bytes = blArrayGetData(a) as Uint8List;
      return bytes.buffer.asUint64List(bytes.offsetInBytes, blArrayGetSize(a));
    }

    for (int i = 0; i < items.length; i++) {
      expect(dataOf(a)[i], items[i]);
    }

    expect(blArrayInsertData(a, 1, itemBytes, 0, items.length), kSuccess);
    const List<int> itemsAfterInsertion = <int>[1, 1, 2, 3, 4, 5, 2, 3, 4, 5];
    for (int i = 0; i < itemsAfterInsertion.length; i++) {
      expect(dataOf(a)[i], itemsAfterInsertion[i]);
    }

    expect(blArrayDestroy(a), kSuccess);
  });

  test('External array', () {
    final BLArray<int> a = BLArray.int32();
    final Int32List externalData = Int32List(4);
    final Uint8List externalBytes = externalData.buffer.asUint8List();

    expect(a.assignExternalData(externalBytes, 0, 4, BLDataAccessFlags.kRW),
        kSuccess);
    expect(identical(a.data, externalBytes), isTrue);

    expect(a.append(42), kSuccess);
    expect(externalData[0], 42);

    expect(a.appendV(<int>[1, 2, 3]), kSuccess);
    expect(externalData[3], 3);

    // Appending more items the external array can hold must reallocate it.
    expect(a.append(4), kSuccess);
    expect(identical(a.data, externalBytes), isFalse);
    expect(a[0], 42);
    expect(a[1], 1);
    expect(a[2], 2);
    expect(a[3], 3);
    expect(a[4], 4);
  });

  test('String array', () {
    final BLArray<BLString> a = BLArray.objects(BLString.view);
    expect(a.size, 0);

    a.append(BLString.fromString('Hello'));
    expect(a.size, 1);
    expect(a[0].equals('Hello'), isTrue);

    a.insert(0, BLString.fromString('Blend2D'));
    expect(a.size, 2);
    expect(a[0].equals('Blend2D'), isTrue);
    expect(a[1].equals('Hello'), isTrue);

    a.insert(2, BLString.fromString('World!'));
    expect(a.size, 3);
    expect(a[0].equals('Blend2D'), isTrue);
    expect(a[1].equals('Hello'), isTrue);
    expect(a[2].equals('World!'), isTrue);

    a.insertData(1, a.view());
    expect(a.size, 6);
    expect(a[0].equals('Blend2D'), isTrue);
    expect(a[1].equals('Blend2D'), isTrue);
    expect(a[2].equals('Hello'), isTrue);
    expect(a[3].equals('World!'), isTrue);
    expect(a[4].equals('Hello'), isTrue);
    expect(a[5].equals('World!'), isTrue);
  });
}
