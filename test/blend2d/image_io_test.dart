// bl_test_image_io (test/blend2d/testing/bl_test_image_io.dart, port of
// blend2d-testing/tests/bl_test_image_io.cpp) against upstream's tester
// (test/data/blend2d_image_io.txt, recorded by
// tool/upstream_blend2d/image_io_dump.cpp):
//
// - [makeFiles] re-encodes Leaves.jpeg (example/blend2d/resources/) as
//   PNG/BMP/QOI and makes a few variants exactly like the dump's
//   `make_files()`; the files must be byte-identical to upstream's;
// - every command line of the dump runs the ported tester "in" that
//   directory (testing/workdir.dart)
//   and must print what upstream's tester printed (load times aside) and
//   return the same exit code.
import 'dart:io';

import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:test/test.dart';

import 'testing/bl_test_context_utilities.dart' show testOutput;
import 'testing/bl_test_image_io.dart';
import 'testing/cmdline.dart';
import 'testing/context_tester_data.dart' show fnv1a64, hex64;
import 'testing/workdir.dart';

void _check(BLResult r, String what) {
  if (r != BLResultCode.kSuccess) {
    throw StateError('$what failed: 0x${r.toRadixString(16)}');
  }
}

/// `make_files()` of image_io_dump.cpp, in the working directory.
void makeFiles() {
  final BLImage leaves = BLImage();
  _check(leaves.readFromFile('Leaves.jpeg'), 'read Leaves.jpeg');
  _check(leaves.writeToFile('leaves.png'), 'write leaves.png');
  _check(leaves.writeToFile('leaves.bmp'), 'write leaves.bmp');
  _check(leaves.writeToFile('leaves.qoi'), 'write leaves.qoi');

  final BLContextCreateInfo cci =
      BLContextCreateInfo(flags: BLContextCreateFlags.kDisableJit);

  final BLImage modified = BLImage();
  _check(modified.assignDeep(leaves), 'assign_deep');
  {
    final BLContext ctx = BLContext.forImage(modified, cci);
    ctx.fillRect(BLRect(100, 100, 50, 50), BLRgba32(0x80FF0000));
    ctx.end();
  }
  _check(modified.writeToFile('leaves_mod.png'), 'write leaves_mod.png');

  final BLImage a8 =
      BLImage.withSize(leaves.width, leaves.height, BLFormat.kA8);
  {
    final BLContext ctx = BLContext.forImage(a8, cci);
    ctx.clearAll();
    ctx.fillCircle(BLCircle(100, 100, 80), BLRgba32(0xFFFFFFFF));
    ctx.end();
  }
  _check(a8.writeToFile('leaves_a8.png'), 'write leaves_a8.png');

  final BLImage xrgb = BLImage();
  _check(xrgb.assignDeep(leaves), 'assign_deep');
  _check(xrgb.convert(BLFormat.kXRGB32), 'convert');
  _check(xrgb.writeToFile('leaves_x.bmp'), 'write leaves_x.bmp');

  final BLImage small = BLImage.withSize(16, 16, BLFormat.kXRGB32);
  {
    final BLContext ctx = BLContext.forImage(small, cci);
    ctx.fillAll(BLRgba32(0xFF336699));
    ctx.end();
  }
  _check(small.writeToFile('small.png'), 'write small.png');

  Directory('sub').createSync();
  _check(leaves.writeToFile('sub/leaves.qoi'), 'write sub/leaves.qoi');
}

/// Replaces the load times (`loaded in <ms> [ms]`).
String _normalize(String s) =>
    s.replaceAll(RegExp(r'loaded in [0-9.]+ \[ms\]'), 'loaded in <t> [ms]');

void main() {
  final List<String> files = [];
  final List<(String, String)> commands = [];
  {
    String? args;
    final StringBuffer out = StringBuffer();
    for (final String line
        in File('test/data/blend2d_image_io.txt').readAsLinesSync()) {
      if (line.startsWith('file ')) {
        files.add(line.substring(5));
      } else if (line.startsWith('=== ')) {
        args = line.substring(4);
        out.clear();
      } else if (line.startsWith('exit ') && args != null) {
        commands.add((args, '$out$line\n'));
        args = null;
      } else if (args != null) {
        out.writeln(line);
      }
    }
  }

  late Directory tmp;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('bl_image_io_');
    File('example/blend2d/resources/Leaves.jpeg')
        .copySync('${tmp.path}/Leaves.jpeg');
    runInDirectory(tmp.path, makeFiles);
  });

  tearDownAll(() {
    tmp.deleteSync(recursive: true);
  });

  test('files made by the port are byte-identical to upstream\'s', () {
    expect(files, isNotEmpty);
    for (final String line in files) {
      final List<String> parts = line.split(' ');
      final List<int> bytes = File('${tmp.path}/${parts[0]}').readAsBytesSync();
      expect('${parts[0]} ${bytes.length} ${hex64(fnv1a64(bytes))}', line);
    }
  });

  for (final (String args, String expected) in commands) {
    test('bl_test_image_io $args', () {
      final StringBuffer output = StringBuffer();
      final saved = testOutput;
      testOutput = output.write;
      int rc;
      try {
        rc = runInDirectory(
            tmp.path,
            () => ImageIOTestApp().run(CmdLine.fromMain('bl_test_image_io',
                args.split(' ').where((s) => s.isNotEmpty).toList())));
      } finally {
        testOutput = saved;
      }
      expect(_normalize('${output}exit $rc\n'), _normalize(expected));
    });
  }
}
