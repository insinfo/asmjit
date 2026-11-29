// Port side of tool/upstream_ujit/suite_dump.cpp: prints the final assembly
// (the logger content after register allocation) of the functions the port
// of upstream's UniCompiler test suite builds
// (test/support/upstream_unicompiler.dart: createFuncVV ... createFuncM),
// for every case of a case file, without executing them.
//
//   dart run tool/upstream_ujit/suite_listing.dart --cases <cases.txt> <arch>
//       writes the case list (x86 or a64)
//   dart run tool/upstream_ujit/suite_listing.dart <cases.txt> <profile> <width>
//       prints the port's listing (profile: the x86 profiles of
//       x86_listing.dart, or `a64`)
//
// See run_suite.py.
import 'dart:io';

import 'package:asmjit/asmjit.dart';

import '../../test/support/ujit_suite_logs.dart';

String _norm(String s) => s.replaceAll('_', '').toLowerCase();

bool _a64Only(String n) =>
    n.startsWith('srlrnd') ||
    n.startsWith('srlacc') ||
    n.startsWith('srln') ||
    n.startsWith('mulw') ||
    n.startsWith('maddw');

bool _x86Only(String n) => n.startsWith('permute');

List<String> _cases(String arch) {
  final x86 = arch == 'x86';
  final out = <String>[];
  bool skip(String n) => x86 ? _a64Only(n) : _x86Only(n);
  void add(String g, Enum op, int variation, [int imm = 0]) =>
      out.add('$g ${_norm(op.name)} $variation $imm');

  const broadcasts = {
    'broadcastu8',
    'broadcastu8z',
    'broadcastu16',
    'broadcastu16z',
    'broadcastu32',
    'broadcastu64',
    'broadcastf32',
    'broadcastf64',
  };
  for (final op in UniOpVV.values) {
    final n = _norm(op.name);
    if (skip(n)) continue;
    final nv = broadcasts.contains(n) ? 4 : 3;
    for (var v = 0; v < nv; v++) {
      add('VV', op, v);
    }
  }
  const swz4 = [0x03020100, 0x00010203, 0x02020000, 0x01000302];
  const swz2 = [0x0100, 0x0001, 0x0000, 0x0101];
  for (final op in UniOpVVI.values) {
    final n = _norm(op.name);
    if (skip(n)) continue;
    final List<int> imms;
    if (n.contains('swizzle')) {
      imms = n.contains('64x2') ? swz2 : swz4;
    } else if (n.contains('sllb') || n.contains('srlb')) {
      imms = [1, 4, 8, 15];
    } else if (n.startsWith('extractv')) {
      imms = [0, 1];
    } else {
      imms = [1, 7];
    }
    for (final imm in imms) {
      for (var v = 0; v < 3; v++) {
        add('VVI', op, v, imm);
      }
    }
  }
  for (final op in UniOpVVV.values) {
    final n = _norm(op.name);
    if (skip(n)) continue;
    for (var v = 0; v < 5; v++) {
      add('VVV', op, v);
    }
  }
  for (final op in UniOpVVVI.values) {
    final n = _norm(op.name);
    final imms = n.startsWith('alignr')
        ? [4, 8]
        : n.startsWith('insertv')
            ? [0, 1]
            : n.contains('64x2')
                ? swz2
                : swz4;
    for (final imm in imms) {
      for (var v = 0; v < 5; v++) {
        add('VVVI', op, v, imm);
      }
    }
  }
  for (final op in UniOpVVVV.values) {
    for (var v = 0; v < 4; v++) {
      add('VVVV', op, v);
    }
  }
  for (final op in UniOpRR.values) {
    add('RR', op, 0);
  }
  for (final op in UniOpRRR.values) {
    add('RRR', op, 0);
    for (final imm in [1, 3, 7, 255]) {
      add('RRI', op, 0, imm);
    }
  }
  for (final op in UniOpRM.values) {
    add('RM', op, 0);
  }
  for (final op in UniOpMR.values) {
    add('MR', op, 0);
  }
  for (final op in UniOpM.values) {
    add('M', op, 0);
  }
  return out;
}

void main(List<String> args) {
  if (args.length == 3 && args[0] == '--cases') {
    File(args[1]).writeAsStringSync('${_cases(args[2]).join('\n')}\n');
    return;
  }
  final profile = args[1];
  final width = switch (args[2]) {
    '512' => VecWidth.k512,
    '256' => VecWidth.k256,
    _ => VecWidth.k128,
  };
  final ctx = ujitSuiteContext(profile);
  final out = StringBuffer();
  for (final line in File(args[0]).readAsLinesSync()) {
    final f = line.split(' ');
    if (f.length < 3) continue;
    final imm = f.length > 3 ? int.parse(f[3]) : 0;
    out.writeln('=== ${f[0]} ${f[1]} ${f[2]} $imm');
    out.write(ujitSuiteRunCase(ctx, width, f[0], f[1], int.parse(f[2]), imm));
  }
  ctx.dispose();
  stdout.write(out);
}
