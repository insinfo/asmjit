// Port of blend2d/raster/edgebuilder_p.h: `EdgeBuilder<int>` - converts
// polygons, paths and stroked paths (already in fixed point through the
// transform) into monotonic edge vectors stored in an [EdgeStorage],
// clipping them to the clip box (lines are clipped analytically, curves are
// flattened and clipped by subdivision; parts outside of the left/right
// clip borders are accumulated into vertical border lines).
//
// Templates: upstream's `EdgeSource*<Transform>` and `FlattenMono*` are
// template parameters; here they are classes behind small interfaces
// ([EdgeSource], [FlattenMonoCurve]). C++ `BLPoint&` out-parameters of the
// sources are replaced by the [EdgeSource] point registers (`x1`/`y1`,
// `x2`/`y2`, `x3`/`y3`), and `goto`s by explicit state machines that follow
// upstream's labels.
import 'dart:typed_data';

import '../core/geometry.dart';
import '../core/matrix.dart';
import '../core/path.dart';
import '../core/result.dart';
import '../geometry/bezier.dart';
import 'edgestorage.dart';
import '../support/math.dart';

const int _kIntMax = 0x7FFFFFFF;
const int _kIntMin = -0x80000000;

/// `ClipShift`.
abstract final class ClipShift {
  static const int kX0 = 0;
  static const int kY0 = 1;
  static const int kX1 = 2;
  static const int kY1 = 3;
}

/// `ClipFlags`.
abstract final class ClipFlags {
  static const int kNone = 0;
  static const int kX0 = 1 << ClipShift.kX0;
  static const int kY0 = 1 << ClipShift.kY0;
  static const int kX1 = 1 << ClipShift.kX1;
  static const int kY1 = 1 << ClipShift.kY1;

  static const int kX0X1 = kX0 | kX1;
  static const int kY0Y1 = kY0 | kY1;

  static const int kX0Y0 = kX0 | kY0;
  static const int kX1Y0 = kX1 | kY0;

  static const int kX0Y1 = kX0 | kY1;
  static const int kX1Y1 = kX1 | kY1;
}

/// `bl_clip_calc_x0_flags(pt, box)`.
@pragma('vm:prefer-inline')
int blClipCalcX0Flags(double x, BLBox box) => x >= box.x0 ? 0 : ClipFlags.kX0;

/// `bl_clip_calc_x1_flags(pt, box)`.
@pragma('vm:prefer-inline')
int blClipCalcX1Flags(double x, BLBox box) => x <= box.x1 ? 0 : ClipFlags.kX1;

/// `bl_clip_calc_y0_flags(pt, box)`.
@pragma('vm:prefer-inline')
int blClipCalcY0Flags(double y, BLBox box) => y >= box.y0 ? 0 : ClipFlags.kY0;

/// `bl_clip_calc_y1_flags(pt, box)`.
@pragma('vm:prefer-inline')
int blClipCalcY1Flags(double y, BLBox box) => y <= box.y1 ? 0 : ClipFlags.kY1;

/// `bl_clip_calc_x_flags(pt, box)`.
@pragma('vm:prefer-inline')
int blClipCalcXFlags(double x, BLBox box) =>
    blClipCalcX0Flags(x, box) | blClipCalcX1Flags(x, box);

/// `bl_clip_calc_y_flags(pt, box)`.
@pragma('vm:prefer-inline')
int blClipCalcYFlags(double y, BLBox box) =>
    blClipCalcY0Flags(y, box) | blClipCalcY1Flags(y, box);

/// `bl_clip_calc_xy_flags(pt, box)`.
@pragma('vm:prefer-inline')
int blClipCalcXYFlags(double x, double y, BLBox box) =>
    blClipCalcXFlags(x, box) | blClipCalcYFlags(y, box);

@pragma('vm:prefer-inline')
double _min(double a, double b) => b < a ? b : a;

@pragma('vm:prefer-inline')
double _max(double a, double b) => a < b ? b : a;

@pragma('vm:prefer-inline')
double _clamp(double a, double b, double c) => _min(c, _max(b, a));

@pragma('vm:prefer-inline')
double _abs(double a) => a < 0.0 ? -a : a;

@pragma('vm:prefer-inline')
int _minI(int a, int b) => b < a ? b : a;

@pragma('vm:prefer-inline')
int _maxI(int a, int b) => a < b ? b : a;

// bl::RasterEngine - Edge Transformations
// =======================================

/// Edge transformation kind (`EdgeTransformNone`, `EdgeTransformScale`,
/// `EdgeTransformAffine`).
abstract final class EdgeTransformKind {
  static const int kNone = 0;
  static const int kScale = 1;
  static const int kAffine = 2;
}

// bl::RasterEngine - Edge Source Data
// ===================================

/// Edge source (the `Source` template parameter of the edge builder).
///
/// The `BLPoint&` outputs of upstream's sources are written to the point
/// registers: `begin()` and `next_line_to()` write [x1]/[y1],
/// `next_quad_to()` / `next_conic_to()` write [x1]..[y2] and
/// `next_cubic_to()` writes [x1]..[y3].
abstract base class EdgeSource {
  double x1 = 0.0;
  double y1 = 0.0;
  double x2 = 0.0;
  double y2 = 0.0;
  double x3 = 0.0;
  double y3 = 0.0;

  // Transform (`Transform _transform`).
  int _kind = EdgeTransformKind.kNone;
  double _m00 = 1.0;
  double _m01 = 0.0;
  double _m10 = 0.0;
  double _m11 = 1.0;
  double _m20 = 0.0;
  double _m21 = 0.0;

  /// Sets `EdgeTransformNone`.
  void setTransformNone() {
    _kind = EdgeTransformKind.kNone;
  }

  /// Sets `EdgeTransformScale(transform)` (uses m00, m11, m20, m21).
  void setTransformScale(BLMatrix2D transform) {
    _kind = EdgeTransformKind.kScale;
    _m00 = transform.m00;
    _m11 = transform.m11;
    _m20 = transform.m20;
    _m21 = transform.m21;
  }

  /// Sets `EdgeTransformAffine(transform)`.
  void setTransformAffine(BLMatrix2D transform) {
    _kind = EdgeTransformKind.kAffine;
    _m00 = transform.m00;
    _m01 = transform.m01;
    _m10 = transform.m10;
    _m11 = transform.m11;
    _m20 = transform.m20;
    _m21 = transform.m21;
  }

  /// X of `_transform.apply(dst, BLPoint(x, y))`.
  @pragma('vm:prefer-inline')
  double _tx(double x, double y) {
    switch (_kind) {
      case EdgeTransformKind.kScale:
        return x * _m00 + _m20;
      case EdgeTransformKind.kAffine:
        return x * _m00 + y * _m10 + _m20;
      default:
        return x;
    }
  }

  /// Y of `_transform.apply(dst, BLPoint(x, y))`.
  @pragma('vm:prefer-inline')
  double _ty(double x, double y) {
    switch (_kind) {
      case EdgeTransformKind.kScale:
        return y * _m11 + _m21;
      case EdgeTransformKind.kAffine:
        return x * _m01 + y * _m11 + _m21;
      default:
        return y;
    }
  }

  /// `begin(initial)` (writes [x1]/[y1]).
  bool begin();

  /// `before_next_begin()`.
  void beforeNextBegin() {}

  /// `is_close()`.
  bool isClose();

  /// `is_line_to()`.
  bool isLineTo();

  /// `is_quad_to()`.
  bool isQuadTo();

  /// `is_cubic_to()`.
  bool isCubicTo();

  /// `is_conic_to()`.
  bool isConicTo();

  /// `next_line_to(pt1)`.
  void nextLineTo();

  /// `maybe_next_line_to(pt1)`.
  bool maybeNextLineTo();

  /// `next_quad_to(pt1, pt2)`.
  void nextQuadTo();

  /// `maybe_next_quad_to(pt1, pt2)`.
  bool maybeNextQuadTo();

  /// `next_cubic_to(pt1, pt2, pt3)`.
  void nextCubicTo();

  /// `maybe_next_cubic_to(pt1, pt2, pt3)`.
  bool maybeNextCubicTo();

  /// `next_conic_to(pt1, pt2)`.
  void nextConicTo();

  /// `maybe_next_conic_to(pt1, pt2)`.
  bool maybeNextConicTo();
}

/// `EdgeSourcePoly<BLPoint, Transform>`: a polygon given as interleaved
/// double coordinates (`[x0, y0, x1, y1, ...]`).
final class EdgeSourcePoly extends EdgeSource {
  Float64List _src = Float64List(0);
  int _srcPtr = 0;
  int _srcEnd = 0;

  EdgeSourcePoly();

  /// `reset(src_ptr, count)`: [count] points at point index [offset].
  void reset(Float64List src, int offset, int count) {
    _src = src;
    _srcPtr = offset * 2;
    _srcEnd = (offset + count) * 2;
  }

  @override
  bool begin() {
    if (_srcPtr == _srcEnd) return false;

    final x = _src[_srcPtr], y = _src[_srcPtr + 1];
    x1 = _tx(x, y);
    y1 = _ty(x, y);
    _srcPtr += 2;
    return true;
  }

  @override
  bool isClose() => false;

  @override
  bool isLineTo() => _srcPtr != _srcEnd;

  @override
  bool isQuadTo() => false;

  @override
  bool isCubicTo() => false;

  @override
  bool isConicTo() => false;

  @override
  void nextLineTo() {
    final x = _src[_srcPtr], y = _src[_srcPtr + 1];
    x1 = _tx(x, y);
    y1 = _ty(x, y);
    _srcPtr += 2;
  }

  @override
  bool maybeNextLineTo() {
    if (_srcPtr == _srcEnd) return false;

    nextLineTo();
    return true;
  }

  @override
  void nextQuadTo() {}

  @override
  bool maybeNextQuadTo() => false;

  @override
  void nextCubicTo() {}

  @override
  bool maybeNextCubicTo() => false;

  @override
  void nextConicTo() {}

  @override
  bool maybeNextConicTo() => false;
}

/// `EdgeSourcePoly<BLPointI, Transform>`: a polygon given as interleaved
/// int coordinates (`[x0, y0, x1, y1, ...]`).
final class EdgeSourcePolyI extends EdgeSource {
  Int32List _src = Int32List(0);
  int _srcPtr = 0;
  int _srcEnd = 0;

  EdgeSourcePolyI();

  /// `reset(src_ptr, count)`: [count] points at point index [offset].
  void reset(Int32List src, int offset, int count) {
    _src = src;
    _srcPtr = offset * 2;
    _srcEnd = (offset + count) * 2;
  }

  @override
  bool begin() {
    if (_srcPtr == _srcEnd) return false;

    final x = _src[_srcPtr].toDouble(), y = _src[_srcPtr + 1].toDouble();
    x1 = _tx(x, y);
    y1 = _ty(x, y);
    _srcPtr += 2;
    return true;
  }

  @override
  bool isClose() => false;

  @override
  bool isLineTo() => _srcPtr != _srcEnd;

  @override
  bool isQuadTo() => false;

  @override
  bool isCubicTo() => false;

  @override
  bool isConicTo() => false;

  @override
  void nextLineTo() {
    final x = _src[_srcPtr].toDouble(), y = _src[_srcPtr + 1].toDouble();
    x1 = _tx(x, y);
    y1 = _ty(x, y);
    _srcPtr += 2;
  }

  @override
  bool maybeNextLineTo() {
    if (_srcPtr == _srcEnd) return false;

    nextLineTo();
    return true;
  }

  @override
  void nextQuadTo() {}

  @override
  bool maybeNextQuadTo() => false;

  @override
  void nextCubicTo() {}

  @override
  bool maybeNextCubicTo() => false;

  @override
  void nextConicTo() {}

  @override
  bool maybeNextConicTo() => false;
}

/// `EdgeSourcePath<Transform>`: path data (commands + interleaved vertices).
final class EdgeSourcePath extends EdgeSource {
  Float64List _vtx = Float64List(0);
  Uint8List _cmd = Uint8List(0);

  // `_vtx_ptr` is a point index (`_vtx[_vtxPtr * 2]`), the command pointers
  // are indexes into `_cmd`.
  int _vtxPtr = 0;
  int _cmdPtr = 0;
  int _cmdEnd = 0;
  int _cmdEndMinus2 = 0;

  EdgeSourcePath();

  /// `reset(vtx_data, cmd_data, count)`: [count] commands at [offset].
  void reset(Float64List vtxData, Uint8List cmdData, int offset, int count) {
    _vtx = vtxData;
    _cmd = cmdData;
    _vtxPtr = offset;
    _cmdPtr = offset;
    _cmdEnd = offset + count;
    _cmdEndMinus2 = _cmdEnd - 2;
  }

  /// `reset(view)`.
  void resetView(BLPathView view) {
    reset(view.vertexData, view.commandData, view.offset, view.size);
  }

  @override
  bool begin() {
    for (;;) {
      if (_cmdPtr == _cmdEnd) return false;

      final cmd = _cmd[_cmdPtr];
      _cmdPtr++;
      _vtxPtr++;

      if (cmd != BLPathCmd.kMove) continue;

      final i = (_vtxPtr - 1) * 2;
      final x = _vtx[i], y = _vtx[i + 1];
      x1 = _tx(x, y);
      y1 = _ty(x, y);
      return true;
    }
  }

  @override
  bool isClose() => _cmdPtr != _cmdEnd && _cmd[_cmdPtr] == BLPathCmd.kClose;

  @override
  bool isLineTo() => _cmdPtr != _cmdEnd && _cmd[_cmdPtr] == BLPathCmd.kOn;

  @override
  bool isQuadTo() =>
      _cmdPtr <= _cmdEndMinus2 && _cmd[_cmdPtr] == BLPathCmd.kQuad;

  @override
  bool isConicTo() =>
      _cmdPtr < _cmdEndMinus2 && _cmd[_cmdPtr] == BLPathCmd.kConic;

  @override
  bool isCubicTo() =>
      _cmdPtr < _cmdEndMinus2 && _cmd[_cmdPtr] == BLPathCmd.kCubic;

  @override
  void nextLineTo() {
    final i = _vtxPtr * 2;
    final x = _vtx[i], y = _vtx[i + 1];
    x1 = _tx(x, y);
    y1 = _ty(x, y);
    _cmdPtr++;
    _vtxPtr++;
  }

  @override
  bool maybeNextLineTo() {
    if (!isLineTo()) return false;

    nextLineTo();
    return true;
  }

  @override
  void nextQuadTo() {
    final i = _vtxPtr * 2;
    final v = _vtx;
    final ax = v[i], ay = v[i + 1];
    final bx = v[i + 2], by = v[i + 3];
    x1 = _tx(ax, ay);
    y1 = _ty(ax, ay);
    x2 = _tx(bx, by);
    y2 = _ty(bx, by);
    _cmdPtr += 2;
    _vtxPtr += 2;
  }

  @override
  bool maybeNextQuadTo() {
    if (!isQuadTo()) return false;

    nextQuadTo();
    return true;
  }

  @override
  void nextCubicTo() {
    final i = _vtxPtr * 2;
    final v = _vtx;
    final ax = v[i], ay = v[i + 1];
    final bx = v[i + 2], by = v[i + 3];
    final cx = v[i + 4], cy = v[i + 5];
    x1 = _tx(ax, ay);
    y1 = _ty(ax, ay);
    x2 = _tx(bx, by);
    y2 = _ty(bx, by);
    x3 = _tx(cx, cy);
    y3 = _ty(cx, cy);
    _cmdPtr += 3;
    _vtxPtr += 3;
  }

  @override
  bool maybeNextCubicTo() {
    if (!isCubicTo()) return false;

    nextCubicTo();
    return true;
  }

  @override
  void nextConicTo() {
    final i = _vtxPtr * 2;
    final v = _vtx;
    final ax = v[i], ay = v[i + 1];
    final bx = v[i + 4], by = v[i + 5];
    x1 = _tx(ax, ay);
    y1 = _ty(ax, ay);
    x2 = _tx(bx, by);
    y2 = _ty(bx, by);
    // NOTE: Faithful to upstream - advances by 2 although a conic takes 3
    // commands (control point, weight, end point).
    _cmdPtr += 2;
    _vtxPtr += 2;
  }

  @override
  bool maybeNextConicTo() {
    if (!isConicTo()) return false;

    nextConicTo();
    return true;
  }
}

/// `EdgeSourceReversePathFromStrokeSink<Transform>`: iterates a path
/// produced by the stroker backwards (stroke sink never produces invalid
/// paths, thus this path will only have a single figure and it doesn't
/// have to be validated).
final class EdgeSourceReversePathFromStrokeSink extends EdgeSource {
  Float64List _vtx = Float64List(0);
  Uint8List _cmd = Uint8List(0);

  int _vtxPtr = 0;
  int _cmdPtr = 0;
  int _cmdStart = 0;
  bool _mustClose = false;

  EdgeSourceReversePathFromStrokeSink();

  /// `reset(vtx_data, cmd_data, count)`: [count] commands at [offset].
  void reset(Float64List vtxData, Uint8List cmdData, int offset, int count) {
    _vtx = vtxData;
    _cmd = cmdData;
    _vtxPtr = offset + count;
    _cmdPtr = offset + count;
    _cmdStart = offset;
    _mustClose = count > 0 && _cmd[_cmdPtr - 1] == BLPathCmd.kClose;

    final c = _mustClose ? 1 : 0;
    _cmdPtr -= c;
    _vtxPtr -= c;
  }

  /// `reset(view)`.
  void resetView(BLPathView view) {
    reset(view.vertexData, view.commandData, view.offset, view.size);
  }

  @override
  bool begin() {
    if (_cmdPtr == _cmdStart) return false;

    // The only check we do - if the path doesn't end with on-point, we
    // won't process the path.
    final cmd = _cmd[_cmdPtr - 1];
    if (cmd != BLPathCmd.kOn) return false;

    _cmdPtr--;
    _vtxPtr--;
    final i = _vtxPtr * 2;
    final x = _vtx[i], y = _vtx[i + 1];
    x1 = _tx(x, y);
    y1 = _ty(x, y);
    return true;
  }

  /// `must_close()`.
  bool get mustClose => _mustClose;

  @override
  bool isClose() => false;

  @override
  bool isLineTo() => _cmdPtr != _cmdStart && _cmd[_cmdPtr - 1] <= BLPathCmd.kOn;

  @override
  bool isQuadTo() =>
      _cmdPtr != _cmdStart && _cmd[_cmdPtr - 1] == BLPathCmd.kQuad;

  @override
  bool isCubicTo() =>
      _cmdPtr != _cmdStart && _cmd[_cmdPtr - 1] == BLPathCmd.kCubic;

  @override
  bool isConicTo() =>
      _cmdPtr != _cmdStart && _cmd[_cmdPtr - 1] == BLPathCmd.kConic;

  @override
  void nextLineTo() {
    _cmdPtr--;
    _vtxPtr--;
    final i = _vtxPtr * 2;
    final x = _vtx[i], y = _vtx[i + 1];
    x1 = _tx(x, y);
    y1 = _ty(x, y);
  }

  @override
  bool maybeNextLineTo() {
    if (!isLineTo()) return false;

    nextLineTo();
    return true;
  }

  @override
  void nextQuadTo() {
    _cmdPtr -= 2;
    _vtxPtr -= 2;
    final i = _vtxPtr * 2;
    final v = _vtx;
    final ax = v[i + 2], ay = v[i + 3];
    final bx = v[i], by = v[i + 1];
    x1 = _tx(ax, ay);
    y1 = _ty(ax, ay);
    x2 = _tx(bx, by);
    y2 = _ty(bx, by);
  }

  @override
  bool maybeNextQuadTo() {
    if (!isQuadTo()) return false;

    nextQuadTo();
    return true;
  }

  @override
  void nextCubicTo() {
    _cmdPtr -= 3;
    _vtxPtr -= 3;
    final i = _vtxPtr * 2;
    final v = _vtx;
    final ax = v[i + 4], ay = v[i + 5];
    final bx = v[i + 2], by = v[i + 3];
    final cx = v[i], cy = v[i + 1];
    x1 = _tx(ax, ay);
    y1 = _ty(ax, ay);
    x2 = _tx(bx, by);
    y2 = _ty(bx, by);
    x3 = _tx(cx, cy);
    y3 = _ty(cx, cy);
  }

  @override
  bool maybeNextCubicTo() {
    if (!isCubicTo()) return false;

    nextCubicTo();
    return true;
  }

  @override
  void nextConicTo() {
    _cmdPtr -= 2;
    _vtxPtr -= 2;
    final i = _vtxPtr * 2;
    final v = _vtx;
    final ax = v[i + 4], ay = v[i + 5];
    final bx = v[i], by = v[i + 1];
    x1 = _tx(ax, ay);
    y1 = _ty(ax, ay);
    x2 = _tx(bx, by);
    y2 = _ty(bx, by);
  }

  @override
  bool maybeNextConicTo() {
    if (!isConicTo()) return false;

    nextConicTo();
    return true;
  }
}

// bl::RasterEngine - Edge Flattening
// ==================================

/// Base data (mostly stack) used by `FlattenMonoQuad` and
/// `FlattenMonoCubic` (`FlattenMonoData`): interleaved point coordinates.
abstract final class FlattenMonoData {
  static const int kRecursionLimit = 32;

  static const int kStackSizeQuad = kRecursionLimit * 3;
  static const int kStackSizeCubic = kRecursionLimit * 4;
  static const int kStackSizeTotal = kStackSizeCubic;
}

/// The interface of the monotonic curve flatteners (the `MonoCurveT`
/// template parameter of `flatten_*_mono_curve()`).
///
/// Upstream's `SplitStep` (a local of the flattening loop that is filled by
/// `is_flat()` / `split()` and consumed by `push()` /
/// `discard_and_advance()`) is held by the flattener itself.
abstract base class FlattenMonoCurve {
  /// `_flatten_data._stack` (interleaved coordinates).
  final Float64List _stack;

  /// `_tolerance_sq`.
  double _toleranceSq = 0.0;

  /// `_stack_ptr` (index into [_stack], in doubles).
  int _stackPtr = 0;

  /// `SplitStep::value`.
  double stepValue = 0.0;

  /// `SplitStep::limit`.
  double stepLimit = 0.0;

  FlattenMonoCurve(this._stack);

  /// `first().x`.
  double get firstX;

  /// `first().y`.
  double get firstY;

  /// `last().x`.
  double get lastX;

  /// `last().y`.
  double get lastY;

  /// `step.mid_point().x`.
  double get midPointX;

  /// `step.mid_point().y`.
  double get midPointY;

  /// `step.is_finite()`.
  bool get stepIsFinite => stepValue.isFinite;

  /// `begin(src, sign_bit)` (`src` is the point index [si] into [src]).
  void begin(Float64List src, int si, int signBit);

  /// `can_pop()`.
  @pragma('vm:prefer-inline')
  bool canPop() => _stackPtr != 0;

  /// `can_push()`.
  bool canPush();

  /// `is_left_to_right()`.
  @pragma('vm:prefer-inline')
  bool isLeftToRight() => firstX < lastX;

  /// `bound_left_to_right()`.
  void boundLeftToRight();

  /// `bound_right_to_left()`.
  void boundRightToLeft();

  /// `is_flat(step)`.
  bool isFlat();

  /// `split(step)`.
  void split();

  /// `push(step)`.
  void push();

  /// `discard_and_advance(step)`.
  void discardAndAdvance();

  /// `pop()`.
  void pop();
}

/// Helper to flatten a monotonic quad curve (`FlattenMonoQuad`).
base class FlattenMonoQuad extends FlattenMonoCurve {
  double _p0x = 0.0, _p0y = 0.0;
  double _p1x = 0.0, _p1y = 0.0;
  double _p2x = 0.0, _p2y = 0.0;

  // SplitStep.
  double _p01x = 0.0, _p01y = 0.0;
  double _p12x = 0.0, _p12y = 0.0;
  double _p012x = 0.0, _p012y = 0.0;

  /// `FlattenMonoQuad(flatten_data, tolerance_sq)`.
  FlattenMonoQuad(super.stack, double toleranceSq) {
    _toleranceSq = toleranceSq;
  }

  @override
  void begin(Float64List src, int si, int signBit) {
    _stackPtr = 0;

    final i = si * 2;
    if (signBit == 0) {
      _p0x = src[i + 0];
      _p0y = src[i + 1];
      _p1x = src[i + 2];
      _p1y = src[i + 3];
      _p2x = src[i + 4];
      _p2y = src[i + 5];
    } else {
      _p0x = src[i + 4];
      _p0y = src[i + 5];
      _p1x = src[i + 2];
      _p1y = src[i + 3];
      _p2x = src[i + 0];
      _p2y = src[i + 1];
    }
  }

  @override
  double get firstX => _p0x;

  @override
  double get firstY => _p0y;

  @override
  double get lastX => _p2x;

  @override
  double get lastY => _p2y;

  @override
  double get midPointX => _p012x;

  @override
  double get midPointY => _p012y;

  @override
  bool canPush() => _stackPtr != FlattenMonoData.kStackSizeQuad * 2;

  // Caused by floating point inaccuracy, we must bound the control point as
  // we really need monotonic curve that would never outbound the boundary
  // defined by its start/end points.
  @override
  void boundLeftToRight() {
    _p1x = _clamp(_p1x, _p0x, _p2x);
    _p1y = _clamp(_p1y, _p0y, _p2y);
  }

  @override
  void boundRightToLeft() {
    _p1x = _clamp(_p1x, _p2x, _p0x);
    _p1y = _clamp(_p1y, _p0y, _p2y);
  }

  @override
  bool isFlat() {
    final v1x = _p1x - _p0x, v1y = _p1y - _p0y;
    final v2x = _p2x - _p0x, v2y = _p2y - _p0y;

    // Geometry::cross(v2, v1) and Geometry::magnitude_squared(v2).
    final d = v2x * v1y - v2y * v1x;
    final lenSq = v2x * v2x + v2y * v2y;

    stepValue = d * d;
    stepLimit = _toleranceSq * lenSq;

    return stepValue <= stepLimit;
  }

  @override
  void split() {
    _p01x = (_p0x + _p1x) * 0.5;
    _p01y = (_p0y + _p1y) * 0.5;
    _p12x = (_p1x + _p2x) * 0.5;
    _p12y = (_p1y + _p2y) * 0.5;
    _p012x = (_p01x + _p12x) * 0.5;
    _p012y = (_p01y + _p12y) * 0.5;
  }

  @override
  void push() {
    // Must be checked before calling `push()`.
    assert(canPush());

    final s = _stack;
    final i = _stackPtr;
    s[i + 0] = _p012x;
    s[i + 1] = _p012y;
    s[i + 2] = _p12x;
    s[i + 3] = _p12y;
    s[i + 4] = _p2x;
    s[i + 5] = _p2y;
    _stackPtr = i + 6;

    _p1x = _p01x;
    _p1y = _p01y;
    _p2x = _p012x;
    _p2y = _p012y;
  }

  @override
  void discardAndAdvance() {
    _p0x = _p012x;
    _p0y = _p012y;
    _p1x = _p12x;
    _p1y = _p12y;
  }

  @override
  void pop() {
    final s = _stack;
    final i = _stackPtr - 6;
    _stackPtr = i;
    _p0x = s[i + 0];
    _p0y = s[i + 1];
    _p1x = s[i + 2];
    _p1y = s[i + 3];
    _p2x = s[i + 4];
    _p2y = s[i + 5];
  }
}

/// Helper to flatten a monotonic conic curve (`FlattenMonoConic`) - its
/// upstream implementation is identical to `FlattenMonoQuad` (the weight
/// is not used).
typedef FlattenMonoConic = FlattenMonoQuad;

/// Helper to flatten a monotonic cubic curve (`FlattenMonoCubic`).
final class FlattenMonoCubic extends FlattenMonoCurve {
  double _p0x = 0.0, _p0y = 0.0;
  double _p1x = 0.0, _p1y = 0.0;
  double _p2x = 0.0, _p2y = 0.0;
  double _p3x = 0.0, _p3y = 0.0;

  // SplitStep.
  double _p01x = 0.0, _p01y = 0.0;
  double _p12x = 0.0, _p12y = 0.0;
  double _p23x = 0.0, _p23y = 0.0;
  double _p012x = 0.0, _p012y = 0.0;
  double _p123x = 0.0, _p123y = 0.0;
  double _p0123x = 0.0, _p0123y = 0.0;

  /// `FlattenMonoCubic(flatten_data, tolerance_sq)`.
  FlattenMonoCubic(super.stack, double toleranceSq) {
    _toleranceSq = toleranceSq;
  }

  @override
  void begin(Float64List src, int si, int signBit) {
    _stackPtr = 0;

    final i = si * 2;
    if (signBit == 0) {
      _p0x = src[i + 0];
      _p0y = src[i + 1];
      _p1x = src[i + 2];
      _p1y = src[i + 3];
      _p2x = src[i + 4];
      _p2y = src[i + 5];
      _p3x = src[i + 6];
      _p3y = src[i + 7];
    } else {
      _p0x = src[i + 6];
      _p0y = src[i + 7];
      _p1x = src[i + 4];
      _p1y = src[i + 5];
      _p2x = src[i + 2];
      _p2y = src[i + 3];
      _p3x = src[i + 0];
      _p3y = src[i + 1];
    }
  }

  @override
  double get firstX => _p0x;

  @override
  double get firstY => _p0y;

  @override
  double get lastX => _p3x;

  @override
  double get lastY => _p3y;

  @override
  double get midPointX => _p0123x;

  @override
  double get midPointY => _p0123y;

  @override
  bool canPush() => _stackPtr != FlattenMonoData.kStackSizeCubic * 2;

  // Caused by floating point inaccuracy, we must bound the control point as
  // we really need monotonic curve that would never outbound the boundary
  // defined by its start/end points.
  @override
  void boundLeftToRight() {
    _p1x = _clamp(_p1x, _p0x, _p3x);
    _p1y = _clamp(_p1y, _p0y, _p3y);
    _p2x = _clamp(_p2x, _p0x, _p3x);
    _p2y = _clamp(_p2y, _p0y, _p3y);
  }

  @override
  void boundRightToLeft() {
    _p1x = _clamp(_p1x, _p3x, _p0x);
    _p1y = _clamp(_p1y, _p0y, _p3y);
    _p2x = _clamp(_p2x, _p3x, _p0x);
    _p2y = _clamp(_p2y, _p0y, _p3y);
  }

  @override
  bool isFlat() {
    final vx = _p3x - _p0x, vy = _p3y - _p0y;

    // Math::square(Geometry::cross(v, p1 - p0)), ...
    final c1 = vx * (_p1y - _p0y) - vy * (_p1x - _p0x);
    final c2 = vx * (_p2y - _p0y) - vy * (_p2x - _p0x);
    final d1Sq = c1 * c1;
    final d2Sq = c2 * c2;
    final lenSq = vx * vx + vy * vy;

    stepValue = _max(d1Sq, d2Sq);
    stepLimit = _toleranceSq * lenSq;

    return stepValue <= stepLimit;
  }

  @override
  void split() {
    _p01x = (_p0x + _p1x) * 0.5;
    _p01y = (_p0y + _p1y) * 0.5;
    _p12x = (_p1x + _p2x) * 0.5;
    _p12y = (_p1y + _p2y) * 0.5;
    _p23x = (_p2x + _p3x) * 0.5;
    _p23y = (_p2y + _p3y) * 0.5;
    _p012x = (_p01x + _p12x) * 0.5;
    _p012y = (_p01y + _p12y) * 0.5;
    _p123x = (_p12x + _p23x) * 0.5;
    _p123y = (_p12y + _p23y) * 0.5;
    _p0123x = (_p012x + _p123x) * 0.5;
    _p0123y = (_p012y + _p123y) * 0.5;
  }

  @override
  void push() {
    // Must be checked before calling `push()`.
    assert(canPush());

    final s = _stack;
    final i = _stackPtr;
    s[i + 0] = _p0123x;
    s[i + 1] = _p0123y;
    s[i + 2] = _p123x;
    s[i + 3] = _p123y;
    s[i + 4] = _p23x;
    s[i + 5] = _p23y;
    s[i + 6] = _p3x;
    s[i + 7] = _p3y;
    _stackPtr = i + 8;

    _p1x = _p01x;
    _p1y = _p01y;
    _p2x = _p012x;
    _p2y = _p012y;
    _p3x = _p0123x;
    _p3y = _p0123y;
  }

  @override
  void discardAndAdvance() {
    _p0x = _p0123x;
    _p0y = _p0123y;
    _p1x = _p123x;
    _p1y = _p123y;
    _p2x = _p23x;
    _p2y = _p23y;
  }

  @override
  void pop() {
    final s = _stack;
    final i = _stackPtr - 8;
    _stackPtr = i;
    _p0x = s[i + 0];
    _p0y = s[i + 1];
    _p1x = s[i + 2];
    _p1y = s[i + 3];
    _p2x = s[i + 4];
    _p2y = s[i + 5];
    _p3x = s[i + 6];
    _p3y = s[i + 7];
  }
}

// bl::RasterEngine - Edge Builder
// ===============================

/// `EdgeBuilder<int>::Appender`: appends the flattened monotonic curve
/// (descending vertices) to the builder.
final class EdgeAppender {
  final EdgeBuilder _builder;
  int _signBit;

  EdgeAppender(this._builder, [this._signBit = 0]);

  /// `sign_bit()`.
  int get signBit => _signBit;

  /// `set_sign_bit(sign_bit)`.
  @pragma('vm:prefer-inline')
  void setSignBit(int signBit) {
    _signBit = signBit;
  }

  /// `open_at(x, y)`.
  @pragma('vm:prefer-inline')
  BLResult openAt(double x, double y) {
    final fx = Math.truncToInt(x);
    final fy = Math.truncToInt(y);

    _builder.descendingOpen();
    _builder.descendingAddUnsafe(fx, fy);

    return BLResultCode.kSuccess;
  }

  /// `add_line(x, y)`.
  @pragma('vm:prefer-inline')
  BLResult addLine(double x, double y) {
    final fx = Math.truncToInt(x);
    final fy = Math.truncToInt(y);

    return _builder.descendingAddChecked(fx, fy, _signBit);
  }

  /// `close()`.
  BLResult close() {
    final b = _builder;
    final mem = b._mem;
    final fy0 = mem[b.descendingFirst() + 1];
    final fy1 = mem[b.descendingLast() + 1];

    // Rare but happens, degenerated h-lines make no contribution.
    if (fy0 == fy1) {
      b.descendingCancel();
    } else {
      b._bboxY0 = _minI(b._bboxY0, fy0);
      b._bboxY1 = _maxI(b._bboxY1, fy1);
      b.descendingClose(_signBit);
    }

    return BLResultCode.kSuccess;
  }
}

// Labels of `line_to()`.
const int _kLineTop = 0;
const int _kLineUnclippedLoop = 1;
const int _kDescendingLineBegin = 2;
const int _kDescendingLineLoopA = 3;
const int _kDescendingLineLoopB = 4;
const int _kAscendingLineBegin = 5;
const int _kAscendingLineLoopA = 6;
const int _kAscendingLineLoopB = 7;
const int _kBeforeClipEndPoint = 8;
const int _kRestartClipLoop = 9;
const int _kClipEndPoint = 10;
const int _kLineContinue = 11;

// Labels of `flatten_unsafe_mono_curve()`.
const int _kFlatDone = 0;
const int _kLeftToRightBeforeX0Clip = 1;
const int _kLeftToRightBeforeX0Pop = 2;
const int _kLeftToRightAddLine = 3;
const int _kRightToLeftAfterX1Clip = 4;
const int _kRightToLeftAfterX1Pop = 5;
const int _kRightToLeftAddLine = 6;
const int _kFlatLoopTop = 7;

/// Edge builder (`EdgeBuilder<int>`).
final class EdgeBuilder {
  /// `kEdgeOffset` (bytes): offset of `pts` in `EdgeVector<int>`.
  static const int kEdgeOffset = EdgeVector.kSizeOf - EdgeVector.kPointSizeOf;

  /// `kMinEdgeSize` (bytes).
  static const int kMinEdgeSize = EdgeVector.kSizeOf + EdgeVector.kPointSizeOf;

  static const int _kEdgeOffsetW = kEdgeOffset >> 2;

  // Edge Storage
  // ------------

  /// Arena memory used to allocate EdgeVector[].
  final EdgeArena _arena;

  /// Edge storage the builder adds edges to.
  final EdgeStorage _storage;

  /// ClipBox already scaled to fixed-point in `double` precision.
  final BLBox clipBoxD = BLBox();

  /// ClipBox already scaled to fixed-point (integral).
  final BLBoxI clipBoxI = BLBoxI();

  /// Curve flattening tolerance.
  double _flattenToleranceSq;

  // Shorthands and Working Variables
  // --------------------------------

  /// Bands (shortcut to `_storage->band_edges()`).
  Int32List _bandEdges = Int32List(0);

  /// Shift to get band_id from fixed coordinate.
  int _fixedBandHeightShift = 0;

  /// Current point in edge-vector (word index into the arena memory).
  int _ptr = 0;

  /// Last point the builder can go.
  int _end = 0;

  /// The arena memory (`_arena.mem`, refreshed by `*_open()` as the arena
  /// may grow).
  Int32List _mem;

  /// Current bounding box, must be flushed.
  int _bboxX0 = _kIntMax;
  int _bboxY0 = _kIntMax;
  int _bboxX1 = _kIntMin;
  int _bboxY1 = _kIntMin;

  double _borderAccX0Y0;
  double _borderAccX0Y1;
  double _borderAccX1Y0;
  double _borderAccX1Y1;

  // State
  // -----

  /// `State::a`.
  double _ax = 0.0;
  double _ay = 0.0;

  /// `State::a_flags`.
  int _aFlags = 0;

  /// `State::flatten_data`.
  final Float64List _flattenStack =
      Float64List(FlattenMonoData.kStackSizeTotal * 2);

  // Working objects (sources, flatteners, the appender and spline buffers,
  // which are locals of upstream's functions).
  final EdgeSourcePoly _sourcePoly = EdgeSourcePoly();
  final EdgeSourcePolyI _sourcePolyI = EdgeSourcePolyI();
  final EdgeSourcePath _sourcePath = EdgeSourcePath();
  final EdgeSourceReversePathFromStrokeSink _sourceReverse =
      EdgeSourceReversePathFromStrokeSink();
  late final FlattenMonoQuad _monoQuad = FlattenMonoQuad(_flattenStack, 0.0);
  late final FlattenMonoCubic _monoCubic = FlattenMonoCubic(_flattenStack, 0.0);
  late final EdgeAppender _appender = EdgeAppender(this);

  // 2 extrema and 1 terminating `1.0` value: (2 + 1) * 2 + 1 points.
  final Float64List _quadSpline = Float64List(((2 + 1) * 2 + 1) * 2);

  // 4 extrema, 2 inflections, 1 cusp, and 1 terminating `1.0` value:
  // (4 + 2 + 1 + 1) * 3 + 1 points.
  final Float64List _cubicSpline = Float64List(((4 + 2 + 1 + 1) * 3 + 1) * 2);

  /// `EdgeBuilder(zone, storage)` / `EdgeBuilder(zone, storage, clip_box,
  /// tolerance_sq)`.
  EdgeBuilder(this._arena, this._storage,
      [BLBox? clipBox, double toleranceSq = 0.0])
      : _flattenToleranceSq = toleranceSq,
        _mem = _arena.mem,
        _borderAccX0Y0 = clipBox?.y0 ?? 0.0,
        _borderAccX0Y1 = clipBox?.y0 ?? 0.0,
        _borderAccX1Y0 = clipBox?.y0 ?? 0.0,
        _borderAccX1Y1 = clipBox?.y0 ?? 0.0 {
    if (clipBox != null) setClipBox(clipBox);
  }

  /// The arena the edge vectors are allocated from.
  EdgeArena get arena => _arena;

  /// The edge storage the builder adds edges to.
  EdgeStorage get storage => _storage;

  /// `_flatten_tolerance_sq`.
  double get flattenToleranceSq => _flattenToleranceSq;

  // Accessors
  // ---------

  /// `set_clip_box(clip_box)`.
  void setClipBox(BLBox clipBox) {
    clipBoxD.reset(clipBox.x0, clipBox.y0, clipBox.x1, clipBox.y1);
    clipBoxI.reset(Math.truncToInt(clipBox.x0), Math.truncToInt(clipBox.y0),
        Math.truncToInt(clipBox.x1), Math.truncToInt(clipBox.y1));
  }

  /// `set_flatten_tolerance_sq(tolerance_sq)`.
  void setFlattenToleranceSq(double toleranceSq) {
    _flattenToleranceSq = toleranceSq;
  }

  /// `merge_bounding_box()`.
  void mergeBoundingBox() {
    // Geometry::bound(_storage->_bounding_box, _bbox_i).
    final bb = _storage.boundingBox;
    bb.reset(_minI(bb.x0, _bboxX0), _minI(bb.y0, _bboxY0),
        _maxI(bb.x1, _bboxX1), _maxI(bb.y1, _bboxY1));
    _storage.mergeFillBounds(_bboxY0, _bboxY1);
  }

  // Begin & End
  // -----------

  /// `begin()`.
  void begin() {
    _bandEdges = _storage.bandEdges;
    _fixedBandHeightShift = _storage.fixedBandHeightShift;
    _mem = _arena.mem;
    _ptr = 0;
    _end = 0;
    _bboxX0 = _kIntMax;
    _bboxY0 = _kIntMax;
    _bboxX1 = _kIntMin;
    _bboxY1 = _kIntMin;
    _borderAccX0Y0 = clipBoxD.y0;
    _borderAccX0Y1 = clipBoxD.y0;
    _borderAccX1Y0 = clipBoxD.y0;
    _borderAccX1Y1 = clipBoxD.y0;
  }

  /// `done()`.
  BLResult done() {
    final r = flushBorderAccumulators();
    if (r != BLResultCode.kSuccess) return r;
    resetBorderAccumulators();
    mergeBoundingBox();
    return BLResultCode.kSuccess;
  }

  // Begin + Add + End Shortcuts
  // ---------------------------

  /// `init_from_poly(pts, size, transform, transform_type)` (BLPoint[]:
  /// [size] points of interleaved coordinates at point index [offset]).
  BLResult initFromPoly(Float64List pts, int offset, int size,
      BLMatrix2D transform, int transformType) {
    begin();
    final r = addPoly(pts, offset, size, transform, transformType);
    if (r != BLResultCode.kSuccess) return r;
    return done();
  }

  /// `init_from_poly(pts, size, transform, transform_type)` (BLPointI[]).
  BLResult initFromPolyI(Int32List pts, int offset, int size,
      BLMatrix2D transform, int transformType) {
    begin();
    final r = addPolyI(pts, offset, size, transform, transformType);
    if (r != BLResultCode.kSuccess) return r;
    return done();
  }

  /// `init_from_path(view, closed, transform, transform_type)`.
  BLResult initFromPath(
      BLPathView view, bool closed, BLMatrix2D transform, int transformType) {
    begin();
    final r = addPath(view, closed, transform, transformType);
    if (r != BLResultCode.kSuccess) return r;
    return done();
  }

  // Add Geometry
  // ------------

  /// `add_poly(pts, size, transform, transform_type)` (BLPoint[]).
  BLResult addPoly(Float64List pts, int offset, int size, BLMatrix2D transform,
      int transformType) {
    final source = _sourcePoly;
    source.reset(pts, offset, size);
    if (transformType <= BLTransformType.kScale) {
      source.setTransformScale(transform);
    } else {
      source.setTransformAffine(transform);
    }
    return addFromSource(source, true);
  }

  /// `add_poly(pts, size, transform, transform_type)` (BLPointI[]).
  BLResult addPolyI(Int32List pts, int offset, int size, BLMatrix2D transform,
      int transformType) {
    final source = _sourcePolyI;
    source.reset(pts, offset, size);
    if (transformType <= BLTransformType.kScale) {
      source.setTransformScale(transform);
    } else {
      source.setTransformAffine(transform);
    }
    return addFromSource(source, true);
  }

  /// `add_path(view, closed, transform, transform_type)`.
  BLResult addPath(
      BLPathView view, bool closed, BLMatrix2D transform, int transformType) {
    final source = _sourcePath;
    source.resetView(view);
    if (transformType <= BLTransformType.kScale) {
      source.setTransformScale(transform);
    } else {
      source.setTransformAffine(transform);
    }
    return addFromSource(source, closed);
  }

  /// `add_reverse_path_from_stroke_sink(view, transform, transform_type)`.
  BLResult addReversePathFromStrokeSink(
      BLPathView view, BLMatrix2D transform, int transformType) {
    final source = _sourceReverse;
    source.resetView(view);
    if (transformType <= BLTransformType.kScale) {
      source.setTransformScale(transform);
    } else {
      source.setTransformAffine(transform);
    }
    return addFromSource(source, source.mustClose);
  }

  /// `add_from_source(source, closed)`.
  BLResult addFromSource(EdgeSource source, bool closed) {
    final clip = clipBoxD;
    while (source.begin()) {
      _ax = source.x1;
      _ay = source.y1;
      final startX = _ax;
      final startY = _ay;

      var done = false;
      _aFlags = blClipCalcXYFlags(_ax, _ay, clip);

      for (;;) {
        double bx, by;
        if (source.isLineTo()) {
          source.nextLineTo();
          bx = source.x1;
          by = source.y1;
        } else if (source.isQuadTo()) {
          final r = quadTo(source);
          if (r != BLResultCode.kSuccess) return r;
          continue;
        } else if (source.isCubicTo()) {
          final r = cubicTo(source);
          if (r != BLResultCode.kSuccess) return r;
          continue;
        } else if (source.isConicTo()) {
          final r = conicTo(source);
          if (r != BLResultCode.kSuccess) return r;
          continue;
        } else {
          bx = startX;
          by = startY;
          done = true;
          if (!(closed || source.isClose())) break;
        }

        // LineTo:
        final r = lineTo(source, bx, by);
        if (r != BLResultCode.kSuccess) return r;
        if (done) break;
      }
      source.beforeNextBegin();
    }

    return BLResultCode.kSuccess;
  }

  /// `add_line_segment(x0, y0, x1, y1)`.
  BLResult addLineSegment(double x0, double y0, double x1, double y1) {
    final fx0 = Math.truncToInt(x0);
    final fy0 = Math.truncToInt(y0);
    final fx1 = Math.truncToInt(x1);
    final fy1 = Math.truncToInt(y1);

    if (fy0 == fy1) return BLResultCode.kSuccess;

    if (fy0 < fy1) {
      _bboxY0 = _minI(_bboxY0, fy0);
      _bboxY1 = _maxI(_bboxY1, fy1);
      return addClosedLine(fx0, fy0, fx1, fy1, 0);
    } else {
      _bboxY0 = _minI(_bboxY0, fy1);
      _bboxY1 = _maxI(_bboxY1, fy0);
      return addClosedLine(fx1, fy1, fx0, fy0, 1);
    }
  }

  /// `add_closed_line(x0, y0, x1, y1, sign_bit)`.
  BLResult addClosedLine(int x0, int y0, int x1, int y1, int signBit) {
    // Must be correct, the rasterizer won't check this.
    assert(y0 < y1);

    final edge = _arena.alloc(kMinEdgeSize);
    final mem = _mem = _arena.mem;

    mem[edge + EdgeVector.kPts + 0] = x0;
    mem[edge + EdgeVector.kPts + 1] = y0;
    mem[edge + EdgeVector.kPts + 2] = x1;
    mem[edge + EdgeVector.kPts + 3] = y1;
    mem[edge + EdgeVector.kCountAndSign] = packCountAndSignBit(2, signBit);

    _linkEdge(edge, y0);
    return BLResultCode.kSuccess;
  }

  // Low-Level API - Line To
  // -----------------------
  //
  // Terminology:
  //
  //   'a' - Line start point.
  //   'b' - List end point.
  //
  //   'd' - Difference between 'b' and 'a'.
  //   'p' - Clipped start point.
  //   'q' - Clipped end point.

  /// `line_to(source, state, b)`.
  BLResult lineTo(EdgeSource source, double bx, double by) {
    final clip = clipBoxD;

    var ax = _ax;
    var ay = _ay;
    var aFlags = _aFlags;

    var px = 0.0, py = 0.0;
    var dx = 0.0, dy = 0.0;
    var bFlags = 0;

    // EdgePoint coordinates.
    var fx0 = 0, fy0 = 0;
    var fx1 = 0, fy1 = 0;

    var borY0 = 0.0;
    var borY1 = 0.0;

    var label = _kLineTop;
    for (;;) {
      switch (label) {
        case _kLineTop:
          if (aFlags == 0) {
            // Line - Unclipped
            // ----------------

            bFlags = blClipCalcXYFlags(bx, by, clip);
            if (bFlags == 0) {
              fx0 = Math.truncToInt(ax);
              fy0 = Math.truncToInt(ay);
              fx1 = Math.truncToInt(bx);
              fy1 = Math.truncToInt(by);
              label = _kLineUnclippedLoop;
              continue;
            }
            label = _kBeforeClipEndPoint;
            continue;
          }

          // Line - Partically or Completely Clipped
          // ---------------------------------------
          label = _kRestartClipLoop;
          continue;

        case _kLineUnclippedLoop:
          if (fy0 < fy1) {
            label = _kDescendingLineBegin;
            continue;
          } else if (fy0 > fy1) {
            label = _kAscendingLineBegin;
            continue;
          } else {
            ax = bx;
            ay = by;
            if (!source.maybeNextLineTo()) {
              _ax = ax;
              _ay = ay;
              _aFlags = aFlags;
              return BLResultCode.kSuccess;
            }
            bx = source.x1;
            by = source.y1;

            bFlags = blClipCalcXYFlags(bx, by, clip);
            if (bFlags != 0) {
              label = _kBeforeClipEndPoint;
              continue;
            }

            fx0 = fx1;
            fy0 = fy1;
            fx1 = Math.truncToInt(bx);
            fy1 = Math.truncToInt(by);
            continue;
          }

        case _kDescendingLineBegin:
          descendingOpen();
          descendingAddUnsafe(fx0, fy0);
          descendingAddUnsafe(fx1, fy1);
          _bboxY0 = _minI(_bboxY0, fy0);

          // Instead of processing one vertex and swapping a/b each time we
          // process two vertices and swap only upon loop termination.
          label = _kDescendingLineLoopA;
          continue;

        case _kDescendingLineLoopA:
          if (!source.maybeNextLineTo()) {
            descendingClose();
            _bboxY1 = _maxI(_bboxY1, fy1);
            _ax = bx;
            _ay = by;
            _aFlags = aFlags;
            return BLResultCode.kSuccess;
          }
          ax = source.x1;
          ay = source.y1;

          bFlags = blClipCalcXYFlags(ax, ay, clip);
          if (bFlags != 0) {
            descendingClose();
            // BLInternal::swap(a, b).
            final tx = ax, ty = ay;
            ax = bx;
            ay = by;
            bx = tx;
            by = ty;
            label = _kBeforeClipEndPoint;
            continue;
          }

          fx0 = Math.truncToInt(ax);
          fy0 = Math.truncToInt(ay);

          if (fy0 < fy1) {
            descendingClose();
            ascendingOpen();
            ascendingAddUnsafe(fx1, fy1);
            ascendingAddUnsafe(fx0, fy0);
            _bboxY1 = _maxI(_bboxY1, fy1);
            label = _kAscendingLineLoopB;
            continue;
          }
          descendingAddChecked(fx0, fy0);
          label = _kDescendingLineLoopB;
          continue;

        case _kDescendingLineLoopB:
          if (!source.maybeNextLineTo()) {
            descendingClose();
            _bboxY1 = _maxI(_bboxY1, fy0);
            _ax = ax;
            _ay = ay;
            _aFlags = aFlags;
            return BLResultCode.kSuccess;
          }
          bx = source.x1;
          by = source.y1;

          bFlags = blClipCalcXYFlags(bx, by, clip);
          if (bFlags != 0) {
            descendingClose();
            _bboxY1 = _maxI(_bboxY1, fy0);
            label = _kBeforeClipEndPoint;
            continue;
          }

          fx1 = Math.truncToInt(bx);
          fy1 = Math.truncToInt(by);

          if (fy1 < fy0) {
            descendingClose();
            ascendingOpen();
            ascendingAddUnsafe(fx0, fy0);
            ascendingAddUnsafe(fx1, fy1);
            _bboxY1 = _maxI(_bboxY1, fy0);
            label = _kAscendingLineLoopA;
            continue;
          }
          descendingAddChecked(fx1, fy1);
          label = _kDescendingLineLoopA;
          continue;

        case _kAscendingLineBegin:
          ascendingOpen();
          ascendingAddUnsafe(fx0, fy0);
          ascendingAddUnsafe(fx1, fy1);
          _bboxY1 = _maxI(_bboxY1, fy0);

          // Instead of processing one vertex and swapping a/b each time we
          // process two vertices and swap only upon loop termination.
          label = _kAscendingLineLoopA;
          continue;

        case _kAscendingLineLoopA:
          if (!source.maybeNextLineTo()) {
            ascendingClose();
            _bboxY0 = _minI(_bboxY0, fy1);
            _ax = bx;
            _ay = by;
            _aFlags = aFlags;
            return BLResultCode.kSuccess;
          }
          ax = source.x1;
          ay = source.y1;

          bFlags = blClipCalcXYFlags(ax, ay, clip);
          if (bFlags != 0) {
            ascendingClose();
            // BLInternal::swap(a, b).
            final tx = ax, ty = ay;
            ax = bx;
            ay = by;
            bx = tx;
            by = ty;
            label = _kBeforeClipEndPoint;
            continue;
          }

          fx0 = Math.truncToInt(ax);
          fy0 = Math.truncToInt(ay);

          if (fy0 > fy1) {
            ascendingClose();
            descendingOpen();
            descendingAddUnsafe(fx1, fy1);
            descendingAddUnsafe(fx0, fy0);
            _bboxY0 = _minI(_bboxY0, fy1);
            label = _kDescendingLineLoopB;
            continue;
          }
          ascendingAddChecked(fx0, fy0);
          label = _kAscendingLineLoopB;
          continue;

        case _kAscendingLineLoopB:
          if (!source.maybeNextLineTo()) {
            ascendingClose();
            _bboxY0 = _minI(_bboxY0, fy0);
            _ax = ax;
            _ay = ay;
            _aFlags = aFlags;
            return BLResultCode.kSuccess;
          }
          bx = source.x1;
          by = source.y1;

          bFlags = blClipCalcXYFlags(bx, by, clip);
          if (bFlags != 0) {
            ascendingClose();
            _bboxY0 = _minI(_bboxY0, fy0);
            label = _kBeforeClipEndPoint;
            continue;
          }

          fx1 = Math.truncToInt(bx);
          fy1 = Math.truncToInt(by);

          if (fy1 > fy0) {
            ascendingClose();
            descendingOpen();
            descendingAddUnsafe(fx0, fy0);
            descendingAddUnsafe(fx1, fy1);
            _bboxY0 = _minI(_bboxY0, fy0);
            label = _kDescendingLineLoopA;
            continue;
          }
          ascendingAddChecked(fx1, fy1);
          label = _kAscendingLineLoopA;
          continue;

        case _kBeforeClipEndPoint:
          px = ax;
          py = ay;
          dx = bx - ax;
          dy = by - ay;
          label = _kClipEndPoint;
          continue;

        case _kRestartClipLoop:
          if ((aFlags & ClipFlags.kY0) != 0) {
            // Quickly skip all lines that are out of ClipBox or at its
            // border.
            for (;;) {
              if (clip.y0 < by) break;
              ax = bx;
              ay = by;
              if (!source.maybeNextLineTo()) {
                aFlags =
                    blClipCalcXFlags(ax, clip) | blClipCalcY0Flags(ay, clip);
                _ax = ax;
                _ay = ay;
                _aFlags = aFlags;
                return BLResultCode.kSuccess;
              }
              bx = source.x1;
              by = source.y1;
            }

            // Calculate flags we haven't updated inside the loop.
            aFlags = blClipCalcXFlags(ax, clip) | blClipCalcY0Flags(ay, clip);
            bFlags = blClipCalcXFlags(bx, clip) | blClipCalcY1Flags(by, clip);

            borY0 = clip.y0;
            final commonFlags = aFlags & bFlags;

            if (commonFlags != 0) {
              borY1 = _min(clip.y1, by);
              final r = (commonFlags & ClipFlags.kX0) != 0
                  ? accumulateLeftBorder(borY0, borY1)
                  : accumulateRightBorder(borY0, borY1);
              if (r != BLResultCode.kSuccess) return r;

              ax = bx;
              ay = by;
              aFlags = bFlags;
              label = _kLineContinue;
              continue;
            }
          } else if ((aFlags & ClipFlags.kY1) != 0) {
            // Quickly skip all lines that are out of ClipBox or at its
            // border.
            for (;;) {
              if (clip.y1 > by) break;
              ax = bx;
              ay = by;
              if (!source.maybeNextLineTo()) {
                aFlags =
                    blClipCalcXFlags(ax, clip) | blClipCalcY1Flags(ay, clip);
                _ax = ax;
                _ay = ay;
                _aFlags = aFlags;
                return BLResultCode.kSuccess;
              }
              bx = source.x1;
              by = source.y1;
            }

            // Calculate flags we haven't updated inside the loop.
            aFlags = blClipCalcXFlags(ax, clip) | blClipCalcY1Flags(ay, clip);
            bFlags = blClipCalcXFlags(bx, clip) | blClipCalcY0Flags(by, clip);

            borY0 = clip.y1;
            final commonFlags = aFlags & bFlags;

            if (commonFlags != 0) {
              borY1 = _max(clip.y0, by);
              final r = (commonFlags & ClipFlags.kX0) != 0
                  ? accumulateLeftBorder(borY0, borY1)
                  : accumulateRightBorder(borY0, borY1);
              if (r != BLResultCode.kSuccess) return r;

              ax = bx;
              ay = by;
              aFlags = bFlags;
              label = _kLineContinue;
              continue;
            }
          } else if ((aFlags & ClipFlags.kX0) != 0) {
            borY0 = _clamp(ay, clip.y0, clip.y1);

            // Quickly skip all lines that are out of ClipBox or at its
            // border.
            var restart = false;
            for (;;) {
              if (clip.x0 < bx) break;
              ax = bx;
              ay = by;
              if (!source.maybeNextLineTo()) {
                aFlags =
                    blClipCalcYFlags(ay, clip) | blClipCalcX0Flags(ax, clip);
                borY1 = _clamp(ay, clip.y0, clip.y1);
                if (borY0 != borY1) {
                  final r = accumulateLeftBorder(borY0, borY1);
                  if (r != BLResultCode.kSuccess) return r;
                }
                _ax = ax;
                _ay = ay;
                _aFlags = aFlags;
                return BLResultCode.kSuccess;
              }
              bx = source.x1;
              by = source.y1;
            }

            borY1 = _clamp(ay, clip.y0, clip.y1);
            if (borY0 != borY1) {
              final r = accumulateLeftBorder(borY0, borY1);
              if (r != BLResultCode.kSuccess) return r;
            }

            // Calculate flags we haven't updated inside the loop.
            aFlags = blClipCalcX0Flags(ax, clip) | blClipCalcYFlags(ay, clip);
            bFlags = blClipCalcX1Flags(bx, clip) | blClipCalcYFlags(by, clip);

            if ((aFlags & bFlags) != 0) restart = true;
            if (restart) {
              label = _kRestartClipLoop;
              continue;
            }

            borY0 = borY1;
          } else {
            borY0 = _clamp(ay, clip.y0, clip.y1);

            // Quickly skip all lines that are out of ClipBox or at its
            // border.
            for (;;) {
              if (clip.x1 > bx) break;
              ax = bx;
              ay = by;
              if (!source.maybeNextLineTo()) {
                aFlags =
                    blClipCalcYFlags(ay, clip) | blClipCalcX1Flags(ax, clip);
                borY1 = _clamp(ay, clip.y0, clip.y1);
                if (borY0 != borY1) {
                  final r = accumulateRightBorder(borY0, borY1);
                  if (r != BLResultCode.kSuccess) return r;
                }
                _ax = ax;
                _ay = ay;
                _aFlags = aFlags;
                return BLResultCode.kSuccess;
              }
              bx = source.x1;
              by = source.y1;
            }

            borY1 = _clamp(ay, clip.y0, clip.y1);
            if (borY0 != borY1) {
              final r = accumulateRightBorder(borY0, borY1);
              if (r != BLResultCode.kSuccess) return r;
            }

            // Calculate flags we haven't updated inside the loop.
            aFlags = blClipCalcX1Flags(ax, clip) | blClipCalcYFlags(ay, clip);
            bFlags = blClipCalcX0Flags(bx, clip) | blClipCalcYFlags(by, clip);

            if ((aFlags & bFlags) != 0) {
              label = _kRestartClipLoop;
              continue;
            }

            borY0 = borY1;
          }

          // Line - Clip Start Point
          // -----------------------

          // The start point of the line requires clipping.
          dx = bx - ax;
          dy = by - ay;
          px = clip.x1;
          py = clip.y1;

          switch (aFlags) {
            case ClipFlags.kNone:
              px = ax;
              py = ay;
              break;

            case ClipFlags.kX0Y0:
            case ClipFlags.kX1Y0:
              if (aFlags == ClipFlags.kX0Y0) px = clip.x0;
              py = ay + (px - ax) * dy / dx;
              aFlags = blClipCalcYFlags(py, clip);

              if (py >= clip.y0) break;
              // [[fallthrough]] - kClipFlagY0.
              py = clip.y0;
              px = ax + (py - ay) * dx / dy;

              aFlags = blClipCalcXFlags(px, clip);
              break;

            case ClipFlags.kY0:
              py = clip.y0;
              px = ax + (py - ay) * dx / dy;

              aFlags = blClipCalcXFlags(px, clip);
              break;

            case ClipFlags.kX0Y1:
            case ClipFlags.kX1Y1:
              if (aFlags == ClipFlags.kX0Y1) px = clip.x0;
              py = ay + (px - ax) * dy / dx;
              aFlags = blClipCalcYFlags(py, clip);

              if (py <= clip.y1) break;
              // [[fallthrough]] - kClipFlagY1.
              py = clip.y1;
              px = ax + (py - ay) * dx / dy;

              aFlags = blClipCalcXFlags(px, clip);
              break;

            case ClipFlags.kY1:
              py = clip.y1;
              px = ax + (py - ay) * dx / dy;

              aFlags = blClipCalcXFlags(px, clip);
              break;

            case ClipFlags.kX0:
            case ClipFlags.kX1:
              if (aFlags == ClipFlags.kX0) px = clip.x0;
              py = ay + (px - ax) * dy / dx;

              aFlags = blClipCalcYFlags(py, clip);
              break;

            default:
              // Possibly caused by NaNs.
              _ax = ax;
              _ay = ay;
              _aFlags = aFlags;
              return BLResultCode.kErrorInvalidGeometry;
          }

          if (aFlags != 0) {
            borY1 = _clamp(by, clip.y0, clip.y1);
            if (px <= clip.x0) {
              final r = accumulateLeftBorder(borY0, borY1);
              if (r != BLResultCode.kSuccess) return r;
            } else if (px >= clip.x1) {
              final r = accumulateRightBorder(borY0, borY1);
              if (r != BLResultCode.kSuccess) return r;
            }

            ax = bx;
            ay = by;
            aFlags = bFlags;
            label = _kLineContinue;
            continue;
          }

          borY1 = _clamp(py, clip.y0, clip.y1);
          if (borY0 != borY1) {
            final r = px <= clip.x0
                ? accumulateLeftBorder(borY0, borY1)
                : accumulateRightBorder(borY0, borY1);
            if (r != BLResultCode.kSuccess) return r;
          }

          if (bFlags == 0) {
            ax = bx;
            ay = by;
            aFlags = 0;

            fx0 = Math.truncToInt(px);
            fy0 = Math.truncToInt(py);
            fx1 = Math.truncToInt(bx);
            fy1 = Math.truncToInt(by);

            if (fy0 == fy1) {
              label = _kLineContinue;
              continue;
            }

            label = fy0 < fy1 ? _kDescendingLineBegin : _kAscendingLineBegin;
            continue;
          }

          label = _kClipEndPoint;
          continue;

        case _kClipEndPoint:
          {
            // Line - Clip End Point
            // ---------------------

            var qx = clip.x1;
            var qy = clip.y1;

            assert(bFlags != 0);
            switch (bFlags) {
              case ClipFlags.kX0Y0:
              case ClipFlags.kX1Y0:
                if (bFlags == ClipFlags.kX0Y0) qx = clip.x0;
                qy = ay + (qx - ax) * dy / dx;
                if (qy >= clip.y0) break;
                // [[fallthrough]] - kClipFlagY0.
                qy = clip.y0;
                qx = ax + (qy - ay) * dx / dy;
                break;

              case ClipFlags.kY0:
                qy = clip.y0;
                qx = ax + (qy - ay) * dx / dy;
                break;

              case ClipFlags.kX0Y1:
              case ClipFlags.kX1Y1:
                if (bFlags == ClipFlags.kX0Y1) qx = clip.x0;
                qy = ay + (qx - ax) * dy / dx;
                if (qy <= clip.y1) break;
                // [[fallthrough]] - kClipFlagY1.
                qy = clip.y1;
                qx = ax + (qy - ay) * dx / dy;
                break;

              case ClipFlags.kY1:
                qy = clip.y1;
                qx = ax + (qy - ay) * dx / dy;
                break;

              case ClipFlags.kX0:
              case ClipFlags.kX1:
                if (bFlags == ClipFlags.kX0) qx = clip.x0;
                qy = ay + (qx - ax) * dy / dx;
                break;

              default:
                // Possibly caused by NaNs.
                _ax = ax;
                _ay = ay;
                _aFlags = aFlags;
                return BLResultCode.kErrorInvalidGeometry;
            }

            var r = addLineSegment(px, py, qx, qy);
            if (r != BLResultCode.kSuccess) return r;
            final clippedBY = _clamp(by, clip.y0, clip.y1);

            if (qy != clippedBY) {
              r = qx == clip.x0
                  ? accumulateLeftBorder(qy, clippedBY)
                  : accumulateRightBorder(qy, clippedBY);
              if (r != BLResultCode.kSuccess) return r;
            }
          }

          ax = bx;
          ay = by;
          aFlags = bFlags;
          label = _kLineContinue;
          continue;

        case _kLineContinue:
          // } while (source.maybe_next_line_to(b));
          if (source.maybeNextLineTo()) {
            bx = source.x1;
            by = source.y1;
            label = _kLineTop;
            continue;
          }
          _ax = ax;
          _ay = ay;
          _aFlags = aFlags;
          return BLResultCode.kSuccess;
      }
    }
  }

  // Low-Level API - Quad To
  // -----------------------
  //
  // Terminology:
  //
  //   'p0' - Quad start point.
  //   'p1' - Quad control point.
  //   'p2' - Quad end point.

  /// `quad_to(source, state)`.
  BLResult quadTo(EdgeSource source) {
    final clip = clipBoxD;
    final spline = _quadSpline;

    // p0 = state.a, p1 = spline[1], p2 = spline[2].
    source.nextQuadTo();
    spline[2] = source.x1;
    spline[3] = source.y1;
    spline[4] = source.x2;
    spline[5] = source.y2;

    for (;;) {
      final p1Flags = blClipCalcXYFlags(spline[2], spline[3], clip);
      final p2Flags = blClipCalcXYFlags(spline[4], spline[5], clip);
      final commonFlags = _aFlags & p1Flags & p2Flags;

      // Fast reject.
      if (commonFlags != 0) {
        var end = false;

        if ((commonFlags & ClipFlags.kY0) != 0) {
          // CLIPPED OUT: Above top (fast).
          for (;;) {
            _ax = spline[4];
            _ay = spline[5];
            end = !source.isQuadTo();
            if (end) break;

            source.nextQuadTo();
            spline[2] = source.x1;
            spline[3] = source.y1;
            spline[4] = source.x2;
            spline[5] = source.y2;
            if (!((spline[3] <= clip.y0) & (spline[5] <= clip.y0))) break;
          }
        } else if ((commonFlags & ClipFlags.kY1) != 0) {
          // CLIPPED OUT: Below bottom (fast).
          for (;;) {
            _ax = spline[4];
            _ay = spline[5];
            end = !source.isQuadTo();
            if (end) break;

            source.nextQuadTo();
            spline[2] = source.x1;
            spline[3] = source.y1;
            spline[4] = source.x2;
            spline[5] = source.y2;
            if (!((spline[3] >= clip.y1) & (spline[5] >= clip.y1))) break;
          }
        } else {
          // CLIPPED OUT: Before left or after right (border-line required).
          final y0 = _clamp(_ay, clip.y0, clip.y1);

          if ((commonFlags & ClipFlags.kX0) != 0) {
            for (;;) {
              _ax = spline[4];
              _ay = spline[5];
              end = !source.isQuadTo();
              if (end) break;

              source.nextQuadTo();
              spline[2] = source.x1;
              spline[3] = source.y1;
              spline[4] = source.x2;
              spline[5] = source.y2;
              if (!((spline[2] <= clip.x0) & (spline[4] <= clip.x0))) break;
            }

            final y1 = _clamp(_ay, clip.y0, clip.y1);
            final r = accumulateLeftBorder(y0, y1);
            if (r != BLResultCode.kSuccess) return r;
          } else {
            for (;;) {
              _ax = spline[4];
              _ay = spline[5];
              end = !source.isQuadTo();
              if (end) break;

              source.nextQuadTo();
              spline[2] = source.x1;
              spline[3] = source.y1;
              spline[4] = source.x2;
              spline[5] = source.y2;
              if (!((spline[2] >= clip.x1) & (spline[4] >= clip.x1))) break;
            }

            final y1 = _clamp(_ay, clip.y0, clip.y1);
            final r = accumulateRightBorder(y0, y1);
            if (r != BLResultCode.kSuccess) return r;
          }
        }

        _aFlags = blClipCalcXYFlags(_ax, _ay, clip);
        if (end) return BLResultCode.kSuccess;
        continue;
      }

      spline[0] = _ax;
      spline[1] = _ay;

      var splinePtr = 0;
      var splineEnd = quadSplitWithOptions(
          QuadSplitOptions.kExtremaXY, spline, 0, spline, splinePtr);

      if (splineEnd == splinePtr) splineEnd = splinePtr + 2;

      final appender = _appender;
      final monoCurve = _monoQuad;
      monoCurve._toleranceSq = _flattenToleranceSq;

      final anyFlags = _aFlags | p1Flags | p2Flags;
      if (anyFlags != 0) {
        // One or more quad may need clipping.
        do {
          final signBit =
              spline[splinePtr * 2 + 1] > spline[splinePtr * 2 + 5] ? 1 : 0;
          final r = flattenUnsafeMonoCurve(
              monoCurve, appender, spline, splinePtr, signBit);
          if (r != BLResultCode.kSuccess) return r;
        } while ((splinePtr += 2) != splineEnd);

        _ax = spline[splineEnd * 2];
        _ay = spline[splineEnd * 2 + 1];
        _aFlags = p2Flags;
      } else {
        // No clipping - optimized fast-path.
        do {
          final signBit =
              spline[splinePtr * 2 + 1] > spline[splinePtr * 2 + 5] ? 1 : 0;
          final r = flattenSafeMonoCurve(
              monoCurve, appender, spline, splinePtr, signBit);
          if (r != BLResultCode.kSuccess) return r;
        } while ((splinePtr += 2) != splineEnd);

        _ax = spline[splineEnd * 2];
        _ay = spline[splineEnd * 2 + 1];
      }

      if (!source.maybeNextQuadTo()) return BLResultCode.kSuccess;
      spline[2] = source.x1;
      spline[3] = source.y1;
      spline[4] = source.x2;
      spline[5] = source.y2;
    }
  }

  // Low-Level API - Cubic To
  // ------------------------
  //
  // Terminology:
  //
  //   'p0' - Cubic start point.
  //   'p1' - Cubic first control point.
  //   'p2' - Cubic second control point.
  //   'p3' - Cubic end point.

  /// `cubic_to(source, state)`.
  BLResult cubicTo(EdgeSource source) {
    final clip = clipBoxD;
    final spline = _cubicSpline;

    // p0 = state.a, p1 = spline[1], p2 = spline[2], p3 = spline[3].
    source.nextCubicTo();
    spline[2] = source.x1;
    spline[3] = source.y1;
    spline[4] = source.x2;
    spline[5] = source.y2;
    spline[6] = source.x3;
    spline[7] = source.y3;

    for (;;) {
      final p1Flags = blClipCalcXYFlags(spline[2], spline[3], clip);
      final p2Flags = blClipCalcXYFlags(spline[4], spline[5], clip);
      final p3Flags = blClipCalcXYFlags(spline[6], spline[7], clip);
      final commonFlags = _aFlags & p1Flags & p2Flags & p3Flags;

      // Fast reject.
      if (commonFlags != 0) {
        var end = false;

        if ((commonFlags & ClipFlags.kY0) != 0) {
          // CLIPPED OUT: Above top (fast).
          for (;;) {
            _ax = spline[6];
            _ay = spline[7];
            end = !source.isCubicTo();
            if (end) break;

            _nextCubic(source, spline);
            if (!((spline[3] <= clip.y0) &
                (spline[5] <= clip.y0) &
                (spline[7] <= clip.y0))) {
              break;
            }
          }
        } else if ((commonFlags & ClipFlags.kY1) != 0) {
          // CLIPPED OUT: Below bottom (fast).
          for (;;) {
            _ax = spline[6];
            _ay = spline[7];
            end = !source.isCubicTo();
            if (end) break;

            _nextCubic(source, spline);
            if (!((spline[3] >= clip.y1) &
                (spline[5] >= clip.y1) &
                (spline[7] >= clip.y1))) {
              break;
            }
          }
        } else {
          // CLIPPED OUT: Before left or after right (border-line required).
          final y0 = _clamp(_ay, clip.y0, clip.y1);

          if ((commonFlags & ClipFlags.kX0) != 0) {
            for (;;) {
              _ax = spline[6];
              _ay = spline[7];
              end = !source.isCubicTo();
              if (end) break;

              _nextCubic(source, spline);
              if (!((spline[2] <= clip.x0) &
                  (spline[4] <= clip.x0) &
                  (spline[6] <= clip.x0))) {
                break;
              }
            }

            final y1 = _clamp(_ay, clip.y0, clip.y1);
            final r = accumulateLeftBorder(y0, y1);
            if (r != BLResultCode.kSuccess) return r;
          } else {
            for (;;) {
              _ax = spline[6];
              _ay = spline[7];
              end = !source.isCubicTo();
              if (end) break;

              _nextCubic(source, spline);
              if (!((spline[2] >= clip.x1) &
                  (spline[4] >= clip.x1) &
                  (spline[6] >= clip.x1))) {
                break;
              }
            }

            final y1 = _clamp(_ay, clip.y0, clip.y1);
            final r = accumulateRightBorder(y0, y1);
            if (r != BLResultCode.kSuccess) return r;
          }
        }

        _aFlags = blClipCalcXYFlags(_ax, _ay, clip);
        if (end) return BLResultCode.kSuccess;
        continue;
      }

      spline[0] = _ax;
      spline[1] = _ay;

      var splinePtr = 0;
      var splineEnd = splitCubicToSpline(
          CubicSplitOptions.kExtremaXYInflectionsCusp,
          spline,
          0,
          spline,
          splinePtr);

      if (splineEnd == splinePtr) splineEnd += 3;

      final appender = _appender;
      final monoCurve = _monoCubic;
      monoCurve._toleranceSq = _flattenToleranceSq;

      final anyFlags = _aFlags | p1Flags | p2Flags | p3Flags;
      if (anyFlags != 0) {
        // One or more cubic may need clipping.
        do {
          final signBit =
              spline[splinePtr * 2 + 1] > spline[splinePtr * 2 + 7] ? 1 : 0;
          final r = flattenUnsafeMonoCurve(
              monoCurve, appender, spline, splinePtr, signBit);
          if (r != BLResultCode.kSuccess) return r;
        } while ((splinePtr += 3) != splineEnd);

        _ax = spline[splineEnd * 2];
        _ay = spline[splineEnd * 2 + 1];
        _aFlags = p3Flags;
      } else {
        // No clipping - optimized fast-path.
        do {
          final signBit =
              spline[splinePtr * 2 + 1] > spline[splinePtr * 2 + 7] ? 1 : 0;
          final r = flattenSafeMonoCurve(
              monoCurve, appender, spline, splinePtr, signBit);
          if (r != BLResultCode.kSuccess) return r;
        } while ((splinePtr += 3) != splineEnd);

        _ax = spline[splineEnd * 2];
        _ay = spline[splineEnd * 2 + 1];
      }

      if (!source.maybeNextCubicTo()) return BLResultCode.kSuccess;
      spline[2] = source.x1;
      spline[3] = source.y1;
      spline[4] = source.x2;
      spline[5] = source.y2;
      spline[6] = source.x3;
      spline[7] = source.y3;
    }
  }

  @pragma('vm:prefer-inline')
  static void _nextCubic(EdgeSource source, Float64List spline) {
    source.nextCubicTo();
    spline[2] = source.x1;
    spline[3] = source.y1;
    spline[4] = source.x2;
    spline[5] = source.y2;
    spline[6] = source.x3;
    spline[7] = source.y3;
  }

  // Low-Level API - Conic To
  // ------------------------
  //
  // Terminology:
  //
  //   'p0' - Conic start point.
  //   'p1' - Conic control point.
  //   'p2' - Conic end point.

  /// `conic_to(source, state)`.
  BLResult conicTo(EdgeSource source) {
    final clip = clipBoxD;
    final spline = _quadSpline;

    // p0 = state.a, p1 = spline[1], p2 = spline[2].
    source.nextConicTo();
    spline[2] = source.x1;
    spline[3] = source.y1;
    spline[4] = source.x2;
    spline[5] = source.y2;

    for (;;) {
      final p1Flags = blClipCalcXYFlags(spline[2], spline[3], clip);
      final p2Flags = blClipCalcXYFlags(spline[4], spline[5], clip);
      final commonFlags = _aFlags & p1Flags & p2Flags;

      // Fast reject.
      if (commonFlags != 0) {
        var end = false;

        if ((commonFlags & ClipFlags.kY0) != 0) {
          // CLIPPED OUT: Above top (fast).
          for (;;) {
            _ax = spline[4];
            _ay = spline[5];
            end = !source.isConicTo();
            if (end) break;

            source.nextConicTo();
            spline[2] = source.x1;
            spline[3] = source.y1;
            spline[4] = source.x2;
            spline[5] = source.y2;
            if (!((spline[3] <= clip.y0) & (spline[5] <= clip.y0))) break;
          }
        } else if ((commonFlags & ClipFlags.kY1) != 0) {
          // CLIPPED OUT: Below bottom (fast).
          for (;;) {
            _ax = spline[4];
            _ay = spline[5];
            end = !source.isConicTo();
            if (end) break;

            source.nextConicTo();
            spline[2] = source.x1;
            spline[3] = source.y1;
            spline[4] = source.x2;
            spline[5] = source.y2;
            if (!((spline[3] >= clip.y1) & (spline[5] >= clip.y1))) break;
          }
        } else {
          // CLIPPED OUT: Before left or after right (border-line required).
          final y0 = _clamp(_ay, clip.y0, clip.y1);

          if ((commonFlags & ClipFlags.kX0) != 0) {
            for (;;) {
              _ax = spline[4];
              _ay = spline[5];
              end = !source.isConicTo();
              if (end) break;

              source.nextConicTo();
              spline[2] = source.x1;
              spline[3] = source.y1;
              spline[4] = source.x2;
              spline[5] = source.y2;
              if (!((spline[2] <= clip.x0) & (spline[4] <= clip.x0))) break;
            }

            final y1 = _clamp(_ay, clip.y0, clip.y1);
            final r = accumulateLeftBorder(y0, y1);
            if (r != BLResultCode.kSuccess) return r;
          } else {
            for (;;) {
              _ax = spline[4];
              _ay = spline[5];
              end = !source.isConicTo();
              if (end) break;

              source.nextConicTo();
              spline[2] = source.x1;
              spline[3] = source.y1;
              spline[4] = source.x2;
              spline[5] = source.y2;
              if (!((spline[2] >= clip.x1) & (spline[4] >= clip.x1))) break;
            }

            final y1 = _clamp(_ay, clip.y0, clip.y1);
            final r = accumulateRightBorder(y0, y1);
            if (r != BLResultCode.kSuccess) return r;
          }
        }

        _aFlags = blClipCalcXYFlags(_ax, _ay, clip);
        if (end) return BLResultCode.kSuccess;
        continue;
      }

      spline[0] = _ax;
      spline[1] = _ay;

      var splinePtr = 0;
      var splineEnd = splitConicToSpline(
          QuadSplitOptions.kExtremaXY, spline, 0, spline, splinePtr);

      if (splineEnd == splinePtr) splineEnd = splinePtr + 2;

      final appender = _appender;
      final FlattenMonoConic monoCurve = _monoQuad;
      monoCurve._toleranceSq = _flattenToleranceSq;

      final anyFlags = _aFlags | p1Flags | p2Flags;
      if (anyFlags != 0) {
        // One or more quad may need clipping.
        do {
          final signBit =
              spline[splinePtr * 2 + 1] > spline[splinePtr * 2 + 5] ? 1 : 0;
          final r = flattenUnsafeMonoCurve(
              monoCurve, appender, spline, splinePtr, signBit);
          if (r != BLResultCode.kSuccess) return r;
        } while ((splinePtr += 2) != splineEnd);

        _ax = spline[splineEnd * 2];
        _ay = spline[splineEnd * 2 + 1];
        _aFlags = p2Flags;
      } else {
        // No clipping - optimized fast-path.
        do {
          final signBit =
              spline[splinePtr * 2 + 1] > spline[splinePtr * 2 + 5] ? 1 : 0;
          final r = flattenSafeMonoCurve(
              monoCurve, appender, spline, splinePtr, signBit);
          if (r != BLResultCode.kSuccess) return r;
        } while ((splinePtr += 2) != splineEnd);

        _ax = spline[splineEnd * 2];
        _ay = spline[splineEnd * 2 + 1];
      }

      if (!source.maybeNextConicTo()) return BLResultCode.kSuccess;
      spline[2] = source.x1;
      spline[3] = source.y1;
      spline[4] = source.x2;
      spline[5] = source.y2;
    }
  }

  // Curve Helpers
  // -------------

  /// `flatten_safe_mono_curve<MonoCurveT>(mono_curve, appender, src,
  /// sign_bit)` - [src] is the point index [si] into [srcData].
  ///
  /// Inlined, so that the calls on [monoCurve] (an instance of a final
  /// class at every call site) are direct, as in upstream's template.
  @pragma('vm:prefer-inline')
  BLResult flattenSafeMonoCurve(FlattenMonoCurve monoCurve,
      EdgeAppender appender, Float64List srcData, int si, int signBit) {
    monoCurve.begin(srcData, si, signBit);
    appender.setSignBit(signBit);

    if (monoCurve.isLeftToRight()) {
      monoCurve.boundLeftToRight();
    } else {
      monoCurve.boundRightToLeft();
    }

    var r = appender.openAt(monoCurve.firstX, monoCurve.firstY);
    if (r != BLResultCode.kSuccess) return r;
    for (;;) {
      if (!monoCurve.isFlat()) {
        if (monoCurve.canPush()) {
          monoCurve.split();
          monoCurve.push();
          continue;
        } else {
          // The curve is either invalid or the tolerance is too strict. We
          // shouldn't get INF nor NaNs here as we know we are within the
          // clip_box.
          assert(monoCurve.stepIsFinite);
        }
      }

      r = appender.addLine(monoCurve.lastX, monoCurve.lastY);
      if (r != BLResultCode.kSuccess) return r;
      if (!monoCurve.canPop()) break;
      monoCurve.pop();
    }

    appender.close();
    return BLResultCode.kSuccess;
  }

  /// `flatten_unsafe_mono_curve<MonoCurveT>(mono_curve, appender, src,
  /// sign_bit)`: clips and flattens a monotonic curve - works for both
  /// quadratics and cubics.
  ///
  /// The idea behind this function is to quickly subdivide to find the
  /// intersection with ClipBox. When the intersection is found the
  /// intersecting line is clipped and the subdivision continues until the
  /// end of the curve or until another intersection is found, which would
  /// be the end of the curve. The algorithm handles all cases and
  /// accumulates border lines when necessary.
  BLResult flattenUnsafeMonoCurve(FlattenMonoCurve monoCurve,
      EdgeAppender appender, Float64List srcData, int si, int signBit) {
    final clip = clipBoxD;

    monoCurve.begin(srcData, si, signBit);
    appender.setSignBit(signBit);

    var yStart = monoCurve.firstY;
    final yEnd = _min(monoCurve.lastY, clip.y1);

    if ((yStart >= yEnd) | (yEnd <= clip.y0)) return BLResultCode.kSuccess;

    // The delta must be enough to represent our fixed point.
    const kDeltaLimit = 0.00390625;
    final xDelta = _abs(monoCurve.firstX - monoCurve.lastX);

    var completelyOut = 0;
    BLResult r;

    if (xDelta <= kDeltaLimit) {
      // Straight-Line
      // -------------

      yStart = _max(yStart, clip.y0);

      final xMin = _min(monoCurve.firstX, monoCurve.lastX);
      final xMax = _max(monoCurve.firstX, monoCurve.lastX);

      if (xMax <= clip.x0) {
        r = accumulateLeftBorderSigned(yStart, yEnd, signBit);
        if (r != BLResultCode.kSuccess) return r;
      } else if (xMin >= clip.x1) {
        r = accumulateRightBorderSigned(yStart, yEnd, signBit);
        if (r != BLResultCode.kSuccess) return r;
      } else {
        r = appender.openAt(monoCurve.firstX, yStart);
        if (r != BLResultCode.kSuccess) return r;
        r = appender.addLine(monoCurve.lastX, yEnd);
        if (r != BLResultCode.kSuccess) return r;
        r = appender.close();
        if (r != BLResultCode.kSuccess) return r;
      }

      return BLResultCode.kSuccess;
    } else if (monoCurve.isLeftToRight()) {
      // Left-To-Right
      // ------------>
      //
      //  ...__
      //       --._
      //           *_
      monoCurve.boundLeftToRight();

      // Entry point of the "before x0" loop (`_kFlatDone` = not entered) and
      // of the visible loop (`_kFlatDone` = not entered).
      var beforeX0 = _kFlatDone;
      var visible = _kFlatDone;

      if (yStart < clip.y0) {
        yStart = clip.y0;
        for (;;) {
          // CLIPPED OUT: Above ClipBox.y0
          // -----------------------------

          completelyOut = monoCurve.firstX >= clip.x1 ? 1 : 0;
          if (completelyOut != 0) break;

          if (!monoCurve.isFlat()) {
            monoCurve.split();

            if (monoCurve.midPointY <= clip.y0) {
              monoCurve.discardAndAdvance();
              continue;
            }

            if (monoCurve.canPush()) {
              monoCurve.push();
              continue;
            }
          }

          if (monoCurve.lastY > clip.y0) {
            // The `completely_out` value will only be used if there is no
            // curve to be popped from the stack. In that case it's
            // important to be `1` as we have to accumulate the border.
            completelyOut = monoCurve.lastX < clip.x0 ? 1 : 0;
            if (completelyOut != 0) {
              beforeX0 = _kLeftToRightBeforeX0Pop;
              break;
            }

            final xClipped = monoCurve.firstX +
                (clip.y0 - monoCurve.firstY) *
                    dxDivDy(monoCurve.lastX - monoCurve.firstX,
                        monoCurve.lastY - monoCurve.firstY);
            if (xClipped <= clip.x0) {
              beforeX0 = _kLeftToRightBeforeX0Clip;
              break;
            }

            completelyOut = xClipped >= clip.x1 ? 1 : 0;
            if (completelyOut != 0) break;

            r = appender.openAt(xClipped, clip.y0);
            if (r != BLResultCode.kSuccess) return r;
            visible = _kLeftToRightAddLine;
            break;
          }

          if (!monoCurve.canPop()) break;

          monoCurve.pop();
        }
        if (beforeX0 == _kFlatDone && visible == _kFlatDone) {
          completelyOut <<= ClipShift.kX1;
        }
      } else if (yStart < clip.y1) {
        if (monoCurve.firstX < clip.x0) {
          // CLIPPED OUT: Before ClipBox.x0
          // ------------------------------
          beforeX0 = _kFlatLoopTop; // Loop start.
        } else if (monoCurve.firstX < clip.x1) {
          // VISIBLE CASE
          // ------------

          r = appender.openAt(monoCurve.firstX, monoCurve.firstY);
          if (r != BLResultCode.kSuccess) return r;
          visible = _kFlatLoopTop; // Loop start.
        } else {
          completelyOut = ClipFlags.kX1;
        }
      } else {
        // Below bottom or invalid, ignore this part...
      }

      if (beforeX0 != _kFlatDone) {
        var entry = beforeX0;
        for (;;) {
          if (entry == _kFlatLoopTop) {
            completelyOut = monoCurve.firstY >= clip.y1 ? 1 : 0;
            if (completelyOut != 0) break;

            if (!monoCurve.isFlat()) {
              monoCurve.split();

              if (monoCurve.midPointX <= clip.x0) {
                monoCurve.discardAndAdvance();
                continue;
              }

              if (monoCurve.canPush()) {
                monoCurve.push();
                continue;
              }
            }

            if (monoCurve.lastX > clip.x0) {
              entry = _kLeftToRightBeforeX0Clip;
            } else {
              completelyOut = monoCurve.lastY >= yEnd ? 1 : 0;
              if (completelyOut != 0) break;
              entry = _kLeftToRightBeforeX0Pop;
            }
          }

          if (entry == _kLeftToRightBeforeX0Clip) {
            // LeftToRight_BeforeX0_Clip:
            final yClipped = monoCurve.firstY +
                (clip.x0 - monoCurve.firstX) *
                    dyDivDx(monoCurve.lastX - monoCurve.firstX,
                        monoCurve.lastY - monoCurve.firstY);
            completelyOut = yClipped >= yEnd ? 1 : 0;

            if (completelyOut != 0) break;

            if (yStart < yClipped) {
              r = accumulateLeftBorderSigned(yStart, yClipped, signBit);
              if (r != BLResultCode.kSuccess) return r;
            }

            r = appender.openAt(clip.x0, yClipped);
            if (r != BLResultCode.kSuccess) return r;
            visible = _kLeftToRightAddLine;
            break;
          }

          // LeftToRight_BeforeX0_Pop:
          entry = _kFlatLoopTop;
          if (!monoCurve.canPop()) break;

          monoCurve.pop();
        }
        if (visible == _kFlatDone) completelyOut <<= ClipShift.kX0;
      }

      if (visible != _kFlatDone) {
        var entry = visible;
        for (;;) {
          if (entry == _kFlatLoopTop) {
            if (!monoCurve.isFlat()) {
              monoCurve.split();

              if (monoCurve.canPush()) {
                monoCurve.push();
                continue;
              }
            }
          }
          entry = _kFlatLoopTop;

          // LeftToRight_AddLine:
          completelyOut = monoCurve.lastX > clip.x1 ? 1 : 0;
          if (completelyOut != 0) {
            final yClipped = monoCurve.firstY +
                (clip.x1 - monoCurve.firstX) *
                    dyDivDx(monoCurve.lastX - monoCurve.firstX,
                        monoCurve.lastY - monoCurve.firstY);
            if (yClipped <= yEnd) {
              yStart = yClipped;
              r = appender.addLine(clip.x1, yClipped);
              if (r != BLResultCode.kSuccess) return r;
              break;
            }
          }

          completelyOut = monoCurve.lastY >= clip.y1 ? 1 : 0;
          if (completelyOut != 0) {
            final xClipped = _min(
                monoCurve.firstX +
                    (clip.y1 - monoCurve.firstY) *
                        dxDivDy(monoCurve.lastX - monoCurve.firstX,
                            monoCurve.lastY - monoCurve.firstY),
                clip.x1);
            r = appender.addLine(xClipped, clip.y1);
            if (r != BLResultCode.kSuccess) return r;

            completelyOut = 0;
            break;
          }

          r = appender.addLine(monoCurve.lastX, monoCurve.lastY);
          if (r != BLResultCode.kSuccess) return r;
          if (!monoCurve.canPop()) break;
          monoCurve.pop();
        }
        appender.close();
        completelyOut <<= ClipShift.kX1;
      }
    } else {
      // Right-To-Left
      // <------------
      //
      //        __...
      //    _.--
      //  _*
      monoCurve.boundRightToLeft();

      // Entry point of the "after x1" loop (`_kFlatDone` = not entered) and
      // of the visible loop (`_kFlatDone` = not entered).
      var afterX1 = _kFlatDone;
      var visible = _kFlatDone;

      if (yStart < clip.y0) {
        yStart = clip.y0;
        for (;;) {
          // CLIPPED OUT: Above ClipBox.y0
          // -----------------------------

          completelyOut = monoCurve.firstX <= clip.x0 ? 1 : 0;
          if (completelyOut != 0) break;

          if (!monoCurve.isFlat()) {
            monoCurve.split();

            if (monoCurve.midPointY <= clip.y0) {
              monoCurve.discardAndAdvance();
              continue;
            }

            if (monoCurve.canPush()) {
              monoCurve.push();
              continue;
            }
          }

          if (monoCurve.lastY > clip.y0) {
            // The `completely_out` value will only be used if there is no
            // curve to be popped from the stack. In that case it's
            // important to be `1` as we have to accumulate the border.
            completelyOut = monoCurve.lastX > clip.x1 ? 1 : 0;
            if (completelyOut != 0) {
              afterX1 = _kRightToLeftAfterX1Pop;
              break;
            }

            final xClipped = monoCurve.firstX +
                (clip.y0 - monoCurve.firstY) *
                    dxDivDy(monoCurve.lastX - monoCurve.firstX,
                        monoCurve.lastY - monoCurve.firstY);
            if (xClipped >= clip.x1) {
              afterX1 = _kRightToLeftAfterX1Clip;
              break;
            }

            completelyOut = xClipped <= clip.x0 ? 1 : 0;
            if (completelyOut != 0) break;

            r = appender.openAt(xClipped, clip.y0);
            if (r != BLResultCode.kSuccess) return r;
            visible = _kRightToLeftAddLine;
            break;
          }

          if (!monoCurve.canPop()) break;

          monoCurve.pop();
        }
        if (afterX1 == _kFlatDone && visible == _kFlatDone) {
          completelyOut <<= ClipShift.kX0;
        }
      } else if (yStart < clip.y1) {
        if (monoCurve.firstX > clip.x1) {
          // CLIPPED OUT: After ClipBox.x1
          // ------------------------------
          afterX1 = _kFlatLoopTop; // Loop start.
        } else if (monoCurve.firstX > clip.x0) {
          // VISIBLE CASE
          // ------------

          r = appender.openAt(monoCurve.firstX, monoCurve.firstY);
          if (r != BLResultCode.kSuccess) return r;
          visible = _kFlatLoopTop; // Loop start.
        } else {
          completelyOut = ClipFlags.kX0;
        }
      } else {
        // Below bottom or invalid, ignore this part...
      }

      if (afterX1 != _kFlatDone) {
        var entry = afterX1;
        for (;;) {
          if (entry == _kFlatLoopTop) {
            completelyOut = monoCurve.firstY >= clip.y1 ? 1 : 0;
            if (completelyOut != 0) break;

            if (!monoCurve.isFlat()) {
              monoCurve.split();

              if (monoCurve.midPointX >= clip.x1) {
                monoCurve.discardAndAdvance();
                continue;
              }

              if (monoCurve.canPush()) {
                monoCurve.push();
                continue;
              }
            }

            if (monoCurve.lastX < clip.x1) {
              entry = _kRightToLeftAfterX1Clip;
            } else {
              completelyOut = monoCurve.lastY >= yEnd ? 1 : 0;
              if (completelyOut != 0) break;
              entry = _kRightToLeftAfterX1Pop;
            }
          }

          if (entry == _kRightToLeftAfterX1Clip) {
            // RightToLeft_AfterX1_Clip:
            final yClipped = monoCurve.firstY +
                (clip.x1 - monoCurve.firstX) *
                    dyDivDx(monoCurve.lastX - monoCurve.firstX,
                        monoCurve.lastY - monoCurve.firstY);
            completelyOut = yClipped >= yEnd ? 1 : 0;

            if (completelyOut != 0) break;

            if (yStart < yClipped) {
              r = accumulateRightBorderSigned(yStart, yClipped, signBit);
              if (r != BLResultCode.kSuccess) return r;
            }

            r = appender.openAt(clip.x1, yClipped);
            if (r != BLResultCode.kSuccess) return r;
            visible = _kRightToLeftAddLine;
            break;
          }

          // RightToLeft_AfterX1_Pop:
          entry = _kFlatLoopTop;
          if (!monoCurve.canPop()) break;

          monoCurve.pop();
        }
        if (visible == _kFlatDone) completelyOut <<= ClipShift.kX1;
      }

      if (visible != _kFlatDone) {
        var entry = visible;
        for (;;) {
          if (entry == _kFlatLoopTop) {
            if (!monoCurve.isFlat()) {
              monoCurve.split();

              if (monoCurve.canPush()) {
                monoCurve.push();
                continue;
              }
            }
          }
          entry = _kFlatLoopTop;

          // RightToLeft_AddLine:
          completelyOut = monoCurve.lastX < clip.x0 ? 1 : 0;
          if (completelyOut != 0) {
            final yClipped = monoCurve.firstY +
                (clip.x0 - monoCurve.firstX) *
                    dyDivDx(monoCurve.lastX - monoCurve.firstX,
                        monoCurve.lastY - monoCurve.firstY);
            if (yClipped <= yEnd) {
              yStart = yClipped;
              r = appender.addLine(clip.x0, yClipped);
              if (r != BLResultCode.kSuccess) return r;
              break;
            }
          }

          completelyOut = monoCurve.lastY >= clip.y1 ? 1 : 0;
          if (completelyOut != 0) {
            final xClipped = _max(
                monoCurve.firstX +
                    (clip.y1 - monoCurve.firstY) *
                        dxDivDy(monoCurve.lastX - monoCurve.firstX,
                            monoCurve.lastY - monoCurve.firstY),
                clip.x0);
            r = appender.addLine(xClipped, clip.y1);
            if (r != BLResultCode.kSuccess) return r;

            completelyOut = 0;
            break;
          }

          r = appender.addLine(monoCurve.lastX, monoCurve.lastY);
          if (r != BLResultCode.kSuccess) return r;
          if (!monoCurve.canPop()) break;
          monoCurve.pop();
        }
        appender.close();
        completelyOut <<= ClipShift.kX0;
      }
    }

    if (completelyOut != 0 && yStart < yEnd) {
      r = (completelyOut & ClipFlags.kX0) != 0
          ? accumulateLeftBorderSigned(yStart, yEnd, signBit)
          : accumulateRightBorderSigned(yStart, yEnd, signBit);
      if (r != BLResultCode.kSuccess) return r;
    }

    return BLResultCode.kSuccess;
  }

  // Raw Edge Building
  // -----------------

  /// `has_space_in_edge_vector()`.
  @pragma('vm:prefer-inline')
  bool hasSpaceInEdgeVector() => _ptr != _end;

  /// `ascending_open()`.
  ///
  /// NOTE: Upstream propagates `BL_ERROR_OUT_OF_MEMORY` from the arena; the
  /// Dart arena can't fail (it throws), so the `*_open()` / `*_checked()`
  /// functions return nothing / always succeed.
  @pragma('vm:prefer-inline')
  void ascendingOpen() {
    _arena.ensure(kMinEdgeSize);
    _mem = _arena.mem;
    _ptr = _arena.end;
    _end = _arena.ptr + EdgeVector.kPts;
  }

  /// `ascending_add_unsafe(x, y)`.
  @pragma('vm:prefer-inline')
  void ascendingAddUnsafe(int x, int y) {
    assert(hasSpaceInEdgeVector());
    final p = _ptr - 2;
    _ptr = p;
    _mem[p] = x;
    _mem[p + 1] = y;
  }

  /// `ascending_add_checked(x, y, sign_bit = 1)`.
  @pragma('vm:prefer-inline')
  BLResult ascendingAddChecked(int x, int y, [int signBit = 1]) {
    if (!hasSpaceInEdgeVector()) {
      final last = ascendingLast();
      final lastX = _mem[last];
      final lastY = _mem[last + 1];
      ascendingClose(signBit);
      ascendingOpen();
      _ptr -= 2;
      _mem[_ptr] = lastX;
      _mem[_ptr + 1] = lastY;
    }

    final p = _ptr - 2;
    _ptr = p;
    _mem[p] = x;
    _mem[p + 1] = y;
    return BLResultCode.kSuccess;
  }

  /// `ascending_close(sign_bit = 1)`.
  @pragma('vm:prefer-inline')
  void ascendingClose([int signBit = 1]) {
    assert(signBit <= 1);

    final edge = _ptr - _kEdgeOffsetW;
    _mem[edge + EdgeVector.kCountAndSign] =
        packCountAndSignBit((_arena.end - _ptr) >> 1, signBit);
    _arena.setEnd(edge);
    _linkEdge(edge, _mem[_ptr + 1]);
  }

  /// `ascending_last()`.
  @pragma('vm:prefer-inline')
  int ascendingLast() => _ptr;

  /// `descending_open()`.
  @pragma('vm:prefer-inline')
  void descendingOpen() {
    _arena.ensure(kMinEdgeSize);
    _mem = _arena.mem;
    _ptr = _arena.ptr + EdgeVector.kPts;
    _end = _arena.end;
  }

  /// `descending_add_unsafe(x, y)`.
  @pragma('vm:prefer-inline')
  void descendingAddUnsafe(int x, int y) {
    assert(hasSpaceInEdgeVector());
    final p = _ptr;
    _mem[p] = x;
    _mem[p + 1] = y;
    _ptr = p + 2;
  }

  /// `descending_add_checked(x, y, sign_bit = 0)`.
  @pragma('vm:prefer-inline')
  BLResult descendingAddChecked(int x, int y, [int signBit = 0]) {
    assert(_arena.ptr + EdgeVector.kPts == _ptr || _mem[_ptr - 1] <= y);

    if (!hasSpaceInEdgeVector()) {
      final last = descendingLast();
      final lastX = _mem[last];
      final lastY = _mem[last + 1];
      descendingClose(signBit);
      descendingOpen();
      _mem[_ptr] = lastX;
      _mem[_ptr + 1] = lastY;
      _ptr += 2;
    }

    final p = _ptr;
    _mem[p] = x;
    _mem[p + 1] = y;
    _ptr = p + 2;
    return BLResultCode.kSuccess;
  }

  /// `descending_close(sign_bit = 0)`.
  @pragma('vm:prefer-inline')
  void descendingClose([int signBit = 0]) {
    final edge = _arena.ptr;
    _mem[edge + EdgeVector.kCountAndSign] =
        packCountAndSignBit((_ptr - (edge + EdgeVector.kPts)) >> 1, signBit);
    _arena.setPtr(_ptr);
    _linkEdge(edge, _mem[edge + EdgeVector.kPts + 1]);
  }

  /// `descending_cancel()`.
  @pragma('vm:prefer-inline')
  void descendingCancel() {
    // Nothing needed here...
  }

  /// `descending_first()`.
  @pragma('vm:prefer-inline')
  int descendingFirst() => _arena.ptr + EdgeVector.kPts;

  /// `descending_last()`.
  @pragma('vm:prefer-inline')
  int descendingLast() => _ptr - 2;

  /// `_link_edge(edge, y0)`.
  @pragma('vm:prefer-inline')
  void _linkEdge(int edge, int y0) {
    final bandId = (y0 & 0xFFFFFFFF) >>> _fixedBandHeightShift;
    assert(bandId < _storage.bandCount);

    // EdgeList::append(edge).
    final bandEdges = _bandEdges;
    _mem[edge + EdgeVector.kNext] = 0;
    final i = bandId * 2;
    if (bandEdges[i + 1] == 0) {
      bandEdges[i] = edge;
      bandEdges[i + 1] = edge;
    } else {
      _mem[bandEdges[i + 1] + EdgeVector.kNext] = edge;
      bandEdges[i + 1] = edge;
    }
  }

  // Border Accumulation
  // -------------------

  /// `reset_border_accumulators()`.
  void resetBorderAccumulators() {
    _borderAccX0Y0 = _borderAccX0Y1;
    _borderAccX1Y0 = _borderAccX1Y1;
  }

  /// `flush_border_accumulators()`.
  BLResult flushBorderAccumulators() => _emitLeftBorder() | _emitRightBorder();

  /// `accumulate_left_border(y0, y1)`.
  BLResult accumulateLeftBorder(double y0, double y1) {
    if (_borderAccX0Y1 == y0) {
      _borderAccX0Y1 = y1;
      return BLResultCode.kSuccess;
    }

    final r = _emitLeftBorder();
    if (r != BLResultCode.kSuccess) return r;
    _borderAccX0Y0 = y0;
    _borderAccX0Y1 = y1;
    return BLResultCode.kSuccess;
  }

  /// `accumulate_left_border(y0, y1, sign_bit)`.
  BLResult accumulateLeftBorderSigned(double y0, double y1, int signBit) {
    if (signBit != 0) return accumulateLeftBorder(y1, y0);
    return accumulateLeftBorder(y0, y1);
  }

  /// `accumulate_right_border(y0, y1)`.
  BLResult accumulateRightBorder(double y0, double y1) {
    if (_borderAccX1Y1 == y0) {
      _borderAccX1Y1 = y1;
      return BLResultCode.kSuccess;
    }

    final r = _emitRightBorder();
    if (r != BLResultCode.kSuccess) return r;
    _borderAccX1Y0 = y0;
    _borderAccX1Y1 = y1;
    return BLResultCode.kSuccess;
  }

  /// `accumulate_right_border(y0, y1, sign_bit)`.
  BLResult accumulateRightBorderSigned(double y0, double y1, int signBit) {
    if (signBit != 0) return accumulateRightBorder(y1, y0);
    return accumulateRightBorder(y0, y1);
  }

  BLResult _emitLeftBorder() {
    final accY0 = Math.truncToInt(_borderAccX0Y0);
    final accY1 = Math.truncToInt(_borderAccX0Y1);

    if (accY0 == accY1) return BLResultCode.kSuccess;

    final minY = _minI(accY0, accY1);
    final maxY = _maxI(accY0, accY1);

    _bboxY0 = _minI(_bboxY0, minY);
    _bboxY1 = _maxI(_bboxY1, maxY);

    return addClosedLine(
        clipBoxI.x0, minY, clipBoxI.x0, maxY, accY0 > accY1 ? 1 : 0);
  }

  BLResult _emitRightBorder() {
    final accY0 = Math.truncToInt(_borderAccX1Y0);
    final accY1 = Math.truncToInt(_borderAccX1Y1);

    if (accY0 == accY1) return BLResultCode.kSuccess;

    final minY = _minI(accY0, accY1);
    final maxY = _maxI(accY0, accY1);

    _bboxY0 = _minI(_bboxY0, minY);
    _bboxY1 = _maxI(_bboxY1, maxY);

    return addClosedLine(
        clipBoxI.x1, minY, clipBoxI.x1, maxY, accY0 > accY1 ? 1 : 0);
  }

  /// `dx_div_dy(d)`.
  @pragma('vm:prefer-inline')
  static double dxDivDy(double dx, double dy) => dx / dy;

  /// `dy_div_dx(d)`.
  @pragma('vm:prefer-inline')
  static double dyDivDx(double dx, double dy) => dy / dx;
}
