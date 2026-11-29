// Port of blend2d/core/var.h, var_p.h and var.cpp (BLVar), plus the typed
// property helpers of object.cpp (`bl_object_get_property_bool()` ...),
// which need the `bl_var_to_*()` conversions.
//
// Out parameters: upstream's `T* out` are [BLOut] holders.
//
// Equality of object types that live in other modules (pattern, gradient,
// image, path, font, font settings, bit set, bit array) dispatches through
// [blVarEqualsFuncs]: each module registers its `bl_xxx_equals()` there
// from its `*RtInit()` (upstream calls them directly from
// `bl_var_equals()`). Arrays and strings are handled here.

import '../support/math.dart';
import 'array.dart';
import 'object.dart';
import 'result.dart';
import 'rgba.dart';
import 'api.dart';
import 'string.dart';

/// Holder of an output value (upstream `T* out`).
final class BLOut<T> {
  T value;

  BLOut(this.value);
}

/// `BLVarCore` is a plain [BLObjectCore] in Dart.
typedef BLVarCore = BLObjectCore;

/// `bl_xxx_equals(a, b)` of the object type registered at that index (see
/// the file comment).
final List<bool Function(BLObjectCore a, BLObjectCore b)?> blVarEqualsFuncs =
    List<bool Function(BLObjectCore a, BLObjectCore b)?>.filled(
        BLObjectType.kMaxValue + 1, null);

/// `bl::VarInternal::init_rgba()`.
BLResult _varInitRgba(BLObjectDetail d, BLRgba rgba) {
  final int r = Math.f32ToBits(rgba.r);
  final int g = Math.f32ToBits(rgba.g);
  final int b = Math.f32ToBits(rgba.b);
  // `bl_max<uint32_t>(bits(a), 0)` is a no-op upstream.
  final int a = Math.f32ToBits(rgba.a);
  d.initU32x4(r, g, b, a);
  return BLResultCode.kSuccess;
}

// BLVar - API - Init & Destroy
// ============================

/// `bl_var_init_type()`.
BLResult blVarInitType(BLObjectCore self, int type) {
  BLResult result = BLResultCode.kSuccess;
  if (type < 0 || type > BLObjectType.kMaxValue) {
    type = BLObjectType.kNull;
    result = blMakeError(BLResultCode.kErrorInvalidValue);
  }
  self.d.copyFrom(blObjectDefaults[type].d);
  return result;
}

BLResult blVarInitNull(BLObjectCore self) {
  self.d.initNull();
  return BLResultCode.kSuccess;
}

BLResult blVarInitBool(BLObjectCore self, bool value) {
  self.d.initBool(value);
  return BLResultCode.kSuccess;
}

BLResult blVarInitInt32(BLObjectCore self, int value) {
  self.d.initInt64(value.toSigned(32));
  return BLResultCode.kSuccess;
}

BLResult blVarInitInt64(BLObjectCore self, int value) {
  self.d.initInt64(value);
  return BLResultCode.kSuccess;
}

BLResult blVarInitUInt32(BLObjectCore self, int value) {
  self.d.initUInt64(value & 0xFFFFFFFF);
  return BLResultCode.kSuccess;
}

BLResult blVarInitUInt64(BLObjectCore self, int value) {
  self.d.initUInt64(value);
  return BLResultCode.kSuccess;
}

BLResult blVarInitDouble(BLObjectCore self, double value) {
  self.d.initDouble(value);
  return BLResultCode.kSuccess;
}

BLResult blVarInitRgba(BLObjectCore self, BLRgba rgba) =>
    _varInitRgba(self.d, rgba);

BLResult blVarInitRgba32(BLObjectCore self, int rgba32) {
  self.d.initRgba32(rgba32);
  return BLResultCode.kSuccess;
}

BLResult blVarInitRgba64(BLObjectCore self, int rgba64) {
  self.d.initRgba64(rgba64);
  return BLResultCode.kSuccess;
}

/// `bl_var_init_move()`.
BLResult blVarInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  return blObjectPrivateInitMoveUnknown(self, other);
}

/// `bl_var_init_weak()`.
BLResult blVarInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  return blObjectPrivateInitWeakUnknown(self, other);
}

/// `bl_var_destroy()`.
BLResult blVarDestroy(BLObjectCore self) =>
    ObjectInternal.releaseUnknownInstance(self);

BLResult _releaseTmp(BLObjectDetail tmp) =>
    ObjectInternal.releaseUnknownInstance(BLObjectCore.view(tmp));

/// `bl_var_reset()`.
BLResult blVarReset(BLObjectCore self) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initNull();
  return _releaseTmp(tmp);
}

// BLVar - API - Assign
// ====================

BLResult blVarAssignNull(BLObjectCore self) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initNull();
  return _releaseTmp(tmp);
}

BLResult blVarAssignBool(BLObjectCore self, bool value) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initBool(value);
  return _releaseTmp(tmp);
}

BLResult blVarAssignInt32(BLObjectCore self, int value) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initInt64(value.toSigned(32));
  return _releaseTmp(tmp);
}

BLResult blVarAssignInt64(BLObjectCore self, int value) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initInt64(value);
  return _releaseTmp(tmp);
}

BLResult blVarAssignUInt32(BLObjectCore self, int value) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initUInt64(value & 0xFFFFFFFF);
  return _releaseTmp(tmp);
}

BLResult blVarAssignUInt64(BLObjectCore self, int value) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initUInt64(value);
  return _releaseTmp(tmp);
}

BLResult blVarAssignDouble(BLObjectCore self, double value) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initDouble(value);
  return _releaseTmp(tmp);
}

BLResult blVarAssignRgba(BLObjectCore self, BLRgba rgba) {
  final BLObjectDetail tmp = self.d.clone();
  _varInitRgba(self.d, rgba);
  return _releaseTmp(tmp);
}

BLResult blVarAssignRgba32(BLObjectCore self, int rgba32) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initRgba32(rgba32);
  return _releaseTmp(tmp);
}

BLResult blVarAssignRgba64(BLObjectCore self, int rgba64) {
  final BLObjectDetail tmp = self.d.clone();
  self.d.initRgba64(rgba64);
  return _releaseTmp(tmp);
}

/// `bl_var_assign_move()`.
BLResult blVarAssignMove(BLObjectCore self, BLObjectCore other) {
  final int otherType = other.d.type;
  final BLObjectDetail tmp = other.d.clone();

  other.d.copyFrom(blObjectDefaults[otherType].d);
  ObjectInternal.releaseUnknownInstance(self);

  self.d.copyFrom(tmp);
  return BLResultCode.kSuccess;
}

/// `bl_var_assign_weak()`.
BLResult blVarAssignWeak(BLObjectCore self, BLObjectCore other) =>
    blObjectPrivateAssignWeakUnknown(self, other);

// BLVar - API - Get Type & Value
// ==============================

/// `bl_var_get_type()`.
int blVarGetType(BLObjectCore self) => self.d.type;

const int _int32Min = -2147483648;
const int _int32Max = 2147483647;
const int _uint32Max = 0xFFFFFFFF;
const int _int64Min = -9223372036854775807 - 1;
const int _int64Max = 9223372036854775807;

/// `bl_var_to_bool()`.
///
/// NOTE: for strings upstream returns `!is_empty()` as the result code
/// (`1` for a non-empty string, `0` otherwise) without writing [out]; the
/// port keeps that.
BLResult blVarToBool(BLObjectCore self, BLOut<bool> out) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      out.value = false;
      return BLResultCode.kSuccess;

    case BLObjectType.kBool:
    case BLObjectType.kInt64:
    case BLObjectType.kUInt64:
      out.value = d.u64(0) != 0;
      return BLResultCode.kSuccess;

    case BLObjectType.kDouble:
      out.value = d.f64(0) != 0.0 && !d.f64(0).isNaN;
      return BLResultCode.kSuccess;

    case BLObjectType.kString:
      return BLString.view(d).isEmpty ? 0 : 1;

    default:
      out.value = false;
      return blMakeError(BLResultCode.kErrorInvalidConversion);
  }
}

/// `bl_var_to_int32()`.
BLResult blVarToInt32(BLObjectCore self, BLOut<int> out) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      out.value = 0;
      return BLResultCode.kSuccess;

    case BLObjectType.kBool:
      out.value = (d.u64(0) & 0xFFFFFFFF).toSigned(32);
      return BLResultCode.kSuccess;

    case BLObjectType.kInt64:
      final int v = d.u64(0);
      if (v < _int32Min) {
        out.value = _int32Min;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      if (v > _int32Max) {
        out.value = _int32Max;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      out.value = v;
      return BLResultCode.kSuccess;

    case BLObjectType.kUInt64:
      final int u = d.u64(0);
      // Unsigned `u > INT32_MAX`.
      if (u < 0 || u > _int32Max) {
        out.value = _int32Max;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      out.value = u;
      return BLResultCode.kSuccess;

    case BLObjectType.kDouble:
      final double f = d.f64(0);
      if (f.isNaN) {
        out.value = 0;
        return blMakeError(BLResultCode.kErrorInvalidConversion);
      }
      if (f < _int32Min.toDouble()) {
        out.value = _int32Min;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      if (f > _int32Max.toDouble()) {
        out.value = _int32Max;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      final int v = Math.truncToInt(f);
      out.value = v;
      if (v.toDouble() != f) {
        return blMakeError(BLResultCode.kErrorOverflow);
      } else {
        return BLResultCode.kSuccess;
      }

    default:
      out.value = 0;
      return blMakeError(BLResultCode.kErrorInvalidConversion);
  }
}

/// `bl_var_to_int64()`.
BLResult blVarToInt64(BLObjectCore self, BLOut<int> out) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      out.value = 0;
      return BLResultCode.kSuccess;

    case BLObjectType.kBool:
    case BLObjectType.kInt64:
      out.value = d.u64(0);
      return BLResultCode.kSuccess;

    case BLObjectType.kUInt64:
      final int u = d.u64(0);
      if (u < 0) {
        // Unsigned `u > INT64_MAX`.
        out.value = _int64Max;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      out.value = u;
      return BLResultCode.kSuccess;

    case BLObjectType.kDouble:
      final double f = d.f64(0);
      if (f.isNaN) {
        out.value = 0;
        return blMakeError(BLResultCode.kErrorInvalidConversion);
      }
      if (f < _int64Min.toDouble()) {
        out.value = _int64Min;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      // `double(INT64_MAX)` is 2^63.
      if (f > 9223372036854775808.0) {
        out.value = _int64Max;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      final int v = Math.truncToInt64(f);
      out.value = v;
      if (v.toDouble() != f) {
        return blMakeError(BLResultCode.kErrorOverflow);
      } else {
        return BLResultCode.kSuccess;
      }

    default:
      out.value = 0;
      return blMakeError(BLResultCode.kErrorInvalidConversion);
  }
}

/// `bl_var_to_uint32()`.
BLResult blVarToUInt32(BLObjectCore self, BLOut<int> out) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      out.value = 0;
      return BLResultCode.kSuccess;

    case BLObjectType.kBool:
      out.value = d.u64(0) & 0xFFFFFFFF;
      return BLResultCode.kSuccess;

    case BLObjectType.kUInt64:
      final int v = d.u64(0);
      if (v < 0 || v > _uint32Max) {
        out.value = _uint32Max;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      out.value = v;
      return BLResultCode.kSuccess;

    case BLObjectType.kInt64:
      final int v = d.u64(0);
      if (v < 0) {
        out.value = 0;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      if (v > _uint32Max) {
        out.value = _uint32Max;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      out.value = v;
      return BLResultCode.kSuccess;

    case BLObjectType.kDouble:
      final double f = d.f64(0);
      if (f.isNaN) {
        out.value = 0;
        return blMakeError(BLResultCode.kErrorInvalidConversion);
      }
      if (f < 0) {
        out.value = 0;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      if (f > _uint32Max.toDouble()) {
        out.value = _uint32Max;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      final int v = f.toInt();
      out.value = v;
      if (v.toDouble() != f) return blMakeError(BLResultCode.kErrorOverflow);
      return BLResultCode.kSuccess;

    default:
      out.value = 0;
      return blMakeError(BLResultCode.kErrorInvalidConversion);
  }
}

/// `double(uint64_t)` of a two's complement Dart int.
double _u64ToDouble(int u) {
  if (u >= 0) return u.toDouble();
  // Round to nearest even like the C conversion: halve keeping the sticky
  // bit, convert, double.
  final int half = (u >>> 1) | (u & 1);
  return half.toDouble() * 2.0;
}

/// `uint64_t(double)` for `0 <= f < 2^64` (two's complement Dart int).
int _doubleToU64(double f) {
  if (f < 9223372036854775808.0) return f.toInt();
  return (f - 9223372036854775808.0).toInt() ^ (1 << 63);
}

/// `bl_var_to_uint64()`.
BLResult blVarToUInt64(BLObjectCore self, BLOut<int> out) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      out.value = 0;
      return BLResultCode.kSuccess;

    case BLObjectType.kBool:
    case BLObjectType.kUInt64:
      out.value = d.u64(0);
      return BLResultCode.kSuccess;

    case BLObjectType.kInt64:
      final int v = d.u64(0);
      if (v < 0) {
        out.value = 0;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      out.value = v;
      return BLResultCode.kSuccess;

    case BLObjectType.kDouble:
      final double f = d.f64(0);
      if (f.isNaN) {
        out.value = 0;
        return blMakeError(BLResultCode.kErrorInvalidConversion);
      }
      if (f < 0) {
        out.value = 0;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      // `double(UINT64_MAX)` is 2^64.
      if (f > 18446744073709551616.0) {
        out.value = -1;
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      // NOTE: `uint64_t(2^64)` is UB upstream (x86-64 gives 0, AArch64
      // saturates); the port follows x86-64.
      final int v = f >= 18446744073709551616.0 ? 0 : _doubleToU64(f);
      out.value = v;
      if (_u64ToDouble(v) != f) {
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      return BLResultCode.kSuccess;

    default:
      out.value = 0;
      return blMakeError(BLResultCode.kErrorInvalidConversion);
  }
}

/// `int64_t(double(v))` (x86-64 semantics for out of range values).
int _i64RoundTrip(double v) => Math.truncToInt64(v);

/// `bl_var_to_double()`.
BLResult blVarToDouble(BLObjectCore self, BLOut<double> out) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      out.value = 0.0;
      return BLResultCode.kSuccess;

    case BLObjectType.kBool:
      out.value = d.u64(0) != 0 ? 1.0 : 0.0;
      return BLResultCode.kSuccess;

    case BLObjectType.kInt64:
      final int i = d.u64(0);
      final double v = i.toDouble();
      out.value = v;
      if (_i64RoundTrip(v) != i)
        return blMakeError(BLResultCode.kErrorOverflow);
      return BLResultCode.kSuccess;

    case BLObjectType.kUInt64:
      final int u = d.u64(0);
      final double v = _u64ToDouble(u);
      out.value = v;
      if ((v >= 18446744073709551616.0 ? 0 : _doubleToU64(v)) != u) {
        return blMakeError(BLResultCode.kErrorOverflow);
      }
      return BLResultCode.kSuccess;

    case BLObjectType.kDouble:
      out.value = d.f64(0);
      return BLResultCode.kSuccess;

    default:
      out.value = 0.0;
      return blMakeError(BLResultCode.kErrorInvalidState);
  }
}

BLRgba _rgbaFromDetail(BLObjectDetail d) =>
    BLRgba(d.f32(0), d.f32(1), d.f32(2), d.f32(3));

/// `bl_var_to_rgba()`.
BLResult blVarToRgba(BLObjectCore self, BLRgba out) {
  final BLObjectDetail d = self.d;

  if (!d.hasObjectSignature) {
    out.resetComponents(d.f32(0), d.f32(1), d.f32(2), d.f32(3));
    return BLResultCode.kSuccess;
  }

  if (d.isRgba32) {
    out.resetRgba(BLRgba.fromRgba32(BLRgba32(d.u32[0])));
    return BLResultCode.kSuccess;
  }

  if (d.isRgba64) {
    out.resetRgba(BLRgba.fromRgba64(BLRgba64(d.u64(0))));
    return BLResultCode.kSuccess;
  }

  return blMakeError(BLResultCode.kErrorInvalidState);
}

/// `bl_var_to_rgba32()`.
BLResult blVarToRgba32(BLObjectCore self, BLOut<int> out) {
  final BLObjectDetail d = self.d;

  if (d.isRgba32) {
    out.value = d.u32[0];
    return BLResultCode.kSuccess;
  }

  if (d.isRgba64) {
    out.value = BLRgba32.fromRgba64(BLRgba64(d.u64(0))).value;
    return BLResultCode.kSuccess;
  }

  if (!d.hasObjectSignature) {
    out.value = _rgbaFromDetail(d).toRgba32().value;
    return BLResultCode.kSuccess;
  }

  return blMakeError(BLResultCode.kErrorInvalidState);
}

/// `bl_var_to_rgba64()`.
BLResult blVarToRgba64(BLObjectCore self, BLOut<int> out) {
  final BLObjectDetail d = self.d;

  if (d.isRgba64) {
    out.value = d.u64(0);
    return BLResultCode.kSuccess;
  }

  if (d.isRgba32) {
    out.value = BLRgba64.fromRgba32(BLRgba32(d.u32[0])).value;
    return BLResultCode.kSuccess;
  }

  if (!d.hasObjectSignature) {
    out.value = _rgbaFromDetail(d).toRgba64().value;
    return BLResultCode.kSuccess;
  }

  return blMakeError(BLResultCode.kErrorInvalidState);
}

// BLVar - API - Equality & Comparison
// ===================================

/// `bl_var_equals()`.
bool blVarEquals(BLObjectCore a, BLObjectCore b) => blVarEqualsDetail(a.d, b.d);

/// `bl_var_equals()` on details (used by object arrays).
bool blVarEqualsDetail(BLObjectDetail aD, BLObjectDetail bD) {
  if (aD.equals(bD)) return true;

  final int aType = aD.type;
  final int bType = bD.type;

  if (aType != bType) {
    final BLObjectCore a = BLObjectCore.view(aD);
    if (bType == BLObjectType.kBool) return blVarEqualsBool(a, bD.u64(0) != 0);
    if (bType == BLObjectType.kInt64) return blVarEqualsInt64(a, bD.u64(0));
    if (bType == BLObjectType.kUInt64) return blVarEqualsUInt64(a, bD.u64(0));
    if (bType == BLObjectType.kDouble) return blVarEqualsDouble(a, bD.f64(0));
    return false;
  }

  switch (aType) {
    case BLObjectType.kNull:
      // Suspicious: NULL objects should be binary equal - this should never happen.
      return true;

    case BLObjectType.kRgba:
      // BLRgba must be binary equal.
      return false;

    case BLObjectType.kBool:
    case BLObjectType.kInt64:
    case BLObjectType.kUInt64:
      // These must be binary equal.
      return false;

    case BLObjectType.kDouble:
      // NOTE: upstream compares `a_d.f64_data[0] == a_d.f64_data[0]` (`a`
      // with itself, so any non-NaN double equals any other double); kept.
      return aD.f64(0) == aD.f64(0);

    case BLObjectType.kString:
      return blStringEquals(BLStringCore.view(aD), BLStringCore.view(bD));

    default:
      if (aType >= BLObjectType.kMinArray && aType <= BLObjectType.kMaxArray) {
        return blArrayEquals(BLArrayCore.view(aD), BLArrayCore.view(bD));
      }
      final bool Function(BLObjectCore, BLObjectCore)? f =
          blVarEqualsFuncs[aType];
      if (f != null) return f(BLObjectCore.view(aD), BLObjectCore.view(bD));
      return false;
  }
}

/// `bl_var_equals_null()`.
bool blVarEqualsNull(BLObjectCore self) => self.d.type == BLObjectType.kNull;

/// `bl_var_equals_bool()`.
bool blVarEqualsBool(BLObjectCore self, bool value) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      return false;
    case BLObjectType.kBool:
    case BLObjectType.kInt64:
    case BLObjectType.kUInt64:
      return d.u64(0) == (value ? 1 : 0);
    case BLObjectType.kDouble:
      return d.f64(0) == (value ? 1.0 : 0.0);
    default:
      return false;
  }
}

/// `bl_var_equals_int64()`.
bool blVarEqualsInt64(BLObjectCore self, int value) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      return false;
    case BLObjectType.kBool:
    case BLObjectType.kInt64:
      return d.u64(0) == value;
    case BLObjectType.kUInt64:
      return d.u64(0) == value && value >= 0;
    case BLObjectType.kDouble:
      return d.f64(0) == value.toDouble() &&
          _i64RoundTrip(value.toDouble()) == value;
    default:
      return false;
  }
}

/// `bl_var_equals_uint64()` ([value] is a two's complement Dart int).
bool blVarEqualsUInt64(BLObjectCore self, int value) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      return false;
    case BLObjectType.kBool:
    case BLObjectType.kUInt64:
      return d.u64(0) == value;
    case BLObjectType.kInt64:
      return d.u64(0) == value && d.u64(0) >= 0;
    case BLObjectType.kDouble:
      final double dv = _u64ToDouble(value);
      return d.f64(0) == dv &&
          (dv >= 18446744073709551616.0 ? 0 : _doubleToU64(dv)) == value;
    default:
      return false;
  }
}

/// `bl_var_equals_double()`.
bool blVarEqualsDouble(BLObjectCore self, double value) {
  final BLObjectDetail d = self.d;
  switch (d.type) {
    case BLObjectType.kNull:
      return false;
    case BLObjectType.kBool:
      return d.u64(0).toDouble() == value;
    case BLObjectType.kInt64:
      final int i = d.u64(0);
      return i.toDouble() == value && _i64RoundTrip(i.toDouble()) == i;
    case BLObjectType.kUInt64:
      final int u = d.u64(0);
      final double dv = _u64ToDouble(u);
      return dv == value &&
          (dv >= 18446744073709551616.0 ? 0 : _doubleToU64(dv)) == u;
    case BLObjectType.kDouble:
      return d.f64(0) == value || (d.f64(0).isNaN && value.isNaN);
    default:
      return false;
  }
}

bool _f32x4Equals(BLObjectDetail d, BLRgba rgba) =>
    d.u32[0] == Math.f32ToBits(rgba.r) &&
    d.u32[1] == Math.f32ToBits(rgba.g) &&
    d.u32[2] == Math.f32ToBits(rgba.b) &&
    d.u32[3] == Math.f32ToBits(rgba.a);

bool _rgbaBitsEqual(BLRgba a, BLRgba b) =>
    Math.f32ToBits(a.r) == Math.f32ToBits(b.r) &&
    Math.f32ToBits(a.g) == Math.f32ToBits(b.g) &&
    Math.f32ToBits(a.b) == Math.f32ToBits(b.b) &&
    Math.f32ToBits(a.a) == Math.f32ToBits(b.a);

/// `bl_var_equals_rgba()`.
bool blVarEqualsRgba(BLObjectCore self, BLRgba rgba) {
  final BLObjectDetail d = self.d;

  if (!d.hasObjectSignature) return _f32x4Equals(d, rgba);

  if (d.isRgba32) {
    return _rgbaBitsEqual(BLRgba.fromRgba32(BLRgba32(d.u32[0])), rgba);
  }

  if (d.isRgba64) {
    return _rgbaBitsEqual(BLRgba.fromRgba64(BLRgba64(d.u64(0))), rgba);
  }

  return false;
}

/// `bl_var_equals_rgba32()`.
bool blVarEqualsRgba32(BLObjectCore self, int rgba32) {
  final BLObjectDetail d = self.d;

  if (d.isRgba32) return d.u32[0] == rgba32;

  if (d.isRgba64) {
    final BLRgba64 converted = BLRgba64.fromRgba32(BLRgba32(rgba32));
    return d.u64(0) == converted.value;
  }

  if (!d.hasObjectSignature) {
    return _f32x4Equals(d, BLRgba.fromRgba32(BLRgba32(rgba32)));
  }

  return false;
}

/// `bl_var_equals_rgba64()`.
bool blVarEqualsRgba64(BLObjectCore self, int rgba64) {
  final BLObjectDetail d = self.d;

  if (d.isRgba32) {
    final BLRgba64 converted = BLRgba64.fromRgba32(BLRgba32(d.u32[0]));
    return converted.value == rgba64;
  }

  if (d.isRgba64) return d.u64(0) == rgba64;

  if (!d.hasObjectSignature) {
    return _f32x4Equals(d, BLRgba.fromRgba64(BLRgba64(rgba64)));
  }

  return false;
}

/// `bl_var_strict_equals()`.
bool blVarStrictEquals(BLObjectCore a, BLObjectCore b) => a.d.equals(b.d);

// BLObject - Typed Properties (object.cpp)
// ========================================

/// `bl_object_get_property_bool()`.
BLResult blObjectGetPropertyBool(
    BLObjectCore self, String name, BLOut<bool> valueOut) {
  final BLObjectCore v = BLObjectCore()..d.initNull();
  valueOut.value = false;
  final BLResult r = blObjectGetProperty(self, name, v);
  if (r != BLResultCode.kSuccess) return r;
  final BLResult result = blVarToBool(v, valueOut);
  blVarDestroy(v);
  return result;
}

/// `bl_object_get_property_int32()`.
BLResult blObjectGetPropertyInt32(
    BLObjectCore self, String name, BLOut<int> valueOut) {
  final BLObjectCore v = BLObjectCore()..d.initNull();
  valueOut.value = 0;
  final BLResult r = blObjectGetProperty(self, name, v);
  if (r != BLResultCode.kSuccess) return r;
  final BLResult result = blVarToInt32(v, valueOut);
  blVarDestroy(v);
  return result;
}

/// `bl_object_get_property_int64()`.
BLResult blObjectGetPropertyInt64(
    BLObjectCore self, String name, BLOut<int> valueOut) {
  final BLObjectCore v = BLObjectCore()..d.initNull();
  valueOut.value = 0;
  final BLResult r = blObjectGetProperty(self, name, v);
  if (r != BLResultCode.kSuccess) return r;
  final BLResult result = blVarToInt64(v, valueOut);
  blVarDestroy(v);
  return result;
}

/// `bl_object_get_property_uint32()`.
BLResult blObjectGetPropertyUInt32(
    BLObjectCore self, String name, BLOut<int> valueOut) {
  final BLObjectCore v = BLObjectCore()..d.initNull();
  valueOut.value = 0;
  final BLResult r = blObjectGetProperty(self, name, v);
  if (r != BLResultCode.kSuccess) return r;
  final BLResult result = blVarToUInt32(v, valueOut);
  blVarDestroy(v);
  return result;
}

/// `bl_object_get_property_uint64()`.
BLResult blObjectGetPropertyUInt64(
    BLObjectCore self, String name, BLOut<int> valueOut) {
  final BLObjectCore v = BLObjectCore()..d.initNull();
  valueOut.value = 0;
  final BLResult r = blObjectGetProperty(self, name, v);
  if (r != BLResultCode.kSuccess) return r;
  final BLResult result = blVarToUInt64(v, valueOut);
  blVarDestroy(v);
  return result;
}

/// `bl_object_get_property_double()`.
BLResult blObjectGetPropertyDouble(
    BLObjectCore self, String name, BLOut<double> valueOut) {
  final BLObjectCore v = BLObjectCore()..d.initNull();
  valueOut.value = 0.0;
  final BLResult r = blObjectGetProperty(self, name, v);
  if (r != BLResultCode.kSuccess) return r;
  final BLResult result = blVarToDouble(v, valueOut);
  blVarDestroy(v);
  return result;
}

BLResult blObjectSetPropertyBool(BLObjectCore self, String name, bool value) =>
    blObjectSetProperty(self, name, BLObjectCore()..d.initBool(value));

BLResult blObjectSetPropertyInt32(BLObjectCore self, String name, int value) =>
    blObjectSetProperty(
        self, name, BLObjectCore()..d.initInt64(value.toSigned(32)));

BLResult blObjectSetPropertyInt64(BLObjectCore self, String name, int value) =>
    blObjectSetProperty(self, name, BLObjectCore()..d.initInt64(value));

BLResult blObjectSetPropertyUInt32(BLObjectCore self, String name, int value) =>
    blObjectSetProperty(
        self, name, BLObjectCore()..d.initUInt64(value & 0xFFFFFFFF));

BLResult blObjectSetPropertyUInt64(BLObjectCore self, String name, int value) =>
    blObjectSetProperty(self, name, BLObjectCore()..d.initUInt64(value));

BLResult blObjectSetPropertyDouble(
        BLObjectCore self, String name, double value) =>
    blObjectSetProperty(self, name, BLObjectCore()..d.initDouble(value));

// BLVar - C++ API
// ===============

/// `BLVar` - variant type that can hold any Blend2D object or a primitive
/// value (null, bool, int64, uint64, double, BLRgba, BLRgba32, BLRgba64).
class BLVar extends BLObjectCore {
  /// `kNullSignature`.
  static final int kNullSignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kNull);

  /// `BLVar()` - null.
  BLVar() {
    d.initStatic(BLObjectInfo(kNullSignature));
  }

  BLVar.view(super.d) : super.view();

  BLVar.fromBool(bool value) {
    d.initBool(value);
  }

  /// `BLVar(int64_t)` (any signed integer type).
  BLVar.fromInt64(int value) {
    d.initInt64(value);
  }

  /// `BLVar(uint64_t)` (any unsigned integer type).
  BLVar.fromUInt64(int value) {
    d.initUInt64(value);
  }

  /// `BLVar(float/double)`.
  BLVar.fromDouble(double value) {
    d.initDouble(value);
  }

  BLVar.fromRgba(BLRgba rgba) {
    _varInitRgba(d, rgba);
  }

  BLVar.fromRgba32(BLRgba32 rgba32) {
    d.initRgba32(rgba32.value);
  }

  BLVar.fromRgba64(BLRgba64 rgba64) {
    d.initRgba64(rgba64.value);
  }

  /// `BLVar(const T& object)` - weak copy of any object (or var).
  BLVar.weak(BLObjectCore other) {
    blVarInitWeak(this, other);
  }

  /// `BLVar(T&& object)` - moves [other] into the var (it's reset to its
  /// default).
  BLVar.move(BLObjectCore other) {
    blVarInitMove(this, other);
  }

  static BLVar nullVar() => BLVar();

  BLResult reset() => blVarReset(this);

  void swap(BLObjectCore other) => d.swap(other.d);

  int get type => d.type;

  bool get isArray => d.isArray;
  bool get isBitArray => d.isBitArray;
  bool get isBitSet => d.isBitSet;
  bool get isBool => d.isBool;
  bool get isContext => d.isContext;
  bool get isDouble => d.isDouble;
  bool get isFont => d.isFont;
  bool get isFontData => d.isFontData;
  bool get isFontFace => d.isFontFace;
  bool get isFontManager => d.isFontManager;
  bool get isGradient => d.isGradient;
  bool get isImage => d.isImage;
  bool get isImageCodec => d.isImageCodec;
  bool get isImageDecoder => d.isImageDecoder;
  bool get isImageEncoder => d.isImageEncoder;
  bool get isInt64 => d.isInt64;
  bool get isNull => d.isNull;
  bool get isPath => d.isPath;
  bool get isPattern => d.isPattern;
  bool get isString => d.isString;
  bool get isRgba => d.isRgba;
  bool get isRgba32 => d.isRgba32;
  bool get isRgba64 => d.isRgba64;
  bool get isUInt64 => d.isUInt64;
  bool get isStyle => d.isStyle;

  BLResult toBool(BLOut<bool> out) => blVarToBool(this, out);
  BLResult toInt32(BLOut<int> out) => blVarToInt32(this, out);
  BLResult toInt64(BLOut<int> out) => blVarToInt64(this, out);
  BLResult toUInt32(BLOut<int> out) => blVarToUInt32(this, out);
  BLResult toUInt64(BLOut<int> out) => blVarToUInt64(this, out);
  BLResult toDouble(BLOut<double> out) => blVarToDouble(this, out);
  BLResult toRgba(BLRgba out) => blVarToRgba(this, out);

  BLResult toRgba32(BLRgba32 out) {
    final BLOut<int> v = BLOut<int>(out.value);
    final BLResult r = blVarToRgba32(this, v);
    out.value = v.value;
    return r;
  }

  BLResult toRgba64(BLRgba64 out) {
    final BLOut<int> v = BLOut<int>(out.value);
    final BLResult r = blVarToRgba64(this, v);
    out.value = v.value;
    return r;
  }

  BLResult getProperty(String name, BLObjectCore valueOut) =>
      blObjectGetProperty(this, name, valueOut);

  BLResult setProperty(String name, BLObjectCore value) =>
      blObjectSetProperty(this, name, value);

  /// `as<T>()` for objects: a view of the var's storage (mutating the view
  /// mutates the var), e.g. `v.as(BLString.view)`.
  T as<T>(T Function(BLObjectDetail d) view) => view(d);

  /// `as<BLRgba>()` (a copy).
  BLRgba asRgba() => _rgbaFromDetail(d);

  /// `as<BLRgba32>()` (a copy).
  BLRgba32 asRgba32() => BLRgba32(d.u32[0]);

  /// `as<BLRgba64>()` (a copy).
  BLRgba64 asRgba64() => BLRgba64(d.u64(0));

  /// `assign(value)`: `bool`, `int` (int64), `double`, [BLRgba],
  /// [BLRgba32], [BLRgba64] or any object (weak assignment). Use
  /// [assignUInt64], [assignMove] for the other overloads.
  BLResult assign(Object value) {
    if (value is bool) return blVarAssignBool(this, value);
    if (value is int) return blVarAssignInt64(this, value);
    if (value is double) return blVarAssignDouble(this, value);
    if (value is BLRgba) return blVarAssignRgba(this, value);
    if (value is BLRgba32) return blVarAssignRgba32(this, value.value);
    if (value is BLRgba64) return blVarAssignRgba64(this, value.value);
    return blVarAssignWeak(this, value as BLObjectCore);
  }

  BLResult assignUInt64(int value) => blVarAssignUInt64(this, value);

  BLResult assignMove(BLObjectCore other) => blVarAssignMove(this, other);

  /// `equals(value)`: `bool`, `int` (int64), `double`, [BLRgba] (strict),
  /// [BLRgba32], [BLRgba64] or any object.
  bool equals(Object value) {
    if (value is bool) return blVarEqualsBool(this, value);
    if (value is int) return blVarEqualsInt64(this, value);
    if (value is double) return blVarEqualsDouble(this, value);
    if (value is BLRgba) {
      final BLObjectDetail tmp = BLObjectDetail();
      _varInitRgba(tmp, value);
      return d.equals(tmp);
    }
    if (value is BLRgba32) return blVarEqualsRgba32(this, value.value);
    if (value is BLRgba64) return blVarEqualsRgba64(this, value.value);
    return blVarEquals(this, value as BLObjectCore);
  }

  bool equalsUInt64(int value) => blVarEqualsUInt64(this, value);

  bool strictEquals(BLObjectCore other) => blVarStrictEquals(this, other);

  @override
  String toString() => 'BLVar(type=$type, $d)';
}
