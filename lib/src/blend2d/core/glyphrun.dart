// Port of blend2d/core/glyphrun.h (BLGlyphRun, BLGlyphRunIterator).
//
// Pointers of upstream are expressed as typed lists plus an element index;
// advances (strides) are in elements, not bytes:
//
// - glyph data is a `Uint32List` (glyph ids in the low 16 bits or full
//   32-bit values) read at `glyphIndex + i * glyphAdvance`;
// - placement data is either an `Int32List` holding `BLGlyphPlacement`
//   records (4 ints: placement x/y, advance x/y) for
//   [BLGlyphPlacementType.kAdvanceOffset] / [BLGlyphPlacementType.kDesignUnits]
//   or a `Float64List` holding `BLPoint` records (2 doubles) for the other
//   placement types (upstream reinterprets the same `void*`).

import 'dart:typed_data';

/// `BLGlyphRunFlags`.
abstract final class BLGlyphRunFlags {
  static const int kNoFlags = 0;
  static const int kUcs4Content = 0x10000000;
  static const int kInvalidText = 0x20000000;
  static const int kUndefinedGlyphs = 0x40000000;
  static const int kInvalidFontData = 0x80000000;
}

/// `BLGlyphPlacementType`.
abstract final class BLGlyphPlacementType {
  static const int kNone = 0;
  static const int kAdvanceOffset = 1;
  static const int kDesignUnits = 2;
  static const int kUserUnits = 3;
  static const int kAbsoluteUnits = 4;
  static const int kMaxValue = 4;
}

/// `BLGlyphRun`.
final class BLGlyphRun {
  Uint32List? glyphData;
  int glyphIndex = 0;
  TypedData? placementData;
  int placementIndex = 0;
  int size = 0;
  int reserved = 0;
  int placementType = 0;

  /// Glyph advance in elements (upstream: in bytes).
  int glyphAdvance = 0;

  /// Placement advance in elements (upstream: in bytes).
  int placementAdvance = 0;
  int flags = 0;

  void reset() {
    glyphData = null;
    glyphIndex = 0;
    placementData = null;
    placementIndex = 0;
    size = 0;
    reserved = 0;
    placementType = 0;
    glyphAdvance = 0;
    placementAdvance = 0;
    flags = 0;
  }

  bool get isEmpty => size == 0;

  /// `set_glyph_data(data, advance)`.
  void setGlyphData(Uint32List data, [int index = 0, int advance = 1]) {
    glyphData = data;
    glyphIndex = index;
    glyphAdvance = advance;
  }

  void resetGlyphIdData() {
    glyphData = null;
    glyphIndex = 0;
    glyphAdvance = 0;
  }

  /// `set_placement_data(data, advance)`; [advance] defaults to the record
  /// size of the list type (4 for `Int32List`, 2 for `Float64List`).
  void setPlacementData(TypedData data, [int index = 0, int? advance]) {
    placementData = data;
    placementIndex = index;
    placementAdvance = advance ?? (data is Int32List ? 4 : 2);
  }

  void resetPlacementData() {
    placementData = null;
    placementIndex = 0;
    placementAdvance = 0;
  }
}

/// `BLGlyphRunIterator`.
final class BLGlyphRunIterator {
  int index = 0;
  int size = 0;
  Uint32List? glyphData;
  int glyphPos = 0;
  TypedData? placementData;
  int placementPos = 0;
  int glyphAdvance = 0;
  int placementAdvance = 0;

  BLGlyphRunIterator([BLGlyphRun? glyphRun]) {
    if (glyphRun != null) resetTo(glyphRun);
  }

  void reset() {
    index = 0;
    size = 0;
    glyphData = null;
    glyphPos = 0;
    placementData = null;
    placementPos = 0;
    glyphAdvance = 0;
    placementAdvance = 0;
  }

  void resetTo(BLGlyphRun glyphRun) {
    index = 0;
    size = glyphRun.size;
    glyphData = glyphRun.glyphData;
    glyphPos = glyphRun.glyphIndex;
    placementData = glyphRun.placementData;
    placementPos = glyphRun.placementIndex;
    glyphAdvance = glyphRun.glyphAdvance;
    placementAdvance = glyphRun.placementAdvance;
  }

  bool get isEmpty => size == 0;
  bool get atEnd => index == size;
  bool get hasPlacement => placementData != null;

  int get glyphId => glyphData![glyphPos];

  void advance() {
    assert(!atEnd);
    index++;
    glyphPos += glyphAdvance;
    placementPos += placementAdvance;
  }
}
