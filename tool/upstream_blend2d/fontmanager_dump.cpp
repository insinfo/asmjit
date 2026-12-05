// Records what upstream Blend2D's BLFontManager computes (see
// test/blend2d/fontmanager_upstream_test.dart, which recomputes every line
// with the Dart port and requires identical output):
//
//   - `api`: default/created/copied/moved/reset managers (validity, counts,
//     equality, queries on empty managers, adding an invalid face).
//   - `synthetic`: faces created from in-memory variants of the committed
//     test/data/fonts/ABeeZee-Regular.ttf - the family name in the `name`
//     table is replaced by another name of the same length (case variants of
//     "ABeeZee" and other names), and the OS/2 weight class, width class and
//     fsSelection (italic/oblique) are patched. The faces are added in a fixed
//     order (with duplicates and many families to grow the hash map), then
//     queried by name (exact, other case, unknown, empty, NUL terminated)
//     with a grid of style/weight/stretch properties (including invalid
//     ones), and by family name.
//   - `system`: all faces of a set of macOS font files (each file's size and
//     FNV-1a hash is printed; the Dart test skips the section when a file is
//     missing or differs) queried by every registered family name (also
//     lower/upper cased) with a grid of properties.
//
// Faces are identified by their index in the order of creation.
//
// Build with tool/upstream_blend2d/build.sh, then
// `dart run tool/gen_blend2d_data.dart <build-dir> fontmanager` (run from the
// repository root, the dump opens test/data/fonts/... relatively).

#include <blend2d/blend2d.h>

#include <stdio.h>
#include <string.h>

#include <vector>

// FNV-1a 64 (the Dart test implements the same one).
static uint64_t fnv1a(const uint8_t* data, size_t size) {
  uint64_t h = 0xCBF29CE484222325ull;
  for (size_t i = 0; i < size; i++)
    h = (h ^ data[i]) * 0x100000001B3ull;
  return h;
}

static bool read_file(const char* path, std::vector<uint8_t>& out) {
  FILE* f = fopen(path, "rb");
  if (!f)
    return false;
  uint8_t buf[65536];
  size_t n;
  while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
    out.insert(out.end(), buf, buf + n);
  fclose(f);
  return true;
}

static void print_hex(const char* s, size_t n) {
  if (n == 0) {
    printf("-");
    return;
  }
  for (size_t i = 0; i < n; i++)
    printf("%02X", uint8_t(s[i]));
}

static std::vector<BLFontFace*> g_faces;

static int face_index(const BLFontFace& face) {
  if (!face.is_valid())
    return -1;
  for (size_t i = 0; i < g_faces.size(); i++)
    if (g_faces[i]->equals(face))
      return int(i);
  return -2;
}

static void print_face(const BLFontFace& face) {
  printf("face %d family=", face_index(face));
  print_hex(face.family_name().data(), face.family_name().size());
  printf(" weight=%u stretch=%u style=%u\n", face.weight(), face.stretch(), face.style());
}

static void print_faces(const BLArray<BLFontFace>& faces) {
  printf(" [");
  for (size_t i = 0; i < faces.size(); i++)
    printf(i ? " %d" : "%d", face_index(faces[i]));
  printf("]");
}

static void query(const BLFontManager& fm, const char* name, size_t name_size, const BLFontQueryProperties* p) {
  BLFontFace out;
  BLResult r = bl_font_manager_query_face(&fm, name, name_size, p, &out);
  printf("q ");
  print_hex(name, name_size == SIZE_MAX ? strlen(name) : name_size);
  if (name_size == SIZE_MAX)
    printf("/z");
  if (p)
    printf(" %u %u %u", p->style, p->weight, p->stretch);
  else
    printf(" null");
  printf(" -> %08X %d\n", r, face_index(out));
}

static void query_family(const BLFontManager& fm, const char* name, size_t name_size) {
  BLArray<BLFontFace> out;
  BLResult r = bl_font_manager_query_faces_by_family_name(&fm, name, name_size, &out);
  printf("f ");
  print_hex(name, name_size == SIZE_MAX ? strlen(name) : name_size);
  if (name_size == SIZE_MAX)
    printf("/z");
  printf(" -> %08X", r);
  print_faces(out);
  printf("\n");
}

static void print_counts(const char* label, const BLFontManager& fm) {
  printf("%s valid=%d faces=%zu families=%zu\n", label, int(fm.is_valid()), fm.face_count(), fm.family_count());
}

// API
// ===

static void dump_api(const std::vector<uint8_t>& abeezee) {
  printf("=== api\n");

  BLFontData data;
  BLResult r = data.create_from_data(abeezee.data(), abeezee.size());
  BLFontFace face;
  BLResult r2 = face.create_from_data(data, 0);
  printf("create %08X %08X\n", r, r2);
  g_faces.push_back(new BLFontFace(face));

  BLFontManager a;
  print_counts("default", a);
  printf("default has=%d\n", int(a.has_face(face)));
  query(a, "ABeeZee", SIZE_MAX, nullptr);
  query_family(a, "ABeeZee", SIZE_MAX);

  BLFontManager b;
  printf("default eq=%d\n", int(a == b));

  BLFontFace invalid;
  printf("add invalid %08X\n", a.add_face(invalid));
  print_counts("after invalid", a);

  printf("add %08X\n", a.add_face(face));
  print_counts("after add", a);
  printf("add again %08X\n", a.add_face(face));
  print_counts("after add again", a);
  printf("has=%d has invalid=%d\n", int(a.has_face(face)), int(a.has_face(invalid)));

  BLFontManager c(a);
  printf("copy eq=%d %d\n", int(c == a), int(c.equals(a)));
  print_counts("copy", c);

  printf("create %08X\n", c.create());
  print_counts("created", c);
  printf("created eq=%d\n", int(c == a));

  BLFontManager d(std::move(a));
  print_counts("moved to", d);
  print_counts("moved from", a);

  printf("reset %08X\n", d.reset());
  print_counts("reset", d);

  BLFontManager e;
  printf("create %08X\n", e.create());
  printf("add %08X\n", e.add_face(face));
  BLFontManager f;
  f = e;
  printf("assign eq=%d\n", int(f == e));
  BLFontManager g;
  g = std::move(f);
  printf("assign move eq=%d\n", int(g == e));
  print_counts("assigned", g);
  print_counts("assigned from", f);

  // Invalid output array type.
  BLArray<uint32_t> wrong;
  r = bl_font_manager_query_faces_by_family_name(&g, "ABeeZee", SIZE_MAX, &wrong);
  printf("wrong array %08X\n", r);
}

// Synthetic
// =========

struct Variant {
  const char* family;  // 7 characters.
  uint16_t weight_class;
  uint16_t width_class;
  uint16_t selection_or;
};

static const Variant kVariants[] = {
  { "ABeeZee", 400, 5, 0x0000 },
  { "ABeeZee", 700, 5, 0x0000 },
  { "ABeeZee", 400, 5, 0x0001 },
  { "ABeeZee", 700, 5, 0x0001 },
  { "ABeeZee", 400, 5, 0x0200 },
  { "ABeeZee", 100, 5, 0x0000 },
  { "ABeeZee", 900, 5, 0x0000 },
  { "ABeeZee", 400, 3, 0x0000 }, // Same style+weight as [0] - not added.
  { "ABeeZee", 300, 7, 0x0000 },
  { "ABeeZee", 5, 5, 0x0000 },   // 5 -> 500.
  { "ABeeZee", 0, 0, 0x0000 },   // 0 -> 400, 0 -> 5 (duplicate of [0]).
  { "ABeeZee", 1000, 12, 0x0001 }, // Clamped to 999 and 9.
  { "abeezee", 400, 5, 0x0000 },
  { "abeezee", 600, 2, 0x0001 },
  { "ABEEZEE", 200, 9, 0x0000 },
  { "ABEEZEE", 800, 1, 0x0200 },
  { "AbEeZeE", 500, 5, 0x0000 },
  { "Mono 07", 400, 5, 0x0000 },
  { "Mono 07", 350, 4, 0x0001 },
  { "MONO 07", 650, 6, 0x0000 },
  { "Sans 99", 450, 5, 0x0200 },
  { "Sans 99", 250, 8, 0x0000 },
  { "sans 99", 750, 2, 0x0001 },
  // Ties between families (queries "aBEEzEE" and "ABEeZEe").
  { "AbEeZeE", 400, 5, 0x0000 },
  { "ABEEZEE", 400, 5, 0x0000 }
};
static constexpr uint32_t kVariantCount = sizeof(kVariants) / sizeof(kVariants[0]);

// Additional families "Fam0000".."Fam0039" (grow the families map).
static constexpr uint32_t kExtraFamilyCount = 40;

static void patch_font(std::vector<uint8_t>& data, const char* family, uint16_t weight_class, uint16_t width_class, uint16_t selection_or) {
  // ABeeZee-Regular.ttf: OS/2 at 424 (96 bytes), name at 35260 (1413 bytes).
  const size_t os2 = 424;
  const size_t name = 35260;
  const size_t name_end = name + 1413;
  const char* from = "ABeeZee";

  data[os2 + 4] = uint8_t(weight_class >> 8);
  data[os2 + 5] = uint8_t(weight_class);
  data[os2 + 6] = uint8_t(width_class >> 8);
  data[os2 + 7] = uint8_t(width_class);
  uint16_t sel = uint16_t((data[os2 + 62] << 8) | data[os2 + 63]) | selection_or;
  data[os2 + 62] = uint8_t(sel >> 8);
  data[os2 + 63] = uint8_t(sel);

  // ASCII (Macintosh) records.
  for (size_t i = name; i + 7 <= name_end; i++) {
    if (memcmp(data.data() + i, from, 7) == 0)
      memcpy(data.data() + i, family, 7);
  }

  // UTF-16BE (Windows) records.
  for (size_t i = name; i + 14 <= name_end; i++) {
    bool match = true;
    for (size_t j = 0; j < 7; j++) {
      if (data[i + j * 2] != 0 || data[i + j * 2 + 1] != uint8_t(from[j])) {
        match = false;
        break;
      }
    }
    if (match) {
      for (size_t j = 0; j < 7; j++)
        data[i + j * 2 + 1] = uint8_t(family[j]);
    }
  }
}

static const uint32_t kStyles[] = { 0, 1, 2, 3 };
static const uint32_t kWeights[] = { 0, 1, 100, 350, 401, 550, 999, 1000, 1001, 0xFFFFFFFFu };
static const uint32_t kStretches[] = { 0, 1, 5, 6, 9, 10 };

// Prints the null-properties query and then one line per style and weight
// (`g <name> <style> <weight>:`) with the result of each stretch: the face
// index on success, `<result>/<face index>` otherwise.
static void query_grid(const BLFontManager& fm, const char* name, size_t name_size,
                       const uint32_t* styles, size_t ns,
                       const uint32_t* weights, size_t nw,
                       const uint32_t* stretches, size_t nt) {
  query(fm, name, name_size, nullptr);
  for (size_t a = 0; a < ns; a++) {
    for (size_t b = 0; b < nw; b++) {
      printf("g ");
      print_hex(name, name_size);
      printf(" %u %u:", styles[a], weights[b]);
      for (size_t c = 0; c < nt; c++) {
        BLFontQueryProperties p {};
        p.style = styles[a];
        p.weight = weights[b];
        p.stretch = stretches[c];
        BLFontFace out;
        BLResult r = bl_font_manager_query_face(&fm, name, name_size, &p, &out);
        if (r == BL_SUCCESS)
          printf(" %d", face_index(out));
        else
          printf(" %X/%d", r, face_index(out));
      }
      printf("\n");
    }
  }
}

static void dump_synthetic(const std::vector<uint8_t>& abeezee, std::vector<std::vector<uint8_t>*>& keep) {
  printf("=== synthetic\n");

  BLFontManager fm;
  size_t first = g_faces.size();

  auto add_variant = [&](const char* family, uint16_t w, uint16_t s, uint16_t sel) {
    std::vector<uint8_t>* buf = new std::vector<uint8_t>(abeezee);
    keep.push_back(buf);
    patch_font(*buf, family, w, s, sel);

    BLFontData data;
    BLResult r1 = data.create_from_data(buf->data(), buf->size());
    BLFontFace* face = new BLFontFace();
    BLResult r2 = face->create_from_data(data, 0);
    g_faces.push_back(face);

    BLResult r3 = fm.add_face(*face);
    printf("add %08X %08X %08X ", r1, r2, r3);
    print_face(*face);
    print_counts("counts", fm);
  };

  for (uint32_t i = 0; i < kVariantCount; i++)
    add_variant(kVariants[i].family, kVariants[i].weight_class, kVariants[i].width_class, kVariants[i].selection_or);

  // Adding the same face again doesn't change anything.
  printf("re-add %08X\n", fm.add_face(*g_faces[first + 3]));
  print_counts("counts", fm);

  for (uint32_t i = 0; i < kExtraFamilyCount; i++) {
    char family[8];
    snprintf(family, sizeof(family), "Fam%04u", i);
    add_variant(family, uint16_t(100 + (i % 9) * 100), uint16_t(1 + (i % 9)), uint16_t((i % 3) == 1 ? 0x0001 : (i % 3) == 2 ? 0x0200 : 0));
    // A second face in some families.
    if (i % 4 == 0)
      add_variant(family, 700, 5, 0x0001);
  }

  for (size_t i = first; i < g_faces.size(); i++)
    printf("has %zu %d\n", i, int(fm.has_face(*g_faces[i])));

  static const char* const kNames[] = {
    "ABeeZee", "abeezee", "ABEEZEE", "AbEeZeE", "aBEEzEE", "abeezeE", "ABEeZEe",
    "Mono 07", "mono 07", "MONO 07", "Sans 99", "sans 99", "SANS 99",
    "Fam0000", "fam0004", "FAM0013", "Fam0039", "Fam0040",
    "ABeeZe", "ABeeZeeX", "Unknown", " ", "-"
  };

  for (const char* name : kNames) {
    query_family(fm, name, SIZE_MAX);
    query_grid(fm, name, strlen(name), kStyles, 4, kWeights, 10, kStretches, 6);
  }

  // Empty name, explicit sizes and NUL terminated names.
  query(fm, "", 0, nullptr);
  query(fm, "", SIZE_MAX, nullptr);
  query(fm, "ABeeZeeXYZ", 7, nullptr);
  query(fm, "abeezee\0XYZ", SIZE_MAX, nullptr);
  query(fm, "ABeeZee", 3, nullptr);
  query_family(fm, "", 0);
  query_family(fm, "ABeeZeeXYZ", 7);
  query_family(fm, "abeezee\0XYZ", SIZE_MAX);
}

// System
// ======

static const char* const kSystemFiles[] = {
  "/System/Library/Fonts/Helvetica.ttc",
  "/System/Library/Fonts/HelveticaNeue.ttc",
  "/System/Library/Fonts/Avenir.ttc",
  "/System/Library/Fonts/Avenir Next.ttc",
  "/System/Library/Fonts/Avenir Next Condensed.ttc",
  "/System/Library/Fonts/Courier.ttc",
  "/System/Library/Fonts/Menlo.ttc",
  "/System/Library/Fonts/Optima.ttc",
  "/System/Library/Fonts/Palatino.ttc",
  "/System/Library/Fonts/Times.ttc",
  "/System/Library/Fonts/Supplemental/Futura.ttc",
  "/System/Library/Fonts/Supplemental/Arial.ttf",
  "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
  "/System/Library/Fonts/Supplemental/Arial Italic.ttf",
  "/System/Library/Fonts/Supplemental/Arial Bold Italic.ttf",
  "/System/Library/Fonts/Supplemental/Arial Black.ttf",
  "/System/Library/Fonts/Supplemental/Arial Narrow.ttf",
  "/System/Library/Fonts/Supplemental/Arial Narrow Bold.ttf",
  "/System/Library/Fonts/Supplemental/Arial Narrow Italic.ttf",
  "/System/Library/Fonts/Supplemental/Arial Narrow Bold Italic.ttf",
  "/System/Library/Fonts/Supplemental/Arial Rounded Bold.ttf"
};

static void dump_system(std::vector<std::vector<uint8_t>*>& keep) {
  printf("=== system\n");

  std::vector<std::vector<uint8_t>*> sys;
  for (const char* path : kSystemFiles) {
    std::vector<uint8_t>* buf = new std::vector<uint8_t>();
    if (!read_file(path, *buf)) {
      printf("missing %s\n", path);
      return;
    }
    keep.push_back(buf);
    sys.push_back(buf);
    printf("file %s %zu %016llX\n", path, buf->size(), (unsigned long long)fnv1a(buf->data(), buf->size()));
  }

  BLFontManager fm;
  size_t first = g_faces.size();
  std::vector<BLString> families;

  for (std::vector<uint8_t>* buf : sys) {
    BLFontData data;
    BLResult r1 = data.create_from_data(buf->data(), buf->size());
    printf("data %08X %u\n", r1, data.face_count());
    for (uint32_t i = 0; i < data.face_count(); i++) {
      BLFontFace* face = new BLFontFace();
      BLResult r2 = face->create_from_data(data, i);
      g_faces.push_back(face);
      BLResult r3 = fm.add_face(*face);
      printf("add %08X %08X ", r2, r3);
      print_face(*face);

      bool known = false;
      for (const BLString& s : families)
        known |= s.equals(face->family_name());
      if (!known && face->is_valid())
        families.push_back(face->family_name());
    }
  }
  print_counts("counts", fm);

  for (size_t i = first; i < g_faces.size(); i++)
    printf("has %zu %d\n", i, int(fm.has_face(*g_faces[i])));

  static const uint32_t kSysStyles[] = { 0, 1, 2 };
  static const uint32_t kSysWeights[] = { 0, 100, 300, 400, 500, 700, 900, 1000 };
  static const uint32_t kSysStretches[] = { 0, 1, 5, 9 };

  for (const BLString& family : families) {
    std::vector<char> lower(family.data(), family.data() + family.size());
    std::vector<char> upper(lower);
    for (char& c : lower) if (c >= 'A' && c <= 'Z') c = char(c + 32);
    for (char& c : upper) if (c >= 'a' && c <= 'z') c = char(c - 32);

    query_family(fm, family.data(), family.size());
    query_family(fm, lower.data(), lower.size());
    query_grid(fm, family.data(), family.size(), kSysStyles, 3, kSysWeights, 8, kSysStretches, 4);
    query_grid(fm, lower.data(), lower.size(), kSysStyles, 3, kSysWeights, 8, kSysStretches, 4);
    query(fm, upper.data(), upper.size(), nullptr);
  }
}

int main() {
  std::vector<uint8_t> abeezee;
  if (!read_file("test/data/fonts/ABeeZee-Regular.ttf", abeezee)) {
    fprintf(stderr, "run from the repository root\n");
    return 1;
  }

  std::vector<std::vector<uint8_t>*> keep;
  dump_api(abeezee);
  dump_synthetic(abeezee, keep);
  dump_system(keep);
  return 0;
}
