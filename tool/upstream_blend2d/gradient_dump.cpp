// Records what upstream computes for the gradient and pattern styles and the
// pipeline fetch data (test/data/blend2d_gradient.txt, compared by
// test/blend2d/gradient_upstream_test.dart):
//
//   === lut       generic gradient LUT interpolation (interpolate_prgb32 and
//                 interpolate_prgb64 of pixelops/interpolation.cpp - called
//                 directly, X86 builds otherwise select the SSE2/AVX2 ones)
//   === info      GradientInternal::ensure_info() of stop arrays
//   === gapi      BLGradient API scripts (stops, values, copy-on-write)
//   === papi      BLPattern API scripts
//   === fetchp    FetchUtils::init_pattern_*() results (all fields)
//   === fetchg    FetchUtils::init_gradient() results (all fields)
//
// Inputs come from the LCG below (the same as in the Dart test) and every
// line carries its inputs, so the Dart test only parses and recomputes.
// Doubles are printed as their IEEE bits (%016llX), floats as %08X.
// `fetchg` lines end with the libm calls the case made (`| A y x r s x r
// c x r`, recorded by interposing atan2/sin/cos/__sincos_stret; macOS only)
// so the Dart test can replay upstream's libm.

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/gradient_p.h>
#include <blend2d/core/image_p.h>
#include <blend2d/core/matrix_p.h>
#include <blend2d/core/pattern_p.h>
#include <blend2d/core/rgba_p.h>
#include <blend2d/pipeline/pipedefs_p.h>
#include <blend2d/pixelops/funcs_p.h>
#include <blend2d/support/math_p.h>

#include <dlfcn.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <string>
#include <vector>

using namespace bl;

// libm interposition
// ==================

static void* libsystem() {
  static void* h = dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
  return h;
}

struct LibmCall { char fn; double a, b, r; };
static std::vector<LibmCall> g_calls;
static bool g_log = false;

typedef double (*F1)(double);
typedef double (*F2)(double, double);

extern "C" double sin(double x) {
  static F1 f = (F1)dlsym(libsystem(), "sin");
  double r = f(x);
  if (g_log) g_calls.push_back(LibmCall{'s', x, 0.0, r});
  return r;
}

extern "C" double cos(double x) {
  static F1 f = (F1)dlsym(libsystem(), "cos");
  double r = f(x);
  if (g_log) g_calls.push_back(LibmCall{'c', x, 0.0, r});
  return r;
}

extern "C" double atan2(double y, double x) {
  static F2 f = (F2)dlsym(libsystem(), "atan2");
  double r = f(y, x);
  if (g_log) g_calls.push_back(LibmCall{'A', y, x, r});
  return r;
}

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

// Output & Inputs
// ===============

static std::string g_line;

static void put_s(const char* s) {
  if (!g_line.empty()) g_line += ' ';
  g_line += s;
}

static void put_u(unsigned long long v) { char b[32]; snprintf(b, sizeof(b), "%llu", v); put_s(b); }
static void put_i(long long v) { char b[32]; snprintf(b, sizeof(b), "%lld", v); put_s(b); }
static void put_x32(uint32_t v) { char b[16]; snprintf(b, sizeof(b), "%08X", v); put_s(b); }
static void put_x64(uint64_t v) { char b[24]; snprintf(b, sizeof(b), "%016llX", (unsigned long long)v); put_s(b); }
static void put_d(double v) { uint64_t u; memcpy(&u, &v, 8); put_x64(u); }
static void put_f(float v) { uint32_t u; memcpy(&u, &v, 4); put_x32(u); }

static void end_line() {
  printf("%s\n", g_line.c_str());
  g_line.clear();
}

static void put_libm() {
  put_s("|");
  for (const LibmCall& c : g_calls) {
    char fn[2] = {c.fn, 0};
    put_s(fn);
    put_d(c.a);
    if (c.fn == 'A') put_d(c.b);
    put_d(c.r);
  }
  g_calls.clear();
}

struct Lcg {
  uint32_t s;
  explicit Lcg(uint32_t seed) : s(seed) {}
  uint32_t next() { s = s * 1664525u + 1013904223u; return s; }
  // [0, n)
  uint32_t below(uint32_t n) { return uint32_t((uint64_t(next()) * n) >> 32); }
  // [0, 1) with 24 bits.
  double unit() { return double(next() >> 8) / 16777216.0; }
  double range(double a, double b) { return a + (b - a) * unit(); }
};

static uint32_t fnv_words(const uint32_t* p, size_t n) {
  uint32_t h = 2166136261u;
  for (size_t i = 0; i < n; i++)
    h = (h ^ p[i]) * 16777619u;
  return h;
}

// Stops: offsets from a small grid (duplicates likely), random colors.
static size_t gen_stops(Lcg& r, BLGradientStop* stops, size_t max_n, bool sorted) {
  size_t n = 1 + r.below(uint32_t(max_n));
  static const double grid[] = {0.0, 0.0, 0.001, 0.1, 0.25, 0.3333, 0.5, 0.5, 0.75, 0.9, 0.999, 1.0, 1.0};
  for (size_t i = 0; i < n; i++) {
    double off = (r.below(3) == 0) ? r.unit() : grid[r.below(13)];
    uint32_t kind = r.below(4);
    uint64_t c = uint64_t(r.next()) << 32;
    c |= r.next();
    if (kind == 0) c |= 0xFFFF000000000000u;   // opaque
    if (kind == 1) c &= 0x0000FFFFFFFFFFFFu;   // transparent
    if (kind == 2) {                           // 8-bit expanded
      uint32_t c32 = uint32_t(c);
      c = RgbaInternal::rgba64FromRgba32(c32);
    }
    stops[i].offset = off;
    stops[i].rgba.value = c;
  }
  if (sorted) {
    for (size_t i = 1; i < n; i++)
      for (size_t j = i; j > 0 && stops[j - 1].offset > stops[j].offset; j--) {
        BLGradientStop t = stops[j]; stops[j] = stops[j - 1]; stops[j - 1] = t;
      }
  }
  return n;
}

// Sorted stops without 3 equal offsets in a row (BL_DATA_ANALYSIS_CONFORMING).
static size_t gen_conforming_stops(Lcg& r, BLGradientStop* stops, size_t max_n) {
  for (;;) {
    size_t n = gen_stops(r, stops, max_n, true);
    bool ok = true;
    for (size_t j = 2; j < n; j++)
      if (stops[j].offset == stops[j - 1].offset && stops[j - 1].offset == stops[j - 2].offset)
        ok = false;
    if (ok)
      return n;
  }
}

static void put_stops(const BLGradientStop* stops, size_t n) {
  put_u(n);
  for (size_t i = 0; i < n; i++) {
    put_d(stops[i].offset);
    put_x64(stops[i].rgba.value);
  }
}

static uint32_t hash_stops(const BLGradientStop* stops, size_t n) {
  uint32_t h = 2166136261u;
  for (size_t i = 0; i < n; i++) {
    uint64_t o; memcpy(&o, &stops[i].offset, 8);
    uint64_t c = stops[i].rgba.value;
    h = (h ^ uint32_t(o)) * 16777619u;
    h = (h ^ uint32_t(o >> 32)) * 16777619u;
    h = (h ^ uint32_t(c)) * 16777619u;
    h = (h ^ uint32_t(c >> 32)) * 16777619u;
  }
  return h;
}

// === lut
// =======

static void dump_lut() {
  printf("=== lut\n");
  Lcg r(1);
  static const uint32_t sizes[] = {1, 2, 3, 8, 16, 255, 256, 512, 1024};
  static uint32_t lut32[1024];
  static uint64_t lut64[1024];
  for (uint32_t k = 0; k < 250; k++) {
    BLGradientStop stops[8];
    size_t n = gen_stops(r, stops, 8, true);
    uint32_t size = sizes[r.below(9)];

    PixelOps::Interpolation::interpolate_prgb32(lut32, size, stops, n);
    PixelOps::Interpolation::interpolate_prgb64(lut64, size, stops, n);

    put_s("lut");
    put_u(size);
    put_stops(stops, n);
    put_x32(fnv_words(lut32, size));
    put_x32(fnv_words(reinterpret_cast<uint32_t*>(lut64), size * 2));
    if (size <= 16) {
      for (uint32_t i = 0; i < size; i++) put_x32(lut32[i]);
      for (uint32_t i = 0; i < size; i++) put_x64(lut64[i]);
    }
    end_line();
  }
}

// === info
// ========

static void dump_info() {
  printf("=== info\n");
  Lcg r(2);
  for (uint32_t k = 0; k < 300; k++) {
    BLGradientStop stops[6];
    size_t n = gen_conforming_stops(r, stops, 6);
    // Make some stops share colors (no transition) or alpha.
    if (r.below(3) == 0) for (size_t i = 1; i < n; i++) stops[i].rgba = stops[0].rgba;
    if (r.below(4) == 0) for (size_t i = 0; i < n; i++) stops[i].rgba.value &= 0x00FF00FF00FF00FFu;

    BLGradient g;
    g.assign_stops(stops, n);
    BLGradientPrivateImpl* impl = GradientInternal::get_impl(&g);
    BLGradientInfo info = GradientInternal::ensure_info(impl);

    put_s("info");
    put_stops(stops, n);
    put_x32(info.packed);
    put_u(info.lut_size(false));
    put_u(info.lut_size(true));
    end_line();
  }
}

// === gapi
// ========

static void put_g(const BLGradient& g) {
  put_u(g.size());
  put_u(g.capacity());
  put_x32(hash_stops(g.stops(), g.size()));
}

static void dump_gapi() {
  printf("=== gapi\n");
  Lcg r(3);
  for (uint32_t k = 0; k < 120; k++) {
    BLGradient g;
    BLGradient copy;
    uint32_t nops = 1 + r.below(16);

    put_s("g");
    put_u(nops);
    for (uint32_t i = 0; i < nops; i++) {
      uint32_t op = r.below(18);
      BLResult res = BL_SUCCESS;
      long long extra = 0;
      // Avoid the proven upstream bugs (see dump_proof()), the port fixes
      // them: removing stops of a shared gradient and reserving less than
      // its size become "drop the copy" (op 13).
      bool shared = GradientInternal::get_impl(&g) == GradientInternal::get_impl(&copy);
      if (shared && (op >= 4 && op <= 7))
        op = 13;
      put_u(op);
      switch (op) {
        case 0: case 1: case 2: {
          double off = (r.below(4) == 0) ? r.range(-0.2, 1.2) : double(r.below(9)) / 8.0;
          uint32_t c = r.next();
          put_d(off); put_x32(c);
          res = g.add_stop(off, BLRgba32(c));
          break;
        }
        case 3: {
          double off = double(r.below(9)) / 8.0;
          uint64_t c = uint64_t(r.next()) << 32;
          c |= r.next();
          put_d(off); put_x64(c);
          res = g.add_stop(off, BLRgba64(c));
          break;
        }
        case 4: {
          uint32_t idx = r.below(uint32_t(g.size() + 2));
          put_u(idx);
          res = g.remove_stop(idx);
          break;
        }
        case 5: {
          double off = double(r.below(9)) / 8.0;
          uint32_t all = r.below(2);
          put_d(off); put_u(all);
          res = g.remove_stop_by_offset(off, all != 0);
          break;
        }
        case 6: {
          uint32_t a = r.below(uint32_t(g.size() + 2));
          uint32_t b = r.below(uint32_t(g.size() + 3));
          put_u(a); put_u(b);
          res = g.remove_stops(BLRange{a, b});
          break;
        }
        case 7: {
          double a = double(r.below(9)) / 8.0;
          double b = double(r.below(9)) / 8.0;
          put_d(a); put_d(b);
          res = g.remove_stops_by_offset(a, b);
          break;
        }
        case 8: {
          uint32_t idx = r.below(uint32_t(g.size() + 1));
          double off = double(r.below(9)) / 8.0;
          uint32_t c = r.next();
          put_u(idx); put_d(off); put_x32(c);
          res = g.replace_stop(idx, off, BLRgba32(c));
          break;
        }
        case 9: case 10: {
          // Only conforming (sorted, no 3 equal offsets) stop arrays: upstream
          // drops the last stop of the others (see dump_proof()).
          BLGradientStop stops[12];
          size_t n = gen_conforming_stops(r, stops, 12);
          put_stops(stops, n);
          res = g.assign_stops(stops, n);
          break;
        }
        case 11: {
          res = g.reset_stops();
          break;
        }
        case 12: {
          copy = g;
          break;
        }
        case 13: {
          copy.reset();
          break;
        }
        case 14: {
          uint32_t idx = r.below(7);
          double v = r.range(-10.0, 10.0);
          put_u(idx); put_d(v);
          res = g.set_value(idx, v);
          break;
        }
        case 15: {
          uint32_t n = r.below(40);
          if (shared && n < g.size())
            n = uint32_t(g.size());
          put_u(n);
          res = g.reserve(n);
          break;
        }
        case 16: {
          res = g.shrink();
          break;
        }
        case 17: {
          double off = double(r.below(9)) / 8.0;
          put_d(off);
          extra = (long long)(intptr_t)g.index_of_stop(off);
          break;
        }
      }
      put_u(res);
      put_i(extra);
      put_g(g);
      put_g(copy);
      put_u(g.equals(copy));
    }
    put_d(g.value(0));
    put_d(g.value(5));
    end_line();
  }
}

// === papi
// ========

static void dump_papi() {
  printf("=== papi\n");
  Lcg r(4);
  for (uint32_t k = 0; k < 100; k++) {
    uint32_t w = 1 + r.below(20);
    uint32_t h = 1 + r.below(20);
    BLImage img(int(w), int(h), BL_FORMAT_PRGB32);
    BLPattern p;
    BLPattern copy;
    uint32_t nops = 1 + r.below(10);

    put_s("p");
    put_u(w); put_u(h);
    put_u(nops);
    for (uint32_t i = 0; i < nops; i++) {
      uint32_t op = r.below(9);
      BLResult res = BL_SUCCESS;
      put_u(op);
      switch (op) {
        case 0: {
          uint32_t em = r.below(10);
          put_u(em);
          res = p.create(img, BLExtendMode(em));
          break;
        }
        case 1: {
          BLRectI a;
          a.x = int(r.below(w + 2)) - 1;
          a.y = int(r.below(h + 2)) - 1;
          a.w = int(r.below(w + 2));
          a.h = int(r.below(h + 2));
          put_i(a.x); put_i(a.y); put_i(a.w); put_i(a.h);
          res = p.set_area(a);
          break;
        }
        case 2: {
          res = p.reset_area();
          break;
        }
        case 3: {
          uint32_t em = r.below(10);
          put_u(em);
          res = p.set_extend_mode(BLExtendMode(em));
          break;
        }
        case 4: {
          double x = double(int(r.below(9)) - 4);
          double y = double(int(r.below(9)) - 4);
          put_d(x); put_d(y);
          res = p.translate(x, y);
          break;
        }
        case 5: {
          double s = double(1 + r.below(4)) * 0.5;
          put_d(s);
          res = p.scale(s);
          break;
        }
        case 6: {
          res = p.reset_transform();
          break;
        }
        case 7: {
          copy = p;
          break;
        }
        case 8: {
          res = p.reset();
          break;
        }
      }
      BLRectI a = p.area();
      BLMatrix2D m = p.transform();
      put_u(res);
      put_i(a.x); put_i(a.y); put_i(a.w); put_i(a.h);
      put_u(p.extend_mode());
      put_u(p.transform_type());
      put_d(m.m00); put_d(m.m20); put_d(m.m21);
      put_u(p.get_image().width());
      put_u(p.equals(copy));
    }
    end_line();
  }
}

// === fetchp
// ==========

static void put_fetch_pattern(const Pipeline::FetchData::Pattern& f, Pipeline::Signature sig) {
  put_x32(sig.value);
  Pipeline::FetchType ft = sig.fetch_type();
  if (sig.has_pending_flag())
    return;
  if (ft <= Pipeline::FetchType::kPatternFxFyRoR) {
    const auto& s = f.simple;
    put_i(s.tx); put_i(s.ty); put_i(s.rx); put_i(s.ry);
    {
      char b[40];
      for (uint32_t i = 0; i < 16; i++) snprintf(b + i * 2, 3, "%02X", s.ix.x1_16[i]);
      put_s(b);
    }
    put_u(s.wa); put_u(s.wb); put_u(s.wc); put_u(s.wd);
    put_i(s.v_extend_data.stride[0]); put_i(s.v_extend_data.stride[1]);
    put_u(s.v_extend_data.y_stop[0]); put_u(s.v_extend_data.y_stop[1]);
    put_u(s.v_extend_data.y_rewind_offset); put_i(s.v_extend_data.pixel_ptr_rewind_offset);
  }
  else {
    const auto& a = f.affine;
    put_x64(a.xx.u64); put_x64(a.xy.u64); put_x64(a.yx.u64); put_x64(a.yy.u64);
    put_x64(a.tx.u64); put_x64(a.ty.u64); put_x64(a.ox.u64); put_x64(a.oy.u64);
    put_x64(a.rx.u64); put_x64(a.ry.u64); put_x64(a.xx2.u64); put_x64(a.xy2.u64);
    put_i(a.min_x); put_i(a.min_y); put_i(a.max_x); put_i(a.max_y); put_i(a.cor_x); put_i(a.cor_y);
    put_d(a.tw); put_d(a.th);
    uint32_t am[2]; memcpy(am, a.addr_mul32, 8);
    put_x32(am[0]); put_x32(am[1]);
  }
}

static void gen_matrix(Lcg& r, BLMatrix2D& m) {
  uint32_t kind = r.below(6);
  if (kind == 0) {
    // Translation with a fractional part (falls back to fx/fy).
    double tx = r.range(-40.0, 40.0);
    double ty = r.range(-40.0, 40.0);
    m.reset(1.0, 0.0, 0.0, 1.0, tx, ty);
  }
  else if (kind == 1) {
    // Integral translation.
    double tx = double(int(r.below(81)) - 40);
    double ty = double(int(r.below(81)) - 40);
    m.reset(1.0, 0.0, 0.0, 1.0, tx, ty);
  }
  else if (kind == 2) {
    // Scaling (possibly negative).
    double sx = r.range(-4.0, 4.0);
    double sy = r.range(-4.0, 4.0);
    double tx = r.range(-20.0, 20.0);
    double ty = r.range(-20.0, 20.0);
    m.reset(sx, 0.0, 0.0, sy, tx, ty);
  }
  else if (kind == 3) {
    // Singular.
    m.reset(1.0, 2.0, 0.5, 1.0, 0.0, 0.0);
  }
  else {
    double v[6];
    v[0] = r.range(-3.0, 3.0);
    v[1] = r.range(-2.0, 2.0);
    v[2] = r.range(-2.0, 2.0);
    v[3] = r.range(-3.0, 3.0);
    v[4] = r.range(-50.0, 50.0);
    v[5] = r.range(-50.0, 50.0);
    m.reset(v[0], v[1], v[2], v[3], v[4], v[5]);
  }
}

static void put_matrix(const BLMatrix2D& m) {
  put_d(m.m00); put_d(m.m01); put_d(m.m10); put_d(m.m11); put_d(m.m20); put_d(m.m21);
}

static void dump_fetchp() {
  printf("=== fetchp\n");
  Lcg r(5);
  static uint8_t pixels[64];
  for (uint32_t k = 0; k < 400; k++) {
    uint32_t kind = r.below(3);
    uint32_t em = r.below(9);
    uint32_t quality = r.below(2);
    uint32_t bpp = r.below(2) ? 4 : 1;
    // Empty images are never patterns of a rendering context; a zero height
    // divides by zero in init_pattern_affine() (`xy2 %= th`, SIGFPE on X86).
    int w = 1 + int(r.below(11));
    int h = 1 + int(r.below(11));
    if (r.below(8) == 0) w = 30000 + int(r.below(5000));
    intptr_t stride = intptr_t(w) * intptr_t(bpp) + intptr_t(r.below(5));
    if (r.below(6) == 0) stride = -stride;
    if (r.below(16) == 0) stride = 40000;

    Pipeline::FetchData::Pattern f;
    memset(&f, 0, sizeof(f));
    Pipeline::FetchUtils::init_image_source(f, pixels, stride, w, h);

    Pipeline::Signature sig{};
    put_s("fp");
    put_u(kind); put_u(em); put_u(quality); put_u(bpp);
    put_i(w); put_i(h); put_i(stride);
    if (kind == 0) {
      int x = int(r.below(201)) - 100;
      int y = int(r.below(201)) - 100;
      put_i(x); put_i(y);
      sig = Pipeline::FetchUtils::init_pattern_ax_ay(f, BLExtendMode(em), x, y);
    }
    else if (kind == 1) {
      int64_t tx64 = int64_t(r.below(60000)) - 30000;
      int64_t ty64 = int64_t(r.below(60000)) - 30000;
      if (r.below(4) == 0) tx64 &= ~int64_t(0xFF);
      if (r.below(4) == 0) ty64 &= ~int64_t(0xFF);
      put_i(tx64); put_i(ty64);
      sig = Pipeline::FetchUtils::init_pattern_fx_fy(f, BLExtendMode(em), BLPatternQuality(quality), bpp, tx64, ty64);
    }
    else {
      BLMatrix2D m;
      gen_matrix(r, m);
      put_matrix(m);
      sig = Pipeline::FetchUtils::init_pattern_affine(f, BLExtendMode(em), BLPatternQuality(quality), bpp, m);
    }
    put_s("=");
    put_fetch_pattern(f, sig);
    end_line();
  }
}

// === fetchg
// ==========

static void dump_fetchg() {
  printf("=== fetchg\n");
  Lcg r(6);
  static uint32_t lut[1024];
  static const uint32_t sizes[] = {256, 512, 1024};
  for (uint32_t k = 0; k < 250; k++) {
    uint32_t type = r.below(3);
    uint32_t em = r.below(3);
    uint32_t quality = r.below(3);
    uint32_t lut_size = sizes[r.below(3)];
    double values[6];
    if (type == 0) {
      values[0] = r.range(-20.0, 60.0);
      values[1] = r.range(-20.0, 60.0);
      values[2] = r.range(-20.0, 60.0);
      values[3] = r.range(-20.0, 60.0);
      values[4] = 0.0; values[5] = 0.0;
    }
    else if (type == 1) {
      double cx = r.range(0.0, 40.0);
      double cy = r.range(0.0, 40.0);
      double cr = r.range(1.0, 40.0);
      double a = r.range(0.0, 6.28);
      double d = r.range(0.0, 1.0) * cr;
      if (r.below(4) == 0) d = cr * r.range(0.95, 1.05);
      values[0] = cx; values[1] = cy;
      values[2] = cx + d * 0.7; values[3] = cy - d * 0.7 * a / 6.28;
      values[4] = cr; values[5] = r.below(3) == 0 ? r.range(0.0, cr * 0.5) : 0.0;
    }
    else {
      values[0] = r.range(-10.0, 50.0);
      values[1] = r.range(-10.0, 50.0);
      values[2] = r.range(-7.0, 7.0);
      values[3] = r.below(2) ? 1.0 : r.range(0.25, 3.0);
      values[4] = 0.0; values[5] = 0.0;
    }
    BLMatrix2D m;
    if (r.below(3) == 0) m.reset(); else gen_matrix(r, m);

    Pipeline::FetchData::Gradient f;
    memset(&f, 0, sizeof(f));

    put_s("fg");
    put_u(type); put_u(em); put_u(quality); put_u(lut_size);
    for (uint32_t i = 0; i < 6; i++) put_d(values[i]);
    put_matrix(m);

    g_calls.clear();
    g_log = true;
    Pipeline::Signature sig = Pipeline::FetchUtils::init_gradient(f, BLGradientType(type), BLExtendMode(em), BLGradientQuality(quality), values, lut, lut_size, m);
    g_log = false;

    put_s("=");
    put_x32(sig.value);
    if (!sig.has_pending_flag()) {
      if (type == 0) {
        const auto& l = f.linear;
        put_x64(l.pt[0].u64); put_x64(l.pt[1].u64); put_x64(l.dy.u64); put_x64(l.dt.u64);
        put_u(l.maxi); put_u(l.rori);
      }
      else if (type == 1) {
        const auto& g = f.radial;
        put_d(g.tx); put_d(g.ty); put_d(g.yx); put_d(g.yy);
        put_d(g.amul4); put_d(g.inv2a); put_d(g.sq_fr); put_d(g.sq_inv2a);
        put_d(g.b0); put_d(g.dd0); put_d(g.by); put_d(g.ddy);
        put_f(g.f32_ddd); put_f(g.f32_bd);
        put_u(g.maxi); put_u(g.rori);
      }
      else {
        const auto& c = f.conic;
        put_d(c.tx); put_d(c.ty); put_d(c.yx); put_d(c.yy);
        for (uint32_t i = 0; i < 4; i++) put_f(c.q_coeff[i]);
        for (uint32_t i = 0; i < 3; i++) put_f(c.n_div_1_2_4[i]);
        put_f(c.offset); put_f(c.xx);
        put_u(c.maxi); put_u(c.rori);
      }
    }
    put_libm();
    end_line();
  }
}

// Proofs of upstream bugs (`gradient_dump proof`, not part of the data).
static void dump_proof() {
  // 1. bl_gradient_assign_stops() (and create) drop the last stop of an
  //    unsorted (non-conforming) stop array: copy_unsafe_stops() iterates
  //    `i < n - 1`.
  {
    BLGradientStop stops[3] = {
      BLGradientStop(1.0, BLRgba32(0xFFFF0000u)),
      BLGradientStop(0.0, BLRgba32(0xFF00FF00u)),
      BLGradientStop(0.5, BLRgba32(0xFF0000FFu))
    };
    BLGradient g;
    g.assign_stops(stops, 3);
    printf("unsorted assign_stops(3 stops): size=%zu (sorted input keeps all 3)\n", g.size());
    for (size_t i = 0; i < g.size(); i++)
      printf("  stop %zu: offset=%g rgba=%016llX\n", i, g.stop_at(i).offset, (unsigned long long)g.stop_at(i).rgba.value);
  }

  // 2. bl_gradient_remove_stops_by_index() of a shared gradient copies the
  //    remaining stops to a new impl but never sets its size (it stays 0).
  {
    BLGradient g;
    g.add_stop(0.0, BLRgba32(0xFFFF0000u));
    g.add_stop(0.5, BLRgba32(0xFF00FF00u));
    g.add_stop(1.0, BLRgba32(0xFF0000FFu));
    BLGradient copy(g);
    BLResult r = g.remove_stop(1);
    printf("remove_stop(1) of a shared 3-stop gradient: result=%u size=%zu (copy keeps %zu)\n", r, g.size(), copy.size());
  }

  // 3. bl_gradient_reserve(n) of a shared gradient allocates `n` stops even
  //    when `n < size()` and copies all `size()` stops into it (heap
  //    overflow, aborts the x86_64 build).
  {
    BLGradient g;
    for (uint32_t i = 0; i < 9; i++)
      g.add_stop(double(i) / 8.0, BLRgba32(0xFF000000u + i));
    BLGradient copy(g);
    printf("reserve(4) of a shared 9-stop gradient (capacity before %zu)\n", g.capacity());
    fflush(stdout);
    g.reserve(4);
    printf("  -> size=%zu capacity=%zu\n", g.size(), g.capacity());
  }
}

int main(int argc, char** argv) {
  if (argc > 1 && strcmp(argv[1], "proof") == 0) {
    dump_proof();
    return 0;
  }

  // Initialize libm pointers before logging.
  (void)sin(0.0); (void)cos(0.0); (void)atan2(0.0, 1.0); (void)__sincos_stret(0.0);
  g_calls.clear();

  printf("=== sizes %zu %zu\n", sizeof(BLGradientPrivateImpl), sizeof(BLGradientStop));
  dump_lut();
  dump_info();
  dump_gapi();
  dump_papi();
  dump_fetchp();
  dump_fetchg();
  return 0;
}
