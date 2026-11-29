// Port of asmjit/core/ralocal_p.h and ralocal.cpp: the local register
// allocator (`RALocalAllocator`).

import 'dart:typed_data';

import 'arch.dart';
import 'compiler.dart';
import 'error.dart';
import 'globals.dart';
import 'raassignment.dart';
import 'rapass.dart';

/// The index of the lowest set bit of [v] (not 0).
int _ctz(int v) {
  return (v & -v).bitLength - 1;
}

/// Indexes of the set bits of a register mask, lowest first
/// (`Support::BitWordIterator`); iterates over a snapshot of [mask].
Iterable<int> _bits(int mask) sync* {
  var m = mask & 0xFFFFFFFF;
  while (m != 0) {
    final bit = _ctz(m);
    m &= m - 1;
    yield bit;
  }
}

/// `RALocal_findTiedReg()`.
RATiedReg? _findTiedReg(
    List<RATiedReg> tiedRegs, int base, int count, RAWorkReg workReg) {
  for (var i = 0; i < count; i++) {
    if (identical(tiedRegs[base + i].workReg, workReg)) {
      return tiedRegs[base + i];
    }
  }
  return null;
}

/// `RALocalAllocator`.
class RALocalAllocator {
  static const int kCostOfFrequency = 1048576;
  static const int kCostOfDirtyFlag = kCostOfFrequency ~/ 4;

  final BaseRAPass _pass;
  final BaseCompiler _cc;
  final ArchTraits _archTraits;
  final RARegMask _availableRegs;
  final RARegMask clobberedRegs = RARegMask();
  final RARegMask _funcPreservedRegs = RARegMask();

  final RAAssignment curAssignment = RAAssignment();
  final RAAssignment _tmpAssignment = RAAssignment();

  RABlock? _block;
  InstNode? _node;
  RAInst? _raInst;
  int _tiedTotal = 0;
  final RARegCount _tiedCount = RARegCount();
  WorkToPhysMap? _tmpWorkToPhysMap;

  RALocalAllocator(BaseRAPass pass)
      : _pass = pass,
        _cc = pass.cc,
        _archTraits = pass.archTraits,
        _availableRegs = RARegMask.copy(pass.availableRegs) {
    for (final group in raVirtGroups) {
      _funcPreservedRegs[group] = pass.func!.frame.preservedRegs(group);
    }
  }

  /// `init()`.
  AsmJitError init() {
    var physToWorkMap = _pass.newPhysToWorkMap();
    var workToPhysMap = _pass.newWorkToPhysMap();

    curAssignment.initLayout(_pass.physRegCount, _pass.workRegs);
    curAssignment.initMaps(physToWorkMap, workToPhysMap);

    physToWorkMap = _pass.newPhysToWorkMap();
    workToPhysMap = _pass.newWorkToPhysMap();
    _tmpWorkToPhysMap = _pass.newWorkToPhysMap();

    _tmpAssignment.initLayout(_pass.physRegCount, _pass.workRegs);
    _tmpAssignment.initMaps(physToWorkMap, workToPhysMap);

    return AsmJitError.ok;
  }

  RAWorkReg workRegById(RAWorkId workId) => _pass.workRegById(workId);

  PhysToWorkMap get physToWorkMap => curAssignment.physToWorkMap;
  WorkToPhysMap get workToPhysMap => curAssignment.workToPhysMap;

  RABlock? get block => _block;
  set block(RABlock? b) => _block = b;

  InstNode? get node => _node;
  RAInst? get raInst => _raInst;

  int get tiedCount => _tiedTotal;
  int tiedCountOf(RegGroup group) => _tiedCount.get(group);
  bool isGroupUsed(RegGroup group) => _tiedCount.get(group) != 0;

  // Assignment
  // ----------

  /// `make_initial_assignment()`.
  AsmJitError makeInitialAssignment() {
    final func = _pass.func!;
    final entry = _pass.entryBlock;
    final liveIn = entry.liveIn;

    final multiWorkRegCount = _pass.multiWorkRegCount;
    final argCount = func.argCount;
    var iterCount = 1;

    for (var iter = 0; iter < iterCount; iter++) {
      for (var argIndex = 0; argIndex < argCount; argIndex++) {
        for (var valueIndex = 0;
            valueIndex < Globals.kMaxValuePack;
            valueIndex++) {
          // Unassigned argument.
          final regArg = func.argPack(argIndex)[valueIndex];
          if (!regArg.isReg || !_cc.isVirtIdValid(regArg.id)) continue;

          final virtReg = _cc.virtRegById(regArg.id)!;
          final workReg = virtReg.workReg as RAWorkReg?;

          // Unreferenced argument.
          if (workReg == null) continue;

          // Overwritten argument.
          final workId = workReg.workId;
          if (workId >= multiWorkRegCount || !RABits.bitAt(liveIn, workId)) {
            continue;
          }

          final group = workReg.group;
          if (curAssignment.workToPhysId(group, workId) !=
              RAAssignment.kPhysNone) {
            continue;
          }

          final allocableRegs =
              _availableRegs[group] & ~curAssignment.assigned(group);
          if (iter == 0) {
            // First iteration: Try to allocate to home RegId.
            if (workReg.hasHomeRegId) {
              final physId = workReg.homeRegId;
              if ((allocableRegs >> physId) & 1 != 0) {
                curAssignment.assign(group, workId, physId, true);
                _pass.argsAssignment
                    .arg(argIndex, valueIndex)
                    .initReg(workReg.type, physId, workReg.typeId);
                continue;
              }
            }
            iterCount = 2;
          } else {
            // Second iteration: Pick any other register if the is an
            // unassigned one or assign to stack.
            if (allocableRegs != 0) {
              final physId = _ctz(allocableRegs);
              curAssignment.assign(group, workId, physId, true);
              _pass.argsAssignment
                  .arg(argIndex, valueIndex)
                  .initReg(workReg.type, physId, workReg.typeId);
            } else {
              // This register will definitely need stack, create the slot
              // now and assign also `arg_index` to it. We will patch
              // `_args_assignment` later after RAStackAllocator finishes.
              _pass.getOrCreateStackSlot(workReg);

              // This means STACK_ARG may be moved to STACK.
              workReg.addFlags(RAWorkRegFlags.kStackArgToStack);
              _pass.numStackArgsToStackSlots++;
            }
          }
        }
      }
    }
    return AsmJitError.ok;
  }

  /// `replace_assignment()`.
  AsmJitError replaceAssignment(PhysToWorkMap physToWorkMap) {
    curAssignment.copyFromPhysToWork(physToWorkMap);
    return AsmJitError.ok;
  }

  /// `switch_to_assignment()`.
  AsmJitError switchToAssignment(PhysToWorkMap dstPhysToWorkMap,
      Uint32List liveIn, bool dstIsReadOnly, bool tryMode) {
    final dst = RAAssignment();
    final cur = curAssignment;

    dst.initLayout(_pass.physRegCount, _pass.workRegs);
    dst.initMaps(dstPhysToWorkMap, _tmpWorkToPhysMap!);
    dst.assignWorkIdsFromPhysIds();

    final multiWorkRegCount = _pass.multiWorkRegCount;

    for (final group in raVirtGroups) {
      // STEP 1
      // ------
      //
      //   - KILL all registers that are not live at `dst`,
      //   - SPILL all registers that are not assigned at `dst`.
      if (!tryMode) {
        for (var bits1 = (cur.assigned(group)) & 0xFFFFFFFF;
            bits1 != 0;
            bits1 &= bits1 - 1) {
          final physId = _ctz(bits1);
          final workId = cur.physToWorkId(group, physId);

          // Must be true as we iterate over assigned registers.
          assert(workId != kBadWorkId);

          // KILL if it's not live on entry.
          if (workId >= multiWorkRegCount || !RABits.bitAt(liveIn, workId)) {
            _unassignReg(group, workId, physId);
            continue;
          }

          // SPILL if it's not assigned on entry.
          final altId = dst.workToPhysId(group, workId);
          if (altId == RAAssignment.kPhysNone) {
            final err = onSpillReg(group, workRegById(workId), workId, physId);
            if (err != AsmJitError.ok) return err;
          }
        }
      }

      // STEP 2
      // ------
      //
      //   - MOVE and SWAP registers from their current assignments into
      //     their DST assignments.
      //   - Build `will_load_regs` mask of registers scheduled for
      //     `on_load_reg()`.

      // Current run-id (1 means more aggressive decisions).
      var runId = -1;
      // Remaining registers scheduled for `on_load_reg()`.
      var willLoadRegs = 0;
      // Remaining registers to be allocated in this loop.
      var affectedRegs = dst.assigned(group);

      while (affectedRegs != 0) {
        if (++runId == 2) {
          if (!tryMode) return AsmJitError.invalidState;

          // Stop in `try_mode` if we haven't done anything in past two
          // rounds.
          break;
        }

        for (var bits2 = affectedRegs & 0xFFFFFFFF;
            bits2 != 0;
            bits2 &= bits2 - 1) {
          final physId = _ctz(bits2);
          final physMask = 1 << physId;

          final curWorkId = cur.physToWorkId(group, physId);
          final dstWorkId = dst.physToWorkId(group, physId);

          // The register must have assigned `dst_work_id` as we only
          // iterate over assigned regs.
          assert(dstWorkId != kBadWorkId);
          assert(dstWorkId < multiWorkRegCount);

          final dstWorkReg = workRegById(dstWorkId);

          var cleared = false;
          if (curWorkId != kBadWorkId) {
            final curWorkReg = workRegById(curWorkId);

            // Both assigned.
            if (curWorkId != dstWorkId) {
              // Wait a bit if this is the first run, we may avoid this if
              // `cur_work_id` moves out.
              if (runId <= 0) continue;

              final altPhysId = cur.workToPhysId(group, dstWorkId);
              if (altPhysId == RAAssignment.kPhysNone) continue;

              // Reset as we will do some changes to the current assignment.
              runId = -1;

              if (_archTraits.hasRegSwap(group)) {
                final err = onSwapReg(group, curWorkReg, curWorkId, physId,
                    dstWorkReg, dstWorkId, altPhysId);
                if (err != AsmJitError.ok) return err;
              } else {
                // SPILL the reg if it's not dirty in DST, otherwise try to
                // MOVE.
                if (!cur.isPhysDirty(group, physId)) {
                  _unassignReg(group, curWorkId, physId);
                } else {
                  var allocableRegs =
                      _pass.availableRegs[group] & ~cur.assigned(group);

                  // If possible don't conflict with assigned regs at DST.
                  if (allocableRegs & ~dst.assigned(group) != 0) {
                    allocableRegs &= ~dst.assigned(group);
                  }

                  if (allocableRegs != 0) {
                    // MOVE is possible, thus preferred.
                    final tmpPhysId = _ctz(allocableRegs);

                    final err = onMoveReg(
                        group, curWorkReg, curWorkId, tmpPhysId, physId);
                    if (err != AsmJitError.ok) return err;
                    clobberedRegs[group] =
                        clobberedRegs[group] | (1 << tmpPhysId);
                  } else {
                    // MOVE is impossible, must SPILL.
                    final err =
                        onSpillReg(group, curWorkReg, curWorkId, physId);
                    if (err != AsmJitError.ok) return err;
                  }
                }

                cleared = true;
              }
            }
          } else {
            cleared = true;
          }

          if (cleared) {
            // DST assigned, CUR unassigned.
            final altPhysId = cur.workToPhysId(group, dstWorkId);
            if (altPhysId == RAAssignment.kPhysNone) {
              if (RABits.bitAt(liveIn, dstWorkId)) {
                willLoadRegs |= physMask; // Scheduled for `on_load_reg()`.
              }
              affectedRegs &= ~physMask; // Unaffected from now.
              continue;
            }
            final err =
                onMoveReg(group, dstWorkReg, dstWorkId, physId, altPhysId);
            if (err != AsmJitError.ok) return err;
          }

          // Both DST and CUR assigned to the same reg or CUR just moved to
          // DST.
          if ((dst.dirty(group) & physMask) != (cur.dirty(group) & physMask)) {
            if ((dst.dirty(group) & physMask) == 0) {
              // CUR dirty, DST not dirty (the assert is just to visualize
              // the condition).
              assert(!dst.isPhysDirty(group, physId) &&
                  cur.isPhysDirty(group, physId));

              // If `dst_is_read_only` is true it means that that block was
              // already processed and we cannot change from CLEAN to DIRTY.
              // In that case the register has to be saved as it cannot enter
              // the block DIRTY.
              if (dstIsReadOnly) {
                final err = onSaveReg(group, dstWorkReg, dstWorkId, physId);
                if (err != AsmJitError.ok) return err;
              } else {
                dst.makeDirty(group, dstWorkId, physId);
              }
            } else {
              // DST dirty, CUR not dirty (the assert is just to visualize
              // the condition).
              assert(dst.isPhysDirty(group, physId) &&
                  !cur.isPhysDirty(group, physId));

              cur.makeDirty(group, dstWorkId, physId);
            }
          }

          // Must match now...
          assert(dst.physToWorkId(group, physId) ==
              cur.physToWorkId(group, physId));
          assert(
              dst.isPhysDirty(group, physId) == cur.isPhysDirty(group, physId));

          runId = -1;
          affectedRegs &= ~physMask;
        }
      }

      // STEP 3
      // ------
      //
      //   - Load registers specified by `will_load_regs`.
      for (var bits3 = willLoadRegs & 0xFFFFFFFF;
          bits3 != 0;
          bits3 &= bits3 - 1) {
        final physId = _ctz(bits3);
        if (!cur.isPhysAssigned(group, physId)) {
          final workId = dst.physToWorkId(group, physId);

          // The register must be crossing multiple basic blocks otherwise
          // it should not be in the map.
          assert(workId < multiWorkRegCount);
          // The algorithm is broken if it tries to load a register that is
          // not in LIVE-IN.
          assert(RABits.bitAt(liveIn, workId));

          final workReg = workRegById(workId);
          final err = onLoadReg(group, workReg, workId, physId);
          if (err != AsmJitError.ok) return err;

          if (dst.isPhysDirty(group, physId)) {
            cur.makeDirty(group, workId, physId);
          }
          assert(
              dst.isPhysDirty(group, physId) == cur.isPhysDirty(group, physId));
        } else {
          // Not possible otherwise.
          assert(tryMode);
        }
      }
    }

    if (!tryMode) {
      assert(dst.equals(cur));
    }

    return AsmJitError.ok;
  }

  /// `spill_regs_before_entry()`.
  AsmJitError spillRegsBeforeEntry(RABlock block) =>
      spillScratchGpRegsBeforeEntry(block.entryScratchGpRegs);

  /// `spill_scratch_gp_regs_before_entry()`.
  AsmJitError spillScratchGpRegsBeforeEntry(int scratchRegs) {
    const group = RegGroup.gp;
    for (var bits4 = scratchRegs & 0xFFFFFFFF; bits4 != 0; bits4 &= bits4 - 1) {
      final physId = _ctz(bits4);
      if (curAssignment.isPhysAssigned(group, physId)) {
        final workId = curAssignment.physToWorkId(group, physId);
        final err = onSpillReg(group, workRegById(workId), workId, physId);
        if (err != AsmJitError.ok) return err;
      }
    }
    return AsmJitError.ok;
  }

  // Allocation
  // ----------

  /// `alloc_instruction()`.
  AsmJitError allocInstruction(InstNode node) {
    final raInst = node.passData as RAInst;

    final outTiedRegs = List<RATiedReg?>.filled(Globals.kMaxPhysRegs, null);
    final dupTiedRegs = List<RATiedReg?>.filled(Globals.kMaxPhysRegs, null);
    final consecutiveRegs = List<RATiedReg?>.filled(kMaxConsecutiveRegs, null);

    // The cursor must point to the previous instruction for a possible
    // instruction insertion.
    _cc.setCursor(node.prev);

    _node = node;
    _raInst = raInst;
    _tiedTotal = raInst.tiedTotal;
    _tiedCount.copyFrom(raInst.tiedCount);

    // Whether we already replaced register operand with memory operand.
    var rmAllocated = false;

    final allTied = raInst.tiedRegs;

    for (final group in raVirtGroups) {
      final count = tiedCountOf(group);
      final base = raInst.tiedRegsIndex(group);

      var willUse = raInst.usedRegs[group];
      var willOut = raInst.clobberedRegs[group];
      var willFree = 0;

      var usePendingCount = count;
      var outTiedCount = 0;
      var dupTiedCount = 0;
      var consecutiveMask = 0;

      // STEP 1
      // ------
      //
      // Calculate `will_use` and `will_free` masks based on tied registers
      // we have. In addition, aggregate information regarding consecutive
      // registers used by this instruction. We need that to make USE/OUT
      // assignments.
      //
      // We don't do any assignment decisions at this stage as we just need
      // to collect some information first. Then, after we populate all
      // masks needed we can finally make some decisions in the second loop.
      // The main reason for this is that we really need `will_free` to make
      // assignment decisions for `will_use`, because if we mark some
      // registers that will be freed, we can consider them in decision
      // making afterwards.
      for (var i = 0; i < count; i++) {
        final tiedReg = allTied[base + i];

        if (tiedReg.hasAnyConsecutiveFlag) {
          final consecutiveOffset =
              tiedReg.isLeadConsecutive ? 0 : tiedReg.consecutiveData;

          if ((consecutiveMask >> consecutiveOffset) & 1 != 0) {
            return AsmJitError.invalidState;
          }

          consecutiveMask |= 1 << consecutiveOffset;
          consecutiveRegs[consecutiveOffset] = tiedReg;
        }

        // Add OUT and KILL to `out_pending_count` for CLOBBERing and/or OUT
        // assignment.
        if (tiedReg.isOutOrKill) outTiedRegs[outTiedCount++] = tiedReg;

        if (tiedReg.isDuplicate) dupTiedRegs[dupTiedCount++] = tiedReg;

        if (!tiedReg.isUse) {
          tiedReg.markUseDone();
          usePendingCount--;
          continue;
        }

        // Don't assign anything here if this is a consecutive USE - we will
        // handle this in STEP 2 instead.
        if (tiedReg.isUseConsecutive) continue;

        final workReg = tiedReg.workReg;
        final workId = workReg.workId;
        final assignedId = curAssignment.workToPhysId(group, workId);

        if (tiedReg.hasUseId) {
          // If the register has `use_id` it means it can only be allocated
          // in that register.
          final useMask = 1 << tiedReg.useId;

          // RAInstBuilder must have collected `used_regs` on-the-fly.
          assert((willUse & useMask) != 0);

          if (assignedId == tiedReg.useId) {
            // If the register is already allocated in this one, mark it done
            // and continue.
            tiedReg.markUseDone();
            if (tiedReg.isWrite) {
              curAssignment.makeDirty(group, workId, assignedId);
            }
            usePendingCount--;
            willUse |= useMask;
          } else {
            willFree |= useMask & curAssignment.assigned(group);
          }
        } else {
          // Check if the register must be moved to `allocable_regs`.
          final allocableRegs = tiedReg.useRegMask;
          if (assignedId != RAAssignment.kPhysNone) {
            final assignedMask = 1 << assignedId;
            if ((allocableRegs & ~willUse) & assignedMask != 0) {
              tiedReg.setUseId(assignedId);
              tiedReg.markUseDone();
              if (tiedReg.isWrite) {
                curAssignment.makeDirty(group, workId, assignedId);
              }
              usePendingCount--;
              willUse |= assignedMask;
            } else {
              willFree |= assignedMask;
            }
          }
        }
      }

      // STEP 2
      // ------
      //
      // Verify that all the consecutive registers are really consecutive.
      // Terminate if there is a gap. In addition, decide which USE ids will
      // be used in case that this consecutive sequence is USE (OUT registers
      // are allocated in a different step).
      var consecutiveCount = 0;

      if (consecutiveMask != 0) {
        if ((consecutiveMask & (consecutiveMask + 1)) != 0) {
          return AsmJitError.invalidState;
        }

        // Count of trailing ones is the count of consecutive registers.
        // There cannot be gap.
        consecutiveCount = _ctz(~consecutiveMask);

        // Prioritize allocation that would result in least moves even when
        // moving registers away from their homes.
        final lead = consecutiveRegs[0]!;

        // Assign the best possible USE Ids to all consecutives.
        if (lead.isUseConsecutive) {
          var bestScore = 0;
          var bestLeadReg = 0xFFFFFFFF;
          final allocableRegs = (_availableRegs[group] | willFree) & ~willUse;

          final assignments = List<int>.filled(kMaxConsecutiveRegs, 0);
          for (var i = 0; i < consecutiveCount; i++) {
            assignments[i] = curAssignment.workToPhysId(
                group, consecutiveRegs[i]!.workReg.workId);
          }

          for (var bits5 = lead.useRegMask & 0xFFFFFFFF;
              bits5 != 0;
              bits5 &= bits5 - 1) {
            final regIndex = _ctz(bits5);
            if ((lead.useRegMask >> regIndex) & 1 != 0) {
              var score = 15;

              for (var i = 0; i < consecutiveCount; i++) {
                final consecutiveIndex = regIndex + i;
                if (consecutiveIndex >= 32 ||
                    (allocableRegs >> consecutiveIndex) & 1 == 0) {
                  score = 0;
                  break;
                }

                final workReg = consecutiveRegs[i]!.workReg;
                score += workReg.homeRegId == consecutiveIndex ? 1 : 0;
                score += assignments[i] == consecutiveIndex ? 2 : 0;
              }

              if (score > bestScore) {
                bestScore = score;
                bestLeadReg = regIndex;
              }
            }
          }

          if (bestLeadReg == 0xFFFFFFFF) {
            return AsmJitError.consecutiveRegsAllocation;
          }

          for (var i = 0; i < consecutiveCount; i++) {
            final consecutiveIndex = bestLeadReg + i;

            final tiedReg = consecutiveRegs[i]!;
            final useMask = 1 << consecutiveIndex;

            final workReg = tiedReg.workReg;
            final workId = workReg.workId;
            final assignedId = curAssignment.workToPhysId(group, workId);

            tiedReg.setUseId(consecutiveIndex);

            if (assignedId == consecutiveIndex) {
              // If the register is already allocated in this one, mark it
              // done and continue.
              tiedReg.markUseDone();
              if (tiedReg.isWrite) {
                curAssignment.makeDirty(group, workId, assignedId);
              }
              usePendingCount--;
              willUse |= useMask;
            } else {
              willUse |= useMask;
              willFree |= useMask & curAssignment.assigned(group);
            }
          }
        }
      }

      // STEP 3
      // ------
      //
      // Do some decision making to find the best candidates of registers
      // that need to be assigned, moved, and/or spilled. Only USE registers
      // are considered here, OUT will be decided later after all CLOBBERed
      // and OUT registers are unassigned.
      if (usePendingCount != 0) {
        // TODO: Not sure `live_regs` should be used, maybe will_use and
        // will_free would be enough and much more clear.

        // All registers that are currently alive without registers that
        // will be freed.
        var liveRegs = curAssignment.assigned(group) & ~willFree;

        for (var i = 0; i < count; i++) {
          final tiedReg = allTied[base + i];
          if (tiedReg.isUseDone) continue;

          final workReg = tiedReg.workReg;
          final workId = workReg.workId;
          final assignedId = curAssignment.workToPhysId(group, workId);

          // REG/MEM: Patch register operand to memory operand if not
          // allocated.
          if (!rmAllocated && tiedReg.hasUseRM) {
            if (assignedId == RAAssignment.kPhysNone &&
                _isPowerOf2(tiedReg.useRewriteMask)) {
              final opIndex = _ctz(tiedReg.useRewriteMask) ~/ 4;
              final rmSize = tiedReg.rmSize;

              if (rmSize <= workReg.virtReg.virtSize) {
                node.operands[opIndex] =
                    _pass.workRegAsMem(workReg, size: rmSize);

                tiedReg.useRewriteMask = 0;
                tiedReg.markUseDone();
                raInst.addFlags(RATiedFlags.kInst_RegToMemPatched);
                usePendingCount--;

                rmAllocated = true;
                continue;
              }
            }
          }

          if (!tiedReg.hasUseId) {
            // DECIDE where to assign the USE register.
            final allocableRegs = tiedReg.useRegMask & ~(willFree | willUse);
            final useId =
                decideOnAssignment(group, workReg, assignedId, allocableRegs);

            final useMask = 1 << useId;
            willUse |= useMask;
            willFree |= useMask & liveRegs;
            tiedReg.setUseId(useId);

            if (assignedId != RAAssignment.kPhysNone) {
              final assignedMask = 1 << assignedId;

              willFree |= assignedMask;
              liveRegs &= ~assignedMask;

              // OPTIMIZATION: Assign the USE register here if it's possible.
              if ((liveRegs & useMask) == 0) {
                final err =
                    onMoveReg(group, workReg, workId, useId, assignedId);
                if (err != AsmJitError.ok) return err;
                tiedReg.markUseDone();
                if (tiedReg.isWrite) {
                  curAssignment.makeDirty(group, workId, useId);
                }
                usePendingCount--;
              }
            } else {
              // OPTIMIZATION: Assign the USE register here if it's possible.
              if ((liveRegs & useMask) == 0) {
                final err = onLoadReg(group, workReg, workId, useId);
                if (err != AsmJitError.ok) return err;
                tiedReg.markUseDone();
                if (tiedReg.isWrite) {
                  curAssignment.makeDirty(group, workId, useId);
                }
                usePendingCount--;
              }
            }

            liveRegs |= useMask;
          }
        }
      }

      // Initially all used regs will be marked as clobbered.
      var clobberedByInst = willUse | willOut;

      // STEP 4
      // ------
      //
      // Free all registers that we marked as `will_free`. Only registers
      // that are not USEd by the instruction are considered as we don't want
      // to free regs we need.
      if (willFree != 0) {
        var allocableRegs = _availableRegs[group] &
            ~(curAssignment.assigned(group) | willFree | willUse | willOut);
        for (var bits6 = willFree & 0xFFFFFFFF;
            bits6 != 0;
            bits6 &= bits6 - 1) {
          final assignedId = _ctz(bits6);
          if (curAssignment.isPhysAssigned(group, assignedId)) {
            final workId = curAssignment.physToWorkId(group, assignedId);
            final workReg = workRegById(workId);

            // DECIDE whether to MOVE or SPILL.
            if (allocableRegs != 0) {
              final reassignedId = decideOnReassignment(
                  group, workReg, assignedId, allocableRegs, raInst);
              if (reassignedId != RAAssignment.kPhysNone) {
                final err =
                    onMoveReg(group, workReg, workId, reassignedId, assignedId);
                if (err != AsmJitError.ok) return err;
                allocableRegs ^= 1 << reassignedId;
                clobberedRegs[group] =
                    clobberedRegs[group] | (1 << reassignedId);
                continue;
              }
            }

            final err = onSpillReg(group, workReg, workId, assignedId);
            if (err != AsmJitError.ok) return err;
          }
        }
      }

      // STEP 5
      // ------
      //
      // ALLOCATE / SHUFFLE all registers that we marked as `will_use` and
      // weren't allocated yet. This is a bit complicated as the allocation
      // is iterative. In some cases we have to wait before allocating a
      // particular physical register as it's still occupied by some other
      // one, which we need to move before we can use it. In this case we
      // skip it and allocate another one instead (making it free for the
      // next iteration).
      //
      // NOTE: Iterations are mostly important for complicated allocations
      // like function calls, where there can be up to N registers used at
      // once. Asm instructions won't run the loop more than once in 99.9% of
      // cases as they use 2 to 3 registers in average.
      if (usePendingCount != 0) {
        var mustSwap = false;
        do {
          final oldPendingCount = usePendingCount;

          for (var i = 0; i < count; i++) {
            final thisTiedReg = allTied[base + i];
            if (thisTiedReg.isUseDone) continue;

            final thisWorkReg = thisTiedReg.workReg;
            final thisWorkId = thisWorkReg.workId;
            final thisPhysId = curAssignment.workToPhysId(group, thisWorkId);

            // This would be a bug, fatal one!
            final targetPhysId = thisTiedReg.useId;
            assert(targetPhysId != thisPhysId);

            final targetWorkId =
                curAssignment.physToWorkId(group, targetPhysId);
            if (targetWorkId != kBadWorkId) {
              final targetWorkReg = workRegById(targetWorkId);

              // Swapping two registers can solve two allocation tasks by
              // emitting just a single instruction. However, swap is only
              // available on few architectures and it's definitely not
              // available for each register group. Calling `on_swap_reg()`
              // before checking these would be fatal.
              if (_archTraits.hasRegSwap(group) &&
                  thisPhysId != RAAssignment.kPhysNone) {
                final err = onSwapReg(group, thisWorkReg, thisWorkId,
                    thisPhysId, targetWorkReg, targetWorkId, targetPhysId);
                if (err != AsmJitError.ok) return err;

                thisTiedReg.markUseDone();
                if (thisTiedReg.isWrite) {
                  curAssignment.makeDirty(group, thisWorkId, targetPhysId);
                }
                usePendingCount--;

                // Double-hit.
                final targetTiedReg =
                    _findTiedReg(allTied, base, count, targetWorkReg);
                if (targetTiedReg != null &&
                    targetTiedReg.useId == thisPhysId) {
                  targetTiedReg.markUseDone();
                  if (targetTiedReg.isWrite) {
                    curAssignment.makeDirty(group, targetWorkId, thisPhysId);
                  }
                  usePendingCount--;
                }
                continue;
              }

              if (!mustSwap) continue;

              // Only branched here if the previous iteration did nothing.
              // This is essentially a SWAP operation without having a
              // dedicated instruction for that purpose (vector registers,
              // etc...). The simplest way to handle such case is to SPILL
              // the target register or MOVE it to another register so the
              // loop can continue.
              final availableRegs =
                  _availableRegs[group] & ~curAssignment.assigned(group);
              if (availableRegs != 0) {
                final tmpRegId = pickBestSuitableRegister(group, availableRegs);
                assert(tmpRegId != RAAssignment.kPhysNone);

                final err = onMoveReg(
                    group, thisWorkReg, thisWorkId, tmpRegId, thisPhysId);
                if (err != AsmJitError.ok) return err;
                clobberedRegs[group] = clobberedRegs[group] | (1 << tmpRegId);

                // NOTE: This register is not done, we have just moved it to
                // another physical spot, and we will have to move it again
                // into the correct spot once it's free (since this is
                // essentially doing a swap operation via moves).
                break;
              }

              final err =
                  onSpillReg(group, targetWorkReg, targetWorkId, targetPhysId);
              if (err != AsmJitError.ok) return err;
            }

            if (thisPhysId != RAAssignment.kPhysNone) {
              final err = onMoveReg(
                  group, thisWorkReg, thisWorkId, targetPhysId, thisPhysId);
              if (err != AsmJitError.ok) return err;

              thisTiedReg.markUseDone();
              if (thisTiedReg.isWrite) {
                curAssignment.makeDirty(group, thisWorkId, targetPhysId);
              }
              usePendingCount--;
            } else {
              final err =
                  onLoadReg(group, thisWorkReg, thisWorkId, targetPhysId);
              if (err != AsmJitError.ok) return err;

              thisTiedReg.markUseDone();
              if (thisTiedReg.isWrite) {
                curAssignment.makeDirty(group, thisWorkId, targetPhysId);
              }
              usePendingCount--;
            }
          }

          mustSwap = oldPendingCount == usePendingCount;
        } while (usePendingCount != 0);
      }

      // STEP 6
      // ------
      //
      // KILL registers marked as KILL/OUT.
      var outPendingCount = outTiedCount;
      if (outTiedCount != 0) {
        for (var i = 0; i < outTiedCount; i++) {
          final tiedReg = outTiedRegs[i]!;

          final workReg = tiedReg.workReg;
          final workId = workReg.workId;
          final physId = curAssignment.workToPhysId(group, workId);

          // Must check if it's allocated as KILL can be related to OUT (like
          // KILL immediately after OUT, which could mean the register is not
          // assigned).
          if (physId != RAAssignment.kPhysNone) {
            _unassignReg(group, workId, physId);
            willOut &= ~(1 << physId);
          }

          // We still maintain number of pending registers for OUT
          // assignment. So, if this is only KILL, not OUT, we can safely
          // decrement it.
          if (!tiedReg.isOut) outPendingCount--;
        }
      }

      // STEP 7
      // ------
      //
      // SPILL registers that will be CLOBBERed. Since OUT and KILL were
      // already processed this is used mostly to handle function CALLs.
      if (willOut != 0) {
        for (var bits7 = willOut & 0xFFFFFFFF; bits7 != 0; bits7 &= bits7 - 1) {
          final physId = _ctz(bits7);
          final workId = curAssignment.physToWorkId(group, physId);
          if (workId == kBadWorkId) continue;

          final err = onSpillReg(group, workRegById(workId), workId, physId);
          if (err != AsmJitError.ok) return err;
        }
      }

      // STEP 8
      // ------
      //
      // Duplication.
      for (var i = 0; i < dupTiedCount; i++) {
        final tiedReg = dupTiedRegs[i]!;
        final workReg = tiedReg.workReg;
        final srcId = tiedReg.useId;

        for (var bits8 = tiedReg.useRegMask & 0xFFFFFFFF;
            bits8 != 0;
            bits8 &= bits8 - 1) {
          final dstId = _ctz(bits8);
          if (dstId == srcId) continue;
          final err = _pass.emitMove(workReg, dstId, srcId);
          if (err != AsmJitError.ok) return err;
        }
      }

      // STEP 9
      // ------
      //
      // Vector registers can be clobbered partially by invoke - find if
      // that's the case and clobber when necessary.
      if (node is InvokeNode && group == RegGroup.vec) {
        final cc = node.detail.callConv;
        final maybeClobberedRegs =
            cc.preservedRegs(group) & curAssignment.assigned(group);
        if (maybeClobberedRegs != 0) {
          final saveRestoreVecSize = cc.saveRestoreRegSize(group);
          for (var bits9 = maybeClobberedRegs & 0xFFFFFFFF;
              bits9 != 0;
              bits9 &= bits9 - 1) {
            final physId = _ctz(bits9);
            final workId = curAssignment.physToWorkId(group, physId);
            final workReg = workRegById(workId);
            final virtSize = workReg.virtReg.virtSize;

            if (virtSize > saveRestoreVecSize) {
              final err = onSpillReg(group, workReg, workId, physId);
              if (err != AsmJitError.ok) return err;
            }
          }
        }
      }

      // STEP 10
      // -------
      //
      // Assign OUT registers.
      if (outPendingCount != 0) {
        // Live registers, we need a separate register (outside of
        // `_cur_assignment) to hold these because of KILLed registers. If we
        // KILL a register here it will go out from `_cur_assignment`, but we
        // cannot assign to it in here.
        var liveRegs = curAssignment.assigned(group);

        // Must avoid as they have been already OUTed (added during the
        // loop).
        var outRegs = 0;

        // Must avoid as they collide with already allocated ones.
        final avoidRegs = willUse & ~clobberedByInst;

        // Assign the best possible OUT ids of all consecutives.
        if (consecutiveCount != 0) {
          final lead = consecutiveRegs[0]!;
          if (lead.isOutConsecutive) {
            var bestScore = 0;
            var bestLeadReg = 0xFFFFFFFF;
            final allocableRegs =
                _availableRegs[group] & ~(outRegs | avoidRegs);

            for (var bits10 = lead.outRegMask & 0xFFFFFFFF;
                bits10 != 0;
                bits10 &= bits10 - 1) {
              final regIndex = _ctz(bits10);
              if ((lead.outRegMask >> regIndex) & 1 != 0) {
                var score = 15;

                for (var i = 0; i < consecutiveCount; i++) {
                  final consecutiveIndex = regIndex + i;
                  if (consecutiveIndex >= 32 ||
                      (allocableRegs >> consecutiveIndex) & 1 == 0) {
                    score = 0;
                    break;
                  }

                  final workReg = consecutiveRegs[i]!.workReg;
                  score += workReg.homeRegId == consecutiveIndex ? 1 : 0;
                }

                if (score > bestScore) {
                  bestScore = score;
                  bestLeadReg = regIndex;
                }
              }
            }

            if (bestLeadReg == 0xFFFFFFFF) {
              return AsmJitError.consecutiveRegsAllocation;
            }

            for (var i = 0; i < consecutiveCount; i++) {
              final consecutiveIndex = bestLeadReg + i;
              consecutiveRegs[i]!.setOutId(consecutiveIndex);
            }
          }
        }

        // Allocate OUT registers.
        for (var i = 0; i < outTiedCount; i++) {
          final tiedReg = outTiedRegs[i]!;
          if (!tiedReg.isOut) continue;

          var avoidOut = avoidRegs;
          if (tiedReg.isUnique) avoidOut |= willUse;

          final workReg = tiedReg.workReg;
          final workId = workReg.workId;
          final assignedId = curAssignment.workToPhysId(group, workId);

          if (assignedId != RAAssignment.kPhysNone) {
            _unassignReg(group, workId, assignedId);
          }

          var physId = tiedReg.outId;
          if (physId == RAAssignment.kPhysNone) {
            final allocableRegs = tiedReg.outRegMask & ~(outRegs | avoidOut);

            if ((allocableRegs & ~liveRegs) == 0) {
              // There are no more registers, decide which one to spill.
              final (spillPhysId, spillWorkId) =
                  decideOnSpillFor(group, workReg, allocableRegs & liveRegs);
              physId = spillPhysId;
              final err = onSpillReg(
                  group, workRegById(spillWorkId), spillWorkId, physId);
              if (err != AsmJitError.ok) return err;
            } else {
              physId = decideOnAssignment(group, workReg,
                  RAAssignment.kPhysNone, allocableRegs & ~liveRegs);
            }
          }

          // OUTs are CLOBBERed thus cannot be ASSIGNed right now.
          assert(!curAssignment.isPhysAssigned(group, physId));

          if (!tiedReg.isKill) {
            _assignReg(group, workId, physId, true);
          }

          tiedReg.setOutId(physId);
          tiedReg.markOutDone();

          outRegs |= 1 << physId;
          liveRegs &= ~(1 << physId);
          outPendingCount--;
        }

        clobberedByInst |= outRegs;
        assert(outPendingCount == 0);
      }

      clobberedRegs[group] = clobberedRegs[group] | clobberedByInst;
    }

    return AsmJitError.ok;
  }

  /// `spill_after_allocation()`: spills registers that don't have home-id
  /// and are last in this basic block. This prevents saving these regs in
  /// other basic blocks and then restoring them (mostly relevant for
  /// loops).
  AsmJitError spillAfterAllocation(InstNode node) {
    final raInst = node.passData as RAInst;
    final count = raInst.tiedTotal;

    for (var i = 0; i < count; i++) {
      final tiedReg = raInst.tiedAt(i);
      if (tiedReg.isLast) {
        final workReg = tiedReg.workReg;
        if (!workReg.hasHomeRegId) {
          final workId = workReg.workId;
          final group = workReg.group;
          final assignedId = curAssignment.workToPhysId(group, workId);
          if (assignedId != RAAssignment.kPhysNone) {
            _cc.setCursor(node);
            final err = onSpillReg(group, workReg, workId, assignedId);
            if (err != AsmJitError.ok) return err;
          }
        }
      }
    }
    return AsmJitError.ok;
  }

  /// `alloc_branch()`.
  AsmJitError allocBranch(InstNode node, RABlock target, RABlock cont) {
    // TODO: This should be used to make the branch allocation better.

    // The cursor must point to the previous instruction for a possible
    // instruction insertion.
    _cc.setCursor(node.prev);

    // Use TryMode of `switch_to_assignment()` if possible.
    if (target.hasEntryAssignment) {
      final err = switchToAssignment(
          target.entryPhysToWorkMap!, target.liveIn, target.isAllocated, true);
      if (err != AsmJitError.ok) return err;
    }

    var err = allocInstruction(node);
    if (err != AsmJitError.ok) return err;
    err = spillRegsBeforeEntry(target);
    if (err != AsmJitError.ok) return err;

    if (target.hasEntryAssignment) {
      final injectionPoint = _pass.injectionEnd!.prev!;
      final prevCursor = _cc.setCursor(injectionPoint);

      _tmpAssignment.copyFrom(curAssignment);
      err = switchToAssignment(
          target.entryPhysToWorkMap!, target.liveIn, target.isAllocated, false);
      if (err != AsmJitError.ok) return err;

      final curCursor = _cc.cursor;
      if (!identical(curCursor, injectionPoint)) {
        // Additional instructions emitted to switch from the current state
        // to the `target` state. This means that we have to move these
        // instructions into an independent code block and patch the jump
        // location.
        final targetIndex = node.opCount - 1;
        final targetOp = node.operands[targetIndex];
        if (targetOp is! LabelOp) return AsmJitError.invalidState;

        final trampoline = _cc.newLabel();
        final savedTarget = targetOp.label;

        // Patch `target` to point to the `trampoline` we just created.
        node.operands[targetIndex] = LabelOp(trampoline);

        // Clear a possible SHORT form as we have no clue now if the SHORT
        // form would be encodable after patching the target to `trampoline`
        // (X86 specific).
        node.options &= ~kInstOptionShortForm;

        // Finalize the switch assignment sequence.
        err = _pass.emitJump(savedTarget);
        if (err != AsmJitError.ok) return err;
        _cc.setCursor(injectionPoint);
        _cc.bind(trampoline);

        if (_pass.injectionStart == null) {
          _pass.injectionStart = injectionPoint.next;
        }
      }

      _cc.setCursor(prevCursor);
      curAssignment.swapWith(_tmpAssignment);
    } else {
      err = _pass.setBlockEntryAssignment(target, block!, curAssignment);
      if (err != AsmJitError.ok) return err;
    }

    return AsmJitError.ok;
  }

  /// `alloc_jump_table()`.
  AsmJitError allocJumpTable(
      InstNode node, List<RABlock> targets, RABlock? cont) {
    // TODO: Do we really need to use `cont`?
    if (targets.isEmpty) return AsmJitError.invalidState;

    // The cursor must point to the previous instruction for a possible
    // instruction insertion.
    _cc.setCursor(node.prev);

    // All `targets` should have the same shared_assignment_id, we just read
    // the first.
    final anyTarget = targets[0];
    if (!anyTarget.hasSharedAssignmentId) return AsmJitError.invalidState;

    final sharedAssignment =
        _pass.sharedAssignments[anyTarget.sharedAssignmentId];

    var err = allocInstruction(node);
    if (err != AsmJitError.ok) return err;

    if (!sharedAssignment.isEmpty) {
      err = switchToAssignment(
        sharedAssignment.physToWorkMap!,
        sharedAssignment.liveIn,
        true, // Read-only.
        false, // Try-mode.
      );
      if (err != AsmJitError.ok) return err;
    }

    err = spillRegsBeforeEntry(anyTarget);
    if (err != AsmJitError.ok) return err;

    if (sharedAssignment.isEmpty) {
      err = _pass.setBlockEntryAssignment(anyTarget, block!, curAssignment);
      if (err != AsmJitError.ok) return err;
    }

    return AsmJitError.ok;
  }

  // Decision Making
  // ---------------

  int costByFrequency(double freq) =>
      f32ToU32(f32(freq * kCostOfFrequency.toDouble()));

  int calcSpillCost(RegGroup group, RAWorkReg workReg, int assignedId) {
    var cost = costByFrequency(workReg.liveStats.freq);
    if (curAssignment.isPhysDirty(group, assignedId)) {
      cost = (cost + kCostOfDirtyFlag) & 0xFFFFFFFF;
    }
    return cost;
  }

  /// `pick_best_suitable_register()`.
  int pickBestSuitableRegister(RegGroup group, int allocableRegs) {
    // These are registers must be preserved by the function itself.
    final preservedRegs = _funcPreservedRegs[group];

    // Reduce the set by removing preserved registers when possible.
    if (allocableRegs & ~preservedRegs != 0) {
      allocableRegs &= ~preservedRegs;
    }

    return _ctz(allocableRegs);
  }

  /// `decide_on_assignment()`.
  int decideOnAssignment(
      RegGroup group, RAWorkReg workReg, int physId, int allocableRegs) {
    assert(allocableRegs != 0);

    // Prefer home register id, if possible.
    if (workReg.hasHomeRegId) {
      final homeId = workReg.homeRegId;
      if ((allocableRegs >> homeId) & 1 != 0) return homeId;
    }

    // Prefer registers used upon block entries.
    final previouslyAssignedRegs = workReg.allocatedMask;
    if (allocableRegs & previouslyAssignedRegs != 0) {
      allocableRegs &= previouslyAssignedRegs;
    }

    return pickBestSuitableRegister(group, allocableRegs);
  }

  /// `decide_on_reassignment()`.
  int decideOnReassignment(RegGroup group, RAWorkReg workReg, int physId,
      int allocableRegs, RAInst raInst) {
    assert(allocableRegs != 0);

    // Prefer reassignment back to HomeId, if possible.
    if (workReg.hasHomeRegId) {
      if ((allocableRegs >> workReg.homeRegId) & 1 != 0) {
        return workReg.homeRegId;
      }
    }

    // Prefer assignment to a temporary register in case this register is
    // killed by the instruction (or has an out slot).
    final tiedReg = raInst.tiedRegForWorkReg(group, workReg);
    if (tiedReg != null && tiedReg.isOutOrKill) return _ctz(allocableRegs);

    // Prefer reassignment if this register is only used within a single
    // basic block.
    if (workReg.isWithinSingleBasicBlock) {
      final filteredRegs = allocableRegs & ~workReg.clobberSurvivalMask;
      if (filteredRegs != 0) {
        return pickBestSuitableRegister(group, filteredRegs);
      }
    }

    // TODO: [Register Allocator] This could be improved.

    // Decided to SPILL.
    return RAAssignment.kPhysNone;
  }

  /// `decide_on_spill_for()`: returns the physical register to spill and
  /// the work register assigned to it.
  (int, RAWorkId) decideOnSpillFor(
      RegGroup group, RAWorkReg workReg, int spillableRegs) {
    // May be used in the future to decide which register would be best to
    // spill so `work_id` can be assigned.
    assert(spillableRegs != 0);

    final it = _bits(spillableRegs).iterator..moveNext();
    var bestPhysId = it.current;
    var bestWorkId = curAssignment.physToWorkId(group, bestPhysId);

    // Avoid calculating the cost model if there is only one spillable
    // register.
    if (it.moveNext()) {
      var bestCost = calcSpillCost(group, workRegById(bestWorkId), bestPhysId);
      do {
        final localPhysId = it.current;
        final localWorkId = curAssignment.physToWorkId(group, localPhysId);
        final localCost =
            calcSpillCost(group, workRegById(localWorkId), localPhysId);

        if (localCost < bestCost) {
          bestCost = localCost;
          bestPhysId = localPhysId;
          bestWorkId = localWorkId;
        }
      } while (it.moveNext());
    }

    return (bestPhysId, bestWorkId);
  }

  // Emit
  // ----

  void _assignReg(RegGroup rg, RAWorkId workId, int physId, bool dirty) =>
      curAssignment.assign(rg, workId, physId, dirty);

  void _unassignReg(RegGroup rg, RAWorkId workId, int physId) =>
      curAssignment.unassign(rg, workId, physId);

  AsmJitError onLoadReg(
      RegGroup rg, RAWorkReg workReg, RAWorkId workId, int physId) {
    curAssignment.assign(rg, workId, physId, RAAssignment.kClean);
    return _pass.emitLoad(workReg, physId);
  }

  AsmJitError onSaveReg(
      RegGroup rg, RAWorkReg workReg, RAWorkId workId, int physId) {
    assert(curAssignment.workToPhysId(rg, workId) == physId);
    assert(curAssignment.physToWorkId(rg, physId) == workId);

    curAssignment.makeClean(rg, workId, physId);
    return _pass.emitSave(workReg, physId);
  }

  AsmJitError onMoveReg(RegGroup rg, RAWorkReg workReg, RAWorkId workId,
      int dstPhysId, int srcPhysId) {
    if (dstPhysId == srcPhysId) return AsmJitError.ok;

    curAssignment.reassign(rg, workId, dstPhysId, srcPhysId);
    return _pass.emitMove(workReg, dstPhysId, srcPhysId);
  }

  AsmJitError onSpillReg(
      RegGroup rg, RAWorkReg workReg, RAWorkId workId, int physId) {
    if (curAssignment.isPhysDirty(rg, physId)) {
      final err = onSaveReg(rg, workReg, workId, physId);
      if (err != AsmJitError.ok) return err;
    }
    _unassignReg(rg, workId, physId);
    return AsmJitError.ok;
  }

  AsmJitError onSwapReg(RegGroup rg, RAWorkReg aReg, RAWorkId aWorkId,
      int aPhysId, RAWorkReg bReg, RAWorkId bWorkId, int bPhysId) {
    curAssignment.swap(rg, aWorkId, aPhysId, bWorkId, bPhysId);
    return _pass.emitSwap(aReg, aPhysId, bReg, bPhysId);
  }

  static bool _isPowerOf2(int x) => x > 0 && (x & (x - 1)) == 0;
}
