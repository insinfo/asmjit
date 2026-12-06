/// RISC-V 64 assembler.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. The
/// assembler mirrors upstream `a64::Assembler` (asmjit/arm/a64assembler.cpp
/// and arm/a64_assembler.dart): [RV64Assembler.emit] encodes an
/// instruction id with its operands (rv_emit.dart), labels are bound and
/// patched through the `CodeHolder` fixups (B, J, CB and CJ formats and the
/// `auipc` pairs of `la`/`call`/`tail`), absolute targets become
/// relocations unless the base address is known, and sections, `align()`
/// and the `embed*()` data come from `BaseAssembler`.
///
/// The sequences of the assembler (RISC-V Assembly Programmer's Manual):
///
/// - `li rd, imm`: any 64-bit constant, the sequence of LLVM
///   (rv_matint.dart);
/// - `la rd, target`: `auipc rd, %pcrel_hi(target)` +
///   `addi rd, rd, %pcrel_lo(target)` (`lla`: there is no GOT);
/// - `call target`: `auipc ra, ...` + `jalr ra, ...(ra)` (+-2GiB);
/// - `tail target`: `auipc t1, ...` + `jalr zero, ...(t1)`.
///
/// Compressed instructions: see rv_compress.dart (explicit `c_*()`, or any
/// equivalent base instruction with `EncodingOptions.kOptimizeForSize`).
library;

import '../core/assembler.dart';
import '../core/code_buffer.dart';
import '../core/code_holder.dart';
import '../core/emitter.dart';
import '../core/emitter_utils.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/fixup.dart';
import '../core/func.dart';
import '../core/globals.dart' show AlignMode;
import 'rv_compress.dart';
import 'rv_emit.dart';
import 'rv_emit_helper.dart';
import 'rv_emitter.dart';
import 'rv_formatter.dart';
import 'rv_inst_api.dart';
import 'rv_inst_db.g.dart';
import 'rv_matint.dart';
import 'rv_operand.dart';

/// RISC-V 64 (RV64GC) assembler.
class RV64Assembler extends BaseAssembler
    with RVEmitterExplicit<RV64Assembler> {
  /// Creates a RISC-V 64 assembler for [code] (whose environment should be
  /// `Arch.riscv64`).
  RV64Assembler(super.code);

  /// The target environment (`environment()`).
  @override
  Environment get environment => code.env;

  /// Emits the function prolog described by [frame] (`emit_prolog()`).
  @override
  AsmJitError emitProlog(FuncFrame frame) =>
      RVEmitHelper(this).emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  @override
  AsmJitError emitEpilog(FuncFrame frame) =>
      RVEmitHelper(this).emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  @override
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      RVEmitHelper(this).emitArgsAssignment(frame, args);

  late final RVEncoder _encoder = RVEncoder(code, currentSection);

  CodeBuffer get _buf => buffer;

  @override
  void onSectionChanged(Section section) => _encoder.section = section;

  bool get _compress =>
      (encodingOptions & EncodingOptions.kOptimizeForSize) != 0;

  /// Emits the instruction [instId] (an [RVInstId]) with [ops]: registers
  /// ([RVGp], [RVFp]), [RVMem], integers (or `Imm`), labels, CSR numbers,
  /// fence sets and an [RVRoundingMode].
  ///
  /// With [DiagnosticOptions.kValidateAssembler] the instruction is first
  /// validated by `rvValidate()`. An instruction that cannot be encoded
  /// throws [AsmJitException] with the error (`InvalidImmediate`,
  /// `InvalidPhysId`, `InvalidDisplacement`...), reported as upstream
  /// `EmitterUtils::log_instruction_failed()` does. With a logger, the
  /// instruction is logged in the syntax of rv_formatter.dart (the one
  /// actually encoded: a compressed form with `kOptimizeForSize`), a
  /// sequence (`li`, `call`...) as one line.
  void emit(int instId, List<Object> ops) {
    instructionCount++;
    String failed(AsmJitError err) => EmitterUtils.logInstructionFailed(
        this,
        err,
        (sb, flags) => RVFormatter.formatInstruction(
            sb, flags, this, code.env.arch, instId, ops));
    try {
      if ((diagnosticOptions & DiagnosticOptions.kValidateAssembler) != 0) {
        final err = rvValidate(instId, ops);
        if (err != AsmJitError.ok) throw AsmJitException(err, failed(err));
      }
      if (instId < 0 || instId >= kRVInstDb.length) {
        const err = AsmJitError.invalidInstruction;
        throw AsmJitException(err, failed(err));
      }
      final start = _buf.length;
      (int, List<Object>) logged;
      try {
        logged = kRVInstDb[instId].isMacro
            ? _emitMacro(instId, ops)
            : _emitInst(instId, ops, _compress);
      } on RVEmitError catch (e) {
        throw AsmJitException(e.error, failed(e.error));
      }
      if (logger == null) return;
      final (logId, logOps) = logged;
      EmitterUtils.logInstructionEmitted(
          this,
          (sb, flags) => RVFormatter.formatInstruction(
              sb, flags, this, code.env.arch, logId, logOps),
          _buf.bytes.sublist(start),
          0,
          0);
    } finally {
      resetInlineComment();
    }
  }

  /// Emits one instruction (its compressed equivalent if [compress] and
  /// there is one) and returns what was emitted.
  (int, List<Object>) _emitInst(int instId, List<Object> ops, bool compress) {
    final info = kRVInstDb[instId];
    if (compress && !info.isCompressed) {
      final formIndex = rvSelectForm(info, ops);
      if (formIndex >= 0) {
        final canonical = rvCanonicalOps(info, formIndex, ops);
        final base = info.isPseudo ? _expandAlias(instId, canonical) : null;
        for (final (cId, cOps) in rvCompressCandidates(
            base?.$1 ?? instId, base?.$2 ?? canonical)) {
          final cInfo = kRVInstDb[cId];
          final f = rvSelectForm(cInfo, cOps);
          if (f < 0) continue;
          final int word;
          try {
            word = _encoder.encode(cInfo, cInfo.forms[f], cOps,
                pc: _buf.length, dryRun: true);
          } on RVEmitError {
            continue;
          }
          _buf.emit16(word);
          return (cId, cOps);
        }
      }
    }
    _encoder.emit(instId, ops);
    return (instId, ops);
  }

  /// The base instruction of the alias [instId] with [ops] (`mv rd, rs` ->
  /// `addi rd, rs, 0`, as riscv-opcodes defines them), for the aliases whose
  /// base instruction has compressed forms; null for the others.
  (int, List<Object>)? _expandAlias(int instId, List<Object> ops) {
    switch (instId) {
      case RVInstId.kMv:
        return (RVInstId.kAddi, [ops[0], ops[1], 0]);
      case RVInstId.kNop:
        return (RVInstId.kAddi, const [zero, zero, 0]);
      case RVInstId.kRet:
        return (RVInstId.kJalr, const [zero, RVMem(ra)]);
      case RVInstId.kJr:
        return (RVInstId.kJalr, [zero, RVMem(ops[0] as RVGp)]);
      case RVInstId.kSext_w:
        return (RVInstId.kAddiw, [ops[0], ops[1], 0]);
      case RVInstId.kNeg:
        return (RVInstId.kSub, [ops[0], zero, ops[1]]);
      case RVInstId.kNegw:
        return (RVInstId.kSubw, [ops[0], zero, ops[1]]);
      case RVInstId.kZext_b:
        return (RVInstId.kAndi, [ops[0], ops[1], 0xFF]);
      case RVInstId.kNot:
        return (RVInstId.kXori, [ops[0], ops[1], -1]);
    }
    return null;
  }

  /// Emits the sequence [instId] (`li`, `la`, `call`, `tail`).
  (int, List<Object>) _emitMacro(int instId, List<Object> ops) {
    final info = kRVInstDb[instId];
    if (rvSelectForm(info, ops) < 0) {
      throw RVEmitError(AsmJitError.invalidInstruction,
          '${info.name}: no form takes (${ops.join(', ')})');
    }
    switch (instId) {
      case RVInstId.kLi:
        final rd = ops[0] as RVGp;
        Object src = zero;
        for (final (op, imm) in rvGenerateLoadImm(rvImmValue(ops[1]))) {
          final id = switch (op) {
            RVMatOp.lui => RVInstId.kLui,
            RVMatOp.addi => RVInstId.kAddi,
            RVMatOp.addiw => RVInstId.kAddiw,
            RVMatOp.slli => RVInstId.kSlli,
            RVMatOp.srli => RVInstId.kSrli,
            RVMatOp.xori => RVInstId.kXori,
          };
          _emitInst(
              id, op == RVMatOp.lui ? [rd, imm] : [rd, src, imm], _compress);
          src = rd;
        }
      case RVInstId.kLa:
        final rd = ops[0] as RVGp;
        _emitPcRelPair(rd, RVInstId.kAddi, (lo) => [rd, rd, lo], ops[1]);
      case RVInstId.kCall:
        _emitPcRelPair(ra, RVInstId.kJalr, (lo) => [ra, RVMem(ra, lo)], ops[0]);
      case RVInstId.kTail:
        _emitPcRelPair(
            t1, RVInstId.kJalr, (lo) => [zero, RVMem(t1, lo)], ops[0]);
    }
    return (instId, ops);
  }

  /// Emits `auipc tmp, hi` + [secondId] with the operands [second] of the
  /// low 12 bits, together adding the offset of [target] to the pc of the
  /// `auipc`.
  void _emitPcRelPair(RVGp tmp, int secondId,
      List<Object> Function(int lo) second, Object target) {
    final pc = _buf.length;
    int? disp;
    OffsetFormat format() => OffsetFormat()
      ..resetToImmValue(OffsetType.kRISCV_AUIPC_IType, 8, 0, 32, 0);

    if (rvIsLabel(target)) {
      final label = rvLabel(target);
      if (!label.isValid || label.id >= code.labelCount) {
        throw RVEmitError(AsmJitError.invalidLabel, 'Invalid label $label');
      }
      if (code.isLabelBoundTo(label, currentSection.id)) {
        disp = code.getLabelOffset(label)! - pc;
      } else {
        code.newFixup(label, currentSection.id, pc, 0, format());
      }
    } else if (rvIsImm(target)) {
      final address = rvImmValue(target);
      final baseAddress = code.baseAddress;
      if (baseAddress == null) {
        final re = code.newRelocEntry(RelocType.absToRel);
        re.sourceSectionId = currentSection.id;
        re.sourceOffset = pc;
        re.format = format();
        re.payload = address + 8;
      } else {
        disp = address - (baseAddress + pc);
      }
    } else {
      throw RVEmitError(
          AsmJitError.invalidInstruction, 'Invalid target $target');
    }

    var hi = 0, lo = 0;
    if (disp != null) {
      hi = (disp + 0x800) >> 12;
      if (hi != hi.toSigned(20)) {
        throw RVEmitError(AsmJitError.invalidDisplacement,
            'pc-relative offset $disp out of the +-2GiB range');
      }
      lo = disp - (hi << 12);
    }
    _encoder.emit(RVInstId.kAuipc, [tmp, hi & 0xFFFFF]);
    _encoder.emit(secondId, second(lo));
  }

  /// Aligns the current offset (`align()`): `nop` (`addi x0, x0, 0`) for
  /// code, preceded by one `c.nop` when the padding is not a multiple of 4
  /// (only after compressed instructions), as LLVM does; zeros for data.
  @override
  void align(AlignMode alignMode, int alignment) {
    var i = alignPadding(alignment);
    if (i == 0) return;
    switch (alignMode) {
      case AlignMode.code:
        if ((i & 1) != 0) {
          throw AsmJitException(
              AsmJitError.invalidState, 'Code alignment at an odd offset');
        }
        if ((i & 2) != 0) {
          _buf.emit16(0x0001); // c.nop
          i -= 2;
        }
        while (i >= 4) {
          _buf.emit32(0x00000013); // nop (addi x0, x0, 0)
          i -= 4;
        }
      case AlignMode.data:
      case AlignMode.zero:
        _buf.emitZeros(i);
    }
    logAlign(alignment);
  }
}
