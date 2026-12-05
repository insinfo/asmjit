// The ports of upstream's samples (example/blend2d/bl_sample_*.dart, from
// blend2d-testing/samples/) must write the PNG files upstream's samples
// write (test/data/blend2d_samples.txt, recorded by
// tool/upstream_blend2d/samples_dump.cpp, which compiles the samples
// verbatim; the port's PNG encoder is byte-identical to upstream's, so the
// files are compared byte by byte through their FNV-1a hash):
//
// - rendered without JIT pipelines (BL_CONTEXT_CREATE_FLAG_DISABLE_JIT),
//   against upstream's reference pipelines, on every host;
// - rendered as written (JIT pipelines where the port has them), against
//   upstream's JIT on AArch64 hosts (upstream's data was recorded on an
//   arm64 Mac) and elsewhere where upstream's JIT and reference pipelines
//   give the same file (bl_sample_5 and bl_sample_capi use a radial gradient
//   and BL_COMP_OP_DIFFERENCE, which the reference pipelines don't
//   implement). Without JIT pipelines both runs use the reference pipelines.
//
// The samples run in a temporary working directory holding the resources
// they read (example/blend2d/resources/).
import 'dart:io';

import 'package:asmjit/asmjit.dart' show Arch, Environment;
import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:test/test.dart';

import '../../example/blend2d/bl_sample_1.dart';
import '../../example/blend2d/bl_sample_2.dart';
import '../../example/blend2d/bl_sample_3.dart';
import '../../example/blend2d/bl_sample_4.dart';
import '../../example/blend2d/bl_sample_5.dart';
import '../../example/blend2d/bl_sample_6.dart';
import '../../example/blend2d/bl_sample_7.dart';
import '../../example/blend2d/bl_sample_8.dart';
import '../../example/blend2d/bl_sample_capi.dart';
import 'testing/context_tester_data.dart';

typedef SampleFunc = int Function([BLContextCreateInfo? createInfo]);

const Map<String, SampleFunc> samples = {
  'bl_sample_1': blSample1,
  'bl_sample_2': blSample2,
  'bl_sample_3': blSample3,
  'bl_sample_4': blSample4,
  'bl_sample_5': blSample5,
  'bl_sample_6': blSample6,
  'bl_sample_7': blSample7,
  'bl_sample_8': blSample8,
  'bl_sample_capi': blSampleCapi,
};

/// `<result> <png-size> <png-hash>` of a sample's run, and its libm part.
(String, String) parseExpected(String line) {
  final int bar = line.indexOf(' | ');
  final List<String> head =
      (bar < 0 ? line : line.substring(0, bar)).split(' ');
  return (
    head.sublist(2).join(' '),
    bar < 0 ? 'libm' : 'libm ${line.substring(bar + 3)}'
  );
}

int fnv1a64(List<int> bytes) {
  int h = 0xcbf29ce484222325;
  for (final int b in bytes) {
    h = (h ^ b) * 0x100000001b3;
  }
  return h;
}

void main() {
  final Map<String, String> upstream = {
    for (final String line
        in File('test/data/blend2d_samples.txt').readAsLinesSync())
      if (line.isNotEmpty && !line.startsWith('#'))
        line.split(' ').take(2).join(' '): line
  };

  final bool hasJit = PipeDynamicRuntime.isAvailable;
  final bool isA64 = Environment.host().arch == Arch.aarch64;

  late Directory tmp;
  late Directory savedCwd;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('bl_samples_');
    for (final String name in ['Leaves.jpeg', 'ABeeZee-Regular.ttf']) {
      File('example/blend2d/resources/$name').copySync('${tmp.path}/$name');
    }
    savedCwd = Directory.current;
  });

  tearDownAll(() {
    Directory.current = savedCwd;
    tmp.deleteSync(recursive: true);
  });

  /// Runs [fn] in the temporary directory and returns
  /// `<result> <png-size> <png-hash>`.
  String runSample(
      String name, SampleFunc fn, BLContextCreateInfo? cci, TesterLibm libm) {
    Directory.current = tmp;
    try {
      final File png = File('$name.png');
      if (png.existsSync()) png.deleteSync();
      final int rc = withTesterLibm(libm, () => fn(cci));
      final List<int> bytes = png.existsSync() ? png.readAsBytesSync() : [];
      if (png.existsSync()) png.deleteSync();
      return '$rc ${bytes.length} ${hex64(bytes.isEmpty ? 0 : fnv1a64(bytes))}';
    } finally {
      Directory.current = savedCwd;
    }
  }

  samples.forEach((String name, SampleFunc fn) {
    test('$name without JIT matches upstream (reference pipelines)', () {
      final (String expected, String libmLine) =
          parseExpected(upstream['$name nojit']!);
      final TesterLibm libm = TesterLibm(libmLine);
      final String got = runSample(name, fn,
          BLContextCreateInfo(flags: BLContextCreateFlags.kDisableJit), libm);
      expect(got, expected);
      expect(libm.missing, isEmpty);
    });

    final (String upstreamJit, String jitLibm) =
        parseExpected(upstream['$name jit']!);
    final (String upstreamRef, _) = parseExpected(upstream['$name nojit']!);
    final String? skip = !hasJit || isA64 || upstreamJit == upstreamRef
        ? null
        : "upstream's JIT differs from its reference pipelines; the data "
            'was recorded on AArch64';

    test('$name as written matches upstream', () {
      final TesterLibm libm = TesterLibm(jitLibm);
      final String got = runSample(name, fn, null, libm);
      expect(got, hasJit ? upstreamJit : upstreamRef);
      expect(libm.missing, isEmpty);
    }, skip: skip);
  });
}
