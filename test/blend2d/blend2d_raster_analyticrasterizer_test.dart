// Port of blend2d/raster/analyticrasterizer_test.cpp: checks that
// `advanceToY()` gives the same state as rasterizing band by band.
//
// Upstream runs 100000 edges per band height (5000 with --quick); this
// runs 5000 unless BLEND2D_FULL_TESTS=1.
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/random.dart';
import 'package:asmjit/src/blend2d/raster/analyticrasterizer.dart';
import 'package:asmjit/src/blend2d/raster/edgestorage.dart';
import 'package:test/test.dart';

final bool _full = Platform.environment['BLEND2D_FULL_TESTS'] == '1';

bool _checkRasterizerState(AnalyticState a, AnalyticState b) {
  final yDltMask = (a.dy >= a.dx) ? 255 : -1;

  return a.dx == b.dx &&
      a.dy == b.dy &&
      a.ex0 == b.ex0 &&
      a.ey0 == b.ey0 &&
      a.ex1 == b.ex1 &&
      a.ey1 == b.ey1 &&
      a.fx0 == b.fx0 &&
      a.fy0 == b.fy0 &&
      a.fx1 == b.fx1 &&
      a.fy1 == b.fy1 &&
      a.xErr == b.xErr &&
      a.yErr == b.yErr &&
      a.xDlt == b.xDlt &&
      (a.yDlt & yDltMask) == (b.yDlt & yDltMask) &&
      a.xRem == b.xRem &&
      a.yRem == b.yRem &&
      a.xLift == b.xLift &&
      a.yLift == b.yLift &&
      a.savedFy1 == b.savedFy1;
}

String _describe(AnalyticState s) =>
    'x0={${s.ex0}.${s.fx0}} y0={${s.ey0}.${s.fy0}} '
    'x1={${s.ex1}.${s.fx1}} y1={${s.ey1}.${s.fy1}} '
    'err={${s.xErr}|${s.yErr}} dlt={${s.xDlt}|${s.yDlt}} '
    'rem={${s.xRem}|${s.yRem}} lift={${s.xLift}|${s.yLift}} '
    'dx|dy={${s.dx}|${s.dy}}';

void main() {
  test('analytic_rasterizer', () {
    const w = 1000;
    const h = 1000;

    const maxBandHeight = 64;
    final edgeCount = _full ? 100000 : 5000;

    // IntOps::ctz(max_band_height).
    for (var bandHeightShift = 0; bandHeightShift < 6; bandHeightShift++) {
      final bandHeight = 1 << bandHeightShift;
      assert(bandHeight < maxBandHeight);

      // TODO: Wrap this logic into something, now it's duplicated 3x.
      final requiredWidth = (w + 1 + kBLPipePixelsPerOneBit + 3) & ~3;
      final requiredHeight = bandHeight;

      final bitStride =
          ((requiredWidth ~/ kBLPipePixelsPerOneBit + 63) >> 6) * 8;
      final cellStride = requiredWidth * 4;

      final bits = Uint64List(requiredHeight * bitStride ~/ 8);
      final cells = Uint32List(requiredHeight * cellStride ~/ 4);

      final rnd = BLRandom(0x1234);
      for (var i = 0; i < edgeCount; i++) {
        var x0 = (rnd.nextDouble() * w * A8Info.kScale).toInt();
        var y0 = (rnd.nextDouble() * h * A8Info.kScale).toInt();
        var x1 = (rnd.nextDouble() * w * A8Info.kScale).toInt();
        var y1 = (rnd.nextDouble() * h * A8Info.kScale).toInt();

        // At least one horizontal line.
        if (i == 0) x1 = x0;

        if (y0 > y1) {
          final tx = x0, ty = y0;
          x0 = x1;
          y0 = y1;
          x1 = tx;
          y1 = ty;
        }

        y1 += (bandHeight + 1) * A8Info.kScale;
        if (y1 > (h << A8Info.kShift)) y1 = h << A8Info.kShift;

        var bandY0 = y0 >> A8Info.kShift;
        var bandY1 = bandY0 + bandHeight;

        final a = AnalyticRasterizer();
        final b = AnalyticRasterizer();

        // We don't really care of the cell storage here, can be the same...
        a.init(bits, 0, bitStride, cells, 0, cellStride, bandY0, bandHeight);
        b.init(bits, 0, bitStride, cells, 0, cellStride, bandY0, bandHeight);

        final aPrepared = a.prepareRef(x0, y0, x1, y1);
        final bPrepared = b.prepare(x0, y0, x1, y1);

        expect(_checkRasterizerState(a, b), isTrue,
            reason: 'Rasterizer preparation failed [TestId=$i]:\n'
                '    Line: int x0=$x0, y0=$y0, x1=$x1, y1=$y1;\n'
                '    A: ${_describe(a)}\n    B: ${_describe(b)}');

        expect(aPrepared, isTrue);
        expect(bPrepared, isTrue);

        const kRasterizerOptions = AnalyticRasterizer.kOptionBandOffset |
            AnalyticRasterizer.kOptionBandingMode;

        var iteration = 0;
        for (;;) {
          final isFinished = a.rasterize(kRasterizerOptions);

          // We cannot advance beyond the end of the edge.
          if (isFinished) break;

          b.advanceToY(bandY1);
          if (!_checkRasterizerState(a, b)) {
            fail('Rasterizer states are different [TestId=$i, '
                'Iteration=$iteration, BandY0=$bandY0, BandY1=$bandY1]:\n'
                '    Line: int x0=$x0, y0=$y0, x1=$x1, y1=$y1;\n'
                '    A: ${_describe(a)}\n    B: ${_describe(b)}');
          }

          bandY0 = bandY1;
          bandY1 += bandHeight;

          a.bandOffset = bandY0;
          final e = (y1 - 1) >> A8Info.kShift;
          a.bandEnd = bandY1 - 1 < e ? bandY1 - 1 : e;

          b.bandOffset = a.bandOffset;
          b.bandEnd = a.bandEnd;

          iteration++;
        }
      }
    }
  });
}
