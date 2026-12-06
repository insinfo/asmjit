/// AArch32 (A32) formatter.
///
/// **No upstream counterpart** (upstream has no AArch32 backend; its shared
/// `arm::FormatterInternal` only formats AArch64 operands). Instructions are
/// written in the syntax of LLVM's disassembler (UAL): the name, the `s`
/// suffix, the condition code and the data types (`addseq`, `vadd.i16`,
/// `vcvt.f32.s32`), then the operands. The A32 form of the instruction
/// (a32_emit.dart) gives how each operand is written (an immediate, a
/// coprocessor register `c7`, a register list...).
///
/// test/asmjit/a32_encoding_goldens_test.dart compares the output with
/// LLVM's disassembly; the remaining differences are aliases LLVM prefers
/// (`ldmia` is `ldm`, `vorr d0, d1, d1` is `vmov d0, d1`...).
library;

import 'dart:typed_data';

import '../core/compiler.dart' show BaseCompiler;
import '../core/formatter.dart';
import '../core/globals.dart';
import '../core/labels.dart';
import '../core/operand.dart';
import '../core/reg_type.dart';
import 'a32.dart';
import 'a32_emit.dart';
import 'a32_inst_api.dart' show a32WithPhysRegs;
import 'a32_inst_db.g.dart';
import 'a32_instdb.dart';

/// Data type spellings of LLVM that differ from the database
/// ([A32DtStyle]): by instruction name.
const Map<String, int> _dtStyleOverrides = {
  'aesd': A32DtStyle.kSize,
  'aese': A32DtStyle.kSize,
  'aesimc': A32DtStyle.kSize,
  'aesmc': A32DtStyle.kSize,
  'vcnt': A32DtStyle.kSize,
  'vrev16': A32DtStyle.kSize,
  'vrev32': A32DtStyle.kSize,
  'vrev64': A32DtStyle.kSize,
  'vsli': A32DtStyle.kSize,
  'vsri': A32DtStyle.kSize,
  'vtbl': A32DtStyle.kSize,
  'vtbx': A32DtStyle.kSize,
  'vtrn': A32DtStyle.kSize,
  'vtst': A32DtStyle.kSize,
  'vuzp': A32DtStyle.kSize,
  'vzip': A32DtStyle.kSize,
};

/// Instructions whose 32/64-bit data type LLVM does not write (`vldr s0,
/// [r0]`, `vpush {d8}`); the 16-bit one is written (`vldr.16`).
const Set<String> _implicitDtSize = {
  'vldr',
  'vstr',
  'vldmia',
  'vldmdb',
  'vstmia',
  'vstmdb',
  'vpush',
  'vpop',
};

/// LLVM's names of the barrier options of DMB/DSB/ISB.
const Map<int, String> _barrierOptions = {
  15: 'sy',
  14: 'st',
  13: 'ld',
  11: 'ish',
  10: 'ishst',
  9: 'ishld',
  7: 'nsh',
  6: 'nshst',
  5: 'nshld',
  3: 'osh',
  2: 'oshst',
  1: 'oshld',
};

/// LLVM's names of the condition codes (`hs`/`lo` for `cs`/`cc`).
String _condName(A32Cond c) => switch (c) {
      A32Cond.cs => 'hs',
      A32Cond.cc => 'lo',
      _ => c.name,
    };

/// Whether [op] is a shift by zero that LLVM omits (`lsl #0`, `ror #0`).
bool _isZeroShift(Object op) =>
    op is A32ShiftOp && !op.isReg && op.shift != A32Shift.rrx && op.amount == 0;

abstract final class A32Formatter {
  /// Appends the name of the GP register [id].
  static void formatGp(StringBuffer sb, int id) => sb.write(A32Gp(id));

  /// Appends the register [regId] of type [regType] (`format_register()`).
  static void formatRegister(StringBuffer sb, RegType regType, int regId) {
    switch (regType) {
      case RegType.gp32:
        sb.write(A32Gp(regId));
      case RegType.vec32:
        sb.write('s$regId');
      case RegType.vec64:
        sb.write('d$regId');
      case RegType.vec128:
        sb.write('q$regId');
      default:
        sb.write('<Reg-${regType.value}:$regId>');
    }
  }

  /// Appends the instruction [instId] (composed with its data types and
  /// condition code, [A32Inst.compose]) with [ops].
  static void formatInstruction(StringBuffer sb, int formatFlags,
      Object? emitter, int instId, List<Object> ops) {
    final (id, dt, dt2, cond) = a32SplitInstId(instId);
    if (id < 0 || id >= A32InstId.kCount) {
      sb.write('<Unknown>');
      return;
    }
    A32Form? form;
    try {
      form = a32Match(instId, a32WithPhysRegs(ops)).form;
    } on A32EmitError {
      form = null;
    }

    final name = kA32InstNames[id];

    // `mov r0, r1, lsl #3` is written `lsl r0, r1, #3` (LLVM's preferred
    // alias of MOV with a shifted register).
    if ((name == 'mov' || name == 'movs') &&
        ops.length == 3 &&
        ops[2] is A32ShiftOp &&
        !_isZeroShift(ops[2])) {
      final sh = ops[2] as A32ShiftOp;
      sb.write('${sh.shift.name}${name == 'movs' ? 's' : ''}');
      if (cond != A32Cond.al) sb.write(_condName(cond));
      sb.write(' ${ops[0]}, ${ops[1]}');
      if (sh.isReg) {
        sb.write(', ${sh.reg}');
      } else if (sh.shift != A32Shift.rrx) {
        sb.write(', #${sh.amount}');
      }
      return;
    }

    // `vcle.f32 d0, d1, d2` is `vcge.f32 d0, d2, d1` (the database encodes
    // the "less than" comparisons of two registers with swapped operands).
    const swapped = {
      'vcle': 'vcge',
      'vclt': 'vcgt',
      'vacle': 'vacge',
      'vaclt': 'vacgt',
    };
    if (swapped.containsKey(name) && ops.length == 3 && ops[2] is A32Vec) {
      formatInstruction(
          sb,
          formatFlags,
          emitter,
          A32Inst.compose(_idOf(swapped[name]!), dt: dt, dt2: dt2, cond: cond),
          [ops[0], ops[2], ops[1]]);
      return;
    }

    var mnemonic = switch (name) {
      'ldmia' => 'ldm',
      'stmia' => 'stm',
      // `vld1r.8 d0, [r0]` is `vld1.8 {d0[]}, [r0]` (all lanes).
      'vld1r' ||
      'vld2r' ||
      'vld3r' ||
      'vld4r' =>
        name.substring(0, name.length - 1),
      _ => name,
    };
    var skipFirst = false;
    // `stmdb sp!, {...}` is `push {...}`, `ldm sp!, {...}` is `pop {...}`.
    if ((name == 'stmdb' || name == 'ldmia') &&
        ops.length == 2 &&
        ops[0] is A32Mem &&
        (ops[0] as A32Mem).base == sp &&
        (ops[0] as A32Mem).isPreIndex &&
        ops[1] is A32RegList &&
        (ops[1] as A32RegList).count > 1) {
      mnemonic = name == 'stmdb' ? 'push' : 'pop';
      skipFirst = true;
    }
    // `vstmdb sp!, {...}` is `vpush {...}`, `vldmia sp!, {...}` is
    // `vpop {...}`.
    if ((name == 'vstmdb' || name == 'vldmia') &&
        ops.length == 2 &&
        ops[0] is A32Mem &&
        (ops[0] as A32Mem).base == sp &&
        (ops[0] as A32Mem).isPreIndex) {
      mnemonic = name == 'vstmdb' ? 'vpush' : 'vpop';
      skipFirst = true;
    }
    sb.write(mnemonic);
    if (cond != A32Cond.al) sb.write(_condName(cond));
    // Without a matching form (an instruction that failed to encode), the
    // data type is written as the first form accepting it would.
    final dtForm =
        form ?? a32FormsOf(id).where((f) => f.acceptsDt(dt.value)).firstOrNull;
    var style = _dtStyleOverrides[name] ?? dtForm?.dtStyle ?? A32DtStyle.kExact;
    if (name == 'vmov' &&
        style == A32DtStyle.kInt &&
        (form?.signature.contains('[#i]') ?? false)) {
      style = A32DtStyle.kSize;
    }
    if (_implicitDtSize.contains(name)) {
      style = dt.size == 2 ? A32DtStyle.kSize : A32DtStyle.kNone;
    }
    if (dt != A32DataType.none) {
      switch (style) {
        case A32DtStyle.kNone:
          break;
        case _ when name == 'vcls':
          // VCLS counts sign bits: LLVM only accepts the signed types.
          sb.write('.s${dt.size * 8}');
        case A32DtStyle.kInt:
          sb.write('.${_intName(dt)}');
        case A32DtStyle.kSize:
          sb.write('.${dt.size * 8}');
        default:
          sb.write('.${dt.text}');
      }
    }
    if (dt2 != A32DataType.none) sb.write('.${dt2.text}');

    final specs = form?.ops;
    final isTable = name == 'vtbl' || name == 'vtbx';
    var argIndex = 0;
    var first = true;
    for (var i = skipFirst ? 1 : 0; i < ops.length; i++) {
      final op = ops[i];
      final spec =
          specs != null && argIndex < specs.length ? specs[argIndex] : null;
      // LLVM omits shifts by zero (`lsl #0`, `ror #0`).
      if (_isZeroShift(op) &&
          spec != null &&
          spec.kind == A32OpKind.kShiftImm &&
          name != 'pkhtb') {
        argIndex++;
        continue;
      }
      sb.write(first ? ' ' : ', ');
      first = false;
      if (op is A32VecList &&
          spec != null &&
          (spec.kind == A32OpKind.kVecD || spec.kind == A32OpKind.kVecS)) {
        // Consecutive registers given as a list (`vtbl.8 d0, {d1, d2}, d3`).
        argIndex += op.count;
        sb.write('{${op.regs.join(', ')}}');
        continue;
      }
      argIndex++;
      if (isTable && i == 1 && op is A32Vec) {
        // The table registers of VTBL/VTBX: `{d1, d2}`.
        final regs = [op];
        while (i + 2 < ops.length && ops[i + 1] is A32Vec) {
          regs.add(ops[++i] as A32Vec);
          argIndex++;
        }
        sb.write('{${regs.join(', ')}}');
        continue;
      }
      if (_isStructure(name) && i == 0 && op is A32Vec) {
        // A single register of VLD1/VST1 (`vld1.8 {d0}, [r0]`).
        sb.write('{$op}');
        continue;
      }
      if (_isAllLanes(name) && (op is A32VecList || op is A32Vec)) {
        final regs = op is A32VecList ? op.regs : [op as A32Vec];
        sb.write('{${regs.map((r) => '$r[]').join(', ')}}');
        continue;
      }
      if ((name == 'dmb' || name == 'dsb' || name == 'isb') && op is int) {
        final opt =
            name == 'isb' ? (op == 15 ? 'sy' : null) : _barrierOptions[op];
        sb.write(opt ?? '#0x${op.toRadixString(16)}');
        continue;
      }
      if (name == 'setend' && op is int) {
        sb.write(op == 0 ? 'le' : 'be');
        continue;
      }
      if (spec != null && spec.kind == A32OpKind.kVecNList && op is A32Vec) {
        sb.write('{$op}');
        continue;
      }
      _formatOperand(sb, formatFlags, emitter, name, op, spec, dt);
    }

    // Absent optional immediates are written as zero (`mcr ..., #0`).
    if (specs != null) {
      for (var i = argIndex; i < specs.length; i++) {
        if (specs[i].isOptional && specs[i].kind == A32OpKind.kImm) {
          sb.write(', #0');
        }
      }
    }

    // The implicit FPSCR of VMRS/VMSR.
    if (name == 'vmrs') sb.write(', fpscr');
  }

  static bool _isAllLanes(String name) =>
      name == 'vld1r' || name == 'vld2r' || name == 'vld3r' || name == 'vld4r';

  /// ASIMD structure loads and stores (`vld1`..`vld4`, `vst1`..`vst4`).
  static bool _isStructure(String name) =>
      name.length == 4 &&
      (name.startsWith('vld') || name.startsWith('vst')) &&
      '1234'.contains(name[3]);

  static int _idOf(String name) => kA32InstNames.indexOf(name);

  static String _intName(A32DataType dt) => switch (dt) {
        A32DataType.s8 || A32DataType.u8 => 'i8',
        A32DataType.s16 || A32DataType.u16 => 'i16',
        A32DataType.s32 || A32DataType.u32 => 'i32',
        A32DataType.s64 || A32DataType.u64 => 'i64',
        _ => dt.text,
      };

  /// Appends an operand of an A32 instruction (by its [spec] when the
  /// instruction matched a form).
  static void formatOperand(
          StringBuffer sb, int formatFlags, Object? emitter, Object op) =>
      _formatOperand(sb, formatFlags, emitter, '', op, null, A32DataType.none);

  static void _formatOperand(StringBuffer sb, int formatFlags, Object? emitter,
      String name, Object op, A32OpSpec? spec, A32DataType dt) {
    final kind = spec?.kind ?? 0;
    switch (op) {
      case A32Gp():
        if (name == 'vmrs' && op.isPc) {
          sb.write('APSR_nzcv');
        } else if (name == 'vmsr') {
          sb.write('fpscr, $op');
        } else if (kind == A32OpKind.kGp &&
            (spec!.flags & A32OpFlags.kSingleList) != 0) {
          sb.write('{${_regText(emitter, op)}}');
        } else {
          sb.write(_regText(emitter, op));
        }
      case A32Vec():
        sb.write(_regText(emitter, op));
      case A32RegList():
        sb.write(op);
      case A32VecList():
        sb.write('{${op.regs.join(', ')}}');
      case A32ShiftOp():
        sb.write(op);
      case A32Mem():
        _formatMem(sb, formatFlags, emitter, name, op, spec);
      case Label():
        Formatter.formatLabel(sb, formatFlags, emitter, op.id);
      case LabelOp():
        Formatter.formatLabel(sb, formatFlags, emitter, op.label.id);
      default:
        _formatImm(sb, name, op, spec, dt);
    }
  }

  static void _formatImm(StringBuffer sb, String name, Object op,
      A32OpSpec? spec, A32DataType dt) {
    final kind = spec?.kind ?? 0;
    final immName = spec?.name ?? '';
    double? d;
    int? v;
    switch (op) {
      case int():
        v = op;
      case double():
        d = op;
      case Imm():
        if (op.isDouble) {
          d = op.valueAsDouble;
        } else {
          v = op.value;
        }
    }

    if (kind == A32OpKind.kCoproc) {
      sb.write('p$v');
      return;
    }
    if (kind == A32OpKind.kCReg) {
      sb.write('c$v');
      return;
    }
    if (immName == 'immVFP' || d != null) {
      sb.write('#${_formatDouble(d ?? v!.toDouble())}');
      return;
    }
    if (immName == 'aif') {
      sb.write(_aif(v!));
      return;
    }
    if (immName == 'immV') {
      final x = switch (dt.size) {
        1 => v! & 0xFF,
        2 => v! & 0xFFFF,
        4 => v! & 0xFFFFFFFF,
        _ => v!,
      };
      sb.write('#0x${_hex64(x)}');
      return;
    }
    if (immName == 'immA') {
      sb.write('#${v!.toSigned(32)}');
      return;
    }
    sb.write('#$v');
  }

  /// [v] as an unsigned 64-bit hexadecimal number.
  static String _hex64(int v) {
    if (v >= 0) return v.toRadixString(16);
    return '${(v >>> 32).toRadixString(16)}'
        '${(v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}';
  }

  static String _aif(int v) =>
      '${v & 4 != 0 ? 'a' : ''}${v & 2 != 0 ? 'i' : ''}${v & 1 != 0 ? 'f' : ''}';

  /// A double as LLVM prints it (`1.000000e+00`).
  static String _formatDouble(double d) {
    final s = d.toStringAsExponential(6);
    final e = s.indexOf('e');
    final mantissa = s.substring(0, e);
    var exp = s.substring(e + 1);
    final sign = exp.startsWith('-') ? '-' : '+';
    exp = exp.replaceFirst(RegExp(r'^[+-]'), '');
    return '${mantissa}e$sign${exp.padLeft(2, '0')}';
  }

  /// The name of the register [reg]: the name of a virtual register of a
  /// compiler (`format_virt_reg_name()`, as the other formatters).
  static String _regText(Object? emitter, BaseReg reg) {
    if (reg.id >= Globals.kMinVirtId && emitter is BaseCompiler) {
      final virtReg = emitter.virtRegById(reg.id);
      if (virtReg != null) {
        final sb = StringBuffer();
        Formatter.formatVirtRegName(sb, virtReg);
        return sb.toString();
      }
    }
    return reg.toString();
  }

  /// Load/store multiple instructions (a base register without brackets).
  static bool _isMultiple(String name) =>
      name.startsWith('ldm') ||
      name.startsWith('stm') ||
      name.startsWith('vldm') ||
      name.startsWith('vstm') ||
      name.startsWith('rfe') ||
      name.startsWith('srs');

  static void _formatMem(StringBuffer sb, int formatFlags, Object? emitter,
      String name, A32Mem mem, A32OpSpec? spec) {
    if (mem.label != null) {
      Formatter.formatLabel(sb, formatFlags, emitter, mem.label!.id);
      if (mem.offset != 0) {
        sb.write(mem.offset > 0 ? ' + ${mem.offset}' : ' - ${-mem.offset}');
      }
      return;
    }
    final base = _regText(emitter, mem.base!);
    // `ldm r0!, {...}`, `vldmia r0!, {...}`, `rfeda r0!`: a base register
    // with an optional writeback, without brackets.
    if (spec != null &&
        spec.memOffsetField < 0 &&
        spec.memIndexField < 0 &&
        spec.memFixed == 0 &&
        ((spec.memModes & A32MemModes.kPre) != 0 || _isMultiple(name))) {
      sb.write(base);
      if (mem.isPreIndex) sb.write('!');
      return;
    }

    String indexText() {
      final sb2 = StringBuffer();
      if (mem.indexSubtract) sb2.write('-');
      sb2.write(_regText(emitter, mem.index!));
      if (mem.shift == A32Shift.rrx) {
        sb2.write(', rrx');
      } else if (mem.shiftAmount != 0) {
        sb2.write(', ${mem.shift.name} #${mem.shiftAmount}');
      }
      return sb2.toString();
    }

    if (mem.index != null) {
      switch (mem.mode) {
        case A32OffsetMode.fixed:
          sb.write('[$base, ${indexText()}]');
        case A32OffsetMode.preIndex:
          sb.write('[$base, ${indexText()}]!');
        case A32OffsetMode.postIndex:
          sb.write('[$base], ${indexText()}');
      }
      return;
    }
    // ASIMD writeback by the transfer size.
    if (spec != null && spec.memFixed != 0) {
      sb.write('[$base]!');
      return;
    }
    switch (mem.mode) {
      case A32OffsetMode.fixed:
        if (mem.offset == 0) {
          sb.write('[$base]');
        } else {
          sb.write('[$base, #${mem.offset}]');
        }
      case A32OffsetMode.preIndex:
        if (spec != null && spec.memOffsetField < 0 && mem.offset == 0) {
          sb.write('[$base]!');
        } else {
          sb.write('[$base, #${mem.offset}]!');
        }
      case A32OffsetMode.postIndex:
        sb.write('[$base], #${mem.offset}');
    }
  }

  /// The instruction [instId] with [ops] as text.
  static String instructionToString(int instId, List<Object> ops,
      [Object? emitter]) {
    final sb = StringBuffer();
    formatInstruction(sb, 0, emitter, instId, ops);
    return sb.toString();
  }

  /// Bytes of [opcode] as hex (as LLVM's `@ encoding` little-endian order).
  static String opcodeHex(int opcode) => a32OpcodeBytes(opcode)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();

  static Uint8List bytes(int opcode) => a32OpcodeBytes(opcode);
}
