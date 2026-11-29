// Records upstream's composition operator tables (blend2d/core/compopinfo.cpp)
// for test/blend2d/compop_upstream_test.dart: the flags of every CompOpExt
// (comp_op_info_table) and the simplification data word of every
// dst format x comp op x src format (comp_op_simplify_info_table).
//
// Output (test/data/blend2d_compop.txt):
//   === info
//   <op> <flags hex>
//   === simplify
//   <dst> <op> <src> <data hex> <signature hex> <comp_op> <dst_fmt> <src_fmt> <solid_id>

#include <blend2d/core/compopinfo_p.h>

#include <stdio.h>

using namespace bl;

int main() {
  printf("=== info\n");
  for (uint32_t op = 0; op < kCompOpExtCount; op++) {
    printf("%u %04X\n", op, uint32_t(comp_op_info_table[op].flags()));
  }

  printf("=== simplify\n");
  for (uint32_t dst = 0; dst <= BL_FORMAT_MAX_VALUE; dst++) {
    for (uint32_t op = 0; op < kCompOpExtCount; op++) {
      for (uint32_t src = 0; src < kFormatExtCount; src++) {
        const CompOpSimplifyInfo& info = comp_op_simplify_info(CompOpExt(op), FormatExt(dst), FormatExt(src));
        printf("%u %u %u %08X %04X %u %u %u %u\n", dst, op, src, info.data, info.signature_bits(),
               uint32_t(info.comp_op()), uint32_t(info.dst_format()), uint32_t(info.src_format()),
               uint32_t(info.solid_id()));
      }
    }
  }
  return 0;
}
