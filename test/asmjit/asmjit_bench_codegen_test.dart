// Port of the code generators of upstream asmjit-testing/bench/
// asmjit_bench_codegen_x86.cpp and asmjit_bench_codegen_a64.cpp (and
// generate_sse_alpha_blend() of asmjit-testing/tests/asmjit_test_misc.h):
// essentially every instruction emitted through the typed instruction API
// of the Assembler, the Builder (finalized to an assembler) and the
// Compiler. The instruction sequences are translated from the C++ by
// tool/convert_bench_codegen.dart (test/support/bench_codegen_*.g.dart);
// the drivers below, which pick the registers by emitter, are ported by
// hand.
//
// The machine code must match upstream byte for byte
// (test/data/asmjit_bench_codegen.txt, written by tool/upstream_codegen):
// the Assembler and the Builder must produce the Assembler bytes of
// upstream, the Compiler the Compiler bytes. What does not match yet is
// listed in test/data/asmjit_bench_codegen.unsupported, a ratchet (a listed
// case that starts matching fails until it is removed); rewrite it with
// `UPDATE_GOLDENS=1 dart test test/asmjit/asmjit_bench_codegen_test.dart`
// (`GOLDENS_REPORT=<file>` writes why each case fails).
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/asmjit/core/reg_utils.dart' show Reg;
import 'package:test/test.dart';

import '../support/asm_goldens.dart' show GoldenUnsupported;
import '../support/bench_codegen_a64.g.dart' as a64;
import '../support/bench_codegen_x86.g.dart';

// =============================================================================
// Function frames (FuncDetail, FuncFrame, FuncArgsAssignment)
// =============================================================================

void _check(AsmJitError err) {
  if (err != AsmJitError.ok) throw AsmJitException(err, 'frame: ${err.name}');
}

/// `FuncDetail::init(signature)`, `FuncFrame::init()`, `add_dirty_regs()`,
/// optionally `FuncArgsAssignment::assign_all(args)` and
/// `update_func_frame()`, and `FuncFrame::finalize()`, as the drivers of
/// upstream do.
(FuncFrame, FuncArgsAssignment?) _frame(
    Environment env, FuncSignature signature, List<BaseReg> dirtyRegs,
    [List<BaseReg>? args]) {
  final func = FuncDetail();
  _check(func.init(signature, env));
  final frame = FuncFrame();
  _check(frame.init(func));
  for (final r in dirtyRegs) {
    frame.addDirtyRegs(r.group, 1 << r.id);
  }
  FuncArgsAssignment? assignment;
  if (args != null) {
    assignment = FuncArgsAssignment(func);
    for (var i = 0; i < args.length; i++) {
      assignment.assignReg(i, Reg(regType: args[i].type, id: args[i].id));
    }
    _check(assignment.updateFuncFrame(frame));
  }
  _check(frame.finalize());
  return (frame, assignment);
}

/// `FuncSignature::build<void, void*, const void*, size_t>()`.
final _ptrPtrSizeSig = FuncSignature.build(
    [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.void_);

// =============================================================================
// x86 drivers (asmjit_bench_codegen_x86.cpp)
// =============================================================================

/// `generate_empty_function()`.
void generateEmptyFunction(Object emitter, bool emitPrologEpilog) {
  if (emitter is X86Compiler) {
    final cc = emitter;
    final rv = cc.newGp32('rv');
    cc.addFunc(FuncSignature.build([], TypeId.uint32));
    cc.mov(rv, 0);
    cc.ret(rv);
    cc.endFunc();
    return;
  }
  // The Builder and the Assembler.
  void gen<T extends X86EmitterImplicit<T>>(T cc) {
    const rv = eax;
    if (emitPrologEpilog) {
      final (frame, _) =
          _frame(cc.environment, FuncSignature.build([], TypeId.uint32), [rv]);
      cc.emitProlog(frame);
      cc.mov(rv, 0);
      cc.emitEpilog(frame);
    } else {
      cc.mov(rv, 0);
      cc.ret();
    }
  }

  if (emitter is X86Builder) return gen(emitter);
  if (emitter is X86Assembler) return gen(emitter);
}

/// `generate_n_ops_sequence()`.
void generateNOpsSequence(Object emitter, int ops, bool emitPrologEpilog) {
  final signature = FuncSignature.build(
      [TypeId.uint32, TypeId.uint32, TypeId.uint32, TypeId.uint32],
      TypeId.uint32);
  if (emitter is X86Compiler) {
    final cc = emitter;
    final ra = cc.newGp32('ra');
    final rb = cc.newGp32('rb');
    final rc = cc.newGp32('rc');
    final rd = cc.newGp32('rd');
    final f = cc.addFunc(signature);
    f.setArg(0, 0, ra);
    f.setArg(1, 0, rb);
    f.setArg(2, 0, rc);
    f.setArg(3, 0, rd);
    for (var i = 0; i < ops; i += 4) {
      cc.add(ra, rb);
      cc.imul(ra, rc);
      cc.sub(ra, rd);
      cc.imul(ra, rc);
    }
    cc.ret(ra);
    cc.endFunc();
    return;
  }
  void gen<T extends X86EmitterImplicit<T>>(T cc) {
    const ra = eax, rb = ebx, rc = ecx, rd = edx;
    void body() {
      for (var i = 0; i < ops; i += 4) {
        cc.add(ra, rb);
        cc.imul(ra, rc);
        cc.sub(ra, rd);
        cc.imul(ra, rc);
      }
    }

    if (emitPrologEpilog) {
      final (frame, _) = _frame(cc.environment, signature, [ra, rb, rc, rd]);
      cc.emitProlog(frame);
      body();
      cc.emitEpilog(frame);
    } else {
      body();
      cc.ret();
    }
  }

  if (emitter is X86Builder) return gen(emitter);
  if (emitter is X86Assembler) return gen(emitter);
}

/// The Builder and Assembler part of the drivers of the instruction
/// sequences: [body] between a prolog and an epilog of
/// `FuncSignature::build<void, void*, const void*, size_t>()` that saves
/// [dirtyRegs], or [body] alone.
void _withFrame<T extends X86EmitterImplicit<T>>(T cc, bool emitPrologEpilog,
    List<BaseReg> dirtyRegs, void Function() body) {
  if (emitPrologEpilog) {
    final (frame, _) = _frame(cc.environment, _ptrPtrSizeSig, dirtyRegs);
    cc.emitProlog(frame);
    body();
    cc.emitEpilog(frame);
  } else {
    body();
  }
}

/// `generate_gp_sequence()`.
void generateGpSequence(Object emitter, InstForm form, bool emitPrologEpilog) {
  if (emitter is X86Compiler) {
    final cc = emitter;
    final a = cc.newGpPtr('a');
    final b = cc.newGpPtr('b');
    final c = cc.newGpPtr('c');
    final d = cc.newGpPtr('d');
    cc.addFunc(FuncSignature.build([]));
    generateGpSequenceInternal(cc, form, a, b, c, d);
    cc.endFunc();
    return;
  }
  void gen<T extends X86EmitterImplicit<T>>(T cc) {
    final a = cc.zax(), b = cc.zbx(), c = cc.zcx(), d = cc.zdx();
    _withFrame(cc, emitPrologEpilog, [a, b, c, d],
        () => generateGpSequenceInternal(cc, form, a, b, c, d));
  }

  if (emitter is X86Builder) return gen(emitter);
  if (emitter is X86Assembler) return gen(emitter);
}

/// `generate_sse_sequence()`.
void generateSseSequence(Object emitter, InstForm form, bool emitPrologEpilog) {
  if (emitter is X86Compiler) {
    final cc = emitter;
    final gp = cc.newGpPtr('gp');
    final a = cc.newXmm('a');
    final b = cc.newXmm('b');
    final c = cc.newXmm('c');
    final d = cc.newXmm('d');
    cc.addFunc(FuncSignature.build([]));
    generateSseSequenceInternal(cc, form, gp, a, b, c, d);
    cc.endFunc();
    return;
  }
  void gen<T extends X86EmitterImplicit<T>>(T cc) {
    _withFrame(
        cc,
        emitPrologEpilog,
        [eax, xmm0, xmm1, xmm2, xmm3],
        () =>
            generateSseSequenceInternal(cc, form, eax, xmm0, xmm1, xmm2, xmm3));
  }

  if (emitter is X86Builder) return gen(emitter);
  if (emitter is X86Assembler) return gen(emitter);
}

/// `generate_avx_sequence()`.
void generateAvxSequence(Object emitter, InstForm form, bool emitPrologEpilog) {
  if (emitter is X86Compiler) {
    final cc = emitter;
    final gp = cc.newGpPtr('gp');
    final a = cc.newYmm('a');
    final b = cc.newYmm('b');
    final c = cc.newYmm('c');
    final d = cc.newYmm('d');
    cc.addFunc(FuncSignature.build([]));
    generateAvxSequenceInternal(cc, form, gp, a, b, c, d);
    cc.endFunc();
    return;
  }
  void gen<T extends X86EmitterImplicit<T>>(T cc) {
    _withFrame(
        cc,
        emitPrologEpilog,
        [eax, ymm0, ymm1, ymm2, ymm3],
        () =>
            generateAvxSequenceInternal(cc, form, eax, ymm0, ymm1, ymm2, ymm3));
  }

  if (emitter is X86Builder) return gen(emitter);
  if (emitter is X86Assembler) return gen(emitter);
}

/// `generate_avx512_sequence()`.
void generateAvx512Sequence(
    Object emitter, InstForm form, bool emitPrologEpilog) {
  if (emitter is X86Compiler) {
    final cc = emitter;
    final gp = cc.newGpPtr('gp');
    final vecA = cc.newZmm('vec_a');
    final vecB = cc.newZmm('vec_b');
    final vecC = cc.newZmm('vec_c');
    final vecD = cc.newZmm('vec_d');
    final kA = cc.newKq('kA');
    final kB = cc.newKq('kB');
    final kC = cc.newKq('kC');
    cc.addFunc(FuncSignature.build([]));
    generateAvx512SequenceInternal(
        cc, form, gp, kA, kB, kC, vecA, vecB, vecC, vecD);
    cc.endFunc();
    return;
  }
  void gen<T extends X86EmitterImplicit<T>>(T cc) {
    _withFrame(
        cc,
        emitPrologEpilog,
        [eax, k1, k2, k3, zmm0, zmm1, zmm2, zmm3],
        () => generateAvx512SequenceInternal(
            cc, form, eax, k1, k2, k3, zmm0, zmm1, zmm2, zmm3));
  }

  if (emitter is X86Builder) return gen(emitter);
  if (emitter is X86Assembler) return gen(emitter);
}

/// `generate_sse_alpha_blend()` (asmjit_test_misc.h).
void generateSseAlphaBlend(Object emitter, bool emitPrologEpilog) {
  if (emitter is X86Compiler) {
    final cc = emitter;
    final dst = cc.newGpPtr('dst');
    final src = cc.newGpPtr('src');
    final i = cc.newGpPtr('i');
    final j = cc.newGpPtr('j');
    final v = [for (var k = 0; k < 8; k++) cc.newXmm('v$k')];
    final funcNode = cc.addFunc(_ptrPtrSizeSig);
    funcNode.setArg(0, 0, dst);
    funcNode.setArg(1, 0, src);
    funcNode.setArg(2, 0, i);
    generateSseAlphaBlendInternal(
        cc, dst, src, i, j, v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]);
    cc.endFunc();
    return;
  }
  void gen<T extends X86EmitterImplicit<T>>(T cc) {
    final dst = cc.zax(), src = cc.zcx(), i = cc.zdx(), j = cc.zdi();
    void body() => generateSseAlphaBlendInternal(
        cc, dst, src, i, j, xmm0, xmm1, xmm2, xmm3, xmm4, xmm5, xmm6, xmm7);
    if (emitPrologEpilog) {
      final (frame, args) = _frame(
          cc.environment,
          _ptrPtrSizeSig,
          [dst, src, i, j, xmm0, xmm1, xmm2, xmm3, xmm4, xmm5, xmm6, xmm7],
          [dst, src, i]);
      cc.emitProlog(frame);
      cc.emitArgsAssignment(frame, args!);
      body();
      cc.emitEpilog(frame);
    } else {
      body();
    }
  }

  if (emitter is X86Builder) return gen(emitter);
  if (emitter is X86Assembler) return gen(emitter);
}

// =============================================================================
// AArch64 driver (asmjit_bench_codegen_a64.cpp)
// =============================================================================

/// `generate_gp_sequence()`.
void generateA64GpSequence(Object emitter, bool emitPrologEpilog) {
  if (emitter is A64Compiler) {
    final cc = emitter;
    final a = cc.newGpPtr('a');
    final b = cc.newGpPtr('b');
    final c = cc.newGpPtr('c');
    final d = cc.newGpPtr('d');
    cc.addFunc(FuncSignature.build([]));
    a64.generateGpSequenceInternal(cc, a, b, c, d);
    cc.endFunc();
    return;
  }
  void gen<T extends A64EmitterExplicit<T>>(T cc) {
    void body() => a64.generateGpSequenceInternal(cc, x0, x1, x2, x3);
    if (emitPrologEpilog) {
      final (frame, _) =
          _frame(cc.environment, _ptrPtrSizeSig, [x0, x1, x2, x3]);
      cc.emitProlog(frame);
      body();
      cc.emitEpilog(frame);
    } else {
      body();
    }
  }

  if (emitter is A64Builder) return gen(emitter);
  if (emitter is A64Assembler) return gen(emitter);
}

// =============================================================================
// Test
// =============================================================================

/// `Environment(arch)` of upstream (no platform: SysV for X64).
Environment _env(String arch) => switch (arch) {
      'x86' => Environment.x86(),
      'x64' => Environment.x64SysV(),
      _ => const Environment(arch: Arch.aarch64),
    };

String _hexOf(CodeHolder code) {
  code.resolveLabelFixups();
  final bytes = Uint8List(code.codeSize);
  code.copyFlattenedData(bytes);
  return bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();
}

/// The bytes [emitter] ('Assembler', 'Builder', 'Compiler', with
/// '+PrologEpilog') produces for [gen] on [arch], as upstream's bench()
/// does: a new code holder, the generator and `finalize()`.
String _run(String arch, String emitter, void Function(Object e, bool pe) gen) {
  final code = CodeHolder(env: _env(arch));
  final pe = emitter.endsWith('+PrologEpilog');
  final kind = emitter.split('+').first;
  final isA64 = arch == 'a64';
  switch (kind) {
    case 'Assembler':
      gen(isA64 ? A64Assembler(code) : X86Assembler(code), pe);
    case 'Builder':
      if (isA64) {
        final cc = A64Builder(code);
        gen(cc, pe);
        cc.finalize();
      } else {
        final cc = X86Builder(code);
        gen(cc, pe);
        cc.finalize();
      }
    case 'Compiler':
      if (isA64) {
        final cc = A64Compiler(env: code.env, labelManager: code.labelManager);
        gen(cc, true);
        cc.finalize();
        cc.serializeToAssembler(A64Assembler(code));
      } else {
        final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
        gen(cc, true);
        cc.finalize();
        cc.serializeToAssembler(X86Assembler(code));
      }
  }
  return _hexOf(code);
}

final _x86Tests = <String, void Function(Object e, bool pe)>{
  'EmptyFunction': generateEmptyFunction,
  for (final n in [4, 16, 32, 64])
    'NOpsSequence$n': (e, pe) => generateNOpsSequence(e, n, pe),
  'GpSequenceReg': (e, pe) => generateGpSequence(e, InstForm.kReg, pe),
  'GpSequenceMem': (e, pe) => generateGpSequence(e, InstForm.kMem, pe),
  'SseSequenceReg': (e, pe) => generateSseSequence(e, InstForm.kReg, pe),
  'SseSequenceMem': (e, pe) => generateSseSequence(e, InstForm.kMem, pe),
  'AvxSequenceReg': (e, pe) => generateAvxSequence(e, InstForm.kReg, pe),
  'AvxSequenceMem': (e, pe) => generateAvxSequence(e, InstForm.kMem, pe),
  'Avx512SequenceReg': (e, pe) => generateAvx512Sequence(e, InstForm.kReg, pe),
  'Avx512SequenceMem': (e, pe) => generateAvx512Sequence(e, InstForm.kMem, pe),
  'SseAlphaBlend': generateSseAlphaBlend,
};

const _emitters = [
  'Assembler',
  'Builder',
  'Assembler+PrologEpilog',
  'Builder+PrologEpilog',
  'Compiler',
];

void main() {
  const dataFile = 'test/data/asmjit_bench_codegen.txt';
  const unsupportedFile = 'test/data/asmjit_bench_codegen.unsupported';
  final expected = <String, String>{
    for (final l in File(dataFile).readAsLinesSync())
      if (!l.startsWith('#'))
        l.substring(0, l.lastIndexOf(';')): l.substring(l.lastIndexOf(';') + 1)
  };
  final unsupported = File(unsupportedFile).existsSync()
      ? {
          for (final l in File(unsupportedFile).readAsLinesSync())
            if (!l.startsWith('#') && l.isNotEmpty) l
        }
      : <String>{};

  final cases = <(String, String, String, void Function(Object, bool))>[
    for (final arch in ['x86', 'x64'])
      for (final t in _x86Tests.entries)
        for (final e in _emitters) (arch, t.key, e, t.value),
    for (final e in _emitters) ('a64', 'GpSequence', e, generateA64GpSequence),
  ];

  // Why a case does not match upstream, or null when it does. The Builder
  // must produce the bytes of upstream's Assembler (upstream checks it too).
  String? outcome((String, String, String, void Function(Object, bool)) c) {
    final (arch, name, emitter, gen) = c;
    final ref = emitter.replaceFirst('Builder', 'Assembler');
    final want = expected['$arch;$name;$ref'];
    if (want == null) return 'no upstream data';
    try {
      final got = _run(arch, emitter, gen);
      if (got == want) return null;
      var i = 0;
      while (i < got.length && i < want.length && got[i] == want[i]) {
        i++;
      }
      return 'differs at byte ${i ~/ 2} of ${want.length ~/ 2} '
          '(got ${got.length ~/ 2} bytes)';
    } on GoldenUnsupported catch (e) {
      return 'unsupported: $e';
    } catch (e) {
      return 'error: ${e.toString().split('\n').first}';
    }
  }

  String key((String, String, String, Object) c) => '${c.$1};${c.$2};${c.$3}';

  if (Platform.environment['UPDATE_GOLDENS'] == '1') {
    test('update $unsupportedFile', () {
      final failing = <String>[];
      final report = StringBuffer();
      for (final c in cases) {
        final o = outcome(c);
        if (o == null) continue;
        failing.add(key(c));
        report.writeln('${key(c)}\t$o');
      }
      File(unsupportedFile).writeAsStringSync([
            '# Upstream code generator outputs the port does not match yet',
            '# (see test/asmjit/asmjit_bench_codegen_test.dart).',
            ...failing,
          ].join('\n') +
          '\n');
      final reportPath = Platform.environment['GOLDENS_REPORT'];
      if (reportPath != null) File(reportPath).writeAsStringSync('$report');
      // ignore: avoid_print
      print('${cases.length - failing.length} of ${cases.length} match');
    });
    return;
  }

  for (final c in cases) {
    test(key(c), () {
      final listed = unsupported.contains(key(c));
      final o = outcome(c);
      if (o != null && !listed) fail(o);
      if (o == null && listed) {
        fail('${key(c)} now matches; remove it from $unsupportedFile');
      }
    });
  }
}
