// Records what upstream's rendering context testers render
// (blend2d-testing/tests/bl_test_context_simple.cpp and
// bl_test_context_jit.cpp), for test/blend2d/context_simple_test.dart and
// test/blend2d/context_jit_test.dart (test/data/blend2d_context_tester.txt).
//
// The random scenes come from upstream's own ContextTester and BaseTestApp
// (bl_test_context_utilities.h / bl_test_context_baseapp.cpp are compiled
// into this program), driven exactly like the testers drive them:
//
// - `simple <args>`: SimpleTestApp::run() (one tester per format, seeded
//   once), except that the context is created with
//   BL_CONTEXT_CREATE_FLAG_DISABLE_JIT (the reference pipelines, which the
//   port reproduces bit by bit). One `run <id> <hash>` line per run.
// - `jit <args>`: JITTestApp::run_with_features() with the native SIMD
//   level (`--simd-level=native`): `run <id> <ref-hash> <jit-hash>
//   <max-diff> <cumulative-diff> <allowed-max-diff> <passed>` (the JIT
//   results are those of this build's JIT, i.e. AArch64 on an arm64 Mac).
//
// `config <kind> <args>` starts a configuration (the Dart tests parse the
// same arguments with the port's CmdLine), `libm ...` lists the libm calls
// the whole configuration made (macOS: libSystem interposition, like
// context_dump.cpp; the Dart tests replay them). Hashes are FNV-1a (64-bit)
// over the rows of the destination image.
//
// Run from anywhere (the built-in font is compiled in).

#include <blend2d/blend2d.h>

#include <blend2d-testing/tests/bl_test_context_baseapp.cpp>

#include <dlfcn.h>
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

static void print_libm() {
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
}

static uint64_t hash_image(const BLImage& img) {
  BLImageData d;
  img.get_data(&d);
  uint32_t bpp = d.format == BL_FORMAT_A8 ? 1 : 4;
  uint64_t h = 0xcbf29ce484222325ull;
  for (int y = 0; y < d.size.h; y++) {
    const uint8_t* row = static_cast<const uint8_t*>(d.pixel_data) + intptr_t(y) * d.stride;
    for (size_t i = 0; i < size_t(d.size.w) * bpp; i++)
      h = (h ^ row[i]) * 0x100000001b3ull;
  }
  return h;
}

// Configurations
// ==============

static std::vector<const char*> split_args(const char* program, const std::string& args, std::vector<std::string>& storage) {
  storage.clear();
  storage.push_back(program);
  size_t i = 0;
  while (i < args.size()) {
    size_t j = args.find(' ', i);
    if (j == std::string::npos) j = args.size();
    if (j > i) storage.push_back(args.substr(i, j - i));
    i = j + 1;
  }
  std::vector<const char*> argv;
  for (const std::string& s : storage) argv.push_back(s.c_str());
  return argv;
}

namespace ContextTests {

static void run_simple(const std::string& args) {
  std::vector<std::string> storage;
  std::vector<const char*> argv = split_args("bl_test_context_simple", args, storage);
  CmdLine cmd_line(int(argv.size()), argv.data());

  BaseTestApp app;
  if (!app.parse_common_options(cmd_line)) {
    fprintf(stderr, "invalid arguments: %s\n", args.c_str());
    exit(1);
  }

  printf("config simple %s\n", args.c_str());
  g_calls.clear();
  g_log = true;

  std::vector<std::string> lines;
  TestOptions& options = app.options;

  for (BLFormat format : app.test_cases.format_ids) {
    ContextTester tester(app.test_cases, "simple");

    tester.seed(options.seed);
    tester.set_font_data(app.font_data);
    tester.set_flush_sync(options.flush_sync);

    BLContextCreateInfo cci {};
    cci.thread_count = options.thread_count;
    cci.flags = BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;

    if (tester.init(int(options.width), int(options.height), format, cci) != BL_SUCCESS) {
      fprintf(stderr, "Failed to initialize the rendering context\n");
      exit(1);
    }

    app.dispatch_runs([&](CommandId command_id, StyleId style_id, StyleOp style_op, CompOp comp_op, OpacityOp opacity_op) {
      BLString id;
      id.assign_format("ctx-simple-%s-%s-%s-%s-%s-%s",
        StringUtils::format_to_string(format),
        StringUtils::command_id_to_string(command_id),
        StringUtils::style_id_to_string(style_id),
        StringUtils::style_op_to_string(style_op),
        StringUtils::comp_op_to_string(comp_op),
        StringUtils::opacity_op_to_string(opacity_op));

      tester.clear();
      tester.set_options(comp_op, opacity_op, style_id, options.style_op);
      tester.render(command_id, options.count, options);

      char b[512];
      snprintf(b, sizeof(b), "run %s %016llX", id.data(), (unsigned long long)hash_image(tester.image()));
      lines.push_back(b);
    });

    tester.reset();
  }

  g_log = false;
  print_libm();
  for (const std::string& line : lines)
    puts(line.c_str());
}

static void run_jit(const std::string& args) {
  std::vector<std::string> storage;
  std::vector<const char*> argv = split_args("bl_test_context_jit", args, storage);
  CmdLine cmd_line(int(argv.size()), argv.data());

  BaseTestApp app;
  if (!app.parse_common_options(cmd_line)) {
    fprintf(stderr, "invalid arguments: %s\n", args.c_str());
    exit(1);
  }

  printf("config jit %s\n", args.c_str());
  g_calls.clear();
  g_log = true;

  std::vector<std::string> lines;
  TestOptions& options = app.options;

  for (BLFormat format : app.test_cases.format_ids) {
    ContextTester a_tester(app.test_cases, "ref");
    ContextTester b_tester(app.test_cases, "jit");

    a_tester.set_font_data(app.font_data);
    b_tester.set_font_data(app.font_data);

    a_tester.set_flush_sync(options.flush_sync);
    b_tester.set_flush_sync(options.flush_sync);

    BLContextCreateInfo a_create_info {};
    BLContextCreateInfo b_create_info {};

    a_create_info.flags = BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;

    if (a_tester.init(int(options.width), int(options.height), format, a_create_info) != BL_SUCCESS ||
        b_tester.init(int(options.width), int(options.height), format, b_create_info) != BL_SUCCESS) {
      fprintf(stderr, "Failed to initialize rendering contexts\n");
      exit(1);
    }

    app.dispatch_runs([&](CommandId command_id, StyleId style_id, StyleOp style_op, CompOp comp_op, OpacityOp opacity_op) {
      BLString id;
      id.assign_format("ctx-jit-%s-%s-%s-%s-%s-%s-%s",
        StringUtils::format_to_string(format),
        StringUtils::command_id_to_string(command_id),
        StringUtils::style_id_to_string(style_id),
        StringUtils::style_op_to_string(style_op),
        StringUtils::comp_op_to_string(comp_op),
        StringUtils::opacity_op_to_string(opacity_op),
        "native");

      a_tester.set_options(comp_op, opacity_op, style_id, style_op);
      b_tester.set_options(comp_op, opacity_op, style_id, style_op);

      uint32_t max_diff = maximum_pixel_difference_of(style_id);

      // BaseTestApp::run_multiple() without the bisection.
      a_tester.clear();
      a_tester.seed(options.seed);
      a_tester.render(command_id, options.count, options);

      b_tester.clear();
      b_tester.seed(options.seed);
      b_tester.render(command_id, options.count, options);

      ImageUtils::DiffInfo diff = ImageUtils::diff_info(a_tester.image(), b_tester.image());

      char b[512];
      snprintf(b, sizeof(b), "run %s %016llX %016llX %u %llu %u %u",
        id.data(),
        (unsigned long long)hash_image(a_tester.image()),
        (unsigned long long)hash_image(b_tester.image()),
        diff.max_diff,
        (unsigned long long)diff.cumulative_diff,
        max_diff,
        diff.max_diff <= max_diff ? 1u : 0u);
      lines.push_back(b);
    });

    a_tester.reset();
    b_tester.reset();
  }

  g_log = false;
  print_libm();
  for (const std::string& line : lines)
    puts(line.c_str());
}

} // {ContextTests}

int main() {
  BLRuntimeScope rt_scope;

  BLRuntimeSystemInfo si {};
  BLRuntime::query_system_info(&si);
  printf("# arch %u, cpu features 0x%08X\n", si.cpu_arch, si.cpu_features);

  // bl_test_context_simple (upstream defaults, fewer commands).
  ContextTests::run_simple("--count=100");
  // Every style and command separately (XRGB32 isn't part of 'all').
  ContextTests::run_simple("--style=all --format=xrgb32 --count=10");
  ContextTests::run_simple("--style=all --format=a8 --comp-op=src-copy --opacity-op=semi --count=10");

  // bl_test_context_jit (upstream defaults, native SIMD level).
  ContextTests::run_jit("--count=100 --simd-level=native");
  ContextTests::run_jit("--style=all --style-op=all --count=10 --simd-level=native");
  return 0;
}
