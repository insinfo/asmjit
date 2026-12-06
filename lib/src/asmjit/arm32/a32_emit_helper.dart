/// AArch32 (A32) emit helper: register moves, argument moves, the function
/// arguments assignment, prolog and epilog.
///
/// **No upstream counterpart** (upstream has no AArch32 backend).
/// [A32EmitHelper] mirrors upstream's `a64::EmitHelper`
/// (arm/a64emithelper.cpp, ported in arm/a64_emit_helper.dart):
/// `emit_reg_move()`, `emit_arg_move()`, `emit_prolog()` and
/// `emit_epilog()`, with the A32 instructions:
///
/// - Register moves: `mov`, `vmov.f32`, `vmov.f64` and `vmov` (Q
///   registers); loads and stores `ldr`/`str` (`ldrb`, `ldrh`, `ldrsb`,
///   `ldrsh` for the narrow types) and `vldr`/`vstr`.
/// - Prolog: `push {regs}` of the saved GP registers (with the frame pointer
///   and LR when the frame pointer is preserved, followed by `add fp, sp,
///   #n`, which makes FP point to the saved LR: the stack arguments start
///   at `fp + 4`, the `sa_offset_from_sa()` of upstream's
///   `FuncFrame::finalize()` for an architecture with a link register;
///   this is the frame pointer of GCC in ARM state), `vpush {dN-dM}` of the
///   saved D registers (one instruction per run of consecutive registers)
///   and `sub sp, sp, #adjustment`. An adjustment that is not an ARM
///   modified immediate is loaded into IP (`r12`, the intra-procedure-call
///   scratch register, free at the function entry and exit) by
///   `movw`/`movt`.
/// - Epilog: the reverse, returning with `pop {..., pc}` when LR was saved,
///   otherwise with `bx lr`.
///
/// Dynamic stack alignment is not implemented (as in the AArch64 helper,
/// whose stack is always 16-byte aligned): the A32 natural alignment is 8
/// and the Linux environments align to 16; a stack area aligned to more is
/// rejected with [AsmJitError.invalidState].
///
/// The arguments assignment ([emitArgsAssignment]) differs from the other
/// backends because the VFP registers overlap (`d0` is `s0:s1`), which the
/// generic arguments shuffle (`FuncArgsContext`, `BaseEmitHelper`) cannot
/// represent: the floating point and vector arguments are moved here first,
/// as a parallel move of S register units, then the generic shuffle moves
/// the GP and stack arguments (see [emitArgsAssignment]).
library;

import '../core/arch.dart';
import '../core/compiler.dart';
import '../core/emit_helper.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/globals.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/type.dart';
import 'a32.dart';
import 'a32_emit.dart' show encodeAArch32Imm;
import 'a32_emitter.dart';
import 'a32_func.dart';
import 'a32_inst_db.g.dart';

/// The A32 register of [type] with [id] (`Reg(signature, id)`): the
/// architectural numbering of a32_func.dart (S, D and Q ids).
BaseReg a32RegOf(RegType type, int id) => switch (type) {
      RegType.gp32 => A32Gp(id),
      RegType.vec32 => A32Vec.s(id),
      RegType.vec64 => A32Vec.d(id),
      RegType.vec128 => A32Vec.q(id),
      _ => throw AsmJitException(
          AsmJitError.invalidRegType, 'no AArch32 register of type $type'),
    };

/// Converts the neutral operands of the emit helpers to A32 operands.
Object a32EmitHelperOperandOf(Object op) {
  if (op is RegOperand) return a32RegOf(op.regType, op.regId);
  if (op is MemOperand) {
    return A32Mem.raw(
      base: op.baseType == RegType.none ? null : A32Gp(op.baseId),
      index: op.hasIndex ? A32Gp(op.indexId) : null,
      offset: op.offset,
      size: op.size,
      mode: switch (op.offsetMode) {
        1 => A32OffsetMode.preIndex,
        2 => A32OffsetMode.postIndex,
        _ => A32OffsetMode.fixed,
      },
      regHome: op.regHome,
    );
  }
  if (op is Imm) return op.value;
  return op;
}

/// [EmitHelperTarget] of an A32 emitter: an assembler, a builder or a
/// compiler (at its cursor), through `emit()` of the typed instruction API
/// ([A32EmitterExplicit]).
class A32EmitterTarget implements EmitHelperTarget {
  final A32EmitterExplicit emitter;

  @override
  final Environment environment;

  A32EmitterTarget(this.emitter, this.environment);

  @override
  Arch get arch => environment.arch;

  @override
  RegType get gpRegType => RegType.gp32;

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
        switch (a32EmitHelperOperandOf(op)) {
          final LabelOp l => l.label,
          final o => o,
        }
    ]);
    return AsmJitError.ok;
  }
}

/// `vmov.f32`, `vmov.f64`.
final int _kVmovF32 = A32Inst.compose(A32InstId.kVmov, dt: A32DataType.f32);
final int _kVmovF64 = A32Inst.compose(A32InstId.kVmov, dt: A32DataType.f64);
final int _kVpushF64 = A32Inst.compose(A32InstId.kVpush, dt: A32DataType.f64);
final int _kVpopF64 = A32Inst.compose(A32InstId.kVpop, dt: A32DataType.f64);

/// `vldr.f32`/`vstr.f32` ([bits] 32) or `vldr.f64`/`vstr.f64` ([bits] 64)
/// of the instruction [instId] (`A32InstId.kVldr` or `kVstr`; the database
/// requires the data type).
int a32VldrVstrId(int instId, int bits) =>
    A32Inst.compose(instId, dt: bits == 32 ? A32DataType.f32 : A32DataType.f64);

/// IP (`r12`), the scratch register of the prolog, epilog and arguments
/// assignment.
const int _kIdIp = 12;
const int _kIdFp = 11;
const int _kIdLr = 14;

/// The number of the lowest set bit of [v] (not 0).
int _ctz(int v) => (v & -v).bitLength - 1;

/// A move of the VFP arguments assignment: [srcType]/[srcId] to
/// [dstType]/[dstId] (architectural numbering); [srcType] is
/// [RegType.gp32] when the value was saved to IP to break a cycle.
class _VecMove {
  RegType srcType;
  int srcId;
  final RegType dstType;
  final int dstId;

  _VecMove(this.srcType, this.srcId, this.dstType, this.dstId);

  int get srcUnits => RegUtilsA32.sRegMask(srcType, srcId);
  int get dstUnits => RegUtilsA32.sRegMask(dstType, dstId);
}

/// `a32::EmitHelper` (see the library documentation).
class A32EmitHelper extends BaseEmitHelper {
  /// An emit helper emitting with [emitter]: an [EmitHelperTarget] or an
  /// A32 emitter ([A32EmitterExplicit]: assembler, builder or compiler) of
  /// [environment].
  A32EmitHelper(Object emitter, [Environment? environment])
      : super(emitter is EmitHelperTarget
            ? emitter
            : A32EmitterTarget(emitter as A32EmitterExplicit,
                environment ?? Environment.arm()));

  void reset(EmitHelperTarget emitter) => this.emitter = emitter;

  AsmJitError _emit(int instId, List<Object> ops) => emitter.emit(instId, ops);

  /// Whether the offset of [mem] is encodable by a load/store of [typeId]
  /// to a register of [regType].
  static bool _offsetFits(MemOperand mem, RegType regType, TypeId typeId) {
    final off = mem.offset;
    if (regType != RegType.gp32) {
      return off.abs() <= 1020 && (off & 3) == 0;
    }
    final size = typeId.sizeInBytes;
    if (size == 2 || typeId == TypeId.int8) return off.abs() <= 255;
    return off.abs() <= 4095;
  }

  @override
  AsmJitError emitRegMove(Object dst_, Object src_, TypeId typeId,
      [String? comment]) {
    // Invalid or abstract TypeIds are not allowed.
    assert(typeId.isValid && !typeId.isAbstract);

    emitter.setInlineComment(comment);

    if (dst_ is RegOperand && src_ is MemOperand) {
      final id = dst_.regId;
      final src = src_;
      if (!_offsetFits(src, dst_.regType, typeId)) {
        return AsmJitError.invalidDisplacement;
      }

      switch (typeId) {
        case TypeId.int8:
        case TypeId.uint8:
          return _emit(A32InstId.kLdrb, [A32Gp(id), src]);
        case TypeId.int16:
        case TypeId.uint16:
          return _emit(A32InstId.kLdrh, [A32Gp(id), src]);
        case TypeId.int32:
        case TypeId.uint32:
          return _emit(A32InstId.kLdr, [A32Gp(id), src]);
        default:
          if (typeId == TypeId.float32 || typeId.isVec32) {
            return _emit(
                a32VldrVstrId(A32InstId.kVldr, 32), [A32Vec.s(id), src]);
          }
          if (typeId == TypeId.float64 || typeId.isVec64) {
            return _emit(
                a32VldrVstrId(A32InstId.kVldr, 64), [A32Vec.d(id), src]);
          }
      }
    }

    if (dst_ is MemOperand && src_ is RegOperand) {
      final dst = dst_;
      final id = src_.regId;
      if (!_offsetFits(dst, src_.regType, typeId)) {
        return AsmJitError.invalidDisplacement;
      }

      switch (typeId) {
        case TypeId.int8:
        case TypeId.uint8:
          return _emit(A32InstId.kStrb, [A32Gp(id), dst]);
        case TypeId.int16:
        case TypeId.uint16:
          return _emit(A32InstId.kStrh, [A32Gp(id), dst]);
        case TypeId.int32:
        case TypeId.uint32:
          return _emit(A32InstId.kStr, [A32Gp(id), dst]);
        default:
          if (typeId == TypeId.float32 || typeId.isVec32) {
            return _emit(
                a32VldrVstrId(A32InstId.kVstr, 32), [A32Vec.s(id), dst]);
          }
          if (typeId == TypeId.float64 || typeId.isVec64) {
            return _emit(
                a32VldrVstrId(A32InstId.kVstr, 64), [A32Vec.d(id), dst]);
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
          return _emit(A32InstId.kMov, [A32Gp(d), A32Gp(s)]);
        default:
          if (typeId == TypeId.float32 || typeId.isVec32) {
            return _emit(_kVmovF32, [A32Vec.s(d), A32Vec.s(s)]);
          }
          if (typeId == TypeId.float64 || typeId.isVec64) {
            return _emit(_kVmovF64, [A32Vec.d(d), A32Vec.d(s)]);
          }
          if (typeId.isVec128) {
            return _emit(A32InstId.kVmov, [A32Vec.q(d), A32Vec.q(s)]);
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
    final srcSize = srcTypeId.sizeInBytes;

    if (dstTypeId.isInt && srcTypeId.isInt) {
      dst.setRegType(RegType.gp32);
      emitter.setInlineComment(comment);

      if (src_ is RegOperand) {
        return _emit(
            A32InstId.kMov, [dst, RegOperand(RegType.gp32, src_.regId)]);
      } else if (src_ is MemOperand) {
        final int instId;
        switch (srcTypeId) {
          case TypeId.int8:
            instId = A32InstId.kLdrsb;
          case TypeId.uint8:
            instId = A32InstId.kLdrb;
          case TypeId.int16:
            instId = A32InstId.kLdrsh;
          case TypeId.uint16:
            instId = A32InstId.kLdrh;
          case TypeId.int32:
          case TypeId.uint32:
            instId = A32InstId.kLdr;
          default:
            return AsmJitError.invalidState;
        }
        if (!_offsetFits(src_, RegType.gp32, srcTypeId)) {
          return AsmJitError.invalidDisplacement;
        }
        return _emit(instId, [dst, src_]);
      }
    }

    if ((dstTypeId.isFloat || dstTypeId.isVec) &&
        (srcTypeId.isFloat || srcTypeId.isVec)) {
      switch (srcSize) {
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

      if (src_ is RegOperand) {
        final src = RegOperand(dst.regType, src_.regId);
        return switch (srcSize) {
          4 => _emit(_kVmovF32, [dst, src]),
          8 => _emit(_kVmovF64, [dst, src]),
          _ => _emit(A32InstId.kVmov, [dst, src]),
        };
      } else if (src_ is MemOperand) {
        if (srcSize == 16 || !_offsetFits(src_, dst.regType, srcTypeId)) {
          return AsmJitError.invalidDisplacement;
        }
        return _emit(a32VldrVstrId(A32InstId.kVldr, srcSize * 8), [dst, src_]);
      }
    }

    return AsmJitError.invalidState;
  }

  // Arguments Assignment
  // --------------------

  /// `emit_args_assignment()`.
  ///
  /// **A32 specific (no upstream counterpart).** The floating point and
  /// vector arguments (the values a32_func.dart passes in `s0`-`s15`,
  /// `d0`-`d7`, `q0`-`q3` or on the stack) are assigned first, while the GP
  /// registers still hold the GP arguments:
  ///
  /// 1. Arguments whose destination is the stack are stored (`vstr`, or
  ///    copied through IP when they are on the stack too).
  /// 2. The register to register moves are a parallel move of S register
  ///    units (a D register is two units, a Q register four): a move is
  ///    emitted when no pending move reads the units it writes; a cycle is
  ///    broken by splitting a D (Q) move into two S (D) moves and an S
  ///    move by saving its source to IP (`vmov ip, sN`).
  /// 3. Arguments passed on the stack are loaded (`vldr`).
  ///
  /// Then the generic shuffle of upstream's `BaseEmitHelper` (core
  /// emit_helper.dart) moves the remaining (GP and stack) arguments.
  @override
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) {
    final func = args.funcDetail;
    if (func == null) return AsmJitError.invalidState;

    if (frame.hasDynamicAlignment()) return AsmJitError.invalidState;

    final sa = RegOperand(RegType.gp32, A32Gp.kIdSp);
    final saOffset = frame.saOffset(A32Gp.kIdSp);

    final moves = <_VecMove>[];
    final loads = <(FuncValue, FuncValue)>[];

    for (var argIndex = 0; argIndex < func.argCount; argIndex++) {
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        final dst = args.arg(argIndex, valueIndex);
        if (!dst.isAssigned) continue;
        final src = func.arg(argIndex, valueIndex);
        if (!A32FuncInternal.isVecValue(src) &&
            !A32FuncInternal.isVecValue(dst)) {
          continue;
        }
        if (!src.isAssigned || src.isIndirect) {
          return AsmJitError.invalidAssignment;
        }

        final srcIsVec = src.isReg && RegUtilsA32.isVec(src.fullRegType);
        final dstIsVec = dst.isReg && RegUtilsA32.isVec(dst.fullRegType);
        if ((src.isReg && !srcIsVec) || (dst.isReg && !dstIsVec)) {
          // TODO: Conversion between register groups is not supported.
          return AsmJitError.invalidAssignment;
        }

        if (dst.isStack) {
          // 1. To the stack.
          final dstMem =
              MemOperand(RegType.gp32, A32Gp.kIdSp, offset: dst.stackOffset);
          AsmJitError err;
          if (src.isReg) {
            err = emitRegMove(
                dstMem, RegOperand(src.fullRegType, src.regId), src.typeId);
          } else {
            err = AsmJitError.ok;
            final ip = RegOperand(RegType.gp32, _kIdIp);
            for (var off = 0;
                off < src.typeId.sizeInBytes && err == AsmJitError.ok;
                off += 4) {
              final srcMem = MemOperand(sa.regType, sa.regId,
                  offset: saOffset + src.stackOffset + off);
              err = emitRegMove(ip, srcMem, TypeId.uint32);
              if (err == AsmJitError.ok) {
                err = emitRegMove(dstMem.cloneAdjusted(off), ip, TypeId.uint32);
              }
            }
          }
          if (err != AsmJitError.ok) return err;
          continue;
        }

        if (src.isStack) {
          loads.add((src, dst));
          continue;
        }

        if (src.typeId.sizeInBytes != dst.typeId.sizeInBytes &&
            dst.typeId != TypeId.void_) {
          // TODO: Conversion is not supported.
          return AsmJitError.invalidAssignment;
        }
        if (src.fullRegType != dst.fullRegType) {
          return AsmJitError.invalidAssignment;
        }
        if (src.regId != dst.regId) {
          moves.add(
              _VecMove(src.fullRegType, src.regId, dst.fullRegType, dst.regId));
        }
      }
    }

    // 2. Register to register moves.
    while (moves.isNotEmpty) {
      var progress = false;
      for (var i = 0; i < moves.length; i++) {
        final m = moves[i];
        var blocked = 0;
        for (var j = 0; j < moves.length; j++) {
          if (j != i) blocked |= moves[j].srcUnits;
        }
        if ((m.dstUnits & blocked) != 0) continue;

        final AsmJitError err;
        if (m.srcType == RegType.gp32) {
          err = _emit(A32InstId.kVmov, [A32Vec.s(m.dstId), A32Gp(m.srcId)]);
        } else {
          final typeId = switch (m.dstType) {
            RegType.vec32 => TypeId.float32,
            RegType.vec64 => TypeId.float64,
            _ => TypeId.int32x4,
          };
          err = emitRegMove(RegOperand(m.dstType, m.dstId),
              RegOperand(m.srcType, m.srcId), typeId);
        }
        if (err != AsmJitError.ok) return err;
        moves.removeAt(i--);
        progress = true;
      }

      if (!progress) {
        // A cycle: split a D (Q) move into two S (D) moves; once only S
        // moves are left, the cycles are disjoint permutations of S
        // registers, broken one at a time by saving a source to IP.
        var index = moves.indexWhere((m) => m.dstType != RegType.vec32);
        if (index < 0) {
          index = moves.indexWhere((m) => m.srcType == RegType.vec32);
          if (index < 0 || moves.any((m) => m.srcType == RegType.gp32)) {
            return AsmJitError.invalidState;
          }
        }
        final m = moves.removeAt(index);
        switch (m.dstType) {
          case RegType.vec128:
            moves.insertAll(0, [
              for (var k = 0; k < 2; k++)
                _VecMove(RegType.vec64, m.srcId * 2 + k, RegType.vec64,
                    m.dstId * 2 + k)
            ]);
          case RegType.vec64:
            moves.insertAll(0, [
              for (var k = 0; k < 2; k++)
                _VecMove(RegType.vec32, m.srcId * 2 + k, RegType.vec32,
                    m.dstId * 2 + k)
            ]);
          default:
            final err = _emit(
                A32InstId.kVmov, [const A32Gp(_kIdIp), A32Vec.s(m.srcId)]);
            if (err != AsmJitError.ok) return err;
            m
              ..srcType = RegType.gp32
              ..srcId = _kIdIp;
            moves.add(m);
        }
      }
    }

    // 3. Stack to register loads.
    for (final (src, dst) in loads) {
      final srcMem =
          MemOperand(sa.regType, sa.regId, offset: saOffset + src.stackOffset);
      final err = emitArgMove(RegOperand(dst.fullRegType, dst.regId),
          dst.typeId, srcMem, src.typeId);
      if (err != AsmJitError.ok) return err;
    }

    return super
        .emitArgsAssignment(frame, A32FuncInternal.gpOnlyAssignment(args));
  }

  // Emit Prolog & Epilog
  // --------------------

  /// The runs of consecutive registers of the D register mask [regs]
  /// (`(first, count)`).
  static List<(int, int)> _dRuns(int regs) {
    final runs = <(int, int)>[];
    while (regs != 0) {
      final first = _ctz(regs);
      var count = 0;
      while ((regs >> (first + count)) & 1 != 0) {
        count++;
      }
      // VPUSH/VPOP take at most 16 D registers.
      runs.add((first, count));
      regs &= ~(((1 << count) - 1) << first);
    }
    return runs;
  }

  /// `sub sp, sp, #adj` or `add sp, sp, #adj` ([add]), through IP when
  /// [adj] is not an ARM modified immediate.
  AsmJitError _adjustSp(int adj, bool add) {
    final instId = add ? A32InstId.kAdd : A32InstId.kSub;
    const spReg = A32Gp(A32Gp.kIdSp);
    if (encodeAArch32Imm(adj) != null) {
      return _emit(instId, [spReg, spReg, adj]);
    }
    const ip = A32Gp(_kIdIp);
    var err = _emit(A32InstId.kMovw, [ip, adj & 0xFFFF]);
    if (err == AsmJitError.ok && (adj >> 16) != 0) {
      err = _emit(A32InstId.kMovt, [ip, adj >> 16]);
    }
    if (err != AsmJitError.ok) return err;
    return _emit(instId, [spReg, spReg, ip]);
  }

  /// `emit_prolog()`.
  AsmJitError emitProlog(FuncFrame frame) {
    if (frame.hasDynamicAlignment()) return AsmJitError.invalidState;

    final gpSaved = frame.savedRegs(RegGroup.gp) & 0xFFFF;
    if (gpSaved != 0) {
      final err = _emit(A32InstId.kPush, [A32RegList(gpSaved)]);
      if (err != AsmJitError.ok) return err;

      if (frame.hasPreservedFP) {
        // FP points to the saved LR (the highest register pushed).
        final count = A32RegList(gpSaved).count;
        final err = _emit(A32InstId.kAdd,
            [const A32Gp(_kIdFp), const A32Gp(A32Gp.kIdSp), (count - 1) * 4]);
        if (err != AsmJitError.ok) return err;
      }
    }

    for (final (first, count) in _dRuns(frame.savedRegs(RegGroup.vec))) {
      final err = _emit(_kVpushF64, [A32VecList(A32Vec.d(first), count)]);
      if (err != AsmJitError.ok) return err;
    }

    if (frame.hasStackAdjustment) {
      final err = _adjustSp(frame.stackAdjustment, false);
      if (err != AsmJitError.ok) return err;
    }

    return AsmJitError.ok;
  }

  /// `emit_epilog()`.
  AsmJitError emitEpilog(FuncFrame frame) {
    if (frame.hasDynamicAlignment()) return AsmJitError.invalidState;

    if (frame.hasStackAdjustment) {
      final err = _adjustSp(frame.stackAdjustment, true);
      if (err != AsmJitError.ok) return err;
    }

    for (final (first, count)
        in _dRuns(frame.savedRegs(RegGroup.vec)).reversed) {
      final err = _emit(_kVpopF64, [A32VecList(A32Vec.d(first), count)]);
      if (err != AsmJitError.ok) return err;
    }

    final gpSaved = frame.savedRegs(RegGroup.gp) & 0xFFFF;
    if ((gpSaved & (1 << _kIdLr)) != 0) {
      // Return by popping the saved LR into PC.
      return _emit(A32InstId.kPop,
          [A32RegList((gpSaved & ~(1 << _kIdLr)) | (1 << A32Gp.kIdPc))]);
    }

    if (gpSaved != 0) {
      final err = _emit(A32InstId.kPop, [A32RegList(gpSaved)]);
      if (err != AsmJitError.ok) return err;
    }
    return _emit(A32InstId.kBx, [const A32Gp(_kIdLr)]);
  }
}
