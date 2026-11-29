// Port of blend2d/core/array.h, array_p.h and array.cpp (BLArray).
//
// Storage
// -------
//
// - Arrays of scalars and structs keep their items as bytes: in SSO mode in
//   the first 12 bytes of the detail ([BLObjectDetail.u8]), otherwise in
//   [BLArrayImpl.data] (a `Uint8List` holding `capacity * item_size` bytes,
//   possibly user provided external data). Typed access goes through a
//   `ByteData` (little endian, as upstream on LE hosts).
// - Arrays of objects (`BL_OBJECT_TYPE_ARRAY_OBJECT`) keep one
//   [BLObjectDetail] per item in [BLArrayImpl.objects] (created on first
//   use of a slot). Their SSO capacity is 0 (`12 / sizeof(BLObjectCore)`),
//   so they are dynamic whenever they hold items, like upstream.
//
// Pointers: upstream functions return `void** data_out` pointing into the
// array's (new) storage; the port returns the item index of that position
// in [BLArrayDataOut.index] - the storage is then obtained from the array
// with [blArrayGetData] (or the typed accessors). Functions taking a source
// pointer take the source storage (`Uint8List` for scalar/struct arrays or
// `List<BLObjectDetail?>` for object arrays) plus an item index; overlap
// between the source and the array is detected when the source is the
// array's own storage (the only case upstream handles specially).
//
// Sizes follow the 64-bit size model (`sizeof(BLArrayImpl) == 24`,
// `sizeof(BLObjectCore) == 16`), so capacities are the same as upstream's
// 64-bit builds on every host.

import 'dart:typed_data';

import '../support/intops.dart';
import 'api.dart';
import 'object.dart';
import 'result.dart';
import 'runtime.dart';
import 'var.dart' show blVarEqualsDetail;

/// `BLArrayImpl` - array container impl.
final class BLArrayImpl extends BLObjectImpl {
  /// Item bytes of scalar/struct arrays (`data` upstream).
  Uint8List data = _emptyBytes;

  /// `ByteData` view of [data].
  ByteData bd = _emptyBytes.buffer.asByteData();

  /// Items of object arrays (`data` upstream, as `BLObjectCore[]`).
  List<BLObjectDetail?> objects = _emptyObjects;

  /// Array size [in items].
  int size = 0;

  /// Array capacity [in items].
  int capacity = 0;

  /// External data passed to the destroy callback.
  Object? externalData;

  @override
  BLResult freeImpl() => ArrayInternal.freeImpl(this);
}

final Uint8List _emptyBytes = Uint8List(0);
final List<BLObjectDetail?> _emptyObjects =
    List<BLObjectDetail?>.filled(0, null, growable: false);

/// Output of [blArrayModifyOp], [blArrayInsertOp] and [blArrayMakeMutable]:
/// the item index where the caller writes (upstream `void** data_out`).
final class BLArrayDataOut {
  int index = 0;
}

/// `BLArrayCore` - array container [C API].
class BLArrayCore extends BLObjectCore {
  BLArrayCore();

  BLArrayCore.view(super.d) : super.view();
}

/// `bl::ArrayInternal`.
abstract final class ArrayInternal {
  /// `sizeof(BLArrayImpl)` in the 64-bit size model.
  static const int kImplSize = 24;

  /// `sizeof(BLObjectCore)`.
  static const int kObjectSize = 16;

  static int _itemSizeGen(int implType) {
    switch (implType) {
      case BLObjectType.kArrayObject:
        return kObjectSize;
      case BLObjectType.kArrayInt8:
      case BLObjectType.kArrayUInt8:
        return 1;
      case BLObjectType.kArrayInt16:
      case BLObjectType.kArrayUInt16:
        return 2;
      case BLObjectType.kArrayInt32:
      case BLObjectType.kArrayUInt32:
        return 4;
      case BLObjectType.kArrayInt64:
      case BLObjectType.kArrayUInt64:
        return 8;
      case BLObjectType.kArrayFloat32:
        return 4;
      case BLObjectType.kArrayFloat64:
        return 8;
      case BLObjectType.kArrayStruct1:
        return 1;
      case BLObjectType.kArrayStruct2:
        return 2;
      case BLObjectType.kArrayStruct3:
        return 3;
      case BLObjectType.kArrayStruct4:
        return 4;
      case BLObjectType.kArrayStruct6:
        return 6;
      case BLObjectType.kArrayStruct8:
        return 8;
      case BLObjectType.kArrayStruct10:
        return 10;
      case BLObjectType.kArrayStruct12:
        return 12;
      case BLObjectType.kArrayStruct16:
        return 16;
      case BLObjectType.kArrayStruct20:
        return 20;
      case BLObjectType.kArrayStruct24:
        return 24;
      case BLObjectType.kArrayStruct32:
        return 32;
      default:
        return 0;
    }
  }

  /// `item_size_table`.
  static final Uint8List itemSizeTable = Uint8List.fromList(
      List<int>.generate(BLObjectType.kMaxValue + 1, _itemSizeGen));

  /// `sso_capacity_table`.
  static final Uint8List ssoCapacityTable = Uint8List.fromList(
      List<int>.generate(BLObjectType.kMaxValue + 1, (int t) {
    final int s = _itemSizeGen(t);
    return s == 0 ? 0 : BLObjectDetail.kStaticDataSize ~/ s;
  }));

  /// `maximum_capacity_table`.
  static final List<int> maximumCapacityTable =
      List<int>.generate(BLObjectType.kMaxValue + 1, (int t) {
    final int s = _itemSizeGen(t);
    return s == 0 ? 0 : (blObjectImplMaxSize - kImplSize) ~/ s;
  }, growable: false);

  static bool isArrayTypeValid(int arrayType) =>
      arrayType >= BLObjectType.kMinArray &&
      arrayType <= BLObjectType.kMaxArray;

  static bool isArrayTypeObjectBased(int arrayType) =>
      arrayType == BLObjectType.kArrayObject;

  static int itemSizeFromArrayType(int arrayType) => itemSizeTable[arrayType];

  static int capacityFromImplSize(int implSize, int itemSize) =>
      (implSize - kImplSize) ~/ itemSize;

  static int implSizeFromCapacity(int capacity, int itemSize) =>
      kImplSize + capacity * itemSize;

  static int expandImplSize(int implSize) => blObjectExpandImplSize(implSize);

  static int expandImplSizeWithModifyOp(int implSize, int modifyOp) =>
      blObjectExpandImplSizeWithModifyOp(implSize, modifyOp);

  // Common Functionality (Impl & Instance)
  // --------------------------------------

  static BLArrayImpl getImpl(BLArrayCore self) => self.d.impl! as BLArrayImpl;

  static bool isImplMutable(BLArrayImpl impl) =>
      ObjectInternal.isImplMutable(impl);

  static BLResult freeImpl(BLArrayImpl impl) {
    if (ObjectInternal.isImplExternal(impl)) {
      ObjectInternal.callExternalDestroyFunc(impl, impl.externalData);
    }
    return ObjectInternal.freeImpl(impl);
  }

  static BLResult releaseImplForce(BLArrayImpl impl) =>
      ObjectInternal.derefImplAndTestForce(impl)
          ? freeImpl(impl)
          : BLResultCode.kSuccess;

  static bool isInstanceMutable(BLArrayCore self) =>
      ObjectInternal.isInstanceMutable(self);

  static bool isInstanceDynamicAndMutable(BLArrayCore self) =>
      ObjectInternal.isInstanceDynamicAndMutable(self);

  static BLResult retainInstance(BLArrayCore self, [int n = 1]) =>
      ObjectInternal.retainInstance(self, n);

  static BLResult releaseInstance(BLArrayCore self) => self.d.isRefCountedObject
      ? releaseImplForce(getImpl(self))
      : BLResultCode.kSuccess;

  static BLResult replaceInstance(BLArrayCore self, BLObjectDetail other) {
    final BLObjectImpl? impl = self.d.impl;
    final BLObjectInfo info = self.d.info;

    self.d.copyFrom(other);
    return info.isRefCountedObject
        ? releaseImplForce(impl! as BLArrayImpl)
        : BLResultCode.kSuccess;
  }

  // Accessors
  // ---------

  /// `get_data()` - the item storage (`Uint8List` or `List<BLObjectDetail?>`).
  static Object getData(BLArrayCore self) {
    if (self.d.sso) {
      return isArrayTypeObjectBased(self.d.rawType) ? _emptyObjects : self.d.u8;
    }
    final BLArrayImpl impl = getImpl(self);
    return isArrayTypeObjectBased(self.d.rawType) ? impl.objects : impl.data;
  }

  /// Item bytes of a scalar/struct array.
  static Uint8List getBytes(BLArrayCore self) =>
      self.d.sso ? self.d.u8 : getImpl(self).data;

  /// `ByteData` of the item bytes of a scalar/struct array.
  static ByteData getByteData(BLArrayCore self) =>
      self.d.sso ? self.d.bd : getImpl(self).bd;

  /// Items of an object array.
  static List<BLObjectDetail?> getObjects(BLArrayCore self) =>
      self.d.sso ? _emptyObjects : getImpl(self).objects;

  static int getSize(BLArrayCore self) =>
      self.d.sso ? self.d.aField : getImpl(self).size;

  static int getCapacity(BLArrayCore self) =>
      self.d.sso ? self.d.bField : getImpl(self).capacity;

  static void setSize(BLArrayCore self, int newSize) {
    assert(newSize <= getCapacity(self));
    if (self.d.sso) {
      self.d.info = self.d.info
          .withField(BLObjectInfoShift.kA, BLObjectInfoBits.kAMask, newSize);
    } else {
      getImpl(self).size = newSize;
    }
  }

  static void _setSsoSize(BLObjectDetail d, int newSize) {
    d.info = d.info
        .withField(BLObjectInfoShift.kA, BLObjectInfoBits.kAMask, newSize);
  }

  // Low-Level Operations
  // --------------------
  //
  // All indexes and counts are in items.

  static void _retainDetail(BLObjectDetail d, int n) {
    if (d.isRefCountedObject) ObjectInternal.retainImplForce(d.impl!, n);
  }

  static void _releaseDetail(BLObjectDetail d) {
    final BLObjectInfo info = d.info;
    if (info.isDynamicObject && ObjectInternal.derefImplAndTestMaybe(d.impl!)) {
      blObjectDestroyUnknownImpl(d.impl!, info);
    }
  }

  static BLObjectDetail _slot(List<BLObjectDetail?> list, int i) =>
      list[i] ??= BLObjectDetail();

  /// `init_content_objects()`.
  static void initContentObjects(List<BLObjectDetail?> dst, int dstIndex,
      List<BLObjectDetail?> src, int srcIndex, int n) {
    for (int i = 0; i < n; i++) {
      final BLObjectDetail s = src[srcIndex + i]!;
      final BLObjectDetail d = _slot(dst, dstIndex + i);
      d.copyFrom(s);
      _retainDetail(d, 1);
    }
  }

  /// `init_content_by_type()`.
  static void initContentByType(Object dst, int dstIndex, Object src,
      int srcIndex, int n, int arrayType) {
    if (isArrayTypeObjectBased(arrayType)) {
      initContentObjects(dst as List<BLObjectDetail?>, dstIndex,
          src as List<BLObjectDetail?>, srcIndex, n);
    } else {
      final int itemSize = itemSizeTable[arrayType];
      _memcpy(dst as Uint8List, dstIndex * itemSize, src as Uint8List,
          srcIndex * itemSize, n * itemSize);
    }
  }

  /// `assign_content_objects()`.
  static void assignContentObjects(List<BLObjectDetail?> dst, int dstIndex,
      List<BLObjectDetail?> src, int srcIndex, int n) {
    for (int i = 0; i < n; i++) {
      final BLObjectDetail s = src[srcIndex + i]!;
      final BLObjectDetail d = _slot(dst, dstIndex + i);
      // bl_object_private_assign_weak_unknown(dst, src).
      _retainDetail(s, 1);
      _releaseDetail(d);
      d.copyFrom(s);
    }
  }

  /// `assign_content_by_type()`.
  static void assignContentByType(Object dst, int dstIndex, Object src,
      int srcIndex, int n, int arrayType) {
    if (isArrayTypeObjectBased(arrayType)) {
      assignContentObjects(dst as List<BLObjectDetail?>, dstIndex,
          src as List<BLObjectDetail?>, srcIndex, n);
    } else {
      final int itemSize = itemSizeTable[arrayType];
      _memcpy(dst as Uint8List, dstIndex * itemSize, src as Uint8List,
          srcIndex * itemSize, n * itemSize);
    }
  }

  /// `release_content_objects()`.
  static void releaseContentObjects(
      List<BLObjectDetail?> data, int index, int n) {
    for (int i = 0; i < n; i++) {
      _releaseDetail(data[index + i]!);
    }
  }

  /// `release_content_by_type()`.
  static void releaseContentByType(
      Object data, int index, int n, int arrayType) {
    if (isArrayTypeObjectBased(arrayType)) {
      releaseContentObjects(data as List<BLObjectDetail?>, index, n);
    }
  }

  /// `fill_content_objects()` - [src] is the item to replicate.
  static void fillContentObjects(
      List<BLObjectDetail?> dst, int dstIndex, int n, BLObjectDetail src) {
    // NOTE: This is the best we can do. We can increase the reference count of
    // each item and then just copy the content of BLObjectDetail.
    _retainDetail(src, n);
    for (int i = 0; i < n; i++) {
      _slot(dst, dstIndex + i).copyFrom(src);
    }
  }

  /// `fill_content_simple()` - [src] holds one item at [srcOffset].
  static void fillContentSimple(Uint8List dst, int dstOffset, int n,
      Uint8List src, int srcOffset, int itemSize) {
    for (int i = 0; i < n; i++) {
      _memcpy(dst, dstOffset, src, srcOffset, itemSize);
      dstOffset += itemSize;
    }
  }

  /// `equals_content()`.
  static bool equalsContent(Object a, Object b, int n, int arrayType) {
    if (isArrayTypeObjectBased(arrayType)) {
      final List<BLObjectDetail?> aObj = a as List<BLObjectDetail?>;
      final List<BLObjectDetail?> bObj = b as List<BLObjectDetail?>;
      for (int i = 0; i < n; i++) {
        if (!blVarEqualsDetail(aObj[i]!, bObj[i]!)) return false;
      }
      return true;
    } else {
      final int nBytes = n * itemSizeTable[arrayType];
      final Uint8List ab = a as Uint8List;
      final Uint8List bb = b as Uint8List;
      for (int i = 0; i < nBytes; i++) {
        if (ab[i] != bb[i]) return false;
      }
      return true;
    }
  }

  static void _memcpy(
      Uint8List dst, int dstOffset, Uint8List src, int srcOffset, int n) {
    if (n != 0) dst.setRange(dstOffset, dstOffset + n, src, srcOffset);
  }

  /// `memmove()` of items (bytes or object details).
  static void _memmoveItems(
      Object data, int dstIndex, int srcIndex, int n, int arrayType) {
    if (n == 0) return;
    if (isArrayTypeObjectBased(arrayType)) {
      final List<BLObjectDetail?> list = data as List<BLObjectDetail?>;
      // Move values, not slot objects, so details keep their identity per
      // slot (views of items stay attached to their position, like
      // pointers into upstream's storage).
      if (dstIndex < srcIndex) {
        for (int i = 0; i < n; i++) {
          _slot(list, dstIndex + i).copyFrom(_slot(list, srcIndex + i));
        }
      } else {
        for (int i = n - 1; i >= 0; i--) {
          _slot(list, dstIndex + i).copyFrom(_slot(list, srcIndex + i));
        }
      }
    } else {
      final int itemSize = itemSizeTable[arrayType];
      final Uint8List b = data as Uint8List;
      b.setRange(dstIndex * itemSize, (dstIndex + n) * itemSize, b,
          srcIndex * itemSize);
    }
  }

  /// `memcpy()` of items between two storages (moves the values).
  static void _memcpyItems(Object dst, int dstIndex, Object src, int srcIndex,
      int n, int arrayType) {
    if (n == 0) return;
    if (isArrayTypeObjectBased(arrayType)) {
      final List<BLObjectDetail?> d = dst as List<BLObjectDetail?>;
      final List<BLObjectDetail?> s = src as List<BLObjectDetail?>;
      for (int i = 0; i < n; i++) {
        _slot(d, dstIndex + i).copyFrom(s[srcIndex + i]!);
      }
    } else {
      final int itemSize = itemSizeTable[arrayType];
      _memcpy(dst as Uint8List, dstIndex * itemSize, src as Uint8List,
          srcIndex * itemSize, n * itemSize);
    }
  }

  // Alloc & Free Impl
  // -----------------

  static BLResult initStatic(BLArrayCore self, int arrayType, [int size = 0]) {
    self.d.copyFrom(blObjectDefaults[arrayType].d);
    // We know the size is default Impl is always zero, so make this faster than `BLObjectInfo::set_a_field()`.
    self.d.infoBits = self.d.infoBits | (size << BLObjectInfoShift.kA);
    return BLResultCode.kSuccess;
  }

  static BLResult initDynamic(
      BLArrayCore self, int arrayType, int size, int implSize) {
    final BLObjectInfo info = BLObjectInfo.fromTypeWithMarker(arrayType);
    final BLArrayImpl impl = BLArrayImpl();
    final int itemSize = itemSizeTable[arrayType];
    final int capacity = capacityFromImplSize(implSize, itemSize);

    // The storage is allocated first: upstream's `bl_object_alloc_impl()`
    // returns BL_ERROR_OUT_OF_MEMORY when malloc() fails, while a Dart
    // allocation that can't be satisfied throws (e.g. a corrupted image
    // header asking for gigabytes on a 32-bit host).
    try {
      if (isArrayTypeObjectBased(arrayType)) {
        impl.objects = List<BLObjectDetail?>.filled(capacity, null);
      } else {
        impl.data = Uint8List(capacity * itemSize);
        impl.bd = impl.data.buffer.asByteData();
      }
    } on OutOfMemoryError {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    final BLResult r = blObjectAllocImpl(self, info.bits, impl, implSize);
    if (r != BLResultCode.kSuccess) return r;

    impl.capacity = capacity;
    impl.size = size;
    return BLResultCode.kSuccess;
  }

  static BLResult initExternal(
      BLArrayCore self,
      int arrayType,
      Object externalData,
      int size,
      int capacity,
      int accessFlags,
      BLDestroyExternalDataFunc? destroyFunc,
      Object? userData) {
    const int implSize = kImplSize;
    final BLObjectInfo info = BLObjectInfo.fromTypeWithMarker(arrayType);

    final bool immutable = (accessFlags & BLDataAccessFlags.kWrite) == 0;
    final BLArrayImpl impl = BLArrayImpl();
    final BLResult r = blObjectAllocImplExternal(
        self, info.bits, impl, implSize, immutable, destroyFunc, userData);
    if (r != BLResultCode.kSuccess) return r;

    if (externalData is Uint8List) {
      impl.data = externalData;
      impl.bd = ByteData.sublistView(externalData);
    } else {
      impl.objects = externalData as List<BLObjectDetail?>;
    }
    impl.externalData = externalData;
    impl.size = size;
    impl.capacity = capacity;
    return BLResultCode.kSuccess;
  }

  /// `init_array()` - the data of [self] starts at item 0.
  static BLResult initArray(
      BLArrayCore self, int arrayType, int size, int capacity) {
    final int ssoCapacity = ssoCapacityTable[arrayType];
    if (capacity <= ssoCapacity) {
      initStatic(self, arrayType, size);
      return BLResultCode.kSuccess;
    } else {
      return initDynamic(self, arrayType, size,
          implSizeFromCapacity(capacity, itemSizeFromArrayType(arrayType)));
    }
  }

  static BLResult reallocToDynamic(
      BLArrayCore self, int arrayType, int implSize) {
    assert(self.d.rawType == arrayType);

    final int size = getSize(self);

    final BLArrayCore newO = BLArrayCore();
    final BLResult r = initDynamic(newO, arrayType, size, implSize);
    if (r != BLResultCode.kSuccess) return r;

    final Object dst = getData(newO);
    if (isInstanceDynamicAndMutable(self)) {
      final BLArrayImpl tmpImpl = getImpl(self);
      _memcpyItems(dst, 0, getData(self), 0, size, arrayType);
      tmpImpl.size = 0;
    } else {
      initContentByType(dst, 0, getData(self), 0, size, arrayType);
    }

    return replaceInstance(self, newO.d);
  }

  // Typed Operations
  // ----------------

  // Value kinds (item sizes, +0x10 for floats).
  static const int kKindU8 = 1;
  static const int kKindU16 = 2;
  static const int kKindU32 = 4;
  static const int kKindU64 = 8;
  static const int kKindF32 = 0x14;
  static const int kKindF64 = 0x18;

  static final Uint8List _scratch = Uint8List(8);
  static final ByteData _scratchBD = _scratch.buffer.asByteData();

  static void storeValue(ByteData bd, int offset, int kind, int iv, double dv) {
    switch (kind) {
      case kKindU8:
        bd.setUint8(offset, iv & 0xFF);
      case kKindU16:
        bd.setUint16(offset, iv & 0xFFFF, Endian.little);
      case kKindU32:
        bd.setUint32(offset, iv & 0xFFFFFFFF, Endian.little);
      case kKindU64:
        bd.setInt64(offset, iv, Endian.little);
      case kKindF32:
        bd.setFloat32(offset, dv, Endian.little);
      default:
        bd.setFloat64(offset, dv, Endian.little);
    }
  }

  static Uint8List _valueBytes(int kind, int iv, double dv) {
    storeValue(_scratchBD, 0, kind, iv, dv);
    return _scratch;
  }

  /// `append_value_t<T>()`.
  static BLResult appendValueT(BLArrayCore self, int kind, int iv, double dv) {
    assert(self.d.isArray);
    assert(itemSizeFromArrayType(self.d.rawType) == (kind & 0xF));
    final int itemSize = kind & 0xF;

    if (self.d.sso) {
      final int size = self.d.aField;
      final int capacity = self.d.bField;

      assert(size <= capacity);
      if (size == capacity) {
        return blArrayAppendItem(self, _valueBytes(kind, iv, dv));
      }

      _setSsoSize(self.d, size + 1);
      storeValue(self.d.bd, size * itemSize, kind, iv, dv);
      return BLResultCode.kSuccess;
    } else {
      final BLArrayImpl selfImpl = getImpl(self);

      final int size = selfImpl.size;
      final int capacity = selfImpl.capacity;

      // Not enough capacity or not mutable - bail to the generic implementation.
      if (size >= capacity || !isImplMutable(selfImpl)) {
        return blArrayAppendItem(self, _valueBytes(kind, iv, dv));
      }

      selfImpl.size = size + 1;
      storeValue(selfImpl.bd, size * itemSize, kind, iv, dv);
      return BLResultCode.kSuccess;
    }
  }

  /// `insert_value_t<T>()`.
  static BLResult insertValueT(
      BLArrayCore self, int index, int kind, int iv, double dv) {
    assert(self.d.isArray);
    final BLArrayDataOut out = BLArrayDataOut();
    final BLResult r = blArrayInsertOp(self, index, 1, out);
    if (r != BLResultCode.kSuccess) return r;

    storeValue(getByteData(self), out.index * (kind & 0xF), kind, iv, dv);
    return BLResultCode.kSuccess;
  }

  /// `replace_value_t<T>()`.
  static BLResult replaceValueT(
      BLArrayCore self, int index, int kind, int iv, double dv) {
    assert(self.d.isArray);
    final int itemSize = kind & 0xF;

    if (!self.d.sso) {
      final BLArrayImpl selfImpl = getImpl(self);
      final int size = selfImpl.size;

      if (index < 0 || index >= size) {
        return blMakeError(BLResultCode.kErrorInvalidValue);
      }

      // Not mutable - don't inline as this is an expensive case anyway.
      if (!isImplMutable(selfImpl)) {
        return blArrayReplaceItem(self, index, _valueBytes(kind, iv, dv));
      }

      storeValue(selfImpl.bd, index * itemSize, kind, iv, dv);
      return BLResultCode.kSuccess;
    } else {
      final int size = self.d.aField;
      if (index < 0 || index >= size) {
        return blMakeError(BLResultCode.kErrorInvalidValue);
      }

      storeValue(self.d.bd, index * itemSize, kind, iv, dv);
      return BLResultCode.kSuccess;
    }
  }
}

// bl::Array - API - Init & Destroy
// ================================

/// `bl_array_init()`.
BLResult blArrayInit(BLArrayCore self, int arrayType) {
  BLResult result = BLResultCode.kSuccess;
  if (!ArrayInternal.isArrayTypeValid(arrayType)) {
    arrayType = BLObjectType.kNull;
    result = blMakeError(BLResultCode.kErrorInvalidValue);
  }

  ArrayInternal.initStatic(self, arrayType);
  return result;
}

/// `bl_array_init_move()`.
BLResult blArrayInitMove(BLArrayCore self, BLArrayCore other) {
  assert(!identical(self, other));
  assert(other.d.isArray);

  self.d.copyFrom(other.d);
  return ArrayInternal.initStatic(other, other.d.rawType);
}

/// `bl_array_init_weak()`.
BLResult blArrayInitWeak(BLArrayCore self, BLArrayCore other) {
  assert(!identical(self, other));
  assert(other.d.isArray);

  self.d.copyFrom(other.d);
  return ArrayInternal.retainInstance(self);
}

/// `bl_array_destroy()`.
BLResult blArrayDestroy(BLArrayCore self) {
  assert(self.d.isArray);
  return ArrayInternal.releaseInstance(self);
}

// bl::Array - API - Reset
// =======================

/// `bl_array_reset()`.
BLResult blArrayReset(BLArrayCore self) {
  assert(self.d.isArray);
  final int arrayType = self.d.rawType;
  return ArrayInternal.replaceInstance(self, blObjectDefaults[arrayType].d);
}

// bl::Array - API - Accessors
// ===========================

/// `bl_array_get_size()`.
int blArrayGetSize(BLArrayCore self) {
  assert(self.d.isArray);
  return ArrayInternal.getSize(self);
}

/// `bl_array_get_capacity()`.
int blArrayGetCapacity(BLArrayCore self) {
  assert(self.d.isArray);
  return ArrayInternal.getCapacity(self);
}

/// `bl_array_get_item_size()`.
int blArrayGetItemSize(BLArrayCore self) {
  assert(self.d.isArray);
  return ArrayInternal.itemSizeFromArrayType(self.d.rawType);
}

/// `bl_array_get_data()` - `Uint8List` (scalar/struct arrays) or
/// `List<BLObjectDetail?>` (object arrays).
Object blArrayGetData(BLArrayCore self) {
  assert(self.d.isArray);
  return ArrayInternal.getData(self);
}

// bl::Array - API - Data Manipulation
// ===================================

/// `bl_array_clear()`.
BLResult blArrayClear(BLArrayCore self) {
  assert(self.d.isArray);

  if (self.d.sso) {
    final int size = self.d.aField;
    if (size != 0) {
      self.d.clearStaticData();
      ArrayInternal._setSsoSize(self.d, 0);
    }
    return BLResultCode.kSuccess;
  } else {
    final BLArrayImpl selfImpl = ArrayInternal.getImpl(self);
    final int arrayType = self.d.rawType;

    if (!ArrayInternal.isImplMutable(selfImpl)) {
      ArrayInternal.releaseInstance(self);
      return ArrayInternal.initStatic(self, arrayType);
    }

    final int size = selfImpl.size;
    if (size == 0) return BLResultCode.kSuccess;

    ArrayInternal.releaseContentByType(
        ArrayInternal.getData(self), 0, size, arrayType);

    selfImpl.size = 0;
    return BLResultCode.kSuccess;
  }
}

/// `bl_array_shrink()`.
BLResult blArrayShrink(BLArrayCore self) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int uCapacity = ArrayInternal.getCapacity(self);
  final int arrayType = self.d.rawType;

  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);
  final int ssoCapacity = ArrayInternal.ssoCapacityTable[arrayType];

  // 1. Try to move the content to static storage, if possible.
  if (uSize <= ssoCapacity) {
    if (self.d.sso) return BLResultCode.kSuccess;

    final BLArrayCore newO = BLArrayCore();
    newO.d.initStatic(BLObjectInfo.fromTypeWithMarker(arrayType) |
        BLObjectInfo.packAbcp(uSize, ssoCapacity));
    if (!ArrayInternal.isArrayTypeObjectBased(arrayType)) {
      ArrayInternal._memcpy(
          newO.d.u8, 0, uData as Uint8List, 0, uSize * itemSize);
    }
    return ArrayInternal.replaceInstance(self, newO.d);
  }

  // 2. Don't touch arrays that hold external data.
  if (ObjectInternal.isImplExternal(self.d.impl!)) return BLResultCode.kSuccess;

  // 2. Only reallocate if we can save at least a single cache line.
  final int fittingImplSize =
      ArrayInternal.implSizeFromCapacity(uSize, itemSize);
  final int currentImplSize =
      ArrayInternal.implSizeFromCapacity(uCapacity, itemSize);

  if (currentImplSize - fittingImplSize >= blObjectImplAlignment) {
    return ArrayInternal.reallocToDynamic(self, arrayType, fittingImplSize);
  }

  return BLResultCode.kSuccess;
}

/// `bl_array_resize()` - [fill] is `null` (zero fill), a `Uint8List`
/// holding one item (scalar/struct arrays) or a [BLObjectDetail] (object
/// arrays).
BLResult blArrayResize(BLArrayCore self, int n, Object? fill) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);

  // If `n` is smaller than the current `size` then this is a truncation. We only have
  // to cover the BLObjectCore[] case, which means to destroy all variants beyond `n`.
  if (n <= uSize) {
    if (!ArrayInternal.isInstanceMutable(self)) {
      if (n == uSize) return BLResultCode.kSuccess;

      final BLArrayCore newO = BLArrayCore();
      final BLResult r = ArrayInternal.initArray(newO, arrayType, n, n);
      if (r != BLResultCode.kSuccess) return r;

      ArrayInternal.initContentByType(
          ArrayInternal.getData(newO), 0, uData, 0, n, arrayType);
      return ArrayInternal.replaceInstance(self, newO.d);
    } else {
      ArrayInternal.setSize(self, n);
      // DEVIATION: upstream releases `size - n` items from the start of the
      // data (`release_content_by_type(u.data, (u.size - n) * item_size)`)
      // instead of the truncated tail, which releases objects still in the
      // array (proven by running upstream: truncating [s0, s1, s2] to 1
      // drops the ref counts of s0 and s1, not s1 and s2). The port
      // releases the tail.
      ArrayInternal.releaseContentByType(uData, n, uSize - n, arrayType);
      return BLResultCode.kSuccess;
    }
  }

  // `n` becames the number of items to add to the array.
  n -= uSize;

  final BLArrayDataOut out = BLArrayDataOut();
  final BLResult r = blArrayModifyOp(self, BLModifyOp.kAppendFit, n, out);
  if (r != BLResultCode.kSuccess) return r;

  final Object dst = ArrayInternal.getData(self);
  if (fill == null) {
    if (ArrayInternal.isArrayTypeObjectBased(arrayType)) {
      // memset(0) of BLObjectCore items.
      final List<BLObjectDetail?> list = dst as List<BLObjectDetail?>;
      for (int i = 0; i < n; i++) {
        ArrayInternal._slot(list, out.index + i).initU32x4(0, 0, 0, 0);
      }
    } else {
      (dst as Uint8List)
          .fillRange(out.index * itemSize, (out.index + n) * itemSize, 0);
    }
  } else if (ArrayInternal.isArrayTypeObjectBased(arrayType)) {
    ArrayInternal.fillContentObjects(
        dst as List<BLObjectDetail?>, out.index, n, fill as BLObjectDetail);
  } else {
    ArrayInternal.fillContentSimple(dst as Uint8List, out.index * itemSize, n,
        fill as Uint8List, 0, itemSize);
  }

  return BLResultCode.kSuccess;
}

/// `bl_array_reserve()`.
BLResult blArrayReserve(BLArrayCore self, int n) {
  assert(self.d.isArray);

  final int uSize = ArrayInternal.getSize(self);
  final int uCapacity = ArrayInternal.getCapacity(self);
  final bool immutable = !ArrayInternal.isInstanceMutable(self);

  if (!immutable && n <= uCapacity) return BLResultCode.kSuccess;

  final int arrayType = self.d.rawType;
  if (n > ArrayInternal.maximumCapacityTable[arrayType]) {
    return blMakeError(BLResultCode.kErrorOutOfMemory);
  }

  final int ssoCapacity = ArrayInternal.ssoCapacityTable[arrayType];
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);
  if (n < uSize) n = uSize;

  if (n <= ssoCapacity) {
    final BLArrayCore newO = BLArrayCore();
    ArrayInternal.initStatic(newO, arrayType, uSize);

    if (!ArrayInternal.isArrayTypeObjectBased(arrayType)) {
      ArrayInternal._memcpy(
          newO.d.u8, 0, ArrayInternal.getImpl(self).data, 0, uSize * itemSize);
    }
    return ArrayInternal.replaceInstance(self, newO.d);
  } else {
    return ArrayInternal.reallocToDynamic(
        self, arrayType, ArrayInternal.implSizeFromCapacity(n, itemSize));
  }
}

/// `bl_array_make_mutable()`.
BLResult blArrayMakeMutable(BLArrayCore self, BLArrayDataOut dataOut) {
  assert(self.d.isArray);
  dataOut.index = 0;

  if (self.d.sso) return BLResultCode.kSuccess;

  final BLArrayImpl selfImpl = ArrayInternal.getImpl(self);
  if (ArrayInternal.isImplMutable(selfImpl)) return BLResultCode.kSuccess;

  final int arrayType = self.d.rawType;
  final int size = selfImpl.size;

  final BLArrayCore tmp = BLArrayCore()..d.copyFrom(self.d);
  final Object src = ArrayInternal.getData(tmp);

  final BLResult r = ArrayInternal.initArray(self, arrayType, size, size);
  if (r != BLResultCode.kSuccess) return r;

  ArrayInternal.initContentByType(
      ArrayInternal.getData(self), 0, src, 0, size, arrayType);
  ArrayInternal.releaseInstance(tmp);
  return BLResultCode.kSuccess;
}

/// `bl_array_modify_op()`.
BLResult blArrayModifyOp(
    BLArrayCore self, int op, int n, BLArrayDataOut dataOut) {
  assert(self.d.isArray);

  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeTable[arrayType];

  Object uData;
  int uSize;
  int uCapacity;

  int index;
  int sizeAfter;

  if (self.d.sso) {
    uData = ArrayInternal.getData(self);
    uSize = self.d.aField;
    uCapacity = self.d.bField;

    if (blModifyOpIsAssign(op)) {
      index = 0;
      sizeAfter = n;

      if (sizeAfter <= uCapacity) {
        ArrayInternal._setSsoSize(self.d, sizeAfter);
        self.d.clearStaticData();

        dataOut.index = 0;
        return BLResultCode.kSuccess;
      }
    } else {
      final OverflowFlag of = OverflowFlag();
      index = uSize;
      sizeAfter = IntOps.addOverflowU64(uSize, n, of);

      if (of.isSet || sizeAfter < 0) {
        return blMakeError(BLResultCode.kErrorOutOfMemory);
      }

      if (sizeAfter <= uCapacity) {
        ArrayInternal._setSsoSize(self.d, sizeAfter);

        dataOut.index = index;
        return BLResultCode.kSuccess;
      }
    }
  } else {
    final BLArrayImpl selfImpl = ArrayInternal.getImpl(self);
    final bool immutable = !ArrayInternal.isImplMutable(selfImpl);

    uData = ArrayInternal.getData(self);
    uSize = selfImpl.size;
    uCapacity = selfImpl.capacity;

    if (blModifyOpIsAssign(op)) {
      index = 0;
      sizeAfter = n;

      if (!immutable && sizeAfter <= uCapacity) {
        selfImpl.size = sizeAfter;
        ArrayInternal.releaseContentByType(uData, 0, uSize, arrayType);

        dataOut.index = 0;
        return BLResultCode.kSuccess;
      }
    } else {
      final OverflowFlag of = OverflowFlag();
      index = uSize;
      sizeAfter = IntOps.addOverflowU64(uSize, n, of);

      if (of.isSet || sizeAfter < 0) {
        return blMakeError(BLResultCode.kErrorOutOfMemory);
      }

      if (!immutable && sizeAfter <= uCapacity) {
        selfImpl.size = sizeAfter;

        dataOut.index = index;
        return BLResultCode.kSuccess;
      }
    }
  }

  // The container is either immutable or doesn't have the capacity required.
  final BLArrayCore newO = BLArrayCore();
  final int ssoCapacity = ArrayInternal.ssoCapacityTable[arrayType];

  if (sizeAfter <= ssoCapacity) {
    // The new content fits in static storage, which implies that the current content must be dynamic.
    assert(!self.d.sso);

    newO.d.initStatic(BLObjectInfo.fromTypeWithMarker(arrayType) |
        BLObjectInfo.packAbcp(sizeAfter, ssoCapacity));
    if (!ArrayInternal.isArrayTypeObjectBased(arrayType)) {
      _copyForward(newO.d.u8, 0, uData as Uint8List, 0, index * itemSize);
    }

    dataOut.index = index;
    return ArrayInternal.replaceInstance(self, newO.d);
  } else {
    final int implSize = ArrayInternal.expandImplSizeWithModifyOp(
        ArrayInternal.implSizeFromCapacity(sizeAfter, itemSize), op);
    final BLResult r =
        ArrayInternal.initDynamic(newO, arrayType, sizeAfter, implSize);
    if (r != BLResultCode.kSuccess) return r;

    final Object dst = ArrayInternal.getData(newO);
    if (self.d.isDynamicObject && ObjectInternal.isImplMutable(self.d.impl!)) {
      // Use memcpy() instead of weak copying if the original data is gonna be destroyed.
      ArrayInternal._memcpyItems(dst, 0, uData, 0, index, arrayType);
      // We have to patch the source Impl as release_instance() as we have moved the content.
      ArrayInternal.getImpl(self).size = 0;
    } else {
      ArrayInternal.initContentByType(dst, 0, uData, 0, index, arrayType);
    }

    dataOut.index = index;
    return ArrayInternal.replaceInstance(self, newO.d);
  }
}

/// Forward byte copy (`MemOps::copy_forward_inline_t<uint8_t>`).
void _copyForward(
    Uint8List dst, int dstIndex, Uint8List src, int srcIndex, int n) {
  for (int i = 0; i < n; i++) {
    dst[dstIndex + i] = src[srcIndex + i];
  }
}

/// `bl_array_insert_op()`.
BLResult blArrayInsertOp(
    BLArrayCore self, int index, int n, BLArrayDataOut dataOut) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int uCapacity = ArrayInternal.getCapacity(self);
  final int arrayType = self.d.rawType;

  final int sizeAfter = IntOps.uaddSaturate64(uSize, n);
  final bool immutable = !ArrayInternal.isInstanceMutable(self);

  if (immutable || _ugt(sizeAfter, uCapacity)) {
    if (_ugt(sizeAfter, ArrayInternal.maximumCapacityTable[arrayType])) {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    final BLArrayCore tmp = BLArrayCore()..d.copyFrom(self.d);
    final Object src = ArrayInternal.getData(tmp);

    final int ssoCapacity = ArrayInternal.ssoCapacityTable[arrayType];
    if (sizeAfter <= ssoCapacity) {
      ArrayInternal.initStatic(self, arrayType, sizeAfter);
    } else {
      final int implSize = ArrayInternal.expandImplSize(
          ArrayInternal.implSizeFromCapacity(
              sizeAfter, ArrayInternal.itemSizeFromArrayType(arrayType)));
      dataOut.index = 0;

      final BLResult r =
          ArrayInternal.initDynamic(self, arrayType, sizeAfter, implSize);
      if (r != BLResultCode.kSuccess) return r;
    }
    final Object dst = ArrayInternal.getData(self);

    if (!immutable) {
      // Move if `tmp` will be destroyed.
      ArrayInternal._memcpyItems(dst, 0, src, 0, index, arrayType);
      ArrayInternal._memcpyItems(
          dst, index + n, src, index, uSize - index, arrayType);
      ArrayInternal.setSize(tmp, 0);
    } else {
      ArrayInternal.initContentByType(dst, 0, src, 0, index, arrayType);
      ArrayInternal.initContentByType(
          dst, index + n, src, index, uSize - index, arrayType);
    }

    dataOut.index = index;
    return ArrayInternal.releaseInstance(tmp);
  } else {
    ArrayInternal.setSize(self, sizeAfter);
    ArrayInternal._memmoveItems(
        uData, index + n, index, uSize - index, arrayType);

    dataOut.index = index;
    return BLResultCode.kSuccess;
  }
}

/// Unsigned `a > b` for sizes (values may be "negative" after saturation).
bool _ugt(int a, int b) => (a ^ (1 << 63)) > (b ^ (1 << 63));

// bl::Array - API - Data Manipulation - Assignment
// ================================================

/// `bl_array_assign_move()`.
BLResult blArrayAssignMove(BLArrayCore self, BLArrayCore other) {
  assert(self.d.isArray);
  assert(other.d.isArray);
  assert(self.d.rawType == other.d.rawType);

  final int arrayType = self.d.rawType;
  final BLObjectDetail tmp = other.d.clone();

  ArrayInternal.initStatic(other, arrayType);
  return ArrayInternal.replaceInstance(self, tmp);
}

/// `bl_array_assign_weak()`.
BLResult blArrayAssignWeak(BLArrayCore self, BLArrayCore other) {
  assert(self.d.isArray);
  assert(other.d.isArray);
  assert(self.d.rawType == other.d.rawType);

  ArrayInternal.retainInstance(other);
  return ArrayInternal.replaceInstance(self, other.d);
}

/// `bl_array_assign_deep()`.
BLResult blArrayAssignDeep(BLArrayCore self, BLArrayCore other) {
  assert(self.d.isArray);
  assert(other.d.isArray);
  assert(self.d.rawType == other.d.rawType);

  return blArrayAssignData(
      self, ArrayInternal.getData(other), 0, ArrayInternal.getSize(other));
}

/// `bl_array_assign_data()`.
BLResult blArrayAssignData(
    BLArrayCore self, Object items, int itemsIndex, int n) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int uCapacity = ArrayInternal.getCapacity(self);
  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);
  final bool immutable = !ArrayInternal.isInstanceMutable(self);

  if (immutable || n > uCapacity) {
    if (n > ArrayInternal.maximumCapacityTable[arrayType]) {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    // DEVIATION: upstream computes the impl size from the current size
    // (`impl_size_from_capacity(u.size, item_size)`) and then writes `n`
    // items into it, overflowing the impl when `n > size` (proven by
    // running upstream: `BLArray<int> a; a.assign_data(items, 10)` gives
    // size 10 and capacity 0). The port uses `max(size, n)`, which is
    // upstream's capacity whenever upstream doesn't overflow.
    final int implSize =
        ArrayInternal.implSizeFromCapacity(uSize > n ? uSize : n, itemSize);
    final BLArrayCore newO = BLArrayCore();
    final BLResult r = ArrayInternal.initDynamic(newO, arrayType, n, implSize);
    if (r != BLResultCode.kSuccess) return r;

    ArrayInternal.initContentByType(
        ArrayInternal.getData(newO), 0, items, itemsIndex, n, arrayType);
    return ArrayInternal.replaceInstance(self, newO.d);
  }

  if (n == 0) return blArrayClear(self);

  ArrayInternal.setSize(self, n);

  if (ArrayInternal.isArrayTypeObjectBased(arrayType)) {
    final int replaceSize = uSize < n ? uSize : n;

    ArrayInternal.assignContentObjects(uData as List<BLObjectDetail?>, 0,
        items as List<BLObjectDetail?>, itemsIndex, replaceSize);
    ArrayInternal.releaseContentObjects(
        uData, replaceSize, uSize - replaceSize);
    // DEVIATION: upstream doesn't initialize the items in [size, n) when
    // `n > size` (proven by running upstream: assigning 2 strings to an
    // empty object array with reserved capacity leaves item 0 with info
    // 0x00000000); the port initializes them.
    if (n > replaceSize) {
      ArrayInternal.initContentObjects(
          uData, replaceSize, items, itemsIndex + replaceSize, n - replaceSize);
    }
    return BLResultCode.kSuccess;
  } else {
    // Memory move is required in case of overlap between `data` and `items`.
    (uData as Uint8List)
        .setRange(0, n * itemSize, items as Uint8List, itemsIndex * itemSize);
    return BLResultCode.kSuccess;
  }
}

/// `bl_array_assign_external_data()` - [externalData] is a `Uint8List`
/// (scalar/struct arrays, `capacity * item_size` bytes) or a
/// `List<BLObjectDetail?>` (object arrays, `capacity` slots).
BLResult blArrayAssignExternalData(
    BLArrayCore self,
    Object externalData,
    int size,
    int capacity,
    int accessFlags,
    BLDestroyExternalDataFunc? destroyFunc,
    Object? userData) {
  assert(self.d.isArray);

  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);

  final OverflowFlag of = OverflowFlag();
  IntOps.mulOverflowU64(capacity, itemSize, of);

  if (capacity == 0 ||
      capacity < size ||
      !blDataAccessFlagsIsValid(accessFlags) ||
      of.isSet) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLArrayCore newO = BLArrayCore();
  final BLResult r = ArrayInternal.initExternal(newO, arrayType, externalData,
      size, capacity, accessFlags, destroyFunc, userData);
  if (r != BLResultCode.kSuccess) return r;

  return ArrayInternal.replaceInstance(self, newO.d);
}

// bl::Array - API - Data Manipulation - Append
// ============================================

BLResult blArrayAppendU8(BLArrayCore self, int value) =>
    ArrayInternal.appendValueT(self, ArrayInternal.kKindU8, value, 0.0);
BLResult blArrayAppendU16(BLArrayCore self, int value) =>
    ArrayInternal.appendValueT(self, ArrayInternal.kKindU16, value, 0.0);
BLResult blArrayAppendU32(BLArrayCore self, int value) =>
    ArrayInternal.appendValueT(self, ArrayInternal.kKindU32, value, 0.0);
BLResult blArrayAppendU64(BLArrayCore self, int value) =>
    ArrayInternal.appendValueT(self, ArrayInternal.kKindU64, value, 0.0);
BLResult blArrayAppendF32(BLArrayCore self, double value) =>
    ArrayInternal.appendValueT(self, ArrayInternal.kKindF32, 0, value);
BLResult blArrayAppendF64(BLArrayCore self, double value) =>
    ArrayInternal.appendValueT(self, ArrayInternal.kKindF64, 0, value);

/// `bl_array_append_item()` - [item] is a `Uint8List` holding the item
/// bytes at offset 0 (scalar/struct arrays) or a [BLObjectDetail].
BLResult blArrayAppendItem(BLArrayCore self, Object item) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int uCapacity = ArrayInternal.getCapacity(self);
  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);
  final bool immutable = !ArrayInternal.isInstanceMutable(self);
  final (Object src, int srcIndex) = _itemSource(item, arrayType);

  if (immutable || uSize >= uCapacity) {
    if (uSize >= ArrayInternal.maximumCapacityTable[arrayType]) {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    final BLArrayCore newO = BLArrayCore();
    final int implSize = ArrayInternal.expandImplSize(
        ArrayInternal.implSizeFromCapacity(uSize + 1, itemSize));
    final BLResult r =
        ArrayInternal.initDynamic(newO, arrayType, uSize + 1, implSize);
    if (r != BLResultCode.kSuccess) return r;

    // Copy the existing data to a new place / move if the data will be destroyed.
    final Object dst = ArrayInternal.getData(newO);
    if (!immutable) {
      ArrayInternal.setSize(self, 0);
      ArrayInternal._memcpyItems(dst, 0, uData, 0, uSize, arrayType);
    } else {
      ArrayInternal.initContentByType(dst, 0, uData, 0, uSize, arrayType);
    }

    ArrayInternal.initContentByType(dst, uSize, src, srcIndex, 1, arrayType);
    return ArrayInternal.replaceInstance(self, newO.d);
  } else {
    ArrayInternal.initContentByType(uData, uSize, src, srcIndex, 1, arrayType);
    ArrayInternal.setSize(self, uSize + 1);

    return BLResultCode.kSuccess;
  }
}

(Object, int) _itemSource(Object item, int arrayType) {
  if (ArrayInternal.isArrayTypeObjectBased(arrayType)) {
    if (item is BLObjectDetail) {
      // A fresh list per call: the item list must survive re-entrant calls.
      return (List<BLObjectDetail?>.filled(1, item), 0);
    }
    return (item, 0);
  }
  return (item, 0);
}

/// `bl_array_append_data()`.
BLResult blArrayAppendData(
    BLArrayCore self, Object items, int itemsIndex, int n) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int uCapacity = ArrayInternal.getCapacity(self);
  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);
  final bool immutable = !ArrayInternal.isInstanceMutable(self);

  final int sizeAfter = IntOps.uaddSaturate64(uSize, n);

  if (immutable || _ugt(sizeAfter, uCapacity)) {
    if (_ugt(sizeAfter, ArrayInternal.maximumCapacityTable[arrayType])) {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    final BLArrayCore newO = BLArrayCore();
    final int implSize = ArrayInternal.expandImplSize(
        ArrayInternal.implSizeFromCapacity(sizeAfter, itemSize));
    final BLResult r =
        ArrayInternal.initDynamic(newO, arrayType, sizeAfter, implSize);
    if (r != BLResultCode.kSuccess) return r;

    // Copy the existing data to a new place / move if the data will be destroyed.
    final Object dst = ArrayInternal.getData(newO);
    if (!immutable) {
      ArrayInternal.setSize(self, 0);
      ArrayInternal._memcpyItems(dst, 0, uData, 0, uSize, arrayType);
    } else {
      ArrayInternal.initContentByType(dst, 0, uData, 0, uSize, arrayType);
    }

    ArrayInternal.initContentByType(
        dst, uSize, items, itemsIndex, n, arrayType);
    return ArrayInternal.replaceInstance(self, newO.d);
  } else {
    ArrayInternal.initContentByType(
        uData, uSize, items, itemsIndex, n, arrayType);
    ArrayInternal.setSize(self, sizeAfter);

    return BLResultCode.kSuccess;
  }
}

// bl::Array - API - Data Manipulation - Insert
// ============================================

BLResult blArrayInsertU8(BLArrayCore self, int index, int value) =>
    ArrayInternal.insertValueT(self, index, ArrayInternal.kKindU8, value, 0.0);
BLResult blArrayInsertU16(BLArrayCore self, int index, int value) =>
    ArrayInternal.insertValueT(self, index, ArrayInternal.kKindU16, value, 0.0);
BLResult blArrayInsertU32(BLArrayCore self, int index, int value) =>
    ArrayInternal.insertValueT(self, index, ArrayInternal.kKindU32, value, 0.0);
BLResult blArrayInsertU64(BLArrayCore self, int index, int value) =>
    ArrayInternal.insertValueT(self, index, ArrayInternal.kKindU64, value, 0.0);
BLResult blArrayInsertF32(BLArrayCore self, int index, double value) =>
    ArrayInternal.insertValueT(self, index, ArrayInternal.kKindF32, 0, value);
BLResult blArrayInsertF64(BLArrayCore self, int index, double value) =>
    ArrayInternal.insertValueT(self, index, ArrayInternal.kKindF64, 0, value);

/// `bl_array_insert_item()`.
BLResult blArrayInsertItem(BLArrayCore self, int index, Object item) {
  final (Object src, int srcIndex) = _itemSource(item, self.d.rawType);
  return blArrayInsertData(self, index, src, srcIndex, 1);
}

/// `bl_array_insert_data()`.
BLResult blArrayInsertData(
    BLArrayCore self, int index, Object items, int itemsIndex, int n) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int uCapacity = ArrayInternal.getCapacity(self);
  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);
  final bool immutable = !ArrayInternal.isInstanceMutable(self);

  final int endIndex = index + n;
  final int sizeAfter = IntOps.uaddSaturate64(uSize, n);

  if (immutable || _ugt(sizeAfter, uCapacity)) {
    if (_ugt(sizeAfter, ArrayInternal.maximumCapacityTable[arrayType])) {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    final int implSize = ArrayInternal.expandImplSize(
        ArrayInternal.implSizeFromCapacity(sizeAfter, itemSize));
    final BLArrayCore newO = BLArrayCore();
    final BLResult r =
        ArrayInternal.initDynamic(newO, arrayType, sizeAfter, implSize);
    if (r != BLResultCode.kSuccess) return r;

    final Object dst = ArrayInternal.getData(newO);
    if (!immutable) {
      ArrayInternal.setSize(self, 0);
      ArrayInternal._memcpyItems(dst, 0, uData, 0, index, arrayType);
      ArrayInternal._memcpyItems(
          dst, endIndex, uData, index, uSize - index, arrayType);
    } else {
      ArrayInternal.initContentByType(dst, 0, uData, 0, index, arrayType);
      ArrayInternal.initContentByType(
          dst, endIndex, uData, index, uSize - index, arrayType);
    }

    // NOTE: `items` may point into the old storage, which is still valid
    // here (upstream frees it in `replace_instance()` below).
    ArrayInternal.initContentByType(
        dst, index, items, itemsIndex, n, arrayType);
    return ArrayInternal.replaceInstance(self, newO.d);
  } else {
    // In-place insertion (items are counted in items, which is what the
    // byte arithmetic of upstream reduces to).
    int dst = index;
    final int dstEnd = uSize + n;
    int src = itemsIndex;

    // Move the memory in-place making space for items to insert. For example if the destination points
    // to [ABCDEF] and we want to insert 4 items we would get [____ABCDEF].
    ArrayInternal._memmoveItems(uData, dst + n, dst, uSize - index, arrayType);

    if (!identical(items, uData)) {
      // The source doesn't overlap the destination.
      ArrayInternal.initContentByType(uData, dst, items, src, n, arrayType);
      ArrayInternal.setSize(self, sizeAfter);
      return BLResultCode.kSuccess;
    }

    // Split the [src:src_end] into LEAD and TRAIL slices and shift TRAIL slice in a way to cancel the
    // `memmove()` if `src` overlaps `dst`.
    int nLead = 0;
    if (src < dst) {
      nLead = (dst - src) < n ? dst - src : n;
      ArrayInternal.initContentByType(uData, dst, uData, src, nLead, arrayType);

      dst += nLead;
      src += nLead;
    }

    // Trailing area - we either shift none or all of it.
    if (src < dstEnd) src += n; // Shift source in case of overlap.

    ArrayInternal.initContentByType(
        uData, dst, uData, src, n - nLead, arrayType);
    ArrayInternal.setSize(self, sizeAfter);

    return BLResultCode.kSuccess;
  }
}

// bl::Array - API - Data Manipulation - Replace
// =============================================

BLResult blArrayReplaceU8(BLArrayCore self, int index, int value) =>
    ArrayInternal.replaceValueT(self, index, ArrayInternal.kKindU8, value, 0.0);
BLResult blArrayReplaceU16(BLArrayCore self, int index, int value) =>
    ArrayInternal.replaceValueT(
        self, index, ArrayInternal.kKindU16, value, 0.0);
BLResult blArrayReplaceU32(BLArrayCore self, int index, int value) =>
    ArrayInternal.replaceValueT(
        self, index, ArrayInternal.kKindU32, value, 0.0);
BLResult blArrayReplaceU64(BLArrayCore self, int index, int value) =>
    ArrayInternal.replaceValueT(
        self, index, ArrayInternal.kKindU64, value, 0.0);
BLResult blArrayReplaceF32(BLArrayCore self, int index, double value) =>
    ArrayInternal.replaceValueT(self, index, ArrayInternal.kKindF32, 0, value);
BLResult blArrayReplaceF64(BLArrayCore self, int index, double value) =>
    ArrayInternal.replaceValueT(self, index, ArrayInternal.kKindF64, 0, value);

/// `bl_array_replace_item()`.
BLResult blArrayReplaceItem(BLArrayCore self, int index, Object item) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  if (index < 0 || index >= uSize) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);
  final (Object src, int srcIndex) = _itemSource(item, arrayType);

  if (!ArrayInternal.isInstanceMutable(self)) {
    final BLArrayCore newO = BLArrayCore();
    final int implSize = ArrayInternal.implSizeFromCapacity(uSize, itemSize);
    final BLResult r =
        ArrayInternal.initDynamic(newO, arrayType, uSize, implSize);
    if (r != BLResultCode.kSuccess) return r;

    final Object dst = ArrayInternal.getData(newO);

    ArrayInternal.initContentByType(dst, 0, uData, 0, index, arrayType);
    ArrayInternal.initContentByType(dst, index, src, srcIndex, 1, arrayType);
    ArrayInternal.initContentByType(
        dst, index + 1, uData, index + 1, uSize - index - 1, arrayType);
    return ArrayInternal.replaceInstance(self, newO.d);
  } else {
    ArrayInternal.assignContentByType(
        uData, index, src, srcIndex, 1, arrayType);
    return BLResultCode.kSuccess;
  }
}

/// `bl_array_replace_data()`.
BLResult blArrayReplaceData(BLArrayCore self, int rStart, int rEnd,
    Object items, int itemsIndex, int n) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int end = rEnd < uSize ? rEnd : uSize;
  final int index = rStart < end ? rStart : end;
  final int rangeSize = end - index;

  if (rangeSize == 0)
    return blArrayInsertData(self, index, items, itemsIndex, n);

  final int arrayType = self.d.rawType;

  final int tailSize = uSize - end;
  final int sizeAfter = uSize - rangeSize + n;

  if (ArrayInternal.isInstanceMutable(self)) {
    // Upstream checks the overlap with
    // `items >= data + size * n || items + n * item_size <= data`
    // (note `size * n` in bytes, not `size * item_size`). The port computes
    // the same predicate in bytes when `items` is the array's storage.
    bool nonOverlapping = true;
    if (identical(items, uData)) {
      final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);
      final int itemsPtr = itemsIndex * itemSize;
      final int itemsEnd = itemsPtr + itemSize * n;
      nonOverlapping = itemsPtr >= uSize * n || itemsEnd <= 0;
    }

    // DEVIATION: when `n != range_size` upstream moves the tail to
    // `index + range_size` (where it already is), so the result is wrong
    // (upstream: [1,2,3,4,5] replace [1,3) by [9] gives [1,9,3,4]), and it
    // doesn't check that `size_after` fits the capacity (heap overflow).
    // Both proven by running upstream. The port moves the tail to
    // `index + n` and only replaces in place when the result fits.
    if (nonOverlapping &&
        (rangeSize == n || sizeAfter <= ArrayInternal.getCapacity(self))) {
      // Non-overlaping case (the expected one).
      if (rangeSize == n) {
        ArrayInternal.assignContentByType(
            uData, index, items, itemsIndex, n, arrayType);
      } else {
        ArrayInternal.releaseContentByType(uData, index, rangeSize, arrayType);
        ArrayInternal._memmoveItems(uData, index + n, end, tailSize, arrayType);
        ArrayInternal.initContentByType(
            uData, index, items, itemsIndex, n, arrayType);
        ArrayInternal.setSize(self, sizeAfter);
      }
      return BLResultCode.kSuccess;
    }
  }

  // Array is either immmutable or its data overlaps with `items`.
  final BLArrayCore newO = BLArrayCore();
  final BLResult r =
      ArrayInternal.initArray(newO, arrayType, sizeAfter, sizeAfter);
  if (r != BLResultCode.kSuccess) return r;

  final Object dst = ArrayInternal.getData(newO);
  ArrayInternal.initContentByType(dst, 0, uData, 0, index, arrayType);
  ArrayInternal.initContentByType(dst, index, items, itemsIndex, n, arrayType);
  ArrayInternal.initContentByType(
      dst, index + n, uData, index + rangeSize, tailSize, arrayType);
  return ArrayInternal.replaceInstance(self, newO.d);
}

// bl::Array - API - Data Manipulation - Remove
// ============================================

/// `bl_array_remove_index()`.
BLResult blArrayRemoveIndex(BLArrayCore self, int index) {
  assert(self.d.isArray);
  return blArrayRemoveRange(self, index, index + 1);
}

/// `bl_array_remove_range()`.
BLResult blArrayRemoveRange(BLArrayCore self, int rStart, int rEnd) {
  assert(self.d.isArray);

  final Object uData = ArrayInternal.getData(self);
  final int uSize = ArrayInternal.getSize(self);
  final int end = rEnd < uSize ? rEnd : uSize;
  final int index = rStart < end ? rStart : end;

  final int n = end - index;
  final int sizeAfter = uSize - n;

  if (n == 0) return BLResultCode.kSuccess;

  final int arrayType = self.d.rawType;
  final int itemSize = ArrayInternal.itemSizeFromArrayType(arrayType);

  if (self.d.sso) {
    final int ssoCapacity = self.d.bField;
    final Uint8List data = uData as Uint8List;

    _copyForward(data, index * itemSize, data, (index + n) * itemSize,
        (uSize - end) * itemSize);
    data.fillRange(sizeAfter * itemSize, ssoCapacity * itemSize, 0);

    ArrayInternal._setSsoSize(self.d, sizeAfter);
    return BLResultCode.kSuccess;
  }

  final BLArrayImpl selfImpl = ArrayInternal.getImpl(self);
  if (!ArrayInternal.isImplMutable(selfImpl)) {
    final BLArrayCore newO = BLArrayCore();
    final BLResult r =
        ArrayInternal.initArray(newO, arrayType, sizeAfter, sizeAfter);
    if (r != BLResultCode.kSuccess) return r;

    final Object dst = ArrayInternal.getData(newO);
    ArrayInternal.initContentByType(dst, 0, uData, 0, index, arrayType);
    ArrayInternal.initContentByType(
        dst, index, uData, end, uSize - end, arrayType);

    return ArrayInternal.replaceInstance(self, newO.d);
  } else {
    ArrayInternal.releaseContentByType(uData, index, n, arrayType);
    ArrayInternal._memmoveItems(
        uData, index, index + n, uSize - end, arrayType);

    selfImpl.size = sizeAfter;
    return BLResultCode.kSuccess;
  }
}

// bl::Array - API - Equality & Comparison
// =======================================

/// `bl_array_equals()`.
bool blArrayEquals(BLArrayCore a, BLArrayCore b) {
  assert(a.d.isArray);
  assert(b.d.isArray);

  if (a.d.equals(b.d)) return true;

  // NOTE: This should never happen. Mixing array types is not supported.
  final int arrayType = a.d.rawType;

  // However, if it happens, we want the comparison to return false in release builds.
  if (arrayType != b.d.rawType) return false;

  final int aSize = ArrayInternal.getSize(a);
  final int bSize = ArrayInternal.getSize(b);

  if (aSize != bSize) return false;

  return ArrayInternal.equalsContent(
      ArrayInternal.getData(a), ArrayInternal.getData(b), aSize, arrayType);
}

// bl::Array - Runtime Registration
// ================================

/// `bl_array_rt_init()`.
void blArrayRtInit(BLRuntimeContext rt) {
  final List<BLObjectCore> defaults = blObjectDefaultsRaw;
  for (int objectType = BLObjectType.kMinArray;
      objectType <= BLObjectType.kMaxArray;
      objectType++) {
    defaults[objectType].d.initStatic(BLObjectInfo.fromTypeWithMarker(
            objectType) |
        BLObjectInfo.packAbcp(0, ArrayInternal.ssoCapacityTable[objectType]));
  }
}

// BLArray<T> - C++ API
// ====================

/// `BLArrayView<T>` - a view of items in an array storage (`Uint8List` for
/// scalar/struct arrays or `List<BLObjectDetail?>` for object arrays).
final class BLArrayView {
  final Object data;
  final int index;
  final int size;

  const BLArrayView(this.data, this.index, this.size);

  /// A view of bytes holding `size` items of a scalar/struct array.
  BLArrayView.ofBytes(Uint8List bytes, this.size)
      : data = bytes,
        index = 0;

  /// A view of a typed list (`Int32List`, `Float64List`, ...) as items.
  BLArrayView.ofTypedList(TypedData list, int itemSize)
      : data = list.buffer.asUint8List(list.offsetInBytes, list.lengthInBytes),
        index = 0,
        size = list.lengthInBytes ~/ itemSize;

  /// A view of object details.
  BLArrayView.ofObjects(List<BLObjectDetail?> objects, this.size)
      : data = objects,
        index = 0;
}

/// `BLArray<T>` - typed array container (the C++ wrapper of upstream).
///
/// The item type is selected by the constructor: [BLArray.int8] ...
/// [BLArray.float64] for numbers (items are Dart `int`/`double`; 64-bit
/// unsigned values use the two's complement `int`), [BLArray.struct] for
/// structs of 1-32 bytes (items are `Uint8List` views of the item bytes)
/// and [BLArray.objects] for Blend2D objects (items are views created by
/// the given function, e.g. `BLString.view`).
///
/// Variadic upstream calls (`append(a, b, c)`, `insert(i, a, b)`) are
/// [appendV], [insertV], [prependV] and [assignV], which use the same
/// `modify_op()` / `insert_op()` path as upstream.
class BLArray<T> extends BLArrayCore {
  /// `kArrayType`.
  final int arrayType;

  final T Function(BLObjectDetail d)? _view;

  BLArray._(this.arrayType, this._view) {
    d.initStatic(BLObjectInfo(kSSOEmptySignature));
  }

  BLArray._noInit(this.arrayType, this._view);

  static BLArray<int> int8() => BLArray<int>._(BLObjectType.kArrayInt8, null);
  static BLArray<int> uint8() => BLArray<int>._(BLObjectType.kArrayUInt8, null);
  static BLArray<int> int16() => BLArray<int>._(BLObjectType.kArrayInt16, null);
  static BLArray<int> uint16() =>
      BLArray<int>._(BLObjectType.kArrayUInt16, null);
  static BLArray<int> int32() => BLArray<int>._(BLObjectType.kArrayInt32, null);
  static BLArray<int> uint32() =>
      BLArray<int>._(BLObjectType.kArrayUInt32, null);
  static BLArray<int> int64() => BLArray<int>._(BLObjectType.kArrayInt64, null);
  static BLArray<int> uint64() =>
      BLArray<int>._(BLObjectType.kArrayUInt64, null);
  static BLArray<double> float32() =>
      BLArray<double>._(BLObjectType.kArrayFloat32, null);
  static BLArray<double> float64() =>
      BLArray<double>._(BLObjectType.kArrayFloat64, null);

  /// Array of structs of [size] bytes (1, 2, 3, 4, 6, 8, 10, 12, 16, 20, 24
  /// or 32).
  static BLArray<Uint8List> struct(int size) {
    final int type = switch (size) {
      1 => BLObjectType.kArrayStruct1,
      2 => BLObjectType.kArrayStruct2,
      3 => BLObjectType.kArrayStruct3,
      4 => BLObjectType.kArrayStruct4,
      6 => BLObjectType.kArrayStruct6,
      8 => BLObjectType.kArrayStruct8,
      10 => BLObjectType.kArrayStruct10,
      12 => BLObjectType.kArrayStruct12,
      16 => BLObjectType.kArrayStruct16,
      20 => BLObjectType.kArrayStruct20,
      24 => BLObjectType.kArrayStruct24,
      32 => BLObjectType.kArrayStruct32,
      _ => throw ArgumentError.value(size, 'size', 'unsupported struct size'),
    };
    return BLArray<Uint8List>._(type, null);
  }

  /// Array of Blend2D objects; [view] wraps an item detail (e.g.
  /// `BLString.view`).
  static BLArray<S> objects<S extends BLObjectCore>(
          S Function(BLObjectDetail d) view) =>
      BLArray<S>._(BLObjectType.kArrayObject, view);

  /// `BLArray(const BLArray& other)` - weak copy (shares the impl).
  BLArray<T> copy() {
    final BLArray<T> r = BLArray<T>._noInit(arrayType, _view);
    blArrayInitWeak(r, this);
    return r;
  }

  /// `BLArray(BLArray&& other)` - moves the content into a new array.
  BLArray<T> move() {
    final BLArray<T> r = BLArray<T>._noInit(arrayType, _view);
    r.d.copyFrom(d);
    d.initStatic(BLObjectInfo(kSSOEmptySignature));
    return r;
  }

  int get itemSize => ArrayInternal.itemSizeTable[arrayType];

  /// `kSSOCapacity`.
  int get kSSOCapacity => BLObjectDetail.kStaticDataSize ~/ itemSize;

  /// `kSSOEmptySignature`.
  int get kSSOEmptySignature =>
      BLObjectInfo.packTypeWithMarker(arrayType) |
      BLObjectInfo.packAbcp(0, kSSOCapacity);

  BLArrayImpl get impl => d.impl! as BLArrayImpl;

  /// `explicit operator bool()`.
  bool get isNotEmpty => !isEmpty;

  T operator [](int index) => at(index);

  BLResult reset() => blArrayReset(this);

  void swap(BLArray<T> other) => d.swap(other.d);

  bool get isEmpty => size == 0;

  int get size => d.sso ? d.aField : impl.size;

  int get capacity => d.sso ? d.bField : impl.capacity;

  /// `data()` - `Uint8List` or `List<BLObjectDetail?>`.
  Object get data => ArrayInternal.getData(this);

  /// `view()`.
  BLArrayView view() => BLArrayView(data, 0, size);

  bool get _isObject => arrayType == BLObjectType.kArrayObject;

  /// `at(index)`.
  T at(int index) {
    assert(index >= 0 && index < size);
    if (_isObject) return _view!(ArrayInternal.getObjects(this)[index]!);
    final ByteData bd = ArrayInternal.getByteData(this);
    final Object v;
    switch (arrayType) {
      case BLObjectType.kArrayInt8:
        v = bd.getInt8(index);
      case BLObjectType.kArrayUInt8:
        v = bd.getUint8(index);
      case BLObjectType.kArrayInt16:
        v = bd.getInt16(index * 2, Endian.little);
      case BLObjectType.kArrayUInt16:
        v = bd.getUint16(index * 2, Endian.little);
      case BLObjectType.kArrayInt32:
        v = bd.getInt32(index * 4, Endian.little);
      case BLObjectType.kArrayUInt32:
        v = bd.getUint32(index * 4, Endian.little);
      case BLObjectType.kArrayInt64:
      case BLObjectType.kArrayUInt64:
        v = bd.getInt64(index * 8, Endian.little);
      case BLObjectType.kArrayFloat32:
        v = bd.getFloat32(index * 4, Endian.little);
      case BLObjectType.kArrayFloat64:
        v = bd.getFloat64(index * 8, Endian.little);
      default:
        final Uint8List bytes = ArrayInternal.getBytes(this);
        v = Uint8List.sublistView(
            bytes, index * itemSize, (index + 1) * itemSize);
    }
    return v as T;
  }

  T get first => at(0);

  T get last => at(size - 1);

  BLResult clear() => blArrayClear(this);

  BLResult shrink() => blArrayShrink(this);

  BLResult reserve(int n) => blArrayReserve(this, n);

  BLResult truncate(int n) => blArrayResize(this, n < size ? n : size, null);

  BLResult resize(int n, T fill) => blArrayResize(this, n, _itemArg(fill));

  BLResult makeMutable(BLArrayDataOut dataOut) =>
      blArrayMakeMutable(this, dataOut);

  BLResult modifyOp(int op, int n, BLArrayDataOut dataOut) =>
      blArrayModifyOp(this, op, n, dataOut);

  BLResult insertOp(int index, int n, BLArrayDataOut dataOut) =>
      blArrayInsertOp(this, index, n, dataOut);

  /// `copy_to_uninitialized()`: constructs [items] at [index].
  void _copyToUninitialized(int index, List<T> items) {
    if (_isObject) {
      final List<BLObjectDetail?> list = ArrayInternal.getObjects(this);
      for (int i = 0; i < items.length; i++) {
        final BLObjectDetail src = (items[i] as BLObjectCore).d;
        final BLObjectDetail dst = ArrayInternal._slot(list, index + i);
        dst.copyFrom(src);
        ArrayInternal._retainDetail(dst, 1);
      }
    } else {
      for (int i = 0; i < items.length; i++) {
        _storeItem(index + i, items[i]);
      }
    }
  }

  void _storeItem(int index, T item) {
    final ByteData bd = ArrayInternal.getByteData(this);
    final int kind = _kind;
    if (kind == 0) {
      final Uint8List src = item as Uint8List;
      ArrayInternal.getBytes(this)
          .setRange(index * itemSize, (index + 1) * itemSize, src);
    } else if (kind >= ArrayInternal.kKindF32) {
      ArrayInternal.storeValue(bd, index * itemSize, kind, 0, item as double);
    } else {
      ArrayInternal.storeValue(bd, index * itemSize, kind, item as int, 0.0);
    }
  }

  int get _kind {
    switch (arrayType) {
      case BLObjectType.kArrayInt8:
      case BLObjectType.kArrayUInt8:
        return ArrayInternal.kKindU8;
      case BLObjectType.kArrayInt16:
      case BLObjectType.kArrayUInt16:
        return ArrayInternal.kKindU16;
      case BLObjectType.kArrayInt32:
      case BLObjectType.kArrayUInt32:
        return ArrayInternal.kKindU32;
      case BLObjectType.kArrayInt64:
      case BLObjectType.kArrayUInt64:
        return ArrayInternal.kKindU64;
      case BLObjectType.kArrayFloat32:
        return ArrayInternal.kKindF32;
      case BLObjectType.kArrayFloat64:
        return ArrayInternal.kKindF64;
      default:
        return 0;
    }
  }

  Object _itemArg(T item) {
    if (_isObject) return (item as BLObjectCore).d;
    final int kind = _kind;
    if (kind == 0) return item as Uint8List;
    final Uint8List b = Uint8List(8);
    if (kind >= ArrayInternal.kKindF32) {
      ArrayInternal.storeValue(
          b.buffer.asByteData(), 0, kind, 0, item as double);
    } else {
      ArrayInternal.storeValue(
          b.buffer.asByteData(), 0, kind, item as int, 0.0);
    }
    return b;
  }

  /// `modify_v(op, args...)`.
  BLResult modifyV(int op, List<T> items) {
    final BLArrayDataOut out = BLArrayDataOut();
    final BLResult r = blArrayModifyOp(this, op, items.length, out);
    if (r != BLResultCode.kSuccess) return r;
    _copyToUninitialized(out.index, items);
    return BLResultCode.kSuccess;
  }

  /// `assign(BLArray&&)`.
  BLResult assignMove(BLArray<T> other) => blArrayAssignMove(this, other);

  /// `assign(const BLArray&)`.
  BLResult assign(BLArray<T> other) => blArrayAssignWeak(this, other);

  BLResult assignDeep(BLArray<T> other) => blArrayAssignDeep(this, other);

  /// `assign_v(args...)`.
  BLResult assignV(List<T> items) => modifyV(BLModifyOp.kAssignFit, items);

  BLResult assignData(BLArrayView view) =>
      blArrayAssignData(this, view.data, view.index, view.size);

  BLResult assignExternalData(
          Object data, int size, int capacity, int accessFlags,
          [BLDestroyExternalDataFunc? destroyFunc, Object? userData]) =>
      blArrayAssignExternalData(
          this, data, size, capacity, accessFlags, destroyFunc, userData);

  /// `append(item)`.
  BLResult append(T item) {
    if (_isObject) return blArrayAppendItem(this, (item as BLObjectCore).d);
    switch (_kind) {
      case ArrayInternal.kKindU8:
        return blArrayAppendU8(this, item as int);
      case ArrayInternal.kKindU16:
        return blArrayAppendU16(this, item as int);
      case ArrayInternal.kKindU32:
        return blArrayAppendU32(this, item as int);
      case ArrayInternal.kKindU64:
        return blArrayAppendU64(this, item as int);
      case ArrayInternal.kKindF32:
        return blArrayAppendF32(this, item as double);
      case ArrayInternal.kKindF64:
        return blArrayAppendF64(this, item as double);
      default:
        return blArrayAppendItem(this, item as Uint8List);
    }
  }

  /// `append(args...)` with more than one argument.
  BLResult appendV(List<T> items) => items.length == 1
      ? append(items[0])
      : modifyV(BLModifyOp.kAppendGrow, items);

  BLResult appendData(BLArrayView view) =>
      blArrayAppendData(this, view.data, view.index, view.size);

  /// `prepend(item)`.
  BLResult prepend(T item) => insert(0, item);

  /// `prepend(args...)`.
  BLResult prependV(List<T> items) => insertV(0, items);

  BLResult prependData(BLArrayView view) =>
      blArrayInsertData(this, 0, view.data, view.index, view.size);

  /// `insert(index, item)`.
  BLResult insert(int index, T item) {
    if (_isObject) {
      return blArrayInsertItem(this, index, (item as BLObjectCore).d);
    }
    switch (_kind) {
      case ArrayInternal.kKindU8:
        return blArrayInsertU8(this, index, item as int);
      case ArrayInternal.kKindU16:
        return blArrayInsertU16(this, index, item as int);
      case ArrayInternal.kKindU32:
        return blArrayInsertU32(this, index, item as int);
      case ArrayInternal.kKindU64:
        return blArrayInsertU64(this, index, item as int);
      case ArrayInternal.kKindF32:
        return blArrayInsertF32(this, index, item as double);
      case ArrayInternal.kKindF64:
        return blArrayInsertF64(this, index, item as double);
      default:
        return blArrayInsertItem(this, index, item as Uint8List);
    }
  }

  /// `insert(index, args...)`.
  BLResult insertV(int index, List<T> items) {
    if (items.length == 1) return insert(index, items[0]);
    final BLArrayDataOut out = BLArrayDataOut();
    final BLResult r = blArrayInsertOp(this, index, items.length, out);
    if (r != BLResultCode.kSuccess) return r;
    _copyToUninitialized(out.index, items);
    return BLResultCode.kSuccess;
  }

  BLResult insertData(int index, BLArrayView view) =>
      blArrayInsertData(this, index, view.data, view.index, view.size);

  /// `replace(index, item)`.
  BLResult replace(int index, T item) {
    if (_isObject) {
      return blArrayReplaceItem(this, index, (item as BLObjectCore).d);
    }
    switch (_kind) {
      case ArrayInternal.kKindU8:
        return blArrayReplaceU8(this, index, item as int);
      case ArrayInternal.kKindU16:
        return blArrayReplaceU16(this, index, item as int);
      case ArrayInternal.kKindU32:
        return blArrayReplaceU32(this, index, item as int);
      case ArrayInternal.kKindU64:
        return blArrayReplaceU64(this, index, item as int);
      case ArrayInternal.kKindF32:
        // NOTE: upstream has no `replace_item<float>` specialization, so
        // `float` goes through `bl_array_replace_item()`.
        return blArrayReplaceItem(this, index, _itemArg(item));
      case ArrayInternal.kKindF64:
        return blArrayReplaceF64(this, index, item as double);
      default:
        return blArrayReplaceItem(this, index, item as Uint8List);
    }
  }

  BLResult replaceData(BLRange range, BLArrayView view) => blArrayReplaceData(
      this, range.start, range.end, view.data, view.index, view.size);

  BLResult remove(int index) => blArrayRemoveIndex(this, index);

  BLResult removeRange(BLRange range) =>
      blArrayRemoveRange(this, range.start, range.end);

  bool equals(BLArray<T> other) => blArrayEquals(this, other);

  bool _itemEquals(int i, T item) {
    if (_isObject) {
      return blVarEqualsDetail(
          ArrayInternal.getObjects(this)[i]!, (item as BLObjectCore).d);
    }
    if (_kind == 0) {
      final Uint8List a = at(i) as Uint8List;
      final Uint8List b = item as Uint8List;
      for (int k = 0; k < itemSize; k++) {
        if (a[k] != b[k]) return false;
      }
      return true;
    }
    final T v = at(i);
    if (arrayType == BLObjectType.kArrayUInt8 ||
        arrayType == BLObjectType.kArrayUInt16 ||
        arrayType == BLObjectType.kArrayUInt32 ||
        arrayType == BLObjectType.kArrayInt8 ||
        arrayType == BLObjectType.kArrayInt16 ||
        arrayType == BLObjectType.kArrayInt32) {
      return v == item;
    }
    return v == item;
  }

  /// `index_of(item, from_index)`; returns [blSizeMax] when not found.
  int indexOf(T item, [int fromIndex = 0]) {
    final int iEnd = size;
    for (int i = fromIndex; i < iEnd; i++) {
      if (_itemEquals(i, item)) return i;
    }
    return blSizeMax;
  }

  /// `last_index_of(item)`; returns [blSizeMax] when not found.
  int lastIndexOf(T item, [int? fromIndex]) {
    int i = size - 1;
    if (i < 0) return blSizeMax;
    if (fromIndex != null && fromIndex >= 0 && fromIndex < i) i = fromIndex;
    while (i >= 0 && !_itemEquals(i, item)) {
      i--;
    }
    return i < 0 ? blSizeMax : i;
  }

  @override
  String toString() =>
      'BLArray(type=$arrayType, size=$size, capacity=$capacity)';
}
