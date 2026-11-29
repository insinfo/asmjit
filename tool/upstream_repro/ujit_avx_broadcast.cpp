// Runs 256-bit UniCompiler broadcasts of upstream asmjit compiled for AVX
// without AVX2 (the vector width forced to 256 bits with init_vec_width():
// max_vec_width_from_cpu_features() requires AVX2 for 256 bits, so only a
// user that forces the width gets this code), to prove the upstream bug the
// port deviates from: emit_2v() broadcasts into the low 128 bits and then
// "copies" them to the high 128 bits with `vinsertf128 ymm, ymm, xmm, 0`,
// which inserts the low half into itself; the VEX.128 instructions that
// made the low half zeroed the high half, so the upper 16 bytes are 0.
// Broadcasts of 32/64-bit elements from memory use vbroadcastss/sd and are
// correct.
//
// Each case is `void f(uint8_t dst[32], const uint8_t src[16])`; the
// source of the broadcast is src[0..] (memory), a GP register loaded from
// it or an XMM register loaded from it. The program prints the listing and
// the 32 bytes the function stores (0xEE before the call).
//
// AVX must be available on the host (no Rosetta 2). Built with MSVC x64 on
// Windows (U = upstream source, L = asmjit.lib of a static Release build):
//
//   cl /nologo /MD /std:c++17 /O1 /EHsc /DASMJIT_STATIC /I%U% ujit_avx_broadcast.cpp %L%
//
// Observed with upstream asmjit-master (2026-11-29), Intel i3-1215U:
//   (see the end of the file)
#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/ujit.h>

#include <stdio.h>
#include <string.h>

using namespace asmjit;
using namespace asmjit::ujit;

typedef void (*Func)(void* dst, const void* src);

enum class Src { kMem, kGp, kXmm };

static const char* src_name(Src s) {
  return s == Src::kMem ? "mem" : s == Src::kGp ? "gp" : "xmm";
}

static void run(JitRuntime& rt, const char* name, UniOpVV op, Src src_kind) {
  CpuFeatures features;
  features.add(CpuFeatures::X86::kSSE, CpuFeatures::X86::kSSE2, CpuFeatures::X86::kSSE3,
               CpuFeatures::X86::kSSSE3, CpuFeatures::X86::kSSE4_1, CpuFeatures::X86::kSSE4_2,
               CpuFeatures::X86::kPOPCNT, CpuFeatures::X86::kAVX);

  StringLogger logger;
  CodeHolder code;
  code.init(rt.environment(), features);
  code.set_logger(&logger);

  x86::Compiler cc(&code);
  cc.add_diagnostic_options(DiagnosticOptions::kValidateAssembler | DiagnosticOptions::kValidateIntermediate);

  UniCompiler uc(&cc, features, CpuHints::kNone);
  uc.init_vec_width(VecWidth::k256);

  FuncNode* node = uc.add_func(FuncSignature::build<void, void*, const void*>());
  Gp dst = uc.new_gpz("dst");
  Gp src = uc.new_gpz("src");
  node->set_arg(0, dst);
  node->set_arg(1, src);

  Vec v = uc.new_vec256("v");
  switch (src_kind) {
    case Src::kMem:
      uc.emit_2v(op, v, mem_ptr(src));
      break;
    case Src::kGp: {
      Gp g = uc.new_gp64("g");
      if (op == UniOpVV::kBroadcastU8Z)
        uc.load_u8(g.r32(), mem_ptr(src));
      else
        uc.load_u64(g, mem_ptr(src));
      uc.emit_2v(op, v, g);
      break;
    }
    case Src::kXmm: {
      Vec x = uc.new_vec128("x");
      uc.v_loadu128(x, mem_ptr(src));
      uc.emit_2v(op, v, x);
      break;
    }
  }
  uc.v_storeu256(mem_ptr(dst), v);
  uc.end_func();

  Error err = cc.finalize();
  printf("%s from %s:\n", name, src_name(src_kind));
  const char* s = strstr(logger.data(), ".section");
  printf("%s", s ? s : logger.data());
  if (err != Error::kOk) {
    printf("  finalize: %s\n", DebugUtils::error_as_string(err));
    return;
  }

  Func fn;
  if (rt.add(&fn, &code) != Error::kOk) {
    printf("  rt.add failed\n");
    return;
  }

  uint8_t in[16];
  for (uint32_t i = 0; i < 16; i++)
    in[i] = uint8_t(0x10 + i);
  uint8_t out[32];
  memset(out, 0xEE, sizeof(out));
  fn(out, in);
  printf("  result:");
  for (uint32_t i = 0; i < 32; i++)
    printf(" %02x", out[i]);
  printf("\n");
}

int main() {
  JitRuntime rt;
  if (!CpuInfo::host().features().x86().has_avx()) {
    printf("the host has no AVX\n");
    return 1;
  }

  for (Src s : { Src::kMem, Src::kGp, Src::kXmm }) {
    run(rt, "broadcastU8", UniOpVV::kBroadcastU8, s);
    run(rt, "broadcastU16", UniOpVV::kBroadcastU16, s);
    run(rt, "broadcastU32", UniOpVV::kBroadcastU32, s);
    run(rt, "broadcastU64", UniOpVV::kBroadcastU64, s);
    run(rt, "broadcastF32", UniOpVV::kBroadcastF32, s);
    run(rt, "broadcastF64", UniOpVV::kBroadcastF64, s);
  }
  run(rt, "broadcastU8Z", UniOpVV::kBroadcastU8Z, Src::kGp);
  return 0;
}
