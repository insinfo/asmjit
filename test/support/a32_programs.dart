// AArch32 (A32) programs with labels, shared by tool/gen_a32_goldens.dart
// (which assembles their logs with LLVM into test/data/a32_programs.txt)
// and test/asmjit/a32_assembler_test.dart (which builds them with the
// port): forward and backward branches, conditional branches, calls, ADR,
// PC-relative loads (LDR, LDRD, LDRH, VLDR), literal pools, alignment and
// data.
import 'package:asmjit/asmjit.dart';
import 'package:asmjit/a32.dart' as a32;

typedef A32Program = void Function(A32Assembler a);

final Map<String, A32Program> a32Programs = {
  'branches': (a) {
    final top = a.newLabel();
    final mid = a.newLabel();
    final end = a.newLabel();
    a.bind(top);
    a.b(end);
    a.b(A32Cond.eq, mid);
    a.bl(top);
    a.bl(A32Cond.ne, end);
    a.bind(mid);
    a.add(a32.r0, a32.r0, 1);
    a.cmp(a32.r0, 10);
    a.b(A32Cond.lt, mid);
    a.b(A32Cond.hs, top);
    a.bind(end);
    a.bx(a32.lr);
  },
  'loop sum': (a) {
    final loop = a.newLabel();
    final done = a.newLabel();
    a.mov(a32.r1, 0);
    a.cmp(a32.r0, 0);
    a.b(A32Cond.eq, done);
    a.bind(loop);
    a.add(a32.r1, a32.r1, a32.r0);
    a.subs(a32.r0, a32.r0, 1);
    a.b(A32Cond.ne, loop);
    a.bind(done);
    a.mov(a32.r0, a32.r1);
    a.bx(a32.lr);
  },
  'adr': (a) {
    final back = a.newLabel();
    final fwd = a.newLabel();
    a.bind(back);
    a.nop();
    a.adr(a32.r0, back);
    a.adr(a32.r1, fwd);
    a.adr(A32Cond.ne, a32.r2, fwd);
    for (var i = 0; i < 4; i++) {
      a.nop();
    }
    a.bind(fwd);
    a.bx(a32.lr);
  },
  'pc-relative loads': (a) {
    final data = a.newLabel();
    final back = a.newLabel();
    a.bind(back);
    a.embedUInt32(0x11223344);
    a.ldr(a32.r0, a32.ptrLabel(data));
    a.ldr(a32.r1, a32.ptrLabel(data, 4));
    a.ldr(a32.r2, a32.ptrLabel(back));
    a.ldrd(a32.r4, a32.r5, a32.ptrLabel(data));
    a.ldrh(a32.r3, a32.ptrLabel(data, 2));
    a.ldrsb(a32.r3, a32.ptrLabel(back));
    a.vldr(A32DataType.f64, a32.d0, a32.ptrLabel(data));
    a.vldr(A32DataType.f32, a32.s2, a32.ptrLabel(back));
    a.bx(a32.lr);
    a.align(AlignMode.data, 8);
    a.bind(data);
    a.embedUInt32(0xDEADBEEF);
    a.embedUInt32(0xCAFEBABE);
  },
  'literal pool': (a) {
    a.ldrLiteral(a32.r0, 0x12345678);
    a.ldrLiteral(a32.r1, 0xFFFFFFFF);
    a.ldrLiteral(a32.r2, 0x12345678);
    a.vldrLiteral(a32.d1, 1.5);
    a.vldrLiteral(a32.s4, -2.25);
    a.bx(a32.lr);
    a.embedLiteralPool();
  },
  'constants': (a) {
    a.movImm32(a32.r0, 0);
    a.movImm32(a32.r1, 0xFF000000);
    a.movImm32(a32.r2, 0xFFFFFF00);
    a.movImm32(a32.r3, 0x1234);
    a.movImm32(a32.r4, 0x12345678);
    a.movImm32(a32.r5, 0xFFFF0000);
    a.bx(a32.lr);
  },
  'align and data': (a) {
    a.nop();
    a.align(AlignMode.code, 16);
    a.add(a32.r0, a32.r1, a32.r2);
    a.embedUInt8(1);
    a.embedUInt16(0x0302);
    a.embedUInt8(0);
    a.embedUInt32(0x07060504);
  },
};
