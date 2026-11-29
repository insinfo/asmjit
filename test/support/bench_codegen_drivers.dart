// The drivers of upstream asmjit-testing/bench/asmjit_bench_codegen_x86.cpp,
// asmjit_bench_codegen_a64.cpp and generate_sse_alpha_blend() of
// asmjit-testing/tests/asmjit_test_misc.h, ported by hand: they pick the
// registers by emitter (virtual registers and a function for the Compiler,
// fixed registers and optionally a prolog/epilog for the Assembler and the
// Builder) and run the instruction sequences of bench_codegen_*.g.dart.
// Used by test/asmjit/asmjit_bench_codegen_test.dart and
// benchmark/asmjit/codegen_bench.dart.
import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/asmjit/core/reg_utils.dart' show Reg;

import 'bench_codegen_a64.g.dart' as a64;
import 'bench_codegen_x86.g.dart';

export 'bench_codegen_x86.g.dart' show InstForm;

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
