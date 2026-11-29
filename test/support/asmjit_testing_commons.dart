// Port of the helpers of asmjit-testing/commons used by the ports of
// upstream's benchmarks: asmjitutils.h (`asmjit_build_type()`,
// `asmjit_arch_as_string()`), cmdline.h (`CmdLine`) and performancetimer.h
// (`PerformanceTimer`). random.h is test/support/test_random.dart.
import 'package:asmjit/asmjit.dart';

/// `asmjit_build_type()`: `Debug` when assertions are enabled (upstream:
/// `ASMJIT_BUILD_DEBUG`), otherwise `Release`.
String asmjitBuildType() {
  var debug = false;
  assert(debug = true);
  return debug ? 'Debug' : 'Release';
}

/// `asmjit_arch_as_string()`.
String asmjitArchAsString(Arch arch) => switch (arch) {
      Arch.x86 => 'X86',
      Arch.x64 => 'X64',
      Arch.riscv32 => 'RISCV32',
      Arch.riscv64 => 'RISCV64',
      Arch.arm => 'ARM',
      Arch.aarch64 => 'AArch64',
      Arch.thumb => 'Thumb',
      Arch.mips32Le => 'MIPS_LE',
      Arch.mips64Le => 'MIPS64_LE',
      Arch.armBe => 'ARM_BE',
      Arch.thumbBe => 'Thumb_BE',
      Arch.aarch64Be => 'AArch64_BE',
      Arch.mips32Be => 'MIPS_BE',
      Arch.mips64Be => 'MIPS64_BE',
      _ => '<Unknown>',
    };

/// The version of [asmjitLibraryVersion] as `major.minor.patch`.
String asmjitVersionString() => '${asmjitLibraryVersion >> 16}.'
    '${(asmjitLibraryVersion >> 8) & 0xFF}.${asmjitLibraryVersion & 0xFF}';

/// `CmdLine` (cmdline.h) over the arguments of `main()` (which, unlike
/// `argv`, do not start with the program name).
class CmdLine {
  final List<String> args;

  CmdLine(this.args);

  bool hasArg(String key) => args.contains(key);

  /// The value of `key=value`, or [defaultValue].
  String? valueOf(String key, String? defaultValue) {
    for (final val in args) {
      if (val.length >= key.length + 1 &&
          val[key.length] == '=' &&
          val.startsWith(key)) {
        return val.substring(key.length + 1);
      }
    }
    return defaultValue;
  }

  /// `atoi()`: the leading integer of [s] (0 if none).
  static int _atoi(String s) =>
      int.tryParse(RegExp(r'^\s*[+-]?\d+').stringMatch(s)?.trim() ?? '') ?? 0;

  int valueAsInt(String key, int defaultValue) {
    final val = valueOf(key, null);
    if (val == null || val.isEmpty) return defaultValue;
    return _atoi(val);
  }

  int valueAsUint(String key, int defaultValue) {
    final val = valueOf(key, null);
    if (val == null || val.isEmpty) return defaultValue;
    final v = _atoi(val);
    return v < 0 ? defaultValue : v;
  }
}

/// `PerformanceTimer` (performancetimer.h).
class PerformanceTimer {
  final Stopwatch _sw = Stopwatch();

  void start() {
    _sw
      ..reset()
      ..start();
  }

  void stop() => _sw.stop();

  /// The time between [start] and [stop] in milliseconds.
  double duration() => _sw.elapsedMicroseconds / 1000.0;
}

/// `print_build_options()`: the port has every backend and feature (none of
/// the `ASMJIT_NO_*` options).
void printBuildOptions(StringSink out) {
  const notDefined = '(not defined)';
  out
    ..write('Build Options:\n')
    ..write('  BUILD_TYPE             : ${asmjitBuildType()}\n')
    ..write('  ASMJIT_NO_ABI_NAMESPACE: $notDefined\n')
    ..write('  ASMJIT_NO_SHM_OPEN     : $notDefined\n')
    ..write('\n')
    ..write('Build Backends:\n')
    ..write('  ASMJIT_NO_X86          : $notDefined\n')
    ..write('  ASMJIT_NO_AARCH64      : $notDefined\n')
    ..write('  ASMJIT_NO_FOREIGN      : $notDefined\n')
    ..write('\n')
    ..write('Build Features:\n')
    ..write('  ASMJIT_NO_JIT          : $notDefined\n')
    ..write('  ASMJIT_NO_TEXT         : $notDefined\n')
    ..write('  ASMJIT_NO_LOGGING      : $notDefined\n')
    ..write('  ASMJIT_NO_INTROSPECTION: $notDefined\n')
    ..write('  ASMJIT_NO_BUILDER      : $notDefined\n')
    ..write('  ASMJIT_NO_COMPILER     : $notDefined\n')
    ..write('  ASMJIT_NO_UJIT         : $notDefined\n')
    ..write('\n');
}

/// The names of the `CpuHints` bits (`print_cpu_info()`).
const cpuHintNames = [
  'VecMaskedOps8',
  'VecMaskedOps16',
  'VecMaskedOps32',
  'VecMaskedOps64',
  'VecFastIntMul32',
  'VecFastIntMul64',
  'VecFastGather',
  'VecMaskedStore',
];

/// `print_cpu_info()` of [cpu] (`CpuInfo::host()` by default).
void printCpuInfo(StringSink out, [CpuInfo? cpu]) {
  cpu ??= CpuInfo.host();
  String hex(int v) =>
      '0x${v.toRadixString(16).toUpperCase().padLeft(8, '0')} ($v)';

  // CPU Information
  // ---------------

  out
    ..write('CPU Info:\n')
    ..write('  Vendor                  : ${cpu.vendor}\n')
    ..write('  Brand                   : ${cpu.brand}\n')
    ..write('  Model ID                : ${hex(cpu.modelId)}\n')
    ..write('  Brand ID                : ${hex(cpu.brandId)}\n')
    ..write('  Family ID               : ${hex(cpu.familyId)}\n')
    ..write('  Stepping                : ${cpu.stepping}\n')
    ..write('  Processor Type          : ${cpu.processorType}\n')
    ..write('  Max logical Processors  : ${cpu.maxLogicalProcessors}\n')
    ..write('  Cache-Line Size         : ${cpu.cacheLineSize}\n')
    ..write('  HW-Thread Count         : ${cpu.hwThreadCount}\n')
    ..write('\n');

  // CPU Features
  // ------------

  // `Formatter.formatFeature()` knows the x86 and ARM features (there is no
  // detection elsewhere).
  out.write('CPU Features:\n');
  if (cpu.arch.isX86Family || cpu.arch.isArmFamily) {
    for (final id in cpu.features.ids) {
      final sb = StringBuffer();
      Formatter.formatFeature(sb, cpu.arch, id);
      out.write('  $sb\n');
    }
  }
  out.write('\n');

  // CPU Hints
  // ---------

  out.write('CPU Hints:\n');
  for (var i = 0; i < cpuHintNames.length; i++) {
    if ((cpu.hints & (1 << i)) != 0) out.write('  ${cpuHintNames[i]}\n');
  }
  out.write('\n');
}

/// `printf("%*.*f")`-like formatting: [value] with [decimals] digits after
/// the point, right-aligned to [width].
String fmtF(double value, int width, int decimals) =>
    value.toStringAsFixed(decimals).padLeft(width);
