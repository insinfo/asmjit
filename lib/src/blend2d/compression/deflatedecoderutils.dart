/// Port of blend2d/compression/deflatedecoderutils_p.h
/// (`bl::Compression::Deflate::DecoderUtils`, `DecoderBits`): helpers that
/// extract fields of decode entries and bits of the bit-buffer.
///
/// `BLBitWord` is 64-bit here (a Dart `int`, also on 32-bit hosts), so the
/// decoder always follows upstream's 64-bit code paths. `DecoderBits` is not
/// a class: its `bit_word` and `bit_length` live in local variables of the
/// decode loops and the operations are written inline, with these notes:
///
///   - `refill_byte(b)`: `bitWord |= b << bitLength; bitLength += 8`;
///     `can_refill_byte()` is `bitLength < 56`.
///   - `refill_bit_word(w)`: `bitWord |= w << (bitLength & 63)`, returns
///     `(~bitLength >> 3) & 7` and sets `bitLength |= 56`.
///   - `consumed(n)`: `bitWord >>>= n; bitLength -= n`; `consumed(entry)`
///     shifts by `entry & 63` and subtracts the whole entry value (only the
///     low 6 bits of `bitLength` are meaningful in the fast loops, which end
///     with `fix_length_after_fast_loop()`: `bitLength &= 63`).
///   - `overflown()`: `bitLength > 64` as `size_t`, i.e. negative or > 64.
///
/// The `ScalarCopyContext`/`SimdCopyContext` match copies (register
/// repeat/rotate tricks that write up to 31 scratch bytes past the match)
/// are replaced by [copyMatch], which writes exactly the match bytes; the
/// bytes past the decoded size are scratch in upstream too.
library;

import 'dart:typed_data';

/// Shifts and sizes of packed decode entry values (`DecodeEntry`).
///
/// A decode entry is a `uint32_t` (an element of a [Uint32List] table).
abstract final class DecodeEntry {
  // All Entries
  // -----------

  /// Entry Full length (including extra) bit-offset.
  static const int kFullLengthOffset = 0;

  /// Entry Full length (including extra) bit-length.
  static const int kFullLengthNBits = 8;

  /// Entry Base length (excluding extra) bit-offset.
  static const int kBaseLengthOffset = 28;

  /// Entry Base length (excluding extra) bit-length.
  static const int kBaseLengthNBits = 4;

  /// Entry payload bit-offset (shared between offset, length, and sub-table
  /// handling).
  static const int kPayloadOffset = 8;

  /// Entry payload bit-length (shared between offset, length, and sub-table
  /// handling).
  static const int kPayloadNBits = 15;

  static const int kEndOfBlockInvalidFlag = 1 << 23;
  static const int kEndOfBlockFlag = 1 << 24;
  static const int kOffOrLenFlag = 1 << 25;
  static const int kOffAndLenFlag = 1 << 26;
  static const int kLiteralFlag = 1 << 27;

  // Precode Entry
  // -------------

  /// Precode value bit-offset.
  static const int kPrecodeValueOffset = 8;

  /// Precode value bit-length (only 5 bits used)
  static const int kPrecodeValueNBits = 8;

  /// Precode repeat bit-offset.
  static const int kPrecodeRepeatOffset = 16;

  /// Precode repeat bit-length (only 4 bits used).
  static const int kPrecodeRepeatNBits = 8;

  // Offset Entry
  // ------------

  /// Base offset value bit-offset in decode entry.
  static const int kOffsetBaseValueOffset = 8;

  /// Base offset value bit-size in decode entry.
  static const int kOffsetBaseValueNBits = 15;

  // LitLen Entry
  // ------------

  /// Literal count offset (3 bits at this offset).
  static const int kLiteralCountOffset = 6;

  /// Literal bit-offset in a sub-table.
  static const int kSubTableLiteralOffset = 8;

  /// Literal bit-length in a sub-table
  static const int kSubTableLiteralNBits = 8;
}

/// `mask32(n)`: `(1u << n) - 1u`.
@pragma('vm:prefer-inline')
int mask32(int n) => (1 << n) - 1;

/// `extract_n(src, n)`: the low [n] bits of the low 32 bits of [src].
@pragma('vm:prefer-inline')
int extractN(int src, int n) => src & ((1 << n) - 1) & 0xFFFFFFFF;

/// `extract_entry(src, entry)`: the low `entry & 63` bits of [src].
@pragma('vm:prefer-inline')
int extractEntry(int src, int entry) =>
    src & ((1 << (entry & 63)) - 1) & 0xFFFFFFFF;

/// `is_literal()`.
@pragma('vm:prefer-inline')
bool isLiteral(int e) => (e & DecodeEntry.kLiteralFlag) != 0;

/// `is_off_or_len()`.
@pragma('vm:prefer-inline')
bool isOffOrLen(int e) => (e & DecodeEntry.kOffOrLenFlag) != 0;

/// `is_off_and_len()`.
@pragma('vm:prefer-inline')
bool isOffAndLen(int e) => (e & DecodeEntry.kOffAndLenFlag) != 0;

/// `is_end_of_block()`.
@pragma('vm:prefer-inline')
bool isEndOfBlock(int e) => (e & DecodeEntry.kEndOfBlockFlag) != 0;

/// `is_end_of_block_invalid()`.
@pragma('vm:prefer-inline')
bool isEndOfBlockInvalid(int e) =>
    (e & DecodeEntry.kEndOfBlockInvalidFlag) != 0;

/// `base_length()`.
@pragma('vm:prefer-inline')
int baseLength(int e) => (e >>> DecodeEntry.kBaseLengthOffset) & 0xF;

/// `full_length()`.
@pragma('vm:prefer-inline')
int fullLength(int e) => e & 0xFF;

/// `raw_payload()`: 16 bits at the payload offset.
@pragma('vm:prefer-inline')
int rawPayload(int e) => (e >>> DecodeEntry.kPayloadOffset) & 0xFFFF;

/// `payload_field()`: 15 bits at the payload offset.
@pragma('vm:prefer-inline')
int payloadField(int e) => (e >>> DecodeEntry.kPayloadOffset) & 0x7FFF;

/// `precode_value()`.
@pragma('vm:prefer-inline')
int precodeValue(int e) => (e >>> DecodeEntry.kPrecodeValueOffset) & 0xFF;

/// `precode_repeat()`.
@pragma('vm:prefer-inline')
int precodeRepeat(int e) => (e >>> DecodeEntry.kPrecodeRepeatOffset) & 0xFF;

/// `extract_extra()`.
@pragma('vm:prefer-inline')
int extractExtra(int src, int e) => extractEntry(src, e) >>> baseLength(e);

/// Copies a DEFLATE match: [length] bytes from `dstPtr - offset` to
/// [dstPtr] of [dst], byte by byte semantics (the source may overlap the
/// destination when `offset < length`).
@pragma('vm:prefer-inline')
void copyMatch(Uint8List dst, int dstPtr, int offset, int length) {
  var src = dstPtr - offset;
  if (offset >= length) {
    if (length <= 16) {
      final end = dstPtr + length;
      while (dstPtr != end) {
        dst[dstPtr++] = dst[src++];
      }
    } else {
      dst.setRange(dstPtr, dstPtr + length, dst, src);
    }
  } else if (offset == 1) {
    dst.fillRange(dstPtr, dstPtr + length, dst[src]);
  } else if (length <= 32) {
    final end = dstPtr + length;
    while (dstPtr != end) {
      dst[dstPtr++] = dst[src++];
    }
  } else {
    // The bytes at [src, dstPtr + n) repeat with a period of `offset`, so
    // each copy can take twice as many bytes as the previous one.
    var chunk = offset;
    var remaining = length;
    while (remaining > 0) {
      final n = chunk < remaining ? chunk : remaining;
      dst.setRange(dstPtr, dstPtr + n, dst, src);
      dstPtr += n;
      remaining -= n;
      chunk += n;
    }
  }
}
