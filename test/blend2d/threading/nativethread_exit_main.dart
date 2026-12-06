// Run by nativethread_test.dart in a separate process: creates native
// worker threads that stay idle (no cleanup) and returns from main. The
// process must exit (idle native threads only sleep in the kernel and are
// terminated with the process).

import 'package:asmjit/src/blend2d/threading/nativethread.dart';
import 'package:asmjit/src/blend2d/threading/thread.dart';
import 'package:asmjit/src/blend2d/threading/threadpool.dart';

void main() {
  final BLInternalThreadPool pool = blNativeThreadPoolGlobal();
  final List<BLThread?> threads = List<BLThread?>.filled(3, null);
  final int n = pool.acquireThreads(threads, 3, 0, BLThreadPoolReason());
  pool.releaseThreads(threads, n);
  print(n == 3 ? 'native threads ready' : 'acquire failed: $n');
}
