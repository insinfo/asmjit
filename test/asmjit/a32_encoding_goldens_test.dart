// AArch32 (A32) encoding goldens against LLVM.
//
// test/data/a32_encoding.txt (tool/gen_a32_goldens.dart) holds, for every
// A32 form generated from upstream's isa_aarch32.json, the cases of
// test/support/a32_cases.dart assembled by llvm-mc: the first ones in full
// (the port's formatter text, LLVM's bytes and LLVM's disassembly when it
// differs) and a hash of all of them. Here the port re-creates the cases,
// encodes them and must produce LLVM's bytes and the recorded text. The
// cases LLVM rejects are listed in test/data/a32_encoding.unsupported (the
// pseudo instructions LLVM does not implement and the UNPREDICTABLE
// operand combinations the database allows).
import 'dart:io';

import 'package:asmjit/src/asmjit/arm32/a32_formatter.dart';
import 'package:asmjit/src/asmjit/arm32/a32_inst_db.g.dart';
import 'package:test/test.dart';

import '../support/a32_cases.dart';

class _FormGolden {
  final int form;
  final String signature;
  final int count;
  final String hash;
  final explicit = <List<String>>[];
  _FormGolden(this.form, this.signature, this.count, this.hash);
}

void main() {
  final goldens = <int, _FormGolden>{};
  _FormGolden? current;
  for (final line in File('test/data/a32_encoding.txt').readAsLinesSync()) {
    if (line.startsWith('#') || line.isEmpty) continue;
    if (line.startsWith('@')) {
      final m = RegExp(r'^@(\d+) (.*) \| (\d+) ([0-9a-f]+)$').firstMatch(line)!;
      current = _FormGolden(int.parse(m[1]!), m[2]!, int.parse(m[3]!), m[4]!);
      goldens[current.form] = current;
    } else {
      current!.explicit.add(line.split('|'));
    }
  }

  final unsupported = <int, Set<String>>{};
  for (final line
      in File('test/data/a32_encoding.unsupported').readAsLinesSync()) {
    if (line.startsWith('#') || line.isEmpty) continue;
    final parts = line.split('|');
    unsupported.putIfAbsent(int.parse(parts[0]), () => {}).add(parts[1]);
  }

  test('every A32 form has LLVM-validated cases or is documented', () {
    final missing = <String>[];
    for (var f = 0; f < kA32Forms.length; f++) {
      if (goldens.containsKey(f)) continue;
      final cases = a32CasesOf(f);
      final rejected = unsupported[f] ?? const <String>{};
      if (cases.isEmpty || cases.any((c) => !rejected.contains(c.text))) {
        missing.add('@$f ${kA32Forms[f].signature}');
      }
    }
    expect(missing, isEmpty);
    // The forms whose every case LLVM rejects (pseudo instructions LLVM
    // does not implement, documented in the unsupported file).
    expect(kA32Forms.length - goldens.length, lessThanOrEqualTo(15));
  });

  group('A32 encodings match LLVM', () {
    for (final g in goldens.values) {
      test('@${g.form} ${g.signature}', () {
        expect(kA32Forms[g.form].signature, g.signature,
            reason: 'forms changed: rerun tool/gen_a32_goldens.dart');
        final rejected = unsupported[g.form] ?? const <String>{};
        final cases = [
          for (final c in a32CasesOf(g.form))
            if (!rejected.contains(c.text)) c
        ];
        for (var i = 0; i < g.explicit.length; i++) {
          final e = g.explicit[i];
          expect(cases[i].text, e[0]);
          expect(A32Formatter.opcodeHex(cases[i].opcode), e[1], reason: e[0]);
        }
        expect(cases.length, g.count);
        expect(a32HashLines(cases.map((c) => c.line)), g.hash,
            reason: 'bytes or texts differ from LLVM');
      });
    }
  });
}
