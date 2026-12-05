// A small `printf()`-style formatter used by the ports of upstream's
// blend2d-testing programs (test/blend2d/testing/, example/blend2d/,
// benchmark/blend2d/), which print their reports with C format strings.
//
// Supported: `%%`, flags `-` and `0`, a width, a precision (`.N`), the
// length modifiers `l`, `ll`, `z` (ignored) and the conversions `s`, `c`,
// `d`, `i`, `u`, `x`, `X` and `f`. Integers are printed as given (Dart ints
// are 64-bit, callers mask them like the C type would).
library;

/// Formats [args] according to the C format string [fmt].
String sprintf(String fmt, [List<Object?> args = const []]) {
  final StringBuffer out = StringBuffer();
  int argIndex = 0;
  int i = 0;
  final int n = fmt.length;

  Object? nextArg() {
    if (argIndex >= args.length) {
      throw ArgumentError('sprintf: missing argument for "$fmt"');
    }
    return args[argIndex++];
  }

  while (i < n) {
    final String c = fmt[i++];
    if (c != '%') {
      out.write(c);
      continue;
    }
    if (i < n && fmt[i] == '%') {
      out.write('%');
      i++;
      continue;
    }

    bool leftAlign = false;
    bool zeroPad = false;
    while (i < n && (fmt[i] == '-' || fmt[i] == '0')) {
      if (fmt[i] == '-') leftAlign = true;
      if (fmt[i] == '0') zeroPad = true;
      i++;
    }

    int width = 0;
    while (i < n && _isDigit(fmt.codeUnitAt(i))) {
      width = width * 10 + fmt.codeUnitAt(i) - 0x30;
      i++;
    }

    int precision = -1;
    if (i < n && fmt[i] == '.') {
      i++;
      precision = 0;
      while (i < n && _isDigit(fmt.codeUnitAt(i))) {
        precision = precision * 10 + fmt.codeUnitAt(i) - 0x30;
        i++;
      }
    }

    while (i < n && (fmt[i] == 'l' || fmt[i] == 'z' || fmt[i] == 'h')) {
      i++;
    }

    if (i >= n) throw ArgumentError('sprintf: incomplete format "$fmt"');
    final String conv = fmt[i++];

    String s;
    bool numeric = true;
    switch (conv) {
      case 's':
        numeric = false;
        s = '${nextArg()}';
        if (precision >= 0 && s.length > precision) {
          s = s.substring(0, precision);
        }
      case 'c':
        numeric = false;
        final Object? v = nextArg();
        s = v is int ? String.fromCharCode(v) : '$v';
      case 'd':
      case 'i':
      case 'u':
        s = '${nextArg() as int}';
      case 'x':
        s = _hex(nextArg() as int);
      case 'X':
        s = _hex(nextArg() as int).toUpperCase();
      case 'f':
        s = (nextArg() as num)
            .toDouble()
            .toStringAsFixed(precision < 0 ? 6 : precision);
      default:
        throw ArgumentError('sprintf: unsupported conversion %$conv');
    }

    if (s.length < width) {
      if (leftAlign) {
        s = s.padRight(width);
      } else if (zeroPad && numeric) {
        if (s.startsWith('-')) {
          s = '-${s.substring(1).padLeft(width - 1, '0')}';
        } else {
          s = s.padLeft(width, '0');
        }
      } else {
        s = s.padLeft(width);
      }
    }
    out.write(s);
  }

  return out.toString();
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

String _hex(int v) {
  if (v >= 0) return v.toRadixString(16);
  // Negative 64-bit values print as their two's complement (like C).
  return ((v >>> 32) & 0xFFFFFFFF).toRadixString(16) +
      (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
}
