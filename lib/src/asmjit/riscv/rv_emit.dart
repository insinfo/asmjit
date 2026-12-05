/// RISC-V instruction encoder.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. This
/// has the role of upstream `a64::Assembler::_emit()`
/// (asmjit/arm/a64assembler.cpp): it selects the encoding form of an
/// instruction by its operands, checks them and encodes them as the
/// instruction database (rv_inst_db.g.dart, generated from riscv-opcodes)
/// describes, and creates the label fixups and relocations of pc-relative
/// operands. All instruction words come from the database: [encode] only
/// places operand values into the fields it lists.
library;

import '../core/code_buffer.dart';
import '../core/code_holder.dart';
import '../core/error.dart';
import '../core/fixup.dart';
import '../core/globals.dart';
import '../core/labels.dart';
import '../core/operand.dart';
import 'rv_inst_db.g.dart';
import 'rv_instdb.dart';
import 'rv_operand.dart';

/// An instruction the encoder rejected: the upstream-style [error] and a
/// description.
final class RVEmitError implements Exception {
  final AsmJitError error;
  final String message;

  const RVEmitError(this.error, this.message);

  @override
  String toString() => 'RVEmitError(${errorAsString(error)}: $message)';
}

/// Whether [o] is an integer immediate (`int` or an integer [Imm]).
bool rvIsImm(Object? o) => o is int || (o is Imm && o.isInt);

/// The value of the integer immediate [o].
int rvImmValue(Object o) => o is Imm ? o.value : o as int;

/// Whether [o] is a label operand.
bool rvIsLabel(Object? o) => o is Label || o is LabelOp;

/// The label of the label operand [o].
Label rvLabel(Object o) => o is LabelOp ? o.label : o as Label;

/// Whether the operand [o] has the kind of [spec].
bool rvOperandMatches(RVOpSpec spec, Object? o) => switch (spec.kind) {
      RVOpKind.kGp || RVOpKind.kSp => o is RVGp,
      RVOpKind.kFp => o is RVFp,
      RVOpKind.kMem => o is RVMem,
      RVOpKind.kImm || RVOpKind.kCsr || RVOpKind.kFence => rvIsImm(o),
      RVOpKind.kRel => rvIsImm(o) || rvIsLabel(o),
      RVOpKind.kRm => o is RVRoundingMode,
      _ => false,
    };

/// The index of the form of [info] whose operands [ops] match, or -1.
int rvSelectForm(RVInstInfo info, List<Object> ops) {
  for (var i = 0; i < info.forms.length; i++) {
    final form = info.forms[i];
    if (ops.length < form.minOps || ops.length > form.ops.length) continue;
    var ok = true;
    for (var j = 0; j < ops.length && ok; j++) {
      ok = rvOperandMatches(form.ops[j], ops[j]);
    }
    if (ok) return i;
  }
  return -1;
}

/// The operands of the canonical (first) form of [info] equivalent to [ops]
/// of its form [formIndex]: the registers and offsets an alias form fixes
/// are read back from its encoding (`jal L` -> `jal ra, L`, `jalr a0` ->
/// `jalr ra, 0(a0)`).
List<Object> rvCanonicalOps(RVInstInfo info, int formIndex, List<Object> ops) {
  if (formIndex <= 0) return ops;
  final alt = info.forms[formIndex];
  final canonical = info.forms[0];

  Object? byField(int kind, int field) {
    for (var j = 0; j < alt.ops.length && j < ops.length; j++) {
      final s = alt.ops[j];
      if (s.kind == kind && s.fields.isNotEmpty && s.fields.first == field) {
        return ops[j];
      }
    }
    return null;
  }

  int fixedField(int field) =>
      (alt.match >> (field & 0xFF)) & ((1 << (field >> 8)) - 1);

  int fixedImm(RVOpSpec s) {
    var v = 0;
    for (final e in s.scatter) {
      if ((alt.match >> (e >> 8)) & 1 != 0) v |= 1 << (e & 0xFF);
    }
    return v;
  }

  return [
    for (final s in canonical.ops)
      switch (s.kind) {
        RVOpKind.kGp => byField(RVOpKind.kGp, s.fields.first) ??
            RVGp(fixedField(s.fields.first)),
        RVOpKind.kFp => byField(RVOpKind.kFp, s.fields.first) ??
            RVFp(fixedField(s.fields.first)),
        RVOpKind.kMem => RVMem(
            byField(RVOpKind.kGp, s.fields.first) as RVGp? ??
                RVGp(fixedField(s.fields.first)),
            fixedImm(s)),
        _ => ops[alt.ops.indexWhere((a) => a.kind == s.kind)],
      }
  ];
}

/// The label fixup format of the pc-relative operand [spec] of an
/// instruction of [size] bytes.
OffsetFormat rvRelFormat(RVOpSpec spec, int size) {
  final type = switch ((size, spec.immHi)) {
    (4, 12) => OffsetType.kRISCV_BType,
    (4, 20) => OffsetType.kRISCV_JType,
    (2, 8) => OffsetType.kRISCV_CBType,
    (2, 11) => OffsetType.kRISCV_CJType,
    _ => throw StateError('no offset format for a $size-byte instruction'),
  };
  return OffsetFormat()
    ..resetToImmValue(type, size, 0, spec.immHi - spec.immLo + 1, spec.immLo);
}

/// The RISC-V encoder of an assembler: encodes instructions into the
/// buffer of [section] of [code].
final class RVEncoder {
  final CodeHolder code;

  /// The section written to.
  Section section;

  RVEncoder(this.code, this.section);

  CodeBuffer get _buf => section.buffer;

  /// Encodes [instId] with [ops] at the end of [section] (a single
  /// instruction: not a macro). Throws [RVEmitError].
  void emit(int instId, List<Object> ops) {
    final info = _info(instId);
    if (info.isMacro) {
      throw RVEmitError(AsmJitError.invalidInstruction,
          '${info.name} is expanded by the assembler');
    }
    final formIndex = rvSelectForm(info, ops);
    if (formIndex < 0) {
      throw RVEmitError(AsmJitError.invalidInstruction,
          '${info.name}: no form takes (${ops.join(', ')})');
    }
    final pc = _buf.length;
    final word = encode(info, info.forms[formIndex], ops, pc: pc);
    if (info.size == 2) {
      _buf.emit16(word);
    } else {
      _buf.emit32(word);
    }
  }

  static RVInstInfo _info(int instId) {
    if (instId < 0 || instId >= kRVInstDb.length) {
      throw RVEmitError(
          AsmJitError.invalidInstruction, 'Invalid instruction id $instId');
    }
    return kRVInstDb[instId];
  }

  /// Encodes [ops] by [form] of [info] for the instruction at [pc] of
  /// [section] and returns the instruction word. Unresolved pc-relative
  /// operands get a label fixup or a relocation (unless [dryRun], which
  /// only validates).
  int encode(RVInstInfo info, RVInstForm form, List<Object> ops,
      {required int pc, bool dryRun = false}) {
    var word = form.match;
    for (var i = 0; i < form.ops.length; i++) {
      final spec = form.ops[i];
      final Object? op = i < ops.length ? ops[i] : null;
      switch (spec.kind) {
        case RVOpKind.kGp:
        case RVOpKind.kFp:
          word |= _reg(info, spec, (op! as BaseReg).id);
        case RVOpKind.kSp:
          if ((op! as RVGp).id != RVGp.kIdSp) {
            throw RVEmitError(
                AsmJitError.invalidPhysId, '${info.name}: $op is not sp');
          }
        case RVOpKind.kMem:
          final mem = op! as RVMem;
          if (spec.hasFlag(RVOpFlags.kBaseSp)) {
            if (mem.base.id != RVGp.kIdSp) {
              throw RVEmitError(AsmJitError.invalidAddress,
                  '${info.name}: the base must be sp, not ${mem.base}');
            }
          } else {
            word |= _reg(info, spec, mem.base.id);
          }
          if (spec.hasImm) {
            word |=
                _imm(info, spec, mem.offset, AsmJitError.invalidDisplacement);
          } else if (mem.offset != 0) {
            throw RVEmitError(AsmJitError.invalidDisplacement,
                '${info.name}: the address takes no offset');
          }
        case RVOpKind.kImm:
          word |=
              _imm(info, spec, rvImmValue(op!), AsmJitError.invalidImmediate);
        case RVOpKind.kRel:
          word |= _rel(info, spec, op!, pc, dryRun);
        case RVOpKind.kCsr:
        case RVOpKind.kFence:
          word |= _field(info, spec, rvImmValue(op!));
        case RVOpKind.kRm:
          word |= _field(info, spec,
              op == null ? spec.defaultValue : (op as RVRoundingMode).value);
      }
    }
    return word;
  }

  /// The [field] bits of [value] (`lsb | width << 8`).
  static int _place(int field, int value) =>
      (value & ((1 << (field >> 8)) - 1)) << (field & 0xFF);

  int _field(RVInstInfo info, RVOpSpec spec, int value) {
    final field = spec.fields.first;
    if (value < 0 || value >= 1 << (field >> 8)) {
      throw RVEmitError(AsmJitError.invalidImmediate,
          '${info.name}: $value does not fit ${field >> 8} bits');
    }
    return _place(field, value);
  }

  int _reg(RVInstInfo info, RVOpSpec spec, int id) {
    if (id >= Globals.kMinVirtId) {
      throw RVEmitError(AsmJitError.illegalVirtReg,
          '${info.name}: virtual register ${id - Globals.kMinVirtId}');
    }
    if (id < 0 || id > 31) {
      throw RVEmitError(
          AsmJitError.invalidPhysId, '${info.name}: register id $id');
    }
    var value = id;
    if (spec.hasFlag(RVOpFlags.kRegCompressed)) {
      if (id < 8 || id > 15) {
        throw RVEmitError(AsmJitError.invalidPhysId,
            '${info.name}: x$id/f$id is not one of x8-x15/f8-f15');
      }
      value = id - 8;
    }
    if (spec.hasFlag(RVOpFlags.kRegNonZero) && id == 0) {
      throw RVEmitError(
          AsmJitError.invalidPhysId, '${info.name}: the register cannot be x0');
    }
    if (spec.hasFlag(RVOpFlags.kRegNotSp) && id == RVGp.kIdSp) {
      throw RVEmitError(
          AsmJitError.invalidPhysId, '${info.name}: the register cannot be sp');
    }
    var word = 0;
    for (final f in spec.fields) {
      word |= _place(f, value);
    }
    return word;
  }

  /// The scattered bits of the immediate [v] of [spec], checked against
  /// its range ([err] otherwise).
  static int _imm(RVInstInfo info, RVOpSpec spec, int v, AsmJitError err) {
    final bits = rvEncodeImm(spec, v);
    if (bits == null) {
      throw RVEmitError(err, '${info.name}: immediate $v out of range');
    }
    return bits;
  }

  int _rel(RVInstInfo info, RVOpSpec spec, Object op, int pc, bool dryRun) {
    if (rvIsLabel(op)) {
      final label = rvLabel(op);
      // Validation (dryRun) does not know the labels of the code.
      if (!label.isValid || (!dryRun && label.id >= code.labelCount)) {
        throw RVEmitError(AsmJitError.invalidLabel, 'Invalid label $label');
      }
      if (dryRun) return 0;
      if (code.isLabelBoundTo(label, section.id)) {
        final disp = code.getLabelOffset(label)! - pc;
        return _imm(info, spec, disp, AsmJitError.invalidDisplacement);
      }
      code.newFixup(label, section.id, pc, 0, rvRelFormat(spec, info.size));
      return 0;
    }

    final target = rvImmValue(op);
    final baseAddress = code.baseAddress;
    if (baseAddress == null) {
      if (dryRun) return 0;
      // Create a RelocEntry as the offset cannot be calculated now.
      final re = code.newRelocEntry(RelocType.absToRel);
      re.sourceSectionId = section.id;
      re.sourceOffset = pc;
      re.format = rvRelFormat(spec, info.size);
      re.payload = target + info.size;
      return 0;
    }
    return _imm(info, spec, target - (baseAddress + pc),
        AsmJitError.invalidDisplacement);
  }
}

/// The scattered bits of the immediate [v] of [spec] (see [RVOpSpec]), or
/// null if [v] is out of its range, misaligned or a forbidden zero.
int? rvEncodeImm(RVOpSpec spec, int v) {
  if (spec.hasFlag(RVOpFlags.kUpper)) {
    // The 20-bit value of bits 31:12 as written in the assembly syntax.
    if (v < 0 || v > 0xFFFFF) return null;
    v = v.toSigned(20) << 12;
  }
  final lo = spec.immLo, hi = spec.immHi;
  if (v & ((1 << lo) - 1) != 0) return null;
  if (spec.hasFlag(RVOpFlags.kSigned)) {
    if (v < -(1 << hi) || v > (1 << hi) - 1) return null;
  } else if (v < 0 || v > (1 << (hi + 1)) - 1) {
    return null;
  }
  if (spec.hasFlag(RVOpFlags.kNonZero) && v == 0) return null;
  var bits = 0;
  for (final e in spec.scatter) {
    if ((v >> (e & 0xFF)) & 1 != 0) bits |= 1 << (e >> 8);
  }
  return bits;
}
