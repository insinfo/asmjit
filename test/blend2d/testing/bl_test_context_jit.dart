// Port of blend2d-testing/tests/bl_test_context_jit.cpp
// (ContextTests::JITTestApp): renders the same random commands with the
// reference pipelines (BL_CONTEXT_CREATE_FLAG_DISABLE_JIT) and with JIT
// pipelines and compares the images. Run it from the repository root:
//
//   dart run test/blend2d/testing/bl_test_context_jit.dart --help
//
// `BL_JIT_ARCH_X86` / `BL_JIT_ARCH_A64` are the host architecture of the
// Dart VM. On hosts where the port has no JIT pipelines (32-bit, arm32,
// riscv64) the "JIT" context falls back to the reference pipelines, like an
// upstream build without JIT support.
//
// [JITTestApp.onCompared] is a hook of the port (not upstream): tests use it
// to check each pair of images (test/blend2d/context_jit_test.dart).
library;

import 'dart:io';

import 'package:asmjit/asmjit.dart' show Arch, Environment;
import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/runtime.dart';

import 'bl_test_context_baseapp.dart';
import 'bl_test_context_utilities.dart';
import 'cmdline.dart';
import 'printf.dart';

bool get _jitArchX86 {
  final Arch arch = Environment.host().arch;
  return arch == Arch.x64 || arch == Arch.x86;
}

bool get _jitArchA64 => Environment.host().arch == Arch.aarch64;

final class JITTestApp extends BaseTestApp {
  String _cpuFeaturesString = '';

  bool iterateAllJitFeatures = false;
  int selectedCpuFeatures = 0;
  int maximumPixelDifference = 0xFFFFFFFF;

  int failedCount = 0;
  int passedCount = 0;

  /// Called after each run with the run's id (`info.id`), both testers and
  /// the maximum difference the run allows.
  void Function(
          String id, ContextTester aTester, ContextTester bTester, int maxDiff)?
      onCompared;

  int help() {
    printf('Usage:\n');
    printf('  bl_test_context_jit [options] [--help for help]\n');
    printf('\n');

    printf('Purpose:\n');
    printf(
        '  JIT rendering context tester is designed to verify whether JIT-compiled\n');
    printf(
        '  pipelines and reference pipelines yield pixel identical output when used\n');
    printf(
        '  with the same input data. In addition, JIT rendering context tester verifies\n');
    printf(
        '  whether all JIT compiled pipelines used by tests are actually compiled\n');
    printf('  successfully.\n');
    printf('\n');
    printf(
        "  Blend2D's JIT compiler provides optimizations for various SIMD levels of the\n");
    printf(
        '  supported architectures. For example X86 SIMD level could vary from SSE2 to\n');
    printf(
        '  AVX-512+VBMI. The purpose of the tester is not just testing a single SIMD\n');
    printf(
        '  level, but to offer to possibly testing ALL of them via command line options.\n');
    printf('\n');
    printf('Remarks:\n');
    printf(
        '  Blend2D tries to use FMA when available, which means that rendering\n');
    printf(
        '  styles that rely on floating point can end up different thanks to\n');
    printf(
        '  rounding (FMA operation rounds only once, mul+add twice). Tests are\n');
    printf(
        "  written in a way to make the difference minimal, but it's still there.\n");
    printf('\n');
    printf(
        '  To counter it, use --max-diff=2 when testing the rendering of radial\n');
    printf(
        "  and conical gradients. Other styles don't use floating point calculations\n");
    printf('  during fetching so they must yield identical results.\n');
    printf('\n');

    printCommonOptions(defaultOptions);

    printf('JIT options:\n');
    printf(
        '  --max-diff=<value>      - Maximum pixel difference allowed  [default=auto]\n');
    printf(
        '  --simd-level=<name>     - SIMD level                        [default=all]\n');
    printf('\n');

    if (_jitArchX86) {
      printf('JIT SIMD levels (X86 and X86_64):\n');
      printf(
          '  sse2                    - Enables SSE2      (x86 baseline)  [128-bit SIMD]\n');
      printf(
          '  sse3                    - Enables SSE3      (if available)  [128-bit SIMD]\n');
      printf(
          '  ssse3                   - Enables SSSE3     (if available)  [128-bit SIMD]\n');
      printf(
          '  sse4.1                  - Enables SSE4.1    (if available)  [128-bit SIMD]\n');
      printf(
          '  sse4.2                  - Enables SSE4.2    (if available)  [128-bit SIMD]\n');
      printf(
          '  avx                     - Enables AVX       (if available)  [128-bit SIMD]\n');
      printf(
          '  avx2                    - Enables AVX2      (if available)  [256-bit SIMD]\n');
      printf(
          '  avx512                  - Enables AVX512    (F|CD|BW|DQ|VL) [512-bit SIMD]\n');
    } else if (_jitArchA64) {
      printf('JIT SIMD levels (AArch64):\n');
      printf(
          '  asimd                   - Enables ASIMD     (a64 baseline)  [128-bit SIMD]\n');
    } else {
      printf('JIT SIMD levels (unknown architecture!):\n');
    }
    printf(
        '  native                  - Use a native SIMD level as detected by Blend2D\n');
    printf('  all                     - Executes all available SIMD levels\n');
    printf('\n');

    printCommands();
    printFormats();
    printCompOps();
    printOpacityOps();
    printStyleIds();
    printStyleOps();

    return 0;
  }

  void resetCounters() {
    mismatchCount = 0;
  }

  bool parseJitOptions(CmdLine cmdLine) {
    final String maxDiffValue = cmdLine.valueOf('--max-diff', 'auto')!;
    if (maxDiffValue == 'auto') {
      maximumPixelDifference = 0xFFFFFFFF;
    } else {
      maximumPixelDifference = cmdLine.valueAsUInt('--max-diff', 0);
    }

    final String? simdLevel = cmdLine.valueOf('--simd-level', 'all');
    if (simdLevel != null) {
      const Map<String, int> x86Levels = {
        'sse2': BLRuntimeCpuFeatures.kX86Sse2,
        'sse3': BLRuntimeCpuFeatures.kX86Sse3,
        'ssse3': BLRuntimeCpuFeatures.kX86Ssse3,
        'sse4.1': BLRuntimeCpuFeatures.kX86Sse4_1,
        'sse4.2': BLRuntimeCpuFeatures.kX86Sse4_2,
        'avx': BLRuntimeCpuFeatures.kX86Avx,
        'avx2': BLRuntimeCpuFeatures.kX86Avx2,
        'avx512': BLRuntimeCpuFeatures.kX86Avx512,
      };

      if (StringUtils.strieq(simdLevel, 'native')) {
        // Nothing to do if configured to auto-detect.
      } else if (StringUtils.strieq(simdLevel, 'all')) {
        iterateAllJitFeatures = true;
      } else if (_jitArchX86 &&
          x86Levels.keys.any((k) => StringUtils.strieq(simdLevel, k))) {
        selectedCpuFeatures = x86Levels.entries
            .firstWhere((e) => StringUtils.strieq(simdLevel, e.key))
            .value;
      } else if (_jitArchA64 && simdLevel == 'asimd') {
        // Currently the default...
      } else {
        printf('Failed to process command line arguments:\n');
        printf(
            "  Unknown simd-level '%s' - please use --help to list all available simd levels\n",
            [simdLevel]);
        return false;
      }
    }

    return true;
  }

  void stringifyFeatureId(int cpuFeatures) {
    if (cpuFeatures != 0) {
      _cpuFeaturesString = StringUtils.cpuX86FeatureToString(cpuFeatures);
    } else {
      _cpuFeaturesString = 'native';
    }
  }

  bool runWithFeatures(int format, int cpuFeatures) {
    resetCounters();
    stringifyFeatureId(cpuFeatures);

    final ContextTester aTester = ContextTester(testCases, 'ref');
    final ContextTester bTester = ContextTester(testCases, 'jit');

    aTester.setFontData(fontData);
    bTester.setFontData(fontData);

    aTester.setFlushSync(options.flushSync);
    bTester.setFlushSync(options.flushSync);

    final BLContextCreateInfo aCreateInfo = BLContextCreateInfo();
    final BLContextCreateInfo bCreateInfo = BLContextCreateInfo();

    aCreateInfo.flags = BLContextCreateFlags.kDisableJit;

    if (cpuFeatures != 0) {
      bCreateInfo.flags = BLContextCreateFlags.kIsolatedJitRuntime |
          BLContextCreateFlags.kOverrideCpuFeatures;
      bCreateInfo.cpuFeatures = cpuFeatures;
    }

    if (aTester.init(options.width, options.height, format, aCreateInfo) !=
            BLResultCode.kSuccess ||
        bTester.init(options.width, options.height, format, bCreateInfo) !=
            BLResultCode.kSuccess) {
      printf('Failed to initialize rendering contexts\n');
      // Upstream returns `1` from a function returning `bool`.
      return true;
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
          '%-21s | fmt=%-7s| style+api=%-30s| comp+op=%-20s| simd-level=%-9s', [
        StringUtils.commandIdToString(commandId),
        StringUtils.formatToString(format),
        s0,
        s1,
        _cpuFeaturesString
      ]);

      info.id = sprintf('ctx-jit-%s-%s-%s-%s-%s-%s-%s', [
        StringUtils.formatToString(format),
        StringUtils.commandIdToString(commandId),
        StringUtils.styleIdToString(styleId),
        StringUtils.styleOpToString(styleOp),
        StringUtils.compOpToString(compOp),
        StringUtils.opacityOpToString(opacityOp),
        _cpuFeaturesString
      ]);

      if (!options.quiet) {
        printf('Running [%s]\n', [info.name]);
      }

      aTester.setOptions(compOp, opacityOp, styleId, styleOp);
      bTester.setOptions(compOp, opacityOp, styleId, styleOp);

      int adjustedMaxDiff = maximumPixelDifference;
      if (adjustedMaxDiff == 0xFFFFFFFF) {
        adjustedMaxDiff = maximumPixelDifferenceOf(styleId);
      }

      if (runMultiple(commandId, info, aTester, bTester, adjustedMaxDiff)) {
        passedCount++;
      } else {
        failedCount++;
      }

      onCompared?.call(info.id, aTester, bTester, adjustedMaxDiff);
    });

    aTester.reset();
    bTester.reset();

    if (mismatchCount != 0) {
      printf('Found %llu mismatches!\n\n', [mismatchCount]);
    } else if (!options.quiet) {
      printf('\n');
    }

    return mismatchCount == 0;
  }

  int run(CmdLine cmdLine) {
    printAppInfo(
        'Blend2D JIT Rendering Context Tester', cmdLine.hasArg('--quiet'));

    if (cmdLine.hasArg('--help')) return help();

    if (!parseCommonOptions(cmdLine) || !parseJitOptions(cmdLine)) return 1;

    if (iterateAllJitFeatures) {
      if (_jitArchX86) {
        const List<int> x86FeaturesList = [
          BLRuntimeCpuFeatures.kX86Sse2,
          BLRuntimeCpuFeatures.kX86Sse3,
          BLRuntimeCpuFeatures.kX86Ssse3,
          BLRuntimeCpuFeatures.kX86Sse4_1,
          BLRuntimeCpuFeatures.kX86Sse4_2,
          BLRuntimeCpuFeatures.kX86Avx,
          BLRuntimeCpuFeatures.kX86Avx2,
          BLRuntimeCpuFeatures.kX86Avx512
        ];

        final BLRuntimeSystemInfo systemInfo = BLRuntimeSystemInfo();
        blRuntimeQuerySystemInfo(systemInfo);

        for (final int feature in x86FeaturesList) {
          if ((systemInfo.cpuFeatures & feature) == 0) break;

          if (options.quiet) {
            stringifyFeatureId(feature);
            printf('Testing [%s] (quiet mode)\n', [_cpuFeaturesString]);
          }

          for (final int format in testCases.formatIds) {
            runWithFeatures(format, feature);
          }
        }
      }

      // Now run with all features if everything above has passed.
      for (final int format in testCases.formatIds) {
        runWithFeatures(format, 0);
      }
    } else {
      for (final int format in testCases.formatIds) {
        runWithFeatures(format, selectedCpuFeatures);
      }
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
  final JITTestApp app = JITTestApp();
  exitCode = app.run(CmdLine.fromMain('bl_test_context_jit', args));
}
