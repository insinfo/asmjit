/// RISC-V integer constant materialization (the `li` pseudo-instruction).
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. The
/// sequence is the one LLVM emits for `li rd, imm` on RV64GC
/// (`RISCVMatInt::generateInstSeq()` of
/// llvm/lib/Target/RISCV/MCTargetDesc/RISCVMatInt.cpp, without the Zba, Zbb,
/// Zbs and Zbkb extensions), so the code is byte-identical to LLVM's (see
/// test/data/rv64_li.txt): `lui`/`addi(w)` for 32-bit values, otherwise the
/// value built from its most significant bits with `slli`/`addi` steps,
/// improved by trailing-zero shifts, a final `srli` for leading zeros or an
/// `xori -1` of the inverted value.
library;

/// An instruction of a constant materialization sequence.
enum RVMatOp { lui, addi, addiw, slli, srli, xori }

/// One step of the sequence: [op] with immediate [imm] (the first step
/// reads `x0`, the others the destination).
typedef RVMatInst = (RVMatOp op, int imm);

bool _isInt(int bits, int v) => v == v.toSigned(bits);
bool _isInt32(int v) => _isInt(32, v);
bool _isInt12(int v) => _isInt(12, v);

int _countTrailingZeros(int v) {
  if (v == 0) return 64;
  var n = 0;
  while ((v >> n) & 1 == 0) {
    n++;
  }
  return n;
}

int _countLeadingZeros(int v) {
  if (v == 0) return 64;
  var n = 0;
  while ((v >>> (63 - n)) & 1 == 0) {
    n++;
  }
  return n;
}

/// `generateInstSeqImpl()`.
void _generateImpl(int val, List<RVMatInst> res) {
  if (_isInt32(val)) {
    // v == 0                        : ADDI
    // v[0,12) != 0 && v[12,32) == 0 : ADDI
    // v[0,12) == 0 && v[12,32) != 0 : LUI
    // v[0,32) != 0                  : LUI+ADDI(W)
    final hi20 = ((val + 0x800) >> 12) & 0xFFFFF;
    final lo12 = val.toSigned(12);

    if (hi20 != 0) res.add((RVMatOp.lui, hi20));
    if (lo12 != 0 || hi20 == 0) {
      // ADDIW rather than ADDI only when necessary for correctness: when
      // the 32-bit sum overflows.
      var op = RVMatOp.addi;
      if (hi20 != 0 && !_isInt32((hi20 << 12).toSigned(32) + lo12)) {
        op = RVMatOp.addiw;
      }
      res.add((op, lo12));
    }
    return;
  }

  // The constant is processed from the least significant bits (12 at a
  // time, as ADDI sign extends) while the instructions are emitted from the
  // most significant ones, by recursion.
  final lo12 = val.toSigned(12);
  val = val - lo12;

  var shiftAmount = 0;

  // Val might now be valid for LUI without needing a shift.
  if (!_isInt32(val)) {
    shiftAmount = _countTrailingZeros(val);
    val >>= shiftAmount;

    // If the remaining bits don't fit in 12 bits, we might be able to reduce
    // the shift amount in order to use LUI which will zero the lower 12
    // bits.
    if (shiftAmount > 12 && !_isInt12(val) && _isInt32(val << 12)) {
      shiftAmount -= 12;
      val = val << 12;
    }
  }

  _generateImpl(val, res);

  // Skip shift if we were able to use LUI directly.
  if (shiftAmount != 0) res.add((RVMatOp.slli, shiftAmount));
  if (lo12 != 0) res.add((RVMatOp.addi, lo12));
}

/// `generateInstSeqLeadingZeros()`.
void _generateLeadingZeros(int val, List<RVMatInst> res) {
  final leadingZeros = _countLeadingZeros(val);
  var shiftedVal = val << leadingZeros;
  // Fill in the bits that will be shifted out with 1s. An example where
  // this helps is trailing one masks with 32 or more ones. This will
  // generate ADDI -1 and an SRLI.
  shiftedVal |= (1 << leadingZeros) - 1;

  var tmp = <RVMatInst>[];
  _generateImpl(shiftedVal, tmp);

  // Keep the new sequence if it is an improvement or the original is empty.
  if (tmp.length + 1 < res.length || res.isEmpty) {
    tmp.add((RVMatOp.srli, leadingZeros));
    res
      ..clear()
      ..addAll(tmp);
  }

  // Some cases can benefit from filling the lower bits with zeros instead.
  shiftedVal &= ~((1 << leadingZeros) - 1);
  tmp = [];
  _generateImpl(shiftedVal, tmp);

  if (tmp.length + 1 < res.length || res.isEmpty) {
    tmp.add((RVMatOp.srli, leadingZeros));
    res
      ..clear()
      ..addAll(tmp);
  }
}

/// The instruction sequence that loads the 64-bit [val] into a register
/// (`RISCVMatInt::generateInstSeq()` for RV64GC).
List<RVMatInst> rvGenerateLoadImm(int val) {
  var res = <RVMatInst>[];
  _generateImpl(val, res);

  // If the low 12 bits are non-zero, the first expansion may end with an
  // ADDI or ADDIW. If there are trailing zeros, try generating a sign
  // extended constant with no trailing zeros and use a final SLLI to
  // restore them.
  if ((val & 0xFFF) != 0 && (val & 1) == 0 && res.length >= 2) {
    final trailingZeros = _countTrailingZeros(val);
    final shiftedVal = val >> trailingZeros;
    // If we can use C.LI+C.SLLI instead of LUI+ADDI(W) prefer that since
    // it's more compressible.
    final isShiftedCompressible = _isInt(6, shiftedVal);
    final tmp = <RVMatInst>[];
    _generateImpl(shiftedVal, tmp);

    // Keep the new sequence if it is an improvement or the original is
    // empty.
    if (tmp.length + 1 < res.length ||
        (isShiftedCompressible && tmp.length + 1 == res.length)) {
      tmp.add((RVMatOp.slli, trailingZeros));
      res = tmp;
    }
  }

  // If we have a 1 or 2 instruction sequence this is the best we can do.
  if (res.length <= 2) return res;

  // If the lower 13 bits are something like 0x17ff, try to add 1 to change
  // the lower 13 bits to 0x1800. We can restore this with an ADDI of -1 at
  // the end of the sequence.
  if ((val & 0xFFF) != 0 && (val & 0x1800) == 0x1000) {
    final imm12 = -(0x800 - (val & 0xFFF));
    final adjustedVal = val - imm12;
    final tmp = <RVMatInst>[];
    _generateImpl(adjustedVal, tmp);

    if (tmp.length + 1 < res.length) {
      tmp.add((RVMatOp.addi, imm12));
      res = tmp;
    }
  }

  // If the constant is positive we might be able to generate a shifted
  // constant with no leading zeros and use a final SRLI to restore them.
  if (val > 0 && res.length > 2) {
    _generateLeadingZeros(val, res);
  }

  // If the constant is negative, trying inverting and using our trailing
  // zero optimizations. Use an XORI to invert the final value.
  if (val < 0 && res.length > 3) {
    final invertedVal = ~val;
    final tmp = <RVMatInst>[];
    _generateLeadingZeros(invertedVal, tmp);

    // Keep it if we found a sequence that is smaller after inverting.
    if (tmp.isNotEmpty && tmp.length + 1 < res.length) {
      tmp.add((RVMatOp.xori, -1));
      res = tmp;
    }
  }

  return res;
}
