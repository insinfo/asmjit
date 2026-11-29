// Port of blend2d/core/geometry.h: geometry enums and the simple geometry
// types (points, sizes, boxes, rectangles, lines, triangles, round rects,
// circles, ellipses and arcs) with their operators.
//
// The C++ structs are mutable value types; here they're mutable classes, so
// copying needs an explicit `copy()` / `reset(other)`.
import '../geometry/math.dart';

/// Direction of a geometry used by geometric primitives and paths
/// (`BLGeometryDirection`).
abstract final class BLGeometryDirection {
  /// No direction specified (BL_GEOMETRY_DIRECTION_NONE).
  static const int kNone = 0;

  /// Clockwise direction (BL_GEOMETRY_DIRECTION_CW).
  static const int kCW = 1;

  /// Counter-clockwise direction (BL_GEOMETRY_DIRECTION_CCW).
  static const int kCCW = 2;
}

/// Geometry type (`BLGeometryType`).
abstract final class BLGeometryType {
  /// No geometry provided (BL_GEOMETRY_TYPE_NONE).
  static const int kNone = 0;

  /// [BLBoxI] struct (BL_GEOMETRY_TYPE_BOXI).
  static const int kBoxI = 1;

  /// [BLBox] struct (BL_GEOMETRY_TYPE_BOXD).
  static const int kBoxD = 2;

  /// [BLRectI] struct (BL_GEOMETRY_TYPE_RECTI).
  static const int kRectI = 3;

  /// [BLRect] struct (BL_GEOMETRY_TYPE_RECTD).
  static const int kRectD = 4;

  /// [BLCircle] struct (BL_GEOMETRY_TYPE_CIRCLE).
  static const int kCircle = 5;

  /// [BLEllipse] struct (BL_GEOMETRY_TYPE_ELLIPSE).
  static const int kEllipse = 6;

  /// [BLRoundRect] struct (BL_GEOMETRY_TYPE_ROUND_RECT).
  static const int kRoundRect = 7;

  /// [BLArc] struct (BL_GEOMETRY_TYPE_ARC).
  static const int kArc = 8;

  /// [BLArc] struct representing chord (BL_GEOMETRY_TYPE_CHORD).
  static const int kChord = 9;

  /// [BLArc] struct representing pie (BL_GEOMETRY_TYPE_PIE).
  static const int kPie = 10;

  /// [BLLine] struct (BL_GEOMETRY_TYPE_LINE).
  static const int kLine = 11;

  /// [BLTriangle] struct (BL_GEOMETRY_TYPE_TRIANGLE).
  static const int kTriangle = 12;

  /// `List<BLPointI>` representing a polyline (BL_GEOMETRY_TYPE_POLYLINEI).
  static const int kPolylineI = 13;

  /// `List<BLPoint>` representing a polyline (BL_GEOMETRY_TYPE_POLYLINED).
  static const int kPolylineD = 14;

  /// `List<BLPointI>` representing a polygon (BL_GEOMETRY_TYPE_POLYGONI).
  static const int kPolygonI = 15;

  /// `List<BLPoint>` representing a polygon (BL_GEOMETRY_TYPE_POLYGOND).
  static const int kPolygonD = 16;

  /// `List<BLBoxI>` (BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXI).
  static const int kArrayViewBoxI = 17;

  /// `List<BLBox>` (BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXD).
  static const int kArrayViewBoxD = 18;

  /// `List<BLRectI>` (BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTI).
  static const int kArrayViewRectI = 19;

  /// `List<BLRect>` (BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTD).
  static const int kArrayViewRectD = 20;

  /// BLPath (BL_GEOMETRY_TYPE_PATH).
  static const int kPath = 21;

  /// Maximum value of `BLGeometryType` (BL_GEOMETRY_TYPE_MAX_VALUE).
  static const int kMaxValue = 21;

  /// The last simple type (BL_GEOMETRY_TYPE_SIMPLE_LAST).
  static const int kSimpleLast = kTriangle;
}

/// Fill rule (`BLFillRule`).
abstract final class BLFillRule {
  /// Non-zero fill-rule (BL_FILL_RULE_NON_ZERO).
  static const int kNonZero = 0;

  /// Even-odd fill-rule (BL_FILL_RULE_EVEN_ODD).
  static const int kEvenOdd = 1;

  /// Maximum value of `BLFillRule` (BL_FILL_RULE_MAX_VALUE).
  static const int kMaxValue = 1;
}

/// Hit-test result (`BLHitTest`).
abstract final class BLHitTest {
  /// Fully in (BL_HIT_TEST_IN).
  static const int kIn = 0;

  /// Partially in/out (BL_HIT_TEST_PART).
  static const int kPart = 1;

  /// Fully out (BL_HIT_TEST_OUT).
  static const int kOut = 2;

  /// Hit test failed (invalid argument, NaNs, etc) (BL_HIT_TEST_INVALID).
  static const int kInvalid = 0xFFFFFFFF;
}

/// Point specified as [x, y] using `int` as a storage type (`BLPointI`).
final class BLPointI {
  int x;
  int y;

  BLPointI([this.x = 0, this.y = 0]);

  BLPointI copy() => BLPointI(x, y);

  void reset([int xValue = 0, int yValue = 0]) {
    x = xValue;
    y = yValue;
  }

  void resetTo(BLPointI other) => reset(other.x, other.y);

  bool equals(BLPointI other) => x == other.x && y == other.y;

  @override
  bool operator ==(Object other) => other is BLPointI && equals(other);

  @override
  int get hashCode => Object.hash(x, y);

  BLPointI operator -() => BLPointI(-x, -y);
  BLPointI operator +(BLPointI b) => BLPointI(x + b.x, y + b.y);
  BLPointI operator -(BLPointI b) => BLPointI(x - b.x, y - b.y);
  BLPointI operator *(BLPointI b) => BLPointI(x * b.x, y * b.y);

  @override
  String toString() => 'BLPointI($x, $y)';
}

/// Size specified as [w, h] using `int` as a storage type (`BLSizeI`).
final class BLSizeI {
  int w;
  int h;

  BLSizeI([this.w = 0, this.h = 0]);

  BLSizeI copy() => BLSizeI(w, h);

  void reset([int wValue = 0, int hValue = 0]) {
    w = wValue;
    h = hValue;
  }

  void resetTo(BLSizeI other) => reset(other.w, other.h);

  bool equals(BLSizeI other) => w == other.w && h == other.h;

  @override
  bool operator ==(Object other) => other is BLSizeI && equals(other);

  @override
  int get hashCode => Object.hash(w, h);

  @override
  String toString() => 'BLSizeI($w, $h)';
}

/// Box specified as [x0, y0, x1, y1] using `int` as a storage type
/// (`BLBoxI`).
final class BLBoxI {
  int x0;
  int y0;
  int x1;
  int y1;

  BLBoxI([this.x0 = 0, this.y0 = 0, this.x1 = 0, this.y1 = 0]);

  BLBoxI copy() => BLBoxI(x0, y0, x1, y1);

  void reset(
      [int x0Value = 0, int y0Value = 0, int x1Value = 0, int y1Value = 0]) {
    x0 = x0Value;
    y0 = y0Value;
    x1 = x1Value;
    y1 = y1Value;
  }

  void resetTo(BLBoxI other) => reset(other.x0, other.y0, other.x1, other.y1);

  bool equals(BLBoxI other) =>
      x0 == other.x0 && y0 == other.y0 && x1 == other.x1 && y1 == other.y1;

  bool contains(int x, int y) => x >= x0 && y >= y0 && x < x1 && y < y1;

  bool containsPoint(BLPointI pt) => contains(pt.x, pt.y);

  @override
  bool operator ==(Object other) => other is BLBoxI && equals(other);

  @override
  int get hashCode => Object.hash(x0, y0, x1, y1);

  @override
  String toString() => 'BLBoxI($x0, $y0, $x1, $y1)';
}

/// Rectangle specified as [x, y, w, h] using `int` as a storage type
/// (`BLRectI`).
final class BLRectI {
  int x;
  int y;
  int w;
  int h;

  BLRectI([this.x = 0, this.y = 0, this.w = 0, this.h = 0]);

  BLRectI copy() => BLRectI(x, y, w, h);

  void reset([int xValue = 0, int yValue = 0, int wValue = 0, int hValue = 0]) {
    x = xValue;
    y = yValue;
    w = wValue;
    h = hValue;
  }

  void resetTo(BLRectI other) => reset(other.x, other.y, other.w, other.h);

  bool equals(BLRectI other) =>
      x == other.x && y == other.y && w == other.w && h == other.h;

  @override
  bool operator ==(Object other) => other is BLRectI && equals(other);

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'BLRectI($x, $y, $w, $h)';
}

/// Point specified as [x, y] using `double` as a storage type (`BLPoint`).
final class BLPoint {
  double x;
  double y;

  BLPoint([this.x = 0.0, this.y = 0.0]);

  /// `BLPoint(const BLPointI&)`.
  BLPoint.fromPointI(BLPointI other)
      : x = other.x.toDouble(),
        y = other.y.toDouble();

  BLPoint copy() => BLPoint(x, y);

  void reset([double xValue = 0.0, double yValue = 0.0]) {
    x = xValue;
    y = yValue;
  }

  void resetTo(BLPoint other) => reset(other.x, other.y);

  /// `equals()` - IEEE comparison (`0.0 == -0.0`, `NaN != NaN`).
  bool equals(BLPoint other) => blEquals(x, other.x) && blEquals(y, other.y);

  @override
  bool operator ==(Object other) => other is BLPoint && equals(other);

  @override
  int get hashCode => Object.hash(x, y);

  BLPoint operator -() => BLPoint(-x, -y);
  BLPoint operator +(BLPoint b) => BLPoint(x + b.x, y + b.y);
  BLPoint operator -(BLPoint b) => BLPoint(x - b.x, y - b.y);
  BLPoint operator *(BLPoint b) => BLPoint(x * b.x, y * b.y);
  BLPoint operator /(BLPoint b) => BLPoint(x / b.x, y / b.y);

  /// `BLPoint + double`.
  BLPoint addScalar(double b) => BLPoint(x + b, y + b);

  /// `BLPoint - double`.
  BLPoint subScalar(double b) => BLPoint(x - b, y - b);

  /// `BLPoint * double`.
  BLPoint mulScalar(double b) => BLPoint(x * b, y * b);

  /// `BLPoint / double`.
  BLPoint divScalar(double b) => BLPoint(x / b, y / b);

  /// `bl_abs(BLPoint)`.
  BLPoint abs() => BLPoint(blAbs(x), blAbs(y));

  /// `bl_min(BLPoint, BLPoint)`.
  static BLPoint min(BLPoint a, BLPoint b) =>
      BLPoint(blMin(a.x, b.x), blMin(a.y, b.y));

  /// `bl_max(BLPoint, BLPoint)`.
  static BLPoint max(BLPoint a, BLPoint b) =>
      BLPoint(blMax(a.x, b.x), blMax(a.y, b.y));

  /// `bl_clamp(BLPoint, double, double)`.
  static BLPoint clamp(BLPoint a, double b, double c) =>
      BLPoint(blMin(c, blMax(b, a.x)), blMin(c, blMax(b, a.y)));

  @override
  String toString() => 'BLPoint($x, $y)';
}

/// Size specified as [w, h] using `double` as a storage type (`BLSize`).
final class BLSize {
  double w;
  double h;

  BLSize([this.w = 0.0, this.h = 0.0]);

  /// `BLSize(const BLSizeI&)`.
  BLSize.fromSizeI(BLSizeI other)
      : w = other.w.toDouble(),
        h = other.h.toDouble();

  BLSize copy() => BLSize(w, h);

  void reset([double wValue = 0.0, double hValue = 0.0]) {
    w = wValue;
    h = hValue;
  }

  void resetTo(BLSize other) => reset(other.w, other.h);

  bool equals(BLSize other) => blEquals(w, other.w) && blEquals(h, other.h);

  @override
  bool operator ==(Object other) => other is BLSize && equals(other);

  @override
  int get hashCode => Object.hash(w, h);

  /// `bl_abs(BLSize)`.
  BLSize abs() => BLSize(blAbs(w), blAbs(h));

  /// `bl_min(BLSize, BLSize)`.
  static BLSize min(BLSize a, BLSize b) =>
      BLSize(blMin(a.w, b.w), blMin(a.h, b.h));

  /// `bl_max(BLSize, BLSize)`.
  static BLSize max(BLSize a, BLSize b) =>
      BLSize(blMax(a.w, b.w), blMax(a.h, b.h));

  @override
  String toString() => 'BLSize($w, $h)';
}

/// Box specified as [x0, y0, x1, y1] using `double` as a storage type
/// (`BLBox`).
final class BLBox {
  double x0;
  double y0;
  double x1;
  double y1;

  BLBox([this.x0 = 0.0, this.y0 = 0.0, this.x1 = 0.0, this.y1 = 0.0]);

  /// `BLBox(const BLBoxI&)`.
  BLBox.fromBoxI(BLBoxI other)
      : x0 = other.x0.toDouble(),
        y0 = other.y0.toDouble(),
        x1 = other.x1.toDouble(),
        y1 = other.y1.toDouble();

  BLBox copy() => BLBox(x0, y0, x1, y1);

  void reset(
      [double x0Value = 0.0,
      double y0Value = 0.0,
      double x1Value = 0.0,
      double y1Value = 0.0]) {
    x0 = x0Value;
    y0 = y0Value;
    x1 = x1Value;
    y1 = y1Value;
  }

  void resetTo(BLBox other) => reset(other.x0, other.y0, other.x1, other.y1);

  bool equals(BLBox other) =>
      blEquals(x0, other.x0) &&
      blEquals(y0, other.y0) &&
      blEquals(x1, other.x1) &&
      blEquals(y1, other.y1);

  bool contains(double x, double y) => x >= x0 && y >= y0 && x < x1 && y < y1;

  bool containsPoint(BLPoint pt) => contains(pt.x, pt.y);

  @override
  bool operator ==(Object other) => other is BLBox && equals(other);

  @override
  int get hashCode => Object.hash(x0, y0, x1, y1);

  /// `BLBox + BLPoint`.
  BLBox operator +(BLPoint b) => BLBox(x0 + b.x, y0 + b.y, x1 + b.x, y1 + b.y);

  /// `BLBox - BLPoint`.
  BLBox operator -(BLPoint b) => BLBox(x0 - b.x, y0 - b.y, x1 - b.x, y1 - b.y);

  /// `BLBox * BLPoint`.
  BLBox operator *(BLPoint b) => BLBox(x0 * b.x, y0 * b.y, x1 * b.x, y1 * b.y);

  /// `BLBox / BLPoint`.
  BLBox operator /(BLPoint b) => BLBox(x0 / b.x, y0 / b.y, x1 / b.x, y1 / b.y);

  /// `BLBox + double`.
  BLBox addScalar(double b) => BLBox(x0 + b, y0 + b, x1 + b, y1 + b);

  /// `BLBox - double`.
  BLBox subScalar(double b) => BLBox(x0 - b, y0 - b, x1 - b, y1 - b);

  /// `BLBox * double`.
  BLBox mulScalar(double b) => BLBox(x0 * b, y0 * b, x1 * b, y1 * b);

  /// `BLBox / double`.
  BLBox divScalar(double b) => BLBox(x0 / b, y0 / b, x1 / b, y1 / b);

  @override
  String toString() => 'BLBox($x0, $y0, $x1, $y1)';
}

/// Rectangle specified as [x, y, w, h] using `double` as a storage type
/// (`BLRect`).
final class BLRect {
  double x;
  double y;
  double w;
  double h;

  BLRect([this.x = 0.0, this.y = 0.0, this.w = 0.0, this.h = 0.0]);

  /// `BLRect(const BLRectI&)`.
  BLRect.fromRectI(BLRectI other)
      : x = other.x.toDouble(),
        y = other.y.toDouble(),
        w = other.w.toDouble(),
        h = other.h.toDouble();

  BLRect copy() => BLRect(x, y, w, h);

  void reset(
      [double xValue = 0.0,
      double yValue = 0.0,
      double wValue = 0.0,
      double hValue = 0.0]) {
    x = xValue;
    y = yValue;
    w = wValue;
    h = hValue;
  }

  void resetTo(BLRect other) => reset(other.x, other.y, other.w, other.h);

  bool equals(BLRect other) =>
      blEquals(x, other.x) &&
      blEquals(y, other.y) &&
      blEquals(w, other.w) &&
      blEquals(h, other.h);

  @override
  bool operator ==(Object other) => other is BLRect && equals(other);

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'BLRect($x, $y, $w, $h)';
}

/// Line specified as [x0, y0, x1, y1] using `double` as a storage type
/// (`BLLine`).
final class BLLine {
  double x0;
  double y0;
  double x1;
  double y1;

  BLLine([this.x0 = 0.0, this.y0 = 0.0, this.x1 = 0.0, this.y1 = 0.0]);

  BLLine copy() => BLLine(x0, y0, x1, y1);

  void reset(
      [double x0Value = 0.0,
      double y0Value = 0.0,
      double x1Value = 0.0,
      double y1Value = 0.0]) {
    x0 = x0Value;
    y0 = y0Value;
    x1 = x1Value;
    y1 = y1Value;
  }

  void resetTo(BLLine other) => reset(other.x0, other.y0, other.x1, other.y1);

  bool equals(BLLine other) =>
      blEquals(x0, other.x0) &&
      blEquals(y0, other.y0) &&
      blEquals(x1, other.x1) &&
      blEquals(y1, other.y1);

  @override
  bool operator ==(Object other) => other is BLLine && equals(other);

  @override
  int get hashCode => Object.hash(x0, y0, x1, y1);

  @override
  String toString() => 'BLLine($x0, $y0, $x1, $y1)';
}

/// Triangle data specified as [x0, y0, x1, y1, x2, y2] using `double` as a
/// storage type (`BLTriangle`).
final class BLTriangle {
  double x0;
  double y0;
  double x1;
  double y1;
  double x2;
  double y2;

  BLTriangle(
      [this.x0 = 0.0,
      this.y0 = 0.0,
      this.x1 = 0.0,
      this.y1 = 0.0,
      this.x2 = 0.0,
      this.y2 = 0.0]);

  BLTriangle copy() => BLTriangle(x0, y0, x1, y1, x2, y2);

  void reset(
      [double x0Value = 0.0,
      double y0Value = 0.0,
      double x1Value = 0.0,
      double y1Value = 0.0,
      double x2Value = 0.0,
      double y2Value = 0.0]) {
    x0 = x0Value;
    y0 = y0Value;
    x1 = x1Value;
    y1 = y1Value;
    x2 = x2Value;
    y2 = y2Value;
  }

  void resetTo(BLTriangle other) =>
      reset(other.x0, other.y0, other.x1, other.y1, other.x2, other.y2);

  bool equals(BLTriangle other) =>
      blEquals(x0, other.x0) &&
      blEquals(y0, other.y0) &&
      blEquals(x1, other.x1) &&
      blEquals(y1, other.y1) &&
      blEquals(x2, other.x2) &&
      blEquals(y2, other.y2);

  @override
  bool operator ==(Object other) => other is BLTriangle && equals(other);

  @override
  int get hashCode => Object.hash(x0, y0, x1, y1, x2, y2);

  @override
  String toString() => 'BLTriangle($x0, $y0, $x1, $y1, $x2, $y2)';
}

/// Rounded rectangle specified as [x, y, w, h, rx, ry] using `double` as a
/// storage type (`BLRoundRect`).
final class BLRoundRect {
  double x;
  double y;
  double w;
  double h;
  double rx;
  double ry;

  BLRoundRect(
      [this.x = 0.0,
      this.y = 0.0,
      this.w = 0.0,
      this.h = 0.0,
      this.rx = 0.0,
      this.ry = 0.0]);

  /// `BLRoundRect(x, y, w, h, r)`.
  BLRoundRect.withRadius(this.x, this.y, this.w, this.h, double r)
      : rx = r,
        ry = r;

  /// `BLRoundRect(const BLRect& rect, double rx, double ry)`.
  BLRoundRect.fromRect(BLRect rect, this.rx, this.ry)
      : x = rect.x,
        y = rect.y,
        w = rect.w,
        h = rect.h;

  BLRoundRect copy() => BLRoundRect(x, y, w, h, rx, ry);

  void reset(
      [double xValue = 0.0,
      double yValue = 0.0,
      double wValue = 0.0,
      double hValue = 0.0,
      double rxValue = 0.0,
      double ryValue = 0.0]) {
    x = xValue;
    y = yValue;
    w = wValue;
    h = hValue;
    rx = rxValue;
    ry = ryValue;
  }

  void resetTo(BLRoundRect other) =>
      reset(other.x, other.y, other.w, other.h, other.rx, other.ry);

  /// NOTE: Faithful to upstream, which compares `rx` with `other.ry` (instead
  /// of `ry` with `other.ry`) as the last term.
  bool equals(BLRoundRect other) =>
      blEquals(x, other.x) &&
      blEquals(y, other.y) &&
      blEquals(w, other.w) &&
      blEquals(h, other.h) &&
      blEquals(rx, other.rx) &&
      blEquals(rx, other.ry);

  @override
  bool operator ==(Object other) => other is BLRoundRect && equals(other);

  @override
  int get hashCode => Object.hash(x, y, w, h, rx, ry);

  @override
  String toString() => 'BLRoundRect($x, $y, $w, $h, $rx, $ry)';
}

/// Circle specified as [cx, cy, r] using `double` as a storage type
/// (`BLCircle`).
final class BLCircle {
  double cx;
  double cy;
  double r;

  BLCircle([this.cx = 0.0, this.cy = 0.0, this.r = 0.0]);

  BLCircle copy() => BLCircle(cx, cy, r);

  void reset(
      [double cxValue = 0.0, double cyValue = 0.0, double rValue = 0.0]) {
    cx = cxValue;
    cy = cyValue;
    r = rValue;
  }

  void resetTo(BLCircle other) => reset(other.cx, other.cy, other.r);

  bool equals(BLCircle other) =>
      blEquals(cx, other.cx) && blEquals(cy, other.cy) && blEquals(r, other.r);

  @override
  bool operator ==(Object other) => other is BLCircle && equals(other);

  @override
  int get hashCode => Object.hash(cx, cy, r);

  @override
  String toString() => 'BLCircle($cx, $cy, $r)';
}

/// Ellipse specified as [cx, cy, rx, ry] using `double` as a storage type
/// (`BLEllipse`).
final class BLEllipse {
  double cx;
  double cy;
  double rx;
  double ry;

  BLEllipse([this.cx = 0.0, this.cy = 0.0, this.rx = 0.0, this.ry = 0.0]);

  /// `BLEllipse(cx, cy, r)`.
  BLEllipse.withRadius(this.cx, this.cy, double r)
      : rx = r,
        ry = r;

  BLEllipse copy() => BLEllipse(cx, cy, rx, ry);

  void reset(
      [double cxValue = 0.0,
      double cyValue = 0.0,
      double rxValue = 0.0,
      double ryValue = 0.0]) {
    cx = cxValue;
    cy = cyValue;
    rx = rxValue;
    ry = ryValue;
  }

  void resetTo(BLEllipse other) =>
      reset(other.cx, other.cy, other.rx, other.ry);

  bool equals(BLEllipse other) =>
      blEquals(cx, other.cx) &&
      blEquals(cy, other.cy) &&
      blEquals(rx, other.rx) &&
      blEquals(ry, other.ry);

  @override
  bool operator ==(Object other) => other is BLEllipse && equals(other);

  @override
  int get hashCode => Object.hash(cx, cy, rx, ry);

  @override
  String toString() => 'BLEllipse($cx, $cy, $rx, $ry)';
}

/// Arc specified as [cx, cy, rx, ry, start, sweep] using `double` as a
/// storage type (`BLArc`).
final class BLArc {
  double cx;
  double cy;
  double rx;
  double ry;
  double start;
  double sweep;

  BLArc(
      [this.cx = 0.0,
      this.cy = 0.0,
      this.rx = 0.0,
      this.ry = 0.0,
      this.start = 0.0,
      this.sweep = 0.0]);

  BLArc copy() => BLArc(cx, cy, rx, ry, start, sweep);

  void reset(
      [double cxValue = 0.0,
      double cyValue = 0.0,
      double rxValue = 0.0,
      double ryValue = 0.0,
      double startValue = 0.0,
      double sweepValue = 0.0]) {
    cx = cxValue;
    cy = cyValue;
    rx = rxValue;
    ry = ryValue;
    start = startValue;
    sweep = sweepValue;
  }

  void resetTo(BLArc other) =>
      reset(other.cx, other.cy, other.rx, other.ry, other.start, other.sweep);

  bool equals(BLArc other) =>
      blEquals(cx, other.cx) &&
      blEquals(cy, other.cy) &&
      blEquals(rx, other.rx) &&
      blEquals(ry, other.ry) &&
      blEquals(start, other.start) &&
      blEquals(sweep, other.sweep);

  @override
  bool operator ==(Object other) => other is BLArc && equals(other);

  @override
  int get hashCode => Object.hash(cx, cy, rx, ry, start, sweep);

  @override
  String toString() => 'BLArc($cx, $cy, $rx, $ry, $start, $sweep)';
}
