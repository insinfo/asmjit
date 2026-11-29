// Port of blend2d/core/imageencoder.h and imageencoder.cpp
// (`BLImageEncoder`). See imagecodec.dart for the Dart representation of
// virtual objects.

import 'array.dart';
import 'image.dart';
import 'imagecodec.dart';
import 'object.dart';
import 'result.dart';
import 'runtime.dart';

/// `BLImageEncoderVirt` - virtual function table of image encoders.
class BLImageEncoderVirt extends BLObjectVirt {
  /// `restart`.
  final BLResult Function(BLImageEncoderImpl impl) restart;

  /// `write_frame` - [dst] is a `BLArray<uint8_t>`.
  final BLResult Function(
      BLImageEncoderImpl impl, BLArrayCore dst, BLImage image) writeFrame;

  const BLImageEncoderVirt({
    required super.destroy,
    super.getProperty,
    super.setProperty,
    required this.restart,
    required this.writeFrame,
  });
}

/// `BLImageEncoderImpl` - image encoder [impl].
class BLImageEncoderImpl extends BLObjectVirtImpl {
  /// Codec that created this encoder.
  final BLImageCodecCore codec = BLImageCodecCore();

  /// Last faulty result (if failed).
  BLResult lastResult = BLResultCode.kSuccess;

  /// Handle in case that this encoder wraps a thirdparty library.
  Object? handle;

  /// Current frame index.
  int frameIndex = 0;

  /// Position in source buffer.
  int bufferIndex = 0;

  /// `ctor(virt, codec)`.
  BLImageEncoderImpl(BLImageEncoderVirt super.virt, BLImageCodecCore codec_) {
    blImageCodecInitWeak(codec, codec_);
  }

  /// The virtual function table (`virt`).
  BLImageEncoderVirt get encoderVirt => virt as BLImageEncoderVirt;

  /// `dtor()`.
  void dtor() {
    blImageCodecDestroy(codec);
  }
}

/// `BLImageEncoderCore` - image encoder [C API].
class BLImageEncoderCore extends BLObjectCore {
  BLImageEncoderCore();

  /// A view of the given detail (upstream's `dcast()`).
  BLImageEncoderCore.view(super.d) : super.view();
}

/// `BLImageEncoder` - image encoder [C++ API].
final class BLImageEncoder extends BLImageEncoderCore {
  /// `kDefaultSignature`.
  static final int kDefaultSignature =
      BLObjectInfo.packTypeWithMarker(BLObjectType.kImageEncoder) |
          BLObjectInfoBits.kDFlag;

  /// `BLImageEncoder()`.
  BLImageEncoder() {
    blImageEncoderInit(this);
  }

  /// `BLImageEncoder(const BLImageEncoder&)` - weak copy.
  BLImageEncoder.from(BLImageEncoderCore other) {
    blImageEncoderInitWeak(this, other);
  }

  /// `BLImageEncoder(BLImageEncoder&&)`.
  BLImageEncoder.move(BLImageEncoderCore other) {
    blImageEncoderInitMove(this, other);
  }

  BLImageEncoderImpl get _impl => d.impl! as BLImageEncoderImpl;

  /// `~BLImageEncoder()`.
  BLResult destroy() => blImageEncoderDestroy(this);

  /// `reset()`.
  BLResult reset() => blImageEncoderReset(this);

  /// `swap()`.
  void swap(BLImageEncoderCore other) => d.swap(other.d);

  /// `assign(const BLImageEncoderCore&)`.
  BLResult assign(BLImageEncoderCore other) =>
      blImageEncoderAssignWeak(this, other);

  /// `assign(BLImageEncoderCore&&)`.
  BLResult assignMove(BLImageEncoderCore other) =>
      blImageEncoderAssignMove(this, other);

  /// `is_valid()`.
  bool get isValid => _impl.lastResult != BLResultCode.kErrorNotInitialized;

  /// `equals()`.
  bool equals(BLImageEncoderCore other) => identical(d.impl, other.d.impl);

  @override
  bool operator ==(Object other) =>
      other is BLImageEncoderCore && equals(other);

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
  BLResult restart() => blImageEncoderRestart(this);

  /// `write_frame(dst, image)` - encodes [image] into [dst] (a
  /// `BLArray<uint8_t>`, see [BLArray.uint8]).
  BLResult writeFrame(BLArray<int> dst, BLImage image) =>
      blImageEncoderWriteFrame(this, dst, image);
}

// bl::ImageEncoder - Globals
// ==========================

/// `default_encoder` (eternal virtual impl), created by
/// [blImageEncoderRtInit] (its codec is the default codec).
BLImageEncoderImpl? _defaultEncoder;

const BLImageEncoderVirt _defaultEncoderVirt = BLImageEncoderVirt(
  destroy: _blImageEncoderImplDestroy,
  getProperty: blObjectImplGetProperty,
  setProperty: blObjectImplSetProperty,
  restart: _blImageEncoderImplRestart,
  writeFrame: _blImageEncoderImplWriteFrame,
);

// bl::ImageEncoder - API - Init & Destroy
// =======================================

/// `bl_image_encoder_init()`.
BLResult blImageEncoderInit(BLImageEncoderCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kImageEncoder].d);
  return BLResultCode.kSuccess;
}

/// `bl_image_encoder_init_move()`.
BLResult blImageEncoderInitMove(
    BLImageEncoderCore self, BLImageEncoderCore other) {
  assert(!identical(self, other));
  assert(other.d.isImageEncoder);

  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kImageEncoder].d);
  return BLResultCode.kSuccess;
}

/// `bl_image_encoder_init_weak()`.
BLResult blImageEncoderInitWeak(
    BLImageEncoderCore self, BLImageEncoderCore other) {
  assert(!identical(self, other));
  assert(other.d.isImageEncoder);

  return blObjectPrivateInitWeakTagged(self, other);
}

/// `bl_image_encoder_destroy()`.
BLResult blImageEncoderDestroy(BLImageEncoderCore self) =>
    ObjectInternal.releaseVirtualInstance(self);

// bl::ImageEncoder - API - Reset
// ==============================

/// `bl_image_encoder_reset()`.
BLResult blImageEncoderReset(BLImageEncoderCore self) {
  assert(self.d.isImageEncoder);
  return ObjectInternal.replaceVirtualInstance(
      self, blObjectDefaults[BLObjectType.kImageEncoder]);
}

// bl::ImageEncoder - API - Assign
// ===============================

/// `bl_image_encoder_assign_move()`.
BLResult blImageEncoderAssignMove(
    BLImageEncoderCore self, BLImageEncoderCore other) {
  assert(self.d.isImageEncoder);
  assert(other.d.isImageEncoder);

  final BLObjectCore tmp = BLObjectCore.view(other.d.clone());
  other.d.copyFrom(blObjectDefaults[BLObjectType.kImageEncoder].d);
  return ObjectInternal.replaceVirtualInstance(self, tmp);
}

/// `bl_image_encoder_assign_weak()`.
BLResult blImageEncoderAssignWeak(
    BLImageEncoderCore self, BLImageEncoderCore other) {
  assert(self.d.isImageEncoder);
  assert(other.d.isImageEncoder);

  return ObjectInternal.assignVirtualInstance(self, other);
}

// bl::ImageEncoder - API - Interface
// ==================================

/// `bl_image_encoder_restart()`.
BLResult blImageEncoderRestart(BLImageEncoderCore self) {
  assert(self.d.isImageEncoder);
  final BLImageEncoderImpl selfImpl = self.d.impl! as BLImageEncoderImpl;

  return selfImpl.encoderVirt.restart(selfImpl);
}

/// `bl_image_encoder_write_frame()`.
BLResult blImageEncoderWriteFrame(
    BLImageEncoderCore self, BLArrayCore dst, BLImage src) {
  assert(self.d.isImageEncoder);
  final BLImageEncoderImpl selfImpl = self.d.impl! as BLImageEncoderImpl;

  return selfImpl.encoderVirt.writeFrame(selfImpl, dst, src);
}

// bl::ImageEncoder - Virtual Functions (Null)
// ===========================================

BLResult _blImageEncoderImplDestroy(BLObjectImpl impl) => BLResultCode.kSuccess;

BLResult _blImageEncoderImplRestart(BLImageEncoderImpl impl) =>
    BLResultCode.kErrorInvalidState;

BLResult _blImageEncoderImplWriteFrame(
        BLImageEncoderImpl impl, BLArrayCore dst, BLImage image) =>
    BLResultCode.kErrorInvalidState;

// bl::ImageEncoder - Runtime Registration
// =======================================

/// `bl_image_encoder_rt_init()`.
void blImageEncoderRtInit(BLRuntimeContext rt) {
  // Initialize default BLImageEncoder.
  final BLImageEncoderImpl impl = _defaultEncoder ??= BLImageEncoderImpl(
      _defaultEncoderVirt,
      BLImageCodecCore.view(blObjectDefaultsRaw[BLObjectType.kImageCodec].d));
  impl.lastResult = BLResultCode.kErrorNotInitialized;

  blObjectDefaultsRaw[BLObjectType.kImageEncoder].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kImageEncoder), impl);
}
