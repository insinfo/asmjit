// Port of blend2d/pipeline/jit/pipeprimitives_p.h and pipeprimitives.cpp.

part of 'jit.dart';

/// Pipeline generator loop-type, used by fillers & compositors
/// (`CMaskLoopType`).
enum CMaskLoopType {
  /// Not in a cmask loop mode.
  kNone,

  /// CMask opaque loop (alpha is 1.0).
  kOpaque,

  /// CMask masked loop (alpha is not 1.0).
  kVariant,
}

/// Type of the pixel (`PixelType`).
///
/// Not the same as format, PixelType could be a bit simplified.
enum PixelType {
  kNone,
  kA8,
  kRGBA32,
  kRGBA64,
}

/// `PixelFlags`.
abstract final class PixelFlags {
  static const int kNone = 0;

  /// Scalar alpha or stencil value in `Pixel::sa` (single pixel quantities
  /// only).
  static const int kSA = 0x00000001;

  /// Packed alpha or stencil components stored in `Pixel::pa`.
  static const int kPA = 0x00000002;

  /// Packed inverted alpha or stencil components stored in `Pixel::pi`.
  static const int kPI = 0x00000004;

  /// Unpacked alpha or stencil components stored in `Pixel::ua`.
  static const int kUA = 0x00000008;

  /// Unpacked and inverted alpha or stencil components stored in
  /// `Pixel::ui`.
  static const int kUI = 0x00000010;

  /// Packed ARGB32 components stored in `Pixel::pc`.
  static const int kPC = 0x00000020;

  /// Unpacked ARGB32 components stored in `Pixel::uc`.
  static const int kUC = 0x00000040;

  /// Last fetch in this scanline, thus at most `N-1` pixels would be used.
  static const int kLastPartial = 0x40000000;

  /// Fetch read-only, registers won't be modified.
  static const int kImmutable = 0x80000000;

  static const int kPA_PI_UA_UI = kPA | kPI | kUA | kUI;
  static const int kPC_UC = kPC | kUC;
}

/// Pixel coverage format that is consumed by the compositor
/// (`PixelCoverageFormat`).
enum PixelCoverageFormat {
  /// Uninitialized format (invalid when passed to API that expects an
  /// initialized one).
  kNone,

  /// Pixel coverage must be packed.
  kPacked,

  /// Pixel coverage must be unpacked.
  kUnpacked,
}

/// Pixel coverage flags (`PixelCoverageFlags`).
abstract final class PixelCoverageFlags {
  /// No coverage flags set.
  static const int kNone = 0;

  /// The coverage is repeated (c-mask fills).
  static const int kRepeated = 0x01;

  /// The coverage is immutable (cannot be altered by the compositor).
  static const int kImmutable = 0x02;

  /// A combination of `kRepeated` and `kImmutable`.
  static const int kRepeatedImmutable = kRepeated | kImmutable;
}

/// Specifies whether to advance pointers (`AdvanceMode`).
enum AdvanceMode {
  kNoAdvance,
  kAdvance,
  kIgnored,
}

/// Specifies gather options (`GatherMode`).
enum GatherMode {
  kFetchAll,
  kNeverFull,
}

/// Flags used by predicated load and store operations (`PredicateFlags`).
abstract final class PredicateFlags {
  /// No flags specified.
  static const int kNone = 0x00000000;

  /// Predicate is never full - contains at most `size() - 1` elements to
  /// read/write.
  ///
  /// This is a hint to the implementation that can be also used as an
  /// assertion.
  static const int kNeverFull = 0x00000001;
}

/// Options used by pixel fetchers (`PixelFetchInfo`).
final class PixelFetchInfo {
  /// Pixel format.
  int _format = FormatExt.kNone;

  /// Pixel components, compatible with `BLFormatFlags`.
  int _components = 0;

  /// A byte offset (memory) where the alpha can be accessed.
  ///
  /// This offset can be added to a memory operand on architectures that
  /// provide addressing modes with offsets.
  int _alphaOffset = 0;

  /// A byte offset already applied to a pointer.
  ///
  /// This is used in cases in which the pipeline loads pixels in a scalar
  /// way (for example extend modes are applied).
  int _appliedOffset = 0;

  PixelFetchInfo();

  PixelFetchInfo.from(PixelFetchInfo other)
      : _format = other._format,
        _components = other._components,
        _alphaOffset = other._alphaOffset,
        _appliedOffset = other._appliedOffset;

  PixelFetchInfo.ofFormat(int format) {
    init(format);
  }

  void init(int format) {
    _format = format;
    _components = blFormatInfo[format].flags & 0xFF;
    _alphaOffset = blFormatInfo[format].aShift ~/ 8;
    _appliedOffset = 0;
  }

  /// Makes the current `byte_offset` applies, which means that ALL source
  /// pointers have `byte_offset` incremented.
  void applyAlphaOffset() => _appliedOffset = _alphaOffset;

  /// Returns pixel format.
  int get format => _format;

  /// Returns source pixel format information.
  BLFormatInfo get formatInfo => blFormatInfo[_format];

  /// Returns bytes per pixel.
  int get bpp => blFormatInfo[_format].depth ~/ 8;

  /// Returns a byte offset of the alpha component that can be applied when
  /// loading alpha component from memory.
  int get alphaOffset => _alphaOffset;

  /// Returns a byte offset that has been already applied to source
  /// pointer(s).
  int get appliedOffset => _appliedOffset;

  /// Calculates the offset that must be used to fetch a full pixel and not
  /// just the alpha.
  int get fetchPixelOffset => -_appliedOffset;

  /// Calculates the offset that must be used when fetching alpha component
  /// from a possibly adjusted source pointer.
  int get fetchAlphaOffset => _alphaOffset - _appliedOffset;

  /// Returns whether the pixel format has RGB components.
  bool get hasRGB => (_components & BLFormatFlags.kRGB) != 0;

  /// Returns whether the pixel format has Alpha component.
  bool get hasAlpha => (_components & BLFormatFlags.kAlpha) != 0;
}

/// `PixelPredicate::MaterializedMask` (X86).
final class MaterializedMask {
  /// The number of elements to access from the end.
  int lastN = 0;

  /// Element size in case this is a vector predicate (always zero when it's
  /// a {k} predicate).
  int elementSize = 0;

  /// Mask register - either an AVX-512 mask (k register) or an
  /// xmm/ymm/zmm vector.
  BaseReg? mask;
}

/// `PixelPredicate::MaterializedEndPtr`: the two last clamped pointers of
/// `ref`.
final class MaterializedEndPtr {
  /// Reference pointer (this is the register used to calculate `end1` and
  /// `end2`).
  BaseReg? ref;

  /// `unsigned_min(ref + 1 * N, ref + (count - 1) * N)`.
  BaseReg? adjusted1;

  /// `unsigned_min(ref + 2 * N, ref + (count - 1) * N)`.
  BaseReg? adjusted2;
}

/// Provides an abstraction regarding predicated loads and stores
/// (`PixelPredicate`).
///
/// Predicated composition may improve performance of span tails if the
/// number of pixels to process is greater than 1 and the processing pipeline
/// can efficiently process more than 4 pixels. In that case it's better to
/// always use predicated loads and stores even if it would have to be
/// emitted as branches.
///
/// Predicates can also be used without masking, however, in that case
/// branches may be emitted instead of predicated (or masked) loads and
/// stores. This is selected automatically depending on the CPU
/// micro-architecture and features.
final class PixelPredicate {
  /// Maximum number of elements that can be loaded / stored.
  ///
  /// This is typically power of 2 minus one - for example 8 pixel wide
  /// pipeline would use predicated loads and stores for 0-7 pixels.
  int _size = 0;

  /// Predicate flags.
  int _flags = PredicateFlags.kNone;

  /// Number of pixels to load/store (starting at #0).
  ///
  /// For example if count is 3, pixels at [0, 1, 2] will be fetched /
  /// stored.
  BaseReg? _count;

  static const int kMaterializedMaskCapacity = 2;

  int _materializedCount = 0;

  /// Contains predicates for load/store instructions that were materialized
  /// (X86).
  final List<MaterializedMask> _materializedMasks = List.generate(
      kMaterializedMaskCapacity, (_) => MaterializedMask(),
      growable: false);

  static const int kMaterializedEndPtrCapacity = 2;

  int _materializedEndPtrCount = 0;

  final List<MaterializedEndPtr> _materializedEndPtrData = List.generate(
      kMaterializedEndPtrCapacity, (_) => MaterializedEndPtr(),
      growable: false);

  PixelPredicate();

  PixelPredicate.of(int size, int flags, BaseReg count) {
    init(size, flags, count);
  }

  void init(int size, int flags, BaseReg count) {
    _size = size;
    _flags = flags;
    _count = count;
  }

  bool get isEmpty => _size == 0;
  int get size => _size;

  int get flags => _flags;
  bool get isNeverFull => (_flags & PredicateFlags.kNeverFull) != 0;

  BaseReg get count => _count!;

  GatherMode get gatherMode =>
      isNeverFull ? GatherMode.kNeverFull : GatherMode.kFetchAll;

  MaterializedEndPtr? findMaterializedEndPtr(BaseReg ref) {
    for (var i = 0; i < _materializedEndPtrCount; i++) {
      if (_materializedEndPtrData[i].ref!.id == ref.id) {
        return _materializedEndPtrData[i];
      }
    }
    return null;
  }

  void addMaterializedEndPtr(
      BaseReg ref, BaseReg adjusted1, BaseReg adjusted2) {
    if (_materializedEndPtrCount >= kMaterializedEndPtrCapacity) return;

    final i = _materializedEndPtrCount;
    _materializedEndPtrData[i].ref = ref;
    _materializedEndPtrData[i].adjusted1 = adjusted1;
    _materializedEndPtrData[i].adjusted2 = adjusted2;
    _materializedEndPtrCount++;
  }
}

/// Represents either Alpha or RGBA pixel (`Pixel`).
///
/// Convention used to define and process pixel components:
///
///   - Prefixes:
///     - "p"  - packed pixel(s) or component(s).
///     - "u"  - unpacked pixel(s) or component(s).
///
///   - Components:
///     - "c"  - Pixel components (ARGB).
///     - "a"  - Pixel alpha values (A).
///     - "i"  - Inverted pixel alpha values (IA).
///     - "m"  - Mask (not part of the pixel itself, comes from a FillPart).
///     - "im" - Mask (not part of the pixel itself, comes from a FillPart).
final class Pixel {
  PixelType _type;
  String _name = '';

  int _flags = PixelFlags.kNone;
  PixelCount _count = 0;

  /// Scalar alpha component (single value only, no packing/unpacking here).
  BaseReg? sa;

  /// Packed alpha components.
  final VecArray pa = VecArray();

  /// Packed inverted alpha components.
  final VecArray pi = VecArray();

  /// Unpacked alpha components.
  final VecArray ua = VecArray();

  /// Unpacked and inverted alpha components.
  final VecArray ui = VecArray();

  /// Packed ARGB32 pixel(s), maximum 8, 16, or 32, depending on SIMD width.
  final VecArray pc = VecArray();

  /// Unpacked ARGB32 pixel(s), maximum 8, 16, or 32, depending on SIMD
  /// width.
  final VecArray uc = VecArray();

  Pixel([this._type = PixelType.kNone]);

  Pixel.named(String name, [this._type = PixelType.kNone]) {
    setName(name);
  }

  void reset([PixelType type = PixelType.kNone]) {
    _type = type;
    _name = '';
    resetAllExceptTypeAndName();
  }

  /// `reset_all_except_type_and_name()` (as upstream, `pi` is not reset).
  void resetAllExceptTypeAndName() {
    _flags = PixelFlags.kNone;
    _count = 0;
    sa = null;
    pa.reset();
    ua.reset();
    ui.reset();
    pc.reset();
    uc.reset();
  }

  PixelType get type => _type;
  void setType(PixelType type) => _type = type;

  bool get isA8 => _type == PixelType.kA8;
  bool get isRGBA32 => _type == PixelType.kRGBA32;
  bool get isRGBA64 => _type == PixelType.kRGBA64;

  String get name => _name;

  /// `set_name()`: at most 13 characters followed by '.' (`char _name[15]`).
  void setName(String name) {
    final len = math.min(name.length, 15 - 2);
    _name = len != 0 ? '${name.substring(0, len)}.' : '';
  }

  int get flags => _flags;

  /// Tests whether all members are immutable (solid fills).
  bool get isImmutable => (_flags & PixelFlags.kImmutable) != 0;

  /// Tests whether this pixel was a partial fetch (the last pixel could be
  /// missing).
  bool get isLastPartial => (_flags & PixelFlags.kLastPartial) != 0;

  void makeImmutable() => _flags |= PixelFlags.kImmutable;

  void setImmutable(bool immutable) =>
      _flags = (_flags & ~PixelFlags.kImmutable) |
          (immutable ? PixelFlags.kImmutable : PixelFlags.kNone);

  PixelCount get count => _count;
  void setCount(PixelCount count) => _count = count;
}

/// Optimized pixel representation used by solid fills (`SolidPixel`).
///
/// Used by both Alpha and RGBA pixel pipelines.
final class SolidPixel {
  SolidPixel() {
    reset();
  }

  /// Scalar alpha or stencil value (A8 pipeline).
  BaseReg? sa;

  /// Scalar pre-processed component, shown as "X" in equations.
  BaseReg? sx;

  /// Scalar pre-processed component, shown as "Y" in equations.
  BaseReg? sy;

  /// Packed pre-processed components, shown as "X" in equations.
  BaseReg? px;

  /// Packed pre-processed components, shown as "Y" in equations.
  BaseReg? py;

  /// Unpacked pre-processed components, shown as "X" in equations.
  BaseReg? ux;

  /// Unpacked pre-processed components, shown as "Y" in equations.
  BaseReg? uy;

  /// Mask vector.
  BaseReg? vm;

  /// Inverted mask vector.
  BaseReg? vn;

  void reset() {
    sa = null;
    sx = null;
    sy = null;

    px = null;
    ux = null;

    py = null;
    uy = null;

    vm = null;
    vn = null;
  }
}

/// A constant mask (CMASK) stored in either GP or XMM register
/// (`PipeCMask`).
final class PipeCMask {
  /// Mask scalar.
  BaseReg? sm;

  /// Inverted mask scalar.
  BaseReg? sn;

  /// Mask vector.
  BaseReg? vm;

  /// Inverted mask vector.
  BaseReg? vn;

  void reset() {
    sm = null;
    sn = null;
    vm = null;
    vn = null;
  }
}
