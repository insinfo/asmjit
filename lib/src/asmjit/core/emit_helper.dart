// Port of asmjit/core/emithelper_p.h and emithelper.cpp: `BaseEmitHelper`,
// which emits register moves, swaps and the function arguments assignment
// (`emit_args_assignment()`) through an emitter (an assembler, or a compiler
// at its cursor).
//
// The operands passed to the helpers are architecture neutral
// ([RegOperand], [MemOperand], immediates as `int`); the architecture target
// ([EmitHelperTarget]) turns them into its own operands.

import 'arch.dart';
import 'environment.dart';
import 'error.dart';
import 'func.dart';
import 'func_args_context.dart';
import 'operand.dart';
import 'raconstraints.dart';
import 'reg_type.dart';
import 'reg_utils.dart';
import 'type.dart';

/// A register (`Reg`: signature and id) passed to the emit helpers.
class RegOperand {
  RegType regType;
  int regId;

  RegOperand(this.regType, this.regId);

  RegOperand.from(RegOperand other)
      : regType = other.regType,
        regId = other.regId;

  RegGroup get group => RegUtils.groupOf(regType);

  bool get isGp => group == RegGroup.gp;
  bool get isVec => group == RegGroup.vec;

  void setRegId(int id) => regId = id;

  /// `set_signature()`.
  void setRegType(RegType type) => regType = type;

  @override
  String toString() => 'RegOperand($regType, $regId)';
}

/// A memory operand (`BaseMem`) passed to the emit helpers: `[base +
/// offset]` with an optional index.
class MemOperand {
  RegType baseType;
  int baseId;
  RegType indexType;
  int indexId;
  int offset;
  int size;

  /// `OperandSignature::kMemRegHomeFlag`: [baseId] is a virtual register
  /// whose stack slot is addressed (rewritten by the register allocator).
  bool regHome;

  /// AArch64 pre/post index mode (`OffsetMode`): 0 = none, 1 = pre, 2 =
  /// post.
  int offsetMode;

  MemOperand(this.baseType, this.baseId,
      {this.offset = 0,
      this.size = 0,
      this.indexType = RegType.none,
      this.indexId = 0,
      this.regHome = false,
      this.offsetMode = 0});

  MemOperand.from(MemOperand other)
      : baseType = other.baseType,
        baseId = other.baseId,
        indexType = other.indexType,
        indexId = other.indexId,
        offset = other.offset,
        size = other.size,
        regHome = other.regHome,
        offsetMode = other.offsetMode;

  bool get hasIndex => indexType != RegType.none;

  /// `clone_adjusted()`.
  MemOperand cloneAdjusted(int off) => MemOperand.from(this)..offset += off;

  void setBaseId(int id) => baseId = id;
  void setSize(int s) => size = s;
  void addOffset(int off) => offset += off;

  @override
  String toString() => 'MemOperand($baseType $baseId + $offset, size=$size)';
}

/// The emitter of an emit helper (`BaseEmitter`).
abstract class EmitHelperTarget {
  Arch get arch;
  Environment get environment;

  /// `_gp_signature.reg_type()`: the native GP register type.
  RegType get gpRegType;

  /// `set_inline_comment()`.
  void setInlineComment(String? comment);

  /// `emit()`: [operands] are [RegOperand], [MemOperand], `int`
  /// (immediates) or architecture operands.
  AsmJitError emit(int instId, List<Object> operands);
}

/// `BaseEmitHelper`.
abstract class BaseEmitHelper {
  EmitHelperTarget emitter;

  BaseEmitHelper(this.emitter);

  /// `emit_reg_move()`: [dst] and [src] are [RegOperand] or [MemOperand].
  AsmJitError emitRegMove(Object dst, Object src, TypeId typeId,
          [String? comment]) =>
      AsmJitError.invalidState;

  /// `emit_reg_swap()`.
  AsmJitError emitRegSwap(RegOperand a, RegOperand b, [String? comment]) =>
      AsmJitError.invalidState;

  /// `emit_arg_move()`: [src] is a [RegOperand] or [MemOperand].
  AsmJitError emitArgMove(
          RegOperand dst, TypeId dstTypeId, Object src, TypeId srcTypeId,
          [String? comment]) =>
      AsmJitError.invalidState;

  /// `emit_args_assignment()`.
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) {
    const kWorkNone = 0x00;
    const kWorkDidSome = 0x01;
    const kWorkPending = 0x02;
    const kWorkPostponed = 0x04;

    final arch = frame.arch;
    final archTraits = ArchTraits.forArch(arch);

    final constraints = RAConstraints();
    final ctx = FuncArgsContext();

    var err = constraints.init(arch);
    if (err != AsmJitError.ok) return err;
    err = ctx.initWorkData(frame, args, constraints);
    if (err != AsmJitError.ok) return err;

    final workData = ctx.workData;
    final varCount = ctx.varCount;
    final saVarId = ctx.saVarId;

    final sp = RegOperand(emitter.gpRegType, archTraits.spRegId);
    final sa = RegOperand.from(sp);

    if (frame.hasDynamicAlignment()) {
      if (frame.hasPreservedFP) {
        sa.setRegId(archTraits.fpRegId);
      } else {
        sa.setRegId(
            saVarId < varCount ? ctx.vars[saVarId].cur.regId : frame.saRegId);
      }
    }

    // Register to stack and stack to stack moves must be first as now we
    // have the biggest chance of having as many as possible unassigned
    // registers.
    if (ctx.stackDstMask != 0) {
      // Base address of all arguments passed by stack.
      final baseArgPtr =
          MemOperand(sa.regType, sa.regId, offset: frame.saOffset(sa.regId));
      final baseStackPtr = MemOperand(sp.regType, sp.regId);

      for (var varId = 0; varId < varCount; varId++) {
        final variable = ctx.vars[varId];

        if (!variable.out.isStack) continue;

        final cur = variable.cur;
        final out = variable.out;

        assert(cur.isReg || cur.isStack);
        RegOperand reg;

        final dstStackPtr = baseStackPtr.cloneAdjusted(out.stackOffset);
        final srcStackPtr = baseArgPtr.cloneAdjusted(cur.stackOffset);

        if (cur.isIndirect) {
          if (cur.isStack) {
            // TODO: Indirect stack.
            return AsmJitError.invalidAssignment;
          } else {
            srcStackPtr.setBaseId(cur.regId);
          }
        }

        if (cur.isReg && !cur.isIndirect) {
          final wd = workData[RegUtils.groupOf(cur.fullRegType).index];
          final regId = cur.regId;

          reg = RegOperand(cur.fullRegType, regId);
          wd.unassign(varId, regId);
        } else {
          // Stack to reg move - tricky since we move stack to stack we can
          // decide which register to use. In general we follow the rule that
          // IntToInt moves will use GP regs with possibility to signature or
          // zero extend, and all other moves will either use GP or VEC regs
          // depending on the size of the move.
          final regType =
              getSuitableRegForMemToMemMove(arch, out.typeId, cur.typeId);
          if (regType == null) return AsmJitError.invalidState;

          final wd = workData[RegUtils.groupOf(regType).index];
          final availableRegs = wd.availableRegs();
          if (availableRegs == 0) return AsmJitError.invalidState;

          final availableId = _ctz(availableRegs);
          reg = RegOperand(regType, availableId);

          err = emitArgMove(reg, out.typeId, srcStackPtr, cur.typeId);
          if (err != AsmJitError.ok) return err;
        }

        if (cur.isIndirect && cur.isReg) {
          workData[RegGroup.gp.index].unassign(varId, cur.regId);
        }

        // Register to stack move.
        err = emitRegMove(dstStackPtr, reg, cur.typeId);
        if (err != AsmJitError.ok) return err;

        variable.markDone();
      }
    }

    // Shuffle all registers that are currently assigned accordingly to
    // target assignment.
    var workFlags = kWorkNone;
    for (;;) {
      for (var varId = 0; varId < varCount; varId++) {
        final variable = ctx.vars[varId];
        if (variable.isDone || !variable.cur.isReg) continue;

        final cur = variable.cur;
        final out = variable.out;

        final curGroup = RegUtils.groupOf(cur.fullRegType);
        final outGroup = RegUtils.groupOf(out.fullRegType);

        final curId = cur.regId;
        var outId = out.regId;

        if (curGroup != outGroup) {
          // TODO: Conversion is not supported.
          return AsmJitError.invalidAssignment;
        } else {
          final wd = workData[outGroup.index];

          var emitMove = !wd.isAssigned(outId) || curId == outId;
          if (!emitMove) {
            final altId = wd.physToVarId[outId];
            final altVar = ctx.vars[altId];

            if (!altVar.out.isInitialized ||
                (altVar.out.isReg && altVar.out.regId == curId)) {
              // Only few architectures provide swap operations, and only for
              // few register groups.
              if (archTraits.hasRegSwap(curGroup)) {
                var highestType =
                    cur.fullRegType.value > altVar.cur.fullRegType.value
                        ? cur.fullRegType
                        : altVar.cur.fullRegType;
                if (highestType.value >= RegType.gp8Lo.value &&
                    highestType.value <= RegType.gp16.value) {
                  highestType = RegType.gp32;
                }

                err = emitRegSwap(RegOperand(highestType, outId),
                    RegOperand(highestType, curId));
                if (err != AsmJitError.ok) return err;
                wd.swap(varId, curId, altId, outId);
                cur.setRegId(outId);
                variable.markDone();
                altVar.cur.setRegId(curId);

                if (altVar.out.isInitialized) altVar.markDone();
                workFlags |= kWorkDidSome;
              } else {
                // If there is a scratch register it can be used to perform
                // the swap.
                var availableRegs = wd.availableRegs();
                if (availableRegs != 0) {
                  final inOutRegs = wd.dstRegs;
                  if (availableRegs & ~inOutRegs != 0) {
                    availableRegs &= ~inOutRegs;
                  }
                  if (!altVar.out.isInitialized) {
                    // Deviation from upstream (a proven upstream bug, see
                    // tool/upstream_repro/func_args_bugs.cpp): the only
                    // variable without a destination is the one holding the
                    // arguments passed by stack (`_sa_var_id`, dynamic
                    // alignment without a frame pointer), whose register
                    // FuncArgsContext picks by ctz() of the available
                    // registers and can be the destination of this
                    // variable. It is done and never moves, so upstream
                    // moves this variable to a scratch register, then to
                    // another one, forever (AArch64, which has no register
                    // swap; x86 swaps them with `xchg`). The port moves the
                    // stack arguments register to the scratch register
                    // instead (as the swap would) and then this variable to
                    // its destination; the stack arguments are loaded later
                    // through the variable's current register.
                    final scratchId = _ctz(availableRegs);
                    err = emitArgMove(
                        RegOperand(altVar.cur.fullRegType, scratchId),
                        altVar.cur.typeId,
                        RegOperand(altVar.cur.fullRegType, outId),
                        altVar.cur.typeId);
                    if (err != AsmJitError.ok) return err;
                    wd.reassign(altId, scratchId, outId);
                    altVar.cur.setRegId(scratchId);
                  } else {
                    outId = _ctz(availableRegs);
                  }
                  emitMove = true;
                } else {
                  workFlags |= kWorkPending;
                }
              }
            } else {
              workFlags |= kWorkPending;
            }
          }

          if (emitMove) {
            // EmitMove:
            err = emitArgMove(RegOperand(out.fullRegType, outId), out.typeId,
                RegOperand(cur.fullRegType, curId), cur.typeId);
            if (err != AsmJitError.ok) return err;

            // Only reassign if this is not a sign/zero extension that happens
            // on the same in/out register.
            if (curId != outId) wd.reassign(varId, outId, curId);

            cur.initReg(out.fullRegType, outId, out.typeId);

            if (outId == out.regId) variable.markDone();
            workFlags |= kWorkDidSome | kWorkPending;
          }
        }
      }

      if ((workFlags & kWorkPending) == 0) break;

      // If we did nothing twice it means that something is really broken.
      if ((workFlags & (kWorkDidSome | kWorkPostponed)) == kWorkPostponed) {
        return AsmJitError.invalidState;
      }

      workFlags = (workFlags & kWorkDidSome) != 0 ? kWorkNone : kWorkPostponed;
    }

    // Load arguments passed by stack into registers. This is pretty simple
    // and it never requires multiple iterations like the previous phase.
    if (ctx.hasStackSrc) {
      var iterCount = 1;
      if (frame.hasDynamicAlignment() && !frame.hasPreservedFP) {
        sa.setRegId(
            saVarId < varCount ? ctx.vars[saVarId].cur.regId : frame.saRegId);
      }

      // Base address of all arguments passed by stack.
      final baseArgPtr =
          MemOperand(sa.regType, sa.regId, offset: frame.saOffset(sa.regId));

      for (var iter = 0; iter < iterCount; iter++) {
        for (var varId = 0; varId < varCount; varId++) {
          final variable = ctx.vars[varId];
          if (variable.isDone) continue;

          if (variable.cur.isStack) {
            assert(variable.out.isReg);

            final outId = variable.out.regId;
            final outType = variable.out.fullRegType;

            final group = RegUtils.groupOf(outType);
            final wd = workData[group.index];

            if (outId == sa.regId && group == RegGroup.gp) {
              // This register will be processed last as we still need
              // `sa_reg_id`.
              if (iterCount == 1) {
                iterCount++;
                continue;
              }
              wd.unassign(wd.physToVarId[outId], outId);
            }

            final dstReg = RegOperand(outType, outId);
            final srcMem = baseArgPtr.cloneAdjusted(variable.cur.stackOffset);

            err = emitArgMove(
                dstReg, variable.out.typeId, srcMem, variable.cur.typeId);
            if (err != AsmJitError.ok) return err;

            wd.assign(varId, outId);
            variable.cur.initReg(
                outType, outId, variable.cur.typeId, FuncValueBits.kFlagIsDone);
          }
        }
      }
    }

    return AsmJitError.ok;
  }

  /// The index of the lowest set bit of [v] (not 0).
  static int _ctz(int v) {
    return (v & -v).bitLength - 1;
  }
}
