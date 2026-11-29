/// Parser utilities.
///
/// Port of `asmtk::ParserUtils` (asmtk/parserutils.h).
library;

/// `Support::ascii_to_lower()`: lowercases an ASCII letter.
int asciiToLower(int c) => c ^ ((c >= 0x41 && c <= 0x5A) ? 0x20 : 0);

/// `ParserUtils::WordParser`: up to 8 characters packed into a 64-bit value
/// (the first character in the lowest byte), compared to a pattern.
final class WordParser {
  int _value = 0;

  WordParser();

  /// `reset()`.
  void reset() => _value = 0;

  /// `add_char()`: adds the character `input[offset + i]` at index [i].
  void addChar(List<int> input, int offset, int i) {
    _value |= (input[offset + i] & 0xFF) << (i * 8);
  }

  /// `add_lowercased_char()`: adds the lowercased character
  /// `input[offset + i]` at index [i].
  void addLowercasedChar(List<int> input, int offset, int i) {
    _value |= asciiToLower(input[offset + i] & 0xFF) << (i * 8);
  }

  static int _pattern(String chars) {
    var p = 0;
    for (var i = 0; i < chars.length; i++) {
      p |= (chars.codeUnitAt(i) & 0xFF) << (i * 8);
    }
    return p;
  }

  /// `test()`: with up to 4 characters only the low 32 bits of the value are
  /// compared, with 5 to 8 characters the whole value.
  bool test(String chars) {
    assert(chars.isNotEmpty && chars.length <= 8);
    final pattern = _pattern(chars);
    if (chars.length <= 4) {
      return (_value & 0xFFFFFFFF) == pattern;
    }
    return _value == pattern;
  }
}
