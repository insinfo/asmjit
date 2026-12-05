// Run by threadpool_test.dart in a separate process: creates worker
// isolates that stay idle (no cleanup) and returns from main. The process
// must exit (idle workers wait with a timeout and go back to Dart, where
// the VM shutdown can stop them).

import 'package:asmjit/src/blend2d/threading/threadpool.dart';

Future<void> main() async {
  final int n = await blThreadPoolGlobal().warmUp(3);
  print(n == 3 ? 'workers ready' : 'warm-up failed: $n');
}
