// Port of blend2d/geometry/tolerance_p.h.

/// `bl::Geometry::Tolerance`.
final class Tolerance {
  /// Tolerance parameter.
  final double tolerance;

  /// Tolerance used to simplify conic curves.
  final double toleranceMul4;

  /// Tolerance used to simplify cubic curves.
  final double toleranceMul54;

  const Tolerance(this.tolerance, this.toleranceMul4, this.toleranceMul54);
}

/// `make_tolerance(tolerance)`.
Tolerance makeTolerance(double tolerance) {
  final mul4 = tolerance * 4.0;
  final mul54 = tolerance * 54.0;
  return Tolerance(tolerance, mul4, mul54);
}
