// The RISC-V 64 calling convention (LP64D: FuncDetail), frames (FuncFrame,
// prolog and epilog) and the read/write information of the instructions.
//
// No upstream counterpart (upstream asmjit has no RISC-V backend): the
// argument locations, variadic calls and frames are checked against clang
// (test/data/rv64_lp64d_clang.txt, tool/gen_rv64_func_goldens.dart).
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;
import 'package:asmjit/src/asmjit/core/reg_utils.dart' show Reg;
import 'package:test/test.dart';

import '../support/rv64_sim.dart';

const _env = Environment(
    arch: Arch.riscv64,
    platform: TargetPlatform.linux,
    platformABI: PlatformABI.gnu,
    objectFormat: ObjectFormat.jit);

TypeId _typeId(String name) =>
    TypeId.values.firstWhere((t) => t.name == name.trim());

/// The location of [v] as the goldens write it.
String _location(FuncValue v) {
  if (v.isStack) return 'sp+${v.stackOffset}';
  final names = v.fullRegType == RegType.vec64 ? rv.kRVFpNames : rv.kRVGpNames;
  return names[v.regId];
}

FuncDetail _detail(List<TypeId> args, TypeId ret, [int? vaIndex]) {
  final sig = FuncSignature.build(args, ret);
  if (vaIndex != null) sig.setVaIndex(vaIndex);
  final fd = FuncDetail();
  expect(fd.init(sig, _env), AsmJitError.ok);
  return fd;
}

/// The register of the ABI name [name] (`ra`, `s1`, `fs0`...).
(RegGroup, int) _reg(String name) {
  final gp = rv.kRVGpNames.indexOf(name);
  if (gp >= 0) return (RegGroup.gp, gp);
  return (RegGroup.vec, rv.kRVFpNames.indexOf(name));
}

void main() {
  final golden = File('test/data/rv64_lp64d_clang.txt')
      .readAsLinesSync()
      .where((l) => !l.startsWith('#'))
      .toList();

  group('LP64D (FuncDetail) agrees with clang', () {
    for (final line in golden) {
      if (!line.startsWith('args ') && !line.startsWith('vararg ')) continue;
      test(line, () {
        final colon = line.lastIndexOf(':');
        final open = line.indexOf('(');
        final close = line.indexOf(')');
        final typesText = line.substring(open + 1, close).trim();
        final types = typesText.isEmpty
            ? <TypeId>[]
            : typesText.split(',').map(_typeId).toList();
        final expected = line.substring(colon + 1).trim();
        int? vaIndex;
        if (line.startsWith('vararg ')) {
          vaIndex = int.parse(line.substring(7, open).trim());
        }
        final fd = _detail(types, TypeId.void_, vaIndex);
        expect(
            [for (var k = 0; k < types.length; k++) _location(fd.arg(k))]
                .join(' '),
            expected);
      });
    }
  });

  test('LP64D return values', () {
    String ret(TypeId t) {
      final fd = _detail([], t);
      return '${_location(fd.ret(0))}:${fd.ret(0).typeId.name}';
    }

    expect(ret(TypeId.int8), 'a0:int32');
    expect(ret(TypeId.uint16), 'a0:uint32');
    expect(ret(TypeId.int64), 'a0:int64');
    expect(ret(TypeId.float32), 'fa0:float32');
    expect(ret(TypeId.float64), 'fa0:float64');
    // `intptr_t` is 64-bit.
    expect(ret(TypeId.intPtr), 'a0:int64');
    final fd = _detail([TypeId.int64, TypeId.float64], TypeId.void_);
    expect(fd.argStackSize, 0);
    expect(fd.callConv.naturalStackAlignment, 16);
    expect(fd.preservedRegs(RegGroup.gp), rv.RVFuncInternal.kPreservedGp);
    expect(fd.preservedRegs(RegGroup.vec), rv.RVFuncInternal.kPreservedFp);
    expect(
        _detail(List.filled(11, TypeId.int32), TypeId.void_).argStackSize, 24);
  });

  group('Frames (prolog, epilog) agree with clang', () {
    for (var i = 0; i < golden.length; i++) {
      final line = golden[i];
      if (!line.startsWith('frame ')) continue;
      final prolog = <String>[];
      final epilog = <String>[];
      for (var k = i + 1;
          k < golden.length && !golden[k].startsWith('frame ');
          k++) {
        if (golden[k].startsWith('prolog ')) prolog.add(golden[k].substring(7));
        if (golden[k].startsWith('epilog ')) epilog.add(golden[k].substring(7));
      }
      test(line, () {
        final fp = line.contains(' fp=1 ');
        final saved = line.substring(line.indexOf('saved=') + 6).split(' ');
        final fd = _detail([TypeId.int64, TypeId.float64], TypeId.int64);
        final frame = FuncFrame();
        expect(frame.init(fd), AsmJitError.ok);
        frame.setFuncCalls();
        if (fp) frame.setPreservedFP();
        for (final name in saved) {
          final (group, id) = _reg(name);
          frame.addDirtyRegs(group, 1 << id);
        }
        expect(frame.finalize(), AsmJitError.ok);

        String emit(void Function(rv.RV64Assembler a) body) {
          final code = CodeHolder(env: _env);
          final log = StringLogger()..addFlags(FormatFlags.kNone);
          code.setLogger(log);
          body(rv.RV64Assembler(code));
          return log.content;
        }

        final p = emit((a) => a.emitProlog(frame));
        final e = emit((a) => a.emitEpilog(frame));
        List<String> lines(String s) => [
              for (final l in s.split('\n'))
                if (l.trim().isNotEmpty && !l.startsWith('.section')) l.trim()
            ];
        expect(lines(p), prolog);
        expect(lines(e), [...epilog, 'ret']);
      });
    }
  });

  group('Frames', () {
    FuncFrame frameOf({int local = 0, int align = 0, bool fp = false}) {
      final fd = _detail([TypeId.int64], TypeId.int64);
      final frame = FuncFrame()..init(fd);
      frame.setLocalStackSize(local);
      if (align != 0) frame.setLocalStackAlignment(align);
      if (fp) frame.setPreservedFP();
      frame.addDirtyRegs(RegGroup.gp, 1 << 9); // s1
      expect(frame.finalize(), AsmJitError.ok);
      return frame;
    }

    String emit(FuncFrame frame) {
      final code = CodeHolder(env: _env);
      final log = StringLogger();
      code.setLogger(log);
      final a = rv.RV64Assembler(code);
      expect(a.emitProlog(frame), AsmJitError.ok);
      a.comment('body');
      expect(a.emitEpilog(frame), AsmJitError.ok);
      return log.content.replaceAll('.section .text {#0}\n', '');
    }

    test('beyond 2047 bytes: two adjustments (li t0 + sub)', () {
      expect(
          emit(frameOf(local: 5000)),
          'addi sp, sp, -16\n'
          'sd s1, 8(sp)\n'
          'li t0, 4992\n'
          'sub sp, sp, t0\n'
          'body\n'
          'li t0, 4992\n'
          'add sp, sp, t0\n'
          'ld s1, 8(sp)\n'
          'addi sp, sp, 16\n'
          'ret\n');
    });

    test('dynamic alignment needs the frame pointer', () {
      final frame = frameOf(local: 64, align: 64, fp: true);
      expect(frame.hasDynamicAlignment(), isTrue);
      expect(frame.saOffsetFromSa, 0);
      expect(
          emit(frame),
          'addi sp, sp, -32\n'
          'sd ra, 24(sp)\n'
          'sd s0, 16(sp)\n'
          'sd s1, 8(sp)\n'
          'addi s0, sp, 32\n'
          'addi sp, sp, -120\n'
          'andi sp, sp, -64\n'
          'body\n'
          'addi sp, s0, -32\n'
          'ld ra, 24(sp)\n'
          'ld s0, 16(sp)\n'
          'ld s1, 8(sp)\n'
          'addi sp, sp, 32\n'
          'ret\n');
      final noFp = frameOf(local: 64, align: 64);
      final code = CodeHolder(env: _env);
      expect(rv.RV64Assembler(code).emitProlog(noFp), AsmJitError.invalidState);
    });
  });

  group('RVBuilder', () {
    test('prolog, arguments assignment and epilog (executed)', () {
      // int64_t f(int64_t a .. a9, double d0, uint32_t u): a8, a9 and u
      // are passed on the stack, assigned to s1, s2 and t3.
      final args = [...List.filled(10, TypeId.int64), TypeId.float64];
      final fd = _detail([...args, TypeId.uint32], TypeId.int64);
      final frame = FuncFrame()..init(fd);
      final assignment = FuncArgsAssignment(fd)
        ..assignReg(0, Reg(regType: RegType.gp64, id: 9)) // a0 -> s1
        ..assignReg(8, Reg(regType: RegType.gp64, id: 18)) // stack -> s2
        ..assignReg(9, Reg(regType: RegType.gp64, id: 10)) // stack -> a0
        ..assignReg(10, Reg(regType: RegType.vec64, id: 8)) // fa0 -> fs0
        ..assignReg(
            11, Reg(regType: RegType.gp64, id: 28)); // stack (uint32) -> t3
      expect(assignment.updateFuncFrame(frame), AsmJitError.ok);
      expect(frame.finalize(), AsmJitError.ok);

      final code = CodeHolder(env: _env);
      final b = rv.RVBuilder(code);
      expect(b.emitProlog(frame), AsmJitError.ok);
      expect(b.emitArgsAssignment(frame, assignment), AsmJitError.ok);
      b
        ..add(rv.a0, rv.a0, rv.s1) // a9 + a0
        ..add(rv.a0, rv.a0, rv.s2) // + a8
        ..add(rv.a0, rv.a0, rv.t3) // + u
        ..fcvt_l_d(rv.t0, rv.fs0, rv.RVRoundingMode.rtz)
        ..add(rv.a0, rv.a0, rv.t0); // + d0
      expect(b.emitEpilog(frame), AsmJitError.ok);
      b.finalize();

      final sim = RV64Sim();
      final entry = sim.load(code);
      sim.call(entry,
          ints: [100, 0, 0, 0, 0, 0, 0, 0],
          doubles: [7.75],
          stack: [20, 3, -1]);
      expect(sim.a0, 100 + 3 + 20 + 0xFFFFFFFF + 7);
    });
  });

  group('rvQueryRWInfo', () {
    String rw(int instId, List<Object> ops) {
      final info = InstRWInfo();
      expect(rv.rvQueryRWInfo(instId, ops, info), AsmJitError.ok);
      return [
        for (var k = 0; k < ops.length; k++)
          switch (info.operand(k).opFlags & OpRWFlags.kRW) {
                OpRWFlags.kRead => 'R',
                OpRWFlags.kWrite => 'W',
                OpRWFlags.kRW => 'X',
                _ => '-',
              } +
              (info.operand(k).hasOpFlag(OpRWFlags.kMemBaseRead) ? 'b' : '') +
              (info.operand(k).isUnique ? 'u' : '')
      ].join(' ');
    }

    test('integer, memory, branches and jumps', () {
      expect(rw(rv.RVInstId.kAdd, [rv.a0, rv.a1, rv.a2]), 'W R R');
      expect(rw(rv.RVInstId.kAddi, [rv.a0, rv.a1, 1]), 'W R -');
      expect(rw(rv.RVInstId.kLd, [rv.a0, rv.ptr(rv.a1, 8)]), 'W Rb');
      expect(rw(rv.RVInstId.kSd, [rv.a0, rv.ptr(rv.a1, 8)]), 'R Wb');
      expect(rw(rv.RVInstId.kBeq, [rv.a0, rv.a1, 0]), 'R R -');
      expect(rw(rv.RVInstId.kBeqz, [rv.a0, 0]), 'R -');
      expect(rw(rv.RVInstId.kJalr, [rv.ra, rv.ptr(rv.a1)]), 'W -b');
      expect(rw(rv.RVInstId.kJalr, [rv.a1]), 'R');
      expect(rw(rv.RVInstId.kJr, [rv.a1]), 'R');
      expect(rw(rv.RVInstId.kLi, [rv.a1, 5]), 'W -');
      expect(rw(rv.RVInstId.kLui, [rv.a1, 5]), 'W -');
      expect(rw(rv.RVInstId.kNeg, [rv.a0, rv.a1]), 'W R');
    });

    test('atomics, CSRs, FP and compressed instructions', () {
      expect(rw(rv.RVInstId.kAmoadd_w_aqrl, [rv.a0, rv.a1, rv.ptr(rv.a2)]),
          'Wu R Xb');
      expect(rw(rv.RVInstId.kLr_d, [rv.a0, rv.ptr(rv.a2)]), 'W Rb');
      expect(rw(rv.RVInstId.kSc_d, [rv.a0, rv.a1, rv.ptr(rv.a2)]), 'Wu R Wb');
      expect(rw(rv.RVInstId.kCsrrw, [rv.a0, 3, rv.a1]), 'W - R');
      expect(rw(rv.RVInstId.kCsrw, [3, rv.a1]), '- R');
      expect(rw(rv.RVInstId.kCsrr, [rv.a0, 3]), 'W -');
      expect(
          rw(rv.RVInstId.kFadd_d,
              [rv.fa0, rv.fa1, rv.fa2, rv.RVRoundingMode.rtz]),
          'W R R -');
      expect(rw(rv.RVInstId.kFmadd_s, [rv.fa0, rv.fa1, rv.fa2, rv.fa3]),
          'W R R R');
      expect(rw(rv.RVInstId.kFeq_d, [rv.a0, rv.fa1, rv.fa2]), 'W R R');
      expect(rw(rv.RVInstId.kFcvt_w_d, [rv.a0, rv.fa1]), 'W R');
      expect(rw(rv.RVInstId.kFmv_x_d, [rv.a0, rv.fa1]), 'W R');
      expect(rw(rv.RVInstId.kFsd, [rv.fa0, rv.ptr(rv.sp, 8)]), 'R Wb');
      expect(rw(rv.RVInstId.kFlw, [rv.fa0, rv.ptr(rv.sp, 8)]), 'W Rb');
      expect(rw(rv.RVInstId.kC_addi, [rv.a0, 1]), 'X -');
      expect(rw(rv.RVInstId.kC_li, [rv.a0, 1]), 'W -');
      expect(rw(rv.RVInstId.kC_add, [rv.a0, rv.a1]), 'X R');
      expect(rw(rv.RVInstId.kC_mv, [rv.a0, rv.a1]), 'W R');
      expect(rw(rv.RVInstId.kC_sub, [rv.a0, rv.a1]), 'X R');
      expect(rw(rv.RVInstId.kC_ld, [rv.a0, rv.ptr(rv.a1, 8)]), 'W Rb');
      expect(rw(rv.RVInstId.kC_sd, [rv.a0, rv.ptr(rv.a1, 8)]), 'R Wb');
      expect(rw(rv.RVInstId.kC_sdsp, [rv.a0, rv.ptr(rv.sp, 8)]), 'R Wb');
      expect(rw(rv.RVInstId.kC_beqz, [rv.a0, 0]), 'R -');
      expect(rw(rv.RVInstId.kC_jr, [rv.a0]), 'R');
      // `mv`, `fmv.d` are moves.
      final info = InstRWInfo();
      rv.rvQueryRWInfo(rv.RVInstId.kFmv_d, [rv.fa0, rv.fa1], info);
      expect(info.hasInstFlag(InstRWFlags.kMovOp), isTrue);
    });

    test('implicit writes', () {
      expect(rv.rvImplicitWriteRegs(rv.RVInstId.kJal, [Label(0)]), 1 << 1);
      expect(rv.rvImplicitWriteRegs(rv.RVInstId.kJalr, [rv.a0]), 1 << 1);
      expect(rv.rvImplicitWriteRegs(rv.RVInstId.kC_jalr, [rv.a0]), 1 << 1);
      expect(rv.rvImplicitWriteRegs(rv.RVInstId.kCall, [Label(0)]), 1 << 1);
      expect(rv.rvImplicitWriteRegs(rv.RVInstId.kTail, [Label(0)]), 1 << 6);
      expect(rv.rvImplicitWriteRegs(rv.RVInstId.kRet, []), 0);
      expect(rv.rvImplicitWriteRegs(rv.RVInstId.kJ, [Label(0)]), 0);
      expect(
          rv.rvImplicitWriteRegs(rv.RVInstId.kSd, [rv.a0, rv.ptr(rv.a1)]), 0);
      expect(rv.rvImplicitWriteRegs(rv.RVInstId.kBeq, [rv.a0, rv.a1, 0]), 0);
    });

    test('validation of the compiler (virtual registers, legalization)', () {
      const virt = rv.RVGp(Globals.kMinVirtId);
      int validate(int instId, List<Object> ops) => rv
          .rvValidate(instId, ops,
              validationFlags: ValidationFlags.kEnableVirtRegs)
          .index;
      expect(validate(rv.RVInstId.kAddi, [virt, virt, 5000]),
          AsmJitError.ok.index);
      expect(validate(rv.RVInstId.kLd, [virt, rv.ptr(virt, 5000)]),
          AsmJitError.ok.index);
      expect(validate(rv.RVInstId.kLa, [virt, rv.RVMem.regHome(virt)]),
          AsmJitError.ok.index);
      // Not legalized: the shift amount, compressed instructions.
      expect(validate(rv.RVInstId.kSlli, [virt, virt, 64]),
          isNot(AsmJitError.ok.index));
      expect(validate(rv.RVInstId.kC_addi, [virt, 100]),
          isNot(AsmJitError.ok.index));
      // Without virtual registers nothing is legalized.
      expect(rv.rvValidate(rv.RVInstId.kAddi, [rv.a0, rv.a0, 5000]),
          AsmJitError.invalidImmediate);
    });
  });
}
