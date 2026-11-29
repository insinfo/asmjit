// Port of upstream asmjit-testing/bench/asmjit_bench_codegen.cpp (and the
// bench() of asmjit_bench_codegen.h): the time it takes to emit the code of
// the code generators of asmjit_bench_codegen_{x86,a64}.cpp through the
// Assembler, the Builder and the Compiler. The code generators and their
// drivers are the ones the tests check byte for byte against upstream
// (test/support/bench_codegen_*.dart).
//
// Usage: dart run benchmark/asmjit/codegen_bench.dart [--quick]
//            [--arch=x86|x64|aarch64|all]
//
// Each iteration uses a new CodeHolder (upstream reinitializes one).
import 'package:asmjit/asmjit.dart';

import '../../test/support/bench_codegen_drivers.dart';

typedef _Gen = void Function(Object emitter, bool emitPrologEpilog);

String _archName(Arch arch) => switch (arch) {
      Arch.x86 => 'X86',
      Arch.x64 => 'X64',
      _ => 'AArch64',
    };

Environment _env(Arch arch) => switch (arch) {
      Arch.x86 => Environment.x86(),
      Arch.x64 => Environment.x64SysV(),
      _ => const Environment(arch: Arch.aarch64),
    };

/// `calculate_instruction_count()`: the instruction nodes of a Builder.
int _instructionCount(Arch arch, _Gen gen) {
  final code = CodeHolder(env: _env(arch));
  final BaseBuilder builder =
      arch == Arch.aarch64 ? A64Builder(code) : X86Builder(code);
  gen(builder, false);
  return builder.instCount;
}

/// `bench()`: the best time of [iterations] runs of [run], which emits into
/// a new code holder and returns it.
void _bench(Arch arch, int iterations, String emitter, String name,
    int instructionCount, CodeHolder Function(CodeHolder code) run) {
  var codeSize = 0;
  var best = double.infinity;
  final sw = Stopwatch();
  for (var r = 0; r < iterations; r++) {
    sw
      ..reset()
      ..start();
    final code = run(CodeHolder(env: _env(arch)));
    codeSize = code.codeSize;
    sw.stop();
    final us = sw.elapsedMicroseconds.toDouble();
    if (us < best) best = us;
  }
  final sb = StringBuffer('  [${_archName(arch).padRight(7)}] '
      '${emitter.padRight(9)} ${name.padRight(16)} | '
      'CodeSize:${codeSize.toString().padLeft(5)} [B] | '
      'Time:${best.toStringAsFixed(3).padLeft(7)} [us]');
  if (codeSize != 0 && best != 0) {
    final mbps = codeSize * 1000000 / (best * 1024 * 1024);
    sb.write(' | Speed:${mbps.toStringAsFixed(1).padLeft(7)} [MiB/s]');
  } else {
    sb.write(' | Speed:    N/A        ');
  }
  if (instructionCount != 0 && best != 0) {
    final mips = instructionCount * 1000000.0 / (best * 1e6);
    sb.write(', ${mips.toStringAsFixed(1).padLeft(8)} [MInst/s]');
  }
  print(sb);
}

/// `benchmark_x86_function()` / `benchmark_a64_function()`.
void _benchmarkFunction(
    Arch arch, int iterations, String description, _Gen gen) {
  print('$description:');
  final count = _instructionCount(arch, gen);
  final isA64 = arch == Arch.aarch64;

  CodeHolder assembler(CodeHolder code, bool pe, {bool validate = false}) {
    final a = isA64 ? A64Assembler(code) : X86Assembler(code) as BaseEmitter;
    if (validate) a.diagnosticOptions |= DiagnosticOptions.kValidateAssembler;
    gen(a, pe);
    return code;
  }

  CodeHolder builder(CodeHolder code, bool pe, {bool finalize = true}) {
    if (isA64) {
      final b = A64Builder(code);
      gen(b, pe);
      if (finalize) b.finalize();
    } else {
      final b = X86Builder(code);
      gen(b, pe);
      if (finalize) b.finalize();
    }
    return code;
  }

  CodeHolder compiler(CodeHolder code, {bool finalize = true}) {
    if (isA64) {
      final cc = A64Compiler(env: code.env, labelManager: code.labelManager);
      gen(cc, true);
      if (finalize) {
        cc.finalize();
        cc.serializeToAssembler(A64Assembler(code));
      }
    } else {
      final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
      gen(cc, true);
      if (finalize) {
        cc.finalize();
        cc.serializeToAssembler(X86Assembler(code));
      }
    }
    return code;
  }

  _bench(arch, iterations, 'Assembler', '[raw]', count,
      (c) => assembler(c, false));
  _bench(arch, iterations, 'Assembler', '[validated]', count,
      (c) => assembler(c, false, validate: true));
  _bench(arch, iterations, 'Assembler', '[prolog/epilog]', count,
      (c) => assembler(c, true));
  _bench(arch, iterations, 'Builder', '[no-asm]', count,
      (c) => builder(c, false, finalize: false));
  _bench(arch, iterations, 'Builder', '[finalized]', count,
      (c) => builder(c, false));
  _bench(arch, iterations, 'Builder', '[prolog/epilog]', count,
      (c) => builder(c, true));
  _bench(arch, iterations, 'Compiler', '[no-asm]', count,
      (c) => compiler(c, finalize: false));
  _bench(arch, iterations, 'Compiler', '[finalized]', count, compiler);
  print('');
}

/// `benchmark_x86_emitters()`.
void benchmarkX86Emitters(int iterations, bool testX86, bool testX64) {
  final archs = [if (testX86) Arch.x86, if (testX64) Arch.x64];
  final tests = <String, _Gen>{
    'Empty function (mov + return from function)': generateEmptyFunction,
    for (final n in [4, 16, 32, 64])
      '$n-Ops sequence ($n ops + return from function)': (e, pe) =>
          generateNOpsSequence(e, n, pe),
    'GpSequence<Reg> (Sequence of GP instructions - reg-only)': (e, pe) =>
        generateGpSequence(e, InstForm.kReg, pe),
    'GpSequence<Mem> (Sequence of GP instructions - reg/mem)': (e, pe) =>
        generateGpSequence(e, InstForm.kMem, pe),
    'SseSequence<Reg> (sequence of SSE+ instructions - reg-only)': (e, pe) =>
        generateSseSequence(e, InstForm.kReg, pe),
    'SseSequence<Mem> (sequence of SSE+ instructions - reg/mem)': (e, pe) =>
        generateSseSequence(e, InstForm.kMem, pe),
    'AvxSequence<Reg> (sequence of AVX+ instructions - reg-only)': (e, pe) =>
        generateAvxSequence(e, InstForm.kReg, pe),
    'AvxSequence<Mem> (sequence of AVX+ instructions - reg/mem)': (e, pe) =>
        generateAvxSequence(e, InstForm.kMem, pe),
    'Avx512Sequence<Reg> (sequence of AVX512+ instructions - reg-only)':
        (e, pe) => generateAvx512Sequence(e, InstForm.kReg, pe),
    'Avx512Sequence<Mem> (sequence of AVX512+ instructions - reg/mem)':
        (e, pe) => generateAvx512Sequence(e, InstForm.kMem, pe),
    'SseAlphaBlend (alpha-blend function with labels and jumps)':
        generateSseAlphaBlend,
  };
  for (final t in tests.entries) {
    for (final arch in archs) {
      try {
        _benchmarkFunction(arch, iterations, t.key, t.value);
      } catch (e) {
        print('  ERROR: $e\n');
      }
    }
  }
}

/// `benchmark_aarch64_emitters()`.
void benchmarkAArch64Emitters(int iterations) {
  try {
    _benchmarkFunction(
        Arch.aarch64,
        iterations,
        'GpSequence (Sequence of GP instructions - reg/mem)',
        generateA64GpSequence);
  } catch (e) {
    print('  ERROR: $e\n');
  }
}

void main(List<String> args) {
  var iterations = 100000;
  print(
      'AsmJit Benchmark CodeGen (Dart port) [Arch=${Environment.host().arch.name}]\n');
  if (args.contains('--quick')) iterations = 1000;
  final arch = args
      .firstWhere((a) => a.startsWith('--arch='), orElse: () => '--arch=all')
      .substring(7);
  final testX86 = arch == 'all' || arch == 'x86';
  final testX64 = arch == 'all' || arch == 'x64';
  if (testX86 || testX64) benchmarkX86Emitters(iterations, testX86, testX64);
  if (arch == 'all' || arch == 'aarch64') benchmarkAArch64Emitters(iterations);
}
