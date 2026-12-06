// Generates the RISC-V instruction database and typed instruction API from
// the official RISC-V opcode database (riscv/riscv-opcodes), vendored in
// assets/db/riscv-opcodes/ by tool/vendor_riscv_opcodes.dart:
//
//   lib/src/asmjit/riscv/rv_inst_db.g.dart  RVInstId, kRVInstDb, RVCsr
//   lib/src/asmjit/riscv/rv_emitter.g.dart  the RVEmitterExplicit mixin
//
// Upstream asmjit has no RISC-V backend, so there is no upstream table to
// port: everything that is encoded comes from riscv-opcodes (the `match`
// and `mask` of each instruction from its fixed bit ranges, the field
// positions from arg_lut.csv and the immediate bit scrambling from the
// `latex_mapping` table, imm_fields.csv). What the data does not describe
// is the assembly syntax (operand order, `offset(base)` memory operands)
// and a few assembler conventions; they are derived below by documented
// rules (`_layout()`), following the RISC-V Assembly Programmer's Manual
// and LLVM, which the goldens (test/data/rv64_*.txt) check byte for byte.
//
// Usage: dart run tool/gen_rv_db.dart
import 'dart:io';

const _dir = 'assets/db/riscv-opcodes';

/// RVExt bits of each vendored file (lib/src/asmjit/riscv/rv_instdb.dart).
const _fileExt = {
  'rv_i': 0x0001,
  'rv64_i': 0x0001 | 0x0100,
  'rv_m': 0x0002,
  'rv64_m': 0x0002 | 0x0100,
  'rv_a': 0x0004,
  'rv64_a': 0x0004 | 0x0100,
  'rv_f': 0x0008,
  'rv64_f': 0x0008 | 0x0100,
  'rv_d': 0x0010,
  'rv64_d': 0x0010 | 0x0100,
  'rv_c': 0x0020,
  'rv64_c': 0x0020 | 0x0100,
  'rv_c_d': 0x0020 | 0x0010,
  'rv_zicsr': 0x0040,
  'rv_zifencei': 0x0080,
};

/// Deprecated names riscv-opcodes still lists (`scall`/`sbreak`, the old
/// names of `ecall`/`ebreak`), which LLVM does not accept.
const _skippedPseudos = {'scall', 'sbreak'};

/// Port additions: aliases of the RISC-V Assembly Programmer's Manual that
/// riscv-opcodes does not list, in riscv-opcodes syntax.
const _portPseudos = [
  // not rd, rs = xori rd, rs, -1
  r'$pseudo_op rv_i::xori not rd rs1 31..20=0xfff 14..12=4 6..2=0x04 1..0=3',
  // negw rd, rs = subw rd, x0, rs
  r'$pseudo_op rv64_i::subw negw rd rs2 31..25=32 19..15=0 14..12=0 '
      r'6..2=0x0E 1..0=3',
];

/// Port additions: instruction sequences expanded by the assembler, with
/// their assembly operands (`G` register, `I` 64-bit immediate, `L` label or
/// address).
const _macros = {
  'li': 'GI', // lui/addi(w)/slli... (LLVM RISCVMatInt)
  'la': 'GL', // auipc rd, %pcrel_hi(sym); addi rd, rd, %pcrel_lo(sym)
  'call': 'L', // auipc ra, ...; jalr ra, ...(ra)
  'tail': 'L', // auipc t1, ...; jalr zero, ...(t1)
};

/// Exact conversions whose rounding mode defaults to `rne` and is not
/// printed then (LLVM `FRMArgLegacy`).
const _legacyRm = {'fcvt.d.w', 'fcvt.d.wu', 'fcvt.d.s'};

/// Assembly syntax that cannot be derived from the fields: `sp` is written
/// although not encoded, and `c.nop` takes no operand (its immediate is a
/// HINT encoding).
const _syntaxOverrides = {
  'c.nop': <String>[],
  'c.addi4spn': ['rd_p', 'sp', 'c_nzuimm10'],
  'c.addi16sp': ['sp', 'c_nzimm10hi', 'c_nzimm10lo'],
};

/// Fields that hold a register.
const _regFields = {
  'rd', 'rs1', 'rs2', 'rs3', 'fd', 'fs1', 'fs2', 'fs3', //
  'rd_p', 'rs1_p', 'rs2_p', 'fd_p', 'fs2_p', 'rd_rs1_n0', 'rd_rs1_p',
  'rd_rs1', 'rd_n2', 'rd_n0', 'rs1_n0', 'c_rs2_n0', 'c_rs1_n0', 'c_rs2',
  'c_fs2',
};

/// Register fields written first in the assembly syntax.
const _destFields = {
  'rd', 'fd', 'rd_p', 'fd_p', 'rd_rs1_n0', 'rd_rs1_p', 'rd_rs1', 'rd_n2', //
  'rd_n0',
};

/// Fields that are not part of an immediate.
const _nonImmFields = {'csr', 'pred', 'succ', 'fm', 'rm', 'aq', 'rl'};

/// Immediate fields of pc-relative targets.
const _relFields = {
  'jimm20', 'bimm12hi', 'bimm12lo', 'c_imm12', 'c_bimm9lo', 'c_bimm9hi', //
};

// RVOpKind / RVOpFlags values (lib/src/asmjit/riscv/rv_instdb.dart).
const _kGp = 0, _kFp = 1, _kMem = 2, _kImm = 3, _kRel = 4;
const _kCsr = 5, _kFence = 6, _kRm = 7, _kSp = 8;
const _fSigned = 0x0001, _fNonZero = 0x0002, _fUpper = 0x0004;
const _fRegCompressed = 0x0010, _fRegNonZero = 0x0020, _fRegNotSp = 0x0040;
const _fBaseSp = 0x0080, _fOptional = 0x0100, _fLegacyRm = 0x0200;
const _kindNames = [
  'kGp', 'kFp', 'kMem', 'kImm', 'kRel', 'kCsr', 'kFence', 'kRm', 'kSp', //
];

class _Inst {
  final String name;
  final String file;
  int ext;
  final bool pseudo;
  int match = 0;
  int mask = 0;
  final List<String> args = [];
  final Map<String, String> aliases = {};

  _Inst(this.name, this.file, this.ext, this.pseudo);

  int get size => (match & 3) == 3 ? 4 : 2;

  _Inst copyAs(String name) => _Inst(name, file, ext, pseudo)
    ..match = match
    ..mask = mask
    ..args.addAll(args)
    ..aliases.addAll(aliases);
}

class _Op {
  final int kind;
  int flags = 0;
  final List<int> fields = [];
  final List<int> scatter = [];
  int immLo = 0;
  int immHi = -1;
  int defaultValue = 0;

  /// The name of the operand in the syntax of the comments.
  String name = '';
  _Op(this.kind);

  String toDart() {
    final a = <String>['RVOpKind.${_kindNames[kind]}'];
    if (flags != 0) a.add('flags: 0x${flags.toRadixString(16)}');
    if (fields.isNotEmpty) {
      a.add('fields: [${fields.map(_hex).join(', ')}]');
    }
    if (scatter.isNotEmpty) {
      a.add('scatter: [${scatter.map(_hex).join(', ')}]');
      a.add('immLo: $immLo');
      a.add('immHi: $immHi');
    } else if (immHi >= 0) {
      a.add('immHi: $immHi');
    }
    if (defaultValue != 0) a.add('defaultValue: $defaultValue');
    return 'RVOpSpec(${a.join(', ')})';
  }
}

String _hex(int v) => '0x${v.toRadixString(16).padLeft(4, '0')}';
String _hex32(int v) => '0x${v.toRadixString(16).padLeft(8, '0')}';

late Map<String, (int, int)> _argLut;
late Map<String, String> _immPatterns;

void main() => generateRVDb();

void generateRVDb({
  String dbOutput = 'lib/src/asmjit/riscv/rv_inst_db.g.dart',
  String emitterOutput = 'lib/src/asmjit/riscv/rv_emitter.g.dart',
}) {
  _argLut = {
    for (final l in File('$_dir/arg_lut.csv').readAsLinesSync())
      if (l.trim().isNotEmpty)
        _unquote(l.split(',')[0]): (
          int.parse(l.split(',')[1].trim()),
          int.parse(l.split(',')[2].trim())
        )
  };
  _immPatterns = {
    for (final l in File('$_dir/imm_fields.csv').readAsLinesSync())
      if (l.isNotEmpty && !l.startsWith('#'))
        _unquote(l.substring(0, l.indexOf(','))):
            _unquote(l.substring(l.indexOf(',') + 1))
                .replaceAll(r'$\\vert$', '|')
                .replaceAll(r'$\vert$', '|')
  };

  // Instructions and aliases of every file.
  final real = <String, _Inst>{};
  final pseudoLines = <(String, String)>[];
  for (final file in _fileExt.keys) {
    for (var line in File('$_dir/extensions/$file').readAsLinesSync()) {
      line = line.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith(r'$pseudo_op')) {
        pseudoLines.add((file, line));
        continue;
      }
      if (line.startsWith(r'$')) throw StateError('unsupported: $line');
      final tokens = line.split(RegExp(r'\s+'));
      final inst = _Inst(tokens[0], file, _fileExt[file]!, false);
      _parseTokens(inst, tokens.skip(1));
      if (real.containsKey(inst.name)) {
        throw StateError('duplicate ${inst.name}');
      }
      real[inst.name] = inst;
    }
  }
  for (final l in _portPseudos) {
    pseudoLines.add(('port', l));
  }

  final pseudos = <_Inst>[];
  final pseudoRe = RegExp(r'^\$pseudo_op\s+(\w+)::(\S+)\s+(\S+)\s*(.*)$');
  for (final (file, line) in pseudoLines) {
    final m = pseudoRe.firstMatch(line);
    if (m == null) throw StateError('bad pseudo: $line');
    final name = m[3]!;
    if (_skippedPseudos.contains(name)) continue;
    final orig = real[m[2]!];
    if (orig == null) throw StateError('unknown ${m[2]} in $line');
    final ext = (_fileExt[file] ?? 0) | orig.ext;
    final inst = _Inst(name, file, ext, true);
    final rest = m[4]!.trim();
    _parseTokens(inst, rest.isEmpty ? const [] : rest.split(RegExp(r'\s+')));
    pseudos.add(inst);
  }

  // Expand the acquire/release bits of the A extension into names, as the
  // assembly syntax does (`amoadd.w.aqrl`).
  final insts = <String, List<_Inst>>{};
  void add(_Inst inst) => (insts[inst.name] ??= []).add(inst);
  for (final inst in real.values) {
    if (inst.args.contains('aq')) {
      for (final (suffix, aq, rl) in [
        ('', 0, 0),
        ('.aq', 1, 0),
        ('.rl', 0, 1),
        ('.aqrl', 1, 1)
      ]) {
        final v = inst.copyAs('${inst.name}$suffix');
        v.args.removeWhere((a) => a == 'aq' || a == 'rl');
        v.match |= aq << 26 | rl << 25;
        v.mask |= 3 << 25;
        add(v);
      }
    } else {
      add(inst);
    }
  }
  // An alias of the name of a real instruction is a shorter form of it
  // (`jal offset`, `jalr rs`).
  for (final p in pseudos) {
    final forms = insts[p.name];
    if (forms != null && !forms.first.pseudo) {
      forms.add(p);
    } else if (forms != null) {
      throw StateError('duplicate alias ${p.name}');
    } else {
      add(p);
    }
  }

  final names = [...insts.keys, ..._macros.keys]..sort();
  final out = StringBuffer()
    ..writeln('// GENERATED FILE - DO NOT EDIT')
    ..writeln('// Generated by tool/gen_rv_db.dart')
    ..writeln('// Source: assets/db/riscv-opcodes '
        '(${File('$_dir/VERSION').readAsStringSync().trim()})')
    ..writeln()
    ..writeln('// ignore_for_file: constant_identifier_names')
    ..writeln()
    ..writeln("import 'rv_instdb.dart';")
    ..writeln()
    ..writeln('/// RISC-V instruction ids (RV64GC), sorted by name: the '
        'instructions,')
    ..writeln('/// their aliases (`mv`, `j`...) and the sequences the '
        'assembler expands')
    ..writeln('/// (`li`, `la`, `call`, `tail`).')
    ..writeln('abstract final class RVInstId {');
  for (final (i, n) in names.indexed) {
    out.writeln('  static const int ${_idName(n)} = $i;');
  }
  out
    ..writeln()
    ..writeln('  /// Number of instruction ids.')
    ..writeln('  static const int kCount = ${names.length};')
    ..writeln('}')
    ..writeln()
    ..writeln('/// The instructions, indexed by [RVInstId].')
    ..writeln('const List<RVInstInfo> kRVInstDb = [');

  final layouts = <String, List<List<_Op>>>{};
  for (final n in names) {
    final macro = _macros[n];
    if (macro != null) {
      final ops = [
        for (final k in macro.split(''))
          switch (k) {
            'G' => _Op(_kGp)..name = 'rd',
            'I' => _Op(_kImm)
              ..name = 'imm64'
              ..flags = _fSigned
              ..immHi = 63,
            _ => _Op(_kRel)..name = 'target',
          }
      ];
      layouts[n] = [ops];
      out.writeln('  // $n ${_syntax(ops)} (expanded by the assembler)');
      out.writeln("  RVInstInfo('$n', 0, 0x1, 0x2, [RVInstForm(0, 0, ["
          '${ops.map((o) => o.toDart()).join(', ')}])]),');
      continue;
    }
    final forms = insts[n]!;
    final first = forms.first;
    var flags = 0;
    if (first.pseudo) flags |= 0x1;
    if (first.size == 2) flags |= 0x4;
    final ext = forms.fold(0, (e, f) => e | f.ext);
    final formOps = [for (final f in forms) _layout(f)];
    layouts[n] = formOps;
    out.writeln('  // ${'$n ${_syntax(formOps.first)}'.trimRight()}');
    out.writeln("  RVInstInfo('$n', ${first.size}, 0x${ext.toRadixString(16)}, "
        '0x${flags.toRadixString(16)}, [');
    for (final (i, f) in forms.indexed) {
      out.writeln('    RVInstForm(${_hex32(f.match)}, ${_hex32(f.mask)}, [');
      for (final op in formOps[i]) {
        out.writeln('      ${op.toDart()},');
      }
      out.writeln('    ]),');
    }
    out.writeln('  ]),');
  }
  out.writeln('];');

  // CSR names.
  final csrs = <(int, String)>[
    for (final l in File('$_dir/csrs.csv').readAsLinesSync())
      if (l.trim().isNotEmpty)
        (int.parse(l.split(',')[0].trim()), _unquote(l.split(',')[1]))
  ];
  out
    ..writeln()
    ..writeln('/// Control and status register numbers '
        '(riscv-opcodes csrs.csv).')
    ..writeln('abstract final class RVCsr {');
  for (final (v, n) in csrs) {
    out.writeln('  static const int k${_cap(n)} = 0x${v.toRadixString(16)};');
  }
  out
    ..writeln('}')
    ..writeln()
    ..writeln('/// The CSR names by number (riscv-opcodes csrs.csv; the first '
        'name of a')
    ..writeln('/// number).')
    ..writeln('const Map<int, String> kRVCsrNames = {');
  final seen = <int>{};
  for (final (v, n) in csrs) {
    if (seen.add(v)) out.writeln("  0x${v.toRadixString(16)}: '$n',");
  }
  out.writeln('};');
  File(dbOutput).writeAsStringSync(out.toString());

  _generateEmitter(emitterOutput, names, layouts, insts);
  stdout.writeln('$dbOutput: ${names.length} instruction ids, '
      '${csrs.length} CSRs; $emitterOutput');
}

String _unquote(String s) {
  s = s.trim();
  if (s.startsWith('"') && s.endsWith('"')) s = s.substring(1, s.length - 1);
  return s;
}

String _cap(String s) => s[0].toUpperCase() + s.substring(1);

/// The `RVInstId` constant of [name] (`fadd.d` -> `kFadd_d`).
String _idName(String name) => 'k${_cap(name.replaceAll('.', '_'))}';

int _parseInt(String s) {
  if (s.startsWith('0x')) return int.parse(s.substring(2), radix: 16);
  if (s.startsWith('0b')) return int.parse(s.substring(2), radix: 2);
  return int.parse(s);
}

void _parseTokens(_Inst inst, Iterable<String> tokens) {
  final range = RegExp(r'^(\d+)\.\.(\d+)=(\w+)$');
  final single = RegExp(r'^(\d+)=(\w+)$');
  final alias = RegExp(r'^([a-z]\w*)=([a-z]\w*)$');
  for (final t in tokens) {
    var m = range.firstMatch(t);
    if (m != null) {
      final hi = int.parse(m[1]!), lo = int.parse(m[2]!);
      final v = _parseInt(m[3]!);
      final width = hi - lo + 1;
      if (v >= 1 << width) throw StateError('$t too wide in ${inst.name}');
      inst.match |= v << lo;
      inst.mask |= ((1 << width) - 1) << lo;
      continue;
    }
    m = single.firstMatch(t);
    if (m != null) {
      final bit = int.parse(m[1]!);
      inst.match |= _parseInt(m[2]!) << bit;
      inst.mask |= 1 << bit;
      continue;
    }
    m = alias.firstMatch(t);
    if (m != null) {
      inst.aliases[m[1]!] = m[2]!;
      continue;
    }
    if (!_argLut.containsKey(t)) {
      throw StateError('unknown field $t in ${inst.name}');
    }
    inst.args.add(t);
  }
}

int _fieldWord(String f) {
  final (msb, lsb) = _argLut[f]!;
  return lsb | (msb - lsb + 1) << 8;
}

/// The register operand of [field] (and of the fields aliased to it).
_Op _reg(_Inst inst, String field) {
  final fp = field.startsWith('f') || field == 'c_fs2';
  final op = _Op(fp ? _kFp : _kGp)..name = _regName(field);
  op.fields.add(_fieldWord(field));
  for (final e in inst.aliases.entries) {
    if (e.value == field) op.fields.add(_fieldWord(e.key));
  }
  _regFlags(op, field);
  return op;
}

/// The register of [field] as the ISA manual names it (`rd`, `rs1'`).
String _regName(String field) {
  final base = switch (field) {
    'rd_rs1_n0' || 'rd_rs1_p' || 'rd_rs1' || 'rd_n2' || 'rd_n0' => 'rd',
    'rs1_n0' || 'c_rs1_n0' => 'rs1',
    'c_rs2_n0' || 'c_rs2' => 'rs2',
    'c_fs2' => 'fs2',
    _ => field.replaceAll('_p', ''),
  };
  return field.endsWith('_p') ? "$base'" : base;
}

void _regFlags(_Op op, String field) {
  if (field.endsWith('_p')) op.flags |= _fRegCompressed;
  if (field.endsWith('_n0')) op.flags |= _fRegNonZero;
  if (field == 'rd_n2') op.flags |= _fRegNonZero | _fRegNotSp;
}

/// Adds the immediate made of [fields] to [op]: the scatter of its bits,
/// its range and its kind of value.
void _imm(_Op op, List<String> fields) {
  final immBits = <int>{};
  String? prefix;
  for (final f in fields) {
    final (msb, lsb) = _argLut[f]!;
    final width = msb - lsb + 1;
    final pattern = _immPatterns[f];
    final m =
        pattern == null ? null : RegExp(r'^(\w+)\[(.*)\]$').firstMatch(pattern);
    List<int> bits;
    String p;
    if (m == null) {
      // A plain field (`shamtd`, `zimm5`...): bits width-1..0, unsigned.
      bits = [for (var b = width - 1; b >= 0; b--) b];
      p = 'uimm';
    } else {
      p = m[1]!;
      bits = [];
      for (final part in m[2]!.split('|')) {
        final r = part.split(':').map(int.parse).toList();
        if (r.length == 1) {
          bits.add(r[0]);
        } else {
          for (var b = r[0]; b >= r[1]; b--) {
            bits.add(b);
          }
        }
      }
    }
    if (bits.length != width) {
      throw StateError('$f: ${bits.length} bits in a $width-bit field');
    }
    if (prefix != null && prefix != p) throw StateError('mixed $fields');
    prefix = p;
    for (var k = 0; k < width; k++) {
      final instBit = msb - k;
      if (!immBits.add(bits[k])) throw StateError('$f: bit ${bits[k]} twice');
      op.scatter.add(instBit << 8 | bits[k]);
    }
  }
  op.scatter.sort();
  final sorted = immBits.toList()..sort();
  op.immLo = sorted.first;
  op.immHi = sorted.last;
  if (sorted.length != op.immHi - op.immLo + 1) {
    throw StateError('$fields: immediate bits not contiguous');
  }
  if (prefix == 'imm' || prefix == 'nzimm') op.flags |= _fSigned;
  if (prefix!.startsWith('nz')) op.flags |= _fNonZero;
  if (op.immLo == 12) op.flags |= _fUpper;
}

/// The assembly operands of [inst] (see the comment at the top of the
/// file): the rules of the RISC-V Assembly Programmer's Manual syntax.
List<_Op> _layout(_Inst inst) {
  final args = inst.args;
  final regs = [
    for (final a in args)
      if (_regFields.contains(a)) a
  ];
  final imms = [
    for (final a in args)
      if (!_regFields.contains(a) && !_nonImmFields.contains(a)) a
  ];
  final major = inst.size == 4 ? (inst.match >> 2) & 0x1F : -1;

  _Op mem(String? base, List<String> immFields) {
    final op = _Op(_kMem)
      ..name = '${immFields.isEmpty ? '' : 'offset'}'
          '(${base == null ? 'sp' : _regName(base)})';
    if (base == null) {
      op.flags |= _fBaseSp;
    } else {
      op.fields.add(_fieldWord(base));
      _regFlags(op, base);
    }
    if (immFields.isNotEmpty) _imm(op, immFields);
    return op;
  }

  _Op immOp(List<String> fields) {
    final rel = fields.any(_relFields.contains);
    final op = _Op(rel ? _kRel : _kImm)..name = rel ? 'offset' : 'imm';
    _imm(op, fields);
    return op;
  }

  final override = _syntaxOverrides[inst.name];
  if (override != null) {
    final ops = <_Op>[];
    final immFields = [
      for (final a in override)
        if (imms.contains(a)) a
    ];
    for (final a in override) {
      if (a == 'sp') {
        ops.add(_Op(_kSp)..name = 'sp');
      } else if (_regFields.contains(a)) {
        ops.add(_reg(inst, a));
      } else if (a == immFields.first) {
        ops.add(immOp(immFields));
      }
    }
    return ops;
  }

  // MISC-MEM (`fence`, `fence.i`, `fence.tso`, `pause`): only the ordering
  // sets are operands, the other fields are reserved (zero).
  if (major == 0x03) {
    return [
      for (final a in args)
        if (a == 'pred' || a == 'succ')
          _Op(_kFence)
            ..name = a
            ..fields.add(_fieldWord(a))
    ];
  }

  // AMO: `lr.w rd, (rs1)`, `amoadd.w rd, rs2, (rs1)`.
  if (major == 0x0B) {
    return [
      _reg(inst, 'rd'),
      if (regs.contains('rs2')) _reg(inst, 'rs2'),
      mem('rs1', const []),
    ];
  }

  // Loads and `jalr`: `lw rd, imm(rs1)`.
  if ((major == 0x00 || major == 0x01 || major == 0x19) &&
      imms.contains('imm12')) {
    return [_reg(inst, regs[0]), mem('rs1', imms)];
  }

  // Stores: `sw rs2, imm(rs1)`.
  if (imms.contains('imm12hi')) {
    return [_reg(inst, regs.firstWhere((r) => r != 'rs1')), mem('rs1', imms)];
  }

  // Compressed loads and stores: `c.lw rd', imm(rs1')`, `c.sw rs2',
  // imm(rs1')`, `c.lwsp rd, imm(sp)`, `c.swsp rs2, imm(sp)`.
  if (inst.size == 2 && imms.isNotEmpty) {
    if (regs.contains('rs1_p') && regs.length == 2) {
      return [
        _reg(inst, regs.firstWhere((r) => r != 'rs1_p')),
        mem('rs1_p', imms)
      ];
    }
    if (imms.any((f) => f.contains('sp'))) {
      return [_reg(inst, regs.single), mem(null, imms)];
    }
  }

  // Default: the destination, the CSR, the other registers in the order of
  // the fields, the immediate, the rounding mode.
  final ops = <_Op>[];
  var rest = regs;
  if (regs.isNotEmpty && _destFields.contains(regs.first)) {
    ops.add(_reg(inst, regs.first));
    rest = regs.sublist(1);
  }
  if (args.contains('csr')) {
    ops.add(_Op(_kCsr)
      ..name = 'csr'
      ..fields.add(_fieldWord('csr')));
  }
  for (final r in rest) {
    if (inst.aliases.containsKey(r)) continue;
    ops.add(_reg(inst, r));
  }
  if (imms.isNotEmpty) ops.add(immOp(imms));
  if (args.contains('rm')) {
    final legacy = _legacyRm.contains(inst.name);
    ops.add(_Op(_kRm)
      ..name = '[rm]'
      ..fields.add(_fieldWord('rm'))
      ..flags = _fOptional | (legacy ? _fLegacyRm : 0)
      ..defaultValue = legacy ? 0 : 7);
  }
  final known = {
    ...regs, ...imms, 'csr', 'rm', 'pred', 'succ', 'fm', //
  };
  for (final a in args) {
    if (!known.contains(a)) throw StateError('${inst.name}: field $a unused');
  }
  return ops;
}

/// The assembly syntax of [ops] (for the comments of the generated code).
String _syntax(List<_Op> ops) => ops.map((o) => o.name).join(', ');

extension on _Op {
  bool hasFlag(int f) => (flags & f) != 0;
}

// =============================================================================
// Typed API (rv_emitter.g.dart)
// =============================================================================

const _reservedMethodNames = {'and', 'or', 'xor', 'not'};

String _methodName(String name) {
  final n = name.replaceAll('.', '_');
  return _reservedMethodNames.contains(n) ? '${n}_' : n;
}

String _dartType(int kind) => switch (kind) {
      _kGp || _kSp => 'RVGp',
      _kFp => 'RVFp',
      _kMem => 'RVMem',
      _kCsr || _kFence => 'int',
      _kRm => 'RVRoundingMode',
      _ => 'Object',
    };

void _generateEmitter(String output, List<String> names,
    Map<String, List<List<_Op>>> layouts, Map<String, List<_Inst>> insts) {
  final out = StringBuffer()
    ..writeln('// GENERATED FILE - DO NOT EDIT')
    ..writeln('// Generated by tool/gen_rv_db.dart')
    ..writeln('// Source: assets/db/riscv-opcodes')
    ..writeln()
    ..writeln('// ignore_for_file: non_constant_identifier_names')
    ..writeln()
    ..writeln("part of 'rv_emitter.dart';")
    ..writeln()
    ..writeln('/// The RISC-V instructions (RV64GC), shared by the RISC-V '
        'emitters.')
    ..writeln('///')
    ..writeln('/// **No upstream counterpart** (upstream asmjit has no RISC-V '
        'backend);')
    ..writeln('/// the role of upstream `a64::EmitterExplicitT`.')
    ..writeln('mixin RVEmitterExplicit<This extends RVEmitterExplicit<This>> {')
    ..writeln('  /// Emits [instId] (an [RVInstId]) with [ops].')
    ..writeln('  void emit(int instId, List<Object> ops);')
    ..writeln()
    ..writeln('  /// The target environment (`environment()`).')
    ..writeln('  Environment get environment;')
    ..writeln()
    ..writeln(
        '  /// `emit_prolog()`, `emit_epilog()` and `emit_args_assignment()` '
        'of')
    ..writeln('  /// `BaseEmitter` (`RVEmitHelper`).')
    ..writeln('  AsmJitError emitProlog(FuncFrame frame);')
    ..writeln('  AsmJitError emitEpilog(FuncFrame frame);')
    ..writeln('  AsmJitError emitArgsAssignment(FuncFrame frame, '
        'FuncArgsAssignment args);')
    ..writeln();

  for (final n in names) {
    final forms = layouts[n]!;
    final maxOps = forms.map((f) => f.length).reduce((a, b) => a > b ? a : b);
    final minOps = forms
        .map((f) => f.where((o) => !o.hasFlag(_fOptional)).length)
        .reduce((a, b) => a < b ? a : b);
    final params = <String>[];
    final optional = <String>[];
    for (var i = 0; i < maxOps; i++) {
      final types = {
        for (final f in forms)
          if (i < f.length) _dartType(f[i].kind)
      };
      final type = types.length == 1 ? types.first : 'Object';
      if (i < minOps) {
        params.add('$type o$i');
      } else {
        optional.add('$type? o$i');
      }
    }
    final sig = [...params, if (optional.isNotEmpty) '[${optional.join(', ')}]']
        .join(', ');
    final args = [
      for (var i = 0; i < maxOps; i++)
        i < minOps ? 'o$i' : 'if (o$i != null) o$i'
    ].join(', ');
    final syntax = [for (final f in forms) '`${'$n ${_syntax(f)}'.trim()}`'];
    out
      ..writeln('  /// ${syntax.join(' or ')}.')
      ..writeln('  void ${_methodName(n)}($sig) =>')
      ..writeln('      emit(RVInstId.${_idName(n)}, [$args]);')
      ..writeln();
  }
  out.writeln('}');
  File(output).writeAsStringSync(out.toString());
}
