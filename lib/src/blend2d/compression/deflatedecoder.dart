/// Port of blend2d/compression/deflatedecoder_p.h and deflatedecoder.cpp
/// (`bl::Compression::Deflate::Decoder`): a streaming DEFLATE/ZLIB decoder.
///
/// Some parts of the upstream decoder are based on libdeflate's design (the
/// decode table building comes from libdeflate, the fast literal-pair table
/// and the streaming state machine are Blend2D's own); see the comments in
/// the upstream source for the details.
///
/// The decoder follows upstream's 64-bit target paths (`BLBitWord` is a Dart
/// 64-bit `int` on every host): the fast loop of deflatedecoderfastimpl_p.h
/// ([decodeFast] in deflatedecoderfast.dart), then the optimized tail loop,
/// then the safe tail loop. The 32-bit only state
/// `kDecompressHuffmanInterruptedMatch` is unreachable, exactly as upstream
/// on 64-bit targets.
library;

import 'dart:typed_data';

import '../core/result.dart';
import 'bytearray.dart';
import 'deflatedecoderfast.dart';
import 'deflatedecoderutils.dart';
import 'deflatedefs.dart';

/// Deflate decoder state (`DecoderState`).
abstract final class DecoderState {
  static const int kDecompressHuffmanBlock = 0;
  static const int kCopyUncompressedBlock = 1;
  static const int kDecompressHuffmanInterruptedMatch = 2;
  static const int kZlibHeader = 3;
  static const int kBlockHeader = 4;
  static const int kUncompressedHeader = 5;
  static const int kStaticHuffmanHeader = 6;
  static const int kDynamicHuffmanHeader = 7;
  static const int kDynamicHuffmanPreCodeLens = 8;
  static const int kDynamicHuffmanLitLenOffsetCodes = 9;
  static const int kDone = 10;
  static const int kInvalid = 11;
}

/// Deflate decoder flags (`DecoderFlags`).
abstract final class DecoderFlags {
  /// No flags.
  static const int kNone = 0;

  /// Decompressing a final block (after the block ends the decompression is
  /// done).
  static const int kFinalBlock = 0x01;

  /// Static Huffman tables are active, which means they don't have to be
  /// recreated in case that additional static Huffman block is encountered
  /// immediately after the previous block. This idea comes originally from
  /// libdeflate.
  static const int kStaticTableActive = 0x02;

  static const int kOptimizedTableActive = 0x04;
}

/// Deflate decoder options that can be set by users (`DecoderOptions`).
abstract final class DecoderOptions {
  /// No options.
  static const int kNone = 0;

  /// The output buffer has enough capacity for the decoded stream, thus the
  /// decoder should never realloc.
  static const int kNeverReallocOutputBuffer = 0x01;
}

// Number of "fast" bits we use for each of the Deflate Huffman codes, along
// with their corresponding ENOUGH values, which represent the size of each
// table including all subtables (ENOUGH values were computed using the
// utility program 'enough' from Zlib).

/// For the precode, we use `kDecoderPrecodeTableBits == 7` since this is the
/// maximum precode codeword length. This avoids ever needing subtables.
const int kDecoderPrecodeTableBits = 7;

/// `./enough 19 7 7`.
const int kDecoderPrecodeTableEntries = 128;

/// LitLen table bits - subtables are rarely needed.
const int kDecoderLitLenTableBits = 11;

/// `./enough 288 11 15`.
const int kDecoderLitLenTableEntries = 2342;

/// Offset table bits.
const int kDecoderOffsetTableBits = 9;

/// `./enough 32 9 15`.
const int kDecoderOffsetTableEntries = 594;

/// `DecodeTables`.
///
/// Upstream keeps `precode_lens`, `lens` + `precode_decode_table` and
/// `litlen_decode_table` in a union; nothing observable depends on the
/// aliasing (each array is fully consumed before the next one is written),
/// so only `precode_lens`/`lens` share storage here.
final class DecodeTables {
  final Uint8List lens =
      Uint8List(kNumLitLenSymbols + kNumOffsetSymbols + kMaxLensOverrun);
  late final Uint8List precodeLens =
      Uint8List.sublistView(lens, 0, kNumPrecodeSymbols);
  final Uint32List precodeDecodeTable = Uint32List(kDecoderPrecodeTableEntries);
  final Uint32List litlenDecodeTable = Uint32List(kDecoderLitLenTableEntries);
  final Uint32List offsetDecodeTable = Uint32List(kDecoderOffsetTableEntries);
}

/// Information of a decode table that the decoder can take advantage of
/// (`DecodeTableInfo`).
final class DecodeTableInfo {
  /// The number of table bits (table size in bits) - if this value is 0 the
  /// table is invalid.
  final int tableBits;

  /// Maximum codeword bit-length.
  final int maxCodeLen;

  /// Mask of lengths of all symbols below 256 (used to build a multi-literal
  /// table metadata).
  final int literalMask;

  const DecodeTableInfo(this.tableBits, this.maxCodeLen, this.literalMask);

  static const DecodeTableInfo invalid = DecodeTableInfo(0, 0, 0);
}

// bl::Compression::Deflate - Constants
// ====================================

int _precodeEntry(int value, int repeat, int extra) =>
    (value << DecodeEntry.kPrecodeValueOffset) |
    (repeat << DecodeEntry.kPrecodeRepeatOffset) |
    (extra << DecodeEntry.kFullLengthOffset);

/// Static part of pre-code entries (the pre-code decode table never has
/// subtables) (`kPrecodeDecodeResults`).
final Uint32List kPrecodeDecodeResults = Uint32List.fromList(<int>[
  for (var i = 0; i < 16; i++) _precodeEntry(i, 1, 0),
  _precodeEntry(16, 3, 2),
  _precodeEntry(17, 3, 3),
  _precodeEntry(18, 11, 7),
]);

int _lenEntry(int base, int extra) =>
    (base << DecodeEntry.kPayloadOffset) |
    (extra << DecodeEntry.kFullLengthOffset) |
    DecodeEntry.kOffOrLenFlag;

const List<int> _kLengthBase = <int>[
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, //
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
];

const List<int> _kLengthExtra = <int>[
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, //
  3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
];

const List<int> _kOffsetBase = <int>[
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, //
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, //
  16385, 24577
];

const List<int> _kOffsetExtra = <int>[
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, //
  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
];

/// Literals+Length decode entries (`kLitLenDecodeResults`).
final Uint32List kLitLenDecodeResults = Uint32List.fromList(<int>[
  // Literal entries.
  for (var i = 0; i < 256; i++)
    (i << DecodeEntry.kPayloadOffset) |
        (1 << DecodeEntry.kLiteralCountOffset) |
        DecodeEntry.kLiteralFlag,
  // End of block entry.
  DecodeEntry.kEndOfBlockFlag,
  // Length entries.
  for (var i = 0; i < 29; i++) _lenEntry(_kLengthBase[i], _kLengthExtra[i]),
  // These two entries are invalid - if they appear in a bit-stream the
  // decoder should stop and report invalid data.
  DecodeEntry.kEndOfBlockFlag | DecodeEntry.kEndOfBlockInvalidFlag,
  DecodeEntry.kEndOfBlockFlag | DecodeEntry.kEndOfBlockInvalidFlag,
]);

/// Offset decode entries (`kOffsetDecodeResults`).
final Uint32List kOffsetDecodeResults = Uint32List.fromList(<int>[
  for (var i = 0; i < 30; i++) _lenEntry(_kOffsetBase[i], _kOffsetExtra[i]),
  // These two entries are invalid - if they appear in a bit-stream the
  // decoder should stop and report invalid data.
  DecodeEntry.kEndOfBlockFlag | DecodeEntry.kEndOfBlockInvalidFlag,
  DecodeEntry.kEndOfBlockFlag | DecodeEntry.kEndOfBlockInvalidFlag,
]);

// bl::Compression::Deflate - Decode Table Building
// ================================================

/// `make_top_entry()`.
@pragma('vm:prefer-inline')
int _makeTopEntry(int entry, int length) {
  // Base value is an entry without any flags used to build entries.
  var baseLength = length << DecodeEntry.kBaseLengthOffset;
  final fullLength = length << DecodeEntry.kFullLengthOffset;

  if (isEndOfBlock(entry)) {
    baseLength = 0;
  }

  return (entry + (fullLength | baseLength)) & 0xFFFFFFFF;
}

/// `make_sub_link()`.
@pragma('vm:prefer-inline')
int _makeSubLink(int startIndex, int baseLength, int fullLength) =>
    (baseLength << DecodeEntry.kBaseLengthOffset) |
    (fullLength << DecodeEntry.kFullLengthOffset) |
    (startIndex << DecodeEntry.kPayloadOffset);

/// `make_sub_entry()`.
@pragma('vm:prefer-inline')
int _makeSubEntry(int entry, int length) {
  // Base value is an entry without any flags used to build entries.
  final baseLength = length << DecodeEntry.kBaseLengthOffset;
  final fullLength = length << DecodeEntry.kFullLengthOffset;

  return ((entry & 0xFFFFFF3F) + fullLength + baseLength) & 0xFFFFFFFF;
}

/// Decode table type (`DecodeTableType`).
abstract final class DecodeTableType {
  static const int kPrecode = 0;
  static const int kLitLen = 1;
  static const int kOffset = 2;
}

final Uint32List _lenCounts = Uint32List(kMaxCodeWordLen + 1);
final Uint32List _offsets = Uint32List(kMaxCodeWordLen + 1);
final Uint16List _sortedSymsData = Uint16List(kMaxSymbolCount);

/// `build_decode_table()`: builds a table for fast decoding of symbols from
/// a Huffman code. As input, this function takes the codeword length of each
/// symbol which may be used in the code ([numSyms] lengths of [lens] at
/// [lensOffset]). As output, it produces a decode table for the canonical
/// Huffman code described by the codeword lengths. The decode table is built
/// with the assumption that it will be indexed with bit reversed codewords,
/// where the low-order bit is the first bit of the codeword. This format is
/// used for all Huffman codes in DEFLATE.
///
/// Returns [DecodeTableInfo.invalid] (`table_bits == 0`) if the codeword
/// lengths do not form a valid Huffman code.
DecodeTableInfo buildDecodeTable(
    Uint32List decodeTable,
    Uint8List lens,
    int lensOffset,
    int numSyms,
    Uint32List decodeResults,
    int maxTableBits,
    int maxCodewordLen,
    int tableType) {
  // Count how many codewords have each length, including 0.
  final lenCounts = _lenCounts;
  lenCounts.fillRange(0, kMaxCodeWordLen + 1, 0);
  var lenMask = 0;
  var literalMask = 0;

  for (var sym = 0; sym < numSyms; sym++) {
    final len = lens[lensOffset + sym];
    lenCounts[len]++;

    lenMask |= 1 << len;

    if (sym < 256) {
      literalMask |= 1 << len;
    }
  }
  literalMask &= ~1;

  // Determine the actual maximum codeword length that was used, and decrease
  // table_bits to it if allowed.
  final usedMaxLen = (lenMask | 1).bitLength; // `32 - clz(len_mask | 1)`.
  if (usedMaxLen < maxCodewordLen) maxCodewordLen = usedMaxLen;
  var tableBits = maxTableBits < maxCodewordLen ? maxTableBits : maxCodewordLen;
  if (tableBits < 1) tableBits = 1;

  // Sort the symbols primarily by increasing codeword length and secondarily
  // by increasing symbol value; or equivalently by their codewords in
  // lexicographic order, since a canonical code is assumed.
  //
  // For efficiency, also compute 'codespace_used' in the same pass over
  // `len_counts[]` used to build `offsets[]` for sorting.
  final offsets = _offsets;
  offsets[0] = 0;
  offsets[1] = lenCounts[0];

  // codespace used out of '2^max_codeword_len'.
  var codespaceUsed = 0;
  {
    var len = 1;
    for (; len < maxCodewordLen; len++) {
      offsets[len + 1] = offsets[len] + lenCounts[len];
      codespaceUsed = (codespaceUsed << 1) + lenCounts[len];
    }
    codespaceUsed = (codespaceUsed << 1) + lenCounts[len];
  }

  final sortedSymsData = _sortedSymsData;
  for (var sym = 0; sym < numSyms; sym++) {
    final len = lens[lensOffset + sym];
    sortedSymsData[offsets[len]++] = sym;
  }

  // Skip unused symbols.
  var sortedSyms = offsets[0];

  // lens[] is done being used, so we can write to decode_table[] now.

  // Overfull code?
  if (codespaceUsed > (1 << maxCodewordLen)) {
    return DecodeTableInfo.invalid;
  }

  // Incomplete code?
  if (codespaceUsed < (1 << maxCodewordLen)) {
    // The DEFLATE RFC explicitly allows the offset code to be incomplete in
    // two cases: a code containing just 1 codeword, if that codeword has
    // length 1; and a code containing no codewords. Note: the list of offset
    // codeword lengths is always non-empty, but lengths of 0 don't count as
    // codewords.
    //
    // The RFC doesn't say whether the same cases are allowed for the litlen
    // and pre-codes. It's actually impossible for no symbols to be used from
    // these codes; however, it's technically possible for only one symbol to
    // be used. Zlib allows 1 codeword for the litlen code, but not the
    // pre-code. The RFC also doesn't say whether, when there is 1 codeword,
    // that codeword is '0' or '1'. zlib uses '0'.
    final tableSize = 1 << tableBits;
    int firstEntry;
    final invalidEntry = _makeTopEntry(
        DecodeEntry.kEndOfBlockFlag | DecodeEntry.kEndOfBlockInvalidFlag, 1);

    if (codespaceUsed == 0) {
      // Only allow empty code to be used with offset table, like Zlib does.
      // Precode and LitLen tables must use at least one symbol each.
      if (tableType != DecodeTableType.kOffset) {
        return DecodeTableInfo.invalid;
      }

      firstEntry = invalidEntry;
    } else {
      // Allow codes with a single used symbol for litlen and offset tables,
      // but not for the precode table.
      if (tableType == DecodeTableType.kPrecode) {
        return DecodeTableInfo.invalid;
      }

      if (codespaceUsed != (1 << (maxCodewordLen - 1)) || lenCounts[1] != 1) {
        return DecodeTableInfo.invalid;
      }

      firstEntry = _makeTopEntry(decodeResults[sortedSymsData[sortedSyms]], 1);
    }

    for (var i = 0; i < tableSize; i += 2) {
      decodeTable[i + 0] = firstEntry;
      decodeTable[i + 1] = invalidEntry;
    }
  } else {
    // The lengths form a complete code. Now, enumerate the codewords in
    // lexicographic order and fill the decode table entries for each one.
    //
    // First, process all codewords with len <= table_bits. Each one gets
    // '2^(table_bits-len)' direct entries in the table.
    //
    // Since DEFLATE uses bit-reversed codewords, these entries aren't
    // consecutive but rather are spaced '2^len' entries apart. To optimize
    // this, we incrementally double the table size. When processing codewords
    // with length 'len', the table is treated as having only '2^len' entries,
    // so each codeword uses just one entry. Then, each time 'len' is
    // incremented, the table size is doubled and the first half is copied to
    // the second half.
    //
    // Note that some entries copied for each table doubling may not have been
    // initialized yet, but it doesn't matter since they're guaranteed to be
    // initialized later (because the Huffman code is complete).

    var codeword = 0; // Current codeword, bit-reversed.
    var len = 1; // Current codeword length in bits.
    int count; // Num codewords remaining with this length.

    while ((count = lenCounts[len]) == 0) {
      len++;
    }

    // End index of current table.
    var curTableEnd = 1 << len;

    done:
    {
      while (len <= tableBits) {
        // Process `count` of codewords with length `len` bits.
        do {
          // Fill the first entry for the current codeword.
          final entry =
              _makeTopEntry(decodeResults[sortedSymsData[sortedSyms++]], len);
          decodeTable[codeword] = entry;

          if (codeword == curTableEnd - 1) {
            // Last codeword (all 1's).
            for (; len < tableBits; len++) {
              decodeTable.setRange(
                  curTableEnd, curTableEnd * 2, decodeTable, 0);
              curTableEnd <<= 1;
            }
            break done;
          }

          // To advance to the lexicographically next codeword in the
          // canonical code, the codeword must be incremented, then 0's must
          // be appended to the codeword as needed to match the next
          // codeword's length.
          //
          // Since the codeword is bit-reversed, appending 0's is a no-op.
          // However, incrementing it is nontrivial. To do so efficiently, find
          // the last (highest order) zero bit in the codeword, set it, and
          // clear any later (higher order) one bits.
          final bit = 1 << ((codeword ^ (curTableEnd - 1)).bitLength - 1);
          codeword &= bit - 1;
          codeword |= bit;
        } while (--count != 0);

        // Advance to the next codeword length.
        do {
          if (++len <= tableBits) {
            decodeTable.setRange(curTableEnd, curTableEnd * 2, decodeTable, 0);
            curTableEnd <<= 1;
          }
        } while ((count = lenCounts[len]) == 0);
      }

      // Process codewords with len > table_bits - these require subtables.
      curTableEnd = 1 << tableBits;

      var subtableStart = 0; // start index of current subtable.
      var subtablePrefix = 0xFFFFFFFF; // codeword prefix of current subtable.
      final tableMask = mask32(tableBits);

      for (;;) {
        // Start a new subtable if the first 'table_bits' bits of the codeword
        // don't match the prefix of the current subtable.
        if ((codeword & tableMask) != subtablePrefix) {
          subtablePrefix = codeword & tableMask;
          subtableStart = curTableEnd;

          // Calculate the subtable length. If the codeword has length
          // 'table_bits + n', then the subtable needs '2^n' entries. But it
          // may need more; if fewer than '2^n' codewords of length
          // 'table_bits + n' remain, then the length will need to be
          // incremented to bring in longer codewords until the subtable can
          // be completely filled. Note that because the Huffman code is
          // complete, it will always be possible to fill the subtable
          // eventually.
          var subtableBits = len - tableBits;
          codespaceUsed = count;

          while (codespaceUsed < (1 << subtableBits)) {
            subtableBits++;
            codespaceUsed =
                (codespaceUsed << 1) + lenCounts[tableBits + subtableBits];
          }

          curTableEnd = subtableStart + (1 << subtableBits);
          // Create the entry that points from the main table to the
          // subtable.
          decodeTable[subtablePrefix] =
              _makeSubLink(subtableStart, tableBits, tableBits + subtableBits);
        }

        // Fill the subtable entries for the current codeword.
        final entry =
            _makeSubEntry(decodeResults[sortedSymsData[sortedSyms++]], len);
        var i = subtableStart + (codeword >>> tableBits);
        final stride = 1 << (len - tableBits);

        do {
          decodeTable[i] = entry;
          i += stride;
        } while (i < curTableEnd);

        // Advance to the next codeword.

        // Last codeword (all 1's)?
        if (codeword == mask32(len)) {
          break;
        }

        final bit = 1 << ((codeword ^ mask32(len)).bitLength - 1);
        codeword &= bit - 1;
        codeword |= bit;

        count--;
        while (count == 0) {
          count = lenCounts[++len];
        }
      }
    }
  }

  return DecodeTableInfo(tableBits, maxCodewordLen, literalMask & 0xFFFF);
}

/// `build_fast_table()`: merges literal pairs into single literal entries
/// (growing a small table up to [kDecoderLitLenTableBits]) and returns the
/// number of bits of the fast table.
int buildFastTable(DecodeTableInfo tableInfo, Uint32List decodeTable) {
  // Fast table bits represents the final "fast" table size in bits (8 -> 256
  // entries, 9 -> 512 entries, etc...).
  var fastTableBits = tableInfo.tableBits;

  // If the table has no literals, don't build a fast table!
  if (tableInfo.literalMask == 0) {
    return fastTableBits;
  }

  final lowest = tableInfo.literalMask | (1 << fastTableBits);
  final minLiteralSize = (lowest & -lowest).bitLength - 1; // ctz.

  if (fastTableBits < kDecoderLitLenTableBits) {
    // If the current table bits is less than maximum table bits then don't
    // grow it so much as we could spend more time building the fast table
    // than actually decoding the Huffman stream.
    var n = fastTableBits + 1;
    if (n < 6) n = 6;
    if (n > kDecoderLitLenTableBits) n = kDecoderLitLenTableBits;
    fastTableBits = n;
  }

  // This is the table mask of a current table.
  var regularTableMask = mask32(tableInfo.tableBits);
  final maxMergeableSize = fastTableBits -
      (minLiteralSize < fastTableBits ? minLiteralSize : fastTableBits);

  final fastTableSize = 1 << fastTableBits;
  var dstIndex = 0;

  do {
    var srcIndex = 0;

    while (srcIndex <= regularTableMask) {
      var decodeEntry = decodeTable[srcIndex++];
      if (isLiteral(decodeEntry)) {
        final litLen = baseLength(decodeEntry);
        decodeEntry = (decodeEntry & 0xFF00FF00) |
            (1 << DecodeEntry.kLiteralCountOffset) |
            litLen;

        if (litLen < maxMergeableSize) {
          final consecutiveEntry =
              decodeTable[(dstIndex >>> litLen) & regularTableMask];
          final consecutiveLength = baseLength(consecutiveEntry);

          if (isLiteral(consecutiveEntry) &&
              litLen + consecutiveLength <= fastTableBits) {
            decodeEntry = (decodeEntry +
                    ((consecutiveEntry & 0xFF00) << 8) +
                    consecutiveLength +
                    (1 << DecodeEntry.kLiteralCountOffset)) &
                0xFFFFFFFF;
          }
        }
      }

      decodeTable[dstIndex++] = decodeEntry;
    }

    regularTableMask = dstIndex - 1;
  } while (dstIndex < fastTableSize);

  return fastTableBits;
}

/// `uint64_t(double)` as AArch64 `fcvtzu` computes it (NaN and negative
/// values convert to 0, too large values saturate), which upstream relies
/// on in the size estimate of `NotEnoughOutputBytes`.
int _doubleToU64(double v) {
  if (v.isNaN || v <= 0) return 0;
  if (v >= 9.2e18) return 0x7FFFFFFFFFFFFFFF;
  return v.toInt();
}

// Actions of the decode state loop (upstream `goto` labels).
const int _kActionContinue = 0;
const int _kActionNotEnoughOutputBytes = 1;
const int _kActionBlockDone = 2;
const int _kActionNotEnoughInputBytes = 3;
const int _kActionErrorInvalidData = 4;

/// Decompression context (`Decoder`).
final class Decoder {
  /// Decoder state - it's stateful to support data streaming (`_state`).
  int state = 0;

  /// Decoder flags - for example last block flag (`_flags`).
  int flags = 0;

  /// Decoder options (`_options`).
  int options = 0;

  /// Current bit-buffer data (always persisted to support streaming)
  /// (`_bit_word`).
  int bitWord = 0;

  /// Number of bits in [bitWord] data (`_bit_length`).
  int bitLength = 0;

  /// Valid when copying uncompressed data
  /// (`DecoderState::kCopyUncompressedBlock`) (`_copy_remaining`).
  int copyRemaining = 0;

  /// Number of litlen symbols in the current Huffman block
  /// (`_litlen_symbol_count`).
  int litlenSymbolCount = 0;

  /// Number of offset symbols in the current Huffman block
  /// (`_offset_symbol_count`).
  int offsetSymbolCount = 0;

  /// Work index used during decode table construction (meaning depends on
  /// state) (`_work_index`).
  int workIndex = 0;

  /// Number of work items indexed by [workIndex] (meaning depends on state)
  /// (`_work_count`).
  int workCount = 0;

  /// Total number of processed input bytes (`_processed_bytes`).
  int processedBytes = 0;

  /// Precode table information (`_precode_table_info`).
  DecodeTableInfo precodeTableInfo = DecodeTableInfo.invalid;

  /// Offset table information (`_offset_table_info`).
  DecodeTableInfo offsetTableInfo = DecodeTableInfo.invalid;

  /// LitLen table information (`_litlen_table_info`).
  DecodeTableInfo litlenTableInfo = DecodeTableInfo.invalid;

  /// Number of bits used by the fast table (`_litlen_fast_table_bits`).
  int litlenFastTableBits = 0;

  /// `tables`.
  final DecodeTables tables = DecodeTables();

  /// `init()`.
  BLResult init(int format, [int options = DecoderOptions.kNone]) {
    state = format == FormatType.kZlib
        ? DecoderState.kZlibHeader
        : DecoderState.kBlockHeader;
    flags = DecoderFlags.kNone;
    this.options = options;

    bitWord = 0;
    bitLength = 0;
    copyRemaining = 0;

    litlenSymbolCount = 0;
    offsetSymbolCount = 0;
    workIndex = 0;
    workCount = 0;
    processedBytes = 0;

    return BLResultCode.kSuccess;
  }

  /// `decode()`: decodes [inputSize] bytes of [input] starting at
  /// [inputOffset] (all of [input] by default) and appends the output to
  /// [dst].
  ///
  /// Returns [BLResultCode.kSuccess] when the final block was decoded,
  /// [BLResultCode.kErrorDataTruncated] when more input is needed (call
  /// again with the next chunk), or an error.
  BLResult decode(ByteArray dst, Uint8List input,
      [int inputOffset = 0, int? inputSize]) {
    var dstData = dst.data;
    var dstPtr = dst.size;
    var dstEnd = dst.capacity;

    final srcSize = inputSize ?? input.length - inputOffset;
    if (inputOffset < 0 ||
        srcSize < 0 ||
        inputOffset + srcSize > input.length) {
      throw RangeError.range(inputOffset + srcSize, 0, input.length);
    }
    final src = input;
    final srcView =
        ByteData.sublistView(input, inputOffset, inputOffset + srcSize);
    final srcViewBase = inputOffset;
    var srcData = inputOffset;
    var srcPtr = inputOffset;
    final srcEnd = inputOffset + srcSize;

    final tables = this.tables;
    var bitWord = this.bitWord;
    var bitLength = this.bitLength;
    var state = this.state;
    var skipRefill = false;

    // This is a state loop - initially we start with kZlibHeader or
    // kBlockHeader state and then once we consume input bytes the state is
    // changed. The purpose of having states is to have a recoverable position
    // so we can support consuming multiple input chunks of data, which will
    // happen if we consume multiple IDAT chunks in a PNG image, for example.
    for (;;) {
      // Refill enough bits so we can process or refuse to process the current
      // state.
      if (!skipRefill) {
        while (srcPtr != srcEnd && bitLength < 56) {
          bitWord |= src[srcPtr++] << bitLength;
          bitLength += 8;
        }
      }
      skipRefill = false;

      var action = _kActionContinue;

      switch (state) {
        case DecoderState.kDone:
          // TODO: (upstream) - `break` leads to `NotEnoughOutputBytes` (see
          // the DEVIATION note there).
          action = _kActionNotEnoughOutputBytes;

        // Zlib Header
        // -----------

        case DecoderState.kZlibHeader:
          if (bitLength < 16) {
            action = _kActionNotEnoughInputBytes;
            break;
          }

          // CMF (8 bits) - Compression method & info.
          final cmf = bitWord & 0xFF;
          // FLG (8 bits) - Zlib flags.
          final flg = (bitWord >>> 8) & 0xFF;
          final fdict = (flg >>> 5) & 0x1;

          // `(CMF << 8) | FLG` has to be divisible by `31`.
          if (((cmf << 8) + flg) % 31 != 0) {
            action = _kActionErrorInvalidData;
            break;
          }

          // The only allowed compression method is DEFLATE (8).
          if ((cmf & 0xF) != 8) {
            action = _kActionErrorInvalidData;
            break;
          }

          // Preset dictionary is not supported.
          if (fdict != 0) {
            action = _kActionErrorInvalidData;
            break;
          }

          bitWord >>>= 16;
          bitLength -= 16;
          state = DecoderState.kBlockHeader;

        // Block Header
        // ------------

        case DecoderState.kBlockHeader:
          if (bitLength < 3) {
            action = _kActionNotEnoughInputBytes;
            break;
          }

          // BFINAL (1 bit) - Final block flag.
          final finalBlock = bitWord & 1;
          // BTYPE (2 bits) - Type of the block.
          final blockType = (bitWord >>> 1) & 3;

          // The only combination, which is not allowed (block_type == 3) -
          // this is invalid.
          if (blockType == 3) {
            action = _kActionErrorInvalidData;
            break;
          }

          bitWord >>>= 3;
          bitLength -= 3;
          state = blockType == BlockType.kUncompressed
              ? DecoderState.kUncompressedHeader
              : blockType == BlockType.kStaticHuffman
                  ? DecoderState.kStaticHuffmanHeader
                  : DecoderState.kDynamicHuffmanHeader;

          if (finalBlock != 0) {
            flags |= DecoderFlags.kFinalBlock;
          }

          if (blockType == BlockType.kUncompressed) {
            // We must discard remaining bits in `bit_word` in case of
            // uncompressed data (`make_byte_aligned()`).
            final n = bitLength & 7;
            bitWord >>>= n;
            bitLength -= n;
          }

        case DecoderState.kUncompressedHeader:
          // The bit-buffer must be byte-aligned and fully refilled - that
          // ensures there are at least 32 bits available.
          if (bitLength < 32) {
            action = _kActionNotEnoughInputBytes;
            break;
          }

          // The maximum number of bytes to copy is 65535.
          final len = bitWord & 0xFFFF;
          final lenCheck = ((bitWord >>> 16) & 0xFFFF) ^ 0xFFFF;

          // len == nlen ^ 0xFFFF;
          if (len != lenCheck) {
            action = _kActionErrorInvalidData;
            break;
          }

          // Store how many bytes to copy in kCopyUncompressedBlock state.
          copyRemaining = len;

          bitWord >>>= 32;
          bitLength -= 32;

          // Allowed by the specification: "The uncompressed data size can
          // range between 0 and 65535 bytes".
          if (len == 0) {
            action = _kActionBlockDone;
            break;
          }

          // `goto CopyBytesState` (no refill in between).
          state = DecoderState.kCopyUncompressedBlock;
          skipRefill = true;

        case DecoderState.kStaticHuffmanHeader:
          // Static Huffman block: build the decode tables for the static
          // codes. Skip doing so if the tables are already set up from an
          // earlier static block; this speeds up decompression of degenerate
          // input of many empty or very short static blocks. Afterwards, the
          // remainder is the same as decompressing a dynamic Huffman block.
          if ((flags & DecoderFlags.kStaticTableActive) != 0) {
            state = DecoderState.kDecompressHuffmanBlock;
            break;
          }

          flags |= DecoderFlags.kStaticTableActive;
          flags &= ~DecoderFlags.kOptimizedTableActive;

          litlenSymbolCount = kNumLitLenSymbols;
          offsetSymbolCount = kNumOffsetSymbols;

          // Initialize pre-code lens table that will be used to construct
          // static Huffman tables.
          final lens = tables.lens;
          lens.fillRange(0, 144, 8);
          lens.fillRange(144, 256, 9);
          lens.fillRange(256, 280, 7);
          lens.fillRange(280, kNumLitLenSymbols, 8);
          lens.fillRange(
              kNumLitLenSymbols, kNumLitLenSymbols + kNumOffsetSymbols, 5);

          // `goto BuildHuffmanTables`.
          if (!_buildHuffmanTables()) {
            action = _kActionErrorInvalidData;
            break;
          }
          state = DecoderState.kDecompressHuffmanBlock;

        case DecoderState.kDynamicHuffmanHeader:
          const kHeaderPrecodeLens = 4;
          const kHeaderMinLength = (5 + 5 + 4) + (3 * kHeaderPrecodeLens);

          if (bitLength < kHeaderMinLength) {
            action = _kActionNotEnoughInputBytes;
            break;
          }

          // Read the codeword length counts.
          litlenSymbolCount = (bitWord & 0x1F) + 257;
          offsetSymbolCount = ((bitWord >>> 5) & 0x1F) + 1;

          flags &= ~(DecoderFlags.kStaticTableActive |
              DecoderFlags.kOptimizedTableActive);
          workIndex = kHeaderPrecodeLens;
          workCount = ((bitWord >>> 10) & 0xF) + 4;

          // We know the minimum explicit pre-code lens is 4 - so we can
          // process up to 4 here.
          final plen0 = (bitWord >>> 14) & 7;
          final plen1 = (bitWord >>> 17) & 7;
          final plen2 = (bitWord >>> 20) & 7;
          final plen3 = (bitWord >>> 23) & 7;

          final precodeLens = tables.precodeLens;
          precodeLens.fillRange(0, kNumPrecodeSymbols, 0);
          precodeLens[kPrecodeLensPermutation[0]] = plen0;
          precodeLens[kPrecodeLensPermutation[1]] = plen1;
          precodeLens[kPrecodeLensPermutation[2]] = plen2;
          precodeLens[kPrecodeLensPermutation[3]] = plen3;

          bitWord >>>= kHeaderMinLength;
          bitLength -= kHeaderMinLength;
          state = DecoderState.kDynamicHuffmanPreCodeLens;

        case DecoderState.kDynamicHuffmanPreCodeLens:
          var i = workIndex;
          var remaining = workCount - i;

          const kMainLoopSize = 3;
          const kMainLoopBits = 3 * 3;
          final precodeLens = tables.precodeLens;

          if (remaining >= kMainLoopSize) {
            if (bitLength < kMainLoopBits) {
              action = _kActionNotEnoughInputBytes;
              break;
            }

            do {
              final plen0 = bitWord & 7;
              final plen1 = (bitWord >>> 3) & 7;
              final plen2 = (bitWord >>> 6) & 7;

              precodeLens[kPrecodeLensPermutation[i + 0]] = plen0;
              precodeLens[kPrecodeLensPermutation[i + 1]] = plen1;
              precodeLens[kPrecodeLensPermutation[i + 2]] = plen2;

              i += kMainLoopSize;
              remaining -= kMainLoopSize;
              bitWord >>>= kMainLoopBits;
              bitLength -= kMainLoopBits;

              if (srcPtr != srcEnd) {
                bitWord |= src[srcPtr++] << bitLength;
                bitLength += 8;
              }
            } while (remaining >= kMainLoopSize && bitLength >= kMainLoopBits);
          }

          final requiredBits = remaining * 3;
          if (bitLength < requiredBits) {
            // Update the work index as we could have executed the main loop
            // previously.
            workIndex = i;
            action = _kActionNotEnoughInputBytes;
            break;
          }

          while (i != workCount) {
            final plen = bitWord & 7;
            bitWord >>>= 3;
            bitLength -= 3;

            precodeLens[kPrecodeLensPermutation[i]] = plen;
            i++;
          }

          // Reset the work_index as we will enter a new state.
          workIndex = 0;

          // Build a decode table for the precode.
          precodeTableInfo = buildDecodeTable(
              tables.precodeDecodeTable,
              precodeLens,
              0,
              kNumPrecodeSymbols,
              kPrecodeDecodeResults,
              kDecoderPrecodeTableBits,
              kMaxPreCodeWordLen,
              DecodeTableType.kPrecode);

          if (precodeTableInfo.tableBits == 0) {
            action = _kActionErrorInvalidData;
            break;
          }

          state = DecoderState.kDynamicHuffmanLitLenOffsetCodes;

        case DecoderState.kDynamicHuffmanLitLenOffsetCodes:
          // Decode the litlen and offset codeword lengths.
          {
            var i = workIndex;
            final count = litlenSymbolCount + offsetSymbolCount;
            final precodeLookupMask = mask32(precodeTableInfo.tableBits);
            final precodeTable = tables.precodeDecodeTable;
            final lens = tables.lens;

            do {
              // NOTE: We refill 1 byte per iteration - this should be okay
              // considering the maximum precode size is 7 bits and then
              // additional 7 bits can be required for length. In the worst
              // case we would have to repeat some iterations.
              if (bitLength < 56 && srcPtr != srcEnd) {
                bitWord |= src[srcPtr++] << bitLength;
                bitLength += 8;
              }

              // Decode the next pre-code symbol.
              final entry = precodeTable[bitWord & precodeLookupMask];

              final presym = precodeValue(entry);
              final entryLen = fullLength(entry);

              if (bitLength < entryLen) {
                if (srcPtr == srcEnd) {
                  workIndex = i;
                  action = _kActionNotEnoughInputBytes;
                  break;
                }
                continue;
              }

              // Explicit codeword length.
              if (presym < 16) {
                lens[i++] = presym;
                bitWord >>>= entryLen;
                bitLength -= entryLen;
                continue;
              }

              final n = (extractN(bitWord, entryLen) >>> baseLength(entry)) +
                  precodeRepeat(entry);

              // We don't need to immediately verify that the repeat count
              // doesn't overflow the number of elements, since we've sized
              // the lens array to have enough extra space to allow for the
              // worst-case overrun (138 zeroes when only 1 length was
              // remaining). In the case of the small repeat counts (presyms
              // 16 and 17), it is fastest to always write the maximum number
              // of entries.
              if (presym == 16) {
                // Repeat the previous length 3 - 6 times - this is invalid if
                // this is the first entry.
                if (i == 0) {
                  action = _kActionErrorInvalidData;
                  break;
                }

                bitWord >>>= entryLen;
                bitLength -= entryLen;
                final v = lens[i - 1];
                lens.fillRange(i, i + 6, v);
                i += n;
              } else if (presym == 17) {
                // Repeat zero 3 - 10 times.
                bitWord >>>= entryLen;
                bitLength -= entryLen;
                lens.fillRange(i, i + 10, 0);
                i += n;
              } else {
                // Repeat zero 11 - 138 times.
                bitWord >>>= entryLen;
                bitLength -= entryLen;
                lens.fillRange(i, i + n, 0);
                i += n;
              }
            } while (i < count);

            if (action != _kActionContinue) break;

            // This makes the decoder's behavior compatible with both zlib and
            // libdeflate.
            if (i != count) {
              action = _kActionErrorInvalidData;
              break;
            }
          }

          // BuildHuffmanTables:
          if (!_buildHuffmanTables()) {
            action = _kActionErrorInvalidData;
            break;
          }
          state = DecoderState.kDecompressHuffmanBlock;

        // Compressed Block
        // ----------------

        case DecoderState.kDecompressHuffmanBlock:
          // Reset some state variables that could be potentially set.
          copyRemaining = 0;

          // Optimized Loop (Dispatch)
          // -------------------------

          // Only call fast decode func if both source and destination
          // buffers have sufficient size.
          if (srcEnd - srcPtr >= kMinimumFastSrcBuffer &&
              dstEnd - dstPtr >= kMinimumFastDstBuffer) {
            if ((flags & DecoderFlags.kOptimizedTableActive) == 0) {
              litlenFastTableBits =
                  buildFastTable(litlenTableInfo, tables.litlenDecodeTable);
              flags |= DecoderFlags.kOptimizedTableActive;
            }

            this.bitWord = bitWord;
            this.bitLength = bitLength;
            final status = decodeFast(this, dstData, dstPtr, dstEnd, srcView,
                srcPtr - srcViewBase, srcEnd - srcViewBase);

            bitWord = this.bitWord;
            bitLength = this.bitLength;
            dstPtr = fastDstPtr;
            srcPtr = fastSrcPtr + srcViewBase;

            if (status != DecoderFastStatus.kOk) {
              action = status == DecoderFastStatus.kBlockDone
                  ? _kActionBlockDone
                  : _kActionErrorInvalidData;
              break;
            }
          }

          // Decompressing a Huffman block (either dynamic or static).
          final litlenTable = tables.litlenDecodeTable;
          final offsetTable = tables.offsetDecodeTable;
          final litlenTableMask = mask32(litlenTableInfo.tableBits);
          final offsetTableMask = mask32(offsetTableInfo.tableBits);

          // Tail Loop - Optimized
          // ---------------------

          if (srcEnd - srcPtr >= 8 && dstEnd - dstPtr >= 3) {
            final dstEndMinus2 = dstEnd - 2;

            bitWord |= srcView.getUint64(srcPtr - srcViewBase, Endian.little) <<
                (bitLength & 63);
            srcPtr += (~bitLength >> 3) & 7;
            bitLength |= 56;
            var entry = litlenTable[bitWord & litlenTableMask];

            tail:
            while (dstPtr < dstEndMinus2 && srcEnd - srcPtr >= 8) {
              final refillData =
                  srcView.getUint64(srcPtr - srcViewBase, Endian.little);
              var length = payloadField(entry);

              if (isLiteral(entry)) {
                var n = baseLength(entry);
                bitWord >>>= n;
                bitLength -= n;
                entry = litlenTable[bitWord & litlenTableMask];
                dstData[dstPtr++] = length & 0xFF;

                if (isLiteral(entry)) {
                  n = baseLength(entry);
                  bitWord >>>= n;
                  bitLength -= n;
                  length = payloadField(entry);

                  entry = litlenTable[bitWord & litlenTableMask];
                  dstData[dstPtr++] = length & 0xFF;

                  if (isLiteral(entry)) {
                    n = baseLength(entry);
                    bitWord >>>= n;
                    bitLength -= n;
                    length = payloadField(entry);

                    entry = litlenTable[bitWord & litlenTableMask];
                    dstData[dstPtr++] = length & 0xFF;
                  }
                }

                bitWord |= refillData << (bitLength & 63);
                srcPtr += (~bitLength >> 3) & 7;
                bitLength |= 56;
                continue;
              }

              final savedWord = bitWord;
              final savedLength = bitLength;
              length += extractExtra(bitWord, entry);

              if (!isOffOrLen(entry)) {
                entry = litlenTable[length];
                length = payloadField(entry);
                bitWord >>>= entry & 63;
                bitLength -= entry;

                if (isLiteral(entry)) {
                  final entryIndex = bitWord & litlenTableMask;
                  dstData[dstPtr++] = length & 0xFF;

                  bitWord |= refillData << (bitLength & 63);
                  srcPtr += (~bitLength >> 3) & 7;
                  bitLength |= 56;
                  entry = litlenTable[entryIndex];
                  continue;
                }

                if (isEndOfBlock(entry)) {
                  action = !isEndOfBlockInvalid(entry)
                      ? _kActionBlockDone
                      : _kActionErrorInvalidData;
                  break tail;
                }

                length += extractExtra(savedWord, entry);
              } else {
                bitWord >>>= entry & 63;
                bitLength -= entry;
              }

              if (dstEnd - dstPtr < length) {
                copyRemaining = length;
                bitWord = savedWord;
                bitLength = savedLength;
                action = _kActionNotEnoughOutputBytes;
                break tail;
              }

              var offsetEntry = offsetTable[bitWord & offsetTableMask];
              var offset = payloadField(offsetEntry) +
                  extractExtra(bitWord, offsetEntry);

              if (!isOffOrLen(offsetEntry)) {
                offsetEntry = offsetTable[offset];
                offset = payloadField(offsetEntry) +
                    extractExtra(bitWord, offsetEntry);

                if (isEndOfBlock(offsetEntry)) {
                  action = _kActionErrorInvalidData;
                  break tail;
                }
              }

              final dstSize = dstPtr;
              if (offset > dstSize) {
                action = _kActionErrorInvalidData;
                break tail;
              }

              bitWord >>>= offsetEntry & 63;
              bitLength -= offsetEntry;
              bitWord |= refillData << (bitLength & 63);
              srcPtr += (~bitLength >> 3) & 7;
              bitLength |= 56;

              copyMatch(dstData, dstPtr, offset, length);
              dstPtr += length;
              entry = litlenTable[bitWord & litlenTableMask];
            }

            // `fix_length_after_fast_loop()`.
            bitLength &= 63;
            if (action != _kActionContinue) break;
          }

          // Tail Loop - Safe
          // ----------------

          // This is a generic loop for decoding literals and matches. The
          // purpose of this loop is to be safe when it comes to both source
          // and destination buffers - this means that it cannot read after
          // `src_end` and it cannot write after `dst_end`. Typically, this
          // loop executes only at the end of the decompression phase to
          // handle the remaining bytes that cannot be processed by the fast
          // loop.
          for (;;) {
            while (bitLength < 56 && srcPtr != srcEnd) {
              bitWord |= src[srcPtr++] << bitLength;
              bitLength += 8;
            }

            var entry = litlenTable[bitWord & litlenTableMask];
            final savedWord = bitWord;
            final savedLength = bitLength;

            final baseLen = baseLength(entry);
            var length = payloadField(entry);

            if (isLiteral(entry)) {
              if (dstPtr == dstEnd) {
                action = _kActionNotEnoughOutputBytes;
                break;
              }

              if (bitLength < baseLen) {
                action = _kActionNotEnoughInputBytes;
                break;
              }

              bitWord >>>= baseLen;
              bitLength -= baseLen;

              dstData[dstPtr++] = length & 0xFF;
              continue;
            }

            // NOTE: We can treat end-of-block as a sub-table - it has
            // base_len equal to full_len, so we would just repeat the same
            // lookup.
            var fullLen = fullLength(entry);
            length += extractN(savedWord, fullLen) >>> baseLen;

            if (!isOffOrLen(entry)) {
              entry = litlenTable[length];
              length = payloadField(entry);
              fullLen = fullLength(entry);

              if (bitLength < fullLen) {
                action = _kActionNotEnoughInputBytes;
                break;
              }

              if (isLiteral(entry)) {
                if (dstPtr == dstEnd) {
                  action = _kActionNotEnoughOutputBytes;
                  break;
                }

                bitWord >>>= fullLen;
                bitLength -= fullLen;

                dstData[dstPtr++] = length & 0xFF;
                continue;
              }

              length += extractExtra(savedWord, entry);

              if (isEndOfBlock(entry)) {
                bitWord >>>= fullLen;
                bitLength -= fullLen;

                action = !isEndOfBlockInvalid(entry)
                    ? _kActionBlockDone
                    : _kActionErrorInvalidData;
                break;
              }
            }

            bitWord >>>= fullLen;
            bitLength -= fullLen;
            if (bitLength < 0 || bitLength > 64) {
              bitWord = savedWord;
              bitLength = savedLength;
              action = _kActionNotEnoughInputBytes;
              break;
            }

            if (dstEnd - dstPtr < length) {
              copyRemaining = length;
              bitWord = savedWord;
              bitLength = savedLength;
              action = _kActionNotEnoughOutputBytes;
              break;
            }

            entry = offsetTable[bitWord & offsetTableMask];
            fullLen = fullLength(entry);
            var offset = payloadField(entry) + extractExtra(bitWord, entry);

            if (!isOffOrLen(entry)) {
              entry = offsetTable[offset];
              fullLen = fullLength(entry);
              offset = payloadField(entry) + extractExtra(bitWord, entry);

              if (isEndOfBlock(entry)) {
                action = _kActionErrorInvalidData;
                break;
              }
            }

            if (bitLength < fullLen) {
              // In 64-bit mode this always means that there is not enough
              // input bytes and that the input is exhausted.
              bitWord = savedWord;
              bitLength = savedLength;
              copyRemaining = length;
              action = _kActionNotEnoughInputBytes;
              break;
            }

            bitWord >>>= fullLen;
            bitLength -= fullLen;

            final dstSize = dstPtr;
            if (offset > dstSize) {
              action = _kActionErrorInvalidData;
              break;
            }

            copyMatch(dstData, dstPtr, offset, length);
            dstPtr += length;
          }

        case DecoderState.kDecompressHuffmanInterruptedMatch:
          // This state is never reached in 64-bit mode - it's impossible to
          // get here.
          action = _kActionErrorInvalidData;

        // Uncompressed Block
        // ------------------

        case DecoderState.kCopyUncompressedBlock:
          // The bit-buffer must be aligned to bytes at this point - the same
          // as in `kUncompressedHeader` state.
          final srcRemaining = srcEnd - srcPtr;
          final dstRemaining = dstEnd - dstPtr;

          if (dstRemaining < copyRemaining) {
            action = _kActionNotEnoughOutputBytes;
            break;
          }

          // Process the remaining part in BitWord first. Ideally this would
          // be at most sizeof(BitWord) - 4 bytes, but in case the input
          // buffer is from multiple chunks, it could have more bytes.
          if (bitLength != 0) {
            // Calculate the number of bytes we can copy here.
            var n = bitLength >>> 3;
            if (copyRemaining < n) n = copyRemaining;

            if (n != 0) {
              copyRemaining -= n;
              bitLength -= n * 8;

              do {
                dstData[dstPtr++] = bitWord & 0xFF;
                bitWord >>>= 8;
              } while (--n != 0);
            }

            // If there are no remaining bytes to copy then this block is
            // done.
            if (copyRemaining == 0) {
              action = _kActionBlockDone;
              break;
            }
          }

          final n = copyRemaining < srcRemaining ? copyRemaining : srcRemaining;
          if (n == 0) {
            action = _kActionNotEnoughInputBytes;
            break;
          } else {
            dstData.setRange(dstPtr, dstPtr + n, src, srcPtr);
            dstPtr += n;
            srcPtr += n;

            // If there are no remaining bytes to copy then this block is
            // done.
            copyRemaining -= n;
            if (copyRemaining == 0) {
              action = _kActionBlockDone;
              break;
            }
          }

        // Other States
        // ------------

        case DecoderState.kInvalid:
          return BLResultCode.kErrorInvalidData;
      }

      if (action == _kActionContinue) continue;

      if (action == _kActionNotEnoughOutputBytes) {
        // Hit when the destination is full and thus requires to grow.
        bitLength &= 63;

        // Update the size of the destination array first so we can grow.
        final dstSize = dstPtr;
        dst.setSize(dstSize);

        // Save the current status in case of failure so the exact state
        // could be recovered if the user recovers the error.
        this.state = state;
        this.bitWord = bitWord;
        this.bitLength = bitLength;

        // Update the number of bytes processed - this is important as we may
        // fail to grow the destination - in that case we would just return
        // and want the member updated.
        processedBytes += srcPtr - srcData;
        srcData = srcPtr;

        // When decoding data where the uncompressed size is known (for
        // example decoding PNG pixel data) it's desired to fail early if the
        // buffer decompresses to more bytes than it should.
        if ((options & DecoderOptions.kNeverReallocOutputBuffer) != 0) {
          return BLResultCode.kErrorOutOfMemory;
        }

        // DEVIATION (upstream bug): a decoder in `kDone` state gets here from
        // `case kDone` and upstream reserves the same capacity again and loops
        // forever (shown by `compression_dump proof`). The stream is decoded,
        // so report success instead.
        if (state == DecoderState.kDone) {
          return BLResultCode.kSuccess;
        }

        // We can calculate the number of bytes required exactly if this is a
        // last block, which is uncompressed.
        var sizeEstimate = dstSize;
        if (state == DecoderState.kCopyUncompressedBlock &&
            (flags & DecoderFlags.kFinalBlock) != 0 &&
            copyRemaining != 0) {
          sizeEstimate += copyRemaining;
        } else {
          // Calculate the current compression ratio and estimated the
          // current input chunk based on that. We don't know whether the
          // current chunk is last or not, but we definitely want to consider
          // it in case that the default estimate would be too small.
          final estimatedRatio =
              (dstSize.toDouble() / processedBytes.toDouble()) + 0.05;

          final genericEstimate = dstSize > 4096 ? dstSize : 4096;
          final chunkEstimate =
              _doubleToU64((srcEnd - srcPtr).toDouble() * estimatedRatio);

          var e = (genericEstimate > chunkEstimate
                  ? genericEstimate
                  : chunkEstimate) +
              4096;
          if (e < copyRemaining) e = copyRemaining;
          sizeEstimate += e;
        }

        final r = dst.reserve(sizeEstimate);
        if (r != BLResultCode.kSuccess) return r;

        // Destination pointers were invalidated by reallocating `dst`.
        dstData = dst.data;
        dstEnd = dst.capacity;
        continue;
      }

      if (action == _kActionBlockDone) {
        bitLength &= 63;

        if ((flags & DecoderFlags.kFinalBlock) == 0) {
          // Expect an additional block if this block was not the last.
          state = DecoderState.kBlockHeader;
          continue;
        }

        // The decoding is done - reset all internal states and mark the
        // decoder done. NOTE: upstream subtracts the bytes of the stored
        // `_bit_length` member, not of the local bit-buffer.
        processedBytes += srcPtr - srcData;
        processedBytes -= this.bitLength >>> 3;

        this.state = DecoderState.kDone;
        this.bitWord = 0;
        this.bitLength = 0;

        // Update the size of the destination array as it was most likely
        // overallocated.
        dst.setSize(dstPtr);
        return BLResultCode.kSuccess;
      }

      if (action == _kActionNotEnoughInputBytes) {
        // A label where we jump in case we need more input bytes - the input
        // chunk must be fully consumed - the only non-consumed bits can be
        // stored in `bit_word` or in temporary buffers of the decoder (if the
        // current state is a processing of a Huffman header).

        // Update the size of the destination array.
        dst.setSize(dstPtr);

        // Save all states as we have to continue once another input chunk is
        // available.
        this.bitWord = bitWord;
        this.bitLength = bitLength;
        this.state = state;
        processedBytes += srcSize;
        return BLResultCode.kErrorDataTruncated;
      }

      // ErrorInvalidData:
      // Error in a bit-stream or malformed data - the decoding should never
      // continue if this happens.

      // Update the size of the destination array so the user can see the
      // output written so far.
      dst.setSize(dstPtr);

      bitLength &= 63;
      this.bitWord = bitWord;
      this.bitLength = bitLength;

      this.state = DecoderState.kInvalid;
      processedBytes += srcPtr - srcData;

      return BLResultCode.kErrorDecompressionFailed;
    }
  }

  /// `BuildHuffmanTables:` - builds the offset and litlen decode tables from
  /// `tables.lens`; returns false on invalid codes.
  bool _buildHuffmanTables() {
    final tables = this.tables;
    offsetTableInfo = buildDecodeTable(
        tables.offsetDecodeTable,
        tables.lens,
        litlenSymbolCount,
        offsetSymbolCount,
        kOffsetDecodeResults,
        kDecoderOffsetTableBits,
        kMaxOffsetCodeWordLen,
        DecodeTableType.kOffset);

    if (offsetTableInfo.tableBits == 0) {
      return false;
    }

    litlenTableInfo = buildDecodeTable(
        tables.litlenDecodeTable,
        tables.lens,
        0,
        litlenSymbolCount,
        kLitLenDecodeResults,
        kDecoderLitLenTableBits,
        kMaxLitLenCodeWordLen,
        DecodeTableType.kLitLen);
    litlenFastTableBits = litlenTableInfo.tableBits;

    if (litlenTableInfo.tableBits == 0) {
      return false;
    }
    return true;
  }

  /// Destination position returned by [decodeFast] (`DecoderFastResult`).
  int fastDstPtr = 0;

  /// Source position returned by [decodeFast] (`DecoderFastResult`).
  int fastSrcPtr = 0;
}
