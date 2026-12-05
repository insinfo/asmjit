// bl_test_context_mt (test/blend2d/testing/bl_test_context_mt.dart, port of
// blend2d-testing/tests/bl_test_context_mt.cpp): single-threaded vs
// multi-threaded rendering contexts.
//
// Skipped: the port's BLContext has no asynchronous (multi-threaded)
// rendering yet; with BLContextCreateInfo.threadCount > 0 it renders
// synchronously, so the comparison would be trivially identical. Enable the
// test when the asynchronous context (workers, command queues, jobs) is
// ported.
import 'package:test/test.dart';

import 'testing/bl_test_context_mt.dart';
import 'testing/bl_test_context_utilities.dart';
import 'testing/cmdline.dart';

void main() {
  test('bl_test_context_mt --count=100 --thread-count=2', () {
    final StringBuffer output = StringBuffer();
    final saved = testOutput;
    testOutput = output.write;
    final int rc;
    try {
      rc = MTTestApp().run(CmdLine.fromMain('bl_test_context_mt',
          ['--count=100', '--thread-count=2', '--quiet']));
    } finally {
      testOutput = saved;
    }
    expect(output.toString(), contains('[PASSED] 36 tests passed'),
        reason: '$output');
    expect(rc, 0);
  },
      skip: 'asynchronous (multi-threaded) rendering is not ported yet: '
          'BLContext renders synchronously with threadCount > 0');
}
