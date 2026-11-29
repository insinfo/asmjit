// Port of blend2d/support/memops_p.h (bl::MemOps).
//
// Upstream reads and writes integers through (possibly unaligned) pointers;
// the port takes a `Uint8List` and a byte offset instead. `LE`/`BE` select
// the byte order, `a`/`u` (aligned/unaligned) variants of upstream are the
// same function in Dart (typed data has no alignment requirement for byte
// access). Values are returned as unsigned (`U*`) or sign-extended (`I*`)
// Dart ints; 64-bit values use the two's complement Dart int.
//
// The fill/copy helpers work on any `List<T>` (typed lists included);
// `copyForwardInlineT`/`copyBackwardInlineT` keep upstream's element by
// element semantics (which differ from `memmove` when ranges overlap).

import 'dart:typed_data';

/// `bl::MemOps`.
abstract final class MemOps {
  static int readU8(Uint8List p, int o) => p[o];

  static int readI8(Uint8List p, int o) => p[o].toSigned(8);

  // 16-bit
  static int readU16LE(Uint8List p, int o) => p[o] | (p[o + 1] << 8);
  static int readU16BE(Uint8List p, int o) => (p[o] << 8) | p[o + 1];
  static int readI16LE(Uint8List p, int o) => readU16LE(p, o).toSigned(16);
  static int readI16BE(Uint8List p, int o) => readU16BE(p, o).toSigned(16);

  static int readU16uLE(Uint8List p, int o) => readU16LE(p, o);
  static int readU16uBE(Uint8List p, int o) => readU16BE(p, o);
  static int readU16aLE(Uint8List p, int o) => readU16LE(p, o);
  static int readU16aBE(Uint8List p, int o) => readU16BE(p, o);
  static int readI16uLE(Uint8List p, int o) => readI16LE(p, o);
  static int readI16uBE(Uint8List p, int o) => readI16BE(p, o);
  static int readI16aLE(Uint8List p, int o) => readI16LE(p, o);
  static int readI16aBE(Uint8List p, int o) => readI16BE(p, o);

  // 24-bit
  static int readU24uLE(Uint8List p, int o) =>
      p[o] | (p[o + 1] << 8) | (p[o + 2] << 16);
  static int readU24uBE(Uint8List p, int o) =>
      (p[o] << 16) | (p[o + 1] << 8) | p[o + 2];

  // 32-bit
  static int readU32LE(Uint8List p, int o) =>
      p[o] | (p[o + 1] << 8) | (p[o + 2] << 16) | (p[o + 3] << 24);
  static int readU32BE(Uint8List p, int o) =>
      (p[o] << 24) | (p[o + 1] << 16) | (p[o + 2] << 8) | p[o + 3];
  static int readI32LE(Uint8List p, int o) => readU32LE(p, o).toSigned(32);
  static int readI32BE(Uint8List p, int o) => readU32BE(p, o).toSigned(32);

  static int readU32uLE(Uint8List p, int o) => readU32LE(p, o);
  static int readU32uBE(Uint8List p, int o) => readU32BE(p, o);
  static int readU32aLE(Uint8List p, int o) => readU32LE(p, o);
  static int readU32aBE(Uint8List p, int o) => readU32BE(p, o);
  static int readI32uLE(Uint8List p, int o) => readI32LE(p, o);
  static int readI32uBE(Uint8List p, int o) => readI32BE(p, o);
  static int readI32aLE(Uint8List p, int o) => readI32LE(p, o);
  static int readI32aBE(Uint8List p, int o) => readI32BE(p, o);

  // 64-bit
  static int readU64LE(Uint8List p, int o) =>
      readU32LE(p, o) | (readU32LE(p, o + 4) << 32);
  static int readU64BE(Uint8List p, int o) =>
      (readU32BE(p, o) << 32) | readU32BE(p, o + 4);

  static int readU64uLE(Uint8List p, int o) => readU64LE(p, o);
  static int readU64uBE(Uint8List p, int o) => readU64BE(p, o);
  static int readU64aLE(Uint8List p, int o) => readU64LE(p, o);
  static int readU64aBE(Uint8List p, int o) => readU64BE(p, o);
  static int readI64uLE(Uint8List p, int o) => readU64LE(p, o);
  static int readI64uBE(Uint8List p, int o) => readU64BE(p, o);

  // Native (little endian) aliases.
  static int readU16u(Uint8List p, int o) => readU16LE(p, o);
  static int readU16a(Uint8List p, int o) => readU16LE(p, o);
  static int readI16u(Uint8List p, int o) => readI16LE(p, o);
  static int readI16a(Uint8List p, int o) => readI16LE(p, o);
  static int readU32u(Uint8List p, int o) => readU32LE(p, o);
  static int readU32a(Uint8List p, int o) => readU32LE(p, o);
  static int readI32u(Uint8List p, int o) => readI32LE(p, o);
  static int readI32a(Uint8List p, int o) => readI32LE(p, o);
  static int readU64u(Uint8List p, int o) => readU64LE(p, o);
  static int readU64a(Uint8List p, int o) => readU64LE(p, o);
  static int readI64u(Uint8List p, int o) => readU64LE(p, o);
  static int readI64a(Uint8List p, int o) => readU64LE(p, o);

  static void writeU8(Uint8List p, int o, int x) => p[o] = x & 0xFF;
  static void writeI8(Uint8List p, int o, int x) => p[o] = x & 0xFF;

  static void writeU16LE(Uint8List p, int o, int x) {
    p[o] = x & 0xFF;
    p[o + 1] = (x >> 8) & 0xFF;
  }

  static void writeU16BE(Uint8List p, int o, int x) {
    p[o] = (x >> 8) & 0xFF;
    p[o + 1] = x & 0xFF;
  }

  static void writeU24uLE(Uint8List p, int o, int v) {
    p[o] = v & 0xFF;
    p[o + 1] = (v >> 8) & 0xFF;
    p[o + 2] = (v >> 16) & 0xFF;
  }

  static void writeU24uBE(Uint8List p, int o, int v) {
    p[o] = (v >> 16) & 0xFF;
    p[o + 1] = (v >> 8) & 0xFF;
    p[o + 2] = v & 0xFF;
  }

  static void writeU32LE(Uint8List p, int o, int x) {
    p[o] = x & 0xFF;
    p[o + 1] = (x >> 8) & 0xFF;
    p[o + 2] = (x >> 16) & 0xFF;
    p[o + 3] = (x >> 24) & 0xFF;
  }

  static void writeU32BE(Uint8List p, int o, int x) {
    p[o] = (x >> 24) & 0xFF;
    p[o + 1] = (x >> 16) & 0xFF;
    p[o + 2] = (x >> 8) & 0xFF;
    p[o + 3] = x & 0xFF;
  }

  static void writeU64LE(Uint8List p, int o, int x) {
    writeU32LE(p, o, x);
    writeU32LE(p, o + 4, x >>> 32);
  }

  static void writeU64BE(Uint8List p, int o, int x) {
    writeU32BE(p, o, x >>> 32);
    writeU32BE(p, o + 4, x);
  }

  static void writeU16uLE(Uint8List p, int o, int x) => writeU16LE(p, o, x);
  static void writeU16uBE(Uint8List p, int o, int x) => writeU16BE(p, o, x);
  static void writeU16aLE(Uint8List p, int o, int x) => writeU16LE(p, o, x);
  static void writeU16aBE(Uint8List p, int o, int x) => writeU16BE(p, o, x);
  static void writeI16uLE(Uint8List p, int o, int x) => writeU16LE(p, o, x);
  static void writeI16uBE(Uint8List p, int o, int x) => writeU16BE(p, o, x);
  static void writeI16aLE(Uint8List p, int o, int x) => writeU16LE(p, o, x);
  static void writeI16aBE(Uint8List p, int o, int x) => writeU16BE(p, o, x);
  static void writeU32uLE(Uint8List p, int o, int x) => writeU32LE(p, o, x);
  static void writeU32uBE(Uint8List p, int o, int x) => writeU32BE(p, o, x);
  static void writeU32aLE(Uint8List p, int o, int x) => writeU32LE(p, o, x);
  static void writeU32aBE(Uint8List p, int o, int x) => writeU32BE(p, o, x);
  static void writeI32uLE(Uint8List p, int o, int x) => writeU32LE(p, o, x);
  static void writeI32uBE(Uint8List p, int o, int x) => writeU32BE(p, o, x);
  static void writeI32aLE(Uint8List p, int o, int x) => writeU32LE(p, o, x);
  static void writeI32aBE(Uint8List p, int o, int x) => writeU32BE(p, o, x);
  static void writeU64uLE(Uint8List p, int o, int x) => writeU64LE(p, o, x);
  static void writeU64uBE(Uint8List p, int o, int x) => writeU64BE(p, o, x);
  static void writeU64aLE(Uint8List p, int o, int x) => writeU64LE(p, o, x);
  static void writeU64aBE(Uint8List p, int o, int x) => writeU64BE(p, o, x);
  static void writeI64uLE(Uint8List p, int o, int x) => writeU64LE(p, o, x);
  static void writeI64uBE(Uint8List p, int o, int x) => writeU64BE(p, o, x);
  static void writeI64aLE(Uint8List p, int o, int x) => writeU64LE(p, o, x);
  static void writeI64aBE(Uint8List p, int o, int x) => writeU64BE(p, o, x);

  // Native (little endian) aliases.
  static void writeU16u(Uint8List p, int o, int x) => writeU16LE(p, o, x);
  static void writeU16a(Uint8List p, int o, int x) => writeU16LE(p, o, x);
  static void writeI16u(Uint8List p, int o, int x) => writeU16LE(p, o, x);
  static void writeI16a(Uint8List p, int o, int x) => writeU16LE(p, o, x);
  static void writeU32u(Uint8List p, int o, int x) => writeU32LE(p, o, x);
  static void writeU32a(Uint8List p, int o, int x) => writeU32LE(p, o, x);
  static void writeI32u(Uint8List p, int o, int x) => writeU32LE(p, o, x);
  static void writeI32a(Uint8List p, int o, int x) => writeU32LE(p, o, x);
  static void writeU64u(Uint8List p, int o, int x) => writeU64LE(p, o, x);
  static void writeU64a(Uint8List p, int o, int x) => writeU64LE(p, o, x);
  static void writeI64u(Uint8List p, int o, int x) => writeU64LE(p, o, x);
  static void writeI64a(Uint8List p, int o, int x) => writeU64LE(p, o, x);

  /// `fill_inline_t(dst, pattern, count)`.
  static void fillInlineT<T>(List<T> dst, int dstIndex, T pattern, int count) {
    for (int i = 0; i < count; i++) {
      dst[dstIndex + i] = pattern;
    }
  }

  /// `fill_small_t()`.
  static void fillSmallT<T>(List<T> dst, int dstIndex, T pattern, int count) =>
      fillInlineT(dst, dstIndex, pattern, count);

  /// `fill_small()` (bytes).
  static void fillSmall(Uint8List dst, int dstIndex, int pattern, int count) =>
      dst.fillRange(dstIndex, dstIndex + count, pattern & 0xFF);

  /// `copy_forward_inline_t(dst, src, count)`.
  static void copyForwardInlineT<T>(
      List<T> dst, int dstIndex, List<T> src, int srcIndex, int count) {
    for (int i = 0; i < count; i++) {
      dst[dstIndex + i] = src[srcIndex + i];
    }
  }

  /// `copy_backward_inline_t(dst, src, count)`.
  static void copyBackwardInlineT<T>(
      List<T> dst, int dstIndex, List<T> src, int srcIndex, int count) {
    int i = count;
    while (i != 0) {
      i--;
      dst[dstIndex + i] = src[srcIndex + i];
    }
  }

  /// `copy_forward_and_zero_t(dst, src, count)` (integer lists).
  static void copyForwardAndZeroT(
      List<int> dst, int dstIndex, List<int> src, int srcIndex, int count) {
    for (int i = 0; i < count; i++) {
      final int item = src[srcIndex + i];
      src[srcIndex + i] = 0;
      dst[dstIndex + i] = item;
    }
  }

  /// `copy_small(dst, src, n)` (bytes, forward copy like `rep movsb`).
  static void copySmall(
          Uint8List dst, int dstIndex, Uint8List src, int srcIndex, int n) =>
      copyForwardInlineT<int>(dst, dstIndex, src, srcIndex, n);

  /// `memmove()` on bytes.
  static void memmove(
      Uint8List dst, int dstIndex, Uint8List src, int srcIndex, int n) {
    if (n != 0) dst.setRange(dstIndex, dstIndex + n, src, srcIndex);
  }

  /// `combine<CombineOp>(dst, src, count)`.
  static void combine(List<int> dst, int dstIndex, List<int> src, int srcIndex,
      int count, int Function(int a, int b) op) {
    for (int i = 0; i < count; i++) {
      dst[dstIndex + i] = op(dst[dstIndex + i], src[srcIndex + i]);
    }
  }

  /// `combine_small<CombineOp>()`.
  static void combineSmall(List<int> dst, int dstIndex, List<int> src,
          int srcIndex, int count, int Function(int a, int b) op) =>
      combine(dst, dstIndex, src, srcIndex, count, op);

  /// `test_small_t(p, count, value)`.
  static bool testSmallT<T>(List<T> p, int index, int count, T value) {
    for (int i = 0; i < count; i++) {
      if (p[index + i] != value) return false;
    }
    return true;
  }
}
