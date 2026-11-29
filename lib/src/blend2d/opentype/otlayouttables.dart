// Port of blend2d/opentype/otlayouttables_p.h (OpenType layout tables:
// LookupFlags, Coverage, ClassDef, Condition, 'GDEF', 'GSUB' and 'GPOS'
// table structures and the coverage / class definition iterators).
//
// The packed structs of upstream are expressed as their sizes (`kBaseSize`)
// and field offsets; tables are `(data, offset, size)` views of the font data
// (see otdefs.dart). The iterators keep the absolute offset of the array they
// iterate in the font data.

import 'dart:typed_data';

import 'otdefs.dart';

final Uint8List _emptyData = Uint8List(0);

/// `LookupFlags`.
abstract final class LookupFlags {
  /// Relates only to the correct processing of the cursive attachment lookup
  /// type (GPOS lookup type 3).
  static const int kRightToLeft = 0x0001;

  /// Skips over base glyphs.
  static const int kIgnoreBaseGlyphs = 0x0002;

  /// Skips over ligatures.
  static const int kIgnoreLigatures = 0x0004;

  /// Skips over all combining marks.
  static const int kIgnoreMarks = 0x0008;

  /// Indicates that the lookup table structure is followed by a
  /// `mark_filtering_set` field.
  static const int kUseMarkFilteringSet = 0x0010;

  /// Must be zero.
  static const int kReserved = 0x00E0;

  /// If non-zero, skips over all marks of attachment type different from
  /// specified.
  static const int kMarkAttachmentType = 0xFF00;
}

/// `CoverageTable`.
///
/// ```
/// UInt16 format;
/// Array16<void> array;   // Format1: UInt16 glyphs[], Format2: Range[]
/// ```
abstract final class CoverageTable {
  static const int kBaseSize = 4;

  /// `CoverageTable::Range::kBaseSize` (first_glyph, last_glyph,
  /// start_coverage_index).
  static const int kRangeSize = 6;

  /// `CoverageTable::Format1::kBaseSize`.
  static const int kFormat1BaseSize = 4;

  /// `CoverageTable::Format2::kBaseSize`.
  static const int kFormat2BaseSize = 4;

  /// `entry_size_by_format()` - format 1 has 2 byte entries, format 2 has 6
  /// byte entries - other formats don't exist.
  static int entrySizeByFormat(int format) => format * 4 - 2;
}

/// `CoverageTableIterator`.
final class CoverageTableIterator {
  Uint8List _data = _emptyData;

  /// Absolute offset of the array (`_array`) in [_data].
  int _array = 0;

  /// `_size`.
  int _size = 0;

  /// `init()` - [off] / [size] describe the coverage table in [d]; returns
  /// its format (1 or 2).
  ///
  /// Upstream only checks the table with `BL_ASSERT_VALIDATED` (disabled in
  /// release builds); the port doesn't assert as some callers pass tables
  /// that were not validated (like upstream).
  int init(Uint8List d, int off, int size) {
    final int format = rdU16(d, off);
    final int count = rdU16(d, off + 2);

    _data = d;
    _array = off + 4;
    _size = count;
    return format;
  }

  /// `init(RawTable)`.
  int initTable(RawTable table) => init(table.data, table.offset, table.size);

  /// `min_glyph_id<Format>()`.
  @pragma('vm:prefer-inline')
  int minGlyphId(int format) => rdU16(_data, _array);

  /// `max_glyph_id<Format>()`.
  @pragma('vm:prefer-inline')
  int maxGlyphId(int format) => format == 1
      ? rdU16(_data, _array + (_size - 1) * 2)
      : rdU16(_data, _array + (_size - 1) * CoverageTable.kRangeSize + 2);

  /// `_size`.
  int get size => _size;

  /// `find<Format>(glyph_id, coverage_index)` - returns the coverage index
  /// or -1 if [glyphId] is not covered.
  @pragma('vm:prefer-inline')
  int find(int format, int glyphId) {
    final Uint8List d = _data;
    if (format == 1) {
      int base = _array;
      int size = _size;

      int half;
      while ((half = size >>> 1) != 0) {
        final int middle = base + half * 2;
        size -= half;
        if (glyphId >= rdU16(d, middle)) base = middle;
      }

      return rdU16(d, base) == glyphId ? (base - _array) >>> 1 : -1;
    } else {
      int base = _array;
      int size = _size;

      int half;
      while ((half = size >>> 1) != 0) {
        final int middle = base + half * CoverageTable.kRangeSize;
        size -= half;
        if (glyphId >= rdU16(d, middle)) base = middle;
      }

      final int firstGlyph = rdU16(d, base);
      final int lastGlyph = rdU16(d, base + 2);
      if (glyphId >= firstGlyph && glyphId <= lastGlyph) {
        return (rdU16(d, base + 4) + glyphId - firstGlyph) & 0xFFFFFFFF;
      }
      return -1;
    }
  }
}

/// Inits a temporary coverage iterator at [off] and checks whether
/// [glyphId] is in its glyph range and covered (`glyph_range_with_format()`
/// + `find_with_format()` of a freshly initialized `CoverageTableIterator`).
@pragma('vm:prefer-inline')
bool coverageTableContains(Uint8List d, int off, int glyphId) {
  final int format = rdU16(d, off);
  final int count = rdU16(d, off + 2);
  final int array = off + 4;

  if (format == 1) {
    final int minGlyph = rdU16(d, array);
    final int maxGlyph = rdU16(d, array + (count - 1) * 2);
    if (glyphId < minGlyph || glyphId > maxGlyph) return false;

    int base = array;
    int size = count;
    int half;
    while ((half = size >>> 1) != 0) {
      final int middle = base + half * 2;
      size -= half;
      if (glyphId >= rdU16(d, middle)) base = middle;
    }
    return rdU16(d, base) == glyphId;
  } else {
    final int minGlyph = rdU16(d, array);
    final int maxGlyph =
        rdU16(d, array + (count - 1) * CoverageTable.kRangeSize + 2);
    if (glyphId < minGlyph || glyphId > maxGlyph) return false;

    int base = array;
    int size = count;
    int half;
    while ((half = size >>> 1) != 0) {
      final int middle = base + half * CoverageTable.kRangeSize;
      size -= half;
      if (glyphId >= rdU16(d, middle)) base = middle;
    }
    return glyphId >= rdU16(d, base) && glyphId <= rdU16(d, base + 2);
  }
}

/// `ClassDefTable`.
abstract final class ClassDefTable {
  /// Let's assume that Format2 table would contain at least one record.
  static const int kBaseSize = 6;

  /// `sizeof(ClassDefTable::Range)` (first_glyph, last_glyph, class_value).
  static const int kRangeSize = 6;

  /// `ClassDefTable::Format1::kBaseSize` (format, first_glyph,
  /// class_values).
  static const int kFormat1BaseSize = 6;

  /// `ClassDefTable::Format2::kBaseSize` (format, ranges).
  static const int kFormat2BaseSize = 4;
}

/// `ClassDefTableIterator`.
final class ClassDefTableIterator {
  Uint8List _data = _emptyData;

  /// Absolute offset of the array (`_array`) in [_data].
  int _array = 0;

  /// `_size`.
  int _size = 0;

  /// `_first_glyph`.
  int _firstGlyph = 0;

  /// `init()` - returns the format (1 or 2) or 0 if the table is invalid.
  int init(Uint8List d, int off, int tableSize) {
    int array = 0;
    int size = 0;
    int format = 0;
    int firstGlyph = 0;

    if (tableSize >= ClassDefTable.kBaseSize) {
      int requiredTableSize = 0;
      format = rdU16(d, off);

      switch (format) {
        case 1:
          size = rdU16(d, off + 4);
          array = off + 6;
          firstGlyph = rdU16(d, off + 2);
          requiredTableSize = ClassDefTable.kFormat1BaseSize + size * 2;
          break;

        case 2:
          size = rdU16(d, off + 2);
          array = off + 4;
          // Minimum table size that we check is 6, so we are still fine
          // here...
          firstGlyph = rdU16(d, off + 4);
          requiredTableSize =
              ClassDefTable.kFormat2BaseSize + size * ClassDefTable.kRangeSize;
          break;

        default:
          format = 0;
          break;
      }

      if (size == 0 || requiredTableSize > tableSize) format = 0;
    }

    _data = d;
    _array = array;
    _size = size;
    _firstGlyph = firstGlyph;

    return format;
  }

  /// `init(RawTable)`.
  int initTable(RawTable table) => init(table.data, table.offset, table.size);

  /// `min_glyph_id<Format>()`.
  int minGlyphId(int format) => _firstGlyph;

  /// `max_glyph_id<Format>()`.
  int maxGlyphId(int format) => format == 1
      ? (_firstGlyph + _size - 1) & 0xFFFFFFFF
      : rdU16(_data, _array + (_size - 1) * ClassDefTable.kRangeSize + 2);

  /// `class_of_glyph<Format>()`.
  @pragma('vm:prefer-inline')
  int classOfGlyph(int format, int glyphId) {
    final Uint8List d = _data;
    if (format == 1) {
      final int index = (glyphId - _firstGlyph) & 0xFFFFFFFF;
      final int fixedIndex = index < _size - 1 ? index : _size - 1;

      int classValue = rdU16(d, _array + fixedIndex * 2);
      if (index >= _size) classValue = 0;
      return classValue;
    } else {
      int base = _array;
      int size = _size;

      int half;
      while ((half = size >>> 1) != 0) {
        final int middle = base + half * ClassDefTable.kRangeSize;
        size -= half;
        if (glyphId >= rdU16(d, middle)) base = middle;
      }

      int classValue = rdU16(d, base + 4);
      if (glyphId < rdU16(d, base) || glyphId > rdU16(d, base + 2)) {
        classValue = 0;
      }
      return classValue;
    }
  }

  /// `match_glyph_class<Format>()`.
  ///
  /// NOTE: Format 1 compares the glyph's index (not its class value) with
  /// [classId] like upstream.
  @pragma('vm:prefer-inline')
  bool matchGlyphClass(int format, int glyphId, int classId) {
    if (format == 1) {
      final int index = (glyphId - _firstGlyph) & 0xFFFFFFFF;
      return index == classId && classId < _size;
    } else {
      return classOfGlyph(2, glyphId) == classId;
    }
  }
}

/// `ConditionTable`.
abstract final class ConditionTable {
  static const int kBaseSize = 2;

  /// `ConditionTable::Format1::kBaseSize` (format, axis_index,
  /// filter_range_min_value, filter_range_max_value).
  static const int kFormat1BaseSize = 8;
}

/// `GDefTable` - OpenType 'GDEF' table.
abstract final class GDefTable {
  static const int kBaseSize = 12;

  /// `HeaderV1_0::kBaseSize`.
  static const int kHeaderV1_0BaseSize = 12;

  /// `HeaderV1_2::kBaseSize`.
  static const int kHeaderV1_2BaseSize = 14;

  /// `HeaderV1_3::kBaseSize`.
  static const int kHeaderV1_3BaseSize = 18;

  // Field offsets.
  static const int version = 0;
  static const int glyphClassDefOffset = 4;
  static const int attachListOffset = 6;
  static const int ligCaretListOffset = 8;
  static const int markAttachClassDefOffset = 10;
  static const int markGlyphSetsDefOffset = 12;
  static const int itemVarStoreOffset = 14;
}

/// `GSubGPosTable` - base of 'GSUB' and 'GPOS' tables.
abstract final class GSubGPosTable {
  static const int kBaseSize = 10;

  /// No feature required, possibly stored in
  /// `LangSysTable::required_feature_index`.
  static const int kFeatureNotRequired = 0xFFFF;

  /// `HeaderV1_0::kBaseSize` (version, script_list_offset,
  /// feature_list_offset, lookup_list_offset).
  static const int kHeaderV1_0BaseSize = 10;

  /// `HeaderV1_1::kBaseSize` (+ feature_variations_offset).
  static const int kHeaderV1_1BaseSize = 14;

  // Header field offsets.
  static const int version = 0;
  static const int scriptListOffset = 4;
  static const int featureListOffset = 6;
  static const int lookupListOffset = 8;
  static const int featureVariationsOffset = 10;

  /// `LangSysTable::kBaseSize` (lookup_order_offset,
  /// required_feature_index, feature_indexes).
  static const int kLangSysTableBaseSize = 6;

  /// `ScriptTable::kBaseSize` (lang_sys_default, lang_sys_offsets).
  static const int kScriptTableBaseSize = 4;

  /// `FeatureTable::kBaseSize` (feature_params_offset,
  /// lookup_list_indexes).
  static const int kFeatureTableBaseSize = 4;

  /// `LookupTable::kBaseSize` (lookup_type, lookup_flags,
  /// sub_table_offsets).
  static const int kLookupTableBaseSize = 6;

  /// `LookupHeader::kBaseSize` (format).
  static const int kLookupHeaderBaseSize = 2;

  /// `LookupHeaderWithCoverage::kBaseSize` (format, coverage_offset).
  static const int kLookupHeaderWithCoverageBaseSize = 4;

  /// `ExtensionLookup::kBaseSize` (format, lookup_type, offset).
  static const int kExtensionLookupBaseSize = 8;

  /// `SequenceLookupRecord::kBaseSize` (sequence_index, lookup_index).
  static const int kSequenceLookupRecordBaseSize = 4;

  /// `SequenceRule::kBaseSize` (glyph_count, lookup_record_count).
  static const int kSequenceRuleBaseSize = 4;

  /// `SequenceContext1::kBaseSize` (format, coverage_offset,
  /// rule_set_offsets).
  static const int kSequenceContext1BaseSize = 6;

  /// `SequenceContext2::kBaseSize` (format, coverage_offset,
  /// class_def_offset, rule_set_offsets).
  static const int kSequenceContext2BaseSize = 8;

  /// `SequenceContext3::kBaseSize` (format, glyph_count,
  /// lookup_record_count).
  static const int kSequenceContext3BaseSize = 6;

  /// `ChainedSequenceRule::kBaseSize`.
  static const int kChainedSequenceRuleBaseSize = 8;

  /// `ChainedSequenceContext1::kBaseSize` (format, coverage_offset,
  /// rule_set_offsets).
  static const int kChainedSequenceContext1BaseSize = 6;

  /// `ChainedSequenceContext2::kBaseSize` (format, coverage_offset,
  /// backtrack_class_def_offset, input_class_def_offset,
  /// lookahead_class_def_offset, rule_set_offsets).
  static const int kChainedSequenceContext2BaseSize = 12;

  /// `ChainedSequenceContext3::kBaseSize` (format, backtrack_glyph_count,
  /// ...).
  static const int kChainedSequenceContext3BaseSize = 10;

  // SequenceContext2 / ChainedSequenceContext2 field offsets.
  static const int sequenceContext2ClassDefOffset = 4;
  static const int chainedBacktrackClassDefOffset = 4;
  static const int chainedInputClassDefOffset = 6;
  static const int chainedLookaheadClassDefOffset = 8;
}

/// `GSubTable` - Glyph Substitution Table 'GSUB'.
abstract final class GSubTable {
  static const int kLookupSingle = 1;
  static const int kLookupMultiple = 2;
  static const int kLookupAlternate = 3;
  static const int kLookupLigature = 4;
  static const int kLookupContext = 5;
  static const int kLookupChainedContext = 6;
  static const int kLookupExtension = 7;
  static const int kLookupReverseChainedContext = 8;
  static const int kLookupMaxValue = 8;

  /// `SingleSubst1::kBaseSize` (format, coverage_offset, delta_glyph_id).
  static const int kSingleSubst1BaseSize = 6;

  /// `SingleSubst2::kBaseSize` (format, coverage_offset, glyphs).
  static const int kSingleSubst2BaseSize = 6;

  /// `MultipleSubst1::kBaseSize` (format, coverage_offset,
  /// sequence_offsets).
  static const int kMultipleSubst1BaseSize = 6;

  /// `AlternateSubst1::kBaseSize` (format, coverage_offset,
  /// alternate_set_offsets).
  static const int kAlternateSubst1BaseSize = 6;

  /// `LigatureSubst1::kBaseSize` (format, coverage_offset,
  /// ligature_set_offsets).
  static const int kLigatureSubst1BaseSize = 6;

  /// `ReverseChainedSingleSubst1::kBaseSize` (format, coverage_offset,
  /// backtrack_glyph_count).
  static const int kReverseChainedSingleSubst1BaseSize = 6;
}

/// `GPosTable` - OpenType 'GPOS' table.
abstract final class GPosTable {
  static const int kLookupSingle = 1;
  static const int kLookupPair = 2;
  static const int kLookupCursive = 3;
  static const int kLookupMarkToBase = 4;
  static const int kLookupMarkToLigature = 5;
  static const int kLookupMarkToMark = 6;
  static const int kLookupContext = 7;
  static const int kLookupChainedContext = 8;
  static const int kLookupExtension = 9;
  static const int kLookupMaxValue = 9;

  // ValueFlags.
  static const int kValueXPlacement = 0x0001;
  static const int kValueYPlacement = 0x0002;
  static const int kValueXAdvance = 0x0004;
  static const int kValueYAdvance = 0x0008;
  static const int kValueXPlacementDevice = 0x0010;
  static const int kValueYPlacementDevice = 0x0020;
  static const int kValueXAdvanceDevice = 0x0040;
  static const int kValueYAdvanceDevice = 0x0080;
  static const int kValurReservedFlags = 0xFF00;

  /// `Anchor1::kBaseSize`.
  static const int kAnchor1BaseSize = 6;

  /// `Anchor2::kBaseSize`.
  static const int kAnchor2BaseSize = 8;

  /// `Anchor3::kBaseSize`.
  static const int kAnchor3BaseSize = 10;

  /// `SingleAdjustment1::kBaseSize` (format, coverage_offset, value_format).
  static const int kSingleAdjustment1BaseSize = 6;

  /// `SingleAdjustment2::kBaseSize` (format, coverage_offset, value_format,
  /// value_count).
  static const int kSingleAdjustment2BaseSize = 8;

  /// `PairAdjustment1::kBaseSize` (format, coverage_offset, value_format1,
  /// value_format2, pair_set_offsets).
  static const int kPairAdjustment1BaseSize = 10;

  /// `PairAdjustment2::kBaseSize` (format, coverage_offset, value1_format,
  /// value2_format, classDef1Offset, classDef2Offset, class1_count,
  /// class2_count).
  static const int kPairAdjustment2BaseSize = 16;

  /// `EntryExit::kBaseSize`.
  static const int kEntryExitBaseSize = 4;

  /// `CursiveAttachment1::kBaseSize` (format, coverage_offset,
  /// entry_exits).
  static const int kCursiveAttachment1BaseSize = 6;

  /// `MarkToBaseAttachment1::kBaseSize`.
  static const int kMarkToBaseAttachment1BaseSize = 12;

  /// `MarkToLigatureAttachment1::kBaseSize`.
  static const int kMarkToLigatureAttachment1BaseSize = 12;

  /// `MarkToMarkAttachment1::kBaseSize`.
  static const int kMarkToMarkAttachment1BaseSize = 12;

  // PairAdjustment1 / PairAdjustment2 field offsets.
  static const int pairValueFormat1 = 4;
  static const int pairValueFormat2 = 6;
  static const int pairSetOffsets = 8;
  static const int pairClassDef1Offset = 8;
  static const int pairClassDef2Offset = 10;
  static const int pairClass1Count = 12;
  static const int pairClass2Count = 14;
}
