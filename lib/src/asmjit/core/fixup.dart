/// AsmJit offset formats.
///
/// Ported from asmjit/core/fixup.h (`OffsetType`, `OffsetFormat`). The
/// AArch32/Thumb offset types are not ported: the port has no 32-bit ARM
/// backend.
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
