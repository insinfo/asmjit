// RV64Assembler: logging, errors and validation, relocation of absolute
// targets, label fixups, the compression policy, the typed API and the
// RISC-V hooks of the core (InstAPI, Formatter, ArchTraits). The bytes of
// every instruction are checked against LLVM by rv64_goldens_test.dart.
import 'dart:math';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;
import 'package:test/test.dart';

import '../support/rv_asm.dart';

const _env = Environment(arch: Arch.riscv64);

class _Errors implements ErrorHandler {
  final errors = <(AsmJitError, String)>[];
  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) =>
      errors.add((err, message));
}

/// The flattened and relocated image of [code] at [base].
Uint8List _image(CodeHolder code, int base) {
  code.resolveLabelFixups();
  code.relocateToBase(base);
  final bytes = Uint8List(code.codeSize);
  code.copyFlattenedData(bytes);
  return bytes;
}

void main() {
  group('RV64Assembler', () {
    test('logs instructions, labels, sequences, alignment and data', () {
      final code = CodeHolder(env: _env);
      final logger = StringLogger()..addFlags(FormatFlags.kMachineCode);
      code.setLogger(logger);
      final a = rv.RV64Assembler(code);
      final l = a.newLabel();
      a.addi(rv.a0, rv.sp, -16);
      a.fmadd_d(rv.fa0, rv.fa1, rv.fa2, rv.fa3, rv.RVRoundingMode.rmm);
      a.amoswap_w_aq(rv.t0, rv.t1, rv.ptr(rv.s0));
      a.csrrs(rv.a0, rv.RVCsr.kFrm, rv.zero);
      a.fence(rv.RVFence.kIORW, rv.RVFence.kR);
      a.bnez(rv.a0, l);
      a.jal(l);
      a.jalr(rv.a1);
      a.bind(l);
      a.li(rv.a0, 0x12345678);
      a.align(AlignMode.code, 8); // already aligned: nothing logged
      a.c_addi(rv.a0, -1);
      a.align(AlignMode.code, 8);
      a.embedUInt32(0xDEADBEEF);
      expect(
          logger.content,
          'addi a0, sp, -16                            ; 130501FF\n'
          'fmadd.d fa0, fa1, fa2, fa3, rmm             ; 43C5C56A\n'
          'amoswap.w.aq t0, t1, (s0)                   ; AF22640C\n'
          'csrrs a0, frm, zero                         ; 73252000\n'
          'fence iorw, r                               ; 0F00200F\n'
          'bnez a0, L0                                 ; 63100500\n'
          'jal ra, L0                                  ; EF000000\n'
          'jalr ra, 0(a1)                              ; E7800500\n'
          'L0:\n'
          'li a0, 305419896                            ; 3755341213058567\n'
          'c.addi a0, -1                               ; 7D15\n'
          'align 8\n'
          '.word 0xDEADBEEF\n');
    });

    test('logs the compressed form emitted with kOptimizeForSize', () {
      final code = CodeHolder(env: _env);
      final logger = StringLogger();
      code.setLogger(logger);
      final a = rv.RV64Assembler(code)
        ..encodingOptions |= EncodingOptions.kOptimizeForSize;
      a.addi(rv.a0, rv.a0, 1);
      a.mv(rv.s0, rv.s1);
      a.ld(rv.a0, rv.ptr(rv.sp, 8));
      a.ld(rv.a0, rv.ptr(rv.sp, 4)); // misaligned for c.ldsp
      a.ret();
      a.beq(rv.s0, rv.zero, 0); // never compressed implicitly
      a.li(rv.a1, 5);
      expect(
          logger.content,
          'c.addi a0, 1\n'
          'c.mv s0, s1\n'
          'c.ldsp a0, 8(sp)\n'
          'ld a0, 4(sp)\n'
          'c.jr ra\n'
          'beq s0, zero, 0\n'
          'li a1, 5\n');
      expect(hexOf(code.text.buffer.bytes.sublist(code.text.buffer.length - 2)),
          '9545'); // c.li a1, 5
    });

    test('rejects invalid operands with the error of the operand', () {
      final code = CodeHolder(env: _env);
      final errors = _Errors();
      final a = rv.RV64Assembler(code)..setErrorHandler(errors);
      void bad(AsmJitError err, void Function() f) => expect(f,
          throwsA(isA<AsmJitException>().having((e) => e.code, 'code', err)));

      bad(AsmJitError.invalidImmediate, () => a.addi(rv.a0, rv.a0, 2048));
      bad(AsmJitError.invalidImmediate, () => a.slli(rv.a0, rv.a0, 64));
      bad(AsmJitError.invalidImmediate, () => a.lui(rv.a0, -1));
      bad(AsmJitError.invalidImmediate, () => a.c_addi(rv.a0, 0));
      bad(AsmJitError.invalidDisplacement,
          () => a.ld(rv.a0, rv.ptr(rv.a0, -2049)));
      bad(AsmJitError.invalidDisplacement,
          () => a.amoadd_d(rv.a0, rv.a1, rv.ptr(rv.a2, 8)));
      bad(AsmJitError.invalidPhysId, () => a.c_lw(rv.a0, rv.ptr(rv.t0)));
      bad(AsmJitError.invalidPhysId, () => a.c_lui(rv.sp, 1));
      bad(AsmJitError.invalidPhysId, () => a.c_addi4spn(rv.a0, rv.a1, 4));
      bad(AsmJitError.invalidAddress, () => a.c_ldsp(rv.a0, rv.ptr(rv.a1)));
      bad(AsmJitError.invalidInstruction,
          () => a.emit(rv.RVInstId.kAdd, [rv.a0, rv.fa0, rv.a1]));
      bad(AsmJitError.invalidInstruction, () => a.emit(-1, const []));
      bad(AsmJitError.invalidLabel, () => a.j(const Label(100)));
      bad(AsmJitError.illegalVirtReg,
          () => a.add(rv.a0, rv.a0, const rv.RVGp(Globals.kMinVirtId)));
      expect(code.text.buffer.length, 0);
      expect(errors.errors.first.$1, AsmJitError.invalidImmediate);
      expect(errors.errors.first.$2, 'InvalidImmediate: addi a0, a0, 2048');

      // Branch out of range once the label is bound.
      final l = a.newLabel();
      a.beq(rv.a0, rv.a1, l);
      a.embed(List.filled(4096, 0));
      expect(
          () => a.bind(l),
          throwsA(isA<AsmJitException>()
              .having((e) => e.code, 'code', AsmJitError.invalidDisplacement)));
    });

    test('kValidateAssembler validates before encoding', () {
      final code = CodeHolder(env: _env);
      final a = rv.RV64Assembler(code)
        ..diagnosticOptions |= DiagnosticOptions.kValidateAssembler;
      a.add(rv.a0, rv.a1, rv.a2);
      expect(() => a.andi(rv.a0, rv.a1, 4096), throwsA(isA<AsmJitException>()));
      expect(
          InstAPI.validate(
              Arch.riscv64, rv.RVInstId.kAndi, [rv.a0, rv.a1, 4096]),
          AsmJitError.invalidImmediate);
      expect(
          InstAPI.validate(Arch.riscv64, rv.RVInstId.kAndi, [rv.a0, rv.a1, -1]),
          AsmJitError.ok);
      // Virtual registers with kEnableVirtRegs.
      const v = rv.RVGp(Globals.kMinVirtId + 3);
      expect(rv.rvValidate(rv.RVInstId.kAdd, [v, v, rv.a0]),
          AsmJitError.illegalVirtReg);
      expect(
          rv.rvValidate(rv.RVInstId.kAdd, [v, v, rv.a0],
              validationFlags: ValidationFlags.kEnableVirtRegs),
          AsmJitError.ok);
    });

    test('aliases of the typed API select the forms of LLVM', () {
      final code = CodeHolder(env: _env);
      final a = rv.RV64Assembler(code);
      final l = a.newLabel();
      a.bind(l);
      a.jal(l); // jal ra, l
      a.jal(rv.zero, l);
      a.jalr(rv.t0); // jalr ra, 0(t0)
      a.jalr(rv.zero, rv.ptr(rv.t0, -4));
      a.fmv_s(rv.fa0, rv.fa1); // fsgnj.s fa0, fa1, fa1
      a.fcvt_d_w(rv.fa0, rv.a0); // rne by default (exact)
      a.fcvt_w_d(rv.a0, rv.fa0); // dyn by default
      expect(
          hexOf(code.text.buffer.bytes),
          'ef000000'
          '6ff0dfff'
          'e7800200'
          '6780c2ff'
          '5385b520'
          '530505d2'
          '537505c2');
    });

    test('call, tail and la to absolute addresses: relocations', () {
      const base = 0x10000000;
      const target = 0x10456789;
      void build(rv.RV64Assembler a) {
        a.call(target);
        a.tail(target + 2);
        a.la(rv.a5, 0x0FFFF000);
        a.j(base + 0x1000);
        a.beq(rv.a0, rv.a1, base);
        a.c_j(base + 2);
      }

      // Without the base address: relocation entries, patched by
      // relocateToBase().
      final reloc = CodeHolder(env: _env);
      build(rv.RV64Assembler(reloc));
      expect(reloc.relocations.length, 6);
      // With the base address: encoded directly.
      final direct = CodeHolder(env: _env, baseAddress: base);
      build(rv.RV64Assembler(direct));
      expect(direct.relocations, isEmpty);
      expect(_image(reloc, base), _image(direct, base));
      // auipc ra, 0x456; jalr ra, 0x789(ra).
      expect(hexOf(_image(direct, base).sublist(0, 8)), '97604500e7809078');

      // Out of the +-2GiB range.
      final far = CodeHolder(env: _env, baseAddress: 0);
      expect(() => rv.RV64Assembler(far).call(0x80000000),
          throwsA(isA<AsmJitException>()));
    });

    test('label fixups agree with the encoding of known offsets', () {
      final r = Random(7);
      // (emit to a label or address, range in bytes).
      final kinds = <String, (void Function(rv.RV64Assembler, Object), int)>{
        'beq': ((a, t) => a.bge(rv.a0, rv.t6, t), 4094),
        'jal': ((a, t) => a.jal(rv.s3, t), (1 << 20) - 2),
        'c.beqz': ((a, t) => a.c_bnez(rv.s1, t), 254),
        'c.j': ((a, t) => a.c_j(t), 2046),
        'call': ((a, t) => a.call(t), 3 << 20),
        'la': ((a, t) => a.la(rv.t4, t), 3 << 20),
      };
      for (final MapEntry(key: name, value: (emit, range)) in kinds.entries) {
        for (var i = 0; i < 6; i++) {
          final offset = i == 0 ? range & ~1 : 2 * r.nextInt(range ~/ 2) + 2;
          // Forward label: a fixup resolved by bind().
          final viaLabel = CodeHolder(env: _env);
          final a = rv.RV64Assembler(viaLabel);
          final l = a.newLabel();
          emit(a, l);
          a.embed(List.filled(offset - a.offset, 0));
          a.bind(l);
          // The same offset known when the instruction is encoded.
          final known = CodeHolder(env: _env, baseAddress: 0);
          emit(rv.RV64Assembler(known), offset);
          final size = known.text.buffer.length;
          expect(hexOf(viaLabel.text.buffer.bytes.sublist(0, size)),
              hexOf(known.text.buffer.bytes),
              reason: '$name +$offset');
        }
      }
    });

    test('sections: a label in another section, resolved by flatten()', () {
      final code = CodeHolder(env: _env);
      final a = rv.RV64Assembler(code);
      final data = code.newSection('.data', SectionFlags.none, alignment: 16);
      final l = a.newLabel();
      a.la(rv.a0, l);
      a.ld(rv.a0, rv.ptr(rv.a0));
      a.ret();
      a.section(data);
      a.bind(l);
      a.embedUInt64(42);
      final image = _image(code, 0x4000);
      // .text is 16 bytes, .data starts at 16: auipc a0, 0; addi a0, a0, 16.
      expect(hexOf(image.sublist(0, 8)), '1705000013050501');
    });

    test('align() pads code with c.nop and nop, data with zeros', () {
      final code = CodeHolder(env: _env);
      final a = rv.RV64Assembler(code);
      a.c_nop();
      a.align(AlignMode.code, 16);
      a.align(AlignMode.data, 32);
      expect(hexOf(code.text.buffer.bytes),
          '0100' '0100' '13000000' '13000000' '13000000' '${'00' * 16}');
      expect(() => a.align(AlignMode.code, 3), throwsA(isA<AsmJitException>()));
    });
  });

  group('RISC-V hooks of the core', () {
    test('ArchTraits', () {
      final t = ArchTraits.forArch(Arch.riscv64);
      expect(t.spRegId, rv.RVGp.kIdSp);
      expect(t.fpRegId, rv.RVGp.kIdFp);
      expect(t.linkRegId, rv.RVGp.kIdRa);
      expect(t.hwStackAlignment, 16);
      expect(t.hasRegType(RegType.gp64), isTrue);
      expect(t.typeIdToRegType(TypeId.float64), RegType.vec64);
    });

    test('Formatter and InstAPI dispatch', () {
      final sb = StringBuffer();
      Formatter.formatInstruction(sb, 0, null, Arch.riscv64, rv.RVInstId.kSd,
          [rv.ra, rv.ptr(rv.sp, 8)]);
      expect(sb.toString(), 'sd ra, 8(sp)');
      final r = StringBuffer();
      Formatter.formatRegister(r, 0, null, Arch.riscv64, RegType.vec64, 10);
      Formatter.formatOperand(r, 0, null, Arch.riscv64, rv.ptr(rv.a0, -4));
      expect(r.toString(), 'fa0-4(a0)');
      expect(InstAPI.stringToInstId(Arch.riscv64, 'amoadd.w.aqrl'),
          rv.RVInstId.kAmoadd_w_aqrl);
    });

    test('queryRWInfo', () {
      final info = InstRWInfo();
      expect(
          InstAPI.queryRWInfo(
              Arch.riscv64, rv.RVInstId.kAdd, [rv.a0, rv.a1, rv.a2], info),
          AsmJitError.ok);
      expect(info.operand(0).isWriteOnly, isTrue);
      expect(info.operand(1).isReadOnly, isTrue);
      rv.rvQueryRWInfo(rv.RVInstId.kSd, [rv.a0, rv.ptr(rv.sp, 8)], info);
      expect(info.operand(0).isReadOnly, isTrue);
      expect(info.operand(1).hasOpFlag(OpRWFlags.kMemBaseRead), isTrue);
      rv.rvQueryRWInfo(rv.RVInstId.kC_addi, [rv.a0, 1], info);
      expect(info.operand(0).isReadWrite, isTrue);
      rv.rvQueryRWInfo(rv.RVInstId.kBeq, [rv.a0, rv.a1, 0], info);
      expect(info.operand(0).isReadOnly, isTrue);
    });

    test('the parser of the goldens reads what the formatter prints', () {
      final (id, ops) = parseRVInst('fsd fs11, -2048(t6)');
      expect(id, rv.RVInstId.kFsd);
      expect(ops, [rv.fs11, rv.ptr(rv.t6, -2048)]);
    });
  });
}
