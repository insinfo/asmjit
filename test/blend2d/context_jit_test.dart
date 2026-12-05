// bl_test_context_jit (test/blend2d/testing/bl_test_context_jit.dart, port
// of blend2d-testing/tests/bl_test_context_jit.cpp): the port's JIT
// pipelines must render what its reference pipelines render, with
// upstream's tolerances (`maximum_pixel_difference_of()`: 0, or 2 for
// radial/conic gradients). On hosts without JIT pipelines (32-bit, arm32,
// riscv64) the "JIT" context uses the reference pipelines too.
//
// The configurations recorded by tool/upstream_blend2d/context_tester_dump.cpp
// (test/data/blend2d_context_tester.txt) also check, run by run:
// - the reference image against upstream's reference pipelines (every
//   host);
// - the JIT image against upstream's JIT (recorded on an arm64 Mac, so only
//   on AArch64 hosts with JIT pipelines; the port compiles the same
//   pipelines, see test/blend2d/jit/jit_context_test.dart).
//
// BLEND2D_FULL_TESTS=1 also runs the tester with upstream's defaults
// (1000 commands per run, every SIMD level of x86 hosts). Hosts without JIT
// pipelines skip the recorded configurations (both contexts use the
// reference pipelines there, which context_simple_test.dart compares with
// upstream).
import 'dart:io';

import 'package:asmjit/asmjit.dart' show Arch, Environment;
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:test/test.dart';

import 'context_data.dart' show hashImage;
import 'testing/bl_test_context_jit.dart';
import 'testing/bl_test_context_utilities.dart';
import 'testing/cmdline.dart';
import 'testing/context_tester_data.dart';

final bool _fullTests = Platform.environment['BLEND2D_FULL_TESTS'] == '1';

/// Runs the JIT tester with [args] (plus `--quiet`), returns the exit code
/// and the output.
(int, String) runJitTester(List<String> args, {JITTestApp? app}) {
  final StringBuffer output = StringBuffer();
  final JITTestApp a = app ?? JITTestApp();
  final saved = testOutput;
  testOutput = output.write;
  try {
    final int rc =
        a.run(CmdLine.fromMain('bl_test_context_jit', [...args, '--quiet']));
    return (rc, output.toString());
  } finally {
    testOutput = saved;
  }
}

void main() {
  final List<TesterConfig> configs =
      readTesterConfigs().where((c) => c.kind == 'jit').toList();
  final bool hasJit = PipeDynamicRuntime.isAvailable;
  final bool compareUpstreamJit =
      hasJit && Environment.host().arch == Arch.aarch64;

  test('data file has the jit configurations', () {
    expect(configs, isNotEmpty);
  });

  for (final TesterConfig config in configs) {
    test('bl_test_context_jit ${config.args.join(' ')}', () {
      final JITTestApp app = JITTestApp();
      final List<String> refFailures = [];
      final List<String> jitFailures = [];
      int index = 0;

      app.onCompared = (String id, ContextTester aTester, ContextTester bTester,
          int maxDiff) {
        if (index >= config.runs.length) {
          refFailures.add('unexpected run $id');
          return;
        }
        final List<String> expected = config.runs[index++];
        final String refHash = hex64(hashImage(aTester.image));
        if (expected[0] != id || expected[1] != refHash) {
          refFailures.add('$id: reference $refHash, upstream ${expected[1]}');
        }
        if (compareUpstreamJit) {
          final String jitHash = hex64(hashImage(bTester.image));
          if (expected[2] != jitHash) {
            jitFailures.add('$id: JIT $jitHash, upstream JIT ${expected[2]} '
                '(upstream JIT vs reference: max_diff=${expected[3]})');
          }
        }
      };

      final TesterLibm libm = TesterLibm(config.libm);
      final (int rc, String output) =
          withTesterLibm(libm, () => runJitTester(config.args, app: app));

      expect(output, endsWith('[PASSED] ${config.runs.length} tests passed\n'),
          reason: output);
      expect(rc, 0);
      expect(index, config.runs.length);
      expect(libm.missing, isEmpty, reason: 'libm calls upstream did not make');
      expect(refFailures, isEmpty,
          reason: '${refFailures.length} of ${config.runs.length} reference '
              'images differ:\n${refFailures.take(8).join('\n')}');
      expect(jitFailures, isEmpty,
          reason: '${jitFailures.length} of ${config.runs.length} JIT '
              'images differ:\n${jitFailures.take(8).join('\n')}');
    },
        timeout: const Timeout(Duration(minutes: 10)),
        skip: lightTestingRuns ? lightTestingSkip : null);
  }

  test('bl_test_context_jit (every SIMD level, 20 commands per run)', () {
    final (int rc, String output) =
        runJitTester(['--count=20', '--simd-level=all']);
    expect(output, contains('[PASSED] '), reason: output);
    expect(rc, 0);
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('bl_test_context_jit --help', () {
    final (int rc, String output) = runJitTester(['--help']);
    expect(rc, 0);
    expect(output, contains('Blend2D JIT Rendering Context Tester'));
    expect(output, contains('--simd-level=<name>'));
  });

  test('bl_test_context_jit with upstream defaults', () {
    final (int rc, String output) = runJitTester(const []);
    expect(output, contains('[PASSED] '), reason: output);
    expect(rc, 0);
  },
      skip: _fullTests ? null : 'BLEND2D_FULL_TESTS=1',
      timeout: const Timeout(Duration(minutes: 60)));
}
