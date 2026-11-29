// Port of blend2d/opentype/otcore_p.h and otcore.cpp (SFNT/TTCF headers
// and the 'head', 'maxp', 'OS/2' and 'post' tables). Tracing (BLDummyTrace
// in release builds) is not ported.

import '../core/fontdefs.dart';
import '../core/api.dart';
import '../core/fontface.dart';
import '../core/result.dart';
import 'otface.dart';

/// `SFNTHeader`.
abstract final class SFNTHeader {
  static const int kBaseSize = 12;
  static const int kVersionTagOpenType = 0x4F54544F; // 'OTTO'
  static const int kVersionTagTrueTypeA = 0x00010000;
  static const int kVersionTagTrueTypeB = 0x74727565; // 'true'
  static const int kVersionTagType1 = 0x74797031; // 'typ1'

  /// Size of `TableRecord`.
  static const int kTableRecordSize = 16;
}

/// `TTCFHeader`.
abstract final class TTCFHeader {
  static const int kBaseSize = 12;
  static const int kMaxFonts = 65536;
}

/// `HeadTable` (field offsets).
abstract final class HeadTable {
  static const int kBaseSize = 54;

  static const int kFlagBaselineYEquals0 = 0x0001;
  static const int kFlagLSBPointXEquals0 = 0x0002;
  static const int kFlagInstDependOnPtSize = 0x0004;
  static const int kFlagForcePPEMToInteger = 0x0008;
  static const int kFlagInstMayAlterAW = 0x0010;
  static const int kFlagLossLessData = 0x0800;
  static const int kFlagConvertedFont = 0x1000;
  static const int kFlagClearTypeOptimized = 0x2000;
  static const int kFlagLastResortFont = 0x4000;

  static const int kIndexToLocUInt16 = 0;
  static const int kIndexToLocUInt32 = 1;

  static const int version = 0;
  static const int revision = 4;
  static const int checkSumAdjustment = 8;
  static const int magicNumber = 12;
  static const int flags = 16;
  static const int unitsPerEm = 18;
  static const int created = 20;
  static const int modified = 28;
  static const int xMin = 36;
  static const int yMin = 38;
  static const int xMax = 40;
  static const int yMax = 42;
  static const int macStyle = 44;
  static const int lowestRecPPEM = 46;
  static const int fontDirectionHint = 48;
  static const int indexToLocFormat = 50;
  static const int glyphDataFormat = 52;
}

/// `MaxPTable` (field offsets).
abstract final class MaxPTable {
  static const int kBaseSize = 6;
  static const int version = 0;
  static const int glyphCount = 4;
}

/// `OS2Table` (field offsets).
abstract final class OS2Table {
  static const int kBaseSize = 68;

  static const int kSelectionItalic = 0x0001;
  static const int kSelectionUnderscore = 0x0002;
  static const int kSelectionNegative = 0x0004;
  static const int kSelectionOutlined = 0x0008;
  static const int kSelectionStrikeout = 0x0010;
  static const int kSelectionBold = 0x0020;
  static const int kSelectionRegular = 0x0040;
  static const int kSelectionUseTypoMetrics = 0x0080;
  static const int kSelectionWWS = 0x0100;
  static const int kSelectionOblique = 0x0200;

  static const int kV0ABaseSize = 68;
  static const int kV0BBaseSize = 78;
  static const int kV1BaseSize = 86;
  static const int kV2BaseSize = 96;
  static const int kV5BaseSize = 100;

  static const int version = 0;
  static const int xAverageWidth = 2;
  static const int weightClass = 4;
  static const int widthClass = 6;
  static const int embeddingFlags = 8;
  static const int yStrikeoutSize = 26;
  static const int yStrikeoutPosition = 28;
  static const int familyClass = 30;
  static const int panose = 32;
  static const int unicodeCoverage = 42;
  static const int vendorId = 58;
  static const int selectionFlags = 62;
  static const int firstChar = 64;
  static const int lastChar = 66;
  static const int typoAscender = 68;
  static const int typoDescender = 70;
  static const int typoLineGap = 72;
  static const int winAscent = 74;
  static const int winDescent = 76;
  static const int codePageRange = 78;
  static const int xHeight = 86;
  static const int capHeight = 88;
  static const int defaultChar = 90;
  static const int breakChar = 92;
  static const int maxContext = 94;
}

/// `PostTable` (field offsets).
abstract final class PostTable {
  static const int kBaseSize = 32;
  static const int version = 0;
  static const int italicAngle = 4;
  static const int underlinePosition = 8;
  static const int underlineThickness = 10;
}

int _clamp(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

BLResult _initHead(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  final head = tables.head;

  if (!head.fits(HeadTable.kBaseSize)) {
    return blMakeError(head.size != 0
        ? BLResultCode.kErrorInvalidData
        : BLResultCode.kErrorFontMissingImportantTable);
  }

  const int kMinUnitsPerEm = 16;
  const int kMaxUnitsPerEm = 16384;

  final int revision = head.readU32(HeadTable.revision);
  final int headFlags = head.readU16(HeadTable.flags);
  final int unitsPerEm = head.readU16(HeadTable.unitsPerEm);
  final int lowestPpem = head.readU16(HeadTable.lowestRecPPEM);

  int bx0 = head.readI16(HeadTable.xMin);
  int by0 = -head.readI16(HeadTable.yMax);
  int bx1 = head.readI16(HeadTable.xMax);
  int by1 = -head.readI16(HeadTable.yMin);

  if (bx0 > bx1 || by0 > by1) {
    bx0 = 0;
    by0 = 0;
    bx1 = 0;
    by1 = 0;
  }

  if ((headFlags & HeadTable.kFlagLastResortFont) != 0) {
    otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kLastResortFont;
  }

  if ((headFlags & HeadTable.kFlagBaselineYEquals0) != 0) {
    otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kBaselineYEquals0;
  }

  if ((headFlags & HeadTable.kFlagLSBPointXEquals0) != 0) {
    otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kLsbPointXEquals0;
  }

  if (unitsPerEm < kMinUnitsPerEm || unitsPerEm > kMaxUnitsPerEm) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  final int glyphDataFormat = head.readU16(HeadTable.glyphDataFormat);
  final int indexToLocFormat = head.readU16(HeadTable.indexToLocFormat);

  if (glyphDataFormat != 0) return blMakeError(BLResultCode.kErrorInvalidData);

  if (indexToLocFormat > 1) return blMakeError(BLResultCode.kErrorInvalidData);

  otFaceImpl.faceInfo.revision = revision;
  otFaceImpl.designMetrics.unitsPerEm = unitsPerEm;
  otFaceImpl.designMetrics.lowestPpem = lowestPpem;
  otFaceImpl.designMetrics.glyphBoundingBox.reset(bx0, by0, bx1, by1);
  otFaceImpl.otFlags |= indexToLocFormat == 0
      ? OTFaceFlags.kLocaOffset16
      : OTFaceFlags.kLocaOffset32;

  return BLResultCode.kSuccess;
}

BLResult _initMaxP(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  final maxp = tables.maxp;

  if (!maxp.fits(MaxPTable.kBaseSize)) {
    return blMakeError(maxp.size != 0
        ? BLResultCode.kErrorInvalidData
        : BLResultCode.kErrorFontMissingImportantTable);
  }

  // We don't know yet if the font is TrueType or OpenType, so only use v0.5
  // header.
  final int glyphCount = maxp.readU16(MaxPTable.glyphCount);

  if (glyphCount == 0) return blMakeError(BLResultCode.kErrorInvalidData);

  otFaceImpl.faceInfo.glyphCount = glyphCount & 0xFFFF;
  return BLResultCode.kSuccess;
}

BLResult _initOS2(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  final os2 = tables.os2;

  if (!os2.fits(OS2Table.kBaseSize)) return BLResultCode.kSuccess;

  // Read weight and stretch (width in OS/2 table).
  int weight = os2.readU16(OS2Table.weightClass);
  int stretch = os2.readU16(OS2Table.widthClass);

  // Fix design weight from 1..9 to 100..900 (reported by ~8% of fonts).
  if (weight >= 1 && weight <= 9) weight *= 100;

  // Use defaults if not provided.
  if (weight == 0) weight = BLFontWeight.kNormal;
  if (stretch == 0) stretch = BLFontStretch.kNormal;

  otFaceImpl.weight = _clamp(weight, 1, 999);
  otFaceImpl.stretch = _clamp(stretch, 1, 9);

  // Read PANOSE classification.
  for (int i = 0; i < 10; i++) {
    otFaceImpl.panoseInfo.data[i] = os2.readU8(OS2Table.panose + i);
  }
  if (!otFaceImpl.panoseInfo.isEmpty) {
    otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kPanoseInfo;
  }

  // Read unicode coverage.
  for (int i = 0; i < 4; i++) {
    otFaceImpl.coverageInfo.data[i] =
        os2.readU32(OS2Table.unicodeCoverage + i * 4);
  }
  if (!otFaceImpl.coverageInfo.isEmpty) {
    otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kCoverageInfo;
  }

  // Read strikethrough info.
  final int strikeoutThickness = os2.readI16(OS2Table.yStrikeoutSize);
  final int strikeoutPosition =
      -(os2.readI16(OS2Table.yStrikeoutPosition) + strikeoutThickness);
  otFaceImpl.designMetrics.strikethroughPosition = strikeoutPosition;
  otFaceImpl.designMetrics.strikethroughThickness = strikeoutThickness;

  // Read additional fields provided by newer versions.
  final int version = os2.readU16(OS2Table.version);
  if (os2.fits(OS2Table.kV0BBaseSize)) {
    final int selectionFlags = os2.readU16(OS2Table.selectionFlags);

    if ((selectionFlags & OS2Table.kSelectionItalic) != 0) {
      otFaceImpl.style = BLFontStyle.kItalic;
    } else if ((selectionFlags & OS2Table.kSelectionOblique) != 0) {
      otFaceImpl.style = BLFontStyle.kOblique;
    }

    if ((selectionFlags & OS2Table.kSelectionUseTypoMetrics) != 0) {
      otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kTypographicMetrics;
    }

    final int ascent = os2.readI16(OS2Table.typoAscender);
    int descent = os2.readI16(OS2Table.typoDescender);
    final int lineGap = os2.readI16(OS2Table.typoLineGap);

    descent = descent.abs();
    otFaceImpl.designMetrics.ascent = ascent;
    otFaceImpl.designMetrics.descent = descent;
    otFaceImpl.designMetrics.lineGap = lineGap;

    if (os2.fits(OS2Table.kV2BaseSize) && version >= 2) {
      otFaceImpl.designMetrics.xHeight = os2.readI16(OS2Table.xHeight);
      otFaceImpl.designMetrics.capHeight = os2.readI16(OS2Table.capHeight);
    }
  }

  return BLResultCode.kSuccess;
}

BLResult _initPost(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  final post = tables.post;

  if (!post.fits(PostTable.kBaseSize)) return BLResultCode.kSuccess;

  final int underlineThickness = post.readI16(PostTable.underlineThickness);
  final int underlinePosition =
      -(post.readI16(PostTable.underlinePosition) + underlineThickness);

  otFaceImpl.designMetrics.underlinePosition = underlinePosition;
  otFaceImpl.designMetrics.underlineThickness = underlineThickness;
  return BLResultCode.kSuccess;
}

/// `CoreImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  BLResult r = _initHead(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;
  r = _initMaxP(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;
  r = _initOS2(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;
  r = _initPost(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;
  return BLResultCode.kSuccess;
}
