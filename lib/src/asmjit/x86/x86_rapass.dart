// Port of asmjit/x86/x86rapass_p.h and x86rapass.cpp: the x86 register
// allocation pass (`X86RAPass`) and its CFG builder (`RACFGBuilder`).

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
import 'x86.dart';
import 'x86_emit_helper.dart';
import '../runtime/cpuinfo.dart' show X86Feature;
import 'x86_emitter.dart';
import 'x86_inst_db.g.dart';
import 'x86_opcode.dart';
import 'x86_operands.dart';
import 'x86_rw_info.dart';
import 'x86_simd.dart';

// x86::X86RAPass - Utilities
// ==========================

/// `ra_imm_mask_from_size()`.
int _raImmMaskFromSize(int size) => switch (size) {
      1 => 0xFF,
      2 => 0xFFFF,
      4 => 0xFFFFFFFF,
      8 => -1,
      _ => 0,
    };

/// `ra_consecutive_lead_count_to_reg_mask_filter`.
const List<int> _raConsecutiveLeadCountToRegMaskFilter = [
  0xFFFFFFFF, // [0] No consecutive.
  0x00000000, // [1] Invalid, never used.
  0x55555555, // [2] Even registers.
  0x00000000, // [3] Invalid, never used.
  0x11111111, // [4] Every fourth register.
];

/// `ra_use_out_flags_from_rw_flags()`.
int _raUseOutFlagsFromRWFlags(int rwFlags) {
  const map = [
    RATiedFlags.kNone,
    RATiedFlags.kRead | RATiedFlags.kUse, // kRead
    RATiedFlags.kWrite | RATiedFlags.kOut, // kWrite
    RATiedFlags.kRW | RATiedFlags.kUse, // kRW
    RATiedFlags.kNone,
    // kRead | kRegMem
    RATiedFlags.kRead | RATiedFlags.kUse | RATiedFlags.kUseRM,
    // kWrite | kRegMem
    RATiedFlags.kWrite | RATiedFlags.kOut | RATiedFlags.kOutRM,
    // kRW | kRegMem
    RATiedFlags.kRW | RATiedFlags.kUse | RATiedFlags.kUseRM,
  ];
  return map[rwFlags & (OpRWFlags.kRW | OpRWFlags.kRegMem)];
}

/// `ra_reg_rw_flags()`.
int _raRegRWFlags(int flags) => _raUseOutFlagsFromRWFlags(flags);

/// `ra_mem_base_rw_flags()`.
int _raMemBaseRWFlags(int flags) => _raUseOutFlagsFromRWFlags(
    (flags >> _ctz(OpRWFlags.kMemBaseRW)) & OpRWFlags.kRW);

/// `ra_mem_index_rw_flags()`.
int _raMemIndexRWFlags(int flags) => _raUseOutFlagsFromRWFlags(
    (flags >> _ctz(OpRWFlags.kMemIndexRW)) & OpRWFlags.kRW);

/// The index of the lowest set bit of [v] (not 0).
int _ctz(int v) {
  return (v & -v).bitLength - 1;
}

/// The rewrite index of the register (or memory base) of operand
/// [opIndex] (`_get_rewrite_index(&op._base_id)`): the rewrite array starts
/// at the extra register (2 words) followed by the operands (4 words each).
int x86RewriteIndexOfBase(int opIndex) => 2 + opIndex * 4 + 1;

/// The rewrite index of the memory index of operand [opIndex]
/// (`_get_rewrite_index(&mem._data[kDataMemIndexId])`).
int x86RewriteIndexOfIndex(int opIndex) => 2 + opIndex * 4 + 2;

/// The rewrite index of the extra register (`&extra_reg()._id`).
const int kX86RewriteIndexOfExtraReg = 1;

/// `InstNode::_rewrite_id_at_index()` for x86 operands.
void x86RewriteIdAtIndex(InstNode inst, int index, int id) {
  if (index == kX86RewriteIndexOfExtraReg) {
    inst.extraReg = inst.extraReg!.toPhys(id);
    return;
  }
  final opIndex = (index - 2) >> 2;
  final word = (index - 2) & 3;
  final op = inst.operands[opIndex];
  if (op is BaseReg) {
    inst.operands[opIndex] = op.toPhys(id);
  } else if (op is X86Mem) {
    inst.operands[opIndex] = X86Mem(
      base: word == 1 ? op.base!.toPhys(id) : op.base,
      index: word == 2 ? op.index!.toPhys(id) : op.index,
      scale: op.scale,
      displacement: op.displacement,
      size: op.size,
      segment: op.segment,
      label: op.label,
      broadcast: op.broadcast,
      addrType: op.addrType,
      regHome: op.regHome,
    );
  } else {
    throw AsmJitException(AsmJitError.invalidState, 'rewrite of $op');
  }
}

/// The x86 CPU feature id of the `rm_feature` name of the RW information.
int _rmFeatureId(String name) => switch (name) {
      'AVX512_BW' => X86Feature.kAVX512_BW,
      'AVX512_F' => X86Feature.kAVX512_F,
      'SSE4_1' => X86Feature.kSSE4_1,
      _ => throw StateError('unknown rm feature $name'),
    };

// x86::RACFGBuilder
// =================

/// `x86::RACFGBuilder`.
class X86RACFGBuilder extends RACFGBuilderT {
  final bool _is64Bit;

  X86RACFGBuilder(X86RAPass pass)
      : _is64Bit = pass.registerSize == 8,
        super(pass);

  X86RAPass get x86Pass => pass as X86RAPass;

  X86EmitHelperInstructionIds get ids => x86Pass.emitHelperX86.ids;

  /// `cc().zsp()`.
  X86Gp get _zsp => _is64Bit ? X86Gp.rsp : X86Gp.esp;

  RAWorkReg _workRegOf(int virtId) =>
      pass.virtIndexAsWorkReg(virtId - Globals.kMinVirtId);

  bool _isVirtId(int id) => id >= Globals.kMinVirtId;

  void _emit(int instId, List<Operand> ops) => cc.inst(instId, ops);

  // x86::RACFGBuilder - OnInst
  // ==========================

  /// The RW information of the instruction being processed (reused, see
  /// [InstRWInfo.reset]).
  final InstRWInfo _rwInfo = InstRWInfo();

  @override
  int onInstruction(InstNode inst, RAInstBuilder ib) {
    final instId = inst.instId;
    final rwInfo = _rwInfo..reset();
    var cf = InstControlFlow.kRegular;

    if (instId >= 0 && instId < kX86InstDb.length) {
      final operands = inst.operands;
      if (!x86QueryRWInfo(_is64Bit, instId, operands, rwInfo,
          options: inst.options, extraReg: inst.extraReg)) {
        BaseRAPass.propagate(AsmJitError.invalidInstruction);
      }

      final dbFlags = kX86InstDb[instId].dbFlags;
      var hasGpbHiConstraint = false;
      var singleRegOps = 0;

      // Copy instruction RW flags to instruction builder except kMovOp,
      // which is propagated manually later.
      ib.addInstRWFlags(rwInfo.instFlags & ~InstRWFlags.kMovOp);

      // Mask of all operand types used by the instruction - can be used as
      // an optimization later.
      var hasRegOperand = false;

      if (operands.isNotEmpty) {
        // The mask is for all registers, but we are mostly interested in
        // AVX-512 registers at the moment. The mask will be combined with all
        // available registers of the Compiler at the end so we it never use
        // more registers than available.
        var instructionAllowedRegs = 0xFFFFFFFF;

        var consecutiveOffset = 0;
        var consecutiveLeadId = kBadWorkId;
        RAWorkReg? consecutiveParent;

        if ((dbFlags & X86InstDbFlags.kEvex) != 0) {
          // EVEX instruction and VEX instructions that can be encoded with
          // EVEX have the possibility to use 32 SIMD registers
          // (XMM/YMM/ZMM).
          if ((dbFlags & X86InstDbFlags.kVex) != 0 &&
              (dbFlags & X86InstDbFlags.kEvexCompat) == 0) {
            if ((dbFlags & X86InstDbFlags.kEvexKReg) != 0) {
              // EVEX encodable only if the first operand is K register
              // (compare instructions).
              if (operands[0] is! X86KReg) instructionAllowedRegs = 0xFFFF;
            } else if ((dbFlags & X86InstDbFlags.kEvexTwoOp) != 0) {
              // EVEX encodable only if the instruction has two operands
              // (gather instructions).
              if (operands.length != 2) instructionAllowedRegs = 0xFFFF;
            } else {
              instructionAllowedRegs = 0xFFFF;
            }
          }
        } else if ((dbFlags & X86InstDbFlags.kEvexTransformable) != 0) {
          ib.addAggregatedFlags(RATiedFlags.kInst_IsTransformable);
        } else {
          // Not EVEX, restrict everything to [0-15] registers.
          instructionAllowedRegs = 0xFFFF;
        }

        for (var i = 0; i < operands.length; i++) {
          final op = operands[i];
          final opRwInfo = rwInfo.operand(i);

          if (op is BaseReg) {
            hasRegOperand = true;

            // Register Operand
            // ----------------
            final reg = op;

            var flags = _raRegRWFlags(opRwInfo.opFlags);
            var allowedRegs = instructionAllowedRegs;

            if (opRwInfo.isUnique) flags |= RATiedFlags.kUnique;

            // X86-specific constraints related to LO|HI general purpose
            // registers. This is only required when the register is part of
            // the encoding. If the register is fixed we won't restrict
            // anything as it doesn't restrict encoding of other registers.
            if (reg is X86Gp &&
                reg.size == 1 &&
                !opRwInfo.hasOpFlag(OpRWFlags.kRegPhysId)) {
              flags |= RATiedFlags.kX86_Gpb;
              if (!_is64Bit) {
                // Restrict to first four - AL|AH|BL|BH|CL|CH|DL|DH. In
                // 32-bit mode it's not possible to access SIL|DIL, etc, so
                // this is just enough.
                allowedRegs = 0x0F;
              } else {
                // If we encountered GPB-HI register the situation is much
                // more complicated than in 32-bit mode. We need to patch all
                // registers to not use ID higher than 7 and all GPB-LO
                // registers to not use index higher than 3. Instead of doing
                // the patching here we just set a flag and will do it later,
                // to not complicate this loop.
                if (reg.isHighByte) {
                  hasGpbHiConstraint = true;
                  allowedRegs = 0x0F;
                }
              }
            }

            if (_isVirtId(reg.id)) {
              final workReg = _workRegOf(reg.id);

              // Use RW instead of Write in case that not the whole register
              // is overwritten. This is important for liveness as we cannot
              // kill a register that will be used. For example `mov al,
              // 0xFF` is not a write-only operation if user allocated the
              // whole `rax` register.
              if ((flags & RATiedFlags.kRW) == RATiedFlags.kWrite) {
                if (workReg.regByteMask &
                        ~(opRwInfo.writeByteMask | opRwInfo.extendByteMask) !=
                    0) {
                  // Not write-only operation.
                  flags = (flags & ~RATiedFlags.kOut) |
                      (RATiedFlags.kRead | RATiedFlags.kUse);
                }
              }

              // Do not use RegMem flag if changing Reg to Mem requires a CPU
              // feature that is not available.
              if (rwInfo.rmFeature.isNotEmpty &&
                  (flags & (RATiedFlags.kUseRM | RATiedFlags.kOutRM)) != 0) {
                if (!cc.cpuFeatures.has(_rmFeatureId(rwInfo.rmFeature))) {
                  flags &= ~(RATiedFlags.kUseRM | RATiedFlags.kOutRM);
                }
              }

              final group = workReg.group;
              var useRegs = pass.availableRegs[group] & allowedRegs;
              var outRegs = useRegs;

              var useId = kRegIdBad;
              var outId = kRegIdBad;

              var useRewriteMask = 0;
              var outRewriteMask = 0;

              if (opRwInfo.consecutiveLeadCount != 0) {
                // There must be a single consecutive register lead,
                // otherwise the RW data is invalid.
                if (consecutiveLeadId != kBadWorkId) {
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
                consecutiveLeadId = workReg.workId;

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
                useRewriteMask = 1 << x86RewriteIndexOfBase(i);
                if (opRwInfo.hasOpFlag(OpRWFlags.kRegPhysId)) {
                  useId = opRwInfo.physId;
                  flags |= RATiedFlags.kUseFixed;
                } else if (opRwInfo.hasOpFlag(OpRWFlags.kConsecutive)) {
                  if (consecutiveLeadId == kBadWorkId) {
                    BaseRAPass.propagate(AsmJitError.invalidState);
                  }
                  if (consecutiveLeadId == workReg.workId) {
                    BaseRAPass.propagate(AsmJitError.overlappedRegs);
                  }
                  flags |= RATiedFlags.kUseConsecutive |
                      RATiedReg.consecutiveDataToFlags(++consecutiveOffset);
                }
              } else {
                outRewriteMask = 1 << x86RewriteIndexOfBase(i);
                if (opRwInfo.hasOpFlag(OpRWFlags.kRegPhysId)) {
                  outId = opRwInfo.physId;
                  flags |= RATiedFlags.kOutFixed;
                } else if (opRwInfo.hasOpFlag(OpRWFlags.kConsecutive)) {
                  if (consecutiveLeadId == kBadWorkId) {
                    BaseRAPass.propagate(AsmJitError.invalidState);
                  }
                  if (consecutiveLeadId == workReg.workId) {
                    BaseRAPass.propagate(AsmJitError.overlappedRegs);
                  }
                  flags |= RATiedFlags.kOutConsecutive |
                      RATiedReg.consecutiveDataToFlags(++consecutiveOffset);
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
          } else if (op is BaseMem) {
            // Memory Operand
            // --------------
            final mem = op;
            ib.addForbiddenFlags(RATiedFlags.kUseRM | RATiedFlags.kOutRM);

            if (mem is X86Mem && mem.regHome) {
              final workReg = _workRegOf(mem.base!.id);
              pass.getOrCreateStackSlot(workReg);
            } else if (mem.base != null) {
              final base = mem.base!;
              if (_isVirtId(base.id)) {
                final workReg = _workRegOf(base.id);

                var flags = _raMemBaseRWFlags(opRwInfo.opFlags);
                final group = workReg.group;
                final inOutRegs = pass.availableRegs[group];

                var useId = kRegIdBad;
                var outId = kRegIdBad;

                var useRewriteMask = 0;
                var outRewriteMask = 0;

                if ((flags & RATiedFlags.kUse) != 0) {
                  useRewriteMask = 1 << x86RewriteIndexOfBase(i);
                  if (opRwInfo.hasOpFlag(OpRWFlags.kMemPhysId)) {
                    useId = opRwInfo.physId;
                    flags |= RATiedFlags.kUseFixed;
                  }
                } else {
                  outRewriteMask = 1 << x86RewriteIndexOfBase(i);
                  if (opRwInfo.hasOpFlag(OpRWFlags.kMemPhysId)) {
                    outId = opRwInfo.physId;
                    flags |= RATiedFlags.kOutFixed;
                  }
                }

                BaseRAPass.propagate(ib.add(workReg, flags, inOutRegs, useId,
                    useRewriteMask, inOutRegs, outId, outRewriteMask));
              }
            }

            if (mem.index != null) {
              final index = mem.index!;
              if (_isVirtId(index.id)) {
                final workReg = _workRegOf(index.id);

                final flags = _raMemIndexRWFlags(opRwInfo.opFlags);
                final group = workReg.group;
                final inOutRegs =
                    pass.availableRegs[group] & instructionAllowedRegs;

                // Index registers have never fixed id on X86/x64.
                const useId = kRegIdBad;
                const outId = kRegIdBad;

                var useRewriteMask = 0;
                var outRewriteMask = 0;

                if ((flags & RATiedFlags.kUse) != 0) {
                  useRewriteMask = 1 << x86RewriteIndexOfIndex(i);
                } else {
                  outRewriteMask = 1 << x86RewriteIndexOfIndex(i);
                }

                BaseRAPass.propagate(ib.add(
                    workReg,
                    RATiedFlags.kUse | RATiedFlags.kRead,
                    inOutRegs,
                    useId,
                    useRewriteMask,
                    inOutRegs,
                    outId,
                    outRewriteMask));
              }
            }
          }
        }
      }

      // Handle extra operand (either REP {cx|ecx|rcx} or AVX-512 {k}
      // selector).
      final extraReg = inst.extraReg;
      if (extraReg != null) {
        if (_isVirtId(extraReg.id)) {
          final workReg = _workRegOf(extraReg.id);

          final group = workReg.group;
          final inOutRegs = pass.availableRegs[group];
          const rewriteMask = 1 << kX86RewriteIndexOfExtraReg;

          if (group == RegGroup.mask) {
            // AVX-512 mask selector {k} register - read-only, allocable to
            // any register except {k0}.
            BaseRAPass.propagate(ib.add(
                workReg,
                RATiedFlags.kUse | RATiedFlags.kRead,
                inOutRegs,
                kRegIdBad,
                rewriteMask,
                inOutRegs,
                kRegIdBad,
                0));
            singleRegOps = 0;
          } else {
            // REP {cx|ecx|rcx} register - read & write, allocable to
            // {cx|ecx|rcx} only.
            BaseRAPass.propagate(ib.add(
                workReg,
                RATiedFlags.kUse | RATiedFlags.kRW,
                inOutRegs,
                X86Gp.rcx.id,
                rewriteMask,
                inOutRegs,
                kRegIdBad,
                0));
          }
        } else {
          final group = extraReg.group;
          if (group == RegGroup.mask && extraReg.id != 0) {
            singleRegOps = 0;
          }
        }
      }

      // If this instruction has move semantics then check whether it could
      // be eliminated if all virtual registers are allocated into the same
      // register. Take into account the virtual size of the destination
      // register as that's more important than a physical register size in
      // this case.
      if (rwInfo.hasInstFlag(InstRWFlags.kMovOp) &&
          inst.extraReg == null &&
          hasRegOperand) {
        // AVX+ move instructions have 3 operand form - the first two
        // operands must be the same to guarantee move semantics.
        if (operands.length == 2 ||
            (operands.length == 3 && operands[0] == operands[1])) {
          final first = operands.first;
          if (first is BaseReg && _isVirtId(first.id)) {
            final virtReg = cc.virtRegById(first.id)!;
            final opRwInfo = rwInfo.operand(0);
            final remainingByteMask =
                (virtReg.workReg as RAWorkReg).regByteMask &
                    ~opRwInfo.writeByteMask;
            if (remainingByteMask == 0 ||
                (remainingByteMask & opRwInfo.extendByteMask) == 0) {
              ib.addInstRWFlags(InstRWFlags.kMovOp);
            }
          }
        }
      }

      // Handle X86 constraints.
      if (hasGpbHiConstraint) {
        for (final tiedReg in ib.tiedRegs) {
          final filter = tiedReg.hasFlag(RATiedFlags.kX86_Gpb) ? 0x0F : 0xFF;
          tiedReg.useRegMask &= filter;
          tiedReg.outRegMask &= filter;
        }
      }

      if (ib.tiedRegCount == 1) {
        // Handle special cases of some instructions where all operands share
        // the same register. In such case the single operand becomes
        // read-only or write-only.
        var sameRegHint = InstSameRegHint.kNone;
        if (singleRegOps == operands.length) {
          sameRegHint = x86InstSameRegHint(instId);
        } else if (operands.length == 2 && operands[1] is Imm) {
          // Handle some tricks used by X86 asm.
          // `operands[0].as<Reg>().size()`: the size in the signature of the
          // operand (a register or a memory operand).
          final op0 = operands[0];
          final regSize = op0 is BaseReg
              ? op0.size
              : op0 is BaseMem
                  ? op0.size
                  : 0;
          final imm = operands[1] as Imm;

          final workReg = ib[0].workReg;
          final workRegSize = workReg.type.sizeInBytes;

          final id = inst.instId;
          var fallthrough = false;
          if (id == X86InstId.kOr) {
            // Sets the value of the destination register to -1, previous
            // content unused.
            if (regSize >= 4 || regSize >= workRegSize) {
              if (imm.value == -1 || imm.value == _raImmMaskFromSize(regSize)) {
                sameRegHint = InstSameRegHint.kWO;
              }
            }
            fallthrough = true;
          }
          if (fallthrough ||
              id == X86InstId.kAdd ||
              id == X86InstId.kAnd ||
              id == X86InstId.kRol ||
              id == X86InstId.kRor ||
              id == X86InstId.kSar ||
              id == X86InstId.kShl ||
              id == X86InstId.kShr ||
              id == X86InstId.kSub ||
              id == X86InstId.kXor) {
            // Updates [E|R]FLAGS without changing the content.
            if (regSize != 4 || regSize >= workRegSize) {
              if (imm.value == 0) sameRegHint = InstSameRegHint.kRO;
            }
          }
        } else if (operands.length == 4 && operands[3] is Imm) {
          final imm = operands[3] as Imm;

          switch (inst.instId) {
            case X86InstId.kVpternlogd:
            case X86InstId.kVpternlogq:
              final predicate = imm.value & 0xFF;
              if (predicate == 0x00 || predicate == 0xFF) {
                ib[0].makeWriteOnly();
              }
          }
        }

        switch (sameRegHint) {
          case InstSameRegHint.kNone:
            break;
          case InstSameRegHint.kRO:
            ib[0].makeReadOnly();
          case InstSameRegHint.kWO:
            ib[0].makeWriteOnly();
        }
      }

      cf = x86InstControlFlow(instId);
    }

    return cf;
  }

  // x86::RACFGBuilder - OnInvoke
  // ============================

  @override
  AsmJitError onBeforeInvoke(InvokeNode invokeNode) {
    final fd = invokeNode.detail;
    final argCount = invokeNode.argCount;

    cc.setCursor(invokeNode.prev);
    final nativeRegType = _is64Bit ? RegType.gp64 : RegType.gp32;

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

            if (arg.isIndirect) {
              if (reg.isGp) {
                if (reg.type != nativeRegType) {
                  return AsmJitError.invalidAssignment;
                }
                // It's considered allocated if this is an indirect argument
                // and the user used GP.
                continue;
              }

              final indirectReg = _moveVecToPtr(invokeNode, arg, reg);
              invokeNode.setArgValue(argIndex, valueIndex, indirectReg);
            } else {
              if (regGroup != argGroup) {
                // TODO: Conversion is not supported.
                return AsmJitError.invalidAssignment;
              }
            }
          } else {
            if (arg.isIndirect) {
              if (reg.isGp) {
                if (reg.type != nativeRegType) {
                  return AsmJitError.invalidAssignment;
                }

                final err = _moveRegToStackArg(invokeNode, arg, reg);
                if (err != AsmJitError.ok) return err;
                continue;
              }

              final indirectReg = _moveVecToPtr(invokeNode, arg, reg);
              final err = _moveRegToStackArg(invokeNode, arg, indirectReg);
              if (err != AsmJitError.ok) return err;
            } else {
              final err = _moveRegToStackArg(invokeNode, arg, reg);
              if (err != AsmJitError.ok) return err;
            }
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
    if (fd.hasFlag(CallConvFlags.kCalleePopsStack) && fd.argStackSize != 0) {
      _emit(X86InstId.kSub, [_zsp, Imm(fd.argStackSize)]);
    }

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
            if (ret.fullRegType == RegType.x86St) {
              if (workReg.group != RegGroup.vec) {
                return AsmJitError.invalidAssignment;
              }

              final dst = x86RegOf(workReg.type, workReg.virtId);

              var typeId = workReg.typeId.scalarType;
              if (ret.hasTypeId) typeId = ret.typeId;

              switch (typeId) {
                case TypeId.float32:
                  final mem =
                      (pass.useTemporaryMem(4, 4) as X86Mem).withSize(4);
                  _emit(X86InstId.kFstp, [mem]);
                  _emit(ids.movss, [dst, mem]);
                case TypeId.float64:
                  final mem =
                      (pass.useTemporaryMem(8, 4) as X86Mem).withSize(8);
                  _emit(X86InstId.kFstp, [mem]);
                  _emit(ids.movsd, [dst, mem]);
                default:
                  return AsmJitError.invalidAssignment;
              }
            } else {
              final regGroup = workReg.group;
              final retGroup = RegUtils.groupOf(ret.fullRegType);

              if (regGroup != retGroup) {
                // TODO: Conversion is not supported.
                return AsmJitError.invalidAssignment;
              }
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

      // Not handled here...
      final op = invokeNode.ret(retIndex);
      if (ret.fullRegType == RegType.x86St) continue;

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
      ib.clobbered[group] =
          ((1 << count) - 1) & ~fd.preservedRegs(group) & 0xFFFFFFFF;
    }

    return AsmJitError.ok;
  }

  /// New virtual GP register of [typeId] with the weight of call arguments
  /// (`_new_reg()` + `set_weight(kCallArgWeight)`).
  X86Gp _newCallArgReg(TypeId typeId) {
    final is64 = typeId.sizeInBytes == 8;
    final vr = cc.newVirtReg(
        typeId,
        OperandSignature.fromRegTypeAndGroup(
            is64 ? RegType.gp64 : RegType.gp32, RegGroup.gp));
    vr.setWeight(BaseRAPass.kCallArgWeight);
    return is64 ? X86Gp.r64(vr.id) : X86Gp.r32(vr.id);
  }

  // x86::RACFGBuilder - MoveVecToPtr
  // ================================

  X86Gp _moveVecToPtr(InvokeNode invokeNode, FuncValue arg, BaseReg src) {
    assert(arg.isReg);

    var argSize = arg.typeId.sizeInBytes;
    if (argSize == 0) BaseRAPass.propagate(AsmJitError.invalidState);
    if (argSize < 16) argSize = 16;

    final fd = invokeNode.detail;
    final argStackOffset = (fd.argStackSize + argSize - 1) & ~(argSize - 1);
    funcNode.frame.updateCallStackAlignment(argSize);
    fd.setArgStackSize(argStackOffset + argSize);

    final BaseReg vecReg = argSize >= 64
        ? X86Zmm(src.id)
        : argSize >= 32
            ? X86Ymm(src.id)
            : X86Xmm(src.id);
    final vecPtr = X86Mem(base: _zsp, displacement: argStackOffset);

    var vecMovInstId = ids.movaps;
    if (argSize > 16) vecMovInstId = X86InstId.kVmovaps;

    final out = _newCallArgReg(_is64Bit ? TypeId.uint64 : TypeId.uint32);

    _emit(X86InstId.kLea, [out, vecPtr]);
    _emit(vecMovInstId, [X86Mem(base: out), vecReg]);

    if (arg.isStack) {
      final stackPtr = X86Mem(base: _zsp, displacement: arg.stackOffset);
      _emit(X86InstId.kMov, [stackPtr, out]);
    }

    return out;
  }

  // x86::RACFGBuilder - Move Imm to Reg Arg
  // =======================================

  X86Gp _moveImmToRegArg(InvokeNode invokeNode, FuncValue arg, Imm imm) {
    assert(arg.isReg);

    var value = imm.value;
    var regTypeId = TypeId.uint32;

    switch (arg.typeId) {
      case TypeId.int8:
        value = value.toSigned(8) & 0xFFFFFFFF;
      case TypeId.uint8:
        value = value & 0xFF;
      case TypeId.int16:
        value = value.toSigned(16) & 0xFFFFFFFF;
      case TypeId.uint16:
        value = value & 0xFFFF;
      case TypeId.int32:
      case TypeId.uint32:
        value = value & 0xFFFFFFFF;
      case TypeId.int64:
      case TypeId.uint64:
        // Moving to GPD automatically zero extends in 64-bit mode.
        if (value >= 0 && value <= 0xFFFFFFFF) break;
        regTypeId = TypeId.uint64;
      default:
        BaseRAPass.propagate(AsmJitError.invalidAssignment);
    }

    final out = _newCallArgReg(regTypeId);
    _emit(X86InstId.kMov, [out, Imm(value)]);
    return out;
  }

  // x86::RACFGBuilder - Move Imm to Stack Arg
  // =========================================

  AsmJitError _moveImmToStackArg(
      InvokeNode invokeNode, FuncValue arg, Imm imm) {
    assert(arg.isStack);

    var offset = arg.stackOffset;
    var size = 4;
    final values = <int>[];
    final value = imm.value;

    // One stack entry has the same size as the native register size. That
    // means that if we want to move a 32-bit integer on the stack in 64-bit
    // mode, we need to extend it to a 64-bit integer first. In 32-bit mode,
    // pushing a 64-bit on stack is done in two steps by pushing low and high
    // parts separately.
    switch (arg.typeId) {
      case TypeId.int8:
        values.add(value.toSigned(8) & 0xFFFFFFFF);
      case TypeId.uint8:
        values.add(value & 0xFF);
      case TypeId.int16:
        values.add(value.toSigned(16) & 0xFFFFFFFF);
      case TypeId.uint16:
        values.add(value & 0xFFFF);
      case TypeId.int32:
      case TypeId.uint32:
      case TypeId.float32:
        values.add(value & 0xFFFFFFFF);
      case TypeId.int64:
      case TypeId.uint64:
      case TypeId.float64:
      case TypeId.mmx32:
      case TypeId.mmx64:
        if (_is64Bit && value == value.toSigned(32)) {
          size = 8;
          values.add(value);
          break;
        }
        values
          ..add(value & 0xFFFFFFFF)
          ..add((value >>> 32) & 0xFFFFFFFF);
      default:
        return AsmJitError.invalidAssignment;
    }

    for (final v in values) {
      _emit(X86InstId.kMov,
          [X86Mem(base: _zsp, displacement: offset, size: size), Imm(v)]);
      offset += size;
    }

    return AsmJitError.ok;
  }

  // x86::RACFGBuilder - MoveRegToStackArg
  // =====================================

  AsmJitError _moveRegToStackArg(
      InvokeNode invokeNode, FuncValue arg, BaseReg reg) {
    assert(arg.isStack);

    final offset = arg.stackOffset;
    final id = reg.id;
    final vr = cc.virtRegById(id)!;
    final registerSize = _is64Bit ? 8 : 4;

    final dstTypeId = arg.typeId;
    final srcTypeId = vr.typeId;

    X86Mem at(int size, [int disp = 0]) =>
        X86Mem(base: _zsp, displacement: offset + disp, size: size);

    // ExtendMovGpD:
    AsmJitError extendMovGpD(int instId, X86Gp r1) {
      final r0 = X86Gp.r32(id);
      _emit(instId, [r0, r1]);
      _emit(X86InstId.kMov, [at(4), r0]);
      return AsmJitError.ok;
    }

    // ExtendMovGpDQ:
    AsmJitError extendMovGpDQ(X86Gp r0) {
      _emit(X86InstId.kMov, [at(4), r0]);
      _emit(X86InstId.kAnd, [at(4, 4), Imm(0)]);
      return AsmJitError.ok;
    }

    // ExtendMovGpXQ:
    AsmJitError extendMovGpXQ(int instId, X86Gp r1) {
      if (registerSize == 8) {
        final r0 = X86Gp.r64(id);
        _emit(instId, [r0, r1]);
        _emit(X86InstId.kMov, [at(8), r0]);
        return AsmJitError.ok;
      } else {
        final r0 = X86Gp.r32(id);
        _emit(instId, [r0, r1]);
        return extendMovGpDQ(r0);
      }
    }

    AsmJitError movGpD() {
      _emit(X86InstId.kMov, [at(4), X86Gp.r32(id)]);
      return AsmJitError.ok;
    }

    AsmJitError movGpQ() {
      _emit(X86InstId.kMov, [at(8), X86Gp.r64(id)]);
      return AsmJitError.ok;
    }

    AsmJitError movMmD() {
      _emit(ids.movd, [at(4), X86Mm(id)]);
      return AsmJitError.ok;
    }

    AsmJitError movMmQ() {
      _emit(ids.movq, [at(8), X86Mm(id)]);
      return AsmJitError.ok;
    }

    AsmJitError movXmmD() {
      _emit(ids.movss, [at(4), X86Xmm(id)]);
      return AsmJitError.ok;
    }

    AsmJitError movXmmQ() {
      _emit(ids.movlps, [at(8), X86Xmm(id)]);
      return AsmJitError.ok;
    }

    bool isGp8(TypeId t) => t == TypeId.int8 || t == TypeId.uint8;
    bool isGp16(TypeId t) => t == TypeId.int16 || t == TypeId.uint16;
    bool isGp32(TypeId t) => t == TypeId.int32 || t == TypeId.uint32;
    bool isGp64(TypeId t) => t == TypeId.int64 || t == TypeId.uint64;

    switch (dstTypeId) {
      case TypeId.int64:
      case TypeId.uint64:
        // Extend BYTE->QWORD (GP).
        if (isGp8(srcTypeId)) {
          return extendMovGpXQ(
              (dstTypeId == TypeId.int64 && srcTypeId == TypeId.int8)
                  ? X86InstId.kMovsx
                  : X86InstId.kMovzx,
              X86Gp.r8(id));
        }

        // Extend WORD->QWORD (GP).
        if (isGp16(srcTypeId)) {
          return extendMovGpXQ(
              (dstTypeId == TypeId.int64 && srcTypeId == TypeId.int16)
                  ? X86InstId.kMovsx
                  : X86InstId.kMovzx,
              X86Gp.r16(id));
        }

        // Extend DWORD->QWORD (GP).
        if (isGp32(srcTypeId)) {
          if (dstTypeId == TypeId.int64 && srcTypeId == TypeId.int32) {
            return extendMovGpXQ(X86InstId.kMovsxd, X86Gp.r32(id));
          } else {
            // ZeroExtendGpDQ:
            return extendMovGpDQ(X86Gp.r32(id));
          }
        }

        // Move QWORD (GP).
        if (isGp64(srcTypeId)) return movGpQ();
        if (srcTypeId.isMmx) return movMmQ();
        if (srcTypeId.isVec) return movXmmQ();

      case TypeId.int32:
      case TypeId.uint32:
      case TypeId.int16:
      case TypeId.uint16:
      case TypeId.int8:
      case TypeId.uint8:
        if (dstTypeId != TypeId.int8 && dstTypeId != TypeId.uint8) {
          final isDstSigned =
              dstTypeId == TypeId.int16 || dstTypeId == TypeId.int32;
          final isSrcSigned =
              srcTypeId == TypeId.int8 || srcTypeId == TypeId.int16;

          // DWORD <- WORD (Zero|Sign Extend).
          if (isGp16(srcTypeId)) {
            return extendMovGpD(
                isDstSigned && isSrcSigned
                    ? X86InstId.kMovsx
                    : X86InstId.kMovzx,
                X86Gp.r16(id));
          }

          // DWORD <- BYTE (Zero|Sign Extend).
          if (isGp8(srcTypeId)) {
            return extendMovGpD(
                isDstSigned && isSrcSigned
                    ? X86InstId.kMovsx
                    : X86InstId.kMovzx,
                X86Gp.r8(id));
          }
        }

        if (srcTypeId.isInt) return movGpD();
        if (srcTypeId.isMmx) return movMmD();
        if (srcTypeId.isVec) return movXmmD();

      case TypeId.mmx32:
      case TypeId.mmx64:
        // Extend BYTE->QWORD (GP).
        if (isGp8(srcTypeId)) {
          return extendMovGpXQ(X86InstId.kMovzx, X86Gp.r8(id));
        }

        // Extend WORD->QWORD (GP).
        if (isGp16(srcTypeId)) {
          return extendMovGpXQ(X86InstId.kMovzx, X86Gp.r16(id));
        }

        // Upstream jumps to ExtendMovGpDQ with `r0` unset, which cannot be
        // emitted (`mov [mem], <none>`).
        if (isGp32(srcTypeId)) return AsmJitError.invalidAssignment;
        if (isGp64(srcTypeId)) return movGpQ();
        if (srcTypeId.isMmx) return movMmQ();
        if (srcTypeId.isVec) return movXmmQ();

      case TypeId.float32:
      case TypeId.float32x1:
        if (srcTypeId.isVec) return movXmmD();

      case TypeId.float64:
      case TypeId.float64x1:
        if (srcTypeId.isVec) return movXmmQ();

      default:
        if (dstTypeId.isVec && reg.isVec) {
          final size = dstTypeId.sizeInBytes;
          final vecMovInstId = ids.movaps;
          final BaseReg r0;
          if (dstTypeId.isVec128) {
            r0 = X86Xmm(id);
          } else if (dstTypeId.isVec256) {
            r0 = X86Ymm(id);
          } else if (dstTypeId.isVec512) {
            r0 = X86Zmm(id);
          } else {
            break;
          }
          _emit(vecMovInstId, [at(size), r0]);
          return AsmJitError.ok;
        }
    }

    return AsmJitError.invalidAssignment;
  }

  // x86::RACFGBuilder - OnReg
  // =========================

  @override
  AsmJitError onBeforeRet(FuncRetNode funcRet) {
    final funcDetail = pass.func!.detail;
    final operands = funcRet.operands;

    cc.setCursor(funcRet.prev);

    for (var i = 0; i < operands.length; i++) {
      final op = operands[i];
      final ret = funcDetail.ret(i);

      if (op is! BaseReg) continue;

      if (ret.fullRegType == RegType.x86St) {
        final reg = op;

        if (_isVirtId(reg.id)) {
          final workReg = _workRegOf(reg.id);

          if (workReg.group != RegGroup.vec) {
            return AsmJitError.invalidAssignment;
          }

          final src = x86RegOf(workReg.type, workReg.virtId);

          var typeId = workReg.typeId.scalarType;
          if (ret.hasTypeId) typeId = ret.typeId;

          switch (typeId) {
            case TypeId.float32:
              final mem = (pass.useTemporaryMem(4, 4) as X86Mem).withSize(4);
              _emit(ids.movss, [mem, src]);
              _emit(X86InstId.kFld, [mem]);
            case TypeId.float64:
              final mem = (pass.useTemporaryMem(8, 4) as X86Mem).withSize(8);
              _emit(ids.movsd, [mem, src]);
              _emit(X86InstId.kFld, [mem]);
            default:
              return AsmJitError.invalidAssignment;
          }
        }
      }
    }

    return AsmJitError.ok;
  }

  @override
  AsmJitError onRet(FuncRetNode funcRet, RAInstBuilder ib) {
    final funcDetail = pass.func!.detail;
    final operands = funcRet.operands;

    for (var i = 0; i < operands.length; i++) {
      final op = operands[i];
      if (op.isNone) continue;

      final ret = funcDetail.ret(i);
      if (!ret.isReg) return AsmJitError.invalidAssignment;

      // Not handled here...
      if (ret.fullRegType == RegType.x86St) continue;

      if (op is BaseReg) {
        // Register return value.
        final reg = op;
        if (_isVirtId(reg.id)) {
          final workReg = _workRegOf(reg.id);

          final group = workReg.group;
          final inOutRegs = pass.availableRegs[group];
          final err = ib.add(workReg, RATiedFlags.kUse | RATiedFlags.kRead,
              inOutRegs, ret.regId, 0, inOutRegs, kRegIdBad, 0);
          if (err != AsmJitError.ok) return err;
        }
      } else {
        return AsmJitError.invalidAssignment;
      }
    }

    return AsmJitError.ok;
  }
}

// x86::X86RAPass
// ==============

/// `x86::X86RAPass`.
class X86RAPass extends BaseRAPass {
  late final X86EmitHelper emitHelperX86;

  X86RAPass(super.compiler) {
    emitHelperX86 = X86EmitHelper(compiler);
  }

  @override
  BaseEmitHelper get emitHelper => emitHelperX86;

  bool get isAvxEnabled => emitHelperX86.isAvxEnabled;
  bool get isAvx512Enabled => emitHelperX86.isAvx512Enabled;

  // x86::X86RAPass - OnInit & OnDone
  // ================================

  @override
  void onInit() {
    final arch = cc.arch;
    final baseRegCount = arch.is32Bit ? 8 : 16;
    var simdRegCount = baseRegCount;

    if (arch.is64Bit && func!.frame.isAvx512Enabled()) {
      simdRegCount = 32;
    }

    emitHelperX86.reset(X86EmitterTarget(cc as X86EmitterExplicit),
        func!.frame.isAvxEnabled(), func!.frame.isAvx512Enabled());
    archTraits = ArchTraits.forArch(arch);
    physRegCount.set(RegGroup.gp, baseRegCount);
    physRegCount.set(RegGroup.vec, simdRegCount);
    physRegCount.set(RegGroup.mask, 8);
    physRegCount.set(RegGroup.x86Mm, 8);
    buildPhysIndex();

    availableRegs[RegGroup.gp] = _lsbMask(physRegCount.get(RegGroup.gp));
    availableRegs[RegGroup.vec] = _lsbMask(physRegCount.get(RegGroup.vec));
    availableRegs[RegGroup.mask] =
        _lsbMask(physRegCount.get(RegGroup.mask)) ^ 1;
    availableRegs[RegGroup.x86Mm] = _lsbMask(physRegCount.get(RegGroup.x86Mm));

    scratchRegIndexes[0] = X86Gp.rcx.id;
    scratchRegIndexes[1] = baseRegCount - 1;

    final frame = func!.frame;

    // The architecture specific setup makes implicitly all registers
    // available. So make unavailable all registers that are special and
    // cannot be used in general.
    final hasFp = frame.hasPreservedFP;

    // ESP|RSP used as a stack-pointer (SP).
    makeUnavailable(RegGroup.gp, X86Gp.rsp.id);
    if (hasFp) {
      // EBP|RBP used as a frame-pointer (FP).
      makeUnavailable(RegGroup.gp, X86Gp.rbp.id);
    }
    makeUnavailableMasks([
      for (final group in raVirtGroups) frame.unavailableRegs(group),
    ]);

    this.sp = arch.is64Bit ? X86Gp.rsp : X86Gp.esp;
    this.fp = arch.is64Bit ? X86Gp.rbp : X86Gp.ebp;
  }

  static int _lsbMask(int n) => n >= 32 ? 0xFFFFFFFF : (1 << n) - 1;

  @override
  void onDone() {}

  // x86::X86RAPass - BuildCFG
  // =========================

  @override
  AsmJitError buildCfgNodes() => X86RACFGBuilder(this).run();

  // x86::X86RAPass - Rewrite
  // ========================

  /// `transform_vex_to_evex()`.
  static int transformVexToEvex(int instId) => switch (instId) {
        X86InstId.kVbroadcastf128 => X86InstId.kVbroadcastf32x4,
        X86InstId.kVbroadcasti128 => X86InstId.kVbroadcasti32x4,
        X86InstId.kVextractf128 => X86InstId.kVextractf32x4,
        X86InstId.kVextracti128 => X86InstId.kVextracti32x4,
        X86InstId.kVinsertf128 => X86InstId.kVinsertf32x4,
        X86InstId.kVinserti128 => X86InstId.kVinserti32x4,
        X86InstId.kVmovdqa => X86InstId.kVmovdqa32,
        X86InstId.kVmovdqu => X86InstId.kVmovdqu32,
        X86InstId.kVpand => X86InstId.kVpandd,
        X86InstId.kVpandn => X86InstId.kVpandnd,
        X86InstId.kVpor => X86InstId.kVpord,
        X86InstId.kVpxor => X86InstId.kVpxord,
        X86InstId.kVroundpd => X86InstId.kVrndscalepd,
        X86InstId.kVroundps => X86InstId.kVrndscaleps,
        X86InstId.kVroundsd => X86InstId.kVrndscalesd,
        X86InstId.kVroundss => X86InstId.kVrndscaless,
        // This should never happen as only transformable instructions
        // should go this path.
        _ => 0,
      };

  static X86Mem _withSize(X86Mem m, int size) => m.withSize(size);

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

            var combinedRegIds = 0;
            for (var i = 0; i < tiedCount; i++) {
              final tiedReg = tiedRegs[i];

              var useMask = tiedReg.useRewriteMask;
              if (useMask != 0) {
                final useId = tiedReg.useId;
                while (useMask != 0) {
                  final index = _ctz(useMask);
                  useMask &= useMask - 1;
                  x86RewriteIdAtIndex(inst, index, useId);
                }
                combinedRegIds |= useId;
              }

              var outMask = tiedReg.outRewriteMask;
              if (outMask != 0) {
                final outId = tiedReg.outId;
                while (outMask != 0) {
                  final index = _ctz(outMask);
                  outMask &= outMask - 1;
                  x86RewriteIdAtIndex(inst, index, outId);
                }
                combinedRegIds |= outId;
              }
            }

            // If one operand was rewritten from Reg to Mem, we have to ensure
            // that we are using the correct instruction.
            if (raInst.isRegToMemPatched) {
              switch (inst.instId) {
                case X86InstId.kKmovb:
                  if (operands[0] is X86Gp && operands[1] is X86Mem) {
                    // Transform from [V]MOVD to MOV.
                    operands[1] = _withSize(operands[1] as X86Mem, 1);
                    inst.instId = X86InstId.kMovzx;
                  }
                case X86InstId.kVmovw:
                  if (operands[0] is X86Gp && operands[1] is X86Mem) {
                    // Transform from [V]MOVD to MOV.
                    operands[1] = _withSize(operands[1] as X86Mem, 2);
                    inst.instId = X86InstId.kMovzx;
                  }
                case X86InstId.kMovd:
                case X86InstId.kVmovd:
                case X86InstId.kKmovd:
                  if (operands[0] is X86Gp && operands[1] is X86Mem) {
                    // Transform from [V]MOVD to MOV.
                    operands[1] = _withSize(operands[1] as X86Mem, 4);
                    inst.instId = X86InstId.kMov;
                  }
                case X86InstId.kMovq:
                case X86InstId.kVmovq:
                case X86InstId.kKmovq:
                  if (operands[0] is X86Gp && operands[1] is X86Mem) {
                    // Transform from [V]MOVQ to MOV.
                    operands[1] = _withSize(operands[1] as X86Mem, 8);
                    inst.instId = X86InstId.kMov;
                  }
                default:
                  break;
              }
            }

            // Transform VEX instruction to EVEX when necessary.
            if (raInst.isTransformable) {
              if (combinedRegIds >= 16) {
                inst.instId = transformVexToEvex(inst.instId);
              }
            }

            // Remove moves that do not do anything.
            //
            // Usually these moves are inserted during code generation and
            // originally they used different registers. If RA allocated these
            // into the same register such redundant mov would appear.
            if (raInst.hasInstRWFlag(InstRWFlags.kMovOp) &&
                inst.extraReg == null) {
              if (operands.length == 2) {
                if (operands[0] == operands[1]) {
                  cc.removeNode(node);
                  node = next;
                  continue;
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
            if (op is X86Mem && op.regHome) {
              final virtIndex = op.base!.id - Globals.kMinVirtId;
              if (virtIndex < 0 || virtIndex >= virtCount) {
                return AsmJitError.invalidVirtId;
              }

              final virtReg = cc.virtRegs[virtIndex];
              final workReg = virtReg.workReg as RAWorkReg;

              final slot = workReg.stackSlot!;
              final offset = slot.offset;

              operands[i] = X86Mem(
                base: _gpOfSize(this.sp.size, slot.baseRegId),
                index: op.index,
                scale: op.scale,
                displacement: op.displacement + offset,
                size: op.size,
                segment: op.segment,
                label: op.label,
                broadcast: op.broadcast,
                addrType: op.addrType,
              );
            }
          }
        }

        node = next;
      }

      return AsmJitError.ok;
    });
  }

  static X86Gp _gpOfSize(int size, int id) =>
      size == 8 ? X86Gp.r64(id) : X86Gp.r32(id);

  // x86::X86RAPass - Prolog & Epilog
  // ================================

  @override
  AsmJitError emitProlog(FuncFrame frame) => X86EmitHelper(cc,
          avxEnabled: frame.isAvxEnabled(),
          avx512Enabled: frame.isAvx512Enabled())
      .emitProlog(frame);

  @override
  AsmJitError emitEpilog(FuncFrame frame) => X86EmitHelper(cc,
          avxEnabled: frame.isAvxEnabled(),
          avx512Enabled: frame.isAvx512Enabled())
      .emitEpilog(frame);

  // x86::X86RAPass - OnEmit
  // =======================

  @override
  BaseReg makeReg(RegType type, int physId) => x86RegOf(type, physId);

  @override
  BaseMem makeRegHomeMem(int virtId, int size) => X86Mem(
      base: this.sp.size == 8 ? X86Gp.r64(virtId) : X86Gp.r32(virtId),
      size: size,
      regHome: true);

  MemOperand _regHomeOf(RAWorkReg workReg) {
    getOrCreateStackSlot(workReg);
    return MemOperand(
        this.sp.size == 8 ? RegType.gp64 : RegType.gp32, workReg.virtId,
        regHome: true);
  }

  @override
  AsmJitError emitMove(RAWorkReg workReg, int dstPhysId, int srcPhysId) {
    final dst = RegOperand(workReg.type, dstPhysId);
    final src = RegOperand(workReg.type, srcPhysId);
    return emitHelperX86.emitRegMove(
        dst, src, workReg.typeId, raComment('<MOVE> ', workReg));
  }

  @override
  AsmJitError emitSwap(
      RAWorkReg aReg, int aPhysId, RAWorkReg bReg, int bPhysId) {
    final is64Bit = (aReg.typeId.value > bReg.typeId.value
            ? aReg.typeId.value
            : bReg.typeId.value) >=
        TypeId.int64.value;
    final type = is64Bit ? RegType.gp64 : RegType.gp32;

    final comment = raComment('<SWAP> ', aReg, bReg);
    if (comment != null) cc.setInlineComment(comment);
    cc.inst(
        X86InstId.kXchg, [x86RegOf(type, aPhysId), x86RegOf(type, bPhysId)]);
    return AsmJitError.ok;
  }

  @override
  AsmJitError emitLoad(RAWorkReg workReg, int dstPhysId) {
    final dstReg = RegOperand(workReg.type, dstPhysId);
    final srcMem = _regHomeOf(workReg);
    return emitHelperX86.emitRegMove(
        dstReg, srcMem, workReg.typeId, raComment('<LOAD> ', workReg));
  }

  @override
  AsmJitError emitSave(RAWorkReg workReg, int srcPhysId) {
    final dstMem = _regHomeOf(workReg);
    final srcReg = RegOperand(workReg.type, srcPhysId);
    return emitHelperX86.emitRegMove(
        dstMem, srcReg, workReg.typeId, raComment('<SAVE> ', workReg));
  }

  @override
  AsmJitError emitJump(Label label) {
    cc.inst(X86InstId.kJmp, [LabelOp(label)], type: NodeType.jump);
    return AsmJitError.ok;
  }

  @override
  AsmJitError emitPreCall(InvokeNode invokeNode) {
    if (invokeNode.detail.hasVarArgs && cc.arch.is64Bit) {
      final fd = invokeNode.detail;
      final argCount = invokeNode.argCount;

      switch (invokeNode.detail.callConv.id) {
        case CallConvId.x64SystemV:
          // AL register contains the number of arguments passed in XMM
          // register(s).
          var n = 0;
          for (var argIndex = 0; argIndex < argCount; argIndex++) {
            final argPack = fd.args[argIndex];
            for (var valueIndex = 0;
                valueIndex < Globals.kMaxValuePack;
                valueIndex++) {
              final arg = argPack[valueIndex];
              if (!arg.isInitialized) break;

              if (arg.isReg &&
                  RegUtils.groupOf(arg.fullRegType) == RegGroup.vec) {
                n++;
              }
            }
          }

          if (n == 0) {
            cc.inst(X86InstId.kXor, [X86Gp.eax, X86Gp.eax]);
          } else {
            cc.inst(X86InstId.kMov, [X86Gp.eax, Imm(n)]);
          }

        case CallConvId.x64Windows:
          // Each double-precision argument passed in XMM must be also passed
          // in GP.
          for (var argIndex = 0; argIndex < argCount; argIndex++) {
            final argPack = fd.args[argIndex];
            for (var valueIndex = 0;
                valueIndex < Globals.kMaxValuePack;
                valueIndex++) {
              final arg = argPack[valueIndex];
              if (!arg.isInitialized) break;

              if (arg.isReg &&
                  RegUtils.groupOf(arg.fullRegType) == RegGroup.vec) {
                final dst =
                    X86Gp.r64(fd.callConv.passedOrder(RegGroup.gp)[argIndex]);
                final src = X86Xmm(arg.regId);
                cc.inst(emitHelperX86.ids.movq, [dst, src]);
              }
            }
          }

        default:
          return AsmJitError.invalidState;
      }
    }

    return AsmJitError.ok;
  }
}
