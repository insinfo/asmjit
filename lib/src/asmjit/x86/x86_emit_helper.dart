// Port of asmjit/x86/x86emithelper_p.h and x86emithelper.cpp: the x86
// `EmitHelper` (register moves, argument moves, prolog and epilog).

import '../core/compiler.dart';
import '../core/emit_helper.dart';
import '../core/environment.dart';
import '../core/arch.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart';
import '../core/type.dart';
import 'x86.dart';
import 'x86_emitter.dart';
import 'x86_inst_db.g.dart';
import 'x86_operands.dart';
import 'x86_simd.dart';

/// `EmitHelperInstructionIds`.
class X86EmitHelperInstructionIds {
  final List<int> _movdMovss;
  final List<int> _movqMovsd;
  final List<int> _movupsMovaps;
  final List<int> _movupdMovapd;
  final List<int> _movdquMovdqa;
  final int _movlps;
  final List<int> _cvtss2sdCvtsd2ss;
  final List<int> _cvtps2pdCvtpd2ps;

  const X86EmitHelperInstructionIds(
      this._movdMovss,
      this._movqMovsd,
      this._movupsMovaps,
      this._movupdMovapd,
      this._movdquMovdqa,
      this._movlps,
      this._cvtss2sdCvtsd2ss,
      this._cvtps2pdCvtpd2ps);

  int get movd => _movdMovss[0];
  int get movss => _movdMovss[1];
  int movdOrMovss(bool idx) => _movdMovss[idx ? 1 : 0];
  int get movq => _movqMovsd[0];
  int get movsd => _movqMovsd[1];
  int movqOrMovsd(bool idx) => _movqMovsd[idx ? 1 : 0];
  int get movups => _movupsMovaps[0];
  int get movaps => _movupsMovaps[1];
  int movupsOrMovaps(bool idx) => _movupsMovaps[idx ? 1 : 0];
  int get movupd => _movupdMovapd[0];
  int get movapd => _movupdMovapd[1];
  int get movdqu => _movdquMovdqa[0];
  int get movdqa => _movdquMovdqa[1];
  int get movlps => _movlps;
  int get cvtss2sd => _cvtss2sdCvtsd2ss[0];
  int get cvtsd2ss => _cvtss2sdCvtsd2ss[1];
  int get cvtps2pd => _cvtps2pdCvtpd2ps[0];
  int get cvtpd2ps => _cvtps2pdCvtpd2ps[1];
}

/// `_emit_helper_instruction_ids`.
const List<X86EmitHelperInstructionIds> x86EmitHelperInstructionIds = [
  // SSE/SSE2
  X86EmitHelperInstructionIds(
    [X86InstId.kMovd, X86InstId.kMovss],
    [X86InstId.kMovq, X86InstId.kMovsd],
    [X86InstId.kMovups, X86InstId.kMovaps],
    [X86InstId.kMovupd, X86InstId.kMovapd],
    [X86InstId.kMovdqu, X86InstId.kMovdqa],
    X86InstId.kMovlps,
    [X86InstId.kCvtss2sd, X86InstId.kCvtsd2ss],
    [X86InstId.kCvtps2pd, X86InstId.kCvtpd2ps],
  ),
  // AVX/AVX-512
  X86EmitHelperInstructionIds(
    [X86InstId.kVmovd, X86InstId.kVmovss],
    [X86InstId.kVmovq, X86InstId.kVmovsd],
    [X86InstId.kVmovups, X86InstId.kVmovaps],
    [X86InstId.kVmovupd, X86InstId.kVmovapd],
    [X86InstId.kVmovdqu, X86InstId.kVmovdqa],
    X86InstId.kVmovlps,
    [X86InstId.kVcvtss2sd, X86InstId.kVcvtsd2ss],
    [X86InstId.kVcvtps2pd, X86InstId.kVcvtpd2ps],
  ),
];

/// The x86 register of [type] with [id] (`Reg(signature, id)`).
BaseReg x86RegOf(RegType type, int id) => switch (type) {
      RegType.gp8Lo => X86Gp.r8(id),
      RegType.gp8Hi => X86Gp.r8h(id),
      RegType.gp16 => X86Gp.r16(id),
      RegType.gp32 => X86Gp.r32(id),
      RegType.gp64 => X86Gp.r64(id),
      RegType.vec128 => X86Xmm(id),
      RegType.vec256 => X86Ymm(id),
      RegType.vec512 => X86Zmm(id),
      RegType.mask => X86KReg(id),
      RegType.x86Mm => X86Mm(id),
      RegType.x86St => X86St(id),
      _ => throw AsmJitException(
          AsmJitError.invalidRegType, 'no x86 register of type $type'),
    };

/// The register type of the x86 register [reg] (`reg_type()`).
RegType x86RegTypeOf(BaseReg reg) => reg.type;

/// Converts the neutral operands of the emit helpers to x86 operands.
Operand x86OperandOf(Object op) {
  if (op is RegOperand) return x86RegOf(op.regType, op.regId);
  if (op is MemOperand) {
    return X86Mem(
      base:
          op.baseType == RegType.none ? null : x86RegOf(op.baseType, op.baseId),
      index: op.hasIndex ? x86RegOf(op.indexType, op.indexId) : null,
      displacement: op.offset,
      size: op.size,
      regHome: op.regHome,
    );
  }
  if (op is int) return Imm(op);
  if (op is Operand) return op;
  throw ArgumentError.value(op, 'op', 'not an operand');
}

/// [EmitHelperTarget] of an x86 emitter (`BaseEmitter`): an assembler, a
/// builder or a compiler (at its cursor), through `emit()` of the typed
/// instruction API ([X86EmitterExplicit]).
class X86EmitterTarget implements EmitHelperTarget {
  final X86EmitterExplicit emitter;

  X86EmitterTarget(this.emitter);

  @override
  Arch get arch => emitter.environment.arch;

  @override
  Environment get environment => emitter.environment;

  @override
  RegType get gpRegType => arch.is64Bit ? RegType.gp64 : RegType.gp32;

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
        switch (x86OperandOf(op)) {
          final Imm imm => imm.value,
          final LabelOp l => l.label,
          final o => o,
        }
    ]);
    return AsmJitError.ok;
  }
}

/// `kmovInstFromSize()`.
int _kmovInstFromSize(int size) => switch (size) {
      1 => X86InstId.kKmovb,
      2 => X86InstId.kKmovw,
      4 => X86InstId.kKmovd,
      8 => X86InstId.kKmovq,
      _ => _kIdNone,
    };

/// `reg_size_to_gp_signature_table`.
RegType _regSizeToGpType(int size) => switch (size) {
      1 => RegType.gp8Lo,
      2 => RegType.gp16,
      4 => RegType.gp32,
      8 => RegType.gp64,
      _ => RegType.none,
    };

/// `make_cast_op()`.
int _makeCastOp(TypeId dst, TypeId src) => (dst.value << 8) | src.value;

/// `RegUtils::signature_of_vec_by_size()`, used by `emit_arg_move()` for
/// vector moves.
///
/// Deviation (upstream bug, proved by running upstream, see
/// tool/upstream_func/args_dump.cpp and test/asmjit/upstream_args_test.dart):
/// upstream computes `ctz((size | 0x40) & 0x0F) - 4 + kVec128`, which is
/// kVec32/kVec64 for 4/8 bytes (types x86 has no registers of: logged as
/// `<Reg-9>`/`<Reg-10>`, encoded as XMM) and `ctz(0)` (undefined) for 16,
/// 32 and 64 bytes. Swapping two `double` arguments (`assign_all(xmm1,
/// xmm0)`) fails with kInvalidInstruction in an arm64 build of upstream and
/// moves `<Reg-7>` registers in an x86-64 build. The port uses XMM, YMM and
/// ZMM by size.
RegType _vecTypeBySize(int size) => size <= 16
    ? RegType.vec128
    : size <= 32
        ? RegType.vec256
        : RegType.vec512;

/// `x86::EmitHelper`.
class X86EmitHelper extends BaseEmitHelper {
  bool _avxEnabled = false;
  bool _avx512Enabled = false;
  X86EmitHelperInstructionIds _ids = x86EmitHelperInstructionIds[0];

  /// An emit helper emitting with [emitter]: an [EmitHelperTarget] or an
  /// x86 emitter ([X86EmitterExplicit]: assembler, builder or compiler).
  X86EmitHelper(Object emitter,
      {bool avxEnabled = false, bool avx512Enabled = false})
      : super(_targetOf(emitter)) {
    reset(this.emitter, avxEnabled, avx512Enabled);
  }

  static EmitHelperTarget _targetOf(Object emitter) =>
      emitter is EmitHelperTarget
          ? emitter
          : X86EmitterTarget(emitter as X86EmitterExplicit);

  bool get isAvxEnabled => _avxEnabled;
  bool get isAvx512Enabled => _avx512Enabled;
  X86EmitHelperInstructionIds get ids => _ids;

  void reset(EmitHelperTarget emitter, bool avxEnabled, bool avx512Enabled) {
    this.emitter = emitter;
    _avxEnabled = avxEnabled || avx512Enabled;
    _avx512Enabled = avx512Enabled;
    _ids = x86EmitHelperInstructionIds[_avxEnabled ? 1 : 0];
  }

  bool get _is64Bit => emitter.arch.is64Bit;

  X86Gp get _zsp => _is64Bit ? X86Gp.rsp : X86Gp.esp;
  X86Gp get _zbp => _is64Bit ? X86Gp.rbp : X86Gp.ebp;
  X86Gp _gpz(int id) => _is64Bit ? X86Gp.r64(id) : X86Gp.r32(id);

  static int _sizeOfOperand(Object op) {
    if (op is RegOperand) return op.regType.sizeInBytes;
    if (op is MemOperand) return op.size;
    return 0;
  }

  // Emit Reg Move
  // -------------

  @override
  AsmJitError emitRegMove(Object dst_, Object src_, TypeId typeId,
      [String? comment]) {
    // Invalid or abstract TypeIds are not allowed.
    assert(typeId.isValid && !typeId.isAbstract);

    Object dst = dst_ is RegOperand
        ? RegOperand.from(dst_)
        : MemOperand.from(dst_ as MemOperand);
    Object src = src_ is RegOperand
        ? RegOperand.from(src_)
        : MemOperand.from(src_ as MemOperand);

    var instId = _kIdNone;
    var memFlags = 0;
    var overrideMemSize = 0;

    const kDstMem = 0x1;
    const kSrcMem = 0x2;

    // Detect memory operands and patch them to have the same size as the
    // register. BaseCompiler always sets memory size of allocs and spills, so
    // it shouldn't be really necessary, however, after this function was
    // separated from Compiler it's better to make sure that the size is
    // always specified, as we can use 'movzx' and 'movsx' that rely on it.
    if (dst is MemOperand) {
      memFlags |= kDstMem;
      dst.setSize(_sizeOfOperand(src));
    }
    if (src is MemOperand) {
      memFlags |= kSrcMem;
      src.setSize(_sizeOfOperand(dst));
    }

    switch (typeId) {
      case TypeId.int8:
      case TypeId.uint8:
      case TypeId.int16:
      case TypeId.uint16:
        // Special case - 'movzx' load.
        if ((memFlags & kSrcMem) != 0) {
          instId = X86InstId.kMovzx;
          (dst as RegOperand).setRegType(RegType.gp32);
          break;
        }

        if (memFlags == 0) {
          // Change both destination and source registers to GPD (safer, no
          // dependencies).
          (dst as RegOperand).setRegType(RegType.gp32);
          (src as RegOperand).setRegType(RegType.gp32);
        }
        instId = X86InstId.kMov;
        break;

      case TypeId.int32:
      case TypeId.uint32:
      case TypeId.int64:
      case TypeId.uint64:
        instId = X86InstId.kMov;
        break;

      case TypeId.mmx32:
        instId = X86InstId.kMovd;
        if (memFlags != 0) break;
        instId = X86InstId.kMovq;
        break;

      case TypeId.mmx64:
        instId = X86InstId.kMovq;
        break;
      case TypeId.mask8:
        instId = X86InstId.kKmovb;
        break;
      case TypeId.mask16:
        instId = X86InstId.kKmovw;
        break;
      case TypeId.mask32:
        instId = X86InstId.kKmovd;
        break;
      case TypeId.mask64:
        instId = X86InstId.kKmovq;
        break;

      default:
        final scalarTypeId = typeId.scalarType;
        if (typeId.isVec32 && memFlags != 0) {
          overrideMemSize = 4;
          instId = _ids.movdOrMovss(scalarTypeId == TypeId.float32);
          break;
        }

        if (typeId.isVec64 && memFlags != 0) {
          overrideMemSize = 8;
          instId = _ids.movqOrMovsd(scalarTypeId == TypeId.float64);
          break;
        }

        if (scalarTypeId == TypeId.float32) {
          instId = _ids.movaps;
        } else if (scalarTypeId == TypeId.float64) {
          instId = _ids.movapd;
        } else if (!_avx512Enabled) {
          instId = _ids.movdqa;
        } else {
          instId = X86InstId.kVmovdqa32;
        }
        break;
    }

    if (instId == _kIdNone) return AsmJitError.invalidState;

    if (overrideMemSize != 0) {
      if (dst is MemOperand) dst.setSize(overrideMemSize);
      if (src is MemOperand) src.setSize(overrideMemSize);
    }

    emitter.setInlineComment(comment);
    return emitter.emit(instId, [dst, src]);
  }

  // Emit Arg Move
  // -------------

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

    var dstSize = dstTypeId.sizeInBytes;
    var srcSize = srcTypeId.sizeInBytes;

    var instId = _kIdNone;
    var vexScalarCvt = false;

    final srcIsReg = src is RegOperand;
    final srcIsMem = src is MemOperand;
    final srcGroup = srcIsReg ? src.group : null;

    // Not a real loop, just 'break' is nicer than 'goto'.
    found:
    for (;;) {
      if (dstTypeId.isInt) {
        // Sign extend.
        if (srcTypeId.isInt) {
          final castOp = _makeCastOp(dstTypeId, srcTypeId);
          if (castOp == _makeCastOp(TypeId.int16, TypeId.int8) ||
              castOp == _makeCastOp(TypeId.int32, TypeId.int8) ||
              castOp == _makeCastOp(TypeId.int64, TypeId.int8) ||
              castOp == _makeCastOp(TypeId.int32, TypeId.int16) ||
              castOp == _makeCastOp(TypeId.int64, TypeId.int16) ||
              castOp == _makeCastOp(TypeId.int64, TypeId.int32)) {
            // Sign extend by using 'movsx' or 'movsxd'.
            instId = castOp == _makeCastOp(TypeId.int64, TypeId.int32)
                ? X86InstId.kMovsxd
                : X86InstId.kMovsx;

            dst.setRegType(_regSizeToGpType(dstSize));
            if (srcIsReg) src.setRegType(_regSizeToGpType(srcSize));
            break found;
          }
        }

        // Zero extend.
        if (srcTypeId.isInt || src_ is MemOperand) {
          final movSize = srcSize < dstSize ? srcSize : dstSize;
          if (movSize <= 4) dstSize = 4;

          // Zero extend by using 'movzx' or 'mov'.
          instId = movSize < 4 ? X86InstId.kMovzx : X86InstId.kMov;
          srcSize = srcSize < movSize ? srcSize : movSize;

          dst.setRegType(_regSizeToGpType(dstSize));
          if (srcIsReg) src.setRegType(_regSizeToGpType(srcSize));
          break found;
        }

        // NOTE: The previous branch caught all memory sources, from here
        // it's always register to register conversion, so catch the
        // remaining cases.
        srcSize = srcSize < dstSize ? srcSize : dstSize;

        if (srcTypeId.isMmx) {
          // 64-bit move.
          instId = X86InstId.kMovq;
          if (srcSize == 8) break found;

          // 32-bit move.
          instId = X86InstId.kMovd;
          dst.setRegType(RegType.gp32);
          break found;
        }

        if (srcTypeId.isMask) {
          instId = _kmovInstFromSize(srcSize);
          dst.setRegType(srcSize <= 4 ? RegType.gp32 : RegType.gp64);
          break found;
        }

        if (srcTypeId.isVec) {
          // 64-bit move.
          instId = _ids.movq;
          if (srcSize == 8) break found;

          // 32-bit move.
          instId = _ids.movd;
          dst.setRegType(RegType.gp32);
          break found;
        }
      }

      if (dstTypeId.isMmx) {
        instId = X86InstId.kMovq;
        srcSize = srcSize < dstSize ? srcSize : dstSize;

        if (srcTypeId.isInt || srcIsMem) {
          // 64-bit move.
          if (srcSize == 8) break found;

          // 32-bit move.
          instId = X86InstId.kMovd;
          if (srcIsReg) src.setRegType(RegType.gp32);
          break found;
        }

        if (srcTypeId.isMmx) break found;

        // This will hurt if AVX is enabled.
        instId = X86InstId.kMovdq2q;
        if (srcTypeId.isVec) break found;
      }

      if (dstTypeId.isMask) {
        srcSize = srcSize < dstSize ? srcSize : dstSize;

        if (srcTypeId.isInt || srcTypeId.isMask || srcIsMem) {
          instId = _kmovInstFromSize(srcSize);
          if (srcGroup == RegGroup.gp && srcSize <= 4) {
            (src as RegOperand).setRegType(RegType.gp32);
          }
          break found;
        }
      }

      // Deviation from upstream (a proven upstream bug, see
      // tool/upstream_repro/func_args_bugs.cpp): upstream only takes this
      // branch for `TypeUtils::is_vec()` destinations, which the scalar
      // TypeId::kFloat32/kFloat64 are not, so assigning a `float`/`double`
      // argument to a vector register with its own type fails with
      // kInvalidState. The port moves them as kFloat32x1/kFloat64x1.
      if (dstTypeId.isVec ||
          dstTypeId == TypeId.float32 ||
          dstTypeId == TypeId.float64) {
        // By default set destination to XMM, will be set to YMM|ZMM if
        // needed.
        dst.setRegType(RegType.vec128);

        // This will hurt if AVX is enabled.
        if (srcIsReg && src.regType == RegType.x86Mm) {
          // 64-bit move.
          instId = X86InstId.kMovq2dq;
          break found;
        }

        // Argument conversion.
        final dstScalarId = dstTypeId.scalarType;
        final srcScalarId = srcTypeId.scalarType;

        // Deviation from upstream (a proven upstream bug, see
        // tool/upstream_repro/func_args_bugs.cpp): upstream converts f64 to
        // f32 with `cvtss2sd`/`cvtps2pd` and f32 to f64 with
        // `cvtsd2ss`/`cvtpd2ps` (the instructions of the other direction:
        // `double` 2.5 assigned as kFloat32x1 reads 0), and with AVX emits
        // the scalar `vcvtss2sd`/`vcvtsd2ss` with two operands, which fails
        // with kInvalidInstruction. The port uses the instructions of the
        // conversion and gives the scalar VEX forms the destination as the
        // first source (the upper elements are kept, as with SSE).
        if (dstScalarId == TypeId.float32 && srcScalarId == TypeId.float64) {
          srcSize = dstSize * 2 < srcSize ? dstSize * 2 : srcSize;
          dstSize = srcSize ~/ 2;

          if (srcSize <= 8) {
            instId = _ids.cvtsd2ss;
            vexScalarCvt = _avxEnabled;
          } else {
            instId = _ids.cvtpd2ps;
          }

          if (dstSize == 32) dst.setRegType(RegType.vec256);
          if (srcIsReg) src.setRegType(_vecTypeBySize(srcSize));
          break found;
        }

        if (dstScalarId == TypeId.float64 && srcScalarId == TypeId.float32) {
          srcSize = (dstSize < srcSize * 2 ? dstSize : srcSize * 2) ~/ 2;
          dstSize = srcSize * 2;

          if (srcSize <= 4) {
            instId = _ids.cvtss2sd;
            vexScalarCvt = _avxEnabled;
          } else {
            instId = _ids.cvtps2pd;
          }

          dst.setRegType(_vecTypeBySize(dstSize));
          if (srcIsReg && srcSize >= 32) src.setRegType(RegType.vec256);
          break found;
        }

        srcSize = srcSize < dstSize ? srcSize : dstSize;
        if (srcGroup == RegGroup.gp || srcIsMem) {
          // 32-bit move.
          if (srcSize <= 4) {
            instId = _ids.movd;
            if (srcIsReg) src.setRegType(RegType.gp32);
            break found;
          }

          // 64-bit move.
          if (srcSize == 8) {
            instId = _ids.movq;
            break found;
          }
        }

        if (srcGroup == RegGroup.vec || srcIsMem) {
          instId = _ids.movupsOrMovaps(
              !(srcIsMem && srcSize < emitter.environment.stackAlignment));
          final type = _vecTypeBySize(srcSize);
          dst.setRegType(type);
          if (srcIsReg) src.setRegType(type);
          break found;
        }
      }

      return AsmJitError.invalidState;
    }

    if (srcIsMem) src.setSize(srcSize);

    emitter.setInlineComment(comment);
    if (vexScalarCvt) return emitter.emit(instId, [dst, dst, src]);
    return emitter.emit(instId, [dst, src]);
  }

  @override
  AsmJitError emitRegSwap(RegOperand a, RegOperand b, [String? comment]) {
    if (a.isGp && b.isGp) {
      emitter.setInlineComment(comment);
      return emitter.emit(X86InstId.kXchg, [a, b]);
    } else {
      return AsmJitError.invalidState;
    }
  }

  // Emit Prolog & Epilog
  // --------------------

  /// `get_xmm_mov_inst()`.
  static int _getXmmMovInst(FuncFrame frame) {
    final avx = frame.isAvxEnabled();
    final aligned = frame.hasAlignedVecSaveRestore;
    return aligned
        ? (avx ? X86InstId.kVmovaps : X86InstId.kMovaps)
        : (avx ? X86InstId.kVmovups : X86InstId.kMovups);
  }

  /// `X86Internal_setup_save_restore_info()`: the register type,
  /// instruction and size used to save/restore registers of [group].
  static (RegType, int, int) _setupSaveRestoreInfo(
      RegGroup group, FuncFrame frame) {
    switch (group) {
      case RegGroup.vec:
        return (RegType.vec128, _getXmmMovInst(frame), 16);
      case RegGroup.mask:
        return (RegType.mask, X86InstId.kKmovq, 8);
      case RegGroup.x86Mm:
        return (RegType.x86Mm, X86InstId.kMovq, 8);
      default:
        // This would be a bug in AsmJit if hit.
        throw AsmJitException(AsmJitError.invalidState, 'save/restore');
    }
  }

  static const List<RegGroup> _extraGroups = [
    RegGroup.vec,
    RegGroup.mask,
    RegGroup.x86Mm,
  ];

  static Iterable<int> _bits(int mask) sync* {
    var m = mask & 0xFFFFFFFF;
    while (m != 0) {
      var bit = 0;
      while ((m >> bit) & 1 == 0) {
        bit++;
      }
      m &= m - 1;
      yield bit;
    }
  }

  /// `emit_prolog()`.
  AsmJitError emitProlog(FuncFrame frame) {
    var gpSaved = frame.savedRegs(RegGroup.gp);

    final zsp = _zsp; // ESP|RSP register.
    final zbp = _zbp; // EBP|RBP register.
    var saReg = zsp; // Stack-arguments base pointer.

    // Emit: 'endbr32' or 'endbr64' (indirect branch protection).
    if (frame.hasIndirectBranchProtection) {
      final instId = _is64Bit ? X86InstId.kEndbr64 : X86InstId.kEndbr32;
      emitter.emit(instId, const []);
    }

    // Emit: 'push zbp'
    //       'mov  zbp, zsp'.
    if (frame.hasPreservedFP) {
      gpSaved &= ~(1 << _kIdBp);
      emitter.emit(X86InstId.kPush, [zbp]);
      emitter.emit(X86InstId.kMov, [zbp, zsp]);
    }

    // Emit: 'push gp' sequence.
    for (final id in _bits(gpSaved)) {
      emitter.emit(X86InstId.kPush, [_gpz(id)]);
    }

    // Emit: 'mov sa_reg, zsp'.
    final saRegId = frame.saRegId;
    if (saRegId != 0xFF && saRegId != _kIdSp) {
      saReg = _gpz(saRegId);
      if (frame.hasPreservedFP) {
        if (saRegId != _kIdBp) {
          emitter.emit(X86InstId.kMov, [saReg, zbp]);
        }
      } else {
        emitter.emit(X86InstId.kMov, [saReg, zsp]);
      }
    }

    // Emit: 'and zsp, StackAlignment'.
    if (frame.hasDynamicAlignment()) {
      emitter.emit(X86InstId.kAnd, [zsp, -frame.finalStackAlignment]);
    }

    // Emit: 'sub zsp, StackAdjustment'.
    if (frame.hasStackAdjustment) {
      emitter.emit(X86InstId.kSub, [zsp, frame.stackAdjustment]);
    }

    // Emit: 'mov [zsp + DAOffset], sa_reg'.
    if (frame.hasDynamicAlignment() && frame.hasDaOffset()) {
      final saMem = X86Mem(base: zsp, displacement: frame.daOffset);
      emitter.emit(X86InstId.kMov, [saMem, saReg]);
    }

    // Emit 'movxxx [zsp + X], {[x|y|z]mm, k}'.
    {
      var xOffset = frame.extraRegSaveOffset;
      for (final group in _extraGroups) {
        final regs = frame.savedRegs(group);
        if (regs != 0) {
          final (xType, xInstId, xSize) = _setupSaveRestoreInfo(group, frame);
          for (final id in _bits(regs)) {
            emitter.emit(xInstId, [
              X86Mem(base: zsp, displacement: xOffset),
              x86RegOf(xType, id)
            ]);
            xOffset += xSize;
          }
        }
      }
    }

    return AsmJitError.ok;
  }

  /// `emit_epilog()`.
  AsmJitError emitEpilog(FuncFrame frame) {
    final registerSize = _is64Bit ? 8 : 4;
    var gpSaved = frame.savedRegs(RegGroup.gp);

    final zsp = _zsp; // ESP|RSP register.
    final zbp = _zbp; // EBP|RBP register.

    // Don't emit 'pop zbp' in the pop sequence, this case is handled
    // separately.
    if (frame.hasPreservedFP) gpSaved &= ~(1 << _kIdBp);

    // Emit 'movxxx {[x|y|z]mm, k}, [zsp + X]'.
    {
      var xOffset = frame.extraRegSaveOffset;
      for (final group in _extraGroups) {
        final regs = frame.savedRegs(group);
        if (regs != 0) {
          final (xType, xInstId, xSize) = _setupSaveRestoreInfo(group, frame);
          for (final id in _bits(regs)) {
            emitter.emit(xInstId, [
              x86RegOf(xType, id),
              X86Mem(base: zsp, displacement: xOffset)
            ]);
            xOffset += xSize;
          }
        }
      }
    }

    final doMmxCleanup = frame.hasMmxCleanup;
    var doAvxCleanup = frame.hasAvxCleanup;

    // Perform automatic AVX cleanup (VZEROUPPER) if there are dirty vector
    // registers.
    if (frame.hasAvxAutoCleanup && frame.dirtyRegs(RegGroup.vec) != 0) {
      doAvxCleanup = true;
    }

    // Emit 'EMMS' if MMX cleanup is enabled.
    if (doMmxCleanup) emitter.emit(X86InstId.kEmms, const []);

    // Emit 'VZEROUPPER' if AVX cleanup is enabled.
    if (doAvxCleanup) emitter.emit(X86InstId.kVzeroupper, const []);

    if (frame.hasPreservedFP) {
      // Emit 'mov zsp, zbp' or 'lea zsp, [zbp - x]'
      final count = frame.pushPopSaveSize - registerSize;
      if (count == 0) {
        emitter.emit(X86InstId.kMov, [zsp, zbp]);
      } else {
        emitter.emit(
            X86InstId.kLea, [zsp, X86Mem(base: zbp, displacement: -count)]);
      }
    } else {
      if (frame.hasDynamicAlignment() && frame.hasDaOffset()) {
        // Emit 'mov zsp, [zsp + DsaSlot]'.
        final saMem = X86Mem(base: zsp, displacement: frame.daOffset);
        emitter.emit(X86InstId.kMov, [zsp, saMem]);
      } else if (frame.hasStackAdjustment) {
        // Emit 'add zsp, StackAdjustment'.
        emitter.emit(X86InstId.kAdd, [zsp, frame.stackAdjustment]);
      }
    }

    // Emit 'pop gp' sequence.
    if (gpSaved != 0) {
      var i = gpSaved;
      var regId = 16;

      do {
        regId--;
        if ((i & 0x8000) != 0) {
          emitter.emit(X86InstId.kPop, [_gpz(regId)]);
        }
        i <<= 1;
      } while (regId != 0);
    }

    // Emit 'pop zbp'.
    if (frame.hasPreservedFP) emitter.emit(X86InstId.kPop, [zbp]);

    // Emit 'ret' or 'ret x'.
    if (frame.hasCalleeStackCleanup()) {
      emitter.emit(X86InstId.kRet, [frame.calleeStackCleanup]);
    } else {
      emitter.emit(X86InstId.kRet, const []);
    }

    return AsmJitError.ok;
  }
}

/// `Gp::kIdSp`.
const int _kIdSp = 4;

/// `Gp::kIdBp`.
const int _kIdBp = 5;

/// `Inst::kIdNone`.
const int _kIdNone = 0;
