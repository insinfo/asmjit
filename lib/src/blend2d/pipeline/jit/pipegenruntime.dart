// Port of blend2d/pipeline/jit/pipegenruntime_p.h and pipegenruntime.cpp.

part of 'jit.dart';

/// PipeGen function cache (`FunctionCache`).
///
/// No locking is preformed implicitly as `BLPipeGenRuntime` synchronizes the
/// access on its own (the port is single-isolate, a map suffices).
final class FunctionCache {
  final Map<int, JitFunction> _funcMap = {};

  JitFunction? get(int signature) => _funcMap[signature];

  int put(int signature, JitFunction func) {
    if (_funcMap.containsKey(signature)) {
      return BLResultCode.kErrorAlreadyExists;
    }
    _funcMap[signature] = func;
    return BLResultCode.kSuccess;
  }
}

/// JIT error handler that implements `asmjit::ErrorHandler` interface
/// (`CompilerErrorHandler`).
final class _CompilerErrorHandler implements ErrorHandler {
  AsmJitError _err = AsmJitError.ok;

  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) {
    _err = err;
  }
}

/// `stringify_format()`.
String stringifyFormat(int value) => switch (value) {
      FormatExt.kNone => 'None',
      FormatExt.kPRGB32 => 'PRGB32',
      FormatExt.kXRGB32 => 'XRGB32',
      FormatExt.kA8 => 'A8',
      FormatExt.kFRGB32 => 'FRGB32',
      FormatExt.kZERO32 => 'ZERO32',
      _ => '<Unknown>',
    };

/// `stringify_comp_op()`.
String stringifyCompOp(int value) => switch (value) {
      CompOpExt.kSrcOver => 'SrcOver',
      CompOpExt.kSrcCopy => 'SrcCopy',
      CompOpExt.kSrcIn => 'SrcIn',
      CompOpExt.kSrcOut => 'SrcOut',
      CompOpExt.kSrcAtop => 'SrcAtop',
      CompOpExt.kDstOver => 'DstOver',
      CompOpExt.kDstCopy => 'DstCopy',
      CompOpExt.kDstIn => 'DstIn',
      CompOpExt.kDstOut => 'DstOut',
      CompOpExt.kDstAtop => 'DstAtop',
      CompOpExt.kXor => 'Xor',
      CompOpExt.kClear => 'Clear',
      CompOpExt.kPlus => 'Plus',
      CompOpExt.kMinus => 'Minus',
      CompOpExt.kModulate => 'Modulate',
      CompOpExt.kMultiply => 'Multiply',
      CompOpExt.kScreen => 'Screen',
      CompOpExt.kOverlay => 'Overlay',
      CompOpExt.kDarken => 'Darken',
      CompOpExt.kLighten => 'Lighten',
      CompOpExt.kColorDodge => 'ColorDodge',
      CompOpExt.kColorBurn => 'ColorBurn',
      CompOpExt.kLinearBurn => 'LinearBurn',
      CompOpExt.kLinearLight => 'LinearLight',
      CompOpExt.kPinLight => 'PinLight',
      CompOpExt.kHardLight => 'HardLight',
      CompOpExt.kSoftLight => 'SoftLight',
      CompOpExt.kDifference => 'Difference',
      CompOpExt.kExclusion => 'Exclusion',
      CompOpExt.kAlphaInv => 'AlphaInv',
      _ => '<Unknown>',
    };

/// `stringify_fill_type()`.
String stringifyFillType(int value) => switch (value) {
      FillType.kNone => 'None',
      FillType.kBoxA => 'BoxA',
      FillType.kMask => 'Mask',
      FillType.kAnalytic => 'Analytic',
      _ => '<Unknown>',
    };

/// `stringify_fetch_type()`.
String stringifyFetchType(int value) => switch (value) {
      FetchType.kSolid => 'Solid',
      FetchType.kPatternAlignedBlit => 'PatternAlignedBlit',
      FetchType.kPatternAlignedPad => 'PatternAlignedPad',
      FetchType.kPatternAlignedRepeat => 'PatternAlignedRepeat',
      FetchType.kPatternAlignedRoR => 'PatternAlignedRoR',
      FetchType.kPatternFxPad => 'PatternFxPad',
      FetchType.kPatternFxRoR => 'PatternFxRoR',
      FetchType.kPatternFyPad => 'PatternFyPad',
      FetchType.kPatternFyRoR => 'PatternFyRoR',
      FetchType.kPatternFxFyPad => 'PatternFxFyPad',
      FetchType.kPatternFxFyRoR => 'PatternFxFyRoR',
      FetchType.kPatternAffineNNAny => 'PatternAffineNNAny',
      FetchType.kPatternAffineNNOpt => 'PatternAffineNNOpt',
      FetchType.kPatternAffineBIAny => 'PatternAffineBIAny',
      FetchType.kPatternAffineBIOpt => 'PatternAffineBIOpt',
      FetchType.kGradientLinearNNPad => 'GradientLinearNNPad',
      FetchType.kGradientLinearNNRoR => 'GradientLinearNNRoR',
      FetchType.kGradientLinearDitherPad => 'GradientLinearDitherPad',
      FetchType.kGradientLinearDitherRoR => 'GradientLinearDitherRoR',
      FetchType.kGradientRadialNNPad => 'GradientRadialNNPad',
      FetchType.kGradientRadialNNRoR => 'GradientRadialNNRoR',
      FetchType.kGradientRadialDitherPad => 'GradientRadialDitherPad',
      FetchType.kGradientRadialDitherRoR => 'GradientRadialDitherRoR',
      FetchType.kGradientConicNN => 'GradientConic',
      FetchType.kPixelPtr => 'PixelPtr',
      FetchType.kFailure => '<Failure>',
      _ => '<Unknown>',
    };

/// Whether [compileFillFuncCode] rethrows the errors of rejected pipelines
/// (a debugging aid; by default it returns false as upstream returns
/// `nullptr`).
bool jitCompileRethrow = false;

/// Compiles the pipeline of [signature] into [code] - the body of
/// `PipeDynamicRuntime::_compile_fill_func()` up to `cc.finalize()` (the
/// final code is serialized to an assembler attached to [code], so a logger
/// of [code] receives the final assembly). Returns false where upstream
/// returns `nullptr` (an invalid signature or a compilation error).
bool compileFillFuncCode(CodeHolder code, int signature,
    {required CpuFeatures features,
    int cpuHints = CpuHints.kNone,
    bool emitStackFrames = false}) {
  final sig = Signature(signature);

  // CLEAR is Always simplified to SRC_COPY.
  // DST_COPY is NOP, which should never be propagated to the compiler
  if (sig.compOp == CompOpExt.kClear ||
      sig.compOp == CompOpExt.kDstCopy ||
      sig.compOp >= kCompOpExtCount) {
    return false;
  }

  if (sig.fillType == FillType.kNone) return false;
  if (sig.dstFormat == FormatExt.kNone) return false;
  if (sig.srcFormat == FormatExt.kNone) return false;

  final eh = _CompilerErrorHandler();
  final isX86 = code.env.arch.isX86Family;
  final BaseCompiler cc = isX86
      ? X86Compiler(env: code.env, labelManager: code.labelManager)
      : A64Compiler(env: code.env, labelManager: code.labelManager);

  cc.errorHandler = eh;
  cc.encodingOptions |=
      EncodingOptions.kOptimizeForSize | EncodingOptions.kOptimizedAlign;
  cc.diagnosticOptions |= DiagnosticOptions.kRAAnnotate;

  // Construct the pipeline and compile it.
  //
  // Upstream compiles with invalid operands (default-constructed registers)
  // in a few combinations; asmjit reports them to the error handler and
  // `_compile_fill_func()` returns nullptr. In the port such operands are
  // `null` and the generator throws, which is the same failure.
  try {
    // TODO: [JIT] Limit MaxPixels.
    final pc = PipeCompiler(cc, features, cpuHints);

    final pipeComposer = PipeComposer(pc);
    final dstPart =
        pipeComposer.newFetchPart(FetchType.kPixelPtr, sig.dstFormat)!;
    final srcPart = pipeComposer.newFetchPart(sig.fetchType, sig.srcFormat)!;
    final compOpPart = pipeComposer.newCompOpPart(sig.compOp, dstPart, srcPart);
    final fillPart =
        pipeComposer.newFillPart(sig.fillType, dstPart, compOpPart)!;

    final pipeFunction = PipeFunction();

    pipeFunction.prepare(pc, fillPart);
    pipeFunction.beginFunction(pc);

    if (emitStackFrames) {
      pc.func!.frame.addAttributes(FuncAttributes.kHasPreservedFP);
    }
    fillPart.compile(pipeFunction);

    pipeFunction.endFunction(pc);
  } on AssertionError {
    rethrow;
  } on StateError {
    rethrow;
  } on Object {
    if (jitCompileRethrow) rethrow;
    return false;
  }

  if (eh._err != AsmJitError.ok) return false;

  try {
    cc.finalize();
    cc.serializeToAssembler(isX86 ? X86Assembler(code) : A64Assembler(code));
  } on AssertionError {
    rethrow;
  } on StateError {
    rethrow;
  } on Object {
    // An instruction the assembler rejects (upstream's error handler).
    if (jitCompileRethrow) rethrow;
    return false;
  }
  return eh._err == AsmJitError.ok;
}

/// JIT pipeline runtime (`PipeDynamicRuntime`).
final class PipeDynamicRuntime extends PipeRuntime {
  /// JIT runtime (stores JIT functions).
  final JitRuntime _jitRuntime = JitRuntime();

  /// Function cache (caches JIT functions).
  final FunctionCache _functionCache = FunctionCache();

  /// Count of cached pipelines.
  int _pipelineCount = 0;

  /// CPU features to use (either detected or restricted by the user).
  CpuFeatures _cpuFeatures;

  /// Optimization flags.
  int _cpuHints;

  /// Maximum pixels at a time, 0 if no limit (debug).
  int _maxPixels = 0;

  /// Whether to turn on asmjit's logging feature.
  bool _loggerEnabled = false;

  /// Whether to emit correct stack frames to make debugging easier.
  /// Disabled by default, because it consumes one GP register, which is
  /// always useful.
  bool _emitStackFrames = false;

  PipeDynamicRuntime([int runtimeFlags = PipeRuntimeFlags.kNone])
      : _cpuFeatures = CpuFeatures.from(CpuInfo.host().features),
        _cpuHints = CpuInfo.host().hints {
    // Setup the `PipeRuntime` base.
    pipeRuntimeType = PipeRuntimeType.kJIT;
    this.runtimeFlags = runtimeFlags;
    runtimeSize = 0;

    // PipeDynamicRuntime destructor - callable from other places.
    destroyFunc = _blPipeGenRuntimeDestroy;

    // PipeDynamicRuntime interface - used by the rendering context and
    // `PipeProvider`.
    funcs.test = _blPipeGenRuntimeTest;
    funcs.get = _blPipeGenRuntimeGet;
  }

  /// `PipeDynamicRuntime::_global` (created on first use).
  static PipeDynamicRuntime get global => _global ??= PipeDynamicRuntime();
  static PipeDynamicRuntime? _global;

  /// Whether JIT pipelines can be generated and called on this host (an
  /// x86-64 or AArch64 host; the port calls pipelines with native copies of
  /// the pipeline data, see [JitPipelineCall]). Upstream builds without JIT
  /// support (`BL_BUILD_NO_JIT`) use the static runtime instead.
  static bool get isAvailable {
    if (!JitPipelineCall.isSupported) return false;
    final arch = Environment.host().arch;
    return arch == Arch.x64 || arch == Arch.aarch64;
  }

  /// The JIT runtime.
  JitRuntime get jitRuntime => _jitRuntime;

  /// The CPU features given to the compiler.
  CpuFeatures get cpuFeatures => _cpuFeatures;

  /// The CPU hints given to the compiler.
  int get cpuHints => _cpuHints;

  /// Count of cached pipelines.
  int get pipelineCount => _pipelineCount;

  /// Overrides the CPU features and hints (the port's hook to compile for a
  /// CPU profile; upstream sets `_cpu_features` / `_cpu_hints` directly).
  void setCpuFeatures(CpuFeatures features, int hints) {
    _cpuFeatures = CpuFeatures.from(features);
    _cpuHints = hints;
  }

  /// Restricts CPU features not provided in the given mask. This function is
  /// only used by isolated runtimes to setup the runtime. It should never be
  /// used after the runtime is in use.
  void _restrictFeatures(int mask) {
    if (!_jitRuntime.environment.arch.isX86Family) return;

    if ((mask & BLRuntimeCpuFeatures.kX86Avx512) == 0) {
      _cpuFeatures.remove(X86Feature.kAVX512_F);
      _cpuFeatures.remove(X86Feature.kAVX512_BW);
      _cpuFeatures.remove(X86Feature.kAVX512_DQ);
      _cpuFeatures.remove(X86Feature.kAVX512_CD);
      _cpuFeatures.remove(X86Feature.kAVX512_VL);

      if ((mask & BLRuntimeCpuFeatures.kX86Avx2) == 0) {
        _cpuFeatures.remove(X86Feature.kAVX2);
        _cpuFeatures.remove(X86Feature.kFMA);
        _cpuFeatures.remove(X86Feature.kF16C);
        _cpuFeatures.remove(X86Feature.kGFNI);
        _cpuFeatures.remove(X86Feature.kVPCLMULQDQ);
        if ((mask & BLRuntimeCpuFeatures.kX86Avx) == 0) {
          _cpuFeatures.remove(X86Feature.kAVX);
          if ((mask & BLRuntimeCpuFeatures.kX86Sse4_2) == 0) {
            _cpuFeatures.remove(X86Feature.kSSE4_2);
            if ((mask & BLRuntimeCpuFeatures.kX86Sse4_1) == 0) {
              _cpuFeatures.remove(X86Feature.kSSE4_1);
              if ((mask & BLRuntimeCpuFeatures.kX86Ssse3) == 0) {
                _cpuFeatures.remove(X86Feature.kSSSE3);
                if ((mask & BLRuntimeCpuFeatures.kX86Sse3) == 0) {
                  _cpuFeatures.remove(X86Feature.kSSE3);
                }
              }
            }
          }
        }
      }

      _cpuHints &= ~(CpuHints.kVecMaskedOps8 |
          CpuHints.kVecMaskedOps16 |
          CpuHints.kVecMaskedOps32 |
          CpuHints.kVecMaskedOps64 |
          CpuHints.kVecMaskedStore |
          CpuHints.kVecFastGather);
    }
  }

  /// `_restrict_features()` (public for isolated runtimes).
  void restrictFeatures(int mask) => _restrictFeatures(mask);

  int get maxPixels => _maxPixels;
  void setMaxPixelStep(int value) => _maxPixels = value;
  void setLoggerEnabled(bool value) => _loggerEnabled = value;

  /// `_compile_fill_func()`: the compiled pipeline of [signature], or null.
  JitFunction? _compileFillFunc(int signature) {
    final code = CodeHolder(env: _jitRuntime.environment);

    StringLogger? logger;
    if (_loggerEnabled) {
      logger = StringLogger();
      code.setLogger(logger);
    }

    if (!compileFillFuncCode(code, signature,
        features: _cpuFeatures,
        cpuHints: _cpuHints,
        emitStackFrames: _emitStackFrames)) {
      if (logger != null) print(logger.data());
      return null;
    }

    if (logger != null) {
      print(logger.data());
      print('[Pipeline size: ${code.codeSize} bytes]\n');
    }

    return _jitRuntime.add(code);
  }

  /// The compiled pipeline of [signature] (compiled and cached on first
  /// use), or null if it cannot be compiled.
  JitFunction? fillFunc(int signature) {
    var fillFunc = _functionCache.get(signature);
    if (fillFunc == null) {
      fillFunc = _compileFillFunc(signature);
      if (fillFunc == null) return null;
      _functionCache.put(signature, fillFunc);
      _pipelineCount++;
    }
    return fillFunc;
  }

  /// Releases all compiled pipelines.
  void dispose() => _jitRuntime.dispose();
}

void _blPipeGenRuntimeDestroy(PipeRuntime self) {
  (self as PipeDynamicRuntime).dispose();
}

int _blPipeGenRuntimeTest(PipeRuntime self_, int signature, DispatchData out,
    PipeLookupCache? cache) {
  final self = self_ as PipeDynamicRuntime;
  final fillFunc = self._functionCache.get(signature);

  // NOTE: This is not traced by bl_make_error() as this case is expected.
  if (fillFunc == null) return BLResultCode.kErrorNoEntry;

  out.init(_nativeFillFuncAdapter(fillFunc, signature));
  out.nativeFillFunc = fillFunc.address;
  out.nativeSignature = signature;
  cache?.store(signature, out);
  return BLResultCode.kSuccess;
}

int _blPipeGenRuntimeGet(PipeRuntime self_, int signature, DispatchData out,
    PipeLookupCache? cache) {
  final self = self_ as PipeDynamicRuntime;
  final fillFunc = self.fillFunc(signature);
  if (fillFunc == null) return BLResultCode.kErrorInvalidState;

  out.init(_nativeFillFuncAdapter(fillFunc, signature));
  out.nativeFillFunc = fillFunc.address;
  out.nativeSignature = signature;
  cache?.store(signature, out);
  return BLResultCode.kSuccess;
}

/// A [FillFunc] that runs the native pipeline [func] on the Dart pipeline
/// data (marshalled to native memory by [JitPipelineCall]).
FillFunc _nativeFillFuncAdapter(JitFunction func, int signature) =>
    (ContextData ctxData, FillData fillData, FetchData fetchData) =>
        JitPipelineCall.run(func, ctxData, fillData, fetchData, signature);
