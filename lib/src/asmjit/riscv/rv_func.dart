/// RISC-V 64 calling convention (`CallConv`) and function details
/// (`FuncDetail`): the LP64D ABI of the RISC-V psABI (the ABI of
/// riscv64 Linux, the one the Dart SDK uses).
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. The
/// structure is the one of upstream `a64::FuncInternal`
/// (asmjit/arm/a64func.cpp, arm/a64_func.dart): [RVFuncInternal.initCallConv]
/// (`init_call_conv()`), [RVFuncInternal.initFuncDetail]
/// (`init_func_detail()`) and [RVFuncInternal.updateFuncFrame], called by
/// core/func.dart for `Arch.riscv64`.
///
/// The LP64D rules for the scalar types of a `FuncSignature` (RISC-V
/// psABI, "Integer Calling Convention" and "Hardware Floating-point Calling
/// Convention"), checked against clang (`--target=riscv64-linux-gnu
/// -march=rv64gc -mabi=lp64d`) by test/asmjit/rv64_func_test.dart:
///
/// - integers go in the next of `a0`-`a7`, then on the stack;
/// - `float` and `double` go in the next of `fa0`-`fa7`; when these are
///   exhausted they follow the integer convention (the next of `a0`-`a7`,
///   then the stack), as do the variadic arguments (from
///   `FuncSignature.vaIndex`);
/// - every stack argument takes 8 bytes (XLEN), in order from `sp` at the
///   call, which is 16-byte aligned;
/// - return values: integers in `a0` (and `a1`), `float`/`double` in `fa0`
///   (and `fa1`);
/// - integers narrower than 64 bits are widened by the caller (to 32 bits
///   by their signedness, then sign extended: `uint32_t` too), so their
///   values are canonical in the 64-bit registers;
/// - callee-saved: `sp`, `s0`-`s11` (`s0` is the frame pointer `fp`) and
///   `fs0`-`fs11`; `ra` holds the return address (preserved by saving it,
///   as `x30` in upstream's AArch64 convention).
///
/// All the integer types are passed in 64-bit registers (`RegType.gp64`,
/// the only GP register type of `ArchTraits.riscv64`) and `float`/`double`
/// in the `f` registers (`RegType.vec64`); the value's type stays in its
/// `TypeId`.
library;

import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/func_args_context.dart';
import '../core/globals.dart';
import '../core/operand.dart';
import '../core/raconstraints.dart';
import '../core/reg_type.dart';
import '../core/support.dart' as support;
import '../core/type.dart';

/// `rv::FuncInternal`.
abstract final class RVFuncInternal {
  /// `a0`-`a7` (`x10`-`x17`) and `fa0`-`fa7` (`f10`-`f17`).
  static const List<int> kArgRegs = [10, 11, 12, 13, 14, 15, 16, 17];

  /// `ra` (`x1`).
  static const int kIdRa = 1;

  /// `sp` (`x2`).
  static const int kIdSp = 2;

  /// The callee-saved GP registers: `ra`, `sp`, `s0`-`s1` (`x8`-`x9`) and
  /// `s2`-`s11` (`x18`-`x27`).
  static final int kPreservedGp = support.bitMaskMany(
      [kIdRa, kIdSp, 8, 9, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27]);

  /// The callee-saved FP registers: `fs0`-`fs1` (`f8`-`f9`) and
  /// `fs2`-`fs11` (`f18`-`f27`).
  static final int kPreservedFp =
      support.bitMaskMany([8, 9, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27]);

  /// `should_treat_as_cdecl()`: RISC-V has one calling convention (per
  /// ABI), all the conventions of x86 are treated as `cdecl`, as upstream
  /// does for AArch64.
  static bool shouldTreatAsCdecl(CallConvId id) =>
      id == CallConvId.cdecl ||
      id == CallConvId.stdCall ||
      id == CallConvId.fastCall ||
      id == CallConvId.vectorCall ||
      id == CallConvId.thisCall ||
      id == CallConvId.regParm1 ||
      id == CallConvId.regParm2 ||
      id == CallConvId.regParm3 ||
      id == CallConvId.hardFloat;

  /// `init_call_conv()`: the LP64D convention.
  static AsmJitError initCallConv(CallConv cc, CallConvId id, Environment env) {
    if (!shouldTreatAsCdecl(id)) return AsmJitError.invalidArgument;

    cc.setArch(env.arch);
    cc.setId(CallConvId.cdecl);
    cc.setStrategy(CallConvStrategy.defaultStrategy);

    // Every register is saved in 8 bytes, next to each other (the layout of
    // GCC and LLVM: `ra` at CFA-8, `s0` at CFA-16, the other registers
    // below, see rv_emit_helper.dart).
    cc.setSaveRestoreRegSize(RegGroup.gp, 8);
    cc.setSaveRestoreRegSize(RegGroup.vec, 8);
    cc.setSaveRestoreAlignment(RegGroup.gp, 8);
    cc.setSaveRestoreAlignment(RegGroup.vec, 8);
    cc.setSaveRestoreAlignment(RegGroup.mask, 8);
    cc.setSaveRestoreAlignment(RegGroup.extra, 1);
    final a = kArgRegs;
    cc.setPassedOrder(
        RegGroup.gp, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]);
    cc.setPassedOrder(
        RegGroup.vec, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]);
    cc.setNaturalStackAlignment(16);

    cc.setPreservedRegs(RegGroup.gp, kPreservedGp);
    cc.setPreservedRegs(RegGroup.vec, kPreservedFp);
    return AsmJitError.ok;
  }

  /// The return type of an integer return value [typeId]: as upstream's
  /// AArch64 convention, the 8 and 16-bit types are widened to 32 bits.
  static TypeId _retIntTypeId(TypeId typeId) => switch (typeId) {
        TypeId.int8 || TypeId.int16 || TypeId.int32 => TypeId.int32,
        TypeId.uint8 || TypeId.uint16 || TypeId.uint32 => TypeId.uint32,
        _ => typeId,
      };

  /// `init_func_detail()`.
  static AsmJitError initFuncDetail(
      FuncDetail func, FuncSignature signature, int registerSize) {
    final cc = func.callConv;
    final argCount = func.argCount;

    if (func.hasRet()) {
      var gpPos = 0;
      var fpPos = 0;
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final ret = func.rets[valueIndex];
        if (!ret.isInitialized) break;
        final typeId = ret.typeId;

        if (typeId.isInt) {
          if (gpPos >= 2) return AsmJitError.invalidState;
          ret.initReg(RegType.gp64, kArgRegs[gpPos++], _retIntTypeId(typeId));
        } else if (typeId == TypeId.float32 || typeId == TypeId.float64) {
          if (fpPos >= 2) return AsmJitError.invalidState;
          ret.initReg(RegType.vec64, kArgRegs[fpPos++], typeId);
        } else {
          return AsmJitError.invalidRegType;
        }
      }
    }

    var gpPos = 0;
    var fpPos = 0;
    var stackOffset = 0;
    final vaIndex = func.vaIndex;

    for (var i = 0; i < argCount; i++) {
      final arg = func.args[i][0];
      final typeId = arg.typeId;
      final isVarArg = func.hasVarArgs && i >= vaIndex;

      if (typeId.isInt) {
        // Integer calling convention.
      } else if (typeId == TypeId.float32 || typeId == TypeId.float64) {
        // Hardware floating-point calling convention, unless the argument
        // is variadic or the FP argument registers are exhausted.
        if (!isVarArg && fpPos < kArgRegs.length) {
          final regId = cc.passedOrder(RegGroup.vec)[fpPos++];
          arg.assignRegData(RegType.vec64, regId);
          func.addUsedRegs(RegGroup.vec, support.bitMask(regId));
          continue;
        }
      } else {
        return AsmJitError.invalidRegType;
      }

      if (gpPos < kArgRegs.length) {
        final regId = cc.passedOrder(RegGroup.gp)[gpPos++];
        arg.assignRegData(RegType.gp64, regId);
        func.addUsedRegs(RegGroup.gp, support.bitMask(regId));
      } else {
        arg.assignStackOffset(stackOffset);
        stackOffset += 8;
      }
    }

    func.setArgStackSize(stackOffset);
    return AsmJitError.ok;
  }

  /// `update_func_frame()`: as upstream `a64::FuncInternal`.
  static AsmJitError updateFuncFrame(
      FuncArgsAssignment assignment, FuncFrame frame) {
    final func = assignment.funcDetail;
    if (func == null) return AsmJitError.invalidState;

    final constraints = RAConstraints();
    var err = constraints.init(frame.arch);
    if (err != AsmJitError.ok) return err;

    final ctx = FuncArgsContext();
    err = ctx.initWorkData(frame, assignment, constraints);
    if (err != AsmJitError.ok) return err;

    err = ctx.markDstRegsDirty(frame);
    if (err != AsmJitError.ok) return err;

    err = ctx.markScratchRegs(frame);
    if (err != AsmJitError.ok) return err;

    return ctx.markStackArgsReg(frame);
  }
}
