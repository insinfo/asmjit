// Prints asmjit::CpuInfo::host() in a fixed format compared with the Dart port
// (`dart run tool/print_host_info.dart --dump`).
#include <asmjit/core.h>
#include <stdio.h>

using namespace asmjit;

static const char* hint_names[8] = {
  "VecMaskedOps8", "VecMaskedOps16", "VecMaskedOps32", "VecMaskedOps64",
  "VecFastIntMul32", "VecFastIntMul64", "VecFastGather", "VecMaskedStore"
};

int main() {
  const CpuInfo& cpu = CpuInfo::host();
  printf("arch: %u\n", unsigned(cpu.arch()));
  printf("sub_arch: %u\n", unsigned(cpu.sub_arch()));
  printf("was_detected: %s\n", cpu.was_detected() ? "true" : "false");
  printf("vendor: %s\n", cpu.vendor());
  printf("brand: %s\n", cpu.brand());
  printf("family_id: 0x%08X\n", cpu.family_id());
  printf("model_id: 0x%08X\n", cpu.model_id());
  printf("brand_id: 0x%08X\n", cpu.brand_id());
  printf("stepping: %u\n", cpu.stepping());
  printf("processor_type: %u\n", cpu.processor_type());
  printf("max_logical_processors: %u\n", cpu.max_logical_processors());
  printf("cache_line_size: %u\n", cpu.cache_line_size());
  printf("hw_thread_count: %u\n", cpu.hw_thread_count());
  printf("features:");
  CpuFeatures::Iterator it(cpu.features().iterator());
  while (it.has_next()) {
    uint32_t id = uint32_t(it.next());
    String s;
    Formatter::format_feature(s, cpu.arch(), id);
    printf(" %s(%u)", s.data(), id);
  }
  printf("\n");
  printf("hints:");
  for (uint32_t i = 0; i < 8; i++) {
    if (uint32_t(cpu.hints()) & (1u << i)) printf(" %s", hint_names[i]);
  }
  printf("\n");
  // Formatter::format_feature() over all ids (both families).
  for (Arch arch : {Arch::kX64, Arch::kAArch64}) {
    printf("format_feature(%s):", arch == Arch::kX64 ? "x64" : "aarch64");
    for (uint32_t id = 0; id < 256; id++) {
      String s;
      Formatter::format_feature(s, arch, id);
      printf(" %s", s.data());
    }
    printf("\n");
  }
  return 0;
}
