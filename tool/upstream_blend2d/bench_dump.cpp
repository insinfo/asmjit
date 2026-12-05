// Records what upstream's bl_bench renders (blend2d-testing/bench, compiled
// verbatim into this program) for test/blend2d/bench_test.dart
// (test/data/blend2d_bench.txt).
//
// BenchApp is configured with `kArgs` (small canvas, fixed quantity,
// `--save-images`) and runs its tests with the Blend2D backend created
// without JIT (`create_blend2d_backend(0, 0xFFFFFFFF)`, "Blend2D ST [NO
// JIT]", the reference pipelines), in a temporary directory; the tables it
// prints (timings) are discarded. Each PNG file the benchmark saved is
// listed as `<file> <size> <hash>` (FNV-1a 64-bit of the file; the port's
// PNG encoder is byte-identical to upstream's), followed by the libm calls
// (`libm ...`, macOS interposition like context_dump.cpp; `cbrt()` results
// equal to the port's own are omitted, see context_tester_dump.cpp).

#include <blend2d/blend2d.h>

#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <algorithm>
#include <string>
#include <vector>

#include <blend2d-testing/bench/shape_data.cpp>
#include <blend2d-testing/commons/jsonbuilder.cpp>
#include <blend2d-testing/bench/bl_bench_backend.cpp>
#include <blend2d-testing/bench/bl_bench_backend_blend2d.cpp>
#define main bl_bench_main
#include <blend2d-testing/bench/bl_bench_app.cpp>
#undef main

// libm interposition (see context_dump.cpp)
// =========================================

struct LibmCall {
  char fn;
  double a, b, r;
};

static std::vector<LibmCall> g_calls;
static bool g_log = false;

// msun's s_cbrt.c, the `cbrt()` of the port (blCbrtImpl() in
// lib/src/blend2d/support/math.dart, pure Dart, the same on every host):
// cbrt() calls whose result equals it are not recorded (Apple's libm differs
// in ~11% of the inputs; recording only those keeps the data file small).
static double msun_cbrt(double x) {
  const uint32_t B1 = 715094163;
  const uint32_t B2 = 696219795;
  const double P0 = 1.87595182427177009643;
  const double P1 = -1.88497979543377169875;
  const double P2 = 1.621429720105354466140;
  const double P3 = -0.758397934778766047437;
  const double P4 = 0.145996192886612446982;

  uint64_t bits;
  memcpy(&bits, &x, 8);
  uint32_t hx = uint32_t(bits >> 32);
  uint32_t low = uint32_t(bits);
  uint32_t sign = hx & 0x80000000u;
  hx ^= sign;
  if (hx >= 0x7ff00000u) return x + x;

  double t;
  uint64_t u;
  if (hx < 0x00100000u) {
    if ((hx | low) == 0) return x;
    u = uint64_t(0x43500000u) << 32;
    memcpy(&t, &u, 8);
    t *= x;
    memcpy(&u, &t, 8);
    uint32_t high = uint32_t(u >> 32);
    u = uint64_t(sign | ((high & 0x7fffffffu) / 3 + B2)) << 32;
    memcpy(&t, &u, 8);
  }
  else {
    u = uint64_t(sign | (hx / 3 + B1)) << 32;
    memcpy(&t, &u, 8);
  }

  double r = (t * t) * (t / x);
  t = t * ((P0 + r * (P1 + r * P2)) + ((r * r) * r) * (P3 + r * P4));

  memcpy(&u, &t, 8);
  u = (u + 0x80000000u) & 0xffffffffc0000000ull;
  memcpy(&t, &u, 8);

  double s = t * t;
  r = x / s;
  double w = t + t;
  r = (r - t) / (w + r);
  t = t + t * r;
  return t;
}

static void record_call(const LibmCall& c) {
  if (c.fn == 'b') {
    double m = msun_cbrt(c.a);
    if (memcmp(&m, &c.r, 8) == 0)
      return;
  }
  for (const LibmCall& u : g_calls) {
    if (u.fn == c.fn && memcmp(&u.a, &c.a, 8) == 0 && memcmp(&u.b, &c.b, 8) == 0)
      return;
  }
  g_calls.push_back(c);
}

#if defined(__APPLE__)
static void* libsystem() {
  static void* h = dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
  return h;
}

typedef double (*F1)(double);
typedef double (*F2)(double, double);

#define BL_DUMP_F1(NAME, CH)                                       \
  extern "C" double NAME(double x) {                               \
    static F1 f = (F1)dlsym(libsystem(), #NAME);                   \
    double r = f(x);                                               \
    if (g_log) record_call(LibmCall{CH, x, 0.0, r});               \
    return r;                                                      \
  }

#define BL_DUMP_F2(NAME, CH)                                       \
  extern "C" double NAME(double x, double y) {                     \
    static F2 f = (F2)dlsym(libsystem(), #NAME);                   \
    double r = f(x, y);                                            \
    if (g_log) record_call(LibmCall{CH, x, y, r});                 \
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
    record_call(LibmCall{'s', x, 0.0, r.__sinval});
    record_call(LibmCall{'c', x, 0.0, r.__cosval});
  }
  return r;
}
#endif

static std::string hex64(double v) {
  uint64_t u;
  memcpy(&u, &v, 8);
  char b[32];
  snprintf(b, sizeof(b), "%016llX", (unsigned long long)u);
  return b;
}

static uint64_t hash_file(const char* name, size_t* size_out) {
  *size_out = 0;
  FILE* f = fopen(name, "rb");
  if (!f)
    return 0;
  uint64_t h = 0xcbf29ce484222325ull;
  int c;
  while ((c = fgetc(f)) != EOF) {
    h = (h ^ uint8_t(c)) * 0x100000001b3ull;
    (*size_out)++;
  }
  fclose(f);
  return h;
}

// Keep in sync with test/blend2d/bench_test.dart.
static const char* kArgs[] = {
  "bl_bench", "--width=160", "--height=120", "--quantity=10", "--size-count=2", "--save-images", "--deep"
};

int main() {
  char dir[] = "/tmp/bl_bench_XXXXXX";
  if (!mkdtemp(dir) || chdir(dir) != 0) {
    fprintf(stderr, "failed to prepare %s\n", dir);
    return 1;
  }

  printf("args");
  for (size_t i = 1; i < sizeof(kArgs) / sizeof(kArgs[0]); i++)
    printf(" %s", kArgs[i]);
  printf("\n");
  fflush(stdout);

  // Discard what the benchmark prints.
  int saved_stdout = dup(1);
  int null_fd = open("/dev/null", O_WRONLY);
  dup2(null_fd, 1);

  {
    BLRuntimeScope rt_scope;
    blbench::BenchApp app(int(sizeof(kArgs) / sizeof(kArgs[0])), const_cast<char**>(kArgs));
    if (!app.init()) {
      fprintf(stderr, "init failed\n");
      return 1;
    }

    // BenchApp::run() with the "[NO JIT]" Blend2D backend.
    blbench::BenchParams params{};
    params.screen_w = app._width;
    params.screen_h = app._height;
    params.format = BL_FORMAT_PRGB32;
    params.stroke_width = 2.0;

    BLString json_content;
    blbench::JSONBuilder json(&json_content);
    json.open_object();
    json.before_record().add_key("runs").open_array();

    g_log = true;
    blbench::Backend* backend = blbench::create_blend2d_backend(0, 0xFFFFFFFFu);
    app.run_backend_tests(*backend, params, json);
    delete backend;
    g_log = false;
  }

  fflush(stdout);
  dup2(saved_stdout, 1);
  close(null_fd);
  close(saved_stdout);

  std::vector<std::string> files;
  DIR* d = opendir(".");
  while (struct dirent* e = readdir(d)) {
    std::string name = e->d_name;
    if (name.size() > 4 && name.substr(name.size() - 4) == ".png")
      files.push_back(name);
  }
  closedir(d);
  std::sort(files.begin(), files.end());

  for (const std::string& name : files) {
    size_t size;
    uint64_t h = hash_file(name.c_str(), &size);
    printf("%s %zu %016llX\n", name.c_str(), size, (unsigned long long)h);
    remove(name.c_str());
  }

  std::string s("libm");
  for (const LibmCall& c : g_calls) {
    s += ' ';
    s += c.fn;
    s += ' ';
    s += hex64(c.a);
    if (c.fn == 'A' || c.fn == 'p') {
      s += ' ';
      s += hex64(c.b);
    }
    s += ' ';
    s += hex64(c.r);
  }
  puts(s.c_str());

  rmdir(dir);
  return 0;
}
