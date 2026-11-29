// Compares the port of the gradient / pattern styles, the gradient LUT
// interpolation and the pipeline fetch data initialization with upstream
// Blend2D: test/data/blend2d_gradient.txt is the output of
// tool/upstream_blend2d/gradient_dump.cpp (see its header for the format).
// Every line carries its inputs; the test recomputes the outputs with the
// port and compares the whole line. Conic gradients replay upstream's libm
// (atan2/sin/cos) recorded at the end of their lines.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/pattern.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart';
import 'package:asmjit/src/blend2d/pixelops/interpolation.dart';
import 'package:asmjit/src/blend2d/support/math.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';

String x32(int v) =>
    (v & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0');
String x64(int v) => x32(v >>> 32) + x32(v);
String d(double v) => dh(v).toUpperCase();
String f(double v) => x32(Math.f32ToBits(v));

int fnvWords(Uint32List p, int n) {
  int h = 2166136261;
  for (int i = 0; i < n; i++) {
    h = ((h ^ p[i]) * 16777619) & 0xFFFFFFFF;
  }
  return h;
}

int hashStops(List<BLGradientStop> stops, int n) {
  int h = 2166136261;
  for (int i = 0; i < n; i++) {
    final int o = Math.f64ToBits(stops[i].offset);
    final int c = stops[i].rgba.value;
    for (final int w in <int>[
      o & 0xFFFFFFFF,
      o >>> 32,
      c & 0xFFFFFFFF,
      c >>> 32
    ]) {
      h = ((h ^ w) * 16777619) & 0xFFFFFFFF;
    }
  }
  return h;
}

final class Out {
  final List<String> t = <String>[];
  void s(String v) => t.add(v);
  void u(int v) => t.add('$v');
  @override
  String toString() => t.join(' ');
}

int hx(String s) => int.parse(s, radix: 16);

/// Reads `n stops...` and echoes them to [o].
List<BLGradientStop> readStops(Tokens t, Out o) {
  final int n = t.n();
  o.u(n);
  final List<BLGradientStop> stops = <BLGradientStop>[];
  for (int i = 0; i < n; i++) {
    final String off = t.s();
    final String c = t.s();
    o.s(off);
    o.s(c);
    stops.add(BLGradientStop(
        hd(off), (hx(c.substring(0, 8)) << 32) | hx(c.substring(8))));
  }
  return stops;
}

String runLut(String line) {
  final Tokens t = Tokens(line);
  final Out o = Out();
  o.s(t.s());
  final int size = t.n();
  o.u(size);
  final List<BLGradientStop> stops = readStops(t, o);
  final Uint32List lut32 = Uint32List(size);
  final Uint32List lut64 = Uint32List(size * 2);
  interpolatePrgb32(lut32, size, stops, stops.length);
  interpolatePrgb64(lut64, size, stops, stops.length);
  o.s(x32(fnvWords(lut32, size)));
  o.s(x32(fnvWords(lut64, size * 2)));
  if (size <= 16) {
    for (int i = 0; i < size; i++) {
      o.s(x32(lut32[i]));
    }
    for (int i = 0; i < size; i++) {
      o.s(x32(lut64[i * 2 + 1]) + x32(lut64[i * 2]));
    }
  }
  return o.toString();
}

String runInfo(String line) {
  final Tokens t = Tokens(line);
  final Out o = Out();
  o.s(t.s());
  final List<BLGradientStop> stops = readStops(t, o);
  final BLGradient g = BLGradient();
  g.assignStops(stops, stops.length);
  final BLGradientInfo info =
      GradientInternal.ensureInfo(GradientInternal.getImpl(g));
  o.s(x32(info.packed));
  o.u(info.lutSize(false));
  o.u(info.lutSize(true));
  return o.toString();
}

void putG(Out o, BLGradient g) {
  o.u(g.size);
  o.u(g.capacity);
  o.s(x32(hashStops(g.stops, g.size)));
}

String runGapi(String line) {
  final Tokens t = Tokens(line);
  final Out o = Out();
  o.s(t.s());
  final int nops = t.n();
  o.u(nops);
  final BLGradient g = BLGradient();
  final BLGradient copy = BLGradient();
  for (int i = 0; i < nops; i++) {
    final int op = t.n();
    o.u(op);
    int res = 0;
    int extra = 0;
    switch (op) {
      case 0:
      case 1:
      case 2:
        final String off = t.s();
        final String c = t.s();
        o.s(off);
        o.s(c);
        res = g.addStopRgba32(hd(off), BLRgba32(hx(c)));
      case 3:
        final String off = t.s();
        final String c = t.s();
        o.s(off);
        o.s(c);
        res = g.addStopRgba64(hd(off),
            BLRgba64((hx(c.substring(0, 8)) << 32) | hx(c.substring(8))));
      case 4:
        final int idx = t.n();
        o.u(idx);
        res = g.removeStop(idx);
      case 5:
        final String off = t.s();
        final int all = t.n();
        o.s(off);
        o.u(all);
        res = g.removeStopByOffset(hd(off), all != 0);
      case 6:
        final int a = t.n();
        final int b = t.n();
        o.u(a);
        o.u(b);
        res = g.removeStops(BLRange(a, b));
      case 7:
        final String a = t.s();
        final String b = t.s();
        o.s(a);
        o.s(b);
        res = g.removeStopsByOffset(hd(a), hd(b));
      case 8:
        final int idx = t.n();
        final String off = t.s();
        final String c = t.s();
        o.u(idx);
        o.s(off);
        o.s(c);
        res = g.replaceStopRgba32(idx, hd(off), BLRgba32(hx(c)));
      case 9:
      case 10:
        final List<BLGradientStop> stops = readStops(t, o);
        res = g.assignStops(stops, stops.length);
      case 11:
        res = g.resetStops();
      case 12:
        copy.assign(g);
      case 13:
        copy.reset();
      case 14:
        final int idx = t.n();
        final String v = t.s();
        o.u(idx);
        o.s(v);
        res = g.setValue(idx, hd(v));
      case 15:
        final int n = t.n();
        o.u(n);
        res = g.reserve(n);
      case 16:
        res = g.shrink();
      case 17:
        final String off = t.s();
        o.s(off);
        extra = g.indexOfStop(hd(off));
    }
    t.i += 9; // The recorded results (compared as part of the line).
    o.u(res);
    o.u(extra);
    putG(o, g);
    putG(o, copy);
    o.u(g.equals(copy) ? 1 : 0);
  }
  o.s(d(g.value(0)));
  o.s(d(g.value(5)));
  return o.toString();
}

String runPapi(String line) {
  final Tokens t = Tokens(line);
  final Out o = Out();
  o.s(t.s());
  final int w = t.n();
  final int h = t.n();
  final int nops = t.n();
  o.u(w);
  o.u(h);
  o.u(nops);
  final BLImage img = BLImage.withSize(w, h, BLFormat.kPRGB32);
  final BLPattern p = BLPattern();
  final BLPattern copy = BLPattern();
  for (int i = 0; i < nops; i++) {
    final int op = t.n();
    o.u(op);
    int res = 0;
    switch (op) {
      case 0:
        final int em = t.n();
        o.u(em);
        res = p.create(img, extendMode: em);
      case 1:
        final BLRectI a = BLRectI(t.n(), t.n(), t.n(), t.n());
        o.u(a.x);
        o.u(a.y);
        o.u(a.w);
        o.u(a.h);
        res = p.setArea(a);
      case 2:
        res = p.resetArea();
      case 3:
        final int em = t.n();
        o.u(em);
        res = p.setExtendMode(em);
      case 4:
        final String x = t.s();
        final String y = t.s();
        o.s(x);
        o.s(y);
        res = p.translate(hd(x), hd(y));
      case 5:
        final String s = t.s();
        o.s(s);
        res = p.scale(hd(s));
      case 6:
        res = p.resetTransform();
      case 7:
        copy.assign(p);
      case 8:
        res = p.reset();
    }
    t.i += 12; // The recorded results (compared as part of the line).
    final BLRectI a = p.area;
    final BLMatrix2D m = p.transform;
    o.u(res);
    o.u(a.x);
    o.u(a.y);
    o.u(a.w);
    o.u(a.h);
    o.u(p.extendMode);
    o.u(p.transformType);
    o.s(d(m.m00));
    o.s(d(m.m20));
    o.s(d(m.m21));
    o.u(p.getImage().width);
    o.u(p.equals(copy) ? 1 : 0);
  }
  return o.toString();
}

BLMatrix2D readMatrix(Tokens t, Out o) {
  final List<double> v = <double>[];
  for (int i = 0; i < 6; i++) {
    final String s = t.s();
    o.s(s);
    v.add(hd(s));
  }
  return BLMatrix2D(v[0], v[1], v[2], v[3], v[4], v[5]);
}

String runFetchP(String line) {
  final Tokens t = Tokens(line);
  final Out o = Out();
  o.s(t.s());
  final int kind = t.n();
  final int em = t.n();
  final int quality = t.n();
  final int bpp = t.n();
  final int w = t.n();
  final int h = t.n();
  final int stride = t.n();
  for (final int v in <int>[kind, em, quality, bpp, w, h, stride]) {
    o.u(v);
  }

  final FetchPatternData fd = FetchPatternData();
  FetchUtils.initImageSource(fd, Uint8List(64), 0, stride, w, h);

  final Signature sig;
  if (kind == 0) {
    final int x = t.n();
    final int y = t.n();
    o.u(x);
    o.u(y);
    sig = FetchUtils.initPatternAxAy(fd, em, x, y);
  } else if (kind == 1) {
    final int tx64 = t.n();
    final int ty64 = t.n();
    o.u(tx64);
    o.u(ty64);
    sig = FetchUtils.initPatternFxFy(fd, em, quality, bpp, tx64, ty64);
  } else {
    final BLMatrix2D m = readMatrix(t, o);
    sig = FetchUtils.initPatternAffine(fd, em, quality, bpp, m);
  }
  o.s(t.s()); // '='
  o.s(x32(sig.value));
  if (!sig.hasPendingFlag) {
    if (sig.fetchType <= FetchType.kPatternFxFyRoR) {
      final FetchPatternSimpleData s = fd.simple;
      o.u(s.tx);
      o.u(s.ty);
      o.u(s.rx);
      o.u(s.ry);
      o.s(s.ix
          .map((int b) => b.toRadixString(16).toUpperCase().padLeft(2, '0'))
          .join());
      o.u(s.wa);
      o.u(s.wb);
      o.u(s.wc);
      o.u(s.wd);
      o.u(s.vExtendData.stride[0]);
      o.u(s.vExtendData.stride[1]);
      o.u(s.vExtendData.yStop[0]);
      o.u(s.vExtendData.yStop[1]);
      o.u(s.vExtendData.yRewindOffset);
      o.u(s.vExtendData.pixelPtrRewindOffset);
    } else {
      final FetchPatternAffineData a = fd.affine;
      for (final int v in <int>[
        a.xx,
        a.xy,
        a.yx,
        a.yy,
        a.tx,
        a.ty,
        a.ox,
        a.oy,
        a.rx,
        a.ry,
        a.xx2,
        a.xy2
      ]) {
        o.s(x64(v));
      }
      for (final int v in <int>[
        a.minX,
        a.minY,
        a.maxX,
        a.maxY,
        a.corX,
        a.corY
      ]) {
        o.u(v);
      }
      o.s(d(a.tw));
      o.s(d(a.th));
      o.s(x32(a.addrMul[0]));
      o.s(x32(a.addrMul[1]));
    }
  }
  return o.toString();
}

/// The libm calls after the `|` of [line] for [LibmReplay] (lower case
/// hex, function letters unchanged).
LibmReplay replayOf(String line) {
  final int k = line.indexOf('|');
  final List<String> tokens = k < 0
      ? const <String>[]
      : line
          .substring(k + 1)
          .trim()
          .split(' ')
          .map((String s) => s.length == 16 ? s.toLowerCase() : s)
          .toList();
  return LibmReplay(tokens);
}

String runFetchG(String line) {
  final Tokens t = Tokens(casePart(line));
  final Out o = Out();
  o.s(t.s());
  final int type = t.n();
  final int em = t.n();
  final int quality = t.n();
  final int lutSize = t.n();
  for (final int v in <int>[type, em, quality, lutSize]) {
    o.u(v);
  }
  final List<double> values = <double>[];
  for (int i = 0; i < 6; i++) {
    final String s = t.s();
    o.s(s);
    values.add(hd(s));
  }
  final BLMatrix2D m = readMatrix(t, o);

  final FetchGradientData fd = FetchGradientData();
  final LibmReplay replay = replayOf(line);
  final Signature sig = withLibm(
      replay,
      () => FetchUtils.initGradient(
          fd, type, em, quality, values, Uint32List(1024), lutSize, m));
  expect(replay.missing, isEmpty, reason: line);

  o.s(t.s()); // '='
  o.s(x32(sig.value));
  if (!sig.hasPendingFlag) {
    if (type == 0) {
      final FetchGradientLinearData l = fd.linear;
      o.s(x64(l.pt0));
      o.s(x64(l.pt1));
      o.s(x64(l.dy));
      o.s(x64(l.dt));
      o.u(l.maxi);
      o.u(l.rori);
    } else if (type == 1) {
      final FetchGradientRadialData g = fd.radial;
      for (final double v in <double>[
        g.tx, g.ty, g.yx, g.yy, g.amul4, g.inv2a, g.sqFr, g.sqInv2a, //
        g.b0, g.dd0, g.by, g.ddy
      ]) {
        o.s(d(v));
      }
      o.s(f(g.f32Ddd));
      o.s(f(g.f32Bd));
      o.u(g.maxi);
      o.u(g.rori);
    } else {
      final FetchGradientConicData c = fd.conic;
      for (final double v in <double>[c.tx, c.ty, c.yx, c.yy]) {
        o.s(d(v));
      }
      for (final double v in c.qCoeff) {
        o.s(f(v));
      }
      for (final double v in c.nDiv124) {
        o.s(f(v));
      }
      o.s(f(c.offset));
      o.s(f(c.xx));
      o.u(c.maxi);
      o.u(c.rori);
    }
  }
  return o.toString();
}

void main() {
  final List<String> lines = readData('blend2d_gradient.txt');

  test('impl sizes', () {
    expect(lines.first,
        '=== sizes ${GradientInternal.kPrivateImplSize} ${GradientInternal.kStopSize}');
  });

  final Map<String, String Function(String)> runners =
      <String, String Function(String)>{
    'lut': runLut,
    'info': runInfo,
    'g': runGapi,
    'p': runPapi,
    'fp': runFetchP,
    'fg': runFetchG,
  };

  final Map<String, List<String>> groups = <String, List<String>>{};
  for (final String l in lines) {
    if (l.startsWith('===')) continue;
    groups.putIfAbsent(l.substring(0, l.indexOf(' ')), () => <String>[]).add(l);
  }

  for (final MapEntry<String, List<String>> e in groups.entries) {
    test('${e.key}: ${e.value.length} cases match upstream', () {
      int failures = 0;
      for (final String l in e.value) {
        final String expected = casePart(l);
        String actual;
        try {
          actual = runners[e.key]!(l);
        } catch (err) {
          actual = 'exception $err';
        }
        if (actual != expected) {
          if (failures++ < 3) {
            printOnFailure('expected: $expected\nactual:   $actual');
          }
        }
      }
      expect(failures, 0);
    });
  }

  // Upstream bugs the port fixes (see `gradient_dump proof`).
  group('fixed upstream bugs', () {
    test('assign_stops() keeps the last stop of unsorted arrays', () {
      final BLGradient g = BLGradient();
      g.assignStops(<BLGradientStop>[
        BLGradientStop.rgba32(1.0, BLRgba32(0xFFFF0000)),
        BLGradientStop.rgba32(0.0, BLRgba32(0xFF00FF00)),
        BLGradientStop.rgba32(0.5, BLRgba32(0xFF0000FF)),
      ]);
      expect(g.size, 3);
      expect(<double>[for (int i = 0; i < 3; i++) g.stopAt(i).offset],
          <double>[0.0, 0.5, 1.0]);
    });

    test('remove_stop() of a shared gradient keeps the other stops', () {
      final BLGradient g = BLGradient();
      g.addStopRgba32(0.0, BLRgba32(0xFFFF0000));
      g.addStopRgba32(0.5, BLRgba32(0xFF00FF00));
      g.addStopRgba32(1.0, BLRgba32(0xFF0000FF));
      final BLGradient copy = BLGradient.from(g);
      expect(g.removeStop(1), 0);
      expect(g.size, 2);
      expect(copy.size, 3);
      expect(g.stopAt(1).offset, 1.0);
    });

    test('reserve(n < size) of a shared gradient keeps all stops', () {
      final BLGradient g = BLGradient();
      for (int i = 0; i < 9; i++) {
        g.addStopRgba32(i / 8.0, BLRgba32(0xFF000000 + i));
      }
      final BLGradient copy = BLGradient.from(g);
      expect(g.reserve(4), 0);
      expect(g.size, 9);
      expect(g.capacity, greaterThanOrEqualTo(9));
      expect(copy.size, 9);
    });
  });

  test('gradient_test.cpp: color stops and values', () {
    final BLGradient g = BLGradient();
    g.addStopRgba32(0.0, BLRgba32(0x00000000));
    expect(g.size, 1);
    expect(g.stopAt(0).rgba.value, 0x0000000000000000);
    g.addStopRgba32(1.0, BLRgba32(0xFF000000));
    expect(g.stopAt(1).rgba.value, 0xFFFF000000000000);
    g.addStopRgba32(0.5, BLRgba32(0xFFFF0000));
    expect(g.stopAt(1).rgba.value, 0xFFFFFFFF00000000);
    g.addStopRgba32(0.5, BLRgba32(0xFFFFFF00));
    expect(g.size, 4);
    expect(g.stopAt(2).rgba.value, 0xFFFFFFFFFFFF0000);
    g.removeStopByOffset(0.5, true);
    expect(g.size, 2);
    g.addStopRgba32(0.5, BLRgba32(0x80000000));
    expect(g.stopAt(1).rgba.value, 0x8080000000000000);
    final BLGradient copy = BLGradient.from(g);
    g.addStopRgba32(0.5, BLRgba32(0xCC000000));
    expect(copy.size, 3);
    expect(g.size, 4);
    expect(g.stopAt(2).rgba.value, 0xCCCC000000000000);
    g.resetStops();
    expect(g.size, 0);

    final BLGradient lin =
        BLGradient.linear(BLLinearGradientValues(0.0, 0.5, 1.0, 1.5));
    expect(lin.type, BLGradientType.kLinear);
    expect(
        <double>[lin.x0, lin.y0, lin.x1, lin.y1], <double>[0.0, 0.5, 1.0, 1.5]);
    lin.setX0(0.15);
    lin.setY1(0.25);
    expect(lin.x0, 0.15);
    expect(lin.y1, 0.25);

    final BLGradient rad =
        BLGradient.radial(BLRadialGradientValues(1.0, 1.5, 0.0, 0.5, 500.0));
    expect(rad.type, BLGradientType.kRadial);
    expect(rad.r0, 500.0);
    rad.setR0(150.0);
    expect(rad.r0, 150.0);

    final BLGradient con =
        BLGradient.conic(BLConicGradientValues(1.0, 1.5, 0.1));
    expect(con.type, BLGradientType.kConic);
    expect(con.angle, 0.1);
  });

  test('FormatExt of solid stops', () {
    final BLGradient g = BLGradient();
    g.addStopRgba32(0.0, BLRgba32(0xFF102030));
    g.addStopRgba32(1.0, BLRgba32(0xFF405060));
    final BLGradientInfo info =
        GradientInternal.ensureInfo(GradientInternal.getImpl(g));
    expect(info.format, FormatExt.kFRGB32);
    expect(info.solid, 0);
  });
}
