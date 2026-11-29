// Generates lib/src/asmjit/x86/x86_inst_api.g.dart from
// assets/db/x86_instapi.txt (copied from upstream x86instdb.cpp and
// cpuinfo.h by tool/vendor_x86_instapi.dart).
//
// Upstream indexes the per-instruction data by its own instruction ids; the
// Dart ids (X86InstId) are assigned by tool/gen_x86_db.dart, so those rows
// are re-indexed by instruction name. The signature tables keep upstream's
// order (the instruction rows refer to them by index).
//
// The `CpuFeatures::X86` ids are the hand-written port in
// lib/src/asmjit/runtime/cpuinfo.dart (`X86Feature`); the generator checks
// that the vendored `X` rows (upstream cpuinfo.h order) match their names
// (`Formatter.formatFeature()`) and refers to them by name.
//
// Usage: dart run tool/gen_x86_instapi.dart
import 'dart:io';

import 'package:asmjit/src/asmjit/core/arch.dart';
import 'package:asmjit/src/asmjit/core/formatter.dart';
import 'package:asmjit/src/asmjit/runtime/cpuinfo.dart';
import 'package:asmjit/src/asmjit/x86/x86_inst_db.g.dart';

/// `InstDB::OpFlags` (asmjit/x86/x86instdb.h).
const _opFlags = {
  'RegGpbLo': 0x0000000000000001,
  'RegGpbHi': 0x0000000000000002,
  'RegGpw': 0x0000000000000004,
  'RegGpd': 0x0000000000000008,
  'RegGpq': 0x0000000000000010,
  'RegXmm': 0x0000000000000020,
  'RegYmm': 0x0000000000000040,
  'RegZmm': 0x0000000000000080,
  'RegMm': 0x0000000000000100,
  'RegKReg': 0x0000000000000200,
  'RegSReg': 0x0000000000000400,
  'RegCReg': 0x0000000000000800,
  'RegDReg': 0x0000000000001000,
  'RegSt': 0x0000000000002000,
  'RegBnd': 0x0000000000004000,
  'RegTmm': 0x0000000000008000,
  'MemUnspecified': 0x0000000000040000,
  'Mem8': 0x0000000000080000,
  'Mem16': 0x0000000000100000,
  'Mem32': 0x0000000000200000,
  'Mem48': 0x0000000000400000,
  'Mem64': 0x0000000000800000,
  'Mem80': 0x0000000001000000,
  'Mem128': 0x0000000002000000,
  'Mem256': 0x0000000004000000,
  'Mem512': 0x0000000008000000,
  'Mem1024': 0x0000000010000000,
  'Vm32x': 0x0000000040000000,
  'Vm32y': 0x0000000080000000,
  'Vm32z': 0x0000000100000000,
  'Vm64x': 0x0000000200000000,
  'Vm64y': 0x0000000400000000,
  'Vm64z': 0x0000000800000000,
  'ImmI4': 0x0000001000000000,
  'ImmU4': 0x0000002000000000,
  'ImmI8': 0x0000004000000000,
  'ImmU8': 0x0000008000000000,
  'ImmI16': 0x0000010000000000,
  'ImmU16': 0x0000020000000000,
  'ImmI32': 0x0000040000000000,
  'ImmU32': 0x0000080000000000,
  'ImmI64': 0x0000100000000000,
  'ImmU64': 0x0000200000000000,
  'Rel8': 0x0000400000000000,
  'Rel32': 0x0000800000000000,
  'FlagMemBase': 0x0001000000000000,
  'FlagMemDs': 0x0002000000000000,
  'FlagMemEs': 0x0004000000000000,
  'FlagMib': 0x0008000000000000,
  'FlagTMem': 0x0010000000000000,
  'FlagImplicit': 0x0080000000000000,
};

/// `CpuRWFlags::kX86_*` (asmjit/core/inst.h).
const _rwFlags = {
  'OF': 0x00000001,
  'CF': 0x00000002,
  'ZF': 0x00000004,
  'SF': 0x00000008,
  'AF': 0x00000100,
  'PF': 0x00000200,
  'DF': 0x00000400,
  'IF': 0x00000800,
  'AC': 0x00001000,
  'C0': 0x00010000,
  'C1': 0x00020000,
  'C2': 0x00040000,
  'C3': 0x00080000,
};

String _hex(int v) => '0x${v.toRadixString(16).toUpperCase()}';

int _flags(String expr, Map<String, int> names) {
  if (expr == '0') return 0;
  var v = 0;
  for (final f in expr.split('|')) {
    v |= names[f] ?? (throw StateError('bad flag $f'));
  }
  return v;
}

void main() {
  final lines = File('assets/db/x86_instapi.txt')
      .readAsLinesSync()
      .where((l) => l.isNotEmpty && !l.startsWith('#'))
      .map((l) => l.split(';'))
      .toList();

  final features = [
    for (final r in lines)
      if (r[0] == 'X') r[1]
  ];
  final featureIds = {for (final (i, f) in features.indexed) f: i};

  // The vendored ids must be the ones of the port (`X86Feature`).
  if (features.length != X86Feature.kAMX_TRANSPOSE + 1) {
    throw StateError('X86Feature count differs from upstream cpuinfo.h');
  }
  for (final (i, f) in features.indexed) {
    final sb = StringBuffer();
    Formatter.formatFeature(sb, Arch.x64, i);
    if (sb.toString() != f) {
      throw StateError('X86Feature #$i is ${sb.toString()}, upstream $f');
    }
  }

  // Feature sets of `AdditionalInfo` (deduplicated).
  final featureSets = <String>['']; // #0: none.
  final byName = {for (final i in kX86InstDb) i.name: i.id};
  final inst = List<int>.filled(kX86InstDb.length, 0);
  final seen = <int>{};
  for (final r in lines.where((r) => r[0] == 'I')) {
    if (r[1] == 'None') continue;
    final id = byName[r[1].toLowerCase()];
    if (id == null) throw StateError('unknown instruction ${r[1]}');
    var set = featureSets.indexOf(r[5]);
    if (set < 0) {
      set = featureSets.length;
      featureSets.add(r[5]);
    }
    final sigIndex = int.parse(r[2]);
    final sigCount = int.parse(r[3]);
    final rwFlags = int.parse(r[4]);
    if (sigIndex >= 1 << 11 || sigCount >= 1 << 5 || rwFlags >= 1 << 8) {
      throw StateError('row does not fit: $r');
    }
    inst[id] =
        sigIndex | (sigCount << 11) | (rwFlags << 16) | (set << 24) | (1 << 32);
    seen.add(id);
  }
  if (featureSets.length > 256) throw StateError('too many feature sets');
  final missing = [
    for (final i in kX86InstDb)
      if (!seen.contains(i.id)) i.name
  ];

  final out = StringBuffer()
    ..writeln('// GENERATED FILE - DO NOT EDIT')
    ..writeln('// Generated by tool/gen_x86_instapi.dart')
    ..writeln('// Source: assets/db/x86_instapi.txt (upstream x86instdb.cpp, '
        'cpuinfo.h)')
    ..writeln()
    ..writeln("import '../runtime/cpuinfo.dart' show X86Feature;")
    ..writeln()
    ..writeln('/// Per instruction ([X86InstId]): `CommonInfo` signature index')
    ..writeln('/// (bits 0-10) and count (11-15), `AdditionalInfo` CPU flags')
    ..writeln(
        '/// index (16-23) and feature set ([kX86InstFeatureSets], 24-31);')
    ..writeln('/// bit 32 is set when upstream defines the instruction.')
    ..writeln('const List<int> kX86InstApiData = <int>[');
  for (var i = 0; i < inst.length; i++) {
    out.writeln('  ${_hex(inst[i])}, // ${kX86InstDb[i].name}');
  }
  out.writeln('];');
  if (missing.isNotEmpty) {
    out.writeln('// Not in upstream: ${missing.join(', ')}');
  }

  out
    ..writeln()
    ..writeln('/// Features of `AdditionalInfo` ([X86Feature] ids).')
    ..writeln('const List<List<int>> kX86InstFeatureSets = <List<int>>[');
  for (final s in featureSets) {
    final ids = s.isEmpty
        ? <String>[]
        : [
            for (final f in s.split('|'))
              'X86Feature.k$f'
                  '${featureIds.containsKey(f) ? '' : throw StateError(f)}'
          ];
    out.writeln('  <int>[${ids.join(', ')}],');
  }
  out.writeln('];');

  out
    ..writeln()
    ..writeln('/// `InstDB::_inst_signature_table`: op_count (bits 0-2), mode')
    ..writeln('/// (3-4), implicit_op_count (5-7) and the operand signature')
    ..writeln('/// indexes (8 bits each from bit 8).')
    ..writeln('const List<int> kX86InstSignatures = <int>[');
  var n = 0;
  for (final r in lines.where((r) => r[0] == 'S')) {
    final v = r.sublist(1).map(int.parse).toList();
    var packed = v[0] | ((v[1] | (v[2] << 1)) << 3) | (v[3] << 5);
    for (var i = 0; i < 6; i++) {
      packed |= v[4 + i] << (8 + 8 * i);
    }
    out.writeln('  ${_hex(packed)}, // #$n');
    n++;
  }
  out.writeln('];');

  final ops = lines.where((r) => r[0] == 'O').toList();
  out
    ..writeln()
    ..writeln('/// `InstDB::_op_signature_table`: flags (`InstDB::OpFlags`).')
    ..writeln('const List<int> kX86OpSignatureFlags = <int>[');
  for (final (i, r) in ops.indexed) {
    out.writeln('  ${_hex(_flags(r[1], _opFlags))}, // #$i');
  }
  out
    ..writeln('];')
    ..writeln()
    ..writeln('/// `InstDB::_op_signature_table`: register masks.')
    ..writeln('const List<int> kX86OpSignatureRegMask = <int>[');
  for (final r in ops) {
    out.writeln('  ${r[2]},');
  }
  out.writeln('];');

  out
    ..writeln()
    ..writeln('/// `InstDB::rw_flags_info_table`: read flags (bits 0-31) and')
    ..writeln('/// write flags (32-63) (`CpuRWFlags`).')
    ..writeln('const List<int> kX86RwFlagsInfo = <int>[');
  for (final (i, r) in lines.where((r) => r[0] == 'F').indexed) {
    final v = _flags(r[1], _rwFlags) | (_flags(r[2], _rwFlags) << 32);
    out.writeln('  ${_hex(v)}, // #$i');
  }
  out.writeln('];');

  File('lib/src/asmjit/x86/x86_inst_api.g.dart')
      .writeAsStringSync(out.toString());
  stdout.writeln('lib/src/asmjit/x86/x86_inst_api.g.dart written '
      '(${missing.length} instructions not in upstream)');
}
