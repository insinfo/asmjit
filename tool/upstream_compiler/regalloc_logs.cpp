// Prints the final assembly that upstream asmjit produces for the functions
// of asmjit-testing/bench/asmjit_bench_regalloc.cpp, i.e. what the Assembler
// logs when the Compiler serializes them after register allocation.
//
//   regalloc_logs x64-sysv|x64-win|a64-linux <max-complexity> [ra-debug]
//
// The functions are the bench's: for every `complexity` of its loop (1, 2,
// 4, ... <max-complexity>) `emit_code(cc, complexity + 1, 35)` with the
// bench's CPU features. The bench itself uses `Environment::init(arch)`
// (unknown platform, i.e. the x64 SysV and the AArch64 calling conventions);
// the configurations here name the platform so that Win64 is covered too.
//
// Every function starts with `=== <complexity>` followed by
// `stats <code_size> <label_count> <virt_reg_count>` (as the bench prints
// them) and the log; a failing finalize() prints `ERROR <code>: <message>`.
// With `ra-debug` the compiler has the diagnostic options of the bench's
// `--verbose` (kRAAnnotate | kRADebugAll). See build.sh and
// tool/gen_bench_regalloc_logs.dart, which stores the logs in test/data.

#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/a64.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define main asmjit_bench_regalloc_main
#include "asmjit-testing/bench/asmjit_bench_regalloc.cpp"
#undef main

using namespace asmjit;

class LogErrorHandler : public ErrorHandler {
public:
  Error _err = Error::kOk;
  String _message;

  void handle_error(Error err, const char* message, BaseEmitter* origin) override {
    Support::maybe_unused(origin);
    if (_err == Error::kOk) {
      _err = err;
      _message.assign(message);
    }
  }
};

int main(int argc, char* argv[]) {
  if (argc < 3) {
    fprintf(stderr, "usage: regalloc_logs x64-sysv|x64-win|a64-linux <max-complexity> [ra-debug]\n");
    return 1;
  }

  const char* config = argv[1];
  uint32_t max_complexity = uint32_t(strtoul(argv[2], nullptr, 10));
  bool ra_debug = argc >= 4 && strcmp(argv[3], "ra-debug") == 0;

  Environment env;
  CpuFeatures features;
  bool x86 = true;

  // The CPU features of BenchRegAllocApp::run_arch().
  if (strcmp(config, "x64-sysv") == 0 || strcmp(config, "x64-win") == 0) {
    bool win = strcmp(config, "x64-win") == 0;
    env = Environment(Arch::kX64, SubArch::kUnknown, Vendor::kUnknown,
                      win ? Platform::kWindows : Platform::kLinux,
                      win ? PlatformABI::kMSVC : PlatformABI::kGNU);
    features.add(CpuFeatures::X86::kADX, CpuFeatures::X86::kAVX, CpuFeatures::X86::kAVX2,
                 CpuFeatures::X86::kBMI, CpuFeatures::X86::kBMI2, CpuFeatures::X86::kCMOV,
                 CpuFeatures::X86::kF16C, CpuFeatures::X86::kFMA, CpuFeatures::X86::kFPU,
                 CpuFeatures::X86::kI486, CpuFeatures::X86::kLZCNT, CpuFeatures::X86::kMMX,
                 CpuFeatures::X86::kMMX2, CpuFeatures::X86::kPOPCNT, CpuFeatures::X86::kSSE,
                 CpuFeatures::X86::kSSE2, CpuFeatures::X86::kSSE3, CpuFeatures::X86::kSSSE3,
                 CpuFeatures::X86::kSSE4_1, CpuFeatures::X86::kSSE4_2, CpuFeatures::X86::kAVX,
                 CpuFeatures::X86::kAVX2);
  }
  else if (strcmp(config, "a64-linux") == 0) {
    x86 = false;
    env = Environment(Arch::kAArch64, SubArch::kUnknown, Vendor::kUnknown,
                      Platform::kLinux, PlatformABI::kGNU);
    features.add(CpuFeatures::ARM::kAES, CpuFeatures::ARM::kASIMD, CpuFeatures::ARM::kIDIVA,
                 CpuFeatures::ARM::kIDIVT, CpuFeatures::ARM::kPMULL);
  }
  else {
    fprintf(stderr, "unknown config '%s'\n", config);
    return 1;
  }

  BenchRegAllocApp app;
  uint32_t reg_count = 35;

  for (uint32_t complexity = 1u; complexity <= max_complexity; complexity *= 2u) {
    CodeHolder code;
    LogErrorHandler error_handler;
    StringLogger logger;

    code.init(env, features);
    code.set_error_handler(&error_handler);
    code.set_logger(&logger);

    std::unique_ptr<BaseCompiler> cc;
    if (x86)
      cc = std::make_unique<x86::Compiler>(&code);
    else
      cc = std::make_unique<a64::Compiler>(&code);

    if (ra_debug)
      cc->add_diagnostic_options(DiagnosticOptions::kRAAnnotate | DiagnosticOptions::kRADebugAll);

    app.emit_code(cc.get(), complexity + 1, reg_count);
    Error err = error_handler._err;
    if (err == Error::kOk)
      err = cc->finalize();
    size_t virt_reg_count = cc->virt_regs().size();
    code.flatten();

    printf("=== %u\nstats %zu %zu %zu\n%s", complexity, code.code_size(), code.label_count(),
           virt_reg_count, logger.data());
    if (err != Error::kOk)
      printf("ERROR %u: %s\n", unsigned(err), error_handler._message.data());
  }
  return 0;
}
