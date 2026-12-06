/// AArch32 (A32) register allocation pass and its CFG builder.
///
/// **No upstream counterpart** (upstream has no AArch32 backend).
/// [A32RAPass] and [A32RACFGBuilder] mirror upstream's `a64::ARMRAPass` and
/// `a64::RACFGBuilder` (arm/a64rapass.cpp, ported in arm/a64_rapass.dart):
/// the architecture hooks of the faithful register allocator of the core
/// (core/ra*.dart). The A32 specifics:
///
/// - Physical registers: the GP group has r0-r12 and LR (SP and PC are not
///   allocable, FP (r11) neither when the frame pointer is preserved); LR
///   is a callee-saved register as x30 on AArch64 (a function that uses it
///   saves it and returns with `pop {..., pc}`).
/// - The vector group are the D registers `d0`-`d15` (physical id k is
///   `dk`). A virtual `float` register (`RegType.vec32`) allocated to k is
///   `s(2k)`, the low half of `dk`, so the S and D registers the allocator
///   assigns never overlap (`d16`-`d31` are not used, which keeps the code
///   valid on VFPv3-D16 CPUs). 128-bit (Q) virtual registers are not
///   supported (a Q register is two D registers).
/// - The ids of the VFP registers in a `FuncDetail` are architectural (S,
///   D and Q numbers, see a32_func.dart): the allocator converts them
///   (`s(2k)` and `s(2k+1)` are in `dk`). A call argument passed in an odd
///   S register (`f(float, float)` passes the second one in `s1`, and
///   back-filling can pass a `float` in `s1`, `s3`...) cannot be the low
///   half of a D register, so [A32RACFGBuilder.onBeforeInvoke] packs the
///   two `float` arguments of such a D register into a new virtual D
///   register through two GP registers (`vmov r, s` twice, then `vmov d, r,
///   r`), which is passed in that D register.
/// - Control flow: `b` is a jump (a branch with a condition), `bl`/`blx` a
///   call, `bx lr` and `pop`/`ldm` with PC in the list a return, `bx`
///   another register or `ldr pc, ...` an indirect jump.
/// - Instructions that read the flags or execute conditionally are
///   handled by the read/write information (a32_inst_api.dart): a register
///   conditionally written is also read.
/// - Immediates passed to functions are materialized by `mov`/`mvn` of an
///   ARM modified immediate or `movw`/`movt` ([a32EmitMovImm32]).
library;

import '../core/arch.dart';
import '../core/compiler.dart';
import '../core/emit_helper.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/globals.dart';
import '../core/inst_api.dart';
import '../core/labels.dart';
import '../core/racfgbuilder.dart';
import '../core/rapass.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/type.dart';
import 'a32.dart';
import 'a32_emit.dart' show encodeAArch32Imm;
import 'a32_emit_helper.dart';
import 'a32_emitter.dart';
import 'a32_inst_api.dart';
import 'a32_inst_db.g.dart';

/// `ra_use_out_flags_from_rw_flags()`.
int _raUseOutFlagsFromRWFlags(int rwFlags) {
  const map = [
    RATiedFlags.kNone,
    RATiedFlags.kRead | RATiedFlags.kUse, // kRead
    RATiedFlags.kWrite | RATiedFlags.kOut, // kWrite
    RATiedFlags.kRW | RATiedFlags.kUse, // kRW
  ];
  return map[rwFlags & OpRWFlags.kRW];
}

int _ctz(int v) => (v & -v).bitLength - 1;

/// `ra_reg_rw_flags()`.
int _raRegRWFlags(int flags) => _raUseOutFlagsFromRWFlags(flags);

/// `ra_mem_base_rw_flags()`.
int _raMemBaseRWFlags(int flags) => _raUseOutFlagsFromRWFlags(
    (flags >> _ctz(OpRWFlags.kMemBaseRW)) & OpRWFlags.kRW);

/// The rewrite index of the register (memory base, shift register) of
/// operand [opIndex].
int _rewriteIndexOfBase(int opIndex) => 2 + opIndex * 4 + 1;

/// The rewrite index of the memory index of operand [opIndex].
int _rewriteIndexOfIndex(int opIndex) => 2 + opIndex * 4 + 2;

/// The A32 register of the physical register [physId] of the allocator
/// with the type of [reg]: `s(2k)` for a `float` register (see the library
/// documentation).
BaseReg _physRegOf(BaseReg reg, int physId) => switch (reg) {
      A32Vec() when reg.isS => A32Vec.s(physId * 2),
      A32Vec() => A32Vec(physId, reg.sizeBits, reg.elementIndex),
      _ => A32Gp(physId),
    };

/// `InstNode::_rewrite_id_at_index()` for A32 operands.
void _rewriteIdAtIndex(InstNode inst, int index, int id) {
  final opIndex = (index - 2) >> 2;
  final word = (index - 2) & 3;
  final op = inst.operands[opIndex];
  if (op is BaseReg) {
    inst.operands[opIndex] = _physRegOf(op, id);
  } else if (op is A32Mem) {
    inst.operands[opIndex] = A32Mem.raw(
      base: word == 1 ? A32Gp(id) : op.base,
      label: op.label,
      offset: op.offset,
      index: word == 2 ? A32Gp(id) : op.index,
      indexSubtract: op.indexSubtract,
      shift: op.shift,
      shiftAmount: op.shiftAmount,
      mode: op.mode,
      size: op.size,
      regHome: op.regHome,
    );
  } else if (op is A32ShiftOp && op.isReg) {
    inst.operands[opIndex] = A32ShiftOp.reg(op.shift, A32Gp(id));
  } else {
    throw AsmJitException(AsmJitError.invalidState, 'rewrite of $op');
  }
}

/// The physical register of the allocator of the function value [v] (a
/// `FuncDetail` register in the architectural numbering), or [kRegIdBad]
/// for an odd S register (the high half of a D register).
int _physIdOfValue(FuncValue v) => switch (v.fullRegType) {
      RegType.vec32 => v.regId.isOdd ? kRegIdBad : v.regId >> 1,
      _ => v.regId,
    };

/// `get_control_flow_type()` for A32 (see the library documentation).
int _getControlFlowType(int instId, List<Operand> operands) {
  final realId = A32Inst.realId(instId);
  final conditional = A32Inst.cond(instId) != A32Cond.al;
  switch (realId) {
    case A32InstId.kB:
      return conditional ? InstControlFlow.kBranch : InstControlFlow.kJump;
    case A32InstId.kBl:
    case A32InstId.kBlx:
      return InstControlFlow.kCall;
    case A32InstId.kBx:
      if (conditional) return InstControlFlow.kBranch;
      final target = operands.isEmpty ? null : operands[0];
      return target is A32Gp && target.isLr
          ? InstControlFlow.kReturn
          : InstControlFlow.kJump;
    case A32InstId.kPop:
    case A32InstId.kLdmia:
    case A32InstId.kLdmib:
    case A32InstId.kLdmda:
    case A32InstId.kLdmdb:
      final list = operands.isEmpty ? null : operands.last;
      if (list is A32RegList && (list.mask & (1 << A32Gp.kIdPc)) != 0) {
        return conditional ? InstControlFlow.kBranch : InstControlFlow.kReturn;
      }
      return InstControlFlow.kRegular;
    case A32InstId.kLdr:
    case A32InstId.kMov:
      final dst = operands.isEmpty ? null : operands[0];
      if (dst is A32Gp && dst.isPc) {
        return conditional ? InstControlFlow.kBranch : InstControlFlow.kJump;
      }
      return InstControlFlow.kRegular;
    default:
      return InstControlFlow.kRegular;
  }
}

/// Emits the shortest sequence loading the 32-bit [value] into [rd] with
/// [emit]: `mov` or `mvn` of an ARM modified immediate, otherwise `movw`
/// (and `movt` when the upper half is not zero), as
/// `A32Assembler.movImm32()`.
void a32EmitMovImm32(
    void Function(int instId, List<Object> ops) emit, A32Gp rd, int value) {
  final v = value & 0xFFFFFFFF;
  if (encodeAArch32Imm(v) != null) {
    emit(A32InstId.kMov, [rd, v]);
  } else if (encodeAArch32Imm(~v & 0xFFFFFFFF) != null) {
    emit(A32InstId.kMvn, [rd, ~v & 0xFFFFFFFF]);
  } else {
    emit(A32InstId.kMovw, [rd, v & 0xFFFF]);
    if ((v >> 16) != 0) emit(A32InstId.kMovt, [rd, v >> 16]);
  }
}

// a32::RACFGBuilder
// =================

/// `a32::RACFGBuilder` (the hooks of `a64::RACFGBuilder`).
class A32RACFGBuilder extends RACFGBuilderT {
  A32RACFGBuilder(A32RAPass super.pass);

  RAWorkReg _workRegOf(int virtId) =>
      pass.virtIndexAsWorkReg(virtId - Globals.kMinVirtId);

  bool _isVirtId(int id) => id >= Globals.kMinVirtId;

  void _emit(int instId, List<Object> ops) =>
      cc.inst(instId, [for (final o in ops) cc.operandOf(o)]);

  /// The RW information of the instruction being processed (reused).
  final InstRWInfo _rwInfo = InstRWInfo();

  /// Adds the virtual register [reg] of operand [opIndex] with the RW
  /// flags [rwFlags] ([OpRWFlags]) to [ib].
  AsmJitError _addReg(RAInstBuilder ib, BaseReg reg, int opIndex, int rwFlags,
      OpRWInfo opRwInfo) {
    if (reg is A32Vec && reg.isQ) return AsmJitError.invalidRegType;
    final workReg = _workRegOf(reg.id);
    var flags = _raRegRWFlags(rwFlags);

    // Use RW instead of Write in case that not the whole register is
    // overwritten. This is important for liveness as we cannot kill a
    // register that will be used.
    if ((flags & RATiedFlags.kRW) == RATiedFlags.kWrite) {
      if (workReg.regByteMask &
              ~(opRwInfo.writeByteMask | opRwInfo.extendByteMask) !=
          0) {
        flags = (flags & ~RATiedFlags.kOut) |
            (RATiedFlags.kRead | RATiedFlags.kUse);
      }
    }

    final allocable = pass.availableRegs[workReg.group];
    var useRewriteMask = 0;
    var outRewriteMask = 0;
    if ((flags & RATiedFlags.kUse) != 0) {
      useRewriteMask = 1 << _rewriteIndexOfBase(opIndex);
    } else {
      outRewriteMask = 1 << _rewriteIndexOfBase(opIndex);
    }

    return ib.add(workReg, flags, allocable, kRegIdBad, useRewriteMask,
        allocable, kRegIdBad, outRewriteMask, opRwInfo.rmSize);
  }

  @override
  int onInstruction(InstNode inst, RAInstBuilder ib) {
    final rwInfo = _rwInfo..reset();
    var controlType = InstControlFlow.kRegular;

    final instId = inst.instId;
    final operands = inst.operands;
    if ((instId & kInstIdAbstract) == 0 &&
        a32QueryRWInfo(instId, operands, rwInfo) == AsmJitError.ok) {
      ib.addInstRWFlags(rwInfo.instFlags);

      for (var i = 0; i < operands.length; i++) {
        final op = operands[i];
        final opRwInfo = rwInfo.operand(i);

        if (op is BaseReg) {
          // Register Operand
          // ----------------
          if (_isVirtId(op.id)) {
            BaseRAPass.propagate(
                _addReg(ib, op, i, opRwInfo.opFlags, opRwInfo));
          }
        } else if (op is A32ShiftOp && op.isReg) {
          // Shift by Register
          // -----------------
          if (_isVirtId(op.reg!.id)) {
            BaseRAPass.propagate(
                _addReg(ib, op.reg!, i, OpRWFlags.kRead, opRwInfo));
          }
        } else if (op is A32Mem) {
          // Memory Operand
          // --------------
          final mem = op;

          if (mem.regHome) {
            final workReg = _workRegOf(mem.base!.id);
            pass.getOrCreateStackSlot(workReg);
          } else if (mem.base != null && _isVirtId(mem.base!.id)) {
            final workReg = _workRegOf(mem.base!.id);

            final flags = _raMemBaseRWFlags(opRwInfo.opFlags);
            final allocable = pass.availableRegs[workReg.group];

            // Base registers have never fixed id on ARM.
            var useRewriteMask = 0;
            var outRewriteMask = 0;
            if ((flags & RATiedFlags.kUse) != 0) {
              useRewriteMask = 1 << _rewriteIndexOfBase(i);
            } else {
              outRewriteMask = 1 << _rewriteIndexOfBase(i);
            }

            BaseRAPass.propagate(ib.add(workReg, flags, allocable, kRegIdBad,
                useRewriteMask, allocable, kRegIdBad, outRewriteMask));
          }

          if (mem.index != null && _isVirtId(mem.index!.id)) {
            final workReg = _workRegOf(mem.index!.id);
            final allocable = pass.availableRegs[workReg.group];

            // Index registers have never fixed id on ARM.
            BaseRAPass.propagate(ib.add(
                workReg,
                RATiedFlags.kUse | RATiedFlags.kRead,
                allocable,
                kRegIdBad,
                1 << _rewriteIndexOfIndex(i),
                allocable,
                kRegIdBad,
                0));
          }
        }
      }

      controlType = _getControlFlowType(instId, operands);
    }

    return controlType;
  }

  @override
  AsmJitError onBeforeInvoke(InvokeNode invokeNode) {
    final fd = invokeNode.detail;
    final argCount = invokeNode.argCount;

    cc.setCursor(invokeNode.prev);

    // The `float` arguments passed in an odd S register: the two `float`
    // arguments of the D register are packed into a new D register.
    final packs = <int, List<(int, int)?>>{};
    for (var argIndex = 0; argIndex < argCount; argIndex++) {
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final arg = fd.args[argIndex][valueIndex];
        if (!arg.isInitialized) break;
        if (!arg.isReg || arg.fullRegType != RegType.vec32) continue;
        packs.putIfAbsent(arg.regId >> 1, () => [null, null])[arg.regId & 1] =
            (argIndex, valueIndex);
      }
    }
    for (final halves in packs.values) {
      final hi = halves[1];
      if (hi == null) continue;
      final lo = halves[0];

      A32Gp? gpOf((int, int)? half) {
        if (half == null) return null;
        final op = invokeNode.arg(half.$1, half.$2);
        if (op is! A32Vec || !op.isS || !_isVirtId(op.id)) return null;
        final vr = cc.newVirtReg(TypeId.uint32,
            OperandSignature.fromRegTypeAndGroup(RegType.gp32, RegGroup.gp));
        final gp = A32Gp(vr.id);
        _emit(A32InstId.kVmov, [gp, op]);
        return gp;
      }

      final hiGp = gpOf(hi);
      if (hiGp == null) return AsmJitError.invalidAssignment;
      final loGp = gpOf(lo) ?? hiGp;

      final vr = cc.newVirtReg(TypeId.float64,
          OperandSignature.fromRegTypeAndGroup(RegType.vec64, RegGroup.vec));
      vr.setWeight(BaseRAPass.kCallArgWeight);
      final packed = A32Vec.d(vr.id);
      _emit(A32InstId.kVmov, [packed, loGp, hiGp]);

      // The packed register is passed in place of the low half (an S value
      // in `s(2k)` is in the D register k); the high half is no longer an
      // operand.
      final carrier = lo ?? hi;
      invokeNode.setArgValue(carrier.$1, carrier.$2, packed);
      if (lo != null) {
        invokeNode.setArgValue(hi.$1, hi.$2, const NoneOperand());
      }
    }

    for (var argIndex = 0; argIndex < argCount; argIndex++) {
      final argPack = fd.args[argIndex];
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        if (!argPack[valueIndex].isInitialized) break;

        final arg = argPack[valueIndex];
        final op = invokeNode.arg(argIndex, valueIndex);

        if (op.isNone) continue;

        if (op is BaseReg) {
          final reg = op;
          final workReg = _workRegOf(reg.id);

          if (arg.isReg) {
            final regGroup = workReg.group;
            final argGroup = RegUtils.groupOf(arg.fullRegType);

            if (regGroup != argGroup) {
              // TODO: [ARM] Conversion is not supported.
              return AsmJitError.invalidAssignment;
            }
          } else {
            final err = _moveRegToStackArg(invokeNode, arg, reg);
            if (err != AsmJitError.ok) return err;
          }
        } else if (op is Imm) {
          if (arg.isReg) {
            final reg = _moveImmToRegArg(invokeNode, arg, op);
            invokeNode.setArgValue(argIndex, valueIndex, reg);
          } else {
            final err = _moveImmToStackArg(invokeNode, arg, op);
            if (err != AsmJitError.ok) return err;
          }
        }
      }
    }

    cc.setCursor(invokeNode);

    if (fd.hasRet()) {
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final ret = fd.ret(valueIndex);
        if (!ret.isInitialized) break;

        final op = invokeNode.ret(valueIndex);
        if (op is BaseReg) {
          final workReg = _workRegOf(op.id);

          if (ret.isReg) {
            final regGroup = workReg.group;
            final retGroup = RegUtils.groupOf(ret.fullRegType);

            if (regGroup != retGroup) {
              // TODO: [ARM] Conversion is not supported.
              return AsmJitError.invalidAssignment;
            }
          }
        }
      }
    }

    // This block has function call(s).
    curBlock!.addFlags(RABlockFlags.kHasFuncCalls);
    pass.func!.frame.addAttributes(FuncAttributes.kHasFuncCalls);
    pass.func!.frame.updateCallStackSize(fd.argStackSize);

    return AsmJitError.ok;
  }

  @override
  AsmJitError onInvoke(InvokeNode invokeNode, RAInstBuilder ib) {
    final argCount = invokeNode.argCount;
    final fd = invokeNode.detail;

    for (var argIndex = 0; argIndex < argCount; argIndex++) {
      final argPack = fd.args[argIndex];
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        if (!argPack[valueIndex].isInitialized) continue;

        final arg = argPack[valueIndex];
        final op = invokeNode.arg(argIndex, valueIndex);

        if (op.isNone) continue;

        if (op is BaseReg) {
          final workReg = _workRegOf(op.id);

          if (arg.isIndirect) {
            final regGroup = workReg.group;
            if (regGroup != RegGroup.gp) return AsmJitError.invalidState;
            final err = ib.addCallArg(workReg, arg.regId);
            if (err != AsmJitError.ok) return err;
          } else if (arg.isReg) {
            final regGroup = workReg.group;
            final argGroup = RegUtils.groupOf(arg.fullRegType);

            if (regGroup == argGroup) {
              // A D register packing the `float` arguments of `s(2k)` and
              // `s(2k+1)` (see [onBeforeInvoke]) is passed in `dk`.
              final physId = op is A32Vec && op.isD
                  ? (arg.fullRegType == RegType.vec32
                      ? arg.regId >> 1
                      : arg.regId)
                  : _physIdOfValue(arg);
              if (physId == kRegIdBad) return AsmJitError.invalidAssignment;
              final err = ib.addCallArg(workReg, physId);
              if (err != AsmJitError.ok) return err;
            }
          }
        }
      }
    }

    for (var retIndex = 0; retIndex < Globals.kMaxValuePack; retIndex++) {
      final ret = fd.ret(retIndex);
      if (!ret.isInitialized) break;

      final op = invokeNode.ret(retIndex);
      if (op is BaseReg) {
        final workReg = _workRegOf(op.id);

        if (ret.isReg) {
          final regGroup = workReg.group;
          final retGroup = RegUtils.groupOf(ret.fullRegType);

          if (regGroup == retGroup) {
            final err = ib.addCallRet(workReg, _physIdOfValue(ret));
            if (err != AsmJitError.ok) return err;
          }
        } else {
          return AsmJitError.invalidAssignment;
        }
      }
    }

    // Setup clobbered registers.
    for (final group in raVirtGroups) {
      final count = pass.physRegCount.get(group);
      final all = count >= 32 ? 0xFFFFFFFF : (1 << count) - 1;
      ib.clobbered[group] = all & ~fd.preservedRegs(group) & 0xFFFFFFFF;
    }

    // LR is preserved by the callee for its caller (saved by the prolog of
    // a function that uses it), but `bl`/`blx` write the return address to
    // it: a value cannot live in LR across a call. (Upstream's AArch64
    // allocator, whose cdecl preserved registers include x30, clobbers only
    // the registers that are not preserved.)
    ib.clobbered[RegGroup.gp] |= 1 << A32Gp.kIdLr;

    return AsmJitError.ok;
  }

  /// `move_imm_to_reg_arg()`. Upstream's AArch64 version asserts that
  /// [arg] is a register, but `move_imm_to_stack_arg()` calls it with a
  /// stack argument too; here both are accepted.
  A32Gp _moveImmToRegArg(InvokeNode invokeNode, FuncValue arg, Imm imm) {
    var value = imm.value;
    switch (arg.typeId) {
      case TypeId.int8:
        value = value.toSigned(8);
      case TypeId.uint8:
        value = value & 0xFF;
      case TypeId.int16:
        value = value.toSigned(16);
      case TypeId.uint16:
        value = value & 0xFFFF;
      case TypeId.int32:
      case TypeId.uint32:
        value = value & 0xFFFFFFFF;
      default:
        BaseRAPass.propagate(AsmJitError.invalidAssignment);
        throw StateError('unreachable');
    }

    final vr = cc.newVirtReg(TypeId.uint32,
        OperandSignature.fromRegTypeAndGroup(RegType.gp32, RegGroup.gp));
    vr.setWeight(BaseRAPass.kCallArgWeight);
    final out = A32Gp(vr.id);
    a32EmitMovImm32(_emit, out, value);
    return out;
  }

  /// `move_imm_to_stack_arg()`.
  AsmJitError _moveImmToStackArg(
      InvokeNode invokeNode, FuncValue arg, Imm imm) {
    final reg = _moveImmToRegArg(invokeNode, arg, imm);
    return _moveRegToStackArg(invokeNode, arg, reg);
  }

  /// `move_reg_to_stack_arg()`.
  AsmJitError _moveRegToStackArg(
      InvokeNode invokeNode, FuncValue arg, BaseReg reg) {
    final stackPtr = A32Mem(const A32Gp(A32Gp.kIdSp), arg.stackOffset);

    if (reg is A32Gp) {
      _emit(A32InstId.kStr, [reg, stackPtr]);
      return AsmJitError.ok;
    }

    if (reg is A32Vec && !reg.isQ) {
      _emit(a32VldrVstrId(A32InstId.kVstr, reg.sizeBits), [reg, stackPtr]);
      return AsmJitError.ok;
    }

    return AsmJitError.invalidState;
  }

  @override
  AsmJitError onBeforeRet(FuncRetNode funcRet) => AsmJitError.ok;

  @override
  AsmJitError onRet(FuncRetNode funcRet, RAInstBuilder ib) {
    final funcDetail = pass.func!.detail;
    final operands = funcRet.operands;

    for (var i = 0; i < operands.length; i++) {
      final op = operands[i];
      if (op.isNone) continue;

      final ret = funcDetail.ret(i);
      if (!ret.isReg) return AsmJitError.invalidAssignment;

      if (op is BaseReg) {
        // Register return value.
        final reg = op;
        if (_isVirtId(reg.id)) {
          final workReg = _workRegOf(reg.id);

          final group = workReg.group;
          final allocable = pass.availableRegs[group];
          final err = ib.add(workReg, RATiedFlags.kUse | RATiedFlags.kRead,
              allocable, _physIdOfValue(ret), 0, 0, kRegIdBad, 0);
          if (err != AsmJitError.ok) return err;
        }
      } else {
        return AsmJitError.invalidAssignment;
      }
    }

    return AsmJitError.ok;
  }
}

// a32::ARMRAPass
// ==============

/// `a32::ARMRAPass` (the hooks of `a64::ARMRAPass`).
class A32RAPass extends BaseRAPass {
  late final A32EmitHelper emitHelperA32;

  A32RAPass(super.compiler) {
    emitHelperA32 = A32EmitHelper(
        A32EmitterTarget(compiler as A32EmitterExplicit, compiler.environment));
  }

  @override
  BaseEmitHelper get emitHelper => emitHelperA32;

  @override
  void onInit() {
    final arch = cc.arch;

    emitHelperA32
        .reset(A32EmitterTarget(cc as A32EmitterExplicit, cc.environment));
    archTraits = ArchTraits.forArch(arch);
    physRegCount.set(RegGroup.gp, 16);
    physRegCount.set(RegGroup.vec, 16);
    physRegCount.set(RegGroup.mask, 0);
    physRegCount.set(RegGroup.x86Mm, 0);
    buildPhysIndex();

    availableRegs[RegGroup.gp] = 0xFFFF;
    availableRegs[RegGroup.vec] = 0xFFFF;
    availableRegs[RegGroup.mask] = 0;
    availableRegs[RegGroup.x86Mm] = 0;

    // Fixed registers of the GP operands of indirect jumps.
    scratchRegIndexes[0] = _kIdIp;
    scratchRegIndexes[1] = 3;

    final frame = func!.frame;

    // The architecture specific setup makes implicitly all registers
    // available. So make unavailable all registers that are special and
    // cannot be used in general.
    if (frame.hasPreservedFP) makeUnavailable(RegGroup.gp, _kIdFp);
    makeUnavailable(RegGroup.gp, A32Gp.kIdSp);
    makeUnavailable(RegGroup.gp, A32Gp.kIdPc);
    makeUnavailableMasks([
      for (final group in raVirtGroups) frame.unavailableRegs(group),
    ]);

    this.sp = const A32Gp(A32Gp.kIdSp);
    this.fp = const A32Gp(_kIdFp);
  }

  @override
  void onDone() {}

  @override
  AsmJitError buildCfgNodes() => A32RACFGBuilder(this).run();

  @override
  AsmJitError rewrite() {
    final virtCount = cc.virtRegs.length;

    return rewriteIterate((first, stop, block) {
      var node = first;
      while (!identical(node, stop)) {
        final next = node!.next;
        if (node.isInst) {
          final inst = node as InstNode;
          final raInst = node.passData as RAInst?;
          final operands = inst.operands;

          // Rewrite virtual registers into physical registers.
          if (raInst != null) {
            // This data is allocated by Arena passed to `run_on_function()`,
            // which will be reset after the RA pass finishes. So reset this
            // data to prevent having a dead pointer after the RA pass is
            // complete.
            node.passData = null;

            // If the instruction contains pass data (ra_inst) then it was a
            // subject for register allocation and must be rewritten to use
            // physical regs.
            final tiedRegs = raInst.tiedRegs;
            final tiedCount = raInst.tiedTotal;

            for (var i = 0; i < tiedCount; i++) {
              final tiedReg = tiedRegs[i];

              var useMask = tiedReg.useRewriteMask;
              if (useMask != 0) {
                final useId = tiedReg.useId;
                while (useMask != 0) {
                  final index = _ctz(useMask);
                  useMask &= useMask - 1;
                  _rewriteIdAtIndex(inst, index, useId);
                }
              }

              var outMask = tiedReg.outRewriteMask;
              if (outMask != 0) {
                final outId = tiedReg.outId;
                while (outMask != 0) {
                  final index = _ctz(outMask);
                  outMask &= outMask - 1;
                  _rewriteIdAtIndex(inst, index, outId);
                }
              }
            }

            if (node.nodeType != NodeType.inst) {
              // FuncRet terminates the flow, it must either be removed if the
              // exit label is next to it (optimization) or patched to an
              // architecture dependent jump instruction that jumps to the
              // function's exit before the epilog.
              if (node.nodeType == NodeType.funcRet) {
                if (!isNextTo(node, func!.exitNode!)) {
                  cc.setCursor(node.prev);
                  final err = emitJump(func!.exitNode!.label);
                  if (err != AsmJitError.ok) return err;
                }

                final prev = node.prev;
                cc.removeNode(node);

                if (block != null) block.last = prev;
              }
            }
          }

          // Rewrite stack slot addresses.
          for (var i = 0; i < operands.length; i++) {
            final op = operands[i];
            if (op is A32Mem && op.regHome) {
              final virtIndex = op.base!.id - Globals.kMinVirtId;
              if (virtIndex < 0 || virtIndex >= virtCount) {
                return AsmJitError.invalidVirtId;
              }

              final virtReg = cc.virtRegs[virtIndex];
              final workReg = virtReg.workReg as RAWorkReg;

              final slot = workReg.stackSlot!;
              final offset = slot.offset;

              operands[i] = A32Mem.raw(
                base: A32Gp(slot.baseRegId),
                index: op.index,
                offset: op.offset + offset,
                indexSubtract: op.indexSubtract,
                shift: op.shift,
                shiftAmount: op.shiftAmount,
                mode: op.mode,
                size: op.size,
              );
            }
          }
        }

        node = next;
      }

      return AsmJitError.ok;
    });
  }

  @override
  AsmJitError updateStackFrame() {
    if (func!.frame.hasFuncCalls) {
      func!.frame.addDirtyRegs(RegGroup.gp, 1 << A32Gp.kIdLr);
    }

    // The local allocator assigns the arguments to physical registers
    // (`make_initial_assignment()`); the arguments assignment uses the
    // architectural numbering (a32_func.dart): the `float` register of the
    // physical register k is `s(2k)`.
    final funcNode = func!;
    for (var argIndex = 0; argIndex < funcNode.argCount; argIndex++) {
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final dst = argsAssignment.arg(argIndex, valueIndex);
        if (dst.isReg && dst.fullRegType == RegType.vec32) {
          dst.setRegId(_archId(RegType.vec32, dst.regId));
        }
      }
    }

    return super.updateStackFrame();
  }

  @override
  AsmJitError emitProlog(FuncFrame frame) => emitHelperA32.emitProlog(frame);

  @override
  AsmJitError emitEpilog(FuncFrame frame) => emitHelperA32.emitEpilog(frame);

  /// The architectural id (a32_func.dart) of the physical register
  /// [physId] of [type].
  static int _archId(RegType type, int physId) =>
      type == RegType.vec32 ? physId * 2 : physId;

  @override
  BaseReg makeReg(RegType type, int physId) =>
      a32RegOf(type, _archId(type, physId));

  @override
  BaseMem makeRegHomeMem(int virtId, int size) =>
      A32Mem.raw(base: A32Gp(virtId), size: size, regHome: true);

  MemOperand _regHomeOf(RAWorkReg workReg) {
    getOrCreateStackSlot(workReg);
    return MemOperand(RegType.gp32, workReg.virtId, regHome: true);
  }

  @override
  AsmJitError emitMove(RAWorkReg workReg, int dstPhysId, int srcPhysId) {
    final dst = RegOperand(workReg.type, _archId(workReg.type, dstPhysId));
    final src = RegOperand(workReg.type, _archId(workReg.type, srcPhysId));
    return emitHelperA32.emitRegMove(
        dst, src, workReg.typeId, raComment('<MOVE> ', workReg));
  }

  @override
  AsmJitError emitSwap(
          RAWorkReg aReg, int aPhysId, RAWorkReg bReg, int bPhysId) =>
      AsmJitError.invalidState;

  @override
  AsmJitError emitLoad(RAWorkReg workReg, int dstPhysId) {
    final dstReg = RegOperand(workReg.type, _archId(workReg.type, dstPhysId));
    final srcMem = _regHomeOf(workReg);
    return emitHelperA32.emitRegMove(
        dstReg, srcMem, workReg.typeId, raComment('<LOAD> ', workReg));
  }

  @override
  AsmJitError emitSave(RAWorkReg workReg, int srcPhysId) {
    final dstMem = _regHomeOf(workReg);
    final srcReg = RegOperand(workReg.type, _archId(workReg.type, srcPhysId));
    return emitHelperA32.emitRegMove(
        dstMem, srcReg, workReg.typeId, raComment('<SAVE> ', workReg));
  }

  @override
  AsmJitError emitJump(Label label) {
    cc.inst(A32InstId.kB, [LabelOp(label)], type: NodeType.jump);
    return AsmJitError.ok;
  }

  @override
  AsmJitError emitPreCall(InvokeNode invokeNode) => AsmJitError.ok;
}

/// IP (`r12`).
const int _kIdIp = 12;

/// FP (`r11`).
const int _kIdFp = 11;
