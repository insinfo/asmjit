// Port of blend2d/core/matrix.h, matrix.cpp and matrix_p.h: `BLMatrix2D`
// (2D affine transformation matrix), `BLTransformType`, `BLTransformOp` and
// the `bl::TransformInternal` helpers.
//
// matrix_sse2.cpp / matrix_avx.cpp only vectorize `map_pointd_array()` with
// the same per-component arithmetic as the scalar functions ported here (the
// reference data is checked against an x86_64 SSE2 build too).
import 'dart:typed_data';

import '../support/math.dart';
import 'geometry.dart';
import 'result.dart';

/// Transformation matrix type that can be obtained by calling
/// [BLMatrix2D.type] (`BLTransformType`).
abstract final class BLTransformType {
  /// Identity matrix (BL_TRANSFORM_TYPE_IDENTITY).
  static const int kIdentity = 0;

  /// Has translation part (the rest is like identity)
  /// (BL_TRANSFORM_TYPE_TRANSLATE).
  static const int kTranslate = 1;

  /// Has translation and scaling parts (BL_TRANSFORM_TYPE_SCALE).
  static const int kScale = 2;

  /// Has translation and scaling parts, however scaling swaps X/Y
  /// (BL_TRANSFORM_TYPE_SWAP).
  static const int kSwap = 3;

  /// Generic affine matrix (BL_TRANSFORM_TYPE_AFFINE).
  static const int kAffine = 4;

  /// Invalid/degenerate matrix not useful for transformations
  /// (BL_TRANSFORM_TYPE_INVALID).
  static const int kInvalid = 5;

  /// Maximum value of `BLTransformType` (BL_TRANSFORM_TYPE_MAX_VALUE).
  static const int kMaxValue = 5;
}

/// Transformation matrix operation type (`BLTransformOp`).
abstract final class BLTransformOp {
  /// Reset matrix to identity (argument ignored, should be null).
  static const int kReset = 0;

  /// Assign (copy) the other matrix.
  static const int kAssign = 1;

  /// Translate the matrix by [x, y].
  static const int kTranslate = 2;

  /// Scale the matrix by [x, y].
  static const int kScale = 3;

  /// Skew the matrix by [x, y].
  static const int kSkew = 4;

  /// Rotate the matrix by the given angle about [0, 0].
  static const int kRotate = 5;

  /// Rotate the matrix by the given angle about [x, y].
  static const int kRotatePt = 6;

  /// Transform this matrix by other [BLMatrix2D].
  static const int kTransform = 7;

  /// Post-translate the matrix by [x, y].
  static const int kPostTranslate = 8;

  /// Post-scale the matrix by [x, y].
  static const int kPostScale = 9;

  /// Post-skew the matrix by [x, y].
  static const int kPostSkew = 10;

  /// Post-rotate the matrix about [0, 0].
  static const int kPostRotate = 11;

  /// Post-rotate the matrix about a reference [BLPoint].
  static const int kPostRotatePt = 12;

  /// Post-transform this matrix by other [BLMatrix2D].
  static const int kPostTransform = 13;

  /// Maximum value of `BLTransformOp`.
  static const int kMaxValue = 13;
}

/// `BL_MATRIX_TYPE_MINIMUM_SIZE` (blend2d/core/api-internal_p.h): the
/// minimum number of points to transform before the transform type is
/// checked to pick a specialized function.
const int kBLMatrixTypeMinimumSize = 16;

/// 2D matrix represents an affine transformation matrix that can be used to
/// transform geometry and images (`BLMatrix2D`).
final class BLMatrix2D {
  double m00;
  double m01;
  double m10;
  double m11;
  double m20;
  double m21;

  /// Creates a new matrix initialized to `[m00, m01, m10, m11, m20, m21]`
  /// (identity by default; the C++ default constructor leaves it
  /// uninitialized).
  BLMatrix2D(
      [this.m00 = 1.0,
      this.m01 = 0.0,
      this.m10 = 0.0,
      this.m11 = 1.0,
      this.m20 = 0.0,
      this.m21 = 0.0]);

  /// `make_identity()`.
  factory BLMatrix2D.makeIdentity() => BLMatrix2D(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);

  /// `make_translation(x, y)`.
  factory BLMatrix2D.makeTranslation(double x, double y) =>
      BLMatrix2D(1.0, 0.0, 0.0, 1.0, x, y);

  /// `make_scaling(x, y)` (`make_scaling(xy)` when [y] is omitted).
  factory BLMatrix2D.makeScaling(double x, [double? y]) =>
      BLMatrix2D(x, 0.0, 0.0, y ?? x, 0.0, 0.0);

  /// `make_rotation(angle, x, y)`.
  factory BLMatrix2D.makeRotation(double angle,
          [double x = 0.0, double y = 0.0]) =>
      BLMatrix2D()..resetToRotation(angle, x, y);

  /// `make_skewing(x, y)`.
  factory BLMatrix2D.makeSkewing(double x, double y) =>
      BLMatrix2D()..resetToSkewing(x, y);

  /// `make_sin_cos(sin, cos, tx, ty)`.
  factory BLMatrix2D.makeSinCos(double sin, double cos,
          [double tx = 0.0, double ty = 0.0]) =>
      BLMatrix2D(cos, sin, -sin, cos, tx, ty);

  BLMatrix2D copy() => BLMatrix2D(m00, m01, m10, m11, m20, m21);

  /// Matrix values as `m[0..5]` (`m00, m01, m10, m11, m20, m21`).
  double operator [](int i) {
    switch (i) {
      case 0:
        return m00;
      case 1:
        return m01;
      case 2:
        return m10;
      case 3:
        return m11;
      case 4:
        return m20;
      case 5:
        return m21;
      default:
        throw RangeError.index(i, this, 'index', null, 6);
    }
  }

  void operator []=(int i, double value) {
    switch (i) {
      case 0:
        m00 = value;
      case 1:
        m01 = value;
      case 2:
        m10 = value;
      case 3:
        m11 = value;
      case 4:
        m20 = value;
      case 5:
        m21 = value;
      default:
        throw RangeError.index(i, this, 'index', null, 6);
    }
  }

  // Reset
  // =====

  /// `reset()` (identity) or `reset(m00, m01, m10, m11, m20, m21)`.
  void reset(
      [double m00Value = 1.0,
      double m01Value = 0.0,
      double m10Value = 0.0,
      double m11Value = 1.0,
      double m20Value = 0.0,
      double m21Value = 0.0]) {
    m00 = m00Value;
    m01 = m01Value;
    m10 = m10Value;
    m11 = m11Value;
    m20 = m20Value;
    m21 = m21Value;
  }

  /// `reset(const BLMatrix2D& other)`.
  void resetTo(BLMatrix2D other) =>
      reset(other.m00, other.m01, other.m10, other.m11, other.m20, other.m21);

  /// `reset_to_translation(x, y)`.
  void resetToTranslation(double x, double y) =>
      reset(1.0, 0.0, 0.0, 1.0, x, y);

  /// `reset_to_scaling(x, y)` (`reset_to_scaling(xy)` without [y]).
  void resetToScaling(double x, [double? y]) =>
      reset(x, 0.0, 0.0, y ?? x, 0.0, 0.0);

  /// `reset_to_skewing(x, y)` (`bl_matrix2d_set_skewing()`).
  void resetToSkewing(double x, double y) {
    final xTan = blTan(x);
    final yTan = blTan(y);
    reset(1.0, yTan, xTan, 1.0, 0.0, 0.0);
  }

  /// `reset_to_sin_cos(sin, cos, tx, ty)`.
  void resetToSinCos(double sin, double cos,
          [double tx = 0.0, double ty = 0.0]) =>
      reset(cos, sin, -sin, cos, tx, ty);

  /// `reset_to_rotation(angle, x, y)` (`bl_matrix2d_set_rotation()`).
  void resetToRotation(double angle, [double x = 0.0, double y = 0.0]) {
    final as = blSin(angle);
    final ac = blCos(angle);
    reset(ac, as, -as, ac, x, y);
  }

  // Equality
  // ========

  /// `equals()` - IEEE comparison of all 6 values.
  bool equals(BLMatrix2D other) =>
      blEquals(m00, other.m00) &&
      blEquals(m01, other.m01) &&
      blEquals(m10, other.m10) &&
      blEquals(m11, other.m11) &&
      blEquals(m20, other.m20) &&
      blEquals(m21, other.m21);

  @override
  bool operator ==(Object other) => other is BLMatrix2D && equals(other);

  @override
  int get hashCode => Object.hash(m00, m01, m10, m11, m20, m21);

  // Matrix Properties
  // =================

  /// Returns the matrix type (`bl_matrix2d_get_type()`), see
  /// [BLTransformType].
  int type() => blMatrix2DGetType(this);

  /// Calculates the matrix determinant.
  double determinant() => m00 * m11 - m01 * m10;

  // Matrix Operations
  // =================

  /// `translate(x, y)`.
  BLResult translate(double x, double y) {
    m20 += x * m00 + y * m10;
    m21 += x * m01 + y * m11;
    return BLResultCode.kSuccess;
  }

  /// `scale(x, y)` (`scale(xy)` without [y]).
  BLResult scale(double x, [double? y]) {
    final yy = y ?? x;
    m00 *= x;
    m01 *= x;
    m10 *= yy;
    m11 *= yy;
    return BLResultCode.kSuccess;
  }

  /// `skew(x, y)`.
  BLResult skew(double x, double y) =>
      _applyOp2(BLTransformOp.kSkew, x, y, 0.0);

  /// `rotate(angle)`.
  BLResult rotate(double angle) =>
      _applyOp2(BLTransformOp.kRotate, angle, 0.0, 0.0);

  /// `rotate(angle, x, y)`.
  BLResult rotatePt(double angle, double x, double y) =>
      _applyOp2(BLTransformOp.kRotatePt, angle, x, y);

  /// `transform(m)`: `this = m * this`.
  BLResult transform(BLMatrix2D m) =>
      blMatrix2DApplyOp(this, BLTransformOp.kTransform, m);

  /// `post_translate(x, y)`.
  BLResult postTranslate(double x, double y) {
    m20 += x;
    m21 += y;
    return BLResultCode.kSuccess;
  }

  /// `post_scale(x, y)` (`post_scale(xy)` without [y]).
  BLResult postScale(double x, [double? y]) {
    final yy = y ?? x;
    m00 *= x;
    m01 *= yy;
    m10 *= x;
    m11 *= yy;
    m20 *= x;
    m21 *= yy;
    return BLResultCode.kSuccess;
  }

  /// `post_skew(x, y)`.
  BLResult postSkew(double x, double y) =>
      _applyOp2(BLTransformOp.kPostSkew, x, y, 0.0);

  /// `post_rotate(angle)`.
  BLResult postRotate(double angle) =>
      _applyOp2(BLTransformOp.kPostRotate, angle, 0.0, 0.0);

  /// `post_rotate(angle, x, y)`.
  BLResult postRotatePt(double angle, double x, double y) =>
      _applyOp2(BLTransformOp.kPostRotatePt, angle, x, y);

  /// `post_transform(m)`: `this = this * m`.
  BLResult postTransform(BLMatrix2D m) =>
      blMatrix2DApplyOp(this, BLTransformOp.kPostTransform, m);

  /// Inverts the matrix (`invert()`), returns `BL_ERROR_INVALID_VALUE` (and
  /// keeps the matrix) if it cannot be inverted.
  BLResult invert() => blMatrix2DInvert(this, this);

  /// `BLMatrix2D::invert(dst, src)`.
  static BLResult invertTo(BLMatrix2D dst, BLMatrix2D src) =>
      blMatrix2DInvert(dst, src);

  // Map
  // ===

  /// `map_point(x, y)`.
  BLPoint mapPoint(double x, double y) =>
      BLPoint(x * m00 + y * m10 + m20, x * m01 + y * m11 + m21);

  /// `map_vector(x, y)`.
  BLPoint mapVector(double x, double y) =>
      BLPoint(x * m00 + y * m10, x * m01 + y * m11);

  BLResult _applyOp2(int op, double a, double b, double c) {
    final data = _opData;
    data[0] = a;
    data[1] = b;
    data[2] = c;
    return blMatrix2DApplyOp(this, op, data);
  }

  @override
  String toString() => 'BLMatrix2D($m00, $m01, $m10, $m11, $m20, $m21)';
}

final Float64List _opData = Float64List(3);

// bl::Transform - API - Reset
// ===========================

/// `bl_matrix2d_set_identity()`.
BLResult blMatrix2DSetIdentity(BLMatrix2D self) {
  self.reset(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);
  return BLResultCode.kSuccess;
}

/// `bl_matrix2d_set_translation()`.
BLResult blMatrix2DSetTranslation(BLMatrix2D self, double x, double y) {
  self.reset(1.0, 0.0, 0.0, 1.0, x, y);
  return BLResultCode.kSuccess;
}

/// `bl_matrix2d_set_scaling()`.
BLResult blMatrix2DSetScaling(BLMatrix2D self, double x, double y) {
  self.reset(x, 0.0, 0.0, y, 0.0, 0.0);
  return BLResultCode.kSuccess;
}

/// `bl_matrix2d_set_skewing()`.
BLResult blMatrix2DSetSkewing(BLMatrix2D self, double x, double y) {
  self.resetToSkewing(x, y);
  return BLResultCode.kSuccess;
}

/// `bl_matrix2d_set_rotation()`.
BLResult blMatrix2DSetRotation(
    BLMatrix2D self, double angle, double x, double y) {
  self.resetToRotation(angle, x, y);
  return BLResultCode.kSuccess;
}

// bl::Transform - API - Accessors
// ===============================

/// `bl_matrix2d_get_type()`.
int blMatrix2DGetType(BLMatrix2D self) {
  final m00 = self.m00;
  final m01 = self.m01;
  final m10 = self.m10;
  final m11 = self.m11;
  final m20 = self.m20;
  final m21 = self.m21;

  const int kBit00 = 1 << 3;
  const int kBit01 = 1 << 2;
  const int kBit10 = 1 << 1;
  const int kBit11 = 1 << 0;

  final valueMsk = ((m00 != 0.0) ? kBit00 : 0) |
      ((m01 != 0.0) ? kBit01 : 0) |
      ((m10 != 0.0) ? kBit10 : 0) |
      ((m11 != 0.0) ? kBit11 : 0);

  // Bit-table that contains ones for `value_msk` combinations that are
  // considered valid.
  const int validTab = (0 << (0 | 0 | 0 | 0)) | // [m00==0 m01==0 m10==0 m11==0]
      (0 << (0 | 0 | 0 | kBit11)) | // [m00==0 m01==0 m10==0 m11!=0]
      (0 << (0 | 0 | kBit10 | 0)) | // [m00==0 m01==0 m10!=0 m11==0]
      (1 << (0 | 0 | kBit10 | kBit11)) | // [m00==0 m01==0 m10!=0 m11!=0]
      (0 << (0 | kBit01 | 0 | 0)) | // [m00==0 m01!=0 m10==0 m11==0]
      (0 << (0 | kBit01 | 0 | kBit11)) | // [m00==0 m01!=0 m10==0 m11!=0]
      (1 << (0 | kBit01 | kBit10 | 0)) | // [m00==0 m01!=0 m10!=0 m11==0] [SWAP]
      (1 << (0 | kBit01 | kBit10 | kBit11)) | // [m00==0 m01!=0 m10!=0 m11!=0]
      (0 << (kBit00 | 0 | 0 | 0)) | // [m00!=0 m01==0 m10==0 m11==0]
      (1 <<
          (kBit00 | 0 | 0 | kBit11)) | // [m00!=0 m01==0 m10==0 m11!=0] [SCALE]
      (0 << (kBit00 | 0 | kBit10 | 0)) | // [m00!=0 m01==0 m10!=0 m11==0]
      (1 <<
          (kBit00 |
              0 |
              kBit10 |
              kBit11)) | // [m00!=0 m01==0 m10!=0 m11!=0] [AFFINE]
      (1 << (kBit00 | kBit01 | 0 | 0)) | // [m00!=0 m01!=0 m10==0 m11==0]
      (1 <<
          (kBit00 |
              kBit01 |
              0 |
              kBit11)) | // [m00!=0 m01!=0 m10==0 m11!=0] [AFFINE]
      (1 <<
          (kBit00 |
              kBit01 |
              kBit10 |
              0)) | // [m00!=0 m01!=0 m10!=0 m11==0] [AFFINE]
      (1 <<
          (kBit00 |
              kBit01 |
              kBit10 |
              kBit11)); // [m00!=0 m01!=0 m10!=0 m11!=0] [AFFINE]

  final d = m00 * m11 - m01 * m10;
  if (((1 << valueMsk) & validTab) == 0 ||
      !d.isFinite ||
      !m20.isFinite ||
      !m21.isFinite) {
    return BLTransformType.kInvalid;
  }

  // Transformation matrix is not swap/affine if:
  //   [. 0]
  //   [0 .]
  //   [. .]
  if (valueMsk != (kBit00 | kBit11)) {
    return (valueMsk == (kBit01 | kBit10))
        ? BLTransformType.kSwap
        : BLTransformType.kAffine;
  }

  // Transformation matrix is not scaling if:
  //   [1 .]
  //   [. 1]
  //   [. .]
  if (!((m00 == 1.0) & (m11 == 1.0))) return BLTransformType.kScale;

  // Transformation matrix is not translation if:
  //   [. .]
  //   [. .]
  //   [0 0]
  if (!((m20 == 0.0) & (m21 == 0.0))) return BLTransformType.kTranslate;

  return BLTransformType.kIdentity;
}

// bl::Transform - API - Operations
// ================================

/// `bl_matrix2d_apply_op(self, op_type, op_data)`.
///
/// [opData] is `null` for [BLTransformOp.kReset], a [BLMatrix2D] for
/// [BLTransformOp.kAssign] / `kTransform` / `kPostTransform`, and a
/// `List<double>` (`[x, y]`, `[angle]` or `[angle, x, y]`) otherwise.
BLResult blMatrix2DApplyOp(BLMatrix2D self, int opType, Object? opData) {
  final a = self;

  switch (opType) {
    //      |1 0|
    // A' = |0 1|
    //      |0 0|
    case BLTransformOp.kReset:
      a.reset();
      return BLResultCode.kSuccess;

    //
    // A' = B
    //
    case BLTransformOp.kAssign:
      a.resetTo(opData as BLMatrix2D);
      return BLResultCode.kSuccess;

    //      [1 0]
    // A' = [0 1] * A
    //      [X Y]
    case BLTransformOp.kTranslate:
      {
        final data = opData as List<double>;
        final x = data[0];
        final y = data[1];

        a.m20 += x * a.m00 + y * a.m10;
        a.m21 += x * a.m01 + y * a.m11;

        return BLResultCode.kSuccess;
      }

    //      [X 0]
    // A' = [0 Y] * A
    //      [0 0]
    case BLTransformOp.kScale:
      {
        final data = opData as List<double>;
        final x = data[0];
        final y = data[1];

        a.m00 *= x;
        a.m01 *= x;
        a.m10 *= y;
        a.m11 *= y;

        return BLResultCode.kSuccess;
      }

    //      [  1    tan(y)]
    // A' = [tan(x)   1   ] * A
    //      [  0      0   ]
    case BLTransformOp.kSkew:
      {
        final data = opData as List<double>;
        final x = data[0];
        final y = data[1];
        final xTan = blTan(x);
        final yTan = blTan(y);

        final t00 = yTan * a.m10;
        final t01 = yTan * a.m11;

        a.m10 += xTan * a.m00;
        a.m11 += xTan * a.m01;

        a.m00 += t00;
        a.m01 += t01;

        return BLResultCode.kSuccess;
      }

    // Tx and Ty are zero unless rotating about a point:
    //
    //   Tx = Px - cos(a) * Px + sin(a) * Py
    //   Ty = Py - sin(a) * Px - cos(a) * Py
    //
    //      [ cos(a) sin(a)]
    // A' = [-sin(a) cos(a)] * A
    //      [   Tx     Ty  ]
    case BLTransformOp.kRotate:
    case BLTransformOp.kRotatePt:
      {
        final data = opData as List<double>;
        final angle = data[0];
        final as = blSin(angle);
        final ac = blCos(angle);

        final t00 = as * a.m10 + ac * a.m00;
        final t01 = as * a.m11 + ac * a.m01;
        final t10 = ac * a.m10 - as * a.m00;
        final t11 = ac * a.m11 - as * a.m01;

        if (opType == BLTransformOp.kRotatePt) {
          final px = data[1];
          final py = data[2];

          final tx = px - ac * px + as * py;
          final ty = py - as * px - ac * py;

          final t20 = tx * a.m00 + ty * a.m10 + a.m20;
          final t21 = tx * a.m01 + ty * a.m11 + a.m21;

          a.m20 = t20;
          a.m21 = t21;
        }

        a.m00 = t00;
        a.m01 = t01;

        a.m10 = t10;
        a.m11 = t11;

        return BLResultCode.kSuccess;
      }

    // A' = B * A
    case BLTransformOp.kTransform:
      {
        final b = opData as BLMatrix2D;

        a.reset(
            b.m00 * a.m00 + b.m01 * a.m10,
            b.m00 * a.m01 + b.m01 * a.m11,
            b.m10 * a.m00 + b.m11 * a.m10,
            b.m10 * a.m01 + b.m11 * a.m11,
            b.m20 * a.m00 + b.m21 * a.m10 + a.m20,
            b.m20 * a.m01 + b.m21 * a.m11 + a.m21);

        return BLResultCode.kSuccess;
      }

    //          [1 0]
    // A' = A * [0 1]
    //          [X Y]
    case BLTransformOp.kPostTranslate:
      {
        final data = opData as List<double>;
        final x = data[0];
        final y = data[1];

        a.m20 += x;
        a.m21 += y;

        return BLResultCode.kSuccess;
      }

    //          [X 0]
    // A' = A * [0 Y]
    //          [0 0]
    case BLTransformOp.kPostScale:
      {
        final data = opData as List<double>;
        final x = data[0];
        final y = data[1];

        a.m00 *= x;
        a.m01 *= y;
        a.m10 *= x;
        a.m11 *= y;
        a.m20 *= x;
        a.m21 *= y;

        return BLResultCode.kSuccess;
      }

    //          [  1    tan(y)]
    // A' = A * [tan(x)   1   ]
    //          [  0      0   ]
    case BLTransformOp.kPostSkew:
      {
        final data = opData as List<double>;
        final x = data[0];
        final y = data[1];
        final xTan = blTan(x);
        final yTan = blTan(y);

        final t00 = a.m01 * xTan;
        final t10 = a.m11 * xTan;
        final t20 = a.m21 * xTan;

        a.m01 += a.m00 * yTan;
        a.m11 += a.m10 * yTan;
        a.m21 += a.m20 * yTan;

        a.m00 += t00;
        a.m10 += t10;
        a.m20 += t20;

        return BLResultCode.kSuccess;
      }

    //          [ cos(a) sin(a)]
    // A' = A * [-sin(a) cos(a)]
    //          [   x'     y'  ]
    case BLTransformOp.kPostRotate:
    case BLTransformOp.kPostRotatePt:
      {
        final data = opData as List<double>;
        final angle = data[0];
        final as = blSin(angle);
        final ac = blCos(angle);

        final t00 = a.m00 * ac - a.m01 * as;
        final t01 = a.m00 * as + a.m01 * ac;
        final t10 = a.m10 * ac - a.m11 * as;
        final t11 = a.m10 * as + a.m11 * ac;
        final t20 = a.m20 * ac - a.m21 * as;
        final t21 = a.m20 * as + a.m21 * ac;

        a.reset(t00, t01, t10, t11, t20, t21);
        if (opType != BLTransformOp.kPostRotatePt) {
          return BLResultCode.kSuccess;
        }

        final px = data[1];
        final py = data[2];

        a.m20 = t20 + px - ac * px + as * py;
        a.m21 = t21 + py - as * px - ac * py;

        return BLResultCode.kSuccess;
      }

    // A' = A * B
    case BLTransformOp.kPostTransform:
      {
        final b = opData as BLMatrix2D;

        a.reset(
            a.m00 * b.m00 + a.m01 * b.m10,
            a.m00 * b.m01 + a.m01 * b.m11,
            a.m10 * b.m00 + a.m11 * b.m10,
            a.m10 * b.m01 + a.m11 * b.m11,
            a.m20 * b.m00 + a.m21 * b.m10 + b.m20,
            a.m20 * b.m01 + a.m21 * b.m11 + b.m21);

        return BLResultCode.kSuccess;
      }

    default:
      return BLResultCode.kErrorInvalidValue;
  }
}

/// `bl_matrix2d_invert(dst, src)`.
BLResult blMatrix2DInvert(BLMatrix2D dst, BLMatrix2D src) {
  final d = src.m00 * src.m11 - src.m01 * src.m10;

  if (d == 0.0 || !d.isFinite) return BLResultCode.kErrorInvalidValue;

  var t00 = src.m11;
  var t01 = -src.m01;
  var t10 = -src.m10;
  var t11 = src.m00;

  t00 /= d;
  t01 /= d;
  t10 /= d;
  t11 /= d;

  final t20 = -(src.m20 * t00 + src.m21 * t10);
  final t21 = -(src.m20 * t01 + src.m21 * t11);

  dst.reset(t00, t01, t10, t11, t20, t21);
  return BLResultCode.kSuccess;
}

// bl::Transform - API - Map
// =========================

/// `bl_matrix2d_map_pointd_array(self, dst, src, count)` on vertex arrays:
/// [dst] and [src] hold `[x0, y0, x1, y1, ...]` and the indexes are point
/// (not double) indexes.
BLResult blMatrix2DMapPointDArray(BLMatrix2D self, Float64List dst,
    int dstIndex, Float64List src, int srcIndex, int count) {
  var transformType = BLTransformType.kAffine;

  if (count >= kBLMatrixTypeMinimumSize) transformType = self.type();

  return mapPointDArray(
      transformType, self, dst, dstIndex, src, srcIndex, count);
}

/// `bl_matrix2d_map_pointd_array()` on a list of [BLPoint]s.
BLResult blMatrix2DMapPointDArrayPoints(
    BLMatrix2D self, List<BLPoint> dst, List<BLPoint> src, int count) {
  final buf = Float64List(count * 2);
  for (var i = 0; i < count; i++) {
    buf[i * 2] = src[i].x;
    buf[i * 2 + 1] = src[i].y;
  }
  final result = blMatrix2DMapPointDArray(self, buf, 0, buf, 0, count);
  for (var i = 0; i < count; i++) {
    dst[i].reset(buf[i * 2], buf[i * 2 + 1]);
  }
  return result;
}

/// `map_pointd_array_funcs[transform_type](self, dst, src, count)`.
@pragma('vm:prefer-inline')
BLResult mapPointDArray(int transformType, BLMatrix2D self, Float64List dst,
    int dstIndex, Float64List src, int srcIndex, int count) {
  switch (transformType) {
    case BLTransformType.kIdentity:
      return mapPointDArrayIdentity(self, dst, dstIndex, src, srcIndex, count);
    case BLTransformType.kTranslate:
      return mapPointDArrayTranslate(self, dst, dstIndex, src, srcIndex, count);
    case BLTransformType.kScale:
      return mapPointDArrayScale(self, dst, dstIndex, src, srcIndex, count);
    case BLTransformType.kSwap:
      return mapPointDArraySwap(self, dst, dstIndex, src, srcIndex, count);
    default:
      return mapPointDArrayAffine(self, dst, dstIndex, src, srcIndex, count);
  }
}

/// `bl_matrix2d_map_pointd_array_identity()`.
BLResult mapPointDArrayIdentity(BLMatrix2D self, Float64List dst, int dstIndex,
    Float64List src, int srcIndex, int size) {
  if (identical(dst, src) && dstIndex == srcIndex) {
    return BLResultCode.kSuccess;
  }

  var d = dstIndex * 2;
  var s = srcIndex * 2;
  for (var i = 0; i < size; i++, d += 2, s += 2) {
    dst[d] = src[s];
    dst[d + 1] = src[s + 1];
  }

  return BLResultCode.kSuccess;
}

/// `bl_matrix2d_map_pointd_array_translate()`.
BLResult mapPointDArrayTranslate(BLMatrix2D self, Float64List dst, int dstIndex,
    Float64List src, int srcIndex, int size) {
  final m20 = self.m20;
  final m21 = self.m21;

  var d = dstIndex * 2;
  var s = srcIndex * 2;
  for (var i = 0; i < size; i++, d += 2, s += 2) {
    final x = src[s];
    final y = src[s + 1];
    dst[d] = x + m20;
    dst[d + 1] = y + m21;
  }

  return BLResultCode.kSuccess;
}

/// `bl_matrix2d_map_pointd_array_scale()`.
BLResult mapPointDArrayScale(BLMatrix2D self, Float64List dst, int dstIndex,
    Float64List src, int srcIndex, int size) {
  final m00 = self.m00;
  final m11 = self.m11;
  final m20 = self.m20;
  final m21 = self.m21;

  var d = dstIndex * 2;
  var s = srcIndex * 2;
  for (var i = 0; i < size; i++, d += 2, s += 2) {
    final x = src[s];
    final y = src[s + 1];
    dst[d] = x * m00 + m20;
    dst[d + 1] = y * m11 + m21;
  }

  return BLResultCode.kSuccess;
}

/// `bl_matrix2d_map_pointd_array_swap()`.
BLResult mapPointDArraySwap(BLMatrix2D self, Float64List dst, int dstIndex,
    Float64List src, int srcIndex, int size) {
  final m10 = self.m10;
  final m01 = self.m01;
  final m20 = self.m20;
  final m21 = self.m21;

  var d = dstIndex * 2;
  var s = srcIndex * 2;
  for (var i = 0; i < size; i++, d += 2, s += 2) {
    final x = src[s];
    final y = src[s + 1];
    dst[d] = y * m10 + m20;
    dst[d + 1] = x * m01 + m21;
  }

  return BLResultCode.kSuccess;
}

/// `bl_matrix2d_map_pointd_array_affine()`.
BLResult mapPointDArrayAffine(BLMatrix2D self, Float64List dst, int dstIndex,
    Float64List src, int srcIndex, int size) {
  final m00 = self.m00;
  final m01 = self.m01;
  final m10 = self.m10;
  final m11 = self.m11;
  final m20 = self.m20;
  final m21 = self.m21;

  var d = dstIndex * 2;
  var s = srcIndex * 2;
  for (var i = 0; i < size; i++, d += 2, s += 2) {
    final x = src[s];
    final y = src[s + 1];
    dst[d] = x * m00 + y * m10 + m20;
    dst[d + 1] = x * m01 + y * m11 + m21;
  }

  return BLResultCode.kSuccess;
}

// bl::TransformInternal (matrix_p.h)
// ==================================

/// `TransformInternal::identity_transform`.
final BLMatrix2D identityTransform = BLMatrix2D(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);

/// `TransformInternal::map_box(transform, src)`.
BLBox mapBox(BLMatrix2D transform, BLBox src) {
  final x0a = src.x0 * transform.m00;
  final y0a = src.y0 * transform.m10;
  final x1a = src.x1 * transform.m00;
  final y1a = src.y1 * transform.m10;

  final x0b = src.x0 * transform.m01;
  final y0b = src.y0 * transform.m11;
  final x1b = src.x1 * transform.m01;
  final y1b = src.y1 * transform.m11;

  return BLBox(
      blMin(x0a, x1a) + blMin(y0a, y1a) + transform.m20,
      blMin(x0b, x1b) + blMin(y0b, y1b) + transform.m21,
      blMax(x0a, x1a) + blMax(y0a, y1a) + transform.m20,
      blMax(x0b, x1b) + blMax(y0b, y1b) + transform.m21);
}

/// `TransformInternal::map_box_scaled_swapped(transform, src)`.
BLBox mapBoxScaledSwapped(BLMatrix2D transform, BLBox src) {
  final x0 = src.x0 * transform.m00 + src.y0 * transform.m10 + transform.m20;
  final y0 = src.x0 * transform.m01 + src.y0 * transform.m11 + transform.m21;
  final x1 = src.x1 * transform.m00 + src.y1 * transform.m10 + transform.m20;
  final y1 = src.x1 * transform.m01 + src.y1 * transform.m11 + transform.m21;

  return BLBox(blMin(x0, x1), blMin(y0, y1), blMax(x0, x1), blMax(y0, y1));
}

/// [mapBoxScaledSwapped] into [dst] (the port's addition: no allocation);
/// returns [dst].
BLBox mapBoxScaledSwappedTo(BLBox dst, BLMatrix2D transform, BLBox src) {
  final x0 = src.x0 * transform.m00 + src.y0 * transform.m10 + transform.m20;
  final y0 = src.x0 * transform.m01 + src.y0 * transform.m11 + transform.m21;
  final x1 = src.x1 * transform.m00 + src.y1 * transform.m10 + transform.m20;
  final y1 = src.x1 * transform.m01 + src.y1 * transform.m11 + transform.m21;

  dst.reset(blMin(x0, x1), blMin(y0, y1), blMax(x0, x1), blMax(y0, y1));
  return dst;
}

/// `TransformInternal::multiply(dst, a, b)`: `dst = a * b` ([dst] may be
/// [a] or [b]).
void multiply(BLMatrix2D dst, BLMatrix2D a, BLMatrix2D b) {
  dst.reset(
      a.m00 * b.m00 + a.m01 * b.m10,
      a.m00 * b.m01 + a.m01 * b.m11,
      a.m10 * b.m00 + a.m11 * b.m10,
      a.m10 * b.m01 + a.m11 * b.m11,
      a.m20 * b.m00 + a.m21 * b.m10 + b.m20,
      a.m20 * b.m01 + a.m21 * b.m11 + b.m21);
}
