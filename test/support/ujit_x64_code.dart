// Builds UniCompiler code for x86-64 with forced CPU features and returns the
// machine code without executing it, so the AVX-512 lowerings and the
// register allocation with 32 vector registers can be checked on any host
// (no local machine has AVX-512).
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';

/// The CPU features with which the UniCompiler enables its AVX-512 paths
/// (`AVXExt::kAVX512`): AVX2 plus AVX-512 F, CD, BW, DQ and VL.
const CpuFeatures kUjitAvx512Features = CpuFeatures(
    sse: true,
    sse2: true,
    sse3: true,
    ssse3: true,
    sse41: true,
    sse42: true,
    popcnt: true,
    avx: true,
    avx2: true,
    fma: true,
    f16c: true,
    bmi1: true,
    bmi2: true,
    lzcnt: true,
    avx512f: true,
    avx512cd: true,
    avx512bw: true,
    avx512dq: true,
    avx512vl: true);

/// Signature of the code emitted by [ujitX64Code]: `p` holds the address of
/// the data the code works on (the first argument of the function).
typedef UjitX64Emit = void Function(UniCompiler uc, X86Gp p);

/// Compiles `void f(void* p)` with [emit] for x86-64 ([env], SysV by
/// default) and the CPU [features], at the vector [width], and returns the
/// flattened machine code.
Uint8List ujitX64Code(UjitX64Emit emit,
        {CpuFeatures features = kUjitAvx512Features,
        VecWidth width = VecWidth.k512,
        Environment? env}) =>
    ujitX64Compile(emit, features: features, width: width, env: env).$1;

/// [ujitX64Code] that also returns the compiler, whose nodes keep the
/// instructions with the physical registers the register allocator chose.
(Uint8List, X86Compiler) ujitX64Compile(UjitX64Emit emit,
    {CpuFeatures features = kUjitAvx512Features,
    VecWidth width = VecWidth.k512,
    Environment? env}) {
  final code = CodeHolder(env: env ?? Environment.x64SysV());
  final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
  final uc = UniCompiler(cc, features: features)..initVecWidth(width);
  uc.addFunc(
      FuncSignature.build([TypeId.intPtr], TypeId.void_, CallConvId.cdecl));
  final p = uc.newGpPtr('p') as X86Gp;
  uc.setArg(0, p);
  emit(uc, p);
  uc.ret();
  uc.endFunc();
  cc.finalize();
  cc.serializeToAssembler(X86Assembler(code));
  return (code.finalize().textBytes, cc);
}

/// Upper-case hex of [bytes] (as the upstream byte dumps).
String hexOf(List<int> bytes) =>
    bytes.map((e) => e.toRadixString(16).padLeft(2, '0').toUpperCase()).join();
