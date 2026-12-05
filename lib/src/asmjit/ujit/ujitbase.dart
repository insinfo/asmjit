/// UJIT Base Types
///
/// Ported from asmjit/ujit/ujitbase.h

import 'dart:math' as math;

import '../arm/a64.dart';
import '../core/labels.dart';
import '../core/operand.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/compiler.dart';
import '../core/type.dart';
import '../x86/x86_operands.dart';

/// Data alignment in bytes (`enum class Alignment : uint32_t`).
///
/// As upstream, [natural] (0) means that the data is aligned to the size of
/// the access (aligned loads and stores are used).
enum Alignment {
  natural(0),
  byte1(1),
  byte2(2),
  byte4(4),
  byte8(8),
  byte16(16),
  byte32(32),
  byte64(64);

  final int size;
  const Alignment(this.size);
}

/// The behavior of a floating point scalar operation.
enum ScalarOpBehavior {
  /// The rest of the elements are zeroed, only the first element would contain the result (AArch64).
  zeroing,

  /// The rest of the elements are unchanged, elements above 128-bits are zeroed.
  preservingVec128;
}

/// The behavior of floating point to int conversion.
enum FloatToIntOutsideRangeBehavior {
  /// In case that the floating point is outside of the integer range, the value is the smallest integer value,
  /// which would be `0x80`, `0x8000`, `0x80000000`, or `0x8000000000000000` depending on the target integer width.
  smallestValue,

  /// In case that the floating point is outside of the integer range, the resulting integer will be saturated. If
  /// the floating point is NaN, the resulting integer value would be zero.
  saturatedValue;
}

/// The behavior of a floating point min/max instructions when comparing against NaN.
enum FMinFMaxOpBehavior {
  /// Min and max selects a finite value if one of the compared values is NaN.
  finiteValue,

  /// Min and max is implemented like `if a <|> b ? a : b`.
  ternaryLogic;
}

/// Universal Memory Operand.
class UniMem extends Operand {
  final BaseMem _mem;

  UniMem(this._mem);

  @override
  bool get isMem => true;

  BaseMem get mem => _mem;
}

/// The behavior of floating point `madd` instructions.
enum FMAddOpBehavior {
  /// FMA is not available, thus `madd` is translated into two instructions (MUL + ADD).
  noFMA,

  /// FMA is available, the ISA allows to store the result to any of the inputs (X86|X86_64).
  fmaStoreToAny,

  /// FMA is available, the ISA always uses accumulator register as a destination register (AArch64).
  fmaStoreToAccumulator;
}

/// SIMD data width.
enum DataWidth {
  /// 8-bit elements.
  k8(0),

  /// 16-bit elements.
  k16(1),

  /// 32-bit elements.
  k32(2),

  /// 64-bit elements or 64-bit wide data is used.
  k64(3),

  /// 128-bit elements or 128-bit wide data is used.
  k128(4);

  final int id;
  const DataWidth(this.id);
}

/// Vector register width.
enum VecWidth {
  /// 128-bit vector register (baseline, SSE/AVX, NEON, etc...).
  k128(0),

  /// 256-bit vector register (AVX2+).
  k256(1),

  /// 512-bit vector register (AVX512_DQ & AVX512_BW & AVX512_VL).
  k512(2),

  /// 1024-bit vector register (no backend at the moment).
  k1024(3);

  final int id;
  const VecWidth(this.id);

  // Helpers
  // static const kMaxPlatformWidth = VecWidth.k512; // Platform dependent, maybe moved
}

/// Broadcast width.
enum Bcst {
  /// Broadcast 8-bit elements.
  k8(0),

  /// Broadcast 16-bit elements.
  k16(1),

  /// Broadcast 32-bit elements.
  k32(2),

  /// Broadcast 64-bit elements.
  k64(3),

  kNA(0xFE),
  kNA_Unique(0xFF);

  final int id;
  const Bcst(this.id);
}

// Helpers for VecWidth
class VecWidthUtils {
  static OperandSignature signatureOf(VecWidth vw) {
    int regTypeValue = RegType.vec128.index + vw.id;
    int regSize = 16 << vw.id;

    var sig = OperandSignature.fromOpType(OperandSignature.kOpReg) |
        OperandSignature.fromRegTypeAndGroup(
            RegType.values[regTypeValue], RegGroup.vec) |
        OperandSignature.fromSize(regSize);
    return sig;
  }

  /// `vec_reg_type_from_width()`.
  static RegType regTypeOf(VecWidth vw) =>
      RegType.values[RegType.vec128.index + vw.id];

  /// `type_id_of()` (X86; AArch64 vectors are always `kInt32x4`).
  static TypeId typeIdOf(VecWidth vw) => switch (vw) {
        VecWidth.k256 => TypeId.int32x8,
        VecWidth.k512 => TypeId.int32x16,
        _ => TypeId.int32x4,
      };

  static VecWidth vecWidthOf(BaseReg reg) {
    return VecWidth.values[reg.type.index - RegType.vec128.index];
  }

  /// `vec_width_of(vw, data_width, n)`: the width needed by [n] elements of
  /// [dataWidth], at most [vw].
  static VecWidth vecWidthOfData(VecWidth vw, DataWidth dataWidth, int n) =>
      VecWidth.values[math.min((n << dataWidth.id) >> 5, vw.id)];
}

/// Swizzle Parameter (2 elements)
class Swizzle2 {
  final int value;
  const Swizzle2(this.value);

  static Swizzle2 from(int b, int a) => Swizzle2((b << 8) | a);

  @override
  bool operator ==(Object other) => other is Swizzle2 && value == other.value;
  @override
  int get hashCode => value.hashCode;
}

/// Swizzle Parameter (4 elements)
class Swizzle4 {
  final int value;
  const Swizzle4(this.value);

  static Swizzle4 from(int d, int c, int b, int a) =>
      Swizzle4((d << 24) | (c << 16) | (b << 8) | a);

  @override
  bool operator ==(Object other) => other is Swizzle4 && value == other.value;
  @override
  int get hashCode => value.hashCode;
}

// Memory operands
// ---------------

/// `mem_ptr(base, disp)`: `x86::ptr(base, disp)` or `a64::ptr(base, disp)`
/// depending on the architecture of [base].
BaseMem memPtr(BaseReg base, [int disp = 0]) =>
    base is A64Gp ? A64Mem.baseOffset(base, disp) : X86Mem.baseDisp(base, disp);

/// `mem_ptr(base, index, shift, disp)`: `x86::ptr(base, index, shift, disp)`
/// or `a64::ptr(base, index, a64::lsl(shift))` (AArch64 has no
/// displacement in this form, [disp] must be zero).
BaseMem memPtrIndex(BaseReg base, BaseReg index,
    [int shift = 0, int disp = 0]) {
  if (base is A64Gp) {
    assert(disp == 0);
    return A64Mem.baseIndex(base, index as A64Gp, shift: shift);
  }
  return X86Mem.baseIndexScale(base, index, 1 << shift, disp: disp);
}

/// `mem_ptr(label, disp)` (the architecture is given by [a64]).
BaseMem memPtrLabel(Label label, {int disp = 0, required bool a64}) =>
    a64 ? A64Mem.label(label, disp) : X86Mem(label: label, displacement: disp);

/// The mutators of upstream's `Mem` used by UJIT users, as copies (the
/// port's memory operands are immutable).
extension UjitMemOps on BaseMem {
  /// A copy whose access size is [size] (`set_size()`).
  BaseMem cloneWithSize(int size) {
    final m = this;
    if (m is X86Mem) return m.withSize(size);
    final a = m as A64Mem;
    return A64Mem.raw(
        base: a.base,
        displacement: a.displacement,
        index: a.index,
        shift: a.shift,
        addrMode: a.addrMode,
        size: size,
        extend: a.extend,
        label: a.label,
        regHome: a.regHome);
  }

  /// `clone_adjusted(off)`: a copy whose displacement is increased by
  /// [off].
  BaseMem cloneAdjusted(int off) => cloneWithOffset(displacement + off);

  /// A copy whose displacement is [offset] (`set_offset()`).
  BaseMem cloneWithOffset(int offset) {
    final m = this;
    if (m is X86Mem) return m.withDisplacement(offset);
    final a = m as A64Mem;
    return A64Mem.raw(
        base: a.base,
        displacement: offset,
        index: a.index,
        shift: a.shift,
        addrMode: a.addrMode,
        size: a.size,
        extend: a.extend,
        label: a.label,
        regHome: a.regHome);
  }

  /// A copy with the index register [index] shifted by [shift]
  /// (`set_index(index)` + `set_shift(shift)`).
  BaseMem cloneWithIndex(BaseReg index, [int shift = 0]) {
    final m = this;
    if (m is X86Mem) return m.withIndex(index, 1 << shift);
    final a = m as A64Mem;
    return A64Mem.raw(
        base: a.base,
        displacement: a.displacement,
        index: index as A64Gp,
        shift: shift,
        addrMode: a.addrMode,
        size: a.size,
        extend: a.extend,
        label: a.label,
        regHome: a.regHome);
  }
}

// Helpers
Swizzle2 swizzle2(int b, int a) => Swizzle2.from(b, a);
Swizzle4 swizzle4(int d, int c, int b, int a) => Swizzle4.from(d, c, b, a);
