// Port of blend2d/core/pathstroke.cpp and pathstroke_p.h: the path stroker
// (`bl::PathInternal::stroke_path()` / `PathStroker`). `BLStrokeOptions` and
// the stroke enums are declared in path.h (path.dart).
//
// The stroker produces, for each figure of the input, the A path (outer /
// left offset + end cap), the B path (inner / right offset, to be reversed)
// and the C path (start cap) and passes them to a sink
// ([appendStrokedPathSink] joins them into the output path). Upstream
// doesn't implement dashing (`dash_array` is not used).
//
// Points are kept as scalar `x`/`y` pairs (upstream's `BLPoint` temporaries)
// so the stroker never allocates per vertex.
import 'dart:typed_data';

import '../geometry/bezier.dart';
import '../support/math.dart';
import 'api.dart';
import 'path.dart';
import 'result.dart';

// bl::Path - Stroke - Constants
// =============================

// Default minimum miter-join length that always bypasses any other
// join-type. The reason behind this is to prevent emitting very small line
// segments in case that normals of joining segments are almost equal.
const double _kStrokeMiterMinimum = 1e-10;
const double _kStrokeMiterMinimumSq =
    _kStrokeMiterMinimum * _kStrokeMiterMinimum;

// Minimum length for a line/curve the stroker will accept. If the segment is
// smaller than this it would be skipped.
const double _kStrokeLengthEpsilon = 1e-10;
const double _kStrokeLengthEpsilonSq =
    _kStrokeLengthEpsilon * _kStrokeLengthEpsilon;

const double _kStrokeCollinearityEpsilon = 1e-10;

const double _kStrokeCuspTThreshold = 1e-10;
const double _kStrokeDegenerateFlatness = 1e-6;

// Epsilon used to split quadratic bezier curves during offsetting.
const double _kOffsetQuadEpsilonT = 1e-5;

// Minimum vertices that would be required for any join + additional line.
//
// Calculated from:
//   JOIN:
//     bevel: 1 vertex
//     miter: 3 vertices
//     round: 7 vertices (2 cubics at most)
//   ADDITIONAL:
//     end-point: 1 vertex
//     line-to  : 1 vertex
const int _kStrokeMaxJoinVertices = 9;

// bl::Path - Stroke - Tables
// ==========================

/// `cap_vertex_count_table`.
final Uint8List _capVertexCountTable = Uint8List.fromList(const [
  1, // BUTT
  3, // SQUARE
  6, // ROUND
  8, // ROUND_REV
  2, // TRIANGLE
  4, // TRIANGLE_REV
]);

// bl::Path - Stroke - Utilities
// =============================

const int _kSideA = 0;
const int _kSideB = 1;

@pragma('vm:prefer-inline')
int _oppositeSide(int side) => 1 - side;

/// `side_from_normals(n0, n1)`: `cross(n0, n1) >= 0`.
@pragma('vm:prefer-inline')
int _sideFromNormals(double n0x, double n0y, double n1x, double n1y) =>
    (n0x * n1y - n0y * n1x) >= 0 ? 1 : 0;

@pragma('vm:prefer-inline')
int _sanityStrokeCap(int cap) =>
    cap <= BLStrokeCap.kMaxValue ? cap : BLStrokeCap.kButt;

@pragma('vm:prefer-inline')
bool _isMiterJoinCategory(int joinType) =>
    joinType == BLStrokeJoin.kMiterClip ||
    joinType == BLStrokeJoin.kMiterBevel ||
    joinType == BLStrokeJoin.kMiterRound;

int _miterJoinToSimpleJoin(int joinType) {
  if (joinType == BLStrokeJoin.kMiterBevel) {
    return BLStrokeJoin.kBevel;
  } else if (joinType == BLStrokeJoin.kMiterRound) {
    return BLStrokeJoin.kRound;
  } else {
    return joinType;
  }
}

/// `test_inner_join_intersecion(a0, a1, b0, b1, join)`.
@pragma('vm:prefer-inline')
bool _testInnerJoinIntersection(double a0x, double a0y, double a1x, double a1y,
    double b0x, double b0y, double b1x, double b1y, double jx, double jy) {
  final minX = blMax(blMin(a0x, a1x), blMin(b0x, b1x));
  final minY = blMax(blMin(a0y, a1y), blMin(b0y, b1y));
  final maxX = blMin(blMax(a0x, a1x), blMax(b0x, b1x));
  final maxY = blMin(blMax(a0y, a1y), blMax(b0y, b1y));

  return (jx >= minX) & (jy >= minY) & (jx <= maxX) & (jy <= maxY);
}

/// `dull_angle_arc_to(appender, p0, pa, pb, intersection)`.
void _dullAngleArcTo(PathAppender appender, double p0x, double p0y, double pax,
    double pay, double pbx, double pby, double ix, double iy) {
  final pmx = (pax + pbx) * 0.5;
  final pmy = (pay + pby) * 0.5;

  final w =
      blSqrt(_magnitude(p0x - pmx, p0y - pmy) / _magnitude(p0x - ix, p0y - iy));
  final a = 4 * w / (3.0 * (1.0 + w));

  final c0x = pax + a * (ix - pax);
  final c0y = pay + a * (iy - pay);
  final c1x = pbx + a * (ix - pbx);
  final c1y = pby + a * (iy - pby);

  appender.cubicTo(c0x, c0y, c1x, c1y, pbx, pby);
}

@pragma('vm:prefer-inline')
double _magnitude(double x, double y) => blSqrt(x * x + y * y);

// bl::Path - Stroke - Implementation
// ==================================

const int _kFlagIsOpen = 0x01;
const int _kFlagIsClosed = 0x02;

const int _kActionNone = 0;
const int _kActionLineTo = 1;
const int _kActionSmoothPolyTo = 2;
const int _kActionBreak = 3;

/// `PathStroker`.
final class PathStroker {
  // Stroke input.
  final PathIterator _iter;

  // Stroke options.
  final BLStrokeOptions _options;
  final BLApproximationOptions _approx;

  // Side data (A and B, outer/inner).
  final List<BLPath> _sidePath;
  final List<int> _sideFigureOffset = [0, 0];
  final List<PathAppender> _sideAppender = [PathAppender(), PathAppender()];
  final Float64List _sideD = Float64List(2);
  final Float64List _sideD2 = Float64List(2);

  /// Miter limit possibly clamped to a safe range.
  double _miterLimit = 0.0;

  /// Miter limit squared.
  double _miterLimitSq = 0.0;

  /// Simplified join type.
  int _joinType;

  // Stroke output.
  final BLPath _cPath;

  // Global state.
  double _p0x = 0.0, _p0y = 0.0; // Current point.
  double _n0x = 0.0, _n0y = 0.0; // Unit normal of `_p0`.
  double _pInitialX = 0.0, _pInitialY = 0.0; // Initial point (MoveTo).
  double _nInitialX = 0.0, _nInitialY = 0.0; // Unit normal of `_pInitial`.
  int _flags = 0; // Work flags.

  // Scratch buffers (no allocation per segment).
  final Float64List _polyPts = Float64List(8);
  final Float64List _cubic = Float64List(14);
  final Float64List _approxScratch = Float64List(24);
  final Float64List _quadTs = Float64List(3);
  final QuadCurveTsIter _quadIter = QuadCurveTsIter();
  final Float64List _quadPart = Float64List(6);
  final Float64List _tmp = Float64List(2);
  late final CubicApproximateCallback _offsetQuadSink = offsetQuad;

  PathStroker(BLPathView input, BLStrokeOptions options,
      BLApproximationOptions approx, BLPath a, BLPath b, BLPath c)
      : _iter = PathIterator.ofView(input),
        _options = options,
        _approx = approx,
        _joinType = options.join,
        _sidePath = [a, b],
        _cPath = c {
    _sideD[0] = options.width * 0.5;
    _sideD2[0] = options.width;
    _sideD[1] = -_sideD[0];
    _sideD2[1] = -_sideD2[0];

    // Initialize miter calculation options. What we do here is to change
    // `_join_type` to a value that would be easier for us to use during
    // joining. We always honor `_miter_limit_sq` even when the `_join_type`
    // is not miter to prevent emitting very small line segments next to next
    // other, which saves vertices and also prevents border cases in
    // additional processing.
    if (_isMiterJoinCategory(_joinType)) {
      // Simplify miter-join type to non-miter join, if possible.
      _joinType = _miterJoinToSimpleJoin(_joinType);

      // Final miter limit is `0.5 * width * miter_limit`.
      _miterLimit = d * options.miterLimit;
      _miterLimitSq = square(_miterLimit);
    } else {
      _miterLimit = _kStrokeMiterMinimum;
      _miterLimitSq = _kStrokeMiterMinimumSq;
    }
  }

  bool get isOpen => (_flags & _kFlagIsOpen) != 0;
  bool get isClosed => (_flags & _kFlagIsClosed) != 0;

  double get d => _sideD[0];
  double get d2 => _sideD2[0];

  BLPath get aPath => _sidePath[_kSideA];
  BLPath get bPath => _sidePath[_kSideB];
  BLPath get cPath => _cPath;

  PathAppender get aOut => _sideAppender[_kSideA];
  PathAppender get bOut => _sideAppender[_kSideB];

  @pragma('vm:prefer-inline')
  PathAppender _outerAppender(int side) => _sideAppender[side];

  @pragma('vm:prefer-inline')
  PathAppender _innerAppender(int side) => _sideAppender[_oppositeSide(side)];

  @pragma('vm:prefer-inline')
  BLResult _ensureAppendersCapacity(int aRequired, int bRequired) {
    final ok =
        aOut.remainingSize >= aRequired && bOut.remainingSize >= bRequired;

    if (ok) return BLResultCode.kSuccess;

    return aOut.ensure(aPath, aRequired) | bOut.ensure(bPath, bRequired);
  }

  /// `stroke(sink, user_data)`.
  BLResult stroke(BLPathStrokeSinkFunc sink, Object? userData) {
    final iter = _iter;
    final cmdData = iter.cmdData;
    final vtx = iter.vtxData;

    var figureStartIdx = 0;
    final estimatedSize = iter.remainingForward * 2;

    var r = aPath.reserve(aPath.size + estimatedSize);
    if (r != BLResultCode.kSuccess) return r;

    while (!iter.atEnd) {
      // Start of the figure.
      var figureStartCmd = iter.cmd;
      if (cmdData[iter.cmd] != BLPathCmd.kMove) {
        if (cmdData[iter.cmd] != BLPathCmd.kClose) {
          return BLResultCode.kErrorInvalidGeometry;
        }

        iter.cmd++;
        continue;
      }

      figureStartIdx += iter.cmd - figureStartCmd;
      figureStartCmd = iter.cmd;

      _sideFigureOffset[_kSideA] = _sidePath[_kSideA].size;
      r = aOut.begin(aPath, BLModifyOp.kAppendGrow, iter.remainingForward);
      if (r != BLResultCode.kSuccess) return r;
      r = bOut.begin(bPath, BLModifyOp.kAssignGrow, 48);
      if (r != BLResultCode.kSuccess) return r;

      final polyPts = _polyPts;
      var polySize = 0;

      _p0x = vtx[iter.cmd * 2];
      _p0y = vtx[iter.cmd * 2 + 1];
      _pInitialX = _p0x;
      _pInitialY = _p0y;
      _flags = 0;

      // Content of the figure.
      iter.cmd++;
      while (!iter.atEnd) {
        r = _ensureAppendersCapacity(
            _kStrokeMaxJoinVertices, _kStrokeMaxJoinVertices);
        if (r != BLResultCode.kSuccess) return r;

        var cmd = cmdData[iter.cmd]; // Next command.
        // Next line-to or control point.
        var p1x = vtx[iter.cmd * 2];
        var p1y = vtx[iter.cmd * 2 + 1];

        var action = _kActionNone;

        if (cmd == BLPathCmd.kOn) {
          // Line command, collinear curve converted to line or close of the
          // figure.
          iter.cmd++;
          action = _kActionLineTo;
        } else if (cmd == BLPathCmd.kQuad) {
          // Quadratic curve segment.
          iter.cmd += 2;
          if (iter.afterEnd) return BLResultCode.kErrorInvalidGeometry;

          final quad = iter.cmd - 3;
          final p2x = vtx[(quad + 2) * 2];
          final p2y = vtx[(quad + 2) * 2 + 1];
          final v2x = p2x - p1x;
          final v2y = p2y - p1y;

          final v1x = p1x - _p0x;
          final v1y = p1y - _p0y;
          final v1m = _magnitude(v1x, v1y);
          final n1x = -(v1y / v1m);
          final n1y = v1x / v1m;

          final cm = v2x * v1y - v2y * v1x;
          if (blAbs(cm) <= _kStrokeCollinearityEpsilon) {
            // All points are [almost] collinear (degenerate case).
            final dot = (-v1x) * v2x + (-v1y) * v2y;

            // Check if control point lies outside of the start/end points.
            var cusp = false;
            if (dot > 0.0) {
              // Rotate all points to x-axis.
              final r1 = (p1x - _p0x) * v1x + (p1y - _p0y) * v1y;
              final r2 = (p2x - _p0x) * v1x + (p2y - _p0y) * v1y;

              // Parameter of the cusp if it's within (0, 1).
              final t = r1 / (2.0 * r1 - r2);
              if (t > 0.0 && t < 1.0) {
                quadEvaluate(vtx, quad, t, polyPts, 0);
                polyPts[2] = p2x;
                polyPts[3] = p2y;
                polySize = 2;
                action = _kActionSmoothPolyTo;
                cusp = true;
              }
            }

            if (!cusp) {
              // Collinear without cusp => straight line.
              p1x = p2x;
              p1y = p2y;
              action = _kActionLineTo;
            }
          } else if (v1x * v1x + v1y * v1y < _kStrokeLengthEpsilonSq ||
              v2x * v2x + v2y * v2y < _kStrokeLengthEpsilonSq) {
            // Very small curve segment => straight line.
            p1x = p2x;
            p1y = p2y;
            action = _kActionLineTo;
          } else {
            if (!isOpen) {
              r = _openCurve(n1x, n1y);
            } else {
              r = _joinCurve(n1x, n1y);
            }
            if (r != BLResultCode.kSuccess) return r;

            r = offsetQuad(vtx, iter.cmd - 3);
            if (r != BLResultCode.kSuccess) return r;
          }
        } else if (cmd == BLPathCmd.kCubic) {
          // Cubic curve segment.
          iter.cmd += 3;
          if (iter.afterEnd) return BLResultCode.kErrorInvalidGeometry;

          final p = _cubic;

          var cusp = 0;

          p[0] = _p0x;
          p[1] = _p0y;
          p[2] = vtx[(iter.cmd - 3) * 2];
          p[3] = vtx[(iter.cmd - 3) * 2 + 1];
          p[4] = vtx[(iter.cmd - 2) * 2];
          p[5] = vtx[(iter.cmd - 2) * 2 + 1];
          p[6] = vtx[(iter.cmd - 1) * 2];
          p[7] = vtx[(iter.cmd - 1) * 2 + 1];

          var handled = false;

          // Check if the curve is flat enough to be potentially degenerate.
          if (isCubicFlat(p, 0, _kStrokeDegenerateFlatness)) {
            final dot1 =
                (p[0] - p[2]) * (p[6] - p[2]) + (p[1] - p[3]) * (p[7] - p[3]);
            final dot2 =
                (p[0] - p[4]) * (p[6] - p[4]) + (p[1] - p[5]) * (p[7] - p[5]);

            if (!(dot1 < 0.0) || !(dot2 < 0.0)) {
              // Rotate all points to x-axis.
              final tg = _tmp;
              cubicStartTangent(p, 0, tg, 0);
              final rx = tg[0], ry = tg[1];

              final r1 = (p[2] - p[0]) * rx + (p[3] - p[1]) * ry;
              final r2 = (p[4] - p[0]) * rx + (p[5] - p[1]) * ry;
              final r3 = (p[6] - p[0]) * rx + (p[7] - p[1]) * ry;

              final a = 1.0 / (3.0 * r1 - 3.0 * r2 + r3);
              final b = 2.0 * r1 - r2;
              final s = blSqrt(r2 * (r2 - r1) - r1 * (r3 - r1));

              // Parameters of the cusps.
              final t1 = a * (b - s);
              final t2 = a * (b + s);

              // Offset the first and second cusps (if they exist).
              polySize = 0;
              if (t1 > _kStrokeCuspTThreshold &&
                  t1 < 1.0 - _kStrokeCuspTThreshold) {
                cubicEvaluate(p, 0, t1, polyPts, polySize++);
              }

              if (t2 > _kStrokeCuspTThreshold &&
                  t2 < 1.0 - _kStrokeCuspTThreshold) {
                cubicEvaluate(p, 0, t2, polyPts, polySize++);
              }

              if (polySize == 0) {
                p1x = p[6];
                p1y = p[7];
                action = _kActionLineTo;
              } else {
                polyPts[polySize * 2] = p[6];
                polyPts[polySize * 2 + 1] = p[7];
                polySize++;
                action = _kActionSmoothPolyTo;
              }
            } else {
              p1x = p[6];
              p1y = p[7];
              action = _kActionLineTo;
            }
            handled = true;
          } else {
            final tg = _tmp;
            getCubicInflectionParameter(p, 0, tg);
            final tCusp = tg[0];
            final tl = tg[1];

            if (tl == 0.0 && tCusp > 0.0 && tCusp < 1.0) {
              cubicSplit(p, 0, p, 0, p, 3);
              cusp = 1;
            }
          }

          if (!handled) {
            for (;;) {
              var v1x = p[2] - _p0x;
              var v1y = p[3] - _p0y;
              if (v1x == 0 && v1y == 0) {
                v1x = p[4] - _p0x;
                v1y = p[5] - _p0y;
              }
              final v1m = _magnitude(v1x, v1y);
              final n1x = -(v1y / v1m);
              final n1y = v1x / v1m;

              if (!isOpen) {
                r = _openCurve(n1x, n1y);
              } else if (cusp >= 0) {
                r = _joinCurve(n1x, n1y);
              } else {
                r = _joinCusp(n1x, n1y);
              }
              if (r != BLResultCode.kSuccess) return r;

              r = _offsetCubic(p);
              if (r != BLResultCode.kSuccess) return r;
              if (cusp <= 0) break;

              r = _ensureAppendersCapacity(
                  _kStrokeMaxJoinVertices, _kStrokeMaxJoinVertices);
              if (r != BLResultCode.kSuccess) return r;

              // Second part of the cubic after the cusp. We assign `-1` to
              // `cusp` so we can call `join_cusp()` later. This is a special
              // join that we need in this case.
              cusp = -1;
              for (var k = 0; k < 8; k++) {
                p[k] = p[6 + k];
              }
            }
          }
        } else {
          // Either invalid command or close of the figure. If the figure is
          // already closed it means that we have already jumped to `LineTo`
          // and we should terminate now. Otherwise we just encountered close
          // or something else which is not part of the current figure.
          if (isClosed) {
            action = _kActionBreak;
          } else if (cmd != BLPathCmd.kClose) {
            action = _kActionBreak;
          } else {
            // The figure is closed. We just jump to `LineTo` to minimize
            // inlining expansion and mark the figure as closed. Next time we
            // terminate on `is_closed()` condition above.
            _flags |= _kFlagIsClosed;
            p1x = _pInitialX;
            p1y = _pInitialY;
            action = _kActionLineTo;
          }
        }

        if (action == _kActionBreak) break;

        if (action == _kActionLineTo) {
          // LineTo:
          var v1x = p1x - _p0x;
          var v1y = p1y - _p0y;
          if (v1x * v1x + v1y * v1y < _kStrokeLengthEpsilonSq) continue;

          var v1m = _magnitude(v1x, v1y);
          var n1x = -(v1y / v1m);
          var n1y = v1x / v1m;
          if (!isOpen) {
            r = _openLineTo(p1x, p1y, n1x, n1y);
            if (r != BLResultCode.kSuccess) return r;
            continue;
          }

          for (;;) {
            r = _joinLineTo(p1x, p1y, n1x, n1y);
            if (r != BLResultCode.kSuccess) return r;

            if (iter.atEnd) break;

            r = _ensureAppendersCapacity(
                _kStrokeMaxJoinVertices, _kStrokeMaxJoinVertices);
            if (r != BLResultCode.kSuccess) return r;

            cmd = cmdData[iter.cmd];
            p1x = vtx[iter.cmd * 2];
            p1y = vtx[iter.cmd * 2 + 1];

            if (cmd != BLPathCmd.kOn) break;

            iter.cmd++;
            v1x = p1x - _p0x;
            v1y = p1y - _p0y;
            if (v1x * v1x + v1y * v1y < _kStrokeLengthEpsilonSq) break;

            v1m = _magnitude(v1x, v1y);
            n1x = -(v1y / v1m);
            n1y = v1x / v1m;
          }
          continue;
        }

        if (action == _kActionSmoothPolyTo) {
          // SmoothPolyTo:
          r = _smoothPolyTo(polyPts, polySize);
          if (r != BLResultCode.kSuccess) return r;
          continue;
        }
      }

      // Don't emit anything if the figure has no points (and thus no
      // direction).
      iter.cmd += isClosed ? 1 : 0;
      if (!isOpen) {
        aOut.done(aPath);
        bOut.done(bPath);
        continue;
      }

      if (isClosed) {
        // The figure is closed => the end result is two closed figures
        // without caps. In this case only paths A and B have a content, path
        // C will be empty and should be thus ignored by the sink.

        // Allocate space for the end join and close command.
        r = _ensureAppendersCapacity(
            _kStrokeMaxJoinVertices + 1, _kStrokeMaxJoinVertices + 1);
        if (r != BLResultCode.kSuccess) return r;

        r = _joinEndPoint(_nInitialX, _nInitialY);
        if (r != BLResultCode.kSuccess) return r;
        aOut.close();
        bOut.close();
        cPath.clear();
      } else {
        // The figure is open => the end result is a single figure with caps.
        // The paths contain the following:
        //   A - Offset of the figure and end cap.
        //   B - Offset of the figure that MUST BE reversed.
        //   C - Start cap (not reversed).
        final startCap = _sanityStrokeCap(_options.startCap);
        final endCap = _sanityStrokeCap(_options.endCap);

        r = aOut.ensure(aPath, _capVertexCountTable[endCap]);
        if (r != BLResultCode.kSuccess) return r;
        r = _addCap(aOut, _p0x, _p0y, bOut.vtxX(-1), bOut.vtxY(-1), endCap);
        if (r != BLResultCode.kSuccess) return r;

        final cOut = PathAppender();
        r = cOut.begin(
            cPath, BLModifyOp.kAssignGrow, _capVertexCountTable[startCap] + 1);
        if (r != BLResultCode.kSuccess) return r;
        final bv = bPath.vertexData;
        cOut.moveTo(bv[0], bv[1]);
        final av = aPath.vertexData;
        final ao = _sideFigureOffset[_kSideA] * 2;
        r = _addCap(cOut, _pInitialX, _pInitialY, av[ao], av[ao + 1], startCap);
        if (r != BLResultCode.kSuccess) return r;
        cOut.done(cPath);
      }

      aOut.done(aPath);
      bOut.done(bPath);

      // Call the path to the provided sink with resulting paths.
      final figureEndIdx = figureStartIdx + (iter.cmd - figureStartCmd);
      r = sink(aPath, bPath, cPath, figureStartIdx, figureEndIdx, userData);
      if (r != BLResultCode.kSuccess) return r;

      figureStartIdx = figureEndIdx;
    }

    return BLResultCode.kSuccess;
  }

  /// `open_line_to(p1, n1)`: opens a new figure with a line segment starting
  /// from the current point and ending at `p1`. The `n1` is a normal
  /// calculated from a unit vector of `p1 - _p0`.
  ///
  /// This function can only be called after we have at least two vertices
  /// that form the line. These vertices cannot be a single point as that
  /// would mean that we cannot calculate unit vector and then normal for the
  /// offset. This must be handled before calling `open_line_to()`.
  ///
  /// NOTE: Path cannot be open when calling this function.
  BLResult _openLineTo(double p1x, double p1y, double n1x, double n1y) {
    assert(!isOpen);
    final wx = n1x * d;
    final wy = n1y * d;

    aOut.moveTo(_p0x + wx, _p0y + wy);
    bOut.moveTo(_p0x - wx, _p0y - wy);

    _p0x = p1x;
    _p0y = p1y;
    _n0x = n1x;
    _n0y = n1y;
    _nInitialX = n1x;
    _nInitialY = n1y;

    aOut.lineTo(_p0x + wx, _p0y + wy);
    bOut.lineTo(_p0x - wx, _p0y - wy);

    _flags |= _kFlagIsOpen;
    return BLResultCode.kSuccess;
  }

  /// `join_line_to(p1, n1)`: joins line-to segment described by `p1` point
  /// and `n1` normal.
  BLResult _joinLineTo(double p1x, double p1y, double n1x, double n1y) {
    if (blEquals(_n0x, n1x) && blEquals(_n0y, n1y)) {
      // Collinear case - patch the previous point(s) if they connect lines.
      aOut.back(aOut.cmdAt(-2) <= BLPathCmd.kOn ? 1 : 0);
      bOut.back(bOut.cmdAt(-2) <= BLPathCmd.kOn ? 1 : 0);

      final w1x = n1x * d;
      final w1y = n1y * d;
      aOut.lineTo(p1x + w1x, p1y + w1y);
      bOut.lineTo(p1x - w1x, p1y - w1y);
    } else {
      final side = _sideFromNormals(_n0x, _n0y, n1x, n1y);
      final mx = _n0x + n1x;
      final my = _n0y + n1y;
      final sd = _sideD[side];
      final sd2 = _sideD2[side];
      final mm = mx * mx + my * my;
      final kx = mx * sd2 / mm;
      final ky = my * sd2 / mm;
      final w1x = n1x * sd;
      final w1y = n1y * sd;

      final outer = _sideAppender[side];
      final miterFlag = _outerJoin(outer, n1x, n1y, w1x, w1y, kx, ky, sd, sd2);
      outer.back(miterFlag);
      outer.lineTo(p1x + w1x, p1y + w1y);

      final inner = _sideAppender[_oppositeSide(side)];
      _innerJoinLineTo(inner, _p0x - w1x, _p0y - w1y, p1x - w1x, p1y - w1y,
          _p0x - kx, _p0y - ky);
      inner.lineTo(p1x - w1x, p1y - w1y);
    }

    _p0x = p1x;
    _p0y = p1y;
    _n0x = n1x;
    _n0y = n1y;
    return BLResultCode.kSuccess;
  }

  /// `open_curve(n0)`: opens a new figure at the current point `_p0`. The
  /// first vertex (MOVE) is calculated by offsetting `_p0` by the given unit
  /// normal `n0`.
  ///
  /// NOTE: Path cannot be open when calling this function.
  BLResult _openCurve(double n0x, double n0y) {
    assert(!isOpen);
    final wx = n0x * d;
    final wy = n0y * d;

    aOut.moveTo(_p0x + wx, _p0y + wy);
    bOut.moveTo(_p0x - wx, _p0y - wy);

    _n0x = n0x;
    _n0y = n0y;
    _nInitialX = n0x;
    _nInitialY = n0y;

    _flags |= _kFlagIsOpen;
    return BLResultCode.kSuccess;
  }

  /// `join_curve(n1)`: joins curve-to segment.
  BLResult _joinCurve(double n1x, double n1y) {
    // Collinear case - do nothing.
    if (blEquals(_n0x, n1x) && blEquals(_n0y, n1y))
      return BLResultCode.kSuccess;

    final side = _sideFromNormals(_n0x, _n0y, n1x, n1y);
    final mx = _n0x + n1x;
    final my = _n0y + n1y;
    final sd = _sideD[side];
    final sd2 = _sideD2[side];
    final mm = mx * mx + my * my;
    final kx = mx * sd2 / mm;
    final ky = my * sd2 / mm;
    final w1x = n1x * sd;
    final w1y = n1y * sd;

    _outerJoin(_outerAppender(side), n1x, n1y, w1x, w1y, kx, ky, sd, sd2);
    _innerJoinCurveTo(_innerAppender(side), _p0x - w1x, _p0y - w1y);

    _n0x = n1x;
    _n0y = n1y;
    return BLResultCode.kSuccess;
  }

  /// `join_cusp(n1)`.
  BLResult _joinCusp(double n1x, double n1y) {
    final side = _sideFromNormals(_n0x, _n0y, n1x, n1y);
    final sd = _sideD[side];
    final w1x = n1x * sd;
    final w1y = n1y * sd;

    _dullRoundJoin(_outerAppender(side), sd, _sideD2[side], w1x, w1y);
    _innerAppender(side).lineTo(_p0x - w1x, _p0y - w1y);

    _n0x = n1x;
    _n0y = n1y;
    return BLResultCode.kSuccess;
  }

  /// `join_cusp_and_line_to(n1, p1)`.
  BLResult _joinCuspAndLineTo(double n1x, double n1y, double p1x, double p1y) {
    final side = _sideFromNormals(_n0x, _n0y, n1x, n1y);
    final sd = _sideD[side];
    final w1x = n1x * sd;
    final w1y = n1y * sd;

    final outer = _outerAppender(side);
    _dullRoundJoin(outer, sd, _sideD2[side], w1x, w1y);
    outer.lineTo(p1x + w1x, p1y + w1y);

    final inner = _innerAppender(side);
    inner.lineTo(_p0x - w1x, _p0y - w1y);
    inner.lineTo(p1x - w1x, p1y - w1y);

    _n0x = n1x;
    _n0y = n1y;
    _p0x = p1x;
    _p0y = p1y;
    return BLResultCode.kSuccess;
  }

  /// `smooth_poly_to(poly, count)`.
  BLResult _smoothPolyTo(Float64List poly, int count) {
    assert(count >= 2);

    var p1x = poly[0];
    var p1y = poly[1];
    var v1x = p1x - _p0x;
    var v1y = p1y - _p0y;
    if (v1x * v1x + v1y * v1y < _kStrokeLengthEpsilonSq) {
      return BLResultCode.kSuccess;
    }

    var v1m = _magnitude(v1x, v1y);
    var n1x = -(v1y / v1m);
    var n1y = v1x / v1m;
    BLResult r;
    if (!isOpen) {
      r = _openLineTo(p1x, p1y, n1x, n1y);
    } else {
      r = _joinLineTo(p1x, p1y, n1x, n1y);
    }
    if (r != BLResultCode.kSuccess) return r;

    // We have already ensured vertices for `open_line_to()` and
    // `join_line_to()`, however, we need more vertices for consecutive joins
    // and line segments.
    final requiredCapacity = (count - 1) * _kStrokeMaxJoinVertices;
    r = _ensureAppendersCapacity(requiredCapacity, requiredCapacity);
    if (r != BLResultCode.kSuccess) return r;

    for (var i = 1; i < count; i++) {
      p1x = poly[i * 2];
      p1y = poly[i * 2 + 1];
      v1x = p1x - _p0x;
      v1y = p1y - _p0y;
      if (v1x * v1x + v1y * v1y < _kStrokeLengthEpsilonSq) continue;

      v1m = _magnitude(v1x, v1y);
      n1x = -(v1y / v1m);
      n1y = v1x / v1m;
      r = _joinCuspAndLineTo(n1x, n1y, p1x, p1y);
      if (r != BLResultCode.kSuccess) return r;
    }

    return BLResultCode.kSuccess;
  }

  /// `join_end_point(n1)`: joins end point that is only applied to closed
  /// figures.
  BLResult _joinEndPoint(double n1x, double n1y) {
    if (blEquals(_n0x, n1x) && blEquals(_n0y, n1y)) {
      // Collinear case - patch the previous point(s) if they connect lines.
      aOut.back(aOut.cmdAt(-2) <= BLPathCmd.kOn ? 1 : 0);
      bOut.back(bOut.cmdAt(-2) <= BLPathCmd.kOn ? 1 : 0);
      return BLResultCode.kSuccess;
    }

    final side = _sideFromNormals(_n0x, _n0y, n1x, n1y);
    final mx = _n0x + n1x;
    final my = _n0y + n1y;
    final sd = _sideD[side];
    final sd2 = _sideD2[side];
    final w1x = n1x * sd;
    final w1y = n1y * sd;
    final mm = mx * mx + my * my;
    final kx = mx * sd2 / mm;
    final ky = my * sd2 / mm;

    final outerImpl = _sidePath[side].impl;
    final outerStart = _sideFigureOffset[side];

    final outer = _outerAppender(side);
    final miterFlag = _outerJoin(outer, n1x, n1y, w1x, w1y, kx, ky, sd, sd2);

    // Shift the start point to be at the miter intersection and remove the
    // Line from the intersection to the start of the path if miter was
    // applied.
    if (miterFlag != 0) {
      if (outerImpl.commandData[outerStart + 1] == BLPathCmd.kOn) {
        outer.back();
        outerImpl.vertexData[outerStart * 2] = outer.vtxX(-1);
        outerImpl.vertexData[outerStart * 2 + 1] = outer.vtxY(-1);
        outer.back(outer.cmdAt(-2) <= BLPathCmd.kOn ? 1 : 0);
      }
    }

    final innerImpl = _sidePath[_oppositeSide(side)].impl;
    final innerStart = _sideFigureOffset[_oppositeSide(side)];

    if (innerImpl.commandData[innerStart + 1] <= BLPathCmd.kOn) {
      _innerJoinEndPoint(_innerAppender(side), innerImpl.vertexData, innerStart,
          _p0x - kx, _p0y - ky);
    }

    return BLResultCode.kSuccess;
  }

  /// `inner_join_curve_to(out, p1)`.
  @pragma('vm:prefer-inline')
  void _innerJoinCurveTo(PathAppender out, double p1x, double p1y) {
    out.lineTo(_p0x, _p0y);
    out.lineTo(p1x, p1y);
  }

  /// `inner_join_line_to(out, lineP0, lineP1, inner_pt)`.
  void _innerJoinLineTo(PathAppender out, double l0x, double l0y, double l1x,
      double l1y, double ix, double iy) {
    if (out.cmdAt(-2) <= BLPathCmd.kOn &&
        _testInnerJoinIntersection(out.vtxX(-2), out.vtxY(-2), out.vtxX(-1),
            out.vtxY(-1), l0x, l0y, l1x, l1y, ix, iy)) {
      out.setVtx(-1, ix, iy);
    } else {
      out.lineTo(_p0x, _p0y);
      out.lineTo(l0x, l0y);
    }
  }

  /// `inner_join_end_point(out, lineP0, lineP1, inner_pt)`: `lineP0` and
  /// `lineP1` are the vertices at [start] and `start + 1` of [lineVtx]
  /// (`lineP0` is written).
  void _innerJoinEndPoint(
      PathAppender out, Float64List lineVtx, int start, double ix, double iy) {
    final l0x = lineVtx[start * 2];
    final l0y = lineVtx[start * 2 + 1];
    final l1x = lineVtx[start * 2 + 2];
    final l1y = lineVtx[start * 2 + 3];
    if (out.cmdAt(-2) <= BLPathCmd.kOn &&
        _testInnerJoinIntersection(out.vtxX(-2), out.vtxY(-2), out.vtxX(-1),
            out.vtxY(-1), l0x, l0y, l1x, l1y, ix, iy)) {
      lineVtx[start * 2] = ix;
      lineVtx[start * 2 + 1] = iy;
      out.back(1);
    } else {
      out.lineTo(_p0x, _p0y);
      out.lineTo(l0x, l0y);
    }
  }

  /// `outer_join(appender, n1, w1, k, d, d2, miter_flag)`: calculates outer
  /// join to `pb`; returns the miter flag (`0` when not set).
  int _outerJoin(PathAppender appender, double n1x, double n1y, double w1x,
      double w1y, double kx, double ky, double d, double d2) {
    final pbx = _p0x + w1x;
    final pby = _p0y + w1y;

    if (kx * kx + ky * ky <= _miterLimitSq) {
      // Miter condition is met.
      appender.back(appender.cmdAt(-2) <= BLPathCmd.kOn ? 1 : 0);
      appender.lineTo(_p0x + kx, _p0y + ky);
      appender.lineTo(pbx, pby);

      return 1;
    }

    if (_joinType == BLStrokeJoin.kMiterClip) {
      var b2 = blAbs(kx * _n0y - ky * _n0x);

      // Avoid degenerate cases and NaN.
      if (b2 > 0) {
        b2 = b2 * _miterLimit / _magnitude(kx, ky);
      } else {
        b2 = _miterLimit;
      }

      appender.back(appender.cmdAt(-2) <= BLPathCmd.kOn ? 1 : 0);
      appender.lineTo(
          _p0x + d * _n0x - b2 * (-_n0y), _p0y + d * _n0y - b2 * _n0x);
      appender.lineTo(_p0x + d * n1x + b2 * (-n1y), _p0y + d * n1y + b2 * n1x);

      appender.lineTo(pbx, pby);
      return 1;
    }

    if (_joinType == BLStrokeJoin.kRound) {
      final pax = appender.vtxX(-1);
      final pay = appender.vtxY(-1);
      if ((_p0x - pax) * (_p0x - pbx) + (_p0y - pay) * (_p0y - pby) < 0.0) {
        // Dull angle.
        final ux = pbx - pax;
        final uy = pby - pay;
        final um = _magnitude(ux, uy);
        final n2x = -(uy / um);
        final n2y = ux / um;
        final mx = _n0x + n2x;
        final my = _n0y + n2y;
        final mm = mx * mx + my * my;
        final k0x = d2 * mx / mm;
        final k0y = d2 * my / mm;
        final qx = d * n2x;
        final qy = d * n2y;

        final pc1x = _p0x + k0x;
        final pc1y = _p0y + k0y;
        final pp1x = _p0x + qx;
        final pp1y = _p0y + qy;
        final pc2x = lerp(pc1x, pp1x, 2.0);
        final pc2y = lerp(pc1y, pp1y, 2.0);

        _dullAngleArcTo(appender, _p0x, _p0y, pax, pay, pp1x, pp1y, pc1x, pc1y);
        _dullAngleArcTo(appender, _p0x, _p0y, pp1x, pp1y, pbx, pby, pc2x, pc2y);
      } else {
        // Acute angle.
        final pmx = lerpHalf(pax, pbx);
        final pmy = lerpHalf(pay, pby);
        final pix = _p0x + kx;
        final piy = _p0y + ky;

        final w = blSqrt(_magnitude(pmx - _p0x, pmy - _p0y) /
            _magnitude(pix - _p0x, piy - _p0y));
        final a = 4.0 * w / (3.0 * (1.0 + w));

        final c0x = pax + a * (pix - pax);
        final c0y = pay + a * (piy - pay);
        final c1x = pbx + a * (pix - pbx);
        final c1y = pby + a * (piy - pby);

        appender.cubicTo(c0x, c0y, c1x, c1y, pbx, pby);
      }
      return 0;
    }

    // Bevel or unknown `_join_type`.
    appender.lineTo(pbx, pby);
    return 0;
  }

  /// `dull_round_join(out, d, d2, w1)`: calculates round join to `pb` (dull
  /// angle), only used by offsetting cusps.
  BLResult _dullRoundJoin(
      PathAppender out, double d, double d2, double w1x, double w1y) {
    final pax = out.vtxX(-1);
    final pay = out.vtxY(-1);
    final pbx = _p0x + w1x;
    final pby = _p0y + w1y;
    final ux = pbx - pax;
    final uy = pby - pay;
    final um = _magnitude(ux, uy);
    final n2x = -(uy / um);
    final n2y = ux / um;

    if (!n2x.isFinite) return BLResultCode.kSuccess;

    final mx = _n0x + n2x;
    final my = _n0y + n2y;
    final mm = mx * mx + my * my;
    final kx = mx * d2 / mm;
    final ky = my * d2 / mm;
    final qx = n2x * d;
    final qy = n2y * d;

    final pc1x = _p0x + kx;
    final pc1y = _p0y + ky;
    final pp1x = _p0x + qx;
    final pp1y = _p0y + qy;
    final pc2x = lerp(pc1x, pp1x, 2.0);
    final pc2y = lerp(pc1y, pp1y, 2.0);

    _dullAngleArcTo(out, _p0x, _p0y, pax, pay, pp1x, pp1y, pc1x, pc1y);
    _dullAngleArcTo(out, _p0x, _p0y, pp1x, pp1y, pbx, pby, pc2x, pc2y);
    return BLResultCode.kSuccess;
  }

  /// `offset_quad(bez)`: [bez] holds the quad at point index [bi].
  BLResult offsetQuad(Float64List bez, int bi) {
    final ts = _quadTs;
    var tn = quadOffsetCuspTs(bez, bi, d, ts);
    ts[tn++] = 1.0;

    final iter = _quadIter..reset(bez, bi, ts, tn);
    final m = _approx.offsetParameter;
    final part = _quadPart;

    do {
      for (;;) {
        final r = _ensureAppendersCapacity(2, 2);
        if (r != BLResultCode.kSuccess) return r;

        var t = quadParameterAtAngle(iter.part, 0, m);
        if (!(t > _kOffsetQuadEpsilonT && t < 1.0 - _kOffsetQuadEpsilonT)) {
          t = 1.0;
        }

        quadSplitAt(iter.part, 0, part, 0, iter.part, 0, t);
        _offsetQuadSimple(part[0], part[1], part[2], part[3], part[4], part[5]);

        if (t == 1.0) break;
      }
    } while (iter.next());

    return BLResultCode.kSuccess;
  }

  /// `offset_quad_simple(p0, p1, p2)`.
  void _offsetQuadSimple(
      double p0x, double p0y, double p1x, double p1y, double p2x, double p2y) {
    if (blEquals(p0x, p2x) && blEquals(p0y, p2y)) return;

    final v0x = p1x - p0x;
    final v0y = p1y - p0y;
    final v1x = p2x - p1x;
    final v1y = p2y - p1y;

    final p0NotP1 = !(blEquals(p0x, p1x) && blEquals(p0y, p1y));
    final p1NotP2 = !(blEquals(p1x, p2x) && blEquals(p1y, p2y));

    final u0x = p0NotP1 ? v0x : v1x;
    final u0y = p0NotP1 ? v0y : v1y;
    final u0m = _magnitude(u0x, u0y);
    final m0x = -(u0y / u0m);
    final m0y = u0x / u0m;

    final u2x = p1NotP2 ? v1x : v0x;
    final u2y = p1NotP2 ? v1y : v0y;
    final u2m = _magnitude(u2x, u2y);
    final m2x = -(u2y / u2m);
    final m2y = u2x / u2m;

    _p0x = p2x;
    _p0y = p2y;
    _n0x = m2x;
    _n0y = m2y;

    final mx = m0x + m2x;
    final my = m0y + m2y;
    final mm = mx * mx + my * my;
    final k1x = mx * d2 / mm;
    final k1y = my * d2 / mm;
    final k2x = m2x * d;
    final k2y = m2y * d;

    aOut.quadTo(p1x + k1x, p1y + k1y, p2x + k2x, p2y + k2y);
    bOut.quadTo(p1x - k1x, p1y - k1y, p2x - k2x, p2y - k2y);
  }

  /// `offset_cubic(bez)`.
  BLResult _offsetCubic(Float64List bez) => approximateCubicWithQuads(
      bez, 0, _approx.simplifyTolerance, _offsetQuadSink, _approxScratch);

  /// `add_cap(out, pivot, p1, cap_type)`.
  BLResult _addCap(PathAppender out, double pivotX, double pivotY, double p1x,
      double p1y, int capType) {
    final p0x = out.vtxX(-1);
    final p0y = out.vtxY(-1);
    // q = normal(p1 - p0) * 0.5
    final qx = -(p1y - p0y) * 0.5;
    final qy = (p1x - p0x) * 0.5;

    switch (capType) {
      case BLStrokeCap.kSquare:
        out.lineTo(p0x + qx, p0y + qy);
        out.lineTo(p1x + qx, p1y + qy);
        out.lineTo(p1x, p1y);

      case BLStrokeCap.kRound:
        out.arcQuadrantTo(p0x + qx, p0y + qy, pivotX + qx, pivotY + qy);
        out.arcQuadrantTo(p1x + qx, p1y + qy, p1x, p1y);

      case BLStrokeCap.kRoundRev:
        out.lineTo(p0x + qx, p0y + qy);
        out.arcQuadrantTo(p0x, p0y, pivotX, pivotY);
        out.arcQuadrantTo(p1x, p1y, p1x + qx, p1y + qy);
        out.lineTo(p1x, p1y);

      case BLStrokeCap.kTriangle:
        out.lineTo(pivotX + qx, pivotY + qy);
        out.lineTo(p1x, p1y);

      case BLStrokeCap.kTriangleRev:
        out.lineTo(p0x + qx, p0y + qy);
        out.lineTo(pivotX, pivotY);
        out.lineTo(p1x + qx, p1y + qy);
        out.lineTo(p1x, p1y);

      case BLStrokeCap.kButt:
      default:
        out.lineTo(p1x, p1y);
    }

    return BLResultCode.kSuccess;
  }
}

// bl::Path - Stroke - Interface
// =============================

/// `PathInternal::stroke_path(input, options, approx, a, b, c, sink,
/// user_data)`.
BLResult strokePath(
    BLPathView input,
    BLStrokeOptions options,
    BLApproximationOptions approx,
    BLPath a,
    BLPath b,
    BLPath c,
    BLPathStrokeSinkFunc sink,
    Object? userData) {
  return PathStroker(input, options, approx, a, b, c).stroke(sink, userData);
}
