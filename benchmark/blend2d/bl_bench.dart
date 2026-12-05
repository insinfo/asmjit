// Port of blend2d-testing/bench (bl_bench) with the Blend2D backend: the
// same tests, shape sizes, options and output (tables and JSON) as upstream,
// so the numbers of the port and of upstream's bl_bench can be compared.
// Compile it ahead of time for meaningful numbers:
//
//   dart compile exe benchmark/blend2d/bl_bench.dart -o /tmp/bl_bench
//   /tmp/bl_bench --help
//
// Upstream: `bl_bench` of a cmake build with BLEND2D_TEST=ON (see
// tool/upstream_blend2d/README.md).
import 'dart:io';

import 'bl_bench_app.dart';

void main(List<String> args) {
  final BenchApp app = BenchApp(args);

  final int? rc = app.init();
  if (rc != null) {
    exitCode = rc;
    return;
  }

  exitCode = app.run();
}
