// Port of asmjit/core/racfgblock_p.h (and the `RABlock` member functions of
// rapass.cpp): a basic block of the register allocator.

import 'dart:typed_data';

import 'builder.dart';
import 'globals.dart';
import 'raassignment.dart';
import 'radefs.dart';

/// `RABlockFlags`.
abstract final class RABlockFlags {
  static const int kNone = 0;
  static const int kIsConstructed = 0x00000001;
  static const int kIsReachable = 0x00000002;
  static const int kIsTargetable = 0x00000004;
  static const int kIsAllocated = 0x00000008;
  static const int kIsFuncExit = 0x00000010;
  static const int kIsEnqueued = 0x00000020;
  static const int kHasTerminator = 0x00000100;
  static const int kHasConsecutive = 0x00000200;
  static const int kHasJumpTable = 0x00000400;
  static const int kHasFixedRegs = 0x00000800;
  static const int kHasFuncCalls = 0x00001000;
}

/// Bit operations on the live bits of blocks (`BitOps`, 32-bit words).
abstract final class RABits {
  static int sizeInWords(int n) => (n + 31) >> 5;

  static bool bitAt(Uint32List bits, int index) =>
      (bits[index >> 5] >> (index & 31)) & 1 != 0;

  static void setBit(Uint32List bits, int index, bool value) {
    final w = index >> 5, m = 1 << (index & 31);
    if (value) {
      bits[w] |= m;
    } else {
      bits[w] &= ~m;
    }
  }

  static void xorBit(Uint32List bits, int index, bool value) {
    if (value) bits[index >> 5] ^= 1 << (index & 31);
  }

  /// Indexes of the set bits of [bits] (`BitVectorIterator`).
  static Iterable<int> setBits(Uint32List bits) sync* {
    for (var w = 0; w < bits.length; w++) {
      var word = bits[w];
      while (word != 0) {
        final bit = _ctz32(word);
        word &= word - 1;
        yield (w << 5) + bit;
      }
    }
  }

  /// Indexes of the bits set in [a] and not in [b]
  /// (`BitVectorOpIterator<AndNot>`).
  static Iterable<int> setBitsAndNot(Uint32List a, Uint32List b) sync* {
    for (var w = 0; w < a.length; w++) {
      var word = a[w] & ~b[w];
      while (word != 0) {
        final bit = _ctz32(word);
        word &= word - 1;
        yield (w << 5) + bit;
      }
    }
  }

  /// The index of the lowest set bit of [v] (not 0).
  static int _ctz32(int v) {
    return (v & -v).bitLength - 1;
  }
}

/// `RABlock`.
class RABlock {
  static const int kLiveIn = 0;
  static const int kLiveOut = 1;
  static const int kLiveKill = 2;
  static const int kLiveCount = 3;

  RABlockId blockId = kBadBlockId;
  int flags = 0;
  int timestamp = 0;
  final List<RABlock> predecessors = [];
  final List<RABlock> successors = [];
  RABlock? idom;
  BaseNode? first;
  BaseNode? last;
  NodePosition firstPosition = 0;
  NodePosition endPosition = 0;
  int povIndex = Globals.kInvalidId;
  int sharedAssignmentId = Globals.kInvalidId;
  Uint32List liveIn = Uint32List(0);
  Uint32List liveOut = Uint32List(0);
  Uint32List kill = Uint32List(0);
  final RARegsStats regsStats = RARegsStats();
  final RALiveCount maxLiveCount = RALiveCount();
  int _entryScratchGpRegs = 0;
  int exitScratchGpRegs = 0;
  PhysToWorkMap? entryPhysToWorkMap;

  /// The shared assignments of the pass (for [entryScratchGpRegs]).
  final List<RASharedAssignment> Function() _sharedAssignments;

  RABlock(this._sharedAssignments);

  bool hasFlag(int flag) => (flags & flag) != 0;
  void addFlags(int f) => flags |= f;
  void clearFlags(int f) => flags &= ~f;

  bool get isAssigned => blockId != kBadBlockId;
  bool get isConstructed => hasFlag(RABlockFlags.kIsConstructed);
  bool get isReachable => hasFlag(RABlockFlags.kIsReachable);
  bool get isTargetable => hasFlag(RABlockFlags.kIsTargetable);
  bool get isAllocated => hasFlag(RABlockFlags.kIsAllocated);
  bool get isFuncExit => hasFlag(RABlockFlags.kIsFuncExit);
  bool get isEnqueued => hasFlag(RABlockFlags.kIsEnqueued);
  bool get hasTerminator => hasFlag(RABlockFlags.kHasTerminator);
  bool get hasConsecutive => hasFlag(RABlockFlags.kHasConsecutive);
  bool get hasJumpTable => hasFlag(RABlockFlags.kHasJumpTable);

  void makeConstructed(RARegsStats regStats) {
    flags |= RABlockFlags.kIsConstructed;
    regsStats.combineWith(regStats);
  }

  void makeReachable() => flags |= RABlockFlags.kIsReachable;
  void makeTargetable() => flags |= RABlockFlags.kIsTargetable;
  void makeAllocated() => flags |= RABlockFlags.kIsAllocated;

  bool get hasPredecessors => predecessors.isNotEmpty;
  bool get hasSuccessors => successors.isNotEmpty;

  bool hasSuccessor(RABlock block) {
    if (block.predecessors.length < successors.length) {
      return block.predecessors.any((b) => identical(b, this));
    }
    return successors.any((b) => identical(b, block));
  }

  /// `append_successor()`.
  void appendSuccessor(RABlock successor) {
    final predecessor = this;
    if (predecessor.hasSuccessor(successor)) return;
    predecessor.successors.add(successor);
    successor.predecessors.add(predecessor);
  }

  /// `prepend_successor()`.
  void prependSuccessor(RABlock successor) {
    final predecessor = this;
    if (predecessor.hasSuccessor(successor)) return;
    predecessor.successors.insert(0, successor);
    successor.predecessors.insert(0, predecessor);
  }

  RABlock? get consecutive => hasConsecutive ? successors[0] : null;

  bool get hasPovIndex => povIndex != Globals.kInvalidId;

  bool hasTimestamp(int ts) => timestamp == ts;
  void resetTimestamp() => timestamp = 0;

  /// `alloc_live_bits()`.
  void allocLiveBits(int size) {
    final words = RABits.sizeInWords(size);
    liveIn = Uint32List(words);
    liveOut = Uint32List(words);
    kill = Uint32List(words);
  }

  Uint32List liveBits(int liveType) => switch (liveType) {
        kLiveIn => liveIn,
        kLiveOut => liveOut,
        _ => kill,
      };

  /// `entry_scratch_gp_regs()`: the shared assignment has precedence.
  int get entryScratchGpRegs {
    var regs = _entryScratchGpRegs;
    if (hasSharedAssignmentId) {
      regs = _sharedAssignments()[sharedAssignmentId].entryScratchGpRegs;
    }
    return regs;
  }

  /// The block's own entry scratch registers (`_entry_scratch_gp_regs`).
  int get ownEntryScratchGpRegs => _entryScratchGpRegs;

  void addEntryScratchGpRegs(int mask) => _entryScratchGpRegs |= mask;
  void addExitScratchGpRegs(int mask) => exitScratchGpRegs |= mask;

  bool get hasEntryAssignment => entryPhysToWorkMap != null;

  void setEntryAssignment(PhysToWorkMap map) => entryPhysToWorkMap = map;

  bool get hasSharedAssignmentId => sharedAssignmentId != Globals.kInvalidId;
}
