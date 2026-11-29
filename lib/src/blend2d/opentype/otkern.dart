// Port of blend2d/opentype/otkern_p.h and otkern.cpp (legacy 'kern' table).
//
// Kerning pairs are read in place from the font data (6-byte big-endian
// `KernTable::Pair` records); synthesized (sorted copies of unsorted) pairs
// are stored in a `Uint8List` with the same record layout so that the same
// lookup code handles both.
//
// Upstream's `KernGroup::make_referenced()` / `make_synthesized()` pack the
// format as `format << 2`, while `KernGroup::format()` reads
// `(packed_data >> 4) & 3`: the format of every group reads back as 0 and
// the format bits of format 2/3 groups alias the Minimum/CrossStream/
// Override flags. The port keeps this behavior (see [KernGroup]); the only
// deviation is that a format 0 lookup over such a group never reads beyond
// the font data (undefined behavior upstream; see [_findKernPair]).

import 'dart:typed_data';

import '../core/api.dart';
import '../core/fontdefs.dart';
import '../core/fontface.dart';
import '../core/fonttagdata.dart' as tagdata;
import '../core/result.dart';
import '../support/algorithm.dart';
import 'otdefs.dart';
import 'otface.dart';

// bl::OpenType - KernTable
// ========================

/// `KernTable` (field offsets).
abstract final class KernTable {
  static const int kBaseSize = 4;

  /// `WinGroupHeader` size.
  static const int kWinGroupHeaderSize = 6;

  /// `MacGroupHeader` size.
  static const int kMacGroupHeaderSize = 8;

  /// `WinGroupHeader::Coverage`.
  static const int kWinCoverageHorizontal = 0x01;
  static const int kWinCoverageMinimum = 0x02;
  static const int kWinCoverageCrossStream = 0x04;
  static const int kWinCoverageOverride = 0x08;
  static const int kWinCoverageReservedBits = 0xF0;

  /// `MacGroupHeader::Coverage`.
  static const int kMacCoverageVertical = 0x80;
  static const int kMacCoverageCrossStream = 0x40;
  static const int kMacCoverageVariation = 0x20;
  static const int kMacCoverageReservedBits = 0x1F;

  /// `Pair` size (`UInt16 left`, `UInt16 right`, `Int16 value`).
  static const int kPairSize = 6;

  /// `Format0` size (pair_count, search_range, entry_selector, range_shift).
  static const int kFormat0Size = 8;

  /// `Format1` size.
  static const int kFormat1Size = 10;

  /// `Format2` size (row_width, left_class_table, right_class_table,
  /// kerning_array).
  static const int kFormat2Size = 8;

  /// `Format2::ClassTable` size (first_glyph, glyph_count).
  static const int kClassTableSize = 4;

  /// `Format3` size (glyph_count, kern_value_count, left_class_count,
  /// right_class_count, flags).
  static const int kFormat3Size = 6;
}

// bl::OpenType - KernGroup
// ========================

/// `KernGroup` - helper data that we create for each kerning group
/// (sub-table).
final class KernGroup {
  // Using the same bits as `KernTable::WinGroupHeader::Coverage` except for
  // Horizontal.
  static const int kFlagSynthesized = 0x01;
  static const int kFlagMinimum = 0x02;
  static const int kFlagCrossStream = 0x04;
  static const int kFlagOverride = 0x08;
  static const int kFlagsMask = 0x0F;

  final int packedData;

  /// `data_offset` (offset from the start of the 'kern' table) of a
  /// referenced group.
  final int dataOffset;

  /// `data_ptr` of a synthesized group (pair records).
  final Uint8List? dataPtr;

  const KernGroup._(this.packedData, this.dataOffset, this.dataPtr);

  bool hasFlag(int flag) => (packedData & flag) != 0;
  bool get isSynthesized => hasFlag(kFlagSynthesized);
  bool get isMinimum => hasFlag(kFlagMinimum);
  bool get isCrossStream => hasFlag(kFlagCrossStream);
  bool get isOverride => hasFlag(kFlagOverride);

  /// `format()` - always 0, see the file comment.
  int get format => (packedData >> 4) & 3;
  int get flags => packedData & 0xF;
  int get dataSize => packedData >> 6;

  static KernGroup makeReferenced(
          int format, int flags, int dataOffset, int dataSize) =>
      KernGroup._(flags | (format << 2) | (dataSize << 6), dataOffset, null);

  static KernGroup makeSynthesized(
          int format, int flags, Uint8List dataPtr, int dataSize) =>
      KernGroup._(flags | (format << 2) | (dataSize << 6) | kFlagSynthesized, 0,
          dataPtr);
}

/// `KernCollection`.
final class KernCollection {
  final List<KernGroup> groups = <KernGroup>[];

  bool get isEmpty => groups.isEmpty;

  void reset() => groups.clear();
}

/// `KernData` - kerning data stored in `OTFace` and used to perform kerning.
final class KernData {
  static const int kHeaderWindows = 0;
  static const int kHeaderMac = 1;

  final RawTable table = RawTable();
  int headerType = 0;
  int headerSize = 0;
  final List<KernCollection> collection = <KernCollection>[
    KernCollection(),
    KernCollection()
  ];

  void reset() {
    table.reset();
    headerType = 0;
    headerSize = 0;
    collection[0].reset();
    collection[1].reset();
  }
}

// bl::OpenType::KernImpl - Lookup Tables
// ======================================

const List<int> _minKernSubTableSize = <int>[
  KernTable.kFormat0Size,
  KernTable.kFormat1Size,
  // Includes class table and a single kerning value.
  KernTable.kFormat2Size + 6 + 2,
  KernTable.kFormat3Size,
];

// bl::OpenType::KernImpl - Utilities
// ==================================

/// Checks whether the pairs at `data[pairArray]` are sorted and can be
/// b-searched. The last `start` arguments specifies the start index from
/// which the check should start as this is required by some utilities here.
int _checkKernPairs(Uint8List data, int pairArray, int pairCount, int start) {
  if (start >= pairCount) return pairCount;

  int i;
  int prev = rdU32(data, pairArray + start * KernTable.kPairSize);

  for (i = start; i < pairCount; i++) {
    final int pair = rdU32(data, pairArray + i * KernTable.kPairSize);
    // We must use `prev > pair`, because some fonts have kerning pairs
    // duplicated for no reason (the same values repeated). This doesn't
    // violate the binary search requirements so we are okay with it.
    if (prev > pair) break;
    prev = pair;
  }

  return i;
}

/// Finds ranges of sorted pairs that can be used and creates ranges of
/// unsorted pairs that will be merged into a single (synthesized) range of
/// pairs. This function is only called if the kerning data in 'kern' is not
/// sorted, and thus has to be fixed.
///
/// [pairArray] is the absolute offset of the pairs in [data], [dataOffset]
/// their offset relative to the 'kern' table.
BLResult _fixUnsortedKernPairs(
    KernCollection collection,
    Uint8List data,
    int pairArray,
    int dataOffset,
    int pairCount,
    int currentIndex,
    int groupFlags) {
  // Maximum number of sub-ranges of sorted pairs.
  const int kMaxGroups = 8;
  // Minimum number of pairs in a sub-range.
  const int kMinPairCount = 32;

  int rangeStart = 0;
  int unsortedStart = 0;
  final int t = (pairCount - rangeStart) ~/ kMaxGroups;
  final int threshold = t > kMinPairCount ? t : kMinPairCount;

  // Small ranges that are unsorted will be copied into a single one and then
  // sorted. Number of ranges must be `kMaxGroups + 1` to consider also a last
  // trailing range.
  final Int32List unsortedRanges = Int32List((kMaxGroups + 1) * 2);
  int unsortedCount = 0;
  int unsortedPairSum = 0;

  for (;;) {
    final int rangeLength = currentIndex - rangeStart;

    if (rangeLength >= threshold) {
      if (rangeStart != unsortedStart) {
        assert(unsortedCount < kMaxGroups + 1);

        unsortedRanges[unsortedCount * 2 + 0] = unsortedStart;
        unsortedRanges[unsortedCount * 2 + 1] = rangeStart;
        unsortedPairSum += rangeStart - unsortedStart;
        unsortedCount++;
      }

      unsortedStart = currentIndex;
      final int subOffset =
          (dataOffset + rangeStart * KernTable.kPairSize) & 0xFFFFFFFF;

      collection.groups
          .add(KernGroup.makeReferenced(0, groupFlags, subOffset, rangeLength));
    }

    rangeStart = currentIndex;
    if (currentIndex == pairCount) break;

    currentIndex = _checkKernPairs(data, pairArray, pairCount, currentIndex);
  }

  // Trailing unsorted range.
  if (unsortedStart != pairCount) {
    assert(unsortedCount < kMaxGroups + 1);

    unsortedRanges[unsortedCount * 2 + 0] = unsortedStart;
    unsortedRanges[unsortedCount * 2 + 1] = rangeStart;
    unsortedPairSum += pairCount - unsortedStart;
    unsortedCount++;
  }

  if (unsortedPairSum != 0) {
    // Pairs are sorted as `(combined << 16) | value` integers (the comparison
    // only looks at `combined`, like upstream's).
    final List<int> pairs = List<int>.filled(unsortedPairSum, 0);

    int synthesizedIndex = 0;
    for (int i = 0; i < unsortedCount; i++) {
      final int rStart = unsortedRanges[i * 2 + 0];
      final int rEnd = unsortedRanges[i * 2 + 1];
      for (int j = rStart; j < rEnd; j++) {
        final int p = pairArray + j * KernTable.kPairSize;
        pairs[synthesizedIndex++] = (rdU32(data, p) << 16) | rdU16(data, p + 4);
      }
    }
    assert(synthesizedIndex == unsortedPairSum);

    quickSort<int>(pairs, unsortedPairSum, (int a, int b) {
      final int aCombined = a >> 16;
      final int bCombined = b >> 16;
      return aCombined < bCombined ? -1 : (aCombined > bCombined ? 1 : 0);
    });

    final Uint8List synthesizedPairs =
        Uint8List(unsortedPairSum * KernTable.kPairSize);
    for (int i = 0; i < unsortedPairSum; i++) {
      final int v = pairs[i];
      final int p = i * KernTable.kPairSize;
      synthesizedPairs[p + 0] = (v >> 40) & 0xFF;
      synthesizedPairs[p + 1] = (v >> 32) & 0xFF;
      synthesizedPairs[p + 2] = (v >> 24) & 0xFF;
      synthesizedPairs[p + 3] = (v >> 16) & 0xFF;
      synthesizedPairs[p + 4] = (v >> 8) & 0xFF;
      synthesizedPairs[p + 5] = v & 0xFF;
    }

    collection.groups.add(KernGroup.makeSynthesized(
        0, groupFlags, synthesizedPairs, unsortedPairSum));
  }

  return BLResultCode.kSuccess;
}

/// `find_kern_pair()` - `binary_search()` over pair records at
/// `data[pairs]`.
///
/// Records that would lie beyond [data] (only possible with the format 2/3
/// groups upstream reads as format 0, which is undefined behavior there)
/// compare greater than any pair.
@pragma('vm:prefer-inline')
int _findKernPair(Uint8List data, int pairs, int count, int pair) {
  if (count == 0) return blSizeMax;

  final int limit = data.length - KernTable.kPairSize;
  int base = 0;
  int half;
  while ((half = count >> 1) != 0) {
    final int middle = base + half;
    count -= half;
    final int p = pairs + middle * KernTable.kPairSize;
    if (p <= limit && rdU32(data, p) <= pair) base = middle;
  }

  final int p = pairs + base * KernTable.kPairSize;
  return (p <= limit && rdU32(data, p) == pair) ? base : blSizeMax;
}

// bl::OpenType::KernImpl - Apply
// ==============================

const int _kKernMaskOverride = 0x0;
const int _kKernMaskMinimum = 0x1;
const int _kKernMaskCombine = -1;

/// Calculates the mask required by `combine_kern_value()` from coverage
/// `flags`.
@pragma('vm:prefer-inline')
int _maskFromKernGroupFlags(int flags) {
  if ((flags & KernGroup.kFlagOverride) != 0) {
    return _kKernMaskOverride;
  } else if ((flags & KernGroup.kFlagMinimum) != 0) {
    return _kKernMaskMinimum;
  } else {
    return _kKernMaskCombine;
  }
}

/// There are several options of combining the kerning value with the
/// previous one. The most common is simply adding these two together, but
/// there are also minimum and override (aka replace) functions that we
/// handle here.
@pragma('vm:prefer-inline')
int _combineKernValue(int origVal, int newVal, int mask) {
  if (mask == _kKernMaskMinimum) {
    // Handles 'minimum' function.
    return origVal < newVal ? origVal : newVal;
  } else {
    // Handles both 'add' and 'override' functions.
    return ((origVal & mask) + newVal).toSigned(32);
  }
}

/// Kern SubTable Format 0 - Ordered list of kerning pairs.
///
/// Format0's data is not the start of the table, instead it points to
/// kerning pairs that are either references to the original font data or
/// synthesized in case that the data was wrong or not sorted.
int _applyKernFormat0(Uint8List data, int dataPtr, int dataSize,
    Uint32List glyphData, Int32List placementData, int count, int mask) {
  final int pairCount = dataSize;

  int allCombined = 0;
  int pair = (glyphData[0] << 16) & 0xFFFFFFFF;

  for (int i = 1; i < count; i++, pair = (pair << 16) & 0xFFFFFFFF) {
    pair |= glyphData[i];

    final int index = _findKernPair(data, dataPtr, pairCount, pair);
    if (index == blSizeMax) continue;

    final int value = rdI16(data, dataPtr + index * KernTable.kPairSize + 4);
    final int combined = _combineKernValue(placementData[i * 4], value, mask);

    placementData[i * 4] = combined;
    allCombined |= combined;
  }

  return allCombined;
}

/// Kern SubTable Format 2 - Simple NxM array of kerning values.
int _applyKernFormat2(
    OTFaceImpl otFaceImpl,
    Uint8List data,
    int dataPtr,
    int dataSize,
    Uint32List glyphData,
    Int32List placementData,
    int count,
    int mask) {
  final int subTable = dataPtr + otFaceImpl.kern.headerSize;
  final int leftClassTableOffset = rdU16(data, subTable + 2);
  final int rightClassTableOffset = rdU16(data, subTable + 4);

  final int maxOffset = leftClassTableOffset > rightClassTableOffset
      ? leftClassTableOffset
      : rightClassTableOffset;
  // `data_size - sizeof(ClassTable)` is a `size_t` subtraction.
  if (dataSize >= KernTable.kClassTableSize &&
      maxOffset > dataSize - KernTable.kClassTableSize) {
    return 0;
  }

  final int leftClassTable = dataPtr + leftClassTableOffset;
  final int rightClassTable = dataPtr + rightClassTableOffset;

  final int leftGlyphCount = rdU16(data, leftClassTable + 2);
  final int rightGlyphCount = rdU16(data, rightClassTable + 2);

  final int leftTableEnd = leftClassTableOffset + 4 + leftGlyphCount * 2;
  final int rightTableEnd = rightClassTableOffset + 4 + rightGlyphCount * 2;

  if ((leftTableEnd > rightTableEnd ? leftTableEnd : rightTableEnd) >
      dataSize) {
    return 0;
  }

  final int leftFirstGlyph = rdU16(data, leftClassTable);
  final int rightFirstGlyph = rdU16(data, rightClassTable);

  int allCombined = 0;
  int leftGlyph = glyphData[0];
  int rightGlyph = 0;

  for (int i = 1; i < count; i++, leftGlyph = rightGlyph) {
    rightGlyph = glyphData[i];

    final int leftIndex = (leftGlyph - leftFirstGlyph) & 0xFFFFFFFF;
    final int rightIndex = (rightGlyph - rightFirstGlyph) & 0xFFFFFFFF;

    if ((leftIndex >= leftGlyphCount) | (rightIndex >= rightGlyphCount)) {
      continue;
    }

    final int leftClass = rdU16(data, leftClassTable + 4 + leftIndex * 2);
    final int rightClass = rdU16(data, rightClassTable + 4 + rightIndex * 2);

    // Cannot overflow as both components are unsigned 16-bit integers.
    final int valueOffset = leftClass + rightClass;
    // `data_size - 2u` is a `size_t` subtraction.
    if (leftClass * rightClass == 0 ||
        (dataSize >= 2 && valueOffset > dataSize - 2)) {
      continue;
    }

    final int value = rdI16(data, dataPtr + valueOffset);
    final int combined = _combineKernValue(placementData[i * 4], value, mask);

    placementData[i * 4] = combined;
    allCombined |= combined;
  }

  return allCombined;
}

/// Kern SubTable Format 3 - Simple NxM array of kerning indexes.
int _applyKernFormat3(
    OTFaceImpl otFaceImpl,
    Uint8List data,
    int dataPtr,
    int dataSize,
    Uint32List glyphData,
    Int32List placementData,
    int count,
    int mask) {
  final int subTable = dataPtr + otFaceImpl.kern.headerSize;
  final int glyphCount = rdU16(data, subTable);
  final int kernValueCount = rdU8(data, subTable + 2);
  final int leftClassCount = rdU8(data, subTable + 3);
  final int rightClassCount = rdU8(data, subTable + 4);

  final int requiredSize = otFaceImpl.kern.headerSize +
      KernTable.kFormat3Size +
      kernValueCount * 2 +
      glyphCount * 2 +
      leftClassCount * rightClassCount;
  // NOTE: Upstream compares with `<` (inverted compared to init()); ported
  // as is.
  if (requiredSize < dataSize) return 0;

  final int valueTable = subTable + KernTable.kFormat3Size;
  final int classTable = valueTable + kernValueCount * 2;
  final int indexTable = classTable + glyphCount * 2;

  int allCombined = 0;
  int leftGlyph = glyphData[0];
  int rightGlyph = 0;

  for (int i = 1; i < count; i++, leftGlyph = rightGlyph) {
    rightGlyph = glyphData[i];
    if ((leftGlyph > rightGlyph ? leftGlyph : rightGlyph) >= glyphCount) {
      continue;
    }

    final int leftClass = data[classTable + leftGlyph];
    final int rightClass = data[classTable + glyphCount + rightGlyph];

    if ((leftClass >= leftClassCount) | (rightClass >= rightClassCount)) {
      continue;
    }

    final int valueIndex =
        data[indexTable + leftClass * rightClassCount + rightClass];
    if (valueIndex >= kernValueCount) continue;

    final int value = rdI16(data, valueTable + valueIndex * 2);
    final int combined = _combineKernValue(placementData[i * 4], value, mask);

    placementData[i * 4] = combined;
    allCombined |= combined;
  }

  return allCombined;
}

/// Applies the data calculated by `apply_kern_formatN`.
void _finishKern(Int32List placementData, int count) {
  for (int i = 1; i < count; i++) {
    final int p = (i - 1) * 4;
    final int q = i * 4;
    placementData[p + 2] += placementData[q + 0];
    placementData[p + 3] += placementData[q + 1];
    placementData[q + 0] = 0;
    placementData[q + 1] = 0;
  }
}

BLResult _applyKern(BLFontFacePrivateImpl faceImpl, Uint32List glyphData,
    Int32List placementData, int count) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  if (count < 2) return BLResultCode.kSuccess;

  final RawTable table = otFaceImpl.kern.table;
  final int basePtr = table.offset;
  final List<KernGroup> kernGroups =
      otFaceImpl.kern.collection[BLOrientation.kHorizontal].groups;
  final int groupCount = kernGroups.length;

  int allCombined = 0;

  for (int groupIndex = 0; groupIndex < groupCount; groupIndex++) {
    final KernGroup kernGroup = kernGroups[groupIndex];

    // `calc_data_ptr(base_ptr)`.
    final Uint8List? synthesized = kernGroup.dataPtr;
    final Uint8List data;
    final int dataPtr;
    if (kernGroup.isSynthesized && synthesized != null) {
      data = synthesized;
      dataPtr = 0;
    } else {
      data = table.data;
      dataPtr = basePtr + kernGroup.dataOffset;
    }
    final int dataSize = kernGroup.dataSize;

    final int format = kernGroup.format;
    final int mask = _maskFromKernGroupFlags(kernGroup.flags);

    switch (format) {
      case 0:
        allCombined |= _applyKernFormat0(
            data, dataPtr, dataSize, glyphData, placementData, count, mask);
        break;
      case 2:
        allCombined |= _applyKernFormat2(otFaceImpl, data, dataPtr, dataSize,
            glyphData, placementData, count, mask);
        break;
      case 3:
        allCombined |= _applyKernFormat3(otFaceImpl, data, dataPtr, dataSize,
            glyphData, placementData, count, mask);
        break;
    }
  }

  // Only finish kerning if we actually did something, if no kerning pair was
  // found or all kerning pairs were zero then there is nothing to do.
  if (allCombined != 0) _finishKern(placementData, count);

  return BLResultCode.kSuccess;
}

// bl::OpenType::KernImpl - Init
// =============================

/// `KernImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  final RawTable kern = tables.kern;
  if (kern.isEmpty) return BLResultCode.kSuccess;

  if (!kern.fits(KernTable.kBaseSize)) {
    // Table is truncated.
    otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongKernData;
    return BLResultCode.kSuccess;
  }

  final Uint8List data = kern.data;
  int dataPtr = kern.offset;
  final int dataEnd = dataPtr + kern.size;

  // Kern Header
  // -----------

  // Detect the header format. Windows header uses 16-bit field describing
  // the version of the table and only defines version 0. Apple uses a
  // different header format which uses a 32-bit version number (`F16x16`).
  // Luckily we can distinguish between these two easily.
  final int majorVersion = rdU16(data, dataPtr);

  int headerType = 0xFF;
  int headerSize = 0;
  int groupCount = 0;

  if (majorVersion == 0) {
    headerType = KernData.kHeaderWindows;
    headerSize = KernTable.kWinGroupHeaderSize;
    groupCount = rdU16(data, dataPtr + 2);

    // Not forbidden by the spec, just ignore the table if true.
    if (groupCount == 0) return BLResultCode.kSuccess;

    dataPtr += 4;
  } else if (majorVersion == 1) {
    final int minorVersion = rdU16(data, dataPtr + 2);

    if (minorVersion != 0) {
      otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongKernData;
      return BLResultCode.kSuccess;
    }

    // Minimum mac header is 8 bytes. We have to check this explicitly as the
    // minimum size of "any" header is 4 bytes, so make sure we won't read
    // beyond.
    if (kern.size < 8) {
      otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongKernData;
      return BLResultCode.kSuccess;
    }

    headerType = KernData.kHeaderMac;
    headerSize = KernTable.kMacGroupHeaderSize;

    groupCount = rdU32(data, dataPtr + 4);

    // Not forbidden by the spec, just ignore the table if true.
    if (groupCount == 0) return BLResultCode.kSuccess;

    dataPtr += 8;
  } else {
    // No other major version is defined by OpenType. Since KERN table has
    // been superseded by "GPOS" table there will never be any other version.
    otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongKernData;
    return BLResultCode.kSuccess;
  }

  otFaceImpl.kern.headerType = headerType;
  otFaceImpl.kern.headerSize = headerSize;

  // Kern Groups
  // -----------

  int groupIndex = 0;
  do {
    int remainingSize = dataEnd - dataPtr;
    if (remainingSize < headerSize) {
      // No more data for the group.
      break;
    }

    int length = 0;
    int format = 0;
    int coverage = 0;

    if (headerType == KernData.kHeaderWindows) {
      format = rdU8(data, dataPtr + 4);
      length = rdU16(data, dataPtr + 2);

      // Some fonts having only one group have an incorrect length set to the
      // same value as the as the whole 'kern' table. Detect it and fix it.
      if (length == kern.size && groupCount == 1) {
        length = remainingSize;
      }

      // The last sub-table can have truncated length to 16 bits even when it
      // needs more to represent all kerning pairs. This is not covered by the
      // specification, but it's a common practice.
      if (length != remainingSize && groupIndex == groupCount - 1) {
        length = remainingSize;
      }

      // Not interested in undefined flags.
      coverage =
          rdU8(data, dataPtr + 5) & ~KernTable.kWinCoverageReservedBits & 0xFF;
    } else {
      format = rdU8(data, dataPtr + 5);
      length = rdU32(data, dataPtr);

      // Translate coverate flags from MAC format to Windows format that we
      // prefer.
      final int macCoverage = rdU8(data, dataPtr + 4);
      if ((macCoverage & KernTable.kMacCoverageVertical) == 0) {
        coverage |= KernTable.kWinCoverageHorizontal;
      }
      if ((macCoverage & KernTable.kMacCoverageCrossStream) != 0) {
        coverage |= KernTable.kWinCoverageCrossStream;
      }
    }

    if (length < headerSize) {
      // Group length too small.
      otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongKernData;
      return BLResultCode.kSuccess;
    }

    if (length > remainingSize) {
      // Group length exceeds the remaining space.
      otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongKernData;
      return BLResultCode.kSuccess;
    }

    // Move to the beginning of the content of the group.
    dataPtr += headerSize;

    // It's easier to calculate everything without the header (as its size is
    // variable), so make `length` raw data size that we will store in
    // KernData.
    length -= headerSize;
    remainingSize -= headerSize;

    // Even on 64-bit machine this cannot overflow as a table length in SFNT
    // header is stored as UInt32.
    final int offset = dataPtr - kern.offset;
    final int orientation = (coverage & KernTable.kWinCoverageHorizontal) != 0
        ? BLOrientation.kHorizontal
        : BLOrientation.kVertical;
    final int groupFlags = coverage &
        (KernGroup.kFlagMinimum |
            KernGroup.kFlagCrossStream |
            KernGroup.kFlagOverride);

    if (format < _minKernSubTableSize.length &&
        length >= _minKernSubTableSize[format]) {
      final KernCollection collection = otFaceImpl.kern.collection[orientation];
      switch (format) {
        // Kern SubTable Format 0 - Ordered list of kerning pairs.
        case 0:
          {
            int pairCount = rdU16(data, dataPtr);
            if (pairCount == 0) break;

            final int pairDataOffset = offset + 8;
            final int pairDataSize =
                pairCount * KernTable.kPairSize + KernTable.kFormat0Size;

            if (pairDataSize > length) {
              final int fixedPairCount = (length - KernTable.kFormat0Size) ~/ 6;
              otFaceImpl.faceInfo.diagFlags |=
                  BLFontFaceDiagFlags.kFixedKernData;
              pairCount = fixedPairCount;
            }

            // Check whether the pairs are sorted.
            final int pairData = dataPtr + KernTable.kFormat0Size;
            final int unsortedIndex =
                _checkKernPairs(data, pairData, pairCount, 0);

            if (unsortedIndex != pairCount) {
              final BLResult result = _fixUnsortedKernPairs(
                  collection,
                  data,
                  pairData,
                  pairDataOffset,
                  pairCount,
                  unsortedIndex,
                  groupFlags);
              if (result != BLResultCode.kSuccess) return result;

              otFaceImpl.faceInfo.diagFlags |=
                  BLFontFaceDiagFlags.kFixedKernData;
              break;
            } else {
              collection.groups.add(KernGroup.makeReferenced(
                  0, groupFlags, pairDataOffset, pairCount));
            }
            break;
          }

        // Kern SubTable Format 2 - Simple NxM array of kerning values.
        case 2:
          {
            final int subTable = dataPtr - headerSize;
            final int subTableSize = length + headerSize;

            final int leftClassTableOffset = rdU16(data, dataPtr + 2);
            final int rightClassTableOffset = rdU16(data, dataPtr + 4);
            final int kerningArrayOffset = rdU16(data, dataPtr + 6);

            // Invalid offset of left ClassTable.
            if (leftClassTableOffset > subTableSize - 6) break;

            // Invalid offset of right ClassTable.
            if (rightClassTableOffset > subTableSize - 6) break;

            // Invalid offset of KerningArray.
            if (kerningArrayOffset > subTableSize - 2) break;

            final int leftClassTable = subTable + leftClassTableOffset;
            final int rightClassTable = subTable + rightClassTableOffset;

            final int leftGlyphCount = rdU16(data, leftClassTable + 2);
            final int rightGlyphCount = rdU16(data, rightClassTable + 2);

            final int leftTableSize =
                leftClassTableOffset + 4 + leftGlyphCount * 2;
            final int rightTableSize =
                rightClassTableOffset + 4 + rightGlyphCount * 2;

            // Left ClassTable's GlyphCount overflows table size.
            if (leftTableSize > subTableSize) break;

            // Right ClassTable's GlyphCount overflows table size.
            if (rightTableSize > subTableSize) break;

            collection.groups.add(KernGroup.makeReferenced(
                format, groupFlags, offset - headerSize, subTableSize));
            break;
          }

        // Kern SubTable Format 3 - Simple NxM array of kerning indexes.
        case 3:
          {
            final int subTableSize = length + headerSize;

            final int glyphCount = rdU16(data, dataPtr);
            final int kernValueCount = rdU8(data, dataPtr + 2);
            final int leftClassCount = rdU8(data, dataPtr + 3);
            final int rightClassCount = rdU8(data, dataPtr + 4);

            final int requiredSize = otFaceImpl.kern.headerSize +
                KernTable.kFormat3Size +
                kernValueCount * 2 +
                glyphCount * 2 +
                leftClassCount * rightClassCount;
            // Kerning table data overflows the table size.
            if (requiredSize > subTableSize) break;

            collection.groups.add(KernGroup.makeReferenced(
                format, groupFlags, offset - headerSize, subTableSize));
            break;
          }

        default:
          otFaceImpl.faceInfo.diagFlags |= BLFontFaceDiagFlags.kWrongKernData;
          break;
      }
    } else {
      // Skipping subtable.
    }

    dataPtr += length;
  } while (++groupIndex < groupCount);

  if (!otFaceImpl.kern.collection[BLOrientation.kHorizontal].isEmpty) {
    otFaceImpl.kern.table.assign(kern);
    otFaceImpl.faceInfo.faceFlags |= BLFontFaceFlags.kHorizontalKerning;
    otFaceImpl.featureTagSet.addKnownTagId(tagdata.FeatureId.kKERN);
    otFaceImpl.funcs.applyKern = _applyKern;
    otFaceImpl.otFlags |= OTFaceFlags.kLegacyKernAvailable;
  }

  return BLResultCode.kSuccess;
}
