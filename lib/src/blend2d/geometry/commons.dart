// Port of blend2d/geometry/commons_p.h: validity checks, vector operations
// and box operations used by the geometry code (namespace `bl::Geometry`).
//
// The [BLPoint] versions allocate their results; hot code (bezier, path,
// stroker) uses the same formulas on scalars instead - see the `*Xy`
// variants, which take the coordinates directly.
import '../core/geometry.dart';
import '../support/math.dart';

export 'sizetable.dart' show geometryTypeSizeTable, isSimpleGeometryType;

/// `is_zero(const BLPoint&)`.
bool isZero(BLPoint p) => p.x == 0 && p.y == 0;

// Validity Checks
// ===============

/// `is_valid(const BLSizeI&)`.
bool isValidSizeI(BLSizeI size) => size.w > 0 && size.h > 0;

/// `is_valid(const BLSize&)`.
bool isValidSize(BLSize size) => size.w > 0 && size.h > 0;

/// `is_valid(const BLBoxI&)`.
bool isValidBoxI(BLBoxI box) => box.x0 < box.x1 && box.y0 < box.y1;

/// `is_valid(const BLBox&)`.
bool isValidBox(BLBox box) => box.x0 < box.x1 && box.y0 < box.y1;

/// `is_valid(const BLRectI&)` - `x + w` and `y + h` must not overflow
/// (32-bit `int` like upstream).
bool isValidRectI(BLRectI rect) =>
    isValidRectIXywh(rect.x, rect.y, rect.w, rect.h);

/// [isValidRectI] on the coordinates.
bool isValidRectIXywh(int x, int y, int w, int h) {
  final x1 = x + w;
  final y1 = y + h;
  final of = x1 != x1.toSigned(32) || y1 != y1.toSigned(32);
  return x < x1 && y < y1 && !of;
}

/// `is_valid(const BLRect&)`.
bool isValidRect(BLRect rect) {
  final x1 = rect.x + rect.w;
  final y1 = rect.y + rect.h;
  return rect.x < x1 && rect.y < y1;
}

// Vector Operations
// =================

/// `dot(a, b)`: `a.x * b.x + a.y * b.y`.
double dot(BLPoint a, BLPoint b) => a.x * b.x + a.y * b.y;

/// `cross(a, b)`: `a.x * b.y - a.y * b.x`.
double cross(BLPoint a, BLPoint b) => a.x * b.y - a.y * b.x;

/// [dot] on coordinates.
@pragma('vm:prefer-inline')
double dotXy(double ax, double ay, double bx, double by) => ax * bx + ay * by;

/// [cross] on coordinates.
@pragma('vm:prefer-inline')
double crossXy(double ax, double ay, double bx, double by) => ax * by - ay * bx;

/// `magnitude_squared(v)`.
double magnitudeSquared(BLPoint v) => v.x * v.x + v.y * v.y;

/// [magnitudeSquared] on coordinates.
@pragma('vm:prefer-inline')
double magnitudeSquaredXy(double x, double y) => x * x + y * y;

/// `magnitude(v)`.
double magnitude(BLPoint v) => blSqrt(magnitudeSquared(v));

/// [magnitude] on coordinates.
@pragma('vm:prefer-inline')
double magnitudeXy(double x, double y) => blSqrt(x * x + y * y);

/// `length_squared(a, b)`: `magnitude_squared(b - a)`.
double lengthSquared(BLPoint a, BLPoint b) =>
    magnitudeSquaredXy(b.x - a.x, b.y - a.y);

/// `length(a, b)`.
double length(BLPoint a, BLPoint b) => blSqrt(lengthSquared(a, b));

/// `normal(v)`: `(-v.y, v.x)`.
BLPoint normal(BLPoint v) => BLPoint(-v.y, v.x);

/// `unit_vector(v)`: `v / magnitude(v)`.
BLPoint unitVector(BLPoint v) {
  final m = magnitude(v);
  return BLPoint(v.x / m, v.y / m);
}

/// `line_vector_intersection(p0, v0, p1, v1)`:
/// `p0 + cross(p1 - p0, v1) / cross(v0, v1) * v0`.
BLPoint lineVectorIntersection(BLPoint p0, BLPoint v0, BLPoint p1, BLPoint v1) {
  final f = crossXy(p1.x - p0.x, p1.y - p0.y, v1.x, v1.y) /
      crossXy(v0.x, v0.y, v1.x, v1.y);
  return BLPoint(p0.x + f * v0.x, p0.y + f * v0.y);
}

// Box/Rect Operations
// ===================

/// `bound(BLBox& box, const BLPoint& p)`.
void boundPoint(BLBox box, BLPoint p) {
  box.reset(blMin(box.x0, p.x), blMin(box.y0, p.y), blMax(box.x1, p.x),
      blMax(box.y1, p.y));
}

/// `bound(BLBox& box, const BLBox& other)`.
void boundBox(BLBox box, BLBox other) {
  box.reset(blMin(box.x0, other.x0), blMin(box.y0, other.y0),
      blMax(box.x1, other.x1), blMax(box.y1, other.y1));
}

/// `bound(BLBoxI& box, const BLBoxI& other)`.
void boundBoxI(BLBoxI box, BLBoxI other) {
  box.reset(blMinInt(box.x0, other.x0), blMinInt(box.y0, other.y0),
      blMaxInt(box.x1, other.x1), blMaxInt(box.y1, other.y1));
}

/// `intersect(BLBoxI& dst, const BLBoxI& a, const BLBoxI& b)`.
bool intersectBoxI(BLBoxI dst, BLBoxI a, BLBoxI b) {
  dst.reset(blMaxInt(a.x0, b.x0), blMaxInt(a.y0, b.y0), blMinInt(a.x1, b.x1),
      blMinInt(a.y1, b.y1));
  return dst.x0 < dst.x1 && dst.y0 < dst.y1;
}

/// `intersect(BLBox& dst, const BLBox& a, const BLBox& b)`.
bool intersectBox(BLBox dst, BLBox a, BLBox b) {
  dst.reset(blMax(a.x0, b.x0), blMax(a.y0, b.y0), blMin(a.x1, b.x1),
      blMin(a.y1, b.y1));
  return dst.x0 < dst.x1 && dst.y0 < dst.y1;
}

/// `subsumes(const BLBoxI& a, const BLBoxI& b)`.
bool subsumesBoxI(BLBoxI a, BLBoxI b) =>
    a.x0 <= b.x0 && a.y0 <= b.y0 && a.x1 >= b.x1 && a.y1 >= b.y1;

/// `subsumes(const BLBox& a, const BLBox& b)`.
bool subsumesBox(BLBox a, BLBox b) =>
    a.x0 <= b.x0 && a.y0 <= b.y0 && a.x1 >= b.x1 && a.y1 >= b.y1;

/// `overlaps(const BLBoxI& a, const BLBoxI& b)`.
bool overlapsBoxI(BLBoxI a, BLBoxI b) =>
    a.x1 > b.x0 && a.y1 > b.y0 && a.x0 < b.x1 && a.y0 < b.y1;

/// `overlaps(const BLBox& a, const BLBox& b)`.
bool overlapsBox(BLBox a, BLBox b) =>
    a.x1 > b.x0 && a.y1 > b.y0 && a.x0 < b.x1 && a.y0 < b.y1;
