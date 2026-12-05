/// Port of blend2d/compression/deflatedecoderfast_p.h,
/// deflatedecoderfastimpl_p.h, deflatedecoderfast.cpp and
/// deflatedecoderfast_avx2.cpp (`bl::Compression::Deflate::Fast`): the fast
/// Huffman decode loop used while both buffers have enough room for many
/// iterations without bounds checks. The AVX2 variant is the same code
/// compiled for AVX2, so there is a single Dart function.
library;

import 'dart:typed_data';

import 'deflatedecoder.dart';
import 'deflatedecoderutils.dart';

/// `sizeof(CopyContext::Register)` of `ScalarCopyContext`.
const int kCopyRegSize = 8;

/// `kScalarRepeatMultiply` (deflatedecoderutils.cpp, 64-bit targets): the
/// multipliers that repeat the first `offset` bytes of a word.
final Int64List kScalarRepeatMultiply = Int64List.fromList(const <int>[
  //_7_6_5_4_3_2_1_0
  0,
  0x0101010101010101,
  0x0001000100010001,
  0x0001000001000001,
  0x0000000100000001,
  0x0000010000000001,
  0x0001000000000001,
  0x0100000000000001,
]);

// Offset 1, 2, and 4 are simple rotates, offsets 3, 5, 6, 7 need special
// care:
//   offset=3: [BBAACCBB|AACCBBAA] (L=08 R=16) => [AACCBBAA|CCBBAACC]
//   offset=5: [CCBBAAEE|DDCCBBAA] (L=16 R=24) => [AAEEDDCC|BBAAEEDD]
//   offset=6: [BBAAFFEE|DDCCBBAA] (L=32 R=16) => [DDCCBBAA|FFEEDDCC]
//   offset=7: [AAGGFFEE|DDCCBBAA] (L=48 R=08) => [BBAAGGFF|EEDDCCBB]

/// `kScalarRotatePredicateL`.
final Uint8List kScalarRotatePredicateL =
    Uint8List.fromList(const <int>[0, 0, 0, 8, 0, 16, 32, 48]);

/// `kScalarRotatePredicateR`.
final Uint8List kScalarRotatePredicateR =
    Uint8List.fromList(const <int>[0, 0, 0, 16, 0, 24, 16, 8]);

/// `DecoderFastStatus`.
abstract final class DecoderFastStatus {
  static const int kOk = 0;
  static const int kBlockDone = 1;
  static const int kInvalidData = 2;
}

// Must be powers of 2 so we can divide easily from raw buffer lengths to
// calculate `safe_iters`. We definitely want extra safety here and to
// actually be more strict than necessary.
const int kSrcBytesPerIter = 8;
const int kDstBytesPerIter = 8;

const int kDstCopyBytesPerIter = 16;

const int kSrcBytesPerIterShift = 3;
const int kDstBytesPerIterShift = 3;

/// Scratch - extra size that must always be available to perform a single
/// iteration (`sizeof(BLBitWord) * 2`).
const int kSrcMinScratch = 8 * 2;

/// `kMaxMatchLen + kDstCopyBytesPerIter * 2`.
const int kDstMinScratch = 258 + kDstCopyBytesPerIter * 2;

// Scratch aligned to iteration count and shifted the same way as dst/src
// counters.
const int kSrcMinScratchShifted =
    (kSrcMinScratch + kSrcBytesPerIter - 1) >> kSrcBytesPerIterShift;
const int kDstMinScratchShifted =
    (kDstMinScratch + kDstBytesPerIter - 1) >> kDstBytesPerIterShift;

const int kMinimumFastIterationCount = 20;

const int kMinimumFastDstBuffer =
    kDstMinScratch + kDstBytesPerIter * kMinimumFastIterationCount;
const int kMinimumFastSrcBuffer =
    kSrcMinScratch + kSrcBytesPerIter * kMinimumFastIterationCount;

/// `decode_impl()`: decodes from [src] (`src_ptr..src_end`, indices of the
/// view) to [dst] (`dst_ptr..dst_end`, the decoded output starts at index 0)
/// and returns a [DecoderFastStatus]; the positions where it stopped are
/// returned in [Decoder.fastDstPtr] and [Decoder.fastSrcPtr], the bit-buffer
/// in [Decoder.bitWord] and [Decoder.bitLength].
///
/// Like upstream, literals are stored as unaligned 32-bit words and matches
/// are copied with registers (`CopyContext`), writing scratch bytes past the
/// decoded output (the safe iteration count keeps them inside the buffer).
/// Upstream uses `SimdCopyContext` (16-byte vectors) on SSSE3/AArch64 and
/// `ScalarCopyContext` (8-byte words) elsewhere; both write the same match
/// bytes, the Dart version uses `ScalarCopyContext`.
///
/// DEVIATION (upstream bug): upstream indexes the offset subtable with the
/// 16-bit `raw_payload()` of the main offset entry. For the invalid offset
/// symbols 30 and 31 (`kEndOfBlockFlag | kEndOfBlockInvalidFlag`) the payload
/// has bit 15 set, so upstream reads `offset_decode_table[0x8000 + bits]`,
/// far outside the 594-entry table (undefined behavior; the tail loops use
/// the 15-bit `payload_field()` and report invalid data). Here the index is
/// masked to 15 bits, like the litlen subtable index of the same loop, which
/// makes the lookup return the invalid entry itself (reported as invalid
/// data, as by the tail loops).
///
/// Unaligned stores of 8-byte words ([_store64]) are made through an aligned
/// [Uint64List] view of [dst] (`ByteData` setters are dispatched calls in AOT
/// code, while the getters are inlined); they also write the rest of the
/// next aligned word, which stays inside the scratch area that the safe
/// iteration count reserves (at most 23 bytes past the end of a match, the
/// scratch is 32). A [dst] not aligned to 8 bytes in its buffer (not made by
/// `ByteArray`) is left to the tail loops of the caller.
int decodeFast(Decoder ctx, Uint8List dst, int dstPtr, int dstEnd, ByteData src,
    int srcPtr, int srcEnd) {
  var bitWord = ctx.bitWord;
  var bitLength = ctx.bitLength;

  if ((dst.offsetInBytes & 7) != 0) {
    ctx.fastDstPtr = dstPtr;
    ctx.fastSrcPtr = srcPtr;
    return DecoderFastStatus.kOk;
  }

  final tables = ctx.tables;
  final litlenTable = tables.litlenDecodeTable;
  final offsetTable = tables.offsetDecodeTable;
  final dstView = ByteData.sublistView(dst);
  final dstWords = dst.buffer.asUint64List(dst.offsetInBytes, dst.length >> 3);

  final litlenTableMask = mask32(ctx.litlenFastTableBits);
  final offsetTableMask = mask32(ctx.offsetTableInfo.tableBits);

  var status = DecoderFastStatus.kOk;

  outer:
  for (;;) {
    // Destination and source pointer conditions:
    //  - at least one full refill and 8 additional bytes must be available
    //    to enter the fast loop.
    //  - at least one full match must be possible for decoding one entry
    //    (thus `kMaxMatchLen + kDstBytesPerIter`).
    final srcRemainingIters = (srcEnd - srcPtr) >> kSrcBytesPerIterShift;
    final dstRemainingIters = (dstEnd - dstPtr) >> kDstBytesPerIterShift;

    // We can write up to kDstBytesPerIter bytes + one full match each
    // iteration - if more bytes are written, safe_iters is recalculated.
    final a = srcRemainingIters - kSrcMinScratchShifted;
    final b = dstRemainingIters - kDstMinScratchShifted;
    var safeIters = a < b ? a : b;

    // NOTE: If safe_iters is low it will keep jumping to FastLoop_Restart
    // too often, sometimes even after each iteration, so we really want a
    // reasonable number of iterations to execute before recalculating.
    if (safeIters <= kMinimumFastIterationCount) {
      break;
    }

    bitWord |= src.getUint64(srcPtr, Endian.little) << (bitLength & 63);
    srcPtr += (~bitLength >> 3) & 7;
    bitLength |= 56;

    // Decode one entry ahead here.
    var entry = litlenTable[bitWord & litlenTableMask];

    while (safeIters > 0) {
      var refillData = src.getUint64(srcPtr, Endian.little);

      bitWord |= refillData << (bitLength & 63);
      srcPtr += (~bitLength >> 3) & 7;
      bitLength |= 56;
      var payload = rawPayload(entry);

      if (isLiteral(entry)) {
        bitWord >>>= entry & 63;
        bitLength -= entry;
        var entryIndex = bitWord & litlenTableMask;

        final litBits = entry & 0xFF;
        var litCount = litBits >> 6;

        entry = litlenTable[entryIndex];

        if (isLiteral(entry)) {
          bitWord >>>= entry & 63;
          bitLength -= entry;
          entryIndex = bitWord & litlenTableMask;

          payload = (payload + ((entry >>> 8) << (litCount * 8))) & 0xFFFFFFFF;
          litCount += (entry & 0xFF) >> 6;
          entry = litlenTable[entryIndex];

          _store64(dstWords, dstPtr, payload);
          dstPtr += litCount;

          safeIters--;
          continue;
        } else {
          _store64(dstWords, dstPtr, payload & 0xFFFF);
          dstPtr += litCount;
          payload = rawPayload(entry);
        }
      }

      var length = payload + extractExtra(bitWord, entry);

      if (!isOffOrLen(entry)) {
        final prevBits = bitWord;
        entry = litlenTable[length & 0x7FFF];

        payload = rawPayload(entry);
        refillData = src.getUint64(srcPtr, Endian.little);

        bitWord >>>= entry & 63;
        bitLength -= entry;
        bitWord |= refillData << (bitLength & 63);
        srcPtr += (~bitLength >> 3) & 7;
        bitLength |= 56;

        if (isLiteral(entry)) {
          entry = litlenTable[bitWord & litlenTableMask];
          dst[dstPtr++] = payload & 0xFF;

          safeIters--;
          continue;
        }

        if (isEndOfBlock(entry)) {
          status = !isEndOfBlockInvalid(entry)
              ? DecoderFastStatus.kBlockDone
              : DecoderFastStatus.kInvalidData;
          break outer;
        }

        length = payload + extractExtra(prevBits, entry);
      } else {
        bitWord >>>= entry & 63;
        bitLength -= entry;
      }

      entry = offsetTable[bitWord & offsetTableMask];
      var offset = rawPayload(entry) + extractExtra(bitWord, entry);

      if (!isOffOrLen(entry)) {
        // DEVIATION: masked to 15 bits (see the function documentation).
        entry = offsetTable[offset & 0x7FFF];
        offset = rawPayload(entry) + extractExtra(bitWord, entry);

        if (isEndOfBlock(entry)) {
          status = DecoderFastStatus.kInvalidData;
          break outer;
        }
      }

      final dstSize = dstPtr;
      bitWord >>>= entry & 63;
      bitLength -= entry;

      if (offset > dstSize) {
        status = DecoderFastStatus.kInvalidData;
        break outer;
      }

      var matchPtr = dstPtr - offset;
      var r0 = dstView.getInt64(matchPtr, Endian.little);

      var copyPtr = dstPtr;
      dstPtr += length;

      safeIters -= (length + (kDstBytesPerIter - 1)) ~/ kDstBytesPerIter;

      // `ScalarCopyContext` (8-byte registers).
      if (offset >= kCopyRegSize) {
        _store64(dstWords, copyPtr, r0);

        r0 = dstView.getInt64(matchPtr + kCopyRegSize, Endian.little);
        entry = litlenTable[bitWord & litlenTableMask];
        matchPtr += kCopyRegSize * 2;

        _store64(dstWords, copyPtr + kCopyRegSize, r0);
        copyPtr += kCopyRegSize * 2;

        while (copyPtr < dstPtr) {
          r0 = dstView.getInt64(matchPtr, Endian.little);
          _store64(dstWords, copyPtr, r0);

          r0 = dstView.getInt64(matchPtr + kCopyRegSize, Endian.little);
          matchPtr += kCopyRegSize * 2;

          _store64(dstWords, copyPtr + kCopyRegSize, r0);
          copyPtr += kCopyRegSize * 2;
        }
      } else {
        // `init_repeat()` + `repeat()`.
        r0 =
            (r0 & (-1 >>> (64 - (offset * 8)))) * kScalarRepeatMultiply[offset];

        // `init_rotate()`.
        final rotateLeft = kScalarRotatePredicateL[offset];
        final rotateRight = kScalarRotatePredicateR[offset];
        entry = litlenTable[bitWord & litlenTableMask];

        _store64(dstWords, copyPtr, r0);
        copyPtr += kCopyRegSize;

        while (copyPtr < dstPtr) {
          // `rotate()`.
          r0 = (r0 >>> rotateRight) | (r0 << rotateLeft);
          _store64(dstWords, copyPtr, r0);
          copyPtr += kCopyRegSize;
        }
      }
    }
  }

  // `fix_length_after_fast_loop()` + `store_state()`.
  ctx.bitWord = bitWord;
  ctx.bitLength = bitLength & 63;
  ctx.fastDstPtr = dstPtr;
  ctx.fastSrcPtr = srcPtr;
  return status;
}

/// Stores the 8 bytes of [v] at the byte index [a] of the buffer viewed by
/// [words] and zeroes the bytes after them up to the end of the next aligned
/// word (see [decodeFast]).
@pragma('vm:prefer-inline')
void _store64(Uint64List words, int a, int v) {
  final int i = a >> 3;
  final int sh = (a & 7) << 3;
  words[i] = (words[i] & ((1 << sh) - 1)) | (v << sh);
  // `v >>> (64 - sh)`, 0 when `sh == 0`.
  words[i + 1] = (v >>> 1) >>> (63 - sh);
}
