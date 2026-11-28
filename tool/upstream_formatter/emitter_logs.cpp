// Prints what upstream asmjit logs for a few assembler sequences (labels,
// jumps, align, embedded data, sections, comments, indentation) and the
// Formatter::format_node_list() dump of a few Compiler functions; see
// tool/upstream_formatter/build.sh. The output is stored in
// test/data/asmjit_formatter_logs.txt (each case starts with `=== <name>`)
// and checked by test/asmjit/asmjit_formatter_logs_test.dart, which builds
// the same sequences with the port.

#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/a64.h>

#include <stdio.h>

using namespace asmjit;

static const FormatFlags kAllFlags =
  FormatFlags::kMachineCode | FormatFlags::kExplainImms | FormatFlags::kShowAliases |
  FormatFlags::kHexImms | FormatFlags::kHexOffsets;

static void print_case(const char* name, const String& s) {
  printf("=== %s\n%s", name, s.data());
}

static void print_case(const char* name, const StringLogger& logger) {
  printf("=== %s\n%s", name, logger.data());
}

// x64: labels, jumps (unbound and bound), align, inline comments.
static void x64_labels(FormatFlags flags, const char* name) {
  CodeHolder code;
  StringLogger logger;
  logger.set_flags(flags);
  code.init(Environment(Arch::kX64), 0);
  code.set_logger(&logger);
  x86::Assembler a(&code);
  using namespace x86;

  Label L0 = a.new_label();
  Label entry = a.new_named_label("entry");
  a.bind(entry);
  a.mov(eax, 1);
  a.jmp(L0);
  a.jnz(L0);
  a.lea(rcx, ptr(L0));
  a.set_inline_comment("comment of add");
  a.add(eax, 2);
  a.align(AlignMode::kCode, 16);
  a.align(AlignMode::kCode, 16);
  a.set_inline_comment("bound here");
  a.bind(L0);
  a.jmp(L0);
  a.jz(L0);
  a.vpshufd(xmm0, xmm1, 0x1B);
  a.ret();
  print_case(name, logger);
}

// x64: embedded data, label deltas, data/zero alignment, sections, comment().
static void x64_data(FormatFlags flags, const char* name) {
  CodeHolder code;
  StringLogger logger;
  logger.set_flags(flags);
  code.init(Environment(Arch::kX64), 0);
  code.set_logger(&logger);
  x86::Assembler a(&code);

  Label L0 = a.new_label();
  Label L1 = a.new_label();
  a.bind(L0);
  static const uint8_t bytes[] = { 1, 2, 3, 0xFF };
  a.embed(bytes, sizeof(bytes));
  a.embed_uint8(0x7F);
  a.embed_uint16(0x1234, 2);
  a.embed_uint32(0x12345678, 3);
  a.embed_uint64(0x123456789ABCDEF0u);
  a.align(AlignMode::kData, 8);
  a.align(AlignMode::kZero, 16);
  a.bind(L1);
  a.embed_label_delta(L1, L0, 4);
  a.embed_label_delta(L1, L0);
  a.comment("; a comment line");

  Section* data;
  code.new_section(Out(data), ".data", SIZE_MAX, SectionFlags::kNone, 8);
  a.section(data);
  a.embed_uint32(0xCAFE);
  a.section(code.text_section());
  a.ret();
  print_case(name, logger);
}

// x64: indentation and padding options.
static void x64_indent() {
  CodeHolder code;
  StringLogger logger;
  logger.set_flags(FormatFlags::kMachineCode);
  logger.set_indentation(FormatIndentationGroup::kCode, 4);
  logger.set_indentation(FormatIndentationGroup::kLabel, 2);
  logger.set_padding(FormatPaddingGroup::kRegularLine, 30);
  logger.set_padding(FormatPaddingGroup::kMachineCode, 20);
  code.init(Environment(Arch::kX64), 0);
  code.set_logger(&logger);
  x86::Assembler a(&code);
  using namespace x86;

  Label L0 = a.new_label();
  a.set_inline_comment("label comment");
  a.bind(L0);
  a.set_inline_comment("instruction comment");
  a.mov(rax, rbx);
  a.align(AlignMode::kCode, 8);
  a.jmp(L0);
  print_case("x64_indent", logger);
}

// a64: labels, branches, align and data.
static void a64_labels(FormatFlags flags, const char* name) {
  CodeHolder code;
  StringLogger logger;
  logger.set_flags(flags);
  code.init(Environment(Arch::kAArch64), 0);
  code.set_logger(&logger);
  a64::Assembler a(&code);
  using namespace a64;

  Label L0 = a.new_label();
  Label L1 = a.new_label();
  Label done = a.new_named_label("done");
  a.bind(L0);
  a.mov(w0, 1);
  a.b(L1);
  a.b_ne(L1);
  a.cbz(x1, done);
  a.set_inline_comment("comment of add");
  a.add(x0, x1, x2, lsl(3));
  a.ldr(x2, ptr(x3, -8));
  a.align(AlignMode::kCode, 16);
  a.bind(L1);
  a.b(L0);
  a.bind(done);
  static const uint8_t bytes[] = { 1, 2, 3 };
  a.embed(bytes, sizeof(bytes));
  a.align(AlignMode::kData, 8);
  a.embed_uint32(0x12345678, 2);
  a.embed_uint64(1);
  a.embed_label_delta(L1, L0, 4);
  a.ret(x30);
  print_case(name, logger);
}

// x86 Compiler: node dump of a function before finalize().
static void x86_compiler_func(FormatFlags flags, const char* name) {
  CodeHolder code;
  code.init(Environment(Arch::kX64), 0);
  x86::Compiler cc(&code);
  using namespace x86;

  FuncNode* f = cc.add_func(FuncSignature::build<int, int, int, int*>());
  Gp a = cc.new_gp32("a");
  Gp b = cc.new_gp32("b");
  Gp p = cc.new_gp_ptr("p");
  Gp t = cc.new_gp32();
  Gp q = cc.new_gp64();
  f->set_arg(0, a);
  f->set_arg(1, b);
  f->set_arg(2, p);

  Label L_skip = cc.new_label();
  Label L_named = cc.new_named_label("named");
  cc.mov(t, a);
  cc.add(t, b);
  cc.cmp(t, 10);
  cc.jle(L_skip);
  cc.mov(dword_ptr(p), t);
  cc.movsxd(q, t);
  cc.add(q.r32(), 1);
  cc.bind(L_skip);
  cc.imul(t, b, 3);
  cc.bind(L_named);
  cc.ret(t);
  cc.end_func();

  String sb;
  FormatOptions options;
  options.set_flags(flags);
  Formatter::format_node_list(sb, options, &cc);
  print_case(name, sb);
}

// x86 Compiler: a function without arguments and return value, with an
// align node, embedded data, a comment and an inline comment.
static void x86_compiler_void(const char* name) {
  CodeHolder code;
  code.init(Environment(Arch::kX64), 0);
  x86::Compiler cc(&code);
  using namespace x86;

  cc.add_func(FuncSignature::build<void>());
  Vec x = cc.new_vec128("x");
  Vec y = cc.new_vec128_f64x1("y");
  cc.comment("body");
  cc.set_inline_comment("zero x");
  cc.xorps(x, x);
  cc.addsd(y, x);
  cc.align(AlignMode::kCode, 16);
  cc.ret();
  cc.end_func();

  String sb;
  FormatOptions options;
  Formatter::format_node_list(sb, options, &cc);
  print_case(name, sb);
}

// a64 Compiler: node dump of a function before finalize().
static void a64_compiler_func(const char* name) {
  CodeHolder code;
  code.init(Environment(Arch::kAArch64), 0);
  a64::Compiler cc(&code);
  using namespace a64;

  FuncNode* f = cc.add_func(FuncSignature::build<int, int, int>());
  Gp a = cc.new_gp32("a");
  Gp b = cc.new_gp32("b");
  Gp t = cc.new_gp32();
  f->set_arg(0, a);
  f->set_arg(1, b);

  Label L0 = cc.new_label();
  cc.add(t, a, b);
  cc.cmp(t, 10);
  cc.b_le(L0);
  cc.sub(t, t, 1);
  cc.bind(L0);
  cc.ret(t);
  cc.end_func();

  String sb;
  FormatOptions options;
  Formatter::format_node_list(sb, options, &cc);
  print_case(name, sb);
}

int main() {
  x64_labels(FormatFlags::kNone, "x64_labels");
  x64_labels(kAllFlags, "x64_labels_all");
  x64_data(FormatFlags::kNone, "x64_data");
  x64_data(kAllFlags, "x64_data_all");
  x64_indent();
  a64_labels(FormatFlags::kNone, "a64_labels");
  a64_labels(kAllFlags, "a64_labels_all");
  x86_compiler_func(FormatFlags::kNone, "x86_compiler_func");
  x86_compiler_func(FormatFlags::kRegType, "x86_compiler_func_regtype");
  x86_compiler_void("x86_compiler_void");
  a64_compiler_func("a64_compiler_func");
  return 0;
}
