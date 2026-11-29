// Port of blend2d/opentype/otface_p.h and otface.cpp (OTFaceImpl and its
// creation).

import '../core/fontdata.dart';
import '../core/api.dart';
import '../core/fontdefs.dart';
import '../core/fontface.dart';
import '../core/object.dart';
import '../core/result.dart';
import 'otcff.dart' as otcff;
import 'otcmap.dart' as otcmap;
import 'otcore.dart' as otcore;
import 'otglyf.dart' as otglyf;
import 'otkern.dart' as otkern;
import 'otlayout.dart' as otlayout;
import 'otmetrics.dart' as otmetrics;
import 'otname.dart' as otname;

/// `OTFaceFlags`.
abstract final class OTFaceFlags {
  static const int kLocaOffset16 = 0x00000002;
  static const int kLocaOffset32 = 0x00000004;
  static const int kLegacyKernAvailable = 0x00000010;
  static const int kGlyphClassDef = 0x00000100;
  static const int kAttachList = 0x00000200;
  static const int kLitCaretList = 0x00000400;
  static const int kMarkAttachClassDef = 0x00000800;
  static const int kMarkGlyphSetsDef = 0x00001000;
  static const int kItemVarStore = 0x00002000;
  static const int kGSubScriptList = 0x00010000;
  static const int kGSubFeatureList = 0x00020000;
  static const int kGSubLookupList = 0x00040000;
  static const int kGSubFVar = 0x00080000;
  static const int kGPosScriptList = 0x00100000;
  static const int kGPosFeatureList = 0x00200000;
  static const int kGPosLookupList = 0x00400000;
  static const int kGPosFVar = 0x00800000;
  static const int kGPosKernAvailable = 0x01000000;
}

/// `OTFaceImpl` - OpenType & TrueType font face.
final class OTFaceImpl extends BLFontFacePrivateImpl {
  /// OpenType flags, see [OTFaceFlags].
  int otFlags = 0;

  /// Character mapping format.
  int cmapFormat = 0;

  /// Character to glyph mapping data.
  final otcmap.CMapData cmap = otcmap.CMapData();

  /// Metrics data.
  final otmetrics.MetricsData metrics = otmetrics.MetricsData();

  /// Legacy kerning data - 'kern' table and related data.
  final otkern.KernData kern = otkern.KernData();

  /// OpenType layout data - 'GDEF', 'GSUB', and 'GPOS' tables.
  final otlayout.LayoutData layout = otlayout.LayoutData();

  /// OpenType font data [Compact Font Format] [CFF or CFF2] (upstream: a
  /// union with [glyf]).
  final otcff.CFFData cff = otcff.CFFData();

  /// TrueType font data [glyf/loca].
  final otglyf.GlyfData glyf = otglyf.GlyfData();

  /// Array of LSubR indexes used by CID fonts (CFF/CFF2).
  List<otcff.IndexData> cffFDSubrIndexes = <otcff.IndexData>[];

  OTFaceImpl(super.virt, super.funcs);

  int get locaOffsetSize =>
      otFlags & (OTFaceFlags.kLocaOffset16 | OTFaceFlags.kLocaOffset32);
}

/// `OTFaceTables` - tables used during the initialization of [OTFaceImpl].
final class OTFaceTables {
  static const int kTableCount = 19;

  static final List<int> _tags = <int>[
    0x68656164, // 'head'
    0x6D617870, // 'maxp'
    0x4F532F32, // 'OS/2'
    0x706F7374, // 'post'
    0x6E616D65, // 'name'
    0x636D6170, // 'cmap'
    0x68686561, // 'hhea'
    0x686D7478, // 'hmtx'
    0x76686561, // 'vhea'
    0x766D7478, // 'vmtx'
    0x6B65726E, // 'kern'
    0x42415345, // 'BASE'
    0x47444546, // 'GDEF'
    0x47504F53, // 'GPOS'
    0x47535542, // 'GSUB'
    0x676C7966, // 'glyf'
    0x6C6F6361, // 'loca'
    0x43464620, // 'CFF '
    0x43464632, // 'CFF2'
  ];

  final List<BLFontTable> tables =
      List<BLFontTable>.generate(kTableCount, (_) => BLFontTable());

  BLFontTable get head => tables[0];
  BLFontTable get maxp => tables[1];
  BLFontTable get os2 => tables[2];
  BLFontTable get post => tables[3];
  BLFontTable get name => tables[4];
  BLFontTable get cmap => tables[5];
  BLFontTable get hhea => tables[6];
  BLFontTable get hmtx => tables[7];
  BLFontTable get vhea => tables[8];
  BLFontTable get vmtx => tables[9];
  BLFontTable get kern => tables[10];
  BLFontTable get base => tables[11];
  BLFontTable get gdef => tables[12];
  BLFontTable get gpos => tables[13];
  BLFontTable get gsub => tables[14];
  BLFontTable get glyf => tables[15];
  BLFontTable get loca => tables[16];
  BLFontTable get cff => tables[17];
  BLFontTable get cff2 => tables[18];

  void init(OTFaceImpl otFaceImpl, BLFontData fontData) {
    fontData.getTables(
        otFaceImpl.faceInfo.faceIndex, tables, _tags, kTableCount);
  }
}

// bl::OpenType - OTFaceImpl - Init & Destroy
// ==========================================

BLResult _initOpenTypeFace(OTFaceImpl otFaceImpl, BLFontData fontData) {
  final OTFaceTables tables = OTFaceTables();
  tables.init(otFaceImpl, fontData);

  BLResult r = otcore.init(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;
  r = otname.init(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;
  r = otcmap.init(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;

  // Glyph outlines require either 'CFF2', 'CFF ', or 'glyf/loca' tables.
  // Based on these tables we can initialize `outline_type` and select either
  // CFF or GLYF implementation.
  if (tables.cff.isNotEmpty || tables.cff2.isNotEmpty) {
    final int cffVersion = tables.cff2.isNotEmpty
        ? otcff.CFFData.kVersion2
        : otcff.CFFData.kVersion1;
    r = otcff.init(otFaceImpl, tables, cffVersion);
    if (r != BLResultCode.kSuccess) return r;
  } else if (tables.glyf.isNotEmpty && tables.loca.isNotEmpty) {
    r = otglyf.init(otFaceImpl, tables);
    if (r != BLResultCode.kSuccess) return r;
  } else {
    // The font has no outlines that we can use.
    return blMakeError(BLResultCode.kErrorFontMissingImportantTable);
  }

  r = otmetrics.init(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;
  r = otlayout.init(otFaceImpl, tables);
  if (r != BLResultCode.kSuccess) return r;

  // Only setup legacy kerning if 'kern' feature is not provided by 'GPOS'
  // table.
  if ((otFaceImpl.otFlags & OTFaceFlags.kGPosKernAvailable) == 0) {
    r = otkern.init(otFaceImpl, tables);
    if (r != BLResultCode.kSuccess) return r;
  }

  r = otFaceImpl.scriptTagSet.finalize();
  if (r != BLResultCode.kSuccess) return r;
  r = otFaceImpl.featureTagSet.finalize();
  if (r != BLResultCode.kSuccess) return r;
  r = otFaceImpl.variationTagSet.finalize();
  if (r != BLResultCode.kSuccess) return r;

  return BLResultCode.kSuccess;
}

BLResult _destroyOpenTypeFace(BLObjectImpl impl) {
  final OTFaceImpl otFaceImpl = impl as OTFaceImpl;
  otFaceImpl.kern.reset();
  otFaceImpl.layout.reset();
  otFaceImpl.cffFDSubrIndexes = <otcff.IndexData>[];
  otFaceImpl.dtor();
  return blObjectFreeImpl(otFaceImpl);
}

/// `bl_ot_face_virt`.
const BLObjectVirt _otFaceVirt = BLObjectVirt(destroy: _destroyOpenTypeFace);

/// `create_open_type_face()`.
BLResult createOpenTypeFace(
    BLObjectCore self, BLFontData fontData, int faceIndex) {
  final int info = BLObjectInfo.packTypeWithMarker(BLObjectType.kFontFace);
  final OTFaceImpl otFaceImpl = OTFaceImpl(_otFaceVirt, blNullFontFaceFuncs);
  final BLResult ar = blObjectAllocImpl(self, info, otFaceImpl);
  if (ar != BLResultCode.kSuccess) return ar;

  otFaceImpl.faceInfo.faceType = BLFontFaceType.kOpenType;
  otFaceImpl.faceInfo.faceIndex = faceIndex;
  otFaceImpl.data.assign(fontData);
  otFaceImpl.cmapFormat = 0xFF;

  final BLResult result = _initOpenTypeFace(otFaceImpl, fontData);
  if (result != BLResultCode.kSuccess) {
    _destroyOpenTypeFace(otFaceImpl);
    return result;
  }

  return BLResultCode.kSuccess;
}

/// `bl_open_type_rt_init()` (the virtual table is a constant in Dart).
void blOpenTypeRtInit(Object? rt) {}
