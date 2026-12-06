/// AsmJit instruction API: validation, read/write information and CPU
/// features of instructions.
///
/// Port of `OpRWFlags`, `OpRWInfo`, `InstRWFlags`, `InstRWInfo`,
/// `CpuRWFlags`, `InstControlFlow`, `InstSameRegHint`, `ValidationFlags` and
/// `InstAPI` (asmjit/core/inst.h, inst.cpp). The x86 implementations are
/// `x86Validate()`, `x86QueryFeatures()` (x86/x86_inst_api.dart) and
/// `x86QueryRWInfo()` (x86/x86_rw_info.dart); the AArch64 ones are in
/// arm/a64_inst_api.dart and the RISC-V ones (no upstream counterpart) in
/// riscv/rv_inst_api.dart.
library;

import '../arm/a64_inst_api.dart';
import '../arm32/a32_inst_api.dart';
import '../riscv/rv_inst_api.dart';
import '../x86/x86_inst_api.dart';
import '../runtime/cpuinfo.dart' show CpuFeatures;
import '../x86/x86_rw_info.dart';
import 'arch.dart';
import 'error.dart';
import 'operand.dart';

/// `OpRWFlags`.
abstract final class OpRWFlags {
  static const int kNone = 0;
  static const int kRead = 0x00000001;
  static const int kWrite = 0x00000002;
  static const int kRW = 0x00000003;
  static const int kRegMem = 0x00000004;
  static const int kConsecutive = 0x00000008;
  static const int kZExt = 0x00000010;
  static const int kUnique = 0x00000080;
  static const int kRegPhysId = 0x00000100;
  static const int kMemPhysId = 0x00000200;
  static const int kMemFake = 0x00000400;
  static const int kMemBaseRead = 0x00001000;
  static const int kMemBaseWrite = 0x00002000;
  static const int kMemBaseRW = 0x00003000;
  static const int kMemIndexRead = 0x00004000;
  static const int kMemIndexWrite = 0x00008000;
  static const int kMemIndexRW = 0x0000C000;
  static const int kMemBasePreModify = 0x00010000;
  static const int kMemBasePostModify = 0x00020000;
}

/// `InstRWFlags`.
abstract final class InstRWFlags {
  static const int kNone = 0;
  static const int kMovOp = 0x00000001;
}

/// `CpuRWFlags`: CPU flags read or written by an instruction.
abstract final class CpuRWFlags {
  static const int kNone = 0x00000000;
  static const int kOF = 0x00000001;
  static const int kCF = 0x00000002;
  static const int kZF = 0x00000004;
  static const int kSF = 0x00000008;
  static const int kX86_CF = kCF;
  static const int kX86_OF = kOF;
  static const int kX86_SF = kSF;
  static const int kX86_ZF = kZF;
  static const int kX86_AF = 0x00000100;
  static const int kX86_PF = 0x00000200;
  static const int kX86_DF = 0x00000400;
  static const int kX86_IF = 0x00000800;
  static const int kX86_AC = 0x00001000;
  static const int kX86_C0 = 0x00010000;
  static const int kX86_C1 = 0x00020000;
  static const int kX86_C2 = 0x00040000;
  static const int kX86_C3 = 0x00080000;
  static const int kARM_V = kOF;
  static const int kARM_C = kCF;
  static const int kARM_Z = kZF;
  static const int kARM_N = kSF;
  static const int kARM_Q = 0x00000100;
  static const int kARM_GE = 0x00000200;
}

/// `ValidationFlags`: options of [InstAPI.validate].
abstract final class ValidationFlags {
  static const int kNone = 0;

  /// Allow virtual registers in the instruction.
  static const int kEnableVirtRegs = 0x01;
}

/// `InstControlFlow`.
abstract final class InstControlFlow {
  static const int kRegular = 0;
  static const int kJump = 1;
  static const int kBranch = 2;
  static const int kCall = 3;
  static const int kReturn = 4;
}

/// `InstSameRegHint`.
abstract final class InstSameRegHint {
  static const int kNone = 0;
  static const int kRO = 1;
  static const int kWO = 2;
}

/// Physical id meaning "none" (`Reg::kIdBad`).
const int _kIdBad = 0xFF;

int _lsbMask(int n) => n >= 64 ? -1 : (1 << n) - 1;

/// `OpRWInfo`: read/write information of one operand.
class OpRWInfo {
  int opFlags = 0;
  int physId = _kIdBad;
  int rmSize = 0;
  int consecutiveLeadCount = 0;
  int readByteMask = 0;
  int writeByteMask = 0;
  int extendByteMask = 0;

  /// The state of a new object.
  void _init() {
    opFlags = 0;
    physId = _kIdBad;
    rmSize = 0;
    consecutiveLeadCount = 0;
    readByteMask = 0;
    writeByteMask = 0;
    extendByteMask = 0;
  }

  /// `reset()`.
  void clear() {
    opFlags = 0;
    physId = 0;
    rmSize = 0;
    consecutiveLeadCount = 0;
    readByteMask = 0;
    writeByteMask = 0;
    extendByteMask = 0;
  }

  /// `reset(op_flags, register_size, phys_id)`.
  void reset(int flags, int registerSize, [int phys = _kIdBad]) {
    opFlags = flags;
    physId = phys;
    rmSize = (flags & OpRWFlags.kRegMem) != 0 ? registerSize : 0;
    consecutiveLeadCount = 0;
    final mask = _lsbMask(registerSize < 64 ? registerSize : 64);
    readByteMask = (flags & OpRWFlags.kRead) != 0 ? mask : 0;
    writeByteMask = (flags & OpRWFlags.kWrite) != 0 ? mask : 0;
    extendByteMask = 0;
  }

  bool hasOpFlag(int flag) => (opFlags & flag) != 0;
  void addOpFlags(int flags) => opFlags |= flags;
  void clearOpFlags(int flags) => opFlags &= ~flags;

  bool get isRead => hasOpFlag(OpRWFlags.kRead);
  bool get isWrite => hasOpFlag(OpRWFlags.kWrite);
  bool get isReadWrite => (opFlags & OpRWFlags.kRW) == OpRWFlags.kRW;
  bool get isReadOnly => (opFlags & OpRWFlags.kRW) == OpRWFlags.kRead;
  bool get isWriteOnly => (opFlags & OpRWFlags.kRW) == OpRWFlags.kWrite;
  bool get isUnique => hasOpFlag(OpRWFlags.kUnique);
  bool get hasPhysId => physId != _kIdBad;

  @override
  String toString() => 'OpRWInfo(flags: 0x${opFlags.toRadixString(16)}, '
      'phys: $physId, r: 0x${readByteMask.toRadixString(16)}, '
      'w: 0x${writeByteMask.toRadixString(16)}, '
      'ext: 0x${extendByteMask.toRadixString(16)})';
}

/// `InstRWInfo`: read/write information of an instruction.
class InstRWInfo {
  int instFlags = 0;
  int opCount = 0;
  String rmFeature = '';

  /// CPU flags read ([CpuRWFlags]).
  int readFlags = 0;

  /// CPU flags written or undefined ([CpuRWFlags]).
  int writeFlags = 0;
  final OpRWInfo extraReg = OpRWInfo();
  final List<OpRWInfo> operands = List.generate(6, (_) => OpRWInfo());

  /// Resets this object to the state of a new one (the register
  /// allocator's CFG builders query every instruction into one object, as
  /// upstream's `InstRWInfo` on the stack, instead of allocating one with
  /// its seven operand infos per instruction).
  void reset() {
    instFlags = 0;
    opCount = 0;
    rmFeature = '';
    readFlags = 0;
    writeFlags = 0;
    extraReg._init();
    for (final op in operands) {
      op._init();
    }
  }

  bool hasInstFlag(int flag) => (instFlags & flag) != 0;
  OpRWInfo operand(int i) => operands[i];
}

/// `InstAPI` (asmjit/core/inst.cpp): dispatches to the architecture.
///
/// An instruction is given as upstream `BaseInst` + operands: the id of the
/// architecture's instruction database ([instId]), the [operands]
/// (registers, memory operands, integers or `Imm` immediates and labels;
/// `null` is a none operand), the instruction [options] (`InstOptions`,
/// e.g. `X86EmitOptions`) and the [extraReg] (the AVX-512 `{k}` selector or
/// the REP counter).
abstract final class InstAPI {
  /// `BaseInst::kIdNone`: no instruction. Upstream reserves the id 0 for
  /// it; the ids of the port's databases start at 0, so it is -1 here.
  static const int kIdNone = -1;

  /// `InstAPI::string_to_inst_id()`: the id of the instruction named [s] in
  /// the database of [arch], or [kIdNone].
  static int stringToInstId(Arch arch, String s) {
    if (arch == Arch.x86 || arch == Arch.x64) {
      return x86StringToInstId(s);
    }
    if (arch == Arch.aarch64) {
      return a64StringToInstId(s);
    }
    if (arch == Arch.riscv64) {
      return rvStringToInstId(s);
    }
    if (arch == Arch.arm) {
      return a32StringToInstId(s);
    }
    return kIdNone;
  }

  /// `InstAPI::validate()`.
  static AsmJitError validate(Arch arch, int instId, List<Object?> operands,
      {int options = 0, BaseReg? extraReg, int validationFlags = 0}) {
    if (arch == Arch.x86 || arch == Arch.x64) {
      return x86Validate(arch == Arch.x64, instId, operands,
          options: options,
          extraReg: extraReg,
          validationFlags: validationFlags);
    }
    if (arch == Arch.aarch64) {
      return a64Validate(instId, operands,
          options: options,
          extraReg: extraReg,
          validationFlags: validationFlags);
    }
    if (arch == Arch.riscv64) {
      return rvValidate(instId, operands, validationFlags: validationFlags);
    }
    if (arch == Arch.arm) {
      return a32Validate(instId, operands, validationFlags: validationFlags);
    }
    return AsmJitError.invalidArch;
  }

  /// `InstAPI::query_rw_info()`.
  static AsmJitError queryRWInfo(
      Arch arch, int instId, List<Object> operands, InstRWInfo out,
      {int options = 0, BaseReg? extraReg}) {
    if (operands.length > 6) return AsmJitError.invalidArgument;
    if (arch == Arch.x86 || arch == Arch.x64) {
      return x86QueryRWInfo(arch == Arch.x64, instId, operands, out,
              options: options, extraReg: extraReg)
          ? AsmJitError.ok
          : AsmJitError.invalidInstruction;
    }
    if (arch == Arch.aarch64) {
      return a64QueryRWInfo(instId, operands, out);
    }
    if (arch == Arch.riscv64) {
      return rvQueryRWInfo(instId, operands, out);
    }
    if (arch == Arch.arm) {
      return a32QueryRWInfo(instId, operands, out);
    }
    return AsmJitError.invalidArch;
  }

  /// `InstAPI::query_features()`.
  static AsmJitError queryFeatures(
      Arch arch, int instId, List<Object?> operands, CpuFeatures out,
      {int options = 0, BaseReg? extraReg}) {
    if (arch == Arch.x86 || arch == Arch.x64) {
      return x86QueryFeatures(instId, operands, out,
          options: options, extraReg: extraReg);
    }
    if (arch == Arch.aarch64) {
      return a64QueryFeatures(instId, operands, out);
    }
    // RISC-V: the port has no RISC-V CPU features; [out] is left untouched.
    if (arch == Arch.riscv64) return AsmJitError.ok;
    if (arch == Arch.arm) {
      return a32QueryFeatures(instId, operands, out);
    }
    return AsmJitError.invalidArch;
  }
}
