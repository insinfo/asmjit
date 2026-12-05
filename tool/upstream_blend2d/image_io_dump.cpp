// Runs upstream's image codecs tester (blend2d-testing/tests/
// bl_test_image_io.cpp, compiled verbatim into this program) on a set of
// files, for test/blend2d/image_io_test.dart
// (test/data/blend2d_image_io.txt).
//
// The files are made in a temporary working directory by `make_files()`
// (the Dart test makes the same files with the port, whose encoders are
// byte-identical to upstream's; `file <name> <size> <hash>` lines record
// them): Leaves.jpeg (example/blend2d/resources/, found from __FILE__)
// re-encoded as PNG, BMP and QOI, a modified copy, an A8 and an XRGB32
// variant and a small image. Then each command line in `kCommands` runs the
// tester (`=== <args>`, the tester's output, `exit <code>`). The tester
// prints load times (`loaded in <ms> [ms]`), which the Dart test ignores.

#include <blend2d/blend2d.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <string>
#include <vector>

#define main bl_test_image_io_main
#include <blend2d-testing/tests/bl_test_image_io.cpp>
#undef main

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

static void check(BLResult r, const char* what) {
  if (r != BL_SUCCESS) {
    fprintf(stderr, "%s failed: 0x%08X\n", what, r);
    exit(1);
  }
}

// Keep in sync with test/blend2d/image_io_test.dart (makeFiles()).
static void make_files() {
  BLImage leaves;
  check(leaves.read_from_file("Leaves.jpeg"), "read Leaves.jpeg");
  check(leaves.write_to_file("leaves.png"), "write leaves.png");
  check(leaves.write_to_file("leaves.bmp"), "write leaves.bmp");
  check(leaves.write_to_file("leaves.qoi"), "write leaves.qoi");

  BLImage modified;
  check(modified.assign_deep(leaves), "assign_deep");
  {
    BLContextCreateInfo cci {};
    cci.flags = BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;
    BLContext ctx(modified, cci);
    ctx.fill_rect(BLRect(100, 100, 50, 50), BLRgba32(0x80FF0000u));
    ctx.end();
  }
  check(modified.write_to_file("leaves_mod.png"), "write leaves_mod.png");

  BLImage a8(leaves.width(), leaves.height(), BL_FORMAT_A8);
  {
    BLContextCreateInfo cci {};
    cci.flags = BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;
    BLContext ctx(a8, cci);
    ctx.clear_all();
    ctx.fill_circle(BLCircle(100, 100, 80), BLRgba32(0xFFFFFFFFu));
    ctx.end();
  }
  check(a8.write_to_file("leaves_a8.png"), "write leaves_a8.png");

  BLImage xrgb;
  check(xrgb.assign_deep(leaves), "assign_deep");
  check(xrgb.convert(BL_FORMAT_XRGB32), "convert");
  check(xrgb.write_to_file("leaves_x.bmp"), "write leaves_x.bmp");

  BLImage small(16, 16, BL_FORMAT_XRGB32);
  {
    BLContextCreateInfo cci {};
    cci.flags = BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;
    BLContext ctx(small, cci);
    ctx.fill_all(BLRgba32(0xFF336699u));
    ctx.end();
  }
  check(small.write_to_file("small.png"), "write small.png");

  check(mkdir("sub", 0755) == 0 ? BL_SUCCESS : BL_ERROR_INVALID_STATE, "mkdir");
  check(leaves.write_to_file("sub/leaves.qoi"), "write sub/leaves.qoi");

  static const char* files[] = {
    "leaves.png", "leaves.bmp", "leaves.qoi", "leaves_mod.png", "leaves_a8.png",
    "leaves_x.bmp", "small.png", "sub/leaves.qoi"
  };

  for (const char* name : files) {
    size_t size;
    uint64_t h = hash_file(name, &size);
    printf("file %s %zu %016llX\n", name, size, (unsigned long long)h);
  }
}

// Keep in sync with test/blend2d/image_io_test.dart.
static const char* kCommands[] = {
  "--quiet --help",
  "--quiet",
  "--quiet --file=Leaves.jpeg",
  "--quiet --file=leaves.png",
  "--quiet --file=leaves.bmp",
  "--quiet --file=leaves.qoi",
  "--quiet --file=leaves_a8.png",
  "--quiet --file=leaves_x.bmp",
  "--quiet --file=missing.png",
  "--quiet --file=leaves.qoi --base-dir=sub",
  "--quiet --file=leaves.qoi --base-dir=sub/",
  "--quiet --compare Leaves.jpeg leaves.png",
  "--quiet --compare leaves.png leaves.bmp",
  "--quiet --compare leaves.png leaves.qoi",
  "--quiet --compare leaves.bmp leaves.qoi",
  "--quiet --compare leaves.png leaves_mod.png",
  "--quiet --compare leaves_mod.png Leaves.jpeg",
  "--quiet --compare leaves.png small.png",
  "--quiet --compare leaves.png leaves_a8.png",
  "--quiet --compare leaves_x.bmp leaves.png",
  "--quiet --compare missing.png leaves.png",
  "--quiet --compare leaves.png missing.png",
  "--quiet --compare leaves.qoi leaves.qoi --base-dir=sub",
  "--quiet --compare leaves.png"
};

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
  // <repo>/tool/upstream_blend2d/image_io_dump.cpp
  std::string repo = __FILE__;
  for (int i = 0; i < 3; i++)
    repo = repo.substr(0, repo.rfind('/'));

  char dir[] = "/tmp/bl_image_io_XXXXXX";
  if (!mkdtemp(dir) ||
      !copy_file(repo + "/example/blend2d/resources/Leaves.jpeg", std::string(dir) + "/Leaves.jpeg") ||
      chdir(dir) != 0) {
    fprintf(stderr, "failed to prepare %s from %s\n", dir, repo.c_str());
    return 1;
  }

  {
    BLRuntimeScope rt_scope;
    make_files();
  }

  for (const char* command : kCommands) {
    std::vector<std::string> storage;
    storage.push_back("bl_test_image_io");
    std::string args(command);
    size_t i = 0;
    while (i < args.size()) {
      size_t j = args.find(' ', i);
      if (j == std::string::npos) j = args.size();
      if (j > i) storage.push_back(args.substr(i, j - i));
      i = j + 1;
    }
    std::vector<char*> argv;
    for (std::string& s : storage) argv.push_back(&s[0]);
    argv.push_back(nullptr);

    printf("=== %s\n", command);
    fflush(stdout);
    int rc = bl_test_image_io_main(int(argv.size() - 1), argv.data());
    fflush(stdout);
    printf("exit %d\n", rc);
  }

  fflush(stdout);
  if (system((std::string("rm -rf ") + dir).c_str()) != 0)
    return 1;
  return 0;
}
