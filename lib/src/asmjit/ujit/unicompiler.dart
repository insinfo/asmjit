/// Universal Compiler
///
/// Ported from asmjit/ujit/unicompiler.h, unicompiler_x86.cpp and
/// unicompiler_a64.cpp.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../arm/a64.dart';
import '../arm/a64_compiler.dart';
import '../arm/a64_encoder.dart' show A64Encoder;
import '../arm/a64_inst_db.g.dart';
import '../core/arch.dart';
import '../core/code_holder.dart';
import '../core/compiler.dart';
import '../core/condcode.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/globals.dart' show Globals;
import '../core/labels.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/type.dart';
import '../runtime/cpuinfo.dart';
import '../x86/x86.dart';
import '../x86/x86_cond.dart';
import '../x86/x86_inst_db.g.dart';
import '../x86/x86_operands.dart';
import '../x86/x86_simd.dart';
import 'ujitbase.dart';
import 'unicompiler_a64_tables.dart';
import 'unicompiler_x86_tables.dart';
import 'unicondition.dart';
import 'uniop.dart';
import 'vecconsttable.dart';

part 'unicompiler_x86.dart';
part 'unicompiler_a64.dart';
part 'unicompiler_ops.dart';

// ============================================================================
// [Extension Enums]
// ============================================================================

/// General purpose extensions (`UniCompiler::GPExt`, X86).
enum GPExt {
  kADX,
  kBMI,
  kBMI2,
  kLZCNT,
  kMOVBE,
  kPOPCNT,
}

/// SSE extensions (`UniCompiler::SSEExt`, X86).
enum SSEExt {
  kSSE2,
  kSSE3,
  kSSSE3,
  kSSE4_1,
  kSSE4_2,
  kPCLMULQDQ,

  /// Distinguishes a baseline instruction from an intrinsic in the operation
  /// tables (upstream value 7).
  kIntrin,
}

/// AVX and AVX-512 extensions (`UniCompiler::AVXExt`, X86).
enum AVXExt {
  kAVX,
  kAVX2,
  kF16C,
  kFMA,
  kGFNI,
  kVAES,
  kVPCLMULQDQ,
  kAVX_IFMA,
  kAVX_NE_CONVERT,
  kAVX_VNNI,
  kAVX_VNNI_INT8,
  kAVX_VNNI_INT16,
  kAVX512,
  kAVX512_BF16,
  kAVX512_BITALG,
  kAVX512_FP16,
  kAVX512_IFMA,
  kAVX512_VBMI,
  kAVX512_VBMI2,
  kAVX512_VNNI,
  kAVX512_VPOPCNTDQ,

  /// Distinguishes a baseline instruction from an intrinsic in the operation
  /// tables (upstream value 63).
  kIntrin,
}

/// General purpose extensions (`UniCompiler::GPExt`, AArch64).
enum A64GPExt {
  kCSSC,
  kFLAGM,
  kFLAGM2,
  kLS64,
  kLS64_V,
  kLSE,
  kLSE128,
  kLSE2,
}

/// ASIMD extensions (`UniCompiler::ASIMDExt`, AArch64).
enum ASIMDExt {
  kASIMD,
  kBF16,
  kDOTPROD,
  kFCMA,
  kFHM,
  kFP16,
  kFP16CONV,
  kFP8,
  kFRINTTS,
  kI8MM,
  kJSCVT,
  kPMULL,
  kRDM,
  kSHA1,
  kSHA256,
  kSHA3,
  kSHA512,
  kSM3,
  kSM4,
}

/// `UniCompiler::StackId`.
enum StackId {
  kIndex,
  kCustom,
}

/// `UniCompiler::VecConstData`: a constant loaded into a virtual register.
class VecConstData {
  final VecConst constant;
  final int virtRegId;
  const VecConstData(this.constant, this.virtRegId);
}

// ============================================================================
// [UniCompilerBase]
// ============================================================================

/// The members of upstream's `UniCompiler` shared by the X86 and AArch64
/// parts ([UniCompilerX86], [UniCompilerA64]).
abstract class UniCompilerBase {
  /// `kMaxKRegConstCount`.
  static const int kMaxKRegConstCount = 4;

  /// AsmJit compiler.
  final BaseCompiler cc;

  /// The constant table (`_ct_ref`).
  late final VecConstTableRef _ctRef;

  /// General purpose extension mask (X86: [GPExt], AArch64: [A64GPExt]).
  int _gpExtMask = 0;

  /// SSE extension mask (X86).
  int _sseExtMask = 0;

  /// AVX extension mask (X86).
  int _avxExtMask = 0;

  /// ASIMD extension mask (AArch64).
  int _asimdExtMask = 0;

  ScalarOpBehavior _scalarOpBehavior = ScalarOpBehavior.zeroing;
  FMinFMaxOpBehavior _fMinFMaxOpBehavior = FMinFMaxOpBehavior.finiteValue;
  FMAddOpBehavior _fMAddOpBehavior = FMAddOpBehavior.noFMA;
  FloatToIntOutsideRangeBehavior _floatToIntBehavior =
      FloatToIntOutsideRangeBehavior.smallestValue;

  /// Target CPU features.
  CpuFeatures _features = CpuFeatures();

  /// Optimization flags ([CpuHints]).
  int _cpuHints = CpuHints.kNone;

  /// Number of available vector registers.
  int _vecRegCount = 0;

  VecWidth _vecWidth = VecWidth.k128;
  int _vecMultiplier = 0;
  RegType _vecRegType = RegType.none;
  TypeId _vecTypeId = TypeId.void_;

  /// Function initialization hook.
  BaseNode? _funcInitHook;

  /// Temporary stack used to transfer SIMD regs to GP (`_tmp_stack`).
  final List<BaseMem?> _tmpStack = List.filled(StackId.values.length, null);

  /// Offset to the first constant to the `commonTable` global.
  int _commonTableOffset = 0;

  /// Pointer to the `commonTable` constant pool.
  BaseReg? _commonTablePtr;

  final List<BaseReg?> _kReg = List.filled(kMaxKRegConstCount, null);
  final List<int> _kImm = List.filled(kMaxKRegConstCount, 0);

  final List<VecConstData> _vecConsts = [];

  UniCompilerBase(this.cc);

  // ============================================================================
  // [CPU Architecture, Features and Optimization Options]
  // ============================================================================

  bool get is32Bit => cc.environment.is32Bit;
  bool get is64Bit => cc.environment.is64Bit;
  int get registerSize => is64Bit ? 8 : 4;
  Arch get arch => cc.environment.arch;
  bool get isX86 => arch == Arch.x86;
  bool get isX64 => arch == Arch.x64;
  bool get isX86Family => isX86 || isX64;
  bool get isArm32 => arch == Arch.arm;
  bool get isArm64 => arch == Arch.aarch64;
  bool get isArmFamily => isArm32 || isArm64;

  /// The CPU features given to the compiler.
  CpuFeatures get features => _features;

  // X86 extensions.
  bool hasGpExt(GPExt ext) => (_gpExtMask & (1 << ext.index)) != 0;
  bool hasSseExt(SSEExt ext) => (_sseExtMask & (1 << ext.index)) != 0;
  bool hasAvxExt(AVXExt ext) => (_avxExtMask & (1 << ext.index)) != 0;

  bool get hasAdx => hasGpExt(GPExt.kADX);
  bool get hasBmi => hasGpExt(GPExt.kBMI);
  bool get hasBmi2 => hasGpExt(GPExt.kBMI2);
  bool get hasLzcnt => hasGpExt(GPExt.kLZCNT);
  bool get hasMovbe => hasGpExt(GPExt.kMOVBE);
  bool get hasPopcnt => hasGpExt(GPExt.kPOPCNT);

  bool get hasSse2 => hasSseExt(SSEExt.kSSE2);
  bool get hasSse3 => hasSseExt(SSEExt.kSSE3);
  bool get hasSsse3 => hasSseExt(SSEExt.kSSSE3);
  bool get hasSse41 => hasSseExt(SSEExt.kSSE4_1);
  bool get hasSse42 => hasSseExt(SSEExt.kSSE4_2);
  bool get hasPclmulqdq => hasSseExt(SSEExt.kPCLMULQDQ);

  bool get hasAvx => hasAvxExt(AVXExt.kAVX);
  bool get hasAvx2 => hasAvxExt(AVXExt.kAVX2);
  bool get hasF16c => hasAvxExt(AVXExt.kF16C);
  bool get hasFma => hasAvxExt(AVXExt.kFMA);
  bool get hasGfni => hasAvxExt(AVXExt.kGFNI);
  bool get hasVpclmulqdq => hasAvxExt(AVXExt.kVPCLMULQDQ);
  bool get hasAvxIfma => hasAvxExt(AVXExt.kAVX_IFMA);
  bool get hasAvxNeConvert => hasAvxExt(AVXExt.kAVX_NE_CONVERT);
  bool get hasAvxVnni => hasAvxExt(AVXExt.kAVX_VNNI);
  bool get hasAvxVnniInt8 => hasAvxExt(AVXExt.kAVX_VNNI_INT8);
  bool get hasAvxVnniInt16 => hasAvxExt(AVXExt.kAVX_VNNI_INT16);

  /// Baseline AVX-512 (F, CD, BW, DQ and VL).
  bool get hasAvx512 => hasAvxExt(AVXExt.kAVX512);
  bool get hasAvx512Bf16 => hasAvxExt(AVXExt.kAVX512_BF16);
  bool get hasAvx512Bitalg => hasAvxExt(AVXExt.kAVX512_BITALG);
  bool get hasAvx512Fp16 => hasAvxExt(AVXExt.kAVX512_FP16);
  bool get hasAvx512Ifma => hasAvxExt(AVXExt.kAVX512_IFMA);
  bool get hasAvx512Vbmi => hasAvxExt(AVXExt.kAVX512_VBMI);
  bool get hasAvx512Vbmi2 => hasAvxExt(AVXExt.kAVX512_VBMI2);
  bool get hasAvx512Vnni => hasAvxExt(AVXExt.kAVX512_VNNI);
  bool get hasAvx512Vpopcntdq => hasAvxExt(AVXExt.kAVX512_VPOPCNTDQ);

  // AArch64 extensions.
  bool hasA64GpExt(A64GPExt ext) => (_gpExtMask & (1 << ext.index)) != 0;
  bool hasAsimdExt(ASIMDExt ext) => (_asimdExtMask & (1 << ext.index)) != 0;

  bool get hasCssc => hasA64GpExt(A64GPExt.kCSSC);
  bool get hasFlagm => hasA64GpExt(A64GPExt.kFLAGM);
  bool get hasFlagm2 => hasA64GpExt(A64GPExt.kFLAGM2);
  bool get hasLs64 => hasA64GpExt(A64GPExt.kLS64);
  bool get hasLs64V => hasA64GpExt(A64GPExt.kLS64_V);
  bool get hasLse => hasA64GpExt(A64GPExt.kLSE);
  bool get hasLse128 => hasA64GpExt(A64GPExt.kLSE128);
  bool get hasLse2 => hasA64GpExt(A64GPExt.kLSE2);

  bool get hasAsimd => hasAsimdExt(ASIMDExt.kASIMD);
  bool get hasBf16 => hasAsimdExt(ASIMDExt.kBF16);
  bool get hasDotprod => hasAsimdExt(ASIMDExt.kDOTPROD);
  bool get hasFcma => hasAsimdExt(ASIMDExt.kFCMA);
  bool get hasFhm => hasAsimdExt(ASIMDExt.kFHM);
  bool get hasFp16 => hasAsimdExt(ASIMDExt.kFP16);
  bool get hasFp16conv => hasAsimdExt(ASIMDExt.kFP16CONV);
  bool get hasFp8 => hasAsimdExt(ASIMDExt.kFP8);
  bool get hasFrintts => hasAsimdExt(ASIMDExt.kFRINTTS);
  bool get hasI8mm => hasAsimdExt(ASIMDExt.kI8MM);
  bool get hasJscvt => hasAsimdExt(ASIMDExt.kJSCVT);
  bool get hasPmull => hasAsimdExt(ASIMDExt.kPMULL);
  bool get hasRdm => hasAsimdExt(ASIMDExt.kRDM);
  bool get hasSha1 => hasAsimdExt(ASIMDExt.kSHA1);
  bool get hasSha256 => hasAsimdExt(ASIMDExt.kSHA256);
  bool get hasSha3 => hasAsimdExt(ASIMDExt.kSHA3);
  bool get hasSha512 => hasAsimdExt(ASIMDExt.kSHA512);
  bool get hasSm3 => hasAsimdExt(ASIMDExt.kSM3);
  bool get hasSm4 => hasAsimdExt(ASIMDExt.kSM4);

  /// Whether the target SIMD ISA provides instructions with a non-destructive
  /// source operand (AVX+ on X86, always on AArch64).
  bool get hasNonDestructiveSrc => isArmFamily || hasAvx;

  ScalarOpBehavior get scalarOpBehavior => _scalarOpBehavior;
  FMinFMaxOpBehavior get fMinFMaxOpBehavior => _fMinFMaxOpBehavior;
  FMAddOpBehavior get fMAddOpBehavior => _fMAddOpBehavior;
  FloatToIntOutsideRangeBehavior get floatToIntBehavior => _floatToIntBehavior;

  bool get isScalarOpZeroing => _scalarOpBehavior == ScalarOpBehavior.zeroing;
  bool get isScalarOpPreservingVec128 =>
      _scalarOpBehavior == ScalarOpBehavior.preservingVec128;
  bool get isFMinFMaxFinite =>
      _fMinFMaxOpBehavior == FMinFMaxOpBehavior.finiteValue;
  bool get isFMinFMaxTernary =>
      _fMinFMaxOpBehavior == FMinFMaxOpBehavior.ternaryLogic;
  bool get isFMAddFused => _fMAddOpBehavior != FMAddOpBehavior.noFMA;
  bool get isFmaStoringToAnyRegister =>
      _fMAddOpBehavior == FMAddOpBehavior.fmaStoreToAny;
  bool get isFmaStoringToAnyAccumulator =>
      _fMAddOpBehavior == FMAddOpBehavior.fmaStoreToAccumulator;

  /// CPU hints ([CpuHints] flags).
  int get cpuHints => _cpuHints;

  /// Whether the CPU hint [hint] is enabled.
  bool hasCpuHint(int hint) => (_cpuHints & hint) == hint;

  int get vecRegCount => _vecRegCount;

  // ============================================================================
  // [CPU SIMD Width and SIMD Width Utilities]
  // ============================================================================

  TypeId get vecTypeId => _vecTypeId;
  RegType get vecRegType => _vecRegType;
  VecWidth get vecWidth => _vecWidth;
  bool get use256BitSimd => _vecWidth.id >= VecWidth.k256.id;
  bool get use512BitSimd => _vecWidth.id >= VecWidth.k512.id;
  int get vecMultiplier => _vecMultiplier;

  VecWidth vecWidthOf(DataWidth dataWidth, int n) =>
      VecWidthUtils.vecWidthOfData(_vecWidth, dataWidth, n);

  // ============================================================================
  // [Labels]
  // ============================================================================

  /// Creates a new anonymous label (`new_label()`).
  Label newLabel() => cc.newLabel();

  /// Creates a new named label of [type]; a local label belongs to the
  /// label [parentId] (`new_named_label()`, see
  /// [BaseBuilder.newNamedLabel]).
  Label newNamedLabel(String name,
          {LabelType type = LabelType.global,
          int parentId = Globals.kInvalidId}) =>
      cc.newNamedLabel(name, type: type, parentId: parentId);

  /// Creates a new anonymous label with a [name], which is only used for
  /// debugging (`new_anonymous_label()`).
  Label newAnonymousLabel(String name) => cc.newAnonymousLabel(name);

  /// Creates a new external label (`new_external_label()`).
  Label newExternalLabel(String name) => cc.newExternalLabel(name);

  /// Binds [label] to the current position (`bind()`).
  void bind(Label label) => cc.bind(label);

  // Implemented by UniCompiler.
  BaseReg newVec([String? name]);
  BaseReg newVecWithWidth(VecWidth vw, [String? name]);

  /// `ScopedInjector(cc, &_func_init_hook)`: runs [body] at the function
  /// init hook and advances the hook past the injected code.
  void _inject(void Function() body) {
    final prev = cc.cursor;
    final hookWasCursor = identical(_funcInitHook, prev);
    cc.setCursor(_funcInitHook);
    body();
    _funcInitHook = cc.cursor;
    if (!hookWasCursor) cc.setCursor(prev);
  }
}

// ============================================================================
// [UniCompiler]
// ============================================================================

/// Universal compiler (`ujit::UniCompiler`).
///
/// Provides a cross-platform JIT compilation API on top of [X86Compiler] or
/// [A64Compiler].
class UniCompiler extends UniCompilerBase with UniCompilerX86, UniCompilerA64 {
  /// Creates a UniCompiler with an [X86Compiler] or an [A64Compiler] for the
  /// environment of [code].
  factory UniCompiler.auto(
      {CodeHolder? code,
      CpuFeatures? features,
      int cpuHints = CpuHints.kNone,
      VecConstTableRef? ctRef}) {
    final BaseCompiler compiler;
    final codeHolder = code ?? CodeHolder(env: Environment.host());

    if (codeHolder.env.arch.isX86Family) {
      compiler = X86Compiler(
          env: codeHolder.env, labelManager: codeHolder.labelManager);
    } else if (codeHolder.env.arch.isArmFamily) {
      compiler = A64Compiler(
          env: codeHolder.env, labelManager: codeHolder.labelManager);
    } else {
      throw UnsupportedError(
          'Unsupported architecture for UniCompiler: ${codeHolder.env.arch}');
    }
    return UniCompiler(compiler,
        features: features, cpuHints: cpuHints, ctRef: ctRef);
  }

  /// `UniCompiler(cc, features, cpu_hints, ct_ref)`: [ctRef] defaults to the
  /// [VecConstTable] of the target ([VecConstTable.x86] or
  /// [VecConstTable.a64], upstream's `vec_const_table`).
  UniCompiler(BaseCompiler cc,
      {CpuFeatures? features,
      int cpuHints = CpuHints.kNone,
      VecConstTableRef? ctRef})
      : super(cc) {
    final x86 = isX86Family;
    _ctRef =
        ctRef ?? VecConstTableRef(x86 ? VecConstTable.x86 : VecConstTable.a64);
    _features = CpuFeatures.from(features ?? CpuFeatures());
    _cpuHints = cpuHints;

    if (x86) {
      _vecRegCount = 16;
      _commonTableOffset = 128;
      _scalarOpBehavior = ScalarOpBehavior.preservingVec128;
      _fMinFMaxOpBehavior = FMinFMaxOpBehavior.ternaryLogic;
      // Will be changed by _init_extensions() if supported.
      _fMAddOpBehavior = FMAddOpBehavior.noFMA;
      _floatToIntBehavior = FloatToIntOutsideRangeBehavior.smallestValue;
    } else {
      _vecRegCount = 32;
      _commonTableOffset = 0;
      _scalarOpBehavior = ScalarOpBehavior.zeroing;
      _fMinFMaxOpBehavior = FMinFMaxOpBehavior.finiteValue;
      _fMAddOpBehavior = FMAddOpBehavior.fmaStoreToAccumulator;
      _floatToIntBehavior = FloatToIntOutsideRangeBehavior.saturatedValue;
    }

    _initExtensions(_features);
    // Upstream leaves `_vec_width` at k128 without initializing the derived
    // members until `init_vec_width()` is called; the port initializes them
    // so a compiler that is never configured uses 128-bit vectors.
    initVecWidth(VecWidth.k128);
  }

  /// The constant table (`_ct_ref`).
  VecConstTableRef get ctRef => _ctRef;

  /// `ct()`: the constant table.
  VecConstTable get ct => _ctRef.table;

  /// `ct_size()`.
  int get ctSize => _ctRef.size;

  /// `_init_extensions()`.
  void _initExtensions(CpuFeatures features) {
    if (isX86Family) {
      _initExtensionsX86(features);
    } else {
      _initExtensionsA64(features);
    }
  }

  /// `max_vec_width_from_cpu_features()`.
  VecWidth maxVecWidthFromCpuFeatures() {
    if (isX86Family) return _maxVecWidthFromCpuFeaturesX86();
    return VecWidth.k128;
  }

  /// `init_vec_width()`.
  void initVecWidth(VecWidth vw) {
    if (isX86Family) {
      _vecWidth = vw;
      _vecRegType = VecWidthUtils.regTypeOf(vw);
      _vecTypeId = VecWidthUtils.typeIdOf(vw);
      _vecMultiplier = 1 << vw.id;
    } else {
      assert(vw == VecWidth.k128, 'AArch64 only supports 128-bit vectors');
      _vecWidth = VecWidth.k128;
      _vecRegType = RegType.vec128;
      _vecTypeId = TypeId.int32x4;
      _vecMultiplier = 1;
    }
  }

  /// `has_masked_access_of()`.
  bool hasMaskedAccessOf(int dataSize) => switch (dataSize) {
        1 => hasCpuHint(CpuHints.kVecMaskedOps8),
        2 => hasCpuHint(CpuHints.kVecMaskedOps16),
        4 => hasCpuHint(CpuHints.kVecMaskedOps32),
        8 => hasCpuHint(CpuHints.kVecMaskedOps64),
        _ => false,
      };

  // ============================================================================
  // [Embed]
  // ============================================================================

  void align(AlignMode alignMode, int alignment) =>
      cc.align(alignMode, alignment);

  void embed(List<int> data) => cc.embedData(data);

  void embedLabel(Label label, [int dataSize = 0]) =>
      cc.embedLabel(label, dataSize);

  void embedLabelDelta(Label label, Label base, [int dataSize = 0]) =>
      cc.embedLabelDelta(label, base, dataSize);

  /// `embed_jump_table()`: [entrySize]-byte deltas of [jumpTable] relative
  /// to [jumpTableBase]; a null label embeds zeros.
  void embedJumpTable(
      List<Label?> jumpTable, Label jumpTableBase, int entrySize) {
    for (final label in jumpTable) {
      if (label != null) {
        cc.embedLabelDelta(label, jumpTableBase, entrySize);
      } else {
        cc.embedData(Uint8List(entrySize));
      }
    }
  }

  void comment(String text) => cc.comment(text);

  // ============================================================================
  // [Virtual Registers & Memory]
  // ============================================================================

  /// `new_gp32()`: an [X86Gp] on x86 targets and an [A64Gp] on AArch64.
  BaseReg newGp32([String? name]) => isArmFamily
      ? (cc as A64Compiler).newGp32(name)
      : (cc as X86Compiler).newGp32(name);

  /// `new_gp64()`.
  BaseReg newGp64([String? name]) => isArmFamily
      ? (cc as A64Compiler).newGp64(name)
      : (cc as X86Compiler).newGp64(name);

  /// `new_gpz()`: a native-sized GP register.
  BaseReg newGpz([String? name]) => is64Bit ? newGp64(name) : newGp32(name);

  /// `new_gp_ptr()`.
  BaseReg newGpPtr([String? name]) => newGpz(name);

  /// `new_vec()`: a vector register of the current SIMD width.
  @override
  BaseReg newVec([String? name]) => newVecWithWidth(_vecWidth, name);

  /// `new_vec_with_width()` (`TypeId` of `VecWidthUtils::type_id_of()`).
  @override
  BaseReg newVecWithWidth(VecWidth vw, [String? name]) {
    if (isArmFamily) return (cc as A64Compiler).newVec(128, name);
    final x = cc as X86Compiler;
    return switch (vw) {
      VecWidth.k256 => x.newYmm(name),
      VecWidth.k512 => x.newZmm(name),
      _ => x.newXmm(name),
    };
  }

  /// `new_vec128()`.
  BaseReg newVec128([String? name]) => newVecWithWidth(VecWidth.k128, name);

  /// `new_vec256()` (X86).
  BaseReg newVec256([String? name]) => newVecWithWidth(VecWidth.k256, name);

  /// `new_vec512()` (X86).
  BaseReg newVec512([String? name]) => newVecWithWidth(VecWidth.k512, name);

  /// `new_vec128_f32x1()`.
  BaseReg newVec128F32x1([String? name]) => isArmFamily
      ? (cc as A64Compiler).newVecS(name)
      : (cc as X86Compiler).newXmmSs(name);

  /// `new_vec128_f64x1()`.
  BaseReg newVec128F64x1([String? name]) => isArmFamily
      ? (cc as A64Compiler).newVecD(name)
      : (cc as X86Compiler).newXmmSd(name);

  /// `new_vec128_f32x4()`.
  BaseReg newVec128F32x4([String? name]) =>
      isArmFamily ? newVec128(name) : (cc as X86Compiler).newXmmF32x4(name);

  /// `new_vec128_f64x2()`.
  BaseReg newVec128F64x2([String? name]) =>
      isArmFamily ? newVec128(name) : (cc as X86Compiler).newXmmF64x2(name);

  /// A new XMM register (Dart convenience for `new_vec128()` on x86).
  X86Xmm newXmm([String? name]) => (cc as X86Compiler).newXmm(name);

  /// A new YMM register (Dart convenience for `new_vec256()`).
  X86Ymm newYmm([String? name]) => (cc as X86Compiler).newYmm(name);

  /// A new ZMM register (Dart convenience for `new_vec512()`).
  X86Zmm newZmm([String? name]) => (cc as X86Compiler).newZmm(name);

  /// `new_vec_array(dst, n, vw, [prefix,] name)`: [dst] becomes [n] new
  /// vector registers of width [vw] named `<prefix><name><i>`.
  void newVecArray(OpArray dst, int n, VecWidth vw, String name,
      {String prefix = ''}) {
    assert(n <= OpArray.kMaxSize);
    for (var i = 0; i < n; i++) {
      dst._v[i] = newVecWithWidth(vw, '$prefix$name$i');
    }
    dst._size = n;
  }

  /// `new_vec_array(dst, n, ref, [prefix,] name)`: [dst] becomes [n] new
  /// vector registers like [ref].
  void newVecArrayLike(OpArray dst, int n, BaseReg ref, String name,
          {String prefix = ''}) =>
      newVecArray(dst, n, VecWidthUtils.vecWidthOf(ref), name, prefix: prefix);

  /// `new_vec128_array()`.
  void newVec128Array(OpArray dst, int n, String name, {String prefix = ''}) =>
      newVecArray(dst, n, VecWidth.k128, name, prefix: prefix);

  /// `new_vec256_array()`.
  void newVec256Array(OpArray dst, int n, String name, {String prefix = ''}) =>
      newVecArray(dst, n, VecWidth.k256, name, prefix: prefix);

  /// `new_vec512_array()`.
  void newVec512Array(OpArray dst, int n, String name, {String prefix = ''}) =>
      newVecArray(dst, n, VecWidth.k512, name, prefix: prefix);

  /// `new_similar_reg(ref, name)`: a new virtual register of the type of
  /// [ref].
  BaseReg newSimilarReg(BaseReg ref, [String? name]) {
    if (ref.isGp) {
      return ref.size == 8 ? newGp64(name) : newGp32(name);
    }
    if (isArmFamily) {
      return switch (ref.size) {
        4 => newVec128F32x1(name),
        8 => newVec128F64x1(name),
        _ => newVec128(name),
      };
    }
    // `_new_reg(out, ref, name)`: the TypeId of the virtual register of
    // [ref], adjusted to the size of [ref] (vector metadata is kept).
    final vref = cc.virtRegById(ref.id);
    if (vref == null) {
      return newVecWithWidth(VecWidthUtils.vecWidthOf(ref), name);
    }
    var typeId = vref.typeId;
    if (typeId.sizeInBytes != ref.size) {
      final scalar = typeId.scalarType;
      typeId = switch (ref.size) {
        16 => scalar.scalarToVector(TypeId.int8x16),
        32 => scalar.scalarToVector(TypeId.int8x32),
        64 => scalar.scalarToVector(TypeId.int8x64),
        _ => TypeId.void_,
      };
    }
    return (cc as X86Compiler).newVecOfType(typeId, name);
  }

  /// `rename(op_array, [prefix,] name)`.
  void rename(OpArray opArray, String name, {String prefix = ''}) {
    for (var i = 0; i < opArray.size; i++) {
      final reg = opArray[i] as BaseReg;
      cc.virtRegById(reg.id)?.name = '$prefix$name$i';
    }
  }

  /// A stack area of [size] bytes (`cc->new_stack()`).
  BaseMem newStack(int size, int alignment, [String? name]) => isArmFamily
      ? (cc as A64Compiler).newStack(size, alignment, name)
      : (cc as X86Compiler).newStack(size, alignment, name);

  /// `tmp_stack()`: the temporary stack area [id] (64 bytes on X86, 32 on
  /// AArch64).
  BaseMem tmpStack(StackId id, int size) {
    assert(size > 0 && (size & (size - 1)) == 0);
    assert(size <= (isX86Family ? 64 : 32));
    return _tmpStack[id.index] ??=
        newStack(isX86Family ? 64 : 32, 16, 'tmp_stack');
  }

  // ============================================================================
  // [Function Management]
  // ============================================================================

  /// Returns the current function being generated.
  FuncNode? get func => cc.func;

  /// Returns the function init hook node.
  BaseNode? get funcInitHook => _funcInitHook;

  /// `hook_func()`: the constants are injected at [funcInitHook]. With AVX
  /// (X86) the function uses VEX encodings and cleans the upper vector
  /// halves on return.
  ///
  /// Upstream hooks the FuncNode itself; the port's Compiler places an entry
  /// block after it (`add_func_node()` leaves the cursor there), so the hook
  /// is the cursor, which is the same place in the instruction stream.
  void hookFunc() {
    final f = cc.func;
    _funcInitHook = cc.cursor;
    if (f != null && isX86Family && hasAvx) {
      f.frame
        ..setAvxEnabled()
        ..setAvxAutoCleanup();
      if (hasAvx512) f.frame.setAvx512Enabled();
    }
  }

  /// `unhook_func()`.
  ///
  /// The port also forgets the per-function state (constant registers, the
  /// table pointer, the k-register constants and the temporary stack), so a
  /// UniCompiler can generate several functions; upstream keeps it for the
  /// lifetime of the UniCompiler, which is only valid for one function.
  void unhookFunc() {
    _funcInitHook = null;
    _vecConsts.clear();
    _commonTablePtr = null;
    _kReg.fillRange(0, _kReg.length, null);
    _kImm.fillRange(0, _kImm.length, 0);
    _tmpStack.fillRange(0, _tmpStack.length, null);
    if (isArmFamily) _vecConstsExA64.clear();
  }

  /// `add_func()`.
  FuncNode addFunc(FuncSignature signature) {
    final node = cc.addFunc(signature);
    hookFunc();
    return node;
  }

  /// `end_func()`.
  AsmJitError endFunc() {
    unhookFunc();
    return cc.endFunc();
  }

  /// `finalize()`.
  void finalize() => cc.finalize();

  /// Serializes the intermediate representation to an assembler.
  void serializeToAssembler(BaseEmitter assembler) =>
      cc.serializeToAssembler(assembler);

  /// `ret()`: a return (doesn't end the function).
  void ret([List<Operand> operands = const []]) {
    cc.addNode(FuncRetNode(operands));
  }

  /// Sets the function argument [argIndex].
  void setArg(int argIndex, BaseReg reg) => cc.setArg(argIndex, reg);

  // ============================================================================
  // [Constants]
  // ============================================================================

  /// `_common_table_ptr`: the register holding the address of the constant
  /// table plus [commonTableOffset] (null until a constant is addressed or
  /// [initVecConstTablePtr] is called).
  BaseReg? get commonTablePtr => _commonTablePtr;

  /// `_common_table_offset`.
  int get commonTableOffset => _commonTableOffset;

  /// `ct_ptr()`: the address of the constant table.
  int get ctPtr => ct.address;

  /// `_init_vec_const_table_ptr()`.
  void initVecConstTablePtr() => _initVecConstTablePtr();

  void _initVecConstTablePtr() {
    if (_commonTablePtr != null) return;
    final ctAddr = ct.address;
    _inject(() {
      _commonTablePtr = newGpz('common_table_ptr');
      cc.inst(isX86Family ? X86InstId.kMov : A64InstId.kMov,
          [_commonTablePtr!, Imm(ctAddr + _commonTableOffset)]);
    });
  }

  /// `k_const()` (X86): a k-register holding [value].
  ///
  /// As upstream, the slot lookup leaves `slot == kMaxKRegConstCount`, so
  /// the register is always created at the cursor and never cached.
  BaseReg kConst(int value) {
    if (!isX86Family) {
      throw UnsupportedError('k_const() is X86 only');
    }
    var slot = 0;
    for (; slot < UniCompilerBase.kMaxKRegConstCount; slot++) {
      if (_kReg[slot] != null && _kImm[slot] == value) return _kReg[slot]!;
    }

    BaseNode? prevNode;
    final x = cc as X86Compiler;
    final BaseReg tmp;
    final BaseReg kReg;

    if (slot < UniCompilerBase.kMaxKRegConstCount) {
      prevNode = cc.cursor;
      cc.setCursor(_funcInitHook);
    }

    if (value & 0xFFFFFFFF00000000 != 0) {
      tmp = newGp64('kTmp');
      kReg = x.newKq('k0x${_hex64(value).padLeft(16, '0')}');
      cc.inst(X86InstId.kMov, [tmp, Imm(value)]);
      cc.inst(X86InstId.kKmovq, [kReg, tmp]);
    } else {
      tmp = newGp32('kTmp');
      kReg = x
          .newKd('k0x${value.toRadixString(16).toUpperCase().padLeft(8, '0')}');
      cc.inst(X86InstId.kMov, [tmp, Imm(value)]);
      cc.inst(X86InstId.kKmovd, [kReg, tmp]);
    }

    if (slot < UniCompilerBase.kMaxKRegConstCount) {
      _kReg[slot] = kReg;
      _funcInitHook = cc.cursor;
      cc.setCursor(prevNode);
    }
    return kReg;
  }

  /// The vector register of [constWidth] that holds [c], if loaded.
  BaseReg? _findVecConst(VecConst c, VecWidth constWidth) {
    for (final vc in _vecConsts) {
      if (identical(vc.constant, c)) {
        if (isArmFamily) return A64Vec(vc.virtRegId, 128);
        return BaseReg_fromSigId(
            VecWidthUtils.signatureOf(constWidth), vc.virtRegId);
      }
    }
    return null;
  }

  /// `simd_const(c, bcst_width, const_width)`: a register or (X86 without
  /// AVX-512) a memory operand holding [c].
  Operand simdConst(VecConst c, Bcst bcstWidth, VecWidth constWidth) {
    if (isArmFamily) return simdVecConst(c, bcstWidth, VecWidth.k128);

    final found = _findVecConst(c, constWidth);
    if (found != null) return found;

    // We don't use memory constants when compiling for AVX-512, because we
    // don't store 64-byte constants and AVX-512 has enough registers to hold
    // all the constants that we need. However, in SSE/AVX2 case, we don't
    // want so many constants in registers as that could limit registers that
    // we need during fetching and composition.
    if (!hasAvx512) {
      // Required if the CPU doesn't have SSE4.1.
      final useVReg = identical(c, VecConstTable.p_0000000000000000);
      if (!useVReg) return simdMemConst(c, bcstWidth, constWidth);
    }

    return _newVecConst(c, bcstWidth == Bcst.kNA_Unique)
        .cloneAsWidth(constWidth);
  }

  /// `simd_const(c, bcst_width, similar_to)`.
  Operand simdConstSimilarTo(VecConst c, Bcst bcstWidth, Object similarTo) =>
      simdConst(c, bcstWidth, _widthOfSimilar(similarTo));

  /// `simd_vec_const(c, bcst_width, const_width)`: a register holding [c].
  BaseReg simdVecConst(VecConst c, Bcst bcstWidth, VecWidth constWidth) {
    if (isArmFamily) {
      return _findVecConst(c, VecWidth.k128) ??
          A64Vec(_newVecConst(c, true).id, 128);
    }
    return _findVecConst(c, constWidth) ??
        _newVecConst(c, bcstWidth == Bcst.kNA_Unique).cloneAsWidth(constWidth);
  }

  /// `simd_vec_const(c, bcst_width, similar_to)`.
  BaseReg simdVecConstSimilarTo(VecConst c, Bcst bcstWidth, Object similarTo) =>
      simdVecConst(c, bcstWidth, _widthOfSimilar(similarTo));

  /// `simd_mem_const(c, bcst_width, const_width)`: the memory operand of [c]
  /// in the constant table (X86 at 512 bits: broadcast to the full width).
  BaseMem simdMemConst(VecConst c, Bcst bcstWidth, VecWidth constWidth) {
    final m = _getMemConst(c);
    if (isArmFamily || constWidth != VecWidth.k512) return m;

    final bcst = switch (bcstWidth) {
      Bcst.k8 => X86Broadcast.k1To64,
      Bcst.k16 => X86Broadcast.k1To32,
      Bcst.k32 => X86Broadcast.k1To16,
      Bcst.k64 => X86Broadcast.k1To8,
      _ => X86Broadcast.kNone,
    };
    return (m as X86Mem).withBroadcast(bcst);
  }

  /// `simd_mem_const(c, bcst_width, similar_to)`.
  BaseMem simdMemConstSimilarTo(VecConst c, Bcst bcstWidth, Object similarTo) =>
      simdMemConst(c, bcstWidth, _widthOfSimilar(similarTo));

  static VecWidth _widthOfSimilar(Object similarTo) => similarTo is VecArray
      ? similarTo.vecWidth
      : VecWidthUtils.vecWidthOf(similarTo as BaseReg);

  BaseMem _getMemConst(VecConst c) => getMemConst(c);

  /// `_get_mem_const(c)`: the memory operand of [c] in the constant table;
  /// [byteOffset] addresses an element of a constant (upstream passes the
  /// address of any byte of the table, such as `&table.array[i]`).
  BaseMem getMemConst(VecConst c, [int byteOffset = 0]) {
    // Make sure we are addressing a constant from the `ct` constant pool.
    final offset = ct.offsetOf(c) + byteOffset;
    final ctAddr = ct.address;

    if (isX86Family && is32Bit) {
      // 32-bit mode - These constants will never move in memory so the
      // absolute addressing is a win/win as we can save one GP register
      // that can be used for something else.
      return X86Mem.abs(ctAddr + offset);
    }

    // One GP register is sacrificed to hold the pointer to the `ct`.
    _initVecConstTablePtr();
    final disp = offset - _commonTableOffset;
    if (isX86Family) {
      return X86Mem.base(_commonTablePtr!, disp: disp);
    }
    return A64Mem.baseOffset(_commonTablePtr! as A64Gp, disp);
  }

  /// `_new_vec_const()`: a new register loaded with [c] at the function
  /// init hook.
  BaseReg _newVecConst(VecConst c, bool isUniqueConst) {
    final u0 = c.u0;
    final u1 = c.u1;
    String hex(int v, int digits) => _hex64(v).padLeft(digits, '0');
    final String name;
    if (u0 != u1) {
      name = 'c_0x${hex(u1, 16)}${hex(u0, 16)}';
    } else if ((u0 >>> 32) != (u0 & 0xFFFFFFFF)) {
      name = 'c_0x${hex(u0, 16)}';
    } else if (((u0 >>> 16) & 0xFFFF) != (u0 & 0xFFFF)) {
      name = 'c_0x${hex(u0 & 0xFFFFFFFF, 8)}';
    } else {
      name = 'c_0x${hex(u0 & 0xFFFF, 4)}';
    }
    final vec = newVecWithWidth(_vecWidth, name);
    _vecConsts.add(VecConstData(c, vec.id));

    if (identical(c, VecConstTable.p_0000000000000000)) {
      _inject(() => vZeroI(isArmFamily
          ? A64Vec(vec.id, 128)
          : BaseReg_fromSigId(
              VecWidthUtils.signatureOf(VecWidth.k128), vec.id)));
    } else {
      // NOTE: _get_mem_const() must be outside of injected code as it uses
      // injection too.
      final m = _getMemConst(c);

      _inject(() {
        if (isArmFamily) {
          vLoadavec(vec, m);
        } else if (hasAvx512 && vec is! X86Xmm && !isUniqueConst) {
          cc.inst(X86InstId.kVbroadcasti32x4, [vec, m]);
        } else if (hasAvx2 && vec is X86Ymm && !isUniqueConst) {
          cc.inst(X86InstId.kVbroadcasti128, [vec, m]);
        } else if (hasAvx512) {
          // EVEX prefix has a compressed displacement, which is smaller.
          cc.inst(X86InstId.kVmovdqa32, [vec, m]);
        } else {
          vLoadavec(vec, m);
        }
      });
    }
    return vec;
  }

  /// `simd_vec_zero(similar_to)` (AArch64).
  BaseReg simdVecZero(Object similarTo) => simdVecConstSimilarTo(
      VecConstTable.p_0000000000000000, Bcst.k32, similarTo);

  // ============================================================================
  // [Emit - General Purpose Instructions]
  // ============================================================================

  /// `emit_mov()`: `dst = src` (a register, memory or an immediate).
  void emitMov(BaseReg dst, Operand src) {
    if (isX86Family) {
      _emitMovX86(dst, src);
    } else {
      _emitMovA64(dst, src);
    }
  }

  /// `emit_m()`.
  void emitM(UniOpM op, Operand dst) {
    if (isX86Family) {
      _emitMX86(op, dst as X86Mem);
    } else {
      _emitMA64(op, dst as A64Mem);
    }
  }

  /// `emit_rm()`.
  void emitRM(UniOpRM op, Operand dst, Operand src) {
    if (src is UniMem) src = src.mem;
    if (isX86Family) {
      _emitRMX86(op, dst as BaseReg, src as X86Mem);
    } else {
      _emitRMA64(op, dst as BaseReg, src as A64Mem);
    }
  }

  /// `emit_mr()`.
  void emitMR(UniOpMR op, Operand dst, Operand src) {
    if (dst is UniMem) dst = dst.mem;
    if (isX86Family) {
      _emitMRX86(op, dst as X86Mem, src as BaseReg);
    } else {
      _emitMRA64(op, dst as A64Mem, src as BaseReg);
    }
  }

  /// `emit_cmov()`: `dst = condition ? sel : dst`.
  void emitCmov(BaseReg dst, Operand sel, UniCondition condition) {
    if (isX86Family) {
      _emitCmovX86(condition, dst, sel);
    } else {
      _emitCmovA64(condition, dst, sel);
    }
  }

  /// `emit_select()`: `dst = condition ? sel1 : sel2`.
  void emitSelect(
      BaseReg dst, Operand sel1, Operand sel2, UniCondition condition) {
    if (isX86Family) {
      _emitSelectX86(condition, dst, sel1, sel2);
    } else {
      _emitSelectA64(condition, dst, sel1, sel2);
    }
  }

  /// `emit_2i()`: `dst = op(src)` where [src] is a register or memory.
  void emit2i(UniOpRR op, BaseReg dst, Operand src) {
    if (src is UniMem) src = src.mem;
    if (isX86Family) {
      _emit2iX86(op, dst, src);
    } else {
      _emit2iA64(op, dst, src);
    }
  }

  /// `emit_3i()`: `dst = op(src1, src2)` where the sources are registers,
  /// memory or an [Imm].
  void emit3i(UniOpRRR op, BaseReg dst, Operand src1, Operand src2) {
    if (src1 is UniMem) src1 = src1.mem;
    if (src2 is UniMem) src2 = src2.mem;
    if (isX86Family) {
      _emit3iX86(op, dst, src1, src2);
    } else {
      _emit3iA64(op, dst, src1, src2);
    }
  }

  /// `emit_j()`.
  void emitJ(Operand target) {
    cc.inst(isArmFamily ? A64InstId.kB : X86InstId.kJmp, [target]);
  }

  /// `emit_j_if()`.
  void emitJIf(Label target, UniCondition condition) {
    if (isX86Family) {
      _emitJIfX86(target, condition);
    } else {
      _emitJIfA64Impl(target, condition);
    }
  }

  void mov(BaseReg dst, Operand src) => emitMov(dst, src);

  void load(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadReg, dst, src);
  void loadI8(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadI8, dst, src);
  void loadU8(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadU8, dst, src);
  void loadI16(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadI16, dst, src);
  void loadU16(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadU16, dst, src);
  void loadI32(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadI32, dst, src);
  void loadU32(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadU32, dst, src);
  void loadI64(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadI64, dst, src);
  void loadU64(BaseReg dst, BaseMem src) => emitRM(UniOpRM.loadU64, dst, src);

  void loadMergeU8(BaseReg dst, BaseMem src) =>
      emitRM(UniOpRM.loadMergeU8, dst, src);
  void loadShiftU8(BaseReg dst, BaseMem src) =>
      emitRM(UniOpRM.loadShiftU8, dst, src);
  void loadMergeU16(BaseReg dst, BaseMem src) =>
      emitRM(UniOpRM.loadMergeU16, dst, src);
  void loadShiftU16(BaseReg dst, BaseMem src) =>
      emitRM(UniOpRM.loadShiftU16, dst, src);

  void store(BaseMem dst, BaseReg src) => emitMR(UniOpMR.storeReg, dst, src);
  void storeU8(BaseMem dst, BaseReg src) => emitMR(UniOpMR.storeU8, dst, src);
  void storeU16(BaseMem dst, BaseReg src) => emitMR(UniOpMR.storeU16, dst, src);
  void storeU32(BaseMem dst, BaseReg src) => emitMR(UniOpMR.storeU32, dst, src);
  void storeU64(BaseMem dst, BaseReg src) => emitMR(UniOpMR.storeU64, dst, src);

  void prefetch(BaseMem mem) => emitM(UniOpM.prefetch, mem);
  void storeZeroReg(BaseMem dst) => emitM(UniOpM.storeZeroReg, dst);
  void storeZeroU8(BaseMem dst) => emitM(UniOpM.storeZeroU8, dst);
  void storeZeroU16(BaseMem dst) => emitM(UniOpM.storeZeroU16, dst);
  void storeZeroU32(BaseMem dst) => emitM(UniOpM.storeZeroU32, dst);
  void storeZeroU64(BaseMem dst) => emitM(UniOpM.storeZeroU64, dst);

  void memAdd(BaseMem dst, BaseReg src) => emitMR(UniOpMR.addReg, dst, src);
  void memAddU8(BaseMem dst, BaseReg src) => emitMR(UniOpMR.addU8, dst, src);
  void memAddU16(BaseMem dst, BaseReg src) => emitMR(UniOpMR.addU16, dst, src);
  void memAddU32(BaseMem dst, BaseReg src) => emitMR(UniOpMR.addU32, dst, src);
  void memAddU64(BaseMem dst, BaseReg src) => emitMR(UniOpMR.addU64, dst, src);

  void cmov(BaseReg dst, Operand sel, UniCondition condition) =>
      emitCmov(dst, sel, condition);
  void select(
          BaseReg dst, Operand sel1, Operand sel2, UniCondition condition) =>
      emitSelect(dst, sel1, sel2, condition);

  void abs(BaseReg dst, Operand src) => emit2i(UniOpRR.abs, dst, src);
  void neg(BaseReg dst, Operand src) => emit2i(UniOpRR.neg, dst, src);
  void not_(BaseReg dst, Operand src) => emit2i(UniOpRR.not, dst, src);
  void bswap(BaseReg dst, Operand src) => emit2i(UniOpRR.bSwap, dst, src);
  void clz(BaseReg dst, Operand src) => emit2i(UniOpRR.clz, dst, src);
  void ctz(BaseReg dst, Operand src) => emit2i(UniOpRR.ctz, dst, src);
  void reflect(BaseReg dst, Operand src) => emit2i(UniOpRR.reflect, dst, src);

  void inc(BaseReg dst) => emit3i(UniOpRRR.add, dst, dst, const Imm(1));
  void dec(BaseReg dst) => emit3i(UniOpRRR.sub, dst, dst, const Imm(1));

  void and_(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.and, dst, src1, src2);
  void or_(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.or, dst, src1, src2);
  void xor_(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.xor, dst, src1, src2);
  void bic(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.bic, dst, src1, src2);
  void add(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.add, dst, src1, src2);
  void sub(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.sub, dst, src1, src2);
  void mul(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.mul, dst, src1, src2);
  void udiv(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.uDiv, dst, src1, src2);
  void umod(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.uMod, dst, src1, src2);
  void smin(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.sMin, dst, src1, src2);
  void smax(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.sMax, dst, src1, src2);
  void umin(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.uMin, dst, src1, src2);
  void umax(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.uMax, dst, src1, src2);
  void shl(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.sll, dst, src1, src2);
  void shr(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.srl, dst, src1, src2);
  void sar(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.sra, dst, src1, src2);
  void rol(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.rol, dst, src1, src2);
  void ror(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.ror, dst, src1, src2);
  void sbound(BaseReg dst, Operand src1, Operand src2) =>
      emit3i(UniOpRRR.sBound, dst, src1, src2);

  /// `j(target)` / `j(target, condition)`.
  void j(Operand target, [UniCondition? condition]) {
    if (condition == null) {
      emitJ(target);
    } else {
      emitJIf((target as LabelOp).label, condition);
    }
  }

  /// `adds_u8()`: `dst = min(src1 + src2, 255)`.
  void addsU8(BaseReg dst, BaseReg src1, BaseReg src2) =>
      isX86Family ? _addsU8X86(dst, src1, src2) : _addsU8A64(dst, src1, src2);

  /// `inv_u8()`: `dst = src ^ 0xFF`.
  void invU8(BaseReg dst, BaseReg src) =>
      isX86Family ? _invU8X86(dst, src) : _invU8A64(dst, src);

  /// `div_255_u32()`.
  void div255U32(BaseReg dst, BaseReg src) =>
      isX86Family ? _div255U32X86(dst, src) : _div255U32A64(dst, src);

  /// `mul_257_hu16()`.
  void mul257Hu16(BaseReg dst, BaseReg src) =>
      isX86Family ? _mul257Hu16X86(dst, src) : _mul257Hu16A64(dst, src);

  /// `add_scaled()`: `dst += a * b`.
  void addScaled(BaseReg dst, BaseReg a, int b) =>
      isX86Family ? _addScaledX86(dst, a, b) : _addScaledA64(dst, a, b);

  /// `add_ext()`: `dst = src + idx * scale + disp`.
  void addExt(BaseReg dst, BaseReg src, BaseReg idx, int scale,
          [int disp = 0]) =>
      isX86Family
          ? _addExtX86(dst, src, idx, scale, disp)
          : _addExtA64(dst, src, idx, scale, disp);

  /// `lea()`.
  void lea(BaseReg dst, BaseMem src) =>
      isX86Family ? _leaX86(dst, src as X86Mem) : _leaA64(dst, src as A64Mem);

  // ============================================================================
  // [Emit - Vector Instructions]
  // ============================================================================

  /// `emit_2v()`: [dst] is a register or an [OpArray]; [src] a register,
  /// memory or an [OpArray].
  void emit2v(UniOpVV op, Object dst, Object src) {
    if (dst is OpArray) {
      final s = _OpArrayIter(src);
      for (var i = 0; i < dst.size; i++) {
        emit2v(op, dst[i], s.next());
      }
      return;
    }
    if (isX86Family) {
      _emit2vX86(op, dst as Operand, src as Operand);
    } else {
      _emit2vA64(op, dst as Operand, src as Operand);
    }
  }

  /// `emit_2vi()`.
  void emit2vi(UniOpVVI op, Object dst, Object src, int imm) {
    if (dst is OpArray) {
      final s = _OpArrayIter(src);
      for (var i = 0; i < dst.size; i++) {
        emit2vi(op, dst[i], s.next(), imm);
      }
      return;
    }
    if (isX86Family) {
      _emit2viX86(op, dst as Operand, src as Operand, imm);
    } else {
      _emit2viA64(op, dst as Operand, src as Operand, imm);
    }
  }

  /// `emit_2vs()`: moves between GP and vector registers, insertion and
  /// extraction of element [idx] and int/float conversions ([UniOpVR]).
  void emit2vs(UniOpVR op, Operand dst, Operand src, [int idx = 0]) {
    if (isX86Family) {
      _emit2vsX86(op, dst, src, idx);
    } else {
      _emit2vsA64(op, dst, src, idx);
    }
  }

  /// `emit_vm()`: [dst] is a register or an [OpArray] (consecutive memory).
  ///
  /// Upstream callers always pass the alignment; the Dart default is
  /// [Alignment.byte1] (unaligned). [Alignment.natural] (0) means aligned to
  /// the access size, as upstream's `Alignment(0)`.
  void emitVM(UniOpVM op, Object dst, BaseMem src,
      {Alignment alignment = Alignment.byte1, int idx = 0}) {
    if (src is UniMem) src = (src as UniMem).mem;
    if (isX86Family) {
      if (dst is OpArray) {
        _emitVMArrayX86(op, dst, src as X86Mem, alignment, idx);
      } else {
        _emitVMX86(op, dst as BaseReg, src as X86Mem, alignment, idx);
      }
    } else {
      if (dst is OpArray) {
        _emitVMArrayA64(op, dst, src as A64Mem, alignment, idx);
      } else {
        _emitVMA64(op, dst as BaseReg, src as A64Mem, alignment, idx);
      }
    }
  }

  /// `emit_mv()`: [src] is a register or an [OpArray] (consecutive memory).
  /// See [emitVM] for [alignment].
  void emitMV(UniOpMV op, BaseMem dst, Object src,
      {Alignment alignment = Alignment.byte1, int idx = 0}) {
    if (isX86Family) {
      if (src is OpArray) {
        _emitMVArrayX86(op, dst as X86Mem, src, alignment, idx);
      } else {
        _emitMVX86(op, dst as X86Mem, src as BaseReg, alignment, idx);
      }
    } else {
      if (src is OpArray) {
        _emitMVArrayA64(op, dst as A64Mem, src, alignment, idx);
      } else {
        _emitMVA64(op, dst as A64Mem, src as BaseReg, alignment, idx);
      }
    }
  }

  /// `emit_3v()`.
  void emit3v(UniOpVVV op, Object dst, Object src1, Object src2) {
    if (dst is OpArray) {
      final s1 = _OpArrayIter(src1);
      final s2 = _OpArrayIter(src2);
      for (var i = 0; i < dst.size; i++) {
        emit3v(op, dst[i], s1.next(), s2.next());
      }
      return;
    }
    if (isX86Family) {
      _emit3vX86(op, dst as Operand, src1 as Operand, src2 as Operand);
    } else {
      _emit3vA64(op, dst as Operand, src1 as Operand, src2 as Operand);
    }
  }

  /// `emit_3vi()`.
  void emit3vi(UniOpVVVI op, Object dst, Object src1, Object src2, int imm) {
    if (dst is OpArray) {
      final s1 = _OpArrayIter(src1);
      final s2 = _OpArrayIter(src2);
      for (var i = 0; i < dst.size; i++) {
        emit3vi(op, dst[i], s1.next(), s2.next(), imm);
      }
      return;
    }
    if (isX86Family) {
      _emit3viX86(op, dst as Operand, src1 as Operand, src2 as Operand, imm);
    } else {
      _emit3viA64(op, dst as Operand, src1 as Operand, src2 as Operand, imm);
    }
  }

  /// `emit_4v()`.
  void emit4v(UniOpVVVV op, Object dst, Object src1, Object src2, Object src3) {
    if (dst is OpArray) {
      final s1 = _OpArrayIter(src1);
      final s2 = _OpArrayIter(src2);
      final s3 = _OpArrayIter(src3);
      for (var i = 0; i < dst.size; i++) {
        emit4v(op, dst[i], s1.next(), s2.next(), s3.next());
      }
      return;
    }
    if (isX86Family) {
      _emit4vX86(op, dst as Operand, src1 as Operand, src2 as Operand,
          src3 as Operand);
    } else {
      _emit4vA64(op, dst as Operand, src1 as Operand, src2 as Operand,
          src3 as Operand);
    }
  }

  // GP <-> vector helpers (`s_mov`, `s_insert_*`, `s_extract_*`,
  // `s_cvt_*`).
  void sMov(Operand dst, Operand src) => emit2vs(UniOpVR.mov, dst, src);
  void sMovU32(Operand dst, Operand src) => emit2vs(UniOpVR.movU32, dst, src);
  void sMovU64(Operand dst, Operand src) => emit2vs(UniOpVR.movU64, dst, src);
  void sInsertU8(BaseReg dst, BaseReg src, int idx) =>
      emit2vs(UniOpVR.insertU8, dst, src, idx);
  void sInsertU16(BaseReg dst, BaseReg src, int idx) =>
      emit2vs(UniOpVR.insertU16, dst, src, idx);
  void sInsertU32(BaseReg dst, BaseReg src, int idx) =>
      emit2vs(UniOpVR.insertU32, dst, src, idx);
  void sInsertU64(BaseReg dst, BaseReg src, int idx) =>
      emit2vs(UniOpVR.insertU64, dst, src, idx);
  void sExtractU8(BaseReg dst, BaseReg src, int idx) =>
      emit2vs(UniOpVR.extractU8, dst, src, idx);
  void sExtractU16(BaseReg dst, BaseReg src, int idx) =>
      emit2vs(UniOpVR.extractU16, dst, src, idx);
  void sExtractU32(BaseReg dst, BaseReg src, int idx) =>
      emit2vs(UniOpVR.extractU32, dst, src, idx);
  void sExtractU64(BaseReg dst, BaseReg src, int idx) =>
      emit2vs(UniOpVR.extractU64, dst, src, idx);
  void sCvtIntToF32(BaseReg dst, Operand src) =>
      emit2vs(UniOpVR.cvtIntToF32, dst, src);
  void sCvtIntToF64(BaseReg dst, Operand src) =>
      emit2vs(UniOpVR.cvtIntToF64, dst, src);
  void sCvtTruncF32ToInt(BaseReg dst, Operand src) =>
      emit2vs(UniOpVR.cvtTruncF32ToInt, dst, src);
  void sCvtRoundF32ToInt(BaseReg dst, Operand src) =>
      emit2vs(UniOpVR.cvtRoundF32ToInt, dst, src);
  void sCvtTruncF64ToInt(BaseReg dst, Operand src) =>
      emit2vs(UniOpVR.cvtTruncF64ToInt, dst, src);
  void sCvtRoundF64ToInt(BaseReg dst, Operand src) =>
      emit2vs(UniOpVR.cvtRoundF64ToInt, dst, src);

  // ============================================================================
  // [Memory Loads & Stores]
  // ============================================================================

  /// `v_load_u8_u16_2x()`: the bytes at [lo] and [hi] as the two low 16-bit
  /// elements of [dst].
  void vLoadU8U16x2(BaseReg dst, BaseMem lo, BaseMem hi) {
    if (isX86Family) {
      final reg = newGp32('@tmp') as X86Gp;
      final mLo = (lo as X86Mem).withSize(1);
      final mHi = (hi as X86Mem).withSize(1);

      loadU8(reg, mHi);
      shl(reg, reg, const Imm(16));
      cc.inst(X86InstId.kMov, [reg.as8, mLo]);
      sMovU32(X86Xmm(dst.id), reg);
    } else {
      final tmpA = newGp32('@tmp_a') as A64Gp;
      final tmpB = newGp32('@tmp_b') as A64Gp;

      loadU8(tmpA, lo);
      loadU8(tmpB, hi);
      cc.inst(A64InstId.kOrr,
          [tmpA, tmpA, tmpB, const A64ShiftOp(A64Shift.lsl, 16)]);
      sMovU32(dst, tmpA);
    }
  }

  /// `v_load_iany()`.
  void vLoadIany(BaseReg dst, BaseMem src, int nBytes, Alignment alignment) {
    switch (nBytes) {
      case 1:
        vLoad8(dst, src);
      case 2:
        vLoada16(dst, src, alignment);
      case 4:
        vLoada32(dst, src, alignment);
      case 8:
        vLoada64(dst, src, alignment);
      case 16:
        vLoada128(dst, src, alignment);
      case 32:
        vLoada256(dst, src, alignment);
      case 64:
        vLoada512(dst, src, alignment);
      default:
        throw ArgumentError('v_load_iany: invalid size $nBytes');
    }
  }

  /// `v_store_iany()`.
  void vStoreIany(BaseMem dst, BaseReg src, int nBytes, Alignment alignment) {
    switch (nBytes) {
      case 1:
        vStore8(dst, src);
      case 2:
        vStorea16(dst, src, alignment);
      case 4:
        vStorea32(dst, src, alignment);
      case 8:
        vStorea64(dst, src, alignment);
      case 16:
        vStorea128(dst, src, alignment);
      case 32:
        vStorea256(dst, src, alignment);
      case 64:
        vStorea512(dst, src, alignment);
      default:
        throw ArgumentError('v_store_iany: invalid size $nBytes');
    }
  }

  // ============================================================================
  // [Utilities]
  // ============================================================================

  /// `shift_or_rotate_left()`.
  void shiftOrRotateLeft(Object dst, Object src, int n) {
    if (isX86Family) {
      if ((n & 3) == 0) {
        vAlignrU128(dst, src, src, (16 - n) & 15);
      } else {
        vSllbU128(dst, src, n);
      }
    } else {
      // This doesn't rely on a zero constant on AArch64, which is okay as we
      // don't care what's shifted in.
      vAlignrU128(dst, src, src, (16 - n) & 15);
    }
  }

  /// `shift_or_rotate_right()`.
  void shiftOrRotateRight(Object dst, Object src, int n) {
    if (isX86Family) {
      if ((n & 3) == 0) {
        vAlignrU128(dst, src, src, n);
      } else {
        vSrlbU128(dst, src, n);
      }
    } else {
      // This doesn't rely on a zero constant on AArch64, which is okay as we
      // don't care what's shifted in.
      vAlignrU128(dst, src, src, n);
    }
  }
}

/// `%llX` of a 64-bit value (Dart's int is signed).
String _hex64(int v) {
  final hi = v >>> 32;
  final lo = v & 0xFFFFFFFF;
  final s = hi == 0
      ? lo.toRadixString(16)
      : '${hi.toRadixString(16)}${lo.toRadixString(16).padLeft(8, '0')}';
  return s.toUpperCase();
}

/// `OpArrayIter<T>`: iterates an [OpArray] (wrapping around) or repeats a
/// single operand.
class _OpArrayIter {
  final Object _op;
  int _i = 0;

  _OpArrayIter(this._op);

  Operand next() {
    final op = _op;
    if (op is! OpArray) return op as Operand;
    final r = op[_i];
    if (++_i >= op.size) _i = 0;
    return r;
  }
}

/// A register of [sig] with the id [id] (`Vec(signature, id)`).
// ignore: non_constant_identifier_names
BaseReg BaseReg_fromSigId(OperandSignature sig, int id) {
  if (sig.isX86Xmm) return X86Xmm(id);
  if (sig.isX86Ymm) return X86Ymm(id);
  if (sig.isX86Zmm) return X86Zmm(id);
  throw UnimplementedError('Unsupported register signature: $sig');
}

extension BaseRegUniExt on BaseReg {
  /// `VecWidthUtils::clone_vec_as()`.
  BaseReg cloneAsWidth(VecWidth vw) {
    if (this is A64Vec) return A64Vec(id, 128);
    return BaseReg_fromSigId(VecWidthUtils.signatureOf(vw), id);
  }
}

/// Operand array, mostly used for code generation that uses SIMD
/// (`OpArray`, ujitbase.h).
class OpArray {
  /// Maximum number of active operands [OpArray] can hold.
  static const int kMaxSize = 8;

  int _size = 0;
  final List<Operand> _v =
      List<Operand>.filled(kMaxSize, NoneOperand.instance, growable: false);

  OpArray();

  OpArray.from1(Operand op0) : _size = 1 {
    _v[0] = op0;
  }

  OpArray.fromList(List<Operand> list) : _size = list.length {
    if (_size > kMaxSize) throw ArgumentError('OpArray size too large');
    for (var i = 0; i < _size; i++) {
      _v[i] = list[i];
    }
  }

  int get size => _size;
  int get maxSize => kMaxSize;

  /// `reset()`.
  void reset() {
    _v.fillRange(0, kMaxSize, NoneOperand.instance);
    _size = 0;
  }

  /// `init(op0, op1, ...)`: the operands of [ops].
  void init(List<Operand> ops) {
    if (ops.length > kMaxSize) throw ArgumentError('OpArray size too large');
    for (var i = 0; i < ops.length; i++) {
      _v[i] = ops[i];
    }
    _size = ops.length;
  }

  /// `init(const OpArray& other)`.
  void initFrom(OpArray other) {
    for (var i = 0; i < other._size; i++) {
      _v[i] = other._v[i];
    }
    _size = other._size;
  }

  bool get isEmpty => _size == 0;
  bool get isScalar => _size == 1;
  bool get isVector => _size > 1;

  Operand operator [](int index) {
    if (index >= _size) throw RangeError.index(index, _v);
    return _v[index];
  }

  void operator []=(int index, Operand op) {
    if (index >= _size) throw RangeError.index(index, _v);
    _v[index] = op;
  }

  /// `equals()`.
  bool equals(OpArray other) {
    if (_size != other._size) return false;
    for (var i = 0; i < _size; i++) {
      final a = _v[i], b = other._v[i];
      if (a is BaseReg && b is BaseReg) {
        if (a.id != b.id || a.type != b.type) return false;
      } else if (a != b) {
        return false;
      }
    }
    return true;
  }

  OpArray lo() => _subset(OpArray(), 0, 1, (_size + 1) ~/ 2);
  OpArray hi() =>
      _subset(OpArray(), _size > 1 ? (_size + 1) ~/ 2 : 0, 1, _size);
  OpArray even() => _subset(OpArray(), 0, 2, _size);
  OpArray odd() => _subset(OpArray(), _size > 1 ? 1 : 0, 2, _size);
  OpArray half() => _subset(OpArray(), 0, 1, (_size + 1) ~/ 2);
  OpArray everyNth(int n) => _subset(OpArray(), 0, n, _size);
  OpArray evenOdd(int from) =>
      _subset(OpArray(), _size > 1 ? from : 0, 2, _size);

  T _subset<T extends OpArray>(T result, int from, int inc, int limit) {
    var di = 0;
    for (var si = from; si < limit; si += inc) {
      result._v[di++] = _v[si];
    }
    result._size = di;
    return result;
  }
}

/// Vector operand array (`VecArray`, ujitbase.h).
class VecArray extends OpArray {
  VecArray();

  VecArray.from1(BaseReg op0) : super.from1(op0);

  VecArray.fromList(List<BaseReg> list) : super.fromList(list);

  @override
  BaseReg operator [](int index) => super[index] as BaseReg;

  /// `at_unrestricted()`.
  BaseReg atUnrestricted(int index) => _v[index] as BaseReg;

  /// `reassign()`.
  void reassign(int index, BaseReg newVec) => _v[index] = newVec;

  /// `truncate()`.
  void truncate(int newSize) => _size = math.min(_size, newSize);

  @override
  VecArray lo() => _subset(VecArray(), 0, 1, (_size + 1) ~/ 2);
  @override
  VecArray hi() =>
      _subset(VecArray(), _size > 1 ? (_size + 1) ~/ 2 : 0, 1, _size);
  @override
  VecArray even() => _subset(VecArray(), 0, 2, _size);
  @override
  VecArray odd() => _subset(VecArray(), _size > 1 ? 1 : 0, 2, _size);
  @override
  VecArray half() => _subset(VecArray(), 0, 1, (_size + 1) ~/ 2);
  @override
  VecArray everyNth(int n) => _subset(VecArray(), 0, n, _size);
  @override
  VecArray evenOdd(int from) =>
      _subset(VecArray(), _size > 1 ? from : 0, 2, _size);

  VecWidth get vecWidth => VecWidthUtils.vecWidthOf(this[0]);

  /// `set_vec_width()`.
  void setVecWidth(VecWidth vw) {
    for (var i = 0; i < _size; i++) {
      _v[i] = this[i].cloneAsWidth(vw);
    }
  }

  /// `clone_as(vw)`.
  VecArray cloneAs(VecWidth vw) {
    final result = VecArray();
    result._size = _size;
    for (var i = 0; i < _size; i++) {
      result._v[i] = this[i].cloneAsWidth(vw);
    }
    return result;
  }

  bool get isVec128 => this[0].type == RegType.vec128;
  bool get isVec256 => this[0].type == RegType.vec256;
  bool get isVec512 => this[0].type == RegType.vec512;

  /// `xmm()`, `ymm()`, `zmm()` (X86).
  VecArray get xmm => cloneAs(VecWidth.k128);
  VecArray get ymm => cloneAs(VecWidth.k256);
  VecArray get zmm => cloneAs(VecWidth.k512);
}
