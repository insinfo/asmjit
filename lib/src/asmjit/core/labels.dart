/// AsmJit Labels
///
/// Provides label management for code generation.
/// Ported from asmjit/core/codeholder.h (label-related parts)

import 'error.dart';
import 'fixup.dart';
import 'globals.dart';

/// A label identifier.
///
/// Labels are used to mark positions in code for jumps, calls, and
/// other references. They are identified by an integer ID.
class Label {
  /// The label ID.
  final int id;

  /// Creates a label with the given ID.
  const Label(this.id);

  /// An invalid/uninitialized label.
  static const Label invalid = Label(-1);

  /// Whether this label is valid.
  bool get isValid => id >= 0;

  /// Whether this label is invalid.
  bool get isInvalid => id < 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Label && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'Label($id)';
}

/// The internal state of a label (`LabelEntry`).
class LabelState {
  /// The offset where this label is bound, or null if not yet bound.
  int? boundOffset;

  /// Fixups referencing this label while it is not bound (`_get_fixups()`).
  final List<Fixup> fixups = [];

  /// Optional name for named labels.
  final String? name;

  /// The type of the label (`label_type()`).
  final LabelType labelType;

  /// The id of the parent label of a local label (`parent_id()`), or
  /// `Globals.kInvalidId`.
  final int parentId;

  /// The section ID where this label is bound.
  int sectionId;

  /// Creates a new label state.
  LabelState({
    this.name,
    this.labelType = LabelType.anonymous,
    this.parentId = Globals.kInvalidId,
    this.sectionId = 0,
  });

  /// Whether the label has a name (`has_name()`).
  bool get hasName => name != null;

  /// Whether the label has a parent label (`has_parent()`).
  bool get hasParent => parentId != Globals.kInvalidId;

  /// Whether this label has been bound.
  bool get isBound => boundOffset != null;

  /// Whether this label has not been bound yet.
  bool get isUnbound => boundOffset == null;

  /// Whether this label has any pending fixups.
  bool get hasFixups => fixups.isNotEmpty;
}

/// A place in code or data that references a label which is not known yet
/// (`Fixup`): resolved when the label is bound in the same section, or by
/// `CodeHolder.resolveCrossSectionFixups()` once sections have offsets.
///
/// The written displacement is `target - offset + rel`.
final class Fixup {
  /// Section where the fixup is.
  final int sectionId;

  /// Label id of a cross-section fixup, or the id of the `RelocEntry` whose
  /// payload receives the label offset, or `Globals.kInvalidId`.
  int labelOrRelocId = Globals.kInvalidId;

  /// Offset of the patched region relative to the start of the section.
  final int offset;

  /// Displacement adjustment.
  final int rel;

  /// Format of the written displacement.
  final OffsetFormat format;

  Fixup(this.sectionId, this.offset, this.rel, this.format);
}

/// Type of a label (`LabelType`).
enum LabelType {
  /// Anonymous label: it can have a name, which is only used for debugging.
  anonymous,

  /// Local label: its name is unique within its parent label.
  local,

  /// Global label: its name is unique.
  global,

  /// External label: a global label that references an external symbol.
  external,
}

/// Manages labels for a code holder.
class LabelManager {
  /// All label states, indexed by label ID.
  final List<LabelState> _labels = [];

  /// Named global, external and local labels by [_nameKey]
  /// (`_named_labels`).
  final Map<String, Label> _namedLabels = {};

  /// Key of the named label [name] of [parentId] (upstream hashes the name
  /// with the parent id).
  static String _nameKey(String name, int parentId) =>
      parentId == Globals.kInvalidId ? name : '$parentId\x00$name';

  /// Creates a new label.
  Label newLabel() {
    final id = _labels.length;
    _labels.add(LabelState());
    return Label(id);
  }

  /// Creates a new named label of [type] (`CodeHolder::new_named_label_id()`);
  /// a local label belongs to the label [parentId]. Throws
  /// [AsmJitException] with the upstream error (`InvalidLabelName`,
  /// `LabelNameTooLong`, `InvalidParentLabel`, `LabelAlreadyDefined`).
  Label newNamedLabel(String name,
      {LabelType type = LabelType.global, int parentId = Globals.kInvalidId}) {
    final id = _labels.length;

    if (name.isEmpty) {
      if (type != LabelType.anonymous) {
        throw const AsmJitException(
            AsmJitError.invalidLabelName, 'Invalid label name: ""');
      }
      _labels.add(LabelState());
      return Label(id);
    }

    if (name.length > Globals.kMaxLabelNameSize) {
      throw AsmJitException(
          AsmJitError.labelNameTooLong, 'Label name is too long: $name');
    }

    switch (type) {
      case LabelType.anonymous:
        // Anonymous labels cannot have a parent (or more specifically,
        // parent is useless here).
        if (parentId != Globals.kInvalidId) {
          throw AsmJitException(AsmJitError.invalidParentLabel,
              'Invalid parent label: $parentId');
        }
        _labels.add(LabelState(name: name));
        return Label(id);
      case LabelType.local:
        if (parentId < 0 || parentId >= _labels.length) {
          throw AsmJitException(AsmJitError.invalidParentLabel,
              'Invalid parent label: $parentId');
        }
      case LabelType.global:
      case LabelType.external:
        if (parentId != Globals.kInvalidId) {
          throw AsmJitException(AsmJitError.invalidParentLabel,
              'Invalid parent label: $parentId');
        }
    }

    // Don't allow to insert duplicates. Local labels allow duplicates that
    // have different parents.
    final key = _nameKey(name, parentId);
    if (_namedLabels.containsKey(key)) {
      throw AsmJitException(
        AsmJitError.labelAlreadyDefined,
        'Label "$name" is already defined',
      );
    }

    _labels.add(LabelState(name: name, labelType: type, parentId: parentId));
    final label = Label(id);
    _namedLabels[key] = label;
    return label;
  }

  /// Id of the named label [name] of the label [parentId]
  /// (`CodeHolder::label_id_by_name()`), or `Globals.kInvalidId`. As
  /// upstream, an empty name gives 0.
  int labelIdByName(String name, [int parentId = Globals.kInvalidId]) {
    if (name.isEmpty) return 0;
    return _namedLabels[_nameKey(name, parentId)]?.id ?? Globals.kInvalidId;
  }

  /// Gets a global label by name.
  Label? getLabelByName(String name) => _namedLabels[name];

  /// Gets the state of a label.
  LabelState getState(Label label) {
    if (label.id < 0 || label.id >= _labels.length) {
      throw AsmJitException(
        AsmJitError.invalidLabel,
        'Invalid label ID: ${label.id}',
      );
    }
    return _labels[label.id];
  }

  /// Whether a label is bound.
  bool isBound(Label label) => getState(label).isBound;

  /// Gets the bound offset of a label.
  ///
  /// Returns null if the label is not bound.
  int? getBoundOffset(Label label) => getState(label).boundOffset;

  /// Binds a label to an offset.
  void bind(Label label, int offset) {
    final state = getState(label);
    if (state.isBound) {
      throw AsmJitException(
        AsmJitError.labelAlreadyBound,
        'Label ${label.id} is already bound at offset ${state.boundOffset}',
      );
    }
    state.boundOffset = offset;
  }

  /// Gets all labels.
  Iterable<Label> get labels sync* {
    for (int i = 0; i < _labels.length; i++) {
      yield Label(i);
    }
  }

  /// Gets the number of labels.
  int get labelCount => _labels.length;

  /// Clears all labels.
  void clear() {
    _labels.clear();
    _namedLabels.clear();
  }
}
