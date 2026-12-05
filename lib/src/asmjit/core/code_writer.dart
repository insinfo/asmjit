/// AsmJit Code Writer
///
/// Minimal port of asmjit/core/codewriter.* that wraps a CodeHolder and
/// provides sequential byte emission.
// TODO concluir o port
import 'dart:typed_data';

import 'code_buffer.dart';
import 'code_holder.dart';
import 'fixup.dart';

class CodeWriter {
  final CodeHolder code;
  Section _section;

  CodeWriter(this.code) : _section = code.text;

  /// Current section.
  Section get section => _section;

  /// Switch to a different section.
  void setSection(Section section) {
    _section = section;
  }

  /// Current offset in the active section.
  int get offset => _section.buffer.length;

  /// Access to the active buffer.
  CodeBuffer get buffer => _section.buffer;

  /// Emits raw bytes into the active section.
  void emitBytes(List<int> bytes) => buffer.emitBytes(bytes);

  /// Emits a single byte.
  void emit8(int value) => buffer.emit8(value);

  /// Emits a 16-bit value.
  void emit16(int value) => buffer.emit16(value);

  /// Emits a 32-bit value.
  void emit32(int value) => buffer.emit32(value);

  /// Emits a 64-bit value.
  void emit64(int value) => buffer.emit64(value);

  /// Clears the active section buffer.
  void reset() => buffer.clear();
}

/// `CodeWriterUtils` (asmjit/core/codewriter.cpp): encodes offsets by an
/// [OffsetFormat].
abstract final class CodeWriterUtils {
  static int _lsbMask(int n) => n >= 64 ? -1 : (1 << n) - 1;

  /// `EmitterUtils::is_encodable_offset_32()`.
  static bool _isEncodableOffset32(int offset, int nBits) {
    final nRev = 32 - nBits;
    return ((offset << nRev).toSigned(32) >> nRev) == offset;
  }

  /// `EmitterUtils::is_encodable_offset_64()`.
  static bool _isEncodableOffset64(int offset, int nBits) {
    final nRev = 64 - nBits;
    return ((offset << nRev) >> nRev) == offset;
  }

  /// Encodes [offset64] by [format] into a 32-bit mask, or null when it is
  /// not encodable (`encode_offset32`).
  static int? encodeOffset32(int offset64, OffsetFormat format) {
    final bitCount = format.immBitCount();
    final bitShift = format.immBitShift();
    final discardLsb = format.immDiscardLsb();

    // Invalid offset (should not happen).
    if (bitCount == 0 || bitCount > format.valueSize() * 8) return null;

    int value;
    var u = 0;
    var unsignedLogic = format.type() == OffsetType.kUnsignedOffset;

    // First handle all offsets that use additional field for their sign and
    // the offset is encoded as its absolute value.
    if (format.hasSignBit()) {
      u = offset64 >= 0 ? 1 : 0;
      if (u == 0) offset64 = -offset64;
      unsignedLogic = true;
    }

    if (unsignedLogic) {
      if (discardLsb != 0) {
        assert(discardLsb <= 32);
        if ((offset64 & _lsbMask(discardLsb)) != 0) return null;
        offset64 = offset64 >>> discardLsb;
      }
      value = offset64 & _lsbMask(bitCount) & 0xFFFFFFFF;
      if (value != offset64) return null;
    } else {
      // The rest of OffsetType options are all signed.
      if (discardLsb != 0) {
        assert(discardLsb <= 32);
        if ((offset64 & _lsbMask(discardLsb)) != 0) return null;
        offset64 >>= discardLsb;
      }
      if (offset64 != offset64.toSigned(32)) return null;
      value = offset64.toSigned(32);
      if (!_isEncodableOffset32(value, bitCount)) return null;
      value &= 0xFFFFFFFF;
    }

    switch (format.type()) {
      case OffsetType.kSignedOffset:
      case OffsetType.kUnsignedOffset:
        return ((value & _lsbMask(bitCount)) << bitShift) & 0xFFFFFFFF;
      // Opcode: {.....|imm:1|..N.N|......|imm:3|....|imm:8}
      case OffsetType.kThumb32_ADR:
        if (format.valueSize() != 4 || bitCount != 12 || bitShift != 0) {
          return null;
        }
        final imm8 = value & 0x00FF;
        final imm3 = (value & 0x0700) << (12 - 8);
        final imm1 = (value & 0x0800) << (26 - 11);
        final n = u ^ 1;
        return imm8 | imm3 | imm1 | (n << 21) | (n << 23);
      // Opcode: {....|.|imm[22]|imm[19:10]|..|ja|.|jb|imm[9:0]|.}
      case OffsetType.kThumb32_BLX:
      // Opcode: {....|.|imm[23]|imm[20:11]|..|ja|.|jb|imm[10:0]}
      case OffsetType.kThumb32_B:
        if (format.valueSize() != 4) return null;
        // The calculation of BLX is the same as `B`, but the first LSB bit
        // must be zero, so account for that.
        if (format.type() == OffsetType.kThumb32_BLX) {
          value = (value << 1) & 0xFFFFFFFF;
        }
        final ia = value & 0x0007FF;
        final ib = (value & 0x1FF800) << (16 - 11);
        final ic = (value & 0x800000) << (26 - 23);
        final ja = ((~value >> 23) ^ (value >> 22)) & 1;
        final jb = ((~value >> 23) ^ (value >> 21)) & 1;
        return ia | ib | ic | (ja << 14) | (jb << 11);
      // Opcode: {....|.|imm[19]|....|imm[16:11]|..|ja|.|jb|imm[10:0]}
      case OffsetType.kThumb32_BCond:
        if (format.valueSize() != 4 || bitCount != 20 || bitShift != 0) {
          return null;
        }
        final ia = value & 0x0007FF;
        final ib = (value & 0x01F800) << (16 - 11);
        final ic = (value & 0x080000) << (26 - 19);
        final ja = ((~value >> 19) ^ (value >> 22)) & 1;
        final jb = ((~value >> 19) ^ (value >> 21)) & 1;
        return ia | ib | ic | (ja << 14) | (jb << 11);
      case OffsetType.kAArch32_ADR:
        final encodedImm = _encodeAArch32Imm(value);
        if (encodedImm == null) return null;
        return ((1 << 22) << u) | (encodedImm << bitShift);
      case OffsetType.kAArch32_U23_SignedOffset:
        return ((value << bitShift) | (u << 23)) & 0xFFFFFFFF;
      case OffsetType.kAArch32_U23_0To3At0_4To7At8:
        if (format.valueSize() != 4 || bitCount != 8 || bitShift != 0) {
          return null;
        }
        final immLo = value & 0x0F;
        final immHi = (value & 0xF0) << (8 - 4);
        return immLo | immHi | (u << 23);
      case OffsetType.kAArch32_1To24At0_0At24:
        if (format.valueSize() != 4 || bitCount != 25 || bitShift != 0) {
          return null;
        }
        final immLo = (value & 0x0000001) << 24;
        final immHi = (value & 0x1FFFFFE) >> 1;
        return immLo | immHi;
      case OffsetType.kAArch64_ADR:
      case OffsetType.kAArch64_ADRP:
        // Sanity checks.
        if (format.valueSize() != 4 || bitCount != 21 || bitShift != 5) {
          return null;
        }
        final immLo = value & 0x3;
        final immHi = (value >>> 2) & _lsbMask(19);
        return (immLo << 29) | (immHi << 5);
      case OffsetType.kRISCV_BType:
      case OffsetType.kRISCV_JType:
      case OffsetType.kRISCV_CBType:
      case OffsetType.kRISCV_CJType:
        return _encodeRiscv(format.type(), value << discardLsb);
      default:
        return null;
    }
  }

  /// Scatters the byte offset [off] of a RISC-V branch or jump into its
  /// instruction word (the ranges were checked by the caller).
  static int _encodeRiscv(int type, int off) {
    int bits(int hi, int lo) => (off >> lo) & _lsbMask(hi - lo + 1);
    switch (type) {
      case OffsetType.kRISCV_BType:
        return bits(12, 12) << 31 |
            bits(10, 5) << 25 |
            bits(4, 1) << 8 |
            bits(11, 11) << 7;
      case OffsetType.kRISCV_JType:
        return bits(20, 20) << 31 |
            bits(10, 1) << 21 |
            bits(11, 11) << 20 |
            bits(19, 12) << 12;
      case OffsetType.kRISCV_CBType:
        return bits(8, 8) << 12 |
            bits(4, 3) << 10 |
            bits(7, 6) << 5 |
            bits(2, 1) << 3 |
            bits(5, 5) << 2;
      default: // kRISCV_CJType
        return bits(11, 11) << 12 |
            bits(4, 4) << 11 |
            bits(9, 8) << 9 |
            bits(10, 10) << 8 |
            bits(6, 6) << 7 |
            bits(7, 7) << 6 |
            bits(3, 1) << 3 |
            bits(5, 5) << 2;
    }
  }

  /// Encodes [offset64] as `auipc` + I-type (`kRISCV_AUIPC_IType`): the
  /// rounded high 20 bits into the `auipc` (bits 31:12) and the signed low
  /// 12 bits into the immediate of the next instruction (bits 63:52), or
  /// null when the offset is out of the +-2GiB range.
  static int? _encodeRiscvAuipcPair(int offset64) {
    final hi = (offset64 + 0x800) >> 12;
    if (hi != hi.toSigned(20)) return null;
    final lo = offset64 - (hi << 12);
    return (hi & 0xFFFFF) << 12 | (lo & 0xFFF) << 52;
  }

  /// `arm::Utils::encode_aarch32_imm()` (asmjit/arm/armutils.h): the 12-bit
  /// ARM modified immediate (`rot:4|imm8`) of [imm], or null.
  static int? _encodeAArch32Imm(int imm) {
    if (imm < 0 || imm > 0xFFFFFFFF) return null;
    var v = imm;
    var r = 0;
    if (v <= 0xFF) return v;
    int ror(int x, int n) =>
        n == 0 ? x : ((x >>> n) | (x << (32 - n))) & 0xFFFFFFFF;
    // Rotate if there are bits on both ends (LSB and MSB) (otherwise we would
    // not be able to calculate the rotation with ctz).
    if ((v & 0xFF0000FF) != 0) {
      v = ror(v, 16);
      r = 16;
    }
    var tz = 0;
    while (tz < 32 && (v >> tz) & 1 == 0) {
      tz++;
    }
    final n = tz & ~1;
    r = (r - n) & 0x1E;
    v = ror(v, n);
    if (v > 0xFF) return null;
    return v | (r << 7);
  }

  /// Encodes [offset64] by [format] into a 64-bit mask, or null when it is
  /// not encodable (`encode_offset64`).
  static int? encodeOffset64(int offset64, OffsetFormat format) {
    if (format.type() == OffsetType.kRISCV_AUIPC_IType) {
      return format.valueSize() == 8 ? _encodeRiscvAuipcPair(offset64) : null;
    }
    final bitCount = format.immBitCount();
    final discardLsb = format.immDiscardLsb();

    if (bitCount == 0 || bitCount > format.valueSize() * 8) return null;

    int value;
    if (format.type() == OffsetType.kUnsignedOffset) {
      if (discardLsb != 0) {
        assert(discardLsb <= 32);
        if ((offset64 & _lsbMask(discardLsb)) != 0) return null;
        offset64 = offset64 >>> discardLsb;
      }
      value = offset64 & _lsbMask(bitCount);
      if (value != offset64) return null;
    } else {
      if (discardLsb != 0) {
        assert(discardLsb <= 32);
        if ((offset64 & _lsbMask(discardLsb)) != 0) return null;
        offset64 >>= discardLsb;
      }
      if (!_isEncodableOffset64(offset64, bitCount)) return null;
      value = offset64;
    }

    switch (format.type()) {
      case OffsetType.kSignedOffset:
      case OffsetType.kUnsignedOffset:
        return (value & _lsbMask(bitCount)) << format.immBitShift();
      default:
        return null;
    }
  }

  /// ORs [offset64] encoded by [format] into the region of [buffer] that
  /// starts at [at] (`write_offset`). Returns false if not encodable.
  static bool writeOffset(
      CodeBuffer buffer, int at, int offset64, OffsetFormat format) {
    // Offset the destination by ValueOffset so it points to the patched
    // word instead of the beginning of the patched region.
    at += format.valueOffset();

    switch (format.valueSize()) {
      case 1:
        final mask = encodeOffset32(offset64, format);
        if (mask == null) return false;
        buffer.patch8(at, buffer[at] | mask);
        return true;
      case 2:
        final mask = encodeOffset32(offset64, format);
        if (mask == null) return false;
        buffer.patch16(at, buffer.byteData.getUint16(at, Endian.little) | mask);
        return true;
      case 4:
        final mask = encodeOffset32(offset64, format);
        if (mask == null) return false;
        buffer.write32At(at, buffer.read32At(at) | mask);
        return true;
      case 8:
        final mask = encodeOffset64(offset64, format);
        if (mask == null) return false;
        buffer.patch64(at, buffer.byteData.getUint64(at, Endian.little) | mask);
        return true;
      default:
        return false;
    }
  }
}
