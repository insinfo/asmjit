/// RISC-V operands: registers, memory operands, rounding modes and fence
/// sets.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend (only
/// the `Arch::kRISCV32`/`kRISCV64` ids). The operands follow the design of
/// the AArch64 ones (asmjit/arm/a64operand.h, arm/a64.dart): registers are
/// [BaseReg]s with the upstream register types and groups, and the register
/// constants are named as in the RISC-V ABI (`zero`, `ra`, `sp`, `a0`...,
/// `fa0`...) besides `x0`-`x31` and `f0`-`f31`.
///
/// The register constants clash with the AArch64 ones (`x0`, `sp`, `s0`...)
/// exported by `package:asmjit/asmjit.dart`, so they are exported by
/// `package:asmjit/riscv.dart`, meant to be imported with a prefix:
///
/// ```dart
/// import 'package:asmjit/riscv.dart' as rv;
///
/// a.add(rv.a0, rv.a0, rv.a1);
/// a.ld(rv.t0, rv.ptr(rv.sp, 8));
/// ```
library;

import '../core/operand.dart';
import '../core/reg_type.dart';

/// The ABI names of the general purpose registers `x0`-`x31`.
const List<String> kRVGpNames = [
  'zero', 'ra', 'sp', 'gp', 'tp', 't0', 't1', 't2', //
  's0', 's1', 'a0', 'a1', 'a2', 'a3', 'a4', 'a5', //
  'a6', 'a7', 's2', 's3', 's4', 's5', 's6', 's7', //
  's8', 's9', 's10', 's11', 't3', 't4', 't5', 't6', //
];

/// The ABI names of the floating point registers `f0`-`f31`.
const List<String> kRVFpNames = [
  'ft0', 'ft1', 'ft2', 'ft3', 'ft4', 'ft5', 'ft6', 'ft7', //
  'fs0', 'fs1', 'fa0', 'fa1', 'fa2', 'fa3', 'fa4', 'fa5', //
  'fa6', 'fa7', 'fs2', 'fs3', 'fs4', 'fs5', 'fs6', 'fs7', //
  'fs8', 'fs9', 'fs10', 'fs11', 'ft8', 'ft9', 'ft10', 'ft11', //
];

/// RISC-V general purpose register `x0`-`x31` (XLEN = 64 bits).
final class RVGp extends BaseReg {
  @override
  final int id;

  const RVGp(this.id);

  /// `x0`, hard-wired to zero.
  static const int kIdZero = 0;

  /// `x1` (`ra`), the return address (link register).
  static const int kIdRa = 1;

  /// `x2` (`sp`), the stack pointer.
  static const int kIdSp = 2;

  /// `x8` (`s0`/`fp`), the frame pointer.
  static const int kIdFp = 8;

  @override
  RegType get type => RegType.gp64;

  @override
  RegGroup get group => RegGroup.gp;

  @override
  int get size => 8;

  /// Whether this is `x8`-`x15`, the registers of the compressed formats.
  bool get isCompressible => id >= 8 && id <= 15;

  @override
  BaseReg toPhys(int physId) => RVGp(physId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is RVGp && other.id == id;

  @override
  int get hashCode => id.hashCode ^ 0x5256;

  @override
  String toString() =>
      id >= 0 && id < 32 ? kRVGpNames[id] : 'RVGp(${id.toRadixString(16)})';
}

/// RISC-V floating point register `f0`-`f31` (FLEN = 64 bits, D extension).
final class RVFp extends BaseReg {
  @override
  final int id;

  const RVFp(this.id);

  @override
  RegType get type => RegType.vec64;

  @override
  RegGroup get group => RegGroup.vec;

  @override
  int get size => 8;

  @override
  BaseReg toPhys(int physId) => RVFp(physId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is RVFp && other.id == id;

  @override
  int get hashCode => id.hashCode ^ 0x5246;

  @override
  String toString() =>
      id >= 0 && id < 32 ? kRVFpNames[id] : 'RVFp(${id.toRadixString(16)})';
}

/// RISC-V memory operand `offset(base)`: the only addressing mode of loads,
/// stores and `jalr` (a signed offset, 12 bits in the base instructions) and
/// of the atomics (offset 0, `(base)`).
final class RVMem extends BaseMem {
  /// The base register.
  @override
  final RVGp base;

  /// The offset added to [base].
  final int offset;

  /// Whether [base] is a virtual register whose stack slot is addressed
  /// (upstream `OperandSignature::kMemRegHomeFlag`): the operands of
  /// `RVCompiler.newStack()` and of the spill code of the register
  /// allocator, rewritten to `offset(sp)` by `RVRAPass`.
  final bool regHome;

  const RVMem(this.base, [this.offset = 0]) : regHome = false;

  /// A register home memory operand: the stack slot of the virtual register
  /// [base] (plus [offset]).
  const RVMem.regHome(this.base, [this.offset = 0]) : regHome = true;

  /// This operand with [delta] added to its offset (`clone_adjusted()`).
  RVMem cloneAdjusted(int delta) => regHome
      ? RVMem.regHome(base, offset + delta)
      : RVMem(base, offset + delta);

  @override
  int get size => 0;

  @override
  bool get hasBase => true;

  @override
  bool get hasIndex => false;

  @override
  BaseReg? get index => null;

  @override
  int get displacement => offset;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RVMem &&
          other.base == base &&
          other.offset == offset &&
          other.regHome == regHome;

  @override
  int get hashCode => Object.hash(base, offset, regHome);

  @override
  String toString() => '$offset($base)';
}

/// `offset(base)` (upstream style `ptr(base, offset)`).
RVMem ptr(RVGp base, [int offset = 0]) => RVMem(base, offset);

/// Static rounding mode of the F and D instructions (the `rm` field).
///
/// A rounding mode is an [Operand] so that the Builder and the Compiler
/// keep it as an operand of their instruction nodes (as the AArch64
/// condition codes, `A64CondOp`).
enum RVRoundingMode implements Operand {
  /// Round to nearest, ties to even.
  rne(0),

  /// Round towards zero.
  rtz(1),

  /// Round down (towards -infinity).
  rdn(2),

  /// Round up (towards +infinity).
  rup(3),

  /// Round to nearest, ties to max magnitude.
  rmm(4),

  /// The dynamic rounding mode of the `frm` CSR (the default).
  dyn(7);

  /// The `rm` field value.
  final int value;

  const RVRoundingMode(this.value);

  @override
  bool get isNone => false;

  @override
  bool get isReg => false;

  @override
  bool get isMem => false;

  @override
  bool get isImm => false;

  @override
  bool get isLabel => false;

  /// The rounding mode of the `rm` field [value], or null (5 and 6 are
  /// reserved).
  static RVRoundingMode? fromValue(int value) {
    for (final m in values) {
      if (m.value == value) return m;
    }
    return null;
  }
}

/// The predecessor/successor sets of `fence` (`fence rw, w` =
/// `fence(RVFence.kR | RVFence.kW, RVFence.kW)`).
abstract final class RVFence {
  /// Device input.
  static const int kI = 8;

  /// Device output.
  static const int kO = 4;

  /// Memory reads.
  static const int kR = 2;

  /// Memory writes.
  static const int kW = 1;

  /// Memory reads and writes.
  static const int kRW = kR | kW;

  /// Everything.
  static const int kIORW = kI | kO | kR | kW;
}

// General purpose registers.
const x0 = RVGp(0);
const x1 = RVGp(1);
const x2 = RVGp(2);
const x3 = RVGp(3);
const x4 = RVGp(4);
const x5 = RVGp(5);
const x6 = RVGp(6);
const x7 = RVGp(7);
const x8 = RVGp(8);
const x9 = RVGp(9);
const x10 = RVGp(10);
const x11 = RVGp(11);
const x12 = RVGp(12);
const x13 = RVGp(13);
const x14 = RVGp(14);
const x15 = RVGp(15);
const x16 = RVGp(16);
const x17 = RVGp(17);
const x18 = RVGp(18);
const x19 = RVGp(19);
const x20 = RVGp(20);
const x21 = RVGp(21);
const x22 = RVGp(22);
const x23 = RVGp(23);
const x24 = RVGp(24);
const x25 = RVGp(25);
const x26 = RVGp(26);
const x27 = RVGp(27);
const x28 = RVGp(28);
const x29 = RVGp(29);
const x30 = RVGp(30);
const x31 = RVGp(31);

// ABI names.
const zero = x0;
const ra = x1;
const sp = x2;
const gp = x3;
const tp = x4;
const t0 = x5;
const t1 = x6;
const t2 = x7;
const s0 = x8;
const fp = x8;
const s1 = x9;
const a0 = x10;
const a1 = x11;
const a2 = x12;
const a3 = x13;
const a4 = x14;
const a5 = x15;
const a6 = x16;
const a7 = x17;
const s2 = x18;
const s3 = x19;
const s4 = x20;
const s5 = x21;
const s6 = x22;
const s7 = x23;
const s8 = x24;
const s9 = x25;
const s10 = x26;
const s11 = x27;
const t3 = x28;
const t4 = x29;
const t5 = x30;
const t6 = x31;

// Floating point registers.
const f0 = RVFp(0);
const f1 = RVFp(1);
const f2 = RVFp(2);
const f3 = RVFp(3);
const f4 = RVFp(4);
const f5 = RVFp(5);
const f6 = RVFp(6);
const f7 = RVFp(7);
const f8 = RVFp(8);
const f9 = RVFp(9);
const f10 = RVFp(10);
const f11 = RVFp(11);
const f12 = RVFp(12);
const f13 = RVFp(13);
const f14 = RVFp(14);
const f15 = RVFp(15);
const f16 = RVFp(16);
const f17 = RVFp(17);
const f18 = RVFp(18);
const f19 = RVFp(19);
const f20 = RVFp(20);
const f21 = RVFp(21);
const f22 = RVFp(22);
const f23 = RVFp(23);
const f24 = RVFp(24);
const f25 = RVFp(25);
const f26 = RVFp(26);
const f27 = RVFp(27);
const f28 = RVFp(28);
const f29 = RVFp(29);
const f30 = RVFp(30);
const f31 = RVFp(31);

// ABI names.
const ft0 = f0;
const ft1 = f1;
const ft2 = f2;
const ft3 = f3;
const ft4 = f4;
const ft5 = f5;
const ft6 = f6;
const ft7 = f7;
const fs0 = f8;
const fs1 = f9;
const fa0 = f10;
const fa1 = f11;
const fa2 = f12;
const fa3 = f13;
const fa4 = f14;
const fa5 = f15;
const fa6 = f16;
const fa7 = f17;
const fs2 = f18;
const fs3 = f19;
const fs4 = f20;
const fs5 = f21;
const fs6 = f22;
const fs7 = f23;
const fs8 = f24;
const fs9 = f25;
const fs10 = f26;
const fs11 = f27;
const ft8 = f28;
const ft9 = f29;
const ft10 = f30;
const ft11 = f31;
