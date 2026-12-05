// Port of blend2d-testing/samples/bl_sample_7.cpp. Reads
// ABeeZee-Regular.ttf from the working directory and writes bl_sample_7.png
// into it:
//
//   cd example/blend2d/resources && dart run ../bl_sample_7.dart
//
// [createInfo] is a hook of the port, see bl_sample_1.dart.
import 'dart:io';

import 'package:asmjit/blend2d.dart';

int blSample7([BLContextCreateInfo? createInfo]) {
  final BLImage img = BLImage.withSize(480, 480, BLFormat.kPRGB32);
  final BLContext ctx = BLContext.forImage(img, createInfo);

  const String fontName = 'ABeeZee-Regular.ttf';
  const String regularText = 'Hello Blend2D!';
  const String rotatedText = 'Rotated Text';

  ctx.clearAll();

  // Load font-face and handle a possible error.
  final BLFontFace face = BLFontFace();
  final BLResult result = face.createFromFile(fontName);
  if (result != BLResultCode.kSuccess) {
    stdout.write('Failed to load a font (err=$result)\n');
    return 1;
  }

  final BLFont font = BLFont();
  font.createFromFace(face, 50.0);

  ctx.setFillStyle(BLRgba32(0xFFFFFFFF));
  ctx.fillUtf8Text(BLPoint(60, 80), font, regularText);

  ctx.rotate(0.785398);
  ctx.fillUtf8Text(BLPoint(250, 80), font, rotatedText);

  ctx.end();

  img.writeToFile('bl_sample_7.png');
  return 0;
}

void main() {
  exitCode = blSample7();
}
