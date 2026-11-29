import 'globals.dart';
import 'operand.dart' show OperandRegType, RegGroup;
import 'reg_type.dart';
import 'type.dart';

/// Mask of physical registers.
typedef RegMask = int;

/// Minimal Reg helper matching AsmJit's `Reg::kIdBad`.
class Reg {
  static const int kIdBad = 0xFF;

  final RegType regType;
  final int id;

  const Reg({this.regType = RegType.none, this.id = kIdBad});

  bool get isNone => id == kIdBad;

  Reg copyWith({RegType? regType, int? id}) =>
      Reg(regType: regType ?? this.regType, id: id ?? this.id);
}

/// Operand signature (`OperandSignature`): operand type, register type
/// and group, memory base/index types, immediate type, predicate and size
/// packed in 32 bits, with the layout of upstream (asmjit/core/operand.h).
///
/// Register types and groups are stored by their upstream values
/// ([RegType.value], [RegGroup.value]).
class OperandSignature {
  final int value;

  const OperandSignature(this.value);

  // `OperandType`.
  static const int kOpNone = 0;
  static const int kOpReg = 1;
  static const int kOpMem = 2;
  static const int kOpRegList = 3;
  static const int kOpImm = 4;
  static const int kOpLabel = 5;

  // Bit layout (shifts and masks of the field values, as upstream's
  // `k*Shift` and `k*Mask >> k*Shift`).
  static const int kOpTypeShift = 0;
  static const int kOpTypeMask = 0x07;

  static const int kRegTypeShift = 3;
  static const int kRegTypeMask = 0x1F;

  static const int kRegGroupShift = 8;
  static const int kRegGroupMask = 0x0F;

  static const int kMemBaseTypeShift = 3;
  static const int kMemBaseTypeMask = 0x1F;

  static const int kMemIndexTypeShift = 8;
  static const int kMemIndexTypeMask = 0x1F;

  static const int kMemBaseIndexShift = 3;
  static const int kMemBaseIndexMask = 0x3FF;

  static const int kMemRegHomeShift = 13;
  static const int kMemRegHomeFlag = 0x01 << kMemRegHomeShift;

  static const int kImmTypeShift = 3;
  static const int kImmTypeMask = 0x01;

  static const int kPredicateShift = 20;
  static const int kPredicateMask = 0x0F;

  static const int kSizeShift = 24;
  static const int kSizeMask = 0xFF;

  /// `from_op_type()`.
  static OperandSignature fromOpType(int type) =>
      OperandSignature((type & kOpTypeMask) << kOpTypeShift);

  /// `from_reg_type()`.
  static OperandSignature fromRegType(RegType type) =>
      OperandSignature((type.value & kRegTypeMask) << kRegTypeShift);

  /// `from_reg_group()`.
  static OperandSignature fromRegGroup(RegGroup group) =>
      OperandSignature((group.value & kRegGroupMask) << kRegGroupShift);

  /// `from_reg_type_and_group()`.
  static OperandSignature fromRegTypeAndGroup(RegType type, RegGroup group) =>
      fromRegType(type) | fromRegGroup(group);

  /// `from_mem_base_type()`.
  static OperandSignature fromMemBaseType(RegType type) =>
      OperandSignature((type.value & kMemBaseTypeMask) << kMemBaseTypeShift);

  /// `from_mem_index_type()`.
  static OperandSignature fromMemIndexType(RegType type) =>
      OperandSignature((type.value & kMemIndexTypeMask) << kMemIndexTypeShift);

  /// `from_predicate()`.
  static OperandSignature fromPredicate(int predicate) =>
      OperandSignature((predicate & kPredicateMask) << kPredicateShift);

  /// `from_size()`.
  static OperandSignature fromSize(int size) =>
      OperandSignature((size & kSizeMask) << kSizeShift);

  OperandSignature operator |(OperandSignature other) =>
      OperandSignature(value | other.value);

  static const OperandSignature invalid = OperandSignature(0);

  /// Whether the signature is not empty.
  bool get isValid => value != 0;

  /// `op_type()`.
  int get opType => (value >> kOpTypeShift) & kOpTypeMask;

  /// `reg_type()`: the upstream value of the register type.
  int get regType => (value >> kRegTypeShift) & kRegTypeMask;

  /// The register type as a [RegType].
  RegType get regTypeEnum => RegType.fromValue(regType);

  /// `reg_group()`.
  int get regGroup => (value >> kRegGroupShift) & kRegGroupMask;

  /// `mem_base_type()`.
  int get memBaseType => (value >> kMemBaseTypeShift) & kMemBaseTypeMask;

  /// `mem_index_type()`.
  int get memIndexType => (value >> kMemIndexTypeShift) & kMemIndexTypeMask;

  /// `predicate()`.
  int get predicate => (value >> kPredicateShift) & kPredicateMask;

  /// `size()`.
  int get size => (value >> kSizeShift) & kSizeMask;

  /// The signature with the operand type [type].
  OperandSignature withOpType(int type) =>
      OperandSignature((value & ~(kOpTypeMask << kOpTypeShift)) |
          ((type & kOpTypeMask) << kOpTypeShift));

  /// The signature with the register type [type].
  OperandSignature withRegType(RegType type) =>
      OperandSignature((value & ~(kRegTypeMask << kRegTypeShift)) |
          ((type.value & kRegTypeMask) << kRegTypeShift));

  /// The signature with the register group [group].
  OperandSignature withRegGroup(RegGroup group) =>
      OperandSignature((value & ~(kRegGroupMask << kRegGroupShift)) |
          ((group.value & kRegGroupMask) << kRegGroupShift));

  /// The signature with the memory base type [type].
  OperandSignature withMemBaseType(RegType type) =>
      OperandSignature((value & ~(kMemBaseTypeMask << kMemBaseTypeShift)) |
          ((type.value & kMemBaseTypeMask) << kMemBaseTypeShift));

  /// `is_reg(RegType::kVec128)` (an x86 XMM register).
  bool get isX86Xmm => opType == kOpReg && regType == RegType.vec128.value;

  /// `is_reg(RegType::kVec256)` (an x86 YMM register).
  bool get isX86Ymm => opType == kOpReg && regType == RegType.vec256.value;

  /// `is_reg(RegType::kVec512)` (an x86 ZMM register).
  bool get isX86Zmm => opType == kOpReg && regType == RegType.vec512.value;
}

/// Register utility helpers.
class RegUtils {
  /// `RegUtils::group_of()`: the group of the register traits of [type]
  /// (`ASMJIT_DEFINE_REG_TRAITS` of operand.h; the types without traits
  /// have `RegGroup::kGp`, as `RegTraits<RegType::kNone>`).
  static RegGroup groupOf(RegType type) {
    switch (type) {
      case RegType.pc:
        return RegGroup.pc;
      case RegType.gp8Lo:
      case RegType.gp8Hi:
      case RegType.gp16:
      case RegType.gp32:
      case RegType.gp64:
        return RegGroup.gp;
      case RegType.vec8:
      case RegType.vec16:
      case RegType.vec32:
      case RegType.vec64:
      case RegType.vec128:
      case RegType.vec256:
      case RegType.vec512:
      case RegType.vecNLen:
        return RegGroup.vec;
      case RegType.mask:
        return RegGroup.mask;
      case RegType.tile:
        return RegGroup.tile;
      case RegType.segment:
        return RegGroup.segment;
      case RegType.control:
        return RegGroup.control;
      case RegType.debug:
        return RegGroup.debug;
      case RegType.x86Mm:
        return RegGroup.x86Mm;
      case RegType.x86St:
        return RegGroup.x86St;
      case RegType.x86Bnd:
        return RegGroup.x86Bnd;
      default:
        return RegGroup.gp;
    }
  }

  /// `RegUtils::type_id_of()`: the type id of the register traits of
  /// [type] (`ASMJIT_DEFINE_REG_TRAITS` of operand.h).
  static TypeId typeIdOf(RegType type) {
    switch (type) {
      case RegType.pc:
        return TypeId.int64;
      case RegType.gp8Lo:
      case RegType.gp8Hi:
        return TypeId.int8;
      case RegType.gp16:
        return TypeId.int16;
      case RegType.gp32:
        return TypeId.int32;
      case RegType.gp64:
        return TypeId.int64;
      case RegType.vec32:
        return TypeId.int32x1;
      case RegType.vec64:
        return TypeId.int32x2;
      case RegType.vec128:
        return TypeId.int32x4;
      case RegType.vec256:
        return TypeId.int32x8;
      case RegType.vec512:
        return TypeId.int32x16;
      case RegType.x86Mm:
        return TypeId.mmx64;
      case RegType.x86St:
        return TypeId.float80;
      default:
        return TypeId.void_;
    }
  }

  // `RegUtils::signature_of_vec_by_size()` is not ported here: upstream's
  // only user is x86 `emit_arg_move()`, and its result is wrong for every
  // size (a proven upstream bug); the port's x86 emit helper uses
  // `_vecTypeBySize()` (XMM/YMM/ZMM by size) instead, see
  // x86_emit_helper.dart.

  static OperandRegType operandRegTypeFromGroup(RegGroup group) {
    switch (group) {
      case RegGroup.gp:
        return OperandRegType.gp;
      case RegGroup.vec:
        return OperandRegType.vec;
      case RegGroup.mask:
        return OperandRegType.mask;
      default:
        return OperandRegType.none;
    }
  }
}

/// Enumerates register groups from zero up to [uptoIndex], inclusive.
Iterable<RegGroup> enumerateRegGroups(
    [int uptoIndex = Globals.numVirtGroups - 1]) sync* {
  for (final group in RegGroup.values) {
    if (group.index > uptoIndex) break;
    yield group;
  }
}
