// Port of blend2d/codec/pngops_p.h and pngops.cpp (`bl::Png::Ops`): the
// PNG inverse filter.
//
// Upstream selects SSE2/AVX/ASIMD implementations (pngopssimdimpl_p.h) at
// runtime when available; they produce the same output as the reference
// implementation (which pngopssimdimpl_test.cpp verifies). The port has the
// reference implementation `inverse_filter_impl()` and an optimized scalar
// one ([inverseFilterOpt], SWAR), which `init_func_table()` selects.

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

// bl::Png::Ops - Inverse Filter (Optimized)
// =========================================
//
// The role of upstream's SIMD implementations (pngopssimdimpl_p.h): the same
// output as `inverse_filter_impl()` (test/blend2d/codec_fastpaths_test.dart
// compares both like upstream's pngopssimdimpl_test.cpp), faster in Dart:
//
//   - Up: 8 bytes per step (bytewise additions of 64-bit words read through
//     a [ByteData] view; the result is stored byte by byte, as `ByteData`
//     setters are dispatched calls in AOT code - `ByteData` has a modifiable
//     and an unmodifiable implementation - while the getters are inlined).
//   - Sub, Avg, Paeth with 1 to 4 bytes per pixel: the bytes of the previous
//     pixel are kept in locals, one per channel (independent dependency
//     chains), and the Paeth predictor is computed without branches.
//   - Other pixel sizes (16-bit samples, which the decoder refuses): byte
//     loops.

const int _kLo7x8 = 0x7F7F7F7F7F7F7F7F;
const int _kHi1x8 = ~_kLo7x8;

/// Bytewise `(x + y) & 0xFF` of two 64-bit words.
@pragma('vm:prefer-inline')
int _addBytes64(int x, int y) =>
    ((x & _kLo7x8) + (y & _kLo7x8)) ^ ((x ^ y) & _kHi1x8);

/// [applyPaethFilter] without branches (the same selections done with sign
/// masks).
@pragma('vm:prefer-inline')
int _paeth(int a, int b, int c) {
  final int threshold = c + (c << 1) - (a + b);
  final int d = a - b;
  final int s = d & (d >> 63); // min(a - b, 0)
  final int minAB = b + s;
  final int maxAB = a - s;
  // maxAB > threshold ? c : minAB
  final int t0 = minAB ^ ((c ^ minAB) & ((threshold - maxAB) >> 63));
  // threshold > minAB ? t0 : maxAB
  return maxAB ^ ((t0 ^ maxAB) & ((minAB - threshold) >> 63));
}

/// `inverse_filter_impl()` computed with the optimized row functions (see
/// the section comment).
BLResult inverseFilterOpt(Uint8List data, int p, int bpp, int bpl, int h) {
  assert(bpp > 0);
  assert(bpl > 1);
  assert(h > 0);

  final ByteData view = ByteData.sublistView(data);
  int y = h;
  int u = -1;

  bpl--;

  int filterType = data[p++];
  if (filterType >= kFilterTypeCount) {
    filterType = kFilterTypeNone;
  }
  filterType = simplifyFilterOfFirstRow(filterType);

  for (;;) {
    switch (filterType) {
      case kFilterTypeSub:
        switch (bpp) {
          case 1:
            _rowSub1(data, p, bpl);
          case 2:
            _rowSub2(data, p, bpl);
          case 3:
            _rowSub3(data, p, bpl);
          case 4:
            _rowSub4(data, p, bpl);
          default:
            _rowSubN(data, p, bpp, bpl);
        }
      case kFilterTypeUp:
        _rowUp(data, view, p, u, bpl);
      case kFilterTypeAvg:
        switch (bpp) {
          case 1:
            _rowAvg1(data, p, u, bpl);
          case 2:
            _rowAvg2(data, p, u, bpl);
          case 3:
            _rowAvg3(data, p, u, bpl);
          case 4:
            _rowAvg4(data, p, u, bpl);
          default:
            _rowAvgN(data, p, u, bpp, bpl);
        }
      case kFilterTypePaeth:
        switch (bpp) {
          case 1:
            _rowPaeth1(data, p, u, bpl);
          case 2:
            _rowPaeth2(data, p, u, bpl);
          case 3:
            _rowPaeth3(data, p, u, bpl);
          case 4:
            _rowPaeth4(data, p, u, bpl);
          default:
            _rowPaethN(data, p, u, bpp, bpl);
        }
      case kFilterTypeAvg0:
        _rowAvg0(data, p, bpp, bpl);
      default:
        break;
    }
    p += bpl;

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

void _rowUp(Uint8List data, ByteData view, int p, int u, int bpl) {
  final int end = p + bpl;
  int q = p;
  int w = u;
  for (; q + 8 <= end; q += 8, w += 8) {
    final int v = _addBytes64(
        view.getUint64(q, Endian.little), view.getUint64(w, Endian.little));
    data[q + 7] = v >>> 56;
    data[q] = v;
    data[q + 1] = v >>> 8;
    data[q + 2] = v >>> 16;
    data[q + 3] = v >>> 24;
    data[q + 4] = v >>> 32;
    data[q + 5] = v >>> 40;
    data[q + 6] = v >>> 48;
  }
  for (; q < end; q++, w++) {
    data[q] = data[q] + data[w];
  }
}

void _rowSub1(Uint8List data, int p, int bpl) {
  final int end = p + bpl;
  int a0 = data[p];
  for (int q = p + 1; q < end; q += 1) {
    a0 = (data[q] + a0) & 0xFF;
    data[q] = a0;
  }
}

void _rowAvg1(Uint8List data, int p, int u, int bpl) {
  final int end = p + bpl;
  int a0 = (data[p] + (data[u] >> 1)) & 0xFF;
  data[p] = a0;
  for (int q = p + 1, w = u + 1; q < end; q += 1, w += 1) {
    a0 = (data[q] + ((a0 + data[w]) >> 1)) & 0xFF;
    data[q] = a0;
  }
}

void _rowPaeth1(Uint8List data, int p, int u, int bpl) {
  final int end = p + bpl;
  int c0 = data[u];
  int a0 = (data[p] + c0) & 0xFF;
  data[p] = a0;
  for (int q = p + 1, w = u + 1; q < end; q += 1, w += 1) {
    final int b0 = data[w];
    a0 = (data[q] + _paeth(a0, b0, c0)) & 0xFF;
    data[q] = a0;
    c0 = b0;
  }
}

void _rowSub2(Uint8List data, int p, int bpl) {
  final int end = p + bpl;
  int a0 = data[p];
  int a1 = data[p + 1];
  for (int q = p + 2; q < end; q += 2) {
    a0 = (data[q] + a0) & 0xFF;
    a1 = (data[q + 1] + a1) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
  }
}

void _rowAvg2(Uint8List data, int p, int u, int bpl) {
  final int end = p + bpl;
  int a0 = (data[p] + (data[u] >> 1)) & 0xFF;
  int a1 = (data[p + 1] + (data[u + 1] >> 1)) & 0xFF;
  data[p] = a0;
  data[p + 1] = a1;
  for (int q = p + 2, w = u + 2; q < end; q += 2, w += 2) {
    a0 = (data[q] + ((a0 + data[w]) >> 1)) & 0xFF;
    a1 = (data[q + 1] + ((a1 + data[w + 1]) >> 1)) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
  }
}

void _rowPaeth2(Uint8List data, int p, int u, int bpl) {
  final int end = p + bpl;
  int c0 = data[u];
  int c1 = data[u + 1];
  int a0 = (data[p] + c0) & 0xFF;
  int a1 = (data[p + 1] + c1) & 0xFF;
  data[p] = a0;
  data[p + 1] = a1;
  for (int q = p + 2, w = u + 2; q < end; q += 2, w += 2) {
    final int b0 = data[w];
    final int b1 = data[w + 1];
    a0 = (data[q] + _paeth(a0, b0, c0)) & 0xFF;
    a1 = (data[q + 1] + _paeth(a1, b1, c1)) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
    c0 = b0;
    c1 = b1;
  }
}

void _rowSub3(Uint8List data, int p, int bpl) {
  final int end = p + bpl;
  int a0 = data[p];
  int a1 = data[p + 1];
  int a2 = data[p + 2];
  for (int q = p + 3; q < end; q += 3) {
    a0 = (data[q] + a0) & 0xFF;
    a1 = (data[q + 1] + a1) & 0xFF;
    a2 = (data[q + 2] + a2) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
    data[q + 2] = a2;
  }
}

void _rowAvg3(Uint8List data, int p, int u, int bpl) {
  final int end = p + bpl;
  int a0 = (data[p] + (data[u] >> 1)) & 0xFF;
  int a1 = (data[p + 1] + (data[u + 1] >> 1)) & 0xFF;
  int a2 = (data[p + 2] + (data[u + 2] >> 1)) & 0xFF;
  data[p] = a0;
  data[p + 1] = a1;
  data[p + 2] = a2;
  for (int q = p + 3, w = u + 3; q < end; q += 3, w += 3) {
    a0 = (data[q] + ((a0 + data[w]) >> 1)) & 0xFF;
    a1 = (data[q + 1] + ((a1 + data[w + 1]) >> 1)) & 0xFF;
    a2 = (data[q + 2] + ((a2 + data[w + 2]) >> 1)) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
    data[q + 2] = a2;
  }
}

void _rowPaeth3(Uint8List data, int p, int u, int bpl) {
  final int end = p + bpl;
  int c0 = data[u];
  int c1 = data[u + 1];
  int c2 = data[u + 2];
  int a0 = (data[p] + c0) & 0xFF;
  int a1 = (data[p + 1] + c1) & 0xFF;
  int a2 = (data[p + 2] + c2) & 0xFF;
  data[p] = a0;
  data[p + 1] = a1;
  data[p + 2] = a2;
  for (int q = p + 3, w = u + 3; q < end; q += 3, w += 3) {
    final int b0 = data[w];
    final int b1 = data[w + 1];
    final int b2 = data[w + 2];
    a0 = (data[q] + _paeth(a0, b0, c0)) & 0xFF;
    a1 = (data[q + 1] + _paeth(a1, b1, c1)) & 0xFF;
    a2 = (data[q + 2] + _paeth(a2, b2, c2)) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
    data[q + 2] = a2;
    c0 = b0;
    c1 = b1;
    c2 = b2;
  }
}

void _rowSub4(Uint8List data, int p, int bpl) {
  final int end = p + bpl;
  int a0 = data[p];
  int a1 = data[p + 1];
  int a2 = data[p + 2];
  int a3 = data[p + 3];
  for (int q = p + 4; q < end; q += 4) {
    a0 = (data[q] + a0) & 0xFF;
    a1 = (data[q + 1] + a1) & 0xFF;
    a2 = (data[q + 2] + a2) & 0xFF;
    a3 = (data[q + 3] + a3) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
    data[q + 2] = a2;
    data[q + 3] = a3;
  }
}

void _rowAvg4(Uint8List data, int p, int u, int bpl) {
  final int end = p + bpl;
  int a0 = (data[p] + (data[u] >> 1)) & 0xFF;
  int a1 = (data[p + 1] + (data[u + 1] >> 1)) & 0xFF;
  int a2 = (data[p + 2] + (data[u + 2] >> 1)) & 0xFF;
  int a3 = (data[p + 3] + (data[u + 3] >> 1)) & 0xFF;
  data[p] = a0;
  data[p + 1] = a1;
  data[p + 2] = a2;
  data[p + 3] = a3;
  for (int q = p + 4, w = u + 4; q < end; q += 4, w += 4) {
    a0 = (data[q] + ((a0 + data[w]) >> 1)) & 0xFF;
    a1 = (data[q + 1] + ((a1 + data[w + 1]) >> 1)) & 0xFF;
    a2 = (data[q + 2] + ((a2 + data[w + 2]) >> 1)) & 0xFF;
    a3 = (data[q + 3] + ((a3 + data[w + 3]) >> 1)) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
    data[q + 2] = a2;
    data[q + 3] = a3;
  }
}

void _rowPaeth4(Uint8List data, int p, int u, int bpl) {
  final int end = p + bpl;
  int c0 = data[u];
  int c1 = data[u + 1];
  int c2 = data[u + 2];
  int c3 = data[u + 3];
  int a0 = (data[p] + c0) & 0xFF;
  int a1 = (data[p + 1] + c1) & 0xFF;
  int a2 = (data[p + 2] + c2) & 0xFF;
  int a3 = (data[p + 3] + c3) & 0xFF;
  data[p] = a0;
  data[p + 1] = a1;
  data[p + 2] = a2;
  data[p + 3] = a3;
  for (int q = p + 4, w = u + 4; q < end; q += 4, w += 4) {
    final int b0 = data[w];
    final int b1 = data[w + 1];
    final int b2 = data[w + 2];
    final int b3 = data[w + 3];
    a0 = (data[q] + _paeth(a0, b0, c0)) & 0xFF;
    a1 = (data[q + 1] + _paeth(a1, b1, c1)) & 0xFF;
    a2 = (data[q + 2] + _paeth(a2, b2, c2)) & 0xFF;
    a3 = (data[q + 3] + _paeth(a3, b3, c3)) & 0xFF;
    data[q] = a0;
    data[q + 1] = a1;
    data[q + 2] = a2;
    data[q + 3] = a3;
    c0 = b0;
    c1 = b1;
    c2 = b2;
    c3 = b3;
  }
}

void _rowSubN(Uint8List data, int p, int bpp, int bpl) {
  final int end = p + bpl;
  for (int q = p + bpp; q < end; q++) {
    data[q] = data[q] + data[q - bpp];
  }
}

void _rowAvgN(Uint8List data, int p, int u, int bpp, int bpl) {
  final int end = p + bpl;
  for (int i = 0; i < bpp; i++) {
    data[p + i] = data[p + i] + (data[u + i] >> 1);
  }
  for (int q = p + bpp, w = u + bpp; q < end; q++, w++) {
    data[q] = data[q] + ((data[q - bpp] + data[w]) >> 1);
  }
}

void _rowAvg0(Uint8List data, int p, int bpp, int bpl) {
  final int end = p + bpl;
  for (int q = p + bpp; q < end; q++) {
    data[q] = data[q] + (data[q - bpp] >> 1);
  }
}

void _rowPaethN(Uint8List data, int p, int u, int bpp, int bpl) {
  final int end = p + bpl;
  for (int i = 0; i < bpp; i++) {
    data[p + i] = data[p + i] + data[u + i];
  }
  for (int q = p + bpp, w = u + bpp; q < end; q++, w++) {
    data[q] = data[q] + _paeth(data[q - bpp], data[w], data[w - bpp]);
  }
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

/// `init_func_table_opt()` - the optimized implementation (the role of
/// upstream's `init_func_table_sse2()`, `_avx()` and `_asimd()`).
void initFuncTableOpt(FunctionTable ft) {
  ft.inverseFilter[1] = inverseFilterOpt;
  ft.inverseFilter[2] = inverseFilterOpt;
  ft.inverseFilter[3] = inverseFilterOpt;
  ft.inverseFilter[4] = inverseFilterOpt;
  ft.inverseFilter[6] = inverseFilterOpt;
  ft.inverseFilter[8] = inverseFilterOpt;
}

/// `init_func_table()` - initializes optimized PNG functions.
void initFuncTable(BLRuntimeContext rt) {
  initFuncTableOpt(funcTable);
}
