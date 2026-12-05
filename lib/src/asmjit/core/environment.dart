/// AsmJit Environment
///
/// Represents the target environment for code generation.
/// Ported from asmjit/core/environment.h / environment.cpp.
library;

import 'dart:io' show Platform;
import 'dart:typed_data' show Endian;

import 'arch.dart';

/// The environment of the code generated (`Environment`): the
/// architecture, sub-architecture, vendor, platform, ABI, object format
/// and floating point ABI, with the `is_*()` helpers of upstream.
///
/// The endianness comes from [arch] as upstream (`is_little_endian()`).
class Environment {
  /// Target architecture (`arch()`).
  final Arch arch;

  /// Sub-architecture (`sub_arch()`).
  final SubArch subArch;

  /// Vendor (`vendor()`).
  final Vendor vendor;

  /// Target platform (`platform()`).
  final TargetPlatform platform;

  /// Platform ABI (`platform_abi()`).
  final PlatformABI platformABI;

  /// Object format (`object_format()`).
  final ObjectFormat objectFormat;

  /// Float ABI (`float_abi()`).
  final FloatABI floatABI;

  /// Creates an environment (`Environment(arch, sub_arch, vendor, platform,
  /// platform_abi, object_format, float_abi)`); everything but [arch]
  /// defaults to unknown (hard float), as upstream.
  const Environment({
    required this.arch,
    this.subArch = SubArch.unknown,
    this.vendor = Vendor.unknown,
    this.platform = TargetPlatform.unknown,
    this.platformABI = PlatformABI.unknown,
    this.objectFormat = ObjectFormat.unknown,
    this.floatABI = FloatABI.hardFloat,
  });

  /// The environment of the host (`Environment::host()`): the host
  /// architecture, platform and ABI, unknown object format.
  factory Environment.host() {
    return Environment(
      arch: Arch.host,
      subArch: SubArch.host,
      vendor: Vendor.host,
      platform: TargetPlatform.host,
      platformABI: PlatformABI.host,
      objectFormat: ObjectFormat.unknown,
      floatABI: FloatABI.host,
    );
  }

  /// An x64 environment with the SysV ABI (port convenience: upstream
  /// `Environment(Arch::kX64)` for JIT code; SysV as it is not Windows).
  factory Environment.x64SysV() {
    return const Environment(arch: Arch.x64, objectFormat: ObjectFormat.jit);
  }

  /// An x64 environment with the Windows ABI (port convenience).
  factory Environment.x64Windows() {
    return const Environment(
      arch: Arch.x64,
      platform: TargetPlatform.windows,
      platformABI: PlatformABI.msvc,
      objectFormat: ObjectFormat.jit,
    );
  }

  /// A 32-bit x86 environment (port convenience).
  factory Environment.x86() {
    return const Environment(arch: Arch.x86, objectFormat: ObjectFormat.jit);
  }

  /// An AArch64 environment with the ABI of the host (port convenience).
  factory Environment.aarch64() {
    return Environment(
      arch: Arch.aarch64,
      platformABI: PlatformABI.host,
      objectFormat: ObjectFormat.jit,
    );
  }

  /// A 32-bit ARM (A32) environment with the ABI of the host (port
  /// convenience).
  factory Environment.arm() {
    return Environment(
      arch: Arch.arm,
      platformABI: PlatformABI.host,
      objectFormat: ObjectFormat.jit,
    );
  }

  /// Tests whether the environment is empty, all fields zero (`is_empty()`).
  bool get isEmpty =>
      arch == Arch.unknown &&
      subArch == SubArch.unknown &&
      vendor == Vendor.unknown &&
      platform == TargetPlatform.unknown &&
      platformABI == PlatformABI.unknown &&
      objectFormat == ObjectFormat.unknown &&
      floatABI == FloatABI.hardFloat;

  /// Tests whether the environment is initialized, which means it must have
  /// a valid architecture (`is_initialized()`).
  bool get isInitialized => arch != Arch.unknown;

  /// `is_arch_x86()`.
  bool get isArchX86 => arch == Arch.x86;

  /// `is_arch_x64()`.
  bool get isArchX64 => arch == Arch.x64;

  /// `is_arch_arm()`.
  bool get isArchArm => arch.isArm;

  /// `is_arch_thumb()`.
  bool get isArchThumb => arch.isThumb;

  /// `is_arch_aarch64()`.
  bool get isArchAArch64 => arch.isAArch64;

  /// `is_arch_mips32()`.
  bool get isArchMips32 => arch.isMips32;

  /// `is_arch_mips64()`.
  bool get isArchMips64 => arch.isMips64;

  /// `is_arch_riscv32()`.
  bool get isArchRiscv32 => arch == Arch.riscv32;

  /// `is_arch_riscv64()`.
  bool get isArchRiscv64 => arch == Arch.riscv64;

  /// Whether the architecture is 32-bit (`is_32bit()`).
  bool get is32Bit => arch.is32Bit;

  /// Whether the architecture is 64-bit (`is_64bit()`).
  bool get is64Bit => arch.is64Bit;

  /// `is_little_endian()`.
  bool get isLittleEndian => arch.isLittleEndian;

  /// `is_big_endian()`.
  bool get isBigEndian => arch.isBigEndian;

  /// The byte order of [arch].
  Endian get endian => isBigEndian ? Endian.big : Endian.little;

  /// `is_family_x86()`.
  bool get isX86Family => arch.isX86Family;

  /// `is_family_arm()`.
  bool get isArmFamily => arch.isArmFamily;

  /// `is_family_aarch32()`.
  bool get isAArch32Family => arch.isAArch32Family;

  /// `is_family_aarch64()`.
  bool get isAArch64Family => arch.isAArch64Family;

  /// `is_family_mips()`.
  bool get isMipsFamily => arch.isMipsFamily;

  /// `is_family_riscv()`.
  bool get isRiscvFamily => arch.isRiscvFamily;

  /// Architecture family (port-only).
  ArchFamily get archFamily => arch.family;

  /// `is_platform_windows()`.
  bool get isPlatformWindows => platform == TargetPlatform.windows;

  /// `is_platform_linux()`.
  bool get isPlatformLinux => platform == TargetPlatform.linux;

  /// `is_platform_hurd()`.
  bool get isPlatformHurd => platform == TargetPlatform.hurd;

  /// `is_platform_haiku()`.
  bool get isPlatformHaiku => platform == TargetPlatform.haiku;

  /// `is_platform_bsd()`.
  bool get isPlatformBsd => platform.isBsd;

  /// `is_platform_apple()`.
  bool get isPlatformApple => platform.isApple;

  /// `is_msvc_abi()`.
  bool get isMsvcAbi => platformABI == PlatformABI.msvc;

  /// `is_gnu_abi()`.
  bool get isGnuAbi => platformABI == PlatformABI.gnu;

  /// `is_darwin_abi()`.
  bool get isDarwinAbi => platformABI == PlatformABI.darwin;

  /// Returns a calculated stack alignment for this environment
  /// (`stack_alignment()`): 16 on 64-bit targets; in 32-bit mode 16 on
  /// Linux, BSD, Apple and Haiku, 8 on ARM and 4 otherwise.
  int get stackAlignment {
    if (is64Bit) {
      // Assume 16-byte alignment on any 64-bit target.
      return 16;
    }

    // The following platforms use 16-byte alignment in 32-bit mode.
    if (isPlatformLinux ||
        isPlatformBsd ||
        isPlatformApple ||
        isPlatformHaiku) {
      return 16;
    }

    if (isArmFamily) return 8;

    // Bail to 4-byte alignment if we don't know.
    return 4;
  }

  /// Returns a native register size of this architecture
  /// (`register_size()`).
  int get registerSize => arch.registerSize;

  /// Returns whether [arch] is valid (`is_valid_arch()`).
  static bool isValidArch(Arch arch) => arch != Arch.unknown;

  /// Returns whether [arch] is defined (`is_defined_arch()`; every [Arch]
  /// value is).
  static bool isDefinedArch(Arch arch) => true;

  /// Returns the register size for [arch] (`reg_size_of_arch()`).
  static int regSizeOfArch(Arch arch) => arch.registerSize;

  /// Returns whether [arch] is a 32-bit architecture (`is_32bit(arch)`).
  static bool is32BitArch(Arch arch) => arch.is32Bit;

  /// The calling convention the port's x86 helpers use (port-only): Win64
  /// on Windows or with the MSVC ABI (as upstream `x86::CallConv` init),
  /// SysV64 otherwise; AAPCS64 and cdecl for AArch64 and x86.
  CallingConvention get callingConvention {
    if (arch == Arch.x64) {
      return isPlatformWindows || isMsvcAbi
          ? CallingConvention.win64
          : CallingConvention.sysV64;
    }
    return PlatformABI.callingConventionFor(arch);
  }

  /// Returns the architecture traits for this environment.
  ArchTraits get traits => ArchTraits.forArch(arch);

  /// Creates a copy with modified fields.
  Environment copyWith({
    Arch? arch,
    SubArch? subArch,
    Vendor? vendor,
    TargetPlatform? platform,
    PlatformABI? platformABI,
    ObjectFormat? objectFormat,
    FloatABI? floatABI,
  }) {
    return Environment(
      arch: arch ?? this.arch,
      subArch: subArch ?? this.subArch,
      vendor: vendor ?? this.vendor,
      platform: platform ?? this.platform,
      platformABI: platformABI ?? this.platformABI,
      objectFormat: objectFormat ?? this.objectFormat,
      floatABI: floatABI ?? this.floatABI,
    );
  }

  /// `equals()`.
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Environment &&
        other.arch == arch &&
        other.subArch == subArch &&
        other.vendor == vendor &&
        other.platform == platform &&
        other.platformABI == platformABI &&
        other.objectFormat == objectFormat &&
        other.floatABI == floatABI;
  }

  @override
  int get hashCode => Object.hash(
      arch, subArch, vendor, platform, platformABI, objectFormat, floatABI);

  @override
  String toString() {
    return 'Environment('
        'arch: $arch, '
        'platform: $platform, '
        'abi: $platformABI'
        ')';
  }
}

/// Platform - runtime environment or operating system (`Platform`), the
/// values of upstream.
enum TargetPlatform {
  /// Unknown platform (`kUnknown`).
  unknown,

  /// Windows OS (`kWindows`).
  windows,

  /// Other platform that is not Windows, most likely POSIX based
  /// (`kOther`).
  other,

  /// Linux OS (`kLinux`).
  linux,

  /// GNU/Hurd OS (`kHurd`).
  hurd,

  /// FreeBSD OS (`kFreeBSD`).
  freeBsd,

  /// OpenBSD OS (`kOpenBSD`).
  openBsd,

  /// NetBSD OS (`kNetBSD`).
  netBsd,

  /// DragonFly BSD OS (`kDragonFlyBSD`).
  dragonFlyBsd,

  /// Haiku OS (`kHaiku`).
  haiku,

  /// Apple OSX (`kOSX`).
  osx,

  /// Apple iOS (`kIOS`).
  ios,

  /// Apple TVOS (`kTVOS`).
  tvos,

  /// Apple WatchOS (`kWatchOS`).
  watchos,

  /// Emscripten platform (`kEmscripten`).
  emscripten;

  /// `Platform::kHost`: Android is Linux (with the Android ABI) and
  /// Fuchsia is other, as upstream.
  static TargetPlatform get host {
    if (Platform.isWindows) return TargetPlatform.windows;
    if (Platform.isLinux || Platform.isAndroid) return TargetPlatform.linux;
    if (Platform.isMacOS) return TargetPlatform.osx;
    if (Platform.isIOS) return TargetPlatform.ios;
    return TargetPlatform.other;
  }

  /// Whether this is Windows.
  bool get isWindows => this == TargetPlatform.windows;

  /// Whether this is any BSD (`is_platform_bsd()`).
  bool get isBsd =>
      this == TargetPlatform.freeBsd ||
      this == TargetPlatform.openBsd ||
      this == TargetPlatform.netBsd ||
      this == TargetPlatform.dragonFlyBsd;

  /// Whether this is any Apple platform (`is_platform_apple()`).
  bool get isApple =>
      this == TargetPlatform.osx ||
      this == TargetPlatform.ios ||
      this == TargetPlatform.tvos ||
      this == TargetPlatform.watchos;
}
