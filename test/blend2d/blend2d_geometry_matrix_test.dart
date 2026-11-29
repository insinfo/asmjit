// BLMatrix2D (blend2d/core/matrix.h/.cpp, matrix_p.h) compared bit-exactly
// with upstream (test/data/blend2d_geometry_matrix.txt, recorded by
// tool/upstream_blend2d_geometry/geometry_dump.cpp `matrix`).
import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';

BLMatrix2D _m(Tokens t) => BLMatrix2D(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());

String? _diffM(BLMatrix2D m, List<double> e) {
  for (var k = 0; k < 6; k++) {
    if (!sameD(m[k], e[k])) return 'm[$k] ${m[k]} != ${e[k]}';
  }
  return null;
}

void main() {
  final lines = readData('blend2d_geometry_matrix.txt');

  test('data', () => expect(lines.length, greaterThan(1000)));

  test('matrix cases match upstream bit-exactly', () {
    final failures = <String>[];
    var count = 0;
    for (final line in lines) {
      final t = Tokens(casePart(line));
      final replay = LibmReplay.ofLine(line);
      final kind = t.s();
      String? err;
      withLibm(replay, () {
        switch (kind) {
          case 'T':
            final m = _m(t);
            final e = t.n();
            if (m.type() != e) err = 'type ${m.type()} != $e';
          case 'I':
            final m = _m(t);
            final d = m.copy();
            final r = BLMatrix2D.invertTo(d, m);
            final er = t.n();
            if (r != er) err = 'result $r != $er';
            err ??= _diffM(d, t.ds(6));
          case 'O':
            final op = t.n();
            final m = _m(t);
            final nargs = t.n();
            Object? data;
            if (nargs == 6) {
              data = _m(t);
            } else if (nargs > 0) {
              data = Float64List.fromList(t.ds(nargs));
            }
            final r = blMatrix2DApplyOp(m, op, data);
            final er = t.n();
            if (r != er) err = 'result $r != $er';
            err ??= _diffM(m, t.ds(6));
          case 'R':
            final a = t.d(), x = t.d(), y = t.d();
            final m = BLMatrix2D.makeRotation(a, x, y);
            final k = BLMatrix2D.makeSkewing(x * 0.01, a);
            err = _diffM(m, t.ds(6)) ?? _diffM(k, t.ds(6));
          case 'M':
            final m = _m(t);
            final n = t.n();
            final src = Float64List.fromList(t.ds(n * 2));
            final dst = Float64List(n * 2);
            final r = blMatrix2DMapPointDArray(m, dst, 0, src, 0, n);
            final er = t.n();
            if (r != er) err = 'result $r != $er';
            final e = t.ds(n * 2);
            for (var k = 0; k < n * 2 && err == null; k++) {
              if (!sameD(dst[k], e[k])) err = 'dst[$k] ${dst[k]} != ${e[k]}';
            }
            // In place too.
            blMatrix2DMapPointDArray(m, src, 0, src, 0, n);
            for (var k = 0; k < n * 2 && err == null; k++) {
              if (!sameD(src[k], e[k])) err = 'in place [$k] ${src[k]}';
            }
          case 'P':
            final m = _m(t);
            final b = _m(t);
            final px = t.d(), py = t.d();
            final box = BLBox(t.d(), t.d(), t.d(), t.d());
            final mp = m.mapPoint(px, py);
            final mv = m.mapVector(px, py);
            final mb = mapBox(m, box);
            final ms = mapBoxScaledSwapped(m, box);
            final x = BLMatrix2D();
            multiply(x, m, b);
            final got = [
              mp.x, mp.y, mv.x, mv.y, //
              mb.x0, mb.y0, mb.x1, mb.y1,
              ms.x0, ms.y0, ms.x1, ms.y1,
              for (var k = 0; k < 6; k++) x[k],
              m.determinant(),
            ];
            final e = t.ds(got.length);
            for (var k = 0; k < got.length && err == null; k++) {
              if (!sameD(got[k], e[k])) err = 'value[$k] ${got[k]} != ${e[k]}';
            }
          default:
            err = 'unknown case $kind';
        }
      });
      if (replay.missing.isNotEmpty)
        err ??= 'libm not recorded: ${replay.missing}';
      if (err != null) failures.add('$err\n  $line');
      count++;
    }
    expect(failures, isEmpty,
        reason: '${failures.length} of $count cases differ, first:\n'
            '${failures.take(5).join('\n')}');
  });
}
