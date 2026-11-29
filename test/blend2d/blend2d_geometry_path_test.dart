// BLPath (blend2d/core/path.h/.cpp, path_p.h) compared bit-exactly with
// upstream (test/data/blend2d_geometry_path.txt, recorded by
// tool/upstream_blend2d_geometry/geometry_dump.cpp `path`): each case is a
// script of random operations on two paths (construction, add_geometry of
// every type, add/translate/transform/reverse/remove ranges, fit_to,
// set_vertex_at, assignments, clear/shrink/reserve, stroking), followed by
// both paths (size, data hash, capacity, info flags, control and bounding
// boxes) and queries (equals, figure ranges, last vertex, closest vertex,
// hit tests).
import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';

BLMatrix2D _m(Tokens t) => BLMatrix2D(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());

BLRange? _range(Tokens t) {
  if (t.peek() == 'N') {
    t.s();
    return null;
  }
  return BLRange(t.n(), t.n());
}

int _addGeometry(Tokens t, List<BLPath> p, int cur) {
  final type = t.n();
  final dir = t.n();
  final hasM = t.s() == 'X';
  final m = hasM ? _m(t) : null;
  Object? data;
  switch (type) {
    case BLGeometryType.kNone:
      data = null;
    case BLGeometryType.kBoxI:
      data = BLBoxI(t.n(), t.n(), t.n(), t.n());
    case BLGeometryType.kRectI:
      data = BLRectI(t.n(), t.n(), t.n(), t.n());
    case BLGeometryType.kBoxD:
      data = BLBox(t.d(), t.d(), t.d(), t.d());
    case BLGeometryType.kRectD:
      data = BLRect(t.d(), t.d(), t.d(), t.d());
    case BLGeometryType.kEllipse:
      data = BLEllipse(t.d(), t.d(), t.d(), t.d());
    case BLGeometryType.kLine:
      data = BLLine(t.d(), t.d(), t.d(), t.d());
    case BLGeometryType.kCircle:
      data = BLCircle(t.d(), t.d(), t.d());
    case BLGeometryType.kRoundRect:
      data = BLRoundRect(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());
    case BLGeometryType.kArc:
    case BLGeometryType.kChord:
    case BLGeometryType.kPie:
      data = BLArc(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());
    case BLGeometryType.kTriangle:
      data = BLTriangle(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());
    case BLGeometryType.kPolylineI:
    case BLGeometryType.kPolygonI:
      final n = t.n();
      data = [for (var k = 0; k < n; k++) BLPointI(t.n(), t.n())];
    case BLGeometryType.kPolylineD:
    case BLGeometryType.kPolygonD:
      final n = t.n();
      data = [for (var k = 0; k < n; k++) BLPoint(t.d(), t.d())];
    case BLGeometryType.kArrayViewBoxI:
      final n = t.n();
      data = [for (var k = 0; k < n; k++) BLBoxI(t.n(), t.n(), t.n(), t.n())];
    case BLGeometryType.kArrayViewRectI:
      // The dump passes BLBoxI items, read by upstream as BLRectI.
      final n = t.n();
      data = [for (var k = 0; k < n; k++) BLRectI(t.n(), t.n(), t.n(), t.n())];
    case BLGeometryType.kArrayViewBoxD:
      final n = t.n();
      data = [for (var k = 0; k < n; k++) BLBox(t.d(), t.d(), t.d(), t.d())];
    case BLGeometryType.kArrayViewRectD:
      final n = t.n();
      data = [for (var k = 0; k < n; k++) BLRect(t.d(), t.d(), t.d(), t.d())];
    case BLGeometryType.kPath:
      data = p[t.n()];
    default:
      throw StateError('geometry type $type');
  }
  return p[cur].addGeometry(type, data, m, dir);
}

/// Runs the ops of a case; returns the first difference or null.
String? _runOps(Tokens t, List<BLPath> p) {
  var cur = 0;
  var opIndex = 0;
  while (t.peek() != '=') {
    final op = t.s();
    if (op == '@0' || op == '@1') {
      cur = op == '@0' ? 0 : 1;
      continue;
    }
    final a = p[cur];
    final o = p[cur ^ 1];
    int r;
    switch (op) {
      case 'm':
        r = a.moveTo(t.d(), t.d());
      case 'l':
        r = a.lineTo(t.d(), t.d());
      case 'q':
        r = a.quadTo(t.d(), t.d(), t.d(), t.d());
      case 'c':
        r = a.cubicTo(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());
      case 'k':
        r = a.conicTo(t.d(), t.d(), t.d(), t.d(), t.d());
      case 'sq':
        r = a.smoothQuadTo(t.d(), t.d());
      case 'sc':
        r = a.smoothCubicTo(t.d(), t.d(), t.d(), t.d());
      case 'a':
        r = a.arcTo(t.d(), t.d(), t.d(), t.d(), t.d(), t.d(), t.n() != 0);
      case 'aq':
        r = a.arcQuadrantTo(t.d(), t.d(), t.d(), t.d());
      case 'e':
        final rx = t.d(), ry = t.d(), rot = t.d();
        final la = t.n() != 0, sw = t.n() != 0;
        r = a.ellipticArcTo(rx, ry, rot, la, sw, t.d(), t.d());
      case 'z':
        r = a.close();
      case 'poly':
        final n = t.n();
        r = a.polyTo(Float64List.fromList(t.ds(n * 2)), n);
      case 'g':
        r = _addGeometry(t, p, cur);
      case 'ap':
        r = a.addPath(o, _range(t));
      case 'at':
        final range = _range(t);
        r = a.addTranslatedPath(o, BLPoint(t.d(), t.d()), range);
      case 'am':
        final range = _range(t);
        r = a.addTransformedPath(o, _m(t), range);
      case 'ar':
        final range = _range(t);
        r = a.addReversedPath(o, t.n(), range);
      case 'rr':
        r = a.removeRange(_range(t) ?? BLRange(0, kBLSizeMax));
      case 'tr':
        final range = _range(t);
        r = a.translate(BLPoint(t.d(), t.d()), range);
      case 'tf':
        final range = _range(t);
        r = a.transform(_m(t), range);
      case 'fit':
        final range = _range(t);
        r = a.fitTo(BLRect(t.d(), t.d(), t.d(), t.d()), 0, range);
      case 'sv':
        final idx = t.n();
        final cmd = t.n();
        r = a.setVertexAt(
            idx, cmd == kBLSizeMax ? BLPathCmd.kPreserve : cmd, t.d(), t.d());
      case 'ad':
        r = a.assignDeep(o);
      case 'aw':
        r = a.assign(o);
      case 'cl':
        r = a.clear();
      case 'sh':
        r = a.shrink();
      case 'rs':
        r = a.reserve(t.n());
      default:
        throw StateError('unknown op $op');
    }
    final er = t.n();
    if (r != er) return 'op #$opIndex $op: result $r != $er';
    opIndex++;
  }
  t.expect('=');
  return null;
}

String? _checkSummary(Tokens t, BLPath p, String name) {
  final size = t.n();
  final hash = t.s();
  if (p.size != size) return '$name size ${p.size} != $size';
  String? err;
  if (t.peek() == 'F') {
    t.s();
    err = diffRawPath(t, p);
    if (err != null) return '$name: $err';
  }
  if (pathHash(p) != hash) return '$name data hash differs';
  final capacity = t.n();
  if (p.capacity != capacity)
    return '$name capacity ${p.capacity} != $capacity';
  final flags = [0];
  final rf = p.getInfoFlags(flags);
  if (rf != t.n()) return '$name info result $rf';
  final eFlags = t.n();
  if (flags[0] != eFlags) return '$name flags ${flags[0]}';
  // Upstream's `clear()` sets the flags to 0 (info "valid") without touching
  // the cached boxes, which are uninitialized memory unless computed before:
  // the boxes of a cleared path are not comparable.
  final cleared = size == 0 && eFlags == 0;
  final cb = BLBox();
  if (p.getControlBox(cb) != t.n()) return '$name control box result';
  for (final v in [cb.x0, cb.y0, cb.x1, cb.y1]) {
    final e = t.d();
    if (!cleared && !sameD(v, e)) return '$name control box $cb != $e';
  }
  final bb = BLBox();
  if (p.getBoundingBox(bb) != t.n()) return '$name bounding box result';
  for (final v in [bb.x0, bb.y0, bb.x1, bb.y1]) {
    final e = t.d();
    if (!cleared && !sameD(v, e)) return '$name bounding box $bb != $e';
  }
  return null;
}

String? _checkQueries(Tokens t, BLPath p, BLPath other) {
  t.expect('Q');
  if ((p.equals(other) ? 1 : 0) != t.n()) return 'equals';

  for (var k = 0; k < 3; k++) {
    final idx = t.n();
    final range = BLRange(777, 777);
    final rc = p.getFigureRange(idx, range);
    final er = t.n(), es = t.n(), ee = t.n();
    if (rc != er || range.start != es || range.end != ee) {
      return 'figure range($idx) $rc $range != $er [$es, $ee)';
    }
  }

  {
    final v = BLPoint(7, 7);
    final rc = p.getLastVertex(v);
    final er = t.n(), ex = t.d(), ey = t.d();
    if (rc != er || !sameD(v.x, ex) || !sameD(v.y, ey)) {
      return 'last vertex $rc $v != $er ($ex, $ey)';
    }
  }

  for (var k = 0; k < 3; k++) {
    final pt = BLPoint(t.d(), t.d());
    final md = t.d();
    final idx = [777];
    final dist = Float64List(1)..[0] = 7.0;
    final rc = p.getClosestVertex(pt, md, idx, dist);
    final er = t.n(), ei = t.n(), ed = t.d();
    if (rc != er || idx[0] != ei || !sameD(dist[0], ed)) {
      return 'closest vertex($pt, $md) $rc ${idx[0]} ${dist[0]} != $er $ei $ed';
    }
  }

  for (var k = 0; k < 10; k++) {
    final pt = BLPoint(t.d(), t.d());
    for (final rule in [BLFillRule.kNonZero, BLFillRule.kEvenOdd]) {
      final h = p.hitTest(pt, rule);
      var e = t.n();
      if (e == -1) e = BLHitTest.kInvalid;
      if (h != e) return 'hit test($pt, $rule) $h != $e';
    }
  }
  return null;
}

void main() {
  final lines = readData('blend2d_geometry_path.txt');

  test('data', () => expect(lines.length, greaterThan(500)));

  test('path scripts match upstream bit-exactly', () {
    final failures = <String>[];
    var count = 0;
    for (final line in lines) {
      if (!line.startsWith('C ')) continue;
      final t = Tokens(casePart(line));
      final replay = LibmReplay.ofLine(line);
      t.expect('C');
      final id = t.n();
      final p = [BLPath(), BLPath()];
      String? err;
      try {
        err = withLibm(replay, () {
          return _runOps(t, p) ??
              _checkSummary(t, p[0], 'path0') ??
              _checkSummary(t, p[1], 'path1') ??
              _checkQueries(t, p[0], p[1]);
        });
      } catch (e, st) {
        err = 'threw $e\n$st';
      }
      if (replay.missing.isNotEmpty) {
        err ??= 'libm not recorded: ${replay.missing}';
      }
      if (err != null)
        failures.add(
            'case $id: $err\n  ${line.substring(0, line.length.clamp(0, 600))}');
      count++;
    }
    expect(failures, isEmpty,
        reason: '${failures.length} of $count cases differ, first:\n'
            '${failures.take(4).join('\n')}');
  });

  test('capacity growth (core/path_test.cpp path_allocation_strategy)', () {
    final line = lines.firstWhere((l) => l.startsWith('cap '));
    final t = Tokens(casePart(line));
    t.expect('cap');
    final p = BLPath();
    var capacity = p.capacity;
    expect(capacity, t.n());
    for (var i = 0; i < 1000000; i++) {
      if (i == 0) {
        p.moveTo(0, 0);
      } else {
        p.moveTo(i.toDouble(), i.toDouble());
      }
      if (capacity != p.capacity) {
        capacity = p.capacity;
        expect(i, t.n(), reason: 'capacity changed at a different size');
        expect(capacity, t.n());
      }
    }
    expect(t.atEnd, isTrue);
  });
}
