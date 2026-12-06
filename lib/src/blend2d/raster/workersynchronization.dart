// Port of blend2d/raster/workersynchronization_p.h and
// workersynchronization.cpp (`WorkerSynchronization`).
//
// The object lives in native memory ([WorkerSynchronizationLayout]) so that
// the user thread and the workers (isolates of mode A, native threads of
// mode B) share it; [WorkerSynchronization] is a view that any isolate can
// create from the address. The futex and the portable (mutex + condition
// variables) implementations are upstream's. Dart-specific additions
// (doc/design_multithread.md, "Erros"):
//
//   - Waits return to Dart every [kWaitSliceMs] milliseconds and re-check
//     the condition (a lost wake-up costs a slice, not a dead lock), and an
//     optional watchdog ([watchdogMs]) throws [WorkerWatchdogError] when a
//     wait takes longer (tests use it so that a bug fails the test instead
//     of hanging the CI).
//   - The TSAN barrier of the header is not needed (no TSAN for Dart).

import 'dart:ffi';

import '../core/runtime.dart';
import '../threading/atomic.dart';
import '../threading/conditionvariable.dart';
import '../threading/futex.dart';
import '../threading/mutex.dart';
import 'mtlayout.dart';

/// Thrown when a wait of [WorkerSynchronization] exceeds
/// [WorkerSynchronization.watchdogMs].
final class WorkerWatchdogError extends Error {
  WorkerWatchdogError(this.message);

  final String message;

  @override
  String toString() => 'WorkerWatchdogError: $message';
}

/// `bl::RasterEngine::WorkerSynchronization` (a view of the native object).
final class WorkerSynchronization {
  /// A view of the object at [address] (initialized by [initAt]).
  WorkerSynchronization.at(this.address)
      : _useFutex =
            NativeMem.u8(address + WorkerSynchronizationLayout.kUseFutex) != 0,
        _jobsRunningCount = Pointer<Uint32>.fromAddress(
            address + WorkerSynchronizationLayout.kJobsRunningCount),
        _threadsRunningCount = Pointer<Uint32>.fromAddress(
            address + WorkerSynchronizationLayout.kThreadsRunningCount),
        _waitingForCompletion = Pointer<Uint32>.fromAddress(
            address + WorkerSynchronizationLayout.kWaitingForCompletion),
        _futexJobsFinished = Pointer<Uint32>.fromAddress(
            address + WorkerSynchronizationLayout.kFutexJobsFinished),
        _futexBandsFinished = Pointer<Uint32>.fromAddress(
            address + WorkerSynchronizationLayout.kFutexBandsFinished),
        _mutex = BLMutex.at(address + WorkerSynchronizationLayout.kMutex),
        _jobsCondition = BLConditionVariable.at(
            address + WorkerSynchronizationLayout.kJobsCondition),
        _doneCondition = BLConditionVariable.at(
            address + WorkerSynchronizationLayout.kDoneCondition);

  /// `WorkerSynchronization()` - initializes the object at [address]
  /// ([WorkerSynchronizationLayout.kSizeOf] zeroed bytes, 64-byte aligned).
  /// [useFutex] defaults to the runtime's `futex_enabled` (upstream's
  /// `BL_FUTEX_ENABLED`).
  factory WorkerSynchronization.initAt(int address, {bool? useFutex}) {
    final bool futex =
        (useFutex ?? blRuntimeContext.featuresInfo.futexEnabled != 0) &&
            BLFutex.isNative;
    NativeMem.setU8(
        address + WorkerSynchronizationLayout.kUseFutex, futex ? 1 : 0);
    if (!futex) {
      BLMutex.initAt(address + WorkerSynchronizationLayout.kMutex);
      BLConditionVariable.initAt(
          address + WorkerSynchronizationLayout.kJobsCondition);
      BLConditionVariable.initAt(
          address + WorkerSynchronizationLayout.kDoneCondition);
    }
    return WorkerSynchronization.at(address);
  }

  /// Slice of a wait (see the file comment).
  static const int kWaitSliceMs = 1000;

  /// Watchdog of waits in milliseconds (0 = disabled), see the file
  /// comment.
  static int watchdogMs = 0;

  final int address;
  final bool _useFutex;
  final Pointer<Uint32> _jobsRunningCount;
  final Pointer<Uint32> _threadsRunningCount;
  final Pointer<Uint32> _waitingForCompletion;
  final Pointer<Uint32> _futexJobsFinished;
  final Pointer<Uint32> _futexBandsFinished;
  final BLMutex _mutex;
  final BLConditionVariable _jobsCondition;
  final BLConditionVariable _doneCondition;

  /// `~WorkerSynchronization()`.
  void destroy() {
    if (!_useFutex) {
      _mutex.destroy();
      _jobsCondition.destroy();
      _doneCondition.destroy();
    }
  }

  /// `use_futex()`.
  bool get useFutex => _useFutex;

  /// `before_start(thread_count, has_jobs)`.
  void beforeStart(int threadCount, bool hasJobs) {
    blAtomicStoreRelaxed32(_jobsRunningCount, hasJobs ? threadCount + 1 : 0);
    blAtomicStoreRelaxed32(_threadsRunningCount, threadCount);
    blAtomicStoreStrong32(_futexJobsFinished, 0);
  }

  /// `thread_started()` (the TSAN barrier, nothing to do).
  void threadStarted() {}

  /// `no_jobs_to_wait_for()` - called when there are no jobs at all to
  /// acknowledge that [waitForJobsToFinish] would never be called.
  void noJobsToWaitFor() {
    blAtomicFetchStrong32(_futexJobsFinished);
  }

  void _checkWatchdog(Stopwatch? sw, String what) {
    if (sw != null && sw.elapsedMilliseconds > watchdogMs) {
      throw WorkerWatchdogError('$what: jobs_running_count='
          '${blAtomicFetchRelaxed32(_jobsRunningCount)} '
          'threads_running_count=${blAtomicFetchRelaxed32(_threadsRunningCount)} '
          'futex_jobs_finished=${blAtomicFetchRelaxed32(_futexJobsFinished)} '
          'futex_bands_finished=${blAtomicFetchRelaxed32(_futexBandsFinished)}');
    }
  }

  /// `wait_for_jobs_to_finish()`.
  void waitForJobsToFinish() {
    final Stopwatch? sw = watchdogMs > 0 ? (Stopwatch()..start()) : null;
    if (_useFutex) {
      if (blAtomicFetchSubStrong32(_jobsRunningCount) == 1) {
        blAtomicFetchAddStrong32(_futexJobsFinished);
        Futex.wakeAll(_futexJobsFinished);
      } else {
        do {
          Futex.wait(_futexJobsFinished, 0, kWaitSliceMs * 1000);
          _checkWatchdog(sw, 'wait_for_jobs_to_finish');
        } while (blAtomicFetchStrong32(_futexJobsFinished) != 1);
      }
    } else {
      _mutex.lock();
      final int n = _jobsRunningCount.value - 1;
      _jobsRunningCount.value = n;
      if (n == 0) {
        _mutex.unlock();
        _jobsCondition.broadcast();
        return;
      }
      try {
        while (_jobsRunningCount.value != 0) {
          _jobsCondition.waitFor(_mutex, kWaitSliceMs * 1000);
          _checkWatchdog(sw, 'wait_for_jobs_to_finish');
        }
      } finally {
        _mutex.unlock();
      }
    }
  }

  /// `thread_done()`.
  void threadDone() {
    final int remainingPlusOne = blAtomicFetchSubStrong32(_threadsRunningCount);
    if (remainingPlusOne != 1) return;

    if (_useFutex) {
      blAtomicFetchAddStrong32(_futexBandsFinished);
      Futex.wakeOne(_futexBandsFinished);
    } else {
      _mutex.lock();
      try {
        if (_waitingForCompletion.value != 0) _doneCondition.signal();
      } finally {
        _mutex.unlock();
      }
    }
  }

  /// `wait_for_threads_to_finish()`.
  void waitForThreadsToFinish() {
    final Stopwatch? sw = watchdogMs > 0 ? (Stopwatch()..start()) : null;
    if (_useFutex) {
      for (;;) {
        final int finished = blAtomicFetchStrong32(_futexBandsFinished);
        if (finished != 0) break;
        Futex.wait(_futexBandsFinished, 0, kWaitSliceMs * 1000);
        _checkWatchdog(sw, 'wait_for_threads_to_finish');
      }
      blAtomicStoreRelaxed32(_futexBandsFinished, 0);
    } else {
      _mutex.lock();
      try {
        if (blAtomicFetchStrong32(_threadsRunningCount) > 0) {
          _waitingForCompletion.value = 1;
          while (blAtomicFetchStrong32(_threadsRunningCount) > 0) {
            _doneCondition.waitFor(_mutex, kWaitSliceMs * 1000);
            _checkWatchdog(sw, 'wait_for_threads_to_finish');
          }
          _waitingForCompletion.value = 0;
        }
      } finally {
        _mutex.unlock();
      }
    }
  }
}
