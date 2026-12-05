// Port of blend2d-testing/tests/bl_test_image_io.cpp (CodecTests::TestApp):
// decodes a file (`--file=<path>`) or decodes two files and compares their
// pixels (`--compare <path1> <path2>`). Run it from the repository root:
//
//   dart run test/blend2d/testing/bl_test_image_io.dart --help
//
// Includes the port of blend2d-testing/commons/performance_timer.h.
library;

import 'dart:io';

import 'package:asmjit/src/blend2d/core/array.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/imagecodec.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/runtime.dart';

import 'bl_test_context_utilities.dart' show printf;
import 'cmdline.dart';
import 'imagediff.dart';

/// `PerformanceTimer` (commons/performance_timer.h).
final class PerformanceTimer {
  final Stopwatch _sw = Stopwatch();

  void start() {
    _sw
      ..reset()
      ..start();
  }

  void stop() => _sw.stop();

  /// Duration in milliseconds.
  double duration() => _sw.elapsedMicroseconds / 1000.0;
}

bool _isAbsolutePath(String s) => s.isNotEmpty && s[0] == '/';

const List<(int, String)> codecFeaturesTable = [
  (BLImageCodecFeatures.kRead, 'read'),
  (BLImageCodecFeatures.kWrite, 'write'),
  (BLImageCodecFeatures.kLossless, 'lossless'),
  (BLImageCodecFeatures.kLossy, 'lossy'),
  (BLImageCodecFeatures.kMultiFrame, 'multi-frame'),
  (BLImageCodecFeatures.kIptc, 'iptc'),
  (BLImageCodecFeatures.kExif, 'exif'),
  (BLImageCodecFeatures.kXmp, 'xmp'),
];

enum TestKind { kNone, kSingleImage, kCompareImages }

final class TestOptions {
  TestKind testKind = TestKind.kNone;
  bool quiet = false;
  String? baseDir;
  String? file1;
  String? file2;
}

final class LoadedImage {
  final BLResult result;
  final double duration;
  final BLImage image;

  LoadedImage(this.result, this.duration, this.image);
}

String _boolToString(bool value) => value ? 'true' : 'false';

String _formatToString(int format) {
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

final class ImageIOTestApp {
  final TestOptions defaultOptions = makeDefaultOptions();
  TestOptions options = TestOptions();

  static TestOptions makeDefaultOptions() => TestOptions();

  int help() {
    printf('Usage:\n');
    printf('  bl_test_image_io [options] --<file|compare> [--help for help]\n');
    printf('\n');

    printf('Purpose:\n');
    printf(
        '  Verify that image codecs can decode and encode images properly.\n');
    printf('\n');

    printOptions();
    printBuiltInCodecs();

    return 0;
  }

  bool parseOptions(CmdLine cmdLine) {
    options.baseDir = cmdLine.valueOf('--base-dir', null);
    options.quiet = cmdLine.hasArg('--quiet') || defaultOptions.quiet;

    TestKind kind = TestKind.kNone;

    if (cmdLine.valueOf('--file', null) != null) {
      kind = TestKind.kSingleImage;
    } else if (cmdLine.hasArg('--compare')) {
      kind = TestKind.kCompareImages;
    }

    switch (kind) {
      case TestKind.kSingleImage:
        options.file1 = cmdLine.valueOf('--file', null);

      case TestKind.kCompareImages:
        final int index = cmdLine.findArg('--compare');

        if (index + 3 > cmdLine.count) {
          printf(
              'Failed to process command line arguments: Invalid --compare <path1> <path2> (missing arguments)\n');
          return false;
        }

        options.file1 = cmdLine.args[index + 1];
        options.file2 = cmdLine.args[index + 2];

      default:
        break;
    }

    options.testKind = kind;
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

  void printOptions() {
    printf('Options:\n');
    printf(
        '  --base-dir=<string>         - Base working directory                [default=<none>]\n');
    printf(
        '  --file=<string>             - Path to a single file to decode       [default=<none>]\n');
    printf(
        '  --compare <string> <string> - Path to two files to decode & compare [default=<none>]\n');
    printf(
        "  --quiet                     - Don't write log unless necessary      [default=%s]\n",
        [_boolToString(options.quiet)]);
    printf('\n');
  }

  void printBuiltInCodecs() {
    final BLArray<BLImageCodec> codecs = BLImageCodec.builtInCodecs();

    printf('List of image codecs:\n');

    for (int i = 0; i < codecs.size; i++) {
      final BLImageCodec codec = codecs[i];
      final int features = codec.features;
      final StringBuffer f = StringBuffer();

      for (final (int feature, String name) in codecFeaturesTable) {
        if ((features & feature) != 0) {
          if (f.isNotEmpty) f.write('|');
          f.write(name);
        }
      }

      printf('  %-4s (%-7s) - mime=%-12s files=%-22s features=%s\n', [
        codec.name.toString(),
        codec.vendor.toString(),
        codec.mimeType.toString(),
        codec.extensions.toString(),
        f.toString()
      ]);
    }
  }

  LoadedImage loadImage(String? baseDir, String fileName) {
    final StringBuffer fullPath = StringBuffer();

    if (baseDir != null && !_isAbsolutePath(fileName)) {
      fullPath.write(baseDir);
      if (fullPath.isNotEmpty && !baseDir.endsWith('/')) fullPath.write('/');
      fullPath.write(fileName);
    } else {
      fullPath.write(fileName);
    }

    final BLImage img = BLImage();
    final PerformanceTimer timer = PerformanceTimer();

    timer.start();
    final BLResult result = img.readFromFile(fullPath.toString());
    timer.stop();

    return LoadedImage(result, timer.duration(), img);
  }

  bool testSingleFile(String? baseDir, String fileName) {
    final LoadedImage i = loadImage(baseDir, fileName);

    if (i.result != BLResultCode.kSuccess) {
      printf(
          '[%s] Error loading image (result=0x%80u)\n', [fileName, i.result]);
      return false;
    }

    printf('[%s] loaded in %0.3f [ms] size=%ux%u format=%s\n', [
      fileName,
      i.duration,
      i.image.size.w,
      i.image.size.h,
      _formatToString(i.image.format)
    ]);
    return true;
  }

  bool compareFiles(String? baseDir, String fileName1, String fileName2) {
    final LoadedImage i1 = loadImage(baseDir, fileName1);
    final LoadedImage i2 = loadImage(baseDir, fileName2);

    final BLImage img1 = i1.image;
    final BLImage img2 = i2.image;

    if (i1.result != BLResultCode.kSuccess) {
      printf('[%s] Error loading first image (result=0x%80u)\n',
          [fileName1, i1.result]);
      return false;
    }

    printf('[%s] loaded in %0.3f [ms] size=%ux%u format=%s\n', [
      fileName1,
      i1.duration,
      img1.size.w,
      img1.size.h,
      _formatToString(img1.format)
    ]);

    if (i2.result != BLResultCode.kSuccess) {
      printf('[%s] Error loading second image (result=0x%80u)\n',
          [fileName2, i2.result]);
      return false;
    }

    printf('[%s] loaded in %0.3f [ms] size=%ux%u format=%s\n', [
      fileName2,
      i2.duration,
      img2.size.w,
      img2.size.h,
      _formatToString(img2.format)
    ]);

    if (img1.size != img2.size) {
      printf("Image sizes don't match!\n");
      return false;
    }

    final DiffInfo diff = diffInfo(img1, img2);
    if (diff.maxDiff == 0xFFFFFFFF) {
      if (img1.format != img2.format) {
        printf("Image formats don't match!\n");
        return false;
      } else {
        printf('Unknown error happened during image comparison!\n');
        return false;
      }
    }

    if (diff.cumulativeDiff != 0) {
      printf(
          "Images don't match:\n"
          '  MaximumDifference=%llu\n'
          '  CumulativeDifference=%llu\n',
          [diff.maxDiff, diff.cumulativeDiff]);
      return false;
    }

    printf('Images match!\n');
    return true;
  }

  int run(CmdLine cmdLine) {
    printAppInfo('Blend2D Image Codecs Tester', cmdLine.hasArg('--quiet'));

    if (cmdLine.hasArg('--help')) {
      return help();
    }

    if (!parseOptions(cmdLine)) {
      return 1;
    }

    switch (options.testKind) {
      case TestKind.kNone:
        return help();

      case TestKind.kSingleImage:
        if (!testSingleFile(options.baseDir, options.file1!)) {
          return 1;
        } else {
          return 0;
        }

      case TestKind.kCompareImages:
        if (!compareFiles(options.baseDir, options.file1!, options.file2!)) {
          return 1;
        } else {
          return 0;
        }
    }
  }
}

void main(List<String> args) {
  final ImageIOTestApp app = ImageIOTestApp();
  exitCode = app.run(CmdLine.fromMain('bl_test_image_io', args));
}
