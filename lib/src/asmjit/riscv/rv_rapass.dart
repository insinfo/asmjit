/// The RISC-V 64 register allocation pass (`RVRAPass`) and its CFG builder
/// (`RVRACFGBuilder`).
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. This
/// mirrors upstream `a64::ARMRAPass` and `a64::RACFGBuilder`
/// (asmjit/arm/a64rapass.cpp, arm/a64_rapass.dart), the `RAArch` hooks of
/// the shared allocator (core/rapass.dart): the CFG over the RISC-V
/// branches, jumps, calls and returns, the read/write information of the
/// operands (`rvQueryRWInfo()`), calls (`invoke()`) with the LP64D
/// convention (rv_func.dart), the rewrite of the virtual registers and of
/// the stack slots, and the moves, loads and stores of the allocator
/// (rv_emit_helper.dart).
///
/// What RISC-V needs beyond the AArch64 pass:
///
/// - The registers `zero`, `sp`, `gp` and `tp` are never allocated (and
///   `s0` when it is the frame pointer); `ra` is allocated as AArch64's
///   `x30` (it is saved by the prolog when written), the calls clobber it.
/// - Registers of compressed instructions are restricted to `x8`-`x15` /
///   `f8`-`f15` (`rd'`, `rs1'`, `rs2'`).
/// - Immediates and offsets that do not fit their field are legalized
///   before the CFG is built (`_legalize()`): an I-type ALU immediate is
///   loaded into a new virtual register (`li`) and the register-register
///   instruction is used (`addi` -> `add`...); a load, store or `jalr`
///   offset gets `li tmp, hi` + `add tmp, tmp, base` and the low 12 bits;
///   an atomic's offset is added to its base first.
/// - Stack slots (spills, `newStack()`) whose offset from `sp` does not fit
///   12 bits are addressed through a reserved scratch register (`t6`):
///   before the allocation the pass bounds the size of the frame from the
///   virtual registers of the compiler and the calls of the function, and
///   reserves `t6` only when the bound exceeds 2047 bytes.
/// - The immediates passed to calls are extended as LP64D requires (a
///   `uint32_t` is sign extended); a `float`/`double` passed by the integer
///   convention (variadic or beyond `fa7`) is moved to a GP register
///   (`fmv.x.d`), and an immediate `double` argument is loaded (`li` +
///   `fmv.d.x`).
library;

import 'dart:typed_data';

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
import '../core/support.dart' as support;
import '../core/type.dart';
import 'rv_emit.dart';
import 'rv_emit_helper.dart';
import 'rv_emitter.dart';
import 'rv_inst_api.dart';
import 'rv_inst_db.g.dart';
import 'rv_instdb.dart';
import 'rv_operand.dart';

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

/// The bits of [d] as a single precision float (zero extended).
int _floatBits(double d) =>
    (ByteData(4)..setFloat32(0, d, Endian.little)).getUint32(0, Endian.little);

/// The bits of [d] as a double precision float.
int _doubleBits(double d) =>
    (ByteData(8)..setFloat64(0, d, Endian.little)).getInt64(0, Endian.little);

/// `ra_reg_rw_flags()`.
int _raRegRWFlags(int flags) => _raUseOutFlagsFromRWFlags(flags);

/// `ra_mem_base_rw_flags()`.
int _raMemBaseRWFlags(int flags) => _raUseOutFlagsFromRWFlags(
    (flags >> _ctz(OpRWFlags.kMemBaseRW)) & OpRWFlags.kRW);

/// The rewrite index of the register (or memory base) of operand
/// [opIndex] (as the AArch64 pass).
int _rewriteIndexOfBase(int opIndex) => 2 + opIndex * 4 + 1;

/// `InstNode::_rewrite_id_at_index()` for RISC-V operands.
void _rewriteIdAtIndex(InstNode inst, int index, int id) {
  final opIndex = (index - 2) >> 2;
  final op = inst.operands[opIndex];
  if (op is BaseReg) {
    inst.operands[opIndex] = op.toPhys(id);
  } else if (op is RVMem) {
    inst.operands[opIndex] = RVMem(RVGp(id), op.offset);
  } else {
    throw AsmJitException(AsmJitError.invalidState, 'rewrite of $op');
  }
}

/// The registers the operand [spec] can be assigned (the compressed
/// formats encode `x8`-`x15` / `f8`-`f15` only).
int _specRegMask(RVOpSpec? spec) {
  if (spec == null) return 0xFFFFFFFF;
  var mask = 0xFFFFFFFF;
  if (spec.hasFlag(RVOpFlags.kRegCompressed)) mask &= 0x0000FF00;
  if (spec.hasFlag(RVOpFlags.kRegNonZero)) mask &= ~1;
  if (spec.hasFlag(RVOpFlags.kRegNotSp)) mask &= ~(1 << RVGp.kIdSp);
  return mask;
}

/// `get_control_flow_type()`.
int _getControlFlowType(int instId, List<Operand> operands) {
  switch (instId) {
    case RVInstId.kJ:
    case RVInstId.kC_j:
    case RVInstId.kJr:
    case RVInstId.kC_jr:
    case RVInstId.kTail:
      return InstControlFlow.kJump;
    case RVInstId.kJal:
      return operands.length == 2 && (operands[0] as RVGp).id == 0
          ? InstControlFlow.kJump
          : InstControlFlow.kCall;
    case RVInstId.kJalr:
      return operands.length == 2 && (operands[0] as RVGp).id == 0
          ? InstControlFlow.kJump
          : InstControlFlow.kCall;
    case RVInstId.kC_jalr:
    case RVInstId.kCall:
      return InstControlFlow.kCall;
    case RVInstId.kBeq:
    case RVInstId.kBne:
    case RVInstId.kBlt:
    case RVInstId.kBge:
    case RVInstId.kBltu:
    case RVInstId.kBgeu:
    case RVInstId.kBeqz:
    case RVInstId.kBnez:
    case RVInstId.kBlez:
    case RVInstId.kBgez:
    case RVInstId.kBltz:
    case RVInstId.kBgtz:
    case RVInstId.kBgt:
    case RVInstId.kBle:
    case RVInstId.kBgtu:
    case RVInstId.kBleu:
    case RVInstId.kC_beqz:
    case RVInstId.kC_bnez:
      return InstControlFlow.kBranch;
    case RVInstId.kRet:
      return InstControlFlow.kReturn;
    default:
      return InstControlFlow.kRegular;
  }
}

// rv::RACFGBuilder
// ================

/// `rv::RACFGBuilder`.
class RVRACFGBuilder extends RACFGBuilderT {
  RVRACFGBuilder(RVRAPass super.pass);

  RAWorkReg _workRegOf(int virtId) =>
      pass.virtIndexAsWorkReg(virtId - Globals.kMinVirtId);

  bool _isVirtId(int id) => id >= Globals.kMinVirtId;

  void _emit(int instId, List<Operand> ops) => cc.inst(instId, ops);

  /// The RW information of the instruction being processed (reused).
  final InstRWInfo _rwInfo = InstRWInfo();

  @override
  int onInstruction(InstNode inst, RAInstBuilder ib) {
    final instId = inst.instId;
    if ((instId & kInstIdAbstract) != 0) return InstControlFlow.kRegular;

    final operands = inst.operands;
    final rwInfo = _rwInfo;
    BaseRAPass.propagate(rvQueryRWInfo(instId, operands, rwInfo));
    ib.addInstRWFlags(rwInfo.instFlags);

    // The operand specs of the selected form (register constraints).
    final info = kRVInstDb[instId];
    final formIndex =
        rvIsLoadAddressOf(instId, operands) ? -1 : rvSelectForm(info, operands);
    final specs = formIndex >= 0 ? info.forms[formIndex].ops : const [];

    for (var i = 0; i < operands.length; i++) {
      final op = operands[i];
      final opRwInfo = rwInfo.operand(i);
      final spec = i < specs.length ? specs[i] as RVOpSpec : null;

      if (op is BaseReg) {
        if (!_isVirtId(op.id)) continue;
        final workReg = _workRegOf(op.id);
        var flags = _raRegRWFlags(opRwInfo.opFlags);

        // Use RW instead of Write in case that not the whole register is
        // overwritten.
        if ((flags & RATiedFlags.kRW) == RATiedFlags.kWrite) {
          if (workReg.regByteMask &
                  ~(opRwInfo.writeByteMask | opRwInfo.extendByteMask) !=
              0) {
            flags = (flags & ~RATiedFlags.kOut) |
                (RATiedFlags.kRead | RATiedFlags.kUse);
          }
        }
        if (opRwInfo.isUnique) flags |= RATiedFlags.kUnique;

        final group = workReg.group;
        final allocable = pass.availableRegs[group] & _specRegMask(spec);

        var useRewriteMask = 0;
        var outRewriteMask = 0;
        if ((flags & RATiedFlags.kUse) != 0) {
          useRewriteMask = 1 << _rewriteIndexOfBase(i);
        } else {
          outRewriteMask = 1 << _rewriteIndexOfBase(i);
        }

        BaseRAPass.propagate(ib.add(workReg, flags, allocable, kRegIdBad,
            useRewriteMask, allocable, kRegIdBad, outRewriteMask));
      } else if (op is RVMem) {
        if (op.regHome) {
          pass.getOrCreateStackSlot(_workRegOf(op.base.id));
          continue;
        }
        if (!_isVirtId(op.base.id)) continue;
        final workReg = _workRegOf(op.base.id);
        final flags = _raMemBaseRWFlags(opRwInfo.opFlags);
        final allocable = pass.availableRegs[workReg.group] &
            _specRegMask(spec) &
            ~1; // Never x0.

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
    }

    // Registers written without being operands (`ra` of the calls).
    final implicit = rvImplicitWriteRegs(instId, operands);
    if (implicit != 0) {
      ib.clobbered[RegGroup.gp] = ib.clobbered[RegGroup.gp] | implicit;
    }

    return _getControlFlowType(instId, operands);
  }

  /// A new GP virtual register (`uint64_t`) for a call argument.
  RVGp _newGp() {
    final vr = cc.newVirtReg(TypeId.uint64,
        OperandSignature.fromRegTypeAndGroup(RegType.gp64, RegGroup.gp));
    vr.setWeight(BaseRAPass.kCallArgWeight);
    return RVGp(vr.id);
  }

  /// A new FP virtual register of [typeId] for a call argument.
  RVFp _newFp(TypeId typeId) {
    final vr = cc.newVirtReg(typeId,
        OperandSignature.fromRegTypeAndGroup(RegType.vec64, RegGroup.vec));
    vr.setWeight(BaseRAPass.kCallArgWeight);
    return RVFp(vr.id);
  }

  @override
  AsmJitError onBeforeInvoke(InvokeNode invokeNode) {
    final fd = invokeNode.detail;
    final argCount = invokeNode.argCount;

    cc.setCursor(invokeNode.prev);

    // An absolute address is called through a register (`li` + `jalr`): the
    // targets of the JIT code can be farther than the +-2GiB of `call`.
    final target = invokeNode.operands[0];
    if (target is Imm) {
      final reg = _newGp();
      _emit(RVInstId.kLi, [reg, target]);
      invokeNode.operands[0] = reg;
      invokeNode.instId = RVInstId.kJalr;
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
          final workReg = _workRegOf(op.id);

          if (arg.isReg) {
            final regGroup = workReg.group;
            final argGroup = RegUtils.groupOf(arg.fullRegType);

            if (regGroup != argGroup) {
              // A float passed by the integer convention: its bits.
              if (regGroup != RegGroup.vec || argGroup != RegGroup.gp) {
                return AsmJitError.invalidAssignment;
              }
              final reg = _newGp();
              _emit(
                  arg.typeId.sizeInBytes == 4
                      ? RVInstId.kFmv_x_w
                      : RVInstId.kFmv_x_d,
                  [reg, op]);
              invokeNode.setArgValue(argIndex, valueIndex, reg);
            }
          } else {
            final err = _moveRegToStackArg(arg, op);
            if (err != AsmJitError.ok) return err;
          }
        } else if (op is Imm) {
          final reg = _moveImmToRegArg(arg, op);
          if (arg.isReg) {
            invokeNode.setArgValue(argIndex, valueIndex, reg);
          } else {
            final err = _moveRegToStackArg(arg, reg);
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
          if (ret.isReg && workReg.group != RegUtils.groupOf(ret.fullRegType)) {
            return AsmJitError.invalidAssignment;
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

          if (arg.isReg) {
            final regGroup = workReg.group;
            final argGroup = RegUtils.groupOf(arg.fullRegType);

            if (regGroup == argGroup) {
              final err = ib.addCallArg(workReg, arg.regId);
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
            final err = ib.addCallRet(workReg, ret.regId);
            if (err != AsmJitError.ok) return err;
          }
        } else {
          return AsmJitError.invalidAssignment;
        }
      }
    }

    // Setup clobbered registers: the caller-saved ones and `ra`.
    for (final group in raVirtGroups) {
      final count = pass.physRegCount.get(group);
      final all = count >= 32 ? 0xFFFFFFFF : (1 << count) - 1;
      ib.clobbered[group] = all & ~fd.preservedRegs(group) & 0xFFFFFFFF;
    }
    ib.clobbered[RegGroup.gp] = ib.clobbered[RegGroup.gp] | (1 << RVGp.kIdRa);

    return AsmJitError.ok;
  }

  /// `move_imm_to_reg_arg()`: loads [imm] into a new virtual register, as
  /// LP64D passes the value of the type of [arg]: the integers narrower
  /// than 64 bits are widened to 32 bits by their signedness and then sign
  /// extended (a `uint32_t` too); a `float`/`double` immediate (an `Imm`
  /// of a double, or an integer value) is converted and its bits loaded,
  /// moved to an FP register when [arg] is passed in one.
  BaseReg _moveImmToRegArg(FuncValue arg, Imm imm) {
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
        value = value.toSigned(32);
      case TypeId.int64:
      case TypeId.uint64:
        break;
      case TypeId.float32:
      case TypeId.float64:
        final d =
            imm.type == ImmType.float64 ? imm.valueAsDouble : value.toDouble();
        final gp = _newGp();
        final isF32 = arg.typeId == TypeId.float32;
        _emit(RVInstId.kLi, [gp, Imm(isF32 ? _floatBits(d) : _doubleBits(d))]);
        if (!arg.isReg || RegUtils.groupOf(arg.fullRegType) == RegGroup.gp) {
          return gp;
        }
        final fp = _newFp(arg.typeId);
        _emit(isF32 ? RVInstId.kFmv_w_x : RVInstId.kFmv_d_x, [fp, gp]);
        return fp;
      default:
        BaseRAPass.propagate(AsmJitError.invalidAssignment);
    }

    final out = _newGp();
    _emit(RVInstId.kLi, [out, Imm(value)]);
    return out;
  }

  /// `move_reg_to_stack_arg()`: stores [reg] to the stack slot of [arg]
  /// (8 bytes for the integers, which are passed widened; 4 or 8 for the
  /// floats).
  AsmJitError _moveRegToStackArg(FuncValue arg, BaseReg reg) {
    final stackPtr = RVMem(const RVGp(RVGp.kIdSp), arg.stackOffset);
    final size = arg.typeId.sizeInBytes;

    if (reg is RVGp) {
      _emit(size == 4 && arg.typeId.isFloat ? RVInstId.kSw : RVInstId.kSd,
          [reg, stackPtr]);
      return AsmJitError.ok;
    }

    if (reg is RVFp) {
      _emit(size == 4 ? RVInstId.kFsw : RVInstId.kFsd, [reg, stackPtr]);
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
        if (_isVirtId(op.id)) {
          final workReg = _workRegOf(op.id);

          final group = workReg.group;
          if (group != RegUtils.groupOf(ret.fullRegType)) {
            return AsmJitError.invalidAssignment;
          }
          final allocable = pass.availableRegs[group];
          final err = ib.add(workReg, RATiedFlags.kUse | RATiedFlags.kRead,
              allocable, ret.regId, 0, 0, kRegIdBad, 0);
          if (err != AsmJitError.ok) return err;
        }
      } else {
        return AsmJitError.invalidAssignment;
      }
    }

    return AsmJitError.ok;
  }
}

// rv::RVRAPass
// ============

/// `rv::RVRAPass` (the role of upstream `a64::ARMRAPass`).
class RVRAPass extends BaseRAPass {
  late final RVEmitHelper emitHelperRV;

  /// The scratch register of the stack slots whose offset does not fit 12
  /// bits (`t6`), or [kRegIdBad] when the frame is known to be small.
  int _scratchId = kRegIdBad;

  RVRAPass(super.compiler) {
    emitHelperRV = RVEmitHelper(compiler);
  }

  @override
  BaseEmitHelper get emitHelper => emitHelperRV;

  /// Whether the register allocation of the last function reserved the
  /// scratch register (`t6`) for stack slots beyond 2047 bytes.
  bool get reservedScratch => _scratchId != kRegIdBad;

  @override
  void onInit() {
    final arch = cc.arch;

    emitHelperRV.reset(RVEmitterTarget(cc as RVEmitterExplicit));
    archTraits = ArchTraits.forArch(arch);
    physRegCount.set(RegGroup.gp, 32);
    physRegCount.set(RegGroup.vec, 32);
    physRegCount.set(RegGroup.mask, 0);
    physRegCount.set(RegGroup.x86Mm, 0);
    buildPhysIndex();

    availableRegs[RegGroup.gp] = 0xFFFFFFFF;
    availableRegs[RegGroup.vec] = 0xFFFFFFFF;
    availableRegs[RegGroup.mask] = 0;
    availableRegs[RegGroup.x86Mm] = 0;

    // Registers of the indirect jumps (`jr`), as x27/x28 of AArch64.
    scratchRegIndexes[0] = _kIdT4;
    scratchRegIndexes[1] = _kIdT5;

    final frame = func!.frame;

    // The architecture specific setup makes implicitly all registers
    // available. So make unavailable all registers that are special and
    // cannot be used in general.
    makeUnavailable(RegGroup.gp, 0); // zero
    makeUnavailable(RegGroup.gp, RVGp.kIdSp);
    makeUnavailable(RegGroup.gp, _kIdGp); // Global pointer.
    makeUnavailable(RegGroup.gp, _kIdTp); // Thread pointer.
    if (frame.hasPreservedFP) {
      makeUnavailable(RegGroup.gp, RVGp.kIdFp);
    }
    makeUnavailableMasks([
      for (final group in raVirtGroups) frame.unavailableRegs(group),
    ]);

    _scratchId = kRegIdBad;
    emitHelperRV.scratchId = _kIdT6;

    this.sp = const RVGp(RVGp.kIdSp);
    this.fp = const RVGp(RVGp.kIdFp);
  }

  @override
  void onDone() {}

  @override
  AsmJitError buildCfgNodes() {
    var err = _legalize();
    if (err != AsmJitError.ok) return err;

    if (_frameSizeBound() > 2047) {
      _scratchId = _kIdT6;
      makeUnavailable(RegGroup.gp, _kIdT6);
    }

    err = RVRACFGBuilder(this).run();
    return err;
  }

  /// A new GP virtual register for the legalization.
  RVGp _newTmp() {
    final vr = cc.newVirtReg(TypeId.int64,
        OperandSignature.fromRegTypeAndGroup(RegType.gp64, RegGroup.gp));
    return RVGp(vr.id);
  }

  /// Legalizes the immediates and offsets of the function that do not fit
  /// their field (see the library documentation), before the CFG is built.
  AsmJitError _legalize() {
    final end = func!.endNode;
    BaseNode? node = func!.next;
    while (node != null && !identical(node, end)) {
      final next = node.next;
      if (node.nodeType == NodeType.inst || node.nodeType == NodeType.jump) {
        _legalizeInst(node as InstNode);
      }
      node = next;
    }
    return AsmJitError.ok;
  }

  void _insertBefore(InstNode inst, int instId, List<Operand> ops) {
    cc.setCursor(inst.prev);
    cc.inst(instId, ops);
  }

  void _legalizeInst(InstNode inst) {
    final instId = inst.instId;
    if ((instId & kInstIdAbstract) != 0) return;
    final ops = inst.operands;

    if (rvIsLoadAddressOf(instId, ops)) {
      final mem = ops[1] as RVMem;
      if (mem.regHome) return; // Rewritten after the allocation.
      if (rvIsImm12(mem.offset)) {
        inst.instId = RVInstId.kAddi;
        ops[1] = mem.base;
        ops.add(Imm(mem.offset));
      } else {
        final tmp = _newTmp();
        _insertBefore(inst, RVInstId.kLi, [tmp, Imm(mem.offset)]);
        inst.instId = RVInstId.kAdd;
        ops[1] = mem.base;
        ops.add(tmp);
      }
      return;
    }

    final info = kRVInstDb[instId];
    if (info.isMacro || info.isCompressed) return;
    final formIndex = rvSelectForm(info, ops);
    if (formIndex < 0) return;
    final form = info.forms[formIndex];

    final regInst = kRVImmToRegInst[instId];
    if (regInst != null &&
        form.ops.length == 3 &&
        ops.length == 3 &&
        rvIsImm(ops[2])) {
      final value = rvImmValue(ops[2]);
      if (!rvIsImm12(value)) {
        final tmp = _newTmp();
        _insertBefore(inst, RVInstId.kLi, [tmp, Imm(value)]);
        inst.instId = regInst;
        ops[2] = tmp;
      }
      return;
    }

    for (var i = 0; i < form.ops.length && i < ops.length; i++) {
      final spec = form.ops[i];
      final op = ops[i];
      if (spec.kind != RVOpKind.kMem || op is! RVMem || op.regHome) continue;
      if (spec.hasImm) {
        if (rvEncodeImm(spec, op.offset) != null) continue;
        final hi = (op.offset + 0x800) >> 12;
        final lo = op.offset - (hi << 12);
        final tmp = _newTmp();
        _insertBefore(inst, RVInstId.kLi, [tmp, Imm(hi << 12)]);
        _insertBefore(inst, RVInstId.kAdd, [tmp, tmp, op.base]);
        ops[i] = RVMem(tmp, lo);
      } else if (op.offset != 0) {
        final tmp = _newTmp();
        if (rvIsImm12(op.offset)) {
          _insertBefore(inst, RVInstId.kAddi, [tmp, op.base, Imm(op.offset)]);
        } else {
          _insertBefore(inst, RVInstId.kLi, [tmp, Imm(op.offset)]);
          _insertBefore(inst, RVInstId.kAdd, [tmp, tmp, op.base]);
        }
        ops[i] = RVMem(tmp);
      }
    }
  }

  /// An upper bound of the offsets from `sp` the function can access: its
  /// outgoing stack arguments, a slot of 8 bytes for every virtual register
  /// of the compiler (and for the ones the calls create), the stack areas,
  /// the save area, the alignment and its stack arguments.
  int _frameSizeBound() {
    var size = 0;
    for (final vr in cc.virtRegs) {
      if (vr.isStackArea) {
        final alignment = vr.alignment < 1 ? 1 : vr.alignment;
        size += support.alignUp(vr.virtSize, alignment) + alignment;
      } else {
        size += 8;
      }
    }

    var callStack = 0;
    final end = func!.endNode;
    for (BaseNode? node = func!.next;
        node != null && !identical(node, end);
        node = node.next) {
      if (node is InvokeNode) {
        final argStackSize = node.detail.argStackSize;
        if (argStackSize > callStack) callStack = argStackSize;
        // Registers created for the target and the arguments.
        size += 16 * (node.argCount + 1);
      }
    }

    return support.alignUp(callStack, 16) +
        size +
        64 + // Alignment of the local area.
        26 * 8 + // ra, s0-s11, fs0-fs11.
        16 +
        func!.detail.argStackSize +
        8;
  }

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
            if (op is RVMem && op.regHome) {
              final virtIndex = op.base.id - Globals.kMinVirtId;
              if (virtIndex < 0 || virtIndex >= virtCount) {
                return AsmJitError.invalidVirtId;
              }

              final virtReg = cc.virtRegs[virtIndex];
              final workReg = virtReg.workReg as RAWorkReg;

              final slot = workReg.stackSlot!;
              final err = _rewriteStackSlot(
                  inst, i, RVGp(slot.baseRegId), op.offset + slot.offset);
              if (err != AsmJitError.ok) return err;
            }
          }
        }

        node = next;
      }

      return AsmJitError.ok;
    });
  }

  /// Rewrites the register home operand [opIndex] of [inst] to
  /// `offset(base)`: an offset that does not fit the instruction is added
  /// to the base in the scratch register first; `la rd, mem` becomes
  /// `addi rd, base, offset` (or `li rd, offset` + `add rd, rd, base`).
  AsmJitError _rewriteStackSlot(
      InstNode inst, int opIndex, RVGp base, int offset) {
    final operands = inst.operands;

    if (rvIsLoadAddressOf(inst.instId, operands)) {
      final rd = operands[0] as RVGp;
      if (rvIsImm12(offset)) {
        inst.instId = RVInstId.kAddi;
        operands[1] = base;
        operands.add(Imm(offset));
      } else {
        cc.setCursor(inst.prev);
        cc.inst(RVInstId.kLi, [rd, Imm(offset)]);
        inst.instId = RVInstId.kAdd;
        operands[1] = rd;
        operands.add(base);
      }
      return AsmJitError.ok;
    }

    final info = kRVInstDb[inst.instId];
    final formIndex = rvSelectForm(info, operands);
    final spec = formIndex >= 0 && opIndex < info.forms[formIndex].ops.length
        ? info.forms[formIndex].ops[opIndex]
        : null;
    final hasImm = spec?.hasImm ?? true;

    if (hasImm ? rvIsImm12(offset) : offset == 0) {
      operands[opIndex] = RVMem(base, offset);
      return AsmJitError.ok;
    }

    if (_scratchId == kRegIdBad) return AsmJitError.invalidDisplacement;
    final scratch = RVGp(_scratchId);
    cc.setCursor(inst.prev);
    if (hasImm) {
      final hi = (offset + 0x800) >> 12;
      final lo = offset - (hi << 12);
      cc.inst(RVInstId.kLui, [scratch, Imm(hi & 0xFFFFF)]);
      cc.inst(RVInstId.kAdd, [scratch, scratch, base]);
      operands[opIndex] = RVMem(scratch, lo);
    } else {
      cc.inst(RVInstId.kLi, [scratch, Imm(offset)]);
      cc.inst(RVInstId.kAdd, [scratch, scratch, base]);
      operands[opIndex] = RVMem(scratch);
    }
    return AsmJitError.ok;
  }

  @override
  AsmJitError updateStackFrame() {
    if (func!.frame.hasFuncCalls) {
      func!.frame.addDirtyRegs(RegGroup.gp, 1 << RVGp.kIdRa);
    }

    return super.updateStackFrame();
  }

  @override
  AsmJitError emitProlog(FuncFrame frame) =>
      (RVEmitHelper(cc)..scratchId = emitHelperRV.scratchId).emitProlog(frame);

  @override
  AsmJitError emitEpilog(FuncFrame frame) =>
      (RVEmitHelper(cc)..scratchId = emitHelperRV.scratchId).emitEpilog(frame);

  @override
  BaseReg makeReg(RegType type, int physId) => rvRegOf(type, physId);

  @override
  BaseMem makeRegHomeMem(int virtId, int size) => RVMem.regHome(RVGp(virtId));

  MemOperand _regHomeOf(RAWorkReg workReg) {
    getOrCreateStackSlot(workReg);
    return MemOperand(RegType.gp64, workReg.virtId, regHome: true);
  }

  @override
  AsmJitError emitMove(RAWorkReg workReg, int dstPhysId, int srcPhysId) {
    final dst = RegOperand(workReg.type, dstPhysId);
    final src = RegOperand(workReg.type, srcPhysId);
    return emitHelperRV.emitRegMove(
        dst, src, workReg.typeId, raComment('<MOVE> ', workReg));
  }

  @override
  AsmJitError emitSwap(
          RAWorkReg aReg, int aPhysId, RAWorkReg bReg, int bPhysId) =>
      AsmJitError.invalidState;

  @override
  AsmJitError emitLoad(RAWorkReg workReg, int dstPhysId) {
    final dstReg = RegOperand(workReg.type, dstPhysId);
    final srcMem = _regHomeOf(workReg);
    return emitHelperRV.emitRegMove(
        dstReg, srcMem, workReg.typeId, raComment('<LOAD> ', workReg));
  }

  @override
  AsmJitError emitSave(RAWorkReg workReg, int srcPhysId) {
    final dstMem = _regHomeOf(workReg);
    final srcReg = RegOperand(workReg.type, srcPhysId);
    return emitHelperRV.emitRegMove(
        dstMem, srcReg, workReg.typeId, raComment('<SAVE> ', workReg));
  }

  @override
  AsmJitError emitJump(Label label) {
    cc.inst(RVInstId.kJ, [LabelOp(label)], type: NodeType.jump);
    return AsmJitError.ok;
  }

  @override
  AsmJitError emitPreCall(InvokeNode invokeNode) => AsmJitError.ok;
}

/// `gp` (`x3`).
const int _kIdGp = 3;

/// `tp` (`x4`).
const int _kIdTp = 4;

/// `t4` (`x29`).
const int _kIdT4 = 29;

/// `t5` (`x30`).
const int _kIdT5 = 30;

/// `t6` (`x31`).
const int _kIdT6 = 31;
