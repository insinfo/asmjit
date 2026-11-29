// Port of the integer geometry types of blend2d/core/geometry.h: BLPointI,
// BLSizeI, BLBoxI and BLRectI.
//
// These are the only geometry types needed by the image / pixel converter
// modules. The geometry module (core/geometry.dart) must reuse and extend
// this file (or re-export it) instead of redefining these types.

/// `BLPointI` - point specified as `[x, y]` using `int` as a storage type.
final class BLPointI {
  int x;
  int y;

  BLPointI([this.x = 0, this.y = 0]);

  void reset([int xValue = 0, int yValue = 0]) {
    x = xValue;
    y = yValue;
  }

  void resetTo(BLPointI other) => reset(other.x, other.y);

  bool equals(BLPointI other) => x == other.x && y == other.y;

  BLPointI clone() => BLPointI(x, y);

  @override
  bool operator ==(Object other) => other is BLPointI && equals(other);

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'BLPointI($x, $y)';
}

/// `BLSizeI` - size specified as `[w, h]` using `int` as a storage type.
final class BLSizeI {
  int w;
  int h;

  BLSizeI([this.w = 0, this.h = 0]);

  void reset([int wValue = 0, int hValue = 0]) {
    w = wValue;
    h = hValue;
  }

  void resetTo(BLSizeI other) => reset(other.w, other.h);

  bool equals(BLSizeI other) => w == other.w && h == other.h;

  BLSizeI clone() => BLSizeI(w, h);

  @override
  bool operator ==(Object other) => other is BLSizeI && equals(other);

  @override
  int get hashCode => Object.hash(w, h);

  @override
  String toString() => 'BLSizeI($w, $h)';
}

/// `BLBoxI` - box specified as `[x0, y0, x1, y1]` using `int` as a storage
/// type.
final class BLBoxI {
  int x0;
  int y0;
  int x1;
  int y1;

  BLBoxI([this.x0 = 0, this.y0 = 0, this.x1 = 0, this.y1 = 0]);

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

  BLBoxI clone() => BLBoxI(x0, y0, x1, y1);

  @override
  bool operator ==(Object other) => other is BLBoxI && equals(other);

  @override
  int get hashCode => Object.hash(x0, y0, x1, y1);

  @override
  String toString() => 'BLBoxI($x0, $y0, $x1, $y1)';
}

/// `BLRectI` - rectangle specified as `[x, y, w, h]` using `int` as a storage
/// type.
final class BLRectI {
  int x;
  int y;
  int w;
  int h;

  BLRectI([this.x = 0, this.y = 0, this.w = 0, this.h = 0]);

  void reset([int xValue = 0, int yValue = 0, int wValue = 0, int hValue = 0]) {
    x = xValue;
    y = yValue;
    w = wValue;
    h = hValue;
  }

  void resetTo(BLRectI other) => reset(other.x, other.y, other.w, other.h);

  bool equals(BLRectI other) =>
      x == other.x && y == other.y && w == other.w && h == other.h;

  BLRectI clone() => BLRectI(x, y, w, h);

  @override
  bool operator ==(Object other) => other is BLRectI && equals(other);

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'BLRectI($x, $y, $w, $h)';
}
