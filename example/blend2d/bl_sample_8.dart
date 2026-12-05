// Port of blend2d-testing/samples/bl_sample_8.cpp. Reads
// ABeeZee-Regular.ttf from the working directory and writes bl_sample_8.png
// into it:
//
//   cd example/blend2d/resources && dart run ../bl_sample_8.dart
//
// [createInfo] is a hook of the port, see bl_sample_1.dart.
import 'dart:io';

import 'package:asmjit/blend2d.dart';
import 'package:asmjit/src/blend2d/support/math.dart' show Math;

int blSample8([BLContextCreateInfo? createInfo]) {
  final BLImage img = BLImage.withSize(480, 480, BLFormat.kPRGB32);
  final BLContext ctx = BLContext.forImage(img, createInfo);

  const String fontName = 'ABeeZee-Regular.ttf';
  String? str = 'Hello Blend2D!\n'
      "I'm a simple multiline text example\n"
      'that uses GlyphBuffer and GlyphRun!';
  final BLRgba32 color = BLRgba32(0xFFFFFFFF);

  final BLFontFace face = BLFontFace();
  final BLResult result = face.createFromFile(fontName);
  if (result != BLResultCode.kSuccess) {
    stdout.write('Failed to load a face (err=$result)\n');
    return 1;
  }

  final BLFont font = BLFont();
  font.createFromFace(face, 20.0);

  final BLGlyphBuffer gb = BLGlyphBuffer();
  final BLTextMetrics tm = BLTextMetrics();
  final BLFontMetrics fm = font.metrics;
  double y = 190.0 + fm.ascent;

  ctx.clearAll();
  do {
    final int nl = str!.indexOf('\n');
    gb.setUtf8Text(nl >= 0 ? str.substring(0, nl) : str);
    font.shape(gb);
    font.getTextMetrics(gb, tm);

    final double x = tm.boundingBox.x1 - tm.boundingBox.x0;
    ctx.fillGlyphRun(BLPoint((480.0 - x) / 2, y), font, gb.glyphRun, color);

    // `fm.ascent + fm.descent + fm.line_gap` is a float expression.
    y += Math.f32(Math.f32(fm.ascent + fm.descent) + fm.lineGap);
    str = nl >= 0 ? str.substring(nl + 1) : null;
  } while (str != null);
  ctx.end();

  img.writeToFile('bl_sample_8.png');
  return 0;
}

void main() {
  exitCode = blSample8();
}
