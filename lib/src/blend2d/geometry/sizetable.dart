// Port of blend2d/geometry/sizetable_p.h and sizetable.cpp: the size in
// bytes of the C struct of each simple geometry type (what upstream's
// rendering context copies into a render job).
import 'dart:typed_data';

import '../core/geometry.dart';

/// `is_simple_geometry_type(geometry_type)`.
bool isSimpleGeometryType(int geometryType) =>
    geometryType <= BLGeometryType.kSimpleLast;

/// `geometry_type_size_table`: `sizeof()` of the C struct of each simple
/// geometry type (0 for `BL_GEOMETRY_TYPE_NONE`).
final Uint8List geometryTypeSizeTable = Uint8List.fromList(const [
  0, // NONE
  16, // BOXI       - sizeof(BLBoxI)
  32, // BOXD       - sizeof(BLBox)
  16, // RECTI      - sizeof(BLRectI)
  32, // RECTD      - sizeof(BLRect)
  24, // CIRCLE     - sizeof(BLCircle)
  32, // ELLIPSE    - sizeof(BLEllipse)
  48, // ROUND_RECT - sizeof(BLRoundRect)
  48, // ARC        - sizeof(BLArc)
  48, // CHORD      - sizeof(BLArc)
  48, // PIE        - sizeof(BLArc)
  32, // LINE       - sizeof(BLLine)
  48, // TRIANGLE   - sizeof(BLTriangle)
]);
