/// AsmJit ARM64 Assembler
///
/// High-level ARM64 instruction emission API.

import '../core/code_holder.dart';
import '../core/code_buffer.dart';
import '../core/labels.dart';
import 'a64.dart';
import 'a64_emit.dart';
import 'a64_emit_helper.dart';
import 'a64_emitter.dart';
import 'a64_formatter.dart';
import 'a64_inst_api.dart';
import 'a64_inst_db.g.dart';

import '../core/assembler.dart';
import '../core/emitter.dart';
import '../core/emitter_utils.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/globals.dart' show AlignMode;

/// ARM64 Assembler.
///
/// Provides a high-level API for emitting ARM64 instructions.
/// Handles label binding, relocations, and instruction encoding.
class A64Assembler extends BaseAssembler with A64EmitterExplicit<A64Assembler> {
  /// The buffer of the current section.
  CodeBuffer get _buf => buffer;

  /// Creates an ARM64 assembler for the given code holder.
  A64Assembler(super.code);

  /// The target environment (`environment()`).
  @override
  Environment get environment => code.env;

  /// Emits the function prolog described by [frame] (`emit_prolog()`).
  @override
  AsmJitError emitProlog(FuncFrame frame) =>
      A64EmitHelper(this).emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  @override
  AsmJitError emitEpilog(FuncFrame frame) =>
      A64EmitHelper(this).emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  @override
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      A64EmitHelper(this).emitArgsAssignment(frame, args);

  /// Creates an ARM64 assembler with a new code holder.
  factory A64Assembler.create() {
    final code = CodeHolder();
    return A64Assembler(code);
  }

  /// Port of upstream `a64::Assembler::_emit()` (a64_emit.dart).
  late final A64Emitter _emitter = A64Emitter(code, currentSection);

  @override
  void onSectionChanged(Section section) => _emitter.section = section;

  /// Emits a raw instruction by ID with generic operands (registers,
  /// [A64Mem], integers, [A64ShiftOp], [A64Cond] and [Label]s), encoded as
  /// upstream `a64::Assembler::_emit()`.
  ///
  /// With [DiagnosticOptions.kValidateAssembler] the instruction is first
  /// validated by `a64Validate()` (upstream "strict validation", which
  /// accepts every AArch64 instruction as upstream has no AArch64 validator
  /// yet). An instruction the encoder cannot encode throws [A64EmitError];
  /// a failure is reported as upstream
  /// `EmitterUtils::log_instruction_failed()` does (the error handler gets
  /// the error and its message, such as `InvalidInstruction: add w0, x1,
  /// x2`).
  ///
  /// With a logger, the instruction is logged as upstream
  /// `EmitterUtils::log_instruction_emitted()` does: the upstream instruction
  /// the encoder used (an alternative such as LDUR of LDR included), its
  /// condition code and no relocation part.
  void emit(int instId, List<Object> ops) {
    instructionCount++;
    // Upstream logs the failed instruction with the `inst_id` `_emit()`
    // failed with ([failedUpId]: an alternative such as STUR of STR).
    String failed(AsmJitError err, [int failedUpId = -1]) =>
        EmitterUtils.logInstructionFailed(this, err, (sb, flags) {
          final (upId, cc, upOps) = A64Emitter.toUpstream(instId, ops);
          A64Formatter.formatUpstreamInstruction(sb, flags, this, code.env.arch,
              failedUpId >= 0 ? failedUpId : upId, cc, upOps);
        });

    if ((diagnosticOptions & DiagnosticOptions.kValidateAssembler) != 0) {
      final err = a64Validate(instId, ops);
      if (err != AsmJitError.ok) {
        throw AsmJitException(err, failed(err));
      }
    }
    try {
      final start = buffer.length;
      try {
        _emitter.emit(instId, ops);
      } on A64EmitError catch (e) {
        failed(errorFromString(e.error), e.upInstId);
        rethrow;
      }
      if (logger == null) return;
      final (_, cc, upOps) = A64Emitter.toUpstream(instId, ops);
      final upId = _emitter.lastInstId;
      EmitterUtils.logInstructionEmitted(
          this,
          (sb, flags) => A64Formatter.formatUpstreamInstruction(
              sb, flags, this, code.env.arch, upId, cc, upOps),
          buffer.bytes.sublist(start),
          0,
          0);
    } finally {
      resetInlineComment();
    }
  }

  /// `reset_state()`: also the options of the next instruction.
  @override
  void resetState() {
    _emitter.instOptions = 0;
    super.resetState();
  }

  // ===========================================================================
  // Vector arrangements
  // ===========================================================================

  static const _arrangements = [
    [A64Layout.b8, A64Layout.b16],
    [A64Layout.h4, A64Layout.h8],
    [A64Layout.s2, A64Layout.s4],
    [A64Layout.d1, A64Layout.d2],
  ];

  /// Element size (0 = B, 1 = H, 2 = S, 3 = D) of [v]: its arrangement, or
  /// the register size of a scalar register.
  static int _elementSize(A64Vec v) => switch (v.layout) {
        A64Layout.b8 || A64Layout.b16 => 0,
        A64Layout.h4 || A64Layout.h8 => 1,
        A64Layout.s2 || A64Layout.s4 => 2,
        A64Layout.d1 || A64Layout.d2 => 3,
        _ => switch (v.sizeBits) {
            8 => 0,
            16 => 1,
            32 => 2,
            64 => 3,
            _ => throw ArgumentError('Unsupported vector element size: '
                '${v.sizeBits}. Use explicit layout (e.g. .b16, .s4).'),
          },
      };

  /// Whether [v] is a 128-bit vector: its arrangement or size, else [wide].
  static bool _isQ(A64Vec v, bool wide) => switch (v.layout) {
        A64Layout.b16 ||
        A64Layout.h8 ||
        A64Layout.s4 ||
        A64Layout.d2 ||
        A64Layout.q1 =>
          true,
        A64Layout.b8 || A64Layout.h4 || A64Layout.s2 || A64Layout.d1 => false,
        A64Layout.none => v.sizeBits == 128
            ? true
            : v.sizeBits == 64
                ? false
                : wide,
      };

  /// [v] with the arrangement of [size] elements in a 128-bit ([q]) or
  /// 64-bit register (`v.b16()`, `v.s2()`...).
  static A64Vec _arr(A64Vec v, int size, bool q) {
    if (size < 0 || size >= _arrangements.length) {
      throw ArgumentError('No vector arrangement with ${8 << size}-bit '
          'elements for $v');
    }
    return A64Vec(v.id, q ? 128 : 64, _arrangements[size][q ? 1 : 0]);
  }

  /// [v] as a scalar register of its size (`q0`, `d0`, `s0`...), the form
  /// upstream loads and stores take.
  static A64Vec _scalar(A64Vec v) => A64Vec(v.id, v.sizeBits);

  /// Operands of a "same arrangement" vector instruction: the arrangement of
  /// [rd] (or [wide] when [rd] has neither arrangement nor 64/128-bit size).
  void _vecSame(int instId, List<A64Vec> regs,
      {bool wide = true, int? size, List<Object> extra = const []}) {
    final rd = regs.first;
    final sz = size ?? _elementSize(rd);
    final q = _isQ(rd, wide);
    emit(instId, [for (final r in regs) _arr(r, sz, q), ...extra]);
  }

  /// Bitwise vector instruction (`and v0.16b, v1.16b, v2.16b`).
  void _vecLogic(int instId, List<A64Vec> regs, {bool wide = true}) =>
      _vecSame(instId, regs, wide: wide, size: 0);

  /// FP vector instruction: S or D elements (`fadd v0.4s, ...`).
  void _vecFp(int instId, List<A64Vec> regs, {bool wide = true}) =>
      _vecSame(instId, regs,
          wide: wide, size: _elementSize(regs.first) == 3 ? 3 : 2);

  /// Long instruction (`smull v0.8h, v1.8b, v2.8b`, `smull2` when [q]): the
  /// element size of the narrow sources.
  void _vecLong(int instId, int instId2, A64Vec rd, A64Vec rn, A64Vec rm,
      {required bool q}) {
    final sz = _elementSize(rn);
    emit(q ? instId2 : instId,
        [_arr(rd, sz + 1, true), _arr(rn, sz, q), _arr(rm, sz, q)]);
  }

  /// Narrowing instruction (`xtn v0.8b, v1.8h`, `xtn2` when [q]): the element
  /// size of the narrow destination.
  void _vecNarrow(int instId, int instId2, A64Vec rd, A64Vec rn,
      {required bool q, List<Object> extra = const []}) {
    final sz = _elementSize(rd);
    emit(q ? instId2 : instId,
        [_arr(rd, sz, q), _arr(rn, sz + 1, true), ...extra]);
  }

  // ===========================================================================
  // Data Processing - Immediate
  // ===========================================================================

  /// ADD (immediate); [shift] 12 is `imm12, lsl #12`.
  void addImm(A64Gp rd, A64Gp rn, int imm12, {int shift = 0}) =>
      emit(A64InstId.kAdd, [rd, rn, imm12 << shift]);

  /// SUB (immediate).
  void subImm(A64Gp rd, A64Gp rn, int imm12, {int shift = 0}) =>
      emit(A64InstId.kSub, [rd, rn, imm12 << shift]);

  /// ADDS (immediate).
  void addsImm(A64Gp rd, A64Gp rn, int imm12, {int shift = 0}) =>
      emit(A64InstId.kAdds, [rd, rn, imm12 << shift]);

  /// SUBS (immediate).
  void subsImm(A64Gp rd, A64Gp rn, int imm12, {int shift = 0}) =>
      emit(A64InstId.kSubs, [rd, rn, imm12 << shift]);

  /// CMP (immediate).
  void cmpImm(A64Gp rn, int imm12) => emit(A64InstId.kCmp, [rn, imm12]);

  /// CMN (immediate).
  void cmnImm(A64Gp rn, int imm12) => emit(A64InstId.kCmn, [rn, imm12]);

  // ===========================================================================
  // Data Processing - Register
  // ===========================================================================

  /// Operands of a shifted-register instruction (`add x0, x1, x2, lsl #3`).
  static List<Object> _shifted(List<Object> regs, A64Shift shift, int amount) =>
      [...regs, if (amount != 0) A64ShiftOp(shift, amount)];

  /// AND (register).
  void and(A64Gp rd, A64Gp rn, A64Gp rm,
          {A64Shift shift = A64Shift.lsl, int amount = 0}) =>
      emit(A64InstId.kAnd, _shifted([rd, rn, rm], shift, amount));

  /// AND/ORR/EOR/ANDS (immediate) with a logical (bitmask) immediate; [opc]
  /// is 0 (AND), 1 (ORR), 2 (EOR) or 3 (ANDS).
  void logicalImm(int opc, A64Gp rd, A64Gp rn, int value) => emit(
      const [
        A64InstId.kAnd,
        A64InstId.kOrr,
        A64InstId.kEor,
        A64InstId.kAnds
      ][opc],
      [rd, rn, value]);

  // ===========================================================================
  // Move Instructions
  // ===========================================================================

  /// Loads an immediate: upstream `mov(rd, imm)` (a single MOVZ/MOVN, a
  /// logical ORR or the shortest MOVZ/MOVN + MOVK sequence).
  void movImm64(A64Gp rd, int imm64) => emit(A64InstId.kMov, [rd, imm64]);

  // ===========================================================================
  // Branch Instructions
  // ===========================================================================

  /// A label bound [offset] bytes from the next instruction: the operand of
  /// the PC-relative forms that take a byte offset (upstream takes a label
  /// or an absolute address).
  Label _pcRel(int offset) {
    final label = newLabel();
    code.bindLabel(label, currentSection.id, this.offset + offset);
    return label;
  }

  /// ADR - PC-relative address of [label] (resolved by CodeHolder).
  void adrLabel(A64Gp rd, Label label) => emit(A64InstId.kAdr, [rd, label]);

  /// B.cond - Conditional branch to label.
  void bCond(A64Cond cond, Label label) =>
      emit(A64InstId.kB_cond, [label, cond]);

  /// Convenience conditional branches.
  void beq(Label label) => bCond(A64Cond.eq, label);
  void bne(Label label) => bCond(A64Cond.ne, label);
  void bge(Label label) => bCond(A64Cond.ge, label);
  void blt(Label label) => bCond(A64Cond.lt, label);
  void bgt(Label label) => bCond(A64Cond.gt, label);
  void ble(Label label) => bCond(A64Cond.le, label);

  // ===========================================================================
  // Load/Store Instructions
  // ===========================================================================

  /// LDR (SIMD/FP, immediate).
  void ldrVec(A64Vec vt, A64Gp rn, [int offset = 0]) =>
      emit(A64InstId.kLdr, [_scalar(vt), A64Mem.baseOffset(rn, offset)]);

  /// STR (SIMD/FP, immediate).
  void strVec(A64Vec vt, A64Gp rn, [int offset = 0]) =>
      emit(A64InstId.kStr, [_scalar(vt), A64Mem.baseOffset(rn, offset)]);

  /// LDR (SIMD/FP, unscaled signed offset).
  void ldrVecUnscaled(A64Vec vt, A64Gp rn, [int offset = 0]) =>
      emit(A64InstId.kLdur, [_scalar(vt), A64Mem.baseOffset(rn, offset)]);

  /// STR (SIMD/FP, unscaled signed offset).
  void strVecUnscaled(A64Vec vt, A64Gp rn, [int offset = 0]) =>
      emit(A64InstId.kStur, [_scalar(vt), A64Mem.baseOffset(rn, offset)]);

  /// LDR (SIMD/FP, literal [offset] bytes from this instruction).
  void ldrVecLiteral(A64Vec vt, int offset) =>
      emit(A64InstId.kLdr, [_scalar(vt), A64Mem.label(_pcRel(offset))]);

  /// LDP (post-index) - `ldp rt, rt2, [rn], #offset`.
  void ldpPost(A64Gp rt, A64Gp rt2, A64Gp rn, int offset) =>
      emit(A64InstId.kLdp, [rt, rt2, A64Mem.postIndex(rn, offset)]);

  /// STP (pre-index) - `stp rt, rt2, [rn, #offset]!`.
  void stpPre(A64Gp rt, A64Gp rt2, A64Gp rn, int offset) =>
      emit(A64InstId.kStp, [rt, rt2, A64Mem.preIndex(rn, offset)]);

  // ===========================================================================
  // System Instructions
  // ===========================================================================

  /// Aligns the current offset (`a64::Assembler::align()`): NOP
  /// instructions for code, zeros for data.
  @override
  void align(AlignMode alignMode, int alignment) {
    const kNopA64 = 0xD503201F;
    var i = alignPadding(alignment);
    if (i == 0) return;
    switch (alignMode) {
      case AlignMode.code:
        if ((offset & 0x3) != 0) {
          throw AsmJitException(AsmJitError.invalidState,
              'Code alignment at an offset that is not a multiple of 4');
        }
        while (i >= 4) {
          _buf.emit32(kNopA64);
          i -= 4;
        }
      case AlignMode.data:
      case AlignMode.zero:
        _buf.emitZeros(i);
    }
    logAlign(alignment);
  }

  // ===========================================================================
  // NEON (integer) - Vector ALU
  // ===========================================================================

  void addVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecSame(A64InstId.kAdd, [rd, rn, rm], wide: wide);

  void subVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecSame(A64InstId.kSub, [rd, rn, rm], wide: wide);

  void mulVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecSame(A64InstId.kMul, [rd, rn, rm], wide: wide);

  void andVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecLogic(A64InstId.kAnd, [rd, rn, rm], wide: wide);

  void orrVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecLogic(A64InstId.kOrr, [rd, rn, rm], wide: wide);

  void eorVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecLogic(A64InstId.kEor, [rd, rn, rm], wide: wide);

  // ===========================================================================
  // NEON (Integer) - Misc and Logic
  // ===========================================================================

  void negVec(A64Vec rd, A64Vec rn) => _vecSame(A64InstId.kNeg, [rd, rn]);
  void mvnVec(A64Vec rd, A64Vec rn) => _vecLogic(A64InstId.kMvn, [rd, rn]);
  void clsVec(A64Vec rd, A64Vec rn) => _vecSame(A64InstId.kCls, [rd, rn]);
  void clzVec(A64Vec rd, A64Vec rn) => _vecSame(A64InstId.kClz, [rd, rn]);
  void cntVec(A64Vec rd, A64Vec rn) => _vecLogic(A64InstId.kCnt, [rd, rn]);

  void bicVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecLogic(A64InstId.kBic, [rd, rn, rm], wide: wide);
  void ornVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecLogic(A64InstId.kOrn, [rd, rn, rm], wide: wide);

  // ===========================================================================
  // NEON (FP) - Vector
  // ===========================================================================

  void faddVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecFp(A64InstId.kFadd, [rd, rn, rm], wide: wide);
  void fsubVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecFp(A64InstId.kFsub, [rd, rn, rm], wide: wide);
  void fmulVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecFp(A64InstId.kFmul, [rd, rn, rm], wide: wide);
  void fdivVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecFp(A64InstId.kFdiv, [rd, rn, rm], wide: wide);

  void fmaxVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecFp(A64InstId.kFmax, [rd, rn, rm], wide: wide);
  void fminVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecFp(A64InstId.kFmin, [rd, rn, rm], wide: wide);
  void fmaxnmVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecFp(A64InstId.kFmaxnm, [rd, rn, rm], wide: wide);
  void fminnmVec(A64Vec rd, A64Vec rn, A64Vec rm, {bool wide = true}) =>
      _vecFp(A64InstId.kFminnm, [rd, rn, rm], wide: wide);

  void fcmeqVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecFp(A64InstId.kFcmeq, [rd, rn, rm]);
  void fcmgeVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecFp(A64InstId.kFcmge, [rd, rn, rm]);
  void fcmgtVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecFp(A64InstId.kFcmgt, [rd, rn, rm]);
  void fmlaVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecFp(A64InstId.kFmla, [rd, rn, rm]);
  void fmlsVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecFp(A64InstId.kFmls, [rd, rn, rm]);
  void mlaVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kMla, [rd, rn, rm]);
  void mlsVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kMls, [rd, rn, rm]);
  void sqaddVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kSqadd, [rd, rn, rm]);
  void uqaddVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kUqadd, [rd, rn, rm]);
  void sqsubVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kSqsub, [rd, rn, rm]);
  void uqsubVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kUqsub, [rd, rn, rm]);
  void cmgtVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kCmgt, [rd, rn, rm]);
  void cmhiVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kCmhi, [rd, rn, rm]);
  void cmgeVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kCmge, [rd, rn, rm]);
  void cmhsVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kCmhs, [rd, rn, rm]);
  void sshlVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kSshl, [rd, rn, rm]);
  void ushlVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kUshl, [rd, rn, rm]);
  void smaxVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kSmax, [rd, rn, rm]);
  void umaxVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kUmax, [rd, rn, rm]);
  void sminVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kSmin, [rd, rn, rm]);
  void uminVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kUmin, [rd, rn, rm]);
  void urhaddVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kUrhadd, [rd, rn, rm]);

  /// EXT: `ext Vd.16B, Vn.16B, Vm.16B, #index` (Vd = Vm:Vn >> index*8).
  void extVec(A64Vec rd, A64Vec rn, A64Vec rm, int index) =>
      _vecSame(A64InstId.kExt, [rd, rn, rm], size: 0, extra: [index]);

  void cmtstVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kCmtst, [rd, rn, rm]);
  void cmeqVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecSame(A64InstId.kCmeq, [rd, rn, rm]);

  /// SMULL/SMULL2 (vector), selected by the arrangement of [rn].
  void smullVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecLong(A64InstId.kSmull, A64InstId.kSmull2, rd, rn, rm,
          q: _isQ(rn, false));
  void umullVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecLong(A64InstId.kUmull, A64InstId.kUmull2, rd, rn, rm,
          q: _isQ(rn, false));
  void smlalVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecLong(A64InstId.kSmlal, A64InstId.kSmlal2, rd, rn, rm,
          q: _isQ(rn, false));
  void umlalVec(A64Vec rd, A64Vec rn, A64Vec rm) =>
      _vecLong(A64InstId.kUmlal, A64InstId.kUmlal2, rd, rn, rm,
          q: _isQ(rn, false));

  void shlVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kShl, [rd, rn], extra: [shift]);
  void sliVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kSli, [rd, rn], extra: [shift]);
  void sshrVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kSshr, [rd, rn], extra: [shift]);
  void ushrVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kUshr, [rd, rn], extra: [shift]);
  void ssraVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kSsra, [rd, rn], extra: [shift]);
  void usraVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kUsra, [rd, rn], extra: [shift]);
  void sriVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kSri, [rd, rn], extra: [shift]);
  void urshrVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kUrshr, [rd, rn], extra: [shift]);
  void ursraVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecSame(A64InstId.kUrsra, [rd, rn], extra: [shift]);

  /// RSHRN/RSHRN2 and SHRN/SHRN2: element size and Q from the narrow
  /// destination.
  void rshrnVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecNarrow(A64InstId.kRshrn, A64InstId.kRshrn2, rd, rn,
          q: _isQ(rd, true), extra: [shift]);
  void shrnVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecNarrow(A64InstId.kShrn, A64InstId.kShrn2, rd, rn,
          q: _isQ(rd, true), extra: [shift]);

  /// SSHLL/USHLL(2): element size and Q come from the narrow source.
  void sshllVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecWiden(A64InstId.kSshll, A64InstId.kSshll2, rd, rn, shift);
  void ushllVec(A64Vec rd, A64Vec rn, int shift) =>
      _vecWiden(A64InstId.kUshll, A64InstId.kUshll2, rd, rn, shift);

  void _vecWiden(int instId, int instId2, A64Vec rd, A64Vec rn, int shift) {
    final sz = _elementSize(rn);
    final q = _isQ(rn, true);
    emit(
        q ? instId2 : instId, [_arr(rd, sz + 1, true), _arr(rn, sz, q), shift]);
  }

  void fabsVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFabs, [rd, rn]);
  void fnegVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFneg, [rd, rn]);
  void fsqrtVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFsqrt, [rd, rn]);
  void frintnVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFrintn, [rd, rn]);
  void frintmVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFrintm, [rd, rn]);
  void frintpVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFrintp, [rd, rn]);
  void frintzVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFrintz, [rd, rn]);
  void frintaVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFrinta, [rd, rn]);
  void scvtfVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kScvtf, [rd, rn]);
  void ucvtfVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kUcvtf, [rd, rn]);
  void fcvtzsVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFcvtzs, [rd, rn]);
  void fcvtnsVec(A64Vec rd, A64Vec rn) => _vecFp(A64InstId.kFcvtns, [rd, rn]);

  /// FCVTL/FCVTL2 (single -> double, or half -> single when [rd] has S
  /// elements): `.4s`/`.8h` sources select FCVTL2.
  void fcvtlVec(A64Vec rd, A64Vec rn) {
    final sz = _elementSize(rd) == 3 ? 3 : 2;
    final q = _isQ(rn, true);
    emit(q ? A64InstId.kFcvtl2 : A64InstId.kFcvtl,
        [_arr(rd, sz, true), _arr(rn, sz - 1, q)]);
  }

  /// FCVTN/FCVTN2 (double -> single, or single -> half when [rn] has S
  /// elements): `.4s`/`.8h` destinations select FCVTN2.
  void fcvtnVec(A64Vec rd, A64Vec rn) {
    final sz = _elementSize(rn) == 3 ? 3 : 2;
    final q = _isQ(rd, true);
    emit(q ? A64InstId.kFcvtn2 : A64InstId.kFcvtn,
        [_arr(rd, sz - 1, q), _arr(rn, sz, true)]);
  }

  void frintnS(A64Vec rd, A64Vec rn) => emit(A64InstId.kFrintn, [rd, rn]);
  void frintpS(A64Vec rd, A64Vec rn) => emit(A64InstId.kFrintp, [rd, rn]);
  void frintmS(A64Vec rd, A64Vec rn) => emit(A64InstId.kFrintm, [rd, rn]);
  void frintzS(A64Vec rd, A64Vec rn) => emit(A64InstId.kFrintz, [rd, rn]);
  void frintaS(A64Vec rd, A64Vec rn) => emit(A64InstId.kFrinta, [rd, rn]);

  /// MOVI (per-byte immediate).
  void moviB(A64Vec rd, int imm8) =>
      _vecSame(A64InstId.kMovi, [rd], size: 0, extra: [imm8]);

  // ===========================================================================
  // Vector Moves
  // ===========================================================================

  /// DUP (general): every element of [rd] = [rn].
  void dupGp(A64Vec rd, A64Gp rn) {
    final sz = _elementSize(rd);
    emit(A64InstId.kDup, [_arr(rd, sz, _isQ(rd, true)), sz == 3 ? rn.x : rn.w]);
  }

  // ===========================================================================
  // Prologue/Epilogue Helpers
  // ===========================================================================

  /// Emit a standard AAPCS64 prologue.
  void emitPrologue({int stackSize = 0}) {
    // STP x29, x30, [sp, #-16]! (pre-index: SP moves down by 16).
    stpPre(x29, x30, sp, -16);
    mov(x29, sp);
    if (stackSize > 0) {
      subImm(sp, sp, stackSize);
    }
  }

  /// Emit a standard AAPCS64 epilogue.
  void emitEpilogue({int stackSize = 0}) {
    if (stackSize > 0) {
      addImm(sp, sp, stackSize);
    }
    // LDP x29, x30, [sp], #16 (post-index: restores SP).
    ldpPost(x29, x30, sp, 16);
    ret(x30);
  }

  // ===========================================================================
  // Finalization
  // ===========================================================================

  /// Finalizes the code (label relocations are resolved by [CodeHolder]).
  FinalizedCode finalize() => code.finalize();

  // ===========================================================================
  // Raw Bytes
  // ===========================================================================

  /// Emit raw bytes.
  void emitBytes(List<int> bytes) {
    for (final b in bytes) {
      _buf.emit8(b);
    }
  }

  /// Emit a 32-bit instruction word directly.
  void emit32(int inst) {
    instructionCount++;
    _buf.emit32(inst);
  }
}
