import 'package:asmjit/src/asmjit/arm/a64.dart';
import 'package:asmjit/src/asmjit/arm/a64_assembler.dart';
import 'package:test/test.dart';

void main() {
  group('A64Assembler', () {
    late A64Assembler asm;

    setUp(() {
      asm = A64Assembler.create();
    });

    test('Basic Instructions', () {
      asm.mov(x0, x1);
      asm.addImm(x0, x0, 1);
      asm.ret(x30);

      final bytes = asm.code.text.buffer.bytes;
      expect(bytes.length, equals(12));

      // ORR x0, xzr, x1 (MOV x0, x1) -> sf=1, op=01010100, rm=x1, rn=xzr, rd=x0
      // 0xAA0103E0
      expect(bytes.sublist(0, 4), equals([0xE0, 0x03, 0x01, 0xAA]));
    });

    test('Load/Store', () {
      asm.str(x0, A64Mem.baseOffset(sp, 16));
      asm.ldr(x0, A64Mem.baseOffset(sp, 16));
      asm.ldp(x29, x30, A64Mem.baseOffset(sp, 0));
      asm.strb(w0, A64Mem.baseOffset(sp, 0));
      asm.ldrb(w1, A64Mem.baseOffset(sp, 0));
      asm.strh(w2, A64Mem.baseOffset(sp, 2));
      asm.ldrh(w3, A64Mem.baseOffset(sp, 2));
      asm.ldrsb(x4, A64Mem.baseOffset(sp, 0));
      asm.ldrsh(x5, A64Mem.baseOffset(sp, 2));
      asm.ldrsw(x6, A64Mem.baseOffset(sp, 4));
      asm.strVec(v0.q, sp, 0);
      asm.ldrVec(v1.q, sp, 0);
      asm.ldrVecLiteral(v2.q, 0);
      asm.ldur(x7, A64Mem.baseOffset(sp, -8));
      asm.stur(x8, A64Mem.baseOffset(sp, -8));

      final bytes = asm.code.text.buffer.bytes;
      expect(bytes.length, greaterThan(0));
    });

    test('Branches', () {
      final label = asm.newLabel();
      asm.b(label);
      asm.nop();
      asm.bind(label);
      asm.adr(x0, label);
      asm.ret(x30);

      asm.finalize();
      final bytes = asm.code.text.buffer.bytes;
      // B offset=8 (since NOP is 4 bytes + 4 bytes for B itself). imm26=2
      // 0x14000002
      expect(bytes.sublist(0, 4), equals([0x02, 0x00, 0x00, 0x14]));
    });

    test('Floating Point', () {
      asm.fadd(s0, s1, s2);
      asm.fadd(d0, d1, d2);

      final bytes = asm.code.text.buffer.bytes;
      expect(bytes.length, equals(8));
      expect(bytes.sublist(0, 4), equals([0x20, 0x28, 0x22, 0x1E]));
      expect(bytes.sublist(4, 8), equals([0x20, 0x28, 0x62, 0x1E]));
    });

    test('Vector ALU (integer)', () {
      asm.addVec(v0.s, v1.s, v2.s);
      asm.subVec(v0.s, v1.s, v2.s);
      asm.mulVec(v0.s, v1.s, v2.s);
      asm.andVec(v0.q, v1.q, v2.q);
      asm.orrVec(v0.q, v1.q, v2.q);
      asm.eorVec(v0.q, v1.q, v2.q);

      final bytes = asm.code.text.buffer.bytes;
      expect(bytes.length, equals(24));
      expect(bytes.sublist(0, 4), equals([0x20, 0x84, 0xA2, 0x4E])); // add
      expect(bytes.sublist(4, 8), equals([0x20, 0x84, 0xA2, 0x6E])); // sub
      expect(bytes.sublist(8, 12), equals([0x20, 0x9C, 0xA2, 0x4E])); // mul
      expect(bytes.sublist(12, 16), equals([0x20, 0x1C, 0x22, 0x4E])); // and
      expect(bytes.sublist(16, 20), equals([0x20, 0x1C, 0xA2, 0x4E])); // orr
      expect(bytes.sublist(20, 24), equals([0x20, 0x1C, 0x22, 0x6E])); // eor
    });
    test('Vector FP', () {
      asm.faddVec(v0.s, v1.s, v2.s); // 4S
      asm.fsubVec(v0.s, v1.s, v2.s); // 4S
      asm.fmulVec(v0.s, v1.s, v2.s); // 4S
      asm.fdivVec(v0.s, v1.s, v2.s); // 4S
      asm.fmaxVec(v0.s, v1.s, v2.s); // 4S
      asm.fminVec(v0.s, v1.s, v2.s); // 4S

      final bytes = asm.code.text.buffer.bytes;
      expect(bytes.length, equals(24));
    });
  });
}
