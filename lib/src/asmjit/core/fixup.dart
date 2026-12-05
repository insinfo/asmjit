/// AsmJit offset formats.
///
/// Ported from asmjit/core/fixup.h (`OffsetType`, `OffsetFormat`).
library;

/// Offset format type, used by [OffsetFormat] (`OffsetType`).
abstract final class OffsetType {
  /// A value having `immBitCount` bits and shifted by `immBitShift`.
  static const int kSignedOffset = 0;

  /// An unsigned value having `immBitCount` bits and shifted by
  /// `immBitShift`.
  static const int kUnsignedOffset = 1;

  /// AArch64 ADR format of `[.|immlo:2|.....|immhi:19|.....]`.
  static const int kAArch64_ADR = 2;

  /// AArch64 ADRP format of `[.|immlo:2|.....|immhi:19|.....]` (4kB pages).
  static const int kAArch64_ADRP = 3;

  /// AArch32 THUMBv2 immediate encoding of 'ADR' instruction (12-bit payload
  /// and sign bit): `|.....|imm:1|..N.N|......|imm:3|....|imm:8|`.
  static const int kThumb32_ADR = 4;

  /// AArch32 THUMBv2 immediate encoding of 'BLX' instruction (23-bit
  /// immediate payload, multiplied by 4).
  static const int kThumb32_BLX = 5;

  /// AArch32 THUMBv2 immediate encoding of 'B' instruction without `<cond>`
  /// (24-bit immediate payload, multiplied by 2).
  static const int kThumb32_B = 6;

  /// AArch32 THUMBv2 immediate encoding of 'B' instruction with `<cond>`
  /// (20-bit immediate payload, multiplied by 2).
  static const int kThumb32_BCond = 7;

  /// AArch32 ADR instruction, which uses a standard 12-bit immediate
  /// encoding that is used by other ARM instructions.
  static const int kAArch32_ADR = 8;

  /// AArch32 signed offset that is similar to [kSignedOffset], however it
  /// uses absolute value of the offset and its sign is encoded in 23rd bit
  /// of the opcode: `|........|U.......|........|........|`.
  static const int kAArch32_U23_SignedOffset = 9;

  /// AArch32 offset format that encodes 8-bit offset as
  /// `|........|U.......|....|imm[7:4]|....|imm[3:0]|` in a 32-bit word.
  static const int kAArch32_U23_0To3At0_4To7At8 = 10;

  /// AArch32 offset format that encodes a signed 25-bit offset as
  /// `|.......|imm[0]|imm[24:1]|` in a 32-bit word.
  static const int kAArch32_1To24At0_0At24 = 11;

  // RISC-V offset formats (port additions: upstream has no RISC-V backend).
  // The bit positions are those of the RISC-V ISA manual; the immediate is
  // the byte offset (bit 0 discarded).

  /// RISC-V B-type branch, `imm[12|10:5]` at 31:25 and `imm[4:1|11]` at
  /// 11:7 of a 32-bit word.
  static const int kRISCV_BType = 32;

  /// RISC-V J-type jump (`jal`), `imm[20|10:1|11|19:12]` at 31:12.
  static const int kRISCV_JType = 33;

  /// RISC-V CB-type compressed branch (`c.beqz`, `c.bnez`), `imm[8|4:3]` at
  /// 12:10 and `imm[7:6|2:1|5]` at 6:2 of a 16-bit word.
  static const int kRISCV_CBType = 34;

  /// RISC-V CJ-type compressed jump (`c.j`),
  /// `imm[11|4|9:8|10|6|7|3:1|5]` at 12:2 of a 16-bit word.
  static const int kRISCV_CJType = 35;

  /// RISC-V `auipc` followed by an I-type instruction (`addi`, `jalr`, a
  /// load) that adds the low 12 bits: a 64-bit region whose offset is
  /// split as `%pcrel_hi` (rounded) and `%pcrel_lo`, both relative to the
  /// `auipc`.
  static const int kRISCV_AUIPC_IType = 36;

  /// Whether [type] is one of the RISC-V formats.
  static bool isRiscv(int type) =>
      type >= kRISCV_BType && type <= kRISCV_AUIPC_IType;
}

/// Provides information about formatting offsets, absolute addresses, or
/// their parts; used by `RelocEntry` and label fixups (`OffsetFormat`).
///
/// The region is the whole unit (usually an instruction) and the value is
/// the word inside it that is patched, at [valueOffset].
final class OffsetFormat {
  int _type = OffsetType.kSignedOffset;
  int _flags = 0;
  int _regionSize = 0;
  int _valueSize = 0;
  int _valueOffset = 0;
  int _immBitCount = 0;
  int _immBitShift = 0;
  int _immDiscardLsb = 0;

  /// Type of the offset ([OffsetType]).
  int type() => _type;

  /// Whether the offset is encoded as its absolute value with separate
  /// field(s) for its sign (AArch32 U/N fields) (`has_sign_bit()`).
  bool hasSignBit() =>
      _type == OffsetType.kThumb32_ADR ||
      _type == OffsetType.kAArch32_ADR ||
      _type == OffsetType.kAArch32_U23_SignedOffset ||
      _type == OffsetType.kAArch32_U23_0To3At0_4To7At8;

  /// Encoding flags.
  int flags() => _flags;

  /// Size of the region (instruction) where the offset is encoded.
  int regionSize() => _regionSize;

  /// Offset of the patched word relative to the start of the region.
  int valueOffset() => _valueOffset;

  /// Size of the patched word, in bytes (1, 2, 4, or 8).
  int valueSize() => _valueSize;

  /// Count of bits of the offset value in the patched word.
  int immBitCount() => _immBitCount;

  /// Bit-shift of the offset value in the patched word.
  int immBitShift() => _immBitShift;

  /// Number of least significant bits that must be zero and are not encoded.
  int immDiscardLsb() => _immDiscardLsb;

  /// Resets this offset format to a simple data value of [valueSize] bytes.
  void resetToSimpleValue(int type, int valueSize) {
    assert(valueSize <= 8);
    _type = type;
    _flags = 0;
    _regionSize = valueSize;
    _valueSize = valueSize;
    _valueOffset = 0;
    _immBitCount = valueSize * 8;
    _immBitShift = 0;
    _immDiscardLsb = 0;
  }

  void resetToImmValue(int type, int valueSize, int immBitShift,
      int immBitCount, int immDiscardLsb) {
    assert(valueSize <= 8);
    assert(immBitShift < valueSize * 8);
    assert(immBitCount <= 64);
    assert(immDiscardLsb <= 64);
    _type = type;
    _flags = 0;
    _regionSize = valueSize;
    _valueSize = valueSize;
    _valueOffset = 0;
    _immBitCount = immBitCount;
    _immBitShift = immBitShift;
    _immDiscardLsb = immDiscardLsb;
  }

  /// Sets the number of discarded least significant bits (upstream writes
  /// `_imm_discard_lsb` directly).
  void setImmDiscardLsb(int immDiscardLsb) => _immDiscardLsb = immDiscardLsb;

  void setRegion(int regionSize, int valueOffset) {
    _regionSize = regionSize;
    _valueOffset = valueOffset;
  }

  void setLeadingAndTrailingSize(int leadingSize, int trailingSize) {
    _regionSize = leadingSize + trailingSize + _valueSize;
    _valueOffset = leadingSize;
  }

  /// A copy of this format.
  OffsetFormat copy() => OffsetFormat()
    .._type = _type
    .._flags = _flags
    .._regionSize = _regionSize
    .._valueSize = _valueSize
    .._valueOffset = _valueOffset
    .._immBitCount = _immBitCount
    .._immBitShift = _immBitShift
    .._immDiscardLsb = _immDiscardLsb;
}
