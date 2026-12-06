/// The RISC-V 64 `EmitHelper`: register moves, loads and stores, argument
/// moves, prolog and epilog.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. This
/// mirrors upstream `a64::EmitHelper` (asmjit/arm/a64emithelper.cpp,
/// arm/a64_emit_helper.dart): [RVEmitHelper.emitRegMove] (`emit_reg_move()`),
/// [RVEmitHelper.emitArgMove] (`emit_arg_move()`), the shared
/// `emit_args_assignment()` of core/emit_helper.dart, and
/// [RVEmitHelper.emitProlog] / [RVEmitHelper.emitEpilog].
///
/// The frame (`FuncFrame.finalize()` with `ArchTraits.riscv64`) has the
/// callee-saved registers at its top, in the order of GCC and LLVM: `ra` at
/// CFA-8, `s0` at CFA-16, the other GP registers by id below them, then
/// the FP registers by id; the frame pointer `s0` (when preserved) points
/// to the CFA (`FuncFrame.saOffsetFromSa` is 0). The prolog allocates the
/// frame with a single `addi sp, sp, -size` when it fits 12 bits (as clang
/// does), otherwise first the save area and then the rest (`li t0` + `sub`
/// beyond 2048 bytes), aligning `sp` with `andi` for a dynamic alignment
/// (which requires the frame pointer).
///
/// Loads and stores whose offset does not fit 12 bits are emitted with
/// `lui scratch, hi` + `add scratch, scratch, base` + the access at `lo`
/// ([RVEmitHelper.scratchId], `t6` by default; `RVRAPass` reserves it for
/// large frames).
library;

import '../core/arch.dart';
import '../core/builder.dart' as ir;
import '../core/emit_helper.dart';
import '../core/emitter.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/operand.dart';
import '../core/reg_type.dart';
import '../core/type.dart';
import 'rv_emitter.dart';
import 'rv_inst_db.g.dart';
import 'rv_operand.dart';

/// The RISC-V register of [type] with [id] (`Reg(signature, id)`): an
/// [RVGp] for the GP types, an [RVFp] for the vector (FP) types.
BaseReg rvRegOf(RegType type, int id) => switch (type) {
      RegType.gp8Lo || RegType.gp16 || RegType.gp32 || RegType.gp64 => RVGp(id),
      RegType.vec16 || RegType.vec32 || RegType.vec64 => RVFp(id),
      _ => throw AsmJitException(
          AsmJitError.invalidRegType, 'no RISC-V register of type $type'),
    };

/// Converts the neutral operands of the emit helpers ([RegOperand],
/// [MemOperand], `int`) to RISC-V operands.
Object rvEmitHelperOperandOf(Object op) {
  if (op is RegOperand) return rvRegOf(op.regType, op.regId);
  if (op is MemOperand) {
    if (op.hasIndex) {
      throw AsmJitException(
          AsmJitError.invalidAddressIndex, 'RISC-V has no indexed addressing');
    }
    final base = RVGp(op.baseId);
    return op.regHome ? RVMem.regHome(base, op.offset) : RVMem(base, op.offset);
  }
  return op;
}

/// [EmitHelperTarget] of a RISC-V emitter (`BaseEmitter`): an assembler, a
/// builder or a compiler (at its cursor), through `emit()` of the typed
/// instruction API ([RVEmitterExplicit]).
class RVEmitterTarget implements EmitHelperTarget {
  final RVEmitterExplicit emitter;

  RVEmitterTarget(this.emitter);

  @override
  Environment get environment => emitter.environment;

  @override
  Arch get arch => environment.arch;

  @override
  RegType get gpRegType => RegType.gp64;

  @override
  void setInlineComment(String? comment) {
    final Object e = emitter;
    if (e is ir.BaseBuilder) {
      e.setInlineComment(comment);
    } else if (e is BaseEmitter) {
      e.inlineComment = comment;
    }
  }

  @override
  AsmJitError emit(int instId, List<Object> operands) {
    emitter
        .emit(instId, [for (final op in operands) rvEmitHelperOperandOf(op)]);
    return AsmJitError.ok;
  }
}

/// One register of the save area: its group, id and distance below the
/// top of the frame (the CFA): 8 for `ra`, 16 for `s0`...
class _RVSavedReg {
  final RegGroup group;
  final int id;
  final int below;
  const _RVSavedReg(this.group, this.id, this.below);
}

/// The save area of the prolog and epilog (the role of upstream's
/// `PrologEpilogInfo` of the AArch64 emit helper): `ra`, `s0`, the other
/// saved GP registers by id, then the saved FP registers by id, from the
/// top of the area down.
class _RVPrologEpilogInfo {
  final List<_RVSavedReg> regs = [];

  /// Size of the save area (`FuncFrame.pushPopSaveSize`).
  int sizeTotal = 0;

  /// [sizeTotal] aligned to the stack alignment: the first adjustment of a
  /// frame allocated in two steps (`sp` stays 16-byte aligned).
  int sizeAligned = 0;

  AsmJitError init(FuncFrame frame) {
    sizeTotal = frame.pushPopSaveSize;
    final alignment = frame.naturalStackAlignment();
    sizeAligned = (sizeTotal + alignment - 1) & -alignment;
    final order = <(RegGroup, int)>[];
    var gp = frame.savedRegs(RegGroup.gp) & 0xFFFFFFFF;
    for (final id in const [_kIdRa, _kIdFp]) {
      if ((gp >> id) & 1 != 0) {
        order.add((RegGroup.gp, id));
        gp &= ~(1 << id);
      }
    }
    for (var id = 0; id < 32; id++) {
      if ((gp >> id) & 1 != 0) order.add((RegGroup.gp, id));
    }
    final fp = frame.savedRegs(RegGroup.vec) & 0xFFFFFFFF;
    for (var id = 0; id < 32; id++) {
      if ((fp >> id) & 1 != 0) order.add((RegGroup.vec, id));
    }
    if (order.length * 8 > sizeTotal) return AsmJitError.invalidState;
    for (final (i, (group, id)) in order.indexed) {
      regs.add(_RVSavedReg(group, id, 8 * (i + 1)));
    }
    return AsmJitError.ok;
  }
}

/// Whether [v] fits the signed 12-bit immediate of the I and S formats.
bool rvIsImm12(int v) => v >= -2048 && v <= 2047;

/// `rv::EmitHelper`.
class RVEmitHelper extends BaseEmitHelper {
  /// The register used to address memory whose offset does not fit 12 bits
  /// (`t6` by default).
  int scratchId = _kIdT6;

  /// An emit helper emitting with [emitter]: an [EmitHelperTarget] or a
  /// RISC-V emitter ([RVEmitterExplicit]: assembler, builder or compiler).
  RVEmitHelper(Object emitter)
      : super(emitter is EmitHelperTarget
            ? emitter
            : RVEmitterTarget(emitter as RVEmitterExplicit));

  void reset(EmitHelperTarget emitter) => this.emitter = emitter;

  static const _sp = RVGp(_kIdSp);
  static const _fp = RVGp(_kIdFp);
  static const _t0 = RVGp(_kIdT0);

  AsmJitError _emit(int instId, List<Object> ops) => emitter.emit(instId, ops);

  /// The RISC-V memory operand of [mem] accessed by an instruction whose
  /// register operand is [dataReg]: an offset that does not fit 12 bits is
  /// added to the base in [scratchId] first.
  Object _mem(MemOperand mem, RegOperand dataReg) {
    if (mem.regHome || rvIsImm12(mem.offset)) return mem;
    final scratch = scratchId;
    if (scratch == 0xFF ||
        mem.baseId == scratch ||
        (dataReg.isGp && dataReg.regId == scratch)) {
      throw AsmJitException(AsmJitError.invalidDisplacement,
          'RISC-V: offset ${mem.offset} out of range without a scratch register');
    }
    final hi = (mem.offset + 0x800) >> 12;
    final lo = mem.offset - (hi << 12);
    if (hi != hi.toSigned(20)) {
      throw AsmJitException(
          AsmJitError.invalidDisplacement, 'RISC-V: offset ${mem.offset}');
    }
    final s = RVGp(scratch);
    _check(_emit(RVInstId.kLui, [s, hi & 0xFFFFF]));
    _check(_emit(RVInstId.kAdd, [s, s, RVGp(mem.baseId)]));
    return RVMem(s, lo);
  }

  static void _check(AsmJitError err) {
    if (err != AsmJitError.ok) throw AsmJitException(err, 'RVEmitHelper');
  }

  /// The load of a [size]-byte value of [typeId] into a register of [fpReg]
  /// group; [zext32] loads a `uint32` zero extended (`lwu`), otherwise it is
  /// sign extended as RV64 keeps 32-bit values.
  static int _loadInst(TypeId typeId, bool fpReg, {bool zext32 = false}) {
    final size = typeId.sizeInBytes;
    if (fpReg) return size == 4 ? RVInstId.kFlw : RVInstId.kFld;
    return switch (typeId) {
      TypeId.int8 => RVInstId.kLb,
      TypeId.uint8 => RVInstId.kLbu,
      TypeId.int16 => RVInstId.kLh,
      TypeId.uint16 => RVInstId.kLhu,
      TypeId.uint32 => zext32 ? RVInstId.kLwu : RVInstId.kLw,
      _ => size == 4 ? RVInstId.kLw : RVInstId.kLd,
    };
  }

  /// The store of [size] bytes from a register of [fpReg] group.
  static int _storeInst(int size, bool fpReg) {
    if (fpReg) return size == 4 ? RVInstId.kFsw : RVInstId.kFsd;
    return switch (size) {
      1 => RVInstId.kSb,
      2 => RVInstId.kSh,
      4 => RVInstId.kSw,
      _ => RVInstId.kSd,
    };
  }

  /// The move of a register to another of the same or the other group.
  AsmJitError _regToReg(RegOperand dst, RegOperand src, int size) {
    final d = rvRegOf(dst.regType, dst.regId);
    final s = rvRegOf(src.regType, src.regId);
    if (dst.isGp && src.isGp) return _emit(RVInstId.kMv, [d, s]);
    if (!dst.isGp && !src.isGp) {
      return _emit(size == 4 ? RVInstId.kFmv_s : RVInstId.kFmv_d, [d, s]);
    }
    if (dst.isGp) {
      return _emit(size == 4 ? RVInstId.kFmv_x_w : RVInstId.kFmv_x_d, [d, s]);
    }
    return _emit(size == 4 ? RVInstId.kFmv_w_x : RVInstId.kFmv_d_x, [d, s]);
  }

  @override
  AsmJitError emitRegMove(Object dst_, Object src_, TypeId typeId,
      [String? comment]) {
    // Invalid or abstract TypeIds are not allowed.
    assert(typeId.isValid && !typeId.isAbstract);

    emitter.setInlineComment(comment);
    final size = typeId.sizeInBytes;

    if (dst_ is RegOperand && src_ is MemOperand) {
      final mem = _mem(src_, dst_);
      return _emit(_loadInst(typeId, !dst_.isGp), [dst_, mem]);
    }

    if (dst_ is MemOperand && src_ is RegOperand) {
      final mem = _mem(dst_, src_);
      return _emit(_storeInst(size, !src_.isGp), [src_, mem]);
    }

    if (dst_ is RegOperand && src_ is RegOperand) {
      return _regToReg(dst_, src_, size);
    }

    emitter.setInlineComment(null);
    return AsmJitError.invalidState;
  }

  @override
  AsmJitError emitRegSwap(RegOperand a, RegOperand b, [String? comment]) =>
      AsmJitError.invalidState;

  /// Truncates or extends the integer in [reg] (in place or from [src]) to
  /// the representation of [typeId] in a 64-bit register.
  AsmJitError _extend(RVGp dst, RVGp src, TypeId typeId) {
    switch (typeId) {
      case TypeId.int32:
      case TypeId.uint32:
        // sext.w: RV64 keeps 32-bit values sign extended.
        return _emit(RVInstId.kAddiw, [dst, src, 0]);
      case TypeId.uint8:
        return _emit(RVInstId.kAndi, [dst, src, 0xFF]);
      default:
        final shift = 64 - typeId.sizeInBytes * 8;
        var err = _emit(RVInstId.kSlli, [dst, src, shift]);
        if (err != AsmJitError.ok) return err;
        return _emit(typeId == TypeId.uint16 ? RVInstId.kSrli : RVInstId.kSrai,
            [dst, dst, shift]);
    }
  }

  @override
  AsmJitError emitArgMove(
      RegOperand dst_, TypeId dstTypeId, Object src_, TypeId srcTypeId,
      [String? comment]) {
    // Deduce optional `dst_type_id`, which may be `TypeId::kVoid` in some
    // cases.
    if (dstTypeId == TypeId.void_) {
      dstTypeId = dst_.isGp ? TypeId.int64 : TypeId.float64;
    }

    // Invalid or abstract TypeIds are not allowed.
    assert(dstTypeId.isValid && !dstTypeId.isAbstract);
    assert(srcTypeId.isValid && !srcTypeId.isAbstract);

    final dstSize = dstTypeId.sizeInBytes;
    final srcSize = srcTypeId.sizeInBytes;
    emitter.setInlineComment(comment);

    // A float in a GP register (passed by the integer convention) or an
    // integer in an FP register is moved as its bits: there is no
    // conversion between the integer and the FP types (as upstream).
    final bitsOnly = dstTypeId.isInt != srcTypeId.isInt;

    if (dst_.isGp) {
      final d = RVGp(dst_.regId);
      final ints = dstTypeId.isInt && srcTypeId.isInt;
      if (src_ is RegOperand) {
        if (!src_.isGp) return _regToReg(dst_, src_, srcSize);
        final s = RVGp(src_.regId);
        if (ints && dstSize < srcSize) return _extend(d, s, dstTypeId);
        if (ints && dstSize > srcSize && srcTypeId == TypeId.uint32) {
          // zext.w (slli + srli): a uint32 is passed sign extended.
          final err = _emit(RVInstId.kSlli, [d, s, 32]);
          if (err != AsmJitError.ok) return err;
          return _emit(RVInstId.kSrli, [d, d, 32]);
        }
        return _emit(RVInstId.kMv, [d, s]);
      }
      if (src_ is MemOperand) {
        final int instId;
        if (!ints) {
          instId = srcSize == 4 ? RVInstId.kLw : RVInstId.kLd;
        } else if (dstSize <= srcSize) {
          instId = _loadInst(dstTypeId, false);
        } else {
          instId = _loadInst(srcTypeId, false, zext32: true);
        }
        return _emit(instId, [d, _mem(src_, dst_)]);
      }
      return AsmJitError.invalidState;
    }

    // FP destination.
    final d = RVFp(dst_.regId);
    final loadSize = bitsOnly ? dstSize : srcSize;
    AsmJitError convert() {
      if (bitsOnly || dstSize == srcSize) return AsmJitError.ok;
      return _emit(
          dstSize == 8 ? RVInstId.kFcvt_d_s : RVInstId.kFcvt_s_d, [d, d]);
    }

    if (src_ is RegOperand) {
      if (src_.isGp) {
        final err = _emit(loadSize == 4 ? RVInstId.kFmv_w_x : RVInstId.kFmv_d_x,
            [d, RVGp(src_.regId)]);
        if (err != AsmJitError.ok) return err;
        return convert();
      }
      final s = RVFp(src_.regId);
      if (bitsOnly || dstSize == srcSize) {
        return _emit(dstSize == 4 ? RVInstId.kFmv_s : RVInstId.kFmv_d, [d, s]);
      }
      return _emit(
          dstSize == 8 ? RVInstId.kFcvt_d_s : RVInstId.kFcvt_s_d, [d, s]);
    }
    if (src_ is MemOperand) {
      final err = _emit(
          loadSize == 4 ? RVInstId.kFlw : RVInstId.kFld, [d, _mem(src_, dst_)]);
      if (err != AsmJitError.ok) return err;
      return convert();
    }
    return AsmJitError.invalidState;
  }

  // Emit Prolog & Epilog
  // --------------------

  /// Adds [delta] to [dst] = [src] + [delta] (`addi`, or `li t0` + `add`).
  AsmJitError _addImm(RVGp dst, RVGp src, int delta) {
    if (rvIsImm12(delta)) return _emit(RVInstId.kAddi, [dst, src, delta]);
    final err = _emit(RVInstId.kLi, [_t0, delta]);
    if (err != AsmJitError.ok) return err;
    return _emit(RVInstId.kAdd, [dst, src, _t0]);
  }

  /// Whether the frame is allocated by a single `addi` (as clang does): the
  /// whole frame size fits 12 bits and `sp` is not aligned dynamically.
  static bool _isOneStep(FuncFrame frame) =>
      !frame.hasDynamicAlignment() && frame.finalStackSize <= 2047;

  /// `emit_prolog()`.
  AsmJitError emitProlog(FuncFrame frame) {
    final pei = _RVPrologEpilogInfo();
    var err = pei.init(frame);
    if (err != AsmJitError.ok) return err;

    // The dynamic alignment of `sp` needs the frame pointer to find the
    // save area and the stack arguments again.
    if (frame.hasDynamicAlignment() && !frame.hasPreservedFP) {
      return AsmJitError.invalidState;
    }

    final hasFp = frame.hasPreservedFP;
    final finalSize = frame.finalStackSize;

    if (_isOneStep(frame)) {
      if (finalSize != 0) {
        err = _emit(RVInstId.kAddi, [_sp, _sp, -finalSize]);
        if (err != AsmJitError.ok) return err;
      }
      err = _saveRestore(pei, finalSize, true);
      if (err != AsmJitError.ok) return err;
      if (hasFp) return _emit(RVInstId.kAddi, [_fp, _sp, finalSize]);
      return AsmJitError.ok;
    }

    // The save area first (rounded to the stack alignment), then the rest.
    final saveSize = pei.sizeAligned;
    if (saveSize != 0) {
      err = _emit(RVInstId.kAddi, [_sp, _sp, -saveSize]);
      if (err != AsmJitError.ok) return err;
    }
    err = _saveRestore(pei, saveSize, true);
    if (err != AsmJitError.ok) return err;
    if (hasFp) {
      err = _emit(RVInstId.kAddi, [_fp, _sp, saveSize]);
      if (err != AsmJitError.ok) return err;
    }

    final adj = frame.stackAdjustment - (saveSize - pei.sizeTotal);
    if (adj != 0) {
      // TODO: [RISC-V] Prolog - large frames should touch the pages (stack
      // probing), as the AArch64 prolog of upstream.
      if (rvIsImm12(-adj)) {
        err = _emit(RVInstId.kAddi, [_sp, _sp, -adj]);
      } else {
        err = _emit(RVInstId.kLi, [_t0, adj]);
        if (err == AsmJitError.ok) {
          err = _emit(RVInstId.kSub, [_sp, _sp, _t0]);
        }
      }
      if (err != AsmJitError.ok) return err;
    }

    if (frame.hasDynamicAlignment()) {
      err = _emit(RVInstId.kAndi, [_sp, _sp, -frame.finalStackAlignment]);
      if (err != AsmJitError.ok) return err;
    }

    return AsmJitError.ok;
  }

  /// `emit_epilog()`.
  AsmJitError emitEpilog(FuncFrame frame) {
    final pei = _RVPrologEpilogInfo();
    var err = pei.init(frame);
    if (err != AsmJitError.ok) return err;

    final finalSize = frame.finalStackSize;

    if (_isOneStep(frame)) {
      err = _saveRestore(pei, finalSize, false);
      if (err != AsmJitError.ok) return err;
      if (finalSize != 0) {
        err = _emit(RVInstId.kAddi, [_sp, _sp, finalSize]);
        if (err != AsmJitError.ok) return err;
      }
      return _emit(RVInstId.kRet, const []);
    }

    final saveSize = pei.sizeAligned;
    final adj = frame.stackAdjustment - (saveSize - pei.sizeTotal);
    if (frame.hasDynamicAlignment()) {
      // `s0` is the CFA: the save area is right below it.
      err = _emit(RVInstId.kAddi, [_sp, _fp, -saveSize]);
    } else if (adj != 0) {
      err = _addImm(_sp, _sp, adj);
    }
    if (err != AsmJitError.ok) return err;

    err = _saveRestore(pei, saveSize, false);
    if (err != AsmJitError.ok) return err;
    if (saveSize != 0) {
      err = _emit(RVInstId.kAddi, [_sp, _sp, saveSize]);
      if (err != AsmJitError.ok) return err;
    }
    return _emit(RVInstId.kRet, const []);
  }

  /// Saves ([save]) or restores the registers of [pei], [top] being the
  /// offset of the CFA from `sp`.
  AsmJitError _saveRestore(_RVPrologEpilogInfo pei, int top, bool save) {
    for (final r in pei.regs) {
      final isGp = r.group == RegGroup.gp;
      final reg = isGp ? RVGp(r.id) : RVFp(r.id);
      final int instId;
      if (save) {
        instId = isGp ? RVInstId.kSd : RVInstId.kFsd;
      } else {
        instId = isGp ? RVInstId.kLd : RVInstId.kFld;
      }
      final err = _emit(instId, [reg, RVMem(_sp, top - r.below)]);
      if (err != AsmJitError.ok) return err;
    }
    return AsmJitError.ok;
  }
}

/// `ra` (`x1`).
const int _kIdRa = 1;

/// `sp` (`x2`).
const int _kIdSp = 2;

/// `t0` (`x5`).
const int _kIdT0 = 5;

/// `s0`/`fp` (`x8`).
const int _kIdFp = 8;

/// `t6` (`x31`).
const int _kIdT6 = 31;
