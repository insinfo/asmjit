// Shared by tool/gen_compiler_logs.dart and
// test/asmjit/upstream_compiler_logs_test.dart: the configurations of the
// upstream compiler logs and their parsing/normalization.

/// The configurations of tool/upstream_compiler/compiler_logs.cpp.
const compilerLogConfigs = [
  'x86-linux',
  'x86-win',
  'x64-sysv',
  'x64-win',
  'a64-linux',
  'a64-apple',
];

/// The configurations of tool/upstream_compiler/compiler_logs.cpp run with
/// `ra-debug` (`ra-<config>`): the register allocator's debug output and
/// annotations (`DiagnosticOptions::kRAAnnotate | kRADebugAll`, as
/// upstream's test runner).
const raLogConfigs = [
  'ra-x86-linux',
  'ra-x86-win',
  'ra-x64-sysv',
  'ra-x64-win',
  'ra-a64-linux',
];

/// The configurations of tool/upstream_compiler/ujit_logs.cpp (UniCompiler
/// functions; x86-64 SysV and AArch64 Apple).
const ujitLogConfigs = ['ujit-x64-sse2', 'ujit-x64-avx2', 'ujit-a64'];

/// Splits a log file into `{test name: log}` (each case starts with
/// `=== <name>`); `#` lines before the first case are comments.
Map<String, String> parseCompilerLogs(String text) {
  final cases = <String, String>{};
  String? name;
  final sb = StringBuffer();
  void flush() {
    if (name != null) cases[name] = '$sb';
    sb.clear();
  }

  for (final line in text.split('\n')) {
    if (line.startsWith('=== ')) {
      flush();
      name = line.substring(4);
    } else if (name != null) {
      sb.writeln(line);
    }
  }
  flush();
  return {
    for (final MapEntry(:key, :value) in cases.entries)
      key:
          value.endsWith('\n\n') ? value.substring(0, value.length - 1) : value,
  };
}

final _bigInt = RegExp(r'\b(0x[0-9A-Fa-f]+|[0-9]+)\b');

/// Replaces the absolute addresses of host functions (every integer of at
/// least 2^32, decimal or hexadecimal) by `<addr>`. The padding of a line
/// with an address depends on the length of the address (the annotations
/// of `DiagnosticOptions.kRAAnnotate` and the inline comments are aligned),
/// so the runs of spaces of such a line become a single space.
String normalizeCompilerLog(String log) => log
    .replaceAllMapped(_bigInt, (m) {
      final s = m[1]!;
      final v = s.startsWith('0x')
          ? BigInt.parse(s.substring(2), radix: 16)
          : BigInt.parse(s);
      return v >= BigInt.from(0x100000000) ? '<addr>' : s;
    })
    .split('\n')
    .map((l) => l.contains('<addr>') ? l.replaceAll(RegExp(' {2,}'), ' ') : l)
    .join('\n');
