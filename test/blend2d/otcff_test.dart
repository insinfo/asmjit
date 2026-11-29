// Port of blend2d/opentype/otcff_test.cpp.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/opentype/otcff.dart';
import 'package:test/test.dart';

void main() {
  test('bl::OpenType::CFFImpl::read_float()', () {
    const double kTolerance = 1e-9;

    // (data, pass, value)
    final List<(List<int>, bool, double)> entries = <(List<int>, bool, double)>[
      (<int>[0xE2, 0xA2, 0x5F], true, -2.25),
      (<int>[0x0A, 0x14, 0x05, 0x41, 0xC3, 0xFF], true, 0.140541e-3),
      (<int>[0x0F], true, 0),
      (<int>[0x00, 0x0F], true, 0),
      (<int>[0x00, 0x0A, 0x1F], true, 0.1),
      (<int>[0x1F], true, 1),
      (<int>[0x10, 0x00, 0x0F], true, 10000),
      (<int>[0x12, 0x34, 0x5F], true, 12345),
      (<int>[0x12, 0x34, 0x5A, 0xFF], true, 12345),
      (<int>[0x12, 0x34, 0x5A, 0x00, 0xFF], true, 12345),
      (<int>[0x12, 0x34, 0x5A, 0x67, 0x89, 0xFF], true, 12345.6789),
      (<int>[0xA1, 0x23, 0x45, 0x67, 0x89, 0xFF], true, .123456789),
      (<int>[], false, 0.0),
      (<int>[0xA2], false, 0.0),
      (<int>[0x0A, 0x14], false, 0.0),
      (<int>[0x0A, 0x14, 0x05], false, 0.0),
      (<int>[0x0A, 0x14, 0x05, 0x51], false, 0.0),
      (<int>[0x00, 0x0A, 0x1A, 0xFF], false, 0.0),
      (<int>[0x0A, 0x14, 0x05, 0x51, 0xC3], false, 0.0),
    ];

    final CFFFloatOut out = CFFFloatOut();
    for (int i = 0; i < entries.length; i++) {
      final (List<int> bytes, bool pass, double value) = entries[i];
      final Uint8List data = Uint8List.fromList(bytes);
      out.value = 0.0;
      out.valueSizeInBytes = 0;

      final BLResult result = readFloat(data, 0, data.length, out);

      if (pass) {
        expect(result, BLResultCode.kSuccess,
            reason: 'Entry $i should have passed {Error=$result}');
        expect((out.value - value).abs(), lessThanOrEqualTo(kTolerance),
            reason: "Entry $i returned value '${out.value}' which doesn't "
                "match the expected value '$value'");
      } else {
        expect(result, isNot(BLResultCode.kSuccess),
            reason: 'Entry $i should have failed');
      }
    }
  });

  test('bl::OpenType::CFFImpl::DictIterator', () {
    // This example dump was taken from "The Compact Font Format
    // Specification" Appendix D.
    final Uint8List dump = Uint8List.fromList(<int>[
      0xF8, 0x1B, 0x00, 0xF8, 0x1C, 0x02, 0xF8, 0x1D, 0x03, 0xF8, //
      0x19, 0x04, 0x1C, 0x6F, 0x00, 0x0D, 0xFB, 0x3C, 0xFB, 0x6E, //
      0xFA, 0x7C, 0xFA, 0x16, 0x05, 0xE9, 0x11, 0xB8, 0xF1, 0x12, //
    ]);

    // (op, count, values)
    final List<(int, int, List<double>)> testEntries =
        <(int, int, List<double>)>[
      (CFFTable.kDictOpTopVersion, 1, <double>[391]),
      (CFFTable.kDictOpTopFullName, 1, <double>[392]),
      (CFFTable.kDictOpTopFamilyName, 1, <double>[393]),
      (CFFTable.kDictOpTopWeight, 1, <double>[389]),
      (CFFTable.kDictOpTopUniqueId, 1, <double>[28416]),
      (CFFTable.kDictOpTopFontBBox, 4, <double>[-168, -218, 1000, 898]),
      (CFFTable.kDictOpTopCharStrings, 1, <double>[94]),
      (CFFTable.kDictOpTopPrivate, 2, <double>[45, 102]),
    ];

    int index = 0;
    final DictIterator iter = DictIterator(dump, 0, dump.length);

    while (iter.hasNext) {
      expect(index, lessThan(testEntries.length),
          reason: 'DictIterator found more entries than the data contains');

      final DictEntry entry = DictEntry();
      expect(iter.next(entry), BLResultCode.kSuccess,
          reason: 'DictIterator failed to read entry #$index');

      final (int op, int count, List<double> values) = testEntries[index];
      expect(entry.op, op);
      expect(entry.count, count,
          reason: 'DictIterator failed to read entry #$index properly '
              '{entry.count == 0}');

      for (int j = 0; j < entry.count; j++) {
        expect(entry.values[j], values[j],
            reason: 'DictIterator failed to read entry #$index properly '
                '{entry.values[$j] (${entry.values[j]}) != ${values[j]})');
      }
      index++;
    }

    expect(index, testEntries.length,
        reason: 'DictIterator must iterate over all entries, only $index of '
            '${testEntries.length} iterated');
  });
}
