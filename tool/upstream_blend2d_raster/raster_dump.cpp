// Records what upstream Blend2D's analytic rasterization engine produces:
// the edges built by `EdgeBuilder<int>` (blend2d/raster/edgebuilder_p.h)
// from polygons, paths and stroked paths, the cells and bits that
// `AnalyticRasterizer` (analyticrasterizer_p.h) accumulates per band when
// `CommandProcSync::fill_analytic()` (rendercommandprocsync_p.h) rasterizes
// them, and the final 8-bit coverage mask computed by the reference
// pipeline's `FillAnalytic_Base<CompOp>::fill_func()`
// (pipeline/reference/fillgeneric_p.h) with a compositor that stores the
// mask. The output is the test data of test/blend2d/raster_*_test.dart
// (written by tool/gen_blend2d_raster_data.dart, see build.sh).
//
//   raster_dump <fill|lines|misc>
//
// Every case line contains its complete input (doubles as 16 hex digits of
// their IEEE bits, ints in decimal), ` = ` and the results; cases that
// stroke end with ` |` and the libm calls the stroker made (see
// tool/upstream_blend2d_geometry/geometry_dump.cpp), so the Dart tests can
// replay them bit-exactly.
//
// Bits of the shadow bit-buffer are reported by their logical index
// (`bit_array_test_bit()`), which doesn't depend on the host's private bit
// order (LSB on X86, MSB elsewhere).

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/matrix_p.h>
#include <blend2d/core/path_p.h>
#include <blend2d/core/pathstroke_p.h>
#include <blend2d/core/random.h>
#include <blend2d/pipeline/reference/fillgeneric_p.h>
#include <blend2d/raster/analyticrasterizer_p.h>
#include <blend2d/raster/edgebuilder_p.h>
#include <blend2d/raster/rastercontextops_p.h>
#include <blend2d/raster/rendercommandprocsync_p.h>
#include <blend2d/raster/workdata_p.h>
#include <blend2d/support/arenaallocator_p.h>

#include <dlfcn.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <string>
#include <vector>

using namespace bl;
using namespace bl::RasterEngine;

// libm interposition
// ==================

#if defined(__APPLE__)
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
#else
#error "raster_dump interposes libm through libSystem (macOS only)"
#endif

// Output
// ======

static std::string g_line;

static void put_s(const char* s) {
  if (!g_line.empty()) g_line += ' ';
  g_line += s;
}

static void put_i(long long v) {
  char buf[32];
  snprintf(buf, sizeof(buf), "%lld", v);
  put_s(buf);
}

static uint64_t dbits(double v) {
  uint64_t u;
  memcpy(&u, &v, 8);
  return u;
}

static void put_d(double v) {
  char buf[32];
  snprintf(buf, sizeof(buf), "%016llx", (unsigned long long)dbits(v));
  put_s(buf);
}

static void put_h(uint64_t h) {
  char buf[32];
  snprintf(buf, sizeof(buf), "%016llx", (unsigned long long)h);
  put_s(buf);
}

static void put_m(const BLMatrix2D& m) {
  for (int i = 0; i < 6; i++) put_d(m.m[i]);
}

static void end_line(bool libm) {
  if (libm) {
    put_s("|");
    for (const LibmCall& c : g_calls) {
      char fn[2] = {c.fn, 0};
      put_s(fn);
      put_d(c.a);
      if (c.fn == 'A' || c.fn == 'p') put_d(c.b);
      put_d(c.r);
    }
  }
  puts(g_line.c_str());
  g_line.clear();
  g_calls.clear();
}

// FNV-1a (64-bit) over 64-bit values.
struct Hash {
  uint64_t h = 0xcbf29ce484222325ull;
  void mix(uint64_t v) { h = (h ^ v) * 0x100000001b3ull; }
};

// Mask Compositor
// ===============

// A `CompOp` for `FillAnalytic_Base` that stores the mask of each pixel to
// an A8 buffer.
struct MaskCompOp {
  enum : uint32_t { kDstBPP = 1 };

  BL_INLINE void spanInitY(Pipeline::ContextData*, const void*, uint32_t) noexcept {}
  BL_INLINE void spanStartX(uint32_t) noexcept {}
  BL_INLINE void spanAdvanceX(uint32_t, uint32_t) noexcept {}
  BL_INLINE void spanEndX(uint32_t) noexcept {}
  BL_INLINE void advance_y() noexcept {}

  BL_INLINE uint8_t* composite_pixel_masked(uint8_t* dst, uint32_t msk) noexcept {
    *dst = uint8_t(msk);
    return dst + 1;
  }

  BL_INLINE uint8_t* compositeCSpan(uint8_t* dst, size_t n, uint32_t msk) noexcept {
    memset(dst, int(msk), n);
    return dst + n;
  }
};

// Fill Harness
// ============

struct FillCall {
  int x0, x1, y0, y1;
  uint64_t hash;
};

static std::vector<FillCall> g_fill_calls;
static uint32_t g_band_height = 0;

// Hash of the non-zero cells and set bits (logical indexes) of the whole
// band buffer (band_height rows).
static uint64_t hash_cells_and_bits(const BLBitWord* bits, size_t bit_stride, const uint32_t* cells, size_t cell_stride, uint32_t rows) {
  Hash h;
  size_t cw = cell_stride / 4;
  for (uint32_t y = 0; y < rows; y++) {
    const uint32_t* row = PtrOps::offset(cells, y * cell_stride);
    for (size_t x = 0; x < cw; x++) {
      if (row[x]) {
        h.mix(y * cw + x);
        h.mix(row[x]);
      }
    }
  }
  size_t nb = bit_stride * 8;
  for (uint32_t y = 0; y < rows; y++) {
    const BLBitWord* row = PtrOps::offset(bits, y * bit_stride);
    for (size_t i = 0; i < nb; i++) {
      if (PrivateBitWordOps::bit_array_test_bit(row, i))
        h.mix(0x8000000000000000ull | (y * nb + i));
    }
  }
  return h.h;
}

static void BL_CDECL dump_fill_func(Pipeline::ContextData* ctx_data, const void* fill_data_, const void* fetch_data) noexcept {
  const Pipeline::FillData::Analytic* fd = static_cast<const Pipeline::FillData::Analytic*>(fill_data_);
  FillCall c;
  c.x0 = fd->box.x0;
  c.x1 = fd->box.x1;
  c.y0 = fd->box.y0;
  c.y1 = fd->box.y1;
  c.hash = hash_cells_and_bits(fd->bit_top_ptr, fd->bit_stride, fd->cell_top_ptr, fd->cell_stride, g_band_height);
  g_fill_calls.push_back(c);

  Pipeline::Reference::FillAnalytic_Base<MaskCompOp>::fill_func(ctx_data, fill_data_, fetch_data);
}

// `calculate_zeroed_memory_size()` of rastercontext.cpp.
static size_t calculate_zeroed_memory_size(uint32_t width, uint32_t height) noexcept {
  size_t aligned_width = IntOps::align_up(size_t(width) + 1u + BL_PIPE_PIXELS_PER_ONE_BIT, 16);

  size_t bit_stride = IntOps::word_count_from_bit_count<BLBitWord>(aligned_width / BL_PIPE_PIXELS_PER_ONE_BIT) * sizeof(BLBitWord);
  size_t cell_stride = aligned_width * sizeof(uint32_t);

  size_t minimum_size = bit_stride * size_t(height) + cell_stride * size_t(height);
  return IntOps::align_up(minimum_size + sizeof(BLBitWord) * 16, BL_CACHE_LINE_SIZE);
}

// Case Description
// ================

enum OpKind { kOpPoly, kOpPolyI, kOpPath, kOpStroke, kOpZigzag };

struct Op {
  OpKind kind;
  BLMatrix2D m;
  // Poly / zigzag.
  std::vector<BLPoint> pts;
  std::vector<BLPointI> ptsi;
  uint32_t zig_n = 0;
  uint32_t zig_seed = 0;
  // Path / stroke.
  BLPath path;
  // Stroke.
  uint32_t order = BL_STROKE_TRANSFORM_ORDER_AFTER;
  BLMatrix2D user_m;
  BLMatrix2D meta_m;
  uint32_t start_cap = 0, end_cap = 0, join = 0;
  double width = 1.0, miter = 4.0;
  BLApproximationOptions approx = bl_default_approximation_options;
};

struct Case {
  int w = 64, h = 64;
  uint32_t bh = 64;
  uint32_t blk = 65536;
  uint32_t rule = BL_FILL_RULE_NON_ZERO;
  BLBox clip;
  double tol_sq = 0.0;
  std::vector<Op> ops;
};

// Zigzag polygon generated by an LCG (cheap to describe, any size).
static void zigzag_points(const Case& cs, uint32_t n, uint32_t seed, std::vector<BLPoint>& out) {
  out.clear();
  uint32_t s = seed;
  uint32_t range_x = uint32_t(cs.w) * 2u * 16u;
  uint32_t range_y = uint32_t(cs.h) * 2u * 16u;
  for (uint32_t i = 0; i < n; i++) {
    s = s * 1664525u + 1013904223u;
    uint32_t a = (s >> 8) % range_x;
    s = s * 1664525u + 1013904223u;
    uint32_t b = (s >> 8) % range_y;
    out.push_back(BLPoint(double(a) / 16.0 - double(cs.w) * 0.5, double(b) / 16.0 - double(cs.h) * 0.5));
  }
}

static void put_cmds(const BLPath& p) {
  size_t n = p.size();
  put_i((long long)n);
  if (!n) {
    put_s("-");
    return;
  }
  std::string s;
  char b[4];
  for (size_t i = 0; i < n; i++) {
    snprintf(b, sizeof(b), "%x", p.command_data()[i]);
    s += b;
  }
  put_s(s.c_str());
  for (size_t i = 0; i < n; i++) {
    put_d(p.vertex_data()[i].x);
    put_d(p.vertex_data()[i].y);
  }
}

static void put_case(int id, const Case& cs) {
  put_s("F");
  put_i(id);
  put_i(cs.w);
  put_i(cs.h);
  put_i(cs.bh);
  put_i(cs.blk);
  put_i(cs.rule);
  put_d(cs.clip.x0);
  put_d(cs.clip.y0);
  put_d(cs.clip.x1);
  put_d(cs.clip.y1);
  put_d(cs.tol_sq);
  put_i((long long)cs.ops.size());
  for (const Op& op : cs.ops) {
    switch (op.kind) {
      case kOpPoly:
        put_s("P");
        put_i(op.m.type());
        put_m(op.m);
        put_i((long long)op.pts.size());
        for (const BLPoint& p : op.pts) { put_d(p.x); put_d(p.y); }
        break;
      case kOpPolyI:
        put_s("I");
        put_i(op.m.type());
        put_m(op.m);
        put_i((long long)op.ptsi.size());
        for (const BLPointI& p : op.ptsi) { put_i(p.x); put_i(p.y); }
        break;
      case kOpZigzag:
        put_s("Z");
        put_i(op.m.type());
        put_m(op.m);
        put_i(op.zig_n);
        put_i(op.zig_seed);
        break;
      case kOpPath:
        put_s("T");
        put_i(op.m.type());
        put_m(op.m);
        put_cmds(op.path);
        break;
      case kOpStroke:
        put_s("S");
        put_i(op.order);
        put_i(op.m.type());
        put_m(op.m);
        if (op.order != BL_STROKE_TRANSFORM_ORDER_AFTER) {
          put_m(op.user_m);
          put_i(op.meta_m.type());
          put_m(op.meta_m);
        }
        put_i(op.start_cap);
        put_i(op.end_cap);
        put_i(op.join);
        put_d(op.width);
        put_d(op.miter);
        put_i(op.approx.flatten_mode);
        put_i(op.approx.offset_mode);
        put_d(op.approx.flatten_tolerance);
        put_d(op.approx.simplify_tolerance);
        put_d(op.approx.offset_parameter);
        put_cmds(op.path);
        break;
    }
  }
}

static void run_case(int id, const Case& cs) {
  put_case(id, cs);
  put_s("=");

  bool any_stroke = false;
  for (const Op& op : cs.ops)
    if (op.kind == kOpStroke)
      any_stroke = true;

  WorkData work_data(nullptr, nullptr);
  ArenaAllocator small_zone(cs.blk, 8);
  if (cs.blk != 65536)
    work_data.work_zone.swap(small_zone);

  BLImageData dst {};
  std::vector<uint8_t> mask(size_t(cs.w) * size_t(cs.h), 0);
  dst.pixel_data = mask.data();
  dst.stride = cs.w;
  dst.size.reset(cs.w, cs.h);
  dst.format = BL_FORMAT_A8;
  dst.flags = 0;
  work_data.init_context_data(dst, BLPointI(0, 0));

  uint32_t band_count = (uint32_t(cs.h) + cs.bh - 1) / cs.bh;
  work_data.init_band_data(cs.bh, band_count, 0);
  size_t zero_size = calculate_zeroed_memory_size(uint32_t(cs.w), cs.bh);
  if (work_data.zero_buffer.ensure(zero_size) != BL_SUCCESS) abort();
  g_band_height = cs.bh;

  EdgeBuilder<int>& eb = work_data.edge_builder;
  eb.set_clip_box(cs.clip);
  eb.set_flatten_tolerance_sq(cs.tol_sq);

  Pipeline::DispatchData dispatch_data;
  dispatch_data.init(dump_fill_func, nullptr);

  BLPath tmp_path[4];
  std::vector<BLPoint> zig;

  g_log = any_stroke;
  for (const Op& op : cs.ops) {
    BLResult r = BL_SUCCESS;
    switch (op.kind) {
      case kOpPoly:
        r = add_filled_polygon_edges(&work_data, op.pts.data(), op.pts.size(), op.m, op.m.type());
        break;
      case kOpPolyI:
        r = add_filled_polygon_edges(&work_data, op.ptsi.data(), op.ptsi.size(), op.m, op.m.type());
        break;
      case kOpZigzag:
        zigzag_points(cs, op.zig_n, op.zig_seed, zig);
        r = add_filled_polygon_edges(&work_data, zig.data(), zig.size(), op.m, op.m.type());
        break;
      case kOpPath:
        r = add_filled_path_edges(&work_data, op.path.view(), op.m, op.m.type());
        break;
      case kOpStroke: {
        // add_stroked_path_edges() with the transforms given explicitly.
        BLStrokeOptions so;
        so.start_cap = uint8_t(op.start_cap);
        so.end_cap = uint8_t(op.end_cap);
        so.join = uint8_t(op.join);
        so.transform_order = uint8_t(op.order);
        so.width = op.width;
        so.miter_limit = op.miter;

        StrokeSink sink;
        BLMatrix2D transform = op.m;
        sink.edge_builder = &eb;
        sink.transform = &transform;
        sink.transform_type = op.m.type();

        const BLPath* path = &op.path;
        BLPath* a = &tmp_path[0];
        BLPath* b = &tmp_path[1];
        BLPath* c = &tmp_path[2];

        if (so.transform_order != BL_STROKE_TRANSFORM_ORDER_AFTER) {
          a->clear();
          if (a->add_path(*path, op.user_m) != BL_SUCCESS) abort();
          path = a;
          a = &tmp_path[3];
          transform = op.meta_m;
          sink.transform_type = op.meta_m.type();
        }

        a->clear();
        eb.begin();
        r = PathInternal::stroke_path(path->view(), so, op.approx, *a, *b, *c, stroke_geometry_sink, &sink);
        if (r == BL_SUCCESS)
          r = eb.done();
        if (r != BL_SUCCESS)
          work_data.revert_edge_builder();
        break;
      }
    }

    char buf[32];
    snprintf(buf, sizeof(buf), "R%x", r);
    put_s(buf);

    // Edge storage.
    EdgeStorage<int>& es = work_data.edge_storage;
    const BLBoxI& bb = es.bounding_box();
    put_i(bb.x0);
    put_i(bb.y0);
    put_i(bb.x1);
    put_i(bb.y1);

    Hash eh;
    size_t n_edges = 0, n_pts = 0;
    std::string full;
    for (uint32_t band = 0; band < es.band_count(); band++) {
      for (EdgeVector<int>* e = es.band_edges()[band].first(); e; e = e->next) {
        size_t count = e->count();
        eh.mix(band);
        eh.mix(e->sign_bit());
        eh.mix(count);
        char b2[64];
        snprintf(b2, sizeof(b2), " %u:%u:%zu", band, e->sign_bit(), count);
        full += b2;
        for (size_t i = 0; i < count; i++) {
          eh.mix(uint64_t(int64_t(e->pts[i].x)));
          eh.mix(uint64_t(int64_t(e->pts[i].y)));
          snprintf(b2, sizeof(b2), ":%d,%d", e->pts[i].x, e->pts[i].y);
          full += b2;
        }
        n_edges++;
        n_pts += count;
      }
    }
    put_s("E");
    put_i((long long)n_edges);
    put_i((long long)n_pts);
    put_h(eh.h);
    if (n_pts <= 48) {
      put_s("V");
      if (!full.empty()) g_line += full;
      put_s("v");
    }

    // Fill (`fill_clipped_edges<kSync>()`).
    if (es.is_empty() || bb.y0 >= bb.y1) {
      put_s("F-");
    }
    else {
      g_fill_calls.clear();
      r = CommandProcSync::fill_analytic(work_data, dispatch_data, 255, &es, BLFillRule(cs.rule), nullptr);
      if (r != BL_SUCCESS) abort();
      put_s("F");
      put_i((long long)g_fill_calls.size());
      for (const FillCall& c : g_fill_calls) {
        put_i(c.x0);
        put_i(c.x1);
        put_i(c.y0);
        put_i(c.y1);
        put_h(c.hash);
      }
    }
  }
  g_log = false;

  // Zero buffer left non-zero (upstream relies on the pipeline to clear
  // what the rasterizer wrote).
  {
    size_t required_width = IntOps::align_up(uint32_t(cs.w) + 1u + BL_PIPE_PIXELS_PER_ONE_BIT, BL_PIPE_PIXELS_PER_ONE_BIT);
    size_t bit_stride = IntOps::word_count_from_bit_count<BLBitWord>(required_width / BL_PIPE_PIXELS_PER_ONE_BIT) * sizeof(BLBitWord);
    size_t cell_stride = required_width * sizeof(uint32_t);
    size_t bits_size = cs.bh * bit_stride;
    size_t cells_start = IntOps::align_up(bits_size, 16);
    const BLBitWord* bits = reinterpret_cast<const BLBitWord*>(work_data.zero_buffer.data);
    const uint32_t* cells = IntOps::align_up(reinterpret_cast<const uint32_t*>(work_data.zero_buffer.data + cells_start), 16);
    put_s("Z");
    put_h(hash_cells_and_bits(bits, bit_stride, cells, cell_stride, cs.bh));
  }

  // Mask.
  Hash mh;
  size_t nz = 0;
  for (size_t i = 0; i < mask.size(); i++) {
    if (mask[i]) {
      mh.mix(i);
      mh.mix(mask[i]);
      nz++;
    }
  }
  put_s("M");
  put_i((long long)nz);
  put_h(mh.h);
  if (mask.size() <= 400) {
    std::string s;
    char b[4];
    for (uint8_t v : mask) {
      snprintf(b, sizeof(b), "%02x", v);
      s += b;
    }
    put_s(s.c_str());
  }

  end_line(any_stroke);
}

// Case Generation
// ===============

static BLRandom g_rnd(0x3A5C0FFEEull);

static double rnd() { return g_rnd.next_double(); }
static uint32_t rnd_u(uint32_t n) { return uint32_t(rnd() * double(n)) % n; }

static double rnd_coord(double extent) {
  double v = (rnd() * 2.0 - 0.5) * extent;
  double p = rnd();
  if (p < 0.15) return floor(v);
  if (p < 0.25) return floor(v * 2.0) * 0.5;
  return v;
}

static BLPoint rnd_point(const Case& cs) {
  return BLPoint(rnd_coord(cs.w), rnd_coord(cs.h));
}

static const double kFp = 256.0;

static BLMatrix2D fixed_identity() { return BLMatrix2D::make_scaling(kFp); }

// A rotation around [x, y] without libm (so the generated inputs don't
// depend on the host's sin/cos): `t` in [0, 1) parametrizes the angle via
// the rational parametrization of the unit circle.
static BLMatrix2D rotation(double t, double x, double y) {
  double u = t * 4.0 - 2.0;
  double c = (1.0 - u * u) / (1.0 + u * u);
  double s = (2.0 * u) / (1.0 + u * u);
  return BLMatrix2D(c, s, -s, c, x - c * x + s * y, y - s * x - c * y);
}

static BLMatrix2D rnd_transform(const Case& cs) {
  BLMatrix2D m;
  switch (rnd_u(6)) {
    case 0:
    case 1:
      m = fixed_identity();
      break;
    case 2:
      // Scale + translate.
      m = BLMatrix2D::make_scaling(0.25 + rnd() * 2.0, 0.25 + rnd() * 2.0);
      m.post_translate((rnd() - 0.5) * cs.w, (rnd() - 0.5) * cs.h);
      m.post_scale(kFp);
      break;
    case 3: {
      // Rotation around the center.
      m = rotation(rnd(), cs.w * 0.5, cs.h * 0.5);
      m.post_scale(kFp);
      break;
    }
    case 4:
      // Skew.
      m = BLMatrix2D(1.0, (rnd() - 0.5), (rnd() - 0.5), 1.0, 0.0, 0.0);
      m.post_scale(kFp);
      break;
    default:
      // Swap (x <-> y) and translate.
      m = BLMatrix2D(0.0, 1.0, 1.0, 0.0, (rnd() - 0.5) * 10.0, (rnd() - 0.5) * 10.0);
      m.post_scale(kFp);
      break;
  }
  return m;
}

static void init_case(Case& cs, int w, int h) {
  static const uint32_t kBandHeights[] = {1, 2, 4, 8, 16, 32, 64, 64, 64};
  static const double kTolerances[] = {0.2, 0.2, 0.2, 0.05, 0.5, 1.0, 4.0};
  cs.w = w;
  cs.h = h;
  cs.bh = kBandHeights[rnd_u(9)];
  cs.blk = rnd() < 0.25 ? 1024 : 65536;
  cs.rule = rnd_u(2);
  double t = kTolerances[rnd_u(7)] * kFp;
  cs.tol_sq = t * t;
  if (rnd() < 0.7) {
    cs.clip.reset(0.0, 0.0, w * kFp, h * kFp);
  }
  else {
    // A clip box within the destination, sometimes with fractional borders.
    double x0 = floor(rnd() * w * 0.4);
    double y0 = floor(rnd() * h * 0.4);
    double x1 = w - floor(rnd() * w * 0.4);
    double y1 = h - floor(rnd() * h * 0.4);
    if (rnd() < 0.5) {
      x0 += floor(rnd() * 256.0) / 256.0;
      y0 += floor(rnd() * 256.0) / 256.0;
      x1 -= floor(rnd() * 256.0) / 256.0;
      y1 -= floor(rnd() * 256.0) / 256.0;
    }
    if (x1 <= x0) x1 = x0 + 1.0;
    if (y1 <= y0) y1 = y0 + 1.0;
    if (x1 > w) x1 = w;
    if (y1 > h) y1 = h;
    cs.clip.reset(x0 * kFp, y0 * kFp, x1 * kFp, y1 * kFp);
  }
}

static Case base_case(int w, int h, uint32_t bh = 64, uint32_t rule = 0) {
  Case cs;
  cs.w = w;
  cs.h = h;
  cs.bh = bh;
  cs.rule = rule;
  cs.clip.reset(0.0, 0.0, w * kFp, h * kFp);
  double t = 0.2 * kFp;
  cs.tol_sq = t * t;
  return cs;
}

static Op poly_op(std::initializer_list<double> xy, const BLMatrix2D& m = fixed_identity()) {
  Op op;
  op.kind = kOpPoly;
  op.m = m;
  const double* p = xy.begin();
  for (size_t i = 0; i + 1 < xy.size(); i += 2)
    op.pts.push_back(BLPoint(p[i], p[i + 1]));
  return op;
}

static Op path_op(const BLPath& path, const BLMatrix2D& m = fixed_identity()) {
  Op op;
  op.kind = kOpPath;
  op.m = m;
  op.path = path;
  return op;
}

static void rnd_path(const Case& cs, BLPath& p, uint32_t figures, uint32_t segments, uint32_t kinds) {
  p.clear();
  for (uint32_t f = 0; f < figures; f++) {
    BLPoint a = rnd_point(cs);
    p.move_to(a);
    uint32_t n = 1 + rnd_u(segments);
    for (uint32_t i = 0; i < n; i++) {
      uint32_t k = rnd_u(kinds);
      if (k == 0) {
        p.line_to(rnd_point(cs));
      }
      else if (k == 1) {
        BLPoint b = rnd_point(cs);
        p.quad_to(b, rnd_point(cs));
      }
      else if (k == 2) {
        BLPoint b = rnd_point(cs);
        BLPoint c = rnd_point(cs);
        p.cubic_to(b, c, rnd_point(cs));
      }
      else {
        BLPoint b = rnd_point(cs);
        p.conic_to(b, rnd_point(cs), 0.1 + rnd() * 3.0);
      }
    }
    if (rnd() < 0.5) p.close();
  }
}

static int g_id = 0;

static void emit(const Case& cs) { run_case(g_id++, cs); }

static void gen_fill() {
  // Hand-written edge cases.
  {
    const double W = 32, H = 32;
    // Rectangles: inside, crossing each border, outside each border/corner,
    // covering everything, sub-pixel, single pixel, slivers.
    const double rects[][4] = {
      {4, 4, 28, 28}, {-8, 4, 12, 28}, {20, 4, 40, 28}, {4, -8, 28, 12},
      {4, 20, 28, 40}, {-8, -8, 40, 40}, {-20, 4, -4, 28}, {36, 4, 50, 28},
      {4, -20, 28, -4}, {4, 36, 28, 50}, {-20, -20, -4, -4}, {36, 36, 50, 50},
      {-20, 36, -4, 50}, {36, -20, 50, -4}, {10.25, 10.25, 10.75, 10.75},
      {10, 10, 11, 11}, {3, 10, 29, 10.1}, {10, 3, 10.1, 29}, {0, 0, 32, 32},
      {0, 0, 0, 32}, {32, 0, 32, 32}, {0.5, 0.5, 31.5, 31.5}, {7.99, 0, 8.01, 32},
      {-1e6, -1e6, 1e6, 1e6}, {-1e9, 5, 1e9, 6}, {5, -1e9, 6, 1e9},
      {1e-3, 1e-3, 2e-3, 2e-3}, {15.999, 15.999, 16.001, 16.001},
    };
    for (const auto& r : rects) {
      for (uint32_t bh : {32u, 8u, 1u}) {
        Case cs = base_case(int(W), int(H), bh);
        cs.ops.push_back(poly_op({r[0], r[1], r[2], r[1], r[2], r[3], r[0], r[3]}));
        emit(cs);
      }
    }

    // Triangles, star (self-intersecting) with both fill rules, degenerate.
    for (uint32_t rule = 0; rule < 2; rule++) {
      Case cs = base_case(32, 32, 16, rule);
      cs.ops.push_back(poly_op({16, 2, 30, 28, 2, 28}));
      emit(cs);
      cs.ops.clear();
      cs.ops.push_back(poly_op({16, 1, 22, 30, 2, 11, 30, 11, 10, 30}));
      emit(cs);
      cs.ops.clear();
      cs.ops.push_back(poly_op({4, 4, 28, 4, 28, 28, 4, 28, 4, 4, 28, 4, 28, 28, 4, 28}));
      emit(cs);
      cs.ops.clear();
      cs.ops.push_back(poly_op({4, 4, 28, 28, 28, 4, 4, 28}));
      emit(cs);
    }
    {
      const std::initializer_list<double> degenerate[] = {
        {}, {5, 5}, {5, 5, 5, 5, 5, 5}, {1, 1, 20, 20, 10, 10},
        {1, 10, 30, 10, 15, 10}, {10, 1, 10, 30, 10, 15},
        {0, 0, 0, 32, 0, 16}, {32, 0, 32, 32, 32, 5},
        {0, 0, 32, 0, 32, 0}, {0, 32, 32, 32, 16, 32},
      };
      for (const auto& d : degenerate) {
        Case cs = base_case(32, 32, 8);
        cs.ops.push_back(poly_op(d));
        emit(cs);
      }
    }
    // NOTE: No NaN / infinite coordinates: the edge builder converts them
    // (or the NaNs its clipping computes from infinities) with
    // `Math::trunc_to_int()`, which is UB - INT_MIN on X86 (the band index
    // then goes out of bounds and upstream crashes), 0 on AArch64. The
    // rendering context rejects such geometry before building edges.
    {
      // Curves: circles (cubic/quad/conic), crossing clip borders, cusp,
      // loop, inflection, huge.
      const double cx[] = {16, 0, 32, 16, 16, -10, 42};
      const double cy[] = {16, 16, 16, 0, 32, -10, 42};
      const double rr[] = {12, 12, 12, 12, 12, 20, 20};
      for (int i = 0; i < 7; i++) {
        for (int k = 0; k < 3; k++) {
          BLPath p;
          if (k == 0) {
            p.add_circle(BLCircle(cx[i], cy[i], rr[i]));
          }
          else if (k == 1) {
            p.move_to(cx[i] - rr[i], cy[i]);
            p.quad_to(cx[i] - rr[i], cy[i] - rr[i], cx[i], cy[i] - rr[i]);
            p.quad_to(cx[i] + rr[i], cy[i] - rr[i], cx[i] + rr[i], cy[i]);
            p.quad_to(cx[i] + rr[i], cy[i] + rr[i], cx[i], cy[i] + rr[i]);
            p.quad_to(cx[i] - rr[i], cy[i] + rr[i], cx[i] - rr[i], cy[i]);
          }
          else {
            p.move_to(cx[i] - rr[i], cy[i]);
            p.conic_to(cx[i] - rr[i], cy[i] - rr[i], cx[i], cy[i] - rr[i], 0.7071067811865476);
            p.conic_to(cx[i] + rr[i], cy[i] - rr[i], cx[i] + rr[i], cy[i], 0.7071067811865476);
            p.conic_to(cx[i] + rr[i], cy[i] + rr[i], cx[i], cy[i] + rr[i], 0.7071067811865476);
            p.conic_to(cx[i] - rr[i], cy[i] + rr[i], cx[i] - rr[i], cy[i], 0.7071067811865476);
          }
          for (uint32_t bh : {16u, 4u}) {
            Case cs = base_case(32, 32, bh);
            cs.ops.push_back(path_op(p));
            emit(cs);
          }
        }
      }
      const double cubics[][8] = {
        {2, 30, 30, 2, 2, 2, 30, 30},     // Cusp-ish / self-intersecting.
        {2, 16, 40, -10, -10, -10, 30, 16}, // Loop.
        {2, 2, 30, 2, 2, 30, 30, 30},     // Inflection (S).
        {16, 16, 16, 16, 16, 16, 16, 16}, // Point.
        {2, 16, 12, 16, 22, 16, 30, 16},  // Horizontal.
        {16, 2, 16, 12, 16, 22, 16, 30},  // Vertical.
        {-50, 16, 16, -50, 82, 16, 16, 82},
        {-1e5, -1e5, 1e5, -1e5, 1e5, 1e5, -1e5, 1e5},
      };
      for (const auto& c : cubics) {
        BLPath p;
        p.move_to(c[0], c[1]);
        p.cubic_to(c[2], c[3], c[4], c[5], c[6], c[7]);
        for (uint32_t rule = 0; rule < 2; rule++) {
          Case cs = base_case(32, 32, 8, rule);
          cs.ops.push_back(path_op(p));
          emit(cs);
        }
      }
    }
    {
      // Multiple figures, open/closed, move-only, close-only.
      BLPath p;
      p.move_to(2, 2); p.line_to(14, 2); p.line_to(14, 14); p.close();
      p.move_to(18, 18); p.line_to(30, 18); p.line_to(30, 30);
      p.move_to(5, 25);
      p.move_to(20, 2); p.line_to(30, 12); p.close(); p.close();
      p.move_to(2, 20); p.quad_to(10, 30, 14, 20); p.cubic_to(10, 10, 5, 30, 2, 20);
      for (uint32_t rule = 0; rule < 2; rule++) {
        Case cs = base_case(32, 32, 4, rule);
        cs.ops.push_back(path_op(p));
        emit(cs);
      }
    }
    {
      // Curves from every region around the clip box (left/inside/right x
      // above/inside/below) to every other region - exercises all paths of
      // `flatten_unsafe_mono_curve()` (above y0 then before x0 / after x1 /
      // visible, clipped at both ends, ...). Each case is one path with a
      // closed figure per end region.
      const double rx[] = {2, 16, 30};
      const double ry[] = {2, 16, 30};
      for (uint32_t kind = 0; kind < 3; kind++) {
        for (int s = 0; s < 9; s++) {
          BLPath p;
          for (int e = 0; e < 9; e++) {
            if (e == s) continue;
            double x0 = rx[s % 3] + (s & 1) * 0.37, y0 = ry[s / 3] - (e & 1) * 0.61;
            double x1 = rx[e % 3] - (e & 2) * 0.29, y1 = ry[e / 3] + (s & 2) * 0.43;
            double mx = (x0 + x1) * 0.5, my = (y0 + y1) * 0.5;
            p.move_to(x0, y0);
            if (kind == 0)
              p.quad_to(mx + (y1 - y0) * 0.4, my - (x1 - x0) * 0.4, x1, y1);
            else if (kind == 1)
              p.cubic_to(x0 + (y1 - y0) * 0.5, y0 - (x1 - x0) * 0.2, x1 - (y1 - y0) * 0.3, y1 + (x1 - x0) * 0.6, x1, y1);
            else
              p.conic_to(mx - (y1 - y0) * 0.5, my + (x1 - x0) * 0.5, x1, y1, 2.0);
            p.close();
          }
          for (uint32_t rule = 0; rule < 2; rule++) {
            Case cs = base_case(32, 32, 4, rule);
            cs.clip.reset(9.5 * kFp, 8.25 * kFp, 23 * kFp, 23.75 * kFp);
            cs.ops.push_back(path_op(p));
            emit(cs);
          }
        }
      }
    }
    {
      // Sub-rect clip boxes (integral and fractional) around a shape.
      const double clips[][4] = {
        {8, 8, 24, 24}, {8.5, 8.25, 23.75, 23.5}, {0, 0, 16, 32}, {16, 0, 32, 32},
        {0, 10.5, 32, 11.5}, {10.5, 0, 11.5, 32}, {16, 16, 17, 17},
      };
      for (const auto& c : clips) {
        BLPath p;
        p.add_circle(BLCircle(16, 16, 14));
        p.move_to(2, 2); p.line_to(30, 8); p.line_to(6, 30); p.close();
        for (uint32_t rule = 0; rule < 2; rule++) {
          Case cs = base_case(32, 32, 8, rule);
          cs.clip.reset(c[0] * kFp, c[1] * kFp, c[2] * kFp, c[3] * kFp);
          cs.ops.push_back(path_op(p));
          emit(cs);
        }
      }
    }
    {
      // BLPointI polygons.
      Case cs = base_case(32, 32, 8);
      Op op;
      op.kind = kOpPolyI;
      op.m = fixed_identity();
      op.ptsi = {BLPointI(2, 3), BLPointI(29, 7), BLPointI(17, 30), BLPointI(-5, 12)};
      cs.ops.push_back(op);
      emit(cs);
    }
    {
      // Sequential fills with the same work data.
      Case cs = base_case(48, 40, 8, 1);
      cs.ops.push_back(poly_op({2, 2, 40, 5, 20, 38}));
      BLPath p;
      p.add_circle(BLCircle(24, 20, 15));
      cs.ops.push_back(path_op(p));
      cs.ops.push_back(poly_op({-5, 30, 60, 35, 60, 40}));
      emit(cs);
    }
  }

  // Large polygons (zigzags) that split edge vectors in small arena blocks.
  {
    const uint32_t ns[] = {2000, 5000, 1200, 3000};
    const int sizes[][2] = {{64, 64}, {200, 120}, {33, 300}, {500, 37}};
    for (int i = 0; i < 4; i++) {
      for (uint32_t blk : {1024u, 65536u}) {
        Case cs = base_case(sizes[i][0], sizes[i][1], i == 2 ? 2 : 16, uint32_t(i & 1));
        cs.blk = blk;
        Op op;
        op.kind = kOpZigzag;
        op.m = fixed_identity();
        op.zig_n = ns[i];
        op.zig_seed = 0x1234u + uint32_t(i);
        cs.ops.push_back(op);
        emit(cs);
      }
    }
    // Monotonic long edges (no direction changes) to overflow one vector.
    for (uint32_t blk : {1024u, 2048u}) {
      Case cs = base_case(100, 100, 32);
      cs.blk = blk;
      Op op;
      op.kind = kOpPoly;
      op.m = fixed_identity();
      for (int i = 0; i <= 400; i++) op.pts.push_back(BLPoint(10 + (i & 1) * 0.3 + i * 0.1, 1 + i * 0.24));
      for (int i = 0; i <= 400; i++) op.pts.push_back(BLPoint(90 - (i & 1) * 0.3 - i * 0.1, 97 - i * 0.24));
      cs.ops.push_back(op);
      emit(cs);
    }
  }

  // Random polygons.
  for (int i = 0; i < 160; i++) {
    Case cs;
    int w = 1 + int(rnd_u(i < 140 ? 160 : 700));
    int h = 1 + int(rnd_u(i < 140 ? 160 : 700));
    init_case(cs, w, h);
    uint32_t nops = rnd() < 0.85 ? 1 : 2;
    for (uint32_t k = 0; k < nops; k++) {
      Op op;
      op.m = rnd_transform(cs);
      uint32_t n = 3 + rnd_u(30);
      if (rnd() < 0.2) {
        op.kind = kOpPolyI;
        for (uint32_t j = 0; j < n; j++) {
          BLPoint p = rnd_point(cs);
          op.ptsi.push_back(BLPointI(int(floor(p.x)), int(floor(p.y))));
        }
      }
      else {
        op.kind = kOpPoly;
        for (uint32_t j = 0; j < n; j++) op.pts.push_back(rnd_point(cs));
      }
      cs.ops.push_back(op);
    }
    emit(cs);
  }

  // Random paths with curves.
  for (int i = 0; i < 170; i++) {
    Case cs;
    int w = 1 + int(rnd_u(i < 150 ? 160 : 600));
    int h = 1 + int(rnd_u(i < 150 ? 160 : 600));
    init_case(cs, w, h);
    Op op;
    op.kind = kOpPath;
    op.m = rnd_transform(cs);
    rnd_path(cs, op.path, 1 + rnd_u(3), 8, i < 40 ? 1 + uint32_t(i % 4) : 4);
    cs.ops.push_back(op);
    emit(cs);
  }

  // Strokes.
  for (int i = 0; i < 90; i++) {
    Case cs;
    int w = 1 + int(rnd_u(120));
    int h = 1 + int(rnd_u(120));
    init_case(cs, w, h);
    Op op;
    op.kind = kOpStroke;
    op.m = rnd_transform(cs);
    rnd_path(cs, op.path, 1 + rnd_u(2), 5, 4);
    op.start_cap = rnd_u(BL_STROKE_CAP_MAX_VALUE + 1);
    op.end_cap = rnd_u(BL_STROKE_CAP_MAX_VALUE + 1);
    op.join = rnd_u(BL_STROKE_JOIN_MAX_VALUE + 1);
    op.width = rnd() < 0.2 ? rnd() * 0.5 : 0.5 + rnd() * 12.0;
    op.miter = 1.0 + rnd() * 6.0;
    if (rnd() < 0.3) {
      op.approx.flatten_tolerance = 0.05 + rnd();
    }
    if (rnd() < 0.25) {
      op.order = BL_STROKE_TRANSFORM_ORDER_BEFORE;
      op.user_m = rotation(rnd(), w * 0.5, h * 0.5);
      op.meta_m = BLMatrix2D::make_scaling(kFp);
      op.m = BLMatrix2D::make_identity();
    }
    cs.ops.push_back(op);
    emit(cs);
  }
}

// Lines (AnalyticRasterizer driven directly)
// ==========================================

static void mix_state(Hash& h, const AnalyticRasterizer& r) {
  const int v[] = {r._ex0, r._ey0, r._ex1, r._ey1, r._fx0, r._fy0, r._fx1, r._fy1,
                   r._xErr, r._yErr, r._xDlt, r._yDlt, r._xRem, r._yRem, r._xLift, r._yLift,
                   r._dx, r._dy, r._savedFy1, int(r._flags)};
  for (int x : v) h.mix(uint64_t(int64_t(x)));
  h.mix(r._cellMinX);
  h.mix(r._cellMaxX);
}

static void gen_lines() {
  BLRandom rng(0x5EED1234ull);
  auto rd = [&]() { return rng.next_double(); };

  constexpr uint32_t kOptBO = AnalyticRasterizer::kOptionBandOffset;
  constexpr uint32_t kOptBM = AnalyticRasterizer::kOptionBandingMode;
  constexpr uint32_t kOptEasy = AnalyticRasterizer::kOptionEasyBitStride;
  constexpr uint32_t kOptMM = AnalyticRasterizer::kOptionRecordMinXMaxX;

  for (int id = 0; id < 3000; id++) {
    // Destination: up to 1000x400 (easy bit stride: up to 250 pixels).
    uint32_t opt_sel = uint32_t(rd() * 6.0);
    uint32_t options = 0;
    switch (opt_sel) {
      case 0: options = 0; break;
      case 1: options = kOptBO | kOptMM; break;
      case 2: options = kOptBO | kOptBM; break;
      case 3: options = kOptBO | kOptBM | kOptMM; break;
      case 4: options = kOptBO | kOptBM | kOptEasy | kOptMM; break;
      default: options = kOptBM | kOptMM; break;
    }
    bool easy = (options & kOptEasy) != 0;
    int w = 1 + int(rd() * (easy ? 248.0 : 600.0));
    int h = 1 + int(rd() * 200.0);
    uint32_t bh = 1u << uint32_t(rd() * 7.0);
    uint32_t sign = uint32_t(rd() * 2.0);

    int x0, y0, x1, y1;
    double kind = rd();
    if (kind < 0.1) {
      // Vertical.
      x0 = x1 = int(rd() * w * 256.0);
      y0 = int(rd() * h * 256.0);
      y1 = int(rd() * h * 256.0);
    }
    else if (kind < 0.25) {
      // Short (within a cell or two).
      x0 = int(rd() * (w - 1) * 256.0);
      y0 = int(rd() * (h - 1) * 256.0);
      x1 = x0 + int(rd() * 512.0) - 256;
      y1 = y0 + int(rd() * 512.0);
      if (x1 < 0) x1 = 0;
      if (x1 > w * 256) x1 = w * 256;
      if (y1 > h * 256) y1 = h * 256;
    }
    else if (kind < 0.4) {
      // Nearly horizontal.
      x0 = int(rd() * w * 256.0);
      x1 = int(rd() * w * 256.0);
      y0 = int(rd() * h * 256.0);
      y1 = y0 + 1 + int(rd() * 600.0);
      if (y1 > h * 256) y1 = h * 256;
    }
    else if (kind < 0.5) {
      // Cell aligned coordinates.
      x0 = int(rd() * w) * 256;
      x1 = int(rd() * w) * 256;
      y0 = int(rd() * h) * 256;
      y1 = int(rd() * h) * 256;
    }
    else {
      x0 = int(rd() * w * 256.0);
      y0 = int(rd() * h * 256.0);
      x1 = int(rd() * w * 256.0);
      y1 = int(rd() * h * 256.0);
    }
    if (y0 > y1) {
      BLInternal::swap(x0, x1);
      BLInternal::swap(y0, y1);
    }

    put_s("L");
    put_i(id);
    put_i(w);
    put_i(h);
    put_i(bh);
    put_i(options);
    put_i(sign);
    put_i(x0);
    put_i(y0);
    put_i(x1);
    put_i(y1);
    put_s("=");

    size_t required_width = IntOps::align_up(uint32_t(w) + 1u + BL_PIPE_PIXELS_PER_ONE_BIT, BL_PIPE_PIXELS_PER_ONE_BIT);
    size_t bit_stride = easy ? sizeof(BLBitWord) : IntOps::word_count_from_bit_count<BLBitWord>(required_width / BL_PIPE_PIXELS_PER_ONE_BIT) * sizeof(BLBitWord);
    size_t cell_stride = required_width * sizeof(uint32_t);
    uint32_t rows = uint32_t(h) + 1;

    std::vector<BLBitWord> bits(rows * bit_stride / sizeof(BLBitWord), 0);
    std::vector<uint32_t> cells(rows * cell_stride / 4, 0);

    AnalyticRasterizer ras;
    bool banding = (options & kOptBM) != 0;
    uint32_t band_y0 = uint32_t(y0 >> 8);
    if (!banding)
      band_y0 = (options & kOptBO) ? band_y0 : 0;
    ras.init(bits.data(), bit_stride, cells.data(), cell_stride, band_y0, banding ? bh : rows);
    ras.set_sign_mask_from_bit(sign);
    if (banding)
      ras._band_end = bl_min(band_y0 + bh - 1, uint32_t((y1 - 1) >> 8));

    bool prepared = ras.prepare(EdgePoint<int>{x0, y0}, EdgePoint<int>{x1, y1});
    put_i(prepared);
    if (prepared) {
      // Every band: the state, the bounds and the cells and bits of the
      // band's rows (relative to the band with kOptionBandOffset) go to a
      // running hash; the rows are cleared after each band.
      Hash h;
      uint32_t bands = 0;
      for (;;) {
        bool done = false;
        switch (options) {
          case 0: done = ras.template rasterize<0>(); break;
          case kOptBO | kOptMM: done = ras.template rasterize<kOptBO | kOptMM>(); break;
          case kOptBO | kOptBM: done = ras.template rasterize<kOptBO | kOptBM>(); break;
          case kOptBO | kOptBM | kOptMM: done = ras.template rasterize<kOptBO | kOptBM | kOptMM>(); break;
          case kOptBO | kOptBM | kOptEasy | kOptMM: done = ras.template rasterize<kOptBO | kOptBM | kOptEasy | kOptMM>(); break;
          default: done = ras.template rasterize<kOptBM | kOptMM>(); break;
        }
        bands++;
        uint32_t row0 = 0;
        uint32_t nrows = rows;
        if (banding) {
          row0 = (options & kOptBO) ? 0u : ras._band_offset;
          nrows = bl_min(bh, rows - row0);
        }
        BLBitWord* brow = PtrOps::offset(bits.data(), row0 * bit_stride);
        uint32_t* crow = PtrOps::offset(cells.data(), row0 * cell_stride);
        h.mix(done);
        mix_state(h, ras);
        h.mix(hash_cells_and_bits(brow, bit_stride, crow, cell_stride, nrows));
        memset(brow, 0, nrows * bit_stride);
        memset(crow, 0, nrows * cell_stride);
        if (done || !banding)
          break;

        uint32_t band_y1 = ras._band_offset + bh;
        ras._band_offset = band_y1;
        ras._band_end = bl_min(band_y1 + bh - 1, uint32_t((y1 - 1) >> 8));
        ras.reset_bounds();
      }
      put_i(bands);
      put_h(h.h);
    }
    end_line(false);
  }
}

// Misc
// ====

static void gen_misc() {
  put_s("sizes");
  put_i(sizeof(EdgeVector<int>));
  put_i(sizeof(EdgePoint<int>));
  put_i(EdgeVector<int>::min_size_of());
  put_i(sizeof(AnalyticState));
  put_i(sizeof(AnalyticActiveEdge<int>));
  put_i(sizeof(EdgeList<int>));
  put_i(sizeof(BLBitWord));
  end_line(false);

  // Arena layout: ptr offset from the block data and remaining size after
  // ensure / alloc sequences.
  for (size_t blk : {size_t(1024), size_t(2048), size_t(65536)}) {
    ArenaAllocator a(blk, 8);
    put_s("arena");
    put_i((long long)blk);
    for (int i = 0; i < 6; i++) {
      size_t sz = (i == 3) ? blk * 4 : 32;
      if (i == 1) {
        if (a.ensure(32) != BL_SUCCESS) abort();
      }
      else {
        void* p = a.alloc(sz);
        (void)p;
      }
      put_i((long long)(a.ptr() - a._block->data()));
      put_i((long long)a.remaining_size());
      put_i((long long)a._block_count);
    }
    a.clear();
    put_i((long long)(a.ptr() - a._block->data()));
    put_i((long long)a.remaining_size());
    end_line(false);
  }
}

int main(int argc, char** argv) {
  bl_runtime_init();
  if (argc < 2) {
    fprintf(stderr, "usage: raster_dump <fill|lines|misc>\n");
    return 1;
  }
  if (strcmp(argv[1], "fill") == 0)
    gen_fill();
  else if (strcmp(argv[1], "lines") == 0)
    gen_lines();
  else if (strcmp(argv[1], "misc") == 0)
    gen_misc();
  else
    return 1;
  return 0;
}
