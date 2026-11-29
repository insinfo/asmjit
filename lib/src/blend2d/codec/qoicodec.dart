// Port of blend2d/codec/qoicodec_p.h and qoicodec.cpp (QOI codec).
//
// The port uses the 64-bit arithmetic variant of upstream
// (`BL_QOI_USE_64_BIT_ARITHMETIC`, what 64-bit builds use; Dart integers are
// 64-bit on every VM target): an unpacked pixel is `0x00AA00GG00RR00BB` in
// one int. Pixels are read and written as 32-bit words through `Uint32List`
// views (see bmpcodec.dart).
//
// `cvt_prgb32_8888_from_argb32_8888()` and
// `cvt_argb32_8888_from_prgb32_8888()` of blend2d/pixelops/scalar_p.h are
// ported here as private helpers.

import 'dart:typed_data';

import '../core/api.dart';
import '../core/array.dart';
import '../core/format.dart';
import '../core/image.dart';
import '../core/imagecodec.dart';
import '../core/imagedecoder.dart';
import '../core/imageencoder.dart';
import '../core/object.dart';
import '../core/result.dart';
import '../core/runtime.dart';
import '../tables/tables.dart';

// bl::Qoi::Codec - Constants
// ==========================

const int _kQoiHeaderSize = 14;
const int _kQoiMagicSize = 4;
const int _kQoiEndMarkerSize = 8;

const int _kQoiOpIndex = 0x00; // 00xxxxxx
const int _kQoiOpDiff = 0x40; // 01xxxxxx
const int _kQoiOpLuma = 0x80; // 10xxxxxx
const int _kQoiOpRun = 0xC0; // 11xxxxxx
const int _kQoiOpRgb = 0xFE; // 11111110
const int _kQoiOpRgba = 0xFF; // 11111111

const int _kQoiHashR = 3;
const int _kQoiHashG = 5;
const int _kQoiHashB = 7;
const int _kQoiHashA = 11;
const int _kQoiHashMask = 0x3F;

const List<int> _qoiMagic = <int>[0x71, 0x6F, 0x69, 0x66]; // "qoif"
const List<int> _qoiEndMarker = <int>[0, 0, 0, 0, 0, 0, 0, 1];

/// `IndexDiffLumaTableGen` - delta values for QOI_OP_DIFF and the first byte
/// of QOI_OP_LUMA (`qoiIndexDiffLumaLUT`).
final Uint32List _qoiIndexDiffLumaLUT = () {
  int rgb(int r, int g, int b, int lumaMask) =>
      ((r & 0xFF) << 24) | ((g & 0xFF) << 16) | ((b & 0xFF) << 8) | lumaMask;

  int diff(int b0) => rgb(((b0 >> 4) & 0x3) - 2, ((b0 >> 2) & 0x3) - 2,
      ((b0 >> 0) & 0x3) - 2, 0x00);

  int luma(int b0) => rgb(b0 - 40, b0 - 32, b0 - 40, 0xFF);

  final Uint32List t = Uint32List(129);
  for (int idx = 0; idx < 129; idx++) {
    t[idx] = idx < 64
        ? diff(idx)
        : idx < 128
            ? luma(idx - 64)
            : 0;
  }
  return t;
}();

// bl::Qoi::Codec - Hashing
// ========================

const int _kHashMul64 = (_kQoiHashA << (8 + 2)) +
    (_kQoiHashG << (24 + 2)) +
    (_kQoiHashR << (40 + 2)) +
    (_kQoiHashB << (56 + 2));

/// `hashPixelAGxRBx64()` (the multiplication wraps modulo 2^64).
int _hashPixelAGxRBx64(int agRb) => (agRb * _kHashMul64) >>> 58;

/// `hashPixelRGBA32()`.
int _hashPixelRGBA32(int pixel) =>
    _hashPixelAGxRBx64(((pixel << 24) | pixel) & 0x00FF00FF00FF00FF);

/// `hashPixelA8()`.
int _hashPixelA8(int a) =>
    (0xFF * (_kQoiHashR + _kQoiHashG + _kQoiHashB) + a * _kQoiHashA) &
    _kQoiHashMask;

// bl::Qoi::Codec - UnpackedPixel (64-bit)
// =======================================

/// `UnpackedPixel::unpack()`.
int _unpack(int packed) => ((packed << 24) | packed) & 0x00FF00FF00FF00FF;

/// `UnpackedPixel::unpackRGBA()`.
int _unpackRGBA(int r, int g, int b, int a) =>
    (a << 48) | (g << 32) | (r << 16) | b;

/// `UnpackedPixel::pack<kHasAlpha>()`.
int _pack(int agRb, bool hasAlpha) {
  final int rgba32 = ((agRb >>> 24) | agRb) & 0xFFFFFFFF;
  if (hasAlpha) {
    return _cvtPrgb32FromArgb32(rgba32);
  } else {
    return rgba32 | 0xFF000000;
  }
}

/// `UnpackedPixel::opRGBX()`.
int _opRGBX(int agRb, int hbyte0, int other) {
  final int msk = (hbyte0 + 1) << 48;
  return (agRb & msk) | (other & ~msk);
}

// pixelops/scalar_p.h
// ===================

/// `PixelOps::Scalar::cvt_prgb32_8888_from_argb32_8888(val32)`.
int _cvtPrgb32FromArgb32(int val32) {
  final int a = val32 >>> 24;
  val32 |= 0xFF000000;

  int rb = val32 & 0x00FF00FF;
  int ag = (val32 >> 8) & 0x00FF00FF;

  rb = (rb * a) + 0x00800080;
  ag = (ag * a) + 0x00800080;

  rb = (rb + ((rb >> 8) & 0x00FF00FF)) & 0xFF00FF00;
  ag = (ag + ((ag >> 8) & 0x00FF00FF)) & 0xFF00FF00;

  return ag | (rb >> 8);
}

/// `PixelOps::Scalar::cvt_argb32_8888_from_prgb32_8888(val32)`.
int _cvtArgb32FromPrgb32(int val32, Uint32List rcpTable) {
  int r = (val32 >> 16) & 0xFF;
  int g = (val32 >> 8) & 0xFF;
  int b = val32 & 0xFF;
  final int a = val32 >>> 24;

  // `unpremultiply_rgb_8bit()`.
  final int recip = rcpTable[a];
  r = ((r * recip + 0x8000) >> 16) & 0xFFFFFFFF;
  g = ((g * recip + 0x8000) >> 16) & 0xFFFFFFFF;
  b = ((b * recip + 0x8000) >> 16) & 0xFFFFFFFF;

  return ((a << 24) | (r << 16) | (g << 8) | b) & 0xFFFFFFFF;
}

// bl::Qoi::Codec - Impls
// ======================

/// `BLQoiDecoderImpl`.
final class BLQoiDecoderImpl extends BLImageDecoderImpl {
  /// Decoder image information.
  final BLImageInfo imageInfo = BLImageInfo();

  BLQoiDecoderImpl(super.virt, super.codec);
}

/// `BLQoiEncoderImpl`.
final class BLQoiEncoderImpl extends BLImageEncoderImpl {
  BLQoiEncoderImpl(super.virt, super.codec);
}

/// `BLQoiCodecImpl`.
final class BLQoiCodecImpl extends BLImageCodecImpl {
  BLQoiCodecImpl(super.virt);
}

// bl::Qoi::Codec - Globals
// ========================

final BLQoiCodecImpl _qoiCodec = BLQoiCodecImpl(_qoiCodecVirt);
final BLImageCodecCore _qoiCodecInstance = BLImageCodecCore();

const BLImageCodecVirt _qoiCodecVirt = BLImageCodecVirt(
  destroy: _codecDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  inspectData: _codecInspectDataImpl,
  createDecoder: _codecCreateDecoderImpl,
  createEncoder: _codecCreateEncoderImpl,
);

const BLImageDecoderVirt _qoiDecoderVirt = BLImageDecoderVirt(
  destroy: _decoderDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  restart: _decoderRestartImpl,
  readInfo: _decoderReadInfoImpl,
  readFrame: _decoderReadFrameImpl,
);

const BLImageEncoderVirt _qoiEncoderVirt = BLImageEncoderVirt(
  destroy: _encoderDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  restart: _encoderRestartImpl,
  writeFrame: _encoderWriteFrameImpl,
);

int _readU32BE(Uint8List p, int o) =>
    (p[o] << 24) | (p[o + 1] << 16) | (p[o + 2] << 8) | p[o + 3];

void _writeU32BE(Uint8List p, int o, int v) {
  p[o + 0] = (v >> 24) & 0xFF;
  p[o + 1] = (v >> 16) & 0xFF;
  p[o + 2] = (v >> 8) & 0xFF;
  p[o + 3] = v & 0xFF;
}

bool _matchMagic(Uint8List data, int n) {
  for (int i = 0; i < n; i++) {
    if (data[i] != _qoiMagic[i]) return false;
  }
  return true;
}

/// A `Uint32List` view of the pixel bytes of an image created by Blend2D.
Uint32List _u32View(Uint8List pixels) =>
    pixels.buffer.asUint32List(pixels.offsetInBytes, pixels.lengthInBytes >> 2);

// bl::Qoi::Decoder - Read Info (Internal)
// =======================================

BLResult _decoderReadInfoInternal(
    BLQoiDecoderImpl decoderImpl, Uint8List data, int size) {
  if (size < _kQoiHeaderSize) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  if (!_matchMagic(data, _kQoiMagicSize)) {
    return blMakeError(BLResultCode.kErrorInvalidSignature);
  }

  final int w = _readU32BE(data, 4);
  final int h = _readU32BE(data, 8);

  if (w == 0 || h == 0) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  final int channels = data[12];
  final int colorspace = data[13];

  if (channels != 3 && channels != 4) {
    return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
  }

  if (colorspace > 1) {
    return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
  }

  if (w > BLRuntimeLimits.kMaxImageSize || h > BLRuntimeLimits.kMaxImageSize) {
    return blMakeError(BLResultCode.kErrorImageTooLarge);
  }

  final BLImageInfo imageInfo = decoderImpl.imageInfo;
  decoderImpl.bufferIndex = 14;
  imageInfo.reset();
  imageInfo.size.reset(w, h);
  imageInfo.depth = channels * 8;
  imageInfo.planeCount = 1;
  imageInfo.frameCount = 1;

  imageInfo.format = 'QOI';
  imageInfo.compression = 'RLE';

  return BLResultCode.kSuccess;
}

/// `decode_qoi_data<kHasAlpha>()`: [dst] is a `Uint32List` view of the
/// pixels, [dstRow] and [dstStride] are in pixels.
BLResult _decodeQoiData(
    bool hasAlpha,
    Uint32List dst,
    int dstRow,
    int dstStride,
    int w,
    int h,
    Uint32List packedTable,
    Int64List unpackedTable,
    Uint8List s,
    int src,
    int end) {
  const int kMinRemainingBytesOfNextChunk = _kQoiEndMarkerSize + 1;

  int dstPtr = dstRow;
  int dstEnd = dstPtr + w;

  int packedPixel = 0xFF000000;
  int unpackedPixel = _unpack(packedPixel);

  // Edge case: If the image starts with QOI_OP_RUN, the repeated pixel must
  // be added to the pixel table, otherwise the decoder may produce incorrect
  // result.
  {
    final int hbyte0 = s[src];

    if (hbyte0 >= _kQoiOpRun && hbyte0 < _kQoiOpRun + 62) {
      final int hash = _hashPixelAGxRBx64(unpackedPixel);
      packedTable[hash] = packedPixel;
      unpackedTable[hash] = unpackedPixel;
    }
  }

  for (;;) {
    final int remaining = end - src;
    if (remaining < kMinRemainingBytesOfNextChunk) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    int hbyte0 = s[src];
    int hbyte1 = s[src + 1];
    src++;

    bool storePixel = false;
    bool storeRle = false;

    if (hbyte0 < _kQoiOpRun) {
      // QOI_OP_INDEX + QOI_OP_DIFF + QOI_OP_LUMA
      // ========================================

      if (hbyte0 < 64) {
        // Handle QOI_OP_INDEX - 6-bit index to a pixel table
        // (hbyte0 = 0b00xxxxxx).
        packedPixel = packedTable[hbyte0];
        unpackedPixel = unpackedTable[hbyte0];

        dst[dstPtr] = packedPixel;
        if (++dstPtr != dstEnd) {
          if (!(hbyte1 < 64)) {
            continue;
          }

          packedPixel = packedTable[hbyte1];
          unpackedPixel = unpackedTable[hbyte1];
          src++;

          dst[dstPtr] = packedPixel;
          if (++dstPtr != dstEnd) {
            continue;
          }
        }
        hbyte0 = 0;
      } else {
        // Handle QOI_OP_DIFF and QOI_OP_LUMA chunks.
        src += hbyte0 >> 7;

        int packedDelta = _qoiIndexDiffLumaLUT[hbyte0 - 64];
        hbyte1 &= packedDelta;
        packedDelta >>= 8;

        unpackedPixel += (hbyte1 | (hbyte1 << 12)) & 0x000F000F;
        unpackedPixel += _unpack(packedDelta);
        unpackedPixel &= 0x00FF00FF00FF00FF;

        storePixel = true;
      }
    } else {
      // QOI_OP_RUN + QOI_OP_RGB + QOI_OP_RGBA
      // =====================================

      if (hbyte0 >= _kQoiOpRgb) {
        // Handle both QOI_OP_RGB and QOI_OP_RGBA at the same time.
        unpackedPixel = _opRGBX(unpackedPixel, hbyte0,
            _unpackRGBA(hbyte1, s[src + 1], s[src + 2], s[src + 3]));

        // Advance by either 3 (RGB) or 4 (RGBA) bytes.
        src += hbyte0 - 251;
        storePixel = true;
      } else {
        // Run-length encoding repeats the previous pixel by
        // `(hbyte0 & 0x3F) + 1` times (N stored with a bias of -1).
        hbyte0 = (hbyte0 & 0x3F) + 1;
        storeRle = true;
      }
    }

    if (storePixel) {
      // store_pixel:
      hbyte0 = _hashPixelAGxRBx64(unpackedPixel);

      packedPixel = _pack(unpackedPixel, hasAlpha);
      unpackedTable[hbyte0] = unpackedPixel;

      dst[dstPtr] = packedPixel;
      packedTable[hbyte0] = packedPixel;

      if (++dstPtr != dstEnd) {
        continue;
      }

      hbyte0 = 0;
    }

    for (;;) {
      if (storeRle) {
        // store_rle:
        final int limit = dstEnd - dstPtr;
        final int fill = hbyte0 < limit ? hbyte0 : limit;

        hbyte0 -= fill;
        dst.fillRange(dstPtr, dstPtr + fill, packedPixel);
        dstPtr += fill;

        if (dstPtr != dstEnd) {
          break;
        }
      }

      if (--h == 0) {
        return BLResultCode.kSuccess;
      }

      dstRow += dstStride;
      dstPtr = dstRow;
      dstEnd = dstPtr + w;

      // True if we are inside an unfinished QOI_OP_RUN that spans across two
      // or more rows.
      if (hbyte0 != 0) {
        storeRle = true;
        continue;
      }
      break;
    }
  }
}

BLResult _decoderReadFrameInternal(
    BLQoiDecoderImpl decoderImpl, BLImage imageOut, Uint8List bytes, int size) {
  if (size < _kQoiHeaderSize) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  const int start = 0;
  final int end = size;

  final int w = decoderImpl.imageInfo.size.w;
  final int h = decoderImpl.imageInfo.size.h;

  final int depth = decoderImpl.imageInfo.depth;
  final int format = depth == 32 ? BLFormat.kPRGB32 : BLFormat.kXRGB32;

  final int data = start + _kQoiHeaderSize;
  if (data >= end) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  final BLImageData imageData = BLImageData();
  BLResult r = imageOut.create(w, h, format);
  if (r != BLResultCode.kSuccess) return r;
  r = imageOut.makeMutable(imageData);
  if (r != BLResultCode.kSuccess) return r;

  final Uint32List dst = _u32View(imageData.pixelData!);
  final int dstRow = imageData.pixelOffset >> 2;
  final int dstStride = imageData.stride >> 2;

  final Uint32List packedTable = Uint32List(64);
  packedTable.fillRange(0, 64, depth == 32 ? 0 : 0xFF000000);

  final Int64List unpackedTable = Int64List(64);

  r = _decodeQoiData(depth == 32, dst, dstRow, dstStride, w, h, packedTable,
      unpackedTable, bytes, data, end);
  if (r != BLResultCode.kSuccess) return r;

  decoderImpl.bufferIndex = data - start;
  decoderImpl.frameIndex++;

  return BLResultCode.kSuccess;
}

// bl::Qoi::Decoder - Interface
// ============================

BLResult _decoderRestartImpl(BLImageDecoderImpl impl) {
  final BLQoiDecoderImpl decoderImpl = impl as BLQoiDecoderImpl;

  decoderImpl.lastResult = BLResultCode.kSuccess;
  decoderImpl.frameIndex = 0;
  decoderImpl.bufferIndex = 0;
  decoderImpl.imageInfo.reset();

  return BLResultCode.kSuccess;
}

BLResult _decoderReadInfoImpl(
    BLImageDecoderImpl impl, BLImageInfo? infoOut, Uint8List data, int size) {
  final BLQoiDecoderImpl decoderImpl = impl as BLQoiDecoderImpl;
  BLResult result = decoderImpl.lastResult;

  if (decoderImpl.bufferIndex == 0 && result == BLResultCode.kSuccess) {
    result = _decoderReadInfoInternal(decoderImpl, data, size);
    if (result != BLResultCode.kSuccess) {
      decoderImpl.lastResult = result;
    }
  }

  if (infoOut != null) {
    blImageInfoCopy(infoOut, decoderImpl.imageInfo);
  }

  return result;
}

BLResult _decoderReadFrameImpl(
    BLImageDecoderImpl impl, BLImage imageOut, Uint8List data, int size) {
  final BLQoiDecoderImpl decoderImpl = impl as BLQoiDecoderImpl;
  final BLResult r = _decoderReadInfoImpl(decoderImpl, null, data, size);
  if (r != BLResultCode.kSuccess) return r;

  if (decoderImpl.frameIndex != 0) {
    return blMakeError(BLResultCode.kErrorNoMoreData);
  }

  final BLResult result =
      _decoderReadFrameInternal(decoderImpl, imageOut, data, size);
  if (result != BLResultCode.kSuccess) {
    decoderImpl.lastResult = result;
  }
  return result;
}

BLResult _decoderCreateImpl(BLImageDecoderCore self) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageDecoder);
  final BLQoiDecoderImpl decoderImpl =
      BLQoiDecoderImpl(_qoiDecoderVirt, _qoiCodecInstance);
  final BLResult r = blObjectAllocImpl(self, info.bits, decoderImpl);
  if (r != BLResultCode.kSuccess) return r;

  return _decoderRestartImpl(decoderImpl);
}

BLResult _decoderDestroyImpl(BLObjectImpl impl) {
  final BLQoiDecoderImpl decoderImpl = impl as BLQoiDecoderImpl;

  decoderImpl.dtor();
  return blObjectFreeImpl(decoderImpl);
}

// bl::Qoi::Encoder - Interface
// ============================

/// `encodeQoiDataA8()`: returns the index past the encoded data.
///
/// QOI isn't good for compressing alpha-only images - we can optimize the
/// encoder's performance, but not the final size.
int _encodeQoiDataA8(Uint8List dst, int dstData, int w, int h, Uint8List src,
    int srcData, int srcStride) {
  // NOTE: Use an initial value which is not representable, because the
  // encoder/decoder starts with RGB==0, which would decode badly into RGBA
  // formats (the components would be zero and thus it would not be the same
  // as when used by Blend2D, which defaults to having RGB components the same
  // as 0xFF premultiplied).
  int pixel = 0xFFFFFFFF;
  final Uint16List pixelTable = Uint16List(64);

  for (int i = 0; i < 64; i++) {
    pixelTable[i] = 0xFFFF;
  }

  srcStride -= w;
  int x = w;

  for (;;) {
    int p = src[srcData++];

    // Run length encoding.
    if (p == pixel) {
      int n = 1;
      x--;

      for (;;) {
        final int prevX = x;

        while (x != 0) {
          p = src[srcData++];
          if (p != pixel) {
            break;
          }
          x--;
        }

        n += prevX - x;

        if (x == 0 && --h != 0) {
          srcData += srcStride;
          x = w;
        } else {
          break;
        }
      }

      do {
        final int run = n < 62 ? n : 62;
        dst[dstData++] = run + (_kQoiOpRun - 1);
        n -= run;
      } while (n != 0);

      if (x == 0) {
        return dstData;
      }
    }

    final int hash = _hashPixelA8(p);

    if (pixelTable[hash] == p) {
      dst[dstData++] = _kQoiOpIndex | hash;
    } else {
      pixelTable[hash] = p;

      dst[dstData + 0] = _kQoiOpRgba;
      dst[dstData + 1] = 0xFF;
      dst[dstData + 2] = 0xFF;
      dst[dstData + 3] = 0xFF;
      dst[dstData + 4] = p;
      dstData += 5;
    }

    pixel = p;

    if (--x != 0) {
      continue;
    }

    if (--h == 0) {
      return dstData;
    }

    srcData += srcStride;
    x = w;
  }
}

/// `encodeQoiDataXRGB32()`: [src] is a `Uint32List` view, [srcData] and
/// [srcStride] are in pixels.
int _encodeQoiDataXRGB32(Uint8List dst, int dstData, int w, int h,
    Uint32List src, int srcData, int srcStride) {
  int pixel = 0xFF000000;
  final Uint32List pixelTable = Uint32List(64);

  int x = w;
  srcStride -= w;

  for (;;) {
    int p = src[srcData] | 0xFF000000;
    srcData += 1;

    // Run length encoding.
    if (p == pixel) {
      int n = 1;
      x--;

      for (;;) {
        final int prevX = x;

        while (x != 0) {
          p = src[srcData] | 0xFF000000;
          srcData += 1;
          if (p != pixel) {
            break;
          }
          x--;
        }

        n += prevX - x;

        if (x == 0 && --h != 0) {
          srcData += srcStride;
          x = w;
        } else {
          break;
        }
      }

      do {
        final int run = n < 62 ? n : 62;
        dst[dstData++] = run + (_kQoiOpRun - 1);
        n -= run;
      } while (n != 0);

      if (x == 0) {
        return dstData;
      }
    }

    final int hash = _hashPixelRGBA32(p);

    if (pixelTable[hash] == p) {
      dst[dstData++] = _kQoiOpIndex | hash;
    } else {
      pixelTable[hash] = p;

      final int dr = ((p >> 16) & 0xFF) - ((pixel >> 16) & 0xFF);
      final int dg = ((p >> 8) & 0xFF) - ((pixel >> 8) & 0xFF);
      final int db = (p & 0xFF) - (pixel & 0xFF);

      int xr = (dr + 2) & 0xFF;
      int xg = (dg + 2) & 0xFF;
      int xb = (db + 2) & 0xFF;

      if ((xr | xg | xb) <= 0x3) {
        dst[dstData++] = _kQoiOpDiff | (xr << 4) | (xg << 2) | xb;
      } else {
        final int dgR = dr - dg;
        final int dgB = db - dg;

        xr = (dgR + 8) & 0xFF;
        xg = (dg + 32) & 0xFF;
        xb = (dgB + 8) & 0xFF;

        if ((xr | xb) <= 0xF && xg <= 0x3F) {
          dst[dstData + 0] = _kQoiOpLuma | xg;
          dst[dstData + 1] = (xr << 4) | xb;
          dstData += 2;
        } else {
          dst[dstData + 0] = _kQoiOpRgb;
          dst[dstData + 1] = (p >> 16) & 0xFF;
          dst[dstData + 2] = (p >> 8) & 0xFF;
          dst[dstData + 3] = p & 0xFF;
          dstData += 4;
        }
      }
    }

    pixel = p;

    if (--x != 0) {
      continue;
    }

    if (--h == 0) {
      return dstData;
    }

    srcData += srcStride;
    x = w;
  }
}

/// `encodeQoiDataPRGB32()` (see [_encodeQoiDataXRGB32] for the arguments).
int _encodeQoiDataPRGB32(Uint8List dst, int dstData, int w, int h,
    Uint32List src, int srcData, int srcStride) {
  final Uint32List rcp = commonTable.unpremultiplyRcp;

  int pixelPM = 0xFF000000;
  int pixelNP = 0xFF000000;
  final Uint32List pixelTable = Uint32List(64);

  int x = w;
  srcStride -= w;

  for (;;) {
    int pm = src[srcData];
    srcData += 1;

    // Run length encoding.
    if (pm == pixelPM) {
      int n = 1;
      x--;

      for (;;) {
        final int prevX = x;

        while (x != 0) {
          pm = src[srcData];
          srcData += 1;
          if (pm != pixelPM) {
            break;
          }
          x--;
        }

        n += prevX - x;

        if (x == 0 && --h != 0) {
          srcData += srcStride;
          x = w;
        } else {
          break;
        }
      }

      do {
        final int run = n < 62 ? n : 62;
        dst[dstData++] = run + (_kQoiOpRun - 1);
        n -= run;
      } while (n != 0);

      if (x == 0) {
        return dstData;
      }
    }

    final int np = _cvtArgb32FromPrgb32(pm, rcp);
    final int hash = _hashPixelRGBA32(np);

    if (pixelTable[hash] == np) {
      dst[dstData++] = _kQoiOpIndex | hash;
    } else {
      pixelTable[hash] = np;

      // To use delta, the previous pixel needs to have the same alpha value
      // unfortunately.
      if ((pixelNP >>> 24) == (np >>> 24)) {
        final int dr = ((np >> 16) & 0xFF) - ((pixelNP >> 16) & 0xFF);
        final int dg = ((np >> 8) & 0xFF) - ((pixelNP >> 8) & 0xFF);
        final int db = (np & 0xFF) - (pixelNP & 0xFF);

        int xr = (dr + 2) & 0xFF;
        int xg = (dg + 2) & 0xFF;
        int xb = (db + 2) & 0xFF;

        if ((xr | xg | xb) <= 0x3) {
          dst[dstData++] = _kQoiOpDiff | (xr << 4) | (xg << 2) | xb;
        } else {
          final int dgR = dr - dg;
          final int dgB = db - dg;

          xr = (dgR + 8) & 0xFF;
          xg = (dg + 32) & 0xFF;
          xb = (dgB + 8) & 0xFF;

          if ((xr | xb) <= 0xF && xg <= 0x3F) {
            dst[dstData + 0] = _kQoiOpLuma | xg;
            dst[dstData + 1] = (xr << 4) | xb;
            dstData += 2;
          } else {
            dst[dstData + 0] = _kQoiOpRgb;
            dst[dstData + 1] = (np >> 16) & 0xFF;
            dst[dstData + 2] = (np >> 8) & 0xFF;
            dst[dstData + 3] = np & 0xFF;
            dstData += 4;
          }
        }
      } else {
        dst[dstData + 0] = _kQoiOpRgba;
        dst[dstData + 1] = (np >> 16) & 0xFF;
        dst[dstData + 2] = (np >> 8) & 0xFF;
        dst[dstData + 3] = np & 0xFF;
        dst[dstData + 4] = np >>> 24;
        dstData += 5;
      }
    }

    pixelPM = pm;
    pixelNP = np;

    if (--x != 0) {
      continue;
    }

    if (--h == 0) {
      return dstData;
    }

    srcData += srcStride;
    x = w;
  }
}

BLResult _encoderRestartImpl(BLImageEncoderImpl impl) {
  final BLQoiEncoderImpl encoderImpl = impl as BLQoiEncoderImpl;
  encoderImpl.lastResult = BLResultCode.kSuccess;
  encoderImpl.frameIndex = 0;
  encoderImpl.bufferIndex = 0;
  return BLResultCode.kSuccess;
}

BLResult _encoderWriteFrameImpl(
    BLImageEncoderImpl impl, BLArrayCore dst, BLImage img) {
  final BLQoiEncoderImpl encoderImpl = impl as BLQoiEncoderImpl;
  if (encoderImpl.lastResult != BLResultCode.kSuccess) {
    return encoderImpl.lastResult;
  }

  if (img.isEmpty) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLImageData imageData = BLImageData();
  BLResult r = img.getData(imageData);
  if (r != BLResultCode.kSuccess) return r;

  final int w = imageData.size.w;
  final int h = imageData.size.h;
  final int format = imageData.format;

  final int channels = format == BLFormat.kXRGB32 ? 3 : 4;
  final int maxBytesPerEncodedPixel = channels + 1;

  // NOTE: This should never overflow.
  final int maxSize =
      w * h * maxBytesPerEncodedPixel + _kQoiHeaderSize + _kQoiEndMarkerSize;

  final BLArrayDataOut out = BLArrayDataOut();
  r = blArrayModifyOp(dst, BLModifyOp.kAssignFit, maxSize, out);
  if (r != BLResultCode.kSuccess) return r;

  final Uint8List dstBytes = ArrayInternal.getBytes(dst);
  final int dstData = out.index;

  int dstPtr = dstData;
  for (int i = 0; i < _kQoiMagicSize; i++) {
    dstBytes[dstPtr + i] = _qoiMagic[i];
  }
  _writeU32BE(dstBytes, dstPtr + 4, w);
  _writeU32BE(dstBytes, dstPtr + 8, h);
  dstBytes[dstPtr + 12] = channels;
  dstBytes[dstPtr + 13] = 0;
  dstPtr += 14;

  final Uint8List srcPixels = imageData.pixelData!;
  final int srcLine = imageData.pixelOffset;

  switch (format) {
    case BLFormat.kA8:
      dstPtr = _encodeQoiDataA8(
          dstBytes, dstPtr, w, h, srcPixels, srcLine, imageData.stride);

    case BLFormat.kXRGB32:
      dstPtr = _encodeQoiDataXRGB32(dstBytes, dstPtr, w, h, _u32View(srcPixels),
          srcLine >> 2, imageData.stride >> 2);

    case BLFormat.kPRGB32:
      dstPtr = _encodeQoiDataPRGB32(dstBytes, dstPtr, w, h, _u32View(srcPixels),
          srcLine >> 2, imageData.stride >> 2);

    default:
      ArrayInternal.setSize(dst, 0);
      return blMakeError(BLResultCode.kErrorInvalidState);
  }

  for (int i = 0; i < _kQoiEndMarkerSize; i++) {
    dstBytes[dstPtr + i] = _qoiEndMarker[i];
  }
  dstPtr += _kQoiEndMarkerSize;

  ArrayInternal.setSize(dst, dstPtr - dstData);
  return BLResultCode.kSuccess;
}

BLResult _encoderCreateImpl(BLImageEncoderCore self) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageEncoder);
  final BLQoiEncoderImpl encoderImpl =
      BLQoiEncoderImpl(_qoiEncoderVirt, _qoiCodecInstance);
  final BLResult r = blObjectAllocImpl(self, info.bits, encoderImpl);
  if (r != BLResultCode.kSuccess) return r;

  return _encoderRestartImpl(encoderImpl);
}

BLResult _encoderDestroyImpl(BLObjectImpl impl) {
  final BLQoiEncoderImpl encoderImpl = impl as BLQoiEncoderImpl;

  encoderImpl.dtor();
  return blObjectFreeImpl(encoderImpl);
}

// bl::Qoi::Codec - Interface
// ==========================

BLResult _codecDestroyImpl(BLObjectImpl impl) {
  // Built-in codecs are never destroyed.
  return BLResultCode.kSuccess;
}

int _codecInspectDataImpl(BLImageCodecImpl impl, Uint8List data, int size) {
  if (size == 0) return 0;

  final int magicSize = size < _kQoiMagicSize ? size : _kQoiMagicSize;
  if (!_matchMagic(data, magicSize)) return 0;

  if (size < 12) return magicSize;

  final int w = _readU32BE(data, 4);
  final int h = _readU32BE(data, 8);

  if (w == 0 || h == 0) return 0;

  if (size < 14) return magicSize + 1;

  final int channels = data[12];
  final int colorspace = data[13];

  if (channels != 3 && channels != 4) return 0;

  if (colorspace > 1) return 0;

  // A valid QOI header.
  return 100;
}

BLResult _codecCreateDecoderImpl(
    BLImageCodecImpl impl, BLImageDecoderCore dst) {
  final BLImageDecoderCore tmp = BLImageDecoderCore();
  final BLResult r = _decoderCreateImpl(tmp);
  if (r != BLResultCode.kSuccess) return r;
  return blImageDecoderAssignMove(dst, tmp);
}

BLResult _codecCreateEncoderImpl(
    BLImageCodecImpl impl, BLImageEncoderCore dst) {
  final BLImageEncoderCore tmp = BLImageEncoderCore();
  final BLResult r = _encoderCreateImpl(tmp);
  if (r != BLResultCode.kSuccess) return r;
  return blImageEncoderAssignMove(dst, tmp);
}

// bl::Qoi::Codec - Runtime Registration
// =====================================

/// `qoi_codec_on_init()`.
void qoiCodecOnInit(BLRuntimeContext rt, BLArray<BLImageCodec> codecs) {
  // Initialize QOI codec.
  _qoiCodec.features = BLImageCodecFeatures.kRead |
      BLImageCodecFeatures.kWrite |
      BLImageCodecFeatures.kLossless;
  _qoiCodec.name.assign('QOI');
  _qoiCodec.vendor.assign('Blend2D');
  _qoiCodec.mimeType.assign('image/qoi');
  _qoiCodec.extensions.assign('qoi');

  _qoiCodecInstance.d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageCodec), _qoiCodec);

  codecs.append(BLImageCodec.view(_qoiCodecInstance.d));
}
