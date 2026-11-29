// Copies the typed instruction API of upstream asmjit/arm/a64emitter.h
// (`EmitterExplicitT`) into assets/db/a64_emitter.txt, which
// tool/gen_a64_emitter.dart turns into the `A64EmitterExplicit` mixin of
// lib/src/asmjit/arm/a64_emitter.g.dart.
//
// One declaration per line, fields separated by `;`:
//
//   cond;<suffix>:<CondCode>,...          NAME##_suffix of ASMJIT_INST_1cc
//   inst;explicit;<macro>;<name>;<Id>;;<types>
//                                         ASMJIT_INST_<macro>(...)
//   helper;explicit;<name>;<params>       register helpers (`gpz()`)
//
// Any declaration the script does not recognize is an error, so a change of
// upstream is noticed.
//
// Usage: dart run tool/vendor_a64_emitter.dart [asmjit-master]
import 'dart:io';

void main(List<String> args) {
  final root = args.isNotEmpty ? args[0] : 'referencias/asmjit-master';
  final header = File('$root/asmjit/arm/a64emitter.h').readAsStringSync();

  final out = StringBuffer()
    ..writeln('# Copied from asmjit/arm/a64emitter.h by '
        'tool/vendor_a64_emitter.dart; do not edit.')
    ..writeln('# See tool/vendor_a64_emitter.dart for the format.');

  final ccStart = header.indexOf('#define ASMJIT_INST_1cc(');
  final ccEnd = header.indexOf('\n\n', ccStart);
  final cc = header.substring(ccStart, ccEnd);
  final conds = [
    for (final m
        in RegExp(r'NAME##_(\w+)\(const T0& o0\) \{ return _emitter\(\)'
                r'->_emitI\(BaseInst::compose_arm_inst_id\(Inst::kId##ID, '
                r'CondCode::k(\w+)\), o0\); \}')
            .allMatches(cc))
      '${m[1]}:${m[2]}'
  ];
  if (conds.isEmpty) throw StateError('ASMJIT_INST_1cc not recognized');
  out.writeln('cond;${conds.join(',')}');

  final start = header.indexOf('struct EmitterExplicitT {');
  final end = header.indexOf('\n};', start);
  if (start < 0 || end < 0) throw StateError('EmitterExplicitT not found');
  final macro = RegExp(r'^\s*ASMJIT_INST_(\w+)\((.*)\)\s*$');
  final helper = RegExp(
      r'^inline Gp (\w+)\(([^)]*)\) const noexcept \{ return Gp\(_emitter\(\)'
      r'->_gp_signature, [\w.()]+\); \}$');
  final known = [
    RegExp(r'^struct EmitterExplicitT \{$'),
    RegExp(r'^ASMJIT_ATTRIBUTE_NO_SANITIZE_UNDEF ASMJIT_INLINE_NODEBUG '),
  ];
  var count = 0;
  for (var line in header.substring(start, end).split('\n')) {
    line = line.replaceFirst(RegExp(r'//.*$'), '').trim();
    if (line.isEmpty) continue;
    final m = macro.firstMatch(line);
    if (m != null) {
      final kind = m[1]!;
      final a = m[2]!.split(',').map((s) => s.trim()).toList();
      if (kind != '1cc') {
        final n = int.parse(kind.substring(0, kind.length - 1));
        if (a.length != n + 2) throw StateError('bad macro `$line`');
      }
      out.writeln('inst;explicit;$kind;${a[0]};${a[1]};;'
          '${a.sublist(2).join(',')}');
      count++;
      continue;
    }
    final h = helper.firstMatch(line);
    if (h != null) {
      out.writeln('helper;explicit;${h[1]};${h[2]}');
      continue;
    }
    if (!known.any((r) => r.hasMatch(line))) {
      throw StateError('unexpected line `$line`');
    }
  }

  File('assets/db/a64_emitter.txt').writeAsStringSync(out.toString());
  print('a64_emitter: $count declarations -> assets/db/a64_emitter.txt');
}
