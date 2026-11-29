// Port of asmjit/core/rareg_p.h: `RAWorkReg`.

import 'builder.dart';
import 'compiler.dart' show VirtReg;
import 'radefs.dart';
import 'rastack.dart';
import 'reg_type.dart';
import 'type.dart';

/// `RAWorkRegFlags`.
abstract final class RAWorkRegFlags {
  static const int kNone = 0;
  static const int kAllocated = 0x00000001;
  static const int kMultiBlockUse = 0x00000008;
  static const int kStackUsed = 0x00000010;
  static const int kStackPreferred = 0x00000020;
  static const int kStackArgToStack = 0x00000040;
  static const int kLeadConsecutive = 0x00001000;
  static const int kProcessedConsecutive = 0x00002000;
  static const int kSingleBlockVisitedFlag = 0x40000000;
  static const int kSingleBlockLiveFlag = 0x80000000;
}

/// A growable bit set (`ArenaBitSet`).
class RABitSet {
  final List<bool> _bits = [];

  int get size => _bits.length;
  bool get isEmpty => !_bits.contains(true);

  void resize(int n) {
    while (_bits.length < n) {
      _bits.add(false);
    }
  }

  bool bitAt(int i) => i < _bits.length && _bits[i];
  void setBit(int i, bool v) => _bits[i] = v;

  /// Indexes of the set bits, in increasing order (`BitVectorIterator`).
  Iterable<int> get setBits sync* {
    for (var i = 0; i < _bits.length; i++) {
      if (_bits[i]) yield i;
    }
  }
}

/// `RAWorkReg`: a virtual register used by the function being allocated.
class RAWorkReg {
  static const int kNoArgIndex = 0xFF;

  RAWorkId _workId;
  final int virtId;
  final VirtReg virtReg;
  RATiedReg? tiedReg;
  RAStackSlot? stackSlot;

  /// The register type of the virtual register (`signature().reg_type()`).
  final RegType type;

  /// The register group (`signature().reg_group()`).
  final RegGroup group;

  int flags = RAWorkRegFlags.kNone;
  RABlockId singleBasicBlockId = kBadBlockId;
  int useIdMask = 0;
  int preferredMask = 0xFFFFFFFF;
  int consecutiveMask = 0xFFFFFFFF;
  int clobberSurvivalMask = 0;
  int allocatedMask = 0;
  int regByteMask = 0;
  int argIndex = kNoArgIndex;
  int argValueIndex = 0;
  int homeRegId = kRegIdBad;
  int hintRegId;
  final RALiveSpans liveSpans = RALiveSpans();
  final RALiveStats liveStats = RALiveStats();
  final List<BaseNode> refs = [];
  final List<BaseNode> writes = [];
  final RABitSet immediateConsecutives = RABitSet();

  RAWorkReg(this.virtReg, this.type, this.group, RAWorkId workId)
      : _workId = workId,
        virtId = virtReg.id,
        hintRegId = virtReg.homeIdHint & 0xFF;

  RAWorkId get workId {
    assert(_workId != kBadWorkId);
    return _workId;
  }

  set workId(RAWorkId id) => _workId = id;

  TypeId get typeId => virtReg.typeId;

  bool hasFlag(int flag) => (flags & flag) != 0;
  void addFlags(int f) => flags |= f;
  void xorFlags(int f) => flags ^= f;
  void clearFlags(int f) => flags &= ~f;

  bool get isAllocated => hasFlag(RAWorkRegFlags.kAllocated);
  void markAllocated() => addFlags(RAWorkRegFlags.kAllocated);

  bool get isWithinSingleBasicBlock => !hasFlag(RAWorkRegFlags.kMultiBlockUse);

  bool get isLeadConsecutive => hasFlag(RAWorkRegFlags.kLeadConsecutive);
  void markLeadConsecutive() => addFlags(RAWorkRegFlags.kLeadConsecutive);

  bool get isProcessedConsecutive =>
      hasFlag(RAWorkRegFlags.kProcessedConsecutive);
  void markProcessedConsecutive() =>
      addFlags(RAWorkRegFlags.kProcessedConsecutive);

  bool get isStackUsed => hasFlag(RAWorkRegFlags.kStackUsed);
  void markStackUsed() => addFlags(RAWorkRegFlags.kStackUsed);

  bool get isStackPreferred => hasFlag(RAWorkRegFlags.kStackPreferred);
  void markStackPreferred() => addFlags(RAWorkRegFlags.kStackPreferred);

  bool get hasTiedReg => tiedReg != null;
  void resetTiedReg() => tiedReg = null;

  bool get hasStackSlot => stackSlot != null;

  bool get hasArgIndex => argIndex != kNoArgIndex;

  void setArgIndex(int argIndex, int valueIndex) {
    this.argIndex = argIndex & 0xFF;
    argValueIndex = valueIndex & 0xFF;
  }

  bool get hasHomeRegId => homeRegId != kRegIdBad;
  void setHomeRegId(int physId) => homeRegId = physId & 0xFF;

  bool get hasHintRegId => hintRegId != kRegIdBad;
  void setHintRegId(int physId) => hintRegId = physId & 0xFF;

  bool get hasUseIdMask => useIdMask != 0;
  bool get hasMultipleUseIds => (useIdMask & (useIdMask - 1)) != 0;
  void addUseIdMask(int mask) => useIdMask |= mask;

  bool get hasPreferredMask => preferredMask != 0xFFFFFFFF;
  void restrictPreferredMask(int mask) => preferredMask &= mask;

  bool get hasConsecutiveMask => consecutiveMask != 0xFFFFFFFF;
  void restrictConsecutiveMask(int mask) => consecutiveMask &= mask;

  void addClobberSurvivalMask(int mask) => clobberSurvivalMask |= mask;
  void addAllocatedMask(int mask) => allocatedMask |= mask;

  bool get hasImmediateConsecutives => !immediateConsecutives.isEmpty;

  void addImmediateConsecutive(RAWorkId workId) {
    if (immediateConsecutives.size <= workId) {
      immediateConsecutives.resize(workId + 1);
    }
    immediateConsecutives.setBit(workId, true);
  }
}
