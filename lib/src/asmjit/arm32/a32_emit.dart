/// AArch32 (A32) instruction encoder.
///
/// **No upstream counterpart**: upstream asmjit has no AArch32 assembler.
/// This is a generic interpreter of the A32 forms generated from upstream's
/// `db/isa_aarch32.json` (a32_inst_db.g.dart): it selects the first form of
/// the instruction whose operands, data types and condition code match, fills
/// the opcode fields from the operands and writes them at the bit positions
/// the database gives. The immediate functions of the database (`"imm"`:
/// `VecShiftNImm`, `VecMovImm`...) and the ARM modified immediate (`#immA`,
/// upstream `arm::Utils::encode_aarch32_imm()`) are implemented here.
/// PC-relative operands use the AArch32 offset formats of upstream's
/// asmjit/core/fixup.h (`kAArch32_ADR`, `kAArch32_U23_SignedOffset`...).
///
/// The bytes are validated against LLVM (test/asmjit/a32_encoding_goldens_test.dart).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../core/code_holder.dart';
import '../core/code_writer.dart';
import '../core/error.dart';
import '../core/fixup.dart';
import '../core/labels.dart';
import '../core/operand.dart';
import 'a32.dart';
import 'a32_inst_db.g.dart';
import 'a32_instdb.dart';

/// An instruction the encoder cannot encode: [error] is the name of the
/// [AsmJitError] (`invalidInstruction`, `invalidImmediate`...).
class A32EmitError extends ArgumentError {
  final String error;
  final String instruction;

  A32EmitError(this.error, this.instruction)
      : super('a32 $instruction: $error');

  AsmJitError get asmJitError => errorFromString(error);
}

/// `arm::Utils::encode_aarch32_imm()` (asmjit/arm/armutils.h): the 12-bit
/// ARM modified immediate (`rot:4|imm8`) of [imm], or null.
int? encodeAArch32Imm(int imm) {
  if (imm < 0 || imm > 0xFFFFFFFF) return null;
  var v = imm;
  var r = 0;
  if (v <= 0xFF) return v;

  int ror(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xFFFFFFFF;

  // Rotate if there are bits on both ends (LSB and MSB) (otherwise we would
  // not be able to calculate the rotation with ctz).
  if ((v & 0xFF0000FF) != 0) {
    v = ror(v, 16);
    r = 16;
  }
  var tz = 0;
  while (tz < 32 && (v >> tz) & 1 == 0) {
    tz++;
  }
  final n = tz & ~1;
  r = (r - n) & 0x1E;
  v = n == 0 ? v : ror(v, n);
  if (v > 0xFF) return null;
  return v | (r << 7);
}

/// The value of the ARM modified immediate [imm12] (`ARMExpandImm()`).
int decodeAArch32Imm(int imm12) {
  final v = imm12 & 0xFF;
  final r = (imm12 >> 7) & 0x1E;
  if (r == 0) return v;
  return ((v >>> r) | (v << (32 - r))) & 0xFFFFFFFF;
}

/// `VFPExpandImm()`: the value of the 8-bit VFP immediate [imm8].
double vfpExpandImm(int imm8) {
  final sign = (imm8 >> 7) & 1;
  final b = (imm8 >> 6) & 1;
  final cd = (imm8 >> 4) & 3;
  final frac = imm8 & 0xF;
  final e = b == 1 ? cd - 3 : cd + 1;
  final v = (1 + frac / 16) * math.pow(2, e);
  return sign == 1 ? -v : v;
}

/// The 8-bit VFP immediate of [value], or null.
int? encodeVfpImm(double value) {
  for (var i = 0; i < 256; i++) {
    if (vfpExpandImm(i) == value && !(value == 0)) return i;
  }
  return null;
}

/// The match of an instruction to an A32 form: the field values, and the
/// PC-relative operand to resolve once the opcode is written.
final class A32Match {
  final A32Form form;
  final List<int> values = List<int>.filled(A32Field.kCount, 0);
  int setMask = 0;

  /// The label of a PC-relative operand, or null.
  Label? label;

  /// Offset added to the label address.
  int labelOffset = 0;

  /// Raw PC-relative displacement (an integer branch target), or null.
  int? rawRel;

  A32Match(this.form);

  /// The opcode with the fixed bits and all the field values.
  int get opcode {
    var op = form.opcode;
    for (final occ in form.fields) {
      final f = occ & 0xFF;
      final bit = (occ >> 8) & 0xFF;
      final from = (occ >> 16) & 0xFF;
      final size = (occ >> 24) & 0xFF;
      op |= ((values[f] >>> from) & ((1 << size) - 1)) << bit;
    }
    return op & 0xFFFFFFFF;
  }

  bool get hasRel => label != null || rawRel != null;
}

/// Number of bits of [field] in [form] (the sum of its occurrences; a field
/// written twice with the same bits, as `Vn[3:0]` of `vmov`, counts once).
int _fieldBits(A32Form form, int field) {
  var mask = 0;
  for (final occ in form.fields) {
    if (occ & 0xFF != field) continue;
    final from = (occ >> 16) & 0xFF;
    final size = (occ >> 24) & 0xFF;
    mask |= ((1 << size) - 1) << from;
  }
  var bits = 0;
  while (mask >> bits != 0) {
    bits++;
  }
  return bits;
}

bool _formHasField(A32Form form, int field) {
  for (final occ in form.fields) {
    if (occ & 0xFF == field) return true;
  }
  return false;
}

/// Thrown by the matcher: the form does not match (with an [error] and the
/// operand [progress] reached, to report the most specific error).
class _NoMatch implements Exception {
  final String error;
  final int progress;
  _NoMatch(this.error, this.progress);
}

/// The integer value of an immediate operand, or null.
int? _intOf(Object? o) => switch (o) {
      int() => o,
      Imm() when o.isInt => o.value,
      _ => null,
    };

/// The floating point value of an immediate operand, or null.
double? _doubleOf(Object? o) => switch (o) {
      double() => o,
      int() => o.toDouble(),
      Imm() => o.isDouble ? o.valueAsDouble : o.value.toDouble(),
      _ => null,
    };

Label? _labelOf(Object? o) => switch (o) {
      Label() => o,
      LabelOp() => o.label,
      _ => null,
    };

/// Matches [ops] to [form]; returns the match or throws [_NoMatch].
A32Match _match(A32Form form, A32DataType dt, A32DataType dt2, A32Cond cond,
    List<Object> ops) {
  final m = A32Match(form);
  var progress = 0;

  Never fail(String error) => throw _NoMatch(error, progress);

  void set(int field, int value) {
    if (field < 0) return;
    final bit = 1 << field;
    if ((m.setMask & bit) != 0 && m.values[field] != value) {
      // The same field bound twice (`vcvt.f32.s16 Sx, Sx, #fbits`).
      fail('invalidInstruction');
    }
    m.values[field] = value;
    m.setMask |= bit;
  }

  void setChecked(int field, int value) {
    if (field < 0) return;
    if (value < 0 || value >= (1 << _fieldBits(form, field))) {
      fail('invalidImmediate');
    }
    set(field, value);
  }

  if (!form.acceptsDt(dt.value) || !form.acceptsDt2(dt2.value)) {
    fail('invalidInstruction');
  }
  if (form.hasCond) {
    set(A32Field.fcond, cond.encoding);
  } else if (cond != A32Cond.al) {
    fail('invalidInstruction');
  }

  final specs = form.ops;
  // Expand a register list given for consecutive register operands
  // (`vtbl.8 d0, {d1, d2}, d3`).
  var args = ops;
  if (args.any((o) => o is A32VecList)) {
    final expanded = <Object>[];
    for (var i = 0, s = 0; i < args.length; i++, s++) {
      final o = args[i];
      if (o is A32VecList &&
          s < specs.length &&
          (specs[s].kind == A32OpKind.kVecD ||
              specs[s].kind == A32OpKind.kVecS)) {
        expanded.addAll(o.regs);
        s += o.count - 1;
      } else {
        expanded.add(o);
      }
    }
    args = expanded;
  }

  if (args.length > specs.length) fail('invalidInstruction');

  // Registers of the operands, for consecutive / not-equal restrictions.
  final regIds = List<int>.filled(specs.length, -1);
  int esize() {
    if (dt == A32DataType.none) fail('invalidInstruction');
    return dt.size * 8;
  }

  // Raw values of the immediate function inputs.
  final immInputs = List<Object?>.filled(specs.length, null);

  void checkRestrict(A32OpSpec spec, int id, int index) {
    switch (spec.restrict) {
      case A32Restrict.kNe:
        if (id == spec.restrictValue) fail('invalidPhysId');
      case A32Restrict.kEq:
        if (id != spec.restrictValue) fail('invalidPhysId');
      case A32Restrict.kLe:
        if (id > spec.restrictValue) fail('invalidPhysId');
      case A32Restrict.kNotSpPc:
        if (id == A32Gp.kIdSp || id == A32Gp.kIdPc) fail('invalidPhysId');
      case A32Restrict.kNeOp:
        if (id == regIds[spec.restrictValue]) fail('invalidPhysId');
    }
  }

  // Encodes a shift (sop, n) or fails.
  (int, int) shiftOf(A32ShiftOp s, int kind) {
    if (s.isReg) fail('invalidInstruction');
    final a = s.amount;
    switch (s.shift) {
      case A32Shift.lsl:
        if (kind == A32ShiftKind.kAsr || kind == A32ShiftKind.kRor) {
          fail('invalidInstruction');
        }
        if (a < 0 || a > 31) fail('invalidImmediate');
        return (0, a);
      case A32Shift.lsr:
        if (kind != A32ShiftKind.kAny) fail('invalidInstruction');
        if (a < 1 || a > 32) fail('invalidImmediate');
        return (1, a & 31);
      case A32Shift.asr:
        if (kind != A32ShiftKind.kAny &&
            kind != A32ShiftKind.kAsr &&
            kind != A32ShiftKind.kLslOrAsr) {
          fail('invalidInstruction');
        }
        if (a < 1 || a > 32) fail('invalidImmediate');
        return (2, a & 31);
      case A32Shift.ror:
        if (kind != A32ShiftKind.kAny && kind != A32ShiftKind.kRor) {
          fail('invalidInstruction');
        }
        if (kind == A32ShiftKind.kRor) return (3, a);
        if (a < 1 || a > 31) fail('invalidImmediate');
        return (3, a);
      case A32Shift.rrx:
        if (kind != A32ShiftKind.kAny) fail('invalidInstruction');
        return (3, 0);
    }
  }

  for (var i = 0; i < specs.length; i++) {
    progress = i + 1;
    final spec = specs[i];
    final Object? arg = i < args.length ? args[i] : null;

    if (arg == null) {
      if (!spec.isOptional) fail('invalidInstruction');
      // Absent optional operand: a zero shift (`lsl #0`) or immediate.
      if (spec.kind == A32OpKind.kShiftImm) {
        // `{asr #n}` of PKHTB: an absent shift would encode ASR #32 (LLVM
        // assembles `pkhtb Rd, Rn, Rm` as `pkhbt Rd, Rm, Rn`).
        if (spec.shiftKind == A32ShiftKind.kAsr) fail('invalidInstruction');
        if (spec.shiftKind == A32ShiftKind.kAny ||
            spec.shiftKind == A32ShiftKind.kLslOrAsr) {
          set(A32Field.fsop, 0);
        }
        if (spec.field >= 0) set(spec.field, 0);
        immInputs[i] = const A32ShiftOp(A32Shift.ror, 0);
      } else if (spec.kind == A32OpKind.kImm) {
        set(spec.field, 0);
        immInputs[i] = 0;
      }
      continue;
    }

    switch (spec.kind) {
      case A32OpKind.kGp:
        var r = arg;
        if ((spec.flags & A32OpFlags.kSingleList) != 0) {
          if (r is! A32RegList || r.count != 1) fail('invalidInstruction');
          r = r.regs.first;
        }
        if (r is! A32Gp) fail('invalidInstruction');
        if ((spec.flags & A32OpFlags.kConsecutive) != 0) {
          if (i == 0 || regIds[i - 1] + 1 != r.id) fail('notConsecutiveRegs');
        }
        checkRestrict(spec, r.id, i);
        regIds[i] = r.id;
        set(spec.field, r.id);

      case A32OpKind.kVecS:
      case A32OpKind.kVecD:
      case A32OpKind.kVecQ:
        if (arg is! A32Vec) fail('invalidInstruction');
        final size = switch (spec.kind) {
          A32OpKind.kVecS => 32,
          A32OpKind.kVecD => 64,
          _ => 128,
        };
        if (arg.sizeBits != size) fail('invalidInstruction');
        if (arg.hasElementIndex != spec.hasElement) {
          fail('invalidInstruction');
        }
        final id = arg.encodingId;
        if ((spec.flags & A32OpFlags.kConsecutive) != 0) {
          if (i == 0 || regIds[i - 1] + (size == 128 ? 2 : 1) != id) {
            fail('notConsecutiveRegs');
          }
        }
        if (id > 31) fail('invalidPhysId');
        checkRestrict(spec, spec.kind == A32OpKind.kVecQ ? arg.id : id, i);
        regIds[i] = id;
        if (spec.field >= 0) {
          if (id >= (1 << _fieldBits(form, spec.field))) fail('invalidPhysId');
          set(spec.field, id);
        }
        if (spec.hasElement) {
          if (_formHasField(form, A32Field.fi)) {
            setChecked(A32Field.fi, arg.elementIndex);
          } else if (arg.elementIndex != 0) {
            fail('invalidElementIndex');
          }
        }

      case A32OpKind.kCReg:
      case A32OpKind.kCoproc:
        final v = _intOf(arg);
        if (v == null) fail('invalidInstruction');
        setChecked(spec.field, v);

      case A32OpKind.kGpList:
        if (arg is! A32RegList || arg.isEmpty) fail('invalidInstruction');
        immInputs[i] = arg;

      case A32OpKind.kVecSList:
      case A32OpKind.kVecDList:
        if (arg is! A32VecList ||
            arg.stride != 1 ||
            arg.first.hasElementIndex ||
            arg.count < 1 ||
            arg.first.sizeBits !=
                (spec.kind == A32OpKind.kVecSList ? 32 : 64)) {
          fail('invalidInstruction');
        }
        immInputs[i] = arg;

      case A32OpKind.kVecNList:
        final A32VecList list;
        if (arg is A32Vec && spec.count == 1) {
          list = A32VecList(arg, 1);
        } else if (arg is A32VecList) {
          list = arg;
        } else {
          fail('invalidInstruction');
        }
        if (list.first.sizeBits != 64 ||
            list.count != spec.count ||
            (list.count > 1 && list.stride != spec.stride) ||
            list.first.hasElementIndex != spec.hasElement) {
          fail('invalidInstruction');
        }
        final first = list.first.id;
        if (first + (spec.count - 1) * spec.stride > 31) fail('invalidPhysId');
        checkRestrict(spec, first, i);
        regIds[i] = first;
        set(spec.field, first);
        if (spec.hasElement) setChecked(A32Field.fi, list.first.elementIndex);

      case A32OpKind.kZero:
        final v = _doubleOf(arg);
        if (v == null || v != 0) fail('invalidImmediate');

      case A32OpKind.kImm:
        if (i == form.immOp0 || i == form.immOp1) {
          if (_intOf(arg) == null && _doubleOf(arg) == null) {
            fail('invalidInstruction');
          }
          immInputs[i] = arg;
          break;
        }
        var v = _intOf(arg);
        if (v == null) fail('invalidInstruction');
        if (spec.name == 'immA') {
          final enc = encodeAArch32Imm(v & 0xFFFFFFFF == v ? v : -1);
          if (enc == null) fail('invalidImmediate');
          set(A32Field.fimm, enc);
          break;
        }
        if (spec.restrict == A32Restrict.kLe && v > spec.restrictValue) {
          fail('invalidImmediate');
        }
        if ((spec.flags & A32OpFlags.kImmShift32) != 0) {
          if (v < 1 || v > 32) fail('invalidImmediate');
          v &= 31;
        }
        if ((spec.flags & A32OpFlags.kImmNonZero) != 0 && v == 0) {
          fail('invalidImmediate');
        }
        setChecked(spec.field, v);

      case A32OpKind.kRel:
        final label = _labelOf(arg);
        if (label != null) {
          m.label = label;
        } else {
          final v = _intOf(arg);
          if (v == null) fail('invalidInstruction');
          m.rawRel = v;
        }
        // The fields are written by the offset format.
        if (form.relFormat == A32RelFormat.kAdr) {
          set(A32Field.frelA, 0);
          set(A32Field.fP, 0);
          set(A32Field.fN, 0);
        } else {
          set(A32Field.frelS, 0);
        }

      case A32OpKind.kShiftImm:
        if (arg is! A32ShiftOp) fail('invalidInstruction');
        if (i == form.immOp0 || i == form.immOp1) {
          // `{ror #n}` of Ror8Imm, `lsl_or_asr #n` of SsatImm.
          if (spec.shiftKind == A32ShiftKind.kRor) {
            if (arg.isReg || arg.shift != A32Shift.ror) {
              fail('invalidInstruction');
            }
            immInputs[i] = arg;
            break;
          }
        }
        final (sop, n) = shiftOf(arg, spec.shiftKind);
        if (spec.shiftKind == A32ShiftKind.kAny ||
            spec.shiftKind == A32ShiftKind.kLslOrAsr) {
          set(A32Field.fsop, sop);
        }
        setChecked(spec.field, n);

      case A32OpKind.kShiftReg:
        if (arg is! A32ShiftOp || !arg.isReg) fail('invalidInstruction');
        if (arg.shift == A32Shift.rrx) fail('invalidInstruction');
        checkRestrict(spec, arg.reg!.id, i);
        set(A32Field.fsop, arg.shift.value);
        set(spec.field, arg.reg!.id);

      case A32OpKind.kMem:
        if (arg is! A32Mem) fail('invalidInstruction');
        _matchMem(form, spec, arg, m, set, setChecked, fail, checkRestrict,
            shiftOf, i, dt);

      default:
        fail('invalidInstruction');
    }
  }

  // Data type fields.
  if ((form.flags & A32FormFlags.kDtU) != 0) {
    set(
        A32Field.fU,
        switch (dt) {
          A32DataType.u8 ||
          A32DataType.u16 ||
          A32DataType.u32 ||
          A32DataType.u64 =>
            1,
          _ => 0,
        });
  }
  if ((form.flags & A32FormFlags.kDtP) != 0) {
    set(A32Field.fP, dt == A32DataType.p8 || dt == A32DataType.p64 ? 1 : 0);
  }
  if (_formHasField(form, A32Field.fsz)) {
    set(A32Field.fsz, _log2(esize() ~/ 8));
  }
  if (_formHasField(form, A32Field.fszM1)) {
    final sz = _log2(esize() ~/ 8);
    if (sz < 1) fail('invalidInstruction');
    set(A32Field.fszM1, sz - 1);
  }
  if (_formHasField(form, A32Field.falign)) set(A32Field.falign, 0);

  progress = specs.length + 1;
  if (form.immFn != A32ImmFn.kNone) {
    _immFn(form, dt, dt2, immInputs, set, setChecked, fail, esize);
  }

  // Every field must have a value.
  for (final occ in form.fields) {
    if ((m.setMask >> (occ & 0xFF)) & 1 == 0) fail('invalidState');
  }
  return m;
}

int _log2(int v) {
  var n = 0;
  while ((1 << n) < v) {
    n++;
  }
  return n;
}

void _matchMem(
    A32Form form,
    A32OpSpec spec,
    A32Mem mem,
    A32Match m,
    void Function(int, int) set,
    void Function(int, int) setChecked,
    Never Function(String) fail,
    void Function(A32OpSpec, int, int) checkRestrict,
    (int, int) Function(A32ShiftOp, int) shiftOf,
    int index,
    A32DataType dt) {
  final modes = spec.memModes;
  final hasOffset = spec.memOffsetField >= 0;
  final hasIndex = spec.memIndexField >= 0;

  if (mem.label != null) {
    if ((spec.flags & A32OpFlags.kMemPcRel) == 0 ||
        mem.index != null ||
        !mem.isFixedOffset) {
      fail('invalidAddress');
    }
    m.label = mem.label;
    m.labelOffset = mem.offset;
    set(spec.field, A32Gp.kIdPc);
    set(spec.memOffsetField, 0);
    set(A32Field.fU, 0);
    if ((form.flags & A32FormFlags.kMemP) != 0) set(A32Field.fP, 1);
    if ((form.flags & A32FormFlags.kMemW) != 0) set(A32Field.fW, 0);
    return;
  }

  final base = mem.base;
  if (base == null) fail('invalidAddress');
  checkRestrict(spec, base.id, index);
  set(spec.field, base.id);

  // Index register.
  if (hasIndex) {
    final idx = mem.index;
    if (idx == null) fail('invalidAddress');
    switch (spec.memIndexRestrict) {
      case A32Restrict.kNe:
      case A32Restrict.kNotSpPc:
        if (idx.id == A32Gp.kIdPc) fail('invalidPhysId');
        if (spec.memIndexRestrict == A32Restrict.kNotSpPc &&
            idx.id == A32Gp.kIdSp) {
          fail('invalidPhysId');
        }
    }
    set(spec.memIndexField, idx.id);
    if ((spec.flags & A32OpFlags.kMemIndexSigned) != 0) {
      set(A32Field.fU, mem.indexSubtract ? 0 : 1);
    } else if (mem.indexSubtract) {
      fail('invalidAddress');
    }
    if ((spec.flags & A32OpFlags.kMemIndexShift) != 0) {
      if (mem.shift == A32Shift.lsl && mem.shiftAmount == 0) {
        if (spec.shiftKind == A32ShiftKind.kAny) set(A32Field.fsop, 0);
        set(A32Field.fn, 0);
      } else {
        final (sop, n) =
            shiftOf(A32ShiftOp(mem.shift, mem.shiftAmount), spec.shiftKind);
        if (spec.shiftKind == A32ShiftKind.kAny) set(A32Field.fsop, sop);
        setChecked(A32Field.fn, n);
      }
    } else if (mem.shiftAmount != 0 || mem.shift != A32Shift.lsl) {
      fail('invalidAddress');
    }
  } else if (mem.index != null) {
    fail('invalidAddress');
  }

  // Offset.
  if (spec.memFixed != 0) {
    // ASIMD structure load/store with writeback by the transfer size.
    var size = spec.memFixed;
    if ((spec.flags & A32OpFlags.kMemFixedBySize) != 0) {
      if (dt == A32DataType.none) fail('invalidInstruction');
      size *= dt.size;
    }
    final ok = (mem.isPostIndex && mem.index == null && mem.offset == size) ||
        (mem.isPreIndex && mem.index == null && mem.offset == 0);
    if (!ok) fail('invalidAddress');
  } else if (hasOffset) {
    var v = mem.offset;
    if ((spec.flags & A32OpFlags.kMemOffsetSigned) != 0) {
      set(A32Field.fU, v >= 0 ? 1 : 0);
      v = v.abs();
    } else if (v < 0) {
      fail('invalidDisplacement');
    }
    if (v % spec.memOffsetMul != 0) fail('invalidDisplacement');
    v ~/= spec.memOffsetMul;
    if (v >= (1 << _fieldBits(form, spec.memOffsetField))) {
      fail('invalidDisplacement');
    }
    set(spec.memOffsetField, v);
  } else if (!hasIndex && mem.offset != 0) {
    fail('invalidDisplacement');
  }

  // Offset mode.
  if (spec.memFixed == 0) {
    final mode = switch (mem.mode) {
      A32OffsetMode.fixed => A32MemModes.kFixed,
      A32OffsetMode.preIndex => A32MemModes.kPre,
      A32OffsetMode.postIndex => A32MemModes.kPost,
    };
    if ((modes & mode) == 0) fail('invalidAddress');
  }
  if ((form.flags & A32FormFlags.kMemP) != 0) {
    set(A32Field.fP, mem.isPostIndex ? 0 : 1);
  }
  if ((form.flags & A32FormFlags.kMemW) != 0) {
    set(A32Field.fW, mem.isPreIndex ? 1 : 0);
  }
}

/// Computes the immediate function of [form] (the `"imm"` attribute of the
/// database).
void _immFn(
    A32Form form,
    A32DataType dt,
    A32DataType dt2,
    List<Object?> inputs,
    void Function(int, int) set,
    void Function(int, int) setChecked,
    Never Function(String) fail,
    int Function() esize) {
  final a = form.immOp0 >= 0 ? inputs[form.immOp0] : null;
  final b = form.immOp1 >= 0 ? inputs[form.immOp1] : null;

  int intArg(Object? o) {
    final v = _intOf(o);
    if (v == null) fail('invalidImmediate');
    return v;
  }

  switch (form.immFn) {
    case A32ImmFn.kGpListImm:
      set(A32Field.fimmMask, (a as A32RegList).mask);

    case A32ImmFn.kVecSListImm:
    case A32ImmFn.kVecDListImm:
      final list = a as A32VecList;
      final first = list.first.id;
      if (first + list.count > 32) fail('invalidPhysId');
      final d = form.immFn == A32ImmFn.kVecDListImm;
      if (d && list.count > 16) fail('invalidInstruction');
      set(A32Field.fimmVd, first);
      setChecked(A32Field.fimmCount, d ? list.count * 2 : list.count);

    case A32ImmFn.kBfcBfiImm:
    case A32ImmFn.kSbfxUbfxImm:
      final lsb = intArg(a);
      final width = intArg(b);
      if (lsb < 0 || lsb > 31 || width < 1 || width > 32 - lsb) {
        fail('invalidImmediate');
      }
      set(A32Field.flsb, lsb);
      if (form.immFn == A32ImmFn.kBfcBfiImm) {
        set(A32Field.fmsb, lsb + width - 1);
      } else {
        set(A32Field.fwidthM1, width - 1);
      }

    case A32ImmFn.kSsatImm:
      final sat = intArg(a);
      if (sat < 1 || sat > 32) fail('invalidImmediate');
      set(A32Field.fimm, sat - 1);

    case A32ImmFn.kSsat16Imm:
      final sat = intArg(a);
      if (sat < 1 || sat > 16) fail('invalidImmediate');
      set(A32Field.fimm, sat - 1);

    case A32ImmFn.kRor8Imm:
      final n = (a as A32ShiftOp).amount;
      if (n != 0 && n != 8 && n != 16 && n != 24) fail('invalidImmediate');
      set(A32Field.fimm, n ~/ 8);

    case A32ImmFn.kVecVFPImm:
      final v = _doubleOf(a);
      if (v == null) fail('invalidImmediate');
      final enc = encodeVfpImm(v);
      if (enc == null) fail('invalidImmediate');
      set(A32Field.fimm, enc);

    case A32ImmFn.kVecMovImm:
    case A32ImmFn.kVecBicOrrImm:
      final v = intArg(a);
      final enc = form.immFn == A32ImmFn.kVecMovImm
          ? _vecMovImm(esize(), form.immConst != 0, v)
          : _vecBicOrrImm(esize(), form.immConst != 0, v);
      if (enc == null) fail('invalidImmediate');
      final (imm8, cmode, op) = enc;
      set(A32Field.fimm, imm8);
      set(A32Field.fcmode, cmode);
      if (form.immFn == A32ImmFn.kVecMovImm) set(A32Field.fop, op);

    case A32ImmFn.kVecShiftNImm:
      final n = intArg(a);
      final es = esize();
      if (n < 1 || n > es) fail('invalidImmediate');
      setChecked(A32Field.fimm, 2 * es - n);

    case A32ImmFn.kVecShiftPImm:
      final n = intArg(a);
      final es = esize();
      if (n < 0 || n >= es) fail('invalidImmediate');
      setChecked(A32Field.fimm, es + n);

    case A32ImmFn.kVecShiftNarrowImm:
      final n = intArg(a);
      final es = esize();
      if (n < 1 || n > es ~/ 2) fail('invalidImmediate');
      setChecked(A32Field.fimm, es - n);

    case A32ImmFn.kVecFBitsVFP:
      final fbits = intArg(a);
      final size = form.immConst;
      if (fbits < (size == 16 ? 0 : 1) || fbits > size) {
        fail('invalidImmediate');
      }
      setChecked(A32Field.fimm, size - fbits);

    case A32ImmFn.kVecFBitsASIMD:
      final fbits = intArg(a);
      final max = dt.size == 2 || dt2.size == 2 ? 16 : 32;
      if (fbits < 1 || fbits > max) fail('invalidImmediate');
      setChecked(A32Field.fimm, 64 - fbits);

    case A32ImmFn.kVecRot1Imm:
      final rot = intArg(a);
      if (rot != 90 && rot != 270) fail('invalidImmediate');
      set(A32Field.fimm, rot == 90 ? 0 : 1);

    case A32ImmFn.kVecRot2Imm:
      final rot = intArg(a);
      if (rot < 0 || rot > 270 || rot % 90 != 0) fail('invalidImmediate');
      set(A32Field.fimm, rot ~/ 90);

    default:
      fail('invalidState');
  }
}

/// `VMOV`/`VMVN` (immediate): (imm8, cmode, op) of [value] for elements of
/// [esize] bits (`AdvSIMDExpandImm()` inverted), or null. [inv] is VMVN.
(int, int, int)? _vecMovImm(int esize, bool inv, int value) {
  final op = inv ? 1 : 0;
  switch (esize) {
    case 8:
      if (inv || value < 0 || value > 0xFF) return null;
      return (value, 0xE, 0);
    case 16:
      if (value < 0 || value > 0xFFFF) return null;
      if (value & 0xFF00 == 0) return (value, 0x8, op);
      if (value & 0x00FF == 0) return (value >> 8, 0xA, op);
      return null;
    case 32:
      if (value < 0 || value > 0xFFFFFFFF) return null;
      for (var k = 0; k < 4; k++) {
        if (value & ~(0xFF << (k * 8)) == 0) {
          return ((value >> (k * 8)) & 0xFF, k * 2, op);
        }
      }
      if (value & 0xFFFF00FF == 0x000000FF)
        return ((value >> 8) & 0xFF, 0xC, op);
      if (value & 0xFF00FFFF == 0x0000FFFF) {
        return ((value >> 16) & 0xFF, 0xD, op);
      }
      return null;
    case 64:
      if (inv) return null;
      var imm8 = 0;
      for (var k = 0; k < 8; k++) {
        final byte = (value >>> (k * 8)) & 0xFF;
        if (byte == 0xFF) {
          imm8 |= 1 << k;
        } else if (byte != 0) {
          return null;
        }
      }
      return (imm8, 0xE, 1);
  }
  return null;
}

/// `VORR`/`VBIC` (immediate): (imm8, cmode) of [value] for elements of
/// [esize] bits, or null. [inv] encodes `~value` (the `vand`/`vorn`
/// pseudo instructions).
(int, int, int)? _vecBicOrrImm(int esize, bool inv, int value) {
  if (esize != 16 && esize != 32) return null;
  final mask = esize == 16 ? 0xFFFF : 0xFFFFFFFF;
  if (value < 0 || value > mask) return null;
  if (inv) value = ~value & mask;
  if (esize == 16) {
    if (value & 0xFF00 == 0) return (value, 0x9, 0);
    if (value & 0x00FF == 0) return (value >> 8, 0xB, 0);
    return null;
  }
  for (var k = 0; k < 4; k++) {
    if (value & ~(0xFF << (k * 8)) == 0) {
      return ((value >> (k * 8)) & 0xFF, k * 2 + 1, 0);
    }
  }
  return null;
}

/// Splits a composed instruction id ([A32Inst.compose]).
(int, A32DataType, A32DataType, A32Cond) a32SplitInstId(int instId) => (
      A32Inst.realId(instId),
      A32Inst.dt(instId),
      A32Inst.dt2(instId),
      A32Inst.cond(instId),
    );

/// The forms of the instruction [realId].
Iterable<A32Form> a32FormsOf(int realId) sync* {
  if (realId < 0 || realId >= A32InstId.kCount) return;
  final start = kA32FormStart[realId];
  final count = kA32FormCount[realId];
  for (var i = 0; i < count; i++) {
    yield kA32Forms[start + i];
  }
}

/// Matches the instruction [instId] (composed with its data types and
/// condition code) with [ops] to its first matching form; throws
/// [A32EmitError] with the most specific error otherwise.
A32Match a32Match(int instId, List<Object> ops) {
  final (id, dt, dt2, cond) = a32SplitInstId(instId);
  if (id >= A32InstId.kCount) {
    throw A32EmitError('invalidInstruction', 'id $id');
  }
  String error = 'invalidInstruction';
  var best = -1;
  for (final form in a32FormsOf(id)) {
    try {
      return _match(form, dt, dt2, cond, ops);
    } on _NoMatch catch (e) {
      // The form that matched the most operands gives the error; on a tie
      // a specific error (an immediate, a register) wins over a mismatch.
      if (e.progress > best ||
          (e.progress == best && error == 'invalidInstruction')) {
        best = e.progress;
        error = e.error;
      }
    }
  }
  throw A32EmitError(error, _describe(id, dt, dt2, cond, ops));
}

String _describe(
    int id, A32DataType dt, A32DataType dt2, A32Cond cond, List<Object> ops) {
  final sb = StringBuffer(id < A32InstId.kCount ? kA32InstNames[id] : '?');
  if (cond != A32Cond.al) sb.write(cond.name);
  if (dt != A32DataType.none) sb.write('.${dt.text}');
  if (dt2 != A32DataType.none) sb.write('.${dt2.text}');
  if (ops.isNotEmpty) sb.write(' ${ops.join(', ')}');
  return sb.toString();
}

/// The [OffsetFormat] of the PC-relative operand of [form].
OffsetFormat a32RelOffsetFormat(A32Form form) {
  final f = OffsetFormat();
  switch (form.relFormat) {
    case A32RelFormat.kBranch24:
      f.resetToImmValue(OffsetType.kSignedOffset, 4, 0, 24, 2);
    case A32RelFormat.kBlx:
      f.resetToImmValue(OffsetType.kAArch32_1To24At0_0At24, 4, 0, 25, 1);
    case A32RelFormat.kAdr:
      f.resetToImmValue(OffsetType.kAArch32_ADR, 4, 0, 32, 0);
    case A32RelFormat.kU23Off12:
      f.resetToImmValue(OffsetType.kAArch32_U23_SignedOffset, 4, 0, 12, 0);
    case A32RelFormat.kU23Off8Split:
      f.resetToImmValue(OffsetType.kAArch32_U23_0To3At0_4To7At8, 4, 0, 8, 0);
    case A32RelFormat.kU23Off8:
      f.resetToImmValue(OffsetType.kAArch32_U23_SignedOffset, 4, 0, 8,
          form.relScale == 4 ? 2 : (form.relScale == 2 ? 1 : 0));
    default:
      throw StateError('form without PC-relative operand');
  }
  return f;
}

/// Encodes the instruction [instId] with [ops] to a single opcode without
/// a code holder (PC-relative operands must be raw integer displacements).
int a32EncodeOne(int instId, List<Object> ops) {
  final m = a32Match(instId, ops);
  var opcode = m.opcode;
  if (m.label != null) {
    throw A32EmitError('invalidLabel', 'a32EncodeOne with a label');
  }
  if (m.rawRel != null) {
    final mask =
        CodeWriterUtils.encodeOffset32(m.rawRel!, a32RelOffsetFormat(m.form));
    if (mask == null) {
      throw A32EmitError('invalidDisplacement', '${m.form.signature}');
    }
    opcode |= mask;
  }
  return opcode;
}

/// The A32 encoder of an assembler: writes the instructions to [section]
/// of [code].
final class A32Encoder {
  final CodeHolder code;
  Section section;

  /// The form of the last emitted instruction.
  A32Form? lastForm;

  A32Encoder(this.code, this.section);

  /// Encodes and writes [instId] with [ops]; throws [A32EmitError].
  void emit(int instId, List<Object> ops) {
    final m = a32Match(instId, ops);
    lastForm = m.form;
    final buf = section.buffer;
    final at = buf.length;
    final opcode = m.opcode;

    if (!m.hasRel) {
      buf.emit32(opcode);
      return;
    }

    final format = a32RelOffsetFormat(m.form);
    if (m.rawRel != null) {
      final mask = CodeWriterUtils.encodeOffset32(m.rawRel!, format);
      if (mask == null) {
        throw A32EmitError('invalidDisplacement', m.form.signature);
      }
      buf.emit32(opcode | mask);
      return;
    }

    final label = m.label!;
    if (!label.isValid || label.id >= code.labelCount) {
      throw A32EmitError('invalidLabel', m.form.signature);
    }
    buf.emit32(opcode);
    // The PC of an A32 instruction reads as its address + 8.
    final rel = m.labelOffset - 8;
    if (code.isLabelBoundTo(label, section.id)) {
      final disp = code.getLabelOffset(label)! - at + rel;
      if (!CodeWriterUtils.writeOffset(buf, at, disp, format)) {
        buf.truncate(at);
        throw A32EmitError('invalidDisplacement', m.form.signature);
      }
    } else {
      code.newFixup(label, section.id, at, rel, format);
    }
  }
}

/// Little-endian bytes of [opcode].
Uint8List a32OpcodeBytes(int opcode) =>
    Uint8List(4)..buffer.asByteData().setUint32(0, opcode, Endian.little);
