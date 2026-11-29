// The path stroker (blend2d/core/pathstroke.cpp) and BLPath stroking API
// (`add_stroked_path()`, `bl_path_stroke_to_sink()`) compared bit-exactly
// with upstream (test/data/blend2d_geometry_stroke.txt, recorded by
// tool/upstream_blend2d_geometry/geometry_dump.cpp `stroke`): edge-case and
// random paths (lines, quads, cubics, arcs, closed/open figures, degenerate
// and collinear segments, cusps, invalid input) stroked with every cap, join,
// width and miter limit, plus approximation options. The output paths are
// compared by size + hash of all commands and vertex bits (the first cases
// also vertex by vertex), and by capacity.
import 'package:asmjit/blend2d.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';

/// Compares [p] with the recorded result. When the stroker failed
/// ([succeeded] false) only the size is compared: upstream returns without
/// `done()`, leaving the size `begin()` reserved and uninitialized vertices
/// in the output path (the port leaves zeros there).
String? _checkPathResult(Tokens t, BLPath p, String name,
    [bool succeeded = true]) {
  final size = t.n();
  final hash = t.s();
  if (!t.atEnd && t.peek() == 'F') {
    t.s();
    if (succeeded) {
      final err = diffRawPath(t, p);
      if (err != null) return '$name: $err';
    } else {
      readRawPath(t, BLPath());
    }
  }
  if (p.size != size) return '$name size ${p.size} != $size';
  if (succeeded && pathHash(p) != hash) return '$name data hash differs';
  return null;
}

String? _run(Tokens t) {
  t.expect('S');
  t.n();
  final input = BLPath();
  readRawPath(t, input);

  final so = BLStrokeOptions()
    ..startCap = t.n()
    ..endCap = t.n()
    ..join = t.n()
    ..width = t.d()
    ..miterLimit = t.d();
  final ao =
      BLApproximationOptions(simplifyTolerance: t.d(), offsetParameter: t.d());
  t.expect('=');

  final out = BLPath();
  final r = out.addStrokedPath(input, so, ao);
  final er = t.n();
  if (r != er) return 'result $r != $er';
  var err = _checkPathResult(t, out, 'output', r == BLResultCode.kSuccess);
  if (err != null) return err;
  final capacity = t.n();
  if (out.capacity != capacity) return 'capacity ${out.capacity} != $capacity';

  while (!t.atEnd) {
    switch (t.s()) {
      case 'K':
        final a = BLPath(), b = BLPath(), c = BLPath();
        var figure = 0;
        final r = blPathStrokeToSink(input, null, so, ao, a, b, c,
            (a, b, c, start, end, _) {
          if (err != null) return BLResultCode.kSuccess;
          if (t.s() != 'k') {
            err = 'sink called more often than upstream';
            return BLResultCode.kSuccess;
          }
          final es = t.n(), ee = t.n();
          if (start != es || end != ee) {
            err = 'sink #$figure range [$start, $end) != [$es, $ee)';
          }
          err ??= _checkPathResult(t, a, 'sink #$figure A') ??
              _checkPathResult(t, b, 'sink #$figure B') ??
              _checkPathResult(t, c, 'sink #$figure C');
          figure++;
          return BLResultCode.kSuccess;
        }, null);
        if (err != null) return err;
        if (t.peek() == 'k') return 'sink called less often than upstream';
        final er = t.n();
        if (r != er) return 'sink result $r != $er';
      case 'I':
        final self = BLPath()..assignDeep(input);
        final r = self.addStrokedPath(self, so, ao);
        final er = t.n();
        if (r != er) return 'in place result $r != $er';
        err = _checkPathResult(t, self, 'in place', r == BLResultCode.kSuccess);
        if (err != null) return err;
      case 'R':
        final end = t.n();
        final out2 = BLPath()..moveTo(1, 2);
        final r = out2.addStrokedPath(input, so, ao, BLRange(0, end));
        final er = t.n();
        if (r != er) return 'range result $r != $er';
        err = _checkPathResult(t, out2, 'range', r == BLResultCode.kSuccess);
        if (err != null) return err;
      default:
        return 'unexpected token ${t.t[t.i - 1]}';
    }
  }
  return null;
}

void main() {
  final lines = readData('blend2d_geometry_stroke.txt');

  test('data', () => expect(lines.length, greaterThan(1000)));

  test('stroked paths match upstream bit-exactly', () {
    final failures = <String>[];
    for (final line in lines) {
      final replay = LibmReplay.ofLine(line);
      String? err;
      try {
        err = withLibm(replay, () => _run(Tokens(casePart(line))));
      } catch (e, st) {
        err = 'threw $e\n$st';
      }
      if (replay.missing.isNotEmpty) {
        err ??= 'libm not recorded: ${replay.missing}';
      }
      if (err != null) {
        failures.add('$err\n  ${line.substring(0, line.length.clamp(0, 400))}');
      }
    }
    expect(failures, isEmpty,
        reason: '${failures.length} of ${lines.length} cases differ, first:\n'
            '${failures.take(4).join('\n')}');
  });
}
