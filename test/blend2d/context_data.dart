// Interpreter of the scenes recorded by tool/upstream_blend2d/context_dump.cpp
// (test/data/blend2d_context.txt): renders a scene with the Dart BLContext
// and formats the result exactly like the dump (the part after ` = `).
// See context_dump.cpp for the format of the ops.
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/font.dart';
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/glyphbuffer.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/object.dart';
import 'package:asmjit/src/blend2d/core/path.dart';
import 'package:asmjit/src/blend2d/core/pattern.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';

import 'geometry_data.dart';

/// `Lcg` of context_dump.cpp.
final class Lcg {
  int s;
  Lcg(this.s);

  int next() {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    return s;
  }

  int below(int n) => (next() * n) >>> 32;

  bool chance(int n) => below(n) == 0;
}

/// `gen_image()` of context_dump.cpp.
BLImage genImage(int w, int h, int fmt, int seed) {
  final BLImage img = BLImage();
  img.create(w, h, fmt);
  final BLImageData d = BLImageData();
  img.makeMutable(d);
  final Uint8List px = d.pixelData!;
  final Lcg r = Lcg(seed);
  for (int y = 0; y < h; y++) {
    final int row = d.pixelOffset + y * d.stride;
    for (int x = 0; x < w; x++) {
      final int v = r.next();
      if (fmt == BLFormat.kA8) {
        px[row + x] = v >>> 24;
        continue;
      }
      int a = v >>> 24;
      final int k = r.below(8);
      if (k == 0) {
        a = 0;
      } else if (k < 4) {
        a = 255;
      }
      int p;
      if (fmt == BLFormat.kXRGB32) {
        p = 0xFF000000 | (r.next() & 0x00FFFFFF);
      } else {
        final int cr = r.below(a + 1);
        final int cg = r.below(a + 1);
        final int cb = r.below(a + 1);
        p = (a << 24) | (cr << 16) | (cg << 8) | cb;
      }
      final int o = row + x * 4;
      px[o] = p;
      px[o + 1] = p >>> 8;
      px[o + 2] = p >>> 16;
      px[o + 3] = p >>> 24;
    }
  }
  return img;
}

String _hex(int v, int digits) => digits == 16
    ? _hex((v >>> 32) & 0xFFFFFFFF, 8) + _hex(v & 0xFFFFFFFF, 8)
    : v.toRadixString(16).toUpperCase().padLeft(digits, '0');

/// FNV-1a (64-bit) over the bytes of the rows of [img] (`hash_image()`).
int hashImage(BLImage img) {
  final BLImageData d = BLImageData();
  img.getData(d);
  final int bpp = d.format == BLFormat.kA8 ? 1 : 4;
  final Uint8List px = d.pixelData!;
  int h = 0xcbf29ce484222325;
  for (int y = 0; y < d.size.h; y++) {
    final int row = d.pixelOffset + y * d.stride;
    for (int i = 0; i < d.size.w * bpp; i++) {
      h = (h ^ px[row + i]) * 0x100000001b3;
    }
  }
  return h;
}

final ByteData _f32 = ByteData(4);

double _hf(String s) {
  _f32.setUint32(0, int.parse(s, radix: 16));
  return _f32.getFloat32(0);
}

const List<String> kTexts = <String>[
  'Hello',
  'Blend2D',
  'AVWa.,;',
  'quick brown fox',
  'Wg',
  '0123456789',
  'fi fl ffi',
];

/// `kLongTexts` of context_dump.cpp (`LTX`).
const List<String> kLongTexts = <String>[
  'Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod '
      'tempor incididunt ut labore et dolore magna aliqua. '
      'Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi '
      'ut aliquip ex ea commodo consequat. '
      'Duis aute irure dolor in reprehenderit in voluptate velit esse cillum '
      'dolore eu fugiat nulla pariatur.',
  'AVAVAVAV WAWAWAWA To Ty Yo fi fl ffi ffl 0123456789 0123456789 0123456789 '
      '0123456789 0123456789 0123456789 '
      'The quick brown fox jumps over the lazy dog. THE QUICK BROWN FOX JUMPS '
      'OVER THE LAZY DOG. '
      'Pack my box with five dozen liquor jugs! Sphinx of black quartz, judge '
      'my vow. 0123456789 0123456789',
];

/// The scene interpreter.
final class SceneRunner {
  final BLFontFace face;
  final Tokens t;

  late final BLImage dst;
  final BLContext ctx = BLContext();
  int index = 0;
  final List<String> results = <String>[];
  final List<BLContextCookie> cookies = <BLContextCookie>[];

  /// The create flags of the context (upstream recorded the scenes with
  /// the JIT disabled; test/blend2d/jit/ renders them with JIT pipelines).
  final int createFlags;

  /// `BLContextCreateInfo.threadCount` (asynchronous rendering when
  /// non-zero; the result is read after `flush(BL_CONTEXT_FLUSH_SYNC)`, as
  /// context_dump.cpp does with `CONTEXT_DUMP_THREADS`).
  final int threadCount;

  /// `BLContextCreateInfo.threadingBackend` (the port's addition).
  final int threadingBackend;

  /// `BLContextCreateInfo.pipelinedBatches` (the port's addition).
  final bool pipelinedBatches;

  /// Called after `begin()` and before `end()` (tests of the native band
  /// phase attach and flush a renderer).
  final void Function(BLContext ctx)? afterBegin;
  final void Function(BLContext ctx)? beforeEnd;

  SceneRunner(this.face, String line,
      {this.createFlags = BLContextCreateFlags.kDisableJit,
      this.threadCount = 0,
      this.threadingBackend = BLContextThreadingBackend.kAuto,
      this.pipelinedBatches = false,
      this.afterBegin,
      this.beforeEnd})
      : t = Tokens(line);

  int x32() => int.parse(t.s(), radix: 16);
  int x64() {
    final String s = t.s();
    return (int.parse(s.substring(0, 8), radix: 16) << 32) |
        int.parse(s.substring(8), radix: 16);
  }

  double f() => _hf(t.s());

  void rec(BLResult r) {
    if (r != BLResultCode.kSuccess) {
      results.add('$index:${r.toRadixString(16).toUpperCase()}');
    }
    index++;
  }

  BLMatrix2D matrix() => BLMatrix2D(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());

  BLMatrix2D? optMatrix() {
    final String k = t.s();
    if (k == '-') return null;
    assert(k == 'M');
    return matrix();
  }

  BLImage image() {
    t.expect('I');
    final int w = t.n();
    final int h = t.n();
    final int fmt = t.n();
    final int seed = x32();
    return genImage(w, h, fmt, seed);
  }

  BLRectI? optArea() {
    final String k = t.s();
    if (k == '-') return null;
    assert(k == 'A');
    return BLRectI(t.n(), t.n(), t.n(), t.n());
  }

  BLGradient gradient() {
    final int type = t.n();
    final int extend = t.n();
    final List<double> v = t.ds(6);
    final int n = t.n();
    final List<BLGradientStop> stops = <BLGradientStop>[
      for (int i = 0; i < n; i++) BLGradientStop(t.d(), x64()),
    ];
    final BLMatrix2D? m = optMatrix();
    final BLGradient g = BLGradient();
    blGradientInitAs(g, type, v, extend, stops, n, m);
    return g;
  }

  BLPattern pattern() {
    final BLImage img = image();
    final BLRectI? area = optArea();
    final int extend = t.n();
    final BLMatrix2D? m = optMatrix();
    final BLPattern p = BLPattern();
    blPatternInitAs(p, img, area, extend, m);
    return p;
  }

  /// A style token: null (implicit) or the style to pass to BLContext.
  Object? style() {
    final String k = t.s();
    switch (k) {
      case '-':
        return null;
      case 'c':
        return BLRgba32(x32());
      case 'C':
        return BLRgba64(x64());
      case 'r':
        return BLRgba(f(), f(), f(), f());
      case 'g':
        return gradient();
      case 'p':
        return pattern();
      default:
        throw FormatException('unknown style $k at ${t.i}');
    }
  }

  BLPath path() {
    t.expect('P');
    final BLPath p = BLPath();
    for (;;) {
      final String c = t.s();
      switch (c) {
        case 'M':
          p.moveTo(t.d(), t.d());
        case 'L':
          p.lineTo(t.d(), t.d());
        case 'Q':
          p.quadTo(t.d(), t.d(), t.d(), t.d());
        case 'K':
          p.conicTo(t.d(), t.d(), t.d(), t.d(), t.d());
        case 'C':
          p.cubicTo(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());
        case 'Z':
          p.close();
        case 'E':
          return p;
        default:
          throw FormatException('unknown path command $c');
      }
    }
  }

  /// Geometry tokens: `(type, data)`.
  (int, Object?) geometry() {
    final int type = t.n();
    switch (type) {
      case BLGeometryType.kBoxI:
        return (type, BLBoxI(t.n(), t.n(), t.n(), t.n()));
      case BLGeometryType.kBoxD:
        return (type, BLBox(t.d(), t.d(), t.d(), t.d()));
      case BLGeometryType.kRectI:
        return (type, BLRectI(t.n(), t.n(), t.n(), t.n()));
      case BLGeometryType.kRectD:
        return (type, BLRect(t.d(), t.d(), t.d(), t.d()));
      case BLGeometryType.kCircle:
        return (type, BLCircle(t.d(), t.d(), t.d()));
      case BLGeometryType.kEllipse:
        return (type, BLEllipse(t.d(), t.d(), t.d(), t.d()));
      case BLGeometryType.kRoundRect:
        return (type, BLRoundRect(t.d(), t.d(), t.d(), t.d(), t.d(), t.d()));
      case BLGeometryType.kArc:
      case BLGeometryType.kChord:
      case BLGeometryType.kPie:
        return (type, BLArc(t.d(), t.d(), t.d(), t.d(), t.d(), t.d()));
      case BLGeometryType.kLine:
        return (type, BLLine(t.d(), t.d(), t.d(), t.d()));
      case BLGeometryType.kTriangle:
        return (type, BLTriangle(t.d(), t.d(), t.d(), t.d(), t.d(), t.d()));
      case BLGeometryType.kPolylineI:
      case BLGeometryType.kPolygonI:
        final int n = t.n();
        return (
          type,
          <BLPointI>[for (int i = 0; i < n; i++) BLPointI(t.n(), t.n())]
        );
      case BLGeometryType.kPolylineD:
      case BLGeometryType.kPolygonD:
        final int n = t.n();
        return (
          type,
          <BLPoint>[for (int i = 0; i < n; i++) BLPoint(t.d(), t.d())]
        );
      case BLGeometryType.kArrayViewBoxI:
        final int n = t.n();
        return (
          type,
          <BLBoxI>[
            for (int i = 0; i < n; i++) BLBoxI(t.n(), t.n(), t.n(), t.n())
          ]
        );
      case BLGeometryType.kArrayViewBoxD:
        final int n = t.n();
        return (
          type,
          <BLBox>[for (int i = 0; i < n; i++) BLBox(t.d(), t.d(), t.d(), t.d())]
        );
      case BLGeometryType.kArrayViewRectI:
        final int n = t.n();
        return (
          type,
          <BLRectI>[
            for (int i = 0; i < n; i++) BLRectI(t.n(), t.n(), t.n(), t.n())
          ]
        );
      case BLGeometryType.kArrayViewRectD:
        final int n = t.n();
        return (
          type,
          <BLRect>[
            for (int i = 0; i < n; i++) BLRect(t.d(), t.d(), t.d(), t.d())
          ]
        );
      case BLGeometryType.kPath:
        return (type, path());
      default:
        throw FormatException('unknown geometry type $type');
    }
  }

  BLResult transform() {
    final int op = t.n();
    switch (op) {
      case BLTransformOp.kReset:
        return ctx.resetTransform();
      case BLTransformOp.kAssign:
        return ctx.setTransform(matrix());
      case BLTransformOp.kTransform:
        return ctx.applyTransform(matrix());
      case BLTransformOp.kPostTransform:
        return ctx.postTransform(matrix());
      case BLTransformOp.kTranslate:
        return ctx.translate(t.d(), t.d());
      case BLTransformOp.kPostTranslate:
        return ctx.postTranslate(t.d(), t.d());
      case BLTransformOp.kScale:
        return ctx.scale(t.d(), t.d());
      case BLTransformOp.kPostScale:
        return ctx.postScale(t.d(), t.d());
      case BLTransformOp.kSkew:
        return ctx.skew(t.d(), t.d());
      case BLTransformOp.kPostSkew:
        return ctx.postSkew(t.d(), t.d());
      case BLTransformOp.kRotate:
        return ctx.rotate(t.d());
      case BLTransformOp.kPostRotate:
        return ctx.postRotate(t.d());
      case BLTransformOp.kRotatePt:
        return ctx.rotate(t.d(), t.d(), t.d());
      case BLTransformOp.kPostRotatePt:
        return ctx.postRotate(t.d(), t.d(), t.d());
      default:
        throw FormatException('unknown transform op $op');
    }
  }

  BLResult text(bool stroke, bool glyphRun) {
    final bool intOrigin = t.n() != 0;
    final double x = t.d();
    final double y = t.d();
    final double size = f();
    final String text = kTexts[t.n()];
    final Object? st = style();
    final BLFont font = BLFont();
    font.createFromFace(face, size);
    final Object origin =
        intOrigin ? BLPointI(x.toInt(), y.toInt()) : BLPoint(x, y);
    if (glyphRun) {
      final BLGlyphBuffer gb = BLGlyphBuffer();
      gb.setUtf8Text(text);
      font.shape(gb);
      return stroke
          ? ctx.strokeGlyphRun(origin, font, gb.glyphRun, st)
          : ctx.fillGlyphRun(origin, font, gb.glyphRun, st);
    }
    return stroke
        ? ctx.strokeUtf8Text(origin, font, text, st)
        : ctx.fillUtf8Text(origin, font, text, st);
  }

  BLResult blit(String kind) {
    final BLImage img = image();
    final BLRectI? area = optArea();
    switch (kind) {
      case 'BII':
        return ctx.blitImage(BLPointI(t.n(), t.n()), img, area);
      case 'BID':
        return ctx.blitImage(BLPoint(t.d(), t.d()), img, area);
      case 'BSI':
        return ctx.blitScaledImage(
            BLRectI(t.n(), t.n(), t.n(), t.n()), img, area);
      default:
        return ctx.blitScaledImage(
            BLRect(t.d(), t.d(), t.d(), t.d()), img, area);
    }
  }

  BLResult mask(bool intOrigin) {
    final BLImage m = image();
    final BLRectI? area = optArea();
    final Object origin =
        intOrigin ? BLPointI(t.n(), t.n()) : BLPoint(t.d(), t.d());
    return ctx.fillMask(origin, m, area, style());
  }

  BLResult setStyle() {
    final int slot = t.n();
    if (t.peek() == 'n') {
      t.s();
      return ctx.disableStyle(slot);
    }
    final Object? st = style();
    if (st is BLObjectCore) {
      final int mode = t.n();
      return ctx.setStyle(slot, st, mode);
    }
    return ctx.setStyle(slot, st!);
  }

  void op(String name) {
    switch (name) {
      case 'F':
        final (int type, Object? data) = geometry();
        rec(ctx.fillGeometry(type, data, style()));
      case 'S':
        final (int type, Object? data) = geometry();
        rec(ctx.strokeGeometry(type, data, style()));
      case 'FRI':
        final BLRectI rc = BLRectI(t.n(), t.n(), t.n(), t.n());
        rec(ctx.fillRect(rc, style()));
      case 'FRD':
        final BLRect rc = BLRect(t.d(), t.d(), t.d(), t.d());
        rec(ctx.fillRect(rc, style()));
      case 'FPO':
      case 'SPO':
        final BLPoint o = BLPoint(t.d(), t.d());
        final BLPath p = path();
        final Object? st = style();
        rec(name == 'FPO'
            ? ctx.fillPathAt(o, p, st)
            : ctx.strokePathAt(o, p, st));
      case 'FA':
        rec(ctx.fillAll(style()));
      case 'FTX':
        rec(text(false, false));
      case 'FGR':
        rec(text(false, true));
      case 'STX':
        rec(text(true, false));
      case 'SGR':
        rec(text(true, true));
      case 'BII':
      case 'BID':
      case 'BSI':
      case 'BSD':
        rec(blit(name));
      case 'FMI':
        rec(mask(true));
      case 'FMD':
        rec(mask(false));
      case 'T':
        rec(transform());
      case 'ST':
        rec(setStyle());
      case 'GA':
        rec(ctx.setGlobalAlpha(t.d()));
      case 'FAL':
        rec(ctx.setFillAlpha(t.d()));
      case 'SAL':
        rec(ctx.setStrokeAlpha(t.d()));
      case 'SWS':
        rec(ctx.swapStyles(t.n()));
      case 'CO':
        rec(ctx.setCompOp(t.n()));
      case 'FR':
        rec(ctx.setFillRule(t.n()));
      case 'SW':
        rec(ctx.setStrokeWidth(t.d()));
      case 'ML':
        rec(ctx.setStrokeMiterLimit(t.d()));
      case 'CAP':
        rec(ctx.setStrokeCap(t.n(), t.n()));
      case 'CAPS':
        rec(ctx.setStrokeCaps(t.n()));
      case 'JN':
        rec(ctx.setStrokeJoin(t.n()));
      case 'TO':
        rec(ctx.setStrokeTransformOrder(t.n()));
      case 'FT':
        rec(ctx.setFlattenTolerance(t.d()));
      case 'HT':
        rec(ctx.setHint(t.n(), t.n()));
      case 'SV':
        rec(ctx.save());
      case 'SVC':
        final BLContextCookie c = BLContextCookie();
        rec(ctx.save(c));
        cookies.add(c);
      case 'RS':
        rec(ctx.restore());
      case 'RSC':
        rec(ctx.restore(cookies[t.n()]));
      case 'CLI':
        rec(ctx.clipToRect(BLRectI(t.n(), t.n(), t.n(), t.n())));
      case 'CLD':
        rec(ctx.clipToRect(BLRect(t.d(), t.d(), t.d(), t.d())));
      case 'RCL':
        rec(ctx.restoreClipping());
      case 'CA':
        rec(ctx.clearAll());
      case 'CRI':
        rec(ctx.clearRect(BLRectI(t.n(), t.n(), t.n(), t.n())));
      case 'CRD':
        rec(ctx.clearRect(BLRect(t.d(), t.d(), t.d(), t.d())));
      case 'UM':
        rec(ctx.userToMeta());
      case 'MANY':
        rec(many());
      case 'FL':
        rec(ctx.flush(BLContextFlushFlags.kSync));
      case 'LTX':
        rec(longText());
      default:
        throw FormatException('unknown op $name at ${t.i}');
    }
  }

  // `MANY` (context_dump.cpp `many_one()`).

  double _manyX(Lcg q) => ((q.below((dst.width + 8) * 4)) - 16) * 0.25;
  double _manyY(Lcg q) => ((q.below((dst.height + 8) * 4)) - 16) * 0.25;
  double _manyE(Lcg q, int n) => (1 + q.below(n * 4)) * 0.25;

  BLResult _manyOne(Lcg q, int kind) {
    if (kind == 5) {
      kind = q.below(5);
      if (kind == 3 && !q.chance(8)) kind = 0;
    }

    switch (kind) {
      case 0:
        final int x = q.below(dst.width + 16) - 8;
        final int y = q.below(dst.height + 16) - 8;
        final int w = 1 + q.below(24);
        final int h = 1 + q.below(24);
        return ctx.fillRect(BLRectI(x, y, w, h), BLRgba32(q.next()));

      case 1:
      case 2:
        final BLPath path = BLPath();
        final int n = kind == 1 ? 10 + q.below(10) : 2 + q.below(6);
        final double x0 = _manyX(q);
        final double y0 = _manyY(q);
        path.moveTo(x0, y0);
        for (int i = 0; i < n; i++) {
          switch (q.below(4)) {
            case 0:
            case 1:
              final double x1 = _manyX(q);
              final double y1 = _manyY(q);
              path.lineTo(x1, y1);
            case 2:
              if (kind == 2 && !q.chance(16)) {
                final double x1 = _manyX(q);
                final double y1 = _manyY(q);
                path.lineTo(x1, y1);
                break;
              }
              final double x1 = _manyX(q);
              final double y1 = _manyY(q);
              final double x2 = _manyX(q);
              final double y2 = _manyY(q);
              path.quadTo(x1, y1, x2, y2);
            default:
              if (!q.chance(16)) {
                final double x1 = _manyX(q);
                final double y1 = _manyY(q);
                path.lineTo(x1, y1);
                break;
              }
              final double x1 = _manyX(q);
              final double y1 = _manyY(q);
              final double x2 = _manyX(q);
              final double y2 = _manyY(q);
              final double x3 = _manyX(q);
              final double y3 = _manyY(q);
              path.cubicTo(x1, y1, x2, y2, x3, y3);
          }
        }
        if (q.chance(2)) path.close();
        final BLRgba32 c = BLRgba32(q.next());
        final BLPoint o = BLPoint(0.0, 0.0);
        return kind == 1
            ? ctx.fillPathAt(o, path, c)
            : ctx.strokePathAt(o, path, c);

      case 3:
        final BLRgba32 c = BLRgba32(q.next());
        switch (q.below(4)) {
          case 0:
            final double cx = _manyX(q);
            final double cy = _manyY(q);
            final double r = _manyE(q, 12);
            return ctx.fillGeometry(
                BLGeometryType.kCircle, BLCircle(cx, cy, r), c);
          case 1:
            final double cx = _manyX(q);
            final double cy = _manyY(q);
            final double rx = _manyE(q, 16);
            final double ry = _manyE(q, 8);
            return ctx.fillGeometry(
                BLGeometryType.kEllipse, BLEllipse(cx, cy, rx, ry), c);
          case 2:
            final double x = _manyX(q);
            final double y = _manyY(q);
            final double w = _manyE(q, 24);
            final double h = _manyE(q, 24);
            final double r = _manyE(q, 4);
            return ctx.fillGeometry(
                BLGeometryType.kRoundRect, BLRoundRect(x, y, w, h, r, r), c);
          default:
            final double x0 = _manyX(q);
            final double y0 = _manyY(q);
            final double x1 = _manyX(q);
            final double y1 = _manyY(q);
            final double x2 = _manyX(q);
            final double y2 = _manyY(q);
            return ctx.strokeGeometry(BLGeometryType.kTriangle,
                BLTriangle(x0, y0, x1, y1, x2, y2), c);
        }

      default:
        final double x = _manyX(q);
        final double y = _manyY(q);
        final double w = _manyE(q, 16);
        final double h = _manyE(q, 16);
        return ctx.fillRect(BLRect(x, y, w, h));
    }
  }

  BLResult many() {
    final int kind = t.n();
    final int count = t.n();
    final Lcg q = Lcg(x32());
    BLResult result = BLResultCode.kSuccess;
    for (int i = 0; i < count; i++) {
      final BLResult x = _manyOne(q, kind);
      if (result == BLResultCode.kSuccess) result = x;
    }
    return result;
  }

  BLResult longText() {
    final bool stroke = t.n() != 0;
    final double x = t.d();
    final double y = t.d();
    final double size = f();
    final String text = kLongTexts[t.n()];
    final Object? st = style();
    final BLFont font = BLFont();
    font.createFromFace(face, size);
    final BLPoint origin = BLPoint(x, y);
    return stroke
        ? ctx.strokeUtf8Text(origin, font, text, st)
        : ctx.fillUtf8Text(origin, font, text, st);
  }

  /// Runs the scene and returns the result part (after ` = `).
  String run() {
    final String name = t.s();
    final int w = t.n();
    final int h = t.n();
    final int fmt = t.n();
    final int bgSeed = x32();
    dst = genImage(w, h, fmt, bgSeed);

    final BLResult r = ctx.begin(
        dst,
        BLContextCreateInfo(
            flags: createFlags,
            threadCount: threadCount,
            threadingBackend: threadingBackend,
            pipelinedBatches: pipelinedBatches));
    if (r != BLResultCode.kSuccess) throw StateError('begin failed: $r');
    afterBegin?.call(ctx);

    while (t.peek() != '=') {
      op(t.s());
    }

    beforeEnd?.call(ctx);
    if (threadCount != 0) ctx.flush(BLContextFlushFlags.kSync);
    final int errorFlags = ctx.accumulatedErrorFlags;
    ctx.end();

    final StringBuffer out = StringBuffer();
    out.write(_hex(hashImage(dst), 16));
    out.write(' ${_hex(errorFlags, 8)} ${results.length}');
    for (final String s in results) {
      out.write(' $s');
    }

    if (name.startsWith('px_')) {
      out.write(' px');
      final BLImageData d = BLImageData();
      dst.getData(d);
      final Uint8List px = d.pixelData!;
      for (int y = 0; y < d.size.h; y++) {
        final int row = d.pixelOffset + y * d.stride;
        for (int x = 0; x < d.size.w; x++) {
          if (d.format == BLFormat.kA8) {
            out.write(' ${_hex(px[row + x], 2)}');
          } else {
            final int o = row + x * 4;
            final int v = px[o] |
                (px[o + 1] << 8) |
                (px[o + 2] << 16) |
                (px[o + 3] << 24);
            out.write(' ${_hex(v, 8)}');
          }
        }
      }
    }
    return out.toString();
  }
}

/// Splits a scene line into `(scene, expected result, libm part)`.
(String, String, String) splitScene(String line) {
  final int eq = line.indexOf(' = ');
  final int bar = line.indexOf(' | ');
  final String scene = line.substring(0, eq + 2);
  final String expected =
      bar < 0 ? line.substring(eq + 3) : line.substring(eq + 3, bar);
  // The dump prints hex digits in upper case, LibmReplay keys are lower case
  // (function names are single letters).
  final String libm = bar < 0
      ? ''
      : line
          .substring(bar + 3)
          .split(' ')
          .map((String s) => s.length == 16 ? s.toLowerCase() : s)
          .join(' ');
  return (scene, expected, libm);
}
