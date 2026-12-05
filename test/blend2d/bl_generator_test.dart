// tool/bl_generator.dart (port of blend2d-testing/generator/bl_generator):
//
// - the C++ code it prints (HashFunction.body()) must be upstream's for the
//   same parameters: test/data/blend2d_generator.txt is the output of a run
//   of upstream's bl_generator (30 threads, ~10 minutes on an Apple M4);
//   the parameters of each printed function are read back from its text;
// - the finder with one worker is deterministic: for the variation and
//   baseline tags it must find the multipliers upstream's first thread
//   found in the first range of multipliers (`0x00000077`, `0x00004CDF`,
//   see the data file);
// - with several isolates it must still find collision-free functions;
// - the functions the port finds must map every tag to its ID; upstream's
//   printed script function doesn't (an upstream bug, see below).
import 'dart:io';

import 'package:asmjit/src/blend2d/core/fonttagdata.dart' as ftd;
import 'package:test/test.dart';

import '../../tool/bl_generator/stupid_hash.dart';

/// A function printed by bl_generator, read back from its text.
final class PrintedFunction {
  final String name;
  final String text;
  final HashFunction hf = HashFunction();

  PrintedFunction(this.name, this.text) {
    final List<RegExpMatch> tables = RegExp(
            r'static const uint\d+_t \w+\[(\d+)\] = \{\n(.*?)\n  \};',
            dotAll: true)
        .allMatches(text)
        .toList();
    final RegExpMatch h1 =
        RegExp(r'uint32_t h1 = \(tag \* (\d+)u\) >> (\d+)u;').firstMatch(text)!;
    final RegExpMatch? h2 =
        RegExp(r'uint32_t h2 = \(tag \* (\d+)u\) >> (\d+)u;').firstMatch(text);

    List<int> parse(String s) => s
        .split(RegExp(r'[,\s]+'))
        .where((t) => t.isNotEmpty)
        .map(int.parse)
        .toList();

    hf.params[0]
      ..used = true
      ..multiplier = int.parse(h1[1]!)
      ..shift = int.parse(h1[2]!)
      ..table = parse(tables[0][2]!);
    if (h2 != null) {
      hf.params[1]
        ..used = true
        ..multiplier = int.parse(h2[1]!)
        ..shift = int.parse(h2[2]!)
        ..table = tables.length > 1 ? parse(tables[1][2]!) : [];
    }
    hf.remaining = [
      for (final RegExpMatch m
          in RegExp(r'if \(tag == (\d+)\)\n    index = (\d+);')
              .allMatches(text))
        (int.parse(m[1]!), int.parse(m[2]!))
    ];
  }
}

/// Evaluates [hf] like the printed C++ function.
int evaluate(HashFunction hf, List<int> idToTag, int tag) {
  final Param p0 = hf.params[0];
  final Param p1 = hf.params[1];
  final int h1 = ((tag * p0.multiplier) & 0xFFFFFFFF) >>> p0.shift;
  final int i1 = p0.table[h1] == 0xFFFFFFFF ? 0 : p0.table[h1];
  int index = 0xFFFFFFFF;
  if (idToTag[i1] == tag) index = i1;
  if (p1.used) {
    final List<int> t2 = p1.table.isEmpty ? p0.table : p1.table;
    final int h2 = ((tag * p1.multiplier) & 0xFFFFFFFF) >>> p1.shift;
    final int i2 = t2[h2] == 0xFFFFFFFF ? 0 : t2[h2];
    if (idToTag[i2] == tag) index = i2;
  }
  for (final (int key, int value) in hf.remaining) {
    if (tag == key) index = value;
  }
  return index;
}

final Map<String, (List<int>, int)> idTables = {
  'table': (ftd.tableIdToTagTable, ftd.kTableIdCount),
  'script': (ftd.scriptIdToTagTable, ftd.kScriptIdCount),
  'language': (ftd.languageIdToTagTable, ftd.kLanguageIdCount),
  'feature': (ftd.featureIdToTagTable, ftd.kFeatureIdCount),
  'baseline': (ftd.baselineIdToTagTable, ftd.kBaselineIdCount),
  'variation': (ftd.variationIdToTagTable, ftd.kVariationIdCount),
};

/// Tags of [name]'s table that [hf] doesn't map to their ID.
List<int> unmappedTags(String name, HashFunction hf) {
  final (List<int> idToTag, int count) = idTables[name]!;
  return [
    for (int id = 0; id < count; id++)
      if (evaluate(hf, idToTag, idToTag[id]) != id) idToTag[id]
  ];
}

void main() {
  final String upstream =
      File('test/data/blend2d_generator.txt').readAsStringSync();
  final List<PrintedFunction> printed = [
    for (final RegExpMatch m in RegExp(
            r'static BL_INLINE uint32_t (\w+)_tag_to_id\(uint32_t tag\) noexcept \{.*?\n\}\n',
            dotAll: true)
        .allMatches(upstream))
      PrintedFunction(m[1]!, m[0]!)
  ];

  test('upstream output has the six functions', () {
    expect(printed.map((f) => f.name),
        ['table', 'script', 'language', 'feature', 'baseline', 'variation']);
  });

  for (final PrintedFunction f in printed) {
    test('HashFunction.body() prints upstream\'s ${f.name}_tag_to_id()', () {
      final String body = f.hf.body(
          'static BL_INLINE uint32_t ${f.name}_tag_to_id(uint32_t tag) noexcept',
          'tag',
          '${f.name}_id_to_tag_table[',
          ']');
      expect(body, f.text);
    });
  }

  test('upstream\'s printed functions map the tags to their IDs', () {
    final Map<String, int> unmapped = {
      for (final PrintedFunction f in printed)
        f.name: unmappedTags(f.name, f.hf).length
    };
    // Upstream bug (kept by the port, the tool isn't used to generate the
    // port's code): the second hash function is searched with mulOp2(),
    // which adds `13 << shift`, but the tables are built and the code is
    // printed without the addend. In upstream's run the script function
    // (second function sharing the first table) loses 11 of 173 tags.
    expect(unmapped, {
      'table': 0,
      'script': 11,
      'language': 0,
      'feature': 0,
      'baseline': 0,
      'variation': 0,
    });
  });

  for (final (String name, int multiplier) in [
    ('variation', 0x00000077),
    ('baseline', 0x00004CDF),
  ]) {
    test(
        'Finder with one worker finds upstream\'s first-range $name '
        'multiplier', () async {
      final (List<int> values, int count) = idTables[name]!;
      final StringBuffer out = StringBuffer();
      final Finder finder =
          Finder(values, count, threadCount: 1, out: out.write);
      expect(await finder.findSolution(), isTrue);
      expect(finder.hf.params[0].multiplier, multiplier, reason: '$out');
      expect(finder.hf.params[1].used, isFalse);
      expect(
          out.toString(),
          contains(
              '  Found 0x${multiplier.toRadixString(16).toUpperCase().padLeft(8, '0')} (collisions=0)\n'));
      expect(out.toString(),
          contains('Found a hash function with 0 collision(s)'));
      expect(unmappedTags(name, finder.hf), isEmpty);
    });
  }

  test('Finder with four isolates finds a collision-free variation function',
      () async {
    final (List<int> values, int count) = idTables['variation']!;
    final StringBuffer out = StringBuffer();
    final Finder finder = Finder(values, count, threadCount: 4, out: out.write);
    expect(await finder.findSolution(), isTrue);
    expect(
        out.toString(), contains('Found a hash function with 0 collision(s)'));
    expect(unmappedTags('variation', finder.hf), isEmpty);
  });

  test('utility functions', () {
    expect(alignUpToPowerOf2(5), 8);
    expect(alignUpToPowerOf2(634), 1024);
    expect(alignUpToPowerOf2(1), 1);
    expect(countTrailingBits(128), 7);
    expect(countTrailingBits(0), 32);
    expect(mulOp1(0xFFFFFFFF, 3, 30), ((0xFFFFFFFF * 3) & 0xFFFFFFFF) >>> 30);
    expect(mulOp2(1, 1, 28), (1 + (13 << 28)) >>> 28 & 0xF);
    expect(replaceInString(r'a$X$b$X$', r'$X$', 'yy'), ('ayybyy', 2));
  });
}
