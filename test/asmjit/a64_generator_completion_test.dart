import 'package:test/test.dart';
import 'package:asmjit/asmjit.dart';

void main() {
  group('A64 Generator Completion', () {
    test('FP Scalar instructions', () {
      final env = Environment.aarch64();
      final code = CodeHolder(env: env);
      final asm = A64Assembler(code);

      asm.fneg(s0, s1);
      asm.fabs(d0, d1);
      asm.fsqrt(s2, s3);
      asm.fcmp(d0, d1);
      asm.fcsel(s0, s1, s2, A64Cond.eq);
      asm.fmax(s0, s1, s2);
      asm.fmin(d0, d1, d2);
      asm.fmaxnm(s0, s1, s2);
      asm.fminnm(d0, d1, d2);

      final bytes = asm.finalize().textBytes;
      expect(bytes.length, equals(9 * 4));
    });

    test('NEON Integer Misc instructions', () {
      final env = Environment.aarch64();
      final code = CodeHolder(env: env);
      final asm = A64Assembler(code);

      asm.negVec(v0.s, v1.s);
      asm.abs(v0.d, v1.d); // ABS usually vectors
      asm.mvnVec(v0.q, v1.q);
      asm.clsVec(v0.s, v1.s);
      asm.clzVec(v0.s, v1.s);
      asm.cntVec(v0.b, v1.b);
      asm.rev64(v0.s4, v1.s4);
      asm.rev32(v0.h8, v1.h8);
      asm.rev16(v0.b16, v1.b16);

      final bytes = asm.finalize().textBytes;
      expect(bytes.length, equals(9 * 4));
    });

    test('GP Misc/Conditional', () {
      final env = Environment.aarch64();
      final code = CodeHolder(env: env);
      final asm = A64Assembler(code);

      asm.clz(x0, x1);
      asm.cls(x0, x1);
      asm.rbit(x0, x1);
      asm.ccmp(x0, x1, 0, A64Cond.eq);
      asm.ccmp(x0, 7, 1, A64Cond.ne);
      asm.ccmn(x0, x1, 2, A64Cond.lt);
      asm.ccmn(x0, 3, 3, A64Cond.ge);

      asm.dmb(0xF);
      asm.dsb(0x8);
      asm.isb(0xF);

      final bytes = asm.finalize().textBytes;
      expect(bytes.length, equals(10 * 4));
    });

    test('NEON Logic instructions', () {
      final env = Environment.aarch64();
      final code = CodeHolder(env: env);
      final asm = A64Assembler(code);

      asm.bicVec(v0.s, v1.s, v2.s);
      asm.ornVec(v0.s, v1.s, v2.s);
      asm.bsl(v0.b16, v1.b16, v2.b16);
      asm.bit(v0.b16, v1.b16, v2.b16);
      asm.bif(v0.b16, v1.b16, v2.b16);

      final bytes = asm.finalize().textBytes;
      expect(bytes.length, equals(5 * 4));
    });

    test('NEON FP Vector instructions', () {
      final env = Environment.aarch64();
      final code = CodeHolder(env: env);
      final asm = A64Assembler(code);

      asm.fmaxVec(v0.s, v1.s, v2.s);
      asm.fminVec(v0.d, v1.d, v2.d);
      asm.fmaxnmVec(v0.s, v1.s, v2.s);
      asm.fminnmVec(v0.d, v1.d, v2.d);
      asm.faddp(v0.s4, v1.s4, v2.s4);

      final bytes = asm.finalize().textBytes;
      expect(bytes.length, equals(5 * 4));
    });

    test('Vector Moves', () {
      final env = Environment.aarch64();
      final code = CodeHolder(env: env);
      final asm = A64Assembler(code);

      asm.dup(v0.s, v1.at(3, 0));
      asm.dup(v0.b, v1.at(1, 7));
      asm.ins(v0.at(3, 0), v1.at(3, 1));
      asm.umov(x0.w, v0.at(1, 0));
      asm.smov(x0.w, v0.at(1, 0));

      final bytes = asm.finalize().textBytes;
      expect(bytes.length, equals(5 * 4));
    });
  });
}
