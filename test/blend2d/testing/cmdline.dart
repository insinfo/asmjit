// Port of blend2d-testing/commons/cmdline.h (CmdLine).
//
// Like C's argv, the argument list starts with the program name: the Dart
// entry points build it with [CmdLine.fromMain].
library;

final class CmdLine {
  final List<String> _argv;

  CmdLine(this._argv);

  /// `CmdLine(argc, argv)` from a Dart `main()` (which gets no program name).
  CmdLine.fromMain(String programName, List<String> args)
      : _argv = [programName, ...args];

  int get count => _argv.length;
  List<String> get args => _argv;

  int findArg(String key) {
    for (int i = 1; i < _argv.length; i++) {
      if (key == _argv[i]) return i;
    }
    return -1;
  }

  bool hasArg(String key) => findArg(key) > 0;

  String? valueOf(String key, String? defaultValue) {
    final int keySize = key.length;
    for (int i = 1; i < _argv.length; i++) {
      final String val = _argv[i];
      if (val.length >= keySize + 1 &&
          val[keySize] == '=' &&
          val.startsWith(key)) {
        return val.substring(keySize + 1);
      }
    }
    return defaultValue;
  }

  int valueAsInt(String key, int defaultValue) {
    final String? val = valueOf(key, null);
    if (val == null || val.isEmpty) return defaultValue;
    return atoi(val);
  }

  int valueAsUInt(String key, int defaultValue) {
    final String? val = valueOf(key, null);
    if (val == null || val.isEmpty) return defaultValue;
    final int v = atoi(val);
    if (v < 0) {
      return defaultValue;
    } else {
      return v;
    }
  }
}

/// C's `atoi()` (leading white space, an optional sign and decimal digits;
/// 0 when there are none). The result is truncated to a 32-bit `int`.
int atoi(String s) {
  int i = 0;
  while (i < s.length && ' \t\n\v\f\r'.contains(s[i])) {
    i++;
  }
  bool negative = false;
  if (i < s.length && (s[i] == '+' || s[i] == '-')) {
    negative = s[i] == '-';
    i++;
  }
  int v = 0;
  while (i < s.length) {
    final int c = s.codeUnitAt(i);
    if (c < 0x30 || c > 0x39) break;
    v = (v * 10 + (c - 0x30)) & 0xFFFFFFFF;
    i++;
  }
  if (negative) v = -v;
  return v.toSigned(32);
}
