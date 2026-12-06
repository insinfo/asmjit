// Port of blend2d/threading/threadpool_p.h and threadpool.cpp
// (`BLThreadPool`, `BLInternalThreadPool`).
//
// The pool creates its threads with a [BLThreadBackend] (thread.dart):
// isolates now, native threads later. Dart-specific behavior (documented
// deviations):
//
//   - A pool object belongs to the isolate that created it (its counters
//     and thread table are Dart state, so upstream's mutex isn't needed);
//     the threads it hands out can be driven from any isolate through their
//     native thread objects.
//   - Thread exit functions run in the pool's isolate after the worker
//     isolates exited (thread.dart), so `release()` can't wait for the
//     threads as upstream's `perform_exit_cleanup()` does: it asks them to
//     quit, and [BLInternalThreadPool.whenThreadsExited] completes when they
//     are gone.
//   - [BLInternalThreadPool.warmUp] (the port's addition) creates threads
//     ahead of time and waits until they run, so that a synchronous
//     `acquire_threads()` (e.g. from `BLContext.begin()`) gets running
//     workers.
//   - The global pool (`bl_thread_pool_global()`) is created on first use
//     with the isolate backend; its isolates run the worker entry of the
//     asynchronous rendering context (raster/workerproc.dart), native work
//     and the functions registered with [blThreadPoolSetGlobalFunctions]
//     before the pool is created.

import 'dart:async';
import 'dart:isolate';

import '../core/api.dart' show blMakeError;
import '../core/result.dart';
import '../core/runtime.dart';
import '../raster/workerproc.dart'
    show rasterJobWorkerThreadEntry, rasterWorkerThreadEntry;
import 'thread.dart';

/// `BLThreadPoolAcquireFlags`.
abstract final class BLThreadPoolAcquireFlags {
  /// Try to acquire `n` threads, and if it's not possible then don't
  /// acquire any threads and return 0 with
  /// `BL_ERROR_THREAD_POOL_EXHAUSTED` reason.
  static const int kAllOrNothing = 0x00000001;
}

/// The `BLResult* reason` output of `acquire_threads()`.
final class BLThreadPoolReason {
  BLResult value = BLResultCode.kSuccess;
}

/// `BLThreadPool` (upstream's struct with a virtual table).
abstract class BLThreadPool {
  BLThreadPool addRef();
  BLResult release();

  /// Returns the number of threads that are pooled at the moment.
  int pooledThreadCount();

  /// Returns the maximum number of threads that would be allocated by the
  /// thread-pool.
  int maxThreadCount();

  /// Sets attributes that will affect only new threads created by
  /// thread-pool.
  BLResult setThreadAttributes(BLThreadAttributes attributes);

  /// Cleans up all pooled threads at the moment.
  int cleanup([int threadQuitFlags = 0]);

  /// Acquire [n] threads and store them to [threads].
  int acquireThreads(
      List<BLThread?>? threads, int n, int flags, BLThreadPoolReason reason);

  /// Release [n] threads that were previously acquired by
  /// [acquireThreads].
  void releaseThreads(List<BLThread?> threads, int n);
}

/// `BLInternalThreadPool`.
final class BLInternalThreadPool extends BLThreadPool {
  BLInternalThreadPool(this.backend);

  static const int kMaxThreadCount = 64;

  /// Bits per word of `PooledThreadBitArray` (`BLBitWord`; the port uses
  /// 32-bit words on every host - the order in which pooled threads are
  /// handed out doesn't matter).
  static const int _kBitWordSize = 32;
  static const int _kFixedArraySize =
      (kMaxThreadCount + _kBitWordSize - 1) ~/ _kBitWordSize;
  static const int _kAllOnes = 0xFFFFFFFF;

  final BLThreadBackend backend;

  /// Counts the number of references to the thread pool from outside (not
  /// counting threads).
  int refCount = 1;

  /// Counts one reference from outside and each thread the thread pool
  /// manages.
  int internalRefCount = 1;

  int stackSize = 0;
  int _maxThreadCount = kMaxThreadCount;
  int createdThreadCount = 0;
  int _pooledThreadCount = 0;
  int acquiredThreadCount = 0;
  int destroyWaitTimeInMS = 100;
  int waitingOnDestroy = 0;

  BLThreadAttributes threadAttributes = BLThreadAttributes();

  final List<int> pooledThreadBits = List<int>.filled(_kFixedArraySize, 0);
  final List<BLThread?> threads = List<BLThread?>.filled(kMaxThreadCount, null);

  Completer<void>? _allExited;

  /// Completes when no thread created by the pool is alive (the port's
  /// addition, see the file comment).
  Future<void> whenThreadsExited() {
    if (createdThreadCount == 0) return Future<void>.value();
    final Completer<void> c = _allExited ??= Completer<void>();
    // The exit notifications don't keep the isolate alive (idle workers
    // must not prevent the process from exiting); waiting for them does.
    final RawReceivePort keeper = RawReceivePort();
    return c.future.whenComplete(keeper.close);
  }

  /// Creates [n] threads, pools them and waits until they run (the port's
  /// addition). Returns the number of threads that are pooled.
  Future<int> warmUp(int n) async {
    final List<BLThread?> list = List<BLThread?>.filled(n, null);
    final BLThreadPoolReason reason = BLThreadPoolReason();
    final int acquired = acquireThreads(list, n, 0, reason);
    for (int i = 0; i < acquired; i++) {
      final BLThread? t = list[i];
      if (t is BLIsolateThread) await t.ready;
    }
    releaseThreads(list, acquired);
    return _pooledThreadCount;
  }

  // ThreadPool - Exit Cleanup
  // -------------------------

  /// `perform_exit_cleanup()` - asks the threads to quit (they exit
  /// asynchronously, see [whenThreadsExited]).
  void performExitCleanup() {
    cleanup(BLThreadQuitFlags.kOnExit);
    if (createdThreadCount != 0) waitingOnDestroy = 1;
  }

  void _releaseInternal() {
    if (--internalRefCount == 0) {
      // `~BLInternalThreadPool()` - nothing to free in Dart.
    }
  }

  // ThreadPool - AddRef & Release
  // -----------------------------

  @override
  BLThreadPool addRef() {
    refCount++;
    return this;
  }

  @override
  BLResult release() {
    // Dereference the number of outside references. If that hits zero it
    // means to destroy the thread pool. However, we have to first shut down
    // all the threads, and then we can actually destroy the pool itself.
    if (refCount-- == 1) {
      // First try to destroy all threads - this could possibly fail.
      if (createdThreadCount != 0) performExitCleanup();

      _releaseInternal();
    }
    return BLResultCode.kSuccess;
  }

  // ThreadPool - Accessors
  // ----------------------

  @override
  int maxThreadCount() => _maxThreadCount;

  @override
  int pooledThreadCount() => _pooledThreadCount;

  @override
  BLResult setThreadAttributes(BLThreadAttributes attributes) {
    // Verify that the provided `stack_size` is okay.
    //   - POSIX   - Minimum stack size is `PTHREAD_STACK_MIN`, some
    //               implementations enforce alignment to a page-size.
    //   - WINDOWS - Minimum stack size is
    //               `SYSTEM_INFO::dwAllocationGranularity`, alignment should
    //               follow the granularity as well, however, WinAPI would
    //               align stack size if it's not properly aligned.
    final int stackSize = attributes.stackSize;
    if (stackSize != 0) {
      final BLRuntimeSystemInfo si = blRuntimeContext.systemInfo;
      if (stackSize < si.threadStackSize ||
          (si.allocationGranularity != 0 &&
              stackSize % si.allocationGranularity != 0)) {
        return blMakeError(BLResultCode.kErrorInvalidValue);
      }
    }

    threadAttributes = attributes.copy();
    return BLResultCode.kSuccess;
  }

  // ThreadPool - Cleanup
  // --------------------

  /// `bl_thread_pool_thread_exit_func()`.
  static void _threadExitFunc(BLThread thread, Object? data) {
    final BLInternalThreadPool threadPool = data! as BLInternalThreadPool;
    thread.destroy();

    if (threadPool.createdThreadCount-- == 1) {
      if (threadPool.waitingOnDestroy != 0) threadPool.waitingOnDestroy = 0;
      final Completer<void>? c = threadPool._allExited;
      threadPool._allExited = null;
      c?.complete();
    }

    threadPool._releaseInternal();
  }

  @override
  int cleanup([int threadQuitFlags = 0]) {
    int n = 0;
    int bwIndex = 0;
    final int pooledThreadCount = _pooledThreadCount;

    if (pooledThreadCount == 0) return 0;

    do {
      int mask = pooledThreadBits[bwIndex];
      while (mask != 0) {
        final int bit = _ctz(mask);
        mask &= mask - 1;
        final int threadIndex = bwIndex * _kBitWordSize + bit;
        final BLThread thread = threads[threadIndex]!;

        threads[threadIndex] = null;
        thread.quit(threadQuitFlags);

        n++;
      }
      pooledThreadBits[bwIndex] = 0;
    } while (++bwIndex < _kFixedArraySize);

    _pooledThreadCount = pooledThreadCount - n;
    return n;
  }

  // ThreadPool - Acquire & Release
  // ------------------------------

  void _releaseThreadsInternal(List<BLThread?> threads, int n) {
    int i = 0;
    int bwIndex = 0;

    do {
      int mask = pooledThreadBits[bwIndex] ^ _kAllOnes;
      int it = mask;

      while (it != 0) {
        final int bit = _ctz(it);
        it &= it - 1;
        mask ^= 1 << bit;

        final int threadIndex = bwIndex * _kBitWordSize + bit;
        assert(this.threads[threadIndex] == null);

        final BLThread? thread = threads[i];
        this.threads[threadIndex] = thread;

        if (++i >= n) break;
      }

      pooledThreadBits[bwIndex] = mask ^ _kAllOnes;
    } while (i < n && ++bwIndex < _kFixedArraySize);

    // This shouldn't happen. What is acquired must be released. If more
    // threads are released than acquired it means the API was used
    // wrongly. Not sure we want to recover.
    assert(i == n);

    _pooledThreadCount += n;
    acquiredThreadCount -= n;
  }

  int _acquireThreadsInternal(List<BLThread?>? threads, int n, int flags,
      BLThreadPoolReason reasonOut) {
    BLResult reason = BLResultCode.kSuccess;
    int nAcquired = 0;

    final int pooledThreadCount = _pooledThreadCount;
    final int acquiredThreadCount = this.acquiredThreadCount;

    if (n > pooledThreadCount) {
      int createThreadCount = n - pooledThreadCount;
      final int remainingThreadCount =
          _maxThreadCount - (acquiredThreadCount + pooledThreadCount);

      if (createThreadCount > remainingThreadCount) {
        if ((flags & BLThreadPoolAcquireFlags.kAllOrNothing) != 0) {
          reasonOut.value = BLResultCode.kErrorThreadPoolExhausted;
          return 0;
        }
        createThreadCount = remainingThreadCount;
      }

      while (nAcquired < createThreadCount) {
        // We must increase the reference here as it must be accounted if
        // it's going to start.
        internalRefCount++;

        reason = backend.createThread(
            threads!, nAcquired, threadAttributes, _threadExitFunc, this);

        if (reason != BLResultCode.kSuccess) {
          final int prev = internalRefCount--;
          if (prev == 0) {
            throw StateError(
                'The thread pool has been dereferenced during acquiring '
                'threads');
          }

          if ((flags & BLThreadPoolAcquireFlags.kAllOrNothing) != 0) {
            this.acquiredThreadCount += nAcquired;
            createdThreadCount += nAcquired;

            _releaseThreadsInternal(threads, nAcquired);
            reasonOut.value = reason;
            return 0;
          }

          // Don't try again... The `reason` will be propagated to the
          // caller.
          break;
        }

        nAcquired++;
      }

      createdThreadCount += nAcquired;
    }

    int bwIndex = 0;
    final int nAcqPrev = nAcquired;

    while (nAcquired < n) {
      int mask = pooledThreadBits[bwIndex];
      int it = mask;

      while (it != 0) {
        final int bit = _ctz(it);
        it &= it - 1;
        mask ^= 1 << bit;

        final int threadIndex = bwIndex * _kBitWordSize + bit;
        final BLThread? thread = this.threads[threadIndex];

        assert(thread != null);
        this.threads[threadIndex] = null;

        threads![nAcquired] = thread;
        if (++nAcquired == n) break;
      }

      pooledThreadBits[bwIndex] = mask;
      if (++bwIndex >= _kFixedArraySize) break;
    }

    _pooledThreadCount -= nAcquired - nAcqPrev;
    this.acquiredThreadCount += nAcquired;

    reasonOut.value = reason;
    return nAcquired;
  }

  @override
  int acquireThreads(List<BLThread?>? threads, int n, int flags,
          BLThreadPoolReason reason) =>
      _acquireThreadsInternal(threads, n, flags, reason);

  @override
  void releaseThreads(List<BLThread?> threads, int n) =>
      _releaseThreadsInternal(threads, n);

  static int _ctz(int x) {
    int n = 0;
    while ((x & 1) == 0) {
      x >>>= 1;
      n++;
    }
    return n;
  }
}

// ThreadPool - Global
// ===================

BLInternalThreadPool? _globalThreadPool;
List<BLThreadFunc> _globalFunctions = const <BLThreadFunc>[];

/// Sets the Dart work functions of the global pool (before its first use).
void blThreadPoolSetGlobalFunctions(List<BLThreadFunc> functions) {
  if (_globalThreadPool != null) {
    throw StateError('the global thread pool was already created');
  }
  _globalFunctions = functions;
}

/// `bl_thread_pool_global()`.
BLInternalThreadPool blThreadPoolGlobal() =>
    _globalThreadPool ??= _createGlobal();

/// Work functions every isolate of the global pool can run (the port's
/// addition): the worker entry of the asynchronous rendering context.
const List<BLThreadFunc> _builtinGlobalFunctions = <BLThreadFunc>[
  rasterWorkerThreadEntry,
  rasterJobWorkerThreadEntry,
];

BLInternalThreadPool _createGlobal() {
  final BLInternalThreadPool pool = BLInternalThreadPool(BLIsolateThreadBackend(
      <BLThreadFunc>[..._builtinGlobalFunctions, ..._globalFunctions]));
  // ThreadPool built-in global instance.
  pool.setThreadAttributes(
      BLThreadAttributes(blRuntimeContext.systemInfo.threadStackSize));
  blRuntimeContext.cleanupHandlers.add(_blThreadPoolRtCleanup);
  return pool;
}

/// `bl_thread_pool_create()`.
BLInternalThreadPool blThreadPoolCreate(BLThreadBackend backend) =>
    BLInternalThreadPool(backend);

/// `bl_thread_pool_rt_cleanup()`.
void _blThreadPoolRtCleanup(BLRuntimeContext rt, int cleanupFlags) {
  if ((cleanupFlags & BLRuntimeCleanupFlags.kThreadPool) != 0) {
    _globalThreadPool?.cleanup();
  }
}
