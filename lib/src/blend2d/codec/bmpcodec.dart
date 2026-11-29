// Port of blend2d/codec/bmpcodec_p.h and bmpcodec.cpp (BMP codec).
//
// The BMP headers (`BmpFileHeader`, `BmpInfoHeader` - a union of the OS/2
// and Windows headers) are kept as little endian bytes ([ByteData]) with
// accessors for the fields used, which preserves upstream's union semantics
// (the decoder `memcpy`s `header_size` bytes into the union and converts the
// OS/2 header in place).
//
// Pixels are written as 32-bit words through a `Uint32List` view of the
// image (images created by `BLImage::create()` start at a 4-byte aligned
// index with a stride that is a multiple of 4; all Dart targets are little
// endian like the hosts upstream's `MemOps::writeU32a()` is used on here).
//
// DEVIATION (upstream bug, proven with an AddressSanitizer build of
// upstream - heap-buffer-overflow WRITE in `decodeRLE8()`, see
// tool/upstream_blend2d/codec_dump.cpp, section `bmp_rle_move_overflow`):
// `decodeRLE4()` / `decodeRLE8()` handle a "move" escape whose target row
// is the last row + 1 (`to_y == h`) by filling the remaining rows and then
// writing `to_x` background pixels into row `h`, which is outside of the
// image (a heap buffer overflow before the pixel data of bottom-up images
// and after it for top-down images). The port doesn't write pixels of row
// `h` (all pixels of the image are the same as upstream's).

import 'dart:typed_data';

import '../core/api.dart';
import '../core/array.dart';
import '../core/format.dart';
import '../core/image.dart';
import '../core/imagecodec.dart';
import '../core/imagedecoder.dart';
import '../core/imageencoder.dart';
import '../core/object.dart';
import '../core/pixelconverter.dart';
import '../core/result.dart';
import '../core/runtime.dart';
import '../support/intops.dart';

// bl::Bmp - Constants
// ===================

const int kHeaderSizeOS2_V1 = 12;
const int kHeaderSizeWIN_V1 = 40;
const int kHeaderSizeWIN_V2 = 52;
const int kHeaderSizeWIN_V3 = 56;
const int kHeaderSizeWIN_V4 = 108;

/// `kHeaderSizeWIN_V5` - 12 upstream (the size of the V5 header is 124, so
/// V5 bitmaps are refused as an unknown format; kept as is).
const int kHeaderSizeWIN_V5 = 12;

const int kCompressionRGB = 0;
const int kCompressionRLE8 = 1;
const int kCompressionRLE4 = 2;
const int kCompressionBitFields = 3;
const int kCompressionJPEG = 4;
const int kCompressionPNG = 5;
const int kCompressionAlphaBitFields = 6;
const int kCompressionCMYK = 11;
const int kCompressionCMYK_RLE8 = 12;
const int kCompressionCMYK_RLE4 = 1;
const int kCompressionValueCount = 13;

const int kColorSpaceCalibratedRGB = 0;
const int kColorSpaceDD_RGB = 1;
const int kColorSpaceDD_CMYK = 2;

const int kRleLine = 0;
const int kRleStop = 1;
const int kRleMove = 2;
const int kRleCount = 3;

/// Specification describes that skipped pixels contain background color,
/// transparent for us.
const int kRleBackground = 0;

/// `BmpFileHeader` [12 Bytes] (the signature is separate).
final class BmpFileHeader {
  /// Bitmap file size in bytes.
  int fileSize = 0;

  /// Reserved, should be zero.
  int reserved = 0;

  /// Offset to image data (54, 124, ...).
  int imageOffset = 0;

  void reset() {
    fileSize = 0;
    reserved = 0;
    imageOffset = 0;
  }

  /// `memcpy(this, data, 12)`.
  void read(Uint8List data, int offset) {
    final ByteData bd = ByteData.sublistView(data, offset, offset + 12);
    fileSize = bd.getUint32(0, Endian.little);
    reserved = bd.getUint32(4, Endian.little);
    imageOffset = bd.getUint32(8, Endian.little);
  }
}

/// `BmpInfoHeader` - all bitmap headers in one union (124 bytes, the size of
/// `BmpInfoHeader::Win`).
final class BmpInfoHeader {
  static const int kSize = 124;

  final Uint8List bytes = Uint8List(kSize);
  late final ByteData _bd = bytes.buffer.asByteData();

  void reset() => bytes.fillRange(0, kSize, 0);

  /// `memcpy(this, data, size)`.
  void read(Uint8List data, int offset, int size) =>
      bytes.setRange(0, size, data, offset);

  int get headerSize => _bd.getUint32(0, Endian.little);
  set headerSize(int v) => _bd.setUint32(0, v, Endian.little);

  // OS/2 header.
  int get os2Width => _bd.getInt16(4, Endian.little);
  int get os2Height => _bd.getInt16(6, Endian.little);
  int get os2Planes => _bd.getUint16(8, Endian.little);
  int get os2BitsPerPixel => _bd.getUint16(10, Endian.little);

  // Windows header.
  int get winWidth => _bd.getInt32(4, Endian.little);
  set winWidth(int v) => _bd.setInt32(4, v, Endian.little);
  int get winHeight => _bd.getInt32(8, Endian.little);
  set winHeight(int v) => _bd.setInt32(8, v, Endian.little);
  int get winPlanes => _bd.getUint16(12, Endian.little);
  set winPlanes(int v) => _bd.setUint16(12, v, Endian.little);
  int get winBitsPerPixel => _bd.getUint16(14, Endian.little);
  set winBitsPerPixel(int v) => _bd.setUint16(14, v, Endian.little);
  int get winCompression => _bd.getUint32(16, Endian.little);
  set winCompression(int v) => _bd.setUint32(16, v, Endian.little);
  int get winImageSize => _bd.getUint32(20, Endian.little);
  set winImageSize(int v) => _bd.setUint32(20, v, Endian.little);
  int get winColorsUsed => _bd.getUint32(32, Endian.little);
  set winColorsUsed(int v) => _bd.setUint32(32, v, Endian.little);

  /// `masks[i]` (r, g, b, a).
  int mask(int i) => _bd.getUint32(40 + i * 4, Endian.little);
  void setMask(int i, int v) => _bd.setUint32(40 + i * 4, v, Endian.little);

  int get winAMask => mask(3);

  set winColorspace(int v) => _bd.setUint32(56, v, Endian.little);
}

/// `BLBmpDecoderImpl`.
final class BLBmpDecoderImpl extends BLImageDecoderImpl {
  final BLImageInfo imageInfo = BLImageInfo();
  final BmpFileHeader file = BmpFileHeader();
  final BmpInfoHeader info = BmpInfoHeader();
  final BLFormatInfo fmt = BLFormatInfo();
  int stride = 0;

  BLBmpDecoderImpl(super.virt, super.codec);
}

/// `BLBmpEncoderImpl`.
final class BLBmpEncoderImpl extends BLImageEncoderImpl {
  BLBmpEncoderImpl(super.virt, super.codec);
}

/// `BLBmpCodecImpl`.
final class BLBmpCodecImpl extends BLImageCodecImpl {
  BLBmpCodecImpl(super.virt);
}

// bl::Bmp::Codec - Globals
// ========================

final BLBmpCodecImpl _bmpCodec = BLBmpCodecImpl(_bmpCodecVirt);
final BLImageCodecCore _bmpCodecInstance = BLImageCodecCore();

const BLImageCodecVirt _bmpCodecVirt = BLImageCodecVirt(
  destroy: _codecDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  inspectData: _codecInspectDataImpl,
  createDecoder: _codecCreateDecoderImpl,
  createEncoder: _codecCreateEncoderImpl,
);

const BLImageDecoderVirt _bmpDecoderVirt = BLImageDecoderVirt(
  destroy: _decoderDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  restart: _decoderRestartImpl,
  readInfo: _decoderReadInfoImpl,
  readFrame: _decoderReadFrameImpl,
);

const BLImageEncoderVirt _bmpEncoderVirt = BLImageEncoderVirt(
  destroy: _encoderDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  restart: _encoderRestartImpl,
  writeFrame: _encoderWriteFrameImpl,
);

/// `kBMPCompressionNameData` + `kBMPCompressionNameIndex`.
const List<String> _kBmpCompressionNames = <String>[
  'RGB', // #0
  'RLE8', // #1
  'RLE4', // #2
  'BitFields', // #3
  'JPEG', // #4
  'PNG', // #5
  'AlphaBitFields', // #6
  '', // #7
  '', // #8
  '', // #9
  '', // #10
  'CMYK', // #11
  'CMYK_RLE8', // #12
  '', // #13 (termination)
];

// bl::Bmp::Decoder - Utilities
// ============================

bool _checkHeaderSize(int headerSize) =>
    headerSize == kHeaderSizeOS2_V1 ||
    headerSize == kHeaderSizeWIN_V1 ||
    headerSize == kHeaderSizeWIN_V2 ||
    headerSize == kHeaderSizeWIN_V3 ||
    headerSize == kHeaderSizeWIN_V4 ||
    headerSize == kHeaderSizeWIN_V5;

bool _checkDepth(int depth) =>
    depth == 1 ||
    depth == 4 ||
    depth == 8 ||
    depth == 16 ||
    depth == 24 ||
    depth == 32;

bool _checkImageSize(int w, int h) =>
    (w & 0xFFFFFFFF) <= BLRuntimeLimits.kMaxImageSize &&
    (h & 0xFFFFFFFF) <= BLRuntimeLimits.kMaxImageSize;

bool _checkBitMasks(BmpInfoHeader info, int n) {
  int combined = 0;

  for (int i = 0; i < n; i++) {
    final int m = info.mask(i);

    // RGB masks can't be zero.
    if (m == 0 && i != 3) {
      return false;
    }

    // Mask has to have consecutive bits set, masks like 000110011 are not
    // allowed.
    if (m != 0 && !IntOps.isBitMaskConsecutive32(m)) {
      return false;
    }

    // Mask can't overlap with other.
    if ((combined & m) != 0) {
      return false;
    }

    combined |= m;
  }

  return true;
}

int _min(int a, int b) => a < b ? a : b;

// bl::Bmp::Decoder - RLE4
// =======================

/// `decodeRLE4()`: [dst] is a `Uint32List` view of the pixels, [dstLine] and
/// [dstStride] are in pixels; [p] is the index of the RLE data in [src] and
/// [size] its size.
BLResult _decodeRLE4(Uint32List dst, int dstLine, int dstStride, Uint8List src,
    int p, int size, int w, int h, Uint32List pal) {
  int dstData = dstLine;
  final int end = p + size;

  int x = 0;
  int y = 0;

  for (;;) {
    if (end - p < 2) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    int b0 = src[p];
    int b1 = src[p + 1];
    p += 2;

    if (b0 != 0) {
      // RLE_FILL (b0 = Size, b1 = Pattern).
      final int c0 = pal[b1 >> 4];
      final int c1 = pal[b1 & 15];

      int i = _min(b0, w - x);
      for (x += i; i >= 2; i -= 2, dstData += 2) {
        dst[dstData + 0] = c0;
        dst[dstData + 1] = c1;
      }

      if (i != 0) {
        dst[dstData + 0] = c0;
        dstData += 1;
      }
    } else if (b1 >= kRleCount) {
      // Absolute (b1 = Size).
      int i = _min(b1, w - x);
      final int reqBytes = ((b1 + 3) >> 1) & ~1;

      if (end - p < reqBytes) {
        return blMakeError(BLResultCode.kErrorDataTruncated);
      }

      for (x += i; i >= 4; i -= 4, dstData += 4) {
        b0 = src[p];
        b1 = src[p + 1];
        p += 2;

        dst[dstData + 0] = pal[b0 >> 4];
        dst[dstData + 1] = pal[b0 & 15];
        dst[dstData + 2] = pal[b1 >> 4];
        dst[dstData + 3] = pal[b1 & 15];
      }

      if (i != 0) {
        b0 = src[p];
        b1 = src[p + 1];
        p += 2;

        dst[dstData] = pal[b0 >> 4];
        dstData += 1;

        if (--i != 0) {
          dst[dstData] = pal[b0 & 15];
          dstData += 1;

          if (--i != 0) {
            dst[dstData] = pal[b1 >> 4];
            dstData += 1;
          }
        }
      }
    } else {
      // RLE_SKIP (fill by a background pixel).
      int toX = x;
      int toY = y;

      if (b1 == kRleLine) {
        toX = 0;
        toY++;
      } else if (b1 == kRleMove) {
        if (end - p < 2) {
          return blMakeError(BLResultCode.kErrorDataTruncated);
        }

        toX += src[p];
        toY += src[p + 1];
        p += 2;

        if (toX > w || toY > h) {
          return blMakeError(BLResultCode.kErrorDecompressionFailed);
        }
      } else {
        toX = 0;
        toY = h;
      }

      for (; y < toY; y++) {
        for (x = w - x; x != 0; x--, dstData += 1) {
          dst[dstData] = kRleBackground;
        }

        dstLine += dstStride;
        dstData = dstLine;
      }

      // DEVIATION: upstream writes these pixels into row `h` (outside of the
      // image) when `y == h` (see the file comment).
      if (y != h) {
        for (; x < toX; x++, dstData += 1) {
          dst[dstData] = kRleBackground;
        }
      }

      if (b1 == kRleStop || y == h) {
        return BLResultCode.kSuccess;
      }
    }
  }
}

// bl::Bmp::Decoder - RLE8
// =======================

/// `decodeRLE8()` (see [_decodeRLE4] for the arguments).
BLResult _decodeRLE8(Uint32List dst, int dstLine, int dstStride, Uint8List src,
    int p, int size, int w, int h, Uint32List pal) {
  int dstData = dstLine;
  final int end = p + size;

  int x = 0;
  int y = 0;

  for (;;) {
    if (end - p < 2) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    int b0 = src[p];
    int b1 = src[p + 1];
    p += 2;

    if (b0 != 0) {
      // RLE_FILL (b0 = Size, b1 = Pattern).
      final int c0 = pal[b1];
      int i = _min(b0, w - x);

      for (x += i; i != 0; i--, dstData += 1) {
        dst[dstData] = c0;
      }
    } else if (b1 >= kRleCount) {
      // Absolute (b1 = Size).
      int i = _min(b1, w - x);
      final int reqBytes = ((b1 + 1) >> 1) << 1;

      if (end - p < reqBytes) {
        return blMakeError(BLResultCode.kErrorDataTruncated);
      }

      for (x += i; i >= 2; i -= 2, dstData += 2) {
        b0 = src[p];
        b1 = src[p + 1];
        p += 2;

        dst[dstData + 0] = pal[b0];
        dst[dstData + 1] = pal[b1];
      }

      if (i != 0) {
        b0 = src[p];
        p += 2;

        dst[dstData] = pal[b0];
        dstData += 1;
      }
    } else {
      // RLE_SKIP (fill by a background pixel).
      int toX = x;
      int toY = y;

      if (b1 == kRleLine) {
        toX = 0;
        toY++;
      } else if (b1 == kRleMove) {
        if (end - p < 2) {
          return blMakeError(BLResultCode.kErrorDataTruncated);
        }

        toX += src[p];
        toY += src[p + 1];
        p += 2;

        if (toX > w || toY > h) {
          return blMakeError(BLResultCode.kErrorDecompressionFailed);
        }
      } else {
        toX = 0;
        toY = h;
      }

      for (; y < toY; y++) {
        for (x = w - x; x != 0; x--, dstData += 1) {
          dst[dstData] = kRleBackground;
        }

        dstLine += dstStride;
        dstData = dstLine;
      }

      // DEVIATION: upstream writes these pixels into row `h` (outside of the
      // image) when `y == h` (see the file comment).
      if (y != h) {
        for (; x < toX; x++, dstData += 1) {
          dst[dstData] = kRleBackground;
        }
      }

      if (b1 == kRleStop || y == h) {
        return BLResultCode.kSuccess;
      }
    }
  }
}

// bl::Bmp::Decoder - Read Info (Internal)
// =======================================

BLResult _decoderReadInfoInternal(
    BLBmpDecoderImpl decoderImpl, Uint8List bytes, int size) {
  // Signature + BmpFile header + BmpInfo header size (18 bytes total).
  const int kBmpMinSize = 2 + 12 + 4;

  if (size < kBmpMinSize) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  // Read BMP file signature.
  if (bytes[0] != 0x42 || bytes[1] != 0x4D) {
    return blMakeError(BLResultCode.kErrorInvalidSignature);
  }

  const int start = 0;
  final int end = size;

  // Read BMP file header.
  decoderImpl.file.read(bytes, 2);
  int data = 2 + 12;

  // First check if the header is supported by the decoder.
  final int headerSize = _readU32LE(bytes, data);
  final int fileAndInfoHeaderSize = 14 + headerSize;

  if (!_checkHeaderSize(headerSize)) {
    return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
  }

  // Read BMP info header.
  if (end - data < headerSize) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  final BmpInfoHeader info = decoderImpl.info;
  info.read(bytes, data, headerSize);
  data += headerSize;

  int w, h;
  int depth;
  int planeCount;
  int compression = kCompressionRGB;
  bool rleUsed = false;

  if (headerSize == kHeaderSizeOS2_V1) {
    // Handle OS/2 BMP.
    w = info.os2Width;
    h = info.os2Height;
    depth = info.os2BitsPerPixel;
    planeCount = info.os2Planes;

    // Convert to Windows BMP, there is no difference except the header.
    info.winWidth = w;
    info.winHeight = h;
    info.winPlanes = planeCount;
    info.winBitsPerPixel = depth;
    info.winCompression = compression;
  } else {
    // Handle Windows BMP.
    w = info.winWidth;
    h = info.winHeight;
    depth = info.winBitsPerPixel;
    planeCount = info.winPlanes;
    compression = info.winCompression;
  }

  // Verify whether input data is ok.
  if (h == -0x80000000 || w <= 0) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  if (planeCount != 1) {
    return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
  }

  if (h < 0) {
    h = -h;
  }

  final BLImageInfo imageInfo = decoderImpl.imageInfo;
  imageInfo.size.reset(w, h);
  imageInfo.depth = depth & 0xFFFF;
  imageInfo.planeCount = planeCount & 0xFFFF;
  imageInfo.frameCount = 1;

  imageInfo.format = 'BMP';
  imageInfo.compression = _kBmpCompressionNames[
      compression < kCompressionValueCount
          ? compression
          : kCompressionValueCount];

  // Check if the compression field is correct when depth <= 8.
  if (compression != kCompressionRGB) {
    if (depth <= 8) {
      rleUsed = (depth == 4 && compression == kCompressionRLE4) |
          (depth == 8 && compression == kCompressionRLE8);

      if (!rleUsed) {
        return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
      }
    }
  }

  if (decoderImpl.file.imageOffset < fileAndInfoHeaderSize) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  // Check if the size is valid.
  if (!_checkImageSize(imageInfo.size.w, imageInfo.size.h)) {
    return blMakeError(BLResultCode.kErrorImageTooLarge);
  }

  // Check if the depth is valid.
  if (!_checkDepth(imageInfo.depth)) {
    return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
  }

  // Calculate a stride aligned to 32 bits.
  final OverflowFlag of = OverflowFlag();
  final int stride = (((w * depth + 7) ~/ 8) + 3) & ~3;
  final int imageSize =
      IntOps.mulOverflowU32(stride & 0xFFFFFFFF, h & 0xFFFFFFFF, of);

  if (stride >= 0xFFFFFFFF || of.isSet) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  decoderImpl.stride = stride;

  // 1. OS/2 format doesn't specify image_size, it's always calculated.
  // 2. BMP allows `image_size` to be zero in case of uncompressed bitmaps.
  if (headerSize == kHeaderSizeOS2_V1 || (info.winImageSize == 0 && !rleUsed)) {
    info.winImageSize = imageSize;
  }

  // Check if the `image_size` matches the calculated one. It's malformed if
  // it doesn't.
  if (!rleUsed && info.winImageSize < imageSize) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  final BLFormatInfo fmt = decoderImpl.fmt;
  fmt.depth = depth;
  if (depth <= 8) {
    fmt.flags = BLFormatFlags.kRGB | BLFormatFlags.kIndexed;
  } else {
    fmt.flags = BLFormatFlags.kRGB;

    if (depth == 16) {
      fmt.rSize = 5;
      fmt.rShift = 10;
      fmt.gSize = 5;
      fmt.gShift = 5;
      fmt.bSize = 5;
      fmt.bShift = 0;
    }

    if (depth == 24 || depth == 32) {
      fmt.rSize = 8;
      fmt.rShift = 16;
      fmt.gSize = 8;
      fmt.gShift = 8;
      fmt.bSize = 8;
      fmt.bShift = 0;
    }
  }

  bool hasBitFields = depth > 8 && headerSize >= kHeaderSizeWIN_V2;
  if (headerSize == kHeaderSizeWIN_V1) {
    // Use BITFIELDS if specified.
    if (compression == kCompressionBitFields ||
        compression == kCompressionAlphaBitFields) {
      final int channels =
          3 + (compression == kCompressionAlphaBitFields ? 1 : 0);
      if (depth != 16 && depth != 32) {
        return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
      }

      if (end - data < channels * 4) {
        return blMakeError(BLResultCode.kErrorDataTruncated);
      }

      for (int i = 0; i < channels; i++) {
        info.setMask(i, _readU32LE(bytes, data + i * 4));
      }

      hasBitFields = true;
      data += channels * 4;
    }
  }

  if (hasBitFields) {
    // BitFields provided by info header must be continuous and
    // non-overlapping.
    if (!_checkBitMasks(info, 4)) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    FormatInternal.assignAbsoluteMasks(
        fmt, <int>[info.mask(0), info.mask(1), info.mask(2), info.mask(3)]);
    if (info.winAMask != 0) {
      fmt.addFlags(BLFormatFlags.kAlpha | BLFormatFlags.kPremultiplied);
    }
  }

  decoderImpl.bufferIndex = data - start;
  return BLResultCode.kSuccess;
}

int _readU32LE(Uint8List p, int o) =>
    p[o] | (p[o + 1] << 8) | (p[o + 2] << 16) | (p[o + 3] << 24);

BLResult _decoderReadFrameInternal(
    BLBmpDecoderImpl decoderImpl, BLImage imageOut, Uint8List bytes, int size) {
  // Image info.
  final int w = decoderImpl.imageInfo.size.w;
  final int h = decoderImpl.imageInfo.size.h;

  final int format =
      decoderImpl.fmt.sizes[3] != 0 ? BLFormat.kPRGB32 : BLFormat.kXRGB32;
  final int depth = decoderImpl.imageInfo.depth;
  final BmpInfoHeader info = decoderImpl.info;
  final int fileAndInfoHeaderSize = 14 + info.headerSize;

  if (size < fileAndInfoHeaderSize) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  // Palette.
  final Uint32List pal = Uint32List(256);
  int palSize;

  if (depth <= 8) {
    int pPal = fileAndInfoHeaderSize;
    palSize = decoderImpl.file.imageOffset - fileAndInfoHeaderSize;

    final int palEntitySize = info.headerSize == kHeaderSizeOS2_V1 ? 3 : 4;
    int palBytesTotal;

    palSize = _min(palSize ~/ palEntitySize, 256);
    palBytesTotal = palSize * palEntitySize;

    if (size - pPal < palBytesTotal) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    // Stored as BGR|BGR (OS/2) or BGRX|BGRX (Windows).
    int i = 0;
    while (i < palSize) {
      pal[i++] = 0xFF000000 |
          (bytes[pPal + 2] << 16) |
          (bytes[pPal + 1] << 8) |
          bytes[pPal + 0];
      pPal += palEntitySize;
    }

    // All remaining entries should be opaque black.
    while (i < 256) {
      pal[i++] = 0xFF000000;
    }
  }

  // Move the cursor to the beginning of the image data and check if the
  // whole image content specified by `info.win.image_size` is present in the
  // buffer.
  final int imageOffset = decoderImpl.file.imageOffset;
  if (imageOffset >= size || size - imageOffset < info.winImageSize) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  final int data = imageOffset;

  // Make sure that the destination image has the correct pixel format and
  // size.
  final BLImageData imageData = BLImageData();
  BLResult r = imageOut.create(w, h, format);
  if (r != BLResultCode.kSuccess) return r;
  r = imageOut.makeMutable(imageData);
  if (r != BLResultCode.kSuccess) return r;

  final Uint8List dstPixels = imageData.pixelData!;
  int dstLine = imageData.pixelOffset;
  int dstStride = imageData.stride;

  // Flip vertically.
  if (info.winHeight > 0) {
    dstLine += (h - 1) * dstStride;
    dstStride = -dstStride;
  }

  // Decode.
  if (depth == 4 && info.winCompression == kCompressionRLE4) {
    r = _decodeRLE4(_u32View(dstPixels), dstLine >> 2, dstStride >> 2, bytes,
        data, info.winImageSize, w, h, pal);
    if (r != BLResultCode.kSuccess) return r;
  } else if (depth == 8 && info.winCompression == kCompressionRLE8) {
    r = _decodeRLE8(_u32View(dstPixels), dstLine >> 2, dstStride >> 2, bytes,
        data, info.winImageSize, w, h, pal);
    if (r != BLResultCode.kSuccess) return r;
  } else {
    final BLPixelConverter pc = BLPixelConverter();

    if (depth <= 8) {
      decoderImpl.fmt.palette = pal;
    }

    r = pc.create(
        blFormatInfo[format],
        decoderImpl.fmt,
        BLPixelConverterCreateFlags.kDontCopyPalette |
            BLPixelConverterCreateFlags.kAlterablePalette);
    if (r != BLResultCode.kSuccess) return r;
    pc.convertRect(
        dstPixels, dstLine, dstStride, bytes, data, decoderImpl.stride, w, h);

    if (depth <= 8) {
      decoderImpl.fmt.palette = null;
    }

    // `~BLPixelConverter()`.
    pc.destroy();
  }

  decoderImpl.bufferIndex = data;
  decoderImpl.frameIndex++;

  return BLResultCode.kSuccess;
}

/// A `Uint32List` view of the pixel bytes of an image created by Blend2D.
Uint32List _u32View(Uint8List pixels) =>
    pixels.buffer.asUint32List(pixels.offsetInBytes, pixels.lengthInBytes >> 2);

// bl::Bmp::Decoder - Interface
// ============================

BLResult _decoderRestartImpl(BLImageDecoderImpl impl) {
  final BLBmpDecoderImpl decoderImpl = impl as BLBmpDecoderImpl;

  decoderImpl.lastResult = BLResultCode.kSuccess;
  decoderImpl.frameIndex = 0;
  decoderImpl.bufferIndex = 0;
  decoderImpl.imageInfo.reset();
  decoderImpl.file.reset();
  decoderImpl.info.reset();
  decoderImpl.fmt.reset();
  decoderImpl.stride = 0;

  return BLResultCode.kSuccess;
}

BLResult _decoderReadInfoImpl(
    BLImageDecoderImpl impl, BLImageInfo? infoOut, Uint8List data, int size) {
  final BLBmpDecoderImpl decoderImpl = impl as BLBmpDecoderImpl;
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
  final BLBmpDecoderImpl decoderImpl = impl as BLBmpDecoderImpl;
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
  final BLBmpDecoderImpl decoderImpl =
      BLBmpDecoderImpl(_bmpDecoderVirt, _bmpCodecInstance);
  final BLResult r = blObjectAllocImpl(self, info.bits, decoderImpl);
  if (r != BLResultCode.kSuccess) return r;

  return _decoderRestartImpl(decoderImpl);
}

BLResult _decoderDestroyImpl(BLObjectImpl impl) {
  final BLBmpDecoderImpl decoderImpl = impl as BLBmpDecoderImpl;

  decoderImpl.dtor();
  return blObjectFreeImpl(decoderImpl);
}

// bl::Bmp::Encoder - Interface
// ============================

BLResult _encoderRestartImpl(BLImageEncoderImpl impl) {
  final BLBmpEncoderImpl encoderImpl = impl as BLBmpEncoderImpl;
  encoderImpl.lastResult = BLResultCode.kSuccess;
  encoderImpl.frameIndex = 0;
  encoderImpl.bufferIndex = 0;
  return BLResultCode.kSuccess;
}

BLResult _encoderWriteFrameImpl(
    BLImageEncoderImpl impl, BLArrayCore dst, BLImage img) {
  final BLBmpEncoderImpl encoderImpl = impl as BLBmpEncoderImpl;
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

  int headerSize = kHeaderSizeWIN_V1;
  int bpl = 0;
  int gap = 0;
  int paletteSize = 0;

  final BLPixelConverter pc = BLPixelConverter();
  final BmpFileHeader file = BmpFileHeader();
  final BmpInfoHeader info = BmpInfoHeader();
  final BLFormatInfo bmpFmt = BLFormatInfo();

  info.winWidth = w;
  info.winHeight = h;
  info.winPlanes = 1;
  info.winCompression = kCompressionRGB;
  info.winColorspace = kColorSpaceDD_RGB;

  switch (format) {
    case BLFormat.kPRGB32:
      // NOTE: Version 3 would be okay, but not all tools can read BMPv3.
      headerSize = kHeaderSizeWIN_V4;
      bpl = w * 4;
      bmpFmt.depth = 32;
      bmpFmt.flags = BLFormatFlags.kRGBA | BLFormatFlags.kPremultiplied;
      bmpFmt.rSize = 8;
      bmpFmt.rShift = 16;
      bmpFmt.gSize = 8;
      bmpFmt.gShift = 8;
      bmpFmt.bSize = 8;
      bmpFmt.bShift = 0;
      bmpFmt.aSize = 8;
      bmpFmt.aShift = 24;

    case BLFormat.kXRGB32:
      bpl = w * 3;
      gap = IntOps.alignUpDiff(bpl, 4);
      bmpFmt.depth = 24;
      bmpFmt.flags = BLFormatFlags.kRGB;
      bmpFmt.rSize = 8;
      bmpFmt.rShift = 16;
      bmpFmt.gSize = 8;
      bmpFmt.gShift = 8;
      bmpFmt.bSize = 8;
      bmpFmt.bShift = 0;

    case BLFormat.kA8:
      bpl = w;
      gap = IntOps.alignUpDiff(bpl, 4);
      bmpFmt.depth = 8;
      paletteSize = 256 * 4;
      info.winColorsUsed = 256;
  }

  final int imageOffset = 2 + 12 + headerSize + paletteSize;
  final int imageSize = ((bpl + gap) * h) & 0xFFFFFFFF;
  final int fileSize = (imageOffset + imageSize) & 0xFFFFFFFF;

  file.fileSize = fileSize;
  file.imageOffset = imageOffset;
  info.headerSize = headerSize;
  info.winBitsPerPixel = bmpFmt.depth;
  info.winImageSize = imageSize;

  if (paletteSize == 0) {
    int maskOf(int size, int shift) =>
        ((size != 0 ? IntOps.nonZeroLsbMask32(size) : 0) << shift) & 0xFFFFFFFF;
    info.setMask(0, maskOf(bmpFmt.rSize, bmpFmt.rShift));
    info.setMask(1, maskOf(bmpFmt.gSize, bmpFmt.gShift));
    info.setMask(2, maskOf(bmpFmt.bSize, bmpFmt.bShift));
    info.setMask(3, maskOf(bmpFmt.aSize, bmpFmt.aShift));

    // This should never fail as only a limited subset of possibilities exist
    // that are guaranteed by the implementation.
    final BLResult result = pc.create(bmpFmt, blFormatInfo[format]);
    assert(result == BLResultCode.kSuccess);
  }

  final BLArrayDataOut out = BLArrayDataOut();
  r = blArrayModifyOp(dst, BLModifyOp.kAssignFit, fileSize, out);
  if (r != BLResultCode.kSuccess) return r;

  final Uint8List dstBytes = ArrayInternal.getBytes(dst);
  int dstData = out.index;

  final Uint8List srcData = imageData.pixelData!;
  final int srcIndex = imageData.pixelOffset;
  final int srcStride = imageData.stride;

  // Write file signature.
  dstBytes[dstData + 0] = 0x42;
  dstBytes[dstData + 1] = 0x4D;
  dstData += 2;

  // Write file header.
  _writeU32LE(dstBytes, dstData + 0, file.fileSize);
  _writeU32LE(dstBytes, dstData + 4, file.reserved);
  _writeU32LE(dstBytes, dstData + 8, file.imageOffset);
  dstData += 12;

  // Write info header.
  dstBytes.setRange(dstData, dstData + headerSize, info.bytes);
  dstData += headerSize;

  // Write palette and pixel data.
  if (paletteSize == 0) {
    final BLPixelConverterOptions opt = BLPixelConverterOptions();
    opt.gap = gap;
    pc.convertRect(dstBytes, dstData, bpl + gap, srcData,
        srcIndex + (h - 1) * srcStride, -srcStride, w, h, opt);
  } else {
    int i;

    for (i = 0; i < 256; i++, dstData += 4) {
      dstBytes[dstData + 0] = i;
      dstBytes[dstData + 1] = i;
      dstBytes[dstData + 2] = i;
      dstBytes[dstData + 3] = 0xFF;
    }

    for (i = h; i != 0; i--) {
      final int src = srcIndex + (i - 1) * srcStride;
      dstBytes.setRange(dstData, dstData + bpl, srcData, src);
      dstData += bpl;
      dstBytes.fillRange(dstData, dstData + gap, 0);
      dstData += gap;
    }
  }

  // `~BLPixelConverter()`.
  pc.destroy();
  return BLResultCode.kSuccess;
}

void _writeU32LE(Uint8List p, int o, int v) {
  p[o + 0] = v & 0xFF;
  p[o + 1] = (v >> 8) & 0xFF;
  p[o + 2] = (v >> 16) & 0xFF;
  p[o + 3] = (v >> 24) & 0xFF;
}

BLResult _encoderCreateImpl(BLImageEncoderCore self) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageEncoder);
  final BLBmpEncoderImpl encoderImpl =
      BLBmpEncoderImpl(_bmpEncoderVirt, _bmpCodecInstance);
  final BLResult r = blObjectAllocImpl(self, info.bits, encoderImpl);
  if (r != BLResultCode.kSuccess) return r;

  return _encoderRestartImpl(encoderImpl);
}

BLResult _encoderDestroyImpl(BLObjectImpl impl) {
  final BLBmpEncoderImpl encoderImpl = impl as BLBmpEncoderImpl;

  encoderImpl.dtor();
  return blObjectFreeImpl(encoderImpl);
}

// bl::Bmp::Codec - Interface
// ==========================

BLResult _codecDestroyImpl(BLObjectImpl impl) {
  // Built-in codecs are never destroyed.
  return BLResultCode.kSuccess;
}

int _codecInspectDataImpl(BLImageCodecImpl impl, Uint8List data, int size) {
  // BMP minimum size and signature (BM).
  if (size < 2 || data[0] != 0x42 || data[1] != 0x4D) return 0;

  // Return something low as we cannot validate the header.
  if (size < 18) return 1;

  // Check whether `data` contains a correct BMP header.
  final int headerSize = _readU32LE(data, 14);
  if (!_checkHeaderSize(headerSize)) return 0;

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

// bl::Bmp::Codec - Runtime Registration
// =====================================

/// `bmp_codec_on_init()`.
void bmpCodecOnInit(BLRuntimeContext rt, BLArray<BLImageCodec> codecs) {
  // Initialize BMP codec.
  _bmpCodec.features = BLImageCodecFeatures.kRead |
      BLImageCodecFeatures.kWrite |
      BLImageCodecFeatures.kLossless;
  _bmpCodec.name.assign('BMP');
  _bmpCodec.vendor.assign('Blend2D');
  _bmpCodec.mimeType.assign('image/x-bmp');
  _bmpCodec.extensions.assign('bmp|ras');

  _bmpCodecInstance.d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageCodec), _bmpCodec);

  codecs.append(BLImageCodec.view(_bmpCodecInstance.d));
}
