// Port of blend2d/opentype/otname_p.h and otname.cpp ('name' table).
// Tracing (BLDummyTrace in release builds) is not ported.

import 'dart:typed_data';

import '../core/api.dart';
import '../core/array.dart';
import '../core/fontdefs.dart';
import '../core/fontface.dart';
import '../core/result.dart';
import '../core/string.dart';
import '../unicode/unicode.dart';
import 'otface.dart';
import 'otplatform.dart';

/// `NameTable` (field offsets).
abstract final class NameTable {
  static const int kBaseSize = 6;

  static const int format = 0;
  static const int recordCount = 2;
  static const int stringOffset = 4;

  /// Size of `NameRecord`.
  static const int kNameRecordSize = 12;

  // NameRecord fields.
  static const int recPlatformId = 0;
  static const int recSpecificId = 2;
  static const int recLanguageId = 4;
  static const int recNameId = 6;
  static const int recLength = 8;
  static const int recOffset = 10;
}

int _encodingFromPlatformId(int platformId) {
  // Both Unicode and Windows platform use 'UTF16-BE' encoding.
  final bool isUnicode = platformId == Platform.kPlatformUnicode ||
      platformId == Platform.kPlatformWindows;
  return isUnicode ? BLTextEncoding.kUtf16 : BLTextEncoding.kLatin1;
}

BLResult _convertNameStringToUtf8(
    BLString dst, Uint8List srcData, int srcOffset, int srcSize, int encoding) {
  assert(srcSize < 65536);

  // We may overapproximate a bit, but it doesn't really matter as the length
  // is limited anyway.
  final int dstSize = srcSize * 2;
  final BLArrayDataOut out = BLArrayDataOut();
  final BLResult r = dst.modifyOp(BLModifyOp.kAssignGrow, dstSize, out);
  if (r != BLResultCode.kSuccess) return r;

  final Uint8List dstData = dst.data;
  final int dstStart = out.index;
  final Utf8Writer dstWriter = Utf8Writer(dstData, dstStart, dstSize);
  int nullTerminatorCount = 0;

  if (encoding == BLTextEncoding.kLatin1) {
    for (int i = 0; i < srcSize; i++) {
      final int uc = srcData[srcOffset + i];
      if (uc == 0) nullTerminatorCount++;

      if (uc <= 0x7F) {
        dstWriter.writeByteUnsafe(uc);
      } else {
        dstWriter.write2BytesUnsafe(uc);
      }
    }
  } else {
    // UTF16-BE.
    final Utf16Reader srcReader =
        Utf16Reader(srcData, srcOffset, srcSize & ~0x1);
    final int flags =
        IOFlags.kUnaligned | IOFlags.kByteOrderBE | IOFlags.kStrict;
    while (srcReader.hasNext) {
      final BLResult rr = srcReader.next(flags);
      if (rr != BLResultCode.kSuccess) return rr;
      final int uc = srcReader.uc;
      if (uc == 0) nullTerminatorCount++;
      final BLResult wr = dstWriter.writeUnsafe(uc);
      if (wr != BLResultCode.kSuccess) return wr;
    }
  }

  // Remove null terminators at the end of the string. This can happen as
  // some fonts use them as padding. Also, some broken fonts encode data as
  // UTF32-BE, which would produce a lot of null terminators when decoded as
  // UTF16-BE.
  int dstPtr = dstWriter.ptr;
  while (dstPtr != dstStart && dstData[dstPtr - 1] == 0) {
    dstPtr--;
    nullTerminatorCount--;
  }

  dst.truncate(dstPtr - dstStart);

  if (nullTerminatorCount != 0) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  return BLResultCode.kSuccess;
}

void _normalizeFamilyAndSubfamily(OTFaceImpl otFaceImpl) {
  final BLString familyName = otFaceImpl.familyName;
  final BLString subfamilyName = otFaceImpl.subfamilyName;

  // Some fonts duplicate font subfamily-name in family-name, we try to match
  // such cases and truncate the sub-family in such case.
  if (familyName.size >= subfamilyName.size && !subfamilyName.isEmpty) {
    final int baseSize = familyName.size - subfamilyName.size;
    final Uint8List f = familyName.data;
    final Uint8List s = subfamilyName.data;
    bool equal = true;
    for (int i = 0; i < subfamilyName.size; i++) {
      if (f[baseSize + i] != s[i]) {
        equal = false;
        break;
      }
    }
    if (equal) {
      subfamilyName.reset();
      otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kFixedNameData;
    }
  }
}

int _lsbBitsAt(List<int> bits) {
  int m = 0;
  for (final int b in bits) {
    m |= 1 << b;
  }
  return m;
}

/// `NameImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  final name = tables.name;

  if (name.isEmpty) {
    return blMakeError(BLResultCode.kErrorFontMissingImportantTable);
  }

  if (!name.fits(NameTable.kBaseSize)) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  final int format = name.readU16(NameTable.format);
  final int recordCount = name.readU16(NameTable.recordCount);
  final int stringRegionOffset = name.readU16(NameTable.stringOffset);

  if (stringRegionOffset >= name.size) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  // Only formats 0 and 1 are defined.
  if (format > 1) return blMakeError(BLResultCode.kErrorInvalidData);

  // There must be some names otherwise this table is invalid. Also make sure
  // that the number of records doesn't overflow the size of 'name' itself.
  if (recordCount == 0 ||
      !name.fits(6 + recordCount * NameTable.kNameRecordSize)) {
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  // Mask of name IDs which we are interested in.
  final int kImportantNameIdMask = _lsbBitsAt(const <int>[
    BLFontStringId.kFamilyName,
    BLFontStringId.kSubfamilyName,
    BLFontStringId.kFullName,
    BLFontStringId.kPostScriptName,
    BLFontStringId.kTypographicFamilyName,
    BLFontStringId.kTypographicSubfamilyName,
    BLFontStringId.kWwsFamilyName,
    BLFontStringId.kWwsSubfamilyName,
  ]);

  // Scoring is used to select the best records as the same NameId can be
  // repeated multiple times having a different `platform_id`,
  // `specific_id`, and `language_id`.
  final Uint16List nameIdScore = Uint16List(BLFontStringId.kCommonMaxValue + 1);
  final Uint32List nameIdIndex = Uint32List(BLFontStringId.kCommonMaxValue + 1);
  int nameIdMask = 0;

  final BLString tmpString = BLString();
  const int nameRecords = 6;
  final int stringRegionSize = name.size - stringRegionOffset;

  for (int i = 0; i < recordCount; i++) {
    final int rec = nameRecords + i * NameTable.kNameRecordSize;

    // Don't bother with a NameId we are not interested in.
    final int nameId = name.readU16(rec + NameTable.recNameId);
    if (nameId > BLFontStringId.kCommonMaxValue ||
        (kImportantNameIdMask & (1 << nameId)) == 0) {
      continue;
    }

    int stringOffset = name.readU16(rec + NameTable.recOffset);
    final int stringLength = name.readU16(rec + NameTable.recLength);

    // Offset could be anything if length is zero.
    if (stringLength == 0) stringOffset = 0;

    // Fonts are full of wrong data, if the offset is outside of the string
    // data we simply skip the record.
    if (stringOffset >= stringRegionSize ||
        stringRegionSize - stringOffset < stringLength) {
      continue;
    }

    final int platformId = name.readU16(rec + NameTable.recPlatformId);
    final int specificId = name.readU16(rec + NameTable.recSpecificId);
    final int languageId = name.readU16(rec + NameTable.recLanguageId);

    int score = 0;

    switch (platformId) {
      case Platform.kPlatformUnicode:
        score = 3;
        break;

      case Platform.kPlatformMac:
        // Sucks, but better than nothing...
        if (specificId == Platform.kMacEncodingRoman) {
          score = 2;
        } else {
          continue;
        }

        if (languageId == Platform.kMacLanguageEnglish) {
          score |= 0x01 << 8;
        }
        break;

      case Platform.kPlatformWindows:
        if (specificId == Platform.kWindowsEncodingSymbol) {
          score = 1;
        } else if (specificId == Platform.kWindowsEncodingUCS2) {
          score = 4;
        } else {
          continue;
        }

        // We use the term "locale" instead of "language" when it comes to
        // Windows platform.
        final int localeId = languageId;
        final int primaryLangId = localeId & 0xFF;

        // Check primary language.
        if (primaryLangId == Platform.kWindowsLanguageEnglish) {
          if (localeId == Platform.kWindowsLocaleEnglish_US) {
            score |= 0x04 << 8;
          } else if (localeId == Platform.kWindowsLocaleEnglish_UK) {
            score |= 0x03 << 8;
          } else {
            score |= 0x02 << 8;
          }
        }
        break;
    }

    if (score != 0) {
      // Make sure this string is decodable before using this entry.
      final int encoding = _encodingFromPlatformId(platformId);
      final int src = name.offset + stringRegionOffset + stringOffset;
      final BLResult result = _convertNameStringToUtf8(
          tmpString, name.data, src, stringLength, encoding);

      if (result != BLResultCode.kSuccess) {
        // Data contains either null terminator(s) or the data is corrupted.
        score = 0;
        otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongNameData;
      } else {
        // If this is a subfamily (NameId=2) on a MAC platform and it's empty
        // we prefer it, because many fonts have this field correctly empty on
        // MAC platform and filled incorrectly on Windows platform.
        if (platformId == Platform.kPlatformMac &&
            nameId == BLFontStringId.kSubfamilyName &&
            tmpString.isEmpty) {
          score = 0xFFFF;
        }
      }

      // Update if we have found a better candidate or this is was the first
      // one.
      if (score > nameIdScore[nameId]) {
        nameIdScore[nameId] = score;
        nameIdIndex[nameId] = i;
        nameIdMask |= 1 << nameId;
      }
    }
  }

  tmpString.reset();

  // Prefer TypographicFamilyName over FamilyName and WWSFamilyName.
  if ((nameIdMask & (1 << BLFontStringId.kTypographicFamilyName)) != 0) {
    nameIdMask &= ~_lsbBitsAt(
        const <int>[BLFontStringId.kFamilyName, BLFontStringId.kWwsFamilyName]);
  }

  // Prefer TypographicSubfamilyName over SubfamilyName and WWSSubfamilyName.
  if ((nameIdMask & (1 << BLFontStringId.kTypographicSubfamilyName)) != 0) {
    nameIdMask &= ~_lsbBitsAt(const <int>[
      BLFontStringId.kSubfamilyName,
      BLFontStringId.kWwsSubfamilyName
    ]);
  }

  final int typoMask = _lsbBitsAt(const <int>[
    BLFontStringId.kTypographicFamilyName,
    BLFontStringId.kTypographicSubfamilyName
  ]);
  if ((nameIdMask & typoMask) == typoMask) {
    otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kTypographicNames;
  }

  int bits = nameIdMask;
  while (bits != 0) {
    final int nameId = _ctz(bits);
    bits &= bits - 1;

    final int rec =
        nameRecords + nameIdIndex[nameId] * NameTable.kNameRecordSize;
    final int platformId = name.readU16(rec + NameTable.recPlatformId);
    int stringOffset = name.readU16(rec + NameTable.recOffset);
    final int stringLength = name.readU16(rec + NameTable.recLength);

    // Offset could be anything if length is zero.
    if (stringLength == 0) stringOffset = 0;

    // This should have already been filtered out, but one is never sure...
    if (stringOffset >= stringRegionSize ||
        stringRegionSize - stringOffset < stringLength) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    BLString? dst;
    switch (nameId) {
      case BLFontStringId.kFullName:
        dst = otFaceImpl.fullName;
        break;

      case BLFontStringId.kFamilyName:
      case BLFontStringId.kWwsFamilyName:
      case BLFontStringId.kTypographicFamilyName:
        dst = otFaceImpl.familyName;
        break;

      case BLFontStringId.kSubfamilyName:
      case BLFontStringId.kWwsSubfamilyName:
      case BLFontStringId.kTypographicSubfamilyName:
        dst = otFaceImpl.subfamilyName;
        break;

      case BLFontStringId.kPostScriptName:
        dst = otFaceImpl.postScriptName;
        break;
    }

    if (dst != null) {
      final int src = name.offset + stringRegionOffset + stringOffset;
      final int encoding = _encodingFromPlatformId(platformId);
      final BLResult r =
          _convertNameStringToUtf8(dst, name.data, src, stringLength, encoding);
      if (r != BLResultCode.kSuccess) return r;
    }
  }

  _normalizeFamilyAndSubfamily(otFaceImpl);
  return BLResultCode.kSuccess;
}

int _ctz(int x) {
  int n = 0;
  while ((x & 1) == 0) {
    x >>= 1;
    n++;
  }
  return n;
}
