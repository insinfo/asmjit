// Port of blend2d/tables/tables_test.cpp (UNIT tables).

import 'package:asmjit/src/blend2d/support/math.dart';
import 'package:asmjit/src/blend2d/tables/tables.dart';
import 'package:test/test.dart';

/// `unpremultiply_as_float_op(c, a)` - float arithmetic like upstream.
int _unpremultiplyAsFloatOp(int c, int a) {
  final double cf = Math.f32(c.toDouble());
  final double af = blMax(Math.f32(a.toDouble()), Math.f32(0.0001));
  return Math.roundToInt(Math.f32(Math.f32(cf / af) * 255.0));
}

void main() {
  test("'bl::common_table.unpremultiply_rcp' correctness", () {
    for (int a = 0; a < 256; a++) {
      for (int c = 0; c <= a; c++) {
        final int u0 = (c * commonTable.unpremultiplyRcp[a] + 0x8000) >> 16;
        final int u1 = _unpremultiplyAsFloatOp(c, a);
        expect(u0, u1, reason: 'C=$c, A=$a');
      }
    }
  });

  // Upstream runs this part on X86 only (the tables are used by PMADDWD
  // based SIMD code); the values are the same everywhere.
  test("'bl::common_table.unpremultiply_pmaddwd[Rcp|Rnd]' correctness", () {
    for (int a = 0; a < 256; a++) {
      for (int c = 0; c <= a; c++) {
        final int c0 = c;
        final int c1 = c << 6;

        final int r0 = commonTable.unpremultiplyPmaddwdRcp[a] & 0xFFFF;
        final int r1 = commonTable.unpremultiplyPmaddwdRcp[a] >> 16;
        final int rnd = commonTable.unpremultiplyPmaddwdRnd[a];

        final int u0 = (c0 * r0 + c1 * r1 + rnd) >> 13;
        final int u1 = _unpremultiplyAsFloatOp(c, a);
        expect(u0, u1, reason: 'C=$c, A=$a');
      }
    }
  });

  test('unpremultiply_rcp generator, bit_count_byte_table, modulo_table', () {
    for (int i = 0; i < 256; i++) {
      expect(commonTable.unpremultiplyRcp[i], i != 0 ? 0xFF00FF ~/ i : 0);
      int n = 0;
      for (int b = 0; b < 8; b++) {
        n += (i >> b) & 1;
      }
      expect(bitCountByteTable[i], n);
    }
    for (int n = 1; n < 18; n++) {
      for (int i = 0; i < 16; i++) {
        expect(moduloTable[n][i], (i + 1) % n);
      }
    }
    expect(moduloTable[0].every((int v) => v == 0), isTrue);
    expect(commonTable.bayerMatrix16x16.length, 512);
    expect(commonTable.bayerMatrix16x16[16], commonTable.bayerMatrix16x16[0]);
  });
}
