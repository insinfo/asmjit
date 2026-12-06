// Records where clang passes the arguments and return values of the A32
// AAPCS cases (test/support/a32_aapcs.dart): test/data/a32_aapcs_clang.txt.
//
// **No upstream counterpart** (upstream has no AArch32 backend). For each
// signature and argument, the C function `T f(args...) { return arg_i; }`
// is compiled by clang for armv7a-linux-gnueabihf (hard-float) and
// armv7a-linux-gnueabi with -mfloat-abi=soft (soft-float); the instruction
// that moves the argument to the return location (`mov r0, r2`, `vmov.f32
// s0, s1`, `ldr r0, [sp, #8]`, `vldr d0, [sp]`...) gives its location, no
// instruction means it already is in the return location. The return
// location comes from `T g(T *p) { return *p; }` (the destination of the
// load). The format is the one of `a32AapcsLocations()`.
//
// Usage: dart run tool/gen_a32_aapcs_goldens.dart [path/to/clang]
import 'dart:io';

import '../test/support/a32_aapcs.dart';

String _clang(List<String> args) {
  if (args.isNotEmpty) return args[0];
  for (final p in [
    '/opt/homebrew/opt/llvm/bin/clang',
    '/usr/local/opt/llvm/bin/clang',
  ]) {
    if (File(p).existsSync()) return p;
  }
  return 'clang';
}

/// The bodies (instructions) of the functions of the assembly [text], by
/// name.
Map<String, List<String>> _functions(String text) {
  final out = <String, List<String>>{};
  List<String>? cur;
  for (final raw in text.split('\n')) {
    final line = raw.split('@')[0].trimRight();
    if (line.isEmpty) continue;
    final label = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*):').firstMatch(line);
    if (label != null) {
      cur = out[label[1]!] = [];
      continue;
    }
    final t = line.trim();
    if (t.startsWith('.') || cur == null) continue;
    cur.add(t.replaceAll('\t', ' ').replaceAll(RegExp(r' +'), ' '));
  }
  return out;
}

String _mem(String m) {
  final r = RegExp(r'^\[sp(?:, #(-?\d+))?\]$').firstMatch(m.trim());
  if (r == null) throw FormatException('memory operand $m');
  return '[sp+${r[1] ?? '0'}]';
}

/// The location read by the instructions [body] of `return arg;`, given
/// the return location [ret] (`r0`, `r0:r1`, `s0` or `d0`).
String _location(List<String> body, String ret) {
  final parts = ret.split(':');
  final locs = List<String?>.from(parts);
  for (final inst in body) {
    if (inst == 'bx lr') break;
    final sp = inst.indexOf(' ');
    final op = inst.substring(0, sp);
    final args = inst.substring(sp + 1);
    final ops = <String>[];
    var depth = 0;
    var start = 0;
    for (var i = 0; i < args.length; i++) {
      if (args[i] == '[') depth++;
      if (args[i] == ']') depth--;
      if (args[i] == ',' && depth == 0) {
        ops.add(args.substring(start, i).trim());
        start = i + 1;
      }
    }
    ops.add(args.substring(start).trim());

    switch (op) {
      case 'ldrd':
        final m = _mem(ops[2]);
        final off = int.parse(RegExp(r'\+(-?\d+)').firstMatch(m)![1]!);
        locs[parts.indexOf(ops[0])] = m;
        locs[parts.indexOf(ops[1])] = '[sp+${off + 4}]';
      case 'ldm':
        // `ldm sp, {r0, r1}`: the words at SP.
        final base = ops[0].replaceAll('!', '');
        if (base != 'sp') throw FormatException('unexpected instruction $inst');
        final regs = inst
            .substring(inst.indexOf('{') + 1, inst.indexOf('}'))
            .split(', ');
        for (final (k, reg) in regs.indexed) {
          locs[parts.indexOf(reg)] = '[sp+${k * 4}]';
        }
      case 'ldr' || 'ldrb' || 'ldrsb' || 'ldrh' || 'ldrsh' || 'vldr':
        locs[parts.indexOf(ops[0])] = _mem(ops[1]);
      case 'mov' ||
            'vmov.f32' ||
            'vmov.f64' ||
            'sxtb' ||
            'uxtb' ||
            'sxth' ||
            'uxth':
        locs[parts.indexOf(ops[0])] = ops[1];
      default:
        throw FormatException('unexpected instruction $inst');
    }
  }
  return locs.join(':');
}

void main(List<String> args) {
  final clang = _clang(args);
  final out = StringBuffer()
    ..writeln('# Locations of the arguments and return values of the A32 AAPCS')
    ..writeln('# cases as clang passes them '
        '(tool/gen_a32_aapcs_goldens.dart).')
    ..writeln('# <abi> <signature> = <arg> <arg> ... ; <ret>');

  for (final hardFloat in [true, false]) {
    final source = StringBuffer();
    for (final MapEntry(key: name, value: (_, t)) in a32AapcsTypes.entries) {
      source.writeln('$t ret_$name($t *p) { return *p; }');
    }
    for (final (si, sig) in a32AapcsSignatures.indexed) {
      final argTypes = a32AapcsArgs(sig);
      final params = [
        for (final (i, a) in argTypes.indexed) '${a32AapcsTypes[a]!.$2} a$i'
      ].join(', ');
      for (final (i, a) in argTypes.indexed) {
        final t = a32AapcsTypes[a]!.$2;
        source.writeln('$t f_${si}_$i($params) { return a$i; }');
      }
    }
    final dir = Directory.systemTemp.createTempSync('a32_aapcs');
    try {
      final c = File('${dir.path}/aapcs.c')..writeAsStringSync('$source');
      final r = Process.runSync(clang, [
        if (hardFloat)
          '--target=armv7a-linux-gnueabihf'
        else ...[
          '--target=armv7a-linux-gnueabi',
          '-mfloat-abi=soft',
        ],
        '-O2',
        '-S',
        '-o',
        '-',
        c.path,
      ]);
      if (r.exitCode != 0) throw StateError('clang: ${r.stderr}');
      final fns = _functions(r.stdout as String);
      String retLocOf(String type) {
        final retBody = fns['ret_$type']!;
        final load = retBody.first;
        if (load.startsWith('ldrd ')) {
          final ops = load.substring(5).split(', ');
          return '${ops[0]}:${ops[1]}';
        }
        if (load.startsWith('ldm ')) {
          // `ldm r0, {r0, r1}`.
          return RegExp(r'\{(.*)\}')
              .firstMatch(load)![1]!
              .split(', ')
              .join(':');
        }
        final first = load.split(' ')[1].replaceAll(',', '');
        final second = retBody[1];
        if (second.startsWith('ldr ')) {
          return '$first:${second.split(' ')[1].replaceAll(',', '')}';
        }
        return first;
      }

      for (final (si, sig) in a32AapcsSignatures.indexed) {
        final argTypes = a32AapcsArgs(sig);
        final retLoc = retLocOf(a32AapcsRet(sig));
        final locs = [
          for (final (i, type) in argTypes.indexed)
            _checked(fns['f_${si}_$i']!, retLocOf(type))
        ];
        out.writeln('${hardFloat ? 'hard' : 'soft'} $sig = '
            '${[...locs, ';', retLoc].join(' ')}');
      }
    } finally {
      dir.deleteSync(recursive: true);
    }
  }

  File('test/data/a32_aapcs_clang.txt').writeAsStringSync('$out');
  stdout.writeln('wrote test/data/a32_aapcs_clang.txt');
}

String _checked(List<String> body, String ret) {
  try {
    return _location(body, ret);
  } catch (e) {
    throw StateError('$e in $body (return location $ret)');
  }
}
