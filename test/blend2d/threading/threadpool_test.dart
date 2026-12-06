// Port of blend2d/threading/threadpool_test.cpp (UNIT thread_pool) on the
// isolate backend (futex and portable worker loops), plus checks of the
// Dart-specific parts: native work functions, warm-up, exit of the worker
// isolates and of the process with idle workers.

import 'dart:ffi';
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/threading/atomic.dart';
import 'package:asmjit/src/blend2d/threading/conditionvariable.dart';
import 'package:asmjit/src/blend2d/threading/futex.dart';
import 'package:asmjit/src/blend2d/threading/mutex.dart';
import 'package:asmjit/src/blend2d/threading/thread.dart';
import 'package:asmjit/src/blend2d/threading/threadpool.dart';
import 'package:ffi/ffi.dart' as ffi;
import 'package:test/test.dart';

/// `ThreadTestData` in native memory (shared with the worker isolates).
abstract final class _Data {
  static const int kIter = 0;
  static const int kCounter = 4;
  static const int kWaiting = 8;
  static const int kSum = 16;
  static const int kMutex = 64;
  static const int kCondition = kMutex + BLMutex.kNativeSize;
  static const int kSize = kCondition + BLConditionVariable.kNativeSize;
}

Pointer<Uint32> _u32(int base, int offset) =>
    Pointer<Uint32>.fromAddress(base + offset);

/// `test_thread_entry()` (runs in a worker isolate).
void _testThreadEntry(BLThread thread, int data) {
  blAtomicFetchStrong32(_u32(data, _Data.kIter));
  blAtomicFetchAddStrong32(_u32(data, _Data.kSum), 1);

  if (blAtomicFetchSubStrong32(_u32(data, _Data.kCounter)) == 1) {
    final BLMutex mutex = BLMutex.at(data + _Data.kMutex);
    mutex.lock();
    if (_u32(data, _Data.kWaiting).value != 0) {
      BLConditionVariable.at(data + _Data.kCondition).signal();
    }
    mutex.unlock();
  }
}

/// `UNIT(thread_pool)`.
Future<void> _threadPoolUnit(BLInternalThreadPool tp) async {
  final Pointer<Uint8> mem = ffi.calloc<Uint8>(_Data.kSize + 64);
  final int data = (mem.address + 63) & ~63;
  final BLMutex mutex = BLMutex.initAt(data + _Data.kMutex);
  final BLConditionVariable condition =
      BLConditionVariable.initAt(data + _Data.kCondition);

  const int kThreadCount = 4;
  final List<BLThread?> threads = List<BLThread?>.filled(kThreadCount, null);

  // Allocating more threads than an internal limit for must always fail.
  {
    final BLThreadPoolReason reason = BLThreadPoolReason();
    final int n = tp.acquireThreads(
        null, 1000000, BLThreadPoolAcquireFlags.kAllOrNothing, reason);

    expect(n, 0);
    expect(reason.value, BLResultCode.kErrorThreadPoolExhausted);
  }

  // Repeatedly acquiring / releasing threads with a simple task.
  for (int i = 0; i < 10; i++) {
    blAtomicFetchAddStrong32(_u32(data, _Data.kIter));

    final BLThreadPoolReason reason = BLThreadPoolReason();
    final int n = tp.acquireThreads(threads, kThreadCount, 0, reason);

    expect(reason.value, BLResultCode.kSuccess);
    expect(n, kThreadCount);

    blAtomicStoreRelaxed32(_u32(data, _Data.kCounter), n);
    for (final BLThread? thread in threads) {
      expect(thread!.run(_testThreadEntry, data), BLResultCode.kSuccess);
    }

    // Waiting and releasing (with a timeout per wait, so a lost signal
    // fails instead of hanging).
    mutex.lock();
    _u32(data, _Data.kWaiting).value = 1;
    final Stopwatch sw = Stopwatch()..start();
    while (blAtomicFetchStrong32(_u32(data, _Data.kCounter)) != 0 &&
        sw.elapsedMilliseconds < 30000) {
      condition.waitFor(mutex, 100000);
    }
    mutex.unlock();
    expect(blAtomicFetchStrong32(_u32(data, _Data.kCounter)), 0);

    tp.releaseThreads(threads, n);
  }
  expect(_u32(data, _Data.kSum).value, 10 * kThreadCount);
  expect(tp.pooledThreadCount(), kThreadCount);

  // Cleaning up.
  expect(tp.cleanup(), kThreadCount);
  expect(tp.pooledThreadCount(), 0);
  await tp.whenThreadsExited().timeout(const Duration(seconds: 30));
  expect(tp.createdThreadCount, 0);

  mutex.destroy();
  condition.destroy();
  ffi.calloc.free(mem);
}

/// Assembles `void f(BLThread* thread, void* data) { *(uint32_t*)data = 1; }`
/// for the host (x86-64 or AArch64).
JitFunction _nativeWork(JitRuntime rt) {
  final Environment env = rt.environment;
  final CodeHolder code = CodeHolder(env: env);
  if (env.arch == Arch.x64) {
    final X86Assembler a = X86Assembler(code);
    a.mov(dwordPtr(env.isPlatformWindows ? rdx : rsi), 1);
    a.ret();
  } else {
    final A64Assembler a = A64Assembler(code);
    a.mov(w2, 1);
    a.str(w2, A64Mem.base(x1));
    a.ret(x30);
  }
  return rt.add(code);
}

void main() {
  final List<bool> loops = <bool>[if (BLFutex.isNative) true, false];
  for (final bool futex in loops) {
    final String name = futex ? 'futex' : 'portable';

    test('thread_pool ($name worker loop)', () async {
      final BLInternalThreadPool tp = BLInternalThreadPool(
          BLIsolateThreadBackend(<BLThreadFunc>[_testThreadEntry],
              useFutex: futex));
      await _threadPoolUnit(tp);
      tp.release();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('warm-up, status, native work and quit ($name)', () async {
      final JitRuntime? rt = Environment.host().arch == Arch.x64 ||
              Environment.host().arch == Arch.aarch64
          ? JitRuntime()
          : null;
      final BLInternalThreadPool tp = BLInternalThreadPool(
          BLIsolateThreadBackend(<BLThreadFunc>[_testThreadEntry],
              useFutex: futex, idleTimeoutMs: 50));
      expect(await tp.warmUp(2), 2);

      final List<BLThread?> threads = List<BLThread?>.filled(2, null);
      final BLThreadPoolReason reason = BLThreadPoolReason();
      expect(tp.acquireThreads(threads, 2, 0, reason), 2);

      // Idle workers report it (they sleep after the warm-up).
      final Stopwatch sw = Stopwatch()..start();
      while (threads[0]!.status() != BLThreadStatus.kIdle &&
          sw.elapsedMilliseconds < 10000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(threads[0]!.status(), BLThreadStatus.kIdle);

      // Unknown Dart functions are rejected.
      expect(threads[0]!.run((BLThread t, int d) {}, 0),
          BLResultCode.kErrorInvalidValue);

      if (rt != null) {
        final JitFunction fn = _nativeWork(rt);
        final Pointer<Uint32> flag = ffi.calloc<Uint32>(1);
        expect(threads[1]!.runNative(fn.address, flag.address),
            BLResultCode.kSuccess);
        sw.reset();
        while (blAtomicFetchStrong32(flag) == 0 &&
            sw.elapsedMilliseconds < 10000) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        expect(flag.value, 1);
        ffi.calloc.free(flag);
      }

      tp.releaseThreads(threads, 2);
      tp.release();
      expect(threads[0]!.status(), BLThreadStatus.kQuitting);
      expect(threads[0]!.run(_testThreadEntry, 0), BLResultCode.kErrorBusy);
      await tp.whenThreadsExited().timeout(const Duration(seconds: 30));
      rt?.dispose();
    }, timeout: const Timeout(Duration(minutes: 1)));
  }

  test('the process exits with idle worker isolates', () async {
    final ProcessResult r =
        await Process.run(Platform.resolvedExecutable, <String>[
      '--packages=${Platform.packageConfig ?? '.dart_tool/package_config.json'}',
      'test/blend2d/threading/threadpool_exit_main.dart'
    ]).timeout(const Duration(minutes: 8));
    expect(r.stdout.toString().trim(), 'workers ready', reason: '${r.stderr}');
    expect(r.exitCode, 0);
    // A new Dart process (compiling the entry point) takes minutes under QEMU.
  }, timeout: const Timeout(Duration(minutes: 10)));
}
