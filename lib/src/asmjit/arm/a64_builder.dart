/// AsmJit AArch64 Builder.
///
/// Port of asmjit/arm/a64builder.h.
library;

import '../core/builder.dart';
import '../core/code_holder.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/inst_api.dart';
import '../core/labels.dart';
import 'a64_assembler.dart';
import 'a64_emit_helper.dart';
import 'a64_emitter.dart';
import 'a64_serializer.dart';

/// AArch64 Builder (`a64::Builder`).
///
/// Records the instructions of the typed API ([A64EmitterExplicit], the same
/// as [A64Assembler]) as nodes that can be inspected and changed before
/// [finalize] serializes them to an [A64Assembler] attached to [code].
class A64Builder extends BaseBuilder with A64EmitterExplicit<A64Builder> {
  /// The code holder the builder is attached to.
  final CodeHolder code;

  /// Creates a builder attached to [code] (`Builder(CodeHolder*)`); its
  /// labels are the labels of [code].
  A64Builder(this.code) : super(labelManager: code.labelManager);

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

  /// Labels are the labels of [code] (`new_label()`).
  @override
  Label newLabel() => code.newLabel();

  @override
  Operand operandOf(Object o) => a64OperandOf(o) ?? super.operandOf(o);

  /// `InstAPI::validate()` of the target architecture (used with
  /// `DiagnosticOptions.kValidateIntermediate`).
  @override
  AsmJitError validateInstruction(
          int instId, List<Operand> operands, int options, BaseReg? extraReg) =>
      InstAPI.validate(code.env.arch, instId, operands,
          options: options, extraReg: extraReg);

  /// Serializes the nodes to a new [A64Assembler] attached to [code]
  /// (`Builder::finalize()`), which gets the builder's diagnostic options.
  void finalize() {
    final assembler = A64Assembler(code)
      ..diagnosticOptions |= diagnosticOptions;
    serializeTo(A64Serializer(assembler));
  }
}
