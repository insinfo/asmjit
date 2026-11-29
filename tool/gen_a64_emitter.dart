// Generates lib/src/asmjit/arm/a64_emitter.g.dart (a part of
// lib/src/asmjit/arm/a64_emitter.dart) from assets/db/a64_emitter.txt, the
// typed instruction API of upstream asmjit/arm/a64emitter.h vendored by
// tool/vendor_a64_emitter.dart: the `A64EmitterExplicit` mixin
// (`a64::EmitterExplicitT`) shared by A64Assembler, A64Builder and
// A64Compiler.
//
// See tool/emitter_gen_common.dart for the mapping of the C++ overload sets
// to Dart methods.
//
// The port's emit() takes the port's instruction ids (A64InstId) and picks
// the upstream vector form (`Add_v`...) when an operand is a vector
// register, as upstream overload resolution does. For each upstream id the
// generator picks the A64InstId that maps to it (read from
// lib/src/asmjit/arm/a64_inst_db.g.dart and assets/db/a64_instdb.txt, as
// A64Emitter.upstreamInstId() does) and checks that every overload selects
// the upstream id it declares.
//
// Usage: dart run tool/gen_a64_emitter.dart
import 'dart:io';

import 'emitter_gen_common.dart';

const _kinds = {
  'G': Kind('G', 'A64Gp', true, r'$ is A64Gp'),
  'V': Kind('V', 'A64Vec', true, r'$ is A64Vec'),
  'M': Kind('M', 'A64Mem', true, r'$ is A64Mem'),
  'I': Kind('I', null, false, r'_isImm($)'),
  'L': Kind('L', null, false, r'_isLabel($)'),
  'c': Kind('c', 'A64Cond', false, r'$ is A64Cond'),
};

String _kindOf(String type) => switch (type) {
      'Gp' => 'G',
      'Vec' => 'V',
      'Mem' => 'M',
      'Imm' => 'I',
      'Label' => 'L',
      'CondCode' => 'c',
      _ => throw StateError('unknown operand type $type'),
    };

void main() => generateA64Emitter();

void generateA64Emitter(
    {String input = 'assets/db/a64_emitter.txt',
    String upInstDb = 'assets/db/a64_instdb.txt',
    String instDb = 'lib/src/asmjit/arm/a64_inst_db.g.dart',
    String output = 'lib/src/asmjit/arm/a64_emitter.g.dart'}) {
  // Upstream ids (`Inst::kIdAdd_v`...), by lowercase name.
  final upNames = [
    for (final l in File(upInstDb).readAsLinesSync())
      if (l.isNotEmpty && !l.startsWith('#')) l.split(';')[0]
  ];
  final upIds = {
    for (final (i, n) in upNames.indexed)
      if (i != 0) n.toLowerCase(): i
  };

  // The port's ids: A64InstId constant and name of each id.
  final src = File(instDb).readAsStringSync();
  final constOf = <int, String>{
    for (final m in RegExp(r'static const int (k\w+) = (\d+);').allMatches(src))
      int.parse(m[2]!): m[1]!
  };
  final portNames = <int, String>{
    for (final m
        in RegExp(r"A64InstInfo\(id: (\d+), name: '([^']*)'\)").allMatches(src))
      int.parse(m[1]!): m[2]!
  };

  // `A64Emitter._upIdsOf()`.
  (int, int) upIdsOf(String name) {
    for (final n in name.split('|')) {
      final base = upIds[n] ?? 0;
      final vec = upIds['${n}_v'] ?? 0;
      if (base != 0 || vec != 0) return (base, vec);
    }
    return (0, 0);
  }

  final toUp = {for (final e in portNames.entries) e.key: upIdsOf(e.value)};
  final errors = <String>[];

  /// The port's id that maps to the upstream id [up] (`Add_v`).
  String portIdOf(String up, List<Overload> overloads) {
    final u = upIds[up.toLowerCase()] ??
        (throw StateError('upstream id $up not found'));
    final plain = up.toLowerCase().replaceFirst(RegExp(r'_v$'), '');
    final candidates = [
      for (final e in toUp.entries)
        if (e.value.$1 == u || e.value.$2 == u) e.key
    ];
    if (candidates.isEmpty) {
      // An upstream id the port's database folds into another one
      // (`asr|asrv` is `asr`, whose register form encodes as ASRV): use the
      // port's id that has the name as an alternative.
      final folded = [
        for (final e in portNames.entries)
          if (e.value.split('|').skip(1).contains(plain)) e.key
      ];
      if (folded.length == 1) return 'A64InstId.${constOf[folded.first]}';
      errors.add('no A64InstId maps to $up');
      return 'A64InstId.kNone';
    }
    candidates.sort((a, b) {
      final pa = portNames[a]!.split('|').first == plain ? 0 : 1;
      final pb = portNames[b]!.split('|').first == plain ? 0 : 1;
      return pa != pb ? pa - pb : a - b;
    });
    final id = candidates.first;
    // `A64Emitter.upstreamInstId()`: the vector form when an operand is a
    // vector register.
    final (base, vec) = toUp[id]!;
    for (final o in overloads) {
      final useVec = vec != 0 && (base == 0 || o.kinds.contains('V'));
      if ((useVec ? vec : base) != u) {
        errors.add('${constOf[id]} selects ${upNames[useVec ? vec : base]} '
            'instead of $up for ${o.types}');
      }
    }
    return 'A64InstId.${constOf[id]}';
  }

  final rows = [
    for (final l in File(input).readAsLinesSync())
      if (l.isNotEmpty && !l.startsWith('#')) l.split(';')
  ];
  final conds = [
    for (final c in rows.firstWhere((r) => r[0] == 'cond')[1].split(','))
      (c.split(':')[0], c.split(':')[1])
  ];
  for (final r in rows.where((r) => r[0] == 'helper')) {
    if (r[2] != 'gpz') {
      throw StateError('upstream helper ${r[2]}(${r[3]}) is not ported');
    }
  }

  // Group the declarations by method and upstream id first: the port's id
  // of an upstream id is checked against all its overloads.
  final byName = <String, Map<String, List<List<String>>>>{};
  var declCount = 0;
  for (final r in rows.where((r) => r[0] == 'inst')) {
    final macro = r[2], name = r[3], id = r[4];
    final types = r[6].isEmpty ? <String>[] : r[6].split(',');
    declCount++;
    if (macro == '1cc') {
      (byName.putIfAbsent(name, () => {})).putIfAbsent(id, () => []).add(types);
      byName.putIfAbsent(name, () => {}).putIfAbsent('$id:cc', () => []).add([
        'CondCode',
        ...types,
      ]);
      for (final (suffix, cc) in conds) {
        byName
            .putIfAbsent('${name}_$suffix', () => {})
            .putIfAbsent('$id:$cc', () => [])
            .add(types);
      }
    } else {
      byName.putIfAbsent(name, () => {}).putIfAbsent(id, () => []).add(types);
    }
  }

  Overload ov(List<String> types) => Overload(types.map(_kindOf).join(), types);

  final methods = <Method>[];
  for (final e in byName.entries) {
    final m = Method(e.key);
    for (final g in e.value.entries) {
      final parts = g.key.split(':');
      final up = parts[0];
      final overloads = [for (final t in g.value) ov(t)];
      if (parts.length == 1 || parts[1] == 'AL') {
        // `compose_arm_inst_id(id, CondCode::kAL)` is the id itself.
        final id = portIdOf(up, overloads);
        for (final o in overloads) {
          m.add(id, null, o);
        }
      } else {
        // The condition-code forms: the port's `<id>.cond` instruction with
        // the condition as an operand (`b.eq label` is B with an embedded
        // condition, as upstream).
        final condId = _condIdOf(up, constOf, portNames);
        final plainId = portIdOf(up, [
          for (final o in overloads)
            o.kinds.startsWith('c')
                ? Overload(o.kinds.substring(1), o.types.sublist(1))
                : o
        ]);
        if (parts[1] == 'cc') {
          for (final o in overloads) {
            m.add('o0 == A64Cond.al ? $plainId : $condId',
                ['if (o0 != A64Cond.al) o0', 'o1'], o);
          }
        } else {
          final cc = 'A64Cond.${_condOf(parts[1])}';
          for (final o in overloads) {
            m.add(condId, [cc, 'o0'], o);
          }
        }
      }
    }
    methods.add(m);
  }

  if (errors.isNotEmpty) {
    throw StateError('A64InstId mapping:\n${errors.toSet().join('\n')}');
  }

  final sb = StringBuffer()
    ..writeln('// GENERATED FILE - DO NOT EDIT')
    ..writeln('// Generated by tool/gen_a64_emitter.dart')
    ..writeln('// Source: assets/db/a64_emitter.txt (upstream a64emitter.h)')
    ..writeln()
    ..writeln('// ignore_for_file: unnecessary_null_comparison, '
        'unnecessary_non_null_assertion')
    ..writeln()
    ..writeln("part of 'a64_emitter.dart';")
    ..writeln()
    ..writeln(
        '/// `a64::EmitterExplicitT`: the AArch64 instructions, shared by '
        '[A64Assembler],')
    ..writeln('/// [A64Builder] and [A64Compiler].')
    ..writeln(
        'mixin A64EmitterExplicit<This extends A64EmitterExplicit<This>> {')
    ..write(_template)
    ..writeln('  // Instructions')
    ..writeln();
  for (final m in methods) {
    sb.writeln(renderMethod(m, _kinds));
  }
  sb.writeln('}');
  File(output).writeAsStringSync(sb.toString());
  print('a64 emitter: $declCount upstream declarations, '
      '${methods.length} methods -> $output');
}

/// The port's id of the condition-code form of [up] (`B` -> `kB_cond`).
String _condIdOf(
    String up, Map<int, String> constOf, Map<int, String> portNames) {
  final name = '${up.toLowerCase()}.<cond>';
  final id = portNames.entries
      .firstWhere((e) => e.value == name,
          orElse: () => throw StateError('no A64InstId $name'))
      .key;
  return 'A64InstId.${constOf[id]}';
}

/// `CondCode::kHS` -> `cs` (the port's [A64Cond] has no aliases).
String _condOf(String cc) => switch (cc) {
      'HS' => 'cs',
      'LO' => 'cc',
      _ => cc.toLowerCase(),
    };

const _template = r'''
  // Emitter hooks

  /// Emits [instId] (the port's [A64InstId]) with [ops] (`_emitI()` ->
  /// `_emit()`): registers, memory operands, immediates (`int`, `double`,
  /// [Imm], [A64ShiftOp], [A64Cond]) and [Label]s.
  void emit(int instId, List<Object> ops);

  /// The target environment (`environment()`).
  Environment get environment;

  /// Creates a label (`new_label()`).
  Label newLabel();

  /// Binds [label] to the current position (`bind()`).
  void bind(Label label);

  /// `emit_prolog()`, `emit_epilog()` and `emit_args_assignment()` of
  /// `BaseEmitter` (`a64::EmitHelper`).
  AsmJitError emitProlog(FuncFrame frame);
  AsmJitError emitEpilog(FuncFrame frame);
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args);

  // Native registers

  /// `gpz(id)` / `gpz(reg)`: the 64-bit GP register of the given id (or of
  /// [idOrReg]'s id); AArch64 has no 32-bit target.
  A64Gp gpz(Object idOrReg) =>
      A64Gp(idOrReg is A64Gp ? idOrReg.id : idOrReg as int, 64);

''';
