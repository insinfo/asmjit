// Port of the code generators of upstream
// asmjit-testing/bench/asmjit_bench_regalloc.cpp
// (`BenchRegAllocApp::emit_code()`, `emit_code_x86()`,
// `emit_code_aarch64()`) and of the configuration of its `run_arch()`.
//
// Shared by benchmark/asmjit/regalloc_bench.dart and
// test/asmjit/upstream_bench_regalloc_test.dart, which compares the final
// assembly of these functions with upstream's.
import 'package:asmjit/asmjit.dart';

import 'test_random.dart';

const int kLocalRegCount = 3;
const int kLocalOpCount = 15;

/// The number of virtual registers of the bench (`reg_count`).
const int kBenchRegCount = 35;

/// The CPU features of `BenchRegAllocApp::run_arch()` for [arch].
CpuFeatures benchRegAllocFeatures(Arch arch) {
  final features = CpuFeatures();
  if (arch == Arch.x86 || arch == Arch.x64) {
    for (final f in const [
      X86Feature.kADX,
      X86Feature.kAVX,
      X86Feature.kAVX2,
      X86Feature.kBMI,
      X86Feature.kBMI2,
      X86Feature.kCMOV,
      X86Feature.kF16C,
      X86Feature.kFMA,
      X86Feature.kFPU,
      X86Feature.kI486,
      X86Feature.kLZCNT,
      X86Feature.kMMX,
      X86Feature.kMMX2,
      X86Feature.kPOPCNT,
      X86Feature.kSSE,
      X86Feature.kSSE2,
      X86Feature.kSSE3,
      X86Feature.kSSSE3,
      X86Feature.kSSE4_1,
      X86Feature.kSSE4_2,
      X86Feature.kAVX,
      X86Feature.kAVX2,
    ]) {
      features.add(f);
    }
  } else {
    for (final f in const [
      ArmFeature.kAES,
      ArmFeature.kASIMD,
      ArmFeature.kIDIVA,
      ArmFeature.kIDIVT,
      ArmFeature.kPMULL,
    ]) {
      features.add(f);
    }
  }
  return features;
}

/// `emit_code()`.
void benchRegAllocEmitCode(BaseCompiler cc, int complexity, int regCount) {
  if (cc is X86Compiler) {
    benchRegAllocEmitCodeX86(cc, complexity, regCount);
  } else if (cc is A64Compiler) {
    benchRegAllocEmitCodeAArch64(cc, complexity, regCount);
  }
}

/// `next_label()` of `emit_code_x86()` / `emit_code_aarch64()`.
Label _nextLabel(TestRandom rnd, List<Label> labels, List<int> usedLabels) {
  final complexity = labels.length;
  var id = rnd.nextUint32() % complexity;
  if (usedLabels[id] > 1) {
    id = 0;
    do {
      if (++id >= complexity) {
        id = 0;
      }
    } while (usedLabels[id] != 0);
  }

  usedLabels[id]++;
  return labels[id];
}

/// `emit_code_x86()`.
void benchRegAllocEmitCodeX86(X86Compiler cc, int complexity, int regCount) {
  final rnd = TestRandom(0x1234);

  final labels = <Label>[];
  final usedLabels = <int>[];
  final virtRegs = <X86Xmm>[];

  final argPtr = cc.newGpPtr('arg_ptr');
  final counter = cc.newGpPtr('counter');

  for (var i = 0; i < complexity; i++) {
    labels.add(cc.newLabel());
    usedLabels.add(0);
  }

  for (var i = 0; i < regCount; i++) {
    virtRegs.add(cc.newXmmSd('v$i'));
  }

  final func = cc.addFunc(
      FuncSignature.build([TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));
  func.addAttributes(FuncAttributes.kX86_AVXEnabled);
  func.setArg(0, 0, counter);
  func.setArg(1, 0, argPtr);

  for (var i = 0; i < regCount; i++) {
    cc.vmovsd(virtRegs[i], qwordPtr(argPtr, i * 8));
  }

  for (var i = 0; i < labels.length; i++) {
    cc.bind(labels[i]);

    final locals = [
      for (var j = 0; j < kLocalRegCount; j++) cc.newXmmSd('local$j'),
    ];

    const localOpThreshold = kLocalOpCount - kLocalRegCount;

    for (var j = 0; j < 15; j++) {
      final op = rnd.nextUint32() % 6;
      final id1 = rnd.nextUint32() % regCount;
      final id2 = rnd.nextUint32() % regCount;

      var v0 = virtRegs[id1];
      final v1 = virtRegs[id1];
      var v2 = virtRegs[id2];

      if (j < kLocalRegCount) {
        v0 = locals[j];
      }

      if (j >= localOpThreshold) {
        v2 = locals[j - localOpThreshold];
      }

      switch (op) {
        case 0:
          cc.vaddsd(v0, v1, v2);
        case 1:
          cc.vsubsd(v0, v1, v2);
        case 2:
          cc.vmulsd(v0, v1, v2);
        case 3:
          cc.vdivsd(v0, v1, v2);
        case 4:
          cc.vminsd(v0, v1, v2);
        case 5:
          cc.vmaxsd(v0, v1, v2);
      }
    }

    cc.sub(counter, Imm(1));
    cc.jns(_nextLabel(rnd, labels, usedLabels));
  }

  for (var i = 0; i < regCount; i++) {
    cc.vmovsd(qwordPtr(argPtr, i * 8), virtRegs[i]);
  }

  cc.endFunc();
}

/// `emit_code_aarch64()`.
void benchRegAllocEmitCodeAArch64(
    A64Compiler cc, int complexity, int regCount) {
  final rnd = TestRandom(0x1234);

  final labels = <Label>[];
  final usedLabels = <int>[];
  final virtRegs = <A64Vec>[];

  final argPtr = cc.newGpPtr('arg_ptr');
  final counter = cc.newGpPtr('counter');

  for (var i = 0; i < complexity; i++) {
    labels.add(cc.newLabel());
    usedLabels.add(0);
  }

  for (var i = 0; i < regCount; i++) {
    virtRegs.add(cc.newVecD('v$i'));
  }

  final func = cc.addFunc(
      FuncSignature.build([TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));
  func.addAttributes(FuncAttributes.kX86_AVXEnabled);
  func.setArg(0, 0, counter);
  func.setArg(1, 0, argPtr);

  for (var i = 0; i < regCount; i++) {
    cc.ldr(virtRegs[i].d, A64Mem.baseOffset(argPtr, (i * 8) & 1023));
  }

  for (var i = 0; i < labels.length; i++) {
    cc.bind(labels[i]);

    final locals = [
      for (var j = 0; j < kLocalRegCount; j++) cc.newVecD('local$j'),
    ];

    const localOpThreshold = kLocalOpCount - kLocalRegCount;

    for (var j = 0; j < 15; j++) {
      final op = rnd.nextUint32() % 6;
      final id1 = rnd.nextUint32() % regCount;
      final id2 = rnd.nextUint32() % regCount;

      var v0 = virtRegs[id1];
      final v1 = virtRegs[id1];
      var v2 = virtRegs[id2];

      if (j < kLocalRegCount) {
        v0 = locals[j];
      }

      if (j >= localOpThreshold) {
        v2 = locals[j - localOpThreshold];
      }

      switch (op) {
        case 0:
          cc.fadd(v0.d, v1.d, v2.d);
        case 1:
          cc.fsub(v0.d, v1.d, v2.d);
        case 2:
          cc.fmul(v0.d, v1.d, v2.d);
        case 3:
          cc.fdiv(v0.d, v1.d, v2.d);
        case 4:
          cc.fmin(v0.d, v1.d, v2.d);
        case 5:
          cc.fmax(v0.d, v1.d, v2.d);
      }
    }

    cc.subs(counter, counter, Imm(1));
    cc.b_hi(_nextLabel(rnd, labels, usedLabels));
  }

  for (var i = 0; i < regCount; i++) {
    cc.str(virtRegs[i].d, A64Mem.baseOffset(argPtr, (i * 8) & 1023));
  }

  cc.endFunc();
}

/// The data of test/asmjit/upstream_bench_regalloc_test.dart (written by
/// tool/gen_bench_regalloc_logs.dart).
const benchRegAllocDataFile = 'test/data/asmjit_bench_regalloc.txt';

/// The configurations of the data: those of
/// tool/upstream_compiler/regalloc_logs.cpp, and the same with `ra-debug`
/// (`ra-<config>`: the register allocator's debug output and annotations,
/// as the bench's `--verbose`).
const benchRegAllocConfigs = [
  'x64-sysv',
  'x64-win',
  'a64-linux',
  'ra-x64-sysv',
  'ra-x64-win',
  'ra-a64-linux',
];

/// The largest complexity whose whole listing the data stores (larger ones
/// are stored as a hash).
const benchRegAllocFullListingMax = 16;

/// [benchRegAllocFullListingMax] of the `ra-<config>` configurations.
const benchRegAllocRaFullListingMax = 2;

/// FNV-1a (64 bits) of the code units of [text] (ASCII), as 16 hex digits.
String benchRegAllocHash(String text) {
  var h = 0xcbf29ce484222325;
  for (var i = 0; i < text.length; i++) {
    h = (h ^ text.codeUnitAt(i)) * 0x100000001b3;
  }
  String hex(int v) => v.toRadixString(16).padLeft(8, '0');
  return hex(h >>> 32) + hex(h & 0xFFFFFFFF);
}

/// One function of the data.
class BenchRegAllocCase {
  final String config;
  final int complexity;
  final String hash;
  final String stats;

  /// The whole text (the stats line and the listing), when stored.
  final String? text;

  BenchRegAllocCase(
      this.config, this.complexity, this.hash, this.stats, this.text);
}

/// Parses [benchRegAllocDataFile].
List<BenchRegAllocCase> parseBenchRegAllocData(String data) {
  final cases = <BenchRegAllocCase>[];
  final lines = data.split('\n');
  var i = 0;
  while (i < lines.length) {
    final line = lines[i++];
    if (!line.startsWith('=== ')) continue;
    final parts = line.substring(4).split(' ');
    final start = i;
    while (i < lines.length && !lines[i].startsWith('=== ')) {
      i++;
    }
    final body = lines.sublist(start, i);
    // Every text ends with a newline: the file's last one leaves an empty
    // element.
    if (i == lines.length && body.isNotEmpty && body.last.isEmpty) {
      body.removeLast();
    }
    final complexity = int.parse(parts[1]);
    final full = parts[0].startsWith('ra-')
        ? benchRegAllocRaFullListingMax
        : benchRegAllocFullListingMax;
    cases.add(BenchRegAllocCase(parts[0], complexity, parts[2], body.first,
        complexity <= full ? '${body.join('\n')}\n' : null));
  }
  return cases;
}

/// The configurations of tool/upstream_compiler/regalloc_logs.cpp.
final benchRegAllocEnvironments = <String, Environment>{
  'x64-sysv': const Environment(
      arch: Arch.x64,
      platform: TargetPlatform.linux,
      platformABI: PlatformABI.gnu),
  'x64-win': const Environment(
      arch: Arch.x64,
      platform: TargetPlatform.windows,
      platformABI: PlatformABI.msvc),
  'a64-linux': const Environment(
      arch: Arch.aarch64,
      platform: TargetPlatform.linux,
      platformABI: PlatformABI.gnu),
};

/// The bench function of [complexity] (`emit_code(cc, complexity + 1, 35)`)
/// compiled for [env] as tool/upstream_compiler/regalloc_logs.cpp does:
/// `stats <code_size> <label_count> <virt_reg_count>` followed by the
/// final assembly (preceded by the register allocator's debug output and
/// with annotations with [raDebug]).
String compileBenchRegAlloc(Environment env, int complexity,
    {bool raDebug = false}) {
  final logger = StringLogger();
  final code = CodeHolder(env: env)..setLogger(logger);
  final BaseCompiler cc = env.arch == Arch.aarch64
      ? A64Compiler(env: code.env, labelManager: code.labelManager)
      : X86Compiler(env: code.env, labelManager: code.labelManager);
  cc.cpuFeatures = benchRegAllocFeatures(env.arch);
  if (raDebug) {
    cc
      ..setLogger(logger)
      ..diagnosticOptions |=
          DiagnosticOptions.kRAAnnotate | DiagnosticOptions.kRADebugAll;
  }
  final errors = _FirstErrorHandler();
  cc.setErrorHandler(errors);
  try {
    benchRegAllocEmitCode(cc, complexity + 1, kBenchRegCount);
    cc.finalize();
    if (cc is A64Compiler) {
      cc.serializeToAssembler(A64Assembler(code));
    } else if (cc is X86Compiler) {
      cc.serializeToAssembler(X86Assembler(code));
    }
  } catch (e) {
    // The port throws where upstream returns the error it reported.
    if (errors.error == null) rethrow;
  }
  code.flatten();
  final error = errors.error;
  return 'stats ${code.codeSize} ${code.labelCount} ${cc.virtRegs.length}\n'
      '${logger.data()}'
      '${error == null ? '' : 'ERROR ${error.index}: ${errors.message}\n'}';
}

/// `regalloc_logs.cpp`'s error handler: the first error reported.
class _FirstErrorHandler implements ErrorHandler {
  AsmJitError? error;
  String message = '';

  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) {
    if (error != null) return;
    error = err;
    this.message = message;
  }
}
