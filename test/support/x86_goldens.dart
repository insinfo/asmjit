// Evaluates the upstream x86 assembler test expressions
// (asmjit-testing/tests/asmjit_test_assembler_{x64,x86}.cpp) through the
// generic `X86Assembler.emit(instId, operands)` path.
//
// Prefix calls of the upstream emitter (`lock()`, `k(k1)`, `z()`, `rn_sae()`,
// `vex()`...) set `X86Assembler.instOptions` / `extraReg`, as upstream
// `BaseEmitter::inst_options()` / `extra_reg()`.
import 'package:asmjit/asmjit.dart';

import 'asm_goldens.dart';
import 'cpp_expr.dart';

final _instIds = {for (final i in kX86InstDb) i.name: i.id};

final _regs = <String, Object>{
  for (final (i, n)
      in ['al', 'cl', 'dl', 'bl', 'spl', 'bpl', 'sil', 'dil'].indexed)
    n: X86Gp.r8(i),
  for (final (i, n) in ['ah', 'ch', 'dh', 'bh'].indexed) n: X86Gp.r8h(i),
  for (final (i, n) in ['ax', 'cx', 'dx', 'bx', 'sp', 'bp', 'si', 'di'].indexed)
    n: X86Gp.r16(i),
  for (final (i, n) in [
    'eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi' //
  ].indexed)
    n: X86Gp.r32(i),
  for (final (i, n) in [
    'rax', 'rcx', 'rdx', 'rbx', 'rsp', 'rbp', 'rsi', 'rdi' //
  ].indexed)
    n: X86Gp.r64(i),
  for (var i = 8; i < 16; i++) ...{
    'r${i}b': X86Gp.r8(i),
    'r${i}w': X86Gp.r16(i),
    'r${i}d': X86Gp.r32(i),
    'r$i': X86Gp.r64(i),
  },
  for (var i = 0; i < 32; i++) ...{
    'xmm$i': X86Xmm(i),
    'ymm$i': X86Ymm(i),
    'zmm$i': X86Zmm(i),
  },
  for (var i = 0; i < 8; i++) ...{
    'k$i': X86KReg(i),
    'mm$i': X86Mm(i),
    'st$i': X86St(i),
    'tmm$i': X86Tmm(i),
  },
  for (var i = 0; i < 16; i++) ...{'cr$i': X86CReg(i), 'dr$i': X86DReg(i)},
  for (var i = 0; i < 4; i++) 'bnd$i': X86Bnd(i),
  for (final (i, n) in ['es', 'cs', 'ss', 'ds', 'fs', 'gs'].indexed)
    n: X86SReg(i + 1),
};

/// Prefix calls of the upstream emitter: instruction options.
const _prefixOptions = {
  'lock': X86EmitOptions.kX86_Lock,
  'rep': X86EmitOptions.kX86_Rep,
  'repe': X86EmitOptions.kX86_Rep,
  'repz': X86EmitOptions.kX86_Rep,
  'repne': X86EmitOptions.kX86_Repne,
  'repnz': X86EmitOptions.kX86_Repne,
  'xacquire': X86EmitOptions.kX86_XAcquire,
  'xrelease': X86EmitOptions.kX86_XRelease,
  'short_': X86EmitOptions.kShortForm,
  'long_': X86EmitOptions.kLongForm,
  'taken': X86EmitOptions.kTaken,
  'not_taken': X86EmitOptions.kNotTaken,
  'mod_mr': X86EmitOptions.kX86_ModMR,
  'mod_rm': X86EmitOptions.kX86_ModRM,
  'vex': X86EmitOptions.kX86_Vex,
  'vex3': X86EmitOptions.kX86_Vex3,
  'evex': X86EmitOptions.kX86_Evex,
  'rex': X86EmitOptions.kX86_Rex,
  'z': X86EmitOptions.kX86_ZMask,
  'sae': X86EmitOptions.kX86_SAE,
  'rn_sae': X86EmitOptions.kX86_ER | X86EmitOptions.kX86_RN_SAE,
  'rd_sae': X86EmitOptions.kX86_ER | X86EmitOptions.kX86_RD_SAE,
  'ru_sae': X86EmitOptions.kX86_ER | X86EmitOptions.kX86_RU_SAE,
  'rz_sae': X86EmitOptions.kX86_ER | X86EmitOptions.kX86_RZ_SAE,
};

/// `Mem::_1to2()` ... `_1to32()`.
const _broadcasts = {
  '_1to2': X86Broadcast.k1To2,
  '_1to4': X86Broadcast.k1To4,
  '_1to8': X86Broadcast.k1To8,
  '_1to16': X86Broadcast.k1To16,
  '_1to32': X86Broadcast.k1To32,
};

/// Condition-code aliases of the upstream emitter (`cmovpo` is `cmovnp`...).
const _ccAliases = {
  'a': 'nbe', 'ae': 'nb', 'c': 'b', 'e': 'z', 'g': 'nle', 'ge': 'nl', //
  'na': 'be', 'nae': 'b', 'nc': 'nb', 'ne': 'nz', 'ng': 'le', 'nge': 'l',
  'pe': 'p', 'po': 'np',
};

int? _instId(String name) {
  final id = _instIds[name];
  if (id != null) return id;
  if (name == 'sal') return _instIds['shl'];
  for (final p in ['cmov', 'set', 'j']) {
    if (name.startsWith(p)) {
      final cc = _ccAliases[name.substring(p.length)];
      if (cc != null) return _instIds['$p$cc'];
    }
  }
  return null;
}

const _memSizes = {
  'ptr': 0,
  'byte_ptr': 1,
  'word_ptr': 2,
  'dword_ptr': 4,
  'qword_ptr': 8,
  'fword_ptr': 6,
  'tword_ptr': 10,
  'tbyte_ptr': 10,
  'xmmword_ptr': 16,
  'ymmword_ptr': 32,
  'zmmword_ptr': 64,
};

Object _operand(CppExpr e) {
  switch (e) {
    case CppNum(:final value):
      return value;
    case CppDouble():
      throw GoldenUnsupported('operand $e');
    case CppIdent(name: 'rip'):
      return 'rip';
    case CppIdent(name: 'L0') when _label != null:
      return _label!;
    case CppIdent(:final name):
      return _regs[name] ?? (throw GoldenUnsupported('operand $name'));
    case CppCall(receiver: null, name: 'imm' || 'Imm', :final args)
        when args.length == 1 && args[0] is CppNum:
      return Imm((args[0] as CppNum).value);
    case CppCall(receiver: null, name: 'ptr_abs', :final args)
        when args.length == 1 && args[0] is CppNum:
      return X86Mem.ptrAbs((args[0] as CppNum).value);
    case CppCall(receiver: null, :final name, :final args)
        when _memSizes.containsKey(name):
      return _mem(_memSizes[name]!, args.map(_operand).toList());
    case CppCall(:final receiver?, :final name, args: [])
        when _broadcasts.containsKey(name):
      final m = _operand(receiver);
      if (m is X86RipMem) return m.withBroadcast(_broadcasts[name]!);
      if (m is! X86Mem) throw GoldenUnsupported('broadcast of $m');
      return m.withBroadcast(_broadcasts[name]!);
    case CppCall():
      throw GoldenUnsupported('operand $e');
  }
}

/// The label `L0` of the expression being decoded ([parseX86Golden]).
Label? _label;

BaseMem _mem(int size, List<Object> a) {
  // `ptr(label[, index[, shift[, offset]]])` / `ptr(label, offset)`.
  if (a.isNotEmpty && a[0] is Label) {
    final index = a.length > 1 && a[1] is BaseReg ? a[1] as BaseReg : null;
    final shift = index != null && a.length > 2 ? a[2] as int : 0;
    final disp = index != null
        ? (a.length > 3 ? a[3] as int : 0)
        : (a.length > 1 ? a[1] as int : 0);
    return X86Mem(
        label: a[0] as Label,
        index: index,
        scale: 1 << shift,
        displacement: disp,
        size: size);
  }
  if (a.length == 1 && a[0] is int) {
    return X86Mem.abs(a[0] as int, size: size);
  }
  // `ptr(address, index[, shift[, offset]])`: no base register (VSIB).
  if (a.length >= 2 && a[0] is int && a[1] is BaseReg) {
    final shift = a.length > 2 ? a[2] as int : 0;
    final disp = a.length > 3 ? a[3] as int : 0;
    return X86Mem(
        index: a[1] as BaseReg,
        scale: 1 << shift,
        displacement: (a[0] as int) + disp,
        size: size);
  }
  if (a.isNotEmpty && a[0] == 'rip') {
    return X86RipMem(displacement: a.length > 1 ? a[1] as int : 0, size: size);
  }
  if (a.isEmpty || a[0] is! X86Gp) throw GoldenUnsupported('memory $a');
  final base = a[0] as X86Gp;
  if (a.length == 2 && a[1] is int) {
    return X86Mem.baseDisp(base, a[1] as int, size: size);
  }
  if (a.length >= 2 && a[1] is BaseReg) {
    final shift = a.length > 2 ? a[2] as int : 0;
    final disp = a.length > 3 ? a[3] as int : 0;
    return X86Mem(
        base: base,
        index: a[1] as BaseReg,
        scale: 1 << shift,
        displacement: disp,
        size: size);
  }
  if (a.length == 1) return X86Mem.base(base, size: size);
  throw GoldenUnsupported('memory $a');
}

/// An instruction of an upstream expression: the id, operands, options
/// (`instOptions`) and extra register (`extraReg`).
typedef X86GoldenInst = ({
  int id,
  List<Object> ops,
  int options,
  BaseReg? extraReg
});

/// Decodes the upstream expression [expr]: `name(operands)` or
/// `emit(Inst::kIdName, operands)` (the generic `BaseEmitter::emit()`),
/// after a chain of prefix calls (`k(k1).z().vaddpd(...)`). [label] is the
/// operand `L0`.
X86GoldenInst parseX86Golden(String expr, {Label? label}) {
  _label = label;
  final e = parseCppExpr(expr);
  if (e is! CppCall) throw GoldenUnsupported('not a call');

  // Prefix chain: `k(k1).z().vaddpd(...)`.
  var options = 0;
  BaseReg? extraReg;
  for (var r = e.receiver; r != null;) {
    if (r is! CppCall) throw GoldenUnsupported('prefix $r');
    if (r.name == 'k' && r.args.length == 1) {
      extraReg = _operand(r.args[0]) as BaseReg;
    } else if (r.args.length == 1 && r.name.startsWith('rep')) {
      // `rep(zcx)`, `repne(zcx)`: the prefix with its counter register.
      extraReg = _operand(r.args[0]) as BaseReg;
      options |= _prefixOptions[r.name] ??
          (throw GoldenUnsupported('prefix ${r.name}'));
    } else {
      options |= _prefixOptions[r.name] ??
          (throw GoldenUnsupported('prefix ${r.name}'));
    }
    r = r.receiver;
  }

  var args = e.args;
  var name =
      e.name.endsWith('_') ? e.name.substring(0, e.name.length - 1) : e.name;
  if (name == 'emit' &&
      args.isNotEmpty &&
      args[0] is CppIdent &&
      (args[0] as CppIdent).name.startsWith('Inst::kId')) {
    name = (args[0] as CppIdent).name.substring('Inst::kId'.length);
    name = name.toLowerCase();
    args = args.sublist(1);
  }
  final id = _instId(name) ?? (throw GoldenUnsupported('instruction $name'));
  final ops = args.map(_operand).toList();
  // `EmitterExplicitT::imul(Gp, Imm)` is an alias of `imul(Gp, Gp, Imm)`
  // (the generic `emit()` passes the operands as they are).
  if (e.name == 'imul' && ops.length == 2 && ops[1] is int) {
    ops.insert(1, ops[0]);
  }
  return (id: id, ops: ops, options: options, extraReg: extraReg);
}

/// Bytes emitted for the upstream expression [expr] in [env], or throws;
/// with [validate] the assembler validates the instruction first
/// (`DiagnosticOptions::kValidateAssembler`, as upstream's
/// `asmjit_test_assembler --validate`); [logger] is attached to the code
/// holder.
List<int> assembleX86Golden(String expr, Environment env,
    {bool validate = false, Logger? logger}) {
  // The upstream tester uses `code.init(env, 0)`.
  final code = CodeHolder(env: env, baseAddress: 0)..setLogger(logger);
  final a = X86Assembler(code);
  if (validate) a.diagnosticOptions = DiagnosticOptions.kValidateAssembler;
  final inst = parseX86Golden(expr);
  a.instOptions = inst.options;
  a.extraReg = inst.extraReg;
  a.emit(inst.id, inst.ops);
  return code.text.buffer.bytes;
}
