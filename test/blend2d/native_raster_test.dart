// The generated (JIT) analytic rasterizer of the native band phase
// (lib/src/blend2d/raster/native/) against upstream's recorded results
// (test/data/blend2d_raster_*.txt, the same data the Dart rasterizer is
// checked with). Runs on 64-bit x86 and AArch64 hosts only.
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/raster/analyticrasterizer.dart';
import 'package:asmjit/src/blend2d/raster/native/nativecodegen.dart';
import 'package:asmjit/src/blend2d/raster/native/rasteremitter.dart';
import 'package:asmjit/src/blend2d/raster/native/rasterkernels.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';
import 'native_raster_data.dart';
import 'raster_data.dart';

void main() {
  final String? skip = NativeBandSupport.isAvailable
      ? null
      : 'the native band phase needs a 64-bit x86 or AArch64 host';

  test('lines: native prepare/rasterize per band', () {
    final NativeRasterKernels k = NativeRasterKernels.instance!;
    final List<String> lines = readData('blend2d_raster_lines.txt');
    expect(lines.length, greaterThan(1000));
    final List<String> failures = <String>[];
    for (final String line in lines) {
      final (String input, String expected) = splitCase(line);
      final String got = runNativeLinesCase(k, input);
      if (got != expected) failures.add('$input: $got != $expected');
    }
    expect(failures, isEmpty,
        reason: '${failures.length} cases differ:\n'
            '${failures.take(10).join('\n')}');
  }, skip: skip, timeout: const Timeout(Duration(minutes: 10)));

  test('fill: native fill_analytic cells/bits per band and masks', () {
    final List<String> lines = readData('blend2d_raster_fill.txt');
    expect(lines.length, greaterThan(500));
    final List<String> failures = <String>[];
    for (final String line in lines) {
      final (String input, String expected) = splitCase(line);
      final String got = withLibm(LibmReplay.ofLine(line),
          () => runFillCase(input, fillImpl: nativeFillAnalytic));
      if (got != expected) {
        failures.add('${input.split(' ').take(2).join(' ')}: '
            '${describeDiff(got, expected)}');
      }
    }
    expect(failures, isEmpty,
        reason: '${failures.length} cases differ:\n'
            '${failures.take(10).join('\n')}');
  }, skip: skip, timeout: const Timeout(Duration(minutes: 10)));

  test('advanceToY: native state equals the Dart port', () {
    final NativeRasterKernels k = NativeRasterKernels.instance!;
    final List<String> lines = readData('blend2d_raster_lines.txt');
    final NativeRas nras = NativeRas();
    final AnalyticRasterizer dras = AnalyticRasterizer();
    int checked = 0;
    final List<String> failures = <String>[];
    try {
      for (final String line in lines) {
        final Tokens t = Tokens(splitCase(line).$1);
        t.expect('L');
        for (int i = 0; i < 6; i++) {
          t.n();
        }
        final int x0 = t.n(), y0 = t.n(), x1 = t.n(), y1 = t.n();
        nras.init(0, 8, 0, 4, 0, 1 << 20);
        dras.init(Uint64List(1), 0, 8, Uint32List(1), 0, 4, 0, 1 << 20);
        if (!dras.prepare(x0, y0, x1, y1)) continue;
        expect(k.prepare(nras.ptr.cast(), x0, y0, x1, y1), 1);
        final int ey0 = dras.ey0, ey1 = dras.ey1;
        // Every target for short lines, a few for long ones.
        final int step = (ey1 - ey0) <= 8 ? 1 : (ey1 - ey0) ~/ 5;
        final List<int> snapshot = NativeRasterLayout.kStateMembers
            .map((String f) => nras.field(f))
            .toList();
        final AnalyticState saved = AnalyticState()..assignState(dras);
        for (int y = ey0 + 1; y <= ey1; y += step) {
          for (int i = 0; i < snapshot.length; i++) {
            nras.setI32(i * 4, snapshot[i]);
          }
          dras.assignState(saved);
          k.advanceToY(nras.ptr.cast(), y);
          dras.advanceToY(y);
          final List<int> want = <int>[
            dras.ex0, dras.ey0, dras.ex1, dras.ey1, dras.fx0, dras.fy0, //
            dras.fx1, dras.fy1, dras.xErr, dras.yErr, dras.xDlt, dras.yDlt,
            dras.xRem, dras.yRem, dras.xLift, dras.yLift, dras.dx, dras.dy,
            dras.savedFy1, dras.flags,
          ];
          final List<int> got = NativeRasterLayout.kStateMembers
              .map((String f) => nras.field(f))
              .toList();
          checked++;
          if (got.join(',') != want.join(',')) {
            failures.add('$x0 $y0 $x1 $y1 -> $y: $got != $want');
          }
        }
      }
    } finally {
      nras.free();
    }
    expect(checked, greaterThan(1000));
    expect(failures, isEmpty,
        reason: '${failures.length} cases differ:\n'
            '${failures.take(10).join('\n')}');
  }, skip: skip, timeout: const Timeout(Duration(minutes: 10)));
}
