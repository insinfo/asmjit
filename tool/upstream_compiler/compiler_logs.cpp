// Prints the final assembly that upstream asmjit produces for every compiler
// test of asmjit-testing (asmjit_test_compiler_x86.cpp: X86Test_*,
// asmjit_test_compiler_a64.cpp: A64Test_*), i.e. what the Assembler logs when
// the Compiler serializes the functions after register allocation.
//
//   compiler_logs x86-linux|x86-win|x64-sysv|x64-win|a64-linux|a64-apple [ra-debug]
//
// With `ra-debug` the compiler has the diagnostic options upstream's test
// runner (asmjit_test_compiler.cpp) sets, kRAAnnotate | kRADebugAll: the log
// starts with the register allocator's debug output (CFG, liveness,
// assignment, unreachable code) and the instructions carry the annotations
// of BaseRAPass::annotate_code().
//
// x86-linux and x86-win are the 32-bit configurations (X86TestCase uses
// Arch::kX86 on a 32-bit x86 host, with the host environment). They need a
// 32-bit build (MSVC x86, see build_win32.bat): the tests pass `size_t` to
// FuncSignature::build<>(), which is a 64-bit integer in a 64-bit build.
//
// Every test case starts with `=== <name>`; a failing finalize() prints
// `ERROR <code>: <message>`. See tool/upstream_compiler/build.sh and
// tool/gen_compiler_logs.dart, which stores the logs in test/data.

#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/a64.h>

#include <stdio.h>
#include <string.h>

// The test sources define the test cases as classes local to the translation
// unit, so they are included here; the AVX-512 and AVX clobber tests are
// added unconditionally (their `add()` only registers them on a host with
// AVX-512/AVX2, but compiling them does not depend on the host).
#include "asmjit-testing/tests/asmjit_test_compiler_x86.cpp"
#include "asmjit-testing/tests/asmjit_test_compiler_a64.cpp"

using namespace asmjit;

#if ASMJIT_ARCH_X86 && !defined(_MSC_VER)
// X86Test_FuncCallSIMD(true): upstream only adds the `__vectorcall` variant
// when it is built by MSVC (the callee is a `__vectorcall` function), so
// other compilers add this copy of its compile() with CallConvId::kVectorCall
// to the Windows configurations (the callee address does not matter for the
// log).
class X86Test_FuncCallSIMDVectorCall : public X86TestCase {
public:
  X86Test_FuncCallSIMDVectorCall() : X86TestCase("FuncCallSIMD {__vectorcall}") {}

  void compile(x86::Compiler& cc) override {
    FuncNode* func_node = cc.add_func(FuncSignature::build<void, void*, const void*, const void*>());

    x86::Gp result_ptr = cc.new_gp_ptr("result_ptr");
    x86::Gp a_ptr = cc.new_gp_ptr("a_ptr");
    x86::Gp b_ptr = cc.new_gp_ptr("b_ptr");
    x86::Gp p_fn = cc.new_gp_ptr("p_fn");

    x86::Vec xmm_a = cc.new_xmm("xmm_a");
    x86::Vec xmm_b = cc.new_xmm("xmm_b");

    func_node->set_arg(0, result_ptr);
    func_node->set_arg(1, a_ptr);
    func_node->set_arg(2, b_ptr);

    CallConvId call_conv_id = CallConvId::kVectorCall;
    Imm p_fn_imm = imm((void*)X86Test_FuncCallSIMD::called_fn_cdecl);

    cc.mov(p_fn, p_fn_imm);
    cc.movdqu(xmm_a, x86::ptr(a_ptr));
    cc.movdqu(xmm_b, x86::ptr(b_ptr));

    InvokeNode* invoke_node;
    cc.invoke(Out(invoke_node), p_fn, FuncSignature::build<Type::Vec128, Type::Vec128, Type::Vec128>(call_conv_id));

    invoke_node->set_arg(0, xmm_a);
    invoke_node->set_arg(1, xmm_b);
    invoke_node->set_ret(0, xmm_a);

    cc.movdqu(x86::ptr(result_ptr), xmm_a);

    cc.end_func();
  }

  bool run(void*, String&, String&) override { return true; }
};
#endif

// `x86_32`: the 32-bit configurations, which (like upstream on a 32-bit
// host) do not add FuncCallAVXClobber (`sizeof(void*) == 8` in its add());
// `win`: the Windows configurations, which add FuncCallSIMD {__vectorcall}
// and not AllocArgsVec, as upstream on a Windows host.
static void add_x86_tests(TestApp& app, bool x86_32, bool win) {
  app.add_t<X86Test_NoCode>();
  app.add_t<X86Test_NoAlign>();
  app.add_t<X86Test_IndirectBranchProtection>();
  app.add_t<X86Test_AlignBase>();
  app.add_t<X86Test_JumpMerge>();
  app.add_t<X86Test_JumpCross>();
  app.add_t<X86Test_JumpMany>();
  app.add_t<X86Test_JumpUnreachable1>();
  app.add_t<X86Test_JumpUnreachable2>();
  app.add_t<X86Test_JumpTable1>();
  app.add_t<X86Test_JumpTable2>();
  app.add_t<X86Test_JumpTable3>();
  app.add_t<X86Test_JumpTable4>();
  app.add_t<X86Test_AllocBase>();
  app.add_t<X86Test_AllocMany1>();
  app.add_t<X86Test_AllocMany2>();
  app.add_t<X86Test_AllocInt8>();
  app.add_t<X86Test_AllocUnhandledArg>();
  app.add_t<X86Test_AllocArgsIntPtr>();
  app.add_t<X86Test_AllocArgsFloat>();
  app.add_t<X86Test_AllocArgsDouble>();
#if ASMJIT_ARCH_X86
  // Its add() skips it on a Windows host ("Not supported on Windows").
  if (!win)
    app.add(new X86Test_AllocArgsVec());
#endif
  app.add_t<X86Test_AllocRetFloat1>();
  app.add_t<X86Test_AllocRetFloat2>();
  app.add_t<X86Test_AllocRetDouble1>();
  app.add_t<X86Test_AllocRetDouble2>();
  app.add_t<X86Test_AllocStack>();
  app.add_t<X86Test_Imul1>();
  app.add_t<X86Test_Imul2>();
  app.add_t<X86Test_Idiv1>();
  app.add_t<X86Test_Setz>();
  app.add_t<X86Test_ShlRor>();
  app.add_t<X86Test_GpbLo1>();
  app.add_t<X86Test_GpbLo2>();
  app.add_t<X86Test_RepMovsb>();
  app.add_t<X86Test_IfElse1>();
  app.add_t<X86Test_IfElse2>();
  app.add_t<X86Test_IfElse3>();
  app.add_t<X86Test_IfElse4>();
  app.add_t<X86Test_Memcpy>();
  app.add_t<X86Test_ExtraBlock>();
  app.add_t<X86Test_AlphaBlend>();
  app.add(new X86Test_AVX512_KK());
  app.add(new X86Test_AVX512_TernLog());
  app.add_t<X86Test_FuncArgInt8>();
  app.add_t<X86Test_FuncCallBase1>();
  app.add_t<X86Test_FuncCallBase2>();
  app.add_t<X86Test_FuncCallStd>();
  app.add_t<X86Test_FuncCallFast>();
#if ASMJIT_ARCH_X86
  app.add(new X86Test_FuncCallSIMD(false));
  if (win) {
#ifdef _MSC_VER
    app.add(new X86Test_FuncCallSIMD(true));
#else
    app.add(new X86Test_FuncCallSIMDVectorCall());
#endif
  }
#endif
  app.add_t<X86Test_FuncCallLight>();
  app.add_t<X86Test_FuncCallManyArgs>();
  app.add_t<X86Test_FuncCallDuplicateArgs>();
  app.add_t<X86Test_FuncCallImmArgs>();
  app.add_t<X86Test_FuncCallPtrArgs>();
  app.add_t<X86Test_FuncCallRefArgs>();
  app.add_t<X86Test_FuncCallFloatAsXmmRet>();
  app.add_t<X86Test_FuncCallDoubleAsXmmRet>();
  app.add_t<X86Test_FuncCallConditional>();
  app.add_t<X86Test_FuncCallMultiple>();
  app.add_t<X86Test_FuncCallRecursive>();
  app.add_t<X86Test_FuncCallVarArg1>();
  app.add_t<X86Test_FuncCallVarArg2>();
  app.add_t<X86Test_FuncCallInt64Arg>();
  app.add_t<X86Test_FuncCallMisc1>();
  app.add_t<X86Test_FuncCallMisc2>();
  app.add_t<X86Test_FuncCallMisc3>();
  app.add_t<X86Test_FuncCallMisc4>();
  app.add_t<X86Test_FuncCallMisc5>();
  app.add_t<X86Test_FuncCallMisc6>();
  if (!x86_32)
    app.add(new X86Test_FuncCallAVXClobber());
  app.add_t<X86Test_VecToScalar>();
  app.add_t<X86Test_MiscLocalConstPool>();
  app.add_t<X86Test_MiscGlobalConstPool>();
  app.add_t<X86Test_MiscMultiRet>();
  app.add_t<X86Test_MiscMultiFunc>();
  app.add_t<X86Test_MiscUnfollow>();
}

int main(int argc, char* argv[]) {
  if (argc < 2) {
    fprintf(stderr, "usage: compiler_logs x86-linux|x86-win|x64-sysv|x64-win|a64-linux|a64-apple [ra-debug]\n");
    return 1;
  }

  const char* config = argv[1];
  bool ra_debug = argc >= 3 && strcmp(argv[2], "ra-debug") == 0;
  Environment env;
  CpuFeatures features;
  bool x86 = true;
  bool x86_32 = false;
  bool win = false;

  // The CPU features asmjit_test_compiler.cpp uses for a non-host architecture.
  x86_32 = strcmp(config, "x86-linux") == 0 || strcmp(config, "x86-win") == 0;
  // The test sources pass host types (`size_t`) to FuncSignature::build<>(),
  // so a configuration must be produced by a build of the same bitness.
  if ((x86_32 || strncmp(config, "x64", 3) == 0) && x86_32 != (sizeof(void*) == 4)) {
    fprintf(stderr, "'%s' needs a %s build\n", config, x86_32 ? "32-bit" : "64-bit");
    return 1;
  }
  if (x86_32 || strcmp(config, "x64-sysv") == 0 || strcmp(config, "x64-win") == 0) {
    win = strcmp(config, "x64-win") == 0 || strcmp(config, "x86-win") == 0;
    env = Environment(x86_32 ? Arch::kX86 : Arch::kX64, SubArch::kUnknown, Vendor::kUnknown,
                      win ? Platform::kWindows : Platform::kLinux,
                      win ? PlatformABI::kMSVC : PlatformABI::kGNU);
    features.add(CpuFeatures::X86::kADX, CpuFeatures::X86::kAVX, CpuFeatures::X86::kAVX2,
                 CpuFeatures::X86::kBMI, CpuFeatures::X86::kBMI2, CpuFeatures::X86::kCMOV,
                 CpuFeatures::X86::kF16C, CpuFeatures::X86::kFMA, CpuFeatures::X86::kFPU,
                 CpuFeatures::X86::kI486, CpuFeatures::X86::kLZCNT, CpuFeatures::X86::kMMX,
                 CpuFeatures::X86::kMMX2, CpuFeatures::X86::kPOPCNT, CpuFeatures::X86::kSSE,
                 CpuFeatures::X86::kSSE2, CpuFeatures::X86::kSSE3, CpuFeatures::X86::kSSSE3,
                 CpuFeatures::X86::kSSE4_1, CpuFeatures::X86::kSSE4_2);
  }
  else if (strcmp(config, "a64-linux") == 0 || strcmp(config, "a64-apple") == 0) {
    bool apple = strcmp(config, "a64-apple") == 0;
    x86 = false;
    env = Environment(Arch::kAArch64, SubArch::kUnknown, Vendor::kUnknown,
                      apple ? Platform::kOSX : Platform::kLinux,
                      apple ? PlatformABI::kDarwin : PlatformABI::kGNU);
    features.add(CpuFeatures::ARM::kAES, CpuFeatures::ARM::kASIMD, CpuFeatures::ARM::kIDIVA,
                 CpuFeatures::ARM::kIDIVT, CpuFeatures::ARM::kPMULL);
  }
  else {
    fprintf(stderr, "unknown config '%s'\n", config);
    return 1;
  }

  TestApp app;
  if (x86)
    add_x86_tests(app, x86_32, win);
  else
    compiler_add_a64_tests(app);

  for (std::unique_ptr<TestCase>& test : app._tests) {
    CodeHolder code;
    SimpleErrorHandler error_handler;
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

    test->compile(*cc);
    Error err = error_handler._err;
    if (err == Error::kOk)
      err = cc->finalize();

    printf("=== %s\n%s", test->name(), logger.data());
    if (err != Error::kOk)
      printf("ERROR %u: %s\n", unsigned(err), error_handler._message.data());
  }
  return 0;
}
