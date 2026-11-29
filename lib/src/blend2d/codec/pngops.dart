// Port of blend2d/codec/pngops_p.h and pngops.cpp (`bl::Png::Ops`): the
// PNG inverse filter.
//
// Upstream selects SSE2/AVX/ASIMD implementations (pngopssimdimpl_p.h) at
// runtime when available; they produce the same output as the reference
// implementation (which pngopssimdimpl_test.cpp verifies). Dart has no SIMD
// for this, so every `inverse_filter[bpp]` entry is the reference
// implementation `inverse_filter_impl()`.

import 'dart:typed_data';

import '../core/result.dart';
import '../core/runtime.dart';

const int kFilterTypeNone = 0;
const int kFilterTypeSub = 1;
const int kFilterTypeUp = 2;
const int kFilterTypeAvg = 3;
const int kFilterTypePaeth = 4;
const int kFilterTypeCount = 5;

/// A synthetic filter used reverse-filter implementation.
const int kFilterTypeAvg0 = 5;

// bl::Png::Ops - Utilities
// ========================

/// `simplify_filter_of_first_row()` - returns a simplified filter of the
/// first PNG row, because no prior row exists at that point. This is the
/// only function that can replace AVG filter with `AVG0`.
int simplifyFilterOfFirstRow(int filter) {
  const int kReplacement = (kFilterTypeNone << 0) | // None  -> None
      (kFilterTypeSub << 4) | // Sub   -> Sub
      (kFilterTypeNone << 8) | // Up    -> None
      (kFilterTypeAvg0 << 12) | // Avg   -> Avg0 (Special-Case)
      (kFilterTypeSub << 16); // Paeth -> Sub
  return (kReplacement >> (filter * 4)) & 0xF;
}

/// `apply_sum_filter()` - performs PNG sum filter and casts to byte.
int applySumFilter(int a, int b) => (a + b) & 0xFF;

/// `apply_avg_filter()` - performs PNG average filter.
int applyAvgFilter(int a, int b) => (a + b) >> 1;

/// `apply_paeth_filter()` - upstream's optimized PNG Paeth filter (see
/// pngops_p.h for its derivation).
int applyPaethFilter(int a, int b, int c) {
  final int threshold = c * 3 - (a + b);
  final int minAB = a < b ? a : b;
  final int maxAB = a < b ? b : a;
  final int t0 = maxAB > threshold ? c : minAB;
  final int t1 = threshold > minAB ? t0 : maxAB;
  return t1;
}

// bl::Png::Ops - Function Table
// =============================

/// `InverseFilterFunc` - [p] is the index of the first filter byte of the
/// image in [data].
typedef InverseFilterFunc = BLResult Function(
    Uint8List data, int p, int bpp, int bpl, int h);

/// `FunctionTable` - optimized PNG functions.
final class FunctionTable {
  final List<InverseFilterFunc?> inverseFilter =
      List<InverseFilterFunc?>.filled(9, null);
}

/// `func_table`.
final FunctionTable funcTable = FunctionTable();

// bl::Png::Ops - Inverse Filter
// ==============================

/// `inverse_filter_impl()`.
BLResult inverseFilterImpl(Uint8List data, int p, int bpp, int bpl, int h) {
  assert(bpp > 0);
  assert(bpl > 1);
  assert(h > 0);

  int y = h;
  int u = -1;

  // Subtract one BYTE that is used to store the `filter` ID - it's always
  // processed and not part of pixel data.
  bpl--;

  // First row uses a special filter that doesn't access the previous row,
  // which is assumed to contain all zeros.
  int filterType = data[p++];

  if (filterType >= kFilterTypeCount) {
    filterType = kFilterTypeNone;
  }

  filterType = simplifyFilterOfFirstRow(filterType);

  for (;;) {
    int i;

    switch (filterType) {
      case kFilterTypeSub:
        for (i = bpl - bpp; i != 0; i--, p++) {
          data[p + bpp] = (data[p + bpp] + data[p]) & 0xFF;
        }

        p += bpp;

      case kFilterTypeUp:
        assert(u >= 0);
        for (i = bpl; i != 0; i--, p++, u++) {
          data[p] = (data[p] + data[u]) & 0xFF;
        }

      case kFilterTypeAvg:
        assert(u >= 0);
        for (i = 0; i < bpp; i++) {
          data[p + i] = (data[p + i] + (data[u + i] >> 1)) & 0xFF;
        }

        u += bpp;
        for (i = bpl - bpp; i != 0; i--, p++, u++) {
          data[p + bpp] = (data[p + bpp] + ((data[p] + data[u]) >> 1)) & 0xFF;
        }

        p += bpp;

      case kFilterTypePaeth:
        assert(u >= 0);
        for (i = 0; i < bpp; i++) {
          data[p + i] = (data[p + i] + data[u + i]) & 0xFF;
        }

        for (i = bpl - bpp; i != 0; i--, p++, u++) {
          // `apply_paeth_filter(p[0], u[bpp], u[0])` (inlined).
          final int a = data[p];
          final int b = data[u + bpp];
          final int c = data[u];
          final int threshold = c * 3 - (a + b);
          final int minAB = a < b ? a : b;
          final int maxAB = a < b ? b : a;
          final int t0 = maxAB > threshold ? c : minAB;
          final int t1 = threshold > minAB ? t0 : maxAB;
          data[p + bpp] = (data[p + bpp] + t1) & 0xFF;
        }

        p += bpp;

      case kFilterTypeAvg0:
        for (i = bpl - bpp; i != 0; i--, p++) {
          data[p + bpp] = (data[p + bpp] + (data[p] >> 1)) & 0xFF;
        }

        p += bpp;

      case kFilterTypeNone:
      default:
        p += bpl;
    }

    if (--y == 0) {
      break;
    }

    u = p - bpl;
    filterType = data[p++];

    if (filterType >= kFilterTypeCount) {
      filterType = kFilterTypeNone;
    }
  }

  return BLResultCode.kSuccess;
}

/// `init_func_table_ref()`.
void initFuncTableRef(FunctionTable ft) {
  ft.inverseFilter[1] = inverseFilterImpl;
  ft.inverseFilter[2] = inverseFilterImpl;
  ft.inverseFilter[3] = inverseFilterImpl;
  ft.inverseFilter[4] = inverseFilterImpl;
  ft.inverseFilter[6] = inverseFilterImpl;
  ft.inverseFilter[8] = inverseFilterImpl;
}

/// `init_func_table()` - initializes optimized PNG functions (the reference
/// implementation, see the file comment).
void initFuncTable(BLRuntimeContext rt) {
  initFuncTableRef(funcTable);
}
