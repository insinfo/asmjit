// Copies the typed instruction API of upstream asmjit/x86/x86emitter.h
// (`EmitterExplicitT` and `EmitterImplicitT`) and the instruction id aliases
// of asmjit/x86/x86globals.h into assets/db/x86_emitter.txt, which
// tool/gen_x86_emitter.dart turns into the `X86EmitterExplicit` and
// `X86EmitterImplicit` mixins of lib/src/asmjit/x86/x86_emitter.g.dart.
//
// One declaration per line, fields separated by `;`:
//
//   cond;<suffixes>                       NAME##suffix of ASMJIT_INST_1c/2c
//   condtable;<conditions>                ASMJIT_INST_FROM_COND (by CondCode)
//   alias;<Alias>;<Id>                    `kIdAlias = kIdId` (x86globals.h)
//   inst;<section>;<macro>;<name>;<Id>;<conv>;<types>
//                                         ASMJIT_INST_<macro>(...) (conv is
//                                         the CondCode converter of 1c/2c)
//   fn;<section>;<name>;<types>;<Id>;<operands>
//                                         an instruction written by hand,
//                                         `inline Error name(...)`
//   opt;<section>;<name>;<param>;<action> an option, `inline This& name()`
//   using;<section>;<name>                `using EmitterExplicitT::name`
//   helper;<section>;<name>;<params>      register/memory/embed helpers
//
// <section> is `explicit` (EmitterExplicitT) or `implicit`
// (EmitterImplicitT). Any declaration the script does not recognize is an
// error, so a change of upstream is noticed.
//
// Usage: dart run tool/vendor_x86_emitter.dart [asmjit-master]
import 'dart:io';

void main(List<String> args) {
  final root = args.isNotEmpty ? args[0] : 'referencias/asmjit-master';
  final header = File('$root/asmjit/x86/x86emitter.h').readAsStringSync();
  final globals = File('$root/asmjit/x86/x86globals.h').readAsStringSync();

  final out = StringBuffer()
    ..writeln('# Copied from asmjit/x86/x86emitter.h and the instruction id '
        'aliases of')
    ..writeln('# asmjit/x86/x86globals.h by tool/vendor_x86_emitter.dart; '
        'do not edit.')
    ..writeln('# See tool/vendor_x86_emitter.dart for the format.');

  // Suffixes of the condition-code macros (`NAME##a`, `NAME##ae`...).
  final cond1 = _macroBody(header, 'ASMJIT_INST_1c');
  final cond2 = _macroBody(header, 'ASMJIT_INST_2c');
  final suffixes = [
    for (final m in RegExp(r'NAME##(\w+)\(').allMatches(cond1)) m[1]!
  ];
  final suffixes2 = [
    for (final m in RegExp(r'NAME##(\w+)\(').allMatches(cond2)) m[1]!
  ];
  if (suffixes.join(',') != suffixes2.join(',')) {
    throw StateError('ASMJIT_INST_1c and ASMJIT_INST_2c differ');
  }
  out.writeln('cond;${suffixes.join(',')}');

  final fromCond =
      RegExp(r'#define ASMJIT_INST_FROM_COND\(ID\)((?:[^\n]*\\\n)*[^\n]*)')
          .firstMatch(globals)![1]!;
  final conds = [
    for (final m in RegExp(r'ID##(\w+)').allMatches(fromCond)) m[1]!
  ];
  if (conds.length != 16) throw StateError('ASMJIT_INST_FROM_COND: $conds');
  out.writeln('condtable;${conds.join(',')}');
  for (final m in RegExp(
          r'static constexpr uint16_t _(\w+)_table\[\] = \{ ASMJIT_INST_FROM_COND\(Inst::kId(\w+)\) \};')
      .allMatches(globals)) {
    out.writeln('condconv;${m[1]};${m[2]}');
  }

  final aliases = globals.substring(
      globals.indexOf('// Aliases.'), globals.indexOf(r'// ${InstId:End}'));
  for (final m in RegExp(r'kId(\w+) = kId(\w+)').allMatches(aliases)) {
    out.writeln('alias;${m[1]};${m[2]}');
  }

  final explicitStart = header.indexOf('struct EmitterExplicitT {');
  final implicitStart = header
      .indexOf('struct EmitterImplicitT : public EmitterExplicitT<This> {');
  final implicitEnd = header.indexOf('\n};', implicitStart);
  final explicitEnd = header.lastIndexOf('\n};', implicitStart);
  if (explicitStart < 0 || implicitStart < 0) {
    throw StateError('EmitterExplicitT/EmitterImplicitT not found');
  }
  var count = 0;
  count +=
      _section(out, 'explicit', header.substring(explicitStart, explicitEnd));
  count +=
      _section(out, 'implicit', header.substring(implicitStart, implicitEnd));

  File('assets/db/x86_emitter.txt').writeAsStringSync(out.toString());
  print('x86_emitter: $count declarations -> assets/db/x86_emitter.txt');
}

String _macroBody(String src, String name) {
  final start = src.indexOf('#define $name(');
  if (start < 0) throw StateError('$name not found');
  var end = start;
  while (true) {
    final nl = src.indexOf('\n', end);
    if (src[nl - 1] != '\\') return src.substring(start, nl);
    end = nl + 1;
  }
}

/// Removes the C++ `const T&` decoration of a parameter list and returns
/// the types (`const Gp& o0, const Imm& o1` -> `Gp,Imm`).
String _types(String params) => params.trim().isEmpty
    ? ''
    : params.split(',').map((p) {
        final m = RegExp(r'^\s*const\s+(\w+)&\s*\w+\s*$').firstMatch(p);
        if (m == null) throw StateError('unexpected parameter `$p`');
        return m[1];
      }).join(',');

String _norm(String s) => s
    .replaceAll('EmitterExplicitT<This>::', '')
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAll(';', '');

int _section(StringBuffer out, String section, String src) {
  var count = 0;
  // Strip comments and the `//! \cond` blocks' text.
  final lines = src
      .split('\n')
      .map((l) => l.replaceFirst(RegExp(r'//.*$'), '').trimRight())
      .toList();
  final text = lines.join('\n');

  final macro = RegExp(r'^\s*ASMJIT_INST_(\w+)\((.*)\)\s*$');
  final fnStart = RegExp(r'^\s*(?:template<[^>]*>\s*)?inline\s');
  final usingRe = RegExp(r'^\s*using EmitterExplicitT<This>::(\w+);$');

  // Join the inline functions (they may span several lines).
  final decls = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (fnStart.hasMatch(l) || l.trim().startsWith('template<')) {
      final sb = StringBuffer(l.trim());
      var depth = '{'.allMatches(l).length - '}'.allMatches(l).length;
      while (
          (depth > 0 || !sb.toString().contains('{')) && i + 1 < lines.length) {
        final n = lines[++i];
        sb.write(' ${n.trim()}');
        depth += '{'.allMatches(n).length - '}'.allMatches(n).length;
      }
      decls.add(sb.toString());
    } else if (l.trim().isNotEmpty) {
      decls.add(l.trim());
    }
  }
  if (text.isEmpty) return 0;

  for (final d in decls) {
    final mm = macro.firstMatch(d);
    if (mm != null) {
      final kind = mm[1]!;
      final a = mm[2]!.split(',').map((s) => s.trim()).toList();
      if (kind.endsWith('c')) {
        final conv = a[2].replaceFirst('Inst::', '');
        out.writeln('inst;$section;$kind;${a[0]};${a[1]};$conv;'
            '${a.sublist(3).join(',')}');
      } else {
        final n = int.parse(kind.substring(0, kind.length - 1));
        if (a.length != n + 2) throw StateError('bad macro `$d`');
        out.writeln('inst;$section;$kind;${a[0]};${a[1]};;'
            '${a.sublist(2).join(',')}');
      }
      count++;
      continue;
    }
    final um = usingRe.firstMatch(d);
    if (um != null) {
      out.writeln('using;$section;${um[1]}');
      continue;
    }
    if (d.startsWith('inline') || d.startsWith('template<')) {
      final fm = RegExp(r'^(?:template<[^>]*>\s*)?inline\s+(?:ASMJIT_\w+\s+)*'
              r'([\w&:]+)\s+(\w+)\((.*?)\)\s*(?:const\s*)?(?:noexcept\s*)?'
              r'\{(.*)\}$')
          .firstMatch(d);
      if (fm == null) throw StateError('unexpected declaration `$d`');
      final ret = fm[1]!, name = fm[2]!, params = fm[3]!, body = fm[4]!;
      if (name == '_add_inst_options') {
        // The protected helper of the options below.
        if (body.trim() !=
            '_emitter()->add_inst_options(options); return *_emitter();') {
          throw StateError('unexpected `$d`');
        }
      } else if (ret == 'This&') {
        out.writeln('opt;$section;$name;${_types(params)};${_optAction(body)}');
        count++;
      } else if (ret == 'Error' &&
          RegExp(r'return _emitter\(\)->(?:_emitI|emit)\(Inst::kId')
              .hasMatch(body)) {
        final em = RegExp(r'return _emitter\(\)->(?:_emitI|emit)\(Inst::kId'
                r'(\w+)\s*(?:,(.*))?\);\s*$')
            .firstMatch(body.trim())!;
        final ops = em[2] == null ? '' : _norm(em[2]!);
        out.writeln('fn;$section;$name;${_types(params)};${em[1]};$ops');
        count++;
      } else if (ret == 'Gp' || ret == 'Mem' || ret == 'Error') {
        out.writeln(
            'helper;$section;$name;${params.replaceAll(RegExp(r'\s+'), ' ')}');
      } else {
        throw StateError('unexpected declaration `$d`');
      }
      continue;
    }
    // Everything else must be scaffolding (access specifiers, type aliases,
    // the `_emitter()` accessors, comments).
    final known = [
      RegExp(r'^(public|protected|private):$'),
      RegExp(r'^using \w+ = \w+;$'),
      RegExp(r'^struct Emitter(Explicit|Implicit)T'),
      RegExp(r'^ASMJIT_ATTRIBUTE_NO_SANITIZE_UNDEF ASMJIT_INLINE_NODEBUG'),
      RegExp(r'^\}?$'),
    ];
    if (!known.any((r) => r.hasMatch(d))) {
      throw StateError('unexpected line in $section: `$d`');
    }
  }
  return count;
}

/// The action of an option function: `options=A|B`, `extra=reg` and/or
/// `alias=name`.
String _optAction(String body) {
  final parts = <String>[];
  final b = body.trim();
  final extra =
      RegExp(r'_emitter\(\)->_extra_reg\.init\((\w+)\);').firstMatch(b);
  if (extra != null) parts.add('extra=${extra[1]}');
  final opts = RegExp(
          r'return (?:EmitterExplicitT<This>::)?_add_inst_options\(([^)]*)\);')
      .firstMatch(b);
  final alias = RegExp(r'^return (\w+)\((\w*)\);$').firstMatch(b);
  if (opts != null) {
    parts.add(
        'options=${opts[1]!.replaceAll('InstOptions::', '').replaceAll(' ', '')}');
  } else if (alias != null) {
    parts.add('alias=${alias[1]}');
  } else if (!b.endsWith('return *_emitter();') || extra == null) {
    throw StateError('unexpected option body `$b`');
  }
  return parts.join(',');
}
