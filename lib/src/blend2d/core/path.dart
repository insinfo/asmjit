// Port of blend2d/core/path.h, path.cpp and path_p.h: `BLPath` (a 2D vector
// path: commands + vertices), its enums, `BLApproximationOptions`,
// `BLStrokeOptions`, and the internal `PathIterator`, `PathAppender` and
// `PathInfoUpdater`. The stroker (pathstroke.cpp) is in pathstroke.dart.
//
// Storage: an impl holds a `Uint8List` of commands and a `Float64List` of
// interleaved vertex coordinates (`[x0, y0, x1, y1, ...]`), both sized to the
// impl capacity, which grows exactly like upstream's (same impl size
// computation as a 64-bit build, so `capacity()` matches upstream).
//
// Impls are shared copy-on-write like upstream's reference counted impls: a
// weak copy ([BLPath.from], [BLPath.assign]) shares the impl and the next
// modification of either path copies it. Dart has no destructors, so a
// dropped weak copy keeps the count raised (the next modification then
// copies once, which is always safe); [BLPath.reset] releases explicitly.
import 'dart:typed_data';

import '../geometry/bezier.dart';
import '../geometry/math.dart';
import 'geometry.dart';
import 'matrix.dart';
import 'pathstroke.dart';
import 'result.dart';

// api.h types used by BLPath
// ==========================
//
// NOTE: `BLModifyOp` and `BLRange` are declared in blend2d/core/api.h; they
// live here until api.h is ported.

/// Modification operation applied to Blend2D containers (`BLModifyOp`).
abstract final class BLModifyOp {
  /// Assign operation, which reserves space only to fit the requested input.
  static const int kAssignFit = 0;

  /// Assign operation, which takes into consideration successive appends.
  static const int kAssignGrow = 1;

  /// Append operation, which reserves space only to fit the current and
  /// appended content.
  static const int kAppendFit = 2;

  /// Append operation, which takes into consideration successive appends.
  static const int kAppendGrow = 3;

  /// Maximum value of `BLModifyOp`.
  static const int kMaxValue = 3;

  /// `bl_modify_op_is_append()`.
  static bool isAppend(int op) => op >= kAppendFit;

  /// `bl_modify_op_does_grow()`.
  static bool doesGrow(int op) => (op & 1) != 0;
}

/// Stands for `SIZE_MAX` (`BLRange::everything()`, "no index"): the largest
/// integer that is exact on every Dart platform.
const int kBLSizeMax = 9007199254740991;

/// Provides start and end indexes. It has the same semantics as Slices in
/// other programming languages (`BLRange`).
final class BLRange {
  int start;
  int end;

  BLRange([this.start = 0, this.end = 0]);

  /// `BLRange::everything()`.
  factory BLRange.everything() => BLRange(0, kBLSizeMax);

  void reset([int startValue = 0, int endValue = 0]) {
    start = startValue;
    end = endValue;
  }

  bool equals(BLRange other) => start == other.start && end == other.end;

  @override
  bool operator ==(Object other) => other is BLRange && equals(other);

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'BLRange($start, $end)';
}

// Path Enums
// ==========

/// Path command (`BLPathCmd`).
abstract final class BLPathCmd {
  /// Move-to command (starts a new figure).
  static const int kMove = 0;

  /// On-path command (interpreted as line-to or the end of a curve).
  static const int kOn = 1;

  /// Quad-to control point.
  static const int kQuad = 2;

  /// Conic-to control point.
  static const int kConic = 3;

  /// Cubic-to control point (always used as a pair of commands).
  static const int kCubic = 4;

  /// Close path.
  static const int kClose = 5;

  /// Conic weight.
  ///
  /// NOTE: This is not a point. This is a pair of values from which only the
  /// first (x) is used to represent weight as used by conic curve. The other
  /// value (y) is always set to NaN by Blend2D, but can be arbitrary as it
  /// has no meaning.
  static const int kWeight = 6;

  /// Maximum value of `BLPathCmd`.
  static const int kMaxValue = 6;

  /// Used by [BLPath.setVertexAt] to preserve the current command value
  /// (BL_PATH_CMD_PRESERVE).
  static const int kPreserve = 0xFFFFFFFF;
}

/// Path flags (`BLPathFlags`).
abstract final class BLPathFlags {
  /// No flags.
  static const int kNoFlags = 0;

  /// Path is empty (no commands or close commands only).
  static const int kEmpty = 0x00000001;

  /// Path contains multiple figures.
  static const int kMultiple = 0x00000002;

  /// Path contains one or more quad curves.
  static const int kQuads = 0x00000004;

  /// Path contains one or more conic curves.
  static const int kConics = 0x00000008;

  /// Path contains one or more cubic curves.
  static const int kCubics = 0x00000010;

  /// Path is invalid.
  static const int kInvalid = 0x40000000;

  /// Flags are dirty (not reflecting the current status).
  static const int kDirty = 0x80000000;
}

/// Path reversal mode (`BLPathReverseMode`).
abstract final class BLPathReverseMode {
  /// Reverse each figure and their order as well (default).
  static const int kComplete = 0;

  /// Reverse each figure separately (keeps their order).
  static const int kSeparate = 1;

  /// Maximum value of `BLPathReverseMode`.
  static const int kMaxValue = 1;
}

/// Stroke join type (`BLStrokeJoin`).
abstract final class BLStrokeJoin {
  /// Miter-join possibly clipped at `miter_limit` [default].
  static const int kMiterClip = 0;

  /// Miter-join or bevel-join depending on miter_limit condition.
  static const int kMiterBevel = 1;

  /// Miter-join or round-join depending on miter_limit condition.
  static const int kMiterRound = 2;

  /// Bevel-join.
  static const int kBevel = 3;

  /// Round-join.
  static const int kRound = 4;

  /// Maximum value of `BLStrokeJoin`.
  static const int kMaxValue = 4;
}

/// Position of a stroke-cap (`BLStrokeCapPosition`).
abstract final class BLStrokeCapPosition {
  /// Start of the path.
  static const int kStart = 0;

  /// End of the path.
  static const int kEnd = 1;

  /// Maximum value of `BLStrokeCapPosition`.
  static const int kMaxValue = 1;
}

/// A presentation attribute defining the shape to be used at the end of
/// open sub-paths (`BLStrokeCap`).
abstract final class BLStrokeCap {
  /// Butt cap [default].
  static const int kButt = 0;

  /// Square cap.
  static const int kSquare = 1;

  /// Round cap.
  static const int kRound = 2;

  /// Round cap reversed.
  static const int kRoundRev = 3;

  /// Triangle cap.
  static const int kTriangle = 4;

  /// Triangle cap reversed.
  static const int kTriangleRev = 5;

  /// Maximum value of `BLStrokeCap`.
  static const int kMaxValue = 5;
}

/// Stroke transform order (`BLStrokeTransformOrder`).
abstract final class BLStrokeTransformOrder {
  /// Transform after stroke => `Transform(Stroke(Input))` [default].
  static const int kAfter = 0;

  /// Transform before stroke => `Stroke(Transform(Input))`.
  static const int kBefore = 1;

  /// Maximum value of `BLStrokeTransformOrder`.
  static const int kMaxValue = 1;
}

/// Mode that specifies how curves are approximated to line segments
/// (`BLFlattenMode`).
abstract final class BLFlattenMode {
  /// Use default mode (decided by Blend2D).
  static const int kDefault = 0;

  /// Recursive subdivision flattening.
  static const int kRecursive = 1;

  /// Maximum value of `BLFlattenMode`.
  static const int kMaxValue = 1;
}

/// Mode that specifies how to construct offset curves (`BLOffsetMode`).
abstract final class BLOffsetMode {
  /// Use default mode (decided by Blend2D).
  static const int kDefault = 0;

  /// Iterative offset construction.
  static const int kIterative = 1;

  /// Maximum value of `BLOffsetMode`.
  static const int kMaxValue = 1;
}

/// Options used to describe how geometry is approximated
/// (`BLApproximationOptions`).
final class BLApproximationOptions {
  /// Specifies how curves are flattened, see [BLFlattenMode].
  int flattenMode;

  /// Specifies how curves are offsetted (used by stroking), see
  /// [BLOffsetMode].
  int offsetMode;

  /// Tolerance used to flatten curves.
  double flattenTolerance;

  /// Tolerance used to approximate cubic curves with quadratic curves.
  double simplifyTolerance;

  /// Curve offsetting parameter, exact meaning depends on [offsetMode].
  double offsetParameter;

  BLApproximationOptions(
      {this.flattenMode = BLFlattenMode.kDefault,
      this.offsetMode = BLOffsetMode.kDefault,
      this.flattenTolerance = 0.20,
      this.simplifyTolerance = 0.05,
      this.offsetParameter = 0.414213562});

  BLApproximationOptions copy() => BLApproximationOptions(
      flattenMode: flattenMode,
      offsetMode: offsetMode,
      flattenTolerance: flattenTolerance,
      simplifyTolerance: simplifyTolerance,
      offsetParameter: offsetParameter);
}

/// `PathInternal::make_default_approximation_options()`.
BLApproximationOptions makeDefaultApproximationOptions() =>
    BLApproximationOptions(
        flattenMode: BLFlattenMode.kDefault, // Default flattening mode.
        offsetMode: BLOffsetMode.kDefault, // Default offset mode.
        flattenTolerance: 0.20, // Default curve flattening tolerance.
        simplifyTolerance: 0.05, // Default curve simplification tolerance.
        offsetParameter: 0.414213562); // Default offset parameter.

/// `bl_default_approximation_options` (don't modify).
final BLApproximationOptions blDefaultApproximationOptions =
    makeDefaultApproximationOptions();

/// Stroke options (`BLStrokeOptions` / `BLStrokeOptionsCore`).
final class BLStrokeOptions {
  int startCap = BLStrokeCap.kButt;
  int endCap = BLStrokeCap.kButt;
  int join = BLStrokeJoin.kMiterClip;
  int transformOrder = BLStrokeTransformOrder.kAfter;

  double width = 1.0;
  double miterLimit = 4.0;
  double dashOffset = 0.0;

  /// Dash array (not used by the stroker - upstream doesn't dash yet).
  List<double> dashArray = const <double>[];

  /// `bl_stroke_options_init()`.
  BLStrokeOptions();

  /// `bl_stroke_options_init_weak()` (the dash array is shared).
  BLStrokeOptions.from(BLStrokeOptions other) {
    assign(other);
  }

  /// `caps[position]`.
  int cap(int position) => position == 0 ? startCap : endCap;

  /// Sets `caps[position]`.
  void setCap(int position, int value) {
    if (position == 0) {
      startCap = value;
    } else {
      endCap = value;
    }
  }

  /// `set_caps(stroke_cap)`.
  void setCaps(int strokeCap) {
    startCap = strokeCap;
    endCap = strokeCap;
  }

  /// `bl_stroke_options_reset()`.
  BLResult reset() {
    startCap = 0;
    endCap = 0;
    join = 0;
    transformOrder = 0;
    width = 1.0;
    miterLimit = 4.0;
    dashOffset = 0;
    dashArray = const <double>[];
    return BLResultCode.kSuccess;
  }

  /// `bl_stroke_options_assign_weak()`.
  BLResult assign(BLStrokeOptions other) {
    startCap = other.startCap;
    endCap = other.endCap;
    join = other.join;
    transformOrder = other.transformOrder;
    width = other.width;
    miterLimit = other.miterLimit;
    dashOffset = other.dashOffset;
    dashArray = other.dashArray;
    return BLResultCode.kSuccess;
  }

  /// `bl_stroke_options_equals()`.
  bool equals(BLStrokeOptions other) {
    if (startCap == other.startCap &&
        endCap == other.endCap &&
        join == other.join &&
        transformOrder == other.transformOrder &&
        width == other.width &&
        miterLimit == other.miterLimit &&
        dashOffset == other.dashOffset) {
      final a = dashArray;
      final b = other.dashArray;
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }
    return false;
  }

  @override
  bool operator ==(Object other) => other is BLStrokeOptions && equals(other);

  @override
  int get hashCode => Object.hash(startCap, endCap, join, width, miterLimit);
}

/// A view of path data (`BLPathView`): `size` commands at
/// `commandData[offset...]` and vertices at `vertexData[offset * 2...]`.
final class BLPathView {
  final Uint8List commandData;
  final Float64List vertexData;
  final int offset;
  final int size;

  const BLPathView(this.commandData, this.vertexData, this.offset, this.size);
}

/// Sink called by [blPathStrokeToSink] for each stroked figure
/// (`BLPathStrokeSinkFunc`).
typedef BLPathStrokeSinkFunc = BLResult Function(BLPath a, BLPath b, BLPath c,
    int inputStart, int inputEnd, Object? userData);

// BLPath - Impl
// =============

final Uint8List _emptyCommands = Uint8List(0);
final Float64List _emptyVertices = Float64List(0);

/// `BLPathPrivateImpl` (the `BLPathImpl` data plus the cached control and
/// bounding boxes).
///
/// Internal: used by the path code and the stroker.
final class BLPathImpl {
  /// Command data (`capacity` bytes).
  Uint8List commandData;

  /// Vertex data (`capacity * 2` doubles).
  Float64List vertexData;

  /// Vertex count.
  int size;

  /// Path capacity (in vertices).
  int capacity;

  /// Path info flags (cached), see [BLPathFlags].
  int flags;

  /// Cached control box.
  final BLBox controlBox = BLBox();

  /// Cached bounding box.
  final BLBox boundingBox = BLBox();

  /// Reference count (`1` means mutable); `0` marks the eternal (default)
  /// impl, which is never mutable and never counted.
  int refCount;

  BLPathImpl._(this.commandData, this.vertexData, this.size, this.capacity,
      this.flags, this.refCount);

  /// The view of the whole path content.
  BLPathView get view => BLPathView(commandData, vertexData, 0, size);
}

/// `default_path` (the eternal impl of an empty path).
final BLPathImpl _defaultPathImpl =
    BLPathImpl._(_emptyCommands, _emptyVertices, 0, 0, BLPathFlags.kEmpty, 0);

/// `sizeof(BLPathPrivateImpl)` of a 64-bit build (verified by the dump
/// program): `BLPathImpl` (3 pointers/sizes + capacity + flags, padded) and
/// two `BLBox`es. Used to derive capacities exactly like upstream.
const int kBLPathPrivateImplSize = 104;

/// `sizeof(BLPoint) + 1`.
const int _kVertexAndCommandSize = 17;

/// `BL_OBJECT_IMPL_ALIGNMENT`.
const int _kObjectImplAlignment = 16;

/// `BL_ALLOC_GROW_LIMIT`.
const int _kAllocGrowLimit = 1 << 23;

/// `PathInternal::capacity_from_impl_size()`.
int capacityFromImplSize(int implSize) =>
    (implSize - kBLPathPrivateImplSize) ~/ _kVertexAndCommandSize;

/// `PathInternal::impl_size_from_capacity()`.
int implSizeFromCapacity(int capacity) =>
    kBLPathPrivateImplSize + capacity * _kVertexAndCommandSize;

/// `bl_object_expand_impl_size()` (blend2d/core/object_p.h).
int _objectExpandImplSize(int implSize) {
  var n = implSize;

  if (n >= _kAllocGrowLimit) {
    n = n + (n >> 2) + (n >> 3); // Makes the capacity 37.5% greater.
  } else {
    // bl_object_grow_impl_size_to_power_of_2(): doubles the capacity.
    n = 1 << (n + 1).bitLength;
  }

  return blMaxInt(n, implSize);
}

/// `PathInternal::expand_impl_size()`.
int _expandImplSize(int implSize) {
  const int kMinimumImplSize = 1024;
  const int kMinimumImplMask = kMinimumImplSize - 16;

  return _objectExpandImplSize(implSize | kMinimumImplMask);
}

/// `PathInternal::expand_impl_size_with_modify_op()`.
int _expandImplSizeWithModifyOp(int implSize, int modifyOp) {
  if (BLModifyOp.doesGrow(modifyOp)) {
    return _expandImplSize(implSize);
  } else {
    return implSize;
  }
}

/// `PathInternal::alloc_impl()`.
BLPathImpl _allocImpl(int size, int implSize) {
  final capacity = capacityFromImplSize(implSize);
  return BLPathImpl._(Uint8List(capacity), Float64List(capacity * 2), size,
      capacity, BLPathFlags.kDirty, 1);
}

@pragma('vm:prefer-inline')
bool _isImplMutable(BLPathImpl impl) => impl.refCount == 1;

@pragma('vm:prefer-inline')
void _retainImpl(BLPathImpl impl) {
  if (impl.refCount != 0) impl.refCount++;
}

@pragma('vm:prefer-inline')
void _releaseImpl(BLPathImpl impl) {
  if (impl.refCount != 0) impl.refCount--;
}

/// `PathInternal::copy_content()`.
@pragma('vm:prefer-inline')
void _copyContent(Uint8List cmdDst, Float64List vtxDst, int dstIndex,
    Uint8List cmdSrc, Float64List vtxSrc, int srcIndex, int n) {
  for (var i = 0; i < n; i++) {
    cmdDst[dstIndex + i] = cmdSrc[srcIndex + i];
    vtxDst[(dstIndex + i) * 2] = vtxSrc[(srcIndex + i) * 2];
    vtxDst[(dstIndex + i) * 2 + 1] = vtxSrc[(srcIndex + i) * 2 + 1];
  }
}

// BLPath
// ======

/// 2D vector path (`BLPath`).
final class BLPath {
  BLPathImpl _impl;

  /// Creates an empty path (`bl_path_init()`).
  BLPath() : _impl = _defaultPathImpl;

  /// Creates a weak copy of [other] (`bl_path_init_weak()`).
  BLPath.from(BLPath other) : _impl = other._impl {
    _retainImpl(_impl);
  }

  /// Internal: the impl (path data and cached info).
  BLPathImpl get impl => _impl;

  /// `replace_instance()`.
  void _replaceImpl(BLPathImpl impl) {
    final old = _impl;
    _impl = impl;
    _releaseImpl(old);
  }

  // Common Functionality
  // ====================

  /// Clears the content of the path and releases its data (`reset()`).
  BLResult reset() => blPathReset(this);

  /// Swaps the underlying data with the [other] path.
  void swap(BLPath other) {
    final t = _impl;
    _impl = other._impl;
    other._impl = t;
  }

  // Accessors
  // =========

  /// Tests whether the path is empty, which means its size equals to zero.
  bool get isEmpty => _impl.size == 0;

  /// Returns path size (count of vertices used).
  int get size => _impl.size;

  /// Returns path capacity (count of allocated vertices).
  int get capacity => _impl.capacity;

  /// Returns the command data (`capacity` bytes, [size] used).
  Uint8List get commandData => _impl.commandData;

  /// Returns the vertex data (`[x0, y0, x1, y1, ...]`, [size] used).
  Float64List get vertexData => _impl.vertexData;

  /// Returns the command at [index].
  int commandAt(int index) => _impl.commandData[index];

  /// Returns the vertex at [index] as a new [BLPoint].
  BLPoint vertexAt(int index) =>
      BLPoint(_impl.vertexData[index * 2], _impl.vertexData[index * 2 + 1]);

  /// Returns a read-only view of the path data.
  BLPathView get view => _impl.view;

  // Path Construction
  // =================

  BLResult clear() => blPathClear(this);
  BLResult shrink() => blPathShrink(this);
  BLResult reserve(int n) => blPathReserve(this, n);

  /// `modify_op(op, n, &cmd, &vtx)`: on success `indexOut[0]` receives the
  /// index of the first vertex to write.
  BLResult modifyOp(int op, int n, List<int> indexOut) =>
      blPathModifyOp(this, op, n, indexOut);

  /// Weak assignment (shares the impl).
  BLResult assign(BLPath other) => blPathAssignWeak(this, other);

  /// Move assignment ([other] becomes empty).
  BLResult assignMove(BLPath other) => blPathAssignMove(this, other);

  BLResult assignDeep(BLPath other) => blPathAssignDeep(this, other);

  BLResult setVertexAt(int index, int cmd, double x, double y) =>
      blPathSetVertexAt(this, index, cmd, x, y);

  BLResult moveTo(double x0, double y0) => blPathMoveTo(this, x0, y0);
  BLResult lineTo(double x1, double y1) => blPathLineTo(this, x1, y1);

  /// `poly_to(poly, count)` - [poly] holds `[x0, y0, x1, y1, ...]`.
  BLResult polyTo(Float64List poly, int count) =>
      blPathPolyTo(this, poly, count);

  BLResult quadTo(double x1, double y1, double x2, double y2) =>
      blPathQuadTo(this, x1, y1, x2, y2);

  BLResult conicTo(double x1, double y1, double x2, double y2, double w) =>
      blPathConicTo(this, x1, y1, x2, y2, w);

  BLResult cubicTo(
          double x1, double y1, double x2, double y2, double x3, double y3) =>
      blPathCubicTo(this, x1, y1, x2, y2, x3, y3);

  BLResult smoothQuadTo(double x2, double y2) =>
      blPathSmoothQuadTo(this, x2, y2);

  BLResult smoothCubicTo(double x2, double y2, double x3, double y3) =>
      blPathSmoothCubicTo(this, x2, y2, x3, y3);

  BLResult arcTo(double cx, double cy, double rx, double ry, double start,
          double sweep,
          [bool forceMoveTo = false]) =>
      blPathArcTo(this, cx, cy, rx, ry, start, sweep, forceMoveTo);

  BLResult arcQuadrantTo(double x1, double y1, double x2, double y2) =>
      blPathArcQuadrantTo(this, x1, y1, x2, y2);

  BLResult ellipticArcTo(double rx, double ry, double xAxisRotation,
          bool largeArcFlag, bool sweepFlag, double x1, double y1) =>
      blPathEllipticArcTo(
          this, rx, ry, xAxisRotation, largeArcFlag, sweepFlag, x1, y1);

  BLResult close() => blPathClose(this);

  BLResult addBox(double x0, double y0, double x1, double y1,
          [int dir = BLGeometryDirection.kCW]) =>
      blPathAddBoxD(this, BLBox(x0, y0, x1, y1), dir);

  BLResult addBoxI(BLBoxI box, [int dir = BLGeometryDirection.kCW]) =>
      blPathAddBoxI(this, box, dir);

  BLResult addBoxD(BLBox box, [int dir = BLGeometryDirection.kCW]) =>
      blPathAddBoxD(this, box, dir);

  BLResult addRect(double x, double y, double w, double h,
          [int dir = BLGeometryDirection.kCW]) =>
      blPathAddRectD(this, BLRect(x, y, w, h), dir);

  BLResult addRectI(BLRectI rect, [int dir = BLGeometryDirection.kCW]) =>
      blPathAddRectI(this, rect, dir);

  BLResult addRectD(BLRect rect, [int dir = BLGeometryDirection.kCW]) =>
      blPathAddRectD(this, rect, dir);

  /// `add_geometry(geometry_type, geometry_data, m, dir)`, see
  /// [blPathAddGeometry] for the expected [geometryData] types.
  BLResult addGeometry(int geometryType, Object? geometryData,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      blPathAddGeometry(this, geometryType, geometryData, m, dir);

  BLResult addCircle(BLCircle circle,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kCircle, circle, m, dir);

  BLResult addEllipse(BLEllipse ellipse,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kEllipse, ellipse, m, dir);

  BLResult addRoundRect(BLRoundRect rr,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kRoundRect, rr, m, dir);

  BLResult addArc(BLArc arc,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kArc, arc, m, dir);

  BLResult addChord(BLArc chord,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kChord, chord, m, dir);

  BLResult addPie(BLArc pie,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kPie, pie, m, dir);

  BLResult addLine(BLLine line,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kLine, line, m, dir);

  BLResult addTriangle(BLTriangle triangle,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kTriangle, triangle, m, dir);

  BLResult addPolylineI(List<BLPointI> poly,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kPolylineI, poly, m, dir);

  BLResult addPolyline(List<BLPoint> poly,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kPolylineD, poly, m, dir);

  BLResult addPolygonI(List<BLPointI> poly,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kPolygonI, poly, m, dir);

  BLResult addPolygon(List<BLPoint> poly,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kPolygonD, poly, m, dir);

  BLResult addBoxArrayI(List<BLBoxI> array,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kArrayViewBoxI, array, m, dir);

  BLResult addBoxArray(List<BLBox> array,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kArrayViewBoxD, array, m, dir);

  BLResult addRectArrayI(List<BLRectI> array,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kArrayViewRectI, array, m, dir);

  BLResult addRectArray(List<BLRect> array,
          [BLMatrix2D? m, int dir = BLGeometryDirection.kCW]) =>
      addGeometry(BLGeometryType.kArrayViewRectD, array, m, dir);

  BLResult addPath(BLPath path, [BLRange? range]) =>
      blPathAddPath(this, path, range);

  BLResult addTranslatedPath(BLPath path, BLPoint p, [BLRange? range]) =>
      blPathAddTranslatedPath(this, path, range, p);

  BLResult addTransformedPath(BLPath path, BLMatrix2D transform,
          [BLRange? range]) =>
      blPathAddTransformedPath(this, path, range, transform);

  BLResult addReversedPath(BLPath path, int reverseMode, [BLRange? range]) =>
      blPathAddReversedPath(this, path, range, reverseMode);

  BLResult addStrokedPath(BLPath path, BLStrokeOptions strokeOptions,
          [BLApproximationOptions? approximationOptions, BLRange? range]) =>
      blPathAddStrokedPath(
          this, path, range, strokeOptions, approximationOptions);

  BLResult removeRange(BLRange range) => blPathRemoveRange(this, range);

  // Transformations
  // ===============

  BLResult translate(BLPoint p, [BLRange? range]) =>
      blPathTranslate(this, range, p);

  BLResult transform(BLMatrix2D m, [BLRange? range]) =>
      blPathTransform(this, range, m);

  BLResult fitTo(BLRect rect, int fitFlags, [BLRange? range]) =>
      blPathFitTo(this, range, rect, fitFlags);

  // Equality & Comparison
  // =====================

  bool equals(BLPath other) => blPathEquals(this, other);

  @override
  bool operator ==(Object other) => other is BLPath && equals(other);

  @override
  int get hashCode => _impl.size;

  // Path Information
  // ================

  /// `get_info_flags(&flags)`: `flagsOut[0]` receives the flags.
  BLResult getInfoFlags(List<int> flagsOut) =>
      blPathGetInfoFlags(this, flagsOut);

  BLResult getControlBox(BLBox boxOut) => blPathGetControlBox(this, boxOut);

  BLResult getBoundingBox(BLBox boxOut) => blPathGetBoundingBox(this, boxOut);

  BLResult getFigureRange(int index, BLRange rangeOut) =>
      blPathGetFigureRange(this, index, rangeOut);

  BLResult getLastVertex(BLPoint vtxOut) => blPathGetLastVertex(this, vtxOut);

  /// `get_closest_vertex(p, max_distance, &index, &distance)`.
  BLResult getClosestVertex(BLPoint p, double maxDistance, List<int> indexOut,
          [List<double>? distanceOut]) =>
      blPathGetClosestVertex(
          this, p, maxDistance, indexOut, distanceOut ?? Float64List(1));

  /// Hit tests the given point [p] by respecting the given [fillRule], see
  /// [BLHitTest].
  int hitTest(BLPoint p, int fillRule) => blPathHitTest(this, p, fillRule);

  @override
  String toString() => 'BLPath(size: $size)';
}

// bl::Path - Internals
// ====================

/// `PathInternal::realloc_path()`: plain realloc - allocates a new path,
/// copies its data into it, and replaces the impl in `self`. Flags and
/// cached information are cleared.
BLResult _reallocPath(BLPath self, int implSize) {
  final oldImpl = self._impl;
  final pathSize = oldImpl.size;

  final newImpl = _allocImpl(pathSize, implSize);
  _copyContent(newImpl.commandData, newImpl.vertexData, 0, oldImpl.commandData,
      oldImpl.vertexData, 0, pathSize);
  self._replaceImpl(newImpl);
  return BLResultCode.kSuccess;
}

/// `PathInternal::realloc_path_to_add()`: returns the index where the new
/// content starts.
int _reallocPathToAdd(BLPath self, int newSize) {
  final implSize = _expandImplSize(implSizeFromCapacity(newSize));

  final newImpl = _allocImpl(newSize, implSize);
  final oldImpl = self._impl;

  final oldSize = oldImpl.size;
  _copyContent(newImpl.commandData, newImpl.vertexData, 0, oldImpl.commandData,
      oldImpl.vertexData, 0, oldSize);

  self._replaceImpl(newImpl);
  return oldSize;
}

/// `PathInternal::prepare_add()`: makes room for [n] vertices at the end of
/// the path and returns the index of the first one.
int _prepareAdd(BLPath self, int n) {
  final selfImpl = self._impl;

  final size = selfImpl.size;
  final sizeAfter = size + n;

  if (!_isImplMutable(selfImpl) || sizeAfter > selfImpl.capacity) {
    return _reallocPathToAdd(self, sizeAfter);
  }

  // Likely case, appending to a path that is not shared and has the required
  // capacity. We have to clear FLAGS in addition to set the new size as
  // flags can contain bits regarding BLPathInfo that will no longer hold.
  selfImpl.flags = BLPathFlags.kDirty;
  selfImpl.size = sizeAfter;

  return size;
}

/// `PathInternal::make_mutable()`.
BLResult _makeMutable(BLPath self) {
  var selfImpl = self._impl;

  if (!_isImplMutable(selfImpl)) {
    _reallocPath(self, implSizeFromCapacity(selfImpl.size));
    selfImpl = self._impl;
  }

  selfImpl.flags = BLPathFlags.kDirty;
  return BLResultCode.kSuccess;
}

/// `PathInternal::check_range()`: returns `null` when the range is empty,
/// otherwise `start` (and [_rangeN] receives the count).
int? _checkRange(BLPathImpl pathImpl, BLRange? range) {
  var start = 0;
  var end = pathImpl.size;

  if (range != null) {
    start = range.start;
    end = blMinInt(end, range.end);
  }

  _rangeN = end - start;
  return start < end ? start : null;
}

int _rangeN = 0;

// bl::Path - API - Init & Destroy & Reset
// =======================================

/// `bl_path_reset()`.
BLResult blPathReset(BLPath self) {
  self._replaceImpl(_defaultPathImpl);
  return BLResultCode.kSuccess;
}

/// `bl_path_clear()`.
BLResult blPathClear(BLPath self) {
  final selfImpl = self._impl;
  if (!_isImplMutable(selfImpl)) {
    self._replaceImpl(_defaultPathImpl);
    return BLResultCode.kSuccess;
  }

  selfImpl.size = 0;
  selfImpl.flags = 0;
  return BLResultCode.kSuccess;
}

/// `bl_path_shrink()`.
BLResult blPathShrink(BLPath self) {
  final selfImpl = self._impl;
  final size = selfImpl.size;
  final capacity = selfImpl.capacity;

  if (size == 0) {
    self._replaceImpl(_defaultPathImpl);
    return BLResultCode.kSuccess;
  }

  final fittingImplSize = implSizeFromCapacity(size);
  final currentImplSize = implSizeFromCapacity(capacity);

  if (currentImplSize - fittingImplSize >= _kObjectImplAlignment) {
    _reallocPath(self, fittingImplSize);
  }

  // Update path info as this this path may be kept alive for some time.
  return blPathGetInfoFlags(self, _dummyFlags);
}

final List<int> _dummyFlags = [0];

/// `bl_path_reserve()`.
BLResult blPathReserve(BLPath self, int n) {
  final selfImpl = self._impl;

  if (!_isImplMutable(selfImpl) || n > selfImpl.capacity) {
    return _reallocPath(self, implSizeFromCapacity(blMaxInt(n, selfImpl.size)));
  }

  return BLResultCode.kSuccess;
}

/// `bl_path_modify_op()`: `indexOut[0]` receives the index of the first
/// vertex to write.
BLResult blPathModifyOp(BLPath self, int op, int n, List<int> indexOut) {
  var selfImpl = self._impl;
  final index = BLModifyOp.isAppend(op) ? selfImpl.size : 0;

  final remaining = selfImpl.capacity - index;
  final sizeAfter = index + n;

  if (!_isImplMutable(selfImpl) || n > remaining) {
    final implSize =
        _expandImplSizeWithModifyOp(implSizeFromCapacity(sizeAfter), op);
    final newImpl = _allocImpl(sizeAfter, implSize);

    indexOut[0] = index;

    _copyContent(newImpl.commandData, newImpl.vertexData, 0,
        selfImpl.commandData, selfImpl.vertexData, 0, index);
    self._replaceImpl(newImpl);
    return BLResultCode.kSuccess;
  }

  if (n != 0) {
    selfImpl.size = sizeAfter;
  } else if (index == 0) {
    blPathClear(self);
    selfImpl = self._impl;
  }

  selfImpl.flags = BLPathFlags.kDirty;
  indexOut[0] = index;

  return BLResultCode.kSuccess;
}

// bl::Path - API - Assign
// =======================

/// `bl_path_assign_move()`.
BLResult blPathAssignMove(BLPath self, BLPath other) {
  final tmp = other._impl;
  other._impl = _defaultPathImpl;
  self._replaceImpl(tmp);
  return BLResultCode.kSuccess;
}

/// `bl_path_assign_weak()`.
BLResult blPathAssignWeak(BLPath self, BLPath other) {
  _retainImpl(other._impl);
  self._replaceImpl(other._impl);
  return BLResultCode.kSuccess;
}

/// `bl_path_assign_deep()`.
BLResult blPathAssignDeep(BLPath self, BLPath other) {
  final selfImpl = self._impl;
  final otherImpl = other._impl;

  final size = otherImpl.size;
  if (size == 0) return blPathClear(self);

  if (!_isImplMutable(selfImpl) || size > selfImpl.capacity) {
    final newImpl = _allocImpl(size, implSizeFromCapacity(size));
    _copyContent(newImpl.commandData, newImpl.vertexData, 0,
        otherImpl.commandData, otherImpl.vertexData, 0, size);
    self._replaceImpl(newImpl);
    return BLResultCode.kSuccess;
  }

  selfImpl.flags = BLPathFlags.kDirty;
  selfImpl.size = size;

  _copyContent(selfImpl.commandData, selfImpl.vertexData, 0,
      otherImpl.commandData, otherImpl.vertexData, 0, size);
  return BLResultCode.kSuccess;
}

// bl::Path - Arcs Helpers
// =======================

final Float64List _arc90DegStepsTable = Float64List.fromList(const [
  BLMathConst.kPI_DIV_2,
  BLMathConst.kPI,
  BLMathConst.kPI_MUL_1p5,
  BLMathConst.kPI_MUL_2,
]);

/// `PathInternal::arc_to_cubic_spline()`.
void _arcToCubicSpline(PathAppender dst, double cx, double cy, double rx,
    double ry, double startAngle, double sweepAngle, int initialCmd,
    [bool maybeRedundantLineTo = false]) {
  final startSin = blSin(startAngle);
  final startCos = blCos(startAngle);

  // BLMatrix2D::make_sin_cos(start_sin, start_cos); post_scale(r);
  // post_translate(c);
  var m00 = startCos, m01 = startSin, m10 = -startSin, m11 = startCos;
  var m20 = 0.0, m21 = 0.0;
  m00 *= rx;
  m01 *= ry;
  m10 *= rx;
  m11 *= ry;
  m20 *= rx;
  m21 *= ry;
  m20 += cx;
  m21 += cy;

  if (sweepAngle < 0) {
    // transform.scale(1.0, -1.0)
    m00 *= 1.0;
    m01 *= 1.0;
    m10 *= -1.0;
    m11 *= -1.0;
    sweepAngle = -sweepAngle;
  }

  var v1x = 1.0, v1y = 0.0;
  var vcx = 1.0, vcy = 1.0;
  double v2x, v2y;

  if (sweepAngle >= BLMathConst.kPI_MUL_2 - BLMathConst.kEpsilon) {
    sweepAngle = BLMathConst.kPI_MUL_2;
    v2x = v1x;
    v2y = v1y;
  } else {
    if (sweepAngle.isNaN) return;

    final sweepSin = blSin(sweepAngle);
    final sweepCos = blCos(sweepAngle);
    v2x = sweepCos;
    v2y = sweepSin;
  }

  var p0x = v1x * m00 + v1y * m10 + m20;
  var p0y = v1x * m01 + v1y * m11 + m21;
  dst.addVertex(initialCmd, p0x, p0y);

  if (maybeRedundantLineTo && dst.cmdAt(-1) <= BLPathCmd.kOn) {
    assert(initialCmd == BLPathCmd.kOn);
    final diff = blMax(blAbs(p0x - dst.vtxX(-2)), blAbs(p0y - dst.vtxY(-2)));

    if (diff < BLMathConst.kEpsilon) dst.back(1);
  }

  var i = 0;
  while (sweepAngle > _arc90DegStepsTable[i]) {
    // v1 = normal(v1)
    final nx = -v1y;
    final ny = v1x;
    v1x = nx;
    v1y = ny;

    final p1x = vcx * m00 + vcy * m10 + m20;
    final p1y = vcx * m01 + vcy * m11 + m21;
    final p2x = v1x * m00 + v1y * m10 + m20;
    final p2y = v1x * m01 + v1y * m11 + m21;
    dst.cubicTo(
        p0x + (p1x - p0x) * BLMathConst.kKAPPA,
        p0y + (p1y - p0y) * BLMathConst.kKAPPA,
        p2x + (p1x - p2x) * BLMathConst.kKAPPA,
        p2y + (p1y - p2y) * BLMathConst.kKAPPA,
        p2x,
        p2y);

    // Full circle.
    if (++i == 4) return;

    // vc = normal(vc)
    final cnx = -vcy;
    final cny = vcx;
    vcx = cnx;
    vcy = cny;
    p0x = p2x;
    p0y = p2y;
  }

  // Calculate the remaining control point.
  vcx = v1x + v2x;
  vcy = v1y + v2y;
  final vcDot = vcx * vcx + vcy * vcy;
  vcx = 2.0 * vcx / vcDot;
  vcy = 2.0 * vcy / vcDot;

  // This is actually half of the remaining cos. It is required that
  // v1 dot v2 > -1 holds but we can safely assume it does (only critical for
  // angles close to 180 degrees).
  final w = blSqrt(0.5 * (v1x * v2x + v1y * v2y) + 0.5);
  dst.conicTo(vcx * m00 + vcy * m10 + m20, vcx * m01 + vcy * m11 + m21,
      v2x * m00 + v2y * m10 + m20, v2x * m01 + v2y * m11 + m21, w);
}

// bl::Path - Info Updater
// =======================

final Float64List _infoScratch = Float64List(4);

/// `PathInternal::PathInfoUpdater`.
final class PathInfoUpdater {
  int moveToCount = 0;
  int flags = 0;

  double cx0 = BLMathConst.kDoubleMax;
  double cy0 = BLMathConst.kDoubleMax;
  double cx1 = BLMathConst.kDoubleLowest;
  double cy1 = BLMathConst.kDoubleLowest;

  double bx0 = BLMathConst.kDoubleMax;
  double by0 = BLMathConst.kDoubleMax;
  double bx1 = BLMathConst.kDoubleLowest;
  double by1 = BLMathConst.kDoubleLowest;

  @pragma('vm:prefer-inline')
  void _boundB(double x, double y) {
    bx0 = blMin(bx0, x);
    by0 = blMin(by0, y);
    bx1 = blMax(bx1, x);
    by1 = blMax(by1, y);
  }

  @pragma('vm:prefer-inline')
  void _boundC(double x, double y) {
    cx0 = blMin(cx0, x);
    cy0 = blMin(cy0, y);
    cx1 = blMax(cx1, x);
    cy1 = blMax(cy1, y);
  }

  /// `update(view, has_prev_vertex)`.
  ///
  /// DEVIATION (upstream bug, proven by the dump's "bugfit" record): with
  /// `has_prev_vertex` (only `fit_to()` passes it) a leading curve reads the
  /// vertex before the view; when the view starts at the beginning of the
  /// path upstream reads the memory before the vertex array (the impl's
  /// cached bounding box). The port reports `BL_ERROR_INVALID_GEOMETRY`
  /// instead - there is no start point.
  BLResult update(BLPathView view, [bool hasPrevVertex = false]) {
    final cmdData = view.commandData;
    final vtx = view.vertexData;
    var i = view.offset;
    final end = view.offset + view.size;

    // Iterate over the whole path.
    while (i != end) {
      final c = cmdData[i];
      switch (c) {
        case BLPathCmd.kMove:
          moveToCount++;
          hasPrevVertex = true;

          _boundB(vtx[i * 2], vtx[i * 2 + 1]);
          i++;

        case BLPathCmd.kOn:
          if (!hasPrevVertex) return BLResultCode.kErrorInvalidGeometry;

          _boundB(vtx[i * 2], vtx[i * 2 + 1]);
          i++;

        case BLPathCmd.kQuad:
          i += 2;

          if (i > end || !hasPrevVertex || i - 3 < 0) {
            return BLResultCode.kErrorInvalidGeometry;
          }

          flags |= BLPathFlags.kQuads;
          hasPrevVertex = true;
          _boundB(vtx[(i - 1) * 2], vtx[(i - 1) * 2 + 1]);

          // Calculate tight bounding-box only when control points are outside
          // the current one.
          final ctrlX = vtx[(i - 2) * 2];
          final ctrlY = vtx[(i - 2) * 2 + 1];

          if (!(ctrlX >= bx0 && ctrlY >= by0 && ctrlX <= bx1 && ctrlY <= by1)) {
            final e = _infoScratch;
            quadExtremaPoint(vtx, i - 3, e, 0);
            _boundB(e[0], e[1]);
            _boundC(vtx[(i - 2) * 2], vtx[(i - 2) * 2 + 1]);
          }

        case BLPathCmd.kConic:
          i += 3;

          if (i > end || !hasPrevVertex || i - 4 < 0) {
            return BLResultCode.kErrorInvalidGeometry;
          }

          flags |= BLPathFlags.kConics;
          hasPrevVertex = true;
          _boundB(vtx[(i - 1) * 2], vtx[(i - 1) * 2 + 1]);

          // Calculate tight bounding-box only when control points are outside
          // the current one.
          final ctrlX = vtx[(i - 3) * 2];
          final ctrlY = vtx[(i - 3) * 2 + 1];

          if (!(ctrlX >= bx0 && ctrlY >= by0 && ctrlX <= bx1 && ctrlY <= by1)) {
            final e = _infoScratch;
            getConicExtremaPoints(vtx, i - 4, e, 0);
            _boundB(e[0], e[1]);
            _boundB(e[2], e[3]);
            // NOTE: Faithful to upstream, which bounds the control box with
            // `vtx_data[-2]` - the weight vertex `(w, NaN)`.
            _boundC(vtx[(i - 2) * 2], vtx[(i - 2) * 2 + 1]);
          }

        case BLPathCmd.kCubic:
          i += 3;

          if (i > end || !hasPrevVertex || i - 4 < 0) {
            return BLResultCode.kErrorInvalidGeometry;
          }

          flags |= BLPathFlags.kCubics;
          hasPrevVertex = true;
          _boundB(vtx[(i - 1) * 2], vtx[(i - 1) * 2 + 1]);

          // Calculate tight bounding-box only when control points are outside
          // of the current one.
          final c1x = vtx[(i - 3) * 2], c1y = vtx[(i - 3) * 2 + 1];
          final c2x = vtx[(i - 2) * 2], c2y = vtx[(i - 2) * 2 + 1];
          final ctrlMinX = blMin(c1x, c2x), ctrlMinY = blMin(c1y, c2y);
          final ctrlMaxX = blMax(c1x, c2x), ctrlMaxY = blMax(c1y, c2y);

          if (!(ctrlMinX >= bx0 &&
              ctrlMinY >= by0 &&
              ctrlMaxX <= bx1 &&
              ctrlMaxY <= by1)) {
            final e = _infoScratch;
            cubicExtremaPoints(vtx, i - 4, e, 0);
            _boundB(e[0], e[1]);
            _boundB(e[2], e[3]);
            _boundC(c1x, c1y);
            _boundC(c2x, c2y);
          }

        case BLPathCmd.kClose:
          hasPrevVertex = false;
          i++;

        default:
          return BLResultCode.kErrorInvalidGeometry;
      }
    }

    cx0 = blMin(cx0, bx0);
    cy0 = blMin(cy0, by0);
    cx1 = blMax(cx1, bx1);
    cy1 = blMax(cy1, by1);

    if (moveToCount > 1) flags |= BLPathFlags.kMultiple;

    if (!(cx0.isFinite &&
        cy0.isFinite &&
        cx1.isFinite &&
        cy1.isFinite &&
        bx0.isFinite &&
        by0.isFinite &&
        bx1.isFinite &&
        by1.isFinite)) {
      return BLResultCode.kErrorInvalidGeometry;
    }

    return BLResultCode.kSuccess;
  }
}

// bl::Path - API - Path Construction
// ==================================

/// `path_vertex_count_of_geometry_type_table`.
final Uint8List _pathVertexCountOfGeometryTypeTable = Uint8List.fromList(const [
  255, // NONE
  5, // BOXI
  5, // BOXD
  5, // RECTI
  5, // RECTD
  14, // CIRCLE
  14, // ELLIPSE
  18, // ROUND_RECT
  13, // ARC
  20, // CHORD
  20, // PIE
  2, // LINE
  4, // TRIANGLE
  255, // POLYLINEI
  255, // POLYLINED
  255, // POLYGONI
  255, // POLYGOND
  255, // ARRAY_VIEW_BOXI
  255, // ARRAY_VIEW_BOXD
  255, // ARRAY_VIEW_RECTI
  255, // ARRAY_VIEW_RECTD
  255, // PATH
]);

/// `PathInternal::append_box_internal()`.
BLResult _appendBoxInternal(
    BLPath self, double x0, double y0, double x1, double y1, int dir) {
  final index = _prepareAdd(self, 5);
  final impl = self._impl;
  final v = impl.vertexData;
  final c = impl.commandData;
  final o = index * 2;

  v[o] = x0;
  v[o + 1] = y0;
  v[o + 2] = x1;
  v[o + 3] = y0;
  v[o + 4] = x1;
  v[o + 5] = y1;
  v[o + 6] = x0;
  v[o + 7] = y1;
  v[o + 8] = double.nan;
  v[o + 9] = double.nan;
  c[index] = BLPathCmd.kMove;
  c[index + 1] = BLPathCmd.kOn;
  c[index + 2] = BLPathCmd.kOn;
  c[index + 3] = BLPathCmd.kOn;
  c[index + 4] = BLPathCmd.kClose;

  if (dir == BLGeometryDirection.kCW) return BLResultCode.kSuccess;

  v[o + 2] = x0;
  v[o + 3] = y1;
  v[o + 6] = x1;
  v[o + 7] = y0;
  return BLResultCode.kSuccess;
}

/// `PathInternal::copy_content_reversed()`.
///
/// If the function succeeds then the number of vertices written to
/// destination equals `n`. If the function fails you should not rely on the
/// output data.
///
/// The algorithm reverses the path, but not the implicit line assumed in case
/// of CLOSE command. This means that for example a sequence like:
///
///   [0,0] [0,1] [1,0] [1,1] [CLOSE]
///
/// Would be reversed to:
///
///   [1,1] [1,0] [0,1] [0,0] [CLOSE]
///
/// Which is what other libraries do as well.
BLResult _copyContentReversed(
    PathAppender dst, PathIterator src, int reverseMode) {
  final cmdData = src.cmdData;
  final vtx = src.vtxData;
  for (;;) {
    final next = PathIterator(cmdData, vtx, 0, 0);
    if (reverseMode != BLPathReverseMode.kComplete) {
      // This mode is more complicated as we have to scan the path forward
      // and find the end of each figure so we can then go again backward.
      var p = src.cmd;
      if (p == src.end) return BLResultCode.kSuccess;

      final cmd = cmdData[p];
      if (cmd != BLPathCmd.kMove) return BLResultCode.kErrorInvalidGeometry;

      while (++p != src.end) {
        // Terminate on MOVE command, but don't consume it.
        if (cmdData[p] == BLPathCmd.kMove) break;

        // Terminate on CLOSE command and consume it as it's part of the
        // figure.
        if (cmdData[p] == BLPathCmd.kClose) {
          p++;
          break;
        }
      }

      final figureSize = p - src.cmd;

      next.reset(src.cmd + figureSize, src.remainingForward - figureSize);
      src.end = src.cmd + figureSize;
    }

    src.reverse();
    while (!src.atEnd) {
      var cmd = cmdData[src.cmd];
      src.cmd--;

      // Initial MOVE means the whole figure consists of just a single MOVE.
      if (cmd == BLPathCmd.kMove) {
        final k = (src.cmd + 1) * 2;
        dst.addVertex(cmd, vtx[k], vtx[k + 1]);
        continue;
      }

      // Only relevant to non-ON commands
      final hasClose = (cmd == BLPathCmd.kClose);
      if (cmd != BLPathCmd.kOn) {
        // A figure cannot end with anything else than MOVE|ON|CLOSE.
        if (!hasClose) return BLResultCode.kErrorInvalidGeometry;

        // Make sure the next command is ON, continue otherwise.
        if (src.atEnd || cmdData[src.cmd] != BLPathCmd.kOn) {
          final k = (src.cmd + 1) * 2;
          dst.addVertex(BLPathCmd.kClose, vtx[k], vtx[k + 1]);
          continue;
        }
        src.cmd--;
      }

      // Each figure starts with MOVE.
      final k = (src.cmd + 1) * 2;
      dst.moveTo(vtx[k], vtx[k + 1]);

      // Iterate the figure.
      while (!src.atEnd) {
        cmd = cmdData[src.cmd];
        if (cmd == BLPathCmd.kMove) {
          final j = src.cmd * 2;
          dst.addVertex(BLPathCmd.kOn, vtx[j], vtx[j + 1]);
          src.cmd--;
          break;
        }

        if (cmd == BLPathCmd.kClose) break;

        final j = src.cmd * 2;
        dst.addVertex(cmdData[src.cmd], vtx[j], vtx[j + 1]);
        src.cmd--;
      }

      // Emit CLOSE if the figure is closed.
      if (hasClose) dst.close();
    }

    if (reverseMode == BLPathReverseMode.kComplete) {
      return BLResultCode.kSuccess;
    }
    src.assign(next);
  }
}

/// `PathInternal::append_transformed_path_with_type()`.
BLResult _appendTransformedPathWithType(BLPath self, BLPath other,
    BLRange? range, BLMatrix2D transform, int transformType) {
  var otherImpl = other._impl;
  final start = _checkRange(otherImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  // Maybe `self` and `other` were the same, so get the `other` impl again.
  final index = _prepareAdd(self, n);
  otherImpl = other._impl;
  final selfImpl = self._impl;

  selfImpl.commandData.setRange(index, index + n, otherImpl.commandData, start);
  return mapPointDArray(transformType, transform, selfImpl.vertexData, index,
      otherImpl.vertexData, start, n);
}

/// `bl_path_set_vertex_at()`.
BLResult blPathSetVertexAt(
    BLPath self, int index, int cmd, double x, double y) {
  var selfImpl = self._impl;
  final size = selfImpl.size;

  if (index >= size) return BLResultCode.kErrorInvalidValue;

  _makeMutable(self);
  selfImpl = self._impl;

  final oldCmd = selfImpl.commandData[index];
  if (cmd == BLPathCmd.kPreserve) cmd = oldCmd;

  // NOTE: We don't check `cmd` as we don't care of the value. Invalid
  // commands must always be handled by all Blend2D functions anyway so let
  // it fail at some other place if the given `cmd` is invalid.
  selfImpl.commandData[index] = cmd & 0xFF;
  selfImpl.vertexData[index * 2] = x;
  selfImpl.vertexData[index * 2 + 1] = y;

  return BLResultCode.kSuccess;
}

/// `bl_path_move_to()`.
BLResult blPathMoveTo(BLPath self, double x0, double y0) {
  final index = _prepareAdd(self, 1);
  final impl = self._impl;

  impl.vertexData[index * 2] = x0;
  impl.vertexData[index * 2 + 1] = y0;
  impl.commandData[index] = BLPathCmd.kMove;

  return BLResultCode.kSuccess;
}

/// `bl_path_line_to()`.
BLResult blPathLineTo(BLPath self, double x1, double y1) {
  final index = _prepareAdd(self, 1);
  final impl = self._impl;

  impl.vertexData[index * 2] = x1;
  impl.vertexData[index * 2 + 1] = y1;
  impl.commandData[index] = BLPathCmd.kOn;

  return BLResultCode.kSuccess;
}

/// `bl_path_poly_to()` - [poly] holds `[x0, y0, x1, y1, ...]`.
BLResult blPathPolyTo(BLPath self, Float64List poly, int count) {
  final index = _prepareAdd(self, count);
  final impl = self._impl;
  final v = impl.vertexData;
  final c = impl.commandData;

  for (var i = 0; i < count; i++) {
    v[(index + i) * 2] = poly[i * 2];
    v[(index + i) * 2 + 1] = poly[i * 2 + 1];
    c[index + i] = BLPathCmd.kOn;
  }

  return BLResultCode.kSuccess;
}

/// `bl_path_quad_to()`.
BLResult blPathQuadTo(BLPath self, double x1, double y1, double x2, double y2) {
  final index = _prepareAdd(self, 2);
  final impl = self._impl;
  final v = impl.vertexData;
  final c = impl.commandData;
  final o = index * 2;

  v[o] = x1;
  v[o + 1] = y1;
  v[o + 2] = x2;
  v[o + 3] = y2;

  c[index] = BLPathCmd.kQuad;
  c[index + 1] = BLPathCmd.kOn;

  return BLResultCode.kSuccess;
}

/// `bl_path_conic_to()`.
BLResult blPathConicTo(
    BLPath self, double x1, double y1, double x2, double y2, double w) {
  final index = _prepareAdd(self, 3);
  final impl = self._impl;
  final v = impl.vertexData;
  final c = impl.commandData;
  final o = index * 2;

  v[o] = x1;
  v[o + 1] = y1;
  v[o + 2] = w;
  v[o + 3] = double.nan;
  v[o + 4] = x2;
  v[o + 5] = y2;

  c[index] = BLPathCmd.kConic;
  c[index + 1] = BLPathCmd.kWeight;
  c[index + 2] = BLPathCmd.kOn;

  return BLResultCode.kSuccess;
}

/// `bl_path_cubic_to()`.
BLResult blPathCubicTo(BLPath self, double x1, double y1, double x2, double y2,
    double x3, double y3) {
  final index = _prepareAdd(self, 3);
  final impl = self._impl;
  final v = impl.vertexData;
  final c = impl.commandData;
  final o = index * 2;

  v[o] = x1;
  v[o + 1] = y1;
  v[o + 2] = x2;
  v[o + 3] = y2;
  v[o + 4] = x3;
  v[o + 5] = y3;

  c[index] = BLPathCmd.kCubic;
  c[index + 1] = BLPathCmd.kCubic;
  c[index + 2] = BLPathCmd.kOn;

  return BLResultCode.kSuccess;
}

/// `bl_path_smooth_quad_to()`.
BLResult blPathSmoothQuadTo(BLPath self, double x2, double y2) {
  final selfImpl = self._impl;
  final size = selfImpl.size;

  if (size == 0 || selfImpl.commandData[size - 1] >= BLPathCmd.kClose) {
    return BLResultCode.kErrorNoMatchingVertex;
  }

  final index = _prepareAdd(self, 2);
  final impl = self._impl;
  final v = impl.vertexData;
  final c = impl.commandData;

  var x1 = v[(index - 1) * 2];
  var y1 = v[(index - 1) * 2 + 1];

  if (size >= 2 && c[index - 2] == BLPathCmd.kQuad) {
    x1 += x1 - v[(index - 2) * 2];
    y1 += y1 - v[(index - 2) * 2 + 1];
  }

  final o = index * 2;
  v[o] = x1;
  v[o + 1] = y1;
  v[o + 2] = x2;
  v[o + 3] = y2;

  c[index] = BLPathCmd.kQuad;
  c[index + 1] = BLPathCmd.kOn;

  return BLResultCode.kSuccess;
}

/// `bl_path_smooth_cubic_to()`.
BLResult blPathSmoothCubicTo(
    BLPath self, double x2, double y2, double x3, double y3) {
  final selfImpl = self._impl;
  final size = selfImpl.size;

  if (size == 0 || selfImpl.commandData[size - 1] >= BLPathCmd.kClose) {
    return BLResultCode.kErrorNoMatchingVertex;
  }

  final index = _prepareAdd(self, 3);
  final impl = self._impl;
  final v = impl.vertexData;
  final c = impl.commandData;

  var x1 = v[(index - 1) * 2];
  var y1 = v[(index - 1) * 2 + 1];

  if (size >= 2 && c[index - 2] == BLPathCmd.kCubic) {
    x1 += x1 - v[(index - 2) * 2];
    y1 += y1 - v[(index - 2) * 2 + 1];
  }

  final o = index * 2;
  v[o] = x1;
  v[o + 1] = y1;
  v[o + 2] = x2;
  v[o + 3] = y2;
  v[o + 4] = x3;
  v[o + 5] = y3;

  c[index] = BLPathCmd.kCubic;
  c[index + 1] = BLPathCmd.kCubic;
  c[index + 2] = BLPathCmd.kOn;

  return BLResultCode.kSuccess;
}

/// `bl_path_arc_to()`.
BLResult blPathArcTo(BLPath self, double x, double y, double rx, double ry,
    double start, double sweep, bool forceMoveTo) {
  final dst = PathAppender();
  var initialCmd = BLPathCmd.kMove;
  var maybeRedundantLineTo = false;

  if (!forceMoveTo) {
    final selfImpl = self._impl;
    final size = selfImpl.size;

    if (size != 0 && selfImpl.commandData[size - 1] <= BLPathCmd.kOn) {
      initialCmd = BLPathCmd.kOn;
      maybeRedundantLineTo = true;
    }
  }

  final result = dst.beginAppend(self, 13);
  if (result != BLResultCode.kSuccess) return result;
  _arcToCubicSpline(
      dst, x, y, rx, ry, start, sweep, initialCmd, maybeRedundantLineTo);

  dst.done(self);
  return BLResultCode.kSuccess;
}

/// `bl_path_arc_quadrant_to()`.
BLResult blPathArcQuadrantTo(
    BLPath self, double x1, double y1, double x2, double y2) {
  final selfImpl = self._impl;
  final size = selfImpl.size;

  if (size == 0 || selfImpl.commandData[size - 1] >= BLPathCmd.kClose) {
    return BLResultCode.kErrorNoMatchingVertex;
  }

  final index = _prepareAdd(self, 3);
  final impl = self._impl;
  final v = impl.vertexData;
  final c = impl.commandData;

  final p0x = v[(index - 1) * 2];
  final p0y = v[(index - 1) * 2 + 1];

  final o = index * 2;
  v[o] = p0x + (x1 - p0x) * BLMathConst.kKAPPA;
  v[o + 1] = p0y + (y1 - p0y) * BLMathConst.kKAPPA;
  v[o + 2] = x2 + (x1 - x2) * BLMathConst.kKAPPA;
  v[o + 3] = y2 + (y1 - y2) * BLMathConst.kKAPPA;
  v[o + 4] = x2;
  v[o + 5] = y2;

  c[index] = BLPathCmd.kCubic;
  c[index + 1] = BLPathCmd.kCubic;
  c[index + 2] = BLPathCmd.kOn;

  return BLResultCode.kSuccess;
}

/// `bl_path_elliptic_arc_to()`.
BLResult blPathEllipticArcTo(
    BLPath self,
    double rx,
    double ry,
    double xAxisRotation,
    bool largeArcFlag,
    bool sweepFlag,
    double x1,
    double y1) {
  final selfImpl = self._impl;
  final size = selfImpl.size;

  if (size == 0 || selfImpl.commandData[size - 1] > BLPathCmd.kOn) {
    return BLResultCode.kErrorNoMatchingVertex;
  }

  // Start point.
  final p0x = selfImpl.vertexData[(size - 1) * 2];
  final p0y = selfImpl.vertexData[(size - 1) * 2 + 1];
  // End point.
  final p1x = x1;
  final p1y = y1;

  // Special case - out of range radii.
  //   - See https://www.w3.org/TR/SVG/implnote.html#ArcCorrectionOutOfRangeRadii
  rx = blAbs(rx);
  ry = blAbs(ry);

  // Special case - out of range parameters:
  //   - See https://www.w3.org/TR/SVG/paths.html#ArcOutOfRangeParameters
  if (blEquals(p0x, p1x) && blEquals(p0y, p1y)) return BLResultCode.kSuccess;

  if (!(rx > BLMathConst.kEpsilon) || !(ry > BLMathConst.kEpsilon)) {
    return blPathLineTo(self, p1x, p1y);
  }

  // Calculate sin/cos for reuse.
  var rotSin = blSin(xAxisRotation);
  var rotCos = blCos(xAxisRotation);

  // Inverse rotation to align the ellipse.
  final transform = BLMatrix2D.makeSinCos(-rotSin, rotCos);

  // Vector from center (transformed midpoint).
  final hx = (p0x - p1x) * 0.5;
  final hy = (p0y - p1y) * 0.5;
  var vx = hx * transform.m00 + hy * transform.m10 + transform.m20;
  var vy = hx * transform.m01 + hy * transform.m11 + transform.m21;

  // If scale > 1 the ellipse will need to be rescaled.
  var scale = square(vx) / square(rx) + square(vy) / square(ry);
  if (scale > 1.0) {
    scale = blSqrt(scale);
    rx *= scale;
    ry *= scale;
  }

  // Prepend scale.
  transform.postScale(1.0 / rx, 1.0 / ry);

  // Calculate unit coordinates.
  var pp0x = p0x * transform.m00 + p0y * transform.m10 + transform.m20;
  var pp0y = p0x * transform.m01 + p0y * transform.m11 + transform.m21;
  var pp1x = p1x * transform.m00 + p1y * transform.m10 + transform.m20;
  var pp1y = p1x * transform.m01 + p1y * transform.m11 + transform.m21;

  // New vector from center (unit midpoint).
  vx = (pp1x - pp0x) * 0.5;
  vy = (pp1y - pp0y) * 0.5;
  var pcx = pp0x + vx;
  var pcy = pp0y + vy;

  // If length^2 >= 1 the point is already the center.
  final len2 = vx * vx + vy * vy;
  if (len2 < 1.0) {
    final s = blSqrt(1.0 / len2 - 1.0);
    // v = s * normal(v)
    final nx = s * -vy;
    final ny = s * vx;
    vx = nx;
    vy = ny;

    if (largeArcFlag != sweepFlag) {
      pcx += vx;
      pcy += vy;
    } else {
      pcx -= vx;
      pcy -= vy;
    }
  }

  // Both vectors are unit vectors.
  var v1x = pp0x - pcx;
  var v1y = pp0y - pcy;
  var v2x = pp1x - pcx;
  var v2y = pp1y - pcy;

  // Set up the final transformation matrix.
  transform.resetToSinCos(v1y, v1x);
  transform.postTranslate(pcx, pcy);
  transform.postScale(rx, ry);
  multiply(transform, transform, BLMatrix2D.makeSinCos(rotSin, rotCos));

  // We have sin = v1.Cross(v2) / (v1.Length * v2.Length)
  // with length of 'v1' and 'v2' both 1 (unit vectors).
  rotSin = v1x * v2y - v1y * v2x;

  // Accordingly cos = v1.Dot(v2) / (v1.Length * v2.Length)
  // to get the angle between 'v1' and 'v2'.
  rotCos = v1x * v2x + v1y * v2y;

  // So the sweep angle is Atan2(y, x) = Atan2(sin, cos)
  // https://stackoverflow.com/a/16544330
  var sweepAngle = blAtan2(rotSin, rotCos);
  if (sweepFlag) {
    // Correct the angle if necessary.
    if (sweepAngle < 0) sweepAngle += BLMathConst.kPI_MUL_2;

    // |  v1.X  v1.Y  0 |   | v2.X |   | v1.X * v2.X + v1.Y * v2.Y |
    // | -v1.Y  v1.X  0 | * | v2.Y | = | v1.X * v2.Y - v1.Y * v2.X |
    // |  0     0     1 |   | 1    |   | 1                         |
    v2x = rotCos;
    v2y = rotSin;
  } else {
    if (sweepAngle > 0) sweepAngle -= BLMathConst.kPI_MUL_2;

    // Flip Y.
    transform.scale(1.0, -1.0);

    v2x = rotCos;
    v2y = -rotSin;
    sweepAngle = blAbs(sweepAngle);
  }

  // First quadrant (start and control point).
  v1x = 1;
  v1y = 0;
  vx = 1;
  vy = 1;

  // The the number of 90deg segments we are gonna need. If `i == 1` it means
  // we need one 90deg segment and one smaller segment handled after the
  // loop.
  var i = 3;
  if (sweepAngle < BLMathConst.kPI_MUL_1p5 + BLMathConst.kANGLE_EPSILON) i = 2;
  if (sweepAngle < BLMathConst.kPI + BLMathConst.kANGLE_EPSILON) i = 1;
  if (sweepAngle < BLMathConst.kPI_DIV_2 + BLMathConst.kANGLE_EPSILON) i = 0;

  final appender = PathAppender();
  final result = appender.begin(self, BLModifyOp.kAppendGrow, (i + 1) * 3);
  if (result != BLResultCode.kSuccess) return result;

  final m00 = transform.m00, m01 = transform.m01;
  final m10 = transform.m10, m11 = transform.m11;
  final m20 = transform.m20, m21 = transform.m21;

  // Process 90 degree segments.
  while (i != 0) {
    // v1 = normal(v1)
    final nx = -v1y;
    final ny = v1x;
    v1x = nx;
    v1y = ny;

    // Transformed points of the arc segment.
    pp0x = vx * m00 + vy * m10 + m20;
    pp0y = vx * m01 + vy * m11 + m21;
    pp1x = v1x * m00 + v1y * m10 + m20;
    pp1y = v1x * m01 + v1y * m11 + m21;
    appender.arcQuadrantTo(pp0x, pp0y, pp1x, pp1y);

    // v = normal(v)
    final cnx = -vy;
    final cny = vx;
    vx = cnx;
    vy = cny;
    i--;
  }

  // Calculate the remaining control point.
  vx = v1x + v2x;
  vy = v1y + v2y;
  final vDot = vx * vx + vy * vy;
  vx = 2.0 * vx / vDot;
  vy = 2.0 * vy / vDot;

  // Final arc segment.
  pp0x = vx * m00 + vy * m10 + m20;
  pp0y = vx * m01 + vy * m11 + m21;
  pp1x = p1x;
  pp1y = p1y;

  // This is actually half of the remaining cos. It is required that
  // v1 dot v2 > -1 holds but we can safely assume it (only critical for
  // angles close to 180 degrees).
  rotCos = blSqrt(0.5 * (1.0 + (v1x * v2x + v1y * v2y)));
  appender.conicTo(pp0x, pp0y, pp1x, pp1y, rotCos);
  appender.done(self);

  return BLResultCode.kSuccess;
}

/// `bl_path_close()`.
BLResult blPathClose(BLPath self) {
  final index = _prepareAdd(self, 1);
  final impl = self._impl;

  impl.vertexData[index * 2] = double.nan;
  impl.vertexData[index * 2 + 1] = double.nan;
  impl.commandData[index] = BLPathCmd.kClose;

  return BLResultCode.kSuccess;
}

/// `bl_path_add_box_i()`.
BLResult blPathAddBoxI(BLPath self, BLBoxI box, int dir) => _appendBoxInternal(
    self,
    box.x0.toDouble(),
    box.y0.toDouble(),
    box.x1.toDouble(),
    box.y1.toDouble(),
    dir);

/// `bl_path_add_box_d()`.
BLResult blPathAddBoxD(BLPath self, BLBox box, int dir) =>
    _appendBoxInternal(self, box.x0, box.y0, box.x1, box.y1, dir);

/// `bl_path_add_rect_i()`.
BLResult blPathAddRectI(BLPath self, BLRectI rect, int dir) {
  final x0 = rect.x.toDouble();
  final y0 = rect.y.toDouble();
  final x1 = rect.w.toDouble() + x0;
  final y1 = rect.h.toDouble() + y0;
  return _appendBoxInternal(self, x0, y0, x1, y1, dir);
}

/// `bl_path_add_rect_d()`.
BLResult blPathAddRectD(BLPath self, BLRect rect, int dir) {
  final x0 = rect.x;
  final y0 = rect.y;
  final x1 = rect.w + x0;
  final y1 = rect.h + y0;
  return _appendBoxInternal(self, x0, y0, x1, y1, dir);
}

/// `bl_path_add_geometry(self, geometry_type, geometry_data, m, dir)`.
///
/// [geometryData] by [geometryType]: [BLBoxI], [BLBox], [BLRectI], [BLRect],
/// [BLCircle], [BLEllipse], [BLRoundRect], [BLArc] (arc, chord, pie),
/// [BLLine], [BLTriangle], `List<BLPointI>` / `List<BLPoint>` (polylines
/// and polygons), `List<BLBoxI>` / `List<BLBox>` / `List<BLRectI>` /
/// `List<BLRect>` (array views) and [BLPath].
BLResult blPathAddGeometry(BLPath self, int geometryType, Object? geometryData,
    BLMatrix2D? m, int dir) {
  if (geometryType < 0 || geometryType > BLGeometryType.kMaxValue) {
    return BLResultCode.kErrorInvalidValue;
  }

  var n = _pathVertexCountOfGeometryTypeTable[geometryType];
  if (n == 255) {
    switch (geometryType) {
      // We don't expect this often so that's why we pessimistically check it
      // here...
      case BLGeometryType.kNone:
        return BLResultCode.kSuccess;

      case BLGeometryType.kPolylineD:
      case BLGeometryType.kPolylineI:
        n = (geometryData as List).length;
        if (n == 0) return BLResultCode.kSuccess;

      case BLGeometryType.kPolygonD:
      case BLGeometryType.kPolygonI:
        n = (geometryData as List).length;
        if (n == 0) return BLResultCode.kSuccess;
        n++;

      case BLGeometryType.kArrayViewBoxD:
      case BLGeometryType.kArrayViewBoxI:
      case BLGeometryType.kArrayViewRectD:
      case BLGeometryType.kArrayViewRectI:
        n = (geometryData as List).length;
        if (n == 0) return BLResultCode.kSuccess;

        n = n * 5;

      case BLGeometryType.kPath:
        final other = geometryData as BLPath;
        n = other.size;
        if (n == 0) return BLResultCode.kSuccess;

        if (dir == BLGeometryDirection.kCW) {
          if (m != null) {
            return blPathAddTransformedPath(self, other, null, m);
          } else {
            return blPathAddPath(self, other, null);
          }
        }

      // Should never be reached as we filtered all border cases already...
      default:
        return BLResultCode.kErrorInvalidValue;
    }
  }

  // Should never be zero if we went here.
  assert(n != 0);
  final initialSize = self._impl.size;

  final appender = PathAppender();
  final result = appender.beginAppend(self, n);
  if (result != BLResultCode.kSuccess) return result;

  switch (geometryType) {
    case BLGeometryType.kBoxI:
      final box = geometryData as BLBoxI;
      appender.addBox(box.x0.toDouble(), box.y0.toDouble(), box.x1.toDouble(),
          box.y1.toDouble(), dir);

    case BLGeometryType.kBoxD:
      final box = geometryData as BLBox;
      appender.addBox(box.x0, box.y0, box.x1, box.y1, dir);

    case BLGeometryType.kRectI:
      final rect = geometryData as BLRectI;
      final x0 = rect.x.toDouble();
      final y0 = rect.y.toDouble();
      final x1 = rect.w.toDouble() + x0;
      final y1 = rect.h.toDouble() + y0;
      appender.addBox(x0, y0, x1, y1, dir);

    case BLGeometryType.kRectD:
      final rect = geometryData as BLRect;
      final x0 = rect.x;
      final y0 = rect.y;
      final x1 = rect.w + x0;
      final y1 = rect.h + y0;
      appender.addBox(x0, y0, x1, y1, dir);

    case BLGeometryType.kCircle:
    case BLGeometryType.kEllipse:
      double x0, y0;
      double rx, ry;

      if (geometryType == BLGeometryType.kCircle) {
        final circle = geometryData as BLCircle;
        x0 = circle.cx;
        y0 = circle.cy;
        rx = circle.r;
        ry = blAbs(rx);
      } else {
        final ellipse = geometryData as BLEllipse;
        x0 = ellipse.cx;
        y0 = ellipse.cy;
        rx = ellipse.rx;
        ry = ellipse.ry;
      }

      if (dir != BLGeometryDirection.kCW) ry = -ry;

      final kx = rx * BLMathConst.kKAPPA;
      final ky = ry * BLMathConst.kKAPPA;

      appender.moveTo(x0 + rx, y0);
      appender.cubicTo(x0 + rx, y0 + ky, x0 + kx, y0 + ry, x0, y0 + ry);
      appender.cubicTo(x0 - kx, y0 + ry, x0 - rx, y0 + ky, x0 - rx, y0);
      appender.cubicTo(x0 - rx, y0 - ky, x0 - kx, y0 - ry, x0, y0 - ry);
      appender.cubicTo(x0 + kx, y0 - ry, x0 + rx, y0 - ky, x0 + rx, y0);
      appender.close();

    case BLGeometryType.kRoundRect:
      final round = geometryData as BLRoundRect;

      final x0 = round.x;
      final y0 = round.y;
      final x1 = round.x + round.w;
      final y1 = round.y + round.h;

      final wHalf = round.w * 0.5;
      final hHalf = round.h * 0.5;

      final rx = blMin(blAbs(round.rx), wHalf);
      final ry = blMin(blAbs(round.ry), hHalf);

      // Degrade to box if rx/ry are degenerate.
      if (!(rx > BLMathConst.kEpsilon && ry > BLMathConst.kEpsilon)) {
        appender.addBox(x0, y0, x1, y1, dir);
        break;
      }

      final kx = rx * (1.0 - BLMathConst.kKAPPA);
      final ky = ry * (1.0 - BLMathConst.kKAPPA);

      if (dir == BLGeometryDirection.kCW) {
        appender.moveTo(x0 + rx, y0);
        appender.lineTo(x1 - rx, y0);
        appender.cubicTo(x1 - kx, y0, x1, y0 + ky, x1, y0 + ry);
        appender.lineTo(x1, y1 - ry);
        appender.cubicTo(x1, y1 - ky, x1 - kx, y1, x1 - rx, y1);
        appender.lineTo(x0 + rx, y1);
        appender.cubicTo(x0 + kx, y1, x0, y1 - ky, x0, y1 - ry);
        appender.lineTo(x0, y0 + ry);
        appender.cubicTo(x0, y0 + ky, x0 + kx, y0, x0 + rx, y0);
        appender.close();
      } else {
        appender.moveTo(x0 + rx, y0);
        appender.cubicTo(x0 + kx, y0, x0, y0 + ky, x0, y0 + ry);
        appender.lineTo(x0, y1 - ry);
        appender.cubicTo(x0, y1 - ky, x0 + kx, y1, x0 + rx, y1);
        appender.lineTo(x1 - rx, y1);
        appender.cubicTo(x1 - kx, y1, x1, y1 - ky, x1, y1 - ry);
        appender.lineTo(x1, y0 + ry);
        appender.cubicTo(x1, y0 + ky, x1 - kx, y0, x1 - rx, y0);
        appender.close();
      }

    case BLGeometryType.kLine:
      final line = geometryData as BLLine;

      if (dir == BLGeometryDirection.kCW) {
        appender.moveTo(line.x0, line.y0);
        appender.lineTo(line.x1, line.y1);
      } else {
        appender.moveTo(line.x1, line.y1);
        appender.lineTo(line.x0, line.y0);
      }

    case BLGeometryType.kArc:
      final arc = geometryData as BLArc;

      final start = arc.start;
      var sweep = arc.sweep;

      if (dir != BLGeometryDirection.kCW) sweep = -sweep;

      _arcToCubicSpline(appender, arc.cx, arc.cy, arc.rx, arc.ry, start, sweep,
          BLPathCmd.kMove);

    case BLGeometryType.kChord:
    case BLGeometryType.kPie:
      final arc = geometryData as BLArc;

      final start = arc.start;
      var sweep = arc.sweep;

      if (dir != BLGeometryDirection.kCW) sweep = -sweep;

      var arcInitialCmd = BLPathCmd.kMove;
      if (geometryType == BLGeometryType.kPie) {
        appender.moveTo(arc.cx, arc.cy);
        arcInitialCmd = BLPathCmd.kOn;
      }

      _arcToCubicSpline(appender, arc.cx, arc.cy, arc.rx, arc.ry, start, sweep,
          arcInitialCmd);
      appender.close();

    case BLGeometryType.kTriangle:
      final t = geometryData as BLTriangle;

      if (dir == BLGeometryDirection.kCW) {
        appender.moveTo(t.x0, t.y0);
        appender.lineTo(t.x1, t.y1);
        appender.lineTo(t.x2, t.y2);
      } else {
        appender.moveTo(t.x2, t.y2);
        appender.lineTo(t.x1, t.y1);
        appender.lineTo(t.x0, t.y0);
      }
      appender.close();

    case BLGeometryType.kPolylineI:
      final src = geometryData as List<BLPointI>;

      if (dir == BLGeometryDirection.kCW) {
        for (var i = 0; i < n; i++) {
          appender.lineTo(src[i].x.toDouble(), src[i].y.toDouble());
        }
      } else {
        for (var i = n - 1; i >= 0; i--) {
          appender.lineTo(src[i].x.toDouble(), src[i].y.toDouble());
        }
      }

      appender.setCmdAt(-n, BLPathCmd.kMove);

    case BLGeometryType.kPolylineD:
      final src = geometryData as List<BLPoint>;

      if (dir == BLGeometryDirection.kCW) {
        for (var i = 0; i < n; i++) {
          appender.lineTo(src[i].x, src[i].y);
        }
      } else {
        for (var i = n - 1; i >= 0; i--) {
          appender.lineTo(src[i].x, src[i].y);
        }
      }

      appender.setCmdAt(-n, BLPathCmd.kMove);

    case BLGeometryType.kPolygonI:
      final src = geometryData as List<BLPointI>;

      if (dir == BLGeometryDirection.kCW) {
        for (var i = 0; i < n - 1; i++) {
          appender.lineTo(src[i].x.toDouble(), src[i].y.toDouble());
        }
      } else {
        for (var i = n - 2; i >= 0; i--) {
          appender.lineTo(src[i].x.toDouble(), src[i].y.toDouble());
        }
      }

      appender.close();
      appender.setCmdAt(-n, BLPathCmd.kMove);

    case BLGeometryType.kPolygonD:
      final src = geometryData as List<BLPoint>;

      if (dir == BLGeometryDirection.kCW) {
        for (var i = 0; i < n - 1; i++) {
          appender.lineTo(src[i].x, src[i].y);
        }
      } else {
        for (var i = n - 2; i >= 0; i--) {
          appender.lineTo(src[i].x, src[i].y);
        }
      }

      appender.close();
      appender.setCmdAt(-n, BLPathCmd.kMove);

    case BLGeometryType.kArrayViewBoxI:
      final src = geometryData as List<BLBoxI>;
      final count = n ~/ 5;

      if (dir == BLGeometryDirection.kCW) {
        for (var i = 0; i < count; i++) {
          final b = src[i];
          if (!(b.x0 < b.x1 && b.y0 < b.y1)) continue;
          appender.addBoxCW(b.x0.toDouble(), b.y0.toDouble(), b.x1.toDouble(),
              b.y1.toDouble());
        }
      } else {
        for (var i = count - 1; i >= 0; i--) {
          final b = src[i];
          if (!(b.x0 < b.x1 && b.y0 < b.y1)) continue;
          appender.addBoxCCW(b.x0.toDouble(), b.y0.toDouble(), b.x1.toDouble(),
              b.y1.toDouble());
        }
      }

    case BLGeometryType.kArrayViewBoxD:
      final src = geometryData as List<BLBox>;
      final count = n ~/ 5;

      if (dir == BLGeometryDirection.kCW) {
        for (var i = 0; i < count; i++) {
          final b = src[i];
          if (!(b.x0 < b.x1 && b.y0 < b.y1)) continue;
          appender.addBoxCW(b.x0, b.y0, b.x1, b.y1);
        }
      } else {
        for (var i = count - 1; i >= 0; i--) {
          final b = src[i];
          if (!(b.x0 < b.x1 && b.y0 < b.y1)) continue;
          appender.addBoxCCW(b.x0, b.y0, b.x1, b.y1);
        }
      }

    case BLGeometryType.kArrayViewRectI:
      final src = geometryData as List<BLRectI>;
      final count = n ~/ 5;

      if (dir == BLGeometryDirection.kCW) {
        for (var i = 0; i < count; i++) {
          final r = src[i];
          if (!_isValidRectI(r)) continue;

          final x0 = r.x.toDouble();
          final y0 = r.y.toDouble();
          final x1 = r.w.toDouble() + x0;
          final y1 = r.h.toDouble() + y0;
          appender.addBoxCW(x0, y0, x1, y1);
        }
      } else {
        for (var i = count - 1; i >= 0; i--) {
          final r = src[i];
          if (!_isValidRectI(r)) continue;

          final x0 = r.x.toDouble();
          final y0 = r.y.toDouble();
          final x1 = r.w.toDouble() + x0;
          final y1 = r.h.toDouble() + y0;
          appender.addBoxCCW(x0, y0, x1, y1);
        }
      }

    case BLGeometryType.kArrayViewRectD:
      final src = geometryData as List<BLRect>;
      final count = n ~/ 5;

      if (dir == BLGeometryDirection.kCW) {
        for (var i = 0; i < count; i++) {
          final r = src[i];
          if (!(r.x < r.x + r.w && r.y < r.y + r.h)) continue;

          final x0 = r.x;
          final y0 = r.y;
          final x1 = r.w + x0;
          final y1 = r.h + y0;
          appender.addBoxCW(x0, y0, x1, y1);
        }
      } else {
        for (var i = count - 1; i >= 0; i--) {
          final r = src[i];
          if (!(r.x < r.x + r.w && r.y < r.y + r.h)) continue;

          final x0 = r.x;
          final y0 = r.y;
          final x1 = r.w + x0;
          final y1 = r.h + y0;
          appender.addBoxCCW(x0, y0, x1, y1);
        }
      }

    case BLGeometryType.kPath:
      // Only for appending path in reverse order, otherwise we use a better
      // approach.
      assert(dir != BLGeometryDirection.kCW);

      // DEVIATION (upstream bug, proven by the dump's "bugself" record):
      // upstream iterates `other_impl->view` here, taken after
      // `begin_append()`, so when `other` is `self` it also reverses the `n`
      // uninitialized vertices just reserved. The port iterates the `n`
      // vertices `other` had, which is what the code intends (and what
      // upstream does for any other path).
      final otherImpl = (geometryData as BLPath)._impl;
      final result = _copyContentReversed(
          appender,
          PathIterator(otherImpl.commandData, otherImpl.vertexData, 0, n),
          BLPathReverseMode.kComplete);

      if (result != BLResultCode.kSuccess) {
        self._impl.size = initialSize;
        return result;
      }

    default:
      // This is not possible considering even bad input as we have filtered
      // this already.
      throw StateError('unreachable');
  }

  appender.done(self);
  if (m == null) return BLResultCode.kSuccess;

  final selfImpl = self._impl;
  final vtx = selfImpl.vertexData;
  return blMatrix2DMapPointDArray(
      m, vtx, initialSize, vtx, initialSize, selfImpl.size - initialSize);
}

/// `bl::Geometry::is_valid(const BLRectI&)`.
bool _isValidRectI(BLRectI rect) {
  final x1 = rect.x + rect.w;
  final y1 = rect.y + rect.h;
  final of = x1 != x1.toSigned(32) || y1 != y1.toSigned(32);
  return rect.x < x1 && rect.y < y1 && !of;
}

/// `bl_path_add_path()`.
BLResult blPathAddPath(BLPath self, BLPath other, BLRange? range) {
  var otherImpl = other._impl;
  final start = _checkRange(otherImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  // Maybe `self` and `other` are the same, so get the `other` impl.
  final index = _prepareAdd(self, n);
  otherImpl = other._impl;
  final selfImpl = self._impl;

  _copyContent(selfImpl.commandData, selfImpl.vertexData, index,
      otherImpl.commandData, otherImpl.vertexData, start, n);
  return BLResultCode.kSuccess;
}

/// `bl_path_add_translated_path()`.
BLResult blPathAddTranslatedPath(
    BLPath self, BLPath other, BLRange? range, BLPoint p) {
  final transform = BLMatrix2D.makeTranslation(p.x, p.y);
  return _appendTransformedPathWithType(
      self, other, range, transform, BLTransformType.kTranslate);
}

/// `bl_path_add_transformed_path()`.
BLResult blPathAddTransformedPath(
    BLPath self, BLPath other, BLRange? range, BLMatrix2D transform) {
  var otherImpl = other._impl;
  final start = _checkRange(otherImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  // Maybe `self` and `other` were the same, so get the `other` impl again.
  final index = _prepareAdd(self, n);
  otherImpl = other._impl;
  final selfImpl = self._impl;

  // Only check the transform type if we reach the limit as the check costs
  // some cycles.
  final transformType = (n >= kBLMatrixTypeMinimumSize)
      ? transform.type()
      : BLTransformType.kAffine;

  selfImpl.commandData.setRange(index, index + n, otherImpl.commandData, start);
  return mapPointDArray(transformType, transform, selfImpl.vertexData, index,
      otherImpl.vertexData, start, n);
}

/// `bl_path_add_reversed_path()`.
BLResult blPathAddReversedPath(
    BLPath self, BLPath other, BLRange? range, int reverseMode) {
  if (reverseMode < 0 || reverseMode > BLPathReverseMode.kMaxValue) {
    return BLResultCode.kErrorInvalidValue;
  }

  var otherImpl = other._impl;
  final start = _checkRange(otherImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  final initialSize = self._impl.size;
  final dst = PathAppender();
  final r = dst.beginAppend(self, n);
  if (r != BLResultCode.kSuccess) return r;

  // Maybe `self` and `other` were the same, so get the `other` impl again.
  otherImpl = other._impl;
  final src =
      PathIterator(otherImpl.commandData, otherImpl.vertexData, start, n);

  final result = _copyContentReversed(dst, src, reverseMode);
  dst.done(self);

  // Don't keep anything if reversal failed.
  if (result != BLResultCode.kSuccess) self._impl.size = initialSize;
  return result;
}

// bl::Path - API - Stroke
// =======================

/// `PathInternal::join_figure()`.
BLResult _joinFigure(PathAppender dst, PathIterator src) {
  if (src.atEnd) return BLResultCode.kSuccess;

  final cmdData = src.cmdData;
  final vtx = src.vtxData;

  final isClosed = dst.cmdAt(-1) == BLPathCmd.kClose;
  final initialCmd = isClosed ? BLPathCmd.kMove : BLPathCmd.kOn;

  // Initial vertex (either MOVE or ON). If the initial vertex matches the
  // the last vertex in `dst` we won't emit it as it would be unnecessary.
  final x0 = vtx[src.cmd * 2];
  final y0 = vtx[src.cmd * 2 + 1];
  if (!(blEquals(dst.vtxX(-1), x0) && blEquals(dst.vtxY(-1), y0)) ||
      initialCmd == BLPathCmd.kMove) {
    dst.addVertex(initialCmd, x0, y0);
  }

  // Iterate the figure.
  while (++src.cmd != src.end) {
    final k = src.cmd * 2;
    dst.addVertex(cmdData[src.cmd], vtx[k], vtx[k + 1]);
  }

  return BLResultCode.kSuccess;
}

/// `PathInternal::join_reversed_figure()`.
BLResult _joinReversedFigure(PathAppender dst, PathIterator src) {
  if (src.atEnd) return BLResultCode.kSuccess;

  final cmdData = src.cmdData;
  final vtx = src.vtxData;

  src.reverse();
  src.cmd--;

  final isClosed = dst.cmdAt(-1) == BLPathCmd.kClose;
  final initialCmd = isClosed ? BLPathCmd.kMove : BLPathCmd.kOn;
  final cmd = cmdData[src.cmd + 1];

  // Initial MOVE means the whole figure consists of just a single MOVE.
  if (cmd == BLPathCmd.kMove) {
    final k = (src.cmd + 1) * 2;
    dst.addVertex(initialCmd, vtx[k], vtx[k + 1]);
    return BLResultCode.kSuccess;
  }

  // Get whether the figure is closed.
  assert(cmd == BLPathCmd.kClose || cmd == BLPathCmd.kOn);
  final hasClose = (cmd == BLPathCmd.kClose);

  if (hasClose) {
    // Make sure the next command is ON.
    if (src.atEnd) {
      dst.close();
      return BLResultCode.kSuccess;
    }

    // We just encountered CLOSE followed by ON (reversed).
    assert(cmdData[src.cmd] == BLPathCmd.kOn);
    src.cmd--;
  }

  // Initial vertex (either MOVE or ON). If the initial vertex matches the
  // the last vertex in `dst` we won't emit it as it would be unnecessary.
  final k = (src.cmd + 1) * 2;
  final x0 = vtx[k];
  final y0 = vtx[k + 1];
  if (!(blEquals(dst.vtxX(-1), x0) && blEquals(dst.vtxY(-1), y0)) ||
      initialCmd == BLPathCmd.kMove) {
    dst.addVertex(initialCmd, x0, y0);
  }

  // Iterate the figure.
  if (!src.atEnd) {
    do {
      final j = src.cmd * 2;
      dst.addVertex(cmdData[src.cmd], vtx[j], vtx[j + 1]);
      src.cmd--;
    } while (!src.atEnd);
    // Fix the last vertex to not be MOVE.
    dst.setCmdAt(-1, BLPathCmd.kOn);
  }

  // Emit CLOSE if the figure is closed.
  if (hasClose) dst.close();
  return BLResultCode.kSuccess;
}

/// `PathInternal::append_stroked_path_sink()`.
BLResult appendStrokedPathSink(BLPath a, BLPath b, BLPath c, int figureStart,
    int figureEnd, Object? userData) {
  final dst = PathAppender();
  final r = dst.begin(a, BLModifyOp.kAppendGrow, b.size + c.size + 1);
  if (r != BLResultCode.kSuccess) return r;

  final bImpl = b._impl;
  final cImpl = c._impl;
  var result = _joinReversedFigure(
      dst, PathIterator(bImpl.commandData, bImpl.vertexData, 0, bImpl.size));
  result |= _joinFigure(
      dst, PathIterator(cImpl.commandData, cImpl.vertexData, 0, cImpl.size));

  if (dst.cmdAt(-1) != BLPathCmd.kClose) dst.close();

  dst.done(a);
  return result;
}

/// `bl_path_add_stroked_path()`.
BLResult blPathAddStrokedPath(BLPath self, BLPath other, BLRange? range,
    BLStrokeOptions options, BLApproximationOptions? approx) {
  final otherImpl = other._impl;
  final start = _checkRange(otherImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  approx ??= blDefaultApproximationOptions;

  final input =
      BLPathView(otherImpl.commandData, otherImpl.vertexData, start, n);
  final bPath = BLPath();
  final cPath = BLPath();

  if (identical(self, other)) {
    // Border case, we don't want anything to happen to the `other` path
    // during processing. And since stroking may need to reallocate the
    // output path it would be unsafe.
    final tmp = BLPath.from(other);
    final result = strokePath(input, options, approx, self, bPath, cPath,
        appendStrokedPathSink, null);
    tmp.reset();
    return result;
  } else {
    return strokePath(input, options, approx, self, bPath, cPath,
        appendStrokedPathSink, null);
  }
}

/// `bl_path_stroke_to_sink()`.
BLResult blPathStrokeToSink(
    BLPath self,
    BLRange? range,
    BLStrokeOptions strokeOptions,
    BLApproximationOptions? approximationOptions,
    BLPath a,
    BLPath b,
    BLPath c,
    BLPathStrokeSinkFunc sink,
    Object? userData) {
  final selfImpl = self._impl;
  final start = _checkRange(selfImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  approximationOptions ??= blDefaultApproximationOptions;

  final input = BLPathView(selfImpl.commandData, selfImpl.vertexData, start, n);

  if (identical(a, self) || identical(b, self) || identical(c, self)) {
    final tmp = BLPath.from(self);
    final result = strokePath(
        input, strokeOptions, approximationOptions, a, b, c, sink, userData);
    tmp.reset();
    return result;
  } else {
    return strokePath(
        input, strokeOptions, approximationOptions, a, b, c, sink, userData);
  }
}

// bl::Path - API - Path Manipulation
// ==================================

/// `bl_path_remove_range()`.
BLResult blPathRemoveRange(BLPath self, BLRange? range) {
  final selfImpl = self._impl;
  final start = _checkRange(selfImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  final size = selfImpl.size;
  final end = start + n;

  if (n == size) return blPathClear(self);

  final vtxData = selfImpl.vertexData;
  final cmdData = selfImpl.commandData;

  final sizeAfter = size - n;
  if (!_isImplMutable(selfImpl)) {
    final newImpl = _allocImpl(sizeAfter, implSizeFromCapacity(sizeAfter));

    _copyContent(
        newImpl.commandData, newImpl.vertexData, 0, cmdData, vtxData, 0, start);
    _copyContent(newImpl.commandData, newImpl.vertexData, start, cmdData,
        vtxData, end, size - end);

    self._replaceImpl(newImpl);
    return BLResultCode.kSuccess;
  } else {
    _copyContent(cmdData, vtxData, start, cmdData, vtxData, end, size - end);
    selfImpl.size = sizeAfter;
    selfImpl.flags = BLPathFlags.kDirty;
    return BLResultCode.kSuccess;
  }
}

// bl::Path - API - Path Transformations
// =====================================

/// `PathInternal::transform_with_type()`.
BLResult _transformWithType(
    BLPath self, BLRange? range, BLMatrix2D transform, int transformType) {
  var selfImpl = self._impl;
  final start = _checkRange(selfImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  _makeMutable(self);
  selfImpl = self._impl;

  final vtx = selfImpl.vertexData;
  return mapPointDArray(transformType, transform, vtx, start, vtx, start, n);
}

/// `bl_path_translate()`.
BLResult blPathTranslate(BLPath self, BLRange? range, BLPoint p) {
  final transform = BLMatrix2D.makeTranslation(p.x, p.y);
  return _transformWithType(self, range, transform, BLTransformType.kTranslate);
}

/// `bl_path_transform()`.
BLResult blPathTransform(BLPath self, BLRange? range, BLMatrix2D m) {
  var selfImpl = self._impl;
  final start = _checkRange(selfImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  _makeMutable(self);
  selfImpl = self._impl;

  // Only check the transform type if we reach the limit as the check costs
  // some cycles.
  final transformType =
      (n >= kBLMatrixTypeMinimumSize) ? m.type() : BLTransformType.kAffine;

  final vtx = selfImpl.vertexData;
  return mapPointDArray(transformType, m, vtx, start, vtx, start, n);
}

/// `bl_path_fit_to()`.
BLResult blPathFitTo(BLPath self, BLRange? range, BLRect rect, int fitFlags) {
  final selfImpl = self._impl;
  final start = _checkRange(selfImpl, range);
  if (start == null) return BLResultCode.kSuccess;
  final n = _rangeN;

  if (!(rect.x.isFinite &&
          rect.y.isFinite &&
          rect.w.isFinite &&
          rect.h.isFinite) ||
      rect.w <= 0.0 ||
      rect.h <= 0.0) {
    return BLResultCode.kErrorInvalidValue;
  }

  final updater = PathInfoUpdater();
  final r = updater.update(
      BLPathView(selfImpl.commandData, selfImpl.vertexData, start, n), true);
  if (r != BLResultCode.kSuccess) return r;

  // TODO: Honor `fit_flags`.

  final bx = updater.bx0;
  final by = updater.by0;
  final bw = updater.bx1 - updater.bx0;
  final bh = updater.by1 - updater.by0;

  var tx = rect.x;
  var ty = rect.y;
  final sx = rect.w / bw;
  final sy = rect.h / bh;

  tx -= bx * sx;
  ty -= by * sy;

  final transform = BLMatrix2D(sx, 0.0, 0.0, sy, tx, ty);
  return _transformWithType(self, range, transform, BLTransformType.kScale);
}

// bl::Path - API Equals
// =====================

/// `bl_path_equals()` - compares the commands and the vertex *bits* (like
/// upstream's `memcmp()`, so NaN vertices of CLOSE commands compare equal).
bool blPathEquals(BLPath a, BLPath b) {
  final aImpl = a._impl;
  final bImpl = b._impl;

  if (identical(aImpl, bImpl)) return true;

  final size = aImpl.size;
  if (size != bImpl.size) return false;

  final ac = aImpl.commandData, bc = bImpl.commandData;
  for (var i = 0; i < size; i++) {
    if (ac[i] != bc[i]) return false;
  }

  final av = aImpl.vertexData.buffer
      .asUint32List(aImpl.vertexData.offsetInBytes, size * 4);
  final bv = bImpl.vertexData.buffer
      .asUint32List(bImpl.vertexData.offsetInBytes, size * 4);
  for (var i = 0; i < size * 4; i++) {
    if (av[i] != bv[i]) return false;
  }
  return true;
}

// bl::Path - API Path Info
// ========================

/// `PathInternal::update_info()`.
BLResult _updateInfo(BLPathImpl selfImpl) {
  // Special-case. The path info is valid, but the path is invalid. We handle
  // it here to simplify `ensure_info()` and to make it a bit shorter.
  if ((selfImpl.flags & BLPathFlags.kInvalid) != 0) {
    return BLResultCode.kErrorInvalidGeometry;
  }

  final updater = PathInfoUpdater();
  final result = updater.update(selfImpl.view);

  // Path is invalid.
  if (result != BLResultCode.kSuccess) {
    selfImpl.flags = updater.flags | BLPathFlags.kInvalid;
    selfImpl.controlBox.reset();
    selfImpl.boundingBox.reset();
    return result;
  }

  // Path is empty.
  if (!(updater.bx0 <= updater.bx1 && updater.by0 <= updater.by1)) {
    selfImpl.flags = updater.flags | BLPathFlags.kEmpty;
    selfImpl.controlBox.reset();
    selfImpl.boundingBox.reset();
    return BLResultCode.kSuccess;
  }

  // Path is valid.
  selfImpl.flags = updater.flags;
  selfImpl.controlBox.reset(updater.cx0, updater.cy0, updater.cx1, updater.cy1);
  selfImpl.boundingBox
      .reset(updater.bx0, updater.by0, updater.bx1, updater.by1);
  return BLResultCode.kSuccess;
}

/// `PathInternal::ensure_info()`.
@pragma('vm:prefer-inline')
BLResult _ensureInfo(BLPathImpl selfImpl) {
  if ((selfImpl.flags & (BLPathFlags.kInvalid | BLPathFlags.kDirty)) != 0) {
    return _updateInfo(selfImpl);
  }

  return BLResultCode.kSuccess;
}

/// `bl_path_get_info_flags()`: `flagsOut[0]` receives the flags.
BLResult blPathGetInfoFlags(BLPath self, List<int> flagsOut) {
  final selfImpl = self._impl;
  final result = _ensureInfo(selfImpl);

  flagsOut[0] = selfImpl.flags;
  return result;
}

/// `bl_path_get_control_box()`.
BLResult blPathGetControlBox(BLPath self, BLBox boxOut) {
  final selfImpl = self._impl;
  final result = _ensureInfo(selfImpl);

  boxOut.resetTo(selfImpl.controlBox);
  return result;
}

/// `bl_path_get_bounding_box()`.
BLResult blPathGetBoundingBox(BLPath self, BLBox boxOut) {
  final selfImpl = self._impl;
  final result = _ensureInfo(selfImpl);

  boxOut.resetTo(selfImpl.boundingBox);
  return result;
}

// bl::Path - API - Subpath Range
// ==============================

/// `bl_path_get_figure_range()`.
BLResult blPathGetFigureRange(BLPath self, int index, BLRange rangeOut) {
  final selfImpl = self._impl;
  final cmdData = selfImpl.commandData;
  final size = selfImpl.size;

  if (index >= size) {
    rangeOut.reset(0, 0);
    return BLResultCode.kErrorInvalidValue;
  }

  // Find end of the sub-path.
  var end = index + 1;
  while (end < size) {
    final cmd = cmdData[end];
    if (cmd == BLPathCmd.kMove) break;

    end++;
    if (cmd == BLPathCmd.kClose) break;
  }

  // Find start of the sub-path.
  if (cmdData[index] != BLPathCmd.kMove) {
    while (index > 0) {
      final cmd = cmdData[index - 1];

      if (cmd == BLPathCmd.kClose) break;

      index--;
      if (cmd == BLPathCmd.kMove) break;
    }
  }

  rangeOut.reset(index, end);
  return BLResultCode.kSuccess;
}

// bl::Path - API - Vertex Queries
// ===============================

/// `bl_path_get_last_vertex()`.
BLResult blPathGetLastVertex(BLPath self, BLPoint vtxOut) {
  final selfImpl = self._impl;
  var index = selfImpl.size;

  vtxOut.reset();
  if (index == 0) return BLResultCode.kErrorNoMatchingVertex;

  final cmdData = selfImpl.commandData;
  var cmd = cmdData[--index];

  if (cmd != BLPathCmd.kClose) {
    vtxOut.reset(
        selfImpl.vertexData[index * 2], selfImpl.vertexData[index * 2 + 1]);
    return BLResultCode.kSuccess;
  }

  for (;;) {
    if (index == 0) return BLResultCode.kErrorNoMatchingVertex;

    cmd = cmdData[--index];
    if (cmd == BLPathCmd.kClose) return BLResultCode.kErrorNoMatchingVertex;

    if (cmd == BLPathCmd.kMove) break;
  }

  vtxOut.reset(
      selfImpl.vertexData[index * 2], selfImpl.vertexData[index * 2 + 1]);
  return BLResultCode.kSuccess;
}

/// `bl_path_get_closest_vertex()`: `indexOut[0]` receives the index
/// ([kBLSizeMax] if none) and `distanceOut[0]` the distance.
BLResult blPathGetClosestVertex(BLPath self, BLPoint p, double maxDistance,
    List<int> indexOut, List<double> distanceOut) {
  final selfImpl = self._impl;
  final size = selfImpl.size;

  indexOut[0] = kBLSizeMax;
  distanceOut[0] = double.nan;

  if (size == 0) return BLResultCode.kErrorNoMatchingVertex;

  final cmdData = selfImpl.commandData;
  final vtxData = selfImpl.vertexData;

  var bestIndex = kBLSizeMax;
  var bestDistance = double.infinity;
  var bestDistanceSq = double.infinity;

  final ptX = p.x;
  final ptY = p.y;
  final hasMaxDistance = maxDistance > 0.0 && maxDistance < double.infinity;

  if (hasMaxDistance) {
    bestDistance = maxDistance;
    bestDistanceSq = square(bestDistance);

    // This code-path can be used to skip the whole path if the given point
    // is too far. We need 'max_distance' to be specified and also
    // bounding-box to be available.
    //
    // NOTE: Faithful to upstream, which only does this check when
    // `ensure_info()` fails.
    if (_ensureInfo(selfImpl) != BLResultCode.kSuccess) {
      // If the given point is outside of the path bounding-box extended by
      // `max_distance` then there is no matching vertex to possibly return.
      final bBox = selfImpl.controlBox;
      if (!(ptX >= bBox.x0 - bestDistance &&
          ptY >= bBox.y0 - bestDistance &&
          ptX <= bBox.x1 + bestDistance &&
          ptY <= bBox.y1 + bestDistance)) {
        return BLResultCode.kErrorNoMatchingVertex;
      }
    }
  }

  for (var i = 0; i < size; i++) {
    if (cmdData[i] != BLPathCmd.kClose) {
      final d = square(vtxData[i * 2] - ptX) + square(vtxData[i * 2 + 1] - ptY);

      if (d < bestDistanceSq) {
        bestIndex = i;
        bestDistanceSq = d;
      }
    }
  }

  if (bestIndex == kBLSizeMax) {
    bestDistance = double.nan;
  } else {
    bestDistance = blSqrt(bestDistanceSq);
  }

  indexOut[0] = bestIndex;
  distanceOut[0] = bestDistance;

  return BLResultCode.kSuccess;
}

// bl::Path - API - Hit Test
// =========================

// 10 points - maximum for cubic spline having 3 cubics (1 + 3 + 3 + 3).
final Float64List _hitTestSplineData = Float64List(20);
final Float64List _hitTestTi = Float64List(4);

/// `bl_path_hit_test()`, see [BLHitTest].
int blPathHitTest(BLPath self, BLPoint p, int fillRule) {
  final selfImpl = self._impl;
  var i = selfImpl.size;

  if (i == 0) return BLHitTest.kOut;

  final cmdData = selfImpl.commandData;
  final vtx = selfImpl.vertexData;
  var idx = 0; // `cmd_data` / `vtx_data` position.

  var hasMoveTo = false;
  var startX = 0.0, startY = 0.0;
  final ptX = p.x;
  final ptY = p.y;

  var x0 = 0.0, y0 = 0.0;
  var x1 = 0.0, y1 = 0.0;

  var windingNumber = 0;

  final splineData = _hitTestSplineData;
  final ti = _hitTestTi;
  final qc = _hitTestQuadCoef;
  final cc = _hitTestCubicCoef;

  do {
    var onLine = false;
    switch (cmdData[idx]) {
      case BLPathCmd.kMove:
        if (hasMoveTo) {
          x0 = vtx[(idx - 1) * 2];
          y0 = vtx[(idx - 1) * 2 + 1];
          x1 = startX;
          y1 = startY;

          hasMoveTo = false;
          onLine = true;
          break;
        }

        startX = vtx[idx * 2];
        startY = vtx[idx * 2 + 1];

        idx++;
        i--;

        hasMoveTo = true;

      case BLPathCmd.kOn:
        if (!hasMoveTo) return BLHitTest.kInvalid;

        x0 = vtx[(idx - 1) * 2];
        y0 = vtx[(idx - 1) * 2 + 1];
        x1 = vtx[idx * 2];
        y1 = vtx[idx * 2 + 1];

        idx++;
        i--;
        onLine = true;

      case BLPathCmd.kQuad:
        if (!hasMoveTo || i < 2) return BLHitTest.kInvalid;

        final pi = idx - 1;
        final p0y = vtx[pi * 2 + 1];
        final p1y = vtx[pi * 2 + 3];
        final p2y = vtx[pi * 2 + 5];

        var minY = blMin3(p0y, p1y, p2y);
        var maxY = blMax3(p0y, p1y, p2y);

        idx += 2;
        i -= 2;

        if (ptY >= minY && ptY <= maxY) {
          if (isNear(p0y, p1y) && isNear(p1y, p2y)) {
            x0 = vtx[pi * 2];
            y0 = p0y;
            x1 = vtx[pi * 2 + 4];
            y1 = p2y;
            onLine = true;
            break;
          }

          // Subdivide to a quad spline at Y-extrema.
          Float64List sBuf = vtx;
          var sPtr = pi;
          var sEnd = quadSplitWithOptions(
              QuadSplitOptions.kExtremaY, vtx, pi, splineData, 0);

          if (sEnd == 0) {
            sEnd = idx - 1;
          } else {
            sBuf = splineData;
            sPtr = 0;
          }

          do {
            final s0y = sBuf[sPtr * 2 + 1];
            final s2y = sBuf[sPtr * 2 + 5];
            minY = blMin(s0y, s2y);
            maxY = blMax(s0y, s2y);

            if (ptY >= minY && ptY < maxY) {
              var dir = 0;
              if (s0y < s2y) {
                dir = 1;
              } else if (s0y > s2y) {
                dir = -1;
              }

              // It should be only possible to have zero or one solution.
              double ix;

              qc.init(sBuf, sPtr);

              // { At^2 + Bt + C } -> { (At + B)t + C }
              if (quadRoots(ti, 0, qc.ay, qc.by, qc.cy - ptY,
                      BLMathConst.kAfter0, BLMathConst.kBefore1) >=
                  1) {
                ix = (qc.ax * ti[0] + qc.bx) * ti[0] + qc.cx;
              } else if (ptY - minY < maxY - ptY) {
                // NOTE: Faithful to upstream, which uses `p` (the whole quad)
                // here, not `spline_ptr`.
                ix = vtx[pi * 2];
              } else {
                ix = vtx[pi * 2 + 4];
              }

              if (ptX >= ix) windingNumber += dir;
            }
          } while ((sPtr += 2) != sEnd);
        }

      case BLPathCmd.kCubic:
        if (!hasMoveTo || i < 3) return BLHitTest.kInvalid;

        final pi = idx - 1;
        final p0y = vtx[pi * 2 + 1];
        final p1y = vtx[pi * 2 + 3];
        final p2y = vtx[pi * 2 + 5];
        final p3y = vtx[pi * 2 + 7];

        var minY = blMin4(p0y, p1y, p2y, p3y);
        var maxY = blMax4(p0y, p1y, p2y, p3y);

        idx += 3;
        i -= 3;

        if (ptY >= minY && ptY <= maxY) {
          if (isNear(p0y, p1y) && isNear(p1y, p2y) && isNear(p2y, p3y)) {
            x0 = vtx[pi * 2];
            y0 = p0y;
            x1 = vtx[pi * 2 + 6];
            y1 = p3y;
            onLine = true;
            break;
          }

          // Subdivide to a cubic spline at Y-extrema.
          Float64List sBuf = vtx;
          var sPtr = pi;
          var sEnd = splitCubicToSpline(
              CubicSplitOptions.kExtremaY, vtx, pi, splineData, 0);

          if (sEnd == 0) {
            sEnd = idx - 1;
          } else {
            sBuf = splineData;
            sPtr = 0;
          }

          do {
            final s0y = sBuf[sPtr * 2 + 1];
            final s3y = sBuf[sPtr * 2 + 7];
            minY = blMin(s0y, s3y);
            maxY = blMax(s0y, s3y);

            if (ptY >= minY && ptY < maxY) {
              var dir = 0;
              if (s0y < s3y) {
                dir = 1;
              } else if (s0y > s3y) {
                dir = -1;
              }

              // It should be only possible to have zero or one solution.
              double ix;

              cc.init(sBuf, sPtr);

              // { At^3 + Bt^2 + Ct + D } -> { ((At + B)t + C)t + D }
              if (cubicRoots4(ti, 0, cc.ay, cc.by, cc.cy, cc.dy - ptY,
                      BLMathConst.kAfter0, BLMathConst.kBefore1) >=
                  1) {
                ix = ((cc.ax * ti[0] + cc.bx) * ti[0] + cc.cx) * ti[0] + cc.dx;
              } else if (ptY - minY < maxY - ptY) {
                ix = sBuf[sPtr * 2];
              } else {
                ix = sBuf[sPtr * 2 + 6];
              }

              if (ptX >= ix) windingNumber += dir;
            }
          } while ((sPtr += 3) != sEnd);
        }

      case BLPathCmd.kClose:
        if (hasMoveTo) {
          x0 = vtx[(idx - 1) * 2];
          y0 = vtx[(idx - 1) * 2 + 1];
          x1 = startX;
          y1 = startY;

          hasMoveTo = false;
          onLine = true;
          break;
        }

        idx++;
        i--;

      default:
        return BLHitTest.kInvalid;
    }

    if (onLine) {
      windingNumber += _hitTestLine(ptX, ptY, x0, y0, x1, y1);
    }
  } while (i != 0);

  // Close the path.
  if (hasMoveTo) {
    x0 = vtx[(idx - 1) * 2];
    y0 = vtx[(idx - 1) * 2 + 1];
    x1 = startX;
    y1 = startY;

    hasMoveTo = false;
    windingNumber += _hitTestLine(ptX, ptY, x0, y0, x1, y1);
  }

  if (fillRule == BLFillRule.kEvenOdd) windingNumber &= 1;

  return windingNumber != 0 ? BLHitTest.kIn : BLHitTest.kOut;
}

final QuadCoefficients _hitTestQuadCoef = QuadCoefficients();
final CubicCoefficients _hitTestCubicCoef = CubicCoefficients();

/// The `OnLine:` part of `bl_path_hit_test()`: returns the winding number
/// change.
@pragma('vm:prefer-inline')
int _hitTestLine(
    double ptX, double ptY, double x0, double y0, double x1, double y1) {
  final dx = x1 - x0;
  final dy = y1 - y0;

  if (dy > 0.0) {
    if (ptY >= y0 && ptY < y1) {
      final ix = x0 + (ptY - y0) * dx / dy;
      return (ptX >= ix) ? 1 : 0;
    }
  } else if (dy < 0.0) {
    if (ptY >= y1 && ptY < y0) {
      final ix = x0 + (ptY - y0) * dx / dy;
      return (ptX >= ix) ? -1 : 0;
    }
  }
  return 0;
}

// BLPath Iterator
// ===============

/// Path iterator that can iterate over RAW data (`PathIterator`). Commands
/// and vertices share the index: `cmd` is the current index and `end` the
/// end index (both into [cmdData] and, in points, [vtxData]).
final class PathIterator {
  Uint8List cmdData;
  Float64List vtxData;
  int cmd;
  int end;

  PathIterator(this.cmdData, this.vtxData, int start, int n)
      : cmd = start,
        end = start + n;

  /// `PathIterator(const BLPathView& view)`.
  PathIterator.ofView(BLPathView view)
      : cmdData = view.commandData,
        vtxData = view.vertexData,
        cmd = view.offset,
        end = view.offset + view.size;

  bool get atEnd => cmd == end;
  bool get afterEnd => cmd > end;
  bool get beforeEnd => cmd < end;

  int get remainingForward => end - cmd;
  int get remainingBackward => cmd - end;

  /// The command at `cmd[k]`.
  @pragma('vm:prefer-inline')
  int cmdAt(int k) => cmdData[cmd + k];

  /// The x coordinate of `vtx[k]`.
  @pragma('vm:prefer-inline')
  double vtxX(int k) => vtxData[(cmd + k) * 2];

  /// The y coordinate of `vtx[k]`.
  @pragma('vm:prefer-inline')
  double vtxY(int k) => vtxData[(cmd + k) * 2 + 1];

  /// `reset(cmd, vtx, n)` relative to the same data.
  void reset(int start, int n) {
    cmd = start;
    end = start + n;
  }

  void assign(PathIterator other) {
    cmdData = other.cmdData;
    vtxData = other.vtxData;
    cmd = other.cmd;
    end = other.end;
  }

  void reverse() {
    final n = remainingForward - 1;

    end = cmd - 1;
    cmd += n;
  }
}

// BLPath Appender
// ===============

/// Low-level interface that can be used to append vertices & commands to an
/// existing path fast (`PathAppender`). The user must reserve enough space
/// (`begin()` / `ensure()`) and then call `append...()` functions that can
/// only be called when there is enough storage left for that command.
///
/// `cmd` is the index of the next vertex to write (`-1` when the appender
/// is empty, like upstream's `nullptr`) and `end` the capacity.
final class PathAppender {
  Uint8List _cmdData = _emptyCommands;
  Float64List _vtxData = _emptyVertices;

  int cmd = -1;
  int end = 0;

  PathAppender();

  void reset() {
    cmd = -1;
  }

  bool get isEmpty => cmd < 0;

  int get remainingSize => end - cmd;

  int currentIndex(BLPath dst) => cmd;

  /// The command data the appender writes to.
  Uint8List get cmdData => _cmdData;

  /// The vertex data the appender writes to.
  Float64List get vtxData => _vtxData;

  /// `cmd[k].value`.
  @pragma('vm:prefer-inline')
  int cmdAt(int k) => _cmdData[cmd + k];

  /// `cmd[k].value = value`.
  @pragma('vm:prefer-inline')
  void setCmdAt(int k, int value) {
    _cmdData[cmd + k] = value;
  }

  /// `vtx[k].x`.
  @pragma('vm:prefer-inline')
  double vtxX(int k) => _vtxData[(cmd + k) * 2];

  /// `vtx[k].y`.
  @pragma('vm:prefer-inline')
  double vtxY(int k) => _vtxData[(cmd + k) * 2 + 1];

  /// `vtx[k] = (x, y)`.
  @pragma('vm:prefer-inline')
  void setVtx(int k, double x, double y) {
    final i = (cmd + k) * 2;
    _vtxData[i] = x;
    _vtxData[i + 1] = y;
  }

  static final List<int> _index = [0];

  BLResult begin(BLPath dst, int op, int n) {
    final result = blPathModifyOp(dst, op, n, _index);
    if (result != BLResultCode.kSuccess) return result;

    final dstImpl = dst._impl;
    _cmdData = dstImpl.commandData;
    _vtxData = dstImpl.vertexData;
    cmd = _index[0];
    end = dstImpl.capacity;

    assert(remainingSize >= n);
    return BLResultCode.kSuccess;
  }

  BLResult beginAssign(BLPath dst, int n) =>
      begin(dst, BLModifyOp.kAssignGrow, n);

  BLResult beginAppend(BLPath dst, int n) =>
      begin(dst, BLModifyOp.kAppendGrow, n);

  @pragma('vm:prefer-inline')
  BLResult ensure(BLPath dst, int n) {
    if (remainingSize >= n) return BLResultCode.kSuccess;
    return _ensureSlow(dst, n);
  }

  BLResult _ensureSlow(BLPath dst, int n) {
    var dstImpl = dst._impl;

    dstImpl.size = cmd;
    assert(dstImpl.size <= dstImpl.capacity);

    final result = blPathModifyOp(dst, BLModifyOp.kAppendGrow, n, _index);
    if (result != BLResultCode.kSuccess) return result;

    dstImpl = dst._impl;
    _cmdData = dstImpl.commandData;
    _vtxData = dstImpl.vertexData;
    cmd = _index[0];
    end = dstImpl.capacity;

    assert(remainingSize >= n);
    return BLResultCode.kSuccess;
  }

  @pragma('vm:prefer-inline')
  void back([int n = 1]) {
    cmd -= n;
  }

  void sync(BLPath dst) {
    final dstImpl = dst._impl;
    final newSize = cmd;

    assert(!isEmpty);
    assert(newSize <= dstImpl.capacity);

    dstImpl.size = newSize;
  }

  void done(BLPath dst) {
    sync(dst);
    reset();
  }

  @pragma('vm:prefer-inline')
  void moveTo(double x0, double y0) {
    assert(remainingSize >= 1);

    _cmdData[cmd] = BLPathCmd.kMove;
    _vtxData[cmd * 2] = x0;
    _vtxData[cmd * 2 + 1] = y0;

    cmd++;
  }

  @pragma('vm:prefer-inline')
  void lineTo(double x1, double y1) {
    assert(remainingSize >= 1);

    _cmdData[cmd] = BLPathCmd.kOn;
    _vtxData[cmd * 2] = x1;
    _vtxData[cmd * 2 + 1] = y1;

    cmd++;
  }

  @pragma('vm:prefer-inline')
  void quadTo(double x1, double y1, double x2, double y2) {
    assert(remainingSize >= 2);

    final c = cmd;
    _cmdData[c] = BLPathCmd.kQuad;
    _cmdData[c + 1] = BLPathCmd.kOn;
    final v = _vtxData;
    v[c * 2] = x1;
    v[c * 2 + 1] = y1;
    v[c * 2 + 2] = x2;
    v[c * 2 + 3] = y2;

    cmd = c + 2;
  }

  /// `conic_to(p1, p2, w)` - approximated by a cubic (upstream's TODO).
  void conicTo(double x1, double y1, double x2, double y2, double w) {
    assert(remainingSize >= 3);
    final k = 4.0 * w / (3.0 * (1.0 + w));

    final c = cmd;
    _cmdData[c] = BLPathCmd.kCubic;
    _cmdData[c + 1] = BLPathCmd.kCubic;
    _cmdData[c + 2] = BLPathCmd.kOn;

    final v = _vtxData;
    final p0x = v[(c - 1) * 2];
    final p0y = v[(c - 1) * 2 + 1];
    v[c * 2] = p0x + (x1 - p0x) * k;
    v[c * 2 + 1] = p0y + (y1 - p0y) * k;
    v[c * 2 + 2] = x2 + (x1 - x2) * k;
    v[c * 2 + 3] = y2 + (y1 - y2) * k;
    v[c * 2 + 4] = x2;
    v[c * 2 + 5] = y2;

    cmd = c + 3;
  }

  @pragma('vm:prefer-inline')
  void cubicTo(
      double x1, double y1, double x2, double y2, double x3, double y3) {
    assert(remainingSize >= 3);

    final c = cmd;
    _cmdData[c] = BLPathCmd.kCubic;
    _cmdData[c + 1] = BLPathCmd.kCubic;
    _cmdData[c + 2] = BLPathCmd.kOn;
    final v = _vtxData;
    v[c * 2] = x1;
    v[c * 2 + 1] = y1;
    v[c * 2 + 2] = x2;
    v[c * 2 + 3] = y2;
    v[c * 2 + 4] = x3;
    v[c * 2 + 5] = y3;

    cmd = c + 3;
  }

  void arcQuadrantTo(double x1, double y1, double x2, double y2) {
    assert(remainingSize >= 3);

    final c = cmd;
    _cmdData[c] = BLPathCmd.kCubic;
    _cmdData[c + 1] = BLPathCmd.kCubic;
    _cmdData[c + 2] = BLPathCmd.kOn;

    final v = _vtxData;
    final p0x = v[(c - 1) * 2];
    final p0y = v[(c - 1) * 2 + 1];
    v[c * 2] = p0x + (x1 - p0x) * BLMathConst.kKAPPA;
    v[c * 2 + 1] = p0y + (y1 - p0y) * BLMathConst.kKAPPA;
    v[c * 2 + 2] = x2 + (x1 - x2) * BLMathConst.kKAPPA;
    v[c * 2 + 3] = y2 + (y1 - y2) * BLMathConst.kKAPPA;
    v[c * 2 + 4] = x2;
    v[c * 2 + 5] = y2;

    cmd = c + 3;
  }

  @pragma('vm:prefer-inline')
  void addVertex(int cmdValue, double x, double y) {
    assert(remainingSize >= 1);

    _cmdData[cmd] = cmdValue;
    _vtxData[cmd * 2] = x;
    _vtxData[cmd * 2 + 1] = y;

    cmd++;
  }

  void close() {
    assert(remainingSize >= 1);

    _cmdData[cmd] = BLPathCmd.kClose;
    _vtxData[cmd * 2] = double.nan;
    _vtxData[cmd * 2 + 1] = double.nan;

    cmd++;
  }

  void addBox(double x0, double y0, double x1, double y1, int dir) {
    assert(remainingSize >= 5);

    final c = cmd;
    _cmdData[c] = BLPathCmd.kMove;
    _cmdData[c + 1] = BLPathCmd.kOn;
    _cmdData[c + 2] = BLPathCmd.kOn;
    _cmdData[c + 3] = BLPathCmd.kOn;
    _cmdData[c + 4] = BLPathCmd.kClose;

    final v = _vtxData;
    final o = c * 2;
    v[o] = x0;
    v[o + 1] = y0;
    v[o + 2] = x1;
    v[o + 3] = y0;
    v[o + 4] = x1;
    v[o + 5] = y1;
    v[o + 6] = x0;
    v[o + 7] = y1;
    v[o + 8] = double.nan;
    v[o + 9] = double.nan;

    if (dir != BLGeometryDirection.kCW) {
      v[o + 2] = x0;
      v[o + 3] = y1;
      v[o + 6] = x1;
      v[o + 7] = y0;
    }

    cmd = c + 5;
  }

  void addBoxCW(double x0, double y0, double x1, double y1) {
    addBox(x0, y0, x1, y1, BLGeometryDirection.kCW);
  }

  void addBoxCCW(double x0, double y0, double x1, double y1) {
    addBox(x0, y0, x1, y1, BLGeometryDirection.kCCW);
  }
}
