/// AsmJit AArch32 (A32, ARM state) backend: registers and operands.
///
/// **No upstream counterpart.** Upstream asmjit has no AArch32 backend: it
/// only ships the instruction database `db/isa_aarch32.json` (A32/T32/T16
/// encodings) and the parts of the core that were designed for it, which
/// this backend follows:
///
/// - `arm::CondCode` (asmjit/core/archcommons.h): [A32Cond] has its values
///   (`kAL` is 0, encoded in an opcode as `(cc - 2) & 0xF`).
/// - `arm::ShiftOp` (archcommons.h): [A32Shift] has its values (`kROR` and
///   `kRRX` are the AArch32-only ones).
/// - `a32::DataType` (archcommons.h): [A32DataType], the `.dt` of ASIMD and
///   VFP instructions.
/// - `InstIdParts::kA32_DT`, `kA32_DT2` and `kARM_Cond` (asmjit/core/inst.h):
///   [A32Inst.compose] puts the data types and the condition code into the
///   instruction id, as `BaseInst::compose_arm_inst_id()`.
///
/// Everything else mirrors the AArch64 backend (arm/a64.dart) and is
/// validated against LLVM (test/asmjit/a32_encoding_goldens_test.dart).
library;

import '../core/labels.dart';
import '../core/operand.dart';
import '../core/reg_type.dart';

// ===========================================================================
// Registers
// ===========================================================================

/// AArch32 general purpose register (`r0`..`r15`; `sp`, `lr` and `pc` are
/// `r13`, `r14` and `r15`).
class A32Gp extends BaseReg {
  @override
  final int id;

  const A32Gp(this.id);

  /// `Gp::kIdSp`.
  static const int kIdSp = 13;

  /// `Gp::kIdLr`.
  static const int kIdLr = 14;

  /// `Gp::kIdPc`.
  static const int kIdPc = 15;

  @override
  RegType get type => RegType.gp32;

  @override
  RegGroup get group => RegGroup.gp;

  @override
  int get size => 4;

  bool get isSp => id == kIdSp;
  bool get isLr => id == kIdLr;
  bool get isPc => id == kIdPc;

  @override
  BaseReg toPhys(int physId) => A32Gp(physId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is A32Gp && other.id == id;

  @override
  int get hashCode => id;

  @override
  String toString() => switch (id) {
        kIdSp => 'sp',
        kIdLr => 'lr',
        kIdPc => 'pc',
        _ => 'r$id',
      };
}

/// AArch32 VFP/ASIMD register: `s0`..`s31` (32-bit), `d0`..`d31` (64-bit)
/// or `q0`..`q15` (128-bit), optionally with an element index (`d0[1]`).
///
/// [id] is the number of the register in its own size (`q3` is id 3, which
/// overlaps `d6` and `d7`).
class A32Vec extends BaseReg {
  @override
  final int id;

  /// Size in bits (32, 64 or 128).
  final int sizeBits;

  /// Element index (`d0[1]`), or -1.
  final int elementIndex;

  const A32Vec(this.id, this.sizeBits, [this.elementIndex = -1]);

  /// A 32-bit register `s<id>`.
  const A32Vec.s(this.id)
      : sizeBits = 32,
        elementIndex = -1;

  /// A 64-bit register `d<id>`.
  const A32Vec.d(this.id)
      : sizeBits = 64,
        elementIndex = -1;

  /// A 128-bit register `q<id>`.
  const A32Vec.q(this.id)
      : sizeBits = 128,
        elementIndex = -1;

  bool get isS => sizeBits == 32;
  bool get isD => sizeBits == 64;
  bool get isQ => sizeBits == 128;

  /// Whether the register has an element index.
  bool get hasElementIndex => elementIndex >= 0;

  /// This register with the element index [index] (`d0[1]`).
  A32Vec operator [](int index) => A32Vec(id, sizeBits, index);

  /// This register without element index.
  A32Vec get withoutElementIndex => A32Vec(id, sizeBits);

  /// The 5-bit register number of the opcode fields (`Vd:D`, `D:Vd`): the
  /// id of S and D registers, twice the id of Q registers.
  int get encodingId => isQ ? id * 2 : id;

  @override
  RegType get type => switch (sizeBits) {
        32 => RegType.vec32,
        64 => RegType.vec64,
        _ => RegType.vec128,
      };

  @override
  RegGroup get group => RegGroup.vec;

  @override
  int get size => sizeBits ~/ 8;

  @override
  BaseReg toPhys(int physId) => A32Vec(physId, sizeBits, elementIndex);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is A32Vec &&
          other.id == id &&
          other.sizeBits == sizeBits &&
          other.elementIndex == elementIndex;

  @override
  int get hashCode => Object.hash(id, sizeBits, elementIndex);

  @override
  String toString() {
    final prefix = switch (sizeBits) {
      32 => 's',
      64 => 'd',
      _ => 'q',
    };
    return hasElementIndex ? '$prefix$id[$elementIndex]' : '$prefix$id';
  }
}

// ===========================================================================
// Condition codes, shifts and data types (asmjit/core/archcommons.h)
// ===========================================================================

/// `arm::CondCode`: the values of upstream, shared by AArch32 and AArch64.
/// [al] is 0 so it can be the default part of an instruction id; an opcode
/// encodes `(value - 2) & 0xF` ([encoding]).
enum A32Cond {
  /// `kAL`: always (no condition code).
  al(0x00),

  /// `kNA`: not available (special).
  na(0x01),

  /// `kEQ`: Z == 1.
  eq(0x02),

  /// `kNE`: Z == 0.
  ne(0x03),

  /// `kCS` / `kHS`: C == 1 (unsigned >=).
  cs(0x04),

  /// `kLO` / `kCC`: C == 0 (unsigned <).
  cc(0x05),

  /// `kMI`: N == 1.
  mi(0x06),

  /// `kPL`: N == 0.
  pl(0x07),

  /// `kVS`: V == 1.
  vs(0x08),

  /// `kVC`: V == 0.
  vc(0x09),

  /// `kHI`: C == 1 && Z == 0 (unsigned >).
  hi(0x0A),

  /// `kLS`: C == 0 || Z == 1 (unsigned <=).
  ls(0x0B),

  /// `kGE`: N == V (signed >=).
  ge(0x0C),

  /// `kLT`: N != V (signed <).
  lt(0x0D),

  /// `kGT`: Z == 0 && N == V (signed >).
  gt(0x0E),

  /// `kLE`: Z == 1 || N != V (signed <=).
  le(0x0F);

  /// `uint32_t(CondCode)`.
  final int value;

  const A32Cond(this.value);

  /// `kHS`.
  static const A32Cond hs = cs;

  /// `kLO`.
  static const A32Cond lo = cc;

  /// The 4-bit `cond` field of an A32 opcode.
  int get encoding => (value - 2) & 0xF;

  /// `negate_cond()`.
  A32Cond get negated => fromValue(value ^ 1);

  /// The condition of [value] (`CondCode(value)`).
  static A32Cond fromValue(int value) => values[value & 0xF];

  /// The condition encoded as [encoding] in an opcode (0xE is [al]).
  static A32Cond fromEncoding(int encoding) => values[(encoding + 2) & 0xF];
}

/// `arm::ShiftOp` (the AArch32 subset): the upstream values.
enum A32Shift {
  /// `kLSL`.
  lsl(0),

  /// `kLSR`.
  lsr(1),

  /// `kASR`.
  asr(2),

  /// `kROR`.
  ror(3),

  /// `kRRX`: rotate right with extend (encoded as ROR with zero).
  rrx(4);

  final int value;

  const A32Shift(this.value);
}

/// `a32::DataType`: the data type of a VFP/ASIMD instruction (`vadd.s16`),
/// with the upstream values (9 is not used upstream).
enum A32DataType {
  none(0, 0, ''),
  s8(1, 1, 's8'),
  s16(2, 2, 's16'),
  s32(3, 4, 's32'),
  s64(4, 8, 's64'),
  u8(5, 1, 'u8'),
  u16(6, 2, 'u16'),
  u32(7, 4, 'u32'),
  u64(8, 8, 'u64'),
  f16(10, 2, 'f16'),
  f32(11, 4, 'f32'),
  f64(12, 8, 'f64'),
  p8(13, 1, 'p8'),
  bf16(14, 2, 'bf16'),
  p64(15, 8, 'p64');

  /// `uint32_t(DataType)`.
  final int value;

  /// `data_type_size()`: the size of an element in bytes.
  final int size;

  /// The assembly suffix (without the dot).
  final String text;

  const A32DataType(this.value, this.size, this.text);

  /// Integer data types of the sign-agnostic instructions (`vadd.i16` is
  /// `vadd` with [s16] or [u16]); they print as `.i<n>`.
  static const A32DataType i8 = s8;
  static const A32DataType i16 = s16;
  static const A32DataType i32 = s32;
  static const A32DataType i64 = s64;

  /// The data type of [value], or [none].
  static A32DataType fromValue(int value) {
    for (final dt in values) {
      if (dt.value == value) return dt;
    }
    return none;
  }

  /// The data type named [text] (`s16`, `f32`...), or null.
  static A32DataType? fromText(String text) {
    for (final dt in values) {
      if (dt.text == text && dt != none) return dt;
    }
    return null;
  }
}

/// `BaseInst::compose_arm_inst_id()` and the `InstIdParts` of an AArch32
/// instruction id (asmjit/core/inst.h): the real id in bits 0..15, the data
/// types in bits 16..19 (`kA32_DT`) and 20..23 (`kA32_DT2`) and the
/// condition code in bits 27..30 (`kARM_Cond`).
abstract final class A32Inst {
  /// `InstIdParts::kRealId`.
  static const int kRealIdMask = 0x0000FFFF;

  /// `InstIdParts::kA32_DT`.
  static const int kDtMask = 0x000F0000;

  /// `InstIdParts::kA32_DT2`.
  static const int kDt2Mask = 0x00F00000;

  /// `InstIdParts::kARM_Cond`.
  static const int kCondMask = 0x78000000;

  static const int _kDtShift = 16;
  static const int _kDt2Shift = 20;
  static const int _kCondShift = 27;

  /// `compose_arm_inst_id(id, dt, dt2, cc)`.
  static int compose(int id,
          {A32DataType dt = A32DataType.none,
          A32DataType dt2 = A32DataType.none,
          A32Cond cond = A32Cond.al}) =>
      (id & kRealIdMask) |
      (dt.value << _kDtShift) |
      (dt2.value << _kDt2Shift) |
      (cond.value << _kCondShift);

  /// `extract_real_id()`.
  static int realId(int instId) => instId & kRealIdMask;

  /// `arm_dt()`.
  static A32DataType dt(int instId) =>
      A32DataType.fromValue((instId & kDtMask) >> _kDtShift);

  /// `arm_dt2()`.
  static A32DataType dt2(int instId) =>
      A32DataType.fromValue((instId & kDt2Mask) >> _kDt2Shift);

  /// `extract_arm_cond_code()`.
  static A32Cond cond(int instId) =>
      A32Cond.fromValue((instId & kCondMask) >> _kCondShift);
}

// ===========================================================================
// Shift operand
// ===========================================================================

/// A shift applied to the last register operand (`add r0, r1, r2, lsl #3`,
/// `add r0, r1, r2, lsl r3`): an immediate [amount] or a register [reg].
class A32ShiftOp extends Operand {
  final A32Shift shift;

  /// The shift amount (0 for [A32Shift.rrx]); unused with [reg].
  final int amount;

  /// The register holding the shift amount, or null.
  final A32Gp? reg;

  const A32ShiftOp(this.shift, [this.amount = 0]) : reg = null;

  /// A shift by the register [reg] (`lsl r3`).
  const A32ShiftOp.reg(this.shift, A32Gp this.reg) : amount = 0;

  bool get isReg => reg != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is A32ShiftOp &&
          other.shift == shift &&
          other.amount == amount &&
          other.reg == reg;

  @override
  int get hashCode => Object.hash(shift, amount, reg);

  @override
  String toString() => shift == A32Shift.rrx
      ? 'rrx'
      : reg != null
          ? '${shift.name} $reg'
          : '${shift.name} #$amount';
}

// ===========================================================================
// Register lists
// ===========================================================================

/// A list of general purpose registers (`{r4, r5, lr}`) of LDM/STM/PUSH/POP,
/// as a 16-bit mask.
class A32RegList extends Operand {
  /// Bit `n` set: `r<n>` is in the list.
  final int mask;

  const A32RegList(this.mask);

  /// The list of [regs].
  factory A32RegList.of(Iterable<A32Gp> regs) {
    var mask = 0;
    for (final r in regs) {
      mask |= 1 << r.id;
    }
    return A32RegList(mask);
  }

  /// The registers of the list, in ascending order.
  List<A32Gp> get regs => [
        for (var i = 0; i < 16; i++)
          if ((mask >> i) & 1 != 0) A32Gp(i)
      ];

  bool get isEmpty => mask == 0;

  int get count => regs.length;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is A32RegList && other.mask == mask;

  @override
  int get hashCode => mask;

  @override
  String toString() => '{${regs.join(', ')}}';
}

/// A list of [count] consecutive VFP/ASIMD registers starting at [first]
/// (`{d0, d1, d2}`, `{s8, s9}`), or every second one with [stride] 2
/// (`{d0, d2}`). With an element index on [first] every register of the
/// list has it (`{d0[1], d1[1]}`).
class A32VecList extends Operand {
  final A32Vec first;
  final int count;
  final int stride;

  const A32VecList(this.first, this.count, [this.stride = 1]);

  /// The registers of the list.
  List<A32Vec> get regs => [
        for (var i = 0; i < count; i++)
          A32Vec(first.id + i * stride, first.sizeBits, first.elementIndex)
      ];

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is A32VecList &&
          other.first == first &&
          other.count == count &&
          other.stride == stride;

  @override
  int get hashCode => Object.hash(first, count, stride);

  @override
  String toString() => '{${regs.join(', ')}}';
}

// ===========================================================================
// Memory operand
// ===========================================================================

/// `arm::OffsetMode`.
enum A32OffsetMode {
  /// `[base, offset]` (`kFixed`).
  fixed,

  /// `[base, offset]!` (`kPreIndex`).
  preIndex,

  /// `[base], offset` (`kPostIndex`).
  postIndex,
}

/// AArch32 memory operand: `[base, #offset]`, `[base, +/-index, shift]` with
/// an offset mode, or a PC-relative [label].
class A32Mem extends BaseMem {
  @override
  final A32Gp? base;

  /// PC-relative target (`ldr r0, label`), or null.
  final Label? label;

  /// Immediate offset (or offset from [label]).
  final int offset;

  @override
  final A32Gp? index;

  /// `[base, -index]`: the index is subtracted.
  final bool indexSubtract;

  /// Shift of [index] (`[r0, r1, lsl #2]`).
  final A32Shift shift;

  /// Shift amount of [index].
  final int shiftAmount;

  final A32OffsetMode mode;

  /// Access size in bytes (0 = unspecified, only used by the formatter).
  @override
  final int size;

  /// `OperandSignature::kMemRegHomeFlag`: [base] is a virtual register whose
  /// stack slot (home) is addressed, rewritten by the register allocator
  /// (`new_stack()` areas and spill slots), as `A64Mem.regHome`.
  final bool regHome;

  const A32Mem.raw({
    this.base,
    this.label,
    this.offset = 0,
    this.index,
    this.indexSubtract = false,
    this.shift = A32Shift.lsl,
    this.shiftAmount = 0,
    this.mode = A32OffsetMode.fixed,
    this.size = 0,
    this.regHome = false,
  });

  /// `[base, #offset]`.
  const A32Mem(A32Gp this.base, [this.offset = 0])
      : label = null,
        index = null,
        indexSubtract = false,
        shift = A32Shift.lsl,
        shiftAmount = 0,
        mode = A32OffsetMode.fixed,
        size = 0,
        regHome = false;

  /// PC-relative address of [label] (plus [offset]).
  const A32Mem.label(Label this.label, [this.offset = 0])
      : base = null,
        index = null,
        indexSubtract = false,
        shift = A32Shift.lsl,
        shiftAmount = 0,
        mode = A32OffsetMode.fixed,
        size = 0,
        regHome = false;

  bool get isPreIndex => mode == A32OffsetMode.preIndex;
  bool get isPostIndex => mode == A32OffsetMode.postIndex;
  bool get isFixedOffset => mode == A32OffsetMode.fixed;
  bool get hasLabel => label != null;

  @override
  bool get hasBase => base != null;

  @override
  bool get hasIndex => index != null;

  @override
  int get displacement => offset;

  /// This operand with the offset mode [mode].
  A32Mem withMode(A32OffsetMode mode) => A32Mem.raw(
      base: base,
      label: label,
      offset: offset,
      index: index,
      indexSubtract: indexSubtract,
      shift: shift,
      shiftAmount: shiftAmount,
      mode: mode,
      size: size,
      regHome: regHome);

  /// `[base, offset]!`.
  A32Mem pre() => withMode(A32OffsetMode.preIndex);

  /// `[base], offset`.
  A32Mem post() => withMode(A32OffsetMode.postIndex);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is A32Mem &&
          other.base == base &&
          other.label == label &&
          other.offset == offset &&
          other.index == index &&
          other.indexSubtract == indexSubtract &&
          other.shift == shift &&
          other.shiftAmount == shiftAmount &&
          other.mode == mode &&
          other.regHome == regHome;

  @override
  int get hashCode => Object.hash(
      base, label, offset, index, indexSubtract, shift, shiftAmount, mode);

  @override
  String toString() {
    if (label != null) return '[$label${offset != 0 ? ', #$offset' : ''}]';
    final String rest;
    if (index != null) {
      final sh = shift == A32Shift.rrx
          ? ', rrx'
          : shiftAmount != 0
              ? ', ${shift.name} #$shiftAmount'
              : '';
      rest = '${indexSubtract ? '-' : ''}$index$sh';
    } else {
      rest = '#$offset';
    }
    return switch (mode) {
      A32OffsetMode.fixed =>
        index == null && offset == 0 ? '[$base]' : '[$base, $rest]',
      A32OffsetMode.preIndex => '[$base, $rest]!',
      A32OffsetMode.postIndex => '[$base], $rest',
    };
  }
}

// ===========================================================================
// Predefined registers and helpers
// ===========================================================================

const r0 = A32Gp(0);
const r1 = A32Gp(1);
const r2 = A32Gp(2);
const r3 = A32Gp(3);
const r4 = A32Gp(4);
const r5 = A32Gp(5);
const r6 = A32Gp(6);
const r7 = A32Gp(7);
const r8 = A32Gp(8);
const r9 = A32Gp(9);
const r10 = A32Gp(10);
const r11 = A32Gp(11);
const r12 = A32Gp(12);
const r13 = A32Gp(13);
const r14 = A32Gp(14);
const r15 = A32Gp(15);

/// Frame pointer of the AAPCS (`r11`).
const fp = A32Gp(11);

/// Intra-procedure-call scratch register (`r12`).
const ip = A32Gp(12);
const sp = A32Gp(A32Gp.kIdSp);
const lr = A32Gp(A32Gp.kIdLr);
const pc = A32Gp(A32Gp.kIdPc);

/// `gp(id)`.
A32Gp gp(int id) => A32Gp(id);

/// `s(id)`: a 32-bit VFP register.
A32Vec s(int id) => A32Vec.s(id);

/// `d(id)`: a 64-bit VFP/ASIMD register.
A32Vec d(int id) => A32Vec.d(id);

/// `q(id)`: a 128-bit ASIMD register.
A32Vec q(int id) => A32Vec.q(id);

const s0 = A32Vec.s(0);
const s1 = A32Vec.s(1);
const s2 = A32Vec.s(2);
const s3 = A32Vec.s(3);
const s4 = A32Vec.s(4);
const s5 = A32Vec.s(5);
const s6 = A32Vec.s(6);
const s7 = A32Vec.s(7);
const s8 = A32Vec.s(8);
const s9 = A32Vec.s(9);
const s10 = A32Vec.s(10);
const s11 = A32Vec.s(11);
const s12 = A32Vec.s(12);
const s13 = A32Vec.s(13);
const s14 = A32Vec.s(14);
const s15 = A32Vec.s(15);
const s16 = A32Vec.s(16);
const s17 = A32Vec.s(17);
const s18 = A32Vec.s(18);
const s19 = A32Vec.s(19);
const s20 = A32Vec.s(20);
const s21 = A32Vec.s(21);
const s22 = A32Vec.s(22);
const s23 = A32Vec.s(23);
const s24 = A32Vec.s(24);
const s25 = A32Vec.s(25);
const s26 = A32Vec.s(26);
const s27 = A32Vec.s(27);
const s28 = A32Vec.s(28);
const s29 = A32Vec.s(29);
const s30 = A32Vec.s(30);
const s31 = A32Vec.s(31);

const d0 = A32Vec.d(0);
const d1 = A32Vec.d(1);
const d2 = A32Vec.d(2);
const d3 = A32Vec.d(3);
const d4 = A32Vec.d(4);
const d5 = A32Vec.d(5);
const d6 = A32Vec.d(6);
const d7 = A32Vec.d(7);
const d8 = A32Vec.d(8);
const d9 = A32Vec.d(9);
const d10 = A32Vec.d(10);
const d11 = A32Vec.d(11);
const d12 = A32Vec.d(12);
const d13 = A32Vec.d(13);
const d14 = A32Vec.d(14);
const d15 = A32Vec.d(15);
const d16 = A32Vec.d(16);
const d17 = A32Vec.d(17);
const d18 = A32Vec.d(18);
const d19 = A32Vec.d(19);
const d20 = A32Vec.d(20);
const d21 = A32Vec.d(21);
const d22 = A32Vec.d(22);
const d23 = A32Vec.d(23);
const d24 = A32Vec.d(24);
const d25 = A32Vec.d(25);
const d26 = A32Vec.d(26);
const d27 = A32Vec.d(27);
const d28 = A32Vec.d(28);
const d29 = A32Vec.d(29);
const d30 = A32Vec.d(30);
const d31 = A32Vec.d(31);

const q0 = A32Vec.q(0);
const q1 = A32Vec.q(1);
const q2 = A32Vec.q(2);
const q3 = A32Vec.q(3);
const q4 = A32Vec.q(4);
const q5 = A32Vec.q(5);
const q6 = A32Vec.q(6);
const q7 = A32Vec.q(7);
const q8 = A32Vec.q(8);
const q9 = A32Vec.q(9);
const q10 = A32Vec.q(10);
const q11 = A32Vec.q(11);
const q12 = A32Vec.q(12);
const q13 = A32Vec.q(13);
const q14 = A32Vec.q(14);
const q15 = A32Vec.q(15);

/// `lsl #n`.
A32ShiftOp lsl(int n) => A32ShiftOp(A32Shift.lsl, n);

/// `lsr #n`.
A32ShiftOp lsr(int n) => A32ShiftOp(A32Shift.lsr, n);

/// `asr #n`.
A32ShiftOp asr(int n) => A32ShiftOp(A32Shift.asr, n);

/// `ror #n`.
A32ShiftOp ror(int n) => A32ShiftOp(A32Shift.ror, n);

/// `rrx`.
const rrx = A32ShiftOp(A32Shift.rrx);

/// `[base, #offset]`.
A32Mem ptr(A32Gp base, [int offset = 0]) => A32Mem(base, offset);

/// `[base, #offset]!`.
A32Mem ptrPre(A32Gp base, int offset) => A32Mem(base, offset).pre();

/// `[base], #offset`.
A32Mem ptrPost(A32Gp base, int offset) => A32Mem(base, offset).post();

/// `[base, +/-index{, shift #amount}]` (with [mode]).
A32Mem ptrIndex(A32Gp base, A32Gp index,
        {bool subtract = false,
        A32Shift shift = A32Shift.lsl,
        int amount = 0,
        A32OffsetMode mode = A32OffsetMode.fixed}) =>
    A32Mem.raw(
        base: base,
        index: index,
        indexSubtract: subtract,
        shift: shift,
        shiftAmount: amount,
        mode: mode);

/// `[base]!`: writeback of ASIMD structure loads and stores (the base is
/// advanced by the transfer size).
A32Mem ptrWriteback(A32Gp base) =>
    A32Mem.raw(base: base, mode: A32OffsetMode.preIndex);

/// The PC-relative address of [label].
A32Mem ptrLabel(Label label, [int offset = 0]) => A32Mem.label(label, offset);

/// `{regs...}`.
A32RegList regList(Iterable<A32Gp> regs) => A32RegList.of(regs);

/// `{first, ...}`: [count] consecutive registers (every second with
/// [stride] 2).
A32VecList vecList(A32Vec first, int count, [int stride = 1]) =>
    A32VecList(first, count, stride);
