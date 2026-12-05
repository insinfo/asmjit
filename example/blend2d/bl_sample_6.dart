// Port of blend2d-testing/samples/bl_sample_6.cpp. Writes bl_sample_6.png
// into the working directory:
//
//   dart run example/blend2d/bl_sample_6.dart
//
// [createInfo] is a hook of the port, see bl_sample_1.dart.
import 'dart:io';

import 'package:asmjit/blend2d.dart';

int blSample6([BLContextCreateInfo? createInfo]) {
  final BLImage img = BLImage.withSize(480, 480, BLFormat.kPRGB32);
  final BLContext ctx = BLContext.forImage(img, createInfo);

  ctx.clearAll();

  final BLGradient linear =
      BLGradient.linear(BLLinearGradientValues(0, 0, 0, 480));
  linear.addStopRgba32(0.0, BLRgba32(0xFFFFFFFF));
  linear.addStopRgba32(0.5, BLRgba32(0xFFFF1F7F));
  linear.addStopRgba32(1.0, BLRgba32(0xFF1F7FFF));

  final BLPath path = BLPath();
  path.moveTo(119, 49);
  path.cubicTo(259, 29, 99, 279, 275, 267);
  path.cubicTo(537, 245, 300, -170, 274, 430);

  // Use 'setStrokeXXX' to change stroke options.
  ctx.setStrokeWidth(15);
  ctx.setStrokeStartCap(BLStrokeCap.kRound);
  ctx.setStrokeEndCap(BLStrokeCap.kButt);

  ctx.strokePath(path, linear);

  ctx.end();

  img.writeToFile('bl_sample_6.png');
  return 0;
}

void main() {
  exitCode = blSample6();
}
