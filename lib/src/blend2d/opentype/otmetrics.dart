// Port of blend2d/opentype/otmetrics_p.h and otmetrics.cpp ('hhea',
// 'hmtx', 'vhea' and 'vmtx' tables).

import 'dart:typed_data';
import '../core/api.dart';

import '../core/fontdefs.dart';
import '../core/fontface.dart';
import '../core/result.dart';
import 'otdefs.dart';
import 'otface.dart';

/// `XHeaTable` (field offsets).
abstract final class XHeaTable {
  static const int kBaseSize = 36;

  static const int version = 0;
  static const int ascender = 4;
  static const int descender = 6;
  static const int lineGap = 8;
  static const int maxAdvance = 10;
  static const int minLeadingBearing = 12;
  static const int minTrailingBearing = 14;
  static const int maxExtent = 16;
  static const int caretSlopeRise = 18;
  static const int caretSlopeRun = 20;
  static const int caretOffset = 22;
  static const int longMetricFormat = 32;
  static const int longMetricCount = 34;
}

/// `XMtxTable`.
abstract final class XMtxTable {
  static const int kBaseSize = 4;

  /// Size of `LongMetric` (`UInt16 advance` + `Int16 lsb`).
  static const int kLongMetricSize = 4;
}

/// `MetricsData`.
final class MetricsData {
  /// Metrics tables - 'hmtx' and 'vmtx' (if present).
  final List<RawTable> xmtxTable = <RawTable>[RawTable(), RawTable()];

  /// Count of LongMetric entries.
  final Uint16List longMetricCount = Uint16List(2);

  /// Count of LSB entries.
  final Uint16List lsbArraySize = Uint16List(2);
}

BLResult _getGlyphAdvances(BLFontFacePrivateImpl faceImpl, Uint32List glyphData,
    int glyphIndex, int glyphAdvance, Int32List placementData, int count) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  final RawTable mtxTable =
      otFaceImpl.metrics.xmtxTable[BLOrientation.kHorizontal];
  final Uint8List data = mtxTable.data;
  final int base = mtxTable.offset;

  // Sanity check.
  final int longMetricCount =
      otFaceImpl.metrics.longMetricCount[BLOrientation.kHorizontal];
  final int longMetricMax = longMetricCount - 1;

  if (longMetricCount == 0) return blMakeError(BLResultCode.kErrorInvalidData);

  int g = glyphIndex;
  for (int i = 0; i < count; i++) {
    final int glyphId = glyphData[g];
    g += glyphAdvance;

    final int metricIndex = glyphId < longMetricMax ? glyphId : longMetricMax;
    final int p = base + metricIndex * XMtxTable.kLongMetricSize;
    final int advance = (data[p] << 8) | data[p + 1];

    final int o = i * 4;
    placementData[o + 0] = 0;
    placementData[o + 1] = 0;
    placementData[o + 2] = advance;
    placementData[o + 3] = 0;
  }

  return BLResultCode.kSuccess;
}

/// `MetricsImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  final BLFontDesignMetrics dm = otFaceImpl.designMetrics;

  final RawTable hhea = tables.hhea;
  final RawTable hmtx = tables.hmtx;
  final RawTable vhea = tables.vhea;
  final RawTable vmtx = tables.vmtx;

  if (hhea.isNotEmpty) {
    if (!hhea.fits(XHeaTable.kBaseSize)) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    if ((otFaceImpl.faceInfo.faceFlags & BLFontFaceFlags.kTypographicMetrics) ==
        0) {
      final int ascent = hhea.readI16(XHeaTable.ascender);
      final int descent = hhea.readI16(XHeaTable.descender);
      final int lineGap = hhea.readI16(XHeaTable.lineGap);

      dm.ascent = ascent;
      dm.descent = descent.abs();
      dm.lineGap = lineGap;
    }

    dm.hMinLsb = hhea.readI16(XHeaTable.minLeadingBearing);
    dm.hMinTsb = hhea.readI16(XHeaTable.minTrailingBearing);
    dm.hMaxAdvance = hhea.readU16(XHeaTable.maxAdvance);

    if (hmtx.isNotEmpty) {
      final int glyphCount = otFaceImpl.faceInfo.glyphCount;
      final int hc = hhea.readU16(XHeaTable.longMetricCount);
      final int longMetricCount = hc < glyphCount ? hc : glyphCount;
      final int longMetricDataSize =
          longMetricCount * XMtxTable.kLongMetricSize;

      if (!hmtx.fits(longMetricDataSize)) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      final int lsbCount =
          _lsbCount(hmtx.size, longMetricDataSize, longMetricCount, glyphCount);

      otFaceImpl.metrics.xmtxTable[BLOrientation.kHorizontal].assign(hmtx);
      otFaceImpl.metrics.longMetricCount[BLOrientation.kHorizontal] =
          longMetricCount;
      otFaceImpl.metrics.lsbArraySize[BLOrientation.kHorizontal] = lsbCount;
    }

    otFaceImpl.funcs.getGlyphAdvances = _getGlyphAdvances;
  }

  if (vhea.isNotEmpty) {
    if (!vhea.fits(XHeaTable.kBaseSize)) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    dm.vAscent = vhea.readI16(XHeaTable.ascender);
    dm.vDescent = vhea.readI16(XHeaTable.descender);
    dm.vMinLsb = vhea.readI16(XHeaTable.minLeadingBearing);
    dm.vMinTsb = vhea.readI16(XHeaTable.minTrailingBearing);
    dm.vMaxAdvance = vhea.readU16(XHeaTable.maxAdvance);

    if (vmtx.isNotEmpty) {
      final int glyphCount = otFaceImpl.faceInfo.glyphCount;
      final int vc = vhea.readU16(XHeaTable.longMetricCount);
      final int longMetricCount = vc < glyphCount ? vc : glyphCount;
      final int longMetricDataSize =
          longMetricCount * XMtxTable.kLongMetricSize;

      if (!vmtx.fits(longMetricDataSize)) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      final int lsbCount =
          _lsbCount(vmtx.size, longMetricDataSize, longMetricCount, glyphCount);

      otFaceImpl.metrics.xmtxTable[BLOrientation.kVertical].assign(vmtx);
      otFaceImpl.metrics.longMetricCount[BLOrientation.kVertical] =
          longMetricCount;
      otFaceImpl.metrics.lsbArraySize[BLOrientation.kVertical] = lsbCount;
    }
  }

  return BLResultCode.kSuccess;
}

/// `bl_min<size_t>((size - long_metric_data_size) / 2u, long_metric_count -
/// glyph_count)` - the second operand wraps around in `size_t` (64-bit size
/// model) when `long_metric_count < glyph_count`; the result is stored to a
/// `uint16_t`.
int _lsbCount(int tableSize, int longMetricDataSize, int longMetricCount,
    int glyphCount) {
  final int a = (tableSize - longMetricDataSize) ~/ 2;
  final int b = longMetricCount - glyphCount;
  // `b` is either 0 or "negative" (huge as size_t).
  final int r = (b < 0 || a < b) ? a : b;
  return r & 0xFFFF;
}
