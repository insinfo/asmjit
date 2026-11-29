/// AsmJit Operand
///
/// Base classes for operands (registers, memory, immediates).
/// Ported from asmjit/core/operand.h

import 'dart:typed_data';

import 'globals.dart';
import 'labels.dart';

import 'reg_type.dart';

const _gpRegTypes = {
  RegType.gp8Lo,
  RegType.gp8Hi,
  RegType.gp16,
  RegType.gp32,
  RegType.gp64,
};

const _vecRegTypes = {
  RegType.vec128,
  RegType.vec256,
  RegType.vec512,
};

/// Base class for all operands.
abstract class Operand {
  const Operand();

  /// Whether this operand is none/invalid.
  bool get isNone => false;

  /// Whether this operand is a register.
  bool get isReg => false;

  /// Whether this operand is a memory operand.
  bool get isMem => false;

  /// Whether this operand is an immediate value.
  bool get isImm => false;

  /// Whether this operand is a label.
  bool get isLabel => false;
}

/// A "none" operand - represents absence of an operand.
class NoneOperand extends Operand {
  const NoneOperand();

  @override
  bool get isNone => true;

  static const instance = NoneOperand();
}

/// Type of an immediate value (`ImmType`).
enum ImmType {
  /// Immediate is integer (`ImmType::kInt`).
  integer,

  /// Immediate is a floating point stored as double-precision
  /// (`ImmType::kDouble`).
  float64,
}

/// Immediate operand (`Imm`).
///
/// As upstream, the value is held as a 64-bit integer: integers as they are
/// and floating point values (`Imm.fromDouble`, upstream `Imm(double)` and
/// `Imm(float)`) as the bit pattern of the double, with [type]
/// [ImmType.float64]. [predicate] is the architecture-specific predicate of
/// the immediate (on ARM the shift operation).
class Imm extends Operand {
  /// The immediate value as a signed 64-bit integer (`value()`), the
  /// internal format of [Imm] (the bit pattern of a double immediate).
  final int value;

  /// Immediate type (`type()`).
  final ImmType type;

  /// Operation predicate of the immediate (`predicate()`).
  final int predicate;

  /// Creates a new integer immediate (`Imm(val, predicate)`).
  const Imm(this.value, {this.predicate = 0}) : type = ImmType.integer;

  const Imm._(this.value, this.type, this.predicate);

  /// Creates a new floating point immediate (`Imm(const double&)` and
  /// `Imm(const float&)`): the value is stored as the bit pattern of a
  /// double.
  factory Imm.fromDouble(double value, {int predicate = 0}) =>
      Imm._(_f64Bits(value), ImmType.float64, predicate);

  static int _f64Bits(double v) =>
      (ByteData(8)..setFloat64(0, v, Endian.little)).getInt64(0, Endian.little);

  static double _bitsF64(int v) =>
      (ByteData(8)..setInt64(0, v, Endian.little)).getFloat64(0, Endian.little);

  @override
  bool get isImm => true;

  /// Whether the immediate is an integer of any size (`is_int()`).
  bool get isInt => type == ImmType.integer;

  /// Whether the immediate is a double precision floating point value
  /// (`is_double()`).
  bool get isDouble => type == ImmType.float64;

  /// Whether the immediate can be casted to 8-bit signed integer
  /// (`is_int8()`).
  bool get isInt8 => isInt && value >= -128 && value <= 127;

  /// Whether the immediate can be casted to 8-bit unsigned integer
  /// (`is_uint8()`).
  bool get isUint8 => isInt && value >= 0 && value <= 0xFF;

  /// Whether the immediate can be casted to 16-bit signed integer
  /// (`is_int16()`).
  bool get isInt16 => isInt && value >= -32768 && value <= 32767;

  /// Whether the immediate can be casted to 16-bit unsigned integer
  /// (`is_uint16()`).
  bool get isUint16 => isInt && value >= 0 && value <= 0xFFFF;

  /// Whether the immediate can be casted to 32-bit signed integer
  /// (`is_int32()`).
  bool get isInt32 => isInt && value >= -0x80000000 && value <= 0x7FFFFFFF;

  /// Whether the immediate can be casted to 32-bit unsigned integer
  /// (`is_uint32()`: the high 32 bits are zero).
  bool get isUint32 => isInt && uintHi32 == 0;

  /// `value_as<int8_t>()`: the low 8 bits as a signed integer.
  int get valueAsInt8 => value.toSigned(8);

  /// `value_as<uint8_t>()`: the low 8 bits.
  int get valueAsUint8 => value & 0xFF;

  /// `value_as<int16_t>()`: the low 16 bits as a signed integer.
  int get valueAsInt16 => value.toSigned(16);

  /// `value_as<uint16_t>()`: the low 16 bits.
  int get valueAsUint16 => value & 0xFFFF;

  /// `value_as<int32_t>()`: the low 32 bits as a signed integer.
  int get valueAsInt32 => value.toSigned(32);

  /// `value_as<uint32_t>()`: the low 32 bits.
  int get valueAsUint32 => value & 0xFFFFFFFF;

  /// `value_as<int64_t>()` (and `value_as<uint64_t>()`, the same 64 bits).
  int get valueAsInt64 => value;

  /// `value_as<double>()`: the value read as the bit pattern of a double.
  double get valueAsDouble => _bitsF64(value);

  /// `value_as<float>()`: [valueAsDouble] converted to single precision.
  double get valueAsFloat => (Float32List(1)..[0] = valueAsDouble)[0];

  /// Low 32-bit signed integer (`int_lo32()`).
  int get intLo32 => value.toSigned(32);

  /// High 32-bit signed integer (`int_hi32()`).
  int get intHi32 => (value >> 32).toSigned(32);

  /// Low 32-bit unsigned integer (`uint_lo32()`).
  int get uintLo32 => value & 0xFFFFFFFF;

  /// High 32-bit unsigned integer (`uint_hi32()`).
  int get uintHi32 => (value >> 32) & 0xFFFFFFFF;

  /// The immediate with the 8-bit signed value sign extended to 64 bits
  /// (`sign_extend_int8()`; [Imm] is immutable).
  Imm signExtendInt8() => Imm(valueAsInt8, predicate: predicate);

  /// `sign_extend_int16()`.
  Imm signExtendInt16() => Imm(valueAsInt16, predicate: predicate);

  /// `sign_extend_int32()`.
  Imm signExtendInt32() => Imm(valueAsInt32, predicate: predicate);

  /// `zero_extend_uint8()`.
  Imm zeroExtendUint8() => Imm(valueAsUint8, predicate: predicate);

  /// `zero_extend_uint16()`.
  Imm zeroExtendUint16() => Imm(valueAsUint16, predicate: predicate);

  /// `zero_extend_uint32()`: clears the high 32 bits, keeping the type.
  Imm zeroExtendUint32() => Imm._(valueAsUint32, type, predicate);

  @override
  String toString() => isDouble ? 'Imm($valueAsDouble)' : 'Imm($value)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Imm &&
          other.value == value &&
          other.type == type &&
          other.predicate == predicate;

  @override
  int get hashCode => Object.hash(value, type, predicate);
}

/// A label reference operand.
class LabelOp extends Operand {
  /// The label.
  final Label label;

  const LabelOp(this.label);

  @override
  bool get isLabel => true;

  @override
  String toString() => 'LabelOp(${label.id})';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is LabelOp && other.label == label;

  @override
  int get hashCode => label.hashCode;
}

/// Register group (`RegGroup` of core/operand.h), with the values of
/// upstream ([value]). The groups up to [kMaxVirt] are the virtual groups
/// the Compiler allocates; their [index] equals their [value] (as for
/// [tile]), so arrays of the virtual groups are indexed by either.
enum RegGroup {
  /// General purpose register group compatible with all backends (`kGp`).
  gp(0),

  /// Vector register group compatible with all backends (`kVec`):
  /// `XMM|YMM|ZMM` on x86 and `V|Q|D|S|H|B` on AArch64.
  vec(1),

  /// Mask register group compatible with all backends that can use masking
  /// (`kMask`): `K` registers on x86 (AVX-512), `P` registers on AArch64
  /// (SVE/SVE2).
  mask(2),

  /// Extra virtual group #3 that can be used by Compiler for register
  /// allocation (`kExtra`; [x86Mm] on x86).
  extra(3),

  /// TMM register group (`kTile`, x86).
  tile(4),

  /// Segment register group (`kSegment`, x86).
  segment(10),

  /// Control register group (`kControl`, x86).
  control(11),

  /// Debug register group (`kDebug`, x86).
  debug(12),

  /// FPU register group (`kX86_St`).
  x86St(13),

  /// BND register group (`kX86_Bnd`).
  x86Bnd(14),

  /// Program counter group (`kPC`, also EIP/RIP on x86).
  pc(15);

  /// The value of upstream's `RegGroup`.
  final int value;

  const RegGroup(this.value);

  /// MMX register group (`kX86_MM`), which maps to [extra].
  static const RegGroup x86Mm = extra;

  /// Maximum value of `RegGroup` (`kMaxValue`).
  static const RegGroup kMaxValue = pc;

  /// Last value of a virtual register group managed by BaseCompiler
  /// (`kMaxVirt` = `Globals::kNumVirtGroups - 1`).
  static const RegGroup kMaxVirt = extra;

  /// Whether the group is a virtual group (`group <= RegGroup::kMaxVirt`).
  bool get isVirt => value <= kMaxVirt.value;

  /// The group of [value], or null when no group has it.
  static RegGroup? fromValue(int value) {
    for (final g in values) {
      if (g.value == value) return g;
    }
    return null;
  }
}

/// Operand-level register types (for register allocator features).
enum OperandRegType {
  /// No register.
  none,

  /// General purpose register.
  gp,

  /// SIMD/vector register.
  vec,

  /// AVX-512 mask register.
  mask,
}

/// Base class for register operands.
abstract class BaseReg extends Operand {
  const BaseReg();

  /// The register type.
  RegType get type;

  /// The physical register ID.
  int get id;

  /// The register size in bytes.
  int get size;

  /// The register group.
  RegGroup get group;

  @override
  bool get isReg => true;

  /// Whether this is a general purpose register.
  bool get isGp => _gpRegTypes.contains(type);

  /// Whether this is a vector register.
  bool get isVec => _vecRegTypes.contains(type);

  /// Whether this is a mask register.
  bool get isMask => type == RegType.mask;

  /// Whether this is a physical register (not virtual): as upstream
  /// `Operand::is_virt_id()`, virtual ids start at [Globals.kMinVirtId]
  /// (AArch64 XZR/WZR are physical with id 63).
  bool get isPhysical => id >= 0 && id < Globals.kMinVirtId;

  /// Creates a physical register of the same type with the given ID.
  BaseReg toPhys(int physId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BaseReg && other.type == type && other.id == id;

  @override
  int get hashCode => Object.hash(type, id);
}

/// Base class for memory operands.
abstract class BaseMem extends Operand {
  const BaseMem();

  /// The size of the memory access in bytes.
  int get size;

  /// Whether this has a base register.
  bool get hasBase;

  /// Whether this has an index register.
  bool get hasIndex;

  /// Base register (if any).
  BaseReg? get base;

  /// Index register (if any).
  BaseReg? get index;

  /// The displacement/offset.
  int get displacement;

  @override
  bool get isMem => true;
}
