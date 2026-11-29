// Port of upstream asmjit-testing/tests/asmjit_test_emitters.cpp: the same
// function (dst[i] = a[i] + b[i] for 4 ints) generated through the
// Assembler and the Builder by one function written against the typed
// instruction API (`x86::Emitter` / `a64::Emitter` upstream,
// X86EmitterImplicit / A64EmitterExplicit here), with a prolog, an argument
// assignment and an epilog, and through the Compiler; each one is run by
// the JIT and must return {5, 8, 4, 9}.
//
// The execution parts need an x86-64 or AArch64 host; on any host the
// Assembler and the Builder must produce the same bytes.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart' hide calloc;
import 'package:asmjit/src/asmjit/core/reg_utils.dart' show Reg;
import 'package:ffi/ffi.dart';
import 'package:test/test.dart';

import '../support/host.dart';

typedef _SumIntsNative = Void Function(
    Pointer<Int32> dst, Pointer<Int32> a, Pointer<Int32> b);
typedef _SumIntsDart = void Function(
    Pointer<Int32> dst, Pointer<Int32> a, Pointer<Int32> b);

/// `FuncSignature::build<void, int*, const int*, const int*>()`.
final _signature = FuncSignature.build(
    [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.void_);

void _check(AsmJitError err) {
  if (err != AsmJitError.ok) throw AsmJitException(err, err.name);
}

/// The frame of `generate_func_with_emitter()`: [dirtyRegs] saved and the
/// arguments assigned to [args] (`assign_all()`, `update_func_frame()`).
(FuncFrame, FuncArgsAssignment) _frame(
    Environment env, List<BaseReg> dirtyRegs, List<BaseReg> args) {
  final func = FuncDetail();
  _check(func.init(_signature, env));
  final frame = FuncFrame();
  _check(frame.init(func));
  for (final r in dirtyRegs) {
    frame.addDirtyRegs(r.group, 1 << r.id);
  }
  final assignment = FuncArgsAssignment(func);
  for (var i = 0; i < args.length; i++) {
    assignment.assignReg(i, Reg(regType: args[i].type, id: args[i].id));
  }
  _check(assignment.updateFuncFrame(frame));
  _check(frame.finalize());
  return (frame, assignment);
}

// x86 backend ----------------------------------------------------------------

/// `generate_func_with_emitter(x86::Emitter*)`: works with the Assembler and
/// the Builder.
void generateX86FuncWithEmitter<T extends X86EmitterImplicit<T>>(T emitter) {
  // Decide which registers will be mapped to function arguments.
  final dst = emitter.zax();
  final srcA = emitter.zcx();
  final srcB = emitter.zdx();

  // Decide which vector registers to use.
  const vec0 = xmm0;
  const vec1 = xmm1;

  final (frame, args) =
      _frame(emitter.environment, [vec0, vec1], [dst, srcA, srcB]);

  // Emit prolog and allocate arguments to registers.
  emitter.emitProlog(frame);
  emitter.emitArgsAssignment(frame, args);

  emitter.movdqu(vec0, ptr(srcA)); // Load 4 ints from [srcA] to XMM0.
  emitter.movdqu(vec1, ptr(srcB)); // Load 4 ints from [srcB] to XMM1.

  emitter.paddd(vec0, vec1); // Add 4 ints in XMM1 to XMM0.
  emitter.movdqu(ptr(dst), vec0); // Store the result to [dst].

  // Emit epilog and return.
  emitter.emitEpilog(frame);
}

/// `generate_func_with_compiler(x86::Compiler*)`.
void generateX86FuncWithCompiler(X86Compiler cc) {
  final dst = cc.newGpPtr('dst');
  final srcA = cc.newGpPtr('src_a');
  final srcB = cc.newGpPtr('src_b');
  final vec0 = cc.newXmm('vec0');
  final vec1 = cc.newXmm('vec1');

  final funcNode = cc.addFunc(_signature);
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, srcA);
  funcNode.setArg(2, 0, srcB);

  cc.movdqu(vec0, ptr(srcA));
  cc.movdqu(vec1, ptr(srcB));
  cc.paddd(vec0, vec1);
  cc.movdqu(ptr(dst), vec0);
  cc.endFunc();
}

// AArch64 backend ------------------------------------------------------------

/// `generate_func_with_emitter(a64::Emitter*)`: works with the Assembler
/// and the Builder.
void generateA64FuncWithEmitter<T extends A64EmitterExplicit<T>>(T emitter) {
  const dst = x0;
  const srcA = x1;
  const srcB = x2;

  const vec0 = v0;
  const vec1 = v1;
  const vec2 = v2;

  final (frame, args) =
      _frame(emitter.environment, [vec0, vec1, vec2], [dst, srcA, srcB]);

  emitter.emitProlog(frame);
  emitter.emitArgsAssignment(frame, args);

  // Load 4 ints from [srcA] to vec0.
  emitter.ld1(vec0.b16, A64Mem.base(srcA));
  // Load 4 ints from [srcB] to vec1.
  emitter.ld1(vec1.b16, A64Mem.base(srcB));
  // Add 4 ints of vec0 and vec1 and store to vec2.
  emitter.add(vec2.s4, vec0.s4, vec1.s4);
  // Store the result (vec2) to [dst].
  emitter.st1(vec2.b16, A64Mem.base(dst));

  emitter.emitEpilog(frame);
}

/// `generate_func_with_compiler(a64::Compiler*)`.
void generateA64FuncWithCompiler(A64Compiler cc) {
  final dst = cc.newGpPtr('dst');
  final srcA = cc.newGpPtr('src_a');
  final srcB = cc.newGpPtr('src_b');
  final vec0 = cc.newVecQ('vec0');
  final vec1 = cc.newVecQ('vec1');
  final vec2 = cc.newVecQ('vec2');

  final funcNode = cc.addFunc(_signature);
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, srcA);
  funcNode.setArg(2, 0, srcB);

  cc.ld1(vec0.b16, A64Mem.base(srcA));
  cc.ld1(vec1.b16, A64Mem.base(srcB));
  cc.add(vec2.s4, vec0.s4, vec1.s4);
  cc.st1(vec2.b16, A64Mem.base(dst));
  cc.endFunc();
}

// Testing --------------------------------------------------------------------

enum EmitterType { assembler, builder, compiler }

/// `generate_func()`: the function through [type] into [code].
void generateFunc(CodeHolder code, EmitterType type) {
  final isA64 = code.env.arch == Arch.aarch64;
  switch (type) {
    case EmitterType.assembler:
      if (isA64) {
        generateA64FuncWithEmitter(A64Assembler(code));
      } else {
        generateX86FuncWithEmitter(X86Assembler(code));
      }
    case EmitterType.builder:
      if (isA64) {
        final cb = A64Builder(code);
        generateA64FuncWithEmitter(cb);
        cb.finalize();
      } else {
        final cb = X86Builder(code);
        generateX86FuncWithEmitter(cb);
        cb.finalize();
      }
    case EmitterType.compiler:
      if (isA64) {
        final cc = A64Compiler(env: code.env, labelManager: code.labelManager);
        generateA64FuncWithCompiler(cc);
        cc.finalize();
        cc.serializeToAssembler(A64Assembler(code));
      } else {
        final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
        generateX86FuncWithCompiler(cc);
        cc.finalize();
        cc.serializeToAssembler(X86Assembler(code));
      }
  }
}

/// `test_func()`: runs the function and checks the result.
List<int> testFunc(JitRuntime rt, EmitterType type) {
  final code = CodeHolder(env: rt.environment);
  generateFunc(code, type);
  final fn = rt.add(code);
  final inA = calloc<Int32>(4), inB = calloc<Int32>(4), out = calloc<Int32>(4);
  try {
    const a = [4, 3, 2, 1], b = [1, 5, 2, 8];
    for (var i = 0; i < 4; i++) {
      inA[i] = a[i];
      inB[i] = b[i];
    }
    fn.pointer
        .cast<NativeFunction<_SumIntsNative>>()
        .asFunction<_SumIntsDart>()(out, inA, inB);
    return [for (var i = 0; i < 4; i++) out[i]];
  } finally {
    calloc
      ..free(inA)
      ..free(inB)
      ..free(out);
    fn.dispose();
  }
}

Uint8List _bytes(Environment env, EmitterType type) {
  final code = CodeHolder(env: env);
  generateFunc(code, type);
  code.resolveLabelFixups();
  final bytes = Uint8List(code.codeSize);
  code.copyFlattenedData(bytes);
  return bytes;
}

void main() {
  group('asmjit_test_emitters', () {
    for (final type in EmitterType.values) {
      test('x86 ${type.name}', () {
        final rt = JitRuntime();
        try {
          expect(testFunc(rt, type), [5, 8, 4, 9]);
        } finally {
          rt.dispose();
        }
      }, skip: skipUnlessX64Host);

      test('a64 ${type.name}', () {
        final rt = JitRuntime();
        try {
          expect(testFunc(rt, type), [5, 8, 4, 9]);
        } finally {
          rt.dispose();
        }
      }, skip: skipUnlessA64Host);
    }

    // The Assembler and the Builder emit the same function on any host.
    for (final env in [
      Environment.x64SysV(),
      Environment.x64Windows(),
      Environment.x86(),
      const Environment(arch: Arch.aarch64),
    ]) {
      test(
          '${env.arch.name} ${env.callingConvention.name}: Builder bytes '
          'are the Assembler bytes', () {
        final asm = _bytes(env, EmitterType.assembler);
        expect(asm, isNotEmpty);
        expect(_bytes(env, EmitterType.builder), asm);
      });
    }
  });
}
