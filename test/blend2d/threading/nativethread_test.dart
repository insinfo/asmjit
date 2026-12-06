// Native OS threads running generated code (BLNativeThreadBackend,
// lib/src/blend2d/threading/nativethread.dart): work pickup, many rounds of
// enqueue/complete, quit + exit function, idle timeout, the global native
// pool and process exit with idle native threads. Runs on hosts with
// native band support and a futex (64-bit x86/AArch64).
import 'dart:ffi';
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/raster/native/nativecodegen.dart';
import 'package:asmjit/src/blend2d/raster/native/rasteremitter.dart';
import 'package:asmjit/src/blend2d/threading/atomic.dart';
import 'package:asmjit/src/blend2d/threading/futex.dart';
import 'package:asmjit/src/blend2d/threading/nativethread.dart';
import 'package:asmjit/src/blend2d/threading/thread.dart';
import 'package:asmjit/src/blend2d/threading/threadpool.dart';
import 'package:ffi/ffi.dart' as ffi;
import 'package:test/test.dart';

/// `void work(BLThread* thread, uint32_t* counter)`: `counter[0] += 1`
/// (atomic), `counter[1] |= thread != 0`, wakes waiters of `counter[0]`.
int _workFunction() {
  final NativeThreadCode code = NativeThreadCode.instance!;
  return NativeCodeGen(JitRuntime())
      .compile(NativeCodeGen.sig(<TypeId>[TypeId.uintPtr, TypeId.uintPtr]),
          (UniCompiler uc, FuncNode f) {
    final NativeGpGen g = NativeGpGen(uc);
    final BaseReg thread = g.g64('thread');
    final BaseReg data = g.g64('data');
    uc.setArg(0, thread);
    uc.setArg(1, data);
    final BaseReg fn = g.g64('fn');
    final BaseReg one = g.g64('one');
    final BaseReg ret = g.g32('ret');
    final BaseReg p = g.g64('p');
    g.mov(one, const Imm(1));
    g.add(p, data, const Imm(4));
    final Label l = g.newLabel();
    g.jIf(l, UniCondition.cmp_eq(thread, const Imm(0)));
    g.mov(fn, Imm(code.atomicOr32));
    g.callPtrArgs(fn, <BaseReg>[p, one], ret32: ret);
    g.bind(l);
    g.mov(fn, Imm(code.atomicAdd32));
    g.callPtrArgs(fn, <BaseReg>[data, one], ret32: ret);
    g.mov(fn, Imm(code.futexWakeAll));
    g.callPtrArgs(fn, <BaseReg>[data]);
    uc.ret();
  }).address;
}

void main() {
  final String? skip = const BLNativeThreadBackend().isAvailable
      ? null
      : 'native threads need a 64-bit x86/AArch64 JIT and a futex';

  late final int work = _workFunction();

  /// Waits until `counter[0] >= value` (with a watchdog).
  void waitCounter(Pointer<Uint32> counter, int value) {
    final Stopwatch sw = Stopwatch()..start();
    for (;;) {
      final int v = blAtomicFetchStrong32(counter);
      if (v >= value) return;
      if (sw.elapsed > const Duration(seconds: 20)) {
        fail('timeout: counter is $v, expected $value');
      }
      Futex.wait(counter, v, 10000);
    }
  }

  /// Runs [work] on [thread], retrying while it is busy.
  void run(BLThread thread, Pointer<Uint32> counter) {
    while (thread.runNative(work, counter.address) == BLResultCode.kErrorBusy) {
      blThreadPause();
    }
  }

  test('a native thread runs native work and quits', () async {
    final Pointer<Uint32> counter = ffi.calloc<Uint32>(2);
    final List<BLThread?> out = List<BLThread?>.filled(1, null);
    bool exitCalled = false;
    final BLResult r = const BLNativeThreadBackend()
        .createThread(out, 0, BLThreadAttributes(), (BLThread t, Object? data) {
      expect(data, 'exit data');
      exitCalled = true;
    }, 'exit data');
    expect(r, BLResultCode.kSuccess);
    final BLNativeThread thread = out[0]! as BLNativeThread;

    // Dart work can't run on a native thread.
    expect(thread.run((BLThread t, int d) {}, 0), isNot(BLResultCode.kSuccess));

    for (int i = 1; i <= 200; i++) {
      run(thread, counter);
      waitCounter(counter, i);
    }
    expect(counter[0], 200);
    expect(counter[1], 1, reason: 'the work gets the thread object');

    expect(thread.quit(), BLResultCode.kSuccess);
    expect(thread.join(10000), isTrue);
    await thread.exited;
    expect(exitCalled, isTrue);
    expect(thread.status(), BLThreadStatus.kQuitting);
    // Work isn't accepted after quit().
    expect(thread.runNative(work, counter.address), BLResultCode.kErrorBusy);
    expect(thread.destroy(), BLResultCode.kSuccess);
    ffi.calloc.free(counter);
  }, skip: skip);

  test('a pool of native threads: 4 threads x 500 rounds', () async {
    final BLInternalThreadPool pool =
        blThreadPoolCreate(const BLNativeThreadBackend());
    final List<BLThread?> threads = List<BLThread?>.filled(4, null);
    final BLThreadPoolReason reason = BLThreadPoolReason();
    expect(pool.acquireThreads(threads, 4, 0, reason), 4);
    final Pointer<Uint32> counter = ffi.calloc<Uint32>(2);
    int expected = 0;
    for (int round = 0; round < 500; round++) {
      for (final BLThread? t in threads) {
        run(t!, counter);
      }
      expected += 4;
      waitCounter(counter, expected);
    }
    expect(counter[0], 2000);
    pool.releaseThreads(threads, 4);
    expect(pool.pooledThreadCount(), 4);
    pool.release();
    await pool.whenThreadsExited().timeout(const Duration(seconds: 20));
    expect(pool.createdThreadCount, 0);
    ffi.calloc.free(counter);
  }, skip: skip);

  test('idle native threads with a timeout keep working', () async {
    final List<BLThread?> out = List<BLThread?>.filled(1, null);
    const BLNativeThreadBackend backend =
        BLNativeThreadBackend(idleTimeoutMs: 2);
    expect(
        backend.createThread(
            out, 0, BLThreadAttributes(), (BLThread t, Object? d) {}, null),
        BLResultCode.kSuccess);
    final BLNativeThread thread = out[0]! as BLNativeThread;
    final Pointer<Uint32> counter = ffi.calloc<Uint32>(2);
    for (int i = 1; i <= 5; i++) {
      // Let the thread time out a few times while idle.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(thread.status(), BLThreadStatus.kIdle);
      run(thread, counter);
      waitCounter(counter, i);
    }
    thread.quit();
    expect(thread.join(10000), isTrue);
    await thread.exited;
    thread.destroy();
    ffi.calloc.free(counter);
  }, skip: skip);

  test('the global native pool hands out running threads', () {
    final BLInternalThreadPool pool = blNativeThreadPoolGlobal();
    final List<BLThread?> threads = List<BLThread?>.filled(2, null);
    final int n = pool.acquireThreads(threads, 2, 0, BLThreadPoolReason());
    expect(n, 2);
    final Pointer<Uint32> counter = ffi.calloc<Uint32>(2);
    run(threads[0]!, counter);
    run(threads[1]!, counter);
    waitCounter(counter, 2);
    pool.releaseThreads(threads, n);
    ffi.calloc.free(counter);
  }, skip: skip);

  test('the process exits with idle native threads', () async {
    final ProcessResult r =
        await Process.run(Platform.resolvedExecutable, <String>[
      '--packages=${Platform.packageConfig ?? '.dart_tool/package_config.json'}',
      'test/blend2d/threading/nativethread_exit_main.dart'
    ]).timeout(const Duration(seconds: 60));
    expect(r.stdout.toString().trim(), 'native threads ready',
        reason: '${r.stderr}');
    expect(r.exitCode, 0);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
}
