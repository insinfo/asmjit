// Port of blend2d/codec/jpeghuffman_p.h and jpeghuffman.cpp (JPEG Huffman
// tables and the entropy bit reader).
//
// `BLBitWord` is 64-bit (what upstream's 64-bit builds use; Dart integers are
// 64-bit on every VM target and shifts/additions wrap modulo 2^64 like
// `uintptr_t`).
//
// Upstream decodes each block with a `DecoderBitReader` copied from the
// `DecoderBitStream` and written back by `done()`. The port reads directly
// from the stream object (no per-block allocation). This is equivalent: the
// only paths that don't call `done()` either fail the whole decode or only
// discard a `refill()`, which the next `refill()` repeats identically.
//
// `bit_count` is a `size_t` upstream and `drop()` can make it wrap below
// zero (the fast AC path drops a code without checking that enough bits are
// available at the end of the stream). The port keeps it as a Dart int and
// treats negative values as the huge unsigned values upstream has: they
// satisfy every `has_bits()` check and stop `refill()`.

import 'dart:typed_data';

import '../core/result.dart';

// Acceleration constants for huffman decoding. Accel bits should be either 8
// or 9. More bits consume more memory, but allow easier decoding of a code
// that fits within the number of bits. Libjpeg uses 8 bits with a comment
// that 8 bits is sufficient for decoding approximately 95% of codes so we use
// the same.
const int kHuffmanAccelBits = 8;
const int kHuffmanAccelSize = 1 << kHuffmanAccelBits;
const int kHuffmanAccelMask = kHuffmanAccelSize - 1;

/// `DecoderHuffmanTable` - JPEG Huffman decompression table.
class DecoderHuffmanTable {
  /// Largest code of length k (-1 if none).
  final Uint32List maxCode = Uint32List(18);

  /// Value offsets (deltas) for codes of length k.
  final Int32List delta = Int32List(17);

  final Uint16List code = Uint16List(256);
  final Uint8List size = Uint8List(257);

  /// Huffman symbols, in order of increasing code length (part of DHT
  /// marker).
  final Uint8List values = Uint8List(256);

  /// Acceleration table for decoding huffman codes up to
  /// `kHuffmanAccelBits`.
  final Uint8List accel = Uint8List(kHuffmanAccelSize);
}

/// `DecoderHuffmanACTable`.
final class DecoderHuffmanACTable extends DecoderHuffmanTable {
  /// Additional table that decodes both magnitude and value of small ACs in
  /// one go.
  final Int16List acAccel = Int16List(kHuffmanAccelSize);
}

/// `DecoderHuffmanDCTable`.
final class DecoderHuffmanDCTable extends DecoderHuffmanTable {
  // No additional fields.
}

/// `DecoderBitStream` + `DecoderBitReader` - JPEG decoder's bit-stream (see
/// the file comment).
final class DecoderBitStream {
  /// Input data.
  Uint8List data = Uint8List(0);

  /// Data pointer (points to the byte to be processed).
  int ptr = 0;

  /// End of input (points to the first invalid byte).
  int end = 0;

  /// Machine word that contains available bits.
  int bitData = 0;

  /// Number of valid bits in `bit_data` (see the file comment for negative
  /// values).
  int bitCount = 0;

  /// TODO: [JPEG] Document EOB run.
  int eobRun = 0;

  /// Restart counter in the current stream (reset by DRI and RST markers).
  int restartCounter = 0;

  /// The code read by [readCode].
  int codeValue = 0;

  void reset(Uint8List data_, int ptr_, int end_) {
    data = data_;
    ptr = ptr_;
    end = end_;
    bitData = 0;
    bitCount = 0;
    eobRun = 0;
  }

  bool atEnd() => ptr == end;

  /// `has_bits(n)` (an unsigned comparison of `bit_count`).
  @pragma('vm:prefer-inline')
  bool hasBits(int n) => bitCount < 0 || bitCount >= n;

  @pragma('vm:prefer-inline')
  BLResult requireBits(int n) {
    if (!hasBits(n)) {
      return BLResultCode.kErrorDecompressionFailed;
    }
    return BLResultCode.kSuccess;
  }

  void flush() {
    bitData = 0;
    bitCount = 0;
  }

  void advance(int nBytes) {
    ptr += nBytes;
  }

  @pragma('vm:prefer-inline')
  void drop(int n) {
    bitData <<= n;
    bitCount -= n;
  }

  /// `peek<uint32_t>(n)` / `peek<BLBitWord>(n)` (`n` in [1, 16]).
  @pragma('vm:prefer-inline')
  int peek(int n) => bitData >>> (64 - n);

  @pragma('vm:prefer-inline')
  void refill() {
    final Uint8List d = data;
    int p = ptr;
    int e = end;
    int bd = bitData;
    int bc = bitCount;

    while (bc >= 0 && bc <= 64 - 8 && p != e) {
      final int tmpByte = d[p++];

      // The [0xFF] byte has to be escaped by [0xFF, 0x00], so read two
      // bytes.
      if (tmpByte == 0xFF) {
        if (p == e) break;

        final int tmpMarker = d[p++];
        if (tmpMarker != 0x00) {
          p -= 2;
          e = p;
          break;
        }
      }

      bd += tmpByte << ((64 - 8) - bc);
      bc += 8;
    }

    ptr = p;
    end = e;
    bitData = bd;
    bitCount = bc;
  }

  /// `refill_if_32bit()` - nothing to do with a 64-bit `BLBitWord`.
  void refillIf32Bit() {}

  /// Read a single bit (0 or 1).
  @pragma('vm:prefer-inline')
  int readBit() {
    final int result = peek(1);
    drop(1);
    return result;
  }

  /// Read `n` bits and sign extend.
  @pragma('vm:prefer-inline')
  int readSigned(int n) {
    final int tmpMask = (-1 << n) + 1;
    final int tmpSign = -peek(1);
    final int result = peek(n) + (tmpMask & ~tmpSign);
    drop(n);
    return result;
  }

  /// Read `n` bits and zero extend.
  @pragma('vm:prefer-inline')
  int readUnsigned(int n) {
    final int result = peek(n);
    drop(n);
    return result;
  }

  /// `read_code(dst, table)` - the decoded value is stored in [codeValue].
  @pragma('vm:prefer-inline')
  BLResult readCode(DecoderHuffmanTable table) {
    int code = table.accel[peek(kHuffmanAccelBits)];
    int codeSize;

    if (code < 255) {
      // FAST: Look at the top bits and determine the symbol id.
      codeSize = table.size[code];
      if (bitCount >= 0 && codeSize > bitCount) {
        return BLResultCode.kErrorDecompressionFailed;
      }
    } else {
      // SLOW: Naive test is to shift the `bit_data` down so `s` bits are
      // valid, then test against `max_code`. To speed this up, we've
      // pre-shifted max_code left so that it has `16-s` 0s at the end; in
      // other words, regardless of the number of bits, it wants to be
      // compared against something shifted to have 16; that way we don't
      // need to shift inside the loop.
      code = peek(16);
      codeSize = kHuffmanAccelBits + 1;
      final Uint32List maxCode = table.maxCode;
      while (code >= maxCode[codeSize]) {
        codeSize++;
      }

      // Maximum code size is 16, check for 17/bit_count and fail if
      // reached.
      if (codeSize == 17 || (bitCount >= 0 && codeSize > bitCount)) {
        return BLResultCode.kErrorDecompressionFailed;
      }

      // Convert the huffman code to the symbol ID.
      code = (peek(codeSize) + table.delta[codeSize]) & 0xFFFFFFFF;
    }

    // Convert the symbol ID to the resulting BYTE.
    codeValue = table.values[code];
    drop(codeSize);
    return BLResultCode.kSuccess;
  }
}

// bl::Jpeg::Huffman - BuildHuffmanTable
// =====================================

/// `build_huffman_table()`: reads the table from [data] at [p] ([dataSize]
/// bytes available) and returns the number of bytes consumed in
/// [bytesConsumed] (index 0).
BLResult _buildHuffmanTable(DecoderHuffmanTable table, Uint8List data, int p,
    int dataSize, List<int> bytesConsumed) {
  int i;
  int k;
  int n = 0;

  if (dataSize < 16) {
    return BLResultCode.kErrorInvalidData;
  }

  for (i = 0; i < 16; i++) {
    n += data[p + i];
  }

  if (n > 256 || n + 16 > dataSize) {
    return BLResultCode.kErrorInvalidData;
  }

  final Uint32List maxCode = table.maxCode;
  final Int32List delta = table.delta;
  final Uint8List size = table.size;
  final Uint16List codes = table.code;

  maxCode[0] = 0; // Not used.
  maxCode[17] = 0xFFFFFFFF; // Sentinel.
  delta[0] = 0;

  // Build size list for each symbol.
  i = 0;
  k = 0;
  do {
    final int c = data[p + i++];
    for (int j = 0; j < c; j++) {
      size[k++] = i;
    }
  } while (i < 16);
  size[k] = 0;

  // Compute actual symbols.
  {
    int code = 0;
    k = 0;
    for (i = 1; i <= 16; i++, code = (code << 1) & 0xFFFFFFFF) {
      // Compute `delta` to add to code to compute symbol id.
      delta[i] = k - code;
      if (size[k] == i) {
        while (size[k] == i) {
          codes[k++] = code++;
        }
        if (((code - 1) & 0xFFFFFFFF) >= (1 << i)) {
          return BLResultCode.kErrorInvalidData;
        }
      }

      // Compute largest code + 1 for this size, pre-shifted as needed later.
      maxCode[i] = (code << (16 - i)) & 0xFFFFFFFF;
    }
  }

  // Copy values from huffman data and zero the undefined ones for sanity.
  final Uint8List values = table.values;
  values.setRange(0, n, data, p + 16);
  values.fillRange(n, 256, 0);

  // Build acceleration table; 255 is a flag for not-accelerated.
  final Uint8List accel = table.accel;
  accel.fillRange(0, kHuffmanAccelSize, 255);
  for (i = 0; i < k; i++) {
    int s = size[i];
    if (s <= kHuffmanAccelBits) {
      s = kHuffmanAccelBits - s;
      int code = codes[i] << s;
      final int cMax = code + (1 << s);
      while (code < cMax) {
        accel[code++] = i;
      }
    }
  }

  bytesConsumed[0] = 16 + n;
  return BLResultCode.kSuccess;
}

/// `build_huffman_dc()`.
BLResult buildHuffmanDC(DecoderHuffmanDCTable table, Uint8List data, int p,
        int dataSize, List<int> bytesConsumed) =>
    _buildHuffmanTable(table, data, p, dataSize, bytesConsumed);

/// `build_huffman_ac()`.
BLResult buildHuffmanAC(DecoderHuffmanACTable table, Uint8List data, int p,
    int dataSize, List<int> bytesConsumed) {
  final BLResult r =
      _buildHuffmanTable(table, data, p, dataSize, bytesConsumed);
  if (r != BLResultCode.kSuccess) return r;

  // Build an AC specific acceleration table.
  for (int i = 0; i < kHuffmanAccelSize; i++) {
    final int accel = table.accel[i];
    int ac = 0;

    if (accel < 255) {
      final int val = table.values[accel];
      final int size = table.size[accel];
      final int run = val >> 4;
      final int mag = val & 15;

      if (mag != 0 && size + mag <= kHuffmanAccelBits) {
        // Magnitude code followed by receive/extend code.
        int k = ((i << size) & kHuffmanAccelMask) >> (kHuffmanAccelBits - mag);
        final int m = 1 << (mag - 1);
        if (k < m) {
          k += (-1 << mag) + 1;
        }

        // If the result is small enough, we can fit it in ac_accel table.
        if (k >= -128 && k <= 127) {
          ac = (k << 8) + ((run << 4) + size + mag);
        }
      }
    }

    table.acAccel[i] = ac;
  }

  return BLResultCode.kSuccess;
}
