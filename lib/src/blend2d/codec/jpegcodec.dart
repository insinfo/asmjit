// Port of blend2d/codec/jpegcodec_p.h and jpegcodec.cpp (JPEG codec,
// decoder only - upstream has no JPEG encoder).
//
// The JPEG codec is based on stb_image <https://github.com/nothings/stb>
// released into PUBLIC DOMAIN. Blend2D's JPEG codec can be distributed under
// Blend2D's ZLIB license or under STB's PUBLIC DOMAIN as well.
//
// Pointers become indexes: component planes (`DecoderComponent::data`) are
// `Uint8List`s, progressive coefficients (`DecoderComponent::coeff`) are
// `Int16List`s (offsets of `DecoderRun` are in elements, upstream's are in
// bytes). Memory comes from `bl::ScopedAllocator` upstream and is not
// initialized (except the coefficients); the Dart buffers start zeroed, so
// files that make upstream read memory it never wrote (a component without
// scan data, a quantization table that was never defined, the blocks that
// non-interleaved baseline scans skip - `advance[1]` of a baseline run is
// only right when `mcu_w * 8 == stride`, see codec_jpeg_dump.cpp) decode to
// deterministic pixels in the port and to whatever was in memory upstream.
//
// DEVIATION (upstream bug, proven by running upstream with AddressSanitizer,
// see tool/upstream_blend2d/codec_jpeg_dump.cpp, section
// `restart_overread`): after a restart marker `decoder_handle_restart()`
// advances the stream pointer past the marker, which is also where the
// previous `refill()` moved the stream end, so the pointer ends up 2 bytes
// past the end and `refill()` (which tests `ptr != end`) reads until it
// finds the next marker - past the end of the input when the data is
// truncated after a restart marker. The port restores the end of the stream
// to the end of the input after a restart (identical results whenever
// another marker follows, which is always the case upstream doesn't read
// out of bounds).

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
import 'jpeghuffman.dart';
import 'jpegops.dart' as ops;

// bl::Jpeg - Constants
// ====================

/// Size of JPEG's DCT block (N).
const int kDctSize = 8;

/// Size of JPEG's DCT block squared (NxN).
const int kDctSize2 = 8 * 8;

// JPEG markers.
const int kMarkerNULL = 0x00;
const int kMarkerTEM = 0x01;
const int kMarkerRES = 0x02;
const int kMarkerRES_LAST = 0xBF;
const int kMarkerSOF0 = 0xC0;
const int kMarkerSOF1 = 0xC1;
const int kMarkerSOF2 = 0xC2;
const int kMarkerSOF3 = 0xC3;
const int kMarkerDHT = 0xC4;
const int kMarkerSOF5 = 0xC5;
const int kMarkerSOF6 = 0xC6;
const int kMarkerSOF7 = 0xC7;
const int kMarkerJPG = 0xC8;
const int kMarkerSOF9 = 0xC9;
const int kMarkerSOF10 = 0xCA;
const int kMarkerSOF11 = 0xCB;
const int kMarkerDAC = 0xCC;
const int kMarkerSOF13 = 0xCD;
const int kMarkerSOF14 = 0xCE;
const int kMarkerSOF15 = 0xCF;
const int kMarkerRST = 0xD0;
const int kMarkerRST_LAST = 0xD7;
const int kMarkerSOI = 0xD8;
const int kMarkerEOI = 0xD9;
const int kMarkerSOS = 0xDA;
const int kMarkerDQT = 0xDB;
const int kMarkerDNL = 0xDC;
const int kMarkerDRI = 0xDD;
const int kMarkerDHP = 0xDE;
const int kMarkerEXP = 0xDF;
const int kMarkerAPP = 0xE0;
const int kMarkerAPP_LAST = 0xEF;
const int kMarkerAPP0 = 0xE0;
const int kMarkerAPP1 = 0xE1;
const int kMarkerAPP2 = 0xE2;
const int kMarkerAPP3 = 0xE3;
const int kMarkerAPP12 = 0xEC;
const int kMarkerAPP13 = 0xED;
const int kMarkerAPP14 = 0xEE;
const int kMarkerAPP15 = 0xEF;
const int kMarkerEXT = 0xF0;
const int kMarkerEXT_LAST = 0xFD;
const int kMarkerCOM = 0xFE;
const int kMarkerInvalid = 0xFF;

// JPEG colorspace constants.
const int kColorspaceNone = 0;
const int kColorspaceY = 1;
const int kColorspaceRGB = 2;
const int kColorspaceYCBCR = 3;
const int kColorspaceCMYK = 4;
const int kColorspaceYCCK = 5;
const int kColorspaceCount = 6;

// JPEG's density units specified by APP0-JFIF marker.
const int kDensityOnlyAspect = 0;
const int kDensityPixelsPerIN = 1;
const int kDensityPixelsPerCM = 2;
const int kDensityCount = 3;

// JPEG's thumbnail format specified by APP0-JFXX marker.
const int kThumbnailJPEG = 0;
const int kThumbnailPAL8 = 1;
const int kThumbnailRGB24 = 2;
const int kThumbnailCount = 3;

// JPEG's table class selector (DC, AC).
const int kTableDC = 0;
const int kTableAC = 1;
const int kTableCount = 2;

/// `DecoderStatusFlags` - bits of information collected from JPEG markers.
abstract final class DecoderStatusFlags {
  static const int kNoFlags = 0;
  static const int kDoneSOI = 0x00000001;
  static const int kDoneSOS = 0x00000002;
  static const int kDoneEOI = 0x00000004;
  static const int kDoneJFIF = 0x00000008;
  static const int kDoneJFXX = 0x00000010;
  static const int kDoneEXIF = 0x00000020;
  static const int kHasThumb = 0x80000000;
}

/// Tests whether the marker `m` is a SOF marker.
bool isMarkerSof(int m) => m >= kMarkerSOF0 && m <= kMarkerSOF2;

/// Tests whether the marker `m` is an RST marker.
bool isMarkerRst(int m) => m >= kMarkerRST && m <= kMarkerRST_LAST;

/// Tests whether the marker `m` is an APP marker.
bool isMarkerApp(int m) => m >= kMarkerAPP && m <= kMarkerAPP_LAST;

/// `MCUInfo`.
final class MCUInfo {
  /// MCU width/height in blocks (maximum sampling factor of all components).
  int sfW = 0;
  int sfH = 0;

  /// MCU width/height in pixels (resolution of a single MCU).
  int pxW = 0;
  int pxH = 0;

  /// Number of MCUs in horizontal/vertical direction.
  int countW = 0;
  int countH = 0;

  void reset() {
    sfW = 0;
    sfH = 0;
    pxW = 0;
    pxH = 0;
    countW = 0;
    countH = 0;
  }
}

/// `DecoderComponent`.
final class DecoderComponent {
  /// Raster data.
  Uint8List? data;

  /// Component ID.
  int compId = 0;

  /// Quantization table ID.
  int quantId = 0;

  /// DC Huffman-Table ID.
  int dcId = 0;

  /// AC Huffman-Table ID.
  int acId = 0;

  /// Effective width.
  int pxW = 0;

  /// Effective height.
  int pxH = 0;

  /// Oversized width to match the total width requires by all MCUs.
  int osW = 0;

  /// Oversized height to match the total height required by all MCUs.
  int osH = 0;

  /// Number of 8x8 blocks in horizontal direction.
  int blW = 0;

  /// Number of 8x8 blocks in vertical direction.
  int blH = 0;

  /// Horizontal sampling factor (width).
  int sfW = 0;

  /// Vertical sampling factor (height).
  int sfH = 0;

  /// DC prediction (modified during decoding phase).
  int dcPred = 0;

  /// Coefficients used only by progressive JPEGs.
  Int16List? coeff;

  void reset() {
    data = null;
    compId = 0;
    quantId = 0;
    dcId = 0;
    acId = 0;
    pxW = 0;
    pxH = 0;
    osW = 0;
    osH = 0;
    blW = 0;
    blH = 0;
    sfW = 0;
    sfH = 0;
    dcPred = 0;
    coeff = null;
  }
}

/// `DecoderSOS` - start of stream (SOS) data.
final class DecoderSOS {
  /// Maps a stream component index into the `DecoderComponent`.
  final List<DecoderComponent?> scComp =
      List<DecoderComponent?>.filled(4, null);

  /// Count of components in this stream.
  int scCount = 0;

  /// Start of spectral selection.
  int ssStart = 0;

  /// End of spectral selection.
  int ssEnd = 0;

  /// Successive approximation low bit.
  int saLowBit = 0;

  /// Successive approximation high bit.
  int saHighBit = 0;

  void reset() {
    scComp.fillRange(0, 4, null);
    scCount = 0;
    ssStart = 0;
    ssEnd = 0;
    saLowBit = 0;
    saHighBit = 0;
  }
}

/// `DecoderThumbnail` - in case of RGB24 or PAL8 thumbnail data, the index
/// points to the first byte describing W, H, and then data follows. In case
/// of an embedded JPEG the `index` points to the first byte of that JPEG.
final class DecoderThumbnail {
  /// Thumbnail format, see thumbnail formats.
  int format = 0;

  /// Thumbnail width and height (8-bit, as in JFIF spec.).
  int w = 0;
  int h = 0;

  /// Index of the thumbnail data from the beginning of the stream.
  int index = 0;

  /// Thumbnail data size (raw data, the JFIF headers not included here).
  int size = 0;

  void reset() {
    format = 0;
    w = 0;
    h = 0;
    index = 0;
    size = 0;
  }
}

/// `DecoderRun` - one component of a scan.
final class _DecoderRun {
  /// Component linked with the run.
  DecoderComponent? comp;

  /// Current data index (advanced during decoding).
  int data = 0;

  /// De-quantization table.
  Uint16List? qTable;

  /// Count of 8x8 blocks required by a single MCU, calculated as
  /// `sf_w * sf_h`.
  int count = 0;

  /// Stride.
  int stride = 0;

  /// Horizontal/Vertical advance per MCU.
  int advance0 = 0;
  int advance1 = 0;

  /// Offsets of all blocks of this component that are part of a single MCU.
  final Int32List offset = Int32List(16);
}

/// `DecoderUpsample`.
final class _DecoderUpsample {
  final Int32List line = Int32List(2);

  /// Expansion factor in each axis.
  int hs = 0;
  int vs = 0;

  /// Horizontal pixels pre-expansion.
  int wLores = 0;

  /// How far through vertical expansion we are.
  int ystep = 0;

  /// Which pre-expansion row we're on.
  int ypos = 0;

  /// Selected upsample function.
  ops.UpsampleFunc upsample = ops.upsample1x1;
}

/// `BLJpegDecoderImpl`.
final class BLJpegDecoderImpl extends BLImageDecoderImpl {
  /// JPEG image information.
  final BLImageInfo imageInfo = BLImageInfo();

  /// JPEG decoder flags.
  int statusFlags = 0;

  /// Restart interval as specified by DRI marker.
  int restartInterval = 0;

  /// SOF marker (so we can select right decompression algorithm), initially
  /// zero.
  int sofMarker = 0;

  /// Colorspace.
  int colorspace = 0;

  /// True if the data contains zero height (delayed height).
  int delayedHeight = 0;

  /// JFIF major version (if present).
  int jfifMajor = 0;

  /// JFIF minor version (if present).
  int jfifMinor = 0;

  /// Mask of all defined DC tables.
  int dcTableMask = 0;

  /// Mask of all defined AC tables.
  int acTableMask = 0;

  /// Mask of all defined (de)quantization tables.
  int qTableMask = 0;

  /// JPEG decoder MCU information.
  final MCUInfo mcu = MCUInfo();

  /// JPEG decoder's current stream data (defined and overwritten by SOS
  /// markers).
  final DecoderSOS sos = DecoderSOS();

  /// JPEG decoder thumbnail data.
  final DecoderThumbnail thumb = DecoderThumbnail();

  /// JPEG decoder components.
  final List<DecoderComponent> comp =
      List<DecoderComponent>.generate(4, (_) => DecoderComponent());

  /// JPEG Huffman DC tables.
  final List<DecoderHuffmanDCTable> dcTable =
      List<DecoderHuffmanDCTable>.generate(4, (_) => DecoderHuffmanDCTable());

  /// JPEG Huffman AC tables.
  final List<DecoderHuffmanACTable> acTable =
      List<DecoderHuffmanACTable>.generate(4, (_) => DecoderHuffmanACTable());

  /// JPEG quantization tables.
  final List<Uint16List> qTable =
      List<Uint16List>.generate(4, (_) => Uint16List(kDctSize2));

  // Working state (locals of the upstream functions, kept here so decoding
  // doesn't allocate).

  final DecoderBitStream _stream = DecoderBitStream();
  final List<_DecoderRun> _runs =
      List<_DecoderRun>.generate(4, (_) => _DecoderRun());
  final Int16List _tmpBlock = Int16List(kDctSize2);
  final List<int> _bytesConsumed = <int>[0];

  /// `consumed_bytes` output of `decoder_process_marker()` and
  /// `decoder_process_stream()`.
  int _consumedBytes = 0;

  BLJpegDecoderImpl(super.virt, super.codec);
}

/// `BLJpegCodecImpl`.
final class BLJpegCodecImpl extends BLImageCodecImpl {
  BLJpegCodecImpl(super.virt);
}

// bl::Jpeg::Codec - Globals
// =========================

final BLJpegCodecImpl _jpegCodec = BLJpegCodecImpl(_jpegCodecVirt);
final BLImageCodecCore _jpegCodecInstance = BLImageCodecCore();

const BLImageCodecVirt _jpegCodecVirt = BLImageCodecVirt(
  destroy: _codecDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  inspectData: _codecInspectDataImpl,
  createDecoder: _codecCreateDecoderImpl,
  createEncoder: _codecCreateEncoderImpl,
);

const BLImageDecoderVirt _jpegDecoderVirt = BLImageDecoderVirt(
  destroy: _decoderDestroyImpl,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  restart: _decoderRestartImpl,
  readInfo: _decoderReadInfoImpl,
  readFrame: _decoderReadFrameImpl,
);

// bl::Jpeg::Decoder - DeZigZag Table
// ==================================

/// Mapping table of zigzagged 8x8 data into a natural order.
final Uint8List _decoderDeZigZagTable = Uint8List.fromList(<int>[
  0, 1, 8, 16, 9, 2, 3, 10, //
  17, 24, 32, 25, 18, 11, 4, 5,
  12, 19, 26, 33, 40, 48, 41, 34,
  27, 20, 13, 6, 7, 14, 21, 28,
  35, 42, 49, 56, 57, 50, 43, 36,
  29, 22, 15, 23, 30, 37, 44, 51,
  58, 59, 52, 45, 38, 31, 39, 46,
  53, 60, 61, 54, 47, 55, 62, 63,

  // These are not part of JPEG's spec, however, it's convenient as the
  // decoder doesn't have to check whether the coefficient index is out of
  // bounds.
  63, 63, 63, 63, 63, 63, 63, 63,
  63, 63, 63, 63, 63, 63, 63, 63,
]);

int _readU16BE(Uint8List p, int o) => (p[o] << 8) | p[o + 1];

// bl::Jpeg::Decoder - Process Marker
// ==================================

/// `decoder_process_marker()`: [p] is the index of the marker payload in
/// [data] and [remain] the number of bytes available. The number of bytes
/// consumed is stored in `_consumedBytes`.
BLResult _decoderProcessMarker(
    BLJpegDecoderImpl decoderImpl, int m, Uint8List data, int p, int remain) {
  // Should be zero when passed in.
  decoderImpl._consumedBytes = 0;

  final BLImageInfo imageInfo = decoderImpl.imageInfo;

  // SOF - Start of Frame
  // --------------------
  //
  //        WORD - Size (Consumed by GET_PAYLOAD_...)
  //
  //   [00] BYTE - Precision `P`
  //   [01] WORD - Height `Y`
  //   [03] WORD - Width `X`
  //   [05] BYTE - Number of components `Nf`
  //
  //   [06] Specification of each component [0..Nf] {
  //        [00] BYTE Component identifier `id`
  //        [01] BYTE Horizontal `Hi` and vertical `Vi` sampling factor
  //        [02] BYTE Quantization table destination selector `TQi`
  //   }

  if (isMarkerSof(m)) {
    final int sofMarker = m;

    // Forbid multiple SOF markers in a single JPEG file.
    if (decoderImpl.sofMarker != 0) {
      return blMakeError(BLResultCode.kErrorJpegMultipleSof);
    }

    // Check if SOF type is supported.
    if (sofMarker != kMarkerSOF0 &&
        sofMarker != kMarkerSOF1 &&
        sofMarker != kMarkerSOF2) {
      return blMakeError(BLResultCode.kErrorJpegUnsupportedSof);
    }

    // 11 bytes is a minimum size of SOF describing exactly one component.
    // GET_PAYLOAD_SIZE(2 + 6 + 3).
    const int kMinSize = 2 + 6 + 3;
    if (remain < kMinSize) return blMakeError(BLResultCode.kErrorDataTruncated);
    final int size = _readU16BE(data, p);
    if (size < kMinSize) return blMakeError(BLResultCode.kErrorInvalidData);
    if (size > remain) return blMakeError(BLResultCode.kErrorDataTruncated);
    p += 2;
    remain = size - 2;

    final int bpp = data[p + 0];
    final int h = _readU16BE(data, p + 1);
    final int w = _readU16BE(data, p + 3);
    final int componentCount = data[p + 5];

    if (size != 8 + 3 * componentCount) {
      return blMakeError(BLResultCode.kErrorJpegInvalidSof);
    }

    // Advance header.
    p += 6;

    if (w == 0) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    // TODO: [JPEG] Unsupported delayed height (0).
    if (h == 0) {
      return blMakeError(BLResultCode.kErrorJpegUnsupportedFeature);
    }

    if (w > BLRuntimeLimits.kMaxImageSize ||
        h > BLRuntimeLimits.kMaxImageSize) {
      return blMakeError(BLResultCode.kErrorImageTooLarge);
    }

    // Check number of components and SOF size.
    if (componentCount != 1 && componentCount != 3) {
      return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
    }

    // TODO: [JPEG] 16-BPC.
    if (bpp != 8) {
      return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
    }

    // Maximum horizontal/vertical sampling factor of all components.
    int mcuSfW = 1;
    int mcuSfH = 1;

    int i, j;
    for (i = 0; i < componentCount; i++, p += 3) {
      final DecoderComponent comp = decoderImpl.comp[i];

      // Check if the ID doesn't collide with previous components.
      final int compId = data[p + 0];
      for (j = 0; j < i; j++) {
        if (decoderImpl.comp[j].compId == compId) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }
      }

      // TODO: [JPEG] Is this necessary?
      // Required by JFIF.
      if (compId != i + 1) {
        // Some version of JpegTran outputs non-JFIF-compliant files!
        if (compId != i) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }
      }

      // Horizontal/Vertical sampling factor.
      final int sf = data[p + 1];
      int sfW = sf >> 4;
      int sfH = sf & 15;

      if (sfW == 0 || sfW > 4 || sfH == 0 || sfH > 4) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      // Bail to 1 if there is only one component as it contributes to
      // nothing.
      if (componentCount == 1) {
        sfW = 1;
        sfH = 1;
      }

      // Quantization ID.
      final int quantId = data[p + 2];
      if (quantId > 3) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      // Save to DecoderComponent.
      comp.compId = compId;
      comp.sfW = sfW;
      comp.sfH = sfH;
      comp.quantId = quantId;

      // We need to know maximum horizontal and vertical sampling factor to
      // calculate the correct MCU size (WxH).
      if (sfW > mcuSfW) mcuSfW = sfW;
      if (sfH > mcuSfH) mcuSfH = sfH;
    }

    // Compute interleaved MCU info.
    final int mcuPxW = mcuSfW * kDctSize;
    final int mcuPxH = mcuSfH * kDctSize;

    final int mcuCountW = (w + mcuPxW - 1) ~/ mcuPxW;
    final int mcuCountH = (h + mcuPxH - 1) ~/ mcuPxH;
    final bool isBaseline = sofMarker != kMarkerSOF2;

    for (i = 0; i < componentCount; i++) {
      final DecoderComponent comp = decoderImpl.comp[i];

      // Number of effective pixels (e.g. for non-interleaved MCU).
      comp.pxW = (w * comp.sfW + mcuSfW - 1) ~/ mcuSfW;
      comp.pxH = (h * comp.sfH + mcuSfH - 1) ~/ mcuSfH;

      // Allocate enough memory for all blocks even those that won't be used
      // fully.
      comp.blW = mcuCountW * comp.sfW;
      comp.blH = mcuCountH * comp.sfH;

      comp.osW = comp.blW * kDctSize;
      comp.osH = comp.blH * kDctSize;

      comp.data = Uint8List(comp.osW * comp.osH);

      if (!isBaseline) {
        comp.coeff = Int16List(comp.blW * comp.blH * kDctSize2);
      }
    }

    // Everything seems ok, store the image information.
    imageInfo.flags = 0;
    imageInfo.size.reset(w, h);
    imageInfo.depth = componentCount * bpp;
    imageInfo.planeCount = componentCount;
    imageInfo.frameCount = 1;

    if (!isBaseline) {
      imageInfo.flags |= BLImageInfoFlags.kProgressive;
    }

    decoderImpl.sofMarker = sofMarker;
    decoderImpl.delayedHeight = h == 0 ? 1 : 0;
    decoderImpl.mcu.sfW = mcuSfW;
    decoderImpl.mcu.sfH = mcuSfH;
    decoderImpl.mcu.pxW = mcuPxW & 0xFF;
    decoderImpl.mcu.pxH = mcuPxH & 0xFF;
    decoderImpl.mcu.countW = mcuCountW;
    decoderImpl.mcu.countH = mcuCountH;

    decoderImpl._consumedBytes = size;
    return BLResultCode.kSuccess;
  }

  // DHT - Define Huffman Table
  // --------------------------
  //
  //        WORD - Size (Consumed by GET_PAYLOAD_...)
  //
  //   [00] BYTE - Table class `tc` and table identifier `ti`.
  //   [01] 16xB - The count of Huffman codes of size 1..16.
  //
  //   [17] .... - The one byte symbols sorted by Huffman code. The number of
  //               symbols is the sum of the 16 code counts.

  if (m == kMarkerDHT) {
    // GET_PAYLOAD_SIZE(2 + 17).
    const int kMinSize = 2 + 17;
    if (remain < kMinSize) return blMakeError(BLResultCode.kErrorDataTruncated);
    final int size = _readU16BE(data, p);
    if (size < kMinSize) return blMakeError(BLResultCode.kErrorInvalidData);
    if (size > remain) return blMakeError(BLResultCode.kErrorDataTruncated);
    p += 2;
    remain = size - 2;

    final List<int> bytesConsumed = decoderImpl._bytesConsumed;
    while (remain != 0) {
      final int q = data[p++];
      remain--;

      final int tableClass = q >> 4; // Table class.
      final int tableId = q & 15; // Table id (0-3).

      // Invalid class or id.
      if (tableClass >= kTableCount || tableId > 3) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      BLResult r;
      if (tableClass == kTableDC) {
        r = buildHuffmanDC(
            decoderImpl.dcTable[tableId], data, p, remain, bytesConsumed);
        if (r != BLResultCode.kSuccess) return r;
        decoderImpl.dcTableMask = (decoderImpl.dcTableMask | (1 << tableId));
      } else {
        r = buildHuffmanAC(
            decoderImpl.acTable[tableId], data, p, remain, bytesConsumed);
        if (r != BLResultCode.kSuccess) return r;
        decoderImpl.acTableMask = (decoderImpl.acTableMask | (1 << tableId));
      }

      p += bytesConsumed[0];
      remain -= bytesConsumed[0];
    }

    decoderImpl._consumedBytes = size;
    return BLResultCode.kSuccess;
  }

  // DQT - Define Quantization Table
  // -------------------------------
  //
  //        WORD - Size (Consumed by GET_PAYLOAD_...)
  //
  //   [00] BYTE - Quantization value size `quant_sz` (0-1) and table
  //               identifier `quant_id`.
  //   [01] .... - 64 or 128 bytes depending on `qs`.

  if (m == kMarkerDQT) {
    // GET_PAYLOAD_SIZE(2 + 65).
    const int kMinSize = 2 + 65;
    if (remain < kMinSize) return blMakeError(BLResultCode.kErrorDataTruncated);
    final int size = _readU16BE(data, p);
    if (size < kMinSize) return blMakeError(BLResultCode.kErrorInvalidData);
    if (size > remain) return blMakeError(BLResultCode.kErrorDataTruncated);
    p += 2;
    remain = size - 2;

    while (remain >= 65) {
      final int q = data[p++];

      final int qSize = q >> 4;
      final int qId = q & 15;

      if (qSize > 1 || qId > 3) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      final Uint16List qTable = decoderImpl.qTable[qId];
      final int requiredSize = 1 + 64 * (qSize + 1);

      if (requiredSize > remain) {
        break;
      }

      if (qSize == 0) {
        for (int k = 0; k < 64; k++, p++) {
          qTable[_decoderDeZigZagTable[k]] = data[p];
        }
      } else {
        for (int k = 0; k < 64; k++, p += 2) {
          qTable[_decoderDeZigZagTable[k]] = _readU16BE(data, p);
        }
      }

      decoderImpl.qTableMask = (decoderImpl.qTableMask | (1 << qId));
      remain -= requiredSize;
    }

    if (remain != 0) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    decoderImpl._consumedBytes = size;
    return BLResultCode.kSuccess;
  }

  // DRI - Define Restart Interval
  // -----------------------------
  //
  //        WORD - Size (Consumed by GET_PAYLOAD_...)
  //
  //   [00] WORD - Restart interval.

  if (m == kMarkerDRI) {
    if (remain < 4) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    final int size = _readU16BE(data, p + 0);
    final int ri = _readU16BE(data, p + 2);

    // DRI payload should be 4 bytes.
    if (size != 4) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    decoderImpl.restartInterval = ri;
    decoderImpl._consumedBytes = size;
    return BLResultCode.kSuccess;
  }

  // SOS - Start of Scan
  // -------------------
  //
  //        WORD - Size (Consumed by GET_PAYLOAD_...)
  //
  //   [00] BYTE - Number of components in this SOS:
  //
  //   [01] Specification of each component - {
  //        [00] BYTE - Component ID
  //        [01] BYTE - DC and AC Selector
  //   }
  //
  //   [01 + NumComponents * 2]:
  //        [00] BYTE - Spectral Selection Start
  //        [01] BYTE - Spectral Selection End
  //        [02] BYTE - Successive Approximation High/Low

  if (m == kMarkerSOS) {
    // GET_PAYLOAD_SIZE(2 + 6).
    const int kMinSize = 2 + 6;
    if (remain < kMinSize) return blMakeError(BLResultCode.kErrorDataTruncated);
    final int size = _readU16BE(data, p);
    if (size < kMinSize) return blMakeError(BLResultCode.kErrorInvalidData);
    if (size > remain) return blMakeError(BLResultCode.kErrorDataTruncated);
    p += 2;
    remain = size - 2;

    final int sofMarker = decoderImpl.sofMarker;
    final int componentCount = imageInfo.planeCount;

    final int scCount = data[p++];
    int scMask = 0;

    if (size != 6 + scCount * 2) {
      return blMakeError(BLResultCode.kErrorImageUnknownFileFormat);
    }

    if (scCount < 1 || scCount > componentCount) {
      return blMakeError(BLResultCode.kErrorJpegInvalidSos);
    }

    final int ssStart = data[p + scCount * 2 + 0];
    int ssEnd = data[p + scCount * 2 + 1];
    final int saLowBit = data[p + scCount * 2 + 2] & 15;
    final int saHighBit = data[p + scCount * 2 + 2] >> 4;

    if (sofMarker == kMarkerSOF0 || sofMarker == kMarkerSOF1) {
      if (ssStart != 0 || saLowBit != 0 || saHighBit != 0) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      // The value should be 63, but it's zero sometimes.
      ssEnd = 63;
    }

    if (sofMarker == kMarkerSOF2) {
      if (ssStart > 63 ||
          ssEnd > 63 ||
          ssStart > ssEnd ||
          saLowBit > 13 ||
          saHighBit > 13) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      // AC & DC cannot be merged in a progressive JPEG.
      if (ssStart == 0 && ssEnd != 0) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }
    }

    final DecoderSOS sos = decoderImpl.sos;
    sos.scCount = scCount;
    sos.ssStart = ssStart;
    sos.ssEnd = ssEnd;
    sos.saLowBit = saLowBit;
    sos.saHighBit = saHighBit;

    for (int i = 0; i < scCount; i++, p += 2) {
      final int compId = data[p + 0];
      int index = 0;

      while (decoderImpl.comp[index].compId != compId) {
        if (++index >= componentCount) {
          return blMakeError(BLResultCode.kErrorJpegInvalidSos);
        }
      }

      // One huffman stream shouldn't overwrite the same component.
      if ((scMask & (1 << index)) != 0) {
        return blMakeError(BLResultCode.kErrorJpegInvalidSos);
      }

      scMask |= 1 << index;

      final int selector = data[p + 1];
      final int acId = selector & 15;
      final int dcId = selector >> 4;

      // Validate AC & DC selectors.
      if (acId > 3 ||
          ((decoderImpl.acTableMask & (1 << acId)) == 0 && ssEnd > 0)) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      if (dcId > 3 ||
          ((decoderImpl.dcTableMask & (1 << dcId)) == 0 && ssEnd == 0)) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      // Link the current component to the `index` and update AC & DC
      // selectors.
      final DecoderComponent comp = decoderImpl.comp[index];
      comp.dcId = dcId;
      comp.acId = acId;
      sos.scComp[i] = comp;
    }

    decoderImpl._consumedBytes = size;
    return BLResultCode.kSuccess;
  }

  // APP - Application
  // -----------------

  if (isMarkerApp(m)) {
    // GET_PAYLOAD_SIZE(2).
    const int kMinSize = 2;
    if (remain < kMinSize) return blMakeError(BLResultCode.kErrorDataTruncated);
    final int size = _readU16BE(data, p);
    if (size < kMinSize) return blMakeError(BLResultCode.kErrorInvalidData);
    if (size > remain) return blMakeError(BLResultCode.kErrorDataTruncated);
    p += 2;
    remain = size - 2;

    // APP0 - "JFIF\0"
    // ---------------

    if (m == kMarkerAPP0 && remain >= 5 && _matchTag(data, p, _kJFIF)) {
      if ((decoderImpl.statusFlags & DecoderStatusFlags.kDoneJFIF) != 0) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      if (remain < 14) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      final int jfifMajor = data[p + 5];
      final int jfifMinor = data[p + 6];

      // Check the density unit, correct it to aspect-only if it's wrong, but
      // don't fail as of one wrong value won't make any difference anyway.
      final int densityUnit = data[p + 7];
      final int xDensity = _readU16BE(data, p + 8);
      final int yDensity = _readU16BE(data, p + 10);

      switch (densityUnit) {
        case kDensityOnlyAspect:
          // TODO: [JPEG]
          break;

        case kDensityPixelsPerIN:
          imageInfo.densityW = xDensity.toDouble() * 39.3701;
          imageInfo.densityH = yDensity.toDouble() * 39.3701;

        case kDensityPixelsPerCM:
          imageInfo.densityW = (xDensity * 100).toDouble();
          imageInfo.densityH = (yDensity * 100).toDouble();

        default:
      }

      final int thumbW = data[p + 12];
      final int thumbH = data[p + 13];

      decoderImpl.statusFlags |= DecoderStatusFlags.kDoneJFIF;
      decoderImpl.jfifMajor = jfifMajor;
      decoderImpl.jfifMinor = jfifMinor;

      if (thumbW != 0 && thumbH != 0) {
        final int thumbSize = thumbW * thumbH * 3;

        if (thumbSize + 14 < remain) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final DecoderThumbnail thumb = decoderImpl.thumb;
        thumb.format = kThumbnailRGB24;
        thumb.w = thumbW;
        thumb.h = thumbH;
        thumb.index = decoderImpl.bufferIndex + 18;
        thumb.size = thumbSize;
        decoderImpl.statusFlags |= DecoderStatusFlags.kHasThumb;
      }
    }

    // APP0 - "JFXX\0"
    // ---------------

    if (m == kMarkerAPP0 && remain >= 5 && _matchTag(data, p, _kJFXX)) {
      if ((decoderImpl.statusFlags & DecoderStatusFlags.kDoneJFXX) != 0) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      if (remain < 6) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      final int format = data[p + 5];
      int thumbW = 0;
      int thumbH = 0;
      int thumbSize = 0;

      switch (format) {
        case kThumbnailJPEG:
          // Cannot overflow as the payload size is just 16-bit uint.
          thumbSize = remain - 6;

        case kThumbnailPAL8:
          thumbW = data[p + 6];
          thumbH = data[p + 7];
          thumbSize = 768 + thumbW * thumbH;

        case kThumbnailRGB24:
          thumbW = data[p + 6];
          thumbH = data[p + 7];
          thumbSize = thumbW * thumbH * 3;

        default:
          return blMakeError(BLResultCode.kErrorInvalidData);
      }

      if (thumbSize + 6 > remain) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      final DecoderThumbnail thumb = decoderImpl.thumb;
      thumb.format = format;
      thumb.w = thumbW;
      thumb.h = thumbH;
      thumb.index = decoderImpl.bufferIndex + 10;
      thumb.size = thumbSize;

      decoderImpl.statusFlags |=
          DecoderStatusFlags.kDoneJFXX | DecoderStatusFlags.kHasThumb;
    }

    // APP1 - "EXIF\0\0" is not handled upstream (commented out).

    decoderImpl._consumedBytes = size;
    return BLResultCode.kSuccess;
  }

  // COM - Comment
  // -------------

  if (m == kMarkerCOM) {
    // GET_PAYLOAD_SIZE(2).
    const int kMinSize = 2;
    if (remain < kMinSize) return blMakeError(BLResultCode.kErrorDataTruncated);
    final int size = _readU16BE(data, p);
    if (size < kMinSize) return blMakeError(BLResultCode.kErrorInvalidData);
    if (size > remain) return blMakeError(BLResultCode.kErrorDataTruncated);

    decoderImpl._consumedBytes = size;
    return BLResultCode.kSuccess;
  }

  // EOI - End of Image
  // ------------------

  if (m == kMarkerEOI) {
    decoderImpl.statusFlags |= DecoderStatusFlags.kDoneEOI;
    return BLResultCode.kSuccess;
  }

  // Invalid / Unknown
  // -----------------

  return blMakeError(BLResultCode.kErrorInvalidData);
}

/// "JFIF\0".
const List<int> _kJFIF = <int>[0x4A, 0x46, 0x49, 0x46, 0x00];

/// "JFXX\0".
const List<int> _kJFXX = <int>[0x4A, 0x46, 0x58, 0x58, 0x00];

bool _matchTag(Uint8List data, int p, List<int> tag) {
  for (int i = 0; i < tag.length; i++) {
    if (data[p + i] != tag[i]) return false;
  }
  return true;
}

// bl::Jpeg::Decoder - Process Stream
// ==================================

/// Called after a restart marker (RES) has been reached.
BLResult _decoderHandleRestart(
    BLJpegDecoderImpl decoderImpl, DecoderBitStream stream, int pEnd) {
  if (stream.restartCounter == 0 || --stream.restartCounter != 0) {
    return BLResultCode.kSuccess;
  }

  // I think this shouldn't be necessary to refill the code buffer/size as
  // all bytes should have been consumed. However, since the spec is so
  // vague, I'm not sure if this is necessary, recommended, or forbidden :(
  stream.refill();

  if (!stream.atEnd() ||
      pEnd - stream.ptr < 2 ||
      !isMarkerRst(stream.data[stream.ptr + 1])) {
    return blMakeError(BLResultCode.kErrorDecompressionFailed);
  }

  // Skip the marker and flush entropy bits.
  stream.flush();
  stream.advance(2);

  // DEVIATION: upstream keeps the end at the marker, 2 bytes before the
  // pointer (see the file comment).
  stream.end = pEnd;

  stream.eobRun = 0;
  stream.restartCounter = decoderImpl.restartInterval;

  // Reset DC predictions.
  final List<DecoderComponent> comp = decoderImpl.comp;
  comp[0].dcPred = 0;
  comp[1].dcPred = 0;
  comp[2].dcPred = 0;
  comp[3].dcPred = 0;
  return BLResultCode.kSuccess;
}

/// Decode a baseline 8x8 block.
BLResult _decoderReadBaselineBlock(BLJpegDecoderImpl decoderImpl,
    DecoderBitStream reader, DecoderComponent comp, Int16List dst) {
  final DecoderHuffmanTable dcTable = decoderImpl.dcTable[comp.dcId];
  final DecoderHuffmanACTable acTable = decoderImpl.acTable[comp.acId];
  final Uint8List deZigZag = _decoderDeZigZagTable;

  reader.refill();

  // Decode DC - Maximum Bytes Consumed: 4 (unescaped)
  // -------------------------------------------------

  int s;
  int dcPred = comp.dcPred;
  BLResult r = reader.readCode(dcTable);
  if (r != BLResultCode.kSuccess) return r;
  s = reader.codeValue;

  if (s != 0) {
    reader.refillIf32Bit();
    r = reader.requireBits(s);
    if (r != BLResultCode.kSuccess) return r;

    final int dcVal = reader.readSigned(s);
    dcPred = (dcPred + dcVal).toSigned(32);
    comp.dcPred = dcPred;
  }
  dst[0] = dcPred;

  // Decode AC - Maximum Bytes Consumed: 4 * 63 (unescaped)
  // ------------------------------------------------------

  int k = 1;
  final Int16List acAccel = acTable.acAccel;

  do {
    reader.refill();

    final int c = reader.peek(kHuffmanAccelBits);
    int ac = acAccel[c];

    // Fast AC.
    if (ac != 0) {
      s = ac & 15; // Size.
      k += (ac >> 4) & 15; // Skip.
      ac >>= 8;
      reader.drop(s);
      dst[deZigZag[k++]] = ac;
    } else {
      r = reader.readCode(acTable);
      if (r != BLResultCode.kSuccess) return r;
      ac = reader.codeValue;
      s = ac & 15;
      ac >>= 4;

      if (s == 0) {
        // End block.
        if (ac != 0xF) break;
        k += 16;
      } else {
        k += ac;

        reader.refillIf32Bit();
        r = reader.requireBits(s);
        if (r != BLResultCode.kSuccess) return r;

        ac = reader.readSigned(s);
        dst[deZigZag[k++]] = ac;
      }
    }
  } while (k < 64);

  return BLResultCode.kSuccess;
}

/// Decode a progressive 8x8 block (AC or DC coefficients, but never both);
/// [dst] at [d] is the block.
BLResult _decoderReadProgressiveBlock(BLJpegDecoderImpl decoderImpl,
    DecoderBitStream reader, DecoderComponent comp, Int16List dst, int d) {
  final DecoderSOS sos = decoderImpl.sos;
  final Uint8List deZigZag = _decoderDeZigZagTable;
  BLResult res;

  reader.refill();

  int k = sos.ssStart;
  final int kEnd = sos.ssEnd + 1;
  final int shift = sos.saLowBit;

  // Decode DC - Maximum Bytes Consumed: 4 (unescaped)
  // -------------------------------------------------

  if (k == 0) {
    final DecoderHuffmanTable dcTable = decoderImpl.dcTable[comp.dcId];
    int s;

    if (sos.saHighBit == 0) {
      // Initial scan for DC coefficient.
      int dcPred = comp.dcPred;
      res = reader.readCode(dcTable);
      if (res != BLResultCode.kSuccess) return res;
      s = reader.codeValue;

      if (s != 0) {
        reader.refillIf32Bit();
        res = reader.requireBits(s);
        if (res != BLResultCode.kSuccess) return res;

        final int dcVal = reader.readSigned(s);
        dcPred = (dcPred + dcVal).toSigned(32);
        comp.dcPred = dcPred;
      }

      dst[d] = dcPred << shift;
    } else {
      // Refinement scan for DC coefficient.
      res = reader.requireBits(1);
      if (res != BLResultCode.kSuccess) return res;

      s = reader.readBit();
      dst[d] = dst[d] + (s << shift);
    }

    k++;
  }

  // Decode AC - Maximum Bytes Consumed: max(4 * 63, 8) (unescaped)
  // --------------------------------------------------------------

  if (k < kEnd) {
    final DecoderHuffmanACTable acTable = decoderImpl.acTable[comp.acId];
    final Int16List acAccel = acTable.acAccel;

    if (sos.saHighBit == 0) {
      // Initial scan for AC coefficients.
      if (reader.eobRun != 0) {
        reader.eobRun--;
        return BLResultCode.kSuccess;
      }

      do {
        // Fast AC.
        reader.refill();
        int r = acAccel[reader.peek(kHuffmanAccelBits)];

        if (r != 0) {
          final int s = r & 15;
          k += (r >> 4) & 15;
          reader.drop(s);

          final int zig = deZigZag[k++];
          dst[d + zig] = (r >> 8) << shift;
        } else {
          res = reader.readCode(acTable);
          if (res != BLResultCode.kSuccess) return res;
          r = reader.codeValue;
          reader.refillIf32Bit();

          final int s = r & 15;
          r >>= 4;

          if (s == 0) {
            if (r < 15) {
              int eobRun = 0;
              if (r != 0) {
                res = reader.requireBits(r);
                if (res != BLResultCode.kSuccess) return res;
                eobRun = reader.readUnsigned(r);
              }
              reader.eobRun = (eobRun + (1 << r) - 1) & 0xFFFFFFFF;
              break;
            }
            k += 16;
          } else {
            k += r;
            r = reader.readSigned(s);

            final int zig = deZigZag[k++];
            dst[d + zig] = r << shift;
          }
        }
      } while (k < kEnd);
    } else {
      // Refinement scan for AC coefficients.
      final int bit = 1 << shift;
      if (reader.eobRun != 0) {
        do {
          final int pi = d + deZigZag[k++];
          final int pVal = dst[pi];

          if (pVal != 0) {
            res = reader.requireBits(1);
            if (res != BLResultCode.kSuccess) return res;
            final int b = reader.readBit();

            reader.refill();
            if (b != 0 && (pVal & bit) == 0) {
              dst[pi] = pVal + (pVal > 0 ? bit : -bit);
            }
          }
        } while (k < kEnd);
        reader.eobRun--;
      } else {
        do {
          int r, s;

          reader.refill();
          res = reader.readCode(acTable);
          if (res != BLResultCode.kSuccess) return res;
          r = reader.codeValue;

          reader.refillIf32Bit();
          s = r & 15;
          r >>= 4;

          if (s == 0) {
            if (r < 15) {
              int eobRun = 0;
              if (r != 0) {
                res = reader.requireBits(r);
                if (res != BLResultCode.kSuccess) return res;
                eobRun = reader.readUnsigned(r);
              }
              reader.eobRun = (eobRun + (1 << r) - 1) & 0xFFFFFFFF;
              r = 64; // Force end of block.
            }
            // r=15 s=0 already does the right thing (write 16 0s).
          } else {
            if (s != 1) {
              return blMakeError(BLResultCode.kErrorDecompressionFailed);
            }

            res = reader.requireBits(1);
            if (res != BLResultCode.kSuccess) return res;
            final int sign = reader.readBit();
            s = sign != 0 ? bit : -bit;
          }

          // Advance by `r`.
          while (k < kEnd) {
            final int pi = d + deZigZag[k++];
            final int pVal = dst[pi];

            if (pVal != 0) {
              reader.refill();
              res = reader.requireBits(1);
              if (res != BLResultCode.kSuccess) return res;

              final int b = reader.readBit();
              if (b != 0 && (pVal & bit) == 0) {
                dst[pi] = pVal + (pVal > 0 ? bit : -bit);
              }
            } else {
              if (r == 0) {
                dst[pi] = s;
                break;
              }
              r--;
            }
          }
        } while (k < kEnd);
      }
    }
  }

  return BLResultCode.kSuccess;
}

/// `decoder_process_stream()`: the number of bytes consumed is stored in
/// `_consumedBytes`.
BLResult _decoderProcessStream(
    BLJpegDecoderImpl decoderImpl, Uint8List data, int p, int remain) {
  final DecoderSOS sos = decoderImpl.sos;

  final int start = p;
  final int end = p + remain;

  // Initialize
  // ----------

  // Just needed to determine the logic.
  final int sofMarker = decoderImpl.sofMarker;

  // Whether the stream is baseline or progressive. Progressive streams use
  // multiple SOS markers to progressively update the image being decoded.
  final bool isBaseline = sofMarker != kMarkerSOF2;

  // Initialize the entropy stream.
  final DecoderBitStream stream = decoderImpl._stream;
  stream.reset(data, p, end);
  stream.restartCounter = decoderImpl.restartInterval;

  int i;
  final int scCount = sos.scCount;

  int mcuX = 0;
  int mcuY = 0;

  // TODO: [JPEG] This is not right, we must calculate MCU W/H every time.
  int mcuW = decoderImpl.mcu.countW;
  int mcuH = decoderImpl.mcu.countH;

  // A single component's decoding doesn't use interleaved MCUs.
  if (scCount == 1) {
    final DecoderComponent comp = sos.scComp[0]!;
    mcuW = (comp.pxW + kDctSize - 1) ~/ kDctSize;
    mcuH = (comp.pxH + kDctSize - 1) ~/ kDctSize;
  }

  // Initialize decoder runs (each run specifies one component per scan).
  final List<_DecoderRun> runs = decoderImpl._runs;
  for (i = 0; i < scCount; i++) {
    final _DecoderRun run = runs[i];
    final DecoderComponent comp = sos.scComp[i]!;

    final int sfW = scCount > 1 ? comp.sfW : 1;
    final int sfH = scCount > 1 ? comp.sfH : 1;

    int count = 0;
    int offset = 0;

    if (isBaseline) {
      // The unit-size is 1 byte, because the block of coefficients is
      // immediately IDCTed to pixel values after it is decoded.
      final int stride = comp.osW;

      for (int y = 0; y < sfH; y++) {
        for (int x = 0; x < sfW; x++) {
          run.offset[count++] = offset + x * kDctSize;
        }
        offset += stride * kDctSize;
      }

      run.comp = comp;
      run.data = 0;
      run.qTable = decoderImpl.qTable[comp.quantId];

      run.count = count;
      run.stride = stride;
      run.advance0 = sfW * kDctSize;
      run.advance1 = run.advance0 + (sfH * kDctSize - 1) * stride;
    } else {
      // Progressive decoding keeps the coefficients (offsets are in
      // `int16_t` elements here, they are in bytes upstream).
      const int blockSize = kDctSize2;
      final int blockStride = comp.blW * blockSize;

      for (int y = 0; y < sfH; y++) {
        for (int x = 0; x < sfW; x++) {
          run.offset[count++] = offset + x * blockSize;
        }
        offset += blockStride;
      }

      run.comp = comp;
      run.data = 0;
      run.qTable = null;

      run.count = count;
      run.stride = 0;

      run.advance0 = sfW * blockSize;
      run.advance1 = sfH * blockStride - (mcuW - 1) * run.advance0;
    }
  }

  BLResult r;

  // SOF0/1 - Baseline / Extended
  // ----------------------------

  if (sofMarker == kMarkerSOF0 || sofMarker == kMarkerSOF1) {
    final Int16List tmpBlock = decoderImpl._tmpBlock;

    for (;;) {
      // Increment it here so we can use `mcu_x == mcu_w` in the inner loop.
      mcuX++;

      // Decode all blocks required by a single MCU.
      for (i = 0; i < scCount; i++) {
        final _DecoderRun run = runs[i];
        final int blockData = run.data;
        final int blockCount = run.count;
        final DecoderComponent comp = run.comp!;
        final Uint8List compData = comp.data!;
        final Uint16List qTable = run.qTable!;

        for (int n = 0; n < blockCount; n++) {
          tmpBlock.fillRange(0, kDctSize2, 0);
          r = _decoderReadBaselineBlock(decoderImpl, stream, comp, tmpBlock);
          if (r != BLResultCode.kSuccess) return r;
          ops.idct8(compData, blockData + run.offset[n], run.stride, tmpBlock,
              0, qTable);
        }

        run.data = blockData + (mcuX == mcuW ? run.advance1 : run.advance0);
      }

      // Advance.
      if (mcuX == mcuW) {
        if (++mcuY == mcuH) {
          break;
        }
        mcuX = 0;
      }

      // Restart.
      r = _decoderHandleRestart(decoderImpl, stream, end);
      if (r != BLResultCode.kSuccess) return r;
    }
  }

  // SOF2 - Progressive
  // ------------------

  else if (sofMarker == kMarkerSOF2) {
    for (;;) {
      // Increment it here so we can use `mcu_x == mcu_w` in the inner loop.
      mcuX++;

      // Decode all blocks required by a single MCU.
      for (i = 0; i < scCount; i++) {
        final _DecoderRun run = runs[i];

        final int blockData = run.data;
        final int blockCount = run.count;
        final DecoderComponent comp = run.comp!;
        final Int16List coeff = comp.coeff!;

        for (int n = 0; n < blockCount; n++) {
          r = _decoderReadProgressiveBlock(
              decoderImpl, stream, comp, coeff, blockData + run.offset[n]);
          if (r != BLResultCode.kSuccess) return r;
        }

        run.data = blockData + (mcuX == mcuW ? run.advance1 : run.advance0);
      }

      // Advance.
      if (mcuX == mcuW) {
        if (++mcuY == mcuH) {
          break;
        }
        mcuX = 0;
      }

      // Restart.
      r = _decoderHandleRestart(decoderImpl, stream, end);
      if (r != BLResultCode.kSuccess) return r;
    }
  }

  // End
  // ---

  else {
    // BL_NOT_REACHED().
    throw StateError('JPEG: unexpected SOF marker');
  }

  p = stream.ptr;

  // Skip zeros at the end of the entropy stream that was not consumed
  // `refill()`.
  while (p != end && data[p] == 0x00) {
    p++;
  }

  decoderImpl._consumedBytes = p - start;
  return BLResultCode.kSuccess;
}

// bl:::Jpeg::Decoder - Process MCUs
// =================================

BLResult _decoderProcessMcus(BLJpegDecoderImpl decoderImpl) {
  if (decoderImpl.sofMarker == kMarkerSOF2) {
    final int componentCount = decoderImpl.imageInfo.planeCount;

    // Dequantize & IDCT.
    for (int n = 0; n < componentCount; n++) {
      final DecoderComponent comp = decoderImpl.comp[n];

      final int w = (comp.pxW + 7) >> 3;
      final int h = (comp.pxH + 7) >> 3;
      final Uint16List qTable = decoderImpl.qTable[comp.quantId];
      final Uint8List compData = comp.data!;
      final Int16List coeff = comp.coeff!;

      for (int j = 0; j < h; j++) {
        for (int i = 0; i < w; i++) {
          final int data = 64 * (i + j * comp.blW);
          ops.idct8(compData, comp.osW * j * 8 + i * 8, comp.osW, coeff, data,
              qTable);
        }
      }
    }
  }

  return BLResultCode.kSuccess;
}

// bl::Jpeg::Decoder - ConvertToRGB
// ================================

BLResult _decoderConvertToRgb(BLJpegDecoderImpl decoderImpl, BLImageData dst) {
  final int w = decoderImpl.imageInfo.size.w;
  final int h = decoderImpl.imageInfo.size.h;

  assert(dst.size.w >= w);
  assert(dst.size.h >= h);

  final Uint8List dstPixels = dst.pixelData!;
  final Uint32List dst32 = dstPixels.buffer
      .asUint32List(dstPixels.offsetInBytes, dstPixels.lengthInBytes >> 2);
  int dstLine = dst.pixelOffset >> 2;
  final int dstStride = dst.stride >> 2;

  // Allocate a line buffer that's big enough for up-sampling off the edges
  // with up-sample factor of 4.
  final int componentCount = decoderImpl.imageInfo.planeCount;
  assert(componentCount > 0 && componentCount <= 4);

  final int lineStride = (w + 3 + 15) & ~15;
  final Uint8List lineBuffer = Uint8List(lineStride * componentCount);

  final List<_DecoderUpsample> upsample = List<_DecoderUpsample>.generate(
      componentCount, (_) => _DecoderUpsample());

  // `pPlane[k]` - (data, index) of the upsampled row of each component.
  final List<Uint8List> planeData =
      List<Uint8List>.filled(componentCount, lineBuffer);
  final Int32List planeIndex = Int32List(componentCount);

  for (int k = 0; k < componentCount; k++) {
    final DecoderComponent comp = decoderImpl.comp[k];
    final _DecoderUpsample r = upsample[k];

    r.hs = decoderImpl.mcu.sfW ~/ comp.sfW;
    r.vs = decoderImpl.mcu.sfH ~/ comp.sfH;
    r.ystep = r.vs >> 1;
    r.wLores = (w + r.hs - 1) ~/ r.hs;
    r.ypos = 0;
    r.line[0] = 0;
    r.line[1] = 0;

    if (r.hs == 1 && r.vs == 1) {
      r.upsample = ops.upsample1x1;
    } else if (r.hs == 1 && r.vs == 2) {
      r.upsample = ops.upsample1x2;
    } else if (r.hs == 2 && r.vs == 1) {
      r.upsample = ops.upsample2x1;
    } else if (r.hs == 2 && r.vs == 2) {
      r.upsample = ops.upsample2x2;
    } else {
      r.upsample = ops.upsampleGeneric;
    }
  }

  // Now go ahead and resample.
  for (int y = 0; y < h; y++, dstLine += dstStride) {
    for (int k = 0; k < componentCount; k++) {
      final DecoderComponent comp = decoderImpl.comp[k];
      final _DecoderUpsample r = upsample[k];
      final Uint8List compData = comp.data!;

      final int yBot = r.ystep >= (r.vs >> 1) ? 1 : 0;
      final int bufferIndex = k * lineStride;
      if (r.upsample(lineBuffer, bufferIndex, compData, r.line[yBot],
          r.line[1 - yBot], r.wLores, r.hs)) {
        planeData[k] = lineBuffer;
        planeIndex[k] = bufferIndex;
      } else {
        planeData[k] = compData;
        planeIndex[k] = r.line[yBot];
      }

      if (++r.ystep >= r.vs) {
        r.ystep = 0;
        r.line[0] = r.line[1];

        if (++r.ypos < comp.pxH) {
          r.line[1] += comp.osW;
        }
      }
    }

    final Uint8List pY = planeData[0];
    final int y0 = planeIndex[0];
    if (componentCount == 3) {
      ops.rgb32FromYCbCr8(dst32, dstLine, pY, y0, planeData[1], planeIndex[1],
          planeData[2], planeIndex[2], w);
    } else {
      for (int x = 0; x < w; x++) {
        dst32[dstLine + x] = 0xFF000000 + pY[y0 + x] * 0x010101;
      }
    }
  }

  return BLResultCode.kSuccess;
}

// bl::Jpeg::Decoder - Read Internal
// =================================

BLResult _decoderReadInfoImplInternal(
    BLJpegDecoderImpl decoderImpl, Uint8List data, int size) {
  // JPEG file signature is 2 bytes (0xFF, 0xD8) followed by markers, SOF
  // (start of file) marker contains 1 byte signature and at least 8 bytes of
  // data describing basic information of the image.
  if (size < 2 + 8 + 1) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  const int start = 0;
  final int end = size;
  int p = 0;

  // Check JPEG signature (SOI marker).
  if (data[0] != 0xFF || data[1] != kMarkerSOI) {
    return blMakeError(BLResultCode.kErrorInvalidSignature);
  }

  decoderImpl.imageInfo.format = 'JPEG';
  decoderImpl.imageInfo.compression = 'HUFFMAN';

  p += 2;
  decoderImpl.statusFlags |= DecoderStatusFlags.kDoneSOI;

  // Process markers until SOF.
  for (;;) {
    decoderImpl.bufferIndex = p - start;

    if (end - p < 2) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    if (data[p] != 0xFF) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    int m = data[p + 1];
    p += 2;

    // Some files have an extra padding (0xFF) after their blocks, ignore it.
    if (m == kMarkerInvalid) {
      while (p != end && (m = data[p]) == kMarkerInvalid) {
        p++;
      }

      if (p == end) {
        break;
      }

      p++;
    }

    final BLResult r = _decoderProcessMarker(decoderImpl, m, data, p, end - p);
    if (r != BLResultCode.kSuccess) return r;

    p += decoderImpl._consumedBytes;

    // Terminate after SOF has been processed, the rest is handled by
    // `decode()`.
    if (isMarkerSof(m)) {
      break;
    }
  }

  decoderImpl.bufferIndex = p - start;
  return BLResultCode.kSuccess;
}

BLResult _decoderReadFrameImplInternal(
    BLJpegDecoderImpl decoderImpl, BLImage imageOut, Uint8List data, int size) {
  const int start = 0;
  final int end = size;

  if (size < decoderImpl.bufferIndex) {
    return blMakeError(BLResultCode.kErrorDataTruncated);
  }

  int p = decoderImpl.bufferIndex;
  BLResult r;

  // Process markers.
  //
  // We are already after SOF, which was processed by
  // `decoder_read_info_impl_internal`.
  for (;;) {
    decoderImpl.bufferIndex = p - start;
    if (end - p < 2) {
      return blMakeError(BLResultCode.kErrorDataTruncated);
    }

    if (data[p] != 0xFF) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    int m = data[p + 1];
    p += 2;

    // Some files have an extra padding (0xFF) after their blocks, ignore it.
    if (m == kMarkerInvalid) {
      while (p != end && (m = data[p]) == kMarkerInvalid) {
        p++;
      }

      if (p == end) {
        break;
      }
      p++;
    }

    // Process the marker.
    r = _decoderProcessMarker(decoderImpl, m, data, p, end - p);
    if (r != BLResultCode.kSuccess) return r;
    p += decoderImpl._consumedBytes;

    // EOI - terminate.
    if (m == kMarkerEOI) {
      break;
    }

    // SOS - process the entropy coded data-stream that follows SOS.
    if (m == kMarkerSOS) {
      r = _decoderProcessStream(decoderImpl, data, p, end - p);
      if (r != BLResultCode.kSuccess) return r;
      p += decoderImpl._consumedBytes;
      decoderImpl.statusFlags |= DecoderStatusFlags.kDoneSOS;
    }
  }

  // Process MCUs.
  r = _decoderProcessMcus(decoderImpl);
  if (r != BLResultCode.kSuccess) return r;

  // Create the final image and convert YCbCr -> RGB.
  final int w = decoderImpl.imageInfo.size.w;
  final int h = decoderImpl.imageInfo.size.h;
  const int format = BLFormat.kXRGB32;
  final BLImageData imageData = BLImageData();

  r = imageOut.create(w, h, format);
  if (r != BLResultCode.kSuccess) return r;
  r = imageOut.makeMutable(imageData);
  if (r != BLResultCode.kSuccess) return r;
  r = _decoderConvertToRgb(decoderImpl, imageData);
  if (r != BLResultCode.kSuccess) return r;

  decoderImpl.bufferIndex = p - start;
  decoderImpl.frameIndex++;

  return BLResultCode.kSuccess;
}

// bl::Jpeg::Decoder - Interface
// =============================

BLResult _decoderRestartImpl(BLImageDecoderImpl impl) {
  final BLJpegDecoderImpl decoderImpl = impl as BLJpegDecoderImpl;

  decoderImpl.lastResult = BLResultCode.kSuccess;
  decoderImpl.frameIndex = 0;
  decoderImpl.bufferIndex = 0;

  decoderImpl.imageInfo.reset();
  decoderImpl.statusFlags = DecoderStatusFlags.kNoFlags;
  decoderImpl.restartInterval = 0;
  decoderImpl.sofMarker = 0;
  decoderImpl.colorspace = 0;
  decoderImpl.delayedHeight = 0;
  decoderImpl.jfifMajor = 0;
  decoderImpl.jfifMinor = 0;
  decoderImpl.dcTableMask = 0;
  decoderImpl.acTableMask = 0;
  decoderImpl.qTableMask = 0;
  decoderImpl.mcu.reset();
  decoderImpl.sos.reset();
  decoderImpl.thumb.reset();
  for (final DecoderComponent comp in decoderImpl.comp) {
    comp.reset();
  }

  return BLResultCode.kSuccess;
}

BLResult _decoderReadInfoImpl(
    BLImageDecoderImpl impl, BLImageInfo? infoOut, Uint8List data, int size) {
  final BLJpegDecoderImpl decoderImpl = impl as BLJpegDecoderImpl;
  BLResult result = decoderImpl.lastResult;

  if (decoderImpl.bufferIndex == 0 && result == BLResultCode.kSuccess) {
    result = _decoderReadInfoImplInternal(decoderImpl, data, size);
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
  final BLJpegDecoderImpl decoderImpl = impl as BLJpegDecoderImpl;
  final BLResult r = _decoderReadInfoImpl(decoderImpl, null, data, size);
  if (r != BLResultCode.kSuccess) return r;

  if (decoderImpl.frameIndex != 0) {
    return blMakeError(BLResultCode.kErrorNoMoreData);
  }

  final BLResult result =
      _decoderReadFrameImplInternal(decoderImpl, imageOut, data, size);
  if (result != BLResultCode.kSuccess) {
    decoderImpl.lastResult = result;
  }
  return result;
}

BLResult _decoderCreateImpl(BLImageDecoderCore self) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageDecoder);
  final BLJpegDecoderImpl decoderImpl =
      BLJpegDecoderImpl(_jpegDecoderVirt, _jpegCodecInstance);
  final BLResult r = blObjectAllocImpl(self, info.bits, decoderImpl);
  if (r != BLResultCode.kSuccess) return r;

  return _decoderRestartImpl(decoderImpl);
}

BLResult _decoderDestroyImpl(BLObjectImpl impl) {
  final BLJpegDecoderImpl decoderImpl = impl as BLJpegDecoderImpl;

  // `allocator.reset()`.
  for (final DecoderComponent comp in decoderImpl.comp) {
    comp.data = null;
    comp.coeff = null;
  }
  decoderImpl.dtor();
  return blObjectFreeImpl(decoderImpl);
}

// bl::Jpeg::Codec - Interface
// ===========================

BLResult _codecDestroyImpl(BLObjectImpl impl) {
  // Built-in codecs are never destroyed.
  return BLResultCode.kSuccess;
}

int _codecInspectDataImpl(BLImageCodecImpl impl, Uint8List data, int size) {
  // JPEG minimum size and signature (SOI).
  if (size < 2 || data[0] != 0xFF || data[1] != kMarkerSOI) return 0;

  // JPEG signature has to be followed by a marker that starts with 0xFF.
  if (size > 2 && data[2] != 0xFF) return 0;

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
  // TODO: [JPEG] Encoder (not provided upstream).
  return blMakeError(BLResultCode.kErrorImageEncoderNotProvided);
}

// bl::Jpeg::Codec - Runtime Registration
// ======================================

/// `jpeg_codec_on_init()`.
void jpegCodecOnInit(BLRuntimeContext rt, BLArray<BLImageCodec> codecs) {
  // Initialize JPEG codec.
  _jpegCodec.features = BLImageCodecFeatures.kRead |
      BLImageCodecFeatures.kWrite |
      BLImageCodecFeatures.kLossy;
  _jpegCodec.name.assign('JPEG');
  _jpegCodec.vendor.assign('Blend2D');
  _jpegCodec.mimeType.assign('image/jpeg');
  _jpegCodec.extensions.assign('jpg|jpeg|jif|jfi|jfif');

  _jpegCodecInstance.d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageCodec), _jpegCodec);

  codecs.append(BLImageCodec.view(_jpegCodecInstance.d));
}
