// Port of blend2d/threading/threadingutils_p.h (`BLThreadingUtils`).

import 'dart:ffi';

/// `BLThreadingUtils`.
abstract final class BLThreadingUtils {
  /// `get_abs_time_for_wait_condition()` - stores to [out] (a `struct
  /// timespec`: two `long`s) the absolute time [microseconds] from now.
  ///
  /// Upstream reads the time with `gettimeofday()`; the port uses
  /// `DateTime.now()`, which reads the same realtime clock (the clock of
  /// `pthread_cond_timedwait()` with default attributes).
  static void getAbsTimeForWaitCondition(
      Pointer<IntPtr> out, int microseconds) {
    final int nowUs = DateTime.now().microsecondsSinceEpoch;
    final int tvSec = nowUs ~/ 1000000;
    final int tvUsec = nowUs % 1000000;

    int sec = tvSec + microseconds ~/ 1000000;
    int nsec = (tvUsec + microseconds % 1000000) * 1000;

    sec += nsec ~/ 1000000000;
    nsec %= 1000000000;

    out[0] = sec;
    out[1] = nsec;
  }
}
