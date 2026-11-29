// Port of upstream asmjit-testing/bench/asmjit_bench_regalloc.cpp: the time
// the Compiler takes to emit and to register-allocate (and serialize)
// functions of growing complexity with high register pressure (35 virtual
// vector registers live through the whole function, 3 more per block, 15
// operations and a conditional branch to a random block per block).
//
// The functions are emitted by test/support/bench_regalloc.dart, which
// test/asmjit/upstream_bench_regalloc_test.dart checks against upstream's
// final assembly.
//
// Usage: dart run benchmark/asmjit/regalloc_bench.dart [--help] [--verbose]
//            [--arch=all|x64|aarch64] [--complexity=<n>]
//
// Differences with upstream: the port has no arena allocators, so the
// "Reserved Memory" columns print `-`; "Reg. Alloc" is `finalize()` and the
// serialization to an Assembler (upstream's `finalize()` does both); each
// complexity uses a new CodeHolder and Compiler (upstream reinitializes
// them, the port's Compiler has no `reinit()`).
import 'dart:io';

import 'package:asmjit/asmjit.dart';

import '../../test/support/asmjit_testing_commons.dart';
import '../../test/support/bench_regalloc.dart';

void _printAppInfo() {
  stdout.write('AsmJit Benchmark RegAlloc v${asmjitVersionString()} '
      '[Arch=${asmjitArchAsString(Arch.host)}] [Mode=${asmjitBuildType()}]\n\n');
}

class BenchRegAllocApp {
  String _arch = 'all';
  bool _helpOnly = false;
  bool _verbose = false;
  int _maximumComplexity = 65536;

  int handleArgs(List<String> args) {
    final cmd = CmdLine(args);
    _arch = cmd.valueOf('--arch', 'all')!;
    _maximumComplexity = cmd.valueAsUint('--complexity', _maximumComplexity);

    if (cmd.hasArg('--help')) _helpOnly = true;
    if (cmd.hasArg('--verbose')) _verbose = true;

    return 0;
  }

  void showInfo() {
    _printAppInfo();

    stdout
      ..write('Usage:\n')
      ..write('  asmjit_bench_regalloc [arguments]\n')
      ..write('\n')
      ..write('Arguments:\n')
      ..write('  --help           Show usage only\n')
      ..write(
          "  --arch=<NAME>    Select architecture to run ('all' by default)\n")
      ..write('  --verbose        Verbose output\n')
      ..write('  --complexity=<n> Maximum complexity to test '
          '($_maximumComplexity)\n')
      ..write('\n')
      ..write('Architectures:\n')
      ..write('  --arch=x86       32-bit X86 architecture (X86)\n')
      ..write('  --arch=x64       64-bit X86 architecture (X86_64)\n')
      ..write('  --arch=aarch64   64-bit ARM architecture (AArch64)\n')
      ..write('\n');
  }

  bool shouldRunArch(Arch arch) {
    if (_arch == 'all') return true;
    if (_arch == 'x86' && arch == Arch.x86) return true;
    if (_arch == 'x64' && arch == Arch.x64) return true;
    if (_arch == 'aarch64' && arch == Arch.aarch64) return true;
    return false;
  }

  int run() {
    if (shouldRunArch(Arch.x64) && !runArch(Arch.x64)) return 1;
    if (shouldRunArch(Arch.aarch64) && !runArch(Arch.aarch64)) return 1;
    return 0;
  }

  /// A new compiler for [code] with the bench's CPU features.
  BaseCompiler _newCompiler(CodeHolder code, CpuFeatures features) {
    final BaseCompiler cc = code.env.arch == Arch.aarch64
        ? A64Compiler(env: code.env, labelManager: code.labelManager)
        : X86Compiler(env: code.env, labelManager: code.labelManager);
    cc.cpuFeatures = features;
    return cc;
  }

  /// `cc->finalize()`: register allocation and serialization.
  void _finalize(BaseCompiler cc, CodeHolder code) {
    cc.finalize();
    if (cc is A64Compiler) {
      cc.serializeToAssembler(A64Assembler(code));
    } else if (cc is X86Compiler) {
      cc.serializeToAssembler(X86Assembler(code));
    }
  }

  bool runArch(Arch arch) {
    if (arch != Arch.x86 && arch != Arch.x64 && arch != Arch.aarch64) {
      return false;
    }
    final features = benchRegAllocFeatures(arch);
    final customEnv = Environment(arch: arch);

    final emitTimer = PerformanceTimer();
    final finalizeTimer = PerformanceTimer();

    const regCount = kBenchRegCount;

    // Dry run to not benchmark allocs on the first run.
    {
      final code = CodeHolder(env: customEnv);
      final cc = _newCompiler(code, features);
      benchRegAllocEmitCode(cc, 0, regCount);
      _finalize(cc, code);
    }

    const sep = '+--------+------------+--------+----------+-----------+'
        '-----------+-----------+-----------+--------------+--------------+\n';
    stdout
      ..write('+-----------------------------------------+-----------+'
          '-----------------------------------+--------------+--------------+\n')
      ..write('|           Input Configuration           |   Output  |'
          '        Reserved Memory [KiB]      |      Time Elapsed [ms]      |\n')
      ..write(sep)
      ..write('| Arch   | Complexity | Labels | RegCount |  CodeSize |'
          ' Code Hold.| Compiler  | Pass Temp.|   Emit Time  |  Reg. Alloc  |\n')
      ..write(sep);

    for (var complexity = 1;
        complexity <= _maximumComplexity;
        complexity *= 2) {
      final code = CodeHolder(env: customEnv);
      final cc = _newCompiler(code, features);
      StringLogger? logger;
      if (_verbose) {
        logger = StringLogger();
        code.setLogger(logger);
        cc
          ..setLogger(logger)
          ..diagnosticOptions |=
              DiagnosticOptions.kRAAnnotate | DiagnosticOptions.kRADebugAll;
      }

      emitTimer.start();
      benchRegAllocEmitCode(cc, complexity + 1, regCount);
      emitTimer.stop();

      // The port throws where upstream returns the error it reported.
      final errors = _FirstErrorHandler();
      cc.setErrorHandler(errors);
      String? err;
      finalizeTimer.start();
      try {
        _finalize(cc, code);
      } on AsmJitException catch (e) {
        err = errorAsString(errors.error ?? e.code);
      } on ArgumentError catch (e) {
        err = errors.error != null ? errorAsString(errors.error!) : '$e';
      }
      finalizeTimer.stop();

      if (logger != null) {
        stdout.write('${logger.data()}\n');
        logger.clear();
      }

      code.flatten();

      final emitTime = emitTimer.duration();
      final finalizeTime = finalizeTimer.duration();
      final codeSize = code.codeSize;
      final labelCount = code.labelCount;
      final virtRegCount = cc.virtRegs.length;

      stdout.write('| ${asmjitArchAsString(arch).padRight(7)}'
          '| ${'$complexity'.padLeft(10)} '
          '| ${'$labelCount'.padLeft(6)} '
          '| ${'$virtRegCount'.padLeft(8)} '
          '| ${'$codeSize'.padLeft(9)} '
          '| ${'-'.padLeft(9)} '
          '| ${'-'.padLeft(9)} '
          '| ${'-'.padLeft(9)} '
          '| ${fmtF(emitTime, 12, 3)} '
          '| ${fmtF(finalizeTime, 12, 3)} |');

      if (err != null) stdout.write(' (err: $err)');
      stdout.write('\n');
    }

    stdout
      ..write(sep)
      ..write('\n');

    return true;
  }
}

void main(List<String> args) {
  final app = BenchRegAllocApp();

  app.handleArgs(args);
  app.showInfo();

  if (app._helpOnly) return;

  exitCode = app.run();
}

class _FirstErrorHandler implements ErrorHandler {
  AsmJitError? error;

  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) {
    error ??= err;
  }
}
