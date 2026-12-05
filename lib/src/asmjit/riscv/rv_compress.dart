/// RISC-V compressed instruction selection.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend.
///
/// Policy: the assembler emits exactly the instruction it is given. A
/// compressed (RVC) instruction is emitted when it is requested explicitly
/// (`c_addi()`, `RVInstId.kC_addi`...), or, with
/// `EncodingOptions.kOptimizeForSize`, in place of a base instruction that
/// has an equivalent RVC form, as LLVM does when the C extension is enabled
/// (`-mattr=+c`; test/data/rv64_compress.txt is LLVM's output). The
/// equivalences are the expansions of the RVC chapter of the RISC-V ISA
/// manual, in the order of LLVM's `CompressPat`s
/// (llvm/lib/Target/RISCV/RISCVInstrInfoC.td). Branches and jumps
/// (`beq`/`bne`/`jal` with a target) are never compressed implicitly: their
/// offset is usually not known when they are emitted and asmjit does not
/// relax code. `kOptimizeForSize` requires a target with the C extension.
library;

import '../core/operand.dart';
import 'rv_emit.dart';
import 'rv_inst_db.g.dart';
import 'rv_operand.dart';

/// The RVC instructions equivalent to [instId] with [ops], in the order they
/// should be tried (each must still pass the operand checks of its
/// encoding: `x8`-`x15` registers, immediate ranges).
List<(int, List<Object>)> rvCompressCandidates(int instId, List<Object> ops) {
  bool reg(Object o, int id) => o is BaseReg && o.id == id;
  bool same(Object a, Object b) => a is BaseReg && b is BaseReg && a.id == b.id;
  bool immIs(Object o, int v) => rvIsImm(o) && rvImmValue(o) == v;
  RVMem? memAt(Object o) => o is RVMem ? o : null;

  switch (instId) {
    case RVInstId.kAddi:
      final [rd, rs1, imm] = ops;
      return [
        if (rs1 is RVGp && rs1.id == RVGp.kIdSp)
          (RVInstId.kC_addi4spn, [rd, rs1, imm]),
        if (reg(rd, 0) && reg(rs1, 0) && immIs(imm, 0)) (RVInstId.kC_nop, []),
        if (same(rd, rs1)) (RVInstId.kC_addi, [rd, imm]),
        if (reg(rs1, 0)) (RVInstId.kC_li, [rd, imm]),
        if (same(rd, rs1) && reg(rd, RVGp.kIdSp))
          (RVInstId.kC_addi16sp, [rd, imm]),
        if (immIs(imm, 0)) (RVInstId.kC_mv, [rd, rs1]),
      ];
    case RVInstId.kAddiw:
      final [rd, rs1, imm] = ops;
      return [
        if (same(rd, rs1)) (RVInstId.kC_addiw, [rd, imm]),
        // `addiw rd, x0, imm` = `addi rd, x0, imm` (`sext.w rd, zero`).
        if (reg(rs1, 0)) (RVInstId.kC_li, [rd, imm]),
      ];
    case RVInstId.kLui:
      return [(RVInstId.kC_lui, ops)];
    case RVInstId.kSlli:
    case RVInstId.kSrli:
    case RVInstId.kSrai:
    case RVInstId.kAndi:
      final [rd, rs1, imm] = ops;
      final c = switch (instId) {
        RVInstId.kSlli => RVInstId.kC_slli,
        RVInstId.kSrli => RVInstId.kC_srli,
        RVInstId.kSrai => RVInstId.kC_srai,
        _ => RVInstId.kC_andi,
      };
      return [
        if (same(rd, rs1)) (c, [rd, imm]),
      ];
    case RVInstId.kSub:
    case RVInstId.kSubw:
      final [rd, rs1, rs2] = ops;
      final c = instId == RVInstId.kSub ? RVInstId.kC_sub : RVInstId.kC_subw;
      return [
        if (same(rd, rs1)) (c, [rd, rs2]),
      ];
    case RVInstId.kXor:
    case RVInstId.kOr:
    case RVInstId.kAnd:
    case RVInstId.kAddw:
      // Commutative: `xor rd, rs, rd` too.
      final [rd, rs1, rs2] = ops;
      final c = switch (instId) {
        RVInstId.kXor => RVInstId.kC_xor,
        RVInstId.kOr => RVInstId.kC_or,
        RVInstId.kAnd => RVInstId.kC_and,
        _ => RVInstId.kC_addw,
      };
      return [
        if (same(rd, rs1)) (c, [rd, rs2]),
        if (same(rd, rs2)) (c, [rd, rs1]),
      ];
    case RVInstId.kAdd:
      final [rd, rs1, rs2] = ops;
      return [
        if (reg(rs1, 0)) (RVInstId.kC_mv, [rd, rs2]),
        if (reg(rs2, 0)) (RVInstId.kC_mv, [rd, rs1]),
        if (same(rd, rs1)) (RVInstId.kC_add, [rd, rs2]),
        if (same(rd, rs2)) (RVInstId.kC_add, [rd, rs1]),
      ];
    case RVInstId.kJalr:
      if (ops.length != 2) return const [];
      final [rd, mem] = ops;
      final m = memAt(mem);
      if (m == null || m.offset != 0) return const [];
      return [
        if (reg(rd, 0)) (RVInstId.kC_jr, [m.base]),
        if (reg(rd, RVGp.kIdRa)) (RVInstId.kC_jalr, [m.base]),
      ];
    case RVInstId.kEbreak:
      return [(RVInstId.kC_ebreak, const [])];
    case RVInstId.kLw:
    case RVInstId.kLd:
    case RVInstId.kFld:
    case RVInstId.kSw:
    case RVInstId.kSd:
    case RVInstId.kFsd:
      final (c, csp) = switch (instId) {
        RVInstId.kLw => (RVInstId.kC_lw, RVInstId.kC_lwsp),
        RVInstId.kLd => (RVInstId.kC_ld, RVInstId.kC_ldsp),
        RVInstId.kFld => (RVInstId.kC_fld, RVInstId.kC_fldsp),
        RVInstId.kSw => (RVInstId.kC_sw, RVInstId.kC_swsp),
        RVInstId.kSd => (RVInstId.kC_sd, RVInstId.kC_sdsp),
        _ => (RVInstId.kC_fsd, RVInstId.kC_fsdsp),
      };
      return [(c, ops), (csp, ops)];
  }
  return const [];
}
