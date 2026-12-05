// Port of blend2d/threading/thread_p.h and thread.cpp (`BLThread`), with
// the threads as an abstraction over two backends (the port's addition,
// see doc/design_multithread.md):
//
//   - isolates (mode A, implemented here): each `BLThread` is a Dart
//     isolate of the same isolate group running upstream's worker loop
//     (`bl_futex_worker_thread_entry_point()` or, without futex,
//     `bl_portable_worker_thread_entry_point()`) on a thread object in
//     native memory, so any isolate - and native code - can enqueue work;
//   - native OS threads running native (JIT) code (mode B): only the
//     interface ([BLNativeThreadBackend]), to be implemented.
//
// The thread object keeps upstream's fields in native memory
// (`BLInternalWorkerThread`, [BLThreadLayout]): the status flags (the futex
// word), the work item (`func` + `data`) and, for the portable loop, a
// mutex and a condition variable. Work functions are either Dart functions
// ([BLThread.run]: `void f(BLThread thread, int data)`, `data` being an
// address - upstream's `void*`), resolved in the worker isolate through
// the function table the backend was created with (closures can't be
// stored in native memory), or native functions ([BLThread.runNative]:
// `void f(BLThread* thread, void* data)` with the C ABI, called through a
// non-leaf FFI call, which is how a worker isolate runs JIT code).
//
// Dart-specific behavior (documented deviations):
//
//   - `bl_thread_create()` returns at once, but the isolate starts
//     asynchronously; work enqueued before it runs is picked up when it
//     does. `BLIsolateThread.ready` completes when the worker runs its loop.
//   - The exit function is called in the isolate that created the thread,
//     after the worker isolate exited (upstream calls it at the end of the
//     worker thread); it is delivered by the event loop of that isolate.
//   - Idle workers wait with a timeout ([BLIsolateThreadBackend.
//     idleTimeoutMs]) and go back to Dart when it expires, so that
//     `Isolate.kill()` and the shutdown of the VM can stop them (an isolate
//     blocked in a native call can't be interrupted).
//   - `was_thread_terminated()` is always false; stack sizes are ignored
//     (isolates run on the VM's thread pool).

import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart' as ffi;

import '../core/api.dart' show blMakeError;
import '../core/result.dart';
import '../core/runtime.dart';
import 'atomic.dart';
import 'conditionvariable.dart';
import 'futex.dart';
import 'mutex.dart';

/// `BLThreadFunc` for Dart work: [data] is an address (upstream's `void*`)
/// or any integer the caller agrees on.
typedef BLThreadFunc = void Function(BLThread thread, int data);

/// The exit function of `bl_thread_create()` (called in the creator's
/// isolate, see the file comment).
typedef BLThreadExitFunc = void Function(BLThread thread, Object? data);

/// `BLThreadStatus`.
abstract final class BLThreadStatus {
  static const int kIdle = 0;
  static const int kRunning = 1;
  static const int kQuitting = 2;
}

/// `BLThreadQuitFlags`.
abstract final class BLThreadQuitFlags {
  static const int kOnExit = 0x00000001;
}

/// `BLThreadAttributes`.
final class BLThreadAttributes {
  BLThreadAttributes([this.stackSize = 0]);

  int stackSize;

  BLThreadAttributes copy() => BLThreadAttributes(stackSize);
}

/// `BLWorkerThreadFlags` - worker thread status flags.
///
/// By default the thread is running, if it's not running then it's either
/// idling or quitting.
abstract final class BLWorkerThreadFlags {
  /// Thread has no work and is sleeping.
  static const int kSleeping = 0x00000001;

  /// Thread is quitting (may still have work, but won't accept more work).
  static const int kQuitting = 0x00000002;

  /// A work item is currently being enqueued.
  static const int kEnqueuingWork = 0x00000004;

  /// A work item has been enqueued.
  static const int kEnqueuedWork = 0x00000008;
}

/// `bl_thread_pause()`.
void blThreadPause() => BLAtomic.spinPause();

/// `BLThread` (upstream's struct with a virtual table).
abstract class BLThread {
  /// The native address of the thread object (`BLThread*`), passed to
  /// native work functions.
  int get address;

  /// `destroy()` - releases the thread object (the thread must have
  /// exited).
  BLResult destroy();

  /// `status()`.
  int status();

  /// `run(work_func, data)` - [BLResultCode.kErrorBusy] when the thread
  /// already has work or is quitting.
  BLResult run(BLThreadFunc func, int data);

  /// `run()` with a native work function `void f(BLThread*, void*)` (the
  /// port's addition).
  BLResult runNative(int funcAddress, int data);

  /// `quit(quit_flags)`.
  BLResult quit([int quitFlags = 0]);
}

/// Creates threads (`bl_thread_create()`).
abstract interface class BLThreadBackend {
  /// Whether threads can be created on this host.
  bool get isAvailable;

  /// `bl_thread_create(thread_out, attributes, exit_func, exit_data)`:
  /// stores the new thread to `threadOut[index]`.
  BLResult createThread(
      List<BLThread?> threadOut,
      int index,
      BLThreadAttributes attributes,
      BLThreadExitFunc exitFunc,
      Object? exitData);
}

/// Native threads running native (JIT) code (mode B of
/// doc/design_multithread.md) - not implemented yet.
final class BLNativeThreadBackend implements BLThreadBackend {
  const BLNativeThreadBackend();

  @override
  bool get isAvailable => false;

  @override
  BLResult createThread(
      List<BLThread?> threadOut,
      int index,
      BLThreadAttributes attributes,
      BLThreadExitFunc exitFunc,
      Object? exitData) {
    threadOut[index] = null;
    return blMakeError(BLResultCode.kErrorNotImplemented);
  }
}

// bl::Thread - Native layout
// ==========================

/// Layout of the native thread object (`BLInternalWorkerThread` +
/// `BLPortableWorkerThread`), 64-byte aligned.
abstract final class BLThreadLayout {
  /// Work item kind: 0 none, 1 Dart function (index), 2 native function.
  static const int kWorkKind = 0;

  /// `_work_item.func` (Dart function index or native address).
  static const int kWorkFunc = 8;

  /// `_work_item.data`.
  static const int kWorkData = 16;

  /// `_status_data.flags` (own cache line; the futex word).
  static const int kStatusFlags = 64;

  /// `_mutex` of the portable thread.
  static const int kMutex = 128;

  /// `_condition` of the portable thread.
  static const int kCondition = kMutex + BLMutex.kNativeSize;

  /// The size of the object.
  static const int kSize = kCondition + BLConditionVariable.kNativeSize;

  static const int kWorkKindNone = 0;
  static const int kWorkKindDart = 1;
  static const int kWorkKindNative = 2;
}

// bl::Thread - InternalWorkerThread
// =================================

typedef _NativeWorkN = Void Function(Pointer<Void>, Pointer<Void>);
typedef _NativeWorkD = void Function(Pointer<Void>, Pointer<Void>);

/// The view of a native thread object shared by the creator and the worker
/// isolate (`BLInternalWorkerThread` with both virtual tables: [futex]
/// selects `BLFutexWorkerThread` or `BLPortableWorkerThread`).
class BLInternalWorkerThread extends BLThread {
  BLInternalWorkerThread(this.address, this.futex, this._functions);

  @override
  final int address;

  /// Whether this is a `BLFutexWorkerThread` (else portable).
  final bool futex;

  final List<BLThreadFunc> _functions;

  Pointer<Uint32> get _flags =>
      Pointer<Uint32>.fromAddress(address + BLThreadLayout.kStatusFlags);
  Pointer<Uint32> get _workKind =>
      Pointer<Uint32>.fromAddress(address + BLThreadLayout.kWorkKind);
  Pointer<Uint64> get _workFunc =>
      Pointer<Uint64>.fromAddress(address + BLThreadLayout.kWorkFunc);
  Pointer<Uint64> get _workData =>
      Pointer<Uint64>.fromAddress(address + BLThreadLayout.kWorkData);
  BLMutex get _mutex => BLMutex.at(address + BLThreadLayout.kMutex);
  BLConditionVariable get _condition =>
      BLConditionVariable.at(address + BLThreadLayout.kCondition);

  /// Initializes the native object (zeroed memory).
  void initNative() {
    if (!futex) {
      BLMutex.initAt(address + BLThreadLayout.kMutex);
      BLConditionVariable.initAt(address + BLThreadLayout.kCondition);
    }
  }

  @override
  BLResult destroy() {
    if (!futex) {
      _mutex.destroy();
      _condition.destroy();
    }
    return BLResultCode.kSuccess;
  }

  /// `bl_internal_worker_thread_status()`.
  @override
  int status() {
    final int flags = blAtomicFetchRelaxed32(_flags);

    if ((flags & BLWorkerThreadFlags.kQuitting) != 0) {
      return BLThreadStatus.kQuitting;
    }

    if ((flags & BLWorkerThreadFlags.kSleeping) == 0) {
      return BLThreadStatus.kRunning;
    }

    return BLThreadStatus.kIdle;
  }

  @override
  BLResult run(BLThreadFunc func, int data) {
    final int index = _functions.indexOf(func);
    if (index < 0) return blMakeError(BLResultCode.kErrorInvalidValue);
    return _run(BLThreadLayout.kWorkKindDart, index, data);
  }

  @override
  BLResult runNative(int funcAddress, int data) {
    if (funcAddress == 0) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    return _run(BLThreadLayout.kWorkKindNative, funcAddress, data);
  }

  BLResult _run(int kind, int func, int data) =>
      futex ? _futexRun(kind, func, data) : _portableRun(kind, func, data);

  @override
  BLResult quit([int quitFlags = 0]) =>
      futex ? _futexQuit(quitFlags) : _portableQuit(quitFlags);

  // bl::Thread - PortableWorkerThread
  // ---------------------------------

  /// `bl_portable_worker_thread_run()`.
  BLResult _portableRun(int kind, int func, int data) {
    final BLMutex mutex = _mutex;
    mutex.lock();
    try {
      final int flags = _flags.value;
      const int kBusyFlags = BLWorkerThreadFlags.kEnqueuingWork |
          BLWorkerThreadFlags.kEnqueuedWork |
          BLWorkerThreadFlags.kQuitting;

      if ((flags & kBusyFlags) != 0) return BLResultCode.kErrorBusy;

      _workKind.value = kind;
      _workFunc.value = func;
      _workData.value = data;
      _flags.value = flags | BLWorkerThreadFlags.kEnqueuedWork;

      if ((flags & BLWorkerThreadFlags.kSleeping) != 0) {
        _condition.signal();
      }

      return BLResultCode.kSuccess;
    } finally {
      mutex.unlock();
    }
  }

  /// `bl_portable_worker_thread_quit()`.
  BLResult _portableQuit(int quitFlags) {
    final BLMutex mutex = _mutex;
    mutex.lock();
    try {
      final int flags = _flags.value;

      _flags.value = flags | BLWorkerThreadFlags.kQuitting;

      if ((flags & BLWorkerThreadFlags.kSleeping) != 0) {
        _condition.signal();
      }

      return BLResultCode.kSuccess;
    } finally {
      mutex.unlock();
    }
  }

  /// `bl_portable_worker_thread_entry_point()` ([idleTimeoutUs]: see the
  /// file comment).
  void _portableEntryPoint(int idleTimeoutUs) {
    const int kHasWorkOrQuittingFlags =
        BLWorkerThreadFlags.kQuitting | BLWorkerThreadFlags.kEnqueuedWork;

    final BLMutex mutex = _mutex;
    final BLConditionVariable condition = _condition;

    for (;;) {
      mutex.lock();
      bool locked = true;
      try {
        // flags is used also as an accumulator - changes are accumulated
        // first, and then stored before releasing the mutex.
        int flags = _flags.value;

        for (;;) {
          if ((flags & kHasWorkOrQuittingFlags) != 0) break;

          _flags.value = flags | BLWorkerThreadFlags.kSleeping;
          if (idleTimeoutUs < 0) {
            condition.wait(mutex);
          } else {
            condition.waitFor(mutex, idleTimeoutUs);
          }

          flags = _flags.value & ~BLWorkerThreadFlags.kSleeping;
        }

        final bool hasEnqueuedWork =
            (flags & BLWorkerThreadFlags.kEnqueuedWork) != 0;
        final int kind = _workKind.value;
        final int func = _workFunc.value;
        final int data = _workData.value;

        // Update flags now, before we release the mutex.
        flags &= ~BLWorkerThreadFlags.kEnqueuedWork;
        _flags.value = flags;

        // Doesn't matter if we are quitting or not, we have to execute the
        // enqueued work.
        if (hasEnqueuedWork) {
          mutex.unlock();
          locked = false;
          _callWork(kind, func, data);
        }

        if ((flags & BLWorkerThreadFlags.kQuitting) != 0) break;
      } finally {
        if (locked) mutex.unlock();
      }
    }
  }

  // bl::Thread - FutexWorkerThread
  // ------------------------------

  /// `bl_futex_worker_thread_wake_up()`.
  void _futexWakeUp() => Futex.wakeOne(_flags);

  /// `bl_futex_worker_thread_run()`.
  BLResult _futexRun(int kind, int func, int data) {
    // We want to enqueue work atomically here. For that purpose we have two
    // status flags:
    //
    //   - BL_WORKER_THREAD_FLAG_ENQUEUING_WORK - work is being enqueued.
    //   - BL_WORKER_THREAD_FLAG_ENQUEUED_WORK - work has been enqueued.
    //
    // We just want to OR `ENQUEUING` flag here and if we encounter that
    // another thread was faster enqueuing we just return `BL_ERROR_BUSY`.
    // It does no harm when both `ENQUEUING` and `ENQUEUED` flags are set as
    // when the work is picked both flags would be cleared.
    int prevFlags =
        blAtomicFetchOrStrong32(_flags, BLWorkerThreadFlags.kEnqueuingWork);
    const int kBusyFlags = BLWorkerThreadFlags.kEnqueuingWork |
        BLWorkerThreadFlags.kEnqueuedWork |
        BLWorkerThreadFlags.kQuitting;

    if ((prevFlags & kBusyFlags) != 0) return BLResultCode.kErrorBusy;

    blAtomicStoreRelaxed32(_workKind, kind);
    blAtomicStoreRelaxed64(_workFunc, func);
    blAtomicStoreRelaxed64(_workData, data);

    // Finally, this would make the work item available for pick up.
    prevFlags =
        blAtomicFetchOrSeqCst32(_flags, BLWorkerThreadFlags.kEnqueuedWork);

    // Wake up the thread if it is waiting.
    if ((prevFlags & BLWorkerThreadFlags.kSleeping) != 0) _futexWakeUp();

    return BLResultCode.kSuccess;
  }

  /// `bl_futex_worker_thread_quit()`.
  BLResult _futexQuit(int quitFlags) {
    final int prevFlags =
        blAtomicFetchOrStrong32(_flags, BLWorkerThreadFlags.kQuitting);

    // If already quitting it makes no sense to even wake it up as it
    // already knows.
    if ((prevFlags & BLWorkerThreadFlags.kQuitting) != 0) {
      return BLResultCode.kSuccess;
    }

    // Wake up the thread if it is waiting.
    if ((prevFlags & BLWorkerThreadFlags.kSleeping) != 0) _futexWakeUp();

    return BLResultCode.kSuccess;
  }

  /// `bl_futex_worker_thread_entry_point()`.
  void _futexEntryPoint(int idleTimeoutUs) {
    int spinCount = 0;
    const int kSpinLimit = 32;

    for (;;) {
      int flags =
          blAtomicFetchAndSeqCst32(_flags, ~BLWorkerThreadFlags.kSleeping);

      if ((flags & BLWorkerThreadFlags.kEnqueuedWork) != 0) {
        final int kind = blAtomicFetchRelaxed32(_workKind);
        final int func = blAtomicFetchRelaxed64(_workFunc);
        final int data = blAtomicFetchRelaxed64(_workData);

        const int kEnqueuingOrEnqueued = BLWorkerThreadFlags.kEnqueuingWork |
            BLWorkerThreadFlags.kEnqueuedWork;
        blAtomicFetchAndSeqCst32(_flags, ~kEnqueuingOrEnqueued);

        spinCount = 0;
        _callWork(kind, func, data);
        continue;
      }

      if ((flags & BLWorkerThreadFlags.kQuitting) != 0) break;

      // If another thread is enqueuing work at the moment, spin for a
      // little time to either pick it up immediately or before going to
      // wait.
      if ((flags & BLWorkerThreadFlags.kEnqueuingWork) != 0 &&
          ++spinCount < kSpinLimit) {
        continue;
      }

      // Let's wait for more work or a quit signal.
      spinCount = 0;
      flags = blAtomicFetchOrStrong32(_flags, BLWorkerThreadFlags.kSleeping);

      // Last attempt to avoid waiting...
      if ((flags &
              (BLWorkerThreadFlags.kEnqueuedWork |
                  BLWorkerThreadFlags.kQuitting)) !=
          0) {
        continue;
      }

      Futex.wait(_flags, flags | BLWorkerThreadFlags.kSleeping, idleTimeoutUs);
    }
  }

  final Map<int, _NativeWorkD> _nativeFuncs = <int, _NativeWorkD>{};

  void _callWork(int kind, int func, int data) {
    if (kind == BLThreadLayout.kWorkKindDart) {
      _functions[func](this, data);
    } else if (kind == BLThreadLayout.kWorkKindNative) {
      final _NativeWorkD fn = _nativeFuncs[func] ??=
          Pointer<NativeFunction<_NativeWorkN>>.fromAddress(func)
              .asFunction<_NativeWorkD>();
      fn(Pointer<Void>.fromAddress(address), Pointer<Void>.fromAddress(data));
    }
  }
}

// bl::Thread - Isolate backend
// ============================

/// A thread of [BLIsolateThreadBackend] as seen by the isolate that created
/// it.
final class BLIsolateThread extends BLInternalWorkerThread {
  BLIsolateThread._(super.address, super.futex, super.functions, this._raw);

  final Pointer<Uint8> _raw;
  final Completer<void> _ready = Completer<void>();
  final Completer<void> _exited = Completer<void>();
  Isolate? _isolate;

  /// Completes when the worker isolate runs its loop.
  Future<void> get ready => _ready.future;

  /// Completes when the worker isolate has exited.
  Future<void> get exited => _exited.future;

  /// The worker isolate (null until it was spawned).
  Isolate? get isolate => _isolate;

  @override
  BLResult destroy() {
    super.destroy();
    ffi.calloc.free(_raw);
    return BLResultCode.kSuccess;
  }
}

/// The boot message of a worker isolate (only sendable values).
final class _WorkerBoot {
  _WorkerBoot(
      this.address, this.futex, this.functions, this.idleTimeoutUs, this.port);

  final int address;
  final bool futex;
  final List<BLThreadFunc> functions;
  final int idleTimeoutUs;
  final SendPort port;
}

@pragma('vm:entry-point')
void _isolateWorkerMain(_WorkerBoot boot) {
  final BLInternalWorkerThread thread =
      BLInternalWorkerThread(boot.address, boot.futex, boot.functions);
  boot.port.send(0); // ready
  if (boot.futex) {
    thread._futexEntryPoint(boot.idleTimeoutUs);
  } else {
    thread._portableEntryPoint(boot.idleTimeoutUs);
  }
}

/// Threads that are isolates of the current isolate group (mode A).
final class BLIsolateThreadBackend implements BLThreadBackend {
  /// [functions]: the Dart work functions that [BLThread.run] accepts
  /// (top-level or static functions, or sendable closures; they are sent
  /// to every worker isolate). [useFutex] selects the futex worker loop
  /// (default: `futexEnabled` of the runtime, as upstream) or the portable
  /// one (mutex + condition variable).
  BLIsolateThreadBackend(List<BLThreadFunc> functions,
      {bool? useFutex, this.idleTimeoutMs = 200})
      : functions = List<BLThreadFunc>.unmodifiable(functions),
        useFutex =
            (useFutex ?? blRuntimeContext.featuresInfo.futexEnabled != 0) &&
                BLFutex.isNative;

  final List<BLThreadFunc> functions;
  final bool useFutex;

  /// How long an idle worker waits before it goes back to Dart (negative:
  /// forever, which prevents `Isolate.kill()` and the VM shutdown from
  /// stopping idle workers).
  final int idleTimeoutMs;

  @override
  bool get isAvailable => true;

  @override
  BLResult createThread(
      List<BLThread?> threadOut,
      int index,
      BLThreadAttributes attributes,
      BLThreadExitFunc exitFunc,
      Object? exitData) {
    final Pointer<Uint8> raw;
    try {
      raw = ffi.calloc<Uint8>(BLThreadLayout.kSize + 64);
    } on ArgumentError {
      threadOut[index] = null;
      return BLResultCode.kErrorOutOfMemory;
    }
    final int address = (raw.address + 63) & ~63;
    final BLIsolateThread thread =
        BLIsolateThread._(address, useFutex, functions, raw);
    thread.initNative();

    // Messages: 0 = ready, null = the isolate exited (onExit).
    // The port keeps this isolate alive until the worker runs (so that
    // `ready` can be awaited), but not afterwards: idle workers must not
    // prevent the process from exiting.
    final RawReceivePort port = RawReceivePort();
    void onMessage(Object? message) {
      if (message == 0) {
        port.keepIsolateAlive = false;
        if (!thread._ready.isCompleted) thread._ready.complete();
        return;
      }
      port.close();
      if (!thread._ready.isCompleted) thread._ready.complete();
      thread._exited.complete();
      exitFunc(thread, exitData);
    }

    port.handler = onMessage;

    Isolate.spawn(
            _isolateWorkerMain,
            _WorkerBoot(address, useFutex, functions,
                idleTimeoutMs < 0 ? -1 : idleTimeoutMs * 1000, port.sendPort),
            onExit: port.sendPort,
            debugName: 'BLThread')
        .then((Isolate isolate) => thread._isolate = isolate,
            onError: (Object error) {
      // The isolate couldn't start: run the exit protocol.
      onMessage(null);
      return null;
    });

    threadOut[index] = thread;
    return BLResultCode.kSuccess;
  }
}
