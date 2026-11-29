// Port of blend2d/opentype/otglyf_p.h and otglyf.cpp (TrueType 'glyf' and
// 'loca' tables). STUB: to be ported.

import '../core/result.dart';
import 'otdefs.dart';
import 'otface.dart';

/// `GlyfData`.
final class GlyfData {
  /// Content of 'glyf' table.
  final RawTable glyfTable = RawTable();

  /// Content of 'loca' table.
  final RawTable locaTable = RawTable();
}

/// `GlyfImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) =>
    BLResultCode.kSuccess;
