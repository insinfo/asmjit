/// AsmJit Architecture Definitions
///
/// Ported from asmjit/core/archtraits.h and environment.h: [Arch] and the
/// other enums of [Environment] with upstream's values, and [ArchTraits].
library;

import 'dart:ffi' show Abi;
import 'dart:io' show Platform;

import 'operand.dart';
import 'reg_type.dart';
import 'type.dart';

/// Architecture family (port-only grouping of [Arch], see the
/// `Environment::is_family_*()` helpers upstream).
enum ArchFamily {
  unknown(0),
  x86(1),
  arm(2),
  aarch64(3),
  riscv(4),
  mips(5),
  loongarch(6);

  final int value;
  const ArchFamily(this.value);
}

/// Instruction set architecture (`Arch`), with the values of upstream
/// (asmjit/core/archtraits.h): bit 0 of [value] is set for 32-bit
/// architectures (`k32BitMask`) and values from [armBe] (`kBigEndian`) up
/// are big endian.
enum Arch {
  /// Unknown or uninitialized ISA (`kUnknown`).
  unknown(0, ArchFamily.unknown),

  /// 32-bit X86 ISA (`kX86`).
  x86(1, ArchFamily.x86),

  /// 64-bit X86 ISA, also known as X64, X86_64, and AMD64 (`kX64`).
  x64(2, ArchFamily.x86),

  /// 32-bit RISC-V ISA (`kRISCV32`).
  riscv32(3, ArchFamily.riscv),

  /// 64-bit RISC-V ISA (`kRISCV64`).
  riscv64(4, ArchFamily.riscv),

  /// 32-bit ARM ISA, little endian (`kARM`).
  arm(5, ArchFamily.arm),

  /// 64-bit ARM ISA, little endian (`kAArch64`).
  aarch64(6, ArchFamily.aarch64),

  /// 32-bit ARM ISA in Thumb mode, little endian (`kThumb`).
  thumb(7, ArchFamily.arm),

  /// 64-bit LoongArch (`kLA64`).
  la64(8, ArchFamily.loongarch),

  /// 32-bit MIPS ISA, little endian (`kMIPS32_LE`).
  mips32Le(9, ArchFamily.mips),

  /// 64-bit MIPS ISA, little endian (`kMIPS64_LE`).
  mips64Le(10, ArchFamily.mips),

  /// 32-bit ARM ISA, big endian (`kARM_BE`).
  armBe(11, ArchFamily.arm),

  /// 64-bit ARM ISA, big endian (`kAArch64_BE`).
  aarch64Be(12, ArchFamily.aarch64),

  /// 32-bit ARM ISA in Thumb mode, big endian (`kThumb_BE`).
  thumbBe(13, ArchFamily.arm),

  /// 32-bit MIPS ISA, big endian (`kMIPS32_BE`).
  mips32Be(15, ArchFamily.mips),

  /// 64-bit MIPS ISA, big endian (`kMIPS64_BE`).
  mips64Be(16, ArchFamily.mips);

  /// The upstream value (`uint32_t(arch)`).
  final int value;

  /// The family of the architecture (port-only).
  final ArchFamily family;

  const Arch(this.value, this.family);

  /// `Arch::kMaxValue`.
  static const Arch maxValue = Arch.mips64Be;

  /// `Arch::k32BitMask`.
  static const int k32BitMask = 0x01;

  /// `Arch::kBigEndian`: the first big endian architecture.
  static const Arch bigEndian = Arch.armBe;

  /// The architecture of the upstream [value], or [Arch.unknown].
  static Arch fromValue(int value) {
    for (final a in values) {
      if (a.value == value) return a;
    }
    return Arch.unknown;
  }

  /// `Environment::is_32bit(arch)`.
  bool get is32Bit => (value & k32BitMask) == k32BitMask;

  /// `Environment::is_64bit(arch)`: bit 0 clear (as upstream, also true for
  /// [Arch.unknown]).
  bool get is64Bit => (value & k32BitMask) == 0;

  /// `Environment::is_little_endian(arch)`.
  bool get isLittleEndian => value < bigEndian.value;

  /// `Environment::is_big_endian(arch)`.
  bool get isBigEndian => value >= bigEndian.value;

  /// `Environment::is_arch_thumb(arch)`.
  bool get isThumb => this == Arch.thumb || this == Arch.thumbBe;

  /// `Environment::is_arch_arm(arch)`.
  bool get isArm => this == Arch.arm || this == Arch.armBe;

  /// `Environment::is_arch_aarch64(arch)`.
  bool get isAArch64 => this == Arch.aarch64 || this == Arch.aarch64Be;

  /// `Environment::is_arch_mips32(arch)`.
  bool get isMips32 => this == Arch.mips32Le || this == Arch.mips32Be;

  /// `Environment::is_arch_mips64(arch)`.
  bool get isMips64 => this == Arch.mips64Le || this == Arch.mips64Be;

  /// `Environment::is_family_x86(arch)`.
  bool get isX86Family => this == Arch.x86 || this == Arch.x64;

  /// `Environment::is_family_aarch32(arch)`.
  bool get isAArch32Family => isArm || isThumb;

  /// `Environment::is_family_aarch64(arch)`.
  bool get isAArch64Family => isAArch64;

  /// `Environment::is_family_arm(arch)`.
  bool get isArmFamily => isAArch32Family || isAArch64Family;

  /// `Environment::is_family_riscv(arch)`.
  bool get isRiscvFamily => this == Arch.riscv32 || this == Arch.riscv64;

  /// `Environment::is_family_mips(arch)`.
  bool get isMipsFamily => isMips32 || isMips64;

  /// `Environment::reg_size_of_arch(arch)`.
  int get registerSize => is32Bit ? 4 : 8;

  /// `Arch::kHost`: the architecture the Dart VM runs on.
  static Arch get host {
    final abi = Abi.current();
    switch (abi) {
      case Abi.windowsX64:
      case Abi.linuxX64:
      case Abi.macosX64:
      case Abi.fuchsiaX64:
      case Abi.androidX64:
        return Arch.x64;
      case Abi.windowsArm64:
      case Abi.linuxArm64:
      case Abi.macosArm64:
      case Abi.fuchsiaArm64:
      case Abi.androidArm64:
      case Abi.iosArm64:
        return Arch.aarch64;
      case Abi.windowsIA32:
      case Abi.linuxIA32:
      case Abi.androidIA32:
        return Arch.x86;
      case Abi.linuxArm:
      case Abi.androidArm:
        return Arch.arm;
      case Abi.linuxRiscv64:
      case Abi.fuchsiaRiscv64:
        return Arch.riscv64;
      case Abi.linuxRiscv32:
        return Arch.riscv32;
      default:
        return Arch.unknown;
    }
  }
}

/// Sub-architecture (`SubArch`): upstream defines only `kUnknown`.
enum SubArch {
  /// Unknown or uninitialized architecture sub-type (`kUnknown`).
  unknown;

  /// `SubArch::kHost`.
  static SubArch get host => SubArch.unknown;
}

/// CPU vendor (`Vendor`): upstream defines only `kUnknown`.
enum Vendor {
  /// Unknown or uninitialized (generic) vendor (`kUnknown`).
  unknown;

  /// `Vendor::kHost`.
  static Vendor get host => Vendor.unknown;
}

/// Platform ABI (`PlatformABI`), the values of upstream.
enum PlatformABI {
  /// Unknown or uninitialized environment (`kUnknown`).
  unknown,

  /// Microsoft ABI (`kMSVC`).
  msvc,

  /// GNU ABI (`kGNU`).
  gnu,

  /// Android Environment / ABI (`kAndroid`).
  android,

  /// Cygwin ABI (`kCygwin`).
  cygwin,

  /// Darwin ABI (`kDarwin`).
  darwin;

  /// `PlatformABI::kHost`: MSVC on Windows (the Dart VM is built with it),
  /// Darwin on Apple platforms, Android on Android and GNU on Linux.
  static PlatformABI get host {
    if (Platform.isWindows) return PlatformABI.msvc;
    if (Platform.isAndroid) return PlatformABI.android;
    if (Platform.isLinux || Platform.isFuchsia) return PlatformABI.gnu;
    if (Platform.isMacOS || Platform.isIOS) return PlatformABI.darwin;
    return PlatformABI.unknown;
  }

  /// Gets the calling convention ABI for the architecture (port-only).
  ///
  /// - x64 on Windows → win64
  /// - x64 on other platforms → sysv
  /// - aarch64 → aapcs64
  /// - x86 → cdecl
  static CallingConvention callingConventionFor(Arch arch) {
    if (arch == Arch.x64) {
      return Platform.isWindows
          ? CallingConvention.win64
          : CallingConvention.sysV64;
    }
    if (arch == Arch.aarch64) {
      return CallingConvention.aapcs64;
    }
    if (arch == Arch.x86) {
      return CallingConvention.cdecl;
    }
    return CallingConvention.unknown;
  }
}

/// Object format (`ObjectFormat`), the values of upstream.
enum ObjectFormat {
  /// Unknown or uninitialized object format (`kUnknown`).
  unknown,

  /// JIT code generation object, most likely `JitRuntime` or a custom
  /// `Target` implementation (`kJIT`).
  jit,

  /// Executable and linkable format (ELF) (`kELF`).
  elf,

  /// Common object file format (`kCOFF`).
  coff,

  /// Extended COFF object format (`kXCOFF`).
  xcoff,

  /// Mach object file format (`kMachO`).
  machO,
}

/// Floating point ABI (`FloatABI`), the values of upstream.
enum FloatABI {
  /// Hard float (`kHardFloat`).
  hardFloat,

  /// Soft float (`kSoftFloat`).
  softFloat;

  /// `FloatABI::kHost`.
  static FloatABI get host => FloatABI.hardFloat;
}

/// Calling convention.
enum CallingConvention {
  /// Unknown calling convention.
  unknown,

  /// C declaration (x86).
  cdecl,

  /// Standard call (x86 Windows).
  stdcall,

  /// Fast call (x86 Windows).
  fastcall,

  /// This call (x86 Windows).
  thiscall,

  /// Microsoft x64 ABI (Windows x64).
  win64,

  /// System V AMD64 ABI (Unix x64).
  sysV64,

  /// ARM AAPCS (32-bit ARM).
  aapcs,

  /// ARM AAPCS64 (64-bit ARM).
  aapcs64,

  /// RISC-V calling convention.
  riscv,
}

/// Instruction hints of a register group (`InstHints`).
abstract final class InstHints {
  /// No feature hints (`kNoHints`).
  static const int kNoHints = 0;

  /// Architecture supports a register swap by using a single instruction
  /// (`kRegSwap`).
  static const int kRegSwap = 0x01;

  /// Architecture provides push/pop instructions (`kPushPop`).
  static const int kPushPop = 0x02;
}

/// `A32InstId.kMov` (lib/src/asmjit/arm32/a32_inst_db.g.dart), checked by
/// test/asmjit/a32_assembler_test.dart.
const int _kA32InstIdMov = 85;

/// Bit mask of [types] (`1u << uint32_t(RegType::k...)`).
int _regTypeMask(List<RegType> types) {
  var mask = 0;
  for (final t in types) {
    mask |= 1 << t.value;
  }
  return mask;
}

/// Architecture traits (`ArchTraits`): the values of upstream's
/// `x86_arch_traits`, `x64_arch_traits`, `a64_arch_traits` and
/// `no_arch_traits`, and the port's [riscv64].
///
/// [movId] and [xchgId] are port additions (the ids of the port's
/// databases the register allocator emits moves and swaps with).
class ArchTraits {
  /// `Reg::kIdBad`: no register.
  static const int kIdBad = 0xFF;

  /// The architecture these traits belong to.
  final Arch arch;

  /// Stack pointer register id (`sp_reg_id()`).
  final int spRegId;

  /// Frame pointer register id (`fp_reg_id()`).
  final int fpRegId;

  /// Link register id (`link_reg_id()`), [kIdBad] if none.
  final int linkRegId;

  /// Instruction pointer (or program counter) register id, if accessible
  /// (`pc_reg_id()`), [kIdBad] if not.
  final int pcRegId;

  /// Hardware stack alignment requirement (`hw_stack_alignment()`).
  final int hwStackAlignment;

  /// Minimum addressable offset on stack guaranteed for all instructions
  /// (`min_stack_offset()`).
  final int minStackOffset;

  /// Maximum addressable offset on stack depending on specific instruction
  /// (`max_stack_offset()`).
  final int maxStackOffset;

  /// Bit mask of the supported register types (`_supported_reg_types`,
  /// bit `RegType.value`).
  final int supportedRegTypes;

  /// Instruction hints of each register group (`_inst_hints`, by
  /// `RegGroup.index`).
  final List<int> instHints;

  /// `_type_id_to_reg_type`: the register type of the scalar type ids, by
  /// `TypeId.value`.
  final Map<TypeId, RegType> _typeIdToRegType;

  /// Default MOV instruction ID (port addition).
  final int movId;

  /// Default XCHG instruction ID (port addition).
  final int xchgId;

  const ArchTraits._({
    required this.arch,
    required this.spRegId,
    required this.fpRegId,
    required this.linkRegId,
    required this.pcRegId,
    required this.hwStackAlignment,
    required this.minStackOffset,
    required this.maxStackOffset,
    required this.supportedRegTypes,
    required this.instHints,
    required Map<TypeId, RegType> typeIdToRegType,
    this.movId = 0,
    this.xchgId = 0,
  }) : _typeIdToRegType = typeIdToRegType;

  /// Register size of [arch] (`Environment::reg_size_of_arch()`).
  int get registerSize => arch.registerSize;

  /// Tests whether the architecture has a link register (`has_link_reg()`).
  bool get hasLinkReg => linkRegId != kIdBad;

  /// Instruction hints of [group] (`inst_feature_hints()`).
  int instFeatureHints(RegGroup group) =>
      group.index < instHints.length ? instHints[group.index] : 0;

  /// Tests whether [group] has the instruction hint [feature]
  /// (`has_inst_hint()`).
  bool hasInstHint(RegGroup group, int feature) =>
      (instFeatureHints(group) & feature) != 0;

  /// Tests whether the architecture swaps registers of [group] with a
  /// single instruction (`has_inst_reg_swap()`).
  bool hasRegSwap(RegGroup group) => hasInstHint(group, InstHints.kRegSwap);

  /// Tests whether the architecture has push/pop instructions for [group]
  /// (`has_inst_push_pop()`; GP registers by default).
  bool hasInstPushPop([RegGroup group = RegGroup.gp]) =>
      hasInstHint(group, InstHints.kPushPop);

  /// Tests whether the architecture provides the register [type]
  /// (`has_reg_type()`).
  bool hasRegType(RegType type) => (supportedRegTypes >> type.value) & 1 != 0;

  /// The register type of the scalar type [typeId]
  /// (`_type_id_to_reg_type`), [RegType.none] if there is none.
  RegType typeIdToRegType(TypeId typeId) =>
      _typeIdToRegType[typeId] ?? RegType.none;

  static const _x86RegTypes = [
    RegType.gp8Lo,
    RegType.gp8Hi,
    RegType.gp16,
    RegType.gp32,
    RegType.gp64,
    RegType.vec128,
    RegType.vec256,
    RegType.vec512,
    RegType.mask,
    RegType.segment,
    RegType.control,
    RegType.debug,
    RegType.x86Mm,
    RegType.x86St,
    RegType.x86Bnd,
    RegType.pc,
  ];

  /// `x86::x86_arch_traits`.
  static final x86 = ArchTraits._(
    arch: Arch.x86,
    spRegId: 4,
    fpRegId: 5,
    linkRegId: kIdBad,
    pcRegId: kIdBad,
    hwStackAlignment: 1,
    minStackOffset: 0x7FFFFFFF,
    maxStackOffset: 0x7FFFFFFF,
    supportedRegTypes: _regTypeMask(_x86RegTypes),
    instHints: const [InstHints.kRegSwap | InstHints.kPushPop, 0, 0, 0],
    typeIdToRegType: const {
      TypeId.int8: RegType.gp8Lo,
      TypeId.uint8: RegType.gp8Lo,
      TypeId.int16: RegType.gp16,
      TypeId.uint16: RegType.gp16,
      TypeId.int32: RegType.gp32,
      TypeId.uint32: RegType.gp32,
      TypeId.intPtr: RegType.gp32,
      TypeId.uintPtr: RegType.gp32,
      TypeId.float32: RegType.vec128,
      TypeId.float64: RegType.vec128,
      TypeId.mask8: RegType.mask,
      TypeId.mask16: RegType.mask,
      TypeId.mask32: RegType.mask,
      TypeId.mask64: RegType.mask,
      TypeId.mmx32: RegType.x86Mm,
      TypeId.mmx64: RegType.x86Mm,
    },
    movId: 57, // X86InstId.kMov
    xchgId: 114, // X86InstId.kXchg
  );

  /// `x86::x64_arch_traits`.
  static final x64 = ArchTraits._(
    arch: Arch.x64,
    spRegId: 4,
    fpRegId: 5,
    linkRegId: kIdBad,
    pcRegId: kIdBad,
    hwStackAlignment: 1,
    minStackOffset: 0x7FFFFFFF,
    maxStackOffset: 0x7FFFFFFF,
    supportedRegTypes: _regTypeMask([..._x86RegTypes, RegType.tile]),
    instHints: const [InstHints.kRegSwap | InstHints.kPushPop, 0, 0, 0],
    typeIdToRegType: const {
      TypeId.int8: RegType.gp8Lo,
      TypeId.uint8: RegType.gp8Lo,
      TypeId.int16: RegType.gp16,
      TypeId.uint16: RegType.gp16,
      TypeId.int32: RegType.gp32,
      TypeId.uint32: RegType.gp32,
      TypeId.int64: RegType.gp64,
      TypeId.uint64: RegType.gp64,
      TypeId.intPtr: RegType.gp64,
      TypeId.uintPtr: RegType.gp64,
      TypeId.float32: RegType.vec128,
      TypeId.float64: RegType.vec128,
      TypeId.mask8: RegType.mask,
      TypeId.mask16: RegType.mask,
      TypeId.mask32: RegType.mask,
      TypeId.mask64: RegType.mask,
      TypeId.mmx32: RegType.x86Mm,
      TypeId.mmx64: RegType.x86Mm,
    },
    movId: 57, // X86InstId.kMov
    xchgId: 114, // X86InstId.kXchg
  );

  /// `a64::a64_arch_traits`.
  static final aarch64 = ArchTraits._(
    arch: Arch.aarch64,
    spRegId: 31,
    fpRegId: 29,
    linkRegId: 30,
    pcRegId: kIdBad,
    hwStackAlignment: 16,
    minStackOffset: 4095,
    maxStackOffset: 65520,
    supportedRegTypes: _regTypeMask(const [
      RegType.gp32,
      RegType.gp64,
      RegType.vec8,
      RegType.vec16,
      RegType.vec32,
      RegType.vec64,
      RegType.vec128,
      RegType.mask,
    ]),
    instHints: const [InstHints.kPushPop, InstHints.kPushPop, 0, 0],
    typeIdToRegType: const {
      TypeId.int8: RegType.gp32,
      TypeId.uint8: RegType.gp32,
      TypeId.int16: RegType.gp32,
      TypeId.uint16: RegType.gp32,
      TypeId.int32: RegType.gp32,
      TypeId.uint32: RegType.gp32,
      TypeId.int64: RegType.gp64,
      TypeId.uint64: RegType.gp64,
      TypeId.intPtr: RegType.gp64,
      TypeId.uintPtr: RegType.gp64,
      TypeId.float32: RegType.vec32,
      TypeId.float64: RegType.vec64,
    },
    movId: 96, // A64InstId.kMov
  );

  /// RISC-V 64 traits (port addition: upstream has no RISC-V backend and
  /// gives `no_arch_traits` for `Arch::kRISCV64`). `sp` is `x2`, the frame
  /// pointer `s0` (`x8`) and the link register `ra` (`x1`); the stack is
  /// 16-byte aligned (psABI); loads and stores take a signed 12-bit offset.
  /// The integer types live in 64-bit registers (sign or zero extended);
  /// `f0`-`f31` hold `float` (NaN-boxed) and `double`. As upstream's
  /// AArch64 traits (AArch64 has no push/pop either), the GP and FP groups
  /// have [InstHints.kPushPop]: `FuncFrame.finalize()` then places the
  /// callee-saved registers at the top of the frame, where the RISC-V
  /// prolog saves them (`ra` at CFA-8, `s0` at CFA-16, as GCC and LLVM).
  static final riscv64 = ArchTraits._(
    arch: Arch.riscv64,
    spRegId: 2,
    fpRegId: 8,
    linkRegId: 1,
    pcRegId: kIdBad,
    hwStackAlignment: 16,
    minStackOffset: 2047,
    maxStackOffset: 2047,
    supportedRegTypes: _regTypeMask(const [RegType.gp64, RegType.vec64]),
    instHints: const [InstHints.kPushPop, InstHints.kPushPop, 0, 0],
    typeIdToRegType: const {
      TypeId.int8: RegType.gp64,
      TypeId.uint8: RegType.gp64,
      TypeId.int16: RegType.gp64,
      TypeId.uint16: RegType.gp64,
      TypeId.int32: RegType.gp64,
      TypeId.uint32: RegType.gp64,
      TypeId.int64: RegType.gp64,
      TypeId.uint64: RegType.gp64,
      TypeId.intPtr: RegType.gp64,
      TypeId.uintPtr: RegType.gp64,
      TypeId.float32: RegType.vec64,
      TypeId.float64: RegType.vec64,
    },
    movId: 260, // RVInstId.kMv
  );

  /// AArch32 (A32) traits. Upstream has no AArch32 backend (and no
  /// `a32_arch_traits`): the values follow the AAPCS (SP r13, FP r11, LR
  /// r14, PC r15, 8-byte stack alignment at public interfaces) and the
  /// 12-bit offsets of LDR/STR. Deviation from upstream, whose
  /// `ArchTraits::by_arch(Arch::kARM)` is `no_arch_traits`: [forArch]
  /// returns these, as the port's A32 backend generates code (Compiler,
  /// FuncFrame, register allocation) for [Arch.arm].
  static final arm = ArchTraits._(
    arch: Arch.arm,
    spRegId: 13,
    fpRegId: 11,
    linkRegId: 14,
    pcRegId: 15,
    hwStackAlignment: 8,
    minStackOffset: 4095,
    maxStackOffset: 4095,
    supportedRegTypes: _regTypeMask(const [
      RegType.gp32,
      RegType.vec32,
      RegType.vec64,
      RegType.vec128,
    ]),
    instHints: const [InstHints.kPushPop, InstHints.kPushPop, 0, 0],
    typeIdToRegType: const {
      TypeId.int8: RegType.gp32,
      TypeId.uint8: RegType.gp32,
      TypeId.int16: RegType.gp32,
      TypeId.uint16: RegType.gp32,
      TypeId.int32: RegType.gp32,
      TypeId.uint32: RegType.gp32,
      TypeId.intPtr: RegType.gp32,
      TypeId.uintPtr: RegType.gp32,
      TypeId.float32: RegType.vec32,
      TypeId.float64: RegType.vec64,
    },
    movId: _kA32InstIdMov,
  );

  static final Map<Arch, ArchTraits> _noArch = {};

  /// `no_arch_traits` (of [arch]).
  static ArchTraits _none(Arch arch) => _noArch[arch] ??= ArchTraits._(
        arch: arch,
        spRegId: kIdBad,
        fpRegId: kIdBad,
        linkRegId: kIdBad,
        pcRegId: kIdBad,
        hwStackAlignment: 0,
        minStackOffset: 0,
        maxStackOffset: 0,
        supportedRegTypes: 0,
        instHints: const [0, 0, 0, 0],
        typeIdToRegType: const {},
      );

  /// `ArchTraits::by_arch()`: the traits of [arch] (`no_arch_traits` for
  /// the architectures the port doesn't generate code for).
  static ArchTraits forArch(Arch arch) => switch (arch) {
        Arch.x86 => x86,
        Arch.x64 => x64,
        Arch.aarch64 => aarch64,
        Arch.riscv64 => riscv64,
        Arch.arm => arm,
        _ => _none(arch),
      };

  /// Returns traits for the host architecture.
  static ArchTraits get host => forArch(Arch.host);
}
