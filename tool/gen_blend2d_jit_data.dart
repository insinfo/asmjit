// Generates the upstream data of test/blend2d/jit/ from upstream Blend2D
// built with tool/upstream_blend2d/build.sh (jit_dump.cpp).
//
//   dart run tool/gen_blend2d_jit_data.dart sigs
//     Writes test/data/blend2d_jit_signatures.txt (jitListingSignatures()).
//
//   dart run tool/gen_blend2d_jit_data.dart offsets <build-dir> <a64|x64>
//     Writes test/data/blend2d_jit_offsets_<arch>.txt (`jit_dump offsets`).
//
//   dart run tool/gen_blend2d_jit_data.dart listings <build-dir> <profile>...
//     Runs `jit_dump listing` for each profile (support/blend2d_jit.dart)
//     and writes test/data/blend2d_jit_listing_<profile>.txt: one
//     `<signature> <hash> <lines>` line per signature (hash of the
//     normalized listing) plus the full normalized listings of the first
//     signatures of each fetch type (`=== <signature>` blocks), which the
//     test prints as a diff when a hash differs. With FULL=<dir> the raw
//     dumps are also kept in <dir>/<profile>.txt.
//
//   dart run tool/gen_blend2d_jit_data.dart jitexec <build-dir> <profile>...
//     Runs `pipeline_dump jit <profile>` (upstream JIT pipelines executed
//     on the random fills of test/blend2d/pipeline_upstream_test.dart; x86
//     profiles sse2/sse41 with the x86_64 build, a64 with the arm64 build)
//     and writes test/data/blend2d_pipeline_jit_<profile>.txt: `<case>
//     <hashes>` (the hashes ending the line; `skip`/`NI` as upstream).
//
//   dart run tool/gen_blend2d_jit_data.dart contextjit <build-dir> <name>
//     Runs `context_dump` with CONTEXT_DUMP_JIT=1 (upstream's BLContext with
//     JIT pipelines; run from the repository root, with the arm64 build for
//     `a64`) and writes test/data/blend2d_context_jit_<name>.txt: the
//     result of every scene of test/data/blend2d_context.txt
//     (`<scene name> <result>`).
//
//   dart run tool/gen_blend2d_jit_data.dart compare <dump.txt> <profile> [n]
//     Compares a raw dump with the port and prints the first [n] diffs.
import 'dart:io';

import '../test/support/blend2d_jit.dart';

const String _dataDir = 'test/data';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: see the file comment');
    exit(2);
  }
  switch (args[0]) {
    case 'sigs':
      final sigs = jitListingSignatures();
      File('$_dataDir/blend2d_jit_signatures.txt').writeAsStringSync([
        '# Pipeline signatures of the JIT listing comparison '
            '(test/support/blend2d_jit.dart, jitListingSignatures()).',
        for (final s in sigs) s.toRadixString(16).toUpperCase().padLeft(8, '0'),
        '',
      ].join('\n'));
      print('${sigs.length} signatures');
    case 'offsets':
      final r = Process.runSync('${args[1]}/jit_dump', ['offsets']);
      File('$_dataDir/blend2d_jit_offsets_${args[2]}.txt')
          .writeAsStringSync(r.stdout as String);
    case 'listings':
      final buildDir = args[1];
      final full = Platform.environment['FULL'];
      for (final name in args.skip(2)) {
        final p = jitProfileByName(name);
        final r = Process.runSync('$buildDir/jit_dump', [
          'listing',
          p.features,
          p.hints.toRadixString(16),
          '$_dataDir/blend2d_jit_signatures.txt'
        ]);
        final raw = r.stdout as String;
        if (full != null) File('$full/$name.txt').writeAsStringSync(raw);
        final parsed = jitListingParse(raw);
        final out = StringBuffer()
          ..writeln('# Normalized final assembly of upstream JIT pipelines '
              '(tool/gen_blend2d_jit_data.dart), profile $name: '
              '<signature> <fnv64 hash> <lines>, then full listings.');
        // The shortest listing of each fetch category is kept in full.
        final best = <int, (int, int)>{};
        for (final e in parsed.entries) {
          final norm = jitUpstreamFixups(jitListingNormalize(e.value), p);
          final lines = '\n'.allMatches(norm).length;
          out.writeln('${_hex(e.key)} ${jitListingHash(norm)} $lines');
          if (norm == '!null\n') continue;
          final cat = _fetchCategory((e.key >> 16) & 0x1F);
          final cur = best[cat];
          if (cur == null || lines < cur.$2) best[cat] = (e.key, lines);
        }
        final fullSigs = [for (final v in best.values) v.$1]..sort();
        for (final s in fullSigs) {
          out.writeln('=== ${_hex(s)}');
          out.write(jitUpstreamFixups(jitListingNormalize(parsed[s]!), p));
        }
        File('$_dataDir/blend2d_jit_listing_$name.txt')
            .writeAsStringSync(out.toString());
        print('$name: ${parsed.length} listings');
      }
    case 'jitexec':
      for (final name in args.skip(2)) {
        final r = Process.runSync('${args[1]}/pipeline_dump', ['jit', name]);
        final out = StringBuffer()
          ..writeln('# Upstream JIT pipelines ($name) on the cases of '
              'pipeline_upstream_test.dart (tool/gen_blend2d_jit_data.dart '
              'jitexec): <case> <tail of the pipeline_dump line>.');
        for (final line in (r.stdout as String).split('\n')) {
          if (line.isEmpty) continue;
          final f = line.split(' ');
          out.writeln('${f[1]} ${jitExecTail(line)}');
        }
        File('$_dataDir/blend2d_pipeline_jit_$name.txt')
            .writeAsStringSync(out.toString());
      }
    case 'contextjit':
      final r = Process.runSync('${args[1]}/context_dump', [],
          environment: {'CONTEXT_DUMP_JIT': '1'});
      final out = StringBuffer()
        ..writeln('# Results of the scenes of blend2d_context.txt rendered by '
            "upstream's BLContext with JIT pipelines (${args[2]}): "
            '<scene> <result> (tool/gen_blend2d_jit_data.dart contextjit).');
      for (final line in (r.stdout as String).split('\n')) {
        final eq = line.indexOf(' = ');
        if (eq < 0) {
          if (line.startsWith('runtime')) out.writeln('# $line');
          continue;
        }
        final bar = line.indexOf(' | ');
        final name = line.substring(0, line.indexOf(' '));
        out.writeln(
            '$name ${bar < 0 ? line.substring(eq + 3) : line.substring(eq + 3, bar)}');
      }
      File('$_dataDir/blend2d_context_jit_${args[2]}.txt')
          .writeAsStringSync(out.toString());
    case 'compare':
      final parsed = jitListingParse(File(args[1]).readAsStringSync());
      final p = jitProfileByName(args[2]);
      final n = args.length > 3 ? int.parse(args[3]) : 1;
      var ok = 0, bad = 0, shown = 0;
      final failedSigs = <String>[];
      for (final e in parsed.entries) {
        String dart;
        try {
          dart = jitPipelineListing(e.key, p);
        } catch (err, st) {
          dart =
              '!exception $err\n${st.toString().split('\n').take(6).join('\n')}\n';
        }
        final a = jitUpstreamFixups(jitListingNormalize(e.value), p);
        final b = jitPortForComparison(jitListingNormalize(dart), a);
        if (a == b) {
          ok++;
          continue;
        }
        bad++;
        failedSigs.add(_hex(e.key));
        if (shown < n) {
          shown++;
          _diff(_hex(e.key), a, b);
        }
      }
      print('${p.name}: ok $ok, differ $bad');
      if (Platform.environment['LIST'] != null) print(failedSigs.join(' '));
  }
}

String _hex(int s) => s.toRadixString(16).toUpperCase().padLeft(8, '0');

void _diff(String sig, String a, String b) {
  final la = a.split('\n'), lb = b.split('\n');
  var i = 0;
  while (i < la.length && i < lb.length && la[i] == lb[i]) {
    i++;
  }
  print('=== $sig first difference at line ${i + 1}');
  for (var k = (i - 8).clamp(0, 1 << 30); k < i; k++) {
    print('  ${la[k]}');
  }
  for (var k = i; k < i + 12 && k < la.length; k++) {
    print('- ${la[k]}');
  }
  for (var k = i; k < i + 12 && k < lb.length; k++) {
    print('+ ${lb[k]}');
  }
}

/// Solid, aligned/fractional pattern, affine pattern, linear, radial and
/// conic gradient.
int _fetchCategory(int fetch) => fetch == 0
    ? 0
    : fetch <= 10
        ? 1
        : fetch <= 14
            ? 2
            : fetch <= 18
                ? 3
                : fetch <= 22
                    ? 4
                    : 5;
