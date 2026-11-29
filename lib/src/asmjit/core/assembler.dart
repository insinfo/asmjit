/// AsmJit Base Assembler
///
/// Ported from asmjit/core/assembler.h / assembler.cpp: the section being
/// written, label binding and data embedding shared by the architecture
/// assemblers.
library;

import 'code_buffer.dart';
import 'code_holder.dart';
import 'const_pool.dart';
import 'emitter.dart';
import 'emitter_utils.dart';
import 'error.dart';
import 'fixup.dart';
import 'formatter.dart';
import 'globals.dart';
import 'labels.dart';
import 'type.dart';

/// Base class of `X86Assembler` and `A64Assembler` (`BaseAssembler`).
abstract class BaseAssembler extends BaseEmitter {
  Section _section;

  BaseAssembler(CodeHolder code)
      : _section = code.text,
        super(code);

  /// The section the assembler writes to (`_section`).
  Section get currentSection => _section;

  /// The buffer of [currentSection].
  CodeBuffer get buffer => _section.buffer;

  /// The offset in [currentSection] (`offset()`).
  int get offset => _section.buffer.length;

  /// Called when [section] switches the section; the architecture
  /// assemblers point their encoder at it.
  void onSectionChanged(Section section) {}

  /// Switches to [section] (`section()`); it must belong to [code].
  void section(Section section) {
    if (!identical(code.getSection(section.id), section)) {
      throw AsmJitException(
          AsmJitError.invalidSection, 'Section ${section.name} is not in code');
    }
    log('.section ${section.name} {#${section.id}}\n');
    _section = section;
    onSectionChanged(section);
  }

  // ===========================================================================
  // Labels
  // ===========================================================================

  /// Creates a new label.
  Label newLabel() => code.newLabel();

  /// Creates a new named label of [type] (`new_named_label()`); a local
  /// label belongs to the label [parentId]. An invalid name or parent
  /// throws [AsmJitException] with the upstream error.
  Label newNamedLabel(String name,
          {LabelType type = LabelType.global,
          int parentId = Globals.kInvalidId}) =>
      code.newNamedLabel(name, type: type, parentId: parentId);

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
    final id = code.labelIdByName(name, parentId);
    return id == Globals.kInvalidId ? Label.invalid : Label(id);
  }

  /// Binds [label] to the current offset of [currentSection] (`bind()`);
  /// logs it as `EmitterUtils::log_label_bound()`.
  void bind(Label label) {
    try {
      code.bindLabel(label, _section.id, offset);
    } finally {
      if (logger != null) EmitterUtils.logLabelBound(this, label.id);
      resetInlineComment();
    }
  }

  /// Logs [text] followed by '\n' if the assembler has a logger
  /// (`comment()`).
  void comment(String text) {
    final logger = this.logger;
    if (logger == null) return;
    logger.log(text);
    logger.log('\n');
  }

  // ===========================================================================
  // Align
  // ===========================================================================

  /// Aligns the current offset to [alignment] (`align()`), padding as
  /// [alignMode] says for the architecture.
  void align(AlignMode alignMode, int alignment);

  /// Number of padding bytes [align] has to emit: validates [alignment]
  /// like upstream (a power of 2 up to `Globals::kMaxAlignment`).
  int alignPadding(int alignment) {
    if (alignment <= 1) return 0;
    if ((alignment & (alignment - 1)) != 0 ||
        alignment > Globals.kMaxAlignment) {
      throw AsmJitException(
          AsmJitError.invalidArgument, 'Invalid alignment: $alignment');
    }
    return (alignment - (offset & (alignment - 1))) & (alignment - 1);
  }

  // ===========================================================================
  // Embed
  // ===========================================================================

  /// Embeds raw [data] (`embed()`).
  void embed(List<int> data) {
    if (data.isEmpty) return;
    buffer.emitBytes(data);

    final logger = this.logger;
    if (logger != null) {
      final sb = StringBuffer();
      Formatter.formatData(
          sb, logger.flags, code.env.arch, TypeId.uint8, data, data.length, 1);
      sb.write('\n');
      logger.logBuffer(sb);
    }
  }

  /// `embed_data_array()` of the bytes [data] of an `EmbedDataNode` (items
  /// of [typeSize] bytes, little endian).
  void embedDataBytes(List<int> data, int typeSize) {
    final items = <int>[];
    for (var i = 0; i + typeSize <= data.length; i += typeSize) {
      var v = 0;
      for (var b = typeSize - 1; b >= 0; b--) {
        v = (v << 8) | (data[i + b] & 0xFF);
      }
      items.add(v);
    }
    embedDataArray(typeSize, items);
  }

  /// Embeds [items] of [typeSize] bytes each (1, 2, 4 or 8), little endian,
  /// [repeatCount] times (`embed_data_array()`).
  void embedDataArray(int typeSize, List<int> items, [int repeatCount = 1]) {
    if (typeSize != 1 && typeSize != 2 && typeSize != 4 && typeSize != 8) {
      throw AsmJitException(
          AsmJitError.invalidArgument, 'Invalid data size: $typeSize');
    }
    if (items.isEmpty || repeatCount == 0) return;
    final start = buffer.length;
    for (var r = 0; r < repeatCount; r++) {
      for (final v in items) {
        switch (typeSize) {
          case 1:
            buffer.emit8(v);
          case 2:
            buffer.emit16(v);
          case 4:
            buffer.emit32(v);
          case 8:
            buffer.emit64(v);
        }
      }
    }

    final logger = this.logger;
    if (logger != null) {
      final sb = StringBuffer();
      Formatter.formatData(
          sb,
          logger.flags,
          code.env.arch,
          _dataTypeIdBySize(typeSize),
          buffer.bytes.sublist(start, start + items.length * typeSize),
          items.length,
          repeatCount);
      sb.write('\n');
      logger.logBuffer(sb);
    }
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

  /// Embeds the constant pool [pool] at [label] (`embed_const_pool()`):
  /// aligns the data to the pool alignment, binds [label] and writes the
  /// pool, logged as data of its smallest item size (up to 8 bytes).
  void embedConstPool(Label label, ConstPool pool) {
    if (!label.isValid || label.id >= code.labelCount) {
      throw AsmJitException(AsmJitError.invalidLabel, 'Invalid label $label');
    }

    align(AlignMode.data, pool.alignment);
    bind(label);

    final size = pool.size;
    if (size == 0) return;

    final data = pool.toBytes();
    buffer.emitBytes(data);

    final logger = this.logger;
    if (logger != null) {
      var dataSizeLog2 = _ctz(pool.minItemSize);
      if (dataSizeLog2 > 3) dataSizeLog2 = 3;
      final dataSize = 1 << dataSizeLog2;

      final sb = StringBuffer();
      Formatter.formatData(sb, logger.flags, code.env.arch,
          _dataTypeIdBySize(dataSize), data, size >> dataSizeLog2, 1);
      sb.write('\n');
      logger.logBuffer(sb);
    }
  }

  static int _ctz(int x) {
    var n = 0;
    while (n < 64 && (x & (1 << n)) == 0) {
      n++;
    }
    return n;
  }

  static bool _isPowerOf2UpTo8(int n) => n == 1 || n == 2 || n == 4 || n == 8;

  /// Embeds the absolute address of [label], [dataSize] bytes (the register
  /// size by default), resolved by [CodeHolder.relocateToBase]
  /// (`embed_label()`).
  ///
  /// Deviation from upstream, whose check is inverted
  /// (`if (is_label_valid(label)) return kInvalidLabel`): executing upstream,
  /// `embed_label()` fails with `kInvalidLabel` for every valid label and
  /// crashes for an invalid one. The rest follows upstream.
  void embedLabel(Label label, [int dataSize = 0]) {
    if (!label.isValid || label.id >= code.labelCount) {
      throw AsmJitException(AsmJitError.invalidLabel, 'Invalid label $label');
    }
    final le = code.labelManager.getState(label);

    if (dataSize == 0) dataSize = code.env.registerSize;
    if (!_isPowerOf2UpTo8(dataSize)) {
      throw AsmJitException(
          AsmJitError.invalidOperandSize, 'Invalid data size: $dataSize');
    }

    final logger = this.logger;
    if (logger != null) {
      final sb = StringBuffer('.');
      Formatter.formatDataType(
          sb, logger.flags, code.env.arch, _dataTypeIdBySize(dataSize));
      sb.write(' ');
      Formatter.formatLabel(sb, FormatFlags.kNone, this, label.id);
      sb.write('\n');
      logger.logBuffer(sb);
    }

    final re = code.newRelocEntry(RelocType.relToAbs);
    re.sourceSectionId = _section.id;
    re.sourceOffset = offset;
    re.format.resetToSimpleValue(OffsetType.kUnsignedOffset, dataSize);

    if (le.isBound) {
      re.targetSectionId = le.sectionId;
      re.payload = le.boundOffset!;
    } else {
      final of = OffsetFormat()
        ..resetToSimpleValue(OffsetType.kUnsignedOffset, dataSize);
      final fixup = code.newFixup(label, _section.id, offset, 0, of);
      fixup.labelOrRelocId = re.id;
    }

    // Emit dummy DWORD/QWORD depending on the data size.
    buffer.emitZeros(dataSize);
  }

  /// Embeds `label - base`, [dataSize] bytes (the register size by default)
  /// (`embed_label_delta()`).
  void embedLabelDelta(Label label, Label base, [int dataSize = 0]) {
    for (final l in [label, base]) {
      if (!l.isValid || l.id >= code.labelCount) {
        throw AsmJitException(AsmJitError.invalidLabel, 'Invalid label $l');
      }
    }
    final labelEntry = code.labelManager.getState(label);
    final baseEntry = code.labelManager.getState(base);

    if (dataSize == 0) dataSize = code.env.registerSize;
    if (!_isPowerOf2UpTo8(dataSize)) {
      throw AsmJitException(
          AsmJitError.invalidOperandSize, 'Invalid data size: $dataSize');
    }

    final logger = this.logger;
    if (logger != null) {
      final sb = StringBuffer('.');
      Formatter.formatDataType(
          sb, logger.flags, code.env.arch, _dataTypeIdBySize(dataSize));
      sb.write(' (');
      Formatter.formatLabel(sb, FormatFlags.kNone, this, label.id);
      sb.write(' - ');
      Formatter.formatLabel(sb, FormatFlags.kNone, this, base.id);
      sb.write(')\n');
      logger.logBuffer(sb);
    }

    // If both labels are bound within the same section it means the delta
    // can be calculated now.
    if (labelEntry.isBound &&
        baseEntry.isBound &&
        labelEntry.sectionId == baseEntry.sectionId) {
      final delta = labelEntry.boundOffset! - baseEntry.boundOffset!;
      for (var i = 0; i < dataSize; i++) {
        buffer.emit8(delta >> (i * 8));
      }
    } else {
      final re = code.newRelocEntry(RelocType.expression);
      re.expression = Expression(ExpressionOpType.sub, label, base);
      re.format.resetToSimpleValue(OffsetType.kSignedOffset, dataSize);
      re.sourceSectionId = _section.id;
      re.sourceOffset = offset;

      buffer.emitZeros(dataSize);
    }
  }

  /// `data_type_id_by_size_table`.
  static TypeId _dataTypeIdBySize(int size) => switch (size) {
        1 => TypeId.uint8,
        2 => TypeId.uint16,
        4 => TypeId.uint32,
        8 => TypeId.uint64,
        _ => TypeId.void_,
      };

  /// Logs `align <alignment>` (the end of `align()` of the architecture
  /// assemblers).
  void logAlign(int alignment) {
    final logger = this.logger;
    if (logger == null) return;
    logger.log('${' ' * logger.indentation(FormatIndentationGroup.code)}'
        'align $alignment\n');
  }
}
