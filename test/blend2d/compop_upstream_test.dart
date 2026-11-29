// Compares the port's composition operator tables (core/compopinfo.dart)
// with upstream's, recorded by tool/upstream_blend2d/compop_dump.cpp in
// test/data/blend2d_compop.txt.

import 'dart:io';

import 'package:asmjit/src/blend2d/core/compop.dart';
import 'package:asmjit/src/blend2d/core/compopinfo.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:test/test.dart';

String _hex(int v, int width) =>
    v.toRadixString(16).toUpperCase().padLeft(width, '0');

List<String> _section(List<String> lines, String name) {
  final int start = lines.indexOf('=== $name');
  expect(start, isNot(-1), reason: 'missing section $name');
  int end = start + 1;
  while (end < lines.length && !lines[end].startsWith('===')) {
    end++;
  }
  return lines.sublist(start + 1, end);
}

void main() {
  final List<String> lines = File('test/data/blend2d_compop.txt')
      .readAsLinesSync()
      .where((String l) => l.isNotEmpty)
      .toList();

  test('comp_op_info_table matches upstream', () {
    final List<String> expected = _section(lines, 'info');
    final List<String> actual = <String>[
      for (int op = 0; op < kCompOpExtCount; op++)
        '$op ${_hex(CompOpInfo(compOpInfoTable[op]).flags, 4)}',
    ];
    expect(actual, expected);
    expect(actual.length, kCompOpExtCount);
  });

  test('comp_op_simplify_info_table matches upstream', () {
    final List<String> expected = _section(lines, 'simplify');
    final List<String> actual = <String>[];
    for (int dst = 0; dst <= BLFormat.kMaxValue; dst++) {
      for (int op = 0; op < kCompOpExtCount; op++) {
        for (int src = 0; src < kFormatExtCount; src++) {
          final CompOpSimplifyInfo info = compOpSimplifyInfo(op, dst, src);
          actual.add('$dst $op $src ${_hex(info.data, 8)} '
              '${_hex(info.signatureBits, 4)} ${info.compOp} '
              '${info.dstFormat} ${info.srcFormat} ${info.solidId}');
        }
      }
    }
    expect(actual.length, expected.length);
    for (int i = 0; i < actual.length; i++) {
      expect(actual[i], expected[i], reason: 'entry $i');
    }
  });

  test('comp_op_simplify_info_array_of points at the op records', () {
    final ({int index, dynamic records}) r =
        compOpSimplifyInfoArrayOf(CompOpExt.kSrcOver, FormatExt.kXRGB32);
    expect(r.index, CompOpExt.kSrcOver * kFormatExtCount);
    expect(
        r.records[r.index + FormatExt.kPRGB32],
        compOpSimplifyInfo(
                CompOpExt.kSrcOver, FormatExt.kXRGB32, FormatExt.kPRGB32)
            .data);
    expect(CompOpSimplifyInfo.dstCopy().solidId, CompOpSolidId.kAlwaysNop);
    expect(BLCompOp.kMaxValue + 1, CompOpExt.kAlphaInv);
  });
}
