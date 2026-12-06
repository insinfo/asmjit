/// AArch32 (A32) calling conventions: `CallConv`, `FuncDetail` and the
/// function frame update of the arguments assignment.
///
/// **No upstream counterpart** (upstream asmjit has no AArch32 backend; its
/// `CallConvId::kSoftFloat` and `kHardFloat` are documented as the AArch32
/// conventions but nothing implements them). [A32FuncInternal] mirrors
/// upstream's `a64::FuncInternal` (arm/a64func.cpp, ported in
/// arm/a64_func.dart): `init_call_conv()`, `init_func_detail()` and
/// `update_func_frame()`, implementing the procedure call standard of the
/// Arm architecture (AAPCS32):
///
/// - [CallConvId.softFloat]: the base standard. Integer, pointer and
///   floating point arguments are passed in `r0`-`r3`, then on the stack;
///   64-bit values (`int64_t`, and `double` here) take an even/odd register
///   pair (`r0:r1`, `r2:r3`) or an 8-byte aligned stack slot, are never
///   split between registers and stack, and once an argument is on the
///   stack no more arguments are passed in core registers. Values are
///   returned in `r0` (`r0:r1` for 64-bit ones).
/// - [CallConvId.hardFloat]: the VFP variant (Linux `armhf`, what the Dart
///   arm32 SDK uses). Floating point and vector arguments (co-processor
///   register candidates) are passed in `s0`-`s15` / `d0`-`d7` / `q0`-`q3`:
///   a `float` takes the lowest free S register, a `double` (or a 64-bit
///   vector) the lowest free D register and a 128-bit vector the lowest
///   free Q register, so a `float` can back-fill the odd S register left by
///   a `double` (`f(float a, double b, float c)` passes `a` in `s0`, `b` in
///   `d1` and `c` in `s1`). Once such an argument goes to the stack no more
///   of them are passed in registers. They are returned in `s0`, `d0` or
///   `q0`. Variadic functions use the base standard (as the AAPCS says, for
///   all arguments).
///
/// Every `CallConvId` that upstream's AArch64 backend treats as cdecl
/// becomes [CallConvId.hardFloat] or [CallConvId.softFloat] by the
/// `FloatABI` of the environment.
///
/// Register numbering of the VFP/ASIMD registers (the A32 deviation from
/// the other backends, whose vector registers never overlap): a
/// [FuncValue] of type `RegType.vec32` has the id of its S register,
/// `vec64` the id of its D register and `vec128` the id of its Q register
/// (the architectural numbering, as the assembler's registers). The masks
/// of the vector group (`passed_regs()`, `preserved_regs()`,
/// `used_regs()`, the dirty registers of a `FuncFrame`) are masks of D
/// registers, which is also the physical register numbering of the
/// register allocator (a32_rapass.dart): `s0`/`s1` are both in `d0`.
///
/// 64-bit integers are unpacked into two 32-bit values (`[uint32 lo, int32
/// or uint32 hi]`) as upstream's `x86::FuncInternal::unpack_values()` does
/// for 32-bit x86 return values, both for arguments and return values. With
/// the base standard the floating point values are integer values as well:
/// a `float` is one `uint32` value and a `double` two.
library;

import '../core/arch.dart' show FloatABI;
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/func_args_context.dart';
import '../core/globals.dart';
import '../core/operand.dart';
import '../core/raconstraints.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/support.dart' as support;
import '../core/type.dart';

/// `a32::FuncInternal` (see the library documentation).
abstract final class A32FuncInternal {
  /// `should_treat_as_cdecl()` of arm/a64func.cpp.
  static bool shouldTreatAsCdecl(CallConvId id) =>
      id == CallConvId.cdecl ||
      id == CallConvId.stdCall ||
      id == CallConvId.fastCall ||
      id == CallConvId.vectorCall ||
      id == CallConvId.thisCall ||
      id == CallConvId.regParm1 ||
      id == CallConvId.regParm2 ||
      id == CallConvId.regParm3 ||
      id == CallConvId.lightCall2 ||
      id == CallConvId.lightCall3 ||
      id == CallConvId.lightCall4;

  /// The register type of a floating point or vector [typeId]
  /// (`reg_type_from_fp_or_vec_type_id()`).
  static RegType regTypeFromFpOrVecTypeId(TypeId typeId) {
    if (typeId == TypeId.float32) return RegType.vec32;
    if (typeId == TypeId.float64) return RegType.vec64;
    if (typeId.isVec32) return RegType.vec32;
    if (typeId.isVec64) return RegType.vec64;
    if (typeId.isVec128) return RegType.vec128;
    return RegType.none;
  }

  /// `init_call_conv()`.
  static AsmJitError initCallConv(CallConv cc, CallConvId id, Environment env) {
    if (!env.arch.isArm) return AsmJitError.invalidArch;
    cc.setArch(env.arch);
    cc.setStrategy(CallConvStrategy.defaultStrategy);

    // GP registers are pushed one by one (4 bytes), D registers by `vpush`
    // (8 bytes); AAPCS keeps the stack 8-byte aligned at public interfaces.
    cc.setSaveRestoreRegSize(RegGroup.gp, 4);
    cc.setSaveRestoreRegSize(RegGroup.vec, 8);
    cc.setSaveRestoreAlignment(RegGroup.gp, 4);
    cc.setSaveRestoreAlignment(RegGroup.vec, 8);
    cc.setSaveRestoreAlignment(RegGroup.mask, 1);
    cc.setSaveRestoreAlignment(RegGroup.extra, 1);
    cc.setPassedOrder(RegGroup.gp, 0, 1, 2, 3);
    cc.setNaturalStackAlignment(8);

    if (shouldTreatAsCdecl(id)) {
      id = env.floatABI == FloatABI.softFloat
          ? CallConvId.softFloat
          : CallConvId.hardFloat;
    } else if (id != CallConvId.softFloat && id != CallConvId.hardFloat) {
      return AsmJitError.invalidArgument;
    }
    cc.setId(id);

    if (id == CallConvId.hardFloat) {
      // d0-d7 (s0-s15, q0-q3).
      cc.setPassedOrder(RegGroup.vec, 0, 1, 2, 3, 4, 5, 6, 7);
    }

    // AAPCS: r4-r8, r10, r11 and SP are callee-saved, r9 too on Linux
    // (the platform register is a callee-saved variable register there);
    // LR holds the return address and is saved by functions that use it,
    // as x30 on AArch64. d8-d15 are callee-saved.
    cc.setPreservedRegs(
        RegGroup.gp, support.bitMaskMany([4, 5, 6, 7, 8, 9, 10, 11, 13, 14]));
    cc.setPreservedRegs(
        RegGroup.vec, support.bitMaskMany([8, 9, 10, 11, 12, 13, 14, 15]));

    return AsmJitError.ok;
  }

  static TypeId _typeIdOfValue(int value) =>
      TypeId.values.firstWhere((t) => t.value == value);

  /// Unpacks the 64-bit integer [pack] into two 32-bit values and, with the
  /// base standard ([softFloat]), the floating point values into integer
  /// ones (`x86::FuncInternal::unpack_values()` for 32-bit x86 does the
  /// former for return values).
  static void unpackValues(FuncValuePack pack, bool softFloat) {
    final typeId = pack[0].typeId;
    switch (typeId) {
      case TypeId.int64:
      case TypeId.uint64:
        pack[0].initTypeId(TypeId.uint32);
        pack[1].initTypeId(_typeIdOfValue(typeId.value - 2));
      case TypeId.float64:
        if (softFloat) {
          pack[0].initTypeId(TypeId.uint32);
          pack[1].initTypeId(TypeId.uint32);
        }
      case TypeId.float32:
        if (softFloat) pack[0].initTypeId(TypeId.uint32);
      default:
        break;
    }
  }

  /// `init_func_detail()`.
  static AsmJitError initFuncDetail(
      FuncDetail func, FuncSignature signature, int registerSize) {
    final cc = func.callConv;
    final argCount = func.argCount;

    // AAPCS-VFP: variadic functions use the base standard for every
    // argument and the return value.
    final vfp = cc.id == CallConvId.hardFloat && !func.hasVarArgs;

    if (func.hasRet()) {
      unpackValues(func.rets, !vfp);
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final ret = func.rets[valueIndex];
        if (!ret.isInitialized) break;
        final typeId = ret.typeId;

        switch (typeId) {
          case TypeId.int8:
          case TypeId.int16:
          case TypeId.int32:
            ret.initReg(RegType.gp32, valueIndex, TypeId.int32);
          case TypeId.uint8:
          case TypeId.uint16:
          case TypeId.uint32:
            ret.initReg(RegType.gp32, valueIndex, TypeId.uint32);
          default:
            // `float` in s0, `double` and 64-bit vectors in d0, 128-bit
            // vectors in q0.
            final regType = regTypeFromFpOrVecTypeId(typeId);
            if (regType == RegType.none || valueIndex != 0) {
              return AsmJitError.invalidRegType;
            }
            ret.initReg(regType, 0, typeId);
        }
      }
    }

    // Next core register (NCRN), next stacked argument address (NSAA) and
    // the free S registers of the VFP variant (bit n: s<n> is free).
    var ncrn = 0;
    var nsaa = 0;
    var freeS = vfp ? 0xFFFF : 0;

    int stackSlot(int size, int alignment) {
      nsaa = support.alignUp(nsaa, alignment);
      final offset = nsaa;
      nsaa += support.alignUp(size, 4);
      return offset;
    }

    for (var argIndex = 0; argIndex < argCount; argIndex++) {
      final pack = func.args[argIndex];
      unpackValues(pack, !vfp);
      final typeId = pack[0].typeId;

      if (vfp && (typeId.isFloat || typeId.isVec)) {
        // Co-processor register candidate.
        final regType = regTypeFromFpOrVecTypeId(typeId);
        if (regType == RegType.none) return AsmJitError.invalidRegType;
        final arg = pack[0];

        // Number of S registers and the alignment of the first one.
        final count = switch (regType) {
          RegType.vec32 => 1,
          RegType.vec64 => 2,
          _ => 4,
        };
        final mask = (1 << count) - 1;
        var sId = -1;
        for (var i = 0; i + count <= 16; i += count) {
          if ((freeS >> i) & mask == mask) {
            sId = i;
            break;
          }
        }

        if (sId >= 0) {
          freeS &= ~(mask << sId);
          arg.assignRegData(regType, sId ~/ count);
          func.addUsedRegs(RegGroup.vec,
              support.bitMaskRange(sId ~/ 2 + (count + 1) ~/ 2 - 1, sId ~/ 2));
        } else {
          // Once a co-processor register candidate is on the stack, the
          // remaining ones are too (no back-filling).
          freeS = 0;
          final size = typeId.sizeInBytes;
          arg.assignStackOffset(stackSlot(size, size >= 8 ? 8 : 4));
        }
        continue;
      }

      if (typeId.isInt) {
        final valueCount = pack[1].isInitialized ? 2 : 1;

        if (valueCount == 2) {
          // A doubleword: an even register pair or an 8-byte aligned stack
          // slot, never split.
          ncrn = support.alignUp(ncrn, 2);
          if (ncrn + 2 <= 4) {
            for (var i = 0; i < 2; i++) {
              pack[i].assignRegData(RegType.gp32, ncrn);
              func.addUsedRegs(RegGroup.gp, support.bitMask(ncrn));
              ncrn++;
            }
          } else {
            ncrn = 4;
            final offset = stackSlot(8, 8);
            pack[0].assignStackOffset(offset);
            pack[1].assignStackOffset(offset + 4);
          }
        } else {
          final arg = pack[0];
          if (ncrn < 4) {
            arg.assignRegData(RegType.gp32, ncrn);
            func.addUsedRegs(RegGroup.gp, support.bitMask(ncrn));
            ncrn++;
          } else {
            arg.assignStackOffset(stackSlot(4, 4));
          }
        }
        continue;
      }

      return AsmJitError.invalidState;
    }

    func.setArgStackSize(support.alignUp(nsaa, 4));
    return AsmJitError.ok;
  }

  /// Whether the function value [v] lives in a VFP/ASIMD register or is a
  /// floating point or vector value (handled by the A32 emit helper, not by
  /// the generic arguments shuffle, see `A32EmitHelper`).
  static bool isVecValue(FuncValue v) =>
      (v.isReg && RegUtilsA32.isVec(v.fullRegType)) ||
      v.typeId.isFloat ||
      v.typeId.isVec;

  /// The arguments of [assignment] without the ones whose source or
  /// destination is a VFP/ASIMD value: the generic arguments shuffle
  /// (`FuncArgsContext`) handles the GP registers and the stack, the
  /// overlapping VFP registers are moved by `A32EmitHelper`.
  static FuncArgsAssignment gpOnlyAssignment(FuncArgsAssignment assignment) {
    final func = assignment.funcDetail!;
    final out = FuncArgsAssignment(func);
    if (assignment.hasSaRegId) out.setSaRegId(assignment.saRegId);
    for (var argIndex = 0; argIndex < func.argCount; argIndex++) {
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final dst = assignment.arg(argIndex, valueIndex);
        if (!dst.isAssigned) continue;
        final src = func.arg(argIndex, valueIndex);
        if (isVecValue(src) || isVecValue(dst)) continue;
        // A destination without type id (`assign_reg(i, reg)`) gets the
        // type of its register or of the source here: the port's
        // `FuncArgsContext::init_work_data()` deduces it on the assignment
        // after copying it to its variable, while upstream deduces it on the
        // variable (`var.out`), which the moves use.
        final value = out.arg(argIndex, valueIndex);
        if (dst.isReg) {
          value.initReg(dst.fullRegType, dst.regId,
              dst.hasTypeId ? dst.typeId : RegUtils.typeIdOf(dst.fullRegType));
        } else {
          value
            ..initStack(0, dst.hasTypeId ? dst.typeId : src.typeId)
            ..setStackOffset(dst.stackOffset);
        }
      }
    }
    return out;
  }

  /// `update_func_frame()`: the generic update for the GP and stack
  /// arguments; the VFP destination registers are marked dirty here (the
  /// A32 emit helper moves them, see `A32EmitHelper.emitArgsAssignment`).
  static AsmJitError updateFuncFrame(
      FuncArgsAssignment assignment, FuncFrame frame) {
    final func = assignment.funcDetail;
    if (func == null) return AsmJitError.invalidState;

    final constraints = RAConstraints();
    var err = constraints.init(frame.arch);
    if (err != AsmJitError.ok) return err;

    final ctx = FuncArgsContext();
    err = ctx.initWorkData(frame, gpOnlyAssignment(assignment), constraints);
    if (err != AsmJitError.ok) return err;

    err = ctx.markDstRegsDirty(frame);
    if (err != AsmJitError.ok) return err;

    err = ctx.markScratchRegs(frame);
    if (err != AsmJitError.ok) return err;

    err = ctx.markStackArgsReg(frame);
    if (err != AsmJitError.ok) return err;

    for (var argIndex = 0; argIndex < func.argCount; argIndex++) {
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final dst = assignment.arg(argIndex, valueIndex);
        if (dst.isReg && RegUtilsA32.isVec(dst.fullRegType)) {
          frame.addDirtyRegs(
              RegGroup.vec, RegUtilsA32.dRegMask(dst.fullRegType, dst.regId));
        }
      }
    }
    return AsmJitError.ok;
  }
}

/// Helpers of the A32 register numbering (see the library documentation).
abstract final class RegUtilsA32 {
  /// Whether [type] is a VFP/ASIMD register type.
  static bool isVec(RegType type) =>
      type == RegType.vec32 || type == RegType.vec64 || type == RegType.vec128;

  /// The mask of the D registers the register [id] of [type] overlaps.
  static int dRegMask(RegType type, int id) => switch (type) {
        RegType.vec32 => 1 << (id >> 1),
        RegType.vec64 => 1 << id,
        RegType.vec128 => 3 << (id * 2),
        _ => 0,
      };

  /// The mask of the S registers (bits 0..31; bits 32..63 for d16-d31) the
  /// register [id] of [type] overlaps.
  static int sRegMask(RegType type, int id) => switch (type) {
        RegType.vec32 => 1 << id,
        RegType.vec64 => 3 << (id * 2),
        RegType.vec128 => 15 << (id * 4),
        _ => 0,
      };
}
