// Copies the instruction validation and feature tables of upstream
// asmjit/x86/x86instdb.cpp (`${InstSignatureTable}`, the signature index and
// count of `${InstCommonTable}`, the features and CPU flags of
// `${AdditionalInfoTable}`) and the `CpuFeatures::X86` ids of
// asmjit/core/cpuinfo.h into assets/db/x86_instapi.txt, which
// tool/gen_x86_instapi.dart turns into lib/src/asmjit/x86/x86_inst_api.g.dart
// (used by `x86Validate()` and `x86QueryFeatures()`, the ports of
// `InstInternal::validate()` and `InstInternal::query_features()`).
//
// Upstream generates these tables with `tools/tablegen-x86.js`; they are
// copied verbatim, one row per line, and every table row that upstream
// numbers (`// #N`) is checked to be at that position:
//
//   X;Feature                                  (CpuFeatures::X86::Id order)
//   I;Name;SigIndex;SigCount;RwFlagsIndex;Features
//   S;OpCount;X86;X64;ImplicitOpCount;O0;O1;O2;O3;O4;O5
//                                              (_inst_signature_table)
//   O;OpFlags;RegMask                          (_op_signature_table)
//   F;ReadFlags;WriteFlags                     (rw_flags_info_table)
//
// Usage: dart run tool/vendor_x86_instapi.dart [asmjit-master]
import 'dart:io';

void main(List<String> args) {
  final root = args.isNotEmpty ? args[0] : 'referencias/asmjit-master';
  final src = File('$root/asmjit/x86/x86instdb.cpp').readAsStringSync();
  final cpuinfo = File('$root/asmjit/core/cpuinfo.h').readAsStringSync();

  String section(String name) {
    final b = src.indexOf('\${$name:Begin}');
    final e = src.indexOf('\${$name:End}');
    if (b < 0 || e < 0) throw StateError('section $name not found');
    return src.substring(b, e);
  }

  String table(String sec, String decl) {
    final b = sec.indexOf(decl);
    if (b < 0) throw StateError('table $decl not found');
    return sec.substring(b, sec.indexOf('};', b));
  }

  // Checks the `// #N` comment of a table row against its position.
  final numbered = RegExp(r'//\s*#(\d+)');
  void checkPosition(String line, int index, String what) {
    final m = numbered.firstMatch(line);
    if (m != null && int.parse(m[1]!) != index) {
      throw StateError('$what row #${m[1]} found at position $index');
    }
  }

  String flagNames(String expr, String macro) {
    expr = expr.trim();
    if (expr == '0') return '0';
    return expr.split('|').map((f) {
      final m = RegExp('$macro\\((\\w+)\\)').firstMatch(f.trim());
      if (m == null) throw StateError('bad flag "$f" in "$expr"');
      return m[1];
    }).join('|');
  }

  // CpuFeatures::X86::Id.
  final eb = cpuinfo.indexOf('@EnumValuesBegin{"enum": "CpuFeatures::X86"}@');
  final ee = cpuinfo.indexOf('@EnumValuesEnd@', eb);
  if (eb < 0 || ee < 0) throw StateError('CpuFeatures::X86 not found');
  final features = <String>[];
  for (final line in cpuinfo.substring(eb, ee).split('\n')) {
    final m = RegExp(r'^\s*k(\w+)\s*,').firstMatch(line);
    if (m != null) features.add(m[1]!);
  }
  if (features.first != 'None') throw StateError('CpuFeatures::X86 order');

  // INST(id, encoding, opcode0, opcode1, main_opcode_index,
  //      alt_opcode_index, common_info_index, additional_info_index).
  final inst = RegExp(r'^\s*INST\((\w+)\s*,\s*(\w+)\s*,\s*(.{26}[^,]*),\s*'
      r'(.{26}[^,]*),\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)');
  final names = <String>[];
  final commonIndex = <int>[];
  final additionalIndex = <int>[];
  for (final line in section('InstInfo').split('\n')) {
    final m = inst.firstMatch(line);
    if (m == null) continue;
    checkPosition(line, names.length, 'InstInfo');
    names.add(m[1]!);
    commonIndex.add(int.parse(m[7]!));
    additionalIndex.add(int.parse(m[8]!));
  }

  // { inst_flags, avx512_flags, inst_signature_index, inst_signature_count,
  //   control_flow, same_reg_hint }.
  final commonRe = RegExp(r'^\s*\{\s*[^,]+?\s*,\s*[^,]+?\s*,\s*(\d+)\s*,\s*'
      r'(\d+)\s*,\s*CONTROL_FLOW\(\w+\)\s*,\s*SAME_REG_HINT\(\w+\)\s*\}');
  final common = <(int, int)>[];
  for (final line in section('InstCommonTable').split('\n')) {
    final m = commonRe.firstMatch(line);
    if (m == null) continue;
    checkPosition(line, common.length, 'InstCommonTable');
    common.add((int.parse(m[1]!), int.parse(m[2]!)));
  }

  // { inst_flags_index, rw_flags_index, { features } }.
  final additional = section('AdditionalInfoTable');
  final additionalRe =
      RegExp(r'^\s*\{\s*(\d+)\s*,\s*(\d+)\s*,\s*\{\s*([^}]*?)\s*\}\s*\}');
  final additionalRows = <(int, String)>[];
  for (final line
      in table(additional, 'InstDB::additional_info_table[]').split('\n')) {
    final m = additionalRe.firstMatch(line);
    if (m == null) continue;
    checkPosition(line, additionalRows.length, 'AdditionalInfo');
    final f = m[3] == '0'
        ? ''
        : m[3]!.split(',').map((e) => flagNames(e, 'EXT')).join('|');
    for (final name in f.split('|')) {
      if (name.isNotEmpty && !features.contains(name)) {
        throw StateError('unknown feature $name');
      }
    }
    additionalRows.add((int.parse(m[2]!), f));
  }

  final rwFlagsRe = RegExp(r'^\s*\{\s*([^,]+?)\s*,\s*([^}]+?)\s*\}');
  final rwFlags = <String>[];
  for (final line
      in table(additional, 'InstDB::rw_flags_info_table[]').split('\n')) {
    final m = rwFlagsRe.firstMatch(line);
    if (m == null) continue;
    checkPosition(line, rwFlags.length, 'RWFlagsInfo');
    rwFlags.add('F;${flagNames(m[1]!, 'FLAG')};${flagNames(m[2]!, 'FLAG')}');
  }

  final sig = section('InstSignatureTable');
  final instSigRe = RegExp(r'^\s*ROW\(\s*(\d+)\s*,\s*(\d)\s*,\s*(\d)\s*,\s*'
      r'(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,'
      r'\s*(\d+)\s*\)');
  final instSigs = <String>[];
  for (final line
      in table(sig, 'InstDB::_inst_signature_table[]').split('\n')) {
    final m = instSigRe.firstMatch(line);
    if (m == null) continue;
    checkPosition(line, instSigs.length, 'InstSignature');
    instSigs.add(['S', for (var i = 1; i <= 10; i++) m[i]].join(';'));
  }

  final opSigRe = RegExp(r'^\s*ROW\((.+),\s*(0x[0-9A-F]{2})\)');
  final opSigs = <String>[];
  for (final line in table(sig, 'InstDB::_op_signature_table[]').split('\n')) {
    final m = opSigRe.firstMatch(line);
    if (m == null) continue;
    checkPosition(line, opSigs.length, 'OpSignature');
    opSigs.add('O;${flagNames(m[1]!, 'F')};${m[2]}');
  }

  final out = StringBuffer()
    ..writeln('# Copied from asmjit/x86/x86instdb.cpp and asmjit/core/'
        'cpuinfo.h by tool/vendor_x86_instapi.dart; do not edit.');
  for (final f in features) {
    out.writeln('X;$f');
  }
  for (var i = 0; i < names.length; i++) {
    final (sigIndex, sigCount) = common[commonIndex[i]];
    final (rwFlagsIndex, f) = additionalRows[additionalIndex[i]];
    out.writeln(['I', names[i], sigIndex, sigCount, rwFlagsIndex, f].join(';'));
  }
  instSigs.forEach(out.writeln);
  opSigs.forEach(out.writeln);
  rwFlags.forEach(out.writeln);

  File('assets/db/x86_instapi.txt').writeAsStringSync(out.toString());
  stdout.writeln('assets/db/x86_instapi.txt: ${names.length} instructions, '
      '${instSigs.length} instruction signatures, ${opSigs.length} operand '
      'signatures, ${rwFlags.length} flag rows, ${features.length} features');
}
