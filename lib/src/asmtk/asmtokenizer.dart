/// Assembly tokenizer.
///
/// Port of `asmtk::AsmTokenizer`, `AsmToken`, `AsmTokenType` and
/// `ParseFlags` (asmtk/asmtokenizer.h, asmtokenizer.cpp). The input is a
/// byte buffer (upstream `const uint8_t*` + size); a token refers to a range
/// of it.
library;

import 'dart:typed_data';

import 'strtod.dart';

/// `AsmTokenType`.
enum AsmTokenType {
  kEnd,
  kNL,
  kSym,
  kNSym,
  kU64,
  kF64,
  kLCurl,
  kRCurl,
  kLBracket,
  kRBracket,
  kLParen,
  kRParen,
  kAdd,
  kSub,
  kMul,
  kDiv,
  kComma,
  kColon,
  kOther,
  kInvalid,
}

/// `AsmToken`: a token of the input of an [AsmTokenizer].
final class AsmToken {
  AsmTokenType _type = AsmTokenType.kEnd;

  /// The input the token refers to.
  Uint8List _input = _empty;

  /// Offset of the token in the input (upstream `_data` pointer).
  int _data = 0;
  int _size = 0;

  /// The value (upstream union of `_f64`, `_i64`, `_u64`, `_value_chars`
  /// and `_value_bytes`): a 64-bit integer, or [_f64] for [AsmTokenType.kF64].
  int _u64 = 0;
  double _f64 = 0.0;

  static final Uint8List _empty = Uint8List(0);

  AsmToken();

  /// `is()`: whether the token is exactly the characters [chars].
  bool isChars(String chars) {
    if (_size != chars.length) return false;
    for (var i = 0; i < _size; i++) {
      if (_input[_data + i] != chars.codeUnitAt(i)) return false;
    }
    return true;
  }

  AsmTokenType get type => _type;

  /// The input the token refers to (upstream `data()` points into it).
  Uint8List get input => _input;

  /// Offset of the token in [input] (`data()`).
  int get data => _data;
  int get size => _size;

  /// `data_at()`.
  int dataAt(int index) {
    assert(index < _size);
    return _input[_data + index];
  }

  /// The text of the token.
  String get text => String.fromCharCodes(_input, _data, _data + _size);

  /// `f64_value()`.
  double get f64Value => _f64;

  /// `i64_value()`: the value as a signed 64-bit integer.
  int get i64Value => _u64;

  /// `u64_value()`: the value as an unsigned 64-bit integer (Dart integers
  /// are signed; values above 2^63 - 1 are negative).
  int get u64Value => _u64;

  /// `value_bytes()`: the 8 bytes of the value (little endian, as upstream
  /// reads the union on x86 and AArch64 hosts).
  Uint8List get valueBytes =>
      (ByteData(8)..setUint64(0, _u64, Endian.little)).buffer.asUint8List();

  /// `reset()`.
  void reset() {
    _type = AsmTokenType.kEnd;
    _input = _empty;
    _data = 0;
    _size = 0;
    _u64 = 0;
  }

  /// `set_data()` with the token range [data, end) of [input].
  AsmTokenType setData(AsmTokenType type, Uint8List input, int data, int end) {
    _input = input;
    _data = data;
    _size = end - data;
    _type = type;
    return type;
  }
}

/// `ParseFlags`.
abstract final class ParseFlags {
  /// No flags.
  static const int kNone = 0;

  /// Don't attempt to parse number (always parse symbol).
  static const int kParseSymbol = 0x00000001;

  /// Consider dashes as text in a parsed symbol.
  static const int kIncludeDashes = 0x00000002;
}

// Flags used during tokenization (`StateFlags`).

/// Parsed '.' prefix.
const int _kStateDotPrefix = 0x10000000;

/// Parsed '$' prefix.
const int _kStateDollarPrefix = 0x20000000;

/// Parsed number prefix [0b|0x].
const int _kStateNumberPrefix = 0x40000000;

/// Parsed number suffix [b|o|q|h].
const int _kStateNumberSuffix = 0x80000000;

// `CharKind`: digit [0-9], HEX [A-F] and the remaining ASCII [G-Z] are 0..35.
const int _kChar0x9 = 9;
const int _kChar0xB = 11;
const int _kChar0xF = 15;
const int _kCharAxH = 17;
const int _kCharAxO = 24;
const int _kCharAxQ = 26;
const int _kCharAxX = 33;

/// Underscore.
const int _kCharUnd = 36;

/// Dot.
const int _kCharDot = 37;

/// Special characters that can be considered a symbol [$@_].
const int _kCharSym = 38;

/// Dollar sign.
const int _kCharUsd = 39;

/// Dash.
const int _kCharDsh = 40;

/// Punctuation.
const int _kCharPcn = 41;

/// Space.
const int _kCharSpc = 42;

/// Extended ASCII character (0x80 and above), acts as non-recognized.
const int _kCharExt = 43;

/// Invalid (non-recognized) character.
const int _kCharInv = 44;

/// `CharMap`.
final Uint8List _charMap = () {
  const inv = _kCharInv, spc = _kCharSpc, pcn = _kCharPcn;
  final m = Uint8List(256)..fillRange(0, 256, inv);
  // Spaces 0x9-0xD.
  for (var c = 0x09; c <= 0x0D; c++) {
    m[c] = spc;
  }
  m[0x20] = spc;
  // Punctuation of 032-127 (` !"#$%&'()*+,-./:;<=>?@[\]^_`{|}~`).
  for (final c in '!"#%&\'()*+,/:;<=>?[\\]^`{|}~'.codeUnits) {
    m[c] = pcn;
  }
  m[0x24] = _kCharUsd; // '$'
  m[0x2D] = _kCharDsh; // '-'
  m[0x2E] = _kCharDot; // '.'
  m[0x40] = _kCharSym; // '@'
  m[0x5F] = _kCharUnd; // '_'
  for (var i = 0; i < 10; i++) {
    m[0x30 + i] = i;
  }
  for (var i = 0; i < 26; i++) {
    m[0x41 + i] = 10 + i;
    m[0x61 + i] = 10 + i;
  }
  m[0x7F] = inv;
  for (var c = 0x80; c < 0x100; c++) {
    m[c] = _kCharExt;
  }
  return m;
}();

/// `AsmTokenizer`.
final class AsmTokenizer {
  Uint8List _input = Uint8List(0);
  int _end = 0;
  int _cur = 0;

  // ignore: unused_field
  final StrToD _stodctx = StrToD();

  /// Creates a tokenizer.
  AsmTokenizer();

  /// The input (`_input`).
  Uint8List get input => _input;

  /// The end of the input (`_end`, an offset).
  int get end => _end;

  /// The current position (`_cur`, an offset).
  int get cur => _cur;

  /// Puts a token back to the tokenizer so that [next] would parse it again
  /// (`put_back()`).
  void putBack(AsmToken token) {
    _cur = token.data;
  }

  /// Sets the input of the tokenizer to [size] bytes of [input] (all of it
  /// by default); the tokenizer never goes beyond them (`set_input()`).
  void setInput(Uint8List input, [int? size]) {
    _input = input;
    _end = size ?? input.length;
    _cur = 0;
  }

  /// Parses a next [token] and advances (`next()`).
  AsmTokenType next(AsmToken token, [int parseFlags = ParseFlags.kNone]) {
    final input = _input;
    var cur = _cur;
    final end = _end;

    // Skip spaces.
    var start = cur;
    if (cur == end) {
      return token.setData(AsmTokenType.kEnd, input, start, cur);
    }

    var c = input[cur];
    var m = _charMap[c];
    var stateFlags = 0;
    var isComment = false;

    // Skip Whitespaces
    // ----------------

    if (m == _kCharSpc) {
      do {
        cur++;
        if (c == 0x0A) return _nl(token, start, cur);

        if (cur == end) return _endToken(token, start, cur);

        c = input[cur];
        m = _charMap[c];
      } while (m == _kCharSpc);
    }

    // Skip Comment
    // ------------

    if (c == 0x3B) isComment = true; // ';'

    if (c == 0x2F && end - cur >= 2 && input[cur + 1] == 0x2F) {
      isComment = true; // '//'
    }

    if (isComment) {
      for (;;) {
        if (++cur == end) return _endToken(token, start, cur);
        c = input[cur];
        if (c == 0x0A) return _nl(token, start, cur);
      }
    }

    // The beginning of the token.
    start = cur;

    // Parse Prefixes
    // --------------

    if (c == 0x24) {
      // '$'
      if (++cur == end) {
        _cur = cur;
        return token.setData(AsmTokenType.kSym, input, start, cur);
      }

      stateFlags |= _kStateDollarPrefix;
      c = input[cur];
      m = _charMap[c];
    } else if (c == 0x2E) {
      // '.'
      if (++cur == end) {
        _cur = cur;
        return token.setData(AsmTokenType.kInvalid, input, start, cur);
      }

      stateFlags |= _kStateDotPrefix;
      c = input[cur];
      m = _charMap[c];
    }

    // Parse Number
    // ------------

    // Only parse numbers if we are not forced to always parse numbers as
    // symbols.
    if ((parseFlags & ParseFlags.kParseSymbol) == 0 &&
        (stateFlags & _kStateDotPrefix) == 0) {
      // The number either starts with [0..9], which could contain an
      // optional [0x|0b] prefixes, or $[0-9], which is a hexadecimal prefix
      // as well.
      if (m <= _kChar0x9) {
        var val = m;
        var base = 10;
        var shift = 0;

        if (++cur == end) {
          _cur = cur;
          token._u64 = val;
          return token.setData(AsmTokenType.kU64, input, start, cur);
        }

        // Parse a binary or hexadecimal number prefixed by [$|0x|0b].
        c = input[cur];
        m = _charMap[c];

        var parseDigits = false;
        if (val == 0 || (stateFlags & _kStateDollarPrefix) != 0) {
          if ((stateFlags & _kStateDollarPrefix) != 0) {
            // Hexadecimal number.
            base = 16;
            shift = 4;
            stateFlags |= _kStateNumberPrefix;
          } else {
            // Parse 'b' or 'x'.
            if (m == _kChar0xB || m == _kCharAxX) {
              base = 16;
              shift = 4;
              stateFlags |= _kStateNumberPrefix;

              if (m == _kChar0xB) {
                base = 2;
                shift = 1;
              }

              // There must be at least one valid digit.
              if (++cur == end) return _invalid(token, start, cur);

              c = input[cur];
              m = _charMap[c];
            } else {
              // Octal number if there is no prefix.
              base = 8;
              shift = 3;
              parseDigits = true;
            }

            if (!parseDigits && m >= base) return _invalid(token, start, cur);
          }

          if (!parseDigits) {
            while (m < base) {
              val = (val << shift) | m;
              if (++cur == end) break;

              c = input[cur];
              m = _charMap[c];
            }

            if (cur != end && m <= _kCharUnd) {
              return _invalid(token, start, cur);
            }

            _cur = cur;
            token._u64 = val;
            return token.setData(AsmTokenType.kU64, input, start, cur);
          }
        }

        // Parse a decimal number or prepare for parsing a
        // binary/octal/hexadecimal number if a suffix follows. Since we parse
        // suffix at the end we perform decimal parsing now.
        // ParseDigits:
        {
          var highestDigit = val;

          for (;;) {
            c -= 0x30;
            if (c >= 0 && c < 10) {
              val = val * 10 + c;
              if (c > highestDigit) highestDigit = c;

              if (++cur == end) break;
              c = input[cur];
              continue;
            }
            m = _charMap[c + 0x30];

            if (m <= _kChar0xF) {
              var parseHex = true;

              // Parse an optional 'b' suffix (otherwise it's a hexadecimal
              // number).
              if (m == 0xB && highestDigit <= 1) {
                parseHex = false;
                if (++cur != end) {
                  c = input[cur];
                  m = _charMap[c];
                  if (m <= _kChar0xF) parseHex = true;
                }

                if (!parseHex) {
                  base = 2;
                  shift = 1;
                  stateFlags |= _kStateNumberSuffix;
                }
              }

              if (parseHex) {
                // ParseHex:
                highestDigit = 0xF;

                while (++cur != end) {
                  c = input[cur];
                  m = _charMap[c];
                  if (m > _kChar0xF) break;
                }
              }
            }
            break;
          }

          if (cur != end && m <= _kCharUnd) {
            // Parse optional [h|o|q] suffixes.
            if (m == _kCharAxH) {
              base = 16;
              shift = 4;

              cur++;
              stateFlags |= _kStateNumberSuffix;
            } else if (m == _kCharAxO || m == _kCharAxQ) {
              base = 8;
              shift = 3;

              cur++;
              stateFlags |= _kStateNumberSuffix;
            } else {
              return _invalid(token, start, cur);
            }

            if (cur != end) {
              c = input[cur];
              m = _charMap[c];

              if (m <= _kCharUnd) return _invalid(token, start, cur);
            }
          }

          if (highestDigit >= base) return _invalid(token, start, cur);

          if (base != 10) {
            var altCur = start;
            final altEnd =
                cur - ((stateFlags & _kStateNumberSuffix) != 0 ? 1 : 0);

            val = 0;
            while (altCur != altEnd) {
              val <<= shift;
              val += _charMap[input[altCur++]];
            }
          }
        }

        _cur = cur;
        token._u64 = val;
        return token.setData(AsmTokenType.kU64, input, start, cur);
      }
    }

    // Parse Symbol
    // ------------

    // Parse '??xxx' as used by Windows ABI for mangled C++ symbols.
    if (c == 0x3F &&
        end - cur > 2 &&
        input[cur + 1] == 0x3F &&
        _charMap[input[cur + 2]] <= _kCharUsd) {
      m = _kCharUsd;
      cur += 2;
    }

    if (m <= _kCharUsd) {
      final mSymMax =
          (parseFlags & ParseFlags.kIncludeDashes) != 0 ? _kCharDsh : _kCharUsd;

      while (++cur != end) {
        c = input[cur];
        m = _charMap[c];

        if (m <= mSymMax) continue;

        break;
      }

      _cur = cur;
      return token.setData(AsmTokenType.kSym, input, start, cur);
    }

    // Parse Punctuation
    // -----------------

    if (m <= _kCharPcn) {
      final type = switch (c) {
        0x7B => AsmTokenType.kLCurl, // '{'
        0x7D => AsmTokenType.kRCurl, // '}'
        0x5B => AsmTokenType.kLBracket, // '['
        0x5D => AsmTokenType.kRBracket, // ']'
        0x28 => AsmTokenType.kLParen, // '('
        0x29 => AsmTokenType.kRParen, // ')'
        0x2B => AsmTokenType.kAdd, // '+'
        0x2D => AsmTokenType.kSub, // '-'
        0x2A => AsmTokenType.kMul, // '*'
        0x2F => AsmTokenType.kDiv, // '/'
        0x2C => AsmTokenType.kComma, // ','
        0x3A => AsmTokenType.kColon, // ':'
        _ => AsmTokenType.kOther,
      };
      _cur = ++cur;
      return token.setData(type, input, start, cur);
    }

    return _invalid(token, start, cur);
  }

  AsmTokenType _invalid(AsmToken token, int start, int cur) {
    _cur = cur;
    return token.setData(AsmTokenType.kInvalid, _input, start, cur);
  }

  AsmTokenType _nl(AsmToken token, int start, int cur) {
    _cur = cur;
    return token.setData(AsmTokenType.kNL, _input, start, cur);
  }

  AsmTokenType _endToken(AsmToken token, int start, int cur) {
    _cur = cur;
    return token.setData(AsmTokenType.kEnd, _input, start, cur);
  }
}
