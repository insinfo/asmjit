// Port of blend2d-testing/bench/bl_bench_backend_blend2d.cpp (the Blend2D
// backend of bl_bench, Blend2DModule) rendering with the port's BLContext.
library;

import 'package:asmjit/blend2d.dart';

import 'bl_bench_backend.dart';
import 'jsonbuilder.dart';
import 'shape_data.dart';

final class Blend2DModule extends Backend {
  final BLContext _context = BLContext();
  final int _threadCount;
  final int _cpuFeatures;

  // Initialized by beforeRun().
  int _gradientType = BLGradientType.kLinear;
  int _gradientExtend = BLExtendMode.kPad;

  Blend2DModule([this._threadCount = 0, this._cpuFeatures = 0]) {
    String? feature;

    if (_cpuFeatures == 0xFFFFFFFF) {
      feature = '[NO JIT]';
    } else {
      if ((_cpuFeatures & BLRuntimeCpuFeatures.kX86Sse2) != 0) {
        feature = '[SSE2]';
      }
      if ((_cpuFeatures & BLRuntimeCpuFeatures.kX86Sse3) != 0) {
        feature = '[SSE3]';
      }
      if ((_cpuFeatures & BLRuntimeCpuFeatures.kX86Ssse3) != 0) {
        feature = '[SSSE3]';
      }
      if ((_cpuFeatures & BLRuntimeCpuFeatures.kX86Sse4_1) != 0) {
        feature = '[SSE4.1]';
      }
      if ((_cpuFeatures & BLRuntimeCpuFeatures.kX86Sse4_2) != 0) {
        feature = '[SSE4.2]';
      }
      if ((_cpuFeatures & BLRuntimeCpuFeatures.kX86Avx) != 0) {
        feature = '[AVX]';
      }
      if ((_cpuFeatures & BLRuntimeCpuFeatures.kX86Avx2) != 0) {
        feature = '[AVX2]';
      }
      if ((_cpuFeatures & BLRuntimeCpuFeatures.kX86Avx512) != 0) {
        feature = '[AVX512]';
      }
    }

    final String suffix = feature != null ? ' $feature' : '';
    if (_threadCount == 0) {
      name = 'Blend2D ST$suffix';
    } else {
      name = 'Blend2D ${_threadCount}T$suffix';
    }
  }

  @override
  void serializeInfo(JSONBuilder json) {
    final BLRuntimeBuildInfo buildInfo = BLRuntimeBuildInfo();
    blRuntimeQueryBuildInfo(buildInfo);

    json.beforeRecord().addKey('version').addStringf('%u.%u.%u', [
      buildInfo.majorVersion,
      buildInfo.minorVersion,
      buildInfo.patchVersion
    ]);
  }

  /// `setup_style<RectT>()`: [rect] is a [BLRectI] or a [BLRect] (with
  /// [BLRectI] upstream's `rect.w / 2` and `(rect.w + rect.h) / 4` are
  /// integer divisions).
  BLObjectCore setupStyle(
      Object rect, int style, BLGradient gradient, BLPattern pattern) {
    final bool isInt = rect is BLRectI;
    final double rx, ry, rw, rh;
    if (rect is BLRectI) {
      rx = rect.x.toDouble();
      ry = rect.y.toDouble();
      rw = rect.w.toDouble();
      rh = rect.h.toDouble();
    } else {
      final BLRect r = rect as BLRect;
      rx = r.x;
      ry = r.y;
      rw = r.w;
      rh = r.h;
    }

    double half(double v) => isInt ? (v.toInt() ~/ 2).toDouble() : v / 2;
    double quarter(double v) => isInt ? (v.toInt() ~/ 4).toDouble() : v / 4;

    if (style <= StyleKind.kConic) {
      final BLRgba32 c0 = rndColor.nextRgba32();
      final BLRgba32 c1 = rndColor.nextRgba32();
      final BLRgba32 c2 = rndColor.nextRgba32();

      switch (style) {
        case StyleKind.kLinearPad:
        case StyleKind.kLinearRepeat:
        case StyleKind.kLinearReflect:
          final BLLinearGradientValues values = BLLinearGradientValues(
              rx + rw * 0.2, ry + rh * 0.2, rx + rw * 0.8, ry + rh * 0.8);

          gradient.setLinearValues(values);
          gradient.resetStops();
          gradient.addStopRgba32(0.0, c0);
          gradient.addStopRgba32(0.5, c1);
          gradient.addStopRgba32(1.0, c2);

        case StyleKind.kRadialPad:
        case StyleKind.kRadialRepeat:
        case StyleKind.kRadialReflect:
          final BLRadialGradientValues values = BLRadialGradientValues();
          values.x0 = rx + half(rw);
          values.y0 = ry + half(rh);
          values.r0 = isInt ? quarter(rw + rh) : (rw + rh) / 4;
          values.x1 = values.x0 - values.r0 / 2.0;
          values.y1 = values.y0 - values.r0 / 2.0;

          gradient.setRadialValues(values);
          gradient.resetStops();
          gradient.addStopRgba32(0.0, c0);
          gradient.addStopRgba32(0.5, c1);
          gradient.addStopRgba32(1.0, c2);

        default:
          final BLConicGradientValues values = BLConicGradientValues();
          values.x0 = rx + half(rw);
          values.y0 = ry + half(rh);
          values.angle = 0;
          values.repeat = 1;

          gradient.setConicValues(values);
          gradient.resetStops();

          gradient.addStopRgba32(0.00, c0);
          gradient.addStopRgba32(0.33, c1);
          gradient.addStopRgba32(0.66, c2);
          gradient.addStopRgba32(1.00, c0);
      }
      return gradient;
    } else {
      pattern.create(sprites[nextSpriteId()],
          extendMode: BLExtendMode.kRepeat,
          transform: BLMatrix2D.makeTranslation(rx, ry));
      return pattern;
    }
  }

  @override
  bool supportsCompOp(int compOp) {
    // This backend supports all composition operators.
    return true;
  }

  @override
  bool supportsStyle(int style) {
    // This backend supports all styles.
    return true;
  }

  @override
  void beforeRun() {
    final int w = params.screenW;
    final int h = params.screenH;
    final int style = params.style;

    final BLContextCreateInfo createInfo = BLContextCreateInfo();
    createInfo.threadCount = _threadCount;

    if (_cpuFeatures == 0xFFFFFFFF) {
      createInfo.flags = BLContextCreateFlags.kDisableJit;
    } else if (_cpuFeatures != 0) {
      createInfo.flags = BLContextCreateFlags.kIsolatedJitRuntime |
          BLContextCreateFlags.kOverrideCpuFeatures;
      createInfo.cpuFeatures = _cpuFeatures;
    }

    surface.create(w, h, params.format);
    _context.begin(surface, createInfo);

    _context.setCompOp(BLCompOp.kSrcCopy);
    _context.fillAll(BLRgba32(0x00000000));

    _context.setCompOp(params.compOp);
    _context.setStrokeWidth(params.strokeWidth);

    _context.setPatternQuality(params.style == StyleKind.kPatternNN
        ? BLPatternQuality.kNearest
        : BLPatternQuality.kBilinear);

    // Setup globals.
    _gradientType = BLGradientType.kLinear;
    _gradientExtend = BLExtendMode.kPad;

    switch (style) {
      case StyleKind.kLinearPad:
        _gradientType = BLGradientType.kLinear;
        _gradientExtend = BLExtendMode.kPad;
      case StyleKind.kLinearRepeat:
        _gradientType = BLGradientType.kLinear;
        _gradientExtend = BLExtendMode.kRepeat;
      case StyleKind.kLinearReflect:
        _gradientType = BLGradientType.kLinear;
        _gradientExtend = BLExtendMode.kReflect;
      case StyleKind.kRadialPad:
        _gradientType = BLGradientType.kRadial;
        _gradientExtend = BLExtendMode.kPad;
      case StyleKind.kRadialRepeat:
        _gradientType = BLGradientType.kRadial;
        _gradientExtend = BLExtendMode.kRepeat;
      case StyleKind.kRadialReflect:
        _gradientType = BLGradientType.kRadial;
        _gradientExtend = BLExtendMode.kReflect;
      case StyleKind.kConic:
        _gradientType = BLGradientType.kConic;
      default:
        break;
    }

    _context.flush(BLContextFlushFlags.kSync);
  }

  @override
  void flush() {
    _context.flush(BLContextFlushFlags.kSync);
  }

  @override
  void afterRun() {
    _context.end();
  }

  BLGradient _newGradient() {
    final BLGradient gradient = BLGradient.ofType(_gradientType);
    gradient.setExtendMode(_gradientExtend);
    return gradient;
  }

  @override
  void renderRectA(RenderOp op) {
    final BLSizeI bounds = BLSizeI(params.screenW, params.screenH);
    final int style = params.style;
    final int wh = params.shapeSize;

    if (style == StyleKind.kSolid) {
      for (int i = 0, quantity = params.quantity; i < quantity; i++) {
        final BLRectI rect = rndCoord.nextRectI(bounds, wh, wh);
        final BLRgba32 color = rndColor.nextRgba32();

        if (op == RenderOp.kStroke) {
          _context.strokeRect(
              BLRect(rect.x.toDouble(), rect.y.toDouble(), rect.w.toDouble(),
                  rect.h.toDouble()),
              color);
        } else {
          _context.fillRect(rect, color);
        }
      }
    } else if ((style == StyleKind.kPatternNN ||
            style == StyleKind.kPatternBI) &&
        op != RenderOp.kStroke) {
      for (int i = 0, quantity = params.quantity; i < quantity; i++) {
        final BLRectI rect = rndCoord.nextRectI(bounds, wh, wh);
        _context.blitImage(BLPointI(rect.x, rect.y), sprites[nextSpriteId()]);
      }
    } else {
      final BLPattern pattern = BLPattern();
      final BLGradient gradient = _newGradient();

      for (int i = 0, quantity = params.quantity; i < quantity; i++) {
        final BLRectI rect = rndCoord.nextRectI(bounds, wh, wh);
        final BLObjectCore obj = setupStyle(rect, style, gradient, pattern);

        if (op == RenderOp.kStroke) {
          _context.strokeRect(
              BLRect(rect.x.toDouble(), rect.y.toDouble(), rect.w.toDouble(),
                  rect.h.toDouble()),
              obj);
        } else {
          _context.fillRect(rect, obj);
        }
      }
    }
  }

  @override
  void renderRectF(RenderOp op) {
    final BLSize bounds =
        BLSize(params.screenW.toDouble(), params.screenH.toDouble());
    final int style = params.style;
    final double wh = params.shapeSize.toDouble();

    if (style == StyleKind.kSolid) {
      for (int i = 0, quantity = params.quantity; i < quantity; i++) {
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        final BLRgba32 color = rndColor.nextRgba32();

        if (op == RenderOp.kStroke) {
          _context.strokeRect(rect, color);
        } else {
          _context.fillRect(rect, color);
        }
      }
    } else if ((style == StyleKind.kPatternNN ||
            style == StyleKind.kPatternBI) &&
        op != RenderOp.kStroke) {
      for (int i = 0, quantity = params.quantity; i < quantity; i++) {
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        _context.blitImage(BLPoint(rect.x, rect.y), sprites[nextSpriteId()]);
      }
    } else {
      final BLPattern pattern = BLPattern();
      final BLGradient gradient = _newGradient();

      for (int i = 0, quantity = params.quantity; i < quantity; i++) {
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        final BLObjectCore obj = setupStyle(rect, style, gradient, pattern);

        if (op == RenderOp.kStroke) {
          _context.strokeRect(rect, obj);
        } else {
          _context.fillRect(rect, obj);
        }
      }
    }
  }

  @override
  void renderRectRotated(RenderOp op) {
    final BLSize bounds =
        BLSize(params.screenW.toDouble(), params.screenH.toDouble());
    final int style = params.style;

    final double cx = params.screenW * 0.5;
    final double cy = params.screenH * 0.5;
    final double wh = params.shapeSize.toDouble();
    double angle = 0.0;

    if (style == StyleKind.kSolid) {
      for (int i = 0, quantity = params.quantity;
          i < quantity;
          i++, angle += 0.01) {
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        final BLRgba32 color = rndColor.nextRgba32();

        _context.rotate(angle, cx, cy);

        if (op == RenderOp.kStroke) {
          _context.strokeRect(rect, color);
        } else {
          _context.fillRect(rect, color);
        }

        _context.resetTransform();
      }
    } else if ((style == StyleKind.kPatternNN ||
            style == StyleKind.kPatternBI) &&
        op != RenderOp.kStroke) {
      for (int i = 0, quantity = params.quantity;
          i < quantity;
          i++, angle += 0.01) {
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);

        _context.save();
        _context.rotate(angle, cx, cy);
        _context.blitImage(BLPoint(rect.x, rect.y), sprites[nextSpriteId()]);
        _context.restore();
      }
    } else {
      final BLPattern pattern = BLPattern();
      final BLGradient gradient = _newGradient();

      for (int i = 0, quantity = params.quantity;
          i < quantity;
          i++, angle += 0.01) {
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        final BLObjectCore obj = setupStyle(rect, style, gradient, pattern);

        _context.save();
        _context.rotate(angle, cx, cy);

        if (op == RenderOp.kStroke) {
          _context.strokeRect(rect, obj);
        } else {
          _context.fillRect(rect, obj);
        }

        _context.restore();
      }
    }
  }

  @override
  void renderRoundF(RenderOp op) {
    final BLSize bounds =
        BLSize(params.screenW.toDouble(), params.screenH.toDouble());
    final int style = params.style;
    final double wh = params.shapeSize.toDouble();

    if (style == StyleKind.kSolid) {
      for (int i = 0, quantity = params.quantity; i < quantity; i++) {
        final double radius = rndExtra.nextDoubleRange(4.0, 40.0);
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        final BLRoundRect round = BLRoundRect.fromRect(rect, radius, radius);

        final BLRgba32 color = rndColor.nextRgba32();
        if (op == RenderOp.kStroke) {
          _context.strokeRoundRect(round, color);
        } else {
          _context.fillRoundRect(round, color);
        }
      }
    } else {
      final BLPattern pattern = BLPattern();
      final BLGradient gradient = _newGradient();

      for (int i = 0, quantity = params.quantity; i < quantity; i++) {
        final double radius = rndExtra.nextDoubleRange(4.0, 40.0);
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        final BLRoundRect round = BLRoundRect.fromRect(rect, radius, radius);

        final BLObjectCore obj = setupStyle(rect, style, gradient, pattern);
        if (op == RenderOp.kStroke) {
          _context.strokeRoundRect(round, obj);
        } else {
          _context.fillRoundRect(round, obj);
        }
      }
    }
  }

  @override
  void renderRoundRotated(RenderOp op) {
    final BLSize bounds =
        BLSize(params.screenW.toDouble(), params.screenH.toDouble());
    final int style = params.style;

    final double cx = params.screenW * 0.5;
    final double cy = params.screenH * 0.5;
    final double wh = params.shapeSize.toDouble();
    double angle = 0.0;

    if (style == StyleKind.kSolid) {
      for (int i = 0, quantity = params.quantity;
          i < quantity;
          i++, angle += 0.01) {
        final double radius = rndExtra.nextDoubleRange(4.0, 40.0);
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        final BLRoundRect round = BLRoundRect.fromRect(rect, radius, radius);

        _context.rotate(angle, cx, cy);
        final BLRgba32 color = rndColor.nextRgba32();

        if (op == RenderOp.kStroke) {
          _context.strokeRoundRect(round, color);
        } else {
          _context.fillRoundRect(round, color);
        }

        _context.resetTransform();
      }
    } else {
      final BLPattern pattern = BLPattern();
      final BLGradient gradient = _newGradient();

      for (int i = 0, quantity = params.quantity;
          i < quantity;
          i++, angle += 0.01) {
        final double radius = rndExtra.nextDoubleRange(4.0, 40.0);
        final BLRect rect = rndCoord.nextRect(bounds, wh, wh);
        final BLRoundRect round = BLRoundRect.fromRect(rect, radius, radius);

        final BLObjectCore obj = setupStyle(rect, style, gradient, pattern);

        _context.save();
        _context.rotate(angle, cx, cy);

        if (op == RenderOp.kStroke) {
          _context.strokeRoundRect(round, obj);
        } else {
          _context.fillRoundRect(round, obj);
        }

        _context.restore();
      }
    }
  }

  @override
  void renderPolygon(RenderOp op, int complexity) {
    const int kPointCapacity = 128;

    if (complexity > kPointCapacity) return;

    final BLSizeI bounds = BLSizeI(
        params.screenW - params.shapeSize, params.screenH - params.shapeSize);
    final int style = params.style;
    final double wh = params.shapeSize.toDouble();

    final List<BLPoint> points =
        List<BLPoint>.generate(complexity, (_) => BLPoint());
    final BLPattern pattern = BLPattern();
    final BLGradient gradient = BLGradient.ofType(_gradientType);

    _context.setFillRule(op == RenderOp.kFillEvenOdd
        ? BLFillRule.kEvenOdd
        : BLFillRule.kNonZero);
    gradient.setExtendMode(_gradientExtend);

    for (int i = 0, quantity = params.quantity; i < quantity; i++) {
      final BLPoint base = rndCoord.nextPoint(bounds);

      for (int p = 0; p < complexity; p++) {
        final double x = rndCoord.nextDoubleRange(base.x, base.x + wh);
        final double y = rndCoord.nextDoubleRange(base.y, base.y + wh);
        points[p].reset(x, y);
      }

      if (style == StyleKind.kSolid) {
        final BLRgba32 color = rndColor.nextRgba32();
        if (op == RenderOp.kStroke) {
          _context.strokePolygon(points, color);
        } else {
          _context.fillPolygon(points, color);
        }
      } else {
        final BLRect rect = BLRect(base.x, base.y, wh, wh);
        final BLObjectCore obj = setupStyle(rect, style, gradient, pattern);

        if (op == RenderOp.kStroke) {
          _context.strokePolygon(points, obj);
        } else {
          _context.fillPolygon(points, obj);
        }
      }
    }
  }

  @override
  void renderShape(RenderOp op, ShapeData shape) {
    final BLSizeI bounds = BLSizeI(
        params.screenW - params.shapeSize, params.screenH - params.shapeSize);
    final int style = params.style;
    final double wh = params.shapeSize.toDouble();

    final BLPath path = BLPath();
    final ShapeIterator it = ShapeIterator(shape);

    while (it.hasCommand) {
      if (it.isMoveTo) {
        path.moveTo(it.x(0), it.y(0));
      } else if (it.isLineTo) {
        path.lineTo(it.x(0), it.y(0));
      } else if (it.isQuadTo) {
        path.quadTo(it.x(0), it.y(0), it.x(1), it.y(1));
      } else if (it.isCubicTo) {
        path.cubicTo(it.x(0), it.y(0), it.x(1), it.y(1), it.x(2), it.y(2));
      } else {
        path.close();
      }
      it.next();
    }

    path.transform(BLMatrix2D.makeScaling(wh, wh));

    final BLPattern pattern = BLPattern();
    final BLGradient gradient = BLGradient.ofType(_gradientType);

    _context.setFillRule(op == RenderOp.kFillEvenOdd
        ? BLFillRule.kEvenOdd
        : BLFillRule.kNonZero);
    gradient.setExtendMode(_gradientExtend);

    for (int i = 0, quantity = params.quantity; i < quantity; i++) {
      final BLPoint base = rndCoord.nextPoint(bounds);

      if (style == StyleKind.kSolid) {
        final BLRgba32 color = rndColor.nextRgba32();
        if (op == RenderOp.kStroke) {
          _context.strokePathAt(base, path, color);
        } else {
          _context.fillPathAt(base, path, color);
        }
      } else {
        final BLRect rect = BLRect(base.x, base.y, wh, wh);
        final BLObjectCore obj = setupStyle(rect, style, gradient, pattern);

        if (op == RenderOp.kStroke) {
          _context.strokePathAt(base, path, obj);
        } else {
          _context.fillPathAt(base, path, obj);
        }
      }
    }
  }
}

/// `create_blend2d_backend()`.
Backend createBlend2dBackend([int threadCount = 0, int cpuFeatures = 0]) =>
    Blend2DModule(threadCount, cpuFeatures);
