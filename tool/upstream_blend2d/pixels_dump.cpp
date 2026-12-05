// Records what upstream Blend2D computes for the pixel modules ported in
// lib/src/blend2d/core/{format,pixelconverter,image,imagescale}.dart and
// lib/src/blend2d/tables/tables.dart; test/blend2d/pixels_upstream_test.dart
// recomputes every line with the port. Output: test/data/blend2d_pixels.txt
// (`dart run tool/gen_blend2d_data.dart <build-dir> pixels`).
//
// Sections (each starts with `=== <name>`):
//   tables      - unpremultiply_rcp, bayer matrix.
//   format_info - bl_format_info[] (public + internal formats).
//   query       - BLFormatInfo::query() of formats 0..5.
//   sanitize    - BLFormatInfo::sanitize() of generated inputs.
//   formats     - the formats used by `convert` (`f` lines, parsed by the
//                 Dart test).
//   convert     - for every (dst, src) pair: create() result and FNV-1a
//                 hashes of two conversions of random bytes (a 13x3 rect
//                 with strides and a gap, and a 101 pixel span) and, after
//                 `v`, of a 13x3 rect of valid pixels (premultiplied colors
//                 converted to the source format by upstream). Multi-step converters crash
//                 upstream (see `multi_step_bug`), so for them the hashes are
//                 computed by running the two intended steps manually.
//   multi_step_bug - proof that upstream's multi-step converter crashes.
//   image       - BLImage create/convert/assign_deep/equals/create_from_data.
//   scale       - BLImage::scale() of PRGB32/XRGB32/A8 images.
//   scale_a8_narrow - proof of the A8 vertical scale overflow.
//
// `pixels_dump bench` prints the throughput of the converters of
// tool/bench_blend2d_pixelconverter.dart (same pairs, sizes and inputs).
//
// Everything here is deterministic. test/data/blend2d_pixels.txt comes from
// an arm64 build: upstream builds without SSE2/SSSE3/AVX2 (arm64) only have
// the generic converters, which the port follows. x86_64 builds select
// SIMD converters for some pairs and produce different pixels for 225 of
// the (dst, src) pairs even with valid inputs (`v` hashes) - see
// lib/src/blend2d/core/pixelconverter.dart for the analysis. All other
// sections are identical on both architectures.

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/format_p.h>
#include <blend2d/core/image_p.h>
#include <blend2d/core/pixelconverter_p.h>
#include <blend2d/tables/tables_p.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

#include <chrono>
#include <vector>

// Deterministic generator shared with the Dart test.
struct Lcg {
  uint32_t s;
  explicit Lcg(uint32_t seed) : s(seed) {}
  uint32_t next() { s = s * 1664525u + 1013904223u; return s; }
  uint8_t byte() { return uint8_t(next() >> 24); }
};

static uint32_t fnv1a(const uint8_t* p, size_t n, uint32_t h = 0x811C9DC5u) {
  for (size_t i = 0; i < n; i++) {
    h ^= p[i];
    h *= 0x01000193u;
  }
  return h;
}

static void print_info(const BLFormatInfo& f) {
  printf("%u %08X %u %u %u %u %u %u %u %u", f.depth, uint32_t(f.flags),
         f.sizes[0], f.sizes[1], f.sizes[2], f.sizes[3],
         f.shifts[0], f.shifts[1], f.shifts[2], f.shifts[3]);
}

// Tables
// ======

static void dump_tables() {
  printf("=== tables\n");
  for (uint32_t i = 0; i < 256; i++)
    printf("rcp %u %08X\n", i, bl::common_table.unpremultiply_rcp[i]);
  printf("bayer %08X\n", fnv1a(bl::common_table.bayer_matrix_16x16, sizeof(bl::common_table.bayer_matrix_16x16)));
}

// Format Info
// ===========

static void dump_format_info() {
  printf("=== format_info\n");
  for (uint32_t i = 0; i <= uint32_t(bl::FormatExt::kMaxValue); i++) {
    printf("%u ", i);
    print_info(bl_format_info[i]);
    printf("\n");
  }

  printf("=== query\n");
  for (uint32_t i = 0; i <= 5; i++) {
    BLFormatInfo fi;
    memset(&fi, 0x55, sizeof(fi));
    BLResult r = fi.query(BLFormat(i));
    printf("%u %08X ", i, r);
    print_info(fi);
    printf("\n");
  }
}

// Sanitize
// ========

static const uint32_t sanitize_depths[] = { 0, 1, 4, 8, 15, 16, 24, 32, 33 };

static const uint32_t sanitize_flags[] = {
  0x0, 0x1, 0x2, 0x3, 0x4, 0x5, 0x6, 0x101, 0x103, 0x106, 0x201, 0x203, 0x303, 0x206,
  0x10003, 0x10000003
};

// {sizes[4], shifts[4]}
static const uint8_t sanitize_layouts[][8] = {
  { 0, 0, 0, 0,   0, 0, 0, 0 },
  { 8, 8, 8, 8,  16, 8, 0, 24 },
  { 8, 8, 8, 0,  16, 8, 0, 0 },
  { 0, 0, 0, 8,   0, 0, 0, 0 },
  { 0, 0, 0, 8,   0, 0, 0, 24 },
  { 0, 0, 0, 1,   0, 0, 0, 0 },
  { 0, 0, 0, 4,   0, 0, 0, 4 },
  { 8, 8, 8, 8,   0, 8, 16, 24 },
  { 8, 8, 8, 8,  24, 16, 8, 0 },
  { 8, 8, 8, 0,  16, 8, 0, 3 },
  { 5, 5, 5, 0,  10, 5, 0, 0 },
  { 5, 6, 5, 0,  11, 5, 0, 0 },
  { 4, 4, 4, 4,   8, 4, 0, 12 },
  { 4, 4, 4, 4,   0, 4, 8, 12 },
  { 5, 5, 5, 1,  10, 5, 0, 15 },
  { 8, 8, 8, 0,   0, 0, 0, 0 },
  { 8, 8, 8, 8,   0, 0, 0, 8 },
  { 8, 8, 8, 8,   0, 0, 0, 0 },
  { 4, 4, 4, 0,   0, 0, 0, 0 },
  { 16, 16, 16, 16, 0, 0, 0, 16 },
  { 10, 10, 10, 2, 20, 10, 0, 30 },
  { 10, 10, 10, 2,  0, 10, 20, 30 },
  { 3, 3, 2, 0,   5, 2, 0, 0 },
  { 6, 5, 5, 0,  10, 5, 0, 0 },
  { 17, 8, 8, 0, 15, 8, 0, 0 },
  { 8, 8, 8, 8,  12, 4, 0, 20 },
  { 8, 8, 8, 0,  20, 12, 4, 0 },
  { 12, 12, 0, 0, 12, 0, 0, 0 },
  { 1, 1, 1, 1,   3, 2, 1, 0 },
  { 2, 2, 2, 2,   6, 4, 2, 0 },
};

static void dump_sanitize() {
  printf("=== sanitize\n");
  uint32_t palette[256] {};

  for (uint32_t depth : sanitize_depths) {
    for (uint32_t flags : sanitize_flags) {
      for (const uint8_t* l : sanitize_layouts) {
        BLFormatInfo f {};
        f.depth = depth;
        f.flags = BLFormatFlags(flags);
        memcpy(f.sizes, l, 4);
        memcpy(f.shifts, l + 4, 4);

        BLResult r = f.sanitize();
        printf("%u %08X %u %u %u %u %u %u %u %u -> %08X", depth, flags, l[0], l[1], l[2], l[3], l[4], l[5], l[6], l[7], r);
        if (r == BL_SUCCESS) {
          printf(" ");
          print_info(f);
        }
        printf("\n");
      }
    }
  }

  // Indexed formats (sizes/shifts overlap the palette pointer upstream, so
  // only the result and the flags are printed).
  for (uint32_t depth : sanitize_depths) {
    for (uint32_t flags : sanitize_flags) {
      for (uint32_t has_palette = 0; has_palette < 2; has_palette++) {
        BLFormatInfo f {};
        f.depth = depth;
        f.flags = BLFormatFlags(flags | BL_FORMAT_FLAG_INDEXED);
        f.palette = has_palette ? reinterpret_cast<BLRgba32*>(palette) : nullptr;

        BLResult r = f.sanitize();
        printf("i %u %08X %u -> %08X", depth, flags | BL_FORMAT_FLAG_INDEXED, has_palette, r);
        if (r == BL_SUCCESS)
          printf(" %u %08X", f.depth, uint32_t(f.flags));
        printf("\n");
      }
    }
  }
}

// Formats & Palettes
// ==================

struct Fmt {
  BLFormatInfo info;
  int palette; // -1 if not indexed.
};

static uint32_t palettes[4][256];

static void init_palettes() {
  Lcg r0(0x1234u);
  for (uint32_t i = 0; i < 256; i++) palettes[0][i] = r0.next();

  // Palette 1: special values (indexed1 to A8 hits upstream's special case).
  Lcg r1(0x9876u);
  for (uint32_t i = 0; i < 256; i++) palettes[1][i] = r1.next();
  palettes[1][0] = 0x00000000u;
  palettes[1][1] = 0x01000000u;

  // Palette 2: opaque colors.
  Lcg r2(0x5555u);
  for (uint32_t i = 0; i < 256; i++) palettes[2][i] = r2.next() | 0xFF000000u;

  // Palette 3: valid premultiplied colors.
  Lcg r3(0xABCDu);
  for (uint32_t i = 0; i < 256; i++) {
    uint32_t a = r3.byte();
    uint32_t c0 = a ? r3.byte() % (a + 1) : 0;
    uint32_t c1 = a ? r3.byte() % (a + 1) : 0;
    uint32_t c2 = a ? r3.byte() % (a + 1) : 0;
    palettes[3][i] = (a << 24) | (c0 << 16) | (c1 << 8) | c2;
  }
}

static std::vector<Fmt> formats;

static void add_fmt(uint32_t depth, uint32_t flags, uint8_t r_size, uint8_t g_size, uint8_t b_size, uint8_t a_size,
                    uint8_t r_shift, uint8_t g_shift, uint8_t b_shift, uint8_t a_shift) {
  Fmt f {};
  f.info.depth = depth;
  f.info.flags = BLFormatFlags(flags);
  f.info.set_sizes(r_size, g_size, b_size, a_size);
  f.info.set_shifts(r_shift, g_shift, b_shift, a_shift);
  f.palette = -1;
  formats.push_back(f);
}

static void add_indexed(uint32_t depth, uint32_t flags, int palette) {
  Fmt f {};
  f.info.depth = depth;
  f.info.flags = BLFormatFlags(flags | BL_FORMAT_FLAG_INDEXED);
  f.palette = palette;
  formats.push_back(f);
}

static void init_formats() {
  const uint32_t RGB = BL_FORMAT_FLAG_RGB;
  const uint32_t RGBA = BL_FORMAT_FLAG_RGBA;
  const uint32_t A = BL_FORMAT_FLAG_ALPHA;
  const uint32_t P = BL_FORMAT_FLAG_PREMULTIPLIED;
  const uint32_t BS = BL_FORMAT_FLAG_BYTE_SWAP;
  const uint32_t LUM = BL_FORMAT_FLAG_LUM;
  const uint32_t LUMA = BL_FORMAT_FLAG_LUMA;

  // Built-in formats.
  add_fmt(32, RGBA | P, 8, 8, 8, 8, 16, 8, 0, 24);         // PRGB32
  add_fmt(32, RGB, 8, 8, 8, 0, 16, 8, 0, 0);               // XRGB32
  add_fmt(8, A, 0, 0, 0, 8, 0, 0, 0, 0);                   // A8
  add_fmt(32, RGBA, 8, 8, 8, 8, 16, 8, 0, 24);             // ARGB32

  // 32-bit layouts.
  add_fmt(32, RGBA, 8, 8, 8, 8, 0, 8, 16, 24);             // ABGR32
  add_fmt(32, RGBA | P, 8, 8, 8, 8, 0, 8, 16, 24);
  add_fmt(32, RGBA, 8, 8, 8, 8, 24, 16, 8, 0);             // RGBA32
  add_fmt(32, RGBA | P, 8, 8, 8, 8, 24, 16, 8, 0);
  add_fmt(32, RGBA, 8, 8, 8, 8, 8, 16, 24, 0);             // BGRA32
  add_fmt(32, RGBA | P, 8, 8, 8, 8, 8, 16, 24, 0);
  add_fmt(32, RGB, 8, 8, 8, 0, 0, 8, 16, 0);               // XBGR32
  add_fmt(32, RGB, 8, 8, 8, 0, 24, 16, 8, 0);              // RGBX32
  add_fmt(32, RGB, 8, 8, 8, 0, 8, 16, 24, 0);              // BGRX32
  add_fmt(32, RGBA, 8, 8, 8, 8, 16, 8, 24, 0);             // BRGA32
  add_fmt(32, RGBA | BS, 8, 8, 8, 8, 16, 8, 0, 24);        // ARGB32 BE (sanitized to native)
  add_fmt(32, RGBA, 10, 10, 10, 2, 20, 10, 0, 30);         // A2RGB10
  add_fmt(32, RGBA | P | BS, 10, 10, 10, 2, 20, 10, 0, 30);
  add_fmt(32, RGB | BS, 10, 10, 10, 0, 20, 10, 0, 0);

  // 24-bit.
  add_fmt(24, RGB, 8, 8, 8, 0, 16, 8, 0, 0);               // BGR24 (LE)
  add_fmt(24, RGB | BS, 8, 8, 8, 0, 16, 8, 0, 0);          // RGB24 (BE)
  add_fmt(24, RGBA, 6, 6, 6, 6, 18, 12, 6, 0);
  add_fmt(24, RGBA | P | BS, 6, 6, 6, 6, 18, 12, 6, 0);

  // 16-bit.
  add_fmt(16, RGB, 5, 5, 5, 0, 10, 5, 0, 0);               // XRGB0555
  add_fmt(16, RGB, 5, 6, 5, 0, 11, 5, 0, 0);               // RGB565
  add_fmt(16, RGB | BS, 5, 6, 5, 0, 11, 5, 0, 0);
  add_fmt(16, RGB, 5, 6, 5, 0, 0, 5, 11, 0);               // BGR565
  add_fmt(16, RGBA, 4, 4, 4, 4, 8, 4, 0, 12);              // ARGB4444
  add_fmt(16, RGBA | P, 4, 4, 4, 4, 8, 4, 0, 12);
  add_fmt(16, RGBA, 4, 4, 4, 4, 12, 8, 4, 0);              // RGBA4444
  add_fmt(16, RGBA | BS, 4, 4, 4, 4, 12, 8, 4, 0);
  add_fmt(16, RGBA, 5, 5, 5, 1, 10, 5, 0, 15);             // ARGB1555
  add_fmt(16, RGBA | P, 8, 8, 8, 8, 0, 0, 0, 8);           // invalid (overlap)
  add_fmt(16, RGB, 3, 3, 2, 0, 5, 2, 0, 0);

  // 8-bit.
  add_fmt(8, RGB, 3, 3, 2, 0, 5, 2, 0, 0);                 // RGB332
  add_fmt(8, LUM, 8, 8, 8, 0, 0, 0, 0, 0);                 // L8
  add_fmt(16, LUMA, 8, 8, 8, 8, 0, 0, 0, 8);               // LA88
  add_fmt(16, LUMA | P, 8, 8, 8, 8, 0, 0, 0, 8);

  // Indexed.
  add_indexed(1, RGB, 0);
  add_indexed(1, RGBA, 1);
  add_indexed(2, RGBA, 0);
  add_indexed(2, RGB, 2);
  add_indexed(4, RGBA | P, 3);
  add_indexed(4, RGBA, 0);
  add_indexed(8, RGBA, 0);
  add_indexed(8, RGB, 2);
  add_indexed(8, RGBA | P, 3);
  add_indexed(8, A, 0);

  printf("=== formats\n");
  for (size_t i = 0; i < formats.size(); i++) {
    const Fmt& f = formats[i];
    printf("f %zu %d ", i, f.palette);
    print_info(f.info);
    printf("\n");
  }
}

static void prepare_info(BLFormatInfo& out, const Fmt& f) {
  out = f.info;
  if (f.palette >= 0)
    out.palette = reinterpret_cast<BLRgba32*>(palettes[f.palette]);
}

static uint32_t bytes_per_line(const BLFormatInfo& fi, uint32_t w) {
  return (w * fi.depth + 7u) / 8u;
}

// Runs a conversion of a `w x h` rect and returns the FNV-1a hash of the
// whole destination buffer (initialized to 0xCD).
template<typename Func>
static uint32_t run_conversion(const BLFormatInfo& di, const BLFormatInfo& si, uint32_t w, uint32_t h, uint32_t gap,
                               uint32_t seed, Func&& convert) {
  intptr_t src_stride = intptr_t(bytes_per_line(si, w) + (h > 1 ? 5 : 0));
  intptr_t dst_stride = intptr_t(bytes_per_line(di, w) + gap + (h > 1 ? 4 : 0));

  std::vector<uint8_t> src(size_t(src_stride) * h);
  std::vector<uint8_t> dst(size_t(dst_stride) * h + 16, 0xCD);

  Lcg r(seed);
  for (size_t i = 0; i < src.size(); i++) src[i] = r.byte();

  BLPixelConverterOptions opt {};
  opt.gap = gap;
  convert(dst.data(), h > 1 ? dst_stride : 0, src.data(), h > 1 ? src_stride : 0, w, h, &opt);
  return fnv1a(dst.data(), dst.size());
}

// Like run_conversion(), but the source pixels are valid premultiplied
// colors converted to the source format by upstream (PRGB32 -> src), so the
// undefined bits and the premultiplied invariants are respected. Returns
// false if there is no PRGB32 -> src converter.
template<typename Func>
static bool run_valid_conversion(const BLFormatInfo& di, const BLFormatInfo& si, uint32_t seed, uint32_t* hash_out,
                                 Func&& convert) {
  const uint32_t w = 13, h = 3, gap = 3;
  BLPixelConverter to_src;
  if (to_src.create(si, bl_format_info[BL_FORMAT_PRGB32]) != BL_SUCCESS)
    return false;

  intptr_t src_stride = intptr_t(bytes_per_line(si, w) + 5);
  intptr_t dst_stride = intptr_t(bytes_per_line(di, w) + gap + 4);

  std::vector<uint32_t> prgb(size_t(w) * h);
  std::vector<uint8_t> src(size_t(src_stride) * h);
  std::vector<uint8_t> dst(size_t(dst_stride) * h + 16, 0xCD);

  Lcg r(seed);
  for (size_t i = 0; i < prgb.size(); i++) {
    uint32_t a = r.byte();
    uint32_t c0 = r.byte() % (a + 1);
    uint32_t c1 = r.byte() % (a + 1);
    uint32_t c2 = r.byte() % (a + 1);
    prgb[i] = (a << 24) | (c0 << 16) | (c1 << 8) | c2;
  }
  for (size_t i = 0; i < src.size(); i++) src[i] = r.byte();

  to_src.convert_rect(src.data(), src_stride, prgb.data(), intptr_t(w) * 4, w, h);

  BLPixelConverterOptions opt {};
  opt.gap = gap;
  convert(dst.data(), dst_stride, src.data(), src_stride, w, h, &opt);
  *hash_out = fnv1a(dst.data(), dst.size());
  return true;
}

static bool manual_multi_step(BLPixelConverterCore* first, BLPixelConverterCore* second,
                              const BLFormatInfo& di, const BLFormatInfo& si) {
  // The intermediate format chosen by bl_pixel_converter_init_multi_step().
  const uint32_t kA = BL_FORMAT_FLAG_ALPHA;
  const uint32_t kP = BL_FORMAT_FLAG_PREMULTIPLIED;
  BLFormatInfo intermediate = bl_format_info[BL_FORMAT_PRGB32];
  if ((di.flags & (kA | kP)) == kA)
    intermediate.clear_flags(BL_FORMAT_FLAG_PREMULTIPLIED);
  if (!(di.flags & kA) || !(si.flags & kA))
    intermediate = bl_format_info[BL_FORMAT_XRGB32];

  BLPixelConverterCreateFlags f = BL_PIXEL_CONVERTER_CREATE_FLAG_NO_MULTI_STEP;
  return bl_pixel_converter_init_internal(first, intermediate, si, f) == BL_SUCCESS &&
         bl_pixel_converter_init_internal(second, di, intermediate, f) == BL_SUCCESS;
}

static void dump_convert() {
  printf("=== convert\n");

  uint32_t case_index = 0;
  for (size_t d = 0; d < formats.size(); d++) {
    for (size_t s = 0; s < formats.size(); s++) {
      uint32_t flag_variants = formats[s].palette >= 0 ? 4 : 1;
      for (uint32_t cf = 0; cf < flag_variants; cf++) {
        case_index++;

        BLFormatInfo di, si;
        prepare_info(di, formats[d]);
        prepare_info(si, formats[s]);

        BLPixelConverter cvt;
        BLResult r = cvt.create(di, si, BLPixelConverterCreateFlags(cf));
        printf("c %zu %zu %u %08X", d, s, cf, r);

        if (r == BL_SUCCESS) {
          BLFormatInfo dis = di, sis = si;
          dis.sanitize();
          sis.sanitize();

          bool multi_step = (cvt.internal_flags & BL_PIXEL_CONVERTER_INTERNAL_FLAG_MULTI_STEP) != 0;
          uint32_t seed = case_index * 2654435761u;

          if (!multi_step) {
            auto conv = [&](uint8_t* dp, intptr_t ds, const uint8_t* sp, intptr_t ss, uint32_t w, uint32_t h, const BLPixelConverterOptions* o) {
              cvt.convert_rect(dp, ds, sp, ss, w, h, o);
            };
            uint32_t h0 = run_conversion(dis, sis, 13, 3, 3, seed, conv);
            uint32_t h1 = run_conversion(dis, sis, 101, 1, 0, seed + 1, conv);
            printf(" %08X %08X", h0, h1);
            uint32_t h2;
            if (formats[s].palette < 0 && run_valid_conversion(dis, sis, seed + 2, &h2, conv))
              printf(" v %08X", h2);
          }
          else {
            BLPixelConverterCore first {}, second {};
            bl_pixel_converter_init(&first);
            bl_pixel_converter_init(&second);
            if (!manual_multi_step(&first, &second, dis, sis)) {
              printf(" ms-fail");
            }
            else {
              auto conv = [&](uint8_t* dp, intptr_t ds, const uint8_t* sp, intptr_t ss, uint32_t w, uint32_t h, const BLPixelConverterOptions* o) {
                uint8_t tmp[4096];
                intptr_t ts = intptr_t(w) * 4;
                first.convert_func(&first, tmp, ts, sp, ss, w, h, nullptr);
                second.convert_func(&second, dp, ds, tmp, ts, w, h, o);
              };
              uint32_t h0 = run_conversion(dis, sis, 13, 3, 3, seed, conv);
              uint32_t h1 = run_conversion(dis, sis, 101, 1, 0, seed + 1, conv);
              printf(" ms %08X %08X", h0, h1);
              uint32_t h2;
              if (formats[s].palette < 0 && run_valid_conversion(dis, sis, seed + 2, &h2, conv))
                printf(" v %08X", h2);
            }
            bl_pixel_converter_reset(&first);
            bl_pixel_converter_reset(&second);
          }
        }
        printf("\n");
      }
    }
  }
}

// Runs `fn` in a child process and reports whether it crashed.
template<typename Fn>
static void run_isolated(const char* name, Fn&& fn) {
  fflush(stdout);
  pid_t pid = fork();
  if (pid == 0) {
    // Silence the child's output and limit its run time.
    alarm(10);
    fn();
    _exit(0);
  }
  int status = 0;
  waitpid(pid, &status, 0);
  if (WIFSIGNALED(status))
    printf("%s crashed\n", name);
  else
    printf("%s ok %d\n", name, WEXITSTATUS(status));
}

// Like run_isolated(), but only reports crashes (the child prints its own
// output).
template<typename Fn>
static void run_isolated_quiet(const char* name, Fn&& fn) {
  fflush(stdout);
  pid_t pid = fork();
  if (pid == 0) {
    alarm(10);
    fn();
    fflush(stdout);
    _exit(0);
  }
  int status = 0;
  waitpid(pid, &status, 0);
  if (WIFSIGNALED(status))
    printf("%s crashed\n", name);
}

static void dump_multi_step_bug() {
  printf("=== multi_step_bug\n");

  // RGB24 <- RGB565: no native format on either side, so a multi-step
  // converter is created. Its `second` step is never initialized upstream.
  BLFormatInfo di {}, si {};
  di.depth = 24;
  di.flags = BL_FORMAT_FLAG_RGB;
  di.set_sizes(8, 8, 8, 0);
  di.set_shifts(16, 8, 0, 0);
  si.depth = 16;
  si.flags = BL_FORMAT_FLAG_RGB;
  si.set_sizes(5, 6, 5, 0);
  si.set_shifts(11, 5, 0, 0);

  BLPixelConverter cvt;
  BLResult r = cvt.create(di, si);
  printf("create %08X multi_step=%u\n", r, (cvt.internal_flags & BL_PIXEL_CONVERTER_INTERNAL_FLAG_MULTI_STEP) ? 1u : 0u);

  run_isolated("convert", [&]() {
    uint8_t src[64] {};
    uint8_t dst[64] {};
    cvt.convert_span(dst, src, 8);
  });
}

// Image
// =====

static uint32_t hash_image(const BLImage& img) {
  BLImageData d;
  img.get_data(&d);
  if (d.format == BL_FORMAT_NONE)
    return 0;
  uint32_t bpl = (uint32_t(d.size.w) * bl_format_info[d.format].depth + 7u) / 8u;
  uint32_t h = 0x811C9DC5u;
  for (int y = 0; y < d.size.h; y++)
    h = fnv1a(static_cast<const uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride, bpl, h);
  return h;
}

static void fill_image(BLImage& img, uint32_t seed, bool valid_prgb) {
  BLImageData d;
  img.make_mutable(&d);
  uint32_t bpl = (uint32_t(d.size.w) * bl_format_info[d.format].depth + 7u) / 8u;
  Lcg r(seed);
  for (int y = 0; y < d.size.h; y++) {
    uint8_t* p = static_cast<uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride;
    if (valid_prgb && d.format == BL_FORMAT_PRGB32) {
      for (uint32_t x = 0; x < bpl; x += 4) {
        uint32_t a = r.byte();
        p[x + 3] = uint8_t(a);
        p[x + 2] = uint8_t(r.byte() % (a + 1));
        p[x + 1] = uint8_t(r.byte() % (a + 1));
        p[x + 0] = uint8_t(r.byte() % (a + 1));
      }
    }
    else {
      for (uint32_t x = 0; x < bpl; x++)
        p[x] = r.byte();
    }
  }
}

static void print_image(const char* name, const BLImage& img) {
  BLImageData d;
  img.get_data(&d);
  printf("%s %d %d %u %zd %08X\n", name, d.size.w, d.size.h, d.format, intptr_t(d.stride), hash_image(img));
}

static void dump_image() {
  printf("=== image\n");

  // Create: valid and invalid parameters.
  static const int sizes[][2] = {
    { 0, 0 }, { 1, 1 }, { 3, 7 }, { 64, 64 }, { 65, 2 }, { 100, 3 }, { 300, 2 }, { 1000, 1 },
    { -1, 5 }, { 5, -1 }, { 0, 5 }, { 65535, 1 }, { 65536, 1 }, { 1, 65536 }, { 50000, 50000 }, { 65535, 40000 }
  };
  for (const auto& s : sizes) {
    for (uint32_t format = 0; format <= 4; format++) {
      BLImage img;
      BLResult r = img.create(s[0], s[1], BLFormat(format));
      BLImageData d;
      img.get_data(&d);
      printf("create %d %d %u -> %08X %d %d %u %zd %u\n", s[0], s[1], format, r, d.size.w, d.size.h, d.format, intptr_t(d.stride), img.depth());
    }
  }

  // Convert between all formats.
  static const int conv_sizes[][2] = { { 1, 1 }, { 13, 5 }, { 70, 4 } };
  for (const auto& s : conv_sizes) {
    for (uint32_t sf = 1; sf <= 3; sf++) {
      for (uint32_t df = 0; df <= 3; df++) {
        for (uint32_t valid = 0; valid < 2; valid++) {
          BLImage img;
          img.create(s[0], s[1], BLFormat(sf));
          fill_image(img, uint32_t(sf * 100 + df * 10 + valid + s[0]), valid != 0);

          BLImage shared(img);
          BLResult r = img.convert(BLFormat(df));
          printf("convert %d %d %u %u %u -> %08X ", s[0], s[1], sf, df, valid, r);
          print_image("img", img);
          // The shared copy must not be modified (copy-on-write).
          print_image("  shared", shared);
        }
      }
    }
  }

  // Assign deep, equals, make_mutable.
  {
    BLImage a(37, 11, BL_FORMAT_PRGB32);
    fill_image(a, 7, true);
    BLImage b;
    BLResult r = b.assign_deep(a);
    printf("assign_deep %08X %u\n", r, a.equals(b) ? 1u : 0u);
    print_image("b", b);

    BLImageData d;
    b.make_mutable(&d);
    static_cast<uint8_t*>(d.pixel_data)[5] ^= 1;
    printf("equals_after_change %u\n", a.equals(b) ? 1u : 0u);

    BLImage c(a);
    printf("equals_shared %u\n", a.equals(c) ? 1u : 0u);
    BLImage e(37, 11, BL_FORMAT_XRGB32);
    printf("equals_format %u\n", a.equals(e) ? 1u : 0u);
  }

  // Create from data with positive and negative strides.
  {
    const int w = 9, h = 6;
    std::vector<uint8_t> buf(size_t(w * 4 + 12) * h);
    Lcg r(77);
    for (size_t i = 0; i < buf.size(); i++) buf[i] = r.byte();

    BLImage img;
    BLResult res = img.create_from_data(w, h, BL_FORMAT_PRGB32, buf.data(), w * 4 + 12, BL_DATA_ACCESS_READ);
    printf("from_data %08X ", res);
    print_image("img", img);

    BLImage neg;
    res = neg.create_from_data(w, h, BL_FORMAT_PRGB32, buf.data() + size_t(w * 4 + 12) * (h - 1), -(w * 4 + 12), BL_DATA_ACCESS_RW);
    printf("from_data_neg %08X ", res);
    print_image("neg", neg);

    res = neg.convert(BL_FORMAT_A8);
    printf("from_data_neg_convert %08X ", res);
    print_image("neg", neg);

    BLImage ro;
    ro.create_from_data(w, h, BL_FORMAT_XRGB32, buf.data(), w * 4 + 12, BL_DATA_ACCESS_READ);
    res = ro.convert(BL_FORMAT_PRGB32);
    printf("from_data_ro_convert %08X ", res);
    print_image("ro", ro);

    BLImage small;
    res = small.create_from_data(w, h, BL_FORMAT_PRGB32, buf.data(), w * 4 - 1, BL_DATA_ACCESS_RW);
    printf("from_data_small %08X\n", res);
    res = small.create_from_data(w, h, BL_FORMAT_NONE, buf.data(), w * 4, BL_DATA_ACCESS_RW);
    printf("from_data_none %08X\n", res);
  }
}

// Scale
// =====

static void dump_scale() {
  printf("=== scale\n");

  static const int dst_sizes[][2] = {
    { 7, 5 }, { 40, 33 }, { 23, 40 }, { 50, 17 }, { 23, 4 }, { 3, 3 }, { 1, 1 }, { 100, 2 }, { 16, 34 }
  };

  for (uint32_t format = 1; format <= 3; format++) {
    BLImage src(23, 17, BLFormat(format));
    fill_image(src, 1000 + format, true);

    for (const auto& s : dst_sizes) {
      for (uint32_t filter = 0; filter <= 5; filter++) {
        auto run = [&]() {
          BLImage dst;
          BLSizeI size(s[0], s[1]);
          BLResult r = BLImage::scale(dst, src, size, BLImageScaleFilter(filter));
          printf("scale %u %d %d %u -> %08X ", format, s[0], s[1], filter, r);
          print_image("dst", dst);
          fflush(stdout);
        };

        if (format == BL_FORMAT_A8) {
          // A8 vertical scaling crashes upstream when a destination scanline
          // is not 8-byte aligned (see `scale_a8_narrow`), so run it in a
          // child process; a crash prints `scale <format> <w> <h> <filter>
          // crashed`.
          char name[64];
          snprintf(name, sizeof(name), "scale %u %d %d %u", format, s[0], s[1], filter);
          run_isolated_quiet(name, run);
        }
        else {
          run();
        }
      }
    }
  }

  // Invalid sizes.
  {
    BLImage src(4, 4, BL_FORMAT_PRGB32);
    BLImage dst;
    printf("scale_invalid %08X\n", BLImage::scale(dst, src, BLSizeI(0, 3), BL_IMAGE_SCALE_FILTER_BILINEAR));
    BLImage empty;
    printf("scale_empty %08X\n", BLImage::scale(dst, empty, BLSizeI(3, 3), BL_IMAGE_SCALE_FILTER_BILINEAR));
  }

  // Scale in place (dst == src).
  {
    BLImage img(23, 17, BL_FORMAT_PRGB32);
    fill_image(img, 55, true);
    BLResult r = BLImage::scale(img, img, BLSizeI(23, 9), BL_IMAGE_SCALE_FILTER_BICUBIC);
    printf("scale_inplace %08X ", r);
    print_image("img", img);
  }

  printf("=== scale_a8_narrow\n");
  // A8 vertical scale to a destination 3 pixels wide: every scanline but the
  // first one starts at an address that is not 8-byte aligned, so the head
  // length `8 - (dst & 7)` exceeds the width.
  run_isolated("scale", []() {
    BLImage src(3, 17, BL_FORMAT_A8);
    fill_image(src, 3, true);
    BLImage dst;
    BLImage::scale(dst, src, BLSizeI(3, 40), BL_IMAGE_SCALE_FILTER_BILINEAR);
  });
}

// Bench
// =====

static BLFormatInfo make_fmt(uint32_t depth, uint32_t flags, uint8_t rs, uint8_t gs, uint8_t bs, uint8_t as,
                             uint8_t rsh, uint8_t gsh, uint8_t bsh, uint8_t ash) {
  BLFormatInfo f {};
  f.depth = depth;
  f.flags = BLFormatFlags(flags);
  f.set_sizes(rs, gs, bs, as);
  f.set_shifts(rsh, gsh, bsh, ash);
  return f;
}

static double now_seconds() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

static void bench_pair(const char* name, const BLFormatInfo& di, const BLFormatInfo& si) {
  const uint32_t w = 1024, h = 256;
  intptr_t src_stride = intptr_t(bytes_per_line(si, w));
  intptr_t dst_stride = intptr_t(bytes_per_line(di, w));
  std::vector<uint8_t> src(size_t(src_stride) * h);
  std::vector<uint8_t> dst(size_t(dst_stride) * h);
  Lcg r(0x2468u);
  for (size_t i = 0; i < src.size(); i++) src[i] = r.byte();

  BLPixelConverter cvt;
  if (cvt.create(di, si) != BL_SUCCESS) {
    printf("%-20s create failed\n", name);
    return;
  }
  double t0 = now_seconds();
  uint32_t n = 0;
  while (now_seconds() - t0 < 0.3) {
    cvt.convert_rect(dst.data(), dst_stride, src.data(), src_stride, w, h);
    n++;
  }
  uint32_t iterations = n * 3 + 1;
  t0 = now_seconds();
  for (uint32_t i = 0; i < iterations; i++)
    cvt.convert_rect(dst.data(), dst_stride, src.data(), src_stride, w, h);
  double t = (now_seconds() - t0) / iterations;
  printf("%-20s %8.1f MPix/s (hash %08X)\n", name, double(w) * h / t / 1e6, fnv1a(dst.data(), dst.size()));
}

static void bench() {
  const uint32_t RGB = BL_FORMAT_FLAG_RGB;
  const uint32_t RGBA = BL_FORMAT_FLAG_RGBA;
  const uint32_t P = BL_FORMAT_FLAG_PREMULTIPLIED;
  const uint32_t BS = BL_FORMAT_FLAG_BYTE_SWAP;

  const BLFormatInfo prgb32 = bl_format_info[BL_FORMAT_PRGB32];
  const BLFormatInfo xrgb32 = bl_format_info[BL_FORMAT_XRGB32];
  const BLFormatInfo a8 = bl_format_info[BL_FORMAT_A8];
  BLFormatInfo argb32 = prgb32;
  argb32.clear_flags(BL_FORMAT_FLAG_PREMULTIPLIED);

  const BLFormatInfo bgr24 = make_fmt(24, RGB, 8, 8, 8, 0, 16, 8, 0, 0);
  const BLFormatInfo rgb24 = make_fmt(24, RGB | BS, 8, 8, 8, 0, 16, 8, 0, 0);
  const BLFormatInfo rgb565 = make_fmt(16, RGB, 5, 6, 5, 0, 11, 5, 0, 0);
  const BLFormatInfo argb4444 = make_fmt(16, RGBA, 4, 4, 4, 4, 8, 4, 0, 12);
  const BLFormatInfo abgr32 = make_fmt(32, RGBA, 8, 8, 8, 8, 0, 8, 16, 24);
  const BLFormatInfo abgr32p = make_fmt(32, RGBA | P, 8, 8, 8, 8, 0, 8, 16, 24);
  BLFormatInfo idx8 {};
  idx8.depth = 8;
  idx8.flags = BLFormatFlags(RGBA | BL_FORMAT_FLAG_INDEXED);
  idx8.palette = reinterpret_cast<BLRgba32*>(palettes[0]);
  BLFormatInfo idx4 = idx8;
  idx4.depth = 4;

  bench_pair("xrgb32<-bgr24", xrgb32, bgr24);
  bench_pair("xrgb32<-rgb24", xrgb32, rgb24);
  bench_pair("xrgb32<-rgb565", xrgb32, rgb565);
  bench_pair("prgb32<-argb4444", prgb32, argb4444);
  bench_pair("prgb32<-abgr32", prgb32, abgr32);
  bench_pair("prgb32<-abgr32p", prgb32, abgr32p);
  bench_pair("bgr24<-xrgb32", bgr24, xrgb32);
  bench_pair("rgb565<-xrgb32", rgb565, xrgb32);
  bench_pair("abgr32<-prgb32", abgr32, prgb32);
  bench_pair("abgr32p<-prgb32", abgr32p, prgb32);
  bench_pair("prgb32<-argb32", prgb32, argb32);
  bench_pair("argb32<-prgb32", argb32, prgb32);
  bench_pair("xrgb32<-prgb32", xrgb32, prgb32);
  bench_pair("prgb32<-prgb32", prgb32, prgb32);
  bench_pair("prgb32<-a8", prgb32, a8);
  bench_pair("a8<-prgb32", a8, prgb32);
  bench_pair("prgb32<-idx8", prgb32, idx8);
  bench_pair("prgb32<-idx4", prgb32, idx4);
}

int main(int argc, char** argv) {
  init_palettes();
  if (argc >= 2 && strcmp(argv[1], "bench") == 0) {
    bench();
    return 0;
  }
  dump_tables();
  dump_format_info();
  dump_sanitize();
  init_formats();
  dump_convert();
  dump_multi_step_bug();
  dump_image();
  dump_scale();
  return 0;
}
