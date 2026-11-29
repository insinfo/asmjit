// Port of blend2d/core/image_test.cpp (UNIT image) plus checks of the
// object model integration (defaults, copy-on-write, external data).

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry_int.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/object.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:test/test.dart';

const int kSize = 256;

ByteData _bd(BLImageData d) => ByteData.view(d.pixelData!.buffer,
    d.pixelData!.offsetInBytes, d.pixelData!.lengthInBytes);

void main() {
  test('BLImage::create() and BLImage::make_mutable()', () {
    final BLImage img0 = BLImage();
    final BLImage img1 = BLImage();

    expect(img0.create(kSize, kSize, BLFormat.kPRGB32), BLResultCode.kSuccess);
    expect(img1.create(kSize, kSize, BLFormat.kPRGB32), BLResultCode.kSuccess);

    expect(img0.width, kSize);
    expect(img0.height, kSize);
    expect(img0.format, BLFormat.kPRGB32);

    expect(img1.width, kSize);
    expect(img1.height, kSize);
    expect(img1.format, BLFormat.kPRGB32);

    final BLImageData imgData0 = BLImageData();
    final BLImageData imgData1 = BLImageData();

    expect(img0.makeMutable(imgData0), BLResultCode.kSuccess);
    expect(img1.makeMutable(imgData1), BLResultCode.kSuccess);

    expect(imgData0.size.w, kSize);
    expect(imgData0.size.h, kSize);
    expect(imgData0.format, BLFormat.kPRGB32);

    expect(imgData1.size.w, kSize);
    expect(imgData1.size.h, kSize);
    expect(imgData1.format, BLFormat.kPRGB32);

    // Direct memory manipulation.
    for (int y = 0; y < kSize; y++) {
      final int r0 = imgData0.pixelOffset + y * imgData0.stride;
      final int r1 = imgData1.pixelOffset + y * imgData1.stride;
      imgData0.pixelData!.fillRange(r0, r0 + kSize * 4, y & 0xFF);
      imgData1.pixelData!.fillRange(r1, r1 + kSize * 4, y & 0xFF);
    }

    expect(img0.equals(img1), isTrue);
  });

  test('BLImage::create() and BLImage::convert()', () {
    final BLImage img0 = BLImage();
    final BLImage img1 = BLImage();

    expect(img0.create(kSize, kSize, BLFormat.kPRGB32), BLResultCode.kSuccess);
    expect(img1.create(kSize, kSize, BLFormat.kA8), BLResultCode.kSuccess);

    expect(img0.width, kSize);
    expect(img0.height, kSize);
    expect(img0.format, BLFormat.kPRGB32);

    expect(img1.width, kSize);
    expect(img1.height, kSize);
    expect(img1.format, BLFormat.kA8);

    final BLImageData imgData0 = BLImageData();
    final BLImageData imgData1 = BLImageData();

    expect(img0.makeMutable(imgData0), BLResultCode.kSuccess);
    expect(img1.makeMutable(imgData1), BLResultCode.kSuccess);

    final ByteData line0 = _bd(imgData0);
    for (int y = 0; y < kSize; y++) {
      final int r0 = imgData0.pixelOffset + y * imgData0.stride;
      final int r1 = imgData1.pixelOffset + y * imgData1.stride;
      for (int x = 0; x < kSize; x++) {
        line0.setUint32(r0 + x * 4, ((x + y) & 0xFF) << 24, Endian.little);
        imgData1.pixelData![r1 + x] = (x + y) & 0xFF;
      }
    }

    expect(img0.convert(BLFormat.kA8), BLResultCode.kSuccess);
    expect(img0.equals(img1), isTrue);
  });

  test('BLImage::create_from_data()', () {
    final Uint8List externalData = Uint8List(kSize * kSize * 4);

    final BLImage img = BLImage();
    final BLImageData imgData = BLImageData();

    // Test create_from_data() without a destroy handler.
    expect(
        img.createFromData(kSize, kSize, BLFormat.kPRGB32, externalData, 0,
            kSize * 4, BLDataAccessFlags.kRW),
        BLResultCode.kSuccess);
    expect(img.width, kSize);
    expect(img.height, kSize);
    expect(img.format, BLFormat.kPRGB32);

    expect(img.makeMutable(imgData), BLResultCode.kSuccess);
    expect(imgData.size.w, kSize);
    expect(imgData.size.h, kSize);
    expect(imgData.format, BLFormat.kPRGB32);
    expect(identical(imgData.pixelData, externalData), isTrue);

    expect(img.reset(), BLResultCode.kSuccess);

    // Test create_from_data() with a destroy handler.
    Object? destroyedData;
    int destroyCount = 0;
    final Object userData = Object();
    Object? receivedUserData;

    void destroyFunc(BLObjectImpl impl, Object? externalData, Object? user) {
      destroyCount++;
      destroyedData = externalData;
      receivedUserData = user;
    }

    expect(
        img.createFromData(kSize, kSize, BLFormat.kPRGB32, externalData, 0,
            kSize * 4, BLDataAccessFlags.kRW, destroyFunc, userData),
        BLResultCode.kSuccess);
    expect(img.width, kSize);
    expect(img.height, kSize);
    expect(img.format, BLFormat.kPRGB32);

    expect(img.makeMutable(imgData), BLResultCode.kSuccess);
    expect(imgData.size.w, kSize);
    expect(imgData.size.h, kSize);
    expect(imgData.format, BLFormat.kPRGB32);
    expect(identical(imgData.pixelData, externalData), isTrue);

    // Verify our info is zero initialized.
    expect(destroyedData, isNull);
    expect(destroyCount, 0);

    // Destroy the image, should call the destroy handler.
    expect(img.reset(), BLResultCode.kSuccess);

    // Verify the destroy handler was called once.
    expect(identical(destroyedData, externalData), isTrue);
    expect(identical(receivedUserData, userData), isTrue);
    expect(destroyCount, 1);
  });

  test('BLImage reference counting', () {
    final BLImage img0 = BLImage();
    final BLImageData imgData0 = BLImageData();

    expect(img0.create(kSize, kSize, BLFormat.kPRGB32), BLResultCode.kSuccess);
    expect(img0.makeMutable(imgData0), BLResultCode.kSuccess);

    final ByteData bd = _bd(imgData0);
    for (int y = 0; y < kSize; y++) {
      final int row = imgData0.pixelOffset + y * imgData0.stride;
      for (int x = 0; x < kSize; x++) {
        bd.setUint32(row + x * 4, ((x + y) & 0xFF) << 24, Endian.little);
      }
    }

    final BLImage img1 = BLImage.from(img0);
    expect(img0, img1);

    final BLImageData imgData1 = BLImageData();
    expect(img0.makeMutable(imgData0), BLResultCode.kSuccess);
    expect(img1.makeMutable(imgData1), BLResultCode.kSuccess);

    expect(identical(imgData0.pixelData, imgData1.pixelData), isFalse);
    expect(img0, img1);
  });

  test('BLImage defaults, reset and object model', () {
    final BLImage img = BLImage();
    expect(img.isEmpty, isTrue);
    expect(img.d.infoBits, BLImage.kDefaultSignature);
    expect(img.d.isImage, isTrue);
    expect(img.width, 0);
    expect(img.format, BLFormat.kNone);

    expect(img.create(0, 0, BLFormat.kNone), BLResultCode.kSuccess);
    expect(
        img.create(-1, 1, BLFormat.kPRGB32), BLResultCode.kErrorInvalidValue);
    expect(img.create(65536, 1, BLFormat.kPRGB32),
        BLResultCode.kErrorImageTooLarge);

    expect(img.create(10, 10, BLFormat.kXRGB32), BLResultCode.kSuccess);
    expect(img.d.isRefCountedObject, isTrue);
    expect(img.d.impl!.refCount, 1);

    final BLImage copy = BLImage.from(img);
    expect(img.d.impl!.refCount, 2);
    expect(copy.destroy(), BLResultCode.kSuccess);
    expect(img.d.impl!.refCount, 1);

    final BLImage moved = BLImage.move(img);
    expect(img.isEmpty, isTrue);
    expect(moved.width, 10);

    expect(moved.reset(), BLResultCode.kSuccess);
    expect(moved.d.infoBits, BLImage.kDefaultSignature);

    // Convert of an empty image.
    expect(moved.convert(BLFormat.kPRGB32), BLResultCode.kErrorNotInitialized);
  });

  test('BLImage::scale()', () {
    final BLImage src = BLImage.withSize(8, 8, BLFormat.kPRGB32);
    final BLImageData d = BLImageData();
    src.makeMutable(d);
    final ByteData bd = _bd(d);
    for (int y = 0; y < 8; y++) {
      for (int x = 0; x < 8; x++) {
        bd.setUint32(
            d.pixelOffset + y * d.stride + x * 4, 0xFF808080, Endian.little);
      }
    }

    final BLImage dst = BLImage();
    expect(
        BLImage.scale(dst, src, BLSizeI(16, 4), BLImageScaleFilter.kBilinear),
        BLResultCode.kSuccess);
    expect(dst.width, 16);
    expect(dst.height, 4);

    // A constant image stays constant.
    final BLImageData o = BLImageData();
    dst.getData(o);
    final ByteData ob = _bd(o);
    for (int y = 0; y < 4; y++) {
      for (int x = 0; x < 16; x++) {
        expect(
            ob.getUint32(o.pixelOffset + y * o.stride + x * 4, Endian.little),
            0xFF808080);
      }
    }

    expect(BLImage.scale(dst, src, BLSizeI(16, 4), BLImageScaleFilter.kNone),
        BLResultCode.kErrorInvalidValue);
  });
}
