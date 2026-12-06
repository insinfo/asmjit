/// Serializes the nodes of an A32 builder or compiler to an
/// [A32Assembler].
///
/// **No upstream counterpart** (upstream has no AArch32 backend); mirrors
/// the AArch64 serializer (arm/a64_serializer.dart, upstream
/// `BaseBuilder::serialize_to()` with an `a64::Assembler`).
library;

import '../core/builder.dart' as ir;
import '../core/code_holder.dart' show Section;
import '../core/labels.dart';
import 'a32_assembler.dart';

/// Serializer of builder nodes to [A32Assembler] calls.
class A32Serializer implements ir.SerializerContext {
  final A32Assembler asm;

  A32Serializer(this.asm);

  @override
  void onLabel(Label label) {
    asm.code.ensureLabelCount(label.id + 1);
    asm.bind(label);
  }

  @override
  void onAlign(ir.AlignMode mode, int alignment) => asm.align(mode, alignment);

  @override
  void onEmbedData(List<int> data, int typeSize) =>
      asm.embedDataBytes(data, typeSize);

  @override
  void onConstPool(ir.ConstPoolNode pool) =>
      asm.embedConstPool(pool.label, pool.constPool);

  @override
  void onSection(Section section) => asm.section(section);

  @override
  void onTextSection() => asm.section(asm.code.text);

  @override
  void onEmbedLabel(Label label, int dataSize) =>
      asm.embedLabel(label, dataSize);

  @override
  void onEmbedLabelDelta(Label label, Label base, int dataSize) =>
      asm.embedLabelDelta(label, base, dataSize);

  /// `comment()`: logged by the assembler.
  @override
  void onComment(String text) => asm.comment(text);

  /// The inline comment of the next node, logged with it.
  @override
  void onInlineComment(String? comment) => asm.setInlineComment(comment);

  @override
  void onSentinel(ir.SentinelType type) {}

  @override
  void onInst(int instId, List<ir.Operand> operands, int options) {
    asm.emit(instId, [
      for (final op in operands)
        if (op is ir.LabelOp) op.label else op
    ]);
  }

  @override
  void onInstExtra(int instId, List<ir.Operand> operands, int options,
          ir.BaseReg? extraReg) =>
      onInst(instId, operands, options);
}
