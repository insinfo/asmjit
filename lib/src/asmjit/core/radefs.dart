// Port of asmjit/core/radefs_p.h: the basic types of the register allocator.

import 'dart:typed_data';

import 'globals.dart';
import 'inst_api.dart';
import 'operand.dart';
import 'rareg.dart';

/// `RAWorkId`: index of a [RAWorkReg] in `BaseRAPass.workRegs`.
typedef RAWorkId = int;

/// `RABlockId`: index of a block in `BaseRAPass.blocks`.
typedef RABlockId = int;

/// `NodePosition` of a node (two per instruction).
typedef NodePosition = int;

/// `kBadWorkId`.
const RAWorkId kBadWorkId = Globals.kInvalidId;

/// `kBadBlockId`.
const RABlockId kBadBlockId = Globals.kInvalidId;

/// `kMaxConsecutiveRegs`.
const int kMaxConsecutiveRegs = 4;

/// `Reg::kIdBad`.
const int kRegIdBad = 0xFF;

/// The register groups the allocator handles (`RegGroup::kMaxVirt` + 1 =
/// `Globals::kNumVirtGroups`): GP, vector, mask and x86 MMX / `kExtra`.
const int kNumVirtGroups = 4;

/// `RegGroup::kMaxVirt` as an index.
const int kMaxVirtGroup = kNumVirtGroups - 1;

/// `Support::enumerate(RegGroup::kMaxVirt)`.
const List<RegGroup> raVirtGroups = [
  RegGroup.gp,
  RegGroup.vec,
  RegGroup.mask,
  RegGroup.x86Mm,
];

/// Rounds [v] to an IEEE single precision value: upstream computes the
/// liveness frequencies and priorities with `float`.
double f32(double v) {
  _f32[0] = v;
  return _f32[0];
}

final Float32List _f32 = Float32List(1);

/// `uint32_t(int32_t(x))` of a float [x] (truncation toward zero).
int f32ToU32(double x) => x.truncate().toSigned(32) & 0xFFFFFFFF;

// RAStrategy
// ==========

/// `RAStrategyType`.
abstract final class RAStrategyType {
  static const int kSimple = 0;
  static const int kComplex = 1;
}

/// `RAStrategyFlags`.
abstract final class RAStrategyFlags {
  static const int kNone = 0;
}

/// `RAStrategy`: register allocation strategy of a register group.
class RAStrategy {
  int type = RAStrategyType.kSimple;
  int flags = RAStrategyFlags.kNone;

  void reset() {
    type = RAStrategyType.kSimple;
    flags = RAStrategyFlags.kNone;
  }

  void setType(int t) => type = t;
  bool get isSimple => type == RAStrategyType.kSimple;
  bool get isComplex => type >= RAStrategyType.kComplex;
  bool hasFlag(int flag) => (flags & flag) != 0;
  void addFlags(int f) => flags |= f;
}

// RARegCount / RARegIndex
// =======================

/// `RARegCount`: count of registers of each group, packed 8 bits each.
class RARegCount {
  int counters = 0;

  RARegCount();

  RARegCount.copy(RARegCount other) : counters = other.counters;

  void reset() => counters = 0;

  @override
  bool operator ==(Object other) =>
      other is RARegCount && other.counters == counters;

  @override
  int get hashCode => counters.hashCode;

  int get(RegGroup group) => (counters >>> (group.index * 8)) & 0xFF;

  void set(RegGroup group, int n) {
    final shift = group.index * 8;
    counters = ((counters & ~(0xFF << shift)) + (n << shift)) & 0xFFFFFFFF;
  }

  void add(RegGroup group, [int n = 1]) {
    counters = (counters + (n << (group.index * 8))) & 0xFFFFFFFF;
  }

  void copyFrom(RARegCount other) => counters = other.counters;
}

/// `RARegIndex`: index of the first register of each group.
class RARegIndex extends RARegCount {
  RARegIndex();

  /// `build_indexes()`.
  void buildIndexes(RARegCount count) {
    final i = count.counters;
    counters = ((i + (i << 8) + (i << 16)) << 8) & 0xFFFFFFFF;
  }

  /// `get()` with `RegGroup::kMaxVirt`.
  int getMaxVirt() => (counters >>> (kMaxVirtGroup * 8)) & 0xFF;
}

// RARegMask
// =========

/// `RARegMask`: a register mask of each group.
class RARegMask {
  final Uint32List masks = Uint32List(kNumVirtGroups);

  RARegMask();

  RARegMask.copy(RARegMask other) {
    masks.setAll(0, other.masks);
  }

  void init(RARegMask other) => masks.setAll(0, other.masks);

  void initMasks(List<int> other) {
    for (var i = 0; i < kNumVirtGroups; i++) {
      masks[i] = other[i];
    }
  }

  void reset() => masks.fillRange(0, kNumVirtGroups, 0);

  @override
  bool operator ==(Object other) {
    if (other is! RARegMask) return false;
    for (var i = 0; i < kNumVirtGroups; i++) {
      if (masks[i] != other.masks[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(masks);

  int operator [](RegGroup group) => masks[group.index];

  void operator []=(RegGroup group, int value) =>
      masks[group.index] = value & 0xFFFFFFFF;

  bool get isEmpty => (masks[0] | masks[1] | masks[2] | masks[3]) == 0;

  bool has(RegGroup group, [int mask = 0xFFFFFFFF]) =>
      (masks[group.index] & mask) != 0;

  /// `op<Support::Or>(other)`.
  void or(RARegMask other) {
    for (var i = 0; i < kNumVirtGroups; i++) {
      masks[i] |= other.masks[i];
    }
  }

  /// `op<Support::And>(other)`.
  void and(RARegMask other) {
    for (var i = 0; i < kNumVirtGroups; i++) {
      masks[i] &= other.masks[i];
    }
  }

  void clear(RegGroup group, int mask) => masks[group.index] &= ~mask;

  /// `clear(const RegMasks&)`.
  void clearMasks(RARegMask other) {
    for (var i = 0; i < kNumVirtGroups; i++) {
      masks[i] &= ~other.masks[i];
    }
  }
}

// RARegsStats
// ===========

/// `RARegsStats`: which register groups are used, fixed and clobbered.
class RARegsStats {
  static const int kIndexUsed = 0;
  static const int kIndexFixed = 8;
  static const int kIndexClobbered = 16;

  static const int kMaskUsed = 0xFF << kIndexUsed;
  static const int kMaskFixed = 0xFF << kIndexFixed;
  static const int kMaskClobbered = 0xFF << kIndexClobbered;

  int packed = 0;

  void reset() => packed = 0;
  void combineWith(RARegsStats other) => packed |= other.packed;

  bool get hasUsed => (packed & kMaskUsed) != 0;
  bool hasUsedGroup(RegGroup g) => (packed >> (kIndexUsed + g.index)) & 1 != 0;
  void makeUsed(RegGroup g) => packed |= 1 << (kIndexUsed + g.index);

  bool get hasFixed => (packed & kMaskFixed) != 0;
  bool hasFixedGroup(RegGroup g) =>
      (packed >> (kIndexFixed + g.index)) & 1 != 0;
  void makeFixed(RegGroup g) => packed |= 1 << (kIndexFixed + g.index);

  bool get hasClobbered => (packed & kMaskClobbered) != 0;
  bool hasClobberedGroup(RegGroup g) =>
      (packed >> (kIndexClobbered + g.index)) & 1 != 0;
  void makeClobbered(RegGroup g) => packed |= 1 << (kIndexClobbered + g.index);
}

// RALiveCount
// ===========

/// `RALiveCount`: count of live registers of each group.
class RALiveCount {
  final List<int> n = List<int>.filled(kNumVirtGroups, 0);

  RALiveCount();

  RALiveCount.copy(RALiveCount other) {
    n.setAll(0, other.n);
  }

  void init(RALiveCount other) => n.setAll(0, other.n);
  void reset() => n.fillRange(0, kNumVirtGroups, 0);

  int operator [](RegGroup group) => n[group.index];
  void operator []=(RegGroup group, int value) => n[group.index] = value;

  /// `op<Support::Max>(other)`.
  void max(RALiveCount other) {
    for (var i = 0; i < kNumVirtGroups; i++) {
      if (other.n[i] > n[i]) n[i] = other.n[i];
    }
  }
}

// RALiveSpan / RALiveSpans
// ========================

/// `RALiveSpan`: `[a, b)` of node positions.
class RALiveSpan {
  static const NodePosition kNaN = 0;
  static const NodePosition kInf = 0xFFFFFFFF;

  NodePosition a;
  NodePosition b;

  RALiveSpan([this.a = 0, this.b = 0]);

  RALiveSpan.copy(RALiveSpan other)
      : a = other.a,
        b = other.b;

  void init(NodePosition first, NodePosition last) {
    a = first;
    b = last;
  }

  void initFrom(RALiveSpan other) => init(other.a, other.b);
  void reset() => init(0, 0);

  bool get isValid => a < b;
  int get width => b - a;
}

/// `RALiveSpans`: a sorted list of non-overlapping live spans.
class RALiveSpans {
  List<RALiveSpan> data = [];

  void reset() => data = [];
  void release() => data = [];

  bool get isEmpty => data.isEmpty;
  int get size => data.length;

  bool get isOpen => data.isNotEmpty && data.last.b == RALiveSpan.kInf;

  void swap(RALiveSpans other) {
    final tmp = data;
    data = other.data;
    other.data = tmp;
  }

  /// `open_at()`; returns `was_open`.
  bool openAt(NodePosition start, NodePosition end) {
    if (data.isNotEmpty) {
      final last = data.last;
      if (last.b >= start) {
        final wasOpen = last.b > start;
        last.b = end;
        return wasOpen;
      }
    }
    data.add(RALiveSpan(start, end));
    return false;
  }

  void closeAt(NodePosition end) {
    assert(!isEmpty);
    data.last.b = end;
  }

  int get width {
    var w = 0;
    for (final span in data) {
      w += span.width;
    }
    return w;
  }

  RALiveSpan operator [](int index) => data[index];

  bool intersects(RALiveSpans other) => intersectsSpans(this, other);

  /// `non_overlapping_union_of()`: false (`Error::kByPass`) when [x] and [y]
  /// overlap.
  ///
  /// Upstream merges into the reused buffer of this object and stops at the
  /// first overlap. The bin packing tries every work register against the
  /// spans of every physical register, so the port first looks for an
  /// overlap (most tries fail; [intersectsSpans] is the same walk) and only
  /// merges when there is none, sharing the span objects (they are not
  /// modified after the liveness analysis): a new list of copies per try
  /// made the large functions of asmjit_bench_regalloc several times
  /// slower. The merge is upstream's loop, except that the runs of spans
  /// that come from one side are found by [_skipEndingBy] and copied with
  /// `setRange`. The result is the same.
  bool nonOverlappingUnionOf(RALiveSpans x, RALiveSpans y) {
    if (intersectsSpans(x, y)) return false;

    final xs = x.data, ys = y.data;
    var xi = 0, yi = 0, n = 0;
    final xEnd = xs.length, yEnd = ys.length;
    if (xEnd + yEnd == 0) {
      data = [];
      return true;
    }
    final dst = List<RALiveSpan>.filled(xEnd + yEnd, xEnd != 0 ? xs[0] : ys[0],
        growable: true);

    if (xi != xEnd && yi != yEnd) {
      var xa = xs[xi].a;
      for (;;) {
        // while (y_span->b <= x_span->a) *dst++ = *y_span++;
        var j = _skipEndingBy(ys, yi, xa);
        dst.setRange(n, n + j - yi, ys, yi);
        n += j - yi;
        yi = j;
        if (yi == yEnd) break;

        // while (x_span->b <= y_span->a) *dst++ = *x_span++;
        j = _skipEndingBy(xs, xi, ys[yi].a);
        dst.setRange(n, n + j - xi, xs, xi);
        n += j - xi;
        xi = j;
        if (xi == xEnd) break;

        // We know that `x_span->b > y_span->a` and, as the spans do not
        // overlap, `y_span->b <= x_span->a`.
        xa = xs[xi].a;
      }
    }

    dst.setRange(n, n + xEnd - xi, xs, xi);
    n += xEnd - xi;
    dst.setRange(n, n + yEnd - yi, ys, yi);
    data = dst;
    return true;
  }

  /// The index of the first span of [spans] at or after [from] whose end
  /// is after [pos] (`spans.length` if none): upstream's `while (span->b <=
  /// pos) span++` loops, as a galloping search (the spans are sorted and do
  /// not overlap, so their ends increase). The spans of a physical register
  /// grow with every work register the bin packing gives it, and a work
  /// register lives in a few of them: a linear walk made the bin packing of
  /// large functions quadratic.
  static int _skipEndingBy(List<RALiveSpan> spans, int from, int pos) {
    final end = spans.length;
    if (from == end || spans[from].b > pos) return from;
    // spans[lo].b <= pos; find hi with spans[hi].b > pos (or hi == end).
    var lo = from, step = 1, hi = from + 1;
    while (hi < end && spans[hi].b <= pos) {
      lo = hi;
      step <<= 1;
      hi = lo + step;
    }
    if (hi > end) hi = end;
    // Invariant: spans[lo].b <= pos, and hi == end or spans[hi].b > pos.
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (spans[mid].b <= pos) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return hi;
  }

  static bool intersectsSpans(RALiveSpans x, RALiveSpans y) {
    final xs = x.data, ys = y.data;
    var xi = 0, yi = 0;
    final xEnd = xs.length, yEnd = ys.length;

    if (xi == xEnd || yi == yEnd) return false;

    var xa = xs[xi].a;
    for (;;) {
      // while (y_span->b <= x_span->a) y_span++;
      yi = _skipEndingBy(ys, yi, xa);
      if (yi == yEnd) return false;
      // while (x_span->b <= y_span->a) x_span++;
      xi = _skipEndingBy(xs, xi, ys[yi].a);
      if (xi == xEnd) return false;
      // We know that `x_span->b > y_span->a`, so check if
      // `y_span->b > x_span->a`.
      xa = xs[xi].a;
      if (ys[yi].b > xa) return true;
    }
  }
}

/// The live spans of a physical register in the bin packing
/// (`_global_live_spans` of `BaseRAPass`, which upstream keeps as
/// `RALiveSpans`): the ends of the spans in two typed arrays, so that the
/// merge of a work register's spans ([nonOverlappingUnionOf], upstream's
/// `RALiveSpans::non_overlapping_union_of()` into the reused `tmp_spans`)
/// copies the runs of this register's spans as blocks into a reused buffer.
/// The list of a physical register grows with every work register the bin
/// packing gives it and is merged again for the next one, which made the
/// bin packing of large functions quadratic with a list of span objects.
/// The spans, and so the allocation, are the same as upstream's.
class RAPhysLiveSpans {
  Uint32List _a = Uint32List(0);
  Uint32List _b = Uint32List(0);
  int _size = 0;

  bool get isEmpty => _size == 0;
  int get size => _size;

  /// The start and the end of the span [index].
  NodePosition a(int index) => _a[index];
  NodePosition b(int index) => _b[index];

  void swap(RAPhysLiveSpans other) {
    final a = _a, b = _b, size = _size;
    _a = other._a;
    _b = other._b;
    _size = other._size;
    other._a = a;
    other._b = b;
    other._size = size;
  }

  /// The index of the first span at or after [from] whose end is after
  /// [pos] ([size] if none), as `RALiveSpans._skipEndingBy`.
  int _skipEndingBy(int from, NodePosition pos) {
    final bs = _b, end = _size;
    if (from == end || bs[from] > pos) return from;
    var lo = from, step = 1, hi = from + 1;
    while (hi < end && bs[hi] <= pos) {
      lo = hi;
      step <<= 1;
      hi = lo + step;
    }
    if (hi > end) hi = end;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (bs[mid] <= pos) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return hi;
  }

  /// Whether a span of [y] overlaps a span of this register
  /// (`RALiveSpans::intersects()`).
  bool intersects(RALiveSpans y) {
    final ys = y.data;
    final xEnd = _size, yEnd = ys.length;
    var xi = 0, yi = 0;
    if (xi == xEnd || yi == yEnd) return false;

    var xa = _a[xi];
    for (;;) {
      // while (y_span->b <= x_span->a) y_span++;
      yi = RALiveSpans._skipEndingBy(ys, yi, xa);
      if (yi == yEnd) return false;
      // while (x_span->b <= y_span->a) x_span++;
      xi = _skipEndingBy(xi, ys[yi].a);
      if (xi == xEnd) return false;
      // We know that `x_span->b > y_span->a`, so check if
      // `y_span->b > x_span->a`.
      xa = _a[xi];
      if (ys[yi].b > xa) return true;
    }
  }

  void _reserve(int n) {
    if (_a.length >= n) return;
    final capacity = n < 16 ? 16 : n + (n >> 1);
    _a = Uint32List(capacity)..setRange(0, _size, _a);
    _b = Uint32List(capacity)..setRange(0, _size, _b);
  }

  /// `non_overlapping_union_of()`: this becomes the union of [x] and [y],
  /// or false (`Error::kByPass`) when they overlap (this is then
  /// unchanged).
  bool nonOverlappingUnionOf(RAPhysLiveSpans x, RALiveSpans y) {
    if (x.intersects(y)) return false;

    final ys = y.data;
    final xEnd = x._size, yEnd = ys.length;
    _size = 0;
    _reserve(xEnd + yEnd);
    final xa = x._a, xb = x._b, da = _a, db = _b;
    var xi = 0, yi = 0, n = 0;

    void copyX(int to) {
      da.setRange(n, n + to - xi, xa, xi);
      db.setRange(n, n + to - xi, xb, xi);
      n += to - xi;
      xi = to;
    }

    while (yi != yEnd) {
      final span = ys[yi++];
      // The spans of `x` that end before `span` starts; as nothing
      // overlaps, the next one starts after `span` ends.
      copyX(x._skipEndingBy(xi, span.a));
      da[n] = span.a;
      db[n] = span.b;
      n++;
    }
    copyX(xEnd);
    _size = n;
    return true;
  }
}

/// `RALiveStats`: statistics of a work register (floats as upstream).
class RALiveStats {
  int width = 0;
  double freq = 0.0;
  double priority = 0.0;
}

// RATiedFlags / RATiedReg
// =======================

/// `RATiedFlags`.
abstract final class RATiedFlags {
  static const int kNone = 0;

  // Access Flags
  static const int kRead = OpRWFlags.kRead;
  static const int kWrite = OpRWFlags.kWrite;
  static const int kRW = OpRWFlags.kRW;

  // Use / Out Flags
  static const int kUse = 0x00000004;
  static const int kOut = 0x00000008;
  static const int kUseRM = 0x00000010;
  static const int kOutRM = 0x00000020;
  static const int kUseFixed = 0x00000040;
  static const int kOutFixed = 0x00000080;
  static const int kUseDone = 0x00000100;
  static const int kOutDone = 0x00000200;

  // Consecutive Flags / Data
  static const int kUseConsecutive = 0x00000400;
  static const int kOutConsecutive = 0x00000800;
  static const int kLeadConsecutive = 0x00001000;
  static const int kConsecutiveData = 0x00006000;

  // Other Constraints
  static const int kUnique = 0x00008000;

  // Liveness Flags
  static const int kDuplicate = 0x00010000;
  static const int kFirst = 0x00020000;
  static const int kLast = 0x00040000;
  static const int kKill = 0x00080000;

  // X86 Specific Flags
  static const int kX86_Gpb = 0x01000000;

  // Instruction Flags (Never used by RATiedReg)
  static const int kInst_RegToMemPatched = 0x40000000;
  static const int kInst_IsTransformable = 0x80000000;
}

/// `RATiedReg`: a work register tied to an instruction.
class RATiedReg {
  RAWorkReg? _workReg;
  RAWorkReg? consecutiveParent;
  int flags = 0;
  int refCount = 0;
  int rmSize = 0;
  int useId = kRegIdBad;
  int outId = kRegIdBad;
  int useRegMask = 0;
  int outRegMask = 0;
  int useRewriteMask = 0;
  int outRewriteMask = 0;

  static const int _kOffsetShift = 13; // ctz(kConsecutiveData)

  static int consecutiveDataToFlags(int offset) {
    assert(offset < 4);
    return offset << _kOffsetShift;
  }

  static int consecutiveDataFromFlags(int flags) =>
      (flags & RATiedFlags.kConsecutiveData) >> _kOffsetShift;

  void init(RAWorkReg workReg, int flags, int useRegMask, int useId,
      int useRewriteMask, int outRegMask, int outId, int outRewriteMask,
      [int rmSize = 0, RAWorkReg? consecutiveParent]) {
    _workReg = workReg;
    this.consecutiveParent = consecutiveParent;
    this.flags = flags;
    refCount = 1;
    this.rmSize = rmSize & 0xFF;
    this.useId = useId & 0xFF;
    this.outId = outId & 0xFF;
    this.useRegMask = useRegMask & 0xFFFFFFFF;
    this.outRegMask = outRegMask & 0xFFFFFFFF;
    this.useRewriteMask = useRewriteMask;
    this.outRewriteMask = outRewriteMask;
  }

  /// `dst = *src` (RATiedReg is copied by value).
  void copyFrom(RATiedReg other) {
    _workReg = other._workReg;
    consecutiveParent = other.consecutiveParent;
    flags = other.flags;
    refCount = other.refCount;
    rmSize = other.rmSize;
    useId = other.useId;
    outId = other.outId;
    useRegMask = other.useRegMask;
    outRegMask = other.outRegMask;
    useRewriteMask = other.useRewriteMask;
    outRewriteMask = other.outRewriteMask;
  }

  RAWorkReg get workReg => _workReg!;

  bool get hasConsecutiveParent => consecutiveParent != null;
  int get consecutiveData => consecutiveDataFromFlags(flags);

  bool hasFlag(int flag) => (flags & flag) != 0;
  void addFlags(int f) => flags |= f;

  bool get isRead => hasFlag(RATiedFlags.kRead);
  bool get isWrite => hasFlag(RATiedFlags.kWrite);
  bool get isReadOnly => (flags & RATiedFlags.kRW) == RATiedFlags.kRead;
  bool get isWriteOnly => (flags & RATiedFlags.kRW) == RATiedFlags.kWrite;
  bool get isReadWrite => (flags & RATiedFlags.kRW) == RATiedFlags.kRW;
  bool get isUse => hasFlag(RATiedFlags.kUse);
  bool get isOut => hasFlag(RATiedFlags.kOut);
  bool get isLeadConsecutive => hasFlag(RATiedFlags.kLeadConsecutive);
  bool get isUseConsecutive => hasFlag(RATiedFlags.kUseConsecutive);
  bool get isOutConsecutive => hasFlag(RATiedFlags.kOutConsecutive);
  bool get isUnique => hasFlag(RATiedFlags.kUnique);
  bool get hasAnyConsecutiveFlag => hasFlag(RATiedFlags.kLeadConsecutive |
      RATiedFlags.kUseConsecutive |
      RATiedFlags.kOutConsecutive);
  bool get hasUseRM => hasFlag(RATiedFlags.kUseRM);
  bool get hasOutRM => hasFlag(RATiedFlags.kOutRM);

  void makeReadOnly() {
    flags =
        (flags & ~(RATiedFlags.kOut | RATiedFlags.kWrite)) | RATiedFlags.kUse;
    useRewriteMask |= outRewriteMask;
    outRewriteMask = 0;
  }

  void makeWriteOnly() {
    flags =
        (flags & ~(RATiedFlags.kUse | RATiedFlags.kRead)) | RATiedFlags.kOut;
    outRewriteMask |= useRewriteMask;
    useRewriteMask = 0;
  }

  bool get isDuplicate => hasFlag(RATiedFlags.kDuplicate);
  bool get isFirst => hasFlag(RATiedFlags.kFirst);
  bool get isLast => hasFlag(RATiedFlags.kLast);
  bool get isKill => hasFlag(RATiedFlags.kKill);
  bool get isOutOrKill => hasFlag(RATiedFlags.kOut | RATiedFlags.kKill);

  void addRefCount([int n = 1]) => refCount = (refCount + n) & 0xFF;

  bool get hasUseId => useId != kRegIdBad;
  bool get hasOutId => outId != kRegIdBad;

  void setUseId(int index) => useId = index & 0xFF;
  void setOutId(int index) => outId = index & 0xFF;

  bool get isUseDone => hasFlag(RATiedFlags.kUseDone);
  bool get isOutDone => hasFlag(RATiedFlags.kOutDone);
  void markUseDone() => addFlags(RATiedFlags.kUseDone);
  void markOutDone() => addFlags(RATiedFlags.kOutDone);
}

// Support::sort
// =============

/// `Support::insertion_sort()` of `list[base, end)`.
void _insertionSort<T>(
    List<T> list, int base, int end, num Function(T, T) cmp) {
  for (var pm = base + 1; pm < end; pm++) {
    for (var pl = pm; pl > base && cmp(list[pl - 1], list[pl]) > 0; pl--) {
      final t = list[pl - 1];
      list[pl - 1] = list[pl];
      list[pl] = t;
    }
  }
}

/// `Support::sort()` (the quick sort of upstream, which is not stable: the
/// order of equal elements matters for the allocation decisions).
void supportSort<T>(List<T> list, num Function(T, T) cmp) {
  const kISortThreshold = 7;
  void swap(int i, int j) {
    final t = list[i];
    list[i] = list[j];
    list[j] = t;
  }

  var base = 0;
  var end = list.length;
  final stack = <int>[];

  for (;;) {
    if (end - base > kISortThreshold) {
      // We work from second to last - first will be pivot element.
      var pi = base + 1;
      var pj = end - 1;
      swap(base + (end - base) ~/ 2, base);

      if (cmp(list[pi], list[pj]) > 0) swap(pi, pj);
      if (cmp(list[base], list[pj]) > 0) swap(base, pj);
      if (cmp(list[pi], list[base]) > 0) swap(pi, base);

      // Now we have the median for pivot element, entering main loop.
      for (;;) {
        while (pi < pj && cmp(list[++pi], list[base]) < 0) {}
        while (pj > base && cmp(list[--pj], list[base]) > 0) {}
        if (pi > pj) break;
        swap(pi, pj);
      }

      // Move pivot into correct place.
      swap(base, pj);

      // Larger subfile base / end to stack, sort smaller.
      if (pj - base > end - pi) {
        // Left is larger.
        stack
          ..add(base)
          ..add(pj);
        base = pi;
      } else {
        // Right is larger.
        stack
          ..add(pi)
          ..add(end);
        end = pj;
      }
    } else {
      if (base != end) _insertionSort(list, base, end, cmp);
      if (stack.isEmpty) break;
      end = stack.removeLast();
      base = stack.removeLast();
    }
  }
}
