// AArch32 (A32) assembler: programs with labels against LLVM
// (test/data/a32_programs.txt, tool/gen_a32_goldens.dart), label fixups
// across sections, relocations, alignment, errors, logging, InstAPI and the
// helpers of the A32 backend.
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/a32.dart' as a32;
import 'package:test/test.dart';

import '../support/a32_programs.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

class _Errors implements ErrorHandler {
  final messages = <String>[];
  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) =>
      messages.add(message);
}

void main() {
  group('A32 programs match LLVM', () {
    final expected = <String, String>{
      for (final line in File('test/data/a32_programs.txt').readAsLinesSync())
        if (!line.startsWith('#') && line.contains('|'))
          line.substring(0, line.indexOf('|')):
              line.substring(line.indexOf('|') + 1)
    };
    test('every program has LLVM bytes', () {
      expect(expected.keys.toSet(), a32Programs.keys.toSet());
    });
    for (final e in a32Programs.entries) {
      test(e.key, () {
        final code = CodeHolder(env: Environment.arm());
        e.value(A32Assembler(code));
        expect(code.hasUnresolvedFixups, isFalse);
        expect(_hex(code.text.buffer.bytes), expected[e.key]);
      });
    }
  });

  group('A32Assembler', () {
    late CodeHolder code;
    late A32Assembler a;

    setUp(() {
      code = CodeHolder(env: Environment.arm());
      a = A32Assembler(code);
    });

    test('condition codes and data types are parts of the instruction id', () {
      final id = A32Inst.compose(A32InstId.kVcvt,
          dt: A32DataType.f32, dt2: A32DataType.s32, cond: A32Cond.ne);
      expect(A32Inst.realId(id), A32InstId.kVcvt);
      expect(A32Inst.dt(id), A32DataType.f32);
      expect(A32Inst.dt2(id), A32DataType.s32);
      expect(A32Inst.cond(id), A32Cond.ne);
      // `kAL` is 0 (encoded as 0b1110) as upstream arm::CondCode.
      expect(A32Cond.al.value, 0);
      expect(A32Cond.al.encoding, 0xE);
      expect(A32Cond.eq.encoding, 0x0);
      expect(A32Cond.le.encoding, 0xD);
      expect(A32Cond.fromEncoding(0xB), A32Cond.lt);
      expect(A32Cond.ge.negated, A32Cond.lt);

      // The typed API takes them as leading operands.
      a.vcvt(A32Cond.ne, A32DataType.f32, A32DataType.s32, a32.s0, a32.s1);
      a.emit(id, [a32.s0, a32.s1]);
      expect(_hex(code.text.buffer.bytes), 'e00ab81ee00ab81e');
    });

    test('a branch to a label of another section', () {
      final data = code.newSection('.data', SectionFlags.none, alignment: 8);
      final target = a.newLabel();
      a.b(target);
      a.ldr(a32.r0, a32.ptrLabel(target));
      a.section(data);
      a.embedUInt32(0);
      a.bind(target);
      a.embedUInt32(0x11223344);
      a.section(code.text);
      a.bx(a32.lr);
      expect(code.hasUnresolvedFixups, isTrue);
      code.flatten();
      code.resolveCrossSectionFixups();
      expect(code.hasUnresolvedFixups, isFalse);
      // .text is 12 bytes, .data starts at 16: target is at 20.
      final t = code.text.buffer;
      expect(t.read32At(0), 0xEA000000 | ((20 - 0 - 8) >> 2));
      expect(t.read32At(4), 0xE59F0000 | (20 - 4 - 8));
    });

    test('a displacement out of range is an error', () {
      final far = a.newLabel();
      a.bind(far);
      for (var i = 0; i < 1100; i++) {
        a.nop();
      }
      expect(
          () => a.ldr(a32.r0, a32.ptrLabel(far)), throwsA(isA<A32EmitError>()));
      final fwd = a.newLabel();
      a.ldr(a32.r0, a32.ptrLabel(fwd));
      for (var i = 0; i < 1100; i++) {
        a.nop();
      }
      expect(() => a.bind(fwd), throwsA(isA<AsmJitException>()));
    });

    test('embedLabel() and relocateToBase() use 32-bit addresses', () {
      final label = a.newLabel();
      a.bind(label);
      a.bx(a32.lr);
      a.embedLabel(label);
      code.flatten();
      code.relocateToBase(0x10000);
      expect(code.text.buffer.read32At(4), 0x10000);
    });

    test('align(): NOP for code, zeros for data', () {
      a.embedUInt8(0xFF);
      a.align(AlignMode.zero, 4);
      a.align(AlignMode.code, 16);
      a.align(AlignMode.data, 4);
      expect(_hex(code.text.buffer.bytes), 'ff00000000f020e300f020e300f020e3');
      a.embedUInt8(0);
      expect(() => a.align(AlignMode.code, 8), throwsA(isA<AsmJitException>()));
    });

    test('an instruction that cannot be encoded is reported', () {
      final errors = _Errors();
      a.setErrorHandler(errors);
      // 0x101 is not an ARM modified immediate.
      expect(
          () => a.add(a32.r0, a32.r1, 0x101),
          throwsA(isA<A32EmitError>()
              .having((e) => e.error, 'error', 'invalidImmediate')));
      // CLZ does not accept PC.
      expect(
          () => a.clz(a32.pc, a32.r0),
          throwsA(isA<A32EmitError>()
              .having((e) => e.error, 'error', 'invalidPhysId')));
      // NEON instructions are unconditional.
      expect(() => a.vadd(A32Cond.eq, A32DataType.i32, a32.d0, a32.d1, a32.d2),
          throwsA(isA<A32EmitError>()));
      expect(errors.messages, [
        'InvalidImmediate: add r0, r1, #257',
        'InvalidPhysId: clz pc, r0',
        'InvalidInstruction: vaddeq.i32 d0, d1, d2',
      ]);
      expect(code.text.buffer.length, 0);
    });

    test('logging', () {
      final logger = StringLogger();
      code.setLogger(logger);
      final loop = a.newLabel();
      a.bind(loop);
      a.add(A32Cond.ne, a32.r0, a32.r1, a32.r2, a32.lsl(3));
      a.vld1(A32DataType.u16, a32.vecList(a32.d0, 2), a32.ptrWriteback(a32.r1));
      a.ldmia(a32.ptrWriteback(a32.r0), a32.regList([a32.r4, a32.r5]));
      a.push(a32.regList([a32.r4, a32.lr]));
      a.vmrs(a32.pc);
      a.b(A32Cond.hs, loop);
      expect(logger.content, '''
L0:
addne r0, r1, r2, lsl #3
vld1.16 {d0, d1}, [r1]!
ldm r0!, {r4, r5}
push {r4, lr}
vmrs APSR_nzcv, fpscr
bhs L0
''');
    });

    test('kValidateAssembler validates before encoding', () {
      a.diagnosticOptions |= DiagnosticOptions.kValidateAssembler;
      a.mov(a32.r0, 255);
      expect(() => a.mov(a32.r0, 257), throwsA(isA<AsmJitException>()));
      expect(code.text.buffer.length, 4);
    });
  });

  group('A32 InstAPI', () {
    test('names and ids', () {
      for (var id = 0; id < A32InstId.kCount; id++) {
        final name = a32InstIdToString(id);
        expect(name, kA32InstNames[id]);
        expect(InstAPI.stringToInstId(Arch.arm, name!), id);
      }
      expect(InstAPI.stringToInstId(Arch.arm, 'vadd'), A32InstId.kVadd);
      expect(InstAPI.stringToInstId(Arch.arm, 'vadd.i32'), InstAPI.kIdNone);
      expect(InstAPI.stringToInstId(Arch.arm, 'and'), A32InstId.kAnd);
    });

    test('validate()', () {
      expect(
          InstAPI.validate(
              Arch.arm, A32InstId.kAdd, [a32.r0, a32.r1, 0xFF000000]),
          AsmJitError.ok);
      expect(
          InstAPI.validate(Arch.arm, A32InstId.kAdd, [a32.r0, a32.r1, 0x101]),
          AsmJitError.invalidImmediate);
      expect(
          InstAPI.validate(
              Arch.arm,
              A32Inst.compose(A32InstId.kVadd, dt: A32DataType.f32),
              [a32.q0, a32.q1, a32.q2]),
          AsmJitError.ok);
      expect(
          InstAPI.validate(Arch.arm, A32InstId.kVadd, [a32.q0, a32.q1, a32.q2]),
          AsmJitError.invalidInstruction);
    });

    test('queryFeatures()', () {
      final f = CpuFeatures();
      expect(
          InstAPI.queryFeatures(
              Arch.arm,
              A32Inst.compose(A32InstId.kVadd, dt: A32DataType.i32),
              [a32.q0, a32.q1, a32.q2],
              f),
          AsmJitError.ok);
      expect(f.has(ArmFeature.kASIMD), isTrue);
      final g = CpuFeatures();
      InstAPI.queryFeatures(
          Arch.arm, A32InstId.kSdiv, [a32.r0, a32.r1, a32.r2], g);
      expect(g.has(ArmFeature.kIDIVA), isTrue);
    });

    test('Formatter.formatInstruction() dispatches Arch.arm', () {
      final sb = StringBuffer();
      Formatter.formatInstruction(
          sb,
          0,
          null,
          Arch.arm,
          A32Inst.compose(A32InstId.kLdr, cond: A32Cond.gt),
          [a32.r0, a32.ptrPre(a32.r1, -4)]);
      expect(sb.toString(), 'ldrgt r0, [r1, #-4]!');
      final reg = StringBuffer();
      Formatter.formatRegister(reg, 0, null, Arch.arm, RegType.vec64, 17);
      expect(reg.toString(), 'd17');
    });
  });

  group('A32 helpers', () {
    test('ARM modified immediates round trip', () {
      for (final v in [
        0,
        1,
        0xFF,
        0x100,
        0x3FC,
        0xFF000000,
        0xF000000F,
        0x00AB0000,
        0x80000000,
      ]) {
        final enc = a32.encodeAArch32Imm(v);
        expect(enc, isNotNull, reason: v.toRadixString(16));
        expect(a32.decodeAArch32Imm(enc!), v);
      }
      for (final v in [0x101, 0x1FE01, 0xFFFFFFFF, -1, 0x100000000]) {
        expect(a32.encodeAArch32Imm(v), isNull, reason: '$v');
      }
      // Every encodable value: decode(encode(decode(x))) == decode(x).
      for (var imm12 = 0; imm12 < 4096; imm12++) {
        final v = a32.decodeAArch32Imm(imm12);
        expect(a32.decodeAArch32Imm(a32.encodeAArch32Imm(v)!), v);
      }
    });

    test('ArchTraits.arm', () {
      final t = ArchTraits.arm;
      expect(t.movId, A32InstId.kMov);
      expect([t.spRegId, t.fpRegId, t.linkRegId, t.pcRegId], [13, 11, 14, 15]);
      expect(t.typeIdToRegType(TypeId.float64), RegType.vec64);
      expect(Environment.arm().registerSize, 4);
    });

    test('operands', () {
      expect(a32.q3.encodingId, 6);
      expect(a32.d5[1].toString(), 'd5[1]');
      expect(a32.regList([a32.r4, a32.lr, a32.r0]).toString(), '{r0, r4, lr}');
      expect(a32.vecList(a32.d0, 2, 2).toString(), '{d0, d2}');
      expect(
          a32
              .ptrIndex(a32.r0, a32.r1,
                  subtract: true, shift: A32Shift.lsl, amount: 2)
              .toString(),
          '[r0, -r1, lsl #2]');
      expect(a32.ptrPost(a32.r0, 4).toString(), '[r0], #4');
    });
  });
}
