/// AsmJit CPU Info
///
/// Port of asmjit/core/cpuinfo.h and asmjit/core/cpuinfo.cpp: [CpuFeatures]
/// (a bit array of feature ids, [X86Feature] and [ArmFeature], with the
/// [CpuFeaturesX86] and [CpuFeaturesArm] views), [CpuHints] and [CpuInfo]
/// with the host detection of upstream:
///
///   * X86 | X86_64 - `cpuid` and `xgetbv` (executed through small JIT stubs,
///     upstream uses compiler intrinsics), all OSes.
///   * ARM32 | AArch64 - Linux and Android: HWCAPS (`getauxval(AT_HWCAP)`,
///     `getauxval(AT_HWCAP2)`); Apple: `sysctlbyname()` with the Apple family
///     id matrix; Windows: `IsProcessorFeaturePresent()`; other OSes: the
///     compile-time baseline.
///   * Other architectures - nothing is detected (`wasDetected` is false).
///
/// The detection functions taking the `cpuid` / HWCAPS / `sysctlbyname`
/// sources as arguments ([detectX86Cpu], [detectArmCpuViaHwCaps],
/// [detectArmCpuApple], [detectArmCpuWindows]) are public so that they can
/// be tested with recorded values (upstream: "an implementation that can
/// theoretically be tested / used in mocks").
library;

import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:typed_data';

import '../core/arch.dart';
import '../core/error.dart';
import 'libc.dart';
import 'virtmem.dart';

// =============================================================================
// CpuFeatures - Feature Ids
// =============================================================================

/// X86 CPU feature identifiers (`CpuFeatures::X86::Id`).
abstract final class X86Feature {
  /// No feature (never set, used internally).
  static const int kNone = 0;

  /// CPU has multi-threading capabilities.
  static const int kMT = 1;

  /// CPU has Not-Execute-Bit aka DEP (data-execution prevention).
  static const int kNX = 2;

  /// CPU has ADX (multi-precision add-carry instruction extensions).
  static const int kADX = 3;

  /// CPU has LOCK MOV R<->CR0 (supports 'MOV R<->CR8' via 'LOCK MOV R<->CR0' in 32-bit mode) {AMD}.
  static const int kALTMOVCR8 = 4;

  /// CPU has APX_F (advanced performance extensions - 32 GP registers, REX2 prefix, ...) {X86_64}.
  static const int kAPX_F = 5;

  /// CPU has BMI (bit manipulation instructions #1).
  static const int kBMI = 6;

  /// CPU has BMI2 (bit manipulation instructions #2).
  static const int kBMI2 = 7;

  /// CPU has CET-IBT (indirect branch tracking).
  static const int kCET_IBT = 8;

  /// CPU has CET-SS.
  static const int kCET_SS = 9;

  /// CPU has CET-SSS.
  static const int kCET_SSS = 10;

  /// CPU has CLDEMOTE (cache line demote).
  static const int kCLDEMOTE = 11;

  /// CPU has CLFUSH (cache Line flush).
  static const int kCLFLUSH = 12;

  /// CPU has CLFUSHOPT (cache Line flush - optimized).
  static const int kCLFLUSHOPT = 13;

  /// CPU has CLWB.
  static const int kCLWB = 14;

  /// CPU has CLZERO.
  static const int kCLZERO = 15;

  /// CPU has CMOV (CMOV and FCMOV instructions).
  static const int kCMOV = 16;

  /// CPU has CMPCCXADD.
  static const int kCMPCCXADD = 17;

  /// CPU has CMPXCHG16B (compare-exchange 16 bytes) {X86_64}.
  static const int kCMPXCHG16B = 18;

  /// CPU has CMPXCHG8B (compare-exchange 8 bytes).
  static const int kCMPXCHG8B = 19;

  /// CPU has ENCLV.
  static const int kENCLV = 20;

  /// CPU has ENQCMD (enqueue stores).
  static const int kENQCMD = 21;

  /// CPU has ERMS (enhanced REP MOVSB/STOSB).
  static const int kERMS = 22;

  /// CPU has FSGSBASE.
  static const int kFSGSBASE = 23;

  /// CPU has FSRM (fast short REP MOVSB).
  static const int kFSRM = 24;

  /// CPU has FSRC (fast short REP CMPSB|SCASB).
  static const int kFSRC = 25;

  /// CPU has FSRS (fast short REP STOSB)
  static const int kFSRS = 26;

  /// CPU has FXSR (FXSAVE/FXRSTOR instructions).
  static const int kFXSR = 27;

  /// CPU has FXSROTP (FXSAVE/FXRSTOR is optimized).
  static const int kFXSROPT = 28;

  /// CPU has FZRM (fast zero-length REP MOVSB).
  static const int kFZRM = 29;

  /// CPU has HRESET.
  static const int kHRESET = 30;

  /// CPU has I486 features (I486+ support).
  static const int kI486 = 31;

  /// CPU has INVLPGB.
  static const int kINVLPGB = 32;

  /// CPU has LAHF/SAHF (LAHF/SAHF in 64-bit mode) {X86_64}.
  static const int kLAHFSAHF = 33;

  /// CPU has LAM (linear address masking) {X86_64}.
  static const int kLAM = 34;

  /// CPU has LWP (lightweight profiling) {AMD}.
  static const int kLWP = 35;

  /// CPU has LZCNT (LZCNT instruction).
  static const int kLZCNT = 36;

  /// CPU has MCOMMIT (MCOMMIT instruction).
  static const int kMCOMMIT = 37;

  /// CPU has MONITOR (MONITOR/MWAIT instructions).
  static const int kMONITOR = 38;

  /// CPU has MONITORX (MONITORX/MWAITX instructions).
  static const int kMONITORX = 39;

  /// CPU has MOVBE (move with byte-order swap).
  static const int kMOVBE = 40;

  /// CPU has MOVDIR64B (move 64 bytes as direct store).
  static const int kMOVDIR64B = 41;

  /// CPU has MOVDIRI (move dword/qword as direct store).
  static const int kMOVDIRI = 42;

  /// CPU has MOVRS (move from shared memory).
  static const int kMOVRS = 43;

  /// CPU has MPX (memory protection extensions).
  static const int kMPX = 44;

  /// CPU has MSR (RDMSR/WRMSR instructions).
  static const int kMSR = 45;

  /// CPU has MSRLIST.
  static const int kMSRLIST = 46;

  /// CPU has MSR_IMM (RDMSR/WRMSR immediate encoding).
  static const int kMSR_IMM = 47;

  /// CPU has MSSE (misaligned SSE support).
  static const int kMSSE = 48;

  /// CPU has OSXSAVE (XSAVE enabled by OS).
  static const int kOSXSAVE = 49;

  /// CPU has OSPKE (PKE enabled by OS).
  static const int kOSPKE = 50;

  /// CPU has PCONFIG (PCONFIG instruction).
  static const int kPCONFIG = 51;

  /// CPU has POPCNT (POPCNT instruction).
  static const int kPOPCNT = 52;

  /// CPU has PREFETCHI.
  static const int kPREFETCHI = 53;

  /// CPU has PREFETCHW.
  static const int kPREFETCHW = 54;

  /// CPU has PREFETCHWT1.
  static const int kPREFETCHWT1 = 55;

  /// CPU has PTWRITE.
  static const int kPTWRITE = 56;

  /// CPU has RAO_INT (AADD, AAND, AOR, AXOR instructions).
  static const int kRAO_INT = 57;

  /// CPU has RMPQUERY (RMPQUERY instruction).
  static const int kRMPQUERY = 58;

  /// CPU has RDPID (RDPID instruction).
  static const int kRDPID = 59;

  /// CPU has RDPRU (RDPRU instruction).
  static const int kRDPRU = 60;

  /// CPU has RDRAND (RDRAND instruction).
  static const int kRDRAND = 61;

  /// CPU has RDSEED (RDSEED instruction).
  static const int kRDSEED = 62;

  /// CPU has RDTSC.
  static const int kRDTSC = 63;

  /// CPU has RDTSCP.
  static const int kRDTSCP = 64;

  /// CPU has RTM (RTM instructions - deprecated).
  static const int kRTM = 65;

  /// CPU has SEAM.
  static const int kSEAM = 66;

  /// CPU has SERIALIZE.
  static const int kSERIALIZE = 67;

  /// CPU has SEV (secure encrypted virtualization).
  static const int kSEV = 68;

  /// CPU has SEV_ES (SEV encrypted state).
  static const int kSEV_ES = 69;

  /// CPU has SEV_SNP (SEV secure nested paging).
  static const int kSEV_SNP = 70;

  /// CPU has SKINIT (SKINIT/STGI instructions) {AMD}.
  static const int kSKINIT = 71;

  /// CPU has SMAP (supervisor-mode access prevention).
  static const int kSMAP = 72;

  /// CPU has SME (secure memory encryption).
  static const int kSME = 73;

  /// CPU has SMEP (supervisor-mode execution prevention).
  static const int kSMEP = 74;

  /// CPU has SMX (safer mode extensions).
  static const int kSMX = 75;

  /// CPU has SVM (virtualization) {AMD}.
  static const int kSVM = 76;

  /// CPU has TBM (trailing bit manipulation) {AMD}.
  static const int kTBM = 77;

  /// CPU has TSE.
  static const int kTSE = 78;

  /// CPU has TSXLDTRK.
  static const int kTSXLDTRK = 79;

  /// CPU has UINTR (user interrupts).
  static const int kUINTR = 80;

  /// CPU has VMX (virtualization) {INTEL}.
  static const int kVMX = 81;

  /// CPU has WAITPKG (UMONITOR, UMWAIT, TPAUSE).
  static const int kWAITPKG = 82;

  /// CPU has WBNOINVD.
  static const int kWBNOINVD = 83;

  /// CPU has WRMSRNS.
  static const int kWRMSRNS = 84;

  /// CPU has XSAVE.
  static const int kXSAVE = 85;

  /// CPU has XSAVEC.
  static const int kXSAVEC = 86;

  /// CPU has XSAVEOPT.
  static const int kXSAVEOPT = 87;

  /// CPU has XSAVES.
  static const int kXSAVES = 88;

  /// CPU has FPU (FPU support).
  static const int kFPU = 89;

  /// CPU has MMX (MMX base instructions) (deprecated).
  static const int kMMX = 90;

  /// CPU has MMX2 (MMX2 extensions or initial SSE extensions) (deprecated).
  static const int kMMX2 = 91;

  /// CPU has 3DNOW (3DNOW base instructions) {AMD} (deprecated).
  static const int k3DNOW = 92;

  /// CPU has 3DNOW2 (enhanced 3DNOW) {AMD} (deprecated).
  static const int k3DNOW2 = 93;

  /// CPU has GEODE extensions (GEODE 3DNOW additions) (deprecated).
  static const int kGEODE = 94;

  /// CPU has SSE (SSE instructions).
  static const int kSSE = 95;

  /// CPU has SSE2 (SSE2 instructions).
  static const int kSSE2 = 96;

  /// CPU has SSE3 (SSE3 instructions).
  static const int kSSE3 = 97;

  /// CPU has SSSE3 (SSSE3 instructions).
  static const int kSSSE3 = 98;

  /// CPU has SSE4.1 (SSE4.1 instructions).
  static const int kSSE4_1 = 99;

  /// CPU has SSE4.2 (SSE4.2 instructions).
  static const int kSSE4_2 = 100;

  /// CPU has SSE4A (SSE4.A instructions) {AMD} (deprecated).
  static const int kSSE4A = 101;

  /// CPU has PCLMULQDQ (packed carry-less multiplication).
  static const int kPCLMULQDQ = 102;

  /// CPU has AVX (advanced vector extensions).
  static const int kAVX = 103;

  /// CPU has AVX2 (advanced vector extensions 2).
  static const int kAVX2 = 104;

  /// CPU has AVX_IFMA (AVX/VEX encoding of vpmadd52huq/vpmadd52luq).
  static const int kAVX_IFMA = 105;

  /// CPU has AVX_NE_CONVERT.
  static const int kAVX_NE_CONVERT = 106;

  /// CPU has AVX_VNNI (AVX/VEX encoding of vpdpbusd/vpdpbusds/vpdpwssd/vpdpwssds).
  static const int kAVX_VNNI = 107;

  /// CPU has AVX_VNNI_INT16.
  static const int kAVX_VNNI_INT16 = 108;

  /// CPU has AVX_VNNI_INT8.
  static const int kAVX_VNNI_INT8 = 109;

  /// CPU has F16C (AVX FP16 conversion instructions).
  static const int kF16C = 110;

  /// CPU has FMA (AVX fused-multiply-add - 3 operand form).
  static const int kFMA = 111;

  /// CPU has FMA4 (AVX fused-multiply-add - 4 operand form) (deprecated).
  static const int kFMA4 = 112;

  /// CPU has XOP (XOP instructions) {AMD} (deprecated).
  static const int kXOP = 113;

  /// CPU has AVX512_BF16 (AVX512 BFLOAT16 support instructions).
  static const int kAVX512_BF16 = 114;

  /// CPU has AVX512_BITALG (AVX512 VPOPCNT[B|W] and VPSHUFBITQMB instructions).
  static const int kAVX512_BITALG = 115;

  /// CPU has AVX512_BW (AVX512 integer BYTE|WORD instructions).
  static const int kAVX512_BW = 116;

  /// CPU has AVX512_CD (AVX512 conflict detection DWORD|QWORD instructions).
  static const int kAVX512_CD = 117;

  /// CPU has AVX512_DQ (AVX512 integer DWORD|QWORD instructions).
  static const int kAVX512_DQ = 118;

  /// CPU has AVX512_F (AVX512 foundation).
  static const int kAVX512_F = 119;

  /// CPU has AVX512_FP16 (AVX512 FP16 instructions).
  static const int kAVX512_FP16 = 120;

  /// CPU has AVX512_IFMA (AVX512 integer fused-multiply-add using 52-bit precision).
  static const int kAVX512_IFMA = 121;

  /// CPU has AVX512_VBMI (AVX512 vector byte manipulation instructions).
  static const int kAVX512_VBMI = 122;

  /// CPU has AVX512_VBMI2 (AVX512 vector byte manipulation instructions v2).
  static const int kAVX512_VBMI2 = 123;

  /// CPU has AVX512_VL (AVX512 vector length extensions).
  static const int kAVX512_VL = 124;

  /// CPU has AVX512_VNNI (AVX512 vector neural network instructions).
  static const int kAVX512_VNNI = 125;

  /// CPU has AVX512_VP2INTERSECT
  static const int kAVX512_VP2INTERSECT = 126;

  /// CPU has AVX512_VPOPCNTDQ (AVX512 VPOPCNT[D|Q] instructions).
  static const int kAVX512_VPOPCNTDQ = 127;

  /// CPU has AESNI (AES encode/decode instructions).
  static const int kAESNI = 128;

  /// CPU has GFNI (galois field instructions).
  static const int kGFNI = 129;

  /// CPU has SHA (SHA-1 and SHA-256 instructions).
  static const int kSHA = 130;

  /// CPU has SHA512 (SHA-512 instructions).
  static const int kSHA512 = 131;

  /// CPU has SM3 (SM3 hash extensions).
  static const int kSM3 = 132;

  /// CPU has SM4 (SM4 cipher extensions).
  static const int kSM4 = 133;

  /// CPU has VAES (vector AES 256|512 bit support).
  static const int kVAES = 134;

  /// CPU has VPCLMULQDQ (vector PCLMULQDQ 256|512-bit support).
  static const int kVPCLMULQDQ = 135;

  /// CPU has KL (Key Locker).
  static const int kKL = 136;

  /// CPU has AESKLE (AESKLE).
  static const int kAESKLE = 137;

  /// CPU has AESKLE+WIDEKL+KL (AESKLE & WIDEKL instructions and KL enabled)
  static const int kAESKLEWIDE_KL = 138;

  /// CPU has AVX10.1/512 (AVX10.1 with 512-bit vectors).
  static const int kAVX10_1 = 139;

  /// CPU has AVX10.2/512 (AVX10.2 with 512-bit vectors).
  static const int kAVX10_2 = 140;

  /// CPU has AMX_AVX512 (AMX-AVX512 instructions).
  static const int kAMX_AVX512 = 141;

  /// CPU has AMX_BF16 (AMX-BF16 instructions).
  static const int kAMX_BF16 = 142;

  /// CPU has AMX_COMPLEX (AMX-COMPLEX instructions).
  static const int kAMX_COMPLEX = 143;

  /// CPU has AMX_FP16 (AMX-FP16 instructions).
  static const int kAMX_FP16 = 144;

  /// CPU has AMX_FP8 (AMX-FP8 instructions).
  static const int kAMX_FP8 = 145;

  /// CPU has AMX_INT8 (AMX-INT8 instructions).
  static const int kAMX_INT8 = 146;

  /// CPU has AMX_MOVRS (AMX-MOVRS instructions).
  static const int kAMX_MOVRS = 147;

  /// CPU has AMX_TF32 (AMX-TF32 instructions).
  static const int kAMX_TF32 = 148;

  /// CPU has AMX_TILE (advanced matrix extensions).
  static const int kAMX_TILE = 149;

  /// CPU has AMX_TRANSPOSE (AMX-TRANSPOSE instructions).
  static const int kAMX_TRANSPOSE = 150;

  /// `kMaxValue` (upstream sets it to [kAMX_TILE], not to the last id
  /// [kAMX_TRANSPOSE]; `Formatter::format_feature()` depends on it).
  static const int kMaxValue = kAMX_TILE;
}

/// ARM CPU feature identifiers (`CpuFeatures::ARM::Id`).
///
/// Naming reference:
///   - https://developer.arm.com/downloads/-/exploration-tools/feature-names-for-a-profile
abstract final class ArmFeature {
  /// No feature (never set, used internally).
  static const int kNone = 0;

  /// CPU is at least ARMv6 {A32}.
  static const int kARMv6 = 1;

  /// CPU is at least ARMv7 {A32}.
  static const int kARMv7 = 2;

  /// CPU is at least ARMv8A.
  static const int kARMv8a = 3;

  /// CPU has THUMB (16-bit THUMB encoding) {A32}.
  static const int kTHUMB = 4;

  /// CPU has THUMBv2 (32-bit THUMB encoding) {A32}.
  static const int kTHUMBv2 = 5;

  /// CPU has ABLE (address breakpoint linking extension) {A64}.
  static const int kABLE = 6;

  /// CPU has ADERR (asynchronous device error exceptions) {A64}.
  static const int kADERR = 7;

  /// CPU has AES (ASIMD AES instructions).
  static const int kAES = 8;

  /// CPU has AFP (alternate floating-point behavior) {A64}.
  static const int kAFP = 9;

  /// CPU has AIE (memory attribute index enhancement) {A64}.
  static const int kAIE = 10;

  /// CPU has AMUv1 (activity monitors extension version 1) {A64}.
  static const int kAMU1 = 11;

  /// CPU has AMUv1p1 (activity monitors extension version 1.1) {A64}.
  static const int kAMU1_1 = 12;

  /// CPU has ANERR (asynchronous normal error exception) {A64}.
  static const int kANERR = 13;

  /// CPU has ASIMD (NEON on ARM/THUMB).
  static const int kASIMD = 14;

  /// CPU has BF16 (BFloat16 instructions) {A64}.
  static const int kBF16 = 15;

  /// CPU has BRBE (branch record buffer extension) {A64}.
  static const int kBRBE = 16;

  /// CPU has BTI (branch target identification).
  static const int kBTI = 17;

  /// CPU has BWE (breakpoint mismatch and range extension) {A64}.
  static const int kBWE = 18;

  /// CPU has CCIDX (extend of the CCSIDR number of sets).
  static const int kCCIDX = 19;

  /// CPU has CHK (check feature status - CHKFEAT instruction) {A64}.
  static const int kCHK = 20;

  /// CPU has CLRBHB (clear BHB instruction).
  static const int kCLRBHB = 21;

  /// CPU has CMOW (control for cache maintenance permission) {A64}.
  static const int kCMOW = 22;

  /// CPU has CMPBR (Compare and branch instructions) {A64}.
  static const int kCMPBR = 23;

  /// CPU has CONSTPACFIELD (PAC algorithm enhancement) {A64}.
  static const int kCONSTPACFIELD = 24;

  /// CPU has CPA (instruction-only Checked Pointer Arithmetic) {A64}.
  static const int kCPA = 25;

  /// CPU has CPA2 (checked Pointer Arithmetic) {A64}.
  static const int kCPA2 = 26;

  /// CPU has CPUID (CPUID registers accessible in user-space).
  static const int kCPUID = 27;

  /// CPU has CRC32 (CRC32 instructions).
  static const int kCRC32 = 28;

  /// CPU has CSSC (common short sequence compression) {A64}.
  static const int kCSSC = 29;

  /// CPU has CSV2 (cache speculation variant 2 version 2.1) {A64}.
  static const int kCSV2 = 30;

  /// CPU has CSV2_3 (cache speculation variant 2 version 3) {A64}.
  static const int kCSV2_3 = 31;

  /// CPU has CSV3 (cache speculation Variant 3) {A64}.
  static const int kCSV3 = 32;

  /// CPU has D128 (128-bit translation tables, 56 bit PA) {A64}.
  static const int kD128 = 33;

  /// CPU has DGH (data gathering hint) {A64}.
  static const int kDGH = 34;

  /// CPU has DIT (data independent timing of instructions).
  static const int kDIT = 35;

  /// CPU has DOTPROD (ASIMD Int8 dot product instructions).
  static const int kDOTPROD = 36;

  /// CPU has DPB (DC CVAP instruction) {A64}.
  static const int kDPB = 37;

  /// CPU has DPB2 (DC CVADP instruction) {A64}.
  static const int kDPB2 = 38;

  /// CPU has EBEP (exception-based event profiling) {A64}.
  static const int kEBEP = 39;

  /// CPU has EBF16 (extended BFloat16 mode) {A64}.
  static const int kEBF16 = 40;

  /// CPU has ECBHB (exploitative control using branch history information) {A64}.
  static const int kECBHB = 41;

  /// CPU has ECV (enhanced counter virtualization).
  static const int kECV = 42;

  /// CPU has EDHSR (support for EDHSR) {A64}.
  static const int kEDHSR = 43;

  /// CPU has EDSP (ARM/THUMB only).
  static const int kEDSP = 44;

  /// CPU has F8E4M3 {A64}.
  static const int kF8E4M3 = 45;

  /// CPU has F8E5M2 {A64}.
  static const int kF8E5M2 = 46;

  /// CPU has F8F16MM (8-bit floating-point matrix multiply-accumulate to half-precision) {A64}
  static const int kF8F16MM = 47;

  /// CPU has F8F32MM (8-bit floating-point matrix multiply-accumulate to single-precision) {A64}
  static const int kF8F32MM = 48;

  /// CPU has FAMINMAX (floating-point maximum and minimum absolute value instructions) {A64}.
  static const int kFAMINMAX = 49;

  /// CPU has FCMA (FCADD/FCMLA).
  static const int kFCMA = 50;

  /// CPU has FGT (fine-grained traps).
  static const int kFGT = 51;

  /// CPU has FGT2 (fine-grained traps 2).
  static const int kFGT2 = 52;

  /// CPU has FHM (half-precision floating-point FMLAL instructions).
  static const int kFHM = 53;

  /// CPU has FLAGM (condition flag manipulation) {A64}.
  static const int kFLAGM = 54;

  /// CPU has FLAGM2 (condition flag manipulation version v2) {A64}.
  static const int kFLAGM2 = 55;

  /// CPU has FMAC (ARM/THUMB only).
  static const int kFMAC = 56;

  /// CPU has FP (floating-point) (on 32-bit ARM this means VFPv3).
  static const int kFP = 57;

  /// CPU has FP16 (half-precision floating-point data processing).
  static const int kFP16 = 58;

  /// CPU has FP16CONV (half-precision float conversion).
  static const int kFP16CONV = 59;

  /// CPU has FP8 (FP8 convert instructions) {A64}.
  static const int kFP8 = 60;

  /// CPU has FP8DOT2 (FP8 2-way dot product to half-precision instructions) {A64}.
  static const int kFP8DOT2 = 61;

  /// CPU has FP8DOT4 (FP8 4-way dot product to single-precision instructions) {A64}.
  static const int kFP8DOT4 = 62;

  /// CPU has FP8FMA (FP8 multiply-accumulate to half-precision and single-precision instructions) {A64}.
  static const int kFP8FMA = 63;

  /// CPU has FPMR (floating-point Mode Register) {A64}.
  static const int kFPMR = 64;

  /// CPU has FPRCVT (floating-point to/from integer in scalar FP register) {A64}.
  static const int kFPRCVT = 65;

  /// CPU has FRINTTS (FRINT[32|64][X|Z] instructions) {A64}.
  static const int kFRINTTS = 66;

  /// CPU has GCS (guarded control stack extension) {A64}.
  static const int kGCS = 67;

  /// CPU has HACDBS (hardware accelerator for cleaning Dirty state) {A64}.
  static const int kHACDBS = 68;

  /// CPU has HAFDBS (hardware management of the access flag and dirty state) {A64}.
  static const int kHAFDBS = 69;

  /// CPU has HAFT (hardware managed access flag for table descriptors) {A64}.
  static const int kHAFT = 70;

  /// CPU has HDBSS (hardware Dirty state tracking Structure) {A64}.
  static const int kHDBSS = 71;

  /// CPU has HBC (hinted conditional branches) {A64}.
  static const int kHBC = 72;

  /// CPU has HCX (support for the HCRX_EL2 register) {A64}.
  static const int kHCX = 73;

  /// CPU has HPDS (hierarchical permission disables in translation tables ) {A64}.
  static const int kHPDS = 74;

  /// CPU has HPDS2 (hierarchical permission disables) {A64}.
  static const int kHPDS2 = 75;

  /// CPU has I8MM (int8 matrix multiplication) {A64}.
  static const int kI8MM = 76;

  /// CPU has IDIV (hardware SDIV and UDIV in ARM mode).
  static const int kIDIVA = 77;

  /// CPU has IDIV (hardware SDIV and UDIV in THUMB mode).
  static const int kIDIVT = 78;

  /// CPU has ITE (instrumentation extension) {A64}.
  static const int kITE = 79;

  /// CPU has JSCVT (JavaScript FJCVTS conversion instruction) {A64}.
  static const int kJSCVT = 80;

  /// CPU has LOR (limited ordering regions extension).
  static const int kLOR = 81;

  /// CPU has LRCPC (load-acquire RCpc instructions) {A64}.
  static const int kLRCPC = 82;

  /// CPU has LRCPC2 (load-acquire RCpc instructions v2) {A64}.
  static const int kLRCPC2 = 83;

  /// CPU has LRCPC3 (load-Acquire RCpc instructions v3) {A64}.
  static const int kLRCPC3 = 84;

  /// CPU has LS64 (64 byte loads/stores without return) {A64}.
  static const int kLS64 = 85;

  /// CPU has LS64_ACCDATA (64-byte EL0 stores with return) {A64}.
  static const int kLS64_ACCDATA = 86;

  /// CPU has LS64_V (64-byte stores with return) {A64}.
  static const int kLS64_V = 87;

  /// CPU has LS64WB (LS64 for Write-back cacheable memory) {A64}
  static const int kLS64WB = 88;

  /// CPU has LSE (large system extensions) {A64}.
  static const int kLSE = 89;

  /// CPU has LSE128 (128-bit atomics) {A64}.
  static const int kLSE128 = 90;

  /// CPU has LSE2 (large system extensions v2) {A64}.
  static const int kLSE2 = 91;

  /// CPU has LSFE (large system float extension) {A64}.
  static const int kLSFE = 92;

  /// CPU has LSUI (unprivileged load store) {A64}.
  static const int kLSUI = 93;

  /// CPU has LUT (lookup table instructions with 2-bit and 4-bit indices) {A64}.
  static const int kLUT = 94;

  /// CPU has LVA (large VA support) {A64}.
  static const int kLVA = 95;

  /// CPU has LVA3 (56-bit VA) {A64}.
  static const int kLVA3 = 96;

  /// CPU has MEC (memory encryption contexts) {A64}.
  static const int kMEC = 97;

  /// CPU has MOPS (memcpy and memset acceleration instructions) {A64}.
  static const int kMOPS = 98;

  /// CPU has MPAM (memory system partitioning and monitoring extension) {A64}.
  static const int kMPAM = 99;

  /// CPU has MTE (instruction-only memory tagging extension) {A64}.
  static const int kMTE = 100;

  /// CPU has MTE2 (full memory tagging extension) {A64}.
  static const int kMTE2 = 101;

  /// CPU has MTE3 (MTE asymmetric fault handling) {A64}.
  static const int kMTE3 = 102;

  /// CPU has MTE4 (MTE v4) {A64}.
  static const int kMTE4 = 103;

  /// CPU has MTE_ASYM_FAULT (memory tagging asymmetric faults) {A64}.
  static const int kMTE_ASYM_FAULT = 104;

  /// CPU has MTE_ASYNC (memory tagging asynchronous faulting) {A64}.
  static const int kMTE_ASYNC = 105;

  /// CPU has MTE_CANONICAL_TAGS (canonical tag checking for untagged memory) {A64}.
  static const int kMTE_CANONICAL_TAGS = 106;

  /// CPU has MTE_NO_ADDRESS_TAGS (memory tagging with address tagging disabled) {A64}.
  static const int kMTE_NO_ADDRESS_TAGS = 107;

  /// CPU has MTE_PERM_S1 (allocation tag access permission) {A64}.
  static const int kMTE_PERM_S1 = 108;

  /// CPU has MTE_STORE_ONLY (store-only tag checking) {A64}.
  static const int kMTE_STORE_ONLY = 109;

  /// CPU has MTE_TAGGED_FAR (FAR_ELx on a tag check fault) {A64}.
  static const int kMTE_TAGGED_FAR = 110;

  /// CPU has MTPMU (multi-threaded PMU extensions) {A64}.
  static const int kMTPMU = 111;

  /// CPU has NMI (non-maskable Interrupt) {A64}.
  static const int kNMI = 112;

  /// CPU has NV (nested virtualization enchancement) {A64}.
  static const int kNV = 113;

  /// CPU has NV2 (enhanced support for nested virtualization) {A64}.
  static const int kNV2 = 114;

  /// CPU has OCCMO (outer cacheable cache maintenance operation) {A64}.
  static const int kOCCMO = 115;

  /// CPU has PAN (privileged access-never extension) {A64}.
  static const int kPAN = 116;

  /// CPU has PAN2 (PAN s1e1R and s1e1W variants) {A64}.
  static const int kPAN2 = 117;

  /// CPU has PAN3 (support for SCTLR_ELx.EPAN) {A64}.
  static const int kPAN3 = 118;

  /// CPU has PAUTH (pointer authentication extension) {A64}.
  static const int kPAUTH = 119;

  /// CPU has PFAR (physical fault address registers) {A64}.
  static const int kPFAR = 120;

  /// CPU has PMU {A64}.
  static const int kPMU = 121;

  /// CPU has PMULL (ASIMD PMULL instructions) {A64}.
  static const int kPMULL = 122;

  /// CPU has PRFMSLC (PRFM instructions support the SLC target) {A64}.
  static const int kPRFMSLC = 123;

  /// CPU has RAS (reliability, availability and serviceability extensions).
  static const int kRAS = 124;

  /// CPU has RASv1p1 (RAS v1.1).
  static const int kRAS1_1 = 125;

  /// CPU has RASv2 (RAS v2).
  static const int kRAS2 = 126;

  /// CPU has RASSAv2 (RAS v2 system architecture).
  static const int kRASSA2 = 127;

  /// CPU has RDM (rounding double multiply accumulate) {A64}.
  static const int kRDM = 128;

  /// CPU has RME (memory encryption contexts extension) {A64}.
  static const int kRME = 129;

  /// CPU has RNG (random number generation).
  static const int kRNG = 130;

  /// CPU has RNG_TRAP (random number trap to EL3 field) {A64}.
  static const int kRNG_TRAP = 131;

  /// CPU has RPRES (increased precision of reciprocal estimate and RSQRT estimate) {A64}.
  static const int kRPRES = 132;

  /// CPU has RPRFM (range prefetch hint instruction).
  static const int kRPRFM = 133;

  /// CPU has S1PIE (permission model enhancements) {A64}.
  static const int kS1PIE = 134;

  /// CPU has S1POE (permission model enhancements) {A64}.
  static const int kS1POE = 135;

  /// CPU has S2PIE (permission model enhancements) {A64}.
  static const int kS2PIE = 136;

  /// CPU has S2POE (permission model enhancements) {A64}.
  static const int kS2POE = 137;

  /// CPU has SB (speculative barrier).
  static const int kSB = 138;

  /// CPU has SCTLR2 (extension to SCTLR_ELx) {A64}.
  static const int kSCTLR2 = 139;

  /// CPU has SEBEP (synchronous exception-based event profiling) {A64}.
  static const int kSEBEP = 140;

  /// CPU has SEL2 (secure EL2) {A64}.
  static const int kSEL2 = 141;

  /// CPU has SHA1 (ASIMD SHA1 instructions).
  static const int kSHA1 = 142;

  /// CPU has SHA256 (ASIMD SHA256 instructions).
  static const int kSHA256 = 143;

  /// CPU has SHA3 (ASIMD EOR3, RAX1, XAR, and BCAX instructions).
  static const int kSHA3 = 144;

  /// CPU has SHA512 (ASIMD SHA512 instructions).
  static const int kSHA512 = 145;

  /// CPU has SM3 (ASIMD SM3 instructions).
  static const int kSM3 = 146;

  /// CPU has SM4 (ASIMD SM4 instructions).
  static const int kSM4 = 147;

  /// CPU has SME (SME v1 - scalable matrix extension) {A64}.
  static const int kSME = 148;

  /// CPU has SME2 (SME v2) {A64}.
  static const int kSME2 = 149;

  /// CPU has SME2p1 (SME v2.1) {A64}.
  static const int kSME2_1 = 150;

  /// CPU has SME2p1 (SME v2.2) {A64}.
  static const int kSME2_2 = 151;

  /// CPU has SME_AES {A64}.
  static const int kSME_AES = 152;

  /// CPU has SME_B16B16 (SME non-widening BFloat16 to BFloat16 arithmetic) {A64}.
  static const int kSME_B16B16 = 153;

  /// CPU has SME_B16F32 (BFMOPA and BFMOPS instructions that accumulate BFloat16 outer products into single-precision tiles) {A64}.
  static const int kSME_B16F32 = 154;

  /// CPU has SME_BI32I32 (BMOPA and BMOPS instructions that accumulate 1-bit binary outer products into 32-bit integer tiles) {A64}.
  static const int kSME_BI32I32 = 155;

  /// CPU has SME_F16F16 (SME2.1 non-widening half-precision FP16 to FP16 arithmetic) {A64}.
  static const int kSME_F16F16 = 156;

  /// CPU has SME_F16F32 {A64}.
  static const int kSME_F16F32 = 157;

  /// CPU has SME_F32F32 {A64}.
  static const int kSME_F32F32 = 158;

  /// CPU has SME_F64F64 {A64}.
  static const int kSME_F64F64 = 159;

  /// CPU has SME_F8F16 (SME2 ZA-targeting FP8 multiply-accumulate, dot product, and outer product to half-precision instructions) {A64}.
  static const int kSME_F8F16 = 160;

  /// CPU has SME_F8F32 (SME2 ZA-targeting FP8 multiply-accumulate, dot product, and outer product to single-precision instructions) {A64}.
  static const int kSME_F8F32 = 161;

  /// CPU has SME_FA64 {A64}.
  static const int kSME_FA64 = 162;

  /// CPU has SME_I16I32 {A64}.
  static const int kSME_I16I32 = 163;

  /// CPU has SME_I16I64 {A64}.
  static const int kSME_I16I64 = 164;

  /// CPU has SME_I8I32 {A64}.
  static const int kSME_I8I32 = 165;

  /// CPU has SME_LUTv2 (lookup table instructions with 4-bit indices and 8-bit elements) {A64}.
  static const int kSME_LUTv2 = 166;

  /// CPU has SME_MOP4 (quarter-tile outer product instructions) {A64}.
  static const int kSME_MOP4 = 167;

  /// CPU has SME_TMOP {A64}.
  static const int kSME_TMOP = 168;

  /// CPU has SPE (statistical profiling extension) {A64}.
  static const int kSPE = 169;

  /// CPU has SPEv1p1 (statistical profiling extensions version 1.1) {A64}.
  static const int kSPE1_1 = 170;

  /// CPU has SPEv1p2 (statistical profiling extensions version 1.2) {A64}.
  static const int kSPE1_2 = 171;

  /// CPU has SPEv1p3 (statistical profiling extensions version 1.3) {A64}.
  static const int kSPE1_3 = 172;

  /// CPU has SPEv1p4 (statistical profiling extensions version 1.4) {A64}.
  static const int kSPE1_4 = 173;

  /// CPU has SPE_ALTCLK (statistical profiling alternate clock domain extension) {A64}.
  static const int kSPE_ALTCLK = 174;

  /// CPU has SPE_CRR (statistical profiling call return branch records) {A64}.
  static const int kSPE_CRR = 175;

  /// CPU has SPE_EFT (statistical profiling extended filtering by type) {A64}.
  static const int kSPE_EFT = 176;

  /// CPU has SPE_FDS (statistical profiling data source filtering) {A64}.
  static const int kSPE_FDS = 177;

  /// CPU has SPE_FPF (statistical profiling floating-point flag extension) {A64}.
  static const int kSPE_FPF = 178;

  /// CPU has SPE_SME (statistical profiling extensions for SME) {A64}.
  static const int kSPE_SME = 179;

  /// CPU has SPECRES (speculation restriction instructions).
  static const int kSPECRES = 180;

  /// CPU has SPECRES2 (clear other speculative predictions).
  static const int kSPECRES2 = 181;

  /// CPU has SPMU (system performance monitors extension) {A64}.
  static const int kSPMU = 182;

  /// CPU has SSBS (speculative store bypass safe instruction).
  static const int kSSBS = 183;

  /// CPU has SSBS2 (MRS and MSR instructions for SSBS).
  static const int kSSBS2 = 184;

  /// CPU has SSVE_AES {A64}.
  static const int kSSVE_AES = 185;

  /// CPU has SSVE_BITPERM {A64}.
  static const int kSSVE_BITPERM = 186;

  /// CPU has SSVE_FEXPA {A64}.
  static const int kSSVE_FEXPA = 187;

  /// CPU has SSVE_FP8DOT2 (SVE2 FP8 2-way dot product to half-precision instructions in Streaming SVE mode) {A64}.
  static const int kSSVE_FP8DOT2 = 188;

  /// CPU has SSVE_FP8DOT4 (SVE2 FP8 4-way dot product to single-precision instructions in Streaming SVE mode) {A64}.
  static const int kSSVE_FP8DOT4 = 189;

  /// CPU has SSVE_FP8FMA (SVE2 FP8 multiply-accumulate to half-precision and single-precision instructions in Streaming SVE mode) {A64}.
  static const int kSSVE_FP8FMA = 190;

  /// CPU has SVE (SVE v1 - scalable vector extension) {A64}.
  static const int kSVE = 191;

  /// CPU has SVE2 (SVE v2) {A64}.
  static const int kSVE2 = 192;

  /// CPU has SVE2p1 (SVE v2.1) {A64}.
  static const int kSVE2_1 = 193;

  /// CPU has SVE2p2 (SVE v2.2) {A64}.
  static const int kSVE2_2 = 194;

  /// CPU has SVE_AES (SVE AES instructions) {A64}.
  static const int kSVE_AES = 195;

  /// CPU has SVE_AES2 {A64}.
  static const int kSVE_AES2 = 196;

  /// CPU has SVE_B16B16 (SVE non-widening BFloat16 to BFloat16 arithmetic) {A64}.
  static const int kSVE_B16B16 = 197;

  /// CPU has SVE_BF16 (SVE BF16 instructions) {A64}.
  static const int kSVE_BF16 = 198;

  /// CPU has SVE_BFSCALE {A64}.
  static const int kSVE_BFSCALE = 199;

  /// CPU has SVE_BITPERM (SVE bit permute) {A64}.
  static const int kSVE_BITPERM = 200;

  /// CPU has SVE_EBF16 (SVE extended BFloat16 mode) {A64}.
  static const int kSVE_EBF16 = 201;

  /// CPU has SVE_ELTPERM {A64}.
  static const int kSVE_ELTPERM = 202;

  /// CPU has SVE_F16MM (SVE half-precision floating-point matrix multiply instruction) {A64}.
  static const int kSVE_F16MM = 203;

  /// CPU has SVE_F32MM (SVE single-precision floating-point matrix multiply instruction) {A64}.
  static const int kSVE_F32MM = 204;

  /// CPU has SVE_F64MM (SVE double-precision floating-point matrix multiply instruction) {A64}.
  static const int kSVE_F64MM = 205;

  /// CPU has SVE_I8MM (SVE int8 matrix multiplication) {A64}.
  static const int kSVE_I8MM = 206;

  /// CPU has SVE_PMULL128 (SVE PMULL instructions) {A64}.
  static const int kSVE_PMULL128 = 207;

  /// CPU has SVE_SHA3 (SVE SHA-3 instructions) {A64}.
  static const int kSVE_SHA3 = 208;

  /// CPU has SVE_SM4 (SVE SM4 instructions {A64}.
  static const int kSVE_SM4 = 209;

  /// CPU has SYSINSTR128 (128-bit system instructions) {A64}.
  static const int kSYSINSTR128 = 210;

  /// CPU has SYSREG128 (128-bit system registers) {A64}.
  static const int kSYSREG128 = 211;

  /// CPU has THE (translation hardening extension).
  static const int kTHE = 212;

  /// CPU has TLBIOS (TLBI instructions in Outer Shareable domain) {A64}.
  static const int kTLBIOS = 213;

  /// CPU has TLBIRANGE (TLBI range instructions) {A64}.
  static const int kTLBIRANGE = 214;

  /// CPU has TLBIW (TLBI VMALL for dirty state) {A64}.
  static const int kTLBIW = 215;

  /// CPU has TME (transactional memory extensions).
  static const int kTME = 216;

  /// CPU has TRF (self-hosted trace extensions).
  static const int kTRF = 217;

  /// CPU has UAO (AArch64 v8.2 UAO PState) {A64}.
  static const int kUAO = 218;

  /// CPU has VFP_D32 (32 VFP-D registers) (ARM/THUMB only).
  static const int kVFP_D32 = 219;

  /// CPU has VHE (virtual host extension).
  static const int kVHE = 220;

  /// CPU has VMID16 (16-bit VMID) {A64}.
  static const int kVMID16 = 221;

  /// CPU has WFxT (WFE and WFI instructions with timeout) {A64}.
  static const int kWFXT = 222;

  /// CPU has XNX (translation table stage 2 unprivileged execute-never) {A64}.
  static const int kXNX = 223;

  /// CPU has XS (XS attribute in TLBI and DSB instructions) {A64}.
  static const int kXS = 224;

  /// `kMaxValue`.
  static const int kMaxValue = kXS;
}

// =============================================================================
// CpuFeatures
// =============================================================================

/// CPU features information (`CpuFeatures`).
///
/// Each feature is represented by a single bit in an embedded bit array. The
/// ids are [X86Feature] or [ArmFeature] values depending on the architecture
/// the features describe; [x86] and [arm] return typed views
/// (`CpuFeatures::x86()` and `CpuFeatures::arm()`).
class CpuFeatures {
  /// `kMaxFeatures`.
  static const int kMaxFeatures = 256;

  /// `kNumBitWords` (the port uses 64-bit bit words on all hosts).
  static const int kNumBitWords = kMaxFeatures ~/ 64;

  final List<int> _bits;

  /// Creates an empty feature set.
  CpuFeatures() : _bits = List<int>.filled(kNumBitWords, 0);

  /// Creates a copy of [other] (the copy constructor).
  CpuFeatures.from(CpuFeatures other) : _bits = List<int>.of(other._bits);

  /// Returns true if there are no features set (`is_empty()`).
  bool get isEmpty => _bits.every((w) => w == 0);

  /// Returns all features as array of bit words (`bits()`), the live array.
  List<int> get bits => _bits;

  /// Returns the number of bit words returned by [bits] (`bit_word_count()`).
  int get bitWordCount => kNumBitWords;

  /// All features set in ascending order (`iterator()`).
  Iterable<int> get ids sync* {
    for (var i = 0; i < kNumBitWords; i++) {
      var w = _bits[i];
      var bit = 0;
      while (w != 0) {
        if ((w & 1) != 0) yield i * 64 + bit;
        w >>>= 1;
        bit++;
      }
    }
  }

  /// Returns CpuFeatures as [CpuFeaturesX86] (`x86()`).
  CpuFeaturesX86 get x86 => CpuFeaturesX86(this);

  /// Returns CpuFeatures as [CpuFeaturesArm] (`arm()`).
  CpuFeaturesArm get arm => CpuFeaturesArm(this);

  static void _check(int featureId) {
    assert(featureId >= 0 && featureId < kMaxFeatures);
  }

  /// Tests whether the feature [featureId] is present (`has()`).
  bool has(int featureId) {
    _check(featureId);
    return ((_bits[featureId >> 6] >>> (featureId & 63)) & 1) != 0;
  }

  /// Tests whether any feature of [featureIds] is present (`has_any()`).
  bool hasAny(List<int> featureIds) {
    for (final id in featureIds) {
      if (has(id)) return true;
    }
    return false;
  }

  /// Tests whether all features as defined by [other] are present
  /// (`has_all()`).
  bool hasAll(CpuFeatures other) {
    for (var i = 0; i < kNumBitWords; i++) {
      if ((_bits[i] & other._bits[i]) != other._bits[i]) return false;
    }
    return true;
  }

  /// Clears all features set (`reset()`).
  void reset() => _bits.fillRange(0, kNumBitWords, 0);

  /// Adds the given CPU [featureId] to the list of features (`add()`).
  void add(int featureId) {
    _check(featureId);
    _bits[featureId >> 6] |= 1 << (featureId & 63);
  }

  /// Adds all [featureIds] (the variadic `add()`).
  void addAll(List<int> featureIds) {
    for (final id in featureIds) {
      add(id);
    }
  }

  /// Adds [featureId] if [condition] is true (`add_if()`).
  void addIf(bool condition, int featureId) {
    _check(featureId);
    if (condition) _bits[featureId >> 6] |= 1 << (featureId & 63);
  }

  /// Adds all [featureIds] if [condition] is true (the variadic `add_if()`).
  void addAllIf(bool condition, List<int> featureIds) {
    for (final id in featureIds) {
      addIf(condition, id);
    }
  }

  /// Removes the given CPU [featureId] from the list of features
  /// (`remove()`).
  void remove(int featureId) {
    _check(featureId);
    _bits[featureId >> 6] &= ~(1 << (featureId & 63));
  }

  /// Removes all [featureIds] (the variadic `remove()`).
  void removeAll(List<int> featureIds) {
    for (final id in featureIds) {
      remove(id);
    }
  }

  /// Tests whether this CPU features matches [other] (`equals()`).
  bool equals(CpuFeatures other) {
    for (var i = 0; i < kNumBitWords; i++) {
      if (_bits[i] != other._bits[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) => other is CpuFeatures && equals(other);

  @override
  int get hashCode => Object.hashAll(_bits);

  @override
  String toString() => 'CpuFeatures(${ids.join(', ')})';
}

/// X86 specific features data (`CpuFeatures::X86`).
extension type CpuFeaturesX86(CpuFeatures _features) implements CpuFeatures {
  /// `has_mt()`.
  bool get hasMt => has(X86Feature.kMT);

  /// `has_nx()`.
  bool get hasNx => has(X86Feature.kNX);

  /// `has_adx()`.
  bool get hasAdx => has(X86Feature.kADX);

  /// `has_altmovcr8()`.
  bool get hasAltmovcr8 => has(X86Feature.kALTMOVCR8);

  /// `has_apx_f()`.
  bool get hasApxF => has(X86Feature.kAPX_F);

  /// `has_bmi()`.
  bool get hasBmi => has(X86Feature.kBMI);

  /// `has_bmi2()`.
  bool get hasBmi2 => has(X86Feature.kBMI2);

  /// `has_cet_ibt()`.
  bool get hasCetIbt => has(X86Feature.kCET_IBT);

  /// `has_cet_ss()`.
  bool get hasCetSs => has(X86Feature.kCET_SS);

  /// `has_cet_sss()`.
  bool get hasCetSss => has(X86Feature.kCET_SSS);

  /// `has_cldemote()`.
  bool get hasCldemote => has(X86Feature.kCLDEMOTE);

  /// `has_clflush()`.
  bool get hasClflush => has(X86Feature.kCLFLUSH);

  /// `has_clflushopt()`.
  bool get hasClflushopt => has(X86Feature.kCLFLUSHOPT);

  /// `has_clwb()`.
  bool get hasClwb => has(X86Feature.kCLWB);

  /// `has_clzero()`.
  bool get hasClzero => has(X86Feature.kCLZERO);

  /// `has_cmov()`.
  bool get hasCmov => has(X86Feature.kCMOV);

  /// `has_cmpxchg16b()`.
  bool get hasCmpxchg16b => has(X86Feature.kCMPXCHG16B);

  /// `has_cmpxchg8b()`.
  bool get hasCmpxchg8b => has(X86Feature.kCMPXCHG8B);

  /// `has_enclv()`.
  bool get hasEnclv => has(X86Feature.kENCLV);

  /// `has_enqcmd()`.
  bool get hasEnqcmd => has(X86Feature.kENQCMD);

  /// `has_erms()`.
  bool get hasErms => has(X86Feature.kERMS);

  /// `has_fsgsbase()`.
  bool get hasFsgsbase => has(X86Feature.kFSGSBASE);

  /// `has_fsrm()`.
  bool get hasFsrm => has(X86Feature.kFSRM);

  /// `has_fsrc()`.
  bool get hasFsrc => has(X86Feature.kFSRC);

  /// `has_fsrs()`.
  bool get hasFsrs => has(X86Feature.kFSRS);

  /// `has_fxsr()`.
  bool get hasFxsr => has(X86Feature.kFXSR);

  /// `has_fxsropt()`.
  bool get hasFxsropt => has(X86Feature.kFXSROPT);

  /// `has_fzrm()`.
  bool get hasFzrm => has(X86Feature.kFZRM);

  /// `has_hreset()`.
  bool get hasHreset => has(X86Feature.kHRESET);

  /// `has_i486()`.
  bool get hasI486 => has(X86Feature.kI486);

  /// `has_invlpgb()`.
  bool get hasInvlpgb => has(X86Feature.kINVLPGB);

  /// `has_lahfsahf()`.
  bool get hasLahfsahf => has(X86Feature.kLAHFSAHF);

  /// `has_lam()`.
  bool get hasLam => has(X86Feature.kLAM);

  /// `has_lwp()`.
  bool get hasLwp => has(X86Feature.kLWP);

  /// `has_lzcnt()`.
  bool get hasLzcnt => has(X86Feature.kLZCNT);

  /// `has_mcommit()`.
  bool get hasMcommit => has(X86Feature.kMCOMMIT);

  /// `has_monitor()`.
  bool get hasMonitor => has(X86Feature.kMONITOR);

  /// `has_monitorx()`.
  bool get hasMonitorx => has(X86Feature.kMONITORX);

  /// `has_movbe()`.
  bool get hasMovbe => has(X86Feature.kMOVBE);

  /// `has_movdir64b()`.
  bool get hasMovdir64b => has(X86Feature.kMOVDIR64B);

  /// `has_movdiri()`.
  bool get hasMovdiri => has(X86Feature.kMOVDIRI);

  /// `has_movrs()`.
  bool get hasMovrs => has(X86Feature.kMOVRS);

  /// `has_mpx()`.
  bool get hasMpx => has(X86Feature.kMPX);

  /// `has_msr()`.
  bool get hasMsr => has(X86Feature.kMSR);

  /// `has_msrlist()`.
  bool get hasMsrlist => has(X86Feature.kMSRLIST);

  /// `has_msr_imm()`.
  bool get hasMsrImm => has(X86Feature.kMSR_IMM);

  /// `has_msse()`.
  bool get hasMsse => has(X86Feature.kMSSE);

  /// `has_osxsave()`.
  bool get hasOsxsave => has(X86Feature.kOSXSAVE);

  /// `has_ospke()`.
  bool get hasOspke => has(X86Feature.kOSPKE);

  /// `has_pconfig()`.
  bool get hasPconfig => has(X86Feature.kPCONFIG);

  /// `has_popcnt()`.
  bool get hasPopcnt => has(X86Feature.kPOPCNT);

  /// `has_prefetchi()`.
  bool get hasPrefetchi => has(X86Feature.kPREFETCHI);

  /// `has_prefetchw()`.
  bool get hasPrefetchw => has(X86Feature.kPREFETCHW);

  /// `has_prefetchwt1()`.
  bool get hasPrefetchwt1 => has(X86Feature.kPREFETCHWT1);

  /// `has_ptwrite()`.
  bool get hasPtwrite => has(X86Feature.kPTWRITE);

  /// `has_rao_int()`.
  bool get hasRaoInt => has(X86Feature.kRAO_INT);

  /// `has_rmpquery()`.
  bool get hasRmpquery => has(X86Feature.kRMPQUERY);

  /// `has_rdpid()`.
  bool get hasRdpid => has(X86Feature.kRDPID);

  /// `has_rdpru()`.
  bool get hasRdpru => has(X86Feature.kRDPRU);

  /// `has_rdrand()`.
  bool get hasRdrand => has(X86Feature.kRDRAND);

  /// `has_rdseed()`.
  bool get hasRdseed => has(X86Feature.kRDSEED);

  /// `has_rdtsc()`.
  bool get hasRdtsc => has(X86Feature.kRDTSC);

  /// `has_rdtscp()`.
  bool get hasRdtscp => has(X86Feature.kRDTSCP);

  /// `has_rtm()`.
  bool get hasRtm => has(X86Feature.kRTM);

  /// `has_seam()`.
  bool get hasSeam => has(X86Feature.kSEAM);

  /// `has_serialize()`.
  bool get hasSerialize => has(X86Feature.kSERIALIZE);

  /// `has_sev()`.
  bool get hasSev => has(X86Feature.kSEV);

  /// `has_sev_es()`.
  bool get hasSevEs => has(X86Feature.kSEV_ES);

  /// `has_sev_snp()`.
  bool get hasSevSnp => has(X86Feature.kSEV_SNP);

  /// `has_skinit()`.
  bool get hasSkinit => has(X86Feature.kSKINIT);

  /// `has_smap()`.
  bool get hasSmap => has(X86Feature.kSMAP);

  /// `has_smep()`.
  bool get hasSmep => has(X86Feature.kSMEP);

  /// `has_smx()`.
  bool get hasSmx => has(X86Feature.kSMX);

  /// `has_svm()`.
  bool get hasSvm => has(X86Feature.kSVM);

  /// `has_tbm()`.
  bool get hasTbm => has(X86Feature.kTBM);

  /// `has_tse()`.
  bool get hasTse => has(X86Feature.kTSE);

  /// `has_tsxldtrk()`.
  bool get hasTsxldtrk => has(X86Feature.kTSXLDTRK);

  /// `has_uintr()`.
  bool get hasUintr => has(X86Feature.kUINTR);

  /// `has_vmx()`.
  bool get hasVmx => has(X86Feature.kVMX);

  /// `has_waitpkg()`.
  bool get hasWaitpkg => has(X86Feature.kWAITPKG);

  /// `has_wbnoinvd()`.
  bool get hasWbnoinvd => has(X86Feature.kWBNOINVD);

  /// `has_wrmsrns()`.
  bool get hasWrmsrns => has(X86Feature.kWRMSRNS);

  /// `has_xsave()`.
  bool get hasXsave => has(X86Feature.kXSAVE);

  /// `has_xsavec()`.
  bool get hasXsavec => has(X86Feature.kXSAVEC);

  /// `has_xsaveopt()`.
  bool get hasXsaveopt => has(X86Feature.kXSAVEOPT);

  /// `has_xsaves()`.
  bool get hasXsaves => has(X86Feature.kXSAVES);

  /// `has_fpu()`.
  bool get hasFpu => has(X86Feature.kFPU);

  /// `has_mmx()`.
  bool get hasMmx => has(X86Feature.kMMX);

  /// `has_mmx2()`.
  bool get hasMmx2 => has(X86Feature.kMMX2);

  /// `has_3dnow()`.
  bool get has3dnow => has(X86Feature.k3DNOW);

  /// `has_3dnow2()`.
  bool get has3dnow2 => has(X86Feature.k3DNOW2);

  /// `has_geode()`.
  bool get hasGeode => has(X86Feature.kGEODE);

  /// `has_sse()`.
  bool get hasSse => has(X86Feature.kSSE);

  /// `has_sse2()`.
  bool get hasSse2 => has(X86Feature.kSSE2);

  /// `has_sse3()`.
  bool get hasSse3 => has(X86Feature.kSSE3);

  /// `has_ssse3()`.
  bool get hasSsse3 => has(X86Feature.kSSSE3);

  /// `has_sse4_1()`.
  bool get hasSse4_1 => has(X86Feature.kSSE4_1);

  /// `has_sse4_2()`.
  bool get hasSse4_2 => has(X86Feature.kSSE4_2);

  /// `has_sse4a()`.
  bool get hasSse4a => has(X86Feature.kSSE4A);

  /// `has_pclmulqdq()`.
  bool get hasPclmulqdq => has(X86Feature.kPCLMULQDQ);

  /// `has_avx()`.
  bool get hasAvx => has(X86Feature.kAVX);

  /// `has_avx2()`.
  bool get hasAvx2 => has(X86Feature.kAVX2);

  /// `has_avx_ifma()`.
  bool get hasAvxIfma => has(X86Feature.kAVX_IFMA);

  /// `has_avx_ne_convert()`.
  bool get hasAvxNeConvert => has(X86Feature.kAVX_NE_CONVERT);

  /// `has_avx_vnni()`.
  bool get hasAvxVnni => has(X86Feature.kAVX_VNNI);

  /// `has_avx_vnni_int16()`.
  bool get hasAvxVnniInt16 => has(X86Feature.kAVX_VNNI_INT16);

  /// `has_avx_vnni_int8()`.
  bool get hasAvxVnniInt8 => has(X86Feature.kAVX_VNNI_INT8);

  /// `has_f16c()`.
  bool get hasF16c => has(X86Feature.kF16C);

  /// `has_fma()`.
  bool get hasFma => has(X86Feature.kFMA);

  /// `has_fma4()`.
  bool get hasFma4 => has(X86Feature.kFMA4);

  /// `has_xop()`.
  bool get hasXop => has(X86Feature.kXOP);

  /// `has_avx512_bf16()`.
  bool get hasAvx512Bf16 => has(X86Feature.kAVX512_BF16);

  /// `has_avx512_bitalg()`.
  bool get hasAvx512Bitalg => has(X86Feature.kAVX512_BITALG);

  /// `has_avx512_bw()`.
  bool get hasAvx512Bw => has(X86Feature.kAVX512_BW);

  /// `has_avx512_cd()`.
  bool get hasAvx512Cd => has(X86Feature.kAVX512_CD);

  /// `has_avx512_dq()`.
  bool get hasAvx512Dq => has(X86Feature.kAVX512_DQ);

  /// `has_avx512_f()`.
  bool get hasAvx512F => has(X86Feature.kAVX512_F);

  /// `has_avx512_fp16()`.
  bool get hasAvx512Fp16 => has(X86Feature.kAVX512_FP16);

  /// `has_avx512_ifma()`.
  bool get hasAvx512Ifma => has(X86Feature.kAVX512_IFMA);

  /// `has_avx512_vbmi()`.
  bool get hasAvx512Vbmi => has(X86Feature.kAVX512_VBMI);

  /// `has_avx512_vbmi2()`.
  bool get hasAvx512Vbmi2 => has(X86Feature.kAVX512_VBMI2);

  /// `has_avx512_vl()`.
  bool get hasAvx512Vl => has(X86Feature.kAVX512_VL);

  /// `has_avx512_vnni()`.
  bool get hasAvx512Vnni => has(X86Feature.kAVX512_VNNI);

  /// `has_avx512_vp2intersect()`.
  bool get hasAvx512Vp2intersect => has(X86Feature.kAVX512_VP2INTERSECT);

  /// `has_avx512_vpopcntdq()`.
  bool get hasAvx512Vpopcntdq => has(X86Feature.kAVX512_VPOPCNTDQ);

  /// `has_aesni()`.
  bool get hasAesni => has(X86Feature.kAESNI);

  /// `has_gfni()`.
  bool get hasGfni => has(X86Feature.kGFNI);

  /// `has_sha()`.
  bool get hasSha => has(X86Feature.kSHA);

  /// `has_sha512()`.
  bool get hasSha512 => has(X86Feature.kSHA512);

  /// `has_sm3()`.
  bool get hasSm3 => has(X86Feature.kSM3);

  /// `has_sm4()`.
  bool get hasSm4 => has(X86Feature.kSM4);

  /// `has_vaes()`.
  bool get hasVaes => has(X86Feature.kVAES);

  /// `has_vpclmulqdq()`.
  bool get hasVpclmulqdq => has(X86Feature.kVPCLMULQDQ);

  /// `has_kl()`.
  bool get hasKl => has(X86Feature.kKL);

  /// `has_aeskle()`.
  bool get hasAeskle => has(X86Feature.kAESKLE);

  /// `has_aesklewide_kl()`.
  bool get hasAesklewideKl => has(X86Feature.kAESKLEWIDE_KL);

  /// `has_avx10_1()`.
  bool get hasAvx10_1 => has(X86Feature.kAVX10_1);

  /// `has_avx10_2()`.
  bool get hasAvx10_2 => has(X86Feature.kAVX10_2);

  /// `has_amx_avx512()`.
  bool get hasAmxAvx512 => has(X86Feature.kAMX_AVX512);

  /// `has_amx_bf16()`.
  bool get hasAmxBf16 => has(X86Feature.kAMX_BF16);

  /// `has_amx_complex()`.
  bool get hasAmxComplex => has(X86Feature.kAMX_COMPLEX);

  /// `has_amx_fp16()`.
  bool get hasAmxFp16 => has(X86Feature.kAMX_FP16);

  /// `has_amx_fp8()`.
  bool get hasAmxFp8 => has(X86Feature.kAMX_FP8);

  /// `has_amx_int8()`.
  bool get hasAmxInt8 => has(X86Feature.kAMX_INT8);

  /// `has_amx_movrs()`.
  bool get hasAmxMovrs => has(X86Feature.kAMX_MOVRS);

  /// `has_amx_tf32()`.
  bool get hasAmxTf32 => has(X86Feature.kAMX_TF32);

  /// `has_amx_tile()`.
  bool get hasAmxTile => has(X86Feature.kAMX_TILE);

  /// `has_amx_transpose()`.
  bool get hasAmxTranspose => has(X86Feature.kAMX_TRANSPOSE);

  /// `remove_avx()`.
  void removeAvx() {
    removeAll(const [
      X86Feature.kAVX,
      X86Feature.kAVX2,
      X86Feature.kAVX_IFMA,
      X86Feature.kAVX_NE_CONVERT,
      X86Feature.kAVX_VNNI,
      X86Feature.kAVX_VNNI_INT16,
      X86Feature.kAVX_VNNI_INT8,
      X86Feature.kF16C,
      X86Feature.kFMA,
      X86Feature.kFMA4,
      X86Feature.kVAES,
      X86Feature.kVPCLMULQDQ,
      X86Feature.kXOP,
    ]);
    removeAvx512();
  }

  /// `remove_avx512()`.
  void removeAvx512() {
    removeAll(const [
      X86Feature.kAVX512_BF16,
      X86Feature.kAVX512_BITALG,
      X86Feature.kAVX512_BW,
      X86Feature.kAVX512_CD,
      X86Feature.kAVX512_DQ,
      X86Feature.kAVX512_F,
      X86Feature.kAVX512_FP16,
      X86Feature.kAVX512_IFMA,
      X86Feature.kAVX512_VBMI,
      X86Feature.kAVX512_VBMI2,
      X86Feature.kAVX512_VL,
      X86Feature.kAVX512_VNNI,
      X86Feature.kAVX512_VP2INTERSECT,
      X86Feature.kAVX512_VPOPCNTDQ,
      X86Feature.kAMX_AVX512,
    ]);
    removeAvx10();
  }

  /// `remove_avx10()`.
  ///
  /// Deviation: upstream calls `remove(kAVX10_1 | kAVX10_2)`, which removes
  /// the single id `139 | 140 == 143` ([X86Feature.kAMX_COMPLEX]) and keeps
  /// both AVX10 features (verified by running upstream); the port removes
  /// [X86Feature.kAVX10_1] and [X86Feature.kAVX10_2] as intended.
  void removeAvx10() {
    removeAll(const [X86Feature.kAVX10_1, X86Feature.kAVX10_2]);
  }

  /// `remove_amx()`.
  void removeAmx() {
    removeAll(const [
      X86Feature.kAMX_AVX512,
      X86Feature.kAMX_BF16,
      X86Feature.kAMX_COMPLEX,
      X86Feature.kAMX_FP16,
      X86Feature.kAMX_FP8,
      X86Feature.kAMX_INT8,
      X86Feature.kAMX_MOVRS,
      X86Feature.kAMX_TF32,
      X86Feature.kAMX_TILE,
      X86Feature.kAMX_TRANSPOSE,
    ]);
  }
}

/// ARM specific features data (`CpuFeatures::ARM`).
extension type CpuFeaturesArm(CpuFeatures _features) implements CpuFeatures {
  /// `has_thumb()`.
  bool get hasThumb => has(ArmFeature.kTHUMB);

  /// `has_thumb_v2()`.
  bool get hasThumbV2 => has(ArmFeature.kTHUMBv2);

  /// `has_armv6()`.
  bool get hasArmv6 => has(ArmFeature.kARMv6);

  /// `has_armv7()`.
  bool get hasArmv7 => has(ArmFeature.kARMv7);

  /// `has_armv8a()`.
  bool get hasArmv8a => has(ArmFeature.kARMv8a);

  /// `has_able()`.
  bool get hasAble => has(ArmFeature.kABLE);

  /// `has_aderr()`.
  bool get hasAderr => has(ArmFeature.kADERR);

  /// `has_aes()`.
  bool get hasAes => has(ArmFeature.kAES);

  /// `has_afp()`.
  bool get hasAfp => has(ArmFeature.kAFP);

  /// `has_aie()`.
  bool get hasAie => has(ArmFeature.kAIE);

  /// `has_amu1()`.
  bool get hasAmu1 => has(ArmFeature.kAMU1);

  /// `has_amu1_1()`.
  bool get hasAmu1_1 => has(ArmFeature.kAMU1_1);

  /// `has_anerr()`.
  bool get hasAnerr => has(ArmFeature.kANERR);

  /// `has_asimd()`.
  bool get hasAsimd => has(ArmFeature.kASIMD);

  /// `has_bf16()`.
  bool get hasBf16 => has(ArmFeature.kBF16);

  /// `has_brbe()`.
  bool get hasBrbe => has(ArmFeature.kBRBE);

  /// `has_bti()`.
  bool get hasBti => has(ArmFeature.kBTI);

  /// `has_bwe()`.
  bool get hasBwe => has(ArmFeature.kBWE);

  /// `has_ccidx()`.
  bool get hasCcidx => has(ArmFeature.kCCIDX);

  /// `has_chk()`.
  bool get hasChk => has(ArmFeature.kCHK);

  /// `has_clrbhb()`.
  bool get hasClrbhb => has(ArmFeature.kCLRBHB);

  /// `has_cmow()`.
  bool get hasCmow => has(ArmFeature.kCMOW);

  /// `has_cmpbr()`.
  bool get hasCmpbr => has(ArmFeature.kCMPBR);

  /// `has_constpacfield()`.
  bool get hasConstpacfield => has(ArmFeature.kCONSTPACFIELD);

  /// `has_cpa()`.
  bool get hasCpa => has(ArmFeature.kCPA);

  /// `has_cpa2()`.
  bool get hasCpa2 => has(ArmFeature.kCPA2);

  /// `has_cpuid()`.
  bool get hasCpuid => has(ArmFeature.kCPUID);

  /// `has_crc32()`.
  bool get hasCrc32 => has(ArmFeature.kCRC32);

  /// `has_cssc()`.
  bool get hasCssc => has(ArmFeature.kCSSC);

  /// `has_csv2()`.
  bool get hasCsv2 => has(ArmFeature.kCSV2);

  /// `has_csv2_3()`.
  bool get hasCsv2_3 => has(ArmFeature.kCSV2_3);

  /// `has_csv3()`.
  bool get hasCsv3 => has(ArmFeature.kCSV3);

  /// `has_d128()`.
  bool get hasD128 => has(ArmFeature.kD128);

  /// `has_dgh()`.
  bool get hasDgh => has(ArmFeature.kDGH);

  /// `has_dit()`.
  bool get hasDit => has(ArmFeature.kDIT);

  /// `has_dotprod()`.
  bool get hasDotprod => has(ArmFeature.kDOTPROD);

  /// `has_dpb()`.
  bool get hasDpb => has(ArmFeature.kDPB);

  /// `has_dpb2()`.
  bool get hasDpb2 => has(ArmFeature.kDPB2);

  /// `has_ebep()`.
  bool get hasEbep => has(ArmFeature.kEBEP);

  /// `has_ebf16()`.
  bool get hasEbf16 => has(ArmFeature.kEBF16);

  /// `has_ecbhb()`.
  bool get hasEcbhb => has(ArmFeature.kECBHB);

  /// `has_ecv()`.
  bool get hasEcv => has(ArmFeature.kECV);

  /// `has_edhsr()`.
  bool get hasEdhsr => has(ArmFeature.kEDHSR);

  /// `has_edsp()`.
  bool get hasEdsp => has(ArmFeature.kEDSP);

  /// `has_f8e4m3()`.
  bool get hasF8e4m3 => has(ArmFeature.kF8E4M3);

  /// `has_f8e5m2()`.
  bool get hasF8e5m2 => has(ArmFeature.kF8E5M2);

  /// `has_f8f16mm()`.
  bool get hasF8f16mm => has(ArmFeature.kF8F16MM);

  /// `has_f8f32mm()`.
  bool get hasF8f32mm => has(ArmFeature.kF8F32MM);

  /// `has_faminmax()`.
  bool get hasFaminmax => has(ArmFeature.kFAMINMAX);

  /// `has_fcma()`.
  bool get hasFcma => has(ArmFeature.kFCMA);

  /// `has_fgt()`.
  bool get hasFgt => has(ArmFeature.kFGT);

  /// `has_fgt2()`.
  bool get hasFgt2 => has(ArmFeature.kFGT2);

  /// `has_fhm()`.
  bool get hasFhm => has(ArmFeature.kFHM);

  /// `has_flagm()`.
  bool get hasFlagm => has(ArmFeature.kFLAGM);

  /// `has_flagm2()`.
  bool get hasFlagm2 => has(ArmFeature.kFLAGM2);

  /// `has_fmac()`.
  bool get hasFmac => has(ArmFeature.kFMAC);

  /// `has_fp()`.
  bool get hasFp => has(ArmFeature.kFP);

  /// `has_fp16()`.
  bool get hasFp16 => has(ArmFeature.kFP16);

  /// `has_fp16conv()`.
  bool get hasFp16conv => has(ArmFeature.kFP16CONV);

  /// `has_fp8()`.
  bool get hasFp8 => has(ArmFeature.kFP8);

  /// `has_fp8dot2()`.
  bool get hasFp8dot2 => has(ArmFeature.kFP8DOT2);

  /// `has_fp8dot4()`.
  bool get hasFp8dot4 => has(ArmFeature.kFP8DOT4);

  /// `has_fp8fma()`.
  bool get hasFp8fma => has(ArmFeature.kFP8FMA);

  /// `has_fpmr()`.
  bool get hasFpmr => has(ArmFeature.kFPMR);

  /// `has_fprcvt()`.
  bool get hasFprcvt => has(ArmFeature.kFPRCVT);

  /// `has_frintts()`.
  bool get hasFrintts => has(ArmFeature.kFRINTTS);

  /// `has_gcs()`.
  bool get hasGcs => has(ArmFeature.kGCS);

  /// `has_hacdbs()`.
  bool get hasHacdbs => has(ArmFeature.kHACDBS);

  /// `has_hafdbs()`.
  bool get hasHafdbs => has(ArmFeature.kHAFDBS);

  /// `has_haft()`.
  bool get hasHaft => has(ArmFeature.kHAFT);

  /// `has_hdbss()`.
  bool get hasHdbss => has(ArmFeature.kHDBSS);

  /// `has_hbc()`.
  bool get hasHbc => has(ArmFeature.kHBC);

  /// `has_hcx()`.
  bool get hasHcx => has(ArmFeature.kHCX);

  /// `has_hpds()`.
  bool get hasHpds => has(ArmFeature.kHPDS);

  /// `has_hpds2()`.
  bool get hasHpds2 => has(ArmFeature.kHPDS2);

  /// `has_i8mm()`.
  bool get hasI8mm => has(ArmFeature.kI8MM);

  /// `has_idiva()`.
  bool get hasIdiva => has(ArmFeature.kIDIVA);

  /// `has_idivt()`.
  bool get hasIdivt => has(ArmFeature.kIDIVT);

  /// `has_ite()`.
  bool get hasIte => has(ArmFeature.kITE);

  /// `has_jscvt()`.
  bool get hasJscvt => has(ArmFeature.kJSCVT);

  /// `has_lor()`.
  bool get hasLor => has(ArmFeature.kLOR);

  /// `has_lrcpc()`.
  bool get hasLrcpc => has(ArmFeature.kLRCPC);

  /// `has_lrcpc2()`.
  bool get hasLrcpc2 => has(ArmFeature.kLRCPC2);

  /// `has_lrcpc3()`.
  bool get hasLrcpc3 => has(ArmFeature.kLRCPC3);

  /// `has_ls64()`.
  bool get hasLs64 => has(ArmFeature.kLS64);

  /// `has_ls64_accdata()`.
  bool get hasLs64Accdata => has(ArmFeature.kLS64_ACCDATA);

  /// `has_ls64_v()`.
  bool get hasLs64V => has(ArmFeature.kLS64_V);

  /// `has_ls64wb()`.
  bool get hasLs64wb => has(ArmFeature.kLS64WB);

  /// `has_lse()`.
  bool get hasLse => has(ArmFeature.kLSE);

  /// `has_lse128()`.
  bool get hasLse128 => has(ArmFeature.kLSE128);

  /// `has_lse2()`.
  bool get hasLse2 => has(ArmFeature.kLSE2);

  /// `has_lsfe()`.
  bool get hasLsfe => has(ArmFeature.kLSFE);

  /// `has_lsui()`.
  bool get hasLsui => has(ArmFeature.kLSUI);

  /// `has_lut()`.
  bool get hasLut => has(ArmFeature.kLUT);

  /// `has_lva()`.
  bool get hasLva => has(ArmFeature.kLVA);

  /// `has_lva3()`.
  bool get hasLva3 => has(ArmFeature.kLVA3);

  /// `has_mec()`.
  bool get hasMec => has(ArmFeature.kMEC);

  /// `has_mops()`.
  bool get hasMops => has(ArmFeature.kMOPS);

  /// `has_mpam()`.
  bool get hasMpam => has(ArmFeature.kMPAM);

  /// `has_mte()`.
  bool get hasMte => has(ArmFeature.kMTE);

  /// `has_mte2()`.
  bool get hasMte2 => has(ArmFeature.kMTE2);

  /// `has_mte3()`.
  bool get hasMte3 => has(ArmFeature.kMTE3);

  /// `has_mte4()`.
  bool get hasMte4 => has(ArmFeature.kMTE4);

  /// `has_mte_asym_fault()`.
  bool get hasMteAsymFault => has(ArmFeature.kMTE_ASYM_FAULT);

  /// `has_mte_async()`.
  bool get hasMteAsync => has(ArmFeature.kMTE_ASYNC);

  /// `has_mte_canonical_tags()`.
  bool get hasMteCanonicalTags => has(ArmFeature.kMTE_CANONICAL_TAGS);

  /// `has_mte_no_address_tags()`.
  bool get hasMteNoAddressTags => has(ArmFeature.kMTE_NO_ADDRESS_TAGS);

  /// `has_mte_perm_s1()`.
  bool get hasMtePermS1 => has(ArmFeature.kMTE_PERM_S1);

  /// `has_mte_store_only()`.
  bool get hasMteStoreOnly => has(ArmFeature.kMTE_STORE_ONLY);

  /// `has_mte_tagged_far()`.
  bool get hasMteTaggedFar => has(ArmFeature.kMTE_TAGGED_FAR);

  /// `has_mtpmu()`.
  bool get hasMtpmu => has(ArmFeature.kMTPMU);

  /// `has_nmi()`.
  bool get hasNmi => has(ArmFeature.kNMI);

  /// `has_nv()`.
  bool get hasNv => has(ArmFeature.kNV);

  /// `has_nv2()`.
  bool get hasNv2 => has(ArmFeature.kNV2);

  /// `has_occmo()`.
  bool get hasOccmo => has(ArmFeature.kOCCMO);

  /// `has_pan()`.
  bool get hasPan => has(ArmFeature.kPAN);

  /// `has_pan2()`.
  bool get hasPan2 => has(ArmFeature.kPAN2);

  /// `has_pan3()`.
  bool get hasPan3 => has(ArmFeature.kPAN3);

  /// `has_pauth()`.
  bool get hasPauth => has(ArmFeature.kPAUTH);

  /// `has_pfar()`.
  bool get hasPfar => has(ArmFeature.kPFAR);

  /// `has_pmu()`.
  bool get hasPmu => has(ArmFeature.kPMU);

  /// `has_pmull()`.
  bool get hasPmull => has(ArmFeature.kPMULL);

  /// `has_prfmslc()`.
  bool get hasPrfmslc => has(ArmFeature.kPRFMSLC);

  /// `has_ras()`.
  bool get hasRas => has(ArmFeature.kRAS);

  /// `has_ras1_1()`.
  bool get hasRas1_1 => has(ArmFeature.kRAS1_1);

  /// `has_ras2()`.
  bool get hasRas2 => has(ArmFeature.kRAS2);

  /// `has_rassa2()`.
  bool get hasRassa2 => has(ArmFeature.kRASSA2);

  /// `has_rdm()`.
  bool get hasRdm => has(ArmFeature.kRDM);

  /// `has_rme()`.
  bool get hasRme => has(ArmFeature.kRME);

  /// `has_rng()`.
  bool get hasRng => has(ArmFeature.kRNG);

  /// `has_rng_trap()`.
  bool get hasRngTrap => has(ArmFeature.kRNG_TRAP);

  /// `has_rpres()`.
  bool get hasRpres => has(ArmFeature.kRPRES);

  /// `has_rprfm()`.
  bool get hasRprfm => has(ArmFeature.kRPRFM);

  /// `has_s1pie()`.
  bool get hasS1pie => has(ArmFeature.kS1PIE);

  /// `has_s1poe()`.
  bool get hasS1poe => has(ArmFeature.kS1POE);

  /// `has_s2pie()`.
  bool get hasS2pie => has(ArmFeature.kS2PIE);

  /// `has_s2poe()`.
  bool get hasS2poe => has(ArmFeature.kS2POE);

  /// `has_sb()`.
  bool get hasSb => has(ArmFeature.kSB);

  /// `has_sctlr2()`.
  bool get hasSctlr2 => has(ArmFeature.kSCTLR2);

  /// `has_sebep()`.
  bool get hasSebep => has(ArmFeature.kSEBEP);

  /// `has_sel2()`.
  bool get hasSel2 => has(ArmFeature.kSEL2);

  /// `has_sha1()`.
  bool get hasSha1 => has(ArmFeature.kSHA1);

  /// `has_sha256()`.
  bool get hasSha256 => has(ArmFeature.kSHA256);

  /// `has_sha3()`.
  bool get hasSha3 => has(ArmFeature.kSHA3);

  /// `has_sha512()`.
  bool get hasSha512 => has(ArmFeature.kSHA512);

  /// `has_sm3()`.
  bool get hasSm3 => has(ArmFeature.kSM3);

  /// `has_sm4()`.
  bool get hasSm4 => has(ArmFeature.kSM4);

  /// `has_sme()`.
  bool get hasSme => has(ArmFeature.kSME);

  /// `has_sme2()`.
  bool get hasSme2 => has(ArmFeature.kSME2);

  /// `has_sme2_1()`.
  bool get hasSme2_1 => has(ArmFeature.kSME2_1);

  /// `has_sme2_2()`.
  bool get hasSme2_2 => has(ArmFeature.kSME2_2);

  /// `has_sme_aes()`.
  bool get hasSmeAes => has(ArmFeature.kSME_AES);

  /// `has_sme_b16b16()`.
  bool get hasSmeB16b16 => has(ArmFeature.kSME_B16B16);

  /// `has_sme_b16f32()`.
  bool get hasSmeB16f32 => has(ArmFeature.kSME_B16F32);

  /// `has_sme_bi32i32()`.
  bool get hasSmeBi32i32 => has(ArmFeature.kSME_BI32I32);

  /// `has_sme_f16f16()`.
  bool get hasSmeF16f16 => has(ArmFeature.kSME_F16F16);

  /// `has_sme_f16f32()`.
  bool get hasSmeF16f32 => has(ArmFeature.kSME_F16F32);

  /// `has_sme_f32f32()`.
  bool get hasSmeF32f32 => has(ArmFeature.kSME_F32F32);

  /// `has_sme_f64f64()`.
  bool get hasSmeF64f64 => has(ArmFeature.kSME_F64F64);

  /// `has_sme_f8f16()`.
  bool get hasSmeF8f16 => has(ArmFeature.kSME_F8F16);

  /// `has_sme_f8f32()`.
  bool get hasSmeF8f32 => has(ArmFeature.kSME_F8F32);

  /// `has_sme_fa64()`.
  bool get hasSmeFa64 => has(ArmFeature.kSME_FA64);

  /// `has_sme_i16i32()`.
  bool get hasSmeI16i32 => has(ArmFeature.kSME_I16I32);

  /// `has_sme_i16i64()`.
  bool get hasSmeI16i64 => has(ArmFeature.kSME_I16I64);

  /// `has_sme_i8i32()`.
  bool get hasSmeI8i32 => has(ArmFeature.kSME_I8I32);

  /// `has_sme_lutv2()`.
  bool get hasSmeLutv2 => has(ArmFeature.kSME_LUTv2);

  /// `has_sme_mop4()`.
  bool get hasSmeMop4 => has(ArmFeature.kSME_MOP4);

  /// `has_sme_tmop()`.
  bool get hasSmeTmop => has(ArmFeature.kSME_TMOP);

  /// `has_spe()`.
  bool get hasSpe => has(ArmFeature.kSPE);

  /// `has_spe1_1()`.
  bool get hasSpe1_1 => has(ArmFeature.kSPE1_1);

  /// `has_spe1_2()`.
  bool get hasSpe1_2 => has(ArmFeature.kSPE1_2);

  /// `has_spe1_3()`.
  bool get hasSpe1_3 => has(ArmFeature.kSPE1_3);

  /// `has_spe1_4()`.
  bool get hasSpe1_4 => has(ArmFeature.kSPE1_4);

  /// `has_spe_altclk()`.
  bool get hasSpeAltclk => has(ArmFeature.kSPE_ALTCLK);

  /// `has_spe_crr()`.
  bool get hasSpeCrr => has(ArmFeature.kSPE_CRR);

  /// `has_spe_eft()`.
  bool get hasSpeEft => has(ArmFeature.kSPE_EFT);

  /// `has_spe_fds()`.
  bool get hasSpeFds => has(ArmFeature.kSPE_FDS);

  /// `has_spe_fpf()`.
  bool get hasSpeFpf => has(ArmFeature.kSPE_FPF);

  /// `has_spe_sme()`.
  bool get hasSpeSme => has(ArmFeature.kSPE_SME);

  /// `has_specres()`.
  bool get hasSpecres => has(ArmFeature.kSPECRES);

  /// `has_specres2()`.
  bool get hasSpecres2 => has(ArmFeature.kSPECRES2);

  /// `has_spmu()`.
  bool get hasSpmu => has(ArmFeature.kSPMU);

  /// `has_ssbs()`.
  bool get hasSsbs => has(ArmFeature.kSSBS);

  /// `has_ssbs2()`.
  bool get hasSsbs2 => has(ArmFeature.kSSBS2);

  /// `has_ssve_aes()`.
  bool get hasSsveAes => has(ArmFeature.kSSVE_AES);

  /// `has_ssve_bitperm()`.
  bool get hasSsveBitperm => has(ArmFeature.kSSVE_BITPERM);

  /// `has_ssve_fexpa()`.
  bool get hasSsveFexpa => has(ArmFeature.kSSVE_FEXPA);

  /// `has_ssve_fp8dot2()`.
  bool get hasSsveFp8dot2 => has(ArmFeature.kSSVE_FP8DOT2);

  /// `has_ssve_fp8dot4()`.
  bool get hasSsveFp8dot4 => has(ArmFeature.kSSVE_FP8DOT4);

  /// `has_ssve_fp8fma()`.
  bool get hasSsveFp8fma => has(ArmFeature.kSSVE_FP8FMA);

  /// `has_sve()`.
  bool get hasSve => has(ArmFeature.kSVE);

  /// `has_sve2()`.
  bool get hasSve2 => has(ArmFeature.kSVE2);

  /// `has_sve2_1()`.
  bool get hasSve2_1 => has(ArmFeature.kSVE2_1);

  /// `has_sve2_2()`.
  bool get hasSve2_2 => has(ArmFeature.kSVE2_2);

  /// `has_sve_aes()`.
  bool get hasSveAes => has(ArmFeature.kSVE_AES);

  /// `has_sve_aes2()`.
  bool get hasSveAes2 => has(ArmFeature.kSVE_AES2);

  /// `has_sve_b16b16()`.
  bool get hasSveB16b16 => has(ArmFeature.kSVE_B16B16);

  /// `has_sve_bf16()`.
  bool get hasSveBf16 => has(ArmFeature.kSVE_BF16);

  /// `has_sve_bfscale()`.
  bool get hasSveBfscale => has(ArmFeature.kSVE_BFSCALE);

  /// `has_sve_bitperm()`.
  bool get hasSveBitperm => has(ArmFeature.kSVE_BITPERM);

  /// `has_sve_ebf16()`.
  bool get hasSveEbf16 => has(ArmFeature.kSVE_EBF16);

  /// `has_sve_eltperm()`.
  bool get hasSveEltperm => has(ArmFeature.kSVE_ELTPERM);

  /// `has_sve_f16mm()`.
  bool get hasSveF16mm => has(ArmFeature.kSVE_F16MM);

  /// `has_sve_f32mm()`.
  bool get hasSveF32mm => has(ArmFeature.kSVE_F32MM);

  /// `has_sve_f64mm()`.
  bool get hasSveF64mm => has(ArmFeature.kSVE_F64MM);

  /// `has_sve_i8mm()`.
  bool get hasSveI8mm => has(ArmFeature.kSVE_I8MM);

  /// `has_sve_pmull128()`.
  bool get hasSvePmull128 => has(ArmFeature.kSVE_PMULL128);

  /// `has_sve_sha3()`.
  bool get hasSveSha3 => has(ArmFeature.kSVE_SHA3);

  /// `has_sve_sm4()`.
  bool get hasSveSm4 => has(ArmFeature.kSVE_SM4);

  /// `has_sysinstr128()`.
  bool get hasSysinstr128 => has(ArmFeature.kSYSINSTR128);

  /// `has_sysreg128()`.
  bool get hasSysreg128 => has(ArmFeature.kSYSREG128);

  /// `has_the()`.
  bool get hasThe => has(ArmFeature.kTHE);

  /// `has_tlbios()`.
  bool get hasTlbios => has(ArmFeature.kTLBIOS);

  /// `has_tlbirange()`.
  bool get hasTlbirange => has(ArmFeature.kTLBIRANGE);

  /// `has_tlbiw()`.
  bool get hasTlbiw => has(ArmFeature.kTLBIW);

  /// `has_tme()`.
  bool get hasTme => has(ArmFeature.kTME);

  /// `has_trf()`.
  bool get hasTrf => has(ArmFeature.kTRF);

  /// `has_uao()`.
  bool get hasUao => has(ArmFeature.kUAO);

  /// `has_vfp_d32()`.
  bool get hasVfpD32 => has(ArmFeature.kVFP_D32);

  /// `has_vhe()`.
  bool get hasVhe => has(ArmFeature.kVHE);

  /// `has_vmid16()`.
  bool get hasVmid16 => has(ArmFeature.kVMID16);

  /// `has_wfxt()`.
  bool get hasWfxt => has(ArmFeature.kWFXT);

  /// `has_xnx()`.
  bool get hasXnx => has(ArmFeature.kXNX);

  /// `has_xs()`.
  bool get hasXs => has(ArmFeature.kXS);
}

// =============================================================================
// CpuHints
// =============================================================================

/// Micro-architectural hints that can be used for optimization purposes and
/// are not part of [CpuFeatures] (`CpuHints` flags).
abstract final class CpuHints {
  /// No hints.
  static const int kNone = 0x0;

  /// CPU provides fast 8-bit masked loads and stores.
  static const int kVecMaskedOps8 = 0x00000001;

  /// CPU provides fast 16-bit masked loads and stores.
  static const int kVecMaskedOps16 = 0x00000002;

  /// CPU provides fast 32-bit masked loads and stores.
  static const int kVecMaskedOps32 = 0x00000004;

  /// CPU provides fast 64-bit masked loads and stores.
  static const int kVecMaskedOps64 = 0x00000008;

  /// CPU provides low-latency 32-bit multiplication (AMD CPUs).
  static const int kVecFastIntMul32 = 0x00000010;

  /// CPU provides low-latency 64-bit multiplication (AMD CPUs).
  static const int kVecFastIntMul64 = 0x00000020;

  /// CPU provides fast hardware gathers, which are faster than a sequence of
  /// loads and inserts.
  static const int kVecFastGather = 0x00000040;

  /// CPU has fast stores with mask.
  ///
  /// This is a hint to the compiler to emit a masked store instead of a
  /// sequence having branches.
  static const int kVecMaskedStore = 0x00000080;
}

// =============================================================================
// CpuInfo
// =============================================================================

/// CPU information (`CpuInfo`).
class CpuInfo {
  /// Architecture.
  Arch arch = Arch.unknown;

  /// Sub-architecture.
  SubArch subArch = SubArch.unknown;

  /// True if the CPU was detected, false if the detection failed or it's not
  /// available.
  bool wasDetected = false;

  /// CPU family ID.
  ///
  /// The information provided depends on architecture and OS:
  ///   - X86: family identifier matches the FamilyId read by using CPUID.
  ///   - ARM: Apple - returns Apple Family identifier returned by
  ///     `sysctlbyname("hw.cpufamily")`.
  int familyId = 0;

  /// CPU model ID (X86: the ModelId read by using CPUID).
  int modelId = 0;

  /// CPU brand ID (X86: the BrandId read by using CPUID).
  int brandId = 0;

  /// CPU stepping (X86: the Stepping read by using CPUID).
  int stepping = 0;

  /// Processor type (X86: the ProcessorType read by using CPUID).
  int processorType = 0;

  /// Maximum number of addressable IDs for logical processors.
  int maxLogicalProcessors = 0;

  /// Cache line size (in bytes).
  int cacheLineSize = 0;

  /// Number of hardware threads.
  int hwThreadCount = 0;

  /// CPU vendor string (`FixedString<16>`, e.g. `INTEL`, `AMD`, `APPLE`).
  String vendor = '';

  /// CPU brand string (`FixedString<64>`).
  String brand = '';

  /// CPU features.
  final CpuFeatures features;

  /// CPU hints ([CpuHints] flags).
  int hints = CpuHints.kNone;

  /// Creates a new CpuInfo instance.
  CpuInfo() : features = CpuFeatures();

  /// Creates a copy of [other] instance.
  CpuInfo.from(CpuInfo other) : features = CpuFeatures.from(other.features) {
    _assign(other);
  }

  void _assign(CpuInfo other) {
    arch = other.arch;
    subArch = other.subArch;
    wasDetected = other.wasDetected;
    familyId = other.familyId;
    modelId = other.modelId;
    brandId = other.brandId;
    stepping = other.stepping;
    processorType = other.processorType;
    maxLogicalProcessors = other.maxLogicalProcessors;
    cacheLineSize = other.cacheLineSize;
    hwThreadCount = other.hwThreadCount;
    vendor = other.vendor;
    brand = other.brand;
    features.bits.setAll(0, other.features.bits);
    hints = other.hints;
  }

  static CpuInfo? _host;

  /// Returns the host CPU information (`host()`).
  ///
  /// The returned instance is global - it's setup only once and then shared
  /// (upstream returns a const reference): it must not be modified, use
  /// [CpuInfo.from] or [CpuFeatures.from] to get a modifiable copy.
  static CpuInfo host() => _host ??= _detectHost();

  /// Updates CPU hints based on the CPU data and features
  /// (`recalculate_hints()`).
  ///
  /// As upstream, the hints are computed for the host architecture family
  /// (X86 or ARM), independently of `info.arch`.
  static int recalculateHints(CpuInfo info, CpuFeatures features) {
    final host = Arch.host;
    if (host.isX86Family) return _recalculateHintsX86(info, features.x86);
    if (host.isArmFamily) return _recalculateHintsArm(info, features.arm);
    return CpuHints.kNone;
  }

  /// Initializes CpuInfo architecture and sub-architecture members to [arch]
  /// and [subArch], respectively (`init_arch()`).
  void initArch(Arch arch, [SubArch subArch = SubArch.unknown]) {
    this.arch = arch;
    this.subArch = subArch;
  }

  /// Resets this [CpuInfo] to a default constructed state (`reset()`).
  void reset() => _assign(CpuInfo());

  /// Tests whether the CPU vendor string is equal to [s] (`is_vendor()`).
  bool isVendor(String s) => vendor == s;

  /// Tests whether the CPU has the given [featureId] (`has_feature()`).
  bool hasFeature(int featureId) => features.has(featureId);

  /// Adds the given CPU [featureId] to the list of features
  /// (`add_feature()`).
  void addFeature(int featureId) => features.add(featureId);

  /// Removes the given CPU [featureId] from the list of features
  /// (`remove_feature()`).
  void removeFeature(int featureId) => features.remove(featureId);

  /// Updates CPU hints based on the CPU data and features
  /// (`update_hints()`).
  void updateHints() => hints = recalculateHints(this, features);

  @override
  String toString() => 'CpuInfo(arch: ${arch.name}, vendor: $vendor, '
      'brand: $brand, familyId: $familyId, modelId: $modelId, '
      'hwThreadCount: $hwThreadCount, features: ${features.ids.join(' ')})';
}

// =============================================================================
// CpuInfo - Detect - Host
// =============================================================================

CpuInfo _detectHost() {
  final cpu = CpuInfo();
  cpu.arch = Arch.host;
  cpu.subArch = SubArch.host;

  final arch = cpu.arch;
  if (arch.isX86Family) {
    _detectHostX86Cpu(cpu);
  } else if (arch.isArmFamily) {
    _detectHostArmCpu(cpu);
  }
  cpu.hwThreadCount = _detectHwThreadCount();
  cpu.updateHints();
  return cpu;
}

// CpuInfo - Detect - HW-Thread Count
// ==================================

/// Windows `SYSTEM_INFO`.
final class _SystemInfo extends Struct {
  @Uint16()
  external int wProcessorArchitecture;
  @Uint16()
  external int wReserved;
  @Uint32()
  external int dwPageSize;
  external Pointer<Void> lpMinimumApplicationAddress;
  external Pointer<Void> lpMaximumApplicationAddress;
  @UintPtr()
  external int dwActiveProcessorMask;
  @Uint32()
  external int dwNumberOfProcessors;
  @Uint32()
  external int dwProcessorType;
  @Uint32()
  external int dwAllocationGranularity;
  @Uint16()
  external int wProcessorLevel;
  @Uint16()
  external int wProcessorRevision;
}

DynamicLibrary? _kernel32Lib;
DynamicLibrary get _kernel32 =>
    _kernel32Lib ??= DynamicLibrary.open('kernel32.dll');

/// `detect_hw_thread_count()`: `GetSystemInfo()` on Windows,
/// `sysconf(_SC_NPROCESSORS_ONLN)` elsewhere.
int _detectHwThreadCount() {
  if (Platform.isWindows) {
    final getSystemInfo = _kernel32.lookupFunction<
        Void Function(Pointer<_SystemInfo>),
        void Function(Pointer<_SystemInfo>)>('GetSystemInfo');
    final info = NativeHeap.allocZeroed(sizeOf<_SystemInfo>());
    try {
      getSystemInfo(info.cast<_SystemInfo>());
      return info.cast<_SystemInfo>().ref.dwNumberOfProcessors;
    } finally {
      NativeHeap.release(info);
    }
  }

  // `_SC_NPROCESSORS_ONLN` of the C library.
  final int name;
  if (Platform.isMacOS || Platform.isIOS) {
    name = 58;
  } else if (Platform.isLinux || Platform.isAndroid || Platform.isFuchsia) {
    name = 84;
  } else {
    return 1;
  }
  final sysconf =
      libc.lookupFunction<Long Function(Int), int Function(int)>('sysconf');
  final res = sysconf(name);
  return res <= 0 ? 1 : res & 0xFFFFFFFF;
}

// =============================================================================
// CpuInfo - Detect - X86
// =============================================================================

/// Executes `cpuid` with EAX = [eax] and ECX = [ecx] and returns
/// `[eax, ebx, ecx, edx]` (`cpuid_query()`).
typedef X86CpuidQuery = List<int> Function(int eax, int ecx);

/// Executes `xgetbv` with ECX = [ecx] and returns `[eax, edx]`
/// (`xgetbv_query()`).
typedef X86XgetbvQuery = List<int> Function(int ecx);

bool _bitTest(int x, int n) => ((x >>> n) & 1) != 0;

/// Map a 12-byte vendor string returned by `cpuid` into a `CpuInfo::Vendor`
/// ID (`simplify_cpu_vendor()`).
void _simplifyCpuVendor(CpuInfo cpu, int d0, int d1, int d2) {
  const table = <(String, List<int>)>[
    ('AMD', [0x68747541, 0x69746E65, 0x444D4163]), // "AuthenticAMD"
    ('INTEL', [0x756E6547, 0x49656E69, 0x6C65746E]), // "GenuineIntel"
    ('VIA', [0x746E6543, 0x48727561, 0x736C7561]), // "CentaurHauls"
    ('VIA', [0x00414956, 0x00414956, 0x00414956]), // "VIA\0VIA\0VIA\0"
  ];

  for (final (normalized, d) in table) {
    if (d[0] == d0 && d[1] == d1 && d[2] == d2) {
      cpu.vendor = normalized;
      return;
    }
  }
  cpu.vendor = 'UNKNOWN';
}

/// `simplify_cpu_brand()`: removes some unnecessary spaces of the
/// NUL-terminated brand string in [s].
void _simplifyCpuBrand(Uint8List s) {
  var d = 0;
  var i = 0;

  var c = s[0];
  var prev = 0;

  // Used to always clear the current character to ensure that the result
  // doesn't contain garbage after a new null terminator is placed at the end.
  s[0] = 0;

  for (;;) {
    if (c == 0) {
      break;
    }

    final next = s[i + 1];
    if (!(c == 0x20 &&
        (prev == 0x40 || next == 0x20 || next == 0x40 || next == 0))) {
      s[d++] = c;
      prev = c;
    }

    c = s[++i];
    s[i] = 0;
  }

  s[d] = 0;
}

/// Decodes the NUL-terminated string of [bytes] (`FixedString::str`).
String _fixedString(Uint8List bytes) {
  var n = 0;
  while (n < bytes.length && bytes[n] != 0) {
    n++;
  }
  return String.fromCharCodes(bytes, 0, n);
}

/// `detect_x86_cpu()`: fills [cpu] from the results of [cpuidQuery] and
/// [xgetbvQuery]. [isApple] selects upstream's `__APPLE__` path (on-demand
/// AVX-512 support, the XCR0 AVX-512 bits are not required).
void detectX86Cpu(
    CpuInfo cpu, X86CpuidQuery cpuidQuery, X86XgetbvQuery xgetbvQuery,
    {required bool isApple}) {
  List<int> regs;
  var xcr0Eax = 0;
  final features = cpu.features.x86;

  cpu.wasDetected = true;
  cpu.maxLogicalProcessors = 1;

  // We are gonna execute CPUID, which was introduced by I486, so it's the
  // requirement.
  features.add(X86Feature.kI486);

  // CPUID EAX=0x00 (Basic CPUID Information)
  // ----------------------------------------

  // Get vendor string/id.
  regs = cpuidQuery(0x0, 0);

  var maxId = regs[0];
  var maxSubLeafId0x7 = 0;

  _simplifyCpuVendor(cpu, regs[1], regs[3], regs[2]);

  // CPUID EAX=0x01 (Basic CPUID Information)
  // ----------------------------------------

  if (maxId >= 0x01) {
    // Get feature flags in ECX/EDX and family/model in EAX.
    regs = cpuidQuery(0x1, 0);
    final eax = regs[0], ebx = regs[1], ecx = regs[2], edx = regs[3];

    // Fill family and model fields.
    var modelId = (eax >>> 4) & 0x0F;
    var familyId = (eax >>> 8) & 0x0F;

    // Use extended family and model fields.
    if (familyId == 0x06 || familyId == 0x0F) {
      modelId += ((eax >>> 16) & 0x0F) << 4;
    }

    if (familyId == 0x0F) {
      familyId += (eax >>> 20) & 0xFF;
    }

    cpu.modelId = modelId;
    cpu.familyId = familyId;
    cpu.brandId = ebx & 0xFF;
    cpu.processorType = (eax >>> 12) & 0x03;
    cpu.maxLogicalProcessors = (ebx >>> 16) & 0xFF;
    cpu.stepping = eax & 0x0F;
    cpu.cacheLineSize = ((ebx >>> 8) & 0xFF) * 8;

    features.addIf(_bitTest(ecx, 0), X86Feature.kSSE3);
    features.addIf(_bitTest(ecx, 1), X86Feature.kPCLMULQDQ);
    features.addIf(_bitTest(ecx, 3), X86Feature.kMONITOR);
    features.addIf(_bitTest(ecx, 5), X86Feature.kVMX);
    features.addIf(_bitTest(ecx, 6), X86Feature.kSMX);
    features.addIf(_bitTest(ecx, 9), X86Feature.kSSSE3);
    features.addIf(_bitTest(ecx, 13), X86Feature.kCMPXCHG16B);
    features.addIf(_bitTest(ecx, 19), X86Feature.kSSE4_1);
    features.addIf(_bitTest(ecx, 20), X86Feature.kSSE4_2);
    features.addIf(_bitTest(ecx, 22), X86Feature.kMOVBE);
    features.addIf(_bitTest(ecx, 23), X86Feature.kPOPCNT);
    features.addIf(_bitTest(ecx, 25), X86Feature.kAESNI);
    features.addIf(_bitTest(ecx, 26), X86Feature.kXSAVE);
    features.addIf(_bitTest(ecx, 27), X86Feature.kOSXSAVE);
    features.addIf(_bitTest(ecx, 30), X86Feature.kRDRAND);
    features.addIf(_bitTest(edx, 0), X86Feature.kFPU);
    features.addIf(_bitTest(edx, 4), X86Feature.kRDTSC);
    features.addIf(_bitTest(edx, 5), X86Feature.kMSR);
    features.addIf(_bitTest(edx, 8), X86Feature.kCMPXCHG8B);
    features.addIf(_bitTest(edx, 15), X86Feature.kCMOV);
    features.addIf(_bitTest(edx, 19), X86Feature.kCLFLUSH);
    features.addIf(_bitTest(edx, 23), X86Feature.kMMX);
    features.addIf(_bitTest(edx, 24), X86Feature.kFXSR);
    features
        .addAllIf(_bitTest(edx, 25), const [X86Feature.kSSE, X86Feature.kMMX2]);
    features
        .addAllIf(_bitTest(edx, 26), const [X86Feature.kSSE2, X86Feature.kSSE]);
    features.addIf(_bitTest(edx, 28), X86Feature.kMT);

    // Get the content of XCR0 if supported by the CPU and enabled by the OS.
    if (features.hasXsave && features.hasOsxsave) {
      xcr0Eax = xgetbvQuery(0)[0];
    }

    // Detect AVX+.
    if (_bitTest(ecx, 28)) {
      // - XCR0[2:1] == 11b
      //   XMM & YMM states need to be enabled by OS.
      if ((xcr0Eax & 0x00000006) == 0x00000006) {
        features.add(X86Feature.kAVX);
        features.addIf(_bitTest(ecx, 12), X86Feature.kFMA);
        features.addIf(_bitTest(ecx, 29), X86Feature.kF16C);
      }
    }
  }

  const kXCR0AMXBits = 0x3 << 17;
  final amxEnabled = (xcr0Eax & kXCR0AMXBits) == kXCR0AMXBits;

  // Apple platform provides on-demand AVX512 support. When an AVX512
  // instruction is used the first time it results in #UD, which would cause
  // the thread being promoted to use AVX512 support by the OS in addition to
  // enabling the necessary bits in XCR0 register.
  //
  // Elsewhere:
  // - XCR0[2:1] ==  11b - XMM/YMM states need to be enabled by OS.
  // - XCR0[7:5] == 111b - Upper 256-bit of ZMM0-XMM15 and ZMM16-ZMM31 need
  //   to be enabled by OS.
  const kXCR0AVX512Bits = (0x3 << 1) | (0x7 << 5);
  final avx512Enabled =
      isApple || (xcr0Eax & kXCR0AVX512Bits) == kXCR0AVX512Bits;

  var avx10Enabled = false;

  // CPUID EAX=0x07 ECX=0 (Structured Extended Feature Flags Enumeration Leaf)
  // -------------------------------------------------------------------------

  if (maxId >= 0x07) {
    regs = cpuidQuery(0x7, 0);
    final eax = regs[0], ebx = regs[1], ecx = regs[2], edx = regs[3];

    maxSubLeafId0x7 = eax;

    features.addIf(_bitTest(ebx, 0), X86Feature.kFSGSBASE);
    features.addIf(_bitTest(ebx, 3), X86Feature.kBMI);
    features.addIf(_bitTest(ebx, 7), X86Feature.kSMEP);
    features.addIf(_bitTest(ebx, 8), X86Feature.kBMI2);
    features.addIf(_bitTest(ebx, 9), X86Feature.kERMS);
    features.addIf(_bitTest(ebx, 18), X86Feature.kRDSEED);
    features.addIf(_bitTest(ebx, 19), X86Feature.kADX);
    features.addIf(_bitTest(ebx, 20), X86Feature.kSMAP);
    features.addIf(_bitTest(ebx, 23), X86Feature.kCLFLUSHOPT);
    features.addIf(_bitTest(ebx, 24), X86Feature.kCLWB);
    features.addIf(_bitTest(ebx, 29), X86Feature.kSHA);
    features.addIf(_bitTest(ecx, 0), X86Feature.kPREFETCHWT1);
    features.addIf(_bitTest(ecx, 4), X86Feature.kOSPKE);
    features.addIf(_bitTest(ecx, 5), X86Feature.kWAITPKG);
    features.addIf(_bitTest(ecx, 7), X86Feature.kCET_SS);
    features.addIf(_bitTest(ecx, 8), X86Feature.kGFNI);
    features.addIf(_bitTest(ecx, 9), X86Feature.kVAES);
    features.addIf(_bitTest(ecx, 10), X86Feature.kVPCLMULQDQ);
    features.addIf(_bitTest(ecx, 22), X86Feature.kRDPID);
    features.addIf(_bitTest(ecx, 23), X86Feature.kKL);
    features.addIf(_bitTest(ecx, 25), X86Feature.kCLDEMOTE);
    features.addIf(_bitTest(ecx, 27), X86Feature.kMOVDIRI);
    features.addIf(_bitTest(ecx, 28), X86Feature.kMOVDIR64B);
    features.addIf(_bitTest(ecx, 29), X86Feature.kENQCMD);
    features.addIf(_bitTest(edx, 4), X86Feature.kFSRM);
    features.addIf(_bitTest(edx, 5), X86Feature.kUINTR);
    features.addIf(_bitTest(edx, 14), X86Feature.kSERIALIZE);
    features.addIf(_bitTest(edx, 16), X86Feature.kTSXLDTRK);
    features.addIf(_bitTest(edx, 18), X86Feature.kPCONFIG);
    features.addIf(_bitTest(edx, 20), X86Feature.kCET_IBT);

    if (_bitTest(ebx, 5) && features.hasAvx) {
      features.add(X86Feature.kAVX2);
    }

    if (avx512Enabled && _bitTest(ebx, 16)) {
      features.add(X86Feature.kAVX512_F);

      features.addIf(_bitTest(ebx, 17), X86Feature.kAVX512_DQ);
      features.addIf(_bitTest(ebx, 21), X86Feature.kAVX512_IFMA);
      features.addIf(_bitTest(ebx, 28), X86Feature.kAVX512_CD);
      features.addIf(_bitTest(ebx, 30), X86Feature.kAVX512_BW);
      features.addIf(_bitTest(ebx, 31), X86Feature.kAVX512_VL);
      features.addIf(_bitTest(ecx, 1), X86Feature.kAVX512_VBMI);
      features.addIf(_bitTest(ecx, 6), X86Feature.kAVX512_VBMI2);
      features.addIf(_bitTest(ecx, 11), X86Feature.kAVX512_VNNI);
      features.addIf(_bitTest(ecx, 12), X86Feature.kAVX512_BITALG);
      features.addIf(_bitTest(ecx, 14), X86Feature.kAVX512_VPOPCNTDQ);
      features.addIf(_bitTest(edx, 8), X86Feature.kAVX512_VP2INTERSECT);
      features.addIf(_bitTest(edx, 23), X86Feature.kAVX512_FP16);
    }

    if (amxEnabled) {
      features.addIf(_bitTest(edx, 22), X86Feature.kAMX_BF16);
      features.addIf(_bitTest(edx, 24), X86Feature.kAMX_TILE);
      features.addIf(_bitTest(edx, 25), X86Feature.kAMX_INT8);
    }
  }

  // CPUID EAX=0x07 ECX=1 (Structured Extended Feature Enumeration Sub-leaf)
  // -----------------------------------------------------------------------

  if (maxSubLeafId0x7 >= 1) {
    regs = cpuidQuery(0x7, 1);
    final eax = regs[0], ebx = regs[1], ecx = regs[2], edx = regs[3];

    features.addIf(_bitTest(eax, 0), X86Feature.kSHA512);
    features.addIf(_bitTest(eax, 1), X86Feature.kSM3);
    features.addIf(_bitTest(eax, 2), X86Feature.kSM4);
    features.addIf(_bitTest(eax, 3), X86Feature.kRAO_INT);
    features.addIf(_bitTest(eax, 7), X86Feature.kCMPCCXADD);
    features.addIf(_bitTest(eax, 10), X86Feature.kFZRM);
    features.addIf(_bitTest(eax, 11), X86Feature.kFSRS);
    features.addIf(_bitTest(eax, 12), X86Feature.kFSRC);
    features.addIf(_bitTest(eax, 19), X86Feature.kWRMSRNS);
    features.addIf(_bitTest(eax, 22), X86Feature.kHRESET);
    features.addIf(_bitTest(eax, 26), X86Feature.kLAM);
    features.addIf(_bitTest(eax, 27), X86Feature.kMSRLIST);
    features.addIf(_bitTest(eax, 31), X86Feature.kMOVRS);
    features.addIf(_bitTest(ecx, 5), X86Feature.kMSR_IMM);
    features.addIf(_bitTest(ebx, 1), X86Feature.kTSE);
    features.addIf(_bitTest(edx, 14), X86Feature.kPREFETCHI);
    features.addIf(_bitTest(edx, 18), X86Feature.kCET_SSS);
    features.addIf(_bitTest(edx, 21), X86Feature.kAPX_F);

    if (features.hasAvx2) {
      features.addIf(_bitTest(eax, 4), X86Feature.kAVX_VNNI);
      features.addIf(_bitTest(eax, 23), X86Feature.kAVX_IFMA);
      features.addIf(_bitTest(edx, 4), X86Feature.kAVX_VNNI_INT8);
      features.addIf(_bitTest(edx, 5), X86Feature.kAVX_NE_CONVERT);
      features.addIf(_bitTest(edx, 10), X86Feature.kAVX_VNNI_INT16);
    }

    if (features.hasAvx512F) {
      features.addIf(_bitTest(eax, 5), X86Feature.kAVX512_BF16);
    }

    if (features.hasAvx512F) {
      avx10Enabled = _bitTest(edx, 19);
    }

    if (amxEnabled) {
      features.addIf(_bitTest(eax, 21), X86Feature.kAMX_FP16);
      features.addIf(_bitTest(edx, 8), X86Feature.kAMX_COMPLEX);
    }
  }

  // CPUID EAX=0x0D ECX=1 (Processor Extended State Enumeration Sub-leaf)
  // --------------------------------------------------------------------

  if (maxId >= 0x0D) {
    regs = cpuidQuery(0xD, 1);
    final eax = regs[0];

    features.addIf(_bitTest(eax, 0), X86Feature.kXSAVEOPT);
    features.addIf(_bitTest(eax, 1), X86Feature.kXSAVEC);
    features.addIf(_bitTest(eax, 3), X86Feature.kXSAVES);
  }

  // CPUID EAX=0x0E ECX=0 (Processor Trace Enumeration Main Leaf)
  // ------------------------------------------------------------

  if (maxId >= 0x0E) {
    regs = cpuidQuery(0x0E, 0);

    features.addIf(_bitTest(regs[1], 4), X86Feature.kPTWRITE);
  }

  // CPUID EAX=0x19 ECX=0 (Key Locker Leaf)
  // --------------------------------------

  if (maxId >= 0x19 && features.hasKl) {
    regs = cpuidQuery(0x19, 0);
    final ebx = regs[1];

    features.addIf(_bitTest(ebx, 0), X86Feature.kAESKLE);
    features.addIf(
        _bitTest(ebx, 0) && _bitTest(ebx, 2), X86Feature.kAESKLEWIDE_KL);
  }

  // CPUID EAX=0x1E ECX=1 (TMUL Information Sub-leaf)
  // ------------------------------------------------

  if (maxId >= 0x1E && features.hasAmxTile) {
    regs = cpuidQuery(0x1E, 1);
    final eax = regs[0];

    // NOTE: Some AMX flags are mirrored here from CPUID[0x07, 0x00].
    features.addIf(_bitTest(eax, 0), X86Feature.kAMX_INT8);
    features.addIf(_bitTest(eax, 1), X86Feature.kAMX_BF16);
    features.addIf(_bitTest(eax, 2), X86Feature.kAMX_COMPLEX);
    features.addIf(_bitTest(eax, 3), X86Feature.kAMX_FP16);
    features.addIf(_bitTest(eax, 4), X86Feature.kAMX_FP8);
    features.addIf(_bitTest(eax, 5), X86Feature.kAMX_TRANSPOSE);
    features.addIf(_bitTest(eax, 6), X86Feature.kAMX_TF32);
    features.addIf(_bitTest(eax, 7), X86Feature.kAMX_AVX512);
    features.addIf(_bitTest(eax, 8), X86Feature.kAMX_MOVRS);
  }

  // CPUID EAX=0x24 ECX=0 (AVX10 Information)
  // ----------------------------------------

  if (maxId >= 0x24 && avx10Enabled) {
    // EAX output is the maximum supported sub-leaf.
    regs = cpuidQuery(0x24, 0);

    // AVX10 Converged Vector ISA version.
    final ver = regs[1] & 0xFF;

    features.addIf(ver >= 1, X86Feature.kAVX10_1);
    features.addIf(ver >= 2, X86Feature.kAVX10_2);
  }

  // CPUID EAX=0x80000000...max_id
  // ----------------------------

  maxId = 0x80000000;
  var i = maxId;

  // The highest EAX that we understand.
  const kHighestProcessedEAX = 0x8000001F;

  // Several CPUID calls are required to get the whole brand string. It's
  // easier to copy one DWORD at a time instead of copying the string a byte
  // by byte.
  final brand = Uint8List(64);
  final brandView = ByteData.sublistView(brand);
  var brandIndex = 0;
  do {
    regs = cpuidQuery(i, 0);
    final eax = regs[0], ebx = regs[1], ecx = regs[2], edx = regs[3];
    switch (i) {
      case 0x80000000:
        maxId = eax < kHighestProcessedEAX ? eax : kHighestProcessedEAX;

      case 0x80000001:
        features.addIf(_bitTest(ecx, 0), X86Feature.kLAHFSAHF);
        features.addIf(_bitTest(ecx, 2), X86Feature.kSVM);
        features.addIf(_bitTest(ecx, 5), X86Feature.kLZCNT);
        features.addIf(_bitTest(ecx, 6), X86Feature.kSSE4A);
        features.addIf(_bitTest(ecx, 7), X86Feature.kMSSE);
        features.addIf(_bitTest(ecx, 8), X86Feature.kPREFETCHW);
        features.addIf(_bitTest(ecx, 12), X86Feature.kSKINIT);
        features.addIf(_bitTest(ecx, 15), X86Feature.kLWP);
        features.addIf(_bitTest(ecx, 21), X86Feature.kTBM);
        features.addIf(_bitTest(ecx, 29), X86Feature.kMONITORX);
        features.addIf(_bitTest(edx, 20), X86Feature.kNX);
        features.addIf(_bitTest(edx, 21), X86Feature.kFXSROPT);
        features.addIf(_bitTest(edx, 22), X86Feature.kMMX2);
        features.addIf(_bitTest(edx, 27), X86Feature.kRDTSCP);
        features.addIf(_bitTest(edx, 29), X86Feature.kPREFETCHW);
        features.addAllIf(
            _bitTest(edx, 30), const [X86Feature.k3DNOW2, X86Feature.kMMX2]);
        features.addIf(_bitTest(edx, 31), X86Feature.kPREFETCHW);

        if (features.hasAvx) {
          features.addIf(_bitTest(ecx, 11), X86Feature.kXOP);
          features.addIf(_bitTest(ecx, 16), X86Feature.kFMA4);
        }

        // This feature seems to be only supported by AMD.
        if (cpu.isVendor('AMD')) {
          features.addIf(_bitTest(ecx, 4), X86Feature.kALTMOVCR8);
        }

      case 0x80000002:
      case 0x80000003:
      case 0x80000004:
        brandView.setUint32(brandIndex, eax, Endian.little);
        brandView.setUint32(brandIndex + 4, ebx, Endian.little);
        brandView.setUint32(brandIndex + 8, ecx, Endian.little);
        brandView.setUint32(brandIndex + 12, edx, Endian.little);
        brandIndex += 16;

        // Go directly to the next one we are interested in.
        if (i == 0x80000004) i = 0x80000008 - 1;

      case 0x80000008:
        features.addIf(_bitTest(ebx, 0), X86Feature.kCLZERO);
        features.addIf(_bitTest(ebx, 0), X86Feature.kRDPRU);
        features.addIf(_bitTest(ebx, 8), X86Feature.kMCOMMIT);
        features.addIf(_bitTest(ebx, 9), X86Feature.kWBNOINVD);

        // Go directly to the next one we are interested in.
        i = 0x8000001F - 1;

      case 0x8000001F:
        features.addIf(_bitTest(eax, 0), X86Feature.kSME);
        features.addIf(_bitTest(eax, 1), X86Feature.kSEV);
        features.addIf(_bitTest(eax, 3), X86Feature.kSEV_ES);
        features.addIf(_bitTest(eax, 4), X86Feature.kSEV_SNP);
        features.addIf(_bitTest(eax, 6), X86Feature.kRMPQUERY);
    }
  } while (++i <= maxId);

  // Simplify CPU brand string a bit by removing some unnecessary spaces.
  _simplifyCpuBrand(brand);
  cpu.brand = _fixedString(brand);
}

/// `recalculate_hints()` (x86).
int _recalculateHintsX86(CpuInfo cpuInfo, CpuFeaturesX86 features) {
  var hints = CpuHints.kNone;

  // Vendor Independent CPU Hints
  // ----------------------------

  if (features.hasAvx2) {
    hints |= CpuHints.kVecMaskedOps32 | CpuHints.kVecMaskedOps64;
  }

  if (features.hasAvx512Bw) {
    hints |= CpuHints.kVecMaskedOps8 |
        CpuHints.kVecMaskedOps16 |
        CpuHints.kVecMaskedOps32 |
        CpuHints.kVecMaskedOps64;
  }

  // Select optimization flags based on CPU vendor and micro-architecture.

  // AMD Specific CPU Hints
  // ----------------------

  if (cpuInfo.isVendor('AMD')) {
    // Zen 3+ has fast gathers, scalar loads and shuffles are faster on Zen 2
    // and older CPUs.
    if (cpuInfo.familyId >= 0x19) {
      hints |= CpuHints.kVecFastGather;
    }

    // Zen 1+ provides low-latency VPMULLD instruction.
    if (features.hasAvx2) {
      hints |= CpuHints.kVecFastIntMul32;
    }

    // Zen 4+ provides low-latency VPMULLQ instruction.
    if (features.hasAvx512Dq) {
      hints |= CpuHints.kVecFastIntMul64;
    }

    // Zen 4+ has fast mask operations (starts with AVX-512).
    if (features.hasAvx512F) {
      hints |= CpuHints.kVecMaskedStore;
    }
  }

  // Intel Specific CPU Hints
  // ------------------------

  if (cpuInfo.isVendor('INTEL')) {
    if (features.hasAvx2) {
      final familyId = cpuInfo.familyId;
      final modelId = cpuInfo.modelId;

      // NOTE: We only want to hint fast gathers in cases the CPU is immune to
      // DOWNFALL. The reason is that the DOWNFALL mitigation delivered via a
      // micro-code update makes gathers almost useless in a way that scalar
      // loads can beat it significantly (in Blend2D case scalar loads can
      // offer up to 50% more performance). This table basically picks CPUs
      // that are known to not be affected by DOWNFALL.
      if (familyId == 0x06) {
        switch (modelId) {
          case 0x8F: // Sapphire Rapids.
          case 0x96: // Elkhart Lake.
          case 0x97: // Alder Lake / Catlow.
          case 0x9A: // Alder Lake / Arizona Beach.
          case 0x9C: // Jasper Lake.
          case 0xAA: // Meteor Lake.
          case 0xAC: // Meteor Lake.
          case 0xAD: // Granite Rapids.
          case 0xAE: // Granite Rapids.
          case 0xAF: // Sierra Forest.
          case 0xBA: // Raptor Lake.
          case 0xB5: // Arrow Lake.
          case 0xB6: // Grand Ridge.
          case 0xB7: // Raptor Lake / Catlow.
          case 0xBD: // Lunar Lake.
          case 0xBE: // Alder Lake (N).
          case 0xBF: // Raptor Lake.
          case 0xC5: // Arrow Lake.
          case 0xC6: // Arrow Lake.
          case 0xCF: // Emerald Rapids.
          case 0xDD: // Clearwater Forest.
            hints |= CpuHints.kVecFastGather;
          default:
            break;
        }
      }
    }

    // TODO: It seems masked stores are very expensive on consumer INTEL CPUs.
    // hints |= CpuHints::kVecMaskedStore;
  }

  return hints;
}

// CpuInfo - Detect - X86 - Host
// =============================

/// `cpuid` stub (EAX = leaf, ECX = sub-leaf; writes EAX, EBX, ECX and EDX
/// to the output pointer) for the host calling convention: Windows x64
/// (RCX = output, EDX = leaf, R8D = sub-leaf), SysV x86-64 (RDI = output,
/// ESI = leaf, EDX = sub-leaf) or 32-bit cdecl (all arguments on the stack).
Uint8List _cpuidStub(Abi abi) {
  switch (abi) {
    case Abi.windowsX64:
      return Uint8List.fromList(const [
        0x53, //                  push rbx
        0x49, 0x89, 0xCA, //      mov r10, rcx
        0x89, 0xD0, //            mov eax, edx
        0x44, 0x89, 0xC1, //      mov ecx, r8d
        0x0F, 0xA2, //            cpuid
        0x41, 0x89, 0x02, //      mov [r10], eax
        0x41, 0x89, 0x5A, 0x04, // mov [r10+4], ebx
        0x41, 0x89, 0x4A, 0x08, // mov [r10+8], ecx
        0x41, 0x89, 0x52, 0x0C, // mov [r10+12], edx
        0x5B, //                  pop rbx
        0xC3, //                  ret
      ]);
    case Abi.windowsIA32:
    case Abi.linuxIA32:
      return Uint8List.fromList(const [
        0x53, //                  push ebx
        0x57, //                  push edi
        0x8B, 0x7C, 0x24, 0x0C, // mov edi, [esp+12]
        0x8B, 0x44, 0x24, 0x10, // mov eax, [esp+16]
        0x8B, 0x4C, 0x24, 0x14, // mov ecx, [esp+20]
        0x0F, 0xA2, //            cpuid
        0x89, 0x07, //            mov [edi], eax
        0x89, 0x5F, 0x04, //      mov [edi+4], ebx
        0x89, 0x4F, 0x08, //      mov [edi+8], ecx
        0x89, 0x57, 0x0C, //      mov [edi+12], edx
        0x5F, //                  pop edi
        0x5B, //                  pop ebx
        0xC3, //                  ret
      ]);
    default:
      return Uint8List.fromList(const [
        0x53, //                  push rbx
        0x49, 0x89, 0xFA, //      mov r10, rdi
        0x89, 0xF0, //            mov eax, esi
        0x89, 0xD1, //            mov ecx, edx
        0x0F, 0xA2, //            cpuid
        0x41, 0x89, 0x02, //      mov [r10], eax
        0x41, 0x89, 0x5A, 0x04, // mov [r10+4], ebx
        0x41, 0x89, 0x4A, 0x08, // mov [r10+8], ecx
        0x41, 0x89, 0x52, 0x0C, // mov [r10+12], edx
        0x5B, //                  pop rbx
        0xC3, //                  ret
      ]);
  }
}

/// `xgetbv` stub (ECX = the argument; writes EAX and EDX to the output
/// pointer, the first argument).
Uint8List _xgetbvStub(Abi abi) {
  switch (abi) {
    case Abi.windowsX64:
      return Uint8List.fromList(const [
        0x49, 0x89, 0xCA, //      mov r10, rcx
        0x89, 0xD1, //            mov ecx, edx
        0x0F, 0x01, 0xD0, //      xgetbv
        0x41, 0x89, 0x02, //      mov [r10], eax
        0x41, 0x89, 0x52, 0x04, // mov [r10+4], edx
        0xC3, //                  ret
      ]);
    case Abi.windowsIA32:
    case Abi.linuxIA32:
      return Uint8List.fromList(const [
        0x57, //                  push edi
        0x8B, 0x7C, 0x24, 0x08, // mov edi, [esp+8]
        0x8B, 0x4C, 0x24, 0x0C, // mov ecx, [esp+12]
        0x0F, 0x01, 0xD0, //      xgetbv
        0x89, 0x07, //            mov [edi], eax
        0x89, 0x57, 0x04, //      mov [edi+4], edx
        0x5F, //                  pop edi
        0xC3, //                  ret
      ]);
    default:
      return Uint8List.fromList(const [
        0x89, 0xF1, //            mov ecx, esi
        0x0F, 0x01, 0xD0, //      xgetbv
        0x89, 0x07, //            mov [rdi], eax
        0x89, 0x57, 0x04, //      mov [rdi+4], edx
        0xC3, //                  ret
      ]);
  }
}

/// The machine code of the `cpuid` and `xgetbv` stubs of [abi] (exposed for
/// tests that compare it with the assembler's encoding).
(Uint8List, Uint8List) x86CpuidStubs(Abi abi) =>
    (_cpuidStub(abi), _xgetbvStub(abi));

/// Runs `detect_x86_cpu()` on the host with the `cpuid` / `xgetbv` stubs.
void _detectHostX86Cpu(CpuInfo cpu) {
  final abi = Abi.current();
  final cpuidCode = _cpuidStub(abi);
  final xgetbvCode = _xgetbvStub(abi);
  const xgetbvOffset = 64;

  final code = Uint8List(xgetbvOffset + xgetbvCode.length)
    ..setAll(0, cpuidCode)
    ..setAll(xgetbvOffset, xgetbvCode);

  // Allocate RW memory, copy the code and make it executable (W^X).
  final info = VirtMem.info();
  final alignedSize = info.alignToPage(code.length);
  final (allocErr, mem) = VirtMem.alloc(alignedSize, MemoryFlags.kAccessRW);
  if (allocErr != AsmJitError.ok) {
    // The port cannot execute `cpuid` (upstream always can).
    return;
  }

  final out = NativeHeap.allocZeroed(16).cast<Uint32>();
  try {
    mem.cast<Uint8>().asTypedList(code.length).setAll(0, code);
    if (VirtMem.protect(mem, alignedSize, MemoryFlags.kAccessRX) !=
        AsmJitError.ok) {
      return;
    }
    VirtMem.flushInstructionCache(mem, alignedSize);

    final cpuidFn = mem
        .cast<NativeFunction<Void Function(Pointer<Uint32>, Int32, Int32)>>()
        .asFunction<void Function(Pointer<Uint32>, int, int)>();
    final xgetbvFn = (mem.cast<Uint8>() + xgetbvOffset)
        .cast<NativeFunction<Void Function(Pointer<Uint32>, Int32)>>()
        .asFunction<void Function(Pointer<Uint32>, int)>();

    detectX86Cpu(cpu, (eax, ecx) {
      cpuidFn(out, eax.toSigned(32), ecx.toSigned(32));
      return [out[0], out[1], out[2], out[3]];
    }, (ecx) {
      xgetbvFn(out, ecx);
      return [out[0], out[1]];
    }, isApple: Platform.isMacOS || Platform.isIOS);
  } finally {
    NativeHeap.release(out.cast<Uint8>());
    VirtMem.release(mem, alignedSize);
  }
}

// =============================================================================
// CpuInfo - Detect - ARM
// =============================================================================

// CpuInfo - Detect - ARM - Baseline Features of ARM Architectures
// ===============================================================

/// `populate_base_aarch64_features()`.
void _populateBaseAarch64Features(CpuFeaturesArm features) {
  // AArch64 is based on ARMv8.0 and later.
  features.add(ArmFeature.kARMv6);
  features.add(ArmFeature.kARMv7);
  features.add(ArmFeature.kARMv8a);

  // AArch64 comes with these features by default.
  features.add(ArmFeature.kASIMD);
  features.add(ArmFeature.kFP);
  features.add(ArmFeature.kIDIVA);
}

/// `populate_base_arm_features()` (`populate_base_aarch32_features()` adds
/// no baseline flags at the moment).
void _populateBaseArmFeatures(CpuInfo cpu, {required bool aarch32}) {
  if (!aarch32) _populateBaseAarch64Features(cpu.features.arm);
}

// CpuInfo - Detect - ARM - Mandatory Features of ARM Architectures
// ================================================================

/// Populates mandatory ARMv8.[v]A features (`populate_armv8a_features()`).
void populateArmv8aFeatures(CpuFeaturesArm features, int v) {
  // ARMv8.9 and later.
  if (v >= 9) {
    features.addAll(const [
      ArmFeature.kCLRBHB,
      ArmFeature.kCSSC,
      ArmFeature.kPRFMSLC,
      ArmFeature.kSPECRES2,
      ArmFeature.kRAS2,
    ]);
  }
  // ARMv8.8
  if (v >= 8) {
    features.addAll(const [ArmFeature.kHBC, ArmFeature.kMOPS, ArmFeature.kNMI]);
  }
  // ARMv8.7
  if (v >= 7) {
    features.addAll(const [
      ArmFeature.kHCX,
      ArmFeature.kPAN3,
      ArmFeature.kWFXT,
      ArmFeature.kXS,
    ]);
  }
  // ARMv8.6
  if (v >= 6) {
    features.addAll(const [
      ArmFeature.kAMU1_1,
      ArmFeature.kBF16,
      ArmFeature.kECV,
      ArmFeature.kFGT,
      ArmFeature.kI8MM,
    ]);
  }
  // ARMv8.5
  if (v >= 5) {
    features.addAll(const [
      ArmFeature.kBTI,
      ArmFeature.kCSV2,
      ArmFeature.kDPB2,
      ArmFeature.kFLAGM2,
      ArmFeature.kFRINTTS,
      ArmFeature.kSB,
      ArmFeature.kSPECRES,
      ArmFeature.kSSBS,
    ]);
  }
  // ARMv8.4
  if (v >= 4) {
    features.addAll(const [
      ArmFeature.kAMU1,
      ArmFeature.kDIT,
      ArmFeature.kDOTPROD,
      ArmFeature.kFLAGM,
      ArmFeature.kLRCPC2,
      ArmFeature.kLSE2,
      ArmFeature.kMPAM,
      ArmFeature.kNV,
      ArmFeature.kSEL2,
      ArmFeature.kTLBIOS,
      ArmFeature.kTLBIRANGE,
      ArmFeature.kTRF,
    ]);
  }
  // ARMv8.3
  if (v >= 3) {
    features.addAll(const [
      ArmFeature.kCCIDX,
      ArmFeature.kFCMA,
      ArmFeature.kJSCVT,
      ArmFeature.kLRCPC,
      ArmFeature.kPAUTH,
    ]);
  }
  // ARMv8.2
  if (v >= 2) {
    features.addAll(const [
      ArmFeature.kDPB,
      ArmFeature.kPAN2,
      ArmFeature.kRAS,
      ArmFeature.kUAO,
    ]);
  }
  // ARMv8.1
  if (v >= 1) {
    features.addAll(const [
      ArmFeature.kCRC32,
      ArmFeature.kLOR,
      ArmFeature.kLSE,
      ArmFeature.kPAN,
      ArmFeature.kRDM,
      ArmFeature.kVHE,
    ]);
  }
  // ARMv8.0
  features.addAll(const [
    ArmFeature.kASIMD,
    ArmFeature.kFP,
    ArmFeature.kIDIVA,
    ArmFeature.kVFP_D32,
  ]);
}

/// Populates mandatory ARMv9.[v] features (`populate_armv9a_features()`).
void populateArmv9aFeatures(CpuFeaturesArm features, int v) {
  populateArmv8aFeatures(features, v <= 4 ? 5 + v : 9);

  // ARMv9.0 - based on ARMv8.5 (and every later version).
  features.addAll(const [ArmFeature.kRME, ArmFeature.kSVE, ArmFeature.kSVE2]);
}

// CpuInfo - Detect - ARM - CPU Vendor Features
// ============================================

/// CPU features detection based on Apple family ID (`AppleFamilyId`).
abstract final class AppleFamilyId {
  /// Apple A6/A6X (ARMv7s).
  static const int kSWIFT = 0x1E2D6381;

  /// Apple A7 (ARMv8.0-A).
  static const int kCYCLONE = 0x37A09642;

  /// Apple A8 (ARMv8.0-A).
  static const int kTYPHOON = 0x2C91A47E;

  /// Apple A9 (ARMv8.0-A).
  static const int kTWISTER = 0x92FB37C8;

  /// Apple A10 (ARMv8.1-A).
  static const int kHURRICANE = 0x67CEEE93;

  /// Apple A11 (ARMv8.2-A).
  static const int kMONSOON_MISTRAL = 0xE81E7EF6;

  /// Apple A12 (ARMv8.3-A).
  static const int kVORTEX_TEMPEST = 0x07D34B9F;

  /// Apple A13 (ARMv8.4-A).
  static const int kLIGHTNING_THUNDER = 0x462504D2;

  /// Apple A14/M1 (ARMv8.5-A).
  static const int kFIRESTORM_ICESTORM = 0x1B588BB3;

  /// Apple A15/M2 (ARMv8.6-A).
  static const int kAVALANCHE_BLIZZARD = 0xDA33D83D;

  /// Apple A16 (ARMv8.6-A).
  static const int kEVEREST_SAWTOOTH = 0x8765EDEA;

  /// Apple M3 (ARMv8.6-A).
  static const int kIBIZA = 0xFA33415E;

  /// Apple M3 Max (ARMv8.6-A).
  static const int kPALMA = 0x72015832;

  /// Apple M3 Pro (ARMv8.6-A).
  static const int kLOBOS = 0x5F4DEA93;

  /// Apple A17 Pro (ARMv8.7-A).
  static const int kCOLL = 0x2876F5B5;

  /// Apple M4 (ARMv8.7-A).
  static const int kDONAN = 0x6F5129AC;

  /// Apple M4 Max (ARMv8.7-A).
  static const int kBRAVA = 0x17D5B93A;

  /// Apple A18.
  static const int kTUPAI = 0x204526D0;

  /// Apple A18 Pro.
  static const int kTAHITI = 0x75D4ACB9;
}

/// `detect_aarch64_features_via_apple_family_id()`.
bool detectAarch64FeaturesViaAppleFamilyId(CpuInfo cpu) {
  final features = cpu.features.arm;

  switch (cpu.familyId) {
    // Apple A7-A9 (ARMv8.0-A).
    case AppleFamilyId.kCYCLONE:
    case AppleFamilyId.kTYPHOON:
    case AppleFamilyId.kTWISTER:
      populateArmv8aFeatures(features, 0);
      features.addAll(const [
        ArmFeature.kPMU,
        ArmFeature.kAES, ArmFeature.kPMULL, ArmFeature.kSHA1, //
        ArmFeature.kSHA256,
      ]);
      return true;

    // Apple A10 (ARMv8.0-A).
    case AppleFamilyId.kHURRICANE:
      populateArmv8aFeatures(features, 0);
      features.addAll(const [
        ArmFeature.kLOR, ArmFeature.kPAN, ArmFeature.kPMU, ArmFeature.kVHE, //
        ArmFeature.kAES, ArmFeature.kCRC32, ArmFeature.kPMULL,
        ArmFeature.kSHA1, ArmFeature.kSHA256, ArmFeature.kRDM,
      ]);
      return true;

    // Apple A11 (ARMv8.2-A).
    case AppleFamilyId.kMONSOON_MISTRAL:
      populateArmv8aFeatures(features, 2);
      features.addAll(const [
        ArmFeature.kPMU,
        ArmFeature.kAES, ArmFeature.kPMULL, ArmFeature.kSHA1, //
        ArmFeature.kSHA256,
        ArmFeature.kFP16, ArmFeature.kFP16CONV,
      ]);
      return true;

    // Apple A12 (ARMv8.3-A).
    case AppleFamilyId.kVORTEX_TEMPEST:
      populateArmv8aFeatures(features, 3);
      features.addAll(const [
        ArmFeature.kPMU,
        ArmFeature.kAES, ArmFeature.kPMULL, ArmFeature.kSHA1, //
        ArmFeature.kSHA256,
        ArmFeature.kFP16, ArmFeature.kFP16CONV,
      ]);
      return true;

    // Apple A13 (ARMv8.4-A).
    case AppleFamilyId.kLIGHTNING_THUNDER:
      populateArmv8aFeatures(features, 4);
      features.addAll(const [
        ArmFeature.kPMU,
        ArmFeature.kFP16, ArmFeature.kFP16CONV, ArmFeature.kFHM, //
        ArmFeature.kAES, ArmFeature.kPMULL, ArmFeature.kSHA1,
        ArmFeature.kSHA256, ArmFeature.kSHA3, ArmFeature.kSHA512,
      ]);
      return true;

    // Apple A14/M1 (ARMv8.5-A).
    case AppleFamilyId.kFIRESTORM_ICESTORM:
      populateArmv8aFeatures(features, 4);
      features.addAll(const [
        ArmFeature.kCSV2, ArmFeature.kCSV3, ArmFeature.kDPB2, //
        ArmFeature.kECV, ArmFeature.kFLAGM2, ArmFeature.kPMU, ArmFeature.kSB,
        ArmFeature.kSSBS,
        ArmFeature.kFP16, ArmFeature.kFP16CONV, ArmFeature.kFHM, //
        ArmFeature.kFRINTTS,
        ArmFeature.kAES, ArmFeature.kPMULL, ArmFeature.kSHA1, //
        ArmFeature.kSHA256, ArmFeature.kSHA3, ArmFeature.kSHA512,
      ]);
      return true;

    // Apple A15/M2.
    case AppleFamilyId.kAVALANCHE_BLIZZARD:
      populateArmv8aFeatures(features, 6);
      features.addAll(const [
        ArmFeature.kPMU,
        ArmFeature.kFP16, ArmFeature.kFP16CONV, ArmFeature.kFHM, //
        ArmFeature.kAES, ArmFeature.kPMULL, ArmFeature.kSHA1,
        ArmFeature.kSHA256, ArmFeature.kSHA3, ArmFeature.kSHA512,
      ]);
      return true;

    // Apple A16/M3.
    case AppleFamilyId.kEVEREST_SAWTOOTH:
    case AppleFamilyId.kIBIZA:
    case AppleFamilyId.kPALMA:
    case AppleFamilyId.kLOBOS:
      populateArmv8aFeatures(features, 6);
      features.addAll(const [
        ArmFeature.kHCX, ArmFeature.kPMU, //
        ArmFeature.kFP16, ArmFeature.kFP16CONV, ArmFeature.kFHM,
        ArmFeature.kAES, ArmFeature.kPMULL, ArmFeature.kSHA1,
        ArmFeature.kSHA256, ArmFeature.kSHA3, ArmFeature.kSHA512,
      ]);
      return true;

    // Apple A17/M4.
    case AppleFamilyId.kCOLL:
    case AppleFamilyId.kDONAN:
    case AppleFamilyId.kBRAVA:
      populateArmv8aFeatures(features, 7);
      features.addAll(const [
        ArmFeature.kPMU,
        ArmFeature.kFP16, ArmFeature.kFP16CONV, ArmFeature.kFHM, //
        ArmFeature.kAES, ArmFeature.kSHA1, ArmFeature.kSHA3,
        ArmFeature.kSHA256, ArmFeature.kSHA512,
        ArmFeature.kSME, ArmFeature.kSME2, ArmFeature.kSME_F64F64, //
        ArmFeature.kSME_I16I64,
      ]);
      return true;

    default:
      return false;
  }
}

// CpuInfo - Detect - ARM - Compile Flags Features
// ===============================================

/// `detect_arm_features_via_compiler_flags()`.
///
/// The port has no compile-time flags: it reports what upstream reports
/// when compiled without `-march` (AArch32: nothing, AArch64:
/// `populate_armv8a_features(0)`).
void _detectArmFeaturesViaCompilerFlags(CpuInfo cpu, {required bool aarch32}) {
  if (!aarch32) populateArmv8aFeatures(cpu.features.arm, 0);
}

// CpuInfo - Detect - ARM - Post Processing ARM Features
// =====================================================

/// Postprocesses AArch64 features (`post_process_aarch64_features()`).
///
/// The only reason to use this function is to deduce some flags from others.
void _postProcessAarch64Features(CpuFeaturesArm features) {
  if (features.hasFp16) {
    features.add(ArmFeature.kFP16CONV);
  }

  if (features.hasMte3) {
    features.add(ArmFeature.kMTE2);
  }

  if (features.hasMte2) {
    features.add(ArmFeature.kMTE);
  }

  if (features.hasSsbs2) {
    features.add(ArmFeature.kSSBS);
  }
}

/// `post_process_arm_cpu_info()` (`post_process_aarch32_features()` does
/// nothing).
void _postProcessArmCpuInfo(CpuInfo cpu, {required bool aarch32}) {
  if (!aarch32) _postProcessAarch64Features(cpu.features.arm);
}

// CpuInfo - Detect - ARM - Detect by Windows API
// ==============================================

/// `detect_arm_cpu()` of Windows: the detection is based on
/// `IsProcessorFeaturePresent()` API call ([isProcessorFeaturePresent]).
void detectArmCpuWindows(
    CpuInfo cpu, bool Function(int pfpFeatureId) isProcessorFeaturePresent,
    {required bool aarch32}) {
  cpu.wasDetected = true;
  _populateBaseArmFeatures(cpu, aarch32: aarch32);

  final features = cpu.features.arm;

  // Win32 for ARM requires ARMv7 with DSP extensions, VFPv3 (FP), and uses
  // THUMBv2 by default.
  if (aarch32) {
    features.add(ArmFeature.kTHUMB);
    features.add(ArmFeature.kTHUMBv2);
    features.add(ArmFeature.kARMv6);
    features.add(ArmFeature.kARMv7);
    features.add(ArmFeature.kEDSP);
  }

  // Windows for ARM requires FP and ASIMD.
  features.add(ArmFeature.kFP);
  features.add(ArmFeature.kASIMD);

  // Detect additional CPU features by calling `IsProcessorFeaturePresent()`.
  final mapping = <(int, int)>[
    if (aarch32) ...const [
      (ArmFeature.kVFP_D32, 18), // PF_ARM_VFP_32_REGISTERS_AVAILABLE
      (ArmFeature.kIDIVT, 24), // PF_ARM_DIVIDE_INSTRUCTION_AVAILABLE
      (ArmFeature.kFMAC, 27), // PF_ARM_FMAC_INSTRUCTIONS_AVAILABLE
      (ArmFeature.kARMv8a, 29), // PF_ARM_V8_INSTRUCTIONS_AVAILABLE
    ],
    (ArmFeature.kAES, 30), // PF_ARM_V8_CRYPTO_INSTRUCTIONS_AVAILABLE
    (ArmFeature.kCRC32, 31), // PF_ARM_V8_CRC32_INSTRUCTIONS_AVAILABLE
    (ArmFeature.kLSE, 34), // PF_ARM_V81_ATOMIC_INSTRUCTIONS_AVAILABLE
    (ArmFeature.kDOTPROD, 43), // PF_ARM_V82_DP_INSTRUCTIONS_AVAILABLE
    (ArmFeature.kJSCVT, 44), // PF_ARM_V83_JSCVT_INSTRUCTIONS_AVAILABLE
    (ArmFeature.kLRCPC, 45), // PF_ARM_V83_LRCPC_INSTRUCTIONS_AVAILABLE
  ];
  // `detect_pfp_features()`.
  for (final (featureId, pfpFeatureId) in mapping) {
    if (isProcessorFeaturePresent(pfpFeatureId)) {
      cpu.addFeature(featureId);
    }
  }

  // Windows can only report ARMv8A at the moment.
  if (features.hasArmv8a) {
    populateArmv8aFeatures(cpu.features.arm, 0);
  }

  // Windows provides several instructions under a single flag:
  if (features.hasAes) {
    features.addAll(
        const [ArmFeature.kPMULL, ArmFeature.kSHA1, ArmFeature.kSHA256]);
  }

  _postProcessArmCpuInfo(cpu, aarch32: aarch32);
}

// CpuInfo - Detect - ARM - Detect by Reading HWCAPS
// =================================================

const int _na = 0xFF;

/// `hw_cap1_mapping_table` of AArch32.
///
/// Reference:
///   - https://github.com/torvalds/linux/blob/master/arch/arm/include/uapi/asm/hwcap.h
const List<int> _hwCap1MappingTableA32 = [
  _na, //                   [ 0]
  _na, //                   [ 1]
  _na, //                   [ 2]
  _na, //                   [ 3]
  _na, //                   [ 4]
  _na, //                   [ 5]
  _na, //                   [ 6]
  ArmFeature.kEDSP, //      [ 7] HWCAP_EDSP
  _na, //                   [ 8]
  _na, //                   [ 9]
  _na, //                   [10]
  _na, //                   [11]
  ArmFeature.kASIMD, //     [12] HWCAP_NEON
  ArmFeature.kFP, //        [13] HWCAP_VFPv3
  _na, //                   [14]
  _na, //                   [15]
  ArmFeature.kFMAC, //      [16] HWCAP_VFPv4
  ArmFeature.kIDIVA, //     [17] HWCAP_IDIVA
  ArmFeature.kIDIVT, //     [18] HWCAP_IDIVT
  ArmFeature.kVFP_D32, //   [19] HWCAP_VFPD32
  _na, //                   [20]
  _na, //                   [21]
  ArmFeature.kFP16CONV, //  [22] HWCAP_FPHP
  ArmFeature.kFP16, //      [23] HWCAP_ASIMDHP
  ArmFeature.kDOTPROD, //   [24] HWCAP_ASIMDDP
  ArmFeature.kFHM, //       [25] HWCAP_ASIMDFHM
  ArmFeature.kBF16, //      [26] HWCAP_ASIMDBF16
  ArmFeature.kI8MM, //      [27] HWCAP_I8MM
  _na, //                   [28]
  _na, //                   [29]
  _na, //                   [30]
  _na, //                   [31]
];

/// `hw_cap2_mapping_table` of AArch32.
const List<int> _hwCap2MappingTableA32 = [
  ArmFeature.kAES, //       [ 0] HWCAP2_AES
  ArmFeature.kPMULL, //     [ 1] HWCAP2_PMULL
  ArmFeature.kSHA1, //      [ 2] HWCAP2_SHA1
  ArmFeature.kSHA256, //    [ 3] HWCAP2_SHA2
  ArmFeature.kCRC32, //     [ 4] HWCAP2_CRC32
  ArmFeature.kSB, //        [ 5] HWCAP2_SB
  ArmFeature.kSSBS, //      [ 6] HWCAP2_SSBS
  _na, _na, _na, _na, _na, _na, _na, _na, _na, //  [ 7..15]
  _na, _na, _na, _na, _na, _na, _na, _na, //       [16..23]
  _na, _na, _na, _na, _na, _na, _na, _na, //       [24..31]
];

/// `hw_cap1_mapping_table` of AArch64.
///
/// Reference:
///   - https://docs.kernel.org/arch/arm64/elf_hwcaps.html
///   - https://github.com/torvalds/linux/blob/master/arch/arm64/include/uapi/asm/hwcap.h
const List<int> _hwCap1MappingTableA64 = [
  ArmFeature.kFP, //            [ 0] HWCAP_FP
  ArmFeature.kASIMD, //         [ 1] HWCAP_ASIMD
  _na, //                       [ 2] HWCAP_EVTSTRM
  ArmFeature.kAES, //           [ 3] HWCAP_AES
  ArmFeature.kPMULL, //         [ 4] HWCAP_PMULL
  ArmFeature.kSHA1, //          [ 5] HWCAP_SHA1
  ArmFeature.kSHA256, //        [ 6] HWCAP_SHA2
  ArmFeature.kCRC32, //         [ 7] HWCAP_CRC32
  ArmFeature.kLSE, //           [ 8] HWCAP_ATOMICS
  ArmFeature.kFP16CONV, //      [ 9] HWCAP_FPHP
  ArmFeature.kFP16, //          [10] HWCAP_ASIMDHP
  ArmFeature.kCPUID, //         [11] HWCAP_CPUID
  ArmFeature.kRDM, //           [12] HWCAP_ASIMDRDM
  ArmFeature.kJSCVT, //         [13] HWCAP_JSCVT
  ArmFeature.kFCMA, //          [14] HWCAP_FCMA
  ArmFeature.kLRCPC, //         [15] HWCAP_LRCPC
  ArmFeature.kDPB, //           [16] HWCAP_DCPOP
  ArmFeature.kSHA3, //          [17] HWCAP_SHA3
  ArmFeature.kSM3, //           [18] HWCAP_SM3
  ArmFeature.kSM4, //           [19] HWCAP_SM4
  ArmFeature.kDOTPROD, //       [20] HWCAP_ASIMDDP
  ArmFeature.kSHA512, //        [21] HWCAP_SHA512
  ArmFeature.kSVE, //           [22] HWCAP_SVE
  ArmFeature.kFHM, //           [23] HWCAP_ASIMDFHM
  ArmFeature.kDIT, //           [24] HWCAP_DIT
  ArmFeature.kLSE2, //          [25] HWCAP_USCAT
  ArmFeature.kLRCPC2, //        [26] HWCAP_ILRCPC
  ArmFeature.kFLAGM, //         [27] HWCAP_FLAGM
  ArmFeature.kSSBS, //          [28] HWCAP_SSBS
  ArmFeature.kSB, //            [29] HWCAP_SB
  _na, //                       [30] HWCAP_PACA
  _na, //                       [31] HWCAP_PACG
  ArmFeature.kGCS, //           [32] HWCAP_GCS
  ArmFeature.kCMPBR, //         [33] HWCAP_CMPBR
  ArmFeature.kFPRCVT, //        [34] HWCAP_FPRCVT
  ArmFeature.kF8F32MM, //       [35] HWCAP_F8MM8
  ArmFeature.kF8F16MM, //       [36] HWCAP_F8MM4
  ArmFeature.kSVE_F16MM, //     [37] HWCAP_SVE_F16MM
  ArmFeature.kSVE_ELTPERM, //   [38] HWCAP_SVE_ELTPERM
  ArmFeature.kSVE_AES2, //      [39] HWCAP_SVE_AES2
  ArmFeature.kSVE_BFSCALE, //   [40] HWCAP_SVE_BFSCALE
  ArmFeature.kSVE2_2, //        [41] HWCAP_SVE2P2
  ArmFeature.kSME2_2, //        [42] HWCAP_SME2P2
  ArmFeature.kSSVE_BITPERM, //  [43] HWCAP_SME_SBITPERM
  ArmFeature.kSME_AES, //       [44] HWCAP_SME_AES
  ArmFeature.kSSVE_FEXPA, //    [45] HWCAP_SME_SFEXPA
  ArmFeature.kSME_TMOP, //      [46] HWCAP_SME_STMOP
  ArmFeature.kSME_MOP4, //      [47] HWCAP_SME_SMOP4
  _na, _na, _na, _na, _na, _na, _na, _na, //  [48..55]
  _na, _na, _na, _na, _na, _na, _na, _na, //  [56..63]
];

/// `hw_cap2_mapping_table` of AArch64.
const List<int> _hwCap2MappingTableA64 = [
  ArmFeature.kDPB2, //          [ 0] HWCAP2_DCPODP
  ArmFeature.kSVE2, //          [ 1] HWCAP2_SVE2
  ArmFeature.kSVE_AES, //       [ 2] HWCAP2_SVEAES
  ArmFeature.kSVE_PMULL128, //  [ 3] HWCAP2_SVEPMULL
  ArmFeature.kSVE_BITPERM, //   [ 4] HWCAP2_SVEBITPERM
  ArmFeature.kSVE_SHA3, //      [ 5] HWCAP2_SVESHA3
  ArmFeature.kSVE_SM4, //       [ 6] HWCAP2_SVESM4
  ArmFeature.kFLAGM2, //        [ 7] HWCAP2_FLAGM2
  ArmFeature.kFRINTTS, //       [ 8] HWCAP2_FRINT
  ArmFeature.kSVE_I8MM, //      [ 9] HWCAP2_SVEI8MM
  ArmFeature.kSVE_F32MM, //     [10] HWCAP2_SVEF32MM
  ArmFeature.kSVE_F64MM, //     [11] HWCAP2_SVEF64MM
  ArmFeature.kSVE_BF16, //      [12] HWCAP2_SVEBF16
  ArmFeature.kI8MM, //          [13] HWCAP2_I8MM
  ArmFeature.kBF16, //          [14] HWCAP2_BF16
  ArmFeature.kDGH, //           [15] HWCAP2_DGH
  ArmFeature.kRNG, //           [16] HWCAP2_RNG
  ArmFeature.kBTI, //           [17] HWCAP2_BTI
  ArmFeature.kMTE, //           [18] HWCAP2_MTE
  ArmFeature.kECV, //           [19] HWCAP2_ECV
  ArmFeature.kAFP, //           [20] HWCAP2_AFP
  ArmFeature.kRPRES, //         [21] HWCAP2_RPRES
  ArmFeature.kMTE3, //          [22] HWCAP2_MTE3
  ArmFeature.kSME, //           [23] HWCAP2_SME
  ArmFeature.kSME_I16I64, //    [24] HWCAP2_SME_I16I64
  ArmFeature.kSME_F64F64, //    [25] HWCAP2_SME_F64F64
  ArmFeature.kSME_I8I32, //     [26] HWCAP2_SME_I8I32
  ArmFeature.kSME_F16F32, //    [27] HWCAP2_SME_F16F32
  ArmFeature.kSME_B16F32, //    [28] HWCAP2_SME_B16F32
  ArmFeature.kSME_F32F32, //    [29] HWCAP2_SME_F32F32
  ArmFeature.kSME_FA64, //      [30] HWCAP2_SME_FA64
  ArmFeature.kWFXT, //          [31] HWCAP2_WFXT
  ArmFeature.kEBF16, //         [32] HWCAP2_EBF16
  ArmFeature.kSVE_EBF16, //     [33] HWCAP2_SVE_EBF16
  ArmFeature.kCSSC, //          [34] HWCAP2_CSSC
  ArmFeature.kRPRFM, //         [35] HWCAP2_RPRFM
  ArmFeature.kSVE2_1, //        [36] HWCAP2_SVE2P1
  ArmFeature.kSME2, //          [37] HWCAP2_SME2
  ArmFeature.kSME2_1, //        [38] HWCAP2_SME2P1
  ArmFeature.kSME_I16I32, //    [39] HWCAP2_SME_I16I32
  ArmFeature.kSME_BI32I32, //   [40] HWCAP2_SME_BI32I32
  ArmFeature.kSME_B16B16, //    [41] HWCAP2_SME_B16B16
  ArmFeature.kSME_F16F16, //    [42] HWCAP2_SME_F16F16
  ArmFeature.kMOPS, //          [43] HWCAP2_MOPS
  ArmFeature.kHBC, //           [44] HWCAP2_HBC
  ArmFeature.kSVE_B16B16, //    [45] HWCAP2_SVE_B16B16
  ArmFeature.kLRCPC3, //        [46] HWCAP2_LRCPC3
  ArmFeature.kLSE128, //        [47] HWCAP2_LSE128
  ArmFeature.kFPMR, //          [48] HWCAP2_FPMR
  ArmFeature.kLUT, //           [49] HWCAP2_LUT
  ArmFeature.kFAMINMAX, //      [50] HWCAP2_FAMINMAX
  ArmFeature.kFP8, //           [51] HWCAP2_F8CVT
  ArmFeature.kFP8FMA, //        [52] HWCAP2_F8FMA
  ArmFeature.kFP8DOT4, //       [53] HWCAP2_F8DP4
  ArmFeature.kFP8DOT2, //       [54] HWCAP2_F8DP2
  ArmFeature.kF8E4M3, //        [55] HWCAP2_F8E4M3
  ArmFeature.kF8E5M2, //        [56] HWCAP2_F8E5M2
  ArmFeature.kSME_LUTv2, //     [57] HWCAP2_SME_LUTV2
  ArmFeature.kSME_F8F16, //     [58] HWCAP2_SME_F8F16
  ArmFeature.kSME_F8F32, //     [59] HWCAP2_SME_F8F32
  ArmFeature.kSSVE_FP8FMA, //   [60] HWCAP2_SME_SF8FMA
  ArmFeature.kSSVE_FP8DOT4, //  [61] HWCAP2_SME_SF8DP4
  ArmFeature.kSSVE_FP8DOT2, //  [62] HWCAP2_SME_SF8DP2
  _na, //                       [63] HWCAP2_POE
];

/// `merge_hw_caps()`: adds the features of the bits set in [mask] (one per
/// [map] entry, the size of the mask in bits).
void _mergeHwCaps(CpuInfo cpu, int mask, List<int> map) {
  for (var bit = 0; bit < map.length; bit++) {
    if (((mask >>> bit) & 1) != 0) {
      cpu.features.add(map[bit]);
    }
  }
  cpu.features.remove(_na);
}

/// `detect_arm_cpu()` of Linux / FreeBSD (HWCAPS based detection):
/// [hwCap] and [hwCap2] are `getauxval(AT_HWCAP)` and
/// `getauxval(AT_HWCAP2)`.
void detectArmCpuViaHwCaps(CpuInfo cpu, int hwCap, int hwCap2,
    {required bool aarch32}) {
  cpu.wasDetected = true;
  _populateBaseArmFeatures(cpu, aarch32: aarch32);

  if (aarch32) {
    _mergeHwCaps(cpu, hwCap & 0xFFFFFFFF, _hwCap1MappingTableA32);
    _mergeHwCaps(cpu, hwCap2 & 0xFFFFFFFF, _hwCap2MappingTableA32);

    final features = cpu.features.arm;

    // ARMv7 provides FP|ASIMD.
    if (features.hasFp || features.hasAsimd) {
      features.add(ArmFeature.kARMv7);
    }

    // ARMv8 provives AES, CRC32, PMULL, SHA1, and SHA256.
    if (features.hasAes ||
        features.hasCrc32 ||
        features.hasPmull ||
        features.hasSha1 ||
        features.hasSha256) {
      features.add(ArmFeature.kARMv8a);
    }
  } else {
    _mergeHwCaps(cpu, hwCap, _hwCap1MappingTableA64);
    _mergeHwCaps(cpu, hwCap2, _hwCap2MappingTableA64);
    // `ASMJIT_ARM_DETECT_VIA_CPUID` is disabled upstream.
  }

  _postProcessArmCpuInfo(cpu, aarch32: aarch32);
}

// CpuInfo - Detect - ARM - Detect by Apple API (sysctlbyname)
// ===========================================================

/// Reads the sysctl [name] into a buffer of [size] bytes
/// (`invoke_sysctl_by_name()`): the buffer, or null when
/// `sysctlbyname()` fails.
typedef SysctlByName = Uint8List? Function(String name, int size);

/// `AppleFeatureType`.
enum _AppleFeatureType { hwOptional, hwOptionalArmFEAT }

/// `apple_detect_aarch64_feature_via_sysctl()`.
int _appleDetectAarch64FeatureViaSysctl(
    SysctlByName sysctl, _AppleFeatureType type, String featureName) {
  const hwOptionalPrefix = 'hw.optional.';
  const hwOptionalArmFeatPrefix = 'hw.optional.arm.FEAT_';

  final prefix = type == _AppleFeatureType.hwOptional
      ? hwOptionalPrefix
      : hwOptionalArmFeatPrefix;

  if (featureName.length < 128 - prefix.length) {
    // `long val`.
    final val = sysctl('$prefix$featureName', 8);
    if (val != null) {
      return ByteData.sublistView(val).getInt64(0, Endian.host);
    }
  }

  return 0;
}

/// `apple_detect_aarch64_features_via_sysctl()`.
void appleDetectAarch64FeaturesViaSysctl(CpuInfo cpu, SysctlByName sysctl) {
  const ft = _AppleFeatureType.hwOptional;
  const ftArm = _AppleFeatureType.hwOptionalArmFEAT;

  // Based on:
  //   - https://developer.apple.com/documentation/kernel/1387446-sysctlbyname/determining_instruction_set_characteristics
  const mappings = <(_AppleFeatureType, String, int)>[
    // Determine Advanced SIMD and Floating Point Capabilities:
    (ft, 'AdvSIMD_HPFPCvt', ArmFeature.kFP16CONV),
    (ft, 'neon_hpfp', ArmFeature.kFP16CONV),
    (ftArm, 'BF16', ArmFeature.kBF16),
    (ftArm, 'DotProd', ArmFeature.kDOTPROD),
    (ftArm, 'FCMA', ArmFeature.kFCMA),
    (ft, 'armv8_3_compnum', ArmFeature.kFCMA),
    (ftArm, 'FHM', ArmFeature.kFHM),
    (ft, 'armv8_2_fhm', ArmFeature.kFHM),
    (ftArm, 'FP16', ArmFeature.kFP16),
    (ft, 'neon_fp16', ArmFeature.kFP16),
    (ftArm, 'FRINTTS', ArmFeature.kFRINTTS),
    (ftArm, 'I8MM', ArmFeature.kI8MM),
    (ftArm, 'JSCVT', ArmFeature.kJSCVT),
    (ftArm, 'RDM', ArmFeature.kRDM),

    // Determine Integer Capabilities:
    (ft, 'armv8_crc32', ArmFeature.kCRC32),
    (ftArm, 'FlagM', ArmFeature.kFLAGM),
    (ftArm, 'FlagM2', ArmFeature.kFLAGM2),

    // Determine Atomic and Memory Ordering Instruction Capabilities:
    (ftArm, 'LRCPC', ArmFeature.kLRCPC),
    (ftArm, 'LRCPC2', ArmFeature.kLRCPC2),
    (ft, 'armv8_1_atomics', ArmFeature.kLSE),
    (ftArm, 'LSE', ArmFeature.kLSE),
    (ftArm, 'LSE2', ArmFeature.kLSE2),

    // Determine Encryption Capabilities:
    (ftArm, 'AES', ArmFeature.kAES),
    (ftArm, 'PMULL', ArmFeature.kPMULL),
    (ftArm, 'SHA1', ArmFeature.kSHA1),
    (ftArm, 'SHA256', ArmFeature.kSHA256),
    (ftArm, 'SHA512', ArmFeature.kSHA512),
    (ft, 'armv8_2_sha512', ArmFeature.kSHA512),
    (ftArm, 'SHA3', ArmFeature.kSHA3),
    (ft, 'armv8_2_sha3', ArmFeature.kSHA3),

    // Determine General Capabilities:
    (ftArm, 'BTI', ArmFeature.kBTI),
    (ftArm, 'DPB', ArmFeature.kDPB),
    (ftArm, 'DPB2', ArmFeature.kDPB2),
    (ftArm, 'ECV', ArmFeature.kECV),
    (ftArm, 'SB', ArmFeature.kSB),
    (ftArm, 'SSBS', ArmFeature.kSSBS),
  ];

  for (final (type, name, featureId) in mappings) {
    if (!cpu.features.arm.has(featureId) &&
        _appleDetectAarch64FeatureViaSysctl(sysctl, type, name) != 0) {
      cpu.features.arm.add(featureId);
    }
  }
}

/// Reads a native `uint32_t` from the sysctl [name] (or keeps [orElse]).
int _sysctlUint32(SysctlByName sysctl, String name, int orElse) {
  final v = sysctl(name, 4);
  return v == null ? orElse : ByteData.sublistView(v).getUint32(0, Endian.host);
}

/// `detect_arm_cpu()` of Apple platforms ([sysctl] is `sysctlbyname()`).
void detectArmCpuApple(CpuInfo cpu, SysctlByName sysctl,
    {required bool aarch32}) {
  cpu.wasDetected = true;
  _populateBaseArmFeatures(cpu, aarch32: aarch32);

  cpu.familyId = _sysctlUint32(sysctl, 'hw.cpufamily', cpu.familyId);
  cpu.cacheLineSize =
      _sysctlUint32(sysctl, 'hw.cachelinesize', cpu.cacheLineSize);
  cpu.maxLogicalProcessors = _sysctlUint32(
      sysctl, 'machdep.cpu.logical_per_package', cpu.maxLogicalProcessors);
  final brand = sysctl('machdep.cpu.brand_string', 64);
  if (brand != null) cpu.brand = _fixedString(brand);

  cpu.vendor = 'APPLE';

  final cpuFeaturesPopulated = detectAarch64FeaturesViaAppleFamilyId(cpu);
  if (!cpuFeaturesPopulated) {
    appleDetectAarch64FeaturesViaSysctl(cpu, sysctl);
  }
  _postProcessArmCpuInfo(cpu, aarch32: aarch32);
}

// CpuInfo - Detect - ARM - Host
// =============================

/// `sysctlbyname()` of the host C library.
Uint8List? hostSysctlByName(String name, int size) {
  final sysctlbyname = libc.lookupFunction<
      Int Function(
          Pointer<Uint8>, Pointer<Uint8>, Pointer<Size>, Pointer<Void>, Size),
      int Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Size>, Pointer<Void>,
          int)>('sysctlbyname');

  final nameBytes = name.codeUnits;
  final cName = NativeHeap.allocZeroed(nameBytes.length + 1);
  final buf = NativeHeap.allocZeroed(size);
  final len = NativeHeap.allocZeroed(sizeOf<Size>()).cast<Size>();
  try {
    cName.asTypedList(nameBytes.length).setAll(0, nameBytes);
    len.value = size;
    if (sysctlbyname(cName, buf, len, nullptr, 0) != 0) return null;
    return Uint8List.fromList(buf.asTypedList(size));
  } finally {
    NativeHeap.release(len.cast<Uint8>());
    NativeHeap.release(buf);
    NativeHeap.release(cName);
  }
}

/// `detect_arm_cpu()` of the host OS.
void _detectHostArmCpu(CpuInfo cpu) {
  final aarch32 = cpu.arch == Arch.arm;

  if (Platform.isWindows) {
    final isProcessorFeaturePresent =
        _kernel32.lookupFunction<Int32 Function(Uint32), int Function(int)>(
            'IsProcessorFeaturePresent');
    detectArmCpuWindows(cpu, (id) => isProcessorFeaturePresent(id) != 0,
        aarch32: aarch32);
  } else if (Platform.isLinux || Platform.isAndroid) {
    const atHwCap = 16;
    const atHwCap2 = 26;
    final getauxval = libc.lookupFunction<UnsignedLong Function(UnsignedLong),
        int Function(int)>('getauxval');
    detectArmCpuViaHwCaps(cpu, getauxval(atHwCap), getauxval(atHwCap2),
        aarch32: aarch32);
  } else if (Platform.isMacOS || Platform.isIOS) {
    detectArmCpuApple(cpu, hostSysctlByName, aarch32: aarch32);
  } else {
    // Detect by Fallback (Using Compiler Flags).
    _populateBaseArmFeatures(cpu, aarch32: aarch32);
    _detectArmFeaturesViaCompilerFlags(cpu, aarch32: aarch32);
    _postProcessArmCpuInfo(cpu, aarch32: aarch32);
  }
}

/// `recalculate_hints()` (ARM).
int _recalculateHintsArm(CpuInfo cpuInfo, CpuFeaturesArm features) {
  // Assume ARM CPUs have fast 32-bit SIMD integer multiplication.
  return CpuHints.kVecFastIntMul32;
}
