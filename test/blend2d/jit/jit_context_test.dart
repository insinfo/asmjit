// The scenes of test/blend2d/context_upstream_test.dart rendered by the
// port's BLContext with JIT pipelines (the default, BLContext without
// BL_CONTEXT_CREATE_FLAG_DISABLE_JIT):
//
// - on AArch64 hosts every scene must give upstream's result with JIT
//   pipelines (test/data/blend2d_context_jit_a64.txt, recorded by
//   tool/upstream_blend2d/context_dump.cpp with CONTEXT_DUMP_JIT=1 on an
//   arm64 Mac, whose JIT uses the same CPU features);
// - on other hosts the scenes are compared with upstream's results without
//   JIT (test/data/blend2d_context.txt), which are identical by design
//   except: operators the reference pipeline doesn't implement (upstream
//   recorded BL_ERROR_NOT_IMPLEMENTED), radial/conic gradients (FMA),
//   XRGB32 scenes (random backgrounds aren't opaque, the JIT writes opaque
//   alpha) and A8 scenes (upstream's JIT differs from the reference for
//   some analytic SrcCopy fills depending on the destination alignment,
//   proven with tool/upstream_blend2d/pipeline_dump.cpp `jit`/`jitref`
//   case 3409).
import 'dart:io';

import 'package:asmjit/asmjit.dart' show Arch, Environment;
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:test/test.dart';

import '../context_data.dart';
import '../geometry_data.dart';

/// Scenes whose upstream JIT result depends on the address of the
/// destination pixels: upstream's AArch64 JIT pipelines for analytic
/// SrcCopy fills of A8 destinations give different results for different
/// alignments of the destination (the port generates the same code, so it
/// has the same behavior; tool/upstream_blend2d/pipeline_dump.cpp `jit` vs
/// `jitref`, case 3409, shows the JIT differing from the reference). The
/// port's image data isn't at upstream's addresses.
const Set<String> _alignmentDependent = {'rnd30'};

void main() {
  final lines = readData('blend2d_context.txt');
  final face = BLFontFace();

  setUpAll(() {
    expect(face.createFromFile('test/data/fonts/ABeeZee-Regular.ttf'),
        BLResultCode.kSuccess);
  });

  String render(String scene, String libm) {
    final replay = LibmReplay(libm.split(' '));
    try {
      return withLibm(
          replay, () => SceneRunner(face, scene, createFlags: 0).run());
    } catch (err, st) {
      return 'exception: $err\n$st';
    }
  }

  final skip = PipeDynamicRuntime.isAvailable
      ? null
      : 'JIT pipelines are not available on this host';
  final isA64 = Environment.host().arch == Arch.aarch64;

  test('scenes rendered with JIT pipelines match upstream with JIT', () {
    // One line per scene, in the order of blend2d_context.txt (scene names
    // are not unique).
    final upstream = [
      for (final line
          in File('test/data/blend2d_context_jit_a64.txt').readAsLinesSync())
        if (!line.startsWith('#')) line
    ];
    expect(upstream.length, lines.length - 1);
    final failures = <String>[];
    for (var k = 1; k < lines.length; k++) {
      final (scene, _, libm) = splitScene(lines[k]);
      final name = scene.substring(0, scene.indexOf(' '));
      final up = upstream[k - 1];
      expect(up.substring(0, up.indexOf(' ')), name);
      final expected = up.substring(up.indexOf(' ') + 1);
      final got = render(scene, libm);
      if (got != expected && !_alignmentDependent.contains(name)) {
        failures.add('$name:\n  got      $got\n  expected $expected');
      }
    }
    expect(failures, isEmpty,
        reason: '${failures.length} scenes differ:\n'
            '${failures.take(8).join('\n')}');
  }, skip: skip ?? (isA64 ? null : 'upstream data recorded on AArch64'));

  test('scenes rendered with JIT pipelines match the reference pipeline', () {
    var same = 0, expectedDifferent = 0;
    final failures = <String>[];
    for (final line in lines.skip(1)) {
      final (scene, expected, libm) = splitScene(line);
      final name = scene.substring(0, scene.indexOf(' '));
      final got = render(scene, libm);
      if (got == expected) {
        same++;
        continue;
      }
      final fmt = scene.split(' ')[3];
      if (expected.contains(':10007') ||
          fmt == '2' ||
          fmt == '3' ||
          RegExp(r'\b(SGR|SGC)\b').hasMatch(scene)) {
        expectedDifferent++;
        continue;
      }
      failures.add('$name:\n  got      $got\n  expected $expected');
    }
    printOnFailure('identical: $same, different by design: '
        '$expectedDifferent');
    expect(failures, isEmpty,
        reason: '${failures.length} scenes differ:\n'
            '${failures.take(8).join('\n')}');
    expect(same, greaterThan(400));
  }, skip: skip);
}
