// Records what upstream Blend2D's JPEG decoder (blend2d/codec/jpeg*) computes
// for the fixtures in test/data/blend2d_codec/jpeg_*.jpg and deterministic
// mutations of them; test/blend2d/codec_jpeg_test.dart recomputes every line
// with the port (lib/src/blend2d/codec/jpeg*.dart). Output:
// test/data/blend2d_codec_jpeg.txt (`dart run tool/gen_blend2d_data.dart
// <build-dir> codec_jpeg`, run from the repository root - the fixtures are
// read from test/data/blend2d_codec/).
//
// Line format (fields separated by one space):
//
//   d <case> <size> <info-result> <w> <h> <depth> <planes> <frames> <flags>
//     <format> <compression> <density-w-bits> <density-h-bits>
//     <frame-result> <image-format> <hash> <second-frame-result>
//
// - <case> is `<fixture>` (the whole file), `<fixture>@t<n>` (truncated to n
//   bytes) or `<fixture>@c<seed>` (corrupted, see `corrupt()`).
// - The info fields come from `BLImageDecoder::read_info()`; density values
//   are the bit patterns of the doubles (%016llX).
// - <hash> is FNV-1a 32 (offset 0x811C9DC5, prime 0x01000193) over the rows
//   of the decoded image (`w * 4` bytes of each row, top to bottom), 0 when
//   read_frame() failed. <second-frame-result> is the result of a second
//   read_frame() call on the same decoder.
//
// Inputs are copied into a buffer of `size + 16` bytes; the 16 bytes after
// the input are `FF D9` followed by zeros. Upstream reads past the end of
// the input after a restart marker when the data is truncated (see section
// `restart_overread` and the DEVIATION in jpegcodec.dart); the padding makes
// that read stop exactly at the end of the input, which is what the port
// does. No other case reads past the input.
//
// Sections:
//   fixtures         - every fixture decoded whole.
//   truncated        - truncations of every fixture.
//   corrupted        - byte corruptions of every fixture (LCG, see below).
//   inspect          - BLImageCodec::inspect_data() of the JPEG codec.
//   restart_overread - proof of the read past the end of the input: the same
//                      truncated inputs decoded with two different paddings
//                      give different results upstream. Also confirmed with
//                      an AddressSanitizer build (Release, the library and a
//                      driver with -fsanitize=address) decoding
//                      jpeg_b420rst1_64x48.jpg truncated to 1525 bytes from
//                      an exactly sized malloc() block: "heap-buffer-overflow
//                      ... READ of size 1 ... in DecoderBitReader::refill()
//                      jpeghuffman_p.h:136 ... 0 bytes after 1525-byte
//                      region". Debug builds of upstream abort on every file
//                      with restart markers (BL_ASSERT in
//                      DecoderBitReader::advance(), jpeghuffman_p.h:119).
//
// Uninitialized memory (`--------` hashes): jpeg_b420nonint_33x31 is a
// baseline file with one scan per component; for a non-interleaved scan
// `decoder_process_stream()` advances a baseline run by
// `advance[0] + (sf_h * 8 - 1) * stride` at the end of a row of MCUs, which
// only reaches the next block row when `mcu_w * 8 == stride` - not the case
// for the luma plane of a 4:2:0 image whose width isn't a multiple of 16, so
// rows of blocks are written at shifted positions and some blocks of the
// plane are never written (the port keeps this behavior; its planes start
// zeroed).
//
// `codec_jpeg_dump bench <file> <iterations>` prints the decode time.

#include <blend2d/core/api-build_p.h>
#include <blend2d/core/image.h>
#include <blend2d/core/imagecodec.h>
#include <blend2d/core/imagedecoder.h>

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <string>
#include <vector>

// Fixtures (test/data/blend2d_codec/<name>.jpg). Keep in sync with the order
// of the data file (the Dart test reads the names from it).
static const char* kFixtures[] = {
  "jpeg_b444_33x31", "jpeg_b420_33x31", "jpeg_b420_64x48", "jpeg_b422_33x31",
  "jpeg_b440_33x31", "jpeg_b411_33x31", "jpeg_b311_17x9", "jpeg_b421_40x40",
  "jpeg_b420_17x9", "jpeg_b420_7x5", "jpeg_b444_1x1", "jpeg_b420_1x1",
  "jpeg_b420opt_64x48", "jpeg_b444q100_17x9", "jpeg_gray_33x31",
  "jpeg_gray_7x5", "jpeg_gray_1x1", "jpeg_pgray_40x40", "jpeg_p420_33x31",
  "jpeg_p444_33x31", "jpeg_p422_17x9", "jpeg_p420_64x48", "jpeg_p420_7x5",
  "jpeg_b420rst1_64x48", "jpeg_b444rst2b_33x31", "jpeg_grayrst1b_17x9",
  "jpeg_p420rst1_64x48", "jpeg_p444rst3b_33x31", "jpeg_b420nonint_33x31",
  "jpeg_b444nonint_17x9", "jpeg_q16_17x9", "jpeg_arith_17x9",
  "jpeg_cmyk_17x9", "jpeg_sips_33x31", "jpeg_dpi_17x9", "jpeg_dpcm_17x9",
  "jpeg_dbad_17x9", "jpeg_leaves"
};

// Deterministic generator shared with the Dart test.
struct Lcg {
  uint32_t s;
  explicit Lcg(uint32_t seed) : s(seed) {}
  uint32_t next() { s = s * 1664525u + 1013904223u; return s; }
};

// Output is collected first (see `main()`).
static std::string out;

static void emit(const char* fmt, ...) {
  char buf[1024];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  out += buf;
}

static uint32_t fnv1a(const uint8_t* p, size_t n, uint32_t h) {
  for (size_t i = 0; i < n; i++) {
    h ^= p[i];
    h *= 0x01000193u;
  }
  return h;
}

static std::vector<uint8_t> read_file(const std::string& path) {
  std::vector<uint8_t> v;
  FILE* f = fopen(path.c_str(), "rb");
  if (!f) {
    fprintf(stderr, "cannot open %s\n", path.c_str());
    exit(1);
  }
  uint8_t buf[4096];
  size_t n;
  while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
    v.insert(v.end(), buf, buf + n);
  fclose(f);
  return v;
}

static uint64_t bits_of(double d) {
  uint64_t u;
  memcpy(&u, &d, 8);
  return u;
}

static const uint8_t kPaddingEOI[16] = { 0xFF, 0xD9 };
static const uint8_t kPaddingZeroEOI[16] = { 0x00, 0x00, 0x00, 0x00, 0xFF, 0xD9 };

static void decode_case(const char* name, const uint8_t* src, size_t size, const uint8_t* padding = kPaddingEOI) {
  uint8_t* data = static_cast<uint8_t*>(malloc(size + 16));
  memcpy(data, src, size);
  memcpy(data + size, padding, 16);

  BLImageCodec codec;
  codec.find_by_name("JPEG");

  BLImageDecoder decoder;
  codec.create_decoder(&decoder);

  BLImageInfo info {};
  BLResult r_info = decoder.read_info(info, data, size);

  BLImage img;
  BLResult r_frame = decoder.read_frame(img, data, size);
  uint32_t hash = 0;
  uint32_t fmt = 0;
  if (r_frame == BL_SUCCESS) {
    BLImageData d;
    img.get_data(&d);
    fmt = d.format;
    hash = 0x811C9DC5u;
    for (int y = 0; y < d.size.h; y++)
      hash = fnv1a(static_cast<const uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride, size_t(d.size.w) * 4u, hash);
  }

  BLImage img2;
  BLResult r_frame2 = decoder.read_frame(img2, data, size);

  emit("d %s %zu %u %d %d %u %u %llu %u %s %s %016llX %016llX %u %u %08X %u\n",
    name, size, r_info,
    info.size.w, info.size.h, info.depth, info.plane_count,
    (unsigned long long)info.frame_count, info.flags,
    info.format[0] ? info.format : "-",
    info.compression[0] ? info.compression : "-",
    (unsigned long long)bits_of(info.density.w), (unsigned long long)bits_of(info.density.h),
    r_frame, fmt, hash, r_frame2);

  free(data);
}

// Truncation sizes of a file of `n` bytes.
static std::vector<size_t> truncations(size_t n) {
  std::vector<size_t> v;
  const size_t fixed[] = { 0, 1, 2, 3, 4, 11, 20, 64, 150, 300 };
  for (size_t f : fixed)
    if (f < n) v.push_back(f);
  for (uint32_t k = 1; k < 8; k++) {
    size_t t = n * k / 8;
    if (t > 300 && t < n) v.push_back(t);
  }
  if (n > 2) v.push_back(n - 2);
  if (n > 1) v.push_back(n - 1);
  return v;
}

// Corruption `seed`: (1 + seed % 4) bytes at LCG positions are XORed with
// non-zero LCG values.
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

static double now_sec() {
  timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return double(ts.tv_sec) + double(ts.tv_nsec) * 1e-9;
}

int main(int argc, char** argv) {
  if (argc >= 4 && strcmp(argv[1], "bench") == 0) {
    std::vector<uint8_t> file = read_file(argv[2]);
    int iterations = atoi(argv[3]);
    BLImage img;
    img.read_from_data(file.data(), file.size());
    double t0 = now_sec();
    for (int i = 0; i < iterations; i++)
      img.read_from_data(file.data(), file.size());
    double t1 = now_sec();
    double ms = (t1 - t0) * 1000.0 / iterations;
    printf("%s: %dx%d %.3f ms/image %.1f MPix/s\n", argv[2], img.width(), img.height(), ms,
      double(img.width()) * img.height() / (ms * 1000.0));
    return 0;
  }

  std::vector<std::vector<uint8_t>> files;
  for (const char* name : kFixtures)
    files.push_back(read_file(std::string("test/data/blend2d_codec/") + name + ".jpg"));

  size_t n = sizeof(kFixtures) / sizeof(kFixtures[0]);

  emit("=== fixtures\n");
  for (size_t i = 0; i < n; i++)
    decode_case(kFixtures[i], files[i].data(), files[i].size());

  emit("=== truncated\n");
  for (size_t i = 0; i < n; i++) {
    for (size_t t : truncations(files[i].size())) {
      std::string name = std::string(kFixtures[i]) + "@t" + std::to_string(t);
      decode_case(name.c_str(), files[i].data(), t);
    }
  }

  emit("=== corrupted\n");
  for (size_t i = 0; i < n; i++) {
    // The big real-world image gets fewer cases (test time on emulated
    // 32-bit hosts).
    uint32_t seeds = strcmp(kFixtures[i], "jpeg_leaves") == 0 ? 6 : 40;
    for (uint32_t seed = 0; seed < seeds; seed++) {
      std::vector<uint8_t> v = corrupt(files[i], seed);
      std::string name = std::string(kFixtures[i]) + "@c" + std::to_string(seed);
      decode_case(name.c_str(), v.data(), v.size());
    }
  }

  emit("=== inspect\n");
  {
    BLImageCodec codec;
    codec.find_by_name("JPEG");
    const uint8_t cases[][4] = {
      { 0xFF, 0xD8, 0xFF, 0xE0 }, { 0xFF, 0xD8, 0x00, 0x00 }, { 0xFF, 0xD9, 0xFF, 0x00 },
      { 0x00, 0xD8, 0xFF, 0x00 }
    };
    for (const auto& c : cases) {
      for (size_t size = 0; size <= 4; size++) {
        emit("i %02X%02X%02X%02X %zu %u\n", c[0], c[1], c[2], c[3], size, codec.inspect_data(c, size));
      }
    }
  }

  emit("=== restart_overread\n");
  {
    // Truncations of restart-marker files right after a restart marker and a
    // few bytes into the next interval: `z` lines decode with `00 00 00 00
    // FF D9` after the input instead of `FF D9` - different hashes/results
    // than the corresponding `d` lines prove that upstream reads past the
    // end of the input.
    const char* rst_files[] = { "jpeg_b420rst1_64x48", "jpeg_b444rst2b_33x31", "jpeg_p420rst1_64x48" };
    for (const char* rst : rst_files) {
      size_t idx = 0;
      while (strcmp(kFixtures[idx], rst) != 0) idx++;
      const std::vector<uint8_t>& f = files[idx];
      // Second RST marker in the file.
      size_t found = 0;
      for (size_t k = 0; k + 1 < f.size(); k++) {
        if (f[k] == 0xFF && f[k + 1] >= 0xD0 && f[k + 1] <= 0xD7 && ++found == 2) {
          for (size_t extra : { 2u, 5u, 9u }) {
            size_t t = k + extra;
            std::string name = std::string(rst) + "@t" + std::to_string(t);
            decode_case(name.c_str(), f.data(), t);
            emit("z ");
            decode_case(name.c_str(), f.data(), t, kPaddingZeroEOI);
          }
          break;
        }
      }
    }
  }

  // Pixels decoded from memory upstream never wrote depend on the content of
  // the heap. The parent process runs itself again with the allocator
  // filling allocations with garbage (macOS `MallocScribble` /
  // `MallocPreScribble`, glibc `MALLOC_PERTURB_`); lines whose hash differs
  // get `--------` as hash (the Dart test then compares everything else).
  if (getenv("CODEC_JPEG_DUMP_CHILD")) {
    fputs(out.c_str(), stdout);
    return 0;
  }

  std::string cmd = std::string("CODEC_JPEG_DUMP_CHILD=1 MallocScribble=1 MallocPreScribble=1 MALLOC_PERTURB_=170 '") + argv[0] + "' 2>/dev/null";
  FILE* child = popen(cmd.c_str(), "r");
  std::string other;
  char buf[4096];
  size_t n_read;
  while ((n_read = fread(buf, 1, sizeof(buf), child)) > 0)
    other.append(buf, n_read);
  if (pclose(child) != 0 || other.size() != out.size()) {
    fprintf(stderr, "child run failed or differs in size\n");
    return 1;
  }

  size_t a = 0;
  while (a < out.size()) {
    size_t e = out.find('\n', a);
    std::string la = out.substr(a, e - a);
    std::string lb = other.substr(a, e - a);
    if (la != lb) {
      // The hash is the second last field.
      size_t last = la.rfind(' ');
      size_t prev = la.rfind(' ', last - 1);
      if (la.substr(0, prev) != lb.substr(0, prev) || la.substr(last) != lb.substr(last)) {
        fprintf(stderr, "lines differ beyond the hash:\n%s\n%s\n", la.c_str(), lb.c_str());
        return 1;
      }
      la = la.substr(0, prev) + " --------" + la.substr(last);
    }
    fputs(la.c_str(), stdout);
    fputc('\n', stdout);
    a = e + 1;
  }
  return 0;
}
