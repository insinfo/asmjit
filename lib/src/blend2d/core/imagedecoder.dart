// Port of blend2d/core/imagedecoder.h and imagedecoder.cpp
// (`BLImageDecoder`). See imagecodec.dart for the Dart representation of
// virtual objects and of the data passed to decoders.

import 'dart:typed_data';

import 'array.dart';
import 'image.dart';
import 'imagecodec.dart';
import 'object.dart';
import 'result.dart';
import 'runtime.dart';

/// `BLImageDecoderVirt` - virtual function table of image decoders.
class BLImageDecoderVirt extends BLObjectVirt {
  /// `restart`.
  final BLResult Function(BLImageDecoderImpl impl) restart;

  /// `read_info` - [infoOut] may be null.
  final BLResult Function(BLImageDecoderImpl impl, BLImageInfo? infoOut,
      Uint8List data, int size) readInfo;

  /// `read_frame`.
  final BLResult Function(
          BLImageDecoderImpl impl, BLImage imageOut, Uint8List data, int size)
      readFrame;

  const BLImageDecoderVirt({
    required super.destroy,
    super.getProperty,
    super.setProperty,
    required this.restart,
    required this.readInfo,
    required this.readFrame,
  });
}

/// `BLImageDecoderImpl` - image decoder [impl].
class BLImageDecoderImpl extends BLObjectVirtImpl {
  /// Codec that created this decoder.
  final BLImageCodecCore codec = BLImageCodecCore();

  /// Last faulty result (if failed).
  BLResult lastResult = BLResultCode.kSuccess;

  /// Handle in case that this decoder wraps a thirdparty library.
  Object? handle;

  /// Current frame index.
  int frameIndex = 0;

  /// Position in source buffer.
  int bufferIndex = 0;

  /// `ctor(virt, codec)`.
  BLImageDecoderImpl(BLImageDecoderVirt super.virt, BLImageCodecCore codec_) {
    blImageCodecInitWeak(codec, codec_);
  }

  /// The virtual function table (`virt`).
  BLImageDecoderVirt get decoderVirt => virt as BLImageDecoderVirt;

  /// `dtor()`.
  void dtor() {
    blImageCodecDestroy(codec);
  }
}

/// `BLImageDecoderCore` - image decoder [C API].
class BLImageDecoderCore extends BLObjectCore {
  BLImageDecoderCore();

  /// A view of the given detail (upstream's `dcast()`).
  BLImageDecoderCore.view(super.d) : super.view();
}

/// `BLImageDecoder` - image decoder [C++ API].
final class BLImageDecoder extends BLImageDecoderCore {
  /// `kDefaultSignature`.
  static final int kDefaultSignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kImageDecoder) |
          BLObjectInfoBits.kDFlag;

  /// `BLImageDecoder()`.
  BLImageDecoder() {
    blImageDecoderInit(this);
  }

  /// `BLImageDecoder(const BLImageDecoder&)` - weak copy.
  BLImageDecoder.from(BLImageDecoderCore other) {
    blImageDecoderInitWeak(this, other);
  }

  /// `BLImageDecoder(BLImageDecoder&&)`.
  BLImageDecoder.move(BLImageDecoderCore other) {
    blImageDecoderInitMove(this, other);
  }

  BLImageDecoderImpl get _impl => d.impl! as BLImageDecoderImpl;

  /// `~BLImageDecoder()`.
  BLResult destroy() => blImageDecoderDestroy(this);

  /// `reset()`.
  BLResult reset() => blImageDecoderReset(this);

  /// `swap()`.
  void swap(BLImageDecoderCore other) => d.swap(other.d);

  /// `assign(const BLImageDecoderCore&)`.
  BLResult assign(BLImageDecoderCore other) =>
      blImageDecoderAssignWeak(this, other);

  /// `assign(BLImageDecoderCore&&)`.
  BLResult assignMove(BLImageDecoderCore other) =>
      blImageDecoderAssignMove(this, other);

  /// `is_valid()`.
  bool get isValid => _impl.lastResult != BLResultCode.kErrorNotInitialized;

  /// `equals()`.
  bool equals(BLImageDecoderCore other) => identical(d.impl, other.d.impl);

  @override
  bool operator ==(Object other) =>
      other is BLImageDecoderCore && equals(other);

  @override
  int get hashCode => identityHashCode(d.impl);

  /// `codec()`.
  BLImageCodec get codec => BLImageCodec.view(_impl.codec.d);

  /// `last_result()`.
  BLResult get lastResult => _impl.lastResult;

  /// `frame_index()`.
  int get frameIndex => _impl.frameIndex;

  /// `buffer_index()`.
  int get bufferIndex => _impl.bufferIndex;

  /// `get_property()` (`BL_DEFINE_OBJECT_PROPERTY_API`).
  BLResult getProperty(String name, BLObjectCore valueOut) =>
      blObjectGetProperty(this, name, valueOut);

  /// `set_property()` (`BL_DEFINE_OBJECT_PROPERTY_API`).
  BLResult setProperty(String name, BLObjectCore value) =>
      blObjectSetProperty(this, name, value);

  /// `restart()`.
  BLResult restart() => blImageDecoderRestart(this);

  /// `read_info(dst, data)` - uses all bytes of [data] unless [size] is
  /// given.
  BLResult readInfo(BLImageInfo dst, Uint8List data, [int? size]) =>
      blImageDecoderReadInfo(this, dst, data, size ?? data.length);

  /// `read_info(dst, const BLArray<uint8_t>& buffer)`.
  BLResult readInfoFromBuffer(BLImageInfo dst, BLArray<int> buffer) =>
      blImageDecoderReadInfo(
          this, dst, ArrayInternal.getBytes(buffer), buffer.size);

  /// `read_frame(dst, data)` - uses all bytes of [data] unless [size] is
  /// given.
  BLResult readFrame(BLImage dst, Uint8List data, [int? size]) =>
      blImageDecoderReadFrame(this, dst, data, size ?? data.length);

  /// `read_frame(dst, const BLArray<uint8_t>& buffer)`.
  BLResult readFrameFromBuffer(BLImage dst, BLArray<int> buffer) =>
      blImageDecoderReadFrame(
          this, dst, ArrayInternal.getBytes(buffer), buffer.size);
}

// bl::ImageDecoder - Globals
// ==========================

/// `default_decoder` (eternal virtual impl), created by
/// [blImageDecoderRtInit] (its codec is the default codec).
BLImageDecoderImpl? _defaultDecoder;

const BLImageDecoderVirt _defaultDecoderVirt = BLImageDecoderVirt(
  destroy: _blImageDecoderImplDestroy,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  restart: _blImageDecoderImplRestart,
  readInfo: _blImageDecoderImplReadInfo,
  readFrame: _blImageDecoderImplReadFrame,
);

// bl::ImageDecoder - API - Init & Destroy
// =======================================

/// `bl_image_decoder_init()`.
BLResult blImageDecoderInit(BLImageDecoderCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kImageDecoder].d);
  return BLResultCode.kSuccess;
}

/// `bl_image_decoder_init_move()`.
BLResult blImageDecoderInitMove(
    BLImageDecoderCore self, BLImageDecoderCore other) {
  assert(!identical(self, other));
  assert(other.d.isImageDecoder);

  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kImageDecoder].d);
  return BLResultCode.kSuccess;
}

/// `bl_image_decoder_init_weak()`.
BLResult blImageDecoderInitWeak(
    BLImageDecoderCore self, BLImageDecoderCore other) {
  assert(!identical(self, other));
  assert(other.d.isImageDecoder);

  return blObjectPrivateInitWeakTagged(self, other);
}

/// `bl_image_decoder_destroy()`.
BLResult blImageDecoderDestroy(BLImageDecoderCore self) =>
    ObjectInternal.releaseVirtualInstance(self);

// bl::ImageDecoder - API - Reset
// ==============================

/// `bl_image_decoder_reset()`.
BLResult blImageDecoderReset(BLImageDecoderCore self) {
  assert(self.d.isImageDecoder);
  return ObjectInternal.replaceVirtualInstance(
      self, blObjectDefaults[BLObjectType.kImageDecoder]);
}

// bl::ImageDecoder - API - Assign
// ===============================

/// `bl_image_decoder_assign_move()`.
BLResult blImageDecoderAssignMove(
    BLImageDecoderCore self, BLImageDecoderCore other) {
  assert(self.d.isImageDecoder);
  assert(other.d.isImageDecoder);

  final BLObjectCore tmp = BLObjectCore.view(other.d.clone());
  other.d.copyFrom(blObjectDefaults[BLObjectType.kImageDecoder].d);
  return ObjectInternal.replaceVirtualInstance(self, tmp);
}

/// `bl_image_decoder_assign_weak()`.
BLResult blImageDecoderAssignWeak(
    BLImageDecoderCore self, BLImageDecoderCore other) {
  assert(self.d.isImageDecoder);
  assert(other.d.isImageDecoder);

  return ObjectInternal.assignVirtualInstance(self, other);
}

// bl::ImageDecoder - API - Interface
// ==================================

/// `bl_image_decoder_restart()`.
BLResult blImageDecoderRestart(BLImageDecoderCore self) {
  assert(self.d.isImageDecoder);
  final BLImageDecoderImpl selfImpl = self.d.impl! as BLImageDecoderImpl;

  return selfImpl.decoderVirt.restart(selfImpl);
}

/// `bl_image_decoder_read_info()`.
BLResult blImageDecoderReadInfo(
    BLImageDecoderCore self, BLImageInfo? infoOut, Uint8List data, int size) {
  assert(self.d.isImageDecoder);
  final BLImageDecoderImpl selfImpl = self.d.impl! as BLImageDecoderImpl;

  return selfImpl.decoderVirt.readInfo(selfImpl, infoOut, data, size);
}

/// `bl_image_decoder_read_frame()`.
BLResult blImageDecoderReadFrame(
    BLImageDecoderCore self, BLImage imageOut, Uint8List data, int size) {
  assert(self.d.isImageDecoder);
  final BLImageDecoderImpl selfImpl = self.d.impl! as BLImageDecoderImpl;

  return selfImpl.decoderVirt.readFrame(selfImpl, imageOut, data, size);
}

// bl::ImageDecoder - Virtual Functions (Null)
// ===========================================

BLResult _blImageDecoderImplDestroy(BLObjectImpl impl) => BLResultCode.kSuccess;

BLResult _blImageDecoderImplRestart(BLImageDecoderImpl impl) =>
    BLResultCode.kErrorInvalidState;

BLResult _blImageDecoderImplReadInfo(BLImageDecoderImpl impl,
        BLImageInfo? infoOut, Uint8List data, int size) =>
    BLResultCode.kErrorInvalidState;

BLResult _blImageDecoderImplReadFrame(
        BLImageDecoderImpl impl, BLImage imageOut, Uint8List data, int size) =>
    BLResultCode.kErrorInvalidState;

// bl::ImageDecoder - Runtime Registration
// =======================================

/// `bl_image_decoder_rt_init()`.
void blImageDecoderRtInit(BLRuntimeContext rt) {
  // Initialize default BLImageDecoder.
  final BLImageDecoderImpl impl = _defaultDecoder ??= BLImageDecoderImpl(
      _defaultDecoderVirt,
      BLImageCodecCore.view(blObjectDefaultsRaw[BLObjectType.kImageCodec].d));
  impl.lastResult = BLResultCode.kErrorNotInitialized;

  blObjectDefaultsRaw[BLObjectType.kImageDecoder].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageDecoder), impl);
}

/// Shared helper of the built-in decoders: `memcpy(info_out, &image_info,
/// sizeof(BLImageInfo))`.
void blImageInfoCopy(BLImageInfo dst, BLImageInfo src) {
  dst.size.resetTo(src.size);
  dst.densityW = src.densityW;
  dst.densityH = src.densityH;
  dst.flags = src.flags;
  dst.depth = src.depth;
  dst.planeCount = src.planeCount;
  dst.frameCount = src.frameCount;
  dst.repeatCount = src.repeatCount;
  dst.format = src.format;
  dst.compression = src.compression;
}
