/// AsmJit Builder - Intermediate Representation
///
/// Port of asmjit/core/builder.h - provides a node-based IR
/// that can be modified before serialization to machine code.

import 'code_holder.dart' show Section;
import 'const_pool.dart';
import 'emitter.dart' show DiagnosticOptions, ErrorHandler;
import 'emitter_utils.dart';
import 'error.dart';
import 'globals.dart';
import 'labels.dart';
import 'logger.dart';
import 'operand.dart';
export 'globals.dart' show AlignMode;
export 'operand.dart';

/// Type of node in the builder.
enum NodeType {
  /// Invalid node.
  none,

  /// Instruction node.
  inst,

  /// Section node.
  section,

  /// Label node.
  label,

  /// Alignment node.
  align,

  /// Embedded data node.
  embedData,

  /// Embedded label node.
  embedLabel,

  /// Embedded label delta node.
  embedLabelDelta,

  /// Constant pool node.
  constPool,

  /// Comment node.
  comment,

  /// Sentinel node (marks end of function, etc).
  sentinel,

  /// Jump node (for compiler).
  jump,

  /// Function node.
  func,

  /// Function return node.
  funcRet,

  /// Function call node.
  invoke,
}

/// Flags that describe node properties.
class NodeFlags {
  static const int none = 0;

  /// Node is code that can be executed.
  static const int isCode = 1 << 0;

  /// Node is data that cannot be executed.
  static const int isData = 1 << 1;

  /// Node is informative only (comment, etc).
  static const int isInformative = 1 << 2;

  /// Node can be safely removed if unreachable.
  static const int isRemovable = 1 << 3;

  /// Node has no effect when executed.
  static const int hasNoEffect = 1 << 4;

  /// Node is an instruction or acts as one.
  static const int actsAsInst = 1 << 5;

  /// Node is a label or acts as one.
  static const int actsAsLabel = 1 << 6;

  /// Node is active (part of code).
  static const int isActive = 1 << 7;
}

/// Base class for all builder nodes.
class BaseNode {
  /// Previous node in the list.
  BaseNode? prev;

  /// Next node in the list.
  BaseNode? next;

  /// Node type.
  final NodeType nodeType;

  /// Node flags.
  int flags;

  /// Node position (for analysis passes).
  int position = 0;

  /// User data (for custom use).
  Object? userData;

  /// Inline comment.
  String? comment;

  BaseNode(this.nodeType, [this.flags = NodeFlags.none]);

  /// Check if node is an instruction.
  bool get isInst => flags & NodeFlags.actsAsInst != 0;

  /// Check if node is a label.
  bool get isLabel => flags & NodeFlags.actsAsLabel != 0;

  /// Check if node is code.
  bool get isCode => flags & NodeFlags.isCode != 0;

  /// Check if node is data.
  bool get isData => flags & NodeFlags.isData != 0;

  /// Check if node is removable.
  bool get isRemovable => flags & NodeFlags.isRemovable != 0;

  /// Check if node is active.
  bool get isActive => flags & NodeFlags.isActive != 0;

  /// `is_informative()`.
  bool get isInformative => flags & NodeFlags.isInformative != 0;

  /// `has_no_effect()`.
  bool get hasNoEffect => flags & NodeFlags.hasNoEffect != 0;

  /// Data of the pass currently processing the node (`pass_data()`); the
  /// register allocator stores `RABlock`/`RAInst` here.
  Object? passData;

  /// Set inline comment.
  void setComment(String text) {
    comment = text;
  }
}

/// `InstOptions::kUnfollow` (asmjit/core/inst.h): the register allocator
/// does not follow the jump.
const int kInstOptionUnfollow = 0x00000002;

/// `BaseInst::kIdAbstract`: the id of abstract instructions (`FuncRetNode`).
const int kInstIdAbstract = 0x80000000;

/// `InstOptions::kShortForm`: use a short form of the instruction (x86 jumps).
const int kInstOptionShortForm = 0x00000010;

/// Instruction node.
class InstNode extends BaseNode {
  /// Instruction ID (`BaseInst::inst_id()`; the register allocator may
  /// change it, as upstream `set_inst_id()`, e.g. to transform a VEX
  /// instruction to its EVEX form).
  int instId;

  /// Instruction operands.
  final List<Operand> operands;

  /// Instruction options (`InstOptions`, e.g. the x86 REP prefix or `{z}`).
  int options;

  /// Extra register (`BaseInst::extra_reg()`): the REP counter or the
  /// AVX-512 `{k}` selector of x86 instructions.
  BaseReg? extraReg;

  InstNode(this.instId, this.operands,
      {this.options = 0, this.extraReg, NodeType type = NodeType.inst})
      : super(type,
            NodeFlags.isCode | NodeFlags.isRemovable | NodeFlags.actsAsInst);

  /// Number of operands.
  int get opCount => operands.length;

  /// Check if instruction has no operands.
  bool get hasNoOperands => operands.isEmpty;

  @override
  String toString() => 'InstNode($instId, $operands)';
}

/// Constant pool (`ConstPoolNode`): a label node wrapping a [ConstPool]
/// (the layout of upstream `ConstPool::add()`); the label is bound at the
/// aligned start of the constants, which are referenced as `[label +
/// offset]`.
class ConstPoolNode extends LabelNode {
  /// The wrapped constant pool (`const_pool()`).
  final ConstPool constPool = ConstPool();

  ConstPoolNode(Label label) : super(label, type: NodeType.constPool) {
    // `ConstPoolNode()`: data, acts as a label.
    flags = (flags | NodeFlags.isData) &
        ~(NodeFlags.isCode | NodeFlags.hasNoEffect);
  }

  /// The bytes of the pool ([ConstPool.fill]; gaps are zeros).
  List<int> get data => constPool.toBytes();

  /// The alignment of the pool (`alignment()`).
  int get alignment => constPool.alignment;

  /// `min_item_size()`.
  int get minItemSize => constPool.minItemSize;

  /// Returns the size of the constant-pool in bytes (`size()`).
  int get size => constPool.size;

  /// Tests whether the constant-pool is empty (`is_empty()`).
  bool get isEmpty => constPool.isEmpty;

  /// Adds [bytes] (`ConstPool::add()`) and returns their offset.
  int add(List<int> bytes) => constPool.add(bytes);
}

/// Label node.
class LabelNode extends BaseNode {
  /// The label this node represents.
  final Label label;

  LabelNode(this.label, {NodeType type = NodeType.label})
      : super(type, NodeFlags.hasNoEffect | NodeFlags.actsAsLabel);

  /// Label ID.
  int get labelId => label.id;

  @override
  String toString() => 'LabelNode(L${label.id})';
}

/// Alignment node.
class AlignNode extends BaseNode {
  /// Alignment mode (code or data).
  final AlignMode alignMode;

  /// Alignment in bytes.
  final int alignment;

  AlignNode(this.alignMode, this.alignment)
      : super(NodeType.align, NodeFlags.isCode | NodeFlags.hasNoEffect);

  @override
  String toString() => 'AlignNode($alignMode, $alignment bytes)';
}

/// Embedded data node.
class EmbedDataNode extends BaseNode {
  /// Data bytes.
  final List<int> data;

  /// Item size (1, 2, 4, 8 bytes).
  final int typeSize;

  EmbedDataNode(this.data, {this.typeSize = 1})
      : super(NodeType.embedData, NodeFlags.isData);

  @override
  String toString() => 'EmbedDataNode(${data.length} bytes)';
}

/// Section node (`SectionNode`): the following nodes go to [section].
class SectionNode extends BaseNode {
  final Section? _section;

  /// The id of the section (`section_id()`).
  final int sectionId;

  /// The name of the section.
  final String name;

  SectionNode(Section section)
      : _section = section,
        sectionId = section.id,
        name = section.name,
        super(NodeType.section, NodeFlags.hasNoEffect);

  /// The `.text` section node a builder starts with (`on_attach()`); the
  /// serializer switches to the text section of the code it emits to.
  SectionNode.text()
      : _section = null,
        sectionId = 0,
        name = '.text',
        super(NodeType.section, NodeFlags.hasNoEffect);

  /// The section, or null for the initial text section ([SectionNode.text]).
  Section? get sectionOrNull => _section;

  /// The section (only for nodes created with a [Section]).
  Section get section => _section!;

  @override
  String toString() => 'SectionNode($name)';
}

/// Embedded label node (`EmbedLabelNode`): the absolute address of [label].
class EmbedLabelNode extends BaseNode {
  /// The embedded label.
  final Label label;

  /// Size of the embedded address in bytes (0 = register size).
  final int dataSize;

  EmbedLabelNode(this.label, [this.dataSize = 0])
      : super(NodeType.embedLabel, NodeFlags.isData);

  @override
  String toString() => 'EmbedLabelNode(L${label.id})';
}

/// Embedded label delta node (`EmbedLabelDeltaNode`): `label - base`.
class EmbedLabelDeltaNode extends BaseNode {
  /// The label.
  final Label label;

  /// The base label.
  final Label base;

  /// Size of the embedded delta in bytes (0 = register size).
  final int dataSize;

  EmbedLabelDeltaNode(this.label, this.base, [this.dataSize = 0])
      : super(NodeType.embedLabelDelta, NodeFlags.isData);

  @override
  String toString() => 'EmbedLabelDeltaNode(L${label.id} - L${base.id})';
}

/// Comment node.
class CommentNode extends BaseNode {
  /// Comment text.
  final String text;

  CommentNode(this.text)
      : super(
            NodeType.comment,
            NodeFlags.isInformative |
                NodeFlags.hasNoEffect |
                NodeFlags.isRemovable);

  @override
  String toString() => 'CommentNode("$text")';
}

/// Sentinel node (marks boundaries).
class SentinelNode extends BaseNode {
  /// Sentinel type.
  final SentinelType sentinelType;

  SentinelNode([this.sentinelType = SentinelType.unknown])
      : super(
            NodeType.sentinel, NodeFlags.isInformative | NodeFlags.hasNoEffect);

  @override
  String toString() => 'SentinelNode($sentinelType)';
}

/// Type of sentinel.
enum SentinelType {
  unknown,
  funcEnd,
}

/// Node list - a double-linked list of nodes.
class NodeList {
  BaseNode? _first;
  BaseNode? _last;
  int _count = 0;

  /// First node.
  BaseNode? get first => _first;

  /// Last node.
  BaseNode? get last => _last;

  /// Number of nodes.
  int get length => _count;

  /// Check if list is empty.
  bool get isEmpty => _first == null;

  /// Check if list is not empty.
  bool get isNotEmpty => _first != null;

  /// Clear the list.
  void clear() {
    _first = null;
    _last = null;
    _count = 0;
  }

  /// Add a node at the end.
  void append(BaseNode node) {
    node.prev = _last;
    node.next = null;

    if (_last != null) {
      _last!.next = node;
    } else {
      _first = node;
    }
    _last = node;
    _count++;
  }

  /// Add a node at the beginning.
  void prepend(BaseNode node) {
    node.prev = null;
    node.next = _first;

    if (_first != null) {
      _first!.prev = node;
    } else {
      _last = node;
    }
    _first = node;
    _count++;
  }

  /// Insert a node after ref.
  void insertAfter(BaseNode node, BaseNode ref) {
    node.prev = ref;
    node.next = ref.next;

    if (ref.next != null) {
      ref.next!.prev = node;
    } else {
      _last = node;
    }
    ref.next = node;
    _count++;
  }

  /// Insert a node before ref.
  void insertBefore(BaseNode node, BaseNode ref) {
    node.prev = ref.prev;
    node.next = ref;

    if (ref.prev != null) {
      ref.prev!.next = node;
    } else {
      _first = node;
    }
    ref.prev = node;
    _count++;
  }

  /// Remove a node.
  void remove(BaseNode node) {
    if (node.prev != null) {
      node.prev!.next = node.next;
    } else {
      _first = node.next;
    }

    if (node.next != null) {
      node.next!.prev = node.prev;
    } else {
      _last = node.prev;
    }

    node.prev = null;
    node.next = null;
    _count--;
  }

  /// Iterate over all nodes.
  Iterable<BaseNode> get nodes sync* {
    var current = _first;
    while (current != null) {
      yield current;
      current = current.next;
    }
  }

  /// Iterate over instruction nodes only.
  Iterable<InstNode> get instructions sync* {
    var current = _first;
    while (current != null) {
      if (current is InstNode) {
        yield current;
      }
      current = current.next;
    }
  }

  /// Iterate over label nodes only.
  Iterable<LabelNode> get labels sync* {
    var current = _first;
    while (current != null) {
      if (current is LabelNode) {
        yield current;
      }
      current = current.next;
    }
  }
}

/// The nodes from [rangeFirst] to [rangeLast] (inclusive) of a list,
/// e.g. one function (`[FuncNode .. end sentinel]`). Only [nodes] (the
/// iteration) is scoped; edits go through the owning [NodeList].
class NodeRange extends NodeList {
  final BaseNode rangeFirst;
  final BaseNode rangeLast;

  NodeRange(this.rangeFirst, this.rangeLast);

  @override
  Iterable<BaseNode> get nodes sync* {
    BaseNode? current = rangeFirst;
    while (current != null) {
      yield current;
      if (identical(current, rangeLast)) break;
      current = current.next;
    }
  }
}

class BaseBuilder {
  /// The node list.
  final NodeList nodes = NodeList();

  /// Label manager.
  final LabelManager? labelManager;

  /// Label counter for creating new labels if no labelManager is provided.
  int _labelCounter = 0;

  BaseNode? _cursor;
  BaseNode? get cursor => _cursor;

  /// Sets the cursor to [node] and returns the previous cursor
  /// (`set_cursor()`).
  BaseNode? setCursor(BaseNode? node) {
    final prev = _cursor;
    _cursor = node;
    return prev;
  }

  /// Options of the next instruction (`BaseEmitter::inst_options()`),
  /// consumed (and reset) by [inst].
  int instOptions = 0;

  /// Extra register of the next instruction (`BaseEmitter::extra_reg()`),
  /// consumed (and reset) by [inst].
  BaseReg? extraReg;

  BaseBuilder({this.labelManager}) {
    // `BaseBuilder::on_attach()`: the node list starts with the section node
    // of the text section and the cursor points to it.
    final initialSection = SectionNode.text();
    nodes.append(initialSection);
    _cursor = initialSection;
  }

  /// Label nodes by label id (`_label_nodes`).
  final Map<int, LabelNode> _labelNodes = {};

  /// `register_label_node()`.
  void registerLabelNode(LabelNode node) => _labelNodes[node.labelId] = node;

  /// `label_node_of()`: the node of the label [labelId], or null if the
  /// label is not bound in this builder.
  LabelNode? labelNodeOf(int labelId) => _labelNodes[labelId];

  /// `remove_node()`: removes [node] (the cursor moves to its previous node
  /// if it was the cursor).
  void removeNode(BaseNode node) {
    if (identical(_cursor, node)) _cursor = node.prev;
    nodes.remove(node);
  }

  /// Adds a node to the builder at the current cursor position.
  void addNode(BaseNode node) {
    if (_cursor != null) {
      nodes.insertAfter(node, _cursor!);
      _cursor = node;
    } else {
      // If cursor is null, we assume we are at the end (or beginning?).
      // AsmJit behavior: if cursor is unset, it often defaults to append.
      // But if we want to support insertion at head, we need to handle _cursor == null vs empty.
      // For now, let's treat cursor==null as "append to end" which is default behavior until explicit setCursor.
      // Actually, if we setCursor(null), it might mean "at beginning".
      // But typically we want to append.
      if (nodes.isEmpty) {
        nodes.append(node);
      } else {
        nodes.append(node);
      }
      _cursor = node;
    }
  }

  /// Clear all nodes.
  void clear() {
    nodes.clear();
    _labelCounter = 0;
    _cursor = null;
  }

  /// Creates a new constant pool node with a new label
  /// (`new_const_pool_node()`); add it to the code with [addNode].
  ConstPoolNode newConstPoolNode() => ConstPoolNode(newLabel());

  /// Create a new label.
  Label newLabel() {
    if (labelManager != null) {
      return labelManager!.newLabel();
    }
    return Label(_labelCounter++);
  }

  /// Creates a new named label of [type] (`BaseBuilder::new_named_label()`);
  /// a local label belongs to the label [parentId]. An invalid name or
  /// parent throws [AsmJitException] with the upstream error (the port
  /// throws where upstream reports the error and returns an invalid label).
  /// Named labels live in the [labelManager] (upstream's CodeHolder); a
  /// builder without one returns [Label.invalid], as upstream without a
  /// CodeHolder.
  Label newNamedLabel(String name,
      {LabelType type = LabelType.global, int parentId = Globals.kInvalidId}) {
    final lm = labelManager;
    if (lm == null) return Label.invalid;
    return lm.newNamedLabel(name, type: type, parentId: parentId);
  }

  /// A new anonymous label with a [name], which is only used for debugging
  /// (`new_anonymous_label()`).
  Label newAnonymousLabel(String name) =>
      newNamedLabel(name, type: LabelType.anonymous);

  /// A new external label (`new_external_label()`).
  Label newExternalLabel(String name) =>
      newNamedLabel(name, type: LabelType.external);

  /// The named label [name] of the label [parentId] (`label_by_name()`), or
  /// [Label.invalid] if there is no such label.
  Label labelByName(String name, [int parentId = Globals.kInvalidId]) {
    final id =
        labelManager?.labelIdByName(name, parentId) ?? Globals.kInvalidId;
    return id == Globals.kInvalidId ? Label.invalid : Label(id);
  }

  /// The logger (`_logger`), used by the passes (the register allocator
  /// logs its debug output there, see `DiagnosticOptions.kRADebugAll`).
  /// Upstream's builder uses the logger of the CodeHolder it is attached
  /// to; the port's builders are not attached to a CodeHolder, so it is set
  /// with [setLogger] (usually to the logger of the CodeHolder).
  Logger? logger;

  /// Sets the logger (`set_logger()`).
  void setLogger(Logger? logger) => this.logger = logger;

  /// Diagnostic options (`DiagnosticOptions`); with
  /// `DiagnosticOptions.kValidateIntermediate` every instruction is
  /// validated by [validateInstruction] before it is added.
  int diagnosticOptions = 0;

  /// Encoding options (`EncodingOptions`, `encoding_options()`): the
  /// builder only stores them; `Compiler::finalize()` passes them to the
  /// assembler the code is serialized to.
  int encodingOptions = 0;

  /// The error handler (`error_handler()`), which gets the errors of
  /// [inst] (the port's builders are not emitters, so the handler gets no
  /// origin).
  ErrorHandler? errorHandler;

  /// Sets the error handler (`set_error_handler()`).
  void setErrorHandler(ErrorHandler? handler) => errorHandler = handler;

  /// Inline comment of the next instruction (`inline_comment()`): [inst]
  /// attaches it to the instruction node (`InstNode::inline_comment()`,
  /// logged when the node is serialized) and resets it.
  String? inlineComment;

  /// Sets the inline comment of the next instruction
  /// (`set_inline_comment()`).
  void setInlineComment(String? s) => inlineComment = s;

  /// Resets the inline comment (`reset_inline_comment()`).
  void resetInlineComment() => inlineComment = null;

  /// Resets the state of the next instruction (`reset_state()`): its
  /// options, extra register and inline comment.
  void resetState() {
    instOptions = 0;
    extraReg = null;
    resetInlineComment();
  }

  /// `_funcs.validate` of upstream `BaseBuilder::_emit()`: validates an
  /// instruction for the target architecture (the compilers validate with
  /// `ValidationFlags::kEnableVirtRegs`). The base builder has no target
  /// architecture and accepts every instruction.
  AsmJitError validateInstruction(
          int instId, List<Operand> operands, int options, BaseReg? extraReg) =>
      AsmJitError.ok;

  /// `_funcs.format_instruction` of the target architecture: appends the
  /// instruction to [sb] (the message of a failed instruction). The base
  /// builder has no target architecture and appends nothing.
  void formatInstruction(StringBuffer sb, int formatFlags, int instId,
      List<Operand> operands, int options, BaseReg? extraReg) {}

  /// Add an instruction node.
  ///
  /// The pending [instOptions], [extraReg] and [inlineComment] are attached
  /// to the node and reset, as upstream `BaseBuilder::_emit()`.
  ///
  /// With `DiagnosticOptions.kValidateIntermediate` (upstream "strict
  /// validation") an invalid instruction is not added: it is reported as
  /// upstream `EmitterUtils::log_instruction_failed()` (the error handler
  /// gets the error and a message such as `InvalidInstruction: addss
  /// x@xmm, xmmword ptr [p@gpq]`), the state is reset and
  /// [AsmJitException] is thrown with the error and the message.
  InstNode inst(int instId, List<Operand> operands,
      {int options = 0, NodeType type = NodeType.inst}) {
    options |= instOptions;
    if ((diagnosticOptions & DiagnosticOptions.kValidateIntermediate) != 0) {
      final err = validateInstruction(instId, operands, options, extraReg);
      if (err != AsmJitError.ok) {
        final instExtraReg = extraReg;
        final message = EmitterUtils.instructionFailedMessage(
            err,
            (sb, flags) => formatInstruction(
                sb, flags, instId, operands, options, instExtraReg),
            inlineComment);
        resetState();
        errorHandler?.handleError(err, message, null);
        throw AsmJitException(err, message);
      }
    }
    final comment = inlineComment;
    final node = InstNode(instId, operands,
        options: options, extraReg: extraReg, type: type);
    if (comment != null) node.comment = comment;
    resetState();
    addNode(node);
    return node;
  }

  /// Emits [instId] with [ops] (upstream `BaseBuilder::_emit()`, the target
  /// of the typed instruction API): adds an instruction node. The operands
  /// are those of the assemblers' `emit()`: registers, memory operands,
  /// `int`, `double` or [Imm] immediates and [Label]s (stored as [Imm] and
  /// [LabelOp] operands, see [operandOf]).
  void emit(int instId, List<Object> ops) =>
      inst(instId, [for (final o in ops) operandOf(o)]);

  /// The node operand of an `emit()` operand [o] (an `int` or a `double`
  /// becomes an [Imm], as upstream `Support::ForwardOp`); architectures add
  /// their immediates (e.g. the AArch64 condition codes and shifts).
  Operand operandOf(Object o) => switch (o) {
        Operand() => o,
        int() => Imm(o),
        double() => Imm.fromDouble(o),
        Label() => LabelOp(o),
        _ => throw ArgumentError('builder: unsupported operand $o'),
      };

  /// Add a label node (bind a label here).
  LabelNode label(Label label) {
    final node = LabelNode(label);
    addNode(node);
    registerLabelNode(node);
    return node;
  }

  /// Bind a label at the current position.
  void bind(Label label) {
    this.label(label);
  }

  /// Add alignment.
  AlignNode align(AlignMode mode, int alignment) {
    final node = AlignNode(mode, alignment);
    addNode(node);
    return node;
  }

  /// Embed data bytes.
  EmbedDataNode embedData(List<int> data, {int typeSize = 1}) {
    final node = EmbedDataNode(data, typeSize: typeSize);
    addNode(node);
    return node;
  }

  /// Embeds [items] of [typeSize] bytes each (1, 2, 4 or 8), little endian,
  /// [repeatCount] times (`embed_data_array()`): an [EmbedDataNode].
  void embedDataArray(int typeSize, List<int> items, [int repeatCount = 1]) {
    if (typeSize != 1 && typeSize != 2 && typeSize != 4 && typeSize != 8) {
      throw AsmJitException(
          AsmJitError.invalidArgument, 'Invalid data size: $typeSize');
    }
    if (items.isEmpty || repeatCount == 0) return;
    final data = <int>[
      for (var r = 0; r < repeatCount; r++)
        for (final v in items)
          for (var i = 0; i < typeSize; i++) (v >> (8 * i)) & 0xFF
    ];
    embedData(data, typeSize: typeSize);
  }

  /// `embed_uint8()`.
  void embedUInt8(int value, [int repeatCount = 1]) =>
      embedDataArray(1, [value], repeatCount);

  /// `embed_uint16()`.
  void embedUInt16(int value, [int repeatCount = 1]) =>
      embedDataArray(2, [value], repeatCount);

  /// `embed_uint32()`.
  void embedUInt32(int value, [int repeatCount = 1]) =>
      embedDataArray(4, [value], repeatCount);

  /// `embed_uint64()`.
  void embedUInt64(int value, [int repeatCount = 1]) =>
      embedDataArray(8, [value], repeatCount);

  /// Switches the following nodes to [section] (`section()`).
  SectionNode section(Section section) {
    final node = SectionNode(section);
    addNode(node);
    return node;
  }

  /// Embeds the absolute address of [label] (`embed_label()`).
  EmbedLabelNode embedLabel(Label label, [int dataSize = 0]) {
    final node = EmbedLabelNode(label, dataSize);
    addNode(node);
    return node;
  }

  /// Embeds `label - base` (`embed_label_delta()`).
  EmbedLabelDeltaNode embedLabelDelta(Label label, Label base,
      [int dataSize = 0]) {
    final node = EmbedLabelDeltaNode(label, base, dataSize);
    addNode(node);
    return node;
  }

  /// Add a comment.
  CommentNode comment(String text) {
    final node = CommentNode(text);
    addNode(node);
    return node;
  }

  /// Add a sentinel.
  SentinelNode sentinel([SentinelType type = SentinelType.unknown]) {
    final node = SentinelNode(type);
    addNode(node);
    return node;
  }

  /// Get all instruction IDs used.
  Set<int> get usedInstIds {
    final ids = <int>{};
    for (final node in nodes.instructions) {
      ids.add(node.instId);
    }
    return ids;
  }

  /// Get all labels defined.
  List<Label> get definedLabels {
    return nodes.labels.map((n) => n.label).toList();
  }

  /// Count of nodes.
  int get nodeCount => nodes.length;

  /// Count of instructions.
  int get instCount => nodes.instructions.length;

  /// Serializes the nodes to [ctx] (`serialize_to()`; `serialize` is the
  /// x86 SERIALIZE instruction of the typed API).
  void serializeTo(SerializerContext ctx) {
    serializeNodes(nodes, ctx);
  }
}

/// A serialization context for IR.
///
/// Subclasses can implement this to serialize the IR
/// to a specific assembler.
abstract class SerializerContext {
  /// Called when a label is encountered.
  void onLabel(Label label);

  /// Called when an instruction is encountered.
  void onInst(int instId, List<Operand> operands, int options);

  /// Called for an instruction with an extra register
  /// ([InstNode.extraReg]); the default ignores the extra register.
  void onInstExtra(
          int instId, List<Operand> operands, int options, BaseReg? extraReg) =>
      onInst(instId, operands, options);

  /// Called when alignment is encountered.
  void onAlign(AlignMode mode, int alignment);

  /// Called when embedded data is encountered.
  void onEmbedData(List<int> data, int typeSize);

  /// Called when a section node is encountered.
  void onSection(Section section) =>
      throw UnsupportedError('$runtimeType does not support sections');

  /// Called for the initial `.text` section node of a builder
  /// ([SectionNode.text]).
  void onTextSection() {}

  /// Called for a constant pool (`embed_const_pool()`).
  void onConstPool(ConstPoolNode pool) {
    onAlign(AlignMode.data, pool.alignment);
    onLabel(pool.label);
    onEmbedData(pool.data, 1);
  }

  /// Called when an embedded label is encountered.
  void onEmbedLabel(Label label, int dataSize) =>
      throw UnsupportedError('$runtimeType does not support embedded labels');

  /// Called when an embedded label delta is encountered.
  void onEmbedLabelDelta(Label label, Label base, int dataSize) =>
      throw UnsupportedError('$runtimeType does not support embedded labels');

  /// Called when a comment is encountered.
  void onComment(String text);

  /// Called before every node with its inline comment
  /// (`dst->set_inline_comment(node->inline_comment())` of upstream
  /// `serialize_to()`); the default ignores it.
  void onInlineComment(String? comment) {}

  /// Called when a sentinel is encountered.
  void onSentinel(SentinelType type);
}

/// Serialize a node list to a context.
void serializeNodes(NodeList nodes, SerializerContext ctx) {
  // The nodes of [nodes] (as [NodeList.nodes], walked without its iterator).
  final BaseNode? first, last;
  if (nodes is NodeRange) {
    first = nodes.rangeFirst;
    last = nodes.rangeLast;
  } else {
    first = nodes.first;
    last = null;
  }
  for (var node = first;
      node != null;
      node = identical(node, last) ? null : node.next) {
    ctx.onInlineComment(node.comment);
    switch (node.nodeType) {
      case NodeType.label:
        ctx.onLabel((node as LabelNode).label);
        break;
      case NodeType.inst:
      case NodeType.jump:
      // A function call (`InvokeNode`) is a call instruction whose operand
      // is the call target; its arguments were moved by the register
      // allocator.
      case NodeType.invoke:
        final inst = node as InstNode;
        if (inst.extraReg != null) {
          ctx.onInstExtra(
              inst.instId, inst.operands, inst.options, inst.extraReg);
        } else {
          ctx.onInst(inst.instId, inst.operands, inst.options);
        }
        break;
      case NodeType.align:
        final align = node as AlignNode;
        ctx.onAlign(align.alignMode, align.alignment);
        break;
      case NodeType.embedData:
        final data = node as EmbedDataNode;
        ctx.onEmbedData(data.data, data.typeSize);
        break;
      case NodeType.comment:
        // Upstream stores the text of a comment node as its inline comment,
        // which `annotate_code()` (kRAAnnotate) replaces by the formatted
        // node (`; <text>`), and serializes the inline comment.
        ctx.onComment(node.comment ?? (node as CommentNode).text);
        break;
      case NodeType.sentinel:
        ctx.onSentinel((node as SentinelNode).sentinelType);
        break;
      case NodeType.section:
        final sectionNode = node as SectionNode;
        final section = sectionNode.sectionOrNull;
        if (section != null) {
          ctx.onSection(section);
        } else {
          ctx.onTextSection();
        }
        break;
      case NodeType.embedLabel:
        final e = node as EmbedLabelNode;
        ctx.onEmbedLabel(e.label, e.dataSize);
        break;
      case NodeType.embedLabelDelta:
        final e = node as EmbedLabelDeltaNode;
        ctx.onEmbedLabelDelta(e.label, e.base, e.dataSize);
        break;
      case NodeType.func:
        // A function node acts as a label (`NodeFlags::kActsAsLabel`): its
        // label is the entry of the function, before the prolog.
        final label = (node as LabelNode).label;
        if (label.isValid) ctx.onLabel(label);
        break;
      case NodeType.constPool:
        // `embed_const_pool()`: aligned data, the label, the constants.
        ctx.onConstPool(node as ConstPoolNode);
        break;
      case NodeType.funcRet:
        // These nodes are either handled by higher-level passes or ignored.
        break;
      default:
        break;
    }
  }
}
