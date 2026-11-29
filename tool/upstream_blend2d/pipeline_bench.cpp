// Throughput of upstream's reference pipeline (PipeStaticRuntime) for the
// workloads of tool/bench_blend2d_pipeline.dart (megapixels per second).
// Built by tool/upstream_blend2d/build.sh like the dump programs.

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/gradient_p.h>
#include <blend2d/core/runtime.h>
#include <blend2d/pipeline/pipedefs_p.h>
#include <blend2d/pipeline/piperuntime_p.h>
#include <blend2d/pipeline/reference/fixedpiperuntime_p.h>
#include <blend2d/pixelops/funcs_p.h>

#include <chrono>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

using namespace bl;
using namespace bl::Pipeline;

static const int W = 512;
static const int H = 512;

static uint32_t dst[W * H];
static uint32_t src[64 * 64];
static uint32_t lut[256];
static BLBitWord bits[H * 4];
static uint32_t cells[H * (W + 8)];

static double now() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

int main() {
  // Nothing else references runtime.cpp, so its automatic initializer may
  // not be linked from the static library.
  bl_runtime_init();
  PipeRuntime* rt = &PipeStaticRuntime::_global;
  ContextData ctx {};
  ctx.dst.pixel_data = dst;
  ctx.dst.stride = W * 4;
  ctx.dst.size.reset(W, H);
  ctx.dst.format = BL_FORMAT_PRGB32;

  uint32_t s = 1;
  for (int i = 0; i < W * H; i++) { s = s * 1664525u + 1013904223u; dst[i] = s; }
  for (int i = 0; i < 64 * 64; i++) { s = s * 1664525u + 1013904223u; src[i] = s | 0xFF000000u; }

  BLGradientStop stops[2] = {BLGradientStop(0.0, BLRgba32(0xFF102030u)), BLGradientStop(1.0, BLRgba32(0x80F0A050u))};
  PixelOps::Interpolation::interpolate_prgb32(lut, 256, stops, 2);

  const char* names[] = {"solid-copy", "solid-over", "solid-over-a128", "pattern-aligned", "pattern-affine-bi", "linear", "radial", "analytic-solid"};

  for (int w = 0; w < 8; w++) {
    FetchData fd;
    memset(&fd, 0, sizeof(fd));
    Signature sig{};
    uint32_t comp_op = BL_COMP_OP_SRC_OVER;
    uint32_t alpha = 255;
    uint32_t src_fmt = 0;
    FillType fill_type = FillType::kBoxA;

    if (w <= 2) {
      fd.solid.prgb32 = 0x80402010u;
      if (w == 0) comp_op = BL_COMP_OP_SRC_COPY;
      if (w == 2) alpha = 128;
    }
    else if (w <= 4) {
      FetchUtils::init_image_source(fd.pattern, reinterpret_cast<uint8_t*>(src), 64 * 4, 64, 64);
      src_fmt = BL_FORMAT_PRGB32;
      if (w == 3) {
        sig = FetchUtils::init_pattern_ax_ay(fd.pattern, BL_EXTEND_MODE_REPEAT, 3, 5);
      }
      else {
        BLMatrix2D m(0.9, 0.3, -0.3, 0.9, 10.0, 20.0);
        sig = FetchUtils::init_pattern_affine(fd.pattern, BL_EXTEND_MODE_REFLECT, BL_PATTERN_QUALITY_BILINEAR, 4, m);
      }
    }
    else if (w <= 6) {
      double values[6] = {10.0, 20.0, 400.0, 300.0, 0.0, 0.0};
      if (w == 6) { values[0] = 256; values[1] = 256; values[2] = 200; values[3] = 220; values[4] = 300; values[5] = 0; }
      BLMatrix2D m(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);
      sig = FetchUtils::init_gradient(fd.gradient, BLGradientType(w - 5), BL_EXTEND_MODE_PAD, BL_GRADIENT_QUALITY_NEAREST, values, lut, 256, m);
    }
    else {
      fd.solid.prgb32 = 0x80402010u;
      fill_type = FillType::kAnalytic;
    }

    sig.add_dst_format(FormatExt::kPRGB32);
    sig.add_src_format(FormatExt(src_fmt));
    sig.add_comp_op(CompOpExt(comp_op));
    sig.add_fill_type(fill_type);

    DispatchData dd {};
    if (rt->_funcs.get(rt, sig.value, &dd, nullptr) != BL_SUCCESS) {
      printf("%s: NI\n", names[w]);
      continue;
    }

    FillData fill;
    memset(&fill, 0, sizeof(fill));
    int iters = 0;
    double t0 = now();
    double t1 = t0;
    while (t1 - t0 < 0.5) {
      if (fill_type == FillType::kBoxA) {
        fill.init_box_a_8bpc(alpha, 0, 0, W, H);
      }
      else {
        // A full-width span per row: one cell pair at each end (the
        // compositor clears them, so set them again).
        for (int y = 0; y < H; y++) {
          for (int i = 0; i < 2; i++) bits[y * 4 + i] = ~BLBitWord(0);
          uint32_t* row = cells + y * (W + 8);
          row[3] = 128u << 9;
          row[W - 3] = uint32_t(-int32_t(128u << 9));
        }
        fill.init_analytic(alpha, BL_FILL_RULE_NON_ZERO, bits, 4 * sizeof(BLBitWord), cells, (W + 8) * 4);
        fill.analytic.box.reset(0, 0, W, H);
      }
      dd.fill_func(&ctx, &fill, &fd);
      iters++;
      t1 = now();
    }
    printf("%-18s %8.1f Mpix/s\n", names[w], double(iters) * W * H / (t1 - t0) / 1e6);
    fflush(stdout);
  }
  return 0;
}
