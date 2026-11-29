// Port of blend2d/pixelops/funcs_p.h and funcs.cpp (`bl::PixelOps::Funcs`).
//
// Upstream selects the SSE2 / AVX2 `interpolate_prgb32()` on X86 hosts; the
// port always uses the generic functions (see interpolation.dart).

import 'dart:typed_data';

import '../core/gradient.dart' show BLGradientStop;
import '../core/runtime.dart' show BLRuntimeContext;
import 'interpolation.dart';

/// `interpolate_prgb32` / `interpolate_prgb64` signature (LUT, LUT size,
/// stops, stop count).
typedef PixelOpsInterpolateFunc = void Function(
    Uint32List dst, int dstSize, List<BLGradientStop> stops, int stopCount);

/// `bl::PixelOps::Funcs`.
final class PixelOpsFuncs {
  PixelOpsInterpolateFunc interpolatePrgb32 = interpolatePrgb32Generic;
  PixelOpsInterpolateFunc interpolatePrgb64 = interpolatePrgb64Generic;
}

/// `bl::PixelOps::Interpolation::interpolate_prgb32` as a tear-off.
const PixelOpsInterpolateFunc interpolatePrgb32Generic = interpolatePrgb32;

/// `bl::PixelOps::Interpolation::interpolate_prgb64` as a tear-off.
const PixelOpsInterpolateFunc interpolatePrgb64Generic = interpolatePrgb64;

/// `bl::PixelOps::funcs`.
final PixelOpsFuncs pixelOpsFuncs = PixelOpsFuncs();

/// `bl_pixel_ops_rt_init()`.
void blPixelOpsRtInit(BLRuntimeContext rt) {
  pixelOpsFuncs.interpolatePrgb32 = interpolatePrgb32Generic;
  pixelOpsFuncs.interpolatePrgb64 = interpolatePrgb64Generic;
}
