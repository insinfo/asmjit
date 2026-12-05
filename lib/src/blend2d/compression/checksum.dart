/// Port of blend2d/compression/checksum_p.h and checksum.cpp
/// (`bl::Compression::Checksum`): the ADLER32 and CRC32 checksums used by
/// ZLIB streams and PNG chunks.
///
/// Upstream dispatches [adler32] and [crc32] through `function_table` to the
/// reference implementations or to SSE2/SSE4.2/ASIMD variants that compute
/// the same function faster. Here [adler32Update] and [crc32Update] play the
/// role of that table: they are the faster Dart variants (a 16x unrolled
/// ADLER32 loop and slicing-by-8 CRC32 tables derived from [crc32Table]),
/// tested against the line-by-line ports of the reference functions
/// ([adler32UpdateRef], [crc32UpdateRef]).
library;

import 'dart:typed_data';

/// Initial value used by CRC32 checksum (`kCrc32Initial`).
const int kCrc32Initial = 0xFFFFFFFF;

/// Initial value used by ADLER32 checksum (`kAdler32Initial`).
const int kAdler32Initial = 0x00000001;

/// The Adler32 divisor - highest prime that fits into 16 bits
/// (`kAdler32Divisor`).
const int kAdler32Divisor = 65521;

/// The most bytes that can be processed without the possibility of s2
/// overflowing when it is represented as an unsigned 32-bit integer
/// (`kAdler32MaxBytesPerChunk`). To get the correct worst-case value, we must
/// assume that every byte in the input equals 0xFF and that s1 and s2 started
/// with the highest possible values modulo the divisor.
const int kAdler32MaxBytesPerChunk = 5552;

/// `crc32_update_byte()`.
@pragma('vm:prefer-inline')
int crc32UpdateByte(int checksum, int b) =>
    (checksum >>> 8) ^ crc32Table[(checksum ^ b) & 0xFF];

/// `crc32_finalize()`.
@pragma('vm:prefer-inline')
int crc32Finalize(int checksum) => ~checksum & 0xFFFFFFFF;

// bl::Compression - CheckSum - Adler32
// ====================================

/// `adler32_update_ref()`: updates [checksum] with [size] bytes of [data]
/// starting at [offset].
int adler32UpdateRef(int checksum, Uint8List data, int offset, int size) {
  var s1 = checksum & 0xFFFF;
  var s2 = (checksum >>> 16) & 0xFFFF;

  var p = offset;
  final end = offset + size;

  while (p != end) {
    var n = end - p;
    if (n > kAdler32MaxBytesPerChunk) n = kAdler32MaxBytesPerChunk;
    final chunkEnd = p + n;

    n >>= 2;
    while (n != 0) {
      s1 += data[p++];
      s2 += s1;
      s1 += data[p++];
      s2 += s1;
      s1 += data[p++];
      s2 += s1;
      s1 += data[p++];
      s2 += s1;
      n--;
    }

    while (p != chunkEnd) {
      s1 += data[p++];
      s2 += s1;
    }

    s1 %= kAdler32Divisor;
    s2 %= kAdler32Divisor;
  }

  return (s2 << 16) | s1;
}

/// The faster ADLER32 variant (the role of upstream's `adler32_update_sse2`
/// and `adler32_update_asimd`): the same chunked algorithm as
/// [adler32UpdateRef], reading 8 bytes at a time as a 64-bit word and
/// summing its bytes with 16-bit lanes (SWAR).
///
/// For a word with bytes `b0..b7`, the even bytes `E = w & 0x00FF..00FF`
/// and odd bytes `O = (w >> 8) & 0x00FF..00FF` are four 16-bit lanes each.
/// Multiplying lanes `l0..l3` by `m0 + m1 << 16 + m2 << 32 + m3 << 48`
/// leaves `l0 * m3 + l1 * m2 + l2 * m1 + l3 * m0` in the top lane (no lane
/// exceeds 16 bits, the bits above 64 are dropped), which gives
/// `sum(b_i)` and `sum((8 - i) * b_i)` exactly - the same integers the
/// byte loop adds to `s1` and `s2`.
int adler32Update(int checksum, Uint8List data, int offset, int size) {
  var s1 = checksum & 0xFFFF;
  var s2 = (checksum >>> 16) & 0xFFFF;

  var p = offset;
  final end = offset + size;
  if (size < 0 || end > data.length)
    throw RangeError.range(end, 0, data.length);

  const int m = 0x00FF00FF00FF00FF;
  const int ones = 0x0001000100010001;
  // Weights of the even bytes (8, 6, 4, 2) and odd bytes (7, 5, 3, 1).
  const int wEven = 2 | (4 << 16) | (6 << 32) | (8 << 48);
  const int wOdd = 1 | (3 << 16) | (5 << 32) | (7 << 48);

  final ByteData bd = ByteData.sublistView(data);

  while (p != end) {
    var n = end - p;
    if (n > kAdler32MaxBytesPerChunk) n = kAdler32MaxBytesPerChunk;
    final chunkEnd = p + n;
    final unrolledEnd = p + (n & ~15);

    while (p != unrolledEnd) {
      final int w0 = bd.getUint64(p, Endian.little);
      final int w1 = bd.getUint64(p + 8, Endian.little);
      final int e0 = w0 & m;
      final int o0 = (w0 >>> 8) & m;
      final int e1 = w1 & m;
      final int o1 = (w1 >>> 8) & m;

      // s2 += 8 * s1 + sum((8 - i) * b_i) for the first word, then the
      // same for the second word with s1 updated.
      final int sum0 = ((e0 + o0) * ones) >>> 48;
      final int sum1 = ((e1 + o1) * ones) >>> 48;
      s2 += (s1 << 4) +
          (sum0 << 3) +
          ((e0 * wEven) >>> 48) +
          ((o0 * wOdd) >>> 48) +
          ((e1 * wEven) >>> 48) +
          ((o1 * wOdd) >>> 48);
      s1 += sum0 + sum1;
      p += 16;
    }

    while (p != chunkEnd) {
      s1 += data[p++];
      s2 += s1;
    }

    s1 %= kAdler32Divisor;
    s2 %= kAdler32Divisor;
  }

  return (s2 << 16) | s1;
}

/// `adler32()`: ADLER32 checksum of [size] bytes of [data] starting at
/// [offset] (all of [data] by default).
int adler32(Uint8List data, [int offset = 0, int? size]) =>
    adler32Update(kAdler32Initial, data, offset, size ?? data.length - offset);

// bl::Compression - CheckSum - Crc32
// ==================================

/// `crc32_table[]`.
final Uint32List crc32Table = Uint32List.fromList(const <int>[
  0x00000000,
  0x77073096,
  0xEE0E612C,
  0x990951BA,
  0x076DC419,
  0x706AF48F,
  0xE963A535,
  0x9E6495A3,
  0x0EDB8832,
  0x79DCB8A4,
  0xE0D5E91E,
  0x97D2D988,
  0x09B64C2B,
  0x7EB17CBD,
  0xE7B82D07,
  0x90BF1D91,
  0x1DB71064,
  0x6AB020F2,
  0xF3B97148,
  0x84BE41DE,
  0x1ADAD47D,
  0x6DDDE4EB,
  0xF4D4B551,
  0x83D385C7,
  0x136C9856,
  0x646BA8C0,
  0xFD62F97A,
  0x8A65C9EC,
  0x14015C4F,
  0x63066CD9,
  0xFA0F3D63,
  0x8D080DF5,
  0x3B6E20C8,
  0x4C69105E,
  0xD56041E4,
  0xA2677172,
  0x3C03E4D1,
  0x4B04D447,
  0xD20D85FD,
  0xA50AB56B,
  0x35B5A8FA,
  0x42B2986C,
  0xDBBBC9D6,
  0xACBCF940,
  0x32D86CE3,
  0x45DF5C75,
  0xDCD60DCF,
  0xABD13D59,
  0x26D930AC,
  0x51DE003A,
  0xC8D75180,
  0xBFD06116,
  0x21B4F4B5,
  0x56B3C423,
  0xCFBA9599,
  0xB8BDA50F,
  0x2802B89E,
  0x5F058808,
  0xC60CD9B2,
  0xB10BE924,
  0x2F6F7C87,
  0x58684C11,
  0xC1611DAB,
  0xB6662D3D,
  0x76DC4190,
  0x01DB7106,
  0x98D220BC,
  0xEFD5102A,
  0x71B18589,
  0x06B6B51F,
  0x9FBFE4A5,
  0xE8B8D433,
  0x7807C9A2,
  0x0F00F934,
  0x9609A88E,
  0xE10E9818,
  0x7F6A0DBB,
  0x086D3D2D,
  0x91646C97,
  0xE6635C01,
  0x6B6B51F4,
  0x1C6C6162,
  0x856530D8,
  0xF262004E,
  0x6C0695ED,
  0x1B01A57B,
  0x8208F4C1,
  0xF50FC457,
  0x65B0D9C6,
  0x12B7E950,
  0x8BBEB8EA,
  0xFCB9887C,
  0x62DD1DDF,
  0x15DA2D49,
  0x8CD37CF3,
  0xFBD44C65,
  0x4DB26158,
  0x3AB551CE,
  0xA3BC0074,
  0xD4BB30E2,
  0x4ADFA541,
  0x3DD895D7,
  0xA4D1C46D,
  0xD3D6F4FB,
  0x4369E96A,
  0x346ED9FC,
  0xAD678846,
  0xDA60B8D0,
  0x44042D73,
  0x33031DE5,
  0xAA0A4C5F,
  0xDD0D7CC9,
  0x5005713C,
  0x270241AA,
  0xBE0B1010,
  0xC90C2086,
  0x5768B525,
  0x206F85B3,
  0xB966D409,
  0xCE61E49F,
  0x5EDEF90E,
  0x29D9C998,
  0xB0D09822,
  0xC7D7A8B4,
  0x59B33D17,
  0x2EB40D81,
  0xB7BD5C3B,
  0xC0BA6CAD,
  0xEDB88320,
  0x9ABFB3B6,
  0x03B6E20C,
  0x74B1D29A,
  0xEAD54739,
  0x9DD277AF,
  0x04DB2615,
  0x73DC1683,
  0xE3630B12,
  0x94643B84,
  0x0D6D6A3E,
  0x7A6A5AA8,
  0xE40ECF0B,
  0x9309FF9D,
  0x0A00AE27,
  0x7D079EB1,
  0xF00F9344,
  0x8708A3D2,
  0x1E01F268,
  0x6906C2FE,
  0xF762575D,
  0x806567CB,
  0x196C3671,
  0x6E6B06E7,
  0xFED41B76,
  0x89D32BE0,
  0x10DA7A5A,
  0x67DD4ACC,
  0xF9B9DF6F,
  0x8EBEEFF9,
  0x17B7BE43,
  0x60B08ED5,
  0xD6D6A3E8,
  0xA1D1937E,
  0x38D8C2C4,
  0x4FDFF252,
  0xD1BB67F1,
  0xA6BC5767,
  0x3FB506DD,
  0x48B2364B,
  0xD80D2BDA,
  0xAF0A1B4C,
  0x36034AF6,
  0x41047A60,
  0xDF60EFC3,
  0xA867DF55,
  0x316E8EEF,
  0x4669BE79,
  0xCB61B38C,
  0xBC66831A,
  0x256FD2A0,
  0x5268E236,
  0xCC0C7795,
  0xBB0B4703,
  0x220216B9,
  0x5505262F,
  0xC5BA3BBE,
  0xB2BD0B28,
  0x2BB45A92,
  0x5CB36A04,
  0xC2D7FFA7,
  0xB5D0CF31,
  0x2CD99E8B,
  0x5BDEAE1D,
  0x9B64C2B0,
  0xEC63F226,
  0x756AA39C,
  0x026D930A,
  0x9C0906A9,
  0xEB0E363F,
  0x72076785,
  0x05005713,
  0x95BF4A82,
  0xE2B87A14,
  0x7BB12BAE,
  0x0CB61B38,
  0x92D28E9B,
  0xE5D5BE0D,
  0x7CDCEFB7,
  0x0BDBDF21,
  0x86D3D2D4,
  0xF1D4E242,
  0x68DDB3F8,
  0x1FDA836E,
  0x81BE16CD,
  0xF6B9265B,
  0x6FB077E1,
  0x18B74777,
  0x88085AE6,
  0xFF0F6A70,
  0x66063BCA,
  0x11010B5C,
  0x8F659EFF,
  0xF862AE69,
  0x616BFFD3,
  0x166CCF45,
  0xA00AE278,
  0xD70DD2EE,
  0x4E048354,
  0x3903B3C2,
  0xA7672661,
  0xD06016F7,
  0x4969474D,
  0x3E6E77DB,
  0xAED16A4A,
  0xD9D65ADC,
  0x40DF0B66,
  0x37D83BF0,
  0xA9BCAE53,
  0xDEBB9EC5,
  0x47B2CF7F,
  0x30B5FFE9,
  0xBDBDF21C,
  0xCABAC28A,
  0x53B39330,
  0x24B4A3A6,
  0xBAD03605,
  0xCDD70693,
  0x54DE5729,
  0x23D967BF,
  0xB3667A2E,
  0xC4614AB8,
  0x5D681B02,
  0x2A6F2B94,
  0xB40BBE37,
  0xC30C8EA1,
  0x5A05DF1B,
  0x2D02EF8D,
]);

/// `crc32_update_ref()`: updates [checksum] with [size] bytes of [data]
/// starting at [offset].
int crc32UpdateRef(int checksum, Uint8List data, int offset, int size) {
  for (var i = 0; i < size; i++) {
    checksum = crc32UpdateByte(checksum, data[offset + i]);
  }
  return checksum;
}

/// Slicing-by-8 tables: `_crc32Slice8[k * 256 + b]` is the CRC32 state
/// update of byte `b` followed by `k` zero bytes ([crc32Table] is `k == 0`).
final Uint32List _crc32Slice8 = () {
  final t = Uint32List(8 * 256);
  for (var b = 0; b < 256; b++) {
    t[b] = crc32Table[b];
  }
  for (var k = 1; k < 8; k++) {
    for (var b = 0; b < 256; b++) {
      final prev = t[(k - 1) * 256 + b];
      t[k * 256 + b] = (prev >>> 8) ^ crc32Table[prev & 0xFF];
    }
  }
  return t;
}();

/// The faster CRC32 variant (the role of upstream's `crc32_update_sse4_2`
/// and `crc32_update_asimd`): slicing-by-8 over the same polynomial table.
int crc32Update(int checksum, Uint8List data, int offset, int size) {
  final end = offset + size;
  if (size < 0 || end > data.length)
    throw RangeError.range(end, 0, data.length);

  final t = _crc32Slice8;
  var c = checksum & 0xFFFFFFFF;
  var p = offset;
  final unrolledEnd = offset + (size & ~7);

  while (p != unrolledEnd) {
    final lo = c ^
        (data[p] |
            (data[p + 1] << 8) |
            (data[p + 2] << 16) |
            (data[p + 3] << 24));
    c = t[7 * 256 + (lo & 0xFF)] ^
        t[6 * 256 + ((lo >>> 8) & 0xFF)] ^
        t[5 * 256 + ((lo >>> 16) & 0xFF)] ^
        t[4 * 256 + (lo >>> 24)] ^
        t[3 * 256 + data[p + 4]] ^
        t[2 * 256 + data[p + 5]] ^
        t[1 * 256 + data[p + 6]] ^
        t[data[p + 7]];
    p += 8;
  }

  while (p != end) {
    c = (c >>> 8) ^ t[(c ^ data[p++]) & 0xFF];
  }
  return c;
}

/// `crc32()`: CRC32 checksum of [size] bytes of [data] starting at [offset]
/// (all of [data] by default).
int crc32(Uint8List data, [int offset = 0, int? size]) => crc32Finalize(
    crc32Update(kCrc32Initial, data, offset, size ?? data.length - offset));
