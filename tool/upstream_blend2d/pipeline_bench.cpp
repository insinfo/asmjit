// Throughput of upstream's reference pipeline (PipeStaticRuntime) for the
// workloads of tool/bench_blend2d_pipeline.dart (megapixels per second).
// Built by tool/upstream_blend2d/build.sh like the dump programs.
//
// Each line prints the best of 10 rounds and the FNV-1a hash of the
// destination after one fill of the initial image (compare with the port).

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/gradient_p.h>
#include <blend2d/core/runtime.h>
#include <blend2d/pipeline/pipedefs_p.h>
#include <blend2d/pipeline/piperuntime_p.h>
#include <blend2d/pipeline/reference/fixedpiperuntime_p.h>
#include <blend2d/pipeline/jit/pipegenruntime_p.h>
#include <blend2d/pixelops/funcs_p.h>

#include <chrono>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

using namespace bl;
using namespace bl::Pipeline;

static const int W = 512;
static const int H = 512;

static uint32_t init[W * H];
static uint32_t dst[W * H];
static uint32_t src[64 * 64];
static uint32_t lut[256];
static uint64_t lut64[256];
static BLBitWord bits[H * 4];
static uint32_t cells[H * (W + 8)];

static uint32_t fnv1a(const uint8_t* p, size_t n) {
  uint32_t h = 0x811C9DC5u;
  for (size_t i = 0; i < n; i++) { h ^= p[i]; h *= 0x01000193u; }
  return h;
}

static double now() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

int main(int argc, char** argv) {
  // `pipeline_bench jit`: upstream's JIT pipelines (host CPU features).
  bool jit = argc >= 2 && strcmp(argv[1], "jit") == 0;
  // Nothing else references runtime.cpp, so its automatic initializer may
  // not be linked from the static library.
  bl_runtime_init();
  PipeRuntime* rt = &PipeStaticRuntime::_global;
  if (jit)
    rt = &JIT::PipeDynamicRuntime::_global();
  PipeLookupCache cache {};
  cache.reset();
  ContextData ctx {};
  ctx.dst.pixel_data = dst;
  ctx.dst.stride = W * 4;
  ctx.dst.size.reset(W, H);
  ctx.dst.format = BL_FORMAT_PRGB32;

  uint32_t s = 1;
  for (int i = 0; i < W * H; i++) { s = s * 1664525u + 1013904223u; init[i] = s; }
  memcpy(dst, init, sizeof(dst));
  for (int i = 0; i < 64 * 64; i++) { s = s * 1664525u + 1013904223u; src[i] = s | 0xFF000000u; }

  BLGradientStop stops[2] = {BLGradientStop(0.0, BLRgba32(0xFF102030u)), BLGradientStop(1.0, BLRgba32(0x80F0A050u))};
  PixelOps::Interpolation::interpolate_prgb32(lut, 256, stops, 2);
  PixelOps::Interpolation::interpolate_prgb64(lut64, 256, stops, 2);

  const char* names[] = {"solid-copy", "solid-over", "solid-over-a128", "pattern-aligned", "pattern-fxfy-bi",
                         "pattern-affine-nn", "pattern-affine-bi", "linear", "radial", "conic", "linear-dither",
                         "analytic-solid"};
  const int count = int(sizeof(names) / sizeof(names[0]));

  for (int k = 0; k < count; k++) {
    const char* name = names[k];
    FetchData fd;
    memset(&fd, 0, sizeof(fd));
    Signature sig{};
    uint32_t comp_op = BL_COMP_OP_SRC_OVER;
    uint32_t alpha = 255;
    uint32_t src_fmt = 0;
    FillType fill_type = FillType::kBoxA;

    if (strncmp(name, "solid", 5) == 0) {
      fd.solid.prgb32 = 0x80402010u;
      if (strcmp(name, "solid-copy") == 0) comp_op = BL_COMP_OP_SRC_COPY;
      if (strcmp(name, "solid-over-a128") == 0) alpha = 128;
    }
    else if (strncmp(name, "pattern", 7) == 0) {
      FetchUtils::init_image_source(fd.pattern, reinterpret_cast<uint8_t*>(src), 64 * 4, 64, 64);
      src_fmt = BL_FORMAT_PRGB32;
      if (strcmp(name, "pattern-aligned") == 0) {
        sig = FetchUtils::init_pattern_ax_ay(fd.pattern, BL_EXTEND_MODE_REPEAT, 3, 5);
      }
      else if (strcmp(name, "pattern-fxfy-bi") == 0) {
        sig = FetchUtils::init_pattern_fx_fy(fd.pattern, BL_EXTEND_MODE_REPEAT, BL_PATTERN_QUALITY_BILINEAR, 4,
                                             3 * 256 + 77, 5 * 256 + 130);
      }
      else {
        BLMatrix2D m(0.9, 0.3, -0.3, 0.9, 10.0, 20.0);
        BLPatternQuality q = strcmp(name, "pattern-affine-nn") == 0 ? BL_PATTERN_QUALITY_NEAREST : BL_PATTERN_QUALITY_BILINEAR;
        sig = FetchUtils::init_pattern_affine(fd.pattern, BL_EXTEND_MODE_REFLECT, q, 4, m);
      }
    }
    else if (strcmp(name, "analytic-solid") != 0) {
      int type = strcmp(name, "radial") == 0 ? 1 : strcmp(name, "conic") == 0 ? 2 : 0;
      double values[3][6] = {
        {10.0, 20.0, 400.0, 300.0, 0.0, 0.0},
        {256.0, 256.0, 200.0, 220.0, 300.0, 0.0},
        {256.0, 256.0, 0.5, 1.0, 0.0, 0.0}
      };
      BLMatrix2D m(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);
      // Dithering reads a 64-bit LUT.
      bool dither = strcmp(name, "linear-dither") == 0;
      BLGradientQuality q = dither ? BL_GRADIENT_QUALITY_DITHER : BL_GRADIENT_QUALITY_NEAREST;
      void* table = dither ? static_cast<void*>(lut64) : static_cast<void*>(lut);
      sig = FetchUtils::init_gradient(fd.gradient, BLGradientType(type), BL_EXTEND_MODE_PAD, q, values[type], table, 256, m);
    }
    else {
      fd.solid.prgb32 = 0x80402010u;
      fill_type = FillType::kAnalytic;
    }

    sig.add_dst_format(FormatExt::kPRGB32);
    if (jit && src_fmt == 0)
      src_fmt = BL_FORMAT_PRGB32;
    sig.add_src_format(FormatExt(src_fmt));
    sig.add_comp_op(CompOpExt(comp_op));
    sig.add_fill_type(fill_type);

    DispatchData dd {};
    if (rt->_funcs.get(rt, sig.value, &dd, &cache) != BL_SUCCESS) {
      printf("%s: NI\n", name);
      continue;
    }

    FillData fill;
    memset(&fill, 0, sizeof(fill));
    auto run = [&]() {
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
    };

    memcpy(dst, init, sizeof(dst));
    run();
    uint32_t hash = fnv1a(reinterpret_cast<const uint8_t*>(dst), sizeof(dst));

    int iters = 0;
    double t0 = now();
    while (now() - t0 < 0.2) {
      run();
      iters++;
    }
    int round_iters = iters / 4 + 1;
    double best = 0.0;
    for (int round = 0; round < 10; round++) {
      t0 = now();
      for (int i = 0; i < round_iters; i++) run();
      double mpix = double(round_iters) * W * H / (now() - t0) / 1e6;
      if (mpix > best) best = mpix;
    }
    printf("%-18s %8.1f Mpix/s (hash %08X)\n", name, best, hash);
    fflush(stdout);
  }
  return 0;
}
