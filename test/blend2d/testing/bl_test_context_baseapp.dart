// Port of blend2d-testing/tests/bl_test_context_baseapp.{h,cpp}
// (ContextTests::BaseTestApp, the base of bl_test_context_simple, _jit and
// _mt).
library;

import 'package:asmjit/src/blend2d/core/fontdata.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/runtime.dart';

import 'bl_test_context_utilities.dart';
import 'cmdline.dart';
import 'imagediff.dart';
import 'printf.dart';
import 'resources.dart';

/// `BaseTestApp::TestInfo`.
final class TestInfo {
  String name = '';
  String id = '';
}

/// `BaseTestApp::CaseIterator<T>`.
final class CaseIterator {
  final List<int> options;
  int index = 0;
  final int count;
  final bool randomized;
  final int randomCase;

  CaseIterator(this.options, this.randomized, this.randomCase)
      : count = randomized ? 1 : options.length;

  bool get valid => index < count;
  int get value => randomized ? randomCase : options[index];

  bool next() => ++index < count;
}

typedef RunFunc = void Function(
    int commandId, int styleId, int styleOp, int compOp, int opacityOp);

/// `BaseTestApp`.
class BaseTestApp {
  /// Default options.
  final TestOptions defaultOptions = makeDefaultOptions();

  /// Current options (inherited from default options and parsed from command
  /// line).
  TestOptions options = TestOptions();

  /// Tests cases to execute.
  final TestCases testCases = TestCases();

  /// Font data to use during text rendering tests.
  final BLFontData fontData = BLFontData();

  /// Statistics from run_multiple().
  int mismatchCount = 0;

  static TestOptions makeDefaultOptions() {
    final TestOptions opt = TestOptions();
    opt.width = 513;
    opt.height = 513;
    opt.format = BLFormat.kPRGB32;
    opt.count = 1000;
    opt.threadCount = 0;
    opt.seed = 1;
    opt.styleId = StyleId.kRandom;
    opt.compOp = CompOp.kRandom;
    opt.opacityOp = OpacityOp.kRandom;
    opt.command = CommandId.kAll;
    opt.font = 'built-in';
    opt.fontSize = 20;
    opt.faceIndex = 0;
    opt.quiet = false;
    opt.flushSync = false;
    opt.storeImages = false;
    return opt;
  }

  void dispatchRuns(RunFunc run) {
    for (final int commandId in testCases.commandIds) {
      final CaseIterator styleIdIterator = CaseIterator(
          testCases.styleIds, isRandomStyle(options.styleId), options.styleId);
      do {
        final CaseIterator styleOpIterator = CaseIterator(testCases.styleOps,
            options.styleOp == StyleOp.kRandom, StyleOp.kRandom);
        do {
          final CaseIterator compOpIterator = CaseIterator(testCases.compOps,
              options.compOp == CompOp.kRandom, CompOp.kRandom);
          do {
            final CaseIterator opacityOpIterator = CaseIterator(
                testCases.opacityOps,
                options.opacityOp == OpacityOp.kRandom,
                OpacityOp.kRandom);
            do {
              run(commandId, styleIdIterator.value, styleOpIterator.value,
                  compOpIterator.value, opacityOpIterator.value);
            } while (opacityOpIterator.next());
          } while (compOpIterator.next());
        } while (styleOpIterator.next());
      } while (styleIdIterator.next());
    }
  }

  bool parseCommonOptions(CmdLine cmdLine) {
    options.width = cmdLine.valueAsUInt('--width', defaultOptions.width);
    options.height = cmdLine.valueAsUInt('--height', defaultOptions.height);
    options.count = cmdLine.valueAsUInt('--count', defaultOptions.count);
    options.seed = cmdLine.valueAsUInt('--seed', defaultOptions.seed);
    options.styleId = StringUtils.parseStyleId(cmdLine.valueOf(
        '--style', StringUtils.styleIdToString(defaultOptions.styleId))!);
    options.styleOp = StringUtils.parseStyleOp(cmdLine.valueOf(
        '--style-op', StringUtils.styleOpToString(defaultOptions.styleOp))!);
    options.compOp = StringUtils.parseCompOp(cmdLine.valueOf(
        '--comp-op', StringUtils.compOpToString(defaultOptions.compOp))!);
    options.opacityOp = StringUtils.parseOpacityOp(cmdLine.valueOf(
        '--opacity-op',
        StringUtils.opacityOpToString(defaultOptions.opacityOp))!);
    options.command = StringUtils.parseCommandId(cmdLine.valueOf(
        '--command', StringUtils.commandIdToString(defaultOptions.command))!);
    options.font = cmdLine.valueOf('--font', 'built-in');
    options.fontSize =
        cmdLine.valueAsUInt('--font-size', defaultOptions.fontSize);
    options.faceIndex =
        cmdLine.valueAsUInt('--face-index', defaultOptions.faceIndex);
    options.quiet = cmdLine.hasArg('--quiet') || defaultOptions.quiet;
    options.storeImages =
        cmdLine.hasArg('--store') || defaultOptions.storeImages;

    final String formatString = cmdLine.valueOf('--format', 'all')!;
    options.format = StringUtils.parseFormat(formatString);

    bool formatValid = options.format != BLFormat.kNone;

    if (!formatValid && StringUtils.strieq(formatString, 'all')) {
      formatValid = true;
    }

    if (!formatValid ||
        options.command == CommandId.kUnknown ||
        options.styleId == StyleId.kUnknown ||
        options.compOp == CompOp.kUnknown ||
        options.opacityOp == OpacityOp.kUnknown) {
      printf('Failed to process command line arguments:\n');

      if (!formatValid) {
        printf(
            "  Unknown format '%s' - please use --help to list all available pixel formats\n",
            [cmdLine.valueOf('--format', '')]);
      }

      if (options.compOp == CompOp.kUnknown) {
        printf(
            "  Unknown comp_op '%s' - please use --help to list all available operators\n",
            [cmdLine.valueOf('--comp-op', '')]);
      }

      if (options.opacityOp == OpacityOp.kUnknown) {
        printf(
            "  Unknown opacity_op '%s' - please use --help to list all available options\n",
            [cmdLine.valueOf('--opacity-op', '')]);
      }

      if (options.styleId == StyleId.kUnknown) {
        printf(
            "  Unknown style '%s' - please use --help to list all available styles\n",
            [cmdLine.valueOf('--style', '')]);
      }

      if (options.styleOp == StyleOp.kUnknown) {
        printf(
            "  Unknown style-op '%s' - please use --help to list all available style options\n",
            [cmdLine.valueOf('--style-op', '')]);
      }

      if (options.command == CommandId.kUnknown) {
        printf(
            "  Unknown command '%s' - please use --help to list all available commands\n",
            [cmdLine.valueOf('--command', '')]);
      }

      return false;
    }

    if (StringUtils.strieq(options.font!, 'built-in')) {
      final BLResult result =
          fontData.createFromData(resourceAbeezeeRegularTtf());

      if (result != BLResultCode.kSuccess) {
        printf('Failed to load built-in font (result=0x%08X)\n', [result]);
        return false;
      }
    } else {
      final BLResult result = fontData.createFromFile(options.font!);
      if (result != BLResultCode.kSuccess) {
        printf(
            'Failed to load font %s (result=0x%08X)\n', [options.font, result]);
        return false;
      }
    }

    // Add all choices into the lists that are iterated during testing.
    if (options.format == BLFormat.kNone) {
      testCases.formatIds.add(BLFormat.kPRGB32);
      testCases.formatIds.add(BLFormat.kA8);
    } else {
      testCases.formatIds.add(options.format);
    }

    if (options.command == CommandId.kAll) {
      for (int i = 0; i < CommandId.kAll; i++) {
        testCases.commandIds.add(i);
      }
    } else {
      testCases.commandIds.add(options.command);
    }

    if (options.styleId >= StyleId.kRandom) {
      if (options.styleId == StyleId.kRandomStable ||
          options.styleId == StyleId.kAllStable) {
        testCases.styleIds.add(StyleId.kSolid);
        testCases.styleIds.add(StyleId.kSolidOpaque);
        testCases.styleIds.add(StyleId.kGradientLinear);
        testCases.styleIds.add(StyleId.kGradientLinearDither);
        testCases.styleIds.add(StyleId.kPatternAligned);
        testCases.styleIds.add(StyleId.kPatternFx);
        testCases.styleIds.add(StyleId.kPatternFy);
        testCases.styleIds.add(StyleId.kPatternFxFy);
        testCases.styleIds.add(StyleId.kPatternAffineNearest);
        testCases.styleIds.add(StyleId.kPatternAffineBilinear);
      } else if (options.styleId == StyleId.kRandomUnstable ||
          options.styleId == StyleId.kAllUnstable) {
        testCases.styleIds.add(StyleId.kGradientRadial);
        testCases.styleIds.add(StyleId.kGradientRadialDither);
        testCases.styleIds.add(StyleId.kGradientConic);
        testCases.styleIds.add(StyleId.kGradientConicDither);
      } else {
        for (int i = 0; i < StyleId.kRandom; i++) {
          testCases.styleIds.add(i);
        }
      }
    } else {
      testCases.styleIds.add(options.styleId);
    }

    if (options.styleOp >= StyleOp.kRandom) {
      for (int i = 0; i < StyleOp.kRandom; i++) {
        testCases.styleOps.add(i);
      }
    } else {
      testCases.styleOps.add(options.styleOp);
    }

    if (options.compOp >= CompOp.kRandom) {
      for (int i = 0; i < CompOp.kRandom; i++) {
        testCases.compOps.add(i);
      }
    } else {
      testCases.compOps.add(options.compOp);
    }

    if (options.opacityOp >= OpacityOp.kRandom) {
      for (int i = 0; i < OpacityOp.kRandom; i++) {
        testCases.opacityOps.add(i);
      }
    } else {
      testCases.opacityOps.add(options.opacityOp);
    }

    return true;
  }

  void printAppInfo(String title, bool quiet) {
    printf('%s [use --help for command line options]\n', [title]);

    if (!quiet) {
      final BLRuntimeBuildInfo buildInfo = BLRuntimeBuildInfo();
      blRuntimeQueryBuildInfo(buildInfo);
      printf(
          '  Version    : %u.%u.%u\n'
          '  Build Type : %s\n'
          '  Compiled By: %s\n\n',
          [
            buildInfo.majorVersion,
            buildInfo.minorVersion,
            buildInfo.patchVersion,
            buildInfo.buildType == BLRuntimeBuildType.kDebug
                ? 'Debug'
                : 'Release',
            buildInfo.compilerInfo
          ]);
    }
  }

  void printCommonOptions(TestOptions testOptions) {
    printf('Common test options:\n');
    printf(
        '  --width=<uint>          - Image width                       [default=%u]\n',
        [testOptions.width]);
    printf(
        '  --height=<uint>         - Image height                      [default=%u]\n',
        [testOptions.height]);
    printf(
        '  --format=<string>       - Image pixel format                [default=%s]\n',
        [StringUtils.formatToString(testOptions.format)]);
    printf(
        '  --count=<uint>          - Count of render commands          [default=%u]\n',
        [testOptions.count]);
    printf(
        '  --seed=<uint>           - Random number generator seed      [default=%u]\n',
        [testOptions.seed]);
    printf(
        '  --style=<string>        - Style to render commands with     [default=%s]\n',
        [StringUtils.styleIdToString(testOptions.styleId)]);
    printf(
        '  --style-op=<string>     - Configure how to use styles       [default=%s]\n',
        [StringUtils.styleOpToString(testOptions.styleOp)]);
    printf(
        '  --comp-op=<string>      - Composition operator              [default=%s]\n',
        [StringUtils.compOpToString(testOptions.compOp)]);
    printf(
        '  --opacity-op=<string>   - Opacity option                    [default=%s]\n',
        [StringUtils.opacityOpToString(testOptions.opacityOp)]);
    printf(
        '  --command=<string>      - Specify which command to run      [default=%s]\n',
        [StringUtils.commandIdToString(testOptions.command)]);
    printf(
        '  --font=<string>         - Specify which font to use         [default=%s]\n',
        [testOptions.font]);
    printf(
        '  --font-size=<uint>      - Font size                         [default=%u]\n',
        [testOptions.fontSize]);
    printf(
        '  --face-index=<uint>     - Face index of a font collection   [default=%u]\n',
        [testOptions.faceIndex]);
    printf(
        '  --store                 - Write resulting images to files   [default=%s]\n',
        [StringUtils.boolToString(testOptions.storeImages)]);
    printf(
        "  --quiet                 - Don't write log unless necessary  [default=%s]\n",
        [StringUtils.boolToString(testOptions.quiet)]);
    printf('\n');
  }

  void printFormats() {
    printf('List of pixel formats:\n');
    printf('  %-23s - Premultiplied 32-bit ARGB\n',
        [StringUtils.formatToString(BLFormat.kPRGB32)]);
    printf('  %-23s - 32-bit RGB (1 byte unused)\n',
        [StringUtils.formatToString(BLFormat.kXRGB32)]);
    printf('  %-23s - 8-bit alpha-only format\n',
        [StringUtils.formatToString(BLFormat.kA8)]);
    printf('\n');
  }

  void printCompOps() {
    printf('List of composition operators:\n');
    printf('  %-23s - Source over\n',
        [StringUtils.compOpToString(CompOp.kSrcOver)]);
    printf('  %-23s - Source copy\n',
        [StringUtils.compOpToString(CompOp.kSrcCopy)]);
    printf('  %-23s - Random operator for every call\n',
        [StringUtils.compOpToString(CompOp.kRandom)]);
    printf('  %-23s - Tests all separately\n',
        [StringUtils.compOpToString(CompOp.kAll)]);
    printf('\n');
  }

  void printOpacityOps() {
    printf('List of opacity options:\n');
    printf('  %-23s - Opacity is set to fully opaque (1)\n',
        [StringUtils.opacityOpToString(OpacityOp.kOpaque)]);
    printf('  %-23s - Opacity is semi-transparent (0..1)\n',
        [StringUtils.opacityOpToString(OpacityOp.kSemi)]);
    printf('  %-23s - Opacity is always zero (fully transparent)\n',
        [StringUtils.opacityOpToString(OpacityOp.kTransparent)]);
    printf('  %-23s - Random opacity for every call\n',
        [StringUtils.opacityOpToString(OpacityOp.kRandom)]);
    printf('  %-23s - Tests all opacity options separately\n',
        [StringUtils.opacityOpToString(OpacityOp.kAll)]);
    printf('\n');
  }

  void printStyleIds() {
    const List<(int, String)> styles = [
      (StyleId.kSolid, 'Solid color'),
      (StyleId.kGradientLinear, 'Linear gradient'),
      (StyleId.kGradientLinearDither, 'Linear gradient (dithered)'),
      (StyleId.kGradientRadial, 'Radial gradient'),
      (StyleId.kGradientRadialDither, 'Radial gradient (dithered)'),
      (StyleId.kGradientConic, 'Conic gradient'),
      (StyleId.kGradientConicDither, 'Conic gradient (dithered)'),
      (
        StyleId.kPatternAligned,
        'Pattern with aligned translation (no scaling)'
      ),
      (StyleId.kPatternFx, 'Pattern with fractional x translation'),
      (StyleId.kPatternFy, 'Pattern with fractional y translation'),
      (StyleId.kPatternFxFy, 'Pattern with fractional x and y translation'),
      (
        StyleId.kPatternAffineNearest,
        'Pattern with affine transformation (nearest)'
      ),
      (
        StyleId.kPatternAffineBilinear,
        'Pattern with affine transformation (bilinear)'
      ),
      (StyleId.kRandom, 'Random style for every render call'),
      (
        StyleId.kRandomStable,
        "Like 'random', but only styles that never require --max-diff"
      ),
      (
        StyleId.kRandomUnstable,
        "Like 'random', but only styles that could require --max-diff"
      ),
      (StyleId.kAll, 'Test all styles separately'),
      (
        StyleId.kAllStable,
        "Like 'all', but only styles that never require --max-diff"
      ),
      (
        StyleId.kAllUnstable,
        "Like 'all', but only styles that could require --max-diff"
      ),
    ];

    printf('List of styles:\n');
    for (final (int id, String text) in styles) {
      printf('  %-23s - %s\n', [StringUtils.styleIdToString(id), text]);
    }
    printf('\n');
  }

  void printStyleOps() {
    printf('List of style options:\n');
    printf('  %-23s - Pass styles directly to render calls\n',
        [StringUtils.styleOpToString(StyleOp.kExplicit)]);
    printf('  %-23s - Use set_fill_style() and set_stroke_style()\n',
        [StringUtils.styleOpToString(StyleOp.kImplicit)]);
    printf('  %-23s - Random style option for every render call\n',
        [StringUtils.styleOpToString(StyleOp.kRandom)]);
    printf('  %-23s - Test all style options separately\n',
        [StringUtils.styleOpToString(StyleOp.kAll)]);
    printf('\n');
  }

  void printCommands() {
    const List<(int, String)> commands = [
      (CommandId.kFillRectI, 'Fills aligned rectangles (int coordinates)'),
      (CommandId.kFillRectD, 'Fills unaligned rectangles (float coordinates)'),
      (
        CommandId.kFillMultipleRects,
        'Fills multiple rectangles (float coordinates)'
      ),
      (CommandId.kFillRound, 'Fills rounded rectangles'),
      (CommandId.kFillTriangle, 'Fills triangles'),
      (CommandId.kFillPathQuad, 'Fills a path having quadratic curves'),
      (CommandId.kFillPathCubic, 'Fills a path having cubic curves'),
      (CommandId.kFillText, 'Fills text runs'),
      (CommandId.kStrokeRectI, 'Strokes aligned rectangles (int coordinates)'),
      (
        CommandId.kStrokeRectD,
        'Strokes unaligned rectangles (float coordinates)'
      ),
      (
        CommandId.kStrokeMultipleRects,
        'Strokes multiple rectangles (float coordinates)'
      ),
      (CommandId.kStrokeRound, 'Strokes rounded rectangles'),
      (CommandId.kStrokeTriangle, 'Strokes triangles'),
      (CommandId.kStrokePathQuad, 'Strokes a path having quadratic curves'),
      (CommandId.kStrokePathCubic, 'Strokes a path having cubic curves'),
      (CommandId.kStrokeText, 'Strokes text runs'),
      (CommandId.kAll, 'Test all commands separately'),
    ];

    printf('List of commands:\n');
    for (final (int id, String text) in commands) {
      printf('  %-23s - %s\n', [StringUtils.commandIdToString(id), text]);
    }
    printf('\n');
  }

  bool runMultiple(int commandId, TestInfo info, ContextTester aTester,
      ContextTester bTester, int maxDiff) {
    aTester.clear();
    aTester.seed(options.seed);
    aTester.render(commandId, options.count, options);

    bTester.clear();
    bTester.seed(options.seed);
    bTester.render(commandId, options.count, options);

    if (!checkOutput(info.id, aTester, bTester, maxDiff)) {
      findProblem(commandId, info, aTester, bTester, maxDiff);
      return false;
    }

    return true;
  }

  void findProblem(int commandId, TestInfo info, ContextTester aTester,
      ContextTester bTester, int maxDiff) {
    // Do a binary search to find exactly the failing command.
    int base = 0;
    int size = options.count;

    if (options.quiet) {
      // Print the test name so we will know which test actually failed. This
      // is important especially on CI where we want to use quiet mode by
      // default.
      printf('Testing [%s]\n', [info.name]);
    }

    printf('  Bisecting to match the problematic command...\n');

    for (int half = size ~/ 2; half != 0; half = size ~/ 2) {
      final int middle = base + half;
      size -= half;

      printf('  Verifying range [%zu %zu)\n', [base, base + size]);

      aTester.clear();
      bTester.clear();

      aTester.seed(options.seed);
      bTester.seed(options.seed);

      aTester.render(commandId, base + size, options);
      bTester.render(commandId, base + size, options);

      checkOutput(info.id, aTester, bTester, maxDiff);

      if (diffInfo(aTester.image, bTester.image).maxDiff <= maxDiff) {
        base = middle;
      }
    }

    printf('  Mismatch command index: %zu\n', [base]);

    aTester.clear();
    bTester.clear();

    aTester.seed(options.seed);
    bTester.seed(options.seed);

    if (base != 0) {
      aTester.render(commandId, base - 1, options);
      bTester.render(commandId, base - 1, options);
    }

    aTester.render(commandId, 1, options);
    bTester.render(commandId, 1, options);

    checkOutput(info.id, aTester, bTester, maxDiff);
  }

  bool checkOutput(String testId, ContextTester aTester, ContextTester bTester,
      int maxDiff) {
    final BLImage aImage = aTester.image;
    final BLImage bImage = bTester.image;

    final DiffInfo info = diffInfo(aImage, bImage);
    if (info.maxDiff <= maxDiff) return true;

    mismatchCount++;

    final String imageName = sprintf('%s-bug-%05llu', [testId, mismatchCount]);
    printf('  Mismatch: %s (max_diff=%u cumulative=%llu)\n',
        [imageName, info.maxDiff, info.cumulativeDiff]);

    if (options.storeImages) {
      final BLImage d = diffImage(aImage, bImage);
      storeImage(d, imageName, 'diff');
      storeImage(aImage, imageName, aTester.prefix);
      storeImage(bImage, imageName, bTester.prefix);
    }

    return false;
  }

  void storeImage(BLImage image, String name, [String? suffix]) {
    final String s =
        suffix != null ? sprintf('%s-%s.png', [name, suffix]) : '$name.png';

    if (!options.quiet) printf('  Storing %s\n', [s]);

    image.writeToFile(s);
  }
}
