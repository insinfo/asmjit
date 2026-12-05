// Images backed by native memory (the port's addition, see
// lib/src/blend2d/support/nativememory.dart): pixel data of images created
// by Blend2D is native memory exposed as a `Uint8List`, external data is
// either a Dart buffer or native memory, and the JIT pipelines use native
// pixels in place (other data goes through the copying path, which must
// give the same pixels).

import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart'
    show PipeDynamicRuntime;
import 'package:asmjit/src/blend2d/support/nativememory.dart';
import 'package:ffi/ffi.dart' as ffi;
import 'package:test/test.dart';

BLImageData _data(BLImage img) {
  final BLImageData d = BLImageData();
  expect(img.getData(d), BLResultCode.kSuccess);
  return d;
}

/// Pixels of [img] row by row (without the stride gaps).
Uint8List _pixels(BLImage img) {
  final BLImageData d = _data(img);
  final int bpl = img.width * (img.depth ~/ 8);
  final Uint8List out = Uint8List(bpl * img.height);
  for (int y = 0; y < img.height; y++) {
    out.setRange(
        y * bpl, (y + 1) * bpl, d.pixelData!, d.pixelOffset + y * d.stride);
  }
  return out;
}

/// Renders a scene that uses box, analytic and pattern fills.
void _draw(BLImage img, int createFlags) {
  final BLImage sprite = BLImage.withSize(16, 16, BLFormat.kPRGB32);
  {
    final BLImageData d = BLImageData();
    sprite.makeMutable(d);
    for (int i = 0; i < 16 * 16 * 4; i++) {
      d.pixelData![d.pixelOffset + i] = (i * 37 + 11) & 0xFF;
    }
    // Premultiplied: alpha must be >= the color components.
    for (int i = 0; i < 16 * 16; i++) {
      d.pixelData![d.pixelOffset + i * 4 + 3] = 0xFF;
    }
  }
  final BLContext ctx =
      BLContext.forImage(img, BLContextCreateInfo(flags: createFlags));
  ctx.fillAll(BLRgba32(0xFF202020));
  ctx.setFillStyle(BLRgba32(0xC0FF8040));
  ctx.fillRect(BLRectI(3, 5, 40, 17));
  ctx.fillCircle(BLCircle(50.0, 40.0, 23.5));
  ctx.setFillStyle(
      BLPattern.withImage(sprite, extendMode: BLExtendMode.kRepeat));
  ctx.fillTriangle(BLTriangle(5.0, 60.0, 70.0, 10.5, 77.0, 61.0));
  ctx.blitImage(BLPoint(20.25, 30.5), sprite);
  ctx.end();
}

void main() {
  group('NativeMemory', () {
    test('allocBytes is aligned, zeroed and registered', () {
      for (final int size in <int>[1, 63, 64, 1000, 70000]) {
        final Uint8List b = NativeMemory.allocBytes(size);
        final int address = NativeMemory.addressOf(b);
        expect(address, isNot(0));
        expect(address & 63, 0);
        expect(b.length, size);
        expect(b.every((int v) => v == 0), isTrue);
        b[size - 1] = 0xA5;
        expect(Pointer<Uint8>.fromAddress(address + size - 1).value, 0xA5);
      }
      expect(NativeMemory.allocBytes(0).length, 0);
      expect(NativeMemory.isNative(NativeMemory.allocBytes(0)), isFalse);
      expect(() => NativeMemory.allocBytes(-1), throwsArgumentError);
    });

    test('typed allocations and views', () {
      final Uint32List c = NativeMemory.allocUint32(100);
      final Uint64List w = NativeMemory.allocUint64(100, alignment: 16);
      expect(NativeMemory.addressOf(c) & 63, 0);
      expect(NativeMemory.addressOf(w) & 15, 0);
      w[99] = -1;
      expect(
          Pointer<Int64>.fromAddress(NativeMemory.addressOf(w) + 99 * 8).value,
          -1);

      final Pointer<Uint8> p = ffi.calloc<Uint8>(32);
      try {
        final Uint8List v = NativeMemory.view(p.address, 32);
        expect(NativeMemory.addressOf(v), p.address);
        v[5] = 9;
        expect(p[5], 9);
      } finally {
        ffi.calloc.free(p);
      }
    });

    test('Dart lists and sublist views are not native', () {
      final Uint8List b = NativeMemory.allocBytes(256);
      expect(NativeMemory.addressOf(Uint8List(16)), 0);
      expect(NativeMemory.addressOf(Uint8List.sublistView(b, 0, 16)), 0);
      expect(NativeMemory.addressOf(b.buffer.asUint32List()), 0);
    });
  });

  group('BLImage native data', () {
    test('created images are native, aligned and zeroed', () {
      for (final int format in <int>[
        BLFormat.kPRGB32,
        BLFormat.kXRGB32,
        BLFormat.kA8
      ]) {
        final BLImage img = BLImage.withSize(37, 11, format);
        final BLImageData d = _data(img);
        expect(d.pixelAddress, isNot(0));
        expect(d.pixelAddress & 63, 0);
        expect(NativeMemory.addressOf(d.pixelData!), d.pixelAddress);
        expect(d.pixelData!.length, d.stride * 11);
        expect(d.pixelData!.every((int v) => v == 0), isTrue);
        img.reset();
      }
    });

    test('weak copies share the data, make_mutable() copies it', () {
      final BLImage a = BLImage.withSize(64, 64, BLFormat.kPRGB32);
      final BLImageData da = BLImageData();
      a.makeMutable(da);
      da.pixelData!.fillRange(0, da.pixelData!.length, 0x5A);

      final BLImage b = BLImage.from(a);
      expect(_data(b).pixelAddress, da.pixelAddress);

      final BLImageData db = BLImageData();
      expect(b.makeMutable(db), BLResultCode.kSuccess);
      expect(db.pixelAddress, isNot(da.pixelAddress));
      expect(db.pixelAddress, isNot(0));
      expect(_pixels(b), _pixels(a));
      db.pixelData![db.pixelOffset] = 1;
      expect(da.pixelData![da.pixelOffset], 0x5A);

      final BLImage c = BLImage();
      expect(c.assignDeep(a), BLResultCode.kSuccess);
      expect(_data(c).pixelAddress, isNot(da.pixelAddress));
      expect(c.equals(a), isTrue);

      // Views obtained before the release stay valid (the memory is owned
      // by the list, released when it becomes unreachable).
      final Uint8List view = da.pixelData!;
      a.reset();
      expect(view[0], 0x5A);
      b.reset();
      c.reset();
    });

    test('convert() and scale() produce native images', () {
      final BLImage img = BLImage.withSize(20, 10, BLFormat.kPRGB32);
      final BLImageData d = BLImageData();
      img.makeMutable(d);
      for (int i = 0; i < d.pixelData!.length; i++) {
        d.pixelData![i] = i & 0xFF;
      }
      expect(img.convert(BLFormat.kA8), BLResultCode.kSuccess);
      expect(_data(img).pixelAddress, isNot(0));

      final BLImage dst = BLImage();
      expect(
          BLImage.scale(dst, img, BLSizeI(33, 7), BLImageScaleFilter.kBilinear),
          BLResultCode.kSuccess);
      expect(_data(dst).pixelAddress, isNot(0));
    });

    test('decoded images are native and round-trip', () {
      final BLImage img = BLImage.withSize(31, 17, BLFormat.kPRGB32);
      _draw(img, BLContextCreateFlags.kDisableJit);
      final BLImageCodec codec = BLImageCodec();
      expect(codec.findByName('PNG'), BLResultCode.kSuccess);
      final BLArray<int> buf = BLArray.uint8();
      expect(img.writeToData(buf, codec), BLResultCode.kSuccess);

      final BLImage back = BLImage();
      expect(back.readFromBuffer(buf), BLResultCode.kSuccess);
      expect(_data(back).pixelAddress, isNot(0));
      expect(_pixels(back), _pixels(img));
    });

    test('external Dart data is not native', () {
      final Uint8List data = Uint8List(16 * 8 * 4);
      final BLImage img = BLImage();
      expect(img.createFromData(16, 8, BLFormat.kPRGB32, data, 0, 64),
          BLResultCode.kSuccess);
      expect(_data(img).pixelAddress, 0);
      expect(identical(_data(img).pixelData, data), isTrue);
    });

    test('external native data (positive and negative stride)', () {
      const int w = 9, h = 5, stride = 48;
      final Pointer<Uint8> mem = ffi.calloc<Uint8>(stride * h);
      try {
        for (int i = 0; i < stride * h; i++) {
          mem[i] = (i * 7) & 0xFF;
        }
        Object? destroyed;
        final BLImage img = BLImage();
        expect(
            img.createFromNativeData(w, h, BLFormat.kPRGB32, mem.cast(), stride,
                BLDataAccessFlags.kRW, (impl, data, user) {
              destroyed = user;
            }, 'user'),
            BLResultCode.kSuccess);
        BLImageData d = _data(img);
        expect(d.pixelAddress, mem.address);
        expect(d.stride, stride);
        expect(
            d.pixelData![d.pixelOffset + stride + 3], (stride + 3) * 7 & 0xFF);

        // Bottom-up: the first scanline is the last row in memory.
        final BLImage flipped = BLImage();
        expect(
            flipped.createFromNativeData(
                w,
                h,
                BLFormat.kPRGB32,
                Pointer<Void>.fromAddress(mem.address + (h - 1) * stride),
                -stride),
            BLResultCode.kSuccess);
        d = _data(flipped);
        expect(d.pixelAddress, mem.address + (h - 1) * stride);
        for (int y = 0; y < h; y++) {
          expect(d.pixelData![d.pixelOffset + y * d.stride],
              mem[(h - 1 - y) * stride]);
        }

        expect(destroyed, isNull);
        img.reset();
        expect(destroyed, 'user');
        flipped.reset();

        expect(
            BLImage()
                .createFromNativeData(w, h, BLFormat.kPRGB32, nullptr, stride),
            BLResultCode.kErrorInvalidValue);
      } finally {
        ffi.calloc.free(mem);
      }
    });

    final Object? jitSkip = PipeDynamicRuntime.isAvailable
        ? null
        : 'JIT pipelines are not available on this host';

    for (final int format in <int>[
      BLFormat.kPRGB32,
      BLFormat.kXRGB32,
      BLFormat.kA8
    ]) {
      test('JIT renders native and Dart destinations alike (format $format)',
          () {
        const int w = 83, h = 71;
        // Native destination, rendered in place.
        final BLImage native = BLImage.withSize(w, h, format);
        _draw(native, 0);

        // Dart destination with the same alignment (the copying path).
        final int depth = BLImage.withSize(1, 1, format).depth ~/ 8;
        final int stride = w * depth;
        final Uint8List data = Uint8List(stride * h);
        final BLImage dart = BLImage();
        expect(dart.createFromData(w, h, format, data, 0, stride),
            BLResultCode.kSuccess);
        _draw(dart, 0);
        expect(_pixels(native), _pixels(dart));

        // Native external data (the caller's memory).
        final Pointer<Uint8> mem = ffi.calloc<Uint8>(stride * h + 64);
        try {
          final Pointer<Void> p =
              Pointer<Void>.fromAddress((mem.address + 63) & ~63);
          final BLImage ext = BLImage();
          expect(ext.createFromNativeData(w, h, format, p, stride),
              BLResultCode.kSuccess);
          _draw(ext, 0);
          expect(_pixels(ext), _pixels(dart));
          ext.reset();
        } finally {
          ffi.calloc.free(mem);
        }
      }, skip: jitSkip);
    }
  });
}
