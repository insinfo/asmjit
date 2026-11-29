/// Port of blend2d/unicode/unicode_p.h and unicode.cpp (`bl::Unicode`):
/// UTF-8/UTF-16/UTF-32/Latin1 validation and conversion, and the readers and
/// writers they are built from.
///
/// Upstream works on raw pointers; here every buffer is a [Uint8List] plus a
/// byte offset, and the readers/writers keep byte positions (`_ptr`, `_end`).
/// The `kFlags` template parameters of the readers are runtime [IOFlags]
/// arguments, and the code point returned through `uint32_t& uc` is stored
/// in [Utf8Reader.uc] (and `uc_size_in_bytes` in `ucSizeInBytes`). UTF-16 and
/// UTF-32 use the host byte order (`BL_BYTE_ORDER_NATIVE`), as upstream; the
/// aligned/unaligned variants upstream selects compute the same results.
library;

import 'dart:typed_data';

import '../core/result.dart';

/// `BLTextEncoding` (blend2d/core/api.h) - a private copy until the port of
/// the api.h enums lands in core/; it should then be replaced by it.
abstract final class BLTextEncoding {
  /// UTF-8 encoding.
  static const int kUtf8 = 0;

  /// UTF-16 encoding (native endian).
  static const int kUtf16 = 1;

  /// UTF-32 encoding (native endian).
  static const int kUtf32 = 2;

  /// LATIN1 encoding (one byte per character).
  static const int kLatin1 = 3;

  /// Maximum value of `BLTextEncoding`.
  static const int kMaxValue = 3;
}

// bl::Unicode - Constants
// =======================

/// Special unicode characters (`CharCode`).
abstract final class CharCode {
  /// Native Byte-Order-Mark.
  static const int kCharBOM = 0x00FEFF;

  /// Last code-point.
  static const int kCharMax = 0x10FFFF;

  /// Replacement character.
  static const int kCharReplacement = 0x00FFFD;

  /// First char in Mongolian 'free variation selectors' FVS1..FVS3.
  static const int kCharFVS1 = 0x00180B;

  /// Last char in Mongolian 'free variation selectors' FVS1..FVS3.
  static const int kCharFVS3 = 0x00180D;

  /// First char in 'variation selectors' VS1..VS16.
  static const int kCharVS1 = 0x00FE00;

  /// Last char in 'variation selectors' VS1..VS16.
  static const int kCharVS16 = 0x00FE0F;

  /// First char in 'variation selectors supplement' VS17..VS256.
  static const int kCharVS17 = 0x0E0100;

  /// Last char in 'variation selectors supplement' VS17..VS256.
  static const int kCharVS256 = 0x0E01EF;

  /// First surrogate code-point.
  static const int kCharSurrogateFirst = 0x00D800;

  /// Last surrogate code-point.
  static const int kCharSurrogateLast = 0x00DFFF;

  /// First high-surrogate code-point
  static const int kCharHiSurrogateFirst = 0x00D800;

  /// Last high-surrogate code-point
  static const int kCharHiSurrogateLast = 0x00DBFF;

  /// First low-surrogate code-point
  static const int kCharLoSurrogateFirst = 0x00DC00;

  /// Last low-surrogate code-point
  static const int kCharLoSurrogateLast = 0x00DFFF;
}

/// Flags that can be used to parametrize unicode I/O iterators (`IOFlags`).
abstract final class IOFlags {
  static const int kNoFlags = 0;
  static const int kUnaligned = 0x00000001;
  static const int kByteSwap = 0x00000002;
  static const int kStrict = 0x00000004;
  static const int kCalcIndex = 0x00000008;

  static final int kByteOrderLE = Endian.host == Endian.little ? 0 : kByteSwap;
  static final int kByteOrderBE = Endian.host == Endian.big ? 0 : kByteSwap;
}

// bl::Unicode - Data
// ==================

/// `utf8_size_data[]`.
///
/// NOTE: Theoretically UTF-8 sequence can be extended to support sequences up
/// to 6 bytes, however, since UCS-4 code-point's maximum value is 0x10FFFF it
/// also limits the maximum length of a UTF-8 encoded character to 4 bytes.
final Uint8List utf8SizeData = Uint8List.fromList(const <int>[
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, // 0   - 15
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, // 16  - 31
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, // 32  - 47
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, // 48  - 63
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, // 64  - 79
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, // 80  - 95
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, // 96  - 111
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, // 112 - 127
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 128 - 143
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 144 - 159
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 160 - 175
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 176 - 191
  0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, // 192 - 207
  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, // 208 - 223
  3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, // 224 - 239
  4, 4, 4, 4, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 //  240 - 255
]);

// bl::Unicode - Utilities
// =======================

/// `utf8_char_size()`.
@pragma('vm:prefer-inline')
int utf8CharSize(int c) => utf8SizeData[c & 0xFF];

/// `isValidUtf8()` (for a `uint8_t` value).
@pragma('vm:prefer-inline')
bool isValidUtf8(int c) {
  c &= 0xFF;
  return c < 128 || ((c - 194) & 0xFF) < (245 - 194);
}

/// `is_ascii_alpha()`.
bool isAsciiAlpha(int x) =>
    (x | 0x20) >= 0x61 /* 'a' */ && (x | 0x20) <= 0x7A /* 'z' */;

/// `is_ascii_digit()`.
bool isAsciiDigit(int x) => x >= 0x30 && x <= 0x39;

/// `is_ascii_alnum()`.
bool isAsciiAlnum(int x) => isAsciiAlpha(x) || (x >= 0x30 && x <= 0x39);

/// `ascii_to_lower()`.
int asciiToLower(int x) => x >= 0x41 && x <= 0x5A ? (x | 0x20) : x;

/// `ascii_to_upper()`.
int asciiToUpper(int x) => x >= 0x61 && x <= 0x7A ? (x & ~0x20) : x;

/// Tests whether the unicode character [uc] is high or low surrogate
/// (`is_surrogate()`).
@pragma('vm:prefer-inline')
bool isSurrogate(int uc) =>
    uc >= CharCode.kCharSurrogateFirst && uc <= CharCode.kCharSurrogateLast;

/// Tests whether the unicode character [uc] is a high (leading) surrogate
/// (`is_hi_surrogate()`).
@pragma('vm:prefer-inline')
bool isHiSurrogate(int uc) =>
    uc >= CharCode.kCharHiSurrogateFirst && uc <= CharCode.kCharHiSurrogateLast;

/// Tests whether the unicode character [uc] is a low (trailing) surrogate
/// (`is_lo_surrogate()`).
@pragma('vm:prefer-inline')
bool isLoSurrogate(int uc) =>
    uc >= CharCode.kCharLoSurrogateFirst && uc <= CharCode.kCharLoSurrogateLast;

/// Composes [hi] and [lo] surrogates into a unicode code-point
/// (`char_from_surrogate()`).
@pragma('vm:prefer-inline')
int charFromSurrogate(int hi, int lo) =>
    ((hi << 10) +
        lo -
        ((CharCode.kCharSurrogateFirst << 10) +
            CharCode.kCharLoSurrogateFirst -
            0x10000)) &
    0xFFFFFFFF;

/// Decomposes a unicode code-point into `hi` and `lo` surrogates
/// (`bl_char_to_surrogate()`).
@pragma('vm:prefer-inline')
(int, int) blCharToSurrogate(int uc) {
  uc -= 0x10000;
  return (
    CharCode.kCharHiSurrogateFirst | (uc >>> 10),
    CharCode.kCharLoSurrogateFirst | (uc & 0x3FF)
  );
}

@pragma('vm:prefer-inline')
Endian _byteOrder(int flags) => (flags & IOFlags.kByteSwap) != 0
    ? (Endian.host == Endian.little ? Endian.big : Endian.little)
    : Endian.host;

// bl::Unicode - Validation
// ========================

/// `ValidationState`.
final class ValidationState {
  int utf8Index = 0;
  int utf16Index = 0;
  int utf32Index = 0;

  /// `reset()`.
  void reset() {
    utf8Index = 0;
    utf16Index = 0;
    utf32Index = 0;
  }

  /// `has_smp()`.
  bool get hasSmp => utf16Index != utf32Index;
}

/// Not really anything to validate, we just want to calculate a
/// corresponding UTF-8 size (`validate_latin1_string()`).
BLResult _validateLatin1String(
    Uint8List data, int offset, int size, ValidationState state) {
  var extra = 0;
  state.utf16Index = size;
  state.utf32Index = size;

  for (var i = 0; i < size; i++) {
    extra += data[offset + i] >>> 7;
  }

  // `add_overflow()` can't overflow for sizes of Dart lists.
  state.utf8Index = size + extra;
  return BLResultCode.kSuccess;
}

/// `bl_validate_unicode()`: validates [sizeInBytes] bytes of [data] at
/// [offset] in [encoding] ([BLTextEncoding]) and computes the UTF-8, UTF-16
/// and UTF-32 lengths of the valid part.
BLResult blValidateUnicode(Uint8List data, int offset, int sizeInBytes,
    int encoding, ValidationState state) {
  BLResult result;
  state.reset();

  switch (encoding) {
    case BLTextEncoding.kLatin1:
      return _validateLatin1String(data, offset, sizeInBytes, state);

    case BLTextEncoding.kUtf8:
      final it = Utf8Reader(data, offset, sizeInBytes);
      result = it.validate(IOFlags.kStrict | IOFlags.kCalcIndex);
      state.utf8Index = it.utf8Index(offset);
      state.utf16Index = it.utf16Index(offset);
      state.utf32Index = it.utf32Index(offset);
      return result;

    case BLTextEncoding.kUtf16:
      final it = Utf16Reader(data, offset, sizeInBytes);
      result = it
          .validate(IOFlags.kStrict | IOFlags.kUnaligned | IOFlags.kCalcIndex);
      state.utf8Index = it.utf8Index(offset);
      state.utf16Index = it.utf16Index(offset);
      state.utf32Index = it.utf32Index(offset);

      if (result == BLResultCode.kSuccess && (sizeInBytes & 0x1) != 0) {
        result = BLResultCode.kErrorDataTruncated;
      }
      return result;

    case BLTextEncoding.kUtf32:
      final it = Utf32Reader(data, offset, sizeInBytes);
      result = it
          .validate(IOFlags.kStrict | IOFlags.kUnaligned | IOFlags.kCalcIndex);
      state.utf8Index = it.utf8Index(offset);
      state.utf16Index = it.utf16Index(offset);
      state.utf32Index = it.utf32Index(offset);

      if (result == BLResultCode.kSuccess && (sizeInBytes & 0x3) != 0) {
        result = BLResultCode.kErrorDataTruncated;
      }
      return result;

    default:
      return BLResultCode.kErrorInvalidValue;
  }
}

/// `bl_validate_utf8()`.
BLResult blValidateUtf8(
        Uint8List data, int offset, int size, ValidationState state) =>
    blValidateUnicode(data, offset, size, BLTextEncoding.kUtf8, state);

/// `bl_validate_utf16()` ([size] in 16-bit units).
BLResult blValidateUtf16(
        Uint8List data, int offset, int size, ValidationState state) =>
    blValidateUnicode(data, offset, size * 2, BLTextEncoding.kUtf16, state);

/// `bl_validate_utf32()` ([size] in 32-bit units).
BLResult blValidateUtf32(
        Uint8List data, int offset, int size, ValidationState state) =>
    blValidateUnicode(data, offset, size * 4, BLTextEncoding.kUtf32, state);

// bl::Unicode - Conversion
// ========================

/// `ConversionState`.
final class ConversionState {
  int dstIndex = 0;
  int srcIndex = 0;

  /// `reset()`.
  void reset() {
    dstIndex = 0;
    srcIndex = 0;
  }
}

/// A unicode reader (`Utf8Reader`, `Utf16Reader`, `Utf32Reader`).
abstract base class UnicodeReader {
  /// Current byte position (`_ptr`).
  int ptr = 0;

  /// End of input (`_end`).
  int end = 0;

  /// The last code point read by [next] (the `uc` output).
  int uc = 0;

  /// The size of the last code point read by [next] (the
  /// `uc_size_in_bytes` output).
  int ucSizeInBytes = 0;

  /// `has_next()`.
  bool get hasNext => ptr != end;

  /// `remaining_byte_size()`.
  int get remainingByteSize => end - ptr;

  /// `byte_index(start)`.
  int byteIndex(int start) => ptr - start;

  int utf8Index(int start);
  int utf16Index(int start);
  int utf32Index(int start);

  /// `next<kFlags>(uc, uc_size_in_bytes)`.
  BLResult next([int flags = IOFlags.kNoFlags]);

  /// `skip_one_unit()`.
  void skipOneUnit();

  /// `validate<kFlags>()`.
  BLResult validate([int flags = IOFlags.kNoFlags]) {
    var result = BLResultCode.kSuccess;
    while (hasNext) {
      result = next(flags);
      if (result != BLResultCode.kSuccess) break;
    }
    return result;
  }
}

// bl::Unicode - UTF8 Reader
// =========================

/// UTF-8 reader (`Utf8Reader`).
final class Utf8Reader extends UnicodeReader {
  /// `kCharSize`.
  static const int kCharSize = 1;

  Uint8List data;

  /// `index() - _utf32_index_subtract` yields the current `utf32_index`.
  int utf32IndexSubtract = 0;

  /// Number of surrogates is required to calculate `utf16_index`.
  int utf16SurrogateCount = 0;

  Utf8Reader(this.data, int offset, int byteSize) {
    reset(data, offset, byteSize);
  }

  /// `reset()`.
  void reset(Uint8List data, int offset, int byteSize) {
    this.data = data;
    ptr = offset;
    end = offset + byteSize;
    utf32IndexSubtract = 0;
    utf16SurrogateCount = 0;
  }

  @override
  int utf8Index(int start) => byteIndex(start);

  @override
  int utf16Index(int start) => utf32Index(start) + utf16SurrogateCount;

  @override
  int utf32Index(int start) => byteIndex(start) - utf32IndexSubtract;

  /// `native_index()`.
  int nativeIndex(int start) => utf8Index(start);

  @override
  BLResult next([int flags = IOFlags.kNoFlags]) {
    var uc = data[ptr];
    var ucSize = 1;

    ptr++;
    if (uc < 0x80) {
      // 1-Byte UTF-8 Sequence -> [0x00..0x7F].
      // ...nothing to do...
    } else {
      // Start of MultiByte.
      const kMultiByte = 0xC2;

      uc = (uc - kMultiByte) & 0xFFFFFFFF;
      if (uc < 0xE0 - kMultiByte) {
        // 2-Byte UTF-8 Sequence -> [0x80-0x7FF].
        ptr++;
        ucSize = 2;

        // Truncated input.
        if (ptr > end) {
          ptr -= ucSize;
          ucSizeInBytes = ucSize;
          return BLResultCode.kErrorDataTruncated;
        }

        // All consecutive bytes must be '10xxxxxx'.
        final b1 = data[ptr - 1] ^ 0x80;
        uc = ((uc + kMultiByte - 0xC0) << 6) + b1;

        if (b1 > 0x3F) {
          ptr -= ucSize;
          ucSizeInBytes = ucSize;
          this.uc = uc;
          return BLResultCode.kErrorInvalidString;
        }

        // 2-Byte UTF-8 maps to one UTF-16 or UTF-32 code-point, so subtract
        // 1.
        if ((flags & IOFlags.kCalcIndex) != 0) utf32IndexSubtract += 1;
      } else if (uc < 0xF0 - kMultiByte) {
        // 3-Byte UTF-8 Sequence -> [0x800-0xFFFF].
        ptr += 2;
        ucSize = 3;

        // Truncated input.
        if (ptr > end) {
          ptr -= ucSize;
          ucSizeInBytes = ucSize;
          return BLResultCode.kErrorDataTruncated;
        }

        final b1 = data[ptr - 2] ^ 0x80;
        final b2 = data[ptr - 1] ^ 0x80;
        uc = ((uc + kMultiByte - 0xE0) << 12) + (b1 << 6) + b2;

        // 1. All consecutive bytes must be '10xxxxxx'.
        // 2. Refuse overlong UTF-8.
        if ((b1 | b2) > 0x3F || uc < 0x800) {
          ptr -= ucSize;
          ucSizeInBytes = ucSize;
          this.uc = uc;
          return BLResultCode.kErrorInvalidString;
        }

        // 3-Byte UTF-8 maps to one UTF-16 or UTF-32 code-point, so subtract
        // 2.
        if ((flags & IOFlags.kCalcIndex) != 0) utf32IndexSubtract += 2;
      } else {
        // 4-Byte UTF-8 Sequence -> [0x010000-0x10FFFF].
        ptr += 3;
        ucSize = 4;

        // Truncated input.
        if (ptr > end) {
          // If this happens we want to report a correct error, bytes 0xF5 and
          // above are always invalid and normally caught later.
          ptr -= ucSize;
          ucSizeInBytes = ucSize;
          if (uc >= 0xF5 - kMultiByte) {
            return BLResultCode.kErrorInvalidString;
          } else {
            return BLResultCode.kErrorDataTruncated;
          }
        }

        final b1 = data[ptr - 3] ^ 0x80;
        final b2 = data[ptr - 2] ^ 0x80;
        final b3 = data[ptr - 1] ^ 0x80;
        uc = (((uc + kMultiByte - 0xF0) << 18) + (b1 << 12) + (b2 << 6) + b3) &
            0xFFFFFFFF;

        // 1. All consecutive bytes must be '10xxxxxx'.
        // 2. Refuse overlong UTF-8.
        // 3. Make sure the final character is <= U+10FFFF.
        if ((b1 | b2 | b3) > 0x3F || uc < 0x010000 || uc > CharCode.kCharMax) {
          ptr -= ucSize;
          ucSizeInBytes = ucSize;
          this.uc = uc;
          return BLResultCode.kErrorInvalidString;
        }

        // 4-Byte UTF-8 maps to one UTF-16 or UTF-32 code-point, so subtract
        // 3.
        if ((flags & IOFlags.kCalcIndex) != 0) {
          utf32IndexSubtract += 3;
          utf16SurrogateCount += 1;
        }
      }
    }

    this.uc = uc;
    ucSizeInBytes = ucSize;
    return BLResultCode.kSuccess;
  }

  @override
  void skipOneUnit() {
    ptr++;
  }
}

// bl::Unicode - UTF16 Reader
// ==========================

/// UTF-16 reader (`Utf16Reader`).
final class Utf16Reader extends UnicodeReader {
  /// `kCharSize`.
  static const int kCharSize = 2;

  Uint8List data;
  late ByteData _view;

  int utf8IndexAdd = 0;
  int utf16SurrogateCount = 0;

  Utf16Reader(this.data, int offset, int byteSize) {
    reset(data, offset, byteSize);
  }

  /// `reset()`.
  void reset(Uint8List data, int offset, int byteSize) {
    this.data = data;
    _view = ByteData.sublistView(data);
    ptr = offset;
    end = offset + (byteSize & ~1);
    utf8IndexAdd = 0;
    utf16SurrogateCount = 0;
  }

  @override
  int utf8Index(int start) => utf16Index(start) + utf8IndexAdd;

  @override
  int utf16Index(int start) => byteIndex(start) ~/ 2;

  @override
  int utf32Index(int start) => utf16Index(start) - utf16SurrogateCount;

  /// `native_index()`.
  int nativeIndex(int start) => utf16Index(start);

  @override
  BLResult next([int flags = IOFlags.kNoFlags]) {
    final byteOrder = _byteOrder(flags);
    var uc = _view.getUint16(ptr, byteOrder);
    ptr += 2;

    if (isSurrogate(uc)) {
      if (isHiSurrogate(uc)) {
        if (ptr != end) {
          final lo = _view.getUint16(ptr, byteOrder);
          if (isLoSurrogate(lo)) {
            uc = charFromSurrogate(uc, lo);
            ptr += 2;

            // Add two to `_utf8_index_add` as two surrogates count as 2, so
            // we have to add 2 more to have UTF-8 length of a valid
            // surrogate.
            if ((flags & IOFlags.kCalcIndex) != 0) {
              utf8IndexAdd += 2;
              utf16SurrogateCount += 1;
            }

            this.uc = uc;
            ucSizeInBytes = 4;
            return BLResultCode.kSuccess;
          } else {
            if ((flags & IOFlags.kStrict) != 0) {
              ptr -= 2;
              this.uc = uc;
              return BLResultCode.kErrorInvalidString;
            }
          }
        } else {
          if ((flags & IOFlags.kStrict) != 0) {
            ptr -= 2;
            this.uc = uc;
            return BLResultCode.kErrorDataTruncated;
          }
        }
      } else {
        if ((flags & IOFlags.kStrict) != 0) {
          ptr -= 2;
          this.uc = uc;
          return BLResultCode.kErrorInvalidString;
        }
      }
    }

    // Either not surrogate or fallback in non-strict mode.
    if ((flags & IOFlags.kCalcIndex) != 0) {
      utf8IndexAdd += (uc >= 0x0080 ? 1 : 0) + (uc >= 0x0800 ? 1 : 0);
    }

    this.uc = uc;
    ucSizeInBytes = 2;
    return BLResultCode.kSuccess;
  }

  @override
  void skipOneUnit() {
    ptr += 2;
  }

  /// `readU16<kFlags>()`.
  static int readU16(ByteData view, int ptr, [int flags = IOFlags.kNoFlags]) =>
      view.getUint16(ptr, _byteOrder(flags));
}

// bl::Unicode - UTF32 Reader
// ==========================

/// UTF-32 reader (`Utf32Reader`).
final class Utf32Reader extends UnicodeReader {
  /// `kCharSize`.
  static const int kCharSize = 4;

  Uint8List data;
  late ByteData _view;

  int utf8IndexAdd = 0;
  int utf16SurrogateCount = 0;

  Utf32Reader(this.data, int offset, int byteSize) {
    reset(data, offset, byteSize);
  }

  /// `reset()`.
  void reset(Uint8List data, int offset, int byteSize) {
    this.data = data;
    _view = ByteData.sublistView(data);
    ptr = offset;
    end = offset + (byteSize & ~3);
    utf8IndexAdd = 0;
    utf16SurrogateCount = 0;
  }

  @override
  int utf8Index(int start) =>
      utf32Index(start) + utf16SurrogateCount + utf8IndexAdd;

  @override
  int utf16Index(int start) => utf32Index(start) + utf16SurrogateCount;

  @override
  int utf32Index(int start) => byteIndex(start) ~/ 4;

  /// `native_index()`.
  int nativeIndex(int start) => utf32Index(start);

  @override
  BLResult next([int flags = IOFlags.kNoFlags]) {
    final uc = _view.getUint32(ptr, _byteOrder(flags));
    this.uc = uc;
    if (uc > CharCode.kCharMax) {
      return BLResultCode.kErrorInvalidString;
    }

    if ((flags & IOFlags.kStrict) != 0) {
      if (isSurrogate(uc)) {
        return BLResultCode.kErrorInvalidString;
      }
    }

    if ((flags & IOFlags.kCalcIndex) != 0) {
      utf8IndexAdd += (uc >= 0x800 ? 1 : 0) + (uc >= 0x80 ? 1 : 0);
      utf16SurrogateCount += uc >= 0x10000 ? 1 : 0;
    }

    ptr += 4;
    ucSizeInBytes = 4;
    return BLResultCode.kSuccess;
  }

  @override
  void skipOneUnit() {
    ptr += 4;
  }

  /// `readU32<kFlags>()`.
  static int readU32(ByteData view, int ptr, [int flags = IOFlags.kNoFlags]) =>
      view.getUint32(ptr, _byteOrder(flags));
}

/// A unicode writer (`Utf8Writer`, `Utf16Writer`, `Utf32Writer`).
abstract base class UnicodeWriter {
  final Uint8List data;

  /// Current byte position (`_ptr`).
  int ptr = 0;

  /// End of the destination in bytes (`_end`).
  int end = 0;

  UnicodeWriter(this.data);

  /// `at_end()`.
  bool get atEnd => ptr == end;

  /// `write(uc)`.
  BLResult write(int uc);
}

// bl::Unicode - UTF8 Writer
// =========================

/// UTF8 writer (`Utf8Writer`).
final class Utf8Writer extends UnicodeWriter {
  /// Creates a writer of [size] bytes at [offset] of [dst].
  Utf8Writer(Uint8List dst, int offset, int size) : super(dst) {
    reset(offset, size);
  }

  /// `reset()`.
  void reset(int offset, int size) {
    ptr = offset;
    end = offset + size;
  }

  /// `index(start)`.
  int index(int start) => ptr - start;

  /// `remaining_size()`.
  int get remainingSize => end - ptr;

  @override
  BLResult write(int uc) {
    if (uc <= 0x7F) {
      return writeByte(uc);
    } else if (uc <= 0x7FF) {
      return write2Bytes(uc);
    } else if (uc <= 0xFFFF) {
      return write3Bytes(uc);
    } else {
      return write4Bytes(uc);
    }
  }

  /// `write_unsafe()`.
  BLResult writeUnsafe(int uc) {
    if (uc <= 0x7F) {
      return writeByteUnsafe(uc);
    } else if (uc <= 0x7FF) {
      return write2BytesUnsafe(uc);
    } else if (uc <= 0xFFFF) {
      return write3BytesUnsafe(uc);
    } else {
      return write4BytesUnsafe(uc);
    }
  }

  /// `write_byte()`.
  BLResult writeByte(int uc) {
    if (atEnd) return BLResultCode.kErrorNoSpaceLeft;

    data[ptr] = uc & 0xFF;
    ptr++;
    return BLResultCode.kSuccess;
  }

  /// `write_byte_unsafe()`.
  BLResult writeByteUnsafe(int uc) {
    data[ptr] = uc & 0xFF;
    ptr++;
    return BLResultCode.kSuccess;
  }

  /// `write2_bytes()`.
  BLResult write2Bytes(int uc) {
    ptr += 2;
    if (ptr > end) {
      ptr -= 2;
      return BLResultCode.kErrorNoSpaceLeft;
    }

    data[ptr - 2] = (0xC0 | (uc >>> 6)) & 0xFF;
    data[ptr - 1] = (0x80 | (uc & 63)) & 0xFF;
    return BLResultCode.kSuccess;
  }

  /// `write2_bytes_unsafe()`.
  BLResult write2BytesUnsafe(int uc) {
    data[ptr + 0] = (0xC0 | (uc >>> 6)) & 0xFF;
    data[ptr + 1] = (0x80 | (uc & 63)) & 0xFF;

    ptr += 2;
    return BLResultCode.kSuccess;
  }

  /// `write3_bytes()`.
  BLResult write3Bytes(int uc) {
    ptr += 3;
    if (ptr > end) {
      ptr -= 3;
      return BLResultCode.kErrorNoSpaceLeft;
    }

    data[ptr - 3] = (0xE0 | (uc >>> 12)) & 0xFF;
    data[ptr - 2] = (0x80 | ((uc >>> 6) & 63)) & 0xFF;
    data[ptr - 1] = (0x80 | (uc & 63)) & 0xFF;
    return BLResultCode.kSuccess;
  }

  /// `write3_bytes_unsafe()`.
  BLResult write3BytesUnsafe(int uc) {
    data[ptr + 0] = (0xE0 | (uc >>> 12)) & 0xFF;
    data[ptr + 1] = (0x80 | ((uc >>> 6) & 63)) & 0xFF;
    data[ptr + 2] = (0x80 | (uc & 63)) & 0xFF;

    ptr += 3;
    return BLResultCode.kSuccess;
  }

  /// `write4_bytes()`.
  BLResult write4Bytes(int uc) {
    ptr += 4;
    if (ptr > end) {
      ptr -= 4;
      return BLResultCode.kErrorNoSpaceLeft;
    }

    data[ptr - 4] = (0xF0 | (uc >>> 18)) & 0xFF;
    data[ptr - 3] = (0x80 | ((uc >>> 12) & 63)) & 0xFF;
    data[ptr - 2] = (0x80 | ((uc >>> 6) & 63)) & 0xFF;
    data[ptr - 1] = (0x80 | (uc & 63)) & 0xFF;
    return BLResultCode.kSuccess;
  }

  /// `write4_bytes_unsafe()`.
  BLResult write4BytesUnsafe(int uc) {
    data[ptr + 0] = (0xF0 | (uc >>> 18)) & 0xFF;
    data[ptr + 1] = (0x80 | ((uc >>> 12) & 63)) & 0xFF;
    data[ptr + 2] = (0x80 | ((uc >>> 6) & 63)) & 0xFF;
    data[ptr + 3] = (0x80 | (uc & 63)) & 0xFF;

    ptr += 4;
    return BLResultCode.kSuccess;
  }
}

// bl::Unicode - UTF16 Writer
// ==========================

/// UTF16 writer that can be parametrized by `ByteOrder` (`Utf16Writer`).
final class Utf16Writer extends UnicodeWriter {
  final ByteData _view;
  final Endian byteOrder;

  /// Creates a writer of [size] 16-bit units at byte [offset] of [dst].
  Utf16Writer(Uint8List dst, int offset, int size, [Endian? byteOrder])
      : _view = ByteData.sublistView(dst),
        byteOrder = byteOrder ?? Endian.host,
        super(dst) {
    reset(offset, size);
  }

  /// `reset()`.
  void reset(int offset, int size) {
    ptr = offset;
    end = offset + size * 2;
  }

  /// `index(start)` (in 16-bit units).
  int index(int start) => (ptr - start) ~/ 2;

  /// `remaining_size()` (in 16-bit units).
  int get remainingSize => (end - ptr) ~/ 2;

  @override
  BLResult write(int uc) {
    if (uc <= 0xFFFF) {
      return writeBMP(uc);
    } else {
      return writeSMP(uc);
    }
  }

  /// `writeBMP()`.
  BLResult writeBMP(int uc) {
    if (atEnd) return BLResultCode.kErrorNoSpaceLeft;

    _view.setUint16(ptr, uc, byteOrder);
    ptr += 2;
    return BLResultCode.kSuccess;
  }

  /// `writeBMPUnsafe()`.
  BLResult writeBMPUnsafe(int uc) {
    _view.setUint16(ptr, uc, byteOrder);
    ptr += 2;
    return BLResultCode.kSuccess;
  }

  /// `writeSMP()`.
  BLResult writeSMP(int uc) {
    ptr += 4;
    if (ptr > end) {
      ptr -= 4;
      return BLResultCode.kErrorNoSpaceLeft;
    }

    final (hi, lo) = blCharToSurrogate(uc);

    _view.setUint16(ptr - 4, hi, byteOrder);
    _view.setUint16(ptr - 2, lo, byteOrder);
    return BLResultCode.kSuccess;
  }

  /// `writeSMPUnsafe()`.
  BLResult writeSMPUnsafe(int uc) {
    final (hi, lo) = blCharToSurrogate(uc);

    _view.setUint16(ptr + 0, hi, byteOrder);
    _view.setUint16(ptr + 2, lo, byteOrder);

    ptr += 4;
    return BLResultCode.kSuccess;
  }
}

// bl::Unicode - UTF32 Writer
// ==========================

/// UTF32 writer that can be parametrized by `ByteOrder` (`Utf32Writer`).
final class Utf32Writer extends UnicodeWriter {
  final ByteData _view;
  final Endian byteOrder;

  /// Creates a writer of [size] 32-bit units at byte [offset] of [dst].
  Utf32Writer(Uint8List dst, int offset, int size, [Endian? byteOrder])
      : _view = ByteData.sublistView(dst),
        byteOrder = byteOrder ?? Endian.host,
        super(dst) {
    reset(offset, size);
  }

  /// `reset()`.
  void reset(int offset, int size) {
    ptr = offset;
    end = offset + size * 4;
  }

  /// `index(start)` (in 32-bit units).
  int index(int start) => (ptr - start) ~/ 4;

  /// `remaining_size()` (in 32-bit units).
  int get remainingSize => (end - ptr) ~/ 4;

  @override
  BLResult write(int uc) {
    if (atEnd) return BLResultCode.kErrorNoSpaceLeft;

    _view.setUint32(ptr, uc, byteOrder);
    ptr += 4;
    return BLResultCode.kSuccess;
  }
}

/// `convert_unicode_impl<Writer, Iterator, kFlags>()`: a simple
/// implementation. It iterates `src` char-by-char and writes it to the
/// destination.
BLResult _convertUnicodeImpl(
    UnicodeWriter writer,
    int dstStart,
    UnicodeReader iter,
    int srcStart,
    int charSize,
    int flags,
    ConversionState state) {
  var result = BLResultCode.kSuccess;
  while (iter.hasNext) {
    result = iter.next(flags);
    if (result != BLResultCode.kSuccess) break;

    result = writer.write(iter.uc);
    if (result != BLResultCode.kSuccess) {
      state.dstIndex = writer.ptr - dstStart;
      state.srcIndex = iter.ptr - srcStart - iter.ucSizeInBytes;
      return result;
    }
  }

  state.dstIndex = writer.ptr - dstStart;
  state.srcIndex = iter.ptr - srcStart;

  if (charSize > 1 &&
      result == BLResultCode.kSuccess &&
      (state.srcIndex & (charSize - 1)) != 0) {
    return BLResultCode.kErrorDataTruncated;
  } else {
    return result;
  }
}

// `(dst_encoding << 2) | src_encoding` values of convert_unicode().
const int _kLatin1FromLatin1 =
    (BLTextEncoding.kLatin1 << 2) | BLTextEncoding.kLatin1;
const int _kUtf8FromLatin1 =
    (BLTextEncoding.kUtf8 << 2) | BLTextEncoding.kLatin1;
const int _kUtf8FromUtf8 = (BLTextEncoding.kUtf8 << 2) | BLTextEncoding.kUtf8;
const int _kUtf8FromUtf16 = (BLTextEncoding.kUtf8 << 2) | BLTextEncoding.kUtf16;
const int _kUtf8FromUtf32 = (BLTextEncoding.kUtf8 << 2) | BLTextEncoding.kUtf32;
const int _kUtf16FromLatin1 =
    (BLTextEncoding.kUtf16 << 2) | BLTextEncoding.kLatin1;
const int _kUtf16FromUtf8 = (BLTextEncoding.kUtf16 << 2) | BLTextEncoding.kUtf8;
const int _kUtf16FromUtf16 =
    (BLTextEncoding.kUtf16 << 2) | BLTextEncoding.kUtf16;
const int _kUtf16FromUtf32 =
    (BLTextEncoding.kUtf16 << 2) | BLTextEncoding.kUtf32;
const int _kUtf32FromLatin1 =
    (BLTextEncoding.kUtf32 << 2) | BLTextEncoding.kLatin1;
const int _kUtf32FromUtf8 = (BLTextEncoding.kUtf32 << 2) | BLTextEncoding.kUtf8;
const int _kUtf32FromUtf16 =
    (BLTextEncoding.kUtf32 << 2) | BLTextEncoding.kUtf16;
const int _kUtf32FromUtf32 =
    (BLTextEncoding.kUtf32 << 2) | BLTextEncoding.kUtf32;

/// `convert_unicode()`: converts a string from one encoding to another.
///
/// Convert function works at a byte level. All sizes here are including those
/// stored in a [ConversionState] are byte entities. So for example to convert
/// a single UTF-16 BMP character the source size must be 2, etc...
///
/// NOTE (upstream behavior, kept): the `UTF8 <- LATIN1` conversion with a
/// destination smaller than twice the source leaves `state` at zero when it
/// succeeds (only its error path stores the indices).
BLResult convertUnicode(
    Uint8List dst,
    int dstOffset,
    int dstSizeInBytes,
    int dstEncoding,
    Uint8List src,
    int srcOffset,
    int srcSizeInBytes,
    int srcEncoding,
    ConversionState state) {
  var result = BLResultCode.kSuccess;
  state.reset();

  final encodingCombined = (dstEncoding << 2) | srcEncoding;
  switch (encodingCombined) {
    // MemCpy
    // ------

    case _kLatin1FromLatin1:
      final copySize =
          dstSizeInBytes < srcSizeInBytes ? dstSizeInBytes : srcSizeInBytes;
      dst.setRange(dstOffset, dstOffset + copySize, src, srcOffset);

      state.dstIndex = copySize;
      state.srcIndex = copySize;

      if (dstSizeInBytes < srcSizeInBytes) {
        result = BLResultCode.kErrorNoSpaceLeft;
      }

    // Utf8 <- Latin1
    // --------------

    case _kUtf8FromLatin1:
      final writer = Utf8Writer(dst, dstOffset, dstSizeInBytes);

      if (dstSizeInBytes ~/ 2 >= srcSizeInBytes) {
        // Fast case, there is enough space in `dst` even for the worst-case
        // scenario.
        for (var i = 0; i < srcSizeInBytes; i++) {
          final uc = src[srcOffset + i];
          if (uc <= 0x7F) {
            writer.writeByteUnsafe(uc);
          } else {
            writer.write2BytesUnsafe(uc);
          }
        }

        state.srcIndex = srcSizeInBytes;
        state.dstIndex = writer.index(dstOffset);
      } else {
        for (var i = 0; i < srcSizeInBytes; i++) {
          final uc = src[srcOffset + i];
          if (uc <= 0x7F) {
            result = writer.writeByte(uc);
          } else {
            result = writer.write2Bytes(uc);
          }

          if (result != BLResultCode.kSuccess) {
            state.dstIndex = writer.index(dstOffset);
            state.srcIndex = i;
            break;
          }
        }
      }

    // Utf8 <- Utf8
    // ------------

    case _kUtf8FromUtf8:
      final copySize =
          dstSizeInBytes < srcSizeInBytes ? dstSizeInBytes : srcSizeInBytes;
      final validationState = ValidationState();

      result = blValidateUnicode(
          src, srcOffset, copySize, BLTextEncoding.kUtf8, validationState);
      final validatedSize = validationState.utf8Index;

      if (validatedSize != 0) {
        dst.setRange(dstOffset, dstOffset + validatedSize, src, srcOffset);
      }

      // Prevent `BL_ERROR_DATA_TRUNCATED` in case there is not enough space
      // in destination.
      if (copySize < srcSizeInBytes &&
          (result == BLResultCode.kSuccess ||
              result == BLResultCode.kErrorDataTruncated)) {
        result = BLResultCode.kErrorNoSpaceLeft;
      }

      state.dstIndex = validatedSize;
      state.srcIndex = validatedSize;

    // Utf8 <- Utf16
    // -------------

    case _kUtf8FromUtf16:
      result = _convertUnicodeImpl(
          Utf8Writer(dst, dstOffset, dstSizeInBytes),
          dstOffset,
          Utf16Reader(src, srcOffset, srcSizeInBytes & ~1),
          srcOffset,
          Utf16Reader.kCharSize,
          IOFlags.kStrict | IOFlags.kUnaligned,
          state);

    // Utf8 <- Utf32
    // -------------

    case _kUtf8FromUtf32:
      result = _convertUnicodeImpl(
          Utf8Writer(dst, dstOffset, dstSizeInBytes),
          dstOffset,
          Utf32Reader(src, srcOffset, srcSizeInBytes & ~3),
          srcOffset,
          Utf32Reader.kCharSize,
          IOFlags.kStrict | IOFlags.kUnaligned,
          state);

    // Utf16 <- Latin1
    // ---------------

    case _kUtf16FromLatin1:
      final half = dstSizeInBytes ~/ 2;
      final count = half < srcSizeInBytes ? half : srcSizeInBytes;

      // `MemOps::writeU16aLE()` / `writeU16uLE()`.
      for (var i = 0; i < count; i++) {
        dst[dstOffset + i * 2] = src[srcOffset + i];
        dst[dstOffset + i * 2 + 1] = 0;
      }

      if (count < srcSizeInBytes) {
        result = BLResultCode.kErrorNoSpaceLeft;
      }

      state.dstIndex = count * 2;
      state.srcIndex = count;

    // Utf16 <- Utf8
    // -------------

    case _kUtf16FromUtf8:
      result = _convertUnicodeImpl(
          Utf16Writer(dst, dstOffset, dstSizeInBytes ~/ 2),
          dstOffset,
          Utf8Reader(src, srcOffset, srcSizeInBytes),
          srcOffset,
          Utf8Reader.kCharSize,
          IOFlags.kStrict,
          state);

    // Utf16 <- Utf16
    // --------------

    case _kUtf16FromUtf16:
      final copySize =
          (dstSizeInBytes < srcSizeInBytes ? dstSizeInBytes : srcSizeInBytes) &
              ~1;
      final validationState = ValidationState();

      result = blValidateUnicode(
          src, srcOffset, copySize, BLTextEncoding.kUtf16, validationState);
      final validatedSize = validationState.utf16Index * 2;

      dst.setRange(dstOffset, dstOffset + validatedSize, src, srcOffset);

      // Prevent `BL_ERROR_DATA_TRUNCATED` in case there is not enough space
      // in destination.
      if (copySize < srcSizeInBytes &&
          (result == BLResultCode.kSuccess ||
              result == BLResultCode.kErrorDataTruncated)) {
        result = BLResultCode.kErrorNoSpaceLeft;
      }

      // Report `BL_ERROR_DATA_TRUNCATED` is everything went right, but the
      // source size was not aligned to 2 bytes.
      if (result == BLResultCode.kSuccess && (srcSizeInBytes & 1) != 0) {
        result = BLResultCode.kErrorDataTruncated;
      }

      state.dstIndex = validatedSize;
      state.srcIndex = validatedSize;

    // Utf16 <- Utf32
    // --------------

    case _kUtf16FromUtf32:
      result = _convertUnicodeImpl(
          Utf16Writer(dst, dstOffset, dstSizeInBytes ~/ 2),
          dstOffset,
          Utf32Reader(src, srcOffset, srcSizeInBytes & ~3),
          srcOffset,
          Utf32Reader.kCharSize,
          IOFlags.kStrict | IOFlags.kUnaligned,
          state);

    // Utf32 <- Latin1
    // ---------------

    case _kUtf32FromLatin1:
      final quarter = dstSizeInBytes ~/ 4;
      final count = quarter < srcSizeInBytes ? quarter : srcSizeInBytes;
      final view = ByteData.sublistView(dst);

      // `MemOps::writeU32a()` / `writeU32u()` (native byte order).
      for (var i = 0; i < count; i++) {
        view.setUint32(dstOffset + i * 4, src[srcOffset + i], Endian.host);
      }

      if (count < srcSizeInBytes) {
        result = BLResultCode.kErrorNoSpaceLeft;
      }

      state.dstIndex = count * 4;
      state.srcIndex = count;

    // Utf32 <- Utf8
    // -------------

    case _kUtf32FromUtf8:
      result = _convertUnicodeImpl(
          Utf32Writer(dst, dstOffset, dstSizeInBytes ~/ 4),
          dstOffset,
          Utf8Reader(src, srcOffset, srcSizeInBytes),
          srcOffset,
          Utf8Reader.kCharSize,
          IOFlags.kStrict,
          state);

    // Utf32 <- Utf16
    // --------------

    case _kUtf32FromUtf16:
      result = _convertUnicodeImpl(
          Utf32Writer(dst, dstOffset, dstSizeInBytes ~/ 4),
          dstOffset,
          Utf16Reader(src, srcOffset, srcSizeInBytes & ~1),
          srcOffset,
          Utf16Reader.kCharSize,
          IOFlags.kStrict | IOFlags.kUnaligned,
          state);

    // Utf32 <- Utf32
    // --------------

    case _kUtf32FromUtf32:
      result = _convertUnicodeImpl(
          Utf32Writer(dst, dstOffset, dstSizeInBytes ~/ 4),
          dstOffset,
          Utf32Reader(src, srcOffset, srcSizeInBytes & ~3),
          srcOffset,
          Utf32Reader.kCharSize,
          IOFlags.kStrict,
          state);

    // Invalid
    // -------

    default:
      return BLResultCode.kErrorInvalidValue;
  }

  return result;
}
