// The port of bl_bench (benchmark/blend2d/, from blend2d-testing/bench) must
// render what upstream's bl_bench renders: test/data/blend2d_bench.txt
// (tool/upstream_blend2d/bench_dump.cpp, which compiles upstream's bench
// verbatim) lists the PNG files `--save-images` writes with the Blend2D
// backend created without JIT ("Blend2D ST [NO JIT]", reference pipelines;
// the port's PNG encoder is byte-identical to upstream's), for a small
// canvas and a fixed quantity, every test, style and both composition
// operators (`--deep`). The test runs the same configuration with the
// port's BenchApp and compares the files.
import 'dart:io';

import 'package:asmjit/blend2d.dart';
import 'package:test/test.dart';

import '../../benchmark/blend2d/bl_bench_app.dart';
import '../../benchmark/blend2d/bl_bench_backend.dart';
import '../../benchmark/blend2d/bl_bench_backend_blend2d.dart';
import '../../benchmark/blend2d/jsonbuilder.dart';
import 'testing/context_tester_data.dart';
import 'testing/workdir.dart';

void main() {
  final List<String> lines = File('test/data/blend2d_bench.txt')
      .readAsLinesSync()
      .where((l) => l.isNotEmpty && !l.startsWith('#'))
      .toList();
  final List<String> args = lines.first.split(' ').sublist(1);
  final String libmLine = lines.last;
  final List<String> expected = lines.sublist(1, lines.length - 1);

  test('bl_bench ${args.join(' ')} renders what upstream renders', () {
    final Directory tmp = Directory.systemTemp.createTempSync('bl_bench_');
    final TesterLibm libm = TesterLibm(libmLine);
    final saved = benchOutput;
    benchOutput = (_) {};
    try {
      runInDirectory(tmp.path, () {
        final BenchApp app = BenchApp(args);
        expect(app.init(), isNull);

        // BenchApp.run() with the "[NO JIT]" Blend2D backend.
        final BenchParams params = BenchParams();
        params.screenW = app.width;
        params.screenH = app.height;
        params.format = BLFormat.kPRGB32;
        params.strokeWidth = 2.0;

        final JSONBuilder json = JSONBuilder(StringBuffer());
        json.openObject();
        json.beforeRecord().addKey('runs').openArray();

        withTesterLibm(
            libm,
            () => app.runBackendTests(
                createBlend2dBackend(0, 0xFFFFFFFF), params, json));
      });

      final List<String> files = tmp
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((n) => n.endsWith('.png'))
          .toList()
        ..sort();

      final List<String> got = [
        for (final String name in files)
          () {
            final List<int> bytes = File('${tmp.path}/$name').readAsBytesSync();
            return '$name ${bytes.length} ${hex64(fnv1a64(bytes))}';
          }()
      ];

      expect(got.length, expected.length);
      final List<String> diff = [
        for (int i = 0; i < got.length; i++)
          if (got[i] != expected[i]) '${got[i]}\n  upstream ${expected[i]}'
      ];
      expect(diff, isEmpty,
          reason: '${diff.length} of ${got.length} images differ:\n'
              '${diff.take(8).join('\n')}');
      expect(libm.missing, isEmpty);
    } finally {
      benchOutput = saved;
      tmp.deleteSync(recursive: true);
    }
  },
      timeout: const Timeout(Duration(minutes: 10)),
      skip: lightTestingRuns ? lightTestingSkip : null);
}
