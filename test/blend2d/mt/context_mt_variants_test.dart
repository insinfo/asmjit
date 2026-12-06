// Mode B variants of the asynchronous rendering context
// (doc/design_multithread.md §15): B2 (hybrid: jobs on worker isolates,
// bands on native threads), B3 (pipelined batches), `BLContext.flushAsync()`,
// the chaos test of both and the exception safety of flushes and `end()`.
//
// The upstream parity of every variant is checked by context_mt_test.dart;
// here the variants are compared with variant B1 (and mode A) on workloads
// with many jobs and batches, and the machinery is checked to be active.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/font.dart';
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart'
    show PipeDynamicRuntime;
import 'package:asmjit/src/blend2d/raster/mtlayout.dart';
import 'package:asmjit/src/blend2d/raster/native/nativebands.dart'
    show NativeBandCode;
import 'package:asmjit/src/blend2d/raster/rastercontext.dart';
import 'package:asmjit/src/blend2d/raster/workermanager.dart';
import 'package:asmjit/src/blend2d/threading/nativethread.dart';
import 'package:test/test.dart';

import 'mt_support.dart';

const int _w = 256;
const int _h = 192;

final class _Lcg {
  _Lcg(this.s);
  int s;
  int next() => s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
  double unit() => (next() >>> 8) / 16777216.0;
}

/// Records a workload with many jobs (strokes, paths with more than 10
/// vertices, text) and several batches (a small command queue limit).
void _draw(BLContext ctx, BLFont font, int seed, {int count = 900}) {
  final _Lcg r = _Lcg(seed);
  final BLGradient lin =
      BLGradient.linear(BLLinearGradientValues(0, 0, _w * 1.0, _h * 1.0));
  lin.addStopRgba32(0.0, BLRgba32(0xFF0000FF));
  lin.addStopRgba32(1.0, BLRgba32(0x8000FF00));
  final Uint8List text = Uint8List.fromList('Hello, World!'.codeUnits);
  ctx.setStrokeWidth(1.5);
  for (int i = 0; i < count; i++) {
    final double x = r.unit() * (_w - 24);
    final double y = r.unit() * (_h - 24);
    final BLRgba32 c = BLRgba32(r.next() | 0x40000000);
    if (i % 7 == 0) {
      ctx.setFillStyle(lin);
    } else {
      ctx.setFillStyle(c);
    }
    ctx.setStrokeStyle(c);
    switch (i % 6) {
      case 0:
        ctx.fillRect(BLRect(x, y, 13.5, 9.25));
      case 1:
        ctx.strokeCircle(BLCircle(x + 8, y + 8, 7.0));
      case 2:
        final List<BLPoint> poly = <BLPoint>[
          for (int k = 0; k < 14; k++)
            BLPoint(x + r.unit() * 24, y + r.unit() * 24),
        ];
        ctx.fillPolygon(poly);
      case 3:
        ctx.fillUtf8Text(
            BLPoint(x, y + 16), font, BLContextTextView(text, 0, text.length));
      case 4:
        ctx.fillCircle(BLCircle(x + 6, y + 6, 6.0));
      default:
        ctx.strokeRect(BLRect(x, y, 17.0, 11.0));
    }
  }
}

BLImage _image() => BLImage.withSize(_w, _h, BLFormat.kPRGB32);

Uint8List _pixels(BLImage img) {
  final BLImageData d = BLImageData();
  img.getData(d);
  return Uint8List.fromList(d.pixelData!.sublist(
      d.pixelOffset, d.pixelOffset + d.stride * (d.size.h - 1) + _w * 4));
}

BLContextCreateInfo _cci(int n, int backend, {bool pipelined = false}) =>
    BLContextCreateInfo(
        threadCount: n,
        threadingBackend: backend,
        pipelinedBatches: pipelined,
        commandQueueLimit: 256);

WorkerManager _mgr(BLContext ctx) =>
    (ctx.d.impl! as BLRasterContextImpl).workerMgr!;

void main() {
  final bool supported = PipeDynamicRuntime.isAvailable &&
      const BLNativeThreadBackend().isAvailable &&
      NativeBandCode.instance != null;
  final String? skip =
      supported ? null : 'needs JIT pipelines and native threads (mode B)';

  final BLFontFace face = BLFontFace();
  final BLFont font = BLFont();

  setUpAll(() async {
    expect(face.createFromFile('test/data/fonts/ABeeZee-Regular.ttf'),
        BLResultCode.kSuccess);
    font.createFromFace(face, 14.0);
    await mtSetUpThreadPool(7);
  });

  Uint8List render(BLContextCreateInfo cci, {int seed = 1}) {
    final BLImage img = _image();
    final BLContext ctx = BLContext();
    expect(ctx.begin(img, cci), BLResultCode.kSuccess);
    ctx.clearAll();
    _draw(ctx, font, seed);
    expect(ctx.end(), BLResultCode.kSuccess);
    return _pixels(img);
  }

  group('variants', () {
    late final Uint8List reference;
    setUpAll(() {
      if (supported) {
        reference = render(_cci(4, BLContextThreadingBackend.kNativeThreads));
      }
    });

    test('B2 (hybrid): worker isolates process jobs, same pixels as B1', () {
      final BLImage img = _image();
      final BLContext ctx = BLContext();
      ctx.begin(img, _cci(4, BLContextThreadingBackend.kHybrid));
      final WorkerManager mgr = _mgr(ctx);
      expect(mgr.nativeBands, isNotNull);
      expect(mgr.jobThreadCount, 3);
      ctx.clearAll();
      _draw(ctx, font, 1);
      ctx.flush(BLContextFlushFlags.kSync);
      int batches = 0;
      for (int i = 0; i < mgr.jobThreadCount; i++) {
        batches += NativeMem.u64(mgr.slot(i) + WorkerSlotLayout.kBatchCounter);
      }
      expect(batches, greaterThan(0), reason: 'isolates took part in jobs');
      ctx.end();
      expect(_pixels(img), reference);
    });

    test('B3 (pipelined): batches render while the next one is recorded', () {
      for (final int backend in <int>[
        BLContextThreadingBackend.kNativeThreads,
        BLContextThreadingBackend.kHybrid
      ]) {
        final BLImage img = _image();
        final BLContext ctx = BLContext();
        ctx.begin(img, _cci(4, backend, pipelined: true));
        final WorkerManager mgr = _mgr(ctx);
        expect(mgr.pipelined, isTrue);
        expect(ctx.threadCount, 4);
        ctx.clearAll();
        _draw(ctx, font, 1);
        // The command queue limit (256) made earlier batches flush without
        // waiting: the last one may still be in flight.
        expect(mgr.batchSeq, greaterThan(1));
        ctx.end();
        expect(_pixels(img), reference, reason: 'backend $backend');
      }
    });

    test('all variants and mode A give the same pixels', () {
      for (final int n in <int>[1, 2, 8]) {
        final Uint8List b1 =
            render(_cci(n, BLContextThreadingBackend.kNativeThreads), seed: n);
        expect(
            render(_cci(n, BLContextThreadingBackend.kIsolates), seed: n), b1);
        expect(render(_cci(n, BLContextThreadingBackend.kHybrid), seed: n), b1);
        expect(
            render(
                _cci(n, BLContextThreadingBackend.kNativeThreads,
                    pipelined: true),
                seed: n),
            b1);
        expect(
            render(_cci(n, BLContextThreadingBackend.kHybrid, pipelined: true),
                seed: n),
            b1);
      }
    });

    test('flushAsync()', () async {
      for (final bool pipelined in <bool>[false, true]) {
        final BLImage img = _image();
        final BLContext ctx = BLContext();
        ctx.begin(
            img,
            _cci(4, BLContextThreadingBackend.kNativeThreads,
                pipelined: pipelined));
        ctx.clearAll();
        _draw(ctx, font, 1);
        expect(await ctx.flushAsync(), BLResultCode.kSuccess);
        final WorkerManager mgr = _mgr(ctx);
        expect(mgr.inFlight, isNull);
        expect(mgr.pendingFlushes, isEmpty);
        expect(_pixels(img), reference, reason: 'pipelined: $pipelined');
        // Several futures, the last one completes last.
        _draw(ctx, font, 2, count: 300);
        final Future<BLResult> f1 = ctx.flushAsync();
        _draw(ctx, font, 3, count: 300);
        final Future<BLResult> f2 = ctx.flushAsync();
        expect(await f2, BLResultCode.kSuccess);
        expect(await f1, BLResultCode.kSuccess);
        expect(await ctx.flushAsync(), BLResultCode.kSuccess);
        ctx.end();
      }
      // Synchronous contexts.
      final BLContext sync = BLContext.forImage(_image());
      expect(await sync.flushAsync(), BLResultCode.kSuccess);
      sync.end();
    });

    test('chaos (random delays in jobs and in the producer)', () {
      final List<String> failures = <String>[];
      try {
        for (final (int backend, bool pipelined) in <(int, bool)>[
          (BLContextThreadingBackend.kHybrid, false),
          (BLContextThreadingBackend.kNativeThreads, true),
          (BLContextThreadingBackend.kHybrid, true),
        ]) {
          for (int seed = 1; seed <= 3; seed++) {
            BLRasterMtDebug.chaosSeed = seed * 7919;
            final Uint8List got =
                render(_cci(4, backend, pipelined: pipelined));
            BLRasterMtDebug.chaosSeed = 0;
            if (!_same(got, reference)) {
              failures.add('backend $backend pipelined $pipelined seed $seed');
            }
          }
        }
      } finally {
        BLRasterMtDebug.chaosSeed = 0;
      }
      expect(failures, isEmpty);
    });
  }, skip: skip);

  group('exception safety', () {
    for (final (String name, int backend, bool pipelined)
        in <(String, int, bool)>[
      ('mode A', BLContextThreadingBackend.kIsolates, false),
      ('B2', BLContextThreadingBackend.kHybrid, false),
      ('B3', BLContextThreadingBackend.kNativeThreads, true),
    ]) {
      test('a flush that throws with active workers ($name)', () {
        final BLContextCreateInfo cci = _cci(4, backend, pipelined: pipelined)
          ..flags = backend == BLContextThreadingBackend.kIsolates
              ? BLContextCreateFlags.kDisableJit
              : 0;
        final Uint8List before = render(cci);
        final BLImage img = _image();
        final BLContext ctx = BLContext();
        ctx.begin(img, cci);
        ctx.clearAll();
        _draw(ctx, font, 5, count: 200);
        BLRasterMtDebug.throwInFlush = true;
        try {
          expect(() => ctx.flush(BLContextFlushFlags.kSync), throwsStateError);
        } finally {
          BLRasterMtDebug.throwInFlush = false;
        }
        // Later flushes render nothing; end() detaches and releases.
        expect(
            ctx.flush(BLContextFlushFlags.kSync), isNot(BLResultCode.kSuccess));
        expect(ctx.end(), BLResultCode.kSuccess);
        expect(ctx.accumulatedErrorFlags, 0, reason: 'detached context');

        // The workers are healthy: a new context renders as before.
        expect(
            render(_cci(4, backend, pipelined: pipelined)..flags = cci.flags),
            before);
      }, skip: backend == BLContextThreadingBackend.kIsolates ? null : skip);
    }
  });
}

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
