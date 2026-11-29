// What upstream asmtk encodes for every instruction text upstream asmjit
// logs for its assembler tests (both logs of
// test/data/asmjit_formatter_{x64,x86}.txt) and for the hand-written texts of
// test/data/asmtk_extra_texts.txt, recorded by tool/upstream_asmtk
// and stored in test/data/asmtk_goldens_<arch>.txt by
// tool/gen_asmtk_goldens.dart.
//
// Every text is parsed by the port's AsmParser into a fresh x86 assembler of
// the same architecture (only encoded, never run, so on any host) and the
// .text bytes, or the error, must be upstream's. Texts listed in
// test/data/asmtk_goldens_<arch>.unsupported are a ratchet as in
// test/support/asm_goldens.dart (rewrite the list with
// `UPDATE_GOLDENS=1 dart test <this file>`).
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/asmtk.dart';
import 'package:test/test.dart';

/// The upstream error name of [err] (`DebugUtils::error_as_string()`).
String errorName(AsmJitError err) =>
    err.name.substring(0, 1).toUpperCase() + err.name.substring(1);

String hex(List<int> bytes) => [
      for (final b in bytes) b.toRadixString(16).padLeft(2, '0')
    ].join().toUpperCase();

/// What asmtk gives for [text]: the hex of the .text section or
/// `!<error>`.
String parseResult(String text, Environment env) {
  final code = CodeHolder(env: env);
  final err = AsmParser(X86Assembler(code)).parse(text);
  if (err != AsmJitError.ok) return '!${errorName(err)}';
  return hex(code.text.buffer.bytes);
}

void _goldens(String arch) {
  final env = arch == 'x64' ? Environment.x64SysV() : Environment.x86();
  final cases = [
    for (final l in File('test/data/asmtk_goldens_$arch.txt').readAsLinesSync())
      // The result follows the last tab (a text can contain tabs).
      if (!l.startsWith('#'))
        [
          l.substring(0, l.lastIndexOf('\t')),
          l.substring(l.lastIndexOf('\t') + 1)
        ]
  ];
  final unsupportedFile = 'test/data/asmtk_goldens_$arch.unsupported';
  final unsupported = File(unsupportedFile).existsSync()
      ? {
          for (final l in File(unsupportedFile).readAsLinesSync())
            if (!l.startsWith('#') && l.isNotEmpty) l
        }
      : <String>{};

  // Why a text does not give upstream's result, or null when it does.
  String? outcome(List<String> c) {
    try {
      final got = parseResult(c[0], env);
      return got == c[1] ? null : 'got $got, want ${c[1]}';
    } catch (e) {
      return 'error: ${e.toString().split('\n').first}';
    }
  }

  if (Platform.environment['UPDATE_GOLDENS'] == '1') {
    test('update $unsupportedFile', () {
      final failing = [
        for (final c in cases)
          if (outcome(c) != null) c[0]
      ];
      final file = File(unsupportedFile);
      // Keeps the comments of an existing list (they say why texts fail).
      final header = file.existsSync()
          ? [
              for (final l in file.readAsLinesSync())
                if (l.startsWith('#')) l
            ]
          : [
              '# Texts the port does not parse as upstream asmtk yet',
              '# (see test/asmtk/asmtk_goldens_test.dart).',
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

  const chunk = 2000;
  for (var start = 0; start < cases.length; start += chunk) {
    final end = start + chunk < cases.length ? start + chunk : cases.length;
    test('$arch: texts $start..${end - 1}', () {
      final errors = <String>[];
      for (var i = start; i < end; i++) {
        final c = cases[i];
        final listed = unsupported.contains(c[0]);
        final o = outcome(c);
        if (o != null && !listed) errors.add('${c[0]}: $o');
        if (o == null && listed) {
          errors.add('${c[0]} now matches; remove it from $unsupportedFile');
        }
      }
      expect(errors, isEmpty,
          reason: '${errors.length} of ${end - start}:\n'
              '${errors.take(40).join('\n')}');
    });
  }
}

void main() {
  for (final arch in ['x64', 'x86']) {
    group('asmtk goldens', () => _goldens(arch));
  }
}
