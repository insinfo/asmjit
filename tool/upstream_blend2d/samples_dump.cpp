// Runs upstream's samples (blend2d-testing/samples/bl_sample_1..8.cpp and
// bl_sample_capi.c, compiled verbatim into this program) and records the
// PNG files they write, for test/blend2d/samples_test.dart
// (test/data/blend2d_samples.txt).
//
// Each sample runs twice: with the rendering context created with
// BL_CONTEXT_CREATE_FLAG_DISABLE_JIT (`nojit`, the reference pipelines; the
// samples' `BLContext ctx(img)` / `bl_context_init_as(&ctx, &img, NULL)` are
// redirected by a macro) and as written (`jit`, this build's JIT). Lines:
//
//   <sample> <mode> <result> <png-size> <png-hash> | <libm calls>
//
// `<result>` is the sample's exit code, the hash is FNV-1a (64-bit) over the
// bytes of the PNG file (the port's PNG encoder is byte-identical to
// upstream's). The samples read Leaves.jpeg and ABeeZee-Regular.ttf from the
// working directory: the program copies the repository's copies (in
// example/blend2d/resources/, found from __FILE__) into a temporary
// directory and runs there. libm calls are recorded like in context_dump.cpp (macOS
// interposition).

#include <blend2d/blend2d.h>

#include <dlfcn.h>
#include <unistd.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <string>
#include <vector>

// libm interposition (see context_dump.cpp)
// =========================================

struct LibmCall {
  char fn;
  double a, b, r;
};

static std::vector<LibmCall> g_calls;
static bool g_log = false;

static void record_call(const LibmCall& c) {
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

// Context redirection
// ===================

static BLContextCreateInfo g_cci {};

class SampleContext : public BLContext {
public:
  explicit SampleContext(BLImage& target) : BLContext(target, g_cci) {}
};

// The samples, verbatim.
// ======================

#define BLContext SampleContext

#define main bl_sample_1_main
#include <blend2d-testing/samples/bl_sample_1.cpp>
#undef main
#define main bl_sample_2_main
#include <blend2d-testing/samples/bl_sample_2.cpp>
#undef main
#define main bl_sample_3_main
#include <blend2d-testing/samples/bl_sample_3.cpp>
#undef main
#define main bl_sample_4_main
#include <blend2d-testing/samples/bl_sample_4.cpp>
#undef main
#define main bl_sample_5_main
#include <blend2d-testing/samples/bl_sample_5.cpp>
#undef main
#define main bl_sample_6_main
#include <blend2d-testing/samples/bl_sample_6.cpp>
#undef main
#define main bl_sample_7_main
#include <blend2d-testing/samples/bl_sample_7.cpp>
#undef main
#define main bl_sample_8_main
#include <blend2d-testing/samples/bl_sample_8.cpp>
#undef main

#undef BLContext

#define bl_context_init_as(SELF, IMAGE, CCI) bl_context_init_as(SELF, IMAGE, &g_cci)
#define main bl_sample_capi_main
#include <blend2d-testing/samples/bl_sample_capi.c>
#undef main
#undef bl_context_init_as

// Driver
// ======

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

static std::string hex64(double v) {
  uint64_t u;
  memcpy(&u, &v, 8);
  char b[32];
  snprintf(b, sizeof(b), "%016llX", (unsigned long long)u);
  return b;
}

static void run(const char* name, int (*fn)(), bool jit) {
  char file_name[64];
  snprintf(file_name, sizeof(file_name), "%s.png", name);
  remove(file_name);

  g_cci = BLContextCreateInfo{};
  if (!jit)
    g_cci.flags = BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;

  g_calls.clear();
  g_log = true;
  int result = fn();
  g_log = false;

  size_t size;
  uint64_t h = hash_file(file_name, &size);
  remove(file_name);

  std::string line = name;
  line += jit ? " jit " : " nojit ";
  char b[64];
  snprintf(b, sizeof(b), "%d %zu %016llX", result, size, (unsigned long long)h);
  line += b;
  if (!g_calls.empty()) {
    line += " |";
    for (const LibmCall& c : g_calls) {
      line += ' ';
      line += c.fn;
      line += ' ';
      line += hex64(c.a);
      if (c.fn == 'A' || c.fn == 'p') {
        line += ' ';
        line += hex64(c.b);
      }
      line += ' ';
      line += hex64(c.r);
    }
  }
  puts(line.c_str());
}

static bool copy_file(const std::string& src, const std::string& dst) {
  FILE* in = fopen(src.c_str(), "rb");
  if (!in)
    return false;
  FILE* out = fopen(dst.c_str(), "wb");
  if (!out) {
    fclose(in);
    return false;
  }
  int c;
  while ((c = fgetc(in)) != EOF)
    fputc(c, out);
  fclose(in);
  fclose(out);
  return true;
}

int main() {
  BLRuntimeScope rt_scope;

  // <repo>/tool/upstream_blend2d/samples_dump.cpp
  std::string repo = __FILE__;
  for (int i = 0; i < 3; i++)
    repo = repo.substr(0, repo.rfind('/'));

  char dir[] = "/tmp/bl_samples_XXXXXX";
  if (!mkdtemp(dir) ||
      !copy_file(repo + "/example/blend2d/resources/Leaves.jpeg", std::string(dir) + "/Leaves.jpeg") ||
      !copy_file(repo + "/example/blend2d/resources/ABeeZee-Regular.ttf", std::string(dir) + "/ABeeZee-Regular.ttf") ||
      chdir(dir) != 0) {
    fprintf(stderr, "failed to prepare %s from %s\n", dir, repo.c_str());
    return 1;
  }

  struct Sample {
    const char* name;
    int (*fn)();
  };

  static const Sample samples[] = {
    { "bl_sample_1", bl_sample_1_main },
    { "bl_sample_2", bl_sample_2_main },
    { "bl_sample_3", bl_sample_3_main },
    { "bl_sample_4", bl_sample_4_main },
    { "bl_sample_5", bl_sample_5_main },
    { "bl_sample_6", bl_sample_6_main },
    { "bl_sample_7", bl_sample_7_main },
    { "bl_sample_8", bl_sample_8_main },
    { "bl_sample_capi", bl_sample_capi_main }
  };

  for (const Sample& s : samples) {
    run(s.name, s.fn, false);
    run(s.name, s.fn, true);
  }

  remove("Leaves.jpeg");
  remove("ABeeZee-Regular.ttf");
  rmdir(dir);
  return 0;
}
