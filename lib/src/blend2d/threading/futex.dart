// Port of blend2d/threading/futex_p.h and futex.cpp (`bl::Futex`), plus the
// address-based `BLFutex` interface of doc/design_multithread.md.
//
// Backends (selected at run time):
//
//   - Linux/Android: `syscall(SYS_futex, addr, FUTEX_WAIT_PRIVATE |
//     FUTEX_WAKE_PRIVATE, ...)`, as upstream (the syscall number of the host
//     architecture is known for x86, x86-64, arm, AArch64 and riscv64).
//   - Windows: `WaitOnAddress()` / `WakeByAddressSingle()` /
//     `WakeByAddressAll()` from `api-ms-win-core-synch-l1-2-0.dll`, as
//     upstream (unavailable before Windows 8: `futexEnabled` stays 0).
//   - macOS (the port's addition; upstream builds without futex there and
//     uses its portable mutex + condition variable paths):
//     `os_sync_wait_on_address()` / `os_sync_wake_by_address_{any,all}()`
//     (macOS 14.4+), else the private `__ulock_wait()` / `__ulock_wake()`
//     that libc++ uses for `std::atomic<T>::wait()`.
//
// Waits are non-leaf FFI calls (they block; see osapi.dart) and accept a
// timeout (the port's addition, needed so that idle isolates return to
// Dart periodically and can be killed). Wakes are leaf calls.
//
// Return values: upstream returns the result of the system call (0 or -1)
// and its callers ignore it. The port's [Futex.wait] returns 0 when the
// thread was woken up or the value didn't match (also on spurious wake
// ups: callers always re-check their condition), [Futex.kTimedOut] when the
// timeout expired and -1 when there is no futex on the host.

import 'dart:ffi';

import 'package:ffi/ffi.dart' as ffi;

import '../core/runtime.dart';
import 'osapi.dart';

/// The implementation of [Futex].
enum FutexBackend {
  /// No futex on the host (`BL_BUILD_NO_FUTEX`).
  none,

  /// Linux `futex(2)`.
  linux,

  /// Windows `WaitOnAddress()`.
  windows,

  /// macOS 14.4+ `os_sync_wait_on_address()`.
  osSync,

  /// macOS `__ulock_wait()`.
  ulock,
}

/// Futex operations on 32-bit words of native memory.
final class FutexOps {
  FutexOps._(this.backend);

  /// The operations of the best backend of the host (per isolate).
  static final FutexOps instance = FutexOps.forBackend(defaultBackend);

  /// The backends available on this host, best first.
  static final List<FutexBackend> supportedBackends = _probe();

  /// The best backend of the host ([FutexBackend.none] if there is none).
  static FutexBackend get defaultBackend =>
      supportedBackends.isEmpty ? FutexBackend.none : supportedBackends.first;

  static List<FutexBackend> _probe() {
    final List<FutexBackend> out = <FutexBackend>[];
    if (hostIsLinux) {
      if (PosixApi.linuxFutexSyscall != 0) out.add(FutexBackend.linux);
    } else if (hostIsWindows) {
      if (WindowsApi.instance.synchApi != null) {
        try {
          WindowsApi.instance.waitOnAddress;
          WindowsApi.instance.wakeByAddressSingle;
          WindowsApi.instance.wakeByAddressAll;
          out.add(FutexBackend.windows);
        } catch (_) {}
      }
    } else if (hostIsApple) {
      final DynamicLibrary lib = DynamicLibrary.process();
      if (lib.providesSymbol('os_sync_wait_on_address_with_timeout') &&
          lib.providesSymbol('os_sync_wake_by_address_any')) {
        out.add(FutexBackend.osSync);
      }
      if (lib.providesSymbol('__ulock_wait') &&
          lib.providesSymbol('__ulock_wake')) {
        out.add(FutexBackend.ulock);
      }
    }
    return out;
  }

  /// Creates the operations of [backend] (one of [supportedBackends] or
  /// [FutexBackend.none]).
  factory FutexOps.forBackend(FutexBackend backend) {
    final FutexOps ops = FutexOps._(backend);
    switch (backend) {
      case FutexBackend.none:
        break;
      case FutexBackend.linux:
        ops._initLinux();
      case FutexBackend.windows:
        ops._initWindows();
      case FutexBackend.osSync:
        ops._initOsSync();
      case FutexBackend.ulock:
        ops._initUlock();
    }
    return ops;
  }

  final FutexBackend backend;

  /// `wait()` result when the timeout expired.
  static const int kTimedOut = 1;

  /// Whether the host has a futex ([backend] isn't [FutexBackend.none]).
  bool get isNative => backend != FutexBackend.none;

  int Function(Pointer<Uint32> addr, int value, int timeoutUs) _wait =
      (Pointer<Uint32> addr, int value, int timeoutUs) => -1;
  int Function(Pointer<Uint32> addr) _wakeOne = (Pointer<Uint32> addr) => -1;
  int Function(Pointer<Uint32> addr) _wakeAll = (Pointer<Uint32> addr) => -1;

  final Map<String, int> _addresses = <String, int>{};

  /// Addresses of the OS functions used by the backend (for generated code
  /// and native threads), by name: `syscall` (Linux),
  /// `WaitOnAddress`/`WakeByAddressSingle`/`WakeByAddressAll` (Windows),
  /// `os_sync_wait_on_address_with_timeout`/`os_sync_wake_by_address_any`/
  /// `os_sync_wake_by_address_all` or `__ulock_wait`/`__ulock_wake` (macOS).
  Map<String, int> get functionAddresses =>
      Map<String, int>.unmodifiable(_addresses);

  /// `bl::Futex::wait()` - blocks while `*addr == value` (until woken up or
  /// [timeoutUs] microseconds elapsed; negative means no timeout).
  int wait(Pointer<Uint32> addr, int value, [int timeoutUs = -1]) =>
      _wait(addr, value & 0xFFFFFFFF, timeoutUs);

  /// `bl::Futex::wake_one()`.
  int wakeOne(Pointer<Uint32> addr) => _wakeOne(addr);

  /// `bl::Futex::wake_all()`.
  int wakeAll(Pointer<Uint32> addr) => _wakeAll(addr);

  // Linux
  // -----

  static const int _kFutexWaitPrivate = 0 | 128;
  static const int _kFutexWakePrivate = 1 | 128;
  static const int _kIntMax = 0x7FFFFFFF;

  void _initLinux() {
    final PosixApi api = PosixApi.instance;
    final int nr = PosixApi.linuxFutexSyscall;
    // `struct timespec` (two `long`s) used by waits with a timeout; one per
    // isolate (an isolate runs one wait at a time).
    final Pointer<IntPtr> ts = ffi.calloc<IntPtr>(2);
    _addresses['syscall'] =
        DynamicLibrary.process().lookup<Void>('syscall').address;

    _wait = (Pointer<Uint32> addr, int value, int timeoutUs) {
      Pointer<Void> timeout = nullptr;
      if (timeoutUs >= 0) {
        ts[0] = timeoutUs ~/ 1000000;
        ts[1] = (timeoutUs % 1000000) * 1000;
        timeout = ts.cast<Void>();
      }
      final int r = api.syscallFutex(nr, addr, _kFutexWaitPrivate,
          value.toSigned(32), timeout, nullptr, 0);
      // -1 with ETIMEDOUT, EAGAIN (value changed) or EINTR; only a wait
      // with a timeout whose value still matches can have timed out.
      if (r != 0 && timeoutUs >= 0 && addr.value == value) return kTimedOut;
      return 0;
    };
    _wakeOne = (Pointer<Uint32> addr) => api.syscallFutexLeaf(
        nr, addr, _kFutexWakePrivate, 1, nullptr, nullptr, 0);
    _wakeAll = (Pointer<Uint32> addr) => api.syscallFutexLeaf(
        nr, addr, _kFutexWakePrivate, _kIntMax, nullptr, nullptr, 0);
  }

  // Windows
  // -------

  void _initWindows() {
    final WindowsApi api = WindowsApi.instance;
    final DynamicLibrary lib = api.synchApi!;
    for (final String name in const <String>[
      'WaitOnAddress',
      'WakeByAddressSingle',
      'WakeByAddressAll'
    ]) {
      _addresses[name] = lib.lookup<Void>(name).address;
    }
    // The compare value of `WaitOnAddress()` (one per isolate).
    final Pointer<Uint32> compare = ffi.calloc<Uint32>(1);

    _wait = (Pointer<Uint32> addr, int value, int timeoutUs) {
      compare.value = value;
      final int ms =
          timeoutUs < 0 ? WindowsApi.kInfinite : (timeoutUs + 999) ~/ 1000;
      final int ok = api.waitOnAddress(addr.cast(), compare.cast(), 4, ms);
      return ok == 0 && timeoutUs >= 0 && addr.value == value ? kTimedOut : 0;
    };
    _wakeOne = (Pointer<Uint32> addr) {
      api.wakeByAddressSingle(addr.cast());
      return 0;
    };
    _wakeAll = (Pointer<Uint32> addr) {
      api.wakeByAddressAll(addr.cast());
      return 0;
    };
  }

  // macOS
  // -----

  /// `OS_CLOCK_MACH_ABSOLUTE_TIME`.
  static const int _kOsClockMachAbsoluteTime = 32;

  void _initOsSync() {
    final DynamicLibrary lib = DynamicLibrary.process();
    final int Function(Pointer<Void>, int, int, int, int, int) waitFn =
        lib.lookupFunction<
            Int Function(Pointer<Void>, Uint64, Size, Uint32, Uint32, Uint64),
            int Function(Pointer<Void>, int, int, int, int,
                int)>('os_sync_wait_on_address_with_timeout');
    final int Function(Pointer<Void>, int, int, int) waitNoTimeout =
        lib.lookupFunction<
            Int Function(Pointer<Void>, Uint64, Size, Uint32),
            int Function(
                Pointer<Void>, int, int, int)>('os_sync_wait_on_address');
    final int Function(Pointer<Void>, int, int) wakeAny = lib.lookupFunction<
        Int Function(Pointer<Void>, Size, Uint32),
        int Function(Pointer<Void>, int,
            int)>('os_sync_wake_by_address_any', isLeaf: true);
    final int Function(Pointer<Void>, int, int) wakeAll = lib.lookupFunction<
        Int Function(Pointer<Void>, Size, Uint32),
        int Function(Pointer<Void>, int,
            int)>('os_sync_wake_by_address_all', isLeaf: true);
    for (final String name in const <String>[
      'os_sync_wait_on_address',
      'os_sync_wait_on_address_with_timeout',
      'os_sync_wake_by_address_any',
      'os_sync_wake_by_address_all'
    ]) {
      _addresses[name] = lib.lookup<Void>(name).address;
    }

    _wait = (Pointer<Uint32> addr, int value, int timeoutUs) {
      if (timeoutUs < 0) {
        waitNoTimeout(addr.cast(), value, 4, 0);
        return 0;
      }
      // A zero timeout means "no timeout" to some implementations.
      final int r = waitFn(addr.cast(), value, 4, 0, _kOsClockMachAbsoluteTime,
          timeoutUs <= 0 ? 1 : timeoutUs * 1000);
      return r < 0 && addr.value == value ? kTimedOut : 0;
    };
    // -1 (ENOENT) when nobody waits.
    _wakeOne = (Pointer<Uint32> addr) => wakeAny(addr.cast(), 4, 0);
    _wakeAll = (Pointer<Uint32> addr) => wakeAll(addr.cast(), 4, 0);
  }

  static const int _kUlCompareAndWait = 1;
  static const int _kUlfWakeAll = 0x00000100;
  static const int _kUlfNoErrno = 0x01000000;

  void _initUlock() {
    final PosixApi api = PosixApi.instance;
    final DynamicLibrary lib = DynamicLibrary.process();
    _addresses['__ulock_wait'] = lib.lookup<Void>('__ulock_wait').address;
    _addresses['__ulock_wake'] = lib.lookup<Void>('__ulock_wake').address;

    _wait = (Pointer<Uint32> addr, int value, int timeoutUs) {
      // The timeout is in microseconds (32-bit); 0 waits forever.
      final int t = timeoutUs < 0
          ? 0
          : (timeoutUs == 0 ? 1 : timeoutUs.clamp(1, 0xFFFFFFFF));
      final int r =
          api.ulockWait(_kUlCompareAndWait | _kUlfNoErrno, addr, value, t);
      return r < 0 && timeoutUs >= 0 && addr.value == value ? kTimedOut : 0;
    };
    _wakeOne = (Pointer<Uint32> addr) =>
        api.ulockWake(_kUlCompareAndWait | _kUlfNoErrno, addr, 0);
    _wakeAll = (Pointer<Uint32> addr) => api.ulockWake(
        _kUlCompareAndWait | _kUlfNoErrno | _kUlfWakeAll, addr, 0);
  }
}

/// `bl::Futex` (functions of futex_p.h).
abstract final class Futex {
  /// See [FutexOps.kTimedOut].
  static const int kTimedOut = FutexOps.kTimedOut;

  /// `bl::Futex::wait()` (plus an optional timeout in microseconds).
  static int wait(Pointer<Uint32> addr, int value, [int timeoutUs = -1]) =>
      FutexOps.instance.wait(addr, value, timeoutUs);

  /// `bl::Futex::wake_one()`.
  static int wakeOne(Pointer<Uint32> addr) => FutexOps.instance.wakeOne(addr);

  /// `bl::Futex::wake_all()`.
  static int wakeAll(Pointer<Uint32> addr) => FutexOps.instance.wakeAll(addr);
}

/// Futex on native addresses (doc/design_multithread.md, "Primitivas").
abstract final class BLFutex {
  /// Whether the host has a futex (else the portable mutex + condition
  /// variable paths must be used).
  static bool get isNative => FutexOps.instance.isNative;

  /// Blocks while the 32-bit word at [addr] equals [expected], at most
  /// [timeoutMs] milliseconds (negative: no timeout). Returns 0 when woken
  /// up (or the value differed), [Futex.kTimedOut] on timeout, -1 without a
  /// futex.
  static int wait(int addr, int expected, [int timeoutMs = -1]) =>
      FutexOps.instance.wait(Pointer<Uint32>.fromAddress(addr), expected,
          timeoutMs < 0 ? -1 : timeoutMs * 1000);

  static void wakeOne(int addr) =>
      FutexOps.instance.wakeOne(Pointer<Uint32>.fromAddress(addr));

  static void wakeAll(int addr) =>
      FutexOps.instance.wakeAll(Pointer<Uint32>.fromAddress(addr));
}

/// `bl_fuxex_rt_init()` - upstream enables futex on Linux and on Windows
/// when `WaitOnAddress()` exists; the port also enables it on macOS.
void blFutexRtInit(BLRuntimeContext rt) {
  rt.featuresInfo.futexEnabled =
      FutexOps.defaultBackend != FutexBackend.none ? 1 : 0;
}
