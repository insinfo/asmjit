/// AsmJit x86/x64 Builder.
///
/// Port of asmjit/x86/x86builder.h.
library;

import '../core/builder.dart';
import '../core/code_holder.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/inst_api.dart';
import '../core/labels.dart';
import 'x86_assembler.dart';
import 'x86_emit_helper.dart';
import 'x86_emitter.dart';
import 'x86_serializer.dart';

/// x86/x64 Builder (`x86::Builder`).
///
/// Records the instructions of the typed API ([X86EmitterExplicit],
/// [X86EmitterImplicit], the same as [X86Assembler]) as nodes that can be
/// inspected and changed before [finalize] serializes them to an
/// [X86Assembler] attached to [code].
class X86Builder extends BaseBuilder
    with X86EmitterExplicit<X86Builder>, X86EmitterImplicit<X86Builder> {
  /// The code holder the builder is attached to.
  final CodeHolder code;

  /// Creates a builder attached to [code] (`Builder(CodeHolder*)`).
  X86Builder(this.code);

  @override
  Environment get environment => code.env;

  /// Labels are the labels of [code] (`new_label()`).
  @override
  Label newLabel() => code.newLabel();

  /// `InstAPI::validate()` of the target architecture (used with
  /// `DiagnosticOptions.kValidateIntermediate`).
  @override
  AsmJitError validateInstruction(
          int instId, List<Operand> operands, int options, BaseReg? extraReg) =>
      InstAPI.validate(code.env.arch, instId, operands,
          options: options, extraReg: extraReg);

  /// Emits the function prolog described by [frame] (`emit_prolog()`).
  AsmJitError emitProlog(FuncFrame frame) => X86EmitHelper(this,
          avxEnabled: frame.isAvxEnabled(),
          avx512Enabled: frame.isAvx512Enabled())
      .emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  AsmJitError emitEpilog(FuncFrame frame) => X86EmitHelper(this,
          avxEnabled: frame.isAvxEnabled(),
          avx512Enabled: frame.isAvx512Enabled())
      .emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      X86EmitHelper(this,
              avxEnabled: frame.isAvxEnabled(),
              avx512Enabled: frame.isAvx512Enabled())
          .emitArgsAssignment(frame, args);

  /// Serializes the nodes to a new [X86Assembler] attached to [code]
  /// (`Builder::finalize()`), which gets the builder's diagnostic options.
  void finalize() {
    final assembler = X86Assembler(code)
      ..diagnosticOptions |= diagnosticOptions;
    serializeTo(X86Serializer(assembler));
  }
}
