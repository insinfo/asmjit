// Records what upstream BLBitArray and BLBitSet compute for deterministic
// pseudo-random operation sequences (see test/blend2d/bits_upstream_test.dart,
// which replays the same sequences with the Dart port and requires identical
// output). Output: test/data/blend2d_bits.txt via
// `dart run tool/gen_blend2d_data.dart <build-dir> bits`.
//
// Every step prints the operation, its result code, the object state (SSO
// mode and data, sizes/capacities or segments) and the results of query
// functions. Operations that corrupt upstream's heap (reserve() of a shared
// BitArray to fewer bits than its size) are skipped. Queries that would read
// memory outside of upstream's
// allocations (has_bits_in_range() of a BitArray whose end is word aligned
// and past the capacity) and chop() of an SSO Dense BitSet with a range that
// doesn't intersect it (reads an uninitialized buffer) are skipped, both
// here and in the Dart test.

#include <blend2d/core/bitarray_p.h>
#include <blend2d/core/bitset_p.h>
#include <stdio.h>
#include <string.h>

using namespace bl;

// Deterministic generator (same in the Dart test).
struct Lcg {
  uint64_t s;
  explicit Lcg(uint64_t seed) : s(seed) {}
  uint32_t next() {
    s = s * 6364136223846793005ull + 1442695040888963407ull;
    return uint32_t(s >> 32);
  }
  uint32_t rnd(uint32_t n) { return n ? next() % n : 0u; }
};

static uint32_t fnv(const uint32_t* w, size_t n) {
  uint32_t h = 2166136261u;
  for (size_t i = 0; i < n; i++) {
    for (uint32_t b = 0; b < 4; b++) {
      h ^= (w[i] >> (b * 8)) & 0xFFu;
      h *= 16777619u;
    }
  }
  return h;
}

static int sign(int x) { return x < 0 ? -1 : x > 0 ? 1 : 0; }

static void gen_words(Lcg& r, uint32_t* w, uint32_t k) {
  for (uint32_t i = 0; i < k; i++) {
    uint32_t c = r.rnd(4);
    w[i] = c == 0 ? 0u : c == 1 ? 0xFFFFFFFFu : r.next();
  }
}

// BitArray
// ========

static void dump_bit_array_state(const BLBitArray& a) {
  const uint32_t* data = bl_bit_array_get_data(&a);
  uint32_t wc = a.word_count();
  printf(" | %s size=%u cap=%u", a._d.sso() ? "sso" : "dyn", a.size(), a.capacity());
  if (wc <= 4) {
    printf(" w=");
    for (uint32_t i = 0; i < wc; i++)
      printf("%s%08X", i ? "," : "", data[i]);
  }
  else {
    printf(" h=%08X", fnv(data, wc));
  }
}

static bool bit_array_query_ok(const BLBitArray& a, uint32_t start, uint32_t end) {
  // Skip has_bits_in_range() calls that would read past upstream's impl.
  size_t e = end < a.size() ? end : a.size();
  if (start >= e)
    return true;
  if (a._d.sso() || (e & 31u) != 0 || (start / 32u) == (e / 32u))
    return true;
  return (e / 32u) < (a.capacity() / 32u);
}

static void dump_bit_array_queries(Lcg& r, const BLBitArray& a, const BLBitArray& b) {
  uint32_t size = a.size();
  uint32_t q0 = r.rnd(size + 4), q1 = r.rnd(size + 4);
  uint32_t s0 = r.rnd(size + 8), e0 = s0 + r.rnd(130);
  uint32_t s1 = r.rnd(size + 8);
  uint32_t e1 = (r.rnd(2) ? size : s1 + r.rnd(70));
  uint32_t range[2];
  bool has_range = bl_bit_array_get_range(&a, &range[0], &range[1]);

  printf(" | card=%u cr=%u,%u has=%d,%d", a.cardinality(), a.cardinality_in_range(s0, e0), a.cardinality_in_range(s1, e1),
         a.has_bit(q0), a.has_bit(q1));
  if (bit_array_query_ok(a, s0, e0)) printf(" hr0=%d", a.has_bits_in_range(s0, e0)); else printf(" hr0=skip");
  if (bit_array_query_ok(a, s1, e1)) printf(" hr1=%d", a.has_bits_in_range(s1, e1)); else printf(" hr1=skip");
  printf(" rng=%d:%u-%u eq=%d cmp=%d sub=%d,%d int=%d\n", has_range, range[0], range[1],
         a.equals(b), sign(a.compare(b)), a.subsumes(b), b.subsumes(a), a.intersects(b));
}

static void run_bit_array(uint64_t seed, uint32_t steps, uint32_t scale) {
  printf("=== bitarray seed=%llu steps=%u scale=%u\n", (unsigned long long)seed, steps, scale);
  Lcg r(seed);
  BLBitArray a;
  BLBitArray b;
  BLBitArray s;
  bool shared = false;

  for (uint32_t step = 0; step < steps; step++) {
    uint32_t op = r.rnd(20);
    uint32_t size = a.size();
    uint32_t w[8];
    BLResult res = BL_SUCCESS;

    printf("%u ", step);
    switch (op) {
      case 0: { uint32_t v = r.rnd(2); res = a.append_bit(v != 0); printf("append_bit %u", v); break; }
      case 1: { uint32_t v = r.next(); res = a.append_word(v); printf("append_word %08X", v); break; }
      case 2: { uint32_t k = r.rnd(5) + 1; gen_words(r, w, k); res = a.append_words(w, k); printf("append_words %u", k); break; }
      case 3: { uint32_t i = r.rnd(size + 8); res = a.set_bit(i); printf("set_bit %u", i); break; }
      case 4: { uint32_t i = r.rnd(size + 8); res = a.clear_bit(i); printf("clear_bit %u", i); break; }
      case 5: { uint32_t i = r.rnd(size + 8); uint32_t e = i + r.rnd(80); res = a.fill_range(i, e); printf("fill_range %u %u", i, e); break; }
      case 6: { uint32_t i = r.rnd(size + 8); uint32_t e = i + r.rnd(80); res = a.clear_range(i, e); printf("clear_range %u %u", i, e); break; }
      case 7: { uint32_t i = r.rnd(size + 8); uint32_t v = r.next(); res = a.replace_word(i, v); printf("replace_word %u %08X", i, v); break; }
      case 8: { uint32_t i = r.rnd(size + 8); uint32_t k = r.rnd(5) + 1; gen_words(r, w, k); res = a.replace_words(i, w, k); printf("replace_words %u %u", i, k); break; }
      case 9: { uint32_t i = r.rnd(size + 8); uint32_t k = r.rnd(5) + 1; gen_words(r, w, k); res = a.clear_words(i, w, k); printf("clear_words %u %u", i, k); break; }
      case 10: { uint32_t i = r.rnd(size + 8); uint32_t k = r.rnd(5) + 1; gen_words(r, w, k); res = a.fill_words(i, w, k); printf("fill_words %u %u", i, k); break; }
      case 11: { uint32_t n = r.rnd(scale); res = a.resize(n); printf("resize %u", n); break; }
      case 12: { res = a.shrink(); printf("shrink"); break; }
      case 13: { if (r.rnd(4) == 0) { res = a.clear(); printf("clear"); } else { printf("nop"); } break; }
      case 14: {
        if (shared) { s.reset(); shared = false; printf("unshare"); }
        else { s = a; shared = true; printf("share"); }
        break;
      }
      case 15: {
        // Only word counts that can't reach upstream's SSO overflow path.
        uint32_t k = a._d.sso() ? r.rnd(7) : r.rnd(4);
        gen_words(r, w, k);
        res = a.assign_words(w, k);
        printf("assign_words %u", k);
        break;
      }
      case 16: { uint32_t v = r.next(); res = b.append_word(v); printf("b.append_word %08X", v); break; }
      case 17: { uint32_t n = r.rnd(scale); res = b.resize(n); printf("b.resize %u", n); break; }
      case 18: {
        // Upstream's reserve() of a shared dynamic BitArray allocates `n` bits
        // and copies all `size` bits (heap overflow when n < size): skipped.
        uint32_t n = r.rnd(scale * 2);
        bool overflow = !a._d.sso() && !BitArrayInternal::is_impl_mutable(BitArrayInternal::get_impl(&a)) && n < a.size();
        if (overflow) { printf("reserve_skip %u", n); }
        else { res = bl_bit_array_reserve(&a, n); printf("reserve %u", n); }
        break;
      }
      default: { res = b.assign(a); printf("b.assign"); break; }
    }

    printf(" -> %u", res);
    dump_bit_array_state(a);
    dump_bit_array_queries(r, a, b);
  }
}

// BitSet
// ======

static void dump_bit_set_state(const BLBitSet& a) {
  if (a._d.sso()) {
    if (a._d.is_bit_set_range())
      printf(" | R %u-%u", a._d.u32_data[0], a._d.u32_data[1]);
    else
      printf(" | D %u %08X,%08X", a._d.u32_data[2], a._d.u32_data[0], a._d.u32_data[1]);
  }
  else {
    const BLBitSetImpl* impl = BitSetInternal::get_impl(&a);
    printf(" | Y n=%u cap=%u cc=%u", impl->segment_count, impl->segment_capacity, a._d.u32_data[2]);
    const uint32_t* words = reinterpret_cast<const uint32_t*>(impl->segment_data());
    if (impl->segment_count <= 2) {
      for (uint32_t i = 0; i < impl->segment_count; i++) {
        const uint32_t* sw = words + i * 5;
        printf(" [%08X %08X %08X %08X %08X]", sw[0], sw[1], sw[2], sw[3], sw[4]);
      }
    }
    else {
      printf(" h=%08X", fnv(words, impl->segment_count * 5u));
    }
  }
}

static uint32_t rand_bit(Lcg& r, uint32_t scale) {
  if (scale == 0) {
    uint32_t v = r.next();
    return v == 0xFFFFFFFFu ? 0xFFFFFFFEu : v;
  }
  return r.rnd(scale);
}

static uint32_t rand_len(Lcg& r) {
  uint32_t c = r.rnd(4);
  return c == 0 ? r.rnd(40) + 1 : c == 1 ? r.rnd(300) + 1 : c == 2 ? r.rnd(5000) + 1 : r.rnd(100000) + 1;
}

static uint32_t clamp_end(uint32_t start, uint32_t len) {
  uint64_t e = uint64_t(start) + len;
  return e > 0xFFFFFFFFu ? 0xFFFFFFFFu : uint32_t(e);
}

static void dump_bit_set_queries(Lcg& r, uint32_t scale, const BLBitSet& a, const BLBitSet& b) {
  uint32_t range[2];
  bool has_range = a.get_range(&range[0], &range[1]);

  uint32_t q[3];
  for (uint32_t i = 0; i < 3; i++) {
    uint32_t c = r.rnd(3);
    if (c == 0 && has_range) q[i] = range[0] + r.rnd(64) - 32u;
    else if (c == 1 && has_range) q[i] = range[1] + r.rnd(64) - 32u;
    else q[i] = rand_bit(r, scale);
    if (q[i] == 0xFFFFFFFFu) q[i] = 0;
  }

  uint32_t s0 = rand_bit(r, scale), e0 = clamp_end(s0, rand_len(r));
  uint32_t s1 = has_range ? range[0] + r.rnd(200) : rand_bit(r, scale);
  uint32_t e1 = clamp_end(s1, rand_len(r));

  printf(" | card=%u empty=%d segs=%u rng=%d:%u-%u has=%d,%d,%d hr=%d,%d cr=%u,%u eq=%d cmp=%d sub=%d,%d int=%d,%d",
    a.cardinality(), a.is_empty(), a.segment_count(), has_range, range[0], range[1],
    a.has_bit(q[0]), a.has_bit(q[1]), a.has_bit(q[2]),
    a.has_bits_in_range(s0, e0), a.has_bits_in_range(s1, e1),
    a.cardinality_in_range(s0, e0), a.cardinality_in_range(s1, e1),
    a.equals(b), sign(a.compare(b)), a.subsumes(b), b.subsumes(a), a.intersects(b), b.intersects(a));

  BLBitSetWordIterator it(a);
  printf(" it=");
  for (uint32_t i = 0; i < 4; i++) {
    uint32_t word = it.next_word();
    if (!word) { printf("end"); break; }
    printf("%u:%08X,", it.bit_index(), word);
  }
  printf("\n");
}

// Upstream's assign_words() crashes when a dynamic BitSet is changed in place
// and the (zero-trimmed) words end before the boundary of their leading
// segment (it copies ~4G words); such calls are skipped (the port fixes it).
static bool assign_words_crashes(const BLBitSet& x, uint32_t start, const uint32_t* w, uint32_t k) {
  if (x._d.sso())
    return false;
  uint32_t i = 0;
  while (i < k && w[i] == 0) { i++; start++; }
  while (k > i && w[k - 1] == 0) k--;
  uint32_t n = k - i;
  if (n == 0 || (start & 3u) == 0)
    return false;
  return (start & ~3u) + 4u > start + n;
}

static bool sso_dense_chop_ok(const BLBitSet& a, uint32_t start, uint32_t end) {
  if (!a._d.sso() || a._d.is_bit_set_range() || start >= end)
    return true;
  uint32_t first = a._d.u32_data[2] * 32u;
  uint32_t last = (a._d.u32_data[2] + 2u) * 32u - 1u;
  uint32_t f = start > first ? start : first;
  uint32_t l = (end - 1u) < last ? (end - 1u) : last;
  return f <= l;
}

static void run_bit_set(uint64_t seed, uint32_t steps, uint32_t scale) {
  printf("=== bitset seed=%llu steps=%u scale=%u\n", (unsigned long long)seed, steps, scale);
  Lcg r(seed);
  BLBitSet a;
  BLBitSet b;
  BLBitSet s;
  bool shared = false;

  for (uint32_t step = 0; step < steps; step++) {
    uint32_t op = r.rnd(21);
    uint32_t w[16];
    BLResult res = BL_SUCCESS;

    printf("%u ", step);
    switch (op) {
      case 0: { uint32_t i = rand_bit(r, scale); res = a.add_bit(i); printf("add_bit %u", i); break; }
      case 1: { uint32_t i = rand_bit(r, scale); res = a.clear_bit(i); printf("clear_bit %u", i); break; }
      case 2: { uint32_t i = rand_bit(r, scale); uint32_t e = clamp_end(i, rand_len(r)); res = a.add_range(i, e); printf("add_range %u %u", i, e); break; }
      case 3: { uint32_t i = rand_bit(r, scale); uint32_t e = clamp_end(i, rand_len(r)); res = a.clear_range(i, e); printf("clear_range %u %u", i, e); break; }
      case 4: {
        uint32_t i = rand_bit(r, scale); uint32_t e = clamp_end(i, rand_len(r) * 4u);
        if (sso_dense_chop_ok(a, i, e)) { res = a.chop(i, e); printf("chop %u %u", i, e); }
        else { printf("chop_skip %u %u", i, e); }
        break;
      }
      case 5: { uint32_t i = rand_bit(r, scale); uint32_t e = clamp_end(i, rand_len(r)); res = a.assign_range(i, e); printf("assign_range %u %u", i, e); break; }
      case 6: { uint32_t i = rand_bit(r, scale) / 32u; uint32_t k = r.rnd(14) + 1; gen_words(r, w, k); if (assign_words_crashes(a, i, w, k)) { printf("assign_words_skip %u %u", i, k); } else { res = a.assign_words(i, w, k); printf("assign_words %u %u", i, k); } break; }
      case 7: { uint32_t i = rand_bit(r, scale) / 32u; uint32_t k = r.rnd(14) + 1; gen_words(r, w, k); if (!a._d.sso() && a.segment_count() == 0 && assign_words_crashes(a, i, w, k)) { printf("add_words_skip %u %u", i, k); } else { res = a.add_words(i, w, k); printf("add_words %u %u", i, k); } break; }
      case 8: { res = a.optimize(); printf("optimize"); break; }
      case 9: { res = a.shrink(); printf("shrink"); break; }
      case 10: { if (r.rnd(4) == 0) { res = a.clear(); printf("clear"); } else { printf("nop"); } break; }
      case 11: {
        if (shared) { s.reset(); shared = false; printf("unshare"); }
        else { s = a; shared = true; printf("share"); }
        break;
      }
      case 12: { uint32_t i = rand_bit(r, scale); uint32_t e = clamp_end(i, rand_len(r)); res = b.add_range(i, e); printf("b.add_range %u %u", i, e); break; }
      case 13: { uint32_t i = rand_bit(r, scale); res = b.add_bit(i); printf("b.add_bit %u", i); break; }
      case 14: {
        // The first commit of a builder into an empty dynamic BitSet goes to
        // assign_words(), which can crash upstream (see above): skipped.
        if (!a._d.sso() && a.segment_count() == 0) { printf("builder_skip"); break; }
        BLBitSetBuilder builder(&a);
        uint32_t base = rand_bit(r, scale);
        uint32_t n = r.rnd(6) + 1;
        printf("builder %u:", base);
        for (uint32_t i = 0; i < n; i++) {
          uint32_t bit = base + r.rnd(1500);
          if (bit == 0xFFFFFFFFu) bit = 0;
          res |= builder.add_bit(bit);
          printf(" %u", bit);
        }
        uint32_t rs = base + r.rnd(1500);
        uint32_t re = clamp_end(rs, r.rnd(700));
        res |= builder.add_range(rs, re);
        res |= builder.commit();
        printf(" range %u-%u", rs, re);
        break;
      }
      case 15: { uint32_t n = rand_bit(r, scale); res = a.truncate(n); printf("truncate %u", n); break; }
      case 16: { res = a.assign_deep(b); printf("assign_deep"); break; }
      case 17: { uint32_t i = rand_bit(r, scale) / 32u; uint32_t k = r.rnd(14) + 1; gen_words(r, w, k); if (assign_words_crashes(b, i, w, k)) { printf("b.assign_words_skip %u %u", i, k); } else { res = b.assign_words(i, w, k); printf("b.assign_words %u %u", i, k); } break; }
      case 18: { uint32_t i = rand_bit(r, scale); uint32_t e = clamp_end(i, r.rnd(2000000) + 1); res = a.add_range(i, e); printf("add_range %u %u", i, e); break; }
      case 19: { uint32_t i = rand_bit(r, scale); uint32_t e = clamp_end(i, r.rnd(2000000) + 1); res = a.clear_range(i, e); printf("clear_range %u %u", i, e); break; }
      default: { res = b.assign(a); printf("b.assign"); break; }
    }

    printf(" -> %u", res);
    dump_bit_set_state(a);
    dump_bit_set_queries(r, scale, a, b);
  }
}

// Specific cases (upstream bugs kept by the port).
static void run_cases() {
  printf("=== cases\n");
  {
    // has_bits_in_range() reads the info word of a 96-bit SSO BitArray.
    BLBitArray ba;
    ba.resize(96);
    printf("sso96_zero_has_bits_in_range %d\n", ba.has_bits_in_range(0, 96));
  }
  {
    // Modifying a shared dynamic BitArray loses its content.
    BLBitArray ba;
    bl_bit_array_reserve(&ba, 1000);
    for (int i = 0; i < 64; i++) ba.append_bit(true);
    BLBitArray copy(ba);
    ba.set_bit(3);
    printf("shared_small_set_bit sso=%d size=%u card=%u copy=%u\n", ba._d.sso(), ba.size(), ba.cardinality(), copy.cardinality());

    BLBitArray big;
    for (int i = 0; i < 200; i++) big.append_bit(true);
    BLBitArray copy2(big);
    big.clear_bit(3);
    printf("shared_big_clear_bit sso=%d size=%u card=%u copy=%u\n", big._d.sso(), big.size(), big.cardinality(), copy2.cardinality());
  }
  {
    // assign_words() on a mutable dynamic BitArray makes it empty.
    BLBitArray ba;
    ba.resize(1000);
    uint32_t w[3] = {1, 2, 3};
    ba.assign_words(w, 3);
    printf("dynamic_assign_words sso=%d size=%u card=%u\n", ba._d.sso(), ba.size(), ba.cardinality());
  }
  {
    // reserve() of the C++ wrapper calls bl_bit_array_resize().
    BLBitArray ba;
    ba.reserve(1000);
    printf("wrapper_reserve size=%u\n", ba.size());
  }
  {
    // chop() of a shared dynamic BitSet makes it empty.
    BLBitSet s;
    for (int i = 0; i < 10000; i += 3) s.add_bit(uint32_t(i));
    BLBitSet t(s);
    s.chop(100, 5000);
    printf("shared_chop sso=%d card=%u segs=%u copy=%u\n", s._d.sso(), s.cardinality(), s.segment_count(), t.cardinality());
  }
}

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  run_cases();
  run_bit_array(1, 500, 300);
  run_bit_array(2, 500, 3000);
  run_bit_array(3, 300, 100);
  run_bit_set(11, 450, 300);
  run_bit_set(12, 450, 5000);
  run_bit_set(13, 450, 300000);
  run_bit_set(14, 350, 0);
  run_bit_set(15, 350, 2000);
  return 0;
}
