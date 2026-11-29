// Shared helpers of the blend2d_geometry_*_test.dart tests: reading the data
// recorded from upstream Blend2D by tool/upstream_blend2d_geometry/
// geometry_dump.cpp (test/data/blend2d_geometry_*.txt).
//
// Each line is one case: space separated tokens, doubles as 16 hex digits
// (IEEE 754 bits), ints in decimal (`M` = SIZE_MAX), and after `|` the libm
// calls upstream made (`s|c|t|a|b <x> <r>`, `A|p <x> <y> <r>`). [LibmReplay]
// returns those results so the comparisons are bit-exact on every host,
// whatever its libm rounds like; a call that wasn't recorded fails the test
// (the port would pass a different argument than upstream).
import 'package:asmjit/src/blend2d/core/api.dart' show BLModifyOp, blSizeMax;
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/path.dart';
import 'package:asmjit/src/blend2d/support/math.dart';

final ByteData _bd = ByteData(8);

/// Parses a 16 hex digit IEEE 754 bit pattern.
double hd(String s) {
  _bd.setUint32(0, int.parse(s.substring(0, 8), radix: 16));
  _bd.setUint32(4, int.parse(s.substring(8, 16), radix: 16));
  return _bd.getFloat64(0);
}

/// Formats [v] as 16 hex digits.
String dh(double v) {
  _bd.setFloat64(0, v);
  return _bd.getUint32(0).toRadixString(16).padLeft(8, '0') +
      _bd.getUint32(4).toRadixString(16).padLeft(8, '0');
}

/// Bit-exact equality, except that all NaNs are equal (C and Dart produce
/// NaNs with different sign bits / payloads in equivalent operations, e.g.
/// `0.0 / 0.0` is `-NaN` on x86).
bool sameD(double a, double b) {
  if (a.isNaN || b.isNaN) return a.isNaN && b.isNaN;
  return dh(a) == dh(b);
}

/// Parses a decimal or `M` (SIZE_MAX, [blSizeMax] in the port).
int pu(String s) => s == 'M' ? blSizeMax : int.parse(s);

/// Reads `test/data/<name>`, skipping comments and empty lines.
List<String> readData(String name) => File('test/data/$name')
    .readAsLinesSync()
    .where((l) => l.isNotEmpty && !l.startsWith('#'))
    .toList();

/// Token reader over a line.
final class Tokens {
  final List<String> t;
  int i = 0;

  Tokens(String line) : t = line.split(' ');

  bool get atEnd => i >= t.length;
  String peek() => t[i];
  String s() => t[i++];
  double d() => hd(t[i++]);
  int n() => pu(t[i++]);

  void expect(String s) {
    final v = t[i++];
    if (v != s) throw FormatException('expected "$s", got "$v" at $i');
  }

  List<double> ds(int count) => [for (var k = 0; k < count; k++) d()];
}

/// Replays the libm results upstream recorded for one case (see the file
/// comment).
final class LibmReplay implements BLLibm {
  final Map<String, double> _map = {};

  /// Libm calls of the port that were not recorded.
  final List<String> missing = [];

  LibmReplay(List<String> tokens) {
    var i = 0;
    while (i < tokens.length) {
      final fn = tokens[i++];
      if (fn.isEmpty) continue;
      final two = fn == 'A' || fn == 'p';
      final a = tokens[i++];
      final b = two ? tokens[i++] : '';
      final r = hd(tokens[i++]);
      _map.putIfAbsent('$fn $a $b', () => r);
    }
  }

  /// The libm calls after the `|` of [line].
  factory LibmReplay.ofLine(String line) {
    final k = line.indexOf('|');
    return LibmReplay(
        k < 0 ? const [] : line.substring(k + 1).trim().split(' '));
  }

  double _get(String fn, double a, [double? b]) {
    final key = '$fn ${dh(a)} ${b == null ? '' : dh(b)}';
    final r = _map[key];
    if (r == null) {
      missing.add(key);
      return double.nan;
    }
    return r;
  }

  @override
  double sin(double x) => _get('s', x);
  @override
  double cos(double x) => _get('c', x);
  @override
  double tan(double x) => _get('t', x);
  @override
  double acos(double x) => _get('a', x);
  @override
  double atan2(double y, double x) => _get('A', y, x);
  @override
  double pow(double x, double y) => _get('p', x, y);
  @override
  double cbrt(double x) => _get('b', x);
}

/// Runs [body] with [replay] installed as the port's libm.
T withLibm<T>(LibmReplay replay, T Function() body) {
  blLibmOverride = replay;
  try {
    return body();
  } finally {
    blLibmOverride = null;
  }
}

/// The part of [line] before the libm calls.
String casePart(String line) {
  final k = line.indexOf(' |');
  return k < 0 ? line : line.substring(0, k);
}

/// The hash upstream's dump computes over a path (word-wise FNV-1a over the
/// size, the commands and the vertex bits, NaN canonical) as 16 hex digits.
String pathHash(BLPath p) => pathDataHash(p.commandData, p.vertexData, p.size);

String pathDataHash(Uint8List cmd, Float64List vtx, int n) {
  var hi = 0xcbf29ce4;
  var lo = 0x84222325;
  void mix(int vhi, int vlo) {
    hi ^= vhi;
    lo ^= vlo;
    // (hi:lo) * 0x100000001b3 mod 2^64 = (hi:lo) * 0x1b3 + (lo << 40).
    final l = lo * 0x1b3;
    final h = hi * 0x1b3 + (l ~/ 0x100000000) + (lo << 8);
    lo = l & 0xFFFFFFFF;
    hi = h & 0xFFFFFFFF;
  }

  mix(0, n);
  for (var i = 0; i < n; i++) {
    mix(0, cmd[i]);
  }
  for (var i = 0; i < n * 2; i++) {
    final v = vtx[i];
    if (v.isNaN) {
      mix(0x7ff80000, 0);
    } else {
      _bd.setFloat64(0, v);
      mix(_bd.getUint32(0), _bd.getUint32(4));
    }
  }
  return hi.toRadixString(16).padLeft(8, '0') +
      lo.toRadixString(16).padLeft(8, '0');
}

/// Writes raw path data (`<n> <cmds hex | -> <vertices...>`) read by [t] into
/// [p] (replacing its content).
void readRawPath(Tokens t, BLPath p) {
  final n = t.n();
  final cmds = t.s();
  final index = [0];
  p.clear();
  p.modifyOp(BLModifyOp.kAssignFit, n, index);
  final impl = p.impl;
  for (var i = 0; i < n; i++) {
    impl.commandData[i] =
        int.parse(cmds.substring(i * 2, i * 2 + 2), radix: 16);
    impl.vertexData[i * 2] = t.d();
    impl.vertexData[i * 2 + 1] = t.d();
  }
}

/// Compares [p] with raw path data read from [t]; returns a description of
/// the first difference or null.
String? diffRawPath(Tokens t, BLPath p) {
  final n = t.n();
  final cmds = t.s();
  final vs = t.ds(n * 2);
  if (n != p.size) return 'size ${p.size} != $n';
  for (var i = 0; i < n; i++) {
    final c = int.parse(cmds.substring(i * 2, i * 2 + 2), radix: 16);
    if (c != p.commandAt(i)) return 'cmd[$i] ${p.commandAt(i)} != $c';
    if (!sameD(vs[i * 2], p.vertexData[i * 2]) ||
        !sameD(vs[i * 2 + 1], p.vertexData[i * 2 + 1])) {
      return 'vtx[$i] (${p.vertexData[i * 2]}, ${p.vertexData[i * 2 + 1]}) '
          '!= (${vs[i * 2]}, ${vs[i * 2 + 1]})';
    }
  }
  return null;
}
