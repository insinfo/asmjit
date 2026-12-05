// Records what upstream's reference pipeline (PipeStaticRuntime, the
// pipeline Blend2D uses without JIT) does to random destinations
// (test/data/blend2d_pipeline.txt, compared by
// test/blend2d/pipeline_upstream_test.dart).
//
// Each case `k` draws everything from `Lcg(1000 + k)` (the Dart test uses
// the same generator): destination format (PRGB32, XRGB32, A8), size and
// random pixels, composition operator (SrcOver, SrcCopy), fill type (BoxA,
// Mask built by FillData::init_box_u_8bpc_24x8(), Analytic with random
// cells and bits), fetch type (solid, patterns of PRGB32/XRGB32/A8 images
// through init_pattern_ax_ay / fx_fy / affine with every extend mode and
// quality, linear/radial/conic gradients with every extend mode and
// quality), global alpha and pixel origin. The line repeats the drawn
// parameters and ends with the FNV-1a hash of the destination bytes after
// the fill (and of the cells and bits for analytic fills, which the fill
// must clear). Conic gradients are not used (their setup calls libm).
//
// `pipeline_dump jit <profile>` runs the same cases with upstream's JIT
// pipelines (an isolated PipeDynamicRuntime with the CPU features of
// <profile>: sse2, sse41 on x86_64 builds, a64 on arm64 builds; no CpuHints)
// instead (test/data/blend2d_pipeline_jit_<profile>.txt, compared by
// test/blend2d/jit/jit_execution_test.dart). The pixels are made valid for
// their format after they are drawn (premultiplied PRGB32, opaque XRGB32),
// solid and gradient fills get a PRGB32 source format (as the rendering
// context does; the JIT compiler rejects kNone) and A8 destinations with
// XRGB32 pattern sources are skipped (the rendering context simplifies them
// to a solid fill, the JIT generator doesn't support them).
//
// The bit-buffer is written in `PrivateBitWordOps` order, which is LSB first
// on X86 and MSB first elsewhere upstream; the port (and its rasterizer) use
// the LSB order on every host, so the Dart test sets the same bits LSB first
// and the results are the same.

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/gradient_p.h>
#include <blend2d/core/rgba_p.h>
#include <blend2d/pipeline/pipedefs_p.h>
#include <blend2d/pipeline/piperuntime_p.h>
#include <blend2d/pipeline/reference/fixedpiperuntime_p.h>
#include <blend2d/pipeline/jit/pipegenruntime_p.h>
#include <blend2d/pixelops/funcs_p.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <string>
#include <vector>

using namespace bl;
using namespace bl::Pipeline;

static std::string g_line;

static void put_s(const char* s) {
  if (!g_line.empty()) g_line += ' ';
  g_line += s;
}

static void put_i(long long v) { char b[32]; snprintf(b, sizeof(b), "%lld", v); put_s(b); }
static void put_x32(uint32_t v) { char b[16]; snprintf(b, sizeof(b), "%08X", v); put_s(b); }

struct Lcg {
  uint32_t s;
  explicit Lcg(uint32_t seed) : s(seed) {}
  uint32_t next() { s = s * 1664525u + 1013904223u; return s; }
  uint32_t below(uint32_t n) { return uint32_t((uint64_t(next()) * n) >> 32); }
  double unit() { return double(next() >> 8) / 16777216.0; }
  double range(double a, double b) { return a + (b - a) * unit(); }
};

static uint32_t fnv_bytes(const uint8_t* p, size_t n) {
  uint32_t h = 2166136261u;
  for (size_t i = 0; i < n; i++)
    h = (h ^ p[i]) * 16777619u;
  return h;
}

static void gen_matrix(Lcg& r, BLMatrix2D& m) {
  uint32_t kind = r.below(5);
  if (kind == 0) {
    double tx = r.range(-20.0, 20.0);
    double ty = r.range(-20.0, 20.0);
    m.reset(1.0, 0.0, 0.0, 1.0, tx, ty);
  }
  else if (kind == 1) {
    double sx = r.range(-3.0, 3.0);
    double sy = r.range(-3.0, 3.0);
    double tx = r.range(-20.0, 20.0);
    double ty = r.range(-20.0, 20.0);
    m.reset(sx, 0.0, 0.0, sy, tx, ty);
  }
  else {
    double v[6];
    v[0] = r.range(-2.0, 2.0);
    v[1] = r.range(-1.5, 1.5);
    v[2] = r.range(-1.5, 1.5);
    v[3] = r.range(-2.0, 2.0);
    v[4] = r.range(-30.0, 30.0);
    v[5] = r.range(-30.0, 30.0);
    m.reset(v[0], v[1], v[2], v[3], v[4], v[5]);
  }
}

static void make_valid_pixels(uint8_t* p, uint32_t format, uint32_t w, uint32_t h, intptr_t stride) {
  if (format == BL_FORMAT_A8)
    return;
  for (uint32_t y = 0; y < h; y++) {
    for (uint32_t x = 0; x < w; x++) {
      uint8_t* px = p + intptr_t(y) * stride + x * 4;
      if (format == BL_FORMAT_XRGB32) {
        px[3] = 0xFF;
      }
      else {
        for (uint32_t c = 0; c < 3; c++)
          if (px[c] > px[3])
            px[c] = px[3];
      }
    }
  }
}

static void add_profile(asmjit::CpuFeatures& f, const char* profile) {
#if BL_TARGET_ARCH_X86
  using X = asmjit::CpuFeatures::X86;
  if (strcmp(profile, "sse2") == 0) {
    f.add(X::kSSE, X::kSSE2);
    return;
  }
  if (strcmp(profile, "sse41") == 0) {
    f.add(X::kSSE, X::kSSE2, X::kSSE3, X::kSSSE3, X::kSSE4_1);
    return;
  }
#else
  if (strcmp(profile, "a64") == 0) {
    f.add(asmjit::CpuFeatures::ARM::kARMv8a, asmjit::CpuFeatures::ARM::kASIMD, asmjit::CpuFeatures::ARM::kFP);
    return;
  }
#endif
  fprintf(stderr, "unknown profile %s\n", profile);
  exit(1);
}

static const BLFormat kFormats[3] = {BL_FORMAT_PRGB32, BL_FORMAT_XRGB32, BL_FORMAT_A8};

int main(int argc, char** argv) {
  PipeRuntime* rt = &PipeStaticRuntime::_global;
  // `jitref`: the inputs of the JIT mode rendered by the reference pipeline.
  bool jit_ref = argc >= 2 && strcmp(argv[1], "jitref") == 0;
  bool jit = jit_ref || (argc >= 3 && strcmp(argv[1], "jit") == 0);
  static JIT::PipeDynamicRuntime* jit_rt;
  if (jit && !jit_ref) {
    jit_rt = new JIT::PipeDynamicRuntime(PipeRuntimeFlags::kIsolated);
    jit_rt->_cpu_features.reset();
    add_profile(jit_rt->_cpu_features, argv[2]);
    jit_rt->_cpu_hints = asmjit::CpuHints::kNone;
    rt = jit_rt;
  }

  static uint8_t dst[320 * 16 * 4];
  static uint8_t src[16 * 16 * 4];
  static uint32_t lut[2048];
  static BLBitWord bits[16 * 8];
  static uint32_t cells[16 * 320];

  // The JIT mode adds 600 cases (3000..3599) with wider destinations (up to
  // 300 pixels) and analytic boxes that don't start at zero.
  uint32_t case_count = jit ? 3600u : 3000u;
  for (uint32_t k = 0; k < case_count; k++) {
    bool wide = k >= 3000;
    Lcg r(1000 + k);
    g_line.clear();

    uint32_t dst_fmt = kFormats[r.below(3)];
    uint32_t comp_op = r.below(2) ? BL_COMP_OP_SRC_OVER : BL_COMP_OP_SRC_COPY;
    uint32_t fill_type = 1 + r.below(3);
    uint32_t w = 1 + r.below(wide ? 300 : 40);
    uint32_t h = 1 + r.below(10);
    uint32_t dst_bpp = dst_fmt == BL_FORMAT_A8 ? 1 : 4;
    intptr_t dst_stride = intptr_t(w * dst_bpp + r.below(4));
    for (size_t i = 0; i < size_t(dst_stride) * h; i++)
      dst[i] = uint8_t(r.next() >> 24);
    if (jit)
      make_valid_pixels(dst, dst_fmt, w, h, dst_stride);

    put_s("f");
    put_i(k); put_i(dst_fmt); put_i(comp_op); put_i(fill_type); put_i(w); put_i(h); put_i(dst_stride);

    ContextData ctx {};
    ctx.dst.pixel_data = dst;
    ctx.dst.stride = dst_stride;
    ctx.dst.size.reset(int(w), int(h));
    ctx.dst.format = dst_fmt;
    ctx.pixel_origin.reset(int(r.below(16)), int(r.below(16)));

    FetchData fetch_data;
    memset(&fetch_data, 0, sizeof(fetch_data));

    uint32_t fetch_kind = r.below(3);
    uint32_t src_fmt = 0;
    Signature sig{};
    put_i(fetch_kind);

    if (fetch_kind == 0) {
      fetch_data.solid.prgb32 = r.next();
      if (jit) {
        uint8_t c[4];
        memcpy(c, &fetch_data.solid.prgb32, 4);
        make_valid_pixels(c, BL_FORMAT_PRGB32, 1, 1, 4);
        memcpy(&fetch_data.solid.prgb32, c, 4);
      }
      put_x32(fetch_data.solid.prgb32);
    }
    else if (fetch_kind == 1) {
      src_fmt = kFormats[r.below(3)];
      uint32_t sbpp = src_fmt == BL_FORMAT_A8 ? 1 : 4;
      int sw = 1 + int(r.below(9));
      int sh = 1 + int(r.below(9));
      intptr_t sstride = intptr_t(sw) * intptr_t(sbpp) + intptr_t(r.below(3));
      for (size_t i = 0; i < size_t(sstride) * size_t(sh); i++)
        src[i] = uint8_t(r.next() >> 24);
      if (jit)
        make_valid_pixels(src, src_fmt, uint32_t(sw), uint32_t(sh), sstride);
      uint32_t em = r.below(9);
      uint32_t quality = r.below(2);
      uint32_t sub = r.below(3);
      put_i(src_fmt); put_i(sw); put_i(sh); put_i(sstride); put_i(em); put_i(quality); put_i(sub);

      FetchUtils::init_image_source(fetch_data.pattern, src, sstride, sw, sh);
      if (sub == 0) {
        int x = int(r.below(41)) - 20;
        int y = int(r.below(41)) - 20;
        sig = FetchUtils::init_pattern_ax_ay(fetch_data.pattern, BLExtendMode(em), x, y);
      }
      else if (sub == 1) {
        int64_t tx64 = int64_t(r.below(20000)) - 10000;
        int64_t ty64 = int64_t(r.below(20000)) - 10000;
        sig = FetchUtils::init_pattern_fx_fy(fetch_data.pattern, BLExtendMode(em), BLPatternQuality(quality), sbpp, tx64, ty64);
      }
      else {
        BLMatrix2D m;
        gen_matrix(r, m);
        sig = FetchUtils::init_pattern_affine(fetch_data.pattern, BLExtendMode(em), BLPatternQuality(quality), sbpp, m);
      }
    }
    else {
      uint32_t type = r.below(2);
      uint32_t em = r.below(3);
      uint32_t quality = r.below(3);
      uint32_t lut_size = r.below(2) ? 256 : 512;
      BLGradientStop stops[4];
      size_t n = 2 + r.below(3);
      for (size_t i = 0; i < n; i++) {
        stops[i].offset = double(i) / double(n - 1);
        uint64_t c = uint64_t(r.next()) << 32;
        c |= r.next();
        stops[i].rgba.value = c;
      }
      bool dither = quality == BL_GRADIENT_QUALITY_DITHER;
      if (dither)
        PixelOps::Interpolation::interpolate_prgb64(reinterpret_cast<uint64_t*>(lut), lut_size, stops, n);
      else
        PixelOps::Interpolation::interpolate_prgb32(lut, lut_size, stops, n);

      double values[6];
      if (type == 0) {
        values[0] = r.range(-20.0, 60.0);
        values[1] = r.range(-20.0, 30.0);
        values[2] = r.range(-20.0, 60.0);
        values[3] = r.range(-20.0, 30.0);
        values[4] = 0.0;
        values[5] = 0.0;
      }
      else {
        double cx = r.range(0.0, 40.0);
        double cy = r.range(0.0, 10.0);
        double cr = r.range(2.0, 30.0);
        double d = r.range(0.0, 0.7) * cr;
        values[0] = cx;
        values[1] = cy;
        values[2] = cx + d * 0.6;
        values[3] = cy - d * 0.6;
        values[4] = cr;
        values[5] = r.below(2) ? r.range(0.0, cr * 0.2) : 0.0;
      }
      BLMatrix2D m;
      if (r.below(2)) m.reset(); else gen_matrix(r, m);
      put_i(type); put_i(em); put_i(quality); put_i(lut_size); put_i(int(n));
      sig = FetchUtils::init_gradient(fetch_data.gradient, BLGradientType(type), BLExtendMode(em), BLGradientQuality(quality), values, lut, lut_size, m);
    }

    put_s("=");
    put_x32(sig.value);
    if (sig.has_pending_flag()) {
      printf("%s pending\n", g_line.c_str());
      continue;
    }

    sig.add_dst_format(FormatExt(dst_fmt));
    if (jit && src_fmt == 0)
      src_fmt = BL_FORMAT_PRGB32;
    if (jit && dst_fmt == BL_FORMAT_A8 && fetch_kind == 1 && src_fmt == BL_FORMAT_XRGB32) {
      printf("%s skip\n", g_line.c_str());
      continue;
    }
    sig.add_src_format(FormatExt(src_fmt));
    sig.add_comp_op(CompOpExt(comp_op));
    sig.add_fill_type(FillType(fill_type));

    FillData fill_data;
    memset(&fill_data, 0, sizeof(fill_data));
    BoxUToMaskData mask_data;
    uint32_t alpha = r.below(2) ? 255u : r.below(256);
    put_i(alpha);

    bool do_fill = true;
    uint32_t ana_bit_words = 0;
    uint32_t ana_cells = 0;

    if (fill_type == uint32_t(FillType::kBoxA)) {
      int x0 = int(r.below(w));
      int x1 = x0 + 1 + int(r.below(w - uint32_t(x0)));
      int y0 = int(r.below(h));
      int y1 = y0 + 1 + int(r.below(h - uint32_t(y0)));
      put_i(x0); put_i(y0); put_i(x1); put_i(y1);
      fill_data.init_box_a_8bpc(alpha, x0, y0, x1, y1);
    }
    else if (fill_type == uint32_t(FillType::kMask)) {
      int x0 = int(r.below(w * 256));
      int x1 = x0 + 1 + int(r.below(w * 256 - uint32_t(x0)));
      int y0 = int(r.below(h * 256));
      int y1 = y0 + 1 + int(r.below(h * 256 - uint32_t(y0)));
      put_i(x0); put_i(y0); put_i(x1); put_i(y1);
      do_fill = fill_data.init_box_u_8bpc_24x8(alpha, x0, y0, x1, y1, mask_data);
    }
    else {
      uint32_t fill_rule = r.below(2);
      int x1 = 1 + int(r.below(w));
      int y0 = int(r.below(h));
      int y1 = y0 + 1 + int(r.below(h - uint32_t(y0)));
      int x0 = wide ? int(r.below(uint32_t(x1))) : 0;
      put_i(fill_rule); put_i(x1); put_i(y0); put_i(y1);
      if (wide)
        put_i(x0);

      uint32_t required_width = (w + 1 + 4 + 3) & ~3u;
      uint32_t bit_words = ((required_width / 4) + 63) >> 6;
      ana_bit_words = bit_words * h;
      ana_cells = required_width * h;
      memset(bits, 0, sizeof(bits));
      memset(cells, 0, sizeof(cells));
      for (int y = y0; y < y1; y++) {
        for (uint32_t g = uint32_t(x0) / 4; g <= uint32_t(x1) / 4; g++) {
          if (r.below(2)) {
            bits[uint32_t(y) * bit_words + g / 64] |= PrivateBitWordOps::index_as_mask(g % 64);
            for (uint32_t c = 0; c < 4; c++)
              cells[uint32_t(y) * required_width + g * 4 + c] = uint32_t(int32_t(r.below(2 * 131072)) - 131072);
          }
        }
      }
      fill_data.init_analytic(alpha, fill_rule, bits, bit_words * 8, cells, required_width * 4);
      fill_data.analytic.box.reset(x0, y0, x1, y1);
    }

    DispatchData dd {};
    // The JIT runtime stores the pipeline in the lookup cache (it must be
    // given one).
    PipeLookupCache cache {};
    cache.reset();
    BLResult res = rt->_funcs.get(rt, sig.value, &dd, jit ? &cache : nullptr);
    if (res != BL_SUCCESS) {
      put_s("NI");
    }
    else {
      if (do_fill)
        dd.fill_func(&ctx, &fill_data, &fetch_data);
      put_x32(fnv_bytes(dst, size_t(dst_stride) * h));
      if (fill_type == uint32_t(FillType::kAnalytic)) {
        // Bits left set (the fill leaves the ones past `x1`) are hashed in LSB
        // order (bit `i` of word `w` = cell group `w * 64 + i`).
        uint64_t canonical[16 * 4];
        for (uint32_t i = 0; i < ana_bit_words; i++) {
          uint64_t v = 0;
          for (uint32_t b = 0; b < 64; b++)
            if (PrivateBitWordOps::has_bit(bits[i], b))
              v |= uint64_t(1) << b;
          canonical[i] = v;
        }
        put_x32(fnv_bytes(reinterpret_cast<uint8_t*>(canonical), ana_bit_words * 8));
        put_x32(fnv_bytes(reinterpret_cast<uint8_t*>(cells), ana_cells * 4));
      }
    }
    printf("%s\n", g_line.c_str());
  }
  return 0;
}
