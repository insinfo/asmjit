// Prints the text upstream asmjit logs for every TEST_INSTRUCTION of
// asmjit-testing/tests/asmjit_test_assembler_{x64,x86,a64}.cpp; see
// tool/upstream_formatter/build.sh and tool/gen_formatter_goldens.dart.
//
// Usage: formatter_goldens x64|x86|a64

#include <asmjit/core.h>

#include <stdio.h>
#include <string.h>

#include <string>
#include <vector>

#include <asmjit-testing/tests/asmjit_test_assembler.h>

using namespace asmjit;

bool test_x86_assembler(const TestSettings& settings) noexcept;
bool test_x64_assembler(const TestSettings& settings) noexcept;
bool test_aarch64_assembler(const TestSettings& settings) noexcept;

FormatFlags g_format_flags = FormatFlags::kNone;

struct Record {
  std::string expr;
  std::string opcode;
  std::string text;
  bool ok;
};

static std::vector<Record> g_records;

void record_log(const char* s, const char* expected_opcode, const char* text, size_t size, bool ok) {
  std::string t(text, size);
  while (!t.empty() && t.back() == '\n') {
    t.pop_back();
  }
  g_records.push_back(Record{s, expected_opcode, t, ok});
}

static std::vector<Record> run(const char* arch, FormatFlags flags) {
  TestSettings settings {};
  g_format_flags = flags;
  g_records.clear();

  if (strcmp(arch, "x64") == 0) {
    test_x64_assembler(settings);
  }
  else if (strcmp(arch, "x86") == 0) {
    test_x86_assembler(settings);
  }
  else {
    test_aarch64_assembler(settings);
  }

  return g_records;
}

static void escape(std::string& s) {
  std::string out;
  for (char c : s) {
    if (c == '\n') {
      out += "\\n";
    }
    else if (c == '\t') {
      out += "\\t";
    }
    else if (c == '\\') {
      out += "\\\\";
    }
    else {
      out += c;
    }
  }
  s = out;
}

int main(int argc, char* argv[]) {
  if (argc != 2) {
    fprintf(stderr, "usage: %s x64|x86|a64\n", argv[0]);
    return 1;
  }

  const FormatFlags all =
    FormatFlags::kMachineCode | FormatFlags::kExplainImms | FormatFlags::kShowAliases |
    FormatFlags::kHexImms | FormatFlags::kHexOffsets;

  std::vector<Record> plain = run(argv[1], FormatFlags::kNone);
  std::vector<Record> full = run(argv[1], all);

  if (plain.size() != full.size()) {
    fprintf(stderr, "record count mismatch\n");
    return 1;
  }

  for (size_t i = 0; i < plain.size(); i++) {
    Record& a = plain[i];
    Record& b = full[i];
    escape(a.text);
    escape(b.text);
    printf("%s\t%s\t%s\t%s\t%s\n", a.opcode.c_str(), a.expr.c_str(), a.ok ? "ok" : "fail", a.text.c_str(), b.text.c_str());
  }

  return 0;
}
