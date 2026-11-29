// Port of blend2d/core/rgba.h and rgba_p.h.
//
// The structs are mutable Dart classes with value equality. `BLRgba`
// components are 32-bit floats upstream: the port stores doubles that are
// always rounded to float ([Math.f32]) and performs each float operation of
// upstream with float rounding, so the results are bit-identical.

import '../support/math.dart';

/// `BLRgba32` - 32-bit RGBA color (8-bit per component) in `0xAARRGGBB`.
final class BLRgba32 {
  /// Packed 32-bit RGBA value.
  int value;

  /// `BLRgba32(uint32_t rgba32)`.
  BLRgba32([int rgba32 = 0]) : value = rgba32 & 0xFFFFFFFF;

  /// `BLRgba32(r, g, b, a)`.
  BLRgba32.fromComponents(int r, int g, int b, [int a = 0xFF])
      : value = ((r << 16) | (g << 8) | b | (a << 24)) & 0xFFFFFFFF;

  /// `BLRgba32(const BLRgba64&)`.
  BLRgba32.fromRgba64(BLRgba64 rgba64) : value = 0 {
    resetRgba64(rgba64);
  }

  /// `explicit operator bool()`.
  bool get isNonZero => value != 0;

  int get r => (value >> 16) & 0xFF;
  int get g => (value >> 8) & 0xFF;
  int get b => value & 0xFF;
  int get a => value >>> 24;

  set r(int r) => value = (value & 0xFF00FFFF) | (r << 16);
  set g(int g) => value = (value & 0xFFFF00FF) | (g << 8);
  set b(int b) => value = (value & 0xFFFFFF00) | b;
  set a(int a) => value = ((value & 0x00FFFFFF) | (a << 24)) & 0xFFFFFFFF;

  void reset([int rgba32 = 0]) => value = rgba32 & 0xFFFFFFFF;

  void resetComponents(int r, int g, int b, [int a = 0xFF]) =>
      value = ((r << 16) | (g << 8) | b | (a << 24)) & 0xFFFFFFFF;

  void resetRgba32(BLRgba32 rgba32) => value = rgba32.value;

  /// `reset(const BLRgba64&)`.
  void resetRgba64(BLRgba64 rgba64) => resetComponents(
      (rgba64.value >>> 40) & 0xFF,
      (rgba64.value >>> 24) & 0xFF,
      (rgba64.value >>> 8) & 0xFF,
      rgba64.value >>> 56);

  bool equals(BLRgba32 other) => value == other.value;

  bool get isOpaque => value >= 0xFF000000;
  bool get isTransparent => value <= 0x00FFFFFF;

  BLRgba32 clone() => BLRgba32(value);

  @override
  bool operator ==(Object other) => other is BLRgba32 && value == other.value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() =>
      'BLRgba32(0x${value.toRadixString(16).padLeft(8, '0').toUpperCase()})';
}

/// `BLRgba64` - 64-bit RGBA color (16-bit per component) in
/// `0xAAAARRRRGGGGBBBB`.
final class BLRgba64 {
  /// Packed 64-bit RGBA value (two's complement Dart int).
  int value;

  BLRgba64([this.value = 0]);

  /// `BLRgba64(r, g, b, a)`.
  BLRgba64.fromComponents(int r, int g, int b, [int a = 0xFFFF])
      : value = (a << 48) | (r << 32) | (g << 16) | b;

  /// `BLRgba64(const BLRgba32&)`.
  BLRgba64.fromRgba32(BLRgba32 rgba32)
      : value = ((rgba32.r << 32) |
                (rgba32.g << 16) |
                rgba32.b |
                (rgba32.a << 48)) *
            0x0101;

  bool get isNonZero => value != 0;

  int get r => (value >>> 32) & 0xFFFF;
  int get g => (value >>> 16) & 0xFFFF;
  int get b => value & 0xFFFF;
  int get a => value >>> 48;

  set r(int r) => value = (value & 0xFFFF0000FFFFFFFF) | (r << 32);
  set g(int g) => value = (value & 0xFFFFFFFF0000FFFF) | (g << 16);
  set b(int b) => value = (value & 0xFFFFFFFFFFFF0000) | b;
  set a(int a) => value = (value & 0x0000FFFFFFFFFFFF) | (a << 48);

  void reset([int rgba64 = 0]) => value = rgba64;

  void resetComponents(int r, int g, int b, [int a = 0xFFFF]) =>
      value = (r << 32) | (g << 16) | b | (a << 48);

  void resetRgba64(BLRgba64 rgba64) => value = rgba64.value;

  void resetRgba32(BLRgba32 rgba32) => value =
      ((rgba32.r << 32) | (rgba32.g << 16) | rgba32.b | (rgba32.a << 48)) *
          0x0101;

  bool equals(BLRgba64 other) => value == other.value;

  /// `value >= 0xFFFF000000000000u` (unsigned comparison).
  bool get isOpaque => (value >>> 48) == 0xFFFF;

  /// `value <= 0x0000FFFFFFFFFFFFu` (unsigned comparison).
  bool get isTransparent => (value >>> 48) == 0;

  BLRgba64 clone() => BLRgba64(value);

  @override
  bool operator ==(Object other) => other is BLRgba64 && value == other.value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() =>
      'BLRgba64(0x${(value >>> 32).toRadixString(16).padLeft(8, '0').toUpperCase()}'
      '${(value & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0').toUpperCase()})';
}

/// `BLRgba` - 128-bit RGBA color stored as four 32-bit floats.
final class BLRgba {
  double _r;
  double _g;
  double _b;
  double _a;

  /// `BLRgba(r, g, b, a = 1)` (components are rounded to float).
  BLRgba([double r = 0.0, double g = 0.0, double b = 0.0, double a = 1.0])
      : _r = Math.f32(r),
        _g = Math.f32(g),
        _b = Math.f32(b),
        _a = Math.f32(a);

  /// `BLRgba()` - upstream's default constructor leaves the components
  /// uninitialized; the port zeroes them.
  BLRgba.zero()
      : _r = 0.0,
        _g = 0.0,
        _b = 0.0,
        _a = 0.0;

  /// `BLRgba(const BLRgba32&)`.
  BLRgba.fromRgba32(BLRgba32 rgba32)
      : _r = Math.f32(rgba32.r * _k1Div255),
        _g = Math.f32(rgba32.g * _k1Div255),
        _b = Math.f32(rgba32.b * _k1Div255),
        _a = Math.f32(rgba32.a * _k1Div255);

  /// `BLRgba(const BLRgba64&)`.
  BLRgba.fromRgba64(BLRgba64 rgba64)
      : _r = Math.f32(rgba64.r * _k1Div65535),
        _g = Math.f32(rgba64.g * _k1Div65535),
        _b = Math.f32(rgba64.b * _k1Div65535),
        _a = Math.f32(rgba64.a * _k1Div65535);

  /// `1.0f / 255.0f` and `1.0f / 65535.0f` as floats.
  static final double _k1Div255 = Math.f32(1.0 / 255.0);
  static final double _k1Div65535 = Math.f32(1.0 / 65535.0);

  double get r => _r;
  double get g => _g;
  double get b => _b;
  double get a => _a;

  set r(double v) => _r = Math.f32(v);
  set g(double v) => _g = Math.f32(v);
  set b(double v) => _b = Math.f32(v);
  set a(double v) => _a = Math.f32(v);

  /// `explicit operator bool()`.
  bool get isNonZero => !(_r == 0.0 && _g == 0.0 && _b == 0.0 && _a == 0.0);

  /// `reset()` - all components zero.
  void reset() => resetComponents(0.0, 0.0, 0.0, 0.0);

  void resetRgba32(BLRgba32 rgba32) => resetRgba(BLRgba.fromRgba32(rgba32));

  void resetRgba64(BLRgba64 rgba64) => resetRgba(BLRgba.fromRgba64(rgba64));

  void resetRgba(BLRgba other) {
    _r = other._r;
    _g = other._g;
    _b = other._b;
    _a = other._a;
  }

  void resetComponents(double r, double g, double b, [double a = 1.0]) {
    _r = Math.f32(r);
    _g = Math.f32(g);
    _b = Math.f32(b);
    _a = Math.f32(a);
  }

  /// `equals()` - bitwise comparison of the floats (`bl_equals()`).
  bool equals(BLRgba other) =>
      _feq(_r, other._r) &&
      _feq(_g, other._g) &&
      _feq(_b, other._b) &&
      _feq(_a, other._a);

  bool equalsRgba32(BLRgba32 rgba32) => equals(BLRgba.fromRgba32(rgba32));

  bool equalsRgba64(BLRgba64 rgba64) => equals(BLRgba.fromRgba64(rgba64));

  bool equalsComponents(double r, double g, double b, [double a = 1.0]) =>
      _feq(_r, Math.f32(r)) &&
      _feq(_g, Math.f32(g)) &&
      _feq(_b, Math.f32(b)) &&
      _feq(_a, Math.f32(a));

  static bool _feq(double x, double y) =>
      Math.f32ToBits(x) == Math.f32ToBits(y);

  static int _to8(double v) =>
      (Math.f32(Math.f32(blClamp(v, 0.0, 1.0) * 255.0) + 0.5)).toInt();

  static int _to16(double v) =>
      (Math.f32(Math.f32(blClamp(v, 0.0, 1.0) * 65535.0) + 0.5)).toInt();

  /// `to_rgba32()`.
  BLRgba32 toRgba32() =>
      BLRgba32.fromComponents(_to8(_r), _to8(_g), _to8(_b), _to8(_a));

  /// `to_rgba64()`.
  BLRgba64 toRgba64() =>
      BLRgba64.fromComponents(_to16(_r), _to16(_g), _to16(_b), _to16(_a));

  bool get isOpaque => _a >= 1.0;
  bool get isTransparent => _a <= 0.0;

  BLRgba clone() => BLRgba.zero()..resetRgba(this);

  @override
  bool operator ==(Object other) => other is BLRgba && equals(other);

  @override
  int get hashCode => Object.hash(Math.f32ToBits(_r), Math.f32ToBits(_g),
      Math.f32ToBits(_b), Math.f32ToBits(_a));

  @override
  String toString() => 'BLRgba($_r, $_g, $_b, $_a)';
}

/// `bl_min(BLRgba32, BLRgba32)`.
BLRgba32 blMinRgba32(BLRgba32 a, BLRgba32 b) => BLRgba32.fromComponents(
    blMinInt(a.r, b.r),
    blMinInt(a.g, b.g),
    blMinInt(a.b, b.b),
    blMinInt(a.a, b.a));

/// `bl_max(BLRgba32, BLRgba32)`.
BLRgba32 blMaxRgba32(BLRgba32 a, BLRgba32 b) => BLRgba32.fromComponents(
    blMaxInt(a.r, b.r),
    blMaxInt(a.g, b.g),
    blMaxInt(a.b, b.b),
    blMaxInt(a.a, b.a));

/// `bl_min(BLRgba64, BLRgba64)`.
BLRgba64 blMinRgba64(BLRgba64 a, BLRgba64 b) => BLRgba64.fromComponents(
    blMinInt(a.r, b.r),
    blMinInt(a.g, b.g),
    blMinInt(a.b, b.b),
    blMinInt(a.a, b.a));

/// `bl_max(BLRgba64, BLRgba64)`.
BLRgba64 blMaxRgba64(BLRgba64 a, BLRgba64 b) => BLRgba64.fromComponents(
    blMaxInt(a.r, b.r),
    blMaxInt(a.g, b.g),
    blMaxInt(a.b, b.b),
    blMaxInt(a.a, b.a));

/// `bl_min(BLRgba, BLRgba)`.
BLRgba blMinRgba(BLRgba a, BLRgba b) =>
    BLRgba(blMin(a.r, b.r), blMin(a.g, b.g), blMin(a.b, b.b), blMin(a.a, b.a));

/// `bl_max(BLRgba, BLRgba)`.
BLRgba blMaxRgba(BLRgba a, BLRgba b) =>
    BLRgba(blMax(a.r, b.r), blMax(a.g, b.g), blMax(a.b, b.b), blMax(a.a, b.a));

/// `bl::RgbaInternal` (rgba_p.h).
abstract final class RgbaInternal {
  static bool isValid(BLRgba rgba) =>
      !Math.isNaN4(rgba.r, rgba.g, rgba.b, rgba.a);

  static bool isRgba32FullyOpaque(int rgba32) => rgba32 >= 0xFF000000;

  static bool isRgba64FullyOpaque(int rgba64) => (rgba64 >>> 48) == 0xFFFF;

  static int packRgba32(int r, int g, int b, [int a = 0xFF]) =>
      (a << 24) | (r << 16) | (g << 8) | b;

  static int packRgba64(int r, int g, int b, [int a = 0xFFFF]) {
    final int ar = (a << 16) | r;
    final int gb = (g << 16) | b;
    return (ar << 32) | gb;
  }

  static int rgba64FromRgba32(int src) =>
      BLRgba64.fromRgba32(BLRgba32(src)).value;

  static int rgba32FromRgba64(int src) =>
      BLRgba32.fromRgba64(BLRgba64(src)).value;
}
