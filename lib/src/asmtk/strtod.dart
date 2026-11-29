/// Locale independent string to double conversion.
///
/// Port of `asmtk::StrToD` (asmtk/strtod.h), which wraps `strtod_l()` with
/// the "C" locale. Upstream's tokenizer owns one but never calls it (it
/// never produces `AsmTokenType::kF64`); the port parses the "C" locale
/// syntax of `strtod()` with [double.parse].
library;

/// `StrToD`.
final class StrToD {
  // Leading white-space, optional sign and a decimal or hexadecimal
  // floating-point number, an infinity or a NaN (the C locale syntax).
  static final RegExp _syntax = RegExp(r'^[ \t\n\v\f\r]*([+-]?)'
      r'(0[xX](?:[0-9a-fA-F]+\.?[0-9a-fA-F]*|\.[0-9a-fA-F]+)(?:[pP][+-]?[0-9]+)?'
      r'|(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?'
      r'|[iI][nN][fF](?:[iI][nN][iI][tT][yY])?'
      r'|[nN][aA][nN])');

  StrToD();

  /// `isOk()`: the "C" locale is always available.
  bool get isOk => true;

  /// `conv()`: converts the number at the start of [s] and returns it with
  /// the index of the first character after it (0 and 0 if [s] does not
  /// start with a number, as `strtod()` sets `*end` to `s`).
  (double, int) conv(String s) {
    final m = _syntax.firstMatch(s);
    if (m == null) return (0.0, 0);

    final negative = m.group(1) == '-';
    final body = m.group(2)!;
    final lower = body.toLowerCase();
    double value;

    if (lower.startsWith('inf')) {
      value = double.infinity;
    } else if (lower == 'nan') {
      value = double.nan;
    } else if (lower.startsWith('0x')) {
      value = _parseHex(lower.substring(2));
    } else {
      value = double.parse(body);
    }

    return (negative ? -value : value, m.end);
  }

  static double _parseHex(String s) {
    var exp = 0;
    final p = s.indexOf('p');
    if (p >= 0) {
      exp = int.parse(s.substring(p + 1));
      s = s.substring(0, p);
    }
    final dot = s.indexOf('.');
    final digits = dot < 0 ? s : s.replaceFirst('.', '');
    if (dot >= 0) exp -= 4 * (s.length - dot - 1);
    var value = 0.0;
    for (final c in digits.codeUnits) {
      value = value * 16 + int.parse(String.fromCharCode(c), radix: 16);
    }
    return value * _pow2(exp);
  }

  static double _pow2(int e) {
    var r = 1.0;
    final b = e < 0 ? 0.5 : 2.0;
    for (var i = 0; i < e.abs(); i++) {
      r *= b;
    }
    return r;
  }
}
