// RISC-V 64 encoder and formatter against LLVM (llvm-mc), the reference of
// the port's RISC-V backend: upstream asmjit has no RISC-V backend.
// test/data/rv64_goldens.txt, rv64_li.txt and rv64_programs.txt come from
// tool/gen_rv64_goldens.dart.
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;
import 'package:test/test.dart';

import '../support/rv_asm.dart';

const _env = Environment(arch: Arch.riscv64);

class _Golden {
  final String input;
  final String? llvmText;
  final String? bytes;
  final String? bytesC;
  _Golden(this.input, this.llvmText, this.bytes, this.bytesC);
  bool get rejected => llvmText == null;
}

List<_Golden> _readGoldens() => [
      for (final l in File('test/data/rv64_goldens.txt').readAsLinesSync())
        if (l.isNotEmpty && !l.startsWith('#'))
          switch (l.split('\t')) {
            [final input, '!'] => _Golden(input, null, null, null),
            [final input, final text, final bytes, final bytesC] =>
              _Golden(input, text, bytes, bytesC == '-' ? null : bytesC),
            _ => throw FormatException('bad golden', l),
          }
    ];

/// The operands of [ops] with the pc-relative targets (offsets in the
/// goldens) turned into the absolute addresses `emit()` takes, for an
/// instruction at [pc] of a code holder based at 0.
List<Object> _absolute(int instId, List<Object> ops, int pc) {
  final info = rv.kRVInstDb[instId];
  final form = info.forms[rv.rvSelectForm(info, ops)];
  return [
    for (final (i, o) in ops.indexed)
      form.ops[i].kind == rv.RVOpKind.kRel && o is int ? pc + o : o
  ];
}

String _format(int instId, List<Object> ops) {
  final sb = StringBuffer();
  rv.RVFormatter.formatInstruction(sb, 0, null, Arch.riscv64, instId, ops);
  return sb.toString();
}

/// Lines LLVM accepts and the port rejects (documented in the file).
Set<String> _readUnsupported() => {
      for (final l
          in File('test/data/rv64_goldens.unsupported').readAsLinesSync())
        if (l.isNotEmpty && !l.startsWith('#')) l
    };

/// Whether an operand of [instId] [ops] is a pc-relative address (which
/// `validate()` cannot check without the address of the instruction).
bool _hasAddressTarget(int instId, List<Object> ops) {
  final info = rv.kRVInstDb[instId];
  final form = info.forms[rv.rvSelectForm(info, ops)];
  return [
    for (final (i, o) in ops.indexed)
      if (form.ops[i].kind == rv.RVOpKind.kRel && o is int) o
  ].isNotEmpty;
}

/// [text] with the CSR operand of [instId] written as a number replaced by
/// its riscv-opcodes name.
String _withCsrName(int instId, List<Object> ops, String text) {
  final info = rv.kRVInstDb[instId];
  final form = info.forms[rv.rvSelectForm(info, ops)];
  final i = form.ops.indexWhere((s) => s.kind == rv.RVOpKind.kCsr);
  if (i < 0 || i >= ops.length) return text;
  final v = ops[i] as int;
  final name = rv.kRVCsrNames[v];
  if (name == null) return text;
  return text.replaceFirst(RegExp('(?<=[ ,])$v(?=,|\$)'), name);
}

void main() {
  final goldens = _readGoldens();
  final unsupported = _readUnsupported();

  group('RV64 instructions (llvm-mc)', () {
    test('the goldens cover every instruction', () {
      final names = {for (final g in goldens) g.input.split(' ').first};
      for (final info in rv.kRVInstDb) {
        if (info.isMacro) continue;
        expect(names, contains(info.name));
      }
      expect(goldens.where((g) => !g.rejected).length, greaterThan(3000));
      final inputs = {for (final g in goldens) g.input};
      for (final l in unsupported) {
        expect(inputs, contains(l), reason: 'rv64_goldens.unsupported');
      }
    });

    for (final optimizeForSize in [false, true]) {
      test(
          optimizeForSize
              ? 'bytes with kOptimizeForSize (LLVM +c)'
              : 'bytes of the accepted instructions', () {
        final code = CodeHolder(env: _env, baseAddress: 0);
        final a = rv.RV64Assembler(code);
        if (optimizeForSize) {
          a.encodingOptions |= EncodingOptions.kOptimizeForSize;
        }
        final failures = <String>[];
        var checked = 0;
        for (final g in goldens) {
          if (g.rejected) continue;
          final expected = optimizeForSize ? g.bytesC : g.bytes;
          if (expected == null) continue;
          final (id, ops) = parseRVInst(g.input);
          final start = code.text.buffer.length;
          final listed = unsupported.contains(g.input);
          try {
            a.emit(id, _absolute(id, ops, start));
          } on AsmJitException catch (e) {
            if (!listed) failures.add('${g.input}: ${e.message}');
            continue;
          }
          if (listed) {
            failures.add('${g.input}: emitted, remove it from '
                'rv64_goldens.unsupported');
            continue;
          }
          final got = hexOf(code.text.buffer.bytes.sublist(start));
          if (got != expected) {
            failures.add('${g.input}: $got, LLVM $expected');
          }
          checked++;
        }
        expect(failures, isEmpty,
            reason: '${failures.length} failures:\n'
                '${failures.take(40).join('\n')}');
        expect(checked, greaterThan(3000));
      });
    }

    test('operands LLVM rejects are rejected', () {
      final code = CodeHolder(env: _env, baseAddress: 0);
      final a = rv.RV64Assembler(code);
      final failures = <String>[];
      var checked = 0;
      for (final g in goldens) {
        if (!g.rejected) continue;
        final (id, ops) = parseRVInst(g.input);
        final abs = _absolute(id, ops, code.text.buffer.length);
        if (!_hasAddressTarget(id, ops) &&
            rv.rvValidate(id, abs) == AsmJitError.ok) {
          failures.add('${g.input}: validate() accepts it');
        }
        try {
          a.emit(id, abs);
          failures.add('${g.input}: emitted');
        } on AsmJitException {
          checked++;
        }
      }
      expect(failures, isEmpty,
          reason: '${failures.length} failures:\n'
              '${failures.take(40).join('\n')}');
      expect(checked, greaterThan(300));
    });

    test('validate() accepts the accepted instructions', () {
      final failures = <String>[];
      for (final g in goldens) {
        if (g.rejected || unsupported.contains(g.input)) continue;
        final (id, ops) = parseRVInst(g.input);
        final err = rv.rvValidate(id, ops);
        if (err != AsmJitError.ok) failures.add('${g.input}: $err');
      }
      expect(failures, isEmpty, reason: failures.take(40).join('\n'));
    });

    test('formatter text (llvm-mc -M no-aliases)', () {
      final failures = <String>[];
      for (final g in goldens) {
        if (unsupported.contains(g.input)) continue;
        final (id, ops) = parseRVInst(g.input);
        // Aliases are printed as written, the instructions as LLVM prints
        // them.
        var expected =
            g.rejected || rv.kRVInstDb[id].isPseudo ? g.input : g.llvmText!;
        // LLVM names only the CSRs of the extensions it implements; the
        // port names every CSR of riscv-opcodes (csrs.csv).
        expected = _withCsrName(id, ops, expected);
        final got = _format(id, ops);
        if (got != expected) failures.add('$got, expected $expected');
      }
      expect(failures, isEmpty, reason: failures.take(40).join('\n'));
    });

    test('instruction names', () {
      for (final (id, info) in rv.kRVInstDb.indexed) {
        expect(rv.rvStringToInstId(info.name), id);
        expect(InstAPI.stringToInstId(Arch.riscv64, info.name), id);
        expect(rv.rvInstIdToString(id), info.name);
      }
      expect(rv.rvStringToInstId('fadd.d'), rv.RVInstId.kFadd_d);
      expect(rv.rvStringToInstId('nope'), InstAPI.kIdNone);
    });
  });

  group('RV64 li (llvm-mc)', () {
    final lines = [
      for (final l in File('test/data/rv64_li.txt').readAsLinesSync())
        if (l.isNotEmpty && !l.startsWith('#')) l.split('\t')
    ];
    for (final optimizeForSize in [false, true]) {
      test(optimizeForSize ? 'with kOptimizeForSize (LLVM +c)' : 'sequences',
          () {
        final failures = <String>[];
        for (final [rd, imm, bytes, bytesC] in lines) {
          final code = CodeHolder(env: _env);
          final a = rv.RV64Assembler(code);
          if (optimizeForSize) {
            a.encodingOptions |= EncodingOptions.kOptimizeForSize;
          }
          final (id, ops) = parseRVInst('li $rd, $imm');
          a.emit(id, ops);
          final got = hexOf(code.text.buffer.bytes);
          final expected = optimizeForSize ? bytesC : bytes;
          if (got != expected)
            failures.add('li $rd, $imm: $got, LLVM $expected');
        }
        expect(failures, isEmpty, reason: failures.take(40).join('\n'));
        expect(lines.length, greaterThan(500));
      });
    }
  });

  group('RV64 programs with labels (llvm-mc)', () {
    final programs = <(String, List<String>, String)>[];
    String? name;
    var body = <String>[];
    for (final l in File('test/data/rv64_programs.txt').readAsLinesSync()) {
      if (l.startsWith('#')) continue;
      if (l.startsWith('@program ')) {
        name = l.substring(9);
        body = [];
      } else if (l.startsWith('@expect ')) {
        programs.add((name!, body, l.substring(8)));
      } else {
        body.add(l);
      }
    }

    for (final (name, lines, expected) in programs) {
      test(name, () {
        final code = CodeHolder(env: _env);
        final a = rv.RV64Assembler(code);
        final labels = <String, Label>{};
        List<int> assemble() {
          for (final line in lines) {
            if (line.endsWith(':')) {
              a.bind(labels.putIfAbsent(
                  line.substring(0, line.length - 1), a.newLabel));
            } else if (line.startsWith('.zero ')) {
              a.embed(List.filled(int.parse(line.substring(6)), 0));
            } else if (line.startsWith('.p2align ')) {
              a.align(AlignMode.code, 1 << int.parse(line.substring(9)));
            } else {
              final (id, ops) =
                  parseRVInst(line, labels: labels, newLabel: a.newLabel);
              a.emit(id, ops);
            }
          }
          return code.finalize().textBytes;
        }

        if (expected == '!') {
          expect(assemble, throwsA(isA<AsmJitException>()));
          return;
        }
        final bytes = assemble();
        if (expected.startsWith('fnv64:')) {
          final [_, hash, size] = expected.split(':');
          expect(bytes.length, int.parse(size));
          expect(fnv64Hex(bytes), hash);
        } else {
          expect(hexOf(bytes), expected);
        }
      });
    }
  });
}
