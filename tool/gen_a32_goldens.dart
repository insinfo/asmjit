// Generates the AArch32 (A32) encoding goldens with LLVM as the oracle:
//
//   test/data/a32_encoding.txt          per A32 form: the first cases
//                                       (text, LLVM bytes, LLVM's text when
//                                       it differs) and a hash of all cases
//   test/data/a32_encoding.unsupported  cases LLVM rejects (with its error)
//   test/data/a32_programs.txt          the programs of
//                                       test/support/a32_programs.dart
//                                       (labels, branches, literal pools)
//                                       assembled by LLVM from the port's log
//
// The cases come from test/support/a32_cases.dart (every form of
// lib/src/asmjit/arm32/a32_inst_db.g.dart, operands at the encoding limits
// and random ones). Each case is the port's formatter text; llvm-mc
// assembles it and its bytes are what the test expects from the port's
// encoder. A case LLVM rejects for ARMv8.6-A is retried for ARMv7-A (the
// instructions ARMv8 removed); if both reject it, it is listed in the
// unsupported file and excluded.
//
// The programs are assembled to an ELF object; the branches LLVM leaves to
// the linker (R_ARM_CALL / R_ARM_JUMP24 to local labels) are resolved here
// as a linker does (S - P - 8, the implicit addend of the instruction).
//
// Requires llvm-mc, llvm-objcopy, llvm-nm and llvm-readobj (Homebrew:
// `brew install llvm`, keg-only at /opt/homebrew/opt/llvm/bin).
//
// Usage: dart run tool/gen_a32_goldens.dart [path/to/llvm-mc]
import 'dart:io';

import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/asmjit/arm32/a32_inst_db.g.dart';

import '../test/support/a32_cases.dart';
import '../test/support/a32_programs.dart';

const _triples = [
  (
    'armv8.6a-none-eabi',
    '+neon,+fp-armv8,+fullfp16,+fp16fml,+dotprod,+i8mm,+bf16,+crc,+aes,'
        '+sha2,+ras,+sb,+mp,+virtualization,+trustzone,+hwdiv-arm,+clrbhb'
  ),
  ('armv7a-none-eabi', '+neon,+vfp4,+mp,+virtualization,+trustzone,+hwdiv-arm'),
];

class _LlvmResult {
  final String? text;
  final String? bytes;
  final String? error;
  _LlvmResult({this.text, this.bytes, this.error});
}

String _llvmMc() {
  for (final p in [
    '/opt/homebrew/opt/llvm/bin/llvm-mc',
    '/usr/local/opt/llvm/bin/llvm-mc',
    'llvm-mc',
  ]) {
    if (p == 'llvm-mc' || File(p).existsSync()) return p;
  }
  return 'llvm-mc';
}

/// Assembles [lines] with llvm-mc for [triple]; one result per line. llvm-mc
/// crashes on a few inputs (an assertion in the ARM asm parser): the lines
/// are then assembled in halves down to the line that crashes it.
List<_LlvmResult> _assemble(
    String llvmMc, List<String> lines, String triple, String attrs) {
  final r = _assembleOnce(llvmMc, lines, triple, attrs);
  if (r != null) return r;
  if (lines.length == 1) return [_LlvmResult(error: 'llvm-mc crashed')];
  final half = lines.length ~/ 2;
  return [
    ..._assemble(llvmMc, lines.sublist(0, half), triple, attrs),
    ..._assemble(llvmMc, lines.sublist(half), triple, attrs),
  ];
}

List<_LlvmResult>? _assembleOnce(
    String llvmMc, List<String> lines, String triple, String attrs) {
  final dir = Directory.systemTemp.createTempSync('a32_goldens');
  try {
    final src = File('${dir.path}/in.s')
      ..writeAsStringSync('${lines.join('\n')}\n');
    final r = Process.runSync(llvmMc, [
      '-triple=$triple',
      '-mattr=$attrs',
      '-show-encoding',
      src.path,
    ]);
    if ((r.stderr as String).contains('Stack dump')) return null;
    final errors = <int, String>{};
    final errRe = RegExp(r'^.*in\.s:(\d+):\d+: error: (.*)$');
    for (final l in (r.stderr as String).split('\n')) {
      final m = errRe.firstMatch(l);
      if (m != null) errors.putIfAbsent(int.parse(m[1]!) - 1, () => m[2]!);
    }
    final outs = <(String, String)>[];
    final encRe = RegExp(r'^\s*(.*?)\s*@ encoding: \[(.*)\]\s*$');
    for (final l in (r.stdout as String).split('\n')) {
      final m = encRe.firstMatch(l);
      if (m == null) continue;
      final text = m[1]!.replaceAll('\t', ' ').replaceAll(RegExp(r' +'), ' ');
      final bytes = m[2]!
          .split(',')
          .map((b) => b.trim().replaceFirst('0x', '').padLeft(2, '0'))
          .join();
      outs.add((text, bytes));
    }
    final results = <_LlvmResult>[];
    var k = 0;
    for (var i = 0; i < lines.length; i++) {
      if (errors.containsKey(i)) {
        results.add(_LlvmResult(error: errors[i]));
      } else if (k < outs.length) {
        final (text, bytes) = outs[k++];
        results.add(_LlvmResult(text: text, bytes: bytes));
      } else {
        results.add(_LlvmResult(error: 'no output'));
      }
    }
    if (k != outs.length) {
      throw StateError('llvm-mc output mismatch ($k of ${outs.length})');
    }
    return results;
  } finally {
    if (Platform.environment['A32_KEEP'] == null) {
      dir.deleteSync(recursive: true);
    } else {
      stdout.writeln('kept ${dir.path}');
    }
  }
}

/// Disassembles [words] (little-endian hex) with llvm-mc; null entries are
/// the ones it does not decode. Returns null if the output cannot be
/// mapped to the input.
List<String?>? _disassemble(String llvmMc, List<String> words) {
  final dir = Directory.systemTemp.createTempSync('a32_disasm');
  try {
    final src = File('${dir.path}/in.txt')
      ..writeAsStringSync(words.map((w) {
        return [
          for (var i = 0; i < w.length; i += 2) '0x${w.substring(i, i + 2)}'
        ].join(' ');
      }).join('\n'));
    final r = Process.runSync(llvmMc, [
      '-disassemble',
      '-triple=${_triples[0].$1}',
      '-mattr=${_triples[0].$2}',
      src.path,
    ]);
    final bad = <int>{};
    final errRe = RegExp(r'^.*in\.txt:(\d+):\d+: warning: invalid instruction');
    for (final l in (r.stderr as String).split('\n')) {
      final m = errRe.firstMatch(l);
      if (m != null) bad.add(int.parse(m[1]!) - 1);
    }
    final texts = [
      for (final l in (r.stdout as String).split('\n'))
        if (l.startsWith('\t') && !l.trimLeft().startsWith('.'))
          l.trim().replaceAll('\t', ' ').replaceAll(RegExp(r' +'), ' ')
    ];
    if (texts.length + bad.length != words.length) return null;
    var k = 0;
    return [
      for (var i = 0; i < words.length; i++)
        if (bad.contains(i)) null else texts[k++]
    ];
  } finally {
    dir.deleteSync(recursive: true);
  }
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Assembles the log [text] of a program with LLVM; returns the bytes of
/// `.text` or an error.
(String?, String?) _assembleProgram(String llvmMc, String text) {
  final bin = File(llvmMc).parent.path;
  String tool(String name) =>
      File('$bin/$name').existsSync() ? '$bin/$name' : name;
  final dir = Directory.systemTemp.createTempSync('a32_program');
  try {
    // The log's alignment directive is `align N` (code alignment, NOPs).
    final src = text
        .split('\n')
        .map((l) => l.startsWith('align ') ? '.balign ${l.substring(6)}' : l)
        .join('\n');
    File('${dir.path}/p.s').writeAsStringSync(src);
    final mc = Process.runSync(llvmMc, [
      '-triple=${_triples[0].$1}',
      '-mattr=${_triples[0].$2}',
      '-filetype=obj',
      '-o',
      '${dir.path}/p.o',
      '${dir.path}/p.s',
    ]);
    if (mc.exitCode != 0) return (null, (mc.stderr as String).trim());
    Process.runSync(tool('llvm-objcopy'), [
      '-O',
      'binary',
      '--only-section=.text',
      '${dir.path}/p.o',
      '${dir.path}/p.bin',
    ]);
    final bytes = File('${dir.path}/p.bin').readAsBytesSync();
    final data = ByteData.sublistView(bytes);
    final symbols = <String, int>{};
    final nm = Process.runSync(tool('llvm-nm'), ['${dir.path}/p.o']);
    for (final l in (nm.stdout as String).split('\n')) {
      final m = RegExp(r'^([0-9a-f]+) [tT] (\S+)$').firstMatch(l.trim());
      if (m != null) symbols[m[2]!] = int.parse(m[1]!, radix: 16);
    }
    final ro = Process.runSync(tool('llvm-readobj'), ['-r', '${dir.path}/p.o']);
    for (final l in (ro.stdout as String).split('\n')) {
      final m = RegExp(r'^\s*0x([0-9A-Fa-f]+) (R_ARM_\w+) (\S+)').firstMatch(l);
      if (m == null) continue;
      final at = int.parse(m[1]!, radix: 16);
      if (m[2] != 'R_ARM_CALL' && m[2] != 'R_ARM_JUMP24') {
        return (null, 'unexpected relocation ${m[2]}');
      }
      final target = symbols[m[3]!]!;
      final insn = data.getUint32(at, Endian.little);
      final imm24 = ((target - at - 8) >> 2) & 0xFFFFFF;
      data.setUint32(at, (insn & 0xFF000000) | imm24, Endian.little);
    }
    return (_hex(bytes), null);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void _programs(String llvmMc) {
  final out = StringBuffer()
    ..writeln('# AArch32 (A32) programs (test/support/a32_programs.dart), '
        'generated by tool/gen_a32_goldens.dart; do not edit.')
    ..writeln('# Bytes of the port\'s log assembled by llvm-mc '
        '(${_triples[0].$1}).')
    ..writeln('# <name>|<bytes>');
  var ok = 0;
  for (final e in a32Programs.entries) {
    final code = CodeHolder(env: Environment.arm());
    final logger = StringLogger();
    code.setLogger(logger);
    e.value(A32Assembler(code));
    final ours = _hex(code.text.buffer.bytes);
    final (llvm, err) = _assembleProgram(llvmMc, logger.content);
    if (llvm == null) {
      stdout.writeln('PROGRAM ${e.key}: LLVM error: $err');
      continue;
    }
    if (llvm != ours) {
      stdout.writeln('PROGRAM MISMATCH ${e.key}: ours $ours llvm $llvm');
    } else {
      ok++;
    }
    out.writeln('${e.key}|$llvm');
  }
  File('test/data/a32_programs.txt').writeAsStringSync(out.toString());
  stdout.writeln('programs: $ok of ${a32Programs.length} match LLVM');
}

void main(List<String> args) {
  final llvmMc = args.isNotEmpty ? args[0] : _llvmMc();
  _programs(llvmMc);

  final all = <(int, A32Case)>[];
  for (var f = 0; f < kA32Forms.length; f++) {
    for (final c in a32CasesOf(f)) {
      all.add((f, c));
    }
  }
  stdout.writeln('${all.length} cases of ${kA32Forms.length} forms');

  final lines = [for (final (_, c) in all) c.text];
  var results = _assemble(llvmMc, lines, _triples[0].$1, _triples[0].$2);
  // Retry the rejected ones for ARMv7-A.
  final retry = [
    for (var i = 0; i < results.length; i++)
      if (results[i].error != null) i
  ];
  if (retry.isNotEmpty) {
    final r2 = _assemble(llvmMc, [for (final i in retry) lines[i]],
        _triples[1].$1, _triples[1].$2);
    results = [...results];
    for (var j = 0; j < retry.length; j++) {
      if (r2[j].error == null) results[retry[j]] = r2[j];
    }
  }

  // LLVM's text of the instructions is its disassembly of the bytes (the
  // printer of `-show-encoding` writes a few parsed operands differently).
  final disasm = _disassemble(llvmMc, [
    for (final r in results)
      if (r.bytes != null) r.bytes!
  ]);
  if (disasm != null) {
    var k = 0;
    results = [
      for (final r in results)
        if (r.bytes != null)
          _LlvmResult(text: disasm[k++] ?? r.text, bytes: r.bytes)
        else
          r
    ];
  }

  final out = StringBuffer()
    ..writeln('# AArch32 (A32) encoding goldens, generated by '
        'tool/gen_a32_goldens.dart; do not edit.')
    ..writeln('# Cases: test/support/a32_cases.dart. Bytes: llvm-mc '
        '(${_triples[0].$1}, ARMv7-A for the ones ARMv8 rejects).')
    ..writeln('# @<form> <signature> | <cases> <hash of text|bytes lines>')
    ..writeln('# <text>|<bytes>[|<LLVM text when it differs>]');
  final unsupported = StringBuffer()
    ..writeln('# A32 golden cases LLVM rejects (excluded from '
        'test/data/a32_encoding.txt); generated by tool/gen_a32_goldens.dart.')
    ..writeln('# <form>|<text>|<LLVM error>');

  var mismatches = 0;
  var textDiffs = 0;
  var accepted = 0;
  var rejected = 0;
  final mismatchReport = StringBuffer();
  final formsWithCases = <int>{};
  final formsOk = <int>{};

  var i = 0;
  for (var f = 0; f < kA32Forms.length; f++) {
    final caseLines = <String>[];
    final explicit = <String>[];
    var formMismatch = false;
    while (i < all.length && all[i].$1 == f) {
      final c = all[i].$2;
      final r = results[i];
      i++;
      if (r.error != null) {
        unsupported.writeln('$f|${c.text}|${r.error}');
        rejected++;
        continue;
      }
      accepted++;
      final ours = A32Formatter.opcodeHex(c.opcode);
      if (ours != r.bytes) {
        mismatches++;
        formMismatch = true;
        mismatchReport.writeln('MISMATCH @$f ${kA32Forms[f].signature}: '
            '${c.text}: ours $ours llvm ${r.bytes} (${r.text})');
      }
      final line = '${c.text}|${r.bytes}';
      caseLines.add(line);
      if (r.text != c.text) {
        textDiffs++;
        if (Platform.environment['A32_TEXT_REPORT'] != null) {
          stdout.writeln('TEXT @$f ${c.text} => ${r.text}');
        }
      }
      if (explicit.length < kA32ExplicitCases) {
        explicit.add(r.text == c.text ? line : '$line|${r.text}');
      }
    }
    if (caseLines.isEmpty) continue;
    formsWithCases.add(f);
    if (!formMismatch) formsOk.add(f);
    out.writeln('@$f ${kA32Forms[f].signature} | ${caseLines.length} '
        '${a32HashLines(caseLines)}');
    for (final l in explicit) {
      out.writeln(l);
    }
  }

  File('test/data/a32_encoding.txt').writeAsStringSync(out.toString());
  File('test/data/a32_encoding.unsupported')
      .writeAsStringSync(unsupported.toString());
  stdout.write(mismatchReport);
  stdout.writeln('accepted by LLVM: $accepted, rejected: $rejected, '
      'byte mismatches: $mismatches, text differences: $textDiffs');
  stdout.writeln('forms with LLVM-validated cases: ${formsWithCases.length} '
      'of ${kA32Forms.length} (${formsOk.length} without mismatches)');
}
