// Generates lib/src/asmjit/x86/x86_emitter.g.dart (a part of
// lib/src/asmjit/x86/x86_emitter.dart) from assets/db/x86_emitter.txt,
// the typed instruction API of upstream asmjit/x86/x86emitter.h vendored by
// tool/vendor_x86_emitter.dart:
//
//  * `X86EmitterExplicit` (`x86::EmitterExplicitT`): the instructions with
//    explicit operands, the register/memory helpers (`zax()`, `ptrZsi()`...),
//    `db()`/`dw()`/`dd()`/`dq()` and the instruction options (`short_()`,
//    `lock()`, `rep(zcx)`, `k(k1)`, `z()`, `rnSae()`...);
//  * `X86EmitterImplicit` (`x86::EmitterImplicitT`): adds the forms with
//    implicit operands (`div(r)`, `movsb()`, `rep()`, `ret()`...).
//
// See tool/emitter_gen_common.dart for the mapping of the C++ overload sets
// to Dart methods. The instruction ids are checked against
// lib/src/asmjit/x86/x86_inst_db.g.dart.
//
// Usage: dart run tool/gen_x86_emitter.dart
import 'dart:io';

import 'emitter_gen_common.dart';

const _kinds = {
  'G': Kind('G', 'X86Gp', true, r'$ is X86Gp'),
  'V': Kind('V', null, true, r'_isVec($)'),
  'M': Kind('M', 'BaseMem', true, r'$ is BaseMem'),
  'I': Kind('I', null, false, r'_isImm($)'),
  'L': Kind('L', null, false, r'_isLabel($)'),
  'K': Kind('K', 'X86KReg', true, r'$ is X86KReg'),
  'm': Kind('m', 'X86Mm', true, r'$ is X86Mm'),
  's': Kind('s', 'X86St', true, r'$ is X86St'),
  'b': Kind('b', 'X86Bnd', true, r'$ is X86Bnd'),
  'S': Kind('S', 'X86SReg', true, r'$ is X86SReg'),
  'C': Kind('C', 'X86CReg', true, r'$ is X86CReg'),
  'D': Kind('D', 'X86DReg', true, r'$ is X86DReg'),
  'T': Kind('T', 'X86Tmm', true, r'$ is X86Tmm'),
  'c': Kind('c', 'X86Cond', false, r'$ is X86Cond'),
};

/// Kind of an upstream operand type (`Gp_ZAX`, `DS_ZSI`, `XMM0` are
/// documentation aliases of `Gp`, `Mem` and `Vec`).
String _kindOf(String type) {
  if (type == 'Gp' || type.startsWith('Gp_')) return 'G';
  if (type == 'Vec' || type == 'XMM0') return 'V';
  if (type == 'Mem' || RegExp(r'^(DS|ES)_Z\w\w$').hasMatch(type)) return 'M';
  return switch (type) {
    'Imm' => 'I',
    'Label' => 'L',
    'KReg' => 'K',
    'Mm' => 'm',
    'St' => 's',
    'Bnd' => 'b',
    'SReg' => 'S',
    'CReg' => 'C',
    'DReg' => 'D',
    'Tmm' => 'T',
    'CondCode' => 'c',
    _ => throw StateError('unknown operand type $type'),
  };
}

/// The upstream helpers the template below ports (`dstruct()` copies a C++
/// struct, which Dart does not have).
const _helpers = {
  'gpz', 'zax', 'zcx', 'zdx', 'zbx', 'zsp', 'zbp', 'zsi', 'zdi', //
  'ptr_base', 'ptr_zax', 'ptr_zcx', 'ptr_zdx', 'ptr_zbx', 'ptr_zsp',
  'ptr_zbp', 'ptr_zsi', 'ptr_zdi', 'intptr_ptr', 'intptr_ptr_abs',
  'db', 'dw', 'dd', 'dq', 'dstruct',
};

void main() => generateX86Emitter();

void generateX86Emitter(
    {String input = 'assets/db/x86_emitter.txt',
    String instDb = 'lib/src/asmjit/x86/x86_inst_db.g.dart',
    String output = 'lib/src/asmjit/x86/x86_emitter.g.dart'}) {
  final ids = {
    for (final m in RegExp(r'static const int k(\w+) = \d+;')
        .allMatches(File(instDb).readAsStringSync()))
      m[1]!
  };
  final rows = [
    for (final l in File(input).readAsLinesSync())
      if (l.isNotEmpty && !l.startsWith('#')) l.split(';')
  ];

  final aliases = {
    for (final r in rows)
      if (r[0] == 'alias') r[1]: r[2]
  };
  String idOf(String upId) {
    final id = aliases[upId] ?? upId;
    if (!ids.contains(id)) throw StateError('X86InstId.k$id not found');
    return 'X86InstId.k$id';
  }

  final suffixes = rows.firstWhere((r) => r[0] == 'cond')[1].split(',');
  final condTable = rows.firstWhere((r) => r[0] == 'condtable')[1].split(',');
  final convs = {
    for (final r in rows)
      if (r[0] == 'condconv') r[1]: r[2]
  };

  for (final r in rows.where((r) => r[0] == 'helper')) {
    if (!_helpers.contains(r[2])) {
      throw StateError('upstream helper ${r[2]}(${r[3]}) is not ported');
    }
  }

  final explicit = <String, Method>{};
  final implicit = <String, Method>{};
  Method methodOf(String section, String name) =>
      (section == 'explicit' ? explicit : implicit)
          .putIfAbsent(name, () => Method(name));

  Overload ov(List<String> types) => Overload(types.map(_kindOf).join(), types);

  var declCount = 0;
  for (final r in rows.where((r) => r[0] == 'inst')) {
    final section = r[1], macro = r[2], name = r[3], id = r[4], conv = r[5];
    final types = r[6].isEmpty ? <String>[] : r[6].split(',');
    declCount++;
    if (macro.endsWith('c')) {
      // NAME(cc, ...) and NAME##suffix(...) for every condition.
      final convId = convs[conv] ?? (throw StateError('unknown $conv'));
      if (convId != id) throw StateError('$name: $conv is not $id');
      final fn = 'x86${conv[0].toUpperCase()}${camelCase(conv).substring(1)}';
      methodOf(section, name).add(
          '$fn(o0)',
          [for (var i = 0; i < types.length; i++) 'o${i + 1}'],
          ov(['CondCode', ...types]));
      for (final s in suffixes) {
        methodOf(section, '$name$s').add(idOf('$id$s'), null, ov(types));
      }
    } else {
      methodOf(section, name).add(idOf(id), null, ov(types));
    }
  }
  for (final r in rows.where((r) => r[0] == 'fn')) {
    final section = r[1], name = r[2];
    final types = r[3].isEmpty ? <String>[] : r[3].split(',');
    final ops = r[5].isEmpty ? <String>[] : _splitOps(r[5]);
    declCount++;
    methodOf(section, name)
        .add(idOf(r[4]), ops.map(_opExpr).toList(), ov(types));
  }

  // Upstream `EmitterImplicitT` brings the explicit overloads of a name into
  // scope with `using`; Dart's override must accept them anyway, so the
  // implicit method has the union of both.
  for (final m in implicit.values) {
    final e = explicit[m.name];
    if (e == null) continue;
    m.isOverride = true;
    for (final v in e.variants) {
      for (final o in v.overloads) {
        m.add(v.idExpr, v.ops, o);
      }
    }
  }

  final opts = {
    'explicit': [
      for (final r in rows)
        if (r[0] == 'opt' && r[1] == 'explicit') r
    ],
    'implicit': [
      for (final r in rows)
        if (r[0] == 'opt' && r[1] == 'implicit') r
    ],
  };

  final sb = StringBuffer()
    ..writeln('// GENERATED FILE - DO NOT EDIT')
    ..writeln('// Generated by tool/gen_x86_emitter.dart')
    ..writeln('// Source: assets/db/x86_emitter.txt (upstream x86emitter.h)')
    ..writeln()
    ..writeln('// ignore_for_file: unnecessary_null_comparison, '
        'unnecessary_non_null_assertion')
    ..writeln()
    ..writeln("part of 'x86_emitter.dart';")
    ..writeln();

  // CondCode -> instruction id tables.
  for (final e in convs.entries) {
    final fn = 'x86${e.key[0].toUpperCase()}${camelCase(e.key).substring(1)}';
    final table = '_k${e.value}FromCond';
    sb
      ..writeln(
          '/// `Inst::${e.key}()` (x86globals.h): the `${e.value.toLowerCase()}cc` '
          'instruction of [cc].')
      ..writeln('int $fn(X86Cond cc) => $table[cc.code];')
      ..writeln()
      ..writeln('const $table = <int>[');
    for (final c in condTable) {
      sb.writeln('  ${idOf('${e.value}$c')},');
    }
    sb
      ..writeln('];')
      ..writeln();
  }

  sb
    ..writeln('/// `x86::EmitterExplicitT`: the x86 instructions with explicit '
        'operands,')
    ..writeln('/// shared by [X86Assembler], [X86Builder] and [X86Compiler].')
    ..writeln(
        'mixin X86EmitterExplicit<This extends X86EmitterExplicit<This>> {')
    ..write(_explicitTemplate);
  _writeOptions(sb, opts['explicit']!, false);
  sb.writeln('  // Instructions');
  sb.writeln();
  for (final m in explicit.values) {
    sb.writeln(renderMethod(m, _kinds));
  }
  sb
    ..writeln('}')
    ..writeln()
    ..writeln('/// `x86::EmitterImplicitT`: adds the x86 instructions with '
        'implicit operands')
    ..writeln('/// (used by [X86Assembler] and [X86Builder]; [X86Compiler] '
        'needs explicit')
    ..writeln('/// operands for the register allocator).')
    ..writeln('mixin X86EmitterImplicit<This extends X86EmitterExplicit<This>>')
    ..writeln('    on X86EmitterExplicit<This> {');
  _writeOptions(sb, opts['implicit']!, true);
  sb.writeln('  // Instructions');
  sb.writeln();
  for (final m in implicit.values) {
    sb.writeln(renderMethod(m, _kinds));
  }
  sb.writeln('}');

  File(output).writeAsStringSync(sb.toString());
  print('x86 emitter: $declCount upstream declarations, '
      '${explicit.length} explicit + ${implicit.length} implicit methods '
      '-> $output');
}

List<String> _splitOps(String s) {
  final out = <String>[];
  var depth = 0, start = 0;
  for (var i = 0; i < s.length; i++) {
    if (s[i] == '(') depth++;
    if (s[i] == ')') depth--;
    if (s[i] == ',' && depth == 0) {
      out.add(s.substring(start, i));
      start = i + 1;
    }
  }
  out.add(s.substring(start));
  return out;
}

/// Dart expression of an operand of a hand-written upstream function.
String _opExpr(String op) {
  if (RegExp(r'^o\d$').hasMatch(op)) return op;
  final ptr = RegExp(r'^ptr_(z\w\w)\((-?\d+),(\d+)\)$').firstMatch(op);
  if (ptr != null) {
    return 'ptr${ptr[1]![0].toUpperCase()}${ptr[1]!.substring(1)}'
        '(${ptr[2]}, ${ptr[3]})';
  }
  if (const {'al', 'ax', 'eax', 'rax'}.contains(op)) return 'X86Gp.$op';
  throw StateError('unknown operand expression `$op`');
}

void _writeOptions(StringBuffer sb, List<List<String>> opts, bool isImplicit) {
  sb
    ..writeln('  // Options')
    ..writeln();
  final names = {for (final r in opts) r[2]};
  for (final r in opts) {
    final name = camelCase(r[2]);
    final param = r[3];
    final actions = {
      for (final a in r[4].split(','))
        if (a.isNotEmpty) a.split('=')[0]: a.split('=')[1]
    };
    // In the implicit mixin `rep()` hides the explicit `rep(zcx)`; Dart's
    // override keeps the optional counter register.
    final override = isImplicit &&
        const {'rep', 'repe', 'repz', 'repne', 'repnz'}.contains(r[2]);
    final p = switch (param) {
      '' => override ? '[X86Gp? zcx]' : '',
      'Gp' => 'X86Gp zcx',
      'KReg' => 'X86KReg kreg',
      _ => throw StateError('unknown option parameter $param'),
    };
    sb.writeln('  /// `${r[2]}()`.');
    if (override) sb.writeln('  @override');
    if (actions.containsKey('alias')) {
      final target = actions['alias']!;
      if (!names.contains(target)) throw StateError('unknown option $target');
      final arg = param.isNotEmpty || override ? 'zcx' : '';
      sb.writeln('  This $name($p) => ${camelCase(target)}($arg);');
      sb.writeln();
      continue;
    }
    final options = actions['options']
        ?.split('|')
        .map((o) => 'X86EmitOptions.$o')
        .join(' | ');
    final extra = actions['extra'];
    final body = <String>[
      if (extra != null) 'extraReg = $extra;',
      if (override && extra == null) 'if (zcx != null) extraReg = zcx;',
      if (options != null) 'instOptions |= $options;',
      'return this as This;',
    ];
    sb.writeln('  This $name($p) {');
    for (final b in body) {
      sb.writeln('    $b');
    }
    sb.writeln('  }');
    sb.writeln();
  }
}

/// The emission hooks and the register, memory and embed helpers of
/// `EmitterExplicitT` (hand-ported; the instruction methods are generated).
const _explicitTemplate = r'''
  // Emitter hooks

  /// Emits [instId] with [ops] (`_emitI()` -> `_emit()`): registers, memory
  /// operands, `int`/[Imm] immediates and [Label]s.
  void emit(int instId, List<Object> ops);

  /// Options of the next instruction (`inst_options()`, [X86EmitOptions]).
  int get instOptions;
  set instOptions(int value);

  /// Extra register of the next instruction (`extra_reg()`: the REP
  /// counter or the AVX-512 `{k}` selector).
  set extraReg(BaseReg? reg);

  /// The target environment (`environment()`).
  Environment get environment;

  /// Creates a label (`new_label()`).
  Label newLabel();

  /// Binds [label] to the current position (`bind()`).
  void bind(Label label);

  /// `emit_prolog()`, `emit_epilog()` and `emit_args_assignment()` of
  /// `BaseEmitter` (`x86::EmitHelper`).
  AsmJitError emitProlog(FuncFrame frame);
  AsmJitError emitEpilog(FuncFrame frame);
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args);

  /// `embed_uint8()` ... `embed_uint64()`.
  void embedUInt8(int value, [int repeatCount = 1]);
  void embedUInt16(int value, [int repeatCount = 1]);
  void embedUInt32(int value, [int repeatCount = 1]);
  void embedUInt64(int value, [int repeatCount = 1]);

  // Native registers

  /// `register_size()`: 4 or 8 by the target architecture.
  int get registerSize => environment.arch.is64Bit ? 8 : 4;

  /// `is_32bit()` / `is_64bit()`: the target architecture is X86 / X64.
  bool get is32Bit => environment.arch.is32Bit;
  bool get is64Bit => environment.arch.is64Bit;

  /// `gpz(id)` / `gpz(reg)`: the 32-bit or 64-bit GP register of the given
  /// id (or of [idOrReg]'s id) by the target architecture.
  X86Gp gpz(Object idOrReg) {
    final id = idOrReg is X86Gp ? idOrReg.id : idOrReg as int;
    return environment.arch.is64Bit ? X86Gp.r64(id) : X86Gp.r32(id);
  }

  // `Gp::kIdAx` (0) ... `Gp::kIdDi` (7).
  X86Gp zax() => gpz(0);
  X86Gp zcx() => gpz(1);
  X86Gp zdx() => gpz(2);
  X86Gp zbx() => gpz(3);
  X86Gp zsp() => gpz(4);
  X86Gp zbp() => gpz(5);
  X86Gp zsi() => gpz(6);
  X86Gp zdi() => gpz(7);

  // Native pointers

  /// `ptr_base()`: `[gpz(baseId) + off]` of [size] bytes.
  X86Mem ptrBase(int baseId, [int off = 0, int size = 0]) =>
      X86Mem.base(gpz(baseId), disp: off, size: size);

  X86Mem ptrZax([int off = 0, int size = 0]) => ptrBase(0, off, size);
  X86Mem ptrZcx([int off = 0, int size = 0]) => ptrBase(1, off, size);
  X86Mem ptrZdx([int off = 0, int size = 0]) => ptrBase(2, off, size);
  X86Mem ptrZbx([int off = 0, int size = 0]) => ptrBase(3, off, size);
  X86Mem ptrZsp([int off = 0, int size = 0]) => ptrBase(4, off, size);
  X86Mem ptrZbp([int off = 0, int size = 0]) => ptrBase(5, off, size);
  X86Mem ptrZsi([int off = 0, int size = 0]) => ptrBase(6, off, size);
  X86Mem ptrZdi([int off = 0, int size = 0]) => ptrBase(7, off, size);

  /// `intptr_ptr()`: a memory operand of [registerSize] bytes, as upstream's
  /// overloads: `(Gp|Label base, [offset])`, `(Gp|Label base, Gp|Vec index,
  /// [shift, offset])`, `(int address)` and `(int address, Gp index,
  /// [shift])`.
  X86Mem intptrPtr(Object base, [Object? indexOrOffset, int shift = 0,
      int offset = 0]) {
    final size = registerSize;
    if (base is int) {
      if (indexOrOffset == null) {
        return X86Mem(displacement: base, size: size);
      }
      return X86Mem(
          index: indexOrOffset as BaseReg,
          scale: 1 << shift,
          displacement: base,
          size: size);
    }
    final b = base is Label ? null : base as BaseReg;
    final label = base is Label ? base : null;
    if (indexOrOffset is BaseReg) {
      return X86Mem(
          base: b,
          label: label,
          index: indexOrOffset,
          scale: 1 << shift,
          displacement: offset,
          size: size);
    }
    return X86Mem(
        base: b,
        label: label,
        displacement: (indexOrOffset as int?) ?? 0,
        size: size);
  }

  /// `intptr_ptr_abs()`: an absolute address encoded as `[disp32]`
  /// (`AddrType::kAbs`), or with an index as `AddrType::kRel`.
  X86Mem intptrPtrAbs(int base, [BaseReg? index, int shift = 0]) => index == null
      ? X86Mem(displacement: base, size: registerSize, addrType: 1)
      : X86Mem(
          index: index,
          scale: 1 << shift,
          displacement: base,
          size: registerSize,
          addrType: 2);

  // Embed

  /// Embeds 8-bit integer data (`db()`).
  void db(int x, [int repeatCount = 1]) => embedUInt8(x, repeatCount);

  /// Embeds 16-bit integer data (`dw()`).
  void dw(int x, [int repeatCount = 1]) => embedUInt16(x, repeatCount);

  /// Embeds 32-bit integer data (`dd()`).
  void dd(int x, [int repeatCount = 1]) => embedUInt32(x, repeatCount);

  /// Embeds 64-bit integer data (`dq()`).
  void dq(int x, [int repeatCount = 1]) => embedUInt64(x, repeatCount);

''';
