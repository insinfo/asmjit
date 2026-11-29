// Port of asmjit/arm/a64emithelper_p.h and a64emithelper.cpp: the AArch64
// `EmitHelper` (register moves, argument moves, prolog and epilog).

import '../core/arch.dart';
import '../core/compiler.dart';
import '../core/emit_helper.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/type.dart';
import 'a64.dart';
import 'a64_emitter.dart';
import 'a64_inst_db.g.dart';
import 'a64_predicate.dart';

/// The AArch64 register of [type] with [id] (`Reg(signature, id)`).
BaseReg a64RegOf(RegType type, int id) => switch (type) {
      RegType.gp32 => A64Gp(id, 32),
      RegType.gp64 => A64Gp(id, 64),
      RegType.vec8 => A64Vec(id, 8),
      RegType.vec16 => A64Vec(id, 16),
      RegType.vec32 => A64Vec(id, 32),
      RegType.vec64 => A64Vec(id, 64),
      RegType.vec128 => A64Vec(id, 128),
      _ => throw AsmJitException(
          AsmJitError.invalidRegType, 'no AArch64 register of type $type'),
    };

/// Converts the neutral operands of the emit helpers to AArch64 operands.
Operand a64EmitHelperOperandOf(Object op) {
  if (op is RegOperand) return a64RegOf(op.regType, op.regId);
  if (op is MemOperand) {
    return A64Mem.raw(
      base: op.baseType == RegType.none ? null : A64Gp(op.baseId, 64),
      index: op.hasIndex ? A64Gp(op.indexId, 64) : null,
      displacement: op.offset,
      size: op.size,
      addrMode: switch (op.offsetMode) {
        1 => A64AddrMode.preIndex,
        2 => A64AddrMode.postIndex,
        _ => A64AddrMode.offset,
      },
      regHome: op.regHome,
    );
  }
  if (op is int) return Imm(op);
  if (op is Operand) return op;
  throw ArgumentError.value(op, 'op', 'not an operand');
}

/// [EmitHelperTarget] of an AArch64 emitter (`BaseEmitter`): an assembler,
/// a builder or a compiler (at its cursor), through `emit()` of the typed
/// instruction API ([A64EmitterExplicit]).
class A64EmitterTarget implements EmitHelperTarget {
  final A64EmitterExplicit emitter;

  A64EmitterTarget(this.emitter);

  @override
  Arch get arch => emitter.environment.arch;

  @override
  Environment get environment => emitter.environment;

  @override
  RegType get gpRegType => RegType.gp64;

  @override
  void setInlineComment(String? comment) {
    final Object e = emitter;
    if (e is BaseBuilder) {
      e.setInlineComment(comment);
    } else if (e is BaseEmitter) {
      e.inlineComment = comment;
    }
  }

  @override
  AsmJitError emit(int instId, List<Object> operands) {
    emitter.emit(instId, [
      for (final op in operands)
        switch (a64EmitHelperOperandOf(op)) {
          final Imm imm => imm.value,
          final LabelOp l => l.label,
          final o => o,
        }
    ]);
    return AsmJitError.ok;
  }
}

/// `PrologEpilogInfo::RegPair`.
class _RegPair {
  final List<int> ids = [0xFF, 0xFF];
  int offset = 0;
}

/// `PrologEpilogInfo::GroupData`.
class _GroupData {
  final List<_RegPair> pairs = List.generate(16, (_) => _RegPair());
  int pairCount = 0;
}

/// `PrologEpilogInfo`.
class _PrologEpilogInfo {
  final List<_GroupData> groups = [_GroupData(), _GroupData()];
  int sizeTotal = 0;

  AsmJitError init(FuncFrame frame) {
    var offset = 0;

    for (final group in const [RegGroup.gp, RegGroup.vec]) {
      final data = groups[group.index];

      var n = 0;
      var pairCount = 0;
      final pairs = data.pairs;

      final slotSize = frame.saveRestoreRegSize(group);
      var savedRegs = frame.savedRegs(group);

      if (group == RegGroup.gp && frame.hasPreservedFP) {
        // Must be at the beginning of the push/pop sequence.
        assert(pairCount == 0);

        pairs[0].offset = offset;
        pairs[0].ids[0] = _kIdFp;
        pairs[0].ids[1] = _kIdLr;

        offset += slotSize * 2;
        pairCount++;

        savedRegs &= ~((1 << _kIdFp) | (1 << _kIdLr));
      }

      var bits = savedRegs & 0xFFFFFFFF;
      while (bits != 0) {
        var bit = 0;
        while ((bits >> bit) & 1 == 0) {
          bit++;
        }
        bits &= bits - 1;

        pairs[pairCount].ids[n] = bit;

        if (++n == 2) {
          pairs[pairCount].offset = offset;
          offset += slotSize * 2;

          n = 0;
          pairCount++;
        }
      }

      if (n == 1) {
        pairs[pairCount].ids[1] = 0xFF;
        pairs[pairCount].offset = offset;
        offset += slotSize * 2;
        pairCount++;
      }

      data.pairCount = pairCount;
    }

    sizeTotal = offset;
    return AsmJitError.ok;
  }
}

/// `a64::EmitHelper`.
class A64EmitHelper extends BaseEmitHelper {
  /// An emit helper emitting with [emitter]: an [EmitHelperTarget] or an
  /// AArch64 emitter ([A64EmitterExplicit]: assembler, builder or compiler).
  A64EmitHelper(Object emitter)
      : super(emitter is EmitHelperTarget
            ? emitter
            : A64EmitterTarget(emitter as A64EmitterExplicit));

  void reset(EmitHelperTarget emitter) => this.emitter = emitter;

  static const _sp = A64Gp(A64Gp.kIdSp, 64);
  static const _x29 = A64Gp(29, 64);
  static const _x30 = A64Gp(30, 64);

  AsmJitError _emit(int instId, List<Object> ops) => emitter.emit(instId, ops);

  @override
  AsmJitError emitRegMove(Object dst_, Object src_, TypeId typeId,
      [String? comment]) {
    // Invalid or abstract TypeIds are not allowed.
    assert(typeId.isValid && !typeId.isAbstract);

    emitter.setInlineComment(comment);

    if (dst_ is RegOperand && src_ is MemOperand) {
      final id = dst_.regId;
      final src = src_;

      switch (typeId) {
        case TypeId.int8:
        case TypeId.uint8:
          return _emit(A64InstId.kLdrb, [A64Gp(id, 32), src]);

        case TypeId.int16:
        case TypeId.uint16:
          return _emit(A64InstId.kLdrh, [A64Gp(id, 32), src]);

        case TypeId.int32:
        case TypeId.uint32:
          return _emit(A64InstId.kLdr, [A64Gp(id, 32), src]);

        case TypeId.int64:
        case TypeId.uint64:
          return _emit(A64InstId.kLdr, [A64Gp(id, 64), src]);

        default:
          if (typeId == TypeId.float32 || typeId.isVec32) {
            return _emit(A64InstId.kLdr, [A64Vec(id, 32), src]);
          }
          if (typeId == TypeId.float64 || typeId.isVec64) {
            return _emit(A64InstId.kLdr, [A64Vec(id, 64), src]);
          }
          if (typeId.isVec128) {
            return _emit(A64InstId.kLdr, [A64Vec(id, 128), src]);
          }
      }
    }

    if (dst_ is MemOperand && src_ is RegOperand) {
      final dst = dst_;
      final id = src_.regId;

      switch (typeId) {
        case TypeId.int8:
        case TypeId.uint8:
          return _emit(A64InstId.kStrb, [A64Gp(id, 32), dst]);

        case TypeId.int16:
        case TypeId.uint16:
          return _emit(A64InstId.kStrh, [A64Gp(id, 32), dst]);

        case TypeId.int32:
        case TypeId.uint32:
          return _emit(A64InstId.kStr, [A64Gp(id, 32), dst]);

        case TypeId.int64:
        case TypeId.uint64:
          return _emit(A64InstId.kStr, [A64Gp(id, 64), dst]);

        default:
          if (typeId == TypeId.float32 || typeId.isVec32) {
            return _emit(A64InstId.kStr, [A64Vec(id, 32), dst]);
          }
          if (typeId == TypeId.float64 || typeId.isVec64) {
            return _emit(A64InstId.kStr, [A64Vec(id, 64), dst]);
          }
          if (typeId.isVec128) {
            return _emit(A64InstId.kStr, [A64Vec(id, 128), dst]);
          }
      }
    }

    if (dst_ is RegOperand && src_ is RegOperand) {
      final d = dst_.regId;
      final s = src_.regId;

      switch (typeId) {
        case TypeId.int8:
        case TypeId.uint8:
        case TypeId.int16:
        case TypeId.uint16:
        case TypeId.int32:
        case TypeId.uint32:
        case TypeId.int64:
        case TypeId.uint64:
          return _emit(A64InstId.kMov, [A64Gp(d, 64), A64Gp(s, 64)]);

        default:
          if (typeId == TypeId.float32 || typeId.isVec32) {
            return _emit(A64InstId.kFmov, [A64Vec(d, 32), A64Vec(s, 32)]);
          }
          if (typeId == TypeId.float64 || typeId.isVec64) {
            return _emit(
                A64InstId.kMov, [A64Vec(d, 128).b8, A64Vec(s, 128).b8]);
          }
          if (typeId.isVec128) {
            return _emit(
                A64InstId.kMov, [A64Vec(d, 128).b16, A64Vec(s, 128).b16]);
          }
      }
    }

    emitter.setInlineComment(null);
    return AsmJitError.invalidState;
  }

  @override
  AsmJitError emitRegSwap(RegOperand a, RegOperand b, [String? comment]) =>
      AsmJitError.invalidState;

  @override
  AsmJitError emitArgMove(
      RegOperand dst_, TypeId dstTypeId, Object src_, TypeId srcTypeId,
      [String? comment]) {
    // Deduce optional `dst_type_id`, which may be `TypeId::kVoid` in some
    // cases.
    if (dstTypeId == TypeId.void_) {
      dstTypeId = RegUtils.typeIdOf(dst_.regType);
    }

    // Invalid or abstract TypeIds are not allowed.
    assert(dstTypeId.isValid && !dstTypeId.isAbstract);
    assert(srcTypeId.isValid && !srcTypeId.isAbstract);

    final dst = RegOperand.from(dst_);
    final Object src = src_ is RegOperand
        ? RegOperand.from(src_)
        : MemOperand.from(src_ as MemOperand);

    final dstSize = dstTypeId.sizeInBytes;
    final srcSize = srcTypeId.sizeInBytes;

    if (dstTypeId.isInt) {
      if (srcTypeId.isInt) {
        final x = dstSize == 8;
        dst.setRegType(x ? RegType.gp64 : RegType.gp32);
        emitter.setInlineComment(comment);

        if (src is RegOperand) {
          src.setRegType(dst.regType);
          return _emit(A64InstId.kMov, [dst, src]);
        } else if (src is MemOperand) {
          final int instId;
          switch (srcTypeId) {
            case TypeId.int8:
              instId = A64InstId.kLdrsb;
            case TypeId.uint8:
              instId = A64InstId.kLdrb;
            case TypeId.int16:
              instId = A64InstId.kLdrsh;
            case TypeId.uint16:
              instId = A64InstId.kLdrh;
            case TypeId.int32:
              instId = x ? A64InstId.kLdrsw : A64InstId.kLdr;
            case TypeId.uint32:
              instId = A64InstId.kLdr;
            case TypeId.int64:
              instId = A64InstId.kLdr;
            case TypeId.uint64:
              instId = A64InstId.kLdr;
            default:
              return AsmJitError.invalidState;
          }
          return _emit(instId, [dst, src]);
        }
      }
    }

    if (dstTypeId.isFloat || dstTypeId.isVec) {
      if (srcTypeId.isFloat || srcTypeId.isVec) {
        switch (srcSize) {
          case 2:
            dst.setRegType(RegType.vec16);
          case 4:
            dst.setRegType(RegType.vec32);
          case 8:
            dst.setRegType(RegType.vec64);
          case 16:
            dst.setRegType(RegType.vec128);
          default:
            return AsmJitError.invalidState;
        }

        emitter.setInlineComment(comment);

        if (src is RegOperand) {
          src.setRegType(dst.regType);
          if (srcSize <= 4) {
            return _emit(A64InstId.kFmov, [dst, src]);
          }
          // `mov_v` of the registers of [dst] type (`mov v.16b`).
          return _emit(A64InstId.kMov, [dst, src]);
        } else if (src is MemOperand) {
          return _emit(A64InstId.kLdr, [dst, src]);
        }
      }
    }

    return AsmJitError.invalidState;
  }

  // Emit Prolog & Epilog
  // --------------------

  /// `emit_prolog()`.
  AsmJitError emitProlog(FuncFrame frame) {
    final pei = _PrologEpilogInfo();
    var err = pei.init(frame);
    if (err != AsmJitError.ok) return err;

    const groupRegs = [RegType.gp64, RegType.vec64];
    const singleInsts = [A64InstId.kStr, A64InstId.kStr];
    const pairInsts = [A64InstId.kStp, A64InstId.kStp];

    // Emit: 'bti {jc}' (indirect branch protection).
    if (frame.hasIndirectBranchProtection) {
      err = _emit(A64InstId.kBti, [A64BTI.kJC]);
      if (err != AsmJitError.ok) return err;
    }

    final adjustInitialOffset = pei.sizeTotal;

    for (final group in const [RegGroup.gp, RegGroup.vec]) {
      final data = pei.groups[group.index];
      final pairCount = data.pairCount;

      final regType = groupRegs[group.index];
      final mem = MemOperand(RegType.gp64, A64Gp.kIdSp);

      for (var i = 0; i < pairCount; i++) {
        final pair = data.pairs[i];

        mem.offset = pair.offset;
        if (pair.offset == 0 && adjustInitialOffset != 0) {
          mem.offset = -adjustInitialOffset;
          mem.offsetMode = 1; // make_pre_index()
        }

        if (pair.ids[1] == 0xFF) {
          err = _emit(singleInsts[group.index],
              [RegOperand(regType, pair.ids[0]), MemOperand.from(mem)]);
        } else {
          err = _emit(pairInsts[group.index], [
            RegOperand(regType, pair.ids[0]),
            RegOperand(regType, pair.ids[1]),
            MemOperand.from(mem)
          ]);
        }
        if (err != AsmJitError.ok) return err;

        mem.offsetMode = 0; // reset_offset_mode()

        if (i == 0 && frame.hasPreservedFP) {
          err = _emit(A64InstId.kMov, [_x29, _sp]);
          if (err != AsmJitError.ok) return err;
        }
      }
    }

    if (frame.hasStackAdjustment) {
      final adj = frame.stackAdjustment;
      if (adj <= 0xFFF) {
        err = _emit(A64InstId.kSub, [_sp, _sp, adj]);
      } else if (adj <= 0xFFFFFF) {
        // TODO: [ARM] Prolog - we must touch the pages otherwise it's
        // undefined.
        err = _emit(A64InstId.kSub, [_sp, _sp, adj & 0x000FFF]);
        if (err == AsmJitError.ok) {
          err = _emit(A64InstId.kSub, [_sp, _sp, adj & 0xFFF000]);
        }
      } else {
        return AsmJitError.invalidState;
      }
      if (err != AsmJitError.ok) return err;
    }

    return AsmJitError.ok;
  }

  /// `emit_epilog()`.
  AsmJitError emitEpilog(FuncFrame frame) {
    final pei = _PrologEpilogInfo();
    var err = pei.init(frame);
    if (err != AsmJitError.ok) return err;

    const groupRegs = [RegType.gp64, RegType.vec64];
    const singleInsts = [A64InstId.kLdr, A64InstId.kLdr];
    const pairInsts = [A64InstId.kLdp, A64InstId.kLdp];

    final adjustInitialOffset = pei.sizeTotal;

    if (frame.hasStackAdjustment) {
      final adj = frame.stackAdjustment;
      if (adj <= 0xFFF) {
        err = _emit(A64InstId.kAdd, [_sp, _sp, adj]);
      } else if (adj <= 0xFFFFFF) {
        err = _emit(A64InstId.kAdd, [_sp, _sp, adj & 0x000FFF]);
        if (err == AsmJitError.ok) {
          err = _emit(A64InstId.kAdd, [_sp, _sp, adj & 0xFFF000]);
        }
      } else {
        return AsmJitError.invalidState;
      }
      if (err != AsmJitError.ok) return err;
    }

    for (var g = 1; g >= 0; g--) {
      final group = RegGroup.values[g];
      final data = pei.groups[group.index];
      final pairCount = data.pairCount;

      final regType = groupRegs[group.index];
      final mem = MemOperand(RegType.gp64, A64Gp.kIdSp);

      for (var i = pairCount - 1; i >= 0; i--) {
        final pair = data.pairs[i];

        mem.offset = pair.offset;
        if (pair.offset == 0 && adjustInitialOffset != 0) {
          mem.offset = adjustInitialOffset;
          mem.offsetMode = 2; // make_post_index()
        }

        if (pair.ids[1] == 0xFF) {
          err = _emit(singleInsts[group.index],
              [RegOperand(regType, pair.ids[0]), MemOperand.from(mem)]);
        } else {
          err = _emit(pairInsts[group.index], [
            RegOperand(regType, pair.ids[0]),
            RegOperand(regType, pair.ids[1]),
            MemOperand.from(mem)
          ]);
        }
        if (err != AsmJitError.ok) return err;

        mem.offsetMode = 0; // reset_offset_mode()
      }
    }

    return _emit(A64InstId.kRet, [_x30]);
  }
}

/// `Gp::kIdFp`.
const int _kIdFp = 29;

/// `Gp::kIdLr`.
const int _kIdLr = 30;
