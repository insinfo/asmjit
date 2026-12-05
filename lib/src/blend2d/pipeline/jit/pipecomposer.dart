// Port of blend2d/pipeline/jit/pipecomposer_p.h and pipecomposer.cpp.

part of 'jit.dart';

/// Pipeline composer (`PipeComposer`).
///
/// The purpose of pipeline composer is to create pipeline parts and to
/// compose them together. This functionality was initially part of
/// [PipeCompiler], but it was moved out to make pipeline compiler only focus
/// on compiling and composer only focus on combining multiple parts
/// together. (Upstream allocates the parts in the builder's arena; the port
/// lets the garbage collector own them.)
final class PipeComposer {
  final PipeCompiler _pc;

  PipeComposer(this._pc);

  FillPart? newFillPart(
      int fillType, FetchPart dstPart, CompOpPart compOpPart) {
    if (fillType == FillType.kBoxA) {
      return FillBoxAPart(_pc, dstPart as FetchPixelPtrPart, compOpPart);
    }

    if (fillType == FillType.kMask) {
      return FillMaskPart(_pc, dstPart as FetchPixelPtrPart, compOpPart);
    }

    if (fillType == FillType.kAnalytic) {
      return FillAnalyticPart(_pc, dstPart as FetchPixelPtrPart, compOpPart);
    }

    return null;
  }

  FetchPart? newFetchPart(int fetchType, int format) {
    if (fetchType == FetchType.kSolid) {
      return FetchSolidPart(_pc, format);
    }

    if (fetchType >= FetchType.kGradientLinearFirst &&
        fetchType <= FetchType.kGradientLinearLast) {
      return FetchLinearGradientPart(_pc, fetchType, format);
    }

    if (fetchType >= FetchType.kGradientRadialFirst &&
        fetchType <= FetchType.kGradientRadialLast) {
      return FetchRadialGradientPart(_pc, fetchType, format);
    }

    if (fetchType >= FetchType.kGradientConicFirst &&
        fetchType <= FetchType.kGradientConicLast) {
      return FetchConicGradientPart(_pc, fetchType, format);
    }

    if (fetchType >= FetchType.kPatternSimpleFirst &&
        fetchType <= FetchType.kPatternSimpleLast) {
      return FetchSimplePatternPart(_pc, fetchType, format);
    }

    if (fetchType >= FetchType.kPatternAffineFirst &&
        fetchType <= FetchType.kPatternAffineLast) {
      return FetchAffinePatternPart(_pc, fetchType, format);
    }

    if (fetchType == FetchType.kPixelPtr) {
      return FetchPixelPtrPart(_pc, fetchType, format);
    }

    return null;
  }

  CompOpPart newCompOpPart(int compOp, FetchPart dstPart, FetchPart srcPart) =>
      CompOpPart(_pc, compOp, dstPart, srcPart);
}
