// Prints the final assembly that upstream asmjit produces for a few
// UniCompiler functions built as `create_func_vvv()` of
// asmjit-testing/tests/asmjit_test_unicompiler.cpp builds them (load two
// vectors, `emit_3v()`, store the result), so the register allocation of
// UniCompiler code can be compared with the port.
//
//   ujit_logs x64-sse2|x64-avx2   (x86_64 build)
//   ujit_logs a64                 (arm64 build)
//
// Every function starts with `=== vvv <op> v<variation>`. See build.sh and
// tool/gen_compiler_logs.dart.

#include <asmjit/core.h>
#include <asmjit/ujit.h>

#include <stdio.h>
#include <string.h>

using namespace asmjit;
using namespace asmjit::ujit;

struct VVVCase {
  const char* name;
  UniOpVVV op;
};

static const VVVCase kVVVCases[] = {
  { "addU32", UniOpVVV::kAddU32 },
  { "mulU16", UniOpVVV::kMulU16 },
  { "minU8", UniOpVVV::kMinU8 },
  { "cmpEqU8", UniOpVVV::kCmpEqU8 },
  { "addF32", UniOpVVV::kAddF32 },
  { "andU32", UniOpVVV::kAndU32 },
};

int main(int argc, char* argv[]) {
  if (argc < 2) {
    fprintf(stderr, "usage: ujit_logs x64-sse2|x64-avx2|a64\n");
    return 1;
  }

  const char* config = argv[1];
  Environment env;
  CpuFeatures features;

#if defined(ASMJIT_UJIT_X86)
  env = Environment(Arch::kX64, SubArch::kUnknown, Vendor::kUnknown, Platform::kLinux, PlatformABI::kGNU);
  if (strcmp(config, "x64-sse2") == 0) {
    features.add(CpuFeatures::X86::kSSE, CpuFeatures::X86::kSSE2);
  }
  else if (strcmp(config, "x64-avx2") == 0) {
    features.add(CpuFeatures::X86::kSSE, CpuFeatures::X86::kSSE2, CpuFeatures::X86::kSSE3,
                 CpuFeatures::X86::kSSSE3, CpuFeatures::X86::kSSE4_1, CpuFeatures::X86::kSSE4_2,
                 CpuFeatures::X86::kAVX, CpuFeatures::X86::kAVX2);
  }
  else {
    fprintf(stderr, "unknown config '%s'\n", config);
    return 1;
  }
#else
  env = Environment(Arch::kAArch64, SubArch::kUnknown, Vendor::kUnknown, Platform::kOSX, PlatformABI::kDarwin);
  if (strcmp(config, "a64") == 0) {
    features.add(CpuFeatures::ARM::kASIMD);
  }
  else {
    fprintf(stderr, "unknown config '%s'\n", config);
    return 1;
  }
#endif

  for (const VVVCase& c : kVVVCases) {
    for (uint32_t variation = 0; variation < 2; variation++) {
      CodeHolder code;
      StringLogger logger;
      code.init(env, features);
      code.set_logger(&logger);

      BackendCompiler cc(&code);
      UniCompiler uc(&cc, features, CpuHints::kNone);
      uc.init_vec_width(VecWidth::k128);

      FuncNode* node = uc.add_func(FuncSignature::build<void, void*, const void*, const void*>());

      Gp dst_ptr = uc.new_gpz("dst_ptr");
      Gp src1_ptr = uc.new_gpz("src1_ptr");
      Gp src2_ptr = uc.new_gpz("src2_ptr");

      node->set_arg(0, dst_ptr);
      node->set_arg(1, src1_ptr);
      node->set_arg(2, src2_ptr);

      Vec src1_vec = uc.new_vec_with_width(VecWidth::k128, "src1_vec");
      Vec src2_vec = uc.new_vec_with_width(VecWidth::k128, "src2_vec");

      if (variation == 0) {
        Vec dst_vec = uc.new_vec_with_width(VecWidth::k128, "dst_vec");
        uc.v_zero_i(dst_vec);

        uc.v_loaduvec(src1_vec, mem_ptr(src1_ptr));
        uc.v_loaduvec(src2_vec, mem_ptr(src2_ptr));
        uc.emit_3v(c.op, dst_vec, src1_vec, src2_vec);
        uc.v_storeuvec(mem_ptr(dst_ptr), dst_vec);
      }
      else {
        uc.v_loaduvec(src1_vec, mem_ptr(src1_ptr));
        uc.v_loaduvec(src2_vec, mem_ptr(src2_ptr));
        uc.emit_3v(c.op, src1_vec, src1_vec, src2_vec);
        uc.v_storeuvec(mem_ptr(dst_ptr), src1_vec);
      }

      uc.end_func();
      Error err = cc.finalize();

      printf("=== vvv %s v%u\n%s", c.name, variation, logger.data());
      if (err != Error::kOk)
        printf("ERROR %u\n", unsigned(err));
    }
  }

  // The label helpers of UniCompiler: a named global label, a local label
  // of it and an anonymous label with a name (new_named_label(),
  // new_anonymous_label()), in a loop that sums `count`, `count - 1`, ...
  {
    CodeHolder code;
    StringLogger logger;
    code.init(env, features);
    code.set_logger(&logger);

    BackendCompiler cc(&code);
    UniCompiler uc(&cc, features, CpuHints::kNone);
    uc.init_vec_width(VecWidth::k128);

    FuncNode* node = uc.add_func(FuncSignature::build<void, void*, uint32_t>());
    Gp dst_ptr = uc.new_gpz("dst_ptr");
    Gp count = uc.new_gp32("count");
    Gp acc = uc.new_gp32("acc");
    node->set_arg(0, dst_ptr);
    node->set_arg(1, count);

    Label loop = uc.new_named_label("loop");
    Label next = uc.new_named_label("next", SIZE_MAX, LabelType::kLocal, loop.id());
    Label done = uc.new_anonymous_label("done");

    uc.mov(acc, Imm(0));
    uc.j(done, test_z(count));
    uc.bind(loop);
    uc.add(acc, acc, count);
    uc.j(next);
    uc.bind(next);
    uc.j(loop, sub_nz(count, Imm(1)));
    uc.bind(done);
    uc.store_u32(mem_ptr(dst_ptr), acc);

    uc.end_func();
    Error err = cc.finalize();

    printf("=== labels\n%s", logger.data());
    if (err != Error::kOk)
      printf("ERROR %u\n", unsigned(err));
  }
  return 0;
}
