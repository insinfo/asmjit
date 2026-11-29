// Port of blend2d/support/hashops_p.h (bl::HashOps).
//
// `Unicode::ascii_to_lower()` (blend2d/unicode/unicode_p.h) is inlined here
// with upstream's definition so that support/ doesn't depend on the unicode
// module.

/// `bl::HashOps`.
abstract final class HashOps {
  static int _asciiToLower(int x) => x >= 0x41 && x <= 0x5A ? (x | 0x20) : x;

  /// `hash_char()`.
  static int hashChar(int hash, int c) => (hash * 65599 + c) & 0xFFFFFFFF;

  /// `hash_charCI()`.
  static int hashCharCI(int hash, int c) =>
      (hash * 65599 + _asciiToLower(c)) & 0xFFFFFFFF;

  /// `hash_string()` over [size] bytes of [data] starting at [offset].
  static int hashString(List<int> data, [int offset = 0, int? size]) {
    final int end = offset + (size ?? data.length - offset);
    int hashCode = 0;
    for (int i = offset; i < end; i++) {
      hashCode = hashChar(hashCode, data[i] & 0xFF);
    }
    return hashCode;
  }

  /// `hash_stringCI()`.
  static int hashStringCI(List<int> data, [int offset = 0, int? size]) {
    final int end = offset + (size ?? data.length - offset);
    int hashCode = 0;
    for (int i = offset; i < end; i++) {
      hashCode = hashCharCI(hashCode, data[i] & 0xFF);
    }
    return hashCode;
  }
}
