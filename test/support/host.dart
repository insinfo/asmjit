import 'dart:io' show Platform;

import 'package:asmjit/asmjit.dart';

/// True when the test process runs on an x86-64 host.
final bool hostIsX64 = Environment.host().arch == Arch.x64;

/// `skip:` value for tests that execute JIT-compiled x86-64 machine code.
///
/// Running x86 code on a non-x86 host (e.g. macOS/Linux arm64) crashes or
/// hangs the test isolate, so these tests must be skipped there.
final Object skipUnlessX64Host =
    hostIsX64 ? false : 'requires an x86-64 host (executes x86 JIT code)';

/// True when the test process runs on an x86 host, 32-bit (ia32) or 64-bit.
final bool hostIsX86 = hostIsX64 || Environment.host().arch == Arch.x86;

/// `skip:` value for tests that execute JIT-compiled x86 machine code built
/// for the host environment (32-bit code on an ia32 host, as upstream's
/// compiler tests run on a 32-bit x86 host).
final Object skipUnlessX86Host =
    hostIsX86 ? false : 'requires an x86 host (executes x86 JIT code)';

/// True when the test process runs on an AArch64 host.
final bool hostIsA64 = Environment.host().arch == Arch.aarch64;

/// `skip:` value for tests that execute JIT-compiled AArch64 machine code.
final Object skipUnlessA64Host =
    hostIsA64 ? false : 'requires an AArch64 host (executes A64 JIT code)';

/// True when the test process runs on a RISC-V 64 host (Linux riscv64,
/// natively or under QEMU as the linux-riscv64 CI job).
final bool hostIsRiscv64 = Environment.host().arch == Arch.riscv64;

/// `skip:` value for tests that execute JIT-compiled RISC-V 64 machine code.
final Object skipUnlessRiscv64Host = hostIsRiscv64
    ? false
    : 'requires a RISC-V 64 host (executes RV64 JIT code)';

/// True when the test process runs on a 32-bit ARM Linux host (AArch32;
/// the CI runs the linux-arm32 job under QEMU).
final bool hostIsArm32 =
    Environment.host().arch == Arch.arm && Platform.isLinux;

/// `skip:` value for tests that execute JIT-compiled A32 machine code.
final Object skipUnlessArm32Host = hostIsArm32
    ? false
    : 'requires a 32-bit ARM Linux host (executes A32 JIT code)';

/// x86-64 environment for IR/encoding tests that build x86 code without
/// executing it: the host environment on x86-64 hosts, otherwise an x86-64
/// environment for the host OS (so ABI-dependent expectations still match).
Environment x64TestEnv() {
  if (hostIsX64) return Environment.host();
  return Environment.host().platform == TargetPlatform.windows
      ? Environment.x64Windows()
      : Environment.x64SysV();
}

/// Environment for portable (UniCompiler) IR tests that build code without
/// executing it: the host environment on AArch64 hosts, otherwise
/// [x64TestEnv] (so the tests also run on ia32, arm32, riscv64, ... hosts,
/// which UniCompiler does not target).
Environment ujitTestEnv() => hostIsA64 ? Environment.host() : x64TestEnv();

/// `skip:` value for tests that execute JIT code through the portable
/// UniCompiler path (x86-64 or AArch64 hosts).
final Object skipUnlessJitHost =
    hostIsX64 || hostIsA64 ? false : 'requires an x86-64 or AArch64 host';

/// The x86 features of the host when it is x86-64 (the process executes
/// x86-64 JIT code), otherwise no feature: the ids of `CpuInfo.host()` are
/// `ArmFeature` ids on ARM hosts and there is no detection on other hosts.
final CpuFeaturesX86 hostX86Features =
    hostIsX64 ? CpuInfo.host().features.x86 : CpuFeatures().x86;

/// True when the host runs the AVX-512 paths of the UniCompiler: an x86-64
/// CPU (and OS) with AVX2 and AVX-512 F, CD, BW, DQ and VL, the set upstream
/// `UniCompiler::_init_extensions()` requires to enable `AVXExt::kAVX512`.
/// Tests that execute AVX-512 code must be skipped otherwise (a SIGILL
/// aborts the whole test process).
final bool hostHasUjitAvx512 = () {
  final f = hostX86Features;
  return f.hasAvx2 &&
      f.hasAvx512F &&
      f.hasAvx512Cd &&
      f.hasAvx512Bw &&
      f.hasAvx512Dq &&
      f.hasAvx512Vl;
}();
