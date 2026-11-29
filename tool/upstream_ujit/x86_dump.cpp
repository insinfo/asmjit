// Prints, for every case of cases.txt (written by
// `dart run tool/upstream_ujit/x86_listing.dart --cases`), the instructions
// upstream's ujit::UniCompiler emits on an x86::Compiler (x64, SysV) before
// register allocation (`Formatter::format_node()` of each InstNode), for one
// CPU profile and vector width:
//
//   x86_dump <cases.txt> <profile> <128|256|512> [first]
//
// The profiles are the cumulative feature sets of x86_listing.dart
// (`_profiles`). tool/upstream_ujit/x86_listing.dart prints the same for the
// port; see build_x86.sh. The case format is that of a64_dump.cpp, with
// x86 memory operands:
//
//   d a b c   vector virtual registers of the selected width
//   X Y Z W   64-bit GP "x", "y", "z" and 32-bit GP "w"
//   m0 m16    [p] and [p+16] (unsized, as mem_ptr())
//   mi0..mi3  [p+i] and [p+i*(1<<n)]
//   #N        immediate
//
// Every case runs with intermediate validation; an error is printed as
// `!error <message>`.

#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/ujit.h>

#include <ctype.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <string>
#include <vector>

#include "uniop_names.h"

using namespace asmjit;
using namespace asmjit::ujit;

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

class PrintErrorHandler : public ErrorHandler {
public:
  std::string errors;
  void handle_error(Error err, const char* message, BaseEmitter* origin) override {
    (void)err;
    (void)origin;
    errors += "!error ";
    errors += message;
    errors += "\n";
  }
};

struct CondInfo { const char* name; UniOpCond op; CondCode cond; };

// The condition helpers of unicondition.h.
static const CondInfo cond_table[] = {
  { "and_z", UniOpCond::kAssignAnd, CondCode::kZero },
  { "and_nz", UniOpCond::kAssignAnd, CondCode::kNotZero },
  { "or_z", UniOpCond::kAssignOr, CondCode::kZero },
  { "or_nz", UniOpCond::kAssignOr, CondCode::kNotZero },
  { "xor_z", UniOpCond::kAssignXor, CondCode::kZero },
  { "xor_nz", UniOpCond::kAssignXor, CondCode::kNotZero },
  { "add_z", UniOpCond::kAssignAdd, CondCode::kZero },
  { "add_nz", UniOpCond::kAssignAdd, CondCode::kNotZero },
  { "add_c", UniOpCond::kAssignAdd, CondCode::kCarry },
  { "add_nc", UniOpCond::kAssignAdd, CondCode::kNotCarry },
  { "add_s", UniOpCond::kAssignAdd, CondCode::kSign },
  { "add_ns", UniOpCond::kAssignAdd, CondCode::kNotSign },
  { "sub_z", UniOpCond::kAssignSub, CondCode::kZero },
  { "sub_nz", UniOpCond::kAssignSub, CondCode::kNotZero },
  { "sub_c", UniOpCond::kAssignSub, CondCode::kUnsignedLT },
  { "sub_nc", UniOpCond::kAssignSub, CondCode::kUnsignedGE },
  { "sub_s", UniOpCond::kAssignSub, CondCode::kSign },
  { "sub_ns", UniOpCond::kAssignSub, CondCode::kNotSign },
  { "sub_ugt", UniOpCond::kAssignSub, CondCode::kUnsignedGT },
  { "shr_z", UniOpCond::kAssignShr, CondCode::kZero },
  { "shr_nz", UniOpCond::kAssignShr, CondCode::kNotZero },
  { "cmp_eq", UniOpCond::kCompare, CondCode::kEqual },
  { "cmp_ne", UniOpCond::kCompare, CondCode::kNotEqual },
  { "scmp_lt", UniOpCond::kCompare, CondCode::kSignedLT },
  { "scmp_le", UniOpCond::kCompare, CondCode::kSignedLE },
  { "scmp_gt", UniOpCond::kCompare, CondCode::kSignedGT },
  { "scmp_ge", UniOpCond::kCompare, CondCode::kSignedGE },
  { "ucmp_lt", UniOpCond::kCompare, CondCode::kUnsignedLT },
  { "ucmp_le", UniOpCond::kCompare, CondCode::kUnsignedLE },
  { "ucmp_gt", UniOpCond::kCompare, CondCode::kUnsignedGT },
  { "ucmp_ge", UniOpCond::kCompare, CondCode::kUnsignedGE },
  { "test_z", UniOpCond::kTest, CondCode::kZero },
  { "test_nz", UniOpCond::kTest, CondCode::kNotZero },
  { "bt_z", UniOpCond::kBitTest, CondCode::kBTZero },
  { "bt_nz", UniOpCond::kBitTest, CondCode::kBTNotZero },
};

struct Ctx {
  UniCompiler* uc;
  x86::Compiler* cc;
  Gp p, i;
  Vec d, a, b, c;
  Gp x, y, z, w;
};

static Operand parse_operand(Ctx& ctx, const std::string& t) {
  if (t == "d") return ctx.d;
  if (t == "a") return ctx.a;
  if (t == "b") return ctx.b;
  if (t == "c") return ctx.c;
  if (t == "X") return ctx.x;
  if (t == "Y") return ctx.y;
  if (t == "Z") return ctx.z;
  if (t == "W") return ctx.w;
  if (t == "m0") return x86::ptr(ctx.p);
  if (t == "m16") return x86::ptr(ctx.p, 16);
  if (t.size() == 3 && t[0] == 'm' && t[1] == 'i') {
    uint32_t shift = uint32_t(t[2] - '0');
    return x86::ptr(ctx.p, ctx.i, shift);
  }
  if (t[0] == '#') return Imm(strtoll(t.c_str() + 1, nullptr, 0));
  fprintf(stderr, "unknown operand %s\n", t.c_str());
  exit(1);
}

static const char* g_profile = "sse2";
static VecWidth g_width = VecWidth::k128;

// Cumulative CPU profiles (x86_listing.dart `_profiles`).
static void add_profile(CpuFeatures& f, const char* profile) {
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
  fprintf(stderr, "unknown profile %s\n", profile);
  exit(1);
}

static bool run_case(const char* group, const std::string& op_name, const std::string& ops, uint32_t imm, std::string& out) {
  CodeHolder code;
  code.init(Environment(Arch::kX64, SubArch::kUnknown, Vendor::kUnknown, Platform::kLinux, PlatformABI::kGNU));

  PrintErrorHandler eh;
  code.set_error_handler(&eh);

  x86::Compiler cc(&code);
  cc.add_diagnostic_options(DiagnosticOptions::kValidateIntermediate);

  CpuFeatures features;
  add_profile(features, g_profile);

  UniCompiler uc(&cc, features, CpuHints::kNone);
  uc.init_vec_width(g_width);
  uc.add_func(FuncSignature::build<void, void*>());

  Ctx ctx;
  ctx.uc = &uc;
  ctx.cc = &cc;
  ctx.p = cc.new_gp64("p");
  ctx.i = cc.new_gp64("i");
  ctx.d = uc.new_vec_with_width(g_width, "d");
  ctx.a = uc.new_vec_with_width(g_width, "a");
  ctx.b = uc.new_vec_with_width(g_width, "b");
  ctx.c = uc.new_vec_with_width(g_width, "c");
  ctx.x = cc.new_gp64("x");
  ctx.y = cc.new_gp64("y");
  ctx.z = cc.new_gp64("z");
  ctx.w = cc.new_gp32("w");

  // `<emit operands>|<condition operands>` for CMOV, SELECT and JIF.
  std::vector<Operand> o;
  std::vector<Operand> co;
  size_t pos = 0;
  bool in_cond = false;
  while (pos <= ops.size()) {
    size_t e = ops.find_first_of(",|", pos);
    if (e == std::string::npos) e = ops.size();
    (in_cond ? co : o).push_back(parse_operand(ctx, ops.substr(pos, e - pos)));
    if (e < ops.size() && ops[e] == '|') in_cond = true;
    pos = e + 1;
  }

  const CondInfo* ci = nullptr;
  for (const CondInfo& c : cond_table) {
    if (op_name == c.name) ci = &c;
  }

  BaseNode* first = cc.cursor();

  int id = -1;
  if (strcmp(group, "VV") == 0 && (id = find_op(names_UniOpVV, op_name)) >= 0)
    uc.emit_2v(UniOpVV(id), o[0], o[1]);
  else if (strcmp(group, "VVI") == 0 && (id = find_op(names_UniOpVVI, op_name)) >= 0)
    uc.emit_2vi(UniOpVVI(id), o[0], o[1], imm);
  else if (strcmp(group, "VVV") == 0 && (id = find_op(names_UniOpVVV, op_name)) >= 0)
    uc.emit_3v(UniOpVVV(id), o[0], o[1], o[2]);
  else if (strcmp(group, "VVVI") == 0 && (id = find_op(names_UniOpVVVI, op_name)) >= 0)
    uc.emit_3vi(UniOpVVVI(id), o[0], o[1], o[2], imm);
  else if (strcmp(group, "VVVV") == 0 && (id = find_op(names_UniOpVVVV, op_name)) >= 0)
    uc.emit_4v(UniOpVVVV(id), o[0], o[1], o[2], o[3]);
  else if (strcmp(group, "VM") == 0 && (id = find_op(names_UniOpVM, op_name)) >= 0)
    uc.emit_vm(UniOpVM(id), o[0].as<Vec>(), o[1].as<Mem>(), Alignment(1), imm);
  else if (strcmp(group, "MV") == 0 && (id = find_op(names_UniOpMV, op_name)) >= 0)
    uc.emit_mv(UniOpMV(id), o[0].as<Mem>(), o[1].as<Vec>(), Alignment(1), imm);
  else if (strcmp(group, "VR") == 0 && (id = find_op(names_UniOpVR, op_name)) >= 0)
    uc.emit_2vs(UniOpVR(id), o[0], o[1], imm);
  else if (strcmp(group, "RR") == 0 && (id = find_op(names_UniOpRR, op_name)) >= 0)
    uc.emit_2i(UniOpRR(id), o[0].as<Gp>(), o[1]);
  else if (strcmp(group, "RRR") == 0 && (id = find_op(names_UniOpRRR, op_name)) >= 0)
    uc.emit_3i(UniOpRRR(id), o[0].as<Gp>(), o[1], o[2]);
  else if (strcmp(group, "RM") == 0 && (id = find_op(names_UniOpRM, op_name)) >= 0)
    uc.emit_rm(UniOpRM(id), o[0].as<Gp>(), o[1].as<Mem>());
  else if (strcmp(group, "MR") == 0 && (id = find_op(names_UniOpMR, op_name)) >= 0)
    uc.emit_mr(UniOpMR(id), o[0].as<Mem>(), o[1].as<Gp>());
  else if (strcmp(group, "M") == 0 && (id = find_op(names_UniOpM, op_name)) >= 0)
    uc.emit_m(UniOpM(id), o[0].as<Mem>());
  else if (strcmp(group, "CMOV") == 0 && ci) { id = 0; uc.emit_cmov(o[0].as<Gp>(), o[1], UniCondition(ci->op, ci->cond, co[0], co[1])); }
  else if (strcmp(group, "SELECT") == 0 && ci) { id = 0; uc.emit_select(o[0].as<Gp>(), o[1], o[2], UniCondition(ci->op, ci->cond, co[0], co[1])); }
  else if (strcmp(group, "JIF") == 0 && ci) { id = 0; Label L = cc.new_label(); uc.emit_j_if(L, UniCondition(ci->op, ci->cond, co[0], co[1])); cc.bind(L); }
  else if (strcmp(group, "ADDSU8") == 0) { id = 0; uc.adds_u8(o[0].as<Gp>(), o[1].as<Gp>(), o[2].as<Gp>()); }
  else if (strcmp(group, "INVU8") == 0) { id = 0; uc.inv_u8(o[0].as<Gp>(), o[1].as<Gp>()); }
  else if (strcmp(group, "DIV255U32") == 0) { id = 0; uc.div_255_u32(o[0].as<Gp>(), o[1].as<Gp>()); }
  else if (strcmp(group, "MUL257HU16") == 0) { id = 0; uc.mul_257_hu16(o[0].as<Gp>(), o[1].as<Gp>()); }
  else if (strcmp(group, "ADDSCALED") == 0) { id = 0; uc.add_scaled(o[0].as<Gp>(), o[1].as<Gp>(), int(imm)); }
  else if (strcmp(group, "ADDEXT") == 0) { id = 0; uc.add_ext(o[0].as<Gp>(), o[1].as<Gp>(), o[2].as<Gp>(), imm, o.size() > 3 ? int32_t(o[3].as<Imm>().value()) : 0); }
  else if (strcmp(group, "LEA") == 0) { id = 0; uc.lea(o[0].as<Gp>(), o[1].as<Mem>()); }

  if (id < 0) {
    fprintf(stderr, "unknown op %s %s\n", group, op_name.c_str());
    return false;
  }

  // The constants and the table pointer are injected at the function hook
  // (before `first`); the dump covers the whole function body.
  (void)first;
  String sb;
  FormatOptions fo;
  for (BaseNode* node = cc.first_node(); node; node = node->next()) {
    if (node->is_inst()) {
      Formatter::format_node(sb, fo, &cc, node);
      sb.append('\n');
    }
  }
  out = sb.data();
  out += eh.errors;

  cc.end_func();
  return true;
}

static sigjmp_buf g_jmp;
static volatile sig_atomic_t g_signal = 0;

static void on_signal(int sig) {
  g_signal = sig;
  siglongjmp(g_jmp, 1);
}

int main(int argc, char** argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: x86_dump <cases.txt> <profile> <128|256|512> [first]\n");
    return 1;
  }
  g_profile = argv[2];
  g_width = atoi(argv[3]) == 512 ? VecWidth::k512 : atoi(argv[3]) == 256 ? VecWidth::k256 : VecWidth::k128;

  FILE* f = fopen(argv[1], "r");
  if (!f) {
    fprintf(stderr, "cannot open %s\n", argv[1]);
    return 1;
  }

  // Upstream's ASMJIT_NOT_REACHED() traps (or runs into invalid code) in a
  // Release build for the operations a profile doesn't support; the case is
  // printed as `!crash` and the dump goes on.
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = on_signal;
  sa.sa_flags = SA_NODEFER;
  for (int sig : { SIGILL, SIGSEGV, SIGBUS, SIGTRAP, SIGFPE })
    sigaction(sig, &sa, nullptr);

  // [first]: the index of the first case to run. run_x86.py restarts the
  // dump after a case that kills it, so every case line is flushed before
  // it runs.
  long first = argc > 4 ? atol(argv[4]) : 0;
  long index = -1;
  char line[512];
  while (fgets(line, sizeof(line), f)) {
    char group[32], op[128], ops[256];
    unsigned imm = 0;
    if (sscanf(line, "%31s %127s %255s %u", group, op, ops, &imm) < 3)
      continue;
    if (++index < first)
      continue;
    printf("=== %s %s %s %u\n", group, op, ops, imm);
    fflush(stdout);
    // A trap in the case jumps back here (the objects of the case leak).
    if (sigsetjmp(g_jmp, 1) != 0) {
      printf("!crash signal %d\n", int(g_signal));
      fflush(stdout);
      continue;
    }
    std::string out;
    if (run_case(group, op, ops, imm, out))
      fputs(out.c_str(), stdout);
    fflush(stdout);
  }
  fclose(f);
  return 0;
}
