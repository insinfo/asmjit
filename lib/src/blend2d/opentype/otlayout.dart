// Port of blend2d/opentype/otlayout_p.h and otlayout.cpp (GDEF, GSUB and
// GPOS). STUB: to be ported.

import '../core/bitarray.dart';
import '../core/fontfeaturesettings.dart';
import '../core/result.dart';
import 'otdefs.dart';
import 'otface.dart';

/// `LayoutData::GSubGPos`.
final class GSubGPos {
  int scriptListOffset = 0;
  int featureListOffset = 0;
  int lookupListOffset = 0;
  int featureCount = 0;
  int lookupCount = 0;
  int lookupStatusDataSize = 0;
  int lookupStatusDataOffset = 0;
}

/// `LayoutData`.
final class LayoutData {
  final List<RawTable> tables = <RawTable>[RawTable(), RawTable(), RawTable()];
  final List<GSubGPos> kinds = <GSubGPos>[GSubGPos(), GSubGPos()];

  GSubGPos get gsub => kinds[0];
  GSubGPos get gpos => kinds[1];

  void reset() {}
}

/// `LayoutImpl::calculate_gsub_plan()`.
BLResult calculateGSubPlan(OTFaceImpl otFaceImpl,
        BLFontFeatureSettings settings, BLBitArray plan) =>
    BLResultCode.kSuccess;

/// `LayoutImpl::calculate_gpos_plan()`.
BLResult calculateGPosPlan(OTFaceImpl otFaceImpl,
        BLFontFeatureSettings settings, BLBitArray plan) =>
    BLResultCode.kSuccess;

/// `LayoutImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) =>
    BLResultCode.kSuccess;
