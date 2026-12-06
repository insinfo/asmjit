/// RISC-V formatter.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. This
/// has the role of upstream `a64::FormatterInternal`
/// (asmjit/arm/a64formatter.cpp) and prints instructions in the syntax of
/// LLVM's RISC-V disassembler without aliases (`llvm-mc -M no-aliases`):
/// ABI register names, `offset(base)` and `(base)` memory operands, CSR
/// names, `iorw` fence sets and the rounding mode of every F/D instruction
/// that has one (`dyn` included), except `rne` of the exact conversions
/// (`fcvt.d.w`...). Aliases (`mv`, `j`...) and the sequences expanded by
/// the assembler (`li`, `call`...) are printed as written.
library;

import '../core/arch.dart';
import '../core/compiler.dart';
import '../core/error.dart';
import '../core/formatter.dart';
import '../core/globals.dart';
import '../core/reg_type.dart';
import 'rv_emit.dart';
import 'rv_inst_db.g.dart';
import 'rv_instdb.dart';
import 'rv_operand.dart';

/// The RISC-V formatter (`rv::FormatterInternal`).
abstract final class RVFormatter {
  /// Appends the register of [group] [id] (`format_register()`): its ABI
  /// name, or for a virtual register its name in the compiler [emitter]
  /// (`%<n>` without one).
  static void formatRegister(StringBuffer sb, int formatFlags, Object? emitter,
      RegGroup group, int id) {
    if (id >= Globals.kMinVirtId) {
      final virtReg = emitter is BaseCompiler ? emitter.virtRegById(id) : null;
      if (virtReg != null) {
        Formatter.formatVirtRegName(sb, virtReg);
      } else {
        sb.write('%${id - Globals.kMinVirtId}');
      }
      return;
    }
    final names = group == RegGroup.vec ? kRVFpNames : kRVGpNames;
    if (id >= 0 && id < names.length) {
      sb.write(names[id]);
    } else {
      sb.write('<Reg-${group.name}-$id>');
    }
  }

  /// Appends the register of [regType] [id] (`format_register()` of the
  /// register types the RISC-V operands use: `gp64` and `vec64`).
  static void formatRegisterType(StringBuffer sb, int formatFlags,
          Object? emitter, RegType regType, int id) =>
      formatRegister(sb, formatFlags, emitter,
          regType == RegType.vec64 ? RegGroup.vec : RegGroup.gp, id);

  /// Appends the operand [op] (`format_operand()`) without the context of
  /// an instruction: a register, a memory operand, an immediate, a label or
  /// a rounding mode.
  static void formatAnyOperand(
      StringBuffer sb, int formatFlags, Object? emitter, Object op) {
    switch (op) {
      case BaseReg():
        formatRegisterType(sb, formatFlags, emitter, op.type, op.id);
      case RVMem():
        sb.write(op.offset);
        sb.write('(');
        formatRegister(sb, formatFlags, emitter, RegGroup.gp, op.base.id);
        sb.write(')');
      case RVRoundingMode():
        sb.write(op.name);
      default:
        if (rvIsLabel(op)) {
          Formatter.formatLabel(sb, formatFlags, emitter, rvLabel(op).id);
        } else if (rvIsImm(op)) {
          sb.write(rvImmValue(op));
        } else {
          sb.write(op);
        }
    }
  }

  /// Appends a formatted instruction (`format_instruction()`): [instId] is
  /// an [RVInstId] and [operands] its operands as given to `emit()`.
  static void formatInstruction(StringBuffer sb, int formatFlags,
      Object? emitter, Arch arch, int instId, List<Object> operands) {
    if (instId < 0 || instId >= kRVInstDb.length) {
      throw AsmJitException(AsmJitError.invalidInstruction,
          'format_instruction: invalid instruction id $instId');
    }
    final info = kRVInstDb[instId];
    final formIndex = rvSelectForm(info, operands);
    if (formIndex < 0) {
      // Not encodable (or `la rd, offset(base)` of the compiler): print what
      // was given.
      sb.write(info.name);
      for (var i = 0; i < operands.length; i++) {
        sb.write(i == 0 ? ' ' : ', ');
        formatAnyOperand(sb, formatFlags, emitter, operands[i]);
      }
      return;
    }
    final ops = rvCanonicalOps(info, formIndex, operands);
    final form = info.forms[0];

    sb.write(info.name);
    var first = true;
    for (var i = 0; i < form.ops.length; i++) {
      final spec = form.ops[i];
      final Object? op = i < ops.length ? ops[i] : null;
      if (spec.kind == RVOpKind.kRm) {
        final value = op is RVRoundingMode ? op.value : spec.defaultValue;
        if (spec.hasFlag(RVOpFlags.kLegacyRm) && value == 0) continue;
        sb.write(first ? ' ' : ', ');
        sb.write(RVRoundingMode.fromValue(value)?.name ?? '$value');
        first = false;
        continue;
      }
      if (op == null) continue;
      sb.write(first ? ' ' : ', ');
      first = false;
      formatOperand(sb, formatFlags, emitter, spec, op);
    }
  }

  /// Appends the operand [op] of [spec].
  static void formatOperand(StringBuffer sb, int formatFlags, Object? emitter,
      RVOpSpec spec, Object op) {
    switch (spec.kind) {
      case RVOpKind.kGp:
      case RVOpKind.kFp:
      case RVOpKind.kSp:
        final reg = op as BaseReg;
        formatRegister(sb, formatFlags, emitter, reg.group, reg.id);
      case RVOpKind.kMem:
        final mem = op as RVMem;
        if (spec.hasImm || mem.offset != 0) sb.write(mem.offset);
        sb.write('(');
        formatRegister(sb, formatFlags, emitter, RegGroup.gp, mem.base.id);
        sb.write(')');
      case RVOpKind.kRel:
        if (rvIsLabel(op)) {
          Formatter.formatLabel(sb, formatFlags, emitter, rvLabel(op).id);
        } else {
          sb.write(rvImmValue(op));
        }
      case RVOpKind.kCsr:
        final v = rvImmValue(op);
        sb.write(kRVCsrNames[v] ?? '$v');
      case RVOpKind.kFence:
        final v = rvImmValue(op);
        if (v == 0) {
          sb.write('0');
        } else {
          if (v & RVFence.kI != 0) sb.write('i');
          if (v & RVFence.kO != 0) sb.write('o');
          if (v & RVFence.kR != 0) sb.write('r');
          if (v & RVFence.kW != 0) sb.write('w');
        }
      default:
        sb.write(rvIsImm(op) ? rvImmValue(op) : op);
    }
  }
}
