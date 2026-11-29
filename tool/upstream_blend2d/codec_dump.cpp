// Records what upstream Blend2D's BMP, PNG and QOI codecs compute;
// test/blend2d/codec_upstream_test.dart recomputes every line with the port
// (lib/src/blend2d/codec/{bmp,png,qoi}codec.dart, pngops.dart). Output:
// test/data/blend2d_codec.txt (`dart run tool/gen_blend2d_data.dart
// <build-dir> codec`).
//
// Sections and line formats (fields separated by one space):
//
//   find    - `f <op> <arg> <result> <codec-name>`: BLImageCodec::find_by_name
//             (`n`), find_by_extension (`x`) and find_by_data (`d`, the arg
//             is the data in hex); <codec-name> is `-` on failure.
//             `i <codec> <hex> <score>`: inspect_data().
//   encode  - `e <codec> <level> <format> <w> <h> <pattern> <write-result>
//             <encoded-size> <encoded-hash> <read-result> <read-format>
//             <read-hash>`: a synthetic image (`make_image()`, reimplemented
//             in the Dart test) is encoded with `write_to_data()` (PNG with
//             the given "compression" property, -1 = not set) and decoded
//             back with `read_from_data()`. The encoded bytes must be
//             identical (<encoded-hash> is FNV-1a 32 of them).
//   decode  - `d <codec> <case> <size> <info-result> <w> <h> <depth>
//             <planes> <frames> <flags> <format> <compression>
//             <frame-result> <image-format> <hash> <second-frame-result>`:
//             decoding of encoded images of the `encode` section (cases
//             `<codec>_<format>_<w>x<h>`), their truncations (`@t<n>`) and
//             byte corruptions (`@c<seed>`, `corrupt()`), and of the crafted
//             files of the `crafted` section.
//   crafted - `x <name> <hex>`: hand made BMP files (RLE4/RLE8 escapes); the
//             Dart test reads the bytes from these lines. Section header
//             `bmp_rle_move_overflow`: a "move" escape to row `h` makes
//             upstream write `to_x` pixels into row `h`, outside of the
//             image. Proven with an AddressSanitizer build of upstream
//             (Release, library and driver with -fsanitize=address) decoding
//             `bmp_rle8_move_over` widened to 60 pixels with the move
//             changed to (+50, +2) (bottom-up and top-down variants; `codec_dump
//             write bmp_rle8_move_over` writes the base file): "ERROR:
//             AddressSanitizer: heap-buffer-overflow ... WRITE of size 16 ...
//             in bl::Bmp::decodeRLE8() ... 0 bytes after 560-byte region".
//             The small cases here stay inside upstream's allocation (its
//             output is the port's); see bmpcodec.dart.
//   png_short_info - (no lines) upstream's decoder_read_info_internal()
//             creates its ChunkReader with `end = p + size - 8`; for 33..40
//             bytes of data the reader is past `end` after IHDR, so
//             `remaining_bytes()` wraps around and the APNG detection loop
//             reads beyond the data (an earlier version of this dump crashed
//             with EXC_BAD_ACCESS in decoder_read_info_impl() on
//             PNG_prgb32_11x13@t33). The port's reader has no chunks left
//             in that case (see pngcodec.dart).
//   pngops  - `p <w> <bpp> <hash>`: upstream's pngopssimdimpl_test inputs
//             (BLRandom(0xFEEDFEEDFEEDFEED) passed by value, so every call
//             starts from the seed; h = 24) unfiltered with the reference
//             inverse filter for filters None, Sub, Up, Avg, Paeth and
//             Random; <hash> is FNV-1a 32 over the six outputs. The dump
//             also checks that the runtime-selected (SIMD) implementation
//             gives the same output and fails otherwise.
//
// Hashes of images are FNV-1a 32 (offset 0x811C9DC5, prime 0x01000193) over
// `w * bytes_per_pixel` bytes of each row, top to bottom (0 on failure).

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/array.h>
#include <blend2d/core/image.h>
#include <blend2d/core/imagecodec.h>
#include <blend2d/core/imagedecoder.h>
#include <blend2d/core/imageencoder.h>
#include <blend2d/core/random.h>
#include <blend2d/core/var.h>
#include <blend2d/codec/pngops_p.h>

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <string>
#include <vector>

// Deterministic generator shared with the Dart test.
struct Lcg {
  uint32_t s;
  explicit Lcg(uint32_t seed) : s(seed) {}
  uint32_t next() { s = s * 1664525u + 1013904223u; return s; }
};

static uint32_t fnv1a(const uint8_t* p, size_t n, uint32_t h = 0x811C9DC5u) {
  for (size_t i = 0; i < n; i++) {
    h ^= p[i];
    h *= 0x01000193u;
  }
  return h;
}

static uint32_t image_hash(const BLImage& img) {
  BLImageData d;
  img.get_data(&d);
  uint32_t bpp = img.depth() / 8u;
  uint32_t h = 0x811C9DC5u;
  for (int y = 0; y < d.size.h; y++)
    h = fnv1a(static_cast<const uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride, size_t(d.size.w) * bpp, h);
  return h;
}

// Synthetic image: background, 6 rectangles and ~6% noise pixels. PRGB32
// pixels are valid premultiplied colors (components clamped to alpha),
// XRGB32 pixels keep a random (ignored) alpha byte, A8 uses the top byte.
static void make_image(BLImage& img, int w, int h, BLFormat fmt, uint32_t pattern) {
  img.create(w, h, fmt);
  BLImageData d;
  img.make_mutable(&d);

  Lcg lcg(pattern * 7919u + uint32_t(w) * 31u + uint32_t(h));
  std::vector<uint32_t> px(size_t(w) * size_t(h), lcg.next());

  for (uint32_t i = 0; i < 6; i++) {
    uint32_t x0 = lcg.next() % uint32_t(w), x1 = lcg.next() % uint32_t(w);
    uint32_t y0 = lcg.next() % uint32_t(h), y1 = lcg.next() % uint32_t(h);
    if (x0 > x1) std::swap(x0, x1);
    if (y0 > y1) std::swap(y0, y1);
    uint32_t c = lcg.next();
    for (uint32_t y = y0; y <= y1; y++)
      for (uint32_t x = x0; x <= x1; x++)
        px[size_t(y) * size_t(w) + x] = c;
  }

  for (size_t i = 0; i < px.size(); i++) {
    if ((lcg.next() >> 24) < 16u)
      px[i] = lcg.next();
  }

  for (int y = 0; y < h; y++) {
    uint8_t* row = static_cast<uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride;
    for (int x = 0; x < w; x++) {
      uint32_t c = px[size_t(y) * size_t(w) + size_t(x)];
      if (fmt == BL_FORMAT_A8) {
        row[x] = uint8_t(c >> 24);
      }
      else {
        if (fmt == BL_FORMAT_PRGB32) {
          uint32_t a = c >> 24;
          uint32_t r = bl_min<uint32_t>((c >> 16) & 0xFF, a);
          uint32_t g = bl_min<uint32_t>((c >> 8) & 0xFF, a);
          uint32_t b = bl_min<uint32_t>(c & 0xFF, a);
          c = (a << 24) | (r << 16) | (g << 8) | b;
        }
        memcpy(row + x * 4, &c, 4);
      }
    }
  }
}

static std::string hex(const uint8_t* p, size_t n) {
  std::string s;
  char b[3];
  for (size_t i = 0; i < n; i++) {
    snprintf(b, sizeof(b), "%02X", p[i]);
    s += b;
  }
  return s;
}

static void decode_case(const char* codec_name, const std::string& name, const uint8_t* src, size_t size) {
  // Exactly sized copy (no read past the input is expected).
  uint8_t* data = static_cast<uint8_t*>(malloc(size ? size : 1));
  memcpy(data, src, size);

  BLImageCodec codec;
  codec.find_by_name(codec_name);

  BLImageDecoder decoder;
  codec.create_decoder(&decoder);

  BLImageInfo info {};
  BLResult r_info = decoder.read_info(info, data, size);

  BLImage img;
  BLResult r_frame = decoder.read_frame(img, data, size);
  uint32_t hash = r_frame == BL_SUCCESS ? image_hash(img) : 0u;
  uint32_t fmt = r_frame == BL_SUCCESS ? uint32_t(img.format()) : 0u;

  BLImage img2;
  BLResult r_frame2 = decoder.read_frame(img2, data, size);

  printf("d %s %s %zu %u %d %d %u %u %llu %u %s %s %u %u %08X %u\n",
    codec_name, name.c_str(), size, r_info,
    info.size.w, info.size.h, info.depth, info.plane_count,
    (unsigned long long)info.frame_count, info.flags,
    info.format[0] ? info.format : "-",
    info.compression[0] ? info.compression : "-",
    r_frame, fmt, hash, r_frame2);

  free(data);
}

// Truncation sizes of a file of `n` bytes.
static std::vector<size_t> truncations(size_t n) {
  std::vector<size_t> v;
  // NOTE: PNG data of 33..40 bytes crashes upstream (section `png_short_info`
  // of the file comment), so no truncation falls into that range.
  const size_t fixed[] = { 0, 1, 2, 3, 4, 8, 13, 14, 17, 18, 32, 41, 54, 64, 150 };
  for (size_t f : fixed)
    if (f < n) v.push_back(f);
  for (uint32_t k = 1; k < 8; k++) {
    size_t t = n * k / 8;
    if (t > 150 && t < n) v.push_back(t);
  }
  for (size_t k = 1; k <= 16; k++)
    if (n > k && n - k > 150) v.push_back(n - k);
  return v;
}

// Corruption `seed`: (1 + seed % 4) bytes at LCG positions are XORed with
// non-zero LCG values (same as codec_jpeg_dump.cpp).
static std::vector<uint8_t> corrupt(const std::vector<uint8_t>& src, uint32_t seed) {
  std::vector<uint8_t> v = src;
  Lcg lcg(seed * 0x9E3779B9u + 1u);
  uint32_t count = 1 + seed % 4;
  for (uint32_t i = 0; i < count; i++) {
    uint32_t pos = lcg.next() % uint32_t(v.size());
    uint8_t x = uint8_t((lcg.next() >> 24) | 1u);
    v[pos] ^= x;
  }
  return v;
}

// A BMP file (Windows V1 header, 16-entry palette) with RLE data.
static std::vector<uint8_t> make_rle_bmp(int w, int h, uint32_t depth, uint32_t compression, const std::vector<uint8_t>& rle) {
  uint32_t pal_size = 16 * 4;
  uint32_t image_offset = 14 + 40 + pal_size;
  std::vector<uint8_t> f(image_offset + rle.size(), 0);
  auto u16 = [&](size_t o, uint32_t v) { f[o] = uint8_t(v); f[o + 1] = uint8_t(v >> 8); };
  auto u32 = [&](size_t o, uint32_t v) { u16(o, v & 0xFFFF); u16(o + 2, v >> 16); };
  f[0] = 'B'; f[1] = 'M';
  u32(2, uint32_t(f.size()));
  u32(10, image_offset);
  u32(14, 40);
  u32(18, uint32_t(w));
  u32(22, uint32_t(h));
  u16(26, 1);
  u16(28, depth);
  u32(30, compression);
  u32(34, uint32_t(rle.size()));
  for (uint32_t i = 0; i < 16; i++) {
    f[54 + i * 4 + 0] = uint8_t(i * 16);      // B
    f[54 + i * 4 + 1] = uint8_t(255 - i * 9); // G
    f[54 + i * 4 + 2] = uint8_t(i * 5 + 3);   // R
  }
  memcpy(f.data() + image_offset, rle.data(), rle.size());
  return f;
}

int main(int argc, char** argv) {
  if (argc >= 3 && strcmp(argv[1], "write") == 0) {
    // `codec_dump write <name>`: writes a crafted file (for the ASAN proof).
    std::vector<uint8_t> f;
    if (strcmp(argv[2], "bmp_rle8_move_over") == 0)
      f = make_rle_bmp(4, 2, 8, 1, { 0x02, 0x05, 0x00, 0x02, 0x01, 0x02 });
    fwrite(f.data(), 1, f.size(), stdout);
    return 0;
  }

  setvbuf(stdout, nullptr, _IOLBF, 0);

  static const char* kCodecs[] = { "BMP", "PNG", "QOI" };
  static const char* kFormatNames[] = { "-", "prgb32", "xrgb32", "a8" };

  printf("=== find\n");
  {
    static const char* names[] = { "BMP", "PNG", "QOI", "JPEG", "bmp", "", "PN" };
    for (const char* n : names) {
      BLImageCodec c;
      BLResult r = c.find_by_name(n);
      printf("f n %s %u %s\n", n[0] ? n : "<empty>", r, r ? "-" : c.name().data());
    }
    static const char* exts[] = { "bmp", ".bmp", "SomeFile.BMp", "png", ".png", "a.qoi", "ras", "x.RAS", ".jpg", ".jpeg", "jpg.gif", "", "." };
    for (const char* n : exts) {
      BLImageCodec c;
      BLResult r = c.find_by_extension(n);
      printf("f x %s %u %s\n", n[0] ? n : "<empty>", r, r ? "-" : c.name().data());
    }
    static const std::vector<uint8_t> datas[] = {
      { 'B', 'M' },
      { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A },
      { 0xFF, 0xD8, 0xFF },
      { 'q', 'o', 'i' },
      { 'q', 'o', 'i', 'f', 0, 0, 0, 1, 0, 0, 0, 1, 4, 0 },
      { 'q', 'o', 'i', 'f', 0, 0, 0, 0, 0, 0, 0, 1, 4, 0 },
      { 'B', 'M', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 40, 0, 0, 0 },
      { 'B', 'M', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 41, 0, 0, 0 },
      { 0x00 },
    };
    for (const auto& d : datas) {
      BLImageCodec c;
      BLResult r = c.find_by_data(d.data(), d.size());
      printf("f d %s %u %s\n", hex(d.data(), d.size()).c_str(), r, r ? "-" : c.name().data());
      for (const char* cn : kCodecs) {
        BLImageCodec cc;
        cc.find_by_name(cn);
        for (size_t n = 0; n <= d.size(); n++)
          printf("i %s %s %u\n", cn, hex(d.data(), n).c_str(), cc.inspect_data(d.data(), n));
      }
    }
  }

  // Encoded images kept for the decode section.
  std::vector<std::pair<std::string, std::vector<uint8_t>>> keep;

  printf("=== encode\n");
  {
    struct Size { int w, h; };
    static const Size sizes[] = {
      { 1, 1 }, { 1, 2 }, { 2, 2 }, { 3, 3 }, { 5, 4 }, { 7, 1 }, { 1, 7 },
      { 11, 13 }, { 16, 15 }, { 37, 21 }, { 64, 64 }, { 200, 150 }
    };
    static const BLFormat formats[] = { BL_FORMAT_PRGB32, BL_FORMAT_XRGB32, BL_FORMAT_A8 };
    for (const Size& sz : sizes) {
      for (BLFormat fmt : formats) {
        for (const char* cn : kCodecs) {
          bool png = strcmp(cn, "PNG") == 0;
          for (int level = png ? -1 : -1; level <= (png ? 12 : -1); level++) {
            if (png && sz.w * sz.h > 64 * 64 && level >= 0 && level != 0 && level != 1 && level != 4 && level != 6 && level != 9 && level != 12)
              continue;
            uint32_t pattern = uint32_t(level + 1);
            BLImage img;
            make_image(img, sz.w, sz.h, fmt, pattern);

            BLImageCodec codec;
            codec.find_by_name(cn);
            BLImageEncoder encoder;
            codec.create_encoder(&encoder);
            if (level >= 0)
              encoder.set_property("compression", BLVar(uint32_t(level)));
            BLArray<uint8_t> buf;
            BLResult rw = encoder.write_frame(buf, img);

            BLImage img2;
            BLResult rr = img2.read_from_data(buf.data(), buf.size());
            printf("e %s %d %s %d %d %u %u %zu %08X %u %s %08X\n",
              cn, level, kFormatNames[fmt], sz.w, sz.h, pattern, rw, buf.size(),
              fnv1a(buf.data(), buf.size()), rr, kFormatNames[rr ? 0 : img2.format()], rr ? 0u : image_hash(img2));

            if (level == -1 && ((sz.w == 11 && sz.h == 13) || (sz.w == 16 && sz.h == 15)))
              keep.push_back({ std::string(cn) + "_" + kFormatNames[fmt] + "_" + std::to_string(sz.w) + "x" + std::to_string(sz.h),
                               std::vector<uint8_t>(buf.data(), buf.data() + buf.size()) });
          }
        }
      }
    }
  }

  printf("=== crafted\n");
  std::vector<std::pair<std::string, std::vector<uint8_t>>> crafted = {
    // fill 2, absolute 3 (padded), EOL, move (+1,+1), fill 1, EOF.
    { "bmp_rle8_a", make_rle_bmp(4, 3, 8, 1, { 0x02, 0x05, 0x00, 0x03, 0x01, 0x02, 0x03, 0x00, 0x00, 0x00, 0x00, 0x02, 0x01, 0x01, 0x01, 0x07, 0x00, 0x01 }) },
    // absolute run longer than the row, fill past the row, EOF.
    { "bmp_rle8_b", make_rle_bmp(3, 2, 8, 1, { 0x00, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05, 0x00, 0x09, 0x06, 0x00, 0x01 }) },
    { "bmp_rle8_trunc", make_rle_bmp(4, 2, 8, 1, { 0x02, 0x05, 0x00 }) },
    { "bmp_rle8_move_bad", make_rle_bmp(4, 2, 8, 1, { 0x00, 0x02, 0x05, 0x00 }) },
    { "bmp_rle8_move_over", make_rle_bmp(4, 2, 8, 1, { 0x02, 0x05, 0x00, 0x02, 0x01, 0x02 }) },
    { "bmp_rle8_move_over_td", make_rle_bmp(4, -2, 8, 1, { 0x02, 0x05, 0x00, 0x02, 0x01, 0x02 }) },
    // fill 5 (2 colors), absolute 3 and 5, EOL, EOF.
    { "bmp_rle4_a", make_rle_bmp(5, 3, 4, 2, { 0x05, 0x1A, 0x00, 0x03, 0x23, 0x40, 0x00, 0x00, 0x00, 0x05, 0x56, 0x78, 0x90, 0x00, 0x00, 0x00, 0x02, 0xFF, 0x00, 0x01 }) },
    { "bmp_rle4_move_over", make_rle_bmp(5, 2, 4, 2, { 0x03, 0x12, 0x00, 0x02, 0x01, 0x02 }) },
    { "bmp_rle4_stop", make_rle_bmp(6, 4, 4, 2, { 0x06, 0x34, 0x00, 0x01 }) },
  };
  printf("=== bmp_rle_move_overflow\n");
  for (const auto& c : crafted)
    printf("x %s %s\n", c.first.c_str(), hex(c.second.data(), c.second.size()).c_str());

  printf("=== decode\n");
  for (const auto& c : crafted)
    decode_case("BMP", c.first, c.second.data(), c.second.size());

  for (const auto& k : keep) {
    const char* cn = k.first.substr(0, 3) == "BMP" ? "BMP" : k.first.substr(0, 3) == "PNG" ? "PNG" : "QOI";
    decode_case(cn, k.first, k.second.data(), k.second.size());
    for (size_t t : truncations(k.second.size()))
      decode_case(cn, k.first + "@t" + std::to_string(t), k.second.data(), t);
    for (uint32_t seed = 0; seed < 24; seed++) {
      std::vector<uint8_t> v = corrupt(k.second, seed);
      decode_case(cn, k.first + "@c" + std::to_string(seed), v.data(), v.size());
    }
  }

  printf("=== pngops\n");
  {
    static const uint32_t bpp_data[] = { 1, 2, 3, 4, 6, 8 };
    bl::Png::Ops::FunctionTable reference;
    bl::Png::Ops::init_func_table_ref(reference);
    bl::Png::Ops::FunctionTable& optimized = bl::Png::Ops::func_table;
    BLImage dummy(1, 1, BL_FORMAT_A8); // Make sure the runtime (and func_table) is initialized.

    const BLRandom rnd(0xFEEDFEEDFEEDFEEDu);
    const uint32_t h = 24;
    for (uint32_t w = 1; w <= 111; w++) {
      for (uint32_t bpp : bpp_data) {
        uint32_t bpl = w * bpp + 1u;
        uint32_t png_size = bpl * h;
        std::vector<uint8_t> image(png_size), ref(png_size), opt(png_size);
        uint32_t hash = 0x811C9DC5u;
        for (uint32_t filter = 0; filter <= 5; filter++) {
          // fill_random_image() takes BLRandom by value.
          BLRandom r = rnd;
          uint8_t* p = image.data();
          for (uint32_t y = 0; y < h; y++) {
            *p++ = filter < 5 ? uint8_t(filter) : uint8_t(r.next_uint32() % 5);
            for (uint32_t x = 0; x < w * bpp; x++)
              *p++ = uint8_t(r.next_uint32() >> 24);
          }
          ref = image;
          reference.inverse_filter[bpp](ref.data(), bpp, bpl, h);
          opt = image;
          optimized.inverse_filter[bpp](opt.data(), bpp, bpl, h);
          if (ref != opt) {
            fprintf(stderr, "optimized inverse filter differs: w=%u bpp=%u filter=%u\n", w, bpp, filter);
            return 1;
          }
          hash = fnv1a(ref.data(), png_size, hash);
        }
        printf("p %u %u %08X\n", w, bpp, hash);
      }
    }
  }

  return 0;
}
