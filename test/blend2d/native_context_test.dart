// The scenes of test/data/blend2d_context.txt rendered by the synchronous
// BLContext with JIT pipelines and the native analytic fill
// (lib/src/blend2d/raster/native/, NativeBandConfig.syncAnalyticFill): the
// generated rasterizer and band loop call the JIT pipelines directly.
//
// - Every scene must render exactly as with the Dart rasterizer feeding
//   the same JIT pipelines (any host with native band support).
// - On AArch64 hosts every scene must also give upstream's result with JIT
//   pipelines (test/data/blend2d_context_jit_a64.txt), except the scene
//   whose upstream result depends on the destination address (see
//   jit/jit_context_test.dart).
import 'dart:io';

import 'package:asmjit/asmjit.dart' show Arch, Environment;
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:asmjit/src/blend2d/raster/native/nativecodegen.dart';
import 'package:asmjit/src/blend2d/raster/native/nativefill.dart';
import 'package:asmjit/src/blend2d/raster/native/nativesync.dart';
import 'package:test/test.dart';

import 'context_data.dart';
import 'geometry_data.dart';

const Set<String> _alignmentDependent = <String>{'rnd30'};

void main() {
  final List<String> lines = readData('blend2d_context.txt');
  final BLFontFace face = BLFontFace();

  setUpAll(() {
    expect(face.createFromFile('test/data/fonts/ABeeZee-Regular.ttf'),
        BLResultCode.kSuccess);
  });

  tearDown(() => NativeBandConfig.syncAnalyticFill = false);

  String render(String scene, String libm, {required bool native}) {
    NativeBandConfig.syncAnalyticFill = native;
    final LibmReplay replay = LibmReplay(libm.split(' '));
    try {
      return withLibm(
          replay, () => SceneRunner(face, scene, createFlags: 0).run());
    } catch (err, st) {
      return 'exception: $err\n$st';
    } finally {
      NativeBandConfig.syncAnalyticFill = false;
    }
  }

  final String? skip =
      PipeDynamicRuntime.isAvailable && NativeBandSupport.isAvailable
          ? null
          : 'needs JIT pipelines and native band support';
  final bool isA64 = Environment.host().arch == Arch.aarch64;

  test('native analytic fill renders like the Dart rasterizer', () {
    final int runs0 = NativeAnalyticFill.instance!.runCount;
    final List<String> failures = <String>[];
    for (final String line in lines.skip(1)) {
      final (String scene, _, String libm) = splitScene(line);
      final String name = scene.substring(0, scene.indexOf(' '));
      final String dart = render(scene, libm, native: false);
      final String native = render(scene, libm, native: true);
      if (dart != native) {
        failures.add('$name:\n  native $native\n  dart   $dart');
      }
    }
    final int runs = NativeAnalyticFill.instance!.runCount - runs0;
    printOnFailure('native fills: $runs');
    expect(runs, greaterThan(1000));
    expect(failures, isEmpty,
        reason: '${failures.length} scenes differ:\n'
            '${failures.take(8).join('\n')}');
  }, skip: skip, timeout: const Timeout(Duration(minutes: 10)));

  test('native analytic fill matches upstream with JIT (AArch64)', () {
    final List<String> upstream = <String>[
      for (final String line
          in File('test/data/blend2d_context_jit_a64.txt').readAsLinesSync())
        if (!line.startsWith('#')) line
    ];
    expect(upstream.length, lines.length - 1);
    final List<String> failures = <String>[];
    for (int k = 1; k < lines.length; k++) {
      final (String scene, _, String libm) = splitScene(lines[k]);
      final String name = scene.substring(0, scene.indexOf(' '));
      final String up = upstream[k - 1];
      final String expected = up.substring(up.indexOf(' ') + 1);
      final String got = render(scene, libm, native: true);
      if (got != expected && !_alignmentDependent.contains(name)) {
        failures.add('$name:\n  got      $got\n  expected $expected');
      }
    }
    expect(failures, isEmpty,
        reason: '${failures.length} scenes differ:\n'
            '${failures.take(8).join('\n')}');
  },
      skip: skip ?? (isA64 ? null : 'upstream data recorded on AArch64'),
      timeout: const Timeout(Duration(minutes: 10)));
}
