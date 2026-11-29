/// Port of blend2d/compression/deflatedefs_p.h and deflatedefs.cpp
/// (`bl::Compression::Deflate`): constants shared by the DEFLATE decoder and
/// encoder.
library;

import 'dart:typed_data';

/// `FormatType`: the container of a DEFLATE stream.
abstract final class FormatType {
  /// Raw DEFLATE stream (`kRaw`).
  static const int kRaw = 0;

  /// ZLIB stream - 2 bytes header, DEFLATE data, ADLER32 (`kZlib`).
  static const int kZlib = 1;
}

/// `BlockType`.
abstract final class BlockType {
  static const int kUncompressed = 0;
  static const int kStaticHuffman = 1;
  static const int kDynamicHuffman = 2;
}

/// Minimum supported match length (in bytes).
const int kMinMatchLen = 3;

/// Maximum supported match length (in bytes).
const int kMaxMatchLen = 258;

/// Minimum supported match offset (in bytes).
const int kMinMatchOffset = 1;

/// Maximum supported match offset (in bytes).
const int kMaxMatchOffset = 32768;

/// Maximum window size.
const int kMaxWindowSize = 32768;

// Number of symbols in each Huffman code.
//
// NOTE for the literal/length and offset codes, these are actually the
// maximum values; a given block might use fewer symbols.
const int kNumPrecodeSymbols = 19;
const int kNumLitLenSymbols = 288;
const int kNumOffsetSymbols = 32;

// Division of symbols in the literal/length code
const int kNumLiterals = 256;
const int kEndOfBlock = 256;
const int kFirstLengthSymbol = 257;
const int kNumLengthSymbols = 31;

/// The maximum number of symbols across all codes.
const int kMaxSymbolCount = 288;

// Maximum codeword length, in bits, within each Huffman code.
const int kMaxPreCodeWordLen = 7;
const int kMaxLitLenCodeWordLen = 15;
const int kMaxOffsetCodeWordLen = 15;

/// The maximum codeword length across all codes.
const int kMaxCodeWordLen = 15;

/// Maximum number of extra bits that may be required to represent a match
/// length.
const int kMaxExtraLengthBits = 5;

/// Maximum number of extra bits that may be required to represent a match
/// offset.
const int kMaxExtraOffsetBits = 13;

/// Maximum possible overrun when decoding codeword lengths.
const int kMaxLensOverrun = 137;

/// The maximum number of bits in which a match can be represented. This is
/// the absolute worst case, which assumes the longest possible Huffman
/// codewords and the maximum numbers of extra bits.
const int kMaxMatchBits = kMaxLitLenCodeWordLen +
    kMaxExtraLengthBits +
    kMaxOffsetCodeWordLen +
    kMaxExtraOffsetBits;

/// The order in which precode lengths are stored
/// (`kPrecodeLensPermutation`).
final Uint8List kPrecodeLensPermutation = Uint8List.fromList(const <int>[
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 //
]);

/// `DIV_ROUND_UP()`.
@pragma('vm:prefer-inline')
int divRoundUp(int n, int d) => (n + d - 1) ~/ d;
