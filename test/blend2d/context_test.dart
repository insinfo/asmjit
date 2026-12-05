// Port of blend2d/core/context_test.cpp (BLContext state management and
// clipping of render calls with extreme coordinates).
import 'package:asmjit/src/blend2d/core/compop.dart';
import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/path.dart';
import 'package:asmjit/src/blend2d/core/pattern.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/core/var.dart';
import 'package:asmjit/src/blend2d/support/math.dart' as m;
import 'package:test/test.dart';

const int kSuccess = BLResultCode.kSuccess;

void testContextState(BLContext ctx) {
  // Prepare non-solid styles.
  final BLGradient gradient = BLGradient();
  expect(gradient.createLinear(BLLinearGradientValues(0.0, 0.0, 0.0, 100.0)),
      kSuccess);
  expect(gradient.addStopRgba32(0.0, BLRgba32(0x00000000)), kSuccess);
  expect(gradient.addStopRgba32(1.0, BLRgba32(0xFF0000FF)), kSuccess);

  final BLImage image = BLImage.withSize(16, 16, BLFormat.kPRGB32);
  final BLPattern pattern = BLPattern.withImage(image);

  // Testing state management of global composition options.
  {
    expect(ctx.setCompOp(BLCompOp.kSrcAtop), kSuccess);
    expect(ctx.setGlobalAlpha(0.5), kSuccess);

    expect(ctx.compOp, BLCompOp.kSrcAtop);
    expect(ctx.globalAlpha, 0.5);

    expect(ctx.save(), kSuccess);
    expect(ctx.setCompOp(BLCompOp.kMultiply), kSuccess);
    expect(ctx.setGlobalAlpha(0.9), kSuccess);
    expect(ctx.compOp, BLCompOp.kMultiply);
    expect(ctx.globalAlpha, 0.9);
    expect(ctx.restore(), kSuccess);

    expect(ctx.compOp, BLCompOp.kSrcAtop);
    expect(ctx.globalAlpha, 0.5);

    expect(ctx.setCompOp(BLCompOp.kSrcOver), kSuccess);
    expect(ctx.setGlobalAlpha(1.0), kSuccess);
  }

  // Testing state management of global, fill, and stroke alpha values.
  {
    expect(ctx.setGlobalAlpha(0.5), kSuccess);
    expect(ctx.setFillAlpha(0.3), kSuccess);
    expect(ctx.setStrokeAlpha(0.4), kSuccess);

    expect(ctx.globalAlpha, 0.5);
    expect(ctx.fillAlpha, 0.3);
    expect(ctx.strokeAlpha, 0.4);

    expect(ctx.save(), kSuccess);

    expect(ctx.setGlobalAlpha(1.0), kSuccess);
    expect(ctx.setFillAlpha(0.7), kSuccess);
    expect(ctx.setStrokeAlpha(0.8), kSuccess);

    expect(ctx.globalAlpha, 1.0);
    expect(ctx.fillAlpha, 0.7);
    expect(ctx.strokeAlpha, 0.8);

    expect(ctx.restore(), kSuccess);

    expect(ctx.globalAlpha, 0.5);
    expect(ctx.fillAlpha, 0.3);
    expect(ctx.strokeAlpha, 0.4);

    expect(ctx.setGlobalAlpha(0.1), kSuccess);
    expect(ctx.setFillAlpha(1.0), kSuccess);
    expect(ctx.setStrokeAlpha(0.9), kSuccess);

    expect(ctx.globalAlpha, 0.1);
    expect(ctx.fillAlpha, 1.0);
    expect(ctx.strokeAlpha, 0.9);
  }

  // Testing state management of styles (Rgba, Rgba32, Rgba64).
  {
    final BLRgba32 rgba32 = BLRgba32();
    final BLRgba64 rgba64 = BLRgba64();

    // Initial style.
    final BLRgba fillColor = BLRgba(0.1, 0.2, 0.3, 0.4);
    final BLRgba strokeColor = BLRgba(0.5, 0.6, 0.7, 0.8);

    expect(ctx.setFillStyle(fillColor), kSuccess);
    expect(ctx.setStrokeStyle(strokeColor), kSuccess);

    final BLVar fillStyleVar = BLVar();
    final BLVar strokeStyleVar = BLVar();

    expect(ctx.getFillStyle(fillStyleVar), kSuccess);
    expect(ctx.getStrokeStyle(strokeStyleVar), kSuccess);

    expect(fillStyleVar.isRgba, isTrue);
    expect(strokeStyleVar.isRgba, isTrue);

    expect(fillStyleVar.asRgba(), fillColor);
    expect(strokeStyleVar.asRgba(), strokeColor);

    // Save and change the style.
    {
      expect(ctx.save(), kSuccess);
      final BLRgba newFillColor = BLRgba(0.9, 0.8, 0.7, 0.6);
      final BLRgba newStrokeColor = BLRgba(0.7, 0.6, 0.5, 0.4);

      expect(ctx.setFillStyle(newFillColor), kSuccess);
      expect(ctx.setStrokeStyle(newStrokeColor), kSuccess);

      expect(ctx.getFillStyle(fillStyleVar), kSuccess);
      expect(ctx.getStrokeStyle(strokeStyleVar), kSuccess);

      expect(fillStyleVar.isRgba, isTrue);
      expect(strokeStyleVar.isRgba, isTrue);

      expect(fillStyleVar.asRgba(), newFillColor);
      expect(strokeStyleVar.asRgba(), newStrokeColor);

      expect(ctx.setFillStyle(BLRgba32(0xFFEEDDCC)), kSuccess);
      expect(ctx.setStrokeStyle(BLRgba64(0x9999AAAABBBBCCCC)), kSuccess);

      expect(ctx.getFillStyle(fillStyleVar), kSuccess);
      expect(ctx.getStrokeStyle(strokeStyleVar), kSuccess);

      expect(fillStyleVar.isRgba32, isTrue);
      expect(strokeStyleVar.isRgba64, isTrue);

      expect(fillStyleVar.toRgba32(rgba32), kSuccess);
      expect(strokeStyleVar.toRgba64(rgba64), kSuccess);

      expect(rgba32, BLRgba32(0xFFEEDDCC));
      expect(rgba64, BLRgba64(0x9999AAAABBBBCCCC));
      expect(ctx.restore(), kSuccess);
    }

    // Now we should observe the initial style that was active before
    // save().
    expect(ctx.getFillStyle(fillStyleVar), kSuccess);
    expect(ctx.getStrokeStyle(strokeStyleVar), kSuccess);

    expect(fillStyleVar.isRgba, isTrue);
    expect(strokeStyleVar.isRgba, isTrue);

    expect(fillStyleVar.asRgba(), fillColor);
    expect(strokeStyleVar.asRgba(), strokeColor);
  }

  // Testing state management of styles (Rgba32, Gradient).
  {
    final BLRgba32 rgba32 = BLRgba32();

    final BLVar fillStyleVar = BLVar();
    final BLVar strokeStyleVar = BLVar();

    // Initial style.
    expect(ctx.setFillStyle(gradient), kSuccess);
    expect(ctx.setStrokeStyle(BLRgba32(0x44332211)), kSuccess);

    expect(ctx.getFillStyle(fillStyleVar), kSuccess);
    expect(ctx.getStrokeStyle(strokeStyleVar), kSuccess);

    expect(fillStyleVar.isGradient, isTrue);
    expect(strokeStyleVar.isRgba32, isTrue);

    expect(BLGradient.view(fillStyleVar.d), gradient);
    expect(strokeStyleVar.toRgba32(rgba32), kSuccess);
    expect(rgba32, BLRgba32(0x44332211));

    // Save and change the style.
    {
      expect(ctx.save(), kSuccess);
      expect(ctx.setFillStyle(BLRgba32(0xFFFFFFFF)), kSuccess);
      expect(ctx.setStrokeStyle(BLRgba32(0x00000000)), kSuccess);

      expect(ctx.getFillStyle(fillStyleVar), kSuccess);
      expect(ctx.getStrokeStyle(strokeStyleVar), kSuccess);

      expect(fillStyleVar.isRgba32, isTrue);
      expect(strokeStyleVar.isRgba32, isTrue);

      expect(fillStyleVar.toRgba32(rgba32), kSuccess);
      expect(rgba32, BLRgba32(0xFFFFFFFF));

      expect(strokeStyleVar.toRgba32(rgba32), kSuccess);
      expect(rgba32, BLRgba32(0x00000000));
      expect(ctx.restore(), kSuccess);
    }

    // Now we should observe the initial style that was active before
    // save().
    expect(ctx.getFillStyle(fillStyleVar), kSuccess);
    expect(ctx.getStrokeStyle(strokeStyleVar), kSuccess);

    expect(fillStyleVar.isGradient, isTrue);
    expect(strokeStyleVar.isRgba32, isTrue);

    expect(BLGradient.view(fillStyleVar.d), gradient);
    expect(strokeStyleVar.toRgba32(rgba32), kSuccess);
    expect(rgba32, BLRgba32(0x44332211));
  }

  // Testing fill and stroke style swapping (Rgba32).
  {
    BLRgba32 a = BLRgba32(0xFF000000);
    BLRgba32 b = BLRgba32(0xFFFFFFFF);

    double alphaA = 0.5;
    double alphaB = 0.7;

    final BLVar va = BLVar();
    final BLVar vb = BLVar();

    final BLRgba32 vaRgba32 = BLRgba32();
    final BLRgba32 vbRgba32 = BLRgba32();

    expect(ctx.setFillStyle(a), kSuccess);
    expect(ctx.setStrokeStyle(b), kSuccess);

    ctx.setFillAlpha(alphaA);
    ctx.setStrokeAlpha(alphaB);

    // Swap styles twice - first time to swap, second time to revert the
    // swap.
    for (int i = 0; i < 2; i++) {
      for (int j = 0; j < 2; j++) {
        final int mode = j;

        expect(ctx.swapStyles(mode), kSuccess);
        expect(ctx.getFillStyle(va), kSuccess);
        expect(ctx.getStrokeStyle(vb), kSuccess);

        expect(va.isRgba32, isTrue);
        expect(vb.isRgba32, isTrue);
        expect(va.toRgba32(vaRgba32), kSuccess);
        expect(vb.toRgba32(vbRgba32), kSuccess);

        final BLRgba32 t = a;
        a = b;
        b = t;
        expect(a, vaRgba32);
        expect(b, vbRgba32);

        if (mode == BLContextStyleSwapMode.kStylesWithAlpha) {
          final double ta = alphaA;
          alphaA = alphaB;
          alphaB = ta;
          expect(ctx.fillAlpha, alphaA);
          expect(ctx.strokeAlpha, alphaB);
        }
      }
    }
  }

  // Testing fill and stroke style swapping (Gradient, Pattern).
  {
    final BLVar va = BLVar();
    final BLVar vb = BLVar();

    expect(ctx.setFillStyle(gradient), kSuccess);
    expect(ctx.setStrokeStyle(pattern), kSuccess);

    // First swap.
    expect(ctx.swapStyles(BLContextStyleSwapMode.kStyles), kSuccess);
    expect(ctx.getFillStyle(va), kSuccess);
    expect(ctx.getStrokeStyle(vb), kSuccess);

    expect(va.isPattern, isTrue);
    expect(vb.isGradient, isTrue);

    expect(BLPattern.view(va.d), pattern);
    expect(BLGradient.view(vb.d), gradient);

    // Second swap.
    expect(ctx.swapStyles(BLContextStyleSwapMode.kStyles), kSuccess);
    expect(ctx.getFillStyle(va), kSuccess);
    expect(ctx.getStrokeStyle(vb), kSuccess);

    expect(va.isGradient, isTrue);
    expect(vb.isPattern, isTrue);

    expect(BLGradient.view(va.d), gradient);
    expect(BLPattern.view(vb.d), pattern);
  }

  // Testing state management of fill options.
  {
    final int initialFillRule = ctx.fillRule;

    expect(ctx.save(), kSuccess);

    expect(ctx.setFillRule(BLFillRule.kEvenOdd), kSuccess);
    expect(ctx.fillRule, BLFillRule.kEvenOdd);

    expect(ctx.setFillRule(BLFillRule.kNonZero), kSuccess);
    expect(ctx.fillRule, BLFillRule.kNonZero);

    expect(
        ctx.setFillRule(initialFillRule == BLFillRule.kNonZero
            ? BLFillRule.kEvenOdd
            : BLFillRule.kNonZero),
        kSuccess);
    expect(ctx.restore(), kSuccess);

    expect(ctx.fillRule, initialFillRule);
  }

  // Testing state management of stroke options.
  {
    final List<double> dashes = <double>[1.0, 2.0, 3.0, 4.0];

    expect(ctx.save(), kSuccess);

    expect(ctx.setStrokeWidth(2.0), kSuccess);
    expect(ctx.strokeWidth, 2.0);

    expect(ctx.setStrokeMiterLimit(10.0), kSuccess);
    expect(ctx.strokeMiterLimit, 10.0);

    expect(ctx.setStrokeJoin(BLStrokeJoin.kRound), kSuccess);
    expect(ctx.strokeJoin, BLStrokeJoin.kRound);

    expect(ctx.setStrokeStartCap(BLStrokeCap.kRoundRev), kSuccess);
    expect(ctx.strokeStartCap, BLStrokeCap.kRoundRev);

    expect(ctx.setStrokeEndCap(BLStrokeCap.kTriangleRev), kSuccess);
    expect(ctx.strokeEndCap, BLStrokeCap.kTriangleRev);

    expect(ctx.setStrokeDashArray(dashes), kSuccess);
    expect(ctx.strokeDashArray, dashes);

    expect(ctx.setStrokeDashOffset(5.0), kSuccess);
    expect(ctx.strokeDashOffset, 5.0);

    final BLStrokeOptions opt = ctx.strokeOptions;
    expect(opt, ctx.strokeOptions);
    expect(opt.width, 2.0);
    expect(opt.miterLimit, 10.0);
    expect(opt.join, BLStrokeJoin.kRound);
    expect(opt.cap(BLStrokeCapPosition.kStart), BLStrokeCap.kRoundRev);
    expect(opt.cap(BLStrokeCapPosition.kEnd), BLStrokeCap.kTriangleRev);
    expect(opt.dashArray, dashes);
    expect(opt.dashOffset, 5.0);

    expect(ctx.restore(), kSuccess);

    expect(ctx.save(), kSuccess);
    expect(ctx.setStrokeOptions(opt), kSuccess);
    expect(ctx.strokeWidth, 2.0);
    expect(ctx.strokeMiterLimit, 10.0);
    expect(ctx.strokeJoin, BLStrokeJoin.kRound);
    expect(ctx.strokeStartCap, BLStrokeCap.kRoundRev);
    expect(ctx.strokeEndCap, BLStrokeCap.kTriangleRev);
    expect(ctx.strokeDashArray, dashes);
    expect(ctx.strokeDashOffset, 5.0);

    final BLStrokeOptions opt2 = ctx.strokeOptions;
    expect(opt, opt2);

    expect(ctx.restore(), kSuccess);
  }

  // Testing state management of transformations.
  {
    final BLMatrix2D transform = BLMatrix2D.makeScaling(2.0);
    expect(ctx.applyTransform(transform), kSuccess);
    expect(ctx.userTransform, transform);
    expect(ctx.metaTransform, BLMatrix2D.makeIdentity());

    expect(ctx.save(), kSuccess);
    expect(ctx.userToMeta(), kSuccess);
    expect(ctx.metaTransform, transform);
    expect(ctx.userTransform, BLMatrix2D.makeIdentity());
    expect(ctx.restore(), kSuccess);

    expect(ctx.userTransform, transform);
    expect(ctx.metaTransform, BLMatrix2D.makeIdentity());

    expect(ctx.resetTransform(), kSuccess);
    expect(ctx.userTransform, BLMatrix2D.makeIdentity());
  }
}

// NOTE: The purpose of these tests is to see whether the render call is
// clipped properly and that there is no out of bounds access or a failed
// assertion (NaNs, Infs, and other extremely high numbers verify whether we
// are not hitting UB in places where FetchData is initialized).
void testContextBlitFillClip(BLContext ctx) {
  final double kNaN = m.Math.nan;
  const double kInf = double.infinity;
  const int kInt32Min = -2147483648;
  const int kInt32Max = 2147483647;

  final int cw = ctx.targetWidth.toInt();
  final int ch = ctx.targetHeight.toInt();
  const int sw = 23;
  const int sh = 23;
  final BLImage sprite = BLImage.withSize(sw, sh, BLFormat.kPRGB32);

  {
    final BLContext sctx = BLContext.forImage(sprite);
    sctx.fillAll(BLRgba32(0xFFFFFFFF));
    sctx.end();
  }

  final List<BLMatrix2D> matrixData = <BLMatrix2D>[
    BLMatrix2D.makeIdentity(),
    BLMatrix2D.makeTranslation(11.3, 11.9),
    BLMatrix2D.makeScaling(100.0, 100.0),
    BLMatrix2D.makeScaling(-100.0, -100.0),
    BLMatrix2D.makeScaling(1, 0.000001),
    BLMatrix2D.makeScaling(0.000001, 1),
    BLMatrix2D.makeScaling(0.000001, 0.000001),
    BLMatrix2D.makeScaling(1e-20, 1e-20),
    BLMatrix2D.makeScaling(1e-100, 1e-100),
  ];

  final List<BLPointI> pointIData = <BLPointI>[
    BLPointI(0, 0),
    BLPointI(0, -1),
    BLPointI(-1, 0),
    BLPointI(-1, -1),
    BLPointI(0, ch - 1),
    BLPointI(cw - 1, 0),
    BLPointI(cw - 1, ch - 1),
    BLPointI(0, -sh + 1),
    BLPointI(-sw + 1, 0),
    BLPointI(-sw + 1, -sh + 1),
    BLPointI(kInt32Min, 0),
    BLPointI(kInt32Min, -1),
    BLPointI(0, kInt32Min),
    BLPointI(-1, kInt32Min),
    BLPointI(kInt32Min, kInt32Min),
    BLPointI(kInt32Max, 0),
    BLPointI(kInt32Max, -1),
    BLPointI(0, kInt32Max),
    BLPointI(-1, kInt32Max),
    BLPointI(kInt32Max, kInt32Max),
  ];

  final List<BLPoint> pointDData = <BLPoint>[
    BLPoint(0.0, 0.0),
    BLPoint(0.0, 0.3),
    BLPoint(0.3, 0.0),
    BLPoint(0.3, 0.3),
    BLPoint(0.0, 100),
    BLPoint(100, 0.0),
    BLPoint(100, 100),
    BLPoint(0.0, -sh + 1e-1),
    BLPoint(0.0, -sh + 1e-2),
    BLPoint(0.0, -sh + 1e-3),
    BLPoint(0.0, -sh + 1e-4),
    BLPoint(0.0, -sh + 1e-5),
    BLPoint(0.0, -sh + 1e-6),
    BLPoint(0.0, -sh + 1e-7),
    BLPoint(0, -sh + 1),
    BLPoint(-sw + 1e-1, 0.0),
    BLPoint(-sw + 1e-2, 0.0),
    BLPoint(-sw + 1e-3, 0.0),
    BLPoint(-sw + 1e-4, 0.0),
    BLPoint(-sw + 1e-5, 0.0),
    BLPoint(-sw + 1e-6, 0.0),
    BLPoint(-sw + 1e-7, 0.0),
    BLPoint(-sw + 1, 0),
    BLPoint(0, ch - 0.1),
    BLPoint(0, ch - 0.01),
    BLPoint(0, ch - 0.001),
    BLPoint(0, ch - 0.0001),
    BLPoint(0, ch - 0.00001),
    BLPoint(cw - 0.1, 0),
    BLPoint(cw - 0.01, 0),
    BLPoint(cw - 0.001, 0),
    BLPoint(cw - 0.0001, 0),
    BLPoint(cw - 0.00001, 0),
    BLPoint(cw - 0.00001, ch - 0.00001),
    BLPoint(-1000.0, 0.0),
    BLPoint(-1000000.0, 0.0),
    BLPoint(0.0, -1000.0),
    BLPoint(0.0, -1000000.0),
    BLPoint(-1000.0, -1000.0),
    BLPoint(-1000000.0, -1000000.0),
    BLPoint(-1e50, -1e50),
    BLPoint(-1e100, -1e100),
    BLPoint(-1e200, -1e200),
    BLPoint(1e50, 1e50),
    BLPoint(1e100, 1e100),
    BLPoint(1e200, 1e200),
    BLPoint(kInf, 0.0),
    BLPoint(0.0, kInf),
    BLPoint(kInf, kInf),
    BLPoint(-kInf, 0.0),
    BLPoint(0.0, -kInf),
    BLPoint(-kInf, -kInf),
    BLPoint(kNaN, 0.0),
    BLPoint(0.0, kNaN),
    BLPoint(kNaN, kNaN),
  ];

  final List<BLSizeI> sizeIData = <BLSizeI>[
    BLSizeI(sw, sh),
    BLSizeI(sw ~/ 2, sh ~/ 2),
    BLSizeI(1, 1),
    BLSizeI(0, 0),
    BLSizeI(0, kInt32Min),
    BLSizeI(kInt32Min, 0),
    BLSizeI(kInt32Min, kInt32Min),
    BLSizeI(0, kInt32Max),
    BLSizeI(kInt32Max, 0),
    BLSizeI(kInt32Max, kInt32Max),
  ];

  final List<BLSize> sizeDData = <BLSize>[
    BLSize(sw.toDouble(), sh.toDouble()),
    BLSize((sw ~/ 2).toDouble(), (sh ~/ 2).toDouble()),
    BLSize(1.0, 1.0),
    BLSize(0.0, 0.0),
    BLSize(0.0, sh.toDouble()),
    BLSize(sw.toDouble(), 0.0),
    BLSize(0.1, 0.1),
    BLSize(0.00001, sh.toDouble()),
    BLSize(sw.toDouble(), 0.00001),
    BLSize(0.00001, 0.00001),
    BLSize(0.0000001, 0.0000001),
    BLSize(-0.00001, sh.toDouble()),
    BLSize(sw.toDouble(), -0.00001),
    BLSize(-0.00001, -0.00001),
    BLSize(sw.toDouble(), 1e40),
    BLSize(sw.toDouble(), 1e80),
    BLSize(sw.toDouble(), 1e120),
    BLSize(sw.toDouble(), 1e160),
    BLSize(sw.toDouble(), 1e200),
    BLSize(1e40, sh.toDouble()),
    BLSize(1e80, sh.toDouble()),
    BLSize(1e120, sh.toDouble()),
    BLSize(1e160, sh.toDouble()),
    BLSize(1e200, sh.toDouble()),
    BLSize(kInf, sh.toDouble()),
    BLSize(kInf, sh.toDouble()),
    BLSize(kInf, kInf),
    BLSize(sw.toDouble(), -kInf),
    BLSize(-kInf, sh.toDouble()),
    BLSize(-kInf, -kInf),
    BLSize(sw.toDouble(), kNaN),
    BLSize(kNaN, sh.toDouble()),
    BLSize(kNaN, kNaN),
  ];

  // Testing fill clipping.
  ctx.clearAll();

  for (int i = 0; i < matrixData.length; i++) {
    ctx.setTransform(matrixData[i]);
    ctx.setFillStyle(BLRgba32(0xFFFFFFFF));

    for (final BLPointI p in pointIData) {
      for (final BLSizeI s in sizeIData) {
        ctx.fillRect(BLRectI(p.x, p.y, s.w, s.h));
      }
    }

    for (final BLPoint p in pointDData) {
      for (final BLSize s in sizeDData) {
        ctx.fillRect(BLRect(p.x, p.y, s.w, s.h));
      }
    }
  }

  // Testing blit clipping.
  ctx.clearAll();

  for (int i = 0; i < matrixData.length; i++) {
    ctx.setTransform(matrixData[i]);

    for (final BLPointI p in pointIData) {
      ctx.blitImage(p, sprite);
      for (final BLSizeI s in sizeIData) {
        ctx.blitScaledImage(BLRectI(p.x, p.y, s.w, s.h), sprite);
      }
    }

    for (final BLPoint p in pointDData) {
      ctx.blitImage(p, sprite);
      for (final BLSize s in sizeDData) {
        ctx.blitScaledImage(BLRect(p.x, p.y, s.w, s.h), sprite);
      }
    }
  }
}

void main() {
  test('context', () {
    final BLImage img = BLImage.withSize(256, 256, BLFormat.kPRGB32);
    final BLContext ctx = BLContext.forImage(img);

    testContextState(ctx);
    testContextBlitFillClip(ctx);
    expect(ctx.end(), kSuccess);
  });

  test('null context', () {
    final BLContext ctx = BLContext();
    expect(ctx.contextType, BLContextType.kNone);
    expect(ctx.isValid, isFalse);
    expect(ctx.fillAll(), BLResultCode.kErrorInvalidState);
    expect(ctx.save(), BLResultCode.kErrorInvalidState);
    expect(
        ctx.flush(BLContextFlushFlags.kSync), BLResultCode.kErrorInvalidState);
    expect(ctx.begin(BLImage()), BLResultCode.kErrorInvalidValue);
  });
}
