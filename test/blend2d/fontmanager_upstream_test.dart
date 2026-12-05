// BLFontManager compared with upstream Blend2D: recomputes
// test/data/blend2d_fontmanager.txt (tool/upstream_blend2d/
// fontmanager_dump.cpp) with the port and requires identical output.
//
// The `system` section reads macOS font files; it is skipped when a file is
// missing or differs from the one used to generate the data (Linux, Windows,
// other macOS versions).

import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/array.dart';
import 'package:asmjit/src/blend2d/core/fontdata.dart';
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/fontmanager.dart';
import 'package:asmjit/src/blend2d/core/object.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/string.dart';
import 'package:test/test.dart';

String hx8(int v) =>
    (v & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0');

String hx(int v) => (v & 0xFFFFFFFF).toRadixString(16).toUpperCase();

String hex64(int v) =>
    (v >>> 32).toRadixString(16).toUpperCase().padLeft(8, '0') +
    (v & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0');

/// FNV-1a 64 (same as the dump).
int fnv1a(Uint8List data) {
  int h = 0xCBF29CE484222325;
  for (int i = 0; i < data.length; i++) {
    h = (h ^ data[i]) * 0x100000001B3;
  }
  return h;
}

String hexBytes(List<int> s, [int offset = 0, int? size]) {
  final int n = size ?? s.length - offset;
  if (n == 0) return '-';
  final StringBuffer sb = StringBuffer();
  for (int i = 0; i < n; i++) {
    sb.write(
        (s[offset + i] & 0xFF).toRadixString(16).toUpperCase().padLeft(2, '0'));
  }
  return sb.toString();
}

Uint8List bytesOf(String s) => Uint8List.fromList(utf8.encode(s));

final class Dumper {
  final List<String> out = <String>[];
  final List<BLFontFace> faces = <BLFontFace>[];

  int faceIndex(BLFontFace face) {
    if (!face.isValid) return -1;
    for (int i = 0; i < faces.length; i++) {
      if (faces[i].equals(face)) return i;
    }
    return -2;
  }

  String faceLine(BLFontFace face) {
    final BLStringView fam = face.familyName.view();
    return 'face ${faceIndex(face)} family=${hexBytes(fam.data, fam.offset, fam.size)}'
        ' weight=${face.weight} stretch=${face.stretch} style=${face.style}';
  }

  String facesList(BLArray<BLFontFace> a) {
    final List<String> s = <String>[];
    for (int i = 0; i < a.size; i++) {
      s.add('${faceIndex(a[i])}');
    }
    return ' [${s.join(' ')}]';
  }

  static int _strlen(Uint8List name) {
    final int i = name.indexOf(0);
    return i < 0 ? name.length : i;
  }

  String _nameField(Uint8List name, int nameSize) => nameSize == blSizeMax
      ? '${hexBytes(name, 0, _strlen(name))}/z'
      : hexBytes(name, 0, nameSize);

  void query(BLFontManager fm, Uint8List name, int nameSize,
      BLFontQueryProperties? p) {
    final BLFontFace o = BLFontFace();
    final BLResult r = blFontManagerQueryFace(fm, name, nameSize, p, o);
    final String props = p == null
        ? 'null'
        : '${p.style & 0xFFFFFFFF} ${p.weight & 0xFFFFFFFF} ${p.stretch & 0xFFFFFFFF}';
    out.add(
        'q ${_nameField(name, nameSize)} $props -> ${hx8(r)} ${faceIndex(o)}');
  }

  void queryFamily(BLFontManager fm, Uint8List name, int nameSize) {
    final BLArray<BLFontFace> o = BLArray.objects(BLFontFace.view);
    final BLResult r =
        blFontManagerQueryFacesByFamilyName(fm, name, nameSize, o);
    out.add('f ${_nameField(name, nameSize)} -> ${hx8(r)}${facesList(o)}');
  }

  void counts(String label, BLFontManager fm) {
    out.add('$label valid=${fm.isValid ? 1 : 0} faces=${fm.faceCount}'
        ' families=${fm.familyCount}');
  }

  void queryGrid(BLFontManager fm, Uint8List name, int nameSize,
      List<int> styles, List<int> weights, List<int> stretches) {
    query(fm, name, nameSize, null);
    for (final int s in styles) {
      for (final int w in weights) {
        final StringBuffer sb =
            StringBuffer('g ${hexBytes(name, 0, nameSize)} $s $w:');
        for (final int t in stretches) {
          final BLFontQueryProperties p =
              BLFontQueryProperties(style: s, weight: w, stretch: t);
          final BLFontFace o = BLFontFace();
          final BLResult r = blFontManagerQueryFace(fm, name, nameSize, p, o);
          if (r == BLResultCode.kSuccess) {
            sb.write(' ${faceIndex(o)}');
          } else {
            sb.write(' ${hx(r)}/${faceIndex(o)}');
          }
        }
        out.add(sb.toString());
      }
    }
  }
}

// API
// ===

void dumpApi(Dumper d, Uint8List abeezee) {
  final List<String> out = d.out;
  out.add('=== api');

  final BLFontData data = BLFontData();
  BLResult r = data.createFromData(abeezee);
  final BLFontFace face = BLFontFace();
  final BLResult r2 = face.createFromData(data, 0);
  out.add('create ${hx8(r)} ${hx8(r2)}');
  d.faces.add(BLFontFace.from(face));

  final BLFontManager a = BLFontManager();
  d.counts('default', a);
  out.add('default has=${a.hasFace(face) ? 1 : 0}');
  d.query(a, bytesOf('ABeeZee'), blSizeMax, null);
  d.queryFamily(a, bytesOf('ABeeZee'), blSizeMax);

  final BLFontManager b = BLFontManager();
  out.add('default eq=${a == b ? 1 : 0}');

  final BLFontFace invalid = BLFontFace();
  out.add('add invalid ${hx8(a.addFace(invalid))}');
  d.counts('after invalid', a);

  out.add('add ${hx8(a.addFace(face))}');
  d.counts('after add', a);
  out.add('add again ${hx8(a.addFace(face))}');
  d.counts('after add again', a);
  out.add('has=${a.hasFace(face) ? 1 : 0}'
      ' has invalid=${a.hasFace(invalid) ? 1 : 0}');

  final BLFontManager c = BLFontManager.from(a);
  out.add('copy eq=${c == a ? 1 : 0} ${c.equals(a) ? 1 : 0}');
  d.counts('copy', c);

  out.add('create ${hx8(c.create())}');
  d.counts('created', c);
  out.add('created eq=${c == a ? 1 : 0}');

  // `BLFontManager d(std::move(a))`.
  final BLFontManager dd = BLFontManager.view(BLObjectDetail());
  blFontManagerInitMove(dd, a);
  d.counts('moved to', dd);
  d.counts('moved from', a);

  out.add('reset ${hx8(dd.reset())}');
  d.counts('reset', dd);

  final BLFontManager e = BLFontManager();
  out.add('create ${hx8(e.create())}');
  out.add('add ${hx8(e.addFace(face))}');
  final BLFontManager f = BLFontManager();
  f.assign(e);
  out.add('assign eq=${f == e ? 1 : 0}');
  final BLFontManager g = BLFontManager();
  g.assignMove(f);
  out.add('assign move eq=${g == e ? 1 : 0}');
  d.counts('assigned', g);
  d.counts('assigned from', f);

  // Invalid output array type.
  final BLArray<int> wrong = BLArray.uint32();
  r = blFontManagerQueryFacesByFamilyName(
      g, bytesOf('ABeeZee'), blSizeMax, wrong);
  out.add('wrong array ${hx8(r)}');
}

// Synthetic
// =========

const List<(String, int, int, int)> kVariants = <(String, int, int, int)>[
  ('ABeeZee', 400, 5, 0x0000),
  ('ABeeZee', 700, 5, 0x0000),
  ('ABeeZee', 400, 5, 0x0001),
  ('ABeeZee', 700, 5, 0x0001),
  ('ABeeZee', 400, 5, 0x0200),
  ('ABeeZee', 100, 5, 0x0000),
  ('ABeeZee', 900, 5, 0x0000),
  ('ABeeZee', 400, 3, 0x0000),
  ('ABeeZee', 300, 7, 0x0000),
  ('ABeeZee', 5, 5, 0x0000),
  ('ABeeZee', 0, 0, 0x0000),
  ('ABeeZee', 1000, 12, 0x0001),
  ('abeezee', 400, 5, 0x0000),
  ('abeezee', 600, 2, 0x0001),
  ('ABEEZEE', 200, 9, 0x0000),
  ('ABEEZEE', 800, 1, 0x0200),
  ('AbEeZeE', 500, 5, 0x0000),
  ('Mono 07', 400, 5, 0x0000),
  ('Mono 07', 350, 4, 0x0001),
  ('MONO 07', 650, 6, 0x0000),
  ('Sans 99', 450, 5, 0x0200),
  ('Sans 99', 250, 8, 0x0000),
  ('sans 99', 750, 2, 0x0001),
  // Ties between families (queries "aBEEzEE" and "ABEeZEe").
  ('AbEeZeE', 400, 5, 0x0000),
  ('ABEEZEE', 400, 5, 0x0000),
];

const int kExtraFamilyCount = 40;

/// Same patching as the dump (ABeeZee-Regular.ttf: OS/2 at 424, name at
/// 35260, 1413 bytes).
Uint8List patchFont(
    Uint8List src, String family, int weightClass, int widthClass, int selOr) {
  final Uint8List data = Uint8List.fromList(src);
  const int os2 = 424;
  const int name = 35260;
  const int nameEnd = name + 1413;
  final List<int> from = 'ABeeZee'.codeUnits;
  final List<int> to = family.codeUnits;

  data[os2 + 4] = (weightClass >> 8) & 0xFF;
  data[os2 + 5] = weightClass & 0xFF;
  data[os2 + 6] = (widthClass >> 8) & 0xFF;
  data[os2 + 7] = widthClass & 0xFF;
  final int sel = ((data[os2 + 62] << 8) | data[os2 + 63]) | selOr;
  data[os2 + 62] = (sel >> 8) & 0xFF;
  data[os2 + 63] = sel & 0xFF;

  for (int i = name; i + 7 <= nameEnd; i++) {
    bool match = true;
    for (int j = 0; j < 7; j++) {
      if (data[i + j] != from[j]) {
        match = false;
        break;
      }
    }
    if (match) data.setRange(i, i + 7, to);
  }

  for (int i = name; i + 14 <= nameEnd; i++) {
    bool match = true;
    for (int j = 0; j < 7; j++) {
      if (data[i + j * 2] != 0 || data[i + j * 2 + 1] != from[j]) {
        match = false;
        break;
      }
    }
    if (match) {
      for (int j = 0; j < 7; j++) {
        data[i + j * 2 + 1] = to[j];
      }
    }
  }
  return data;
}

const List<int> kStyles = <int>[0, 1, 2, 3];
const List<int> kWeights = <int>[
  0, 1, 100, 350, 401, 550, 999, 1000, 1001, 0xFFFFFFFF //
];
const List<int> kStretches = <int>[0, 1, 5, 6, 9, 10];

void dumpSynthetic(Dumper d, Uint8List abeezee) {
  final List<String> out = d.out;
  out.add('=== synthetic');

  final BLFontManager fm = BLFontManager();
  final int first = d.faces.length;

  void addVariant(String family, int w, int s, int sel) {
    final Uint8List buf = patchFont(abeezee, family, w, s, sel);
    final BLFontData data = BLFontData();
    final BLResult r1 = data.createFromData(buf);
    final BLFontFace face = BLFontFace();
    final BLResult r2 = face.createFromData(data, 0);
    d.faces.add(face);

    final BLResult r3 = fm.addFace(face);
    out.add('add ${hx8(r1)} ${hx8(r2)} ${hx8(r3)} ${d.faceLine(face)}');
    d.counts('counts', fm);
  }

  for (final (String, int, int, int) v in kVariants) {
    addVariant(v.$1, v.$2, v.$3, v.$4);
  }

  out.add('re-add ${hx8(fm.addFace(d.faces[first + 3]))}');
  d.counts('counts', fm);

  for (int i = 0; i < kExtraFamilyCount; i++) {
    final String family = 'Fam${i.toString().padLeft(4, '0')}';
    addVariant(family, 100 + (i % 9) * 100, 1 + (i % 9),
        (i % 3) == 1 ? 0x0001 : ((i % 3) == 2 ? 0x0200 : 0));
    if (i % 4 == 0) addVariant(family, 700, 5, 0x0001);
  }

  for (int i = first; i < d.faces.length; i++) {
    out.add('has $i ${fm.hasFace(d.faces[i]) ? 1 : 0}');
  }

  const List<String> names = <String>[
    'ABeeZee', 'abeezee', 'ABEEZEE', 'AbEeZeE', 'aBEEzEE', 'abeezeE', //
    'ABEeZEe', //
    'Mono 07', 'mono 07', 'MONO 07', 'Sans 99', 'sans 99', 'SANS 99', //
    'Fam0000', 'fam0004', 'FAM0013', 'Fam0039', 'Fam0040', //
    'ABeeZe', 'ABeeZeeX', 'Unknown', ' ', '-', //
  ];

  for (final String name in names) {
    final Uint8List n = bytesOf(name);
    d.queryFamily(fm, n, blSizeMax);
    d.queryGrid(fm, n, n.length, kStyles, kWeights, kStretches);
  }

  d.query(fm, Uint8List(0), 0, null);
  d.query(fm, Uint8List(1), blSizeMax, null);
  d.query(fm, bytesOf('ABeeZeeXYZ'), 7, null);
  d.query(fm, bytesOf('abeezee\u0000XYZ\u0000'), blSizeMax, null);
  d.query(fm, bytesOf('ABeeZee'), 3, null);
  d.queryFamily(fm, Uint8List(0), 0);
  d.queryFamily(fm, bytesOf('ABeeZeeXYZ'), 7);
  d.queryFamily(fm, bytesOf('abeezee\u0000XYZ\u0000'), blSizeMax);
}

// System
// ======

const List<String> kSystemFiles = <String>[
  '/System/Library/Fonts/Helvetica.ttc',
  '/System/Library/Fonts/HelveticaNeue.ttc',
  '/System/Library/Fonts/Avenir.ttc',
  '/System/Library/Fonts/Avenir Next.ttc',
  '/System/Library/Fonts/Avenir Next Condensed.ttc',
  '/System/Library/Fonts/Courier.ttc',
  '/System/Library/Fonts/Menlo.ttc',
  '/System/Library/Fonts/Optima.ttc',
  '/System/Library/Fonts/Palatino.ttc',
  '/System/Library/Fonts/Times.ttc',
  '/System/Library/Fonts/Supplemental/Futura.ttc',
  '/System/Library/Fonts/Supplemental/Arial.ttf',
  '/System/Library/Fonts/Supplemental/Arial Bold.ttf',
  '/System/Library/Fonts/Supplemental/Arial Italic.ttf',
  '/System/Library/Fonts/Supplemental/Arial Bold Italic.ttf',
  '/System/Library/Fonts/Supplemental/Arial Black.ttf',
  '/System/Library/Fonts/Supplemental/Arial Narrow.ttf',
  '/System/Library/Fonts/Supplemental/Arial Narrow Bold.ttf',
  '/System/Library/Fonts/Supplemental/Arial Narrow Italic.ttf',
  '/System/Library/Fonts/Supplemental/Arial Narrow Bold Italic.ttf',
  '/System/Library/Fonts/Supplemental/Arial Rounded Bold.ttf',
];

/// Returns null when a file is missing or differs from the recorded one.
List<String>? dumpSystem(Dumper d, List<String> expected) {
  final List<String> out = d.out;
  out.add('=== system');

  final List<Uint8List> sys = <Uint8List>[];
  for (final String path in kSystemFiles) {
    final File file = File(path);
    if (!file.existsSync()) return null;
    final Uint8List buf = file.readAsBytesSync();
    final String line = 'file $path ${buf.length} ${hex64(fnv1a(buf))}';
    if (!expected.contains(line)) return null;
    sys.add(buf);
    out.add(line);
  }

  final BLFontManager fm = BLFontManager();
  final int first = d.faces.length;
  final List<BLString> families = <BLString>[];

  for (final Uint8List buf in sys) {
    final BLFontData data = BLFontData();
    final BLResult r1 = data.createFromData(buf);
    out.add('data ${hx8(r1)} ${data.faceCount}');
    for (int i = 0; i < data.faceCount; i++) {
      final BLFontFace face = BLFontFace();
      final BLResult r2 = face.createFromData(data, i);
      d.faces.add(face);
      final BLResult r3 = fm.addFace(face);
      out.add('add ${hx8(r2)} ${hx8(r3)} ${d.faceLine(face)}');

      bool known = false;
      for (final BLString s in families) {
        known |= s.equals(face.familyName);
      }
      if (!known && face.isValid) families.add(face.familyName);
    }
  }
  d.counts('counts', fm);

  for (int i = first; i < d.faces.length; i++) {
    out.add('has $i ${fm.hasFace(d.faces[i]) ? 1 : 0}');
  }

  for (final BLString family in families) {
    final BLStringView v = family.view();
    final Uint8List name =
        Uint8List.fromList(v.data.sublist(v.offset, v.offset + v.size));
    final Uint8List lower = Uint8List.fromList(
        name.map((int c) => c >= 0x41 && c <= 0x5A ? c + 32 : c).toList());
    final Uint8List upper = Uint8List.fromList(
        name.map((int c) => c >= 0x61 && c <= 0x7A ? c - 32 : c).toList());

    d.queryFamily(fm, name, name.length);
    d.queryFamily(fm, lower, lower.length);
    d.queryGrid(
        fm,
        name,
        name.length,
        const <int>[0, 1, 2],
        const <int>[0, 100, 300, 400, 500, 700, 900, 1000],
        const <int>[0, 1, 5, 9]);
    d.queryGrid(
        fm,
        lower,
        lower.length,
        const <int>[0, 1, 2],
        const <int>[0, 100, 300, 400, 500, 700, 900, 1000],
        const <int>[0, 1, 5, 9]);
    d.query(fm, upper, upper.length, null);
  }
  return out;
}

void expectLines(List<String> actual, List<String> expected, String what) {
  final int n =
      actual.length < expected.length ? actual.length : expected.length;
  for (int i = 0; i < n; i++) {
    if (actual[i] != expected[i]) {
      fail('$what: line $i differs\n  expected: ${expected[i]}\n'
          '  actual:   ${actual[i]}');
    }
  }
  expect(actual.length, expected.length, reason: '$what: line count');
}

void main() {
  final List<String> lines =
      File('test/data/blend2d_fontmanager.txt').readAsLinesSync();
  final Map<String, List<String>> sections = <String, List<String>>{};
  List<String>? cur;
  for (final String line in lines) {
    if (line.startsWith('=== ')) {
      cur = <String>[line];
      sections[line] = cur;
    } else {
      cur!.add(line);
    }
  }

  final Uint8List abeezee =
      File('test/data/fonts/ABeeZee-Regular.ttf').readAsBytesSync();

  // The sections share the face list (indices continue), like the dump.
  final Dumper d = Dumper();

  test('api', () {
    dumpApi(d, abeezee);
    expectLines(d.out, sections['=== api']!, 'api');
  });

  test('synthetic', () {
    if (d.faces.isEmpty) dumpApi(d, abeezee);
    d.out.clear();
    dumpSynthetic(d, abeezee);
    expectLines(d.out, sections['=== synthetic']!, 'synthetic');
  });

  test('system', () {
    final List<String> exp = sections['=== system']!;
    if (exp.length >= 2 && exp[1].startsWith('missing ')) {
      markTestSkipped('system fonts were missing when the data was generated');
      return;
    }
    if (d.faces.length < 2) {
      dumpApi(d, abeezee);
      dumpSynthetic(d, abeezee);
    }
    d.out.clear();
    if (dumpSystem(d, exp) == null) {
      markTestSkipped('macOS system fonts missing or different');
      return;
    }
    expectLines(d.out, exp, 'system');
  });
}
