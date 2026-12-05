/// Port of blend2d/compression/deflateencoder_p.h, deflateencoder.cpp and
/// deflateencoderutils_p.h (`bl::Compression::Deflate::Encoder`): the DEFLATE
/// and ZLIB encoder with compression levels 0 (uncompressed) to 12, based on
/// code written in 2014-2016 by Eric Biggers (libdeflate, CC0).
///
/// The output is byte-identical to upstream for every level (see
/// test/blend2d/compression_upstream_test.dart). `BLBitWord` is 64-bit, as on
/// upstream's 64-bit targets: `OutputBits` holds up to 63 bits and every
/// `flushIfCannotBufferN<N>()` of the code is a no-op (`N + 7 < 64` for all
/// the `N` used). The bit-stream does not depend on when the bit-buffer is
/// flushed, so 32-bit upstream builds produce the same bytes.
library;

import 'dart:typed_data';

import '../core/result.dart';
import 'bytearray.dart';
import 'checksum.dart' as checksum;
import 'deflatedefs.dart';
import 'matchfinder.dart';

/// `kMaxCompressionLevel`.
const int kMaxCompressionLevel = 12;

// bl::Compression::Deflate::Encoder - Options & Settings
// ======================================================

/// One is subtracted from this table, which then forms the real value
/// (`kMinimumInputSizeToCompress`); level 0 underflows to `SIZE_MAX`.
const List<int> _kMinimumInputSizeToCompress = <int>[
  0, // Level #0 (underflows to SIZE_MAX when 1 is subtracted).
  1 + 60, // Level #1
  1 + 55, // Level #2
  1 + 50, // Level #3
  1 + 45, // Level #4
  1 + 40, // Level #5
  1 + 35, // Level #6
  1 + 30, // Level #7
  1 + 25, // Level #8
  1 + 20, // Level #9
  1 + 16, // Level #10
  1 + 12, // Level #11
  1 + 8, // Level #12
];

/// `kEncoderCompressionOptions`: MaxDepth | NiceMatchLength | Passes.
const List<List<int>> _kEncoderCompressionOptions = <List<int>>[
  [0, 0, 0], // Compression level #00 (None).

  [2, 8, 0], // Compression level #01 (Greedy).
  [6, 10, 0], // Compression level #02 (Greedy).
  [12, 14, 0], // Compression level #03 (Greedy).
  [16, 30, 0], // Compression level #04 (Greedy).

  [16, 30, 0], // Compression level #05 (Lazy).
  [35, 65, 0], // Compression level #06 (Lazy).
  [100, 130, 0], // Compression level #07 (Lazy).

  [12, 20, 1], // Compression level #08 (NearOptimal).
  [16, 26, 2], // Compression level #09 (NearOptimal).
  [30, 50, 2], // Compression level #10 (NearOptimal).
  [60, 80, 3], // Compression level #11 (NearOptimal).
  [100, 133, 4], // Compression level #12 (NearOptimal).
];

// bl::Compression::Deflate::Encoder - Constants
// =============================================

/// The compressor always chooses a block of at least kEncoderMinBlockLength
/// bytes, except if the last block has to be shorter.
const int kEncoderMinBlockLength = 10000;

/// The compressor attempts to end blocks after kEncoderSoftMaxBlockLength
/// bytes, but the final length might be slightly longer due to matches
/// extending beyond this limit.
const int kEncoderSoftMaxBlockLength = 300000;

/// The number of observed matches or literals that represents sufficient
/// data to decide whether the current block should be terminated or not.
const int kEncoderNumObservationsPerBlockCheck = 512;

/// Compressor-side limit of the litlen codeword lengths.
const int kEncoderMaxLitlenCodewordLen = 14;

/// The maximum number of matches the matchfinder can find at a single
/// position.
const int kEncoderMaxMatchesPerPos = kMaxMatchLen - kMinMatchLen + 1;

/// The number of lz_match structures in the match cache, excluding the extra
/// "overflow" entries.
const int kEncoderMatchCacheLength = kEncoderSoftMaxBlockLength * 5;

// The NoStatBits value for a given alphabet is the number of bits assumed to
// be needed to output a symbol that was unused in the previous optimization
// pass.
const int kLiteralNoStatBits = 13;
const int kLengthNoStatBits = 13;
const int kOffsetNoStatBits = 10;

// We want to write machine work quantities, so the minimum padding is a
// machine word (`kMinOutputBufferPadding`).
const int kMinOutputBufferPadding = 8;

// bl::Compression::Deflate::Encoder - Tables
// ==========================================

const List<int> _kDeflateMinOutputSizeByFormat = <int>[
  0, // RAW  - no extra size.
  2 + 4 // ZLIB - 2 bytes header and 4 bytes ADLER32 checksum.
];

final Uint8List _kDeflateExtraPrecodeBitCount = Uint8List.fromList(
    const <int>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 3, 7]);

/// Length slot => length slot base value.
final Uint32List kEncoderLengthSlotBase = Uint32List.fromList(const <int>[
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, //
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
]);

/// Length slot => number of extra length bits.
final Uint8List kEncoderExtraLengthBitCount = Uint8List.fromList(const <int>[
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, //
  3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
]);

/// Length => Length slot (`kEncoderLengthSlotLUT`).
final Uint8List kEncoderLengthSlotLUT = Uint8List.fromList(const <int>[
  0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 12, //
  12, 13, 13, 13, 13, 14, 14, 14, 14, 15, 15, 15, 15, 16, 16, 16, 16, 16, //
  16, 16, 16, 17, 17, 17, 17, 17, 17, 17, 17, 18, 18, 18, 18, 18, 18, 18, //
  18, 19, 19, 19, 19, 19, 19, 19, 19, 20, 20, 20, 20, 20, 20, 20, 20, 20, //
  20, 20, 20, 20, 20, 20, 20, 21, 21, 21, 21, 21, 21, 21, 21, 21, 21, 21, //
  21, 21, 21, 21, 21, 22, 22, 22, 22, 22, 22, 22, 22, 22, 22, 22, 22, 22, //
  22, 22, 22, 23, 23, 23, 23, 23, 23, 23, 23, 23, 23, 23, 23, 23, 23, 23, //
  23, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, //
  24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 24, 25, 25, 25, //
  25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, //
  25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 25, 26, 26, 26, 26, 26, 26, 26, //
  26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, 26, //
  26, 26, 26, 26, 26, 26, 26, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, //
  27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, //
  27, 27, 28
]);

/// Offset slot => offset slot base value.
final Uint32List kEncoderOffsetSlotBase = Uint32List.fromList(const <int>[
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, //
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, //
  16385, 24577
]);

/// Offset slot => number of extra offset bits.
final Uint8List kEncoderExtraOffsetBitCount = Uint8List.fromList(const <int>[
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, //
  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
]);

/// Table: 'offset - 1 => offset_slot' for offset <= 256
/// (`kEncoderOffsetSlotLUT`, `DeflateOffsetSlotGen`; ported from libdeflate
/// #88d45c7 and #a50c51b).
final Uint8List kEncoderOffsetSlotLUT = () {
  final t = Uint8List(256);
  const bounds = <int>[2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193];
  for (var index = 0; index < 256; index++) {
    final v = index + 1;
    var slot = 15;
    for (var i = 0; i < bounds.length; i++) {
      if (v < bounds[i]) {
        slot = i;
        break;
      }
    }
    t[index] = v < 257 ? slot : 0;
  }
  return t;
}();

/// `deflate_get_offset_slot()`: Offset => Offset Slot.
@pragma('vm:prefer-inline')
int deflateGetOffsetSlot(int offset) {
  // 1 <= offset <= 32768 here. For 1 <= offset <= 256,
  // kEncoderOffsetSlotLUT[offset - 1] gives the slot.
  //
  // For 257 <= offset <= 32768, we take advantage of the fact that 257 is the
  // beginning of slot 16, and each slot [16..30) is exactly 1 << 7 == 128
  // times larger than each slot [2..16) (since the number of extra bits
  // increases by 1 every 2 slots). Thus, the slot is:
  //
  //   kEncoderOffsetSlotLUT[((offset - 1) >> 7)] + 14
  //
  // Define 'n = (offset <= 256) ? 0 : 7'. Then any offset is handled by:
  //
  //   kEncoderOffsetSlotLUT[(offset - 1) >> n] + (n << 1)
  //
  // For better performance, replace 'n = (offset <= 256) ? 0 : 7' with the
  // equivalent (for offset <= 536871168) 'n = (256 - offset) >> 29'.
  final n = ((256 - offset) & 0xFFFFFFFF) >>> 29;
  return kEncoderOffsetSlotLUT[(offset - 1) >>> n] + (n << 1);
}

// bl::Compression::Deflate::Encoder - Structs
// ===========================================

/// Codewords and lengths for the DEFLATE Huffman codes (`Codes`).
///
/// `lens` is the upstream `Lens` struct - the litlen lengths followed by the
/// offset lengths in one array (deflate_precompute_huffman_header() relies on
/// them being contiguous).
final class Codes {
  final Uint32List litlenCodewords = Uint32List(kNumLitLenSymbols);
  final Uint32List offsetCodewords = Uint32List(kNumOffsetSymbols);
  final Uint8List lens = Uint8List(kNumLitLenSymbols + kNumOffsetSymbols);
  late final Uint8List litlenLens =
      Uint8List.sublistView(lens, 0, kNumLitLenSymbols);
  late final Uint8List offsetLens = Uint8List.sublistView(
      lens, kNumLitLenSymbols, kNumLitLenSymbols + kNumOffsetSymbols);
}

/// Symbol frequency counters for the DEFLATE Huffman codes (`Freqs`).
final class Freqs {
  final Uint32List litlen = Uint32List(kNumLitLenSymbols);
  final Uint32List offset = Uint32List(kNumOffsetSymbols);
}

/// Costs for the near-optimal parsing algorithm (`Costs`).
final class Costs {
  /// The cost to output each possible literal.
  final Uint32List literal = Uint32List(kNumLiterals);

  /// The cost to output each possible match length.
  final Uint32List length = Uint32List(kMaxMatchLen + 1);

  /// The cost to output a match offset of each possible offset slot.
  final Uint32List offsetSlot = Uint32List(kNumOffsetSymbols);
}

const int kNOOptimumOffsetShift = 9;
const int kNOOptimumLengthMask = (1 << kNOOptimumOffsetShift) - 1;

// Block split statistics. See "Block splitting algorithm" below.
const int kNumLiteralObservationTypes = 8;
const int kNumMatchObservationTypes = 2;
const int kNumObservationTypes =
    kNumLiteralObservationTypes + kNumMatchObservationTypes;

/// `BlockSplitStats`.
final class BlockSplitStats {
  final Uint32List newObservations = Uint32List(kNumObservationTypes);
  final Uint32List observations = Uint32List(kNumObservationTypes);
  int numNewObservations = 0;
  int numObservations = 0;
}

/// Precode space (`EncoderImpl::Precode`).
final class Precode {
  final Uint32List freqs = Uint32List(kNumPrecodeSymbols);
  final Uint8List lens = Uint8List(kNumPrecodeSymbols);
  final Uint32List codewords = Uint32List(kNumPrecodeSymbols);
  final Uint32List items = Uint32List(kNumLitLenSymbols + kNumOffsetSymbols);
  int litlenSymbolCount = 0;
  int offsetSymbolCount = 0;
  int explicitLenCount = 0;
  int itemCount = 0;
}

// bl::Compression::Deflate::Encoder - Output Stream
// =================================================

/// `OutputStream` - `OutputBits` (bit_word, bit_length) and `OutputBuffer`
/// (begin, ptr, end as indices of [data]).
final class OutputStream {
  /// Bits to flush (`bits.bit_word`).
  int bitWord = 0;

  /// Number of bits in [bitWord], cannot exceed 63 (`bits.bit_length`).
  int bitLength = 0;

  late Uint8List data;
  late ByteData view;

  /// [data] as 64-bit words when it is aligned to 8 bytes in its buffer
  /// (empty otherwise), see [storeOutput64].
  late Uint64List words;
  int begin = 0;
  int ptr = 0;
  int end = 0;

  /// `OutputBuffer::init()`.
  void init(Uint8List output, int offset, int size) {
    data = output;
    view = ByteData.sublistView(output);
    words = (output.offsetInBytes & 7) == 0
        ? output.buffer.asUint64List(output.offsetInBytes, output.length >> 3)
        : Uint64List(0);
    begin = offset;
    ptr = offset;
    end = offset + size - kMinOutputBufferPadding;
  }

  /// `OutputBits::add()`.
  @pragma('vm:prefer-inline')
  void add(int bits, int count) {
    bitWord |= bits << bitLength;
    bitLength += count;
  }

  /// `OutputBits::align_to_bytes()`.
  @pragma('vm:prefer-inline')
  void alignToBytes() {
    bitLength = (bitLength + 7) & ~7;
  }

  /// `OutputBits::flush()` (with `MemOps::kUnalignedMemIO`).
  @pragma('vm:prefer-inline')
  void flush() {
    final n = bitLength >>> 3;
    storeOutput64(words, view, ptr, bitWord);
    ptr += n;

    bitWord = n == 8 ? 0 : bitWord >>> (n * 8);
    bitLength &= 7;
  }

  /// `OutputBits::flush_final_byte()`.
  void flushFinalByte() {
    if (bitLength != 0) {
      data[ptr] = bitWord & 0xFF;
      ptr++;

      bitWord = 0;
      bitLength = 0;
    }
  }

  /// `OutputBuffer::byte_offset()`.
  int byteOffset() => ptr - begin;
}

/// Stores the 8 bytes of [v] at [ptr] of the output (`storeu_le<uint64_t>`):
/// through [words] (read-modify-write of the two aligned words that hold
/// them) when possible, as `ByteData` setters are dispatched calls in AOT code
/// (`ByteData` has a modifiable and an unmodifiable implementation) while the
/// typed list accesses are inlined.
@pragma('vm:prefer-inline')
void storeOutput64(Uint64List words, ByteData view, int ptr, int v) {
  final int i = ptr >> 3;
  if (i + 1 < words.length) {
    final int sh = (ptr & 7) << 3;
    final int lo = (1 << sh) - 1;
    words[i] = (words[i] & lo) | (v << sh);
    // `v >>> (64 - sh)`, 0 when `sh == 0`.
    words[i + 1] = (words[i + 1] & ~lo) | ((v >>> 1) >>> (63 - sh));
  } else {
    view.setInt64(ptr, v, Endian.little);
  }
}

// bl::Compression::Deflate::Encoder - Encoder Impl
// ================================================

/// Deflate encoder implementation (`EncoderImpl`).
class EncoderImpl {
  /// Format type.
  final int format;

  /// The compression level with which this compressor was created.
  final int compressionLevel;

  /// Minimum input size to actually attempt to compress it (depends on
  /// compression level).
  final int minInputSize;

  /// Frequency counters for the current block.
  final Freqs freqs = Freqs();

  /// Dynamic Huffman codes for the current block.
  final Codes codes = Codes();

  /// Static Huffman codes.
  final Codes staticCodes = Codes();

  /// Block split statistics for the currently pending block.
  final BlockSplitStats splitStats = BlockSplitStats();

  /// The "nice" match length: if a match of this length is found, choose it
  /// immediately without further consideration.
  final int niceMatchLength;

  /// The maximum search depth: consider at most this many potential matches
  /// at each position.
  final int maxSearchDepth;

  /// Temporary space for Huffman code output.
  final Precode precode = Precode();

  EncoderImpl(this.format, this.compressionLevel, this.minInputSize,
      this.niceMatchLength, this.maxSearchDepth);

  /// `prepare_func` (null for level 0).
  void prepare() {}

  /// `compress_func`: compresses [inNBytes] bytes of [inp] at [inOffset] to
  /// [out] at [outOffset] (with [outNBytesAvail] bytes available); returns
  /// the compressed size.
  int compress(Uint8List inp, int inOffset, int inNBytes, Uint8List out,
          int outOffset, int outNBytesAvail) =>
      0;
}

/// `GreedyEncoderImpl` - used by the greedy and lazy compressors.
final class GreedyEncoderImpl extends EncoderImpl {
  final bool lazy;

  /// Hash chains matchfinder.
  final HcMatchfinder hcMf = HcMatchfinder();

  /// The matches and literals that the parser has chosen for the current
  /// block (`Sequence sequences[]`): `litrunlen_and_length`, `offset`,
  /// `offset_symbol` and `length_slot` of each sequence.
  static const int kSequenceCount =
      (kEncoderSoftMaxBlockLength + kMinMatchLen - 1) ~/ kMinMatchLen + 1;
  final Uint32List seqLitrunlenAndLength = Uint32List(kSequenceCount);
  final Uint16List seqOffset = Uint16List(kSequenceCount);
  final Uint8List seqOffsetSymbol = Uint8List(kSequenceCount);
  final Uint8List seqLengthSlot = Uint8List(kSequenceCount);

  GreedyEncoderImpl(super.format, super.compressionLevel, super.minInputSize,
      super.niceMatchLength, super.maxSearchDepth, this.lazy);

  @override
  void prepare() => _prepareGreedyOrLazy(this);

  @override
  int compress(Uint8List inp, int inOffset, int inNBytes, Uint8List out,
          int outOffset, int outNBytesAvail) =>
      lazy
          ? _compressLazy(
              this, inp, inOffset, inNBytes, out, outOffset, outNBytesAvail)
          : _compressGreedy(
              this, inp, inOffset, inNBytes, out, outOffset, outNBytesAvail);
}

/// `NearOptimalEncoderImpl`.
final class NearOptimalEncoderImpl extends EncoderImpl {
  final int numOptimPasses;

  /// Binary tree matchfinder.
  final BtMatchfinder btMf = BtMatchfinder();

  /// Cached matches for the current block (`lz_match match_cache[]`: the
  /// `length` and `offset` of each entry). This array contains the matches
  /// that were found at each position in the block. Specifically, for each
  /// position, there is a list of matches found at that position, if any,
  /// sorted by strictly increasing length. In addition, following the matches
  /// for each position, there is a special 'lz_match' whose 'length' member
  /// contains the number of matches found at that position, and whose
  /// 'offset' member contains the literal at that position.
  static const int kMatchCacheSize =
      kEncoderMatchCacheLength + kEncoderMaxMatchesPerPos + kMaxMatchLen - 1;
  final Uint16List matchCacheLength = Uint16List(kMatchCacheSize);
  final Uint16List matchCacheOffset = Uint16List(kMatchCacheSize);

  /// Array of nodes, one per position, for running the minimum-cost path
  /// algorithm (`OptimumNode optimum_nodes[]`: `cost_to_end` and `item`).
  static const int kOptimumNodeCount =
      kEncoderSoftMaxBlockLength - 1 + kMaxMatchLen + 1;
  final Uint32List nodeCostToEnd = Uint32List(kOptimumNodeCount);
  final Uint32List nodeItem = Uint32List(kOptimumNodeCount);

  /// The current cost model being used.
  final Costs costs = Costs();

  /// A table that maps match offset to offset slot. This differs from
  /// kEncoderOffsetSlotLUT[] in that this is a full map, not a condensed one.
  final Uint8List offsetSlotFull = Uint8List(kMaxMatchOffset + 1);

  NearOptimalEncoderImpl(
      super.format,
      super.compressionLevel,
      super.minInputSize,
      super.niceMatchLength,
      super.maxSearchDepth,
      this.numOptimPasses);

  @override
  void prepare() => _prepareNearOptimal(this);

  @override
  int compress(Uint8List inp, int inOffset, int inNBytes, Uint8List out,
          int outOffset, int outNBytesAvail) =>
      _compressNearOptimal(
          this, inp, inOffset, inNBytes, out, outOffset, outNBytesAvail);
}

// bl::Compression::Deflate::Encoder - Heap
// ========================================

// Given the binary tree node A[subtree_idx] whose children already satisfy
// the maxheap property, swap the node with its greater child until it is
// greater than both its children, so that the maxheap property is satisfied
// in the subtree rooted at A[subtree_idx]. `A` is 1-based: element `i` is
// `a[base + i]`.
void _heapifySubtree(Uint32List a, int base, int length, int subtreeIdx) {
  final v = a[base + subtreeIdx];
  var parentIdx = subtreeIdx;
  int childIdx;

  while ((childIdx = parentIdx * 2) <= length) {
    if (childIdx < length && a[base + childIdx + 1] > a[base + childIdx]) {
      childIdx++;
    }
    if (v >= a[base + childIdx]) break;
    a[base + parentIdx] = a[base + childIdx];
    parentIdx = childIdx;
  }
  a[base + parentIdx] = v;
}

// Rearrange the array 'A' so that it satisfies the maxheap property. 'A' uses
// 1-based indices, so the children of A[i] are A[i*2] and A[i*2 + 1].
void _heapifyArray(Uint32List a, int base, int length) {
  for (var subtreeIdx = length ~/ 2; subtreeIdx >= 1; subtreeIdx--) {
    _heapifySubtree(a, base, length, subtreeIdx);
  }
}

/// `heap_sort()`: sorts [length] elements of [a] starting at [offset].
void _heapSort(Uint32List a, int offset, int length) {
  final base = offset - 1; // Use 1-based indices.

  _heapifyArray(a, base, length);

  while (length >= 2) {
    final tmp = a[base + length];
    a[base + length] = a[base + 1];
    a[base + 1] = tmp;
    length--;
    _heapifySubtree(a, base, length, 1);
  }
}

// bl::Compression::Deflate::Encoder - Huffman Tree Building
// =========================================================

const int kNumSymbolBits = 10;
const int kSymbolMask = (1 << kNumSymbolBits) - 1;

final Uint32List _sortCounters = Uint32List(kMaxSymbolCount);

/// `sort_symbols()`: sorts the symbols primarily by frequency and secondarily
/// by symbol value. Discards symbols with zero frequency and fills in an
/// array with the remaining symbols, along with their frequencies. The low
/// NUM_SYMBOL_BITS bits of each array entry will contain the symbol value,
/// and the remaining bits will contain the frequency.
///
/// Returns the number of entries in 'symout' that were filled. This is the
/// number of symbols that have nonzero frequency.
int _sortSymbols(int numSyms, Uint32List freqs, Uint8List lens, int lensOffset,
    Uint32List symout) {
  final numCounters = numSyms;
  final counters = _sortCounters;
  counters.fillRange(0, kMaxSymbolCount, 0);

  // Count the frequencies.
  for (var sym = 0; sym < numSyms; sym++) {
    final f = freqs[sym];
    counters[f < numCounters - 1 ? f : numCounters - 1]++;
  }

  // Make the counters cumulative, ignoring the zero-th, which counted symbols
  // with zero frequency. As a side effect, this calculates the number of
  // symbols with nonzero frequency.
  var numUsedSyms = 0;
  for (var i = 1; i < numCounters; i++) {
    final count = counters[i];
    counters[i] = numUsedSyms;
    numUsedSyms += count;
  }

  // Sort nonzero-frequency symbols using the counters. At the same time, set
  // the codeword lengths of zero-frequency symbols to 0.
  for (var sym = 0; sym < numSyms; sym++) {
    final freq = freqs[sym];
    if (freq != 0) {
      symout[counters[freq < numCounters - 1 ? freq : numCounters - 1]++] =
          sym | (freq << kNumSymbolBits);
    } else {
      lens[lensOffset + sym] = 0;
    }
  }

  // Sort the symbols counted in the last counter.
  _heapSort(symout, counters[numCounters - 2],
      counters[numCounters - 1] - counters[numCounters - 2]);

  return numUsedSyms;
}

/// `build_tree()`: builds the stripped-down Huffman tree (only non-leaf
/// nodes with parent pointers) in the array of sorted frequencies [a]
/// (which holds [symCount] >= 2 entries).
void _buildTree(Uint32List a, int symCount) {
  // Index, in `A`, of next lowest frequency symbol that has not yet been
  // processed.
  var i = 0;
  // Index, in `A`, of next lowest frequency parentless non-leaf node; or, if
  // equal to `e`, then no such node exists yet.
  var b = 0;
  // Index, in `A`, of next node to allocate as a non-leaf.
  var e = 0;

  do {
    // Choose the two next lowest frequency entries.
    final m = (i != symCount &&
            (b == e || (a[i] >>> kNumSymbolBits) <= (a[b] >>> kNumSymbolBits)))
        ? i++
        : b++;
    final n = (i != symCount &&
            (b == e || (a[i] >>> kNumSymbolBits) <= (a[b] >>> kNumSymbolBits)))
        ? i++
        : b++;

    // Allocate a non-leaf node and link the entries to it.
    //
    // If we link an entry that we're visiting for the first time (via index
    // `i`), then we're actually linking a leaf node and it will have no
    // effect, since the leaf will be overwritten with a non-leaf when index
    // `e` catches up to it. But it's not any slower to unconditionally set the
    // parent index.
    //
    // We also compute the frequency of the non-leaf node as the sum of its two
    // children's frequencies.
    final freqShifted = (a[m] & ~kSymbolMask) + (a[n] & ~kSymbolMask);
    a[m] = (a[m] & kSymbolMask) | (e << kNumSymbolBits);
    a[n] = (a[n] & kSymbolMask) | (e << kNumSymbolBits);
    a[e] = (a[e] & kSymbolMask) | freqShifted;
    e++;
  } while (symCount - e > 1);
  // When just one entry remains, it is a "leaf" that was linked to some other
  // node. We ignore it, since the rest of the array contains the non-leaves
  // which we need.
}

/// `compute_length_counts()`: given the stripped-down Huffman tree
/// constructed by build_tree(), determines the number of codewords that
/// should be assigned each possible length, taking into account the
/// length-limited constraint.
void _computeLengthCounts(
    Uint32List a, int rootIdx, Uint32List lenCounts, int maxCodewordLen) {
  // The key observations are:
  //
  // (1) We can traverse the non-leaf nodes of the tree, always visiting a
  //     parent before its children, by simply iterating through the array in
  //     reverse order. Consequently, we can compute the depth of each node in
  //     one pass, overwriting the parent indices with depths.
  //
  // (2) We can initially assume that in the real Huffman tree, both children
  //     of the root are leaves. This corresponds to two codewords of length
  //     1. Then, whenever we visit a (non-leaf) node during the traversal, we
  //     modify this assumption to account for the current node *not* being a
  //     leaf, but rather its two children being leaves. This causes the loss
  //     of one codeword for the current depth and the addition of two
  //     codewords for the current depth plus one.
  //
  // (3) We can handle the length-limited constraint fairly easily by simply
  //     using the largest length available when a depth exceeds
  //     max_codeword_len.

  for (var len = 0; len <= maxCodewordLen; len++) {
    lenCounts[len] = 0;
  }
  lenCounts[1] = 2;

  // Set the root node's depth to 0.
  a[rootIdx] &= kSymbolMask;

  for (var node = rootIdx - 1; node >= 0; node--) {
    // Calculate the depth of this node.
    final parent = a[node] >>> kNumSymbolBits;
    final parentDepth = a[parent] >>> kNumSymbolBits;
    final depth = parentDepth + 1;
    var len = depth;

    // Set the depth of this node so that it is available when its children
    // (if any) are processed.
    a[node] = (a[node] & kSymbolMask) | (depth << kNumSymbolBits);

    // If needed, decrease the length to meet the length-limited constraint.
    // This is not the optimal method for generating length-limited Huffman
    // codes! But it should be good enough.
    if (len >= maxCodewordLen) {
      len = maxCodewordLen;
      do {
        len--;
      } while (lenCounts[len] == 0);
    }

    // Account for the fact that we have a non-leaf node at the current depth.
    lenCounts[len]--;
    lenCounts[len + 1] += 2;
  }
}

final Uint32List _nextCodewords = Uint32List(kMaxCodeWordLen + 1);

/// `gen_codewords()`: generates the codewords for a canonical Huffman code.
void _genCodewords(Uint32List a, Uint8List lens, int lensOffset,
    Uint32List lenCounts, int maxCodewordLen, int numSyms) {
  // Given the number of codewords that will have each length, assign codeword
  // lengths to symbols. We do this by assigning the lengths in decreasing
  // order to the symbols sorted primarily by increasing frequency and
  // secondarily by increasing symbol value.
  for (var i = 0, len = maxCodewordLen; len >= 1; len--) {
    var count = lenCounts[len];
    while (count-- != 0) {
      lens[lensOffset + (a[i++] & kSymbolMask)] = len;
    }
  }

  // Generate the codewords themselves. We initialize the 'next_codewords'
  // array to provide the lexicographically first codeword of each length,
  // then assign codewords in symbol order. This produces a canonical code.
  final nextCodewords = _nextCodewords;
  nextCodewords[0] = 0;
  nextCodewords[1] = 0;
  for (var len = 2; len <= maxCodewordLen; len++) {
    nextCodewords[len] = (nextCodewords[len - 1] + lenCounts[len - 1]) << 1;
  }

  for (var sym = 0; sym < numSyms; sym++) {
    a[sym] = nextCodewords[lens[lensOffset + sym]]++;
  }
}

final Uint32List _lenCountsScratch = Uint32List(kMaxCodeWordLen + 1);

// bl::Compression::Deflate::Encoder - Huffman Code Building
// =========================================================

/// `make_canonical_huffman_code()`: given an alphabet and the frequency of
/// each symbol in it, constructs a length-limited canonical Huffman code.
void _makeCanonicalHuffmanCode(int numSyms, int maxCodewordLen,
    Uint32List freqs, Uint8List lens, int lensOffset, Uint32List codewords) {
  // We begin by sorting the symbols primarily by frequency and secondarily by
  // symbol value. As an optimization, the array used for this purpose ('A')
  // shares storage with the space in which we will eventually return the
  // codewords.
  final numUsedSyms = _sortSymbols(numSyms, freqs, lens, lensOffset, codewords);

  // A complete Huffman code must contain at least 2 codewords. Yet, it's
  // possible that fewer than 2 symbols were used. When this happens, it's
  // usually for the offset code (0-1 symbols used). But it's also
  // theoretically possible for the litlen and precodes (1 symbol used).
  //
  // Other DEFLATE compressors, including zlib, always send at least 2
  // codewords in order to make a complete Huffman code. We follow practice by
  // generating 2 codewords of length 1: codeword '0' for symbol 0, and
  // codeword '1' for another symbol - the used symbol if it exists and is not
  // symbol 0, otherwise symbol 1.
  if (numUsedSyms < 2) {
    final sym = numUsedSyms != 0 ? (codewords[0] & kSymbolMask) : 0;
    final nonzeroIdx = sym != 0 ? sym : 1;

    codewords[0] = 0;
    lens[lensOffset + 0] = 1;
    codewords[nonzeroIdx] = 1;
    lens[lensOffset + nonzeroIdx] = 1;
    return;
  }

  // Build a stripped-down version of the Huffman tree, sharing the array 'A'
  // with the symbol values. Then extract length counts from the tree and use
  // them to generate the final codewords.
  _buildTree(codewords, numUsedSyms);

  final lenCounts = _lenCountsScratch;
  _computeLengthCounts(codewords, numUsedSyms - 2, lenCounts, maxCodewordLen);
  _genCodewords(
      codewords, lens, lensOffset, lenCounts, maxCodewordLen, numSyms);
}

/// Clear the Huffman symbol frequency counters (`reset_symbol_frequencies`).
///
/// This must be called when starting a new DEFLATE block.
@pragma('vm:prefer-inline')
void _resetSymbolFrequencies(EncoderImpl impl) {
  impl.freqs.litlen.fillRange(0, kNumLitLenSymbols, 0);
  impl.freqs.offset.fillRange(0, kNumOffsetSymbols, 0);
}

/// `reverse16_bit_code()`: reverses the Huffman codeword [codeword], which is
/// [len] bits in length.
@pragma('vm:prefer-inline')
int _reverse16BitCode(int codeword, int len) {
  // NOTE: since no codewords are longer than 16 bits, we only need to reverse
  // the low 16 bits of the 'uint32_t'.
  codeword = ((codeword & 0x5555) << 1) | ((codeword & 0xAAAA) >>> 1);
  codeword = ((codeword & 0x3333) << 2) | ((codeword & 0xCCCC) >>> 2);
  codeword = ((codeword & 0x0F0F) << 4) | ((codeword & 0xF0F0) >>> 4);
  codeword = ((codeword & 0x00FF) << 8) | ((codeword & 0xFF00) >>> 8);

  // Return the high `len` bits of the bit-reversed 16-bit value.
  return codeword >>> (16 - len);
}

/// `deflate_make_huffman_code()`: makes a canonical Huffman code with
/// bit-reversed codewords.
///
/// Upstream's 64-bit path reverses four 16-bit codewords at a time in a
/// 64-bit register; the lanes never interact (all codewords are below 2^16),
/// so the per-codeword loop computes the same values.
void _deflateMakeHuffmanCode(int numSyms, int maxCodewordLen, Uint32List freqs,
    Uint8List lens, int lensOffset, Uint32List codewords) {
  _makeCanonicalHuffmanCode(
      numSyms, maxCodewordLen, freqs, lens, lensOffset, codewords);

  for (var sym = 0; sym < numSyms; sym++) {
    codewords[sym] = _reverse16BitCode(codewords[sym], lens[lensOffset + sym]);
  }
}

/// `deflate_make_huffman_codes()`: builds the literal/length and offset
/// Huffman codes for a DEFLATE block.
void _deflateMakeHuffmanCodes(Freqs freqs, Codes codes) {
  _deflateMakeHuffmanCode(kNumLitLenSymbols, kEncoderMaxLitlenCodewordLen,
      freqs.litlen, codes.lens, 0, codes.litlenCodewords);
  _deflateMakeHuffmanCode(kNumOffsetSymbols, kMaxOffsetCodeWordLen,
      freqs.offset, codes.lens, kNumLitLenSymbols, codes.offsetCodewords);
}

/// `init_static_codes()`: initializes `impl->static_codes`.
void _initStaticCodes(EncoderImpl impl) {
  final litlen = impl.freqs.litlen;
  litlen.fillRange(0, 144, 1 << (9 - 8));
  litlen.fillRange(144, 256, 1 << (9 - 9));
  litlen.fillRange(256, 280, 1 << (9 - 7));
  litlen.fillRange(280, 288, 1 << (9 - 8));

  impl.freqs.offset.fillRange(0, 32, 1 << (5 - 5));

  _deflateMakeHuffmanCodes(impl.freqs, impl.staticCodes);
}

/// `deflate_compute_precode_items()`.
int _deflateComputePrecodeItems(Uint8List lens, int numLens,
    Uint32List precodeFreqs, Uint32List precodeItems) {
  var itemptr = 0;
  var runStart = 0;

  precodeFreqs.fillRange(0, kNumPrecodeSymbols, 0);

  do {
    // Find the next run of codeword lengths.

    // len = the length being repeated.
    final len = lens[runStart];

    // Extend the run.
    var runEnd = runStart;
    do {
      runEnd++;
    } while (runEnd != numLens && len == lens[runEnd]);

    if (len == 0) {
      // Run of zeroes.

      // Symbol 18: RLE 11 to 138 zeroes at a time.
      while ((runEnd - runStart) >= 11) {
        var extraBits = (runEnd - runStart) - 11;
        if (extraBits > 0x7F) extraBits = 0x7F;
        precodeFreqs[18]++;
        precodeItems[itemptr++] = 18 | (extraBits << 5);
        runStart += 11 + extraBits;
      }

      // Symbol 17: RLE 3 to 10 zeroes at a time.
      if ((runEnd - runStart) >= 3) {
        var extraBits = (runEnd - runStart) - 3;
        if (extraBits > 0x7) extraBits = 0x7;
        precodeFreqs[17]++;
        precodeItems[itemptr++] = 17 | (extraBits << 5);
        runStart += 3 + extraBits;
      }
    } else {
      // A run of nonzero lengths.

      // Symbol 16: RLE 3 to 6 of the previous length.
      if ((runEnd - runStart) >= 4) {
        precodeFreqs[len]++;
        precodeItems[itemptr++] = len;
        runStart++;
        do {
          var extraBits = (runEnd - runStart) - 3;
          if (extraBits > 0x3) extraBits = 0x3;
          precodeFreqs[16]++;
          precodeItems[itemptr++] = 16 | (extraBits << 5);
          runStart += 3 + extraBits;
        } while ((runEnd - runStart) >= 3);
      }
    }

    // Output any remaining lengths without RLE.
    while (runStart != runEnd) {
      precodeFreqs[len]++;
      precodeItems[itemptr++] = len;
      runStart++;
    }
  } while (runStart != numLens);

  return itemptr;
}

/// `deflate_precompute_huffman_header()`: precomputes the information needed
/// to output Huffman codes.
void _deflatePrecomputeHuffmanHeader(EncoderImpl impl) {
  final precode = impl.precode;
  final lens = impl.codes.lens;

  // Compute how many litlen and offset symbols are needed.
  for (precode.litlenSymbolCount = kNumLitLenSymbols;
      precode.litlenSymbolCount > 257;
      precode.litlenSymbolCount--) {
    if (lens[precode.litlenSymbolCount - 1] != 0) {
      break;
    }
  }

  for (precode.offsetSymbolCount = kNumOffsetSymbols;
      precode.offsetSymbolCount > 1;
      precode.offsetSymbolCount--) {
    if (lens[kNumLitLenSymbols + precode.offsetSymbolCount - 1] != 0) {
      break;
    }
  }

  // If we're not using the full set of literal/length codeword lengths, then
  // temporarily move the offset codeword lengths over so that the
  // literal/length and offset codeword lengths are contiguous.
  if (precode.litlenSymbolCount != kNumLitLenSymbols) {
    lens.setRange(
        precode.litlenSymbolCount,
        precode.litlenSymbolCount + precode.offsetSymbolCount,
        lens,
        kNumLitLenSymbols);
  }

  // Compute the "items" (RLE / literal tokens and extra bits) with which the
  // codeword lengths in the larger code will be output.
  precode.itemCount = _deflateComputePrecodeItems(
      lens,
      precode.litlenSymbolCount + precode.offsetSymbolCount,
      precode.freqs,
      precode.items);

  // Build the precode.
  _deflateMakeHuffmanCode(kNumPrecodeSymbols, kMaxPreCodeWordLen, precode.freqs,
      precode.lens, 0, precode.codewords);

  // Count how many precode lengths we actually need to output.
  for (precode.explicitLenCount = kNumPrecodeSymbols;
      precode.explicitLenCount > 4;
      precode.explicitLenCount--) {
    if (precode.lens[kPrecodeLensPermutation[precode.explicitLenCount - 1]] !=
        0) {
      break;
    }
  }

  // Restore the offset codeword lengths if needed.
  if (precode.litlenSymbolCount != kNumLitLenSymbols) {
    lens.setRange(
        kNumLitLenSymbols,
        kNumLitLenSymbols + precode.offsetSymbolCount,
        lens,
        precode.litlenSymbolCount);
  }
}

// bl::Compression::Deflate::Encoder - Uncompressed Blocks
// =======================================================

/// `write_uncompressed_blocks()`.
void _writeUncompressedBlocks(OutputStream os, Uint8List data, int dataOffset,
    int dataSize, bool isFinal) {
  var blockSize = dataSize < 0xFFFF ? dataSize : 0xFFFF;
  var blockIsFinal = (isFinal && dataSize == blockSize) ? 1 : 0;

  // The first uncompressed block header must use the remaining BYTE (if any).
  // All consecutive block headers always start with new BYTE (as uncompressed
  // data is not a bit-stream, it's a byte-stream, so it ends on a byte
  // boundary).
  os.add(blockIsFinal, 1);
  os.add(BlockType.kUncompressed, 2);
  os.alignToBytes();
  os.flush();

  final buf = os.data;
  var ptr = os.ptr;

  for (;;) {
    buf[ptr] = blockSize & 0xFF;
    buf[ptr + 1] = blockSize >>> 8;
    ptr += 2;

    final nlen = blockSize ^ 0xFFFF;
    buf[ptr] = nlen & 0xFF;
    buf[ptr + 1] = nlen >>> 8;
    ptr += 2;

    buf.setRange(ptr, ptr + blockSize, data, dataOffset);
    dataOffset += blockSize;
    ptr += blockSize;

    dataSize -= blockSize;
    if (dataSize == 0) {
      break;
    }

    // Start another block.
    blockSize = dataSize < 0xFFFF ? dataSize : 0xFFFF;
    blockIsFinal = (isFinal && dataSize == blockSize) ? 1 : 0;

    buf[ptr] = blockIsFinal | (BlockType.kUncompressed << 1);
    ptr++;
  }

  os.ptr = ptr;
}

// bl::Compression::Deflate::Encoder - Block Writing
// =================================================

/// `flush_block()`: chooses the best type of block to use (dynamic Huffman,
/// static Huffman, or uncompressed), then outputs it.
void _flushBlock(EncoderImpl impl, OutputStream os, Uint8List inp,
    int blockBegin, int blockLength, bool isFinalBlock, bool useItemList) {
  // Costs are measured in bits.
  var staticCost = 0;
  var dynamicCost = 0;

  final freqs = impl.freqs;
  final precode = impl.precode;

  // Tally the end-of-block symbol.
  freqs.litlen[kEndOfBlock]++;

  // Build dynamic Huffman codes.
  _deflateMakeHuffmanCodes(freqs, impl.codes);

  // Account for the cost of sending dynamic Huffman codes.
  _deflatePrecomputeHuffmanHeader(impl);
  dynamicCost += 5 + 5 + 4 + (3 * precode.explicitLenCount);

  for (var sym = 0; sym < kNumPrecodeSymbols; sym++) {
    final extra = _kDeflateExtraPrecodeBitCount[sym];
    dynamicCost += precode.freqs[sym] * (extra + precode.lens[sym]);
  }

  final dynLens = impl.codes.lens;
  final staticLens = impl.staticCodes.lens;

  // Account for the cost of encoding literals.
  var staticLen8 = 0;
  for (var sym = 0; sym < 144; sym++) {
    staticLen8 += freqs.litlen[sym];
    dynamicCost += freqs.litlen[sym] * dynLens[sym];
  }

  var staticLen9 = 0;
  for (var sym = 144; sym < 256; sym++) {
    staticLen9 += freqs.litlen[sym];
    dynamicCost += freqs.litlen[sym] * dynLens[sym];
  }

  // Account for the cost of encoding the end-of-block symbol.
  staticCost += 7 + (staticLen8 * 8) + (staticLen9 * 9);
  dynamicCost += dynLens[kEndOfBlock];

  // Account for the cost of encoding lengths.
  for (var sym = kFirstLengthSymbol; sym < kFirstLengthSymbol + 29; sym++) {
    final extra = kEncoderExtraLengthBitCount[sym - kFirstLengthSymbol];
    staticCost += freqs.litlen[sym] * (extra + staticLens[sym]);
    dynamicCost += freqs.litlen[sym] * (extra + dynLens[sym]);
  }

  // Account for the cost of encoding offsets.
  for (var sym = 0; sym < 30; sym++) {
    final extra = kEncoderExtraOffsetBitCount[sym];
    staticCost += freqs.offset[sym] * (extra + 5);
    dynamicCost +=
        freqs.offset[sym] * (extra + dynLens[kNumLitLenSymbols + sym]);
  }

  staticCost &= 0xFFFFFFFF;
  dynamicCost &= 0xFFFFFFFF;

  // Compute the cost of using uncompressed blocks.
  final uncompressedCost = (((-(os.bitLength + 3)) & 7) +
          32 +
          (40 * (divRoundUp(blockLength, 0xFFFF) - 1)) +
          (8 * blockLength)) &
      0xFFFFFFFF;

  // Choose the cheapest block type.
  final huffmanCost = staticCost < dynamicCost ? staticCost : dynamicCost;
  if (uncompressedCost < huffmanCost) {
    _writeUncompressedBlocks(os, inp, blockBegin, blockLength, isFinalBlock);
    return;
  }

  final blockType = staticCost < dynamicCost
      ? BlockType.kStaticHuffman
      : BlockType.kDynamicHuffman;
  final codes = staticCost < dynamicCost ? impl.staticCodes : impl.codes;

  final buf = os.view;
  final words = os.words;
  var bitWord = os.bitWord;
  var bitLength = os.bitLength;
  var ptr = os.ptr;

  // Output Huffman Block Header
  // ---------------------------

  bitWord |= (isFinalBlock ? 1 : 0) << bitLength;
  bitLength += 1;
  bitWord |= blockType << bitLength;
  bitLength += 2;

  // Output the Huffman Codes (Dynamic Huffman Blocks Only)
  // ------------------------------------------------------

  if (blockType == BlockType.kDynamicHuffman) {
    void add(int bits, int count) {
      bitWord |= bits << bitLength;
      bitLength += count;
    }

    void flush() {
      final n = bitLength >>> 3;
      storeOutput64(words, buf, ptr, bitWord);
      ptr += n;
      bitWord = n == 8 ? 0 : bitWord >>> (n * 8);
      bitLength &= 7;
    }

    // Total bits - header(3) + 5 + 5 + 4 + 2 * 3 -> 22 bits for block header
    // and precode with 2 lens.
    add(precode.litlenSymbolCount - 257, 5);
    add(precode.offsetSymbolCount - 1, 5);
    add(precode.explicitLenCount - 4, 4);
    add(precode.lens[kPrecodeLensPermutation[0]], 3);
    add(precode.lens[kPrecodeLensPermutation[1]], 3);
    flush();

    // Output the remaining lens of the codewords in the precode.
    // kNumPrecodeSymbols == 19 -> at most (19 - 2) * 3 bits will be written
    // (51 bits).
    for (var i = 2; i < precode.explicitLenCount; i++) {
      add(precode.lens[kPrecodeLensPermutation[i]], 3);
    }
    flush();

    // Output the encoded lengths of the codewords in the larger code.
    for (var i = 0; i < precode.itemCount; i++) {
      final precodeItem = precode.items[i];
      final precodeSym = precodeItem & 0x1F;
      add(precode.codewords[precodeSym], precode.lens[precodeSym]);

      if (precodeSym >= 16) {
        if (precodeSym == 16) {
          add(precodeItem >>> 5, 2);
        } else if (precodeSym == 17) {
          add(precodeItem >>> 5, 3);
        } else {
          add(precodeItem >>> 5, 7);
        }
      }
      flush();
    }
  } else if (staticCost < uncompressedCost) {
    final n = bitLength >>> 3;
    storeOutput64(words, buf, ptr, bitWord);
    ptr += n;
    bitWord = n == 8 ? 0 : bitWord >>> (n * 8);
    bitLength &= 7;
  }

  // Output Literals and Matches
  // ---------------------------

  final litlenCodewords = codes.litlenCodewords;
  final litlenLens = codes.litlenLens;
  final offsetCodewords = codes.offsetCodewords;
  final offsetLens = codes.offsetLens;

  if (!useItemList) {
    final greedyImpl = impl as GreedyEncoderImpl;
    final seqLitrunlenAndLength = greedyImpl.seqLitrunlenAndLength;
    var seq = 0;
    var inNext = blockBegin;

    for (;;) {
      final litrunlenAndLength = seqLitrunlenAndLength[seq];
      var litrunlen = litrunlenAndLength & 0x7FFFFF;
      final length = litrunlenAndLength >>> 23;

      if (litrunlen != 0) {
        while (litrunlen >= 4) {
          final lit0 = inp[inNext + 0];
          final lit1 = inp[inNext + 1];
          final lit2 = inp[inNext + 2];
          final lit3 = inp[inNext + 3];

          bitWord |= litlenCodewords[lit0] << bitLength;
          bitLength += litlenLens[lit0];
          // flushIfCannotBufferN<2 * kEncoderMaxLitlenCodewordLen>() - no-op.

          bitWord |= litlenCodewords[lit1] << bitLength;
          bitLength += litlenLens[lit1];
          // flushIfCannotBufferN<3 * kEncoderMaxLitlenCodewordLen>() - no-op.

          bitWord |= litlenCodewords[lit2] << bitLength;
          bitLength += litlenLens[lit2];
          // flushIfCannotBufferN<4 * kEncoderMaxLitlenCodewordLen>() - no-op.

          bitWord |= litlenCodewords[lit3] << bitLength;
          bitLength += litlenLens[lit3];

          final n = bitLength >>> 3;
          storeOutput64(words, buf, ptr, bitWord);
          ptr += n;
          bitWord = n == 8 ? 0 : bitWord >>> (n * 8);
          bitLength &= 7;

          inNext += 4;
          litrunlen -= 4;
        }

        if (litrunlen >= 1) {
          final lit0 = inp[inNext + 0];
          bitWord |= litlenCodewords[lit0] << bitLength;
          bitLength += litlenLens[lit0];

          if (litrunlen >= 2) {
            final lit1 = inp[inNext + 1];
            bitWord |= litlenCodewords[lit1] << bitLength;
            bitLength += litlenLens[lit1];

            if (litrunlen >= 3) {
              final lit2 = inp[inNext + 2];
              bitWord |= litlenCodewords[lit2] << bitLength;
              bitLength += litlenLens[lit2];
            }
          }

          final n = bitLength >>> 3;
          storeOutput64(words, buf, ptr, bitWord);
          ptr += n;
          bitWord = n == 8 ? 0 : bitWord >>> (n * 8);
          bitLength &= 7;
          inNext += litrunlen;
        }
      }

      if (length == 0) {
        break;
      }

      inNext += length;
      final lengthSlot = greedyImpl.seqLengthSlot[seq];
      final litlenSymbol = kFirstLengthSymbol + lengthSlot;

      // Match length + extra bits.
      bitWord |= litlenCodewords[litlenSymbol] << bitLength;
      bitLength += litlenLens[litlenSymbol];
      bitWord |= (length - kEncoderLengthSlotBase[lengthSlot]) << bitLength;
      bitLength += kEncoderExtraLengthBitCount[lengthSlot];

      // Match offset + extra bits.
      final offsetSymbol = greedyImpl.seqOffsetSymbol[seq];
      bitWord |= offsetCodewords[offsetSymbol] << bitLength;
      bitLength += offsetLens[offsetSymbol];
      bitWord |=
          (greedyImpl.seqOffset[seq] - kEncoderOffsetSlotBase[offsetSymbol]) <<
              bitLength;
      bitLength += kEncoderExtraOffsetBitCount[offsetSymbol];

      final n = bitLength >>> 3;
      storeOutput64(words, buf, ptr, bitWord);
      ptr += n;
      bitWord = n == 8 ? 0 : bitWord >>> (n * 8);
      bitLength &= 7;

      seq++;
    }
  } else {
    // Follow the minimum-cost path in the graph of possible match/literal
    // choices for the current block and write out the matches/literals using
    // the specified Huffman codes.
    final optimalImpl = impl as NearOptimalEncoderImpl;
    final nodeItem = optimalImpl.nodeItem;
    final offsetSlotFull = optimalImpl.offsetSlotFull;

    var curNode = 0;
    final endNode = blockLength;

    do {
      final item = nodeItem[curNode];
      final length = item & kNOOptimumLengthMask;
      final offset = item >>> kNOOptimumOffsetShift;

      if (length == 1) {
        // Literal.
        final litlenSymbol = offset;
        bitWord |= litlenCodewords[litlenSymbol] << bitLength;
        bitLength += litlenLens[litlenSymbol];
      } else {
        // Match length + extra bits.
        final lengthSlot = kEncoderLengthSlotLUT[length];
        final litlenSymbol = kFirstLengthSymbol + lengthSlot;

        bitWord |= litlenCodewords[litlenSymbol] << bitLength;
        bitLength += litlenLens[litlenSymbol];
        bitWord |= (length - kEncoderLengthSlotBase[lengthSlot]) << bitLength;
        bitLength += kEncoderExtraLengthBitCount[lengthSlot];

        // Match offset + extra bits.
        final offsetSlot = offsetSlotFull[offset];
        bitWord |= offsetCodewords[offsetSlot] << bitLength;
        bitLength += offsetLens[offsetSlot];
        bitWord |= (offset - kEncoderOffsetSlotBase[offsetSlot]) << bitLength;
        bitLength += kEncoderExtraOffsetBitCount[offsetSlot];
      }

      final n = bitLength >>> 3;
      storeOutput64(words, buf, ptr, bitWord);
      ptr += n;
      bitWord = n == 8 ? 0 : bitWord >>> (n * 8);
      bitLength &= 7;

      curNode += length;
    } while (curNode != endNode);
  }

  // Output Huffman End of Block
  // ---------------------------

  bitWord |= litlenCodewords[kEndOfBlock] << bitLength;
  bitLength += litlenLens[kEndOfBlock];
  {
    final n = bitLength >>> 3;
    storeOutput64(words, buf, ptr, bitWord);
    ptr += n;
    bitWord = n == 8 ? 0 : bitWord >>> (n * 8);
    bitLength &= 7;
  }

  os.bitWord = bitWord;
  os.bitLength = bitLength;
  os.ptr = ptr;
}

/// `finish_sequence()`.
@pragma('vm:prefer-inline')
void _finishSequence(GreedyEncoderImpl impl, int seq, int litrunlen) {
  impl.seqLitrunlenAndLength[seq] = litrunlen;
}

// Block splitting algorithm. The problem is to decide when it is worthwhile to
// start a new block with new Huffman codes. There is a theoretically optimal
// solution: recursively consider every possible block split, considering the
// exact cost of each block, and choose the minimum cost approach. But this is
// far too slow. Instead, as an approximation, we can count symbols and after
// every N symbols, compare the expected distribution of symbols based on the
// previous data with the actual distribution. If they differ "by enough",
// then start a new block.
//
// As an optimization and heuristic, we don't distinguish between every symbol
// but rather we combine many symbols into a single "observation type". For
// literals we only look at the high bits and low bits, and for matches we only
// look at whether the match is long or not.
//
// For determining whether the frequency distributions are "different enough"
// to start a new block, the simply heuristic of splitting when the sum of
// absolute differences exceeds a constant seems to be good enough. We also add
// a number proportional to the block length so that the algorithm is more
// likely to end long blocks than short blocks.

/// `init_block_split_stats()`: initializes the block split statistics when
/// starting a new block.
void _initBlockSplitStats(BlockSplitStats stats) {
  stats.newObservations.fillRange(0, kNumObservationTypes, 0);
  stats.observations.fillRange(0, kNumObservationTypes, 0);
  stats.numNewObservations = 0;
  stats.numObservations = 0;
}

/// `observe_literal()`: literal observation.
///
/// Heuristic: use the top 2 bits and low 1 bits of the literal, for 8
/// possible literal observation types.
@pragma('vm:prefer-inline')
void _observeLiteral(BlockSplitStats stats, int lit) {
  stats.newObservations[((lit >>> 5) & 0x6) | (lit & 1)]++;
  stats.numNewObservations++;
}

/// `observe_match()`: match observation.
///
/// Heuristic: use one observation type for "short match" and one observation
/// type for "long match".
@pragma('vm:prefer-inline')
void _observeMatch(BlockSplitStats stats, int length) {
  stats.newObservations[kNumLiteralObservationTypes + (length >= 9 ? 1 : 0)]++;
  stats.numNewObservations++;
}

/// `do_end_block_check()`.
bool _doEndBlockCheck(BlockSplitStats stats, int blockLength) {
  if (stats.numObservations > 0) {
    // To avoid slow divisions, we do not divide by `num_observations`, but
    // rather do all math with the numbers multiplied by `num_observations`.
    var totalDelta = 0;

    for (var i = 0; i < kNumObservationTypes; i++) {
      final expected =
          (stats.observations[i] * stats.numNewObservations) & 0xFFFFFFFF;
      final actual =
          (stats.newObservations[i] * stats.numObservations) & 0xFFFFFFFF;
      final delta = (actual > expected) ? actual - expected : expected - actual;

      totalDelta = (totalDelta + delta) & 0xFFFFFFFF;
    }

    // Ready to end the block?
    if (((totalDelta + (blockLength ~/ 4096) * stats.numObservations) &
            0xFFFFFFFF) >=
        ((kEncoderNumObservationsPerBlockCheck *
                200 ~/
                512 *
                stats.numObservations) &
            0xFFFFFFFF)) {
      return true;
    }
  }

  for (var i = 0; i < kNumObservationTypes; i++) {
    stats.numObservations += stats.newObservations[i];
    stats.observations[i] += stats.newObservations[i];
    stats.newObservations[i] = 0;
  }

  stats.numNewObservations = 0;
  return false;
}

/// `should_end_block()`.
@pragma('vm:prefer-inline')
bool _shouldEndBlock(
    BlockSplitStats stats, int inBlockBegin, int inNext, int inEnd) {
  // Ready to check block split statistics?
  if (stats.numNewObservations < kEncoderNumObservationsPerBlockCheck ||
      inNext - inBlockBegin < kEncoderMinBlockLength ||
      inEnd - inNext < kEncoderMinBlockLength) {
    return false;
  }

  return _doEndBlockCheck(stats, inNext - inBlockBegin);
}

// bl::Compression::Deflate::Encoder - Prepare
// ===========================================

/// `init_offset_slot_full()`.
void _initOffsetSlotFull(NearOptimalEncoderImpl impl) {
  for (var offsetSlot = 0; offsetSlot < 30; offsetSlot++) {
    var offset = kEncoderOffsetSlotBase[offsetSlot];
    final offsetEnd = offset + (1 << kEncoderExtraOffsetBitCount[offsetSlot]);
    do {
      impl.offsetSlotFull[offset] = offsetSlot;
    } while (++offset != offsetEnd);
  }
}

void _prepareGreedyOrLazy(EncoderImpl impl) {
  _initStaticCodes(impl);
}

void _prepareNearOptimal(NearOptimalEncoderImpl impl) {
  _initStaticCodes(impl);
  _initOffsetSlotFull(impl);
}

// bl::Compression::Deflate::Encoder - Greedy Compressor
// =====================================================
//
// The parse loops of the greedy and lazy compressors (the loops that end a
// block) run in separate functions ([_greedyParse], [_lazyParse]) that make
// no calls: the matchfinder slides its window inline and the only call of
// the loop condition (`do_end_block_check()`, made when enough observations
// were collected) is made by the caller - the parse function returns to it
// and is called again when the block continues. Values that live across a
// call are spilled and reloaded in every iteration of a loop that contains
// the call in AOT code, even when the call is rare.

/// The state of a parse loop between calls of its parse function.
final class _ParseState {
  int inNext = 0;
  int litrunlen = 0;
  int nextSeq = 0;
  int maxLen = 0;
  int niceLen = 0;
}

/// `compress_greedy()`: the "greedy" DEFLATE compressor. It always chooses
/// the longest match.
int _compressGreedy(GreedyEncoderImpl impl, Uint8List inp, int inOffset,
    int inNBytes, Uint8List out, int outOffset, int outNBytesAvail) {
  final os = OutputStream();
  os.init(out, outOffset, outNBytesAvail);

  final view = ByteData.sublistView(inp);
  final mf = impl.hcMf;
  final splitStats = impl.splitStats;
  final mfResult = HcMatchfinderResult();
  final st = _ParseState();

  st.inNext = inOffset;
  final inEnd = inOffset + inNBytes;
  mf.inBase = inOffset;

  st.maxLen = kMaxMatchLen;
  st.niceLen =
      impl.niceMatchLength < st.maxLen ? impl.niceMatchLength : st.maxLen;
  final nextHashes = Uint32List(2);

  hcMatchfinderInit(mf);

  do {
    // Starting a new DEFLATE block.
    final inBlockBegin = st.inNext;
    final remainingAll = inEnd - st.inNext;
    final inMaxBlockEnd = st.inNext +
        (remainingAll < kEncoderSoftMaxBlockLength
            ? remainingAll
            : kEncoderSoftMaxBlockLength);

    st.litrunlen = 0;
    st.nextSeq = 0;

    _initBlockSplitStats(splitStats);
    _resetSymbolFrequencies(impl);

    while (_greedyParse(impl, inp, view, inEnd, inBlockBegin, inMaxBlockEnd,
            nextHashes, mfResult, st) &&
        !_doEndBlockCheck(splitStats, st.inNext - inBlockBegin)) {}

    _finishSequence(impl, st.nextSeq, st.litrunlen);
    _flushBlock(impl, os, inp, inBlockBegin, st.inNext - inBlockBegin,
        st.inNext == inEnd, false);
  } while (st.inNext != inEnd);

  os.flushFinalByte();
  return os.byteOffset();
}

/// The parse loop of [_compressGreedy] (see the section comment). Returns
/// true when `do_end_block_check()` has to decide whether the block ends,
/// false when the block ends.
@pragma('vm:never-inline')
bool _greedyParse(
    GreedyEncoderImpl impl,
    Uint8List inp,
    ByteData view,
    int inEnd,
    int inBlockBegin,
    int inMaxBlockEnd,
    Uint32List nextHashes,
    HcMatchfinderResult mfResult,
    _ParseState st) {
  final mf = impl.hcMf;
  final splitStats = impl.splitStats;
  final newObservations = splitStats.newObservations;
  final litlenFreqs = impl.freqs.litlen;
  final offsetFreqs = impl.freqs.offset;
  final seqLitrunlenAndLength = impl.seqLitrunlenAndLength;
  final seqOffset = impl.seqOffset;
  final seqLengthSlot = impl.seqLengthSlot;
  final seqOffsetSymbol = impl.seqOffsetSymbol;
  final maxSearchDepth = impl.maxSearchDepth;

  var inNext = st.inNext;
  var litrunlen = st.litrunlen;
  var nextSeq = st.nextSeq;
  var maxLen = st.maxLen;
  var niceLen = st.niceLen;
  var numNewObservations = splitStats.numNewObservations;
  bool check;

  for (;;) {
    // Decrease the maximum and nice match lengths if we're approaching the
    // end of the input buffer.
    if (maxLen > inEnd - inNext) {
      maxLen = inEnd - inNext;
      if (maxLen < niceLen) niceLen = maxLen;
    }

    final length = hcMatchfinderLongestMatch(
        mf,
        inp,
        view,
        inNext,
        kMinMatchLen - 1,
        maxLen,
        niceLen,
        maxSearchDepth,
        nextHashes,
        mfResult);

    if (length >= kMinMatchLen) {
      // Match found (`choose_match()`).
      final offset = mfResult.offset;
      final lengthSlot = kEncoderLengthSlotLUT[length];
      final offsetSlot = deflateGetOffsetSlot(offset);

      litlenFreqs[257 + lengthSlot]++;
      offsetFreqs[offsetSlot]++;

      seqLitrunlenAndLength[nextSeq] = (length << 23) | litrunlen;
      seqOffset[nextSeq] = offset;
      seqLengthSlot[nextSeq] = lengthSlot;
      seqOffsetSymbol[nextSeq] = offsetSlot;

      litrunlen = 0;
      nextSeq++;

      // `observe_match()`.
      newObservations[kNumLiteralObservationTypes + (length >= 9 ? 1 : 0)]++;
      numNewObservations++;
      inNext = hcMatchfinderSkipPositions(
          mf, view, inNext + 1, inEnd, length - 1, nextHashes);
    } else {
      // No match found.
      final lit = inp[inNext];
      litlenFreqs[lit]++; // choose_literal()
      litrunlen++;
      // `observe_literal()`.
      newObservations[((lit >>> 5) & 0x6) | (lit & 1)]++;
      numNewObservations++;
      inNext++;
    }

    // Check if it's time to output another block (`should_end_block()`).
    if (inNext >= inMaxBlockEnd) {
      check = false;
      break;
    }
    if (numNewObservations >= kEncoderNumObservationsPerBlockCheck &&
        inNext - inBlockBegin >= kEncoderMinBlockLength &&
        inEnd - inNext >= kEncoderMinBlockLength) {
      check = true;
      break;
    }
  }

  st.inNext = inNext;
  st.litrunlen = litrunlen;
  st.nextSeq = nextSeq;
  st.maxLen = maxLen;
  st.niceLen = niceLen;
  splitStats.numNewObservations = numNewObservations;
  return check;
}

// bl::Compression::Deflate::Encoder - Lazy Compressor
// ===================================================

/// `compress_lazy()`: the "lazy" DEFLATE compressor. Before choosing a match,
/// it checks to see if there's a longer match at the next position. If yes,
/// it outputs a literal and continues to the next position. If no, it
/// outputs the match.
int _compressLazy(GreedyEncoderImpl impl, Uint8List inp, int inOffset,
    int inNBytes, Uint8List out, int outOffset, int outNBytesAvail) {
  final os = OutputStream();
  os.init(out, outOffset, outNBytesAvail);

  final view = ByteData.sublistView(inp);
  final mf = impl.hcMf;
  final splitStats = impl.splitStats;
  final mfResult = HcMatchfinderResult();
  final st = _ParseState();

  st.inNext = inOffset;
  final inEnd = inOffset + inNBytes;
  mf.inBase = inOffset;
  st.maxLen = kMaxMatchLen;
  st.niceLen =
      impl.niceMatchLength < st.maxLen ? impl.niceMatchLength : st.maxLen;
  final nextHashes = Uint32List(2);

  hcMatchfinderInit(mf);

  do {
    // Starting a new DEFLATE block.
    final inBlockBegin = st.inNext;
    final remainingAll = inEnd - st.inNext;
    final inMaxBlockEnd = st.inNext +
        (remainingAll < kEncoderSoftMaxBlockLength
            ? remainingAll
            : kEncoderSoftMaxBlockLength);
    st.litrunlen = 0;
    st.nextSeq = 0;

    _initBlockSplitStats(splitStats);
    _resetSymbolFrequencies(impl);

    while (_lazyParse(impl, inp, view, inEnd, inBlockBegin, inMaxBlockEnd,
            nextHashes, mfResult, st) &&
        !_doEndBlockCheck(splitStats, st.inNext - inBlockBegin)) {}

    _finishSequence(impl, st.nextSeq, st.litrunlen);
    _flushBlock(impl, os, inp, inBlockBegin, st.inNext - inBlockBegin,
        st.inNext == inEnd, false);
  } while (st.inNext != inEnd);

  os.flushFinalByte();
  return os.byteOffset();
}

/// The parse loop of [_compressLazy] (see [_greedyParse]).
@pragma('vm:never-inline')
bool _lazyParse(
    GreedyEncoderImpl impl,
    Uint8List inp,
    ByteData view,
    int inEnd,
    int inBlockBegin,
    int inMaxBlockEnd,
    Uint32List nextHashes,
    HcMatchfinderResult mfResult,
    _ParseState st) {
  final mf = impl.hcMf;
  final splitStats = impl.splitStats;
  final newObservations = splitStats.newObservations;
  final litlenFreqs = impl.freqs.litlen;
  final offsetFreqs = impl.freqs.offset;
  final seqLitrunlenAndLength = impl.seqLitrunlenAndLength;
  final seqOffset = impl.seqOffset;
  final seqLengthSlot = impl.seqLengthSlot;
  final seqOffsetSymbol = impl.seqOffsetSymbol;
  final maxSearchDepth = impl.maxSearchDepth;

  var inNext = st.inNext;
  var litrunlen = st.litrunlen;
  var nextSeq = st.nextSeq;
  var maxLen = st.maxLen;
  var niceLen = st.niceLen;
  var numNewObservations = splitStats.numNewObservations;
  bool check;

  for (;;) {
    if (inEnd - inNext < kMaxMatchLen) {
      maxLen = inEnd - inNext;
      if (maxLen < niceLen) niceLen = maxLen;
    }

    // Find the longest match at the current position.
    var curLen = hcMatchfinderLongestMatch(
        mf,
        inp,
        view,
        inNext,
        kMinMatchLen - 1,
        maxLen,
        niceLen,
        maxSearchDepth,
        nextHashes,
        mfResult);
    var curOffset = mfResult.offset;
    inNext += 1;

    if (curLen < kMinMatchLen) {
      // No match found. Choose a literal.
      final lit = inp[inNext - 1];
      litlenFreqs[lit]++; // choose_literal()
      litrunlen++;
      // `observe_literal()`.
      newObservations[((lit >>> 5) & 0x6) | (lit & 1)]++;
      numNewObservations++;
    } else {
      // have_cur_match:
      for (;;) {
        // We have a match at the current position (`observe_match()`).
        newObservations[kNumLiteralObservationTypes + (curLen >= 9 ? 1 : 0)]++;
        numNewObservations++;

        // If the current match is very long, choose it immediately.
        if (curLen >= niceLen) {
          // choose_match()
          final lengthSlot = kEncoderLengthSlotLUT[curLen];
          final offsetSlot = deflateGetOffsetSlot(curOffset);
          litlenFreqs[257 + lengthSlot]++;
          offsetFreqs[offsetSlot]++;
          seqLitrunlenAndLength[nextSeq] = (curLen << 23) | litrunlen;
          seqOffset[nextSeq] = curOffset;
          seqLengthSlot[nextSeq] = lengthSlot;
          seqOffsetSymbol[nextSeq] = offsetSlot;
          litrunlen = 0;
          nextSeq++;

          inNext = hcMatchfinderSkipPositions(
              mf, view, inNext, inEnd, curLen - 1, nextHashes);
          break;
        }

        // Try to find a match at the next position.
        //
        // NOTE: since we already have a match at the *current* position, we
        // use only half the `max_search_depth` when checking the *next*
        // position. This is a useful trade-off because it's more worthwhile
        // to use a greater search depth on the initial match.
        if (inEnd - inNext < kMaxMatchLen) {
          maxLen = inEnd - inNext;
          if (maxLen < niceLen) niceLen = maxLen;
        }

        final nextLen = hcMatchfinderLongestMatch(mf, inp, view, inNext, curLen,
            maxLen, niceLen, maxSearchDepth ~/ 2, nextHashes, mfResult);
        final nextOffset = mfResult.offset;
        inNext += 1;

        if (nextLen > curLen) {
          // Found a longer match at the next position. Output a literal. Then
          // the next match becomes the current match.
          litlenFreqs[inp[inNext - 2]]++; // choose_literal()
          litrunlen++;
          curLen = nextLen;
          curOffset = nextOffset;
          continue; // goto have_cur_match
        }

        // No longer match at the next position. Output the current match.
        final lengthSlot = kEncoderLengthSlotLUT[curLen];
        final offsetSlot = deflateGetOffsetSlot(curOffset);
        litlenFreqs[257 + lengthSlot]++;
        offsetFreqs[offsetSlot]++;
        seqLitrunlenAndLength[nextSeq] = (curLen << 23) | litrunlen;
        seqOffset[nextSeq] = curOffset;
        seqLengthSlot[nextSeq] = lengthSlot;
        seqOffsetSymbol[nextSeq] = offsetSlot;
        litrunlen = 0;
        nextSeq++;

        inNext = hcMatchfinderSkipPositions(
            mf, view, inNext, inEnd, curLen - 2, nextHashes);
        break;
      }
    }

    // Check if it's time to output another block (`should_end_block()`).
    if (inNext >= inMaxBlockEnd) {
      check = false;
      break;
    }
    if (numNewObservations >= kEncoderNumObservationsPerBlockCheck &&
        inNext - inBlockBegin >= kEncoderMinBlockLength &&
        inEnd - inNext >= kEncoderMinBlockLength) {
      check = true;
      break;
    }
  }

  st.inNext = inNext;
  st.litrunlen = litrunlen;
  st.nextSeq = nextSeq;
  st.maxLen = maxLen;
  st.niceLen = niceLen;
  splitStats.numNewObservations = numNewObservations;
  return check;
}

// bl::Compression::Deflate::Encoder - Near-Optimal Compressor
// ===========================================================

/// `near_optimal_tally_item_list()`: follows the minimum-cost path in the
/// graph of possible match/literal choices for the current block and computes
/// the frequencies of the Huffman symbols that would be needed to output
/// those matches and literals.
void _nearOptimalTallyItemList(NearOptimalEncoderImpl impl, int blockLength) {
  final nodeItem = impl.nodeItem;
  final litlenFreqs = impl.freqs.litlen;
  final offsetFreqs = impl.freqs.offset;
  final offsetSlotFull = impl.offsetSlotFull;
  var curNode = 0;
  final endNode = blockLength;

  do {
    final item = nodeItem[curNode];
    final length = item & kNOOptimumLengthMask;
    final offset = item >>> kNOOptimumOffsetShift;

    if (length == 1) {
      // Literal.
      litlenFreqs[offset]++;
    } else {
      // Match.
      litlenFreqs[257 + kEncoderLengthSlotLUT[length]]++;
      offsetFreqs[offsetSlotFull[offset]]++;
    }
    curNode += length;
  } while (curNode != endNode);
}

/// A scaling factor that makes it possible to consider fractional bit costs.
/// A token requiring 'n' bits to represent has cost n << kNOCostShift.
const int kNOCostShift = 3;

const int kNOLiteralCost = 66; // 8.25 bits/symbol.
const int kNOLengthSlotCost = 60; // 7.5 bits/symbol.
const int kNOOffsetSlotCost = 39; // 4.875 bits/symbol.

@pragma('vm:prefer-inline')
int _defaultLiteralCost(int literal) => kNOLiteralCost;

@pragma('vm:prefer-inline')
int _defaultLengthSlotCost(int lengthSlot) =>
    kNOLengthSlotCost +
    (kEncoderExtraLengthBitCount[lengthSlot] << kNOCostShift);

@pragma('vm:prefer-inline')
int _defaultOffsetSlotCost(int offsetSlot) =>
    kNOOffsetSlotCost +
    (kEncoderExtraOffsetBitCount[offsetSlot] << kNOCostShift);

/// `near_optimal_set_default_costs()`: sets default symbol costs for the
/// first block's first optimization pass.
///
/// It works well to assume that each symbol is equally probable. However, we
/// intentionally bias the parse towards matches rather than literals by using
/// a slightly lower default cost for length symbols than for literals.
void _nearOptimalSetDefaultCosts(NearOptimalEncoderImpl impl) {
  final costs = impl.costs;

  // Literals.
  for (var i = 0; i < kNumLiterals; i++) {
    costs.literal[i] = _defaultLiteralCost(i);
  }

  // Lengths.
  for (var i = kMinMatchLen; i <= kMaxMatchLen; i++) {
    costs.length[i] = _defaultLengthSlotCost(kEncoderLengthSlotLUT[i]);
  }

  // Offset slots.
  for (var i = 0; i < 30; i++) {
    costs.offsetSlot[i] = _defaultOffsetSlotCost(i);
  }
}

/// `near_optimal_adjust_cost()`.
@pragma('vm:prefer-inline')
void _nearOptimalAdjustCost(Uint32List costs, int index, int defaultCost) {
  final cost = costs[index];
  final c = cost.toSigned(32);
  costs[index] = cost + ((defaultCost.toSigned(32) - c).toSigned(32) >> 1);
}

/// `near_optimal_adjust_costs()`: adjusts the costs when beginning a new
/// block.
///
/// Since the current costs have been optimized for the data, it's
/// undesirable to throw them away and start over with the default costs. At
/// the same time, we don't want to bias the parse by assuming that the next
/// block will be similar to the current block. As a compromise, make the
/// costs closer to the defaults, but don't simply set them to the defaults.
void _nearOptimalAdjustCosts(NearOptimalEncoderImpl impl) {
  final costs = impl.costs;

  // Literals.
  for (var i = 0; i < kNumLiterals; i++) {
    _nearOptimalAdjustCost(costs.literal, i, _defaultLiteralCost(i));
  }

  // Lengths.
  for (var i = kMinMatchLen; i <= kMaxMatchLen; i++) {
    _nearOptimalAdjustCost(
        costs.length, i, _defaultLengthSlotCost(kEncoderLengthSlotLUT[i]));
  }

  // Offset slots.
  for (var i = 0; i < 30; i++) {
    _nearOptimalAdjustCost(costs.offsetSlot, i, _defaultOffsetSlotCost(i));
  }
}

/// `near_optimal_find_min_cost_path()`: finds the minimum-cost path through
/// the graph of possible match/literal choices for this block.
///
/// We find the minimum cost path from `optimum_nodes[0]`, which represents
/// the node at the beginning of the block, to `optimum_nodes[block_length]`,
/// which represents the node at the end of the block. Edge costs are
/// evaluated using the cost model `impl->costs`.
///
/// The algorithm works backwards, starting at the end node and proceeding
/// backwards one node at a time. At each node, the minimum cost to reach the
/// end node is computed and the match/literal choice that begins that path is
/// saved.
void _nearOptimalFindMinCostPath(
    NearOptimalEncoderImpl impl, int blockLength, int cachePtr) {
  final costToEnd = impl.nodeCostToEnd;
  final nodeItem = impl.nodeItem;
  final cacheLength = impl.matchCacheLength;
  final cacheOffset = impl.matchCacheOffset;
  final literalCosts = impl.costs.literal;
  final lengthCosts = impl.costs.length;
  final offsetSlotCosts = impl.costs.offsetSlot;
  final offsetSlotFull = impl.offsetSlotFull;

  final endNode = blockLength;
  var curNode = endNode;

  costToEnd[curNode] = 0;
  do {
    curNode--;
    cachePtr--;

    final numMatches = cacheLength[cachePtr];
    final literal = cacheOffset[cachePtr];

    // It's always possible to choose a literal.
    var bestCostToEnd = literalCosts[literal] + costToEnd[curNode + 1];
    var item = (literal << kNOOptimumOffsetShift) | 1;

    // Also consider matches if there are any.
    if (numMatches != 0) {
      // Consider each length from the minimum (kMinMatchLen) to the length of
      // the longest match found at this position. For each length, we
      // consider only the smallest offset for which that length is
      // available. Although this is not guaranteed to be optimal due to the
      // possibility of a larger offset costing less than a smaller offset to
      // code, this is a very useful heuristic.
      var match = cachePtr - numMatches;
      var len = kMinMatchLen;
      do {
        final offset = cacheOffset[match];
        final offsetSlot = offsetSlotFull[offset];
        final offsetCost = offsetSlotCosts[offsetSlot];
        final matchLength = cacheLength[match];
        do {
          final cost =
              (offsetCost + lengthCosts[len] + costToEnd[curNode + len]) &
                  0xFFFFFFFF;
          if (cost < bestCostToEnd) {
            bestCostToEnd = cost;
            item = (offset << kNOOptimumOffsetShift) | len;
          }
        } while (++len <= matchLength);
      } while (++match != cachePtr);
      cachePtr -= numMatches;
    }

    costToEnd[curNode] = bestCostToEnd;
    nodeItem[curNode] = item;
  } while (curNode != 0);
}

/// `near_optimal_set_costs_from_codes()`: sets the current cost model from
/// the codeword lengths specified in [lens].
void _nearOptimalSetCostsFromCodes(
    NearOptimalEncoderImpl impl, Uint8List lens) {
  final costs = impl.costs;

  // Literals.
  for (var i = 0; i < kNumLiterals; i++) {
    final bits = lens[i] != 0 ? lens[i] : kLiteralNoStatBits;
    costs.literal[i] = bits << kNOCostShift;
  }

  // Lengths.
  for (var i = kMinMatchLen; i <= kMaxMatchLen; i++) {
    final lengthSlot = kEncoderLengthSlotLUT[i];
    final litlenSym = 257 + lengthSlot;
    var bits = lens[litlenSym] != 0 ? lens[litlenSym] : kLengthNoStatBits;
    bits += kEncoderExtraLengthBitCount[lengthSlot];
    costs.length[i] = bits << kNOCostShift;
  }

  // Offset slots.
  for (var i = 0; i < 30; i++) {
    final l = lens[kNumLitLenSymbols + i];
    var bits = l != 0 ? l : kOffsetNoStatBits;
    bits += kEncoderExtraOffsetBitCount[i];
    costs.offsetSlot[i] = bits << kNOCostShift;
  }
}

/// `near_optimal_optimize_block()`: chooses the literal/match sequence to use
/// for the current block. The basic algorithm finds a minimum-cost path
/// through the block's graph of literal/match choices, given a cost model.
/// However, the cost of each symbol is unknown until the Huffman codes have
/// been built, but at the same time the Huffman codes depend on the
/// frequencies of chosen symbols. Consequently, multiple passes must be used
/// to try to approximate an optimal solution. The first pass uses default
/// costs, mixed with the costs from the previous block if any. Later passes
/// use the Huffman codeword lengths from the previous pass as the costs.
void _nearOptimalOptimizeBlock(NearOptimalEncoderImpl impl, int blockLength,
    int cachePtr, bool isFirstBlock) {
  // Force the block to really end at the desired length, even if some matches
  // extend beyond it.
  var numPassesRemaining = impl.numOptimPasses;
  final last = blockLength - 1 + kMaxMatchLen;
  final limit = last < NearOptimalEncoderImpl.kOptimumNodeCount - 1
      ? last
      : NearOptimalEncoderImpl.kOptimumNodeCount - 1;
  for (var i = blockLength; i <= limit; i++) {
    impl.nodeCostToEnd[i] = 0x80000000;
  }

  // Set the initial costs.
  if (isFirstBlock) {
    _nearOptimalSetDefaultCosts(impl);
  } else {
    _nearOptimalAdjustCosts(impl);
  }

  for (;;) {
    // Find the minimum cost path for this pass.
    _nearOptimalFindMinCostPath(impl, blockLength, cachePtr);

    // Compute frequencies of the chosen symbols.
    _resetSymbolFrequencies(impl);
    _nearOptimalTallyItemList(impl, blockLength);

    if (--numPassesRemaining == 0) {
      break;
    }

    // At least one optimization pass remains; update the costs.
    _deflateMakeHuffmanCodes(impl.freqs, impl.codes);
    _nearOptimalSetCostsFromCodes(impl, impl.codes.lens);
  }
}

/// `compress_near_optimal()`: the "near-optimal" DEFLATE compressor. It
/// computes the optimal representation of each DEFLATE block using a
/// minimum-cost path search over the graph of possible match/literal choices
/// for that block, assuming a certain cost for each Huffman symbol.
int _compressNearOptimal(
    NearOptimalEncoderImpl impl,
    Uint8List inp,
    int inOffset,
    int inNBytes,
    Uint8List out,
    int outOffset,
    int outNBytesAvail) {
  final os = OutputStream();
  os.init(out, outOffset, outNBytesAvail);

  final view = ByteData.sublistView(inp);
  final mf = impl.btMf;
  final splitStats = impl.splitStats;
  final mfResult = BtMatchfinderResult();
  final cacheLength = impl.matchCacheLength;
  final cacheOffset = impl.matchCacheOffset;

  final inStart = inOffset;
  var inNext = inOffset;
  final inEnd = inNext + inNBytes;
  var inCurBase = inNext;
  var inNextSlide = inNext +
      (inEnd - inNext < kMatchfinderWindowSize
          ? inEnd - inNext
          : kMatchfinderWindowSize);

  var maxLen = kMaxMatchLen;
  var niceLen = impl.niceMatchLength < maxLen ? impl.niceMatchLength : maxLen;
  final nextHashes = Uint32List(2);

  btMatchfinderInit(mf);

  do {
    // Starting a new DEFLATE block.
    var cachePtr = 0;
    final inBlockBegin = inNext;
    final remainingAll = inEnd - inNext;
    final inMaxBlockEnd = inNext +
        (remainingAll < kEncoderSoftMaxBlockLength
            ? remainingAll
            : kEncoderSoftMaxBlockLength);
    var nextObservation = inNext;

    _initBlockSplitStats(splitStats);

    // Find matches until we decide to end the block. We end the block if any
    // of the following is true:
    //   1. Maximum block length has been reached.
    //   2. Match catch may overflow.
    //   3. Block split heuristic says to split now.
    do {
      // Slide the window forward if needed.
      if (inNext == inNextSlide) {
        btMatchfinderSlideWindow(mf);
        inCurBase = inNext;
        inNextSlide = inNext +
            (inEnd - inNext < kMatchfinderWindowSize
                ? inEnd - inNext
                : kMatchfinderWindowSize);
      }

      // Decrease the maximum and nice match lengths if we're approaching the
      // end of the input buffer.
      if (maxLen > inEnd - inNext) {
        maxLen = inEnd - inNext;
        if (maxLen < niceLen) niceLen = maxLen;
      }

      // Find matches with the current position using the binary tree
      // matchfinder and save them in `match_cache`.
      final matches = cachePtr;
      var bestLen = 0;

      if (maxLen >= kBtMatchfinderRequiredNBytes) {
        cachePtr = btMatchfinderAdvanceOneByte(
            mf,
            inp,
            view,
            inCurBase,
            inNext - inCurBase,
            maxLen,
            niceLen,
            impl.maxSearchDepth,
            nextHashes,
            mfResult,
            cacheLength,
            cacheOffset,
            matches,
            true);
        bestLen = mfResult.bestLen;
      }

      if (inNext >= nextObservation) {
        if (bestLen >= 4) {
          _observeMatch(splitStats, bestLen);
          nextObservation = inNext + bestLen;
        } else {
          _observeLiteral(splitStats, inp[inNext]);
          nextObservation = inNext + 1;
        }
      }

      cacheLength[cachePtr] = cachePtr - matches;
      cacheOffset[cachePtr] = inp[inNext];
      inNext++;
      cachePtr++;

      // If there was a very long match found, don't cache any matches for the
      // bytes covered by that match. This avoids degenerate behavior when
      // compressing highly redundant data, where the number of matches can be
      // very large.
      //
      // This heuristic doesn't actually hurt the compression ratio very much.
      // If there's a long match, then the data must be highly compressible,
      // so it doesn't matter much what we do.
      if (bestLen >= kMinMatchLen && bestLen >= niceLen) {
        --bestLen;
        do {
          if (inNext == inNextSlide) {
            btMatchfinderSlideWindow(mf);
            inCurBase = inNext;
            inNextSlide = inNext +
                (inEnd - inNext < kMatchfinderWindowSize
                    ? inEnd - inNext
                    : kMatchfinderWindowSize);
          }
          if (maxLen > inEnd - inNext) {
            maxLen = inEnd - inNext;
            if (maxLen < niceLen) niceLen = maxLen;
          }
          if (maxLen >= kBtMatchfinderRequiredNBytes) {
            // bt_matchfinder_skip_position()
            btMatchfinderAdvanceOneByte(
                mf,
                inp,
                view,
                inCurBase,
                inNext - inCurBase,
                niceLen,
                niceLen,
                impl.maxSearchDepth,
                nextHashes,
                mfResult,
                cacheLength,
                cacheOffset,
                0,
                false);
          }
          cacheLength[cachePtr] = 0;
          cacheOffset[cachePtr] = inp[inNext];
          inNext++;
          cachePtr++;
        } while (--bestLen != 0);
      }
    } while (inNext < inMaxBlockEnd &&
        cachePtr < kEncoderMatchCacheLength &&
        !_shouldEndBlock(splitStats, inBlockBegin, inNext, inEnd));

    // All the matches for this block have been cached. Now choose the
    // sequence of items to output and flush the block.
    _nearOptimalOptimizeBlock(
        impl, inNext - inBlockBegin, cachePtr, inBlockBegin == inStart);
    _flushBlock(impl, os, inp, inBlockBegin, inNext - inBlockBegin,
        inNext == inEnd, true);
  } while (inNext != inEnd);

  os.flushFinalByte();
  return os.byteOffset();
}

// bl::Compression::Deflate::Encoder - Public API
// ==============================================

/// `get_minimum_input_size_to_compress()`.
int _getMinimumInputSizeToCompress(int compressionLevel) {
  final v = _kMinimumInputSizeToCompress[compressionLevel] - 1;
  // Level 0 underflows to `SIZE_MAX`.
  return v < 0 ? 0x7FFFFFFFFFFFFFFF : v;
}

/// `get_zlib_compression_level_hint()`.
int _getZlibCompressionLevelHint(int compressionLevel) {
  const kZlibCompressionFastest = 0;
  const kZlibCompressionFast = 1;
  const kZlibCompressionDefault = 2;
  const kZlibCompressionSlowest = 3;

  return compressionLevel < 2
      ? kZlibCompressionFastest
      : compressionLevel < 6
          ? kZlibCompressionFast
          : compressionLevel < 8
              ? kZlibCompressionDefault
              : kZlibCompressionSlowest;
}

/// DEFLATE encoder (`Encoder`).
final class Encoder {
  EncoderImpl? impl;

  /// `is_initialized()`.
  bool get isInitialized => impl != null;

  /// `init()`: creates the implementation for [format] ([FormatType]) and
  /// [compressionLevel] (clamped to [kMaxCompressionLevel]).
  BLResult init(int format, int compressionLevel) {
    if (compressionLevel > kMaxCompressionLevel) {
      compressionLevel = kMaxCompressionLevel;
    }

    final minInputSize = _getMinimumInputSizeToCompress(compressionLevel);
    final encoderOptions = _kEncoderCompressionOptions[compressionLevel];
    final maxSearchDepth = encoderOptions[0];
    final niceMatchLength = encoderOptions[1];

    EncoderImpl newImpl;
    switch (compressionLevel) {
      case 0:
        newImpl = EncoderImpl(format, compressionLevel, minInputSize,
            niceMatchLength, maxSearchDepth);
      case 1:
      case 2:
      case 3:
      case 4:
        newImpl = GreedyEncoderImpl(format, compressionLevel, minInputSize,
            niceMatchLength, maxSearchDepth, false);
      case 5:
      case 6:
      case 7:
        newImpl = GreedyEncoderImpl(format, compressionLevel, minInputSize,
            niceMatchLength, maxSearchDepth, true);
      default:
        newImpl = NearOptimalEncoderImpl(format, compressionLevel, minInputSize,
            niceMatchLength, maxSearchDepth, encoderOptions[2]);
    }

    reset();
    impl = newImpl;

    return BLResultCode.kSuccess;
  }

  /// `reset()`.
  void reset() {
    impl = null;
  }

  /// `minimum_output_buffer_size()`: the worst case is all uncompressed
  /// blocks where one block has `length <= kEncoderMinBlockLength` and the
  /// others have length `kEncoderMinBlockLength`. Each uncompressed block has
  /// 5 bytes of overhead: 1 for BFINAL, BTYPE, and alignment to a byte
  /// boundary; 2 for LEN; and 2 for NLEN.
  int minimumOutputBufferSize(int inputSize) {
    const kUncompressedBlockOverhead = 1 + 2 + 2;

    var maxBlockCount = divRoundUp(inputSize, kEncoderMinBlockLength);
    if (maxBlockCount < 1) maxBlockCount = 1;
    final extraBytes = kMinOutputBufferPadding +
        _kDeflateMinOutputSizeByFormat[impl!.format] +
        1;

    return extraBytes +
        (maxBlockCount * kUncompressedBlockOverhead) +
        inputSize;
  }

  /// `compress_deflate()`.
  static int _compressDeflate(
      EncoderImpl impl,
      Uint8List output,
      int outputOffset,
      int outputSize,
      Uint8List input,
      int inputOffset,
      int inputSize) {
    if (inputSize <= impl.minInputSize) {
      // For extremely small inputs just use uncompressed blocks.
      final os = OutputStream();
      os.init(output, outputOffset, outputSize);
      _writeUncompressedBlocks(os, input, inputOffset, inputSize, true);
      return os.byteOffset();
    } else {
      impl.prepare();
      return impl.compress(
          input, inputOffset, inputSize, output, outputOffset, outputSize);
    }
  }

  /// `compress_to()`: compresses [inputSize] bytes of [input] at
  /// [inputOffset] to [output] at [outputOffset], which must have at least
  /// [minimumOutputBufferSize] bytes ([outputSize]) available. Returns the
  /// number of bytes written (0 on failure).
  int compressTo(Uint8List output, int outputOffset, int outputSize,
      Uint8List input, int inputOffset, int inputSize) {
    final impl = this.impl!;
    if (outputSize <
        kMinOutputBufferPadding + _kDeflateMinOutputSizeByFormat[impl.format]) {
      return 0;
    }

    switch (impl.format) {
      case FormatType.kRaw:
        return _compressDeflate(impl, output, outputOffset, outputSize, input,
            inputOffset, inputSize);

      case FormatType.kZlib:
        const kZlibCompressionMethodDeflate = 8;
        const kZlibCompressionWindow32KiB = 7;

        final compressedSize = _compressDeflate(impl, output, outputOffset + 2,
            outputSize - 6, input, inputOffset, inputSize);
        if (compressedSize == 0) {
          return 0;
        }

        // Zlib header - 2 bytes (CMF and FLG).
        var hdr = (_getZlibCompressionLevelHint(impl.compressionLevel) << 6) |
            (kZlibCompressionMethodDeflate << 8) |
            (kZlibCompressionWindow32KiB << 12);

        hdr |= 31 - (hdr % 31);
        output[outputOffset] = (hdr >>> 8) & 0xFF;
        output[outputOffset + 1] = hdr & 0xFF;

        // Zlib checksum - ADLER32 (4 bytes).
        final sum = checksum.adler32(input, inputOffset, inputSize);
        final p = outputOffset + 2 + compressedSize;
        output[p] = (sum >>> 24) & 0xFF;
        output[p + 1] = (sum >>> 16) & 0xFF;
        output[p + 2] = (sum >>> 8) & 0xFF;
        output[p + 3] = sum & 0xFF;

        return compressedSize + 6;

      default:
        return 0;
    }
  }

  /// `compress()`: compresses [input] (or [inputSize] bytes of it at
  /// [inputOffset]) into [dst] according to [modifyOp] ([BLModifyOp]).
  ///
  /// DEVIATION (upstream bug): upstream ends with `dst.truncate(output_size)`,
  /// which only works when `dst` was empty: appending to a non-empty array
  /// writes the stream after the old content and then truncates the array to
  /// the stream size, cutting the stream. Here the array is truncated to the
  /// old size plus the stream size.
  BLResult compress(ByteArray dst, int modifyOp, Uint8List input,
      [int inputOffset = 0, int? inputSize]) {
    inputSize ??= input.length - inputOffset;

    if (inputSize == 0) {
      return BLResultCode.kErrorDataTruncated;
    }

    final minOutputSize = minimumOutputBufferSize(inputSize);

    if (modifyOp == BLModifyOp.kAssignFit ||
        modifyOp == BLModifyOp.kAssignGrow) {
      dst.clear();
    }
    final outputOffset = dst.appendGrow(minOutputSize);

    final outputSize = compressTo(
        dst.data, outputOffset, minOutputSize, input, inputOffset, inputSize);
    return dst.truncate(outputOffset + outputSize);
  }
}
