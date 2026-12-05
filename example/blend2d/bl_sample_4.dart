// Port of blend2d-testing/samples/bl_sample_4.cpp. Reads Leaves.jpeg from
// the working directory and writes bl_sample_4.png into it:
//
//   cd example/blend2d/resources && dart run ../bl_sample_4.dart
//
// [createInfo] is a hook of the port, see bl_sample_1.dart.
import 'dart:io';

import 'package:asmjit/blend2d.dart';

int blSample4([BLContextCreateInfo? createInfo]) {
  final BLImage img = BLImage.withSize(480, 480, BLFormat.kPRGB32);
  final BLContext ctx = BLContext.forImage(img, createInfo);

  ctx.clearAll();

  // Read an image from file.
  final BLImage texture = BLImage();
  final BLResult err = texture.readFromFile('Leaves.jpeg');

  if (err != BLResultCode.kSuccess) {
    stdout.write('Failed to load a texture (err=$err)\n');
    return 1;
  }

  // Rotate by 45 degrees about a point at [240, 240].
  ctx.rotate(0.785398, 240.0, 240.0);

  // Create a pattern and use it to fill a round rect.
  final BLPattern pattern = BLPattern.withImage(texture);
  ctx.fillRoundRect(
      BLRoundRect.withRadius(50.0, 50.0, 380.0, 380.0, 80.5), pattern);

  ctx.end();

  img.writeToFile('bl_sample_4.png');
  return 0;
}

void main() {
  exitCode = blSample4();
}
