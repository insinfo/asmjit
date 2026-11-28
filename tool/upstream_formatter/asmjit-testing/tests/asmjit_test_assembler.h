// Replacement of upstream asmjit-testing/tests/asmjit_test_assembler.h used by
// tool/upstream_formatter/formatter_goldens.cpp: the upstream assembler test
// sources (asmjit_test_assembler_{x64,x86,a64}.cpp) are compiled against this
// header, so every TEST_INSTRUCTION is emitted with a StringLogger attached and
// the text upstream logs for it is printed (one line per instruction).
//
// Output: `<expected hex>\t<expression>\t<log with kNone>\t<log with kAll>`,
// where kAll is kMachineCode | kExplainImms | kShowAliases | kHexImms |
// kHexOffsets. The trailing '\n' of each log is stripped.

#ifndef ASMJIT_TEST_ASSEMBLER_H_INCLUDED
#define ASMJIT_TEST_ASSEMBLER_H_INCLUDED

#include <asmjit/core.h>

#include <stdio.h>

struct TestSettings {
  bool verbose;
  bool validate;
};

// The logger flags of the current pass (set by formatter_goldens.cpp).
extern asmjit::FormatFlags g_format_flags;
// Called with the expression, the expected opcode and the logged text.
extern void record_log(const char* s, const char* expected_opcode, const char* text, size_t size, bool ok);

template<typename AssemblerType>
class AssemblerTester {
public:
  asmjit::Environment env {};
  asmjit::CodeHolder code {};
  AssemblerType assembler {};
  asmjit::Label L0 {};
  asmjit::StringLogger logger {};
  const TestSettings& settings;

  size_t passed {};
  size_t count {};

  AssemblerTester(asmjit::Arch arch, const TestSettings& settings) noexcept
    : env(arch),
      settings(settings) {
    prepare();
  }

  void print_header(const char* arch_name) noexcept { (void)arch_name; }
  void print_summary() noexcept {}
  bool did_pass() const noexcept { return passed == count; }

  void prepare() noexcept {
    code.reset();
    code.init(env, 0);
    logger.clear();
    logger.set_flags(g_format_flags);
    code.set_logger(&logger);
    code.attach(&assembler);
    L0 = assembler.new_label();
  }

  ASMJIT_NOINLINE bool test_valid_instruction(const char* s, const char* expected_opcode, asmjit::Error err = asmjit::Error::kOk) noexcept {
    count++;

    asmjit::String encoded_opcode;
    asmjit::Section* text = code.text_section();
    encoded_opcode.append_hex(text->data(), text->buffer_size());

    bool ok = err == asmjit::Error::kOk && encoded_opcode == expected_opcode;
    record_log(s, expected_opcode, logger.data(), logger.data_size(), ok);

    if (ok) {
      passed++;
    }
    prepare();
    return ok;
  }

  ASMJIT_NOINLINE bool test_invalid_instruction(const char* s, asmjit::Error expected_error, asmjit::Error err) noexcept {
    (void)s;
    (void)expected_error;
    (void)err;
    count++;
    prepare();
    return false;
  }
};

#endif // ASMJIT_TEST_ASSEMBLER_H_INCLUDED
