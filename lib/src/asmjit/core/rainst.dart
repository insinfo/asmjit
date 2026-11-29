// Port of asmjit/core/rainst_p.h: `RAInst` and `RAInstBuilder`.

import 'error.dart';
import 'inst_api.dart';
import 'operand.dart';
import 'radefs.dart';
import 'rareg.dart';

/// `RAInst`: register allocator data of an instruction node
/// (`node->pass_data<RAInst>()`).
class RAInst {
  int instRWFlags;
  int flags;
  final int tiedTotal;
  final RARegIndex tiedIndex = RARegIndex();
  final RARegCount tiedCount = RARegCount();
  final RALiveCount liveCount = RALiveCount();
  final RARegMask usedRegs = RARegMask();
  final RARegMask clobberedRegs;

  /// `_tied_regs[]`: the tied registers, sorted by group.
  final List<RATiedReg> tiedRegs;

  RAInst(this.instRWFlags, this.flags, this.tiedTotal, RARegMask clobbered)
      : clobberedRegs = RARegMask.copy(clobbered),
        tiedRegs = List.generate(tiedTotal, (_) => RATiedReg());

  bool hasInstRWFlag(int flag) => (instRWFlags & flag) != 0;
  void addInstRWFlags(int f) => instRWFlags |= f;

  bool hasFlag(int flag) => (flags & flag) != 0;
  void setFlags(int f) => flags = f;
  void addFlags(int f) => flags |= f;
  void clearFlags(int f) => flags &= ~f;

  bool get isRegToMemPatched => hasFlag(RATiedFlags.kInst_RegToMemPatched);
  bool get isTransformable => hasFlag(RATiedFlags.kInst_IsTransformable);

  /// Index of the first tied register of [group] in [tiedRegs]
  /// (`tied_regs(group)`).
  int tiedRegsIndex(RegGroup group) => tiedIndex.get(group);

  int get tiedCountTotal => tiedTotal;
  int tiedCountOf(RegGroup group) => tiedCount.get(group);

  RATiedReg tiedAt(int index) => tiedRegs[index];

  RATiedReg tiedOf(RegGroup group, int index) =>
      tiedRegs[tiedIndex.get(group) + index];

  /// `tied_reg_for_work_reg()`.
  RATiedReg? tiedRegForWorkReg(RegGroup group, RAWorkReg workReg) {
    final base = tiedIndex.get(group);
    final count = tiedCount.get(group);
    for (var i = 0; i < count; i++) {
      final tiedReg = tiedRegs[base + i];
      if (identical(tiedReg.workReg, workReg)) return tiedReg;
    }
    return null;
  }

  void setTiedAt(int index, RATiedReg tied) => tiedRegs[index].copyFrom(tied);
}

/// `RAInstBuilder`: collects the tied registers of an instruction.
class RAInstBuilder {
  RABlockId basicBlockId = kBadBlockId;
  int instRWFlags = InstRWFlags.kNone;
  int aggregatedFlags = RATiedFlags.kNone;
  int forbiddenFlags = RATiedFlags.kNone;
  final RARegCount count = RARegCount();
  final RARegsStats stats = RARegsStats();
  final RARegMask used = RARegMask();
  final RARegMask clobbered = RARegMask();
  int _cur = 0;
  final List<RATiedReg> _tiedRegs = List.generate(128, (_) => RATiedReg());

  RAInstBuilder([RABlockId blockId = kBadBlockId]) {
    reset(blockId);
  }

  void init(RABlockId blockId) => reset(blockId);

  void reset(RABlockId blockId) {
    basicBlockId = blockId;
    instRWFlags = InstRWFlags.kNone;
    aggregatedFlags = RATiedFlags.kNone;
    forbiddenFlags = RATiedFlags.kNone;
    count.reset();
    stats.reset();
    used.reset();
    clobbered.reset();
    _cur = 0;
  }

  bool hasInstRWFlag(int flag) => (instRWFlags & flag) != 0;
  void addInstRWFlags(int f) => instRWFlags |= f;
  void clearInstRWFlags(int f) => instRWFlags &= ~f;

  void addAggregatedFlags(int f) => aggregatedFlags |= f;
  void addForbiddenFlags(int f) => forbiddenFlags |= f;

  int get tiedRegCount => _cur;

  RATiedReg operator [](int index) {
    assert(index < _cur);
    return _tiedRegs[index];
  }

  /// The tied registers added so far.
  Iterable<RATiedReg> get tiedRegs => _tiedRegs.take(_cur);

  /// `add()`.
  AsmJitError add(RAWorkReg workReg, int flags, int useRegMask, int useId,
      int useRewriteMask, int outRegMask, int outId, int outRewriteMask,
      [int rmSize = 0, RAWorkReg? consecutiveParent]) {
    final group = workReg.group;
    var tiedReg = workReg.tiedReg;

    if (useId != kRegIdBad) {
      stats.makeFixed(group);
      used[group] = used[group] | (1 << useId);
      flags |= RATiedFlags.kUseFixed;
    }

    if (outId != kRegIdBad) {
      clobbered[group] = clobbered[group] | (1 << outId);
      flags |= RATiedFlags.kOutFixed;
    }

    aggregatedFlags |= flags;
    stats.makeUsed(group);

    if (tiedReg == null) {
      // Would happen when the builder is not reset properly after each
      // instruction - so catch that!
      assert(_cur < _tiedRegs.length);
      tiedReg = _tiedRegs[_cur++];
      tiedReg.init(workReg, flags, useRegMask, useId, useRewriteMask,
          outRegMask, outId, outRewriteMask, rmSize, consecutiveParent);
      workReg.tiedReg = tiedReg;
      count.add(group);
      return AsmJitError.ok;
    } else {
      if (!identical(consecutiveParent, tiedReg.consecutiveParent)) {
        if (tiedReg.hasConsecutiveParent) return AsmJitError.invalidState;
        tiedReg.consecutiveParent = consecutiveParent;
      }

      if (useId != kRegIdBad) {
        if (tiedReg.hasUseId) return AsmJitError.overlappedRegs;
        tiedReg.setUseId(useId);
      }

      if (outId != kRegIdBad) {
        if (tiedReg.hasOutId) return AsmJitError.overlappedRegs;
        tiedReg.setOutId(outId);
      }

      tiedReg.addRefCount();
      tiedReg.addFlags(flags);
      tiedReg.useRegMask &= useRegMask;
      tiedReg.useRewriteMask |= useRewriteMask;
      tiedReg.outRegMask &= outRegMask;
      tiedReg.outRewriteMask |= outRewriteMask;
      if (rmSize > tiedReg.rmSize) tiedReg.rmSize = rmSize & 0xFF;
      return AsmJitError.ok;
    }
  }

  /// `add_call_arg()`.
  AsmJitError addCallArg(RAWorkReg workReg, int useId) {
    assert(useId != kRegIdBad);

    var flags = RATiedFlags.kUse | RATiedFlags.kRead | RATiedFlags.kUseFixed;
    final group = workReg.group;
    final allocable = 1 << useId;

    aggregatedFlags |= flags;
    used[group] = used[group] | allocable;
    stats.makeFixed(group);
    stats.makeUsed(group);

    var tiedReg = workReg.tiedReg;
    if (tiedReg == null) {
      // Could happen when the builder is not reset properly after each
      // instruction.
      assert(_cur < _tiedRegs.length);
      tiedReg = _tiedRegs[_cur++];
      tiedReg.init(
          workReg, flags, allocable, useId, 0, allocable, kRegIdBad, 0);
      workReg.tiedReg = tiedReg;
      count.add(group);
      return AsmJitError.ok;
    } else {
      if (tiedReg.hasUseId) {
        flags |= RATiedFlags.kDuplicate;
        tiedReg.useRegMask |= allocable;
      } else {
        tiedReg.setUseId(useId);
        tiedReg.useRegMask &= allocable;
      }
      tiedReg.addRefCount();
      tiedReg.addFlags(flags);
      return AsmJitError.ok;
    }
  }

  /// `add_call_ret()`.
  AsmJitError addCallRet(RAWorkReg workReg, int outId) {
    assert(outId != kRegIdBad);

    const flags = RATiedFlags.kOut | RATiedFlags.kWrite | RATiedFlags.kOutFixed;
    final group = workReg.group;
    final outRegs = 1 << outId;

    aggregatedFlags |= flags;
    used[group] = used[group] | outRegs;
    stats.makeFixed(group);
    stats.makeUsed(group);

    var tiedReg = workReg.tiedReg;
    if (tiedReg == null) {
      // Could happen when the builder is not reset properly after each
      // instruction.
      assert(_cur < _tiedRegs.length);
      tiedReg = _tiedRegs[_cur++];
      tiedReg.init(workReg, flags, 0xFFFFFFFF, kRegIdBad, 0, outRegs, outId, 0);
      workReg.tiedReg = tiedReg;
      count.add(group);
      return AsmJitError.ok;
    } else {
      if (tiedReg.hasOutId) return AsmJitError.overlappedRegs;
      tiedReg.addRefCount();
      tiedReg.addFlags(flags);
      tiedReg.setOutId(outId);
      return AsmJitError.ok;
    }
  }
}
