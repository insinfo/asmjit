// Compiles UniCompiler kPermuteU64 (`vpermq dst, a, b`, AVX-512 at 256 and
// 512 bits) with upstream asmjit, with both validations of the compiler
// (kValidateAssembler | kValidateIntermediate, as upstream's UniCompiler
// test suite) and uninitialized sources, as test/asmjit/
// ujit_ops_validate_test.dart does, and prints the final assembly or the
// error. Nothing is executed.
//
// Build against an x86_64 static Release build of upstream (U = upstream
// source, L = libasmjit.a); on Apple Silicon it runs under Rosetta:
//
//   clang++ -arch x86_64 -std=c++17 -O1 -DASMJIT_STATIC -I$U \
//     ujit_permute_u64.cpp $L -o ujit_permute_u64 && ./ujit_permute_u64
//
// Observed with upstream asmjit-master (2026-11-29), Rosetta 2: with an
// uninitialized `a` (`dst, a, b` and `a, a, b`) the register allocator
// uses the stack slot of `a` as operand 1, which only the
// `vpermq ymm, ymm/m256, imm8` form allows, and the validation fails, as in
// the port:
//
//   dst, a, b 256 bits:
//     error InvalidInstruction: InvalidInstruction: vpermq ymm0, ymmword ptr [rsp], ymm1
//   ...
//   dst, a, b 512 bits:
//     error InvalidInstruction: InvalidInstruction: vpermq zmm0, zmmword ptr [rsp], zmm1
//
// `b, a, b` (`vpermq ymm0, ymm1, ymmword ptr [rsp]`) and `dst, a, [p]` are
// valid.
#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/ujit.h>

#include <stdio.h>
#include <string.h>

using namespace asmjit;
using namespace asmjit::ujit;

class PrintErrorHandler : public ErrorHandler {
public:
  void handle_error(Error err, const char* message, BaseEmitter* origin) override {
    (void)origin;
    printf("  error %s: %s\n", DebugUtils::error_as_string(err), message);
  }
};

template<typename Fn>
static void run(const char* name, VecWidth vw, Fn&& body) {
  CpuFeatures features;
  features.add(CpuFeatures::X86::kSSE, CpuFeatures::X86::kSSE2, CpuFeatures::X86::kSSE3,
               CpuFeatures::X86::kSSSE3, CpuFeatures::X86::kSSE4_1, CpuFeatures::X86::kSSE4_2,
               CpuFeatures::X86::kPOPCNT, CpuFeatures::X86::kAVX, CpuFeatures::X86::kAVX2);
  features.add(CpuFeatures::X86::kFMA, CpuFeatures::X86::kF16C, CpuFeatures::X86::kBMI,
               CpuFeatures::X86::kBMI2, CpuFeatures::X86::kLZCNT, CpuFeatures::X86::kAVX512_F,
               CpuFeatures::X86::kAVX512_CD, CpuFeatures::X86::kAVX512_BW,
               CpuFeatures::X86::kAVX512_DQ, CpuFeatures::X86::kAVX512_VL);

  Environment env(Arch::kX64, SubArch::kUnknown, Vendor::kUnknown, Platform::kLinux, PlatformABI::kGNU);
  PrintErrorHandler eh;
  StringLogger logger;
  CodeHolder code;
  code.init(env, features);
  code.set_error_handler(&eh);
  code.set_logger(&logger);

  x86::Compiler cc(&code);
  cc.add_diagnostic_options(DiagnosticOptions::kValidateAssembler | DiagnosticOptions::kValidateIntermediate);

  printf("%s %u bits:\n", name, unsigned(16u << uint32_t(vw)) * 8u);
  UniCompiler uc(&cc, features, CpuHints::kNone);
  uc.init_vec_width(vw);
  FuncNode* node = uc.add_func(FuncSignature::build<void, void*>());
  Gp p = uc.new_gpz("p");
  node->set_arg(0, p);
  body(uc, p);
  uc.end_func();
  Error err = cc.finalize();

  const char* s = logger.data();
  const char* body_start = strstr(s, ".section");
  printf("%s", body_start ? body_start : s);
  printf("  finalize: %s\n", DebugUtils::error_as_string(err));
}

int main() {
  for (VecWidth vw : { VecWidth::k256, VecWidth::k512 }) {
    run("dst, a, b", vw, [](UniCompiler& uc, Gp p) {
      Vec d = uc.new_vec("d");
      Vec a = uc.new_vec("a");
      Vec b = uc.new_vec("b");
      uc.emit_3v(UniOpVVV::kPermuteU64, d, a, b);
    });
    run("a, a, b", vw, [](UniCompiler& uc, Gp p) {
      Vec a = uc.new_vec("a");
      Vec b = uc.new_vec("b");
      uc.emit_3v(UniOpVVV::kPermuteU64, a, a, b);
    });
    run("b, a, b", vw, [](UniCompiler& uc, Gp p) {
      Vec a = uc.new_vec("a");
      Vec b = uc.new_vec("b");
      uc.emit_3v(UniOpVVV::kPermuteU64, b, a, b);
    });
    run("dst, a, [p]", vw, [](UniCompiler& uc, Gp p) {
      Vec d = uc.new_vec("d");
      Vec a = uc.new_vec("a");
      uc.emit_3v(UniOpVVV::kPermuteU64, d, a, x86::ptr(p));
    });
  }
  return 0;
}
