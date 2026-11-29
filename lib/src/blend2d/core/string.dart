// Port of blend2d/core/string.h, string_p.h and string.cpp (BLString).
//
// A BLString is a byte string (usually UTF-8) that is always followed by a
// null terminator. Small strings (up to [BLString.kSSOCapacity] = 14 bytes)
// live in the object detail like upstream on little endian hosts: bytes
// 0..13 of [BLObjectDetail.u8] hold the characters (bytes 12 and 13 are the
// 'p' and 'q' fields of the info word) and the 'a' field stores
// `size ^ kSSOCapacity`, so a 14 character string is terminated by the 'a'
// field byte itself. Dynamic strings keep `capacity + 1` bytes in
// [BLStringImpl.data].
//
// Pointers: like BLArray, functions returning `char** data_out` return the
// byte index in [BLArrayDataOut.index]; the bytes are [blStringGetData] of
// the string after the call. Functions taking `const char* str, size_t n`
// take a `Uint8List`, a byte offset and a size ([blSizeMax] means
// null-terminated, i.e. up to the first zero byte or the end of the list).
// The C++ wrapper methods also accept Dart `String`s (encoded as UTF-8).
//
// Formatting (`assign_format()` / `append_format()`) is ported with a
// printf subset implemented in Dart ([blStringFormat]): `%d %i %u %x %X %o
// %c %s %%` with flags `-+ #0`, width, precision and the `h hh l ll z j t`
// length modifiers (ignored, values are Dart ints) plus `%f %e %g` for
// doubles; the buffer/capacity logic of `bl_string_apply_op_format_v()` is
// the same as upstream.
//
// Sizes follow the 64-bit size model (`sizeof(BLStringImpl) == 16`).

import 'dart:convert';
import 'dart:typed_data';

import '../support/intops.dart';
import 'api.dart';
import 'array.dart' show BLArrayDataOut;
import 'object.dart';
import 'result.dart';
import 'runtime.dart';

/// `BLStringImpl`.
final class BLStringImpl extends BLObjectImpl {
  /// String data (`capacity + 1` bytes; `data()` upstream).
  Uint8List data = Uint8List(1);

  /// String size [in bytes].
  int size = 0;

  /// String data capacity [in bytes].
  int capacity = 0;
}

/// `BLStringCore` - byte string [C API].
class BLStringCore extends BLObjectCore {
  BLStringCore();

  BLStringCore.view(super.d) : super.view();
}

/// `BLStringView` - `(data, offset, size)` of bytes.
final class BLStringView {
  final Uint8List data;
  final int offset;
  final int size;

  const BLStringView(this.data, this.offset, this.size);
}

/// `bl::StringInternal`.
abstract final class StringInternal {
  /// `sizeof(BLStringImpl)` in the 64-bit size model.
  static const int kImplSize = 16;

  static int implSizeFromCapacity(int capacity) => kImplSize + 1 + capacity;

  static int capacityFromImplSize(int implSize) => implSize - kImplSize - 1;

  static bool isImplMutable(BLStringImpl impl) =>
      ObjectInternal.isImplMutable(impl);

  static BLResult freeImpl(BLStringImpl impl) => ObjectInternal.freeImpl(impl);

  static BLResult releaseImplForce(BLStringImpl impl) =>
      ObjectInternal.derefImplAndTestForce(impl)
          ? freeImpl(impl)
          : BLResultCode.kSuccess;

  static BLStringImpl getImpl(BLStringCore self) =>
      self.d.impl! as BLStringImpl;

  static bool isInstanceMutable(BLStringCore self) =>
      ObjectInternal.isInstanceMutable(self);

  static BLResult retainInstance(BLStringCore self, [int n = 1]) =>
      ObjectInternal.retainInstance(self, n);

  static BLResult releaseInstance(BLStringCore self) =>
      self.d.isRefCountedObject
          ? releaseImplForce(getImpl(self))
          : BLResultCode.kSuccess;

  static BLResult replaceInstance(BLStringCore self, BLObjectDetail other) {
    final BLObjectImpl? impl = self.d.impl;
    final BLObjectInfo info = self.d.info;
    self.d.copyFrom(other);
    return info.isRefCountedObject
        ? releaseImplForce(impl! as BLStringImpl)
        : BLResultCode.kSuccess;
  }

  static int getSsoSize(BLStringCore self) =>
      (self.d.infoBits ^ BLString.kSSOEmptySignature) >> BLObjectInfoShift.kA;

  static Uint8List getData(BLStringCore self) =>
      self.d.sso ? self.d.u8 : getImpl(self).data;

  static int getSize(BLStringCore self) =>
      self.d.sso ? getSsoSize(self) : getImpl(self).size;

  static int getCapacity(BLStringCore self) =>
      self.d.sso ? BLString.kSSOCapacity : getImpl(self).capacity;

  // string.cpp - Commons
  // --------------------

  static int getMaximumSize() => capacityFromImplSize(blObjectImplMaxSize);

  static int expandImplSize(int implSize) => blObjectExpandImplSize(implSize);

  static int expandImplSizeWithModifyOp(int implSize, int modifyOp) =>
      blObjectExpandImplSizeWithModifyOp(implSize, modifyOp);

  static void setSsoSize(BLStringCore self, int newSize) {
    self.d.info = self.d.info.withField(BLObjectInfoShift.kA,
        BLObjectInfoBits.kAMask, newSize ^ BLString.kSSOCapacity);
  }

  static void setSize(BLStringCore self, int newSize) {
    assert(newSize <= getCapacity(self));
    if (self.d.sso) {
      setSsoSize(self, newSize);
    } else {
      getImpl(self).size = newSize;
    }
  }

  static void clearSsoData(BLStringCore self) {
    // memset(char_data, 0, max(kSSOCapacity, kStaticDataSize)).
    self.d.u8.fillRange(0, BLString.kSSOCapacity, 0);
  }

  // string.cpp - Alloc & Free Impl
  // ------------------------------

  static BLResult initSso(BLStringCore self, [int size = 0]) {
    self.d.initStatic(BLObjectInfo.fromTypeWithMarker(BLObjectType.kString) |
        BLObjectInfo.packAbcp(size ^ BLString.kSSOCapacity));
    return BLResultCode.kSuccess;
  }

  static BLResult initDynamic(BLStringCore self, int implSize, [int size = 0]) {
    final BLObjectInfo info =
        BLObjectInfo.fromTypeWithMarker(BLObjectType.kString);
    final BLStringImpl impl = BLStringImpl();
    final BLResult r = blObjectAllocImpl(self, info.bits, impl, implSize);
    if (r != BLResultCode.kSuccess) return r;

    impl.capacity = capacityFromImplSize(implSize);
    impl.size = size;
    impl.data = Uint8List(impl.capacity + 1);
    impl.data[size] = 0;
    return BLResultCode.kSuccess;
  }

  static BLResult initString(BLStringCore self, int size, int capacity) {
    assert(capacity >= size);

    if (capacity <= BLString.kSSOCapacity) {
      initSso(self, size);
      return BLResultCode.kSuccess;
    } else {
      return initDynamic(self, implSizeFromCapacity(size), size);
    }
  }

  static BLResult initStringAndCopy(
      BLStringCore self, int capacity, Uint8List str, int strOffset, int size) {
    assert(capacity >= size);
    final BLResult r = initString(self, size, capacity);
    if (r != BLResultCode.kSuccess) return r;
    _memcpy(getData(self), 0, str, strOffset, size);
    return BLResultCode.kSuccess;
  }

  static void _memcpy(
      Uint8List dst, int dstOffset, Uint8List src, int srcOffset, int n) {
    if (n != 0) dst.setRange(dstOffset, dstOffset + n, src, srcOffset);
  }

  // string.cpp - Manipulation
  // -------------------------

  static BLResult modifyAndCopy(
      BLStringCore self, int op, Uint8List str, int strOffset, int n) {
    final Uint8List uData = getData(self);
    final int uSize = getSize(self);
    final int uCapacity = getCapacity(self);

    final int index = blModifyOpIsAppend(op) ? uSize : 0;
    final int sizeAfter = IntOps.uaddSaturate64(index, n);
    final bool immutable = !isInstanceMutable(self);

    if (immutable || _ugt(sizeAfter, uCapacity)) {
      if (_ugt(sizeAfter, getMaximumSize())) {
        return blMakeError(BLResultCode.kErrorOutOfMemory);
      }

      // Use a temporary object to avoid possible overlaps with both 'self' and 'str'.
      final BLStringCore newO = BLStringCore();
      Uint8List dst;

      if (sizeAfter <= BLString.kSSOCapacity && !blModifyOpDoesGrow(op)) {
        // DEVIATION: upstream initializes `self` here (`init_sso(self, ...)`)
        // and then replaces it with the uninitialized `newO` (`self` ends up
        // with garbage and the old impl is never released). Proven by
        // running upstream: `BLString a(long); BLString b(a); b.assign("hi")`
        // leaves `b` with info 0x00000001 and `a`'s ref count at 2. The
        // port initializes `newO`, which is what the code intends.
        initSso(newO, sizeAfter);
        dst = newO.d.u8;
      } else {
        final int implSize =
            expandImplSizeWithModifyOp(implSizeFromCapacity(sizeAfter), op);
        final BLResult r = initDynamic(newO, implSize, sizeAfter);
        if (r != BLResultCode.kSuccess) return r;
        dst = getImpl(newO).data;
      }

      _memcpy(dst, 0, uData, 0, index);
      _memcpy(dst, index, str, strOffset, n);
      return replaceInstance(self, newO.d);
    }

    // memmove(u.data + index, str, n).
    _memcpy(uData, index, str, strOffset, n);
    uData[sizeAfter] = 0;

    if (self.d.sso) {
      setSsoSize(self, sizeAfter);
      if (blModifyOpIsAssign(op)) {
        uData.fillRange(sizeAfter, BLString.kSSOCapacity, 0);
      }
      return BLResultCode.kSuccess;
    } else {
      getImpl(self).size = sizeAfter;
      return BLResultCode.kSuccess;
    }
  }

  static BLResult insertAndCopy(
      BLStringCore self, int index, Uint8List str, int strOffset, int n) {
    final Uint8List uData = getData(self);
    final int uSize = getSize(self);
    final int uCapacity = getCapacity(self);

    final int endIndex = index + n;
    final int sizeAfter = IntOps.uaddSaturate64(uSize, n);
    final bool immutable = !isInstanceMutable(self);

    if (immutable || _ugt(sizeAfter, uCapacity)) {
      if (_ugt(sizeAfter, getMaximumSize())) {
        return blMakeError(BLResultCode.kErrorOutOfMemory);
      }

      final BLStringCore newO = BLStringCore();
      final int implSize = expandImplSize(implSizeFromCapacity(sizeAfter));
      final BLResult r = initDynamic(newO, implSize, sizeAfter);
      if (r != BLResultCode.kSuccess) return r;

      final Uint8List dst = getImpl(newO).data;
      _memcpy(dst, 0, uData, 0, index);
      _memcpy(dst, endIndex, uData, index, uSize - index);
      _memcpy(dst, index, str, strOffset, n);
      return replaceInstance(self, newO.d);
    } else {
      setSize(self, sizeAfter);

      int dst = index;
      final int dstEnd = uSize + n;

      // Move the memory in-place making space for items to insert.
      //
      // NOTE: +1 includes a NULL terminator.
      uData.setRange(dst + n, dst + n + (uSize - index + 1), uData, dst);

      if (!identical(str, uData) &&
          !(str.buffer == uData.buffer &&
              str.offsetInBytes == uData.offsetInBytes)) {
        // No overlap possible.
        _memcpy(uData, dst, str, strOffset, n);
        return BLResultCode.kSuccess;
      }

      // Split the [str:str_end] into LEAD and TRAIL slices and shift TRAIL slice in a way to cancel the
      // `memmove()` if `str` overlaps `dst`.
      int src = strOffset;
      int nLeadBytes = 0;
      if (src < dst) {
        nLeadBytes = (dst - src) < n ? dst - src : n;
        _memcpy(uData, dst, uData, src, nLeadBytes);

        dst += nLeadBytes;
        src += nLeadBytes;
      }

      // Trailing area - we either shift none or all of it.
      if (src < dstEnd) src += n; // Shift source in case of overlap.

      _memcpy(uData, dst, uData, src, n - nLeadBytes);
      return BLResultCode.kSuccess;
    }
  }
}

bool _ugt(int a, int b) => (a ^ (1 << 63)) > (b ^ (1 << 63));

/// `strlen()` of [str] from [offset] (stops at the end of the list).
int _strlen(Uint8List str, int offset) {
  int i = offset;
  while (i < str.length && str[i] != 0) {
    i++;
  }
  return i - offset;
}

/// Byte of a null terminated input (reads past the end as 0).
int _cstrAt(Uint8List str, int i) => i < str.length ? str[i] : 0;

// bl::String - API - Construction & Destruction
// =============================================

/// `bl_string_init()`.
BLResult blStringInit(BLStringCore self) {
  StringInternal.initSso(self);
  return BLResultCode.kSuccess;
}

/// `bl_string_init_move()`.
BLResult blStringInitMove(BLStringCore self, BLStringCore other) {
  assert(!identical(self, other));
  assert(other.d.isString);

  self.d.copyFrom(other.d);
  StringInternal.initSso(other);
  return BLResultCode.kSuccess;
}

/// `bl_string_init_weak()`.
BLResult blStringInitWeak(BLStringCore self, BLStringCore other) {
  assert(!identical(self, other));
  assert(other.d.isString);

  self.d.copyFrom(other.d);
  return StringInternal.retainInstance(self);
}

/// `bl_string_init_with_data()`.
BLResult blStringInitWithData(
    BLStringCore self, Uint8List str, int strOffset, int size) {
  if (size == blSizeMax) size = _strlen(str, strOffset);

  final BLResult result =
      StringInternal.initStringAndCopy(self, size, str, strOffset, size);
  if (result != BLResultCode.kSuccess) StringInternal.initSso(self);
  return result;
}

/// `bl_string_destroy()`.
BLResult blStringDestroy(BLStringCore self) {
  assert(self.d.isString);
  return StringInternal.releaseInstance(self);
}

// bl::String - API - Common Functionality
// =======================================

/// `bl_string_reset()`.
BLResult blStringReset(BLStringCore self) {
  assert(self.d.isString);
  StringInternal.releaseInstance(self);
  StringInternal.initSso(self);
  return BLResultCode.kSuccess;
}

// bl::String - API - Accessors
// ============================

/// `bl_string_get_data()` - the bytes (the string starts at index 0 and is
/// followed by a null terminator).
Uint8List blStringGetData(BLStringCore self) {
  assert(self.d.isString);
  return StringInternal.getData(self);
}

/// `bl_string_get_size()`.
int blStringGetSize(BLStringCore self) {
  assert(self.d.isString);
  return StringInternal.getSize(self);
}

/// `bl_string_get_capacity()`.
int blStringGetCapacity(BLStringCore self) {
  assert(self.d.isString);
  return StringInternal.getCapacity(self);
}

// bl::String - API - Data Manipulation - Storage Management
// =========================================================

/// `bl_string_clear()`.
BLResult blStringClear(BLStringCore self) {
  assert(self.d.isString);

  if (self.d.sso) {
    final int size = StringInternal.getSsoSize(self);
    if (size != 0) {
      StringInternal.clearSsoData(self);
      StringInternal.setSsoSize(self, 0);
    }
    return BLResultCode.kSuccess;
  } else {
    final BLStringImpl selfImpl = StringInternal.getImpl(self);

    if (!StringInternal.isImplMutable(selfImpl)) {
      StringInternal.releaseInstance(self);
      StringInternal.initSso(self);
      return BLResultCode.kSuccess;
    }

    if (selfImpl.size != 0) {
      selfImpl.size = 0;
      selfImpl.data[0] = 0;
    }
    return BLResultCode.kSuccess;
  }
}

/// `bl_string_shrink()`.
BLResult blStringShrink(BLStringCore self) {
  assert(self.d.isString);

  if (self.d.sso) return BLResultCode.kSuccess;

  final BLStringImpl selfImpl = StringInternal.getImpl(self);
  if (!ObjectInternal.isImplRefCounted(selfImpl)) return BLResultCode.kSuccess;

  final Uint8List data = selfImpl.data;
  final int size = selfImpl.size;

  if (size <= BLString.kSSOCapacity ||
      size + blObjectImplAlignment <= selfImpl.capacity) {
    // Use static storage if the string is small enough to hold the data. Only try to reduce the capacity if the string
    // is dynamic and reallocating the storage would save at least a single cache line, otherwise we would end up most
    // likely with a similar size of the Impl.
    final BLStringCore tmp = BLStringCore();
    final BLResult r =
        StringInternal.initStringAndCopy(tmp, size, data, 0, size);
    if (r != BLResultCode.kSuccess) return r;
    return StringInternal.replaceInstance(self, tmp.d);
  }

  return BLResultCode.kSuccess;
}

/// `bl_string_reserve()`.
BLResult blStringReserve(BLStringCore self, int n) {
  assert(self.d.isString);

  final Uint8List uData = StringInternal.getData(self);
  final int uSize = StringInternal.getSize(self);
  final int uCapacity = StringInternal.getCapacity(self);
  final bool immutable = !StringInternal.isInstanceMutable(self);

  if (!immutable && !_ugt(n, uCapacity)) return BLResultCode.kSuccess;

  final BLStringCore newO = BLStringCore();
  final BLResult r = StringInternal.initDynamic(
      newO, StringInternal.implSizeFromCapacity(uSize > n ? uSize : n), uSize);
  if (r != BLResultCode.kSuccess) return r;

  final Uint8List dst = StringInternal.getImpl(newO).data;
  StringInternal._memcpy(dst, 0, uData, 0, uSize);
  return StringInternal.replaceInstance(self, newO.d);
}

/// `bl_string_resize()`.
BLResult blStringResize(BLStringCore self, int n, int fill) {
  assert(self.d.isString);

  final Uint8List uData = StringInternal.getData(self);
  final int uSize = StringInternal.getSize(self);

  if (n <= uSize) {
    if (n == uSize) return BLResultCode.kSuccess;

    // If `n` is lesser than the current `size` it's a truncation.
    if (!StringInternal.isInstanceMutable(self)) {
      final BLStringCore newO = BLStringCore();
      final BLResult r = StringInternal.initStringAndCopy(newO, n, uData, 0, n);
      if (r != BLResultCode.kSuccess) return r;
      return StringInternal.replaceInstance(self, newO.d);
    } else {
      if (self.d.sso) {
        // Clears all unused bytes in the SSO storage.
        uData.fillRange(n, uSize, 0);
        StringInternal.setSsoSize(self, n);
        return BLResultCode.kSuccess;
      } else {
        final BLStringImpl impl = StringInternal.getImpl(self);
        impl.size = n;
        impl.data[n] = 0;
        return BLResultCode.kSuccess;
      }
    }
  } else {
    n -= uSize;
    final BLArrayDataOut out = BLArrayDataOut();
    final BLResult r = blStringModifyOp(self, BLModifyOp.kAppendFit, n, out);
    if (r != BLResultCode.kSuccess) return r;
    StringInternal.getData(self)
        .fillRange(out.index, out.index + n, fill & 0xFF);
    return BLResultCode.kSuccess;
  }
}

// bl::String - API - Data Manipulation - Modify Operations
// ========================================================

/// `bl_string_make_mutable()`.
BLResult blStringMakeMutable(BLStringCore self, BLArrayDataOut dataOut) {
  assert(self.d.isString);
  dataOut.index = 0;

  if (self.d.sso) return BLResultCode.kSuccess;

  final BLStringImpl selfImpl = StringInternal.getImpl(self);
  if (StringInternal.isImplMutable(selfImpl)) return BLResultCode.kSuccess;

  // Temporarily store it here as we need to create a new instance on 'self' to be able to return `data_out` ptr.
  final BLStringCore tmp = BLStringCore()..d.copyFrom(self.d);
  final int size = selfImpl.size;
  final BLResult r =
      StringInternal.initStringAndCopy(self, size, selfImpl.data, 0, size);
  if (r != BLResultCode.kSuccess) return r;
  return StringInternal.releaseInstance(tmp);
}

/// `bl_string_modify_op()`.
BLResult blStringModifyOp(
    BLStringCore self, int op, int n, BLArrayDataOut dataOut) {
  assert(self.d.isString);

  final Uint8List uData = StringInternal.getData(self);
  final int uSize = StringInternal.getSize(self);
  final int uCapacity = StringInternal.getCapacity(self);

  final int index = blModifyOpIsAppend(op) ? uSize : 0;
  final int sizeAfter = IntOps.uaddSaturate64(index, n);
  final bool immutable = !StringInternal.isInstanceMutable(self);

  if (immutable || _ugt(sizeAfter, uCapacity)) {
    final BLStringCore tmp = BLStringCore()..d.copyFrom(self.d);
    Uint8List dst;
    final Uint8List src = StringInternal.getData(tmp);

    if (sizeAfter <= BLString.kSSOCapacity && !blModifyOpDoesGrow(op)) {
      StringInternal.initSso(self, sizeAfter);
      dst = self.d.u8;
    } else {
      dataOut.index = 0;
      if (_ugt(sizeAfter, StringInternal.getMaximumSize())) {
        return blMakeError(BLResultCode.kErrorOutOfMemory);
      }

      final int implSize = StringInternal.expandImplSizeWithModifyOp(
          StringInternal.implSizeFromCapacity(sizeAfter), op);
      final BLResult r = StringInternal.initDynamic(self, implSize, sizeAfter);
      if (r != BLResultCode.kSuccess) return r;
      dst = StringInternal.getImpl(self).data;
    }

    dataOut.index = index;
    StringInternal._memcpy(dst, 0, src, 0, index);
    dst[sizeAfter] = 0;
    return StringInternal.releaseInstance(tmp);
  }

  dataOut.index = index;
  uData[sizeAfter] = 0;

  if (self.d.sso) {
    StringInternal.setSsoSize(self, sizeAfter);
    if (blModifyOpIsAssign(op)) StringInternal.clearSsoData(self);
    return BLResultCode.kSuccess;
  } else {
    StringInternal.getImpl(self).size = sizeAfter;
    return BLResultCode.kSuccess;
  }
}

/// `bl_string_insert_op()`.
BLResult blStringInsertOp(
    BLStringCore self, int index, int n, BLArrayDataOut dataOut) {
  assert(self.d.isString);

  final Uint8List uData = StringInternal.getData(self);
  final int uSize = StringInternal.getSize(self);
  final int uCapacity = StringInternal.getCapacity(self);

  final int sizeAfter = IntOps.uaddSaturate64(uSize, n);
  final bool immutable = !StringInternal.isInstanceMutable(self);

  if (immutable || _ugt(sizeAfter, uCapacity)) {
    dataOut.index = 0;
    if (_ugt(sizeAfter, StringInternal.getMaximumSize())) {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    final BLStringCore newO = BLStringCore();
    final int implSize = StringInternal.expandImplSize(
        StringInternal.implSizeFromCapacity(sizeAfter));
    final BLResult r = StringInternal.initDynamic(newO, implSize, sizeAfter);
    if (r != BLResultCode.kSuccess) return r;

    final Uint8List dst = StringInternal.getImpl(newO).data;
    StringInternal._memcpy(dst, 0, uData, 0, index);
    StringInternal._memcpy(dst, index + n, uData, index, uSize - index);

    dataOut.index = index;
    return StringInternal.replaceInstance(self, newO.d);
  } else {
    StringInternal.setSize(self, sizeAfter);
    uData.setRange(index + n, index + n + (uSize - index), uData, index);
    uData[sizeAfter] = 0;

    dataOut.index = index;
    return BLResultCode.kSuccess;
  }
}

// bl::String - API - Data Manipulation - Assignment
// =================================================

/// `bl_string_assign_move()`.
BLResult blStringAssignMove(BLStringCore self, BLStringCore other) {
  assert(self.d.isString);
  assert(other.d.isString);

  final BLObjectDetail tmp = other.d.clone();
  StringInternal.initSso(other);
  return StringInternal.replaceInstance(self, tmp);
}

/// `bl_string_assign_weak()`.
BLResult blStringAssignWeak(BLStringCore self, BLStringCore other) {
  assert(self.d.isString);
  assert(other.d.isString);

  ObjectInternal.retainInstance(other);
  return StringInternal.replaceInstance(self, other.d);
}

/// `bl_string_assign_deep()`.
BLResult blStringAssignDeep(BLStringCore self, BLStringCore other) {
  assert(self.d.isString);
  assert(other.d.isString);

  return StringInternal.modifyAndCopy(self, BLModifyOp.kAssignFit,
      StringInternal.getData(other), 0, StringInternal.getSize(other));
}

/// `bl_string_assign_data()`.
BLResult blStringAssignData(
    BLStringCore self, Uint8List str, int strOffset, int n) {
  assert(self.d.isString);

  if (n == blSizeMax) n = _strlen(str, strOffset);
  return StringInternal.modifyAndCopy(
      self, BLModifyOp.kAssignFit, str, strOffset, n);
}

// bl::String - API - Data Manipulation - ApplyOp
// ==============================================

/// `bl_string_apply_op_char()`.
BLResult blStringApplyOpChar(BLStringCore self, int op, int c, int n) {
  assert(self.d.isString);

  final BLArrayDataOut out = BLArrayDataOut();
  final BLResult r = blStringModifyOp(self, op, n, out);
  if (r != BLResultCode.kSuccess) return r;

  StringInternal.getData(self).fillRange(out.index, out.index + n, c & 0xFF);
  return BLResultCode.kSuccess;
}

/// `bl_string_apply_op_data()`.
BLResult blStringApplyOpData(
    BLStringCore self, int op, Uint8List str, int strOffset, int n) {
  assert(self.d.isString);

  if (n == blSizeMax) n = _strlen(str, strOffset);
  return StringInternal.modifyAndCopy(self, op, str, strOffset, n);
}

/// `bl_string_apply_op_string()`.
BLResult blStringApplyOpString(BLStringCore self, int op, BLStringCore other) {
  assert(self.d.isString);

  return StringInternal.modifyAndCopy(self, op, StringInternal.getData(other),
      0, StringInternal.getSize(other));
}

/// `bl_string_apply_op_format_v()` - [fmt] is a printf format (see the file
/// comment for the supported subset) and [args] its arguments.
BLResult blStringApplyOpFormat(
    BLStringCore self, int op, String fmt, List<Object?> args) {
  assert(self.d.isString);

  final Uint8List uData = StringInternal.getData(self);
  final int uSize = StringInternal.getSize(self);
  final int uCapacity = StringInternal.getCapacity(self);

  final int index = blModifyOpIsAppend(op) ? uSize : 0;
  final int remaining = uCapacity - index;
  final bool mutable = StringInternal.isInstanceMutable(self);

  final Uint8List? formatted = blStringFormat(fmt, args);
  if (formatted == null) return blMakeError(BLResultCode.kErrorInvalidValue);
  final int outputSize = formatted.length;

  if (mutable && remaining >= 64) {
    // vsnprintf() writes at most `remaining` bytes + null terminator.
    final int written = outputSize <= remaining ? outputSize : remaining;
    StringInternal._memcpy(uData, index, formatted, 0, written);
    uData[index + written] = 0;

    if (outputSize <= remaining) {
      StringInternal.setSize(self, index + outputSize);
      return BLResultCode.kSuccess;
    }
  } else {
    // If the `output_size` is less than our buffer size (1024) then we are
    // fine and the formatted text is already in the buffer.
    if (outputSize < 1024) {
      return blStringApplyOpData(self, op, formatted, 0, outputSize);
    }
  }

  // If we are here it means that the string is either not large enough to hold the formatted text or it's not
  // mutable. In both cases we have to allocate a new buffer and call `vsnprintf` again.
  final int sizeAfter = IntOps.uaddSaturate64(index, outputSize);
  if (_ugt(sizeAfter, StringInternal.getMaximumSize())) {
    return blMakeError(BLResultCode.kErrorOutOfMemory);
  }

  final BLStringCore newO = BLStringCore();
  final int implSize = StringInternal.expandImplSizeWithModifyOp(
      StringInternal.implSizeFromCapacity(sizeAfter), op);
  final BLResult r = StringInternal.initDynamic(newO, implSize, sizeAfter);
  if (r != BLResultCode.kSuccess) return r;

  final Uint8List dst = StringInternal.getImpl(newO).data;
  StringInternal._memcpy(dst, index, formatted, 0, outputSize);
  dst[index + outputSize] = 0;
  StringInternal._memcpy(dst, 0, uData, 0, index);
  return StringInternal.replaceInstance(self, newO.d);
}

// bl::String - API - Data Manipulation - Insert
// =============================================

/// `bl_string_insert_char()`.
BLResult blStringInsertChar(BLStringCore self, int index, int c, int n) {
  assert(self.d.isString);

  final BLArrayDataOut out = BLArrayDataOut();
  final BLResult r = blStringInsertOp(self, index, n, out);
  if (r != BLResultCode.kSuccess) return r;

  StringInternal.getData(self).fillRange(out.index, out.index + n, c & 0xFF);
  return BLResultCode.kSuccess;
}

/// `bl_string_insert_data()`.
BLResult blStringInsertData(
    BLStringCore self, int index, Uint8List str, int strOffset, int n) {
  assert(self.d.isString);

  if (n == blSizeMax) n = _strlen(str, strOffset);
  return StringInternal.insertAndCopy(self, index, str, strOffset, n);
}

/// `bl_string_insert_string()`.
BLResult blStringInsertString(
    BLStringCore self, int index, BLStringCore other) {
  assert(self.d.isString);
  assert(other.d.isString);

  if (!identical(self, other) && !identical(self.d, other.d)) {
    return StringInternal.insertAndCopy(self, index,
        StringInternal.getData(other), 0, StringInternal.getSize(other));
  } else {
    final BLStringCore copy = BLStringCore()..d.copyFrom(other.d);
    return StringInternal.insertAndCopy(self, index,
        StringInternal.getData(copy), 0, StringInternal.getSize(copy));
  }
}

// bl::String - API - Data Manipulation - Remove
// =============================================

/// `bl_string_remove_index()`.
BLResult blStringRemoveIndex(BLStringCore self, int index) {
  assert(self.d.isString);
  return blStringRemoveRange(self, index, index + 1);
}

/// `bl_string_remove_range()`.
BLResult blStringRemoveRange(BLStringCore self, int rStart, int rEnd) {
  assert(self.d.isString);

  final int size = StringInternal.getSize(self);
  final int end = rEnd < size ? rEnd : size;
  final int index = rStart < end ? rStart : end;

  final int n = end - index;
  final int sizeAfter = size - n;

  if (n == 0) return BLResultCode.kSuccess;

  if (self.d.sso) {
    final Uint8List data = self.d.u8;
    // copy_small() is a forward byte copy.
    for (int i = 0; i < size - end; i++) {
      data[index + i] = data[index + n + i];
    }
    data.fillRange(sizeAfter, BLString.kSSOCapacity, 0);
    StringInternal.setSsoSize(self, sizeAfter);
    return BLResultCode.kSuccess;
  }

  final BLStringImpl selfImpl = StringInternal.getImpl(self);
  if (StringInternal.isImplMutable(selfImpl)) {
    // Copy one more byte that acts as a NULL terminator.
    final Uint8List data = selfImpl.data;
    data.setRange(index, index + (size - end + 1), data, index + n);
    selfImpl.size = sizeAfter;
    return BLResultCode.kSuccess;
  }

  final BLStringCore tmp = BLStringCore()..d.copyFrom(self.d);
  final BLResult r = StringInternal.initString(self, sizeAfter, sizeAfter);
  if (r != BLResultCode.kSuccess) return r;

  final Uint8List dst = StringInternal.getData(self);
  final Uint8List src = StringInternal.getData(tmp);
  StringInternal._memcpy(dst, 0, src, 0, index);
  StringInternal._memcpy(dst, index, src, end, size - end);
  return StringInternal.releaseInstance(tmp);
}

// bl::String - API - Equality / Comparison
// ========================================

/// `bl_string_equals()`.
bool blStringEquals(BLStringCore a, BLStringCore b) {
  assert(a.d.isString);
  assert(b.d.isString);

  final int aSize = StringInternal.getSize(a);
  final int bSize = StringInternal.getSize(b);
  if (aSize != bSize) return false;

  final Uint8List aData = StringInternal.getData(a);
  final Uint8List bData = StringInternal.getData(b);
  for (int i = 0; i < aSize; i++) {
    if (aData[i] != bData[i]) return false;
  }
  return true;
}

/// `bl_string_equals_data()`.
bool blStringEqualsData(
    BLStringCore self, Uint8List str, int strOffset, int n) {
  assert(self.d.isString);

  final Uint8List aData = StringInternal.getData(self);
  final int size = StringInternal.getSize(self);

  if (n == blSizeMax) {
    // Null terminated, we don't know the size of `str`.
    int i;
    for (i = 0; i < size; i++) {
      final int b = _cstrAt(str, strOffset + i);
      if (aData[i] != b || b == 0) return false;
    }
    return _cstrAt(str, strOffset + i) == 0;
  } else {
    if (size != n) return false;
    for (int i = 0; i < size; i++) {
      if (aData[i] != str[strOffset + i]) return false;
    }
    return true;
  }
}

int _memcmp(Uint8List a, int aOffset, Uint8List b, int bOffset, int n) {
  for (int i = 0; i < n; i++) {
    final int c = a[aOffset + i] - b[bOffset + i];
    if (c != 0) return c;
  }
  return 0;
}

/// `bl_string_compare()` (the sign is significant; the magnitude is the
/// difference of the first different bytes like a typical `memcmp()`).
int blStringCompare(BLStringCore a, BLStringCore b) {
  assert(a.d.isString);
  assert(b.d.isString);

  final int aSize = StringInternal.getSize(a);
  final int bSize = StringInternal.getSize(b);
  final int minSize = aSize < bSize ? aSize : bSize;

  final int c = _memcmp(
      StringInternal.getData(a), 0, StringInternal.getData(b), 0, minSize);
  if (c != 0) return c;

  return aSize < bSize ? -1 : (aSize > bSize ? 1 : 0);
}

/// `bl_string_compare_data()`.
int blStringCompareData(
    BLStringCore self, Uint8List str, int strOffset, int n) {
  assert(self.d.isString);

  final Uint8List aData = StringInternal.getData(self);
  final int aSize = StringInternal.getSize(self);

  if (n == blSizeMax) {
    // Null terminated: We don't know the size of `str`, thus we cannot use strcmp() as BLString content can be
    // arbitrary, so strcmp() won't work if the string holds zeros (aka null terminators).
    int i;
    for (i = 0; i < aSize; i++) {
      final int a = aData[i];
      final int b = _cstrAt(str, strOffset + i);
      int c = a - b;

      // If we found a null terminator in 'b' it means that so far the strings were equal, but now we are at the end
      // of 'b', however, there is still some content in 'a'. This would mean that `a > b` like "abc?" > "abc".
      if (b == 0) c = 1;

      if (c != 0) return c;
    }

    // We are at the end of 'a'. If this is also the end of 'b' then these strings are equal and we return zero. If
    // 'b' doesn't point to a null terminator then `a < b`.
    return -(_cstrAt(str, strOffset + i) != 0 ? 1 : 0);
  } else {
    final int bSize = n;
    final int minSize = aSize < bSize ? aSize : bSize;

    final int c = _memcmp(aData, 0, str, strOffset, minSize);
    if (c != 0) return c;

    return aSize < bSize ? -1 : (aSize > bSize ? 1 : 0);
  }
}

// bl::String - Runtime Registration
// =================================

/// `bl_string_rt_init()`.
void blStringRtInit(BLRuntimeContext rt) {
  StringInternal.initSso(
      BLStringCore.view(blObjectDefaultsRaw[BLObjectType.kString].d));
}

// BLString - C++ API
// ==================

Uint8List _utf8(String s) => utf8.encode(s);

/// `BLString` - byte string with small string optimization.
///
/// Methods taking text accept a Dart `String` (encoded as UTF-8) or a
/// [BLStringView] / `Uint8List`, the C++ overloads with `char` take the
/// byte value as an `int` (`appendChar`, `assignChar`, ...).
class BLString extends BLStringCore {
  /// `kSSOCapacity` (little endian: `kStaticDataSize + 2`).
  static const int kSSOCapacity = BLObjectDetail.kStaticDataSize + 2;

  /// `kSSOEmptySignature`.
  static final int kSSOEmptySignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kString) |
          BLObjectInfo.packAbcp(kSSOCapacity);

  /// `BLString()` - empty string.
  BLString() {
    d.initStatic(BLObjectInfo(kSSOEmptySignature));
  }

  /// A view of the given detail (e.g. an item of `BLArray<BLString>` or the
  /// content of a `BLVar`).
  BLString.view(super.d) : super.view();

  /// `BLString(const char* str)` - from a Dart string (UTF-8).
  BLString.fromString(String str) {
    final Uint8List b = _utf8(str);
    blStringInitWithData(this, b, 0, b.length);
  }

  /// `BLString(BLStringView view)`.
  BLString.fromBytes(Uint8List str, [int offset = 0, int? size]) {
    blStringInitWithData(this, str, offset, size ?? (str.length - offset));
  }

  /// `BLString(const BLString& other)` - weak copy.
  BLString.copy(BLString other) {
    blStringInitWeak(this, other);
  }

  /// `BLString(BLString&& other)` - move.
  BLString.move(BLString other) {
    d.copyFrom(other.d);
    other.d.initStatic(BLObjectInfo(kSSOEmptySignature));
  }

  BLStringImpl get impl => d.impl! as BLStringImpl;

  /// `explicit operator bool()`.
  bool get isNotEmpty => !isEmpty;

  /// `operator[]` / `at()` - byte at [index] (`index == size` gives the
  /// null terminator).
  int operator [](int index) => at(index);

  int at(int index) {
    assert(index >= 0 && index <= size);
    return data[index];
  }

  BLResult reset() => blStringReset(this);

  void swap(BLString other) => d.swap(other.d);

  bool get isEmpty => size == 0;

  int get size => d.sso
      ? (d.infoBits ^ kSSOEmptySignature) >> BLObjectInfoShift.kA
      : impl.size;

  int get capacity => d.sso ? kSSOCapacity : impl.capacity;

  /// `data()` - bytes; the string starts at index 0.
  Uint8List get data => d.sso ? d.u8 : impl.data;

  /// `view()`.
  BLStringView view() => BLStringView(data, 0, size);

  BLResult clear() => blStringClear(this);

  BLResult shrink() => blStringShrink(this);

  BLResult reserve(int n) => blStringReserve(this, n);

  BLResult resize(int n, [int fill = 0]) => blStringResize(this, n, fill);

  BLResult makeMutable(BLArrayDataOut dataOut) =>
      blStringMakeMutable(this, dataOut);

  BLResult modifyOp(int op, int n, BLArrayDataOut dataOut) =>
      blStringModifyOp(this, op, n, dataOut);

  BLResult insertOp(int index, int n, BLArrayDataOut dataOut) =>
      blStringInsertOp(this, index, n, dataOut);

  static (Uint8List, int, int) _text(Object str) {
    if (str is String) {
      final Uint8List b = _utf8(str);
      return (b, 0, b.length);
    }
    if (str is BLStringView) return (str.data, str.offset, str.size);
    if (str is BLString) return (str.data, 0, str.size);
    final Uint8List b = str as Uint8List;
    return (b, 0, blSizeMax);
  }

  /// `assign(char c, size_t n = 1)`.
  BLResult assignChar(int c, [int n = 1]) =>
      blStringApplyOpChar(this, BLModifyOp.kAssignFit, c, n);

  /// `assign(BLString&&)`.
  BLResult assignMove(BLString other) => blStringAssignMove(this, other);

  /// `assign(const BLString&)` (weak) or `assign(str)` for text.
  BLResult assign(Object other) {
    if (other is BLString) return blStringAssignWeak(this, other);
    final (Uint8List b, int o, int n) = _text(other);
    return blStringAssignData(this, b, o, n);
  }

  BLResult assignDeep(BLString other) => blStringAssignDeep(this, other);

  /// `assign_format(fmt, args...)`.
  BLResult assignFormat(String fmt, [List<Object?> args = const <Object?>[]]) =>
      blStringApplyOpFormat(this, BLModifyOp.kAssignFit, fmt, args);

  BLResult truncate(int n) =>
      n < size ? blStringResize(this, n, 0) : BLResultCode.kSuccess;

  /// `append(char c, size_t n = 1)`.
  BLResult appendChar(int c, [int n = 1]) =>
      blStringApplyOpChar(this, BLModifyOp.kAppendGrow, c, n);

  /// `append(const BLString&)` or `append(str)`.
  BLResult append(Object other) {
    if (other is BLString) {
      return blStringApplyOpString(this, BLModifyOp.kAppendGrow, other);
    }
    final (Uint8List b, int o, int n) = _text(other);
    return blStringApplyOpData(this, BLModifyOp.kAppendGrow, b, o, n);
  }

  /// `append_format(fmt, args...)`.
  BLResult appendFormat(String fmt, [List<Object?> args = const <Object?>[]]) =>
      blStringApplyOpFormat(this, BLModifyOp.kAppendGrow, fmt, args);

  BLResult prependChar(int c, [int n = 1]) => blStringInsertChar(this, 0, c, n);

  BLResult prepend(Object other) => insert(0, other);

  BLResult insertChar(int index, int c, [int n = 1]) =>
      blStringInsertChar(this, index, c, n);

  /// `insert(index, const BLString&)` or `insert(index, str)`.
  BLResult insert(int index, Object other) {
    if (other is BLString) return blStringInsertString(this, index, other);
    final (Uint8List b, int o, int n) = _text(other);
    return blStringInsertData(this, index, b, o, n);
  }

  BLResult remove(int index) => blStringRemoveIndex(this, index);

  BLResult removeRange(BLRange range) =>
      blStringRemoveRange(this, range.start, range.end);

  /// `equals(const BLString&)` or `equals(str)`.
  bool equals(Object other) {
    if (other is BLString) return blStringEquals(this, other);
    final (Uint8List b, int o, int n) = _text(other);
    return blStringEqualsData(this, b, o, n);
  }

  /// `equals(const char* str, size_t n)` with an explicit size.
  bool equalsData(Uint8List str, int n) => blStringEqualsData(this, str, 0, n);

  /// `compare(const BLString&)` or `compare(str)`.
  int compare(Object other) {
    if (other is BLString) return blStringCompare(this, other);
    final (Uint8List b, int o, int n) = _text(other);
    return blStringCompareData(this, b, o, n);
  }

  /// `compare(const char* str, size_t n)` with an explicit size.
  int compareData(Uint8List str, int n) => blStringCompareData(this, str, 0, n);

  /// `index_of(c, from_index)`; [blSizeMax] when not found.
  int indexOf(int c, [int fromIndex = 0]) {
    final int iEnd = size;
    final Uint8List p = data;
    for (int i = fromIndex; i < iEnd; i++) {
      if (p[i] == c) return i;
    }
    return blSizeMax;
  }

  /// `last_index_of(c)` / `last_index_of(c, from_index)`; [blSizeMax] when
  /// not found.
  int lastIndexOf(int c, [int? fromIndex]) {
    int i = size - 1;
    final Uint8List p = data;
    if (i < 0) return blSizeMax;
    if (fromIndex != null && fromIndex >= 0 && fromIndex < i) i = fromIndex;
    while (i >= 0 && p[i] != c) {
      i--;
    }
    return i < 0 ? blSizeMax : i;
  }

  /// The content decoded as UTF-8 (malformed sequences are replaced).
  @override
  String toString() =>
      utf8.decode(Uint8List.sublistView(data, 0, size), allowMalformed: true);
}

// printf subset
// =============

/// Formats [args] with the printf format [fmt] (subset, see the file
/// comment). Returns `null` for an invalid format (`vsnprintf()` < 0).
Uint8List? blStringFormat(String fmt, List<Object?> args) {
  final StringBuffer out = StringBuffer();
  int argIndex = 0;
  int i = 0;

  Object? nextArg() => argIndex < args.length ? args[argIndex++] : null;

  while (i < fmt.length) {
    final String ch = fmt[i++];
    if (ch != '%') {
      out.write(ch);
      continue;
    }
    if (i >= fmt.length) return null;

    // Flags.
    bool left = false, plus = false, space = false, alt = false, zero = false;
    for (; i < fmt.length; i++) {
      final String f = fmt[i];
      if (f == '-') {
        left = true;
      } else if (f == '+') {
        plus = true;
      } else if (f == ' ') {
        space = true;
      } else if (f == '#') {
        alt = true;
      } else if (f == '0') {
        zero = true;
      } else {
        break;
      }
    }

    // Width.
    int width = 0;
    if (i < fmt.length && fmt[i] == '*') {
      width = (nextArg() as int?) ?? 0;
      if (width < 0) {
        left = true;
        width = -width;
      }
      i++;
    } else {
      while (i < fmt.length && _isDigit(fmt.codeUnitAt(i))) {
        width = width * 10 + fmt.codeUnitAt(i) - 48;
        i++;
      }
    }

    // Precision.
    int precision = -1;
    if (i < fmt.length && fmt[i] == '.') {
      i++;
      precision = 0;
      if (i < fmt.length && fmt[i] == '*') {
        precision = (nextArg() as int?) ?? 0;
        i++;
      } else {
        while (i < fmt.length && _isDigit(fmt.codeUnitAt(i))) {
          precision = precision * 10 + fmt.codeUnitAt(i) - 48;
          i++;
        }
      }
    }

    // Length modifiers (ignored).
    while (i < fmt.length && 'hlzjtL'.contains(fmt[i])) {
      i++;
    }
    if (i >= fmt.length) return null;

    final String conv = fmt[i++];
    String body;
    String sign = '';
    String prefix = '';
    bool numeric = false;

    switch (conv) {
      case '%':
        out.write('%');
        continue;
      case 'd':
      case 'i':
        final int v = (nextArg() as int?) ?? 0;
        numeric = true;
        body = v.abs().toString();
        if (v < 0) {
          sign = '-';
          body = v == (1 << 63) ? '9223372036854775808' : (-v).toString();
        } else if (plus) {
          sign = '+';
        } else if (space) {
          sign = ' ';
        }
        if (precision >= 0) {
          if (precision == 0 && v == 0) body = '';
          body = body.padLeft(precision, '0');
        }
      case 'u':
      case 'x':
      case 'X':
      case 'o':
        int v = (nextArg() as int?) ?? 0;
        numeric = true;
        final int radix = conv == 'u' ? 10 : (conv == 'o' ? 8 : 16);
        if (v < 0) {
          // 64-bit unsigned.
          body = _u64ToRadix(v, radix);
        } else {
          body = v.toRadixString(radix);
        }
        if (conv == 'X') body = body.toUpperCase();
        if (precision >= 0) {
          if (precision == 0 && v == 0) body = '';
          body = body.padLeft(precision, '0');
        }
        if (alt && v != 0) {
          if (conv == 'x') prefix = '0x';
          if (conv == 'X') prefix = '0X';
          if (conv == 'o' && !body.startsWith('0')) body = '0$body';
        }
        v = 0;
      case 'c':
        final Object? a = nextArg();
        body = String.fromCharCode(((a as int?) ?? 0) & 0xFF);
      case 's':
        final Object? a = nextArg();
        body = a == null ? '(null)' : a.toString();
        if (precision >= 0 && precision < body.length) {
          body = body.substring(0, precision);
        }
      case 'f':
      case 'F':
      case 'e':
      case 'E':
      case 'g':
      case 'G':
        final double v = ((nextArg() as num?) ?? 0).toDouble();
        numeric = true;
        final int p = precision < 0 ? 6 : precision;
        if (v.isNaN) {
          body = 'nan';
        } else if (v.isInfinite) {
          body = 'inf';
        } else if (conv == 'f' || conv == 'F') {
          body = v.abs().toStringAsFixed(p);
        } else if (conv == 'e' || conv == 'E') {
          body = _cExp(v.abs().toStringAsExponential(p));
        } else {
          body = _cG(v.abs(), p == 0 ? 1 : p, alt);
        }
        if (conv == 'F' || conv == 'E' || conv == 'G') {
          body = body.toUpperCase();
        }
        if (v < 0 || (v == 0 && v.isNegative)) {
          sign = '-';
        } else if (plus) {
          sign = '+';
        } else if (space) {
          sign = ' ';
        }
        if (!v.isFinite) zero = false;
      default:
        return null;
    }

    final int len = sign.length + prefix.length + body.length;
    if (len >= width) {
      out
        ..write(sign)
        ..write(prefix)
        ..write(body);
    } else if (left) {
      out
        ..write(sign)
        ..write(prefix)
        ..write(body)
        ..write(' ' * (width - len));
    } else if (zero && numeric && (precision < 0 || 'fFeEgG'.contains(conv))) {
      out
        ..write(sign)
        ..write(prefix)
        ..write('0' * (width - len))
        ..write(body);
    } else {
      out
        ..write(' ' * (width - len))
        ..write(sign)
        ..write(prefix)
        ..write(body);
    }
  }

  return _utf8(out.toString());
}

bool _isDigit(int c) => c >= 48 && c <= 57;

String _u64ToRadix(int v, int radix) {
  // Unsigned conversion of a negative (>= 2^63) Dart int.
  final BigInt b = BigInt.from(v).toUnsigned(64);
  return b.toRadixString(radix);
}

/// Converts Dart's exponential notation (`1.5e+2`) to C's (`1.5e+02`).
String _cExp(String s) {
  final int e = s.indexOf('e');
  if (e < 0) return s;
  final String mant = s.substring(0, e);
  String exp = s.substring(e + 1);
  String expSign = '+';
  if (exp.startsWith('+') || exp.startsWith('-')) {
    expSign = exp[0];
    exp = exp.substring(1);
  }
  if (exp.length < 2) exp = exp.padLeft(2, '0');
  return '${mant}e$expSign$exp';
}

/// C's `%g`.
String _cG(double v, int p, bool alt) {
  if (v == 0) {
    return alt ? '0.${'0' * (p - 1)}' : '0';
  }
  final String es = v.toStringAsExponential(p - 1);
  final int x = int.parse(es.substring(es.indexOf('e') + 1));
  String r;
  if (x < -4 || x >= p) {
    r = es;
    if (!alt) {
      final int e = r.indexOf('e');
      String mant = r.substring(0, e);
      if (mant.contains('.')) {
        mant = mant.replaceFirst(RegExp(r'0+$'), '');
        if (mant.endsWith('.')) mant = mant.substring(0, mant.length - 1);
      }
      r = mant + r.substring(e);
    }
    return _cExp(r);
  }
  r = v.toStringAsFixed(p - 1 - x);
  if (!alt && r.contains('.')) {
    r = r.replaceFirst(RegExp(r'0+$'), '');
    if (r.endsWith('.')) r = r.substring(0, r.length - 1);
  }
  return r;
}
