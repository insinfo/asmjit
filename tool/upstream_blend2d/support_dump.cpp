// Records what upstream Blend2D's support helpers and small core types
// compute, for test/blend2d/support_upstream_test.dart:
//
//   - bl::IntOps (bit scans, byte/bit swaps, rotations, alignment, overflow
//     arithmetic, saturation, clamps, pmod) over fixed and BLRandom values;
//   - bl::Math rounding (trunc/floor/ceil/nearby/round for float and double,
//     *_to_int, *_to_int64), frac, repeat, quad_roots, cubic_roots, cbrt,
//     hypot;
//   - BLRandom sequences;
//   - BLRgba/BLRgba32/BLRgba64 conversions;
//   - bl::HashOps.
//
// Inputs are generated with BLRandom (also ported) so the Dart test
// regenerates them. Floats are printed as bit patterns. Each section starts
// with `=== <name>`. Output goes to stdout (see tool/gen_blend2d_data.dart).

#include <blend2d/core/random_p.h>
#include <blend2d/core/rgba_p.h>
#include <blend2d/support/hashops_p.h>
#include <blend2d/support/intops_p.h>
#include <blend2d/support/math_p.h>
#include <blend2d/support/traits_p.h>

#include <stdio.h>
#include <string.h>

using namespace bl;

static uint32_t f32b(float x) { uint32_t u; memcpy(&u, &x, 4); return u; }
static uint64_t f64b(double x) { uint64_t u; memcpy(&u, &x, 8); return u; }
static unsigned long long ull(uint64_t x) { return (unsigned long long)x; }

static const uint32_t u32_values[] = {
  0u, 1u, 2u, 3u, 0x7Fu, 0x80u, 0xFFu, 0x100u, 0x7FFFu, 0x8000u, 0xFFFFu, 0x10000u,
  0x00FF00FFu, 0x0F0F0F0Fu, 0x12345678u, 0x7FFFFFFFu, 0x80000000u, 0x80000001u,
  0x88888888u, 0xFFFFFFFEu, 0xFFFFFFFFu, 0xF0000000u, 0x000FFF00u, 0x00000FF0u
};

static void dump_intops() {
  printf("=== intops32\n");
  BLRandom rnd(0x1234);
  for (uint32_t i = 0; i < 24 + 200; i++) {
    uint32_t x = i < 24 ? u32_values[i] : rnd.next_uint32() >> (rnd.next_uint32() & 31);
    printf("%08X clz=%u ctz=%u pop=%u bs16=%04X bs24=%06X bs32=%08X bit8=%02X bit16=%04X bit32=%08X pow2=%d apow2=%08X cons=%d fill=%08X",
      x,
      x ? IntOps::clz(x) : 32u, x ? IntOps::ctz(x) : 32u,
      IntOps::pop_count(x),
      IntOps::byteSwap16(uint16_t(x)), IntOps::byteSwap24(x), IntOps::byteSwap32(x),
      IntOps::bit_swap(uint8_t(x)), IntOps::bit_swap(uint16_t(x)), IntOps::bit_swap(x),
      int(IntOps::is_power_of_2(x)), IntOps::align_up_power_of_2(x), int(IntOps::is_bit_mask_consecutive(x)),
      IntOps::fill_trailing_bits(x));
    for (uint32_t n : {0u, 1u, 7u, 16u, 31u})
      printf(" r%u=%08X/%08X", n, IntOps::rol(x, n), IntOps::ror(x, n));
    printf(" a16=%08X ad16=%u ad=%08X\n", IntOps::align_up(x, 16u), IntOps::align_up_diff(x, 16u), IntOps::align_down(x, 64u));
  }

  printf("=== intops64\n");
  for (uint32_t i = 0; i < 200; i++) {
    uint64_t x = rnd.next_uint64() >> (rnd.next_uint32() & 63);
    if (i == 0) x = 0;
    if (i == 1) x = 0xFFFFFFFFFFFFFFFFu;
    if (i == 2) x = 0x8000000000000000u;
    printf("%016llX clz=%u ctz=%u pop=%u bs64=%016llX bit64=%016llX pow2=%d apow2=%016llX cons=%d fill=%016llX",
      ull(x), x ? IntOps::clz(x) : 64u, x ? IntOps::ctz(x) : 64u, IntOps::pop_count(x),
      ull(IntOps::byteSwap64(x)), ull(IntOps::bit_swap(x)), int(IntOps::is_power_of_2(x)),
      ull(IntOps::align_up_power_of_2(x)), int(IntOps::is_bit_mask_consecutive(x)), ull(IntOps::fill_trailing_bits(x)));
    for (uint32_t n : {0u, 1u, 33u, 63u})
      printf(" r%u=%016llX/%016llX", n, ull(IntOps::rol(x, n)), ull(IntOps::ror(x, n)));
    printf("\n");
  }

  printf("=== overflow\n");
  for (uint32_t i = 0; i < 150; i++) {
    uint32_t a32 = rnd.next_uint32() >> (rnd.next_uint32() & 31);
    uint32_t b32 = rnd.next_uint32() >> (rnd.next_uint32() & 31);
    uint64_t a64 = rnd.next_uint64() >> (rnd.next_uint32() & 63);
    uint64_t b64 = rnd.next_uint64() >> (rnd.next_uint32() & 63);
    if (i & 1) { a32 = ~a32; a64 = ~a64; }
    if (i & 2) { b32 = ~b32; b64 = ~b64; }

    OverflowFlag of1{}, of2{}, of3{}, of4{}, of5{}, of6{};
    int32_t si1 = IntOps::add_overflow<int32_t>(int32_t(a32), int32_t(b32), &of1);
    int32_t si2 = IntOps::sub_overflow<int32_t>(int32_t(a32), int32_t(b32), &of2);
    int32_t si3 = IntOps::mul_overflow<int32_t>(int32_t(a32), int32_t(b32), &of3);
    uint32_t ui1 = IntOps::add_overflow<uint32_t>(a32, b32, &of4);
    uint32_t ui2 = IntOps::sub_overflow<uint32_t>(a32, b32, &of5);
    uint32_t ui3 = IntOps::mul_overflow<uint32_t>(a32, b32, &of6);
    printf("%08X %08X i32 %08X:%d %08X:%d %08X:%d u32 %08X:%d %08X:%d %08X:%d sat %08X %08X %08X byte=%02X/%02X word=%04X/%04X pmod=%d\n",
      a32, b32, uint32_t(si1), int(of1 != 0), uint32_t(si2), int(of2 != 0), uint32_t(si3), int(of3 != 0),
      ui1, int(of4 != 0), ui2, int(of5 != 0), ui3, int(of6 != 0),
      IntOps::uadd_saturate(a32, b32), IntOps::usub_saturate(a32, b32), IntOps::umul_saturate(a32, b32),
      IntOps::clamp_to_byte(int32_t(a32)), IntOps::clamp_to_byte(a32),
      IntOps::clamp_to_word(int32_t(a32)), IntOps::clamp_to_word(a32),
      (b32 & 0x7FFFFFFFu) ? IntOps::pmod(int32_t(a32), int32_t(b32 & 0x7FFFFFFFu)) : 0);

    OverflowFlag o1{}, o2{}, o3{}, o4{}, o5{}, o6{};
    int64_t s1 = IntOps::add_overflow<int64_t>(int64_t(a64), int64_t(b64), &o1);
    int64_t s2 = IntOps::sub_overflow<int64_t>(int64_t(a64), int64_t(b64), &o2);
    int64_t s3 = IntOps::mul_overflow<int64_t>(int64_t(a64), int64_t(b64), &o3);
    uint64_t u1 = IntOps::add_overflow<uint64_t>(a64, b64, &o4);
    uint64_t u2 = IntOps::sub_overflow<uint64_t>(a64, b64, &o5);
    uint64_t u3 = IntOps::mul_overflow<uint64_t>(a64, b64, &o6);
    printf("%016llX %016llX i64 %016llX:%d %016llX:%d %016llX:%d u64 %016llX:%d %016llX:%d %016llX:%d sat %016llX %016llX %016llX\n",
      ull(a64), ull(b64), ull(uint64_t(s1)), int(o1 != 0), ull(uint64_t(s2)), int(o2 != 0), ull(uint64_t(s3)), int(o3 != 0),
      ull(u1), int(o4 != 0), ull(u2), int(o5 != 0), ull(u3), int(o6 != 0),
      ull(IntOps::uadd_saturate(a64, b64)), ull(IntOps::usub_saturate(a64, b64)), ull(IntOps::umul_saturate(a64, b64)));
  }
}

static void dump_math() {
  BLRandom rnd(0x123456789ABCDEF);

  printf("=== math_f32\n");
  for (uint32_t i = 0; i < 1000; i++) {
    float x;
    switch (i % 4) {
      case 0: x = float(rnd.next_double()) * float(1e25) * (rnd.next_double() < 0.5 ? 1.0f : -1.0f); break;
      case 1: x = float(rnd.next_double() * 64.0 - 32.0); break;
      case 2: x = float(int32_t(rnd.next_uint32() & 0xFFFF) - 32768) * 0.5f; break;
      default: x = float(rnd.next_double() * 1e7 - 5e6); break;
    }
    printf("%08X t=%08X f=%08X c=%08X n=%08X r=%08X fr=%08X\n", f32b(x),
      f32b(Math::trunc(x)), f32b(Math::floor(x)), f32b(Math::ceil(x)), f32b(Math::nearby(x)),
      f32b(Math::round(x)), f32b(Math::frac(x)));
  }

  printf("=== math_f64\n");
  for (uint32_t i = 0; i < 1000; i++) {
    double x;
    switch (i % 5) {
      case 0: x = rnd.next_double() * 1e52 * (rnd.next_double() < 0.5 ? 1.0 : -1.0); break;
      case 1: x = rnd.next_double() * 64.0 - 32.0; break;
      case 2: x = double(int32_t(rnd.next_uint32() & 0xFFFF) - 32768) * 0.5; break;
      case 3: x = rnd.next_double() * 8e9 - 4e9; break;
      default: x = rnd.next_double() * 4e18 - 2e18; break;
    }
    printf("%016llX t=%016llX f=%016llX c=%016llX n=%016llX r=%016llX fr=%016llX",
      ull(f64b(x)), ull(f64b(Math::trunc(x))), ull(f64b(Math::floor(x))), ull(f64b(Math::ceil(x))),
      ull(f64b(Math::nearby(x))), ull(f64b(Math::round(x))), ull(f64b(Math::frac(x))));
    if (x > -2147483648.0 && x < 2147483647.0) {
      printf(" ni=%d ti=%d fi=%d ci=%d ri=%d", Math::nearby_to_int(x), Math::trunc_to_int(x),
        Math::floor_to_int(x), Math::ceil_to_int(x), Math::round_to_int(x));
    }
    if (x > -9.2e18 && x < 9.2e18) {
      printf(" ni64=%lld ti64=%lld fi64=%lld ci64=%lld ri64=%lld",
        (long long)Math::nearby_to_int64(x), (long long)Math::trunc_to_int64(x),
        (long long)Math::floor_to_int64(x), (long long)Math::ceil_to_int64(x), (long long)Math::round_to_int64(x));
    }
    double y = rnd.next_double() * 10.0 + 0.5;
    printf(" rep=%016llX\n", ull(f64b(Math::repeat(x, y))));
  }

  printf("=== math_roots\n");
  for (uint32_t i = 0; i < 400; i++) {
    double p[4];
    for (uint32_t j = 0; j < 4; j++) {
      p[j] = (rnd.next_double() * 20.0 - 10.0);
      if ((rnd.next_uint32() & 7) == 0) p[j] = double(int32_t(rnd.next_uint32() % 9) - 4);
    }
    double q[2] = {0.0, 0.0};
    size_t nq = Math::quad_roots(q, p[0], p[1], p[2], Traits::min_value<double>(), Traits::max_value<double>());
    double q01[2] = {0.0, 0.0};
    size_t nq01 = Math::quad_roots(q01, p[0], p[1], p[2], 0.0, 1.0);
    double c[3] = {0.0, 0.0, 0.0};
    size_t nc = Math::cubic_roots(c, p, Traits::min_value<double>(), Traits::max_value<double>());
    printf("%016llX %016llX %016llX %016llX q=%zu", ull(f64b(p[0])), ull(f64b(p[1])), ull(f64b(p[2])), ull(f64b(p[3])), nq);
    for (size_t k = 0; k < nq; k++) printf(" %016llX", ull(f64b(q[k])));
    printf(" q01=%zu", nq01);
    for (size_t k = 0; k < nq01; k++) printf(" %016llX", ull(f64b(q01[k])));
    printf(" c=%zu", nc);
    for (size_t k = 0; k < nc; k++) printf(" %016llX", ull(f64b(c[k])));
    printf("\n");
  }

  printf("=== math_cbrt_hypot\n");
  for (uint32_t i = 0; i < 300; i++) {
    double x = (rnd.next_double() * 2.0 - 1.0) * (i & 1 ? 1e6 : 10.0);
    double y = (rnd.next_double() * 2.0 - 1.0) * (i & 2 ? 1e6 : 10.0);
    printf("%016llX %016llX cbrt=%016llX hypot=%016llX\n", ull(f64b(x)), ull(f64b(y)),
      ull(f64b(Math::cbrt(x))), ull(f64b(Math::hypot(x, y))));
  }
}

static void dump_random() {
  printf("=== random\n");
  for (uint64_t seed : {uint64_t(0), uint64_t(1), uint64_t(3), uint64_t(0x123456789ABCDEFu), uint64_t(0xFFFFFFFFFFFFFFFFu), uint64_t(0x9E3779B97F4A7C15u) * 0}) {
    BLRandom r(seed);
    printf("seed=%016llX data=%016llX,%016llX", ull(seed), ull(r.data[0]), ull(r.data[1]));
    for (uint32_t i = 0; i < 8; i++) printf(" %016llX", ull(r.next_uint64()));
    for (uint32_t i = 0; i < 4; i++) printf(" %08X", r.next_uint32());
    for (uint32_t i = 0; i < 4; i++) printf(" %016llX", ull(f64b(r.next_double())));
    printf("\n");
  }
}

static void dump_rgba() {
  printf("=== rgba\n");
  BLRandom rnd(42);
  for (uint32_t i = 0; i < 400; i++) {
    float c[4];
    for (uint32_t j = 0; j < 4; j++) {
      uint32_t k = rnd.next_uint32() % 8;
      c[j] = k == 0 ? 0.0f : k == 1 ? 1.0f : k == 2 ? float(rnd.next_double() * 3.0 - 1.0) : float(rnd.next_double());
    }
    BLRgba rgba(c[0], c[1], c[2], c[3]);
    uint32_t v32 = rnd.next_uint32();
    uint64_t v64 = rnd.next_uint64();
    BLRgba f32(BLRgba32{v32});
    BLRgba f64(BLRgba64{v64});
    printf("%08X %08X %08X %08X -> %08X %016llX | %08X -> %08X %08X %08X %08X r64=%016llX | %016llX -> %08X %08X %08X %08X r32=%08X | op=%d tr=%d\n",
      f32b(c[0]), f32b(c[1]), f32b(c[2]), f32b(c[3]), rgba.to_rgba32().value, ull(rgba.to_rgba64().value),
      v32, f32b(f32.r), f32b(f32.g), f32b(f32.b), f32b(f32.a), ull(BLRgba64(BLRgba32(v32)).value),
      ull(v64), f32b(f64.r), f32b(f64.g), f32b(f64.b), f32b(f64.a), BLRgba32(BLRgba64(v64)).value,
      int(rgba.is_opaque()), int(rgba.is_transparent()));
  }
}

static void dump_hashops() {
  printf("=== hashops\n");
  const char* strings[] = { "", "a", "A", "Blend2D", "BLEND2D", "blend2d", "Hello World!", "\xFF\x80\x7F", "The Quick Brown Fox" };
  for (const char* s : strings) {
    size_t n = strlen(s);
    printf("[");
    for (size_t i = 0; i < n; i++) printf("%02X", uint8_t(s[i]));
    printf("] %08X %08X\n", HashOps::hash_string(s, n), HashOps::hash_stringCI(s, n));
  }
}

int main() {
  dump_intops();
  dump_math();
  dump_random();
  dump_rgba();
  dump_hashops();
  return 0;
}
