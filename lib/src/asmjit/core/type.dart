/// AsmJit Type System
///
/// Port of asmjit/core/type.h - provides type identifiers for registers,
/// function arguments, and SIMD vectors.

/// Type identifier that provides a minimalist type system for AsmJit.
///
/// Used to describe value types of physical or virtual registers,
/// and for function signature descriptions.
enum TypeId {
  /// Void type.
  void_(0),

  /// Abstract signed integer with native size.
  intPtr(32),

  /// Abstract unsigned integer with native size.
  uintPtr(33),

  /// 8-bit signed integer.
  int8(34),

  /// 8-bit unsigned integer.
  uint8(35),

  /// 16-bit signed integer.
  int16(36),

  /// 16-bit unsigned integer.
  uint16(37),

  /// 32-bit signed integer.
  int32(38),

  /// 32-bit unsigned integer.
  uint32(39),

  /// 64-bit signed integer.
  int64(40),

  /// 64-bit unsigned integer.
  uint64(41),

  /// 32-bit floating point.
  float32(42),

  /// 64-bit floating point.
  float64(43),

  /// 80-bit floating point (x87).
  float80(44),

  /// 8-bit mask register (K).
  mask8(45),

  /// 16-bit mask register (K).
  mask16(46),

  /// 32-bit mask register (K).
  mask32(47),

  /// 64-bit mask register (K).
  mask64(48),

  /// 64-bit MMX register (32-bit usage).
  mmx32(49),

  /// 64-bit MMX register.
  mmx64(50),

  // 32-bit vectors
  /// int8x4 packed.
  int8x4(51),
  uint8x4(52),
  int16x2(53),
  uint16x2(54),
  int32x1(55),
  uint32x1(56),
  float32x1(59),

  // 64-bit vectors
  int8x8(61),
  uint8x8(62),
  int16x4(63),
  uint16x4(64),
  int32x2(65),
  uint32x2(66),
  int64x1(67),
  uint64x1(68),
  float32x2(69),
  float64x1(70),

  // 128-bit vectors (SSE/XMM)
  int8x16(71),
  uint8x16(72),
  int16x8(73),
  uint16x8(74),
  int32x4(75),
  uint32x4(76),
  int64x2(77),
  uint64x2(78),
  float32x4(79),
  float64x2(80),

  // 256-bit vectors (AVX/YMM)
  int8x32(81),
  uint8x32(82),
  int16x16(83),
  uint16x16(84),
  int32x8(85),
  uint32x8(86),
  int64x4(87),
  uint64x4(88),
  float32x8(89),
  float64x4(90),

  // 512-bit vectors (AVX-512/ZMM)
  int8x64(91),
  uint8x64(92),
  int16x32(93),
  uint16x32(94),
  int32x16(95),
  uint32x16(96),
  int64x8(97),
  uint64x8(98),
  float32x16(99),
  float64x8(100);

  /// Numeric value of the type id.
  final int value;

  const TypeId(this.value);

  // Range constants
  static const int _baseStart = 32;
  static const int _baseEnd = 44;
  static const int _intStart = 32;
  static const int _intEnd = 41;
  static const int _floatStart = 42;
  static const int _floatEnd = 44;
  static const int _maskStart = 45;
  static const int _maskEnd = 48;
  static const int _mmxStart = 49;
  static const int _mmxEnd = 50;
  static const int _vec32Start = 51;
  static const int _vec32End = 60;
  static const int _vec64Start = 61;
  static const int _vec64End = 70;
  static const int _vec128Start = 71;
  static const int _vec128End = 80;
  static const int _vec256Start = 81;
  static const int _vec256End = 90;
  static const int _vec512Start = 91;
  static const int _vec512End = 100;
}

/// Type utilities for TypeId.
extension TypeUtils on TypeId {
  /// Size in bytes of the type (`TypeUtils::size_of()`, the
  /// `SizeOfTypeId` table of type.cpp): 0 for void and the abstract
  /// intPtr/uintPtr.
  int get sizeInBytes => _sizeOfValue(value);

  /// Check if this is void.
  bool get isVoid => this == TypeId.void_;

  /// Check if this is a valid non-void type.
  bool get isValid => value >= TypeId._intStart && value <= TypeId._vec512End;

  /// Check if this is a scalar type (not vector).
  bool get isScalar => value >= TypeId._baseStart && value <= TypeId._baseEnd;

  /// Check if this is abstract (intPtr/uintPtr).
  bool get isAbstract => this == TypeId.intPtr || this == TypeId.uintPtr;

  /// Check if this is any integer type.
  bool get isInt => value >= TypeId._intStart && value <= TypeId._intEnd;

  /// Check if this is any float type.
  bool get isFloat => value >= TypeId._floatStart && value <= TypeId._floatEnd;

  /// Check if this is a mask register type.
  bool get isMask => value >= TypeId._maskStart && value <= TypeId._maskEnd;

  /// Check if this is an MMX type.
  bool get isMmx => value >= TypeId._mmxStart && value <= TypeId._mmxEnd;

  /// Check if this is any vector type.
  bool get isVec => value >= TypeId._vec32Start && value <= TypeId._vec512End;

  /// Check if this is a 32-bit vector.
  bool get isVec32 => value >= TypeId._vec32Start && value <= TypeId._vec32End;

  /// Check if this is a 64-bit vector.
  bool get isVec64 => value >= TypeId._vec64Start && value <= TypeId._vec64End;

  /// Check if this is a 128-bit vector (XMM).
  bool get isVec128 =>
      value >= TypeId._vec128Start && value <= TypeId._vec128End;

  /// Check if this is a 256-bit vector (YMM).
  bool get isVec256 =>
      value >= TypeId._vec256Start && value <= TypeId._vec256End;

  /// Check if this is a 512-bit vector (ZMM).
  bool get isVec512 =>
      value >= TypeId._vec512Start && value <= TypeId._vec512End;

  /// Check if this is a signed integer.
  bool get isSigned {
    return this == TypeId.int8 ||
        this == TypeId.int16 ||
        this == TypeId.int32 ||
        this == TypeId.int64 ||
        this == TypeId.intPtr;
  }

  /// Check if this is an unsigned integer.
  bool get isUnsigned {
    return this == TypeId.uint8 ||
        this == TypeId.uint16 ||
        this == TypeId.uint32 ||
        this == TypeId.uint64 ||
        this == TypeId.uintPtr;
  }

  /// The scalar type of the type (`TypeUtils::scalar_of()`, the
  /// `ScalarOfTypeId` table of type.cpp): scalars are their own, masks and
  /// MMX are unsigned integers of their size, vectors their element type.
  TypeId get scalarType => _typeIdByValue[_scalarOfValue(value)]!;

  /// `TypeUtils::scalar_to_vector()`: the vector type of [vecStartId]'s
  /// size (`int8x16`...) whose element is this scalar type.
  TypeId scalarToVector(TypeId vecStartId) =>
      _typeIdByValue[vecStartId.value + value - TypeId.int8.value] ??
      TypeId.void_;

  /// `TypeUtils::deabstract_delta_of_size()`.
  static int deabstractDeltaOfSize(int registerSize) => registerSize >= 8
      ? TypeId.int64.value - TypeId.intPtr.value
      : TypeId.int32.value - TypeId.intPtr.value;

  /// Deabstract this type to a concrete type based on register size
  /// (`TypeUtils::deabstract()` with `deabstract_delta_of_size()`).
  TypeId deabstract(int registerSizeBytes) {
    if (!isAbstract) return this;
    if (registerSizeBytes >= 8) {
      return this == TypeId.intPtr ? TypeId.int64 : TypeId.uint64;
    } else {
      return this == TypeId.intPtr ? TypeId.int32 : TypeId.uint32;
    }
  }
}

/// The [TypeId] of each value.
final Map<int, TypeId> _typeIdByValue = {
  for (final id in TypeId.values) id.value: id
};

bool _between(int v, int a, int b) => v >= a && v <= b;

/// `ScalarOfTypeId<Index>::kTypeId`.
int _scalarOfValue(int v) {
  if (_between(v, TypeId._baseStart, TypeId._baseEnd)) return v;
  if (v == TypeId.mask8.value) return TypeId.uint8.value;
  if (v == TypeId.mask16.value) return TypeId.uint16.value;
  if (v == TypeId.mask32.value) return TypeId.uint32.value;
  if (v == TypeId.mask64.value) return TypeId.uint64.value;
  if (v == TypeId.mmx32.value) return TypeId.uint32.value;
  if (v == TypeId.mmx64.value) return TypeId.uint64.value;
  for (final start in const [
    TypeId._vec32Start,
    TypeId._vec64Start,
    TypeId._vec128Start,
    TypeId._vec256Start,
    TypeId._vec512Start
  ]) {
    if (_between(v, start, start + 9)) {
      return (v - start + TypeId.int8.value) & 0xFF;
    }
  }
  return TypeId.void_.value;
}

/// `SizeOfTypeId<Index>::kTypeSize`.
int _sizeOfValue(int v) {
  if (_between(v, TypeId.int8.value, TypeId.uint8.value)) return 1;
  if (_between(v, TypeId.int16.value, TypeId.uint16.value)) return 2;
  if (_between(v, TypeId.int32.value, TypeId.uint32.value)) return 4;
  if (_between(v, TypeId.int64.value, TypeId.uint64.value)) return 8;
  if (v == TypeId.float32.value) return 4;
  if (v == TypeId.float64.value) return 8;
  if (v == TypeId.float80.value) return 10;
  if (v == TypeId.mask8.value) return 1;
  if (v == TypeId.mask16.value) return 2;
  if (v == TypeId.mask32.value) return 4;
  if (v == TypeId.mask64.value) return 8;
  if (v == TypeId.mmx32.value) return 4;
  if (v == TypeId.mmx64.value) return 8;
  if (_between(v, TypeId._vec32Start, TypeId._vec32End)) return 4;
  if (_between(v, TypeId._vec64Start, TypeId._vec64End)) return 8;
  if (_between(v, TypeId._vec128Start, TypeId._vec128End)) return 16;
  if (_between(v, TypeId._vec256Start, TypeId._vec256End)) return 32;
  if (_between(v, TypeId._vec512Start, TypeId._vec512End)) return 64;
  return 0;
}

/// Helper to get TypeId from Dart runtime types.
TypeId typeIdFromDart<T>() {
  if (T == int) return TypeId.int64;
  if (T == double) return TypeId.float64;
  if (T == bool) return TypeId.uint8;
  return TypeId.void_;
}

/// Helper to get the element count in a vector type.
int vectorElementCount(TypeId typeId) {
  if (!typeId.isVec) return 1;
  final size = typeId.sizeInBytes;
  final scalar = typeId.scalarType;
  final scalarSize = scalar.sizeInBytes;
  if (scalarSize == 0) return 0;
  return size ~/ scalarSize;
}
