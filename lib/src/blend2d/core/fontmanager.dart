// Port of blend2d/core/fontmanager.h, fontmanager_p.h and fontmanager.cpp
// (BLFontManager, BLFontQueryProperties).
//
// - The families map is a [ArenaHashMap] (support/arenahashmap.dart) with
//   the same bucket/chain order as upstream, which decides how lookups visit
//   families whose names differ only in case.
// - Upstream guards the impl with a `BLSharedMutex`; Dart objects aren't
//   shared between isolates, so there is no lock. The arena allocator only
//   provides the map nodes upstream (its out-of-memory paths can't happen in
//   Dart).
// - Names are passed as UTF-8 bytes plus a size (`blSizeMax` means "up to
//   the first NUL byte", upstream's `SIZE_MAX` + `strlen()`); [BLFontManager]
//   methods take Dart strings and encode them as UTF-8.
// - `bl_font_manager_has_face()` and `bl_font_manager_add_face()` assert
//   `self->_d.is_font_face()` where `self` is the font manager (`face` was
//   probably meant). The assertion holds anyway: `is_font_face()` tests that
//   all bits of the type are set and BL_OBJECT_TYPE_FONT_MANAGER (106)
//   contains the bits of BL_OBJECT_TYPE_FONT_FACE (104) - checked with a
//   BL_BUILD_DEBUG build of upstream. The port keeps the same assertion.

import 'dart:convert' show utf8;
import 'dart:typed_data';

import '../support/arenahashmap.dart';
import '../support/hashops.dart';
import '../unicode/unicode.dart' show asciiToLower;
import 'api.dart';
import 'array.dart';
import 'fontdefs.dart';
import 'fontface.dart';
import 'object.dart';
import 'result.dart';
import 'runtime.dart';
import 'string.dart';

/// `BLFontQueryProperties` - properties that can be used to query
/// [BLFontFace].
final class BLFontQueryProperties {
  /// Font style.
  int style;

  /// Font weight.
  int weight;

  /// Font stretch.
  int stretch;

  BLFontQueryProperties({this.style = 0, this.weight = 0, this.stretch = 0});

  /// `reset()`.
  void reset() {
    style = 0;
    weight = 0;
    stretch = 0;
  }
}

// bl::FontManager - Impl
// ======================

/// `BLFontManagerPrivateImpl::FamiliesMapNode`.
final class FontManagerFamiliesMapNode extends ArenaHashMapNode {
  final BLString familyName = BLString();
  final BLArray<BLFontFace> faces = BLArray.objects(BLFontFace.view);

  FontManagerFamiliesMapNode(super.hashCodeValue, BLString familyName) {
    this.familyName.assign(familyName);
  }

  /// `next()`.
  FontManagerFamiliesMapNode? get next =>
      hashNext as FontManagerFamiliesMapNode?;

  void dtor() {
    faces.reset();
    familyName.reset();
  }
}

/// `BLFontManagerPrivateImpl::FamilyMatcher`.
final class _FamilyMatcher
    implements ArenaHashMapKey<FontManagerFamiliesMapNode> {
  final BLStringView _family;
  final int _hashCode;

  _FamilyMatcher(this._family, this._hashCode);

  @override
  int get hashCodeValue => _hashCode;

  @override
  bool matches(FontManagerFamiliesMapNode node) =>
      _stringViewEquals(node.familyName.view(), _family);
}

/// `BLFontManagerPrivateImpl::SubstitutionMapNode`.
final class FontManagerSubstitutionMapNode extends ArenaHashMapNode {
  final BLString from = BLString();
  final BLString to = BLString();

  FontManagerSubstitutionMapNode(
      super.hashCodeValue, BLString from, BLString to) {
    this.from.assign(from);
    this.to.assign(to);
  }

  /// `next()`.
  FontManagerSubstitutionMapNode? get next =>
      hashNext as FontManagerSubstitutionMapNode?;
}

/// `BLFontManagerPrivateImpl` (`BLFontManagerImpl` + private data).
final class BLFontManagerPrivateImpl extends BLObjectVirtImpl {
  final ArenaHashMap<FontManagerFamiliesMapNode> familiesMap =
      ArenaHashMap<FontManagerFamiliesMapNode>();
  final ArenaHashMap<FontManagerSubstitutionMapNode> substitutionMap =
      ArenaHashMap<FontManagerSubstitutionMapNode>();
  int faceCount = 0;

  BLFontManagerPrivateImpl(super.virt);

  /// `~BLFontManagerPrivateImpl()` (`ArenaHashMap::_destroy()` of both
  /// maps).
  void dtor() {
    familiesMap.forEach((FontManagerFamiliesMapNode node) => node.dtor());
    familiesMap.reset();
    substitutionMap.reset();
    faceCount = 0;
  }
}

/// `bl::FontManagerInternal::get_impl()`.
BLFontManagerPrivateImpl _getImpl(BLObjectCore self) =>
    self.d.impl! as BLFontManagerPrivateImpl;

bool _stringViewEquals(BLStringView a, BLStringView b) {
  if (a.size != b.size) return false;
  for (int i = 0; i < a.size; i++) {
    if (a.data[a.offset + i] != b.data[b.offset + i]) return false;
  }
  return true;
}

int _hashStringViewCI(BLStringView v) =>
    HashOps.hashStringCI(v.data, v.offset, v.size);

// bl::FontManager - Internals - Globals
// =====================================

/// `default_impl.virt`.
const BLObjectVirt _defaultVirt = BLObjectVirt(destroy: _destroyImpl);

/// `default_impl` (`BLObjectEternalVirtualImpl`).
final BLFontManagerPrivateImpl _defaultImpl =
    BLFontManagerPrivateImpl(_defaultVirt);

// bl::FontManager - Internals - Constants
// =======================================

const int _kQueryDiffFamilyNameShift = 24; // 0xFF000000 [8 bits].
const int _kQueryDiffStyleValueShift = 22; // 0x00C00000 [2 bits].
const int _kQueryDiffStyleSignShift = 21; // 0x00200000 [1 bit].
const int _kQueryDiffWeightValueShift = 10; // 0x001FFC00 [11 bits].
const int _kQueryDiffWeightSignShift = 9; // 0x00000200 [1 bit].
const int _kQueryDiffStretchValueShift = 5; // 0x000001E0 [4 bits].
const int _kQueryDiffStretchSignShift = 4; // 0x00000010 [1 bit].

const int _kQueryInvalidDiff = 0xFFFFFFFF;

// bl::FontManager - Internals - Alloc & Free Impl
// ===============================================

BLResult _allocImpl(BLObjectCore self) {
  final int info = BLObjectInfo.packTypeWithMarker(BLObjectType.kFontManager);
  return blObjectAllocImpl(self, info, BLFontManagerPrivateImpl(_defaultVirt));
}

BLResult _destroyImpl(BLObjectImpl impl) {
  (impl as BLFontManagerPrivateImpl).dtor();
  return blObjectFreeImpl(impl);
}

// bl::FontManager - Internals - Faces
// ===================================

int _indexOfFace(BLArray<BLFontFace> array, int size, BLObjectImpl faceImpl) {
  final List<BLObjectDetail?> objects = ArrayInternal.getObjects(array);
  for (int i = 0; i < size; i++) {
    if (identical(objects[i]!.impl, faceImpl)) return i;
  }
  return blSizeMax;
}

int _calcFaceOrder(BLFontFacePrivateImpl faceImpl) {
  final int style = faceImpl.style;
  final int weight = faceImpl.weight;

  return ((style << _kQueryDiffStyleValueShift) |
          (weight << _kQueryDiffWeightValueShift)) &
      0xFFFFFFFF;
}

int _indexForInsertion(
    BLArray<BLFontFace> array, int size, BLFontFacePrivateImpl faceImpl) {
  final List<BLObjectDetail?> objects = ArrayInternal.getObjects(array);
  final int faceOrder = _calcFaceOrder(faceImpl);
  int i;

  for (i = 0; i < size; i++) {
    final BLFontFacePrivateImpl storedFaceI =
        objects[i]!.impl! as BLFontFacePrivateImpl;
    final int storedFaceOrder = _calcFaceOrder(storedFaceI);
    if (storedFaceOrder >= faceOrder) {
      if (storedFaceOrder == faceOrder) return blSizeMax;
      break;
    }
  }

  return i;
}

// bl::FontManager - Query - Utilities
// ===================================

/// `default_query_properties`.
final BLFontQueryProperties _defaultQueryProperties = BLFontQueryProperties(
    style: BLFontStyle.kNormal,
    weight: BLFontWeight.kNormal,
    stretch: BLFontStretch.kNormal);

/// `sanitize_query_properties()` - properties are `uint32_t` upstream, so
/// negative values are treated as large unsigned values (invalid).
bool _sanitizeQueryProperties(
    BLFontQueryProperties dst, BLFontQueryProperties src) {
  final bool valid = (src.weight & 0xFFFFFFFF) <= 1000 &&
      (src.style & 0xFFFFFFFF) <= BLFontStyle.kMaxValue &&
      (src.stretch & 0xFFFFFFFF) <= BLFontStretch.kUltraExpanded;
  if (!valid) return false;

  dst.style = src.style;
  dst.weight = src.weight != 0 ? src.weight : BLFontWeight.kNormal;
  dst.stretch = src.stretch != 0 ? src.stretch : BLFontStretch.kNormal;

  return true;
}

// bl::FontManager - Query - Prepared Query
// ========================================

/// `PreparedQuery`.
final class _PreparedQuery
    implements ArenaHashMapKey<FontManagerFamiliesMapNode> {
  BLStringView _name = BLStringView(Uint8List(0), 0, 0);
  int _hashCode = 0;

  BLStringView get name => _name;

  @override
  int get hashCodeValue => _hashCode;

  @override
  bool matches(FontManagerFamiliesMapNode node) =>
      _stringViewEquals(node.familyName.view(), _name);
}

/// `prepare_query()`.
bool _prepareQuery(BLFontManagerPrivateImpl impl, Uint8List name, int nameSize,
    _PreparedQuery out) {
  if (nameSize == blSizeMax) {
    nameSize = name.indexOf(0);
    if (nameSize < 0) nameSize = name.length;
  }

  out._name = BLStringView(name, 0, nameSize);
  out._hashCode = HashOps.hashStringCI(name, 0, nameSize);
  return nameSize != 0;
}

// bl::FontManager - Query - Diff Calculation
// ==========================================

/// `calc_family_name_diff()`.
int _calcFamilyNameDiff(BLStringView aStr, BLStringView bStr) {
  if (aStr.size != bStr.size) return _kQueryInvalidDiff;

  int diff = 0;

  for (int i = 0; i < aStr.size; i++) {
    int a = aStr.data[aStr.offset + i];
    int b = bStr.data[bStr.offset + i];

    if (a == b) continue;

    a = asciiToLower(a);
    b = asciiToLower(b);

    if (a != b) return _kQueryInvalidDiff;

    diff++;
  }

  if (diff > 255) diff = 255;

  return (diff << _kQueryDiffFamilyNameShift) & 0xFFFFFFFF;
}

/// `calc_property_diff()`.
int _calcPropertyDiff(
    BLFontFacePrivateImpl faceImpl, BLFontQueryProperties properties) {
  int diff = 0;

  final int fStyle = faceImpl.style;
  final int fWeight = faceImpl.weight;
  final int fStretch = faceImpl.stretch;

  final int pStyle = properties.style;
  final int pWeight = properties.weight;
  final int pStretch = properties.stretch;

  final int styleDiff = (pStyle - fStyle).abs();
  final int weightDiff = (pWeight - fWeight).abs();
  final int stretchDiff = (pStretch - fStretch).abs();

  diff |= styleDiff << _kQueryDiffStyleValueShift;
  diff |= (pStyle < fStyle ? 1 : 0) << _kQueryDiffStyleSignShift;

  diff |= weightDiff << _kQueryDiffWeightValueShift;
  diff |= (pWeight < fWeight ? 1 : 0) << _kQueryDiffWeightSignShift;

  diff |= stretchDiff << _kQueryDiffStretchValueShift;
  diff |= (pStretch < fStretch ? 1 : 0) << _kQueryDiffStretchSignShift;

  return diff & 0xFFFFFFFF;
}

// bl::FontManager - Query - Match
// ===============================

/// `QueryBestMatch`.
final class _QueryBestMatch {
  final BLFontQueryProperties properties;
  BLObjectDetail? face;
  int diff = 0xFFFFFFFF;

  _QueryBestMatch(this.properties);

  bool get hasFace => face != null;

  void match(BLObjectDetail faceIn, [int baseDiff = 0]) {
    final int localDiff = (baseDiff +
            _calcPropertyDiff(
                faceIn.impl! as BLFontFacePrivateImpl, properties)) &
        0xFFFFFFFF;
    if (diff > localDiff) {
      face = faceIn;
      diff = localDiff;
    }
  }
}

// bl::FontManager - API - Init & Destroy
// ======================================

/// `bl_font_manager_init()`.
BLResult blFontManagerInit(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kFontManager].d);
  return BLResultCode.kSuccess;
}

/// `bl_font_manager_init_move()`.
BLResult blFontManagerInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontManager);

  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFontManager].d);

  return BLResultCode.kSuccess;
}

/// `bl_font_manager_init_weak()`.
BLResult blFontManagerInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontManager);

  return blObjectPrivateInitWeakTagged(self, other);
}

/// `bl_font_manager_init_new()`.
BLResult blFontManagerInitNew(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kFontManager].d);
  return _allocImpl(self);
}

/// `bl_font_manager_destroy()`.
BLResult blFontManagerDestroy(BLObjectCore self) {
  assert(self.d.isFontManager);

  return ObjectInternal.releaseVirtualInstance(self);
}

// bl::FontManager - API - Reset
// =============================

/// `bl_font_manager_reset()`.
BLResult blFontManagerReset(BLObjectCore self) {
  assert(self.d.isFontManager);

  return ObjectInternal.replaceVirtualInstance(
      self, blObjectDefaults[BLObjectType.kFontManager]);
}

// bl::FontManager - API - Assign
// ==============================

/// `bl_font_manager_assign_move()`.
BLResult blFontManagerAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontManager);
  assert(other.d.isFontManager);

  final BLObjectCore tmp = BLObjectCore()..d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFontManager].d);
  return ObjectInternal.replaceVirtualInstance(self, tmp);
}

/// `bl_font_manager_assign_weak()`.
BLResult blFontManagerAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontManager);
  assert(other.d.isFontManager);

  return ObjectInternal.assignVirtualInstance(self, other);
}

// bl::FontManager - API - Equals
// ==============================

/// `bl_font_manager_equals()`.
bool blFontManagerEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isFontManager);
  assert(b.d.isFontManager);

  return identical(a.d.impl, b.d.impl);
}

// bl::FontManager - API - Create
// ==============================

/// `bl_font_manager_create()`.
BLResult blFontManagerCreate(BLObjectCore self) {
  assert(self.d.isFontManager);

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = _allocImpl(newO);
  if (r != BLResultCode.kSuccess) return r;

  return ObjectInternal.replaceVirtualInstance(self, newO);
}

// bl::FontManager - API - Accessors
// =================================

/// `bl_font_manager_get_face_count()`.
int blFontManagerGetFaceCount(BLObjectCore self) {
  assert(self.d.isFontManager);

  return _getImpl(self).faceCount;
}

/// `bl_font_manager_get_family_count()`.
int blFontManagerGetFamilyCount(BLObjectCore self) {
  assert(self.d.isFontManager);

  return _getImpl(self).familiesMap.size;
}

// bl::FontManager - Internal Utilities
// ====================================

/// `bl_font_manager_make_mutable()`.
BLResult _blFontManagerMakeMutable(BLObjectCore self) {
  assert(self.d.isFontManager);

  // `is_valid()`.
  if (self.d.info.aField != 0) return blFontManagerCreate(self);

  return BLResultCode.kSuccess;
}

// bl::FontManager - API - Font Face Management
// ============================================

/// `bl_font_manager_has_face()`.
bool blFontManagerHasFace(BLObjectCore self, BLObjectCore face) {
  assert(self.d.isFontManager);
  assert(self.d.isFontFace); // See the file comment.

  final BLFontManagerPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(face);

  final BLStringView familyName = faceImpl.familyName.view();
  final int nameHash = _hashStringViewCI(familyName);

  final FontManagerFamiliesMapNode? familiesNode =
      selfImpl.familiesMap.get(_FamilyMatcher(familyName, nameHash));

  if (familiesNode == null) return false;

  final int index =
      _indexOfFace(familiesNode.faces, familiesNode.faces.size, faceImpl);
  return index != blSizeMax;
}

/// `bl_font_manager_add_face()`.
BLResult blFontManagerAddFace(BLObjectCore self, BLObjectCore face) {
  assert(self.d.isFontManager);
  assert(self.d.isFontFace); // See the file comment.

  if (blFontFaceGetImpl(face).faceInfo.faceType == BLFontFaceType.kNone) {
    return blMakeError(BLResultCode.kErrorFontNotInitialized);
  }

  final BLResult r = _blFontManagerMakeMutable(self);
  if (r != BLResultCode.kSuccess) return r;

  final BLFontManagerPrivateImpl selfImpl = _getImpl(self);
  final BLFontFacePrivateImpl faceImpl = blFontFaceGetImpl(face);

  final BLStringView familyName = faceImpl.familyName.view();
  final int nameHash = _hashStringViewCI(familyName);

  FontManagerFamiliesMapNode? familiesNode =
      selfImpl.familiesMap.get(_FamilyMatcher(familyName, nameHash));

  if (familiesNode == null) {
    familiesNode = FontManagerFamiliesMapNode(nameHash, faceImpl.familyName);

    // Reserve for only one item at the beginning. This helps to decrease
    // memory footprint when loading a lot of font faces that don't share
    // family names.
    final BLResult result = familiesNode.faces.reserve(1);
    if (result != BLResultCode.kSuccess) {
      familiesNode.dtor();
      return result;
    }

    familiesNode.faces.append(BLFontFace.view(face.d));
    selfImpl.familiesMap.insert(familiesNode);
  } else {
    final int index = _indexForInsertion(
        familiesNode.faces, familiesNode.faces.size, faceImpl);
    if (index == blSizeMax) return BLResultCode.kSuccess;
    final BLResult ir =
        familiesNode.faces.insert(index, BLFontFace.view(face.d));
    if (ir != BLResultCode.kSuccess) return ir;
  }

  selfImpl.faceCount++;
  return BLResultCode.kSuccess;
}

// bl::FontManager - Query - API
// =============================

/// `bl_font_manager_query_faces_by_family_name()`.
BLResult blFontManagerQueryFacesByFamilyName(
    BLObjectCore self, Uint8List name, int nameSize, BLArrayCore out) {
  assert(self.d.isFontManager);

  if (out.d.rawType != BLObjectType.kArrayObject) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  {
    final BLFontManagerPrivateImpl selfImpl = _getImpl(self);

    final _PreparedQuery query = _PreparedQuery();
    int candidateDiff = 0xFFFFFFFF;
    FontManagerFamiliesMapNode? candidate;

    if (_prepareQuery(selfImpl, name, nameSize, query)) {
      FontManagerFamiliesMapNode? node = selfImpl.familiesMap.get(query);
      while (node != null) {
        final int familyDiff =
            _calcFamilyNameDiff(node.familyName.view(), query.name);
        if (candidateDiff > familyDiff) {
          candidateDiff = familyDiff;
          candidate = node;
        }
        node = node.next;
      }
    }

    if (candidate != null) return blArrayAssignWeak(out, candidate.faces);
  }

  // This is not considered to be an error, thus don't use bl_make_error().
  blArrayClear(out);
  return BLResultCode.kErrorFontNoMatch;
}

/// `bl_font_manager_query_face()`.
BLResult blFontManagerQueryFace(BLObjectCore self, Uint8List name, int nameSize,
    BLFontQueryProperties? properties, BLObjectCore out) {
  assert(self.d.isFontManager);

  properties ??= _defaultQueryProperties;

  final BLFontQueryProperties sanitizedProperties = BLFontQueryProperties();
  if (!_sanitizeQueryProperties(sanitizedProperties, properties)) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  {
    final BLFontManagerPrivateImpl selfImpl = _getImpl(self);

    final _PreparedQuery query = _PreparedQuery();
    final _QueryBestMatch bestMatch = _QueryBestMatch(sanitizedProperties);

    if (_prepareQuery(selfImpl, name, nameSize, query)) {
      FontManagerFamiliesMapNode? node =
          selfImpl.familiesMap.nodesByHashCode(query.hashCodeValue);
      while (node != null) {
        final int familyDiff =
            _calcFamilyNameDiff(node.familyName.view(), query.name);
        if (familyDiff != _kQueryInvalidDiff) {
          final List<BLObjectDetail?> faces =
              ArrayInternal.getObjects(node.faces);
          final int n = node.faces.size;
          for (int i = 0; i < n; i++) {
            bestMatch.match(faces[i]!, familyDiff);
          }
        }
        node = node.next;
      }
    }

    if (bestMatch.hasFace) {
      return blFontFaceAssignWeak(out, BLObjectCore.view(bestMatch.face!));
    }
  }

  // This is not considered to be an error, thus don't use bl_make_error().
  blFontFaceReset(out);
  return BLResultCode.kErrorFontNoMatch;
}

// BLFontManager - C++ API
// =======================

Uint8List _encodeName(String name) => utf8.encode(name);

/// `BLFontManagerCore` / `BLFontManager` - font manager.
final class BLFontManager extends BLObjectCore {
  /// `BLFontManager()` - `bl_font_manager_init()`.
  BLFontManager() {
    blFontManagerInit(this);
  }

  /// A view of the given detail.
  BLFontManager.view(super.d) : super.view();

  /// `BLFontManager(const BLFontManager&)` - weak copy.
  BLFontManager.from(BLFontManager other) {
    blFontManagerInitWeak(this, other);
  }

  BLFontManagerPrivateImpl get impl => _getImpl(this);

  /// `~BLFontManager()`.
  BLResult destroy() => blFontManagerDestroy(this);

  BLResult reset() => blFontManagerReset(this);

  void swap(BLFontManager other) => d.swap(other.d);

  /// `assign(BLFontManager&&)`.
  BLResult assignMove(BLFontManager other) =>
      blFontManagerAssignMove(this, other);

  /// `assign(const BLFontManager&)`.
  BLResult assign(BLFontManager other) => blFontManagerAssignWeak(this, other);

  /// Tests whether the font-manager is a valid FontManager and not a
  /// built-in default instance.
  bool get isValid => d.info.aField == 0;

  bool equals(BLFontManager other) => blFontManagerEquals(this, other);

  @override
  bool operator ==(Object other) =>
      other is BLFontManager && blFontManagerEquals(this, other);

  @override
  int get hashCode => identityHashCode(d.impl);

  /// `create()`.
  BLResult create() => blFontManagerCreate(this);

  /// Returns the number of BLFontFace instances the font manager holds.
  int get faceCount => blFontManagerGetFaceCount(this);

  /// Returns the number of unique font families the font manager holds.
  int get familyCount => blFontManagerGetFamilyCount(this);

  /// Tests whether the font manager contains the given font [face].
  bool hasFace(BLFontFace face) => blFontManagerHasFace(this, face);

  /// Adds a font [face] to the font manager.
  ///
  /// Important result conditions:
  ///   - `BL_SUCCESS` is returned if the [face] was successfully added to
  ///     font manager or if font manager already held it.
  ///   - `BL_ERROR_FONT_NOT_INITIALIZED` is returned if the font [face] is
  ///     invalid.
  ///   - `BL_ERROR_OUT_OF_MEMORY` is returned if memory allocation failed.
  BLResult addFace(BLFontFace face) => blFontManagerAddFace(this, face);

  /// Queries a font face by family [name] and stores the result to [out].
  ///
  /// [properties] contains query properties that the query engine will
  /// consider when doing the match. The best candidate will be selected
  /// based on the following rules:
  ///
  ///   - Style has the highest priority.
  ///   - Weight has the lowest priority.
  BLResult queryFace(String name, BLFontFace out,
      [BLFontQueryProperties? properties]) {
    final Uint8List bytes = _encodeName(name);
    return blFontManagerQueryFace(this, bytes, bytes.length, properties, out);
  }

  /// Queries all font faces by family [name] and stores the result to [out].
  BLResult queryFacesByFamilyName(String name, BLArray<BLFontFace> out) {
    final Uint8List bytes = _encodeName(name);
    return blFontManagerQueryFacesByFamilyName(this, bytes, bytes.length, out);
  }
}

// bl::FontManager - Runtime Registration
// ======================================

/// `bl_font_manager_rt_init()`.
void blFontManagerRtInit(BLRuntimeContext rt) {
  blObjectDefaultsRaw[BLObjectType.kFontManager].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kFontManager) |
          BLObjectInfo.packAbcp(1),
      _defaultImpl);
}
