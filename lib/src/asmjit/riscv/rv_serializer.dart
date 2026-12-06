/// Serializes the nodes of the RISC-V Builder and Compiler to an
/// [RV64Assembler].
///
/// **No upstream counterpart** as a file: the role of upstream
/// `BaseBuilder::serialize_to()` for RISC-V, as arm/a64_serializer.dart.
library;

import '../core/builder.dart' as ir;
import '../core/code_holder.dart' show Section;
import '../core/labels.dart';
import 'rv_assembler.dart';

/// Serializer of the Builder IR to [RV64Assembler] calls.
class RVSerializer implements ir.SerializerContext {
  final RV64Assembler asm;

  RVSerializer(this.asm);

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

  /// The operands are those of [RV64Assembler.emit]: registers, memory
  /// operands, immediates, labels ([ir.LabelOp]) and rounding modes.
  @override
  void onInst(int instId, List<ir.Operand> operands, int options) =>
      asm.emit(instId, operands);

  @override
  void onInstExtra(int instId, List<ir.Operand> operands, int options,
          ir.BaseReg? extraReg) =>
      onInst(instId, operands, options);
}
