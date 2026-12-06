// Generates test/data/a32_compiler_cases.txt: the code A32Compiler
// generates for the A32 compiler test cases (test/support/
// a32_compiler_cases.dart), checked with LLVM.
//
// **No upstream counterpart** (upstream has no AArch32 backend, so there
// are no upstream logs to compare with). For each case the compiler's log
// (the instructions as the A32 formatter writes them, in the syntax of
// LLVM, with their machine code) and the bytes of the code are recorded;
// the log is assembled by llvm-mc (labels, branches, PC-relative loads and
// the jump table data included) and the resulting `.text` must be the same
// bytes. test/asmjit/a32_compiler_test.dart compares the compiler's output
// with the recorded one on every host.
//
// Requires llvm-mc and llvm-objcopy (Homebrew: `brew install llvm`).
//
// Usage: dart run tool/gen_a32_compiler_goldens.dart [path/to/llvm/bin]
import 'dart:io';

import 'package:asmjit/asmjit.dart';

import '../test/support/a32_compiler_cases.dart';
import '../test/support/upstream_compiler_cases.dart';

String _llvmBin(List<String> args) {
  if (args.isNotEmpty) return args[0];
  for (final p in ['/opt/homebrew/opt/llvm/bin', '/usr/local/opt/llvm/bin']) {
    if (File('$p/llvm-mc').existsSync()) return p;
  }
  return '';
}

/// Builds [c] and returns its log (with machine code) and its bytes.
(String, List<int>) a32CompileCase(A32CompilerCase c) {
  final code = CodeHolder(env: a32CaseEnvironment);
  final logger = StringLogger()..addFlags(FormatFlags.kMachineCode);
  code.setLogger(logger);
  final cc = A32Compiler(env: code.env, labelManager: code.labelManager)
    ..diagnosticOptions = DiagnosticOptions.kValidateAssembler |
        DiagnosticOptions.kValidateIntermediate;
  c.compile(cc, DummyCaseFunctions(base: 0x10000000));
  cc.finalize();
  cc.serializeToAssembler(A32Assembler(code));
  code.flatten();
  code.resolveCrossSectionFixups();
  return (logger.content, code.text.buffer.bytes.toList());
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// The `.text` bytes llvm-mc assembles from the [log] of a case.
List<int> _llvmAssemble(String bin, String log) {
  final lines = <String>[];
  for (final line in log.split('\n')) {
    if (line.startsWith('.section') || line.trim().isEmpty) continue;
    // Labels become assembler-local ones (`.LL1`): a call to a symbol
    // (`bl L1`) would be left to the linker as a relocation.
    lines.add(line
        .split(';')[0]
        .trimRight()
        .replaceAllMapped(RegExp(r'\bL(\d+)\b'), (m) => '.LL${m[1]}'));
  }
  final dir = Directory.systemTemp.createTempSync('a32_compiler');
  try {
    final src = File('${dir.path}/in.s')..writeAsStringSync(lines.join('\n'));
    final obj = '${dir.path}/in.o';
    final bin2 = '${dir.path}/text.bin';
    var r = Process.runSync('$bin/llvm-mc', [
      '-triple=armv7a-linux-gnueabihf',
      '-mattr=+vfp3,+neon',
      '-filetype=obj',
      '-o',
      obj,
      src.path,
    ]);
    if (r.exitCode != 0) throw StateError('llvm-mc: ${r.stderr}');
    r = Process.runSync('$bin/llvm-objcopy',
        ['-O', 'binary', '--only-section=.text', obj, bin2]);
    if (r.exitCode != 0) throw StateError('llvm-objcopy: ${r.stderr}');
    final text = File(bin2).readAsBytesSync();

    // ELF for ARM keeps the `bl`/`b` to a label as a relocation
    // (R_ARM_CALL, R_ARM_JUMP24, addend in the instruction): resolve them
    // as a linker would, with the symbol values of llvm-nm.
    final symbols = <String, int>{};
    r = Process.runSync('$bin/llvm-nm', [obj]);
    for (final line in (r.stdout as String).split('\n')) {
      final p = line.trim().split(RegExp(r'\s+'));
      if (p.length == 3) symbols[p[2]] = int.parse(p[0], radix: 16);
    }
    r = Process.runSync('$bin/llvm-objdump', ['-r', obj]);
    final relocRe = RegExp(r'^([0-9a-f]{8})\s+(R_ARM_\w+)\s+(\S+)');
    for (final line in (r.stdout as String).split('\n')) {
      final m = relocRe.firstMatch(line.trim());
      if (m == null) continue;
      final p = int.parse(m[1]!, radix: 16);
      if (m[2] != 'R_ARM_CALL' && m[2] != 'R_ARM_JUMP24') {
        throw StateError('relocation ${m[2]}');
      }
      final s = symbols[m[3]!] ?? (throw StateError('symbol ${m[3]}'));
      final insn =
          text[p] | text[p + 1] << 8 | text[p + 2] << 16 | text[p + 3] << 24;
      final a = (insn & 0xFFFFFF).toSigned(24) << 2;
      final imm = ((s + a - p) >> 2) & 0xFFFFFF;
      text[p] = imm & 0xFF;
      text[p + 1] = (imm >> 8) & 0xFF;
      text[p + 2] = (imm >> 16) & 0xFF;
    }
    return text;
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void main(List<String> args) {
  final bin = _llvmBin(args);
  final out = StringBuffer()
    ..writeln('# The code of the A32 compiler test cases '
        '(tool/gen_a32_compiler_goldens.dart);')
    ..writeln('# every case assembled by llvm-mc gives the same bytes.');
  var checked = 0;
  for (final c in a32CompilerCases) {
    final (log, bytes) = a32CompileCase(c);
    final llvm = _llvmAssemble(bin, log);
    if (_hex(llvm) != _hex(bytes)) {
      stderr.writeln('${c.name}: llvm-mc gives other bytes\n$log\n'
          'port: ${_hex(bytes)}\nllvm: ${_hex(llvm)}');
      exitCode = 1;
      continue;
    }
    checked++;
    out
      ..writeln('### ${c.name}')
      ..write(log)
      ..writeln('bytes ${_hex(bytes)}');
  }
  File('test/data/a32_compiler_cases.txt').writeAsStringSync('$out');
  stdout.writeln('wrote test/data/a32_compiler_cases.txt '
      '($checked cases, identical to llvm-mc)');
}
