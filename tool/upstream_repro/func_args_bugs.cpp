// Runs EmitHelper::emit_args_assignment() of upstream asmjit for argument
// assignments whose code differs from the port, to prove the upstream bugs
// the port deviates from (tool/upstream_func/deviations.patch applies the
// port's fixes to upstream; built with it, this program prints the port's
// code and the expected values):
//
// 1) AArch64 (core/emithelper.cpp): with dynamic stack alignment and no
//    frame pointer, FuncArgsContext keeps the arguments passed by stack in a
//    register picked by ctz() of the available registers, which can be the
//    destination of another argument. That variable is done and never moves;
//    AArch64 has no register swap, so the argument whose destination it
//    holds is moved to a scratch register, then back, forever (the logger
//    below ends the emission after 40 lines). x86 swaps them with `xchg`.
//    (Upstream's A64 emit_prolog() does not set the stack arguments register
//    up for a dynamically aligned frame either.)
// 2) x86 (x86/x86emithelper.cpp, emit_arg_move()): a destination typed as
//    scalar TypeId::kFloat32/kFloat64 is not `TypeUtils::is_vec()`, so the
//    move into a vector register fails with kInvalidState.
// 3) x86 emit_arg_move(): the float conversions use the instructions of the
//    other direction: f64 -> f32 emits `cvtss2sd` (and `cvtps2pd` for
//    vectors), f32 -> f64 emits `cvtsd2ss` (`cvtpd2ps`). The functions are
//    executed: `float f(float, double b)` returning b converted to float,
//    and `double g(float a)` returning a converted to double.
// 4) With AVX the scalar conversions are emitted with two operands
//    (`vcvtss2sd xmm2, xmm1`), which fails with kInvalidInstruction.
//
// The AArch64 part only emits code; the x86 part executes it, so build for
// x86_64 against an x86_64 static Release build of upstream (U = upstream
// source, L = libasmjit.a); on Apple Silicon it runs under Rosetta:
//
//   clang++ -arch x86_64 -std=c++17 -O1 -DASMJIT_STATIC -I$U \
//     func_args_bugs.cpp $L -o func_args_bugs && ./func_args_bugs
//
// Observed with upstream asmjit-master (2026-11-29), Rosetta 2
// (`<Reg-10>` is the register type RegUtils::signature_of_vec_by_size()
// gives for 8 bytes, see x86_emit_helper.dart):
//
//   1) a64 int64 x9, arg0 -> x1, arg8 (stack) -> x9, dynamic alignment:
//   sub sp, sp, 64
//   mov x2, x0
//   mov x0, x2
//   mov x2, x0
//   ... (the same two moves until the logger stops it)
//   LOOP (stopped after 40 lines)
//   2)    x64 float -> xmm2 typed Float32: err=InvalidState
//      x64 double -> xmm2 typed Float64: err=InvalidState
//   3) x64 f(float, double b) returning (float)b:
//   cvtss2sd xmm2, <Reg-10>?1
//   movaps xmm0, xmm2
//   ret
//      f(0, 2.5) = 0 (expected 2.5)
//      x64 g(float a) returning (double)a:
//   cvtsd2ss <Reg-10>?2, xmm0
//   movaps xmm0, xmm2
//   ret
//      g(2.5) = 0 (expected 2.5)
//   4) x64 AVX f(float, double b) returning (float)b:
//      err=InvalidInstruction
//
// With deviations.patch: 1) `mov x2, x1; mov x1, x0; ldr x9, [x2]`, err=Ok;
// 2) err=Ok; 3) `cvtsd2ss`, f(0, 2.5) = 2.5, `cvtss2sd`, g(2.5) = 2.5;
// 4) `vcvtsd2ss xmm2, xmm2, <Reg-10>?1`.
#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/a64.h>

#include <setjmp.h>
#include <stdio.h>
#include <string.h>

using namespace asmjit;

static jmp_buf loop_jmp;

// A logger that prints the log and ends the emission after 40 lines.
class LimitLogger : public Logger {
public:
  uint32_t _lines = 0;

  Error _log(const char* data, size_t size = SIZE_MAX) noexcept override {
    if (size == SIZE_MAX)
      size = strlen(data);
    fwrite(data, 1, size, stdout);
    for (size_t i = 0; i < size; i++)
      _lines += data[i] == '\n';
    if (_lines >= 40)
      longjmp(loop_jmp, 1);
    return Error::kOk;
  }
};

static void a64_stack_args_reg_loop() {
  printf("1) a64 int64 x9, arg0 -> x1, arg8 (stack) -> x9, dynamic alignment:\n");
  Environment env(Arch::kAArch64, SubArch::kUnknown, Vendor::kUnknown, Platform::kLinux, PlatformABI::kGNU);

  FuncSignature sig(CallConvId::kCDecl, FuncSignature::kNoVarArgs, TypeId::kVoid);
  for (uint32_t i = 0; i < 9; i++)
    sig.add_arg(TypeId::kInt64);

  FuncDetail fd;
  fd.init(sig, env);
  FuncFrame frame;
  frame.init(fd);
  frame.set_local_stack_size(32);
  frame.set_local_stack_alignment(32);

  FuncArgsAssignment args(&fd);
  args.assign_reg(0, a64::x1);
  args.assign_reg(8, a64::x9);
  args.update_func_frame(frame);
  frame.finalize();

  CodeHolder code;
  LimitLogger logger;
  code.init(env);
  code.set_logger(&logger);
  a64::Assembler a(&code);

  if (setjmp(loop_jmp) != 0) {
    printf("LOOP (stopped after 40 lines)\n");
    return;
  }
  a.emit_prolog(frame);
  Error err = a.emit_args_assignment(frame, args);
  printf("err=%s\n", DebugUtils::error_as_string(err));
}

static void x64_scalar_float_type(TypeId arg_type, TypeId dst_type, const char* name) {
  Environment env = Environment::host();
  FuncSignature sig(CallConvId::kCDecl, FuncSignature::kNoVarArgs, TypeId::kVoid);
  sig.add_arg(arg_type);

  FuncDetail fd;
  fd.init(sig, env);
  FuncFrame frame;
  frame.init(fd);

  FuncArgsAssignment args(&fd);
  args.assign_reg(0, x86::xmm2, dst_type);
  args.update_func_frame(frame);
  frame.finalize();

  CodeHolder code;
  code.init(env);
  x86::Assembler a(&code);
  Error err = a.emit_args_assignment(frame, args);
  printf("   x64 %s: err=%s\n", name, DebugUtils::error_as_string(err));
}

// Assigns the argument `arg` to xmm2 with type `dst_type` and returns xmm2.
static void* x64_convert(JitRuntime& rt, const FuncSignature& sig, uint32_t arg, TypeId dst_type, bool avx = false) {
  FuncDetail fd;
  fd.init(sig, rt.environment());
  FuncFrame frame;
  frame.init(fd);
  if (avx)
    frame.set_avx_enabled();

  FuncArgsAssignment args(&fd);
  args.assign_reg(arg, x86::xmm2, dst_type);
  args.update_func_frame(frame);
  frame.finalize();

  StringLogger logger;
  CodeHolder code;
  code.init(rt.environment());
  code.set_logger(&logger);
  x86::Assembler a(&code);
  a.emit_prolog(frame);
  Error err = a.emit_args_assignment(frame, args);
  if (err != Error::kOk) {
    printf("%s   err=%s\n", logger.data(), DebugUtils::error_as_string(err));
    return nullptr;
  }
  a.movaps(x86::xmm0, x86::xmm2);
  a.emit_epilog(frame);
  printf("%s", logger.data());

  void* fn = nullptr;
  rt.add(&fn, &code);
  return fn;
}

int main() {
  a64_stack_args_reg_loop();

  printf("2) ");
  x64_scalar_float_type(TypeId::kFloat32, TypeId::kFloat32, "float -> xmm2 typed Float32");
  x64_scalar_float_type(TypeId::kFloat64, TypeId::kFloat64, "double -> xmm2 typed Float64");

  JitRuntime rt;
  printf("3) x64 f(float, double b) returning (float)b:\n");
  using F = float (*)(float, double);
  F f = (F)x64_convert(rt, FuncSignature::build<float, float, double>(), 1, TypeId::kFloat32x1);
  printf("   f(0, 2.5) = %g (expected 2.5)\n", double(f(0.0f, 2.5)));

  printf("   x64 g(float a) returning (double)a:\n");
  using G = double (*)(float);
  G g = (G)x64_convert(rt, FuncSignature::build<double, float>(), 0, TypeId::kFloat64x1);
  printf("   g(2.5) = %g (expected 2.5)\n", g(2.5f));

  printf("4) x64 AVX f(float, double b) returning (float)b:\n");
  x64_convert(rt, FuncSignature::build<float, float, double>(), 1, TypeId::kFloat32x1, true);
  return 0;
}
