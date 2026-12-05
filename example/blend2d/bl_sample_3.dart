// Port of blend2d-testing/samples/bl_sample_3.cpp. Reads Leaves.jpeg from
// the working directory and writes bl_sample_3.png into it:
//
//   cd example/blend2d/resources && dart run ../bl_sample_3.dart
//
// [createInfo] is a hook of the port, see bl_sample_1.dart.
import 'dart:io';

import 'package:asmjit/blend2d.dart';

int blSample3([BLContextCreateInfo? createInfo]) {
  final BLImage img = BLImage.withSize(480, 480, BLFormat.kPRGB32);
  final BLContext ctx = BLContext.forImage(img, createInfo);

  ctx.clearAll();

  // Read an image from file.
  final BLImage texture = BLImage();
  final BLResult err = texture.readFromFile('Leaves.jpeg');

  // Handle a possible error.
  if (err != BLResultCode.kSuccess) {
    stdout.write('Failed to load a texture (err=$err)\n');
    return 1;
  }

  // Create a pattern and use it to fill a rounded-rect.
  // By default a repeat extend mode is used, but it can
  // be configured to use more extend modes
  final BLPattern pattern = BLPattern.withImage(texture);
  ctx.fillRoundRect(
      BLRoundRect.withRadius(40.0, 40.0, 400.0, 400.0, 45.5), pattern);

  ctx.end();

  img.writeToFile('bl_sample_3.png');
  return 0;
}

void main() {
  exitCode = blSample3();
}
