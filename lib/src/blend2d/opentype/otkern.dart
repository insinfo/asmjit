// Port of blend2d/opentype/otkern_p.h and otkern.cpp (legacy 'kern' table).
// STUB: to be ported.

import '../core/result.dart';
import 'otdefs.dart';
import 'otface.dart';

/// `KernCollection`.
final class KernCollection {
  /// `groups` (KernGroup records, see otkern_p.h).
  final List<Object> groups = <Object>[];

  bool get isEmpty => groups.isEmpty;

  void reset() => groups.clear();
}

/// `KernData`.
final class KernData {
  static const int kHeaderWindows = 0;
  static const int kHeaderMac = 1;

  final RawTable table = RawTable();
  int headerType = 0;
  int headerSize = 0;
  final List<KernCollection> collection = <KernCollection>[
    KernCollection(),
    KernCollection()
  ];

  void reset() {
    table.reset();
    headerType = 0;
    headerSize = 0;
    collection[0].reset();
    collection[1].reset();
  }
}

/// `KernImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) =>
    BLResultCode.kSuccess;
