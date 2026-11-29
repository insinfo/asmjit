// Port of blend2d/opentype/otlayout_p.h and otlayout.cpp (OpenType advanced
// layout: 'GDEF', 'GSUB' and 'GPOS' initialization, lazy lookup validation,
// lookup plans calculated from feature settings, and GSUB / GPOS lookup
// processing).
//
// Tables are expressed as `(d, t, size)` - the font data, the absolute
// offset of the table in it and its size (upstream's `RawTable`); sizes and
// offsets follow upstream's `uint32_t` arithmetic (`& 0xFFFFFFFF` where it
// can wrap). Tracing (`BLDummyTrace` in upstream builds, where `warn()` and
// `fail()` both return false) is not ported: validators just return false.
//
// Upstream's state of the layout engine is kept as is: contextual and
// chained contextual lookups (GSUB 5/6, GPOS 7/8) only match (their actions
// and nested lookups are TODOs upstream, so they never modify the buffer),
// GPOS cursive / mark attachment lookups (3-6) and extension lookups never
// pass validation, and lookup flags are ignored.
//
// Deviations (no observable difference): upstream loops of a few
// contextual lookups don't terminate or read out of bounds (GSUB 5 format 2
// increments the end pointer instead of the current one; GSUB 5 format 3
// compares the glyph count with the scope in reverse and then loops past its
// end; GPOS 7 format 3 never reaches its end when the scope is exactly as
// long as the input sequence). As these loops have no side effects, the
// optimizer removes them from upstream builds; the port runs them with
// terminating in-bounds loops instead.

import 'dart:typed_data';

import '../core/bitarray.dart';
import '../core/fontface.dart';
import '../core/fontfeaturesettings.dart';
import '../core/fonttagdata.dart' as ftd;
import '../core/glyphbuffer.dart';
import '../core/result.dart';
import '../tables/tables.dart';
import 'otdefs.dart';
import 'otface.dart';
import 'otlayoutcontext.dart';
import 'otlayouttables.dart';

/// `LookupKind`.
abstract final class LookupKind {
  static const int kGSUB = 0;
  static const int kGPOS = 1;
}

/// `GSubLookupAndFormat` - GSUB lookup type & format combined.
abstract final class GSubLookupAndFormat {
  static const int kNone = 0;
  static const int kType1Format1 = 1;
  static const int kType1Format2 = 2;
  static const int kType2Format1 = 3;
  static const int kType3Format1 = 4;
  static const int kType4Format1 = 5;
  static const int kType5Format1 = 6;
  static const int kType5Format2 = 7;
  static const int kType5Format3 = 8;
  static const int kType6Format1 = 9;
  static const int kType6Format2 = 10;
  static const int kType6Format3 = 11;
  static const int kType8Format1 = 12;
  static const int kMaxValue = kType8Format1;
}

/// `GPosLookupAndFormat` - GPOS lookup type & format combined.
abstract final class GPosLookupAndFormat {
  static const int kNone = 0;
  static const int kType1Format1 = 1;
  static const int kType1Format2 = 2;
  static const int kType2Format1 = 3;
  static const int kType2Format2 = 4;
  static const int kType3Format1 = 5;
  static const int kType4Format1 = 6;
  static const int kType5Format1 = 7;
  static const int kType6Format1 = 8;
  static const int kType7Format1 = 9;
  static const int kType7Format2 = 10;
  static const int kType7Format3 = 11;
  static const int kType8Format1 = 12;
  static const int kType8Format2 = 13;
  static const int kType8Format3 = 14;
  static const int kMaxValue = kType8Format3;
}

/// `GSubGPosLookupInfo`.
final class GSubGPosLookupInfo {
  static const int kTypeCount = 10;
  static const int kFormatAndIdCount = 20;

  /// Maximum value of LookupType (inclusive).
  final int lookupMaxValue;

  /// "Extension" lookup type.
  final int extensionType;

  /// `type_info[].format_count` - number of formats of each lookup type.
  ///
  /// Has one more (zero) entry than upstream's array: a GPOS lookup type
  /// `kLookupMaxValue + 1` passes the type check of `validate_lookup()` and
  /// upstream then reads the zeroed `lookup_info[0]` past the array.
  final Uint8List typeFormatCount;

  /// `type_info[].type_and_format` - first lookup of format 1, see
  /// [GSubLookupAndFormat] and [GPosLookupAndFormat].
  final Uint8List typeAndFormat;

  /// `lookup_info[].header_size`.
  final Uint8List headerSize;

  GSubGPosLookupInfo(this.lookupMaxValue, this.extensionType,
      this.typeFormatCount, this.typeAndFormat, this.headerSize);
}

/// `LayoutData::LookupEntry`.
final class LookupEntry {
  int type = 0;
  int format = 0;
  int flags = 0;
  int offset = 0;
}

/// `LayoutData::TableRef`.
final class TableRef {
  int format = 0;
  int offset = 0;

  void reset(int format, int offset) {
    this.format = format & 0xF;
    this.offset = offset & 0x0FFFFFFF;
  }
}

/// `LayoutData::GDef`.
final class GDef {
  final TableRef glyphClassDef = TableRef();
  final TableRef markAttachClassDef = TableRef();

  int attachListOffset = 0;
  int ligCaretListOffset = 0;
  int markGlyphSetsDefOffset = 0;
  int itemVarStoreOffset = 0;

  void reset() {
    glyphClassDef.reset(0, 0);
    markAttachClassDef.reset(0, 0);
    attachListOffset = 0;
    ligCaretListOffset = 0;
    markGlyphSetsDefOffset = 0;
    itemVarStoreOffset = 0;
  }
}

/// `LayoutData::GSubGPos`.
final class GSubGPos {
  int scriptListOffset = 0;
  int featureListOffset = 0;
  int lookupListOffset = 0;
  int featureCount = 0;
  int lookupCount = 0;
  int lookupStatusDataSize = 0;
  int lookupStatusDataOffset = 0;

  void reset() {
    scriptListOffset = 0;
    featureListOffset = 0;
    lookupListOffset = 0;
    featureCount = 0;
    lookupCount = 0;
    lookupStatusDataSize = 0;
    lookupStatusDataOffset = 0;
  }
}

/// `LayoutData` - data stored in `OTFaceImpl` related to OpenType advanced
/// layout features.
final class LayoutData {
  final List<RawTable> tables = <RawTable>[RawTable(), RawTable(), RawTable()];
  final GDef gdef = GDef();
  final List<GSubGPos> kinds = <GSubGPos>[GSubGPos(), GSubGPos()];

  /// `_lookup_status_bits` - `LookupStatusBits` records of 2 words each
  /// (`analyzed`, `valid`); null if not allocated.
  Uint32List? _lookupStatusBits;

  GSubGPos byKind(int lookupKind) => kinds[lookupKind];

  GSubGPos get gsub => kinds[LookupKind.kGSUB];
  GSubGPos get gpos => kinds[LookupKind.kGPOS];

  /// `~LayoutData()` (releases the lookup status bits) + reset of the data.
  void reset() {
    for (final RawTable t in tables) {
      t.reset();
    }
    gdef.reset();
    kinds[0].reset();
    kinds[1].reset();
    _lookupStatusBits = null;
  }

  /// Allocates 4 lookup bit arrays for both GSUB/GPOS lookups each having
  /// analyzed/valid bit per lookup.
  BLResult allocateLookupStatusBits() {
    final int gsubLookupCount = gsub.lookupCount;
    final int gposLookupCount = gpos.lookupCount;

    final int gsubLookupStatusDataSize = (gsubLookupCount + 31) ~/ 32;
    final int gposLookupStatusDataSize = (gposLookupCount + 31) ~/ 32;
    final int totalLookupStatusDataSize =
        gsubLookupStatusDataSize + gposLookupStatusDataSize;

    if (totalLookupStatusDataSize == 0) return BLResultCode.kSuccess;

    _lookupStatusBits = Uint32List(totalLookupStatusDataSize * 2);
    gsub.lookupStatusDataSize = gsubLookupStatusDataSize;
    gsub.lookupStatusDataOffset = 0;
    gpos.lookupStatusDataSize = gposLookupStatusDataSize;
    gpos.lookupStatusDataOffset = gsubLookupStatusDataSize;
    return BLResultCode.kSuccess;
  }

  /// `get_lookup_status_bits().analyzed`.
  int getLookupStatusAnalyzed(int lookupKind, int index) {
    assert(index < kinds[lookupKind].lookupStatusDataSize);
    return _lookupStatusBits![
        (kinds[lookupKind].lookupStatusDataOffset + index) * 2];
  }

  /// `get_lookup_status_bits().valid`.
  int getLookupStatusValid(int lookupKind, int index) {
    assert(index < kinds[lookupKind].lookupStatusDataSize);
    return _lookupStatusBits![
        (kinds[lookupKind].lookupStatusDataOffset + index) * 2 + 1];
  }

  /// `commit_lookup_status_bits()` - combines the given status bits with
  /// status bits already present; returns the combined `valid` bits (the
  /// combined `analyzed` bits are `analyzed | existing`).
  ///
  /// As validation goes on, it keeps committing the validated lookups.
  int commitLookupStatusBits(
      int lookupKind, int index, int analyzed, int valid) {
    assert(index < kinds[lookupKind].lookupStatusDataSize);
    final Uint32List statusData = _lookupStatusBits!;
    final int i = (kinds[lookupKind].lookupStatusDataOffset + index) * 2;

    statusData[i] |= analyzed;
    statusData[i + 1] |= valid;
    return statusData[i + 1];
  }
}

// bl::OpenType::LayoutImpl - Utilities
// ====================================

@pragma('vm:prefer-inline')
int _u32(int x) => x & 0xFFFFFFFF;

/// `RawTable::sub_table(offset)` - returns the clamped offset.
@pragma('vm:prefer-inline')
int _clampOffset(int offset, int size) => offset < size ? offset : size;

// bl::OpenType::LayoutImpl - Validation Context
// =============================================

/// `ValidationContext` (tracing is not ported).
final class _ValidationContext {
  final OTFaceImpl otFaceImpl;
  final int lookupKind;

  _ValidationContext(this.otFaceImpl, this.lookupKind);
}

// bl::OpenType::LayoutImpl - GDEF - Init
// ======================================

BLResult _initGDef(OTFaceImpl otFaceImpl, RawTable gdef) {
  if (!gdef.fits(GDefTable.kBaseSize)) return BLResultCode.kSuccess;

  final int version = gdef.readU32(GDefTable.version);
  int headerSize = GDefTable.kHeaderV1_0BaseSize;

  if (version >= 0x00010002) headerSize = GDefTable.kHeaderV1_2BaseSize;
  if (version >= 0x00010003) headerSize = GDefTable.kHeaderV1_3BaseSize;

  if (version < 0x00010000 || version > 0x00010003) {
    return BLResultCode.kSuccess;
  }

  if (gdef.size < headerSize) return BLResultCode.kSuccess;

  final int glyphClassDefOffset = gdef.readU16(GDefTable.glyphClassDefOffset);
  int markAttachClassDefOffset =
      gdef.readU16(GDefTable.markAttachClassDefOffset);

  // TODO: [OpenType] Unfinished (upstream reads `attach_list_offset`,
  // `lig_caret_list_offset`, `mark_glyph_sets_def_offset` and
  // `item_var_store_offset`, but doesn't use them).

  // Some fonts have incorrect value of `GlyphClassDefOffset` set to 10. This
  // collides with the header which is 12 bytes. It's probably a result of
  // some broken tool used to write such fonts in the past. We simply fix
  // this issue by changing the `header_size` to 10 and ignoring
  // `mark_attach_class_def_offset`.
  if (glyphClassDefOffset == 10 && version == 0x00010000) {
    headerSize = 10;
    markAttachClassDefOffset = 0;
  }

  if (glyphClassDefOffset != 0) {
    if (glyphClassDefOffset >= headerSize && glyphClassDefOffset < gdef.size) {
      otFaceImpl.otFlags |= OTFaceFlags.kGlyphClassDef;
    }
  }

  if (markAttachClassDefOffset != 0) {
    if (markAttachClassDefOffset >= headerSize &&
        markAttachClassDefOffset < gdef.size) {
      otFaceImpl.otFlags |= OTFaceFlags.kMarkAttachClassDef;
    }
  }

  otFaceImpl.layout.tables[2].assign(gdef);
  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GSUB & GPOS - Metadata
// =================================================

const List<String> _gsubLookupNames = <String>[
  '<INVALID>',
  'SingleSubst',
  'MultipleSubst',
  'AlternateSubst',
  'LigatureSubst',
  'ContextSubst',
  'ChainedContextSubst',
  'Extension',
  'ReverseChainedContextSubst',
];

const List<String> _gposLookupNames = <String>[
  '<INVALID>',
  'SingleAdjustment',
  'PairAdjustment',
  'CursiveAttachment',
  'MarkToBaseAttachment',
  'MarkToLigatureAttachment',
  'MarkToMarkAttachment',
  'ContextPositioning',
  'ChainedContextPositioning',
  'Extension',
];

/// `gsub_lookup_name()`.
String gsubLookupName(int lookupType) =>
    _gsubLookupNames[lookupType < _gsubLookupNames.length ? lookupType : 0];

/// `gpos_lookup_name()`.
String gposLookupName(int lookupType) =>
    _gposLookupNames[lookupType < _gposLookupNames.length ? lookupType : 0];

/// `gsub_lookup_info_table`.
final GSubGPosLookupInfo gsubLookupInfoTable = GSubGPosLookupInfo(
  // Lookup type maximum value:
  GSubTable.kLookupMaxValue,

  // Lookup extension type:
  GSubTable.kLookupExtension,

  // Lookup type to lookup type & format mapping (format count):
  Uint8List.fromList(<int>[
    0, // Invalid.
    2, // Lookup Type 1 - Single Substitution.
    1, // Lookup Type 2 - Multiple Substitution.
    1, // Lookup Type 3 - Alternate Substitution.
    1, // Lookup Type 4 - Ligature Substitution.
    3, // Lookup Type 5 - Context Substitution.
    3, // Lookup Type 6 - Chained Context Substitution.
    1, // Lookup Type 7 - Extension.
    1, // Lookup Type 8 - Reverse Chained Context Substitution.
    0, // (zero-initialized)
    0, // (past the array)
  ]),

  // Lookup type to lookup type & format mapping (first type & format):
  Uint8List.fromList(<int>[
    GSubLookupAndFormat.kNone,
    GSubLookupAndFormat.kType1Format1,
    GSubLookupAndFormat.kType2Format1,
    GSubLookupAndFormat.kType3Format1,
    GSubLookupAndFormat.kType4Format1,
    GSubLookupAndFormat.kType5Format1,
    GSubLookupAndFormat.kType6Format1,
    GSubLookupAndFormat.kNone,
    GSubLookupAndFormat.kType8Format1,
    0,
    0,
  ]),

  // Lookup type, format, header_size (header size only).
  Uint8List.fromList(<int>[
    0, // Lookup Type 0 - Invalid.
    GSubTable.kSingleSubst1BaseSize, // Lookup Type 1 - Format 1.
    GSubTable.kSingleSubst2BaseSize, // Lookup Type 1 - Format 2.
    GSubTable.kMultipleSubst1BaseSize, // Lookup Type 2 - Format 1.
    GSubTable.kAlternateSubst1BaseSize, // Lookup Type 3 - Format 1.
    GSubTable.kLigatureSubst1BaseSize, // Lookup Type 4 - Format 1.
    GSubGPosTable.kSequenceContext1BaseSize, // Lookup Type 5 - Format 1.
    GSubGPosTable.kSequenceContext2BaseSize, // Lookup Type 5 - Format 2.
    GSubGPosTable.kSequenceContext3BaseSize, // Lookup Type 5 - Format 3.
    GSubGPosTable.kChainedSequenceContext1BaseSize, // Lookup Type 6 - F1.
    GSubGPosTable.kChainedSequenceContext2BaseSize, // Lookup Type 6 - F2.
    GSubGPosTable.kChainedSequenceContext3BaseSize, // Lookup Type 6 - F3.
    GSubTable.kReverseChainedSingleSubst1BaseSize, // Lookup Type 8 - F1.
  ]),
);

/// `gpos_lookup_info_table`.
final GSubGPosLookupInfo gposLookupInfoTable = GSubGPosLookupInfo(
  // Lookup type maximum value:
  GPosTable.kLookupMaxValue,

  // Lookup extension type:
  GPosTable.kLookupExtension,

  // Lookup type to lookup type & format mapping (format count):
  Uint8List.fromList(<int>[
    0, // Lookup Type 0 - Invalid.
    2, // Lookup Type 1 - Single Adjustment.
    2, // Lookup Type 2 - Pair Adjustment.
    1, // Lookup Type 3 - Cursive Attachment.
    1, // Lookup Type 4 - MarkToBase Attachment.
    1, // Lookup Type 5 - MarkToLigature Attachment.
    1, // Lookup Type 6 - MarkToMark Attachment.
    3, // Lookup Type 7 - Context Positioning.
    3, // Lookup Type 8 - Chained Context Positioning.
    1, // Lookup Type 9 - Extension.
    0, // (past the array: `lookup_info[0]`)
  ]),

  // Lookup type to lookup type & format mapping (first type & format):
  Uint8List.fromList(<int>[
    GPosLookupAndFormat.kNone,
    GPosLookupAndFormat.kType1Format1,
    GPosLookupAndFormat.kType2Format1,
    GPosLookupAndFormat.kType3Format1,
    GPosLookupAndFormat.kType4Format1,
    GPosLookupAndFormat.kType5Format1,
    GPosLookupAndFormat.kType6Format1,
    GPosLookupAndFormat.kType7Format1,
    GPosLookupAndFormat.kType8Format1,
    GPosLookupAndFormat.kNone,
    0,
  ]),

  // Lookup type, format, header_size (header size only).
  Uint8List.fromList(<int>[
    0, // Lookup Type 0 - Invalid.
    GPosTable.kSingleAdjustment1BaseSize, // Lookup Type 1 - Format 1.
    GPosTable.kSingleAdjustment2BaseSize, // Lookup Type 1 - Format 2.
    GPosTable.kPairAdjustment1BaseSize, // Lookup Type 2 - Format 1.
    GPosTable.kPairAdjustment2BaseSize, // Lookup Type 2 - Format 2.
    GPosTable.kCursiveAttachment1BaseSize, // Lookup Type 3 - Format 1.
    GPosTable.kMarkToBaseAttachment1BaseSize, // Lookup Type 4 - Format 1.
    GPosTable.kMarkToLigatureAttachment1BaseSize, // Lookup Type 5 - F1.
    GPosTable.kMarkToMarkAttachment1BaseSize, // Lookup Type 6 - Format 1.
    GSubGPosTable.kSequenceContext1BaseSize, // Lookup Type 7 - Format 1.
    GSubGPosTable.kSequenceContext2BaseSize, // Lookup Type 7 - Format 2.
    GSubGPosTable.kSequenceContext3BaseSize, // Lookup Type 7 - Format 3.
    GSubGPosTable.kChainedSequenceContext1BaseSize, // Lookup Type 8 - F1.
    GSubGPosTable.kChainedSequenceContext2BaseSize, // Lookup Type 8 - F2.
    GSubGPosTable.kChainedSequenceContext3BaseSize, // Lookup Type 8 - F3.
  ]),
);

// bl::OpenType::LayoutImpl - GSUB & GPOS - ClassDef Validation
// ============================================================

bool _validateClassDefTable(
    _ValidationContext validator, Uint8List d, int t, int size) {
  // Ignore if it doesn't fit.
  if (size < ClassDefTable.kBaseSize) return false;

  final int format = rdU16(d, t);
  switch (format) {
    case 1:
      {
        int headerSize = ClassDefTable.kFormat1BaseSize;
        if (size < headerSize) return false;

        final int count = rdU16(d, t + 4);
        headerSize += count * 2;
        if (size < headerSize) return false;

        // We won't fail, but we won't consider we have a ClassDef either.
        // If the ClassDef is required by other tables then we will fail
        // later (upstream's `warn()` returns false).
        if (count == 0) return false;

        return true;
      }

    case 2:
      {
        int headerSize = ClassDefTable.kFormat2BaseSize;
        if (size < headerSize) return false;

        final int count = rdU16(d, t + 2);

        // We won't fail, but we won't consider we have a class definition
        // either (upstream's `warn()` returns false).
        if (count == 0) return false;

        headerSize =
            ClassDefTable.kFormat2BaseSize + count * ClassDefTable.kRangeSize;
        if (size < headerSize) return false;

        final int rangeArray = t + 4;
        int lastGlyph = rdU16(d, rangeArray + 2);

        if (rdU16(d, rangeArray) > lastGlyph) return false;

        for (int i = 1; i < count; i++) {
          final int range = rangeArray + i * ClassDefTable.kRangeSize;
          final int firstGlyph = rdU16(d, range);

          if (firstGlyph <= lastGlyph) return false;

          lastGlyph = rdU16(d, range + 2);
          if (firstGlyph > lastGlyph) return false;
        }

        return true;
      }

    default:
      return false;
  }
}

// bl::OpenType::LayoutImpl - GSUB & GPOS - Coverage Validation
// ============================================================

/// `validate_coverage_table()` - returns the coverage count or -1 if the
/// table is invalid.
int _validateCoverageTable(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (size < CoverageTable.kBaseSize) return -1;

  final int format = rdU16(d, t);
  switch (format) {
    case 1:
      {
        final int glyphCount = rdU16(d, t + 2);
        final int headerSize = CoverageTable.kFormat1BaseSize + glyphCount * 2;

        if (size < headerSize) return -1;
        if (glyphCount == 0) return -1;

        return glyphCount;
      }

    case 2:
      {
        final int rangeCount = rdU16(d, t + 2);
        final int headerSize = CoverageTable.kFormat2BaseSize +
            rangeCount * CoverageTable.kRangeSize;

        if (size < headerSize) return -1;
        if (rangeCount == 0) return -1;

        final int rangeArray = t + 4;

        int firstGlyph = rdU16(d, rangeArray);
        int lastGlyph = rdU16(d, rangeArray + 2);
        int currentCoverageIndex = rdU16(d, rangeArray + 4);

        if (firstGlyph > lastGlyph) return -1;
        if (currentCoverageIndex != 0) return -1;

        currentCoverageIndex += lastGlyph - firstGlyph + 1;
        for (int i = 1; i < rangeCount; i++) {
          final int range = rangeArray + i * CoverageTable.kRangeSize;

          firstGlyph = rdU16(d, range);
          if (firstGlyph <= lastGlyph) return -1;

          lastGlyph = rdU16(d, range + 2);
          if (firstGlyph > lastGlyph) return -1;

          final int startCoverageIndex = rdU16(d, range + 4);
          if (startCoverageIndex != currentCoverageIndex) return -1;

          currentCoverageIndex += lastGlyph - firstGlyph + 1;
        }

        return currentCoverageIndex;
      }

    default:
      return -1;
  }
}

/// `validate_coverage_tables()` - [offsets] is the absolute offset of an
/// `Offset16` array, [rangeStart] / [rangeEnd] the valid offset range.
bool _validateCoverageTables(_ValidationContext validator, Uint8List d, int t,
    int size, int offsets, int count, int rangeStart, int rangeEnd) {
  for (int i = 0; i < count; i++) {
    final int offset = rdU16(d, offsets + i * 2);
    if (offset == 0) continue;

    if (!(offset >= rangeStart && offset < rangeEnd)) return false;

    final int o = _clampOffset(offset, size);
    if (_validateCoverageTable(validator, d, t + o, size - o) < 0) {
      return false;
    }
  }

  return true;
}

// bl::OpenType::LayoutImpl - GSUB & GPOS - Lookup Table Validation
// ================================================================

/// `validate_lookup_with_coverage()` - returns the coverage count or -1.
int _validateLookupWithCoverage(_ValidationContext validator, Uint8List d,
    int t, int size, int headerSize) {
  if (size < headerSize) return -1;

  final int coverageOffset = rdU16(d, t + 2);
  if (coverageOffset < headerSize || coverageOffset >= size) return -1;

  return _validateCoverageTable(
      validator, d, t + coverageOffset, size - coverageOffset);
}

// bl::OpenType::LayoutImpl - GSUB & GPOS - Sequence Context Validation
// ====================================================================

bool _validateSequenceLookupRecordArray(_ValidationContext validator,
    Uint8List d, int lookupRecordArray, int lookupRecordCount) {
  final LayoutData layoutData = validator.otFaceImpl.layout;
  final int lookupCount = layoutData.byKind(validator.lookupKind).lookupCount;

  for (int i = 0; i < lookupRecordCount; i++) {
    final int lookupIndex = rdU16(
        d,
        lookupRecordArray +
            i * GSubGPosTable.kSequenceLookupRecordBaseSize +
            2);
    if (lookupIndex >= lookupCount) return false;
  }

  return true;
}

/// `validate_context_format1_2<SequenceLookupTable>()` - [baseSize] is
/// `SequenceLookupTable::kBaseSize` (`rule_set_offsets` is at
/// `baseSize - 2`).
bool _validateContextFormat1_2(
    _ValidationContext validator, Uint8List d, int t, int size, int baseSize) {
  if (_validateLookupWithCoverage(validator, d, t, size, baseSize) < 0) {
    return false;
  }

  final int ruleSetCount = rdU16(d, t + baseSize - 2);
  final int headerSize = baseSize + ruleSetCount * 2;

  if (size < headerSize) return false;

  final int ruleSetOffsetArray = t + baseSize;
  final int ruleSetRangeStart = headerSize;
  final int ruleSetRangeEnd = _u32(size - 4);

  for (int i = 0; i < ruleSetCount; i++) {
    final int ruleSetOffset = rdU16(d, ruleSetOffsetArray + i * 2);

    // Offsets are allowed to be null - this means that that SequenceRuleSet
    // must be ignored.
    if (ruleSetOffset == 0) continue;

    if (!(ruleSetOffset >= ruleSetRangeStart &&
        ruleSetOffset < ruleSetRangeEnd)) {
      return false;
    }

    final int rso = _clampOffset(ruleSetOffset, size);
    final int ruleSet = t + rso;
    final int ruleSetSize = size - rso;
    final int ruleCount = rdU16(d, ruleSet);

    if (ruleCount == 0) return false;

    final int ruleSetHeaderSize = 2 + ruleCount * 2;
    if (ruleSetSize < ruleSetHeaderSize) return false;

    final int ruleOffsetArray = ruleSet + 2;
    final int ruleRangeStart = ruleSetHeaderSize;
    final int ruleRangeEnd =
        _u32(ruleSetSize - GSubGPosTable.kSequenceRuleBaseSize);

    for (int ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
      final int ruleOffset = rdU16(d, ruleOffsetArray + ruleIndex * 2);
      if (!(ruleOffset >= ruleRangeStart && ruleOffset < ruleRangeEnd)) {
        return false;
      }

      final int ro = _clampOffset(ruleOffset, ruleSetSize);
      final int rule = ruleSet + ro;
      final int ruleSize = ruleSetSize - ro;
      final int glyphCount = rdU16(d, rule);
      final int lookupRecordCount = rdU16(d, rule + 2);
      final int ruleTableSize =
          _u32(4 + _u32(lookupRecordCount + glyphCount - 1) * 2);

      if (ruleSize < ruleTableSize) return false;
      if (glyphCount < 2) return false;
      if (lookupRecordCount == 0) return false;

      if (!_validateSequenceLookupRecordArray(
          validator,
          d,
          rule + GSubGPosTable.kSequenceRuleBaseSize + glyphCount * 2 - 2,
          lookupRecordCount)) {
        return false;
      }
    }
  }

  return true;
}

bool _validateContextFormat1(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateContextFormat1_2(
        validator, d, t, size, GSubGPosTable.kSequenceContext1BaseSize);

bool _validateContextFormat2(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (size < GSubGPosTable.kSequenceContext2BaseSize) return false;

  final int ruleSetCount = rdU16(d, t + 6);
  final int headerSize =
      GSubGPosTable.kSequenceContext2BaseSize + ruleSetCount * 2;

  if (size < headerSize) return false;

  final int classDefOffset =
      rdU16(d, t + GSubGPosTable.sequenceContext2ClassDefOffset);

  if (!(classDefOffset >= headerSize && classDefOffset < size)) return false;

  if (!_validateClassDefTable(
      validator, d, t + classDefOffset, size - classDefOffset)) {
    return false;
  }

  return _validateContextFormat1_2(
      validator, d, t, size, GSubGPosTable.kSequenceContext2BaseSize);
}

bool _validateContextFormat3(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (size < GSubGPosTable.kSequenceContext3BaseSize) return false;

  final int glyphCount = rdU16(d, t + 2);
  final int lookupRecordCount = rdU16(d, t + 4);
  final int headerSize = GSubGPosTable.kSequenceContext3BaseSize +
      glyphCount * 2 +
      lookupRecordCount * GSubGPosTable.kSequenceLookupRecordBaseSize;

  if (size < headerSize) return false;
  if (glyphCount == 0) return false;
  if (lookupRecordCount == 0) return false;

  final int coverageOffsetArray = t + GSubGPosTable.kSequenceContext3BaseSize;

  for (int coverageTableIndex = 0;
      coverageTableIndex < glyphCount;
      coverageTableIndex++) {
    final int coverageTableOffset =
        rdU16(d, coverageOffsetArray + coverageTableIndex * 2);
    if (!(coverageTableOffset >= headerSize && coverageTableOffset < size)) {
      return false;
    }

    final int o = _clampOffset(coverageTableOffset, size);
    if (_validateCoverageTable(validator, d, t + o, size - o) < 0) {
      return false;
    }
  }

  return _validateSequenceLookupRecordArray(
      validator,
      d,
      t + GSubGPosTable.kSequenceContext3BaseSize + glyphCount * 2,
      lookupRecordCount);
}

// bl::OpenType::LayoutImpl - GSUB & GPOS - Sequence Context Utilities
// ===================================================================

/// `SequenceMatch` (`lookup_records` is the absolute offset of the
/// `SequenceLookupRecord` array).
final class _SequenceMatch {
  int glyphCount = 0;
  int lookupRecordCount = 0;
  int lookupRecords = 0;

  void set(int glyphCount, int lookupRecordCount, int lookupRecords) {
    this.glyphCount = glyphCount;
    this.lookupRecordCount = lookupRecordCount;
    this.lookupRecords = lookupRecords;
  }
}

final _SequenceMatch _sequenceMatch = _SequenceMatch();

/// `match_sequence_rule_format1()` - [ruleOffsets] is the absolute offset
/// of the `Array16<Offset16>` of rules, [glyphIndex] the index of the first
/// glyph in [glyphData].
bool _matchSequenceRuleFormat1(
    Uint8List d,
    int ruleOffsets,
    int ruleCount,
    Uint32List glyphData,
    int glyphIndex,
    int maxGlyphCount,
    _SequenceMatch matchOut) {
  final int maxGlyphCountMinus1 = maxGlyphCount - 1;
  for (int ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
    final int ruleOffset = rdU16(d, ruleOffsets + 2 + ruleIndex * 2);
    final int rule = ruleOffsets + ruleOffset;
    final int glyphCount = rdU16(d, rule);
    final int glyphCountMinus1 = _u32(glyphCount - 1);

    if (glyphCountMinus1 > maxGlyphCountMinus1) continue;

    // This is safe - a single SequenceRule is 4 bytes that is followed by
    // `GlyphId[glyph_count - 1]` and then by
    // `SequenceLookupRecord[sequence_lookup_count]`. Since we don't know
    // whether we have a match or not we will only check bounds required by
    // matching and postponing `sequence_lookup_count` until we have an
    // actual match.
    int index = 0;
    for (;;) {
      final int glyphA = rdU16(d, rule + 4 + index * 2);
      final int glyphB = glyphData[glyphIndex + ++index];

      if (glyphA != glyphB) break;

      if (index < glyphCountMinus1) continue;

      matchOut.set(
          glyphCount, rdU16(d, rule + 2), rule + 4 + glyphCount * 2 - 2);
      return true;
    }
  }

  return false;
}

/// `match_sequence_rule_format2<kCDFmt>()`.
bool _matchSequenceRuleFormat2(
    Uint8List d,
    int ruleOffsets,
    int ruleCount,
    Uint32List glyphData,
    int glyphIndex,
    int maxGlyphCount,
    ClassDefTableIterator cdIt,
    int cdFmt,
    _SequenceMatch matchOut) {
  final int maxGlyphCountMinus1 = maxGlyphCount - 1;
  for (int ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
    final int ruleOffset = rdU16(d, ruleOffsets + 2 + ruleIndex * 2);
    final int rule = ruleOffsets + ruleOffset;
    final int glyphCount = rdU16(d, rule);
    final int glyphCountMinus1 = _u32(glyphCount - 1);

    if (glyphCountMinus1 > maxGlyphCountMinus1) continue;

    int index = 0;
    for (;;) {
      final int classValue = rdU16(d, rule + 4 + index * 2);
      final int glyphId = glyphData[glyphIndex + ++index];

      if (!cdIt.matchGlyphClass(cdFmt, glyphId, classValue)) break;

      if (index < glyphCountMinus1) continue;

      matchOut.set(
          glyphCount, rdU16(d, rule + 2), rule + 4 + glyphCount * 2 - 2);
      return true;
    }
  }

  return false;
}

/// `match_sequence_format1<kCovFmt>()` - [t] is a `SequenceContext1`.
bool _matchSequenceFormat1(
    Uint8List d,
    int t,
    int ruleSetCount,
    int firstGlyphMin,
    int firstGlyphMax,
    CoverageTableIterator covIt,
    int covFmt,
    Uint32List glyphData,
    int glyphIndex,
    int maxGlyphCount,
    _SequenceMatch matchOut) {
  final int glyphId = glyphData[glyphIndex];
  if (glyphId < firstGlyphMin || glyphId > firstGlyphMax) return false;

  final int coverageIndex = covIt.find(covFmt, glyphId);
  if (coverageIndex < 0 || coverageIndex >= ruleSetCount) return false;

  final int ruleSetOffset =
      rdU16(d, t + GSubGPosTable.kSequenceContext1BaseSize + coverageIndex * 2);

  final int ruleOffsets = t + ruleSetOffset;
  final int ruleCount = rdU16(d, ruleOffsets);

  return _matchSequenceRuleFormat1(d, ruleOffsets, ruleCount, glyphData,
      glyphIndex, maxGlyphCount, matchOut);
}

/// `match_sequence_format2<kCovFmt, kCDFmt>()` - [t] is a
/// `SequenceContext2`.
bool _matchSequenceFormat2(
    Uint8List d,
    int t,
    int ruleSetCount,
    int firstGlyphMin,
    int firstGlyphMax,
    CoverageTableIterator covIt,
    int covFmt,
    ClassDefTableIterator cdIt,
    int cdFmt,
    Uint32List glyphData,
    int glyphIndex,
    int maxGlyphCount,
    _SequenceMatch matchOut) {
  final int glyphId = glyphData[glyphIndex];
  if (glyphId < firstGlyphMin || glyphId > firstGlyphMax) return false;

  if (covIt.find(covFmt, glyphId) < 0) return false;

  final int classIndex = cdIt.classOfGlyph(cdFmt, glyphId);
  if (classIndex >= ruleSetCount) return false;

  final int ruleSetOffset =
      rdU16(d, t + GSubGPosTable.kSequenceContext2BaseSize + classIndex * 2);

  final int ruleOffsets = t + ruleSetOffset;
  final int ruleCount = rdU16(d, ruleOffsets);

  return _matchSequenceRuleFormat2(d, ruleOffsets, ruleCount, glyphData,
      glyphIndex, maxGlyphCount, cdIt, cdFmt, matchOut);
}

/// `match_sequence_format3()` - [coverageOffsetArray] is absolute.
bool _matchSequenceFormat3(
    Uint8List d,
    int t,
    int coverageOffsetArray,
    int firstGlyphMin,
    int firstGlyphMax,
    CoverageTableIterator cov0It,
    int cov0Fmt,
    Uint32List glyphData,
    int glyphIndex,
    int glyphCount) {
  final int glyphId = glyphData[glyphIndex];
  if (glyphId < firstGlyphMin || glyphId > firstGlyphMax) return false;

  if (cov0It.find(cov0Fmt, glyphId) < 0) return false;

  for (int i = 1; i < glyphCount; i++) {
    final int covOffsetN = rdU16(d, coverageOffsetArray + i * 2);
    if (!coverageTableContains(d, t + covOffsetN, glyphData[glyphIndex + i])) {
      return false;
    }
  }

  return true;
}

// bl::OpenType::LayoutImpl - GSUB & GPOS - Chained Sequence Context Validation
// ============================================================================

/// `validate_chained_context_format1_2<ChainedSequenceLookupTable>()` -
/// [baseSize] is `ChainedSequenceLookupTable::kBaseSize`.
bool _validateChainedContextFormat1_2(
    _ValidationContext validator, Uint8List d, int t, int size, int baseSize) {
  if (_validateLookupWithCoverage(validator, d, t, size, baseSize) < 0) {
    return false;
  }

  final int ruleSetCount = rdU16(d, t + baseSize - 2);
  final int headerSize = baseSize + ruleSetCount * 2;

  if (size < headerSize) return false;

  final int ruleSetOffsetArray = t + baseSize;
  final int ruleSetRangeStart = headerSize;
  final int ruleSetRangeEnd = _u32(size - 4);

  for (int i = 0; i < ruleSetCount; i++) {
    final int ruleSetOffset = rdU16(d, ruleSetOffsetArray + i * 2);

    // Offsets are allowed to be null - this means that that
    // ChainedSequenceRuleSet must be ignored.
    if (ruleSetOffset == 0) continue;

    if (!(ruleSetOffset >= ruleSetRangeStart &&
        ruleSetOffset < ruleSetRangeEnd)) {
      return false;
    }

    final int rso = _clampOffset(ruleSetOffset, size);
    final int ruleSet = t + rso;
    final int ruleSetSize = size - rso;
    final int ruleCount = rdU16(d, ruleSet);

    if (ruleCount == 0) return false;

    final int ruleSetHeaderSize = 2 + ruleCount * 2;
    if (ruleSetSize < ruleSetHeaderSize) return false;

    final int ruleOffsetArray = ruleSet + 2;
    final int ruleRangeStart = ruleSetHeaderSize;
    final int ruleRangeEnd =
        _u32(ruleSetSize - GSubGPosTable.kChainedSequenceRuleBaseSize);

    for (int ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
      final int ruleOffset = rdU16(d, ruleOffsetArray + ruleIndex * 2);
      if (!(ruleOffset >= ruleRangeStart && ruleOffset < ruleRangeEnd)) {
        return false;
      }

      final int ro = _clampOffset(ruleOffset, ruleSetSize);
      final int rule = ruleSet + ro;
      final int ruleSize = ruleSetSize - ro;
      final int backtrackGlyphCount = rdU16(d, rule);

      // Verify there is a room for `backgrack_glyph_count +
      // backtrack_sequence + input_glyph_count`.
      final int inputGlyphOffset = 2 + backtrackGlyphCount * 2;
      if (ruleSize < inputGlyphOffset + 2) return false;

      final int inputGlyphCount = rdU16(d, rule + inputGlyphOffset);
      if (inputGlyphCount == 0) return false;

      // Verify there is a room for `input_glyph_count + input_sequence +
      // lookahead_glyph_count`.
      final int lookaheadOffset =
          inputGlyphOffset + 2 + (inputGlyphCount - 1) * 2;
      if (ruleSize < lookaheadOffset + 2) return false;

      // Verify there is a room for `lookahead_sequence +
      // lookup_record_count` (upstream doesn't skip the
      // `lookahead_glyph_count` field here).
      final int lookaheadGlyphCount = rdU16(d, rule + lookaheadOffset);
      final int lookupRecordOffset = lookaheadOffset + lookaheadGlyphCount * 2;
      if (ruleSize < lookupRecordOffset + 2) return false;

      final int lookupRecordCount = rdU16(d, rule + lookupRecordOffset);
      if (lookupRecordCount == 0) return false;

      if (!_validateSequenceLookupRecordArray(
          validator, d, rule + lookupRecordOffset + 2, lookupRecordCount)) {
        return false;
      }
    }
  }

  return true;
}

bool _validateChainedContextFormat1(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateChainedContextFormat1_2(
        validator, d, t, size, GSubGPosTable.kChainedSequenceContext1BaseSize);

bool _validateChainedContextFormat2(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (size < GSubGPosTable.kChainedSequenceContext2BaseSize) return false;

  // NOTE: Upstream computes the header size from `SequenceContext2` (8)
  // instead of `ChainedSequenceContext2` (12); kept as is.
  final int ruleSetCount = rdU16(d, t + 10);
  final int headerSize =
      GSubGPosTable.kSequenceContext2BaseSize + ruleSetCount * 2;
  final int rangeStart = headerSize;
  final int rangeEnd = size;

  if (size < headerSize) return false;

  final int backtrackClassDefOffset =
      rdU16(d, t + GSubGPosTable.chainedBacktrackClassDefOffset);
  final int inputClassDefOffset =
      rdU16(d, t + GSubGPosTable.chainedInputClassDefOffset);
  final int lookaheadClassDefOffset =
      rdU16(d, t + GSubGPosTable.chainedLookaheadClassDefOffset);

  if (!(backtrackClassDefOffset >= rangeStart &&
      backtrackClassDefOffset < rangeEnd)) {
    return false;
  }

  if (!(inputClassDefOffset >= rangeStart && inputClassDefOffset < rangeEnd)) {
    return false;
  }

  if (!(lookaheadClassDefOffset >= rangeStart &&
      lookaheadClassDefOffset < rangeEnd)) {
    return false;
  }

  if (!_validateClassDefTable(validator, d, t + backtrackClassDefOffset,
      size - backtrackClassDefOffset)) {
    return false;
  }

  if (!_validateClassDefTable(
      validator, d, t + inputClassDefOffset, size - inputClassDefOffset)) {
    return false;
  }

  if (!_validateClassDefTable(validator, d, t + lookaheadClassDefOffset,
      size - lookaheadClassDefOffset)) {
    return false;
  }

  return _validateChainedContextFormat1_2(
      validator, d, t, size, GSubGPosTable.kChainedSequenceContext2BaseSize);
}

bool _validateChainedContextFormat3(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (size < GSubGPosTable.kChainedSequenceContext3BaseSize) return false;

  final int backtrackGlyphCount = rdU16(d, t + 2);
  final int inputGlyphCountOffset = 4 + backtrackGlyphCount * 2;

  if (size < inputGlyphCountOffset + 2) return false;

  final int inputGlyphCount = rdU16(d, t + inputGlyphCountOffset);
  final int lookaheadGlyphCountOffset =
      inputGlyphCountOffset + 2 + inputGlyphCount * 2;

  if (size < lookaheadGlyphCountOffset + 2) return false;

  final int lookaheadGlyphCount = rdU16(d, t + lookaheadGlyphCountOffset);
  final int lookupRecordCountOffset =
      lookaheadGlyphCountOffset + 2 + lookaheadGlyphCount * 2;

  if (size < lookupRecordCountOffset + 2) return false;

  final int lookupRecordCount = rdU16(d, t + lookupRecordCountOffset);
  final int headerSize = lookupRecordCountOffset +
      2 +
      lookupRecordCount * GSubGPosTable.kSequenceLookupRecordBaseSize;

  if (lookupRecordCount == 0) return false;

  if (size < headerSize) return false;

  final int rangeStart = headerSize;
  final int rangeEnd = _u32(size - 2);

  final int backtrackCoverageOffsets = t + 4;
  final int inputGlyphCoverageOffsets = t + inputGlyphCountOffset + 2;
  final int lookaheadCoverageOffsets = t + lookaheadGlyphCountOffset + 2;

  if (!_validateCoverageTables(validator, d, t, size, backtrackCoverageOffsets,
      backtrackGlyphCount, rangeStart, rangeEnd)) {
    return false;
  }

  if (!_validateCoverageTables(validator, d, t, size, inputGlyphCoverageOffsets,
      inputGlyphCount, rangeStart, rangeEnd)) {
    return false;
  }

  if (!_validateCoverageTables(validator, d, t, size, lookaheadCoverageOffsets,
      lookaheadGlyphCount, rangeStart, rangeEnd)) {
    return false;
  }

  return _validateSequenceLookupRecordArray(
      validator, d, t + lookupRecordCountOffset + 2, lookupRecordCount);
}

// bl::OpenType::LayoutImpl - GSUB & GPOS - Chained Sequence Context Lookup
// ========================================================================

/// `ChainedMatchContext` (`back_glyph_ptr` / `ahead_glyph_ptr` are indexes
/// into [glyphData]).
final class _ChainedMatchContext {
  Uint8List d = _emptyData;
  int table = 0;
  int tableSize = 0;
  int firstGlyphMin = 0;
  int firstGlyphMax = 0;

  Uint32List glyphData = _emptyWords;
  int backGlyphPtr = 0;
  int aheadGlyphPtr = 0;

  int backGlyphCount = 0;
  int aheadGlyphCount = 0;
}

final Uint8List _emptyData = Uint8List(0);
final Uint32List _emptyWords = Uint32List(0);

@pragma('vm:prefer-inline')
bool _matchBackGlyphsFormat1(Uint8List d, Uint32List glyphData, int glyphPtr,
    int matchSequence, int count) {
  final int glyphStart = glyphPtr - count;

  while (glyphPtr != glyphStart) {
    if (glyphData[glyphPtr - 1] != rdU16(d, matchSequence)) return false;
    glyphPtr--;
    matchSequence += 2;
  }

  return true;
}

@pragma('vm:prefer-inline')
bool _matchBackGlyphsFormat2(Uint8List d, Uint32List glyphData, int glyphPtr,
    int matchSequence, int count, ClassDefTableIterator cdIt, int cdFmt) {
  final int glyphStart = glyphPtr - count;

  while (glyphPtr != glyphStart) {
    final int glyphId = glyphData[glyphPtr - 1];
    final int classValue = rdU16(d, matchSequence);

    if (!cdIt.matchGlyphClass(cdFmt, glyphId, classValue)) return false;

    glyphPtr--;
    matchSequence += 2;
  }

  return true;
}

@pragma('vm:prefer-inline')
bool _matchBackGlyphsFormat3(Uint8List d, int mainTable, Uint32List glyphData,
    int glyphPtr, int backtrackCoverageOffsetArray, int count) {
  for (int i = 0; i < count; i++, glyphPtr--) {
    final int covOffset = rdU16(d, backtrackCoverageOffsetArray + i * 2);
    if (!coverageTableContains(d, mainTable + covOffset, glyphData[glyphPtr])) {
      return false;
    }
  }

  return true;
}

@pragma('vm:prefer-inline')
bool _matchAheadGlyphsFormat1(Uint8List d, Uint32List glyphData, int glyphPtr,
    int matchSequence, int count) {
  for (int i = 0; i < count; i++) {
    if (glyphData[glyphPtr + i] != rdU16(d, matchSequence + i * 2)) {
      return false;
    }
  }
  return true;
}

@pragma('vm:prefer-inline')
bool _matchAheadGlyphsFormat2(Uint8List d, Uint32List glyphData, int glyphPtr,
    int matchSequence, int count, ClassDefTableIterator cdIt, int cdFmt) {
  for (int i = 0; i < count; i++) {
    final int glyphId = glyphData[glyphPtr + i];
    final int classValue = rdU16(d, matchSequence + i * 2);

    if (!cdIt.matchGlyphClass(cdFmt, glyphId, classValue)) return false;
  }
  return true;
}

@pragma('vm:prefer-inline')
bool _matchAheadGlyphsFormat3(Uint8List d, int mainTable, Uint32List glyphData,
    int glyphPtr, int lookaheadCoverageOffsetArray, int count) {
  for (int i = 0; i < count; i++) {
    final int covOffset = rdU16(d, lookaheadCoverageOffsetArray + i * 2);
    if (!coverageTableContains(
        d, mainTable + covOffset, glyphData[glyphPtr + i])) {
      return false;
    }
  }

  return true;
}

/// `match_chained_sequence_rule_format1()` - [ruleOffsets] is absolute.
bool _matchChainedSequenceRuleFormat1(_ChainedMatchContext mCtx,
    int ruleOffsets, int ruleCount, _SequenceMatch matchOut) {
  final Uint8List d = mCtx.d;
  final Uint32List glyphData = mCtx.glyphData;

  for (int ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
    final int ruleOffset = rdU16(d, ruleOffsets + 2 + ruleIndex * 2);
    final int rule = ruleOffsets + ruleOffset;
    final int backtrackGlyphCount = rdU16(d, rule);

    final int inputGlyphOffset = 2 + backtrackGlyphCount * 2;
    final int inputGlyphCount = rdU16(d, rule + inputGlyphOffset);

    final int lookaheadOffset = inputGlyphOffset + 2 + inputGlyphCount * 2 - 2;

    // Multiple conditions merged into a single one that results in a branch.
    final int lookaheadGlyphCount = rdU16(d, rule + lookaheadOffset);
    if ((mCtx.backGlyphCount < backtrackGlyphCount) |
        (mCtx.aheadGlyphCount < inputGlyphCount + lookaheadGlyphCount)) {
      continue;
    }

    // Match backtrack glyphs, which are stored in reverse order in backtrack
    // array, index 0 describes the last glyph).
    if (!_matchBackGlyphsFormat1(
        d,
        glyphData,
        mCtx.backGlyphPtr + mCtx.backGlyphCount,
        rule + 2,
        backtrackGlyphCount)) {
      continue;
    }

    // Match input and lookahead glyphs.
    if (!_matchAheadGlyphsFormat1(d, glyphData, mCtx.aheadGlyphPtr,
        rule + inputGlyphOffset + 2, inputGlyphCount - 1)) {
      continue;
    }

    if (!_matchAheadGlyphsFormat1(
        d,
        glyphData,
        mCtx.aheadGlyphPtr + inputGlyphCount - 1,
        rule + lookaheadOffset + 2,
        lookaheadGlyphCount)) {
      continue;
    }

    final int lookupRecordOffset = lookaheadOffset + lookaheadGlyphCount * 2;
    final int lookupRecordCount = rdU16(d, rule + lookupRecordOffset);

    matchOut.set(
        inputGlyphCount, lookupRecordCount, rule + lookupRecordOffset + 2);
    return true;
  }

  return false;
}

/// `match_chained_sequence_rule_format2<kCD1Fmt, kCD2Fmt, kCD3Fmt>()`.
bool _matchChainedSequenceRuleFormat2(
    _ChainedMatchContext mCtx,
    int ruleOffsets,
    int ruleCount,
    ClassDefTableIterator cd1It,
    int cd1Fmt,
    ClassDefTableIterator cd2It,
    int cd2Fmt,
    ClassDefTableIterator cd3It,
    int cd3Fmt,
    _SequenceMatch matchOut) {
  final Uint8List d = mCtx.d;
  final Uint32List glyphData = mCtx.glyphData;

  for (int ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
    final int ruleOffset = rdU16(d, ruleOffsets + 2 + ruleIndex * 2);
    final int rule = ruleOffsets + ruleOffset;
    final int backtrackGlyphCount = rdU16(d, rule);

    final int inputGlyphOffset = 2 + backtrackGlyphCount * 2;
    final int inputGlyphCount = rdU16(d, rule + inputGlyphOffset);

    final int lookaheadOffset = inputGlyphOffset + 2 + inputGlyphCount * 2 - 2;

    // Multiple conditions merged into a single one that results in a branch.
    final int lookaheadGlyphCount = rdU16(d, rule + lookaheadOffset);
    if ((mCtx.backGlyphCount < backtrackGlyphCount) |
        (mCtx.aheadGlyphCount < inputGlyphCount + lookaheadGlyphCount)) {
      continue;
    }

    // Match backtrack glyphs, which are stored in reverse order in backtrack
    // array, index 0 describes the last glyph).
    if (!_matchBackGlyphsFormat2(
        d,
        glyphData,
        mCtx.backGlyphPtr + mCtx.backGlyphCount,
        rule + 2,
        backtrackGlyphCount,
        cd1It,
        cd1Fmt)) {
      continue;
    }

    // Match input and lookahead glyphs.
    if (!_matchAheadGlyphsFormat2(d, glyphData, mCtx.aheadGlyphPtr,
        rule + inputGlyphOffset + 2, inputGlyphCount - 1, cd2It, cd2Fmt)) {
      continue;
    }

    if (!_matchAheadGlyphsFormat2(
        d,
        glyphData,
        mCtx.aheadGlyphPtr + inputGlyphCount - 1,
        rule + lookaheadOffset + 2,
        lookaheadGlyphCount,
        cd3It,
        cd3Fmt)) {
      continue;
    }

    final int lookupRecordOffset = lookaheadOffset + lookaheadGlyphCount * 2;
    final int lookupRecordCount = rdU16(d, rule + lookupRecordOffset);

    matchOut.set(
        inputGlyphCount, lookupRecordCount, rule + lookupRecordOffset + 2);
    return true;
  }

  return false;
}

/// `match_chained_sequence_format1<kCovFmt>()` - [ruleSetOffsets] is the
/// absolute offset of the `Offset16` array.
bool _matchChainedSequenceFormat1(
    _ChainedMatchContext mCtx,
    int ruleSetOffsets,
    int ruleSetCount,
    CoverageTableIterator covIt,
    int covFmt,
    _SequenceMatch matchOut) {
  final int glyphId = mCtx.glyphData[mCtx.aheadGlyphPtr];
  if (glyphId < mCtx.firstGlyphMin || glyphId > mCtx.firstGlyphMax) {
    return false;
  }

  final int coverageIndex = covIt.find(covFmt, glyphId);
  if (coverageIndex < 0 || coverageIndex >= ruleSetCount) return false;

  final int ruleSetOffset = rdU16(mCtx.d, ruleSetOffsets + coverageIndex * 2);
  final int ruleOffsets = mCtx.table + ruleSetOffset;
  final int ruleCount = rdU16(mCtx.d, ruleOffsets);

  return _matchChainedSequenceRuleFormat1(
      mCtx, ruleOffsets, ruleCount, matchOut);
}

/// `match_chained_sequence_format2<kCovFmt, kCD1Fmt, kCD2Fmt, kCD3Fmt>()`.
bool _matchChainedSequenceFormat2(
    _ChainedMatchContext mCtx,
    int ruleSetOffsets,
    int ruleSetCount,
    CoverageTableIterator covIt,
    int covFmt,
    ClassDefTableIterator cd1It,
    int cd1Fmt,
    ClassDefTableIterator cd2It,
    int cd2Fmt,
    ClassDefTableIterator cd3It,
    int cd3Fmt,
    _SequenceMatch matchOut) {
  final int glyphId = mCtx.glyphData[mCtx.aheadGlyphPtr];
  if (glyphId < mCtx.firstGlyphMin || glyphId > mCtx.firstGlyphMax) {
    return false;
  }

  final int coverageIndex = covIt.find(covFmt, glyphId);
  if (coverageIndex < 0 || coverageIndex >= ruleSetCount) return false;

  final int ruleSetOffset = rdU16(mCtx.d, ruleSetOffsets + coverageIndex * 2);
  final int ruleOffsets = mCtx.table + ruleSetOffset;
  final int ruleCount = rdU16(mCtx.d, ruleOffsets);

  return _matchChainedSequenceRuleFormat2(mCtx, ruleOffsets, ruleCount, cd1It,
      cd1Fmt, cd2It, cd2Fmt, cd3It, cd3Fmt, matchOut);
}

/// `match_chained_sequence_format3()` - coverage offset arrays are absolute.
bool _matchChainedSequenceFormat3(
    _ChainedMatchContext mCtx,
    int backtrackCoverageOffsetArray,
    int backtrackGlyphCount,
    int inputCoverageOffsetArray,
    int inputGlyphCount,
    int lookaheadCoverageOffsetArray,
    int lookaheadGlyphCount,
    int firstGlyphMin,
    int firstGlyphMax,
    CoverageTableIterator cov0It,
    int cov0Fmt) {
  assert(mCtx.backGlyphCount >= backtrackGlyphCount);
  assert(mCtx.aheadGlyphCount >= inputGlyphCount + lookaheadGlyphCount);

  final Uint8List d = mCtx.d;
  final Uint32List glyphData = mCtx.glyphData;

  final int glyphId = glyphData[mCtx.aheadGlyphPtr];
  if (glyphId < firstGlyphMin || glyphId > firstGlyphMax) return false;

  if (cov0It.find(cov0Fmt, glyphId) < 0) return false;

  for (int i = 1; i < inputGlyphCount; i++) {
    final int covOffsetN = rdU16(d, inputCoverageOffsetArray + i * 2);
    if (!coverageTableContains(
        d, mCtx.table + covOffsetN, glyphData[mCtx.aheadGlyphPtr + i])) {
      return false;
    }
  }

  return _matchBackGlyphsFormat3(
          d,
          mCtx.table,
          glyphData,
          mCtx.backGlyphPtr + mCtx.backGlyphCount - 1,
          backtrackCoverageOffsetArray,
          backtrackGlyphCount) &&
      _matchAheadGlyphsFormat3(
          d,
          mCtx.table,
          glyphData,
          mCtx.aheadGlyphPtr + inputGlyphCount,
          lookaheadCoverageOffsetArray,
          lookaheadGlyphCount);
}

// bl::OpenType::LayoutImpl - GSUB - Lookup Type #1 - Single Substitution
// ======================================================================

bool _validateGSubLookupType1Format1(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateLookupWithCoverage(
        validator, d, t, size, GSubTable.kSingleSubst1BaseSize) >=
    0;

bool _validateGSubLookupType1Format2(
    _ValidationContext validator, Uint8List d, int t, int size) {
  final int coverageCount = _validateLookupWithCoverage(
      validator, d, t, size, GSubTable.kSingleSubst2BaseSize);
  if (coverageCount < 0) return false;

  final int glyphCount = rdU16(d, t + 4);
  final int headerSize = GSubTable.kSingleSubst2BaseSize + glyphCount * 2;

  if (size < headerSize) return false;

  // (upstream warns if `glyph_count < coverage_count`, but doesn't fail)
  return true;
}

BLResult _applyGSubLookupType1Format1(
    GSubContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  final Uint32List glyphData = ctx.glyphData;
  int glyphPtr = scopeIndex;
  final int glyphEnd = scopeEnd;

  // Cannot apply a lookup if there is no data to be processed.
  assert(glyphPtr != glyphEnd);

  final int glyphDelta = rdU16(d, t + 4);
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    final int glyphId = glyphData[glyphPtr];
    if (glyphId >= glyphMin && glyphId <= glyphMax) {
      if (covIt.find(covFmt, glyphId) >= 0) {
        glyphData[glyphPtr] = (glyphId + glyphDelta) & 0xFFFF;
      }
    }
  } while (++glyphPtr != glyphEnd);

  return BLResultCode.kSuccess;
}

BLResult _applyGSubLookupType1Format2(
    GSubContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  final Uint32List glyphData = ctx.glyphData;
  int glyphPtr = scopeIndex;
  final int glyphEnd = scopeEnd;

  // Cannot apply a lookup if there is no data to be processed.
  assert(glyphPtr != glyphEnd);

  final int substCount = rdU16(d, t + 4);
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    final int glyphId = glyphData[glyphPtr];
    if (glyphId >= glyphMin && glyphId <= glyphMax) {
      final int coverageIndex = covIt.find(covFmt, glyphId);
      if (coverageIndex >= 0 && coverageIndex < substCount) {
        glyphData[glyphPtr] =
            rdU16(d, t + GSubTable.kSingleSubst2BaseSize + coverageIndex * 2);
      }
    }
  } while (++glyphPtr != glyphEnd);

  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GSUB - Lookup Type #2 - Multiple Substitution
// ========================================================================

bool _validateGSubLookupType2Format1(
    _ValidationContext validator, Uint8List d, int t, int size) {
  final int coverageCount = _validateLookupWithCoverage(
      validator, d, t, size, GSubTable.kMultipleSubst1BaseSize);
  if (coverageCount < 0) return false;

  final int sequenceSetCount = rdU16(d, t + 4);
  final int headerSize =
      GSubTable.kMultipleSubst1BaseSize + sequenceSetCount * 2;

  if (size < headerSize) return false;

  // (upstream warns if `sequence_set_count < coverage_count`, but doesn't
  // fail)

  // Offsets to glyph sequences.
  final int offsetArray = t + GSubTable.kMultipleSubst1BaseSize;
  final int rangeStart = headerSize;
  final int rangeEnd = _u32(size - 4);

  for (int i = 0; i < sequenceSetCount; i++) {
    final int sequenceOffset = rdU16(d, offsetArray + i * 2);
    if (!(sequenceOffset >= rangeStart && sequenceOffset < rangeEnd)) {
      return false;
    }

    final int so = _clampOffset(sequenceOffset, size);
    final int sequence = t + so;
    final int sequenceSize = size - so;

    // NOTE: The OpenType specification explicitly forbids empty sequences
    // (aka removing glyphs), however, this is actually used in practice
    // (actually by fonts from MS), so we just allow it as others do...
    final int sequenceLength = rdU16(d, sequence);
    final int sequenceTableSize = 2 + sequenceLength * 2;

    // NOTE: Upstream fails when the sequence *fits* (the condition is
    // inverted), so MultipleSubst lookups having sequences are never
    // considered valid; kept as is.
    if (sequenceTableSize <= sequenceSize) return false;
  }

  return true;
}

// TODO: [OpenType] [SECURITY] What if the glyph contains kSeqMask???
BLResult _applyGSubLookupType2Format1(
    GSubContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  const int kSequenceMarker = 0x80000000;

  Uint32List glyphData = ctx.glyphData;
  int glyphInPtr = scopeIndex;
  final int glyphInEnd = scopeEnd;

  // Cannot apply a lookup if there is no data to be processed.
  assert(glyphInPtr != glyphInEnd);

  final int sequenceSetCount = rdU16(d, t + 4);

  int replacedGlyphCount = 0;
  int replacedSequenceSize = 0;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    final int glyphId = glyphData[glyphInPtr];
    if (glyphId >= glyphMin && glyphId <= glyphMax) {
      final int coverageIndex = covIt.find(covFmt, glyphId);
      if (coverageIndex >= 0 && coverageIndex < sequenceSetCount) {
        final int sequenceOffset =
            rdU16(d, t + GSubTable.kMultipleSubst1BaseSize + coverageIndex * 2);
        final int sequenceLength = rdU16(d, t + sequenceOffset);

        glyphData[glyphInPtr] = sequenceOffset | kSequenceMarker;
        replacedGlyphCount++;
        replacedSequenceSize += sequenceLength;
      }
    }
  } while (++glyphInPtr != glyphInEnd);

  // Not a single match if zero.
  if (replacedGlyphCount == 0) return BLResultCode.kSuccess;

  // We could be only processing a range withing the work buffer, thus it's
  // not safe to reuse `glyph_in_ptr`.
  glyphInPtr = ctx.size;

  const int glyphInStart = 0;
  final Uint32List glyphInData = glyphData;
  final Uint32List infoInData = ctx.infoData;
  int infoInPtr = ctx.size;

  final int sizeAfter = ctx.size - replacedGlyphCount + replacedSequenceSize;
  final BLResult r = ctx.ensureWorkBuffer(sizeAfter);
  if (r != BLResultCode.kSuccess) return r;

  glyphData = ctx.glyphData;
  final Uint32List infoData = ctx.infoData;
  int glyphOutPtr = sizeAfter;
  int infoOutPtr = sizeAfter;

  // Second loop applies all matches that were found and marked.
  //
  // NOTE: Upstream writes the marked glyph and then its sequence before it,
  // so it needs one more slot per replaced glyph than allocated; kept as is
  // (unreachable, see `_validateGSubLookupType2Format1()`).
  do {
    final int glyphId = glyphInData[--glyphInPtr];
    glyphData[--glyphOutPtr] = glyphId;
    --infoInPtr;
    --infoOutPtr;
    infoData[infoOutPtr * 2] = infoInData[infoInPtr * 2];
    infoData[infoOutPtr * 2 + 1] = infoInData[infoInPtr * 2 + 1];

    if ((glyphId & kSequenceMarker) != 0) {
      final int sequenceOffset = glyphId & ~kSequenceMarker;
      int sequenceLength = rdU16(d, t + sequenceOffset);
      final int sequenceData = t + sequenceOffset + 2;

      glyphOutPtr -= sequenceLength;
      infoOutPtr -= sequenceLength;

      while (sequenceLength != 0) {
        sequenceLength--;
        glyphData[glyphOutPtr + sequenceLength] =
            rdU16(d, sequenceData + sequenceLength * 2);
        infoData[(infoOutPtr + sequenceLength) * 2] = infoInData[infoInPtr * 2];
        infoData[(infoOutPtr + sequenceLength) * 2 + 1] =
            infoInData[infoInPtr * 2 + 1];
      }
    }
  } while (glyphInPtr != glyphInStart);

  assert(glyphOutPtr == 0);
  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GSUB - Lookup Type #3 - Alternate Substitution
// =========================================================================

bool _validateGSubLookupType3Format1(
    _ValidationContext validator, Uint8List d, int t, int size) {
  final int coverageCount = _validateLookupWithCoverage(
      validator, d, t, size, GSubTable.kAlternateSubst1BaseSize);
  if (coverageCount < 0) return false;

  final int alternateSetCount = rdU16(d, t + 4);
  final int headerSize =
      GSubTable.kAlternateSubst1BaseSize + alternateSetCount * 2;

  if (size < headerSize) return false;

  // Offsets to AlternateSet tables.
  final int offsetArray = t + GSubTable.kAlternateSubst1BaseSize;
  final int rangeStart = headerSize;
  final int rangeEnd = _u32(size - 4);

  // (upstream warns if `alternate_set_count < coverage_count`, but doesn't
  // fail)

  for (int i = 0; i < alternateSetCount; i++) {
    final int offset = rdU16(d, offsetArray + i * 2);
    if (!(offset >= rangeStart && offset < rangeEnd)) return false;

    final int alternateSetLength = rdU16(d, t + offset);

    // Specification forbids an empty AlternateSet.
    if (alternateSetLength == 0) return false;

    final int alternateSetTableEnd = offset + 2 + alternateSetLength * 2;
    if (alternateSetTableEnd > size) return false;
  }

  return true;
}

BLResult _applyGSubLookupType3Format1(
    GSubContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  final Uint32List glyphData = ctx.glyphData;
  int glyphPtr = scopeIndex;
  final int glyphEnd = scopeEnd;

  // Cannot apply a lookup if there is no data to be processed.
  assert(glyphPtr != glyphEnd);

  final int alternateSetCount = rdU16(d, t + 4);
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  // TODO: [OpenType] Not sure how the index should be selected
  // (AlternateSubst1).
  const int selectedIndex = 0;

  do {
    final int glyphId = glyphData[glyphPtr];
    if (glyphId >= glyphMin && glyphId <= glyphMax) {
      final int coverageIndex = covIt.find(covFmt, glyphId);
      if (coverageIndex >= 0 && coverageIndex < alternateSetCount) {
        final int alternateSetOffset = rdU16(
            d, t + GSubTable.kAlternateSubst1BaseSize + coverageIndex * 2);

        final int alts = t + alternateSetOffset + 2;
        final int altGlyphCount = rdU16(d, alts - 2);

        final int altGlyphIndex = selectedIndex % altGlyphCount;
        glyphData[glyphPtr] = rdU16(d, alts + altGlyphIndex * 2);
      }
    }
  } while (++glyphPtr != glyphEnd);

  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GSUB - Lookup Type #4 - Ligature Substitution
// ========================================================================

bool _validateGSubLookupType4Format1(
    _ValidationContext validator, Uint8List d, int t, int size) {
  final int coverageCount = _validateLookupWithCoverage(
      validator, d, t, size, GSubTable.kLigatureSubst1BaseSize);
  if (coverageCount < 0) return false;

  final int ligatureSetCount = rdU16(d, t + 4);
  final int headerSize =
      GSubTable.kLigatureSubst1BaseSize + ligatureSetCount * 2;

  if (size < headerSize) return false;

  // (upstream warns if `ligature_set_count < coverage_count`, but doesn't
  // fail)

  // Offsets to LigatureSet tables.
  final int ligatureSetOffsetArray = t + GSubTable.kLigatureSubst1BaseSize;
  final int ligatureSetRangeStart = headerSize;
  final int ligatureSetRangeEnd = _u32(size - 4);

  for (int i = 0; i < ligatureSetCount; i++) {
    final int ligatureSetOffset = rdU16(d, ligatureSetOffsetArray + i * 2);
    if (!(ligatureSetOffset >= ligatureSetRangeStart &&
        ligatureSetOffset < ligatureSetRangeEnd)) {
      return false;
    }

    final int lso = _clampOffset(ligatureSetOffset, size);
    final int ligatureSet = t + lso;
    final int ligatureSetSize = size - lso;

    final int ligatureCount = rdU16(d, ligatureSet);
    if (ligatureCount == 0) return false;

    final int ligatureSetHeaderSize = 2 + ligatureCount * 2;
    if (ligatureSetSize < ligatureSetHeaderSize) return false;

    final int ligatureOffsetArray = ligatureSet + 2;
    final int ligatureRangeStart = ligatureSetHeaderSize;
    final int ligatureRangeEnd = _u32(ligatureSetSize - 6);

    for (int ligatureIndex = 0;
        ligatureIndex < ligatureCount;
        ligatureIndex++) {
      final int ligatureOffset =
          rdU16(d, ligatureOffsetArray + ligatureIndex * 2);
      if (!(ligatureOffset >= ligatureRangeStart &&
          ligatureOffset < ligatureRangeEnd)) {
        return false;
      }

      final int lo = _clampOffset(ligatureOffset, ligatureSetSize);
      final int ligature = ligatureSet + lo;
      final int ligatureSize = ligatureSetSize - lo;

      final int componentCount = rdU16(d, ligature + 2);
      if (componentCount < 2) return false;

      final int ligatureTableSize = 2 + componentCount * 2;
      if (ligatureSize < ligatureTableSize) return false;
    }
  }

  return true;
}

/// Output of [_matchLigature] (`ligature_glyph_id_out`).
int _ligatureGlyphIdOut = 0;

/// Output of [_matchLigature] (`ligature_glyph_count`).
int _ligatureGlyphCountOut = 0;

/// `match_ligature()` - [ligatureOffsets] is the absolute offset of the
/// LigatureSet (`Array16<Offset16>`).
@pragma('vm:prefer-inline')
bool _matchLigature(Uint8List d, int ligatureOffsets, int ligatureCount,
    Uint32List inGlyphData, int inGlyphIndex, int maxGlyphCount) {
  // Ligatures are ordered by preference. This means we have to go one by
  // one.
  for (int i = 0; i < ligatureCount; i++) {
    final int ligatureOffset = rdU16(d, ligatureOffsets + 2 + i * 2);
    final int ligature = ligatureOffsets + ligatureOffset;

    final int ligatureGlyphCount = rdU16(d, ligature + 2);
    _ligatureGlyphCountOut = ligatureGlyphCount;
    if (ligatureGlyphCount > maxGlyphCount) continue;

    // This is safe - a single Ligature is 4 bytes +
    // GlyphId[ligature_glyph_count - 1]. MaxLigOffset is 4 bytes less than
    // the end to include the header, so we only have to include
    // `ligature_glyph_count * 2u` to verify we won't read beyond.
    int glyphIndex = 1;
    for (;;) {
      final int glyphA = rdU16(d, ligature + 4 + (glyphIndex - 1) * 2);
      final int glyphB = inGlyphData[inGlyphIndex + glyphIndex];

      if (glyphA != glyphB) break;

      if (++glyphIndex < ligatureGlyphCount) continue;

      _ligatureGlyphIdOut = rdU16(d, ligature);
      return true;
    }
  }

  return false;
}

BLResult _applyGSubLookupType4Format1(
    GSubContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  final Uint32List glyphData = ctx.glyphData;
  final Uint32List infoData = ctx.infoData;

  int glyphInPtr = scopeIndex;
  final int glyphInEnd = ctx.size;
  final int glyphInEndScope = scopeEnd;

  // Cannot apply a lookup if there is no data to be processed.
  assert(glyphInPtr != glyphInEndScope);

  final int ligatureSetCount = rdU16(d, t + 4);
  final int ligatureSetOffsetArray = t + GSubTable.kLigatureSubst1BaseSize;

  // Find the first ligature - if no ligature is matched, no buffer operation
  // will be performed.
  int glyphOutPtr = 0;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  for (;;) {
    final int glyphId = glyphData[glyphInPtr];
    if (glyphId >= glyphMin && glyphId <= glyphMax) {
      final int coverageIndex = covIt.find(covFmt, glyphId);
      if (coverageIndex >= 0 && coverageIndex < ligatureSetCount) {
        final int ligatureSetOffset =
            rdU16(d, ligatureSetOffsetArray + coverageIndex * 2);

        final int ligatureOffsets = t + ligatureSetOffset;
        final int ligatureCount = rdU16(d, ligatureOffsets);

        if (_matchLigature(d, ligatureOffsets, ligatureCount, glyphData,
            glyphInPtr, glyphInEnd - glyphInPtr)) {
          glyphData[glyphInPtr] = _ligatureGlyphIdOut;
          glyphOutPtr = glyphInPtr + 1;

          glyphInPtr += _ligatureGlyphCountOut;
          break;
        }
      }
    }

    if (++glyphInPtr == glyphInEndScope) return BLResultCode.kSuccess;
  }

  // Secondary loop - applies the replacement in-place - the buffer will end
  // up having less glyphs.
  int infoInPtr = glyphInPtr;
  int infoOutPtr = glyphOutPtr;

  // These is only a single possible match if the scope is only a single
  // index (nested lookups) - the scope is always a range here.
  while (glyphInPtr != glyphInEndScope) {
    final int glyphId = glyphData[glyphInPtr];
    if (glyphId >= glyphMin && glyphId <= glyphMax) {
      final int coverageIndex = covIt.find(covFmt, glyphId);
      if (coverageIndex >= 0 && coverageIndex < ligatureSetCount) {
        final int ligatureSetOffset =
            rdU16(d, ligatureSetOffsetArray + coverageIndex * 2);

        final int ligatureOffsets = t + ligatureSetOffset;
        final int ligatureCount = rdU16(d, ligatureOffsets);

        if (_matchLigature(d, ligatureOffsets, ligatureCount, glyphData,
            glyphInPtr, glyphInEnd - glyphInPtr)) {
          glyphData[glyphOutPtr++] = _ligatureGlyphIdOut;
          infoData[infoOutPtr * 2] = infoData[infoInPtr * 2];
          infoData[infoOutPtr * 2 + 1] = infoData[infoInPtr * 2 + 1];
          infoOutPtr++;

          glyphInPtr += _ligatureGlyphCountOut;
          infoInPtr += _ligatureGlyphCountOut;
          continue;
        }
      }
    }

    glyphData[glyphOutPtr++] = glyphId;
    infoData[infoOutPtr * 2] = infoData[infoInPtr * 2];
    infoData[infoOutPtr * 2 + 1] = infoData[infoInPtr * 2 + 1];
    infoOutPtr++;

    glyphInPtr++;
    infoInPtr++;
  }

  while (glyphInPtr != glyphInEnd) {
    glyphData[glyphOutPtr++] = glyphData[glyphInPtr++];
    infoData[infoOutPtr * 2] = infoData[infoInPtr * 2];
    infoData[infoOutPtr * 2 + 1] = infoData[infoInPtr * 2 + 1];
    infoOutPtr++;
    infoInPtr++;
  }

  ctx.truncate(glyphOutPtr);
  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GSUB - Nested Lookups
// ================================================

// TODO: [OpenType] GSUB nested lookups (`apply_gsubNestedLookup()` is empty
// upstream).

// bl::OpenType::LayoutImpl - GSUB - Lookup Type #5 - Context Substitution
// =======================================================================

bool _validateGSubLookupType5Format1(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateContextFormat1(validator, d, t, size);

bool _validateGSubLookupType5Format2(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateContextFormat2(validator, d, t, size);

bool _validateGSubLookupType5Format3(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateContextFormat3(validator, d, t, size);

BLResult _applyGSubLookupType5Format1(
    GSubContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  final int ruleSetCount = rdU16(d, t + 4);

  final Uint32List glyphData = ctx.glyphData;
  int glyphInPtr = scopeIndex;
  final int glyphInEnd = scopeEnd;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  while (glyphInPtr != glyphInEnd) {
    if (_matchSequenceFormat1(
        d,
        t,
        ruleSetCount,
        glyphMin,
        glyphMax,
        covIt,
        covFmt,
        glyphData,
        glyphInPtr,
        glyphInEnd - glyphInPtr,
        _sequenceMatch)) {
      // TODO: [OpenType] Context MATCH
    }

    glyphInPtr++;
  }

  return BLResultCode.kSuccess;
}

BLResult _applyGSubLookupType5Format2(
    GSubContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt,
    ClassDefTableIterator cdIt,
    int cdFmt) {
  assert(scopeEnd <= ctx.size);

  final int ruleSetCount = rdU16(d, t + 6);

  final Uint32List glyphData = ctx.glyphData;
  int glyphInPtr = scopeIndex;
  final int glyphInEnd = scopeEnd;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  // NOTE: Upstream increments `glyph_in_end` instead of `glyph_in_ptr` (the
  // loop never terminates, but has no side effects and is removed by the
  // optimizer); the port advances `glyph_in_ptr`.
  while (glyphInPtr != glyphInEnd) {
    if (_matchSequenceFormat2(
        d,
        t,
        ruleSetCount,
        glyphMin,
        glyphMax,
        covIt,
        covFmt,
        cdIt,
        cdFmt,
        glyphData,
        glyphInPtr,
        glyphInEnd - glyphInPtr,
        _sequenceMatch)) {
      // TODO: [OpenType] Context MATCH
    }

    glyphInPtr++;
  }

  return BLResultCode.kSuccess;
}

BLResult _applyGSubLookupType5Format3(GSubContext ctx, Uint8List d, int t,
    int tSize, int scopeIndex, int scopeEnd, int flags) {
  assert(scopeEnd <= ctx.size);

  final int glyphCount = rdU16(d, t + 2);
  if (glyphCount < scopeEnd - scopeIndex) return BLResultCode.kSuccess;

  final int coverageOffsetArray = t + GSubGPosTable.kSequenceContext3BaseSize;

  final CoverageTableIterator cov0It = _cov0It;
  final int cov0Off = rdU16(d, coverageOffsetArray);
  final int cov0Fmt = cov0It.init(d, t + cov0Off, _u32(tSize - cov0Off));
  final int glyphMin = cov0It.minGlyphId(cov0Fmt);
  final int glyphMax = cov0It.maxGlyphId(cov0Fmt);

  final Uint32List glyphData = ctx.glyphData;
  int glyphInPtr = scopeIndex;
  final int glyphInEnd = scopeEnd;

  // NOTE: Upstream checks `glyph_count < scope.size()` (reversed) and then
  // loops from `glyph_in_ptr` to `glyph_in_end - glyph_count`, which is not
  // after it - the loop doesn't terminate and reads out of bounds, but has
  // no side effects and is removed by the optimizer. The port only matches
  // in-bounds positions.
  while (glyphInPtr + glyphCount <= glyphInEnd) {
    if (_matchSequenceFormat3(d, t, coverageOffsetArray, glyphMin, glyphMax,
        cov0It, cov0Fmt, glyphData, glyphInPtr, glyphCount)) {
      // TODO: [OpenType] Context MATCH
    }
    glyphInPtr++;
  }

  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GSUB - Lookup Type #6 - Chained Context
// ==================================================================

bool _validateGSubLookupType6Format1(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateChainedContextFormat1(validator, d, t, size);

bool _validateGSubLookupType6Format2(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateChainedContextFormat2(validator, d, t, size);

bool _validateGSubLookupType6Format3(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateChainedContextFormat3(validator, d, t, size);

final _ChainedMatchContext _mCtx = _ChainedMatchContext();

_ChainedMatchContext _initChainedMatchContext(
    Uint8List d,
    int t,
    int tSize,
    int firstGlyphMin,
    int firstGlyphMax,
    Uint32List glyphData,
    int scopeIndex,
    int scopeEnd) {
  final _ChainedMatchContext mCtx = _mCtx;
  mCtx.d = d;
  mCtx.table = t;
  mCtx.tableSize = tSize;
  mCtx.firstGlyphMin = firstGlyphMin;
  mCtx.firstGlyphMax = firstGlyphMax;
  mCtx.glyphData = glyphData;
  mCtx.backGlyphPtr = 0;
  mCtx.aheadGlyphPtr = scopeIndex;
  mCtx.backGlyphCount = scopeIndex;
  mCtx.aheadGlyphCount = scopeEnd - scopeIndex;
  return mCtx;
}

BLResult _applyGSubLookupType6Format1(
    GSubContext ctx,
    Uint8List d,
    int t,
    int tSize,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);
  assert(scopeIndex < scopeEnd);

  final int ruleSetCount = rdU16(d, t + 4);

  final _ChainedMatchContext mCtx = _initChainedMatchContext(
      d,
      t,
      tSize,
      covIt.minGlyphId(covFmt),
      covIt.maxGlyphId(covFmt),
      ctx.glyphData,
      scopeIndex,
      scopeEnd);

  final int ruleSetOffsets = t + GSubGPosTable.kChainedSequenceContext1BaseSize;
  do {
    if (_matchChainedSequenceFormat1(
        mCtx, ruleSetOffsets, ruleSetCount, covIt, covFmt, _sequenceMatch)) {
      // TODO: [OpenType] Context MATCH
    }
    mCtx.aheadGlyphPtr++;
    mCtx.backGlyphCount++;
  } while (--mCtx.aheadGlyphCount != 0);

  return BLResultCode.kSuccess;
}

BLResult _applyGSubLookupType6Format2(
    GSubContext ctx,
    Uint8List d,
    int t,
    int tSize,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt,
    ClassDefTableIterator cd1It,
    int cd1Fmt,
    ClassDefTableIterator cd2It,
    int cd2Fmt,
    ClassDefTableIterator cd3It,
    int cd3Fmt) {
  assert(scopeEnd <= ctx.size);
  assert(scopeIndex < scopeEnd);

  final int ruleSetCount = rdU16(d, t + 10);

  final _ChainedMatchContext mCtx = _initChainedMatchContext(
      d,
      t,
      tSize,
      covIt.minGlyphId(covFmt),
      covIt.maxGlyphId(covFmt),
      ctx.glyphData,
      scopeIndex,
      scopeEnd);

  final int ruleSetOffsets = t + GSubGPosTable.kChainedSequenceContext2BaseSize;
  do {
    if (_matchChainedSequenceFormat2(mCtx, ruleSetOffsets, ruleSetCount, covIt,
        covFmt, cd1It, cd1Fmt, cd2It, cd2Fmt, cd3It, cd3Fmt, _sequenceMatch)) {
      // TODO: [OpenType] Context MATCH
    }
    mCtx.aheadGlyphPtr++;
    mCtx.backGlyphCount++;
  } while (--mCtx.aheadGlyphCount != 0);

  return BLResultCode.kSuccess;
}

/// Shared by GSUB lookup type 6 format 3 and GPOS lookup type 8 format 3
/// (the matching parts are identical, both lookups only match upstream).
void _matchChainedContextFormat3(Uint8List d, int t, int tSize,
    Uint32List glyphData, int ctxSize, int scopeIndex, int scopeEnd) {
  final int backtrackGlyphCount = rdU16(d, t + 2);
  final int inputOffset = 4 + backtrackGlyphCount * 2;

  final int inputGlyphCount = rdU16(d, t + inputOffset);
  final int lookaheadOffset = inputOffset + 2 + inputGlyphCount * 2;

  final int lookaheadGlyphCount = rdU16(d, t + lookaheadOffset);

  // Restrict scope in a way so we would never underflow/overflow glyph
  // buffer when matching backtrack/lookahead glyphs.
  final int inputAndLookaheadGlyphCount = inputGlyphCount + lookaheadGlyphCount;
  if (scopeIndex < backtrackGlyphCount) scopeIndex = backtrackGlyphCount;
  final int limit = ctxSize - inputAndLookaheadGlyphCount;
  if (limit >= 0 && scopeEnd > limit) scopeEnd = limit;

  // Bail if the buffer or the scope is too small for this chained context
  // substitution.
  if (scopeEnd - scopeIndex < inputAndLookaheadGlyphCount ||
      scopeIndex >= scopeEnd) {
    return;
  }

  final int backtrackCoverageOffsets = t + 4;
  final int inputCoverageOffsets = t + inputOffset + 2;
  final int lookaheadCoverageOffsets = t + lookaheadOffset + 2;

  final CoverageTableIterator cov0It = _cov0It;
  final int cov0Off = rdU16(d, inputCoverageOffsets);
  final int cov0Fmt = cov0It.init(d, t + cov0Off, _u32(tSize - cov0Off));
  final int firstGlyphMin = cov0It.minGlyphId(cov0Fmt);
  final int firstGlyphMax = cov0It.maxGlyphId(cov0Fmt);

  final _ChainedMatchContext mCtx = _initChainedMatchContext(d, t, tSize,
      firstGlyphMin, firstGlyphMax, glyphData, scopeIndex, scopeEnd);

  // NOTE: The loop condition is `--ahead_glyph_count >= count` (size_t)
  // upstream; the port also stops at zero (an input and lookahead count of
  // zero would never terminate upstream - no side effects either).
  do {
    if (_matchChainedSequenceFormat3(
        mCtx,
        backtrackCoverageOffsets,
        backtrackGlyphCount,
        inputCoverageOffsets,
        inputGlyphCount,
        lookaheadCoverageOffsets,
        lookaheadGlyphCount,
        firstGlyphMin,
        firstGlyphMax,
        cov0It,
        cov0Fmt)) {
      // TODO: [OpenType] Context MATCH / GPOS nested lookups (both are
      // no-ops upstream).
    }
    mCtx.backGlyphCount++;
    mCtx.aheadGlyphPtr++;
  } while (mCtx.aheadGlyphCount != 0 &&
      --mCtx.aheadGlyphCount >= inputAndLookaheadGlyphCount);
}

BLResult _applyGSubLookupType6Format3(GSubContext ctx, Uint8List d, int t,
    int tSize, int scopeIndex, int scopeEnd, int flags) {
  assert(scopeEnd <= ctx.size);
  _matchChainedContextFormat3(
      d, t, tSize, ctx.glyphData, ctx.size, scopeIndex, scopeEnd);
  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GSUB - Lookup Type #8 - Reverse Chained Context
// ==========================================================================

bool _validateGSubLookupType8Format1(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (size < GSubTable.kReverseChainedSingleSubst1BaseSize) return false;

  final int backtrackGlyphCount = rdU16(d, t + 4);
  final int lookaheadOffset = 6 + backtrackGlyphCount * 2;

  if (size < lookaheadOffset + 2) return false;

  final int lookaheadGlyphCount = rdU16(d, t + lookaheadOffset);
  final int substOffset = lookaheadOffset + 2 + lookaheadGlyphCount * 2;

  if (size < substOffset + 2) return false;

  final int substGlyphCount = rdU16(d, t + substOffset);
  final int headerSize = substOffset + 2 + substGlyphCount * 2;

  if (size < headerSize) return false;

  final int rangeStart = headerSize;
  final int rangeEnd = size;
  final int coverageOffset = rdU16(d, t + 2);

  if (!(coverageOffset >= rangeStart && coverageOffset < rangeEnd)) {
    return false;
  }

  final int co = _clampOffset(coverageOffset, size);
  final int coverageCount =
      _validateCoverageTable(validator, d, t + co, size - co);
  if (coverageCount < 0) return false;

  if (coverageCount != substGlyphCount) return false;

  if (!_validateCoverageTables(validator, d, t, size, t + 6,
      backtrackGlyphCount, rangeStart, rangeEnd)) {
    return false;
  }

  if (!_validateCoverageTables(validator, d, t, size, t + lookaheadOffset + 2,
      lookaheadGlyphCount, rangeStart, rangeEnd)) {
    return false;
  }

  return true;
}

BLResult _applyGSubLookupType8Format1(GSubContext ctx, Uint8List d, int t,
    int tSize, int scopeIndex, int scopeEnd, int flags) {
  assert(scopeEnd <= ctx.size);

  final int backtrackGlyphCount = rdU16(d, t + 4);
  final int lookaheadOffset = 6 + backtrackGlyphCount * 2;

  final int lookaheadGlyphCount = rdU16(d, t + lookaheadOffset);
  final int substOffset = lookaheadOffset + 2 + lookaheadGlyphCount * 2;

  // Restrict scope in a way so we would never underflow/overflow glyph
  // buffer when matching backtrack/lookahead glyphs (`size_t` arithmetic: a
  // negative limit wraps and doesn't restrict the end).
  if (scopeIndex < backtrackGlyphCount) scopeIndex = backtrackGlyphCount;
  final int limit = ctx.size - lookaheadGlyphCount - 1;
  if (limit >= 0 && scopeEnd > limit) scopeEnd = limit;

  // Bail if the buffer or the scope is too small for this chained context
  // substitution.
  if (ctx.size < lookaheadGlyphCount || scopeIndex >= scopeEnd) {
    return BLResultCode.kSuccess;
  }

  final int substGlyphCount = rdU16(d, t + substOffset);

  final int backtrackCoverageOffsets = t + 6;
  final int lookaheadCoverageOffsets = t + lookaheadOffset + 2;
  final int substGlyphIds = t + substOffset + 2;

  final CoverageTableIterator covIt = _cov0It;
  final int covOff = rdU16(d, t + 2);
  final int covFmt = covIt.init(d, t + covOff, _u32(tSize - covOff));
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  final Uint32List glyphData = ctx.glyphData;
  int i = scopeEnd;
  final int scopeBegin = scopeIndex;

  do {
    final int glyphId = glyphData[--i];

    if (glyphId < glyphMin || glyphId > glyphMax) continue;

    final int coverageIndex = covIt.find(covFmt, glyphId);
    if (coverageIndex < 0 || coverageIndex >= substGlyphCount) continue;

    if (!_matchBackGlyphsFormat3(d, t, glyphData, i - 1,
        backtrackCoverageOffsets, backtrackGlyphCount)) {
      continue;
    }

    if (!_matchAheadGlyphsFormat3(d, t, glyphData, i + 1,
        lookaheadCoverageOffsets, lookaheadGlyphCount)) {
      continue;
    }

    glyphData[i] = rdU16(d, substGlyphIds + coverageIndex * 2);
  } while (i != scopeBegin);

  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GSUB - Dispatch
// ==========================================

bool _validateGSubLookup(_ValidationContext validator, Uint8List d, int t,
    int size, int typeAndFormat) {
  switch (typeAndFormat) {
    case GSubLookupAndFormat.kType1Format1:
      return _validateGSubLookupType1Format1(validator, d, t, size);
    case GSubLookupAndFormat.kType1Format2:
      return _validateGSubLookupType1Format2(validator, d, t, size);
    case GSubLookupAndFormat.kType2Format1:
      return _validateGSubLookupType2Format1(validator, d, t, size);
    case GSubLookupAndFormat.kType3Format1:
      return _validateGSubLookupType3Format1(validator, d, t, size);
    case GSubLookupAndFormat.kType4Format1:
      return _validateGSubLookupType4Format1(validator, d, t, size);
    case GSubLookupAndFormat.kType5Format1:
      return _validateGSubLookupType5Format1(validator, d, t, size);
    case GSubLookupAndFormat.kType5Format2:
      return _validateGSubLookupType5Format2(validator, d, t, size);
    case GSubLookupAndFormat.kType5Format3:
      return _validateGSubLookupType5Format3(validator, d, t, size);
    case GSubLookupAndFormat.kType6Format1:
      return _validateGSubLookupType6Format1(validator, d, t, size);
    case GSubLookupAndFormat.kType6Format2:
      return _validateGSubLookupType6Format2(validator, d, t, size);
    case GSubLookupAndFormat.kType6Format3:
      return _validateGSubLookupType6Format3(validator, d, t, size);
    case GSubLookupAndFormat.kType8Format1:
      return _validateGSubLookupType8Format1(validator, d, t, size);
    default:
      return false;
  }
}

// Iterators used by lookup dispatch (upstream has them on the stack).
final CoverageTableIterator _covIt = CoverageTableIterator();
final CoverageTableIterator _cov0It = CoverageTableIterator();
final ClassDefTableIterator _cd1It = ClassDefTableIterator();
final ClassDefTableIterator _cd2It = ClassDefTableIterator();
final ClassDefTableIterator _cd3It = ClassDefTableIterator();

/// Inits [it] with the coverage table at offset [field] of the lookup
/// (`cov_it.init(table.sub_table(table->coverage_offset()))`) and returns
/// its format.
@pragma('vm:prefer-inline')
int _initCoverageAt(
    CoverageTableIterator it, Uint8List d, int t, int tSize, int field) {
  final int o = _clampOffset(rdU16(d, t + field), tSize);
  return it.init(d, t + o, tSize - o);
}

/// `cd_it.init(table.sub_table(offset_field))`.
@pragma('vm:prefer-inline')
int _initClassDefAt(
    ClassDefTableIterator it, Uint8List d, int t, int tSize, int field) {
  final int o = _clampOffset(rdU16(d, t + field), tSize);
  return it.init(d, t + o, tSize - o);
}

/// Format used by `BL_APPLY_WITH_COVERAGE` (`FN<1>` if the format is 1,
/// `FN<2>` otherwise).
@pragma('vm:prefer-inline')
int _covTemplateFormat(int format) => format == 1 ? 1 : 2;

BLResult _applyGSubLookup(GSubContext ctx, Uint8List d, int t, int tSize,
    int typeAndFormat, int scopeIndex, int scopeEnd, int flags) {
  BLResult result = BLResultCode.kSuccess;

  switch (typeAndFormat) {
    case GSubLookupAndFormat.kType1Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGSubLookupType1Format1(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GSubLookupAndFormat.kType1Format2:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGSubLookupType1Format2(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GSubLookupAndFormat.kType2Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGSubLookupType2Format1(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GSubLookupAndFormat.kType3Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGSubLookupType3Format1(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GSubLookupAndFormat.kType4Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGSubLookupType4Format1(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GSubLookupAndFormat.kType5Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGSubLookupType5Format1(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GSubLookupAndFormat.kType5Format2:
      {
        final int covFmt = _initCoverageAt(_covIt, d, t, tSize, 2);
        final int cdFmt = _initClassDefAt(
            _cd1It, d, t, tSize, GSubGPosTable.sequenceContext2ClassDefOffset);

        final int fmtBits = _u32(((covFmt - 1) << 1) | (cdFmt - 1));
        if (fmtBits <= 3) {
          return _applyGSubLookupType5Format2(ctx, d, t, scopeIndex, scopeEnd,
              flags, _covIt, covFmt, _cd1It, cdFmt);
        }
        break;
      }

    case GSubLookupAndFormat.kType5Format3:
      {
        result = _applyGSubLookupType5Format3(
            ctx, d, t, tSize, scopeIndex, scopeEnd, flags);
        break;
      }

    case GSubLookupAndFormat.kType6Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGSubLookupType6Format1(
            ctx, d, t, tSize, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GSubLookupAndFormat.kType6Format2:
      {
        final int covFmt = _initCoverageAt(_covIt, d, t, tSize, 2);
        final int cd1Fmt = _initClassDefAt(
            _cd1It, d, t, tSize, GSubGPosTable.chainedBacktrackClassDefOffset);
        final int cd2Fmt = _initClassDefAt(
            _cd2It, d, t, tSize, GSubGPosTable.chainedInputClassDefOffset);
        final int cd3Fmt = _initClassDefAt(
            _cd3It, d, t, tSize, GSubGPosTable.chainedLookaheadClassDefOffset);

        final int fmtBits = _u32(((covFmt - 1) << 3) |
            ((cd1Fmt - 1) << 2) |
            ((cd2Fmt - 1) << 1) |
            (cd3Fmt - 1));
        if (fmtBits <= 15) {
          result = _applyGSubLookupType6Format2(
              ctx,
              d,
              t,
              tSize,
              scopeIndex,
              scopeEnd,
              flags,
              _covIt,
              covFmt,
              _cd1It,
              cd1Fmt,
              _cd2It,
              cd2Fmt,
              _cd3It,
              cd3Fmt);
        }
        break;
      }

    case GSubLookupAndFormat.kType6Format3:
      {
        result = _applyGSubLookupType6Format3(
            ctx, d, t, tSize, scopeIndex, scopeEnd, flags);
        break;
      }

    case GSubLookupAndFormat.kType8Format1:
      {
        result = _applyGSubLookupType8Format1(
            ctx, d, t, tSize, scopeIndex, scopeEnd, flags);
        break;
      }

    default:
      break;
  }

  return result;
}

// bl::OpenType::LayoutImpl - GPOS - Utilities
// ===========================================

// struct ValueRecords {
//   ?[Int16 x_placement]
//   ?[Int16 y_placement]
//   ?[Int16 x_advance]
//   ?[Int16 y_advance]
//   ?[UInt16 xPlacementDeviceOffset]
//   ?[UInt16 yPlacementDeviceOffset]
//   ?[UInt16 xAdvanceDeviceOffset]
//   ?[UInt16 yAdvanceDeviceOffset]
// }
@pragma('vm:prefer-inline')
int _sizeOfValueRecordByFormat(int valueFormat) =>
    bitCountByteTable[valueFormat & 0xFF] * 2;

/// `binary_search_glyph_id_in_var_struct<UInt16>()` - returns the absolute
/// offset of the matching item or -1.
@pragma('vm:prefer-inline')
int _binarySearchGlyphIdInVarStruct(
    Uint8List d, int array, int itemSize, int arraySize, int glyphId,
    [int offset = 0]) {
  if (arraySize == 0) return -1;

  int ptr = array;
  int half;
  while ((half = arraySize >>> 1) != 0) {
    final int middlePtr = ptr + half * itemSize;
    arraySize -= half;
    if (glyphId >= rdU16(d, middlePtr + offset)) ptr = middlePtr;
  }

  if (glyphId != rdU16(d, ptr + offset)) ptr = -1;

  return ptr;
}

/// `apply_gposValue()` - adds the value record at [p] to the placement of
/// glyph [i] and returns the offset after the record.
@pragma('vm:prefer-inline')
int _applyGPosValue(
    Uint8List d, int p, int valueFormat, Int32List placementData, int i) {
  final int pl = i * 4;
  if ((valueFormat & GPosTable.kValueXPlacement) != 0) {
    placementData[pl + 0] += rdI16(d, p);
    p += 2;
  }
  if ((valueFormat & GPosTable.kValueYPlacement) != 0) {
    placementData[pl + 1] += rdI16(d, p);
    p += 2;
  }
  if ((valueFormat & GPosTable.kValueXAdvance) != 0) {
    placementData[pl + 2] += rdI16(d, p);
    p += 2;
  }
  if ((valueFormat & GPosTable.kValueYAdvance) != 0) {
    placementData[pl + 3] += rdI16(d, p);
    p += 2;
  }
  if ((valueFormat & GPosTable.kValueXPlacementDevice) != 0) p += 2;
  if ((valueFormat & GPosTable.kValueYPlacementDevice) != 0) p += 2;
  if ((valueFormat & GPosTable.kValueXAdvanceDevice) != 0) p += 2;
  if ((valueFormat & GPosTable.kValueYAdvanceDevice) != 0) p += 2;
  return p;
}

// bl::OpenType::LayoutImpl - GPOS - Lookup Type #1 - Single Adjustment
// ====================================================================

bool _validateGPosLookupType1Format1(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (_validateLookupWithCoverage(
          validator, d, t, size, GPosTable.kSingleAdjustment1BaseSize) <
      0) {
    return false;
  }

  final int valueFormat = rdU16(d, t + 4);
  if (valueFormat == 0) return false;

  final int recordSize = _sizeOfValueRecordByFormat(valueFormat);
  final int headerSize = GPosTable.kSingleAdjustment1BaseSize + recordSize;

  if (size < headerSize) return false;

  return true;
}

bool _validateGPosLookupType1Format2(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (_validateLookupWithCoverage(
          validator, d, t, size, GPosTable.kSingleAdjustment2BaseSize) <
      0) {
    return false;
  }

  final int valueFormat = rdU16(d, t + 4);
  if (valueFormat == 0) return false;

  final int valueCount = rdU16(d, t + 6);
  if (valueCount == 0) return false;

  final int recordSize = _sizeOfValueRecordByFormat(valueFormat);
  final int headerSize =
      GPosTable.kSingleAdjustment2BaseSize + recordSize * valueCount;

  if (size < headerSize) return false;

  return true;
}

BLResult _applyGPosLookupType1Format1(
    GPosContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  final int valueFormat = rdU16(d, t + 4);

  int i = scopeIndex;
  final int end = scopeEnd;

  final Uint32List glyphData = ctx.glyphData;
  final Int32List placementData = ctx.placementData;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    final int glyphId = glyphData[i];
    if (glyphId >= glyphMin && glyphId <= glyphMax) {
      if (covIt.find(covFmt, glyphId) >= 0) {
        final int p = t + GPosTable.kSingleAdjustment1BaseSize;
        _applyGPosValue(d, p, valueFormat, placementData, i);
      }
    }
  } while (++i < end);

  return BLResultCode.kSuccess;
}

BLResult _applyGPosLookupType1Format2(
    GPosContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  final int valueFormat = rdU16(d, t + 4);
  final int valueCount = rdU16(d, t + 6);
  final int recordSize = _sizeOfValueRecordByFormat(valueFormat);

  int i = scopeIndex;
  final int end = scopeEnd;

  final Uint32List glyphData = ctx.glyphData;
  final Int32List placementData = ctx.placementData;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    final int glyphId = glyphData[i];
    if (glyphId >= glyphMin && glyphId <= glyphMax) {
      final int coverageIndex = covIt.find(covFmt, glyphId);
      if (coverageIndex >= 0 && coverageIndex < valueCount) {
        final int p = t +
            GPosTable.kSingleAdjustment2BaseSize +
            coverageIndex * recordSize;
        _applyGPosValue(d, p, valueFormat, placementData, i);
      }
    }
  } while (++i < end);

  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GPOS - Lookup Type #2 - Pair Adjustment
// ==================================================================

bool _validateGPosLookupType2Format1(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (_validateLookupWithCoverage(
          validator, d, t, size, GPosTable.kPairAdjustment1BaseSize) <
      0) {
    return false;
  }

  final int pairSetCount = rdU16(d, t + GPosTable.pairSetOffsets);
  final int valueRecordSize = 2 +
      _sizeOfValueRecordByFormat(rdU16(d, t + GPosTable.pairValueFormat1)) +
      _sizeOfValueRecordByFormat(rdU16(d, t + GPosTable.pairValueFormat2));

  final int headerSize = GPosTable.kPairAdjustment1BaseSize + pairSetCount * 2;
  if (size < headerSize) return false;

  final int offsetArray = t + GPosTable.kPairAdjustment1BaseSize;
  final int rangeStart = headerSize;
  final int rangeEnd = _u32(size - 2);

  for (int i = 0; i < pairSetCount; i++) {
    final int pairSetOffset = rdU16(d, offsetArray + i * 2);
    if (!(pairSetOffset >= rangeStart && pairSetOffset < rangeEnd)) {
      return false;
    }

    final int pso = _clampOffset(pairSetOffset, size);
    final int pairSet = t + pso;
    final int pairSetTableSize = size - pso;

    final int pairValueCount = rdU16(d, pairSet);
    final int pairSetSize = pairValueCount * valueRecordSize;

    if (pairSetTableSize < pairSetSize) return false;
  }

  return true;
}

bool _validateGPosLookupType2Format2(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (_validateLookupWithCoverage(
          validator, d, t, size, GPosTable.kPairAdjustment2BaseSize) <
      0) {
    return false;
  }

  final int class1Count = rdU16(d, t + GPosTable.pairClass1Count);
  final int class2Count = rdU16(d, t + GPosTable.pairClass2Count);
  final int valueRecordCount = class1Count * class2Count;

  final int value1Format = rdU16(d, t + GPosTable.pairValueFormat1);
  final int value2Format = rdU16(d, t + GPosTable.pairValueFormat2);
  final int valueRecordSize = _sizeOfValueRecordByFormat(value1Format) +
      _sizeOfValueRecordByFormat(value2Format);

  int calculatedTableSize = valueRecordCount * valueRecordSize;
  if (calculatedTableSize > size - GPosTable.kPairAdjustment2BaseSize) {
    calculatedTableSize = 0xFFFFFFFF;
  }

  if (size < calculatedTableSize) return false;

  return true;
}

BLResult _applyGPosLookupType2Format1(
    GPosContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  int i = scopeIndex;
  int end = scopeEnd;

  // We always want to access the current and next glyphs, so bail if there
  // is no next glyph...
  if (i >= --end) return BLResultCode.kSuccess;

  final int valueFormat1 = rdU16(d, t + GPosTable.pairValueFormat1);
  final int valueFormat2 = rdU16(d, t + GPosTable.pairValueFormat2);
  final int pairSetOffsetsCount = rdU16(d, t + GPosTable.pairSetOffsets);

  final int valueRecordSize = 2 +
      _sizeOfValueRecordByFormat(valueFormat1) +
      _sizeOfValueRecordByFormat(valueFormat2);

  final Uint32List glyphData = ctx.glyphData;
  final Int32List placementData = ctx.placementData;

  int leftGlyphId = glyphData[i];
  int rightGlyphId = 0;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    rightGlyphId = glyphData[i + 1];
    if (leftGlyphId >= glyphMin && leftGlyphId <= glyphMax) {
      final int coverageIndex = covIt.find(covFmt, leftGlyphId);
      if (coverageIndex >= 0 && coverageIndex < pairSetOffsetsCount) {
        final int pairSetOffset = rdU16(
            d, t + GPosTable.kPairAdjustment1BaseSize + coverageIndex * 2);

        final int pairSet = t + pairSetOffset;
        final int pairSetCount = rdU16(d, pairSet);

        int p = _binarySearchGlyphIdInVarStruct(
            d, pairSet + 2, valueRecordSize, pairSetCount, rightGlyphId);

        if (p >= 0) {
          p += 2;
          if (valueFormat1 != 0) {
            p = _applyGPosValue(d, p, valueFormat1, placementData, i + 0);
          }
          if (valueFormat2 != 0) {
            p = _applyGPosValue(d, p, valueFormat2, placementData, i + 1);
          }
        }
      }
    }

    leftGlyphId = rightGlyphId;
  } while (++i < end);

  return BLResultCode.kSuccess;
}

BLResult _applyGPosLookupType2Format2(
    GPosContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt,
    ClassDefTableIterator cd1It,
    int cd1Fmt,
    ClassDefTableIterator cd2It,
    int cd2Fmt) {
  assert(scopeEnd <= ctx.size);

  int i = scopeIndex;
  int end = scopeEnd;

  // We always want to access the current and next glyphs, so bail if there
  // is no next glyph...
  if (i >= --end) return BLResultCode.kSuccess;

  final int value1Format = rdU16(d, t + GPosTable.pairValueFormat1);
  final int value2Format = rdU16(d, t + GPosTable.pairValueFormat2);
  final int valueRecordSize = _sizeOfValueRecordByFormat(value1Format) +
      _sizeOfValueRecordByFormat(value2Format);

  final int class2Count = rdU16(d, t + GPosTable.pairClass2Count);
  final int valueRecordCount =
      rdU16(d, t + GPosTable.pairClass1Count) * class2Count;

  final int valueBasePtr = t + GPosTable.kPairAdjustment2BaseSize;

  final Uint32List glyphData = ctx.glyphData;
  final Int32List placementData = ctx.placementData;

  int leftGlyphId = glyphData[i];
  int rightGlyphId = 0;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    rightGlyphId = glyphData[i + 1];
    if (leftGlyphId >= glyphMin && leftGlyphId <= glyphMax) {
      if (covIt.find(covFmt, leftGlyphId) >= 0) {
        final int c1 = cd1It.classOfGlyph(cd1Fmt, leftGlyphId);
        final int c2 = cd2It.classOfGlyph(cd2Fmt, rightGlyphId);
        final int cIndex = c1 * class2Count + c2;

        if (cIndex < valueRecordCount) {
          int p = valueBasePtr + cIndex * valueRecordSize;
          if (value1Format != 0) {
            p = _applyGPosValue(d, p, value1Format, placementData, i + 0);
          }
          if (value2Format != 0) {
            p = _applyGPosValue(d, p, value2Format, placementData, i + 1);
          }
        }
      }
    }

    leftGlyphId = rightGlyphId;
  } while (++i < end);

  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GPOS - Lookup Type #3 - Cursive Attachment
// =====================================================================

bool _validateGPosLookupType3Format1(
    _ValidationContext validator, Uint8List d, int t, int size) {
  if (_validateLookupWithCoverage(
          validator, d, t, size, GPosTable.kCursiveAttachment1BaseSize) <
      0) {
    return false;
  }

  final int entryExitCount = rdU16(d, t + 4);
  final int headerSize = GPosTable.kCursiveAttachment1BaseSize +
      entryExitCount * GPosTable.kEntryExitBaseSize;

  if (size < headerSize) return false;

  // TODO: [OpenType] GPOS Cursive attachment validation.
  return false;
}

// bl::OpenType::LayoutImpl - GPOS - Lookup Types #4, #5, #6
// =========================================================

// TODO: [OpenType] GPOS MarkToBase attachment
// TODO: [OpenType] GPOS MarkToLigature attachment
// TODO: [OpenType] GPOS MarkToMark attachment

// bl::OpenType::LayoutImpl - GPOS - Nested Lookups
// ================================================

/// `apply_gpos_nested_lookups()`.
BLResult _applyGPosNestedLookups(
    GPosContext ctx, int index, _SequenceMatch match) {
  // TODO: [OpenType] GPOS nested lookups
  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GPOS - Lookup Type #7 - Contextual Positioning
// =========================================================================

bool _validateGPosLookupType7Format1(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateContextFormat1(validator, d, t, size);

bool _validateGPosLookupType7Format2(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateContextFormat2(validator, d, t, size);

bool _validateGPosLookupType7Format3(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateContextFormat3(validator, d, t, size);

BLResult _applyGPosLookupType7Format1(
    GPosContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);

  final int ruleSetCount = rdU16(d, t + 4);

  int index = scopeIndex;
  final int end = scopeEnd;
  assert(index < end);

  // NOTE: Upstream matches at the beginning of the buffer at every index
  // (`glyph_ptr` is never advanced); kept as is.
  const int glyphPtr = 0;
  final Uint32List glyphData = ctx.glyphData;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    if (_matchSequenceFormat1(d, t, ruleSetCount, glyphMin, glyphMax, covIt,
        covFmt, glyphData, glyphPtr, end - index, _sequenceMatch)) {
      final BLResult r = _applyGPosNestedLookups(ctx, index, _sequenceMatch);
      if (r != BLResultCode.kSuccess) return r;
    }
  } while (++index != end);

  return BLResultCode.kSuccess;
}

BLResult _applyGPosLookupType7Format2(
    GPosContext ctx,
    Uint8List d,
    int t,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt,
    ClassDefTableIterator cdIt,
    int cdFmt) {
  assert(scopeEnd <= ctx.size);

  final int ruleSetCount = rdU16(d, t + 6);

  int index = scopeIndex;
  final int end = scopeEnd;
  assert(index < end);

  // NOTE: `glyph_ptr` is never advanced upstream; kept as is.
  final int glyphPtr = scopeIndex;
  final Uint32List glyphData = ctx.glyphData;
  final int glyphMin = covIt.minGlyphId(covFmt);
  final int glyphMax = covIt.maxGlyphId(covFmt);

  do {
    if (_matchSequenceFormat2(
        d,
        t,
        ruleSetCount,
        glyphMin,
        glyphMax,
        covIt,
        covFmt,
        cdIt,
        cdFmt,
        glyphData,
        glyphPtr,
        end - index,
        _sequenceMatch)) {
      final BLResult r = _applyGPosNestedLookups(ctx, index, _sequenceMatch);
      if (r != BLResultCode.kSuccess) return r;
    }
  } while (++index != end);

  return BLResultCode.kSuccess;
}

BLResult _applyGPosLookupType7Format3(GPosContext ctx, Uint8List d, int t,
    int tSize, int scopeIndex, int scopeEnd, int flags) {
  assert(scopeEnd <= ctx.size);

  final int glyphCount = rdU16(d, t + 2);
  final int lookupRecordCount = rdU16(d, t + 4);

  if (scopeEnd - scopeIndex < glyphCount) return BLResultCode.kSuccess;

  final int coverageOffsetArray = t + GSubGPosTable.kSequenceContext3BaseSize;
  final int lookupRecordArray = coverageOffsetArray + glyphCount * 2;

  final CoverageTableIterator cov0It = _cov0It;
  final int cov0Off = rdU16(d, coverageOffsetArray);
  final int cov0Fmt = cov0It.init(d, t + cov0Off, _u32(tSize - cov0Off));

  int index = scopeIndex;
  final int end = scopeEnd;
  assert(index < end);

  // NOTE: `glyph_ptr` is never advanced upstream; kept as is.
  final int glyphPtr = scopeIndex;
  final Uint32List glyphData = ctx.glyphData;
  final int glyphMin = cov0It.minGlyphId(cov0Fmt);
  final int glyphMax = cov0It.maxGlyphId(cov0Fmt);
  _sequenceMatch.set(glyphCount, lookupRecordCount, lookupRecordArray);

  // NOTE: Upstream's `do {} while (++index != end_minus_glyph_count)` doesn't
  // terminate when the scope is exactly `glyph_count` long (no side effects,
  // removed by the optimizer); the port stops there.
  final int endMinusGlyphCount = end - glyphCount;
  do {
    if (_matchSequenceFormat3(d, t, coverageOffsetArray, glyphMin, glyphMax,
        cov0It, cov0Fmt, glyphData, glyphPtr, glyphCount)) {
      final BLResult r = _applyGPosNestedLookups(ctx, index, _sequenceMatch);
      if (r != BLResultCode.kSuccess) return r;
    }
  } while (++index < endMinusGlyphCount);

  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GPOS - Lookup Type #8 - Chained Context
// ==================================================================

bool _validateGPosLookupType8Format1(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateChainedContextFormat1(validator, d, t, size);

bool _validateGPosLookupType8Format2(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateChainedContextFormat2(validator, d, t, size);

bool _validateGPosLookupType8Format3(
        _ValidationContext validator, Uint8List d, int t, int size) =>
    _validateChainedContextFormat3(validator, d, t, size);

BLResult _applyGPosLookupType8Format1(
    GPosContext ctx,
    Uint8List d,
    int t,
    int tSize,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt) {
  assert(scopeEnd <= ctx.size);
  assert(scopeIndex < scopeEnd);

  final int ruleSetCount = rdU16(d, t + 4);

  final _ChainedMatchContext mCtx = _initChainedMatchContext(
      d,
      t,
      tSize,
      covIt.minGlyphId(covFmt),
      covIt.maxGlyphId(covFmt),
      ctx.glyphData,
      scopeIndex,
      scopeEnd);

  final int ruleSetOffsets = t + GSubGPosTable.kChainedSequenceContext1BaseSize;
  do {
    if (_matchChainedSequenceFormat1(
        mCtx, ruleSetOffsets, ruleSetCount, covIt, covFmt, _sequenceMatch)) {
      final BLResult r =
          _applyGPosNestedLookups(ctx, mCtx.aheadGlyphPtr, _sequenceMatch);
      if (r != BLResultCode.kSuccess) return r;
    }
    mCtx.aheadGlyphPtr++;
    mCtx.backGlyphCount++;
  } while (--mCtx.aheadGlyphCount != 0);

  return BLResultCode.kSuccess;
}

BLResult _applyGPosLookupType8Format2(
    GPosContext ctx,
    Uint8List d,
    int t,
    int tSize,
    int scopeIndex,
    int scopeEnd,
    int flags,
    CoverageTableIterator covIt,
    int covFmt,
    ClassDefTableIterator cd1It,
    int cd1Fmt,
    ClassDefTableIterator cd2It,
    int cd2Fmt,
    ClassDefTableIterator cd3It,
    int cd3Fmt) {
  assert(scopeEnd <= ctx.size);
  assert(scopeIndex < scopeEnd);

  final int ruleSetCount = rdU16(d, t + 10);

  final _ChainedMatchContext mCtx = _initChainedMatchContext(
      d,
      t,
      tSize,
      covIt.minGlyphId(covFmt),
      covIt.maxGlyphId(covFmt),
      ctx.glyphData,
      scopeIndex,
      scopeEnd);

  final int ruleSetOffsets = t + GSubGPosTable.kChainedSequenceContext2BaseSize;
  do {
    if (_matchChainedSequenceFormat2(mCtx, ruleSetOffsets, ruleSetCount, covIt,
        covFmt, cd1It, cd1Fmt, cd2It, cd2Fmt, cd3It, cd3Fmt, _sequenceMatch)) {
      final BLResult r =
          _applyGPosNestedLookups(ctx, mCtx.aheadGlyphPtr, _sequenceMatch);
      if (r != BLResultCode.kSuccess) return r;
    }
    mCtx.aheadGlyphPtr++;
    mCtx.backGlyphCount++;
  } while (--mCtx.aheadGlyphCount != 0);

  return BLResultCode.kSuccess;
}

BLResult _applyGPosLookupType8Format3(GPosContext ctx, Uint8List d, int t,
    int tSize, int scopeIndex, int scopeEnd, int flags) {
  assert(scopeEnd <= ctx.size);
  // The nested lookups of matches are no-ops (see
  // `_applyGPosNestedLookups()`).
  _matchChainedContextFormat3(
      d, t, tSize, ctx.glyphData, ctx.size, scopeIndex, scopeEnd);
  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - GPOS - Lookup Dispatch
// =================================================

bool _validateGPosLookup(_ValidationContext validator, Uint8List d, int t,
    int size, int typeAndFormat) {
  switch (typeAndFormat) {
    case GPosLookupAndFormat.kType1Format1:
      return _validateGPosLookupType1Format1(validator, d, t, size);
    case GPosLookupAndFormat.kType1Format2:
      return _validateGPosLookupType1Format2(validator, d, t, size);
    case GPosLookupAndFormat.kType2Format1:
      return _validateGPosLookupType2Format1(validator, d, t, size);
    case GPosLookupAndFormat.kType2Format2:
      return _validateGPosLookupType2Format2(validator, d, t, size);
    case GPosLookupAndFormat.kType3Format1:
      return _validateGPosLookupType3Format1(validator, d, t, size);
    // (types 4, 5 and 6 are not validated upstream - they are invalid)
    case GPosLookupAndFormat.kType7Format1:
      return _validateGPosLookupType7Format1(validator, d, t, size);
    case GPosLookupAndFormat.kType7Format2:
      return _validateGPosLookupType7Format2(validator, d, t, size);
    case GPosLookupAndFormat.kType7Format3:
      return _validateGPosLookupType7Format3(validator, d, t, size);
    case GPosLookupAndFormat.kType8Format1:
      return _validateGPosLookupType8Format1(validator, d, t, size);
    case GPosLookupAndFormat.kType8Format2:
      return _validateGPosLookupType8Format2(validator, d, t, size);
    case GPosLookupAndFormat.kType8Format3:
      return _validateGPosLookupType8Format3(validator, d, t, size);
    default:
      return false;
  }
}

BLResult _applyGPosLookup(GPosContext ctx, Uint8List d, int t, int tSize,
    int typeAndFormat, int scopeIndex, int scopeEnd, int flags) {
  BLResult result = BLResultCode.kSuccess;

  switch (typeAndFormat) {
    case GPosLookupAndFormat.kType1Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGPosLookupType1Format1(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GPosLookupAndFormat.kType1Format2:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGPosLookupType1Format2(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GPosLookupAndFormat.kType2Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGPosLookupType2Format1(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GPosLookupAndFormat.kType2Format2:
      {
        final int covFmt = _initCoverageAt(_covIt, d, t, tSize, 2);
        final int cd1Fmt =
            _initClassDefAt(_cd1It, d, t, tSize, GPosTable.pairClassDef1Offset);
        final int cd2Fmt =
            _initClassDefAt(_cd2It, d, t, tSize, GPosTable.pairClassDef2Offset);

        final int fmtBits =
            _u32(((covFmt - 1) << 2) | ((cd1Fmt - 1) << 1) | (cd2Fmt - 1));
        if (fmtBits <= 7) {
          result = _applyGPosLookupType2Format2(ctx, d, t, scopeIndex, scopeEnd,
              flags, _covIt, covFmt, _cd1It, cd1Fmt, _cd2It, cd2Fmt);
        }
        break;
      }

    case GPosLookupAndFormat.kType3Format1:
    case GPosLookupAndFormat.kType4Format1:
    case GPosLookupAndFormat.kType5Format1:
    case GPosLookupAndFormat.kType6Format1:
      // TODO: [OpenType] GPOS missing lookups.
      break;

    case GPosLookupAndFormat.kType7Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGPosLookupType7Format1(
            ctx, d, t, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GPosLookupAndFormat.kType7Format2:
      {
        final int covFmt = _initCoverageAt(_covIt, d, t, tSize, 2);
        final int cdFmt = _initClassDefAt(
            _cd1It, d, t, tSize, GSubGPosTable.sequenceContext2ClassDefOffset);

        final int fmtBits = _u32(((covFmt - 1) << 1) | (cdFmt - 1));
        if (fmtBits <= 3) {
          result = _applyGPosLookupType7Format2(ctx, d, t, scopeIndex, scopeEnd,
              flags, _covIt, covFmt, _cd1It, cdFmt);
        }
        break;
      }

    case GPosLookupAndFormat.kType7Format3:
      {
        result = _applyGPosLookupType7Format3(
            ctx, d, t, tSize, scopeIndex, scopeEnd, flags);
        break;
      }

    case GPosLookupAndFormat.kType8Format1:
      {
        final int covFmt =
            _covTemplateFormat(_initCoverageAt(_covIt, d, t, tSize, 2));
        result = _applyGPosLookupType8Format1(
            ctx, d, t, tSize, scopeIndex, scopeEnd, flags, _covIt, covFmt);
        break;
      }

    case GPosLookupAndFormat.kType8Format2:
      {
        final int covFmt = _initCoverageAt(_covIt, d, t, tSize, 2);
        final int cd1Fmt = _initClassDefAt(
            _cd1It, d, t, tSize, GSubGPosTable.chainedBacktrackClassDefOffset);
        final int cd2Fmt = _initClassDefAt(
            _cd2It, d, t, tSize, GSubGPosTable.chainedInputClassDefOffset);
        final int cd3Fmt = _initClassDefAt(
            _cd3It, d, t, tSize, GSubGPosTable.chainedLookaheadClassDefOffset);

        final int fmtBits = _u32(((covFmt - 1) << 3) |
            ((cd1Fmt - 1) << 2) |
            ((cd2Fmt - 1) << 1) |
            (cd3Fmt - 1));
        if (fmtBits <= 15) {
          result = _applyGPosLookupType8Format2(
              ctx,
              d,
              t,
              tSize,
              scopeIndex,
              scopeEnd,
              flags,
              _covIt,
              covFmt,
              _cd1It,
              cd1Fmt,
              _cd2It,
              cd2Fmt,
              _cd3It,
              cd3Fmt);
        }
        break;
      }

    case GPosLookupAndFormat.kType8Format3:
      {
        result = _applyGPosLookupType8Format3(
            ctx, d, t, tSize, scopeIndex, scopeEnd, flags);
        break;
      }

    default:
      break;
  }

  return result;
}

// bl::OpenType::LayoutImpl - GSUB & GPOS - Validate
// =================================================

bool _validateLookup(
    _ValidationContext validator, RawTable table, int lookupIndex) {
  final OTFaceImpl otFaceImpl = validator.otFaceImpl;

  if (!table.fits(GSubGPosTable.kBaseSize)) return false;

  final int lookupKind = validator.lookupKind;
  final bool isGSub = lookupKind == LookupKind.kGSUB;

  final GSubGPosLookupInfo lookupInfo =
      isGSub ? gsubLookupInfoTable : gposLookupInfoTable;
  final GSubGPos layoutData = otFaceImpl.layout.kinds[lookupKind];

  final Uint8List d = table.data;
  final int llo = _clampOffset(layoutData.lookupListOffset, table.size);
  final int lookupList = table.offset + llo;
  final int lookupListTableSize = table.size - llo;

  final int lookupCount = layoutData.lookupCount;
  if (lookupIndex >= lookupCount) return false;

  final int lookupListSize = 2 + lookupCount * 2;
  if (lookupListTableSize < lookupListSize) return false;

  final int lookupOffset = rdU16(d, lookupList + 2 + lookupIndex * 2);
  final int lookupRangeStart = lookupListSize;
  final int lookupRangeEnd =
      _u32(lookupListTableSize - GSubGPosTable.kLookupTableBaseSize);

  if (!(lookupOffset >= lookupRangeStart && lookupOffset < lookupRangeEnd)) {
    return false;
  }

  final int lo = _clampOffset(lookupOffset, lookupListTableSize);
  final int lookupTable = lookupList + lo;
  final int lookupTableSize = lookupListTableSize - lo;
  int lookupType = rdU16(d, lookupTable);

  // Reject unknown lookup Type+Format combinations (lookup_type 0 and values
  // above lookup_max_value are invalid).
  if (_u32(lookupType - 1) > lookupInfo.lookupMaxValue) return false;

  final int subTableCount = rdU16(d, lookupTable + 4);
  final int subTableOffsets = lookupTable + 6;

  final int lookupTableSizeRequired =
      GSubGPosTable.kLookupTableBaseSize + subTableCount * 2;
  if (lookupTableSize < lookupTableSizeRequired) return false;

  final int subTableMinSize = lookupType == lookupInfo.extensionType ? 8 : 6;
  final int subTableRangeStart = lookupTableSizeRequired;
  final int subTableRangeEnd = _u32(lookupTableSize - subTableMinSize);

  int extPreviousLookupType = 0;

  for (int subTableIndex = 0; subTableIndex < subTableCount; subTableIndex++) {
    final int subTableOffset = rdU16(d, subTableOffsets + subTableIndex * 2);
    if (!(subTableOffset >= subTableRangeStart &&
        subTableOffset < subTableRangeEnd)) {
      return false;
    }

    final int so = _clampOffset(subTableOffset, lookupTableSize);
    int subTable = lookupTable + so;
    int subTableSize = lookupTableSize - so;
    int lookupFormat = rdU16(d, subTable);

    int lookupTypeAndFormat =
        _u32(lookupInfo.typeAndFormat[lookupType] + lookupFormat - 1);
    if (lookupType == lookupInfo.extensionType) {
      lookupType = rdU16(d, subTable + 2);
      final int extLookupFormat = rdU16(d, subTable);
      final int extSubTableOffset = rdU32(d, subTable + 4);

      // NOTE: Upstream's condition is `!ext_previous_lookup_type && ...`,
      // which rejects every extension sub-table; kept as is.
      if (extPreviousLookupType == 0 && lookupType != extPreviousLookupType) {
        return false;
      }

      extPreviousLookupType = lookupType;
      final bool validType = lookupType != lookupInfo.extensionType &&
          _u32(lookupType - 1) < lookupInfo.lookupMaxValue;

      if (!validType || extLookupFormat != 1) return false;

      final int eo = _clampOffset(extSubTableOffset, subTableSize);
      subTable = subTable + eo;
      subTableSize = subTableSize - eo;
      if (subTableSize < GSubGPosTable.kLookupHeaderBaseSize) return false;

      lookupFormat = rdU16(d, subTable);
      lookupTypeAndFormat =
          _u32(lookupInfo.typeAndFormat[lookupType] + lookupFormat - 1);
    }

    if (_u32(lookupFormat - 1) >= lookupInfo.typeFormatCount[lookupType]) {
      return false;
    }

    final bool valid = isGSub
        ? _validateGSubLookup(
            validator, d, subTable, subTableSize, lookupTypeAndFormat)
        : _validateGPosLookup(
            validator, d, subTable, subTableSize, lookupTypeAndFormat);
    if (!valid) return false;
  }

  return true;
}

/// `validate_lookups()` - returns the combined `valid` status bits of the
/// word.
int _validateLookups(
    OTFaceImpl otFaceImpl, int lookupKind, int wordIndex, int lookupBits) {
  final RawTable table = otFaceImpl.layout.tables[lookupKind];
  final GSubGPos layoutData = otFaceImpl.layout.kinds[lookupKind];

  final int baseIndex = wordIndex * 32;
  final int lookupCount = layoutData.lookupCount;

  final _ValidationContext validator =
      _ValidationContext(otFaceImpl, lookupKind);
  final int analyzedBits = lookupBits;
  int validBits = 0;

  // `BitSetOps::BitIterator` (MSB first: bit index 0 is 0x80000000).
  int bits = analyzedBits;
  while (bits != 0) {
    final int bitIndex = 32 - bits.bitLength;
    bits ^= 0x80000000 >>> bitIndex;
    final int lookupIndex = baseIndex + bitIndex;

    if (lookupIndex >= lookupCount) break;

    if (_validateLookup(validator, table, lookupIndex)) {
      validBits |= 0x80000000 >>> bitIndex;
    }
  }

  return otFaceImpl.layout
      .commitLookupStatusBits(lookupKind, wordIndex, analyzedBits, validBits);
}

// bl::OpenType::LayoutImpl - Apply
// ================================

void _debugGlyphAndClustersToMessageSink(
    DebugSink debugSink, Uint32List glyphData, Uint32List infoData, int size) {
  final StringBuffer s = StringBuffer();

  s.write('[');
  for (int i = 0; i < size; i++) {
    s.write('${glyphData[i]}@${infoData[i * 2]}');
    if (i != size - 1) s.write(', ');
  }
  s.write(']');

  debugSink.message(s.toString());
}

/// `apply_lookups<kLookupKind, Context>()`.
BLResult _applyLookups(int lookupKind, BLFontFacePrivateImpl faceImpl,
    BLGlyphBuffer gb, Uint32List bitWords, int bitWordCount) {
  final bool isGSub = lookupKind == LookupKind.kGSUB;
  final int kLookupExtension =
      isGSub ? GSubTable.kLookupExtension : GPosTable.kLookupExtension;

  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  final GSubGPosLookupInfo lookupInfo =
      isGSub ? gsubLookupInfoTable : gposLookupInfoTable;

  final BLGlyphBufferPrivateImpl gbd = blGlyphBufferGetImpl(gb);
  GSubContextPrimary? gsubCtx;
  GPosContext? gposCtx;
  final DebugSink debugSink;

  if (isGSub) {
    gsubCtx = GSubContextPrimary()..init(gbd);
    if (gsubCtx.isEmpty) return BLResultCode.kSuccess;
    debugSink = gsubCtx.debugSink;
  } else {
    gposCtx = GPosContext()..init(gbd);
    if (gposCtx.isEmpty) return BLResultCode.kSuccess;
    debugSink = gposCtx.debugSink;
  }

  final RawTable table = otFaceImpl.layout.tables[lookupKind];
  final GSubGPos layoutData = otFaceImpl.layout.kinds[lookupKind];
  final Uint8List d = table.data;
  final int lookupListTable = table.offset + layoutData.lookupListOffset;
  final int lookupListTableSize =
      _u32(table.size - layoutData.lookupListOffset);

  bool didProcessLookup = false;
  final int wordCount = bitWordCount < layoutData.lookupStatusDataSize
      ? bitWordCount
      : layoutData.lookupStatusDataSize;

  outer:
  for (int wordIndex = 0; wordIndex < wordCount; wordIndex++) {
    int lookupBits = bitWords[wordIndex];
    if (lookupBits == 0) continue;

    // In order to process a GSUB/GPOS lookup we first validate them so the
    // processing pipeline does not have to perform validation every time it
    // processes a lookup. Validation is lazy so only lookups that need to be
    // processed are validated.
    //
    // We have to first check whether the lookups represented by `bits` were
    // already analyzed. If so, then we can just flip bits describing lookups
    // where validation failed and only process lookups that are valid.
    int validBits =
        otFaceImpl.layout.getLookupStatusValid(lookupKind, wordIndex);
    final int nonAnalyzedBits = lookupBits &
        ~otFaceImpl.layout.getLookupStatusAnalyzed(lookupKind, wordIndex);

    if (nonAnalyzedBits != 0) {
      validBits =
          _validateLookups(otFaceImpl, lookupKind, wordIndex, nonAnalyzedBits);
    }

    // Remove lookups from bits that are invalid, and thus won't be
    // processed. Note that conforming fonts will never have invalid lookups,
    // but it's possible that a font is corrupted or malformed on purpose.
    lookupBits &= validBits;

    final int bitOffset = wordIndex * 32;

    // `BitSetOps::BitIterator` (MSB first).
    while (lookupBits != 0) {
      final int bitIndex = 32 - lookupBits.bitLength;
      lookupBits ^= 0x80000000 >>> bitIndex;
      final int lookupTableIndex = bitIndex + bitOffset;

      final int lookupTableOffset =
          rdU16(d, lookupListTable + 2 + lookupTableIndex * 2);

      final int lookupTable = lookupListTable + lookupTableOffset;
      final int lookupTableSize = _u32(lookupListTableSize - lookupTableOffset);
      final int lookupType = rdU16(d, lookupTable);
      final int lookupFlags = rdU16(d, lookupTable + 2);

      final int lookupEntryCount = rdU16(d, lookupTable + 4);
      final int lookupEntryOffsets = lookupTable + 6;

      for (int j = 0; j < lookupEntryCount; j++) {
        final int lookupOffset = rdU16(d, lookupEntryOffsets + j * 2);

        int lookupHeader = lookupTable + lookupOffset;
        int lookupHeaderSize = _u32(lookupTableSize - lookupOffset);
        int lookupFormat = rdU16(d, lookupHeader);

        int lookupTypeAndFormat =
            lookupInfo.typeAndFormat[lookupType] + lookupFormat - 1;
        if (lookupType == kLookupExtension) {
          final int extensionLookupType = rdU16(d, lookupHeader + 2);
          final int extensionOffset = rdU32(d, lookupHeader + 4);

          lookupHeader += extensionOffset;
          lookupHeaderSize = _u32(lookupHeaderSize - extensionOffset);
          lookupFormat = rdU16(d, lookupHeader);

          lookupTypeAndFormat =
              lookupInfo.typeAndFormat[extensionLookupType] + lookupFormat - 1;
        }

        if (debugSink.enabled) {
          if (isGSub) {
            _debugGlyphAndClustersToMessageSink(
                debugSink, gsubCtx!.glyphData, gsubCtx.infoData, gsubCtx.size);
            debugSink.message('Applying GSUB Lookup[$lookupTableIndex].'
                '${gsubLookupName(lookupType)}$lookupFormat[$j]');
          } else {
            debugSink.message('Applying GPOS Lookup[$lookupTableIndex].'
                '${gposLookupName(lookupType)}$lookupFormat[$j]');
          }
          didProcessLookup = true;
        }

        final BLResult r;
        final bool isEmpty;
        if (isGSub) {
          r = _applyGSubLookup(gsubCtx!, d, lookupHeader, lookupHeaderSize,
              lookupTypeAndFormat, 0, gsubCtx.size, lookupFlags);
          isEmpty = gsubCtx.isEmpty;
        } else {
          r = _applyGPosLookup(gposCtx!, d, lookupHeader, lookupHeaderSize,
              lookupTypeAndFormat, 0, gposCtx.size, lookupFlags);
          isEmpty = gposCtx.isEmpty;
        }
        if (r != BLResultCode.kSuccess) return r;

        if (isEmpty) break outer;
      }
    }
  }

  if (debugSink.enabled) {
    if (didProcessLookup && isGSub) {
      _debugGlyphAndClustersToMessageSink(
          debugSink, gsubCtx!.glyphData, gsubCtx.infoData, gsubCtx.size);
    }
  }

  if (isGSub) {
    gsubCtx!.done();
  } else {
    gposCtx!.done();
  }

  return BLResultCode.kSuccess;
}

BLResult _applyGSubLookups(BLFontFacePrivateImpl faceImpl, BLGlyphBuffer gb,
        Uint32List bitWords, int bitWordCount) =>
    _applyLookups(LookupKind.kGSUB, faceImpl, gb, bitWords, bitWordCount);

BLResult _applyGPosLookups(BLFontFacePrivateImpl faceImpl, BLGlyphBuffer gb,
        Uint32List bitWords, int bitWordCount) =>
    _applyLookups(LookupKind.kGPOS, faceImpl, gb, bitWords, bitWordCount);

// bl::OpenType::LayoutImpl - GSUB & GPOS - Init
// =============================================

BLResult _initGSubGPos(OTFaceImpl otFaceImpl, RawTable table, int lookupKind) {
  if (!table.fits(GSubGPosTable.kBaseSize)) return BLResultCode.kSuccess;

  final int version = table.readU32(GSubGPosTable.version);
  if (version < 0x00010000 || version > 0x00010001) {
    return BLResultCode.kSuccess;
  }

  int headerSize = GSubGPosTable.kHeaderV1_0BaseSize;
  if (version >= 0x00010001) headerSize = GSubGPosTable.kHeaderV1_1BaseSize;

  if (!table.fits(headerSize)) return BLResultCode.kSuccess;

  int lookupListOffset = table.readU16(GSubGPosTable.lookupListOffset);
  int featureListOffset = table.readU16(GSubGPosTable.featureListOffset);
  int scriptListOffset = table.readU16(GSubGPosTable.scriptListOffset);

  // Some fonts have these set to a table size to indicate that there are no
  // lookups, fix this...
  if (lookupListOffset == table.size) lookupListOffset = 0;
  if (featureListOffset == table.size) featureListOffset = 0;
  if (scriptListOffset == table.size) scriptListOffset = 0;

  final int rangeStart = headerSize;
  final int rangeEnd = _u32(table.size - 2);

  // First validate core offsets - if a core offset is wrong we won't use
  // GSUB/GPOS at all.
  if (lookupListOffset != 0) {
    if (!(lookupListOffset >= rangeStart && lookupListOffset < rangeEnd)) {
      return BLResultCode.kSuccess;
    }
  }

  if (featureListOffset != 0) {
    if (!(featureListOffset >= rangeStart && featureListOffset < rangeEnd)) {
      return BLResultCode.kSuccess;
    }
  }

  if (scriptListOffset != 0) {
    if (!(scriptListOffset >= rangeStart && scriptListOffset < rangeEnd)) {
      return BLResultCode.kSuccess;
    }
  }

  final GSubGPos d = otFaceImpl.layout.kinds[lookupKind];
  final Uint8List data = table.data;

  if (lookupListOffset != 0) {
    final int count = rdU16(data, table.offset + lookupListOffset);

    if (count != 0) {
      d.lookupListOffset = lookupListOffset;
      d.lookupCount = count;
      otFaceImpl.otFlags |= lookupKind == LookupKind.kGPOS
          ? OTFaceFlags.kGPosLookupList
          : OTFaceFlags.kGSubLookupList;
    }
  }

  if (featureListOffset != 0) {
    final int featureList = table.offset + featureListOffset;
    final int count = rdU16(data, featureList);

    if (count != 0) {
      for (int i = 0; i < count; i++) {
        final int featureTag = rdU32(data, featureList + 2 + i * kTagRef16Size);
        final BLResult r = otFaceImpl.featureTagSet.addTag(featureTag);
        if (r != BLResultCode.kSuccess) return r;
      }

      d.featureCount = count;
      d.featureListOffset = featureListOffset;
      otFaceImpl.otFlags |= lookupKind == LookupKind.kGPOS
          ? OTFaceFlags.kGPosFeatureList
          : OTFaceFlags.kGSubFeatureList;
    }
  }

  if (scriptListOffset != 0) {
    final int scriptList = table.offset + scriptListOffset;
    final int count = rdU16(data, scriptList);

    if (count != 0) {
      for (int i = 0; i < count; i++) {
        final int scriptTag = rdU32(data, scriptList + 2 + i * kTagRef16Size);
        final BLResult r = otFaceImpl.scriptTagSet.addTag(scriptTag);
        if (r != BLResultCode.kSuccess) return r;
      }

      d.scriptListOffset = scriptListOffset;
      otFaceImpl.otFlags |= lookupKind == LookupKind.kGPOS
          ? OTFaceFlags.kGPosScriptList
          : OTFaceFlags.kGSubScriptList;
    }
  }

  if (d.lookupCount != 0) {
    if (lookupKind == LookupKind.kGSUB) {
      otFaceImpl.funcs.applyGSub = _applyGSubLookups;
    } else {
      otFaceImpl.funcs.applyGPos = _applyGPosLookups;
    }
    otFaceImpl.layout.tables[lookupKind].assign(table);
  }

  return BLResultCode.kSuccess;
}

// bl::OpenType::LayoutImpl - Plan
// ===============================

/// Output of [_findScriptInScriptList] (absolute offset and size of the
/// found ScriptTable; size 0 if not found).
int _scriptTableOut = 0;
int _scriptTableSizeOut = 0;

void _findScriptInScriptList(Uint8List d, int scriptListOffsets,
    int scriptListSize, int scriptTag, int defaultScriptTag) {
  final int scriptListArray = scriptListOffsets + 2;
  final int scriptCount = rdU16(d, scriptListOffsets);

  _scriptTableOut = 0;
  _scriptTableSizeOut = 0;

  if (scriptListSize >= 2 + scriptCount * kTagRef16Size) {
    for (int i = 0; i < scriptCount; i++) {
      final int record = scriptListArray + i * kTagRef16Size;
      final int recordTag = rdU32(d, record);
      if (recordTag == scriptTag || recordTag == defaultScriptTag) {
        final int offset = rdU16(d, record + 4);
        _scriptTableOut = scriptListOffsets + offset;
        _scriptTableSizeOut = _u32(scriptListSize - offset);
        if (recordTag == scriptTag) break;
      }
    }
  }
}

/// `populate_gsub_gpoos_lookup_bits<kSSO>()`.
void _populateGSubGPosLookupBits(
    Uint8List d,
    int langSysTable,
    int featureListOffsets,
    int featureListSize,
    int featureIndexCount,
    int featureCount,
    int lookupCount,
    BLFontFeatureSettings settings,
    Uint32List planBits) {
  // We need to process required_feature_index as well as all the features
  // from the list. To not duplicate the code inside, we setup the
  // `required_feature_index` here and just continue using the list after
  // it's processed.
  int i = 0xFFFFFFFF;
  int featureIndex = rdU16(d, langSysTable + 2);

  for (;;) {
    if (featureIndex < featureCount) {
      final int record = featureListOffsets + 2 + featureIndex * kTagRef16Size;
      final int featureTag = rdU32(d, record);
      if (isFeatureEnabledForPlan(settings, featureTag)) {
        final int featureOffset = rdU16(d, record + 4);
        final int featureTable = featureListOffsets + featureOffset;
        final int featureTableSize = _u32(featureListSize - featureOffset);

        // Don't use a feature if its offset is out of bounds.
        if (featureTableSize >= GSubGPosTable.kFeatureTableBaseSize) {
          // Don't use a lookup if its offset is out of bounds.
          final int lookupIndexCount = rdU16(d, featureTable + 2);
          if (featureTableSize >=
              GSubGPosTable.kFeatureTableBaseSize + lookupIndexCount * 2) {
            for (int j = 0; j < lookupIndexCount; j++) {
              final int lookupIndex = rdU16(d, featureTable + 4 + j * 2);
              if (lookupIndex < lookupCount) {
                bitArrayOps.bitArraySetBit(planBits, lookupIndex);
              }
            }
          }
        }
      }
    }

    i = _u32(i + 1);
    if (i >= featureIndexCount) break;

    featureIndex = rdU16(d, langSysTable + 6 + i * 2);
  }
}

BLResult _calculateGSubGPosPlan(OTFaceImpl otFaceImpl,
    BLFontFeatureSettings settings, int lookupKind, BLBitArray plan) {
  const int scriptTag = 0x6C61746E; // 'latn'
  const int dfltScriptTag = 0x44464C54; // 'DFLT'

  final GSubGPos d = otFaceImpl.layout.kinds[lookupKind];
  final RawTable table = otFaceImpl.layout.tables[lookupKind];

  if (table.isEmpty) return BLResultCode.kSuccess;

  final Uint8List data = table.data;
  final int scriptListOffsets = table.offset + d.scriptListOffset;
  final int scriptListSize = _u32(table.size - d.scriptListOffset);
  final int featureListOffsets = table.offset + d.featureListOffset;
  final int featureListSize = _u32(table.size - d.featureListOffset);

  _findScriptInScriptList(
      data, scriptListOffsets, scriptListSize, scriptTag, dfltScriptTag);
  final int scriptTable = _scriptTableOut;
  final int scriptTableSize = _scriptTableSizeOut;

  if (scriptTableSize == 0) return BLResultCode.kSuccess;

  if (scriptTableSize < GSubGPosTable.kScriptTableBaseSize) {
    return BLResultCode.kSuccess;
  }

  final int langSysOffset = rdU16(data, scriptTable);

  if (langSysOffset == 0) return BLResultCode.kSuccess;

  final int langSysTable = scriptTable + langSysOffset;
  final int langSysTableSize = _u32(scriptTableSize - langSysOffset);
  if (langSysTableSize < GSubGPosTable.kLangSysTableBaseSize) {
    return BLResultCode.kSuccess;
  }

  final int featureIndexCount = rdU16(data, langSysTable + 4);
  final int requiredLangSysTableSize =
      GSubGPosTable.kLangSysTableBaseSize + featureIndexCount * 2;

  if (langSysTableSize < requiredLangSysTableSize) {
    return BLResultCode.kSuccess;
  }

  final int featureCount = rdU16(data, featureListOffsets);
  if (featureListSize < 2 + featureCount * 2) return BLResultCode.kSuccess;

  final int lookupCount = otFaceImpl.layout.byKind(lookupKind).lookupCount;

  final List<Uint32List?> planBits = <Uint32List?>[null];
  final BLResult r = blBitArrayReplaceOp(plan, lookupCount, planBits);
  if (r != BLResultCode.kSuccess) return r;

  _populateGSubGPosLookupBits(
      data,
      langSysTable,
      featureListOffsets,
      featureListSize,
      featureIndexCount,
      featureCount,
      lookupCount,
      settings,
      planBits[0]!);

  return BLResultCode.kSuccess;
}

/// `LayoutImpl::calculate_gsub_plan()`.
BLResult calculateGSubPlan(OTFaceImpl otFaceImpl,
        BLFontFeatureSettings settings, BLBitArray plan) =>
    _calculateGSubGPosPlan(otFaceImpl, settings, LookupKind.kGSUB, plan);

/// `LayoutImpl::calculate_gpos_plan()`.
BLResult calculateGPosPlan(OTFaceImpl otFaceImpl,
        BLFontFeatureSettings settings, BLBitArray plan) =>
    _calculateGSubGPosPlan(otFaceImpl, settings, LookupKind.kGPOS, plan);

// bl::OpenType::LayoutImpl - Init
// ===============================

/// `LayoutImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  BLResult r;

  if (tables.gdef.isNotEmpty) {
    r = _initGDef(otFaceImpl, tables.gdef);
    if (r != BLResultCode.kSuccess) return r;
  }

  if (tables.gsub.isNotEmpty) {
    r = _initGSubGPos(otFaceImpl, tables.gsub, LookupKind.kGSUB);
    if (r != BLResultCode.kSuccess) return r;
  }

  if (tables.gpos.isNotEmpty) {
    r = _initGSubGPos(otFaceImpl, tables.gpos, LookupKind.kGPOS);
    if (r != BLResultCode.kSuccess) return r;
  }

  r = otFaceImpl.layout.allocateLookupStatusBits();
  if (r != BLResultCode.kSuccess) return r;

  // Some fonts have both 'GPOS' and 'kern' tables, but 'kern' feature is not
  // provided by GPOS. The practice is to use both GPOS and kern tables in
  // this case, basically breaking the rule of not using legacy tables when
  // GSUB/GPOS are provided. We use `OTFaceFlags::kGPosKernAvailable` flag to
  // decide which table to use.
  if ((otFaceImpl.otFlags & OTFaceFlags.kGPosLookupList) != 0) {
    if (otFaceImpl.featureTagSet.hasKnownTag(ftd.FeatureId.kKERN)) {
      otFaceImpl.otFlags |= OTFaceFlags.kGPosKernAvailable;
    }
  }

  return BLResultCode.kSuccess;
}
