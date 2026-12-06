// Support of the multithreaded rendering tests (test/blend2d/mt/).
//
// Worker isolates build edges of jobs (strokes call libm), so the libm
// results upstream recorded for a scene must be replayed in every worker
// isolate too (geometry_data.dart's `LibmReplay` lives in the test isolate).
// The recorded calls of the current scene are written to a native table
// ([NativeLibmTable]) that a `BLLibm` installed in each worker isolate
// ([_installLibmReplay], run on every thread of the global pool by
// [mtSetUpThreadPool]) reads.

import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/raster/workersynchronization.dart';
import 'package:asmjit/src/blend2d/support/math.dart';
import 'package:asmjit/src/blend2d/threading/atomic.dart';
import 'package:asmjit/src/blend2d/threading/thread.dart';
import 'package:asmjit/src/blend2d/threading/threadpool.dart';
import 'package:ffi/ffi.dart' as ffi;

import '../geometry_data.dart';

/// The libm calls of a scene in native memory: a header (entry count, the
/// address of the entries, the number of missing calls, the number of
/// installed workers) and sorted entries of 4 64-bit words (function, a, b,
/// result).
final class NativeLibmTable {
  NativeLibmTable() : header = ffi.calloc<Uint64>(4).address;

  final int header;
  int _entries = 0;
  int _capacity = 0;

  static int _fnCode(String fn) => fn.codeUnitAt(0);

  static final ByteData _bits = ByteData(8);
  static int _u64(double v) {
    _bits.setFloat64(0, v, Endian.host);
    return _bits.getUint64(0, Endian.host);
  }

  /// Loads the libm tokens of a scene (the part after ` | `).
  void load(List<String> tokens) {
    final List<List<int>> rows = <List<int>>[];
    final Set<String> seen = <String>{};
    int i = 0;
    while (i < tokens.length) {
      final String fn = tokens[i++];
      if (fn.isEmpty) continue;
      final bool two = fn == 'A' || fn == 'p';
      final String a = tokens[i++];
      final String b = two ? tokens[i++] : '';
      final String r = tokens[i++];
      if (!seen.add('$fn $a $b')) continue;
      rows.add(<int>[
        _fnCode(fn),
        _u64(hd(a)),
        two ? _u64(hd(b)) : 0,
        _u64(hd(r)),
      ]);
    }
    rows.sort(_compare);
    if (rows.length > _capacity) {
      if (_entries != 0) ffi.calloc.free(Pointer<Uint64>.fromAddress(_entries));
      _capacity = rows.length + 1024;
      _entries = ffi.calloc<Uint64>(_capacity * 4).address;
    }
    final Uint64List e =
        Pointer<Uint64>.fromAddress(_entries).asTypedList(rows.length * 4);
    for (int k = 0; k < rows.length; k++) {
      e.setRange(k * 4, k * 4 + 4, rows[k]);
    }
    final Uint64List h = Pointer<Uint64>.fromAddress(header).asTypedList(4);
    h[0] = rows.length;
    h[1] = _entries;
    h[2] = 0;
  }

  /// Libm calls of the workers that were not recorded.
  int get missing => Pointer<Uint64>.fromAddress(header + 16).value;

  static int _compare(List<int> x, List<int> y) {
    for (int k = 0; k < 3; k++) {
      final int c = _cmpU64(x[k], y[k]);
      if (c != 0) return c;
    }
    return 0;
  }

  static int _cmpU64(int a, int b) =>
      (a ^ 0x8000000000000000).compareTo(b ^ 0x8000000000000000);
}

/// The `BLLibm` of a worker isolate (reads the table at [header]).
final class _NativeLibmReplay implements BLLibm {
  _NativeLibmReplay(this.header);

  final int header;

  static final ByteData _bits = ByteData(8);

  static int _u64(double v) {
    _bits.setFloat64(0, v, Endian.host);
    return _bits.getUint64(0, Endian.host);
  }

  static double _f64(int v) {
    _bits.setUint64(0, v, Endian.host);
    return _bits.getFloat64(0, Endian.host);
  }

  double _get(int fn, double a, double b, double Function() fallback) {
    final Uint64List h = Pointer<Uint64>.fromAddress(header).asTypedList(4);
    final int n = h[0];
    final Uint64List e = Pointer<Uint64>.fromAddress(h[1]).asTypedList(n * 4);
    final int ka = _u64(a);
    final int kb = fn == 0x41 || fn == 0x70 ? _u64(b) : 0;
    int lo = 0;
    int hi = n - 1;
    while (lo <= hi) {
      final int mid = (lo + hi) >> 1;
      int c = NativeLibmTable._cmpU64(e[mid * 4], fn);
      if (c == 0) c = NativeLibmTable._cmpU64(e[mid * 4 + 1], ka);
      if (c == 0) c = NativeLibmTable._cmpU64(e[mid * 4 + 2], kb);
      if (c == 0) return _f64(e[mid * 4 + 3]);
      if (c < 0) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    BLAtomic.fetchAdd64(header + 16, 1);
    return fallback();
  }

  @override
  double sin(double x) => _get(0x73, x, 0, () => _noOverride(() => blSin(x)));
  @override
  double cos(double x) => _get(0x63, x, 0, () => _noOverride(() => blCos(x)));
  @override
  double tan(double x) => _get(0x74, x, 0, () => _noOverride(() => blTan(x)));
  @override
  double acos(double x) => _get(0x61, x, 0, () => _noOverride(() => blAcos(x)));
  @override
  double atan2(double y, double x) =>
      _get(0x41, y, x, () => _noOverride(() => blAtan2(y, x)));
  @override
  double pow(double x, double y) =>
      _get(0x70, x, y, () => _noOverride(() => blPow(x, y)));
  @override
  double cbrt(double x) => _get(0x62, x, 0, () => _noOverride(() => blCbrt(x)));

  double _noOverride(double Function() f) {
    final BLLibm? o = blLibmOverride;
    blLibmOverride = null;
    try {
      return f();
    } finally {
      blLibmOverride = o;
    }
  }
}

/// A work function of the global pool: installs the libm replay of the
/// table at [data] in the worker isolate.
void _installLibmReplay(BLThread thread, int data) {
  blLibmOverride = _NativeLibmReplay(data);
  BLAtomic.fetchAdd64(data + 24, 1);
}

/// The libm table shared with the workers (null before
/// [mtSetUpThreadPool]).
NativeLibmTable? mtLibmTable;

/// Registers the test's work function, creates [threads] worker isolates
/// in the global pool and installs the libm replay in each of them. Call it
/// in `setUpAll()` before anything creates the global pool.
Future<void> mtSetUpThreadPool(int threads) async {
  WorkerSynchronization.watchdogMs = 120000;
  final NativeLibmTable table = mtLibmTable ??= NativeLibmTable();
  try {
    blThreadPoolSetGlobalFunctions(<BLThreadFunc>[_installLibmReplay]);
  } on StateError {
    // Already created (by another test of the same isolate).
  }
  final BLInternalThreadPool pool = blThreadPoolGlobal();
  await pool.warmUp(threads);

  final List<BLThread?> list = List<BLThread?>.filled(threads, null);
  final BLThreadPoolReason reason = BLThreadPoolReason();
  final int n = pool.acquireThreads(list, threads, 0, reason);
  final Pointer<Uint64> installed =
      Pointer<Uint64>.fromAddress(table.header + 24);
  final int before = installed.value;
  for (int i = 0; i < n; i++) {
    list[i]!.run(_installLibmReplay, table.header);
  }
  final Stopwatch sw = Stopwatch()..start();
  while (BLAtomic.load64Acquire(table.header + 24) - before < n) {
    if (sw.elapsed > const Duration(seconds: 30)) {
      throw StateError('worker isolates did not install the libm replay');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  pool.releaseThreads(list, n);
}
