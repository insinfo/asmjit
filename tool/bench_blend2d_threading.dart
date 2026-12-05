// Microbenchmarks of the threading primitives (lib/src/blend2d/threading):
// cost of an atomic operation (leaf FFI call to generated code), futex
// wake-up latency between two isolates (ping-pong) and the time to start a
// worker isolate of the thread pool.
//
//   dart compile exe tool/bench_blend2d_threading.dart -o /tmp/bench_thr
//   /tmp/bench_thr

import 'dart:ffi';
import 'dart:isolate';

import 'package:asmjit/src/blend2d/threading/futex.dart';
import 'package:asmjit/src/blend2d/threading/nativeatomic.dart';
import 'package:asmjit/src/blend2d/threading/thread.dart';
import 'package:asmjit/src/blend2d/threading/threadpool.dart';
import 'package:ffi/ffi.dart' as ffi;

const int kRounds = 20000;

void _pong(List<Object> args) {
  final Pointer<Uint32> word = Pointer<Uint32>.fromAddress(args[0] as int);
  final NativeAtomicOps ops = NativeAtomicOps.instance;
  for (int i = 0; i < kRounds; i++) {
    while (ops.load32(word) == 2 * i) {
      Futex.wait(word, 2 * i, 100000);
    }
    ops.store32(word, 2 * i + 2);
    Futex.wakeOne(word);
  }
  (args[1] as SendPort).send(0);
}

Future<void> main() async {
  final Pointer<Uint32> p = ffi.calloc<Uint32>(16);
  final Pointer<Uint64> q = (p + 8).cast<Uint64>();

  for (final NativeAtomicBackend backend in NativeAtomicOps.supportedBackends) {
    final NativeAtomicOps ops = NativeAtomicOps.forBackend(backend);
    for (int warm = 0; warm < 2; warm++) {
      final Stopwatch sw = Stopwatch()..start();
      const int n = 2000000;
      for (int i = 0; i < n; i++) {
        ops.fetchAdd32(p, 1);
      }
      final double addNs = sw.elapsedMicroseconds * 1000 / n;
      sw.reset();
      for (int i = 0; i < n; i++) {
        ops.compareExchange64(q, i, i + 1);
      }
      final double casNs = sw.elapsedMicroseconds * 1000 / n;
      sw.reset();
      for (int i = 0; i < n; i++) {
        ops.load32(p);
      }
      final double loadNs = sw.elapsedMicroseconds * 1000 / n;
      if (warm == 1) {
        print('atomics ${backend.name.padRight(8)} fetchAdd32 '
            '${addNs.toStringAsFixed(1)} ns, cas64 ${casNs.toStringAsFixed(1)}'
            ' ns, load32 ${loadNs.toStringAsFixed(1)} ns');
      }
      q.value = 0;
    }
  }

  // Futex ping-pong: one round trip = two wake-ups.
  final NativeAtomicOps ops = NativeAtomicOps.instance;
  p.value = 0;
  final ReceivePort done = ReceivePort();
  await Isolate.spawn(_pong, <Object>[p.address, done.sendPort]);
  final Stopwatch sw = Stopwatch()..start();
  for (int i = 0; i < kRounds; i++) {
    ops.store32(p, 2 * i + 1);
    Futex.wakeOne(p);
    while (ops.load32(p) == 2 * i + 1) {
      Futex.wait(p, 2 * i + 1, 100000);
    }
  }
  final double rtUs = sw.elapsedMicroseconds / kRounds;
  await done.first;
  done.close();
  print('futex (${FutexOps.defaultBackend.name}) ping-pong round trip '
      '${rtUs.toStringAsFixed(2)} us');

  // Worker isolate start (spawn + first run of the loop).
  for (final int n in const <int>[1, 4]) {
    final BLInternalThreadPool tp =
        blThreadPoolCreate(BLIsolateThreadBackend(const <BLThreadFunc>[]));
    sw.reset();
    await tp.warmUp(n);
    print('thread pool warm-up of $n isolate(s): '
        '${(sw.elapsedMicroseconds / 1000).toStringAsFixed(2)} ms');
    tp.release();
    await tp.whenThreadsExited();
  }
  ffi.calloc.free(p);
}
