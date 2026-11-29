// Port of blend2d/opentype/otcmap_p.h and otcmap.cpp ('cmap' table:
// validation, character to glyph mapping of formats 0, 4, 6, 10, 12 and 13,
// character coverage). Tracing is not ported.

import 'dart:typed_data';

import '../core/bitset.dart';
import '../core/fontdefs.dart';
import '../core/fontface.dart';
import '../core/api.dart';
import '../core/result.dart';
import '../unicode/unicode.dart';
import 'otdefs.dart';
import 'otface.dart';
import 'otplatform.dart';

/// `CMapTable` (sizes and field offsets).
abstract final class CMapTable {
  /// Header and one encoding record (just to read the header).
  static const int kBaseSize = 4 + 8;

  /// `sizeof(CMapTable)` (version + encodings.count).
  static const int kHeaderSize = 4;

  /// `sizeof(CMapTable::Encoding)`.
  static const int kEncodingSize = 8;

  /// `sizeof(CMapTable::Group)`.
  static const int kGroupSize = 12;

  static const int kFormat0BaseSize = 262;
  static const int kFormat2BaseSize = 518;
  static const int kFormat4BaseSize = 24;
  static const int kFormat6BaseSize = 12;
  static const int kFormat8BaseSize = 16 + 8192;
  static const int kFormat10BaseSize = 20;
  static const int kFormat12_13BaseSize = 16;
  static const int kFormat14BaseSize = 10;

  /// `sizeof(Format4)` / `sizeof(Format6)` / `sizeof(Format10)` /
  /// `sizeof(Format12_13)` (packed structs without trailing arrays).
  static const int kFormat4Size = 14;
  static const int kFormat6Size = 10;
  static const int kFormat10Size = 20;
  static const int kFormat12_13Size = 16;
}

/// `CMapEncoding`.
final class CMapEncoding {
  /// Offset to get the sub-table of this encoding.
  int offset = 0;

  /// Count of entries in that sub-table (possibly corrected).
  int entryCount = 0;

  void reset() {
    offset = 0;
    entryCount = 0;
  }

  void assign(CMapEncoding other) {
    offset = other.offset;
    entryCount = other.entryCount;
  }
}

/// `CMapData`.
final class CMapData {
  /// CMap table.
  final RawTable cmapTable = RawTable();

  /// CMap encoding [selected].
  final CMapEncoding encoding = CMapEncoding();

  void reset() {
    cmapTable.reset();
    encoding.reset();
  }
}

// bl::OpenType::CMapImpl - None
// =============================

BLResult _mapTextToGlyphsNone(BLFontFacePrivateImpl faceImpl,
    Uint32List content, int count, BLGlyphMappingState state) {
  state.reset();
  return blMakeError(BLResultCode.kErrorFontNoCharacterMapping);
}

// bl::OpenType::CMapImpl - Format 0
// =================================

BLResult _mapTextToGlyphsFormat0(BLFontFacePrivateImpl faceImpl,
    Uint32List content, int count, BLGlyphMappingState state) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  final Uint8List data = otFaceImpl.cmap.cmapTable.data;
  final int glyphIdArray =
      otFaceImpl.cmap.cmapTable.offset + otFaceImpl.cmap.encoding.offset + 6;

  int undefinedCount = 0;
  state.undefinedFirst = blSizeMax;

  int ptr = 0;
  while (ptr != count) {
    final int uc = content[ptr];
    final int glyphId = uc < 256 ? data[glyphIdArray + uc] : 0;

    content[ptr] = glyphId;
    if (glyphId == 0) {
      if (undefinedCount == 0) state.undefinedFirst = ptr;
      undefinedCount++;
    }
    ptr++;
  }

  state.glyphCount = ptr;
  state.undefinedCount = undefinedCount;
  return BLResultCode.kSuccess;
}

// bl::OpenType::CMapImpl - Format 4
// =================================

/// `findSegmentFormat4()` - returns the byte position of the matched
/// `last_char_array` entry or -1; [out] receives `uc_first` and `uc_last`.
@pragma('vm:prefer-inline')
int _findSegmentFormat4(Uint8List data, int uc, int lastCharArray, int numSeg,
    int numSearchableSeg, Uint32List out) {
  for (int i = numSearchableSeg; i != 0; i >>= 1) {
    final int endCountPtr = lastCharArray + (i & ~1);
    final int ucLast = rdU16(data, endCountPtr);
    out[1] = ucLast;

    if (ucLast < uc) {
      lastCharArray = endCountPtr + 2;
      i--;
      continue;
    }

    final int ucFirst = rdU16(data, endCountPtr + 2 + numSeg * 2);
    out[0] = ucFirst;
    if (ucFirst <= uc) return endCountPtr;
  }
  return -1;
}

BLResult _mapTextToGlyphsFormat4(BLFontFacePrivateImpl faceImpl,
    Uint32List content, int count, BLGlyphMappingState state) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  final RawTable cmapTable = otFaceImpl.cmap.cmapTable;
  final Uint8List data = cmapTable.data;
  final int subTable = cmapTable.offset + otFaceImpl.cmap.encoding.offset;

  int ptr = 0;
  final int end = count;
  int undefinedCount = 0;
  state.undefinedFirst = blSizeMax;

  final int numSeg = rdU16(data, subTable + 6) >> 1;
  final int lastCharArray = subTable + CMapTable.kFormat4Size;
  final int dataEnd =
      subTable + (cmapTable.size - otFaceImpl.cmap.encoding.offset - 1);
  final int numSearchableSeg = otFaceImpl.cmap.encoding.entryCount;

  final int idDeltaArrayOffset = 2 + numSeg * 4;
  final int idOffsetArrayOffset = 2 + numSeg * 6;

  final Uint32List fl = Uint32List(2);

  while (ptr != end) {
    int uc = content[ptr];

    // NewMatch:
    bool newMatch = true;
    while (newMatch) {
      newMatch = false;
      final int match = _findSegmentFormat4(
          data, uc, lastCharArray, numSeg, numSearchableSeg, fl);
      bool undefined = false;

      if (match >= 0) {
        final int ucFirst = fl[0];
        final int ucLast = fl[1];
        final int offset = rdU16(data, match + idOffsetArrayOffset);

        for (;;) {
          if (offset != 0) {
            final int rawRemain = dataEnd - match;
            final int rawOffset =
                idOffsetArrayOffset + (uc - ucFirst) * 2 + offset;

            if (rawOffset >= rawRemain) {
              undefined = true;
              break;
            }

            uc = rdU16(data, match + rawOffset);
          }

          uc += rdU16(data, match + idDeltaArrayOffset);
          uc &= 0xFFFF;

          if (uc == 0) {
            undefined = true;
            break;
          }

          content[ptr] = uc;
          if (++ptr == end) {
            state.glyphCount = ptr;
            state.undefinedCount = undefinedCount;
            return BLResultCode.kSuccess;
          }

          uc = content[ptr];
          if (uc < ucFirst || uc > ucLast) {
            newMatch = true;
            break;
          }
        }
      } else {
        undefined = true;
      }

      if (undefined) {
        // UndefinedGlyph:
        if (undefinedCount == 0) state.undefinedFirst = ptr;
        content[ptr++] = 0;
        undefinedCount++;
      }
    }
  }

  state.glyphCount = ptr;
  state.undefinedCount = undefinedCount;
  return BLResultCode.kSuccess;
}

// bl::OpenType::CMapImpl - Format 6 & 10
// ======================================

BLResult _mapTextToGlyphsFormat6(BLFontFacePrivateImpl faceImpl,
    Uint32List content, int count, BLGlyphMappingState state) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  final Uint8List data = otFaceImpl.cmap.cmapTable.data;
  final int subTable =
      otFaceImpl.cmap.cmapTable.offset + otFaceImpl.cmap.encoding.offset;

  int undefinedCount = 0;
  state.undefinedFirst = blSizeMax;

  final int ucFirst = rdU16(data, subTable + 6);
  final int ucCount = rdU16(data, subTable + 8);
  final int glyphIdArray = subTable + CMapTable.kFormat6Size;

  int ptr = 0;
  while (ptr != count) {
    final int uc = (content[ptr] - ucFirst) & 0xFFFFFFFF;
    final int glyphId = uc < ucCount ? rdU16(data, glyphIdArray + uc * 2) : 0;

    content[ptr++] = glyphId;
    if (glyphId == 0) {
      if (undefinedCount == 0) state.undefinedFirst = ptr - 1;
      undefinedCount++;
    }
  }

  state.glyphCount = ptr;
  state.undefinedCount = undefinedCount;
  return BLResultCode.kSuccess;
}

BLResult _mapTextToGlyphsFormat10(BLFontFacePrivateImpl faceImpl,
    Uint32List content, int count, BLGlyphMappingState state) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  final Uint8List data = otFaceImpl.cmap.cmapTable.data;
  final int subTable =
      otFaceImpl.cmap.cmapTable.offset + otFaceImpl.cmap.encoding.offset;

  int undefinedCount = 0;
  state.undefinedFirst = blSizeMax;

  final int ucFirst = rdU32(data, subTable + 12);
  final int ucCount = rdU32(data, subTable + 16);
  final int glyphIdArray = subTable + CMapTable.kFormat10Size;

  int ptr = 0;
  while (ptr != count) {
    final int uc = (content[ptr] - ucFirst) & 0xFFFFFFFF;
    final int glyphId = uc < ucCount ? rdU16(data, glyphIdArray + uc * 2) : 0;

    content[ptr++] = glyphId;
    if (glyphId == 0) {
      if (undefinedCount == 0) state.undefinedFirst = ptr - 1;
      undefinedCount++;
    }
  }

  state.glyphCount = ptr;
  state.undefinedCount = undefinedCount;
  return BLResultCode.kSuccess;
}

// bl::OpenType::CMapImpl - Format 12 & 13
// =======================================

/// `findGroupFormat12_13()` - [out] receives `uc_first`, `uc_last` and
/// `first_glyph_id`.
@pragma('vm:prefer-inline')
bool _findGroupFormat12_13(
    Uint8List data, int uc, int start, int count, Uint32List out) {
  for (int i = count; i != 0; i >>= 1) {
    final int group = start + (i >> 1) * CMapTable.kGroupSize;

    final int ucLast = rdU32(data, group + 4);
    out[1] = ucLast;
    if (ucLast < uc) {
      start = group + CMapTable.kGroupSize;
      i--;
      continue;
    }

    final int ucFirst = rdU32(data, group);
    out[0] = ucFirst;
    if (ucFirst > uc) continue;

    out[2] = rdU32(data, group + 8);
    return true;
  }

  return false;
}

BLResult _mapTextToGlyphsFormat12_13(BLFontFacePrivateImpl faceImpl,
    Uint32List content, int count, BLGlyphMappingState state, int formatId) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  final Uint8List data = otFaceImpl.cmap.cmapTable.data;
  final int subTable =
      otFaceImpl.cmap.cmapTable.offset + otFaceImpl.cmap.encoding.offset;

  int ptr = 0;
  final int end = count;
  int undefinedCount = 0;
  state.undefinedFirst = blSizeMax;

  final int groupArray = subTable + CMapTable.kFormat12_13Size;
  final int groupCount = otFaceImpl.cmap.encoding.entryCount;
  final Uint32List g = Uint32List(3);

  while (ptr != end) {
    int uc = content[ptr];

    bool newMatch = true;
    while (newMatch) {
      newMatch = false;
      bool undefined = false;

      if (_findGroupFormat12_13(data, uc, groupArray, groupCount, g)) {
        final int ucFirst = g[0];
        final int ucLast = g[1];
        final int startGlyphId = g[2];

        for (;;) {
          final int glyphId = formatId == 12
              ? (startGlyphId + uc - ucFirst) & 0xFFFF
              : startGlyphId & 0xFFFF;

          if (glyphId == 0) {
            undefined = true;
            break;
          }

          content[ptr] = glyphId;
          if (++ptr == end) {
            state.glyphCount = ptr;
            state.undefinedCount = undefinedCount;
            return BLResultCode.kSuccess;
          }

          uc = content[ptr];
          if (uc < ucFirst || uc > ucLast) {
            newMatch = true;
            break;
          }
        }
      } else {
        undefined = true;
      }

      if (undefined) {
        if (undefinedCount == 0) state.undefinedFirst = ptr;
        content[ptr++] = 0;
        undefinedCount++;
      }
    }
  }

  state.glyphCount = ptr;
  state.undefinedCount = undefinedCount;
  return BLResultCode.kSuccess;
}

BLResult _mapTextToGlyphsFormat12(BLFontFacePrivateImpl faceImpl,
        Uint32List content, int count, BLGlyphMappingState state) =>
    _mapTextToGlyphsFormat12_13(faceImpl, content, count, state, 12);

BLResult _mapTextToGlyphsFormat13(BLFontFacePrivateImpl faceImpl,
        Uint32List content, int count, BLGlyphMappingState state) =>
    _mapTextToGlyphsFormat12_13(faceImpl, content, count, state, 13);

// bl::OpenType::CMapImpl - Validate
// =================================

/// `validate_sub_table()` - on success `formatOut[0]` receives the format
/// and [encodingOut] the encoding.
BLResult validateSubTable(RawTable cmapTable, int subTableOffset,
    List<int> formatOut, CMapEncoding encodingOut) {
  if (cmapTable.size < 4 || subTableOffset > cmapTable.size - 4) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  final int format = cmapTable.readU16(subTableOffset);

  switch (format) {
    case 0:
      {
        final RawTable subTable = cmapTable.subTableUnchecked(subTableOffset);
        if (!subTable.fits(CMapTable.kFormat0BaseSize)) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int length = subTable.readU16(2);
        if (length < CMapTable.kFormat0BaseSize || length > subTable.size) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        formatOut[0] = format;
        encodingOut.offset = subTableOffset;
        encodingOut.entryCount = 256;
        return BLResultCode.kSuccess;
      }

    case 2:
      return blMakeError(BLResultCode.kErrorNotImplemented);

    case 4:
      {
        final RawTable subTable = cmapTable.subTableUnchecked(subTableOffset);
        if (!subTable.fits(CMapTable.kFormat4BaseSize)) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int length = subTable.readU16(2);
        if (length < CMapTable.kFormat4BaseSize || length > subTable.size) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int numSegX2 = subTable.readU16(6);
        if (numSegX2 == 0 || (numSegX2 & 1) != 0) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int numSeg = numSegX2 ~/ 2;
        if (length < 16 + numSeg * 8) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        const int lastCharArray = CMapTable.kFormat4Size;
        final int firstCharArray = CMapTable.kFormat4Size + 2 + numSeg * 2;
        final int idOffsetArray = CMapTable.kFormat4Size + 2 + numSeg * 6;

        int previousEnd = 0;
        int numSegAfterCheck = numSeg;

        for (int i = 0; i < numSeg; i++) {
          final int last = subTable.readU16(lastCharArray + i * 2);
          final int first = subTable.readU16(firstCharArray + i * 2);
          final int idOffset = subTable.readU16(idOffsetArray + i * 2);

          if (first == 0xFFFF && last == 0xFFFF) {
            if (i < numSegAfterCheck) numSegAfterCheck = i;
          } else {
            if (first < previousEnd || first > last) {
              return blMakeError(BLResultCode.kErrorInvalidData);
            }

            if (i != 0 && first == previousEnd) {
              return blMakeError(BLResultCode.kErrorInvalidData);
            }

            if (idOffset != 0) {
              if ((idOffset & 1) != 0) {
                return blMakeError(BLResultCode.kErrorInvalidData);
              }

              final int indexInTable =
                  16 + numSeg * 6 + idOffset + (last - first) * 2;
              if (indexInTable >= length) {
                return blMakeError(BLResultCode.kErrorInvalidData);
              }
            }
          }

          previousEnd = last;
        }

        if (numSegAfterCheck == 0) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        formatOut[0] = format;
        encodingOut.offset = subTableOffset;
        encodingOut.entryCount = numSegAfterCheck;
        return BLResultCode.kSuccess;
      }

    case 6:
      {
        final RawTable subTable = cmapTable.subTableUnchecked(subTableOffset);
        if (!subTable.fits(CMapTable.kFormat6BaseSize)) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int length = subTable.readU16(2);
        if (length < CMapTable.kFormat6BaseSize || length > subTable.size) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int first = subTable.readU16(6);
        final int count = subTable.readU16(8);

        if (count == 0 || first + count > 0xFFFF) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        // Upstream compares with `sizeof(CMapTable::Format10)`.
        if (length < CMapTable.kFormat10Size + count * 2) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        formatOut[0] = format;
        encodingOut.offset = subTableOffset;
        encodingOut.entryCount = count;
        return BLResultCode.kSuccess;
      }

    case 8:
      return blMakeError(BLResultCode.kErrorNotImplemented);

    case 10:
      {
        final RawTable subTable = cmapTable.subTableUnchecked(subTableOffset);
        if (!subTable.fits(CMapTable.kFormat10BaseSize)) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int length = subTable.readU32(4);
        if (length < CMapTable.kFormat10BaseSize || length > subTable.size) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int first = subTable.readU32(12);
        final int count = subTable.readU32(16);

        if (first >= CharCode.kCharMax ||
            count == 0 ||
            count > CharCode.kCharMax ||
            first + count > CharCode.kCharMax) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        if (length < CMapTable.kFormat10Size + count * 2) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        formatOut[0] = format;
        encodingOut.offset = subTableOffset;
        encodingOut.entryCount = count;
        return BLResultCode.kSuccess;
      }

    case 12:
    case 13:
      {
        final RawTable subTable = cmapTable.subTableUnchecked(subTableOffset);
        if (!subTable.fits(CMapTable.kFormat12_13BaseSize)) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int length = subTable.readU32(4);
        if (length < CMapTable.kFormat12_13BaseSize || length > subTable.size) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        final int count = subTable.readU32(12);
        if (count > CharCode.kCharMax ||
            length <
                CMapTable.kFormat12_13Size + count * CMapTable.kGroupSize) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        const int groupArray = CMapTable.kFormat12_13Size;
        int first = subTable.readU32(groupArray);
        int last = subTable.readU32(groupArray + 4);

        if (first > last || last > CharCode.kCharMax) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        for (int i = 1; i < count; i++) {
          first = subTable.readU32(groupArray + i * CMapTable.kGroupSize);
          if (first <= last) return blMakeError(BLResultCode.kErrorInvalidData);

          last = subTable.readU32(groupArray + i * CMapTable.kGroupSize + 4);
          if (first > last || last > CharCode.kCharMax) {
            return blMakeError(BLResultCode.kErrorInvalidData);
          }
        }

        formatOut[0] = format;
        encodingOut.offset = subTableOffset;
        encodingOut.entryCount = count;
        return BLResultCode.kSuccess;
      }

    case 14:
      {
        final RawTable subTable = cmapTable.subTableUnchecked(subTableOffset);
        if (!subTable.fits(CMapTable.kFormat14BaseSize)) {
          return blMakeError(BLResultCode.kErrorInvalidData);
        }

        return blMakeError(BLResultCode.kErrorNotImplemented);
      }

    default:
      return blMakeError(BLResultCode.kErrorInvalidData);
  }
}

// bl::OpenType::CMapImpl - Character Coverage
// ===========================================

/// `populate_character_coverage()`.
BLResult populateCharacterCoverage(OTFaceImpl otFaceImpl, BLBitSet out) {
  out.clear();
  final BLBitSetBuilder set = BLBitSetBuilder(out, 1024);

  final Uint8List data = otFaceImpl.cmap.cmapTable.data;
  final int subTable =
      otFaceImpl.cmap.cmapTable.offset + otFaceImpl.cmap.encoding.offset;

  switch (otFaceImpl.cmapFormat) {
    case 0:
      {
        final int glyphIdArray = subTable + 6;
        final Uint32List bitArray = Uint32List(256 ~/ 32);

        for (int i = 0; i < 256; i++) {
          final int glyphId = data[glyphIdArray + i];
          if (glyphId != 0) {
            // BitSetOps (MSB first).
            bitArray[i ~/ 32] |= 0x80000000 >>> (i % 32);
          }
        }

        return out.assignWords(0, bitArray, bitArray.length);
      }

    case 4:
      {
        final int numSegX2 = rdU16(data, subTable + 6);
        final int numSeg = numSegX2 ~/ 2;
        final int entryCount = otFaceImpl.cmap.encoding.entryCount;

        if (numSeg == 0 || entryCount == 0) return BLResultCode.kSuccess;

        final int lastCharArray = subTable + CMapTable.kFormat4Size;
        final int firstCharArray =
            subTable + CMapTable.kFormat4Size + 2 + numSeg * 2;

        int rangeStart = 0;
        int rangeEnd = 0;

        int i = 0;
        while (i < entryCount) {
          final int segmentStart = rdU16(data, firstCharArray + i * 2);
          final int segmentEnd = rdU16(data, lastCharArray + i * 2) + 1;
          i++;

          if (segmentStart == rangeEnd) {
            rangeEnd = segmentEnd;
            continue;
          }

          if (rangeStart < rangeEnd) {
            final BLResult r = set.addRange(rangeStart, rangeEnd);
            if (r != BLResultCode.kSuccess) return r;
          }

          rangeStart = segmentStart;
          rangeEnd = segmentEnd;
        }

        if (rangeStart < rangeEnd) {
          final BLResult r = set.addRange(rangeStart, rangeEnd);
          if (r != BLResultCode.kSuccess) return r;
        }

        return set.commit();
      }

    case 6:
      {
        final int glyphIdArray = subTable + CMapTable.kFormat6Size;
        final int firstChar = rdU16(data, subTable + 6);
        final int entryCount = otFaceImpl.cmap.encoding.entryCount;

        for (int i = 0; i < entryCount; i++) {
          final int glyphId = rdU16(data, glyphIdArray + i * 2);
          if (glyphId != 0) {
            final BLResult r = set.addBit(firstChar + i);
            if (r != BLResultCode.kSuccess) return r;
          }
        }

        return set.commit();
      }

    case 10:
      {
        final int glyphIdArray = subTable + CMapTable.kFormat10Size;
        final int firstChar = rdU32(data, subTable + 12);
        final int entryCount = otFaceImpl.cmap.encoding.entryCount;

        for (int i = 0; i < entryCount; i++) {
          final int glyphId = rdU16(data, glyphIdArray + i * 2);
          if (glyphId != 0) {
            final BLResult r = set.addBit(firstChar + i);
            if (r != BLResultCode.kSuccess) return r;
          }
        }

        return set.commit();
      }

    case 12:
    case 13:
      {
        final int groupArray = subTable + CMapTable.kFormat12_13Size;
        final int entryCount = otFaceImpl.cmap.encoding.entryCount;

        if (entryCount == 0) return BLResultCode.kSuccess;

        int rangeStart = 0;
        int rangeEnd = 0;

        int i = 0;
        while (i < entryCount) {
          final int segmentStart =
              rdU32(data, groupArray + i * CMapTable.kGroupSize);
          int segmentEnd =
              rdU32(data, groupArray + i * CMapTable.kGroupSize + 4);
          i++;

          if (segmentEnd != 0xFFFFFFFF) segmentEnd++;

          if (segmentStart == rangeEnd) {
            rangeEnd = segmentEnd;
            continue;
          }

          if (rangeStart < rangeEnd) {
            final BLResult r = set.addRange(rangeStart, rangeEnd);
            if (r != BLResultCode.kSuccess) return r;
          }

          rangeStart = segmentStart;
          rangeEnd = segmentEnd;
        }

        if (rangeStart < rangeEnd) {
          final BLResult r = set.addRange(rangeStart, rangeEnd);
          if (r != BLResultCode.kSuccess) return r;
        }

        return set.commit();
      }

    default:
      return blMakeError(BLResultCode.kErrorFontNoCharacterMapping);
  }
}

// bl::OpenType::CMapImpl - Init
// =============================

bool _isSupportedCMapFormat(int format) {
  switch (format) {
    case 0:
    case 4:
    case 6:
    case 10:
    case 12:
    case 13:
      return true;
    default:
      return false;
  }
}

BLResult _initCMapFuncs(OTFaceImpl otFaceImpl) {
  otFaceImpl.funcs.mapTextToGlyphs = switch (otFaceImpl.cmapFormat) {
    0 => _mapTextToGlyphsFormat0,
    4 => _mapTextToGlyphsFormat4,
    6 => _mapTextToGlyphsFormat6,
    10 => _mapTextToGlyphsFormat10,
    12 => _mapTextToGlyphsFormat12,
    13 => _mapTextToGlyphsFormat13,
    _ => _mapTextToGlyphsNone,
  };
  return BLResultCode.kSuccess;
}

/// `CMapImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  final RawTable cmap = tables.cmap;
  if (cmap.isEmpty) return BLResultCode.kSuccess;

  if (!cmap.fits(CMapTable.kBaseSize)) {
    otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongCMapData;
    return BLResultCode.kSuccess;
  }

  final int encodingCount = cmap.readU16(2);
  if (cmap.size <
      CMapTable.kHeaderSize + encodingCount * CMapTable.kEncodingSize) {
    otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongCMapData;
    return BLResultCode.kSuccess;
  }

  const int kScoreNothing = 0x00000;
  const int kScoreMacRoman = 0x00001;
  const int kScoreSymbolFont = 0x00002;
  const int kScoreAnyUnicode = 0x10000;
  const int kScoreWinUnicode = 0x20000;

  int matchedScore = kScoreNothing;
  int matchedFormat = 0xFFFFFFFF;
  final CMapEncoding matchedEncoding = CMapEncoding();
  final List<int> thisFormat = <int>[0];

  for (int i = 0; i < encodingCount; i++) {
    final int encoding = CMapTable.kHeaderSize + i * CMapTable.kEncodingSize;
    final int offset = cmap.readU32(encoding + 4);

    if (offset >= cmap.size - 4) continue;

    final int platformId = cmap.readU16(encoding);
    final int encodingId = cmap.readU16(encoding + 2);
    final int format = cmap.readU16(offset);

    if (!_isSupportedCMapFormat(format)) continue;

    int thisScore = kScoreNothing;

    switch (platformId) {
      case Platform.kPlatformUnicode:
        thisScore = kScoreAnyUnicode + encodingId;
        break;

      case Platform.kPlatformWindows:
        if (encodingId == Platform.kWindowsEncodingSymbol) {
          thisScore = kScoreSymbolFont;
          otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kSymbolFont;
        } else if (encodingId == Platform.kWindowsEncodingUCS2 ||
            encodingId == Platform.kWindowsEncodingUCS4) {
          thisScore = kScoreWinUnicode + encodingId;
        }
        break;

      case Platform.kPlatformMac:
        if (encodingId == Platform.kMacEncodingRoman && format == 0) {
          thisScore = kScoreMacRoman;
        }
        break;
    }

    if (thisScore > matchedScore) {
      final CMapEncoding thisEncoding = CMapEncoding();
      final BLResult result =
          validateSubTable(cmap, offset, thisFormat, thisEncoding);

      if (result != BLResultCode.kSuccess) {
        if (result == BLResultCode.kErrorNotImplemented) {
          otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongCMapFormat;
        } else {
          otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongCMapData;
        }
        continue;
      }

      matchedScore = thisScore;
      matchedFormat = thisFormat[0];
      matchedEncoding.assign(thisEncoding);
    }
  }

  if (matchedScore != 0) {
    otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kCharToGlyphMapping;
    otFaceImpl.cmapFormat = matchedFormat & 0xFF;
    otFaceImpl.cmap.cmapTable.assign(cmap);
    otFaceImpl.cmap.encoding.assign(matchedEncoding);
    return _initCMapFuncs(otFaceImpl);
  } else {
    otFaceImpl.funcs.mapTextToGlyphs = _mapTextToGlyphsNone;
    return BLResultCode.kSuccess;
  }
}
