// Records what upstream Blend2D's compression (checksums, DEFLATE decoder and
// encoder) and unicode code returns for a deterministic corpus, as text lines
// read by tool/gen_blend2d_compression_data.dart, which writes the
// test/data/blend2d_compression_*.txt and test/data/blend2d_unicode.txt files
// checked by test/blend2d/compression_upstream_test.dart and
// test/blend2d/unicode_upstream_test.dart.
//
// The corpus generators (BLRandom based) are mirrored line by line in
// test/blend2d/compression_corpus.dart.
//
//   compression_dump checksum|encoder|decoder|unicode|bench|proof
//
// Built by tool/upstream_blend2d_compression/build.sh.

#include <blend2d/blend2d.h>
#include <blend2d/core/api-internal_p.h>
#include <blend2d/core/array.h>
#include <blend2d/core/array_p.h>
#include <blend2d/core/random.h>
#include <blend2d/compression/checksum_p.h>
#include <blend2d/compression/deflatedecoder_p.h>
#include <blend2d/compression/deflatedefs_p.h>
#include <blend2d/compression/deflateencoder_p.h>
#include <blend2d/unicode/unicode_p.h>

#include <chrono>
#include <signal.h>
#include <unistd.h>
#include <new>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>

using namespace bl::Compression;

typedef std::vector<uint8_t> Bytes;

// Hash
// ====

static uint32_t fnv32(const uint8_t* p, size_t n) {
  uint32_t h = 0x811C9DC5u;
  for (size_t i = 0; i < n; i++) {
    h ^= p[i];
    h *= 0x01000193u;
  }
  return h;
}

static std::string hex(const uint8_t* p, size_t n) {
  static const char d[] = "0123456789abcdef";
  std::string s;
  for (size_t i = 0; i < n; i++) {
    s += d[p[i] >> 4];
    s += d[p[i] & 15];
  }
  return s;
}

// Corpus (mirrored by test/blend2d/compression_corpus.dart)
// =========================================================

// `append_random_bytes()` of blend2d/compression/deflate_test.cpp.
static void append_random_bytes(Bytes& out, BLRandom& rnd, size_t n, uint32_t random_mode) {
  size_t base = out.size();
  out.resize(base + n);
  uint8_t* dst_data = out.data() + base;
  uint8_t* dst_ptr = dst_data;
  size_t i = n;

  switch (random_mode) {
    case 0: {
      while (i >= 4) {
        uint32_t cat = rnd.next_uint32();
        size_t pos = size_t(dst_ptr - dst_data);
        if ((cat & 0x7) == 0x7 && pos > 16) {
          size_t offset = (size_t((cat >> 16)) % bl_min<size_t>(pos, 32767)) + 1;
          size_t length = bl_max<size_t>((((cat >> 8) & 0xFF) + 3) % i, 3u);
          size_t end = i - length;
          while (i != end) {
            dst_ptr[0] = dst_ptr[-intptr_t(offset)];
            dst_ptr++;
            i--;
          }
          continue;
        }
        else {
          uint32_t val = rnd.next_uint32();
          if (cat & 0x80000000)
            val = (val & 0xFFu) * 0x01010101u;
          memcpy(dst_ptr, &val, 4);
          dst_ptr += 4;
          i -= 4;
        }
      }
      if (i) {
        uint32_t val = rnd.next_uint32();
        memcpy(dst_ptr, &val, i);
      }
      break;
    }
    case 1: {
      while (i >= 8) {
        uint64_t val = rnd.next_uint64() & 0x0F0F0F0F0F0F0F0Fu;
        memcpy(dst_ptr, &val, 8);
        dst_ptr += 8;
        i -= 8;
      }
      if (i) {
        uint64_t val = rnd.next_uint64() & 0x0F0F0F0F0F0F0F0Fu;
        memcpy(dst_ptr, &val, i);
      }
      break;
    }
    case 2: {
      while (i >= 8) {
        uint64_t val = (rnd.next_uint64() & 0x0101010101010101u) * 0xFFu;
        memcpy(dst_ptr, &val, 8);
        dst_ptr += 8;
        i -= 8;
      }
      if (i) {
        uint64_t val = (rnd.next_uint64() & 0x0101010101010101u) * 0xFFu;
        memcpy(dst_ptr, &val, i);
      }
      break;
    }
    case 3: {
      memset(dst_ptr, 0, i);
      break;
    }
  }
}

static const char* kWords[] = {
  "the", "quick", "brown", "fox", "jumps", "over", "lazy", "dog", "blend2d", "deflate",
  "compression", "of", "a", "an", "is", "pixel", "image", "path", "stroke", "fill",
  "context", "Huffman", "literal", "match", "offset", "length", "window", "block", "zlib", "png"
};
static constexpr uint32_t kWordCount = sizeof(kWords) / sizeof(kWords[0]);

static void gen(Bytes& out, const std::string& kind, size_t n, uint64_t seed);

static void gen_mixed(Bytes& out, size_t n, uint64_t seed) {
  static const char* kinds[] = { "rnd", "text", "zero", "rep", "nib", "two" };
  size_t base = out.size();
  uint32_t seg = 0;
  while (out.size() - base < n) {
    size_t seg_n = bl_min<size_t>(12000u + size_t((seed + seg) % 7u) * 1000u, n - (out.size() - base));
    Bytes tmp;
    gen(tmp, kinds[(seg + seed) % 6u], seg_n, seed * 31u + seg);
    out.insert(out.end(), tmp.begin(), tmp.end());
    seg++;
  }
}

static void gen(Bytes& out, const std::string& kind, size_t n, uint64_t seed) {
  if (kind == "rep" || kind == "nib" || kind == "two" || kind == "zero") {
    BLRandom rnd(seed);
    uint32_t mode = kind == "rep" ? 0 : kind == "nib" ? 1 : kind == "two" ? 2 : 3;
    append_random_bytes(out, rnd, n, mode);
  }
  else if (kind == "rnd") {
    BLRandom rnd(seed);
    for (size_t i = 0; i < n; i += 8) {
      uint64_t v = rnd.next_uint64();
      for (size_t k = 0; k < 8 && i + k < n; k++)
        out.push_back(uint8_t(v >> (k * 8)));
    }
  }
  else if (kind == "seq") {
    for (size_t i = 0; i < n; i++)
      out.push_back(uint8_t(i * 17u));
  }
  else if (kind == "text") {
    BLRandom rnd(seed);
    size_t end = out.size() + n;
    while (out.size() < end) {
      uint32_t v = rnd.next_uint32();
      const char* w = kWords[v % kWordCount];
      for (size_t k = 0; w[k] && out.size() < end; k++)
        out.push_back(uint8_t(w[k]));
      if (out.size() < end)
        out.push_back(((v >> 16) % 13u) == 0 ? '\n' : ' ');
    }
  }
  else if (kind == "mixed") {
    gen_mixed(out, n, seed);
  }
  else if (kind == "litrun") {
    // test_deflate_litrunlen() of blend2d/compression/deflate_test.cpp.
    for (uint32_t i = 0; i < 2; i++)
      for (uint32_t stride = 1; stride < 251u; stride++)
        for (uint32_t multiple = 0; multiple < 251u; multiple++)
          out.push_back(uint8_t((stride * multiple) % 251u));
  }
  else {
    fprintf(stderr, "unknown kind %s\n", kind.c_str());
    exit(1);
  }
}

struct Input {
  std::string kind;
  size_t n;
  uint64_t seed;
};

// The encoder corpus (mirrored by `encoderCorpus()` in compression_corpus.dart).
static std::vector<Input> encoder_corpus() {
  std::vector<Input> v;
  static const size_t small_sizes[] = {
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 13, 15, 16, 17, 20, 21, 24, 25, 26, 30, 31, 32, 35, 36, 40,
    41, 45, 46, 50, 51, 55, 56, 60, 61, 62, 63, 64, 65, 100, 127, 128, 200, 255, 256, 257, 258,
    259, 300, 500, 1000
  };
  uint64_t seed = 1;
  for (size_t n : small_sizes) v.push_back({"rep", n, seed++});
  for (size_t n : {1, 5, 9, 13, 17, 21, 26, 31, 36, 41, 46, 51, 56, 61, 62, 64, 100, 1000}) v.push_back({"text", size_t(n), seed++});
  for (size_t n : {3, 30, 61, 64, 300, 5000}) v.push_back({"two", size_t(n), seed++});
  for (size_t n : {7, 63, 700, 7000}) v.push_back({"nib", size_t(n), seed++});
  for (size_t n : {1, 10, 61, 258, 259, 1000, 65535, 65536, 70000}) v.push_back({"zero", size_t(n), seed++});
  for (size_t n : {1, 61, 1000, 65535, 65536, 65537, 70000}) v.push_back({"rnd", size_t(n), seed++});
  for (size_t n : {256, 4096, 40000}) v.push_back({"seq", size_t(n), seed++});
  for (size_t n : {10000, 10001, 32767, 32768, 32769, 50000, 100000}) v.push_back({"rep", size_t(n), seed++});
  for (size_t n : {20000, 70000}) v.push_back({"text", size_t(n), seed++});
  for (size_t n : {60000, 130000}) v.push_back({"mixed", size_t(n), seed++});
  v.push_back({"nib", 100000, seed++});
  v.push_back({"two", 100000, seed++});
  v.push_back({"litrun", 125500, 0});
  return v;
}

// Inputs above kEncoderSoftMaxBlockLength, encoded at a few levels only.
static std::vector<Input> encoder_large_corpus() {
  return std::vector<Input>{{"mixed", 330000, 1001}, {"rep", 310000, 1002}};
}

static const uint32_t kLargeLevels[] = {1, 5, 8, 12};

// Checksums
// =========

static void dump_checksum() {
  const size_t kSize = 70000;
  Bytes bufs[3];
  gen(bufs[0], "rnd", kSize, 1);
  bufs[1].assign(kSize, 0xFF);
  gen(bufs[2], "seq", kSize, 0);

  std::vector<size_t> sizes;
  for (size_t s = 0; s <= 40; s++) sizes.push_back(s);
  for (size_t s = 41; s < kSize - 8; s += s / 8 + 1) sizes.push_back(s);
  for (size_t s : {5551, 5552, 5553, 11103, 11104, 11105, 65536, 69992}) sizes.push_back(size_t(s));

  for (uint32_t b = 0; b < 3; b++) {
    for (size_t s : sizes) {
      size_t offset = s % 8;
      const uint8_t* p = bufs[b].data() + offset;
      uint32_t a = Checksum::adler32(p, s);
      uint32_t c = Checksum::crc32(p, s);
      uint32_t ar = Checksum::adler32_update_ref(Checksum::kAdler32Initial, p, s);
      uint32_t cr = Checksum::crc32_finalize(Checksum::crc32_update_ref(Checksum::kCrc32Initial, p, s));
      if (a != ar || c != cr) {
        fprintf(stderr, "checksum mismatch between upstream variants\n");
        exit(1);
      }
      printf("A %u %zu %zu %08x %08x\n", b, offset, s, a, c);
    }
  }
}

// Encoder
// =======

static Bytes encode(const Bytes& input, Deflate::FormatType format, uint32_t level, BLResult* result_out) {
  Deflate::Encoder encoder;
  BLArray<uint8_t> encoded;
  encoder.init(format, level);
  BLResult r = encoder.compress(encoded, BL_MODIFY_OP_APPEND_GROW, BLDataView{input.data(), input.size()});
  if (result_out) *result_out = r;
  return Bytes(encoded.data(), encoded.data() + encoded.size());
}

static void dump_encoder_line(const Input& in, const char* fmt_name, Deflate::FormatType format, const uint32_t* levels, size_t level_count) {
  Bytes input;
  gen(input, in.kind, in.n, in.seed);

  printf("E %s %zu %llu %s", in.kind.c_str(), in.n, (unsigned long long)in.seed, fmt_name);
  for (size_t i = 0; i < level_count; i++) {
    BLResult r;
    Bytes out = encode(input, format, levels[i], &r);
    printf(" %u:%x:%zu:%08x", levels[i], r, out.size(), fnv32(out.data(), out.size()));
    if (out.size() <= 24)
      printf(":%s", hex(out.data(), out.size()).c_str());
  }
  printf("\n");
}

static void dump_encoder() {
  uint32_t all_levels[13];
  for (uint32_t i = 0; i < 13; i++) all_levels[i] = i;

  // Empty input.
  {
    Deflate::Encoder encoder;
    BLArray<uint8_t> encoded;
    encoder.init(Deflate::FormatType::kRaw, 6);
    BLResult r = encoder.compress(encoded, BL_MODIFY_OP_APPEND_GROW, BLDataView{nullptr, 0});
    printf("Z %x %zu\n", r, encoded.size());
  }

  std::vector<Input> corpus = encoder_corpus();
  for (size_t i = 0; i < corpus.size(); i++) {
    dump_encoder_line(corpus[i], "raw", Deflate::FormatType::kRaw, all_levels, 13);
    if (i % 5 == 0)
      dump_encoder_line(corpus[i], "zlib", Deflate::FormatType::kZlib, all_levels, 13);
  }

  for (const Input& in : encoder_large_corpus())
    dump_encoder_line(in, "raw", Deflate::FormatType::kRaw, kLargeLevels, 4);
}

// Decoder
// =======

struct DecodeResult {
  BLResult result;
  size_t size;
  uint32_t hash;
  size_t capacity;
};

// Decodes `data` in chunks of `chunk_size` (0 = whole) with a decoder placed
// at the start of a buffer filled with `poison` (to detect reads past the
// decoder object, see the DEVIATION note of deflatedecoderfast.dart).
static DecodeResult decode_with(const uint8_t* data, size_t size, Deflate::FormatType format, size_t chunk_size,
                                uint8_t poison, size_t never_realloc_capacity) {
  const size_t kPoisonSize = 512 * 1024;
  void* mem = malloc(sizeof(Deflate::Decoder) + kPoisonSize);
  memset(mem, poison, sizeof(Deflate::Decoder) + kPoisonSize);
  Deflate::Decoder* decoder = new(mem) Deflate::Decoder();

  BLArray<uint8_t> output;
  BLResult r;
  if (never_realloc_capacity != SIZE_MAX) {
    output.reserve(never_realloc_capacity);
    decoder->init(format, Deflate::DecoderOptions::kNeverReallocOutputBuffer);
  }
  else {
    decoder->init(format);
  }

  if (chunk_size == 0) {
    r = decoder->decode(output, BLDataView{data, size});
  }
  else {
    size_t i = 0;
    for (;;) {
      size_t n = bl_min(size - i, chunk_size);
      r = decoder->decode(output, BLDataView{data + i, n});
      if (r != BL_ERROR_DATA_TRUNCATED)
        break;
      i += n;
      if (i >= size)
        break;
    }
  }

  DecodeResult res{r, output.size(), fnv32(output.data(), output.size()), output.capacity()};
  decoder->~Decoder();
  free(mem);
  return res;
}

static void print_decode(const char* prefix, const uint8_t* data, size_t size, Deflate::FormatType format,
                         size_t chunk_size, size_t never_realloc_capacity = SIZE_MAX) {
  DecodeResult a = decode_with(data, size, format, chunk_size, 0xFF, never_realloc_capacity);
  DecodeResult b = decode_with(data, size, format, chunk_size, 0x00, never_realloc_capacity);
  // 'U' marks a decode whose result depends on memory past the decoder (upstream reads out of bounds).
  bool ub = a.result != b.result || a.size != b.size || a.hash != b.hash;
  printf("%s %x %zu %08x%s\n", prefix, a.result, a.size, a.hash, ub ? " U" : "");
}

struct StreamSpec {
  Input input;
  uint32_t level;
  Deflate::FormatType format;
};

// Mirrored by `decoderStreams()` in compression_corpus.dart.
static std::vector<StreamSpec> decoder_streams() {
  using F = Deflate::FormatType;
  return std::vector<StreamSpec>{
    {{"rep", 1000, 1}, 6, F::kRaw},
    {{"text", 5000, 2}, 1, F::kRaw},
    {{"text", 5000, 2}, 0, F::kRaw},
    {{"rep", 50000, 3}, 9, F::kZlib},
    {{"mixed", 60000, 4}, 5, F::kRaw},
    {{"two", 3000, 5}, 12, F::kRaw},
    {{"zero", 70000, 6}, 1, F::kZlib},
    {{"rnd", 2000, 7}, 6, F::kRaw},
    {{"nib", 20000, 8}, 8, F::kRaw},
    {{"rep", 300, 9}, 3, F::kZlib},
    {{"text", 200, 10}, 12, F::kZlib},
    {{"seq", 4096, 11}, 4, F::kRaw},
    {{"text", 40, 12}, 2, F::kRaw},
    {{"rep", 100000, 13}, 7, F::kRaw},
  };
}

static void dump_decoder() {
  std::vector<StreamSpec> streams = decoder_streams();

  for (size_t si = 0; si < streams.size(); si++) {
    const StreamSpec& spec = streams[si];
    Bytes input;
    gen(input, spec.input.kind, spec.input.n, spec.input.seed);
    Bytes stream = encode(input, spec.format, spec.level, nullptr);
    const char* fmt = spec.format == Deflate::FormatType::kZlib ? "zlib" : "raw";

    printf("S %zu %s %zu %llu %u %s %zu %08x\n", si, spec.input.kind.c_str(), spec.input.n,
           (unsigned long long)spec.input.seed, spec.level, fmt, stream.size(), fnv32(stream.data(), stream.size()));

    char prefix[128];
    size_t size = stream.size();

    // Whole and chunked decoding of the intact stream.
    for (size_t chunk : {size_t(0), size_t(1), size_t(3), size_t(64), size_t(1000)}) {
      snprintf(prefix, sizeof(prefix), "D %zu C %zu", si, chunk);
      print_decode(prefix, stream.data(), size, spec.format, chunk);
    }

    // Exact and too small capacity with kNeverReallocOutputBuffer.
    for (size_t cap : {input.size(), input.size() > 0 ? input.size() - 1 : 0}) {
      snprintf(prefix, sizeof(prefix), "D %zu N %zu", si, cap);
      print_decode(prefix, stream.data(), size, spec.format, 0, cap);
    }

    BLRandom rnd(si * 1000u + 7u);

    // Truncations.
    std::vector<size_t> lengths;
    for (size_t l = 0; l <= bl_min<size_t>(size, 16); l++) lengths.push_back(l);
    for (uint32_t k = 0; k < 24; k++) lengths.push_back(size_t(rnd.next_uint32() % uint32_t(size)));
    lengths.push_back(size - 1);
    for (size_t l : lengths) {
      snprintf(prefix, sizeof(prefix), "D %zu T %zu", si, l);
      print_decode(prefix, stream.data(), l, spec.format, 0);
    }

    // Bit flips.
    for (uint32_t k = 0; k < 40; k++) {
      size_t bit = size_t(rnd.next_uint32() % uint32_t(size * 8));
      Bytes s = stream;
      s[bit >> 3] ^= uint8_t(1u << (bit & 7));
      snprintf(prefix, sizeof(prefix), "D %zu F %zu", si, bit);
      print_decode(prefix, s.data(), s.size(), spec.format, 0);
    }

    // Byte replacements (also decoded in chunks of 7 bytes).
    for (uint32_t k = 0; k < 16; k++) {
      uint32_t v = rnd.next_uint32();
      size_t pos = size_t(v % uint32_t(size));
      uint8_t b = uint8_t(v >> 24);
      Bytes s = stream;
      s[pos] = b;
      snprintf(prefix, sizeof(prefix), "D %zu B %zu %u", si, pos, b);
      print_decode(prefix, s.data(), s.size(), spec.format, 0);
      snprintf(prefix, sizeof(prefix), "D %zu b %zu %u", si, pos, b);
      print_decode(prefix, s.data(), s.size(), spec.format, 7);
    }
  }

  // Garbage streams.
  for (uint32_t k = 0; k < 120; k++) {
    size_t n = k < 100 ? size_t(k * 3) : size_t(1000u + (k - 100u) * 997u);
    Bytes g;
    gen(g, "rnd", n, 5000u + k);
    for (uint32_t f = 0; f < 2; f++) {
      Deflate::FormatType format = f ? Deflate::FormatType::kZlib : Deflate::FormatType::kRaw;
      char prefix[128];
      snprintf(prefix, sizeof(prefix), "G %u %s", k, f ? "zlib" : "raw");
      print_decode(prefix, g.data(), g.size(), format, 0);
    }
  }
}

// Unicode
// =======

// Mirrored by `unicodeInput()` in compression_corpus.dart.
static Bytes unicode_input(const std::string& kind, size_t n, uint64_t seed) {
  BLRandom rnd(seed);
  Bytes out;
  auto put_u8 = [&](uint32_t cp) {
    if (cp < 0x80) { out.push_back(uint8_t(cp)); }
    else if (cp < 0x800) { out.push_back(uint8_t(0xC0 | (cp >> 6))); out.push_back(uint8_t(0x80 | (cp & 63))); }
    else if (cp < 0x10000) { out.push_back(uint8_t(0xE0 | (cp >> 12))); out.push_back(uint8_t(0x80 | ((cp >> 6) & 63))); out.push_back(uint8_t(0x80 | (cp & 63))); }
    else { out.push_back(uint8_t(0xF0 | (cp >> 18))); out.push_back(uint8_t(0x80 | ((cp >> 12) & 63))); out.push_back(uint8_t(0x80 | ((cp >> 6) & 63))); out.push_back(uint8_t(0x80 | (cp & 63))); }
  };
  auto put_u16 = [&](uint32_t u) { out.push_back(uint8_t(u)); out.push_back(uint8_t(u >> 8)); };
  auto put_u32 = [&](uint32_t u) { for (uint32_t k = 0; k < 4; k++) out.push_back(uint8_t(u >> (k * 8))); };

  while (out.size() < n) {
    uint32_t v = rnd.next_uint32();
    uint32_t w = v >> 8;
    if (kind == "u8" || kind == "u8v") {
      uint32_t t = kind == "u8" ? v % 16u : v % 13u;
      if (t < 6) put_u8(w & 0x7F);
      else if (t < 9) put_u8(0x80 + (w % 0x780u));
      else if (t < 11) put_u8(0x800 + (w % 0xF800u));
      else if (t < 13) put_u8(0x10000 + (w % 0x100000u));
      else if (t == 13) out.push_back(uint8_t(w));
      else if (t == 14) { out.push_back(uint8_t(0xC0 | (w & 1))); out.push_back(uint8_t(0x80 | ((w >> 1) & 0x3F))); }
      else out.push_back(uint8_t((w & 1) ? 0xE0 | ((w >> 1) & 0xF) : 0xF0 | ((w >> 1) & 0x7)));
    }
    else if (kind == "u16" || kind == "u16v") {
      uint32_t t = kind == "u16" ? v % 8u : v % 5u;
      if (t < 4) { uint32_t cp = w % 0xF800u; if (cp >= 0xD800) cp += 0x800; put_u16(cp); }
      else if (t == 4) { uint32_t cp = 0x10000 + (w % 0x100000u) - 0x10000; put_u16(0xD800 | (cp >> 10)); put_u16(0xDC00 | (cp & 0x3FF)); }
      else if (t == 5) put_u16(0xD800 | (w & 0x3FF));
      else if (t == 6) put_u16(0xDC00 | (w & 0x3FF));
      else put_u16(w & 0xFFFF);
    }
    else if (kind == "u32" || kind == "u32v") {
      uint32_t t = kind == "u32" ? v % 8u : v % 5u;
      if (t < 4) { uint32_t cp = w % 0xF800u; if (cp >= 0xD800) cp += 0x800; put_u32(cp); }
      else if (t == 4) put_u32(0x10000 + (w % 0x100000u));
      else if (t == 5) put_u32(0xD800 + (w % 0x800u));
      else if (t == 6) put_u32(0x110000 + w);
      else put_u32(rnd.next_uint32());
    }
    else {
      out.push_back(uint8_t(w));
    }
  }
  out.resize(n);
  return out;
}

static uint32_t unicode_kind_encoding(const std::string& kind) {
  if (kind == "u8" || kind == "u8v") return BL_TEXT_ENCODING_UTF8;
  if (kind == "u16" || kind == "u16v") return BL_TEXT_ENCODING_UTF16;
  if (kind == "u32" || kind == "u32v") return BL_TEXT_ENCODING_UTF32;
  return BL_TEXT_ENCODING_LATIN1;
}

static void dump_unicode() {
  static const char* kinds[] = { "u8", "u8v", "u16", "u16v", "u32", "u32v", "l1" };
  static const size_t sizes[] = { 0, 1, 2, 3, 5, 8, 13, 31, 100 };
  static const size_t dst_sizes[] = { 0, 3, 7, 16, 1024 };

  uint64_t seed = 1;
  for (const char* kind : kinds) {
    for (size_t n : sizes) {
      Bytes in = unicode_input(kind, n, seed);
      uint32_t src_enc = unicode_kind_encoding(kind);

      for (uint32_t enc = 0; enc <= 4; enc++) {
        bl::Unicode::ValidationState vs;
        BLResult r = bl::Unicode::bl_validate_unicode(in.data(), in.size(), BLTextEncoding(enc), vs);
        printf("V %s %zu %llu %u %x %zu %zu %zu\n", kind, n, (unsigned long long)seed, enc, r, vs.utf8_index, vs.utf16_index, vs.utf32_index);
      }

      for (uint32_t dst_enc = 0; dst_enc <= 4; dst_enc++) {
        for (size_t dst_size : dst_sizes) {
          std::vector<uint8_t> dst(dst_size + 16, 0xEE);
          bl::Unicode::ConversionState cs;
          BLResult r = bl::Unicode::convert_unicode(dst.data(), dst_size, dst_enc, in.data(), in.size(), src_enc, cs);
          printf("C %s %zu %llu %u %zu %x %zu %zu %s\n", kind, n, (unsigned long long)seed, dst_enc, dst_size, r,
                 cs.dst_index, cs.src_index, hex(dst.data(), bl_min<size_t>(cs.dst_index, dst_size)).c_str());
        }
      }
      seed++;
    }
  }
}

// Bench
// =====

static double now_sec() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

static void dump_bench() {
  static const Input inputs[] = { {"text", 4000000, 1}, {"mixed", 4000000, 2}, {"rep", 4000000, 3} };
  for (const Input& in : inputs) {
    Bytes input;
    gen(input, in.kind, in.n, in.seed);
    for (uint32_t level : {0u, 1u, 4u, 6u, 8u, 12u}) {
      Bytes enc;
      double best_enc = 1e9;
      for (uint32_t rep = 0; rep < 3; rep++) {
        double t0 = now_sec();
        enc = encode(input, Deflate::FormatType::kRaw, level, nullptr);
        best_enc = bl_min(best_enc, now_sec() - t0);
      }
      double best_dec = 1e9;
      for (uint32_t rep = 0; rep < 5; rep++) {
        BLArray<uint8_t> out;
        Deflate::Decoder decoder;
        decoder.init(Deflate::FormatType::kRaw);
        double t0 = now_sec();
        decoder.decode(out, BLDataView{enc.data(), enc.size()});
        best_dec = bl_min(best_dec, now_sec() - t0);
      }
      printf("%-6s level=%2u ratio=%6.3f encode=%8.1f MB/s decode=%8.1f MB/s\n", in.kind.c_str(), level,
             double(enc.size()) / double(input.size()), double(input.size()) / best_enc / 1e6, double(input.size()) / best_dec / 1e6);
    }
  }
  Bytes buf;
  gen(buf, "rnd", 16 * 1024 * 1024, 1);
  double t0 = now_sec();
  uint32_t a = Checksum::adler32(buf.data(), buf.size());
  double t1 = now_sec();
  uint32_t c = Checksum::crc32(buf.data(), buf.size());
  double t2 = now_sec();
  printf("adler32=%08x %8.1f MB/s crc32=%08x %8.1f MB/s\n", a, double(buf.size()) / (t1 - t0) / 1e6, c, double(buf.size()) / (t2 - t1) / 1e6);
}

// Proofs of upstream bugs (see the DEVIATION notes of the Dart port)
// ==================================================================

static void dump_proof() {
  // 1. Encoder::compress() appending to a non-empty array truncates the array to the stream size.
  {
    Deflate::Encoder encoder;
    encoder.init(Deflate::FormatType::kRaw, 6);
    BLArray<uint8_t> dst;
    for (uint32_t i = 0; i < 100; i++) dst.append(uint8_t(i));
    Bytes input;
    gen(input, "text", 1000, 1);
    BLResult r = encoder.compress(dst, BL_MODIFY_OP_APPEND_GROW, BLDataView{input.data(), input.size()});
    Bytes alone = encode(input, Deflate::FormatType::kRaw, 6, nullptr);
    printf("compress-append: result=%x prefix=100 stream=%zu array.size()=%zu (expected %zu)\n", r, alone.size(), dst.size(), 100 + alone.size());
  }

  // 2. The fast decode loop indexes `offset_decode_table` with the 16-bit payload of an invalid offset symbol (30).
  //    Static Huffman block: 300 literals 'a', then length symbol 257 (len 3) and offset symbol 30.
  {
    Bytes s;
    uint64_t bw = 0; uint32_t bl = 0;
    auto put = [&](uint32_t bits, uint32_t n) { bw |= uint64_t(bits) << bl; bl += n; while (bl >= 8) { s.push_back(uint8_t(bw)); bw >>= 8; bl -= 8; } };
    auto rev = [](uint32_t code, uint32_t n) { uint32_t r = 0; for (uint32_t i = 0; i < n; i++) r |= ((code >> i) & 1u) << (n - 1 - i); return r; };
    put(1, 1); put(1, 2);                                        // BFINAL=1, BTYPE=static.
    for (uint32_t i = 0; i < 300; i++) put(rev(0x30 + 'a', 8), 8); // literal 'a' (8-bit code 0x30 + 0x61).
    put(rev(1, 7), 7);                                           // symbol 257 (7-bit code 0000001).
    put(rev(30, 5), 5);                                          // offset symbol 30 (invalid).
    for (uint32_t i = 0; i < 400; i++) put(rev(0x30 + 'b', 8), 8);
    put(0, 7);                                                   // end of block.
    if (bl) s.push_back(uint8_t(bw));

    for (uint8_t poison : {uint8_t(0xFF), uint8_t(0x00), uint8_t(0x5A)}) {
      DecodeResult r = decode_with(s.data(), s.size(), Deflate::FormatType::kRaw, 0, poison, SIZE_MAX);
      printf("offset-symbol-30 (fast loop) poison=%02x: result=%x size=%zu hash=%08x\n", poison, r.result, r.size, r.hash);
    }
    // In chunks of 1 byte the tail loops decode the same stream.
    DecodeResult r = decode_with(s.data(), s.size(), Deflate::FormatType::kRaw, 1, 0x00, SIZE_MAX);
    printf("offset-symbol-30 (tail loops): result=%x size=%zu hash=%08x\n", r.result, r.size, r.hash);
    printf("offset-symbol-30 stream: size=%zu hash=%08x\n", s.size(), fnv32(s.data(), s.size()));
  }

  // 3. Decoder::decode() called again after the stream was decoded (state kDone): `case kDone` breaks to
  //    `NotEnoughOutputBytes`, which reserves the same capacity again and loops forever (unless the decoder
  //    was initialized with kNeverReallocOutputBuffer, which returns BL_ERROR_OUT_OF_MEMORY).
  {
    Bytes input;
    gen(input, "text", 1000, 1);
    Bytes stream = encode(input, Deflate::FormatType::kRaw, 6, nullptr);

    Deflate::Decoder decoder;
    decoder.init(Deflate::FormatType::kRaw, Deflate::DecoderOptions::kNeverReallocOutputBuffer);
    BLArray<uint8_t> out;
    out.reserve(input.size());
    BLResult r1 = decoder.decode(out, BLDataView{stream.data(), stream.size()});
    BLResult r2 = decoder.decode(out, BLDataView{stream.data(), stream.size()});
    printf("decode-after-done (never realloc): first=%x second=%x\n", r1, r2);

    fflush(stdout);
    signal(SIGALRM, [](int) { printf("decode-after-done: still running after 2 seconds (infinite loop)\n"); fflush(stdout); _exit(0); });
    alarm(2);
    Deflate::Decoder decoder2;
    decoder2.init(Deflate::FormatType::kRaw);
    BLArray<uint8_t> out2;
    r1 = decoder2.decode(out2, BLDataView{stream.data(), stream.size()});
    r2 = decoder2.decode(out2, BLDataView{stream.data(), stream.size()});
    alarm(0);
    printf("decode-after-done: first=%x second=%x\n", r1, r2);
  }
}

int main(int argc, char** argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: compression_dump checksum|encoder|decoder|unicode|bench|proof\n");
    return 1;
  }
  std::string mode = argv[1];
  if (mode == "checksum") dump_checksum();
  else if (mode == "encoder") dump_encoder();
  else if (mode == "decoder") dump_decoder();
  else if (mode == "unicode") dump_unicode();
  else if (mode == "bench") dump_bench();
  else if (mode == "proof") dump_proof();
  else { fprintf(stderr, "unknown mode\n"); return 1; }
  return 0;
}
