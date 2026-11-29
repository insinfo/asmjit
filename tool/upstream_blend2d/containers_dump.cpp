// Records what upstream Blend2D's containers do for pseudo-random sequences
// of operations (see test/blend2d/containers_upstream_test.dart, which runs
// the same sequences with the Dart port and compares every line):
//
//   - BLArray<T> for int32_t, uint8_t, uint64_t, float, double, a 3-byte
//     struct and BLString: append/insert/remove/replace/reserve/resize/
//     shrink/assign/self-overlapping insert_data()/append_data(), shared
//     (weak) copies to exercise copy-on-write. After each operation: the
//     result, size, capacity, SSO flag, impl ref count and all items.
//   - BLString: the same kind of sequences (including assign_format() and
//     self insertion) printing size, capacity, SSO flag, ref count, content.
//   - Growth: capacities seen while appending items/characters one by one.
//   - BLVar: to_bool/int32/int64/uint32/uint64/double/rgba* conversions and
//     the equality matrix of a set of values.
//
// Operations that hit upstream bugs (memory corruption, documented in the
// port) are skipped by both sides (`skip` lines). The output doesn't depend
// on the host as long as it's 64-bit (capacities depend on sizeof(void*)).
//
// Build with tool/upstream_blend2d/build.sh, then
// `dart run tool/gen_blend2d_data.dart <build-dir> containers`.

#include <blend2d/blend2d.h>
#include <blend2d/core/array_p.h>
#include <blend2d/core/object_p.h>
#include <blend2d/core/string_p.h>
#include <blend2d/core/var_p.h>

#include <stdio.h>
#include <string.h>
#include <limits>
#include <new>

static double Math_nan() { return std::numeric_limits<double>::quiet_NaN(); }
static double Math_inf() { return std::numeric_limits<double>::infinity(); }

// Random generator (the Dart test implements the same one).
struct Rnd {
  uint64_t state;
  explicit Rnd(uint64_t seed) : state(seed) {}
  uint32_t next() {
    state = state * 6364136223846793005ull + 1442695040888963407ull;
    return uint32_t(state >> 33);
  }
  uint32_t below(uint32_t n) { return next() % n; }
};

static const char* const kWords[] = {
  "", "a", "xy", "Blend2D", "0123456789abcd", "0123456789abcde",
  "The quick brown fox jumps over the lazy dog", "hello world!"
};
static constexpr uint32_t kWordCount = 8;

struct S3 { uint8_t v[3]; };

template<typename T> static constexpr bool kIsObject = false;
template<> constexpr bool kIsObject<BLString> = true;

static size_t rc_of(const BLObjectCore& o) {
  return o._d.sso() ? size_t(0) : bl::ObjectInternal::get_impl_ref_count(o._d.impl);
}

// Value generation and printing per item type.
template<typename T> struct Item;

template<> struct Item<int32_t> {
  static int32_t gen(Rnd& r) { return int32_t(r.next()) - 0x40000000; }
  static void print(const int32_t& v) { printf(" %d", v); }
};
template<> struct Item<uint8_t> {
  static uint8_t gen(Rnd& r) { return uint8_t(r.next()); }
  static void print(const uint8_t& v) { printf(" %u", v); }
};
template<> struct Item<uint64_t> {
  static uint64_t gen(Rnd& r) { uint64_t hi = r.next(); return (hi << 33) ^ r.next(); }
  static void print(const uint64_t& v) { printf(" %016llX", (unsigned long long)v); }
};
template<> struct Item<float> {
  static float gen(Rnd& r) { return float(int32_t(r.next() % 20001u) - 10000) * 0.125f; }
  static void print(const float& v) { uint32_t u; memcpy(&u, &v, 4); printf(" %08X", u); }
};
template<> struct Item<double> {
  static double gen(Rnd& r) { return double(int32_t(r.next() % 2000001u) - 1000000) / 64.0; }
  static void print(const double& v) { uint64_t u; memcpy(&u, &v, 8); printf(" %016llX", (unsigned long long)u); }
};
template<> struct Item<S3> {
  static S3 gen(Rnd& r) { uint32_t x = r.next(); return S3{{uint8_t(x), uint8_t(x >> 8), uint8_t(x >> 16)}}; }
  static void print(const S3& v) { printf(" %02X%02X%02X", v.v[0], v.v[1], v.v[2]); }
};
template<> struct Item<BLString> {
  static BLString gen(Rnd& r) { return BLString(kWords[r.below(kWordCount)]); }
  static void print(const BLString& v) { printf(" \"%s\"", v.data()); }
};

template<typename T>
static void print_array(const BLArray<T>& a, BLResult r) {
  printf(" r=%u size=%zu cap=%zu sso=%d rc=%zu [", r, a.size(), a.capacity(), int(a._d.sso()), rc_of(a));
  for (size_t i = 0; i < a.size(); i++)
    Item<T>::print(a[i]);
  printf(" ]\n");
}

template<typename T>
static void construct_items(T* dst, const T* src, size_t n) {
  for (size_t i = 0; i < n; i++)
    new (static_cast<void*>(dst + i)) T(src[i]);
}

template<typename T>
static void run_array(const char* name, uint64_t seed, uint32_t steps) {
  printf("=== array %s %llu\n", name, (unsigned long long)seed);

  Rnd rnd(seed);
  BLArray<T> a;
  BLArray<T> shared;

  for (uint32_t step = 0; step < steps; step++) {
    if (a.size() > 32) {
      BLResult r = a.clear();
      printf("%u clear*", step);
      print_array(a, r);
      continue;
    }

    uint32_t op = rnd.below(20);
    size_t size = a.size();
    BLResult r = BL_SUCCESS;
    printf("%u op%u", step, op);

    switch (op) {
      case 0: {
        T v = Item<T>::gen(rnd);
        r = a.append(v);
        break;
      }
      case 1:
      case 3:
      case 18: {
        uint32_t k = 2 + rnd.below(3);
        T items[4];
        for (uint32_t i = 0; i < k; i++) items[i] = Item<T>::gen(rnd);
        T* dst = nullptr;
        if (op == 1) {
          r = a.modify_op(BL_MODIFY_OP_APPEND_GROW, k, &dst);
        }
        else if (op == 18) {
          r = a.modify_op(BL_MODIFY_OP_ASSIGN_FIT, k, &dst);
        }
        else {
          size_t idx = rnd.below(uint32_t(size + 1));
          printf(" idx=%zu", idx);
          r = a.insert_op(idx, k, &dst);
        }
        printf(" k=%u", k);
        if (r == BL_SUCCESS)
          construct_items(dst, items, k);
        break;
      }
      case 2: {
        size_t idx = rnd.below(uint32_t(size + 1));
        T v = Item<T>::gen(rnd);
        printf(" idx=%zu", idx);
        r = a.insert(idx, v);
        break;
      }
      case 4: {
        size_t idx = rnd.below(uint32_t(size + 1));
        printf(" idx=%zu", idx);
        r = a.remove(idx);
        break;
      }
      case 5: {
        size_t r0 = rnd.below(uint32_t(size + 2));
        size_t r1 = rnd.below(uint32_t(size + 2));
        printf(" range=%zu,%zu", r0, r1);
        r = a.remove(BLRange{r0, r1});
        break;
      }
      case 6:
        r = a.clear();
        break;
      case 7:
        r = a.shrink();
        break;
      case 8: {
        size_t n = rnd.below(40);
        printf(" n=%zu", n);
        r = a.reserve(n);
        break;
      }
      case 9: {
        size_t n = rnd.below(30);
        T v = Item<T>::gen(rnd);
        printf(" n=%zu", n);
        if (kIsObject<T> && n < size && bl::ObjectInternal::is_instance_mutable(&a)) {
          // Upstream bug: releases the first items instead of the tail.
          printf(" skip\n");
          continue;
        }
        r = a.resize(n, v);
        break;
      }
      case 10: {
        size_t n = rnd.below(30);
        printf(" n=%zu", n);
        if (kIsObject<T> && n < size && bl::ObjectInternal::is_instance_mutable(&a)) {
          printf(" skip\n");
          continue;
        }
        r = a.truncate(n);
        break;
      }
      case 11:
        shared = a;
        break;
      case 12:
        shared.reset();
        break;
      case 13: {
        uint32_t k = rnd.below(12);
        BLArray<T> tmp;
        for (uint32_t i = 0; i < k; i++) tmp.append(Item<T>::gen(rnd));
        printf(" k=%u", k);
        bool is_mutable = bl::ObjectInternal::is_instance_mutable(&a);
        // Upstream bugs: the impl is sized for the old size (overflow) and
        // object items in [size, k) are left uninitialized.
        if (k > size && (!is_mutable || k > a.capacity() || kIsObject<T>)) {
          printf(" skip\n");
          continue;
        }
        r = a.assign_data(tmp.view());
        break;
      }
      case 14:
        r = a.append_data(a.view());
        break;
      case 15: {
        size_t idx = rnd.below(uint32_t(size + 1));
        printf(" idx=%zu", idx);
        r = a.insert_data(idx, a.view());
        break;
      }
      case 16: {
        T v = Item<T>::gen(rnd);
        if (size == 0) {
          printf(" empty\n");
          continue;
        }
        size_t idx = rnd.below(uint32_t(size));
        printf(" idx=%zu", idx);
        r = a.replace(idx, v);
        break;
      }
      case 17: {
        size_t r0 = rnd.below(uint32_t(size + 2));
        size_t r1 = rnd.below(uint32_t(size + 2));
        uint32_t k = rnd.below(5);
        T items[4];
        for (uint32_t i = 0; i < k; i++) items[i] = Item<T>::gen(rnd);
        printf(" range=%zu,%zu k=%u", r0, r1, k);
        size_t end = bl_min(r1, size);
        size_t index = bl_min(r0, end);
        size_t range_size = end - index;
        if (range_size != 0 && range_size != k && bl::ObjectInternal::is_instance_mutable(&a)) {
          printf(" skip\n");
          continue;
        }
        r = a.replace_data(BLRange{r0, r1}, items, k);
        break;
      }
      case 19: {
        T* dst;
        r = a.make_mutable(&dst);
        break;
      }
    }

    print_array(a, r);
  }
}

static void print_string(const BLString& s, BLResult r) {
  printf(" r=%u size=%zu cap=%zu sso=%d rc=%zu \"", r, s.size(), s.capacity(), int(s._d.sso()), rc_of(s));
  for (size_t i = 0; i < s.size(); i++) {
    unsigned char c = (unsigned char)s.data()[i];
    if (c >= 32 && c < 127 && c != '"' && c != '\\')
      putchar(c);
    else
      printf("\\x%02X", c);
  }
  printf("\"\n");
}

static void run_string(uint64_t seed, uint32_t steps) {
  printf("=== string %llu\n", (unsigned long long)seed);

  Rnd rnd(seed);
  BLString s;
  BLString t;

  for (uint32_t step = 0; step < steps; step++) {
    if (s.size() > 200) {
      BLResult r = s.clear();
      printf("%u clear*", step);
      print_string(s, r);
      continue;
    }

    uint32_t op = rnd.below(20);
    size_t size = s.size();
    BLResult r = BL_SUCCESS;
    printf("%u op%u", step, op);

    switch (op) {
      case 0: {
        char c = char('a' + rnd.below(26));
        size_t n = 1 + rnd.below(3);
        printf(" n=%zu", n);
        r = s.append(c, n);
        break;
      }
      case 1: {
        const char* w = kWords[rnd.below(kWordCount)];
        r = s.append(w);
        break;
      }
      case 2: {
        const char* w = kWords[rnd.below(kWordCount)];
        if (!bl::StringInternal::is_instance_mutable(&s) && strlen(w) <= BLString::kSSOCapacity) {
          printf(" skip\n");
          continue;
        }
        r = s.assign(w);
        break;
      }
      case 3: {
        char c = char('A' + rnd.below(26));
        size_t n = rnd.below(21);
        printf(" n=%zu", n);
        r = s.assign(c, n);
        break;
      }
      case 4: {
        size_t idx = rnd.below(uint32_t(size + 1));
        const char* w = kWords[rnd.below(kWordCount)];
        printf(" idx=%zu", idx);
        r = s.insert(idx, w);
        break;
      }
      case 5: {
        size_t idx = rnd.below(uint32_t(size + 1));
        printf(" idx=%zu", idx);
        r = s.insert(idx, s);
        break;
      }
      case 6: {
        size_t idx = rnd.below(uint32_t(size + 1));
        char c = char('0' + rnd.below(10));
        size_t n = rnd.below(5);
        printf(" idx=%zu n=%zu", idx, n);
        r = s.insert(idx, c, n);
        break;
      }
      case 7: {
        size_t r0 = rnd.below(uint32_t(size + 2));
        size_t r1 = rnd.below(uint32_t(size + 2));
        printf(" range=%zu,%zu", r0, r1);
        r = s.remove(BLRange{r0, r1});
        break;
      }
      case 8:
        r = s.clear();
        break;
      case 9:
        r = s.shrink();
        break;
      case 10: {
        size_t n = rnd.below(64);
        printf(" n=%zu", n);
        r = s.reserve(n);
        break;
      }
      case 11: {
        size_t n = rnd.below(40);
        char c = char('a' + rnd.below(26));
        printf(" n=%zu", n);
        r = s.resize(n, c);
        break;
      }
      case 12: {
        size_t n = rnd.below(40);
        printf(" n=%zu", n);
        r = s.truncate(n);
        break;
      }
      case 13:
        t = s;
        break;
      case 14:
        t.reset();
        break;
      case 15: {
        const char* w = kWords[rnd.below(kWordCount)];
        r = s.prepend(w);
        break;
      }
      case 16: {
        int v = int(rnd.next() % 200001u) - 100000;
        const char* w = kWords[rnd.below(kWordCount)];
        char tmp[256];
        int len = snprintf(tmp, sizeof(tmp), "%d:%s", v, w);
        if (!bl::StringInternal::is_instance_mutable(&s) && len <= int(BLString::kSSOCapacity)) {
          // Upstream bug (assign of a short result to a shared string).
          printf(" skip\n");
          continue;
        }
        r = s.assign_format("%d:%s", v, w);
        break;
      }
      case 17: {
        uint32_t v = rnd.next();
        const char* w = kWords[rnd.below(kWordCount)];
        uint32_t f = rnd.below(3);
        printf(" f=%u", f);
        if (f == 0)
          r = s.append_format("[%-9s|%04x]", w, v & 0xFFFFu);
        else if (f == 1)
          r = s.append_format("%u%c", v, 'a' + int(v % 26u));
        else
          r = s.append_format("%8.3s<%+d>", w, int(v % 1000u) - 500);
        break;
      }
      case 18: {
        size_t idx = rnd.below(uint32_t(size + 1));
        printf(" idx=%zu", idx);
        r = s.insert(idx, s.view());
        break;
      }
      case 19:
        r = s.append(s);
        break;
    }

    print_string(s, r);
  }
}

static void run_growth() {
  printf("=== growth array uint8\n");
  {
    BLArray<uint8_t> a;
    size_t cap = a.capacity();
    printf("%zu", cap);
    for (uint32_t i = 0; i < 300000; i++) {
      a.append(uint8_t(i));
      if (a.capacity() != cap) { cap = a.capacity(); printf(" %zu", cap); }
    }
    printf("\n");
  }
  printf("=== growth array double\n");
  {
    BLArray<double> a;
    size_t cap = a.capacity();
    printf("%zu", cap);
    for (uint32_t i = 0; i < 100000; i++) {
      a.append(double(i));
      if (a.capacity() != cap) { cap = a.capacity(); printf(" %zu", cap); }
    }
    printf("\n");
  }
  printf("=== growth array string\n");
  {
    BLArray<BLString> a;
    BLString s("x");
    size_t cap = a.capacity();
    printf("%zu", cap);
    for (uint32_t i = 0; i < 5000; i++) {
      a.append(s);
      if (a.capacity() != cap) { cap = a.capacity(); printf(" %zu", cap); }
    }
    printf(" rc=%zu\n", rc_of(s));
  }
  printf("=== growth array appendv uint32\n");
  {
    BLArray<uint32_t> a;
    size_t cap = a.capacity();
    printf("%zu", cap);
    for (uint32_t i = 0; i < 20000; i++) {
      a.append(i, i + 1, i + 2);
      if (a.capacity() != cap) { cap = a.capacity(); printf(" %zu", cap); }
    }
    printf("\n");
  }
  printf("=== growth string\n");
  {
    BLString s;
    size_t cap = s.capacity();
    printf("%zu", cap);
    for (uint32_t i = 0; i < 2000000; i++) {
      s.append(char('a' + (i % 25)));
      if (s.capacity() != cap) { cap = s.capacity(); printf(" %zu", cap); }
    }
    printf("\n");
  }
  printf("=== growth string fit\n");
  {
    BLString s;
    size_t cap = s.capacity();
    printf("%zu", cap);
    char buf[2] = {'q', 0};
    for (uint32_t i = 0; i < 300; i++) {
      bl_string_apply_op_data(&s, BL_MODIFY_OP_APPEND_FIT, buf, 1);
      if (s.capacity() != cap) { cap = s.capacity(); printf(" %zu", cap); }
    }
    printf("\n");
  }
}

static void print_var_value(const char* desc, const BLVar& v) {
  printf("%s type=%u", desc, v.type());

  bool b = false;
  BLResult r = v.to_bool(&b);
  printf(" bool=%u:%d", r, int(b));

  int32_t i32 = 0;
  r = v.to_int32(&i32);
  printf(" i32=%u:%d", r, i32);

  int64_t i64 = 0;
  r = v.to_int64(&i64);
  printf(" i64=%u:%lld", r, (long long)i64);

  uint32_t u32 = 0;
  r = v.to_uint32(&u32);
  printf(" u32=%u:%u", r, u32);

  uint64_t u64 = 0;
  r = v.to_uint64(&u64);
  printf(" u64=%u:%llu", r, (unsigned long long)u64);

  double f64 = 0;
  r = v.to_double(&f64);
  uint64_t f64_bits;
  memcpy(&f64_bits, &f64, 8);
  printf(" f64=%u:%016llX", r, (unsigned long long)f64_bits);

  BLRgba rgba(0.0f, 0.0f, 0.0f, 0.0f);
  r = v.to_rgba(&rgba);
  uint32_t rb[4];
  memcpy(rb, &rgba, 16);
  printf(" rgba=%u:%08X,%08X,%08X,%08X", r, rb[0], rb[1], rb[2], rb[3]);

  BLRgba32 rgba32(0u);
  r = v.to_rgba32(&rgba32);
  printf(" rgba32=%u:%08X", r, rgba32.value);

  BLRgba64 rgba64(0u);
  r = v.to_rgba64(&rgba64);
  printf(" rgba64=%u:%016llX\n", r, (unsigned long long)rgba64.value);
}

static void run_var() {
  printf("=== var\n");

  BLVar values[] = {
    BLVar(),
    BLVar(false),
    BLVar(true),
    BLVar(int64_t(0)),
    BLVar(int64_t(1)),
    BLVar(int64_t(-1)),
    BLVar(int64_t(2147483647)),
    BLVar(int64_t(2147483648ll)),
    BLVar(int64_t(-2147483648ll)),
    BLVar(int64_t(-2147483649ll)),
    BLVar(int64_t(4294967295ll)),
    BLVar(int64_t(4294967296ll)),
    BLVar(INT64_MIN),
    BLVar(int64_t(1) << 53),
    BLVar((int64_t(1) << 53) + 1),
    BLVar(uint64_t(0)),
    BLVar(uint64_t(1)),
    BLVar(uint64_t(4294967295u)),
    BLVar(uint64_t(4294967296ull)),
    BLVar(uint64_t(1) << 62),
    BLVar((uint64_t(1) << 62) + 1),
    BLVar(0.0),
    BLVar(-0.0),
    BLVar(1.0),
    BLVar(-1.0),
    BLVar(0.5),
    BLVar(-2.5),
    BLVar(123456.75),
    BLVar(2147483647.0),
    BLVar(2147483648.0),
    BLVar(-2147483648.0),
    BLVar(-2147483649.0),
    BLVar(4294967295.0),
    BLVar(4294967296.0),
    BLVar(4611686018427387904.0),
    BLVar(-9223372036854775808.0),
    BLVar(1e20),
    BLVar(-1e20),
    BLVar(Math_nan()),
    BLVar(Math_inf()),
    BLVar(-Math_inf()),
    BLVar(BLRgba32(0xFF102030u)),
    BLVar(BLRgba32(0x00000000u)),
    BLVar(BLRgba64(0xFFFF102030405060ull)),
    BLVar(BLRgba64(0x8000800080008000ull)),
    BLVar(BLRgba(0.25f, 0.5f, 0.75f, 1.0f)),
    BLVar(BLRgba(0.0f, 0.0f, 0.0f, 0.0f)),
    BLVar(BLRgba(1.5f, -0.25f, 0.1f, 0.7f)),
    BLVar(BLString("")),
    BLVar(BLString("x")),
    BLVar(BLString("x")),
    BLVar(BLString("a string longer than the SSO capacity")),
  };
  constexpr size_t kCount = sizeof(values) / sizeof(values[0]);

  for (size_t i = 0; i < kCount; i++) {
    char desc[32];
    snprintf(desc, sizeof(desc), "v%zu", i);
    print_var_value(desc, values[i]);
  }

  for (size_t i = 0; i < kCount; i++) {
    printf("eq%zu", i);
    for (size_t j = 0; j < kCount; j++)
      printf(" %d%d", int(values[i].equals(values[j])), int(values[i].strict_equals(values[j])));
    printf("\n");
  }

  // Typed equality helpers.
  const int64_t ints[] = { 0, 1, -1, 2, 2147483648ll, INT64_MIN, (int64_t(1) << 53) + 1 };
  const uint64_t uints[] = { 0, 1, 2, 4294967296ull, uint64_t(1) << 63, (uint64_t(1) << 53) + 1 };
  const double dbls[] = { 0.0, -0.0, 1.0, 0.5, 2.0, 2147483648.0, Math_nan() };
  for (size_t i = 0; i < kCount; i++) {
    printf("eqt%zu", i);
    printf(" b%d%d", int(bl_var_equals_bool(&values[i], false)), int(bl_var_equals_bool(&values[i], true)));
    for (int64_t v : ints) printf(" i%d", int(bl_var_equals_int64(&values[i], v)));
    for (uint64_t v : uints) printf(" u%d", int(bl_var_equals_uint64(&values[i], v)));
    for (double v : dbls) printf(" d%d", int(bl_var_equals_double(&values[i], v)));
    printf(" n%d", int(bl_var_equals_null(&values[i])));
    printf(" c%d%d", int(bl_var_equals_rgba32(&values[i], 0xFF102030u)), int(bl_var_equals_rgba64(&values[i], 0xFFFF102030405060ull)));
    BLRgba q(0.25f, 0.5f, 0.75f, 1.0f);
    printf(" f%d\n", int(bl_var_equals_rgba(&values[i], &q)));
  }
}

int main() {
  static const uint64_t seeds[] = { 1, 2 };
  for (uint64_t seed : seeds) {
    run_array<int32_t>("int32", seed, 200);
    run_array<uint8_t>("uint8", seed, 200);
    run_array<uint64_t>("uint64", seed, 200);
    run_array<float>("float32", seed, 200);
    run_array<double>("float64", seed, 200);
    run_array<S3>("struct3", seed, 200);
    run_array<BLString>("string", seed, 250);
    run_string(seed, 400);
  }
  run_growth();
  run_var();
  return 0;
}
