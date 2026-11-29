// Port of the code generators of upstream asmjit-testing/bench/
// asmjit_bench_codegen_x86.cpp and asmjit_bench_codegen_a64.cpp (and
// generate_sse_alpha_blend() of asmjit-testing/tests/asmjit_test_misc.h):
// essentially every instruction emitted through the typed instruction API
// of the Assembler, the Builder (finalized to an assembler) and the
// Compiler. The instruction sequences are translated from the C++ by
// tool/convert_bench_codegen.dart (test/support/bench_codegen_*.g.dart);
// the drivers, which pick the registers by emitter, are ported by hand
// (test/support/bench_codegen_drivers.dart).
//
// The machine code must match upstream byte for byte
// (test/data/asmjit_bench_codegen.txt, written by tool/upstream_codegen):
// the Assembler and the Builder must produce the Assembler bytes of
// upstream, the Compiler the Compiler bytes. What does not match yet is
// listed in test/data/asmjit_bench_codegen.unsupported, a ratchet (a listed
// case that starts matching fails until it is removed); rewrite it with
// `UPDATE_GOLDENS=1 dart test test/asmjit/asmjit_bench_codegen_test.dart`
// (`GOLDENS_REPORT=<file>` writes why each case fails).
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/asm_goldens.dart' show GoldenUnsupported;
import '../support/bench_codegen_drivers.dart';

// =============================================================================
// Test
// =============================================================================

/// `Environment(arch)` of upstream (no platform: SysV for X64).
Environment _env(String arch) => switch (arch) {
      'x86' => Environment.x86(),
      'x64' => Environment.x64SysV(),
      _ => const Environment(arch: Arch.aarch64),
    };

String _hexOf(CodeHolder code) {
  code.resolveLabelFixups();
  final bytes = Uint8List(code.codeSize);
  code.copyFlattenedData(bytes);
  return bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();
}

/// The bytes [emitter] ('Assembler', 'Builder', 'Compiler', with
/// '+PrologEpilog') produces for [gen] on [arch], as upstream's bench()
/// does: a new code holder, the generator and `finalize()`.
String _run(String arch, String emitter, void Function(Object e, bool pe) gen) {
  final code = CodeHolder(env: _env(arch));
  final pe = emitter.endsWith('+PrologEpilog');
  final kind = emitter.split('+').first;
  final isA64 = arch == 'a64';
  switch (kind) {
    case 'Assembler':
      gen(isA64 ? A64Assembler(code) : X86Assembler(code), pe);
    case 'Builder':
      if (isA64) {
        final cc = A64Builder(code);
        gen(cc, pe);
        cc.finalize();
      } else {
        final cc = X86Builder(code);
        gen(cc, pe);
        cc.finalize();
      }
    case 'Compiler':
      if (isA64) {
        final cc = A64Compiler(env: code.env, labelManager: code.labelManager);
        gen(cc, true);
        cc.finalize();
        cc.serializeToAssembler(A64Assembler(code));
      } else {
        final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
        gen(cc, true);
        cc.finalize();
        cc.serializeToAssembler(X86Assembler(code));
      }
  }
  return _hexOf(code);
}

final _x86Tests = <String, void Function(Object e, bool pe)>{
  'EmptyFunction': generateEmptyFunction,
  for (final n in [4, 16, 32, 64])
    'NOpsSequence$n': (e, pe) => generateNOpsSequence(e, n, pe),
  'GpSequenceReg': (e, pe) => generateGpSequence(e, InstForm.kReg, pe),
  'GpSequenceMem': (e, pe) => generateGpSequence(e, InstForm.kMem, pe),
  'SseSequenceReg': (e, pe) => generateSseSequence(e, InstForm.kReg, pe),
  'SseSequenceMem': (e, pe) => generateSseSequence(e, InstForm.kMem, pe),
  'AvxSequenceReg': (e, pe) => generateAvxSequence(e, InstForm.kReg, pe),
  'AvxSequenceMem': (e, pe) => generateAvxSequence(e, InstForm.kMem, pe),
  'Avx512SequenceReg': (e, pe) => generateAvx512Sequence(e, InstForm.kReg, pe),
  'Avx512SequenceMem': (e, pe) => generateAvx512Sequence(e, InstForm.kMem, pe),
  'SseAlphaBlend': generateSseAlphaBlend,
};

const _emitters = [
  'Assembler',
  'Builder',
  'Assembler+PrologEpilog',
  'Builder+PrologEpilog',
  'Compiler',
];

void main() {
  const dataFile = 'test/data/asmjit_bench_codegen.txt';
  const unsupportedFile = 'test/data/asmjit_bench_codegen.unsupported';
  final expected = <String, String>{
    for (final l in File(dataFile).readAsLinesSync())
      if (!l.startsWith('#'))
        l.substring(0, l.lastIndexOf(';')): l.substring(l.lastIndexOf(';') + 1)
  };
  final unsupported = File(unsupportedFile).existsSync()
      ? {
          for (final l in File(unsupportedFile).readAsLinesSync())
            if (!l.startsWith('#') && l.isNotEmpty) l
        }
      : <String>{};

  final cases = <(String, String, String, void Function(Object, bool))>[
    for (final arch in ['x86', 'x64'])
      for (final t in _x86Tests.entries)
        for (final e in _emitters) (arch, t.key, e, t.value),
    for (final e in _emitters) ('a64', 'GpSequence', e, generateA64GpSequence),
  ];

  // Why a case does not match upstream, or null when it does. The Builder
  // must produce the bytes of upstream's Assembler (upstream checks it too).
  String? outcome((String, String, String, void Function(Object, bool)) c) {
    final (arch, name, emitter, gen) = c;
    final ref = emitter.replaceFirst('Builder', 'Assembler');
    final want = expected['$arch;$name;$ref'];
    if (want == null) return 'no upstream data';
    try {
      final got = _run(arch, emitter, gen);
      if (got == want) return null;
      var i = 0;
      while (i < got.length && i < want.length && got[i] == want[i]) {
        i++;
      }
      return 'differs at byte ${i ~/ 2} of ${want.length ~/ 2} '
          '(got ${got.length ~/ 2} bytes)';
    } on GoldenUnsupported catch (e) {
      return 'unsupported: $e';
    } catch (e) {
      return 'error: ${e.toString().split('\n').first}';
    }
  }

  String key((String, String, String, Object) c) => '${c.$1};${c.$2};${c.$3}';

  if (Platform.environment['UPDATE_GOLDENS'] == '1') {
    test('update $unsupportedFile', () {
      final failing = <String>[];
      final report = StringBuffer();
      for (final c in cases) {
        final o = outcome(c);
        if (o == null) continue;
        failing.add(key(c));
        report.writeln('${key(c)}\t$o');
      }
      File(unsupportedFile).writeAsStringSync([
            '# Upstream code generator outputs the port does not match yet',
            '# (see test/asmjit/asmjit_bench_codegen_test.dart).',
            ...failing,
          ].join('\n') +
          '\n');
      final reportPath = Platform.environment['GOLDENS_REPORT'];
      if (reportPath != null) File(reportPath).writeAsStringSync('$report');
      // ignore: avoid_print
      print('${cases.length - failing.length} of ${cases.length} match');
    });
    return;
  }

  for (final c in cases) {
    test(key(c), () {
      final listed = unsupported.contains(key(c));
      final o = outcome(c);
      if (o != null && !listed) fail(o);
      if (o == null && listed) {
        fail('${key(c)} now matches; remove it from $unsupportedFile');
      }
    });
  }
}
