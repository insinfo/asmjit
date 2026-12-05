// FFI bindings of the OS threading primitives used by blend2d/threading
// (the port's addition; upstream includes <pthread.h>, <windows.h>,
// <linux/futex.h>...).
//
// All functions are looked up lazily, so hosts without them only fail when
// they are used. Calls that may block (mutex lock, condition wait, futex
// wait) are NOT leaf calls: an isolate blocked in a leaf call cannot reach
// a safepoint, so a GC requested by another isolate of the group would wait
// for it forever (a deadlock if the blocked isolate waits for the other
// one). Short non-blocking calls (try-lock, unlock, signal, wake) are leaf
// calls.

import 'dart:ffi';
import 'dart:io' show Platform;

import 'package:asmjit/asmjit.dart' show Arch, Environment;

/// `sizeof(long)` / `sizeof(void*)` of the host (POSIX `long` has the size
/// of a pointer on every supported host except 64-bit Windows, which isn't
/// POSIX).
final int hostPointerSize = sizeOf<IntPtr>();

/// POSIX bindings (Linux, Android, macOS).
final class PosixApi {
  PosixApi._();

  static final PosixApi instance = PosixApi._();

  final DynamicLibrary _lib = DynamicLibrary.process();

  // pthread_mutex_t
  late final int Function(Pointer<Void>, Pointer<Void>) mutexInit =
      _lib.lookupFunction<Int Function(Pointer<Void>, Pointer<Void>),
              int Function(Pointer<Void>, Pointer<Void>)>('pthread_mutex_init',
          isLeaf: true);
  late final int Function(Pointer<Void>) mutexDestroy = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_mutex_destroy', isLeaf: true);
  late final int Function(Pointer<Void>) mutexLock = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_mutex_lock');
  late final int Function(Pointer<Void>) mutexTryLock = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_mutex_trylock', isLeaf: true);
  late final int Function(Pointer<Void>) mutexUnlock = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_mutex_unlock', isLeaf: true);

  // pthread_rwlock_t
  late final int Function(Pointer<Void>, Pointer<Void>) rwlockInit =
      _lib.lookupFunction<Int Function(Pointer<Void>, Pointer<Void>),
              int Function(Pointer<Void>, Pointer<Void>)>('pthread_rwlock_init',
          isLeaf: true);
  late final int Function(Pointer<Void>) rwlockDestroy = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_rwlock_destroy', isLeaf: true);
  late final int Function(Pointer<Void>) rwlockWrLock = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_rwlock_wrlock');
  late final int Function(Pointer<Void>) rwlockTryWrLock = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_rwlock_trywrlock', isLeaf: true);
  late final int Function(Pointer<Void>) rwlockRdLock = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_rwlock_rdlock');
  late final int Function(Pointer<Void>) rwlockTryRdLock = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_rwlock_tryrdlock', isLeaf: true);
  late final int Function(Pointer<Void>) rwlockUnlock = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_rwlock_unlock', isLeaf: true);

  // pthread_cond_t
  late final int Function(Pointer<Void>, Pointer<Void>) condInit =
      _lib.lookupFunction<
          Int Function(Pointer<Void>, Pointer<Void>),
          int Function(
              Pointer<Void>, Pointer<Void>)>('pthread_cond_init', isLeaf: true);
  late final int Function(Pointer<Void>) condDestroy = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_cond_destroy', isLeaf: true);
  late final int Function(Pointer<Void>) condSignal = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_cond_signal', isLeaf: true);
  late final int Function(Pointer<Void>) condBroadcast = _lib.lookupFunction<
      Int Function(Pointer<Void>),
      int Function(Pointer<Void>)>('pthread_cond_broadcast', isLeaf: true);
  late final int Function(Pointer<Void>, Pointer<Void>) condWait =
      _lib.lookupFunction<Int Function(Pointer<Void>, Pointer<Void>),
          int Function(Pointer<Void>, Pointer<Void>)>('pthread_cond_wait');
  late final int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)
      condTimedWait = _lib.lookupFunction<
          Int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>),
          int Function(Pointer<Void>, Pointer<Void>,
              Pointer<Void>)>('pthread_cond_timedwait');

  // Environment (process-global rendezvous, see processglobal.dart).
  late final int Function(Pointer<Char>, Pointer<Char>, int) setenv =
      _lib.lookupFunction<
          Int Function(Pointer<Char>, Pointer<Char>, Int),
          int Function(
              Pointer<Char>, Pointer<Char>, int)>('setenv', isLeaf: true);
  late final Pointer<Char> Function(Pointer<Char>) getenv = _lib.lookupFunction<
      Pointer<Char> Function(Pointer<Char>),
      Pointer<Char> Function(Pointer<Char>)>('getenv', isLeaf: true);

  // Linux: `long syscall(long number, ...)` (futex).
  late final int Function(
          int, Pointer<Uint32>, int, int, Pointer<Void>, Pointer<Void>, int)
      syscallFutex = _lib.lookupFunction<
          Long Function(
              Long,
              VarArgs<
                  (
                    Pointer<Uint32>,
                    Int,
                    Int,
                    Pointer<Void>,
                    Pointer<Void>,
                    Int
                  )>),
          int Function(int, Pointer<Uint32>, int, int, Pointer<Void>,
              Pointer<Void>, int)>('syscall');

  late final int Function(
          int, Pointer<Uint32>, int, int, Pointer<Void>, Pointer<Void>, int)
      syscallFutexLeaf = _lib.lookupFunction<
          Long Function(
              Long,
              VarArgs<
                  (
                    Pointer<Uint32>,
                    Int,
                    Int,
                    Pointer<Void>,
                    Pointer<Void>,
                    Int
                  )>),
          int Function(int, Pointer<Uint32>, int, int, Pointer<Void>,
              Pointer<Void>, int)>('syscall', isLeaf: true);

  // macOS: `__ulock_wait()` / `__ulock_wake()` (libSystem, the primitive
  // behind libc++'s `std::atomic<T>::wait()` on Apple platforms).
  late final int Function(int, Pointer<Uint32>, int, int) ulockWait =
      _lib.lookupFunction<Int Function(Uint32, Pointer<Uint32>, Uint64, Uint32),
          int Function(int, Pointer<Uint32>, int, int)>('__ulock_wait');
  late final int Function(int, Pointer<Uint32>, int) ulockWake =
      _lib.lookupFunction<
          Int Function(Uint32, Pointer<Uint32>, Uint64),
          int Function(
              int, Pointer<Uint32>, int)>('__ulock_wake', isLeaf: true);

  /// `SYS_futex` of the Linux host, or 0 if unknown.
  static int get linuxFutexSyscall {
    switch (Environment.host().arch) {
      case Arch.x64:
        return 202;
      case Arch.x86:
      case Arch.arm:
      case Arch.thumb:
        return 240;
      case Arch.aarch64:
      case Arch.riscv64:
        return 98;
      default:
        return 0;
    }
  }
}

/// Windows bindings (kernel32 / API sets).
final class WindowsApi {
  WindowsApi._();

  static final WindowsApi instance = WindowsApi._();

  final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

  // SRWLOCK
  late final void Function(Pointer<Void>) acquireSRWLockExclusive =
      _kernel32.lookupFunction<Void Function(Pointer<Void>),
          void Function(Pointer<Void>)>('AcquireSRWLockExclusive');
  late final int Function(Pointer<Void>) tryAcquireSRWLockExclusive =
      _kernel32.lookupFunction<
          Uint8 Function(Pointer<Void>),
          int Function(
              Pointer<Void>)>('TryAcquireSRWLockExclusive', isLeaf: true);
  late final void Function(Pointer<Void>) releaseSRWLockExclusive =
      _kernel32.lookupFunction<
          Void Function(Pointer<Void>),
          void Function(
              Pointer<Void>)>('ReleaseSRWLockExclusive', isLeaf: true);
  late final void Function(Pointer<Void>) acquireSRWLockShared =
      _kernel32.lookupFunction<Void Function(Pointer<Void>),
          void Function(Pointer<Void>)>('AcquireSRWLockShared');
  late final int Function(Pointer<Void>) tryAcquireSRWLockShared =
      _kernel32.lookupFunction<Uint8 Function(Pointer<Void>),
          int Function(Pointer<Void>)>('TryAcquireSRWLockShared', isLeaf: true);
  late final void Function(Pointer<Void>) releaseSRWLockShared =
      _kernel32.lookupFunction<Void Function(Pointer<Void>),
          void Function(Pointer<Void>)>('ReleaseSRWLockShared', isLeaf: true);

  // CONDITION_VARIABLE
  late final void Function(Pointer<Void>) wakeConditionVariable =
      _kernel32.lookupFunction<Void Function(Pointer<Void>),
          void Function(Pointer<Void>)>('WakeConditionVariable', isLeaf: true);
  late final void Function(Pointer<Void>) wakeAllConditionVariable =
      _kernel32.lookupFunction<
          Void Function(Pointer<Void>),
          void Function(
              Pointer<Void>)>('WakeAllConditionVariable', isLeaf: true);
  late final int Function(Pointer<Void>, Pointer<Void>, int, int)
      sleepConditionVariableSRW = _kernel32.lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Void>, Uint32, Uint32),
          int Function(Pointer<Void>, Pointer<Void>, int,
              int)>('SleepConditionVariableSRW');

  // Environment (process-global rendezvous, see processglobal.dart).
  late final int Function(Pointer<Char>, Pointer<Char>) setEnvironmentVariable =
      _kernel32.lookupFunction<
          Int32 Function(Pointer<Char>, Pointer<Char>),
          int Function(Pointer<Char>,
              Pointer<Char>)>('SetEnvironmentVariableA', isLeaf: true);
  late final int Function(Pointer<Char>, Pointer<Char>, int)
      getEnvironmentVariable = _kernel32.lookupFunction<
          Uint32 Function(Pointer<Char>, Pointer<Char>, Uint32),
          int Function(Pointer<Char>, Pointer<Char>,
              int)>('GetEnvironmentVariableA', isLeaf: true);

  /// `api-ms-win-core-synch-l1-2-0.dll` (`WaitOnAddress` & co., Windows 8+),
  /// or null when it is not available (upstream's `bl_fuxex_rt_init()`).
  late final DynamicLibrary? synchApi = () {
    try {
      return DynamicLibrary.open('api-ms-win-core-synch-l1-2-0.dll');
    } catch (_) {
      return null;
    }
  }();

  late final int Function(Pointer<Void>, Pointer<Void>, int, int)
      waitOnAddress = synchApi!.lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Void>, IntPtr, Uint32),
          int Function(
              Pointer<Void>, Pointer<Void>, int, int)>('WaitOnAddress');
  late final void Function(Pointer<Void>) wakeByAddressSingle = synchApi!
      .lookupFunction<Void Function(Pointer<Void>),
          void Function(Pointer<Void>)>('WakeByAddressSingle', isLeaf: true);
  late final void Function(Pointer<Void>) wakeByAddressAll = synchApi!
      .lookupFunction<Void Function(Pointer<Void>),
          void Function(Pointer<Void>)>('WakeByAddressAll', isLeaf: true);

  /// `INFINITE`.
  static const int kInfinite = 0xFFFFFFFF;
}

/// Whether the host is Windows.
final bool hostIsWindows = Platform.isWindows;

/// Whether the host is macOS (or iOS).
final bool hostIsApple = Platform.isMacOS || Platform.isIOS;

/// Whether the host is Linux (or Android).
final bool hostIsLinux = Platform.isLinux || Platform.isAndroid;
