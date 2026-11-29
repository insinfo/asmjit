/// AsmJit Code Holder
///
/// Container for generated code, managing sections, labels, and relocations.
/// Ported from asmjit/core/codeholder.h

import 'dart:typed_data';

import 'code_buffer.dart';
import 'code_writer.dart';
import 'environment.dart';
import 'error.dart';
import 'fixup.dart';
import 'logger.dart';
import 'globals.dart';
import 'labels.dart';

/// A section of code or data.
class Section {
  /// The section name.
  final String name;

  /// The section ID.
  final int id;

  /// The code/data buffer.
  final CodeBuffer buffer;

  /// return buffer.bytes
  Uint8List asUint8List() {
    return buffer.bytes;
  }

  /// Section flags.
  final SectionFlags flags;

  /// Section alignment.
  final int alignment;

  /// Order of the section in the flattened image (`Section::order()`).
  final int order;

  /// Offset of the section in the flattened image, assigned by
  /// [CodeHolder.flatten] (`Section::offset()`).
  int offset = 0;

  /// Virtual size of the section (`Section::virtual_size()`): space that is
  /// reserved but not backed by [buffer] (the address table).
  int virtualSize = 0;

  Section._({
    required this.name,
    required this.id,
    required this.flags,
    this.alignment = 1,
    this.order = 0,
  }) : buffer = CodeBuffer();

  /// The `.text` section of a code holder (`CodeHolder_add_text_section()`):
  /// executable, read-only and built in, alignment 0 and order 0 as
  /// upstream.
  factory Section._text() => Section._(
        name: '.text',
        id: 0,
        flags: SectionFlags.executable |
            SectionFlags.readOnly |
            SectionFlags.builtIn,
        alignment: 0,
      );

  /// The current size of this section.
  int get size => buffer.length;

  /// Returns the section id (`section_id()`).
  int get sectionId => id;

  /// Size of the buffer of this section (`buffer_size()`).
  int get bufferSize => buffer.length;

  /// Tests whether the section has the given [flag] (`has_flag()`).
  bool hasFlag(SectionFlags flag) => flags.has(flag);

  /// The greater of the buffer size and [virtualSize] (`real_size()`).
  int get realSize => buffer.length > virtualSize ? buffer.length : virtualSize;

  /// Whether this section is empty.
  bool get isEmpty => buffer.isEmpty;

  /// Whether this section is executable ([SectionFlags.executable]).
  bool get isExecutable => flags.isExecutable;

  /// Whether this section is read-only ([SectionFlags.readOnly]).
  bool get isReadOnly => flags.has(SectionFlags.readOnly);
}

/// Section flags (`SectionFlags`), the values of upstream.
class SectionFlags {
  /// The flag bits.
  final int value;

  const SectionFlags._(this.value);

  /// No flags (`kNone`).
  static const none = SectionFlags._(0);

  /// Executable, .text sections (`kExecutable`).
  static const executable = SectionFlags._(0x0001);

  /// Read-only, .text and .data sections (`kReadOnly`).
  static const readOnly = SectionFlags._(0x0002);

  /// Zero initialized by the loader, BSS (`kZeroInitialized`).
  static const zeroInitialized = SectionFlags._(0x0004);

  /// Info / comment flag (`kComment`).
  static const comment = SectionFlags._(0x0008);

  /// Section is built in and created by default, the .text section
  /// (`kBuiltIn`).
  static const builtIn = SectionFlags._(0x4000);

  /// Section created implicitly, can be deleted by `Target` (`kImplicit`).
  static const implicit = SectionFlags._(0x8000);

  /// Tests whether all the bits of [flag] are set.
  bool has(SectionFlags flag) => (value & flag.value) == flag.value;

  bool get isExecutable => has(executable);

  SectionFlags operator |(SectionFlags other) =>
      SectionFlags._(value | other.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is SectionFlags && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Flags of [CodeHolder.copySectionData] and [CodeHolder.copyFlattenedData]
/// (`CopySectionFlags`).
abstract final class CopySectionFlags {
  /// No flags (`kNone`).
  static const int kNone = 0;

  /// If the virtual size of a section is greater than the size of its
  /// buffer then all bytes between the buffer size and virtual size are
  /// zeroed; otherwise they are left as they are (`kPadSectionBuffer`).
  static const int kPadSectionBuffer = 0x00000001;

  /// Clears the target buffer if the flattened data is less than the
  /// destination size; only [CodeHolder.copyFlattenedData], ignored by
  /// [CodeHolder.copySectionData] (`kPadTargetBuffer`).
  static const int kPadTargetBuffer = 0x00000002;
}

/// Operator of an [Expression] (`ExpressionOpType`).
enum ExpressionOpType {
  /// Addition.
  add,

  /// Subtraction.
  sub,

  /// Multiplication.
  mul,

  /// Logical left shift.
  sll,

  /// Logical right shift.
  srl,

  /// Arithmetic right shift.
  sra,
}

/// Expression node that can reference constants, labels and other
/// expressions (`Expression`); evaluated by [CodeHolder.relocateToBase].
///
/// A value is an `int` constant, a [Label] (its offset in the flattened
/// image) or another [Expression].
final class Expression {
  /// Operation type.
  final ExpressionOpType opType;

  /// Left and right values.
  final List<Object?> value;

  Expression(this.opType, Object? a, Object? b) : value = [a, b];
}

/// Relocation type (`RelocType`).
enum RelocType {
  /// None/deleted (no relocation).
  none,

  /// Expression evaluation (not used by the port yet).
  expression,

  /// Relative relocation from one section to another.
  sectionRelative,

  /// Relocate absolute to absolute.
  absToAbs,

  /// Relocate relative to absolute.
  relToAbs,

  /// Relocate absolute to relative.
  absToRel,

  /// Relocate absolute to relative or use trampoline.
  x64AddressEntry,
}

/// Relocation entry (`RelocEntry`): a value that can only be written once
/// the base address of the code is known ([CodeHolder.relocateToBase]).
final class RelocEntry {
  /// Relocation id.
  final int id;

  /// Type of the relocation.
  RelocType relocType;

  /// Format of the relocated value.
  OffsetFormat format = OffsetFormat();

  /// Source section id.
  int sourceSectionId = Globals.kInvalidId;

  /// Target section id.
  int targetSectionId = Globals.kInvalidId;

  /// Source offset (relative to the start of the source section).
  int sourceOffset = 0;

  /// Payload (target offset, target address, etc).
  int payload = 0;

  /// The expression of a [RelocType.expression] entry (upstream keeps a
  /// pointer to it in the payload).
  Expression? expression;

  RelocEntry._(this.id, this.relocType);
}

/// Details of what happened during [CodeHolder.relocateToBase]
/// (`RelocationSummary`).
final class RelocationSummary {
  /// The number of bytes the final code has been reduced by: entries of
  /// the address table that were not needed.
  final int codeSizeReduction;

  const RelocationSummary(this.codeSizeReduction);
}

/// Finalized code ready for execution.
class FinalizedCode {
  /// The target environment.
  final Environment env;

  /// The flattened image: the text section first, then the other sections
  /// at their [Section.offset]s.
  final Uint8List textBytes;

  /// The data section bytes (if any).
  final Uint8List? dataBytes;

  /// The total size of all sections.
  final int totalSize;

  FinalizedCode._({
    required this.env,
    required this.textBytes,
    this.dataBytes,
    required this.totalSize,
  });
}

/// Container for generated code.
///
/// Manages sections, labels, and relocations during code generation.
class CodeHolder {
  /// The target environment.
  final Environment env;

  /// The label manager.
  final LabelManager _labelManager = LabelManager();

  LabelManager get labelManager => _labelManager;

  /// The text (code) section.
  late final Section text;

  /// Logger attached to this code holder (`logger()`): the emitters
  /// attached to the code log through it unless they have their own.
  Logger? logger;

  /// All sections.
  final List<Section> _sections = [];

  /// Finalized code (cached after finalize()).
  FinalizedCode? _finalizedCode;

  /// Creates a new code holder.
  /// Base address of the code (`CodeHolder::init(env, base_address)`), or
  /// null when unknown (`Globals::kNoBaseAddress`). When known, encoders
  /// resolve absolute targets (x86 `[abs]`/`jmp imm`, AArch64 `adr`/`b imm`)
  /// relative to it at assembly time.
  final int? baseAddress;

  CodeHolder({Environment? env, this.baseAddress})
      : env = env ?? Environment.host() {
    text = Section._text();
    _sections.add(text);
  }

  /// Relocations (`CodeHolder::relocations()`).
  final List<RelocEntry> _relocations = [];

  /// Relocation entries recorded by the emitters.
  List<RelocEntry> get relocations => List.unmodifiable(_relocations);

  /// The `.addrtab` section, created on demand.
  Section? _addressTableSection;

  /// Address table entries: absolute address -> assigned slot (or null).
  final Map<int, int?> _addressTableEntries = {};

  /// Base address passed to the last [relocateToBase], or null.
  int? _relocatedBase;

  /// The address table section (`.addrtab`), if any.
  Section? get addressTableSection => _addressTableSection;

  /// Whether the code has been finalized.
  bool get isFinalized => _finalizedCode != null;

  // ===========================================================================
  // Section management
  // ===========================================================================

  /// Gets all sections.
  List<Section> get sections => List.unmodifiable(_sections);

  /// Gets a section by ID.
  Section? getSection(int id) {
    if (id < 0 || id >= _sections.length) return null;
    return _sections[id];
  }

  /// The number of sections (`section_count()`).
  int get sectionCount => _sections.length;

  /// Whether [sectionId] is the id of a section (`is_section_valid()`).
  bool isSectionValid(int sectionId) =>
      sectionId >= 0 && sectionId < _sections.length;

  /// The section [sectionId] (`section_by_id()`); it must be valid.
  Section sectionById(int sectionId) => _sections[sectionId];

  /// The section named [name] (`section_by_name()`), or null.
  Section? sectionByName(String name) {
    if (name.length > Globals.kMaxSectionNameSize) return null;
    for (final section in _sections) {
      if (section.name == name) return section;
    }
    return null;
  }

  /// Creates a new section (`new_section()`): [alignment] must be zero or a
  /// power of 2 ([AsmJitError.invalidArgument]) and [name] at most
  /// `Globals::kMaxSectionNameSize` characters
  /// ([AsmJitError.invalidSectionName]).
  ///
  /// Deviation from upstream: upstream copies the name without its
  /// terminator into arena memory that is not cleared, so a section created
  /// after the arena was reused can have garbage after its name (executing
  /// upstream, ".last" created after ".data" in another code holder reads
  /// ".lastta"); here the name is the given one.
  Section newSection(String name, SectionFlags flags,
      {int alignment = 1, int order = 0}) {
    if (alignment < 0 || (alignment & (alignment - 1)) != 0) {
      throw AsmJitException(AsmJitError.invalidArgument,
          'Section alignment must be zero or a power of 2: $alignment');
    }
    if (name.length > Globals.kMaxSectionNameSize) {
      throw AsmJitException(
          AsmJitError.invalidSectionName, 'Section name too long: $name');
    }
    final id = _sections.length;
    final section = Section._(
      name: name,
      id: id,
      flags: flags,
      alignment: alignment == 0 ? 1 : alignment,
      order: order,
    );
    _sections.add(section);
    return section;
  }

  /// Sections sorted by `(order, id)` (`sections_by_order()`).
  List<Section> get sectionsByOrder => [..._sections]..sort((a, b) =>
      a.order != b.order ? a.order.compareTo(b.order) : a.id.compareTo(b.id));

  /// Returns the `.addrtab` section, creating it (`ensure_address_table_section`).
  Section ensureAddressTableSection() =>
      _addressTableSection ??= newSection('.addrtab', SectionFlags.none,
          alignment: env.registerSize, order: 0x7FFFFFFF);

  /// Adds [address] to the address table (`add_address_to_address_table`),
  /// reserving a slot that [relocateToBase] uses for jmp/call trampolines.
  void addAddressToAddressTable(int address) {
    if (_addressTableEntries.containsKey(address)) return;
    final section = ensureAddressTableSection();
    _addressTableEntries[address] = null;
    section.virtualSize += env.registerSize;
  }

  /// Creates a new relocation entry (`new_reloc_entry`).
  RelocEntry newRelocEntry(RelocType relocType) {
    final re = RelocEntry._(_relocations.length, relocType);
    _relocations.add(re);
    return re;
  }

  /// Assigns offsets of all sections in the flattened image (`flatten`).
  ///
  /// As upstream, a section aligned below the end of the previous ones
  /// fails with [AsmJitError.tooLarge] before any offset is assigned: the
  /// `.text` section has alignment 0, so a section ordered before it makes
  /// `flatten()` fail.
  void flatten() {
    var end = 0;
    for (final section in sectionsByOrder) {
      final realSize = section.realSize;
      if (realSize != 0) {
        final alignedOffset = _alignUp(end, section.alignment);
        if (alignedOffset < end) {
          throw AsmJitException(AsmJitError.tooLarge,
              'Section ${section.name} cannot be placed at offset $end');
        }
        end = alignedOffset + realSize;
      }
    }

    // Now we know that we can assign offsets of all sections properly.
    Section? prev;
    var offset = 0;
    for (final section in sectionsByOrder) {
      final realSize = section.realSize;
      if (realSize != 0) offset = _alignUp(offset, section.alignment);
      section.offset = offset;

      // Make sure the previous section extends a bit to cover the alignment.
      if (prev != null) prev.virtualSize = offset - prev.offset;

      prev = section;
      offset += realSize;
    }
  }

  /// Size of the flattened image (`code_size()`).
  int get codeSize {
    var offset = 0;
    for (final section in sectionsByOrder) {
      final realSize = section.realSize;
      if (realSize != 0) {
        offset = _alignUp(offset, section.alignment) + realSize;
      }
    }
    return offset;
  }

  static int _alignUp(int x, int alignment) =>
      (x + alignment - 1) & ~(alignment - 1);

  /// Relocates the code to [baseAddress] (`relocate_to_base`): writes every
  /// [RelocEntry] and fills the address table. Call [flatten] first.
  RelocationSummary relocateToBase(int baseAddress) {
    final addressSize = env.registerSize;
    final addressTableSection = _addressTableSection;
    var addressTableEntrySize = 0;

    if (addressTableSection != null) {
      addressTableSection.buffer.clear();
      addressTableSection.buffer.emitZeros(addressTableSection.virtualSize);
    }

    AsmJitException invalidReloc(RelocEntry re) => AsmJitException(
        AsmJitError.invalidRelocEntry, 'Invalid relocation entry #${re.id}');

    // Relocate all recorded locations.
    for (final re in _relocations) {
      // Possibly deleted or optimized-out entry.
      if (re.relocType == RelocType.none) continue;

      final sourceSection = getSection(re.sourceSectionId)!;
      final targetSection = re.targetSectionId != Globals.kInvalidId
          ? getSection(re.targetSectionId)
          : null;

      var value = re.payload;
      final sectionOffset = sourceSection.offset;
      final sourceOffset = re.sourceOffset;

      // Make sure that the `RelocEntry` doesn't go out of bounds.
      final regionSize = re.format.regionSize();
      if (re.sourceOffset >= sourceSection.buffer.length ||
          sourceSection.buffer.length - re.sourceOffset < regionSize) {
        throw invalidReloc(re);
      }

      final buffer = sourceSection.buffer;

      switch (re.relocType) {
        case RelocType.expression:
          value = _evaluateExpression(re.expression!);

        case RelocType.absToAbs:
          break;

        case RelocType.relToAbs:
          // Value is currently a relative offset from the start of its
          // section. Convert it to an absolute offset (with base address).
          if (targetSection == null) throw invalidReloc(re);
          value += baseAddress + targetSection.offset;

        case RelocType.absToRel:
          value -= baseAddress + sectionOffset + sourceOffset + regionSize;

          // Sign extend as we are not interested in the high 32-bit word in
          // a 32-bit address space.
          if (addressSize <= 4) {
            value = value.toSigned(32);
          } else if (value != value.toSigned(32)) {
            throw AsmJitException(AsmJitError.relocOffsetOutOfRange,
                'Relocation #${re.id}: displacement out of range');
          }

        case RelocType.x64AddressEntry:
          final valueOffset = re.sourceOffset + re.format.valueOffset();
          if (re.format.valueSize() != 4 || valueOffset < 2) {
            throw invalidReloc(re);
          }

          // First try whether a relative 32-bit displacement would work.
          value -= baseAddress + sectionOffset + sourceOffset + regionSize;
          if (value != value.toSigned(32)) {
            // Relative 32-bit displacement is not possible, use '.addrtab'.
            if (!_addressTableEntries.containsKey(re.payload)) {
              throw invalidReloc(re);
            }
            final slot =
                _addressTableEntries[re.payload] ??= addressTableEntrySize++;

            final atEntryIndex = slot * addressSize;
            final addrSrc = sectionOffset + sourceOffset + regionSize;
            final addrDst = addressTableSection!.offset + atEntryIndex;

            value = addrDst - addrSrc;
            if (value != value.toSigned(32)) {
              throw AsmJitException(AsmJitError.relocOffsetOutOfRange,
                  'Relocation #${re.id}: address table out of range');
            }

            // Bytes that replace [REX, OPCODE] bytes.
            const byte0 = 0xFF;
            var byte1 = buffer[valueOffset - 1];

            if (byte1 == 0xE8) {
              // Patch CALL/MOD byte to FF /2 (-> 0x15).
              byte1 = _x86EncodeMod(0, 2, 5);
            } else if (byte1 == 0xE9) {
              // Patch JMP/MOD byte to FF /4 (-> 0x25).
              byte1 = _x86EncodeMod(0, 4, 5);
            } else {
              throw invalidReloc(re);
            }

            // Patch `jmp/call` instruction.
            buffer[valueOffset - 2] = byte0;
            buffer[valueOffset - 1] = byte1;

            addressTableSection.buffer.patch64(atEntryIndex, re.payload);
          }

        default:
          throw invalidReloc(re);
      }

      if (!CodeWriterUtils.writeOffset(
          buffer, re.sourceOffset, value, re.format)) {
        throw invalidReloc(re);
      }
    }

    var codeSizeReduction = 0;
    // Fixup the virtual size of the address table if it's the last section.
    if (addressTableSection != null &&
        identical(sectionsByOrder.last, addressTableSection)) {
      final reservedSize = addressTableSection.virtualSize;
      final addressTableSize = addressTableEntrySize * addressSize;

      addressTableSection.buffer.truncate(addressTableSize);
      addressTableSection.virtualSize = addressTableSize;

      assert(reservedSize >= addressTableSize);
      codeSizeReduction = reservedSize - addressTableSize;
    }

    _relocatedBase = baseAddress;
    return RelocationSummary(codeSizeReduction);
  }

  static int _x86EncodeMod(int m, int o, int rm) => (m << 6) | (o << 3) | rm;

  /// `CodeHolder_evaluate_expression()`.
  int _evaluateExpression(Expression exp) {
    final value = [
      for (final v in exp.value)
        switch (v) {
          null => 0,
          final int constant => constant,
          final Label label => () {
              final le = _labelManager.getState(label);
              if (!le.isBound) {
                throw AsmJitException(AsmJitError.expressionLabelNotBound,
                    'Expression label ${label.id} is not bound');
              }
              return _sections[le.sectionId].offset + le.boundOffset!;
            }(),
          final Expression nested => _evaluateExpression(nested),
          _ => throw AsmJitException(
              AsmJitError.invalidState, 'Invalid expression value $v'),
        }
    ];
    final a = value[0];
    final b = value[1];
    return switch (exp.opType) {
      ExpressionOpType.add => a + b,
      ExpressionOpType.sub => a - b,
      ExpressionOpType.mul => a * b,
      ExpressionOpType.sll => (b < 0 || b > 63) ? 0 : a << b,
      ExpressionOpType.srl => (b < 0 || b > 63) ? 0 : a >>> b,
      ExpressionOpType.sra => a >> ((b < 0 || b > 63) ? 63 : b),
    };
  }

  /// Copies the data of the section [sectionId] into [dst]
  /// (`copy_section_data()`): [AsmJitError.invalidSection] if the section is
  /// not valid and [AsmJitError.invalidArgument] if [dst] is smaller than
  /// its buffer. With [CopySectionFlags.kPadSectionBuffer] the rest of [dst]
  /// is zeroed.
  void copySectionData(Uint8List dst, int sectionId,
      [int copyFlags = CopySectionFlags.kNone]) {
    if (!isSectionValid(sectionId)) {
      throw AsmJitException(
          AsmJitError.invalidSection, 'Invalid section id: $sectionId');
    }

    final section = sectionById(sectionId);
    final bufferSize = section.bufferSize;

    if (dst.length < bufferSize) {
      throw AsmJitException(AsmJitError.invalidArgument,
          'copySectionData: destination too small');
    }

    dst.setRange(0, bufferSize, section.buffer.bytes);

    if (bufferSize < dst.length &&
        (copyFlags & CopySectionFlags.kPadSectionBuffer) != 0) {
      dst.fillRange(bufferSize, dst.length, 0);
    }
  }

  /// Copies the flattened image into [dst] (`copy_flattened_data()`): every
  /// section buffer at its [Section.offset] ([AsmJitError.invalidArgument]
  /// if one doesn't fit). [CopySectionFlags.kPadSectionBuffer] zeroes the
  /// virtual part of each section and [CopySectionFlags.kPadTargetBuffer]
  /// the rest of [dst] after the last section.
  void copyFlattenedData(Uint8List dst,
      [int copyFlags = CopySectionFlags.kNone]) {
    final dstSize = dst.length;
    var end = 0;
    for (final section in sectionsByOrder) {
      if (section.offset > dstSize) {
        throw AsmJitException(AsmJitError.invalidArgument,
            'copyFlattenedData: destination too small');
      }

      final bufferSize = section.bufferSize;
      final offset = section.offset;

      if (dstSize - offset < bufferSize) {
        throw AsmJitException(AsmJitError.invalidArgument,
            'copyFlattenedData: destination too small');
      }

      dst.setRange(offset, offset + bufferSize, section.buffer.bytes);
      var paddingSize = 0;

      if ((copyFlags & CopySectionFlags.kPadSectionBuffer) != 0 &&
          bufferSize < section.virtualSize) {
        final limit = dstSize - offset < section.virtualSize
            ? dstSize - offset
            : section.virtualSize;
        paddingSize = limit - bufferSize;
        dst.fillRange(
            offset + bufferSize, offset + bufferSize + paddingSize, 0);
      }

      if (offset + bufferSize + paddingSize > end) {
        end = offset + bufferSize + paddingSize;
      }
    }

    if (end < dstSize && (copyFlags & CopySectionFlags.kPadTargetBuffer) != 0) {
      dst.fillRange(end, dstSize, 0);
    }
  }

  /// Whether the code has relocation entries that [relocateToBase] has not
  /// applied yet.
  bool get needsRelocation =>
      _relocatedBase == null &&
      _relocations.any((re) => re.relocType != RelocType.none);

  // ===========================================================================
  // Label management
  // ===========================================================================

  /// Creates a new label.
  Label newLabel() => _labelManager.newLabel();

  /// Creates a new named label of [type] (`new_named_label_id()`); a local
  /// label belongs to the label [parentId].
  Label newNamedLabel(String name,
          {LabelType type = LabelType.global,
          int parentId = Globals.kInvalidId}) =>
      _labelManager.newNamedLabel(name, type: type, parentId: parentId);

  /// Gets a label by name.
  Label? getLabelByName(String name) => _labelManager.getLabelByName(name);

  /// Id of the named label [name] of the label [parentId]
  /// (`label_id_by_name()`), or `Globals.kInvalidId`.
  int labelIdByName(String name, [int parentId = Globals.kInvalidId]) =>
      _labelManager.labelIdByName(name, parentId);

  /// Whether [labelId] is the id of a label of this code holder
  /// (`is_label_valid()`).
  bool isLabelValid(int labelId) =>
      labelId >= 0 && labelId < _labelManager.labelCount;

  /// The entry of [label] (`label_entry_of()`).
  LabelState labelEntryOf(Label label) => _labelManager.getState(label);

  /// Returns the total number of labels allocated.
  int get labelCount => _labelManager.labelCount;

  /// Ensures the label manager has at least [count] labels.
  void ensureLabelCount(int count) {
    while (_labelManager.labelCount < count) {
      _labelManager.newLabel();
    }
  }

  /// Binds a label to the current position in the text section.
  void bind(Label label) => bindLabel(label, text.id, text.buffer.length);

  /// Attaches a logger to the code holder (alias of [setLogger]).
  void attach(Logger logger) {
    this.logger = logger;
  }

  /// Sets the logger to [logger] (`set_logger()`).
  void setLogger(Logger? logger) {
    this.logger = logger;
  }

  /// Detaches the current logger (alias of [resetLogger]).
  void detach() {
    logger = null;
  }

  /// Resets the logger (`reset_logger()`).
  void resetLogger() {
    detach();
  }

  /// Binds a label to a specific offset of the text section.
  void bindAt(Label label, int offset) => bindLabel(label, text.id, offset);

  /// Whether a label is bound.
  bool isLabelBound(Label label) => _labelManager.isBound(label);

  /// Gets the bound offset of a label.
  int? getLabelOffset(Label label) => _labelManager.getBoundOffset(label);

  /// Whether [label] is bound to the section [sectionId] (`is_bound_to`).
  bool isLabelBoundTo(Label label, int sectionId) {
    final le = _labelManager.getState(label);
    return le.isBound && le.sectionId == sectionId;
  }

  // ===========================================================================
  // Fixups
  // ===========================================================================

  /// Cross-section fixups of bound labels, resolved by
  /// [resolveCrossSectionFixups] (`_fixups`).
  final List<Fixup> _fixups = [];

  int _unresolvedFixupCount = 0;

  /// Number of fixups not resolved yet (`unresolved_fixup_count()`).
  int get unresolvedFixupCount => _unresolvedFixupCount;

  /// Whether some fixups are not resolved yet (`has_unresolved_fixups()`).
  bool get hasUnresolvedFixups => _unresolvedFixupCount != 0;

  /// Creates a fixup of the region at [offset] of section [sectionId] that
  /// references [label], unbound or bound to another section (`new_fixup`).
  Fixup newFixup(
      Label label, int sectionId, int offset, int rel, OffsetFormat format) {
    final le = _labelManager.getState(label);
    final fixup = Fixup(sectionId, offset, rel, format);
    if (le.isBound) {
      // Deviation from upstream, which asserts that the label is not bound:
      // the encoders also create a fixup for a label bound to another
      // section, and upstream then links it into the label's fixup list,
      // which shares storage with the label offset. Executing upstream,
      // `mov(eax, dword_ptr(L))` with L bound in .data turns the offset of L
      // into a pointer and leaves the displacement 0. Here it waits for
      // [resolveCrossSectionFixups] like any cross-section fixup.
      fixup.labelOrRelocId = label.id;
      _fixups.add(fixup);
    } else {
      le.fixups.add(fixup);
    }
    _unresolvedFixupCount++;
    return fixup;
  }

  /// Binds [label] to [toOffset] of section [toSectionId] (`bind_label`) and
  /// resolves the fixups of the same section; cross-section fixups wait for
  /// [resolveCrossSectionFixups].
  void bindLabel(Label label, int toSectionId, int toOffset) {
    if (toSectionId < 0 || toSectionId >= _sections.length) {
      throw AsmJitException(
          AsmJitError.invalidSection, 'Invalid section id: $toSectionId');
    }
    final le = _labelManager.getState(label);

    // Label can be bound only once.
    _labelManager.bind(label, toOffset);
    le.sectionId = toSectionId;

    final buf = _sections[toSectionId].buffer;
    AsmJitException? err;
    var resolved = 0;

    for (final fixup in le.fixups) {
      final relocId = fixup.labelOrRelocId;

      if (relocId != Globals.kInvalidId) {
        // Adjust the relocation payload.
        final re = _relocations[relocId];
        re.payload += toOffset;
        re.targetSectionId = toSectionId;
      } else if (fixup.sectionId != toSectionId) {
        fixup.labelOrRelocId = label.id;
        _fixups.add(fixup);
        continue;
      } else {
        final displacement = toOffset - fixup.offset + fixup.rel;

        // Overwrite a real displacement in the CodeBuffer.
        if (!CodeWriterUtils.writeOffset(
            buf, fixup.offset, displacement, fixup.format)) {
          err ??= AsmJitException(AsmJitError.invalidDisplacement,
              'Label ${label.id}: displacement $displacement does not fit');
          fixup.labelOrRelocId = label.id;
          _fixups.add(fixup);
          continue;
        }
      }
      resolved++;
    }
    le.fixups.clear();
    _unresolvedFixupCount -= resolved;
    if (err != null) throw err;
  }

  /// Resolves the fixups between sections once they have offsets
  /// ([flatten]) (`resolve_cross_section_fixups`).
  void resolveCrossSectionFixups() {
    if (!hasUnresolvedFixups) return;

    AsmJitException? err;
    final unresolved = <Fixup>[];
    for (final fixup in _fixups) {
      final le = _labelManager.getState(Label(fixup.labelOrRelocId));
      final toOffset = _sections[le.sectionId].offset + le.boundOffset!;

      final fromSection = _sections[fixup.sectionId];
      // Calculate the offset relative to the start of the virtual base.
      final fromOffset = fromSection.offset + fixup.offset;
      final displacement = toOffset - fromOffset + fixup.rel;

      // Overwrite a real displacement in the CodeBuffer.
      if (CodeWriterUtils.writeOffset(
          fromSection.buffer, fixup.offset, displacement, fixup.format)) {
        _unresolvedFixupCount--;
      } else {
        err ??= AsmJitException(AsmJitError.invalidDisplacement,
            'Cross-section displacement $displacement does not fit');
        unresolved.add(fixup);
      }
    }
    _fixups
      ..clear()
      ..addAll(unresolved);
    if (err != null) throw err;
  }

  // ===========================================================================
  // Finalization
  // ===========================================================================

  /// Finalizes the code, resolving all relocations.
  ///
  /// Returns a [FinalizedCode] object containing the executable bytes.
  ///
  /// Code with [RelocEntry]s (absolute targets without a known
  /// [baseAddress]) can only run at the address it is relocated to: use
  /// `JitRuntime.add()`, or [flatten] + [relocateToBase] before this.
  FinalizedCode finalize() {
    resolveLabelFixups();

    if (needsRelocation) {
      throw AsmJitException(
          AsmJitError.invalidState,
          'The code has absolute targets that need relocation: use '
          'JitRuntime.add() or flatten() + relocateToBase()');
    }

    // The flattened image: text first, then the other sections.
    final bytes = Uint8List(codeSize);
    copyFlattenedData(bytes);

    _finalizedCode = FinalizedCode._(
      env: env,
      textBytes: bytes,
      dataBytes: null,
      totalSize: bytes.length,
    );
    return _finalizedCode!;
  }

  /// Assigns section offsets ([flatten]) and resolves the cross-section
  /// fixups; fails if a referenced label was never bound.
  void resolveLabelFixups() {
    for (final label in _labelManager.labels) {
      final le = _labelManager.getState(label);
      if (le.isUnbound && le.hasFixups) {
        throw AsmJitException(
          AsmJitError.expressionLabelNotBound,
          'Label ${label.id} is not bound (fixup at offset '
          '${le.fixups.first.offset})',
        );
      }
    }
    flatten();
    resolveCrossSectionFixups();
  }

  // ===========================================================================
  // Reset
  // ===========================================================================

  /// Resets the code holder, clearing all sections and labels.
  ///
  /// As upstream `reinit()` (the port's environment and base address are
  /// final, so this is also its `reset()`): the sections other than `.text`
  /// are removed, `.text` is emptied, and the labels, relocations, fixups
  /// and address table are cleared.
  void reset() {
    text.buffer.clear();
    text.offset = 0;
    text.virtualSize = 0;
    _sections
      ..clear()
      ..add(text);
    _addressTableSection = null;
    _labelManager.clear();
    _relocations.clear();
    _fixups.clear();
    _unresolvedFixupCount = 0;
    _addressTableEntries.clear();
    _relocatedBase = null;
    _finalizedCode = null;
  }

  /// Re-initializes the code holder (`reinit()`, see [reset]).
  void reinit() => reset();
}
