// The A32 Builder and Compiler: calling conventions (AAPCS, AAPCS-VFP),
// FuncFrame, prolog/epilog, arguments assignment, read/write information
// and register allocation.
//
// Upstream has no AArch32 backend, so there are no upstream logs; instead:
// - the FuncDetail locations of the arguments and return values are
//   compared with the ones of clang (test/data/a32_aapcs_clang.txt,
//   tool/gen_a32_aapcs_goldens.dart);
// - the code of the compiler cases (test/support/a32_compiler_cases.dart,
//   most adapted from upstream's AArch64 compiler tests) is compared, on
//   every host, with test/data/a32_compiler_cases.txt, whose bytes are the
//   ones llvm-mc assembles from the same text
//   (tool/gen_a32_compiler_goldens.dart);
// - the cases are executed on 32-bit ARM Linux hosts (the CI's QEMU
//   linux-arm32 job), calling back into Dart through FFI pointers.
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/a32.dart' as a32;
import 'package:asmjit/src/asmjit/core/reg_utils.dart' show Reg;
import 'package:test/test.dart';

import '../support/a32_aapcs.dart';
import '../support/a32_compiler_cases.dart';
import '../support/host.dart';
import '../support/upstream_compiler_cases.dart';

/// Builds [c] for [a32CaseEnvironment] and returns its log (with machine
/// code) and its bytes as hexadecimal.
(String, String) _compileCase(A32CompilerCase c) {
  final code = CodeHolder(env: a32CaseEnvironment);
  final logger = StringLogger()..addFlags(FormatFlags.kMachineCode);
  code.setLogger(logger);
  final cc = A32Compiler(env: code.env, labelManager: code.labelManager)
    ..diagnosticOptions = DiagnosticOptions.kValidateAssembler |
        DiagnosticOptions.kValidateIntermediate;
  c.compile(cc, DummyCaseFunctions(base: 0x10000000));
  cc.finalize();
  cc.serializeToAssembler(A32Assembler(code));
  code.flatten();
  code.resolveCrossSectionFixups();
  final hex = code.text.buffer.bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return (logger.content, hex);
}

/// The recorded cases of test/data/a32_compiler_cases.txt: name to (log,
/// bytes).
Map<String, (String, String)> _goldens() {
  final out = <String, (String, String)>{};
  String? name;
  final log = StringBuffer();
  for (final line
      in File('test/data/a32_compiler_cases.txt').readAsLinesSync()) {
    if (line.startsWith('### ')) {
      name = line.substring(4);
      log.clear();
    } else if (line.startsWith('bytes ')) {
      out[name!] = (log.toString(), line.substring(6));
    } else if (name != null) {
      log.writeln(line);
    }
  }
  return out;
}

/// The text the emit helper emits for the arguments of the function
/// [types] assigned to [dsts] (an [A32Assembler] at the function entry,
/// with the prolog and epilog).
String _argsAssignment(List<TypeId> types, List<BaseReg> dsts,
    {bool preserveFp = false}) {
  const env = Environment(arch: Arch.arm);
  final code = CodeHolder(env: env);
  final logger = StringLogger();
  code.setLogger(logger);
  final a = A32Assembler(code);
  final fd = FuncDetail();
  expect(
      fd.init(FuncSignature.build(types, TypeId.void_), env), AsmJitError.ok);
  final frame = FuncFrame();
  expect(frame.init(fd), AsmJitError.ok);
  if (preserveFp) frame.setPreservedFP();
  final args = FuncArgsAssignment(fd);
  for (final (i, r) in dsts.indexed) {
    args.assignReg(i, Reg(regType: r.type, id: r.id));
  }
  expect(args.updateFuncFrame(frame), AsmJitError.ok);
  expect(frame.finalize(), AsmJitError.ok);
  final helper = A32EmitHelper(a, env);
  expect(helper.emitProlog(frame), AsmJitError.ok);
  expect(helper.emitArgsAssignment(frame, args), AsmJitError.ok);
  expect(helper.emitEpilog(frame), AsmJitError.ok);
  return logger.content.trim();
}

/// The read/write flags of the register operands of [instId] with [ops]:
/// `R`, `W`, `X` (read and write) or `-`.
String _rw(int instId, List<Object> ops) {
  final info = InstRWInfo();
  expect(InstAPI.queryRWInfo(Arch.arm, instId, ops, info), AsmJitError.ok);
  final sb = StringBuffer();
  for (var i = 0; i < ops.length; i++) {
    final op = info.operand(i);
    sb.write(switch (op.opFlags & OpRWFlags.kRW) {
      OpRWFlags.kRead => 'R',
      OpRWFlags.kWrite => 'W',
      OpRWFlags.kRW => 'X',
      _ => '-',
    });
    if (op.hasOpFlag(OpRWFlags.kMemBaseWrite)) sb.write('!');
  }
  if (info.hasInstFlag(InstRWFlags.kMovOp)) sb.write(' mov');
  return sb.toString();
}

void main() {
  group('AAPCS', () {
    // Each line: `<abi> <signature> = <locations>`.
    final lines = File('test/data/a32_aapcs_clang.txt')
        .readAsLinesSync()
        .where((l) => !l.startsWith('#'))
        .toList();

    test('the clang data covers every signature', () {
      expect(lines.length, a32AapcsSignatures.length * 2);
    });

    for (final line in lines) {
      final hard = line.startsWith('hard ');
      final rest = line.substring(5);
      final i = rest.indexOf(' = ');
      final signature = rest.substring(0, i);
      test('${hard ? 'hard-float' : 'soft-float'} $signature', () {
        expect(a32AapcsLocations(signature, hard), rest.substring(i + 3));
      });
    }

    test('CallConv', () {
      final fd = FuncDetail();
      expect(
          fd.init(FuncSignature.build([TypeId.int32], TypeId.int32),
              a32AapcsEnvironment(true)),
          AsmJitError.ok);
      final cc = fd.callConv;
      expect(cc.id, CallConvId.hardFloat);
      expect(cc.naturalStackAlignment, 8);
      expect(cc.preservedRegs(RegGroup.gp), 0x6FF0); // r4-r11, sp, lr
      expect(cc.preservedRegs(RegGroup.vec), 0xFF00); // d8-d15
      expect(fd.callConv.passedRegs(RegGroup.gp), 0xF);
      expect(fd.callConv.passedRegs(RegGroup.vec), 0xFF);

      final soft = FuncDetail();
      expect(
          soft.init(FuncSignature.build([TypeId.float64], TypeId.float64),
              a32AapcsEnvironment(false)),
          AsmJitError.ok);
      expect(soft.callConv.id, CallConvId.softFloat);
      expect(soft.callConv.passedRegs(RegGroup.vec), 0);
      expect(soft.args[0].count(), 2);

      // Variadic functions use the base standard (AAPCS-VFP 6.4.1).
      final va = FuncDetail();
      expect(
          va.init(
              FuncSignature.build(
                  [TypeId.int32, TypeId.float64], TypeId.float64)
                ..setVaIndex(1),
              a32AapcsEnvironment(true)),
          AsmJitError.ok);
      expect(va.arg(1, 0).isReg, isTrue);
      expect(va.arg(1, 0).fullRegType, RegType.gp32);
      expect([va.arg(1, 0).regId, va.arg(1, 1).regId], [2, 3]);
      expect(va.ret(0).fullRegType, RegType.gp32);
    });
  });

  group('FuncFrame', () {
    test('prolog and epilog', () {
      const env = Environment(arch: Arch.arm);
      final fd = FuncDetail()
        ..init(FuncSignature.build(List.filled(6, TypeId.int32), TypeId.int32),
            env);
      final frame = FuncFrame()..init(fd);
      frame
        ..setPreservedFP()
        ..addDirtyRegs(RegGroup.gp, 0x30) // r4, r5
        ..addDirtyRegs(RegGroup.vec, 0x500) // d8, d10
        ..setLocalStackSize(20)
        ..setFuncCalls();
      expect(frame.finalize(), AsmJitError.ok);
      // push {r4, r5, fp, lr}: 16, vpush {d8}, {d10}: 16.
      expect(frame.pushPopSaveSize, 32);
      expect(frame.localStackOffset, 0);
      expect(frame.stackAdjustment, 24);
      // The stack arguments from SP and from FP (the saved LR).
      expect(frame.saOffsetFromSp, 56);
      expect(frame.saOffsetFromSa, 4);

      final code = CodeHolder(env: env);
      final logger = StringLogger();
      code.setLogger(logger);
      final helper = A32EmitHelper(A32Assembler(code), env);
      expect(helper.emitProlog(frame), AsmJitError.ok);
      expect(helper.emitEpilog(frame), AsmJitError.ok);
      expect(logger.content.trim().split('\n'), [
        'push {r4, r5, r11, lr}',
        'add r11, sp, #12',
        'vpush {d8}',
        'vpush {d10}',
        'sub sp, sp, #24',
        'add sp, sp, #24',
        'vpop {d10}',
        'vpop {d8}',
        'pop {r4, r5, r11, pc}',
      ]);
    });

    test('a stack adjustment that is not a modified immediate', () {
      const env = Environment(arch: Arch.arm);
      final fd = FuncDetail()..init(FuncSignature.build([]), env);
      final frame = FuncFrame()..init(fd);
      frame.setLocalStackSize(0x1234);
      expect(frame.finalize(), AsmJitError.ok);
      final code = CodeHolder(env: env);
      final logger = StringLogger();
      code.setLogger(logger);
      final helper = A32EmitHelper(A32Assembler(code), env);
      expect(helper.emitProlog(frame), AsmJitError.ok);
      expect(helper.emitEpilog(frame), AsmJitError.ok);
      expect(logger.content.trim().split('\n'), [
        'movw r12, #4664',
        'sub sp, sp, r12',
        'movw r12, #4664',
        'add sp, sp, r12',
        'bx lr',
      ]);
    });
  });

  group('Arguments assignment', () {
    test('GP registers', () {
      expect(_argsAssignment([TypeId.int32, TypeId.int32], [a32.r1, a32.r0]),
          'mov r2, r0\nmov r0, r1\nmov r1, r2\nbx lr');
    });

    test('a cycle of S registers (s0 and s1 swapped)', () {
      expect(
          _argsAssignment([TypeId.float32, TypeId.float32], [a32.s1, a32.s0]),
          'vmov r12, s0\nvmov.f32 s0, s1\nvmov s1, r12\nbx lr');
    });

    test('a cycle of D registers (d0 and d1 swapped)', () {
      expect(
          _argsAssignment([TypeId.float64, TypeId.float64], [a32.d1, a32.d0])
              .split('\n'),
          [
            'vmov r12, s2',
            'vmov.f32 s2, s0',
            'vmov s0, r12',
            'vmov r12, s3',
            'vmov.f32 s3, s1',
            'vmov s1, r12',
            'bx lr',
          ]);
    });

    test('S and D registers that overlap', () {
      // a: s0 -> s3, b: d1 (s2:s3) -> d0 (s0:s1), c: s1 (back-filled) -> s2.
      expect(
          _argsAssignment([TypeId.float32, TypeId.float64, TypeId.float32],
              [a32.s3, a32.d0, a32.s2]).split('\n'),
          [
            'vmov r12, s2',
            'vmov.f32 s2, s1',
            'vmov.f32 s1, s3',
            'vmov.f32 s3, s0',
            'vmov s0, r12',
            'bx lr',
          ]);
    });

    test('VFP to callee-saved and stack arguments', () {
      final types = [
        ...List.filled(8, TypeId.float64),
        TypeId.float64,
        TypeId.int32,
        TypeId.int32,
      ];
      expect(
          _argsAssignment(types, [
            ...[for (var i = 0; i < 8; i++) a32.d(i)],
            a32.d9,
            a32.r1,
            a32.r0,
          ]).split('\n'),
          [
            'vpush {d9}',
            'vldr d9, [sp, #8]',
            'mov r2, r0',
            'mov r0, r1',
            'mov r1, r2',
            'vpop {d9}',
            'bx lr',
          ]);
    });
  });

  group('InstAPI', () {
    int id(int instId, {A32Cond cond = A32Cond.al, A32DataType? dt}) =>
        A32Inst.compose(instId, cond: cond, dt: dt ?? A32DataType.none);

    test('query_rw_info()', () {
      expect(_rw(A32InstId.kAdd, [a32.r0, a32.r1, a32.r2]), 'WRR');
      expect(_rw(id(A32InstId.kAdd, cond: A32Cond.eq), [a32.r0, a32.r1, 1]),
          'XR-');
      expect(_rw(A32InstId.kMov, [a32.r0, a32.r1]), 'WR mov');
      expect(_rw(id(A32InstId.kVmov, dt: A32DataType.f64), [a32.d0, a32.d1]),
          'WR mov');
      expect(_rw(A32InstId.kMovt, [a32.r0, 1]), 'X-');
      expect(_rw(A32InstId.kCmp, [a32.r0, a32.r1]), 'RR');
      expect(_rw(A32InstId.kStr, [a32.r0, a32.ptr(a32.r1, 4)]), 'RR');
      expect(_rw(A32InstId.kLdr, [a32.r0, a32.ptrPre(a32.r1, 4)]), 'WR!');
      expect(_rw(A32InstId.kLdr, [a32.r0, a32.ptrPost(a32.r1, 4)]), 'WR!');
      expect(_rw(A32InstId.kUmull, [a32.r0, a32.r1, a32.r2, a32.r3]), 'WWRR');
      expect(_rw(A32InstId.kUmlal, [a32.r0, a32.r1, a32.r2, a32.r3]), 'XXRR');
      expect(
          _rw(id(A32InstId.kVmla, dt: A32DataType.f64),
              [a32.d0, a32.d1, a32.d2]),
          'XRR');
      expect(_rw(A32InstId.kVmov, [a32.r0, a32.r1, a32.d2]), 'WWR');
      expect(_rw(id(A32InstId.kVmov, dt: A32DataType.s32), [a32.d0[1], a32.r1]),
          'XR');
      expect(_rw(A32InstId.kStrex, [a32.r0, a32.r1, a32.ptr(a32.r2)]), 'WRR');
      expect(_rw(A32InstId.kAdd, [a32.r0, a32.r1, a32.r2, a32.lsl(0)]), 'WRR-');
      expect(
          _rw(A32InstId.kAdd,
              [a32.r0, a32.r1, a32.r2, A32ShiftOp.reg(A32Shift.lsl, a32.r3)]),
          'WRRR');
    });

    test('validate() with virtual registers', () {
      final v0 = A32Gp(Globals.kMinVirtId);
      final v1 = A32Gp(Globals.kMinVirtId + 1);
      final s = A32Vec.s(Globals.kMinVirtId + 2);
      final d = A32Vec.d(Globals.kMinVirtId + 3);
      AsmJitError validate(int instId, List<Object> ops) =>
          InstAPI.validate(Arch.arm, instId, ops,
              validationFlags: ValidationFlags.kEnableVirtRegs);

      expect(validate(A32InstId.kAdd, [v0, v1, a32.r0]), AsmJitError.ok);
      expect(validate(A32InstId.kLdr, [v0, a32.ptr(v1, 8)]), AsmJitError.ok);
      expect(validate(A32InstId.kVmov, [v0, s]), AsmJitError.ok);
      expect(validate(A32InstId.kVmov, [d, v0, v1]), AsmJitError.ok);
      expect(validate(A32InstId.kAdd, [v0, v1, 0x101]),
          AsmJitError.invalidImmediate);
    });
  });

  group('Builder', () {
    test('records and serializes', () {
      final code = CodeHolder(env: const Environment(arch: Arch.arm));
      final b = A32Builder(code);
      final l = b.newLabel();
      b
        ..mov(a32.r0, 0)
        ..bind(l)
        ..add(a32.r0, a32.r0, 1)
        ..cmp(a32.r0, 10)
        ..b(A32Cond.ne, l)
        ..bx(a32.lr);
      b.finalize();
      code.flatten();
      final bytes = code.text.buffer.bytes;
      expect(bytes.length, 20);
      // `bne` back to the label (offset -8 from the branch, PC + 8).
      expect(bytes.sublist(12, 16), [0xFC, 0xFF, 0xFF, 0x1A]);
    });
  });

  group('A32 compiler cases', () {
    final goldens = _goldens();

    test('every case is recorded', () {
      expect(goldens.keys.toList(), [for (final c in a32CompilerCases) c.name]);
    });

    for (final c in a32CompilerCases) {
      test(c.name, () {
        final (log, hex) = _compileCase(c);
        final (goldenLog, goldenHex) = goldens[c.name]!;
        expect(log.split('\n'), goldenLog.split('\n'));
        expect(hex, goldenHex);
      });
    }
  });

  group('A32 compiler cases (JIT execution)', () {
    late JitRuntime rt;
    late Map<String, int> callees;

    setUpAll(() => callees = a32CaseCallees());
    setUp(() => rt = JitRuntime());
    tearDown(() => rt.dispose());

    for (final c in a32CompilerCases) {
      test(c.name, () {
        final code = CodeHolder(env: rt.environment);
        final cc = A32Compiler(env: code.env, labelManager: code.labelManager)
          ..diagnosticOptions = DiagnosticOptions.kValidateAssembler |
              DiagnosticOptions.kValidateIntermediate;
        c.compile(cc, CaseFunctionMap(callees));
        cc.finalize();
        cc.serializeToAssembler(A32Assembler(code));
        final fn = rt.add(code).pointer;
        expect(c.run(fn), c.expected);
      });
    }
  }, skip: skipUnlessArm32Host);
}
