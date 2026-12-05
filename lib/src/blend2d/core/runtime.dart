// Port of blend2d/core/runtime.h, runtime_p.h and runtime.cpp.
//
// Initialization: upstream runs `bl_runtime_init()` from a static
// initializer; the port runs it lazily the first time the object defaults
// table is used (see `blObjectDefaults` in object.dart), or explicitly with
// [blRuntimeInit]. Modules register their defaults from their `*RtInit()`
// functions, called by [blRuntimeInit] in upstream's order: a module that
// gets ported adds its call to [_blRuntimeInitModules].
//
// System information (CPU features, vendor, brand, thread count) comes from
// asmjit's `CpuInfo.host()` like upstream and is detected lazily on the
// first query (so that creating objects never runs CPU detection).
//
// Not ported: `bl_result_from_posix_error()` / `bl_result_from_win_error()`
// (errno values are OS specific; Dart reports I/O errors as exceptions).

import 'dart:io' show stderr;

import 'package:asmjit/asmjit.dart' show ArmFeature, CpuInfo, X86Feature;

import 'api.dart';
import 'array.dart' show blArrayRtInit;
import 'bitarray.dart' show blBitArrayRtInit;
import 'bitset.dart' show blBitSetRtInit;
import 'context.dart' show blContextRtInit;
import 'gradient.dart' show blGradientRtInit;
import 'font.dart' show blFontRtInit;
import 'fontdata.dart' show blFontDataRtInit;
import 'fontface.dart' show blFontFaceRtInit;
import 'fontmanager.dart' show blFontManagerRtInit;
import 'fontfeaturesettings.dart' show blFontFeatureSettingsRtInit;
import 'fontvariationsettings.dart' show blFontVariationSettingsRtInit;
import 'image.dart' show blImageRtInit;
import 'imagecodec.dart' show blImageCodecRtInit, blRegisterBuiltInCodecs;
import 'imagedecoder.dart' show blImageDecoderRtInit;
import 'imageencoder.dart' show blImageEncoderRtInit;
import 'pattern.dart' show blPatternRtInit;
import 'result.dart';
import 'string.dart' show blStringRtInit;
import '../pipeline/reference/fixedpiperuntime.dart'
    show blStaticPipelineRtInit;
import '../pixelops/funcs.dart' show blPixelOpsRtInit;
import '../opentype/otface.dart' show blOpenTypeRtInit;
import '../threading/futex.dart' show blFutexRtInit;

/// `BLRuntimeLimits`.
abstract final class BLRuntimeLimits {
  /// Maximum width and height of an image.
  static const int kMaxImageSize = 65535;

  /// Maximum number of threads for asynchronous operations.
  static const int kMaxThreadCount = 32;
}

/// `BLRuntimeInfoType`.
abstract final class BLRuntimeInfoType {
  static const int kBuild = 0;
  static const int kSystem = 1;
  static const int kResource = 2;
  static const int kMaxValue = 2;
}

/// `BLRuntimeBuildType`.
abstract final class BLRuntimeBuildType {
  static const int kDebug = 0;
  static const int kRelease = 1;
}

/// `BLRuntimeCpuArch`.
abstract final class BLRuntimeCpuArch {
  static const int kUnknown = 0;
  static const int kX86 = 1;
  static const int kArm = 2;
  static const int kMips = 3;
}

/// `BLRuntimeCpuFeatures`.
abstract final class BLRuntimeCpuFeatures {
  static const int kX86Sse2 = 0x00000001;
  static const int kX86Sse3 = 0x00000002;
  static const int kX86Ssse3 = 0x00000004;
  static const int kX86Sse4_1 = 0x00000008;
  static const int kX86Sse4_2 = 0x00000010;
  static const int kX86Avx = 0x00000020;
  static const int kX86Avx2 = 0x00000040;
  static const int kX86Avx512 = 0x00000080;
  static const int kArmAsimd = 0x00000001;
  static const int kArmCrc32 = 0x00000002;
  static const int kArmPmull = 0x00000004;
}

/// `BLRuntimeCleanupFlags`.
abstract final class BLRuntimeCleanupFlags {
  static const int kNoFlags = 0;
  static const int kObjectPool = 0x00000001;
  static const int kZeroedPool = 0x00000002;
  static const int kThreadPool = 0x00000010;
  static const int kEverything = 0xFFFFFFFF;
}

/// `BLRuntimeBuildInfo`.
final class BLRuntimeBuildInfo {
  int majorVersion = 0;
  int minorVersion = 0;
  int patchVersion = 0;
  int buildType = 0;
  int baselineCpuFeatures = 0;
  int supportedCpuFeatures = 0;
  int maxImageSize = 0;
  int maxThreadCount = 0;
  String compilerInfo = '';

  void reset() {
    majorVersion = 0;
    minorVersion = 0;
    patchVersion = 0;
    buildType = 0;
    baselineCpuFeatures = 0;
    supportedCpuFeatures = 0;
    maxImageSize = 0;
    maxThreadCount = 0;
    compilerInfo = '';
  }
}

/// `BLRuntimeSystemInfo`.
final class BLRuntimeSystemInfo {
  int cpuArch = 0;
  int cpuFeatures = 0;
  int coreCount = 0;
  int threadCount = 0;
  int threadStackSize = 0;
  int removed = 0;
  int allocationGranularity = 0;
  String cpuVendor = '';
  String cpuBrand = '';

  void reset() {
    cpuArch = 0;
    cpuFeatures = 0;
    coreCount = 0;
    threadCount = 0;
    threadStackSize = 0;
    removed = 0;
    allocationGranularity = 0;
    cpuVendor = '';
    cpuBrand = '';
  }

  void copyFrom(BLRuntimeSystemInfo other) {
    cpuArch = other.cpuArch;
    cpuFeatures = other.cpuFeatures;
    coreCount = other.coreCount;
    threadCount = other.threadCount;
    threadStackSize = other.threadStackSize;
    removed = other.removed;
    allocationGranularity = other.allocationGranularity;
    cpuVendor = other.cpuVendor;
    cpuBrand = other.cpuBrand;
  }
}

/// `BLRuntimeResourceInfo`.
final class BLRuntimeResourceInfo {
  int vmUsed = 0;
  int vmReserved = 0;
  int vmOverhead = 0;
  int vmBlockCount = 0;
  int zmUsed = 0;
  int zmReserved = 0;
  int zmOverhead = 0;
  int zmBlockCount = 0;
  int dynamicPipelineCount = 0;

  void reset() {
    vmUsed = 0;
    vmReserved = 0;
    vmOverhead = 0;
    vmBlockCount = 0;
    zmUsed = 0;
    zmReserved = 0;
    zmOverhead = 0;
    zmBlockCount = 0;
    dynamicPipelineCount = 0;
  }
}

/// `BLRuntimeCpuVendor`.
abstract final class BLRuntimeCpuVendor {
  static const int kUnknown = 0;
  static const int kAmd = 1;
  static const int kIntel = 2;
  static const int kVia = 3;
}

/// `BLRuntimeCpuHints`.
abstract final class BLRuntimeCpuHints {
  static const int kFastAvx256 = 0x00000001;
  static const int kFastPshufb = 0x00000010;
  static const int kFastPmulld = 0x00000020;
}

/// `BLRuntimeOptimizationInfo`.
final class BLRuntimeOptimizationInfo {
  int cpuVendor = 0;
  int cpuHints = 0;

  bool hasCpuHint(int hint) => (cpuHints & hint) != 0;
  bool get hasFastAvx256 => hasCpuHint(BLRuntimeCpuHints.kFastAvx256);
  bool get hasFastPshufb => hasCpuHint(BLRuntimeCpuHints.kFastPshufb);
  bool get hasFastPmulld => hasCpuHint(BLRuntimeCpuHints.kFastPmulld);
}

/// `BLRuntimeFeaturesInfo`.
final class BLRuntimeFeaturesInfo {
  int futexEnabled = 0;
}

typedef BLRuntimeShutdownFunc = void Function(BLRuntimeContext rt);
typedef BLRuntimeCleanupFunc = void Function(
    BLRuntimeContext rt, int cleanupFlags);
typedef BLRuntimeResourceInfoFunc = void Function(
    BLRuntimeContext rt, BLRuntimeResourceInfo resourceInfo);

/// `BLRuntimeContext`.
final class BLRuntimeContext {
  int refCount = 0;

  BLRuntimeSystemInfo? _systemInfo;
  BLRuntimeOptimizationInfo? _optimizationInfo;
  final BLRuntimeFeaturesInfo featuresInfo = BLRuntimeFeaturesInfo();

  final List<BLRuntimeShutdownFunc> shutdownHandlers =
      <BLRuntimeShutdownFunc>[];
  final List<BLRuntimeCleanupFunc> cleanupHandlers = <BLRuntimeCleanupFunc>[];
  final List<BLRuntimeResourceInfoFunc> resourceInfoHandlers =
      <BLRuntimeResourceInfoFunc>[];

  /// `system_info` (detected on first use).
  BLRuntimeSystemInfo get systemInfo =>
      _systemInfo ??= _blRuntimeInitSystemInfo();

  /// `optimization_info` (detected on first use).
  BLRuntimeOptimizationInfo get optimizationInfo =>
      _optimizationInfo ??= _blRuntimeInitOptimizationInfo();
}

/// `bl_runtime_context`.
final BLRuntimeContext blRuntimeContext = BLRuntimeContext();

/// `bl_runtime_is_32bit()` (64-bit size model, see api.dart).
bool blRuntimeIs32Bit() => blTargetArchBits < 64;

bool blRuntimeHasSse2(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kX86Sse2) != 0;
bool blRuntimeHasSse3(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kX86Sse3) != 0;
bool blRuntimeHasSsse3(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kX86Ssse3) != 0;
bool blRuntimeHasSse4_1(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kX86Sse4_1) != 0;
bool blRuntimeHasSse4_2(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kX86Sse4_2) != 0;
bool blRuntimeHasAvx(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kX86Avx) != 0;
bool blRuntimeHasAvx2(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kX86Avx2) != 0;
bool blRuntimeHasAvx512(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kX86Avx512) != 0;

/// `bl_runtime_has_asimd()`: AArch64 always has ASIMD (upstream's AArch64
/// builds define `BL_TARGET_OPT_ASIMD`).
bool blRuntimeHasAsimd(BLRuntimeContext rt) =>
    rt.systemInfo.cpuArch == BLRuntimeCpuArch.kArm ||
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kArmAsimd) != 0;
bool blRuntimeHasCrc32(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kArmCrc32) != 0;
bool blRuntimeHasPmull(BLRuntimeContext rt) =>
    (rt.systemInfo.cpuFeatures & BLRuntimeCpuFeatures.kArmPmull) != 0;

// BLRuntime - Build Information
// =============================

/// `bl_runtime_build_info`. The port has no compile-time SIMD code paths,
/// so the baseline and supported CPU features are empty (the JIT pipeline
/// will report what it supports when it's ported).
BLRuntimeBuildInfo _blRuntimeBuildInfo() => BLRuntimeBuildInfo()
  ..majorVersion = blVersion >> 16
  ..minorVersion = (blVersion >> 8) & 0xFF
  ..patchVersion = blVersion & 0xFF
  ..buildType = BLRuntimeBuildType.kRelease
  ..baselineCpuFeatures = 0
  ..supportedCpuFeatures = 0
  ..maxImageSize = BLRuntimeLimits.kMaxImageSize
  ..maxThreadCount = BLRuntimeLimits.kMaxThreadCount
  ..compilerInfo = 'Dart';

// BLRuntime - System Information
// ==============================

/// `bl_runtime_detect_cpu_features()`.
int blRuntimeDetectCpuFeatures(CpuInfo asmCpuInfo) {
  int features = 0;

  if (asmCpuInfo.arch.isX86Family) {
    if (asmCpuInfo.hasFeature(X86Feature.kSSE2)) {
      features |= BLRuntimeCpuFeatures.kX86Sse2;
    }
    if (asmCpuInfo.hasFeature(X86Feature.kSSE3)) {
      features |= BLRuntimeCpuFeatures.kX86Sse3;
    }
    if (asmCpuInfo.hasFeature(X86Feature.kSSSE3)) {
      features |= BLRuntimeCpuFeatures.kX86Ssse3;
    }
    if (asmCpuInfo.hasFeature(X86Feature.kSSE4_1)) {
      features |= BLRuntimeCpuFeatures.kX86Sse4_1;
    }

    if (asmCpuInfo.hasFeature(X86Feature.kSSE4_2) &&
        asmCpuInfo.hasFeature(X86Feature.kPCLMULQDQ)) {
      features |= BLRuntimeCpuFeatures.kX86Sse4_2;

      if (asmCpuInfo.hasFeature(X86Feature.kAVX)) {
        features |= BLRuntimeCpuFeatures.kX86Avx;

        if (asmCpuInfo.hasFeature(X86Feature.kAVX2) &&
            asmCpuInfo.hasFeature(X86Feature.kBMI) &&
            asmCpuInfo.hasFeature(X86Feature.kBMI2) &&
            asmCpuInfo.hasFeature(X86Feature.kPOPCNT)) {
          features |= BLRuntimeCpuFeatures.kX86Avx2;

          if (asmCpuInfo.hasFeature(X86Feature.kAVX512_F) &&
              asmCpuInfo.hasFeature(X86Feature.kAVX512_BW) &&
              asmCpuInfo.hasFeature(X86Feature.kAVX512_CD) &&
              asmCpuInfo.hasFeature(X86Feature.kAVX512_DQ) &&
              asmCpuInfo.hasFeature(X86Feature.kAVX512_VL)) {
            features |= BLRuntimeCpuFeatures.kX86Avx512;
          }
        }
      }
    }
  } else if (asmCpuInfo.arch.isArmFamily) {
    if (asmCpuInfo.hasFeature(ArmFeature.kCRC32)) {
      features |= BLRuntimeCpuFeatures.kArmCrc32;
    }
    if (asmCpuInfo.hasFeature(ArmFeature.kPMULL)) {
      features |= BLRuntimeCpuFeatures.kArmPmull;
    }
  }

  return features;
}

BLRuntimeSystemInfo _blRuntimeInitSystemInfo() {
  final BLRuntimeSystemInfo info = BLRuntimeSystemInfo();
  final CpuInfo asmCpuInfo = CpuInfo.host();

  info.cpuArch = asmCpuInfo.arch.isX86Family
      ? BLRuntimeCpuArch.kX86
      : asmCpuInfo.arch.isArmFamily
          ? BLRuntimeCpuArch.kArm
          : BLRuntimeCpuArch.kUnknown;

  info.cpuFeatures = blRuntimeDetectCpuFeatures(asmCpuInfo);
  info.coreCount = asmCpuInfo.hwThreadCount;
  info.threadCount = asmCpuInfo.hwThreadCount;
  info.cpuVendor = _truncate(asmCpuInfo.vendor, 16);
  info.cpuBrand = _truncate(asmCpuInfo.brand, 64);

  // Dart can't query the page size / minimum thread stack size portably;
  // the port uses the common 4kB page and upstream's minimum (128kB).
  info.allocationGranularity = 4096;
  const int kMinStackKiB = 128;
  info.threadStackSize = 0;
  final int stack = info.threadStackSize > kMinStackKiB * 1024
      ? info.threadStackSize
      : kMinStackKiB * 1024;
  info.threadStackSize = (stack + info.allocationGranularity - 1) &
      ~(info.allocationGranularity - 1);
  return info;
}

String _truncate(String s, int bytes) =>
    s.length < bytes ? s : s.substring(0, bytes - 1);

BLRuntimeOptimizationInfo _blRuntimeInitOptimizationInfo() {
  final BLRuntimeOptimizationInfo info = BLRuntimeOptimizationInfo();
  final CpuInfo asmCpuInfo = CpuInfo.host();

  if (asmCpuInfo.arch.isX86Family) {
    if (asmCpuInfo.isVendor('AMD')) {
      info.cpuVendor = BLRuntimeCpuVendor.kAmd;
      info.cpuHints |= BLRuntimeCpuHints.kFastPshufb;
      info.cpuHints |= BLRuntimeCpuHints.kFastPmulld;
    } else if (asmCpuInfo.isVendor('INTEL')) {
      info.cpuVendor = BLRuntimeCpuVendor.kIntel;
      info.cpuHints |= BLRuntimeCpuHints.kFastPshufb;
    } else if (asmCpuInfo.isVendor('VIA')) {
      info.cpuVendor = BLRuntimeCpuVendor.kVia;
      info.cpuHints |= BLRuntimeCpuHints.kFastPshufb;
      info.cpuHints |= BLRuntimeCpuHints.kFastPmulld;
    } else {
      // Assume all other CPUs are okay.
      info.cpuHints |= BLRuntimeCpuHints.kFastPshufb;
      info.cpuHints |= BLRuntimeCpuHints.kFastPmulld;
    }
  }
  return info;
}

// BLRuntime - API - Initialization & Shutdown
// ===========================================

bool _blRuntimeInitialized = false;

/// Runs [blRuntimeInit] once (called by the object defaults accessor).
void blRuntimeEnsureInitialized() {
  if (!_blRuntimeInitialized) blRuntimeInit();
}

/// Calls the `*_rt_init()` functions of the ported modules in the order of
/// upstream's `bl_runtime_init()`.
void _blRuntimeInitModules(BLRuntimeContext rt) {
  blFutexRtInit(rt);
  // bl_thread_rt_init (no virtual tables in the port), bl_thread_pool_rt_init
  // (the global pool is created on first use, see threadpool.dart),
  // bl_zero_allocator_rt_init, bl_compression_rt_init.
  blPixelOpsRtInit(rt);
  blBitArrayRtInit(rt);
  blBitSetRtInit(rt);
  blArrayRtInit(rt);
  blStringRtInit(rt);
  // bl_transform_rt_init, bl_path_rt_init.
  blImageRtInit(rt);
  blImageCodecRtInit(rt);
  blImageDecoderRtInit(rt);
  blImageEncoderRtInit(rt);
  // bl_image_scale_rt_init.
  blPatternRtInit(rt);
  blGradientRtInit(rt);
  blFontFeatureSettingsRtInit(rt);
  blFontVariationSettingsRtInit(rt);
  blFontDataRtInit(rt);
  blFontFaceRtInit(rt);
  blOpenTypeRtInit(rt);
  blFontRtInit(rt);
  blFontManagerRtInit(rt);
  blStaticPipelineRtInit(rt);
  // bl_dynamic_pipeline_rt_init.
  blContextRtInit(rt);
  blRegisterBuiltInCodecs(rt);
}

/// `bl_runtime_init()`.
BLResult blRuntimeInit() {
  final BLRuntimeContext rt = blRuntimeContext;
  if (rt.refCount++ != 0) return BLResultCode.kSuccess;

  _blRuntimeInitialized = true;
  _blRuntimeInitModules(rt);
  return BLResultCode.kSuccess;
}

/// `bl_runtime_shutdown()`.
BLResult blRuntimeShutdown() {
  final BLRuntimeContext rt = blRuntimeContext;
  if (--rt.refCount != 0) return BLResultCode.kSuccess;

  for (int i = rt.shutdownHandlers.length - 1; i >= 0; i--) {
    rt.shutdownHandlers[i](rt);
  }
  rt.shutdownHandlers.clear();
  rt.cleanupHandlers.clear();
  rt.resourceInfoHandlers.clear();
  _blRuntimeInitialized = false;
  return BLResultCode.kSuccess;
}

/// `bl_runtime_cleanup()`.
BLResult blRuntimeCleanup(int cleanupFlags) {
  final BLRuntimeContext rt = blRuntimeContext;
  for (final BLRuntimeCleanupFunc f in rt.cleanupHandlers) {
    f(rt, cleanupFlags);
  }
  return BLResultCode.kSuccess;
}

/// `BLRuntime::query_build_info()`.
BLResult blRuntimeQueryBuildInfo(BLRuntimeBuildInfo out) {
  final BLRuntimeBuildInfo src = _blRuntimeBuildInfo();
  out
    ..majorVersion = src.majorVersion
    ..minorVersion = src.minorVersion
    ..patchVersion = src.patchVersion
    ..buildType = src.buildType
    ..baselineCpuFeatures = src.baselineCpuFeatures
    ..supportedCpuFeatures = src.supportedCpuFeatures
    ..maxImageSize = src.maxImageSize
    ..maxThreadCount = src.maxThreadCount
    ..compilerInfo = src.compilerInfo;
  return BLResultCode.kSuccess;
}

/// `BLRuntime::query_system_info()`.
BLResult blRuntimeQuerySystemInfo(BLRuntimeSystemInfo out) {
  blRuntimeEnsureInitialized();
  out.copyFrom(blRuntimeContext.systemInfo);
  return BLResultCode.kSuccess;
}

/// `BLRuntime::query_resource_info()`.
BLResult blRuntimeQueryResourceInfo(BLRuntimeResourceInfo out) {
  blRuntimeEnsureInitialized();
  final BLRuntimeContext rt = blRuntimeContext;
  out.reset();
  for (final BLRuntimeResourceInfoFunc f in rt.resourceInfoHandlers) {
    f(rt, out);
  }
  return BLResultCode.kSuccess;
}

/// `bl_runtime_query_info()`: [infoOut] must be the object matching
/// [infoType].
BLResult blRuntimeQueryInfo(int infoType, Object infoOut) {
  switch (infoType) {
    case BLRuntimeInfoType.kBuild:
      return blRuntimeQueryBuildInfo(infoOut as BLRuntimeBuildInfo);
    case BLRuntimeInfoType.kSystem:
      return blRuntimeQuerySystemInfo(infoOut as BLRuntimeSystemInfo);
    case BLRuntimeInfoType.kResource:
      return blRuntimeQueryResourceInfo(infoOut as BLRuntimeResourceInfo);
    default:
      return blMakeError(BLResultCode.kErrorInvalidValue);
  }
}

/// `bl_runtime_message_out()`.
BLResult blRuntimeMessageOut(String msg) {
  stderr.write(msg);
  return BLResultCode.kSuccess;
}

/// `bl_runtime_failure()` - upstream aborts; the port throws.
Never blRuntimeFailure(String msg) {
  blRuntimeMessageOut(msg);
  throw StateError(msg);
}

/// `bl_runtime_assertion_failure()`.
Never blRuntimeAssertionFailure(String file, int line, String msg) =>
    blRuntimeFailure(
        "[Blend2D] ASSERTION FAILURE: '$msg' at '$file' [line $line]\n");
