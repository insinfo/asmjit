// Port of blend2d-testing/samples/bl_sample_capi.c (bl_sample_5 written
// with the C API, the port's `bl*()` functions). Writes bl_sample_capi.png
// into the working directory:
//
//   dart run example/blend2d/bl_sample_capi.dart
//
// The `BL*Core` structs are the port's objects, created default-initialized
// and then initialized by the `bl*InitAs()` functions like upstream's
// uninitialized cores. [createInfo] is a hook of the port (upstream passes
// NULL), see bl_sample_1.dart.
import 'dart:io';

import 'package:asmjit/blend2d.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart'
    show blGradientAddStopRgba32, blGradientDestroy, blGradientInitAs;

int blSampleCapi([BLContextCreateInfo? createInfo]) {
  BLResult r;
  final BLImage img = BLImage();
  final BLContext ctx = BLContext();

  r = blImageInitAs(img, 480, 480, BLFormat.kPRGB32);
  if (r != BLResultCode.kSuccess) return 1;

  r = blContextInitAs(ctx, img, createInfo);
  if (r != BLResultCode.kSuccess) {
    // Image has been already created, so destroy it.
    blImageDestroy(img);
    return 1;
  }

  blContextClearAll(ctx);

  // First shape filled with a radial gradient.
  // By default, SRC_OVER composition is used.
  final BLGradient radial = BLGradient();
  final BLRadialGradientValues radialValues =
      BLRadialGradientValues(180, 180, 180, 180, 180, 0);

  blGradientInitAs(radial, BLGradientType.kRadial, radialValues.toList(),
      BLExtendMode.kPad, null, 0, null);
  blGradientAddStopRgba32(radial, 0.0, 0xFFFFFFFF);
  blGradientAddStopRgba32(radial, 1.0, 0xFFFF6F3F);

  final BLCircle circle = BLCircle(180, 180, 160);
  blContextFillGeometryExt(ctx, BLGeometryType.kCircle, circle, radial);

  // Unused styles must be destroyed.
  blGradientDestroy(radial);

  // Second shape filled with a linear gradient.
  final BLGradient linear = BLGradient();
  final BLLinearGradientValues linearValues =
      BLLinearGradientValues(195, 195, 470, 470);

  blGradientInitAs(linear, BLGradientType.kLinear, linearValues.toList(),
      BLExtendMode.kPad, null, 0, null);
  blGradientAddStopRgba32(linear, 0.0, 0xFFFFFFFF);
  blGradientAddStopRgba32(linear, 1.0, 0xFF3F9FFF);

  // Use 'bl_context_set_comp_op()' to change a composition operator.
  blContextSetCompOp(ctx, BLCompOp.kDifference);

  final BLRoundRect roundRect = BLRoundRect(195, 195, 270, 270, 25, 25);
  blContextFillGeometryExt(ctx, BLGeometryType.kRoundRect, roundRect, linear);

  // Unused styles must be destroyed.
  blGradientDestroy(linear);

  // Finalize the rendering and destroy the rendering context.
  blContextDestroy(ctx);

  // An example of querying a codec from Blend2D internal codecs.
  final BLImageCodecCore codec = BLImageCodecCore();
  blImageCodecInitByName(codec, 'PNG', null);
  blImageWriteToFile(img, 'bl_sample_capi.png', codec);
  blImageCodecDestroy(codec);

  blImageDestroy(img);
  return 0;
}

void main() {
  exitCode = blSampleCapi();
}
