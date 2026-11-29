// Port of blend2d/core/fontdefs.h: font enums and plain font structs.
//
// Structs are mutable Dart classes with the same fields as upstream; `float`
// fields of BLFontMetrics hold values rounded to float32 (writers round with
// `Math.f32`), integers are Dart ints. The unions of upstream
// (`ascent_by_orientation[2]`, ...) are accessor pairs.

import 'dart:typed_data';

import 'geometry.dart';

/// `BLOrientation`.
abstract final class BLOrientation {
  static const int kHorizontal = 0;
  static const int kVertical = 1;
  static const int kMaxValue = 1;
}

/// `BLFontFaceType`.
abstract final class BLFontFaceType {
  static const int kNone = 0;
  static const int kOpenType = 1;
  static const int kMaxValue = 1;
}

/// `BLFontStretch`.
abstract final class BLFontStretch {
  static const int kUltraCondensed = 1;
  static const int kExtraCondensed = 2;
  static const int kCondensed = 3;
  static const int kSemiCondensed = 4;
  static const int kNormal = 5;
  static const int kSemiExpanded = 6;
  static const int kExpanded = 7;
  static const int kExtraExpanded = 8;
  static const int kUltraExpanded = 9;
  static const int kMaxValue = 9;
}

/// `BLFontStyle`.
abstract final class BLFontStyle {
  static const int kNormal = 0;
  static const int kOblique = 1;
  static const int kItalic = 2;
  static const int kMaxValue = 2;
}

/// `BLFontWeight`.
abstract final class BLFontWeight {
  static const int kThin = 100;
  static const int kExtraLight = 200;
  static const int kLight = 300;
  static const int kSemiLight = 350;
  static const int kNormal = 400;
  static const int kMedium = 500;
  static const int kSemiBold = 600;
  static const int kBold = 700;
  static const int kExtraBold = 800;
  static const int kBlack = 900;
  static const int kExtraBlack = 950;
}

/// `BLFontStringId`.
abstract final class BLFontStringId {
  static const int kCopyrightNotice = 0;
  static const int kFamilyName = 1;
  static const int kSubfamilyName = 2;
  static const int kUniqueIdentifier = 3;
  static const int kFullName = 4;
  static const int kVersionString = 5;
  static const int kPostScriptName = 6;
  static const int kTrademark = 7;
  static const int kManufacturerName = 8;
  static const int kDesignerName = 9;
  static const int kDescription = 10;
  static const int kVendorUrl = 11;
  static const int kDesignerUrl = 12;
  static const int kLicenseDescription = 13;
  static const int kLicenseInfoUrl = 14;
  static const int kReserved = 15;
  static const int kTypographicFamilyName = 16;
  static const int kTypographicSubfamilyName = 17;
  static const int kCompatibleFullName = 18;
  static const int kSampleText = 19;
  static const int kPostScriptCidName = 20;
  static const int kWwsFamilyName = 21;
  static const int kWwsSubfamilyName = 22;
  static const int kLightBackgroundPalette = 23;
  static const int kDarkBackgroundPalette = 24;
  static const int kVariationsPostScriptPrefix = 25;
  static const int kCommonMaxValue = 26;
  static const int kCustomStartIndex = 255;
}

/// `BLFontCoverageGroup` (only the bounds; groups are bit indexes 0..127 of
/// [BLFontCoverageInfo], see upstream's fontdefs.h for the names).
abstract final class BLFontCoverageGroup {
  static const int kBasicLatin = 0;
  static const int kMaxValue = 127;
}

/// `BLTextDirection`.
abstract final class BLTextDirection {
  static const int kLtr = 0;
  static const int kRtl = 1;
  static const int kMaxValue = 1;
}

/// `BLGlyphInfo`.
final class BLGlyphInfo {
  int cluster;
  int reserved;

  BLGlyphInfo([this.cluster = 0, this.reserved = 0]);

  void reset() {
    cluster = 0;
    reserved = 0;
  }
}

/// `BLGlyphPlacement` (placement and advance in design or user units).
final class BLGlyphPlacement {
  final BLPointI placement;
  final BLPointI advance;

  BLGlyphPlacement([BLPointI? placement, BLPointI? advance])
      : placement = placement ?? BLPointI(),
        advance = advance ?? BLPointI();

  void reset() {
    placement.reset();
    advance.reset();
  }
}

/// `BLGlyphMappingState`.
final class BLGlyphMappingState {
  int glyphCount = 0;
  int undefinedFirst = 0;
  int undefinedCount = 0;

  void reset() {
    glyphCount = 0;
    undefinedFirst = 0;
    undefinedCount = 0;
  }
}

/// `BLGlyphOutlineSinkInfo`.
final class BLGlyphOutlineSinkInfo {
  int glyphIndex = 0;
  int contourCount = 0;
}

/// `BLFontCoverageInfo`.
final class BLFontCoverageInfo {
  final Uint32List data = Uint32List(4);

  void reset() {
    data[0] = 0;
    data[1] = 0;
    data[2] = 0;
    data[3] = 0;
  }

  bool get isEmpty => (data[0] | data[1] | data[2] | data[3]) == 0;

  bool hasBit(int index) => ((data[index ~/ 32] >> (index % 32)) & 0x1) != 0;

  void setBit(int index) {
    data[index ~/ 32] |= 1 << (index % 32);
  }

  void clearBit(int index) {
    data[index ~/ 32] &= ~(1 << (index % 32));
  }

  bool equals(BLFontCoverageInfo other) =>
      data[0] == other.data[0] &&
      data[1] == other.data[1] &&
      data[2] == other.data[2] &&
      data[3] == other.data[3];

  void assign(BLFontCoverageInfo other) {
    data.setAll(0, other.data);
  }
}

/// `BLFontPanoseInfo` (10 bytes; the named views of upstream's union are
/// the byte indexes documented there).
final class BLFontPanoseInfo {
  final Uint8List data = Uint8List(10);

  int get familyKind => data[0];

  void reset() => data.fillRange(0, 10, 0);

  bool get isEmpty {
    int x = 0;
    for (int i = 0; i < 10; i++) {
      x |= data[i];
    }
    return x == 0;
  }

  void assign(BLFontPanoseInfo other) {
    data.setAll(0, other.data);
  }
}

/// `BLFontMatrix`.
final class BLFontMatrix {
  double m00;
  double m01;
  double m10;
  double m11;

  BLFontMatrix(
      [this.m00 = 0.0, this.m01 = 0.0, this.m10 = 0.0, this.m11 = 0.0]);

  /// `reset()` - identity.
  void resetToIdentity() {
    m00 = 1.0;
    m01 = 0.0;
    m10 = 0.0;
    m11 = 1.0;
  }

  void reset(
      double m00Value, double m01Value, double m10Value, double m11Value) {
    m00 = m00Value;
    m01 = m01Value;
    m10 = m10Value;
    m11 = m11Value;
  }

  void assign(BLFontMatrix other) {
    m00 = other.m00;
    m01 = other.m01;
    m10 = other.m10;
    m11 = other.m11;
  }

  /// `m[index]`.
  double operator [](int index) => switch (index) {
        0 => m00,
        1 => m01,
        2 => m10,
        _ => m11,
      };
}

/// `BLFontMetrics` (all values are float32).
final class BLFontMetrics {
  double size = 0.0;
  double ascent = 0.0;
  double vAscent = 0.0;
  double descent = 0.0;
  double vDescent = 0.0;
  double lineGap = 0.0;
  double xHeight = 0.0;
  double capHeight = 0.0;
  double xMin = 0.0;
  double yMin = 0.0;
  double xMax = 0.0;
  double yMax = 0.0;
  double underlinePosition = 0.0;
  double underlineThickness = 0.0;
  double strikethroughPosition = 0.0;
  double strikethroughThickness = 0.0;

  /// `ascent_by_orientation[o]`.
  double ascentByOrientation(int o) => o == 0 ? ascent : vAscent;

  /// `descent_by_orientation[o]`.
  double descentByOrientation(int o) => o == 0 ? descent : vDescent;

  void reset() => assign(BLFontMetrics());

  void assign(BLFontMetrics o) {
    size = o.size;
    ascent = o.ascent;
    vAscent = o.vAscent;
    descent = o.descent;
    vDescent = o.vDescent;
    lineGap = o.lineGap;
    xHeight = o.xHeight;
    capHeight = o.capHeight;
    xMin = o.xMin;
    yMin = o.yMin;
    xMax = o.xMax;
    yMax = o.yMax;
    underlinePosition = o.underlinePosition;
    underlineThickness = o.underlineThickness;
    strikethroughPosition = o.strikethroughPosition;
    strikethroughThickness = o.strikethroughThickness;
  }
}

/// `BLFontDesignMetrics`.
final class BLFontDesignMetrics {
  int unitsPerEm = 0;
  int lowestPpem = 0;
  int lineGap = 0;
  int xHeight = 0;
  int capHeight = 0;
  int ascent = 0;
  int vAscent = 0;
  int descent = 0;
  int vDescent = 0;
  int hMinLsb = 0;
  int vMinLsb = 0;
  int hMinTsb = 0;
  int vMinTsb = 0;
  int hMaxAdvance = 0;
  int vMaxAdvance = 0;
  final BLBoxI glyphBoundingBox = BLBoxI();
  int underlinePosition = 0;
  int underlineThickness = 0;
  int strikethroughPosition = 0;
  int strikethroughThickness = 0;

  /// `ascent_by_orientation[o]`.
  int ascentByOrientation(int o) => o == 0 ? ascent : vAscent;

  void setAscentByOrientation(int o, int v) =>
      o == 0 ? ascent = v : vAscent = v;

  /// `descent_by_orientation[o]`.
  int descentByOrientation(int o) => o == 0 ? descent : vDescent;

  void setDescentByOrientation(int o, int v) =>
      o == 0 ? descent = v : vDescent = v;

  /// `min_lsb_by_orientation[o]`.
  int minLsbByOrientation(int o) => o == 0 ? hMinLsb : vMinLsb;

  void setMinLsbByOrientation(int o, int v) =>
      o == 0 ? hMinLsb = v : vMinLsb = v;

  /// `min_tsb_by_orientation[o]`.
  int minTsbByOrientation(int o) => o == 0 ? hMinTsb : vMinTsb;

  void setMinTsbByOrientation(int o, int v) =>
      o == 0 ? hMinTsb = v : vMinTsb = v;

  /// `max_advance_by_orientation[o]`.
  int maxAdvanceByOrientation(int o) => o == 0 ? hMaxAdvance : vMaxAdvance;

  void setMaxAdvanceByOrientation(int o, int v) =>
      o == 0 ? hMaxAdvance = v : vMaxAdvance = v;

  void reset() => assign(BLFontDesignMetrics());

  void assign(BLFontDesignMetrics o) {
    unitsPerEm = o.unitsPerEm;
    lowestPpem = o.lowestPpem;
    lineGap = o.lineGap;
    xHeight = o.xHeight;
    capHeight = o.capHeight;
    ascent = o.ascent;
    vAscent = o.vAscent;
    descent = o.descent;
    vDescent = o.vDescent;
    hMinLsb = o.hMinLsb;
    vMinLsb = o.vMinLsb;
    hMinTsb = o.hMinTsb;
    vMinTsb = o.vMinTsb;
    hMaxAdvance = o.hMaxAdvance;
    vMaxAdvance = o.vMaxAdvance;
    glyphBoundingBox.reset(o.glyphBoundingBox.x0, o.glyphBoundingBox.y0,
        o.glyphBoundingBox.x1, o.glyphBoundingBox.y1);
    underlinePosition = o.underlinePosition;
    underlineThickness = o.underlineThickness;
    strikethroughPosition = o.strikethroughPosition;
    strikethroughThickness = o.strikethroughThickness;
  }
}

/// `BLTextMetrics`.
final class BLTextMetrics {
  final BLPoint advance = BLPoint();
  final BLPoint leadingBearing = BLPoint();
  final BLPoint trailingBearing = BLPoint();
  final BLBox boundingBox = BLBox();

  void reset() {
    advance.reset();
    leadingBearing.reset();
    trailingBearing.reset();
    boundingBox.reset();
  }
}
