// Text logged by upstream asmjit for every case of the assembler goldens
// (test/data/asmjit_assembler_{x64,x86,a64}.txt), recorded with a
// StringLogger by tool/upstream_formatter and stored in
// test/data/asmjit_formatter_<arch>.txt by tool/gen_formatter_goldens.dart.
//
// Every case is emitted by the port's assembler with a StringLogger attached,
// once with FormatFlags.kNone and once with kMachineCode | kExplainImms |
// kShowAliases | kHexImms | kHexOffsets, and the logged line must be the one
// upstream logs. Cases listed in test/data/asmjit_formatter_<arch>.unsupported
// are a ratchet as in test/support/asm_goldens.dart (rewrite the list with
// `UPDATE_GOLDENS=1 dart test <this file>`).
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/a64_goldens.dart';
import '../support/x86_goldens.dart';

const _allFlags = FormatFlags.kMachineCode |
    FormatFlags.kExplainImms |
    FormatFlags.kShowAliases |
    FormatFlags.kHexImms |
    FormatFlags.kHexOffsets;

String _unescape(String s) => s.replaceAllMapped(
    RegExp(r'\\(.)'),
    (m) => switch (m[1]) {
          'n' => '\n',
          't' => '\t',
          _ => m[1]!,
        });

String _log(String arch, String expr, int flags) {
  final logger = StringLogger()..setFlags(flags);
  switch (arch) {
    case 'x64':
      assembleX86Golden(expr, Environment.x64SysV(), logger: logger);
    case 'x86':
      assembleX86Golden(expr, Environment.x86(), logger: logger);
    default:
      assembleA64Golden(expr, logger: logger);
  }
  var text = logger.data();
  while (text.endsWith('\n')) {
    text = text.substring(0, text.length - 1);
  }
  return text;
}

void _formatterGoldens(String arch) {
  final cases = [
    for (final l
        in File('test/data/asmjit_assembler_$arch.txt').readAsLinesSync())
      if (!l.startsWith('#')) l.split('\t')
  ];
  final logs = [
    for (final l
        in File('test/data/asmjit_formatter_$arch.txt').readAsLinesSync())
      if (!l.startsWith('#')) l.split('\t')
  ];
  final unsupportedFile = 'test/data/asmjit_formatter_$arch.unsupported';
  final unsupported = File(unsupportedFile).existsSync()
      ? {
          for (final l in File(unsupportedFile).readAsLinesSync())
            if (!l.startsWith('#') && l.isNotEmpty) l
        }
      : <String>{};

  String key(List<String> c) => '${c[0]}\t${c[1]}\t${c[2]}';

  // Why a case does not log what upstream logs, or null when it does.
  String? outcome(List<String> c, List<String> l) {
    try {
      final plain = _log(arch, c[2], FormatFlags.kNone);
      if (plain != _unescape(l[2])) return 'got "$plain", want "${l[2]}"';
      final full = _log(arch, c[2], _allFlags);
      if (full != _unescape(l[3])) return 'got "$full", want "${l[3]}"';
      return null;
    } catch (e) {
      return 'error: ${e.toString().split('\n').first}';
    }
  }

  test('$arch: data files agree', () {
    expect(logs.length, cases.length);
    for (var i = 0; i < cases.length; i++) {
      expect([logs[i][0], logs[i][1]], [cases[i][0], cases[i][1]],
          reason: 'case #$i');
    }
  });
  if (logs.length != cases.length) return;

  if (Platform.environment['UPDATE_GOLDENS'] == '1') {
    test('update $unsupportedFile', () {
      final failing = <String>[];
      for (var i = 0; i < cases.length; i++) {
        if (outcome(cases[i], logs[i]) != null) failing.add(key(cases[i]));
      }
      final file = File(unsupportedFile);
      // Keeps the comments of an existing list (they say why cases fail).
      final header = file.existsSync()
          ? [
              for (final l in file.readAsLinesSync())
                if (l.startsWith('#')) l
            ]
          : [
              '# Upstream $arch assembler cases the port does not log as '
                  'upstream yet',
              '# (see test/asmjit/asmjit_formatter_goldens_test.dart).',
            ];
      if (failing.isEmpty) {
        if (file.existsSync()) file.deleteSync();
      } else {
        file.writeAsStringSync('${[...header, ...failing].join('\n')}\n');
      }
      // ignore: avoid_print
      print('$arch: ${cases.length - failing.length} of ${cases.length} '
          'match');
    });
    return;
  }

  final groups = <String, List<int>>{};
  for (var i = 0; i < cases.length; i++) {
    (groups[cases[i][0]] ??= []).add(i);
  }
  groups.forEach((name, list) {
    test('$arch: $name', () {
      final errors = <String>[];
      for (final i in list) {
        final c = cases[i];
        final listed = unsupported.contains(key(c));
        final o = outcome(c, logs[i]);
        if (o != null && !listed) errors.add('${c[2]}: $o');
        if (o == null && listed) {
          errors.add('${c[2]} now matches; remove it from $unsupportedFile');
        }
      }
      expect(errors, isEmpty,
          reason: '${errors.length} of ${list.length}:\n'
              '${errors.take(40).join('\n')}');
    });
  });
}

void main() {
  for (final arch in ['x64', 'x86', 'a64']) {
    _formatterGoldens(arch);
  }
}
