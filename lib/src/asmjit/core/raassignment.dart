// Port of asmjit/core/raassignment_p.h: `RAAssignment` and
// `RASharedAssignment`.

import 'dart:typed_data';

import 'operand.dart';
import 'radefs.dart';
import 'rareg.dart';

/// Bytes of `Reg::kIdBad` (0xFF) copied by [_fillPhysNone].
Uint8List _physNoneBytes = Uint8List(0);

/// `memset(physIds, 0xFF, count)`: typed-data `setRange` from a buffer of
/// 0xFF bytes is a memory copy, while a loop stores byte by byte (the work
/// to physical map is reset at every block switch and has one byte per
/// work register).
void _fillPhysNone(Uint8List physIds, int count) {
  if (_physNoneBytes.length < count) {
    _physNoneBytes = Uint8List(count + (count >> 1))
      ..fillRange(0, count + (count >> 1), 0xFF);
  }
  physIds.setRange(0, count, _physNoneBytes);
}

/// `RAAssignment::Layout`.
class RAAssignmentLayout {
  final RARegIndex physIndex = RARegIndex();
  final RARegCount physCount = RARegCount();
  int physTotal = 0;
  int workCount = 0;
  List<RAWorkReg>? workRegs;

  void reset() {
    physIndex.reset();
    physCount.reset();
    physTotal = 0;
    workCount = 0;
    workRegs = null;
  }
}

/// `RAAssignment::PhysToWorkMap`.
class PhysToWorkMap {
  final RARegMask assigned = RARegMask();
  final RARegMask dirty = RARegMask();
  final Uint32List workIds;

  PhysToWorkMap(int count) : workIds = Uint32List(count);

  /// `clone_phys_to_work_map()`.
  PhysToWorkMap.clone(PhysToWorkMap other)
      : workIds = Uint32List.fromList(other.workIds) {
    assigned.init(other.assigned);
    dirty.init(other.dirty);
  }

  void reset(int count) {
    assigned.reset();
    dirty.reset();
    for (var i = 0; i < count; i++) {
      workIds[i] = kBadWorkId;
    }
  }

  void copyFrom(PhysToWorkMap other) {
    assigned.init(other.assigned);
    dirty.init(other.dirty);
    workIds.setAll(0, other.workIds);
  }

  void unassign(RegGroup group, int physId, int indexInWorkIds) {
    assigned.clear(group, 1 << physId);
    dirty.clear(group, 1 << physId);
    workIds[indexInWorkIds] = kBadWorkId;
  }
}

/// `RAAssignment::WorkToPhysMap`.
class WorkToPhysMap {
  final Uint8List physIds;

  WorkToPhysMap(int count) : physIds = Uint8List(count);

  void reset(int count) => _fillPhysNone(physIds, count);

  void copyFrom(WorkToPhysMap other) => physIds.setAll(0, other.physIds);
}

/// `RAAssignment`: assignment of work registers to physical registers.
class RAAssignment {
  static const int kPhysNone = 0xFF;

  static const bool kClean = false;
  static const bool kDirty = true;

  final RAAssignmentLayout layout = RAAssignmentLayout();
  WorkToPhysMap? _workToPhysMap;
  PhysToWorkMap? _physToWorkMap;

  /// Index of the first physical register of each group in
  /// `PhysToWorkMap.workIds` (`_phys_to_work_ids[group]`).
  final List<int> _physToWorkBase = List<int>.filled(kNumVirtGroups, 0);

  RAAssignment() {
    layout.reset();
    resetMaps();
  }

  void initLayout(RARegCount physCount, List<RAWorkReg> workRegs) {
    // Layout must be initialized before data.
    assert(_physToWorkMap == null);
    assert(_workToPhysMap == null);

    layout.physIndex.buildIndexes(physCount);
    layout.physCount.copyFrom(physCount);
    layout.physTotal = layout.physIndex.getMaxVirt() +
        layout.physCount.get(RegGroup.values[kMaxVirtGroup]);
    layout.workCount = workRegs.length;
    layout.workRegs = workRegs;
  }

  void initMaps(PhysToWorkMap physToWorkMap, WorkToPhysMap workToPhysMap) {
    _physToWorkMap = physToWorkMap;
    _workToPhysMap = workToPhysMap;
    for (final group in raVirtGroups) {
      _physToWorkBase[group.index] = layout.physIndex.get(group);
    }
  }

  void resetMaps() {
    _physToWorkMap = null;
    _workToPhysMap = null;
    _physToWorkBase.fillRange(0, kNumVirtGroups, 0);
  }

  PhysToWorkMap get physToWorkMap => _physToWorkMap!;
  WorkToPhysMap get workToPhysMap => _workToPhysMap!;

  RARegMask get assignedMask => _physToWorkMap!.assigned;
  RARegMask get dirtyMask => _physToWorkMap!.dirty;

  int assigned(RegGroup group) => _physToWorkMap!.assigned[group];
  int dirty(RegGroup group) => _physToWorkMap!.dirty[group];

  int workToPhysId(RegGroup group, RAWorkId workId) {
    assert(workId != kBadWorkId);
    assert(workId < layout.workCount);
    return _workToPhysMap!.physIds[workId];
  }

  RAWorkId physToWorkId(RegGroup group, int physId) =>
      _physToWorkMap!.workIds[_physToWorkBase[group.index] + physId];

  void _setPhysToWorkId(RegGroup group, int physId, RAWorkId workId) =>
      _physToWorkMap!.workIds[_physToWorkBase[group.index] + physId] = workId;

  bool isPhysAssigned(RegGroup group, int physId) =>
      (_physToWorkMap!.assigned[group] >> physId) & 1 != 0;

  bool isPhysDirty(RegGroup group, int physId) =>
      (_physToWorkMap!.dirty[group] >> physId) & 1 != 0;

  void assign(RegGroup group, RAWorkId workId, int physId, bool dirty) {
    assert(workToPhysId(group, workId) == kPhysNone);
    assert(physToWorkId(group, physId) == kBadWorkId);
    assert(!isPhysAssigned(group, physId));
    assert(!isPhysDirty(group, physId));

    _workToPhysMap!.physIds[workId] = physId;
    _setPhysToWorkId(group, physId, workId);

    final regMask = 1 << physId;
    final map = _physToWorkMap!;
    map.assigned[group] = map.assigned[group] | regMask;
    if (dirty) map.dirty[group] = map.dirty[group] | regMask;
  }

  void reassign(RegGroup group, RAWorkId workId, int dstPhysId, int srcPhysId) {
    assert(dstPhysId != srcPhysId);
    assert(workToPhysId(group, workId) == srcPhysId);
    assert(physToWorkId(group, srcPhysId) == workId);
    assert(isPhysAssigned(group, srcPhysId));
    assert(!isPhysAssigned(group, dstPhysId));

    _workToPhysMap!.physIds[workId] = dstPhysId;
    _setPhysToWorkId(group, srcPhysId, kBadWorkId);
    _setPhysToWorkId(group, dstPhysId, workId);

    final srcMask = 1 << srcPhysId;
    final dstMask = 1 << dstPhysId;

    final map = _physToWorkMap!;
    final dirty = (map.dirty[group] & srcMask) != 0;
    final regMask = dstMask | srcMask;

    map.assigned[group] = map.assigned[group] ^ regMask;
    if (dirty) map.dirty[group] = map.dirty[group] ^ regMask;
  }

  void swap(RegGroup group, RAWorkId aWorkId, int aPhysId, RAWorkId bWorkId,
      int bPhysId) {
    assert(aPhysId != bPhysId);
    assert(workToPhysId(group, aWorkId) == aPhysId);
    assert(workToPhysId(group, bWorkId) == bPhysId);

    _workToPhysMap!.physIds[aWorkId] = bPhysId;
    _workToPhysMap!.physIds[bWorkId] = aPhysId;

    _setPhysToWorkId(group, aPhysId, bWorkId);
    _setPhysToWorkId(group, bPhysId, aWorkId);

    final aMask = 1 << aPhysId;
    final bMask = 1 << bPhysId;

    final map = _physToWorkMap!;
    final flip =
        ((map.dirty[group] & aMask) != 0) ^ ((map.dirty[group] & bMask) != 0);
    if (flip) map.dirty[group] = map.dirty[group] ^ (aMask | bMask);
  }

  void unassign(RegGroup group, RAWorkId workId, int physId) {
    assert(workToPhysId(group, workId) == physId);
    assert(physToWorkId(group, physId) == workId);
    assert(isPhysAssigned(group, physId));

    _workToPhysMap!.physIds[workId] = kPhysNone;
    _setPhysToWorkId(group, physId, kBadWorkId);

    final regMask = 1 << physId;
    final map = _physToWorkMap!;
    map.assigned[group] = map.assigned[group] & ~regMask;
    map.dirty[group] = map.dirty[group] & ~regMask;
  }

  void makeClean(RegGroup group, RAWorkId workId, int physId) {
    final map = _physToWorkMap!;
    map.dirty[group] = map.dirty[group] & ~(1 << physId);
  }

  void makeDirty(RegGroup group, RAWorkId workId, int physId) {
    final map = _physToWorkMap!;
    map.dirty[group] = map.dirty[group] | (1 << physId);
  }

  /// `swap(RAAssignment&)`: exchanges the maps.
  void swapWith(RAAssignment other) {
    final w = _workToPhysMap;
    _workToPhysMap = other._workToPhysMap;
    other._workToPhysMap = w;

    final p = _physToWorkMap;
    _physToWorkMap = other._physToWorkMap;
    other._physToWorkMap = p;

    for (var i = 0; i < kNumVirtGroups; i++) {
      final t = _physToWorkBase[i];
      _physToWorkBase[i] = other._physToWorkBase[i];
      other._physToWorkBase[i] = t;
    }
  }

  void assignWorkIdsFromPhysIds() {
    final w2p = _workToPhysMap!;
    _fillPhysNone(w2p.physIds, layout.workCount);
    final map = _physToWorkMap!;
    for (final group in raVirtGroups) {
      final physBaseIndex = layout.physIndex.get(group);
      var bits = map.assigned[group];
      while (bits != 0) {
        final physId = _ctz(bits);
        bits &= bits - 1;
        final workId = map.workIds[physBaseIndex + physId];
        assert(workId != kBadWorkId);
        w2p.physIds[workId] = physId;
      }
    }
  }

  /// `copy_from(const PhysToWorkMap*)`.
  void copyFromPhysToWork(PhysToWorkMap physToWorkMap) {
    _physToWorkMap!.copyFrom(physToWorkMap);
    assignWorkIdsFromPhysIds();
  }

  /// `copy_from(const PhysToWorkMap*, const WorkToPhysMap*)`.
  void copyFromMaps(PhysToWorkMap physToWorkMap, WorkToPhysMap workToPhysMap) {
    _physToWorkMap!.copyFrom(physToWorkMap);
    _workToPhysMap!.copyFrom(workToPhysMap);
  }

  /// `copy_from(const RAAssignment&)`.
  void copyFrom(RAAssignment other) =>
      copyFromMaps(other.physToWorkMap, other.workToPhysMap);

  /// `equals()` (not really useful outside of debugging).
  bool equals(RAAssignment other) {
    if (layout.physIndex != other.layout.physIndex ||
        layout.physCount != other.layout.physCount ||
        layout.physTotal != other.layout.physTotal ||
        layout.workCount != other.layout.workCount ||
        !identical(layout.workRegs, other.layout.workRegs)) {
      return false;
    }
    for (var physId = 0; physId < layout.physTotal; physId++) {
      if (_physToWorkMap!.workIds[physId] !=
          other._physToWorkMap!.workIds[physId]) {
        return false;
      }
    }
    for (var workId = 0; workId < layout.workCount; workId++) {
      if (_workToPhysMap!.physIds[workId] !=
          other._workToPhysMap!.physIds[workId]) {
        return false;
      }
    }
    return _physToWorkMap!.assigned == other._physToWorkMap!.assigned &&
        _physToWorkMap!.dirty == other._physToWorkMap!.dirty;
  }

  /// The index of the lowest set bit of [v] (not 0).
  static int _ctz(int v) {
    return (v & -v).bitLength - 1;
  }
}

/// `RASharedAssignment`: the entry assignment shared by the targets of a
/// jump table.
class RASharedAssignment {
  int entryScratchGpRegs = 0;
  Uint32List liveIn = Uint32List(0);
  PhysToWorkMap? physToWorkMap;

  bool get isEmpty => physToWorkMap == null;

  void addEntryScratchGpRegs(int mask) => entryScratchGpRegs |= mask;

  void assignPhysToWorkMap(PhysToWorkMap map) => physToWorkMap = map;
}
