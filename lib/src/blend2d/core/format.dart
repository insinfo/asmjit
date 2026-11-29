// Port of blend2d/core/format.h, format_p.h and format.cpp: pixel formats
// (`BLFormat`, `BLFormatFlags`, `bl::FormatExt`, `bl::FormatFlagsExt`) and
// `BLFormatInfo` with its built-in table, query and sanitize.
//
// `BLFormatInfo::palette` shares storage with `sizes`/`shifts` upstream (a
// union; on 64-bit hosts the pointer overlaps all 8 bytes). The port keeps
// [BLFormatInfo.palette] as a separate field (a `Uint32List` of `BLRgba32`
// values) and leaves `sizes`/`shifts` untouched for indexed formats.

import 'dart:typed_data';

import 'api.dart';
import 'result.dart';

/// `BLFormat` - pixel format.
abstract final class BLFormat {
  /// None or invalid pixel format.
  static const int kNone = 0;

  /// 32-bit premultiplied ARGB pixel format (8-bit components).
  static const int kPRGB32 = 1;

  /// 32-bit (X)RGB pixel format (8-bit components, alpha ignored).
  static const int kXRGB32 = 2;

  /// 8-bit alpha-only pixel format.
  static const int kA8 = 3;

  static const int kMaxValue = 3;
}

/// `BLFormatFlags` - pixel format flags.
abstract final class BLFormatFlags {
  static const int kNoFlags = 0;
  static const int kRGB = 0x00000001;
  static const int kAlpha = 0x00000002;
  static const int kRGBA = 0x00000003;
  static const int kLUM = 0x00000004;
  static const int kLUMA = 0x00000006;
  static const int kIndexed = 0x00000010;
  static const int kPremultiplied = 0x00000100;
  static const int kByteSwap = 0x00000200;
  static const int kByteAligned = 0x00010000;
  static const int kUndefinedBits = 0x00020000;

  /// Host byte-order is little endian on every Dart target.
  static const int kLE = 0;
  static const int kBE = kByteSwap;
}

/// `bl::FormatExt` - extended (internal) pixel formats.
abstract final class FormatExt {
  static const int kNone = BLFormat.kNone;
  static const int kPRGB32 = BLFormat.kPRGB32;
  static const int kXRGB32 = BLFormat.kXRGB32;
  static const int kA8 = BLFormat.kA8;
  static const int kFRGB32 = BLFormat.kMaxValue + 1;
  static const int kZERO32 = BLFormat.kMaxValue + 2;
  static const int kPRGB64 = BLFormat.kMaxValue + 3;
  static const int kFRGB64 = BLFormat.kMaxValue + 4;
  static const int kZERO64 = BLFormat.kMaxValue + 5;
  static const int kMaxValue = kZERO64;
  static const int kMaxReserved = 15;
}

/// `bl::kFormatExtCount`.
const int kFormatExtCount = FormatExt.kMaxReserved + 1;

/// `bl::FormatFlagsExt` - extended (internal) pixel format flags.
abstract final class FormatFlagsExt {
  static const int kNoFlags = BLFormatFlags.kNoFlags;
  static const int kRGB = BLFormatFlags.kRGB;
  static const int kAlpha = BLFormatFlags.kAlpha;
  static const int kRGBA = BLFormatFlags.kRGBA;
  static const int kLUM = BLFormatFlags.kLUM;
  static const int kLUMA = BLFormatFlags.kLUMA;
  static const int kIndexed = BLFormatFlags.kIndexed;
  static const int kPremultiplied = BLFormatFlags.kPremultiplied;
  static const int kByteSwap = BLFormatFlags.kByteSwap;
  static const int kByteAligned = BLFormatFlags.kByteAligned;
  static const int kUndefinedBits = BLFormatFlags.kUndefinedBits;
  static const int kLE = BLFormatFlags.kLE;
  static const int kBE = BLFormatFlags.kBE;

  /// Pixel components are always opaque (alpha is 0xFF).
  static const int kFullAlpha = 0x10000000;

  /// Pixel components are always transparent (alpha is 0x00).
  static const int kZeroAlpha = 0x20000000;

  static const int kComponentFlags = kLUM | kRGB | kAlpha;
  static const int kAllPublicFlags =
      kComponentFlags | kIndexed | kPremultiplied | kByteSwap;
}

/// `BLFormatInfo` - pixel format information.
final class BLFormatInfo {
  /// Pixel depth in bits.
  int depth;

  /// Pixel format flags (`BLFormatFlags`).
  int flags;

  /// `sizes[4]` - sizes of R, G, B and A components in bits.
  final Uint8List sizes = Uint8List(4);

  /// `shifts[4]` - shifts of R, G, B and A components in bits.
  final Uint8List shifts = Uint8List(4);

  /// `palette` - palette of indexed formats (`BLRgba32` values). Upstream
  /// this pointer overlaps `sizes`/`shifts` (see the file comment).
  Uint32List? palette;

  BLFormatInfo([this.depth = 0, this.flags = 0]);

  /// Creates a format info from `{depth, flags, sizes, shifts}`.
  BLFormatInfo.of(this.depth, this.flags, List<int> sizes4, List<int> shifts4) {
    setSizes(sizes4[0], sizes4[1], sizes4[2], sizes4[3]);
    setShifts(shifts4[0], shifts4[1], shifts4[2], shifts4[3]);
  }

  /// Creates an indexed format info ([BLFormatFlags.kIndexed] is added to
  /// [flags]); [palette] must have `1 << depth` entries.
  BLFormatInfo.indexed(this.depth, int flags, this.palette)
      : flags = flags | BLFormatFlags.kIndexed;

  int get rSize => sizes[0];
  int get gSize => sizes[1];
  int get bSize => sizes[2];
  int get aSize => sizes[3];
  int get rShift => shifts[0];
  int get gShift => shifts[1];
  int get bShift => shifts[2];
  int get aShift => shifts[3];

  set rSize(int v) => sizes[0] = v;
  set gSize(int v) => sizes[1] = v;
  set bSize(int v) => sizes[2] = v;
  set aSize(int v) => sizes[3] = v;
  set rShift(int v) => shifts[0] = v;
  set gShift(int v) => shifts[1] = v;
  set bShift(int v) => shifts[2] = v;
  set aShift(int v) => shifts[3] = v;

  /// `*this = other`.
  void assign(BLFormatInfo other) {
    depth = other.depth;
    flags = other.flags;
    sizes.setAll(0, other.sizes);
    shifts.setAll(0, other.shifts);
    palette = other.palette;
  }

  BLFormatInfo clone() => BLFormatInfo()..assign(this);

  /// `reset()`.
  void reset() {
    depth = 0;
    flags = 0;
    sizes.fillRange(0, 4, 0);
    shifts.fillRange(0, 4, 0);
    palette = null;
  }

  /// `init(depth, flags, sizes, shifts)`.
  void init(int depth_, int flags_, List<int> sizes_, List<int> shifts_) {
    depth = depth_;
    flags = flags_;
    setSizes(sizes_[0], sizes_[1], sizes_[2], sizes_[3]);
    setShifts(shifts_[0], shifts_[1], shifts_[2], shifts_[3]);
  }

  void setSizes(int r, int g, int b, [int a = 0]) {
    sizes[0] = r;
    sizes[1] = g;
    sizes[2] = b;
    sizes[3] = a;
  }

  void setShifts(int r, int g, int b, [int a = 0]) {
    shifts[0] = r;
    shifts[1] = g;
    shifts[2] = b;
    shifts[3] = a;
  }

  bool hasFlag(int f) => (flags & f) != 0;

  void addFlags(int f) => flags = (flags | f) & 0xFFFFFFFF;

  void clearFlags(int f) => flags = flags & ~f & 0xFFFFFFFF;

  /// `query(format)`.
  BLResult query(int format) => blFormatInfoQuery(this, format);

  /// `sanitize()`.
  BLResult sanitize() => blFormatInfoSanitize(this);

  /// `operator==` (memcmp of the struct; the palette is compared by
  /// identity like upstream's pointer).
  bool equals(BLFormatInfo other) =>
      depth == other.depth &&
      flags == other.flags &&
      identical(palette, other.palette) &&
      sizes[0] == other.sizes[0] &&
      sizes[1] == other.sizes[1] &&
      sizes[2] == other.sizes[2] &&
      sizes[3] == other.sizes[3] &&
      shifts[0] == other.shifts[0] &&
      shifts[1] == other.shifts[1] &&
      shifts[2] == other.shifts[2] &&
      shifts[3] == other.shifts[3];

  @override
  bool operator ==(Object other) => other is BLFormatInfo && equals(other);

  @override
  int get hashCode => Object.hash(depth, flags, sizes[0], sizes[1], sizes[2],
      sizes[3], shifts[0], shifts[1], shifts[2], shifts[3]);

  @override
  String toString() =>
      'BLFormatInfo(depth=$depth, flags=0x${flags.toRadixString(16)}, '
      'sizes=$sizes, shifts=$shifts${palette != null ? ', palette' : ''})';
}

/// `bl::FormatInternal`.
abstract final class FormatInternal {
  /// `make_flags_static(format)`.
  static int makeFlagsStatic(int format) {
    switch (format) {
      case FormatExt.kPRGB32:
        return FormatFlagsExt.kRGBA |
            FormatFlagsExt.kPremultiplied |
            FormatFlagsExt.kByteAligned;
      case FormatExt.kXRGB32:
        return FormatFlagsExt.kRGB |
            FormatFlagsExt.kByteAligned |
            FormatFlagsExt.kUndefinedBits;
      case FormatExt.kA8:
        return FormatFlagsExt.kAlpha | FormatFlagsExt.kByteAligned;
      case FormatExt.kFRGB32:
        return FormatFlagsExt.kRGB |
            FormatFlagsExt.kByteAligned |
            FormatFlagsExt.kFullAlpha;
      case FormatExt.kZERO32:
        return FormatFlagsExt.kRGBA |
            FormatFlagsExt.kByteAligned |
            FormatFlagsExt.kZeroAlpha;
      case FormatExt.kPRGB64:
        return FormatFlagsExt.kRGBA | FormatFlagsExt.kByteAligned;
      case FormatExt.kFRGB64:
        return FormatFlagsExt.kRGB |
            FormatFlagsExt.kByteAligned |
            FormatFlagsExt.kFullAlpha;
      case FormatExt.kZERO64:
        return FormatFlagsExt.kRGBA |
            FormatFlagsExt.kByteAligned |
            FormatFlagsExt.kUndefinedBits |
            FormatFlagsExt.kZeroAlpha;
      default:
        return FormatFlagsExt.kNoFlags;
    }
  }

  /// `has_same_alpha_layout(a, b)`.
  static bool hasSameAlphaLayout(BLFormatInfo a, BLFormatInfo b) =>
      a.sizes[3] == b.sizes[3] && a.shifts[3] == b.shifts[3];

  /// `has_same_rgb_layout(a, b)`.
  static bool hasSameRgbLayout(BLFormatInfo a, BLFormatInfo b) =>
      a.sizes[0] == b.sizes[0] &&
      a.shifts[0] == b.shifts[0] &&
      a.sizes[1] == b.sizes[1] &&
      a.shifts[1] == b.shifts[1] &&
      a.sizes[2] == b.sizes[2] &&
      a.shifts[2] == b.shifts[2];

  /// `has_same_rgba_layout(a, b)`.
  static bool hasSameRgbaLayout(BLFormatInfo a, BLFormatInfo b) =>
      hasSameRgbLayout(a, b) && hasSameAlphaLayout(a, b);

  /// `assign_absolute_masks(info, masks, n)` for 32-bit masks.
  static void assignAbsoluteMasks(BLFormatInfo info, List<int> masks,
      [int n = 4]) {
    info.sizes.fillRange(0, 4, 0);
    info.shifts.fillRange(0, 4, 0);

    for (int i = 0; i < n; i++) {
      int m = masks[i] & 0xFFFFFFFF;
      if (m == 0) continue;

      final int shift = (m & -m).bitLength - 1;
      m >>= shift;
      final int inv = ~m & 0xFFFFFFFF;
      final int size = m >= 0xFFFFFFFF ? 32 : (inv & -inv).bitLength - 1;

      info.sizes[i] = size;
      info.shifts[i] = shift;
    }
  }
}

/// `bl_format_info[]` - built-in formats (public and internal, indexed by
/// [FormatExt]). Do not modify the entries.
final List<BLFormatInfo> blFormatInfo =
    List<BLFormatInfo>.unmodifiable(<BLFormatInfo>[
  // Public Formats:
  BLFormatInfo.of(0, FormatInternal.makeFlagsStatic(0), const <int>[0, 0, 0, 0],
      const <int>[0, 0, 0, 0]), // <kNONE>
  BLFormatInfo.of(32, FormatInternal.makeFlagsStatic(1),
      const <int>[8, 8, 8, 8], const <int>[16, 8, 0, 24]), // <kPRGB32>
  BLFormatInfo.of(32, FormatInternal.makeFlagsStatic(2),
      const <int>[8, 8, 8, 0], const <int>[16, 8, 0, 0]), // <kXRGB32>
  BLFormatInfo.of(8, FormatInternal.makeFlagsStatic(3), const <int>[0, 0, 0, 8],
      const <int>[0, 0, 0, 0]), // <kA8>
  // Internal Formats:
  BLFormatInfo.of(32, FormatInternal.makeFlagsStatic(4),
      const <int>[8, 8, 8, 8], const <int>[16, 8, 0, 24]), // <kFRGB32>
  BLFormatInfo.of(32, FormatInternal.makeFlagsStatic(5),
      const <int>[8, 8, 8, 8], const <int>[16, 8, 0, 24]), // <kZERO32>
  // Internal Formats (only used in few places, not in the generic API).
  BLFormatInfo.of(64, FormatInternal.makeFlagsStatic(6),
      const <int>[16, 16, 16, 16], const <int>[32, 16, 0, 48]), // <kPRGB64>
  BLFormatInfo.of(64, FormatInternal.makeFlagsStatic(7),
      const <int>[16, 16, 16, 16], const <int>[32, 16, 0, 48]), // <kFRGB64>
  BLFormatInfo.of(64, FormatInternal.makeFlagsStatic(8),
      const <int>[16, 16, 16, 16], const <int>[32, 16, 0, 48]), // <kZERO64>
]);

/// `bl_pixel_converter_component_indexes_table[16]`.
const List<int> _componentIndexesTable = <int>[
  0x0, 0x7, 0x8, 0xF, 0x7, 0x0, 0xF, 0x0, //
  0x0, 0x0, 0x0, 0x0, 0x0, 0x0, 0x0, 0x0,
];

/// `bl_format_info_query()`.
BLResult blFormatInfoQuery(BLFormatInfo self, int format) {
  if (format == BLFormat.kNone || format < 0 || format > BLFormat.kMaxValue) {
    self.reset();
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }
  self.assign(blFormatInfo[format]);
  return BLResultCode.kSuccess;
}

bool _blFormatInfoIsDepthValid(int depth) {
  switch (depth) {
    case 1:
    case 2:
    case 4:
    case 8:
    case 16:
    case 24:
    case 32:
      return true;
    default:
      return false;
  }
}

/// `bl_format_info_sanitize()`.
BLResult blFormatInfoSanitize(BLFormatInfo self) {
  final BLFormatInfo f = self;

  // Filter out all flags that will be computed.
  int flags = f.flags & FormatFlagsExt.kAllPublicFlags;

  bool masksOverlap = false;
  bool notByteAligned = false;
  bool crossesByteBoundary = false;
  bool hasUndefinedBits = false;

  // Check depth.
  if (!_blFormatInfoIsDepthValid(f.depth)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  if ((flags & FormatFlagsExt.kIndexed) != 0) {
    // Indexed formats are up to 8 bits-per-pixel and must have palette.
    // (Upstream zeroes `shifts` on 32-bit hosts where they don't overlap the
    // palette pointer; the port keeps the palette separately.)
    if (f.depth > 8 || f.palette == null) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
  } else {
    // Check whether RGB|A components are correct.
    int masksCombined = 0;

    // Check whether pixel components are specified correctly.
    final int componentIndexes = _componentIndexesTable[flags & 0xF];
    if (componentIndexes == 0) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    for (int i = 0; i < 4; i++) {
      final int size = f.sizes[i];
      final int shift = f.shifts[i];

      if (size == 0) {
        // Fail if this component must be provided.
        if ((componentIndexes & (1 << i)) != 0) {
          return blMakeError(BLResultCode.kErrorInvalidValue);
        }

        // Undefined size (0) must have zero shift as well.
        if (shift != 0) return blMakeError(BLResultCode.kErrorInvalidValue);
      } else {
        // Fail if this component must not be provided.
        if ((componentIndexes & (1 << i)) == 0) {
          return blMakeError(BLResultCode.kErrorInvalidValue);
        }

        // Fail if the size is too large.
        if (size > 16) return blMakeError(BLResultCode.kErrorInvalidValue);

        // Shifted mask overflows the pixel depth?
        if (shift + size > f.depth) {
          return blMakeError(BLResultCode.kErrorInvalidValue);
        }

        // Byte aligned means that shifts are [0, 8, 16, 24] and mask is 0xFF.
        if (size != 8 || (shift & 0x7) != 0) notByteAligned = true;

        // Does the mask cross a byte-boundary?
        if ((shift ~/ 8) != ((shift + size - 1) ~/ 8)) {
          crossesByteBoundary = true;
        }

        // Does the mask overlap with others?
        final int maskAsU64 = ((1 << size) - 1) << shift;
        if ((masksCombined & maskAsU64) != 0) {
          masksOverlap = true;

          // Alpha channels cannot overlap.
          if (i == 3) return blMakeError(BLResultCode.kErrorInvalidValue);
        }

        masksCombined |= maskAsU64;
      }
    }

    if ((((1 << f.depth) - 1) ^ masksCombined) != 0) hasUndefinedBits = true;

    // Unset `kPremultiplied` if the format doesn't have alpha.
    if ((flags & FormatFlagsExt.kAlpha) == 0) {
      flags &= ~FormatFlagsExt.kPremultiplied;
    }

    // It's allowed that masks overlap only when the pixel format describes a
    // grayscale (LUM).
    final bool isLUM = (flags & FormatFlagsExt.kLUM) != 0;
    if (isLUM != masksOverlap) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    // RGB components must match in grayscale (LUM) mode.
    if (isLUM &&
        (f.rSize != f.gSize ||
            f.rShift != f.gShift ||
            f.gSize != f.bSize ||
            f.gShift != f.bShift)) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
  }

  // Switch to a native byte-order if possible.
  if ((flags & FormatFlagsExt.kByteSwap) != 0) {
    if (f.depth <= 8) {
      // Switch to native byte-order if the depth <= 8.
      flags &= ~FormatFlagsExt.kByteSwap;
    } else if (!crossesByteBoundary) {
      // Switch to native byte-order if no mask crosses byte boundaries.
      for (int i = 0; i < 4; i++) {
        final int size = f.sizes[i];
        if (size == 0) continue;
        f.shifts[i] = f.depth - f.shifts[i] - size;
      }
      flags &= ~FormatFlagsExt.kByteSwap;
    }
  }

  // Add computed flags.
  if (!notByteAligned) flags |= FormatFlagsExt.kByteAligned;
  if (hasUndefinedBits) flags |= FormatFlagsExt.kUndefinedBits;

  f.flags = flags;
  return BLResultCode.kSuccess;
}
