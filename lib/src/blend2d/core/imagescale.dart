// Port of blend2d/core/imagescale_p.h and imagescale.cpp
// (`bl::ImageScaleContext`).
//
// `bl_image_scale_vert_bytes()` (A8 vertical pass) processes the scanline
// in unaligned head bytes, 8-byte (bound) / 4-byte (unbound) SWAR groups and
// tail bytes; each byte gets the same value in every path, so the port
// computes it byte by byte. Deviation: upstream computes the head length as
// `8 - (dst & 7)` without limiting it to the scanline width, so a narrow
// destination scanline that doesn't start at an 8-byte aligned address
// underflows the remaining count (see pixels_dump.cpp, case
// `scale_a8_narrow`); the port converts exactly `dw` bytes per scanline.

import 'dart:typed_data';

import '../support/math.dart';
import 'format.dart';
import 'geometry_int.dart';
import 'result.dart';
import 'api.dart';

typedef _ImageScaleFilterFunc = void Function(Float64List dst, int n);

/// `bl::ImageScaleContext::Record`.
final class ImageScaleRecord {
  int pos = 0;
  int count = 0;
}

/// `bl::ImageScaleContext::Data`.
final class ImageScaleData {
  final List<int> dstSize = <int>[0, 0];
  final List<int> srcSize = <int>[0, 0];
  final List<int> kernelSize = <int>[0, 0];
  final List<bool> isUnbound = <bool>[false, false];
  final List<double> scale = <double>[0.0, 0.0];
  final List<double> factor = <double>[0.0, 0.0];
  final List<double> radius = <double>[0.0, 0.0];
  final List<Int32List> weightList = <Int32List>[Int32List(0), Int32List(0)];

  /// `record_list[dir]` as `pos, count` pairs.
  final List<Uint32List> recordList = <Uint32List>[
    Uint32List(0),
    Uint32List(0)
  ];
}

/// `bl::ImageScaleContext`.
final class ImageScaleContext {
  static const int kDirHorz = 0;
  static const int kDirVert = 1;

  ImageScaleData? data;

  bool get isInitialized => data != null;

  int get dstWidth => data!.dstSize[kDirHorz];
  int get dstHeight => data!.dstSize[kDirVert];
  int get srcWidth => data!.srcSize[kDirHorz];
  int get srcHeight => data!.srcSize[kDirVert];

  /// `reset()`.
  BLResult reset() {
    data = null;
    return BLResultCode.kSuccess;
  }

  /// `create(to, from, filter)`.
  BLResult create(BLSizeI to, BLSizeI from, int filter) {
    final _ImageScaleFilterFunc filterFunc;
    double r = 0.0;

    // Setup Parameters
    if (!(to.w > 0 && to.h > 0) || !(from.w > 0 && from.h > 0)) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    switch (filter) {
      case 1: // BL_IMAGE_SCALE_FILTER_NEAREST
        filterFunc = _nearestFilter;
        r = 1.0;
      case 2: // BL_IMAGE_SCALE_FILTER_BILINEAR
        filterFunc = _bilinearFilter;
        r = 1.0;
      case 3: // BL_IMAGE_SCALE_FILTER_BICUBIC
        filterFunc = _bicubicFilter;
        r = 2.0;
      case 4: // BL_IMAGE_SCALE_FILTER_LANCZOS
        filterFunc = _lanczosFilter;
        r = 2.0;
      default:
        return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    // Setup Weights
    final List<double> scale = <double>[to.w / from.w, to.h / from.h];
    final List<double> factor = <double>[1.0, 1.0];
    final List<double> radius = <double>[r, r];

    if (scale[0] < 1.0) {
      factor[0] = scale[0];
      radius[0] = r / scale[0];
    }
    if (scale[1] < 1.0) {
      factor[1] = scale[1];
      radius[1] = r / scale[1];
    }

    final List<int> kernelSize = <int>[
      Math.ceilToInt(1.0 + 2.0 * radius[0]),
      Math.ceilToInt(1.0 + 2.0 * radius[1]),
    ];

    final ImageScaleData d = ImageScaleData();
    d.dstSize[0] = to.w;
    d.dstSize[1] = to.h;
    d.srcSize[0] = from.w;
    d.srcSize[1] = from.h;
    d.kernelSize[0] = kernelSize[0];
    d.kernelSize[1] = kernelSize[1];
    d.scale[0] = scale[0];
    d.scale[1] = scale[1];
    d.factor[0] = factor[0];
    d.factor[1] = factor[1];
    d.radius[0] = radius[0];
    d.radius[1] = radius[1];

    d.weightList[kDirHorz] = Int32List(to.w * kernelSize[0]);
    d.weightList[kDirVert] = Int32List(to.h * kernelSize[1]);
    d.recordList[kDirHorz] = Uint32List(to.w * 2);
    d.recordList[kDirVert] = Uint32List(to.h * 2);
    data = d;

    _imageScaleWeights(d, kDirHorz, filterFunc);
    _imageScaleWeights(d, kDirVert, filterFunc);

    return BLResultCode.kSuccess;
  }

  /// `process_horz_data()`.
  BLResult processHorzData(Uint8List dstData, int dstIndex, int dstStride,
      Uint8List srcData, int srcIndex, int srcStride, int format) {
    assert(isInitialized);
    final ImageScaleData d = data!;
    switch (format) {
      case BLFormat.kPRGB32:
        _horzPrgb32(
            d, dstData, dstIndex, dstStride, srcData, srcIndex, srcStride);
      case BLFormat.kXRGB32:
        _horzXrgb32(
            d, dstData, dstIndex, dstStride, srcData, srcIndex, srcStride);
      case BLFormat.kA8:
        _horzA8(d, dstData, dstIndex, dstStride, srcData, srcIndex, srcStride);
    }
    return BLResultCode.kSuccess;
  }

  /// `process_vert_data()`.
  BLResult processVertData(Uint8List dstData, int dstIndex, int dstStride,
      Uint8List srcData, int srcIndex, int srcStride, int format) {
    assert(isInitialized);
    final ImageScaleData d = data!;
    switch (format) {
      case BLFormat.kPRGB32:
        _vertPrgb32(
            d, dstData, dstIndex, dstStride, srcData, srcIndex, srcStride);
      case BLFormat.kXRGB32:
        _vertXrgb32(
            d, dstData, dstIndex, dstStride, srcData, srcIndex, srcStride);
      case BLFormat.kA8:
        _vertBytes(
            d, dstData, dstIndex, dstStride, srcData, srcIndex, srcStride, 1);
    }
    return BLResultCode.kSuccess;
  }
}

// bl::ImageScale - Filter Implementations
// =======================================

void _nearestFilter(Float64List dst, int n) {
  for (int i = 0; i < n; i++) {
    final double t = dst[i];
    dst[i] = t <= 0.5 ? 1.0 : 0.0;
  }
}

void _bilinearFilter(Float64List dst, int n) {
  for (int i = 0; i < n; i++) {
    final double t = dst[i];
    dst[i] = t < 1.0 ? 1.0 - t : 0.0;
  }
}

void _bicubicFilter(Float64List dst, int n) {
  const double k2Div3 = 2.0 / 3.0;

  // 0.5t^3 - t^2 + 2/3 == (0.5t - 1.0) t^2 + 2/3
  for (int i = 0; i < n; i++) {
    final double t = dst[i];
    dst[i] = t < 1.0
        ? (t * 0.5 - 1.0) * Math.square(t) + k2Div3
        : t < 2.0
            ? Math.cube(2.0 - t) / 6.0
            : 0.0;
  }
}

double _lanczos(double x, double y) {
  final double sinX = Math.sin(x);
  final double sinY = Math.sin(y);
  return (sinX * sinY) / (x * y);
}

void _lanczosFilter(Float64List dst, int n) {
  const double r = 2.0;
  const double x = Math.kPI;
  const double y = Math.kPI_DIV_2;

  for (int i = 0; i < n; i++) {
    final double t = dst[i];
    dst[i] = t == 0.0
        ? 1.0
        : t <= r
            ? _lanczos(t * x, t * y)
            : 0.0;
  }
}

// bl::ImageScale - Weights
// ========================

/// `int(x)` of a double (truncation; the values are in range).
int _truncToInt(double x) => x.toInt().toSigned(32);

void _imageScaleWeights(
    ImageScaleData d, int dir, _ImageScaleFilterFunc filter) {
  final Int32List weightListAll = d.weightList[dir];
  final Uint32List recordList = d.recordList[dir];

  final int dstSize = d.dstSize[dir];
  final int srcSize = d.srcSize[dir];
  final int kernelSize = d.kernelSize[dir];

  final double radius = d.radius[dir];
  final double factor = d.factor[dir];
  final double scale = d.scale[dir];
  int isUnbound = 0;

  final Float64List wData = Float64List(kernelSize);
  int weightBase = 0;

  for (int i = 0; i < dstSize; i++) {
    double wPos = (i + 0.5) / scale - 0.5;
    double wSum = 0.0;

    int left = _truncToInt(wPos - radius);
    int right = left + kernelSize;
    int wIndex;

    // Calculate all weights for the destination pixel.
    wPos -= left;
    for (wIndex = 0; wIndex < kernelSize; wIndex++, wPos -= 1.0) {
      wData[wIndex] = (wPos * factor).abs();
    }

    filter(wData, kernelSize);

    // Remove padded pixels from left and right.
    wIndex = 0;
    while (left < 0) {
      final double w = wData[wIndex];
      wData[++wIndex] += w;
      left++;
    }

    int wCount = kernelSize;
    while (right > srcSize) {
      assert(wCount > 0);
      final double w = wData[--wCount];
      wData[wCount - 1] += w;
      right--;
    }

    recordList[i * 2 + 0] = 0;
    recordList[i * 2 + 1] = 0;

    if (wIndex < wCount) {
      // Sum all weights.
      int j;

      for (j = wIndex; j < wCount; j++) {
        final double w = wData[j];
        wSum += w;
      }

      int iStrongest = 0;
      int iSum = 0;
      int iMax = 0;

      final double wScale = 65535 / wSum;
      for (j = wIndex; j < wCount; j++) {
        final int w = _truncToInt(wData[j] * wScale) >> 8;

        // Remove zero weight from the beginning of the list.
        if (w == 0 && wIndex == j) {
          wIndex++;
          left++;
          continue;
        }

        weightListAll[weightBase + j - wIndex] = w;
        iSum += w;
        isUnbound |= w;

        if (iMax < w) {
          iMax = w;
          iStrongest = j - wIndex;
        }
      }

      // Normalize the strongest weight so the sum matches `0x100`.
      if (iSum != 0x100) {
        weightListAll[weightBase + iStrongest] += 0x100 - iSum;
      }

      // `wCount` is now absolute size of weights in `weight_list`.
      wCount -= wIndex;

      // Remove all zero weights from the end of the weight array.
      while (wCount > 0 && weightListAll[weightBase + wCount - 1] == 0) {
        wCount--;
      }

      if (wCount != 0) {
        assert(left >= 0);
        recordList[i * 2 + 0] = left;
        recordList[i * 2 + 1] = wCount;
      }
    }

    weightBase += kernelSize;
  }

  d.isUnbound[dir] = isUnbound < 0;
}

ByteData _bd(Uint8List data) =>
    ByteData.view(data.buffer, data.offsetInBytes, data.lengthInBytes);

int _clamp(int x, int lo, int hi) => x < lo ? lo : (x > hi ? hi : x);

int _packRgba32(int r, int g, int b, int a) =>
    (a << 24) | (r << 16) | (g << 8) | b;

// bl::ImageScale - Horz
// =====================

void _horzPrgb32(ImageScaleData d, Uint8List dstData, int dstLine,
    int dstStride, Uint8List srcData, int srcLine, int srcStride) {
  final int dw = d.dstSize[0];
  final int sh = d.srcSize[1];
  final int kernelSize = d.kernelSize[0];
  final Uint32List recordList = d.recordList[ImageScaleContext.kDirHorz];
  final Int32List weightList = d.weightList[ImageScaleContext.kDirHorz];
  final ByteData dbd = _bd(dstData);
  final ByteData sbd = _bd(srcData);

  if (!d.isUnbound[ImageScaleContext.kDirHorz]) {
    for (int y = 0; y < sh; y++) {
      int dp = dstLine;
      for (int x = 0; x < dw; x++) {
        int sp = srcLine + recordList[x * 2] * 4;
        int wp = x * kernelSize;

        int crCb = 0x00800080;
        int caCg = 0x00800080;

        for (int i = recordList[x * 2 + 1]; i != 0; i--) {
          final int p0 = sbd.getUint32(sp, Endian.little);
          final int w0 = weightList[wp] & 0xFFFFFFFF;

          caCg = (caCg + ((p0 >> 8) & 0x00FF00FF) * w0) & 0xFFFFFFFF;
          crCb = (crCb + (p0 & 0x00FF00FF) * w0) & 0xFFFFFFFF;

          sp += 4;
          wp += 1;
        }

        dbd.setUint32(
            dp,
            ((caCg & 0xFF00FF00) + ((crCb & 0xFF00FF00) >> 8)) & 0xFFFFFFFF,
            Endian.little);
        dp += 4;
      }

      dstLine += dstStride;
      srcLine += srcStride;
    }
  } else {
    for (int y = 0; y < sh; y++) {
      int dp = dstLine;
      for (int x = 0; x < dw; x++) {
        int sp = srcLine + recordList[x * 2] * 4;
        int wp = x * kernelSize;

        int ca = 0x80;
        int cr = 0x80;
        int cg = 0x80;
        int cb = 0x80;

        for (int i = recordList[x * 2 + 1]; i != 0; i--) {
          final int p0 = sbd.getUint32(sp, Endian.little);
          final int w0 = weightList[wp];

          ca += (p0 >> 24) * w0;
          cr += ((p0 >> 16) & 0xFF) * w0;
          cg += ((p0 >> 8) & 0xFF) * w0;
          cb += (p0 & 0xFF) * w0;

          sp += 4;
          wp += 1;
        }

        ca = _clamp(ca.toSigned(32) >> 8, 0, 255);
        cr = _clamp(cr.toSigned(32) >> 8, 0, ca);
        cg = _clamp(cg.toSigned(32) >> 8, 0, ca);
        cb = _clamp(cb.toSigned(32) >> 8, 0, ca);

        dbd.setUint32(dp, _packRgba32(cr, cg, cb, ca), Endian.little);
        dp += 4;
      }

      dstLine += dstStride;
      srcLine += srcStride;
    }
  }
}

void _horzXrgb32(ImageScaleData d, Uint8List dstData, int dstLine,
    int dstStride, Uint8List srcData, int srcLine, int srcStride) {
  final int dw = d.dstSize[0];
  final int sh = d.srcSize[1];
  final int kernelSize = d.kernelSize[0];
  final Uint32List recordList = d.recordList[ImageScaleContext.kDirHorz];
  final Int32List weightList = d.weightList[ImageScaleContext.kDirHorz];
  final ByteData dbd = _bd(dstData);
  final ByteData sbd = _bd(srcData);

  if (!d.isUnbound[ImageScaleContext.kDirHorz]) {
    for (int y = 0; y < sh; y++) {
      int dp = dstLine;
      for (int x = 0; x < dw; x++) {
        int sp = srcLine + recordList[x * 2] * 4;
        int wp = x * kernelSize;

        int cxCg = 0x00008000;
        int crCb = 0x00800080;

        for (int i = recordList[x * 2 + 1]; i != 0; i--) {
          final int p0 = sbd.getUint32(sp, Endian.little);
          final int w0 = weightList[wp] & 0xFFFFFFFF;

          cxCg = (cxCg + (p0 & 0x0000FF00) * w0) & 0xFFFFFFFF;
          crCb = (crCb + (p0 & 0x00FF00FF) * w0) & 0xFFFFFFFF;

          sp += 4;
          wp += 1;
        }

        dbd.setUint32(
            dp,
            (0xFF000000 + (((cxCg & 0x00FF0000) | (crCb & 0xFF00FF00)) >> 8)) &
                0xFFFFFFFF,
            Endian.little);
        dp += 4;
      }

      dstLine += dstStride;
      srcLine += srcStride;
    }
  } else {
    for (int y = 0; y < sh; y++) {
      int dp = dstLine;
      for (int x = 0; x < dw; x++) {
        int sp = srcLine + recordList[x * 2] * 4;
        int wp = x * kernelSize;

        int cr = 0x80;
        int cg = 0x80;
        int cb = 0x80;

        for (int i = recordList[x * 2 + 1]; i != 0; i--) {
          final int p0 = sbd.getUint32(sp, Endian.little);
          final int w0 = weightList[wp];

          cr += ((p0 >> 16) & 0xFF) * w0;
          cg += ((p0 >> 8) & 0xFF) * w0;
          cb += (p0 & 0xFF) * w0;

          sp += 4;
          wp += 1;
        }

        cr = _clamp(cr.toSigned(32) >> 8, 0, 255);
        cg = _clamp(cg.toSigned(32) >> 8, 0, 255);
        cb = _clamp(cb.toSigned(32) >> 8, 0, 255);

        dbd.setUint32(dp, _packRgba32(cr, cg, cb, 0xFF), Endian.little);
        dp += 4;
      }

      dstLine += dstStride;
      srcLine += srcStride;
    }
  }
}

void _horzA8(ImageScaleData d, Uint8List dstData, int dstLine, int dstStride,
    Uint8List srcData, int srcLine, int srcStride) {
  final int dw = d.dstSize[0];
  final int sh = d.srcSize[1];
  final int kernelSize = d.kernelSize[0];
  final Uint32List recordList = d.recordList[ImageScaleContext.kDirHorz];
  final Int32List weightList = d.weightList[ImageScaleContext.kDirHorz];

  if (!d.isUnbound[ImageScaleContext.kDirHorz]) {
    for (int y = 0; y < sh; y++) {
      int dp = dstLine;
      for (int x = 0; x < dw; x++) {
        int sp = srcLine + recordList[x * 2];
        int wp = x * kernelSize;

        int ca = 0x80;

        for (int i = recordList[x * 2 + 1]; i != 0; i--) {
          ca = (ca + srcData[sp] * (weightList[wp] & 0xFFFFFFFF)) & 0xFFFFFFFF;
          sp += 1;
          wp += 1;
        }

        dstData[dp] = ca >> 8;
        dp += 1;
      }

      dstLine += dstStride;
      srcLine += srcStride;
    }
  } else {
    for (int y = 0; y < sh; y++) {
      int dp = dstLine;
      for (int x = 0; x < dw; x++) {
        int sp = srcLine + recordList[x * 2];
        int wp = x * kernelSize;

        int ca = 0x80;

        for (int i = recordList[x * 2 + 1]; i != 0; i--) {
          ca += srcData[sp] * weightList[wp];
          sp += 1;
          wp += 1;
        }

        dstData[dp] = _clamp(ca.toSigned(32) >> 8, 0, 255);
        dp += 1;
      }

      dstLine += dstStride;
      srcLine += srcStride;
    }
  }
}

// bl::ImageScale - Vert
// =====================

void _vertPrgb32(ImageScaleData d, Uint8List dstData, int dstLine,
    int dstStride, Uint8List srcData, int srcLine, int srcStride) {
  final int dw = d.dstSize[0];
  final int dh = d.dstSize[1];
  final int kernelSize = d.kernelSize[ImageScaleContext.kDirVert];
  final Uint32List recordList = d.recordList[ImageScaleContext.kDirVert];
  final Int32List weightList = d.weightList[ImageScaleContext.kDirVert];
  final ByteData dbd = _bd(dstData);
  final ByteData sbd = _bd(srcData);

  if (!d.isUnbound[ImageScaleContext.kDirVert]) {
    for (int y = 0; y < dh; y++) {
      int srcIndex = srcLine + recordList[y * 2] * srcStride;
      int dp = dstLine;
      final int count = recordList[y * 2 + 1];
      final int wBase = y * kernelSize;

      for (int x = 0; x < dw; x++) {
        int sp = srcIndex;
        int wp = wBase;

        int crCb = 0x00800080;
        int caCg = 0x00800080;

        for (int i = count; i != 0; i--) {
          final int p0 = sbd.getUint32(sp, Endian.little);
          final int w0 = weightList[wp] & 0xFFFFFFFF;

          caCg = (caCg + ((p0 >> 8) & 0x00FF00FF) * w0) & 0xFFFFFFFF;
          crCb = (crCb + (p0 & 0x00FF00FF) * w0) & 0xFFFFFFFF;

          sp += srcStride;
          wp += 1;
        }

        dbd.setUint32(
            dp,
            ((caCg & 0xFF00FF00) + ((crCb & 0xFF00FF00) >> 8)) & 0xFFFFFFFF,
            Endian.little);
        dp += 4;
        srcIndex += 4;
      }

      dstLine += dstStride;
    }
  } else {
    for (int y = 0; y < dh; y++) {
      int srcIndex = srcLine + recordList[y * 2] * srcStride;
      int dp = dstLine;
      final int count = recordList[y * 2 + 1];
      final int wBase = y * kernelSize;

      for (int x = 0; x < dw; x++) {
        int sp = srcIndex;
        int wp = wBase;

        int ca = 0x80;
        int cr = 0x80;
        int cg = 0x80;
        int cb = 0x80;

        for (int i = count; i != 0; i--) {
          final int p0 = sbd.getUint32(sp, Endian.little);
          final int w0 = weightList[wp];

          ca += (p0 >> 24) * w0;
          cr += ((p0 >> 16) & 0xFF) * w0;
          cg += ((p0 >> 8) & 0xFF) * w0;
          cb += (p0 & 0xFF) * w0;

          sp += srcStride;
          wp += 1;
        }

        ca = _clamp(ca.toSigned(32) >> 8, 0, 255);
        cr = _clamp(cr.toSigned(32) >> 8, 0, ca);
        cg = _clamp(cg.toSigned(32) >> 8, 0, ca);
        cb = _clamp(cb.toSigned(32) >> 8, 0, ca);

        dbd.setUint32(dp, _packRgba32(cr, cg, cb, ca), Endian.little);
        dp += 4;
        srcIndex += 4;
      }

      dstLine += dstStride;
    }
  }
}

void _vertXrgb32(ImageScaleData d, Uint8List dstData, int dstLine,
    int dstStride, Uint8List srcData, int srcLine, int srcStride) {
  final int dw = d.dstSize[0];
  final int dh = d.dstSize[1];
  final int kernelSize = d.kernelSize[ImageScaleContext.kDirVert];
  final Uint32List recordList = d.recordList[ImageScaleContext.kDirVert];
  final Int32List weightList = d.weightList[ImageScaleContext.kDirVert];
  final ByteData dbd = _bd(dstData);
  final ByteData sbd = _bd(srcData);

  if (!d.isUnbound[ImageScaleContext.kDirVert]) {
    for (int y = 0; y < dh; y++) {
      int srcIndex = srcLine + recordList[y * 2] * srcStride;
      int dp = dstLine;
      final int count = recordList[y * 2 + 1];
      final int wBase = y * kernelSize;

      for (int x = 0; x < dw; x++) {
        int sp = srcIndex;
        int wp = wBase;

        int cxCg = 0x00008000;
        int crCb = 0x00800080;

        for (int i = count; i != 0; i--) {
          final int p0 = sbd.getUint32(sp, Endian.little);
          final int w0 = weightList[wp] & 0xFFFFFFFF;

          cxCg = (cxCg + (p0 & 0x0000FF00) * w0) & 0xFFFFFFFF;
          crCb = (crCb + (p0 & 0x00FF00FF) * w0) & 0xFFFFFFFF;

          sp += srcStride;
          wp += 1;
        }

        dbd.setUint32(
            dp,
            (0xFF000000 + (((cxCg & 0x00FF0000) | (crCb & 0xFF00FF00)) >> 8)) &
                0xFFFFFFFF,
            Endian.little);
        dp += 4;
        srcIndex += 4;
      }

      dstLine += dstStride;
    }
  } else {
    for (int y = 0; y < dh; y++) {
      int srcIndex = srcLine + recordList[y * 2] * srcStride;
      int dp = dstLine;
      final int count = recordList[y * 2 + 1];
      final int wBase = y * kernelSize;

      for (int x = 0; x < dw; x++) {
        int sp = srcIndex;
        int wp = wBase;

        int cr = 0x80;
        int cg = 0x80;
        int cb = 0x80;

        for (int i = count; i != 0; i--) {
          final int p0 = sbd.getUint32(sp, Endian.little);
          final int w0 = weightList[wp];

          cr += ((p0 >> 16) & 0xFF) * w0;
          cg += ((p0 >> 8) & 0xFF) * w0;
          cb += (p0 & 0xFF) * w0;

          sp += srcStride;
          wp += 1;
        }

        cr = _clamp(cr.toSigned(32) >> 8, 0, 255);
        cg = _clamp(cg.toSigned(32) >> 8, 0, 255);
        cb = _clamp(cb.toSigned(32) >> 8, 0, 255);

        dbd.setUint32(dp, _packRgba32(cr, cg, cb, 0xFF), Endian.little);
        dp += 4;
        srcIndex += 4;
      }

      dstLine += dstStride;
    }
  }
}

/// `bl_image_scale_vert_bytes()` (see the file comment).
void _vertBytes(ImageScaleData d, Uint8List dstData, int dstLine, int dstStride,
    Uint8List srcData, int srcLine, int srcStride, int wScale) {
  final int dw = d.dstSize[0] * wScale;
  final int dh = d.dstSize[1];
  final int kernelSize = d.kernelSize[ImageScaleContext.kDirVert];
  final Uint32List recordList = d.recordList[ImageScaleContext.kDirVert];
  final Int32List weightList = d.weightList[ImageScaleContext.kDirVert];
  final bool unbound = d.isUnbound[ImageScaleContext.kDirVert];

  for (int y = 0; y < dh; y++) {
    int srcIndex = srcLine + recordList[y * 2] * srcStride;
    int dp = dstLine;
    final int count = recordList[y * 2 + 1];
    final int wBase = y * kernelSize;

    for (int x = 0; x < dw; x++) {
      int sp = srcIndex;
      int wp = wBase;
      int c0 = 0x80;

      for (int j = count; j != 0; j--) {
        c0 += srcData[sp] * weightList[wp];
        sp += srcStride;
        wp += 1;
      }

      // Bound weights are non-negative and sum to 256, so `c0 >> 8` is a
      // byte; unbound sums are clamped like upstream.
      dstData[dp] = unbound ? _clamp(c0.toSigned(32) >> 8, 0, 255) : (c0 >> 8);
      dp += 1;
      srcIndex += 1;
    }

    dstLine += dstStride;
  }
}
