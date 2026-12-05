// Port of blend2d-testing/samples/bl_sample_1.cpp. Writes bl_sample_1.png
// into the working directory:
//
//   dart run example/blend2d/bl_sample_1.dart
//
// [createInfo] is a hook of the port (upstream's `BLContext ctx(img)` takes
// none): test/blend2d/samples_test.dart renders the samples without JIT
// pipelines too, like upstream built with BLEND2D_NO_JIT.
import 'dart:io';

import 'package:asmjit/blend2d.dart';

int blSample1([BLContextCreateInfo? createInfo]) {
  // Use constructor or `create()` function to
  // allocate a new image data of the required
  // format.
  final BLImage img = BLImage.withSize(480, 480, BLFormat.kPRGB32);

  // Attach a rendering context into `img`.
  final BLContext ctx = BLContext.forImage(img, createInfo);

  // Clearing the image would make it transparent.
  ctx.clearAll();

  // Create a path having cubic curves.
  final BLPath path = BLPath();
  path.moveTo(26, 31);
  path.cubicTo(642, 132, 587, -136, 25, 464);
  path.cubicTo(882, 404, 144, 267, 27, 31);

  // Fill a path with opaque white - 0xAARRGGBB.
  ctx.fillPath(path, BLRgba32(0xFFFFFFFF));

  // Detach the rendering context from `img`.
  ctx.end();

  // Let's use some built-in codecs provided by Blend2D.
  img.writeToFile('bl_sample_1.png');

  return 0;
}

void main() {
  exitCode = blSample1();
}
