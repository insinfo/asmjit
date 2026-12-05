// bl_test_context_simple (test/blend2d/testing/bl_test_context_simple.dart,
// port of blend2d-testing/tests/bl_test_context_simple.cpp) rendering the
// configurations recorded by tool/upstream_blend2d/context_tester_dump.cpp,
// which drives upstream's own tester classes: every run must give the image
// upstream renders with the reference pipelines (the dump creates the
// context with BL_CONTEXT_CREATE_FLAG_DISABLE_JIT, the test sets the port's
// `disableJit` hook: JIT pipelines aren't bit-identical to the reference
// pipelines by design, FMA in radial/conic gradients).
import 'package:test/test.dart';

import 'context_data.dart' show hashImage;
import 'testing/bl_test_context_simple.dart';
import 'testing/bl_test_context_utilities.dart';
import 'testing/cmdline.dart';
import 'testing/context_tester_data.dart';

void main() {
  final List<TesterConfig> configs =
      readTesterConfigs().where((c) => c.kind == 'simple').toList();

  test('data file has the simple configurations', () {
    expect(configs, isNotEmpty);
  });

  for (final (int index, TesterConfig config) in configs.indexed) {
    test('bl_test_context_simple ${config.args.join(' ')}', () {
      final StringBuffer output = StringBuffer();
      final SimpleTestApp app = SimpleTestApp()..disableJit = true;
      final List<String> failures = [];
      int index = 0;

      app.onRendered = (String id, ContextTester tester) {
        if (index >= config.runs.length) {
          failures.add('unexpected run $id');
          return;
        }
        final List<String> expected = config.runs[index++];
        final String got = hex64(hashImage(tester.image));
        if (expected[0] != id || expected[1] != got) {
          failures.add('$id: got $got, expected ${expected.join(' ')}');
        }
      };

      final TesterLibm libm = TesterLibm(config.libm);
      final int rc = withTesterLibm(libm, () {
        final saved = testOutput;
        testOutput = output.write;
        try {
          return app.run(CmdLine.fromMain(
              'bl_test_context_simple', [...config.args, '--quiet']));
        } finally {
          testOutput = saved;
        }
      });

      expect(rc, 0);
      expect(output.toString(), endsWith('Testing finished...\n'));
      expect(index, config.runs.length);
      expect(libm.missing, isEmpty, reason: 'libm calls upstream did not make');
      expect(failures, isEmpty,
          reason: '${failures.length} of ${config.runs.length} runs differ:\n'
              '${failures.take(8).join('\n')}');
    },
        timeout: const Timeout(Duration(minutes: 10)),
        skip: index > 0 && lightTestingRuns ? lightTestingSkip : null);
  }
}
