// Port side of tool/upstream_ujit/x86_dump.cpp: prints, for every case of a
// case file, the instructions the port's UniCompiler emits on an X86Compiler
// (x64, SysV) before register allocation (`Formatter.formatNode()` of each
// InstNode), for one CPU profile and vector width.
//
//   dart run tool/upstream_ujit/x86_listing.dart --cases <cases.txt>
//       writes the case list (every x86 operation, several operand layouts)
//   dart run tool/upstream_ujit/x86_listing.dart <cases.txt> <profile> <width>
//       prints the port's listing (diff it with the x86_dump output)
//
// See x86_dump.cpp for the case format and build_x86.sh for the comparison.
import 'dart:io';

import 'package:asmjit/asmjit.dart';

String _norm(String s) => s.replaceAll('_', '').toLowerCase();

T _byNorm<T extends Enum>(List<T> values, String name) =>
    values.firstWhere((v) => _norm(v.name) == name);

/// The cumulative CPU profiles of x86_dump.cpp (`add_profile()`).
const List<String> profiles = [
  'sse2',
  'sse3',
  'ssse3',
  'sse41',
  'sse42',
  'avx',
  'avx2',
  'avx2fma',
  'avx512',
  'avx512x',
];

CpuFeatures profileFeatures(String profile) {
  final f = CpuFeatures();
  const steps = <List<int>>[
    [X86Feature.kSSE, X86Feature.kSSE2],
    [X86Feature.kSSE3],
    [X86Feature.kSSSE3],
    [X86Feature.kSSE4_1],
    [X86Feature.kSSE4_2, X86Feature.kPOPCNT, X86Feature.kPCLMULQDQ],
    [X86Feature.kAVX],
    [
      X86Feature.kAVX2,
      X86Feature.kBMI,
      X86Feature.kBMI2,
      X86Feature.kLZCNT,
      X86Feature.kF16C,
      X86Feature.kMOVBE,
    ],
    [X86Feature.kFMA],
    [
      X86Feature.kAVX512_F,
      X86Feature.kAVX512_CD,
      X86Feature.kAVX512_BW,
      X86Feature.kAVX512_DQ,
      X86Feature.kAVX512_VL,
    ],
    [
      X86Feature.kAVX512_VBMI,
      X86Feature.kAVX512_VBMI2,
      X86Feature.kAVX512_BF16,
      X86Feature.kAVX512_FP16,
      X86Feature.kAVX512_IFMA,
      X86Feature.kAVX512_VNNI,
      X86Feature.kAVX512_VPOPCNTDQ,
      X86Feature.kAVX512_BITALG,
      X86Feature.kGFNI,
      X86Feature.kVAES,
      X86Feature.kVPCLMULQDQ,
    ],
  ];
  final n = profiles.indexOf(profile);
  if (n < 0) throw ArgumentError('unknown profile $profile');
  for (var i = 0; i <= n; i++) {
    for (final id in steps[i]) {
      f.add(id);
    }
  }
  return f;
}

/// AArch64-only operations of the shared Dart enums (upstream declares them
/// only for ASMJIT_UJIT_AARCH64).
bool _a64Only(String n) =>
    n.startsWith('srlrnd') ||
    n.startsWith('srlacc') ||
    n.startsWith('srln') ||
    n.startsWith('mulw') ||
    n.startsWith('maddw');

/// Dart-only operations (not in upstream).
bool _dartOnly(String n) => n.startsWith('loaddup');

List<String> _cases() {
  final out = <String>[];
  void add(String g, Enum op, String ops, [int imm = 0]) =>
      out.add('$g ${_norm(op.name)} $ops $imm');
  bool skip(String n) => _a64Only(n) || _dartOnly(n);

  for (final op in UniOpVV.values) {
    final n = _norm(op.name);
    if (skip(n)) continue;
    add('VV', op, 'd,a');
    add('VV', op, 'd,d');
    add('VV', op, 'd,m16');
    if (n.startsWith('broadcast') && !n.startsWith('broadcastv')) {
      add('VV', op, 'd,X');
      add('VV', op, 'd,W');
    }
  }
  const swz4 = [0x03020100, 0x00010203, 0x02020000, 0x03030101, 0x01000302];
  const swz2 = [0x0100, 0x0001, 0x0000, 0x0101];
  for (final op in UniOpVVI.values) {
    final n = _norm(op.name);
    if (skip(n)) continue;
    final List<int> imms;
    if (n.contains('swizzle')) {
      imms = n.contains('64x2') ? swz2 : swz4;
    } else if (n.contains('sllb') || n.contains('srlb')) {
      imms = [0, 1, 4, 8, 12, 15];
    } else if (n.startsWith('extractv')) {
      imms = [0, 1];
    } else {
      imms = [0, 1, 7];
    }
    for (final imm in imms) {
      add('VVI', op, 'd,a', imm);
      add('VVI', op, 'd,d', imm);
      add('VVI', op, 'd,m16', imm);
    }
  }
  for (final op in UniOpVVV.values) {
    final n = _norm(op.name);
    if (skip(n)) continue;
    for (final l in ['d,a,b', 'd,d,b', 'd,a,d', 'd,a,a', 'd,d,d', 'd,a,m16']) {
      add('VVV', op, l);
    }
  }
  for (final op in UniOpVVVI.values) {
    final n = _norm(op.name);
    if (skip(n)) continue;
    final imms = n.startsWith('alignr')
        ? [0, 4, 8]
        : n.startsWith('insertv')
            ? [0, 1]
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
    if (skip(n)) continue;
    final idxs = n.startsWith('loadinsert') ? [0, 1, 2, 3] : [0];
    for (final idx in idxs) {
      for (final m in ['m0', 'm16', 'mi3']) {
        add('VM', op, 'd,$m', idx);
      }
    }
  }
  for (final op in UniOpMV.values) {
    final n = _norm(op.name);
    if (skip(n)) continue;
    final idxs = n.startsWith('storeextract') ? [0, 1, 2, 3] : [0];
    for (final idx in idxs) {
      for (final m in ['m0', 'm16', 'mi3']) {
        add('MV', op, '$m,a', idx);
      }
    }
  }
  for (final op in UniOpVR.values) {
    final n = _norm(op.name);
    final idxs =
        n.startsWith('insert') || n.startsWith('extract') ? [0, 1, 2, 3] : [0];
    for (final idx in idxs) {
      if (n.startsWith('insert') || n.startsWith('cvtint')) {
        add('VR', op, 'd,X', idx);
        add('VR', op, 'd,W', idx);
        if (n.startsWith('cvtint')) add('VR', op, 'd,m16', idx);
      } else if (n.startsWith('extract') || n.startsWith('cvt')) {
        add('VR', op, 'X,a', idx);
        add('VR', op, 'W,a', idx);
        if (n.startsWith('cvt')) add('VR', op, 'X,m16', idx);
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
  for (final s in [1, 2, 4, 8]) {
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

String _runCase(String profile, VecWidth width, String group, String opName,
    String ops, int imm) {
  final code = CodeHolder(env: Environment.x64SysV());
  final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
  cc.diagnosticOptions |= DiagnosticOptions.kValidateIntermediate;
  final errors = _Errors();
  cc.errorHandler = errors;

  final uc = UniCompiler(cc, features: profileFeatures(profile));
  uc.initVecWidth(width);
  uc.addFunc(FuncSignature.build([TypeId.intPtr], TypeId.void_));
  final p = cc.newGp64('p');
  final i = cc.newGp64('i');
  final d = uc.newVecWithWidth(width, 'd');
  final a = uc.newVecWithWidth(width, 'a');
  final b = uc.newVecWithWidth(width, 'b');
  final c = uc.newVecWithWidth(width, 'c');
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
        return X86Mem.base(p);
      case 'm16':
        return X86Mem.base(p, disp: 16);
    }
    if (t.startsWith('mi')) {
      return X86Mem.baseIndexScale(p, i, 1 << int.parse(t.substring(2)));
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
  final profile = args[1];
  final width = switch (args[2]) {
    '512' => VecWidth.k512,
    '256' => VecWidth.k256,
    _ => VecWidth.k128,
  };
  final out = StringBuffer();
  for (final line in File(args[0]).readAsLinesSync()) {
    final f = line.split(' ');
    if (f.length < 3) continue;
    final imm = f.length > 3 ? int.parse(f[3]) : 0;
    out.writeln('=== ${f[0]} ${f[1]} ${f[2]} $imm');
    out.write(_runCase(profile, width, f[0], f[1], f[2], imm));
  }
  stdout.write(out);
}
