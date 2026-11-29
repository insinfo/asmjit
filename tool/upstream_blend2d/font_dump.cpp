// Records what upstream Blend2D's font engine computes (see
// test/blend2d/font_upstream_test.dart, which recomputes every line with the
// Dart port and requires identical output):
//
//   - BLFontFeatureSettings / BLFontVariationSettings: pseudo-random
//     sequences of set/remove/clear/shrink/copy operations printing the SSO
//     state (raw detail words), size, view and equality.
//   - For each font (the committed test/data/fonts/ABeeZee-Regular.ttf and,
//     when present, macOS system fonts; a font that isn't present prints a
//     `missing` line): file size and FNV-1a hash (tests skip fonts whose file
//     differs), face info, names, design metrics, coverage, panose, script/
//     feature/variation tags, character coverage, character to glyph mapping
//     of many code points, glyph advances and bounds, glyph outlines (vertex
//     hashes, a few full dumps) in design units and with a scaled/rotated
//     transform, font metrics, and shaping (BLFont::shape) of a set of
//     strings with several feature settings: glyph ids, clusters,
//     placements, text metrics and glyph run outlines.
//   - `proof` lines documenting upstream bugs the port fixes.
//
// Numbers are printed in hex, doubles/floats as their bit patterns.
//
// TrueType outlines: upstream selects a SIMD glyf decoder at runtime; the
// x86_64 (SSE4.2/AVX2) and scalar decoders agree, but the arm64 ASIMD one
// emits different vertices for degenerate contours. The port follows the
// scalar decoder, so the data is generated from a copy of upstream whose
// opentype/otglyf.cpp `GlyfImpl::init()` ends with
// `ot_face_impl->funcs.get_glyph_outlines = get_glyph_outlines;` (pass the
// copy as the third argument of build.sh); an unpatched x86_64 build gives
// identical output.
//
// Build with tool/upstream_blend2d/build.sh, then
// `dart run tool/gen_blend2d_data.dart <build-dir> font` (run from the
// repository root, the dump opens test/data/fonts/... relatively).

#include <blend2d/blend2d.h>
#include <blend2d/core/fontfeaturesettings_p.h>
#include <blend2d/core/fontvariationsettings_p.h>
#include <blend2d/core/glyphbuffer_p.h>
#include <blend2d/core/object_p.h>
#include <blend2d/opentype/otface_p.h>

#include <stdio.h>
#include <string.h>

// Random generator (the Dart test implements the same one).
struct Rnd {
  uint64_t state;
  explicit Rnd(uint64_t seed) : state(seed) {}
  uint32_t next() {
    state = state * 6364136223846793005ull + 1442695040888963407ull;
    return uint32_t(state >> 33);
  }
  uint32_t below(uint32_t n) { return next() % n; }
};

// FNV-1a 64 (the Dart test implements the same one).
struct Hash {
  uint64_t h = 0xCBF29CE484222325ull;
  void byte(uint32_t b) { h = (h ^ (b & 0xFFu)) * 0x100000001B3ull; }
  void u32(uint32_t v) { for (int i = 0; i < 4; i++) byte(v >> (i * 8)); }
  void u64(uint64_t v) { u32(uint32_t(v)); u32(uint32_t(v >> 32)); }
  void f64(double d) { uint64_t v; memcpy(&v, &d, 8); u64(v); }
};

static uint64_t bits64(double d) { uint64_t v; memcpy(&v, &d, 8); return v; }
static uint32_t bits32(float f) { uint32_t v; memcpy(&v, &f, 4); return v; }

static void print_string(const char* name, const BLString& s) {
  printf(" %s=", name);
  for (size_t i = 0; i < s.size(); i++)
    printf("%02X", uint8_t(s.data()[i]));
}

static void print_tags(const char* name, const BLArray<BLTag>& tags) {
  printf("%s %zu", name, tags.size());
  for (size_t i = 0; i < tags.size(); i++)
    printf(" %08X", tags[i]);
  printf("\n");
}

static uint64_t path_hash(const BLPath& p) {
  Hash h;
  size_t n = p.size();
  const uint8_t* cmd = p.command_data();
  const BLPoint* vtx = p.vertex_data();
  h.u32(uint32_t(n));
  for (size_t i = 0; i < n; i++) {
    h.byte(cmd[i]);
    h.f64(vtx[i].x);
    h.f64(vtx[i].y);
  }
  return h.h;
}

static void print_path(const BLPath& p) {
  size_t n = p.size();
  const uint8_t* cmd = p.command_data();
  const BLPoint* vtx = p.vertex_data();
  printf("path %zu", n);
  for (size_t i = 0; i < n; i++)
    printf(" %u:%016llX,%016llX", cmd[i], (unsigned long long)bits64(vtx[i].x), (unsigned long long)bits64(vtx[i].y));
  printf("\n");
}

// Feature & variation settings
// ============================

static const BLTag kFeatureTags[] = {
  BL_MAKE_TAG('k','e','r','n'), BL_MAKE_TAG('l','i','g','a'), BL_MAKE_TAG('c','l','i','g'),
  BL_MAKE_TAG('d','l','i','g'), BL_MAKE_TAG('s','m','c','p'), BL_MAKE_TAG('c','a','l','t'),
  BL_MAKE_TAG('s','s','0','1'), BL_MAKE_TAG('s','s','0','2'), BL_MAKE_TAG('s','s','2','0'),
  BL_MAKE_TAG('c','v','0','1'), BL_MAKE_TAG('c','v','9','9'), BL_MAKE_TAG('a','a','l','t'),
  BL_MAKE_TAG('s','a','l','t'), BL_MAKE_TAG('f','r','a','c'), BL_MAKE_TAG('z','e','r','o'),
  BL_MAKE_TAG('o','n','u','m'), BL_MAKE_TAG('x','x','x','x'), BL_MAKE_TAG('A','B','C','D'),
  BL_MAKE_TAG('a','b',' ',' '), BL_MAKE_TAG(1,'a','b','c'), BL_MAKE_TAG('c','a','s','e'),
  BL_MAKE_TAG('s','w','s','h'), BL_MAKE_TAG('r','v','r','n'), BL_MAKE_TAG('n','a','l','t')
};
static constexpr uint32_t kFeatureTagCount = sizeof(kFeatureTags) / sizeof(kFeatureTags[0]);

static const BLTag kVariationTags[] = {
  BL_MAKE_TAG('w','g','h','t'), BL_MAKE_TAG('w','d','t','h'), BL_MAKE_TAG('s','l','n','t'),
  BL_MAKE_TAG('i','t','a','l'), BL_MAKE_TAG('o','p','s','z'), BL_MAKE_TAG('X','H','G','T'),
  BL_MAKE_TAG('a','b','c','d'), BL_MAKE_TAG(2,'a','b','c')
};
static constexpr uint32_t kVariationTagCount = sizeof(kVariationTags) / sizeof(kVariationTags[0]);

static const uint32_t kFeatureValues[] = { 0, 1, 2, 3, 15, 16, 255, 256, 65535, 65536, 7 };
static const float kVariationValues[] = { 0.0f, 1.0f, 0.5f, -1.0f, 2.0f, 400.0f, 65535.0f, 65536.0f, 0.25f };

static void print_feature_settings(const BLFontFeatureSettings& s) {
  if (s._d.sso())
    printf("ffs sso=1 d=%08X,%08X,%08X,%08X size=%zu", s._d.u32_data[0], s._d.u32_data[1], s._d.u32_data[2], s._d.u32_data[3], s.size());
  else
    printf("ffs sso=0 info=%08X size=%zu cap=%zu", s._d.u32_data[3], s.size(), s.capacity());
  BLFontFeatureSettingsView view;
  s.get_view(&view);
  printf(" view");
  for (size_t i = 0; i < view.size; i++)
    printf(" %08X=%X", view.data[i].tag, view.data[i].value);
  Hash h;
  for (uint32_t i = 0; i < kFeatureTagCount; i++) {
    h.u32(s.get_value(kFeatureTags[i]));
    h.byte(s.has_value(kFeatureTags[i]));
  }
  printf(" get %016llX\n", (unsigned long long)h.h);
}

static void print_variation_settings(const BLFontVariationSettings& s) {
  if (s._d.sso())
    printf("fvs sso=1 d=%08X,%08X,%08X,%08X size=%zu", s._d.u32_data[0], s._d.u32_data[1], s._d.u32_data[2], s._d.u32_data[3], s.size());
  else
    printf("fvs sso=0 info=%08X size=%zu cap=%zu", s._d.u32_data[3], s.size(), s.capacity());
  BLFontVariationSettingsView view;
  s.get_view(&view);
  printf(" view");
  for (size_t i = 0; i < view.size; i++)
    printf(" %08X=%08X", view.data[i].tag, bits32(view.data[i].value));
  Hash h;
  for (uint32_t i = 0; i < kVariationTagCount; i++) {
    h.u32(bits32(s.get_value(kVariationTags[i])));
    h.byte(s.has_value(kVariationTags[i]));
  }
  printf(" get %016llX\n", (unsigned long long)h.h);
}

static void dump_feature_settings() {
  for (uint32_t seed = 1; seed <= 24; seed++) {
    printf("=== ffs %u\n", seed);
    Rnd rnd(seed);
    BLFontFeatureSettings s;
    BLFontFeatureSettings copy;
    for (uint32_t step = 0; step < 30; step++) {
      uint32_t op = rnd.below(16);
      BLResult r = BL_SUCCESS;
      if (op < 9) {
        BLTag tag = kFeatureTags[rnd.below(kFeatureTagCount)];
        uint32_t value = kFeatureValues[rnd.below(sizeof(kFeatureValues) / sizeof(kFeatureValues[0]))];
        r = s.set_value(tag, value);
        printf("set %08X %X -> %X\n", tag, value, r);
      }
      else if (op < 12) {
        BLTag tag = kFeatureTags[rnd.below(kFeatureTagCount)];
        r = s.remove_value(tag);
        printf("remove %08X -> %X\n", tag, r);
      }
      else if (op == 12) {
        copy = s;
        printf("copy eq=%d\n", int(copy.equals(s)));
      }
      else if (op == 13) {
        r = bl_font_feature_settings_shrink(&s);
        printf("shrink -> %X\n", r);
      }
      else if (op == 14) {
        if (rnd.below(4) == 0) {
          r = s.clear();
          printf("clear -> %X\n", r);
        }
        else {
          printf("eq %d %d\n", int(s.equals(copy)), int(copy.equals(s)));
        }
      }
      else {
        BLFontFeatureSettings t;
        BLFontFeatureSettingsView view;
        s.get_view(&view);
        for (size_t i = 0; i < view.size; i++)
          t.set_value(view.data[i].tag, view.data[i].value);
        printf("rebuild eq=%d %d\n", int(t.equals(s)), int(s.equals(t)));
      }
      print_feature_settings(s);
    }
  }
}

static void dump_variation_settings() {
  for (uint32_t seed = 1; seed <= 16; seed++) {
    printf("=== fvs %u\n", seed);
    Rnd rnd(seed);
    BLFontVariationSettings s;
    BLFontVariationSettings copy;
    for (uint32_t step = 0; step < 25; step++) {
      uint32_t op = rnd.below(16);
      BLResult r = BL_SUCCESS;
      if (op < 9) {
        BLTag tag = kVariationTags[rnd.below(kVariationTagCount)];
        float value = kVariationValues[rnd.below(sizeof(kVariationValues) / sizeof(kVariationValues[0]))];
        r = s.set_value(tag, value);
        printf("set %08X %08X -> %X\n", tag, bits32(value), r);
      }
      else if (op < 12) {
        BLTag tag = kVariationTags[rnd.below(kVariationTagCount)];
        r = s.remove_value(tag);
        printf("remove %08X -> %X\n", tag, r);
      }
      else if (op == 12) {
        copy = s;
        printf("copy eq=%d\n", int(copy.equals(s)));
      }
      else if (op == 13) {
        r = bl_font_variation_settings_shrink(&s);
        printf("shrink -> %X\n", r);
      }
      else if (op == 14) {
        if (rnd.below(4) == 0) {
          r = s.clear();
          printf("clear -> %X\n", r);
        }
        else {
          printf("eq %d %d\n", int(s.equals(copy)), int(copy.equals(s)));
        }
      }
      else {
        BLFontVariationSettings t;
        BLFontVariationSettingsView view;
        s.get_view(&view);
        for (size_t i = 0; i < view.size; i++)
          t.set_value(view.data[i].tag, view.data[i].value);
        printf("rebuild eq=%d %d\n", int(t.equals(s)), int(s.equals(t)));
      }
      print_variation_settings(s);
    }
  }
}

// Fonts
// =====

struct FontEntry {
  const char* label;
  const char* path;
  uint32_t face_index;
};

static const FontEntry kFonts[] = {
  { "abeezee", "test/data/fonts/ABeeZee-Regular.ttf", 0 },
  { "arial", "/System/Library/Fonts/Supplemental/Arial.ttf", 0 },
  { "verdana", "/System/Library/Fonts/Supplemental/Verdana.ttf", 0 },
  { "times", "/System/Library/Fonts/Supplemental/Times New Roman.ttf", 0 },
  { "georgia", "/System/Library/Fonts/Supplemental/Georgia.ttf", 0 },
  { "helvetica0", "/System/Library/Fonts/Helvetica.ttc", 0 },
  { "helvetica1", "/System/Library/Fonts/Helvetica.ttc", 1 },
  { "adlam", "/System/Library/Fonts/Supplemental/NotoSansAdlam-Regular.ttf", 0 },
  { "javanese", "/System/Library/Fonts/Supplemental/NotoSansJavanese-Regular.otf", 0 },
  { "tifinagh", "/System/Library/Fonts/Supplemental/NotoSansTifinagh-Regular.otf", 0 },
  { "stixgeneral", "/System/Library/Fonts/Supplemental/STIXGeneral.otf", 0 },
  { "stixtwomath", "/System/Library/Fonts/Supplemental/STIXTwoMath.otf", 0 },
  { "lastresort", "/System/Library/Fonts/LastResort.otf", 0 },
  { "sfns", "/System/Library/Fonts/SFNS.ttf", 0 }
};

// Shaping inputs (UTF-8).
static const char* const kTexts[] = {
  "Hello, World!",
  "office affluent fjord ffi ffl fi fl",
  "AVATAR WAVE To Ta Yo LT Wa P. F,",
  "1/2 3/4 0123456789 #$%&@",
  "\xC3\x9Cn\xC3\xAF""c\xC3\xB6""d\xC3\xA9 \xC3\xA0\xC3\xA9\xC3\xAE\xC3\xB5\xC3\xBC \xC3\x9F\xC3\xA6\xC5\x93 \xC4\x9E\xC5\x9E",
  "\xEA\xA6\xB2\xEA\xA6\x8F\xEA\xA7\x80\xEA\xA6\xB1\xEA\xA6\xAB\xEA\xA6\x97\xEA\xA6\xAE \xEA\xA6\xA7\xEA\xA6\xB8\xEA\xA6\xA4\xEA\xA6\xBC",
  "\xF0\x9E\xA4\x80\xF0\x9E\xA4\x81\xF0\x9E\xA4\x82\xF0\x9E\xA4\x83 \xF0\x9E\xA4\xA2\xF0\x9E\xA4\xA3\xF0\x9E\xA4\xA4\xF0\x9E\xA5\x84",
  "\xE2\xB4\xB0\xE2\xB4\xB1\xE2\xB4\xB2 \xE2\xB5\x99\xE2\xB5\x8D\xE2\xB5\xA2",
  "\xE2\x88\x91\xE2\x88\xAB x\xC2\xB2 \xE2\x89\xA4 \xCE\xB1\xCE\xB2\xCE\xB3 \xE2\x86\x92 \xE2\x88\x9E",
  "a\xCC\x81 e\xCC\x88 n\xCC\x83 A\xCC\x8A"
};
static constexpr uint32_t kTextCount = sizeof(kTexts) / sizeof(kTexts[0]);

struct FeatureSet {
  const char* name;
  uint32_t count;
  BLTag tags[4];
  uint32_t values[4];
};

static const FeatureSet kFeatureSets[] = {
  { "default", 0, {}, {} },
  { "noliga", 1, { BL_MAKE_TAG('l','i','g','a') }, { 0 } },
  { "nokern", 1, { BL_MAKE_TAG('k','e','r','n') }, { 0 } },
  { "smcp", 1, { BL_MAKE_TAG('s','m','c','p') }, { 1 } },
  { "frac_onum", 2, { BL_MAKE_TAG('f','r','a','c'), BL_MAKE_TAG('o','n','u','m') }, { 1, 1 } },
  { "dlig_salt", 2, { BL_MAKE_TAG('d','l','i','g'), BL_MAKE_TAG('s','a','l','t') }, { 1, 1 } },
  { "none", 4, { BL_MAKE_TAG('l','i','g','a'), BL_MAKE_TAG('k','e','r','n'), BL_MAKE_TAG('c','a','l','t'), BL_MAKE_TAG('c','l','i','g') }, { 0, 0, 0, 0 } }
};
static constexpr uint32_t kFeatureSetCount = sizeof(kFeatureSets) / sizeof(kFeatureSets[0]);

static bool read_file(const char* path, BLArray<uint8_t>& out) {
  FILE* f = fopen(path, "rb");
  if (!f)
    return false;
  uint8_t buf[65536];
  size_t n;
  while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
    out.append_data(buf, n);
  fclose(f);
  return true;
}

static void dump_face_info(const BLFontFace& face) {
  using namespace bl::OpenType;
  const BLFontFaceInfo& fi = face.face_info();
  printf("face type=%u outline=%u glyphs=%u revision=%08X index=%u flags=%08X diag=%08X weight=%u stretch=%u style=%u\n",
    fi.face_type, fi.outline_type, fi.glyph_count, fi.revision, fi.face_index, fi.face_flags, fi.diag_flags,
    face.weight(), face.stretch(), face.style());

  printf("names");
  print_string("full", face.full_name());
  print_string("family", face.family_name());
  print_string("subfamily", face.subfamily_name());
  print_string("ps", face.post_script_name());
  printf("\n");

  const BLFontDesignMetrics& dm = face.design_metrics();
  printf("dm %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d [%d %d %d %d] %d %d %d %d\n",
    dm.units_per_em, dm.lowest_ppem, dm.line_gap, dm.x_height, dm.cap_height,
    dm.ascent, dm.v_ascent, dm.descent, dm.v_descent,
    dm.h_min_lsb, dm.v_min_lsb, dm.h_min_tsb, dm.v_min_tsb, dm.h_max_advance, dm.v_max_advance,
    dm.glyph_bounding_box.x0, dm.glyph_bounding_box.y0, dm.glyph_bounding_box.x1, dm.glyph_bounding_box.y1,
    dm.underline_position, dm.underline_thickness, dm.strikethrough_position, dm.strikethrough_thickness);

  const BLFontCoverageInfo& ci = face.coverage_info();
  const BLFontPanoseInfo& pi = face.panose_info();
  printf("coverage %08X %08X %08X %08X panose", ci.data[0], ci.data[1], ci.data[2], ci.data[3]);
  for (uint32_t i = 0; i < 10; i++)
    printf(" %02X", pi.data[i]);
  printf("\n");

  BLArray<BLTag> tags;
  face.get_script_tags(&tags);
  print_tags("scripts", tags);
  face.get_feature_tags(&tags);
  print_tags("features", tags);
  face.get_variation_tags(&tags);
  print_tags("variations", tags);

  // Internal OpenType data (helps to locate differences).
  const OTFaceImpl* ot = bl::FontFaceInternal::get_impl<OTFaceImpl>(&face);
  printf("ot flags=%08X cmap_format=%u cmap_entry=%u,%u gsub=%u,%u gpos=%u,%u kern=%zu,%zu metrics=%u,%u,%u,%u\n",
    uint32_t(ot->ot_flags), ot->cmap_format, ot->cmap.encoding.offset, ot->cmap.encoding.entry_count,
    ot->layout.gsub().lookup_count, ot->layout.gsub().feature_count,
    ot->layout.gpos().lookup_count, ot->layout.gpos().feature_count,
    ot->kern.collection[0].groups.size(), ot->kern.collection[1].groups.size(),
    ot->metrics.long_metric_count[0], ot->metrics.lsb_array_size[0],
    ot->metrics.long_metric_count[1], ot->metrics.lsb_array_size[1]);

  BLBitSet coverage;
  BLResult r = face.get_character_coverage(&coverage);
  Hash h;
  BLBitSetWordIterator it(coverage);
  while (uint32_t word = it.next_word()) {
    h.u32(it.bit_index());
    h.u32(word);
  }
  printf("charcoverage %X %u %016llX\n", r, coverage.cardinality(), (unsigned long long)h.h);
}

static void dump_cmap(const BLFont& font, bool full) {
  // Every code point in [0, 0x3000) in blocks of 256 (hash + mapped count),
  // the full mapping of [0x20, 0x180) and selected higher ranges.
  static const uint32_t kRanges[][2] = {
    { 0x0000, 0x3000 }, { 0xA900, 0xA9E0 }, { 0xFB00, 0xFB10 }, { 0xFFF0, 0x10000 },
    { 0x1D400, 0x1D500 }, { 0x1E900, 0x1E960 }, { 0x10FFF0, 0x110010 }
  };
  for (const auto& range : kRanges) {
    for (uint32_t base = range[0]; base < range[1]; base += 256) {
      uint32_t n = bl_min<uint32_t>(256, range[1] - base);
      uint32_t text[256];
      for (uint32_t i = 0; i < n; i++)
        text[i] = base + i;
      BLGlyphBuffer gb;
      gb.set_utf32_text(text, n);
      BLGlyphMappingState state {};
      BLResult r = font.map_text_to_glyphs(gb, state);
      Hash h;
      uint32_t mapped = 0;
      for (uint32_t i = 0; i < gb.size(); i++) {
        h.u32(gb.content()[i]);
        mapped += gb.content()[i] != 0;
      }
      printf("cmap %06X %X size=%zu flags=%08X state=%zu,%zd,%zu mapped=%u %016llX",
        base, r, gb.size(), gb.flags(), state.glyph_count, ssize_t(state.undefined_first), state.undefined_count,
        mapped, (unsigned long long)h.h);
      if (full && (base == 0 || base == 0x100)) {
        for (uint32_t i = 0; i < gb.size(); i++)
          printf(" %X", gb.content()[i]);
      }
      printf("\n");
    }
  }
}

static void dump_glyphs(const BLFont& font, const BLFont& font2, uint32_t glyph_count) {
  // Advances and bounds of all glyphs (hashed in groups of 64).
  for (uint32_t base = 0; base < glyph_count; base += 64) {
    uint32_t n = bl_min<uint32_t>(64, glyph_count - base);
    uint32_t ids[64];
    for (uint32_t i = 0; i < n; i++)
      ids[i] = base + i;
    BLGlyphPlacement pl[64];
    BLBoxI boxes[64];
    BLResult r1 = font.get_glyph_advances(ids, sizeof(uint32_t), pl, n);
    BLResult r2 = font.get_glyph_bounds(ids, sizeof(uint32_t), boxes, n);
    Hash h;
    for (uint32_t i = 0; i < n; i++) {
      h.u32(pl[i].placement.x); h.u32(pl[i].placement.y);
      h.u32(pl[i].advance.x); h.u32(pl[i].advance.y);
      h.u32(boxes[i].x0); h.u32(boxes[i].y0); h.u32(boxes[i].x1); h.u32(boxes[i].y1);
    }
    printf("metrics %X %X %X %016llX", base, r1, r2, (unsigned long long)h.h);
    if (base == 0) {
      for (uint32_t i = 0; i < bl_min<uint32_t>(n, 16); i++)
        printf(" %d,%d[%d,%d,%d,%d]", pl[i].advance.x, pl[i].advance.y, boxes[i].x0, boxes[i].y0, boxes[i].x1, boxes[i].y1);
    }
    printf("\n");
  }

  // Outlines: about 400 glyphs spread over the font (all of them for small
  // fonts) in design units, and with a transform at another size.
  uint32_t step = bl_max<uint32_t>(1, glyph_count / 100);
  BLMatrix2D m = BLMatrix2D::make_rotation(0.3, 10.0, -20.0);
  m.scale(1.25, 0.75);
  m.translate(3.5, -7.25);
  uint32_t full_dumps = 0;
  BLArray<uint32_t> gids;
  for (uint32_t gid = 0; gid < glyph_count; gid += step)
    gids.append(gid);
  gids.append(glyph_count - 1, glyph_count, glyph_count + 1, 0xFFFFu);
  for (uint32_t gid : gids) {
    BLPath p1;
    BLPath p2;
    BLResult r1 = font.get_glyph_outlines(gid, p1);
    BLResult r2 = font2.get_glyph_outlines(gid, m, p2);
    printf("outline %X %X %zu %016llX %X %zu %016llX\n", gid, r1, p1.size(), (unsigned long long)path_hash(p1), r2, p2.size(), (unsigned long long)path_hash(p2));
    if (full_dumps < 2 && p1.size() >= 8 && p1.size() <= 40) {
      print_path(p1);
      full_dumps++;
    }
  }
}

static void dump_shaping(const BLFont& base_font, const BLFontFace& face, bool full) {
  for (uint32_t fs_index = 0; fs_index < kFeatureSetCount; fs_index++) {
    const FeatureSet& fs = kFeatureSets[fs_index];
    BLFontFeatureSettings settings;
    for (uint32_t i = 0; i < fs.count; i++)
      settings.set_value(fs.tags[i], fs.values[i]);

    BLFont font;
    font.create_from_face(face, 20.0f, settings);

    for (uint32_t t = 0; t < kTextCount; t++) {
      BLGlyphBuffer gb;
      gb.set_utf8_text(kTexts[t]);
      BLResult r = font.shape(gb);
      printf("shape %s %u %X size=%zu flags=%08X ptype=%u", fs.name, t, r, gb.size(), gb.flags(), gb.glyph_run().placement_type);
      Hash h;
      for (size_t i = 0; i < gb.size(); i++) {
        h.u32(gb.content()[i]);
        h.u32(gb.info_data()[i].cluster);
        if (gb.placement_data()) {
          const BLGlyphPlacement& p = gb.placement_data()[i];
          h.u32(p.placement.x); h.u32(p.placement.y); h.u32(p.advance.x); h.u32(p.advance.y);
        }
      }
      printf(" %016llX", (unsigned long long)h.h);
      // Full output for the default features (and for all features of the
      // committed font).
      if (fs_index == 0 || full) {
        for (size_t i = 0; i < gb.size(); i++) {
          printf(" %X:%X", gb.content()[i], gb.info_data()[i].cluster);
          if (gb.placement_data()) {
            const BLGlyphPlacement& p = gb.placement_data()[i];
            printf("@%d,%d,%d,%d", p.placement.x, p.placement.y, p.advance.x, p.advance.y);
          }
        }
      }
      printf("\n");

      if (fs_index == 0) {
        BLTextMetrics tm;
        BLResult r2 = font.get_text_metrics(gb, tm);
        printf("textmetrics %X %016llX %016llX %016llX %016llX %016llX %016llX %016llX %016llX %016llX %016llX\n", r2,
          (unsigned long long)bits64(tm.advance.x), (unsigned long long)bits64(tm.advance.y),
          (unsigned long long)bits64(tm.leading_bearing.x), (unsigned long long)bits64(tm.leading_bearing.y),
          (unsigned long long)bits64(tm.trailing_bearing.x), (unsigned long long)bits64(tm.trailing_bearing.y),
          (unsigned long long)bits64(tm.bounding_box.x0), (unsigned long long)bits64(tm.bounding_box.y0),
          (unsigned long long)bits64(tm.bounding_box.x1), (unsigned long long)bits64(tm.bounding_box.y1));

        BLPath p;
        BLMatrix2D m = BLMatrix2D::make_translation(5.0, 30.0);
        BLResult r3 = font.get_glyph_run_outlines(gb.glyph_run(), m, p);
        printf("runoutline %X %zu %016llX\n", r3, p.size(), (unsigned long long)path_hash(p));
      }
    }
  }
  (void)base_font;
}

static void dump_font(const FontEntry& entry) {
  printf("=== font %s %u\n", entry.label, entry.face_index);

  BLArray<uint8_t> data;
  if (!read_file(entry.path, data)) {
    printf("missing\n");
    return;
  }

  Hash fh;
  for (size_t i = 0; i < data.size(); i++)
    fh.byte(data[i]);
  printf("file %zu %016llX\n", data.size(), (unsigned long long)fh.h);

  BLFontData font_data;
  BLResult r = font_data.create_from_data(data);
  printf("data %X faces=%u flags=%X type=%u\n", r, font_data.face_count(), font_data.flags(), font_data.face_type());

  BLArray<BLTag> table_tags;
  font_data.get_table_tags(entry.face_index, table_tags);
  print_tags("tables", table_tags);

  BLFontFace face;
  r = face.create_from_data(font_data, entry.face_index);
  printf("createface %X\n", r);
  if (r != BL_SUCCESS)
    return;

  dump_face_info(face);

  BLFont font;
  font.create_from_face(face, float(face.units_per_em()));
  BLFont font2;
  font2.create_from_face(face, 17.5f);

  const BLFontMetrics& fm = font2.metrics();
  printf("fontmetrics");
  const float* fmv = &fm.size;
  for (uint32_t i = 0; i < sizeof(BLFontMetrics) / sizeof(float); i++)
    printf(" %08X", bits32(fmv[i]));
  const BLFontMatrix& mx = font2.matrix();
  printf(" matrix %016llX %016llX %016llX %016llX\n",
    (unsigned long long)bits64(mx.m00), (unsigned long long)bits64(mx.m01),
    (unsigned long long)bits64(mx.m10), (unsigned long long)bits64(mx.m11));

  dump_cmap(font, strcmp(entry.label, "abeezee") == 0);
  dump_glyphs(font, font2, face.glyph_count());
  dump_shaping(font, face, strcmp(entry.label, "abeezee") == 0);
}

// Proofs
// ======

static void dump_proofs() {
  printf("=== proof set_glyphs\n");
  // bl_glyph_buffer_set_glyphs() reads the uint32_t input with a 2-byte
  // advance: glyphs {1, 2, 3} become {1, 0x20000, 2} (little endian).
  {
    uint32_t glyphs[3] = { 1, 2, 3 };
    BLGlyphBuffer gb;
    gb.set_glyphs(glyphs, 3);
    printf("proof set_glyphs size=%zu", gb.size());
    for (size_t i = 0; i < gb.size(); i++)
      printf(" %X", gb.content()[i]);
    printf("\n");
  }
}

int main() {
  dump_feature_settings();
  dump_variation_settings();
  for (const FontEntry& entry : kFonts)
    dump_font(entry);
  dump_proofs();
  return 0;
}
