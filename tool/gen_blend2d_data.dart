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
//
//   dart run tool/gen_blend2d_data.dart <build-dir> contextmt
//
// Generates the data of the asynchronous (multithreaded) rendering context
// (doc/design_multithread.md, "Estratégia de validação") with context_dump:
// test/data/blend2d_context_mtscenes.txt (the scenes specific to
// multithreading, CONTEXT_DUMP_SET=mt, recorded synchronously with their
// libm calls) and test/data/blend2d_context_mt<N>.txt for N = 1, 2, 4, 8
// (CONTEXT_DUMP_THREADS=N: `<scene> <result>` of every scene of both sets).
// Each configuration runs twice; scenes whose result differs between the
// runs (upstream's output depends on the scheduling) are written as
// `<scene> nondeterministic`. With `contextmtjit <arch>` the contexts use
// JIT pipelines (CONTEXT_DUMP_JIT=1): blend2d_context_mt<N>_jit_<arch>.txt.

import 'dart:io';

const List<int> kMtThreadCounts = <int>[1, 2, 4, 8];

String _runContextDump(String buildDir, Map<String, String> env) {
  final ProcessResult r = Process.runSync(
      '$buildDir/context_dump', const <String>[],
      environment: env);
  if (r.exitCode != 0) {
    stderr.writeln('context_dump failed (${r.exitCode}):\n${r.stderr}');
    exit(1);
  }
  return r.stdout as String;
}

/// `<scene> <result>` of each scene line of [out] (other lines as `# `
/// comments).
List<String> _results(String out) {
  final List<String> lines = <String>[];
  for (final String line in out.split('\n')) {
    final int eq = line.indexOf(' = ');
    if (eq < 0) {
      if (line.isNotEmpty) lines.add('# $line');
      continue;
    }
    final int bar = line.indexOf(' | ');
    final String name = line.substring(0, line.indexOf(' '));
    final String result =
        bar < 0 ? line.substring(eq + 3) : line.substring(eq + 3, bar);
    lines.add('$name $result');
  }
  return lines;
}

void _generateMt(String buildDir, String? jitArch) {
  if (jitArch == null) {
    final String scenes =
        _runContextDump(buildDir, <String, String>{'CONTEXT_DUMP_SET': 'mt'});
    File('test/data/blend2d_context_mtscenes.txt').writeAsStringSync(scenes);
    stdout.writeln('test/data/blend2d_context_mtscenes.txt');
  }

  for (final int n in kMtThreadCounts) {
    final Map<String, String> env = <String, String>{
      'CONTEXT_DUMP_THREADS': '$n',
      if (jitArch != null) 'CONTEXT_DUMP_JIT': '1',
    };
    List<String> run() => <String>[
          ..._results(_runContextDump(buildDir, env)),
          ..._results(_runContextDump(
                  buildDir, <String, String>{...env, 'CONTEXT_DUMP_SET': 'mt'}))
              .where((String l) => !l.startsWith('#')),
        ];
    final List<String> a = run();
    final List<String> b = run();
    int nondeterministic = 0;
    final StringBuffer out = StringBuffer()
      ..writeln('# Results of the scenes of blend2d_context.txt and '
          "blend2d_context_mtscenes.txt rendered by upstream's asynchronous "
          'rendering context with thread_count = $n'
          '${jitArch != null ? ' and JIT pipelines ($jitArch)' : ''}: '
          '<scene> <result> (tool/gen_blend2d_data.dart contextmt).');
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        out.writeln('${a[i].substring(0, a[i].indexOf(' '))} nondeterministic');
        nondeterministic++;
      } else {
        out.writeln(a[i]);
      }
    }
    final String path = jitArch != null
        ? 'test/data/blend2d_context_mt${n}_jit_$jitArch.txt'
        : 'test/data/blend2d_context_mt$n.txt';
    File(path).writeAsStringSync(out.toString());
    stdout.writeln(
        '$path: ${a.length} lines, $nondeterministic nondeterministic');
  }
}

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(
        'usage: dart run tool/gen_blend2d_data.dart <build-dir> [<name>...]');
    exit(2);
  }
  final String buildDir = args[0];
  if (args.length > 1 && args[1] == 'contextmt') {
    _generateMt(buildDir, null);
    return;
  }
  if (args.length > 2 && args[1] == 'contextmtjit') {
    _generateMt(buildDir, args[2]);
    return;
  }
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
