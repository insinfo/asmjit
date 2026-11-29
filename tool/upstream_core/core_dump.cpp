// Records what upstream asmjit's core APIs return for the cases checked by
// test/asmjit/upstream_core_test.dart (see tool/upstream_core/build.sh):
//
//   - DebugUtils::error_as_string() of every Error value;
//   - Imm built from integers, doubles and floats: type, value, is_*(),
//     value_as<T>() and Formatter::format_operand() (x64 and AArch64);
//   - an a64::Builder with double immediates: the node list and the code;
//   - ConstPool layouts of sequences of add() calls (offsets, size,
//     alignment, min_item_size, fill()) and embed_const_pool() through a
//     Builder;
//   - InstAPI::inst_id_to_string() / string_to_inst_id() for AArch64;
//   - CodeHolder sections, flatten(), code_size(), relocate_to_base(),
//     copy_section_data() and copy_flattened_data().
//
// Each case starts with a `=== <name>` line. The output is stored in
// test/data/upstream_core.txt.

#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/a64.h>

#include <stdio.h>
#include <string.h>
#include <math.h>
#include <limits>
#include <vector>

using namespace asmjit;

static void print_hex(const uint8_t* p, size_t n) {
  for (size_t i = 0; i < n; i++) printf("%02X", p[i]);
}

static uint64_t f64_bits(double d) { uint64_t u; memcpy(&u, &d, 8); return u; }
static uint32_t f32_bits(float f) { uint32_t u; memcpy(&u, &f, 4); return u; }

// ============================================================================
// Errors
// ============================================================================

static void dump_errors() {
  printf("=== errors\n");
  for (uint32_t i = 0; i <= uint32_t(Error::kMaxValue) + 2; i++) {
    printf("%u %s\n", i, DebugUtils::error_as_string(Error(i)));
  }
  printf("%u %s\n", 0xFFFFFFFFu, DebugUtils::error_as_string(Error(0xFFFFFFFFu)));
}

// ============================================================================
// Imm
// ============================================================================

static void format_imm(const Imm& imm, Arch arch, FormatFlags flags) {
  String sb;
  Formatter::format_operand(sb, flags, nullptr, arch, imm);
  printf(" [%s]", sb.data());
}

static void dump_imm(const char* desc, const Imm& imm) {
  printf("%s type=%u value=%016llX", desc, uint32_t(imm.type()), (unsigned long long)imm.value());
  printf(" is=%d%d%d%d%d%d%d%d", imm.is_int(), imm.is_double(), imm.is_int8(), imm.is_uint8(),
         imm.is_int16(), imm.is_uint16(), imm.is_int32(), imm.is_uint32());
  printf(" as=%d,%u,%d,%u,%d,%u,%lld", int(imm.value_as<int8_t>()), unsigned(imm.value_as<uint8_t>()),
         int(imm.value_as<int16_t>()), unsigned(imm.value_as<uint16_t>()),
         int(imm.value_as<int32_t>()), unsigned(imm.value_as<uint32_t>()),
         (long long)imm.value_as<int64_t>());
  printf(" f64=%016llX f32=%08X", (unsigned long long)f64_bits(imm.value_as<double>()),
         f32_bits(imm.value_as<float>()));
  printf(" lohi=%d,%d,%u,%u", imm.int_lo32(), imm.int_hi32(), imm.uint_lo32(), imm.uint_hi32());

  Imm e = imm;
  e.sign_extend_int8(); printf(" ext=%016llX", (unsigned long long)e.value());
  e = imm; e.sign_extend_int16(); printf(",%016llX", (unsigned long long)e.value());
  e = imm; e.sign_extend_int32(); printf(",%016llX", (unsigned long long)e.value());
  e = imm; e.zero_extend_uint8(); printf(",%016llX", (unsigned long long)e.value());
  e = imm; e.zero_extend_uint16(); printf(",%016llX", (unsigned long long)e.value());
  e = imm; e.zero_extend_uint32(); printf(",%016llX:%u", (unsigned long long)e.value(), uint32_t(e.type()));

  format_imm(imm, Arch::kX64, FormatFlags::kNone);
  format_imm(imm, Arch::kX64, FormatFlags::kHexImms);
  format_imm(imm, Arch::kAArch64, FormatFlags::kNone);
  format_imm(imm, Arch::kAArch64, FormatFlags::kHexImms);
  printf("\n");
}

static void dump_imms() {
  printf("=== imm\n");
  const int64_t ints[] = {
    0, 1, -1, 9, 10, 127, 128, -128, -129, 255, 256, 0x7FFF, 0x8000, -32768, -32769,
    0xFFFF, 0x10000, 0x7FFFFFFF, 0x80000000ll, -0x80000000ll, -0x80000001ll, 0xFFFFFFFFll,
    0x100000000ll, 0x123456789ABCDEF0ll, std::numeric_limits<int64_t>::min(),
    std::numeric_limits<int64_t>::max()
  };
  for (int64_t v : ints) {
    char desc[64];
    snprintf(desc, sizeof(desc), "i:%lld", (long long)v);
    dump_imm(desc, Imm(v));
  }

  const double doubles[] = {
    0.0, -0.0, 1.0, 1.5, -2.25, 0.1, 1e300, 3e-310, 255.0, 4294967296.0,
    std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(),
    std::numeric_limits<double>::quiet_NaN()
  };
  for (double v : doubles) {
    char desc[64];
    snprintf(desc, sizeof(desc), "d:%016llX", (unsigned long long)f64_bits(v));
    dump_imm(desc, Imm(v));
  }

  const float floats[] = { 0.1f, 1.5f, -3.75f, 3.4e38f, 1e-40f };
  for (float v : floats) {
    char desc[64];
    snprintf(desc, sizeof(desc), "f:%08X", f32_bits(v));
    dump_imm(desc, Imm(v));
  }
}

// a64::Builder with double immediates (`fmov(d0, 1.5)`): the node list and the
// code the builder finalizes to.
static void dump_a64_builder_doubles() {
  printf("=== a64_builder_doubles\n");
  CodeHolder code;
  code.init(Environment(Arch::kAArch64));
  a64::Builder b(&code);
  using namespace a64;

  b.fmov(d0, 1.5);
  b.fmov(s1, -0.5);
  b.fmov(d2, Imm(2.0));
  b.fmov(v3.s4(), 0.25);
  b.fmov(v4.d2(), -31.0);
  b.fmov(h5, 1.0);
  b.fmov(d6, Imm(0.1f));

  String sb;
  Formatter::format_node_list(sb, FormatOptions{}, &b);
  printf("%s", sb.data());
  printf("--- code\n");
  b.finalize();
  print_hex(code.text_section()->data(), code.text_section()->buffer_size());
  printf("\n");

  // A double that is not encodable.
  printf("--- error\n");
  CodeHolder code2;
  code2.init(Environment(Arch::kAArch64));
  a64::Assembler a(&code2);
  printf("%s\n", DebugUtils::error_as_string(a.fmov(d0, 0.1)));
}

// ============================================================================
// ConstPool
// ============================================================================

static void pool_add(ConstPool& pool, const void* data, size_t size) {
  size_t off = 0;
  Error err = pool.add(data, size, Out(off));
  printf("add ");
  print_hex(static_cast<const uint8_t*>(data), size);
  if (err != Error::kOk) {
    printf(" err=%s\n", DebugUtils::error_as_string(err));
    return;
  }
  printf(" off=%zu size=%zu align=%zu min=%zu\n", off, pool.size(), pool.alignment(), pool.min_item_size());
}

static void pool_end(ConstPool& pool) {
  std::vector<uint8_t> buf(pool.size() + 1, 0xCC);
  pool.fill(buf.data());
  printf("fill ");
  print_hex(buf.data(), pool.size());
  printf("\n");
}

struct Lcg {
  uint64_t s;
  uint32_t next() { s = s * 6364136223846793005ull + 1442695040888963407ull; return uint32_t(s >> 33); }
};

static void dump_const_pools() {
  Arena arena(32u * 1024u);

  // The upstream unit test (core/constpool.cpp), with fewer constants.
  {
    printf("=== constpool unit\n");
    ConstPool pool(arena);
    uint64_t c = 0x0101010101010101u;
    for (uint32_t i = 0; i < 40; i++, c++) pool_add(pool, &c, 8);
    c = 0x0101010101010101u;
    for (uint32_t i = 0; i < 40; i++, c++) pool_add(pool, &c, 8);
    uint32_t d = 0x01010101u;
    for (uint32_t i = 0; i < 40; i++, d++) pool_add(pool, &d, 4);
    uint16_t w = 0xFFFF;
    pool_add(pool, &w, 2);
    uint64_t q = 0xFFFFFFFFFFFFFFFFu;
    pool_add(pool, &q, 8);
    w = 0xFFFE;
    pool_add(pool, &w, 2);
    pool_end(pool);
  }

  {
    printf("=== constpool combined\n");
    ConstPool pool(arena);
    uint8_t bytes[64] = { 0 };
    pool_add(pool, bytes, 1);
    pool_add(pool, bytes, 2);
    pool_add(pool, bytes, 4);
    pool_add(pool, bytes, 4);
    pool_add(pool, bytes, 32);
    pool_end(pool);
  }

  // Invalid sizes.
  {
    printf("=== constpool invalid\n");
    ConstPool pool(arena);
    uint8_t bytes[128] = { 1, 2, 3 };
    pool_add(pool, bytes, 3);
    pool_add(pool, bytes, 12);
    pool_add(pool, bytes, 128);
    pool_add(pool, bytes, 64);
    pool_end(pool);
  }

  // Gaps: small constants, then larger ones that leave gaps, then constants
  // that fit the gaps.
  {
    printf("=== constpool gaps\n");
    ConstPool pool(arena);
    uint8_t b1 = 0x11; pool_add(pool, &b1, 1);
    uint8_t q[8] = { 1, 2, 3, 4, 5, 6, 7, 8 }; pool_add(pool, q, 8);
    uint8_t y[32]; for (int i = 0; i < 32; i++) y[i] = uint8_t(0x40 + i); pool_add(pool, y, 32);
    uint8_t b2 = 0x22; pool_add(pool, &b2, 1);
    uint16_t h1 = 0x3344; pool_add(pool, &h1, 2);
    uint32_t s1 = 0x55667788; pool_add(pool, &s1, 4);
    uint32_t s2 = 0x99AABBCC; pool_add(pool, &s2, 4);
    uint8_t z[64]; for (int i = 0; i < 64; i++) z[i] = uint8_t(0x80 + i); pool_add(pool, z, 64);
    uint8_t x[16]; for (int i = 0; i < 16; i++) x[i] = uint8_t(0xC0 + i); pool_add(pool, x, 16);
    uint8_t b3 = 0x33; pool_add(pool, &b3, 1);
    uint16_t h2 = 0x5566; pool_add(pool, &h2, 2);
    uint32_t s3 = 0x04030201; pool_add(pool, &s3, 4); // a part of `q`
    uint8_t q2[8] = { 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4A, 0x4B }; pool_add(pool, q2, 8); // a part of `y`
    pool_end(pool);
  }

  // Random sequences of mixed sizes, with repeated patterns.
  for (uint32_t seed = 1; seed <= 6; seed++) {
    printf("=== constpool random%u\n", seed);
    ConstPool pool(arena);
    Lcg rng{seed * 0x9E3779B97F4A7C15ull};
    uint8_t data[64];
    for (uint32_t i = 0; i < 200; i++) {
      uint32_t size = 1u << (rng.next() % 7u);
      uint32_t pattern = rng.next() % 6u;
      for (uint32_t j = 0; j < size; j++) {
        data[j] = uint8_t(pattern * 0x11u + (j & 3u) * (pattern & 1u ? 1u : 0u) + ((j >> 2) & 1u) * (pattern & 2u ? 0x40u : 0u));
      }
      pool_add(pool, data, size);
    }
    pool_end(pool);
  }
}

// embed_const_pool() through a Builder, logged.
template<typename BuilderT>
static void dump_builder_const_pool(Arch arch, const char* name) {
  printf("=== builder_const_pool %s\n", name);
  CodeHolder code;
  StringLogger logger;
  code.init(Environment(arch));
  code.set_logger(&logger);
  BuilderT b(&code);

  ConstPoolNode* pool;
  b.new_const_pool_node(Out(pool));
  size_t off;
  uint32_t s = 0x3F800000u; pool->add(&s, 4, Out(off));
  uint64_t q = 0x4000000000000000u; pool->add(&q, 8, Out(off));
  uint8_t x[16]; for (int i = 0; i < 16; i++) x[i] = uint8_t(i); pool->add(x, 16, Out(off));
  uint16_t h = 0x1234; pool->add(&h, 2, Out(off));

  b.nop();
  b.add_node(pool);

  String sb;
  Formatter::format_node_list(sb, FormatOptions{}, &b);
  printf("%s", sb.data());
  printf("--- log\n");
  b.finalize();
  printf("%s", logger.data());
  printf("--- code\n");
  print_hex(code.text_section()->data(), code.text_section()->buffer_size());
  printf("\n");
}

// ============================================================================
// Environment and ArchTraits
// ============================================================================

static void dump_environment() {
  printf("=== environment\n");
  for (uint32_t a = 0; a <= uint32_t(Arch::kMaxValue); a++) {
    Arch arch = Arch(a);
    Environment env(arch);
    printf("arch %u 32=%d 64=%d le=%d be=%d x86=%d arm=%d a32=%d a64=%d mips=%d riscv=%d thumb=%d reg=%u valid=%d\n",
           a, env.is_32bit(), env.is_64bit(), env.is_little_endian(), env.is_big_endian(),
           env.is_family_x86(), env.is_family_arm(), env.is_family_aarch32(), env.is_family_aarch64(),
           env.is_family_mips(), env.is_family_riscv(), env.is_arch_thumb(), env.register_size(),
           Environment::is_valid_arch(arch));
    for (uint32_t p = 0; p <= uint32_t(Platform::kMaxValue); p++) {
      Environment e(arch, SubArch::kUnknown, Vendor::kUnknown, Platform(p));
      printf("%u", e.stack_alignment());
    }
    printf("\n");
  }

  const Arch arches[] = { Arch::kX86, Arch::kX64, Arch::kAArch64, Arch::kARM, Arch::kRISCV64 };
  for (Arch arch : arches) {
    const ArchTraits& t = ArchTraits::by_arch(arch);
    printf("traits %u sp=%u fp=%u lr=%u pc=%u hw=%u min=%u max=%u types=%08X hints=%u,%u,%u,%u link=%d\n",
           uint32_t(arch), t.sp_reg_id(), t.fp_reg_id(), t.link_reg_id(), t.pc_reg_id(),
           t.hw_stack_alignment(), t.min_stack_offset(), t.max_stack_offset(), t._supported_reg_types,
           uint32_t(t.inst_feature_hints(RegGroup::kGp)), uint32_t(t.inst_feature_hints(RegGroup::kVec)),
           uint32_t(t.inst_feature_hints(RegGroup::kMask)), uint32_t(t.inst_feature_hints(RegGroup::kExtra)),
           t.has_link_reg());
    printf("type_to_reg");
    for (uint32_t i = 0; i < 32; i++) {
      printf(" %u", uint32_t(t._type_id_to_reg_type[i]));
    }
    printf("\n");
  }
}

// TypeUtils of every TypeId value.
static void dump_types() {
  printf("=== types\n");
  for (uint32_t i = 0; i <= uint32_t(TypeId::kMaxValue); i++) {
    TypeId id = TypeId(i);
    printf("type %u scalar=%u size=%u valid=%d scalar?=%d abs=%d int=%d float=%d mask=%d mmx=%d vec=%d v32=%d v64=%d v128=%d v256=%d v512=%d d4=%u d8=%u\n",
           i, uint32_t(TypeUtils::scalar_of(id)), TypeUtils::size_of(id), TypeUtils::is_valid(id),
           TypeUtils::is_scalar(id), TypeUtils::is_abstract(id), TypeUtils::is_int(id), TypeUtils::is_float(id),
           TypeUtils::is_mask(id), TypeUtils::is_mmx(id), TypeUtils::is_vec(id), TypeUtils::is_vec32(id),
           TypeUtils::is_vec64(id), TypeUtils::is_vec128(id), TypeUtils::is_vec256(id), TypeUtils::is_vec512(id),
           uint32_t(TypeUtils::deabstract(id, TypeUtils::deabstract_delta_of_size(4))),
           uint32_t(TypeUtils::deabstract(id, TypeUtils::deabstract_delta_of_size(8))));
  }
}

// ============================================================================
// AArch64 instruction names
// ============================================================================

static void dump_a64_names() {
  printf("=== a64_names\n");
  for (uint32_t id = 0; id < a64::Inst::_kIdCount + 1; id++) {
    String s;
    Error err = InstAPI::inst_id_to_string(Arch::kAArch64, id, InstStringifyOptions::kNone, s);
    if (err != Error::kOk) {
      printf("id %u err=%s\n", id, DebugUtils::error_as_string(err));
      continue;
    }
    InstId back = InstAPI::string_to_inst_id(Arch::kAArch64, s.data(), s.size());
    printf("id %u %s %u\n", id, s.data(), back);
  }

  const char* extra[] = {
    "", "a", "z", "zzz", "MOV", "Mov", "add_v", "b.eq", "b.cond", "beq", "1add",
    "_add", "addv", "mov", "mvn", "not", "rev", "rev64", "dup", "ins", "umov",
    "smov", "asr", "asrv", "ret", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  };
  for (const char* s : extra) {
    printf("lookup '%s' %u\n", s, InstAPI::string_to_inst_id(Arch::kAArch64, s, strlen(s)));
  }
}

// ============================================================================
// CodeHolder
// ============================================================================

static void print_sections(CodeHolder& code) {
  for (Section* s : code.sections_by_order()) {
    printf("section %u '%s' flags=%04X align=%u order=%d offset=%llu buffer=%zu virtual=%llu real=%llu\n",
           s->section_id(), s->name(), uint32_t(s->flags()), s->alignment(), s->order(),
           (unsigned long long)s->offset(), s->buffer_size(),
           (unsigned long long)s->virtual_size(), (unsigned long long)s->real_size());
  }
  printf("code_size %zu\n", code.code_size());
}

static void print_flattened(CodeHolder& code, CopySectionFlags flags, size_t extra) {
  size_t size = code.code_size() + extra;
  std::vector<uint8_t> buf(size, 0xCC);
  Error err = code.copy_flattened_data(buf.data(), size, flags);
  printf("flattened flags=%u extra=%zu err=%s ", uint32_t(flags), extra, DebugUtils::error_as_string(err));
  print_hex(buf.data(), size);
  printf("\n");
}

static void print_section_copy(CodeHolder& code, uint32_t id, CopySectionFlags flags, size_t size) {
  std::vector<uint8_t> buf(size + 1, 0xCC);
  Error err = code.copy_section_data(buf.data(), size, id, flags);
  printf("copy_section %u flags=%u size=%zu err=%s ", id, uint32_t(flags), size, DebugUtils::error_as_string(err));
  print_hex(buf.data(), size);
  printf("\n");
}

static void dump_code_holder_x64() {
  printf("=== codeholder x64\n");
  CodeHolder code;
  code.init(Environment(Arch::kX64));
  x86::Assembler a(&code);
  using namespace x86;

  Section* text = code.text_section();
  printf("text '%s' flags=%04X align=%u order=%d count=%zu\n", text->name(), uint32_t(text->flags()),
         text->alignment(), text->order(), code.section_count());

  Section* data;
  Section* rodata;
  Section* bss;
  Section* cmt;
  printf("new .data %s\n", DebugUtils::error_as_string(code.new_section(Out(data), ".data", SIZE_MAX, SectionFlags::kNone, 8, 0)));
  printf("new .rodata %s\n", DebugUtils::error_as_string(code.new_section(Out(rodata), ".rodata", SIZE_MAX, SectionFlags::kReadOnly, 64, 1)));
  printf("new .bss %s\n", DebugUtils::error_as_string(code.new_section(Out(bss), ".bss", SIZE_MAX, SectionFlags::kZeroInitialized, 16, 1)));
  printf("new .comment %s\n", DebugUtils::error_as_string(code.new_section(Out(cmt), ".comment", SIZE_MAX, SectionFlags::kComment, 0, 2)));

  Section* bad;
  printf("new align3 %s\n", DebugUtils::error_as_string(code.new_section(Out(bad), ".x", SIZE_MAX, SectionFlags::kNone, 3, 0)));
  printf("new name35 %s\n", DebugUtils::error_as_string(code.new_section(Out(bad), "abcdefghijabcdefghijabcdefghijabcde", SIZE_MAX, SectionFlags::kNone, 1, 5)));
  printf("new name36 %s\n", DebugUtils::error_as_string(code.new_section(Out(bad), "abcdefghijabcdefghijabcdefghijabcdef", SIZE_MAX, SectionFlags::kNone, 1, 5)));
  printf("count %zu\n", code.section_count());

  const char* names[] = { ".text", ".data", ".rodata", ".bss", ".comment", "abcdefghijabcdefghijabcdefghijabcde", ".tex", "" };
  for (const char* n : names) {
    Section* s = code.section_by_name(n);
    printf("by_name '%s' %d\n", n, s ? int(s->section_id()) : -1);
  }

  Label L_data = a.new_label();
  Label L_ro = a.new_label();
  Label L_end = a.new_label();

  a.lea(rax, ptr(L_data));
  a.mov(ecx, dword_ptr(L_ro, 4));
  a.jmp(L_end);
  a.nop();
  a.bind(L_end);
  a.ret();

  a.section(data);
  a.embed_uint32(0x11223344u);
  a.bind(L_data);
  a.embed_uint64(0x5566778899AABBCCu);

  a.section(rodata);
  a.bind(L_ro);
  a.embed_uint32(1);
  a.embed_uint32(2);
  // (no embed_label(): it fails for every valid label upstream, see BaseAssembler.embedLabel)
  a.embed_label_delta(L_end, L_ro, 4);

  bss->set_virtual_size(40);

  a.section(cmt);
  a.embed_uint8(0x7Fu);
  a.embed_uint8(0x45u);

  printf("--- before flatten\n");
  print_sections(code);
  printf("flatten %s\n", DebugUtils::error_as_string(code.flatten()));
  print_sections(code);
  printf("unresolved %zu\n", code.unresolved_fixup_count());
  printf("resolve %s\n", DebugUtils::error_as_string(code.resolve_cross_section_fixups()));
  printf("unresolved %zu\n", code.unresolved_fixup_count());
  CodeHolder::RelocationSummary summary;
  printf("relocate %s\n", DebugUtils::error_as_string(code.relocate_to_base(0x10000, &summary)));
  printf("reduction %zu\n", summary.code_size_reduction);
  print_sections(code);

  print_flattened(code, CopySectionFlags::kNone, 0);
  print_flattened(code, CopySectionFlags::kPadSectionBuffer, 0);
  print_flattened(code, CopySectionFlags::kPadTargetBuffer, 8);
  print_flattened(code, CopySectionFlags::kPadSectionBuffer | CopySectionFlags::kPadTargetBuffer, 8);
  print_flattened(code, CopySectionFlags::kNone, 0);

  for (uint32_t id = 0; id < code.section_count() + 1; id++) {
    size_t n = id < code.section_count() ? code.section_by_id(id)->buffer_size() : 0;
    print_section_copy(code, id, CopySectionFlags::kNone, n);
    print_section_copy(code, id, CopySectionFlags::kPadSectionBuffer, n + 3);
    print_section_copy(code, id, CopySectionFlags::kNone, n + 3);
    if (n) print_section_copy(code, id, CopySectionFlags::kNone, n - 1);
  }

  // Too small destination.
  {
    std::vector<uint8_t> buf(code.code_size());
    printf("flattened short %s\n", DebugUtils::error_as_string(code.copy_flattened_data(buf.data(), buf.size() - 1)));
  }
}

// x64 address table: jmp/call to absolute addresses without a base address.
static void dump_code_holder_addrtab(uint64_t base) {
  printf("=== codeholder addrtab %llX\n", (unsigned long long)base);
  CodeHolder code;
  code.init(Environment(Arch::kX64));
  x86::Assembler a(&code);
  using namespace x86;

  Section* data;
  code.new_section(Out(data), ".data", SIZE_MAX, SectionFlags::kNone, 8, 0);

  a.jmp(Imm(0x7FFF00001000ll));
  a.call(Imm(0x7FFF00002000ll));
  a.call(Imm(0x7FFF00001000ll));
  a.jmp(Imm(base + 0x40));
  a.section(data);
  a.embed_uint32(0xDEADBEEFu);

  print_sections(code);
  printf("flatten %s\n", DebugUtils::error_as_string(code.flatten()));
  print_sections(code);
  CodeHolder::RelocationSummary summary;
  printf("relocate %s\n", DebugUtils::error_as_string(code.relocate_to_base(base, &summary)));
  printf("reduction %zu\n", summary.code_size_reduction);
  print_sections(code);
  print_flattened(code, CopySectionFlags::kPadSectionBuffer, 0);
}

// A section ordered before .text (whose alignment is 0).
static void dump_code_holder_order() {
  printf("=== codeholder order\n");
  CodeHolder code;
  code.init(Environment(Arch::kX64));
  x86::Assembler a(&code);

  Section* first;
  Section* last;
  code.new_section(Out(first), ".first", SIZE_MAX, SectionFlags::kNone, 4, -5);
  code.new_section(Out(last), ".last", SIZE_MAX, SectionFlags::kNone, 32, 5);
  a.nop();
  a.nop();
  a.nop();
  a.section(first);
  a.embed_uint8(0xAA);
  a.embed_uint8(0xBB);
  a.embed_uint8(0xCC);
  a.section(last);
  a.embed_uint8(0xDD);

  printf("flatten %s\n", DebugUtils::error_as_string(code.flatten()));
  print_sections(code);
  print_flattened(code, CopySectionFlags::kPadSectionBuffer | CopySectionFlags::kPadTargetBuffer, 0);
}

// AArch64: adr of labels in other sections, embedded labels.
static void dump_code_holder_a64() {
  printf("=== codeholder a64\n");
  CodeHolder code;
  code.init(Environment(Arch::kAArch64));
  a64::Assembler a(&code);
  using namespace a64;

  Section* data;
  code.new_section(Out(data), ".data", SIZE_MAX, SectionFlags::kNone, 16, 0);

  Label L_data = a.new_label();
  Label L_fn = a.new_label();
  a.adr(x0, L_data);
  a.ldr(w1, ptr(x0));
  a.b(L_fn);
  a.nop();
  a.bind(L_fn);
  a.ret(x30);

  a.section(data);
  a.embed_uint32(0x01020304u);
  a.bind(L_data);
  a.embed_uint32(0x05060708u);
  a.embed_label_delta(L_fn, L_data, 4);

  printf("flatten %s\n", DebugUtils::error_as_string(code.flatten()));
  print_sections(code);
  printf("resolve %s\n", DebugUtils::error_as_string(code.resolve_cross_section_fixups()));
  CodeHolder::RelocationSummary summary;
  printf("relocate %s\n", DebugUtils::error_as_string(code.relocate_to_base(0x100004000ull, &summary)));
  printf("reduction %zu\n", summary.code_size_reduction);
  print_flattened(code, CopySectionFlags::kPadSectionBuffer, 0);
}

// Each case runs in its own process (build.sh): upstream's new_section()
// copies the name without its terminator into arena memory that is not
// cleared, so in a process that already used the arena a section name can
// end with garbage (".data" then ".last" reads ".lastta").
int main(int argc, char** argv) {
  const char* c = argc > 1 ? argv[1] : "";
  if (!strcmp(c, "errors")) dump_errors();
  else if (!strcmp(c, "imm")) dump_imms();
  else if (!strcmp(c, "a64_builder_doubles")) dump_a64_builder_doubles();
  else if (!strcmp(c, "constpool")) dump_const_pools();
  else if (!strcmp(c, "builder_const_pool_x64")) dump_builder_const_pool<x86::Builder>(Arch::kX64, "x64");
  else if (!strcmp(c, "builder_const_pool_a64")) dump_builder_const_pool<a64::Builder>(Arch::kAArch64, "a64");
  else if (!strcmp(c, "a64_names")) dump_a64_names();
  else if (!strcmp(c, "environment")) dump_environment();
  else if (!strcmp(c, "types")) dump_types();
  else if (!strcmp(c, "codeholder_x64")) dump_code_holder_x64();
  else if (!strcmp(c, "codeholder_addrtab_far")) dump_code_holder_addrtab(0x7FFF00000000ull);
  else if (!strcmp(c, "codeholder_addrtab_near")) dump_code_holder_addrtab(0x100000000000ull);
  else if (!strcmp(c, "codeholder_order")) dump_code_holder_order();
  else if (!strcmp(c, "codeholder_a64")) dump_code_holder_a64();
  else {
    fprintf(stderr, "unknown case '%s'\n", c);
    return 1;
  }
  return 0;
}
