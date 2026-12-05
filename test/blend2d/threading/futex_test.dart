// Futex wait/wake (threading/futex.dart) on every backend of the host:
// timeouts, value mismatch, ping-pong between isolates and wake-all.

import 'dart:ffi';
import 'dart:isolate';

import 'package:asmjit/src/blend2d/threading/futex.dart';
import 'package:asmjit/src/blend2d/threading/nativeatomic.dart';
import 'package:ffi/ffi.dart' as ffi;
import 'package:test/test.dart';

const int kRounds = 300;

/// Waits (with a timeout, so a lost wake-up fails the test instead of
/// hanging it) until the word at [addr] differs from [value].
bool _waitWhileEquals(
    FutexOps futex, NativeAtomicOps ops, Pointer<Uint32> addr, int value) {
  final Stopwatch sw = Stopwatch()..start();
  while (ops.load32(addr) == value) {
    if (sw.elapsedMilliseconds > 20000) return false;
    futex.wait(addr, value, 100000);
  }
  return true;
}

/// Ping-pong partner: waits for odd values, answers with the next even one.
void _pong(List<Object> args) {
  final FutexOps futex =
      FutexOps.forBackend(FutexBackend.values[args[0] as int]);
  final NativeAtomicOps ops = NativeAtomicOps.instance;
  final Pointer<Uint32> word = Pointer<Uint32>.fromAddress(args[1] as int);
  final SendPort done = args[2] as SendPort;
  int ok = 1;
  for (int i = 0; i < kRounds; i++) {
    final int expect = 2 * i + 1;
    if (!_waitWhileEquals(futex, ops, word, 2 * i) ||
        ops.load32(word) != expect) {
      ok = 0;
      break;
    }
    ops.store32(word, expect + 1);
    futex.wakeOne(word);
  }
  done.send(ok);
}

/// Waits until the word becomes non-zero (woken by wake_all).
void _waiter(List<Object> args) {
  final FutexOps futex =
      FutexOps.forBackend(FutexBackend.values[args[0] as int]);
  final Pointer<Uint32> word = Pointer<Uint32>.fromAddress(args[1] as int);
  final Pointer<Uint32> ready = Pointer<Uint32>.fromAddress(args[2] as int);
  final SendPort done = args[3] as SendPort;
  final NativeAtomicOps ops = NativeAtomicOps.instance;
  ops.fetchAdd32(ready, 1);
  done.send(_waitWhileEquals(futex, ops, word, 0) ? 1 : 0);
}

void main() {
  test('runtime and default backend', () {
    expect(FutexOps.instance.backend, FutexOps.defaultBackend);
    expect(BLFutex.isNative, FutexOps.defaultBackend != FutexBackend.none);
    if (BLFutex.isNative) {
      expect(FutexOps.instance.functionAddresses, isNotEmpty);
    }
  });

  final List<FutexBackend> backends = FutexOps.supportedBackends;
  if (backends.isEmpty) {
    test('no futex on this host', () {
      final Pointer<Uint32> w = ffi.calloc<Uint32>(1);
      expect(Futex.wait(w, 0, 1000), -1);
      ffi.calloc.free(w);
    });
  }

  for (final FutexBackend backend in backends) {
    group('$backend', () {
      late FutexOps futex;
      late Pointer<Uint32> block;
      final NativeAtomicOps ops = NativeAtomicOps.instance;

      setUpAll(() => futex = FutexOps.forBackend(backend));
      setUp(() => block = ffi.calloc<Uint32>(32));
      tearDown(() => ffi.calloc.free(block));

      test('wait returns at once when the value differs', () {
        block.value = 5;
        final Stopwatch sw = Stopwatch()..start();
        expect(futex.wait(block, 4, 5000000), 0);
        expect(sw.elapsedMilliseconds, lessThan(2000));
      });

      test('wait times out', () {
        final Stopwatch sw = Stopwatch()..start();
        expect(futex.wait(block, 0, 30000), FutexOps.kTimedOut);
        expect(sw.elapsedMicroseconds, greaterThanOrEqualTo(20000));
        expect(BLFutex.wait(block.address, 0, 10), FutexOps.kTimedOut);
      });

      test('wake without waiters', () {
        futex.wakeOne(block);
        futex.wakeAll(block);
      });

      test('ping-pong between two isolates', () async {
        final ReceivePort done = ReceivePort();
        await Isolate.spawn(
            _pong, <Object>[backend.index, block.address, done.sendPort]);
        bool ok = true;
        for (int i = 0; i < kRounds && ok; i++) {
          ops.store32(block, 2 * i + 1);
          futex.wakeOne(block);
          ok = _waitWhileEquals(futex, ops, block, 2 * i + 1) &&
              ops.load32(block) == 2 * i + 2;
        }
        expect(ok, isTrue);
        expect(await done.first, 1);
        done.close();
      }, timeout: const Timeout(Duration(minutes: 1)));

      test('wake_all wakes every waiter', () async {
        const int n = 3;
        final Pointer<Uint32> word = block;
        final Pointer<Uint32> ready = block + 16;
        final ReceivePort done = ReceivePort();
        for (int i = 0; i < n; i++) {
          await Isolate.spawn(_waiter, <Object>[
            backend.index,
            word.address,
            ready.address,
            done.sendPort
          ]);
        }
        while (ops.load32(ready) != n) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        // Let them block (a waiter that hasn't blocked yet sees the new
        // value anyway).
        await Future<void>.delayed(const Duration(milliseconds: 20));
        ops.store32(word, 1);
        futex.wakeAll(word);
        expect(await done.take(n).toList(), List<int>.filled(n, 1));
        done.close();
      }, timeout: const Timeout(Duration(minutes: 1)));
    });
  }
}
