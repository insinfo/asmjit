// Port of blend2d-testing/bench/bl_bench_backend.{h,cpp} (constants,
// BenchParams, BenchRandom and the Backend base of bl_bench).
library;

import 'package:asmjit/blend2d.dart';

import 'bl_bench_app.dart';
import 'jsonbuilder.dart';
import 'shape_data.dart';

/// `BackendKind`.
abstract final class BackendKind {
  static const int kBlend2D = 0;
  static const int kAGG = 1;
  static const int kCairo = 2;
  static const int kQt = 3;
  static const int kSkia = 4;
  static const int kJUCE = 5;
  static const int kCoreGraphics = 6;

  static const int kMaxValue = kCoreGraphics;
}

/// `TestKind`.
abstract final class TestKind {
  static const int kFillAlignedRect = 0;
  static const int kFillSmoothRect = 1;
  static const int kFillRotatedRect = 2;
  static const int kFillSmoothRound = 3;
  static const int kFillRotatedRound = 4;
  static const int kFillTriangle = 5;
  static const int kFillPolygon10NZ = 6;
  static const int kFillPolygon10EO = 7;
  static const int kFillPolygon20NZ = 8;
  static const int kFillPolygon20EO = 9;
  static const int kFillPolygon40NZ = 10;
  static const int kFillPolygon40EO = 11;
  static const int kFillButterfly = 12;
  static const int kFillFish = 13;
  static const int kFillDragon = 14;
  static const int kFillWorld = 15;

  static const int kStrokeAlignedRect = 16;
  static const int kStrokeSmoothRect = 17;
  static const int kStrokeRotatedRect = 18;
  static const int kStrokeSmoothRound = 19;
  static const int kStrokeRotatedRound = 20;
  static const int kStrokeTriangle = 21;
  static const int kStrokePolygon10 = 22;
  static const int kStrokePolygon20 = 23;
  static const int kStrokePolygon40 = 24;
  static const int kStrokeButterfly = 25;
  static const int kStrokeFish = 26;
  static const int kStrokeDragon = 27;
  static const int kStrokeWorld = 28;

  static const int kMaxValue = kStrokeWorld;
}

/// `StyleKind`.
abstract final class StyleKind {
  static const int kSolid = 0;
  static const int kLinearPad = 1;
  static const int kLinearRepeat = 2;
  static const int kLinearReflect = 3;
  static const int kRadialPad = 4;
  static const int kRadialRepeat = 5;
  static const int kRadialReflect = 6;
  static const int kConic = 7;
  static const int kPatternNN = 8;
  static const int kPatternBI = 9;

  static const int kMaxValue = kPatternBI;
}

/// `RenderOp`.
enum RenderOp { kFillNonZero, kFillEvenOdd, kStroke }

const int kBackendKindCount = BackendKind.kMaxValue + 1;
const int kTestKindCount = TestKind.kMaxValue + 1;
const int kStyleKindCount = StyleKind.kMaxValue + 1;
const int kBenchNumSprites = 4;
const int kBenchShapeSizeCount = 6;

/// `BenchParams`.
final class BenchParams {
  int screenW = 0;
  int screenH = 0;

  int format = 0;
  int quantity = 0;

  int testKind = 0;
  int style = 0;
  int compOp = 0;
  int shapeSize = 0;

  double strokeWidth = 0.0;
}

/// `BenchRandom`.
final class BenchRandom {
  final BLRandom _prng;
  final BLRandom _initial;

  BenchRandom(int seed)
      : _prng = BLRandom(seed),
        _initial = BLRandom(seed);

  void rewind() {
    _prng.data0 = _initial.data0;
    _prng.data1 = _initial.data1;
  }

  int nextInt() => _prng.nextUInt32() & 0x7FFFFFFF;

  /// `next_int(a, b)` (`int(double)` truncates toward zero).
  int nextIntRange(int a, int b) =>
      nextDoubleRange(a.toDouble(), b.toDouble()).toInt();

  double nextDouble() => _prng.nextDouble();

  double nextDoubleRange(double a, double b) =>
      a + _prng.nextDouble() * (b - a);

  BLPoint nextPoint(BLSizeI bounds) {
    final double x = nextDoubleRange(0.0, bounds.w.toDouble());
    final double y = nextDoubleRange(0.0, bounds.h.toDouble());
    return BLPoint(x, y);
  }

  BLPointI nextIntPoint(BLSizeI bounds) {
    final int x = nextIntRange(0, bounds.w);
    final int y = nextIntRange(0, bounds.h);
    return BLPointI(x, y);
  }

  BLRect nextRect(BLSize bounds, double w, double h) {
    final double x = nextDoubleRange(0.0, bounds.w - w);
    final double y = nextDoubleRange(0.0, bounds.h - h);
    return BLRect(x, y, w, h);
  }

  BLRectI nextRectI(BLSizeI bounds, int w, int h) {
    final int x = nextIntRange(0, bounds.w - w);
    final int y = nextIntRange(0, bounds.h - h);
    return BLRectI(x, y, w, h);
  }

  BLRgba32 nextRgb32() => BLRgba32(_prng.nextUInt32() | 0xFF000000);

  BLRgba32 nextRgba32([int mask = 0]) => BLRgba32(_prng.nextUInt32() | mask);
}

/// `Backend`.
abstract class Backend {
  /// Module name.
  String name = '';

  /// Current parameters.
  BenchParams params = BenchParams();

  /// Current duration (microseconds).
  int duration = 0;

  /// Random number generator for coordinates (points or rectangles).
  final BenchRandom rndCoord = BenchRandom(0x19AE0DDAE3FA7391);

  /// Random number generator for colors.
  final BenchRandom rndColor = BenchRandom(0x94BD7A499AD10011);

  /// Random number generator for extras (radius).
  final BenchRandom rndExtra = BenchRandom(0x1ABD9CC9CAF0F123);

  /// Random number generator for sprites.
  int rndSpriteId = 0;

  /// Blend surface (used by all modules).
  final BLImage surface = BLImage();

  /// Sprites.
  final List<BLImage> sprites =
      List<BLImage>.generate(kBenchNumSprites, (_) => BLImage());

  void run(BenchApp app, BenchParams params) {
    this.params = params;

    rndCoord.rewind();
    rndColor.rewind();
    rndExtra.rewind();
    rndSpriteId = 0;

    // Initialize the sprites.
    for (int i = 0; i < kBenchNumSprites; i++) {
      sprites[i] = app.getScaledSprite(i, params.shapeSize);
    }

    beforeRun();
    final Stopwatch sw = Stopwatch()..start();

    switch (params.testKind) {
      case TestKind.kFillAlignedRect:
        renderRectA(RenderOp.kFillNonZero);
      case TestKind.kFillSmoothRect:
        renderRectF(RenderOp.kFillNonZero);
      case TestKind.kFillRotatedRect:
        renderRectRotated(RenderOp.kFillNonZero);
      case TestKind.kFillSmoothRound:
        renderRoundF(RenderOp.kFillNonZero);
      case TestKind.kFillRotatedRound:
        renderRoundRotated(RenderOp.kFillNonZero);
      case TestKind.kFillTriangle:
        renderPolygon(RenderOp.kFillNonZero, 3);
      case TestKind.kFillPolygon10NZ:
        renderPolygon(RenderOp.kFillNonZero, 10);
      case TestKind.kFillPolygon10EO:
        renderPolygon(RenderOp.kFillEvenOdd, 10);
      case TestKind.kFillPolygon20NZ:
        renderPolygon(RenderOp.kFillNonZero, 20);
      case TestKind.kFillPolygon20EO:
        renderPolygon(RenderOp.kFillEvenOdd, 20);
      case TestKind.kFillPolygon40NZ:
        renderPolygon(RenderOp.kFillNonZero, 40);
      case TestKind.kFillPolygon40EO:
        renderPolygon(RenderOp.kFillEvenOdd, 40);
      case TestKind.kFillButterfly:
        _shapeHelper(RenderOp.kFillNonZero, ShapeKind.kButterfly);
      case TestKind.kFillFish:
        _shapeHelper(RenderOp.kFillNonZero, ShapeKind.kFish);
      case TestKind.kFillDragon:
        _shapeHelper(RenderOp.kFillNonZero, ShapeKind.kDragon);
      case TestKind.kFillWorld:
        _shapeHelper(RenderOp.kFillNonZero, ShapeKind.kWorld);

      case TestKind.kStrokeAlignedRect:
        renderRectA(RenderOp.kStroke);
      case TestKind.kStrokeSmoothRect:
        renderRectF(RenderOp.kStroke);
      case TestKind.kStrokeRotatedRect:
        renderRectRotated(RenderOp.kStroke);
      case TestKind.kStrokeSmoothRound:
        renderRoundF(RenderOp.kStroke);
      case TestKind.kStrokeRotatedRound:
        renderRoundRotated(RenderOp.kStroke);
      case TestKind.kStrokeTriangle:
        renderPolygon(RenderOp.kStroke, 3);
      case TestKind.kStrokePolygon10:
        renderPolygon(RenderOp.kStroke, 10);
      case TestKind.kStrokePolygon20:
        renderPolygon(RenderOp.kStroke, 20);
      case TestKind.kStrokePolygon40:
        renderPolygon(RenderOp.kStroke, 40);
      case TestKind.kStrokeButterfly:
        _shapeHelper(RenderOp.kStroke, ShapeKind.kButterfly);
      case TestKind.kStrokeFish:
        _shapeHelper(RenderOp.kStroke, ShapeKind.kFish);
      case TestKind.kStrokeDragon:
        _shapeHelper(RenderOp.kStroke, ShapeKind.kDragon);
      case TestKind.kStrokeWorld:
        _shapeHelper(RenderOp.kStroke, ShapeKind.kWorld);
    }

    flush();

    sw.stop();
    duration = sw.elapsedMicroseconds;

    afterRun();
  }

  /// `BenchModule_shape_helper()`.
  void _shapeHelper(RenderOp op, ShapeKind shapeKind) {
    renderShape(op, getShapeData(shapeKind));
  }

  int nextSpriteId() {
    final int i = rndSpriteId;
    if (++rndSpriteId >= kBenchNumSprites) rndSpriteId = 0;
    return i;
  }

  void serializeInfo(JSONBuilder json) {}

  bool supportsCompOp(int compOp);
  bool supportsStyle(int style);

  void beforeRun();
  void flush();
  void afterRun();

  void renderRectA(RenderOp op);
  void renderRectF(RenderOp op);
  void renderRectRotated(RenderOp op);
  void renderRoundF(RenderOp op);
  void renderRoundRotated(RenderOp op);
  void renderPolygon(RenderOp op, int complexity);
  void renderShape(RenderOp op, ShapeData shape);
}
