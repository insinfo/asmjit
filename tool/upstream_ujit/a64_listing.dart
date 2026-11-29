// Port side of tool/upstream_ujit/a64_dump.cpp: prints, for every case of a
// case file, the instructions the port's UniCompiler emits on an A64Compiler
// before register allocation (`Formatter.formatNode()` of each InstNode).
//
//   dart run tool/upstream_ujit/a64_listing.dart --cases <cases.txt>
//       writes the case list (every A64 operation, several operand layouts)
//   dart run tool/upstream_ujit/a64_listing.dart <cases.txt>
//       prints the port's listing (diff it with the a64_dump output)
//
// See a64_dump.cpp for the case format.
import 'dart:io';

import 'package:asmjit/asmjit.dart';

String _norm(String s) => s.replaceAll('_', '').toLowerCase();

T _byNorm<T extends Enum>(List<T> values, String name) =>
    values.firstWhere((v) => _norm(v.name) == name);

/// Operations upstream's A64 backend does not support (ASMJIT_NOT_REACHED)
/// or which the port adds (not in upstream).
bool _unsupported(String n) =>
    n.contains('256') ||
    n.contains('512') ||
    n.contains('u64x4') ||
    n.contains('f64x4') ||
    n.startsWith('extractv') ||
    n.startsWith('insertv') ||
    n.startsWith('loaddup') ||
    n.startsWith('loadcvt128') ||
    n == 'loadcvt32u8tou64' ||
    n == 'loadcvt64u8tou64' ||
    n == 'loadcvt64i8toi32' ||
    n == 'loadcvt64u8tou32';

List<String> _cases() {
  final out = <String>[];
  void add(String g, Enum op, String ops, [int imm = 0]) =>
      out.add('$g ${_norm(op.name)} $ops $imm');

  for (final op in UniOpVV.values) {
    final n = _norm(op.name);
    if (_unsupported(n)) continue;
    add('VV', op, 'd,a');
    add('VV', op, 'd,d');
    add('VV', op, 'd,m16');
    if (n.startsWith('broadcast') && !n.startsWith('broadcastv')) {
      add('VV', op, 'd,m0');
      add('VV', op, 'd,X');
      add('VV', op, 'd,W');
    }
    if (n.contains('hi')) add('VV', op, 'd,m0');
  }
  const swz4 = [0x03020100, 0x00010203, 0x02020000, 0x03030101, 0x01000302];
  const swz2 = [0x0100, 0x0001, 0x0000, 0x0101];
  for (final op in UniOpVVI.values) {
    final n = _norm(op.name);
    if (_unsupported(n)) continue;
    final List<int> imms;
    if (n.contains('swizzle')) {
      imms = n.contains('64x2') ? swz2 : swz4;
    } else if (n.contains('sllb') || n.contains('srlb')) {
      imms = [0, 1, 4, 8, 12, 15];
    } else {
      imms = [0, 1, 7];
    }
    for (final imm in imms) {
      add('VVI', op, 'd,a', imm);
      add('VVI', op, 'd,m16', imm);
    }
  }
  for (final op in UniOpVVV.values) {
    final n = _norm(op.name);
    if (_unsupported(n)) continue;
    for (final l in ['d,a,b', 'd,d,b', 'd,a,d', 'd,a,a', 'd,d,d', 'd,a,m16']) {
      add('VVV', op, l);
    }
  }
  for (final op in UniOpVVVI.values) {
    final n = _norm(op.name);
    if (_unsupported(n)) continue;
    final imms = n.startsWith('alignr')
        ? [0, 4, 8]
        : n.contains('64x2')
            ? swz2
            : swz4;
    for (final imm in imms) {
      for (final l in ['d,a,b', 'd,d,b', 'd,a,d', 'd,a,a', 'd,a,m16']) {
        add('VVVI', op, l, imm);
      }
    }
  }
  for (final op in UniOpVVVV.values) {
    for (final l in [
      'd,a,b,c',
      'd,d,b,c',
      'd,a,d,c',
      'd,a,b,d',
      'd,a,b,m16',
      'd,a,m16,c',
      'd,d,b,m16',
    ]) {
      add('VVVV', op, l);
    }
  }
  for (final op in UniOpVM.values) {
    final n = _norm(op.name);
    if (_unsupported(n)) continue;
    final idxs = n.startsWith('loadinsert') ? [0, 1] : [0];
    for (final idx in idxs) {
      for (final m in ['m0', 'm16', 'mi0', 'mi1', 'mi2', 'mi3', 'mi4']) {
        add('VM', op, 'd,$m', idx);
      }
    }
  }
  for (final op in UniOpMV.values) {
    final n = _norm(op.name);
    if (_unsupported(n)) continue;
    final idxs = n.startsWith('storeextract') ? [0, 1] : [0];
    for (final idx in idxs) {
      for (final m in ['m0', 'm16', 'mi0', 'mi3']) {
        add('MV', op, '$m,a', idx);
      }
    }
  }
  for (final op in UniOpVR.values) {
    final n = _norm(op.name);
    final idxs =
        n.startsWith('insert') || n.startsWith('extract') ? [0, 1] : [0];
    for (final idx in idxs) {
      if (n.startsWith('insert') || n.startsWith('cvtint')) {
        add('VR', op, 'd,X', idx);
        add('VR', op, 'd,W', idx);
      } else if (n.startsWith('extract') || n.startsWith('cvt')) {
        add('VR', op, 'X,a', idx);
        add('VR', op, 'W,a', idx);
      } else {
        add('VR', op, 'd,X', idx);
        add('VR', op, 'd,W', idx);
        add('VR', op, 'X,a', idx);
        add('VR', op, 'W,a', idx);
      }
    }
  }
  for (final op in UniOpRR.values) {
    if (op.name == 'mov') continue;
    for (final l in ['X,Y', 'X,X', 'W,W', 'X,m16']) {
      add('RR', op, l);
    }
  }
  for (final op in UniOpRRR.values) {
    for (final l in [
      'X,Y,Z',
      'X,X,Z',
      'X,Y,X',
      'X,Y,#0',
      'X,Y,#1',
      'X,Y,#8',
      'X,Y,#255',
      'X,Y,#-1',
      'X,Y,#4096',
      'X,Y,#3',
      'X,Y,m16',
      'X,m16,Z',
      'W,W,#7',
    ]) {
      add('RRR', op, l);
    }
  }
  for (final op in UniOpRM.values) {
    for (final l in ['X,m16', 'W,m16', 'X,mi0', 'X,mi3', 'W,mi2']) {
      add('RM', op, l);
    }
  }
  for (final op in UniOpMR.values) {
    for (final l in ['m16,X', 'm16,W', 'mi3,X']) {
      add('MR', op, l);
    }
  }
  for (final op in UniOpM.values) {
    for (final l in ['m16', 'mi0', 'mi3']) {
      add('M', op, l);
    }
  }
  for (final l in ['X,Y,Z', 'X,X,Z', 'X,Y,X']) {
    out.add('ADDSU8 - $l 0');
  }
  for (final l in ['X,Y', 'X,X']) {
    out.add('INVU8 - $l 0');
    out.add('DIV255U32 - $l 0');
    out.add('MUL257HU16 - $l 0');
  }
  for (final b in [1, 2, 3, 4, 5, 8]) {
    out.add('ADDSCALED - X,Y $b');
    out.add('ADDSCALED - X,X $b');
  }
  for (final s in [1, 2, 3, 4, 5]) {
    out.add('ADDEXT - X,Y,Z $s');
    out.add('ADDEXT - X,Y,Z,#16 $s');
    out.add('ADDEXT - X,Y,Z,#-16 $s');
  }
  for (final m in ['m0', 'm16', 'mi0', 'mi3']) {
    out.add('LEA - X,$m 0');
  }
  for (final c in _conditions.keys) {
    for (final b in ['Z', '#0', '#1', '#3', '#40', '#-1', '#4096', '#65535']) {
      out.add('CMOV $c X,Y|X,$b 0');
      out.add('CMOV $c X,m16|Y,$b 0');
      out.add('SELECT $c X,Y,Z|X,$b 0');
      out.add('SELECT $c X,Y,#5|Z,$b 0');
      out.add('SELECT $c X,#0,Y|Z,$b 0');
      out.add('JIF $c X|Y,$b 0');
    }
  }
  return out;
}

/// The condition helpers of unicondition.h.
final Map<String, UniCondition Function(Operand, Operand)> _conditions = {
  'and_z': UniCondition.and_z,
  'and_nz': UniCondition.and_nz,
  'or_z': UniCondition.or_z,
  'or_nz': UniCondition.or_nz,
  'xor_z': UniCondition.xor_z,
  'xor_nz': UniCondition.xor_nz,
  'add_z': UniCondition.add_z,
  'add_nz': UniCondition.add_nz,
  'add_c': UniCondition.add_c,
  'add_nc': UniCondition.add_nc,
  'add_s': UniCondition.add_s,
  'add_ns': UniCondition.add_ns,
  'sub_z': UniCondition.sub_z,
  'sub_nz': UniCondition.sub_nz,
  'sub_c': UniCondition.sub_c,
  'sub_nc': UniCondition.sub_nc,
  'sub_s': UniCondition.sub_s,
  'sub_ns': UniCondition.sub_ns,
  'sub_ugt': UniCondition.sub_ugt,
  'shr_z': UniCondition.shr_z,
  'shr_nz': UniCondition.shr_nz,
  'cmp_eq': UniCondition.cmp_eq,
  'cmp_ne': UniCondition.cmp_ne,
  'scmp_lt': UniCondition.scmp_lt,
  'scmp_le': UniCondition.scmp_le,
  'scmp_gt': UniCondition.scmp_gt,
  'scmp_ge': UniCondition.scmp_ge,
  'ucmp_lt': UniCondition.ucmp_lt,
  'ucmp_le': UniCondition.ucmp_le,
  'ucmp_gt': UniCondition.ucmp_gt,
  'ucmp_ge': UniCondition.ucmp_ge,
  'test_z': UniCondition.test_z,
  'test_nz': UniCondition.test_nz,
  'bt_z': UniCondition.bt_z,
  'bt_nz': UniCondition.bt_nz,
};

class _Errors implements ErrorHandler {
  final StringBuffer sb = StringBuffer();
  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) {
    sb.writeln('!error $message');
  }
}

String _runCase(String group, String opName, String ops, int imm) {
  final code = CodeHolder(env: Environment.aarch64());
  final cc = A64Compiler(env: code.env, labelManager: code.labelManager);
  cc.diagnosticOptions |= DiagnosticOptions.kValidateIntermediate;
  final errors = _Errors();
  cc.errorHandler = errors;

  // UJIT_CSSC=1: the CpuFeatures include CSSC (as a64_dump.cpp).
  final features = CpuFeatures()
    ..add(ArmFeature.kARMv8a)
    ..add(ArmFeature.kASIMD)
    ..add(ArmFeature.kFP);
  if (Platform.environment['UJIT_CSSC'] == '1') features.add(ArmFeature.kCSSC);
  final uc = UniCompiler(cc, features: features);
  uc.addFunc(FuncSignature.build([TypeId.intPtr], TypeId.void_));
  final p = cc.newGp64('p');
  final i = cc.newGp64('i');
  final d = cc.newVec(128, 'd');
  final a = cc.newVec(128, 'a');
  final b = cc.newVec(128, 'b');
  final c = cc.newVec(128, 'c');
  final x = cc.newGp64('x');
  final y = cc.newGp64('y');
  final z = cc.newGp64('z');
  final w = cc.newGp32('w');

  Operand parse(String t) {
    switch (t) {
      case 'd':
        return d;
      case 'a':
        return a;
      case 'b':
        return b;
      case 'c':
        return c;
      case 'X':
        return x;
      case 'Y':
        return y;
      case 'Z':
        return z;
      case 'W':
        return w;
      case 'm0':
        return A64Mem.base(p);
      case 'm16':
        return A64Mem.baseOffset(p, 16);
    }
    if (t.startsWith('mi')) {
      return A64Mem.baseIndex(p, i, shift: int.parse(t.substring(2)));
    }
    if (t.startsWith('#')) return Imm(int.parse(t.substring(1)));
    throw ArgumentError('unknown operand $t');
  }

  // `<emit operands>|<condition operands>` for CMOV, SELECT and JIF.
  final parts = ops.split('|');
  final o = parts[0].split(',').map(parse).toList();
  final co = parts.length > 1 ? parts[1].split(',').map(parse).toList() : [];
  UniCondition cond() => _conditions[opName]!(co[0], co[1]);
  try {
    switch (group) {
      case 'VV':
        uc.emit2v(_byNorm(UniOpVV.values, opName), o[0], o[1]);
      case 'VVI':
        uc.emit2vi(_byNorm(UniOpVVI.values, opName), o[0], o[1], imm);
      case 'VVV':
        uc.emit3v(_byNorm(UniOpVVV.values, opName), o[0], o[1], o[2]);
      case 'VVVI':
        uc.emit3vi(_byNorm(UniOpVVVI.values, opName), o[0], o[1], o[2], imm);
      case 'VVVV':
        uc.emit4v(_byNorm(UniOpVVVV.values, opName), o[0], o[1], o[2], o[3]);
      case 'VM':
        uc.emitVM(
            _byNorm(UniOpVM.values, opName), o[0] as BaseReg, o[1] as BaseMem,
            alignment: Alignment.byte1, idx: imm);
      case 'MV':
        uc.emitMV(
            _byNorm(UniOpMV.values, opName), o[0] as BaseMem, o[1] as BaseReg,
            alignment: Alignment.byte1, idx: imm);
      case 'VR':
        uc.emit2vs(_byNorm(UniOpVR.values, opName), o[0], o[1], imm);
      case 'RR':
        uc.emit2i(_byNorm(UniOpRR.values, opName), o[0] as BaseReg, o[1]);
      case 'RRR':
        uc.emit3i(
            _byNorm(UniOpRRR.values, opName), o[0] as BaseReg, o[1], o[2]);
      case 'RM':
        uc.emitRM(_byNorm(UniOpRM.values, opName), o[0], o[1]);
      case 'MR':
        uc.emitMR(_byNorm(UniOpMR.values, opName), o[0], o[1]);
      case 'M':
        uc.emitM(_byNorm(UniOpM.values, opName), o[0]);
      case 'CMOV':
        uc.emitCmov(o[0] as BaseReg, o[1], cond());
      case 'SELECT':
        uc.emitSelect(o[0] as BaseReg, o[1], o[2], cond());
      case 'JIF':
        final l = cc.newLabel();
        uc.emitJIf(l, cond());
        cc.bind(l);
      // Public wrappers of the GP helpers (`adds_u8()`...), called
      // dynamically: an unwired helper prints a NoSuchMethodError.
      case 'ADDSU8':
        (uc as dynamic).addsU8(o[0], o[1], o[2]);
      case 'INVU8':
        (uc as dynamic).invU8(o[0], o[1]);
      case 'DIV255U32':
        (uc as dynamic).div255U32(o[0], o[1]);
      case 'MUL257HU16':
        (uc as dynamic).mul257Hu16(o[0], o[1]);
      case 'ADDSCALED':
        (uc as dynamic).addScaled(o[0], o[1], imm);
      case 'ADDEXT':
        (uc as dynamic).addExt(
            o[0], o[1], o[2], imm, o.length > 3 ? (o[3] as Imm).value : 0);
      case 'LEA':
        (uc as dynamic).lea(o[0], o[1]);
    }
  } catch (e) {
    errors.sb.writeln('!exception $e');
  }

  final sb = StringBuffer();
  final fo = FormatOptions();
  for (BaseNode? node = cc.nodes.first; node != null; node = node.next) {
    if (node is InstNode) {
      Formatter.formatNode(sb, fo, cc, node);
      sb.write('\n');
    }
  }
  sb.write(errors.sb);
  return sb.toString();
}

void main(List<String> args) {
  if (args.length == 2 && args[0] == '--cases') {
    File(args[1]).writeAsStringSync('${_cases().join('\n')}\n');
    return;
  }
  final out = StringBuffer();
  for (final line in File(args[0]).readAsLinesSync()) {
    final f = line.split(' ');
    if (f.length < 3) continue;
    final imm = f.length > 3 ? int.parse(f[3]) : 0;
    out.writeln('=== ${f[0]} ${f[1]} ${f[2]} $imm');
    out.write(_runCase(f[0], f[1], f[2], imm));
  }
  stdout.write(out);
}
