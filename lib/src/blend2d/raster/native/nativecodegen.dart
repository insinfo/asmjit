// Shared plumbing of the native (JIT) code of the band phase (phase 3 and 4
// of doc/design_multithread.md): which hosts can run it and how a function
// generated with the UJIT is compiled and added to a JIT runtime.

import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';

/// Native band-phase code support of the host.
abstract final class NativeBandSupport {
  /// Whether the native band phase (generated rasterizer, band loop and
  /// worker threads) can run on this host: 64-bit x86 or AArch64 with a
  /// JIT. Other hosts (ia32, arm32, riscv64) fall back to the Dart paths
  /// (mode A or synchronous rendering).
  static bool get isAvailable {
    if (sizeOf<IntPtr>() != 8) return false;
    final Arch arch = Environment.host().arch;
    return arch == Arch.x64 || arch == Arch.aarch64;
  }
}

/// Compiles functions generated with a [UniCompiler] for [runtime].
final class NativeCodeGen {
  NativeCodeGen(this.runtime, {CpuFeatures? features, int? cpuHints})
      : features = features ?? CpuInfo.host().features,
        cpuHints = cpuHints ?? CpuInfo.host().hints;

  final JitRuntime runtime;
  final CpuFeatures features;
  final int cpuHints;

  /// Generates one function: [body] receives the compiler with the function
  /// [signature] added (`addFunc()` / `endFunc()` are done here). With a
  /// [logger] the final assembly is logged.
  JitFunction compile(
      FuncSignature signature, void Function(UniCompiler uc, FuncNode f) body,
      {Logger? logger}) {
    final CodeHolder code = CodeHolder(env: runtime.environment);
    if (logger != null) code.setLogger(logger);
    final bool isX86 = code.env.arch.isX86Family;
    final BaseCompiler cc = isX86
        ? X86Compiler(env: code.env, labelManager: code.labelManager)
        : A64Compiler(env: code.env, labelManager: code.labelManager);
    final UniCompiler uc =
        UniCompiler(cc, features: features, cpuHints: cpuHints);
    final FuncNode f = uc.addFunc(signature);
    body(uc, f);
    uc.endFunc();
    uc.finalize();
    uc.serializeToAssembler(isX86 ? X86Assembler(code) : A64Assembler(code));
    return runtime.add(code);
  }

  /// Generates one function for [env] (any x86-64 or AArch64 target, not
  /// necessarily the host) and returns its machine code - for listings and
  /// regression checks of the generated code ([logger] receives the
  /// assembly).
  static Uint8List assemble(Environment env, FuncSignature signature,
      void Function(UniCompiler uc, FuncNode f) body,
      {CpuFeatures? features, int cpuHints = 0, Logger? logger}) {
    final CodeHolder code = CodeHolder(env: env);
    if (logger != null) code.setLogger(logger);
    final bool isX86 = env.arch.isX86Family;
    final BaseCompiler cc = isX86
        ? X86Compiler(env: code.env, labelManager: code.labelManager)
        : A64Compiler(env: code.env, labelManager: code.labelManager);
    final UniCompiler uc = UniCompiler(cc,
        features: features ?? CpuFeatures(), cpuHints: cpuHints);
    final FuncNode f = uc.addFunc(signature);
    body(uc, f);
    uc.endFunc();
    uc.finalize();
    uc.serializeToAssembler(isX86 ? X86Assembler(code) : A64Assembler(code));
    return code.finalize().textBytes;
  }

  /// A signature with the C calling convention of the host.
  static FuncSignature sig(List<TypeId> args, [TypeId ret = TypeId.void_]) =>
      FuncSignature.build(args, ret, CallConvId.cdecl);
}
