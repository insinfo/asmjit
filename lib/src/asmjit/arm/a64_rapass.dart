// Port of asmjit/arm/a64rapass_p.h and a64rapass.cpp: the AArch64 register
// allocation pass (`ARMRAPass`) and its CFG builder (`RACFGBuilder`).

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
import 'a64.dart';
import 'a64_emit.dart' show A64Emitter;
import 'a64_emit_helper.dart';
import 'a64_emitter.dart';
import 'a64_inst_api.dart';
import 'a64_inst_db.g.dart';
import 'a64_encoding_data.g.dart' show kA64UpInstInfo;
import 'a64_instdb.dart';

/// `ra_consecutive_lead_count_to_reg_mask_filter`.
const List<int> _raConsecutiveLeadCountToRegMaskFilter = [
  0xFFFFFFFF, // [0] No consecutive.
  0x00000000, // [1] Invalid, never used.
  0x7FFFFFFF, // [2] 2 consecutive registers.
  0x3FFFFFFF, // [3] 3 consecutive registers.
  0x1FFFFFFF, // [4] 4 consecutive registers.
];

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

int _ctz(int v) {
  var n = 0;
  while ((v & 1) == 0) {
    v >>= 1;
    n++;
  }
  return n;
}

/// `ra_reg_rw_flags()`.
int _raRegRWFlags(int flags) => _raUseOutFlagsFromRWFlags(flags);

/// `ra_mem_base_rw_flags()`.
int _raMemBaseRWFlags(int flags) => _raUseOutFlagsFromRWFlags(
    (flags >> _ctz(OpRWFlags.kMemBaseRW)) & OpRWFlags.kRW);

/// `ra_mem_index_rw_flags()`.
int _raMemIndexRWFlags(int flags) => _raUseOutFlagsFromRWFlags(
    (flags >> _ctz(OpRWFlags.kMemIndexRW)) & OpRWFlags.kRW);

/// The rewrite index of the register (or memory base) of operand
/// [opIndex] (see `x86RewriteIndexOfBase()`).
int _rewriteIndexOfBase(int opIndex) => 2 + opIndex * 4 + 1;

/// The rewrite index of the memory index of operand [opIndex].
int _rewriteIndexOfIndex(int opIndex) => 2 + opIndex * 4 + 2;

/// `InstNode::_rewrite_id_at_index()` for AArch64 operands.
void _rewriteIdAtIndex(InstNode inst, int index, int id) {
  final opIndex = (index - 2) >> 2;
  final word = (index - 2) & 3;
  final op = inst.operands[opIndex];
  if (op is BaseReg) {
    inst.operands[opIndex] = op.toPhys(id);
  } else if (op is A64Mem) {
    inst.operands[opIndex] = A64Mem.raw(
      base: word == 1 ? A64Gp(id, op.base!.sizeBits) : op.base,
      index: word == 2 ? A64Gp(id, op.index!.sizeBits) : op.index,
      displacement: op.displacement,
      shift: op.shift,
      addrMode: op.addrMode,
      size: op.size,
      extend: op.extend,
      label: op.label,
      regHome: op.regHome,
    );
  } else {
    throw AsmJitException(AsmJitError.invalidState, 'rewrite of $op');
  }
}

/// `get_control_flow_type()` (the port uses `B` and `B.cond` ids instead
/// of a condition code embedded in the instruction id).
int _getControlFlowType(int instId) {
  switch (instId) {
    case A64InstId.kB:
    case A64InstId.kBr:
      return InstControlFlow.kJump;
    case A64InstId.kB_cond:
      return InstControlFlow.kBranch;
    case A64InstId.kBl:
    case A64InstId.kBlr:
      return InstControlFlow.kCall;
    case A64InstId.kCbz:
    case A64InstId.kCbnz:
    case A64InstId.kTbz:
    case A64InstId.kTbnz:
      return InstControlFlow.kBranch;
    case A64InstId.kRet:
      return InstControlFlow.kReturn;
    default:
      return InstControlFlow.kRegular;
  }
}

// a64::RACFGBuilder
// =================

/// `a64::RACFGBuilder`.
class A64RACFGBuilder extends RACFGBuilderT {
  A64RACFGBuilder(A64RAPass super.pass);

  RAWorkReg _workRegOf(int virtId) =>
      pass.virtIndexAsWorkReg(virtId - Globals.kMinVirtId);

  bool _isVirtId(int id) => id >= Globals.kMinVirtId && id != A64Gp.kIdZr;

  void _emit(int instId, List<Operand> ops) => cc.inst(instId, ops);

  /// The RW information of the instruction being processed (reused, see
  /// [InstRWInfo.reset]).
  final InstRWInfo _rwInfo = InstRWInfo();

  @override
  int onInstruction(InstNode inst, RAInstBuilder ib) {
    final rwInfo = _rwInfo..reset();
    var controlType = InstControlFlow.kRegular;

    final instId = inst.instId;
    final operands = inst.operands;
    if ((instId & kInstIdAbstract) == 0 &&
        a64QueryRWInfo(instId, operands, rwInfo) == AsmJitError.ok) {
      final upId = A64Emitter.upstreamInstId(instId, operands);
      final instInfo = kA64UpInstInfo[upId];
      var singleRegOps = 0;

      ib.addInstRWFlags(rwInfo.instFlags);

      if (operands.isNotEmpty) {
        var consecutiveOffset = 0xFFFFFFFF;
        RAWorkReg? consecutiveParent;

        for (var i = 0; i < operands.length; i++) {
          final op = operands[i];
          final opRwInfo = rwInfo.operand(i);

          if (op is BaseReg) {
            // Register Operand
            // ----------------
            final reg = op;
            var flags = _raRegRWFlags(opRwInfo.opFlags);

            if (_isVirtId(reg.id)) {
              final workReg = _workRegOf(reg.id);

              // Use RW instead of Write in case that not the whole register
              // is overwritten. This is important for liveness as we cannot
              // kill a register that will be used.
              if ((flags & RATiedFlags.kRW) == RATiedFlags.kWrite) {
                if (workReg.regByteMask &
                        ~(opRwInfo.writeByteMask | opRwInfo.extendByteMask) !=
                    0) {
                  // Not write-only operation.
                  flags = (flags & ~RATiedFlags.kOut) |
                      (RATiedFlags.kRead | RATiedFlags.kUse);
                }
              }

              final group = workReg.group;

              var useRegs = pass.availableRegs[group];
              var outRegs = useRegs;

              var useId = kRegIdBad;
              var outId = kRegIdBad;

              var useRewriteMask = 0;
              var outRewriteMask = 0;

              if (opRwInfo.consecutiveLeadCount != 0) {
                // There must be a single consecutive register lead,
                // otherwise the RW data is invalid.
                if (consecutiveOffset != 0xFFFFFFFF) {
                  BaseRAPass.propagate(AsmJitError.invalidState);
                }

                // A consecutive lead register cannot be used as a
                // consecutive +1/+2/+3 register, the registers must be
                // distinct.
                if (RATiedReg.consecutiveDataFromFlags(flags) != 0) {
                  BaseRAPass.propagate(AsmJitError.notConsecutiveRegs);
                }

                flags |= RATiedFlags.kLeadConsecutive |
                    RATiedReg.consecutiveDataToFlags(
                        opRwInfo.consecutiveLeadCount - 1);
                consecutiveOffset = 0;

                final filter = _raConsecutiveLeadCountToRegMaskFilter[
                    opRwInfo.consecutiveLeadCount];
                if ((flags & RATiedFlags.kUse) != 0) {
                  flags |= RATiedFlags.kUseConsecutive;
                  useRegs &= filter;
                } else {
                  flags |= RATiedFlags.kOutConsecutive;
                  outRegs &= filter;
                }
              }

              if ((flags & RATiedFlags.kUse) != 0) {
                useRewriteMask = 1 << _rewriteIndexOfBase(i);
                if (opRwInfo.hasOpFlag(OpRWFlags.kRegPhysId)) {
                  useId = opRwInfo.physId;
                  flags |= RATiedFlags.kUseFixed;
                } else if (opRwInfo.hasOpFlag(OpRWFlags.kConsecutive)) {
                  if (consecutiveOffset == 0xFFFFFFFF) {
                    BaseRAPass.propagate(AsmJitError.invalidState);
                  }
                  flags |= RATiedFlags.kUseConsecutive |
                      RATiedReg.consecutiveDataToFlags(++consecutiveOffset);
                }
              } else {
                outRewriteMask = 1 << _rewriteIndexOfBase(i);
                if (opRwInfo.hasOpFlag(OpRWFlags.kRegPhysId)) {
                  outId = opRwInfo.physId;
                  flags |= RATiedFlags.kOutFixed;
                } else if (opRwInfo.hasOpFlag(OpRWFlags.kConsecutive)) {
                  if (consecutiveOffset == 0xFFFFFFFF) {
                    BaseRAPass.propagate(AsmJitError.invalidState);
                  }
                  flags |= RATiedFlags.kOutConsecutive |
                      RATiedReg.consecutiveDataToFlags(++consecutiveOffset);
                }
              }

              // Special cases regarding element access.
              if (reg is A64Vec && reg.elementIndex >= 0) {
                // Only the first 0..15 registers can be used if the register
                // uses element accessor that accesses half-words (h[0..7]
                // elements).
                if ((instInfo.flags & kInstFlagVH0_15) != 0 &&
                    reg.elementType == 2 /* VecElementType::kH */) {
                  if ((flags & RATiedFlags.kUse) != 0) {
                    useId &= 0x0000FFFF;
                  } else {
                    outId &= 0x0000FFFF;
                  }
                }
              }

              BaseRAPass.propagate(ib.add(
                  workReg,
                  flags,
                  useRegs,
                  useId,
                  useRewriteMask,
                  outRegs,
                  outId,
                  outRewriteMask,
                  opRwInfo.rmSize,
                  consecutiveParent));
              if (singleRegOps == i) singleRegOps++;

              if ((flags &
                      (RATiedFlags.kLeadConsecutive |
                          RATiedFlags.kUseConsecutive |
                          RATiedFlags.kOutConsecutive)) !=
                  0) {
                consecutiveParent = workReg;
              }
            }
          } else if (op is A64Mem) {
            // Memory Operand
            // --------------
            final mem = op;

            if (mem.regHome) {
              final workReg = _workRegOf(mem.base!.id);
              pass.getOrCreateStackSlot(workReg);
            } else if (mem.base != null) {
              final base = mem.base!;
              if (_isVirtId(base.id)) {
                final workReg = _workRegOf(base.id);

                final flags = _raMemBaseRWFlags(opRwInfo.opFlags);
                final group = workReg.group;
                final allocable = pass.availableRegs[group];

                // Base registers have never fixed id on ARM.
                const useId = kRegIdBad;
                const outId = kRegIdBad;

                var useRewriteMask = 0;
                var outRewriteMask = 0;

                if ((flags & RATiedFlags.kUse) != 0) {
                  useRewriteMask = 1 << _rewriteIndexOfBase(i);
                } else {
                  outRewriteMask = 1 << _rewriteIndexOfBase(i);
                }

                BaseRAPass.propagate(ib.add(workReg, flags, allocable, useId,
                    useRewriteMask, allocable, outId, outRewriteMask));
              }
            }

            if (mem.index != null) {
              final index = mem.index!;
              if (_isVirtId(index.id)) {
                final workReg = _workRegOf(index.id);

                final flags = _raMemIndexRWFlags(opRwInfo.opFlags);
                final group = workReg.group;
                final allocable = pass.availableRegs[group];

                // Index registers have never fixed id on ARM.
                const useId = kRegIdBad;
                const outId = kRegIdBad;

                var useRewriteMask = 0;
                var outRewriteMask = 0;

                if ((flags & RATiedFlags.kUse) != 0) {
                  useRewriteMask = 1 << _rewriteIndexOfIndex(i);
                } else {
                  outRewriteMask = 1 << _rewriteIndexOfIndex(i);
                }

                BaseRAPass.propagate(ib.add(
                    workReg,
                    RATiedFlags.kUse | RATiedFlags.kRead,
                    allocable,
                    useId,
                    useRewriteMask,
                    allocable,
                    outId,
                    outRewriteMask));
              }
            }
          }
        }
      }

      controlType = _getControlFlowType(instId);
    }

    return controlType;
  }

  @override
  AsmJitError onBeforeInvoke(InvokeNode invokeNode) {
    final fd = invokeNode.detail;
    final argCount = invokeNode.argCount;

    cc.setCursor(invokeNode.prev);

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

    // Setup clobbered registers.
    for (final group in raVirtGroups) {
      final count = pass.physRegCount.get(group);
      final all = count >= 32 ? 0xFFFFFFFF : (1 << count) - 1;
      ib.clobbered[group] = all & ~fd.preservedRegs(group) & 0xFFFFFFFF;
    }

    return AsmJitError.ok;
  }

  /// `move_imm_to_reg_arg()`.
  A64Gp _moveImmToRegArg(InvokeNode invokeNode, FuncValue arg, Imm imm) {
    assert(arg.isReg);

    var value = imm.value;
    TypeId typeId;

    switch (arg.typeId) {
      case TypeId.int8:
        typeId = TypeId.uint64;
        value = value.toSigned(8);
      case TypeId.uint8:
        typeId = TypeId.uint64;
        value = value & 0xFF;
      case TypeId.int16:
        typeId = TypeId.uint64;
        value = value.toSigned(16);
      case TypeId.uint16:
        typeId = TypeId.uint64;
        value = value & 0xFFFF;
      case TypeId.int32:
        typeId = TypeId.uint64;
        value = value.toSigned(32);
      case TypeId.uint32:
        typeId = TypeId.uint64;
        value = value & 0xFFFFFFFF;
      case TypeId.int64:
        typeId = TypeId.uint64;
      case TypeId.uint64:
        typeId = TypeId.uint64;
      default:
        BaseRAPass.propagate(AsmJitError.invalidAssignment);
        throw StateError('unreachable');
    }

    final vr = cc.newVirtReg(typeId,
        OperandSignature.fromRegTypeAndGroup(RegType.gp64, RegGroup.gp));
    vr.setWeight(BaseRAPass.kCallArgWeight);
    final out = A64Gp(vr.id, 64);
    _emit(A64InstId.kMov, [out, Imm(value)]);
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
    final stackPtr =
        A64Mem.baseOffset(const A64Gp(A64Gp.kIdSp, 64), arg.stackOffset);

    if (reg is A64Gp) {
      _emit(A64InstId.kStr, [reg, stackPtr]);
      return AsmJitError.ok;
    }

    if (reg is A64Vec) {
      _emit(A64InstId.kStr, [reg, stackPtr]);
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

// a64::ARMRAPass
// ==============

/// `a64::ARMRAPass`.
class A64RAPass extends BaseRAPass {
  late final A64EmitHelper emitHelperA64;

  A64RAPass(super.compiler) {
    emitHelperA64 = A64EmitHelper(compiler);
  }

  @override
  BaseEmitHelper get emitHelper => emitHelperA64;

  static int _lsbMask(int n) => n >= 32 ? 0xFFFFFFFF : (1 << n) - 1;

  @override
  void onInit() {
    final arch = cc.arch;

    emitHelperA64.reset(A64EmitterTarget(cc as A64EmitterExplicit));
    archTraits = ArchTraits.forArch(arch);
    physRegCount.set(RegGroup.gp, 32);
    physRegCount.set(RegGroup.vec, 32);
    physRegCount.set(RegGroup.mask, 0);
    physRegCount.set(RegGroup.x86Mm, 0);
    buildPhysIndex();

    availableRegs[RegGroup.gp] = _lsbMask(physRegCount.get(RegGroup.gp));
    availableRegs[RegGroup.vec] = _lsbMask(physRegCount.get(RegGroup.vec));
    availableRegs[RegGroup.mask] = _lsbMask(physRegCount.get(RegGroup.mask));
    availableRegs[RegGroup.x86Mm] = _lsbMask(physRegCount.get(RegGroup.x86Mm));

    scratchRegIndexes[0] = 27;
    scratchRegIndexes[1] = 28;

    final frame = func!.frame;

    // The architecture specific setup makes implicitly all registers
    // available. So make unavailable all registers that are special and
    // cannot be used in general.
    final hasPreservedFp = frame.hasPreservedFP;

    // Apple ABI requires that the frame-pointer register is not changed by
    // leaf functions and properly updated by non-leaf functions. So, let's
    // make this register unavailable as it's just not safe to update it.
    if (hasPreservedFp || cc.environment.platformABI == PlatformABI.darwin) {
      makeUnavailable(RegGroup.gp, _kIdFp);
    }
    makeUnavailable(RegGroup.gp, A64Gp.kIdSp);
    makeUnavailable(RegGroup.gp, _kIdOs); // OS-specific use, usually TLS.
    makeUnavailableMasks([
      for (final group in raVirtGroups) frame.unavailableRegs(group),
    ]);

    this.sp = const A64Gp(A64Gp.kIdSp, 64);
    this.fp = const A64Gp(_kIdFp, 64);
  }

  @override
  void onDone() {}

  @override
  AsmJitError buildCfgNodes() => A64RACFGBuilder(this).run();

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
            if (op is A64Mem && op.regHome) {
              final virtIndex = op.base!.id - Globals.kMinVirtId;
              if (virtIndex < 0 || virtIndex >= virtCount) {
                return AsmJitError.invalidVirtId;
              }

              final virtReg = cc.virtRegs[virtIndex];
              final workReg = virtReg.workReg as RAWorkReg;

              final slot = workReg.stackSlot!;
              final offset = slot.offset;

              operands[i] = A64Mem.raw(
                base: A64Gp(slot.baseRegId, 64),
                index: op.index,
                displacement: op.displacement + offset,
                shift: op.shift,
                addrMode: op.addrMode,
                size: op.size,
                extend: op.extend,
                label: op.label,
              );
            }
          }

          // Rewrite `load_address_of()` construct.
          if (inst.instId == A64InstId.kAdr &&
              operands.length == 2 &&
              operands[1] is A64Mem) {
            final mem = operands[1] as A64Mem;
            final offset = mem.displacement;

            if (mem.base == null && mem.index == null && mem.label == null) {
              inst.instId = A64InstId.kMov;
              operands[1] = Imm(offset);
            } else if (mem.label == null) {
              if (mem.index != null) return AsmJitError.invalidAddressIndex;

              final dst = A64Gp((operands[0] as A64Gp).id, 64);
              final base = A64Gp(mem.base!.id, 64);

              final arithInst = offset < 0 ? A64InstId.kSub : A64InstId.kAdd;
              final absOffset = offset < 0 ? -offset : offset;

              inst.instId = arithInst;
              operands[1] = base;
              operands.add(Imm(absOffset));

              // Use two operations if the offset cannot be encoded with
              // ADD/SUB.
              if (absOffset > 0xFFF && (absOffset & ~0xFFF000) != 0) {
                if (absOffset <= 0xFFFFFF) {
                  cc.setCursor(inst.prev);
                  cc.inst(arithInst, [dst, base, Imm(absOffset & 0xFFF)]);

                  operands[1] = dst;
                  operands[2] = Imm(absOffset & 0xFFF000);
                } else {
                  cc.setCursor(inst.prev);
                  cc.inst(A64InstId.kMov, [operands[0], Imm(absOffset)]);

                  operands[1] = base;
                  operands[2] = dst;
                }
              }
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
      func!.frame.addDirtyRegs(RegGroup.gp, 1 << _kIdLr);
    }

    return super.updateStackFrame();
  }

  @override
  AsmJitError emitProlog(FuncFrame frame) =>
      A64EmitHelper(cc).emitProlog(frame);

  @override
  AsmJitError emitEpilog(FuncFrame frame) =>
      A64EmitHelper(cc).emitEpilog(frame);

  @override
  BaseReg makeReg(RegType type, int physId) => a64RegOf(type, physId);

  @override
  BaseMem makeRegHomeMem(int virtId, int size) =>
      A64Mem.raw(base: A64Gp(virtId, 64), size: size, regHome: true);

  MemOperand _regHomeOf(RAWorkReg workReg) {
    getOrCreateStackSlot(workReg);
    return MemOperand(RegType.gp64, workReg.virtId, regHome: true);
  }

  @override
  AsmJitError emitMove(RAWorkReg workReg, int dstPhysId, int srcPhysId) {
    final dst = RegOperand(workReg.type, dstPhysId);
    final src = RegOperand(workReg.type, srcPhysId);
    return emitHelperA64.emitRegMove(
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
    return emitHelperA64.emitRegMove(
        dstReg, srcMem, workReg.typeId, raComment('<LOAD> ', workReg));
  }

  @override
  AsmJitError emitSave(RAWorkReg workReg, int srcPhysId) {
    final dstMem = _regHomeOf(workReg);
    final srcReg = RegOperand(workReg.type, srcPhysId);
    return emitHelperA64.emitRegMove(
        dstMem, srcReg, workReg.typeId, raComment('<SAVE> ', workReg));
  }

  @override
  AsmJitError emitJump(Label label) {
    cc.inst(A64InstId.kB, [LabelOp(label)], type: NodeType.jump);
    return AsmJitError.ok;
  }

  @override
  AsmJitError emitPreCall(InvokeNode invokeNode) => AsmJitError.ok;
}

/// `Gp::kIdFp`.
const int _kIdFp = 29;

/// `Gp::kIdLr`.
const int _kIdLr = 30;

/// `Gp::kIdOs`: x18, the platform register.
const int _kIdOs = 18;
