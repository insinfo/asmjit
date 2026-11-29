// Port of blend2d/support/memops_test.cpp.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/support/memops.dart';
import 'package:test/test.dart';

void main() {
  test('bl::MemOps - Read & Write', () {
    final Uint8List arr = Uint8List(32);

    MemOps.writeU16uBE(arr, 1, 0x0102);
    MemOps.writeU16uBE(arr, 3, 0x0304);
    expect(MemOps.readU32uBE(arr, 1), 0x01020304);
    expect(MemOps.readU32uLE(arr, 1), 0x04030201);
    expect(MemOps.readU32uBE(arr, 2), 0x02030400);
    expect(MemOps.readU32uLE(arr, 2), 0x00040302);

    MemOps.writeU32uLE(arr, 5, 0x05060708);
    expect(MemOps.readU64uBE(arr, 1), 0x0102030408070605);
    expect(MemOps.readU64uLE(arr, 1), 0x0506070804030201);

    MemOps.writeU64uLE(arr, 7, 0x1122334455667788);
    expect(MemOps.readU32uBE(arr, 8), 0x77665544);
  });

  test('bl::MemOps - Copy Forward', () {
    final Uint8List data = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);

    MemOps.copyForwardInlineT<int>(data, 0, data, 1, 4);
    expect(data[0], 2);
    expect(data[1], 3);
    expect(data[2], 4);
    expect(data[3], 5);
    expect(data[4], 5);
  });
}
