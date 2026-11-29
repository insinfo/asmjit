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

/// `printf("%*.*f")`-like formatting: [value] with [decimals] digits after
/// the point, right-aligned to [width].
String fmtF(double value, int width, int decimals) =>
    value.toStringAsFixed(decimals).padLeft(width);
