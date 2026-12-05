// Records what upstream's rendering context (BLContext, synchronous raster
// context) renders for a corpus of scenes (test/data/blend2d_context.txt,
// compared by test/blend2d/context_upstream_test.dart).
//
// With CONTEXT_DUMP_JIT=1 in the environment the contexts use the JIT
// pipelines instead (test/blend2d/jit/jit_context_test.dart, data generated
// by tool/gen_blend2d_jit_data.dart `contextjit`).
//
// The context is created with BL_CONTEXT_CREATE_FLAG_DISABLE_JIT, so it uses
// the static (reference) pipeline runtime like the Dart port; the first line
// (`runtime ...`) records the runtime type the context picked (0 = static).
//
// Each line is a scene:
//
//   <name> <w> <h> <format> <op>... = <hash> <error-flags> <n> <i:result>...
//     [px <pixel>...] [| <libm calls>]
//
// The ops are a small script (see `Op`) that the Dart test interprets with
// the Dart BLContext. Every parameter an op needs is in its tokens (doubles
// and floats as their bit patterns), images are generated from a seed by
// `gen_image()` (the Dart test has the same generator). Scenes start with a
// generated background. The result part has the FNV-1a (64-bit) hash of the
// destination rows, the accumulated error flags of the context, and the
// non-zero results of the ops (op index and result code). Scenes whose name
// starts with `px_` also list their pixels.
//
// Random scenes (`rnd<k>`) draw ops from `Lcg(5000 + k)`; hand-written
// scenes cover each feature systematically.
//
// libm: the transcendental functions upstream calls (stroker, arcs, rotate
// transforms, conic gradients) are recorded after `|` (macOS only, through
// libSystem interposition, like raster_dump) and replayed by the Dart test.

#include <blend2d/blend2d.h>
#include <blend2d/raster/rastercontext_p.h>

#include <dlfcn.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <string>
#include <vector>

// libm interposition
// ==================

struct LibmCall {
  char fn;
  double a, b, r;
};

static std::vector<LibmCall> g_calls;
static bool g_log = false;

#if defined(__APPLE__)
static void* libsystem() {
  static void* h = dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
  return h;
}

typedef double (*F1)(double);
typedef double (*F2)(double, double);

#define BL_DUMP_F1(NAME, CH)                                       \
  extern "C" double NAME(double x) {                               \
    static F1 f = (F1)dlsym(libsystem(), #NAME);                   \
    double r = f(x);                                               \
    if (g_log) g_calls.push_back(LibmCall{CH, x, 0.0, r});         \
    return r;                                                      \
  }

#define BL_DUMP_F2(NAME, CH)                                       \
  extern "C" double NAME(double x, double y) {                     \
    static F2 f = (F2)dlsym(libsystem(), #NAME);                   \
    double r = f(x, y);                                            \
    if (g_log) g_calls.push_back(LibmCall{CH, x, y, r});           \
    return r;                                                      \
  }

BL_DUMP_F1(sin, 's')
BL_DUMP_F1(cos, 'c')
BL_DUMP_F1(tan, 't')
BL_DUMP_F1(acos, 'a')
BL_DUMP_F1(cbrt, 'b')
BL_DUMP_F2(atan2, 'A')
BL_DUMP_F2(pow, 'p')

extern "C" struct __double2 __sincos_stret(double x) {
  typedef struct __double2 (*FSC)(double);
  static FSC f = (FSC)dlsym(libsystem(), "__sincos_stret");
  struct __double2 r = f(x);
  if (g_log) {
    g_calls.push_back(LibmCall{'s', x, 0.0, r.__sinval});
    g_calls.push_back(LibmCall{'c', x, 0.0, r.__cosval});
  }
  return r;
}
#endif

// Output
// ======

static std::string g_line;

static void put_s(const char* s) {
  if (!g_line.empty()) g_line += ' ';
  g_line += s;
}

static void put_i(long long v) {
  char b[32];
  snprintf(b, sizeof(b), "%lld", v);
  put_s(b);
}

static void put_x(uint32_t v) {
  char b[16];
  snprintf(b, sizeof(b), "%08X", v);
  put_s(b);
}

static void put_x64(uint64_t v) {
  char b[32];
  snprintf(b, sizeof(b), "%016llX", (unsigned long long)v);
  put_s(b);
}

static void put_d(double v) {
  uint64_t u;
  memcpy(&u, &v, 8);
  put_x64(u);
}

static void put_f(float v) {
  uint32_t u;
  memcpy(&u, &v, 4);
  put_x(u);
}

static void put_m(const BLMatrix2D& m) {
  for (int i = 0; i < 6; i++)
    put_d(m.m[i]);
}

// Random Numbers
// ==============

struct Lcg {
  uint32_t s;
  explicit Lcg(uint32_t seed) : s(seed) {}
  uint32_t next() { s = s * 1664525u + 1013904223u; return s; }
  uint32_t below(uint32_t n) { return uint32_t((uint64_t(next()) * n) >> 32); }
  double unit() { return double(next() >> 8) / 16777216.0; }
  double range(double a, double b) { return a + (b - a) * unit(); }
  bool chance(uint32_t n) { return below(n) == 0; }
};

// Images
// ======

// Fills `img` (`w` x `h`, `fmt`) with pixels drawn from `Lcg(seed)` - valid
// premultiplied pixels for PRGB32, opaque ones for XRGB32 (the Dart test
// has the same generator).
static void gen_image(BLImage& img, int w, int h, uint32_t fmt, uint32_t seed) {
  img.create(w, h, BLFormat(fmt));
  BLImageData d;
  img.make_mutable(&d);
  Lcg r(seed);
  for (int y = 0; y < h; y++) {
    uint8_t* row = static_cast<uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride;
    for (int x = 0; x < w; x++) {
      uint32_t v = r.next();
      if (fmt == BL_FORMAT_A8) {
        row[x] = uint8_t(v >> 24);
        continue;
      }
      uint32_t a = v >> 24;
      uint32_t k = r.below(8);
      if (k == 0) a = 0;
      else if (k < 4) a = 255;
      uint32_t p;
      if (fmt == BL_FORMAT_XRGB32) {
        p = 0xFF000000u | (r.next() & 0x00FFFFFFu);
      }
      else {
        uint32_t cr = r.below(a + 1);
        uint32_t cg = r.below(a + 1);
        uint32_t cb = r.below(a + 1);
        p = (a << 24) | (cr << 16) | (cg << 8) | cb;
      }
      memcpy(row + x * 4, &p, 4);
    }
  }
}

static uint64_t hash_image(const BLImage& img) {
  BLImageData d;
  img.get_data(&d);
  uint32_t bpp = d.format == BL_FORMAT_A8 ? 1 : 4;
  uint64_t h = 0xcbf29ce484222325ull;
  for (int y = 0; y < d.size.h; y++) {
    const uint8_t* row = static_cast<const uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride;
    for (size_t i = 0; i < size_t(d.size.w) * bpp; i++)
      h = (h ^ row[i]) * 0x100000001b3ull;
  }
  return h;
}

// Scene State
// ===========

// Created in main() (a global BLFontFace could be constructed before the
// library initializes its runtime).
static BLFontFace* g_face_ptr;
#define g_face (*g_face_ptr)

struct Scene {
  BLImage dst;
  BLContext ctx;
  int w = 0;
  int h = 0;
  uint32_t fmt = 0;
  int index = 0;
  std::vector<std::pair<int, BLResult>> results;
  std::vector<BLContextCookie> cookies;
};

static void rec(Scene& s, BLResult r) {
  if (r != BL_SUCCESS)
    s.results.push_back(std::make_pair(s.index, r));
  s.index++;
}

// Op Parameters
// =============

static double coord(Lcg& r, double lim) {
  uint32_t n = uint32_t(lim * 1.4) + 1;
  switch (r.below(4)) {
    case 0: return double(int(r.below(n)) - int(lim * 0.2));
    case 1: return double(int(r.below(n * 4)) - int(lim * 0.8)) * 0.25;
    default: return r.range(-lim * 0.2, lim * 1.2);
  }
}

static double extent(Lcg& r, double lim) {
  switch (r.below(4)) {
    case 0: return double(r.below(uint32_t(lim) + 1));
    case 1: return double(r.below(uint32_t(lim * 4) + 1)) * 0.25;
    default: return r.range(0.0, lim);
  }
}

static int icoord(Lcg& r, int lim) {
  return int(r.below(uint32_t(lim + lim / 2 + 2))) - lim / 4 - 1;
}

static uint32_t rgba32(Lcg& r) {
  uint32_t v = r.next();
  switch (r.below(4)) {
    case 0: return v | 0xFF000000u;
    case 1: return v & 0x00FFFFFFu;
    default: return v;
  }
}

static uint64_t rgba64(Lcg& r) {
  uint64_t v = (uint64_t(r.next()) << 32) | r.next();
  switch (r.below(3)) {
    case 0: return v | 0xFFFF000000000000ull;
    default: return v;
  }
}

// A random matrix (no libm: rotations come from a normalized vector).
static void gen_matrix(Lcg& r, BLMatrix2D& m, double lim) {
  switch (r.below(6)) {
    case 0:
      m.reset(1.0, 0.0, 0.0, 1.0, coord(r, lim) * 0.5, coord(r, lim) * 0.5);
      break;
    case 1: {
      double sx = r.range(0.25, 3.0) * (r.chance(4) ? -1.0 : 1.0);
      double sy = r.range(0.25, 3.0) * (r.chance(4) ? -1.0 : 1.0);
      m.reset(sx, 0.0, 0.0, sy, coord(r, lim) * 0.5, coord(r, lim) * 0.5);
      break;
    }
    case 2:
    case 3: {
      double a = r.range(-1.0, 1.0);
      double b = r.range(-1.0, 1.0);
      double n = sqrt(a * a + b * b);
      if (n < 0.01) { a = 1.0; b = 0.0; n = 1.0; }
      double s = r.range(0.5, 2.0);
      double c0 = a / n * s;
      double s0 = b / n * s;
      double cx = coord(r, lim);
      double cy = coord(r, lim);
      m.reset(c0, s0, -s0, c0, cx - cx * c0 + cy * s0, cy - cx * s0 - cy * c0);
      break;
    }
    case 4:
      m.reset(1.0, r.range(-0.5, 0.5), r.range(-0.5, 0.5), 1.0, coord(r, lim) * 0.25, coord(r, lim) * 0.25);
      break;
    default:
      m.reset(r.range(-2.0, 2.0), r.range(-2.0, 2.0), r.range(-2.0, 2.0), r.range(-2.0, 2.0), coord(r, lim), coord(r, lim));
      break;
  }
}

// Image def: `I <w> <h> <format> <seed>`.
static void gen_image_def(Lcg& r, BLImage& img, int maxSize, uint32_t fmt = 0xFFFFFFFFu) {
  int w = 1 + int(r.below(uint32_t(maxSize)));
  int h = 1 + int(r.below(uint32_t(maxSize)));
  if (fmt == 0xFFFFFFFFu) {
    static const uint32_t formats[] = { BL_FORMAT_PRGB32, BL_FORMAT_XRGB32, BL_FORMAT_A8 };
    fmt = formats[r.below(3)];
  }
  uint32_t seed = r.next();
  put_s("I");
  put_i(w);
  put_i(h);
  put_i(fmt);
  put_x(seed);
  gen_image(img, w, h, fmt, seed);
}

// Matrix or `-`.
static const BLMatrix2D* gen_opt_matrix(Lcg& r, BLMatrix2D& m, double lim, uint32_t chanceNone) {
  if (r.below(chanceNone) != 0) {
    put_s("-");
    return nullptr;
  }
  gen_matrix(r, m, lim);
  put_s("M");
  put_m(m);
  return &m;
}

// Gradient def: `g <type> <extend> <v0..v5> <n> (<offset> <rgba64>)... <matrix|->`.
static void gen_gradient(Lcg& r, BLGradient& g, double lim, int forceType = -1, int forceExtend = -1) {
  uint32_t type = forceType >= 0 ? uint32_t(forceType) : r.below(3);
  uint32_t extend = forceExtend >= 0 ? uint32_t(forceExtend) : r.below(3);
  double v[6];
  v[0] = coord(r, lim);
  v[1] = coord(r, lim);
  if (type == BL_GRADIENT_TYPE_CONIC) {
    v[2] = r.range(-4.0, 4.0);
    v[3] = r.chance(3) ? double(1 + r.below(3)) : 1.0;
    v[4] = 0.0;
    v[5] = 0.0;
  }
  else {
    v[2] = coord(r, lim);
    v[3] = coord(r, lim);
    v[4] = extent(r, lim * 0.5);
    v[5] = extent(r, lim) + 0.5;
  }
  uint32_t n = 1 + r.below(5);
  BLGradientStop stops[8];
  double offsets[8];
  for (uint32_t i = 0; i < n; i++)
    offsets[i] = r.chance(4) ? double(r.below(5)) * 0.25 : r.unit();
  // Sorted offsets (upstream's `assign_stops()` loses a stop of unsorted
  // arrays, which the port fixes).
  for (uint32_t i = 1; i < n; i++) {
    for (uint32_t j = i; j > 0 && offsets[j - 1] > offsets[j]; j--) {
      double t = offsets[j]; offsets[j] = offsets[j - 1]; offsets[j - 1] = t;
    }
  }
  bool opaque = r.chance(3);
  for (uint32_t i = 0; i < n; i++) {
    uint64_t c = rgba64(r);
    if (opaque) c |= 0xFFFF000000000000ull;
    stops[i] = BLGradientStop(offsets[i], BLRgba64(c));
  }

  put_s("g");
  put_i(type);
  put_i(extend);
  for (int i = 0; i < 6; i++) put_d(v[i]);
  put_i(n);
  for (uint32_t i = 0; i < n; i++) {
    put_d(stops[i].offset);
    put_x64(stops[i].rgba.value);
  }
  BLMatrix2D m;
  const BLMatrix2D* mp = gen_opt_matrix(r, m, lim, 3);
  bl_gradient_init_as(&g, BLGradientType(type), v, BLExtendMode(extend), stops, n, mp);
}

// Pattern def: `p <image-def> <area|-> <extend> <matrix|->`.
static void gen_pattern(Lcg& r, BLPattern& p, double lim, int forceExtend = -1) {
  put_s("p");
  BLImage img;
  gen_image_def(r, img, 24);
  BLRectI area;
  const BLRectI* ap = nullptr;
  if (r.chance(3)) {
    int iw = img.width();
    int ih = img.height();
    area.x = int(r.below(uint32_t(iw)));
    area.y = int(r.below(uint32_t(ih)));
    area.w = int(r.below(uint32_t(iw - area.x) + 1));
    area.h = int(r.below(uint32_t(ih - area.y) + 1));
    ap = &area;
    put_s("A");
    put_i(area.x); put_i(area.y); put_i(area.w); put_i(area.h);
  }
  else {
    put_s("-");
  }
  uint32_t extend = forceExtend >= 0 ? uint32_t(forceExtend) : r.below(9);
  put_i(extend);
  BLMatrix2D m;
  const BLMatrix2D* mp = gen_opt_matrix(r, m, lim, 2);
  bl_pattern_init_as(&p, &img, ap, BLExtendMode(extend), mp);
}

// Style
// =====

enum StyleKind : uint32_t {
  kStyleImplicit,
  kStyleRgba32,
  kStyleRgba64,
  kStyleRgba,
  kStyleObject
};

struct Style {
  uint32_t kind = kStyleImplicit;
  uint32_t c32 = 0;
  uint64_t c64 = 0;
  BLRgba c;
  BLVar obj;
};

static float rnd_component(Lcg& r) {
  switch (r.below(8)) {
    case 0: return 0.0f;
    case 1: return 1.0f;
    case 2: return -0.5f;
    case 3: return 1.5f;
    default: return float(r.unit());
  }
}

// Style token(s): `-` (implicit), `c <rgba32>`, `C <rgba64>`, `r <r g b a>`
// (float bits) or a gradient / pattern def.
static void gen_style(Lcg& r, Style& s, double lim, bool allowImplicit = true) {
  uint32_t k = r.below(allowImplicit ? 10 : 7);
  if (k >= 7) {
    s.kind = kStyleImplicit;
    put_s("-");
  }
  else if (k <= 2) {
    s.kind = kStyleRgba32;
    s.c32 = rgba32(r);
    put_s("c");
    put_x(s.c32);
  }
  else if (k == 3) {
    s.kind = kStyleRgba64;
    s.c64 = rgba64(r);
    put_s("C");
    put_x64(s.c64);
  }
  else if (k == 4) {
    s.kind = kStyleRgba;
    s.c = BLRgba(rnd_component(r), rnd_component(r), rnd_component(r), rnd_component(r));
    put_s("r");
    put_f(s.c.r); put_f(s.c.g); put_f(s.c.b); put_f(s.c.a);
  }
  else if (k == 5) {
    s.kind = kStyleObject;
    BLGradient g;
    gen_gradient(r, g, lim);
    s.obj = g;
  }
  else {
    s.kind = kStyleObject;
    BLPattern p;
    gen_pattern(r, p, lim);
    s.obj = p;
  }
}

// Geometry
// ========

struct Geometry {
  uint32_t type = 0;
  BLBoxI boxi;
  BLBox box;
  BLRectI recti;
  BLRect rect;
  BLCircle circle;
  BLEllipse ellipse;
  BLRoundRect rr;
  BLArc arc;
  BLLine line;
  BLTriangle tri;
  std::vector<BLPointI> ptsi;
  std::vector<BLPoint> pts;
  std::vector<BLBoxI> boxesi;
  std::vector<BLBox> boxes;
  std::vector<BLRectI> rectsi;
  std::vector<BLRect> rects;
  BLPath path;
  BLArrayView<BLPointI> vptsi;
  BLArrayView<BLPoint> vpts;
  BLArrayView<BLBoxI> vboxesi;
  BLArrayView<BLBox> vboxes;
  BLArrayView<BLRectI> vrectsi;
  BLArrayView<BLRect> vrects;

  const void* data() {
    switch (type) {
      case BL_GEOMETRY_TYPE_BOXI: return &boxi;
      case BL_GEOMETRY_TYPE_BOXD: return &box;
      case BL_GEOMETRY_TYPE_RECTI: return &recti;
      case BL_GEOMETRY_TYPE_RECTD: return &rect;
      case BL_GEOMETRY_TYPE_CIRCLE: return &circle;
      case BL_GEOMETRY_TYPE_ELLIPSE: return &ellipse;
      case BL_GEOMETRY_TYPE_ROUND_RECT: return &rr;
      case BL_GEOMETRY_TYPE_ARC:
      case BL_GEOMETRY_TYPE_CHORD:
      case BL_GEOMETRY_TYPE_PIE: return &arc;
      case BL_GEOMETRY_TYPE_LINE: return &line;
      case BL_GEOMETRY_TYPE_TRIANGLE: return &tri;
      case BL_GEOMETRY_TYPE_POLYLINEI:
      case BL_GEOMETRY_TYPE_POLYGONI: vptsi.reset(ptsi.data(), ptsi.size()); return &vptsi;
      case BL_GEOMETRY_TYPE_POLYLINED:
      case BL_GEOMETRY_TYPE_POLYGOND: vpts.reset(pts.data(), pts.size()); return &vpts;
      case BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXI: vboxesi.reset(boxesi.data(), boxesi.size()); return &vboxesi;
      case BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXD: vboxes.reset(boxes.data(), boxes.size()); return &vboxes;
      case BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTI: vrectsi.reset(rectsi.data(), rectsi.size()); return &vrectsi;
      case BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTD: vrects.reset(rects.data(), rects.size()); return &vrects;
      case BL_GEOMETRY_TYPE_PATH: return &path;
      default: return nullptr;
    }
  }
};

// Path def: `P <segment>... E` where a segment is `M x y`, `L x y`,
// `Q x1 y1 x2 y2`, `K x1 y1 x2 y2 w` (conic), `C x1 y1 x2 y2 x3 y3` or `Z`.
static void gen_path(Lcg& r, BLPath& path, double lim, bool allowConic = true) {
  put_s("P");
  uint32_t figures = 1 + r.below(3);
  for (uint32_t f = 0; f < figures; f++) {
    double x = coord(r, lim), y = coord(r, lim);
    put_s("M"); put_d(x); put_d(y);
    path.move_to(x, y);
    uint32_t n = 1 + r.below(6);
    for (uint32_t i = 0; i < n; i++) {
      uint32_t seg = r.below(5);
      if (seg == 3 && !allowConic) seg = 2;
      switch (seg) {
        case 0:
        case 1: {
          double x1 = coord(r, lim), y1 = coord(r, lim);
          put_s("L"); put_d(x1); put_d(y1);
          path.line_to(x1, y1);
          break;
        }
        case 2: {
          double x1 = coord(r, lim), y1 = coord(r, lim), x2 = coord(r, lim), y2 = coord(r, lim);
          put_s("Q"); put_d(x1); put_d(y1); put_d(x2); put_d(y2);
          path.quad_to(x1, y1, x2, y2);
          break;
        }
        case 3: {
          double x1 = coord(r, lim), y1 = coord(r, lim), x2 = coord(r, lim), y2 = coord(r, lim);
          double w = r.range(0.1, 3.0);
          put_s("K"); put_d(x1); put_d(y1); put_d(x2); put_d(y2); put_d(w);
          path.conic_to(x1, y1, x2, y2, w);
          break;
        }
        default: {
          double x1 = coord(r, lim), y1 = coord(r, lim), x2 = coord(r, lim), y2 = coord(r, lim);
          double x3 = coord(r, lim), y3 = coord(r, lim);
          put_s("C"); put_d(x1); put_d(y1); put_d(x2); put_d(y2); put_d(x3); put_d(y3);
          path.cubic_to(x1, y1, x2, y2, x3, y3);
          break;
        }
      }
    }
    if (r.chance(2)) {
      put_s("Z");
      path.close();
    }
  }
  put_s("E");
}

// Geometry tokens: `<type> <data...>`.
static void gen_geometry(Lcg& r, Geometry& g, double lim, bool strokeOnly = false) {
  uint32_t type = 1 + r.below(BL_GEOMETRY_TYPE_MAX_VALUE);
  if (!strokeOnly && type == BL_GEOMETRY_TYPE_LINE)
    type = BL_GEOMETRY_TYPE_RECTD;
  g.type = type;
  put_i(type);
  switch (type) {
    case BL_GEOMETRY_TYPE_BOXI:
      g.boxi.reset(icoord(r, int(lim)), icoord(r, int(lim)), icoord(r, int(lim)), icoord(r, int(lim)));
      put_i(g.boxi.x0); put_i(g.boxi.y0); put_i(g.boxi.x1); put_i(g.boxi.y1);
      break;
    case BL_GEOMETRY_TYPE_BOXD:
      g.box.reset(coord(r, lim), coord(r, lim), coord(r, lim), coord(r, lim));
      put_d(g.box.x0); put_d(g.box.y0); put_d(g.box.x1); put_d(g.box.y1);
      break;
    case BL_GEOMETRY_TYPE_RECTI:
      g.recti.reset(icoord(r, int(lim)), icoord(r, int(lim)), int(r.below(uint32_t(lim) + 2)) - 1, int(r.below(uint32_t(lim) + 2)) - 1);
      put_i(g.recti.x); put_i(g.recti.y); put_i(g.recti.w); put_i(g.recti.h);
      break;
    case BL_GEOMETRY_TYPE_RECTD:
      g.rect.reset(coord(r, lim), coord(r, lim), extent(r, lim), extent(r, lim));
      put_d(g.rect.x); put_d(g.rect.y); put_d(g.rect.w); put_d(g.rect.h);
      break;
    case BL_GEOMETRY_TYPE_CIRCLE:
      g.circle.reset(coord(r, lim), coord(r, lim), extent(r, lim * 0.6));
      put_d(g.circle.cx); put_d(g.circle.cy); put_d(g.circle.r);
      break;
    case BL_GEOMETRY_TYPE_ELLIPSE:
      g.ellipse.reset(coord(r, lim), coord(r, lim), extent(r, lim * 0.6), extent(r, lim * 0.6));
      put_d(g.ellipse.cx); put_d(g.ellipse.cy); put_d(g.ellipse.rx); put_d(g.ellipse.ry);
      break;
    case BL_GEOMETRY_TYPE_ROUND_RECT:
      g.rr.reset(coord(r, lim), coord(r, lim), extent(r, lim), extent(r, lim), extent(r, lim * 0.3), extent(r, lim * 0.3));
      put_d(g.rr.x); put_d(g.rr.y); put_d(g.rr.w); put_d(g.rr.h); put_d(g.rr.rx); put_d(g.rr.ry);
      break;
    case BL_GEOMETRY_TYPE_ARC:
    case BL_GEOMETRY_TYPE_CHORD:
    case BL_GEOMETRY_TYPE_PIE:
      g.arc.reset(coord(r, lim), coord(r, lim), extent(r, lim * 0.6), extent(r, lim * 0.6), r.range(-7.0, 7.0), r.range(-7.0, 7.0));
      put_d(g.arc.cx); put_d(g.arc.cy); put_d(g.arc.rx); put_d(g.arc.ry); put_d(g.arc.start); put_d(g.arc.sweep);
      break;
    case BL_GEOMETRY_TYPE_LINE:
      g.line.reset(coord(r, lim), coord(r, lim), coord(r, lim), coord(r, lim));
      put_d(g.line.x0); put_d(g.line.y0); put_d(g.line.x1); put_d(g.line.y1);
      break;
    case BL_GEOMETRY_TYPE_TRIANGLE:
      g.tri.reset(coord(r, lim), coord(r, lim), coord(r, lim), coord(r, lim), coord(r, lim), coord(r, lim));
      put_d(g.tri.x0); put_d(g.tri.y0); put_d(g.tri.x1); put_d(g.tri.y1); put_d(g.tri.x2); put_d(g.tri.y2);
      break;
    case BL_GEOMETRY_TYPE_POLYLINEI:
    case BL_GEOMETRY_TYPE_POLYGONI: {
      uint32_t n = r.below(9);
      put_i(n);
      for (uint32_t i = 0; i < n; i++) {
        BLPointI p(icoord(r, int(lim)), icoord(r, int(lim)));
        g.ptsi.push_back(p);
        put_i(p.x); put_i(p.y);
      }
      break;
    }
    case BL_GEOMETRY_TYPE_POLYLINED:
    case BL_GEOMETRY_TYPE_POLYGOND: {
      uint32_t n = r.below(9);
      put_i(n);
      for (uint32_t i = 0; i < n; i++) {
        BLPoint p(coord(r, lim), coord(r, lim));
        g.pts.push_back(p);
        put_d(p.x); put_d(p.y);
      }
      break;
    }
    case BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXI: {
      uint32_t n = r.below(4);
      put_i(n);
      for (uint32_t i = 0; i < n; i++) {
        BLBoxI b(icoord(r, int(lim)), icoord(r, int(lim)), icoord(r, int(lim)), icoord(r, int(lim)));
        g.boxesi.push_back(b);
        put_i(b.x0); put_i(b.y0); put_i(b.x1); put_i(b.y1);
      }
      break;
    }
    case BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXD: {
      uint32_t n = r.below(4);
      put_i(n);
      for (uint32_t i = 0; i < n; i++) {
        BLBox b(coord(r, lim), coord(r, lim), coord(r, lim), coord(r, lim));
        g.boxes.push_back(b);
        put_d(b.x0); put_d(b.y0); put_d(b.x1); put_d(b.y1);
      }
      break;
    }
    case BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTI: {
      uint32_t n = r.below(4);
      put_i(n);
      for (uint32_t i = 0; i < n; i++) {
        BLRectI b(icoord(r, int(lim)), icoord(r, int(lim)), int(r.below(uint32_t(lim) + 1)), int(r.below(uint32_t(lim) + 1)));
        g.rectsi.push_back(b);
        put_i(b.x); put_i(b.y); put_i(b.w); put_i(b.h);
      }
      break;
    }
    case BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTD: {
      uint32_t n = r.below(4);
      put_i(n);
      for (uint32_t i = 0; i < n; i++) {
        BLRect b(coord(r, lim), coord(r, lim), extent(r, lim), extent(r, lim));
        g.rects.push_back(b);
        put_d(b.x); put_d(b.y); put_d(b.w); put_d(b.h);
      }
      break;
    }
    case BL_GEOMETRY_TYPE_PATH:
      gen_path(r, g.path, lim);
      break;
  }
}

// Render Calls with a Style
// =========================

static BLResult fill_geometry(Scene& s, uint32_t type, const void* data, Style& st) {
  BLGeometryType t = BLGeometryType(type);
  switch (st.kind) {
    case kStyleImplicit: return bl_context_fill_geometry(&s.ctx, t, data);
    case kStyleRgba32: return bl_context_fill_geometry_rgba32(&s.ctx, t, data, st.c32);
    case kStyleRgba64: return bl_context_fill_geometry_rgba64(&s.ctx, t, data, st.c64);
    case kStyleRgba: { BLVar v(st.c); return bl_context_fill_geometry_ext(&s.ctx, t, data, &v); }
    default: return bl_context_fill_geometry_ext(&s.ctx, t, data, &st.obj);
  }
}

static BLResult stroke_geometry(Scene& s, uint32_t type, const void* data, Style& st) {
  BLGeometryType t = BLGeometryType(type);
  switch (st.kind) {
    case kStyleImplicit: return bl_context_stroke_geometry(&s.ctx, t, data);
    case kStyleRgba32: return bl_context_stroke_geometry_rgba32(&s.ctx, t, data, st.c32);
    case kStyleRgba64: return bl_context_stroke_geometry_rgba64(&s.ctx, t, data, st.c64);
    case kStyleRgba: { BLVar v(st.c); return bl_context_stroke_geometry_ext(&s.ctx, t, data, &v); }
    default: return bl_context_stroke_geometry_ext(&s.ctx, t, data, &st.obj);
  }
}

static BLResult fill_all(Scene& s, Style& st) {
  switch (st.kind) {
    case kStyleImplicit: return bl_context_fill_all(&s.ctx);
    case kStyleRgba32: return bl_context_fill_all_rgba32(&s.ctx, st.c32);
    case kStyleRgba64: return bl_context_fill_all_rgba64(&s.ctx, st.c64);
    case kStyleRgba: { BLVar v(st.c); return bl_context_fill_all_ext(&s.ctx, &v); }
    default: return bl_context_fill_all_ext(&s.ctx, &st.obj);
  }
}

static BLResult fill_rect_i(Scene& s, const BLRectI& rect, Style& st) {
  switch (st.kind) {
    case kStyleImplicit: return bl_context_fill_rect_i(&s.ctx, &rect);
    case kStyleRgba32: return bl_context_fill_rect_i_rgba32(&s.ctx, &rect, st.c32);
    case kStyleRgba64: return bl_context_fill_rect_i_rgba64(&s.ctx, &rect, st.c64);
    case kStyleRgba: { BLVar v(st.c); return bl_context_fill_rect_i_ext(&s.ctx, &rect, &v); }
    default: return bl_context_fill_rect_i_ext(&s.ctx, &rect, &st.obj);
  }
}

static BLResult fill_rect_d(Scene& s, const BLRect& rect, Style& st) {
  switch (st.kind) {
    case kStyleImplicit: return bl_context_fill_rect_d(&s.ctx, &rect);
    case kStyleRgba32: return bl_context_fill_rect_d_rgba32(&s.ctx, &rect, st.c32);
    case kStyleRgba64: return bl_context_fill_rect_d_rgba64(&s.ctx, &rect, st.c64);
    case kStyleRgba: { BLVar v(st.c); return bl_context_fill_rect_d_ext(&s.ctx, &rect, &v); }
    default: return bl_context_fill_rect_d_ext(&s.ctx, &rect, &st.obj);
  }
}

static BLResult fill_path_d(Scene& s, const BLPoint& o, const BLPath& path, Style& st) {
  switch (st.kind) {
    case kStyleImplicit: return bl_context_fill_path_d(&s.ctx, &o, &path);
    case kStyleRgba32: return bl_context_fill_path_d_rgba32(&s.ctx, &o, &path, st.c32);
    case kStyleRgba64: return bl_context_fill_path_d_rgba64(&s.ctx, &o, &path, st.c64);
    case kStyleRgba: { BLVar v(st.c); return bl_context_fill_path_d_ext(&s.ctx, &o, &path, &v); }
    default: return bl_context_fill_path_d_ext(&s.ctx, &o, &path, &st.obj);
  }
}

static BLResult stroke_path_d(Scene& s, const BLPoint& o, const BLPath& path, Style& st) {
  switch (st.kind) {
    case kStyleImplicit: return bl_context_stroke_path_d(&s.ctx, &o, &path);
    case kStyleRgba32: return bl_context_stroke_path_d_rgba32(&s.ctx, &o, &path, st.c32);
    case kStyleRgba64: return bl_context_stroke_path_d_rgba64(&s.ctx, &o, &path, st.c64);
    case kStyleRgba: { BLVar v(st.c); return bl_context_stroke_path_d_ext(&s.ctx, &o, &path, &v); }
    default: return bl_context_stroke_path_d_ext(&s.ctx, &o, &path, &st.obj);
  }
}

// Text op: `fill` / `stroke`, integer or double origin, UTF-8 text or a
// shaped glyph run.
static BLResult text_op(Scene& s, bool stroke, bool intOrigin, bool glyphRun, double x, double y, const BLFont& font, const char* text, Style& st) {
  BLGlyphBuffer gb;
  const void* data;
  BLContextRenderTextOp op;
  BLStringView view{text, strlen(text)};
  if (glyphRun) {
    gb.set_utf8_text(text, strlen(text));
    font.shape(gb);
    data = &gb.glyph_run();
    op = BL_CONTEXT_RENDER_TEXT_OP_GLYPH_RUN;
  }
  else {
    data = &view;
    op = BL_CONTEXT_RENDER_TEXT_OP_UTF8;
  }

  BLContextImpl* impl = s.ctx._impl();
  BLVar v64(BLRgba64(st.c64));
  BLVar vf(st.c);
  const BLObjectCore* obj = &st.obj;
  if (st.kind == kStyleRgba64) obj = &v64;
  if (st.kind == kStyleRgba) obj = &vf;

  if (intOrigin) {
    BLPointI o(static_cast<int>(x), static_cast<int>(y));
    if (!stroke) {
      if (st.kind == kStyleImplicit) return impl->virt->fill_text_op_i(impl, &o, &font, op, data);
      if (st.kind == kStyleRgba32) return impl->virt->fill_text_op_i_rgba32(impl, &o, &font, op, data, st.c32);
      return impl->virt->fill_text_op_i_ext(impl, &o, &font, op, data, obj);
    }
    else {
      if (st.kind == kStyleImplicit) return impl->virt->stroke_text_op_i(impl, &o, &font, op, data);
      if (st.kind == kStyleRgba32) return impl->virt->stroke_text_op_i_rgba32(impl, &o, &font, op, data, st.c32);
      return impl->virt->stroke_text_op_i_ext(impl, &o, &font, op, data, obj);
    }
  }
  else {
    BLPoint o(x, y);
    if (!stroke) {
      if (st.kind == kStyleImplicit) return impl->virt->fill_text_op_d(impl, &o, &font, op, data);
      if (st.kind == kStyleRgba32) return impl->virt->fill_text_op_d_rgba32(impl, &o, &font, op, data, st.c32);
      return impl->virt->fill_text_op_d_ext(impl, &o, &font, op, data, obj);
    }
    else {
      if (st.kind == kStyleImplicit) return impl->virt->stroke_text_op_d(impl, &o, &font, op, data);
      if (st.kind == kStyleRgba32) return impl->virt->stroke_text_op_d_rgba32(impl, &o, &font, op, data, st.c32);
      return impl->virt->stroke_text_op_d_ext(impl, &o, &font, op, data, obj);
    }
  }
}

static BLResult fill_mask(Scene& s, bool intOrigin, double x, double y, const BLImage& mask, const BLRectI* area, Style& st) {
  BLVar v64(BLRgba64(st.c64));
  BLVar vf(st.c);
  const BLObjectCore* obj = &st.obj;
  if (st.kind == kStyleRgba64) obj = &v64;
  if (st.kind == kStyleRgba) obj = &vf;
  if (intOrigin) {
    BLPointI o(static_cast<int>(x), static_cast<int>(y));
    if (st.kind == kStyleImplicit) return bl_context_fill_mask_i(&s.ctx, &o, &mask, area);
    if (st.kind == kStyleRgba32) return bl_context_fill_mask_i_rgba32(&s.ctx, &o, &mask, area, st.c32);
    return bl_context_fill_mask_i_ext(&s.ctx, &o, &mask, area, obj);
  }
  else {
    BLPoint o(x, y);
    if (st.kind == kStyleImplicit) return bl_context_fill_mask_d(&s.ctx, &o, &mask, area);
    if (st.kind == kStyleRgba32) return bl_context_fill_mask_d_rgba32(&s.ctx, &o, &mask, area, st.c32);
    return bl_context_fill_mask_d_ext(&s.ctx, &o, &mask, area, obj);
  }
}

// Ops
// ===

static const char* const kTexts[] = {
  "Hello", "Blend2D", "AVWa.,;", "quick brown fox", "Wg", "0123456789", "fi fl ffi"
};

static void op_text(Scene& s, Lcg& r, double lim, bool stroke, bool glyphRun) {
  bool intOrigin = r.chance(2);
  double x = intOrigin ? double(icoord(r, int(lim))) : coord(r, lim);
  double y = intOrigin ? double(icoord(r, int(lim))) : coord(r, lim);
  float size = float(4 + r.below(80)) * 0.25f;
  uint32_t ti = r.below(sizeof(kTexts) / sizeof(kTexts[0]));
  put_s(stroke ? (glyphRun ? "SGR" : "STX") : (glyphRun ? "FGR" : "FTX"));
  put_i(intOrigin);
  put_d(x); put_d(y);
  put_f(size);
  put_i(ti);
  Style st;
  gen_style(r, st, lim);
  BLFont font;
  font.create_from_face(g_face, size);
  rec(s, text_op(s, stroke, intOrigin, glyphRun, x, y, font, kTexts[ti], st));
}

static void op_blit(Scene& s, Lcg& r, double lim) {
  uint32_t kind = r.below(4);
  static const char* const names[] = { "BII", "BID", "BSI", "BSD" };
  put_s(names[kind]);
  BLImage img;
  gen_image_def(r, img, 32);
  BLRectI area;
  const BLRectI* ap = nullptr;
  if (r.chance(3)) {
    area.reset(int(r.below(uint32_t(img.width()) + 2)) - 1, int(r.below(uint32_t(img.height()) + 2)) - 1,
               int(r.below(uint32_t(img.width()) + 1)), int(r.below(uint32_t(img.height()) + 1)));
    ap = &area;
    put_s("A"); put_i(area.x); put_i(area.y); put_i(area.w); put_i(area.h);
  }
  else {
    put_s("-");
  }
  BLResult res;
  if (kind == 0) {
    BLPointI p(icoord(r, int(lim)), icoord(r, int(lim)));
    put_i(p.x); put_i(p.y);
    res = bl_context_blit_image_i(&s.ctx, &p, &img, ap);
  }
  else if (kind == 1) {
    BLPoint p(coord(r, lim), coord(r, lim));
    put_d(p.x); put_d(p.y);
    res = bl_context_blit_image_d(&s.ctx, &p, &img, ap);
  }
  else if (kind == 2) {
    BLRectI rc(icoord(r, int(lim)), icoord(r, int(lim)), int(r.below(uint32_t(lim) + 1)), int(r.below(uint32_t(lim) + 1)));
    if (r.chance(4) && !ap) { rc.w = img.width(); rc.h = img.height(); }
    put_i(rc.x); put_i(rc.y); put_i(rc.w); put_i(rc.h);
    res = bl_context_blit_scaled_image_i(&s.ctx, &rc, &img, ap);
  }
  else {
    BLRect rc(coord(r, lim), coord(r, lim), extent(r, lim), extent(r, lim));
    put_d(rc.x); put_d(rc.y); put_d(rc.w); put_d(rc.h);
    res = bl_context_blit_scaled_image_d(&s.ctx, &rc, &img, ap);
  }
  rec(s, res);
}

static void op_mask(Scene& s, Lcg& r, double lim) {
  bool intOrigin = r.chance(2);
  put_s(intOrigin ? "FMI" : "FMD");
  BLImage mask;
  gen_image_def(r, mask, 32, BL_FORMAT_A8);
  BLRectI area;
  const BLRectI* ap = nullptr;
  if (r.chance(3)) {
    area.reset(int(r.below(uint32_t(mask.width()))), int(r.below(uint32_t(mask.height()))),
               int(r.below(uint32_t(mask.width()) + 1)), int(r.below(uint32_t(mask.height()) + 1)));
    ap = &area;
    put_s("A"); put_i(area.x); put_i(area.y); put_i(area.w); put_i(area.h);
  }
  else {
    put_s("-");
  }
  double x, y;
  if (intOrigin) {
    x = double(icoord(r, int(lim)));
    y = double(icoord(r, int(lim)));
    put_i(int(x)); put_i(int(y));
  }
  else {
    // Mostly integral coordinates (the only ones upstream implements).
    x = r.chance(3) ? coord(r, lim) : double(icoord(r, int(lim)));
    y = r.chance(3) ? coord(r, lim) : double(icoord(r, int(lim)));
    put_d(x); put_d(y);
  }
  Style st;
  gen_style(r, st, lim);
  rec(s, fill_mask(s, intOrigin, x, y, mask, ap, st));
}

static void op_transform(Scene& s, Lcg& r, double lim) {
  uint32_t op = r.below(BL_TRANSFORM_OP_MAX_VALUE + 1);
  put_s("T");
  put_i(op);
  double d[6];
  BLMatrix2D m;
  const void* data = d;
  switch (op) {
    case BL_TRANSFORM_OP_RESET:
      data = nullptr;
      break;
    case BL_TRANSFORM_OP_ASSIGN:
    case BL_TRANSFORM_OP_TRANSFORM:
    case BL_TRANSFORM_OP_POST_TRANSFORM:
      gen_matrix(r, m, lim);
      if (r.chance(16)) m.reset(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
      put_m(m);
      data = &m;
      break;
    case BL_TRANSFORM_OP_TRANSLATE:
    case BL_TRANSFORM_OP_POST_TRANSLATE:
      d[0] = coord(r, lim) * 0.25;
      d[1] = coord(r, lim) * 0.25;
      if (r.chance(2)) { d[0] = double(int(d[0])); d[1] = double(int(d[1])); }
      put_d(d[0]); put_d(d[1]);
      break;
    case BL_TRANSFORM_OP_SCALE:
    case BL_TRANSFORM_OP_POST_SCALE:
      d[0] = r.range(0.25, 2.5) * (r.chance(5) ? -1.0 : 1.0);
      d[1] = r.chance(3) ? d[0] : r.range(0.25, 2.5);
      put_d(d[0]); put_d(d[1]);
      break;
    case BL_TRANSFORM_OP_SKEW:
    case BL_TRANSFORM_OP_POST_SKEW:
      d[0] = r.range(-0.6, 0.6);
      d[1] = r.range(-0.6, 0.6);
      put_d(d[0]); put_d(d[1]);
      break;
    case BL_TRANSFORM_OP_ROTATE:
    case BL_TRANSFORM_OP_POST_ROTATE:
      d[0] = r.range(-3.5, 3.5);
      put_d(d[0]);
      break;
    default:
      d[0] = r.range(-3.5, 3.5);
      d[1] = coord(r, lim);
      d[2] = coord(r, lim);
      put_d(d[0]); put_d(d[1]); put_d(d[2]);
      break;
  }
  rec(s, bl_context_apply_transform_op(&s.ctx, BLTransformOp(op), data));
}

static void op_random(Scene& s, Lcg& r) {
  double lim = double(s.w > s.h ? s.w : s.h);
  uint32_t k = r.below(100);

  if (k < 20) {
    put_s("F");
    Geometry g;
    gen_geometry(r, g, lim);
    Style st;
    gen_style(r, st, lim);
    rec(s, fill_geometry(s, g.type, g.data(), st));
  }
  else if (k < 32) {
    put_s("S");
    Geometry g;
    gen_geometry(r, g, lim, true);
    Style st;
    gen_style(r, st, lim);
    rec(s, stroke_geometry(s, g.type, g.data(), st));
  }
  else if (k < 36) {
    put_s("FRI");
    BLRectI rc(icoord(r, int(lim)), icoord(r, int(lim)), int(r.below(uint32_t(lim) + 2)) - 1, int(r.below(uint32_t(lim) + 2)) - 1);
    put_i(rc.x); put_i(rc.y); put_i(rc.w); put_i(rc.h);
    Style st;
    gen_style(r, st, lim);
    rec(s, fill_rect_i(s, rc, st));
  }
  else if (k < 40) {
    put_s("FRD");
    BLRect rc(coord(r, lim), coord(r, lim), extent(r, lim), extent(r, lim));
    put_d(rc.x); put_d(rc.y); put_d(rc.w); put_d(rc.h);
    Style st;
    gen_style(r, st, lim);
    rec(s, fill_rect_d(s, rc, st));
  }
  else if (k < 43) {
    bool stroke = r.chance(2);
    put_s(stroke ? "SPO" : "FPO");
    BLPoint o(coord(r, lim) * 0.25, coord(r, lim) * 0.25);
    put_d(o.x); put_d(o.y);
    BLPath path;
    gen_path(r, path, lim);
    Style st;
    gen_style(r, st, lim);
    rec(s, stroke ? stroke_path_d(s, o, path, st) : fill_path_d(s, o, path, st));
  }
  else if (k < 45) {
    put_s("FA");
    Style st;
    gen_style(r, st, lim);
    rec(s, fill_all(s, st));
  }
  else if (k < 48) {
    op_text(s, r, lim, r.chance(3), r.chance(3));
  }
  else if (k < 53) {
    op_blit(s, r, lim);
  }
  else if (k < 55) {
    op_mask(s, r, lim);
  }
  else if (k < 62) {
    op_transform(s, r, lim);
  }
  else if (k < 68) {
    uint32_t slot = r.below(2);
    put_s("ST");
    put_i(slot);
    if (r.chance(8)) {
      put_s("n");
      rec(s, slot ? bl_context_disable_stroke_style(&s.ctx) : bl_context_disable_fill_style(&s.ctx));
    }
    else {
      Style st;
      gen_style(r, st, lim, false);
      BLResult res;
      if (st.kind == kStyleRgba32)
        res = slot ? bl_context_set_stroke_style_rgba32(&s.ctx, st.c32) : bl_context_set_fill_style_rgba32(&s.ctx, st.c32);
      else if (st.kind == kStyleRgba64)
        res = slot ? bl_context_set_stroke_style_rgba64(&s.ctx, st.c64) : bl_context_set_fill_style_rgba64(&s.ctx, st.c64);
      else if (st.kind == kStyleRgba)
        res = slot ? bl_context_set_stroke_style_rgba(&s.ctx, &st.c) : bl_context_set_fill_style_rgba(&s.ctx, &st.c);
      else {
        uint32_t mode = r.below(3);
        put_i(mode);
        res = slot ? bl_context_set_stroke_style_with_mode(&s.ctx, &st.obj, BLContextStyleTransformMode(mode))
                   : bl_context_set_fill_style_with_mode(&s.ctx, &st.obj, BLContextStyleTransformMode(mode));
      }
      rec(s, res);
    }
  }
  else if (k < 71) {
    uint32_t which = r.below(4);
    static const char* const names[] = { "GA", "FAL", "SAL", "SWS" };
    put_s(names[which]);
    if (which == 3) {
      uint32_t mode = r.below(2);
      put_i(mode);
      rec(s, bl_context_swap_styles(&s.ctx, BLContextStyleSwapMode(mode)));
    }
    else {
      double a = r.chance(4) ? double(r.below(2)) : r.range(-0.2, 1.2);
      put_d(a);
      if (which == 0) rec(s, bl_context_set_global_alpha(&s.ctx, a));
      else if (which == 1) rec(s, bl_context_set_fill_alpha(&s.ctx, a));
      else rec(s, bl_context_set_stroke_alpha(&s.ctx, a));
    }
  }
  else if (k < 75) {
    put_s("CO");
    uint32_t op = r.chance(2) ? r.below(2) : r.below(BL_COMP_OP_MAX_VALUE + 1);
    put_i(op);
    rec(s, bl_context_set_comp_op(&s.ctx, BLCompOp(op)));
  }
  else if (k < 77) {
    put_s("FR");
    uint32_t v = r.below(2);
    put_i(v);
    rec(s, bl_context_set_fill_rule(&s.ctx, BLFillRule(v)));
  }
  else if (k < 83) {
    uint32_t which = r.below(6);
    switch (which) {
      case 0: { put_s("SW"); double v = r.range(0.0, lim * 0.2); put_d(v); rec(s, bl_context_set_stroke_width(&s.ctx, v)); break; }
      case 1: { put_s("ML"); double v = r.range(0.0, 10.0); put_d(v); rec(s, bl_context_set_stroke_miter_limit(&s.ctx, v)); break; }
      case 2: { put_s("CAP"); uint32_t p = r.below(2), c = r.below(BL_STROKE_CAP_MAX_VALUE + 1); put_i(p); put_i(c); rec(s, bl_context_set_stroke_cap(&s.ctx, BLStrokeCapPosition(p), BLStrokeCap(c))); break; }
      case 3: { put_s("CAPS"); uint32_t c = r.below(BL_STROKE_CAP_MAX_VALUE + 1); put_i(c); rec(s, bl_context_set_stroke_caps(&s.ctx, BLStrokeCap(c))); break; }
      case 4: { put_s("JN"); uint32_t j = r.below(BL_STROKE_JOIN_MAX_VALUE + 1); put_i(j); rec(s, bl_context_set_stroke_join(&s.ctx, BLStrokeJoin(j))); break; }
      default: { put_s("TO"); uint32_t o = r.below(2); put_i(o); rec(s, bl_context_set_stroke_transform_order(&s.ctx, BLStrokeTransformOrder(o))); break; }
    }
  }
  else if (k < 86) {
    uint32_t which = r.below(3);
    if (which == 0) {
      put_s("FT");
      double t = r.range(0.0, 0.6);
      put_d(t);
      rec(s, bl_context_set_flatten_tolerance(&s.ctx, t));
    }
    else {
      put_s("HT");
      uint32_t h = 1 + r.below(2);
      uint32_t v = r.below(h == 1 ? 3 : 2);
      put_i(h); put_i(v);
      rec(s, bl_context_set_hint(&s.ctx, BLContextHint(h), v));
    }
  }
  else if (k < 91) {
    uint32_t which = r.below(5);
    if (which <= 1) {
      put_s("SV");
      rec(s, bl_context_save(&s.ctx, nullptr));
    }
    else if (which == 2) {
      put_s("SVC");
      BLContextCookie c;
      rec(s, bl_context_save(&s.ctx, &c));
      s.cookies.push_back(c);
    }
    else if (which == 3 && !s.cookies.empty()) {
      uint32_t i = r.below(uint32_t(s.cookies.size()));
      put_s("RSC");
      put_i(i);
      rec(s, bl_context_restore(&s.ctx, &s.cookies[i]));
    }
    else {
      put_s("RS");
      rec(s, bl_context_restore(&s.ctx, nullptr));
    }
  }
  else if (k < 95) {
    uint32_t which = r.below(4);
    if (which == 0) {
      put_s("CLI");
      BLRectI rc(icoord(r, int(lim)), icoord(r, int(lim)), int(r.below(uint32_t(lim) + 1)), int(r.below(uint32_t(lim) + 1)));
      put_i(rc.x); put_i(rc.y); put_i(rc.w); put_i(rc.h);
      rec(s, bl_context_clip_to_rect_i(&s.ctx, &rc));
    }
    else if (which <= 2) {
      put_s("CLD");
      BLRect rc(coord(r, lim), coord(r, lim), extent(r, lim), extent(r, lim));
      put_d(rc.x); put_d(rc.y); put_d(rc.w); put_d(rc.h);
      rec(s, bl_context_clip_to_rect_d(&s.ctx, &rc));
    }
    else {
      put_s("RCL");
      rec(s, bl_context_restore_clipping(&s.ctx));
    }
  }
  else if (k < 98) {
    uint32_t which = r.below(3);
    if (which == 0) {
      put_s("CA");
      rec(s, bl_context_clear_all(&s.ctx));
    }
    else if (which == 1) {
      put_s("CRI");
      BLRectI rc(icoord(r, int(lim)), icoord(r, int(lim)), int(r.below(uint32_t(lim) + 1)), int(r.below(uint32_t(lim) + 1)));
      put_i(rc.x); put_i(rc.y); put_i(rc.w); put_i(rc.h);
      rec(s, bl_context_clear_rect_i(&s.ctx, &rc));
    }
    else {
      put_s("CRD");
      BLRect rc(coord(r, lim), coord(r, lim), extent(r, lim), extent(r, lim));
      put_d(rc.x); put_d(rc.y); put_d(rc.w); put_d(rc.h);
      rec(s, bl_context_clear_rect_d(&s.ctx, &rc));
    }
  }
  else {
    put_s("UM");
    rec(s, bl_context_user_to_meta(&s.ctx));
  }
}

// Scenes
// ======

static const uint32_t kFormats[] = { BL_FORMAT_PRGB32, BL_FORMAT_XRGB32, BL_FORMAT_A8 };

static bool begin_scene(Scene& s, const char* name, int w, int h, uint32_t fmt, uint32_t bgSeed) {
  s.w = w;
  s.h = h;
  s.fmt = fmt;
  put_s(name);
  put_i(w);
  put_i(h);
  put_i(fmt);
  put_x(bgSeed);
  gen_image(s.dst, w, h, fmt, bgSeed);

  BLContextCreateInfo cci {};
  cci.flags = getenv("CONTEXT_DUMP_JIT") ? 0u : BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;
  BLResult r = s.ctx.begin(s.dst, cci);
  if (r != BL_SUCCESS) {
    fprintf(stderr, "begin failed: %08X\n", r);
    exit(1);
  }
  g_calls.clear();
  g_log = true;
  return true;
}

static void end_scene(Scene& s, bool pixels) {
  g_log = false;
  uint32_t errorFlags = uint32_t(s.ctx.accumulated_error_flags());
  s.ctx.end();

  put_s("=");
  put_x64(hash_image(s.dst));
  put_x(errorFlags);
  put_i(int(s.results.size()));
  for (const auto& p : s.results) {
    char b[48];
    snprintf(b, sizeof(b), "%d:%X", p.first, p.second);
    put_s(b);
  }

  if (pixels) {
    put_s("px");
    BLImageData d;
    s.dst.get_data(&d);
    uint32_t bpp = d.format == BL_FORMAT_A8 ? 1 : 4;
    for (int y = 0; y < d.size.h; y++) {
      const uint8_t* row = static_cast<const uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride;
      for (int x = 0; x < d.size.w; x++) {
        if (bpp == 1) {
          char b[8];
          snprintf(b, sizeof(b), "%02X", row[x]);
          put_s(b);
        }
        else {
          uint32_t v;
          memcpy(&v, row + x * 4, 4);
          put_x(v);
        }
      }
    }
  }

  if (!g_calls.empty()) {
    put_s("|");
    std::vector<LibmCall> unique;
    for (const LibmCall& c : g_calls) {
      bool found = false;
      for (const LibmCall& u : unique) {
        if (u.fn == c.fn && memcmp(&u.a, &c.a, 8) == 0 && memcmp(&u.b, &c.b, 8) == 0) {
          found = true;
          break;
        }
      }
      if (!found) unique.push_back(c);
    }
    for (const LibmCall& c : unique) {
      char fn[2] = {c.fn, 0};
      put_s(fn);
      put_d(c.a);
      if (c.fn == 'A' || c.fn == 'p') put_d(c.b);
      put_d(c.r);
    }
  }
  g_calls.clear();
  puts(g_line.c_str());
  g_line.clear();
}

static void random_scenes(uint32_t count) {
  for (uint32_t k = 0; k < count; k++) {
    Lcg r(5000 + k);
    int w, h;
    switch (r.below(6)) {
      case 0: w = 1 + int(r.below(8)); h = 1 + int(r.below(8)); break;
      case 1: w = 100 + int(r.below(160)); h = 20 + int(r.below(60)); break;
      default: w = 8 + int(r.below(72)); h = 8 + int(r.below(72)); break;
    }
    uint32_t fmt = kFormats[r.below(3)];
    char name[32];
    snprintf(name, sizeof(name), "%srnd%u", k % 50 == 0 ? "px_" : "", k);
    if (k % 50 == 0) { w = 12; h = 9; }
    Scene s;
    begin_scene(s, name, w, h, fmt, r.next());
    uint32_t n = 3 + r.below(13);
    for (uint32_t i = 0; i < n; i++)
      op_random(s, r);
    end_scene(s, k % 50 == 0);
  }
}

// Hand-Written Scenes
// ===================

// Strokes with every cap and join of an open and a closed figure, with
// transform order before/after a non-uniform scale.
static void scenes_strokes() {
  for (uint32_t fmtI = 0; fmtI < 3; fmtI++) {
    for (uint32_t cap = 0; cap <= BL_STROKE_CAP_MAX_VALUE; cap++) {
      for (uint32_t join = 0; join <= BL_STROKE_JOIN_MAX_VALUE; join++) {
        if (fmtI != 0 && ((cap + join) % 5) != fmtI) continue;
        char name[48];
        snprintf(name, sizeof(name), "stroke_c%u_j%u", cap, join);
        Scene s;
        begin_scene(s, name, 64, 48, kFormats[fmtI], 77 + cap * 8 + join);
        put_s("CAPS"); put_i(cap); rec(s, bl_context_set_stroke_caps(&s.ctx, BLStrokeCap(cap)));
        put_s("JN"); put_i(join); rec(s, bl_context_set_stroke_join(&s.ctx, BLStrokeJoin(join)));
        double width = 2.5 + cap * 0.75 + join * 0.5;
        put_s("SW"); put_d(width); rec(s, bl_context_set_stroke_width(&s.ctx, width));
        Lcg r(900 + cap * 16 + join);
        for (int i = 0; i < 3; i++) {
          put_s("SPO");
          BLPoint o(0.0, 0.0);
          put_d(o.x); put_d(o.y);
          BLPath path;
          gen_path(r, path, 48.0, false);
          Style st;
          gen_style(r, st, 48.0);
          rec(s, stroke_path_d(s, o, path, st));
        }
        put_s("TO"); put_i(join & 1); rec(s, bl_context_set_stroke_transform_order(&s.ctx, BLStrokeTransformOrder(join & 1)));
        double d[2] = { 1.5, 0.75 };
        put_s("T"); put_i(BL_TRANSFORM_OP_SCALE); put_d(d[0]); put_d(d[1]);
        rec(s, bl_context_apply_transform_op(&s.ctx, BL_TRANSFORM_OP_SCALE, d));
        put_s("S");
        Geometry g;
        gen_geometry(r, g, 40.0, true);
        Style st;
        gen_style(r, st, 40.0);
        rec(s, stroke_geometry(s, g.type, g.data(), st));
        end_scene(s, false);
      }
    }
  }
}

// Gradients of every type, extend mode and quality, with style transform
// modes.
static void scenes_gradients() {
  for (uint32_t fmtI = 0; fmtI < 3; fmtI++) {
    for (uint32_t type = 0; type < 3; type++) {
      for (uint32_t extend = 0; extend < 3; extend++) {
        for (uint32_t quality = 0; quality <= BL_GRADIENT_QUALITY_MAX_VALUE; quality++) {
          char name[48];
          snprintf(name, sizeof(name), "%sgrad_t%u_e%u_q%u", (type == 1 && extend == 1 && quality == 2 && fmtI == 0) ? "px_" : "", type, extend, quality);
          Scene s;
          int w = 40, h = 32;
          if (strncmp(name, "px_", 3) == 0) { w = 16; h = 12; }
          begin_scene(s, name, w, h, kFormats[fmtI], 300 + type * 9 + extend * 3 + quality);
          put_s("HT"); put_i(BL_CONTEXT_HINT_GRADIENT_QUALITY); put_i(quality);
          rec(s, bl_context_set_hint(&s.ctx, BL_CONTEXT_HINT_GRADIENT_QUALITY, quality));
          Lcg r(1300 + type * 9 + extend * 3 + quality);
          for (int i = 0; i < 3; i++) {
            if (i == 1) {
              uint32_t op = r.below(2) ? BL_TRANSFORM_OP_ROTATE : BL_TRANSFORM_OP_SKEW;
              double d[2] = { r.range(-1.0, 1.0), r.range(-0.4, 0.4) };
              put_s("T"); put_i(op); put_d(d[0]);
              if (op == BL_TRANSFORM_OP_SKEW) put_d(d[1]);
              rec(s, bl_context_apply_transform_op(&s.ctx, BLTransformOp(op), d));
            }
            put_s("ST"); put_i(0);
            BLGradient g;
            gen_gradient(r, g, 40.0, int(type), int(extend));
            uint32_t mode = uint32_t(i) % 3;
            put_i(mode);
            rec(s, bl_context_set_fill_style_with_mode(&s.ctx, &g, BLContextStyleTransformMode(mode)));
            put_s("F");
            Geometry geo;
            gen_geometry(r, geo, 40.0);
            put_s("-");
            Style st;
            rec(s, fill_geometry(s, geo.type, geo.data(), st));
          }
          end_scene(s, strncmp(name, "px_", 3) == 0);
        }
      }
    }
  }
}

// Patterns of every extend mode and quality, explicit and implicit, with
// several transforms.
static void scenes_patterns() {
  for (uint32_t fmtI = 0; fmtI < 3; fmtI++) {
    for (uint32_t extend = 0; extend < 9; extend++) {
      for (uint32_t quality = 0; quality <= BL_PATTERN_QUALITY_MAX_VALUE; quality++) {
        char name[48];
        snprintf(name, sizeof(name), "%spat_e%u_q%u", (extend == 6 && quality == 1 && fmtI == 0) ? "px_" : "", extend, quality);
        Scene s;
        int w = 48, h = 40;
        if (strncmp(name, "px_", 3) == 0) { w = 14; h = 10; }
        begin_scene(s, name, w, h, kFormats[fmtI], 500 + extend * 2 + quality);
        put_s("HT"); put_i(BL_CONTEXT_HINT_PATTERN_QUALITY); put_i(quality);
        rec(s, bl_context_set_hint(&s.ctx, BL_CONTEXT_HINT_PATTERN_QUALITY, quality));
        Lcg r(1500 + extend * 2 + quality + fmtI * 100);
        for (int i = 0; i < 4; i++) {
          if (i == 2) {
            double d[2] = { 0.375, -0.625 };
            put_s("T"); put_i(BL_TRANSFORM_OP_TRANSLATE); put_d(d[0]); put_d(d[1]);
            rec(s, bl_context_apply_transform_op(&s.ctx, BL_TRANSFORM_OP_TRANSLATE, d));
          }
          if (i == 3) {
            double d[1] = { 0.3 };
            put_s("T"); put_i(BL_TRANSFORM_OP_ROTATE); put_d(d[0]);
            rec(s, bl_context_apply_transform_op(&s.ctx, BL_TRANSFORM_OP_ROTATE, d));
          }
          put_s("F");
          Geometry geo;
          gen_geometry(r, geo, 48.0);
          Style st;
          st.kind = kStyleObject;
          BLPattern p;
          gen_pattern(r, p, 48.0, int(extend));
          st.obj = p;
          rec(s, fill_geometry(s, geo.type, geo.data(), st));
        }
        end_scene(s, strncmp(name, "px_", 3) == 0);
      }
    }
  }
}

// Every composition operator with solid and non-solid sources (the static
// runtime only provides SrcCopy and SrcOver, operators that don't simplify
// to them fail with BL_ERROR_NOT_IMPLEMENTED - which also proves that the
// JIT is not used).
static void scenes_comp_ops() {
  for (uint32_t fmtI = 0; fmtI < 3; fmtI++) {
    for (uint32_t op = 0; op <= BL_COMP_OP_MAX_VALUE; op++) {
      char name[48];
      snprintf(name, sizeof(name), "compop_%u", op);
      Scene s;
      begin_scene(s, name, 24, 20, kFormats[fmtI], 700 + op);
      put_s("CO"); put_i(op); rec(s, bl_context_set_comp_op(&s.ctx, BLCompOp(op)));
      Lcg r(1700 + op + fmtI * 100);
      for (int i = 0; i < 6; i++) {
        put_s("F");
        Geometry geo;
        gen_geometry(r, geo, 24.0);
        Style st;
        gen_style(r, st, 24.0);
        rec(s, fill_geometry(s, geo.type, geo.data(), st));
      }
      put_s("CA"); rec(s, bl_context_clear_all(&s.ctx));
      put_s("FA");
      Style st;
      st.kind = kStyleRgba32;
      st.c32 = 0x80402010u;
      put_s("c"); put_x(st.c32);
      rec(s, fill_all(s, st));
      end_scene(s, false);
    }
  }
}

// Text with the committed ABeeZee font.
static void scenes_text() {
  for (uint32_t fmtI = 0; fmtI < 3; fmtI++) {
    for (uint32_t i = 0; i < 6; i++) {
      char name[48];
      snprintf(name, sizeof(name), "text_%u", i);
      Scene s;
      begin_scene(s, name, 120, 40, kFormats[fmtI], 900 + i);
      Lcg r(1900 + i + fmtI * 10);
      if (i >= 3) {
        put_s("SW"); put_d(1.25); rec(s, bl_context_set_stroke_width(&s.ctx, 1.25));
        op_transform(s, r, 40.0);
      }
      // Miter joins (round joins and caps make many libm calls, they are
      // covered by the stroke scenes).
      put_s("JN"); put_i(BL_STROKE_JOIN_MITER_BEVEL); rec(s, bl_context_set_stroke_join(&s.ctx, BL_STROKE_JOIN_MITER_BEVEL));
      for (int k = 0; k < 4; k++)
        op_text(s, r, 40.0, (k & 1) != 0 && i >= 2, (k & 2) != 0);
      end_scene(s, false);
    }
  }
}

// Blits (aligned, fractional, scaled, with areas) and masks.
static void scenes_blits() {
  for (uint32_t fmtI = 0; fmtI < 3; fmtI++) {
    for (uint32_t i = 0; i < 8; i++) {
      char name[48];
      snprintf(name, sizeof(name), "blit_%u", i);
      Scene s;
      begin_scene(s, name, 50, 40, kFormats[fmtI], 1100 + i);
      Lcg r(2100 + i + fmtI * 16);
      if (i & 1) {
        put_s("GA"); put_d(0.625); rec(s, bl_context_set_global_alpha(&s.ctx, 0.625));
      }
      if (i & 2) op_transform(s, r, 40.0);
      if (i & 4) {
        put_s("HT"); put_i(BL_CONTEXT_HINT_PATTERN_QUALITY); put_i(0);
        rec(s, bl_context_set_hint(&s.ctx, BL_CONTEXT_HINT_PATTERN_QUALITY, 0));
      }
      for (int k = 0; k < 6; k++) {
        if (k == 4) op_mask(s, r, 40.0);
        else op_blit(s, r, 40.0);
      }
      end_scene(s, false);
    }
  }
}

// Save / restore, cookies, clipping and state errors.
static void scenes_state() {
  for (uint32_t fmtI = 0; fmtI < 3; fmtI++) {
    for (uint32_t i = 0; i < 10; i++) {
      char name[48];
      snprintf(name, sizeof(name), "state_%u", i);
      Scene s;
      begin_scene(s, name, 40, 30, kFormats[fmtI], 1300 + i);
      Lcg r(2300 + i + fmtI * 16);
      for (int k = 0; k < 24; k++) {
        uint32_t c = r.below(4);
        if (c == 0) {
          put_s("SVC");
          BLContextCookie ck;
          rec(s, bl_context_save(&s.ctx, &ck));
          s.cookies.push_back(ck);
        }
        else if (c == 1 && !s.cookies.empty()) {
          uint32_t j = r.below(uint32_t(s.cookies.size()));
          put_s("RSC"); put_i(j);
          rec(s, bl_context_restore(&s.ctx, &s.cookies[j]));
        }
        else {
          op_random(s, r);
        }
      }
      // Invalid values.
      put_s("CO"); put_i(BL_COMP_OP_MAX_VALUE + 1); rec(s, bl_context_set_comp_op(&s.ctx, BLCompOp(BL_COMP_OP_MAX_VALUE + 1)));
      put_s("FR"); put_i(2); rec(s, bl_context_set_fill_rule(&s.ctx, BLFillRule(2)));
      put_s("HT"); put_i(1); put_i(3); rec(s, bl_context_set_hint(&s.ctx, BL_CONTEXT_HINT_GRADIENT_QUALITY, 3));
      put_s("HT"); put_i(5); put_i(0); rec(s, bl_context_set_hint(&s.ctx, BLContextHint(5), 0));
      put_s("CAPS"); put_i(6); rec(s, bl_context_set_stroke_caps(&s.ctx, BLStrokeCap(6)));
      put_s("FA");
      Style st;
      gen_style(r, st, 40.0);
      rec(s, fill_all(s, st));
      end_scene(s, false);
    }
  }
}

int main() {
  BLFontFace face;
  g_face_ptr = &face;
  BLResult r = g_face.create_from_file("test/data/fonts/ABeeZee-Regular.ttf");
  if (r != BL_SUCCESS) {
    fprintf(stderr, "cannot load test/data/fonts/ABeeZee-Regular.ttf (run from the repository root)\n");
    return 1;
  }

  // Which pipeline runtime the context uses (0 = static / reference).
  {
    BLImage img(4, 4, BL_FORMAT_PRGB32);
    BLContextCreateInfo cci {};
    cci.flags = getenv("CONTEXT_DUMP_JIT") ? 0u : BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;
    BLContext ctx(img, cci);
    BLRasterContextImpl* impl = static_cast<BLRasterContextImpl*>(ctx._impl());
    put_s("runtime");
    put_i(int(impl->pipe_provider.runtime()->runtime_type()));
    puts(g_line.c_str());
    g_line.clear();
  }

  scenes_strokes();
  scenes_gradients();
  scenes_patterns();
  scenes_comp_ops();
  scenes_text();
  scenes_blits();
  scenes_state();
  random_scenes(160);
  return 0;
}
