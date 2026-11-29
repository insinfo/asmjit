// Port of blend2d/core/fontfeaturesettings.h, fontfeaturesettings_p.h and
// fontfeaturesettings.cpp (BLFontFeatureSettings).
//
// SSO representation is bit-exact with upstream (the 16-byte detail holds
// the bit features in `u32[0]`/`u32[1]`, the "fat" feature ids in `u32[2]`
// and their 4-bit values in the low 16 bits of the info word). Dynamic
// settings keep `BLFontFeatureItem` records (tag, value) in a `Uint32List`
// (2 words per item); impl sizes follow the 64-bit size model
// (`sizeof(BLFontFeatureSettingsImpl) == 24`, `sizeof(BLFontFeatureItem)
// == 8`).

import 'dart:typed_data';
import 'api.dart';

import '../support/bitops.dart';
import 'fonttagdata.dart' as ftd;
import 'fonttagset.dart';
import 'object.dart';
import 'result.dart';

/// `BL_FONT_FEATURE_INVALID_VALUE`.
const int blFontFeatureInvalidValue = 0xFFFFFFFF;

/// `BLFontFeatureItem`.
final class BLFontFeatureItem {
  int tag;
  int value;

  BLFontFeatureItem([this.tag = 0, this.value = 0]);

  void reset() {
    tag = 0;
    value = 0;
  }

  @override
  bool operator ==(Object other) =>
      other is BLFontFeatureItem && other.tag == tag && other.value == value;

  @override
  int get hashCode => Object.hash(tag, value);

  @override
  String toString() => 'BLFontFeatureItem(${tagToAscii(tag)}, $value)';
}

/// `BLFontFeatureSettingsView`.
final class BLFontFeatureSettingsView {
  /// Items as (tag, value) word pairs.
  Uint32List data = Uint32List(0);
  int size = 0;

  /// `sso_data[36]`.
  final Uint32List ssoData = Uint32List(BLFontFeatureSettings.kSSOCapacity * 2);

  bool get isEmpty => size == 0;

  BLFontFeatureItem operator [](int i) =>
      BLFontFeatureItem(data[i * 2], data[i * 2 + 1]);

  List<BLFontFeatureItem> toList() =>
      List<BLFontFeatureItem>.generate(size, (int i) => this[i]);
}

/// `BLFontFeatureSettingsImpl`.
final class BLFontFeatureSettingsImpl extends BLObjectImpl {
  /// Items as (tag, value) word pairs (`capacity * 2` words).
  Uint32List data = Uint32List(0);
  int size = 0;
  int capacity = 0;
}

/// `BLFontFeatureSettingsCore` / `BLFontFeatureSettings`.
final class BLFontFeatureSettings extends BLObjectCore {
  static const int kSSOCapacity = 36;

  static final int kSSOEmptySignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kFontFeatureSettings);

  BLFontFeatureSettings() {
    d.initStatic(BLObjectInfo(kSSOEmptySignature));
    d.u32[2] = 0xFFFFFFFF;
  }

  /// A view of the given detail.
  BLFontFeatureSettings.view(super.d) : super.view();

  /// `BLFontFeatureSettings(const BLFontFeatureSettings&)` - weak copy.
  BLFontFeatureSettings.from(BLFontFeatureSettings other) {
    blFontFeatureSettingsInitWeak(this, other);
  }

  /// `BLFontFeatureSettings(BLFontFeatureSettings&&)`.
  BLFontFeatureSettings.move(BLFontFeatureSettings other) {
    d.copyFrom(other.d);
    other.d.initStatic(BLObjectInfo(kSSOEmptySignature));
    other.d.u32[2] = 0xFFFFFFFF;
  }

  BLFontFeatureSettingsImpl get impl => d.impl! as BLFontFeatureSettingsImpl;

  BLResult reset() => blFontFeatureSettingsReset(this);

  BLResult clear() => blFontFeatureSettingsClear(this);

  BLResult shrink() => blFontFeatureSettingsShrink(this);

  void swap(BLFontFeatureSettings other) => d.swap(other.d);

  BLResult assignMove(BLFontFeatureSettings other) =>
      blFontFeatureSettingsAssignMove(this, other);

  BLResult assign(BLFontFeatureSettings other) =>
      blFontFeatureSettingsAssignWeak(this, other);

  bool get isEmpty => size == 0;

  int get size => d.sso ? d.info.aField : impl.size;

  int get capacity => d.sso ? kSSOCapacity : impl.capacity;

  BLResult getView(BLFontFeatureSettingsView out) =>
      blFontFeatureSettingsGetView(this, out);

  bool hasValue(int featureTag) =>
      blFontFeatureSettingsHasValue(this, featureTag);

  int getValue(int featureTag) =>
      blFontFeatureSettingsGetValue(this, featureTag);

  BLResult setValue(int featureTag, int value) =>
      blFontFeatureSettingsSetValue(this, featureTag, value);

  BLResult removeValue(int featureTag) =>
      blFontFeatureSettingsRemoveValue(this, featureTag);

  bool equals(BLFontFeatureSettings other) =>
      blFontFeatureSettingsEquals(this, other);

  @override
  bool operator ==(Object other) =>
      other is BLFontFeatureSettings && equals(other);

  @override
  int get hashCode => size;
}

// bl::FontFeatureSettingsInternal
// ===============================

const int _kImplStructSize = 24;
const int _kItemSize = 8;

int implSizeFromCapacity(int capacity) =>
    _kImplStructSize + capacity * _kItemSize;

int capacityFromImplSize(int implSize) =>
    (implSize - _kImplStructSize) ~/ _kItemSize;

BLFontFeatureSettingsImpl _getImpl(BLObjectCore self) =>
    self.d.impl! as BLFontFeatureSettingsImpl;

bool _isImplMutable(BLFontFeatureSettingsImpl impl) =>
    ObjectInternal.isImplMutable(impl);

BLResult _freeImpl(BLFontFeatureSettingsImpl impl) =>
    ObjectInternal.freeImpl(impl);

BLResult _releaseImplForce(BLFontFeatureSettingsImpl impl) =>
    ObjectInternal.derefImplAndTestForce(impl)
        ? _freeImpl(impl)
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
      ? _releaseImplForce(impl! as BLFontFeatureSettingsImpl)
      : BLResultCode.kSuccess;
}

const int _kSSOFatFeatureCount = 4;
const int _kSSOFatFeatureTagBitCount = 8;
const int _kSSOFatFeatureTagBitMask = (1 << _kSSOFatFeatureTagBitCount) - 1;
const int _kSSOFatFeatureValueBitCount = 4;
const int _kSSOFatFeatureValueBitMask = (1 << _kSSOFatFeatureValueBitCount) - 1;
const int _kSSOInvalidFatFeatureId = 0xFF;
const int _kSSOInvalidFatFeaturePattern = 0xFFFFFFFF;

bool _hasSSOBitTag(BLObjectCore self, int index) =>
    ((self.d.u32[0] >> index) & 0x1) != 0;

int _getSSOBitValue(BLObjectCore self, int index) =>
    (self.d.u32[1] >> index) & 0x1;

int _getSSOFatValue(BLObjectCore self, int index) =>
    (self.d.infoBits >> (index * _kSSOFatFeatureValueBitCount)) &
    _kSSOFatFeatureValueBitMask;

/// `find_sso_fat_tag()` - `indexOut[0]` receives the index.
bool _findSSOFatTag(BLObjectCore self, int featureId, List<int> indexOut) {
  int tags = self.d.u32[2];
  for (int index = 0;
      index < _kSSOFatFeatureCount;
      index++, tags >>= _kSSOFatFeatureTagBitCount) {
    final int id = tags & _kSSOFatFeatureTagBitMask;
    if (id == _kSSOInvalidFatFeatureId || id >= featureId) {
      indexOut[0] = index;
      return id == featureId;
    }
  }

  indexOut[0] = _kSSOFatFeatureCount;
  return false;
}

final List<int> _tmpIndex = <int>[0];

int _getSSOTagValue(BLObjectCore self, int featureTag,
    [int notFoundValue = blFontFeatureInvalidValue]) {
  assert(self.d.sso);

  final int featureId = ftd.featureTagToId(featureTag);
  if (featureId == ftd.kInvalidId) return notFoundValue;

  final ftd.FeatureInfo featureInfo = ftd.featureInfoTable(featureId);
  if (featureInfo.hasBitId) {
    final int featureBitId = featureInfo.bitId;
    if (!_hasSSOBitTag(self, featureBitId)) return notFoundValue;
    return _getSSOBitValue(self, featureBitId);
  } else {
    if (!_findSSOFatTag(self, featureId, _tmpIndex)) return notFoundValue;
    return _getSSOFatValue(self, _tmpIndex[0]);
  }
}

/// `lower_bound()` over (tag, value) pairs by tag.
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

int _getDynamicTagValue(BLObjectCore self, int featureTag,
    [int notFoundValue = blFontFeatureInvalidValue]) {
  final BLFontFeatureSettingsImpl selfImpl = _getImpl(self);
  final Uint32List data = selfImpl.data;
  final int size = selfImpl.size;

  final int index = _lowerBoundItems(data, size, featureTag);
  if (index < size && data[index * 2] == featureTag) {
    return data[index * 2 + 1];
  } else {
    return notFoundValue;
  }
}

/// `get_tag_value<kSSO>()`.
int getTagValue(BLObjectCore self, int featureTag, int notFoundValue) =>
    self.d.sso
        ? _getSSOTagValue(self, featureTag, notFoundValue)
        : _getDynamicTagValue(self, featureTag, notFoundValue);

/// `is_feature_enabled_for_plan<kSSO>()`.
bool isFeatureEnabledForPlan(BLObjectCore self, int featureTag) {
  final int featureId = ftd.featureTagToId(featureTag);
  final int featureInfoIndex =
      featureId < ftd.kFeatureIdCount ? featureId : ftd.kFeatureIdCount;
  final ftd.FeatureInfo featureInfo = ftd.featureInfoTable(featureInfoIndex);
  return getTagValue(self, featureTag, featureInfo.enabledByDefault) > 0;
}

BLResult _initSSO(BLObjectCore self, [int size = 0]) {
  self.d.initStatic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kFontFeatureSettings) |
          BLObjectInfo.packAbcp(size));
  self.d.u32[2] = _kSSOInvalidFatFeaturePattern;
  return BLResultCode.kSuccess;
}

int _getSSOSize(BLObjectCore self) => self.d.info.aField;

void _addSSOBitTag(BLObjectCore self, int index, int value) {
  final int bit = 1 << index;
  assert((self.d.u32[0] & bit) == 0);
  assert((self.d.u32[1] & bit) == 0);

  self.d.u32[0] |= bit;
  self.d.u32[1] |= value << index;
  self.d.infoBits += 1 << BLObjectInfoShift.kA;
}

void _updateSSOBitValue(BLObjectCore self, int index, int value) {
  final int bit = 1 << index;
  assert((self.d.u32[0] & bit) != 0);
  self.d.u32[1] = (self.d.u32[1] & ~bit) | (value << index);
}

void _removeSSOBitTag(BLObjectCore self, int index) {
  final int bit = 1 << index;
  assert(self.d.info.aField > 0);
  assert((self.d.u32[0] & bit) != 0);

  self.d.u32[0] &= ~bit;
  self.d.u32[1] &= ~bit;
  self.d.infoBits -= 1 << BLObjectInfoShift.kA;
}

void _addSSOFatTag(BLObjectCore self, int index, int featureId, int value) {
  assert(index < _kSSOFatFeatureCount);
  assert(featureId < _kSSOInvalidFatFeatureId);
  // Upstream asserts `value <= kSSOFatFeatureValueBitMask` (debug builds
  // only), but set_value() calls this for values up to
  // kSSOFatFeatureTagBitMask (255); release behavior is kept.

  const int kValueDataMask =
      (1 << (_kSSOFatFeatureCount * _kSSOFatFeatureValueBitCount)) - 1;

  final int tagOffset = index * _kSSOFatFeatureTagBitCount;
  final int valOffset = index * _kSSOFatFeatureValueBitCount;

  int tags = self.d.u32[2];
  int vals = self.d.infoBits & kValueDataMask;

  final int tagsLsbMask = (1 << tagOffset) - 1;
  final int valsLsbMask = (1 << valOffset) - 1;

  tags = ((tags & tagsLsbMask) |
          ((tags & ~tagsLsbMask) << _kSSOFatFeatureTagBitCount) |
          (featureId << tagOffset)) &
      0xFFFFFFFF;
  vals = ((vals & valsLsbMask) |
          ((vals & ~valsLsbMask) << _kSSOFatFeatureValueBitCount) |
          (value << valOffset)) &
      0xFFFFFFFF;

  self.d.u32[2] = tags;
  self.d.infoBits =
      (((self.d.infoBits & ~kValueDataMask) + (1 << BLObjectInfoShift.kA)) |
              (vals & kValueDataMask)) &
          0xFFFFFFFF;
}

void _updateSSOFatValue(BLObjectCore self, int index, int value) {
  assert(index < _kSSOFatFeatureCount);
  // Upstream asserts `value <= kSSOFatFeatureValueBitMask` (debug builds
  // only), but set_value() calls this for values up to
  // kSSOFatFeatureTagBitMask (255); release behavior is kept.

  final int valueOffset = index * _kSSOFatFeatureValueBitCount;
  final int mask = _kSSOFatFeatureValueBitMask << valueOffset;

  self.d.infoBits = (self.d.infoBits & ~mask) | (value << valueOffset);
}

void _removeSSOFatTag(BLObjectCore self, int index) {
  assert(self.d.info.aField > 0);
  assert(index < _kSSOFatFeatureCount);

  const int kValueDataMask =
      (1 << (_kSSOFatFeatureCount * _kSSOFatFeatureValueBitCount)) - 1;

  final int tagOffset = index * _kSSOFatFeatureTagBitCount;
  final int valOffset = index * _kSSOFatFeatureValueBitCount;

  int tags = self.d.u32[2];
  int vals = self.d.infoBits & kValueDataMask;

  final int tagsLsbMask = (1 << tagOffset) - 1;
  final int valsLsbMask = (1 << valOffset) - 1;

  tags = ((tags & tagsLsbMask) |
          ((tags >> _kSSOFatFeatureTagBitCount) & ~tagsLsbMask) |
          (_kSSOInvalidFatFeatureId <<
              ((_kSSOFatFeatureCount - 1) * _kSSOFatFeatureTagBitCount))) &
      0xFFFFFFFF;
  // Upstream masks the shifted values with `tags_lsb_mask` (not
  // `vals_lsb_mask`); kept as is.
  vals = (vals & valsLsbMask) |
      ((vals >> _kSSOFatFeatureValueBitCount) & ~tagsLsbMask & 0xFFFFFFFF);

  self.d.u32[2] = tags;
  self.d.infoBits =
      (((self.d.infoBits & ~kValueDataMask) - (1 << BLObjectInfoShift.kA)) |
              (vals & kValueDataMask)) &
          0xFFFFFFFF;
}

bool _canInsertSSOFatTag(BLObjectCore self) {
  final int lastId = self.d.u32[2] >>
      ((_kSSOFatFeatureCount - 1) * _kSSOFatFeatureTagBitCount);
  return lastId == _kSSOInvalidFatFeatureId;
}

bool _convertItemsToSSO(BLObjectCore self, Uint32List items, int size) {
  assert(size <= BLFontFeatureSettings.kSSOCapacity);

  final int infoBits =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kFontFeatureSettings) |
          BLObjectInfo.packAbcp(size);

  int bitTagIds = 0;
  int bitValues = 0;

  int fatIndex = 0;
  int fatTagIds = _kSSOInvalidFatFeaturePattern;
  int fatValues = infoBits;

  for (int i = 0; i < size; i++) {
    final int id = ftd.featureTagToId(items[i * 2]);
    final int value = items[i * 2 + 1];

    if (id == ftd.kInvalidId) return false;

    final ftd.FeatureInfo featureInfo = ftd.featureInfoTable(id);
    if (featureInfo.hasBitId) {
      if (value > 1) return false;

      final int bitId = featureInfo.bitId;
      bitTagIds |= 1 << bitId;
      bitValues |= value << bitId;
    } else {
      if (value > _kSSOFatFeatureValueBitMask ||
          fatIndex >= _kSSOFatFeatureCount) {
        return false;
      }

      fatTagIds ^= ((id ^ _kSSOInvalidFatFeatureId) <<
              (fatIndex * _kSSOFatFeatureTagBitCount)) &
          0xFFFFFFFF;
      fatValues |= value << (fatIndex * _kSSOFatFeatureValueBitCount);
      fatIndex++;
    }
  }

  self.d.impl = null;
  self.d.u32[0] = bitTagIds & 0xFFFFFFFF;
  self.d.u32[1] = bitValues & 0xFFFFFFFF;
  self.d.u32[2] = fatTagIds & 0xFFFFFFFF;
  self.d.u32[3] = fatValues & 0xFFFFFFFF;
  return true;
}

void _convertSSOToItems(BLObjectCore self, Uint32List items) {
  const int kDummyFatTagId = 0xFFFFFFFF;

  final int bitTagIds = self.d.u32[0];
  final int bitValues = self.d.u32[1];

  int fatTagIds = self.d.u32[2];
  int fatValues = self.d.infoBits;
  int fatFeatureTagId = fatTagIds & _kSSOFatFeatureTagBitMask;

  fatTagIds >>= _kSSOFatFeatureTagBitCount;
  fatTagIds |= _kSSOInvalidFatFeatureId <<
      ((_kSSOFatFeatureCount - 1) * _kSSOFatFeatureTagBitCount);

  if (fatFeatureTagId == _kSSOInvalidFatFeatureId) {
    fatFeatureTagId = kDummyFatTagId;
  }

  int p = 0;
  final BitIterator bitIterator =
      BitIterator(ParametrizedBitOps.lsb32, bitTagIds);
  while (bitIterator.hasNext()) {
    final int bitIndex = bitIterator.next();
    final int bitFeatureTagId = ftd.featureBitIdToFeatureId(bitIndex);

    while (bitFeatureTagId > fatFeatureTagId) {
      items[p++] = ftd.featureIdToTagTable[fatFeatureTagId];
      items[p++] = fatValues & _kSSOFatFeatureValueBitMask;

      fatFeatureTagId = fatTagIds & _kSSOFatFeatureTagBitMask;
      if (fatFeatureTagId == _kSSOInvalidFatFeatureId) {
        fatFeatureTagId = kDummyFatTagId;
      }

      fatTagIds >>= _kSSOFatFeatureTagBitCount;
      fatValues >>= _kSSOFatFeatureValueBitCount;
    }

    items[p++] = ftd.featureIdToTagTable[bitFeatureTagId];
    items[p++] = (bitValues >> bitIndex) & 0x1;
  }

  if (fatFeatureTagId == kDummyFatTagId) return;

  do {
    items[p++] = ftd.featureIdToTagTable[fatFeatureTagId];
    items[p++] = fatValues & _kSSOFatFeatureValueBitMask;

    fatFeatureTagId = fatTagIds & _kSSOFatFeatureTagBitMask;
    fatTagIds >>= _kSSOFatFeatureTagBitCount;
    fatValues >>= _kSSOFatFeatureValueBitCount;
  } while (fatFeatureTagId != _kSSOInvalidFatFeatureId);
}

int _expandImplSize(int implSize) => blObjectExpandImplSize(implSize);

BLResult _initDynamic(BLObjectCore self, int implSize, [int size = 0]) {
  final int info =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kFontFeatureSettings);
  final BLFontFeatureSettingsImpl impl = BLFontFeatureSettingsImpl();
  final BLResult r = blObjectAllocImpl(self, info, impl, implSize);
  if (r != BLResultCode.kSuccess) return r;

  impl.capacity = capacityFromImplSize(implSize);
  impl.data = Uint32List(impl.capacity * 2);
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

  _convertSSOToItems(BLObjectCore.view(sso), _getImpl(self).data);
  return BLResultCode.kSuccess;
}

BLResult _initDynamicFromData(
    BLObjectCore self, int implSize, Uint32List src, int size) {
  final BLResult r = _initDynamic(self, implSize, size);
  if (r != BLResultCode.kSuccess) return r;

  _getImpl(self).data.setRange(0, size * 2, src);
  return BLResultCode.kSuccess;
}

// bl::FontFeatureSettings - API
// =============================

BLResult blFontFeatureSettingsInit(BLObjectCore self) => _initSSO(self);

BLResult blFontFeatureSettingsInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontFeatureSettings);
  self.d.copyFrom(other.d);
  return _initSSO(other);
}

BLResult blFontFeatureSettingsInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontFeatureSettings);
  self.d.copyFrom(other.d);
  return _retainInstance(self);
}

BLResult blFontFeatureSettingsDestroy(BLObjectCore self) {
  assert(self.d.isFontFeatureSettings);
  return _releaseInstance(self);
}

BLResult blFontFeatureSettingsReset(BLObjectCore self) {
  assert(self.d.isFontFeatureSettings);
  _releaseInstance(self);
  return _initSSO(self);
}

BLResult blFontFeatureSettingsClear(BLObjectCore self) {
  assert(self.d.isFontFeatureSettings);

  if (self.d.sso) return _initSSO(self);

  final BLFontFeatureSettingsImpl selfImpl = _getImpl(self);
  if (_isImplMutable(selfImpl)) {
    selfImpl.size = 0;
    return BLResultCode.kSuccess;
  } else {
    _releaseInstance(self);
    return _initSSO(self);
  }
}

BLResult blFontFeatureSettingsShrink(BLObjectCore self) {
  assert(self.d.isFontFeatureSettings);

  if (self.d.sso) return BLResultCode.kSuccess;

  final BLFontFeatureSettingsImpl selfImpl = _getImpl(self);
  final Uint32List items = selfImpl.data;
  final int size = selfImpl.size;

  final BLObjectCore tmp = BLObjectCore();
  if (size <= BLFontFeatureSettings.kSSOCapacity &&
      _convertItemsToSSO(tmp, items, size)) {
    return _replaceInstance(self, tmp);
  }

  final int currentSize = implSizeFromCapacity(selfImpl.capacity);
  final int shrunkSize = implSizeFromCapacity(selfImpl.size);

  if (shrunkSize + blObjectImplAlignment > currentSize) {
    return BLResultCode.kSuccess;
  }

  final BLResult r = _initDynamicFromData(tmp, shrunkSize, items, size);
  if (r != BLResultCode.kSuccess) return r;
  return _replaceInstance(self, tmp);
}

BLResult blFontFeatureSettingsAssignMove(
    BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontFeatureSettings);
  assert(other.d.isFontFeatureSettings);

  final BLObjectCore tmp = BLObjectCore()..d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFontFeatureSettings].d);
  return _replaceInstance(self, tmp);
}

BLResult blFontFeatureSettingsAssignWeak(
    BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontFeatureSettings);
  assert(other.d.isFontFeatureSettings);

  _retainInstance(other);
  return _replaceInstance(self, other);
}

int blFontFeatureSettingsGetSize(BLObjectCore self) =>
    self.d.sso ? _getSSOSize(self) : _getImpl(self).size;

int blFontFeatureSettingsGetCapacity(BLObjectCore self) =>
    self.d.sso ? BLFontFeatureSettings.kSSOCapacity : _getImpl(self).capacity;

BLResult blFontFeatureSettingsGetView(
    BLObjectCore self, BLFontFeatureSettingsView out) {
  assert(self.d.isFontFeatureSettings);

  if (self.d.sso) {
    final Uint32List items = out.ssoData;
    final int size = _getSSOSize(self);

    out.data = items;
    out.size = size;

    if (size == 0) return BLResultCode.kSuccess;

    _convertSSOToItems(self, items);
    return BLResultCode.kSuccess;
  }

  final BLFontFeatureSettingsImpl selfImpl = _getImpl(self);
  out.data = selfImpl.data;
  out.size = selfImpl.size;
  return BLResultCode.kSuccess;
}

bool blFontFeatureSettingsHasValue(BLObjectCore self, int featureTag) {
  assert(self.d.isFontFeatureSettings);

  if (self.d.sso) {
    final int id = ftd.featureTagToId(featureTag);
    if (id == ftd.kInvalidId) return false;

    final ftd.FeatureInfo featureInfo = ftd.featureInfoTable(id);
    if (featureInfo.hasBitId) {
      return _hasSSOBitTag(self, featureInfo.bitId);
    } else {
      // Upstream passes `feature_info.bit_id` (63 here) instead of the
      // feature id; kept as is.
      return _findSSOFatTag(self, featureInfo.bitId, _tmpIndex);
    }
  }

  final BLFontFeatureSettingsImpl selfImpl = _getImpl(self);
  final Uint32List data = selfImpl.data;
  final int size = selfImpl.size;

  final int index = _lowerBoundItems(data, size, featureTag);
  return index < size && data[index * 2] == featureTag;
}

int blFontFeatureSettingsGetValue(BLObjectCore self, int featureTag) {
  assert(self.d.isFontFeatureSettings);

  if (self.d.sso) {
    return _getSSOTagValue(self, featureTag);
  } else {
    return _getDynamicTagValue(self, featureTag);
  }
}

BLResult blFontFeatureSettingsSetValue(
    BLObjectCore self, int featureTag, int value) {
  assert(self.d.isFontFeatureSettings);

  if (value > 65535) return blMakeError(BLResultCode.kErrorInvalidValue);

  final int featureId = ftd.featureTagToId(featureTag);
  bool canModify = true;

  if (self.d.sso) {
    // Update the SSO representation if the `featureTag` is known and the
    // value is valid.
    final int size = _getSSOSize(self);

    if (featureId != ftd.kInvalidId) {
      final ftd.FeatureInfo featureInfo = ftd.featureInfoTable(featureId);

      if (featureInfo.hasBitId) {
        // Features that have assigned bit-id only support values 0 or 1.
        if (value > 1) return blMakeError(BLResultCode.kErrorInvalidValue);

        final int featureBitId = featureInfo.bitId;
        if (_hasSSOBitTag(self, featureBitId)) {
          _updateSSOBitValue(self, featureBitId, value);
          return BLResultCode.kSuccess;
        } else {
          _addSSOBitTag(self, featureBitId, value);
          return BLResultCode.kSuccess;
        }
      } else if (value <= _kSSOFatFeatureTagBitMask) {
        if (_findSSOFatTag(self, featureId, _tmpIndex)) {
          _updateSSOFatValue(self, _tmpIndex[0], value);
          return BLResultCode.kSuccess;
        } else if (_canInsertSSOFatTag(self)) {
          _addSSOFatTag(self, _tmpIndex[0], featureId, value);
          return BLResultCode.kSuccess;
        }
      }
    } else {
      if (!isValidTag(featureTag)) {
        return blMakeError(BLResultCode.kErrorInvalidValue);
      }
    }

    // Turn the SSO settings to dynamic settings, because some (or multiple)
    // properties below doesn't allow to use SSO representation.
    final int implSize = blObjectAlignImplSize(
        implSizeFromCapacity(size + 1 > 4 ? size + 1 : 4));
    final BLObjectCore tmp = BLObjectCore();
    final BLResult r = _initDynamicFromSSO(tmp, implSize, self);
    if (r != BLResultCode.kSuccess) return r;

    self.d.copyFrom(tmp.d);
  } else {
    if (!isValidTag(featureTag)) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    canModify = _isImplMutable(_getImpl(self));
  }

  // Dynamic Representation
  // ----------------------

  final BLFontFeatureSettingsImpl selfImpl = _getImpl(self);
  final Uint32List items = selfImpl.data;
  final int size = selfImpl.size;

  final int index = _lowerBoundItems(items, size, featureTag);

  // Overwrite the value if `featureTag` is already in the settings.
  if (index < size && items[index * 2] == featureTag) {
    if (items[index * 2 + 1] == value) return BLResultCode.kSuccess;

    if (canModify) {
      items[index * 2 + 1] = value;
      return BLResultCode.kSuccess;
    } else {
      final BLObjectCore tmp = BLObjectCore();
      final BLResult r =
          _initDynamicFromData(tmp, implSizeFromCapacity(size), items, size);
      if (r != BLResultCode.kSuccess) return r;

      _getImpl(tmp).data[index * 2 + 1] = value;
      return _replaceInstance(self, tmp);
    }
  }

  if (!isValidTag(featureTag)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  // Insert a new tag/value pair if `featureTag` is not in the settings.
  final int nTagsAfterIndex = size - index;
  if (canModify && selfImpl.capacity > size) {
    items.setRange(
        (index + 1) * 2, (index + 1 + nTagsAfterIndex) * 2, items, index * 2);
    items[index * 2] = featureTag;
    items[index * 2 + 1] = value;
    selfImpl.size = size + 1;
    return BLResultCode.kSuccess;
  } else {
    final BLObjectCore tmp = BLObjectCore();
    final BLResult r = _initDynamic(
        tmp, _expandImplSize(implSizeFromCapacity(size + 1)), size + 1);
    if (r != BLResultCode.kSuccess) return r;

    final Uint32List dst = _getImpl(tmp).data;
    dst.setRange(0, index * 2, items);
    dst[index * 2] = featureTag;
    dst[index * 2 + 1] = value;
    dst.setRange(
        (index + 1) * 2, (index + 1 + nTagsAfterIndex) * 2, items, index * 2);

    return _replaceInstance(self, tmp);
  }
}

BLResult blFontFeatureSettingsRemoveValue(BLObjectCore self, int featureTag) {
  assert(self.d.isFontFeatureSettings);

  if (self.d.sso) {
    final int featureId = ftd.featureTagToId(featureTag);
    if (featureId == ftd.kInvalidId) return BLResultCode.kSuccess;

    final ftd.FeatureInfo featureInfo = ftd.featureInfoTable(featureId);
    if (featureInfo.hasBitId) {
      final int featureBitId = featureInfo.bitId;
      if (!_hasSSOBitTag(self, featureBitId)) return BLResultCode.kSuccess;

      _removeSSOBitTag(self, featureBitId);
      return BLResultCode.kSuccess;
    } else {
      if (!_findSSOFatTag(self, featureId, _tmpIndex)) {
        return BLResultCode.kSuccess;
      }

      _removeSSOFatTag(self, _tmpIndex[0]);
      return BLResultCode.kSuccess;
    }
  }

  final BLFontFeatureSettingsImpl selfImpl = _getImpl(self);
  final Uint32List items = selfImpl.data;
  final int size = selfImpl.size;

  final int index = _lowerBoundItems(items, size, featureTag);
  if (index >= size || items[index * 2] != featureTag) {
    return BLResultCode.kSuccess;
  }

  if (_isImplMutable(selfImpl)) {
    selfImpl.size = size - 1;
    items.setRange(index * 2, (size - 1) * 2, items, (index + 1) * 2);
    return BLResultCode.kSuccess;
  } else {
    final BLObjectCore tmp = BLObjectCore();
    final BLResult r = _initDynamic(
        tmp, _expandImplSize(implSizeFromCapacity(size - 1)), size - 1);
    if (r != BLResultCode.kSuccess) return r;

    final Uint32List dst = _getImpl(tmp).data;
    dst.setRange(0, index * 2, items);
    dst.setRange(index * 2, (size - 1) * 2, items, (index + 1) * 2);

    return _replaceInstance(self, tmp);
  }
}

bool blFontFeatureSettingsEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isFontFeatureSettings);
  assert(b.d.isFontFeatureSettings);

  if (a.d.equals(b.d)) return true;

  if (a.d.sso == b.d.sso) {
    // Both are SSO: they must be binary equal, if not, they are not equal.
    if (a.d.sso) return false;

    // Both are dynamic.
    final BLFontFeatureSettingsImpl aImpl = _getImpl(a);
    final BLFontFeatureSettingsImpl bImpl = _getImpl(b);

    final int size = aImpl.size;
    if (size != bImpl.size) return false;

    for (int i = 0; i < size * 2; i++) {
      if (aImpl.data[i] != bImpl.data[i]) return false;
    }
    return true;
  } else {
    // One is SSO and one is dynamic, make `a` the SSO one.
    if (b.d.sso) {
      final BLObjectCore t = a;
      a = b;
      b = t;
    }

    final BLFontFeatureSettingsImpl bImpl = _getImpl(b);
    final int size = _getSSOSize(a);

    if (size != bImpl.size) return false;

    final BLObjectCore bSSO = BLObjectCore();
    final Uint32List bItems = bImpl.data;

    assert(size <= BLFontFeatureSettings.kSSOCapacity);
    if (!_convertItemsToSSO(bSSO, bItems, size)) return false;

    return a.d.equals(bSSO.d);
  }
}

/// `bl_font_feature_settings_rt_init()`.
void blFontFeatureSettingsRtInit(Object? rt) {
  _initSSO(blObjectDefaultsRaw[BLObjectType.kFontFeatureSettings]);
}
