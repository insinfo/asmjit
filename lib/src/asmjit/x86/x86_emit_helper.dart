/// x86 emit helper
///
/// Provides concrete `BaseEmitHelper` implementation for the x86 backend:
/// the argument moves of `emit_args_assignment()` and the port of
/// `x86::EmitHelper::emit_prolog()` / `emit_epilog()` (x86emithelper.cpp),
/// emitted through the typed instruction API, so they work with any x86
/// emitter (assembler, builder or compiler) as upstream.

import '../core/emit_helper.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/operand.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/type.dart';
import 'x86.dart';
import 'x86_emitter.dart';
import 'x86_inst_db.g.dart';
import 'x86_operands.dart';
import 'x86_simd.dart';

class X86EmitHelper extends BaseEmitHelper {
  final X86EmitterExplicit _e;

  X86EmitHelper(X86EmitterExplicit emitter)
      : _e = emitter,
        super(emitter);

  X86Gp _asGp(RegOperand reg) {
    switch (reg.regType) {
      case RegType.gp64:
        return X86Gp.r64(reg.regId);
      case RegType.gp32:
        return X86Gp.r32(reg.regId);
      case RegType.gp16:
        return X86Gp.r16(reg.regId);
      case RegType.gp8Lo:
        return X86Gp.r8(reg.regId);
      case RegType.gp8Hi:
        return X86Gp.r8h(reg.regId);
      default:
        return _e.gpz(reg.regId);
    }
  }

  X86Mem _memFrom(MemOperand mem) {
    final baseReg = mem.baseReg;
    if (baseReg == null) {
      throw StateError('MemOperand requires a base register');
    }
    final base = _asGp(baseReg);
    return X86Mem.baseDisp(base, mem.displacement, size: mem.memSize);
  }

  BaseReg _asReg(RegOperand reg) {
    switch (reg.regType) {
      case RegType.vec128:
        return X86Xmm(reg.regId);
      case RegType.vec256:
        return X86Ymm(reg.regId);
      case RegType.vec512:
        return X86Zmm(reg.regId);
      case RegType.mask:
        return X86KReg(reg.regId);
      default:
        return _asGp(reg);
    }
  }

  @override
  AsmJitError emitRegMove(EmitOperand dst, EmitOperand src, TypeId typeId) {
    if (dst is MemOperand && src is RegOperand) {
      return _moveRegToMem(dst, src);
    }
    return AsmJitError.invalidState;
  }

  @override
  AsmJitError emitRegSwap(RegOperand a, RegOperand b) {
    _e.xchg(_asGp(a), _asGp(b));
    return AsmJitError.ok;
  }

  @override
  AsmJitError emitArgMove(
      RegOperand dst, TypeId dstTypeId, EmitOperand src, TypeId srcTypeId) {
    final dstReg = _asReg(dst);
    switch (RegUtils.groupOf(dst.regType)) {
      case RegGroup.gp:
        return dstReg is X86Gp
            ? _moveToGp(dstReg, src)
            : AsmJitError.invalidState;
      case RegGroup.vec:
        return _moveToVec(dstReg, src);
      case RegGroup.mask:
        return _moveToMask(dstReg, src);
      default:
        return AsmJitError.invalidState;
    }
  }

  AsmJitError _moveRegToMem(MemOperand dst, RegOperand src) {
    final mem = _memFrom(dst);
    final srcReg = _asReg(src);
    switch (srcReg) {
      case X86Gp():
        _e.mov(mem, srcReg);
      case X86Xmm():
        _e.movups(mem, srcReg);
      case X86Ymm() || X86Zmm():
        _e.vmovups(mem, srcReg);
      default:
        return AsmJitError.invalidState;
    }
    return AsmJitError.ok;
  }

  AsmJitError _moveToGp(X86Gp dst, EmitOperand src) {
    if (src is RegOperand) {
      final reg = _asReg(src);
      if (reg is X86Gp) {
        _e.mov(dst, reg);
        return AsmJitError.ok;
      }
    }
    if (src is MemOperand) {
      _e.mov(dst, _memFrom(src));
      return AsmJitError.ok;
    }
    return AsmJitError.invalidState;
  }

  AsmJitError _moveToVec(BaseReg dstReg, EmitOperand src) {
    final Operand from;
    if (src is RegOperand) {
      final reg = _asReg(src);
      if (reg.runtimeType != dstReg.runtimeType)
        return AsmJitError.invalidState;
      from = reg;
    } else if (src is MemOperand) {
      from = _memFrom(src);
    } else {
      return AsmJitError.invalidState;
    }
    switch (dstReg) {
      case X86Xmm():
        _e.movups(dstReg, from);
      case X86Ymm() || X86Zmm():
        _e.vmovups(dstReg, from);
      default:
        return AsmJitError.invalidState;
    }
    return AsmJitError.ok;
  }

  AsmJitError _moveToMask(BaseReg dstReg, EmitOperand src) {
    if (dstReg is X86KReg && src is RegOperand) {
      final reg = _asReg(src);
      if (reg is X86Gp) {
        _e.kmovq(dstReg, reg);
        return AsmJitError.ok;
      }
    }
    return AsmJitError.invalidState;
  }

  // ===========================================================================
  // Prolog & Epilog (x86::EmitHelper::emit_prolog() / emit_epilog())
  // ===========================================================================

  /// `get_xmm_mov_inst()`.
  static int _xmmMovInst(FuncFrame frame) {
    final avx = frame.isAvxEnabled();
    return frame.hasAlignedVecSaveRestore
        ? (avx ? X86InstId.kVmovaps : X86InstId.kMovaps)
        : (avx ? X86InstId.kVmovups : X86InstId.kMovups);
  }

  /// `X86Internal_setup_save_restore_info()`: the register (by id), the
  /// instruction and the slot size of the saved registers of [group].
  static (BaseReg Function(int id), int, int) _saveRestoreInfo(
          RegGroup group, FuncFrame frame) =>
      switch (group) {
        RegGroup.vec => (X86Xmm.new, _xmmMovInst(frame), 16),
        RegGroup.mask => (X86KReg.new, X86InstId.kKmovq, 8),
        RegGroup.x86Mm => (X86Mm.new, X86InstId.kMovq, 8),
        // This would be a bug in AsmJit if hit.
        _ => throw AsmJitException(AsmJitError.invalidState,
            'No save/restore of ${group.name} registers'),
      };

  /// The register groups saved by `movxxx` (`RegGroup(1)` ..
  /// `RegGroup::kMaxVirt`).
  static const _extraGroups = [RegGroup.vec, RegGroup.mask, RegGroup.x86Mm];

  static Iterable<int> _bits(int mask) sync* {
    for (var i = 0; i < 32; i++) {
      if ((mask & (1 << i)) != 0) yield i;
    }
  }

  /// `EmitHelper::emit_prolog()`.
  AsmJitError emitProlog(FuncFrame frame) {
    final e = _e;
    var gpSaved = frame.savedRegs(RegGroup.gp);

    final zsp = e.zsp(); // ESP|RSP register.
    final zbp = e.zbp(); // EBP|RBP register.

    // Emit: 'endbr32' or 'endbr64' (indirect branch protection).
    if (frame.hasAttribute(FuncAttributes.kIndirectBranchProtection)) {
      e.emit(e.is32Bit ? X86InstId.kEndbr32 : X86InstId.kEndbr64, []);
    }

    // Emit: 'push zbp'
    //       'mov  zbp, zsp'.
    if (frame.hasPreservedFP) {
      gpSaved &= ~(1 << _kIdBp);
      e.push(zbp);
      e.mov(zbp, zsp);
    }

    // Emit: 'push gp' sequence.
    for (final id in _bits(gpSaved)) {
      e.push(e.gpz(id));
    }

    // Emit: 'mov sa_reg, zsp'.
    final saRegId = frame.saRegId;
    if (saRegId != Reg.kIdBad && saRegId != _kIdSp) {
      final saReg = e.gpz(saRegId);
      if (frame.hasPreservedFP) {
        if (saRegId != _kIdBp) e.mov(saReg, zbp);
      } else {
        e.mov(saReg, zsp);
      }
    }

    // Emit: 'and zsp, StackAlignment'.
    if (frame.hasDynamicAlignment()) {
      e.and_(zsp, -frame.finalStackAlignment);
    }

    // Emit: 'sub zsp, StackAdjustment'.
    if (frame.stackAdjustment != 0) {
      e.sub(zsp, frame.stackAdjustment);
    }

    // Emit: 'mov [zsp + DAOffset], sa_reg'.
    if (frame.hasDynamicAlignment() && frame.hasDaOffset()) {
      e.mov(ptr(zsp, frame.daOffset), e.gpz(saRegId));
    }

    // Emit 'movxxx [zsp + X], {[x|y|z]mm, k}'.
    var offset = frame.extraRegSaveOffset;
    for (final group in _extraGroups) {
      final saved = frame.savedRegs(group);
      if (saved == 0) continue;
      final (reg, instId, size) = _saveRestoreInfo(group, frame);
      for (final id in _bits(saved)) {
        e.emit(instId, [ptr(zsp, offset), reg(id)]);
        offset += size;
      }
    }
    return AsmJitError.ok;
  }

  /// `EmitHelper::emit_epilog()`.
  AsmJitError emitEpilog(FuncFrame frame) {
    final e = _e;
    final registerSize = e.registerSize;
    var gpSaved = frame.savedRegs(RegGroup.gp);

    final zsp = e.zsp(); // ESP|RSP register.
    final zbp = e.zbp(); // EBP|RBP register.

    // Don't emit 'pop zbp' in the pop sequence, this case is handled
    // separately.
    if (frame.hasPreservedFP) gpSaved &= ~(1 << _kIdBp);

    // Emit 'movxxx {[x|y|z]mm, k}, [zsp + X]'.
    var offset = frame.extraRegSaveOffset;
    for (final group in _extraGroups) {
      final saved = frame.savedRegs(group);
      if (saved == 0) continue;
      final (reg, instId, size) = _saveRestoreInfo(group, frame);
      for (final id in _bits(saved)) {
        e.emit(instId, [reg(id), ptr(zsp, offset)]);
        offset += size;
      }
    }

    final doMmxCleanup = frame.hasAttribute(FuncAttributes.kX86_MMXCleanup);
    var doAvxCleanup = frame.hasAvxCleanup;

    // Perform automatic AVX cleanup (VZEROUPPER) if there are dirty vector
    // registers.
    if (frame.hasAvxAutoCleanup && frame.dirtyRegs(RegGroup.vec) != 0) {
      doAvxCleanup = true;
    }

    // Emit 'EMMS' if MMX cleanup is enabled.
    if (doMmxCleanup) e.emms();

    // Emit 'VZEROUPPER' if AVX cleanup is enabled.
    if (doAvxCleanup) e.vzeroupper();

    if (frame.hasPreservedFP) {
      // Emit 'mov zsp, zbp' or 'lea zsp, [zbp - x]'
      final count = frame.pushPopSaveSize - registerSize;
      if (count == 0) {
        e.mov(zsp, zbp);
      } else {
        e.lea(zsp, ptr(zbp, -count));
      }
    } else {
      if (frame.hasDynamicAlignment() && frame.hasDaOffset()) {
        // Emit 'mov zsp, [zsp + DsaSlot]'.
        e.mov(zsp, ptr(zsp, frame.daOffset));
      } else if (frame.stackAdjustment != 0) {
        // Emit 'add zsp, StackAdjustment'.
        e.add(zsp, frame.stackAdjustment);
      }
    }

    // Emit 'pop gp' sequence.
    for (var id = 15; id >= 0; id--) {
      if ((gpSaved & (1 << id)) != 0) e.pop(e.gpz(id));
    }

    // Emit 'pop zbp'.
    if (frame.hasPreservedFP) e.pop(zbp);

    // Emit 'ret' or 'ret x'.
    if (frame.hasCalleeStackCleanup()) {
      e.emit(X86InstId.kRet, [frame.calleeStackCleanup]);
    } else {
      e.emit(X86InstId.kRet, []);
    }
    return AsmJitError.ok;
  }

  static const _kIdSp = 4, _kIdBp = 5;
}
