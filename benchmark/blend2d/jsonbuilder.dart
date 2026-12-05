// Port of blend2d-testing/commons/jsonbuilder.{h,cpp} (blbench::JSONBuilder).
library;

import '../../test/blend2d/testing/printf.dart';

/// `JSONBuilder` writing into a [StringBuffer] (upstream's `BLString*`).
final class JSONBuilder {
  static const int kTokenNone = 0;
  static const int kTokenValue = 1;

  final StringBuffer _dst;
  int _last = kTokenNone;
  int _level = 0;

  /// Index of the last '\n' written (`align_to()` looks it up).
  int _lastNl = -1;

  JSONBuilder(this._dst);

  void _append(String s) {
    final int nl = s.lastIndexOf('\n');
    if (nl >= 0) _lastNl = _dst.length + nl;
    _dst.write(s);
  }

  void _appendN(String c, int n) {
    if (n > 0) _append(c * n);
  }

  JSONBuilder openArray() {
    if (_last == kTokenValue) _append(',');

    _append('[');
    _last = kTokenNone;
    _level++;

    return this;
  }

  JSONBuilder closeArray([bool nl = false]) {
    _level--;
    if (nl) {
      _append('\n');
      _appendN(' ', _level * 2);
    }

    _append(']');
    _last = kTokenValue;

    return this;
  }

  JSONBuilder openObject() {
    if (_last == kTokenValue) _append(',');

    _append('{');
    _last = kTokenNone;
    _level++;

    return this;
  }

  JSONBuilder closeObject([bool nl = false]) {
    _level--;
    if (nl) {
      _append('\n');
      _appendN(' ', _level * 2);
    }

    _append('}');
    _last = kTokenValue;
    return this;
  }

  JSONBuilder comma() {
    if (_last == kTokenValue) _append(',');
    _last = kTokenNone;

    return this;
  }

  JSONBuilder addKey(String str) {
    addString(str);

    _append(':');
    _last = kTokenNone;

    return this;
  }

  JSONBuilder addBool(bool b) {
    if (_last == kTokenValue) _append(',');

    _append(b ? 'true' : 'false');
    _last = kTokenValue;

    return this;
  }

  JSONBuilder addInt(int n) {
    if (_last == kTokenValue) _append(',');

    _append('$n');
    _last = kTokenValue;

    return this;
  }

  JSONBuilder addUInt(int n) => addInt(n);

  JSONBuilder addDoublef(String fmt, double d) {
    if (_last == kTokenValue) _append(',');

    _append(sprintf(fmt, [d]));
    _last = kTokenValue;

    return this;
  }

  JSONBuilder addString(String str) {
    if (_last == kTokenValue) _append(',');

    _append('"$str"');
    _last = kTokenValue;

    return this;
  }

  JSONBuilder addStringf(String fmt, List<Object?> args) {
    if (_last == kTokenValue) _append(',');

    _append('"');
    _append(sprintf(fmt, args));
    _append('"');
    _last = kTokenValue;

    return this;
  }

  JSONBuilder addStringNoQuotes(String str) {
    if (_last == kTokenValue) _append(',');

    _append(str);
    _last = kTokenValue;

    return this;
  }

  JSONBuilder alignTo(int n) {
    // Upstream counts from the last '\n' (included) or from the start.
    final int i = _lastNl < 0 ? 0 : _lastNl;
    final int cur = _dst.length - i;
    if (cur < n) _appendN(' ', n - cur);

    return this;
  }

  JSONBuilder beforeRecord() {
    if (_last == kTokenValue) _append(',');

    _append('\n');
    _appendN(' ', _level * 2);
    _last = kTokenNone;

    return this;
  }

  JSONBuilder nl() {
    _append('\n');
    return this;
  }

  JSONBuilder indent() {
    _appendN(' ', _level);
    return this;
  }
}
