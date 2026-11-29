// Port of blend2d/core/fontvariationsettings.h, fontvariationsettings_p.h
// and fontvariationsettings.cpp (BLFontVariationSettings).
//
// SSO representation is bit-exact with upstream (up to 3 float32 values in
// the first 12 bytes of the detail, 5-bit variation ids packed in the info
// word). Dynamic settings keep `BLFontVariationItem` records (tag, float32
// value) as word pairs in a `Uint32List` with a `Float32List` view of the
// same buffer; impl sizes follow the 64-bit size model.

import 'dart:typed_data';
import 'api.dart';

import '../support/math.dart';
import 'fonttagdata.dart' as ftd;
import 'fonttagset.dart';
import 'object.dart';
import 'result.dart';

/// `BLFontVariationItem`.
final class BLFontVariationItem {
  int tag;
  double value;

  BLFontVariationItem([this.tag = 0, this.value = 0.0]);

  @override
  String toString() => 'BLFontVariationItem(${tagToAscii(tag)}, $value)';
}

/// `BLFontVariationSettingsView`.
final class BLFontVariationSettingsView {
  /// Items as (tag, float32 bits) word pairs.
  Uint32List data = Uint32List(0);
  int size = 0;

  /// `sso_data[3]`.
  final Uint32List ssoData =
      Uint32List(BLFontVariationSettings.kSSOCapacity * 2);

  bool get isEmpty => size == 0;

  BLFontVariationItem operator [](int i) => BLFontVariationItem(data[i * 2],
      Float32List.view(data.buffer, data.offsetInBytes)[i * 2 + 1]);
}

/// `BLFontVariationSettingsImpl`.
final class BLFontVariationSettingsImpl extends BLObjectImpl {
  /// Items as (tag, float32 bits) word pairs.
  Uint32List data = Uint32List(0);

  /// Float32 view of [data] (values at odd indexes).
  Float32List values = Float32List(0);
  int size = 0;
  int capacity = 0;
}

/// `BLFontVariationSettingsCore` / `BLFontVariationSettings`.
final class BLFontVariationSettings extends BLObjectCore {
  static const int kSSOCapacity = 3;

  static final int kSSOEmptySignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kFontVariationSettings);

  BLFontVariationSettings() {
    d.initStatic(BLObjectInfo(kSSOEmptySignature));
  }

  BLFontVariationSettings.view(super.d) : super.view();

  BLFontVariationSettings.from(BLFontVariationSettings other) {
    blFontVariationSettingsInitWeak(this, other);
  }

  BLFontVariationSettings.move(BLFontVariationSettings other) {
    d.copyFrom(other.d);
    other.d.initStatic(BLObjectInfo(kSSOEmptySignature));
  }

  BLFontVariationSettingsImpl get impl =>
      d.impl! as BLFontVariationSettingsImpl;

  BLResult reset() => blFontVariationSettingsReset(this);
  BLResult clear() => blFontVariationSettingsClear(this);
  BLResult shrink() => blFontVariationSettingsShrink(this);
  void swap(BLFontVariationSettings other) => d.swap(other.d);

  BLResult assignMove(BLFontVariationSettings other) =>
      blFontVariationSettingsAssignMove(this, other);

  BLResult assign(BLFontVariationSettings other) =>
      blFontVariationSettingsAssignWeak(this, other);

  bool get isEmpty => size == 0;
  int get size => d.sso ? d.info.aField : impl.size;
  int get capacity => d.sso ? kSSOCapacity : impl.capacity;

  BLResult getView(BLFontVariationSettingsView out) =>
      blFontVariationSettingsGetView(this, out);

  bool hasValue(int variationTag) =>
      blFontVariationSettingsHasValue(this, variationTag);

  double getValue(int variationTag) =>
      blFontVariationSettingsGetValue(this, variationTag);

  BLResult setValue(int variationTag, double value) =>
      blFontVariationSettingsSetValue(this, variationTag, value);

  BLResult removeValue(int variationTag) =>
      blFontVariationSettingsRemoveValue(this, variationTag);

  bool equals(BLFontVariationSettings other) =>
      blFontVariationSettingsEquals(this, other);

  @override
  bool operator ==(Object other) =>
      other is BLFontVariationSettings && equals(other);

  @override
  int get hashCode => size;
}

// bl::FontVariationSettingsInternal
// =================================

const int _kImplStructSize = 24;
const int _kItemSize = 8;

int _implSizeFromCapacity(int capacity) =>
    _kImplStructSize + capacity * _kItemSize;

int _capacityFromImplSize(int implSize) =>
    (implSize - _kImplStructSize) ~/ _kItemSize;

BLFontVariationSettingsImpl _getImpl(BLObjectCore self) =>
    self.d.impl! as BLFontVariationSettingsImpl;

bool _isImplMutable(BLFontVariationSettingsImpl impl) =>
    ObjectInternal.isImplMutable(impl);

BLResult _releaseImplForce(BLFontVariationSettingsImpl impl) =>
    ObjectInternal.derefImplAndTestForce(impl)
        ? ObjectInternal.freeImpl(impl)
        : BLResultCode.kSuccess;

BLResult _retainInstance(BLObjectCore self, [int n = 1]) =>
    ObjectInternal.retainInstance(self, n);

BLResult _releaseInstance(BLObjectCore self) => self.d.info.isRefCountedObject
    ? _releaseImplForce(_getImpl(self))
    : BLResultCode.kSuccess;

BLResult _replaceInstance(BLObjectCore self, BLObjectCore other) {
  final BLObjectImpl? impl = self.d.impl;
  final BLObjectInfo info = self.d.info;
  self.d.copyFrom(other.d);
  return info.isRefCountedObject
      ? _releaseImplForce(impl! as BLFontVariationSettingsImpl)
      : BLResultCode.kSuccess;
}

const int _kSSOSizeIncrement = 1 << BLObjectInfoShift.kA;
const int _kSSOTagBitSize = 5;
const int _kSSOTagBitMask = (1 << _kSSOTagBitSize) - 1;

BLResult _initSSO(BLObjectCore self, [int size = 0]) {
  self.d.initStatic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kFontVariationSettings) |
          BLObjectInfo.packAbcp(size));
  return BLResultCode.kSuccess;
}

int _getSSOSize(BLObjectCore self) => self.d.info.aField;

/// `find_sso_tag()` - `indexOut[0]` receives the index.
bool _findSSOTag(BLObjectCore self, int id, List<int> indexOut) {
  int ssoBits = self.d.infoBits;
  final int size = _getSSOSize(self);

  int i = 0;
  for (i = 0; i < size; i++, ssoBits >>= _kSSOTagBitSize) {
    final int ssoId = ssoBits & _kSSOTagBitMask;
    if (ssoId < id) continue;

    indexOut[0] = i;
    return id == ssoId;
  }

  indexOut[0] = i;
  return false;
}

bool _convertItemsToSSO(BLObjectCore dst, Uint32List items, int size) {
  assert(size <= BLFontVariationSettings.kSSOCapacity);
  _initSSO(dst, size);

  int idShift = 0;
  int ssoBits = 0;

  for (int i = 0; i < size; i++, idShift += _kSSOTagBitSize) {
    final int id = ftd.variationTagToId(items[i * 2]);
    if (id == ftd.kInvalidId) return false;

    ssoBits |= id << idShift;
    dst.d.u32[i] = items[i * 2 + 1];
  }

  dst.d.infoBits |= ssoBits;
  return true;
}

void _allocItems(BLFontVariationSettingsImpl impl, int capacity) {
  impl.data = Uint32List(capacity * 2);
  impl.values = Float32List.view(impl.data.buffer);
}

BLResult _initDynamic(BLObjectCore self, int implSize, [int size = 0]) {
  final int info =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kFontVariationSettings);
  final BLFontVariationSettingsImpl impl = BLFontVariationSettingsImpl();
  final BLResult r = blObjectAllocImpl(self, info, impl, implSize);
  if (r != BLResultCode.kSuccess) return r;

  impl.capacity = _capacityFromImplSize(implSize);
  _allocItems(impl, impl.capacity);
  impl.size = size;
  assert(size <= impl.capacity);
  return BLResultCode.kSuccess;
}

BLResult _initDynamicFromSSO(
    BLObjectCore self, int implSize, BLObjectCore ssoMap) {
  final int size = _getSSOSize(ssoMap);
  final BLObjectDetail sso = ssoMap.d.clone();

  final BLResult r = _initDynamic(self, implSize, size);
  if (r != BLResultCode.kSuccess) return r;

  final Uint32List items = _getImpl(self).data;
  int ssoBits = sso.infoBits;
  for (int i = 0; i < size; i++, ssoBits >>= _kSSOTagBitSize) {
    items[i * 2] = ftd.variationIdToTagTable[ssoBits & _kSSOTagBitMask];
    items[i * 2 + 1] = sso.u32[i];
  }

  return BLResultCode.kSuccess;
}

BLResult _initDynamicFromData(
    BLObjectCore self, int implSize, Uint32List src, int size) {
  final BLResult r = _initDynamic(self, implSize, size);
  if (r != BLResultCode.kSuccess) return r;

  _getImpl(self).data.setRange(0, size * 2, src);
  return BLResultCode.kSuccess;
}

int _lowerBoundItems(Uint32List data, int size, int tag) {
  int index = 0;
  int n = size;
  while (n != 0) {
    final int half = n ~/ 2;
    int middle = index + half;
    final bool b = data[middle * 2] < tag;
    n -= half + (b ? 1 : 0);
    middle++;
    if (b) {
      index = middle;
    } else {
      n = half;
    }
  }
  return index;
}

int _f32Bits(double v) {
  final ByteData b = ByteData(4)..setFloat32(0, v, Endian.little);
  return b.getUint32(0, Endian.little);
}

final List<int> _tmpIndex = <int>[0];

// bl::FontVariationSettings - API
// ===============================

BLResult blFontVariationSettingsInit(BLObjectCore self) => _initSSO(self);

BLResult blFontVariationSettingsInitMove(
    BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontVariationSettings);
  self.d.copyFrom(other.d);
  return _initSSO(other);
}

BLResult blFontVariationSettingsInitWeak(
    BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontVariationSettings);
  self.d.copyFrom(other.d);
  return _retainInstance(self);
}

BLResult blFontVariationSettingsDestroy(BLObjectCore self) =>
    _releaseInstance(self);

BLResult blFontVariationSettingsReset(BLObjectCore self) {
  assert(self.d.isFontVariationSettings);
  _releaseInstance(self);
  return _initSSO(self);
}

BLResult blFontVariationSettingsClear(BLObjectCore self) {
  assert(self.d.isFontVariationSettings);

  if (self.d.sso) return _initSSO(self);

  final BLFontVariationSettingsImpl selfImpl = _getImpl(self);
  if (_isImplMutable(selfImpl)) {
    selfImpl.size = 0;
    return BLResultCode.kSuccess;
  } else {
    _releaseInstance(self);
    return _initSSO(self);
  }
}

BLResult blFontVariationSettingsShrink(BLObjectCore self) {
  assert(self.d.isFontVariationSettings);

  if (self.d.sso) return BLResultCode.kSuccess;

  final BLFontVariationSettingsImpl selfImpl = _getImpl(self);
  final Uint32List items = selfImpl.data;
  final int size = selfImpl.size;

  final BLObjectCore tmp = BLObjectCore();
  if (size <= BLFontVariationSettings.kSSOCapacity &&
      _convertItemsToSSO(tmp, items, size)) {
    return _replaceInstance(self, tmp);
  }

  final int currentSize = _implSizeFromCapacity(selfImpl.capacity);
  final int shrunkSize = _implSizeFromCapacity(selfImpl.size);

  if (shrunkSize + blObjectImplAlignment > currentSize) {
    return BLResultCode.kSuccess;
  }

  final BLResult r = _initDynamicFromData(tmp, shrunkSize, items, size);
  if (r != BLResultCode.kSuccess) return r;
  return _replaceInstance(self, tmp);
}

BLResult blFontVariationSettingsAssignMove(
    BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontVariationSettings);
  assert(other.d.isFontVariationSettings);

  final BLObjectCore tmp = BLObjectCore()..d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFontVariationSettings].d);
  return _replaceInstance(self, tmp);
}

BLResult blFontVariationSettingsAssignWeak(
    BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontVariationSettings);
  assert(other.d.isFontVariationSettings);

  _retainInstance(other);
  return _replaceInstance(self, other);
}

int blFontVariationSettingsGetSize(BLObjectCore self) =>
    self.d.sso ? _getSSOSize(self) : _getImpl(self).size;

int blFontVariationSettingsGetCapacity(BLObjectCore self) =>
    self.d.sso ? BLFontVariationSettings.kSSOCapacity : _getImpl(self).capacity;

BLResult blFontVariationSettingsGetView(
    BLObjectCore self, BLFontVariationSettingsView out) {
  assert(self.d.isFontVariationSettings);

  if (self.d.sso) {
    final Uint32List items = out.ssoData;
    final int size = _getSSOSize(self);
    int ssoBits = self.d.infoBits;

    out.data = items;
    out.size = size;

    for (int i = 0; i < size; i++, ssoBits >>= _kSSOTagBitSize) {
      items[i * 2] = ftd.variationIdToTagTable[ssoBits & _kSSOTagBitMask];
      items[i * 2 + 1] = self.d.u32[i];
    }
    return BLResultCode.kSuccess;
  }

  final BLFontVariationSettingsImpl selfImpl = _getImpl(self);
  out.data = selfImpl.data;
  out.size = selfImpl.size;
  return BLResultCode.kSuccess;
}

bool blFontVariationSettingsHasValue(BLObjectCore self, int variationTag) {
  assert(self.d.isFontVariationSettings);

  if (self.d.sso) {
    final int id = ftd.variationTagToId(variationTag);
    if (id == ftd.kInvalidId) return false;
    return _findSSOTag(self, id, _tmpIndex);
  }

  final BLFontVariationSettingsImpl selfImpl = _getImpl(self);
  final Uint32List data = selfImpl.data;
  final int size = selfImpl.size;

  final int index = _lowerBoundItems(data, size, variationTag);
  return index < size && data[index * 2] == variationTag;
}

double blFontVariationSettingsGetValue(BLObjectCore self, int variationTag) {
  assert(self.d.isFontVariationSettings);

  if (self.d.sso) {
    final int id = ftd.variationTagToId(variationTag);
    if (id == ftd.kInvalidId) return Math.nan;

    if (_findSSOTag(self, id, _tmpIndex)) {
      return self.d.f32(_tmpIndex[0]);
    } else {
      return Math.nan;
    }
  }

  final BLFontVariationSettingsImpl selfImpl = _getImpl(self);
  final Uint32List data = selfImpl.data;
  final int size = selfImpl.size;

  final int index = _lowerBoundItems(data, size, variationTag);
  if (index < size && data[index * 2] == variationTag) {
    return selfImpl.values[index * 2 + 1];
  } else {
    return Math.nan;
  }
}

BLResult blFontVariationSettingsSetValue(
    BLObjectCore self, int variationTag, double value) {
  assert(self.d.isFontVariationSettings);

  // The value is a float upstream.
  value = Math.f32(value);

  if (value > 65535) return blMakeError(BLResultCode.kErrorInvalidValue);

  bool canModify = true;

  if (self.d.sso) {
    final int size = _getSSOSize(self);

    if (value <= 1) {
      final int id = ftd.variationTagToId(variationTag);
      if (id != ftd.kInvalidId) {
        if (_findSSOTag(self, id, _tmpIndex)) {
          self.d.setF32(_tmpIndex[0], value);
          return BLResultCode.kSuccess;
        }

        final int index = _tmpIndex[0];
        if (size < BLFontVariationSettings.kSSOCapacity) {
          final int nTagsAfterIndex = size - index;
          for (int i = nTagsAfterIndex - 1; i >= 0; i--) {
            self.d.u32[index + 1 + i] = self.d.u32[index + i];
          }
          self.d.setF32(index, value);

          final int ssoBits =
              (self.d.infoBits + _kSSOSizeIncrement) & 0xFFFFFFFF;
          final int bitIndex = index * _kSSOTagBitSize;
          final int tagsAfterIndexMask =
              (((1 << (nTagsAfterIndex * _kSSOTagBitSize)) - 1) << bitIndex) &
                  0xFFFFFFFF;

          self.d.infoBits = ((ssoBits & ~tagsAfterIndexMask) |
                  ((ssoBits & tagsAfterIndexMask) << _kSSOTagBitSize) |
                  (id << bitIndex)) &
              0xFFFFFFFF;
          return BLResultCode.kSuccess;
        }
      } else {
        if (!isValidTag(variationTag)) {
          return blMakeError(BLResultCode.kErrorInvalidValue);
        }
      }
    }

    final int implSize = blObjectAlignImplSize(
        _implSizeFromCapacity(size + 1 > 4 ? size + 1 : 4));
    final BLObjectCore tmp = BLObjectCore();
    final BLResult r = _initDynamicFromSSO(tmp, implSize, self);
    if (r != BLResultCode.kSuccess) return r;

    self.d.copyFrom(tmp.d);
  } else {
    if (!isValidTag(variationTag)) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    canModify = _isImplMutable(_getImpl(self));
  }

  final BLFontVariationSettingsImpl selfImpl = _getImpl(self);
  final Uint32List items = selfImpl.data;
  final int size = selfImpl.size;
  final int valueBits = _f32Bits(value);

  final int index = _lowerBoundItems(items, size, variationTag);

  if (index < size && items[index * 2] == variationTag) {
    if (selfImpl.values[index * 2 + 1] == value) return BLResultCode.kSuccess;

    if (canModify) {
      items[index * 2 + 1] = valueBits;
      return BLResultCode.kSuccess;
    } else {
      final BLObjectCore tmp = BLObjectCore();
      final BLResult r =
          _initDynamicFromData(tmp, _implSizeFromCapacity(size), items, size);
      if (r != BLResultCode.kSuccess) return r;

      _getImpl(tmp).data[index * 2 + 1] = valueBits;
      return _replaceInstance(self, tmp);
    }
  }

  if (!isValidTag(variationTag)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final int nTagsAfterIndex = size - index;
  if (canModify && selfImpl.capacity > size) {
    items.setRange(
        (index + 1) * 2, (index + 1 + nTagsAfterIndex) * 2, items, index * 2);
    items[index * 2] = variationTag;
    items[index * 2 + 1] = valueBits;
    selfImpl.size = size + 1;
    return BLResultCode.kSuccess;
  } else {
    final BLObjectCore tmp = BLObjectCore();
    final BLResult r = _initDynamic(
        tmp, blObjectExpandImplSize(_implSizeFromCapacity(size + 1)), size + 1);
    if (r != BLResultCode.kSuccess) return r;

    final Uint32List dst = _getImpl(tmp).data;
    dst.setRange(0, index * 2, items);
    dst[index * 2] = variationTag;
    dst[index * 2 + 1] = valueBits;
    dst.setRange(
        (index + 1) * 2, (index + 1 + nTagsAfterIndex) * 2, items, index * 2);

    return _replaceInstance(self, tmp);
  }
}

BLResult blFontVariationSettingsRemoveValue(
    BLObjectCore self, int variationTag) {
  assert(self.d.isFontVariationSettings);

  if (self.d.sso) {
    final int id = ftd.variationTagToId(variationTag);
    if (id == ftd.kInvalidId) return BLResultCode.kSuccess;

    final int size = _getSSOSize(self);
    if (!_findSSOTag(self, id, _tmpIndex)) return BLResultCode.kSuccess;
    final int index = _tmpIndex[0];

    // Upstream copies `sso_values[i + 1]` for `i < size`, which reads the
    // info word (as a float) when `size == 3`; kept as is.
    int i = index;
    while (i < size) {
      self.d.u32[i] = self.d.u32[i + 1];
      i++;
    }
    self.d.setF32(size - 1, 0.0);

    final int ssoBits = self.d.infoBits;
    final int bitIndex = index * _kSSOTagBitSize;
    final int tagsToShift = size - index - 1;
    final int remainingKeysAfterIndexMask =
        (((1 << (tagsToShift * _kSSOTagBitSize)) - 1) <<
                (bitIndex + _kSSOTagBitSize)) &
            0xFFFFFFFF;

    self.d.infoBits = ((ssoBits &
                ~(BLObjectInfoBits.kAMask |
                    remainingKeysAfterIndexMask |
                    (_kSSOTagBitMask << bitIndex))) |
            ((ssoBits & remainingKeysAfterIndexMask) >> _kSSOTagBitSize) |
            ((size - 1) << BLObjectInfoShift.kA)) &
        0xFFFFFFFF;
    return BLResultCode.kSuccess;
  }

  final BLFontVariationSettingsImpl selfImpl = _getImpl(self);
  final Uint32List items = selfImpl.data;
  final int size = selfImpl.size;

  final int index = _lowerBoundItems(items, size, variationTag);
  if (index >= size || items[index * 2] != variationTag) {
    return BLResultCode.kSuccess;
  }

  if (_isImplMutable(selfImpl)) {
    selfImpl.size = size - 1;
    items.setRange(index * 2, (size - 1) * 2, items, (index + 1) * 2);
    return BLResultCode.kSuccess;
  } else {
    final BLObjectCore tmp = BLObjectCore();
    final BLResult r = _initDynamic(
        tmp, blObjectExpandImplSize(_implSizeFromCapacity(size - 1)), size - 1);
    if (r != BLResultCode.kSuccess) return r;

    final Uint32List dst = _getImpl(tmp).data;
    dst.setRange(0, index * 2, items);
    dst.setRange(index * 2, (size - 1) * 2, items, (index + 1) * 2);
    return _replaceInstance(self, tmp);
  }
}

bool blFontVariationSettingsEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isFontVariationSettings);
  assert(b.d.isFontVariationSettings);

  if (a.d.equals(b.d)) return true;

  if (a.d.sso == b.d.sso) {
    if (a.d.sso) return false;

    final BLFontVariationSettingsImpl aImpl = _getImpl(a);
    final BLFontVariationSettingsImpl bImpl = _getImpl(b);

    final int size = aImpl.size;
    if (size != bImpl.size) return false;

    for (int i = 0; i < size * 2; i++) {
      if (aImpl.data[i] != bImpl.data[i]) return false;
    }
    return true;
  } else {
    if (b.d.sso) {
      final BLObjectCore t = a;
      a = b;
      b = t;
    }

    final BLFontVariationSettingsImpl bImpl = _getImpl(b);
    final int size = _getSSOSize(a);

    if (size != bImpl.size) return false;

    int aBits = a.d.infoBits;
    for (int i = 0; i < size; i++, aBits >>= _kSSOTagBitSize) {
      final int aTag = ftd.variationIdToTagTable[aBits & _kSSOTagBitMask];
      final double aValue = a.d.f32(i);

      if (bImpl.data[i * 2] != aTag || bImpl.values[i * 2 + 1] != aValue) {
        return false;
      }
    }

    return true;
  }
}

/// `bl_font_variation_settings_rt_init()`.
void blFontVariationSettingsRtInit(Object? rt) {
  blObjectDefaultsRaw[BLObjectType.kFontVariationSettings].d.initStatic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kFontVariationSettings));
}
