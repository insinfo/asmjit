// Reader of test/data/blend2d_context_tester.txt, recorded by
// tool/upstream_blend2d/context_tester_dump.cpp (see its comment), and the
// libm replay used while the ported testers render its configurations.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:asmjit/src/blend2d/support/math.dart';

import '../geometry_data.dart' show hd, dh;

/// Hosts without JIT pipelines (32-bit processes, arm32 and riscv64, which
/// the CI runs under QEMU) run only the lighter parts of the tests of the
/// ported testing programs, unless BLEND2D_FULL_TESTS=1.
final bool lightTestingRuns = !PipeDynamicRuntime.isAvailable &&
    Platform.environment['BLEND2D_FULL_TESTS'] != '1';

/// Skip reason of the parts [lightTestingRuns] leaves out.
const String lightTestingSkip =
    'host without JIT pipelines (slow): BLEND2D_FULL_TESTS=1 runs it';

/// One `config` block of the data file.
final class TesterConfig {
  /// `simple` or `jit`.
  final String kind;

  /// The tester's command line arguments.
  final List<String> args;

  /// The `libm` line (upstream's libm results for the whole configuration).
  final String libm;

  /// The `run` lines without `run`, split on spaces (the run id first).
  final List<List<String>> runs;

  TesterConfig(this.kind, this.args, this.libm, this.runs);

  @override
  String toString() => '$kind ${args.join(' ')}';
}

List<TesterConfig> readTesterConfigs() {
  final List<TesterConfig> configs = [];
  String? kind;
  List<String> args = const [];
  String libm = '';
  List<List<String>> runs = [];

  void flush() {
    if (kind != null) configs.add(TesterConfig(kind, args, libm, runs));
  }

  for (final String line
      in File('test/data/blend2d_context_tester.txt').readAsLinesSync()) {
    if (line.isEmpty || line.startsWith('#')) continue;
    final List<String> parts = line.split(' ');
    switch (parts[0]) {
      case 'config':
        flush();
        kind = parts[1];
        args = parts.sublist(2);
        libm = '';
        runs = [];
      case 'libm':
        libm = line;
      case 'run':
        runs.add(parts.sublist(1));
    }
  }
  flush();
  return configs;
}

/// Replays upstream's libm results ([TesterConfig.libm]). `cbrt()` calls
/// whose result equals the port's own `cbrt()` ([blCbrtImpl], the same on
/// every host) were not recorded; other calls the port makes and upstream
/// didn't are counted in [missing] and computed with dart:math.
final class TesterLibm implements BLLibm {
  final Map<String, double> _map = {};
  final List<String> missing = [];

  TesterLibm(String libmLine) {
    final List<String> tokens = libmLine.split(' ');
    int i = 1;
    while (i < tokens.length) {
      final String fn = tokens[i++];
      if (fn.isEmpty) continue;
      final bool two = fn == 'A' || fn == 'p';
      final String a = tokens[i++].toLowerCase();
      final String b = two ? tokens[i++].toLowerCase() : '';
      final double r = hd(tokens[i++]);
      _map.putIfAbsent('$fn $a $b', () => r);
    }
  }

  double _get(String fn, double a, double? b, double Function() fallback) {
    final String key = '$fn ${dh(a)} ${b == null ? '' : dh(b)}';
    final double? r = _map[key];
    if (r != null) return r;
    if (fn != 'b' && missing.length < 100) missing.add(key);
    return fallback();
  }

  @override
  double sin(double x) => _get('s', x, null, () => math.sin(x));
  @override
  double cos(double x) => _get('c', x, null, () => math.cos(x));
  @override
  double tan(double x) => _get('t', x, null, () => math.tan(x));
  @override
  double acos(double x) => _get('a', x, null, () => math.acos(x));
  @override
  double atan2(double y, double x) => _get('A', y, x, () => math.atan2(y, x));
  @override
  double pow(double x, double y) =>
      _get('p', x, y, () => math.pow(x, y).toDouble());
  @override
  double cbrt(double x) => _get('b', x, null, () => blCbrtImpl(x));
}

/// Runs [body] with [libm] installed as the port's libm.
T withTesterLibm<T>(TesterLibm libm, T Function() body) {
  blLibmOverride = libm;
  try {
    return body();
  } finally {
    blLibmOverride = null;
  }
}

/// `%016llX` of a 64-bit hash.
String hex64(int v) =>
    ((v >>> 32) & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0') +
    (v & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0');

/// FNV-1a (64-bit) of [bytes] (the dumps hash files with it).
int fnv1a64(List<int> bytes) {
  int h = 0xcbf29ce484222325;
  for (final int b in bytes) {
    h = (h ^ b) * 0x100000001b3;
  }
  return h;
}
