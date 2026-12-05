// Dumps what upstream Blend2D's JIT pipeline generator produces, for the
// Dart port of blend2d/pipeline/jit (test/blend2d/jit/).
//
//   jit_dump offsets
//     The offsets of the pipeline data fields that generated code reads
//     (ContextData, FillData, FetchData, MaskCommand) and of the fields of
//     the constant table (`common_table`), as `<name> <offset>` lines.
//
//   jit_dump listing <profile> <hints> <signatures.txt>
//     For each signature (hex, one per line, `#` comments) compiles the
//     pipeline exactly as `PipeDynamicRuntime::_compile_fill_func()` does,
//     with the CPU features of <profile> (sse2, sse41, avx2fma, avx512 on
//     x86_64 builds; a64 on arm64 builds) and CpuHints <hints> (hex), and
//     prints `=== <signature>` followed by the final assembly (the
//     StringLogger of the CodeHolder, as `_logger_enabled` logs it, without
//     machine code). `!null` when the compiler returns no function, `!crash
//     <signal>` when upstream crashes.
//
// Built by tool/upstream_blend2d/build.sh (needs the library built with JIT,
// the default); see tool/gen_blend2d_jit_data.dart.

#include <blend2d/core/api-internal_p.h>
#include <blend2d/pipeline/pipedefs_p.h>
#include <blend2d/pipeline/jit/compoppart_p.h>
#include <blend2d/pipeline/jit/fetchpart_p.h>
#include <blend2d/pipeline/jit/fillpart_p.h>
#include <blend2d/pipeline/jit/pipecompiler_p.h>
#include <blend2d/pipeline/jit/pipecomposer_p.h>
#include <blend2d/pipeline/jit/pipefunction_p.h>
#include <blend2d/tables/tables_p.h>

#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

using namespace bl;
using namespace bl::Pipeline;
using namespace bl::Pipeline::JIT;

// Offsets
// -------

#define OFF(STRUCT, NAME, FIELD) printf("%s::%s %u\n", #STRUCT, NAME, unsigned(BL_OFFSET_OF(STRUCT, FIELD)))

static void dump_offsets() {
  printf("ptr_size %u\n", unsigned(sizeof(void*)));
  printf("sizeof(ContextData) %u\n", unsigned(sizeof(ContextData)));
  printf("sizeof(FillData) %u\n", unsigned(sizeof(FillData)));
  printf("sizeof(FetchData) %u\n", unsigned(sizeof(FetchData)));
  printf("sizeof(MaskCommand) %u\n", unsigned(sizeof(MaskCommand)));

  OFF(ContextData, "dst.pixel_data", dst.pixel_data);
  OFF(ContextData, "dst.stride", dst.stride);
  OFF(ContextData, "dst.size.w", dst.size.w);
  OFF(ContextData, "dst.size.h", dst.size.h);
  OFF(ContextData, "dst.format", dst.format);
  OFF(ContextData, "dst.flags", dst.flags);
  OFF(ContextData, "pixel_origin.x", pixel_origin.x);
  OFF(ContextData, "pixel_origin.y", pixel_origin.y);

  OFF(MaskCommand, "_x0", _x0);
  OFF(MaskCommand, "_x1_and_type", _x1_and_type);
  OFF(MaskCommand, "_value.data", _value.data);
  OFF(MaskCommand, "_value.ptr", _value.ptr);
  OFF(MaskCommand, "_mask_advance", _mask_advance);

#define FILL_BOX(S) \
  OFF(FillData, #S ".box.x0", S.box.x0); \
  OFF(FillData, #S ".box.y0", S.box.y0); \
  OFF(FillData, #S ".box.x1", S.box.x1); \
  OFF(FillData, #S ".box.y1", S.box.y1); \
  OFF(FillData, #S ".alpha", S.alpha)
  FILL_BOX(common);
  FILL_BOX(boxAA);
  FILL_BOX(boxAU);
  FILL_BOX(mask);
  FILL_BOX(analytic);
#undef FILL_BOX
  OFF(FillData, "boxAU.masks", boxAU.masks);
  OFF(FillData, "boxAU.heights", boxAU.heights);
  OFF(FillData, "boxAU.start_width", boxAU.start_width);
  OFF(FillData, "boxAU.inner_width", boxAU.inner_width);
  OFF(FillData, "mask.reserved", mask.reserved);
  OFF(FillData, "mask.mask_command_data", mask.mask_command_data);
  OFF(FillData, "analytic.fill_rule_mask", analytic.fill_rule_mask);
  OFF(FillData, "analytic.bit_top_ptr", analytic.bit_top_ptr);
  OFF(FillData, "analytic.bit_stride", analytic.bit_stride);
  OFF(FillData, "analytic.cell_top_ptr", analytic.cell_top_ptr);
  OFF(FillData, "analytic.cell_stride", analytic.cell_stride);

  using Solid = FetchData::Solid;
  using Pattern = FetchData::Pattern;
  using Gradient = FetchData::Gradient;
#define SOLID(F) printf("FetchData::Solid::%s %u\n", #F, unsigned(BL_OFFSET_OF(Solid, F)))
#define PATTERN(F) printf("FetchData::Pattern::%s %u\n", #F, unsigned(BL_OFFSET_OF(Pattern, F)))
#define GRADIENT(F) printf("FetchData::Gradient::%s %u\n", #F, unsigned(BL_OFFSET_OF(Gradient, F)))
  SOLID(prgb64); SOLID(prgb32); SOLID(reserved32);
  PATTERN(src.pixel_data); PATTERN(src.stride); PATTERN(src.size.w); PATTERN(src.size.h);
  PATTERN(simple.tx); PATTERN(simple.ty); PATTERN(simple.rx); PATTERN(simple.ry); PATTERN(simple.ix);
  PATTERN(simple.wa); PATTERN(simple.wb); PATTERN(simple.wc); PATTERN(simple.wd);
  PATTERN(simple.v_extend_data); PATTERN(simple.v_extend_data.stride); PATTERN(simple.v_extend_data.y_stop);
  PATTERN(simple.v_extend_data.y_rewind_offset); PATTERN(simple.v_extend_data.pixel_ptr_rewind_offset);
  PATTERN(affine.xx); PATTERN(affine.xy); PATTERN(affine.yx); PATTERN(affine.yy); PATTERN(affine.tx);
  PATTERN(affine.ty); PATTERN(affine.ox); PATTERN(affine.oy); PATTERN(affine.rx); PATTERN(affine.ry);
  PATTERN(affine.xx2); PATTERN(affine.xy2); PATTERN(affine.min_x); PATTERN(affine.min_y);
  PATTERN(affine.max_x); PATTERN(affine.max_y); PATTERN(affine.cor_x); PATTERN(affine.cor_y);
  PATTERN(affine.tw); PATTERN(affine.th); PATTERN(affine.addr_mul16); PATTERN(affine.addr_mul32);
  GRADIENT(lut.data); GRADIENT(lut.size);
  GRADIENT(linear.pt); GRADIENT(linear.dy); GRADIENT(linear.dy.u64); GRADIENT(linear.dt); GRADIENT(linear.dt.u64);
  GRADIENT(linear.maxi); GRADIENT(linear.rori);
  GRADIENT(radial.tx); GRADIENT(radial.ty); GRADIENT(radial.yx); GRADIENT(radial.yy); GRADIENT(radial.amul4);
  GRADIENT(radial.inv2a); GRADIENT(radial.sq_fr); GRADIENT(radial.sq_inv2a); GRADIENT(radial.b0);
  GRADIENT(radial.dd0); GRADIENT(radial.by); GRADIENT(radial.ddy); GRADIENT(radial.f32_ddd);
  GRADIENT(radial.f32_bd); GRADIENT(radial.maxi); GRADIENT(radial.rori);
  GRADIENT(conic.tx); GRADIENT(conic.ty); GRADIENT(conic.yx); GRADIENT(conic.yy); GRADIENT(conic.q_coeff);
  GRADIENT(conic.n_div_1_2_4); GRADIENT(conic.offset); GRADIENT(conic.xx); GRADIENT(conic.maxi);
  GRADIENT(conic.rori);
#undef SOLID
#undef PATTERN
#undef GRADIENT

  // Constant table.
  const bl::CommonTable& ct = bl::common_table;
  const uint8_t* base = reinterpret_cast<const uint8_t*>(&ct);
#define CT(F) printf("CommonTable::%s %u\n", #F, unsigned(reinterpret_cast<const uint8_t*>(&ct.F) - base))
  printf("sizeof(VecConstTable) %u\n", unsigned(sizeof(asmjit::ujit::VecConstTable)));
  printf("sizeof(CommonTable) %u\n", unsigned(sizeof(bl::CommonTable)));
  CT(p_0000000000000000); CT(p_FFFFFFFFFFFFFFFF); CT(f64_round_magic);
  CT(p_007F007F007F007F); CT(p_0080008000800080); CT(p_0101010101010101); CT(p_0200020002000200);
  CT(p_3030303030303030); CT(p_0000010000000100); CT(p_0000020000000200); CT(p_0002000000020000);
  CT(p_00FFFFFF00FFFFFF); CT(p_0101000001010000); CT(p_FF000000FF000000); CT(p_FFFF0000FFFF0000);
  CT(p_000000FF00FF00FF); CT(p_0000800000000000); CT(p_0000FFFFFFFFFFFF); CT(p_00FF000000000000);
  CT(p_0101010100000000); CT(p_FFFF000000000000); CT(p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0);
  CT(u32_0_1_2_3); CT(u32_4_4_4_4); CT(f32_4); CT(f32_8); CT(f32_16); CT(f32_255); CT(f32_1e_m3);
  CT(f32_1e_m20); CT(f32_1div255); CT(f32_increments); CT(f64_4); CT(f64_1e_m20); CT(f64_m1);
  CT(f64_4_8); CT(f64_8_4);
  CT(swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0); CT(swizu8_xxxxxxx1xxxxxxx0_to_zzzzzzzz11110000);
  CT(swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0); CT(swizu8_xxx3xxx2xxx1xxx0_to_3210321032103210);
  CT(swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000); CT(swizu8_xxx3xxx2xxx1xxx0_to_z3z3z2z2z1z1z0z0);
  CT(swizu8_xxxxxxxxx3x2x1x0_to_3333222211110000); CT(swizu8_xxxxxxxxxxxxxx10_to_z1z1z1z1z0z0z0z0);
  CT(swizu8_xx76xx54xx32xx10_to_7654321076543210); CT(swizu8_1xxx0xxxxxxxxxxx_to_z1z1z1z1z0z0z0z0);
  CT(swizu8_3xxx2xxx1xxx0xxx_to_zzzzzzzzzzzz3210); CT(swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000);
  CT(swizu8_32xxxxxx10xxxxxx_to_3232323210101010); CT(swizu8_x1xxxxxxx0xxxxxx_to_1111000011110000);
  CT(swizu8_76543210xxxxxxxx_to_z7z6z5z4z3z2z1z0); CT(swizu8_xxxxxxxxxxxx3210_to_3333222211110000);
  CT(swizu8_xxxxxxxx3210xxxx_to_3333222211110000); CT(swizu8_xxxx3210xxxxxxxx_to_3333222211110000);
  CT(swizu8_3210xxxxxxxxxxxx_to_3333222211110000); CT(swizu8_xxxx1xxxxxxx0xxx_to_z1z1z1z1z0z0z0z0);
#if BL_TARGET_ARCH_X86
  CT(permu8_a8_to_rgba32_pc); CT(permu8_a8_to_rgba32_pc_second); CT(permu8_a8_to_rgba32_uc);
  CT(permu8_4xa8_lo_to_rgba32_uc); CT(permu8_4xu8_lo_to_rgba32_uc); CT(permu8_pc_to_pa);
  CT(permu16_pc_to_ua); CT(permu32_fix_2x_pack_avx2); CT(k_msk64_data); CT(loadstore_msk8_data);
  CT(unpremultiply_pmaddwd_rcp); CT(unpremultiply_pmaddwd_rnd);
#endif
  CT(swizu8_dither_rgba64_lo); CT(swizu8_dither_rgba64_hi);
  CT(swizu8_rotate_right); CT(swizu8_load_tail_0_to_16); CT(bayer_matrix_16x16);
  CT(unpremultiply_rcp); CT(epilog);
#undef CT
}

// Listing
// -------

static void add_profile(asmjit::CpuFeatures& f, const char* profile) {
#if defined(BL_JIT_ARCH_X86)
  using X = asmjit::CpuFeatures::X86;
  static const char* const order[] = { "sse2", "sse3", "ssse3", "sse41", "sse42", "avx", "avx2", "avx2fma", "avx512", nullptr };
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
    }
    if (strcmp(order[i], profile) == 0)
      return;
  }
#else
  if (strcmp(profile, "a64") == 0) {
    f.add(asmjit::CpuFeatures::ARM::kARMv8a, asmjit::CpuFeatures::ARM::kASIMD, asmjit::CpuFeatures::ARM::kFP);
    return;
  }
#endif
  fprintf(stderr, "unknown profile %s\n", profile);
  exit(1);
}

class DumpErrorHandler : public asmjit::ErrorHandler {
public:
  asmjit::Error _err = asmjit::Error::kOk;
  void handle_error(asmjit::Error err, const char* message, asmjit::BaseEmitter* origin) override {
    (void)origin;
    _err = err;
    printf("!error %s\n", message);
  }
};

// The body of `PipeDynamicRuntime::_compile_fill_func()` with a StringLogger
// and the given CPU features and hints.
static void compile_listing(uint32_t signature, const asmjit::CpuFeatures& features, asmjit::CpuHints hints) {
  Signature sig{signature};

  if (sig.comp_op() == CompOpExt::kClear || sig.comp_op() == CompOpExt::kDstCopy || uint32_t(sig.comp_op()) >= kCompOpExtCount ||
      sig.fill_type() == FillType::kNone || sig.dst_format() == FormatExt::kNone || sig.src_format() == FormatExt::kNone) {
    printf("!null\n");
    return;
  }

  asmjit::JitRuntime rt;
  DumpErrorHandler eh;
  asmjit::CodeHolder code;
  asmjit::StringLogger logger;

  code.init(rt.environment());
  code.set_error_handler(&eh);
  code.set_logger(&logger);

  BackendCompiler cc(&code);
  cc.add_encoding_options(asmjit::EncodingOptions::kOptimizeForSize | asmjit::EncodingOptions::kOptimizedAlign);
  cc.add_diagnostic_options(asmjit::DiagnosticOptions::kRAAnnotate);

  {
    PipeCompiler pc(&cc, features, hints);

    PipeComposer pipe_composer(pc);
    FetchPart* dst_part = pipe_composer.new_fetch_part(FetchType::kPixelPtr, sig.dst_format());
    FetchPart* src_part = pipe_composer.new_fetch_part(sig.fetch_type(), sig.src_format());
    CompOpPart* comp_op_part = pipe_composer.new_comp_op_part(sig.comp_op(), dst_part, src_part);
    FillPart* fill_part = pipe_composer.new_fill_part(sig.fill_type(), dst_part, comp_op_part);

    PipeFunction pipe_function;

    pipe_function.prepare(pc, fill_part);
    pipe_function.begin_function(pc);
    fill_part->compile(pipe_function);
    pipe_function.end_function(pc);
  }

  if (eh._err != asmjit::Error::kOk) {
    printf("!null\n");
    return;
  }

  if (cc.finalize() != asmjit::Error::kOk) {
    printf("!null\n");
    return;
  }

  fputs(logger.data(), stdout);
  printf("[size %u]\n", unsigned(code.code_size()));
}

static sigjmp_buf g_jmp;
static volatile sig_atomic_t g_signal = 0;

static void on_signal(int sig) {
  g_signal = sig;
  siglongjmp(g_jmp, 1);
}

static int run_listing(const char* profile, const char* hints_str, const char* file) {
  asmjit::CpuFeatures features;
  add_profile(features, profile);
  asmjit::CpuHints hints = asmjit::CpuHints(strtoul(hints_str, nullptr, 16));

  FILE* f = fopen(file, "r");
  if (!f) {
    fprintf(stderr, "cannot open %s\n", file);
    return 1;
  }

  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = on_signal;
  sa.sa_flags = SA_NODEFER;
  for (int s : { SIGILL, SIGSEGV, SIGBUS, SIGTRAP, SIGFPE, SIGALRM })
    sigaction(s, &sa, nullptr);

  char line[256];
  while (fgets(line, sizeof(line), f)) {
    if (line[0] == '#' || line[0] == '\n')
      continue;
    uint32_t signature = uint32_t(strtoul(line, nullptr, 16));
    printf("=== %08X\n", signature);
    fflush(stdout);
    if (sigsetjmp(g_jmp, 1) != 0) {
      alarm(0);
      printf("!crash signal %d\n", int(g_signal));
      fflush(stdout);
      continue;
    }
    alarm(20);
    compile_listing(signature, features, hints);
    alarm(0);
    fflush(stdout);
  }
  fclose(f);
  return 0;
}

int main(int argc, char** argv) {
  if (argc >= 2 && strcmp(argv[1], "offsets") == 0) {
    dump_offsets();
    return 0;
  }
  if (argc >= 5 && strcmp(argv[1], "listing") == 0)
    return run_listing(argv[2], argv[3], argv[4]);

  fprintf(stderr, "usage: jit_dump offsets | listing <profile> <hints> <signatures.txt>\n");
  return 1;
}
