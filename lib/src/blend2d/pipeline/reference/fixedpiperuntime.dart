// Port of blend2d/pipeline/reference/fixedpiperuntime_p.h and
// fixedpiperuntime.cpp (`PipeStaticRuntime`, the reference pipeline
// runtime).
//
// Upstream builds constexpr tables of fill functions (one template
// instantiation per destination format, composition operator, source
// format, fill type and fetch type; `nullptr` where `CompOpValid` fails).
// The port creates the same functions on first use (each binds its own
// compositor and fetcher) and caches them per table slot.

import '../../core/api.dart' show blMakeError;
import '../../core/compop.dart';
import '../../core/compopinfo.dart';
import '../../core/format.dart';
import '../../core/result.dart';
import '../../core/runtime.dart' show BLRuntimeContext;
import '../pipedefs.dart';
import '../piperuntime.dart';
import 'compopgeneric.dart';
import 'fetchgeneric.dart';
import 'fillgeneric.dart';

/// `CompOpValid<kCompOp, kDstFormat, kSrcFormat, kFetchType>::kValid`.
bool _compOpValid(int compOp, int dstFormat, int srcFormat, int fetchType) {
  final CompOpSimplifyInfo info =
      CompOpSimplifyInfoImpl.simplify(compOp, dstFormat, srcFormat);
  final bool compOpChanged = info.compOp != compOp;
  final bool fetchTypeChanged =
      fetchType != FetchType.kSolid && info.solidId != CompOpSolidId.kNone;
  return !compOpChanged && !fetchTypeChanged;
}

/// The fill functions created so far (key: [_slotKey]); `null` values are
/// table slots that upstream fills with `nullptr`.
final Map<int, FillFunc?> _fillFuncs = <int, FillFunc?>{};

int _slotKey(int dstFormat, int compOp, int srcFormat, int fillType,
        int fetchType) =>
    (((dstFormat * 64 + compOp) * 16 + srcFormat) * 4 + fillType) * 32 +
    fetchType;

/// `get_fill_solid_func()`, `get_fill_pattern_func()` and
/// `get_fill_gradient_func()` for [dstFormat] (`kPRGB32` or `kA8`, the
/// table's `kDstFormat`).
FillFunc? _getFillFunc(
    int dstFormat, int compOp, int srcFormat, int fillType, int fetchType) {
  final int key = _slotKey(dstFormat, compOp, srcFormat, fillType, fetchType);
  if (_fillFuncs.containsKey(key)) return _fillFuncs[key];

  final bool a8 = dstFormat == FormatExt.kA8;
  FillFunc? func;

  if (fetchType == FetchType.kSolid) {
    func = makeFillFunc(fillType, createCompOp(compOp, a8, FetchSolid()));
  } else if (fetchType >= FetchType.kPatternAnyFirst &&
      fetchType <= FetchType.kPatternAnyLast) {
    if (_compOpValid(compOp, dstFormat, srcFormat, fetchType)) {
      func = makeFillFunc(fillType,
          createCompOp(compOp, a8, createFetchPattern(fetchType, srcFormat)!));
    }
  } else {
    if (_compOpValid(compOp, dstFormat, FormatExt.kPRGB32, fetchType)) {
      func = makeFillFunc(
          fillType, createCompOp(compOp, a8, createFetchGradient(fetchType)!));
    }
  }

  _fillFuncs[key] = func;
  return func;
}

/// `bl_pipe_gen_runtime_get()`.
BLResult _blPipeGenRuntimeGet(PipeRuntime self, int signature,
    DispatchData dispatchData, PipeLookupCache? cache) {
  final Signature s = Signature(signature);
  final int compOp = s.compOp;
  final int fetchType = s.fetchType;
  final int fillType = s.fillType;

  FillFunc? fillFunc;
  const FetchFunc? fetchFunc = null;

  // `fill_type_idx = fill_type - 1` must index a table of 3 entries.
  final bool fillTypeValid =
      fillType >= FillType.kBoxA && fillType <= FillType.kAnalytic;

  if (fillTypeValid &&
      (compOp == CompOpExt.kSrcCopy || compOp == CompOpExt.kSrcOver)) {
    switch (s.dstFormat) {
      case FormatExt.kPRGB32:
      case FormatExt.kXRGB32:
        if (fetchType == FetchType.kSolid) {
          fillFunc = _getFillFunc(
              FormatExt.kPRGB32, compOp, FormatExt.kNone, fillType, fetchType);
        } else if (fetchType >= FetchType.kPatternAnyFirst &&
            fetchType <= FetchType.kPatternAnyLast) {
          switch (s.srcFormat) {
            case FormatExt.kPRGB32:
            case FormatExt.kXRGB32:
            case FormatExt.kA8:
              fillFunc = _getFillFunc(
                  FormatExt.kPRGB32, compOp, s.srcFormat, fillType, fetchType);
            default:
              break;
          }
        } else if (fetchType >= FetchType.kGradientAnyFirst &&
            fetchType <= FetchType.kGradientAnyLast) {
          fillFunc = _getFillFunc(
              FormatExt.kPRGB32, compOp, FormatExt.kNone, fillType, fetchType);
        }

      case FormatExt.kA8:
        if (fetchType == FetchType.kSolid) {
          fillFunc = _getFillFunc(
              FormatExt.kA8, compOp, FormatExt.kNone, fillType, fetchType);
        } else if (fetchType >= FetchType.kPatternAnyFirst &&
            fetchType <= FetchType.kPatternAnyLast) {
          switch (s.srcFormat) {
            case FormatExt.kPRGB32:
            case FormatExt.kA8:
              fillFunc = _getFillFunc(
                  FormatExt.kA8, compOp, s.srcFormat, fillType, fetchType);
            default:
              break;
          }
        } else if (fetchType >= FetchType.kGradientAnyFirst &&
            fetchType <= FetchType.kGradientAnyLast) {
          fillFunc = _getFillFunc(
              FormatExt.kA8, compOp, FormatExt.kNone, fillType, fetchType);
        }

      default:
        break;
    }
  }

  if (fillFunc == null) return blMakeError(BLResultCode.kErrorNotImplemented);

  dispatchData.init(fillFunc, fetchFunc);

  if (cache != null) cache.store(signature, dispatchData);

  return BLResultCode.kSuccess;
}

/// `bl::Pipeline::PipeStaticRuntime` - static pipeline runtime (a runtime
/// without JIT capability).
final class PipeStaticRuntime extends PipeRuntime {
  PipeStaticRuntime() {
    // Setup the `PipeRuntime` base.
    pipeRuntimeType = PipeRuntimeType.kStatic;
    runtimeFlags = PipeRuntimeFlags.kNone;
    runtimeSize = 0;

    // PipeStaticRuntime destructor - never called.
    destroyFunc = null;

    // PipeStaticRuntime interface - used by the rendering context and
    // `PipeProvider`.
    funcs.test = _blPipeGenRuntimeGet;
    funcs.get = _blPipeGenRuntimeGet;
  }

  /// `PipeStaticRuntime::_global`.
  static final PipeStaticRuntime global = PipeStaticRuntime();
}

/// `bl_static_pipeline_rt_init()`.
void blStaticPipelineRtInit(BLRuntimeContext rt) {
  PipeStaticRuntime.global;
}
