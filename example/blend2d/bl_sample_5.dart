// Port of blend2d-testing/samples/bl_sample_5.cpp. Writes bl_sample_5.png
// into the working directory:
//
//   dart run example/blend2d/bl_sample_5.dart
//
// [createInfo] is a hook of the port, see bl_sample_1.dart. Without JIT
// pipelines BL_COMP_OP_DIFFERENCE isn't implemented (the reference pipelines
// only have SrcCopy, SrcOver and Plus), like upstream built without JIT.
import 'dart:io';

import 'package:asmjit/blend2d.dart';

int blSample5([BLContextCreateInfo? createInfo]) {
  final BLImage img = BLImage.withSize(480, 480, BLFormat.kPRGB32);
  final BLContext ctx = BLContext.forImage(img, createInfo);

  ctx.clearAll();

  // First shape filled with a radial gradient.
  // By default, SRC_OVER composition is used.
  final BLGradient radial =
      BLGradient.radial(BLRadialGradientValues(180, 180, 180, 180, 180));
  radial.addStopRgba32(0.0, BLRgba32(0xFFFFFFFF));
  radial.addStopRgba32(1.0, BLRgba32(0xFFFF6F3F));
  ctx.fillCircle(BLCircle(180, 180, 160), radial);

  // Second shape filled with a linear gradient.
  final BLGradient linear =
      BLGradient.linear(BLLinearGradientValues(195, 195, 470, 470));
  linear.addStopRgba32(0.0, BLRgba32(0xFFFFFFFF));
  linear.addStopRgba32(1.0, BLRgba32(0xFF3F9FFF));

  // Use 'set_comp_op()' to change a composition operator.
  ctx.setCompOp(BLCompOp.kDifference);
  ctx.fillRoundRect(BLRoundRect.withRadius(195, 195, 270, 270, 25), linear);

  ctx.end();

  img.writeToFile('bl_sample_5.png');
  return 0;
}

void main() {
  exitCode = blSample5();
}
