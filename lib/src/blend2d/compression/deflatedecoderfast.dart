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
/// Upstream stores literals with unaligned 32-bit stores and copies matches
/// with 16-byte registers, writing scratch bytes past the decoded output
/// (the safe iteration count keeps them inside the buffer); the Dart version
/// stores the same literal words and copies exactly the match bytes.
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
int decodeFast(Decoder ctx, Uint8List dst, int dstPtr, int dstEnd, ByteData src,
    int srcPtr, int srcEnd) {
  var bitWord = ctx.bitWord;
  var bitLength = ctx.bitLength;

  final tables = ctx.tables;
  final litlenTable = tables.litlenDecodeTable;
  final offsetTable = tables.offsetDecodeTable;
  final dstView = ByteData.sublistView(dst);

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

          dstView.setUint32(dstPtr, payload, Endian.little);
          dstPtr += litCount;

          safeIters--;
          continue;
        } else {
          dstView.setUint16(dstPtr, payload & 0xFFFF, Endian.little);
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

      copyMatch(dst, dstPtr, offset, length);
      dstPtr += length;

      safeIters -= (length + (kDstBytesPerIter - 1)) ~/ kDstBytesPerIter;
      entry = litlenTable[bitWord & litlenTableMask];
    }
  }

  // `fix_length_after_fast_loop()` + `store_state()`.
  ctx.bitWord = bitWord;
  ctx.bitLength = bitLength & 63;
  ctx.fastDstPtr = dstPtr;
  ctx.fastSrcPtr = srcPtr;
  return status;
}
