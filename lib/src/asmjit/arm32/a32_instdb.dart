/// AArch32 (A32) instruction database: the types of the tables that
/// tool/gen_a32_db.dart generates from upstream's `db/isa_aarch32.json`
/// into a32_inst_db.g.dart.
///
/// **No upstream counterpart**: upstream asmjit has the database
/// (`isa_aarch32.json` and its parser `db/aarch32.js`) but no AArch32
/// backend. An instruction form is the A32 encoding of one database entry:
/// its fixed opcode bits, the opcode fields (`cond`, `Rd`, `'Vd`, `imm:12`...
/// with their bit positions, as `aarch32.js` computes them) and the
/// operands bound to the fields. The encoder (a32_emit.dart) is a generic
/// interpreter of these forms.
library;

/// Operand kinds of an instruction form ([A32OpSpec.kind]).
abstract final class A32OpKind {
  /// General purpose register (`Rd`, `Rn!=PC`...).
  static const int kGp = 1;

  /// List of general purpose registers (`RdList`, `RsList`).
  static const int kGpList = 2;

  /// 32-bit VFP register (`Sd`).
  static const int kVecS = 3;

  /// 64-bit register (`Dd`).
  static const int kVecD = 4;

  /// 128-bit register (`Vd`, a Q register).
  static const int kVecQ = 5;

  /// List of consecutive S registers (`SdList` of VLDM/VPUSH).
  static const int kVecSList = 6;

  /// List of consecutive D registers (`DdList` of VLDM/VPUSH).
  static const int kVecDList = 7;

  /// Structure list of [A32OpSpec.count] D registers (`2x{Dd<=30}+`).
  static const int kVecNList = 8;

  /// Immediate (`#immZ`, `#immA`, `#lsb`...).
  static const int kImm = 9;

  /// The immediate zero (`#zero`).
  static const int kZero = 10;

  /// PC-relative target (`#relS*4`, `#relA`).
  static const int kRel = 11;

  /// Shift by an immediate (`{sop #n}`, `{ror #n}`...).
  static const int kShiftImm = 12;

  /// Shift by a register (`sop Rs`).
  static const int kShiftReg = 13;

  /// Memory operand.
  static const int kMem = 14;

  /// Coprocessor register number (`Cn`, `Cm`: `c0`..`c15`).
  static const int kCReg = 15;

  /// Coprocessor number (`#CP`: `p0`..`p15`).
  static const int kCoproc = 16;
}

/// Register restrictions of an operand ([A32OpSpec.restrict]).
abstract final class A32Restrict {
  static const int kNone = 0;

  /// `!=value` (`Rd!=PC`).
  static const int kNe = 1;

  /// `==value` (`Rn==PC`).
  static const int kEq = 2;

  /// `<=value` (`Dm<=07`).
  static const int kLe = 3;

  /// `!=XX`: neither SP nor PC (`Rm!=XX` of ASIMD structure loads).
  static const int kNotSpPc = 4;

  /// `!=<operand>`: differs from the operand [A32OpSpec.restrictValue]
  /// (`Rd2!=Rd`).
  static const int kNeOp = 5;
}

/// Shift kinds of a shift operand ([A32OpSpec.shiftKind]).
abstract final class A32ShiftKind {
  /// `sop`: LSL, LSR, ASR, ROR or RRX.
  static const int kAny = 0;
  static const int kLsl = 1;
  static const int kAsr = 2;
  static const int kRor = 3;

  /// `lsl_or_asr`.
  static const int kLslOrAsr = 4;
}

/// Offset modes of a memory operand ([A32OpSpec.memModes]).
abstract final class A32MemModes {
  /// `[base, offset]`.
  static const int kFixed = 0x1;

  /// `[base, offset]!`.
  static const int kPre = 0x2;

  /// `[base], offset`.
  static const int kPost = 0x4;
}

/// Flags of an operand ([A32OpSpec.flags]).
abstract final class A32OpFlags {
  /// `{optional}`.
  static const int kOptional = 0x01;

  /// `[#i]`: the register (or every register of the list) has an element
  /// index, bound to the field `i`.
  static const int kElement = 0x02;

  /// `+`: the register follows the previous register operand (`Rd2+`).
  static const int kConsecutive = 0x04;

  /// The single register of `push`/`pop` (`Rd!=SP`), written as a list
  /// (`pop {r4}`).
  static const int kSingleList = 0x08;

  /// The base register of a memory operand accepts PC (and a label).
  static const int kMemPcRel = 0x10;

  /// `+/-Rm`: the index register of a memory operand may be subtracted.
  static const int kMemIndexSigned = 0x20;

  /// `#+/-off`: the offset of a memory operand may be negative.
  static const int kMemOffsetSigned = 0x40;

  /// The memory operand has a shifted index (`{sop #n}`).
  static const int kMemIndexShift = 0x80;

  /// `#off==N<<sz`: the fixed offset is [A32OpSpec.memFixed] times the
  /// element size.
  static const int kMemFixedBySize = 0x100;

  /// A shift amount of LSR/ASR (`asr r0, r1, #32`): 1..32, 32 encoded as 0.
  static const int kImmShift32 = 0x200;

  /// A shift amount of ROR: 1..31 (`ror #0` is RRX).
  static const int kImmNonZero = 0x400;
}

/// An operand of an instruction form.
final class A32OpSpec {
  /// [A32OpKind].
  final int kind;

  /// The opcode field the operand is written to ([A32Field]), or -1.
  final int field;

  /// [A32OpFlags].
  final int flags;

  /// [A32Restrict] of a register (or of the base register of a memory
  /// operand).
  final int restrict;

  /// The value of [restrict].
  final int restrictValue;

  /// Register count of [A32OpKind.kVecNList].
  final int count;

  /// Register stride of [A32OpKind.kVecNList] (1 for `+`, 2 for `++`).
  final int stride;

  /// [A32ShiftKind] of a shift (or of the index shift of a memory operand).
  final int shiftKind;

  /// Name of an immediate operand (`immA`, `relS`, `fbits`...).
  final String name;

  /// Scale of a PC-relative target (`#relS*4`).
  final int scale;

  /// Index register field of a memory operand, or -1.
  final int memIndexField;

  /// [A32Restrict] of the index register (`Rm!=PC`, `Rm!=XX`).
  final int memIndexRestrict;

  /// Offset field of a memory operand (`off`), or -1.
  final int memOffsetField;

  /// Offset multiplier (`#+/-off*4`).
  final int memOffsetMul;

  /// Fixed post-index offset of ASIMD structure loads (`#off==16`), or 0.
  final int memFixed;

  /// [A32MemModes] of a memory operand.
  final int memModes;

  const A32OpSpec(
    this.kind, {
    this.field = -1,
    this.flags = 0,
    this.restrict = A32Restrict.kNone,
    this.restrictValue = 0,
    this.count = 0,
    this.stride = 1,
    this.shiftKind = A32ShiftKind.kAny,
    this.name = '',
    this.scale = 1,
    this.memIndexField = -1,
    this.memIndexRestrict = A32Restrict.kNone,
    this.memOffsetField = -1,
    this.memOffsetMul = 1,
    this.memFixed = 0,
    this.memModes = A32MemModes.kFixed,
  });

  bool get isOptional => (flags & A32OpFlags.kOptional) != 0;
  bool get hasElement => (flags & A32OpFlags.kElement) != 0;
}

/// Immediate functions of a form ([A32Form.immFn]): the `imm` attribute of
/// the database (`"imm": "VecShiftNImm(sz, n)"`), computed from the operands
/// by the encoder.
abstract final class A32ImmFn {
  static const int kNone = 0;
  static const int kGpListImm = 1;
  static const int kVecSListImm = 2;
  static const int kVecDListImm = 3;
  static const int kBfcBfiImm = 4;
  static const int kSbfxUbfxImm = 5;
  static const int kSsatImm = 6;
  static const int kSsat16Imm = 7;
  static const int kRor8Imm = 8;
  static const int kVecVFPImm = 9;
  static const int kVecBicOrrImm = 10;
  static const int kVecMovImm = 11;
  static const int kVecShiftNImm = 12;
  static const int kVecShiftPImm = 13;
  static const int kVecShiftNarrowImm = 14;
  static const int kVecFBitsVFP = 15;
  static const int kVecFBitsASIMD = 16;
  static const int kVecRot1Imm = 17;
  static const int kVecRot2Imm = 18;
}

/// How the data type of a form is written ([A32Form.dtStyle]).
abstract final class A32DtStyle {
  /// No data type (`vand`, `vmov r0, s1`).
  static const int kNone = 0;

  /// The data type as is (`vabd.s16`, `vadd.f32`).
  static const int kExact = 1;

  /// Sign agnostic integer (`vadd.i16`): signed and unsigned integer types
  /// are written `i<n>` (other types as is).
  static const int kInt = 2;

  /// Size only (`vld1.16`, `vext.8`).
  static const int kSize = 3;
}

/// Flags of a form ([A32Form.flags]).
abstract final class A32FormFlags {
  /// The opcode has the `cond` field (otherwise it is unconditional).
  static const int kCond = 0x0001;

  /// The `S` suffix (flags are updated).
  static const int kSetFlags = 0x0002;

  /// The `U` field is the signedness of the data type (not the sign of an
  /// offset).
  static const int kDtU = 0x0004;

  /// The `P` field is set by a polynomial data type (`vmul.p8`).
  static const int kDtP = 0x0008;

  /// The `P` field is the offset mode of the memory operand (0 for
  /// post-index).
  static const int kMemP = 0x0010;

  /// The `W` field is the offset mode of the memory operand (1 for
  /// pre-index, the writeback `!`).
  static const int kMemW = 0x0100;

  /// The form is an alias of another instruction (`aliasOf`).
  static const int kAlias = 0x0020;

  /// The form is a pseudo instruction (`pseudoOf`): it encodes another
  /// instruction.
  static const int kPseudo = 0x0040;

  /// The form is not in isa_aarch32.json: it comes from the documented
  /// supplement of tool/gen_a32_db.dart.
  static const int kSupplement = 0x0080;
}

/// Offset formats of the PC-relative forms ([A32Form.relFormat]), the
/// AArch32 `OffsetType`s of asmjit/core/fixup.h.
abstract final class A32RelFormat {
  static const int kNone = 0;

  /// `b`/`bl` (`relS:24`, scaled by 4): `kSignedOffset`.
  static const int kBranch24 = 1;

  /// `blx #rel` (`relS[0]|relS[24:1]`): `kAArch32_1To24At0_0At24`.
  static const int kBlx = 2;

  /// `adr` (`relA:12`): `kAArch32_ADR`.
  static const int kAdr = 3;

  /// `ldr Rd, [pc, #+/-off]` (`U|...|off:12`): `kAArch32_U23_SignedOffset`.
  static const int kU23Off12 = 4;

  /// `ldrd`/`ldrh` (`U|...|off:4|....|off:4`):
  /// `kAArch32_U23_0To3At0_4To7At8`.
  static const int kU23Off8Split = 5;

  /// `vldr` (`U|...|off:8`, scaled by 4 or 2): `kAArch32_U23_SignedOffset`.
  static const int kU23Off8 = 6;
}

/// An A32 instruction form.
final class A32Form {
  /// The instruction id ([A32InstId]).
  final int instId;

  /// The fixed bits of the opcode.
  final int opcode;

  /// The field occurrences of the opcode: `field | bit << 8 | from << 16 |
  /// size << 24` (bits `from..from+size-1` of the field value are written
  /// at bit `bit`).
  final List<int> fields;

  /// The operands.
  final List<A32OpSpec> ops;

  /// [A32FormFlags].
  final int flags;

  /// Bit `A32DataType.value` set: the data type is accepted (bit 0: no
  /// data type).
  final int dtMask;

  /// Same as [dtMask] for the second data type.
  final int dt2Mask;

  /// [A32DtStyle] of the data type.
  final int dtStyle;

  /// [A32ImmFn].
  final int immFn;

  /// Operand of [immFn] (index in [ops]), or -1.
  final int immOp0;

  /// Second operand of [immFn], or -1.
  final int immOp1;

  /// Constant argument of [immFn] (`VecMovImm(sz, 1, ...)` inverts).
  final int immConst;

  /// [A32RelFormat] of a PC-relative operand.
  final int relFormat;

  /// Scale of the offset of a PC-relative memory operand (`vldr`).
  final int relScale;

  /// CPU extensions of the form (database `ext`), space separated.
  final String ext;

  /// The database signature (`vadd.x8-64 Dd, Dn, Dm`).
  final String signature;

  const A32Form(this.instId, this.opcode, this.fields, this.ops,
      {this.flags = 0,
      this.dtMask = 1,
      this.dt2Mask = 1,
      this.dtStyle = A32DtStyle.kNone,
      this.immFn = A32ImmFn.kNone,
      this.immOp0 = -1,
      this.immOp1 = -1,
      this.immConst = 0,
      this.relFormat = A32RelFormat.kNone,
      this.relScale = 1,
      this.ext = '',
      this.signature = ''});

  bool get hasCond => (flags & A32FormFlags.kCond) != 0;

  /// Whether the data type [dtValue] (`A32DataType.value`) is accepted.
  bool acceptsDt(int dtValue) => (dtMask >> dtValue) & 1 != 0;

  /// Whether the second data type [dtValue] is accepted.
  bool acceptsDt2(int dtValue) => (dt2Mask >> dtValue) & 1 != 0;
}
