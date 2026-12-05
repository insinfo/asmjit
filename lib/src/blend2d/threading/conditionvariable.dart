// Port of blend2d/threading/conditionvariable_p.h (`BLConditionVariable`).
//
// Like `BLMutex` (mutex.dart), the OS object (`pthread_cond_t` /
// `CONDITION_VARIABLE`) lives in native memory: owned ([new]) or a view of
// shared memory ([at] / [initAt]). Waits are non-leaf calls.

import 'dart:ffi';

import 'package:ffi/ffi.dart' as ffi;

import '../core/api.dart' show blMakeError;
import '../core/result.dart';
import 'mutex.dart';
import 'osapi.dart';
import 'threadingutils.dart';

/// `BLConditionVariable`.
final class BLConditionVariable {
  /// Bytes reserved for the native object (`pthread_cond_t` is 48 bytes).
  static const int kNativeSize = 64;

  factory BLConditionVariable() {
    final BLConditionVariable o = BLConditionVariable._(
        ffi.calloc<Uint8>(kNativeSize).cast<Void>(), true);
    _init(o.handle);
    return o;
  }

  BLConditionVariable.at(int address)
      : this._(Pointer<Void>.fromAddress(address), false);

  BLConditionVariable._(this.handle, this._owned);

  static BLConditionVariable initAt(int address) {
    final BLConditionVariable cv = BLConditionVariable.at(address);
    _init(cv.handle);
    return cv;
  }

  static void _init(Pointer<Void> handle) {
    // CONDITION_VARIABLE_INIT is zero.
    if (!hostIsWindows) PosixApi.instance.condInit(handle, nullptr);
  }

  final Pointer<Void> handle;
  final bool _owned;

  int get address => handle.address;

  /// `struct timespec` of [waitFor] (one per isolate).
  static final Pointer<IntPtr> _absTime = ffi.calloc<IntPtr>(2);

  void signal() {
    if (hostIsWindows) {
      WindowsApi.instance.wakeConditionVariable(handle);
    } else {
      final int ret = PosixApi.instance.condSignal(handle);
      assert(ret == 0);
    }
  }

  void broadcast() {
    if (hostIsWindows) {
      WindowsApi.instance.wakeAllConditionVariable(handle);
    } else {
      final int ret = PosixApi.instance.condBroadcast(handle);
      assert(ret == 0);
    }
  }

  BLResult wait(BLMutex mutex) {
    if (hostIsWindows) {
      final int ret = WindowsApi.instance.sleepConditionVariableSRW(
          handle, mutex.handle, WindowsApi.kInfinite, 0);
      return ret != 0
          ? BLResultCode.kSuccess
          : blMakeError(BLResultCode.kErrorInvalidState);
    }
    final int ret = PosixApi.instance.condWait(handle, mutex.handle);
    return ret == 0
        ? BLResultCode.kSuccess
        : blMakeError(BLResultCode.kErrorInvalidState);
  }

  BLResult waitFor(BLMutex mutex, int microseconds) {
    if (hostIsWindows) {
      int milliseconds = microseconds ~/ 1000;
      if (milliseconds > WindowsApi.kInfinite) {
        milliseconds = WindowsApi.kInfinite;
      }
      final int ret = WindowsApi.instance
          .sleepConditionVariableSRW(handle, mutex.handle, milliseconds, 0);
      if (ret != 0) return BLResultCode.kSuccess;

      // We don't trace `BL_ERROR_TIMED_OUT` as it's not unexpected.
      return BLResultCode.kErrorTimedOut;
    }
    BLThreadingUtils.getAbsTimeForWaitCondition(_absTime, microseconds);
    return waitUntil(mutex, _absTime);
  }

  /// [absTime] is a `struct timespec` (POSIX only).
  BLResult waitUntil(BLMutex mutex, Pointer<IntPtr> absTime) {
    final int ret =
        PosixApi.instance.condTimedWait(handle, mutex.handle, absTime.cast());
    if (ret == 0) return BLResultCode.kSuccess;

    // We don't trace `BL_ERROR_TIMED_OUT` as it's not unexpected.
    return BLResultCode.kErrorTimedOut;
  }

  /// `~BLConditionVariable()`.
  void destroy() {
    if (!hostIsWindows) PosixApi.instance.condDestroy(handle);
    if (_owned) ffi.calloc.free(handle);
  }
}
