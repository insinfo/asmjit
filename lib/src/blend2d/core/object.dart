// Port of blend2d/core/object.h, object_p.h and object.cpp: the Blend2D
// object model.
//
// Dart representation
// -------------------
//
// Upstream every object is a 16-byte `BLObjectDetail` (`_d`): either static
// (SSO) data with a 32-bit `BLObjectInfo` in its last 4 bytes, or an `impl`
// pointer (aliasing the first 8 bytes) to a ref-counted heap block that is
// preceded by a `BLObjectImplHeader` (ref count + flags).
//
// The port keeps that layout and its semantics:
//
// - [BLObjectDetail] holds the 16 bytes in a `Uint32List(4)` (also visible
//   as bytes through [BLObjectDetail.u8] and as a `ByteData` through
//   [BLObjectDetail.bd]); the info word is `u32[3]` (all Dart targets are
//   little endian, as upstream's layout assumes on LE hosts). The `impl`
//   pointer is a separate Dart reference ([BLObjectDetail.impl]); when an
//   object is dynamic the first 8 bytes stay zero, so binary equality
//   ([BLObjectDetail.equals]) is `identical(impl) && words equal`, exactly
//   upstream's comparison of the two 64-bit halves.
// - [BLObjectCore] (upstream `BLObjectCore`, the base of every object) owns a
//   [BLObjectDetail] `d` (upstream `_d`). Views ([BLObjectCore.view]) share
//   the detail of another object, which is how upstream's casts between
//   object types (`BLVar::as<T>()`, `dcast()`, items of `BLArray<BLString>`)
//   are expressed in Dart: mutating the view mutates the viewed storage.
// - [BLObjectImpl] carries the header fields itself ([BLObjectImpl.refCount],
//   [BLObjectImpl.headerFlags]) and the external-data info. Reference counts
//   are maintained like upstream (copy = retain, reset/assign = release) so
//   copy-on-write decisions (`is_impl_mutable()`: `ref_count == 1`) are the
//   same; memory itself is garbage collected. Dart has no destructors: an
//   object dropped without [blObjectReset] keeps its impl's ref count
//   elevated, which only makes a later mutation of another owner copy (the
//   values stay correct). External-data destroy callbacks run when the last
//   reference is released, as upstream.
// - Impl sizes (`BLObjectImplSize`) are still computed (containers derive
//   their capacities from them) with the 64-bit size model of api.dart.
// - The type switch of `bl_object_destroy_unknown_impl()` is the virtual
//   [BLObjectImpl.freeImpl] (or the virtual function table for virtual
//   objects).

import 'dart:typed_data';

import 'api.dart';
import 'result.dart';
import 'runtime.dart' show blRuntimeEnsureInitialized;

/// `BLObjectInfoShift`.
abstract final class BLObjectInfoShift {
  static const int kP = 0;
  static const int kQ = 8;
  static const int kC = 8;
  static const int kB = 12;
  static const int kA = 16;
  static const int kType = 22;
  static const int kR = 29;
  static const int kD = 30;
  static const int kM = 31;
}

/// `BLObjectInfoBits`.
abstract final class BLObjectInfoBits {
  static const int kPMask = 0xFF << BLObjectInfoShift.kP;
  static const int kQMask = 0xFF << BLObjectInfoShift.kQ;
  static const int kCMask = 0x0F << BLObjectInfoShift.kC;
  static const int kBMask = 0x0F << BLObjectInfoShift.kB;
  static const int kAMask = 0x3F << BLObjectInfoShift.kA;
  static const int kFieldsMask = 0x003FFFFF;
  static const int kTypeMask = 0x7F << BLObjectInfoShift.kType;
  static const int kRFlag = 0x01 << BLObjectInfoShift.kR;
  static const int kDFlag = 0x01 << BLObjectInfoShift.kD;
  static const int kMFlag = 0x01 << BLObjectInfoShift.kM;
  static const int kMDFlags = kDFlag | kMFlag;
  static const int kMDRFlags = kDFlag | kMFlag | kRFlag;
}

/// `BLObjectType`.
abstract final class BLObjectType {
  static const int kRgba = 0;
  static const int kRgba32 = 1;
  static const int kRgba64 = 2;
  static const int kNull = 3;
  static const int kPattern = 4;
  static const int kGradient = 5;
  static const int kImage = 9;
  static const int kPath = 10;
  static const int kFont = 16;
  static const int kFontFeatureSettings = 17;
  static const int kFontVariationSettings = 18;
  static const int kBitArray = 25;
  static const int kBitSet = 26;
  static const int kBool = 28;
  static const int kInt64 = 29;
  static const int kUInt64 = 30;
  static const int kDouble = 31;
  static const int kString = 32;
  static const int kArrayObject = 33;
  static const int kArrayInt8 = 34;
  static const int kArrayUInt8 = 35;
  static const int kArrayInt16 = 36;
  static const int kArrayUInt16 = 37;
  static const int kArrayInt32 = 38;
  static const int kArrayUInt32 = 39;
  static const int kArrayInt64 = 40;
  static const int kArrayUInt64 = 41;
  static const int kArrayFloat32 = 42;
  static const int kArrayFloat64 = 43;
  static const int kArrayStruct1 = 44;
  static const int kArrayStruct2 = 45;
  static const int kArrayStruct3 = 46;
  static const int kArrayStruct4 = 47;
  static const int kArrayStruct6 = 48;
  static const int kArrayStruct8 = 49;
  static const int kArrayStruct10 = 50;
  static const int kArrayStruct12 = 51;
  static const int kArrayStruct16 = 52;
  static const int kArrayStruct20 = 53;
  static const int kArrayStruct24 = 54;
  static const int kArrayStruct32 = 55;
  static const int kContext = 100;
  static const int kImageCodec = 101;
  static const int kImageDecoder = 102;
  static const int kImageEncoder = 103;
  static const int kFontFace = 104;
  static const int kFontData = 105;
  static const int kFontManager = 106;
  static const int kMinArray = 33;
  static const int kMaxArray = 55;
  static const int kMinStyle = 0;
  static const int kMaxStyle = 5;
  static const int kMinVirtual = 100;
  static const int kMaxVirtual = 127;
  static const int kMaxValue = 127;
}

/// `BLObjectInfo` - the 32 info bits of a [BLObjectDetail].
extension type const BLObjectInfo(int bits) {
  static const int kSignatureMinDynamicObject =
      BLObjectInfoBits.kMFlag | BLObjectInfoBits.kDFlag;

  static const int kSignatureMinVirtualObject = kSignatureMinDynamicObject |
      (BLObjectType.kMinVirtual << BLObjectInfoShift.kType);

  static const int kSignatureSSOBitSetRange = BLObjectInfoBits.kMFlag |
      (BLObjectType.kBitSet << BLObjectInfoShift.kType) |
      BLObjectInfoBits.kRFlag;

  static int packType(int type) => type << BLObjectInfoShift.kType;

  static int packTypeWithMarker(int type) =>
      (type << BLObjectInfoShift.kType) | BLObjectInfoBits.kMFlag;

  static int packAbcp(int aField,
          [int bField = 0, int cField = 0, int pField = 0]) =>
      (aField << BLObjectInfoShift.kA) |
      (bField << BLObjectInfoShift.kB) |
      (cField << BLObjectInfoShift.kC) |
      (pField << BLObjectInfoShift.kP);

  static BLObjectInfo fromType(int type) => BLObjectInfo(packType(type));

  static BLObjectInfo fromTypeWithMarker(int type) =>
      BLObjectInfo(packTypeWithMarker(type));

  static BLObjectInfo fromAbcp(int aField,
          [int bField = 0, int cField = 0, int pField = 0]) =>
      BLObjectInfo(packAbcp(aField, bField, cField, pField));

  BLObjectInfo operator |(int v) => BLObjectInfo(bits | v);
  BLObjectInfo operator &(int v) => BLObjectInfo(bits & v);
  BLObjectInfo operator ^(int v) => BLObjectInfo(bits ^ v);

  int getField(int shift, int mask) => (bits >> shift) & (mask >> shift);

  BLObjectInfo withField(int shift, int mask, int value) =>
      BLObjectInfo((bits & ~mask & 0xFFFFFFFF) | (value << shift));

  bool get sso => (bits & BLObjectInfoBits.kDFlag) == 0;
  bool get dynamicFlag => (bits & BLObjectInfoBits.kDFlag) != 0;

  int get aField => getField(BLObjectInfoShift.kA, BLObjectInfoBits.kAMask);
  int get bField => getField(BLObjectInfoShift.kB, BLObjectInfoBits.kBMask);
  int get cField => getField(BLObjectInfoShift.kC, BLObjectInfoBits.kCMask);
  int get pField => getField(BLObjectInfoShift.kP, BLObjectInfoBits.kPMask);
  int get qField => getField(BLObjectInfoShift.kQ, BLObjectInfoBits.kQMask);
  int get fields => bits & BLObjectInfoBits.kFieldsMask;

  bool hasObjectSignatureAndFlags(int mask, int check) =>
      (bits & (BLObjectInfoBits.kMFlag | mask)) ==
      (BLObjectInfoBits.kMFlag | check);

  bool hasObjectSignatureAndAllFlags(int flags) =>
      hasObjectSignatureAndFlags(flags, flags);

  bool get hasObjectSignature => hasObjectSignatureAndFlags(0, 0);

  bool checkObjectSignatureAndRawType(int type) =>
      hasObjectSignatureAndAllFlags(type << BLObjectInfoShift.kType);

  bool get isObject => (bits & BLObjectInfoBits.kMFlag) != 0;

  int get isObjectMask =>
      (bits & BLObjectInfoBits.kMFlag) != 0 ? 0xFFFFFFFF : 0;

  bool get isDynamicObject => bits >= BLObjectInfoBits.kMDFlags;

  bool get isRefCountedObject => bits >= BLObjectInfoBits.kMDRFlags;

  bool get isVirtualObject =>
      (bits & (BLObjectInfoBits.kMDFlags | BLObjectInfoBits.kTypeMask)) >=
      kSignatureMinVirtualObject;

  int get rawType =>
      getField(BLObjectInfoShift.kType, BLObjectInfoBits.kTypeMask);

  int get type => rawType & isObjectMask;

  bool get isArray =>
      type >= BLObjectType.kMinArray && type <= BLObjectType.kMaxArray;
  bool get isBitArray => checkObjectSignatureAndRawType(BLObjectType.kBitArray);
  bool get isBitSet => checkObjectSignatureAndRawType(BLObjectType.kBitSet);
  bool get isBool => checkObjectSignatureAndRawType(BLObjectType.kBool);
  bool get isContext => checkObjectSignatureAndRawType(BLObjectType.kContext);
  bool get isDouble => checkObjectSignatureAndRawType(BLObjectType.kDouble);
  bool get isFont => checkObjectSignatureAndRawType(BLObjectType.kFont);
  bool get isFontData => checkObjectSignatureAndRawType(BLObjectType.kFontData);
  bool get isFontFace => checkObjectSignatureAndRawType(BLObjectType.kFontFace);
  bool get isFontFeatureSettings =>
      checkObjectSignatureAndRawType(BLObjectType.kFontFeatureSettings);
  bool get isFontManager =>
      checkObjectSignatureAndRawType(BLObjectType.kFontManager);
  bool get isFontVariationSettings =>
      checkObjectSignatureAndRawType(BLObjectType.kFontVariationSettings);
  bool get isGradient => checkObjectSignatureAndRawType(BLObjectType.kGradient);
  bool get isImage => checkObjectSignatureAndRawType(BLObjectType.kImage);
  bool get isImageCodec =>
      checkObjectSignatureAndRawType(BLObjectType.kImageCodec);
  bool get isImageDecoder =>
      checkObjectSignatureAndRawType(BLObjectType.kImageDecoder);
  bool get isImageEncoder =>
      checkObjectSignatureAndRawType(BLObjectType.kImageEncoder);
  bool get isInt64 => checkObjectSignatureAndRawType(BLObjectType.kInt64);
  bool get isNull => checkObjectSignatureAndRawType(BLObjectType.kNull);
  bool get isPath => checkObjectSignatureAndRawType(BLObjectType.kPath);
  bool get isPattern => checkObjectSignatureAndRawType(BLObjectType.kPattern);
  bool get isRgba => !isObject;
  bool get isRgba32 => checkObjectSignatureAndRawType(BLObjectType.kRgba32);
  bool get isRgba64 => checkObjectSignatureAndRawType(BLObjectType.kRgba64);
  bool get isString => checkObjectSignatureAndRawType(BLObjectType.kString);
  bool get isUInt64 => checkObjectSignatureAndRawType(BLObjectType.kUInt64);
  bool get isStyle => type <= BLObjectType.kMaxStyle;
  bool get isBitSetRange => bits == kSignatureSSOBitSetRange;
}

/// `BLObjectDetail` - the 16 bytes of every Blend2D object (see the file
/// comment for the Dart representation).
final class BLObjectDetail {
  /// `kStaticDataSize`: size of the static storage not counting the info.
  static const int kStaticDataSize = 12;

  /// The 16 bytes as 4 words (`u32_data`); `u32[2]` is `impl_payload` and
  /// `u32[3]` the info bits.
  final Uint32List u32 = Uint32List(4);

  /// `impl` - valid when the object is dynamic ('D' flag set).
  BLObjectImpl? impl;

  Uint8List? _u8;
  ByteData? _bd;

  BLObjectDetail();

  /// The 16 bytes as bytes (`u8_data` / `char_data`).
  Uint8List get u8 => _u8 ??= u32.buffer.asUint8List();

  /// The 16 bytes as `ByteData` (for `i16/f32/f64/u64` views, little endian).
  ByteData get bd => _bd ??= u32.buffer.asByteData();

  /// `info`.
  BLObjectInfo get info => BLObjectInfo(u32[3]);

  set info(BLObjectInfo value) => u32[3] = value.bits;

  /// `info.bits`.
  int get infoBits => u32[3];

  set infoBits(int value) => u32[3] = value;

  /// `impl_payload` (`u32_data[2]`).
  int get implPayload => u32[2];

  set implPayload(int value) => u32[2] = value;

  /// `u64_data[i]` (as a two's complement Dart int).
  int u64(int i) => u32[i * 2] | (u32[i * 2 + 1] << 32);

  void setU64(int i, int value) {
    u32[i * 2] = value;
    u32[i * 2 + 1] = value >>> 32;
  }

  /// `f32_data[i]`.
  double f32(int i) => bd.getFloat32(i * 4, Endian.little);

  void setF32(int i, double value) =>
      bd.setFloat32(i * 4, value, Endian.little);

  /// `f64_data[i]`.
  double f64(int i) => bd.getFloat64(i * 8, Endian.little);

  void setF64(int i, double value) =>
      bd.setFloat64(i * 8, value, Endian.little);

  /// `*this = other` (copies the 16 bytes and the impl reference).
  void copyFrom(BLObjectDetail other) {
    final Uint32List s = other.u32;
    final Uint32List d = u32;
    d[0] = s[0];
    d[1] = s[1];
    d[2] = s[2];
    d[3] = s[3];
    impl = other.impl;
  }

  /// Returns a copy of this detail (a `BLObjectDetail` value copy).
  BLObjectDetail clone() => BLObjectDetail()..copyFrom(this);

  /// Tests whether the given objects are binary equivalent.
  bool equals(BLObjectDetail other) =>
      identical(impl, other.impl) &&
      u32[0] == other.u32[0] &&
      u32[1] == other.u32[1] &&
      u32[2] == other.u32[2] &&
      u32[3] == other.u32[3];

  /// `init_static()`.
  void initStatic(BLObjectInfo objectInfo) {
    impl = null;
    u32[0] = 0;
    u32[1] = 0;
    u32[2] = 0;
    u32[3] = objectInfo.bits;
  }

  /// `init_dynamic()`.
  void initDynamic(BLObjectInfo objectInfo, BLObjectImpl implInit) {
    u32[0] = 0;
    u32[1] = 0;
    impl = implInit;
    u32[2] = 0;
    u32[3] =
        (objectInfo.bits | BLObjectInfoBits.kDFlag | BLObjectInfoBits.kMFlag) &
            0xFFFFFFFF;
  }

  void initNull() =>
      initStatic(BLObjectInfo.fromTypeWithMarker(BLObjectType.kNull));

  void initBool(bool value) {
    initStatic(BLObjectInfo.fromTypeWithMarker(BLObjectType.kBool));
    u32[0] = value ? 1 : 0;
  }

  void initRgba32(int rgba32) {
    initStatic(BLObjectInfo.fromTypeWithMarker(BLObjectType.kRgba32));
    u32[0] = rgba32;
  }

  void initRgba64(int rgba64) {
    initStatic(BLObjectInfo.fromTypeWithMarker(BLObjectType.kRgba64));
    setU64(0, rgba64);
  }

  void initInt64(int value) {
    initStatic(BLObjectInfo.fromTypeWithMarker(BLObjectType.kInt64));
    setU64(0, value);
  }

  void initUInt64(int value) {
    initStatic(BLObjectInfo.fromTypeWithMarker(BLObjectType.kUInt64));
    setU64(0, value);
  }

  void initDouble(double value) {
    initStatic(BLObjectInfo.fromTypeWithMarker(BLObjectType.kDouble));
    setF64(0, value);
  }

  void initU32x4(int u0, int u1, int u2, int u3) {
    impl = null;
    u32[0] = u0;
    u32[1] = u1;
    u32[2] = u2;
    u32[3] = u3;
  }

  void initF32x4(double f0, double f1, double f2, double f3) {
    impl = null;
    final ByteData b = bd;
    b.setFloat32(0, f0, Endian.little);
    b.setFloat32(4, f1, Endian.little);
    b.setFloat32(8, f2, Endian.little);
    b.setFloat32(12, f3, Endian.little);
  }

  /// `clear_static_data()`.
  void clearStaticData() {
    u32[0] = 0;
    u32[1] = 0;
    u32[2] = 0;
  }

  /// `swap()`.
  void swap(BLObjectDetail other) {
    final BLObjectDetail a = clone();
    copyFrom(other);
    other.copyFrom(a);
  }

  bool get sso => (u32[3] & BLObjectInfoBits.kDFlag) == 0;
  bool get dynamicFlag => (u32[3] & BLObjectInfoBits.kDFlag) != 0;
  int get aField => info.aField;
  int get bField => info.bField;
  int get cField => info.cField;
  int get pField => info.pField;
  int get qField => info.qField;
  int get fields => info.fields;

  bool get hasObjectSignature => info.hasObjectSignature;
  bool get isDynamicObject => info.isDynamicObject;
  bool get isVirtualObject => info.isVirtualObject;
  bool get isRefCountedObject => info.isRefCountedObject;
  int get rawType => info.rawType;
  int get type => info.type;
  bool get isArray => info.isArray;
  bool get isBitArray => info.isBitArray;
  bool get isBitSet => info.isBitSet;
  bool get isBool => info.isBool;
  bool get isContext => info.isContext;
  bool get isDouble => info.isDouble;
  bool get isFont => info.isFont;
  bool get isFontData => info.isFontData;
  bool get isFontFace => info.isFontFace;
  bool get isFontFeatureSettings => info.isFontFeatureSettings;
  bool get isFontManager => info.isFontManager;
  bool get isFontVariationSettings => info.isFontVariationSettings;
  bool get isGradient => info.isGradient;
  bool get isImage => info.isImage;
  bool get isImageCodec => info.isImageCodec;
  bool get isImageDecoder => info.isImageDecoder;
  bool get isImageEncoder => info.isImageEncoder;
  bool get isInt64 => info.isInt64;
  bool get isNull => info.isNull;
  bool get isPath => info.isPath;
  bool get isPattern => info.isPattern;
  bool get isRgba => info.isRgba;
  bool get isRgba32 => info.isRgba32;
  bool get isRgba64 => info.isRgba64;
  bool get isString => info.isString;
  bool get isUInt64 => info.isUInt64;
  bool get isStyle => info.isStyle;
  bool get isBitSetRange => info.isBitSetRange;

  @override
  String toString() =>
      'BLObjectDetail(${u32.map((w) => w.toRadixString(16).padLeft(8, '0')).join(' ')}'
      '${impl != null ? ' impl=${impl.runtimeType}' : ''})';
}

/// `BLDestroyExternalDataFunc` - called when an impl holding external data
/// is going to be destroyed.
typedef BLDestroyExternalDataFunc = void Function(
    BLObjectImpl impl, Object? externalData, Object? userData);

/// `BLObjectExternalInfo`.
final class BLObjectExternalInfo {
  BLDestroyExternalDataFunc destroyFunc;
  Object? userData;

  BLObjectExternalInfo(this.destroyFunc, this.userData);
}

/// `BLObjectImplHeader` flag constants.
abstract final class BLObjectImplHeader {
  static const int kRefCountedFlagShift = 0;
  static const int kImmutableFlagShift = 1;
  static const int kAlignmentMaskShift = 2;

  /// Upstream uses the MSB of `size_t`; the port uses bit 31 (any free bit
  /// works, the value isn't observable).
  static const int kExternalFlagShift = 31;

  static const int kRefCountedFlag = 1 << kRefCountedFlagShift;
  static const int kImmutableFlag = 1 << kImmutableFlagShift;
  static const int kRefCountedAndImmutableFlags =
      kRefCountedFlag | kImmutableFlag;
  static const int kExternalFlag = 1 << kExternalFlagShift;
  static const int kAlignmentOffsetMask = 0x1F << kAlignmentMaskShift;
}

/// `BLObjectImpl` together with the `BLObjectImplHeader` that precedes it
/// upstream.
class BLObjectImpl {
  /// `BLObjectImplHeader::ref_count` (0 = not reference counted, e.g. the
  /// built-in default impls).
  int refCount = 0;

  /// `BLObjectImplHeader::flags`.
  int headerFlags = 0;

  /// `BLObjectExternalInfo` (only when [isExternal]).
  BLObjectExternalInfo? externalInfo;

  bool get isRefCounted => refCount != 0;

  bool get isImmutable =>
      (headerFlags & BLObjectImplHeader.kRefCountedAndImmutableFlags) !=
      BLObjectImplHeader.kRefCountedFlag;

  bool get isExternal => (headerFlags & BLObjectImplHeader.kExternalFlag) != 0;

  /// `base_ref_count_value()`: 1 for mutable impls, 3 for immutable ones and
  /// 0 for impls that are not reference counted.
  int get baseRefCountValue =>
      headerFlags & BLObjectImplHeader.kRefCountedAndImmutableFlags;

  /// Releases the resources of this impl once its last reference is gone
  /// (the per-type `free_impl()` upstream dispatches to from
  /// `bl_object_destroy_unknown_impl()`). Impls holding external data
  /// override this to call [ObjectInternal.callExternalDestroyFunc].
  BLResult freeImpl() => BLResultCode.kSuccess;
}

/// `BLObjectVirtBase` / `BLObjectVirt` - virtual function table of virtual
/// objects (`BL_OBJECT_TYPE_MIN_VIRTUAL` and above).
class BLObjectVirt {
  final BLResult Function(BLObjectImpl impl) destroy;
  final BLResult Function(BLObjectImpl impl, String name, BLObjectCore valueOut)
      getProperty;
  final BLResult Function(BLObjectImpl impl, String name, BLObjectCore value)
      setProperty;

  const BLObjectVirt({
    required this.destroy,
    this.getProperty = blObjectImplGetProperty,
    this.setProperty = blObjectImplSetProperty,
  });
}

/// `BLObjectVirtImpl` - impl having a virtual function table.
class BLObjectVirtImpl extends BLObjectImpl {
  BLObjectVirt virt;

  BLObjectVirtImpl(this.virt);
}

/// `BLObjectCore` - base of all Blend2D objects (`BLVarCore` and `BLUnknown`
/// are the same thing in Dart).
class BLObjectCore {
  /// Upstream `_d`.
  final BLObjectDetail d;

  /// Creates an object with zeroed detail (upstream's uninitialized
  /// `BLObjectCore`); typed objects initialize it in their constructors.
  BLObjectCore() : d = BLObjectDetail();

  /// Creates an object that views (shares) the given detail.
  BLObjectCore.view(this.d);

  @override
  String toString() => 'BLObjectCore($d)';
}

/// `BLObjectImplSize` - the port passes impl sizes as plain ints.
typedef BLObjectImplSize = int;

/// `BL_OBJECT_IMPL_ALIGNMENT`.
const int blObjectImplAlignment = 16;

/// `BL_OBJECT_IMPL_MAX_SIZE` (64-bit size model: `SIZE_MAX / 2 - 4096`).
const int blObjectImplMaxSize = 0x7FFFFFFFFFFFFFFF - 4096;

/// Size of `BLObjectImplHeader` in the 64-bit size model.
const int blObjectImplHeaderSize = 16;

final List<BLObjectCore> _blObjectDefaults =
    List<BLObjectCore>.generate(BLObjectType.kMaxValue + 1, (int type) {
  final BLObjectCore o = BLObjectCore();
  o.d.initStatic(BLObjectInfo.fromTypeWithMarker(type));
  return o;
}, growable: false);

/// `bl_object_defaults[]` - default constructed objects of each type.
///
/// Accessing the table runs the runtime initialization (`bl_runtime_init()`,
/// which registers the defaults of each module) the first time.
List<BLObjectCore> get blObjectDefaults {
  blRuntimeEnsureInitialized();
  return _blObjectDefaults;
}

/// The table without triggering the runtime initialization (used by the
/// `*_rt_init()` functions themselves).
List<BLObjectCore> get blObjectDefaultsRaw => _blObjectDefaults;

/// `bl_object_header_with_ref_count_eq_0` / `_eq_1` are not needed: Dart code
/// branches on SSO directly.

/// `bl_object_destroy_external_data_dummy()`.
void blObjectDestroyExternalDataDummy(
    BLObjectImpl impl, Object? externalData, Object? userData) {}

/// `bl_object_impl_get_property()`.
BLResult blObjectImplGetProperty(
        BLObjectImpl impl, String name, BLObjectCore valueOut) =>
    blMakeError(BLResultCode.kErrorInvalidKey);

/// `bl_object_impl_set_property()`.
BLResult blObjectImplSetProperty(
        BLObjectImpl impl, String name, BLObjectCore value) =>
    blMakeError(BLResultCode.kErrorInvalidKey);

// bl::Object - API - Alloc & Free Impl
// ====================================

BLResult _blObjectAllocImplInternal(BLObjectCore self, int objectInfo,
    BLObjectImpl impl, int implSize, int implFlags) {
  if (implSize > blObjectImplMaxSize) {
    return blMakeError(BLResultCode.kErrorOutOfMemory);
  }

  impl.refCount = implFlags & BLObjectImplHeader.kRefCountedAndImmutableFlags;
  impl.headerFlags = implFlags;

  self.d.clearStaticData();
  self.d.impl = impl;
  self.d.infoBits = (objectInfo |
          BLObjectInfoBits.kDFlag |
          BLObjectInfoBits.kMFlag |
          BLObjectInfoBits.kRFlag) &
      0xFFFFFFFF;
  return BLResultCode.kSuccess;
}

/// `bl_object_alloc_impl()`: installs the freshly created [impl] into [self]
/// (ref count 1, 'M', 'D' and 'R' flags). [implSize] is only checked
/// against [blObjectImplMaxSize] (memory is allocated by the caller).
BLResult blObjectAllocImpl(BLObjectCore self, int objectInfo, BLObjectImpl impl,
        [int implSize = 0]) =>
    _blObjectAllocImplInternal(
        self, objectInfo, impl, implSize, BLObjectImplHeader.kRefCountedFlag);

/// `bl_object_alloc_impl_aligned()` (alignment has no meaning in Dart, but
/// the argument is validated like upstream).
BLResult blObjectAllocImplAligned(BLObjectCore self, int objectInfo,
    BLObjectImpl impl, int implSize, int implAlignment) {
  if (implAlignment <= 0 || (implAlignment & (implAlignment - 1)) != 0) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }
  return _blObjectAllocImplInternal(
      self, objectInfo, impl, implSize, BLObjectImplHeader.kRefCountedFlag);
}

/// `bl_object_alloc_impl_external()`.
BLResult blObjectAllocImplExternal(
    BLObjectCore self,
    int objectInfo,
    BLObjectImpl impl,
    int implSize,
    bool immutable,
    BLDestroyExternalDataFunc? destroyFunc,
    Object? userData) {
  final int flags = BLObjectImplHeader.kRefCountedFlag |
      BLObjectImplHeader.kExternalFlag |
      ((immutable ? 1 : 0) << BLObjectImplHeader.kImmutableFlagShift);

  final BLResult result =
      _blObjectAllocImplInternal(self, objectInfo, impl, implSize, flags);
  if (result != BLResultCode.kSuccess) return result;
  ObjectInternal.initExternalDestroyFunc(impl, destroyFunc, userData);
  return BLResultCode.kSuccess;
}

/// `bl_object_free_impl()`.
BLResult blObjectFreeImpl(BLObjectImpl impl) => ObjectInternal.freeImpl(impl);

/// `bl_object_destroy_unknown_impl()`.
BLResult blObjectDestroyUnknownImpl(BLObjectImpl impl, BLObjectInfo info) {
  assert(info.isDynamicObject);
  if (info.isVirtualObject) return ObjectInternal.freeVirtualImpl(impl);
  return impl.freeImpl();
}

// bl::Object - API - Construction, Reset & Assignment
// ===================================================

/// `bl_object_init_move()`.
BLResult blObjectInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  return blObjectPrivateInitMoveUnknown(self, other);
}

/// `bl_object_init_weak()`.
BLResult blObjectInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  return blObjectPrivateInitWeakUnknown(self, other);
}

/// `bl_object_reset()`.
BLResult blObjectReset(BLObjectCore self) {
  final int type = self.d.type;
  ObjectInternal.releaseUnknownInstance(self);
  self.d.copyFrom(blObjectDefaults[type].d);
  return BLResultCode.kSuccess;
}

/// `bl_object_assign_move()`.
BLResult blObjectAssignMove(BLObjectCore self, BLObjectCore other) {
  final int type = other.d.type;
  final BLObjectDetail tmp = other.d.clone();

  other.d.copyFrom(blObjectDefaults[type].d);
  ObjectInternal.releaseUnknownInstance(self);

  self.d.copyFrom(tmp);
  return BLResultCode.kSuccess;
}

/// `bl_object_assign_weak()`.
BLResult blObjectAssignWeak(BLObjectCore self, BLObjectCore other) =>
    blObjectPrivateAssignWeakUnknown(self, other);

/// `bl_object_get_property()`.
BLResult blObjectGetProperty(
    BLObjectCore self, String name, BLObjectCore valueOut) {
  if (!self.d.isVirtualObject)
    return blMakeError(BLResultCode.kErrorInvalidKey);
  final BLObjectVirtImpl impl = self.d.impl! as BLObjectVirtImpl;
  return impl.virt.getProperty(impl, name, valueOut);
}

/// `bl_object_set_property()`.
BLResult blObjectSetProperty(
    BLObjectCore self, String name, BLObjectCore value) {
  if (!self.d.isVirtualObject)
    return blMakeError(BLResultCode.kErrorInvalidKey);
  final BLObjectVirtImpl impl = self.d.impl! as BLObjectVirtImpl;
  return impl.virt.setProperty(impl, name, value);
}

// bl::Object - Internals - Reference Counting and Object Lifetime
// ===============================================================

/// `bl_object_private_init_move_tagged()`.
BLResult blObjectPrivateInitMoveTagged(BLObjectCore dst, BLObjectCore src) {
  dst.d.copyFrom(src.d);
  src.d.copyFrom(blObjectDefaults[src.d.rawType].d);
  return BLResultCode.kSuccess;
}

/// `bl_object_private_init_move_unknown()`.
BLResult blObjectPrivateInitMoveUnknown(BLObjectCore dst, BLObjectCore src) {
  dst.d.copyFrom(src.d);
  src.d.copyFrom(blObjectDefaults[dst.d.type].d);
  return BLResultCode.kSuccess;
}

/// `bl_object_private_init_weak_tagged()`.
BLResult blObjectPrivateInitWeakTagged(BLObjectCore dst, BLObjectCore src) {
  dst.d.copyFrom(src.d);
  return ObjectInternal.retainInstance(dst);
}

/// `bl_object_private_init_weak_unknown()`.
BLResult blObjectPrivateInitWeakUnknown(BLObjectCore dst, BLObjectCore src) {
  dst.d.copyFrom(src.d);
  return ObjectInternal.retainInstance(dst);
}

/// `bl_object_private_assign_weak_unknown()`.
BLResult blObjectPrivateAssignWeakUnknown(BLObjectCore dst, BLObjectCore src) {
  ObjectInternal.retainInstance(src);
  ObjectInternal.releaseUnknownInstance(dst);
  dst.d.copyFrom(src.d);
  return BLResultCode.kSuccess;
}

// bl::Object - Internals - Expanding Utilities (Containers)
// =========================================================

/// `bl_object_grow_impl_size_to_power_of_2()`.
int blObjectGrowImplSizeToPowerOf2(int x) {
  final int v = x + 1;
  final int clz = v < 0 ? 0 : 64 - v.bitLength;
  return 1 << (64 - clz);
}

/// `bl_object_align_impl_size()`.
int blObjectAlignImplSize(int implSize) => (implSize + 63) & ~63;

/// `bl_object_expand_impl_size()`.
int blObjectExpandImplSize(int implSize) {
  int n = implSize;
  if (n >= blAllocGrowLimit) {
    n = n + (n >> 2) + (n >> 3); // Makes the capacity 37.5% greater.
  } else {
    n = blObjectGrowImplSizeToPowerOf2(n); // Doubles the capacity.
  }
  return n > implSize ? n : implSize;
}

/// `bl_object_expand_impl_size_with_modify_op()`.
int blObjectExpandImplSizeWithModifyOp(int implSize, int modifyOp) =>
    blModifyOpDoesGrow(modifyOp) ? blObjectExpandImplSize(implSize) : implSize;

/// `bl::ObjectInternal`.
abstract final class ObjectInternal {
  // Impl - Free
  // -----------

  static BLResult freeImpl(BLObjectImpl impl) => BLResultCode.kSuccess;

  static BLResult freeVirtualImpl(BLObjectImpl impl) =>
      (impl as BLObjectVirtImpl).virt.destroy(impl);

  // Impl - External
  // ---------------

  static bool isImplExternal(BLObjectImpl impl) => impl.isExternal;

  static BLObjectExternalInfo? getExternalInfo(BLObjectImpl impl) =>
      impl.externalInfo;

  static void initExternalDestroyFunc(BLObjectImpl impl,
      BLDestroyExternalDataFunc? destroyFunc, Object? userData) {
    impl.externalInfo = BLObjectExternalInfo(
        destroyFunc ?? blObjectDestroyExternalDataDummy, userData);
  }

  static void callExternalDestroyFunc(BLObjectImpl impl, Object? externalData) {
    final BLObjectExternalInfo info = impl.externalInfo!;
    info.destroyFunc(impl, externalData, info.userData);
  }

  // Impl - Reference Counting
  // -------------------------

  static bool isImplMutable(BLObjectImpl impl) => impl.refCount == 1;

  static bool isImplRefCounted(BLObjectImpl impl) => impl.isRefCounted;

  static bool isImplRefCountEqualToBase(BLObjectImpl impl) =>
      impl.refCount == impl.baseRefCountValue;

  static void initRefCountToBase(BLObjectImpl impl, bool immutable) {
    final int riFlags = BLObjectImplHeader.kRefCountedFlag |
        ((immutable ? 1 : 0) << BLObjectImplHeader.kImmutableFlagShift);
    impl.headerFlags =
        (impl.headerFlags & ~BLObjectImplHeader.kImmutableFlag) | riFlags;
  }

  static int getImplRefCount(BLObjectImpl impl) => impl.refCount;

  /// `retain_impl<RCMode::kMaybe>()`.
  static void retainImplMaybe(BLObjectImpl impl, [int n = 1]) {
    if (!impl.isRefCounted) return;
    impl.refCount += n;
  }

  /// `retain_impl<RCMode::kForce>()`.
  static void retainImplForce(BLObjectImpl impl, [int n = 1]) {
    impl.refCount += n;
  }

  /// `deref_impl_and_test<RCMode::kMaybe>()`.
  static bool derefImplAndTestMaybe(BLObjectImpl impl) {
    final int base = impl.baseRefCountValue;
    if (base == 0) return false;
    final int prev = impl.refCount;
    impl.refCount = prev - 1;
    return prev == base;
  }

  /// `deref_impl_and_test<RCMode::kForce>()`.
  static bool derefImplAndTestForce(BLObjectImpl impl) {
    final int base = impl.baseRefCountValue;
    final int prev = impl.refCount;
    impl.refCount = prev - 1;
    return prev == base;
  }

  /// `release_virtual_impl<RCMode::kMaybe>()`.
  static BLResult releaseVirtualImplMaybe(BLObjectImpl impl) =>
      derefImplAndTestMaybe(impl)
          ? freeVirtualImpl(impl)
          : BLResultCode.kSuccess;

  // Object Utilities
  // ----------------

  /// `is_instance_mutable()` - SSO objects are always mutable.
  static bool isInstanceMutable(BLObjectCore self) =>
      self.d.sso || self.d.impl!.refCount == 1;

  /// `is_instance_dynamic_and_mutable()`.
  static bool isInstanceDynamicAndMutable(BLObjectCore self) =>
      !self.d.sso && self.d.impl!.refCount == 1;

  /// `is_dynamic_instance_mutable()`.
  static bool isDynamicInstanceMutable(BLObjectCore self) {
    assert(self.d.isDynamicObject);
    return self.d.impl!.refCount == 1;
  }

  /// `retain_instance()`.
  static BLResult retainInstance(BLObjectCore self, [int n = 1]) {
    if (self.d.isRefCountedObject) retainImplForce(self.d.impl!, n);
    return BLResultCode.kSuccess;
  }

  /// `release_unknown_instance()`.
  static BLResult releaseUnknownInstance(BLObjectCore self) {
    final BLObjectInfo info = self.d.info;
    if (info.isDynamicObject && derefImplAndTestMaybe(self.d.impl!)) {
      return blObjectDestroyUnknownImpl(self.d.impl!, info);
    }
    return BLResultCode.kSuccess;
  }

  /// `release_virtual_instance()`.
  static BLResult releaseVirtualInstance(BLObjectCore self) {
    assert(self.d.isVirtualObject);
    return releaseVirtualImplMaybe(self.d.impl!);
  }

  /// `replace_virtual_instance()`.
  static BLResult replaceVirtualInstance(
      BLObjectCore self, BLObjectCore other) {
    assert(self.d.isVirtualObject);
    assert(other.d.isVirtualObject);
    final BLObjectImpl impl = self.d.impl!;
    self.d.copyFrom(other.d);
    return releaseVirtualImplMaybe(impl);
  }

  /// `assign_virtual_instance()`.
  static BLResult assignVirtualInstance(BLObjectCore dst, BLObjectCore src) {
    retainInstance(src);
    releaseVirtualInstance(dst);
    dst.d.copyFrom(src.d);
    return BLResultCode.kSuccess;
  }
}
