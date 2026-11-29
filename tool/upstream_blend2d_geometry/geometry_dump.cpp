// Records what upstream Blend2D's geometry code returns (matrix operations,
// Bezier helpers of blend2d/geometry/bezier_p.h, BLPath operations and the
// stroker) for many random and edge-case inputs. The output is the test data
// of test/blend2d/blend2d_geometry_*_test.dart (written by
// tool/gen_blend2d_geometry_data.dart, see tool/upstream_blend2d_geometry/
// build.sh).
//
//   geometry_dump <matrix|bezier|path|stroke|misc> [--full]
//
// Format: one case per line, doubles as 16 hex digits (IEEE bits), ints in
// decimal. Every line ends with the libm calls the case made, recorded by
// interposing sin/cos/tan/acos/atan2/pow/cbrt/__sincos_stret (`| s <x> <r>
// c <x> <r> ...`), so the Dart tests can replay upstream's libm and compare
// bit-exactly on hosts whose libm rounds differently.
//
// Must be built with -ffp-contract=off (blend2d too): Blend2D's `madd()` is a
// plain multiply-add, but clang contracts `a * b + c` into FMA on arm64 by
// default, which is not what the scalar code says.

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/matrix_p.h>
#include <blend2d/core/path_p.h>
#include <blend2d/core/pathstroke_p.h>
#include <blend2d/geometry/bezier_p.h>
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

struct LibmCall {
  char fn;
  double a, b, r;
};

static std::vector<LibmCall> g_calls;
static bool g_log = false;
static bool g_log_all = false; // Log everything in the current case.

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

// Output
// ======

static std::string g_line;
static bool g_full = false;

static void put_raw(const char* s) { g_line += s; }

static void put_s(const char* s) {
  if (!g_line.empty()) g_line += ' ';
  g_line += s;
}

static void put_i(long long v) {
  char buf[32];
  snprintf(buf, sizeof(buf), "%lld", v);
  put_s(buf);
}

static void put_u(size_t v) {
  if (v == SIZE_MAX) {
    put_s("M");
    return;
  }
  char buf[32];
  snprintf(buf, sizeof(buf), "%zu", v);
  put_s(buf);
}

static uint64_t bits(double v) {
  uint64_t u;
  memcpy(&u, &v, 8);
  return u;
}

static void put_d(double v) {
  char buf[32];
  snprintf(buf, sizeof(buf), "%016llx", (unsigned long long)bits(v));
  put_s(buf);
}

static void put_p(const BLPoint& p) {
  put_d(p.x);
  put_d(p.y);
}

static void put_m(const BLMatrix2D& m) {
  for (int i = 0; i < 6; i++) put_d(m.m[i]);
}

static void put_box(const BLBox& b) {
  put_d(b.x0);
  put_d(b.y0);
  put_d(b.x1);
  put_d(b.y1);
}

static void begin_case() {
  g_line.clear();
  g_calls.clear();
}

static void log_on() { g_log = true; }
static void log_off() { g_log = g_log_all; }

static void end_case() {
  g_log = false;
  bool keep_logging = g_log_all;
  put_s("|");
  for (const LibmCall& c : g_calls) {
    char fn[2] = {c.fn, 0};
    put_s(fn);
    put_d(c.a);
    if (c.fn == 'A' || c.fn == 'p') put_d(c.b);
    put_d(c.r);
  }
  puts(g_line.c_str());
  g_line.clear();
  g_calls.clear();
  (void)keep_logging;
}

// NaN canonical, word-wise FNV-1a over size, commands and vertex bits.
static uint64_t hash_path_data(const uint8_t* cmd, const BLPoint* vtx, size_t n) {
  uint64_t h = 0xcbf29ce484222325ull;
  auto mix = [&](uint64_t v) { h = (h ^ v) * 0x100000001b3ull; };
  mix(n);
  for (size_t i = 0; i < n; i++) mix(cmd[i]);
  for (size_t i = 0; i < n; i++) {
    double xy[2] = {vtx[i].x, vtx[i].y};
    for (double v : xy) mix(isnan(v) ? 0x7ff8000000000000ull : bits(v));
  }
  return h;
}

static void put_hash(uint64_t h) {
  char buf[32];
  snprintf(buf, sizeof(buf), "%016llx", (unsigned long long)h);
  put_s(buf);
}

static void put_path_raw(const uint8_t* cmd, const BLPoint* vtx, size_t n) {
  put_u(n);
  std::string s;
  char b[4];
  for (size_t i = 0; i < n; i++) {
    snprintf(b, sizeof(b), "%02x", cmd[i]);
    s += b;
  }
  put_s(n ? s.c_str() : "-");
  for (size_t i = 0; i < n; i++) put_p(vtx[i]);
}

static void put_path_raw(const BLPath& p) {
  put_path_raw(p.command_data(), p.vertex_data(), p.size());
}

// "<size> <hash>" or, with --full, "<size> <hash> F <raw...>".
static void put_path_result(const BLPath& p, bool full) {
  put_u(p.size());
  put_hash(hash_path_data(p.command_data(), p.vertex_data(), p.size()));
  if (full || g_full) {
    put_s("F");
    put_path_raw(p);
  }
}

// Random
// ======

static uint64_t g_seed = 0x9E3779B97F4A7C15ull;

static uint64_t rnd() {
  g_seed ^= g_seed << 13;
  g_seed ^= g_seed >> 7;
  g_seed ^= g_seed << 17;
  return g_seed;
}

static double uni01() { return double(rnd() >> 11) * (1.0 / 9007199254740992.0); }
static double uni(double a, double b) { return a + (b - a) * uni01(); }
static uint32_t rint_(uint32_t n) { return uint32_t(rnd() % n); }

static double g_prev = 1.0;

static double coord() {
  double v;
  uint32_t k = rint_(100);
  if (k < 60) v = uni(-100.0, 100.0);
  else if (k < 72) v = double(int(rint_(21)) - 10);
  else if (k < 76) v = (k & 1) ? 0.0 : -0.0;
  else if (k < 82) v = uni(-1e7, 1e7);
  else if (k < 88) v = uni(-1e-5, 1e-5);
  else v = g_prev;
  g_prev = v;
  return v;
}

static BLPoint point() {
  double x = coord();
  double y = coord();
  return BLPoint(x, y);
}

static double tval() {
  switch (rint_(10)) {
    case 0: return 0.0;
    case 1: return 1.0;
    case 2: return 0.5;
    case 3: return 0.25;
    case 4: return uni(-0.5, 1.5);
    case 5: return 1e-12;
    default: return uni01();
  }
}

static void quad_curve(BLPoint q[3], uint32_t i) {
  switch (i % 10) {
    case 0: q[0] = point(); q[1] = q[0]; q[2] = point(); break;                     // p0 == p1
    case 1: q[0] = point(); q[1] = point(); q[2] = q[1]; break;                     // p1 == p2
    case 2: q[0] = point(); q[1] = q[0]; q[2] = q[0]; break;                        // all equal
    case 3: {                                                                      // collinear
      q[0] = point(); q[2] = point(); double t = uni(-1.0, 2.0);
      q[1] = Math::lerp(q[0], q[2], t);
      break;
    }
    case 4:                                                                        // integers
      for (int k = 0; k < 3; k++) q[k] = BLPoint(double(int(rint_(41)) - 20), double(int(rint_(41)) - 20));
      break;
    default:
      for (int k = 0; k < 3; k++) q[k] = BLPoint(uni(-100, 100), uni(-100, 100));
      if (i % 10 == 9) q[1] = point();
      break;
  }
}

static void cubic_curve(BLPoint c[4], uint32_t i) {
  switch (i % 12) {
    case 0: c[0] = point(); c[1] = c[0]; c[2] = point(); c[3] = point(); break;
    case 1: c[0] = point(); c[1] = point(); c[2] = c[1]; c[3] = point(); break;
    case 2: c[0] = point(); c[1] = point(); c[2] = point(); c[3] = c[2]; break;
    case 3: c[0] = point(); c[1] = c[0]; c[2] = c[0]; c[3] = c[0]; break;
    case 4: {                                                                      // collinear
      c[0] = point(); c[3] = point();
      c[1] = Math::lerp(c[0], c[3], uni(-1.0, 2.0));
      c[2] = Math::lerp(c[0], c[3], uni(-1.0, 2.0));
      break;
    }
    case 5: {                                                                      // loop / cusp-like
      double a = uni(1, 50), b = uni(1, 50);
      BLPoint o = BLPoint(uni(-50, 50), uni(-50, 50));
      c[0] = o; c[1] = o + BLPoint(a, b); c[2] = o + BLPoint(0, b); c[3] = o + BLPoint(a, 0);
      break;
    }
    case 6:
      for (int k = 0; k < 4; k++) c[k] = BLPoint(double(int(rint_(41)) - 20), double(int(rint_(41)) - 20));
      break;
    case 7: c[0] = point(); c[1] = point(); c[2] = point(); c[3] = c[0]; break;      // closed
    case 8: {                                                                      // symmetric cusp
      double s = uni(1, 20);
      c[0] = BLPoint(0, 0); c[1] = BLPoint(s, s); c[2] = BLPoint(0, s); c[3] = BLPoint(s, 0);
      break;
    }
    default:
      for (int k = 0; k < 4; k++) c[k] = BLPoint(uni(-100, 100), uni(-100, 100));
      if (i % 12 == 11) c[2] = point();
      break;
  }
}

// Matrix
// ======

static BLMatrix2D rand_matrix(uint32_t i) {
  switch (i % 9) {
    case 0: return BLMatrix2D::make_identity();
    case 1: return BLMatrix2D::make_translation(coord(), coord());
    case 2: return BLMatrix2D::make_scaling(coord(), coord());
    case 3: return BLMatrix2D(0.0, coord(), coord(), 0.0, coord(), coord());
    case 4: {
      BLMatrix2D m(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);
      int k = int(rint_(6));
      double specials[] = {0.0, -0.0, INFINITY, -INFINITY, NAN, 1e308, 1.0};
      m.m[k] = specials[rint_(7)];
      return m;
    }
    case 5: {
      BLMatrix2D m;
      for (int k = 0; k < 6; k++) m.m[k] = double(int(rint_(7)) - 3);
      return m;
    }
    default: {
      BLMatrix2D m;
      for (int k = 0; k < 6; k++) m.m[k] = uni(-10, 10);
      return m;
    }
  }
}

static void dump_matrix() {
  // Types.
  for (uint32_t i = 0; i < 200; i++) {
    BLMatrix2D m = rand_matrix(i);
    begin_case();
    put_s("T");
    put_m(m);
    put_i(m.type());
    end_case();
  }

  // Invert.
  for (uint32_t i = 0; i < 150; i++) {
    BLMatrix2D m = rand_matrix(i);
    BLMatrix2D d = m;
    begin_case();
    put_s("I");
    put_m(m);
    BLResult r = BLMatrix2D::invert(d, m);
    put_i(r);
    put_m(d);
    end_case();
  }

  // Apply op.
  for (uint32_t i = 0; i < 700; i++) {
    BLMatrix2D m = rand_matrix(i);
    uint32_t op = i % 14;
    double args[3] = {uni(-4, 4), uni(-4, 4), uni(-50, 50)};
    if (i % 28 >= 14) {
      args[0] = coord();
      args[1] = coord();
      args[2] = coord();
    }
    BLMatrix2D b = rand_matrix(i / 14);
    begin_case();
    put_s("O");
    put_i(op);
    put_m(m);
    const void* data = args;
    int nargs = 2;
    if (op == BL_TRANSFORM_OP_RESET) { nargs = 0; data = nullptr; }
    if (op == BL_TRANSFORM_OP_ROTATE || op == BL_TRANSFORM_OP_POST_ROTATE) nargs = 1;
    if (op == BL_TRANSFORM_OP_ROTATE_PT || op == BL_TRANSFORM_OP_POST_ROTATE_PT) nargs = 3;
    if (op == BL_TRANSFORM_OP_ASSIGN || op == BL_TRANSFORM_OP_TRANSFORM || op == BL_TRANSFORM_OP_POST_TRANSFORM) {
      nargs = 6;
      data = &b;
      put_i(6);
      put_m(b);
    }
    else {
      put_i(nargs);
      for (int k = 0; k < nargs; k++) put_d(args[k]);
    }
    log_on();
    BLResult r = bl_matrix2d_apply_op(&m, BLTransformOp(op), data);
    log_off();
    put_i(r);
    put_m(m);
    end_case();
  }

  // Constructors with trigonometry.
  for (uint32_t i = 0; i < 100; i++) {
    double a = (i & 1) ? uni(-10, 10) : coord();
    double x = coord(), y = coord();
    begin_case();
    put_s("R");
    put_d(a);
    put_d(x);
    put_d(y);
    log_on();
    BLMatrix2D m = BLMatrix2D::make_rotation(a, x, y);
    BLMatrix2D k = BLMatrix2D::make_skewing(x * 0.01, a);
    log_off();
    put_m(m);
    put_m(k);
    end_case();
  }

  // Map points.
  for (uint32_t i = 0; i < 150; i++) {
    BLMatrix2D m = rand_matrix(i);
    size_t counts[] = {1, 3, 15, 16, 21};
    size_t n = counts[i % 5];
    std::vector<BLPoint> src(n), dst(n);
    for (size_t k = 0; k < n; k++) src[k] = point();
    begin_case();
    put_s("M");
    put_m(m);
    put_u(n);
    for (size_t k = 0; k < n; k++) put_p(src[k]);
    BLResult r = bl_matrix2d_map_pointd_array(&m, dst.data(), src.data(), n);
    put_i(r);
    for (size_t k = 0; k < n; k++) put_p(dst[k]);
    end_case();
  }

  // Map point / vector / box / multiply.
  for (uint32_t i = 0; i < 150; i++) {
    BLMatrix2D m = rand_matrix(i);
    BLMatrix2D b = rand_matrix(i * 7 + 3);
    BLPoint p = point();
    BLBox box(coord(), coord(), coord(), coord());
    BLMatrix2D x;
    TransformInternal::multiply(x, m, b);
    begin_case();
    put_s("P");
    put_m(m);
    put_m(b);
    put_p(p);
    put_box(box);
    put_p(m.map_point(p));
    put_p(m.map_vector(p));
    put_box(TransformInternal::map_box(m, box));
    put_box(TransformInternal::map_box_scaled_swapped(m, box));
    put_m(x);
    put_d(m.determinant());
    end_case();
  }
}

// Bezier
// ======

static void put_q(const BLPoint* q) { for (int k = 0; k < 3; k++) put_p(q[k]); }
static void put_c(const BLPoint* c) { for (int k = 0; k < 4; k++) put_p(c[k]); }

static void dump_quad_funcs(const BLPoint q[3]) {
  using namespace Geometry;
  QuadRef qr(q);

  begin_case(); put_s("qcoef"); put_q(q);
  { QuadCoefficients c = coefficients_of(qr); put_s("="); put_p(c.a); put_p(c.b); put_p(c.c); }
  end_case();

  begin_case(); put_s("qdcoef"); put_q(q);
  { QuadDerivativeCoefficients c = derivative_coefficients_of(qr); put_s("="); put_p(c.a); put_p(c.b); }
  end_case();

  for (int k = 0; k < 3; k++) {
    double t = tval();
    BLPoint tp(tval(), tval());
    begin_case(); put_s("qeval"); put_q(q); put_d(t); put_p(tp); put_s("=");
    put_p(evaluate(qr, t)); put_p(evaluate(qr, tp)); put_p(evaluate_precise(qr, t)); put_p(evaluate_precise(qr, tp));
    end_case();
  }

  begin_case(); put_s("qext"); put_q(q); put_s("="); put_p(quad_extrema_point(qr)); end_case();

  {
    double m = (rnd() & 1) ? 0.414213562 : uni(0.01, 2);
    begin_case(); put_s("qangle"); put_q(q); put_d(m); put_s("="); put_d(quad_parameter_at_angle(qr, m)); put_d(quad_curvature_metric(qr)); end_case();
  }

  {
    double d = (rnd() & 1) ? uni(0.1, 20) : -uni(0.1, 20);
    double ts[2] = {-7.0, -7.0};
    begin_case(); put_s("qcusp"); put_q(q); put_d(d); log_on();
    size_t n = quad_offset_cusp_ts(qr, d, ts);
    log_off(); put_s("="); put_u(n); for (size_t k = 0; k < n; k++) put_d(ts[k]);
    end_case();
  }

  {
    double t = tval(), t1 = tval();
    BLPoint a[3], b[3], c[3], d[3], e[3], f[3], g[3];
    split(qr, quad_out(a), quad_out(b));
    split(qr, quad_out(c), quad_out(d), t);
    split_before(qr, quad_out(e), t);
    split_after(qr, quad_out(f), t);
    split_between(qr, quad_out(g), t, t1);
    begin_case(); put_s("qsplit"); put_q(q); put_d(t); put_d(t1); put_s("=");
    put_q(a); put_q(b); put_q(c); put_q(d); put_q(e); put_q(f); put_q(g);
    end_case();
  }

  {
    double ts[3];
    size_t n = 1 + rint_(3);
    for (size_t k = 0; k < n; k++) ts[k] = uni(0.001, 1.0);
    insertion_sort(ts, n);
    ts[n - 1] = 1.0;
    BLPoint out[8];
    BLPoint* end = split_with_ts(qr, out, Span<const double>(ts, n));
    begin_case(); put_s("qsplitts"); put_q(q); put_u(n); for (size_t k = 0; k < n; k++) put_d(ts[k]);
    put_s("="); size_t np = size_t(end - out) + 1; put_u(np); for (size_t k = 0; k < np; k++) put_p(out[k]);
    end_case();

    QuadCurveTsIter it(qr, Span<const double>(ts, n));
    begin_case(); put_s("qiter"); put_q(q); put_u(n); for (size_t k = 0; k < n; k++) put_d(ts[k]); put_s("=");
    size_t cnt = 0;
    do { put_q(it.part.vtx); cnt++; } while (it.next());
    put_u(cnt);
    end_case();
  }

  for (uint32_t opt = 1; opt <= 3; opt++) {
    BLPoint out[8];
    BLPoint* end = nullptr;
    if (opt == 1) end = split_with_options<QuadSplitOptions::kExtremaX>(qr, out);
    if (opt == 2) end = split_with_options<QuadSplitOptions::kExtremaY>(qr, out);
    if (opt == 3) end = split_with_options<QuadSplitOptions::kExtremaXY>(qr, out);
    begin_case(); put_s("qsplitopt"); put_q(q); put_u(opt); put_s("=");
    size_t np = end == out ? 0 : size_t(end - out) + 1; put_u(np); for (size_t k = 0; k < np; k++) put_p(out[k]);
    end_case();

    BLPoint out2[8];
    BLPoint* end2 = nullptr;
    if (opt == 1) end2 = split_conic_to_spline<QuadSplitOptions::kExtremaX>(q, out2);
    if (opt == 2) end2 = split_conic_to_spline<QuadSplitOptions::kExtremaY>(q, out2);
    if (opt == 3) end2 = split_conic_to_spline<QuadSplitOptions::kExtremaXY>(q, out2);
    begin_case(); put_s("kspline"); put_q(q); put_u(opt); put_s("=");
    np = end2 == out2 ? 0 : size_t(end2 - out2) + 1; put_u(np); for (size_t k = 0; k < np; k++) put_p(out2[k]);
    end_case();
  }

  {
    double w = (rnd() & 1) ? uni(0.05, 3.0) : 1.0;
    BLPoint k4[4] = {q[0], q[1], BLPoint(w, NAN), q[2]};
    BLPoint a, b, c, ext[2], pp[6];
    get_conic_derivative_coefficients(k4, a, b, c);
    get_conic_extrema_points(k4, ext);
    get_projective_points(k4, pp);
    BLPoint t(tval(), tval());
    begin_case(); put_s("conic"); put_q(q); put_d(w); put_p(t); put_s("=");
    put_p(a); put_p(b); put_p(c); put_p(ext[0]); put_p(ext[1]);
    for (int k = 0; k < 6; k++) put_p(pp[k]);
    put_p(eval_conic_precise(k4, t));
    end_case();
  }
}

static void dump_cubic_funcs(const BLPoint cv[4]) {
  using namespace Geometry;
  CubicRef cr(cv);

  begin_case(); put_s("ccoef"); put_c(cv);
  { CubicCoefficients c = coefficients_of(cr); put_s("="); put_p(c.a); put_p(c.b); put_p(c.c); put_p(c.d); }
  { CubicDerivativeCoefficients c = derivative_coefficients_of(cr); put_p(c.a); put_p(c.b); put_p(c.c); }
  put_p(cubic_mid_point(cr)); put_p(cubic_identity(cr)); put_p(cubic_start_tangent(cr)); put_p(cubic_end_tangent(cr));
  end_case();

  for (int k = 0; k < 3; k++) {
    double t = tval();
    BLPoint tp(tval(), tval());
    begin_case(); put_s("ceval"); put_c(cv); put_d(t); put_p(tp); put_s("=");
    put_p(evaluate(cr, t)); put_p(evaluate(cr, tp)); put_p(evaluate_precise(cr, t)); put_p(evaluate_precise(cr, tp)); put_p(derivative_at(cr, t));
    end_case();
  }

  {
    BLPoint ext[2];
    cubic_extrema_points(cr, ext);
    double tc = -7.0, tl = -7.0;
    get_cubic_inflection_parameter(cr, tc, tl);
    double f = (rnd() & 1) ? 1e-6 : uni(0.001, 10);
    begin_case(); put_s("cext"); put_c(cv); put_d(f); put_s("=");
    put_p(ext[0]); put_p(ext[1]); put_d(tc); put_d(tl); put_i(is_cubic_flat(cr, f));
    end_case();
  }

  {
    double t = tval();
    BLPoint a[4], b[4], c[4], d[4], e[4], f[4];
    split(cr, cubic_out(a), cubic_out(b));
    split(cr, cubic_out(c), cubic_out(d), t);
    split_before(cr, cubic_out(e), t);
    split_after(cr, cubic_out(f), t);
    begin_case(); put_s("csplit"); put_c(cv); put_d(t); put_s("=");
    put_c(a); put_c(b); put_c(c); put_c(d); put_c(e); put_c(f);
    end_case();
  }

  for (uint32_t opt : {1u, 2u, 3u, 4u, 8u, 12u, 15u}) {
    BLPoint out[32];
    BLPoint* end = nullptr;
    switch (opt) {
      case 1: end = split_cubic_to_spline<CubicSplitOptions::kExtremaX>(cr, out); break;
      case 2: end = split_cubic_to_spline<CubicSplitOptions::kExtremaY>(cr, out); break;
      case 3: end = split_cubic_to_spline<CubicSplitOptions::kExtremaXY>(cr, out); break;
      case 4: end = split_cubic_to_spline<CubicSplitOptions::kInflections>(cr, out); break;
      case 8: end = split_cubic_to_spline<CubicSplitOptions::kCusp>(cr, out); break;
      case 12: end = split_cubic_to_spline<CubicSplitOptions::kInflections | CubicSplitOptions::kCusp>(cr, out); break;
      case 15: end = split_cubic_to_spline<CubicSplitOptions::kExtremaXYInflectionsCusp>(cr, out); break;
    }
    begin_case(); put_s("cspline"); put_c(cv); put_u(opt); put_s("=");
    size_t np = end == out ? 0 : size_t(end - out) + 1; put_u(np); for (size_t k = 0; k < np; k++) put_p(out[k]);
    end_case();
  }

  {
    BLPoint quads[7];
    approximate_cubic_with_two_quads(cr, quads);
    begin_case(); put_s("c2quads"); put_c(cv); put_s("="); for (int k = 0; k < 5; k++) put_p(quads[k]); end_case();
  }

  {
    double tol = 0.05;
    switch (rint_(4)) {
      case 1: tol = 0.5; break;
      case 2: tol = 0.005; break;
      case 3: tol = uni(0.01, 1); break;
    }
    std::vector<BLPoint> qs;
    size_t calls = 0;
    begin_case(); put_s("cquads"); put_c(cv); put_d(tol); log_on();
    BLResult r = approximate_cubic_with_quads(cr, tol, [&](BLPoint* q) -> BLResult {
      if (++calls > 4000) return BL_ERROR_INVALID_STATE;
      qs.push_back(q[0]); qs.push_back(q[1]); qs.push_back(q[2]);
      return BL_SUCCESS;
    });
    log_off();
    put_s("="); put_i(r); put_u(qs.size() / 3);
    for (const BLPoint& p : qs) put_p(p);
    end_case();
  }
}

static double root_coef() {
  switch (rint_(8)) {
    case 0: return 0.0;
    case 1: return double(int(rint_(11)) - 5);
    case 2: return uni(-1e-9, 1e-9);
    default: return uni(-10, 10);
  }
}

static void dump_bezier() {
  for (uint32_t i = 0; i < 110; i++) {
    BLPoint q[3];
    quad_curve(q, i);
    dump_quad_funcs(q);
  }

  for (uint32_t i = 0; i < 110; i++) {
    BLPoint c[4];
    cubic_curve(c, i);
    dump_cubic_funcs(c);
  }

  for (uint32_t i = 0; i < 300; i++) {
    double a = root_coef(), b = root_coef(), c = root_coef(), d = root_coef();
    if (i % 7 == 0) {
      // (x - r)^2 (x - s) and friends: multiple roots.
      double r = double(int(rint_(5)) - 2) * 0.25, s = double(int(rint_(5))) * 0.25;
      a = 1.0; b = -(2 * r + s); c = r * r + 2 * r * s; d = -r * r * s;
    }
    double tmin = (i & 1) ? Math::kAfter0 : -10.0;
    double tmax = (i & 1) ? Math::kBefore1 : 10.0;
    double dst[4] = {-7, -7, -7, -7};
    begin_case(); put_s("roots"); put_d(a); put_d(b); put_d(c); put_d(d); put_d(tmin); put_d(tmax); log_on();
    size_t n3 = Math::cubic_roots(dst, a, b, c, d, tmin, tmax);
    log_off();
    put_s("="); put_u(n3); for (size_t k = 0; k < n3; k++) put_d(dst[k]);
    double qd[2] = {-7, -7};
    size_t n2 = Math::quad_roots(qd, b, c, d, tmin, tmax);
    put_u(n2); for (size_t k = 0; k < n2; k++) put_d(qd[k]);
    Math::simplified_quad_roots(qd, b, c, d);
    put_d(qd[0]); put_d(qd[1]);
    end_case();
  }
}

// Path scripts
// ============

struct Script {
  BLPath p[2];
  int cur = 0;
};

static void put_range(const BLRange* r) {
  if (!r) { put_s("N"); return; }
  put_u(r->start);
  put_u(r->end);
}

static BLRange rand_range_storage;
static const BLRange* rand_range(size_t size) {
  switch (rint_(5)) {
    case 0: return nullptr;
    case 1: rand_range_storage = BLRange{0, SIZE_MAX}; return &rand_range_storage;
    default: {
      size_t s = size ? rint_(uint32_t(size + 1)) : 0;
      size_t e = s + rint_(uint32_t(size + 2));
      if (rint_(6) == 0) e = s ? s - 1 : 0;
      rand_range_storage = BLRange{s, e};
      return &rand_range_storage;
    }
  }
}

static BLMatrix2D rand_xform() {
  switch (rint_(6)) {
    case 0: return BLMatrix2D::make_identity();
    case 1: return BLMatrix2D::make_translation(uni(-50, 50), uni(-50, 50));
    case 2: return BLMatrix2D::make_scaling(uni(-3, 3), uni(-3, 3));
    case 3: return BLMatrix2D(0.0, uni(-3, 3), uni(-3, 3), 0.0, uni(-50, 50), uni(-50, 50));
    default: {
      BLMatrix2D m;
      for (int k = 0; k < 6; k++) m.m[k] = uni(-3, 3);
      return m;
    }
  }
}

static double rcoord() { return (rint_(8) == 0) ? coord() : uni(-100, 100); }

static double angle() {
  switch (rint_(8)) {
    case 0: return 0.0;
    case 1: return Math::kPI_DIV_2;
    case 2: return Math::kPI;
    case 3: return Math::kPI_MUL_2;
    case 4: return -Math::kPI_MUL_2 * uni(0, 2);
    default: return uni(-7, 7);
  }
}

static void op_add_geometry(Script& s, uint32_t type) {
  BLPath& p = s.p[s.cur];
  uint32_t dir = rint_(3);
  // Upstream bug: CCW polygons and array views read past the end of the
  // input array (see dump_misc() "bug" lines), so they're only added CW here.
  if (type == BL_GEOMETRY_TYPE_POLYGONI || type == BL_GEOMETRY_TYPE_POLYGOND ||
      (type >= BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXI && type <= BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTD))
    dir = BL_GEOMETRY_DIRECTION_CW;
  bool has_m = rint_(3) == 0;
  BLMatrix2D m = rand_xform();
  put_s("g");
  put_i(type);
  put_i(dir);
  if (has_m) { put_s("X"); put_m(m); } else put_s("N");

  BLResult r = BL_SUCCESS;
  auto ri = [] { return int(rint_(201)) - 100; };
  switch (type) {
    case BL_GEOMETRY_TYPE_NONE:
      log_on(); r = p.add_geometry(BLGeometryType(type), nullptr, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    case BL_GEOMETRY_TYPE_BOXI: {
      BLBoxI b(ri(), ri(), ri(), ri());
      put_i(b.x0); put_i(b.y0); put_i(b.x1); put_i(b.y1);
      log_on(); r = p.add_geometry(BL_GEOMETRY_TYPE_BOXI, &b, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_RECTI: {
      BLRectI b(ri(), ri(), ri(), ri());
      put_i(b.x); put_i(b.y); put_i(b.w); put_i(b.h);
      log_on(); r = p.add_geometry(BL_GEOMETRY_TYPE_RECTI, &b, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_BOXD:
    case BL_GEOMETRY_TYPE_RECTD:
    case BL_GEOMETRY_TYPE_ELLIPSE:
    case BL_GEOMETRY_TYPE_LINE: {
      double v[4] = {rcoord(), rcoord(), rcoord(), rcoord()};
      if (type == BL_GEOMETRY_TYPE_ELLIPSE && rint_(3) == 0) v[2] = -v[2];
      for (double x : v) put_d(x);
      log_on(); r = p.add_geometry(BLGeometryType(type), v, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_CIRCLE: {
      double v[3] = {rcoord(), rcoord(), (rint_(4) == 0) ? -uni(0, 50) : uni(0, 50)};
      for (double x : v) put_d(x);
      log_on(); r = p.add_geometry(BLGeometryType(type), v, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_ROUND_RECT: {
      double v[6] = {rcoord(), rcoord(), uni(-20, 100), uni(-20, 100), uni(-30, 60), uni(-30, 60)};
      if (rint_(5) == 0) v[4] = 0.0;
      for (double x : v) put_d(x);
      log_on(); r = p.add_geometry(BLGeometryType(type), v, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_ARC:
    case BL_GEOMETRY_TYPE_CHORD:
    case BL_GEOMETRY_TYPE_PIE: {
      double v[6] = {rcoord(), rcoord(), uni(-50, 50), uni(-50, 50), angle(), angle()};
      if (rint_(10) == 0) v[5] = NAN;
      for (double x : v) put_d(x);
      log_on(); r = p.add_geometry(BLGeometryType(type), v, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_TRIANGLE: {
      double v[6];
      for (double& x : v) { x = rcoord(); put_d(x); }
      log_on(); r = p.add_geometry(BLGeometryType(type), v, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_POLYLINEI:
    case BL_GEOMETRY_TYPE_POLYGONI: {
      // NOTE: CCW polygons read `data[n]` upstream (see the Dart port), so a
      // sentinel follows the array. The sentinel is not part of the input.
      uint32_t n = rint_(6);
      std::vector<BLPointI> v(n + 1);
      put_u(n);
      for (uint32_t k = 0; k < n; k++) { v[k] = BLPointI(ri(), ri()); put_i(v[k].x); put_i(v[k].y); }
      v[n] = BLPointI(7777, 7777);
      BLArrayView<BLPointI> view{v.data(), n};
      log_on(); r = p.add_geometry(BLGeometryType(type), &view, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_POLYLINED:
    case BL_GEOMETRY_TYPE_POLYGOND: {
      uint32_t n = rint_(6);
      std::vector<BLPoint> v(n + 1);
      put_u(n);
      for (uint32_t k = 0; k < n; k++) { v[k] = BLPoint(rcoord(), rcoord()); put_p(v[k]); }
      v[n] = BLPoint(7777.0, 7777.0);
      BLArrayView<BLPoint> view{v.data(), n};
      log_on(); r = p.add_geometry(BLGeometryType(type), &view, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXI:
    case BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTI: {
      // NOTE: CCW arrays read past the end upstream (see the Dart port), so
      // the array is followed by sentinel items.
      uint32_t n = rint_(4);
      std::vector<BLBoxI> v(n * 6 + 1, BLBoxI(9000, 9000, 9001, 9001));
      put_u(n);
      for (uint32_t k = 0; k < n; k++) {
        v[k] = BLBoxI(ri(), ri(), ri(), ri());
        put_i(v[k].x0); put_i(v[k].y0); put_i(v[k].x1); put_i(v[k].y1);
      }
      BLArrayView<BLBoxI> view{v.data(), n};
      log_on(); r = p.add_geometry(BLGeometryType(type), &view, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXD:
    case BL_GEOMETRY_TYPE_ARRAY_VIEW_RECTD: {
      uint32_t n = rint_(4);
      std::vector<BLBox> v(n * 6 + 1, BLBox(9000, 9000, 9001, 9001));
      put_u(n);
      for (uint32_t k = 0; k < n; k++) {
        v[k] = BLBox(rcoord(), rcoord(), rcoord(), rcoord());
        put_box(v[k]);
      }
      BLArrayView<BLBox> view{v.data(), n};
      log_on(); r = p.add_geometry(BLGeometryType(type), &view, has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
    case BL_GEOMETRY_TYPE_PATH: {
      // Upstream bug: adding a path to itself reversed reads uninitialized
      // vertices (see dump_misc() "bug" lines), so only the other path is
      // added reversed here.
      int other = (dir == BL_GEOMETRY_DIRECTION_CW) ? int(rint_(2)) : (s.cur ^ 1);
      put_i(other);
      log_on(); r = p.add_geometry(BL_GEOMETRY_TYPE_PATH, &s.p[other], has_m ? &m : nullptr, BLGeometryDirection(dir)); log_off();
      break;
    }
  }
  put_i(r);
}

static void random_op(Script& s, bool construct_only) {
  BLPath& p = s.p[s.cur];
  BLPath& o = s.p[s.cur ^ 1];
  uint32_t k = rint_(construct_only ? 16 : 34);
  BLResult r = BL_SUCCESS;

  switch (k) {
    case 0: case 1: { double x = rcoord(), y = rcoord(); put_s("m"); put_d(x); put_d(y); r = p.move_to(x, y); break; }
    case 2: case 3: case 4: { double x = rcoord(), y = rcoord(); put_s("l"); put_d(x); put_d(y); r = p.line_to(x, y); break; }
    case 5: { double v[4] = {rcoord(), rcoord(), rcoord(), rcoord()}; put_s("q"); for (double d : v) put_d(d); r = p.quad_to(v[0], v[1], v[2], v[3]); break; }
    case 6: case 7: { double v[6]; for (double& d : v) d = rcoord(); put_s("c"); for (double d : v) put_d(d); r = p.cubic_to(v[0], v[1], v[2], v[3], v[4], v[5]); break; }
    case 8: { double v[4] = {rcoord(), rcoord(), rcoord(), rcoord()}; double w = uni(0.1, 3); put_s("k"); for (double d : v) put_d(d); put_d(w); r = p.conic_to(v[0], v[1], v[2], v[3], w); break; }
    case 9: { double v[2] = {rcoord(), rcoord()}; put_s("sq"); for (double d : v) put_d(d); r = p.smooth_quad_to(v[0], v[1]); break; }
    case 10: { double v[4] = {rcoord(), rcoord(), rcoord(), rcoord()}; put_s("sc"); for (double d : v) put_d(d); r = p.smooth_cubic_to(v[0], v[1], v[2], v[3]); break; }
    case 11: {
      double v[6] = {rcoord(), rcoord(), uni(-50, 50), uni(-50, 50), angle(), angle()};
      bool f = rint_(2);
      put_s("a"); for (double d : v) put_d(d); put_i(f);
      log_on(); r = p.arc_to(v[0], v[1], v[2], v[3], v[4], v[5], f); log_off();
      break;
    }
    case 12: { double v[4] = {rcoord(), rcoord(), rcoord(), rcoord()}; put_s("aq"); for (double d : v) put_d(d); r = p.arc_quadrant_to(v[0], v[1], v[2], v[3]); break; }
    case 13: {
      double v[5] = {(rint_(8) == 0) ? 0.0 : uni(-60, 60), uni(-60, 60), angle(), rcoord(), rcoord()};
      bool la = rint_(2), sw = rint_(2);
      put_s("e"); put_d(v[0]); put_d(v[1]); put_d(v[2]); put_i(la); put_i(sw); put_d(v[3]); put_d(v[4]);
      log_on(); r = p.elliptic_arc_to(v[0], v[1], v[2], la, sw, v[3], v[4]); log_off();
      break;
    }
    case 14: put_s("z"); r = p.close(); break;
    case 15: {
      uint32_t n = rint_(5);
      BLPoint v[4];
      put_s("poly"); put_u(n);
      for (uint32_t i = 0; i < n; i++) { v[i] = BLPoint(rcoord(), rcoord()); put_p(v[i]); }
      r = p.poly_to(v, n);
      break;
    }
    case 16: case 17: case 18: op_add_geometry(s, rint_(22)); return;
    case 19: { const BLRange* rr = rand_range(o.size()); put_s("ap"); put_range(rr); r = rr ? p.add_path(o, *rr) : p.add_path(o); break; }
    case 20: { const BLRange* rr = rand_range(o.size()); BLPoint t(uni(-50, 50), uni(-50, 50)); put_s("at"); put_range(rr); put_p(t); r = rr ? p.add_path(o, *rr, t) : p.add_path(o, t); break; }
    case 21: { const BLRange* rr = rand_range(o.size()); BLMatrix2D m = rand_xform(); put_s("am"); put_range(rr); put_m(m); r = rr ? p.add_path(o, *rr, m) : p.add_path(o, m); break; }
    case 22: case 23: {
      const BLRange* rr = rand_range(o.size()); uint32_t mode = rint_(2);
      put_s("ar"); put_range(rr); put_u(mode);
      r = rr ? p.add_reversed_path(o, *rr, BLPathReverseMode(mode)) : p.add_reversed_path(o, BLPathReverseMode(mode));
      break;
    }
    case 24: { const BLRange* rr = rand_range(p.size()); put_s("rr"); put_range(rr); r = p.remove_range(rr ? *rr : BLRange{0, SIZE_MAX}); break; }
    case 25: { const BLRange* rr = rand_range(p.size()); BLPoint t(uni(-50, 50), uni(-50, 50)); put_s("tr"); put_range(rr); put_p(t); r = rr ? p.translate(*rr, t) : p.translate(t); break; }
    case 26: { const BLRange* rr = rand_range(p.size()); BLMatrix2D m = rand_xform(); put_s("tf"); put_range(rr); put_m(m); r = rr ? p.transform(*rr, m) : p.transform(m); break; }
    case 27: {
      const BLRange* rr = rand_range(p.size());
      // Upstream bug: fit_to() of a range that starts at 0 with a curve reads
      // the vertex before the vertex array (see dump_misc() "bug" lines).
      size_t start = rr ? rr->start : 0;
      if (start == 0 && p.size() && p.command_data()[0] >= BL_PATH_CMD_QUAD && p.command_data()[0] <= BL_PATH_CMD_CUBIC) {
        put_s("z"); r = p.close(); break;
      }
      BLRect rc(uni(-50, 50), uni(-50, 50), uni(-5, 100), uni(-5, 100));
      put_s("fit"); put_range(rr); put_d(rc.x); put_d(rc.y); put_d(rc.w); put_d(rc.h);
      r = rr ? p.fit_to(*rr, rc, 0) : p.fit_to(rc, 0);
      break;
    }
    case 28: {
      size_t idx = rint_(uint32_t(p.size() + 2));
      uint32_t cmd = rint_(3) == 0 ? BL_PATH_CMD_PRESERVE : rint_(6);
      double x = rcoord(), y = rcoord();
      put_s("sv"); put_u(idx); put_u(cmd); put_d(x); put_d(y);
      r = p.set_vertex_at(idx, cmd, x, y);
      break;
    }
    case 29: put_s("ad"); r = p.assign_deep(o); break;
    case 30: put_s("aw"); r = p.assign(o); break;
    case 31: put_s("cl"); r = p.clear(); break;
    case 32: put_s("sh"); r = p.shrink(); break;
    case 33: { size_t n = rint_(200); put_s("rs"); put_u(n); r = p.reserve(n); break; }
  }
  put_i(r);
}

static void put_path_summary(const BLPath& p, bool full) {
  put_path_result(p, full);
  put_u(p.capacity());
  uint32_t flags = 0;
  BLResult r = p.get_info_flags(&flags);
  put_i(r);
  put_i(flags);
  BLBox cb, bb;
  put_i(p.get_control_box(&cb));
  put_box(cb);
  put_i(p.get_bounding_box(&bb));
  put_box(bb);
}

static void put_queries(const BLPath& p, const BLPath& other) {
  put_s("Q");
  put_i(p.equals(other));

  // Figure ranges.
  for (int k = 0; k < 3; k++) {
    size_t idx = rint_(uint32_t(p.size() + 2));
    BLRange r{777, 777};
    BLResult rc = p.get_figure_range(idx, &r);
    put_u(idx); put_i(rc); put_u(r.start); put_u(r.end);
  }

  // Last vertex.
  {
    BLPoint v(7, 7);
    BLResult rc = p.get_last_vertex(&v);
    put_i(rc); put_p(v);
  }

  // Closest vertex.
  BLBox bb;
  p.get_bounding_box(&bb);
  for (int k = 0; k < 3; k++) {
    BLPoint pt = (k == 0 && p.size()) ? p.vertex_data()[rint_(uint32_t(p.size()))] : BLPoint(uni(-120, 120), uni(-120, 120));
    double md = k == 0 ? 0.0 : k == 1 ? INFINITY : uni(0.5, 80);
    size_t idx = 777;
    double dist = 7.0;
    BLResult rc = p.get_closest_vertex(pt, md, &idx, &dist);
    put_p(pt); put_d(md); put_i(rc); put_u(idx); put_d(dist);
  }

  // Hit test.
  for (int k = 0; k < 10; k++) {
    BLPoint pt;
    if (k < 3 && p.size()) {
      BLPoint v = p.vertex_data()[rint_(uint32_t(p.size()))];
      pt = isfinite(v.x) ? v : BLPoint(0, 0);
      if (k == 2) pt.x += 0.5;
    }
    else if (k < 7 && bb.x0 < bb.x1) {
      pt = BLPoint(uni(bb.x0, bb.x1), uni(bb.y0, bb.y1));
    }
    else {
      pt = BLPoint(uni(-120, 120), uni(-120, 120));
    }
    put_p(pt);
    put_i(int64_t(int32_t(p.hit_test(pt, BL_FILL_RULE_NON_ZERO))));
    put_i(int64_t(int32_t(p.hit_test(pt, BL_FILL_RULE_EVEN_ODD))));
  }
}

static void dump_path() {
  g_log_all = true;
  for (uint32_t i = 0; i < 600; i++) {
    Script s;
    begin_case();
    log_on();
    put_s("C");
    put_i(i);

    // Build both paths, then mix operations.
    uint32_t n0 = 1 + rint_(10), n1 = rint_(8), n2 = rint_(6);
    if (i % 10 == 0) { n0 = 2; n1 = 0; }
    s.cur = 0; put_s("@0");
    for (uint32_t k = 0; k < n0; k++) random_op(s, i % 3 == 0);
    s.cur = 1; put_s("@1");
    for (uint32_t k = 0; k < n1; k++) random_op(s, true);
    for (uint32_t k = 0; k < n2; k++) {
      s.cur = int(rint_(2));
      put_s(s.cur ? "@1" : "@0");
      random_op(s, false);
    }

    put_s("=");
    put_path_summary(s.p[0], i < 12);
    put_path_summary(s.p[1], false);
    put_queries(s.p[0], s.p[1]);
    end_case();
  }
  g_log_all = false;

  // Capacity growth (core/path_test.cpp: path_allocation_strategy).
  {
    begin_case();
    put_s("cap");
    BLPath p;
    size_t capacity = p.capacity();
    put_u(capacity);
    for (size_t i = 0; i < 1000000; i++) {
      if (i == 0) p.move_to(0, 0);
      else p.move_to(double(i), double(i));
      if (capacity != p.capacity()) {
        capacity = p.capacity();
        put_u(i);
        put_u(capacity);
      }
    }
    end_case();
  }
}

// Stroke
// ======

static void rand_figure(BLPath& p, uint32_t style) {
  BLPoint pt(uni(-50, 50), uni(-50, 50));
  p.move_to(pt);
  uint32_t n = 1 + rint_(6);
  for (uint32_t k = 0; k < n; k++) {
    uint32_t kind = rint_(10);
    auto np = [&]() {
      if (style == 1 && rint_(4) == 0) return pt;                                // repeated point
      if (style == 2 && rint_(3) == 0) return pt + BLPoint(uni(-1e-9, 1e-9), uni(-1e-9, 1e-9)); // tiny
      return BLPoint(uni(-60, 60), uni(-60, 60));
    };
    if (kind < 4) {
      BLPoint a = np();
      p.line_to(a);
      pt = a;
    }
    else if (kind < 6) {
      BLPoint a = np(), b = np();
      if (style == 3) a = Math::lerp(pt, b, uni(-1.0, 2.0));                    // collinear
      p.quad_to(a, b);
      pt = b;
    }
    else if (kind < 9) {
      BLPoint a = np(), b = np(), c = np();
      if (style == 3) { a = Math::lerp(pt, c, uni(-1.0, 2.0)); b = Math::lerp(pt, c, uni(-1.0, 2.0)); }
      if (style == 4) { b = pt + (c - pt) * BLPoint(0, 1); a = pt + (c - pt) * BLPoint(1, 1); }   // loop/cusp-like
      p.cubic_to(a, b, c);
      pt = c;
    }
    else {
      double r = uni(1, 40);
      p.arc_to(pt.x + uni(-10, 10), pt.y + uni(-10, 10), r, r * uni(0.3, 1.5), uni(-3, 3), uni(-7, 7));
      BLPoint last;
      p.get_last_vertex(&last);
      pt = last;
    }
  }
  if (rint_(3) == 0) p.close();
}

static void stroke_input(BLPath& p, uint32_t i) {
  switch (i % 24) {
    case 0: break;                                                                // empty
    case 1: p.move_to(10, 10); break;                                             // single move
    case 2: p.move_to(10, 10); p.close(); break;                                  // move + close
    case 3: p.move_to(10, 10); p.line_to(10, 10); break;                          // zero length
    case 4: p.move_to(0, 0); p.line_to(50, 0); break;                             // line
    case 5: p.move_to(0, 0); p.line_to(50, 0); p.line_to(50, 50); break;         // corner
    case 6: p.move_to(0, 0); p.line_to(50, 0); p.line_to(0, 1); break;           // sharp
    case 7: p.move_to(0, 0); p.line_to(50, 0); p.line_to(100, 0); p.line_to(25, 0); break; // collinear + back
    case 8: p.add_rect(BLRect(10, 10, 40, 30)); break;
    case 9: p.add_circle(BLCircle(50, 50, 30)); break;
    case 10: p.add_round_rect(BLRoundRect(0, 0, 80, 40, 10, 15)); break;
    case 11: p.add_pie(BLArc(20, 20, 30, 20, 0.5, 4.0)); break;
    case 12: p.move_to(0, 0); p.quad_to(50, 0, 100, 0); break;                    // collinear quad
    case 13: p.move_to(0, 0); p.quad_to(100, 0, 50, 0); break;                    // quad cusp
    case 14: p.move_to(0, 0); p.cubic_to(100, 0, -50, 0, 50, 0); break;           // flat cubic, cusps
    case 15: p.move_to(0, 0); p.cubic_to(100, 100, 0, 100, 100, 0); break;        // loop
    case 16: p.move_to(0, 0); p.cubic_to(30, 30, 0, 30, 30, 0); p.close(); break;
    case 17: p.move_to(0, 0); p.line_to(0.00000001, 0); p.line_to(40, 40); break; // tiny segment
    case 18: p.line_to(10, 10); break;                                            // invalid (no move)
    case 19: p.move_to(0, 0); p.conic_to(20, 0, 20, 20, 0.7); p.line_to(0, 40); break; // conic
    case 20: p.move_to(0, 0); p.elliptic_arc_to(30, 20, 0.3, true, false, 40, 10); p.close(); break;
    case 21: p.move_to(0, 0); p.line_to(40, 0); p.close(); p.move_to(10, 10); p.line_to(30, 30); break;
    case 22: p.move_to(5, 5); p.line_to(45, 5); p.line_to(45, 45); p.line_to(5, 45); p.close(); break;
    default: {
      uint32_t figures = 1 + rint_(3);
      for (uint32_t f = 0; f < figures; f++) rand_figure(p, rint_(6));
      break;
    }
  }
}

static BLResult record_sink(BLPathCore* a, BLPathCore* b, BLPathCore* c, size_t fs, size_t fe, void* user_data) noexcept {
  (void)user_data;
  put_s("k");
  put_u(fs);
  put_u(fe);
  put_path_result(a->dcast(), false);
  put_path_result(b->dcast(), false);
  put_path_result(c->dcast(), false);
  return BL_SUCCESS;
}

static void dump_stroke() {
  const double widths[] = {1.0, 10.0, 3.5, 0.25, 40.0};
  const double miters[] = {4.0, 1.0, 10.0, 0.0, 1e10};
  uint32_t n = 0;

  for (uint32_t i = 0; i < 1400; i++) {
    BLPath input;
    stroke_input(input, i);

    BLStrokeOptions so;
    BLApproximationOptions ao = bl_default_approximation_options;
    if (i < 23 * 30 && (i % 24) < 23) {
      // Edge-case inputs with all caps and joins.
      uint32_t v = i / 24;
      so.start_cap = uint8_t(v % 6);
      so.end_cap = uint8_t((v + 2) % 6);
      so.join = uint8_t(v % 5);
      so.width = widths[v % 5];
      so.miter_limit = miters[(v / 5) % 5];
    }
    else {
      so.start_cap = uint8_t(rint_(7));
      so.end_cap = uint8_t(rint_(7));
      so.join = uint8_t(rint_(6));
      so.width = (rint_(10) == 0) ? -uni(0.5, 10) : (rint_(10) == 0 ? 0.0 : uni(0.1, 30));
      so.miter_limit = (rint_(4) == 0) ? miters[rint_(5)] : uni(0.5, 20);
      switch (rint_(6)) {
        case 0: ao.simplify_tolerance = 0.5; break;
        case 1: ao.simplify_tolerance = 0.005; break;
        case 2: ao.offset_parameter = uni(0.05, 1.5); break;
        default: break;
      }
    }

    begin_case();
    put_s("S");
    put_i(n);
    put_path_raw(input);
    put_i(so.start_cap); put_i(so.end_cap); put_i(so.join);
    put_d(so.width); put_d(so.miter_limit);
    put_d(ao.simplify_tolerance); put_d(ao.offset_parameter);
    put_s("=");

    log_on();
    BLPath out;
    BLResult r = out.add_stroked_path(input, so, ao);
    log_off();
    put_i(r);
    put_path_result(out, n < 16);
    put_u(out.capacity());

    // Sink: per-figure A/B/C paths.
    if (n % 4 == 0) {
      put_s("K");
      BLPath a, b, c;
      log_on();
      r = bl_path_stroke_to_sink(&input, nullptr, &so, &ao, &a, &b, &c, record_sink, nullptr);
      log_off();
      put_i(r);
    }

    // In place (self == other) and with a range.
    if (n % 5 == 0) {
      BLPath self;
      self.assign_deep(input);
      log_on();
      r = self.add_stroked_path(self, so, ao);
      log_off();
      put_s("I");
      put_i(r);
      put_path_result(self, false);

      BLRange range{0, input.size() / 2 + 1};
      BLPath out2;
      out2.move_to(1, 2);
      log_on();
      r = out2.add_stroked_path(input, range, so, ao);
      log_off();
      put_s("R");
      put_u(range.end);
      put_i(r);
      put_path_result(out2, false);
    }
    end_case();
    n++;
  }
}

// Misc
// ====

static void dump_misc() {
  begin_case();
  put_s("sizes");
  put_u(sizeof(BLPathPrivateImpl));
  put_u(sizeof(BLPathImpl));
  for (uint32_t i = 0; i <= BL_GEOMETRY_TYPE_SIMPLE_LAST; i++) put_u(Geometry::geometry_type_size_table[i]);
  end_case();

  // Upstream bug proof: CCW polygons read `data[n]` (and skip `data[0]`),
  // CCW array views read `data[5 * n - 1]` down to `data[4 * n]` - past the
  // end of the array. The arrays are followed by sentinels (7777 / 9000)
  // which show up in upstream's output.
  for (uint32_t type : {uint32_t(BL_GEOMETRY_TYPE_POLYGOND), uint32_t(BL_GEOMETRY_TYPE_ARRAY_VIEW_BOXD)}) {
    for (uint32_t n = 1; n <= 3; n++) {
      BLPath p;
      std::vector<BLPoint> pts(n * 12 + 1, BLPoint(7777.0, 7777.0));
      std::vector<BLBox> boxes(n * 6 + 1, BLBox(9000, 9000, 9001, 9001));
      for (uint32_t k = 0; k < n; k++) {
        pts[k] = BLPoint(double(k * 10 + 1), double(k * 10 + 2));
        boxes[k] = BLBox(double(k * 10), double(k * 10), double(k * 10 + 5), double(k * 10 + 5));
      }
      BLArrayView<BLPoint> pv{pts.data(), n};
      BLArrayView<BLBox> bv{boxes.data(), n};
      begin_case();
      put_s("bug");
      put_u(type);
      put_u(n);
      BLResult r = p.add_geometry(BLGeometryType(type), type == BL_GEOMETRY_TYPE_POLYGOND ? (const void*)&pv : (const void*)&bv, nullptr, BL_GEOMETRY_DIRECTION_CCW);
      put_i(r);
      put_path_raw(p);
      end_case();
    }
  }

  // Upstream bug proof: add_geometry(BL_GEOMETRY_TYPE_PATH, self, CCW) uses
  // the view of `self` after reserving the space for the reversed copy, so it
  // reverses the uninitialized new vertices too.
  {
    BLPath p;
    p.move_to(1, 2);
    p.line_to(3, 4);
    p.line_to(5, 6);
    BLResult r = p.add_geometry(BL_GEOMETRY_TYPE_PATH, &p, nullptr, BL_GEOMETRY_DIRECTION_CCW);
    begin_case();
    put_s("bugself");
    put_i(r);
    put_path_raw(p);
    end_case();
  }

  // Upstream bug proof: fit_to() passes `has_prev_vertex = true` to the info
  // updater, which reads the vertex before a leading curve: for a range that
  // starts at 0 that's the memory before the vertex array (the cached
  // bounding box), so the same path gives different results.
  {
    BLPath p, q;
    p.move_to(0, 0); p.line_to(10, 10); p.line_to(20, 0);
    q.move_to(500, 500); q.line_to(10, 10); q.line_to(20, 0);
    BLBox bb;
    q.get_bounding_box(&bb);
    p.get_bounding_box(&bb);
    p.set_vertex_at(0, BL_PATH_CMD_QUAD, 0, 0);
    q.set_vertex_at(0, BL_PATH_CMD_QUAD, 0, 0);
    begin_case();
    put_s("bugfit");
    put_i(p.equals(q));
    BLResult rp = p.fit_to(BLRect(0, 0, 100, 100), 0);
    BLResult rq = q.fit_to(BLRect(0, 0, 100, 100), 0);
    put_i(rp); put_path_raw(p);
    put_i(rq); put_path_raw(q);
    end_case();
  }

  begin_case();
  put_s("approx");
  put_i(bl_default_approximation_options.flatten_mode);
  put_i(bl_default_approximation_options.offset_mode);
  put_d(bl_default_approximation_options.flatten_tolerance);
  put_d(bl_default_approximation_options.simplify_tolerance);
  put_d(bl_default_approximation_options.offset_parameter);
  end_case();
}

int main(int argc, char** argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: geometry_dump <matrix|bezier|path|stroke|misc> [--full]\n");
    return 1;
  }
  for (int i = 2; i < argc; i++)
    if (strcmp(argv[i], "--full") == 0)
      g_full = true;

  // Initialize libm pointers before logging.
  (void)sin(0.0); (void)cos(0.0); (void)tan(0.0); (void)acos(0.0);
  (void)cbrt(0.0); (void)atan2(0.0, 1.0); (void)pow(1.0, 1.0); (void)__sincos_stret(0.0);
  g_calls.clear();

  if (strcmp(argv[1], "matrix") == 0) dump_matrix();
  else if (strcmp(argv[1], "bezier") == 0) dump_bezier();
  else if (strcmp(argv[1], "path") == 0) dump_path();
  else if (strcmp(argv[1], "stroke") == 0) dump_stroke();
  else if (strcmp(argv[1], "misc") == 0) dump_misc();
  else {
    fprintf(stderr, "unknown mode '%s'\n", argv[1]);
    return 1;
  }
  return 0;
}
