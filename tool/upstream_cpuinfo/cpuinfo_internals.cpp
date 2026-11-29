// Calls the static helpers of upstream asmjit/core/cpuinfo.cpp (included in
// this translation unit) and prints their results.
#include <asmjit/core.h>
#include <stdio.h>
#include <string.h>

#include "asmjit/core/cpuinfo.cpp"

using namespace asmjit;

static void print_ids(const char* name, const CpuFeatures& f) {
  printf("%s:", name);
  CpuFeatures::Iterator it(f.iterator());
  while (it.has_next()) printf(" %u", unsigned(it.next()));
  printf("\n");
}

int main(int argc, char** argv) {
#if ASMJIT_ARCH_X86
  const char* brands[] = {
    "  Intel(R) Core(TM) i7-8700K CPU @ 3.70GHz  ",
    "AMD Ryzen 9 7950X 16-Core Processor            ",
    "Intel(R) Xeon(R)  Platinum  8573C @ @  x",
    " a  b   c    d @ e@ f @g ",
    "",
    "      ",
    "VirtualApple @ 2.50GHz",
  };
  for (const char* b : brands) {
    char buf[64] {};
    strncpy(buf, b, 63);
    x86::simplify_cpu_brand(buf);
    printf("brand[%s] => [%s]\n", b, buf);
  }
  // remove_avx10() bug: kAVX10_1 | kAVX10_2 == kAMX_COMPLEX.
  {
    CpuFeatures f;
    f.x86().add(CpuFeatures::X86::kAVX10_1, CpuFeatures::X86::kAVX10_2, CpuFeatures::X86::kAMX_COMPLEX);
    f.x86().remove_avx10();
    print_ids("remove_avx10", f);
  }
#endif
#if ASMJIT_ARCH_ARM
  for (uint32_t v = 0; v <= 10; v++) {
    CpuFeatures f;
    arm::populate_armv8a_features(f.arm(), v);
    char name[32];
    snprintf(name, sizeof(name), "armv8a(%u)", v);
    print_ids(name, f);
  }
  for (uint32_t v = 0; v <= 6; v++) {
    CpuFeatures f;
    arm::populate_armv9a_features(f.arm(), v);
    char name[32];
    snprintf(name, sizeof(name), "armv9a(%u)", v);
    print_ids(name, f);
  }
  const uint32_t families[] = {
    0x1E2D6381u, 0x37A09642u, 0x2C91A47Eu, 0x92FB37C8u, 0x67CEEE93u, 0xE81E7EF6u, 0x07D34B9Fu,
    0x462504D2u, 0x1B588BB3u, 0XDA33D83Du, 0X8765EDEAu, 0xFA33415Eu, 0x72015832u, 0x5F4DEA93u,
    0x2876F5B5u, 0x6F5129ACu, 0x17D5B93Au, 0x204526D0u, 0x75D4ACB9u, 0x12345678u
  };
  for (uint32_t family : families) {
    CpuInfo cpu;
    cpu._family_id = family;
    bool ok = arm::detect_aarch64_features_via_apple_family_id(cpu);
    char name[48];
    snprintf(name, sizeof(name), "apple_family(0x%08X,%d)", family, int(ok));
    print_ids(name, cpu.features());
  }
#if defined(__APPLE__)
  {
    // The sysctl based detection of the host (used for unknown families).
    CpuInfo cpu;
    arm::populate_base_arm_features(cpu);
    arm::apple_detect_aarch64_features_via_sysctl(cpu);
    arm::post_process_arm_cpu_info(cpu);
    print_ids("apple_sysctl_host", cpu.features());
  }
#endif
#endif
  return 0;
}
