// Port of blend2d/pipeline/jit/pipefunction_p.h and pipefunction.cpp.

part of 'jit.dart';

/// `PipeFunction`.
final class PipeFunction {
  /// Holds `ctx_data` argument.
  late BaseReg _ctxData;

  /// Holds `fill_data` argument.
  late BaseReg _fillData;

  /// Holds `fetch_data` argument.
  late BaseReg _fetchData;

  PipeFunction();

  /// Returns `ctx_data` arguments of the pipeline function.
  BaseReg get ctxData => _ctxData;

  /// Returns `fill_data` arguments of the pipeline function.
  BaseReg get fillData => _fillData;

  /// Returns `fetch_data` arguments of the pipeline function.
  BaseReg get fetchData => _fetchData;

  /// Prepares all parts of the pipeline and configures the pipeline compiler
  /// for agreed simd width.
  void prepare(PipeCompiler pc, PipePart root) {
    // Initialize SIMD width and everything that relies on it.
    var vw = pc.maxVecWidthFromCpuFeatures();

    // NOTE 1: It depends on parts which SIMD width will be used by the
    // pipeline. We set the maximum SIMD width available for this host CPU,
    // but if any part doesn't support such width it will end up lower. For
    // example it's possible that the pipeline would use only 128-bit SIMD
    // width even when the CPU has support for AVX-512.

    root.forEachPart((part) {
      vw = VecWidth.values[math.min(vw.id, part.maxVecWidthSupported.id)];
    });

    pc.initVecWidth(vw);

    // Prepare all parts (the flag marks all visited parts).
    root.forEachPartAndMark(PipePartFlags.kPrepareDone, (part) {
      part.preparePart();
    });
  }

  void beginFunction(PipeCompiler pc) {
    final func = pc.addFunc(FuncSignature.build(
        [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr],
        TypeId.void_,
        CallConvId.cdecl));

    pc._funcEnd = func.endNode!.prev;

    _ctxData = pc.newGpz('ctx_data');
    _fillData = pc.newGpz('fill_data');
    _fetchData = pc.newGpz('fetch_data');

    pc.setArg(0, _ctxData);
    pc.setArg(1, _fillData);
    pc.setArg(2, _fetchData);
  }

  void endFunction(PipeCompiler pc) {
    pc.endFunc();
  }
}
