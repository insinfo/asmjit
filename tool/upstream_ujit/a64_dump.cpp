// Prints, for every case of cases.txt (written by
// `dart run tool/upstream_ujit/a64_listing.dart --cases`), the instructions
// upstream's ujit::UniCompiler emits on an a64::Compiler before register
// allocation (`Formatter::format_node()` of each InstNode). The Dart
// counterpart, tool/upstream_ujit/a64_listing.dart, prints the same for the
// port, so the two outputs can be diffed (see build.sh).
//
// A case line is `<group> <op> <operands> <imm>`: the group is the UniOp enum
// (VV, VVI, VVV, VVVI, VVVV, VM, MV, VR, RR, RRR, RM, MR, M), the op name is
// normalized (lower case, no `k` prefix and no underscores) and the operands
// are comma separated tokens:
//
//   d a b c   128-bit vector virtual registers named "d", "a", "b", "c"
//   X Y Z     64-bit GP virtual registers named "x", "y", "z"
//   W         32-bit GP virtual register named "w"
//   m0 m16    [p] and [p, #16] (p is a 64-bit GP virtual register)
//   mi0..mi4  [p, i] and [p, i, lsl #n] (i is a 64-bit GP virtual register)
//   #N        immediate
//
// Every case runs with intermediate validation; an error is printed as
// `!error <message>`.


#include <asmjit/core.h>
#include <asmjit/a64.h>
#include <asmjit/ujit.h>

#include <ctype.h>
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
  a64::Compiler* cc;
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
  if (t == "m0") return a64::ptr(ctx.p);
  if (t == "m16") return a64::ptr(ctx.p, 16);
  if (t.size() == 3 && t[0] == 'm' && t[1] == 'i') {
    uint32_t shift = uint32_t(t[2] - '0');
    return shift ? a64::ptr(ctx.p, ctx.i, a64::lsl(shift)) : a64::ptr(ctx.p, ctx.i);
  }
  if (t[0] == '#') return Imm(strtoll(t.c_str() + 1, nullptr, 0));
  fprintf(stderr, "unknown operand %s\n", t.c_str());
  exit(1);
}

static bool run_case(const char* group, const std::string& op_name, const std::string& ops, uint32_t imm, std::string& out) {
  CodeHolder code;
  code.init(Environment(Arch::kAArch64));

  PrintErrorHandler eh;
  code.set_error_handler(&eh);

  a64::Compiler cc(&code);
  cc.add_diagnostic_options(DiagnosticOptions::kValidateIntermediate);

  CpuFeatures features;
  features.arm().add(CpuFeatures::ARM::kARMv8a, CpuFeatures::ARM::kASIMD, CpuFeatures::ARM::kFP);
  // UJIT_CSSC=1: the CpuFeatures include CSSC (as a64_listing.dart).
  const char* cssc = getenv("UJIT_CSSC");
  if (cssc && strcmp(cssc, "1") == 0)
    features.arm().add(CpuFeatures::ARM::kCSSC);

  UniCompiler uc(&cc, features, CpuHints::kNone);
  uc.add_func(FuncSignature::build<void, void*>());

  Ctx ctx;
  ctx.uc = &uc;
  ctx.cc = &cc;
  ctx.p = cc.new_gp64("p");
  ctx.i = cc.new_gp64("i");
  ctx.d = cc.new_vec128("d");
  ctx.a = cc.new_vec128("a");
  ctx.b = cc.new_vec128("b");
  ctx.c = cc.new_vec128("c");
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

  // Upstream's A64 validation is a no-op (`InstInternal::validate()` is a
  // TODO), so the code is also assembled: encoding errors are printed as
  // `!finalize <message>` (the compare script ignores these lines).
  eh.errors.clear();
  cc.end_func();
  cc.finalize();
  for (size_t pos = 0; pos < eh.errors.size();) {
    size_t e = eh.errors.find('\n', pos);
    out += "!finalize " + eh.errors.substr(pos + 7, e - pos - 7) + "\n";
    pos = e + 1;
  }
  return true;
}

int main(int argc, char** argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: a64_dump <cases.txt>\n");
    return 1;
  }

  FILE* f = fopen(argv[1], "r");
  if (!f) {
    fprintf(stderr, "cannot open %s\n", argv[1]);
    return 1;
  }

  char line[512];
  while (fgets(line, sizeof(line), f)) {
    char group[32], op[128], ops[256];
    unsigned imm = 0;
    if (sscanf(line, "%31s %127s %255s %u", group, op, ops, &imm) < 3)
      continue;
    std::string out;
    printf("=== %s %s %s %u\n", group, op, ops, imm);
    if (run_case(group, op, ops, imm, out))
      fputs(out.c_str(), stdout);
  }
  fclose(f);
  return 0;
}
