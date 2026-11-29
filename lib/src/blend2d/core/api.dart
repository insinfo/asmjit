// Port of the non-geometry enums and types of blend2d/core/api.h (BLResultCode
// lives in result.dart) and of the internal constants and helpers of
// blend2d/core/api-internal_p.h.
//
// Size model: Blend2D sizes some things with `sizeof(void*)` (impl headers,
// allocation overhead, SSO capacities derived from `sizeof(BLObjectImpl)`).
// The Dart port always uses the 64-bit values so that results don't depend
// on the host (CI also runs 32-bit hosts); see [blTargetArchBits].

import 'result.dart';

/// `BL_MAKE_VERSION(MAJOR, MINOR, PATCH)`.
int blMakeVersion(int major, int minor, int patch) =>
    (major << 16) | (minor << 8) | patch;

/// `BL_VERSION` - version of upstream Blend2D this port follows.
final int blVersion = blMakeVersion(0, 21, 2);

/// `BL_TARGET_ARCH_BITS` used by the size model of the port (see the file
/// comment): always 64.
const int blTargetArchBits = 64;

/// `BL_MAKE_TAG(A, B, C, D)`.
int blMakeTag(int a, int b, int c, int d) =>
    ((a << 24) | (b << 16) | (c << 8) | d) & 0xFFFFFFFF;

/// `BLByteOrder`.
abstract final class BLByteOrder {
  /// Little endian byte-order.
  static const int kLE = 0;

  /// Big endian byte-order.
  static const int kBE = 1;

  /// Native (host) byte-order (every Dart target is little endian).
  static const int kNative = kLE;

  /// Swapped byte-order.
  static const int kSwapped = kBE;
}

/// `BLDataAccessFlags`.
abstract final class BLDataAccessFlags {
  static const int kNoFlags = 0x00;
  static const int kRead = 0x01;
  static const int kWrite = 0x02;
  static const int kRW = 0x03;
}

/// `BLDataSourceType`.
abstract final class BLDataSourceType {
  static const int kNone = 0;
  static const int kMemory = 1;
  static const int kFile = 2;
  static const int kCustom = 3;
  static const int kMaxValue = 3;
}

/// `BLModifyOp` - modification operation applied to Blend2D containers.
abstract final class BLModifyOp {
  /// Assign operation, which reserves space only to fit the requested input.
  static const int kAssignFit = 0;

  /// Assign operation, which takes into consideration successive appends.
  static const int kAssignGrow = 1;

  /// Append operation, which reserves space only to fit the current and
  /// appended content.
  static const int kAppendFit = 2;

  /// Append operation, which takes into consideration successive appends.
  static const int kAppendGrow = 3;

  static const int kMaxValue = 3;

  /// `bl_modify_op_is_append()` (see also [blModifyOpIsAppend]).
  static bool isAppend(int op) => op >= kAppendFit;

  /// `bl_modify_op_does_grow()` (see also [blModifyOpDoesGrow]).
  static bool doesGrow(int op) => (op & 1) != 0;
}

/// `BLBooleanOp`.
abstract final class BLBooleanOp {
  /// Result = B.
  static const int kCopy = 0;

  /// Result = A & B.
  static const int kAnd = 1;

  /// Result = A | B.
  static const int kOr = 2;

  /// Result = A ^ B.
  static const int kXor = 3;

  /// Result = A & ~B.
  static const int kAndNot = 4;

  /// Result = ~A & B.
  static const int kNotAnd = 5;

  static const int kMaxValue = 5;
}

/// `BLExtendMode`.
abstract final class BLExtendMode {
  static const int kPad = 0;
  static const int kRepeat = 1;
  static const int kReflect = 2;
  static const int kPadXPadY = 0;
  static const int kPadXRepeatY = 3;
  static const int kPadXReflectY = 4;
  static const int kRepeatXRepeatY = 1;
  static const int kRepeatXPadY = 5;
  static const int kRepeatXReflectY = 6;
  static const int kReflectXReflectY = 2;
  static const int kReflectXPadY = 7;
  static const int kReflectXRepeatY = 8;
  static const int kSimpleMaxValue = 2;
  static const int kComplexMaxValue = 8;
  static const int kMaxValue = 8;
}

/// `BLTextEncoding`.
abstract final class BLTextEncoding {
  static const int kUtf8 = 0;
  static const int kUtf16 = 1;
  static const int kUtf32 = 2;
  static const int kLatin1 = 3;

  /// Platform `wchar_t`: the port follows the POSIX hosts (UTF-32).
  static const int kWChar = kUtf32;
  static const int kMaxValue = 3;
}

/// Stands for `SIZE_MAX` (`BLRange::everything()`, "no index", "null
/// terminated"): the largest integer that is exact on every Dart platform
/// (2^53 - 1). Sizes and indexes never get near it.
const int blSizeMax = 9007199254740991;

/// `BLRange` - `[start, end)` range used by indexed containers.
final class BLRange {
  int start;
  int end;

  BLRange([this.start = 0, this.end = 0]);

  /// `BLRange::everything()`.
  BLRange.everything()
      : start = 0,
        end = blSizeMax;

  void reset([int rStart = 0, int rEnd = 0]) {
    start = rStart;
    end = rEnd;
  }

  bool equals(BLRange other) => start == other.start && end == other.end;

  @override
  bool operator ==(Object other) => other is BLRange && equals(other);

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'BLRange($start, $end)';
}

// api-internal_p.h
// ================

/// `BL_MODIFY_OP_APPEND_START`.
const int blModifyOpAppendStart = 2;

/// `BL_MODIFY_OP_GROW_MASK`.
const int blModifyOpGrowMask = 1;

bool blModifyOpIsAssign(int modifyOp) => modifyOp < blModifyOpAppendStart;

bool blModifyOpIsAppend(int modifyOp) => modifyOp >= blModifyOpAppendStart;

bool blModifyOpDoesGrow(int modifyOp) => (modifyOp & blModifyOpGrowMask) != 0;

/// `BL_CACHE_LINE_SIZE`.
const int blCacheLineSize = 64;

/// `BL_ALLOC_OVERHEAD` (`sizeof(void*) * 4`, 64-bit size model).
const int blAllocOverhead = 8 * 4;

/// `BL_ALLOC_ALIGNMENT`.
const int blAllocAlignment = 8;

/// `BL_ALLOC_GROW_LIMIT`.
const int blAllocGrowLimit = 1 << 23;

/// `BL_MATRIX_TYPE_MINIMUM_SIZE`.
const int blMatrixTypeMinimumSize = 16;

/// `BL_FONT_DATA_MAX_FACE_COUNT`.
const int blFontDataMaxFaceCount = 256;

/// `BL_RESULT_NOTHING`.
const int blResultNothing = 0xFFFFFFFF;

/// `BLDataAnalysis`.
abstract final class BLDataAnalysis {
  static const int kConforming = 0;
  static const int kNonConforming = 1;
  static const int kInvalidValue = 2;
}

/// `bl_data_access_flags_is_valid()`.
bool blDataAccessFlagsIsValid(int dataAccessFlags) =>
    dataAccessFlags == BLDataAccessFlags.kRead ||
    dataAccessFlags == BLDataAccessFlags.kRW;

/// `bl_make_error()` - upstream only adds a debugger hook.
BLResult blMakeError(BLResult code) => code;

/// `BLResultT<T>` - a result code with a value.
final class BLResultT<T> {
  final BLResult code;
  final T value;

  const BLResultT(this.code, this.value);
}
