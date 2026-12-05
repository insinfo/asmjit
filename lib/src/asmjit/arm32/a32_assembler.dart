/// AArch32 (A32, ARM state) assembler.
///
/// **No upstream counterpart** (upstream asmjit has no AArch32 backend).
/// [A32Assembler] mirrors the AArch64 assembler (arm/a64_assembler.dart,
/// upstream `a64::Assembler`): `emit()` encodes an instruction through the
/// A32 forms generated from upstream's `db/isa_aarch32.json`
/// (a32_emit.dart), the typed API comes from [A32EmitterExplicit], and
/// labels, sections, alignment, data and relocations are the ones of
/// [BaseAssembler] and [CodeHolder]. Branches, `adr` and PC-relative loads
/// to labels use the AArch32 offset formats of upstream's
/// asmjit/core/fixup.h.
///
/// ```dart
/// final code = CodeHolder(env: Environment.arm());
/// final a = A32Assembler(code);
/// final loop = a.newLabel();
/// a.mov(r1, 0);
/// a.bind(loop);
/// a.add(r1, r1, r0);
/// a.subs(r0, r0, 1);
/// a.b(A32Cond.ne, loop);
/// a.mov(r0, r1);
/// a.bx(lr);
/// ```
library;

import 'dart:typed_data';

import '../core/assembler.dart';
import '../core/code_holder.dart';
import '../core/const_pool.dart';
import '../core/emitter.dart';
import '../core/emitter_utils.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/globals.dart' show AlignMode;
import '../core/labels.dart';
import 'a32.dart';
import 'a32_emit.dart';
import 'a32_emitter.dart';
import 'a32_formatter.dart';
import 'a32_inst_api.dart';
import 'a32_inst_db.g.dart';

/// AArch32 assembler (A32 encodings).
class A32Assembler extends BaseAssembler with A32EmitterExplicit<A32Assembler> {
  A32Assembler(super.code);

  /// `NOP` (A32 encoding of the hint).
  static const int kNop = 0xE320F000;

  late final A32Encoder _encoder = A32Encoder(code, currentSection);

  /// The target environment (`environment()`).
  Environment get environment => code.env;

  @override
  void onSectionChanged(Section section) => _encoder.section = section;

  /// Emits the instruction [instId] (an [A32InstId], optionally composed
  /// with data types and a condition code by [A32Inst.compose]) with [ops]:
  /// registers ([A32Gp], [A32Vec]), memory operands ([A32Mem]), immediates
  /// (`int`, `double`, `Imm`), shifts ([A32ShiftOp]), register lists
  /// ([A32RegList], [A32VecList]) and [Label]s.
  ///
  /// With [DiagnosticOptions.kValidateAssembler] the instruction is first
  /// validated by [a32Validate]. An instruction that cannot be encoded
  /// throws [A32EmitError] after reporting the error as
  /// `EmitterUtils::log_instruction_failed()` does; with a logger, an
  /// emitted instruction is logged as `log_instruction_emitted()`.
  @override
  void emit(int instId, List<Object> ops) {
    instructionCount++;
    void format(StringBuffer sb, int flags) =>
        A32Formatter.formatInstruction(sb, flags, this, instId, ops);

    if ((diagnosticOptions & DiagnosticOptions.kValidateAssembler) != 0) {
      final err = a32Validate(instId, ops);
      if (err != AsmJitError.ok) {
        throw AsmJitException(
            err, EmitterUtils.logInstructionFailed(this, err, format));
      }
    }
    try {
      final start = buffer.length;
      try {
        _encoder.emit(instId, ops);
      } on A32EmitError catch (e) {
        EmitterUtils.logInstructionFailed(this, e.asmJitError, format);
        rethrow;
      }
      if (logger == null) return;
      EmitterUtils.logInstructionEmitted(
          this, format, buffer.bytes.sublist(start), 0, 0);
    } finally {
      resetInlineComment();
    }
  }

  /// Aligns the current offset: NOP instructions for code, zeros for data.
  @override
  void align(AlignMode alignMode, int alignment) {
    var i = alignPadding(alignment);
    if (i == 0) return;
    switch (alignMode) {
      case AlignMode.code:
        if ((offset & 0x3) != 0) {
          throw AsmJitException(AsmJitError.invalidState,
              'Code alignment at an offset that is not a multiple of 4');
        }
        while (i >= 4) {
          buffer.emit32(kNop);
          i -= 4;
        }
      case AlignMode.data:
      case AlignMode.zero:
        buffer.emitZeros(i);
    }
    logAlign(alignment);
  }

  // ===========================================================================
  // Constants
  // ===========================================================================

  /// Loads the 32-bit [value] into [rd] with the shortest sequence: `mov`
  /// or `mvn` of an ARM modified immediate, otherwise `movw` (and `movt`
  /// when the upper half is not zero), as LLVM materializes constants for
  /// ARMv7.
  void movImm32(A32Gp rd, int value, [A32Cond cond = A32Cond.al]) {
    final v = value & 0xFFFFFFFF;
    if (encodeAArch32Imm(v) != null) {
      emit(A32Inst.compose(A32InstId.kMov, cond: cond), [rd, v]);
    } else if (encodeAArch32Imm(~v & 0xFFFFFFFF) != null) {
      emit(A32Inst.compose(A32InstId.kMvn, cond: cond), [rd, ~v & 0xFFFFFFFF]);
    } else {
      emit(A32Inst.compose(A32InstId.kMovw, cond: cond), [rd, v & 0xFFFF]);
      if ((v >> 16) != 0) {
        emit(A32Inst.compose(A32InstId.kMovt, cond: cond), [rd, v >> 16]);
      }
    }
  }

  ConstPool? _pool;
  Label? _poolLabel;

  /// Adds [bytes] to the literal pool; returns the PC-relative address of
  /// the constant ([embedLiteralPool] places the pool).
  A32Mem _literal(List<int> bytes) {
    final pool = _pool ??= ConstPool();
    final label = _poolLabel ??= newLabel();
    return A32Mem.label(label, pool.add(bytes));
  }

  /// `ldr rd, =value`: loads [value] from the literal pool (as LLVM's
  /// `ldr Rd, =imm` and `.ltorg`). The pool must be placed within 4 KB by
  /// [embedLiteralPool].
  void ldrLiteral(A32Gp rd, int value, [A32Cond cond = A32Cond.al]) {
    final data = ByteData(4)..setUint32(0, value & 0xFFFFFFFF, Endian.little);
    emit(A32Inst.compose(A32InstId.kLdr, cond: cond),
        [rd, _literal(data.buffer.asUint8List())]);
  }

  /// `vldr dd, =value` / `vldr sd, =value`: loads the floating point
  /// [value] from the literal pool (within 1 KB of the pool).
  void vldrLiteral(A32Vec vd, double value, [A32Cond cond = A32Cond.al]) {
    final List<int> bytes;
    final A32DataType dt;
    if (vd.isD) {
      bytes = (ByteData(8)..setFloat64(0, value, Endian.little))
          .buffer
          .asUint8List();
      dt = A32DataType.f64;
    } else {
      bytes = (ByteData(4)..setFloat32(0, value, Endian.little))
          .buffer
          .asUint8List();
      dt = A32DataType.f32;
    }
    emit(A32Inst.compose(A32InstId.kVldr, dt: dt, cond: cond),
        [vd, _literal(bytes)]);
  }

  /// Places the literal pool at the current position (`.ltorg`), aligned
  /// to its largest constant, and starts a new one.
  void embedLiteralPool() {
    final pool = _pool;
    final label = _poolLabel;
    if (pool == null || label == null) return;
    embedConstPool(label, pool);
    _pool = null;
    _poolLabel = null;
  }
}
