// Port of blend2d/opentype/otcff_p.h and otcff.cpp (CFF / CFF2: INDEX and
// DICT parsing, CID fonts, the Type2 CharString interpreter that produces
// glyph outlines and glyph bounds). Tracing is not ported.
//
// Pointers into the font data are byte offsets into the font's `Uint8List`
// (see otdefs.dart). Upstream's `uint32_t` arithmetic is kept where it can
// wrap (masked with 0xFFFFFFFF). The interpreter is a single function that
// works on the data + int offsets with preallocated stacks; upstream's
// `goto`s are expressed with labeled loops. Upstream instantiates the
// interpreter for two consumers (a template); the port uses a small class
// hierarchy ([_Consumer]).

import 'dart:typed_data';

import '../core/api.dart';
import '../core/fontface.dart';
import '../core/geometry.dart';
import '../core/matrix.dart';
import '../core/path.dart';
import '../core/result.dart';
import '../geometry/bezier.dart';
import '../support/math.dart';
import '../support/scopedbuffer.dart';
import 'otdefs.dart';
import 'otface.dart';

/// `CFFTable` (constants; the header is read field by field).
///
/// The structure of CFF File looks like this:
///   - Header
///   - Name INDEX
///   - TopDict INDEX
///   - String INDEX
///   - GSubR INDEX
///   - Encodings
///   - Charsets
///   - FDSelect
///   - CharStrings INDEX   <- [get offset from 'TopDict.CharStrings']
///   - FontDict INDEX
///   - PrivateDict         <- [get offset+size from 'TopDict.Private']
///   - LSubR INDEX
///   - Copyright and trademark notices
abstract final class CFFTable {
  static const int kBaseSize = 4;
  static const int kOffsetAdjustment = 1;

  // CharsetId.
  static const int kCharsetIdISOAdobe = 0;
  static const int kCharsetIdExpert = 1;
  static const int kCharsetIdExpertSubset = 2;

  // DictOp - Escape.
  static const int kEscapeDictOp = 0x0C;

  // DictOp - Top Dict Operator Entries.
  static const int kDictOpTopVersion = 0x0000;
  static const int kDictOpTopNotice = 0x0001;
  static const int kDictOpTopFullName = 0x0002;
  static const int kDictOpTopFamilyName = 0x0003;
  static const int kDictOpTopWeight = 0x0004;
  static const int kDictOpTopFontBBox = 0x0005;
  static const int kDictOpTopUniqueId = 0x000D;
  static const int kDictOpTopXUID = 0x000E;
  static const int kDictOpTopCharset = 0x000F;
  static const int kDictOpTopEncoding = 0x0010;
  static const int kDictOpTopCharStrings = 0x0011;
  static const int kDictOpTopPrivate = 0x0012;

  static const int kDictOpTopCopyright = 0x0C00;
  static const int kDictOpTopIsFixedPitch = 0x0C01;
  static const int kDictOpTopItalicAngle = 0x0C02;
  static const int kDictOpTopUnderlinePosition = 0x0C03;
  static const int kDictOpTopUnderlineThickness = 0x0C04;
  static const int kDictOpTopPaintType = 0x0C05;
  static const int kDictOpTopCharstringType = 0x0C06;
  static const int kDictOpTopFontMatrix = 0x0C07;
  static const int kDictOpTopStrokeWidth = 0x0C08;
  static const int kDictOpTopSyntheticBase = 0x0C14;
  static const int kDictOpTopPostScript = 0x0C15;
  static const int kDictOpTopBaseFontName = 0x0C16;
  static const int kDictOpTopBaseFontBlend = 0x0C17;

  // CIDFont Operator Extensions.
  static const int kDictOpTopROS = 0x0C1E;
  static const int kDictOpTopCIDFontVersion = 0x0C1F;
  static const int kDictOpTopCIDFontRevision = 0x0C20;
  static const int kDictOpTopCIDFontType = 0x0C21;
  static const int kDictOpTopCIDCount = 0x0C22;
  static const int kDictOpTopUIDBase = 0x0C23;
  static const int kDictOpTopFDArray = 0x0C24;
  static const int kDictOpTopFDSelect = 0x0C25;
  static const int kDictOpTopFontName = 0x0C26;

  // Private Dict Operator Entries.
  static const int kDictOpPrivBlueValues = 0x0006;
  static const int kDictOpPrivOtherBlues = 0x0007;
  static const int kDictOpPrivFamilyBlues = 0x0008;
  static const int kDictOpPrivFamilyOtherBlues = 0x0009;
  static const int kDictOpPrivStdHW = 0x000A;
  static const int kDictOpPrivStdVW = 0x000B;
  static const int kDictOpPrivSubrs = 0x0013;
  static const int kDictOpPrivDefaultWidthX = 0x0014;
  static const int kDictOpPrivNominalWidthX = 0x0015;

  static const int kDictOpPrivBlueScale = 0x0C09;
  static const int kDictOpPrivBlueShift = 0x0C0A;
  static const int kDictOpPrivBlueFuzz = 0x0C0B;
  static const int kDictOpPrivStemSnapH = 0x0C0C;
  static const int kDictOpPrivStemSnapV = 0x0C0D;
  static const int kDictOpPrivForceBold = 0x0C0E;
  static const int kDictOpPrivLanguageGroup = 0x0C11;
  static const int kDictOpPrivExpansionFactor = 0x0C12;
  static const int kDictOpPrivInitialRandomSeed = 0x0C13;

  // Header fields (`Header`, `HeaderV1`, `HeaderV2`).
  static const int kHeaderMajorVersionOffset = 0;
  static const int kHeaderMinorVersionOffset = 1;
  static const int kHeaderHeaderSizeOffset = 2;
  static const int kHeaderV1OffsetSizeOffset = 3;
  static const int kHeaderV2TopDictLengthOffset = 3;

  /// `IndexV1::kBaseSize`.
  static const int kIndexV1BaseSize = 2;

  /// `IndexV2::kBaseSize`.
  static const int kIndexV2BaseSize = 4;
}

/// `CFFData::IndexData`.
final class IndexData {
  final DataRange dataRange = DataRange();
  int entryCount = 0;
  int headerSize = 0;
  int offsetSize = 0;
  int bias = 0;

  void reset(DataRange dataRange, int headerSize, int offsetSize,
      int entryCount, int bias) {
    this.dataRange.assign(dataRange);
    this.entryCount = entryCount;
    this.headerSize = headerSize & 0xFF;
    this.offsetSize = offsetSize & 0xFF;
    this.bias = bias & 0xFFFF;
  }

  void assign(IndexData other) {
    dataRange.assign(other.dataRange);
    entryCount = other.entryCount;
    headerSize = other.headerSize;
    offsetSize = other.offsetSize;
    bias = other.bias;
  }

  /// Returns the offset to the offsets data (array of offsets).
  int get offsetsOffset => headerSize;

  /// Returns the size of offset data (array of offsets) in bytes.
  int get offsetsSize => ((entryCount + 1) * offsetSize) & 0xFFFFFFFF;

  /// Returns the offset to the payload data.
  int get payloadOffset => (offsetsOffset + offsetsSize) & 0xFFFFFFFF;

  /// Returns the payload size in bytes.
  int get payloadSize => (dataRange.size - payloadOffset) & 0xFFFFFFFF;
}

/// `CFFData`.
final class CFFData {
  static const int kVersion1 = 0;
  static const int kVersion2 = 1;

  static const int kIndexGSubR = 0;
  static const int kIndexLSubR = 1;
  static const int kIndexCharString = 2;
  static const int kIndexCount = 3;

  /// Content of 'CFF ' or 'CFF2' table.
  final RawTable table = RawTable();

  /// GSubR, LSubR, and CharString indexes.
  final List<IndexData> index =
      List<IndexData>.generate(kIndexCount, (_) => IndexData());

  /// Associates an FD (font dict) with a glyph by specifying an FD index for
  /// that glyph.
  int fdSelectOffset = 0;

  /// Format of FDSelect data (0 or 3).
  int fdSelectFormat = 0;
}

// bl::OpenType::CFFImpl - Utilities
// =================================

/// `calc_subr_bias()` - specified by "CFF - Local/Global Subrs INDEXes".
int _calcSubrBias(int subrCount) {
  // NOTE: For CharStrings v1 this would return 0, but since OpenType fonts
  // use exclusively CharStrings v2 we always calculate the bias. The
  // calculated bias is added to each call to global or local subroutine
  // before its index is used to get its offset.
  if (subrCount < 1240) {
    return 107;
  } else if (subrCount < 33900) {
    return 1131;
  } else {
    return 32768;
  }
}

/// `read_offset()`.
@pragma('vm:prefer-inline')
int _readOffset(Uint8List d, int p, int offsetSize) {
  final int end = p + offsetSize;
  int offset = 0;
  for (;;) {
    offset |= d[p];
    if (++p == end) break;
    offset <<= 8;
  }
  return offset;
}

/// Output of [readFloat] (upstream's `value_out` and `value_size_in_bytes`
/// reference parameters).
final class CFFFloatOut {
  double value = 0.0;
  int valueSizeInBytes = 0;
}

/// `read_float()` - reads a CFF floating point value as specified by the
/// CFF specification. The format is binary, but it's just a simplified text
/// representation in the end.
///
/// Each byte is divided into 2 nibbles (4 bits), which are accessed
/// separately. Each nibble contains either a decimal value (0..9), decimal
/// point, or other instructions which meaning is described by
/// `NibbleAbove9` enum.
///
/// Reads `data[p, pEnd)`.
BLResult readFloat(Uint8List data, int p, int pEnd, CFFFloatOut out) {
  // Maximum digits that we would attempt to read, excluding leading zeros.
  const int kSafeDigits = 15;

  // Meaning of nibbles above 9.
  const int kDecimalPoint = 0xA;
  const int kPositiveExponent = 0xB;
  const int kNegativeExponent = 0xC;
  const int kMinusSign = 0xE;
  const int kEndOfNumber = 0xF;

  final int pStart = p;
  int acc = 0x100;
  int nib = 0;
  int flags = 0;

  double value = 0.0;
  int digits = 0;
  int scale = 0;

  // Value.
  for (;;) {
    if ((acc & 0x100) != 0) {
      if (p == pEnd) return blMakeError(BLResultCode.kErrorFontCffInvalidData);
      acc = (data[p++] << 24) | 0x1;
    }

    nib = acc >>> 28;
    acc = (acc << 4) & 0xFFFFFFFF;

    final int msk = 1 << nib;
    if (nib < 10) {
      if (digits < kSafeDigits) {
        value = value * 10.0 + nib.toDouble();
        digits += value != 0.0 ? 1 : 0;
        if ((flags & (1 << kDecimalPoint)) != 0) scale--;
      } else {
        if ((flags & (1 << kDecimalPoint)) == 0) scale++;
      }
      flags |= msk;
    } else {
      if ((flags & msk) != 0) {
        return blMakeError(BLResultCode.kErrorFontCffInvalidData);
      }

      flags |= msk;
      if (nib == kMinusSign) {
        // Minus must start the string, so check the whole mask...
        if ((flags & (0xFFFF ^ (1 << kMinusSign))) != 0) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }
      } else if (nib != kDecimalPoint) {
        break;
      }
    }
  }

  // Exponent.
  if (nib == kPositiveExponent || nib == kNegativeExponent) {
    int expValue = 0;
    int expDigits = 0;
    final bool positiveExponent = nib == kPositiveExponent;

    for (;;) {
      if ((acc & 0x100) != 0) {
        if (p == pEnd) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }
        acc = (data[p++] << 24) | 0x1;
      }

      nib = acc >>> 28;
      acc = (acc << 4) & 0xFFFFFFFF;

      if (nib >= 10) break;

      // If this happens the data is probably invalid anyway...
      if (expDigits >= 6) {
        return blMakeError(BLResultCode.kErrorFontCffInvalidData);
      }

      expValue = expValue * 10 + nib;
      expDigits += expValue != 0 ? 1 : 0;
    }

    if (positiveExponent) {
      scale += expValue;
    } else {
      scale -= expValue;
    }
  }

  if (nib != kEndOfNumber) {
    return blMakeError(BLResultCode.kErrorFontCffInvalidData);
  }

  if (scale != 0) {
    final double s = Math.pow(10.0, blAbs(scale.toDouble()));
    value = scale > 0 ? value * s : value / s;
  }

  out.value = (flags & (1 << kMinusSign)) != 0 ? -value : value;
  out.valueSizeInBytes = p - pStart;

  return BLResultCode.kSuccess;
}

// bl::OpenType::CFFImpl - Index
// =============================

/// `Index` (`offsets` and `payload` are offsets into the font data).
final class _Index {
  int count = 0;
  int headerSize = 0;
  int offsetSize = 0;
  int payloadSize = 0;
  int totalSize = 0;
  int offsets = 0;
  int payload = 0;

  int offsetAt(Uint8List d, int index) {
    assert(index <= count);
    return (_readOffset(d, offsets + index * offsetSize, offsetSize) -
            CFFTable.kOffsetAdjustment) &
        0xFFFFFFFF;
  }
}

// bl::OpenType::CFFImpl - ReadIndex
// =================================

/// `read_index()` - reads an index at `d[p, p + dataSize)`.
BLResult _readIndex(
    Uint8List d, int p, int dataSize, int cffVersion, _Index indexOut) {
  int count = 0;
  int headerSize = 0;

  if (cffVersion == CFFData.kVersion1) {
    if (dataSize < 2) return blMakeError(BLResultCode.kErrorFontCffInvalidData);

    count = rdU16(d, p);
    headerSize = 2;
  } else {
    if (dataSize < 4) return blMakeError(BLResultCode.kErrorFontCffInvalidData);

    count = rdU32(d, p);
    headerSize = 4;
  }

  // Index with no data is allowed by the specification.
  if (count == 0) {
    indexOut.totalSize = headerSize;
    return BLResultCode.kSuccess;
  }

  // Include also `offset_size` in header, if the `count` is non-zero.
  headerSize++;
  if (dataSize < headerSize) {
    return blMakeError(BLResultCode.kErrorFontCffInvalidData);
  }

  final int offsetSize = d[p + headerSize - 1];
  final int offsetArraySize = ((count + 1) * offsetSize) & 0xFFFFFFFF;
  final int indexSizeIncludingOffsets =
      (headerSize + offsetArraySize) & 0xFFFFFFFF;

  if (offsetSize < 1 ||
      offsetSize > 4 ||
      indexSizeIncludingOffsets > dataSize) {
    return blMakeError(BLResultCode.kErrorFontCffInvalidData);
  }

  final int offsetArray = p + headerSize;
  int offset = _readOffset(d, offsetArray, offsetSize);

  // The first offset should be 1.
  if (offset != 1) return blMakeError(BLResultCode.kErrorFontCffInvalidData);

  // Validate that the offsets are increasing and don't cross each other. The
  // specification says that size of each object stored in the table can be
  // determined by checking its offset and the next one, so valid data should
  // conform to these checks.
  //
  // Please note the use of `kOffsetAdjustment`. Since all offsets are
  // relative to "RELATIVE TO THE BYTE THAT PRECEDES THE OBJECT DATA" we must
  // account that.
  int maxOffset =
      dataSize - indexSizeIncludingOffsets + CFFTable.kOffsetAdjustment;
  if (maxOffset > 0xFFFFFFFF) maxOffset = 0xFFFFFFFF;

  switch (offsetSize) {
    case 1:
      for (int i = 1; i <= count; i++) {
        final int next = d[offsetArray + i];
        if (next < offset || next > maxOffset) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }
        offset = next;
      }

    case 2:
      for (int i = 1; i <= count; i++) {
        final int next = rdU16(d, offsetArray + i * 2);
        if (next < offset || next > maxOffset) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }
        offset = next;
      }

    case 3:
      for (int i = 1; i <= count; i++) {
        final int next = rdU24(d, offsetArray + i * 3);
        if (next < offset || next > maxOffset) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }
        offset = next;
      }

    case 4:
      for (int i = 1; i <= count; i++) {
        final int next = rdU32(d, offsetArray + i * 4);
        if (next < offset || next > maxOffset) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }
        offset = next;
      }
  }

  final int payload = offsetArray + offsetArraySize;
  final int payloadSize = offset - 1;

  indexOut.count = count;
  indexOut.headerSize = headerSize & 0xFF;
  indexOut.offsetSize = offsetSize & 0xFF;
  indexOut.payloadSize = payloadSize;
  indexOut.totalSize =
      (headerSize + offsetArraySize + payloadSize) & 0xFFFFFFFF;
  indexOut.offsets = offsetArray;
  indexOut.payload = payload;

  return BLResultCode.kSuccess;
}

// bl::OpenType::CFFImpl - DictEntry
// =================================

/// `DictEntry` - CFF dictionary entry.
final class DictEntry {
  static const int kValueCapacity = 48;

  int op = 0;
  int count = 0;
  int fpMask = 0;
  final Float64List values = Float64List(kValueCapacity);

  bool isFpValue(int index) => (fpMask & (1 << index)) != 0;
}

// bl::OpenType::CFFImpl - DictIterator
// ====================================

/// `DictIterator` - CFF dictionary iterator over `data[_dataPtr, _dataEnd)`.
final class DictIterator {
  Uint8List _data;
  int _dataPtr;
  int _dataEnd;
  final CFFFloatOut _floatOut = CFFFloatOut();

  DictIterator([Uint8List? data, int offset = 0, int size = 0])
      : _data = data ?? Uint8List(0),
        _dataPtr = offset,
        _dataEnd = offset + size;

  void reset(Uint8List data, int offset, int size) {
    _data = data;
    _dataPtr = offset;
    _dataEnd = offset + size;
  }

  bool get hasNext => _dataPtr != _dataEnd;

  /// `next()`.
  BLResult next(DictEntry entry) {
    assert(hasNext);

    final Uint8List d = _data;
    int i = 0;
    int op = 0;
    int fpMask = 0;

    for (;;) {
      int b0 = d[_dataPtr++];

      // Operators are encoded in range [0..21].
      if (b0 < 22) {
        // 12 is a special escape code to encode additional operators.
        if (b0 == CFFTable.kEscapeDictOp) {
          if (_dataPtr == _dataEnd) {
            return blMakeError(BLResultCode.kErrorFontCffInvalidData);
          }
          b0 = (b0 << 8) | d[_dataPtr++];
        }
        op = b0;
        break;
      } else {
        double v;

        if (b0 == 30) {
          final BLResult r = readFloat(d, _dataPtr, _dataEnd, _floatOut);
          if (r != BLResultCode.kSuccess) return r;

          v = _floatOut.value;
          fpMask |= 1 << i;
          _dataPtr += _floatOut.valueSizeInBytes;
        } else {
          int vInt = 0;
          if (b0 >= 32 && b0 <= 246) {
            vInt = b0 - 139;
          } else if (b0 >= 247 && b0 <= 254) {
            if (_dataPtr == _dataEnd) {
              return blMakeError(BLResultCode.kErrorFontCffInvalidData);
            }

            final int b1 = d[_dataPtr++];
            vInt = b0 <= 250
                ? (108 - 247 * 256) + (b0 * 256 + b1)
                : (251 * 256 - 108) - (b0 * 256 + b1);
          } else if (b0 == 28) {
            _dataPtr += 2;
            if (_dataPtr > _dataEnd) {
              return blMakeError(BLResultCode.kErrorFontCffInvalidData);
            }
            vInt = rdI16(d, _dataPtr - 2);
          } else if (b0 == 29) {
            _dataPtr += 4;
            if (_dataPtr > _dataEnd) {
              return blMakeError(BLResultCode.kErrorFontCffInvalidData);
            }
            vInt = rdI32(d, _dataPtr - 4);
          } else {
            // Byte values 22..27, 31, and 255 are reserved.
            return blMakeError(BLResultCode.kErrorFontCffInvalidData);
          }

          v = vInt.toDouble();
        }

        if (i == DictEntry.kValueCapacity - 1) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }

        entry.values[i++] = v;
      }
    }

    // Specification doesn't talk about entries that have no values.
    if (i == 0) return blMakeError(BLResultCode.kErrorFontCffInvalidData);

    entry.op = op;
    entry.count = i;
    entry.fpMask = fpMask;

    return BLResultCode.kSuccess;
  }
}

// bl::OpenType::CFFImpl - Constants
// =================================

// ADOBE uses a limit of 20 million instructions in their AVALON rasterizer,
// but it's not clear that it's because of font complexity or their
// PostScript support.
//
// It seems that this limit is too optimistic to be reached by any OpenType
// font. We use a different metric, a program size, which is referenced by
// `bytes_processed` counter in the decoder. This counter doesn't have to be
// advanced every time we process an opcode, instead, we advance it every
// time we enter a subroutine (or CharString program itself). If we reach
// `kCFFProgramLimit` the interpreter is terminated immediately.
const int _kCFFProgramLimit = 1000000;
const int _kCFFCallStackSize = 16;
const int _kCFFStorageSize = 32;

const int _kCFFValueStackSizeV1 = 48;

// We use `double` precision in our implementation, so this constant is used
// to convert a fixed-point.
const double _kCFFDoubleFromF16x16 = 1.0 / 65536.0;

// CSFlags.
const int _kCSFlagHasWidth = 0x01;
const int _kCSFlagPathOpen = 0x02;

// CSOpCode - we use the same notation as used by ADOBE specifications (see
// upstream for the stack notation of each operator).

// Core Operators / Escapes:
const int _kCSOpEscape = 0x000C;
const int _kCSOpPushI16 = 0x001C;
const int _kCSOpPushF16x16 = 0x00FF;

// Path Construction Operators:
const int _kCSOpRMoveTo = 0x0015;
const int _kCSOpHMoveTo = 0x0016;
const int _kCSOpVMoveTo = 0x0004;
const int _kCSOpRLineTo = 0x0005;
const int _kCSOpHLineTo = 0x0006;
const int _kCSOpVLineTo = 0x0007;

const int _kCSOpRRCurveTo = 0x0008;
const int _kCSOpVVCurveTo = 0x001A;
const int _kCSOpHHCurveTo = 0x001B;
const int _kCSOpVHCurveTo = 0x001E;
const int _kCSOpHVCurveTo = 0x001F;
const int _kCSOpRCurveLine = 0x0018;
const int _kCSOpRLineCurve = 0x0019;

const int _kCSOpFlex = 0x0C23;
const int _kCSOpFlex1 = 0x0C25;
const int _kCSOpHFlex = 0x0C22;
const int _kCSOpHFlex1 = 0x0C24;

// Hint Operators:
const int _kCSOpHStem = 0x0001;
const int _kCSOpVStem = 0x0003;
const int _kCSOpHStemHM = 0x0012;
const int _kCSOpVStemHM = 0x0017;
const int _kCSOpHintMask = 0x0013;
const int _kCSOpCntrMask = 0x0014;

// Variation Data Operators:
const int _kCSOpVSIndex = 0x000F;
const int _kCSOpBlend = 0x0010;

// Control Flow Operators:
const int _kCSOpCallLSubR = 0x000A;
const int _kCSOpCallGSubR = 0x001D;
const int _kCSOpReturn = 0x000B;
const int _kCSOpEndChar = 0x000E;

// Conditional & Arithmetic Operators (CFFv1 only!):
const int _kCSOpAnd = 0x0C03;
const int _kCSOpOr = 0x0C04;
const int _kCSOpEq = 0x0C0F;
const int _kCSOpIfElse = 0x0C16;
const int _kCSOpNot = 0x0C05;
const int _kCSOpNeg = 0x0C0E;
const int _kCSOpAbs = 0x0C09;
const int _kCSOpSqrt = 0x0C1A;
const int _kCSOpAdd = 0x0C0A;
const int _kCSOpSub = 0x0C0B;
const int _kCSOpMul = 0x0C18;
const int _kCSOpDiv = 0x0C0C;
const int _kCSOpRandom = 0x0C17;
const int _kCSOpDup = 0x0C1B;
const int _kCSOpDrop = 0x0C12;
const int _kCSOpExch = 0x0C1C;
const int _kCSOpIndex = 0x0C1D;
const int _kCSOpRoll = 0x0C1E;

// Storage Operators (CFFv1 only!):
const int _kCSOpPut = 0x0C14;
const int _kCSOpGet = 0x0C15;

// Escaped operators without the escape byte (`kCSOp... & 0xFFu`).
const int _kCSOpEscFlex = _kCSOpFlex & 0xFF;
const int _kCSOpEscFlex1 = _kCSOpFlex1 & 0xFF;
const int _kCSOpEscHFlex = _kCSOpHFlex & 0xFF;
const int _kCSOpEscHFlex1 = _kCSOpHFlex1 & 0xFF;
const int _kCSOpEscAnd = _kCSOpAnd & 0xFF;
const int _kCSOpEscOr = _kCSOpOr & 0xFF;
const int _kCSOpEscEq = _kCSOpEq & 0xFF;
const int _kCSOpEscIfElse = _kCSOpIfElse & 0xFF;
const int _kCSOpEscNot = _kCSOpNot & 0xFF;
const int _kCSOpEscNeg = _kCSOpNeg & 0xFF;
const int _kCSOpEscAbs = _kCSOpAbs & 0xFF;
const int _kCSOpEscSqrt = _kCSOpSqrt & 0xFF;
const int _kCSOpEscAdd = _kCSOpAdd & 0xFF;
const int _kCSOpEscSub = _kCSOpSub & 0xFF;
const int _kCSOpEscMul = _kCSOpMul & 0xFF;
const int _kCSOpEscDiv = _kCSOpDiv & 0xFF;
const int _kCSOpEscRandom = _kCSOpRandom & 0xFF;
const int _kCSOpEscDup = _kCSOpDup & 0xFF;
const int _kCSOpEscDrop = _kCSOpDrop & 0xFF;
const int _kCSOpEscExch = _kCSOpExch & 0xFF;
const int _kCSOpEscIndex = _kCSOpIndex & 0xFF;
const int _kCSOpEscRoll = _kCSOpRoll & 0xFF;
const int _kCSOpEscPut = _kCSOpPut & 0xFF;
const int _kCSOpEscGet = _kCSOpGet & 0xFF;

// bl::OpenType::CFFImpl - ExecutionFeaturesInfo
// =============================================

/// `ExecutionFeaturesInfo` - describes features that can be used during
/// execution and their requirements.
///
/// There are two versions of `ExecutionFeaturesInfo` selected at runtime
/// based on the font - either CFF or CFF2. Both CFF and CFF2 specifications
/// state that unsupported operators should be skipped and value stack
/// cleared. This is implemented by assigning `kUnknown` to all operators that
/// are unsupported.
final class _ExecutionFeaturesInfo {
  static const int kBaseOpCount = 32;
  static const int kEscapedOpCount = 48;
  static const int kUnknown = 0xFFFF;

  /// Stack size required to process a base operator.
  final Uint16List baseOpStackSize;

  /// Stack size required to process an escaped operator.
  final Uint16List escapedOpStackSize;

  _ExecutionFeaturesInfo(int v)
      : baseOpStackSize = Uint16List.fromList(List<int>.generate(
            kBaseOpCount, (int op) => _opStackSize(op, 0x0000, v))),
        escapedOpStackSize = Uint16List.fromList(List<int>.generate(
            kEscapedOpCount, (int op) => _opStackSize(op, 0x0C00, v)));
}

/// `ExecutionFeaturesInfoOpStackSizeGen<Escape, V>::value()`.
int _opStackSize(int op, int escape, int v) {
  final int o = op | escape;

  if (o == _kCSOpEscape) return 0;
  if (o == _kCSOpPushI16) return 0;

  if (o == _kCSOpRMoveTo) return 2;
  if (o == _kCSOpHMoveTo) return 1;
  if (o == _kCSOpVMoveTo) return 1;
  if (o == _kCSOpRLineTo) return 2;
  if (o == _kCSOpHLineTo) return 1;
  if (o == _kCSOpVLineTo) return 1;
  if (o == _kCSOpRRCurveTo) return 6;
  if (o == _kCSOpHHCurveTo) return 4;
  if (o == _kCSOpVVCurveTo) return 4;
  if (o == _kCSOpVHCurveTo) return 4;
  if (o == _kCSOpHVCurveTo) return 4;
  if (o == _kCSOpRCurveLine) return 8;
  if (o == _kCSOpRLineCurve) return 8;

  if (o == _kCSOpFlex) return 13;
  if (o == _kCSOpFlex1) return 11;
  if (o == _kCSOpHFlex) return 7;
  if (o == _kCSOpHFlex1) return 9;

  if (o == _kCSOpHStem) return 2;
  if (o == _kCSOpVStem) return 2;
  if (o == _kCSOpHStemHM) return 2;
  if (o == _kCSOpVStemHM) return 2;
  if (o == _kCSOpHintMask) return 0;
  if (o == _kCSOpCntrMask) return 0;

  if (o == _kCSOpCallLSubR) return 1;
  if (o == _kCSOpCallGSubR) return 1;
  if (o == _kCSOpReturn && v == 1) return 0;
  if (o == _kCSOpEndChar && v == 1) return 0;

  if (o == _kCSOpVSIndex && v == 2) return 1;
  if (o == _kCSOpBlend && v == 2) return 1;

  if (o == _kCSOpAnd && v == 1) return 2;
  if (o == _kCSOpOr && v == 1) return 2;
  if (o == _kCSOpEq && v == 1) return 2;
  if (o == _kCSOpIfElse && v == 1) return 4;
  if (o == _kCSOpNot && v == 1) return 1;
  if (o == _kCSOpNeg && v == 1) return 1;
  if (o == _kCSOpAbs && v == 1) return 1;
  if (o == _kCSOpSqrt && v == 1) return 1;
  if (o == _kCSOpAdd && v == 1) return 2;
  if (o == _kCSOpSub && v == 1) return 2;
  if (o == _kCSOpMul && v == 1) return 2;
  if (o == _kCSOpDiv && v == 1) return 2;
  if (o == _kCSOpRandom && v == 1) return 0;
  if (o == _kCSOpDup && v == 1) return 1;
  if (o == _kCSOpDrop && v == 1) return 1;
  if (o == _kCSOpExch && v == 1) return 2;
  if (o == _kCSOpIndex && v == 1) return 2;
  if (o == _kCSOpRoll && v == 1) return 2;
  if (o == _kCSOpPut && v == 1) return 2;
  if (o == _kCSOpGet && v == 1) return 1;

  return _ExecutionFeaturesInfo.kUnknown;
}

/// `execution_features_info[2]` - CFFv1 [Index #0], CFFv2 [Index #1].
final List<_ExecutionFeaturesInfo> _executionFeaturesInfo =
    <_ExecutionFeaturesInfo>[
  _ExecutionFeaturesInfo(1),
  _ExecutionFeaturesInfo(2)
];

// bl::OpenType::CFFImpl - Interpreter
// ===================================

/// `find_glyph_in_range3()` - returns the FD or -1 if not found.
int _findGlyphInRange3(Uint8List d, int glyphId, int ranges, int nRanges) {
  const int kRangeSize = 3;
  for (int i = nRanges; i != 0; i >>= 1) {
    final int half = ranges + (i >> 1) * kRangeSize;

    // Read either the next Range3[] record or sentinel.
    final int gEnd = rdU16(d, half + kRangeSize);

    if (glyphId >= gEnd) {
      ranges = half + kRangeSize;
      i--;
      continue;
    }

    final int gStart = rdU16(d, half);
    if (glyphId < gStart) continue;

    return d[half + 2]; // Read `Range3::fd`.
  }

  return -1;
}

/// The glyph outlines consumer used by the interpreter (upstream's
/// `Consumer` template parameter).
abstract base class _Consumer {
  BLResult begin(int n);
  BLResult ensure(int n);
  void done();
  void moveTo(double x0, double y0);
  void lineTo(double x1, double y1);
  void cubicTo(
      double x1, double y1, double x2, double y2, double x3, double y3);
  void close();
}

// Execution state (call stack) - `ExecutionState c_buf[kCFFCallStackSize + 1]`.
final Int32List _cBufPtr = Int32List(_kCFFCallStackSize + 1);
final Int32List _cBufEnd = Int32List(_kCFFCallStackSize + 1);

// Value stack - `double v_buf[kCFFValueStackSizeV1 + 1]`.
final Float64List _vBuf = Float64List(_kCFFValueStackSizeV1 + 1);

// Storage (get/put) - `double s_buf[kCFFStorageSize + 1]`.
final Float64List _sBuf = Float64List(_kCFFStorageSize + 1);

/// `int32_t(double)` (out of range is UB upstream; the port gives
/// `INT_MIN` like x86's `cvttsd2si`).
@pragma('vm:prefer-inline')
int _i32(double v) => Math.truncToInt(v);

BLResult _invalidData(_Consumer consumer) {
  consumer.done();
  return blMakeError(BLResultCode.kErrorFontCffInvalidData);
}

/// `get_glyph_outlines_t<Consumer>()`.
BLResult _getGlyphOutlinesT(OTFaceImpl otFaceImpl, int glyphId,
    BLMatrix2D transform, _Consumer consumer) {
  // Prepare for Execution
  // ---------------------

  int ip = 0; // Pointer in the instruction array.
  int ipEnd = 0; // End of the instruction array.

  final Int32List cBufPtr = _cBufPtr; // Call stack.
  final Int32List cBufEnd = _cBufEnd;
  final Float64List vBuf = _vBuf; // Value stack.

  int cIdx = 0; // Call stack index.
  int vIdx = 0; // Value stack index.

  final Float64List sBuf = _sBuf; // Storage (get/put).
  int sMsk = 0; // Mask that contains which indexes in `sBuf` are used.
  // Only the last item is set to zero, used for out-of-range expressions.
  sBuf[_kCFFStorageSize] = 0.0;

  int bytesProcessed = 0; // Bytes processed, increasing counter.
  // Number of bits required by 'HintMask' and 'CntrMask' operators.
  int hintBitCount = 0;
  int executionFlags = 0; // Execution status flags.
  // Minimum operands the current opcode requires (updated per opcode).
  int vMinOperands = 0;

  double px = transform.m20; // Current X coordinate.
  double py = transform.m21; // Current Y coordinate.

  final CFFData cffInfo = otFaceImpl.cff;
  final Uint8List data = cffInfo.table.data;
  final int cffData = cffInfo.table.offset;

  // Execution features describe either CFFv1 or CFFv2 environment. It
  // contains minimum operand count for each opcode (or operator) and some
  // other data. NOTE: Upstream always uses the CFFv1 table (index 0).
  final _ExecutionFeaturesInfo executionFeatures = _executionFeaturesInfo[0];
  final Uint16List baseOpStackSize = executionFeatures.baseOpStackSize;
  final Uint16List escapedOpStackSize = executionFeatures.escapedOpStackSize;

  // This is used to perform a function (subroutine) call. Initially we set it
  // to the charstring referenced by the `glyphId`. Later, when we process a
  // function call opcode it would be changed to either GSubR or LSubR index.
  IndexData subrIndex = cffInfo.index[CFFData.kIndexCharString];
  int subrId = glyphId;

  // We really want to report a correct error when we face an invalid
  // glyphId, this is the only difference between handling a function call
  // and handling the initial CharString program.
  if (glyphId >= subrIndex.entryCount) {
    return blMakeError(BLResultCode.kErrorInvalidGlyph);
  }

  // LSubR index that will be used by CallLSubR operator. CID fonts provide
  // multiple indexes that can be used based on `glyphId`.
  IndexData localSubrIndex = cffInfo.index[CFFData.kIndexLSubR];
  if (cffInfo.fdSelectOffset != 0) {
    // We are not interested in format byte, we already know the format.
    final int fdSelectOffset = cffInfo.fdSelectOffset + 1;

    final int fdData = cffData + fdSelectOffset;
    final int fdDataSize = cffInfo.table.size - fdSelectOffset;

    // There are only two formats - 0 and 3.
    int fd = -1;
    if (cffInfo.fdSelectFormat == 0) {
      // Format 0:
      //   UInt8 format;
      //   UInt8 fds[n_glyphs];
      if (glyphId < fdDataSize) fd = data[fdData + glyphId];
    } else {
      // Format 3:
      //   UInt8 format;
      //   UInt16 n_ranges;
      //   struct Range3 {
      //     UInt16 first;
      //     UInt8 id;
      //   } ranges[n_ranges];
      //   UInt16 sentinel;
      if (fdDataSize >= 2) {
        final int nRanges = rdU16(data, fdData);
        if (fdDataSize >= 2 + nRanges * 3 + 2) {
          fd = _findGlyphInRange3(data, glyphId, fdData + 2, nRanges);
        }
      }
    }

    if (fd >= 0 && fd < otFaceImpl.cffFDSubrIndexes.length) {
      localSubrIndex = otFaceImpl.cffFDSubrIndexes[fd];
    }
  }

  // Compiler can better optimize the transform if it knows that it won't be
  // changed outside of this function (`Matrix2x2`).
  final double m00 = transform.m00;
  final double m01 = transform.m01;
  final double m10 = transform.m10;
  final double m11 = transform.m11;

  // Program | SubR - Init
  // ---------------------

  BLResult r = consumer.begin(64);
  if (r != BLResultCode.kSuccess) return r;

  onSubRCall:
  for (;;) {
    {
      final int offsetSize = subrIndex.offsetSize;
      final int payloadSize = subrIndex.payloadSize;

      ip = cffData + subrIndex.dataRange.offset;

      final int oArrayPtr = ip + subrIndex.offsetsOffset + subrId * offsetSize;
      int o0 = _readOffset(data, oArrayPtr, offsetSize);
      int o1 = _readOffset(data, oArrayPtr + offsetSize, offsetSize);

      ip += subrIndex.payloadOffset;
      ipEnd = ip;

      o0 = (o0 - CFFTable.kOffsetAdjustment) & 0xFFFFFFFF;
      o1 = (o1 - CFFTable.kOffsetAdjustment) & 0xFFFFFFFF;

      if (o0 >= o1 || o1 > payloadSize) {
        return blMakeError(BLResultCode.kErrorInvalidData);
      }

      ip += o0;
      ipEnd += o1;

      final int programSize = o1 - o0;
      if (_kCFFProgramLimit - bytesProcessed < programSize) {
        return blMakeError(BLResultCode.kErrorFontProgramTerminated);
      }
      bytesProcessed += programSize;
    }

    // Program | SubR - Execute
    // ------------------------

    for (;;) {
      // Current opcode read from `ip`.
      int b0;

      if (ip >= ipEnd) {
        // CFF vs CFF2 diverged a bit. CFF2 doesn't require 'Return' and
        // 'EndChar' operators and made them implicit. When we reach the end
        // of the current subroutine then a 'Return' is implied, similarly
        // when we reach the end of the current CharString 'EndChar' is
        // implied as well.
        if (cIdx > 0) {
          // OnReturn:
          cIdx--;
          ip = cBufPtr[cIdx];
          ipEnd = cBufEnd[cIdx];
          continue;
        }
        break onSubRCall;
      }

      // Read the opcode byte.
      b0 = data[ip++];

      if (b0 >= 32) {
        if (++vIdx > _kCFFValueStackSizeV1) return _invalidData(consumer);

        // Push Number (Small)
        // -------------------

        if (ip < ipEnd) {
          if (b0 <= 246) {
            // Number in range [-107..107].
            vBuf[vIdx - 1] = (b0 - 139).toDouble();

            // There is a big chance that there would be another number. If
            // it's true then this acts as 2x unrolled push. If not then we
            // perform a direct jump to handle the operator as we would have
            // done anyway.
            b0 = data[ip++];
            if (b0 >= 32) {
              if (++vIdx > _kCFFValueStackSizeV1) {
                return _invalidData(consumer);
              }

              if (b0 <= 246) {
                vBuf[vIdx - 1] = (b0 - 139).toDouble();
                continue;
              }

              if (ip == ipEnd) return _invalidData(consumer);

              if (b0 <= 254) {
                // Number in range [-1131..-108] or [108..1131].
                final int b1 = data[ip++];
                final int v = b0 <= 250
                    ? (108 - 247 * 256) + (b0 * 256 + b1)
                    : (251 * 256 - 108) - (b0 * 256 + b1);
                vBuf[vIdx - 1] = v.toDouble();
              } else {
                // Number encoded as 16x16 fixed-point.
                assert(b0 == _kCSOpPushF16x16);

                ip += 4;
                if (ip > ipEnd) return _invalidData(consumer);

                final int v = rdI32(data, ip - 4);
                vBuf[vIdx - 1] = v.toDouble() * _kCFFDoubleFromF16x16;
              }
              continue;
            }
            // goto OnOperator (b0 < 32).
          } else {
            if (b0 <= 254) {
              // Number in range [-1131..-108] or [108..1131].
              final int b1 = data[ip++];
              final int v = b0 <= 250
                  ? (108 - 247 * 256) + (b0 * 256 + b1)
                  : (251 * 256 - 108) - (b0 * 256 + b1);
              vBuf[vIdx - 1] = v.toDouble();
            } else {
              // Number encoded as 16x16 fixed-point.
              assert(b0 == _kCSOpPushF16x16);

              ip += 4;
              if (ip > ipEnd) return _invalidData(consumer);

              final int v = rdI32(data, ip - 4);
              vBuf[vIdx - 1] = v.toDouble() * _kCFFDoubleFromF16x16;
            }
            continue;
          }
        } else {
          // If this is the end of the program the number must be in range
          // [-107..107].
          if (b0 > 246) return _invalidData(consumer);

          // Number in range [-107..107].
          vBuf[vIdx - 1] = (b0 - 139).toDouble();
          continue;
        }
      }

      // OnOperator:
      vMinOperands = baseOpStackSize[b0];
      if (vIdx < vMinOperands) {
        // If this is not an unknown operand it would mean that we have less
        // values on stack than the operator requires. That's an error in CS.
        if (vMinOperands != _ExecutionFeaturesInfo.kUnknown) {
          return _invalidData(consumer);
        }

        // Unknown operators should clear the stack and act as NOPs.
        vIdx = 0;
        continue;
      }

      switch (b0) {
        // Push Number (2's Complement Int16)
        // ----------------------------------

        case _kCSOpPushI16:
          ip += 2;
          if (ip > ipEnd || ++vIdx > _kCFFValueStackSizeV1) {
            return _invalidData(consumer);
          }

          vBuf[vIdx - 1] = rdI16(data, ip - 2).toDouble();
          continue;

        // MoveTo
        // ------

        // |- dx1 dy1 rmoveto (21) |-
        case _kCSOpRMoveTo:
          r = consumer.ensure(2);
          if (r != BLResultCode.kSuccess) return r;

          if ((executionFlags & _kCSFlagPathOpen) != 0) consumer.close();

          px += vBuf[vIdx - 2] * m00 + vBuf[vIdx - 1] * m10;
          py += vBuf[vIdx - 2] * m01 + vBuf[vIdx - 1] * m11;
          consumer.moveTo(px, py);

          vIdx = 0;
          executionFlags |= _kCSFlagHasWidth | _kCSFlagPathOpen;
          continue;

        // |- dx1 hmoveto (22) |-
        case _kCSOpHMoveTo:
          r = consumer.ensure(2);
          if (r != BLResultCode.kSuccess) return r;

          if ((executionFlags & _kCSFlagPathOpen) != 0) consumer.close();

          px += vBuf[vIdx - 1] * m00;
          py += vBuf[vIdx - 1] * m01;
          consumer.moveTo(px, py);

          vIdx = 0;
          executionFlags |= _kCSFlagHasWidth | _kCSFlagPathOpen;
          continue;

        // |- dy1 vmoveto (4) |-
        case _kCSOpVMoveTo:
          r = consumer.ensure(2);
          if (r != BLResultCode.kSuccess) return r;

          if ((executionFlags & _kCSFlagPathOpen) != 0) consumer.close();

          px += vBuf[vIdx - 1] * m10;
          py += vBuf[vIdx - 1] * m11;
          consumer.moveTo(px, py);

          vIdx = 0;
          executionFlags |= _kCSFlagHasWidth | _kCSFlagPathOpen;
          continue;

        // LineTo
        // ------

        // |- {dxa dya}+ rlineto (5) |-
        case _kCSOpRLineTo:
          r = consumer.ensure((vIdx + 1) ~/ 2);
          if (r != BLResultCode.kSuccess) return r;

          // NOTE: The specification talks about a pair of numbers, however,
          // other implementations like FreeType allow odd number of
          // arguments implicitly adding zero as the last one argument
          // missing... It's a specification violation that we follow for
          // compatibility reasons.
          int i = 0;
          while ((i += 2) <= vIdx) {
            px += vBuf[i - 2] * m00 + vBuf[i - 1] * m10;
            py += vBuf[i - 2] * m01 + vBuf[i - 1] * m11;
            consumer.lineTo(px, py);
          }

          if ((vIdx & 1) != 0) {
            px += vBuf[vIdx - 1] * m00;
            py += vBuf[vIdx - 1] * m01;
            consumer.lineTo(px, py);
          }

          vIdx = 0;
          continue;

        // |- dx1 {dya dxb}* hlineto (6) |- or |- {dxa dyb}+ hlineto (6) |-
        // |- dy1 {dxa dyb}* vlineto (7) |- or |- {dya dxb}+ vlineto (7) |-
        case _kCSOpHLineTo:
        case _kCSOpVLineTo:
          r = consumer.ensure(vIdx);
          if (r != BLResultCode.kSuccess) return r;

          int i = 0;
          bool onVLineTo = b0 == _kCSOpVLineTo;

          for (;;) {
            if (!onVLineTo) {
              px += vBuf[i] * m00;
              py += vBuf[i] * m01;
              consumer.lineTo(px, py);

              if (++i >= vIdx) break;
            }
            onVLineTo = false;

            px += vBuf[i] * m10;
            py += vBuf[i] * m11;
            consumer.lineTo(px, py);

            if (++i >= vIdx) break;
          }

          vIdx = 0;
          continue;

        // CurveTo
        // -------

        // |- {dxa dya dxb dyb dxc dyc}+ rrcurveto (8) |-
        case _kCSOpRRCurveTo:
          r = consumer.ensure(vIdx ~/ 2);
          if (r != BLResultCode.kSuccess) return r;

          int i = 0;
          double x1, y1, x2, y2;

          while ((i += 6) <= vIdx) {
            x1 = px + (vBuf[i - 6] * m00 + vBuf[i - 5] * m10);
            y1 = py + (vBuf[i - 6] * m01 + vBuf[i - 5] * m11);
            x2 = x1 + (vBuf[i - 4] * m00 + vBuf[i - 3] * m10);
            y2 = y1 + (vBuf[i - 4] * m01 + vBuf[i - 3] * m11);
            px = x2 + (vBuf[i - 2] * m00 + vBuf[i - 1] * m10);
            py = y2 + (vBuf[i - 2] * m01 + vBuf[i - 1] * m11);
            consumer.cubicTo(x1, y1, x2, y2, px, py);
          }

          vIdx = 0;
          continue;

        // |- dy1 dx2 dy2 dx3 {dxa dxb dyb dyc dyd dxe dye dxf}* dyf? vhcurveto (30) |-
        // |- dx1 dx2 dy2 dy3 {dya dxb dyb dxc dxd dxe dye dyf}* dxf? hvcurveto (31) |-
        case _kCSOpVHCurveTo:
        case _kCSOpHVCurveTo:
          r = consumer.ensure(vIdx);
          if (r != BLResultCode.kSuccess) return r;

          int i = 0;
          double x1, y1, x2, y2;
          bool onVHCurveTo = b0 == _kCSOpVHCurveTo;

          for (;;) {
            if (!onVHCurveTo) {
              if ((i += 4) > vIdx) break;

              x1 = px + vBuf[i - 4] * m00;
              y1 = py + vBuf[i - 4] * m01;
              x2 = x1 + (vBuf[i - 3] * m00 + vBuf[i - 2] * m10);
              y2 = y1 + (vBuf[i - 3] * m01 + vBuf[i - 2] * m11);
              px = x2 + vBuf[i - 1] * m10;
              py = y2 + vBuf[i - 1] * m11;

              if (vIdx - i == 1) {
                px += vBuf[i] * m00;
                py += vBuf[i] * m01;
              }
              consumer.cubicTo(x1, y1, x2, y2, px, py);
            }
            onVHCurveTo = false;

            if ((i += 4) > vIdx) break;

            x1 = px + vBuf[i - 4] * m10;
            y1 = py + vBuf[i - 4] * m11;
            x2 = x1 + (vBuf[i - 3] * m00 + vBuf[i - 2] * m10);
            y2 = y1 + (vBuf[i - 3] * m01 + vBuf[i - 2] * m11);
            px = x2 + vBuf[i - 1] * m00;
            py = y2 + vBuf[i - 1] * m01;

            if (vIdx - i == 1) {
              px += vBuf[i] * m10;
              py += vBuf[i] * m11;
            }
            consumer.cubicTo(x1, y1, x2, y2, px, py);
          }

          vIdx = 0;
          continue;

        // |- dy1? {dxa dxb dyb dxc}+ hhcurveto (27) |-
        case _kCSOpHHCurveTo:
          r = consumer.ensure(vIdx);
          if (r != BLResultCode.kSuccess) return r;

          int i = 0;
          double x1, y1, x2, y2;

          // Odd argument case.
          if ((vIdx & 0x1) != 0) {
            px += vBuf[i] * m10;
            py += vBuf[i] * m11;
            i++;
          }

          while ((i += 4) <= vIdx) {
            x1 = px + vBuf[i - 4] * m00;
            y1 = py + vBuf[i - 4] * m01;
            x2 = x1 + (vBuf[i - 3] * m00 + vBuf[i - 2] * m10);
            y2 = y1 + (vBuf[i - 3] * m01 + vBuf[i - 2] * m11);
            px = x2 + vBuf[i - 1] * m00;
            py = y2 + vBuf[i - 1] * m01;
            consumer.cubicTo(x1, y1, x2, y2, px, py);
          }

          vIdx = 0;
          continue;

        // |- dx1? {dya dxb dyb dyc}+ vvcurveto (26) |-
        case _kCSOpVVCurveTo:
          r = consumer.ensure(vIdx);
          if (r != BLResultCode.kSuccess) return r;

          int i = 0;
          double x1, y1, x2, y2;

          // Odd argument case.
          if ((vIdx & 0x1) != 0) {
            px += vBuf[i] * m00;
            py += vBuf[i] * m01;
            i++;
          }

          while ((i += 4) <= vIdx) {
            x1 = px + vBuf[i - 4] * m10;
            y1 = py + vBuf[i - 4] * m11;
            x2 = x1 + (vBuf[i - 3] * m00 + vBuf[i - 2] * m10);
            y2 = y1 + (vBuf[i - 3] * m01 + vBuf[i - 2] * m11);
            px = x2 + vBuf[i - 1] * m10;
            py = y2 + vBuf[i - 1] * m11;
            consumer.cubicTo(x1, y1, x2, y2, px, py);
          }

          vIdx = 0;
          continue;

        // |- {dxa dya dxb dyb dxc dyc}+ dxd dyd rcurveline (24) |-
        case _kCSOpRCurveLine:
          r = consumer.ensure(vIdx ~/ 2);
          if (r != BLResultCode.kSuccess) return r;

          int i = 0;
          double x1, y1, x2, y2;

          vIdx -= 2;
          while ((i += 6) <= vIdx) {
            x1 = px + (vBuf[i - 6] * m00 + vBuf[i - 5] * m10);
            y1 = py + (vBuf[i - 6] * m01 + vBuf[i - 5] * m11);
            x2 = x1 + (vBuf[i - 4] * m00 + vBuf[i - 3] * m10);
            y2 = y1 + (vBuf[i - 4] * m01 + vBuf[i - 3] * m11);
            px = x2 + (vBuf[i - 2] * m00 + vBuf[i - 1] * m10);
            py = y2 + (vBuf[i - 2] * m01 + vBuf[i - 1] * m11);
            consumer.cubicTo(x1, y1, x2, y2, px, py);
          }

          px += vBuf[vIdx + 0] * m00 + vBuf[vIdx + 1] * m10;
          py += vBuf[vIdx + 0] * m01 + vBuf[vIdx + 1] * m11;
          consumer.lineTo(px, py);

          vIdx = 0;
          continue;

        // |- {dxa dya}+ dxb dyb dxc dyc dxd dyd rlinecurve (25) |-
        case _kCSOpRLineCurve:
          r = consumer.ensure(vIdx ~/ 2);
          if (r != BLResultCode.kSuccess) return r;

          int i = 0;
          double x1, y1, x2, y2;

          vIdx -= 6;
          while ((i += 2) <= vIdx) {
            px += vBuf[i - 2] * m00 + vBuf[i - 1] * m10;
            py += vBuf[i - 2] * m01 + vBuf[i - 1] * m11;
            consumer.lineTo(px, py);
          }

          x1 = px + (vBuf[vIdx + 0] * m00 + vBuf[vIdx + 1] * m10);
          y1 = py + (vBuf[vIdx + 0] * m01 + vBuf[vIdx + 1] * m11);
          x2 = x1 + (vBuf[vIdx + 2] * m00 + vBuf[vIdx + 3] * m10);
          y2 = y1 + (vBuf[vIdx + 2] * m01 + vBuf[vIdx + 3] * m11);
          px = x2 + (vBuf[vIdx + 4] * m00 + vBuf[vIdx + 5] * m10);
          py = y2 + (vBuf[vIdx + 4] * m01 + vBuf[vIdx + 5] * m11);
          consumer.cubicTo(x1, y1, x2, y2, px, py);

          vIdx = 0;
          continue;

        // Hints
        // -----

        // |- y dy {dya dyb}* hstem   (1)  |-
        // |- x dx {dxa dxb}* vstem   (3)  |-
        // |- y dy {dya dyb}* hstemhm (18) |-
        // |- x dx {dxa dxb}* vstemhm (23) |-
        case _kCSOpHStem:
        case _kCSOpVStem:
        case _kCSOpHStemHM:
        case _kCSOpVStemHM:
          hintBitCount += vIdx ~/ 2;

          vIdx = 0;
          continue;

        // |- hintmask (19) mask |-
        // |- cntrmask (20) mask |-
        case _kCSOpHintMask:
        case _kCSOpCntrMask:
          // Acts as an implicit VSTEM.
          hintBitCount += vIdx ~/ 2;

          final int hintByteSize = (hintBitCount + 7) ~/ 8;
          if (ipEnd - ip < hintByteSize) return _invalidData(consumer);

          // TODO: [OpenType] CFF HINTING: These bits are ignored atm.
          ip += hintByteSize;

          vIdx = 0;
          executionFlags |= _kCSFlagHasWidth;
          continue;

        // Variation Data Operators
        // ------------------------

        // |- ivs vsindex (15) |-
        case _kCSOpVSIndex:
          // TODO: [OpenType] CFF VARIATIONS
          vIdx = 0;
          continue;

        // in(0)...in(N-1), d(0,0)...d(K-1,0), ... N blend (16) out(0)...(N-1)
        case _kCSOpBlend:
          // TODO: [OpenType] CFF VARIATIONS
          vIdx = 0;
          continue;

        // Control Flow
        // ------------

        // lsubr# calllsubr (10) -
        case _kCSOpCallLSubR:
          cBufPtr[cIdx] = ip;
          cBufEnd[cIdx] = ipEnd;
          if (++cIdx >= _kCFFCallStackSize) return _invalidData(consumer);

          subrIndex = localSubrIndex;
          subrId = (_i32(vBuf[--vIdx]) + subrIndex.bias) & 0xFFFFFFFF;

          if (subrId < subrIndex.entryCount) continue onSubRCall;

          return _invalidData(consumer);

        // gsubr# callgsubr (29) -
        case _kCSOpCallGSubR:
          cBufPtr[cIdx] = ip;
          cBufEnd[cIdx] = ipEnd;
          if (++cIdx >= _kCFFCallStackSize) return _invalidData(consumer);

          subrIndex = cffInfo.index[CFFData.kIndexGSubR];
          subrId = (_i32(vBuf[--vIdx]) + subrIndex.bias) & 0xFFFFFFFF;

          if (subrId < subrIndex.entryCount) continue onSubRCall;

          return _invalidData(consumer);

        // return (11)
        case _kCSOpReturn:
          if (cIdx == 0) return _invalidData(consumer);

          // OnReturn:
          cIdx--;
          ip = cBufPtr[cIdx];
          ipEnd = cBufEnd[cIdx];
          continue;

        // endchar (14)
        case _kCSOpEndChar:
          break onSubRCall;

        // Escaped Operators
        // -----------------

        case _kCSOpEscape:
          if (ip >= ipEnd) return _invalidData(consumer);
          b0 = data[ip++];

          if (b0 >= _ExecutionFeaturesInfo.kEscapedOpCount) {
            // Unknown operators should clear the stack and act as NOPs.
            vIdx = 0;
            continue;
          }

          vMinOperands = escapedOpStackSize[b0];
          if (vIdx < vMinOperands) {
            // If this is not an unknown operand it would mean that we have
            // less values on stack than the operator requires. That's an
            // error in CS.
            if (vMinOperands != _ExecutionFeaturesInfo.kUnknown) {
              return _invalidData(consumer);
            }

            // Unknown operators should clear the stack and act as NOPs.
            vIdx = 0;
            continue;
          }

          // NOTE: CSOpCode enumeration uses escaped values, what we have in
          // `b0` is an unescaped value.
          switch (b0) {
            // |- dx1 dy1 dx2 dy2 dx3 dy3 dx4 dy4 dx5 dy5 dx6 dy6 fd flex (12 35) |-
            case _kCSOpEscFlex:
              double x1, y1, x2, y2;
              r = consumer.ensure(6);
              if (r != BLResultCode.kSuccess) return r;

              x1 = px + (vBuf[0] * m00 + vBuf[1] * m10);
              y1 = py + (vBuf[0] * m01 + vBuf[1] * m11);
              x2 = x1 + (vBuf[2] * m00 + vBuf[3] * m10);
              y2 = y1 + (vBuf[2] * m01 + vBuf[3] * m11);
              px = x2 + (vBuf[4] * m00 + vBuf[5] * m10);
              py = y2 + (vBuf[4] * m01 + vBuf[5] * m11);
              consumer.cubicTo(x1, y1, x2, y2, px, py);

              x1 = px + (vBuf[6] * m00 + vBuf[7] * m10);
              y1 = py + (vBuf[6] * m01 + vBuf[7] * m11);
              x2 = x1 + (vBuf[8] * m00 + vBuf[9] * m10);
              y2 = y1 + (vBuf[8] * m01 + vBuf[9] * m11);
              px = x2 + (vBuf[10] * m00 + vBuf[11] * m10);
              py = y2 + (vBuf[10] * m01 + vBuf[11] * m11);
              consumer.cubicTo(x1, y1, x2, y2, px, py);

              vIdx = 0;
              continue;

            // |- dx1 dy1 dx2 dy2 dx3 dy3 dx4 dy4 dx5 dy5 d6 flex1 (12 37) |-
            case _kCSOpEscFlex1:
              double x1, y1, x2, y2, x3, y3, x4, y4, x5, y5;
              r = consumer.ensure(6);
              if (r != BLResultCode.kSuccess) return r;

              x1 = px + (vBuf[0] * m00 + vBuf[1] * m10);
              y1 = py + (vBuf[0] * m01 + vBuf[1] * m11);
              x2 = x1 + (vBuf[2] * m00 + vBuf[3] * m10);
              y2 = y1 + (vBuf[2] * m01 + vBuf[3] * m11);
              x3 = x2 + (vBuf[4] * m00 + vBuf[5] * m10);
              y3 = y2 + (vBuf[4] * m01 + vBuf[5] * m11);
              consumer.cubicTo(x1, y1, x2, y2, x3, y3);

              x4 = x3 + (vBuf[6] * m00 + vBuf[7] * m10);
              y4 = y3 + (vBuf[6] * m01 + vBuf[7] * m11);
              x5 = x4 + (vBuf[8] * m00 + vBuf[9] * m10);
              y5 = y4 + (vBuf[8] * m01 + vBuf[9] * m11);

              final double dx =
                  blAbs(vBuf[0] + vBuf[2] + vBuf[4] + vBuf[6] + vBuf[8]);
              final double dy =
                  blAbs(vBuf[1] + vBuf[3] + vBuf[5] + vBuf[7] + vBuf[9]);
              if (dx > dy) {
                px = x5 + vBuf[10] * m00;
                py = y5 + vBuf[10] * m01;
              } else {
                px = x5 + vBuf[10] * m10;
                py = y5 + vBuf[10] * m11;
              }
              consumer.cubicTo(x4, y4, x5, y5, px, py);

              vIdx = 0;
              continue;

            // |- dx1 dx2 dy2 dx3 dx4 dx5 dx6 hflex (12 34) |-
            case _kCSOpEscHFlex:
              double x1, y1, x2, y2, x3, y3, x4, y4, x5, y5;
              r = consumer.ensure(6);
              if (r != BLResultCode.kSuccess) return r;

              x1 = px + vBuf[0] * m00;
              y1 = py + vBuf[0] * m01;
              x2 = x1 + (vBuf[1] * m00 + vBuf[2] * m10);
              y2 = y1 + (vBuf[1] * m01 + vBuf[2] * m11);
              x3 = x2 + vBuf[3] * m00;
              y3 = y2 + vBuf[3] * m01;
              consumer.cubicTo(x1, y1, x2, y2, x3, y3);

              x4 = x3 + vBuf[4] * m00;
              y4 = y3 + vBuf[4] * m01;
              x5 = x4 + (vBuf[5] * m00 + -vBuf[2] * m10);
              y5 = y4 + (vBuf[5] * m01 + -vBuf[2] * m11);
              px = x5 + vBuf[6] * m00;
              py = y5 + vBuf[6] * m01;
              consumer.cubicTo(x4, y4, x5, y5, px, py);

              vIdx = 0;
              continue;

            // |- dx1 dy1 dx2 dy2 dx3 dx4 dx5 dy5 dx6 hflex1 (12 36) |-
            case _kCSOpEscHFlex1:
              double x1, y1, x2, y2, x3, y3, x4, y4, x5, y5;
              r = consumer.ensure(6);
              if (r != BLResultCode.kSuccess) return r;

              x1 = px + (vBuf[0] * m00 + vBuf[1] * m10);
              y1 = py + (vBuf[0] * m01 + vBuf[1] * m11);
              x2 = x1 + (vBuf[2] * m00 + vBuf[3] * m10);
              y2 = y1 + (vBuf[2] * m01 + vBuf[3] * m11);
              x3 = x2 + vBuf[4] * m00;
              y3 = y2 + vBuf[4] * m01;
              consumer.cubicTo(x1, y1, x2, y2, x3, y3);

              x4 = x3 + vBuf[5] * m00;
              y4 = y3 + vBuf[5] * m01;
              x5 = x4 + (vBuf[6] * m00 + vBuf[7] * m10);
              y5 = y4 + (vBuf[6] * m01 + vBuf[7] * m11);
              px = x5 + vBuf[8] * m00;
              py = y5 + vBuf[8] * m01;
              consumer.cubicTo(x4, y4, x5, y5, px, py);

              vIdx = 0;
              continue;

            // in1 in2 and (12 3) out {in1 && in2}
            case _kCSOpEscAnd:
              vBuf[vIdx - 2] =
                  (vBuf[vIdx - 2] != 0.0) & (vBuf[vIdx - 1] != 0.0) ? 1.0 : 0.0;
              vIdx--;
              continue;

            // in1 in2 or (12 4) out {in1 || in2}
            case _kCSOpEscOr:
              vBuf[vIdx - 2] =
                  (vBuf[vIdx - 2] != 0.0) | (vBuf[vIdx - 1] != 0.0) ? 1.0 : 0.0;
              vIdx--;
              continue;

            // in1 in2 eq (12 15) out {in1 == in2}
            case _kCSOpEscEq:
              vBuf[vIdx - 2] = vBuf[vIdx - 2] == vBuf[vIdx - 1] ? 1.0 : 0.0;
              vIdx--;
              continue;

            // s1 s2 v1 v2 ifelse (12 22) out {v1 <= v2 ? s1 : s2}
            //
            // NOTE: Faithful to upstream, which picks `s2` when `v1 <= v2`.
            case _kCSOpEscIfElse:
              vBuf[vIdx - 4] =
                  vBuf[vIdx - 4 + (vBuf[vIdx - 2] <= vBuf[vIdx - 1] ? 1 : 0)];
              vIdx -= 3;
              continue;

            // in not (12 5) out {!in}
            case _kCSOpEscNot:
              vBuf[vIdx - 1] = vBuf[vIdx - 1] == 0.0 ? 1.0 : 0.0;
              continue;

            // in neg (12 14) out {-in}
            case _kCSOpEscNeg:
              vBuf[vIdx - 1] = -vBuf[vIdx - 1];
              continue;

            // in abs (12 9) out {abs(in)}
            case _kCSOpEscAbs:
              vBuf[vIdx - 1] = blAbs(vBuf[vIdx - 1]);
              continue;

            // in sqrt (12 26) out {sqrt(in)}
            case _kCSOpEscSqrt:
              vBuf[vIdx - 1] = Math.sqrt(blMax(vBuf[vIdx - 1], 0.0));
              continue;

            // in1 in2 add (12 10) out {in1 + in2}
            case _kCSOpEscAdd:
              final double result = vBuf[vIdx - 2] + vBuf[vIdx - 1];
              vBuf[vIdx - 2] = result.isFinite ? result : 0.0;
              vIdx--;
              continue;

            // in1 in2 sub (12 11) out {in1 - in2}
            case _kCSOpEscSub:
              final double result = vBuf[vIdx - 2] - vBuf[vIdx - 1];
              vBuf[vIdx - 2] = result.isFinite ? result : 0.0;
              vIdx--;
              continue;

            // CFFv1: in1 in2 mul (12 24) out {in1 * in2}
            case _kCSOpEscMul:
              final double result = vBuf[vIdx - 2] * vBuf[vIdx - 1];
              vBuf[vIdx - 2] = result.isFinite ? result : 0.0;
              vIdx--;
              continue;

            // CFFv1: in1 in2 div (12 12) out {in1 / in2}
            case _kCSOpEscDiv:
              final double result = vBuf[vIdx - 2] / vBuf[vIdx - 1];
              vBuf[vIdx - 2] = result.isFinite ? result : 0.0;
              vIdx--;
              continue;

            // random (12 23) out
            case _kCSOpEscRandom:
              if (++vIdx > _kCFFValueStackSizeV1) {
                return _invalidData(consumer);
              }

              // NOTE: Don't allow anything random.
              vBuf[vIdx - 1] = 0.5;
              continue;

            // in dup (12 27) out out
            case _kCSOpEscDup:
              if (++vIdx > _kCFFValueStackSizeV1) {
                return _invalidData(consumer);
              }
              vBuf[vIdx - 1] = vBuf[vIdx - 2];
              continue;

            // in drop (12 18)
            case _kCSOpEscDrop:
              if (vIdx == 0) return _invalidData(consumer);
              vIdx--;
              continue;

            // in1 in2 exch (12 28) out1 out2
            case _kCSOpEscExch:
              final double tmp = vBuf[vIdx - 2];
              vBuf[vIdx - 2] = vBuf[vIdx - 1];
              vBuf[vIdx - 1] = tmp;
              continue;

            // nX...n0 I index (12 29) nX...n0 n[I]
            //
            // NOTE: Faithful to upstream, which reads `v_buf[v_idx - 1 - I]`
            // (so `I == 0` pushes 0.0 and `I == 1` copies n0).
            case _kCSOpEscIndex:
              final double idxValue = vBuf[vIdx - 1];
              double valToPush = 0.0;

              if (idxValue < 0.0) {
                // If I is negative, top element is copied.
                valToPush = vBuf[vIdx - 2];
              } else {
                // It will overflow if idxValue is greater than `vIdx - 1`,
                // thus, `indexToRead` would become a very large number that
                // would not pass the condition afterwards. (`unsigned(x)` of
                // an index >= 2^32 can't pass the condition either.)
                if (idxValue < 4294967296.0) {
                  final int indexToRead = vIdx - 1 - idxValue.toInt();
                  if (indexToRead >= 0 && indexToRead < vIdx - 1) {
                    valToPush = vBuf[indexToRead];
                  }
                }
              }

              vBuf[vIdx - 1] = valToPush;
              continue;

            // n(N–1)...n0 N J roll (12 30) n((J–1) % N)...n0 n(N–1)...n(J % N)
            //
            // NOTE: Faithful to upstream, which rotates `v_buf[0, count)`.
            case _kCSOpEscRoll:
              int shift = _i32(vBuf[--vIdx]) & 0xFFFFFFFF;
              int count = _i32(vBuf[--vIdx]) & 0xFFFFFFFF;

              if (count > vIdx) count = vIdx;

              if (count < 2) continue;

              // Always convert the shift to a positive number so we only
              // rotate to the right and not in both directions. This is easy
              // as the shift is always bound to [0, count) regardless of the
              // direction.
              if (shift.toSigned(32) < 0) {
                shift =
                    ((-(((-shift) & 0xFFFFFFFF) % count)) + count) & 0xFFFFFFFF;
              } else {
                shift %= count;
              }

              if (shift == 0) continue;

              double last = 0;
              // `IntOps::negate(uint32_t(1))` - incremented before used.
              int curIdx = -1;
              int baseIdx = curIdx;

              for (int i = 0; i < count; i++) {
                if (curIdx == baseIdx) {
                  last = vBuf[++curIdx];
                  baseIdx = curIdx;
                }

                curIdx += shift;
                if (curIdx >= count) curIdx -= count;

                final double tmp = vBuf[curIdx];
                vBuf[curIdx] = last;
                last = tmp;
              }

              continue;

            // in I put (12 20)
            case _kCSOpEscPut:
              final int sIdx = _i32(vBuf[vIdx - 1]) & 0xFFFFFFFF;
              if (sIdx < _kCFFStorageSize) {
                sBuf[sIdx] = vBuf[vIdx - 2];
                sMsk |= 1 << sIdx;
              }

              vIdx -= 2;
              continue;

            // I get (12 21) out
            case _kCSOpEscGet:
              int sIdx = _i32(vBuf[vIdx - 1]) & 0xFFFFFFFF;

              // When `sIdx == kCFFStorageSize` it points to `0.0` (the only
              // value guaranteed to be set). Otherwise we check the bit in
              // `sMsk` and won't allow to get an uninitialized value that
              // was not stored at `sIdx` before (for security reasons).
              if (sIdx >= _kCFFStorageSize || (sMsk & (1 << sIdx)) == 0) {
                sIdx = _kCFFStorageSize;
              }

              vBuf[vIdx - 1] = sBuf[sIdx];
              continue;

            // Unknown operator - drop the stack and continue.
            default:
              vIdx = 0;
              continue;
          }

        // Unknown operator - drop the stack and continue.
        default:
          vIdx = 0;
          continue;
      }
    }
  }

  // EndCharString:
  if ((executionFlags & _kCSFlagPathOpen) != 0) {
    r = consumer.ensure(1);
    if (r != BLResultCode.kSuccess) return r;
    consumer.close();
  }

  consumer.done();
  return BLResultCode.kSuccess;
}

// bl::OpenType::CFFImpl - GetGlyphBounds
// ======================================

/// `GlyphBoundsConsumer` - glyph outlines consumer that calculates glyph
/// bounds.
final class _GlyphBoundsConsumer extends _Consumer {
  double x0 = 0.0;
  double y0 = 0.0;
  double x1 = 0.0;
  double y1 = 0.0;
  double cx = 0.0;
  double cy = 0.0;

  final Float64List _cubic = Float64List(8);
  final Float64List _extrema = Float64List(4);

  @override
  BLResult begin(int n) {
    x0 = BLMathConst.kDoubleMax;
    y0 = BLMathConst.kDoubleMax;
    x1 = BLMathConst.kDoubleLowest;
    y1 = BLMathConst.kDoubleLowest;
    cx = 0;
    cy = 0;
    return BLResultCode.kSuccess;
  }

  @override
  void done() {}

  @override
  BLResult ensure(int n) => BLResultCode.kSuccess;

  /// `Geometry::bound(bounds, BLPoint(x, y))`.
  @pragma('vm:prefer-inline')
  void _bound(double x, double y) {
    x0 = blMin(x0, x);
    y0 = blMin(y0, y);
    x1 = blMax(x1, x);
    y1 = blMax(y1, y);
  }

  @override
  void moveTo(double x0, double y0) {
    _bound(x0, y0);
    cx = x0;
    cy = y0;
  }

  @override
  void lineTo(double x1, double y1) {
    _bound(x1, y1);
    cx = x1;
    cy = y1;
  }

  @override
  void cubicTo(
      double x1, double y1, double x2, double y2, double x3, double y3) {
    _bound(x3, y3);
    // `Geometry::subsumes(bounds, BLBox(min(x1, x2), min(y1, y2), max(x1, x2),
    // max(y1, y2)))`.
    if (!(this.x0 <= blMin(x1, x2) &&
        this.y0 <= blMin(y1, y2) &&
        this.x1 >= blMax(x1, x2) &&
        this.y1 >= blMax(y1, y2))) {
      _mergeCubicExtrema(x1, y1, x2, y2, x3, y3);
    }
    cx = x3;
    cy = y3;
  }

  @override
  void close() {}

  void _mergeCubicExtrema(
      double x1, double y1, double x2, double y2, double x3, double y3) {
    final Float64List c = _cubic;
    c[0] = cx;
    c[1] = cy;
    c[2] = x1;
    c[3] = y1;
    c[4] = x2;
    c[5] = y2;
    c[6] = x3;
    c[7] = y3;

    final Float64List e = _extrema;
    cubicExtremaPoints(c, 0, e, 0);
    _bound(e[0], e[1]);
    _bound(e[2], e[3]);
  }
}

final BLMatrix2D _identityTransform = BLMatrix2D.makeIdentity();
final _GlyphBoundsConsumer _boundsConsumer = _GlyphBoundsConsumer();

/// `get_glyph_bounds()`.
BLResult _getGlyphBounds(BLFontFacePrivateImpl faceImpl, Uint32List glyphData,
    int glyphIndex, int glyphAdvance, List<BLBoxI> boxes, int count) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  BLResult result = BLResultCode.kSuccess;
  final BLMatrix2D transform = _identityTransform;
  final _GlyphBoundsConsumer consumer = _boundsConsumer;

  int g = glyphIndex;
  for (int i = 0; i < count; i++) {
    final int glyphId = glyphData[g];
    g += glyphAdvance;

    final BLResult localResult =
        _getGlyphOutlinesT(otFaceImpl, glyphId, transform, consumer);
    if (localResult != BLResultCode.kSuccess) {
      boxes[i].reset();
      result = localResult;
      continue;
    } else {
      if (consumer.x0 <= consumer.x1 && consumer.y0 <= consumer.y1) {
        boxes[i].reset(
            Math.floorToInt(consumer.x0),
            Math.floorToInt(consumer.y0),
            Math.ceilToInt(consumer.x1),
            Math.ceilToInt(consumer.y1));
      } else {
        boxes[i].reset();
      }
    }
  }

  return result;
}

// bl::OpenType::CFFImpl - GetGlyphOutlines
// ========================================

/// `GlyphOutlineConsumer` - glyph outlines consumer that appends the decoded
/// outlines into `BLPath`.
final class _GlyphOutlineConsumer extends _Consumer {
  final BLPath path;
  int contourCount = 0;
  final PathAppender appender = PathAppender();

  _GlyphOutlineConsumer(this.path);

  @override
  BLResult begin(int n) => appender.beginAppend(path, n);

  @override
  BLResult ensure(int n) => appender.ensure(path, n);

  @override
  void done() {
    appender.done(path);
  }

  @override
  void moveTo(double x0, double y0) {
    contourCount++;
    appender.moveTo(x0, y0);
  }

  @override
  void lineTo(double x1, double y1) {
    appender.lineTo(x1, y1);
  }

  @override
  void cubicTo(
      double x1, double y1, double x2, double y2, double x3, double y3) {
    appender.cubicTo(x1, y1, x2, y2, x3, y3);
  }

  @override
  void close() {
    appender.close();
  }
}

/// `get_glyph_outlines()`.
BLResult _getGlyphOutlines(
    BLFontFacePrivateImpl faceImpl,
    int glyphId,
    BLMatrix2D transform,
    BLPath out,
    List<int> contourCountOut,
    ScopedBuffer tmpBuffer) {
  final _GlyphOutlineConsumer consumer = _GlyphOutlineConsumer(out);
  final BLResult result =
      _getGlyphOutlinesT(faceImpl as OTFaceImpl, glyphId, transform, consumer);

  contourCountOut[0] = consumer.contourCount;
  return result;
}

// bl::OpenType::CIDInfo - Struct
// ==============================

/// `CIDInfo`.
final class _CIDInfo {
  static const int kFlagIsCID = 0x00000001;
  static const int kFlagHasFDArray = 0x00000002;
  static const int kFlagHasFDSelect = 0x00000004;
  static const int kFlagsAll = 0x00000007;

  int flags = 0;
  final List<int> ros = <int>[0, 0];
  int fdArrayOffset = 0;
  int fdSelectOffset = 0;
  int fdSelectFormat = 0;
}

// bl::OpenType::CFFImpl - Init
// ============================

bool _isSupportedFDSelectFormat(int format) => format == 0 || format == 3;

/// `uint32_t(double)` (out of range is UB upstream; the port wraps like
/// x86-64 does for values that fit `int64_t`).
int _u32(double v) => v.isFinite ? v.toInt() & 0xFFFFFFFF : 0;

/// `CFFImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables, int cffVersion) {
  final DictIterator dictIter = DictIterator();
  final DictEntry dictEntry = DictEntry();

  final _Index nameIndex = _Index();
  final _Index topDictIndex = _Index();
  final _Index stringIndex = _Index();
  final _Index gsubrIndex = _Index();
  final _Index lsubrIndex = _Index();
  final _Index charStringIndex = _Index();

  int nameOffset = 0;
  int topDictOffset = 0;
  int stringOffset = 0;
  int gsubrOffset = 0;
  int charStringOffset = 0;

  int beginDataOffset = 0;
  int privateOffset = 0;
  int privateLength = 0;
  int lsubrOffset = 0;

  final _CIDInfo cid = _CIDInfo();
  final List<IndexData> fdSubrIndexes = <IndexData>[];

  otFaceImpl.faceInfo.outlineType =
      (BLFontOutlineType.kCff + cffVersion) & 0xFF;

  // CFF Header
  // ----------

  final RawTable cff =
      RawTable.copy(cffVersion == CFFData.kVersion1 ? tables.cff : tables.cff2);
  if (!cff.fits(CFFTable.kBaseSize)) {
    return blMakeError(BLResultCode.kErrorFontCffInvalidData);
  }

  final Uint8List d = cff.data;
  final int cffData = cff.offset;

  // The specification says that the implementation should refuse MAJOR
  // version, which it doesn't understand. We understand version 1 & 2 (there
  // seems to be no other version) so refuse anything else. It also says that
  // change in MINOR version should never cause an incompatibility, so we
  // ignore it completely.
  if (cffVersion + 1 != cff.readU8(CFFTable.kHeaderMajorVersionOffset)) {
    return blMakeError(BLResultCode.kErrorFontCffInvalidData);
  }

  int topDictSize = 0;
  final int headerSize = cff.readU8(CFFTable.kHeaderHeaderSizeOffset);

  if (cffVersion == CFFData.kVersion1) {
    if (headerSize < 4 || headerSize > cff.size - 4) {
      return blMakeError(BLResultCode.kErrorFontCffInvalidData);
    }

    final int offsetSize = cff.readU8(CFFTable.kHeaderV1OffsetSizeOffset);
    if (offsetSize < 1 || offsetSize > 4) {
      return blMakeError(BLResultCode.kErrorFontCffInvalidData);
    }
  } else {
    if (headerSize < 5 || (cff.size >= 5 && headerSize > cff.size - 5)) {
      return blMakeError(BLResultCode.kErrorFontCffInvalidData);
    }

    topDictSize = rdU16(d, cffData + CFFTable.kHeaderV2TopDictLengthOffset);
  }

  // CFF NameIndex
  // -------------

  BLResult r;

  // NameIndex is only used by CFF, CFF2 doesn't use it.
  if (cffVersion == CFFData.kVersion1) {
    nameOffset = headerSize;
    r = _readIndex(
        d, cffData + nameOffset, cff.size - nameOffset, cffVersion, nameIndex);
    if (r != BLResultCode.kSuccess) return r;

    // There should be exactly one font in the table according to OpenType
    // specification.
    if (nameIndex.count != 1) {
      return blMakeError(BLResultCode.kErrorFontCffInvalidData);
    }

    topDictOffset = nameOffset + nameIndex.totalSize;
  } else {
    topDictOffset = headerSize;
  }

  // CFF TopDictIndex
  // ----------------

  if (cffVersion == CFFData.kVersion1) {
    // CFF doesn't have the size specified in the header, so we have to
    // compute it.
    topDictSize = (cff.size - topDictOffset) & 0xFFFFFFFF;
  } else {
    // CFF2 specifies the size in the header, so make sure it doesn't
    // overflow our limits.
    if (topDictSize > cff.size - topDictOffset) {
      return blMakeError(BLResultCode.kErrorFontCffInvalidData);
    }
  }

  r = _readIndex(
      d, cffData + topDictOffset, topDictSize, cffVersion, topDictIndex);
  if (r != BLResultCode.kSuccess) return r;

  if (cffVersion == CFFData.kVersion1) {
    // TopDict index size must match NameIndex size (v1).
    if (nameIndex.count != topDictIndex.count) {
      return blMakeError(BLResultCode.kErrorFontCffInvalidData);
    }
  }

  {
    final int offset0 = topDictIndex.offsetAt(d, 0);
    final int offset1 = topDictIndex.offsetAt(d, 1);
    dictIter.reset(d, topDictIndex.payload + offset0, offset1 - offset0);
  }

  while (dictIter.hasNext) {
    r = dictIter.next(dictEntry);
    if (r != BLResultCode.kSuccess) return r;

    switch (dictEntry.op) {
      case CFFTable.kDictOpTopCharStrings:
        if (dictEntry.count != 1) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }

        charStringOffset = _u32(dictEntry.values[0]);

      case CFFTable.kDictOpTopPrivate:
        if (dictEntry.count != 2) {
          return blMakeError(BLResultCode.kErrorFontCffInvalidData);
        }

        privateOffset = _u32(dictEntry.values[1]);
        privateLength = _u32(dictEntry.values[0]);

      case CFFTable.kDictOpTopROS:
        if (dictEntry.count == 3) {
          cid.ros[0] = _u32(dictEntry.values[0]);
          cid.ros[1] = _u32(dictEntry.values[1]);
          cid.flags |= _CIDInfo.kFlagIsCID;
        }

      case CFFTable.kDictOpTopFDArray:
        if (dictEntry.count == 1) {
          cid.fdArrayOffset = _u32(dictEntry.values[0]);
          cid.flags |= _CIDInfo.kFlagHasFDArray;
        }

      case CFFTable.kDictOpTopFDSelect:
        if (dictEntry.count == 1) {
          cid.fdSelectOffset = _u32(dictEntry.values[0]);
          cid.flags |= _CIDInfo.kFlagHasFDSelect;
        }
    }
  }

  // CFF StringIndex
  // ---------------

  // StringIndex is only used by CFF, CFF2 doesn't use it.
  if (cffVersion == CFFData.kVersion1) {
    stringOffset = topDictOffset + topDictIndex.totalSize;
    r = _readIndex(d, cffData + stringOffset, cff.size - stringOffset,
        cffVersion, stringIndex);
    if (r != BLResultCode.kSuccess) return r;
    gsubrOffset = stringOffset + stringIndex.totalSize;
  } else {
    gsubrOffset = topDictOffset + topDictIndex.totalSize;
  }

  // CFF GSubRIndex
  // --------------

  r = _readIndex(
      d, cffData + gsubrOffset, cff.size - gsubrOffset, cffVersion, gsubrIndex);
  if (r != BLResultCode.kSuccess) return r;
  beginDataOffset = gsubrOffset + gsubrIndex.totalSize;

  // CFF PrivateDict
  // ---------------

  if (privateOffset != 0) {
    if (privateOffset < beginDataOffset ||
        privateOffset > cff.size ||
        privateLength > cff.size - privateOffset) {
      return blMakeError(BLResultCode.kErrorFontCffInvalidData);
    }

    // There are fonts where `privateOffset` is equal to `cff.size` and
    // `privateLength` is zero. So only search the private dictionary if
    // `privateLength` is greater than zero.
    if (privateLength != 0) {
      dictIter.reset(d, cffData + privateOffset, privateLength);
      while (dictIter.hasNext) {
        r = dictIter.next(dictEntry);
        if (r != BLResultCode.kSuccess) return r;

        switch (dictEntry.op) {
          case CFFTable.kDictOpPrivSubrs:
            if (dictEntry.count != 1) {
              return blMakeError(BLResultCode.kErrorFontCffInvalidData);
            }

            lsubrOffset = _u32(dictEntry.values[0]);
        }
      }
    }
  }

  // CFF LSubRIndex
  // --------------

  if (lsubrOffset != 0) {
    // `lsubrOffset` is relative to `privateOffset`.
    if (lsubrOffset < privateLength ||
        lsubrOffset > ((cff.size - privateOffset) & 0xFFFFFFFF)) {
      return blMakeError(BLResultCode.kErrorFontCffInvalidData);
    }

    lsubrOffset += privateOffset;
    r = _readIndex(d, cffData + lsubrOffset, cff.size - lsubrOffset, cffVersion,
        lsubrIndex);
    if (r != BLResultCode.kSuccess) return r;
  }

  // CFF CharStrings
  // ---------------

  if (charStringOffset < beginDataOffset || charStringOffset >= cff.size) {
    return blMakeError(BLResultCode.kErrorFontCffInvalidData);
  }

  r = _readIndex(d, cffData + charStringOffset, cff.size - charStringOffset,
      cffVersion, charStringIndex);
  if (r != BLResultCode.kSuccess) return r;

  // CFF/CID
  // -------

  if ((cid.flags & _CIDInfo.kFlagsAll) == _CIDInfo.kFlagsAll) {
    final int fdArrayOffset = cid.fdArrayOffset;
    final int fdSelectOffset = cid.fdSelectOffset;

    // CID fonts require both FDArray and FDOffset.
    if (fdArrayOffset != 0 && fdSelectOffset != 0) {
      if (fdArrayOffset < beginDataOffset || fdArrayOffset >= cff.size) {
        return blMakeError(BLResultCode.kErrorFontCffInvalidData);
      }

      if (fdSelectOffset < beginDataOffset || fdSelectOffset >= cff.size) {
        return blMakeError(BLResultCode.kErrorFontCffInvalidData);
      }

      // The index contains offsets to the additional TopDicts. To speed up
      // glyph processing we read these TopDicts and build our own array that
      // will be used during glyph metrics/outline decoding.
      final _Index fdArrayIndex = _Index();
      r = _readIndex(d, cffData + fdArrayOffset, cff.size - fdArrayOffset,
          cffVersion, fdArrayIndex);
      if (r != BLResultCode.kSuccess) return r;

      int fdArrayOffsets = fdArrayIndex.offsets;
      for (int i = 0; i < fdArrayIndex.count; i++) {
        final _Index fdSubrIndex = _Index();
        int subrOffset = 0;
        int subrBaseOffset = 0;

        // NOTE: The offsets were already verified by `_readIndex()`.
        // Offsets start from 1, we have to adjust them to start from 0.
        final int offset0 =
            _readOffset(d, fdArrayOffsets, fdArrayIndex.offsetSize) -
                CFFTable.kOffsetAdjustment;
        final int offset1 = _readOffset(
                d,
                fdArrayOffsets + fdArrayIndex.offsetSize,
                fdArrayIndex.offsetSize) -
            CFFTable.kOffsetAdjustment;

        // dictData[1] would be a private dictionary, if present...
        final List<int> dictDataOffset = <int>[
          fdArrayIndex.payload + offset0,
          0
        ];
        final List<int> dictDataSize = <int>[offset1 - offset0, 0];

        for (int dIdx = 0; dIdx < 2; dIdx++) {
          dictIter.reset(d, dictDataOffset[dIdx], dictDataSize[dIdx]);
          while (dictIter.hasNext) {
            r = dictIter.next(dictEntry);
            if (r != BLResultCode.kSuccess) return r;

            switch (dictEntry.op) {
              case CFFTable.kDictOpTopPrivate:
                if (dictEntry.count != 2) {
                  return blMakeError(BLResultCode.kErrorFontCffInvalidData);
                }

                final int offset = _u32(dictEntry.values[1]);
                final int length = _u32(dictEntry.values[0]);

                if (offset < beginDataOffset ||
                    offset > cff.size ||
                    length > cff.size - offset) {
                  return blMakeError(BLResultCode.kErrorFontCffInvalidData);
                }

                dictDataOffset[1] = cffData + offset;
                dictDataSize[1] = length;
                subrBaseOffset = offset;

              case CFFTable.kDictOpPrivSubrs:
                if (dictEntry.count != 1) {
                  return blMakeError(BLResultCode.kErrorFontCffInvalidData);
                }

                // The local subr `offset` is relative to the
                // `subrBaseOffset`.
                subrOffset = _u32(dictEntry.values[0]);
                if (subrOffset > ((cff.size - subrBaseOffset) & 0xFFFFFFFF)) {
                  return blMakeError(BLResultCode.kErrorFontCffInvalidData);
                }

                subrOffset += subrBaseOffset;
                r = _readIndex(d, cffData + subrOffset, cff.size - subrOffset,
                    cffVersion, fdSubrIndex);
                if (r != BLResultCode.kSuccess) return r;
            }
          }
        }

        final IndexData fdSubrIndexData = IndexData();
        fdSubrIndexData.reset(
            DataRange(subrOffset, fdSubrIndex.totalSize),
            fdSubrIndex.headerSize,
            fdSubrIndex.offsetSize,
            fdSubrIndex.count,
            _calcSubrBias(fdSubrIndex.count));

        fdSubrIndexes.add(fdSubrIndexData);
        fdArrayOffsets += fdArrayIndex.offsetSize;
      }

      // Validate FDSelect data.
      cid.fdSelectFormat = d[cffData + fdSelectOffset];
      if (!_isSupportedFDSelectFormat(cid.fdSelectFormat)) {
        return blMakeError(BLResultCode.kErrorFontCffInvalidData);
      }
    }
  }

  // Done
  // ----

  otFaceImpl.cff.table.assign(cff);

  otFaceImpl.cff.index[CFFData.kIndexGSubR].reset(
      DataRange(gsubrOffset, gsubrIndex.totalSize),
      gsubrIndex.headerSize,
      gsubrIndex.offsetSize,
      gsubrIndex.count,
      _calcSubrBias(gsubrIndex.count));

  otFaceImpl.cff.index[CFFData.kIndexLSubR].reset(
      DataRange(lsubrOffset, lsubrIndex.totalSize),
      lsubrIndex.headerSize,
      lsubrIndex.offsetSize,
      lsubrIndex.count,
      _calcSubrBias(lsubrIndex.count));

  otFaceImpl.cff.index[CFFData.kIndexCharString].reset(
      DataRange(charStringOffset, charStringIndex.totalSize),
      charStringIndex.headerSize,
      charStringIndex.offsetSize,
      charStringIndex.count,
      0);

  otFaceImpl.cff.fdSelectOffset = cid.fdSelectOffset;
  otFaceImpl.cff.fdSelectFormat = cid.fdSelectFormat;
  otFaceImpl.cffFDSubrIndexes = fdSubrIndexes;

  otFaceImpl.funcs.getGlyphBounds = _getGlyphBounds;
  otFaceImpl.funcs.getGlyphOutlines = _getGlyphOutlines;

  return BLResultCode.kSuccess;
}
