// Prints the final assembly (the logger content after register allocation)
// of the functions upstream's UniCompiler test suite builds
// (asmjit-testing/tests/asmjit_test_unicompiler.cpp: create_func_vv,
// create_func_vvi, create_func_vvv, create_func_vvvi, create_func_vvvv and
// the GP ones), for every case of a case file, without executing them. The
// port side is tool/upstream_ujit/suite_listing.dart, which builds the same
// functions with test/support/upstream_unicompiler.dart; see
// run_suite.py.
//
//   suite_dump <cases.txt> <profile> <128|256|512> [first]
//
// A case line is `<group> <op> <variation> <imm>` (group VV, VVI, VVV, VVVI,
// VVVV, RR, RRR, RRI, RM, MR, M; op names normalized as in a64_dump.cpp).
// The profiles are the x86 profiles of x86_dump.cpp (x86_64 build) or `a64`
// (arm64 build). The test suite is included with its main() renamed.
#define main upstream_unicompiler_test_main
#include "asmjit-testing/tests/asmjit_test_unicompiler.cpp"
#undef main

#include <ctype.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <string>

#include "uniop_names.h"

using namespace asmjit;
using namespace asmjit::ujit;
using namespace UniCompilerTests;

static std::string normalize(const char* s) {
  std::string out;
  for (const char* p = s + 1; *p; p++) {
    if (*p != '_')
      out.push_back(char(tolower(*p)));
  }
  return out;
}

static int find_op(const char* const* names, const std::string& name) {
  for (int i = 0; names[i]; i++) {
    if (normalize(names[i]) == name)
      return i;
  }
  return -1;
}

static void add_profile(CpuFeatures& f, const char* profile) {
#if defined(ASMJIT_UJIT_X86)
  using X = CpuFeatures::X86;
  static const char* const order[] = { "sse2", "sse3", "ssse3", "sse41", "sse42", "avx", "avx2", "avx2fma", "avx512", "avx512x", nullptr };
  for (int i = 0; order[i]; i++) {
    switch (i) {
      case 0: f.add(X::kSSE, X::kSSE2); break;
      case 1: f.add(X::kSSE3); break;
      case 2: f.add(X::kSSSE3); break;
      case 3: f.add(X::kSSE4_1); break;
      case 4: f.add(X::kSSE4_2, X::kPOPCNT, X::kPCLMULQDQ); break;
      case 5: f.add(X::kAVX); break;
      case 6: f.add(X::kAVX2, X::kBMI, X::kBMI2, X::kLZCNT, X::kF16C, X::kMOVBE); break;
      case 7: f.add(X::kFMA); break;
      case 8: f.add(X::kAVX512_F, X::kAVX512_CD, X::kAVX512_BW, X::kAVX512_DQ, X::kAVX512_VL); break;
      case 9: f.add(X::kAVX512_VBMI, X::kAVX512_VBMI2, X::kAVX512_BF16, X::kAVX512_FP16, X::kAVX512_IFMA,
                    X::kAVX512_VNNI, X::kAVX512_VPOPCNTDQ, X::kAVX512_BITALG, X::kGFNI, X::kVAES, X::kVPCLMULQDQ); break;
    }
    if (strcmp(order[i], profile) == 0)
      return;
  }
#else
  if (strcmp(profile, "a64") == 0) {
    f.add(CpuFeatures::ARM::kARMv8a, CpuFeatures::ARM::kASIMD, CpuFeatures::ARM::kFP);
    return;
  }
#endif
  fprintf(stderr, "unknown profile %s\n", profile);
  exit(1);
}

static sigjmp_buf g_jmp;
static volatile sig_atomic_t g_signal = 0;

static void on_signal(int sig) {
  g_signal = sig;
  siglongjmp(g_jmp, 1);
}

static bool run_case(JitContext& ctx, VecWidth vw, const char* group, const std::string& op_name, uint32_t variation, uint32_t imm) {
  int id = -1;
  Variation v{variation};
  if (strcmp(group, "VV") == 0 && (id = find_op(names_UniOpVV, op_name)) >= 0)
    create_func_vv(ctx, vw, UniOpVV(id), v);
  else if (strcmp(group, "VVI") == 0 && (id = find_op(names_UniOpVVI, op_name)) >= 0)
    create_func_vvi(ctx, vw, UniOpVVI(id), imm, v);
  else if (strcmp(group, "VVV") == 0 && (id = find_op(names_UniOpVVV, op_name)) >= 0)
    create_func_vvv(ctx, vw, UniOpVVV(id), v);
  else if (strcmp(group, "VVVI") == 0 && (id = find_op(names_UniOpVVVI, op_name)) >= 0)
    create_func_vvvi(ctx, vw, UniOpVVVI(id), imm, v);
  else if (strcmp(group, "VVVV") == 0 && (id = find_op(names_UniOpVVVV, op_name)) >= 0)
    create_func_vvvv(ctx, vw, UniOpVVVV(id), v);
  else if (strcmp(group, "RR") == 0 && (id = find_op(names_UniOpRR, op_name)) >= 0)
    create_func_rr(ctx, UniOpRR(id));
  else if (strcmp(group, "RRR") == 0 && (id = find_op(names_UniOpRRR, op_name)) >= 0)
    create_func_rrr(ctx, UniOpRRR(id));
  else if (strcmp(group, "RRI") == 0 && (id = find_op(names_UniOpRRR, op_name)) >= 0)
    create_func_rri(ctx, UniOpRRR(id), Imm(int32_t(imm)));
  else if (strcmp(group, "RM") == 0 && (id = find_op(names_UniOpRM, op_name)) >= 0)
    create_func_rm(ctx, UniOpRM(id));
  else if (strcmp(group, "MR") == 0 && (id = find_op(names_UniOpMR, op_name)) >= 0)
    create_func_mr(ctx, UniOpMR(id));
  else if (strcmp(group, "M") == 0 && (id = find_op(names_UniOpM, op_name)) >= 0)
    create_func_m(ctx, UniOpM(id));
  return id >= 0;
}

int main(int argc, char** argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: suite_dump <cases.txt> <profile> <128|256|512> [first]\n");
    return 1;
  }
  VecWidth vw = atoi(argv[3]) == 512 ? VecWidth::k512 : atoi(argv[3]) == 256 ? VecWidth::k256 : VecWidth::k128;

  JitContext ctx;
  add_profile(ctx.features, argv[2]);

  FILE* f = fopen(argv[1], "r");
  if (!f) {
    fprintf(stderr, "cannot open %s\n", argv[1]);
    return 1;
  }

  // An operation upstream doesn't support traps in ASMJIT_NOT_REACHED() (a
  // Release build) or runs into code that never ends (a 10 second alarm);
  // the case is printed as `!crash` and the dump goes on (run_suite.py
  // restarts it after a case that kills it).
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = on_signal;
  sa.sa_flags = SA_NODEFER;
  for (int sig : { SIGILL, SIGSEGV, SIGBUS, SIGTRAP, SIGFPE, SIGALRM })
    sigaction(sig, &sa, nullptr);

  long first = argc > 4 ? atol(argv[4]) : 0;
  long index = -1;
  char line[512];
  while (fgets(line, sizeof(line), f)) {
    char group[32], op[128];
    unsigned variation = 0, imm = 0;
    if (sscanf(line, "%31s %127s %u %u", group, op, &variation, &imm) < 3)
      continue;
    if (++index < first)
      continue;
    printf("=== %s %s %u %u\n", group, op, variation, imm);
    fflush(stdout);
    if (sigsetjmp(g_jmp, 1) != 0) {
      alarm(0);
      printf("!crash signal %d\n", int(g_signal));
      fflush(stdout);
      continue;
    }
    alarm(10);
    if (!run_case(ctx, vw, group, op, variation, imm))
      printf("!unknown\n");
    else
      fputs(ctx.logger_content(), stdout);
    alarm(0);
    fflush(stdout);
  }
  fclose(f);
  return 0;
}
