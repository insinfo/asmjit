/// AArch32 (A32) Builder.
///
/// **No upstream counterpart** (upstream has no AArch32 backend); mirrors
/// upstream's `a64::Builder` (arm/a64builder.h, ported in
/// arm/a64_builder.dart).
library;

import '../core/builder.dart';
import '../core/code_holder.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/inst_api.dart';
import '../core/labels.dart';
import 'a32_assembler.dart';
import 'a32_emit_helper.dart';
import 'a32_emitter.dart';
import 'a32_serializer.dart';

/// AArch32 Builder (`a32::Builder`).
///
/// Records the instructions of the typed API ([A32EmitterExplicit], the same
/// as [A32Assembler]) as nodes that can be inspected and changed before
/// [finalize] serializes them to an [A32Assembler] attached to [code].
class A32Builder extends BaseBuilder with A32EmitterExplicit<A32Builder> {
  /// The code holder the builder is attached to.
  final CodeHolder code;

  /// Creates a builder attached to [code] (`Builder(CodeHolder*)`); its
  /// labels are the labels of [code].
  A32Builder(this.code) : super(labelManager: code.labelManager);

  /// The target environment (`environment()`).
  Environment get environment => code.env;

  /// Emits the function prolog described by [frame] (`emit_prolog()`).
  AsmJitError emitProlog(FuncFrame frame) =>
      A32EmitHelper(this, environment).emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  AsmJitError emitEpilog(FuncFrame frame) =>
      A32EmitHelper(this, environment).emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      A32EmitHelper(this, environment).emitArgsAssignment(frame, args);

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

  /// Serializes the nodes to a new [A32Assembler] attached to [code]
  /// (`Builder::finalize()`), which gets the builder's diagnostic options.
  void finalize() {
    final assembler = A32Assembler(code)
      ..diagnosticOptions |= diagnosticOptions;
    serializeTo(A32Serializer(assembler));
  }
}
