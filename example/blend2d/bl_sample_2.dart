// Port of blend2d-testing/samples/bl_sample_2.cpp. Writes bl_sample_2.png
// into the working directory:
//
//   dart run example/blend2d/bl_sample_2.dart
//
// [createInfo] is a hook of the port, see bl_sample_1.dart.
import 'dart:io';

import 'package:asmjit/blend2d.dart';

int blSample2([BLContextCreateInfo? createInfo]) {
  final BLImage img = BLImage.withSize(480, 480, BLFormat.kPRGB32);
  final BLContext ctx = BLContext.forImage(img, createInfo);

  ctx.clearAll();

  // Coordinates can be specified now or changed
  // later via BLGradient accessors.
  final BLGradient linear =
      BLGradient.linear(BLLinearGradientValues(0, 0, 0, 480));

  // Color stops can be added in any order.
  linear.addStopRgba32(0.0, BLRgba32(0xFFFFFFFF));
  linear.addStopRgba32(0.5, BLRgba32(0xFF5FAFDF));
  linear.addStopRgba32(1.0, BLRgba32(0xFF2F5FDF));

  // `set_fill_style()` can be used for both colors
  // and styles. Alternatively, a color or style
  // can be passed explicitly to a render function.
  ctx.setFillStyle(linear);

  // Rounded rect will be filled with the linear
  // gradient.
  ctx.fillRoundRect(BLRoundRect.withRadius(40.0, 40.0, 400.0, 400.0, 45.5));
  ctx.end();

  img.writeToFile('bl_sample_2.png');
  return 0;
}

void main() {
  exitCode = blSample2();
}
