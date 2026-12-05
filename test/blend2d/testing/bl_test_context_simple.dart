// Port of blend2d-testing/tests/bl_test_context_simple.cpp
// (ContextTests::SimpleTestApp). Run it from the repository root:
//
//   dart run test/blend2d/testing/bl_test_context_simple.dart --help
//
// [SimpleTestApp.onRendered] and [SimpleTestApp.disableJit] are hooks of the
// port (not upstream): test/blend2d/context_simple_test.dart uses them to
// compare each rendered image with upstream's reference pipelines.
library;

import 'dart:io';

import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/result.dart';

import 'bl_test_context_baseapp.dart';
import 'bl_test_context_utilities.dart';
import 'cmdline.dart';
import 'printf.dart';

final class SimpleTestApp extends BaseTestApp {
  /// Called after each run with the run's id (`info.id`) and tester.
  void Function(String id, ContextTester tester)? onRendered;

  /// Adds BL_CONTEXT_CREATE_FLAG_DISABLE_JIT to the context's create flags.
  bool disableJit = false;

  int help() {
    printf('Usage:\n');
    printf('  bl_test_context_simple [options] [--help for help]\n');
    printf('\n');

    printf('Purpose:\n');
    printf(
        '  Simple rendering context tester is designed to verify whether the rendering\n');
    printf(
        '  context can process input commands without crashing or causing undefined\n');
    printf(
        "  behavior. It's also designed to be run with instrumentation such as ASAN,\n");
    printf('  UBSAN, MSAN, and Valgrind.\n');
    printf('\n');
    printf(
        "  Simple rendering context tester doesn't do any verification of the rendered\n");
    printf("  output like other testers do, because it's not its purpose.\n");
    printf('\n');

    printCommonOptions(defaultOptions);
    printCommands();
    printFormats();
    printCompOps();
    printOpacityOps();
    printStyleIds();
    printStyleOps();

    return 0;
  }

  int run(CmdLine cmdLine) {
    printAppInfo('Blend2D Rendering Context Tester', cmdLine.hasArg('--quiet'));

    if (cmdLine.hasArg('--help')) return help();

    if (!parseCommonOptions(cmdLine)) return 1;

    for (final int format in testCases.formatIds) {
      final ContextTester tester = ContextTester(testCases, 'simple');

      tester.seed(options.seed);
      tester.setFontData(fontData);
      tester.setFlushSync(options.flushSync);

      final BLContextCreateInfo cci = BLContextCreateInfo();
      cci.threadCount = options.threadCount;
      if (disableJit) cci.flags |= BLContextCreateFlags.kDisableJit;

      if (tester.init(options.width, options.height, format, cci) !=
          BLResultCode.kSuccess) {
        printf('Failed to initialize the rendering context\n');
        return 1;
      }

      final TestInfo info = TestInfo();
      dispatchRuns(
          (int commandId, int styleId, int styleOp, int compOp, int opacityOp) {
        final String s0 = sprintf('%s/%s', [
          StringUtils.styleIdToString(styleId),
          StringUtils.styleOpToString(styleOp)
        ]);

        final String s1 = sprintf('%s/%s', [
          StringUtils.compOpToString(compOp),
          StringUtils.opacityOpToString(opacityOp)
        ]);

        info.name =
            sprintf('%-21s | fmt=%-7s| style+api=%-30s| comp+op=%-20s', [
          StringUtils.commandIdToString(commandId),
          StringUtils.formatToString(format),
          s0,
          s1
        ]);

        if (!options.quiet) {
          printf('Running [%s]\n', [info.name]);
        }

        info.id = sprintf('ctx-simple-%s-%s-%s-%s-%s-%s', [
          StringUtils.formatToString(format),
          StringUtils.commandIdToString(commandId),
          StringUtils.styleIdToString(styleId),
          StringUtils.styleOpToString(styleOp),
          StringUtils.compOpToString(compOp),
          StringUtils.opacityOpToString(opacityOp)
        ]);

        tester.clear();
        tester.setOptions(compOp, opacityOp, styleId, options.styleOp);
        tester.render(commandId, options.count, options);

        if (options.storeImages) {
          storeImage(tester.image, info.id);
        }

        onRendered?.call(info.id, tester);
      });

      tester.reset();
    }

    printf('Testing finished...\n');
    return 0;
  }
}

void main(List<String> args) {
  final SimpleTestApp app = SimpleTestApp();
  exitCode = app.run(CmdLine.fromMain('bl_test_context_simple', args));
}
