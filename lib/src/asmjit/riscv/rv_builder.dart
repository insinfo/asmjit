/// RISC-V 64 Builder.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. This
/// mirrors upstream `a64::Builder` (asmjit/arm/a64builder.h,
/// arm/a64_builder.dart).
library;

import '../core/builder.dart';
import '../core/code_holder.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/inst_api.dart';
import '../core/labels.dart';
import 'rv_assembler.dart';
import 'rv_emit_helper.dart';
import 'rv_emitter.dart';
import 'rv_serializer.dart';

/// RISC-V 64 Builder (the role of `a64::Builder`).
///
/// Records the instructions of the typed API ([RVEmitterExplicit], the same
/// as [RV64Assembler]) as nodes that can be inspected and changed before
/// [finalize] serializes them to an [RV64Assembler] attached to [code].
class RVBuilder extends BaseBuilder with RVEmitterExplicit<RVBuilder> {
  /// The code holder the builder is attached to.
  final CodeHolder code;

  /// Creates a builder attached to [code] (`Builder(CodeHolder*)`); its
  /// labels are the labels of [code].
  RVBuilder(this.code) : super(labelManager: code.labelManager);

  @override
  Environment get environment => code.env;

  /// Emits the function prolog described by [frame] (`emit_prolog()`).
  @override
  AsmJitError emitProlog(FuncFrame frame) =>
      RVEmitHelper(this).emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  @override
  AsmJitError emitEpilog(FuncFrame frame) =>
      RVEmitHelper(this).emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  @override
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      RVEmitHelper(this).emitArgsAssignment(frame, args);

  /// Labels are the labels of [code] (`new_label()`).
  @override
  Label newLabel() => code.newLabel();

  /// `InstAPI::validate()` of RISC-V (used with
  /// `DiagnosticOptions.kValidateIntermediate`).
  @override
  AsmJitError validateInstruction(
          int instId, List<Operand> operands, int options, BaseReg? extraReg) =>
      InstAPI.validate(code.env.arch, instId, operands, options: options);

  /// Serializes the nodes to a new [RV64Assembler] attached to [code]
  /// (`Builder::finalize()`), which gets the builder's encoding and
  /// diagnostic options.
  void finalize() {
    final assembler = RV64Assembler(code)
      ..encodingOptions |= encodingOptions
      ..diagnosticOptions |= diagnosticOptions;
    serializeTo(RVSerializer(assembler));
  }
}
