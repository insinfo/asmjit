// Port of blend2d/opentype/otcff_p.h and otcff.cpp (CFF / CFF2 outlines).
// STUB: to be ported.

import '../core/result.dart';
import 'otdefs.dart';
import 'otface.dart';

/// `CFFData::IndexData`.
final class IndexData {
  final DataRange dataRange = DataRange();
  int entryCount = 0;
  int headerSize = 0;
  int offsetSize = 0;
  int bias = 0;

  void reset(DataRange dataRange, int headerSize, int offsetSize,
      int entryCount, int bias) {
    this.dataRange.assign(dataRange);
    this.entryCount = entryCount;
    this.headerSize = headerSize & 0xFF;
    this.offsetSize = offsetSize & 0xFF;
    this.bias = bias & 0xFFFF;
  }

  void assign(IndexData other) {
    dataRange.assign(other.dataRange);
    entryCount = other.entryCount;
    headerSize = other.headerSize;
    offsetSize = other.offsetSize;
    bias = other.bias;
  }

  /// Returns the offset to the offsets data (array of offsets).
  int get offsetsOffset => headerSize;

  /// Returns the size of offset data (array of offsets) in bytes.
  int get offsetsSize => (entryCount + 1) * offsetSize;

  /// Returns the offset to the payload data.
  int get payloadOffset => offsetsOffset + offsetsSize;

  /// Returns the payload size in bytes.
  int get payloadSize => dataRange.size - payloadOffset;
}

/// `CFFData`.
final class CFFData {
  static const int kVersion1 = 0;
  static const int kVersion2 = 1;

  static const int kIndexGSubR = 0;
  static const int kIndexLSubR = 1;
  static const int kIndexCharString = 2;
  static const int kIndexCount = 3;

  /// Content of 'CFF ' or 'CFF2' table.
  final RawTable table = RawTable();

  /// GSubR, LSubR, and CharString indexes.
  final List<IndexData> index =
      List<IndexData>.generate(kIndexCount, (_) => IndexData());

  /// Associates an FD (font dict) with a glyph by specifying an FD index for
  /// that glyph.
  int fdSelectOffset = 0;

  /// Format of FDSelect data (0 or 3).
  int fdSelectFormat = 0;
}

/// `CFFImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables, int cffVersion) =>
    BLResultCode.kSuccess;
