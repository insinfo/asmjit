// Port of blend2d/threading/mutex_p.h (`BLMutex`, `BLSharedMutex`,
// `BLLockGuard`, `BLSharedLockGuard`).
//
// Upstream's mutexes are `pthread_mutex_t` / `pthread_rwlock_t` (POSIX) and
// `SRWLOCK` (Windows) members of the objects that use them. In the port the
// OS object lives in native memory, so that the same mutex can be used by
// several isolates (and native threads): a `BLMutex` either owns a block it
// allocated ([BLMutex.new], released by [BLMutex.destroy]) or is a view of
// a mutex embedded in shared memory ([BLMutex.at], initialized once by
// [BLMutex.initAt]). [kNativeSize] bytes are reserved for each object (the
// largest of the supported hosts: 64 bytes for `pthread_mutex_t` on macOS,
// 200 bytes for `pthread_rwlock_t` on macOS).
//
// Locking first tries a leaf `trylock` and only blocks in a non-leaf call
// (see osapi.dart). The guards have no destructors in Dart: call
// `release()` (or use `protect()`).

import 'dart:ffi';

import 'package:ffi/ffi.dart' as ffi;

import 'osapi.dart';

/// `BLMutex` - a non-recursive mutex in native memory.
final class BLMutex {
  /// Bytes reserved for the native mutex object.
  static const int kNativeSize = 64;

  /// Creates and initializes a mutex in a native block owned by this object
  /// (see [destroy]).
  factory BLMutex() {
    final BLMutex o =
        BLMutex._(ffi.calloc<Uint8>(kNativeSize).cast<Void>(), true);
    _init(o.handle);
    return o;
  }

  /// A view of the mutex at [address] (initialized by [initAt]), e.g. in
  /// memory shared with other isolates.
  BLMutex.at(int address) : this._(Pointer<Void>.fromAddress(address), false);

  BLMutex._(this.handle, this._owned);

  /// Initializes a mutex at [address] ([kNativeSize] zeroed bytes) and
  /// returns a view of it.
  static BLMutex initAt(int address) {
    final BLMutex m = BLMutex.at(address);
    _init(m.handle);
    return m;
  }

  static void _init(Pointer<Void> handle) {
    // SRWLOCK_INIT is zero; PTHREAD_MUTEX_INITIALIZER isn't on every host.
    if (!hostIsWindows) PosixApi.instance.mutexInit(handle, nullptr);
  }

  /// The native mutex (`pthread_mutex_t*` / `SRWLOCK*`).
  final Pointer<Void> handle;
  final bool _owned;

  /// The address of the native mutex.
  int get address => handle.address;

  void lock() {
    if (hostIsWindows) {
      final WindowsApi api = WindowsApi.instance;
      if (api.tryAcquireSRWLockExclusive(handle) == 0) {
        api.acquireSRWLockExclusive(handle);
      }
    } else {
      final PosixApi api = PosixApi.instance;
      if (api.mutexTryLock(handle) != 0) api.mutexLock(handle);
    }
  }

  bool tryLock() => hostIsWindows
      ? WindowsApi.instance.tryAcquireSRWLockExclusive(handle) != 0
      : PosixApi.instance.mutexTryLock(handle) == 0;

  void unlock() {
    if (hostIsWindows) {
      WindowsApi.instance.releaseSRWLockExclusive(handle);
    } else {
      PosixApi.instance.mutexUnlock(handle);
    }
  }

  /// Protects the execution of [fn] with a lock guard.
  T protect<T>(T Function() fn) {
    lock();
    try {
      return fn();
    } finally {
      unlock();
    }
  }

  /// `~BLMutex()` - destroys the native mutex and frees the block when it
  /// is owned (views only destroy the mutex).
  void destroy() {
    if (!hostIsWindows) PosixApi.instance.mutexDestroy(handle);
    if (_owned) ffi.calloc.free(handle);
  }
}

/// `BLSharedMutex` - shared (readers) and exclusive (writer) access.
final class BLSharedMutex {
  /// Bytes reserved for the native object (`pthread_rwlock_t` is 200 bytes
  /// on macOS).
  static const int kNativeSize = 256;

  factory BLSharedMutex() {
    final BLSharedMutex o =
        BLSharedMutex._(ffi.calloc<Uint8>(kNativeSize).cast<Void>(), true);
    _init(o.handle);
    return o;
  }

  BLSharedMutex.at(int address)
      : this._(Pointer<Void>.fromAddress(address), false);

  BLSharedMutex._(this.handle, this._owned);

  static BLSharedMutex initAt(int address) {
    final BLSharedMutex m = BLSharedMutex.at(address);
    _init(m.handle);
    return m;
  }

  static void _init(Pointer<Void> handle) {
    if (!hostIsWindows) PosixApi.instance.rwlockInit(handle, nullptr);
  }

  final Pointer<Void> handle;
  final bool _owned;

  int get address => handle.address;

  void lock() {
    if (hostIsWindows) {
      final WindowsApi api = WindowsApi.instance;
      if (api.tryAcquireSRWLockExclusive(handle) == 0) {
        api.acquireSRWLockExclusive(handle);
      }
    } else {
      final PosixApi api = PosixApi.instance;
      if (api.rwlockTryWrLock(handle) != 0) api.rwlockWrLock(handle);
    }
  }

  bool tryLock() => hostIsWindows
      ? WindowsApi.instance.tryAcquireSRWLockExclusive(handle) != 0
      : PosixApi.instance.rwlockTryWrLock(handle) == 0;

  void unlock() {
    if (hostIsWindows) {
      WindowsApi.instance.releaseSRWLockExclusive(handle);
    } else {
      PosixApi.instance.rwlockUnlock(handle);
    }
  }

  void lockShared() {
    if (hostIsWindows) {
      final WindowsApi api = WindowsApi.instance;
      if (api.tryAcquireSRWLockShared(handle) == 0) {
        api.acquireSRWLockShared(handle);
      }
    } else {
      final PosixApi api = PosixApi.instance;
      if (api.rwlockTryRdLock(handle) != 0) api.rwlockRdLock(handle);
    }
  }

  bool tryLockShared() => hostIsWindows
      ? WindowsApi.instance.tryAcquireSRWLockShared(handle) != 0
      : PosixApi.instance.rwlockTryRdLock(handle) == 0;

  void unlockShared() {
    if (hostIsWindows) {
      WindowsApi.instance.releaseSRWLockShared(handle);
    } else {
      PosixApi.instance.rwlockUnlock(handle);
    }
  }

  /// Protects the execution of [fn] with an exclusive lock guard.
  T protect<T>(T Function() fn) {
    lock();
    try {
      return fn();
    } finally {
      unlock();
    }
  }

  /// Protects the execution of [fn] with a shared lock guard.
  T protectShared<T>(T Function() fn) {
    lockShared();
    try {
      return fn();
    } finally {
      unlockShared();
    }
  }

  void destroy() {
    if (!hostIsWindows) PosixApi.instance.rwlockDestroy(handle);
    if (_owned) ffi.calloc.free(handle);
  }
}

/// `BLLockGuard<BLMutex>` - locks the mutex when created; [release] unlocks
/// it (there is no destructor in Dart).
final class BLLockGuard {
  BLLockGuard(BLMutex mutex) : _mutex = mutex {
    mutex.lock();
  }

  BLMutex? _mutex;

  void release() {
    _mutex?.unlock();
    _mutex = null;
  }
}

/// `BLSharedLockGuard<BLSharedMutex>`.
final class BLSharedLockGuard {
  BLSharedLockGuard(BLSharedMutex mutex) : _mutex = mutex {
    mutex.lockShared();
  }

  BLSharedMutex? _mutex;

  void release() {
    _mutex?.unlockShared();
    _mutex = null;
  }
}
