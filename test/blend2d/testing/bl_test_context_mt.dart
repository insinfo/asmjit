// Port of blend2d-testing/tests/bl_test_context_mt.cpp
// (ContextTests::MTTestApp): compares a single-threaded context with a
// multi-threaded one (`--thread-count`).
//
// PLACEHOLDER: the port's BLContext has no asynchronous rendering yet
// (workers, command queues and jobs are not ported; with
// BLContextCreateInfo.threadCount > 0 it renders synchronously), so both
// contexts render the same way and the comparison is trivially identical.
// test/blend2d/context_mt_test.dart is skipped until multithreading exists.
library;

import 'dart:io';

import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/result.dart';

import 'bl_test_context_baseapp.dart';
import 'bl_test_context_utilities.dart';
import 'cmdline.dart';
import 'printf.dart';

final class MTTestApp extends BaseTestApp {
  int failedCount = 0;
  int passedCount = 0;

  MTTestApp() {
    defaultOptions.threadCount = 2;
  }

  int help() {
    printf('Usage:\n');
    printf('  bl_test_context_mt [options] [--help for help]\n');
    printf('\n');

    printf('Purpose:\n');
    printf(
        '  Multi-threaded rendering context tester is designed to verify whether both\n');
    printf(
        '  single-threaded and multi-threaded rendering contexts yield pixel identical\n');
    printf('  output when used with the same input data.\n');
    printf('\n');

    printCommonOptions(defaultOptions);

    printf('Multithreading Options:\n');
    printf(
        '  --flush-sync            - Do occasional syncs between calls [default=%s]\n',
        [StringUtils.boolToString(defaultOptions.flushSync)]);
    printf(
        '  --thread-count=<uint>   - Number of threads of MT context   [default=%u]\n',
        [defaultOptions.threadCount]);
    printf('\n');

    printCommands();
    printFormats();
    printCompOps();
    printOpacityOps();
    printStyleIds();
    printStyleOps();

    return 0;
  }

  bool parseMTOptions(CmdLine cmdLine) {
    options.flushSync =
        cmdLine.hasArg('--flush-sync') || defaultOptions.flushSync;
    options.threadCount =
        cmdLine.valueAsUInt('--thread-count', defaultOptions.threadCount);

    return true;
  }

  int run(CmdLine cmdLine) {
    printAppInfo('Blend2D Multi-Threaded Rendering Context Tester',
        cmdLine.hasArg('--quiet'));

    if (cmdLine.hasArg('--help')) return help();

    if (!parseCommonOptions(cmdLine) || !parseMTOptions(cmdLine)) return 1;

    for (final int format in testCases.formatIds) {
      final ContextTester aTester = ContextTester(testCases, 'st');
      final ContextTester bTester = ContextTester(testCases, 'mt');

      aTester.setFlushSync(options.flushSync);
      bTester.setFlushSync(options.flushSync);

      final BLContextCreateInfo aCreateInfo = BLContextCreateInfo();
      final BLContextCreateInfo bCreateInfo = BLContextCreateInfo();

      bCreateInfo.threadCount = options.threadCount;

      if (aTester.init(options.width, options.height, format, aCreateInfo) !=
              BLResultCode.kSuccess ||
          bTester.init(options.width, options.height, format, bCreateInfo) !=
              BLResultCode.kSuccess) {
        printf('Failed to initialize rendering contexts\n');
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

        info.name = sprintf(
            '%-21s | fmt=%-7s| style+api=%-30s| comp+op=%-20s| thread-count=%u',
            [
              StringUtils.commandIdToString(commandId),
              StringUtils.formatToString(format),
              s0,
              s1,
              options.threadCount
            ]);

        info.id = sprintf('ctx-mt-%s-%s-%s-%s-%s-%s-%u', [
          StringUtils.formatToString(format),
          StringUtils.commandIdToString(commandId),
          StringUtils.styleIdToString(styleId),
          StringUtils.styleOpToString(styleOp),
          StringUtils.compOpToString(compOp),
          StringUtils.opacityOpToString(opacityOp),
          options.threadCount
        ]);

        if (!options.quiet) {
          printf('Running [%s]\n', [info.name]);
        }

        aTester.setOptions(compOp, opacityOp, styleId, styleOp);
        bTester.setOptions(compOp, opacityOp, styleId, styleOp);

        if (runMultiple(commandId, info, aTester, bTester, 0)) {
          passedCount++;
        } else {
          failedCount++;
        }
      });

      aTester.reset();
      bTester.reset();
    }

    if (failedCount != 0) {
      printf('[FAILED] %u tests out of %u failed\n',
          [failedCount, passedCount + failedCount]);
      return 1;
    } else {
      printf('[PASSED] %u tests passed\n', [passedCount]);
      return 0;
    }
  }
}

void main(List<String> args) {
  final MTTestApp app = MTTestApp();
  exitCode = app.run(CmdLine.fromMain('bl_test_context_mt', args));
}
