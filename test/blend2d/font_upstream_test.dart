// Compares the font engine (BLFontFeatureSettings, BLFontVariationSettings,
// BLFontData, BLFontFace, BLFont, OpenType tables, glyph outlines and
// shaping) with upstream Blend2D: recomputes every line of
// test/data/blend2d_font.txt (tool/upstream_blend2d/font_dump.cpp) and
// requires identical output.
//
// Fonts other than the committed ABeeZee-Regular.ttf are macOS system
// fonts: a font that is missing or whose file differs from the one used to
// generate the data (size + FNV-1a hash) is skipped.

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/array.dart';
import 'package:asmjit/src/blend2d/core/bitset.dart';
import 'package:asmjit/src/blend2d/core/font.dart';
import 'package:asmjit/src/blend2d/core/fontdata.dart';
import 'package:asmjit/src/blend2d/core/fontdefs.dart';
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/fontfeaturesettings.dart';
import 'package:asmjit/src/blend2d/core/fontvariationsettings.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/glyphbuffer.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/path.dart';
import 'package:asmjit/src/blend2d/core/string.dart';
import 'package:asmjit/src/blend2d/opentype/otface.dart';
import 'package:test/test.dart';

/// Same generator as the dump.
final class Rnd {
  int state;

  Rnd(this.state);

  int next() {
    state = state * 6364136223846793005 + 1442695040888963407;
    return (state >>> 33) & 0xFFFFFFFF;
  }

  int below(int n) => next() % n;
}

/// FNV-1a 64 (same as the dump).
final class Hash {
  int h = 0xCBF29CE484222325;

  void byte(int b) {
    h = (h ^ (b & 0xFF)) * 0x100000001B3;
  }

  void u32(int v) {
    for (int i = 0; i < 4; i++) {
      byte(v >> (i * 8));
    }
  }

  void u64(int v) {
    u32(v & 0xFFFFFFFF);
    u32(v >>> 32);
  }

  void f64(double d) => u64(bits64(d));
}

final ByteData _bd = ByteData(8);

int bits64(double d) {
  _bd.setFloat64(0, d, Endian.little);
  return _bd.getUint32(0, Endian.little) |
      (_bd.getUint32(4, Endian.little) << 32);
}

int bits32(double f) {
  _bd.setFloat32(0, f, Endian.little);
  return _bd.getUint32(0, Endian.little);
}

String hx(int v) => (v & 0xFFFFFFFF).toRadixString(16).toUpperCase();

String hex(int v, int digits) =>
    (v & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(digits, '0');

String hex64(int v) => hex(v >>> 32, 8) + hex(v & 0xFFFFFFFF, 8);

int tag(String s) =>
    (s.codeUnitAt(0) << 24) |
    (s.codeUnitAt(1) << 16) |
    (s.codeUnitAt(2) << 8) |
    s.codeUnitAt(3);

final List<int> kFeatureTags = <int>[
  tag('kern'), tag('liga'), tag('clig'), tag('dlig'), tag('smcp'), //
  tag('calt'), tag('ss01'), tag('ss02'), tag('ss20'), tag('cv01'),
  tag('cv99'), tag('aalt'), tag('salt'), tag('frac'), tag('zero'),
  tag('onum'), tag('xxxx'), tag('ABCD'), tag('ab  '),
  (1 << 24) | (0x61 << 16) | (0x62 << 8) | 0x63, tag('case'), tag('swsh'),
  tag('rvrn'), tag('nalt'),
];

final List<int> kVariationTags = <int>[
  tag('wght'), tag('wdth'), tag('slnt'), tag('ital'), tag('opsz'), //
  tag('XHGT'), tag('abcd'), (2 << 24) | (0x61 << 16) | (0x62 << 8) | 0x63,
];

const List<int> kFeatureValues = <int>[
  0, 1, 2, 3, 15, 16, 255, 256, 65535, 65536, 7, //
];

const List<double> kVariationValues = <double>[
  0.0, 1.0, 0.5, -1.0, 2.0, 400.0, 65535.0, 65536.0, 0.25, //
];

String featureSettingsLine(BLFontFeatureSettings s) {
  final StringBuffer sb = StringBuffer();
  if (s.d.sso) {
    sb.write('ffs sso=1 d=${hex(s.d.u32[0], 8)},${hex(s.d.u32[1], 8)},'
        '${hex(s.d.u32[2], 8)},${hex(s.d.u32[3], 8)} size=${s.size}');
  } else {
    sb.write('ffs sso=0 info=${hex(s.d.u32[3], 8)} size=${s.size} '
        'cap=${s.capacity}');
  }
  final BLFontFeatureSettingsView view = BLFontFeatureSettingsView();
  s.getView(view);
  sb.write(' view');
  for (int i = 0; i < view.size; i++) {
    sb.write(' ${hex(view.data[i * 2], 8)}=${hx(view.data[i * 2 + 1])}');
  }
  final Hash h = Hash();
  for (final int t in kFeatureTags) {
    h.u32(s.getValue(t));
    h.byte(s.hasValue(t) ? 1 : 0);
  }
  sb.write(' get ${hex64(h.h)}');
  return sb.toString();
}

String variationSettingsLine(BLFontVariationSettings s) {
  final StringBuffer sb = StringBuffer();
  if (s.d.sso) {
    sb.write('fvs sso=1 d=${hex(s.d.u32[0], 8)},${hex(s.d.u32[1], 8)},'
        '${hex(s.d.u32[2], 8)},${hex(s.d.u32[3], 8)} size=${s.size}');
  } else {
    sb.write('fvs sso=0 info=${hex(s.d.u32[3], 8)} size=${s.size} '
        'cap=${s.capacity}');
  }
  final BLFontVariationSettingsView view = BLFontVariationSettingsView();
  s.getView(view);
  sb.write(' view');
  for (int i = 0; i < view.size; i++) {
    sb.write(' ${hex(view.data[i * 2], 8)}=${hex(view.data[i * 2 + 1], 8)}');
  }
  final Hash h = Hash();
  for (final int t in kVariationTags) {
    h.u32(bits32(s.getValue(t)));
    h.byte(s.hasValue(t) ? 1 : 0);
  }
  sb.write(' get ${hex64(h.h)}');
  return sb.toString();
}

List<String> runFeatureSettings(int seed) {
  final List<String> out = <String>[];
  final Rnd rnd = Rnd(seed);
  final BLFontFeatureSettings s = BLFontFeatureSettings();
  final BLFontFeatureSettings copy = BLFontFeatureSettings();
  for (int step = 0; step < 30; step++) {
    final int op = rnd.below(16);
    if (op < 9) {
      final int t = kFeatureTags[rnd.below(kFeatureTags.length)];
      final int value = kFeatureValues[rnd.below(kFeatureValues.length)];
      final int r = s.setValue(t, value);
      out.add('set ${hex(t, 8)} ${hx(value)} -> ${hx(r)}');
    } else if (op < 12) {
      final int t = kFeatureTags[rnd.below(kFeatureTags.length)];
      final int r = s.removeValue(t);
      out.add('remove ${hex(t, 8)} -> ${hx(r)}');
    } else if (op == 12) {
      copy.assign(s);
      out.add('copy eq=${copy.equals(s) ? 1 : 0}');
    } else if (op == 13) {
      final int r = s.shrink();
      out.add('shrink -> ${hx(r)}');
    } else if (op == 14) {
      if (rnd.below(4) == 0) {
        final int r = s.clear();
        out.add('clear -> ${hx(r)}');
      } else {
        out.add('eq ${s.equals(copy) ? 1 : 0} ${copy.equals(s) ? 1 : 0}');
      }
    } else {
      final BLFontFeatureSettings t = BLFontFeatureSettings();
      final BLFontFeatureSettingsView view = BLFontFeatureSettingsView();
      s.getView(view);
      for (int i = 0; i < view.size; i++) {
        t.setValue(view.data[i * 2], view.data[i * 2 + 1]);
      }
      out.add('rebuild eq=${t.equals(s) ? 1 : 0} ${s.equals(t) ? 1 : 0}');
    }
    out.add(featureSettingsLine(s));
  }
  return out;
}

List<String> runVariationSettings(int seed) {
  final List<String> out = <String>[];
  final Rnd rnd = Rnd(seed);
  final BLFontVariationSettings s = BLFontVariationSettings();
  final BLFontVariationSettings copy = BLFontVariationSettings();
  for (int step = 0; step < 25; step++) {
    final int op = rnd.below(16);
    if (op < 9) {
      final int t = kVariationTags[rnd.below(kVariationTags.length)];
      final double value = kVariationValues[rnd.below(kVariationValues.length)];
      final int r = s.setValue(t, value);
      out.add('set ${hex(t, 8)} ${hex(bits32(value), 8)} -> ${hx(r)}');
    } else if (op < 12) {
      final int t = kVariationTags[rnd.below(kVariationTags.length)];
      final int r = s.removeValue(t);
      out.add('remove ${hex(t, 8)} -> ${hx(r)}');
    } else if (op == 12) {
      copy.assign(s);
      out.add('copy eq=${copy.equals(s) ? 1 : 0}');
    } else if (op == 13) {
      final int r = s.shrink();
      out.add('shrink -> ${hx(r)}');
    } else if (op == 14) {
      if (rnd.below(4) == 0) {
        final int r = s.clear();
        out.add('clear -> ${hx(r)}');
      } else {
        out.add('eq ${s.equals(copy) ? 1 : 0} ${copy.equals(s) ? 1 : 0}');
      }
    } else {
      final BLFontVariationSettings t = BLFontVariationSettings();
      final BLFontVariationSettingsView view = BLFontVariationSettingsView();
      s.getView(view);
      for (int i = 0; i < view.size; i++) {
        t.setValue(view[i].tag, view[i].value);
      }
      out.add('rebuild eq=${t.equals(s) ? 1 : 0} ${s.equals(t) ? 1 : 0}');
    }
    out.add(variationSettingsLine(s));
  }
  return out;
}

// Fonts
// =====

final Map<String, (String, int)> kFonts = <String, (String, int)>{
  'abeezee': ('test/data/fonts/ABeeZee-Regular.ttf', 0),
  'arial': ('/System/Library/Fonts/Supplemental/Arial.ttf', 0),
  'verdana': ('/System/Library/Fonts/Supplemental/Verdana.ttf', 0),
  'times': ('/System/Library/Fonts/Supplemental/Times New Roman.ttf', 0),
  'georgia': ('/System/Library/Fonts/Supplemental/Georgia.ttf', 0),
  'helvetica0': ('/System/Library/Fonts/Helvetica.ttc', 0),
  'helvetica1': ('/System/Library/Fonts/Helvetica.ttc', 1),
  'adlam': ('/System/Library/Fonts/Supplemental/NotoSansAdlam-Regular.ttf', 0),
  'javanese': (
    '/System/Library/Fonts/Supplemental/NotoSansJavanese-Regular.otf',
    0
  ),
  'tifinagh': (
    '/System/Library/Fonts/Supplemental/NotoSansTifinagh-Regular.otf',
    0
  ),
  'stixgeneral': ('/System/Library/Fonts/Supplemental/STIXGeneral.otf', 0),
  'stixtwomath': ('/System/Library/Fonts/Supplemental/STIXTwoMath.otf', 0),
  'lastresort': ('/System/Library/Fonts/LastResort.otf', 0),
  'sfns': ('/System/Library/Fonts/SFNS.ttf', 0),
};

const List<String> kTexts = <String>[
  'Hello, World!',
  'office affluent fjord ffi ffl fi fl',
  'AVATAR WAVE To Ta Yo LT Wa P. F,',
  '1/2 3/4 0123456789 #\$%&@',
  '\u{DC}n\u{EF}c\u{F6}d\u{E9} \u{E0}\u{E9}\u{EE}\u{F5}\u{FC} '
      '\u{DF}\u{E6}\u{153} \u{11E}\u{15E}',
  '\u{A9B2}\u{A98F}\u{A9C0}\u{A9B1}\u{A9AB}\u{A997}\u{A9AE} '
      '\u{A9A7}\u{A9B8}\u{A9A4}\u{A9BC}',
  '\u{1E900}\u{1E901}\u{1E902}\u{1E903} \u{1E922}\u{1E923}\u{1E924}\u{1E944}',
  '\u{2D30}\u{2D31}\u{2D32} \u{2D59}\u{2D4D}\u{2D62}',
  '\u{2211}\u{222B} x\u{B2} \u{2264} \u{3B1}\u{3B2}\u{3B3} \u{2192} \u{221E}',
  'a\u{301} e\u{308} n\u{303} A\u{30A}',
];

final List<(String, List<int>, List<int>)> kFeatureSets =
    <(String, List<int>, List<int>)>[
  ('default', <int>[], <int>[]),
  ('noliga', <int>[tag('liga')], <int>[0]),
  ('nokern', <int>[tag('kern')], <int>[0]),
  ('smcp', <int>[tag('smcp')], <int>[1]),
  ('frac_onum', <int>[tag('frac'), tag('onum')], <int>[1, 1]),
  ('dlig_salt', <int>[tag('dlig'), tag('salt')], <int>[1, 1]),
  (
    'none',
    <int>[tag('liga'), tag('kern'), tag('calt'), tag('clig')],
    <int>[0, 0, 0, 0]
  ),
];

String hexBytes(BLString s) {
  final StringBuffer sb = StringBuffer();
  for (int i = 0; i < s.size; i++) {
    sb.write(hex(s.data[i], 2));
  }
  return sb.toString();
}

String tagsLine(String name, BLArray<int> tags) {
  final StringBuffer sb = StringBuffer('$name ${tags.size}');
  for (int i = 0; i < tags.size; i++) {
    sb.write(' ${hex(tags.at(i), 8)}');
  }
  return sb.toString();
}

int pathHash(BLPath p) {
  final Hash h = Hash();
  final int n = p.size;
  final Uint8List cmd = p.commandData;
  final Float64List vtx = p.vertexData;
  h.u32(n);
  for (int i = 0; i < n; i++) {
    h.byte(cmd[i]);
    h.f64(vtx[i * 2]);
    h.f64(vtx[i * 2 + 1]);
  }
  return h.h;
}

String pathLine(BLPath p) {
  final StringBuffer sb = StringBuffer('path ${p.size}');
  for (int i = 0; i < p.size; i++) {
    sb.write(' ${p.commandData[i]}:${hex64(bits64(p.vertexData[i * 2]))},'
        '${hex64(bits64(p.vertexData[i * 2 + 1]))}');
  }
  return sb.toString();
}

String sizeDec(int v) => v == blSizeMax ? '-1' : '$v';

void dumpFaceInfo(BLFontFace face, List<String> out) {
  final BLFontFaceInfo fi = face.faceInfo;
  out.add('face type=${fi.faceType} outline=${fi.outlineType} '
      'glyphs=${fi.glyphCount} revision=${hex(fi.revision, 8)} '
      'index=${fi.faceIndex} flags=${hex(fi.faceFlags, 8)} '
      'diag=${hex(fi.diagFlags, 8)} weight=${face.weight} '
      'stretch=${face.stretch} style=${face.style}');

  out.add('names full=${hexBytes(face.fullName)} '
      'family=${hexBytes(face.familyName)} '
      'subfamily=${hexBytes(face.subfamilyName)} '
      'ps=${hexBytes(face.postScriptName)}');

  final BLFontDesignMetrics dm = face.designMetrics;
  final BLBoxI bb = dm.glyphBoundingBox;
  out.add('dm ${dm.unitsPerEm} ${dm.lowestPpem} ${dm.lineGap} ${dm.xHeight} '
      '${dm.capHeight} ${dm.ascent} ${dm.vAscent} ${dm.descent} '
      '${dm.vDescent} ${dm.hMinLsb} ${dm.vMinLsb} ${dm.hMinTsb} '
      '${dm.vMinTsb} ${dm.hMaxAdvance} ${dm.vMaxAdvance} '
      '[${bb.x0} ${bb.y0} ${bb.x1} ${bb.y1}] ${dm.underlinePosition} '
      '${dm.underlineThickness} ${dm.strikethroughPosition} '
      '${dm.strikethroughThickness}');

  final BLFontCoverageInfo ci = face.coverageInfo;
  final BLFontPanoseInfo pi = face.panoseInfo;
  final StringBuffer sb = StringBuffer('coverage ${hex(ci.data[0], 8)} '
      '${hex(ci.data[1], 8)} ${hex(ci.data[2], 8)} ${hex(ci.data[3], 8)} '
      'panose');
  for (int i = 0; i < 10; i++) {
    sb.write(' ${hex(pi.data[i], 2)}');
  }
  out.add(sb.toString());

  final BLArray<int> tags = BLArray.uint32();
  face.getScriptTags(tags);
  out.add(tagsLine('scripts', tags));
  face.getFeatureTags(tags);
  out.add(tagsLine('features', tags));
  face.getVariationTags(tags);
  out.add(tagsLine('variations', tags));

  final OTFaceImpl ot = face.impl as OTFaceImpl;
  out.add('ot flags=${hex(ot.otFlags, 8)} cmap_format=${ot.cmapFormat} '
      'cmap_entry=${ot.cmap.encoding.offset},${ot.cmap.encoding.entryCount} '
      'gsub=${ot.layout.gsub.lookupCount},${ot.layout.gsub.featureCount} '
      'gpos=${ot.layout.gpos.lookupCount},${ot.layout.gpos.featureCount} '
      'kern=${ot.kern.collection[0].groups.length},'
      '${ot.kern.collection[1].groups.length} '
      'metrics=${ot.metrics.longMetricCount[0]},${ot.metrics.lsbArraySize[0]},'
      '${ot.metrics.longMetricCount[1]},${ot.metrics.lsbArraySize[1]}');

  final BLBitSet coverage = BLBitSet();
  final int r = face.getCharacterCoverage(coverage);
  final Hash h = Hash();
  final BLBitSetWordIterator it = BLBitSetWordIterator(coverage);
  for (;;) {
    final int word = it.nextWord();
    if (word == 0) break;
    h.u32(it.bitIndex);
    h.u32(word);
  }
  out.add('charcoverage ${hx(r)} ${coverage.cardinality} ${hex64(h.h)}');
}

void dumpCMap(BLFont font, bool full, List<String> out) {
  const List<List<int>> kRanges = <List<int>>[
    <int>[0x0000, 0x3000],
    <int>[0xA900, 0xA9E0],
    <int>[0xFB00, 0xFB10],
    <int>[0xFFF0, 0x10000],
    <int>[0x1D400, 0x1D500],
    <int>[0x1E900, 0x1E960],
    <int>[0x10FFF0, 0x110010],
  ];
  for (final List<int> range in kRanges) {
    for (int base = range[0]; base < range[1]; base += 256) {
      final int n = range[1] - base < 256 ? range[1] - base : 256;
      final Uint32List text = Uint32List(n);
      for (int i = 0; i < n; i++) {
        text[i] = base + i;
      }
      final BLGlyphBuffer gb = BLGlyphBuffer();
      gb.setUtf32Text(text, n);
      final BLGlyphMappingState state = BLGlyphMappingState();
      final int r = font.mapTextToGlyphs(gb, state);
      final Hash h = Hash();
      int mapped = 0;
      for (int i = 0; i < gb.size; i++) {
        h.u32(gb.content[i]);
        if (gb.content[i] != 0) mapped++;
      }
      final StringBuffer sb = StringBuffer('cmap ${hex(base, 6)} ${hx(r)} '
          'size=${gb.size} flags=${hex(gb.flags, 8)} '
          'state=${state.glyphCount},${sizeDec(state.undefinedFirst)},'
          '${state.undefinedCount} mapped=$mapped ${hex64(h.h)}');
      if (full && (base == 0 || base == 0x100)) {
        for (int i = 0; i < gb.size; i++) {
          sb.write(' ${hx(gb.content[i])}');
        }
      }
      out.add(sb.toString());
    }
  }
}

void dumpGlyphs(BLFont font, BLFont font2, int glyphCount, List<String> out) {
  for (int base = 0; base < glyphCount; base += 64) {
    final int n = glyphCount - base < 64 ? glyphCount - base : 64;
    final Uint32List ids = Uint32List(n);
    for (int i = 0; i < n; i++) {
      ids[i] = base + i;
    }
    final Int32List pl = Int32List(n * 4);
    final List<BLBoxI> boxes = List<BLBoxI>.generate(n, (_) => BLBoxI());
    final int r1 = font.getGlyphAdvances(ids, 0, 1, pl, n);
    final int r2 = font.getGlyphBounds(ids, 0, 1, boxes, n);
    final Hash h = Hash();
    for (int i = 0; i < n; i++) {
      h.u32(pl[i * 4]);
      h.u32(pl[i * 4 + 1]);
      h.u32(pl[i * 4 + 2]);
      h.u32(pl[i * 4 + 3]);
      h.u32(boxes[i].x0);
      h.u32(boxes[i].y0);
      h.u32(boxes[i].x1);
      h.u32(boxes[i].y1);
    }
    final StringBuffer sb =
        StringBuffer('metrics ${hx(base)} ${hx(r1)} ${hx(r2)} ${hex64(h.h)}');
    if (base == 0) {
      for (int i = 0; i < (n < 16 ? n : 16); i++) {
        sb.write(' ${pl[i * 4 + 2]},${pl[i * 4 + 3]}[${boxes[i].x0},'
            '${boxes[i].y0},${boxes[i].x1},${boxes[i].y1}]');
      }
    }
    out.add(sb.toString());
  }

  final int step = glyphCount ~/ 100 > 1 ? glyphCount ~/ 100 : 1;
  final BLMatrix2D m = BLMatrix2D.makeRotation(0.3, 10.0, -20.0);
  m.scale(1.25, 0.75);
  m.translate(3.5, -7.25);
  int fullDumps = 0;
  final List<int> gids = <int>[];
  for (int gid = 0; gid < glyphCount; gid += step) {
    gids.add(gid);
  }
  gids.addAll(<int>[glyphCount - 1, glyphCount, glyphCount + 1, 0xFFFF]);
  for (final int gid in gids) {
    final BLPath p1 = BLPath();
    final BLPath p2 = BLPath();
    final int r1 = font.getGlyphOutlines(gid, p1);
    final int r2 = font2.getGlyphOutlines(gid, p2, userTransform: m);
    out.add('outline ${hx(gid)} ${hx(r1)} ${p1.size} ${hex64(pathHash(p1))} '
        '${hx(r2)} ${p2.size} ${hex64(pathHash(p2))}');
    if (fullDumps < 2 && p1.size >= 8 && p1.size <= 40) {
      out.add(pathLine(p1));
      fullDumps++;
    }
  }
}

void dumpShaping(BLFontFace face, bool full, List<String> out) {
  for (int fsIndex = 0; fsIndex < kFeatureSets.length; fsIndex++) {
    final (String name, List<int> tags, List<int> values) =
        kFeatureSets[fsIndex];
    final BLFontFeatureSettings settings = BLFontFeatureSettings();
    for (int i = 0; i < tags.length; i++) {
      settings.setValue(tags[i], values[i]);
    }

    final BLFont font = BLFont();
    font.createFromFace(face, 20.0, settings);

    for (int t = 0; t < kTexts.length; t++) {
      final BLGlyphBuffer gb = BLGlyphBuffer();
      gb.setUtf8Text(kTexts[t]);
      final int r = font.shape(gb);
      final StringBuffer sb = StringBuffer('shape $name $t ${hx(r)} '
          'size=${gb.size} flags=${hex(gb.flags, 8)} '
          'ptype=${gb.glyphRun.placementType}');
      final Int32List? pd = gb.placementData;
      final Hash h = Hash();
      for (int i = 0; i < gb.size; i++) {
        h.u32(gb.content[i]);
        h.u32(gb.clusterAt(i));
        if (pd != null) {
          h.u32(pd[i * 4]);
          h.u32(pd[i * 4 + 1]);
          h.u32(pd[i * 4 + 2]);
          h.u32(pd[i * 4 + 3]);
        }
      }
      sb.write(' ${hex64(h.h)}');
      if (fsIndex == 0 || full) {
        for (int i = 0; i < gb.size; i++) {
          sb.write(' ${hx(gb.content[i])}:${hx(gb.clusterAt(i))}');
          if (pd != null) {
            sb.write('@${pd[i * 4]},${pd[i * 4 + 1]},${pd[i * 4 + 2]},'
                '${pd[i * 4 + 3]}');
          }
        }
      }
      out.add(sb.toString());

      if (fsIndex == 0) {
        final BLTextMetrics tm = BLTextMetrics();
        final int r2 = font.getTextMetrics(gb, tm);
        out.add('textmetrics ${hx(r2)} '
            '${hex64(bits64(tm.advance.x))} ${hex64(bits64(tm.advance.y))} '
            '${hex64(bits64(tm.leadingBearing.x))} '
            '${hex64(bits64(tm.leadingBearing.y))} '
            '${hex64(bits64(tm.trailingBearing.x))} '
            '${hex64(bits64(tm.trailingBearing.y))} '
            '${hex64(bits64(tm.boundingBox.x0))} '
            '${hex64(bits64(tm.boundingBox.y0))} '
            '${hex64(bits64(tm.boundingBox.x1))} '
            '${hex64(bits64(tm.boundingBox.y1))}');

        final BLPath p = BLPath();
        final BLMatrix2D m = BLMatrix2D.makeTranslation(5.0, 30.0);
        final int r3 =
            font.getGlyphRunOutlines(gb.glyphRun, p, userTransform: m);
        out.add('runoutline ${hx(r3)} ${p.size} ${hex64(pathHash(p))}');
      }
    }
  }
}

/// Returns the lines of a font section, or null when the font file isn't
/// the one used upstream (missing or different).
List<String>? dumpFont(String label, List<String> expected) {
  final (String path, int faceIndex) = kFonts[label]!;
  final List<String> out = <String>['=== font $label $faceIndex'];

  final File file = File(path);
  if (!file.existsSync()) return null;
  final Uint8List bytes = file.readAsBytesSync();

  final Hash fh = Hash();
  for (int i = 0; i < bytes.length; i++) {
    fh.byte(bytes[i]);
  }
  final String fileLine = 'file ${bytes.length} ${hex64(fh.h)}';
  if (expected.length < 2 || expected[1] != fileLine) return null;
  out.add(fileLine);

  final BLArray<int> data = BLArray.uint8();
  data.assignData(BLArrayView.ofBytes(bytes, bytes.length));

  final BLFontData fontData = BLFontData();
  int r = fontData.createFromDataArray(data);
  out.add('data ${hx(r)} faces=${fontData.faceCount} '
      'flags=${hx(fontData.flags)} type=${fontData.faceType}');

  final BLArray<int> tableTags = BLArray.uint32();
  fontData.getTableTags(faceIndex, tableTags);
  out.add(tagsLine('tables', tableTags));

  final BLFontFace face = BLFontFace();
  r = face.createFromData(fontData, faceIndex);
  out.add('createface ${hx(r)}');
  if (r != 0) return out;

  dumpFaceInfo(face, out);

  final BLFont font = BLFont();
  font.createFromFace(face, face.unitsPerEm.toDouble());
  final BLFont font2 = BLFont();
  font2.createFromFace(face, 17.5);

  final BLFontMetrics fm = font2.metrics;
  final List<double> fmv = <double>[
    fm.size, fm.ascent, fm.vAscent, fm.descent, fm.vDescent, fm.lineGap, //
    fm.xHeight, fm.capHeight, fm.xMin, fm.yMin, fm.xMax, fm.yMax,
    fm.underlinePosition, fm.underlineThickness, fm.strikethroughPosition,
    fm.strikethroughThickness,
  ];
  final StringBuffer sb = StringBuffer('fontmetrics');
  for (final double v in fmv) {
    sb.write(' ${hex(bits32(v), 8)}');
  }
  final BLFontMatrix mx = font2.matrix;
  sb.write(' matrix ${hex64(bits64(mx.m00))} ${hex64(bits64(mx.m01))} '
      '${hex64(bits64(mx.m10))} ${hex64(bits64(mx.m11))}');
  out.add(sb.toString());

  dumpCMap(font, label == 'abeezee', out);
  dumpGlyphs(font, font2, face.glyphCount, out);
  dumpShaping(face, label == 'abeezee', out);
  return out;
}

List<String> dumpProof() {
  final BLGlyphBuffer gb = BLGlyphBuffer();
  gb.setGlyphs(Uint32List.fromList(<int>[1, 2, 3]), 3);
  final StringBuffer sb = StringBuffer('proof set_glyphs size=${gb.size}');
  for (int i = 0; i < gb.size; i++) {
    sb.write(' ${hx(gb.content[i])}');
  }
  return <String>['=== proof set_glyphs', sb.toString()];
}

void expectLines(List<String> actual, List<String> expected, String name) {
  final int n =
      actual.length < expected.length ? actual.length : expected.length;
  final Map<String, int> kinds = <String, int>{};
  final List<String> first = <String>[];
  for (int i = 0; i < n; i++) {
    if (actual[i] != expected[i]) {
      final String kind = expected[i].split(' ').first;
      kinds[kind] = (kinds[kind] ?? 0) + 1;
      if (first.length < 6) {
        first.add('  line ${i + 1}\n'
            '    expected: ${expected[i]}\n'
            '    actual:   ${actual[i]}');
      }
    }
  }
  if (kinds.isNotEmpty || actual.length != expected.length) {
    final int count = kinds.values.fold<int>(0, (int a, int b) => a + b);
    fail('$name: $count differing lines $kinds, line count '
        '${actual.length} (expected ${expected.length})\n${first.join('\n')}');
  }
}

void main() {
  final List<String> lines =
      File('test/data/blend2d_font.txt').readAsLinesSync();

  // Split into sections.
  final Map<String, List<String>> sections = <String, List<String>>{};
  final List<String> order = <String>[];
  List<String>? cur;
  for (final String line in lines) {
    if (line.startsWith('=== ')) {
      cur = <String>[line];
      sections[line] = cur;
      order.add(line);
    } else {
      cur!.add(line);
    }
  }

  group('feature settings', () {
    for (int seed = 1; seed <= 24; seed++) {
      test('seed $seed', () {
        final List<String> exp = sections['=== ffs $seed']!;
        expectLines(<String>['=== ffs $seed', ...runFeatureSettings(seed)], exp,
            'ffs $seed');
      });
    }
  });

  group('variation settings', () {
    for (int seed = 1; seed <= 16; seed++) {
      test('seed $seed', () {
        final List<String> exp = sections['=== fvs $seed']!;
        expectLines(<String>['=== fvs $seed', ...runVariationSettings(seed)],
            exp, 'fvs $seed');
      });
    }
  });

  group('fonts', () {
    for (final String header
        in order.where((String h) => h.startsWith('=== font '))) {
      final String label = header.split(' ')[2];
      final List<String> exp = sections[header]!;
      final bool missing = exp.length >= 2 && exp[1] == 'missing';
      test(label, () {
        final List<String>? actual = dumpFont(label, exp);
        if (actual == null) {
          markTestSkipped('font $label not available (or a different file)');
          return;
        }
        expectLines(actual, exp, label);
      }, skip: missing ? 'font missing when the data was generated' : false);
    }
  });

  test('proof set_glyphs (upstream reads uint32 ids with a 2-byte advance)',
      () {
    final List<String> exp = sections['=== proof set_glyphs']!;
    // Upstream: `1 20000 2`; the port reads one id per uint32_t.
    expect(exp[1], 'proof set_glyphs size=3 1 20000 2');
    expect(dumpProof()[1], 'proof set_glyphs size=3 1 2 3');
  });
}
