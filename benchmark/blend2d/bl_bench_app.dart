// Port of blend2d-testing/bench/bl_bench_app.{h,cpp} (blbench::BenchApp)
// with the Blend2D backend only (bl_bench_backend_blend2d.dart; the AGG,
// Cairo, Qt, Skia, JUCE and CoreGraphics backends are C++ libraries).
//
// Deviation: the multi-threaded Blend2D backends ("Blend2D 2T", "4T") are
// not run, the port's BLContext has no asynchronous rendering yet (with
// BLContextCreateInfo.threadCount > 0 it renders synchronously, so they
// would measure the "ST" backend again); a note is printed to stderr.
//
// Measurement aid (not in upstream): with the environment variable
// `BL_NOJIT` set the "Blend2D ST" backend renders without JIT pipelines
// (`BLContextCreateFlags.kDisableJit`, upstream's hidden `0xFFFFFFFF` CPU
// features value), so the port's and upstream's reference pipelines can be
// compared (an upstream bl_bench needs the same one-line change).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart' show Arch, Environment;
import 'package:asmjit/blend2d.dart';

import '../../test/blend2d/testing/cmdline.dart';
import '../../test/blend2d/testing/printf.dart';
import 'bl_bench_backend.dart';
import 'bl_bench_backend_blend2d.dart';
import 'images_data.dart';
import 'jsonbuilder.dart';

/// Where bl_bench prints (stdout); tests replace it.
void Function(String text) benchOutput = stdout.write;

void _printf(String fmt, [List<Object?> args = const []]) =>
    benchOutput(sprintf(fmt, args));

const int supportedBackendsMask = 1 << BackendKind.kBlend2D;

const List<String> backendKindNameTable = [
  'Blend2D',
  'AGG',
  'Cairo',
  'Qt',
  'Skia',
  'JUCE',
  'CoreGraphics'
];

const List<String> testKindNameTable = [
  'FillRectA',
  'FillRectU',
  'FillRectRot',
  'FillRoundU',
  'FillRoundRot',
  'FillTriangle',
  'FillPolyNZi10',
  'FillPolyEOi10',
  'FillPolyNZi20',
  'FillPolyEOi20',
  'FillPolyNZi40',
  'FillPolyEOi40',
  'FillButterfly',
  'FillFish',
  'FillDragon',
  'FillWorld',
  'StrokeRectA',
  'StrokeRectU',
  'StrokeRectRot',
  'StrokeRoundU',
  'StrokeRoundRot',
  'StrokeTriangle',
  'StrokePoly10',
  'StrokePoly20',
  'StrokePoly40',
  'StrokeButterfly',
  'StrokeFish',
  'StrokeDragon',
  'StrokeWorld'
];

const List<String> compOpNameTable = [
  'SrcOver',
  'SrcCopy',
  'SrcIn',
  'SrcOut',
  'SrcAtop',
  'DstOver',
  'DstCopy',
  'DstIn',
  'DstOut',
  'DstAtop',
  'Xor',
  'Clear',
  'Plus',
  'Minus',
  'Modulate',
  'Multiply',
  'Screen',
  'Overlay',
  'Darken',
  'Lighten',
  'ColorDodge',
  'ColorBurn',
  'LinearBurn',
  'LinearLight',
  'PinLight',
  'HardLight',
  'SoftLight',
  'Difference',
  'Exclusion'
];

const List<String> styleKindNameTable = [
  'Solid',
  'Linear@Pad',
  'Linear@Repeat',
  'Linear@Reflect',
  'Radial@Pad',
  'Radial@Repeat',
  'Radial@Reflect',
  'Conic',
  'Pattern_NN',
  'Pattern_BI'
];

const List<int> benchShapeSizeTable = [8, 16, 32, 64, 128, 256];

const String benchBorderStr =
    '+--------------------+-------------+---------------+----------+----------+----------+----------+----------+----------+\n';
const String benchHeaderStr =
    '|%-20s| CompOp      | Style         | 8x8      | 16x16    | 32x32    | 64x64    | 128x128  | 256x256  |\n';
const String benchDataFmtStr =
    '|%-20s| %-12s| %-14s| %-9s| %-9s| %-9s| %-9s| %-9s| %-9s|\n';

String getOsString() {
  if (Platform.isAndroid) return 'android';
  if (Platform.isLinux) return 'linux';
  if (Platform.isMacOS) return 'osx';
  if (Platform.isIOS) return 'apple';
  if (Platform.isWindows) return 'windows';
  return 'unknown';
}

String getCpuArchString() {
  switch (Environment.host().arch) {
    case Arch.x64:
      return 'x86_64';
    case Arch.x86:
      return 'x86';
    case Arch.aarch64:
      return 'aarch64';
    case Arch.arm:
      return 'aarch32';
    case Arch.riscv64:
      return 'riscv64';
    default:
      return 'unknown';
  }
}

String getFormatString(int format) {
  switch (format) {
    case BLFormat.kPRGB32:
      return 'prgb32';
    case BLFormat.kXRGB32:
      return 'xrgb32';
    case BLFormat.kA8:
      return 'a8';
    default:
      return 'unknown';
  }
}

bool strieq(String a, String b) => a.toLowerCase() == b.toLowerCase();

int searchStringList(List<String> list, String key) {
  for (int i = 0; i < list.length; i++) {
    if (strieq(list[i], key)) return i;
  }
  return 0xFFFFFFFF;
}

String spacesToUnderscores(String s) => s.replaceAll(' ', '_');

List<String> splitString(String s) {
  final List<String> arr = [];
  int i = 0;
  while (i < s.length) {
    final int end = s.indexOf(',', i);
    if (end < 0) {
      arr.add(s.substring(i));
      break;
    } else {
      arr.add(s.substring(i, end));
      i = end + 1;
    }
  }
  return arr;
}

(int, int) parseList(
    List<String> list, String inputList, String parseErrorMsg) {
  int listOp = 0;
  int parsedMask = 0;
  final List<String> parts = splitString(inputList);

  for (final String part in parts) {
    if (part.isEmpty) continue;

    String p = part;
    int partOp = 0;

    if (p[0] == '-') {
      p = p.substring(1);
      partOp = -1;
    } else {
      partOp = 1;
    }

    if (listOp == 0) {
      listOp = partOp;
    } else if (listOp != partOp) {
      _printf(
          'ERROR: %s [%s]: specify either additive or subtractive list, but not both\n',
          [parseErrorMsg, inputList]);
      return (-2, 0);
    }

    final int backendIndex = searchStringList(list, p);
    if (backendIndex == 0xFFFFFFFF) {
      _printf("ERROR: %s [%s]: couldn't recognize '%s' part\n",
          [parseErrorMsg, inputList, p]);
      return (-2, 0);
    }

    parsedMask |= 1 << backendIndex;
  }

  return (listOp, parsedMask);
}

/// `DurationFormat`.
String formatDuration(double cpms) {
  if (cpms <= 0.1) {
    return sprintf('%0.4f', [cpms]);
  } else if (cpms <= 1.0) {
    return sprintf('%0.3f', [cpms]);
  } else if (cpms < 10.0) {
    return sprintf('%0.2f', [cpms]);
  } else if (cpms < 100.0) {
    return sprintf('%0.1f', [cpms]);
  } else {
    return '${cpms.round()}';
  }
}

final class BenchApp {
  final CmdLine _cmdLine;

  // Configuration.
  int width = 512;
  int height = 600;
  int compOp = 0xFFFFFFFF;
  int sizeCount = kBenchShapeSizeCount;
  int quantity = 0;
  int repeat = 1;
  int backends = supportedBackendsMask;

  bool saveImages = false;
  bool saveOverview = false;
  bool isolated = false;
  bool deepBench = false;

  // Assets.
  final List<BLImage> _spriteData = List<BLImage>.generate(4, (_) => BLImage());
  final Map<int, List<BLImage>> _scaledSprites = {};

  BenchApp(List<String> args) : _cmdLine = CmdLine.fromMain('bl_bench', args);

  void printAppInfo() {
    final BLRuntimeBuildInfo buildInfo = BLRuntimeBuildInfo();
    blRuntimeQueryBuildInfo(buildInfo);

    _printf(
        'Blend2D Benchmarking Tool\n'
        '\n'
        'Blend2D Information:\n'
        '  Version    : %u.%u.%u\n'
        '  Build Type : %s\n'
        '  Compiled By: %s\n'
        '\n',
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

  void printOptions() {
    const List<String> noYes = ['no', 'yes'];

    _printf(
        'The following options are supported / used:\n'
        '  --width=N         [%u] Canvas width to use for rendering\n'
        '  --height=N        [%u] Canvas height to use for rendering\n'
        '  --quantity=N      [%d] Render calls per test (0 = adjust depending on test duration)\n'
        '  --size-count=N    [%u] Number of size iterations (1=8x8 -> 6=8x8..256x256)\n'
        '  --comp-op=<list>  [%s] Benchmark a specific composition operator\n'
        '  --repeat=N        [%d] Number of repeats of each test to select the best time\n'
        "  --backends=<list> [%s] Backends to use (use 'a,b' to select few, '-xxx' to disable)\n"
        '  --save-images     [%s] Save each generated image independently (use with --quantity)\n'
        '  --save-overview   [%s] Save generated images grouped by sizes  (use with --quantity)\n'
        '  --deep            [%s] More tests that use gradients and textures\n'
        '  --isolated        [%s] Use Blend2D isolated context (useful for development only)\n'
        '\n',
        [
          width,
          height,
          quantity,
          sizeCount,
          compOp == 0xFFFFFFFF ? 'all' : compOpNameTable[compOp],
          repeat,
          backends == supportedBackendsMask ? 'all' : '...',
          noYes[saveImages ? 1 : 0],
          noYes[saveOverview ? 1 : 0],
          noYes[deepBench ? 1 : 0],
          noYes[isolated ? 1 : 0]
        ]);
  }

  void printBackends() {
    _printf(
        'Backends supported (by default all supported backends are enabled by tests unless overridden):\n');
    const List<String> disabledEnabled = ['disabled', 'enabled'];

    for (int backendIndex = 0;
        backendIndex < kBackendKindCount;
        backendIndex++) {
      final int backendMask = 1 << backendIndex;

      if ((backendMask & supportedBackendsMask) != 0) {
        _printf('  - %-15s [%s]\n', [
          backendKindNameTable[backendIndex],
          disabledEnabled[(backends & backendMask) != 0 ? 1 : 0]
        ]);
      } else {
        _printf(
            '  - %-15s [unsupported]\n', [backendKindNameTable[backendIndex]]);
      }
    }

    _printf('\n');
  }

  bool parseCommandLine() {
    width = _cmdLine.valueAsUInt('--width', width);
    height = _cmdLine.valueAsUInt('--height', height);
    compOp = 0xFFFFFFFF;
    sizeCount = _cmdLine.valueAsUInt('--size-count', sizeCount);
    quantity = _cmdLine.valueAsUInt('--quantity', quantity);
    repeat = _cmdLine.valueAsUInt('--repeat', repeat);

    saveImages = _cmdLine.hasArg('--save-images');
    saveOverview = _cmdLine.hasArg('--save-overview');
    deepBench = _cmdLine.hasArg('--deep');
    isolated = _cmdLine.hasArg('--isolated');

    final String? compOpString = _cmdLine.valueOf('--comp_op', null);
    final String? backendString = _cmdLine.valueOf('--backend', null);

    if (width < 10 || width > 4096) {
      _printf('ERROR: Invalid --width=%u specified\n', [width]);
      return false;
    }

    if (height < 10 || height > 4096) {
      _printf('ERROR: Invalid --height=%u specified\n', [height]);
      return false;
    }

    if (sizeCount == 0 || sizeCount > kBenchShapeSizeCount) {
      _printf('ERROR: Invalid --size-count=%u specified\n', [sizeCount]);
      return false;
    }

    if (quantity > 100000) {
      _printf('ERROR: Invalid --quantity=%u specified\n', [quantity]);
      return false;
    }

    if (repeat <= 0 || repeat > 100) {
      _printf('ERROR: Invalid --repeat=%u specified\n', [repeat]);
      return false;
    }

    if (saveImages && quantity == 0) {
      _printf(
          'ERROR: Missing --quantity argument; it must be provided when --save-images is used\n');
      return false;
    }

    if (saveOverview && quantity == 0) {
      _printf(
          'ERROR: Missing --quantity argument; it must be provided when --save-overview is used\n');
      return false;
    }

    if (compOpString != null && compOpString != 'all') {
      compOp = searchStringList(compOpNameTable, compOpString);
      if (compOp == 0xFFFFFFFF) {
        _printf('ERROR: Invalid composition operator [%s] specified\n',
            [compOpString]);
        return false;
      }
    }

    if (backendString != null && backendString != 'all') {
      final (int op, int mask) = parseList(
          backendKindNameTable, backendString, 'Invalid --backend list');

      if (op == -2) return false;

      if (op == 1) {
        backends = mask;
      } else if (op == -1) {
        backends &= ~mask;
      }
    }

    return true;
  }

  /// `init()`: returns `null` to continue or the exit code.
  int? init() {
    if (_cmdLine.hasArg('--help')) {
      info();
      return 0;
    }

    if (!parseCommandLine()) {
      info();
      return 1;
    }

    final bool ok = readImage(_spriteData[0], '#0', resourceBabelfishPng) &&
        readImage(_spriteData[1], '#1', resourceKsplashPng) &&
        readImage(_spriteData[2], '#2', resourceKtipPng) &&
        readImage(_spriteData[3], '#3', resourceFirewallPng);
    if (!ok) {
      _printf('Failed to initialize bl_bench.\n');
      return 1;
    }
    return null;
  }

  void info() {
    printAppInfo();
    printOptions();
    printBackends();
  }

  bool readImage(BLImage image, String name, Uint8List data) {
    final BLResult result = image.readFromData(data);
    if (result != BLResultCode.kSuccess) {
      _printf("Failed to read an image '%s' used for benchmarking\n", [name]);
      return false;
    } else {
      return true;
    }
  }

  BLImage getScaledSprite(int id, int size) {
    final List<BLImage>? cached = _scaledSprites[size];
    if (cached != null) return cached[id];

    final List<BLImage> scaled =
        List<BLImage>.generate(kBenchNumSprites, (_) => BLImage());
    for (int i = 0; i < kBenchNumSprites; i++) {
      BLImage.scale(scaled[i], _spriteData[i], BLSizeI(size, size),
          BLImageScaleFilter.kBilinear);
    }
    _scaledSprites[size] = scaled;
    return scaled[id];
  }

  bool isBackendEnabled(int backendKind) =>
      (backends & (1 << backendKind)) != 0;

  bool isStyleEnabled(int style) {
    if (deepBench) return true;

    // If this is not a deep run we just select the following styles to be
    // tested:
    return style == StyleKind.kSolid ||
        style == StyleKind.kLinearPad ||
        style == StyleKind.kRadialPad ||
        style == StyleKind.kConic ||
        style == StyleKind.kPatternNN ||
        style == StyleKind.kPatternBI;
  }

  void serializeSystemInfo(JSONBuilder json) {
    final BLRuntimeSystemInfo systemInfo = BLRuntimeSystemInfo();
    blRuntimeQuerySystemInfo(systemInfo);

    json.beforeRecord().addKey('environment').openObject();
    json.beforeRecord().addKey('os').addString(getOsString());
    json.closeObject(true);

    json.beforeRecord().addKey('cpu').openObject();
    json.beforeRecord().addKey('arch').addString(getCpuArchString());
    json.beforeRecord().addKey('vendor').addString(systemInfo.cpuVendor);
    json.beforeRecord().addKey('brand').addString(systemInfo.cpuBrand);
    json.closeObject(true);
  }

  void serializeParams(JSONBuilder json, BenchParams params) {
    json.beforeRecord().addKey('screen').openObject();
    json.beforeRecord().addKey('width').addUInt(params.screenW);
    json.beforeRecord().addKey('height').addUInt(params.screenH);
    json
        .beforeRecord()
        .addKey('format')
        .addString(getFormatString(params.format));
    json.closeObject(true);
  }

  void serializeOptions(JSONBuilder json, BenchParams params) {
    json.beforeRecord().addKey('options').openObject();
    json.beforeRecord().addKey('quantity').addUInt(params.quantity);
    json.beforeRecord().addKey('sizes').openArray();
    for (int sizeIndex = 0; sizeIndex < sizeCount; sizeIndex++) {
      json.addStringf('%ux%u',
          [benchShapeSizeTable[sizeIndex], benchShapeSizeTable[sizeIndex]]);
    }
    json.closeArray();
    json.beforeRecord().addKey('repeat').addUInt(repeat);
    json.closeObject(true);
  }

  int run() {
    final BenchParams params = BenchParams();
    params.screenW = width;
    params.screenH = height;
    params.format = BLFormat.kPRGB32;
    params.strokeWidth = 2.0;

    final StringBuffer jsonContent = StringBuffer();
    final JSONBuilder json = JSONBuilder(jsonContent);

    json.openObject();

    serializeSystemInfo(json);
    serializeParams(json, params);
    serializeOptions(json, params);

    json.beforeRecord().addKey('runs').openArray();

    if (isolated) {
      final BLRuntimeSystemInfo si = BLRuntimeSystemInfo();
      blRuntimeQuerySystemInfo(si);

      // Only use features that could actually make a difference.
      const List<int> x86Features = [
        BLRuntimeCpuFeatures.kX86Sse2,
        BLRuntimeCpuFeatures.kX86Sse3,
        BLRuntimeCpuFeatures.kX86Ssse3,
        BLRuntimeCpuFeatures.kX86Sse4_1,
        BLRuntimeCpuFeatures.kX86Sse4_2,
        BLRuntimeCpuFeatures.kX86Avx,
        BLRuntimeCpuFeatures.kX86Avx2,
        BLRuntimeCpuFeatures.kX86Avx512
      ];

      for (final int feature in x86Features) {
        if ((si.cpuFeatures & feature) == feature) {
          final Backend backend = createBlend2dBackend(0, feature);
          runBackendTests(backend, params, json);
        }
      }
    } else {
      if (isBackendEnabled(BackendKind.kBlend2D)) {
        final Backend backend = createBlend2dBackend(
            0, Platform.environment.containsKey('BL_NOJIT') ? 0xFFFFFFFF : 0);
        runBackendTests(backend, params, json);

        // Upstream also runs createBlend2dBackend(2) and (4), see the
        // comment at the top of the file.
        stderr.writeln('bl_bench: "Blend2D 2T" and "Blend2D 4T" are not run '
            '(no asynchronous rendering in the port yet)');
      }
    }

    json.closeArray(true);
    json.closeObject(true);
    json.nl();

    _printf('\n');
    benchOutput(jsonContent.toString());

    return 0;
  }

  int runBackendTests(Backend backend, BenchParams params, JSONBuilder json) {
    final BLImage overviewImage = BLImage();
    final BLContext overviewCtx = BLContext();

    if (saveOverview) {
      overviewImage.create(
          1 + (width + 1) * sizeCount, height + 2, BLFormat.kXRGB32);
      overviewCtx.begin(overviewImage);
    }

    final List<double> cpms = List<double>.filled(kBenchShapeSizeCount, 0.0);
    final List<double> cpmsTotal =
        List<double>.filled(kBenchShapeSizeCount, 0.0);
    final List<String> fmt = List<String>.filled(kBenchShapeSizeCount, '');

    int compOpFirst = BLCompOp.kSrcOver;
    int compOpLast = BLCompOp.kSrcCopy;

    if (compOp != 0xFFFFFFFF) {
      compOpFirst = compOpLast = compOp;
    }

    json.beforeRecord().openObject();
    json.beforeRecord().addKey('name').addString(backend.name);
    backend.serializeInfo(json);
    json.beforeRecord().addKey('records').openArray();

    for (int op = compOpFirst; op <= compOpLast; op++) {
      params.compOp = op;
      if (!backend.supportsCompOp(params.compOp)) continue;

      for (int styleIndex = 0; styleIndex < kStyleKindCount; styleIndex++) {
        final int style = styleIndex;
        if (!isStyleEnabled(style) || !backend.supportsStyle(style)) {
          continue;
        }

        params.style = style;

        // Remove '@' from the style name if not running a deep benchmark.
        String styleString = styleKindNameTable[styleIndex];

        if (!deepBench) {
          final int idx = styleString.indexOf('@');
          if (idx >= 0) styleString = styleString.substring(0, idx);
        }

        cpmsTotal.fillRange(0, cpmsTotal.length, 0.0);

        _printf(benchBorderStr);
        _printf(benchHeaderStr, [backend.name]);
        _printf(benchBorderStr);

        for (int testIndex = 0; testIndex < kTestKindCount; testIndex++) {
          params.testKind = testIndex;

          if (saveOverview) {
            overviewCtx.fillAll(BLRgba32(0xFF000000));
            overviewCtx.strokeRect(
                BLRect(0.5, 0.5, overviewImage.width - 1.0,
                    overviewImage.height - 1.0),
                BLRgba32(0xFFFFFFFF));
          }

          for (int sizeIndex = 0; sizeIndex < sizeCount; sizeIndex++) {
            params.shapeSize = benchShapeSizeTable[sizeIndex];
            final int duration = runSingleTest(backend, params);

            cpms[sizeIndex] = params.quantity * 1000.0 / duration;
            cpmsTotal[sizeIndex] += cpms[sizeIndex];

            if (saveOverview) {
              overviewCtx.blitImage(
                  BLPointI(1 + (sizeIndex * (width + 1)), 1), backend.surface);

              overviewCtx.fillRect(
                  BLRectI(1 + (sizeIndex * (width + 1)) + width, 1, 1, height),
                  BLRgba32(0xFFFFFFFF));

              if (sizeIndex == sizeCount - 1) {
                final String fileName =
                    spacesToUnderscores(sprintf('%s-%s-%s-%s.png', [
                  backend.name,
                  testKindNameTable[params.testKind],
                  compOpNameTable[params.compOp],
                  styleString
                ]));
                overviewImage.writeToFile(fileName);
              }
            }

            if (saveImages) {
              // Save only the last two as these are easier to compare
              // visually.
              if (sizeIndex >= sizeCount - 2) {
                final String fileName =
                    spacesToUnderscores(sprintf('%s-%s-%s-%s-%c.png', [
                  backend.name,
                  testKindNameTable[params.testKind],
                  compOpNameTable[params.compOp],
                  styleString,
                  0x41 + sizeIndex
                ]));
                backend.surface.writeToFile(fileName);
              }
            }
          }

          for (int sizeIndex = 0; sizeIndex < sizeCount; sizeIndex++) {
            fmt[sizeIndex] = formatDuration(cpms[sizeIndex]);
          }

          _printf(benchDataFmtStr, [
            testKindNameTable[params.testKind],
            compOpNameTable[params.compOp],
            styleString,
            fmt[0],
            fmt[1],
            fmt[2],
            fmt[3],
            fmt[4],
            fmt[5]
          ]);

          json
              .beforeRecord()
              .openObject()
              .addKey('test')
              .addString(testKindNameTable[params.testKind])
              .comma()
              .alignTo(36)
              .addKey('compOp')
              .addString(compOpNameTable[params.compOp])
              .comma()
              .alignTo(58)
              .addKey('style')
              .addString(styleString);

          json.addKey('rcpms').openArray();
          for (int sizeIndex = 0; sizeIndex < sizeCount; sizeIndex++) {
            json.addStringNoQuotes(fmt[sizeIndex]);
          }
          json.closeArray();

          json.closeObject();
        }

        for (int sizeIndex = 0; sizeIndex < sizeCount; sizeIndex++) {
          fmt[sizeIndex] = formatDuration(cpmsTotal[sizeIndex]);
        }

        _printf(benchBorderStr);
        _printf(benchDataFmtStr, [
          'Total',
          compOpNameTable[params.compOp],
          styleString,
          fmt[0],
          fmt[1],
          fmt[2],
          fmt[3],
          fmt[4],
          fmt[5]
        ]);
        _printf(benchBorderStr);
        _printf('\n');
      }
    }

    json.closeArray(true);
    json.closeObject(true);

    if (saveOverview) overviewCtx.end();
    return 0;
  }

  int runSingleTest(Backend backend, BenchParams params) {
    const int initialQuantity = 25;
    const int minimumDurationInUs = 1000;
    const int maxRepeatIfNoImprovement = 10;

    int attempt = 0;
    int duration = 0x7FFFFFFFFFFFFFFF;
    int noImprovement = 0;

    params.quantity = quantity;

    if (quantity == 0) {
      // If quantity is zero it means to deduce it based on execution time of
      // each test.
      params.quantity = initialQuantity;
      for (;;) {
        backend.run(this, params);
        if (backend.duration >= minimumDurationInUs) {
          // Make this the first attempt to reduce the time of benchmarking.
          attempt = 1;
          duration = backend.duration;
          break;
        }

        if (backend.duration < 100) {
          params.quantity *= 10;
        } else if (backend.duration < 500) {
          params.quantity *= 3;
        } else {
          params.quantity *= 2;
        }
      }
    }

    while (attempt < repeat) {
      backend.run(this, params);

      if (duration > backend.duration) {
        duration = backend.duration;
      } else {
        noImprovement++;
      }

      if (noImprovement >= maxRepeatIfNoImprovement) break;

      attempt++;
    }

    return duration;
  }
}
