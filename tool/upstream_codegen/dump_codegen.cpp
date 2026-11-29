// Runs the code generators of upstream asmjit-testing/bench/
// asmjit_bench_codegen_{x86,a64}.cpp once per emitter (as their
// benchmark_*_function() drivers do) and prints the machine code each one
// produced, for test/data/asmjit_bench_codegen.txt:
//
//   <arch>;<test>;<emitter>;<hex bytes of the flattened sections>
//
// <emitter> is Assembler, Assembler+PrologEpilog or Compiler. The Builder
// (finalized to an assembler) must produce the bytes of the Assembler
// (Builder) and of the Assembler with prolog/epilog (Builder+PrologEpilog);
// the program fails if it does not. See build.sh.
#include "asmjit-testing/bench/asmjit_bench_codegen_x86.cpp"
#include "asmjit-testing/bench/asmjit_bench_codegen_a64.cpp"

#include <stdlib.h>
#include <string>

static std::string hex_of(CodeHolder& code) {
  code.flatten();
  code.resolve_cross_section_fixups();
  std::string out;
  char buf[3];
  for (Section* section : code.sections_by_order()) {
    // Sections are laid out at their offsets; the gaps are zeros.
    size_t off = size_t(section->offset());
    while (out.size() / 2 < off) out += "00";
    const CodeBuffer& b = section->buffer();
    for (size_t i = 0; i < b.size(); i++) {
      snprintf(buf, sizeof(buf), "%02X", b.data()[i]);
      out += buf;
    }
  }
  return out;
}

template<typename EmitterT, typename FuncT>
static std::string run(Arch arch, const FuncT& func) {
  CodeHolder code;
  asmjit_perf_utils::TestErrorHandler eh;
  Environment env(arch);
  code.init(env);
  code.set_error_handler(&eh);
  EmitterT emitter;
  code.attach(&emitter);
  func(emitter);
  return hex_of(code);
}

static const char* arch_name(Arch arch) {
  return arch == Arch::kX86 ? "x86" : arch == Arch::kX64 ? "x64" : "a64";
}

template<typename AssemblerT, typename BuilderT, typename CompilerT, typename Fn>
static void test(Arch arch, const char* name, const Fn& fn) {
  std::string a = run<AssemblerT>(arch, [&](AssemblerT& cc) { fn(cc, false); });
  std::string ap = run<AssemblerT>(arch, [&](AssemblerT& cc) { fn(cc, true); });
  std::string b = run<BuilderT>(arch, [&](BuilderT& cc) { fn(cc, false); cc.finalize(); });
  std::string bp = run<BuilderT>(arch, [&](BuilderT& cc) { fn(cc, true); cc.finalize(); });
  std::string c = run<CompilerT>(arch, [&](CompilerT& cc) { fn(cc, true); cc.finalize(); });
  if (a != b || ap != bp) {
    fprintf(stderr, "%s %s: the Builder and the Assembler differ\n", arch_name(arch), name);
    exit(1);
  }
  printf("%s;%s;Assembler;%s\n", arch_name(arch), name, a.c_str());
  printf("%s;%s;Assembler+PrologEpilog;%s\n", arch_name(arch), name, ap.c_str());
  printf("%s;%s;Compiler;%s\n", arch_name(arch), name, c.c_str());
}

template<typename Fn>
static void x86_test(Arch arch, const char* name, const Fn& fn) {
  test<x86::Assembler, x86::Builder, x86::Compiler>(arch, name, fn);
}

int main() {
  printf("# Machine code of the code generators of upstream asmjit-testing/bench/\n");
  printf("# asmjit_bench_codegen_{x86,a64}.cpp, by tool/upstream_codegen; do not edit.\n");
  printf("# arch;test;emitter;hex (the Builder produces the bytes of the Assembler)\n");
  for (Arch arch : {Arch::kX86, Arch::kX64}) {
    x86_test(arch, "EmptyFunction", [](BaseEmitter& e, bool pe) { generate_empty_function(e, pe); });
    for (uint32_t n : {4u, 16u, 32u, 64u}) {
      char name[32];
      snprintf(name, sizeof(name), "NOpsSequence%u", n);
      x86_test(arch, name, [n](BaseEmitter& e, bool pe) { generate_n_ops_sequence(e, n, pe); });
    }
    x86_test(arch, "GpSequenceReg", [](BaseEmitter& e, bool pe) { generate_gp_sequence(e, InstForm::kReg, pe); });
    x86_test(arch, "GpSequenceMem", [](BaseEmitter& e, bool pe) { generate_gp_sequence(e, InstForm::kMem, pe); });
    x86_test(arch, "SseSequenceReg", [](BaseEmitter& e, bool pe) { generate_sse_sequence(e, InstForm::kReg, pe); });
    x86_test(arch, "SseSequenceMem", [](BaseEmitter& e, bool pe) { generate_sse_sequence(e, InstForm::kMem, pe); });
    x86_test(arch, "AvxSequenceReg", [](BaseEmitter& e, bool pe) { generate_avx_sequence(e, InstForm::kReg, pe); });
    x86_test(arch, "AvxSequenceMem", [](BaseEmitter& e, bool pe) { generate_avx_sequence(e, InstForm::kMem, pe); });
    x86_test(arch, "Avx512SequenceReg", [](BaseEmitter& e, bool pe) { generate_avx512_sequence(e, InstForm::kReg, pe); });
    x86_test(arch, "Avx512SequenceMem", [](BaseEmitter& e, bool pe) { generate_avx512_sequence(e, InstForm::kMem, pe); });
    x86_test(arch, "SseAlphaBlend", [](BaseEmitter& e, bool pe) { asmtest::generate_sse_alpha_blend(e, pe); });
  }
  test<a64::Assembler, a64::Builder, a64::Compiler>(Arch::kAArch64, "GpSequence",
    [](BaseEmitter& e, bool pe) { generate_gp_sequence(e, pe); });
  return 0;
}
