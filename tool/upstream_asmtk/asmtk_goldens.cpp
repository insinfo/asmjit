// Feeds instruction texts to upstream asmtk and prints what it does with
// them.
//
//   asmtk_goldens <x86|x64> < texts > results
//   asmtk_goldens tokens < texts > results
//
// Every input line is one text. With an architecture, it is parsed by a
// fresh asmtk::AsmParser attached to an x86::Assembler of a CodeHolder
// initialized for the architecture (no base address, as
// asmtk_test_x86parser.cpp does); every output line is `<text>\t<result>`,
// where <result> is the uppercase hex of the .text section, or `!<error>`
// (DebugUtils::error_as_string()) when AsmParser::parse() fails.
//
// With `tokens`, the text is split by asmtk::AsmTokenizer until the end of
// input, once with ParseFlags::kNone and once with kParseSymbol |
// kIncludeDashes; every output line is `<text>\t<tokens>\t<tokens>` where
// every token is `<type>:<start>:<end>:<u64 value in hex>` (start and end
// are offsets in the text), separated by spaces.
#include <stdio.h>
#include <string.h>

#include <string>

#include <asmjit/x86.h>
#include <asmtk/asmtk.h>

using namespace asmjit;
using namespace asmtk;

static void print_tokens(const std::string& line, ParseFlags flags) {
  AsmTokenizer tokenizer;
  tokenizer.set_input(reinterpret_cast<const uint8_t*>(line.data()), line.size());

  const uint8_t* base = reinterpret_cast<const uint8_t*>(line.data());
  for (size_t n = 0;; n++) {
    AsmToken token;
    token.reset();
    AsmTokenType type = tokenizer.next(&token, flags);
    printf("%s%u:%u:%u:%llX", n ? " " : "", unsigned(type),
           unsigned(token.data() - base), unsigned(token.data() - base + token.size()),
           (unsigned long long)token.u64_value());
    // The parser stops at the end (and the tokenizer does not always advance
    // past an invalid character).
    if (type == AsmTokenType::kEnd || type == AsmTokenType::kInvalid)
      break;
  }
}

int main(int argc, char* argv[]) {
  bool tokens = argc == 2 && strcmp(argv[1], "tokens") == 0;
  if (argc != 2 || (!tokens && strcmp(argv[1], "x86") != 0 && strcmp(argv[1], "x64") != 0)) {
    fprintf(stderr, "usage: asmtk_goldens <x86|x64|tokens> < texts\n");
    return 1;
  }

  Arch arch = strcmp(argv[1], "x86") == 0 ? Arch::kX86 : Arch::kX64;
  std::string line;
  char buf[4096];

  while (fgets(buf, sizeof(buf), stdin)) {
    line = buf;
    while (!line.empty() && (line.back() == '\n' || line.back() == '\r'))
      line.pop_back();

    if (tokens) {
      printf("%s\t", line.c_str());
      print_tokens(line, ParseFlags::kNone);
      printf("\t");
      print_tokens(line, ParseFlags::kParseSymbol | ParseFlags::kIncludeDashes);
      printf("\n");
      continue;
    }

    Environment environment;
    environment.set_arch(arch);

    CodeHolder code;
    Error err = code.init(environment, Globals::kNoBaseAddress);
    if (err != Error::kOk) {
      fprintf(stderr, "CodeHolder.init(): %s\n", DebugUtils::error_as_string(err));
      return 1;
    }

    x86::Assembler a(&code);
    err = AsmParser(&a).parse(line.data(), line.size());

    printf("%s\t", line.c_str());
    if (err != Error::kOk) {
      printf("!%s\n", DebugUtils::error_as_string(err));
    }
    else {
      CodeBuffer& b = code.section_by_id(0)->buffer();
      for (size_t i = 0; i < b.size(); i++)
        printf("%02X", unsigned(b.data()[i]));
      printf("\n");
    }
  }
  return 0;
}
