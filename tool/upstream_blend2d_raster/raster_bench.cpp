// Throughput of upstream Blend2D's analytic rasterization (EdgeBuilder +
// CommandProcSync::fill_analytic() + the reference pipeline's
// FillAnalytic_Base::fill_func() computing an A8 coverage mask) on the
// workloads of tool/bench_blend2d_raster.dart, to compare the Dart port with
// upstream on the same machine (built by build.sh with -O2).
//
//   raster_bench

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/matrix_p.h>
#include <blend2d/core/path_p.h>
#include <blend2d/core/pathstroke_p.h>
#include <blend2d/pipeline/reference/fillgeneric_p.h>
#include <blend2d/raster/analyticrasterizer_p.h>
#include <blend2d/raster/edgebuilder_p.h>
#include <blend2d/raster/rastercontextops_p.h>
#include <blend2d/raster/rendercommandprocsync_p.h>
#include <blend2d/raster/workdata_p.h>

#include <chrono>
#include <stdio.h>
#include <string.h>
#include <vector>

using namespace bl;
using namespace bl::RasterEngine;

struct MaskCompOp {
  enum : uint32_t { kDstBPP = 1 };
  BL_INLINE void spanInitY(Pipeline::ContextData*, const void*, uint32_t) noexcept {}
  BL_INLINE void spanStartX(uint32_t) noexcept {}
  BL_INLINE void spanAdvanceX(uint32_t, uint32_t) noexcept {}
  BL_INLINE void spanEndX(uint32_t) noexcept {}
  BL_INLINE void advance_y() noexcept {}
  BL_INLINE uint8_t* composite_pixel_masked(uint8_t* dst, uint32_t msk) noexcept { *dst = uint8_t(msk); return dst + 1; }
  BL_INLINE uint8_t* compositeCSpan(uint8_t* dst, size_t n, uint32_t msk) noexcept { memset(dst, int(msk), n); return dst + n; }
};

static void BL_CDECL mask_fill_func(Pipeline::ContextData* ctx_data, const void* fill_data, const void* fetch_data) noexcept {
  Pipeline::Reference::FillAnalytic_Base<MaskCompOp>::fill_func(ctx_data, fill_data, fetch_data);
}

// The LCG of tool/bench_blend2d_raster.dart.
struct Lcg {
  uint32_t s;
  double next() {
    s = s * 1664525u + 1013904223u;
    return double(s >> 8) / 16777216.0;
  }
};

static size_t calculate_zeroed_memory_size(uint32_t width, uint32_t height) noexcept {
  size_t aligned_width = IntOps::align_up(size_t(width) + 1u + BL_PIPE_PIXELS_PER_ONE_BIT, 16);
  size_t bit_stride = IntOps::word_count_from_bit_count<BLBitWord>(aligned_width / BL_PIPE_PIXELS_PER_ONE_BIT) * sizeof(BLBitWord);
  size_t cell_stride = aligned_width * sizeof(uint32_t);
  size_t minimum_size = bit_stride * size_t(height) + cell_stride * size_t(height);
  return IntOps::align_up(minimum_size + sizeof(BLBitWord) * 16, BL_CACHE_LINE_SIZE);
}

struct Bench {
  int w, h;
  uint32_t bh = 64;
  WorkData work_data {nullptr, nullptr};
  std::vector<uint8_t> mask;
  Pipeline::DispatchData dispatch_data;
  BLMatrix2D m = BLMatrix2D::make_scaling(256.0);

  Bench(int w_, int h_) : w(w_), h(h_), mask(size_t(w_) * size_t(h_)) {
    BLImageData dst {};
    dst.pixel_data = mask.data();
    dst.stride = w;
    dst.size.reset(w, h);
    dst.format = BL_FORMAT_A8;
    work_data.init_context_data(dst, BLPointI(0, 0));
    work_data.init_band_data(bh, (uint32_t(h) + bh - 1) / bh, 0);
    if (work_data.zero_buffer.ensure(calculate_zeroed_memory_size(uint32_t(w), bh)) != BL_SUCCESS) abort();
    work_data.edge_builder.set_clip_box(BLBox(0, 0, w * 256.0, h * 256.0));
    double t = 0.2 * 256.0;
    work_data.edge_builder.set_flatten_tolerance_sq(t * t);
    dispatch_data.init(mask_fill_func, nullptr);
  }

  void fill(bool do_fill) {
    EdgeStorage<int>& es = work_data.edge_storage;
    if (!do_fill) {
      // Drop the edges (like fill_analytic() does) without rasterizing.
      es.clear();
      work_data.work_zone.clear();
      return;
    }
    if (es.is_empty() || es.bounding_box().y0 >= es.bounding_box().y1) return;
    CommandProcSync::fill_analytic(work_data, dispatch_data, 255, &es, BL_FILL_RULE_NON_ZERO, nullptr);
    // Sync mode never resets the bounding box; keep runs independent.
    es.reset_bounding_box();
  }
};

static double now() {
  using namespace std::chrono;
  return duration<double>(steady_clock::now().time_since_epoch()).count();
}

static void make_poly(Lcg& r, int n, double w, double h, std::vector<BLPoint>& out) {
  out.clear();
  for (int i = 0; i < n; i++) {
    double x = r.next() * w;
    double y = r.next() * h;
    out.push_back(BLPoint(x, y));
  }
}

static void make_circles(Lcg& r, int n, double w, double h, BLPath& p) {
  p.clear();
  for (int i = 0; i < n; i++) {
    double cx = r.next() * w;
    double cy = r.next() * h;
    double rr = 4.0 + r.next() * 76.0;
    p.add_circle(BLCircle(cx, cy, rr));
  }
}

static void make_glyphs(Lcg& r, int n, double w, double h, BLPath& p) {
  p.clear();
  for (int i = 0; i < n; i++) {
    double x = r.next() * (w - 8.0);
    double y = r.next() * (h - 8.0);
    p.move_to(x, y + 8.0);
    p.quad_to(x + 1.0, y, x + 4.0, y + 0.5);
    p.quad_to(x + 8.0, y + 1.0, x + 7.0, y + 8.0);
    p.line_to(x + 5.5, y + 8.0);
    p.quad_to(x + 5.0, y + 2.5, x + 3.5, y + 2.5);
    p.quad_to(x + 2.0, y + 2.5, x + 1.5, y + 8.0);
    p.close();
  }
}

static void run(const char* name, int iterations, int w, int h, int kind) {
  // Passes: edges only, edges + rasterization + coverage mask.
  for (int pass = 0; pass < 2; pass++) {
    bool do_fill = pass == 1;
    Bench b(w, h);
    Lcg r {0x12345678u};
    std::vector<BLPoint> pts;
    BLPath path;
    BLPath a, bp, c;
    double t0 = now();
    for (int it = 0; it < iterations; it++) {
      BLResult res = BL_SUCCESS;
      switch (kind) {
        case 0:
          make_poly(r, 32, w, h, pts);
          res = add_filled_polygon_edges(&b.work_data, pts.data(), pts.size(), b.m, BL_TRANSFORM_TYPE_SCALE);
          break;
        case 1:
          make_circles(r, 20, w, h, path);
          res = add_filled_path_edges(&b.work_data, path.view(), b.m, BL_TRANSFORM_TYPE_SCALE);
          break;
        case 2:
          make_poly(r, 5000, w, h, pts);
          res = add_filled_polygon_edges(&b.work_data, pts.data(), pts.size(), b.m, BL_TRANSFORM_TYPE_SCALE);
          break;
        case 3:
          make_glyphs(r, 500, w, h, path);
          res = add_filled_path_edges(&b.work_data, path.view(), b.m, BL_TRANSFORM_TYPE_SCALE);
          break;
        default: {
          make_circles(r, 10, w, h, path);
          BLStrokeOptions so;
          so.width = 3.0;
          StrokeSink sink;
          BLMatrix2D tm = b.m;
          sink.edge_builder = &b.work_data.edge_builder;
          sink.transform = &tm;
          sink.transform_type = BL_TRANSFORM_TYPE_SCALE;
          a.clear();
          b.work_data.edge_builder.begin();
          res = PathInternal::stroke_path(path.view(), so, bl_default_approximation_options, a, bp, c, stroke_geometry_sink, &sink);
          if (res == BL_SUCCESS) res = b.work_data.edge_builder.done();
          break;
        }
      }
      if (res != BL_SUCCESS) abort();
      b.fill(do_fill);
    }
    double t = now() - t0;
    size_t sum = 0;
    for (uint8_t v : b.mask) sum += v;
    printf("%-8s %-5s %5d x %3dx%-3d: %8.2f ms (%7.1f us/iter) [mask sum %zu]\n",
           name, do_fill ? "fill" : "edges", iterations, w, h, t * 1e3, t * 1e6 / iterations, sum);
  }
}

int main() {
  bl_runtime_init();
  run("poly32", 4000, 512, 512, 0);
  run("circles", 1000, 512, 512, 1);
  run("zigzag", 100, 512, 512, 2);
  run("glyphs", 400, 512, 512, 3);
  run("stroke", 1000, 512, 512, 4);
  return 0;
}
