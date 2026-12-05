// Compares the Dart rendering context (BLContext, synchronous raster context
// with the reference pipeline) with upstream Blend2D: every scene of
// test/data/blend2d_context.txt (recorded by
// tool/upstream_blend2d/context_dump.cpp with the JIT disabled) is rendered
// with the port and must produce the same pixels, accumulated error flags
// and op results.
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:test/test.dart';

import 'context_data.dart';
import 'geometry_data.dart';

void main() {
  final List<String> lines = readData('blend2d_context.txt');

  test('upstream uses the static (reference) pipeline runtime', () {
    expect(lines.first, 'runtime 0');
  });

  final BLFontFace face = BLFontFace();

  setUpAll(() {
    expect(face.createFromFile('test/data/fonts/ABeeZee-Regular.ttf'),
        BLResultCode.kSuccess);
  });

  final Map<String, List<String>> groups = <String, List<String>>{};
  for (final String line in lines.skip(1)) {
    final String name = line.substring(0, line.indexOf(' '));
    final String group = name
        .replaceFirst('px_', '')
        .replaceFirst(RegExp(r'[_0-9]*$'), '')
        .split('_')
        .first;
    groups.putIfAbsent(group, () => <String>[]).add(line);
  }

  for (final MapEntry<String, List<String>> e in groups.entries) {
    test('scenes: ${e.key} (${e.value.length})', () {
      final List<String> failures = <String>[];
      for (final String line in e.value) {
        final (String scene, String expected, String libm) = splitScene(line);
        final LibmReplay replay = LibmReplay(libm.split(' '));
        String got;
        try {
          got = withLibm(replay, () => SceneRunner(face, scene).run());
        } catch (err, st) {
          got = 'exception: $err\n$st';
        }
        if (got != expected || replay.missing.isNotEmpty) {
          final String name = scene.substring(0, scene.indexOf(' '));
          failures.add('$name:\n  got      $got\n  expected $expected'
              '${replay.missing.isEmpty ? '' : '\n  missing libm: ${replay.missing.take(4)}'}');
        }
      }
      expect(failures, isEmpty,
          reason: '${failures.length} scenes differ:\n'
              '${failures.take(8).join('\n')}');
    });
  }
}
