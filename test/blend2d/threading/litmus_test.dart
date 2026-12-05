// Memory-model litmus tests of the native atomics (doc/design_multithread.md
// asks for MP and SB on every CI host) and of BLMutex shared by isolates.
//
// Two participants (the test isolate and a spawned one) run [kIterations]
// rounds separated by a barrier made of atomic counters; each round records
// what the participants observed and the test checks that the outcome
// forbidden by sequential consistency never happened:
//
//   MP (message passing): P0: data = 1; flag = 1 (release)
//                         P1: r0 = flag (acquire); r1 = data
//                         forbidden: r0 == 1 && r1 == 0
//   SB (store buffering): P0: x = 1; r0 = y      P1: y = 1; r1 = x
//                         forbidden: r0 == 0 && r1 == 0
//                         (loads after stores: needs sequentially
//                         consistent stores, as upstream's seq_cst ops)

import 'dart:ffi';
import 'dart:isolate';

import 'package:asmjit/src/blend2d/threading/mutex.dart';
import 'package:asmjit/src/blend2d/threading/nativeatomic.dart';
import 'package:ffi/ffi.dart' as ffi;
import 'package:test/test.dart';

const int kIterations = 4000;

// Block layout (byte offsets; each variable on its own cache line).
const int kBarrier = 0;
const int kX = 64;
const int kY = 128;
const int kResults = 192; // 2 bytes per iteration
const int kBlockSize = kResults + 2 * kIterations + 64;

void _barrier(NativeAtomicOps ops, int base, int round) {
  final Pointer<Uint32> b = Pointer<Uint32>.fromAddress(base + kBarrier);
  ops.fetchAdd32(b, 1);
  final int target = 2 * (round + 1);
  while (ops.load32(b) < target) {
    ops.pause();
  }
}

/// Runs participant [who] (0 or 1) of litmus [kind].
void _run(NativeAtomicOps ops, String kind, int base, int who) {
  final Pointer<Uint32> x = Pointer<Uint32>.fromAddress(base + kX);
  final Pointer<Uint32> y = Pointer<Uint32>.fromAddress(base + kY);
  final Pointer<Uint8> results = Pointer<Uint8>.fromAddress(base + kResults);
  for (int i = 0; i < kIterations; i++) {
    if (who == 0) {
      ops.store32(x, 0);
      ops.store32(y, 0);
    }
    _barrier(ops, base, 2 * i);
    if (kind == 'MP') {
      if (who == 0) {
        ops.store32(x, 1); // data
        ops.store32(y, 1); // flag
      } else {
        final int r0 = ops.load32(y);
        final int r1 = ops.load32(x);
        results[2 * i] = r0;
        results[2 * i + 1] = r1;
      }
    } else {
      if (who == 0) {
        ops.store32(x, 1);
        results[2 * i] = ops.load32(y);
      } else {
        ops.store32(y, 1);
        results[2 * i + 1] = ops.load32(x);
      }
    }
    _barrier(ops, base, 2 * i + 1);
  }
}

void _participant(List<Object> args) {
  _run(NativeAtomicOps.forBackend(NativeAtomicBackend.values[args[0] as int]),
      args[1] as String, args[2] as int, 1);
  (args[3] as SendPort).send(0);
}

void _mutexWorker(List<Object> args) {
  final BLMutex mutex = BLMutex.at(args[0] as int);
  final Pointer<Uint64> counter = Pointer<Uint64>.fromAddress(args[1] as int);
  for (int i = 0; i < 5000; i++) {
    mutex.lock();
    counter.value = counter.value + 1;
    mutex.unlock();
  }
  (args[2] as SendPort).send(0);
}

void main() {
  for (final NativeAtomicBackend backend in NativeAtomicOps.supportedBackends) {
    for (final String kind in const <String>['MP', 'SB']) {
      test('$kind litmus ($backend)', () async {
        final NativeAtomicOps ops = NativeAtomicOps.forBackend(backend);
        final Pointer<Uint8> block = ffi.calloc<Uint8>(kBlockSize);
        try {
          final ReceivePort done = ReceivePort();
          await Isolate.spawn(_participant,
              <Object>[backend.index, kind, block.address, done.sendPort]);
          _run(ops, kind, block.address, 0);
          await done.first;
          done.close();

          final Map<String, int> outcomes = <String, int>{};
          for (int i = 0; i < kIterations; i++) {
            final int r0 = block[kResults + 2 * i];
            final int r1 = block[kResults + 2 * i + 1];
            outcomes['$r0$r1'] = (outcomes['$r0$r1'] ?? 0) + 1;
          }
          final String forbidden = kind == 'MP' ? '10' : '00';
          expect(outcomes[forbidden], isNull, reason: '$outcomes');
        } finally {
          ffi.calloc.free(block);
        }
      }, timeout: const Timeout(Duration(minutes: 2)));
    }
  }

  test('BLMutex shared by isolates', () async {
    final Pointer<Uint8> block = ffi.calloc<Uint8>(BLMutex.kNativeSize + 64);
    final BLMutex mutex = BLMutex.initAt(block.address);
    final Pointer<Uint64> counter =
        Pointer<Uint64>.fromAddress(block.address + BLMutex.kNativeSize);
    try {
      final ReceivePort done = ReceivePort();
      for (int i = 0; i < 3; i++) {
        await Isolate.spawn(_mutexWorker,
            <Object>[mutex.address, counter.address, done.sendPort]);
      }
      for (int i = 0; i < 5000; i++) {
        mutex.protect(() => counter.value = counter.value + 1);
      }
      await done.take(3).toList();
      done.close();
      expect(counter.value, 4 * 5000);
      expect(mutex.tryLock(), isTrue);
      mutex.unlock();
    } finally {
      mutex.destroy();
      ffi.calloc.free(block);
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}
