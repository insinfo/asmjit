// Port of asmjit/core/rastack_p.h and rastack.cpp: stack slots of the
// register allocator.

import 'radefs.dart';

/// `RAStackSlot`: a stack slot (register home or a `new_stack()` area).
class RAStackSlot {
  static const int kFlagRegHome = 0x0001;
  static const int kFlagStackArg = 0x0002;

  static const int kNoArgIndex = 0xFF;

  int baseRegId;
  int alignment;
  int flags;
  int size;
  int useCount = 0;
  int weight = 0;
  int offset = 0;

  RAStackSlot(this.baseRegId, this.size, this.alignment, this.flags);

  bool hasFlag(int flag) => (flags & flag) != 0;
  void addFlags(int f) => flags |= f;
  bool get isRegHome => hasFlag(kFlagRegHome);
  bool get isStackArg => hasFlag(kFlagStackArg);
  void addUseCount([int n = 1]) => useCount += n;
}

class _RAStackGap {
  final int offset;
  final int size;
  _RAStackGap(this.offset, this.size);
}

/// `RAStackAllocator`.
class RAStackAllocator {
  static const int kSizeCount = 7;

  int bytesUsed = 0;
  int stackSize = 0;
  int alignment = 1;
  final List<RAStackSlot> slots = [];

  void reset() {
    bytesUsed = 0;
    stackSize = 0;
    alignment = 1;
    slots.clear();
  }

  int get slotCount => slots.length;

  /// `new_slot()`.
  RAStackSlot newSlot(int baseRegId, int size, int alignment, [int flags = 0]) {
    final slot = RAStackSlot(
        baseRegId & 0xFF, size, (alignment > 1 ? alignment : 1) & 0xFF, flags);
    if (alignment > this.alignment) this.alignment = alignment;
    slots.add(slot);
    return slot;
  }

  /// The index of the lowest set bit of [v] (not 0).
  static int _ctz(int v) {
    if (v & 0xFFFFFFFF == 0) return 32;
    return (v & -v).bitLength - 1;
  }

  /// `calculate_stack_frame()`.
  void calculateStackFrame() {
    // Base weight added to all registers regardless of their size and
    // alignment.
    const kBaseRegWeight = 16;

    // STEP 1: Update usage based on the size of the slot.
    for (final slot in slots) {
      final alignment = slot.alignment;
      assert(alignment > 0);
      final power = _ctz(alignment) < 6 ? _ctz(alignment) : 6;
      int weight;
      if (slot.isRegHome) {
        weight = kBaseRegWeight + (slot.useCount * (7 - power));
      } else {
        weight = power;
      }
      if (weight > 0xFFFFFFFF) weight = 0xFFFFFFFF;
      slot.weight = weight;
    }

    // STEP 2: Sort stack slots based on their newly calculated weight
    // (the comparison sorts them in ascending order).
    supportSort<RAStackSlot>(
        slots,
        (a, b) => a.weight > b.weight
            ? 1
            : a.weight == b.weight
                ? 0
                : -1);

    // STEP 3: Calculate offset of each slot.
    var offset = 0;
    final gaps = List.generate(kSizeCount - 1, (_) => <_RAStackGap>[]);

    for (final slot in slots) {
      if (slot.isStackArg) continue;

      final slotAlignment = slot.alignment;
      final alignedOffset = (offset + slotAlignment - 1) & ~(slotAlignment - 1);

      // Try to find a slot within gaps first, before advancing the `offset`.
      var foundGap = false;
      var gapSize = 0;
      var gapOffset = 0;

      {
        final slotSize = slot.size;
        if (slotSize < (1 << gaps.length)) {
          // Iterate from the lowest to the highest possible.
          var index = _ctz(slotSize);
          do {
            if (gaps[index].isNotEmpty) {
              final gap = gaps[index].removeLast();
              slot.offset = gap.offset;
              gapSize = gap.size - slotSize;
              gapOffset = (gap.offset - slotSize) & 0xFFFFFFFF;
              foundGap = true;
              break;
            }
          } while (++index < gaps.length);
        }
      }

      // No gap found, we may create a new one(s) if the current offset is
      // not aligned.
      if (!foundGap && offset != alignedOffset) {
        gapSize = alignedOffset - offset;
        gapOffset = alignedOffset;
        offset = alignedOffset;
      }

      // True if we have found a gap and not filled all of it or we aligned
      // the current offset.
      if (gapSize != 0) {
        final gapEnd = (gapSize + gapOffset) & 0xFFFFFFFF;
        while (gapOffset < gapEnd) {
          final index = _ctz(gapOffset);
          final slotSize = (1 << (index & 31)) & 0xFFFFFFFF;
          // Weird case, better to bail...
          if (gapEnd - gapOffset < slotSize) break;
          gaps[index].add(_RAStackGap(gapOffset, slotSize));
          gapOffset += slotSize;
        }
      }

      if (!foundGap) {
        slot.offset = offset;
        offset += slot.size;
      }
    }

    stackSize = (offset + alignment - 1) & ~(alignment - 1);
  }

  /// `adjust_slot_offsets()`.
  void adjustSlotOffsets(int offset) {
    for (final slot in slots) {
      if (!slot.isStackArg) slot.offset += offset;
    }
  }
}
