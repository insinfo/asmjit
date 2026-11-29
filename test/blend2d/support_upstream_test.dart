// Compares the port of bl::IntOps, bl::Math, BLRandom, BLRgba* and
// bl::HashOps with what upstream Blend2D computes:
// test/data/blend2d_support.txt is the output of
// tool/upstream_blend2d/support_dump.cpp (arm64 build; regenerate with
// `dart run tool/gen_blend2d_data.dart <build-dir> support`). Every line is
// recomputed here from the same BLRandom inputs and must be identical.
//
// The only host dependent values are the ones computed with libm (cubic
// roots use acos/cos/cbrt; cbrt and hypot): the arm64 and x86_64 builds of
// upstream differ in the last ulps there, so those are compared with a small
// ulp tolerance; everything else is bit-exact.

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/random.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/support/hashops.dart';
import 'package:asmjit/src/blend2d/support/intops.dart';
import 'package:asmjit/src/blend2d/support/math.dart';
import 'package:test/test.dart';

String h8(int x) =>
    (x & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0');
String h2(int x) => (x & 0xFF).toRadixString(16).toUpperCase().padLeft(2, '0');
String h4(int x) =>
    (x & 0xFFFF).toRadixString(16).toUpperCase().padLeft(4, '0');
String h6(int x) =>
    (x & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0');
String h16(int x) => h8(x >>> 32) + h8(x);
String f32h(double x) => h8(Math.f32ToBits(x));
String f64h(double x) => h16(Math.f64ToBits(x));

const List<int> u32Values = <int>[
  0, 1, 2, 3, 0x7F, 0x80, 0xFF, 0x100, 0x7FFF, 0x8000, 0xFFFF, 0x10000, //
  0x00FF00FF, 0x0F0F0F0F, 0x12345678, 0x7FFFFFFF, 0x80000000, 0x80000001,
  0x88888888, 0xFFFFFFFE, 0xFFFFFFFF, 0xF0000000, 0x000FFF00, 0x00000FF0,
];

Map<String, List<String>> loadSections() {
  final Map<String, List<String>> out = <String, List<String>>{};
  List<String>? cur;
  for (final String line
      in File('test/data/blend2d_support.txt').readAsLinesSync()) {
    if (line.startsWith('=== ')) {
      cur = out[line.substring(4)] = <String>[];
    } else {
      cur!.add(line);
    }
  }
  return out;
}

void expectLines(List<String> expected, List<String> actual) {
  expect(actual.length, expected.length);
  for (int i = 0; i < expected.length; i++) {
    if (actual[i] != expected[i]) {
      fail(
          'line $i differs:\n  upstream: ${expected[i]}\n  port:     ${actual[i]}');
    }
  }
}

List<String> intops32(BLRandom rnd) {
  final List<String> out = <String>[];
  for (int i = 0; i < 24 + 200; i++) {
    final int x =
        i < 24 ? u32Values[i] : rnd.nextUInt32() >>> (rnd.nextUInt32() & 31);
    final StringBuffer sb = StringBuffer();
    sb.write('${h8(x)} clz=${x != 0 ? IntOps.clz32(x) : 32} '
        'ctz=${x != 0 ? IntOps.ctz32(x) : 32} pop=${IntOps.popCount32(x)} '
        'bs16=${h4(IntOps.byteSwap16(x & 0xFFFF))} bs24=${h6(IntOps.byteSwap24(x))} '
        'bs32=${h8(IntOps.byteSwap32(x))} bit8=${h2(IntOps.bitSwap8(x))} '
        'bit16=${h4(IntOps.bitSwap16(x))} bit32=${h8(IntOps.bitSwap32(x))} '
        'pow2=${IntOps.isPowerOf2(x) ? 1 : 0} apow2=${h8(IntOps.alignUpPowerOf2_32(x))} '
        'cons=${IntOps.isBitMaskConsecutive32(x) ? 1 : 0} '
        'fill=${h8(IntOps.fillTrailingBits32(x))}');
    for (final int n in <int>[0, 1, 7, 16, 31]) {
      sb.write(' r$n=${h8(IntOps.rol32(x, n))}/${h8(IntOps.ror32(x, n))}');
    }
    sb.write(' a16=${h8(IntOps.alignUp(x, 16))} '
        'ad16=${IntOps.alignUpDiff(x, 16) & 0xF} ad=${h8(IntOps.alignDown(x, 64))}');
    out.add(sb.toString());
  }
  return out;
}

List<String> intops64(BLRandom rnd) {
  final List<String> out = <String>[];
  for (int i = 0; i < 200; i++) {
    int x = rnd.nextUInt64() >>> (rnd.nextUInt32() & 63);
    if (i == 0) x = 0;
    if (i == 1) x = -1;
    if (i == 2) x = 1 << 63;
    final StringBuffer sb = StringBuffer();
    sb.write('${h16(x)} clz=${x != 0 ? IntOps.clz64(x) : 64} '
        'ctz=${x != 0 ? IntOps.ctz64(x) : 64} pop=${IntOps.popCount64(x)} '
        'bs64=${h16(IntOps.byteSwap64(x))} bit64=${h16(IntOps.bitSwap64(x))} '
        'pow2=${IntOps.isPowerOf2(x) ? 1 : 0} apow2=${h16(IntOps.alignUpPowerOf2(x))} '
        'cons=${IntOps.isBitMaskConsecutive64(x) ? 1 : 0} '
        'fill=${h16(IntOps.fillTrailingBits64(x))}');
    for (final int n in <int>[0, 1, 33, 63]) {
      sb.write(' r$n=${h16(IntOps.rol64(x, n))}/${h16(IntOps.ror64(x, n))}');
    }
    out.add(sb.toString());
  }
  return out;
}

String _of(OverflowFlag of) => of.isSet ? '1' : '0';

List<String> overflow(BLRandom rnd) {
  final List<String> out = <String>[];
  for (int i = 0; i < 150; i++) {
    int a32 = rnd.nextUInt32() >>> (rnd.nextUInt32() & 31);
    int b32 = rnd.nextUInt32() >>> (rnd.nextUInt32() & 31);
    int a64 = rnd.nextUInt64() >>> (rnd.nextUInt32() & 63);
    int b64 = rnd.nextUInt64() >>> (rnd.nextUInt32() & 63);
    if ((i & 1) != 0) {
      a32 = ~a32 & 0xFFFFFFFF;
      a64 = ~a64;
    }
    if ((i & 2) != 0) {
      b32 = ~b32 & 0xFFFFFFFF;
      b64 = ~b64;
    }

    final List<OverflowFlag> f =
        List<OverflowFlag>.generate(6, (_) => OverflowFlag());
    final int si1 =
        IntOps.addOverflowI32(IntOps.toI32(a32), IntOps.toI32(b32), f[0]);
    final int si2 =
        IntOps.subOverflowI32(IntOps.toI32(a32), IntOps.toI32(b32), f[1]);
    final int si3 =
        IntOps.mulOverflowI32(IntOps.toI32(a32), IntOps.toI32(b32), f[2]);
    final int ui1 = IntOps.addOverflowU32(a32, b32, f[3]);
    final int ui2 = IntOps.subOverflowU32(a32, b32, f[4]);
    final int ui3 = IntOps.mulOverflowU32(a32, b32, f[5]);
    final int bm = b32 & 0x7FFFFFFF;
    out.add(
        '${h8(a32)} ${h8(b32)} i32 ${h8(si1)}:${_of(f[0])} ${h8(si2)}:${_of(f[1])} '
        '${h8(si3)}:${_of(f[2])} u32 ${h8(ui1)}:${_of(f[3])} ${h8(ui2)}:${_of(f[4])} '
        '${h8(ui3)}:${_of(f[5])} sat ${h8(IntOps.uaddSaturate32(a32, b32))} '
        '${h8(IntOps.usubSaturate32(a32, b32))} ${h8(IntOps.umulSaturate32(a32, b32))} '
        'byte=${h2(IntOps.clampToByte(IntOps.toI32(a32)))}/${h2(IntOps.clampToByteU32(a32))} '
        'word=${h4(IntOps.clampToWord(IntOps.toI32(a32)))}/${h4(IntOps.clampToWordU32(a32))} '
        'pmod=${bm != 0 ? IntOps.pmodI32(a32, bm) : 0}');

    final List<OverflowFlag> o =
        List<OverflowFlag>.generate(6, (_) => OverflowFlag());
    final int s1 = IntOps.addOverflowI64(a64, b64, o[0]);
    final int s2 = IntOps.subOverflowI64(a64, b64, o[1]);
    final int s3 = IntOps.mulOverflowI64(a64, b64, o[2]);
    final int u1 = IntOps.addOverflowU64(a64, b64, o[3]);
    final int u2 = IntOps.subOverflowU64(a64, b64, o[4]);
    final int u3 = IntOps.mulOverflowU64(a64, b64, o[5]);
    out.add(
        '${h16(a64)} ${h16(b64)} i64 ${h16(s1)}:${_of(o[0])} ${h16(s2)}:${_of(o[1])} '
        '${h16(s3)}:${_of(o[2])} u64 ${h16(u1)}:${_of(o[3])} ${h16(u2)}:${_of(o[4])} '
        '${h16(u3)}:${_of(o[5])} sat ${h16(IntOps.uaddSaturate64(a64, b64))} '
        '${h16(IntOps.usubSaturate64(a64, b64))} ${h16(IntOps.umulSaturate64(a64, b64))}');
  }
  return out;
}

final double _f1e25 = Math.f32(1e25);

List<String> mathF32(BLRandom rnd) {
  final List<String> out = <String>[];
  for (int i = 0; i < 1000; i++) {
    double x;
    switch (i % 4) {
      case 0:
        final double a = Math.f32(rnd.nextDouble());
        final double sign = rnd.nextDouble() < 0.5 ? 1.0 : -1.0;
        x = Math.f32(Math.f32(a * _f1e25) * sign);
      case 1:
        x = Math.f32(rnd.nextDouble() * 64.0 - 32.0);
      case 2:
        x = Math.f32(((rnd.nextUInt32() & 0xFFFF) - 32768).toDouble() * 0.5);
      default:
        x = Math.f32(rnd.nextDouble() * 1e7 - 5e6);
    }
    out.add('${f32h(x)} t=${f32h(Math.trunc(x))} f=${f32h(Math.floor(x))} '
        'c=${f32h(Math.ceil(x))} n=${f32h(Math.nearbyF32(x))} '
        'r=${f32h(Math.roundF32(x))} fr=${f32h(Math.f32(x - Math.floor(x)))}');
  }
  return out;
}

List<String> mathF64(BLRandom rnd) {
  final List<String> out = <String>[];
  for (int i = 0; i < 1000; i++) {
    double x;
    switch (i % 5) {
      case 0:
        final double a = rnd.nextDouble() * 1e52;
        x = a * (rnd.nextDouble() < 0.5 ? 1.0 : -1.0);
      case 1:
        x = rnd.nextDouble() * 64.0 - 32.0;
      case 2:
        x = ((rnd.nextUInt32() & 0xFFFF) - 32768).toDouble() * 0.5;
      case 3:
        x = rnd.nextDouble() * 8e9 - 4e9;
      default:
        x = rnd.nextDouble() * 4e18 - 2e18;
    }
    final StringBuffer sb = StringBuffer();
    sb.write('${f64h(x)} t=${f64h(Math.trunc(x))} f=${f64h(Math.floor(x))} '
        'c=${f64h(Math.ceil(x))} n=${f64h(Math.nearby(x))} '
        'r=${f64h(Math.round(x))} fr=${f64h(Math.frac(x))}');
    if (x > -2147483648.0 && x < 2147483647.0) {
      sb.write(' ni=${Math.nearbyToInt(x)} ti=${Math.truncToInt(x)} '
          'fi=${Math.floorToInt(x)} ci=${Math.ceilToInt(x)} ri=${Math.roundToInt(x)}');
    }
    if (x > -9.2e18 && x < 9.2e18) {
      sb.write(' ni64=${Math.nearbyToInt64(x)} ti64=${Math.truncToInt64(x)} '
          'fi64=${Math.floorToInt64(x)} ci64=${Math.ceilToInt64(x)} '
          'ri64=${Math.roundToInt64(x)}');
    }
    final double y = rnd.nextDouble() * 10.0 + 0.5;
    sb.write(' rep=${f64h(Math.repeat(x, y))}');
    out.add(sb.toString());
  }
  return out;
}

/// Distance in ulps between two doubles given as hex bit patterns.
int ulpDistance(String a, String b) {
  int key(String h) {
    final int bits = int.parse(h.substring(0, 8), radix: 16) << 32 |
        int.parse(h.substring(8), radix: 16);
    return bits < 0 ? -(bits & 0x7FFFFFFFFFFFFFFF) : bits;
  }

  return (key(a) - key(b)).abs();
}

double _hexToDouble(String h) =>
    Math.f64FromBits(int.parse(h.substring(0, 8), radix: 16) << 32 |
        int.parse(h.substring(8), radix: 16));

/// Within [maxUlps], or (for the cubic roots, `maxUlps > 1`) within 1e-12
/// relative / absolute (a root that cancels to 0.0 upstream can be 1e-16 in
/// the port).
bool _close(String a, String b, int maxUlps) {
  if (ulpDistance(a, b) <= maxUlps) return true;
  if (maxUlps <= 1) return false;
  final double x = _hexToDouble(a);
  final double y = _hexToDouble(b);
  final double m = x.abs() > 1.0 ? x.abs() : 1.0;
  return (x - y).abs() <= 1e-12 * m;
}

/// Compares token by token; tokens that differ must be doubles within
/// [maxUlps] (only allowed in [libmTokens] positions, from the first index
/// whose token starts with one of the prefixes).
void expectLinesUlp(List<String> expected, List<String> actual, int maxUlps,
    bool Function(int tokenIndex, List<String> tokens) libm) {
  expect(actual.length, expected.length);
  int inexact = 0;
  for (int i = 0; i < expected.length; i++) {
    final List<String> e = expected[i].split(' ');
    final List<String> a = actual[i].split(' ');
    expect(a.length, e.length,
        reason: 'line $i:\n${expected[i]}\n${actual[i]}');
    for (int k = 0; k < e.length; k++) {
      if (e[k] == a[k]) continue;
      String ev = e[k], av = a[k];
      final int eq = ev.indexOf('=');
      if (eq >= 0) {
        expect(av.substring(0, eq + 1), ev.substring(0, eq + 1));
        ev = ev.substring(eq + 1);
        av = av.substring(eq + 1);
      }
      if (!libm(k, e) || ev.length != 16 || !_close(ev, av, maxUlps)) {
        fail(
            'line $i token $k differs:\n  upstream: ${expected[i]}\n  port:     ${actual[i]}');
      }
      inexact++;
    }
  }
  // Keep the tolerance honest: the libm differences are rare.
  expect(inexact, lessThan(expected.length ~/ 4));
}

List<String> mathRoots(BLRandom rnd) {
  final List<String> out = <String>[];
  final Float64List p = Float64List(4);
  for (int i = 0; i < 400; i++) {
    for (int j = 0; j < 4; j++) {
      p[j] = rnd.nextDouble() * 20.0 - 10.0;
      if ((rnd.nextUInt32() & 7) == 0) {
        p[j] = ((rnd.nextUInt32() % 9) - 4).toDouble();
      }
    }
    final Float64List q = Float64List(2);
    final int nq = Math.quadRoots(
        q, p[0], p[1], p[2], BLMathConst.kDoubleLowest, BLMathConst.kDoubleMax);
    final Float64List q01 = Float64List(2);
    final int nq01 = Math.quadRoots(q01, p[0], p[1], p[2], 0.0, 1.0);
    final Float64List c = Float64List(3);
    final int nc = Math.cubicRoots(
        c, p, BLMathConst.kDoubleLowest, BLMathConst.kDoubleMax);
    final StringBuffer sb = StringBuffer(
        '${f64h(p[0])} ${f64h(p[1])} ${f64h(p[2])} ${f64h(p[3])} q=$nq');
    for (int k = 0; k < nq; k++) {
      sb.write(' ${f64h(q[k])}');
    }
    sb.write(' q01=$nq01');
    for (int k = 0; k < nq01; k++) {
      sb.write(' ${f64h(q01[k])}');
    }
    sb.write(' c=$nc');
    for (int k = 0; k < nc; k++) {
      sb.write(' ${f64h(c[k])}');
    }
    out.add(sb.toString());
  }
  return out;
}

List<String> mathCbrtHypot(BLRandom rnd) {
  final List<String> out = <String>[];
  for (int i = 0; i < 300; i++) {
    final double x =
        (rnd.nextDouble() * 2.0 - 1.0) * ((i & 1) != 0 ? 1e6 : 10.0);
    final double y =
        (rnd.nextDouble() * 2.0 - 1.0) * ((i & 2) != 0 ? 1e6 : 10.0);
    out.add('${f64h(x)} ${f64h(y)} cbrt=${f64h(Math.cbrt(x))} '
        'hypot=${f64h(Math.hypot(x, y))}');
  }
  return out;
}

List<String> random() {
  final List<String> out = <String>[];
  for (final int seed in <int>[0, 1, 3, 0x123456789ABCDEF, -1, 0]) {
    final BLRandom r = BLRandom(seed);
    final StringBuffer sb =
        StringBuffer('seed=${h16(seed)} data=${h16(r.data0)},${h16(r.data1)}');
    for (int i = 0; i < 8; i++) {
      sb.write(' ${h16(r.nextUInt64())}');
    }
    for (int i = 0; i < 4; i++) {
      sb.write(' ${h8(r.nextUInt32())}');
    }
    for (int i = 0; i < 4; i++) {
      sb.write(' ${f64h(r.nextDouble())}');
    }
    out.add(sb.toString());
  }
  return out;
}

List<String> rgba() {
  final List<String> out = <String>[];
  final BLRandom rnd = BLRandom(42);
  for (int i = 0; i < 400; i++) {
    final List<double> c = List<double>.filled(4, 0.0);
    for (int j = 0; j < 4; j++) {
      final int k = rnd.nextUInt32() % 8;
      c[j] = k == 0
          ? 0.0
          : k == 1
              ? 1.0
              : k == 2
                  ? Math.f32(rnd.nextDouble() * 3.0 - 1.0)
                  : Math.f32(rnd.nextDouble());
    }
    final BLRgba rgba = BLRgba(c[0], c[1], c[2], c[3]);
    final int v32 = rnd.nextUInt32();
    final int v64 = rnd.nextUInt64();
    final BLRgba f32 = BLRgba.fromRgba32(BLRgba32(v32));
    final BLRgba f64 = BLRgba.fromRgba64(BLRgba64(v64));
    out.add('${f32h(c[0])} ${f32h(c[1])} ${f32h(c[2])} ${f32h(c[3])} -> '
        '${h8(rgba.toRgba32().value)} ${h16(rgba.toRgba64().value)} | '
        '${h8(v32)} -> ${f32h(f32.r)} ${f32h(f32.g)} ${f32h(f32.b)} ${f32h(f32.a)} '
        'r64=${h16(BLRgba64.fromRgba32(BLRgba32(v32)).value)} | '
        '${h16(v64)} -> ${f32h(f64.r)} ${f32h(f64.g)} ${f32h(f64.b)} ${f32h(f64.a)} '
        'r32=${h8(BLRgba32.fromRgba64(BLRgba64(v64)).value)} | '
        'op=${rgba.isOpaque ? 1 : 0} tr=${rgba.isTransparent ? 1 : 0}');
  }
  return out;
}

List<String> hashops() {
  final List<List<int>> strings = <List<int>>[
    for (final String s in <String>[
      '', 'a', 'A', 'Blend2D', 'BLEND2D', 'blend2d', 'Hello World!', //
    ])
      s.codeUnits,
    <int>[0xFF, 0x80, 0x7F],
    'The Quick Brown Fox'.codeUnits,
  ];
  return <String>[
    for (final List<int> s in strings)
      '[${s.map(h2).join()}] ${h8(HashOps.hashString(s))} '
          '${h8(HashOps.hashStringCI(s))}',
  ];
}

void main() {
  final Map<String, List<String>> data = loadSections();

  test('intops (32-bit, 64-bit, overflow)', () {
    final BLRandom rnd = BLRandom(0x1234);
    expectLines(data['intops32']!, intops32(rnd));
    expectLines(data['intops64']!, intops64(rnd));
    expectLines(data['overflow']!, overflow(rnd));
  });

  test('math rounding (float and double)', () {
    final BLRandom rnd = BLRandom(0x123456789ABCDEF);
    expectLines(data['math_f32']!, mathF32(rnd));
    expectLines(data['math_f64']!, mathF64(rnd));

    // quad_roots is exact (only sqrt); cubic roots go through libm (acos,
    // cos, cbrt) and Cardano's formula amplifies 1-ulp differences of cbrt
    // when u and v nearly cancel, hence 2^12 ulps (~1e-12 relative).
    final List<String> roots = mathRoots(rnd);
    expectLinesUlp(data['math_roots']!, roots, 1 << 12,
        (int k, List<String> t) {
      return k > t.indexWhere((String s) => s.startsWith('c='));
    });
    expectLinesUlp(data['math_cbrt_hypot']!, mathCbrtHypot(rnd), 1,
        (int k, List<String> t) => k >= 2);
  });

  test('BLRandom', () => expectLines(data['random']!, random()));
  test(
      'BLRgba / BLRgba32 / BLRgba64', () => expectLines(data['rgba']!, rgba()));
  test('HashOps', () => expectLines(data['hashops']!, hashops()));
}
