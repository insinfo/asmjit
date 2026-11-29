// Compares the raster engine port (lib/src/blend2d/raster) with upstream
// Blend2D: the edges built by EdgeBuilder, the cells and bits rasterized by
// AnalyticRasterizer per band (CommandProcSync::fill_analytic) and the
// final coverage mask, for the cases recorded in
// test/data/blend2d_raster_*.txt (see raster_data.dart).
import 'package:asmjit/src/blend2d/raster/analyticfill.dart';
import 'package:asmjit/src/blend2d/raster/analyticrasterizer.dart';
import 'package:asmjit/src/blend2d/raster/edgebuilder.dart';
import 'package:asmjit/src/blend2d/raster/edgestorage.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';
import 'raster_data.dart';

void main() {
  test('fill: edges, cells/bits per band and coverage masks', () {
    final lines = readData('blend2d_raster_fill.txt');
    expect(lines.length, greaterThan(500));
    final failures = <String>[];
    for (final line in lines) {
      final (input, expected) = splitCase(line);
      final got = withLibm(LibmReplay.ofLine(line), () => runFillCase(input));
      if (got != expected) {
        failures.add('${input.split(' ').take(2).join(' ')}: '
            '${describeDiff(got, expected)}');
      }
    }
    expect(failures, isEmpty,
        reason: '${failures.length} cases differ:\n'
            '${failures.take(10).join('\n')}');
  });

  test('lines: AnalyticRasterizer prepare/rasterize per band', () {
    final lines = readData('blend2d_raster_lines.txt');
    expect(lines.length, greaterThan(1000));
    final failures = <String>[];
    for (final line in lines) {
      final (input, expected) = splitCase(line);
      final got = runLinesCase(input);
      if (got != expected) failures.add('$input: $got != $expected');
    }
    expect(failures, isEmpty,
        reason: '${failures.length} cases differ:\n'
            '${failures.take(10).join('\n')}');
  });

  test('misc: struct sizes and arena layout', () {
    final lines = readData('blend2d_raster_misc.txt');
    for (final line in lines) {
      final t = Tokens(line);
      switch (t.s()) {
        case 'sizes':
          expect(t.n(), EdgeVector.kSizeOf);
          expect(t.n(), EdgeVector.kPointSizeOf);
          expect(t.n(), EdgeVector.kMinSizeOf);
          expect(EdgeBuilder.kMinEdgeSize, EdgeVector.kMinSizeOf);
          t.n(); // sizeof(AnalyticState)
          expect(t.n(), kAnalyticActiveEdgeSize);
          expect(t.n(), WorkData.kEdgeListSize);
          expect(t.n(), AnalyticRasterizer.kBitWordSize);
        case 'arena':
          final blk = t.n();
          final a = EdgeArena(blk, 8);
          final got = <int>[];
          // Offsets are relative to the current block's data (24 bytes
          // after the 16-byte aligned malloc'ed block).
          int off() => (a.ptr << 2) - a.blockDataBytes;
          for (var i = 0; i < 6; i++) {
            final sz = i == 3 ? blk * 4 : 32;
            if (i == 1) {
              a.ensure(32);
            } else {
              a.alloc(sz);
            }
            got.addAll([off(), a.remainingSize, a.blockCount]);
          }
          a.clear();
          got.addAll([off(), a.remainingSize]);
          final expected = <int>[];
          while (!t.atEnd) {
            expected.add(t.n());
          }
          expect(got, expected, reason: 'block size $blk');
      }
    }
  });
}
