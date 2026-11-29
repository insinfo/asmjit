// Runs UniCompiler functions of upstream asmjit (x86_64 build) whose code
// differs from the port, to prove the upstream bugs the port deviates from:
//
// 1) emit_mv(kStoreExtractU16) without SSE4.1 stores the 32-bit temporary
//    (`mov [m], eax`): the two bytes after the element are overwritten.
// 2) emit_vm(kLoadInsertF32) passes the element index as the immediate of
//    `insertps` (SSE4.1; `vinsertps` with AVX), where bits 3:0 are the zero
//    mask and bits 5:4 the destination element: index 1 zeroes element 0
//    and inserts into element 0, index 2 inserts into element 0 and zeroes
//    element 1, and so on.
//
// Build against an x86_64 static Release build of upstream (U = upstream
// source, L = libasmjit.a); on Apple Silicon it runs under Rosetta:
//
//   clang++ -arch x86_64 -std=c++17 -O1 -DASMJIT_STATIC -I$U \
//     ujit_x86_bugs.cpp $L -o ujit_x86_bugs && ./ujit_x86_bugs
//
// Observed with upstream asmjit-master (2026-11-28), Rosetta 2:
//
//   storeExtractU16(idx=1) sse2:             12 13 00 00 ee ee ee ee
//   expected:                                12 13 ee ee ee ee ee ee
//   loadInsertF32(idx=1) sse4.1:             00 00 00 00 ee ee ee ee ee ee ee ee ee ee ee ee
//   expected:                                ee ee ee ee 10 11 12 13 ee ee ee ee ee ee ee ee
//   loadInsertF32(idx=2) sse4.1:             10 11 12 13 00 00 00 00 ee ee ee ee ee ee ee ee
//   expected:                                ee ee ee ee ee ee ee ee 10 11 12 13 ee ee ee ee
//   loadInsertF32(idx=3) sse4.1:             00 00 00 00 00 00 00 00 ee ee ee ee ee ee ee ee
//   expected:                                ee ee ee ee ee ee ee ee ee ee ee ee 10 11 12 13
#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/ujit.h>

#include <stdio.h>
#include <string.h>

using namespace asmjit;
using namespace asmjit::ujit;

typedef void (*Func)(void* dst, const void* src);

template<typename Fn>
static Func build(JitRuntime& rt, const CpuFeatures& features, Fn&& body) {
  CodeHolder code;
  code.init(rt.environment(), features);
  x86::Compiler cc(&code);
  UniCompiler uc(&cc, features, CpuHints::kNone);

  FuncNode* node = uc.add_func(FuncSignature::build<void, void*, const void*>());
  Gp dst = uc.new_gpz("dst");
  Gp src = uc.new_gpz("src");
  node->set_arg(0, dst);
  node->set_arg(1, src);
  body(uc, dst, src);
  uc.end_func();
  cc.finalize();

  Func fn;
  if (rt.add(&fn, &code) != Error::kOk)
    return nullptr;
  return fn;
}

static void dump(const char* title, const uint8_t* p, size_t n) {
  printf("%-40s", title);
  for (size_t i = 0; i < n; i++)
    printf(" %02x", p[i]);
  printf("\n");
}

int main() {
  JitRuntime rt;

  CpuFeatures sse2;
  sse2.add(CpuFeatures::X86::kSSE, CpuFeatures::X86::kSSE2);

  CpuFeatures sse41(sse2);
  sse41.add(CpuFeatures::X86::kSSE3, CpuFeatures::X86::kSSSE3, CpuFeatures::X86::kSSE4_1);

  uint8_t src[16];
  for (uint32_t i = 0; i < 16; i++)
    src[i] = uint8_t(0x10 + i);

  // 1) kStoreExtractU16, index 1, without SSE4.1.
  {
    Func fn = build(rt, sse2, [](UniCompiler& uc, Gp dst, Gp src) {
      Vec v = uc.new_vec128("v");
      uc.v_loadu128(v, mem_ptr(src));
      uc.v_store_extract_u16(mem_ptr(dst), v, 1);
    });
    uint8_t out[8];
    memset(out, 0xEE, sizeof(out));
    fn(out, src);
    dump("storeExtractU16(idx=1) sse2:", out, sizeof(out));
    printf("%-40s 12 13 ee ee ee ee ee ee\n", "expected:");
  }

  // 2) kLoadInsertF32 with SSE4.1, indexes 1..3.
  for (uint32_t idx = 1; idx < 4; idx++) {
    Func fn = build(rt, sse41, [idx](UniCompiler& uc, Gp dst, Gp src) {
      Vec v = uc.new_vec128("v");
      uc.v_loadu128(v, mem_ptr(dst));
      uc.v_insert_f32(v, mem_ptr(src), idx);
      uc.v_storeu128(mem_ptr(dst), v);
    });
    uint8_t out[16];
    memset(out, 0xEE, sizeof(out));
    fn(out, src);
    char title[64];
    snprintf(title, sizeof(title), "loadInsertF32(idx=%u) sse4.1:", idx);
    dump(title, out, 16);
    uint8_t exp[16];
    memset(exp, 0xEE, sizeof(exp));
    memcpy(exp + idx * 4, src, 4);
    dump("expected:", exp, 16);
  }

  return 0;
}
