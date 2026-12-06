// Port of blend2d/core/image.h, image_p.h and image.cpp (`BLImage`).
//
// Pixel data is a `Uint8List` plus the byte index of the first scanline
// (upstream's `void* pixel_data`); strides are in bytes and may be negative
// for external data (then the index points to the top scanline, as
// upstream's pointer does). Images created by Blend2D own a `Uint8List` of
// `h * stride` bytes (upstream allocates it after the impl) that is a view
// of native memory (support/nativememory.dart: 64-byte aligned, zeroed,
// released by a finalizer when the list becomes unreachable), so native
// code - JIT pipelines, worker threads - can use the pixels through a
// pointer ([BLImageData.pixelAddress]). External data is either a Dart
// `Uint8List` ([BLImage.createFromData]; native code works on a copy) or
// native memory ([BLImage.createFromNativeData], the port's equivalent of
// upstream's `void* pixel_data`).
//
// `bl_image_read_from_file()`, `bl_image_read_from_data()`,
// `bl_image_write_to_file()` and `bl_image_write_to_data()` use the image
// codecs (imagecodec.dart) and `BLFileSystem` (filesystem.dart).

import 'dart:ffi';
import 'dart:typed_data';

import '../support/nativememory.dart';
import 'api.dart';
import 'array.dart';
import 'filesystem.dart';
import 'format.dart';
import 'geometry.dart';
import 'imagecodec.dart';
import 'imagedecoder.dart';
import 'imageencoder.dart';
import 'imagescale.dart';
import 'object.dart';
import 'pixelconverter.dart';
import 'result.dart';
import 'runtime.dart';
import 'var.dart' show blVarEqualsFuncs;

/// `BLImageInfoFlags`.
abstract final class BLImageInfoFlags {
  static const int kNoFlags = 0;

  /// Progressive mode.
  static const int kProgressive = 0x00000001;
}

/// `BLImageScaleFilter`.
abstract final class BLImageScaleFilter {
  static const int kNone = 0;
  static const int kNearest = 1;
  static const int kBilinear = 2;
  static const int kBicubic = 3;
  static const int kLanczos = 4;
  static const int kMaxValue = 4;
}

/// `BLImageData` - data that describes a raster image.
final class BLImageData {
  /// `pixel_data` buffer (null when the image is empty).
  Uint8List? pixelData;

  /// Byte index of the first scanline in [pixelData].
  int pixelOffset = 0;

  /// Stride in bytes.
  int stride = 0;

  final BLSizeI size = BLSizeI();

  int format = 0;
  int flags = 0;

  /// The native address of the first scanline (upstream's `pixel_data`
  /// pointer), or 0 when [pixelData] is not native memory (the port's
  /// addition, see support/nativememory.dart).
  int get pixelAddress {
    final Uint8List? data = pixelData;
    if (data == null) return 0;
    final int address = NativeMemory.addressOf(data);
    return address != 0 ? address + pixelOffset : 0;
  }

  void reset() {
    pixelData = null;
    pixelOffset = 0;
    stride = 0;
    size.reset();
    format = 0;
    flags = 0;
  }
}

/// `BLImageInfo` - image information provided by image codecs.
final class BLImageInfo {
  final BLSizeI size = BLSizeI();

  /// `density` (`BLSize`: `w`, `h`).
  double densityW = 0.0;
  double densityH = 0.0;

  int flags = 0;
  int depth = 0;
  int planeCount = 0;
  int frameCount = 0;
  int repeatCount = 0;
  String format = '';
  String compression = '';

  void reset() {
    size.reset();
    densityW = 0.0;
    densityH = 0.0;
    flags = 0;
    depth = 0;
    planeCount = 0;
    frameCount = 0;
    repeatCount = 0;
    format = '';
    compression = '';
  }
}

/// `BLImageImpl` + `BLImagePrivateImpl`.
class BLImagePrivateImpl extends BLObjectImpl {
  /// `pixel_data`.
  Uint8List pixelData = Uint8List(0);

  /// Byte index of the first scanline in [pixelData].
  int pixelOffset = 0;

  int stride = 0;
  final BLSizeI size = BLSizeI();
  int format = 0;
  int flags = 0;
  int depth = 0;

  /// `writer_count` (rendering contexts attached to the image).
  int writerCount = 0;

  /// The native address of the first scanline, or 0 when the pixel data is
  /// not native memory (the port's addition).
  int get pixelAddress {
    final int address = dataAddress;
    return address != 0 ? address + pixelOffset : 0;
  }

  Uint8List? _addressData;
  int _address = 0;

  /// `NativeMemory.addressOf(pixelData)`, cached for the buffer (the port's
  /// addition).
  int get dataAddress {
    final Uint8List data = pixelData;
    if (!identical(data, _addressData)) {
      _addressData = data;
      _address = NativeMemory.addressOf(data);
    }
    return _address;
  }

  /// `bl::ImageInternal::free_impl()`.
  @override
  BLResult freeImpl() {
    // Postpone the deletion in case that the image still has writers
    // attached.
    if (writerCount != 0) return BLResultCode.kSuccess;

    if (ObjectInternal.isImplExternal(this)) {
      ObjectInternal.callExternalDestroyFunc(this, pixelData);
    }
    return ObjectInternal.freeImpl(this);
  }
}

/// `BLImageCore` / `BLImage`.
final class BLImage extends BLObjectCore {
  /// `kDefaultSignature`.
  static final int kDefaultSignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kImage) |
          BLObjectInfoBits.kDFlag;

  /// `BLImage()`.
  BLImage() {
    blImageInit(this);
  }

  /// `BLImage(int w, int h, BLFormat format)`.
  BLImage.withSize(int w, int h, int format) {
    blImageInitAs(this, w, h, format);
  }

  /// `BLImage(const BLImage&)` - weak copy (shares the impl).
  BLImage.from(BLImage other) {
    blImageInitWeak(this, other);
  }

  /// `BLImage(BLImage&&)`.
  BLImage.move(BLImage other) {
    blImageInitMove(this, other);
  }

  /// A `BLImage` view of the given detail (upstream's `dcast()`).
  BLImage.view(super.d) : super.view();

  BLImagePrivateImpl get _impl => d.impl! as BLImagePrivateImpl;

  /// `~BLImage()`.
  BLResult destroy() => blImageDestroy(this);

  bool get isNonEmpty => !isEmpty;

  BLResult reset() => blImageReset(this);

  void swap(BLImage other) => d.swap(other.d);

  BLResult assign(BLImage other) => blImageAssignWeak(this, other);

  BLResult assignMove(BLImage other) => blImageAssignMove(this, other);

  BLResult assignDeep(BLImage other) => blImageAssignDeep(this, other);

  bool get isEmpty => format == BLFormat.kNone;

  bool equals(BLImage other) => blImageEquals(this, other);

  BLResult create(int w, int h, int format) =>
      blImageCreate(this, w, h, format);

  BLResult createFromData(int w, int h, int format, Uint8List pixelData,
          int pixelOffset, int stride,
          [int accessFlags = BLDataAccessFlags.kRW,
          BLDestroyExternalDataFunc? destroyFunc,
          Object? userData]) =>
      blImageCreateFromData(this, w, h, format, pixelData, pixelOffset, stride,
          accessFlags, destroyFunc, userData);

  /// `create_from_data()` with native pixel data (the port's equivalent of
  /// upstream's `void* pixel_data`): [pixelAddress] points to the first
  /// (top) scanline and [stride] may be negative. The memory is not owned
  /// by the image; [destroyFunc] is called (with the `Uint8List` view of
  /// the data) when the image impl is destroyed.
  BLResult createFromNativeData(
          int w, int h, int format, Pointer<Void> pixelAddress, int stride,
          [int accessFlags = BLDataAccessFlags.kRW,
          BLDestroyExternalDataFunc? destroyFunc,
          Object? userData]) =>
      blImageCreateFromNativeData(this, w, h, format, pixelAddress.address,
          stride, accessFlags, destroyFunc, userData);

  int get width => _impl.size.w;
  int get height => _impl.size.h;
  BLSizeI get size => _impl.size.copy();
  int get format => _impl.format;
  int get depth => _impl.depth;

  BLResult getData(BLImageData dataOut) => blImageGetData(this, dataOut);

  BLResult makeMutable(BLImageData dataOut) =>
      blImageMakeMutable(this, dataOut);

  BLResult convert(int format) => blImageConvert(this, format);

  /// `read_from_file(file_name[, codecs])`.
  BLResult readFromFile(String fileName, [BLArrayCore? codecs]) =>
      blImageReadFromFile(this, fileName, codecs);

  /// `read_from_data(data[, codecs])` - uses all bytes of [data] unless
  /// [size] is given.
  BLResult readFromData(Uint8List data, [int? size, BLArrayCore? codecs]) =>
      blImageReadFromData(this, data, size ?? data.length, codecs);

  /// `read_from_data(const BLArray<uint8_t>& array[, codecs])`.
  BLResult readFromBuffer(BLArray<int> array, [BLArrayCore? codecs]) =>
      blImageReadFromData(
          this, ArrayInternal.getBytes(array), array.size, codecs);

  /// `write_to_file(file_name[, codec])` - the codec is selected by the file
  /// extension when [codec] is null.
  BLResult writeToFile(String fileName, [BLImageCodecCore? codec]) =>
      blImageWriteToFile(this, fileName, codec);

  /// `write_to_data(dst, codec)` - [dst] is a `BLArray<uint8_t>`.
  BLResult writeToData(BLArray<int> dst, BLImageCodecCore codec) =>
      blImageWriteToData(this, dst, codec);

  /// `BLImage::scale(dst, src, size, filter)`.
  static BLResult scale(BLImage dst, BLImage src, BLSizeI size, int filter) =>
      blImageScale(dst, src, size, filter);

  @override
  bool operator ==(Object other) => other is BLImage && equals(other);

  @override
  int get hashCode => Object.hash(width, height, format);
}

/// `bl::ImageInternal`.
abstract final class ImageInternal {
  static bool isImplMutable(BLImagePrivateImpl impl) =>
      ObjectInternal.isImplMutable(impl);

  static BLResult releaseImplMaybe(BLImagePrivateImpl impl) =>
      ObjectInternal.derefImplAndTestMaybe(impl)
          ? impl.freeImpl()
          : BLResultCode.kSuccess;

  static BLImagePrivateImpl getImpl(BLObjectCore self) =>
      self.d.impl! as BLImagePrivateImpl;

  static BLResult retainInstance(BLObjectCore self, [int n = 1]) {
    assert(self.d.isImage);
    return ObjectInternal.retainInstance(self, n);
  }

  static BLResult releaseInstance(BLObjectCore self) {
    assert(self.d.isImage);
    return releaseImplMaybe(getImpl(self));
  }

  static BLResult replaceInstance(BLObjectCore self, BLObjectCore other) {
    final BLImagePrivateImpl impl = getImpl(self);
    self.d.copyFrom(other.d);
    return releaseImplMaybe(impl);
  }
}

// bl::Image - Globals
// ===================

/// `default_image` (eternal impl, not reference counted).
final BLImagePrivateImpl _defaultImage = BLImagePrivateImpl();

// bl::Image - Constants
// =====================

const int _kLargeDataAlignment = 64;
const int _kLargeDataThreshold = 1024;
const int _kMaxAddressableOffset = 0x7FFFFFFF;

/// `align_up(sizeof(BLImagePrivateImpl), BL_OBJECT_IMPL_ALIGNMENT)` in the
/// 64-bit size model (40 bytes aligned to 16).
const int _kBaseImplSize = 48;

// bl::Image - Utilities
// =====================

int _strideForWidth(int width, int depth) => (width * depth + 7) ~/ 8;

bool _checkSizeAndFormat(int w, int h, int format) =>
    !(((w - 1) & 0xFFFFFFFF) >= BLRuntimeLimits.kMaxImageSize ||
        ((h - 1) & 0xFFFFFFFF) >= BLRuntimeLimits.kMaxImageSize ||
        ((format - 1) & 0xFFFFFFFF) >= BLFormat.kMaxValue);

BLResultT<int> _calcStrideFromCreateParams(int w, int h, int format) {
  if (!_checkSizeAndFormat(w, h, format)) {
    final BLResult result =
        w <= 0 || h <= 0 || ((format - 1) & 0xFFFFFFFF) >= BLFormat.kMaxValue
            ? BLResultCode.kErrorInvalidValue
            : BLResultCode.kErrorImageTooLarge;
    return BLResultT<int>(result, 0);
  } else {
    int bytesPerLine = _strideForWidth(w, blFormatInfo[format].depth);
    final int bytesPerImage = bytesPerLine * h;

    // NOTE: Align the stride to 16 bytes if bytes_per_line is not too small.
    if (bytesPerLine > 256) bytesPerLine = (bytesPerLine + 15) & ~15;

    final BLResult result = bytesPerImage <= _kMaxAddressableOffset
        ? BLResultCode.kSuccess
        : BLResultCode.kErrorImageTooLarge;
    return BLResultT<int>(result, bytesPerLine);
  }
}

BLResult _checkCreateFromDataParams(int w, int h, int format, int stride) {
  if (!_checkSizeAndFormat(w, h, format)) {
    return BLResultCode.kErrorInvalidValue;
  }

  final int minimumStride = _strideForWidth(w, blFormatInfo[format].depth);
  final int bytesPerLine = stride.abs();

  if (bytesPerLine < minimumStride) return BLResultCode.kErrorInvalidValue;

  // Make sure that the image height multiplied by stride is not greater than
  // 2^31 - this makes sure that all pixels are addressable via 32-bit offsets.
  final int bytesPerImage = bytesPerLine * h;
  return bytesPerLine > _kMaxAddressableOffset ||
          bytesPerImage > _kMaxAddressableOffset
      ? BLResultCode.kErrorImageTooLarge
      : BLResultCode.kSuccess;
}

void _copyImageData(Uint8List dstData, int dstIndex, int dstStride,
    Uint8List srcData, int srcIndex, int srcStride, int w, int h, int format) {
  final int bytesPerLine = (w * blFormatInfo[format].depth + 7) ~/ 8;

  if (bytesPerLine == dstStride && bytesPerLine == srcStride) {
    // Special case that happens often - stride equals bytes-per-line.
    dstData.setRange(dstIndex, dstIndex + bytesPerLine * h, srcData, srcIndex);
    return;
  } else {
    // Generic case - there are either gaps or source/destination is a
    // sub-image.
    final int gap = dstStride > 0 ? dstStride - bytesPerLine : 0;
    for (int y = h; y != 0; y--) {
      dstData.setRange(dstIndex, dstIndex + bytesPerLine, srcData, srcIndex);
      dstData.fillRange(
          dstIndex + bytesPerLine, dstIndex + bytesPerLine + gap, 0);

      dstIndex += dstStride;
      srcIndex += srcStride;
    }
  }
}

// bl::Image - Alloc & Free Impl
// =============================

void _initImplData(BLImagePrivateImpl impl, int w, int h, int format,
    Uint8List pixelData, int pixelOffset, int stride) {
  impl.pixelData = pixelData;
  impl.pixelOffset = pixelOffset;
  impl.size.reset(w, h);
  impl.stride = stride;
  impl.format = format;
  impl.flags = 0;
  impl.depth = blFormatInfo[format].depth;
}

BLResult _allocImpl(BLObjectCore self, int w, int h, int format, int stride) {
  assert(w > 0);
  assert(h > 0);
  assert(format != BLFormat.kNone);
  assert(format <= BLFormat.kMaxValue);
  assert(stride > 0);

  final int pixelDataSize = h * stride;

  int implSize = _kBaseImplSize + pixelDataSize;
  if (pixelDataSize >= _kLargeDataThreshold) {
    implSize += _kLargeDataAlignment - blObjectImplAlignment;
  }

  // Pixel data in native memory, aligned to `kLargeDataAlignment` (upstream
  // aligns small data to `BL_OBJECT_IMPL_ALIGNMENT` only) and zeroed.
  final Uint8List pixelData;
  try {
    pixelData = NativeMemory.allocBytes(pixelDataSize);
  } on ArgumentError {
    // package:ffi reports a failed allocation as an ArgumentError.
    return blMakeError(BLResultCode.kErrorOutOfMemory);
  }

  final BLImagePrivateImpl impl = BLImagePrivateImpl();
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImage);
  final BLResult r = blObjectAllocImpl(self, info.bits, impl, implSize);
  if (r != BLResultCode.kSuccess) return r;

  _initImplData(impl, w, h, format, pixelData, 0, stride);
  impl.writerCount = 0;
  return BLResultCode.kSuccess;
}

BLResult _allocExternal(
    BLObjectCore self,
    int w,
    int h,
    int format,
    Uint8List pixelData,
    int pixelOffset,
    int stride,
    bool immutable,
    BLDestroyExternalDataFunc? destroyFunc,
    Object? userData) {
  assert(w > 0);
  assert(h > 0);
  assert(format != BLFormat.kNone);
  assert(format <= BLFormat.kMaxValue);

  final BLImagePrivateImpl impl = BLImagePrivateImpl();
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImage);
  final BLResult r = blObjectAllocImplExternal(
      self, info.bits, impl, _kBaseImplSize, immutable, destroyFunc, userData);
  if (r != BLResultCode.kSuccess) return r;

  _initImplData(impl, w, h, format, pixelData, pixelOffset, stride);
  impl.writerCount = 0;
  return BLResultCode.kSuccess;
}

// bl::Image - API - Init & Destroy
// ================================

/// `bl_image_init()`.
BLResult blImageInit(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kImage].d);
  return BLResultCode.kSuccess;
}

/// `bl_image_init_move()`.
BLResult blImageInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isImage);

  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kImage].d);
  return BLResultCode.kSuccess;
}

/// `bl_image_init_weak()`.
BLResult blImageInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isImage);

  self.d.copyFrom(other.d);
  return ImageInternal.retainInstance(self);
}

/// `bl_image_init_as()`.
BLResult blImageInitAs(BLObjectCore self, int w, int h, int format) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kImage].d);
  return blImageCreate(self, w, h, format);
}

/// `bl_image_init_as_from_data()`.
BLResult blImageInitAsFromData(
    BLObjectCore self,
    int w,
    int h,
    int format,
    Uint8List pixelData,
    int pixelOffset,
    int stride,
    int accessFlags,
    BLDestroyExternalDataFunc? destroyFunc,
    Object? userData) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kImage].d);
  return blImageCreateFromData(self, w, h, format, pixelData, pixelOffset,
      stride, accessFlags, destroyFunc, userData);
}

/// `bl_image_destroy()`.
BLResult blImageDestroy(BLObjectCore self) {
  assert(self.d.isImage);
  return ImageInternal.releaseInstance(self);
}

// bl::Image - API - Reset
// =======================

/// `bl_image_reset()`.
BLResult blImageReset(BLObjectCore self) {
  assert(self.d.isImage);
  return ImageInternal.replaceInstance(
      self, blObjectDefaults[BLObjectType.kImage]);
}

// bl::Image - API - Assign
// ========================

/// `bl_image_assign_move()`.
BLResult blImageAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isImage);
  assert(other.d.isImage);

  final BLObjectCore tmp = BLObjectCore.view(other.d.clone());
  other.d.copyFrom(blObjectDefaults[BLObjectType.kImage].d);
  return ImageInternal.replaceInstance(self, tmp);
}

/// `bl_image_assign_weak()`.
BLResult blImageAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isImage);
  assert(other.d.isImage);

  ImageInternal.retainInstance(other);
  return ImageInternal.replaceInstance(self, other);
}

/// `bl_image_assign_deep()`.
BLResult blImageAssignDeep(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isImage);
  assert(other.d.isImage);

  BLImagePrivateImpl selfImpl = ImageInternal.getImpl(self);
  final BLImagePrivateImpl otherImpl = ImageInternal.getImpl(other);

  final BLSizeI size = otherImpl.size.copy();
  final int format = otherImpl.format;

  if (format == BLFormat.kNone) return blImageReset(self);

  final BLImageData dummyImageData = BLImageData();
  if (identical(selfImpl, otherImpl)) {
    return blImageMakeMutable(self, dummyImageData);
  }

  final BLResult r = blImageCreate(self, size.w, size.h, format);
  if (r != BLResultCode.kSuccess) return r;
  selfImpl = ImageInternal.getImpl(self);

  _copyImageData(
      selfImpl.pixelData,
      selfImpl.pixelOffset,
      selfImpl.stride,
      otherImpl.pixelData,
      otherImpl.pixelOffset,
      otherImpl.stride,
      size.w,
      size.h,
      format);
  return BLResultCode.kSuccess;
}

// bl::Image - API - Create
// ========================

/// `bl_image_create()`.
BLResult blImageCreate(BLObjectCore self, int w, int h, int format) {
  assert(self.d.isImage);

  final BLResultT<int> result = _calcStrideFromCreateParams(w, h, format);
  if (result.code != BLResultCode.kSuccess) {
    if ((w | h) == 0 && format == BLFormat.kNone) {
      return blImageReset(self);
    } else {
      return blMakeError(result.code);
    }
  }

  final BLImagePrivateImpl selfImpl = ImageInternal.getImpl(self);
  if (selfImpl.size.w == w &&
      selfImpl.size.h == h &&
      selfImpl.format == format) {
    if (ObjectInternal.isImplMutable(selfImpl) &&
        !ObjectInternal.isImplExternal(selfImpl)) {
      return BLResultCode.kSuccess;
    }
  }

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = _allocImpl(newO, w, h, format, result.value);
  if (r != BLResultCode.kSuccess) return r;

  return ImageInternal.replaceInstance(self, newO);
}

/// `bl_image_create_from_data()`. [pixelOffset] is the byte index of the
/// first (top) scanline in [pixelData].
BLResult blImageCreateFromData(
    BLObjectCore self,
    int w,
    int h,
    int format,
    Uint8List pixelData,
    int pixelOffset,
    int stride,
    int accessFlags,
    BLDestroyExternalDataFunc? destroyFunc,
    Object? userData) {
  assert(self.d.isImage);

  final BLResult result = _checkCreateFromDataParams(w, h, format, stride);
  if (result != BLResultCode.kSuccess) return blMakeError(result);

  final BLImagePrivateImpl selfImpl = ImageInternal.getImpl(self);
  final bool immutable = (accessFlags & BLDataAccessFlags.kWrite) == 0;

  if (ObjectInternal.isImplExternal(selfImpl) &&
      ObjectInternal.isImplRefCountEqualToBase(selfImpl) &&
      selfImpl.writerCount == 0) {
    // OPTIMIZATION: If the user code calls BLImage::create_from_data() for
    // every frame, use the same Impl if the `ref_count == 1` and the Impl is
    // external.
    ObjectInternal.callExternalDestroyFunc(selfImpl, selfImpl.pixelData);
    ObjectInternal.initExternalDestroyFunc(selfImpl, destroyFunc, userData);
    ObjectInternal.initRefCountToBase(selfImpl, immutable);

    _initImplData(selfImpl, w, h, format, pixelData, pixelOffset, stride);
    return BLResultCode.kSuccess;
  } else {
    final BLObjectCore newO = BLObjectCore();
    final BLResult r = _allocExternal(newO, w, h, format, pixelData,
        pixelOffset, stride, immutable, destroyFunc, userData);
    if (r != BLResultCode.kSuccess) return r;

    return ImageInternal.replaceInstance(self, newO);
  }
}

/// `bl_image_create_from_data()` with native pixel data (the port's
/// addition): [pixelAddress] is the address of the first (top) scanline.
/// The data is exposed as a non-owning `Uint8List` view
/// ([NativeMemory.view]) that covers all scanlines.
BLResult blImageCreateFromNativeData(
    BLObjectCore self,
    int w,
    int h,
    int format,
    int pixelAddress,
    int stride,
    int accessFlags,
    BLDestroyExternalDataFunc? destroyFunc,
    Object? userData) {
  assert(self.d.isImage);

  final BLResult result = _checkCreateFromDataParams(w, h, format, stride);
  if (result != BLResultCode.kSuccess) return blMakeError(result);
  if (pixelAddress == 0) return blMakeError(BLResultCode.kErrorInvalidValue);

  final int bytesPerLine = _strideForWidth(w, blFormatInfo[format].depth);
  final int first =
      stride >= 0 ? pixelAddress : pixelAddress + (h - 1) * stride;
  final Uint8List view =
      NativeMemory.view(first, (h - 1) * stride.abs() + bytesPerLine);
  return blImageCreateFromData(self, w, h, format, view, pixelAddress - first,
      stride, accessFlags, destroyFunc, userData);
}

// bl::Image - API - Accessors
// ===========================

/// `bl_image_get_data()`.
BLResult blImageGetData(BLObjectCore self, BLImageData dataOut) {
  assert(self.d.isImage);
  final BLImagePrivateImpl selfImpl = ImageInternal.getImpl(self);

  dataOut.pixelData = selfImpl.pixelData;
  dataOut.pixelOffset = selfImpl.pixelOffset;
  dataOut.stride = selfImpl.stride;
  dataOut.size.resetTo(selfImpl.size);
  dataOut.format = selfImpl.format;
  dataOut.flags = 0;
  return BLResultCode.kSuccess;
}

/// `bl_image_make_mutable()`.
BLResult blImageMakeMutable(BLObjectCore self, BLImageData dataOut) {
  assert(self.d.isImage);
  final BLImagePrivateImpl selfImpl = ImageInternal.getImpl(self);

  final BLSizeI size = selfImpl.size.copy();
  final int format = selfImpl.format;

  if (format != BLFormat.kNone && !ImageInternal.isImplMutable(selfImpl)) {
    final BLObjectCore newO = BLObjectCore();
    final BLResult r = _allocImpl(newO, size.w, size.h, format,
        _strideForWidth(size.w, blFormatInfo[format].depth));
    if (r != BLResultCode.kSuccess) return r;

    final BLImagePrivateImpl newImpl = ImageInternal.getImpl(newO);
    dataOut.pixelData = newImpl.pixelData;
    dataOut.pixelOffset = newImpl.pixelOffset;
    dataOut.stride = newImpl.stride;
    dataOut.size.resetTo(size);
    dataOut.format = format;
    dataOut.flags = 0;

    _copyImageData(
        newImpl.pixelData,
        newImpl.pixelOffset,
        newImpl.stride,
        selfImpl.pixelData,
        selfImpl.pixelOffset,
        selfImpl.stride,
        size.w,
        size.h,
        format);

    return ImageInternal.replaceInstance(self, newO);
  } else {
    dataOut.pixelData = selfImpl.pixelData;
    dataOut.pixelOffset = selfImpl.pixelOffset;
    dataOut.stride = selfImpl.stride;
    dataOut.size.resetTo(size);
    dataOut.format = format;
    dataOut.flags = 0;
    return BLResultCode.kSuccess;
  }
}

// bl::Image - API - Convert
// =========================

/// `bl_image_convert()`.
BLResult blImageConvert(BLObjectCore self, int format) {
  assert(self.d.isImage);
  final BLImagePrivateImpl selfImpl = ImageInternal.getImpl(self);

  final int srcFormat = selfImpl.format;
  int dstFormat = format;

  if (dstFormat == srcFormat) return BLResultCode.kSuccess;

  if (dstFormat == FormatExt.kXRGB32) dstFormat = FormatExt.kFRGB32;

  if (srcFormat == FormatExt.kNone) {
    return blMakeError(BLResultCode.kErrorNotInitialized);
  }

  BLResult result = BLResultCode.kSuccess;
  final BLPixelConverterCore pc = BLPixelConverter();

  final BLSizeI size = selfImpl.size.copy();
  final BLFormatInfo di = blFormatInfo[dstFormat];
  final BLFormatInfo si = blFormatInfo[srcFormat];

  // Save some cycles by calling `bl_pixel_converter_init_internal` as we
  // don't need to sanitize the destination and source formats in this case.
  if (blPixelConverterInitInternal(
          pc, di, si, BLPixelConverterCreateFlags.kNoFlags) !=
      BLResultCode.kSuccess) {
    // Built-in formats should always have a built-in converter.
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  if (di.depth == si.depth && ImageInternal.isImplMutable(selfImpl)) {
    // Prefer in-place conversion if the depths are equal and the image
    // mutable.
    pc.convertFunc(
        pc,
        selfImpl.pixelData,
        selfImpl.pixelOffset,
        selfImpl.stride,
        selfImpl.pixelData,
        selfImpl.pixelOffset,
        selfImpl.stride,
        size.w,
        size.h,
        null);
    selfImpl.format = format;
  } else {
    final BLObjectCore dstImage = BLObjectCore();
    result = blImageInitAs(dstImage, size.w, size.h, format);

    if (result == BLResultCode.kSuccess) {
      final BLImagePrivateImpl dstImpl = ImageInternal.getImpl(dstImage);
      final BLPixelConverterOptions opt = BLPixelConverterOptions();

      opt.gap = dstImpl.stride.abs() - size.w * (dstImpl.depth ~/ 8);
      pc.convertFunc(
          pc,
          dstImpl.pixelData,
          dstImpl.pixelOffset,
          dstImpl.stride,
          selfImpl.pixelData,
          selfImpl.pixelOffset,
          selfImpl.stride,
          size.w,
          size.h,
          opt);

      return ImageInternal.replaceInstance(self, dstImage);
    }
  }

  blPixelConverterReset(pc);
  return result;
}

// bl::Image - API - Equality & Comparison
// =======================================

/// `bl_image_equals()`.
bool blImageEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isImage);
  assert(b.d.isImage);

  final BLImagePrivateImpl aImpl = ImageInternal.getImpl(a);
  final BLImagePrivateImpl bImpl = ImageInternal.getImpl(b);

  if (identical(aImpl, bImpl)) return true;

  if (!aImpl.size.equals(bImpl.size) || aImpl.format != bImpl.format) {
    return false;
  }

  final int w = aImpl.size.w;
  final int h = aImpl.size.h;

  final Uint8List aData = aImpl.pixelData;
  final Uint8List bData = bImpl.pixelData;
  int aIndex = aImpl.pixelOffset;
  int bIndex = bImpl.pixelOffset;

  final int aStride = aImpl.stride;
  final int bStride = bImpl.stride;

  final int bytesPerLine = (w * blFormatInfo[aImpl.format].depth + 7) ~/ 8;
  for (int y = 0; y < h; y++) {
    for (int i = 0; i < bytesPerLine; i++) {
      if (aData[aIndex + i] != bData[bIndex + i]) return false;
    }
    aIndex += aStride;
    bIndex += bStride;
  }

  return true;
}

// bl::Image - API - Scale
// =======================

/// `bl_image_scale()`.
BLResult blImageScale(
    BLObjectCore dst, BLObjectCore src, BLSizeI size, int filter) {
  assert(dst.d.isImage);
  assert(src.d.isImage);

  BLImagePrivateImpl srcImpl = ImageInternal.getImpl(src);
  if (srcImpl.format == BLFormat.kNone) return blImageReset(dst);

  final ImageScaleContext scaleCtx = ImageScaleContext();
  BLResult r = scaleCtx.create(size, srcImpl.size, filter);
  if (r != BLResultCode.kSuccess) return r;

  final int format = srcImpl.format;
  final int tw = scaleCtx.dstWidth;
  final int th = scaleCtx.srcHeight;

  final BLImage tmp = BLImage();
  final BLImageData buf = BLImageData();

  if (th == scaleCtx.dstHeight || tw == scaleCtx.srcWidth) {
    // Only horizontal or vertical scale.

    // Move to `tmp` so it's not destroyed by `dst->create()`.
    if (identical(dst, src) || identical(dst.d, src.d)) {
      blImageAssignWeak(tmp, src);
    }

    r = blImageCreate(dst, scaleCtx.dstWidth, scaleCtx.dstHeight, format);
    if (r != BLResultCode.kSuccess) return r;
    r = blImageMakeMutable(dst, buf);
    if (r != BLResultCode.kSuccess) return r;

    if (th == scaleCtx.dstHeight) {
      scaleCtx.processHorzData(buf.pixelData!, buf.pixelOffset, buf.stride,
          srcImpl.pixelData, srcImpl.pixelOffset, srcImpl.stride, format);
    } else {
      scaleCtx.processVertData(buf.pixelData!, buf.pixelOffset, buf.stride,
          srcImpl.pixelData, srcImpl.pixelOffset, srcImpl.stride, format);
    }
  } else {
    // Both horizontal and vertical scale.
    r = tmp.create(tw, th, format);
    if (r != BLResultCode.kSuccess) return r;
    r = tmp.makeMutable(buf);
    if (r != BLResultCode.kSuccess) return r;
    scaleCtx.processHorzData(buf.pixelData!, buf.pixelOffset, buf.stride,
        srcImpl.pixelData, srcImpl.pixelOffset, srcImpl.stride, format);

    srcImpl = ImageInternal.getImpl(tmp);
    r = blImageCreate(dst, scaleCtx.dstWidth, scaleCtx.dstHeight, format);
    if (r != BLResultCode.kSuccess) return r;
    r = blImageMakeMutable(dst, buf);
    if (r != BLResultCode.kSuccess) return r;

    scaleCtx.processVertData(buf.pixelData!, buf.pixelOffset, buf.stride,
        srcImpl.pixelData, srcImpl.pixelOffset, srcImpl.stride, format);
  }

  // `~BLImage()` of `tmp`.
  tmp.destroy();
  return BLResultCode.kSuccess;
}

// bl::Image - API - Read File
// ===========================

/// `bl_image_read_from_file()`.
BLResult blImageReadFromFile(
    BLObjectCore self, String fileName, BLArrayCore? codecs) {
  assert(self.d.isImage);

  final BLArray<int> buffer = BLArray.uint8();
  BLResult r = BLFileSystem.readFile(fileName, buffer);
  if (r != BLResultCode.kSuccess) return r;

  if (buffer.isEmpty) return blMakeError(BLResultCode.kErrorFileEmpty);

  final Uint8List data = ArrayInternal.getBytes(buffer);
  final BLImageCodec codec = BLImageCodec();
  r = blImageCodecFindByData(codec, data, buffer.size, codecs);
  if (r != BLResultCode.kSuccess) return r;

  if ((codec.features & BLImageCodecFeatures.kRead) == 0) {
    return blMakeError(BLResultCode.kErrorImageDecoderNotProvided);
  }

  final BLImageDecoder decoder = BLImageDecoder();
  r = codec.createDecoder(decoder);
  if (r != BLResultCode.kSuccess) return r;
  r = decoder.readFrame(BLImage.view(self.d), data, buffer.size);

  // `~BLImageDecoder()`, `~BLImageCodec()` and `~BLArray()`.
  decoder.destroy();
  codec.destroy();
  buffer.reset();
  return r;
}

// bl::Image - API - Read Data
// ===========================

/// `bl_image_read_from_data()`.
BLResult blImageReadFromData(
    BLObjectCore self, Uint8List data, int size, BLArrayCore? codecs) {
  assert(self.d.isImage);

  final BLImageCodec codec = BLImageCodec();
  BLResult r = blImageCodecFindByData(codec, data, size, codecs);
  if (r != BLResultCode.kSuccess) return r;

  if ((codec.features & BLImageCodecFeatures.kRead) == 0) {
    return blMakeError(BLResultCode.kErrorImageDecoderNotProvided);
  }

  final BLImageDecoder decoder = BLImageDecoder();
  r = codec.createDecoder(decoder);
  if (r != BLResultCode.kSuccess) return r;
  r = decoder.readFrame(BLImage.view(self.d), data, size);

  // `~BLImageDecoder()` and `~BLImageCodec()`.
  decoder.destroy();
  codec.destroy();
  return r;
}

// bl::Image - API - Write File
// ============================

BLResult _writeToFileInternal(
    BLObjectCore self, String fileName, BLImageCodecCore codec) {
  assert(self.d.isImage);
  assert(codec.d.isImageCodec);

  final BLArray<int> buffer = BLArray.uint8();
  BLResult r = blImageWriteToData(self, buffer, codec);
  if (r == BLResultCode.kSuccess) {
    r = BLFileSystem.writeFileFromArray(fileName, buffer);
  }
  buffer.reset();
  return r;
}

/// `bl_image_write_to_file()`.
BLResult blImageWriteToFile(
    BLObjectCore self, String fileName, BLImageCodecCore? codec) {
  assert(self.d.isImage);

  if (codec == null) {
    final BLImageCodec localCodec = BLImageCodec();
    BLResult r = localCodec.findByExtension(fileName);
    if (r != BLResultCode.kSuccess) return r;
    r = _writeToFileInternal(self, fileName, localCodec);
    localCodec.destroy();
    return r;
  } else {
    assert(codec.d.isImageCodec);
    return _writeToFileInternal(self, fileName, codec);
  }
}

// bl::Image - API - Write Data
// ============================

/// `bl_image_write_to_data()` - [dst] is a `BLArray<uint8_t>`.
BLResult blImageWriteToData(
    BLObjectCore self, BLArrayCore dst, BLImageCodecCore codec) {
  assert(self.d.isImage);
  assert(codec.d.isImageCodec);

  final BLImageCodec c = BLImageCodec.view(codec.d);
  if ((c.features & BLImageCodecFeatures.kWrite) == 0) {
    return blMakeError(BLResultCode.kErrorImageEncoderNotProvided);
  }

  final BLImageEncoder encoder = BLImageEncoder();
  BLResult r = c.createEncoder(encoder);
  if (r != BLResultCode.kSuccess) return r;
  r = blImageEncoderWriteFrame(encoder, dst, BLImage.view(self.d));

  // `~BLImageEncoder()`.
  encoder.destroy();
  return r;
}

// bl::Image - Runtime Registration
// ================================

/// `bl_image_rt_init()`.
void blImageRtInit(BLRuntimeContext rt) {
  blObjectDefaultsRaw[BLObjectType.kImage].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImage), _defaultImage);
  // `bl_var_equals()` calls `bl_image_equals()` (see var.dart).
  blVarEqualsFuncs[BLObjectType.kImage] = blImageEquals;
}
