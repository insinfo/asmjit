// Port of blend2d/pipeline/jit/pipepart_p.h and pipepart.cpp.

part of 'jit.dart';

/// Pipeline part type (`PipePartType`).
enum PipePartType {
  /// Fill part.
  kFill,

  /// Fetch part.
  kFetch,

  /// Composite part, which uses two fetch parts and composites them.
  kComposite,
}

/// Pipeline part flags (`PipePartFlags`).
abstract final class PipePartFlags {
  /// No flags.
  static const int kNone = 0;

  /// Part was already prepared.
  static const int kPrepareDone = 0x00000001;

  /// Part supports masked access (fetching / storing pixels predicated by a
  /// mask).
  static const int kMaskedAccess = 0x00000002;

  /// Fetch is always rectangular, thus the fetcher should optimize for this
  /// case.
  static const int kRectFill = 0x00000010;

  /// This part performs expensive operations.
  ///
  ///   - if it's a fetcher, the fetch is expensive.
  ///   - if it's a CompOp the composition is expensive.
  ///   - other parts don't use this flag.
  static const int kExpensive = 0x00000020;

  /// Fetching always performs multiple pixels at once, thus the fetcher
  /// always stays in vectorized N mode and not in scalar mode. This flag
  /// helps with avoiding enter_n() and leave_n() when entering main loops.
  static const int kAlwaysMultiple = 0x00000040;

  /// Advancing in X direction is simple and can be called even with zero
  /// `x`.
  static const int kAdvanceXIsSimple = 0x0001000;

  /// Advancing in X direction needs the final X coordinate for
  /// calculations.
  static const int kAdvanceXNeedsX = 0x00020000;

  /// Advancing in X direction needs `delta` argument for calculations.
  static const int kAdvanceXNeedsDiff = 0x00040000;

  static const int kFetchFlags =
      kAdvanceXIsSimple | kAdvanceXNeedsX | kAdvanceXNeedsDiff;
}

/// A base class used by all pipeline parts (`PipePart`).
///
/// This class has basically no functionality, it just defines members that
/// all parts inherit and can use.
class PipePart {
  /// Pointer to `PipeCompiler`.
  final PipeCompiler pc;

  /// Pointer to `asmjit::<arch>::Compiler`.
  final BaseCompiler cc;

  /// Reference to a common constant pool.
  final JitCommonTable ct;

  /// Part type.
  final PipePartType _partType;

  /// Count of children parts, cannot be greater than the capacity of
  /// `_children`.
  int _childCount = 0;

  /// Maximum SIMD width this part supports.
  VecWidth _maxVecWidthSupported = VecWidth.k128;

  /// Part flags.
  int _partFlags = PipePartFlags.kNone;

  /// Used to store children parts, can be introspected as well.
  final List<PipePart?> _children = [null, null];

  /// A global initialization hook.
  ///
  /// This hook is acquired during initialization phase of the part. Please
  /// do not confuse this with loop initializers that contain another hook
  /// that is used during the loop only. Initialization hooks define an entry
  /// for the part where an additional  code can be injected at any time
  /// during pipeline construction.
  BaseNode? _globalHook;

  PipePart(this.pc, this._partType)
      : cc = pc.cc,
        ct = pc.ct;

  // Accessors
  // ---------

  /// Tests whether the part is initialized.
  bool get isPartInitialized => _globalHook != null;

  /// Returns the type of the part.
  PipePartType get partType => _partType;

  /// Returns PipePart flags.
  int get partFlags => _partFlags;

  /// Tests whether this part has the given `flag` set.
  bool hasPartFlag(int flag) => (_partFlags & flag) != 0;

  /// Adds new `flags` to the current [PipePartFlags].
  void addPartFlags(int flags) => _partFlags |= flags;

  /// Removes `flags` from the current [PipePartFlags].
  void removePartFlags(int flags) => _partFlags &= ~flags;

  /// Tests whether the fetch is currently initialized for a rectangular
  /// fill.
  bool get isRectFill => hasPartFlag(PipePartFlags.kRectFill);

  /// Tests whether a compositor or fetcher perform expensive operations.
  bool get isExpensive => hasPartFlag(PipePartFlags.kExpensive);

  /// Tests whether masked access is available.
  ///
  /// This is more a hint than a feature as masked access must be supported
  /// by all fetchers.
  bool get hasMaskedAccess => hasPartFlag(PipePartFlags.kMaskedAccess);

  /// Returns the maximum supported SIMD width.
  VecWidth get maxVecWidthSupported => _maxVecWidthSupported;

  /// Returns the number of children.
  int get childCount => _childCount;

  /// Returns children parts as an array.
  List<PipePart?> get children => _children;

  // Prepare
  // -------

  void preparePart() {}

  // Children
  // --------

  void forEachPart(void Function(PipePart part) f) {
    final n = childCount;
    for (var i = 0; i < n; i++) {
      final child = children[i]!;
      child.forEachPart(f);
    }

    f(this);
  }

  void forEachPartAndMark(int flag, void Function(PipePart part) f) {
    _partFlags |= flag;

    final n = childCount;
    for (var i = 0; i < n; i++) {
      final child = children[i]!;
      if ((child.partFlags & flag) == 0) {
        child.forEachPartAndMark(flag, f);
      }
    }

    f(this);
  }

  // Hooks
  // -----

  void _initGlobalHook(BaseNode? node) {
    // Can be initialized only once.
    assert(_globalHook == null);
    _globalHook = node;
  }

  void _finiGlobalHook() {
    // Initialized by `_init_global_hook()`, cannot be null here.
    assert(_globalHook != null);
    _globalHook = null;
  }
}
