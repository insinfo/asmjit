// Regenerates test/data/blend2d_<name>.txt from the upstream Blend2D dump
// programs built by tool/upstream_blend2d/build.sh:
//
//   tool/upstream_blend2d/build.sh <build-dir>
//   dart run tool/gen_blend2d_data.dart <build-dir> [<name>...]
//
// Every tool/upstream_blend2d/<name>_dump.cpp becomes <build-dir>/<name>_dump
// and its stdout is written to test/data/blend2d_<name>.txt. With names only
// those dumps are regenerated. The outputs must not depend on the host
// (tests compare them on every CI host); a dump that does prints host
// independent data only.

import 'dart:io';

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
        'usage: dart run tool/gen_blend2d_data.dart <build-dir> [<name>...]');
    exit(2);
  }
  final String buildDir = args[0];
  final Set<String> only = args.skip(1).toSet();

  final List<File> sources = Directory('tool/upstream_blend2d')
      .listSync()
      .whereType<File>()
      .where((File f) => f.path.endsWith('_dump.cpp'))
      .toList()
    ..sort((File a, File b) => a.path.compareTo(b.path));

  for (final File src in sources) {
    final String base = src.uri.pathSegments.last;
    final String name = base.substring(0, base.length - '_dump.cpp'.length);
    if (only.isNotEmpty && !only.contains(name)) continue;

    final String exe = '$buildDir/${name}_dump';
    final ProcessResult r = Process.runSync(exe, const <String>[]);
    if (r.exitCode != 0) {
      stderr.writeln('$exe failed (${r.exitCode}):\n${r.stderr}');
      exit(1);
    }
    final File out = File('test/data/blend2d_$name.txt');
    out.writeAsStringSync(r.stdout as String);
    stdout.writeln(
        '${out.path}: ${(r.stdout as String).split('\n').length - 1} lines');
  }
}
