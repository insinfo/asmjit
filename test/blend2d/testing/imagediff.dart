// Port of blend2d-testing/commons/imagediff.h (ImageUtils::diff_info() and
// ImageUtils::diff_image()).
library;

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/result.dart';

final class DiffInfo {
  int maxDiff = 0;
  int cumulativeDiff = 0;
}

int _max4(int a, int b, int c, int d) {
  int m = a;
  if (m < b) m = b;
  if (m < c) m = c;
  if (m < d) m = d;
  return m;
}

/// `ImageUtils::diff_info()`.
DiffInfo diffInfo(BLImage aImage, BLImage bImage) {
  final DiffInfo info = DiffInfo();
  final BLImageData aData = BLImageData();
  final BLImageData bData = BLImageData();

  // Used in case of error (image size/format doesn't match).
  info.maxDiff = 0xFFFFFFFF;

  if (aImage.size != bImage.size) return info;

  final int w = aImage.width;
  final int h = aImage.height;

  if (aImage.getData(aData) != BLResultCode.kSuccess) return info;
  if (bImage.getData(bData) != BLResultCode.kSuccess) return info;

  if (aData.format != bData.format) {
    if ((aData.format == BLFormat.kXRGB32 &&
            bData.format == BLFormat.kPRGB32) ||
        (aData.format == BLFormat.kPRGB32 &&
            bData.format == BLFormat.kXRGB32)) {
      // Pass: We would convert between these two formats on the fly.
    } else {
      return info;
    }
  }

  final int aStride = aData.stride;
  final int bStride = bData.stride;
  final Uint8List aPixels = aData.pixelData!;
  final Uint8List bPixels = bData.pixelData!;
  int aLine = aData.pixelOffset;
  int bLine = bData.pixelOffset;

  info.maxDiff = 0;

  switch (aData.format) {
    case BLFormat.kXRGB32:
    case BLFormat.kPRGB32:
      final int aMask = aData.format == BLFormat.kXRGB32 ? 0xFF000000 : 0x0;
      final int bMask = bData.format == BLFormat.kXRGB32 ? 0xFF000000 : 0x0;
      final ByteData aView = ByteData.sublistView(aPixels);
      final ByteData bView = ByteData.sublistView(bPixels);

      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final int aVal =
              aView.getUint32(aLine + x * 4, Endian.little) | aMask;
          final int bVal =
              bView.getUint32(bLine + x * 4, Endian.little) | bMask;

          if (aVal != bVal) {
            final int aDiff =
                (((aVal >>> 24) & 0xFF) - ((bVal >>> 24) & 0xFF)).abs();
            final int rDiff =
                (((aVal >>> 16) & 0xFF) - ((bVal >>> 16) & 0xFF)).abs();
            final int gDiff =
                (((aVal >>> 8) & 0xFF) - ((bVal >>> 8) & 0xFF)).abs();
            final int bDiff = ((aVal & 0xFF) - (bVal & 0xFF)).abs();
            final int maxDiff = _max4(aDiff, rDiff, gDiff, bDiff);

            if (info.maxDiff < maxDiff) info.maxDiff = maxDiff;
            info.cumulativeDiff += maxDiff;
          }
        }

        aLine += aStride;
        bLine += bStride;
      }

    case BLFormat.kA8:
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final int aVal = aPixels[aLine + x];
          final int bVal = bPixels[bLine + x];
          final int diff = (aVal - bVal).abs();

          if (info.maxDiff < diff) info.maxDiff = diff;
          info.cumulativeDiff += diff;
        }

        aLine += aStride;
        bLine += bStride;
      }

    default:
      info.maxDiff = 0xFFFFFFFF;
  }

  return info;
}

int _colorFromDiff(int diff) {
  const List<int> lowDiff = [
    0xFF000000,
    0xFF0000A0,
    0xFF0000C0,
    0xFF0000FF,
    0xFF0040A0
  ];

  if (diff <= 4) {
    return lowDiff[diff];
  } else if (diff <= 16) {
    return (0xFF000000 + ((diff * 16 - 1) << 8)) & 0xFFFFFFFF;
  } else {
    return (0xFF000000 + ((127 + diff ~/ 2) << 16)) & 0xFFFFFFFF;
  }
}

/// `ImageUtils::diff_image()`.
BLImage diffImage(BLImage aImage, BLImage bImage) {
  final BLImage result = BLImage();
  final BLImageData rData = BLImageData();
  final BLImageData aData = BLImageData();
  final BLImageData bData = BLImageData();

  if (aImage.size != bImage.size) return result;

  final int w = aImage.width;
  final int h = aImage.height;

  if (aImage.getData(aData) != BLResultCode.kSuccess) return result;
  if (bImage.getData(bData) != BLResultCode.kSuccess) return result;
  if (aData.format != bData.format) return result;
  if (result.create(w, h, BLFormat.kXRGB32) != BLResultCode.kSuccess) {
    return result;
  }
  if (result.makeMutable(rData) != BLResultCode.kSuccess) return result;

  final int dStride = rData.stride;
  final int aStride = aData.stride;
  final int bStride = bData.stride;

  final ByteData dView = ByteData.sublistView(rData.pixelData!);
  final Uint8List aPixels = aData.pixelData!;
  final Uint8List bPixels = bData.pixelData!;
  int dLine = rData.pixelOffset;
  int aLine = aData.pixelOffset;
  int bLine = bData.pixelOffset;

  switch (aData.format) {
    case BLFormat.kPRGB32:
    case BLFormat.kXRGB32:
      final ByteData aView = ByteData.sublistView(aPixels);
      final ByteData bView = ByteData.sublistView(bPixels);
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final int aVal = aView.getUint32(aLine + x * 4, Endian.little);
          final int bVal = bView.getUint32(bLine + x * 4, Endian.little);
          // `uint32_t(bl_abs(int(a_val) - int(b_val)))`: the 32-bit values
          // are converted to `int` (signed) before subtracting.
          final int diff =
              (aVal.toSigned(32) - bVal.toSigned(32)).toSigned(32).abs() &
                  0xFFFFFFFF;

          final int color = _colorFromDiff(diff);
          dView.setUint32(dLine + x * 4, color, Endian.little);
        }

        dLine += dStride;
        aLine += aStride;
        bLine += bStride;
      }

    case BLFormat.kA8:
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final int aVal = aPixels[aLine + x];
          final int bVal = bPixels[bLine + x];
          final int aDiff =
              (((aVal >>> 24) & 0xFF) - ((bVal >>> 24) & 0xFF)).abs();
          final int rDiff =
              (((aVal >>> 16) & 0xFF) - ((bVal >>> 16) & 0xFF)).abs();
          final int gDiff =
              (((aVal >>> 8) & 0xFF) - ((bVal >>> 8) & 0xFF)).abs();
          final int bDiff = ((aVal & 0xFF) - (bVal & 0xFF)).abs();

          final int color = _colorFromDiff(_max4(aDiff, rDiff, gDiff, bDiff));
          dView.setUint32(dLine + x * 4, color, Endian.little);
        }

        dLine += dStride;
        aLine += aStride;
        bLine += bStride;
      }

    default:
      result.reset();
  }

  return result;
}
