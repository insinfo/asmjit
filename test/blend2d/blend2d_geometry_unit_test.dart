// Ports of upstream's UNIT tests of the geometry code (blend2d/core/
// matrix_test.cpp; core/path_test.cpp is in blend2d_geometry_path_test.dart;
// geometry/bezier_test.cpp is empty upstream), API checks of the geometry
// types, and the records that prove the upstream bugs the port deviates from
// (test/data/blend2d_geometry_misc.txt).
import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';
import 'package:asmjit/src/blend2d/core/path.dart'
    show kBLPathPrivateImplSize, capacityFromImplSize, implSizeFromCapacity;
import 'package:asmjit/src/blend2d/geometry/commons.dart' as geom;
import 'package:asmjit/src/blend2d/geometry/math.dart';
import 'package:asmjit/src/blend2d/geometry/tolerance.dart';
import 'package:test/test.dart';

import 'geometry_data.dart';

List<double> _vertices(BLPath p) =>
    [for (var i = 0; i < p.size * 2; i++) p.vertexData[i]];

List<int> _commands(BLPath p) =>
    [for (var i = 0; i < p.size; i++) p.commandAt(i)];

void main() {
  final misc = readData('blend2d_geometry_misc.txt');

  group('matrix_test.cpp', () {
    test('matrix types', () {
      var m = BLMatrix2D.makeIdentity();
      expect(m.type(), BLTransformType.kIdentity);

      m = BLMatrix2D.makeTranslation(1.0, 2.0);
      expect(m.type(), BLTransformType.kTranslate);

      m = BLMatrix2D.makeScaling(2.0, 2.0);
      expect(m.type(), BLTransformType.kScale);

      m.m10 = 3.0;
      expect(m.type(), BLTransformType.kAffine);

      m.reset(0.0, 1.0, 1.0, 0.0, 0.0, 0.0);
      expect(m.type(), BLTransformType.kSwap);

      m.reset(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
      expect(m.type(), BLTransformType.kInvalid);
    });

    test('special-case transformations match matrix multiplication', () {
      const kIdentity = 0, kTranslate = 1, kScale = 2, kSkew = 3;
      const kRotate = 4, kCount = 5;
      final ptOffset = BLPoint(128.0, 64.0);
      final ptScale = BLPoint(1.5, 2.0);
      final ptSkew = BLPoint(1.5, 2.0);
      const angle = 0.9;

      BLMatrix2D create(int type) {
        switch (type) {
          case kTranslate:
            return BLMatrix2D.makeTranslation(ptOffset.x, ptOffset.y);
          case kScale:
            return BLMatrix2D.makeScaling(ptScale.x, ptScale.y);
          case kSkew:
            return BLMatrix2D.makeSkewing(ptSkew.x, ptSkew.y);
          case kRotate:
            return BLMatrix2D.makeRotation(angle);
          default:
            return BLMatrix2D.makeIdentity();
        }
      }

      // Upstream compares with 1e-8 ("if Blend2D is compiled with FMA
      // enabled there could be a difference greater than our epsilon").
      bool compare(BLMatrix2D a, BLMatrix2D b) {
        var diff = 0.0;
        for (var k = 0; k < 6; k++) {
          diff = blMax(diff, blAbs(a[k] - b[k]));
        }
        return diff < 1e-8;
      }

      for (var aType = 0; aType < kCount; aType++) {
        for (var bType = 0; bType < kCount; bType++) {
          final a = create(aType);
          final b = create(bType);
          final m = a.copy();
          final n = a.copy();

          for (var post = 0; post < 2; post++) {
            if (post == 0) {
              m.transform(b);
            } else {
              m.postTransform(b);
            }

            switch (bType) {
              case kIdentity:
                break;
              case kTranslate:
                if (post == 0) {
                  n.translate(ptOffset.x, ptOffset.y);
                } else {
                  n.postTranslate(ptOffset.x, ptOffset.y);
                }
              case kScale:
                if (post == 0) {
                  n.scale(ptScale.x, ptScale.y);
                } else {
                  n.postScale(ptScale.x, ptScale.y);
                }
              case kSkew:
                if (post == 0) {
                  n.skew(ptSkew.x, ptSkew.y);
                } else {
                  n.postSkew(ptSkew.x, ptSkew.y);
                }
              case kRotate:
                if (post == 0) {
                  n.rotate(angle);
                } else {
                  n.postRotate(angle);
                }
            }

            expect(compare(m, n), isTrue,
                reason: 'Matrices do not match [$aType x $bType] post=$post: '
                    '$m != $n');
          }
        }
      }
    });
  });

  group('geometry types', () {
    test('equality is binary (bl_equals)', () {
      expect(BLPoint(0.0, 1.0) == BLPoint(-0.0, 1.0), isFalse);
      expect(BLPoint(double.nan, 1.0) == BLPoint(double.nan, 1.0), isTrue);
      expect(BLBox(1, 2, 3, 4) == BLBox(1, 2, 3, 4), isTrue);
      expect(BLMatrix2D(0.0) == BLMatrix2D(-0.0), isFalse);
      // Upstream's BLRoundRect::equals() compares rx with other.ry.
      expect(BLRoundRect(0, 0, 1, 1, 2, 3) == BLRoundRect(0, 0, 1, 1, 2, 3),
          isFalse);
      expect(BLRoundRect(0, 0, 1, 1, 2, 2) == BLRoundRect(0, 0, 1, 1, 2, 2),
          isTrue);
    });

    test('min/max/abs semantics of api.h', () {
      expect(blMin(1.0, double.nan), 1.0);
      expect(blMin(double.nan, 1.0).isNaN, isTrue);
      expect(blMax(double.nan, 1.0).isNaN, isTrue);
      expect(blMax(1.0, double.nan), 1.0);
      expect(blAbs(-0.0).isNegative, isTrue);
      expect(BLPoint.min(BLPoint(1, 5), BLPoint(2, 3)), BLPoint(1, 3));
      expect(BLPoint(1, 2) + BLPoint(3, 4), BLPoint(4, 6));
      expect(BLPoint(1, 2).mulScalar(2), BLPoint(2, 4));
    });

    test('commons_p.h', () {
      expect(geom.isValidRectI(BLRectI(0, 0, 1, 1)), isTrue);
      expect(geom.isValidRectI(BLRectI(0x7FFFFFFF, 0, 1, 1)), isFalse);
      expect(geom.isValidBox(BLBox(0, 0, 0, 1)), isFalse);
      expect(geom.cross(BLPoint(1, 0), BLPoint(0, 1)), 1.0);
      expect(geom.dot(BLPoint(1, 2), BLPoint(3, 4)), 11.0);
      expect(geom.normal(BLPoint(1, 2)), BLPoint(-2, 1));
      expect(
          geom.lineVectorIntersection(
              BLPoint(0, 0), BLPoint(1, 0), BLPoint(5, -5), BLPoint(0, 1)),
          BLPoint(5, 0));
      final b = BLBox(0, 0, 1, 1);
      geom.boundPoint(b, BLPoint(-1, 5));
      expect(b, BLBox(-1, 0, 1, 5));
      final i = BLBox();
      expect(
          geom.intersectBox(i, BLBox(0, 0, 2, 2), BLBox(1, 1, 3, 3)), isTrue);
      expect(i, BLBox(1, 1, 2, 2));
      expect(geom.subsumesBox(BLBox(0, 0, 3, 3), i), isTrue);
      expect(geom.overlapsBox(BLBox(0, 0, 1, 1), BLBox(1, 1, 2, 2)), isFalse);
      final t = makeTolerance(0.5);
      expect(
          [t.tolerance, t.toleranceMul4, t.toleranceMul54], [0.5, 2.0, 27.0]);
    });
  });

  group('upstream constants', () {
    test('struct sizes (sizetable.cpp) and BLPathPrivateImpl', () {
      final t = Tokens(casePart(misc.firstWhere((l) => l.startsWith('sizes'))));
      t.expect('sizes');
      expect(kBLPathPrivateImplSize, t.n());
      t.n(); // sizeof(BLPathImpl)
      for (var i = 0; i <= BLGeometryType.kSimpleLast; i++) {
        expect(geom.geometryTypeSizeTable[i], t.n(), reason: 'type $i');
      }
      expect(capacityFromImplSize(implSizeFromCapacity(54)), 54);
    });

    test('bl_default_approximation_options', () {
      final t =
          Tokens(casePart(misc.firstWhere((l) => l.startsWith('approx'))));
      t.expect('approx');
      final o = blDefaultApproximationOptions;
      expect(o.flattenMode, t.n());
      expect(o.offsetMode, t.n());
      expect(dh(o.flattenTolerance), t.s());
      expect(dh(o.simplifyTolerance), t.s());
      expect(dh(o.offsetParameter), t.s());
    });

    test('BLStrokeOptions defaults and equality', () {
      final a = BLStrokeOptions();
      expect([a.width, a.miterLimit, a.dashOffset], [1.0, 4.0, 0.0]);
      final b = BLStrokeOptions.from(a)..setCaps(BLStrokeCap.kRound);
      expect(a == b, isFalse);
      expect(b.cap(BLStrokeCapPosition.kEnd), BLStrokeCap.kRound);
      b.reset();
      expect(a == b, isTrue);
    });
  });

  group('upstream bugs (proven by the recorded upstream output)', () {
    test('CCW polygons / array views read past the input array', () {
      // geometry_dump puts sentinels (7777 / 9000) after the input arrays;
      // upstream's output contains them, the port reverses the input.
      for (final line in misc.where((l) => l.startsWith('bug '))) {
        final t = Tokens(casePart(line));
        t.expect('bug');
        final type = t.n();
        final n = t.n();
        expect(t.n(), BLResultCode.kSuccess);
        final upstream = BLPath();
        readRawPath(t, upstream);

        final p = BLPath();
        if (type == BLGeometryType.kPolygonD) {
          final pts = [
            for (var k = 0; k < n; k++)
              BLPoint((k * 10 + 1).toDouble(), (k * 10 + 2).toDouble())
          ];
          expect(upstream.vertexAt(0), BLPoint(7777, 7777));
          expect(_vertices(upstream).contains(1.0), isFalse,
              reason: 'upstream skips data[0]');
          expect(p.addPolygon(pts, null, BLGeometryDirection.kCCW),
              BLResultCode.kSuccess);
          final expected = BLPath()..moveTo(pts[n - 1].x, pts[n - 1].y);
          for (var k = n - 2; k >= 0; k--) {
            expected.lineTo(pts[k].x, pts[k].y);
          }
          expected.close();
          expect(p.equals(expected), isTrue);
        } else {
          final boxes = [
            for (var k = 0; k < n; k++)
              BLBox((k * 10).toDouble(), (k * 10).toDouble(),
                  (k * 10 + 5).toDouble(), (k * 10 + 5).toDouble())
          ];
          expect(_vertices(upstream).every((v) => v.isNaN || v >= 9000), isTrue,
              reason: 'upstream reads the sentinels only');
          expect(p.addBoxArray(boxes, null, BLGeometryDirection.kCCW),
              BLResultCode.kSuccess);
          final expected = BLPath();
          for (var k = n - 1; k >= 0; k--) {
            expected.addBoxD(boxes[k], BLGeometryDirection.kCCW);
          }
          expect(p.equals(expected), isTrue);
        }
        expect(p.size, upstream.size);
      }
    });

    test('add_geometry(PATH, self, CCW) reverses uninitialized vertices', () {
      final t =
          Tokens(casePart(misc.firstWhere((l) => l.startsWith('bugself'))));
      t.expect('bugself');
      expect(t.n(), BLResultCode.kSuccess);
      final upstream = BLPath();
      readRawPath(t, upstream);
      // Upstream: 3 + 6 vertices (the 3 reserved ones are reversed too).
      expect(upstream.size, 9);

      final p = BLPath()
        ..moveTo(1, 2)
        ..lineTo(3, 4)
        ..lineTo(5, 6);
      expect(
          p.addGeometry(
              BLGeometryType.kPath, p, null, BLGeometryDirection.kCCW),
          BLResultCode.kSuccess);
      expect(_commands(p), [0, 1, 1, 0, 1, 1]);
      expect(_vertices(p), [1, 2, 3, 4, 5, 6, 5, 6, 3, 4, 1, 2]);
    });

    test('fit_to() of a leading curve reads before the vertex array', () {
      final t =
          Tokens(casePart(misc.firstWhere((l) => l.startsWith('bugfit'))));
      t.expect('bugfit');
      expect(t.n(), 1, reason: 'both paths are equal');
      expect(t.n(), BLResultCode.kSuccess);
      final up = BLPath();
      readRawPath(t, up);
      expect(t.n(), BLResultCode.kSuccess);
      final uq = BLPath();
      readRawPath(t, uq);
      expect(up.equals(uq), isFalse,
          reason: 'equal input paths, different results upstream');

      final p = BLPath()
        ..moveTo(0, 0)
        ..lineTo(10, 10)
        ..lineTo(20, 0);
      p.setVertexAt(0, BLPathCmd.kQuad, 0, 0);
      expect(p.fitTo(BLRect(0, 0, 100, 100), 0),
          BLResultCode.kErrorInvalidGeometry);
    });
  });

  test('cbrt (FreeBSD/musl) is close to exact', () {
    for (final x in [0.0, -0.0, 1.0, 8.0, -27.0, 1e-300, 5e-324, 1e300, 2.5]) {
      final r = blCbrtImpl(x);
      if (x == 0) {
        expect(dh(r), dh(x));
      } else {
        expect((r * r * r - x).abs() <= x.abs() * 1e-15, isTrue, reason: '$x');
      }
    }
    expect(blCbrtImpl(double.infinity), double.infinity);
    expect(blCbrtImpl(double.nan).isNaN, isTrue);
    expect(blCbrtImpl(-8.0), -2.0);
    expect(Float64List.fromList([blCbrtImpl(27.0)])[0], 3.0);
  });
}
