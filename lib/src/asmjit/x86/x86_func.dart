// This file is part of AsmJit project <https://asmjit.com>
//
// See <asmjit/core.h> or LICENSE.md for license and copyright information
// SPDX-License-Identifier: Zlib

import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/globals.dart';
import '../core/operand.dart';
import '../core/reg_type.dart';
import '../core/support.dart' as support;
import '../core/type.dart';
import '../core/func_args_context.dart';
import '../core/raconstraints.dart';
import '../core/reg_utils.dart' show Reg;

class X86FuncInternal {
  static bool shouldTreatAsCdeclIn64BitMode(CallConvId id) {
    return id == CallConvId.cdecl ||
        id == CallConvId.stdCall ||
        id == CallConvId.thisCall ||
        id == CallConvId.fastCall ||
        id == CallConvId.regParm1 ||
        id == CallConvId.regParm2 ||
        id == CallConvId.regParm3;
  }

  static AsmJitError initCallConv(CallConv cc, CallConvId id, Environment env) {
    const int kZax = 0; // Gp::kIdAx
    const int kZbx = 3; // Gp::kIdBx
    const int kZcx = 1; // Gp::kIdCx
    const int kZdx = 2; // Gp::kIdDx
    const int kZsp = 4; // Gp::kIdSp
    const int kZbp = 5; // Gp::kIdBp
    const int kZsi = 6; // Gp::kIdSi
    const int kZdi = 7; // Gp::kIdDi

    bool winAbi = env.isPlatformWindows || env.isMsvcAbi;

    cc.setArch(env.arch);
    cc.setSaveRestoreRegSize(RegGroup.vec, 16);
    cc.setSaveRestoreRegSize(RegGroup.mask, 8);
    cc.setSaveRestoreRegSize(RegGroup.x86Mm, 8);
    cc.setSaveRestoreAlignment(RegGroup.vec, 16);
    cc.setSaveRestoreAlignment(RegGroup.mask, 8);
    cc.setSaveRestoreAlignment(RegGroup.x86Mm, 8);

    if (env.is32Bit) {
      bool isStandard = true;
      cc.setSaveRestoreRegSize(RegGroup.gp, 4);
      cc.setSaveRestoreAlignment(RegGroup.gp, 4);

      cc.setPreservedRegs(
          RegGroup.gp, support.bitMaskMany([kZbx, kZsp, kZbp, kZsi, kZdi]));
      cc.setNaturalStackAlignment(4);

      switch (id) {
        case CallConvId.cdecl:
          break;
        case CallConvId.stdCall:
          cc.setFlags(CallConvFlags.kCalleePopsStack);
          break;
        case CallConvId.fastCall:
          cc.setFlags(CallConvFlags.kCalleePopsStack);
          cc.setPassedOrder(RegGroup.gp, kZcx, kZdx);
          break;
        case CallConvId.vectorCall:
          cc.setFlags(CallConvFlags.kCalleePopsStack);
          cc.setPassedOrder(RegGroup.gp, kZcx, kZdx);
          cc.setPassedOrder(RegGroup.vec, 0, 1, 2, 3, 4, 5);
          break;
        case CallConvId.thisCall:
          if (winAbi) {
            cc.setFlags(CallConvFlags.kCalleePopsStack);
            cc.setPassedOrder(RegGroup.gp, kZcx);
          } else {
            id = CallConvId.cdecl;
          }
          break;
        case CallConvId.regParm1:
          cc.setPassedOrder(RegGroup.gp, kZax);
          break;
        case CallConvId.regParm2:
          cc.setPassedOrder(RegGroup.gp, kZax, kZdx);
          break;
        case CallConvId.regParm3:
          cc.setPassedOrder(RegGroup.gp, kZax, kZdx, kZcx);
          break;
        case CallConvId.lightCall2:
        case CallConvId.lightCall3:
        case CallConvId.lightCall4:
          int n = id.index - CallConvId.lightCall2.index + 2;
          cc.setFlags(CallConvFlags.kPassFloatsByVec);
          cc.setPassedOrder(RegGroup.gp, kZax, kZdx, kZcx, kZsi, kZdi);
          cc.setPassedOrder(RegGroup.vec, 0, 1, 2, 3, 4, 5, 6, 7);
          cc.setPassedOrder(RegGroup.mask, 0, 1, 2, 3, 4, 5, 6, 7);
          cc.setPassedOrder(RegGroup.x86Mm, 0, 1, 2, 3, 4, 5, 6, 7);
          cc.setPreservedRegs(RegGroup.gp, support.lsbMask(8));
          cc.setPreservedRegs(
              RegGroup.vec, support.lsbMask(8) & ~support.lsbMask(n));
          cc.setNaturalStackAlignment(16);
          isStandard = false;
          break;
        default:
          return AsmJitError.invalidArgument;
      }

      if (isStandard) {
        cc.setPassedOrder(RegGroup.x86Mm, 0, 1, 2);
        cc.setPassedOrder(RegGroup.vec, 0, 1, 2);
        cc.addFlags(CallConvFlags.kPassVecByStackIfVA);
      }
      if (id == CallConvId.cdecl) {
        cc.addFlags(CallConvFlags.kVarArgCompatible);
      }
    } else {
      cc.setSaveRestoreRegSize(RegGroup.gp, 8);
      cc.setSaveRestoreAlignment(RegGroup.gp, 8);

      if (shouldTreatAsCdeclIn64BitMode(id)) {
        id = winAbi ? CallConvId.x64Windows : CallConvId.x64SystemV;
      }

      switch (id) {
        case CallConvId.x64SystemV:
          cc.setFlags(CallConvFlags.kPassFloatsByVec |
              CallConvFlags.kPassMmxByXmm |
              CallConvFlags.kVarArgCompatible);
          cc.setNaturalStackAlignment(16);
          cc.setRedZoneSize(128);
          cc.setPassedOrder(RegGroup.gp, kZdi, kZsi, kZdx, kZcx, 8, 9);
          cc.setPassedOrder(RegGroup.vec, 0, 1, 2, 3, 4, 5, 6, 7);
          cc.setPreservedRegs(RegGroup.gp,
              support.bitMaskMany([kZbx, kZsp, kZbp, 12, 13, 14, 15]));
          break;
        case CallConvId.x64Windows:
          cc.setStrategy(CallConvStrategy.x64Windows);
          cc.setFlags(CallConvFlags.kPassFloatsByVec |
              CallConvFlags.kIndirectVecArgs |
              CallConvFlags.kPassMmxByGp |
              CallConvFlags.kVarArgCompatible);
          cc.setNaturalStackAlignment(16);
          cc.setSpillZoneSize(4 * 8);
          cc.setPassedOrder(RegGroup.gp, kZcx, kZdx, 8, 9);
          cc.setPassedOrder(RegGroup.vec, 0, 1, 2, 3);
          cc.setPreservedRegs(
              RegGroup.gp,
              support
                  .bitMaskMany([kZbx, kZsp, kZbp, kZsi, kZdi, 12, 13, 14, 15]));
          cc.setPreservedRegs(RegGroup.vec,
              support.bitMaskMany([6, 7, 8, 9, 10, 11, 12, 13, 14, 15]));
          break;
        case CallConvId.vectorCall:
          cc.setStrategy(CallConvStrategy.x64VectorCall);
          cc.setFlags(
              CallConvFlags.kPassFloatsByVec | CallConvFlags.kPassMmxByGp);
          cc.setNaturalStackAlignment(16);
          cc.setSpillZoneSize(6 * 8);
          cc.setPassedOrder(RegGroup.gp, kZcx, kZdx, 8, 9);
          cc.setPassedOrder(RegGroup.vec, 0, 1, 2, 3, 4, 5);
          cc.setPreservedRegs(
              RegGroup.gp,
              support
                  .bitMaskMany([kZbx, kZsp, kZbp, kZsi, kZdi, 12, 13, 14, 15]));
          cc.setPreservedRegs(RegGroup.vec,
              support.bitMaskMany([6, 7, 8, 9, 10, 11, 12, 13, 14, 15]));
          break;
        case CallConvId.lightCall2:
        case CallConvId.lightCall3:
        case CallConvId.lightCall4:
          int n = id.index - CallConvId.lightCall2.index + 2;
          cc.setFlags(CallConvFlags.kPassFloatsByVec);
          cc.setNaturalStackAlignment(16);
          cc.setPassedOrder(RegGroup.gp, kZax, kZdx, kZcx, kZsi, kZdi);
          cc.setPassedOrder(RegGroup.vec, 0, 1, 2, 3, 4, 5, 6, 7);
          cc.setPassedOrder(RegGroup.mask, 0, 1, 2, 3, 4, 5, 6, 7);
          cc.setPassedOrder(RegGroup.x86Mm, 0, 1, 2, 3, 4, 5, 6, 7);
          cc.setPreservedRegs(RegGroup.gp, support.lsbMask(16));
          cc.setPreservedRegs(RegGroup.vec, ~support.lsbMask(n) & 0xFFFFFFFF);
          break;
        default:
          return AsmJitError.invalidArgument;
      }
    }

    cc.setId(id);
    return AsmJitError.ok;
  }

  static RegType vecTypeIdToRegType(TypeId typeId) {
    int size = typeId.sizeInBytes;
    if (size <= 16) return RegType.vec128;
    if (size <= 32) return RegType.vec256;
    return RegType.vec512;
  }

  static TypeId _typeIdOfValue(int value) =>
      TypeId.values.firstWhere((t) => t.value == value);

  /// `unpack_values()`.
  static void unpackValues(FuncDetail func, FuncValuePack pack) {
    final typeId = pack[0].typeId;
    switch (typeId) {
      case TypeId.int64:
      case TypeId.uint64:
        if (func.callConv.arch.is32Bit) {
          // Convert a 64-bit return value to two 32-bit return values.
          pack[0].initTypeId(TypeId.uint32);
          pack[1].initTypeId(_typeIdOfValue(typeId.value - 2));
        }
      default:
        break;
    }
  }

  /// `init_func_detail()`.
  static AsmJitError initFuncDetail(
      FuncDetail func, FuncSignature signature, int registerSize) {
    final cc = func.callConv;
    final arch = cc.arch;
    var stackOffset = cc.spillZoneSize;
    final argCount = func.argCount;

    // Up to two return values can be returned in GP registers.
    const gpReturnIndexes = [0, 2, Reg.kIdBad, Reg.kIdBad]; // AX, DX

    if (func.hasRet()) {
      unpackValues(func, func.rets);
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final typeId = func.rets[valueIndex].typeId;

        // Terminate at the first void type (end of the pack).
        if (typeId == TypeId.void_) break;

        final ret = func.rets[valueIndex];
        switch (typeId) {
          case TypeId.int64:
          case TypeId.uint64:
            if (gpReturnIndexes[valueIndex] != Reg.kIdBad) {
              ret.initReg(RegType.gp64, gpReturnIndexes[valueIndex], typeId);
            } else {
              return AsmJitError.invalidState;
            }

          case TypeId.int8:
          case TypeId.int16:
          case TypeId.int32:
            if (gpReturnIndexes[valueIndex] != Reg.kIdBad) {
              ret.initReg(
                  RegType.gp32, gpReturnIndexes[valueIndex], TypeId.int32);
            } else {
              return AsmJitError.invalidState;
            }

          case TypeId.uint8:
          case TypeId.uint16:
          case TypeId.uint32:
            if (gpReturnIndexes[valueIndex] != Reg.kIdBad) {
              ret.initReg(
                  RegType.gp32, gpReturnIndexes[valueIndex], TypeId.uint32);
            } else {
              return AsmJitError.invalidState;
            }

          case TypeId.float32:
          case TypeId.float64:
            final regType = arch.is32Bit ? RegType.x86St : RegType.vec128;
            ret.initReg(regType, valueIndex, typeId);

          case TypeId.float80:
            // 80-bit floats are always returned by FP0.
            ret.initReg(RegType.x86St, valueIndex, typeId);

          case TypeId.mmx32:
          case TypeId.mmx64:
            // MM registers are returned through XMM (SystemV) or GPQ (Win64).
            var regType = RegType.x86Mm;
            var regIndex = valueIndex;
            if (arch.is64Bit) {
              regType = cc.strategy == CallConvStrategy.defaultStrategy
                  ? RegType.vec128
                  : RegType.gp64;
              regIndex = cc.strategy == CallConvStrategy.defaultStrategy
                  ? valueIndex
                  : gpReturnIndexes[valueIndex];

              if (regIndex == Reg.kIdBad) return AsmJitError.invalidState;
            }

            ret.initReg(regType, regIndex, typeId);

          default:
            ret.initReg(vecTypeIdToRegType(typeId), valueIndex, typeId);
        }
      }
    }

    switch (cc.strategy) {
      case CallConvStrategy.x64Windows:
      case CallConvStrategy.x64VectorCall:
        // Both X64 and VectorCall behave similarly - arguments are indexed
        // from left to right. The position of the argument determines in
        // which register the argument is allocated, so it's either GP or one
        // of XMM/YMM/ZMM registers.
        //
        //       [       X64       ] [VecCall]
        // Index: #0   #1   #2   #3   #4   #5
        //
        // GP   : RCX  RDX  R8   R9
        // VEC  : XMM0 XMM1 XMM2 XMM3 XMM4 XMM5
        //
        // For example function `f(int a, double b, int c, double d)` will
        // be:
        //
        //        (a)  (b)  (c)  (d)
        //        RCX  XMM1 R8   XMM3
        //
        // Unused vector registers are used by HVA.
        final isVectorCall = cc.strategy == CallConvStrategy.x64VectorCall;

        for (var argIndex = 0; argIndex < argCount; argIndex++) {
          unpackValues(func, func.args[argIndex]);

          for (var valueIndex = 0;
              valueIndex < Globals.kMaxValuePack;
              valueIndex++) {
            final arg = func.args[argIndex][valueIndex];

            // Terminate if there are no more arguments in the pack.
            if (!arg.isInitialized) break;

            final typeId = arg.typeId;
            final size = typeId.sizeInBytes;

            if (typeId.isInt || typeId.isMmx) {
              var regId = Reg.kIdBad;

              if (argIndex < CallConv.kMaxRegArgsPerGroup) {
                regId = cc.passedOrder(RegGroup.gp)[argIndex];
              }

              if (regId != Reg.kIdBad) {
                final regType =
                    size <= 4 && !typeId.isMmx ? RegType.gp32 : RegType.gp64;
                arg.assignRegData(regType, regId);
                func.addUsedRegs(RegGroup.gp, support.bitMask(regId));
              } else {
                arg.assignStackOffset(stackOffset);
                stackOffset += 8;
              }
              continue;
            }

            if (typeId.isFloat || typeId.isVec) {
              var regId = Reg.kIdBad;

              if (argIndex < CallConv.kMaxRegArgsPerGroup) {
                regId = cc.passedOrder(RegGroup.vec)[argIndex];
              }

              if (regId != Reg.kIdBad) {
                // X64-ABI doesn't allow vector types (XMM|YMM|ZMM) to be
                // passed via registers, however, VectorCall was designed for
                // that purpose.
                if (typeId.isFloat || isVectorCall) {
                  final regType = vecTypeIdToRegType(typeId);
                  arg.assignRegData(regType, regId);
                  func.addUsedRegs(RegGroup.vec, support.bitMask(regId));
                  continue;
                }
              }

              // Passed via stack if the argument is float/double or
              // indirectly. The trap is - if the argument is passed
              // indirectly, the address can be passed via register, if the
              // argument's index has GP one.
              if (typeId.isFloat) {
                arg.assignStackOffset(stackOffset);
              } else {
                final gpRegId = cc.passedOrder(RegGroup.gp)[argIndex];
                if (gpRegId != Reg.kIdBad) {
                  arg.assignRegData(RegType.gp64, gpRegId);
                } else {
                  arg.assignStackOffset(stackOffset);
                }
                arg.addFlags(FuncValueBits.kFlagIsIndirect);
              }

              // Always 8 bytes (float/double/pointer).
              stackOffset += 8;
              continue;
            }
          }
        }

      default:
        var gpzPos = 0;
        var vecPos = 0;

        for (var argIndex = 0; argIndex < argCount; argIndex++) {
          unpackValues(func, func.args[argIndex]);

          for (var valueIndex = 0;
              valueIndex < Globals.kMaxValuePack;
              valueIndex++) {
            final arg = func.args[argIndex][valueIndex];

            // Terminate if there are no more arguments in the pack.
            if (!arg.isInitialized) break;

            final typeId = arg.typeId;

            if (typeId.isInt) {
              var regId = Reg.kIdBad;

              if (gpzPos < CallConv.kMaxRegArgsPerGroup) {
                regId = cc.passedOrder(RegGroup.gp)[gpzPos];
              }

              if (regId != Reg.kIdBad) {
                final regType = typeId.value <= TypeId.uint32.value
                    ? RegType.gp32
                    : RegType.gp64;
                arg.assignRegData(regType, regId);
                func.addUsedRegs(RegGroup.gp, support.bitMask(regId));
                gpzPos++;
              } else {
                final size = support.max<int>(typeId.sizeInBytes, registerSize);
                arg.assignStackOffset(stackOffset);
                stackOffset += size;
              }
              continue;
            }

            if (typeId.isFloat || typeId.isVec) {
              var regId = Reg.kIdBad;

              if (vecPos < CallConv.kMaxRegArgsPerGroup) {
                regId = cc.passedOrder(RegGroup.vec)[vecPos];
              }

              if (typeId.isFloat) {
                // If this is a float, but `kFlagPassFloatsByVec` is false, we
                // have to use stack instead. This should be only used by
                // 32-bit calling conventions.
                if (!cc.hasFlag(CallConvFlags.kPassFloatsByVec)) {
                  regId = Reg.kIdBad;
                }
              } else {
                // Pass vector registers via stack if this is a variable
                // arguments function. This should be only used by 32-bit
                // calling conventions.
                if (signature.hasVarArgs &&
                    cc.hasFlag(CallConvFlags.kPassVecByStackIfVA)) {
                  regId = Reg.kIdBad;
                }
              }

              if (regId != Reg.kIdBad) {
                arg.initTypeId(typeId);
                arg.assignRegData(vecTypeIdToRegType(typeId), regId);
                func.addUsedRegs(RegGroup.vec, support.bitMask(regId));
                vecPos++;
              } else {
                final size = typeId.sizeInBytes;
                arg.assignStackOffset(stackOffset);
                stackOffset += size;
              }
              continue;
            }
          }
        }
    }

    func.setArgStackSize(stackOffset);
    return AsmJitError.ok;
  }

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
