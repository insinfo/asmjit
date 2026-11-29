/// AArch64 emit helper
///
/// Port of `a64::EmitHelper` (asmjit/arm/a64emithelper.cpp): the moves of
/// `emit_args_assignment()` and `emit_prolog()` / `emit_epilog()`, emitted
/// through the typed instruction API, so they work with any AArch64 emitter
/// (assembler, builder or compiler) as upstream.
library;

import '../core/emit_helper.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/operand.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/type.dart';
import 'a64.dart';
import 'a64_emitter.dart';
import 'a64_predicate.dart';
import 'a64_inst_db.g.dart';

class A64EmitHelper extends BaseEmitHelper {
  final A64EmitterExplicit _e;

  A64EmitHelper(A64EmitterExplicit emitter)
      : _e = emitter,
        super(emitter);

  static A64Gp _gp(RegOperand r) =>
      A64Gp(r.regId, r.regType == RegType.gp32 ? 32 : 64);

  static A64Vec _vec(RegOperand r) => A64Vec(r.regId, 128);

  static A64Mem _mem(MemOperand m) {
    final base = m.baseReg;
    if (base == null) throw StateError('MemOperand requires a base register');
    return A64Mem.baseOffset(A64Gp(base.regId, 64), m.displacement);
  }

  /// `EmitHelper::emit_reg_move()`.
  @override
  AsmJitError emitRegMove(EmitOperand dst, EmitOperand src, TypeId typeId) {
    final e = _e;
    if (dst is RegOperand && src is MemOperand) {
      final m = _mem(src);
      switch (typeId) {
        case TypeId.int8 || TypeId.uint8:
          e.ldrb(_gp(dst), m);
        case TypeId.int16 || TypeId.uint16:
          e.ldrh(_gp(dst), m);
        case TypeId.int32 || TypeId.uint32:
          e.ldr(_gp(dst).w, m);
        case TypeId.int64 || TypeId.uint64:
          e.ldr(_gp(dst).x, m);
        default:
          if (typeId == TypeId.float32 || typeId.isVec32) {
            e.ldr(_vec(dst).s, m);
          } else if (typeId == TypeId.float64 || typeId.isVec64) {
            e.ldr(_vec(dst).d, m);
          } else if (typeId.isVec128) {
            e.ldr(_vec(dst).q, m);
          } else {
            return AsmJitError.invalidState;
          }
      }
      return AsmJitError.ok;
    }

    if (dst is MemOperand && src is RegOperand) {
      final m = _mem(dst);
      switch (typeId) {
        case TypeId.int8 || TypeId.uint8:
          e.strb(_gp(src), m);
        case TypeId.int16 || TypeId.uint16:
          e.strh(_gp(src), m);
        case TypeId.int32 || TypeId.uint32:
          e.str(_gp(src).w, m);
        case TypeId.int64 || TypeId.uint64:
          e.str(_gp(src).x, m);
        default:
          if (typeId == TypeId.float32 || typeId.isVec32) {
            e.str(_vec(src).s, m);
          } else if (typeId == TypeId.float64 || typeId.isVec64) {
            e.str(_vec(src).d, m);
          } else if (typeId.isVec128) {
            e.str(_vec(src).q, m);
          } else {
            return AsmJitError.invalidState;
          }
      }
      return AsmJitError.ok;
    }

    if (dst is RegOperand && src is RegOperand) {
      if (typeId.isInt && typeId.sizeInBytes <= 8) {
        e.mov(_gp(dst).x, _gp(src).x);
      } else if (typeId == TypeId.float32 || typeId.isVec32) {
        e.fmov(_vec(dst).s, _vec(src).s);
      } else if (typeId == TypeId.float64 || typeId.isVec64) {
        e.mov(_vec(dst).b8, _vec(src).b8);
      } else if (typeId.isVec128) {
        e.mov(_vec(dst).b16, _vec(src).b16);
      } else {
        return AsmJitError.invalidState;
      }
      return AsmJitError.ok;
    }
    return AsmJitError.invalidState;
  }

  /// `EmitHelper::emit_reg_swap()`: not supported by upstream either.
  @override
  AsmJitError emitRegSwap(RegOperand a, RegOperand b) =>
      AsmJitError.invalidState;

  /// `EmitHelper::emit_arg_move()` (unfinished upstream, ported as is).
  @override
  AsmJitError emitArgMove(
      RegOperand dst, TypeId dstTypeId, EmitOperand src, TypeId srcTypeId) {
    // Deduce optional `dst_type_id`, which may be `TypeId::kVoid` in some
    // cases.
    if (dstTypeId == TypeId.void_) {
      dstTypeId = RegUtils.typeIdOf(dst.regType);
    }
    final dstSize = dstTypeId.sizeInBytes;
    final srcSize = srcTypeId.sizeInBytes;

    if (dstTypeId.isInt && srcTypeId.isInt) {
      final x = dstSize == 8;
      final d = A64Gp(dst.regId, x ? 64 : 32);
      if (src is RegOperand) {
        _e.emit(A64InstId.kMov, [d, A64Gp(src.regId, x ? 64 : 32)]);
        return AsmJitError.ok;
      }
      if (src is MemOperand) {
        final instId = switch (srcTypeId) {
          TypeId.int8 => A64InstId.kLdrsb,
          TypeId.uint8 => A64InstId.kLdrb,
          TypeId.int16 => A64InstId.kLdrsh,
          TypeId.uint16 => A64InstId.kLdrh,
          TypeId.int32 => x ? A64InstId.kLdrsw : A64InstId.kLdr,
          TypeId.uint32 || TypeId.int64 || TypeId.uint64 => A64InstId.kLdr,
          _ => null,
        };
        if (instId == null) return AsmJitError.invalidState;
        _e.emit(instId, [d, _mem(src)]);
        return AsmJitError.ok;
      }
    }

    if ((dstTypeId.isFloat || dstTypeId.isVec) &&
        (srcTypeId.isFloat || srcTypeId.isVec)) {
      if (srcSize != 2 && srcSize != 4 && srcSize != 8 && srcSize != 16) {
        return AsmJitError.invalidState;
      }
      final d = A64Vec(dst.regId, srcSize * 8);
      if (src is RegOperand) {
        _e.emit(srcSize <= 4 ? A64InstId.kFmov : A64InstId.kMov,
            [d, A64Vec(src.regId, srcSize * 8)]);
        return AsmJitError.ok;
      }
      if (src is MemOperand) {
        _e.emit(A64InstId.kLdr, [d, _mem(src)]);
        return AsmJitError.ok;
      }
    }
    return AsmJitError.invalidState;
  }

  // ===========================================================================
  // Prolog & Epilog
  // ===========================================================================

  /// `EmitHelper::emit_prolog()`.
  AsmJitError emitProlog(FuncFrame frame) {
    final e = _e;
    final pei = _PrologEpilogInfo(frame);

    // Emit: 'bti {jc}' (indirect branch protection).
    if (frame.hasAttribute(FuncAttributes.kIndirectBranchProtection)) {
      e.bti(A64BTI.kJC);
    }

    final adjustInitialOffset = pei.sizeTotal;
    for (final group in const [RegGroup.gp, RegGroup.vec]) {
      final pairs = pei.groups[group.index];
      final reg = _groupRegs[group.index];
      // `Str`/`Stp` and `Str_v`/`Stp_v` (emit() picks the vector forms by
      // the operands).
      const single = A64InstId.kStr, pair = A64InstId.kStp;
      for (var i = 0; i < pairs.length; i++) {
        final (id0, id1, offset) = pairs[i];
        final mem = offset == 0 && adjustInitialOffset != 0
            ? A64Mem.preIndex(sp, -adjustInitialOffset)
            : A64Mem.baseOffset(sp, offset);
        if (id1 == Reg.kIdBad) {
          e.emit(single, [reg(id0), mem]);
        } else {
          e.emit(pair, [reg(id0), reg(id1), mem]);
        }
        if (i == 0 && frame.hasPreservedFP) e.mov(x29, sp);
      }
    }

    if (frame.stackAdjustment != 0) {
      final adj = frame.stackAdjustment;
      if (adj <= 0xFFF) {
        e.sub(sp, sp, adj);
      } else if (adj <= 0xFFFFFF) {
        // TODO: [ARM] Prolog - we must touch the pages otherwise it's
        // undefined (upstream).
        e.sub(sp, sp, adj & 0x000FFF);
        e.sub(sp, sp, adj & 0xFFF000);
      } else {
        return AsmJitError.invalidState;
      }
    }
    return AsmJitError.ok;
  }

  /// `EmitHelper::emit_epilog()`.
  AsmJitError emitEpilog(FuncFrame frame) {
    final e = _e;
    final pei = _PrologEpilogInfo(frame);
    final adjustInitialOffset = pei.sizeTotal;

    if (frame.stackAdjustment != 0) {
      final adj = frame.stackAdjustment;
      if (adj <= 0xFFF) {
        e.add(sp, sp, adj);
      } else if (adj <= 0xFFFFFF) {
        e.add(sp, sp, adj & 0x000FFF);
        e.add(sp, sp, adj & 0xFFF000);
      } else {
        return AsmJitError.invalidState;
      }
    }

    for (final group in const [RegGroup.vec, RegGroup.gp]) {
      final pairs = pei.groups[group.index];
      final reg = _groupRegs[group.index];
      for (var i = pairs.length - 1; i >= 0; i--) {
        final (id0, id1, offset) = pairs[i];
        final mem = offset == 0 && adjustInitialOffset != 0
            ? A64Mem.postIndex(sp, adjustInitialOffset)
            : A64Mem.baseOffset(sp, offset);
        if (id1 == Reg.kIdBad) {
          e.emit(A64InstId.kLdr, [reg(id0), mem]);
        } else {
          e.emit(A64InstId.kLdp, [reg(id0), reg(id1), mem]);
        }
      }
    }

    e.ret(x30);
    return AsmJitError.ok;
  }

  /// `group_regs` (`x0`, `d0`) by register id.
  static final _groupRegs = <BaseReg Function(int)>[
    (id) => A64Gp(id, 64),
    (id) => A64Vec(id, 64),
  ];
}

/// `PrologEpilogInfo`: the register pairs saved by the prolog, by group
/// (GP, vector), with their offsets.
class _PrologEpilogInfo {
  final groups = <List<(int, int, int)>>[[], []];
  var sizeTotal = 0;

  _PrologEpilogInfo(FuncFrame frame) {
    const kIdFp = 29, kIdLr = 30;
    var offset = 0;
    for (final group in const [RegGroup.gp, RegGroup.vec]) {
      final pairs = groups[group.index];
      final slotSize = frame.saveRestoreRegSize(group);
      var savedRegs = frame.savedRegs(group);

      if (group == RegGroup.gp && frame.hasPreservedFP) {
        // Must be at the beginning of the push/pop sequence.
        pairs.add((kIdFp, kIdLr, offset));
        offset += slotSize * 2;
        savedRegs &= ~((1 << kIdFp) | (1 << kIdLr));
      }

      int? pending;
      for (var id = 0; id < 32; id++) {
        if ((savedRegs & (1 << id)) == 0) continue;
        if (pending == null) {
          pending = id;
        } else {
          pairs.add((pending, id, offset));
          offset += slotSize * 2;
          pending = null;
        }
      }
      if (pending != null) {
        pairs.add((pending, Reg.kIdBad, offset));
        offset += slotSize * 2;
      }
    }
    sizeTotal = offset;
  }
}
