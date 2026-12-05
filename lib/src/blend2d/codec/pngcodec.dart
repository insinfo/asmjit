// Port of blend2d/codec/pngcodec_p.h and pngcodec.cpp (PNG / APNG codec).
//
// The PNG codec is based on stb_image <https://github.com/nothings/stb>
// released into PUBLIC DOMAIN. Blend2D's PNG codec can be distributed under
// Blend2D's ZLIB license or under STB's PUBLIC DOMAIN as well.
//
// Pointers into the decoded PNG data become indexes into the byte storage of
// `png_pixel_data` (a `BLArray<uint8_t>` wrapped by [ByteArray]).
//
// Upstream aligns the temporary deinterlacing buffer to 16 bytes (inside the
// last interlace pass or in an extra allocation); its content never depends
// on the alignment, so the port uses the unaligned position.
//
// DEVIATION (upstream bug, proven by running upstream - EXC_BAD_ACCESS in
// `decoder_read_info_impl()`, see section `png_short_info` of
// tool/upstream_blend2d/codec_dump.cpp): `decoder_read_info_internal()`
// creates its chunk reader with `end = p + size - 8`, so for 33..40 bytes of
// data the reader is past `end` after IHDR, `remaining_bytes()` wraps around
// and the APNG detection loop reads chunks beyond the data. In the port the
// remaining size is negative there, so the loop sees no chunk (for other
// sizes the behavior is upstream's).

import 'dart:typed_data';

import '../compression/bytearray.dart';
import '../compression/checksum.dart' as checksum;
import '../compression/deflatedecoder.dart' as deflate;
import '../compression/deflatedefs.dart' show FormatType;
import '../compression/deflateencoder.dart' as deflate_enc;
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
import '../core/var.dart';
import 'pngops.dart' as ops;

// bl::Png - Constants
// ===================

/// Each pixel is a grayscale sample (1/2/4/8/16-bits per sample).
const int kColorType0_LUM = 0;

/// Each pixel is an RGB triple (8/16-bits per sample).
const int kColorType2_RGB = 2;

/// Each pixel is a palette index (1/2/4/8 bits per sample).
const int kColorType3_PAL = 3;

/// Each pixel is a grayscale+alpha sample (8/16-bits per sample).
const int kColorType4_LUMA = 4;

/// Each pixel is an RGBA quad (8/16 bits per sample).
const int kColorType6_RGBA = 6;

/// No disposal of the current frame (next frame is drawn over it).
const int kAPNGDisposeOpNone = 0;

/// The current frame is cleared to a transparent color.
const int kAPNGDisposeOpBackground = 1;

/// The current frame is cleared to the previous frame's content.
const int kAPNGDisposeOpPrevious = 2;

/// The maximum value of disposal-op.
const int kAPNGDisposeOpMaxValue = 2;

/// The current frame is copied to the target pixel data.
const int kAPNGBlendOpSource = 0;

/// The current frame is composited by SRC_OVER to the target pixel data.
const int kAPNGBlendOpOver = 1;

/// The maximum value of blend-op.
const int kAPNGBlendOpMaxValue = 1;

/// `DecoderStatusFlags`.
abstract final class DecoderStatusFlags {
  /// No flags.
  static const int kNone = 0x00000000;

  /// PNG Header.
  static const int kRead_IHDR = 0x00000001;

  /// 'CgBI' chunk was already processed (if present, this is a CgBI image).
  static const int kRead_CgBI = 0x00000002;

  /// 'acTL' chunk was already processed (if present, this is an APNG image).
  static const int kRead_acTL = 0x00000004;

  /// 'PLTE' chunk was already processed (once per PNG image).
  static const int kRead_PLTE = 0x00000010;

  /// 'tRNS' chunk was already processed (once per PNG image).
  static const int kRead_tRNS = 0x00000020;

  /// 'fcTL' chunk was already processed (once per APNG frame).
  static const int kRead_fcTL = 0x00000040;

  /// Whether the PNG uses a color key.
  static const int kHasColorKey = 0x00000100;

  /// Whether the first frame is the default image as well (APNG).
  static const int kFirstFrameIsDefaultImage = 0x00000200;
}

/// `FCTL` - frame control chunk data.
final class FCTL {
  int sequenceNumber = 0;
  int w = 0;
  int h = 0;
  int x = 0;
  int y = 0;
  int delayNum = 0;
  int delayDen = 0;
  int disposeOp = 0;
  int blendOp = 0;

  void reset() {
    sequenceNumber = 0;
    w = 0;
    h = 0;
    x = 0;
    y = 0;
    delayNum = 0;
    delayDen = 0;
    disposeOp = 0;
    blendOp = 0;
  }

  void assign(FCTL other) {
    sequenceNumber = other.sequenceNumber;
    w = other.w;
    h = other.h;
    x = other.x;
    y = other.y;
    delayNum = other.delayNum;
    delayDen = other.delayDen;
    disposeOp = other.disposeOp;
    blendOp = other.blendOp;
  }
}

/// `BLPngDecoderImpl`.
final class BLPngDecoderImpl extends BLImageDecoderImpl {
  /// Decoder image information.
  final BLImageInfo imageInfo = BLImageInfo();

  /// Decoder status flags.
  int statusFlags = 0;

  /// Color type.
  int colorType = 0;

  /// Depth (depth per one sample).
  int sampleDepth = 0;

  /// Number of samples (1, 2, 3, 4).
  int sampleCount = 0;

  /// Pixel format of BLImage.
  int outputFormat = 0;

  /// Color key (`BLRgba64` - r, g, b, a 16-bit components).
  int colorKeyR = 0;
  int colorKeyG = 0;
  int colorKeyB = 0;
  int colorKeyA = 0;

  /// Palette entries (`BLRgba32`). Upstream doesn't initialize them before
  /// a 'PLTE' chunk is read (the port starts with zeros): an indexed PNG
  /// without 'PLTE' decodes to whatever the decoder's memory held before
  /// (upstream gives transparent black in a fresh process but other colors
  /// after decoding other palette images - test/blend2d/
  /// codec_corpus_test.dart, `ub_png_pal_missing`).
  final Uint32List paletteData = Uint32List(256);

  /// Palette size.
  int paletteSize = 0;

  /// The previous frame control chunk.
  final FCTL prevCtrl = FCTL();

  /// The current frame control chunk.
  final FCTL frameCtrl = FCTL();

  /// First 'fcTL' chunk offset in the PNG data.
  int firstFctlOffset = 0;

  /// Decoded PNG pixel data (reused in case this is APNG where each frame
  /// needs a new decode).
  final ByteArray pngPixelData = ByteArray();

  /// Pixel converter used to convert PNG pixel data into a BLImage
  /// compatible format.
  final BLPixelConverter pixelConverter = BLPixelConverter();

  /// Deflate decoder.
  final deflate.Decoder deflateDecoder = deflate.Decoder();

  /// Buffer used for storing previous frame content for
  /// APNG_DISPOSE_OP_PREVIOUS case.
  Uint8List? previousPixelBuffer;

  BLPngDecoderImpl(super.virt, super.codec);

  @override
  void dtor() {
    pixelConverter.destroy();
    pngPixelData.reset();
    super.dtor();
  }

  bool hasFlag(int flag) => (statusFlags & flag) != 0;
  void addFlag(int flag) => statusFlags |= flag;
  void clearFlag(int flag) => statusFlags &= ~flag;

  /// Tests whether the image is 'APNG' (animated PNG).
  bool get isAPNG => hasFlag(DecoderStatusFlags.kRead_acTL);

  /// Tests whether the image is 'CgBI' and not PNG - 'CgBI' chunk before
  /// 'IHDR' and other violations.
  bool get isCGBI => hasFlag(DecoderStatusFlags.kRead_CgBI);

  /// Tests whether the image uses a color key.
  bool get hasColorKey => hasFlag(DecoderStatusFlags.kHasColorKey);

  /// Tests whether the 'fcTL' chunk was already processed for the next
  /// frame.
  bool get hasFctl => hasFlag(DecoderStatusFlags.kRead_fcTL);

  /// By default PNG uses a ZLIB header, however, when CgBI non-conforming
  /// image is decoded, it's a RAW DEFLATE stream.
  int get deflateFormat => isCGBI ? FormatType.kRaw : FormatType.kZlib;
}

/// `BLPngEncoderImpl`.
final class BLPngEncoderImpl extends BLImageEncoderImpl {
  int compressionLevel = 0;

  BLPngEncoderImpl(super.virt, super.codec);
}

/// `BLPngCodecImpl`.
final class BLPngCodecImpl extends BLImageCodecImpl {
  BLPngCodecImpl(super.virt);
}

// bl::Png::Codec - Globals
// ========================

final BLPngCodecImpl _pngCodec = BLPngCodecImpl(_pngCodecVirt);
final BLImageCodecCore _pngCodecInstance = BLImageCodecCore();

const BLImageCodecVirt _pngCodecVirt = BLImageCodecVirt(
  destroy: _codecDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  inspectData: _codecInspectDataImpl,
  createDecoder: _codecCreateDecoderImpl,
  createEncoder: _codecCreateEncoderImpl,
);

const BLImageDecoderVirt _pngDecoderVirt = BLImageDecoderVirt(
  destroy: _decoderDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  restart: _decoderRestartImpl,
  readInfo: _decoderReadInfoImpl,
  readFrame: _decoderReadFrameImpl,
);

const BLImageEncoderVirt _pngEncoderVirt = BLImageEncoderVirt(
  destroy: _encoderDestroyImpl,
  getProperty: _encoderGetPropertyImpl,
  setProperty: _encoderSetPropertyImpl,
  restart: _encoderRestartImpl,
  writeFrame: _encoderWriteFrameImpl,
);

// bl::Png::Codec - Constants
// ==========================

/// PNG file signature (8 bytes).
const List<int> _kPngSignature = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A //
];

/// Allowed bits-per-sample per "ColorType".
const List<int> _kColorTypeBitDepthTable = <int>[
  0x1F, 0, 0x18, 0x0F, 0x18, 0, 0x18 //
];

/// Count of samples per "ColorType".
const List<int> _kColorTypeToSampleCountTable = <int>[1, 0, 3, 1, 2, 0, 4];

const int _kPngSignatureSize = 8;

const int _kPngChunkHeaderSize = 8;
const int _kPngChunkCRCSize = 4;
const int _kPngChunkBaseSize = 12;

const int _kPngChunkDataSize_CgBI = 4;
const int _kPngChunkDataSize_IHDR = 13;
const int _kPngChunkDataSize_acTL = 8;
const int _kPngChunkDataSize_fcTL = 26;

/// `BL_MAKE_TAG(a, b, c, d)`.
int _tag(String s) =>
    (s.codeUnitAt(0) << 24) |
    (s.codeUnitAt(1) << 16) |
    (s.codeUnitAt(2) << 8) |
    s.codeUnitAt(3);

final int _kTagCgBI = _tag('CgBI');
final int _kTagIHDR = _tag('IHDR');
final int _kTagPLTE = _tag('PLTE');
final int _kTagIDAT = _tag('IDAT');
final int _kTagIEND = _tag('IEND');
final int _kTagacTL = _tag('acTL');
final int _kTagfcTL = _tag('fcTL');
final int _kTagfdAT = _tag('fdAT');
final int _kTagtRNS = _tag('tRNS');

// bl::Png::Codec - Utilities
// ==========================

bool _checkColorTypeAndBitDepth(int colorType, int depth) {
  // TODO: [PNG] 16-BPC.
  if (depth == 16) return false;

  return colorType < _kColorTypeBitDepthTable.length &&
      (_kColorTypeBitDepthTable[colorType] & depth) != 0 &&
      depth != 0 &&
      (depth & (depth - 1)) == 0;
}

void _createGrayscalePalette(Uint32List pal, int depth) {
  const List<int> scaleTable = <int>[0, 0xFF, 0x55, 0, 0x11, 0, 0, 0, 0x01];
  assert(depth < scaleTable.length);

  final int scale = scaleTable[depth] * 0x00010101;
  final int count = 1 << depth;
  int value = 0xFF000000;

  for (int i = 0; i < count; i++, value += scale) {
    pal[i] = value & 0xFFFFFFFF;
  }
}

int _readU32BE(Uint8List p, int o) =>
    (p[o] << 24) | (p[o + 1] << 16) | (p[o + 2] << 8) | p[o + 3];

int _readU16BE(Uint8List p, int o) => (p[o] << 8) | p[o + 1];

void _writeU32BE(Uint8List p, int o, int v) {
  p[o + 0] = (v >> 24) & 0xFF;
  p[o + 1] = (v >> 16) & 0xFF;
  p[o + 2] = (v >> 8) & 0xFF;
  p[o + 3] = v & 0xFF;
}

int _min(int a, int b) => a < b ? a : b;
int _max(int a, int b) => a > b ? a : b;

// bl::Png::Codec - Interlace / Deinterlace
// ========================================

/// A single PNG interlace/deinterlace step related to the full image size.
final class InterlaceStep {
  int used = 0;
  int width = 0;
  int height = 0;
  int bpl = 0;

  int offset = 0;
  int size = 0;
}

/// PNG deinterlace table data (`x_off`, `y_off`, `x_pow`, `y_pow`).
typedef _InterlaceTable = (int, int, int, int);

/// No interlacing.
const List<_InterlaceTable> _interlaceTableNone = <_InterlaceTable>[
  (0, 0, 0, 0)
];

/// Passes start from zero to stay compatible with interlacing tables,
/// however, this representation is not visually compatible with PNG spec,
/// where passes are indexed from `1` (that's the only difference).
///
///        8x8 block
///   +-----------------+
///   | 0 5 3 5 1 5 3 5 |
///   | 6 6 6 6 6 6 6 6 |
///   | 4 5 4 5 4 5 4 5 |
///   | 6 6 6 6 6 6 6 6 |
///   | 2 5 3 5 2 5 3 5 |
///   | 6 6 6 6 6 6 6 6 |
///   | 4 5 4 5 4 5 4 5 |
///   | 6 6 6 6 6 6 6 6 |
///   +-----------------+
const List<_InterlaceTable> _interlaceTableAdam7 = <_InterlaceTable>[
  (0, 0, 3, 3),
  (4, 0, 3, 3),
  (0, 4, 2, 3),
  (2, 0, 2, 2),
  (0, 2, 1, 2),
  (1, 0, 1, 1),
  (0, 1, 0, 1),
];

int _calculateInterlaceSteps(
    List<InterlaceStep> dst,
    List<_InterlaceTable> table,
    int stepCount,
    int sampleDepth,
    int sampleCount,
    int w,
    int h) {
  // Byte-offset of each chunk.
  int offset = 0;

  for (int i = 0; i < stepCount; i++) {
    final (int xOff, int yOff, int xPow, int yPow) = table[i];
    final InterlaceStep step = dst[i];

    final int sx = 1 << xPow;
    final int sy = 1 << yPow;
    final int sw = ((w + sx - xOff - 1) & 0xFFFFFFFF) >> xPow;
    final int sh = ((h + sy - yOff - 1) & 0xFFFFFFFF) >> yPow;

    // If the reference image contains fewer than five columns or fewer than
    // five rows, some passes will be empty, decoders must handle this case.
    final int used = sw != 0 && sh != 0 ? 1 : 0;

    // NOTE: No need to check for overflow at this point as we have already
    // calculated the total BPL of the whole image, and since interlacing is
    // splitting it into multiple images, it can't overflow the base size.
    final int bpl =
        ((((sw * sampleDepth + 7) & 0xFFFFFFFF) ~/ 8) * sampleCount + 1) &
            0xFFFFFFFF;
    final int size = used != 0 ? (bpl * sh) & 0xFFFFFFFF : 0;

    step.used = used;
    step.width = sw;
    step.height = sh;
    step.bpl = bpl;

    step.offset = offset;
    step.size = size;

    // Here we should be safe...
    offset += size;
    if (offset > 0xFFFFFFFF) {
      return 0;
    }
  }

  return offset;
}

int _combineByte1bpp(
        int b0, int b1, int b2, int b3, int b4, int b5, int b6, int b7) =>
    (b0 & 0x80) |
    (b1 & 0x40) |
    (b2 & 0x20) |
    (b3 & 0x10) |
    (b4 & 0x08) |
    (b5 & 0x04) |
    (b6 & 0x02) |
    (b7 & 0x01);

int _combineByte2bpp(int b0, int b1, int b2, int b3) =>
    ((b0 & 0xC0) + (b1 & 0x30) + (b2 & 0x0C) + (b3 & 0x03)) & 0xFF;

int _combineByte4bpp(int b0, int b1) => ((b0 & 0xF0) + (b1 & 0x0F)) & 0xFF;

/// `deinterlace_bits<N>()` - deinterlaces a PNG image that has depth less
/// than 8 bits. This is a bit tricky as one byte describes two or more
/// pixels that can be fetched from 1st to 6th progressive images. Basically
/// each bit depth is implemented separately as generic case would be very
/// inefficient. Also, the destination image is handled pixel-by-pixel
/// fetching data from all possible scanlines as necessary - this is a bit
/// different when compared with `deinterlace_bytes()`.
///
/// Deviation: three tails (the last 1-15 pixels of a row) of upstream's
/// 2-bit and 4-bit variants are wrong - 2-bit rows 4 mod 8 drop the pass 3
/// pixels (`a = d3 << 8` instead of `a += d3 << 8`), 2-bit rows 2 mod 4 use
/// the shifts of rows 0 mod 8, and 4-bit rows 4 mod 8 read one pass 6 byte
/// too many when 5 pixels remain. Proven with
/// test/blend2d/codec_corpus_test.dart: upstream decodes e.g. 5x7, 9x5,
/// 13x11, 40x10 and 70x9 2-bit and 5x7 and 13x11 4-bit Adam7 images (gray
/// and palette) differently from the same images non-interlaced, while
/// ImageMagick decodes both like upstream's non-interlaced decoder; upstream
/// patched as here decodes all of them identically. The port has the fixed
/// tails.
///
/// [data] holds the decoded passes (at the offsets given by [steps]) and,
/// at [tmpLine], the temporary buffer (which may be inside [data], see
/// the caller); [tmp] is the storage of the temporary buffer.
void _deinterlaceBits(
    int bitsN,
    Uint8List dst,
    int dstLine,
    int dstStride,
    BLPixelConverter pc,
    Uint8List tmp,
    int tmpLine,
    int tmpStride,
    Uint8List data,
    List<InterlaceStep> steps,
    int w,
    int h) {
  int d0 = steps[0].offset;
  int d1 = steps[1].offset;
  int d2 = steps[2].offset;
  int d3 = steps[3].offset;
  int d4 = steps[4].offset;
  int d5 = steps[5].offset;

  assert(h != 0);

  // We store only to odd scanlines.
  int y = (h + 1) ~/ 2;
  int n = 0;

  for (;;) {
    int tmpData = tmpLine + n * tmpStride;
    int x = w;

    // 1-BPP
    // -----

    if (bitsN == 1) {
      switch (n) {
        // [a b b b a b b b]
        // [0 5 3 5 1 5 3 5]
        case 0:
          {
            int a = 0, b;

            d0 += 1;
            d1 += x >= 5 ? 1 : 0;
            d3 += x >= 3 ? 1 : 0;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 32) {
              // Fetched every second iteration.
              if ((a & 0x80000000) == 0) {
                a = data[d0++] + (data[d1++] << 8) + 0x08000000;
              }

              b = data[d3++] + (data[d5] << 8) + (data[d5 + 1] << 16);
              d5 += 2;

              tmp[tmpData + 0] = _combineByte1bpp(a, b >> 9, b >> 2, b >> 10,
                  a >> 12, b >> 11, b >> 5, b >> 12);
              tmp[tmpData + 1] = _combineByte1bpp(
                  a << 1, b >> 5, b, b >> 6, a >> 11, b >> 7, b >> 3, b >> 8);
              tmp[tmpData + 2] = _combineByte1bpp(a << 2, b >> 17, b << 2,
                  b >> 18, a >> 10, b >> 19, b >> 1, b >> 20);
              tmp[tmpData + 3] = _combineByte1bpp(a << 3, b >> 13, b << 4,
                  b >> 14, a >> 9, b >> 15, b << 1, b >> 16);
              tmpData += 4;

              a = (a << 4) & 0xFFFFFFFF;
              x -= 32;
            }

            if (x == 0) break;

            if ((a & 0x80000000) == 0) {
              a = data[d0++];
              if (x >= 5) a += data[d1++] << 8;
            }

            b = 0;
            if (x >= 3) b = data[d3++];
            if (x >= 2) b += data[d5++] << 8;
            if (x >= 18) b += data[d5++] << 16;

            tmp[tmpData + 0] = _combineByte1bpp(
                a, b >> 9, b >> 2, b >> 10, a >> 12, b >> 11, b >> 5, b >> 12);
            if (x <= 8) break;

            tmp[tmpData + 1] = _combineByte1bpp(
                a << 1, b >> 5, b, b >> 6, a >> 11, b >> 7, b >> 3, b >> 8);
            if (x <= 16) break;

            tmp[tmpData + 2] = _combineByte1bpp(a << 2, b >> 17, b << 2,
                b >> 18, a >> 10, b >> 19, b >> 1, b >> 20);
            if (x <= 24) break;

            tmp[tmpData + 3] = _combineByte1bpp(a << 3, b >> 13, b << 4,
                b >> 14, a >> 9, b >> 15, b << 1, b >> 16);
          }

        // [a b a b a b a b]
        // [2 5 3 5 2 5 3 5]
        case 2:
          {
            int a, b;

            d2 += 1;
            d3 += x >= 3 ? 1 : 0;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 32) {
              a = data[d2++] + (data[d3++] << 8);
              b = data[d5] + (data[d5 + 1] << 8);
              d5 += 2;

              tmp[tmpData + 0] = _combineByte1bpp(
                  a, b >> 1, a >> 10, b >> 2, a >> 3, b >> 3, a >> 13, b >> 4);
              tmp[tmpData + 1] = _combineByte1bpp(
                  a << 2, b << 3, a >> 8, b << 2, a >> 1, b << 1, a >> 11, b);
              tmp[tmpData + 2] = _combineByte1bpp(a << 4, b >> 9, a >> 6,
                  b >> 10, a << 1, b >> 11, a >> 9, b >> 12);
              tmp[tmpData + 3] = _combineByte1bpp(a << 6, b >> 5, a >> 4,
                  b >> 6, a << 3, b >> 7, a >> 7, b >> 8);
              tmpData += 4;

              x -= 32;
            }

            if (x == 0) break;

            a = data[d2++];
            b = 0;

            if (x >= 3) a += data[d3++] << 8;
            if (x >= 2) b = data[d5++];
            if (x >= 18) b += data[d5++] << 8;

            tmp[tmpData + 0] = _combineByte1bpp(
                a, b >> 1, a >> 10, b >> 2, a >> 3, b >> 3, a >> 13, b >> 4);
            if (x <= 8) break;

            tmp[tmpData + 1] = _combineByte1bpp(
                a << 2, b << 3, a >> 8, b << 2, a >> 1, b << 1, a >> 11, b);
            if (x <= 16) break;

            tmp[tmpData + 2] = _combineByte1bpp(a << 4, b >> 9, a >> 6, b >> 10,
                a << 1, b >> 11, a >> 9, b >> 12);
            if (x <= 24) break;

            tmp[tmpData + 3] = _combineByte1bpp(
                a << 6, b >> 5, a >> 4, b >> 6, a << 3, b >> 7, a >> 7, b >> 8);
          }

        // [a b a b a b a b]
        // [4 5 4 5 4 5 4 5]
        case 1:
        case 3:
          {
            int a, b;

            d4 += 1;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 16) {
              a = data[d4++];
              b = data[d5++];

              tmp[tmpData + 0] = _combineByte1bpp(
                  a, b >> 1, a >> 1, b >> 2, a >> 2, b >> 3, a >> 3, b >> 4);
              tmp[tmpData + 1] = _combineByte1bpp(
                  a << 4, b << 3, a << 3, b << 2, a << 2, b << 1, a << 1, b);
              tmpData += 2;

              x -= 16;
            }

            if (x == 0) break;

            a = data[d4++];
            b = 0;

            if (x >= 2) b = data[d5++];

            tmp[tmpData + 0] = _combineByte1bpp(
                a, b >> 1, a >> 1, b >> 2, a >> 2, b >> 3, a >> 3, b >> 4);

            if (x <= 8) break;
            tmp[tmpData + 1] = _combineByte1bpp(
                a << 4, b << 3, a << 3, b << 2, a << 2, b << 1, a << 1, b);
          }
      }
    }

    // 2-BPP
    // -----

    else if (bitsN == 2) {
      switch (n) {
        // [aa bb bb bb][aa bb bb bb]
        // [00 55 33 55][11 55 33 55]
        case 0:
          {
            int a = 0, b;

            d0 += 1;
            d1 += x >= 5 ? 1 : 0;
            d3 += x >= 3 ? 1 : 0;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 16) {
              // Fetched every second iteration.
              if ((a & 0x80000000) == 0) {
                a = data[d0++] + (data[d1++] << 8) + 0x08000000;
              }

              b = data[d3++] + (data[d5] << 8) + (data[d5 + 1] << 16);
              d5 += 2;

              tmp[tmpData + 0] = _combineByte2bpp(a, b >> 10, b >> 4, b >> 12);
              tmp[tmpData + 1] =
                  _combineByte2bpp(a >> 8, b >> 6, b >> 2, b >> 8);
              tmp[tmpData + 2] = _combineByte2bpp(a << 2, b >> 18, b, b >> 20);
              tmp[tmpData + 3] =
                  _combineByte2bpp(a >> 6, b >> 14, b << 2, b >> 16);
              tmpData += 4;

              a = (a << 4) & 0xFFFFFFFF;
              x -= 16;
            }

            if (x == 0) break;

            if ((a & 0x80000000) == 0) {
              a = data[d0++];
              if (x >= 5) a += data[d1++] << 8;
            }

            b = 0;
            if (x >= 3) b = data[d3++];
            if (x >= 2) b += data[d5++] << 8;
            if (x >= 10) b += data[d5++] << 16;

            tmp[tmpData + 0] = _combineByte2bpp(a, b >> 10, b >> 4, b >> 12);
            if (x <= 4) break;

            tmp[tmpData + 1] = _combineByte2bpp(a >> 8, b >> 6, b >> 2, b >> 8);
            if (x <= 8) break;

            tmp[tmpData + 2] = _combineByte2bpp(a << 2, b >> 18, b, b >> 20);
            if (x <= 12) break;

            tmp[tmpData + 3] =
                _combineByte2bpp(a >> 6, b >> 14, b << 2, b >> 16);
          }

        // [aa bb aa bb][aa bb aa bb]
        // [22 55 33 55][22 55 33 55]
        case 2:
          {
            int a, b;

            d2 += 1;
            d3 += x >= 3 ? 1 : 0;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 16) {
              a = data[d2++] + (data[d3++] << 8);
              b = data[d5++];

              tmp[tmpData + 0] = _combineByte2bpp(a, b >> 2, a >> 12, b >> 4);
              tmp[tmpData + 1] = _combineByte2bpp(a << 2, b << 2, a >> 10, b);

              b = data[d5++];

              tmp[tmpData + 2] =
                  _combineByte2bpp(a << 4, b >> 2, a >> 8, b >> 4);
              tmp[tmpData + 3] = _combineByte2bpp(a << 6, b << 2, a >> 6, b);
              tmpData += 4;

              x -= 16;
            }

            if (x == 0) break;

            a = data[d2++];
            b = 0;

            // Upstream assigns (`a = d3 << 8`), dropping the pass 3 pixels
            // of the tail (upstream bug, see `_deinterlaceBits`).
            if (x >= 3) a += data[d3++] << 8;
            if (x >= 2) b = data[d5++];
            if (x >= 10) b += data[d5++] << 8;

            tmp[tmpData + 0] = _combineByte2bpp(a, b >> 2, a >> 12, b >> 4);
            if (x <= 4) break;

            tmp[tmpData + 1] = _combineByte2bpp(a << 2, b << 2, a >> 10, b);
            if (x <= 8) break;

            tmp[tmpData + 2] =
                _combineByte2bpp(a << 4, b >> 10, a >> 8, b >> 12);
            if (x <= 12) break;

            tmp[tmpData + 3] = _combineByte2bpp(a << 6, b >> 6, a >> 6, b >> 8);
          }

        // [aa bb aa bb][aa bb aa bb]
        // [44 55 44 55][44 55 44 55]
        case 1:
        case 3:
          {
            int a, b;

            d4 += 1;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 8) {
              a = data[d4++];
              b = data[d5++];

              tmp[tmpData + 0] = _combineByte2bpp(a, b >> 2, a >> 2, b >> 4);
              tmp[tmpData + 1] = _combineByte2bpp(a << 4, b << 2, a << 2, b);
              tmpData += 2;

              x -= 8;
            }

            if (x == 0) break;

            a = data[d4++];
            b = 0;

            if (x >= 2) b = data[d5++];

            // Upstream uses the shifts of `case 0` here; the tail must
            // combine like the loop above (upstream bug, see
            // `_deinterlaceBits`).
            tmp[tmpData + 0] = _combineByte2bpp(a, b >> 2, a >> 2, b >> 4);
            if (x <= 4) break;

            tmp[tmpData + 1] = _combineByte2bpp(a << 4, b << 2, a << 2, b);
          }
      }
    }

    // 4-BPP
    // -----

    else if (bitsN == 4) {
      switch (n) {
        // [aaaa bbbb][bbbb bbbb][aaaa bbbb][bbbb bbbb]
        // [0000 5555][3333 5555][1111 5555][3333 5555]
        case 0:
          {
            int a = 0, b;

            d0 += 1;
            d1 += x >= 5 ? 1 : 0;
            d3 += x >= 3 ? 1 : 0;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 8) {
              // Fetched every second iteration.
              if ((a & 0x80000000) == 0) {
                a = data[d0++] + (data[d1++] << 8) + 0x08000000;
              }

              b = data[d3++] + (data[d5] << 8) + (data[d5 + 1] << 16);
              d5 += 2;

              tmp[tmpData + 0] = _combineByte4bpp(a, b >> 12);
              tmp[tmpData + 1] = _combineByte4bpp(b, b >> 8);
              tmp[tmpData + 2] = _combineByte4bpp(a >> 8, b >> 20);
              tmp[tmpData + 3] = _combineByte4bpp(b << 4, b >> 16);
              tmpData += 4;

              a = (a << 4) & 0xFFFFFFFF;
              x -= 8;
            }

            if (x == 0) break;

            if ((a & 0x80000000) == 0) {
              a = data[d0++];
              if (x >= 5) a += data[d1++] << 8;
            }

            b = 0;
            if (x >= 3) b = data[d3++];
            if (x >= 2) b += data[d5++] << 8;
            if (x >= 6) b += data[d5++] << 16;

            tmp[tmpData + 0] = _combineByte4bpp(a, b >> 12);
            if (x <= 2) break;

            tmp[tmpData + 1] = _combineByte4bpp(b, b >> 8);
            if (x <= 4) break;

            tmp[tmpData + 2] = _combineByte4bpp(a >> 8, b >> 20);
            if (x <= 6) break;

            tmp[tmpData + 3] = _combineByte4bpp(b << 4, b >> 16);
          }

        // [aaaa bbbb][aaaa bbbb][aaaa bbbb][aaaa bbbb]
        // [2222 5555][3333 5555][2222 5555][3333 5555]
        case 2:
          {
            int a, b;

            d2 += 1;
            d3 += x >= 3 ? 1 : 0;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 8) {
              a = data[d2++] + (data[d3++] << 8);
              b = data[d5++];
              tmp[tmpData + 0] = _combineByte4bpp(a, b >> 4);
              tmp[tmpData + 1] = _combineByte4bpp(a >> 8, b);

              b = data[d5++];
              tmp[tmpData + 2] = _combineByte4bpp(a << 4, b >> 4);
              tmp[tmpData + 3] = _combineByte4bpp(a >> 4, b);
              tmpData += 4;

              x -= 8;
            }

            if (x == 0) break;

            a = data[d2++];
            b = 0;

            if (x >= 3) a += data[d3++] << 8;
            if (x >= 2) b = data[d5++];

            tmp[tmpData + 0] = _combineByte4bpp(a, b >> 4);
            if (x <= 2) break;

            tmp[tmpData + 1] = _combineByte4bpp(a >> 8, b);
            if (x <= 4) break;

            // Upstream fetches this byte even when `x == 5` (pixel 5 is past
            // the row), which shifts the pass 6 data of all following rows
            // (upstream bug, see `_deinterlaceBits`).
            b = x >= 6 ? data[d5++] : 0;
            tmp[tmpData + 2] = _combineByte4bpp(a << 4, b >> 4);
            if (x <= 6) break;

            tmp[tmpData + 3] = _combineByte4bpp(a >> 4, b);
          }

        // [aaaa bbbb aaaa bbbb][aaaa bbbb aaaa bbbb]
        // [4444 5555 4444 5555][4444 5555 4444 5555]
        case 1:
        case 3:
          {
            int a, b;

            d4 += 1;
            d5 += x >= 2 ? 1 : 0;

            while (x >= 4) {
              a = data[d4++];
              b = data[d5++];

              tmp[tmpData + 0] = _combineByte4bpp(a, b >> 4);
              tmp[tmpData + 1] = _combineByte4bpp(a << 4, b);
              tmpData += 2;

              x -= 4;
            }

            if (x == 0) break;

            a = data[d4++];
            b = 0;

            if (x >= 2) b = data[d5++];

            tmp[tmpData + 0] = _combineByte4bpp(a, b >> 4);
            if (x <= 2) break;

            tmp[tmpData + 1] = _combineByte4bpp(a << 4, b);
          }
      }
    }

    // Don't change to `||`, both have to be executed!
    final bool yDone = --y == 0;
    final bool nDone = ++n == 4;
    if (yDone || nDone) {
      pc.convertRect(
          dst, dstLine, dstStride * 2, tmp, tmpLine, tmpStride, w, n);
      dstLine += dstStride * 8;

      if (y == 0) break;
      n = 0;
    }
  }
}

/// `deinterlace_bytes<N>()` (see [_deinterlaceBits] for the arguments).
void _deinterlaceBytes(
    int bytesN,
    Uint8List dst,
    int dstLine,
    int dstStride,
    BLPixelConverter pc,
    Uint8List tmp,
    int tmpLine,
    int tmpStride,
    Uint8List data,
    List<InterlaceStep> steps,
    int w,
    int h) {
  int d0 = steps[0].offset;
  int d1 = steps[1].offset;
  int d2 = steps[2].offset;
  int d3 = steps[3].offset;
  int d4 = steps[4].offset;
  int d5 = steps[5].offset;

  assert(h != 0);

  final int nb = bytesN;

  // We store only to odd scanlines.
  int y = (h + 1) ~/ 2;
  int n = 0;
  final int xMax = w * nb;

  for (;;) {
    final int tmpData = tmpLine + n * tmpStride;
    int x;

    switch (n) {
      // [05351535]
      case 0:
        d0 += 1;
        d1 += w >= 5 ? 1 : 0;
        d3 += w >= 3 ? 1 : 0;
        d5 += w >= 2 ? 1 : 0;

        for (x = 0 * nb; x < xMax; x += 8 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d0);
          d0 += nb;
        }
        for (x = 4 * nb; x < xMax; x += 8 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d1);
          d1 += nb;
        }
        for (x = 2 * nb; x < xMax; x += 4 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d3);
          d3 += nb;
        }
        for (x = 1 * nb; x < xMax; x += 2 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d5);
          d5 += nb;
        }

      // [25352535]
      case 2:
        d2 += 1;
        d3 += w >= 3 ? 1 : 0;
        d5 += w >= 2 ? 1 : 0;

        for (x = 0 * nb; x < xMax; x += 4 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d2);
          d2 += nb;
        }
        for (x = 2 * nb; x < xMax; x += 4 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d3);
          d3 += nb;
        }
        for (x = 1 * nb; x < xMax; x += 2 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d5);
          d5 += nb;
        }

      // [45454545]
      case 1:
      case 3:
        d4 += 1;
        d5 += w >= 2 ? 1 : 0;

        for (x = 0 * nb; x < xMax; x += 2 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d4);
          d4 += nb;
        }
        for (x = 1 * nb; x < xMax; x += 2 * nb) {
          tmp.setRange(tmpData + x, tmpData + x + nb, data, d5);
          d5 += nb;
        }
    }

    // Don't change to `||`, both have to be executed!
    final bool yDone = --y == 0;
    final bool nDone = ++n == 4;
    if (yDone || nDone) {
      pc.convertRect(
          dst, dstLine, dstStride * 2, tmp, tmpLine, tmpStride, w, n);
      dstLine += dstStride * 8;

      if (y == 0) break;
      n = 0;
    }
  }
}

// bl::Png::Codec - Decoder - ChunkReader
// ======================================

/// `ChunkReader` - the asserts check the bounds of the data instead of
/// `end` (upstream's `BL_ASSERT`s compare with `end`, which is 8 bytes before
/// the end of the data in `decoder_read_info_internal()`, see the file
/// comment; release builds read those bytes).
final class _ChunkReader {
  final Uint8List data;
  int ptr;
  final int end;

  _ChunkReader(this.data, this.ptr, this.end);

  int remainingBytes() => end - ptr;

  void advance(int size) {
    assert(ptr + size <= data.length);
    ptr += size;
  }

  void advanceChunkHeader() {
    assert(remainingBytes() >= _kPngChunkHeaderSize);
    ptr += _kPngChunkHeaderSize;
  }

  void advanceChecksum() {
    assert(remainingBytes() >= _kPngChunkCRCSize);
    ptr += _kPngChunkCRCSize;
  }

  bool atEnd() => ptr == end;

  bool hasChunk() => remainingBytes() >= _kPngChunkBaseSize;

  bool hasChunkWithSize(int size) {
    // Always called after `has_chunk()` with the advertized size of the
    // chunk, so we always have at least 12 bytes.
    assert(remainingBytes() >= _kPngChunkBaseSize);
    return remainingBytes() - _kPngChunkBaseSize >= size;
  }

  int readChunkSize() {
    assert(hasChunk());
    return _readU32BE(data, ptr + 0);
  }

  int readChunkTag() {
    assert(hasChunk());
    return _readU32BE(data, ptr + 4);
  }

  int readUInt8(int offset) {
    assert(ptr + offset + 1 <= data.length);
    return data[ptr + offset];
  }

  int readUInt16(int offset) {
    assert(ptr + offset + 2 <= data.length);
    return _readU16BE(data, ptr + offset);
  }

  int readUInt32(int offset) {
    assert(ptr + offset + 4 <= data.length);
    return _readU32BE(data, ptr + offset);
  }
}

// bl::Png::Codec - Decoder - API
// ==============================

BLResult _decoderRestartImpl(BLImageDecoderImpl impl) {
  final BLPngDecoderImpl decoderImpl = impl as BLPngDecoderImpl;

  decoderImpl.lastResult = BLResultCode.kSuccess;
  decoderImpl.frameIndex = 0;
  decoderImpl.bufferIndex = 0;

  decoderImpl.imageInfo.reset();
  decoderImpl.statusFlags = DecoderStatusFlags.kNone;
  decoderImpl.colorType = 0;
  decoderImpl.sampleDepth = 0;
  decoderImpl.sampleCount = 0;
  decoderImpl.outputFormat = BLFormat.kNone;
  decoderImpl.colorKeyR = 0;
  decoderImpl.colorKeyG = 0;
  decoderImpl.colorKeyB = 0;
  decoderImpl.colorKeyA = 0;
  decoderImpl.paletteSize = 0;
  decoderImpl.firstFctlOffset = 0;
  decoderImpl.prevCtrl.reset();
  decoderImpl.frameCtrl.reset();

  return BLResultCode.kSuccess;
}

BLResult _decoderReadFCTL(BLPngDecoderImpl decoderImpl, int chunkOffset,
    Uint8List chunkBytes, int chunkData, int chunkSize) {
  if (chunkSize < _kPngChunkDataSize_fcTL) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  final int n = _readU32BE(chunkBytes, chunkData + 0);
  final int w = _readU32BE(chunkBytes, chunkData + 4);
  final int h = _readU32BE(chunkBytes, chunkData + 8);
  final int x = _readU32BE(chunkBytes, chunkData + 12);
  final int y = _readU32BE(chunkBytes, chunkData + 16);
  final int delayNum = _readU16BE(chunkBytes, chunkData + 20);
  final int delayDen = _readU16BE(chunkBytes, chunkData + 22);
  final int disposeOp = chunkBytes[chunkData + 24];
  final int blendOp = chunkBytes[chunkData + 25];

  final int imageW = decoderImpl.imageInfo.size.w;
  final int imageH = decoderImpl.imageInfo.size.h;

  if (x >= imageW ||
      y >= imageH ||
      w > imageW - x ||
      h > imageH - y ||
      disposeOp > kAPNGDisposeOpMaxValue ||
      blendOp > kAPNGBlendOpMaxValue) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  if (decoderImpl.firstFctlOffset == 0) {
    decoderImpl.firstFctlOffset = chunkOffset;
  }

  decoderImpl.prevCtrl.assign(decoderImpl.frameCtrl);
  final FCTL frameCtrl = decoderImpl.frameCtrl;
  frameCtrl.sequenceNumber = n;
  frameCtrl.w = w;
  frameCtrl.h = h;
  frameCtrl.x = x;
  frameCtrl.y = y;
  frameCtrl.delayNum = delayNum;
  frameCtrl.delayDen = delayDen;
  frameCtrl.disposeOp = disposeOp;
  frameCtrl.blendOp = blendOp;
  decoderImpl.addFlag(DecoderStatusFlags.kRead_fcTL);

  return BLResultCode.kSuccess;
}

BLResult _decoderReadInfoInternal(
    BLPngDecoderImpl decoderImpl, Uint8List p, int size) {
  const int kMinSize_PNG =
      _kPngSignatureSize + _kPngChunkBaseSize + _kPngChunkDataSize_IHDR;
  const int kMinSize_CgBI =
      kMinSize_PNG + _kPngChunkBaseSize + _kPngChunkDataSize_CgBI;

  if (size < kMinSize_PNG) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  // Check PNG signature.
  for (int i = 0; i < _kPngSignatureSize; i++) {
    if (p[i] != _kPngSignature[i]) {
      return blMakeError(BLResultCode.kErrorInvalidSignature);
    }
  }

  // NOTE: upstream initializes the end of the reader to `p + size -
  // kPngSignatureSize` (8 bytes before the end of the data); kept as is.
  final _ChunkReader chunkReader =
      _ChunkReader(p, _kPngSignatureSize, size - _kPngSignatureSize);

  // Already verified by `kMinSize_PNG` check - so it must be true.
  assert(chunkReader.hasChunk());

  // Expect 'IHDR' or 'CgBI' chunk.
  int chunkTag = chunkReader.readChunkTag();
  int chunkSize = chunkReader.readChunkSize();

  // Read 'CgBI' Chunk (4 Bytes)
  // ---------------------------

  // Support "CgBI" aka "CoreGraphicsBrokenImage" - a violation of the PNG
  // Spec:
  //   1. http://www.jongware.com/pngdefry.html
  //   2. http://iphonedevwiki.net/index.php/CgBI_file_format
  if (chunkTag == _kTagCgBI) {
    if (chunkSize != _kPngChunkDataSize_CgBI) {
      return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
    }

    if (size < kMinSize_CgBI) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    decoderImpl.addFlag(DecoderStatusFlags.kRead_CgBI);

    // Skip "CgBI" chunk and read the next chunk tag/size, which must be
    // 'IHDR'.
    chunkReader.advance(_kPngChunkBaseSize + _kPngChunkDataSize_CgBI);

    chunkTag = chunkReader.readChunkTag();
    chunkSize = chunkReader.readChunkSize();
  }

  // Read 'IHDR' Chunk (13 Bytes)
  // ----------------------------

  if (chunkTag != _kTagIHDR || chunkSize != _kPngChunkDataSize_IHDR) {
    return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
  }

  final int w = chunkReader.readUInt32(_kPngChunkHeaderSize + 0);
  final int h = chunkReader.readUInt32(_kPngChunkHeaderSize + 4);
  final int sampleDepth = chunkReader.readUInt8(_kPngChunkHeaderSize + 8);
  final int colorType = chunkReader.readUInt8(_kPngChunkHeaderSize + 9);
  final int compression = chunkReader.readUInt8(_kPngChunkHeaderSize + 10);
  final int filter = chunkReader.readUInt8(_kPngChunkHeaderSize + 11);
  final int progressive = chunkReader.readUInt8(_kPngChunkHeaderSize + 12);

  chunkReader.advance(_kPngChunkBaseSize + _kPngChunkDataSize_IHDR);

  // Width/Height can't be zero or greater than `2^31 - 1`.
  if (w == 0 || h == 0) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  if (w >= 0x80000000 || h >= 0x80000000) {
    return blMakeError(BLResultCode.kErrorImageTooLarge);
  }

  if (!_checkColorTypeAndBitDepth(colorType, sampleDepth)) {
    return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
  }

  // Compression and filter has to be zero, progressive can be [0, 1].
  if (compression != 0 || filter != 0 || progressive >= 2) {
    return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
  }

  // Setup the image information.
  decoderImpl.addFlag(DecoderStatusFlags.kRead_IHDR);
  decoderImpl.colorType = colorType;
  decoderImpl.sampleDepth = sampleDepth;
  decoderImpl.sampleCount = _kColorTypeToSampleCountTable[colorType];

  final BLImageInfo imageInfo = decoderImpl.imageInfo;
  imageInfo.size.reset(w, h);
  imageInfo.depth = (sampleDepth * decoderImpl.sampleCount) & 0xFFFF;
  imageInfo.frameCount = 1;
  imageInfo.flags = progressive != 0
      ? BLImageInfoFlags.kProgressive
      : BLImageInfoFlags.kNoFlags;

  imageInfo.format = 'PNG';
  imageInfo.compression = 'DEFLATE';

  final int outputFormat =
      colorType == kColorType2_RGB ? BLFormat.kXRGB32 : BLFormat.kPRGB32;

  decoderImpl.outputFormat = outputFormat;
  decoderImpl.bufferIndex = chunkReader.ptr;

  // Read Extra Chunks to Detect APNG
  // --------------------------------

  while (chunkReader.hasChunk()) {
    chunkTag = chunkReader.readChunkTag();
    chunkSize = chunkReader.readChunkSize();

    if (!chunkReader.hasChunkWithSize(chunkSize)) {
      break;
    }

    if (chunkTag == _kTagacTL) {
      // Animated PNG chunk.
      if (chunkSize != _kPngChunkDataSize_acTL) {
        // Don't refuse the file, but don't mark it as APNG (we would just
        // treat it as a regular PNG if 'acTL' is broken).
        break;
      }

      final int frameCount = chunkReader.readUInt32(_kPngChunkHeaderSize + 0);
      final int repeatCount = chunkReader.readUInt32(_kPngChunkHeaderSize + 4);

      if (frameCount <= 1) {
        break;
      }

      imageInfo.frameCount = frameCount;
      imageInfo.repeatCount = repeatCount;
      imageInfo.format = 'APNG';
      decoderImpl.addFlag(DecoderStatusFlags.kRead_acTL);
      break;
    }

    if (chunkTag == _kTagIHDR ||
        chunkTag == _kTagPLTE ||
        chunkTag == _kTagIDAT ||
        chunkTag == _kTagIEND) {
      break;
    }

    chunkReader.advance(_kPngChunkBaseSize + chunkSize);
  }

  return BLResultCode.kSuccess;
}

/// Reads initial chunks and stops at the beginning of pixel data ('IDAT' and
/// 'fdAT') or 'IEND'.
BLResult _decoderReadImportantChunks(
    BLPngDecoderImpl decoderImpl, Uint8List p, int size) {
  // Don't read beyond the user provided buffer.
  if (size < decoderImpl.bufferIndex) {
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  final Uint32List paletteData = decoderImpl.paletteData;
  final _ChunkReader chunkReader =
      _ChunkReader(p, decoderImpl.bufferIndex, size);
  for (;;) {
    if (!chunkReader.hasChunk()) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    final int chunkTag = chunkReader.readChunkTag();
    final int chunkSize = chunkReader.readChunkSize();

    if (!chunkReader.hasChunkWithSize(chunkSize)) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    if (chunkTag == _kTagPLTE) {
      // Read 'PLTE' Chunk (Once)
      // ------------------------

      // 1. There must not be more than one PLTE chunk.
      // 2. It must precede the first IDAT chunk (also tRNS chunk).
      // 3. Contains 1...256 RGB palette entries.
      if (decoderImpl.hasFlag(
          DecoderStatusFlags.kRead_PLTE | DecoderStatusFlags.kRead_tRNS)) {
        return blMakeError(BLResultCode.kErrorPngInvalidPlte);
      }

      if (chunkSize == 0 || chunkSize > 768 || (chunkSize % 3) != 0) {
        return blMakeError(BLResultCode.kErrorPngInvalidPlte);
      }

      chunkReader.advanceChunkHeader();

      int i = 0;
      final int paletteSize = chunkSize ~/ 3;

      decoderImpl.addFlag(DecoderStatusFlags.kRead_PLTE);
      decoderImpl.paletteSize = paletteSize;

      while (i < paletteSize) {
        paletteData[i++] = 0xFF000000 |
            (chunkReader.readUInt8(0) << 16) |
            (chunkReader.readUInt8(1) << 8) |
            chunkReader.readUInt8(2);
        chunkReader.advance(3);
      }

      while (i < 256) {
        paletteData[i++] = 0xFF000000;
      }

      chunkReader.advance(4); // CRC32
    } else if (chunkTag == _kTagtRNS) {
      // Read 'tRNS' Chunk (Once)
      // ------------------------

      final int colorType = decoderImpl.colorType;

      // 1. There must not be more than one 'tRNS' chunk.
      // 2. It must precede the first 'IDAT' chunk and follow a 'PLTE' chunk,
      //    if any.
      // 3. It is prohibited for color types 4 and 6.
      if (decoderImpl.hasFlag(DecoderStatusFlags.kRead_tRNS)) {
        return blMakeError(BLResultCode.kErrorPngInvalidTrns);
      }

      if (colorType == kColorType4_LUMA || colorType == kColorType6_RGBA) {
        return blMakeError(BLResultCode.kErrorPngInvalidTrns);
      }

      if (colorType == kColorType0_LUM) {
        // For color type 0 (grayscale), the tRNS chunk contains a single gray
        // level value, stored in the format:
        //   [0..1] Gray:  2 bytes, range 0 .. (2^depth)-1
        if (chunkSize != 2) {
          return blMakeError(BLResultCode.kErrorPngInvalidTrns);
        }

        final int gray = chunkReader.readUInt16(_kPngChunkHeaderSize);
        decoderImpl.colorKeyR = gray;
        decoderImpl.colorKeyG = gray;
        decoderImpl.colorKeyB = gray;
        decoderImpl.colorKeyA = 0;
        decoderImpl.addFlag(DecoderStatusFlags.kHasColorKey);

        chunkReader.advance(_kPngChunkBaseSize + 2);
      } else if (colorType == kColorType2_RGB) {
        // For color type 2 (truecolor), the tRNS chunk contains a single RGB
        // color value, stored in the format:
        //   [0..1] Red:   2 bytes, range 0 .. (2^depth)-1
        //   [2..3] Green: 2 bytes, range 0 .. (2^depth)-1
        //   [4..5] Blue:  2 bytes, range 0 .. (2^depth)-1
        if (chunkSize != 6) {
          return blMakeError(BLResultCode.kErrorPngInvalidTrns);
        }

        final int r = chunkReader.readUInt16(_kPngChunkHeaderSize + 0);
        final int g = chunkReader.readUInt16(_kPngChunkHeaderSize + 2);
        final int b = chunkReader.readUInt16(_kPngChunkHeaderSize + 4);

        decoderImpl.colorKeyR = r;
        decoderImpl.colorKeyG = g;
        decoderImpl.colorKeyB = b;
        decoderImpl.colorKeyA = 0;
        decoderImpl.addFlag(DecoderStatusFlags.kHasColorKey);

        chunkReader.advance(_kPngChunkBaseSize + 6);
      } else {
        // For color type 3 (indexed color), the tRNS chunk contains a series
        // of one-byte alpha values, corresponding to entries in the PLTE
        // chunk.
        assert(colorType == kColorType3_PAL);

        // 1. Has to follow PLTE if color type is 3.
        // 2. The tRNS chunk can contain 1...pal_size alpha values, but in
        //    general it can contain less than `pal_size` values, in that case
        //    the remaining alpha values are assumed to be 255.
        if (!decoderImpl.hasFlag(DecoderStatusFlags.kRead_PLTE) ||
            chunkSize == 0 ||
            chunkSize > decoderImpl.paletteSize) {
          return blMakeError(BLResultCode.kErrorPngInvalidTrns);
        }

        chunkReader.advanceChunkHeader();

        for (int i = 0; i < chunkSize; i++) {
          paletteData[i] =
              (paletteData[i] & 0x00FFFFFF) | (chunkReader.readUInt8(i) << 24);
        }

        chunkReader.advance(chunkSize + 4);
      }

      decoderImpl.addFlag(DecoderStatusFlags.kRead_tRNS);
    } else if (chunkTag == _kTagIHDR ||
        chunkTag == _kTagIDAT ||
        chunkTag == _kTagIEND ||
        chunkTag == _kTagfcTL) {
      // Stop - these will be read by a different function.
      break;
    } else {
      // NOTE: upstream has a dead branch here handling 'fcTL' (it's already
      // handled by the condition above).

      // Skip unknown or known, but unsupported chunks.
      chunkReader.advance(_kPngChunkBaseSize + chunkSize);
    }
  }

  // Create a pixel converter capable of converting PNG pixel data to BLImage
  // pixel data.
  final BLFormatInfo pngFmt = BLFormatInfo();
  pngFmt.depth = decoderImpl.sampleDepth;

  // `BL_BYTE_ORDER_NATIVE == BL_BYTE_ORDER_LE` (all Dart targets).
  pngFmt.addFlags(BLFormatFlags.kByteSwap);

  if (decoderImpl.colorType == kColorType0_LUM &&
      decoderImpl.sampleDepth <= 8) {
    // Treat grayscale images up to 8bpp as indexed and create a dummy
    // palette.
    _createGrayscalePalette(paletteData, decoderImpl.sampleDepth);

    // Handle color-key properly.
    if (decoderImpl.hasColorKey &&
        decoderImpl.colorKeyR < (1 << decoderImpl.sampleDepth)) {
      paletteData[decoderImpl.colorKeyR] = 0;
    }

    pngFmt.addFlags(BLFormatFlags.kRGBA | BLFormatFlags.kIndexed);
    pngFmt.palette = paletteData;
  } else if (decoderImpl.colorType == kColorType3_PAL) {
    pngFmt.addFlags(BLFormatFlags.kRGBA | BLFormatFlags.kIndexed);
    pngFmt.palette = paletteData;
  } else {
    pngFmt.depth *= decoderImpl.sampleCount;

    if (decoderImpl.colorType == kColorType0_LUM) {
      // TODO: [PNG] 16-BPC.
    } else if (decoderImpl.colorType == kColorType2_RGB) {
      pngFmt.addFlags(BLFormatFlags.kRGB);
      pngFmt.rSize = 8;
      pngFmt.rShift = 16;
      pngFmt.gSize = 8;
      pngFmt.gShift = 8;
      pngFmt.bSize = 8;
      pngFmt.bShift = 0;
    } else if (decoderImpl.colorType == kColorType4_LUMA) {
      pngFmt.addFlags(BLFormatFlags.kLUMA);
      pngFmt.rSize = 8;
      pngFmt.rShift = 8;
      pngFmt.gSize = 8;
      pngFmt.gShift = 8;
      pngFmt.bSize = 8;
      pngFmt.bShift = 8;
      pngFmt.aSize = 8;
      pngFmt.aShift = 0;
    } else if (decoderImpl.colorType == kColorType6_RGBA) {
      pngFmt.addFlags(BLFormatFlags.kRGBA);
      pngFmt.rSize = 8;
      pngFmt.rShift = 24;
      pngFmt.gSize = 8;
      pngFmt.gShift = 16;
      pngFmt.bSize = 8;
      pngFmt.bShift = 8;
      pngFmt.aSize = 8;
      pngFmt.aShift = 0;
    }

    if (decoderImpl.isCGBI) {
      final int t = pngFmt.rShift;
      pngFmt.rShift = pngFmt.bShift;
      pngFmt.bShift = t;
      if (pngFmt.hasFlag(BLFormatFlags.kAlpha)) {
        pngFmt.addFlags(BLFormatFlags.kPremultiplied);
      }
    }
  }

  final BLResult r = decoderImpl.pixelConverter.create(
      blFormatInfo[decoderImpl.outputFormat],
      pngFmt,
      BLPixelConverterCreateFlags.kDontCopyPalette |
          BLPixelConverterCreateFlags.kAlterablePalette);
  if (r != BLResultCode.kSuccess) return r;

  decoderImpl.bufferIndex = chunkReader.ptr;
  return BLResultCode.kSuccess;
}

void _copyPixels(Uint8List dst, int dstData, int dstStride, Uint8List src,
    int srcData, int srcStride, int w, int h) {
  for (int i = 0; i < h; i++) {
    dst.setRange(dstData, dstData + w, src, srcData);
    dstData += dstStride;
    srcData += srcStride;
  }
}

void _zeroPixels(Uint8List dst, int dstData, int dstStride, int w, int h) {
  for (int i = 0; i < h; i++) {
    dst.fillRange(dstData, dstData + w, 0);
    dstData += dstStride;
  }
}

List<InterlaceStep> _newSteps() =>
    List<InterlaceStep>.generate(7, (_) => InterlaceStep(), growable: false);

BLResult _decoderReadPixelData(
    BLPngDecoderImpl decoderImpl, BLImage imageOut, Uint8List input, int size) {
  // Number of bytes to overallocate so the DEFLATE decoder doesn't have to
  // run the slow loop at the end.
  const int kOutputSizeScratch = 1024;

  // Make sure we won't initialize our chunk reader out of range.
  if (size < decoderImpl.bufferIndex) {
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  final _ChunkReader chunkReader =
      _ChunkReader(input, decoderImpl.bufferIndex, size);

  int x = 0;
  int y = 0;
  int w = decoderImpl.imageInfo.size.w;
  int h = decoderImpl.imageInfo.size.h;

  // Advance Chunks
  // --------------

  final int frameTag = decoderImpl.frameIndex == 0 ? _kTagIDAT : _kTagfdAT;

  // Process all preceding chunks, which are not 'IDAT' or 'fdAT'.
  for (;;) {
    if (!chunkReader.hasChunk()) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    final int chunkTag = chunkReader.readChunkTag();
    final int chunkSize = chunkReader.readChunkSize();

    if (!chunkReader.hasChunkWithSize(chunkSize)) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    if (chunkTag == frameTag) {
      // Found a frame chunk.
      break;
    }

    if (chunkTag == _kTagIHDR) {
      return blMakeError(BLResultCode.kErrorPngMultipleIhdr);
    }

    if (chunkTag == _kTagIEND) {
      return blMakeError(BLResultCode.kErrorPngInvalidIend);
    }

    if (chunkTag == _kTagfcTL && decoderImpl.isAPNG) {
      if (decoderImpl.hasFctl) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }
      final BLResult r = _decoderReadFCTL(
          decoderImpl, chunkReader.ptr, input, chunkReader.ptr + 8, chunkSize);
      if (r != BLResultCode.kSuccess) return r;
    }

    chunkReader.advance(_kPngChunkBaseSize + chunkSize);
  }

  // Handle APNG Frame Window
  // ------------------------

  if (decoderImpl.frameIndex != 0) {
    if (!decoderImpl.hasFctl) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    x = decoderImpl.frameCtrl.x;
    y = decoderImpl.frameCtrl.y;
    w = decoderImpl.frameCtrl.w;
    h = decoderImpl.frameCtrl.h;
  }

  // Decode Pixel Data (DEFLATE)
  // ---------------------------

  final int sampleDepth = decoderImpl.sampleDepth;
  final int sampleCount = decoderImpl.sampleCount;

  final bool progressive =
      (decoderImpl.imageInfo.flags & BLImageInfoFlags.kProgressive) != 0;
  final int stepCount = progressive ? 7 : 1;

  final List<InterlaceStep> steps = _newSteps();
  final int pngPixelDataSize = _calculateInterlaceSteps(
      steps,
      progressive ? _interlaceTableAdam7 : _interlaceTableNone,
      stepCount,
      sampleDepth,
      sampleCount,
      w,
      h);

  if (pngPixelDataSize == 0) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  final ByteArray pngPixelData = decoderImpl.pngPixelData;
  final deflate.Decoder deflateDecoder = decoderImpl.deflateDecoder;

  BLResult r = deflateDecoder.init(decoderImpl.deflateFormat,
      deflate.DecoderOptions.kNeverReallocOutputBuffer);
  if (r != BLResultCode.kSuccess) return r;
  r = pngPixelData.clear();
  if (r != BLResultCode.kSuccess) return r;
  r = pngPixelData.reserve(pngPixelDataSize + kOutputSizeScratch);
  if (r != BLResultCode.kSuccess) return r;

  // Read 'IDAT' or 'fdAT' chunks - once the first chunk is found, it's
  // either the only chunk or there are consecutive chunks of the same type.
  // It's not allowed that the chunks are interleaved with chunks of a
  // different chunk tag.
  {
    int chunkSize = chunkReader.readChunkSize();
    // Was already checked...
    assert(chunkReader.hasChunkWithSize(chunkSize));

    for (;;) {
      // Zero chunks are allowed, however, they don't contain any data, thus
      // don't call the DEFLATE decoder with these.
      int chunkData = chunkReader.ptr + _kPngChunkHeaderSize;
      chunkReader.advance(_kPngChunkBaseSize + chunkSize);

      if (frameTag == _kTagfdAT) {
        // The 'fdAT' chunk starts with 4 bytes specifying the sequence.
        if (chunkSize < 4) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        chunkData += 4;
        chunkSize -= 4;
      }

      if (chunkSize > 0) {
        // When the decompression is done, verify whether the decompressed
        // data size matches the PNG pixel data size.
        final BLResult result =
            deflateDecoder.decode(pngPixelData, input, chunkData, chunkSize);
        if (result == BLResultCode.kSuccess) {
          if (pngPixelData.size != pngPixelDataSize) {
            return blMakeError(BLResultCode.kErrorInvalidData);
          }
          break;
        }

        // The decoder returns this error (which is not traced) in case that
        // the input data was not enough to decompress the data. It's not an
        // error if more pixel data chunks follow.
        if (result != BLResultCode.kErrorDataTruncated) {
          return result;
        }
      }

      // Consecutive chunks required.
      if (!chunkReader.hasChunk()) {
        return blMakeError(BLResultCode.kErrorDataTruncated);
      }

      chunkSize = chunkReader.readChunkSize();
      if (!chunkReader.hasChunkWithSize(chunkSize)) {
        return blMakeError(BLResultCode.kErrorDataTruncated);
      }

      final int chunkTag = chunkReader.readChunkTag();
      if (chunkTag != frameTag) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }
    }
  }

  decoderImpl.clearFlag(DecoderStatusFlags.kRead_fcTL);
  decoderImpl.bufferIndex = chunkReader.ptr;

  final Uint8List pngPixels = pngPixelData.data;
  const int pngPixelPtr = 0;
  final int bytesPerPixel = _max((sampleDepth * sampleCount) ~/ 8, 1);

  // Apply Inverse Filter
  // --------------------

  // If progressive `step_count` is 7 and `steps` array contains all windows.
  final ops.InverseFilterFunc inverseFilter =
      ops.funcTable.inverseFilter[bytesPerPixel]!;
  for (int i = 0; i < stepCount; i++) {
    final InterlaceStep step = steps[i];
    if (step.used != 0) {
      r = inverseFilter(pngPixels, pngPixelPtr + step.offset, bytesPerPixel,
          step.bpl, step.height);
      if (r != BLResultCode.kSuccess) return r;
    }
  }

  // Deinterlace & Copy/Blend
  // ------------------------

  final BLImageData imageData = BLImageData();

  if (decoderImpl.frameIndex == 0) {
    r = imageOut.create(w, h, decoderImpl.outputFormat);
    if (r != BLResultCode.kSuccess) return r;
  } else {
    // The animation requires that the user passes an image that has the
    // previous content, but we only want to verify its size and pixel
    // format.
    if (imageOut.width != decoderImpl.imageInfo.size.w ||
        imageOut.height != decoderImpl.imageInfo.size.h ||
        imageOut.format != decoderImpl.outputFormat) {
      return blMakeError(BLResultCode.kErrorInvalidState);
    }
  }

  r = imageOut.makeMutable(imageData);
  if (r != BLResultCode.kSuccess) return r;

  final int dstStride = imageData.stride;
  final Uint8List dst = imageData.pixelData!;
  int dstPixels = imageData.pixelOffset;

  if (decoderImpl.frameIndex != 0) {
    final int bpp = imageOut.depth ~/ 8;
    final FCTL prevCtrl = decoderImpl.prevCtrl;
    final int prevAreaWidthInBytes = prevCtrl.w * bpp;

    switch (prevCtrl.disposeOp) {
      case kAPNGDisposeOpBackground:
        _zeroPixels(dst, dstPixels + prevCtrl.y * dstStride + prevCtrl.x * bpp,
            dstStride, prevAreaWidthInBytes, prevCtrl.h);

      // Deviation: upstream saves the pixels for `kAPNGDisposeOpPrevious`
      // only when decoding frames other than the first one, so when the
      // first frame uses it, the next frame restores from
      // `previous_pixel_buffer` that was never written - and that
      // `ScopedBuffer` is never constructed either (`BLPngDecoderImpl::ctor()`
      // doesn't call its constructor), so it's an uninitialized pointer.
      // Proven with test/blend2d/codec_corpus_test.dart
      // (`ub_apng_first_dispose_previous`): upstream's second frame differs
      // between runs. The APNG specification says to treat
      // APNG_DISPOSE_OP_PREVIOUS of the first frame as
      // APNG_DISPOSE_OP_BACKGROUND, which the port does.
      case kAPNGDisposeOpPrevious when decoderImpl.frameIndex == 1:
        _zeroPixels(dst, dstPixels + prevCtrl.y * dstStride + prevCtrl.x * bpp,
            dstStride, prevAreaWidthInBytes, prevCtrl.h);

      case kAPNGDisposeOpPrevious:
        final Uint8List savedPixels = decoderImpl.previousPixelBuffer!;

        _copyPixels(
            dst,
            dstPixels + prevCtrl.y * dstStride + prevCtrl.x * bpp,
            dstStride,
            savedPixels,
            0,
            prevAreaWidthInBytes,
            prevAreaWidthInBytes,
            prevCtrl.h);

      default:
      // Do nothing if the dispose op is kAPNGDisposeOpNone.
    }

    dstPixels += y * dstStride + x * bpp;

    if (decoderImpl.frameCtrl.disposeOp == kAPNGDisposeOpPrevious) {
      final int copyAreaWidthInBytes = w * bpp;
      final Uint8List savedPixels =
          _scopedBufferAlloc(decoderImpl, h * copyAreaWidthInBytes);

      _copyPixels(savedPixels, 0, copyAreaWidthInBytes, dst, dstPixels,
          dstStride, copyAreaWidthInBytes, h);
    }

    // TODO: [APNG] kAPNGBlendOpOver is currently not supported.
    //
    // if (decoder_impl->frame_ctrl.blend_op == kBlendOpOver) {
    // }
  }

  final BLPixelConverter pc = decoderImpl.pixelConverter;

  if (progressive) {
    // PNG interlacing requires 7 steps, where 7th handles all even scanlines
    // (indexing from 1). This means that we can, in general, reuse the
    // buffer required by 7th step as a temporary to merge steps 1-6. To
    // achieve this, we need to:
    //
    //   1. Convert all even scanlines already ready by 7th step to `dst`.
    //      This makes the buffer ready to be reused.
    //   2. Merge pixels from steps 1-6 into that buffer.
    //   3. Convert all odd scanlines (from the reused buffer) to `dst`.
    //
    // We, in general, process 4 odd scanlines at a time, so we need the 7th
    // buffer to have enough space to hold them as well, if not, we allocate
    // an extra buffer and use it instead. This approach is good as small
    // images would probably require the extra buffer, but larger images can
    // reuse the 7th.
    assert(steps[6].width == w);
    assert(steps[6].height == h ~/ 2); // Half of the rows, rounded down.

    final int depth = sampleDepth * sampleCount;
    final int tmpHeight = _min((h + 1) ~/ 2, 4);
    int tmpBpl = steps[6].bpl;
    int tmpSize;

    if (steps[6].height != 0) {
      pc.convertRect(dst, dstPixels + dstStride, dstStride * 2, pngPixels,
          pngPixelPtr + 1 + steps[6].offset, tmpBpl, w, steps[6].height);
    }

    // Align `tmp_bpl` so we can use aligned memory writes and reads while
    // using it.
    tmpBpl = (tmpBpl + 15) & ~15;
    tmpSize = tmpBpl * tmpHeight;

    Uint8List tmpPixels;
    int tmpPixelPtr;

    // Decide whether to alloc an extra buffer or to reuse 7th.
    if (steps[6].size < tmpSize + 15) {
      tmpPixels = Uint8List(tmpSize + 15);
      tmpPixelPtr = 0;
    } else {
      tmpPixels = pngPixels;
      tmpPixelPtr = pngPixelPtr + steps[6].offset;
    }

    switch (depth) {
      case 1:
      case 2:
      case 4:
        _deinterlaceBits(depth, dst, dstPixels, dstStride, pc, tmpPixels,
            tmpPixelPtr, tmpBpl, pngPixels, steps, w, h);
      case 8:
      case 16:
      case 24:
      case 32:
        _deinterlaceBytes(depth >> 3, dst, dstPixels, dstStride, pc, tmpPixels,
            tmpPixelPtr, tmpBpl, pngPixels, steps, w, h);
    }
  } else {
    assert(steps[0].width == w);
    assert(steps[0].height == h);

    pc.convertRect(dst, dstPixels, dstStride, pngPixels, pngPixelPtr + 1,
        steps[0].bpl, w, h);
  }

  decoderImpl.frameIndex++;
  if (decoderImpl.isAPNG &&
      decoderImpl.frameIndex >= decoderImpl.imageInfo.frameCount) {
    // Restart the animation to create a loop.
    decoderImpl.frameIndex = 0;
    decoderImpl.bufferIndex = decoderImpl.firstFctlOffset;
  }

  return BLResultCode.kSuccess;
}

/// `previous_pixel_buffer.alloc(size)` (`ScopedBuffer` keeps the larger
/// buffer).
Uint8List _scopedBufferAlloc(BLPngDecoderImpl decoderImpl, int size) {
  final Uint8List? buf = decoderImpl.previousPixelBuffer;
  if (buf != null && buf.length >= size) return buf;
  return decoderImpl.previousPixelBuffer = Uint8List(size);
}

BLResult _decoderReadInfoImpl(
    BLImageDecoderImpl impl, BLImageInfo? infoOut, Uint8List data, int size) {
  final BLPngDecoderImpl decoderImpl = impl as BLPngDecoderImpl;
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
  final BLPngDecoderImpl decoderImpl = impl as BLPngDecoderImpl;
  final BLResult r = _decoderReadInfoImpl(decoderImpl, null, data, size);
  if (r != BLResultCode.kSuccess) return r;

  if (decoderImpl.frameIndex == 0 && decoderImpl.firstFctlOffset == 0) {
    final BLResult result =
        _decoderReadImportantChunks(decoderImpl, data, size);
    if (result != BLResultCode.kSuccess) {
      decoderImpl.lastResult = result;
      return result;
    }
  } else if (!decoderImpl.isAPNG) {
    return blMakeError(BLResultCode.kErrorNoMoreData);
  }

  {
    final BLResult result =
        _decoderReadPixelData(decoderImpl, imageOut, data, size);
    if (result != BLResultCode.kSuccess) {
      decoderImpl.lastResult = result;
      return result;
    }
    return BLResultCode.kSuccess;
  }
}

BLResult _decoderCreateImpl(BLImageDecoderCore self) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageDecoder);
  final BLPngDecoderImpl decoderImpl =
      BLPngDecoderImpl(_pngDecoderVirt, _pngCodecInstance);
  final BLResult r = blObjectAllocImpl(self, info.bits, decoderImpl);
  if (r != BLResultCode.kSuccess) return r;

  return _decoderRestartImpl(decoderImpl);
}

BLResult _decoderDestroyImpl(BLObjectImpl impl) {
  final BLPngDecoderImpl decoderImpl = impl as BLPngDecoderImpl;
  decoderImpl.dtor();
  return blObjectFreeImpl(decoderImpl);
}

// bl::Png::Codec - Encoder - OutputBuffer & ChunkWriter
// =====================================================

/// `OutputBuffer` + `ChunkWriter` (only the operations the encoder uses).
final class _OutputBuffer {
  final Uint8List data;
  int ptr;
  final int end;

  _OutputBuffer(this.data, this.ptr, int size) : end = ptr + size;

  int remainingSize() => end - ptr;

  void appendByte(int value) {
    assert(remainingSize() >= 1);
    data[ptr++] = value & 0xFF;
  }

  void appendUInt32BE(int value) {
    assert(remainingSize() >= 4);
    _writeU32BE(data, ptr, value);
    ptr += 4;
  }

  void appendData(List<int> bytes, int size) {
    assert(remainingSize() >= size);
    data.setRange(ptr, ptr + size, bytes);
    ptr += size;
  }
}

final class _ChunkWriter {
  int chunkData = 0;

  void start(_OutputBuffer output, int tag) {
    chunkData = output.ptr;
    output.appendUInt32BE(0);
    output.appendUInt32BE(tag);
  }

  void done(_OutputBuffer output) {
    final int start = chunkData + 8;
    final int chunkLength = output.ptr - start;

    // PNG Specification: CRC is calculated on the preceding bytes in the
    // chunk, including the chunk type code and chunk data fields, but not
    // including the length field.
    _writeU32BE(output.data, chunkData, chunkLength);
    output.appendUInt32BE(
        checksum.crc32(output.data, start - 4, chunkLength + 4));
  }
}

// bl::Png::Codec - Encoder - API
// ==============================

BLResult _encoderRestartImpl(BLImageEncoderImpl impl) {
  final BLPngEncoderImpl encoderImpl = impl as BLPngEncoderImpl;

  encoderImpl.lastResult = BLResultCode.kSuccess;
  encoderImpl.frameIndex = 0;
  encoderImpl.bufferIndex = 0;
  encoderImpl.compressionLevel = 6;

  return BLResultCode.kSuccess;
}

BLResult _encoderGetPropertyImpl(
    BLObjectImpl impl, String name, BLObjectCore valueOut) {
  final BLPngEncoderImpl encoderImpl = impl as BLPngEncoderImpl;

  if (name == 'compression') {
    return blVarAssignUInt64(valueOut, encoderImpl.compressionLevel);
  }

  return blObjectImplGetProperty(encoderImpl, name, valueOut);
}

BLResult _encoderSetPropertyImpl(
    BLObjectImpl impl, String name, BLObjectCore value) {
  final BLPngEncoderImpl encoderImpl = impl as BLPngEncoderImpl;

  if (name == 'compression') {
    final BLOut<int> v = BLOut<int>(0);
    final BLResult r = blVarToUInt64(value, v);
    if (r != BLResultCode.kSuccess) return r;
    // `bl_min<uint64_t>(v, 12)` (an unsigned comparison).
    final int level = v.value;
    encoderImpl.compressionLevel = (level >= 0 && level < 12) ? level : 12;
    return BLResultCode.kSuccess;
  }

  return blObjectImplSetProperty(encoderImpl, name, value);
}

BLResult _filterImageData(
    Uint8List data, int index, int stride, int bitsPerPixel, int w, int h) {
  for (int y = 0; y < h; y++) {
    data[index] = 0;
    index += stride;
  }

  return BLResultCode.kSuccess;
}

BLResult _encoderWriteFrameImpl(
    BLImageEncoderImpl impl, BLArrayCore dst, BLImage img) {
  final BLPngEncoderImpl encoderImpl = impl as BLPngEncoderImpl;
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

  // Setup target PNG format and other information.
  final BLFormatInfo pngFormatInfo = BLFormatInfo();
  int pngBitDepth = 0;
  int pngColorType = 0;

  switch (format) {
    case BLFormat.kPRGB32:
      pngFormatInfo.depth = 32;
      pngFormatInfo.flags = BLFormatFlags.kRGBA | BLFormatFlags.kBE;
      pngFormatInfo.setSizes(8, 8, 8, 8);
      pngFormatInfo.setShifts(24, 16, 8, 0);
      pngBitDepth = 8;
      pngColorType = 6;

    case BLFormat.kXRGB32:
      pngFormatInfo.depth = 24;
      pngFormatInfo.flags = BLFormatFlags.kRGB | BLFormatFlags.kBE;
      pngFormatInfo.setSizes(8, 8, 8, 0);
      pngFormatInfo.setShifts(16, 8, 0, 0);
      pngBitDepth = 8;
      pngColorType = 2;

    case BLFormat.kA8:
      pngFormatInfo.depth = 8;
      pngFormatInfo.flags = BLFormatFlags.kAlpha;
      pngFormatInfo.setSizes(0, 0, 0, 8);
      pngFormatInfo.setShifts(0, 0, 0, 0);
      pngBitDepth = 8;
      pngColorType = 0;
  }

  // Setup pixel converter and convert the input image to PNG representation.
  final BLPixelConverter pc = BLPixelConverter();
  r = pc.create(pngFormatInfo, blFormatInfo[format]);
  if (r != BLResultCode.kSuccess) return r;

  final int uncompressedStride = ((w * pngFormatInfo.depth + 7) ~/ 8) + 1;
  final int uncompressedDataSize = uncompressedStride * h;

  final Uint8List uncompressedData = Uint8List(uncompressedDataSize);

  r = pc.convertRect(uncompressedData, 1, uncompressedStride,
      imageData.pixelData!, imageData.pixelOffset, imageData.stride, w, h);
  if (r != BLResultCode.kSuccess) return r;
  r = _filterImageData(
      uncompressedData, 0, uncompressedStride, pngFormatInfo.depth, w, h);
  if (r != BLResultCode.kSuccess) return r;

  // Setup a deflate encoder - higher compression levels require more space,
  // so init it now.
  final deflate_enc.Encoder deflateEncoder = deflate_enc.Encoder();
  r = deflateEncoder.init(FormatType.kZlib, encoderImpl.compressionLevel);
  if (r != BLResultCode.kSuccess) return r;

  // Create PNG file.
  final int outputWorstCaseSize =
      deflateEncoder.minimumOutputBufferSize(uncompressedDataSize);

  const int ihdrSize = _kPngChunkBaseSize + _kPngChunkDataSize_IHDR;
  final int idatSize = _kPngChunkBaseSize + outputWorstCaseSize;
  const int iendSize = _kPngChunkBaseSize;

  final int reserveBytes = _kPngSignatureSize + ihdrSize + idatSize + iendSize;
  final BLArrayDataOut out = BLArrayDataOut();
  r = blArrayModifyOp(dst, BLModifyOp.kAppendFit, reserveBytes, out);
  if (r != BLResultCode.kSuccess) return r;

  // Prepare output buffer and chunk writer.
  final _OutputBuffer output =
      _OutputBuffer(ArrayInternal.getBytes(dst), out.index, reserveBytes);
  final _ChunkWriter chunk = _ChunkWriter();

  // Write PNG signature.
  output.appendData(_kPngSignature, _kPngSignatureSize);

  // Write IHDR chunk.
  chunk.start(output, _kTagIHDR);
  output.appendUInt32BE(w); // Image width.
  output.appendUInt32BE(h); // Image height.
  output.appendByte(pngBitDepth); // Bit depth (1, 2, 4, 8, 16).
  output.appendByte(pngColorType); // Color type (0, 2, 3, 4, 6).
  output.appendByte(0); // Compression method, must be zero.
  output.appendByte(0); // Filter method, must be zero.
  output.appendByte(0); // Interlace method (0 == no interlacing).
  chunk.done(output);

  // Write IDAT chunk.
  chunk.start(output, _kTagIDAT);
  output.ptr += deflateEncoder.compressTo(output.data, output.ptr,
      output.remainingSize(), uncompressedData, 0, uncompressedDataSize);
  chunk.done(output);

  // Write IEND chunk.
  chunk.start(output, _kTagIEND);
  chunk.done(output);

  ArrayInternal.setSize(dst, output.ptr);

  // `~BLPixelConverter()`.
  pc.destroy();
  return BLResultCode.kSuccess;
}

BLResult _encoderCreateImpl(BLImageEncoderCore self) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageEncoder);
  final BLPngEncoderImpl encoderImpl =
      BLPngEncoderImpl(_pngEncoderVirt, _pngCodecInstance);
  final BLResult r = blObjectAllocImpl(self, info.bits, encoderImpl);
  if (r != BLResultCode.kSuccess) return r;

  return _encoderRestartImpl(encoderImpl);
}

BLResult _encoderDestroyImpl(BLObjectImpl impl) {
  final BLPngEncoderImpl encoderImpl = impl as BLPngEncoderImpl;
  encoderImpl.dtor();
  return blObjectFreeImpl(encoderImpl);
}

// bl::Png::Codec - Codec API
// ==========================

BLResult _codecDestroyImpl(BLObjectImpl impl) {
  // Built-in codecs are never destroyed.
  return BLResultCode.kSuccess;
}

int _codecInspectDataImpl(BLImageCodecImpl impl, Uint8List data, int size) {
  // Minimum PNG size and signature.
  if (size < _kPngSignatureSize) return 0;
  for (int i = 0; i < _kPngSignatureSize; i++) {
    if (data[i] != _kPngSignature[i]) return 0;
  }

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

// bl::Png::Codec - Runtime Registration
// =====================================

/// `png_codec_on_init()`.
void pngCodecOnInit(BLRuntimeContext rt, BLArray<BLImageCodec> codecs) {
  ops.initFuncTable(rt);

  // Initialize PNG codec.
  _pngCodec.features = BLImageCodecFeatures.kRead |
      BLImageCodecFeatures.kWrite |
      BLImageCodecFeatures.kLossless;
  _pngCodec.name.assign('PNG');
  _pngCodec.vendor.assign('Blend2D');
  _pngCodec.mimeType.assign('image/png');
  _pngCodec.extensions.assign('png');

  _pngCodecInstance.d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageCodec), _pngCodec);

  codecs.append(BLImageCodec.view(_pngCodecInstance.d));
}
