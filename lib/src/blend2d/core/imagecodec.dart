// Port of blend2d/core/imagecodec.h and imagecodec.cpp (`BLImageCodec`):
// the image codec object, the registry of built-in codecs and the lookup of
// codecs by name, file extension and data.
//
// Dart representation
// -------------------
//
// - Codecs, decoders and encoders are virtual objects: their impls extend
//   [BLObjectVirtImpl] and carry a virtual function table derived from
//   [BLObjectVirt] ([BLImageCodecVirt], `BLImageDecoderVirt`,
//   `BLImageEncoderVirt`). Upstream fills the tables at runtime
//   initialization; the port uses `final` instances of the tables.
// - Data passed to codecs is a `Uint8List` plus the number of bytes to use
//   (upstream's `const uint8_t* data, size_t size`); bytes past `size` are
//   never read.
// - Names and extensions are Dart strings (upstream `const char* name,
//   size_t size`; a size of `SIZE_MAX` means a null terminated string, which
//   is how the C++ wrappers call the C API).
// - The built-in codecs array is protected by a shared mutex upstream; Dart
//   isolates don't share memory, so the port has no lock.

import 'dart:convert' show utf8;
import 'dart:typed_data';

import '../codec/bmpcodec.dart' show bmpCodecOnInit;
import '../codec/jpegcodec.dart' show jpegCodecOnInit;
import '../codec/pngcodec.dart' show pngCodecOnInit;
import '../codec/qoicodec.dart' show qoiCodecOnInit;
import 'api.dart';
import 'array.dart';
import 'imagedecoder.dart';
import 'imageencoder.dart';
import 'object.dart';
import 'result.dart';
import 'runtime.dart';
import 'string.dart';

/// `BLImageCodecFeatures` - image codec feature bits.
abstract final class BLImageCodecFeatures {
  /// No features.
  static const int kNoFeatures = 0;

  /// Image codec supports reading images (can create an ImageDecoder).
  static const int kRead = 0x00000001;

  /// Image codec supports writing images (can create an ImageEncoder).
  static const int kWrite = 0x00000002;

  /// Image codec supports lossless compression.
  static const int kLossless = 0x00000004;

  /// Image codec supports loosy compression.
  static const int kLossy = 0x00000008;

  /// Image codec supports writing multiple frames (GIF).
  static const int kMultiFrame = 0x00000010;

  /// Image codec supports IPTC metadata.
  static const int kIptc = 0x10000000;

  /// Image codec supports EXIF metadata.
  static const int kExif = 0x20000000;

  /// Image codec supports XMP metadata.
  static const int kXmp = 0x40000000;
}

/// `BLImageCodecVirt` - virtual function table of image codecs.
class BLImageCodecVirt extends BLObjectVirt {
  /// `inspect_data` - returns a score (0 = not this codec, 100 = sure).
  final int Function(BLImageCodecImpl impl, Uint8List data, int size)
      inspectData;

  /// `create_decoder`.
  final BLResult Function(BLImageCodecImpl impl, BLImageDecoderCore dst)
      createDecoder;

  /// `create_encoder`.
  final BLResult Function(BLImageCodecImpl impl, BLImageEncoderCore dst)
      createEncoder;

  const BLImageCodecVirt({
    required super.destroy,
    super.getProperty,
    super.setProperty,
    required this.inspectData,
    required this.createDecoder,
    required this.createEncoder,
  });
}

/// `BLImageCodecImpl` - image codec [impl].
class BLImageCodecImpl extends BLObjectVirtImpl {
  /// Codec name like "PNG", "JPEG", etc...
  final BLString name = BLString();

  /// Codec vendor, built-in codecs use "Blend2D".
  final BLString vendor = BLString();

  /// Mime type.
  final BLString mimeType = BLString();

  /// Known file extensions used by this image codec separated by "|".
  final BLString extensions = BLString();

  /// Image codec flags, see [BLImageCodecFeatures].
  int features = 0;

  /// `ctor(virt)`.
  BLImageCodecImpl(BLImageCodecVirt super.virt);

  /// The virtual function table (`virt`).
  BLImageCodecVirt get codecVirt => virt as BLImageCodecVirt;

  /// `dtor()`.
  void dtor() {
    name.reset();
    vendor.reset();
    mimeType.reset();
    extensions.reset();
  }
}

/// `BLImageCodecCore` - image codec [C API].
class BLImageCodecCore extends BLObjectCore {
  BLImageCodecCore();

  /// A view of the given detail (upstream's `dcast()`).
  BLImageCodecCore.view(super.d) : super.view();
}

/// `BLImageCodec` - image codec [C++ API].
///
/// Provides a unified interface for inspecting image data and creating image
/// decoders & encoders.
final class BLImageCodec extends BLImageCodecCore {
  /// `kDefaultSignature`.
  static final int kDefaultSignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kImageCodec) |
          BLObjectInfoBits.kDFlag;

  /// `BLImageCodec()`.
  BLImageCodec() {
    blImageCodecInit(this);
  }

  /// `BLImageCodec(const BLImageCodec&)` - weak copy (shares the impl).
  BLImageCodec.from(BLImageCodecCore other) {
    blImageCodecInitWeak(this, other);
  }

  /// `BLImageCodec(BLImageCodec&&)`.
  BLImageCodec.move(BLImageCodecCore other) {
    blImageCodecInitMove(this, other);
  }

  /// A view of the given detail (upstream's `dcast()`, items of
  /// `BLArray<BLImageCodec>`).
  BLImageCodec.view(super.d) : super.view();

  BLImageCodecImpl get _impl => d.impl! as BLImageCodecImpl;

  /// `~BLImageCodec()`.
  BLResult destroy() => blImageCodecDestroy(this);

  /// `reset()`.
  BLResult reset() => blImageCodecReset(this);

  /// `swap()`.
  void swap(BLImageCodecCore other) => d.swap(other.d);

  /// `assign(const BLImageCodecCore&)`.
  BLResult assign(BLImageCodecCore other) =>
      blImageCodecAssignWeak(this, other);

  /// `assign(BLImageCodecCore&&)`.
  BLResult assignMove(BLImageCodecCore other) =>
      blImageCodecAssignMove(this, other);

  /// `is_valid()` - tests whether the image codec is valid (it can read
  /// and/or write images).
  bool get isValid =>
      (_impl.features &
          (BLImageCodecFeatures.kRead | BLImageCodecFeatures.kWrite)) !=
      0;

  /// `equals()`.
  bool equals(BLImageCodecCore other) => identical(d.impl, other.d.impl);

  @override
  bool operator ==(Object other) => other is BLImageCodecCore && equals(other);

  @override
  int get hashCode => identityHashCode(d.impl);

  /// `name()`.
  BLString get name => _impl.name;

  /// `vendor()`.
  BLString get vendor => _impl.vendor;

  /// `mime_type()`.
  BLString get mimeType => _impl.mimeType;

  /// `extensions()`.
  BLString get extensions => _impl.extensions;

  /// `features()`.
  int get features => _impl.features;

  /// `has_feature()`.
  bool hasFeature(int feature) => (_impl.features & feature) != 0;

  /// `get_property()` (`BL_DEFINE_OBJECT_PROPERTY_API`).
  BLResult getProperty(String name, BLObjectCore valueOut) =>
      blObjectGetProperty(this, name, valueOut);

  /// `set_property()` (`BL_DEFINE_OBJECT_PROPERTY_API`).
  BLResult setProperty(String name, BLObjectCore value) =>
      blObjectSetProperty(this, name, value);

  /// `find_by_name(name[, codecs])`.
  BLResult findByName(String name, [BLArrayCore? codecs]) =>
      blImageCodecFindByName(this, name, codecs);

  /// `find_by_extension(name[, codecs])`.
  BLResult findByExtension(String name, [BLArrayCore? codecs]) =>
      blImageCodecFindByExtension(this, name, codecs);

  /// `find_by_data(data[, codecs])` - uses all bytes of [data] unless
  /// [size] is given.
  BLResult findByData(Uint8List data, [int? size, BLArrayCore? codecs]) =>
      blImageCodecFindByData(this, data, size ?? data.length, codecs);

  /// `find_by_data(const BLArray<uint8_t>& buffer[, codecs])`.
  BLResult findByBuffer(BLArray<int> buffer, [BLArrayCore? codecs]) =>
      blImageCodecFindByData(
          this, ArrayInternal.getBytes(buffer), buffer.size, codecs);

  /// `inspect_data(data)` - uses all bytes of [data] unless [size] is given.
  int inspectData(Uint8List data, [int? size]) =>
      blImageCodecInspectData(this, data, size ?? data.length);

  /// `create_decoder(dst)`.
  BLResult createDecoder(BLImageDecoderCore dst) =>
      blImageCodecCreateDecoder(this, dst);

  /// `create_encoder(dst)`.
  BLResult createEncoder(BLImageEncoderCore dst) =>
      blImageCodecCreateEncoder(this, dst);

  /// `built_in_codecs()` - returns an array of built-in codecs, which are
  /// present in a global registry.
  static BLArray<BLImageCodec> builtInCodecs() {
    final BLArray<BLImageCodec> result = BLArray.objects(BLImageCodec.view);
    blImageCodecArrayInitBuiltInCodecs(result);
    return result;
  }

  /// `add_to_built_in()`.
  static BLResult addToBuiltIn(BLImageCodecCore codec) =>
      blImageCodecAddToBuiltIn(codec);

  /// `remove_from_built_in()`.
  static BLResult removeFromBuiltIn(BLImageCodecCore codec) =>
      blImageCodecRemoveFromBuiltIn(codec);

  @override
  String toString() => 'BLImageCodec(${_impl.name})';
}

// bl::ImageCodec - Globals
// ========================

/// `default_codec` (eternal virtual impl, not reference counted).
final BLImageCodecImpl _defaultCodec = BLImageCodecImpl(_defaultCodecVirt);

const BLImageCodecVirt _defaultCodecVirt = BLImageCodecVirt(
  destroy: _blImageCodecImplDestroy,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  inspectData: _blImageCodecImplInspectData,
  createDecoder: _blImageCodecImplCreateDecoder,
  createEncoder: _blImageCodecImplCreateEncoder,
);

/// `builtin_codecs_array`.
BLArray<BLImageCodec>? _builtinCodecsArray;

BLArray<BLImageCodec> get _builtinCodecs {
  blRuntimeEnsureInitialized();
  return _builtinCodecsArray!;
}

// bl::ImageCodec - API - Init & Destroy
// =====================================

/// `bl_image_codec_init()`.
BLResult blImageCodecInit(BLImageCodecCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kImageCodec].d);
  return BLResultCode.kSuccess;
}

/// `bl_image_codec_init_move()`.
BLResult blImageCodecInitMove(BLImageCodecCore self, BLImageCodecCore other) {
  assert(!identical(self, other));
  assert(other.d.isImageCodec);

  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kImageCodec].d);
  return BLResultCode.kSuccess;
}

/// `bl_image_codec_init_weak()`.
BLResult blImageCodecInitWeak(BLImageCodecCore self, BLImageCodecCore other) {
  assert(!identical(self, other));
  assert(other.d.isImageCodec);

  return blObjectPrivateInitWeakTagged(self, other);
}

/// `bl_image_codec_init_by_name()`.
BLResult blImageCodecInitByName(
    BLImageCodecCore self, String name, BLArrayCore? codecs) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kImageCodec].d);
  return blImageCodecFindByName(self, name, codecs);
}

/// `bl_image_codec_destroy()`.
BLResult blImageCodecDestroy(BLImageCodecCore self) =>
    ObjectInternal.releaseVirtualInstance(self);

// bl::ImageCodec - API - Reset
// ============================

/// `bl_image_codec_reset()`.
BLResult blImageCodecReset(BLImageCodecCore self) {
  assert(self.d.isImageCodec);
  return ObjectInternal.replaceVirtualInstance(
      self, blObjectDefaults[BLObjectType.kImageCodec]);
}

// bl::ImageCodec - API - Assign
// =============================

/// `bl_image_codec_assign_move()`.
BLResult blImageCodecAssignMove(BLImageCodecCore self, BLImageCodecCore other) {
  assert(self.d.isImageCodec);
  assert(other.d.isImageCodec);

  final BLObjectCore tmp = BLObjectCore.view(other.d.clone());
  other.d.copyFrom(blObjectDefaults[BLObjectType.kImageCodec].d);
  return ObjectInternal.replaceVirtualInstance(self, tmp);
}

/// `bl_image_codec_assign_weak()`.
BLResult blImageCodecAssignWeak(BLImageCodecCore self, BLObjectCore other) {
  assert(self.d.isImageCodec);
  assert(other.d.isImageCodec);

  return ObjectInternal.assignVirtualInstance(self, other);
}

// bl::ImageCodec - API - Inspect Data
// ===================================

/// `bl_image_codec_inspect_data()`.
int blImageCodecInspectData(BLImageCodecCore self, Uint8List data, int size) {
  assert(self.d.isImageCodec);
  final BLImageCodecImpl selfImpl = self.d.impl! as BLImageCodecImpl;

  return selfImpl.codecVirt.inspectData(selfImpl, data, size);
}

// bl::ImageCodec - API - Find By Name & Extension & Data
// ======================================================

/// `bl::StringOps::memeq_ci()` restricted to what `match_extension()` needs:
/// ASCII case-insensitive comparison of [n] bytes.
bool _memeqCi(Uint8List a, int aIndex, List<int> b, int bIndex, int n) {
  for (int i = 0; i < n; i++) {
    int ca = a[aIndex + i];
    int cb = b[bIndex + i];
    if (ca >= 0x41 && ca <= 0x5A) ca += 0x20;
    if (cb >= 0x41 && cb <= 0x5A) cb += 0x20;
    if (ca != cb) return false;
  }
  return true;
}

/// `match_extension()`: [extensions] holds [extensionsSize] bytes (upstream
/// reads a null terminated string; the port stops at the string size or at
/// a null byte, whichever comes first).
bool _matchExtension(Uint8List extensions, int extensionsSize, List<int> match,
    int matchIndex, int matchSize) {
  int at(int i) => i < extensionsSize ? extensions[i] : 0;

  int e = 0;
  while (at(e) != 0) {
    // Match each extension in `extensions` string list delimited by '|'.
    int p = e;

    while (at(p) != 0 && at(p) != 0x7C) {
      p++;
    }

    final int extSize = p - e;
    if (extSize == matchSize &&
        _memeqCi(extensions, e, match, matchIndex, matchSize)) {
      return true;
    }

    if (at(p) == 0x7C) {
      p++;
    }

    e = p;
  }
  return false;
}

/// `find_codec_by_name()`.
BLResult _findCodecByName(
    BLImageCodecCore self, String name, BLArrayCore codecs) {
  final List<BLObjectDetail?> items = ArrayInternal.getObjects(codecs);
  final int n = ArrayInternal.getSize(codecs);
  for (int i = 0; i < n; i++) {
    final BLImageCodec codec = BLImageCodec.view(items[i]!);
    if (codec.name.equals(name)) {
      return blImageCodecAssignWeak(self, codec);
    }
  }

  return blMakeError(BLResultCode.kErrorImageNoMatchingCodec);
}

/// `find_codec_by_extension()`.
BLResult _findCodecByExtension(BLImageCodecCore self, List<int> name,
    int nameIndex, int size, BLArrayCore codecs) {
  final List<BLObjectDetail?> items = ArrayInternal.getObjects(codecs);
  final int n = ArrayInternal.getSize(codecs);
  for (int i = 0; i < n; i++) {
    final BLImageCodec codec = BLImageCodec.view(items[i]!);
    final BLString ext = codec.extensions;
    if (_matchExtension(ext.data, ext.size, name, nameIndex, size)) {
      return blImageCodecAssignWeak(self, codec);
    }
  }

  return blMakeError(BLResultCode.kErrorImageNoMatchingCodec);
}

/// `find_codec_by_data()`.
BLResult _findCodecByData(
    BLImageCodecCore self, Uint8List data, int size, BLArrayCore codecs) {
  int bestScore = 0;
  BLImageCodec? candidate;

  final List<BLObjectDetail?> items = ArrayInternal.getObjects(codecs);
  final int n = ArrayInternal.getSize(codecs);
  for (int i = 0; i < n; i++) {
    final BLImageCodec codec = BLImageCodec.view(items[i]!);
    final int score = codec.inspectData(data, size);
    if (bestScore < score) {
      bestScore = score;
      candidate = codec;
    }
  }

  if (candidate != null) {
    return blImageCodecAssignWeak(self, candidate);
  }

  return blMakeError(BLResultCode.kErrorImageNoMatchingCodec);
}

/// `bl_image_codec_find_by_name()`.
BLResult blImageCodecFindByName(
    BLImageCodecCore self, String name, BLArrayCore? codecs) {
  assert(self.d.isImageCodec);

  if (name.isEmpty) {
    return blMakeError(BLResultCode.kErrorImageNoMatchingCodec);
  }

  return _findCodecByName(self, name, codecs ?? _builtinCodecs);
}

/// `bl_image_codec_find_by_extension()`.
BLResult blImageCodecFindByExtension(
    BLImageCodecCore self, String name, BLArrayCore? codecs) {
  assert(self.d.isImageCodec);

  final List<int> bytes = utf8.encode(name);

  // `keep_only_extension_in_match()` - advances `match` and fixes `size`.
  final int end = bytes.length;
  int p = end;
  while (p != 0 && bytes[p - 1] != 0x2E) {
    p--;
  }

  return _findCodecByExtension(
      self, bytes, p, end - p, codecs ?? _builtinCodecs);
}

/// `bl_image_codec_find_by_data()`.
BLResult blImageCodecFindByData(
    BLImageCodecCore self, Uint8List data, int size, BLArrayCore? codecs) {
  assert(self.d.isImageCodec);

  return _findCodecByData(self, data, size, codecs ?? _builtinCodecs);
}

/// `bl_image_codec_create_decoder()`.
BLResult blImageCodecCreateDecoder(
    BLImageCodecCore self, BLImageDecoderCore dst) {
  assert(self.d.isImageCodec);
  final BLImageCodecImpl selfImpl = self.d.impl! as BLImageCodecImpl;

  return selfImpl.codecVirt.createDecoder(selfImpl, dst);
}

/// `bl_image_codec_create_encoder()`.
BLResult blImageCodecCreateEncoder(
    BLImageCodecCore self, BLImageEncoderCore dst) {
  assert(self.d.isImageCodec);
  final BLImageCodecImpl selfImpl = self.d.impl! as BLImageCodecImpl;

  return selfImpl.codecVirt.createEncoder(selfImpl, dst);
}

// bl::ImageCodec - API - Built-In Codecs (Global)
// ===============================================

/// `bl_image_codec_array_init_built_in_codecs()`: [self] becomes a weak copy
/// of the built-in codecs array.
BLResult blImageCodecArrayInitBuiltInCodecs(BLArrayCore self) {
  final BLArrayCore tmp = _builtinCodecs;
  self.d.copyFrom(tmp.d);
  ObjectInternal.retainInstance(self);
  return BLResultCode.kSuccess;
}

/// `bl_image_codec_array_assign_built_in_codecs()`.
BLResult blImageCodecArrayAssignBuiltInCodecs(BLArrayCore self) {
  blArrayDestroy(self);
  return blImageCodecArrayInitBuiltInCodecs(self);
}

/// `bl_image_codec_add_to_built_in()`.
BLResult blImageCodecAddToBuiltIn(BLImageCodecCore codec) {
  assert(codec.d.isImageCodec);

  final BLArray<BLImageCodec> codecs = _builtinCodecs;
  final int i = codecs.indexOf(BLImageCodec.view(codec.d));
  if (i != blSizeMax) {
    return blMakeError(BLResultCode.kErrorAlreadyExists);
  }
  return codecs.append(BLImageCodec.view(codec.d));
}

/// `bl_image_codec_remove_from_built_in()`.
BLResult blImageCodecRemoveFromBuiltIn(BLImageCodecCore codec) {
  assert(codec.d.isImageCodec);

  final BLArray<BLImageCodec> codecs = _builtinCodecs;
  final int i = codecs.indexOf(BLImageCodec.view(codec.d));
  if (i == blSizeMax) {
    return blMakeError(BLResultCode.kErrorNoEntry);
  }
  return codecs.remove(i);
}

// bl::ImageCodec - Virtual Functions (Null)
// =========================================

BLResult _blImageCodecImplDestroy(BLObjectImpl impl) => BLResultCode.kSuccess;

int _blImageCodecImplInspectData(
        BLImageCodecImpl impl, Uint8List data, int size) =>
    0;

BLResult _blImageCodecImplCreateDecoder(
        BLImageCodecImpl impl, BLImageDecoderCore dst) =>
    BLResultCode.kErrorImageDecoderNotProvided;

BLResult _blImageCodecImplCreateEncoder(
        BLImageCodecImpl impl, BLImageEncoderCore dst) =>
    BLResultCode.kErrorImageEncoderNotProvided;

// bl::ImageCodec - Runtime Registration
// =====================================

void _blImageCodecRtShutdown(BLRuntimeContext rt) {
  _builtinCodecsArray?.reset();
  _builtinCodecsArray = null;
}

/// `bl_image_codec_rt_init()`.
void blImageCodecRtInit(BLRuntimeContext rt) {
  _builtinCodecsArray = BLArray.objects(BLImageCodec.view);

  // Initialize default BLImageCodec.
  blObjectDefaultsRaw[BLObjectType.kImageCodec].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageCodec), _defaultCodec);

  rt.shutdownHandlers.add(_blImageCodecRtShutdown);
}

/// `bl_register_built_in_codecs()`.
void blRegisterBuiltInCodecs(BLRuntimeContext rt) {
  final BLArray<BLImageCodec> codecs = _builtinCodecsArray!;
  codecs.reserve(4);
  bmpCodecOnInit(rt, codecs);
  jpegCodecOnInit(rt, codecs);
  pngCodecOnInit(rt, codecs);
  qoiCodecOnInit(rt, codecs);
}
