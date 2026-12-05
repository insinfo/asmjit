// Port of blend2d-testing/generator/bl_generator.cpp: finds the hash
// functions that map OpenType tags to Blend2D's internal IDs (the
// `*_tag_to_id()` functions of blend2d/core/fonttagdataids_p.h, ported in
// lib/src/blend2d/core/fonttagdata.dart) and prints their C++ code.
//
//   dart run tool/bl_generator.dart [--threads=<n>]
//
// It is a brute force search over 32-bit multipliers (see
// tool/bl_generator/stupid_hash.dart); upstream runs 30 threads and takes
// about 10 minutes on an Apple M4 (test/data/blend2d_generator.txt is the
// output of such a run). `--threads` is an addition of the port (default
// 30, like upstream); with `--threads=1` the result is deterministic.
import 'dart:io';

import 'package:asmjit/src/blend2d/core/fonttagdata.dart' as ftd;

import 'bl_generator/stupid_hash.dart';

Future<void> main(List<String> args) async {
  int threads = 30;
  for (final String a in args) {
    if (a.startsWith('--threads=')) threads = int.parse(a.substring(10));
  }

  void out(String s) => stdout.write(s);

  final List<(String, List<int>, int, String)> tables = [
    ('table', ftd.tableIdToTagTable, ftd.kTableIdCount, 'table'),
    ('script', ftd.scriptIdToTagTable, ftd.kScriptIdCount, 'script'),
    ('language', ftd.languageIdToTagTable, ftd.kLanguageIdCount, 'language'),
    ('feature', ftd.featureIdToTagTable, ftd.kFeatureIdCount, 'feature'),
    ('baseline', ftd.baselineIdToTagTable, ftd.kBaselineIdCount, 'baseline'),
    (
      'variation',
      ftd.variationIdToTagTable,
      ftd.kVariationIdCount,
      'variation'
    ),
  ];

  final List<Finder> finders = [];
  for (final (String name, List<int> values, int count, String _) in tables) {
    out('-- Finding $name tags to ids hash function --\n');
    final Finder finder = Finder(values, count, threadCount: threads, out: out);
    if (!await finder.findSolution()) {
      out('Solution not found!\n');
      exitCode = 1;
      return;
    }
    finders.add(finder);
  }

  for (int i = 0; i < tables.length; i++) {
    final String name = tables[i].$4;
    out('${finders[i].hf.body(
          'static BL_INLINE uint32_t ${name}_tag_to_id(uint32_t tag) noexcept',
          'tag',
          '${name}_id_to_tag_table[',
          ']',
        )}\n');
  }
}
