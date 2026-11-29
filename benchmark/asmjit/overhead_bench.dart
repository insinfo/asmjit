// Port of upstream asmjit-testing/bench/asmjit_bench_overhead.cpp: the cost
// of initializing and resetting (or reinitializing) a CodeHolder and the
// emitters of the host architecture, and of moving a minimal function to
// executable memory (JitRuntime).
//
// Usage: dart run benchmark/asmjit/overhead_bench.dart [--count=<n>]
//
// Differences with upstream: the port's emitters are created on a
// CodeHolder (there is no `attach()`), the error handler belongs to the
// emitter, and the Builder and the Compiler are not reinitialized by
// `CodeHolder.reinit()`, so the `reinit` strategy creates a new Builder or
// Compiler for every function (and the Compiler serializes to a new
// Assembler: upstream's `finalize()`).
import 'dart:io';

import 'package:asmjit/asmjit.dart';

import '../../test/support/asmjit_testing_commons.dart';

void _printAppInfo(int n) {
  stdout
    ..write('AsmJit Benchmark Overhead v${asmjitVersionString()} '
        '[Arch=${asmjitArchAsString(Arch.host)}] [Mode=${asmjitBuildType()}]\n\n')
    ..write(
        'This benchmark was designed to benchmark the cost of initialization and\n'
        'reset (or reinitialization) of CodeHolder and Emitters; and the cost of\n'
        'moving a minimal assembled function to executable memory. Each output line\n'
        'uses "<Test> [Func] [Finalize] [RT]" format, with the following meaning:\n'
        '\n'
        "  - <Test>     - test case name - either 'CodeHolder' only or an emitter\n"
        '  - [Func]     - function was assembled\n'
        '  - [Finalize] - function was finalized (Builder/Compiler)\n'
        '  - [RT]       - function was added to JitRuntime and then removed from it\n'
        '\n'
        'Essentially the output provides an insight into the cost of reusing\n'
        'CodeHolder and other emitters, and the cost of assembling, finalizing,\n'
        'and moving the assembled code into executable memory by separating each\n'
        'phase.\n\n')
    ..write(
        'The number of iterations benchmarked: $n (override by --count=n)\n')
    ..write('\n');
}

class MyErrorHandler implements ErrorHandler {
  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) {
    stderr.write('AsmJit error: $message\n');
  }
}

enum InitStrategy { kInitReset, kReinit }

final bool _hostX86 = Arch.host == Arch.x86 || Arch.host == Arch.x64;
final bool _hostA64 = Arch.host == Arch.aarch64;

/// `ASMJIT_HAS_HOST_BACKEND`.
final bool _hasHostBackend = _hostX86 || _hostA64;

void benchCodeHolder(InitStrategy strategy, int count) {
  final rt = JitRuntime();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);
    for (var i = 0; i < count; i++) {
      code.reinit();
    }
  }
  rt.dispose();
}

// The host emitters (`host::Assembler`, `host::Builder`, `host::Compiler`).

BaseEmitter _newAssembler(CodeHolder code) =>
    _hostA64 ? A64Assembler(code) : X86Assembler(code);

BaseBuilder _newBuilder(CodeHolder code) =>
    _hostA64 ? A64Builder(code) : X86Builder(code);

BaseCompiler _newCompiler(CodeHolder code) => _hostA64
    ? A64Compiler(env: code.env, labelManager: code.labelManager)
    : X86Compiler(env: code.env, labelManager: code.labelManager);

/// `emit_raw_func()`.
void emitRawFunc(Object emitter) {
  if (emitter is X86Assembler) {
    emitter
      ..mov(eax, 0)
      ..ret();
  } else if (emitter is X86Builder) {
    emitter
      ..mov(eax, 0)
      ..ret();
  } else if (emitter is A64Assembler) {
    emitter
      ..mov(w0, 0)
      ..ret(x30);
  } else if (emitter is A64Builder) {
    emitter
      ..mov(w0, 0)
      ..ret(x30);
  }
}

/// `compile_raw_func()`.
void compileRawFunc(BaseCompiler cc) {
  if (cc is X86Compiler) {
    final r = cc.newGp32();
    cc.mov(r, 0);
    cc.ret(r);
  } else if (cc is A64Compiler) {
    final gp = cc.newGp32();
    cc.mov(gp, 0);
    cc.ret(gp);
  }
}

/// `finalize()` of a Builder.
void _finalizeBuilder(BaseBuilder b) {
  if (b is X86Builder) {
    b.finalize();
  } else if (b is A64Builder) {
    b.finalize();
  }
}

/// `finalize()` of a Compiler: register allocation and serialization.
void _finalizeCompiler(BaseCompiler cc, CodeHolder code) {
  cc.finalize();
  if (cc is A64Compiler) {
    cc.serializeToAssembler(A64Assembler(code));
  } else if (cc is X86Compiler) {
    cc.serializeToAssembler(X86Assembler(code));
  }
}

/// `rt.add(&fn, &code); rt.release(fn);`.
void _addAndRelease(JitRuntime rt, CodeHolder code) {
  final fn = rt.add(code);
  rt.release(fn);
}

void benchAssembler(InitStrategy strategy, int count) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      _newAssembler(code).setErrorHandler(eh);
      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);
    _newAssembler(code).setErrorHandler(eh);

    for (var i = 0; i < count; i++) {
      code.reinit();
    }
  }
  rt.dispose();
}

void benchAssemblerFunc(InitStrategy strategy, int count) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      final a = _newAssembler(code)..setErrorHandler(eh);
      emitRawFunc(a);
      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);
    final a = _newAssembler(code)..setErrorHandler(eh);

    for (var i = 0; i < count; i++) {
      code.reinit();
      emitRawFunc(a);
    }
  }
  rt.dispose();
}

void benchAssemblerFuncRt(InitStrategy strategy, int count) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      final a = _newAssembler(code)..setErrorHandler(eh);
      emitRawFunc(a);

      _addAndRelease(rt, code);

      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);
    final a = _newAssembler(code)..setErrorHandler(eh);

    for (var i = 0; i < count; i++) {
      code.reinit();
      emitRawFunc(a);

      _addAndRelease(rt, code);
    }
  }
  rt.dispose();
}

void benchBuilder(InitStrategy strategy, int count) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      _newBuilder(code).setErrorHandler(eh);
      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);
    _newBuilder(code).setErrorHandler(eh);

    for (var i = 0; i < count; i++) {
      code.reinit();
    }
  }
  rt.dispose();
}

void benchBuilderFunc(InitStrategy strategy, int count, bool finalize) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      final b = _newBuilder(code)..setErrorHandler(eh);
      emitRawFunc(b);

      if (finalize) {
        _finalizeBuilder(b);
      }
      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);

    for (var i = 0; i < count; i++) {
      code.reinit();
      final b = _newBuilder(code)..setErrorHandler(eh);
      emitRawFunc(b);

      if (finalize) {
        _finalizeBuilder(b);
      }
    }
  }
  rt.dispose();
}

void benchBuilderFuncFinalizeRt(InitStrategy strategy, int count) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      final b = _newBuilder(code)..setErrorHandler(eh);
      emitRawFunc(b);
      _finalizeBuilder(b);

      _addAndRelease(rt, code);

      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);

    for (var i = 0; i < count; i++) {
      code.reinit();
      final b = _newBuilder(code)..setErrorHandler(eh);
      emitRawFunc(b);
      _finalizeBuilder(b);

      _addAndRelease(rt, code);
    }
  }
  rt.dispose();
}

void benchCompiler(InitStrategy strategy, int count) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      _newCompiler(code).setErrorHandler(eh);
      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);
    _newCompiler(code).setErrorHandler(eh);

    for (var i = 0; i < count; i++) {
      code.reinit();
    }
  }
  rt.dispose();
}

/// `add_func(FuncSignature::build<uint32_t>())`, `compile_raw_func()`,
/// `end_func()` and, with [finalize], `finalize()`.
void _compileFunc(BaseCompiler cc, CodeHolder code, bool finalize) {
  cc.addFunc(FuncSignature.build([], TypeId.uint32));
  compileRawFunc(cc);
  cc.endFunc();

  if (finalize) {
    _finalizeCompiler(cc, code);
  }
}

void benchCompilerFunc(InitStrategy strategy, int count, bool finalize) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      final cc = _newCompiler(code)..setErrorHandler(eh);

      _compileFunc(cc, code, finalize);

      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);

    for (var i = 0; i < count; i++) {
      code.reinit();
      final cc = _newCompiler(code)..setErrorHandler(eh);

      _compileFunc(cc, code, finalize);
    }
  }
  rt.dispose();
}

void benchCompilerFuncRt(InitStrategy strategy, int count) {
  final rt = JitRuntime();
  final eh = MyErrorHandler();

  if (strategy == InitStrategy.kInitReset) {
    for (var i = 0; i < count; i++) {
      final code = CodeHolder(env: rt.environment);
      final cc = _newCompiler(code)..setErrorHandler(eh);

      _compileFunc(cc, code, true);

      _addAndRelease(rt, code);

      code.reset();
    }
  } else {
    final code = CodeHolder(env: rt.environment);

    for (var i = 0; i < count; i++) {
      code.reinit();
      final cc = _newCompiler(code)..setErrorHandler(eh);

      _compileFunc(cc, code, true);

      _addAndRelease(rt, code);
    }
  }
  rt.dispose();
}

void testPerf(String benchName, InitStrategy strategy, int n,
    void Function(InitStrategy s, int n) fn) {
  final timer = PerformanceTimer();
  final strategyName =
      strategy == InitStrategy.kInitReset ? 'init/reset' : 'reinit    ';

  timer.start();
  fn(strategy, n);
  timer.stop();

  stdout.write('${benchName.padRight(31)} [$strategyName]: '
      '${fmtF(timer.duration(), 8, 3)} [ms]\n');
}

void testPerfAll(InitStrategy strategy, int n) {
  testPerf('CodeHolder (Only)', strategy, n, benchCodeHolder);

  if (!_hasHostBackend) return;

  testPerf('Assembler', strategy, n, benchAssembler);
  testPerf('Assembler + Func', strategy, n, benchAssemblerFunc);
  testPerf('Assembler + Func + RT', strategy, n, benchAssemblerFuncRt);

  testPerf('Builder', strategy, n, benchBuilder);
  testPerf(
      'Builder + Func', strategy, n, (s, n) => benchBuilderFunc(s, n, false));
  testPerf('Builder + Func + Finalize', strategy, n,
      (s, n) => benchBuilderFunc(s, n, true));
  testPerf('Builder + Func + Finalize + RT', strategy, n,
      benchBuilderFuncFinalizeRt);

  testPerf('Compiler', strategy, n, benchCompiler);
  testPerf(
      'Compiler + Func', strategy, n, (s, n) => benchCompilerFunc(s, n, false));
  testPerf('Compiler + Func + Finalize', strategy, n,
      (s, n) => benchCompilerFunc(s, n, true));

  testPerf('Compiler + Func + Finalize + RT', strategy, n, benchCompilerFuncRt);
}

void main(List<String> args) {
  final cmdLine = CmdLine(args);
  final n = cmdLine.valueAsUint('--count', 1000000);

  _printAppInfo(n);

  testPerfAll(InitStrategy.kInitReset, n);
  stdout.write('\n');
  testPerfAll(InitStrategy.kReinit, n);
}
