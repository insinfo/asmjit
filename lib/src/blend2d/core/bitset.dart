// Port of blend2d/core/bitset.h, bitset_p.h and bitset.cpp (BLBitSet,
// BLBitSetBuilder, BLBitSetWordIterator).
//
// Representation (same as upstream):
//
// - SSO Range: info is `kSSOEmptySignature` ('R' flag set), `u32[0..1]` is
//   the `[start, end)` range (`[0, 0)` is the empty BitSet).
// - SSO Dense: info is `kSSODenseSignature`, `u32[0..1]` are 2 dense words
//   and `u32[2]` is the index of the first word.
// - Dynamic: [BLBitSetImpl] with segments. A segment (`BLBitSetSegment`) is
//   5 consecutive words of [BLBitSetImpl.segmentData] (`_start_word` and
//   `_data[4]`): segment `i` starts at word `i * 5`. Range segments have
//   `BL_BIT_SET_RANGE_MASK` set in `_start_word` and the end word in
//   `_data[0]`. `u32[2]` of the detail caches the cardinality.
//
// Functions that take `BLBitSetSegment*` upstream take a `Uint32List` and a
// segment index here. All uint32 arithmetic of upstream is reproduced with
// 32-bit wrapping where it can wrap. Impl sizes follow upstream
// (`sizeof(BLBitSetImpl) = 8`, `sizeof(BLBitSetSegment) = 20`, initial impl
// size 128).

import 'dart:typed_data';

import '../support/bitops.dart';
import '../support/intops.dart';
import 'api.dart';
import 'object.dart';
import 'result.dart';
import 'runtime.dart';
import 'var.dart' show blVarEqualsFuncs;

/// `bl::BitSetOps` (`ParametrizedBitOps<BitOrder::kMSB, uint32_t>`).
const ParametrizedBitOps bitSetOps = ParametrizedBitOps.msb32;

/// `BLBitSetConstants`.
abstract final class BLBitSetConstants {
  static const int kInvalidIndex = 0xFFFFFFFF;
  static const int kRangeMask = 0x80000000;
  static const int kSegmentWordCount = 4;
}

/// Number of 32-bit words a `BLBitSetSegment` occupies (`_start_word` +
/// `_data[4]`).
const int kBitSetSegmentStride = 5;

const int _M = 0xFFFFFFFF;
const int _kInvalidIndex = BLBitSetConstants.kInvalidIndex;
const int _kRangeMask = BLBitSetConstants.kRangeMask;
const int _kSegmentWordCount = BLBitSetConstants.kSegmentWordCount;
const int _kSSOWordCount = 2;
const int _kLastWord = 0xFFFFFFFF ~/ 32;
const int _kSSOLastWord = _kLastWord - _kSSOWordCount + 1;
const int _kSegmentBitCount = _kSegmentWordCount * 32;
const int _kSegmentBitMask = _kSegmentBitCount - 1;
const int _kStride = kBitSetSegmentStride;

const int _kInitialImplSize = 128;
const int _kImplHeaderSize = 8; // sizeof(BLBitSetImpl)
const int _kSegmentSize = 20; // sizeof(BLBitSetSegment)

const int _kSSODenseSignature =
    BLObjectInfoBits.kMFlag | (BLObjectType.kBitSet << BLObjectInfoShift.kType);
const int _kSSOEmptySignature = _kSSODenseSignature | BLObjectInfoBits.kRFlag;

/// `BLBitSetImpl`.
final class BLBitSetImpl extends BLObjectImpl {
  int segmentCount = 0;
  int segmentCapacity = 0;

  /// `segment_data()` - [segmentCapacity] segments of [kBitSetSegmentStride]
  /// words.
  final Uint32List segmentData;

  BLBitSetImpl(int capacity)
      : segmentCapacity = capacity,
        segmentData = Uint32List(capacity * _kStride);
}

/// `BLBitSetData` - segments of a BitSet ([segmentData] is either the impl's
/// segment storage or [ssoSegments]).
final class BLBitSetData {
  Uint32List segmentData = _emptySegments;
  int segmentCount = 0;
  final Uint32List ssoSegments = Uint32List(3 * _kStride);

  static final Uint32List _emptySegments = Uint32List(0);

  bool get isEmpty => segmentCount == 0;

  void reset() {
    segmentData = _emptySegments;
    segmentCount = 0;
  }

  /// `BLBitSetSegment::start_word()` of segment [i].
  int segmentStartWord(int i) => segmentData[i * _kStride] & ~_kRangeMask & _M;

  /// `BLBitSetSegment::end_word()` of segment [i].
  int segmentEndWord(int i) => _segEndWord(segmentData, i);

  /// `BLBitSetSegment::all_ones()` of segment [i].
  bool segmentAllOnes(int i) => _segAllOnes(segmentData, i);

  /// `BLBitSetSegment::word_at(index)` of segment [i].
  int segmentWordAt(int i, int index) => segmentData[i * _kStride + 1 + index];
}

// bl::BitSet - Segment Accessors
// ==============================

@pragma('vm:prefer-inline')
bool _segAllOnes(Uint32List b, int i) => (b[i * _kStride] & _kRangeMask) != 0;

@pragma('vm:prefer-inline')
int _segRangeStartWord(Uint32List b, int i) => b[i * _kStride] & 0x7FFFFFFF;

@pragma('vm:prefer-inline')
int _segRangeEndWord(Uint32List b, int i) => b[i * _kStride + 1];

@pragma('vm:prefer-inline')
int _segDenseStartWord(Uint32List b, int i) => b[i * _kStride];

@pragma('vm:prefer-inline')
int _segDenseEndWord(Uint32List b, int i) =>
    (b[i * _kStride] + _kSegmentWordCount) & _M;

@pragma('vm:prefer-inline')
int _segStartWord(Uint32List b, int i) => b[i * _kStride] & 0x7FFFFFFF;

@pragma('vm:prefer-inline')
int _segStartBit(Uint32List b, int i) => (b[i * _kStride] * 32) & _M;

@pragma('vm:prefer-inline')
int _segEndWord(Uint32List b, int i) {
  final int o = i * _kStride;
  return (b[o] & _kRangeMask) != 0
      ? b[o + 1]
      : (b[o] + _kSegmentWordCount) & _M;
}

@pragma('vm:prefer-inline')
int _segLastBit(Uint32List b, int i) => (_segEndWord(b, i) * 32 - 1) & _M;

@pragma('vm:prefer-inline')
int _segDataOffset(int i) => i * _kStride + 1;

void _copySegments(
    Uint32List dst, int dstIndex, Uint32List src, int srcIndex, int count) {
  if (count == 0) return;
  dst.setRange(dstIndex * _kStride, (dstIndex + count) * _kStride, src,
      srcIndex * _kStride);
}

// bl::BitSet - Bit/Word Utilities
// ===============================

int _bitIndexOf(int wordIndex) => (wordIndex * 32) & _M;
int _wordIndexOf(int bitIndex) => bitIndex >>> 5;

int _alignBitDownToSegment(int bitIndex) => bitIndex & ~_kSegmentBitMask & _M;
int _alignWordDownToSegment(int wordIndex) =>
    wordIndex & ~(_kSegmentWordCount - 1) & _M;
int _alignWordUpToSegment(int wordIndex) =>
    (wordIndex + (_kSegmentWordCount - 1)) & ~(_kSegmentWordCount - 1) & _M;

bool _isBitAlignedToSegment(int bitIndex) => (bitIndex & _kSegmentBitMask) == 0;

int _min(int a, int b) => b < a ? b : a;
int _max(int a, int b) => a < b ? b : a;

// bl::BitSet - Range
// ==================

bool _rangeHasIndex(int start, int end, int index) =>
    ((index - start) & _M) < ((end - start) & _M);

// bl::BitSet - PopCount
// =====================

int _bitCount(Uint32List data, int offset, int n) {
  int count = 0;
  for (int i = 0; i < n; i++) {
    final int w = data[offset + i];
    if (w != 0) count += IntOps.popCount32(w);
  }
  return count;
}

// bl::BitSet - Inserters
// ======================

/// `StaticSegmentInserter<N>`.
final class _StaticSegmentInserter {
  final Uint32List segments;
  int count = 0;

  _StaticSegmentInserter(int n) : segments = Uint32List(n * _kStride);

  /// Index of the current segment in [segments].
  int get current => count;

  int get prev {
    assert(count > 0);
    return count - 1;
  }

  bool get isEmpty => count == 0;

  void advance() => count++;
}

/// `DynamicSegmentInserter`.
final class _DynamicSegmentInserter {
  Uint32List segments = Uint32List(0);
  int base = 0;
  int index = 0;
  int capacity = 0;

  void reset(Uint32List segmentBuffer, int segmentBase, int cap) {
    segments = segmentBuffer;
    base = segmentBase;
    index = 0;
    capacity = cap;
  }

  /// Segment index of the current segment in [segments].
  int get current {
    assert(index < capacity);
    return base + index;
  }

  bool get isEmpty => index == 0;

  void advance() {
    assert(index != capacity);
    index++;
  }
}

// bl::BitSet - Data Analysis
// ==========================

const int _kPdaDense = 0;
const int _kPdaRange = 1;
const int _kPdaEmpty = 2;

/// `PreciseDataAnalysis`.
final class _PDA {
  int type = _kPdaEmpty;
  int start = 0;
  int end = 0;

  bool get isEmpty => type == _kPdaEmpty;
  bool get isDense => type == _kPdaDense;
  bool get isRange => type == _kPdaRange;
}

_PDA _preciseDataAnalysis(
    int startWord, Uint32List data, int offset, int wordCount) {
  const ParametrizedBitOps ops = bitSetOps;
  assert(wordCount > 0);

  final _PDA out = _PDA();
  int i = 0;
  int n = wordCount;

  while (data[offset + i] == 0) {
    if (++i == wordCount) return out;
  }

  while (data[offset + --n] == 0) {}

  final int startZeros = ops.countZerosFromStart(data[offset + i]);
  final int endZeros = ops.countZerosFromEnd(data[offset + n]);

  out.start = (_bitIndexOf(startWord + i) + startZeros) & _M;
  out.end = (_bitIndexOf(startWord + n) + 32 - endZeros) & _M;

  // Single word case.
  if (i == n) {
    final int mask = ops.shiftToEnd(
        ops.nonZeroStartMask(32 - (startZeros + endZeros)), startZeros);
    out.type = data[offset + i] == mask ? _kPdaRange : _kPdaDense;
    return out;
  }

  int type = _kPdaRange;

  // Multiple word cases - checks both start & end words and verifies that all
  // words in between have only ones.
  if (data[offset + i] != ops.nonZeroEndMask(32 - startZeros) ||
      data[offset + n] != ops.nonZeroStartMask(32 - endZeros)) {
    type = _kPdaDense;
  } else {
    while (++i != n) {
      if (data[offset + i] != _M) {
        type = _kPdaDense;
        break;
      }
    }
  }

  out.type = type;
  return out;
}

// bl::BitSet - SSO Range/Dense - Init
// ===================================

BLResult _initSsoEmpty(BLObjectCore self) {
  self.d.initStatic(const BLObjectInfo(_kSSOEmptySignature));
  return BLResultCode.kSuccess;
}

BLResult _initSsoRange(BLObjectCore self, int startBit, int endBit) {
  self.d.initStatic(const BLObjectInfo(_kSSOEmptySignature));
  return _setSsoRange(self, startBit, endBit);
}

BLResult _setSsoRangeStart(BLObjectCore self, int value) {
  self.d.u32[0] = value;
  return BLResultCode.kSuccess;
}

BLResult _setSsoRangeEnd(BLObjectCore self, int value) {
  self.d.u32[1] = value;
  return BLResultCode.kSuccess;
}

BLResult _setSsoRange(BLObjectCore self, int startBit, int endBit) {
  self.d.u32[0] = startBit;
  self.d.u32[1] = endBit;
  return BLResultCode.kSuccess;
}

bool _isSsoEmpty(BLObjectCore self) => (self.d.u32[0] | self.d.u32[1]) == 0;

int _getSsoWordIndex(BLObjectCore self) => self.d.u32[2];

int _getSsoWordCountFromData(Uint32List data, int n) {
  while (n != 0 && data[n - 1] == 0) {
    n--;
  }
  return n;
}

BLResult _initSsoDense(BLObjectCore self, int wordIndex) {
  assert(wordIndex <= _kSSOLastWord);
  self.d.initStatic(const BLObjectInfo(_kSSODenseSignature));
  self.d.u32[2] = wordIndex;
  return BLResultCode.kSuccess;
}

BLResult _initSsoDenseWithData(
    BLObjectCore self, int wordIndex, List<int> data, int offset, int n) {
  assert(n > 0 && n <= _kSSOWordCount);
  _initSsoDense(self, wordIndex);
  for (int i = 0; i < n; i++) {
    self.d.u32[i] = data[offset + i];
  }
  return BLResultCode.kSuccess;
}

// SSODenseInfo (start word, word count)
int _infoStartBit(int wordIndex) => (wordIndex * 32) & _M;
int _infoLastBit(int wordIndex, int wordCount) =>
    ((wordIndex + wordCount) * 32 - 1) & _M;
bool _infoHasIndex(int wordIndex, int wordCount, int index) =>
    (((index >>> 5) - wordIndex) & _M) < wordCount;

// bl::BitSet - SSO Dense - Chop
// =============================

/// `chop_sso_dense_data()` - returns the word count of the result (the start
/// word is the SSO word index).
int _chopSsoDenseData(
    BLObjectCore self, Uint32List dst, int startBit, int endBit) {
  final int wordIndex = _getSsoWordIndex(self);
  const int wordCount = _kSSOWordCount;

  final int firstBit = _max(startBit, _infoStartBit(wordIndex));
  final int lastBit =
      _min((endBit - 1) & _M, _infoLastBit(wordIndex, wordCount));

  if (firstBit > lastBit) return 0;

  for (int i = 0; i < _kSSOWordCount; i++) {
    dst[i] = 0;
  }
  bitSetOps.bitArrayFill(
      dst, firstBit - _infoStartBit(wordIndex), lastBit - firstBit + 1);
  for (int i = 0; i < _kSSOWordCount; i++) {
    dst[i] &= self.d.u32[i];
  }
  return wordCount;
}

// bl::BitSet - Dynamic - Capacity
// ===============================

int _capacityFromImplSize(int implSize) =>
    (implSize - _kImplHeaderSize) ~/ _kSegmentSize;

int _implSizeFromCapacity(int capacity) =>
    _kImplHeaderSize + capacity * _kSegmentSize;

int _alignImplSizeToMinimum(int implSize) => _max(implSize, _kInitialImplSize);

int _expandImplSize(int implSize) =>
    _alignImplSizeToMinimum(blObjectExpandImplSize(implSize));

BLBitSetImpl _getImpl(BLObjectCore self) => self.d.impl! as BLBitSetImpl;

bool _isImplMutable(BLBitSetImpl impl) => ObjectInternal.isImplMutable(impl);

BLResult _releaseImpl(BLBitSetImpl impl) =>
    ObjectInternal.derefImplAndTestForce(impl)
        ? ObjectInternal.freeImpl(impl)
        : BLResultCode.kSuccess;

BLResult _retainInstance(BLObjectCore self, [int n = 1]) =>
    ObjectInternal.retainInstance(self, n);

BLResult _releaseInstance(BLObjectCore self) => self.d.isRefCountedObject
    ? _releaseImpl(_getImpl(self))
    : BLResultCode.kSuccess;

BLResult _replaceInstance(BLObjectCore self, BLObjectCore other) {
  final BLObjectImpl? impl = self.d.impl;
  final BLObjectInfo info = self.d.info;
  self.d.copyFrom(other.d);
  return info.isRefCountedObject
      ? _releaseImpl(impl! as BLBitSetImpl)
      : BLResultCode.kSuccess;
}

// bl::BitSet - Dynamic - Init
// ===========================

BLResult _initDynamic(BLObjectCore self, int implSize) {
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kBitSet);
  if (implSize > blObjectImplMaxSize) {
    return blMakeError(BLResultCode.kErrorOutOfMemory);
  }
  final BLBitSetImpl impl = BLBitSetImpl(_capacityFromImplSize(implSize));
  final BLResult r = blObjectAllocImpl(self, info.bits, impl, implSize);
  if (r != BLResultCode.kSuccess) return r;
  impl.segmentCount = 0;
  return BLResultCode.kSuccess;
}

BLResult _initDynamicWithData(
    BLObjectCore self, int implSize, Uint32List segmentData, int segmentCount) {
  final BLResult r = _initDynamic(self, implSize);
  if (r != BLResultCode.kSuccess) return r;
  final BLBitSetImpl impl = _getImpl(self);
  impl.segmentCount = segmentCount;
  _copySegments(impl.segmentData, 0, segmentData, 0, segmentCount);
  return BLResultCode.kSuccess;
}

// bl::BitSet - Dynamic - Cached Cardinality
// =========================================

int _getCachedCardinality(BLObjectCore self) => self.d.u32[2];

BLResult _resetCachedCardinality(BLObjectCore self) {
  self.d.u32[2] = 0;
  return BLResultCode.kSuccess;
}

void _updateCachedCardinality(BLObjectCore self, int cardinality) {
  self.d.u32[2] = cardinality;
}

// bl::BitSet - Dynamic - Segment Utilities
// ========================================

/// `bl::lower_bound(segment_data, segment_count, SegmentWordIndex{index})`
/// where `segment < SegmentWordIndex` is `segment.end_word() <= index`.
int _lowerBoundSegment(Uint32List b, int base, int size, int wordIndex) {
  int index = 0;
  while (size != 0) {
    final int half = size >>> 1;
    int middle = index + half;
    final bool lt = _segEndWord(b, base + middle) <= wordIndex;

    size -= half + (lt ? 1 : 0);
    middle++;

    if (lt) {
      index = middle;
    } else {
      size = half;
    }
  }
  return index;
}

bool _hasSegmentWordIndex(Uint32List b, int i, int wordIndex) =>
    _rangeHasIndex(_segStartWord(b, i), _segEndWord(b, i), wordIndex);

bool _hasSegmentBitIndex(Uint32List b, int i, int bitIndex) =>
    _rangeHasIndex(_segStartWord(b, i), _segEndWord(b, i), bitIndex >>> 5);

void _initDenseSegment(Uint32List b, int i, int startWord) {
  final int o = i * _kStride;
  b[o] = startWord;
  b[o + 1] = 0;
  b[o + 2] = 0;
  b[o + 3] = 0;
  b[o + 4] = 0;
}

void _initDenseSegmentWithData(
    Uint32List b, int i, int startWord, List<int> wordData, int wordOffset) {
  final int o = i * _kStride;
  b[o] = startWord;
  b[o + 1] = wordData[wordOffset];
  b[o + 2] = wordData[wordOffset + 1];
  b[o + 3] = wordData[wordOffset + 2];
  b[o + 4] = wordData[wordOffset + 3];
}

void _initDenseSegmentWithRange(
    Uint32List b, int i, int startBit, int rangeSize) {
  final int startWord = _wordIndexOf(_alignBitDownToSegment(startBit));
  _initDenseSegment(b, i, startWord);
  bitSetOps.bitArrayFill(
      b, startBit & _kSegmentBitMask, rangeSize, _segDataOffset(i));
}

void _initDenseSegmentWithOnes(Uint32List b, int i, int startWord) {
  final int o = i * _kStride;
  b[o] = startWord;
  b[o + 1] = _M;
  b[o + 2] = _M;
  b[o + 3] = _M;
  b[o + 4] = _M;
}

void _initRangeSegment(Uint32List b, int i, int startWord, int endWord) {
  final int nWords = (endWord - startWord) & _M;
  final int filler = nWords < _kSegmentWordCount * 2 ? _M : 0;

  final int o = i * _kStride;
  b[o] = startWord | (~filler & _kRangeMask);
  b[o + 1] = filler | endWord;
  b[o + 2] = filler;
  b[o + 3] = filler;
  b[o + 4] = filler;
}

bool _isSegmentDataZero(List<int> w, int o) =>
    (w[o] | w[o + 1] | w[o + 2] | w[o + 3]) == 0;

bool _isSegmentDataFilled(List<int> w, int o) =>
    (w[o] & w[o + 1] & w[o + 2] & w[o + 3]) == _M;

void _addSegmentBit(Uint32List b, int i, int bitIndex) {
  assert(_hasSegmentBitIndex(b, i, bitIndex));
  final int bit = bitIndex & _kSegmentBitMask;
  final int o = _segDataOffset(i) + (bit >>> 5);
  b[o] |= 0x80000000 >>> (bit & 31);
}

void _addSegmentRange(Uint32List b, int i, int startBit, int count) {
  assert(count > 0);
  bitSetOps.bitArrayFill(
      b, startBit & _kSegmentBitMask, count, _segDataOffset(i));
}

void _clearSegmentBit(Uint32List b, int i, int bitIndex) {
  assert(_hasSegmentBitIndex(b, i, bitIndex));
  final int bit = bitIndex & _kSegmentBitMask;
  final int o = _segDataOffset(i) + (bit >>> 5);
  b[o] &= ~(0x80000000 >>> (bit & 31));
}

bool _testSegmentBit(Uint32List b, int i, int bitIndex) {
  assert(_hasSegmentBitIndex(b, i, bitIndex));
  final int bit = bitIndex & _kSegmentBitMask;
  return (b[_segDataOffset(i) + (bit >>> 5)] & (0x80000000 >>> (bit & 31))) !=
      0;
}

// bl::BitSet - Dynamic - SegmentIterator
// ======================================

final class _SegmentIterator {
  final Uint32List b;
  int segmentPtr;
  final int segmentEnd;

  int curWord = 0;
  int endWord = 0;

  _SegmentIterator(this.b, int segmentCount)
      : segmentPtr = 0,
        segmentEnd = segmentCount {
    curWord = segmentPtr != segmentEnd ? _segStartWord(b, 0) : _kInvalidIndex;
    endWord = segmentPtr != segmentEnd ? _segEndWord(b, 0) : _kInvalidIndex;
  }

  bool get valid => segmentPtr != segmentEnd;

  int wordAt(int index) {
    assert(valid);
    return b[segmentPtr * _kStride + 1 + index];
  }

  int get startWord => _segStartWord(b, segmentPtr);

  int get end => _segEndWord(b, segmentPtr);

  bool get allOnes => _segAllOnes(b, segmentPtr);

  void advanceTo(int indexWord) {
    assert(valid);
    curWord = indexWord;
    if (curWord == endWord) advanceSegment();
  }

  void advanceSegment() {
    assert(valid);
    segmentPtr++;
    curWord = segmentPtr != segmentEnd
        ? _segStartWord(b, segmentPtr)
        : _kInvalidIndex;
    endWord =
        segmentPtr != segmentEnd ? _segEndWord(b, segmentPtr) : _kInvalidIndex;
  }
}

// bl::BitSet - Dynamic - Chop Segments
// ====================================

final class _ChoppedSegments {
  final List<int> middleIndex = <int>[0, 0];
  final List<int> extraCount = <int>[0, 0];

  // 4 segments should be enough, but... let's have 2 more.
  final Uint32List extraData = Uint32List(6 * _kStride);

  void reset() {
    middleIndex[0] = 0;
    middleIndex[1] = 0;
    extraCount[0] = 0;
    extraCount[1] = 0;
  }

  bool get isEmpty => finalCount == 0;
  bool get hasMiddleSegments => middleIndex[1] > middleIndex[0];

  int get middleIdx => middleIndex[0];
  int get middleCount => middleIndex[1] - middleIndex[0];

  int get leadingCount => extraCount[0];
  int get trailingCount => extraCount[1];

  int get finalCount => middleCount + leadingCount + trailingCount;

  /// Segment index of the trailing data in [extraData].
  int get trailingIndex => extraCount[0];
}

void _chopSegments(Uint32List segmentData, int segmentCount, int startBit,
    int endBit, _ChoppedSegments out) {
  int bitIndex = startBit;
  final int lastBit = (endBit - 1) & _M;
  final int alignedEndWord = _wordIndexOf(_alignBitDownToSegment(endBit));

  int middleIndex = 0;
  int extraIndex = 0;
  int prevExtraIndex = 0;

  // Initially we want to find segment for the initial bit and in the second
  // iteration for the end bit.
  int findBitIndex = bitIndex;

  out.reset();
  final Uint32List extra = out.extraData;

  for (int i = 0; i < 2; i++) {
    middleIndex += _lowerBoundSegment(segmentData, middleIndex,
        segmentCount - middleIndex, _wordIndexOf(findBitIndex));
    if (middleIndex >= segmentCount) {
      out.middleIndex[i] = middleIndex;
      break;
    }

    // Either an overlapping segment or a segment immediately after bit_index.
    final int segment = middleIndex;

    // Normalize bit_index to start at the segment boundary if it was lower.
    bitIndex = _max(bitIndex, _segStartBit(segmentData, segment));

    // If the segment overlaps, process it.
    if (bitIndex < endBit &&
        _hasSegmentBitIndex(segmentData, segment, bitIndex)) {
      // Skip this segment if this is a leading index.
      middleIndex += 1 - i;

      // The worst case is splitting up a range segment into 3 segments.
      if (_segAllOnes(segmentData, segment)) {
        // Not a loop, just to be able to skip outside.
        do {
          // Leading segment.
          if (!_isBitAlignedToSegment(bitIndex)) {
            final int leadingSegment = extraIndex++;

            final int rangeSize = _min(endBit - bitIndex,
                _kSegmentBitCount - (bitIndex & _kSegmentBitMask));
            _initDenseSegmentWithRange(
                extra, leadingSegment, bitIndex, rangeSize);

            bitIndex += rangeSize;
            if (bitIndex >= endBit) break;
          }

          // Middle segment - at this point it's guaranteed that `bit_index`
          // is aligned to a segment boundary.
          final int middleWordCount =
              (_min(alignedEndWord, _segRangeEndWord(segmentData, segment)) -
                      _wordIndexOf(bitIndex)) &
                  _M;
          if (middleWordCount >= _kSegmentWordCount) {
            final int middleSegment = extraIndex++;
            final int wordIndex = _wordIndexOf(bitIndex);

            if (middleWordCount >= _kSegmentWordCount * 2) {
              _initRangeSegment(
                  extra, middleSegment, wordIndex, wordIndex + middleWordCount);
            } else {
              _initDenseSegmentWithOnes(extra, middleSegment, wordIndex);
            }

            bitIndex = (bitIndex + middleWordCount * 32) & _M;
            if (bitIndex >= endBit) break;
          }

          // Trailing segment - bit_index is aligned to a segment boundary -
          // end_index is not.
          if (bitIndex <= _segLastBit(segmentData, segment)) {
            final int trailingSegment = extraIndex++;

            final int rangeSize =
                _min(lastBit, _segLastBit(segmentData, segment)) - bitIndex + 1;
            _initDenseSegmentWithRange(
                extra, trailingSegment, bitIndex, rangeSize);
            bitIndex += rangeSize;
          }
        } while (false);
      } else {
        // Dense segment - easy case, just create a small dense segment with
        // range, and combine it with this segment.
        final int rangeSize = _min(endBit - bitIndex,
            _kSegmentBitCount - (bitIndex & _kSegmentBitMask));

        final int extraSegment = extraIndex++;
        _initDenseSegmentWithRange(extra, extraSegment, bitIndex, rangeSize);

        final int eo = _segDataOffset(extraSegment);
        final int so = _segDataOffset(segment);
        for (int k = 0; k < _kSegmentWordCount; k++) {
          extra[eo + k] &= segmentData[so + k];
        }
        bitIndex += rangeSize;
      }
    }

    out.middleIndex[i] = middleIndex;
    out.extraCount[i] = extraIndex - prevExtraIndex;

    findBitIndex = endBit;
    prevExtraIndex = extraIndex;

    if (bitIndex >= endBit) break;
  }

  // Normalize middle indexes to make it easier to count the number of middle
  // segments.
  if (out.middleIndex[1] < out.middleIndex[0]) {
    out.middleIndex[1] = out.middleIndex[0];
  }
}

// bl::BitSet - Dynamic - Test Operations
// ======================================

const int _kOpEquals = 0;
const int _kOpCompare = 1;
const int _kOpSubsumes = 2;
const int _kOpIntersects = 3;

/// `test_op<Op>()` - the four test operators of upstream are selected by
/// [op]; the result is `1`/`0` for the boolean ones and `-1/0/1` for compare.
int _testOp(Uint32List aSegmentData, int aSegmentCount, Uint32List bSegmentData,
    int bSegmentCount, int op) {
  const int k0 = 0;
  const int k1 = _M;

  final bool kSkipA0 = op == _kOpIntersects;
  final bool kSkipA1 = op == _kOpSubsumes;
  final bool kSkipB0 = op == _kOpSubsumes || op == _kOpIntersects;
  const bool kSkipB1 = false;

  bool shouldTerminate(int a, int b) {
    switch (op) {
      case _kOpEquals:
      case _kOpCompare:
        return a != b;
      case _kOpSubsumes:
        return (a & b) != b;
      default:
        return (a & b) != 0;
    }
  }

  int makeResult(int a, int b) {
    switch (op) {
      case _kOpEquals:
        return 0;
      case _kOpCompare:
        return bitSetOps.compare(a, b);
      case _kOpSubsumes:
        return 0;
      default:
        return 1;
    }
  }

  final int makeResultEnd = op == _kOpEquals || op == _kOpSubsumes ? 1 : 0;

  final _SegmentIterator aIter = _SegmentIterator(aSegmentData, aSegmentCount);
  final _SegmentIterator bIter = _SegmentIterator(bSegmentData, bSegmentCount);

  for (;;) {
    if (aIter.curWord == bIter.curWord) {
      // End of bit-data.
      if (aIter.curWord == _kInvalidIndex) return makeResultEnd;

      final int abEndWord = _min(aIter.endWord, bIter.endWord);
      if (aIter.allOnes) {
        if (bIter.allOnes) {
          // 'A' is all ones and 'B' is all ones.
          if (!kSkipA1 && !kSkipB1) {
            if (shouldTerminate(k1, k1)) return makeResult(k1, k1);
          }

          bIter.advanceTo(abEndWord);
        } else {
          // 'A' is all ones and 'B' has bit-data.
          if (!kSkipA1) {
            for (int i = 0; i < _kSegmentWordCount; i++) {
              if (shouldTerminate(k1, bIter.wordAt(i))) {
                return makeResult(k1, bIter.wordAt(i));
              }
            }
          }

          bIter.advanceSegment();
        }

        aIter.advanceTo(abEndWord);
      } else {
        if (bIter.allOnes) {
          // 'A' has bit-data and 'B' is all ones.
          if (!kSkipB1) {
            for (int i = 0; i < _kSegmentWordCount; i++) {
              if (shouldTerminate(aIter.wordAt(i), k1)) {
                return makeResult(aIter.wordAt(i), k1);
              }
            }
          }

          bIter.advanceTo(abEndWord);
        } else {
          // Both 'A' and 'B' have bit-data.
          for (int i = 0; i < _kSegmentWordCount; i++) {
            if (shouldTerminate(aIter.wordAt(i), bIter.wordAt(i))) {
              return makeResult(aIter.wordAt(i), bIter.wordAt(i));
            }
          }

          bIter.advanceSegment();
        }

        aIter.advanceSegment();
      }
    } else if (aIter.curWord < bIter.curWord) {
      // 'A' is not at the end and 'B' is all zeros until `ab_end_word`.
      assert(aIter.valid);
      final int abEndWord = _min(aIter.end, bIter.curWord);

      if (!kSkipB0) {
        if (aIter.allOnes) {
          // 'A' is all ones and 'B' is all zeros.
          if (shouldTerminate(k1, k0)) return makeResult(k1, k0);
        } else {
          // 'A' has bit-data and 'B' is all zeros.
          for (int i = 0; i < _kSegmentWordCount; i++) {
            if (shouldTerminate(aIter.wordAt(i), k0)) {
              return makeResult(aIter.wordAt(i), k0);
            }
          }
        }
      }

      aIter.advanceTo(abEndWord);
    } else {
      // 'A' is all zeros until `ab_end_word` and 'B' is not at the end.
      assert(bIter.valid);
      final int abEndWord = _min(bIter.end, aIter.curWord);

      if (!kSkipA0) {
        if (bIter.allOnes) {
          if (shouldTerminate(k0, k1)) return makeResult(k0, k1);
        } else {
          for (int i = 0; i < _kSegmentWordCount; i++) {
            if (shouldTerminate(k0, bIter.wordAt(i))) {
              return makeResult(k0, bIter.wordAt(i));
            }
          }
        }
      }

      bIter.advanceTo(abEndWord);
    }
  }
}

// bl::BitSet - Dynamic - Segments From Range
// ==========================================

int _segmentCountFromRange(int startBit, int endBit) {
  final int lastBit = (endBit - 1) & _M;

  final int startSegmentId = startBit ~/ _kSegmentBitCount;
  final int lastSegmentId = lastBit ~/ _kSegmentBitCount;

  final int maxSegments = _min(lastSegmentId - startSegmentId + 1, 3);
  int collapsed = (_isBitAlignedToSegment(startBit) ? 1 : 0) +
      (_isBitAlignedToSegment(endBit) ? 1 : 0);

  if (collapsed >= maxSegments) collapsed = maxSegments - 1;

  return maxSegments - collapsed;
}

int _initSegmentsFromRange(Uint32List dst, int startBit, int endBit) {
  int n = 0;
  int remain = (endBit - startBit) & _M;

  if (!_isBitAlignedToSegment(startBit) ||
      (startBit & ~_kSegmentBitMask & _M) ==
          (((endBit - 1) & _M) & ~_kSegmentBitMask & _M)) {
    final int segmentBitIndex = startBit & _kSegmentBitMask;
    final int size = _min(remain, _kSegmentBitCount - segmentBitIndex);

    _initDenseSegmentWithRange(dst, n++, startBit, size);
    remain -= size;
    startBit = (startBit + size) & _M;

    if (remain == 0) return n;
  }

  if (remain >= _kSegmentBitCount) {
    final int size = remain & ~_kSegmentBitMask;
    _initRangeSegment(
        dst, n, _wordIndexOf(startBit), _wordIndexOf((startBit + size) & _M));

    n++;
    remain &= _kSegmentBitMask;
    startBit = (startBit + size) & _M;
  }

  if (remain != 0) _initDenseSegmentWithRange(dst, n++, startBit, remain);

  return n;
}

int _initSegmentsFromDenseData(
    Uint32List dst, int startWord, List<int> words, int wordOffset, int count) {
  final int firstSegmentId = startWord ~/ _kSegmentWordCount;
  final int lastSegmentId = (startWord + count - 1) ~/ _kSegmentWordCount;
  int wordIndex = startWord;
  int seg = 0;

  for (int segmentId = firstSegmentId;
      segmentId <= lastSegmentId;
      segmentId++) {
    final int segmentStartWord = segmentId * _kSegmentWordCount;
    int i = wordIndex % _kSegmentWordCount;
    int n = _min(_kSegmentWordCount - i, count);

    _initDenseSegment(dst, seg, segmentStartWord);
    count -= n;
    wordIndex += n;

    n += i;
    final int o = _segDataOffset(seg);
    do {
      dst[o + i] = words[wordOffset++];
    } while (++i != n);
    seg++;
  }

  return lastSegmentId - firstSegmentId + 1;
}

int _makeSegmentsFromSsoBitSet(Uint32List dst, BLObjectCore self) {
  assert(self.d.sso);

  if (self.d.isBitSetRange) {
    return _initSegmentsFromRange(dst, self.d.u32[0], self.d.u32[1]);
  } else {
    return _initSegmentsFromDenseData(
        dst, _getSsoWordIndex(self), self.d.u32, 0, _kSSOWordCount);
  }
}

// bl::BitSet - Dynamic - WordData to Segments
// ===========================================

final class _WordDataAnalysis {
  final int segmentCount;
  final int zeroSegmentCount;
  const _WordDataAnalysis(this.segmentCount, this.zeroSegmentCount);
}

_WordDataAnalysis _analyzeWordDataForAssignment(
    int startWord, List<int> wordData, int wo, int wordCount) {
  assert(wordCount > 0);
  assert(wordData[wo] != 0);
  assert(wordData[wo + wordCount - 1] != 0);

  int zeroCount = 0;
  int insertCount = 0;

  // If a leading word doesn't start on a segment boundary, then count it as
  // an entire segment.
  final int leadingAlignmentOffset =
      startWord - _alignWordDownToSegment(startWord);
  if (leadingAlignmentOffset != 0) {
    insertCount++;

    final int leadingAlignmentWordsUsed =
        _kSegmentWordCount - leadingAlignmentOffset;
    if (leadingAlignmentWordsUsed >= wordCount) {
      return _WordDataAnalysis(insertCount, zeroCount);
    }

    wo += leadingAlignmentWordsUsed;
    wordCount -= leadingAlignmentWordsUsed;
  }

  // If a trailing segment doesn't end on a segment boundary, count it as an
  // entire segment too.
  if ((wordCount & (_kSegmentWordCount - 1)) != 0) {
    insertCount++;
    wordCount &= ~(_kSegmentWordCount - 1);
  }

  // Process words that form whole segments.
  if (wordCount != 0) {
    final int end = wo + wordCount;

    do {
      final bool isZero = _isSegmentDataZero(wordData, wo);
      final bool isFull = _isSegmentDataFilled(wordData, wo);
      wo += _kSegmentWordCount;

      if (isZero) {
        zeroCount++;
        continue;
      }

      insertCount++;

      if (isFull) {
        while (wo != end && _isSegmentDataFilled(wordData, wo)) {
          wo += _kSegmentWordCount;
        }
      }
    } while (wo != end);
  }

  return _WordDataAnalysis(insertCount, zeroCount);
}

_WordDataAnalysis _analyzeWordDataForCombining(
    int startWord,
    List<int> wordData,
    int wo,
    int wordCount,
    Uint32List segmentData,
    int segmentIndex,
    int segmentCount) {
  assert(wordCount > 0);
  assert(wordData[wo] != 0);
  assert(wordData[wo + wordCount - 1] != 0);

  int wordIndex = startWord;
  int zeroCount = 0;
  int insertCount = 0;

  int seg = segmentIndex;
  final int segEnd = segmentIndex + segmentCount;

  // Process data that form a leading segment.
  final int leadingAlignmentOffset =
      wordIndex - _alignWordDownToSegment(wordIndex);
  if (leadingAlignmentOffset != 0) {
    insertCount +=
        !(seg != segEnd && _hasSegmentWordIndex(segmentData, seg, wordIndex))
            ? 1
            : 0;

    final int leadingAlignmentWordsUsed =
        _kSegmentWordCount - leadingAlignmentOffset;
    if (leadingAlignmentWordsUsed >= wordCount) {
      return _WordDataAnalysis(insertCount, zeroCount);
    }

    wo += leadingAlignmentWordsUsed;
    wordIndex += leadingAlignmentWordsUsed;
    wordCount -= leadingAlignmentWordsUsed;

    if (seg != segEnd && _segEndWord(segmentData, seg) == wordIndex) seg++;
  }

  final int trailingWordCount = wordCount & (_kSegmentWordCount - 1);
  final int wordEnd = wo + (wordCount - trailingWordCount);

  // Process words that form whole segments.
  while (wo != wordEnd) {
    if (seg != segEnd && _hasSegmentWordIndex(segmentData, seg, wordIndex)) {
      wo += _kSegmentWordCount;
      wordIndex += _kSegmentWordCount;

      if (_segEndWord(segmentData, seg) == wordIndex) seg++;
    } else {
      final bool isZero = _isSegmentDataZero(wordData, wo);
      final bool isFull = _isSegmentDataFilled(wordData, wo);

      wo += _kSegmentWordCount;
      wordIndex += _kSegmentWordCount;

      if (isZero) {
        zeroCount++;
        continue;
      }

      insertCount++;

      if (isFull) {
        int wordCheck = _M;
        if (seg != segEnd) wordCheck = _segStartWord(segmentData, seg);

        while (wordIndex < wordCheck &&
            wo != wordEnd &&
            _isSegmentDataFilled(wordData, wo)) {
          wo += _kSegmentWordCount;
          wordIndex += _kSegmentWordCount;
        }
      }
    }
  }

  // Process data that form a trailing segment.
  if (trailingWordCount != 0) {
    insertCount +=
        !(seg != segEnd && _hasSegmentWordIndex(segmentData, seg, wordIndex))
            ? 1
            : 0;
  }

  return _WordDataAnalysis(insertCount, zeroCount);
}

/// `get_range_from_analyzed_word_data()` - stores the range in
/// [rangeOut] (`[start, end]`).
bool _getRangeFromAnalyzedWordData(int startWord, List<int> wordData, int wo,
    int wordCount, List<int> rangeOut) {
  const ParametrizedBitOps ops = bitSetOps;
  assert(wordCount > 0);

  final int firstWordBits = wordData[wo];
  final int lastWordBits = wordData[wo + wordCount - 1];

  final int startZeros = ops.countZerosFromStart(firstWordBits);
  final int endZeros = ops.countZerosFromEnd(lastWordBits);

  rangeOut[0] = (_bitIndexOf(startWord) + startZeros) & _M;
  rangeOut[1] = (_bitIndexOf(startWord + wordCount - 1) + 32 - endZeros) & _M;

  // Single word case.
  if (wordCount == 1) {
    final int mask = ops.shiftToEnd(
        ops.nonZeroStartMask(32 - (startZeros + endZeros)), startZeros);
    return wordData[wo] == mask;
  }

  // Multiple word cases - first check whether the first and last words
  // describe a consecutive mask.
  if (firstWordBits != ops.nonZeroEndMask(32 - startZeros) ||
      lastWordBits != ops.nonZeroStartMask(32 - endZeros)) {
    return false;
  }

  // Now verify that all other words that form first, middle, and last
  // segment are all ones.
  final int firstWordsToCheck = _min(wordCount - 2, _kSegmentWordCount * 2 - 1);
  final int lastWordsToCheck = _min(wordCount - 2, _kSegmentWordCount - 1);

  for (int i = 0; i < firstWordsToCheck; i++) {
    if (wordData[wo + 1 + i] != _M) return false;
  }
  final int lo = wo + wordCount - 1 - lastWordsToCheck;
  for (int i = 0; i < lastWordsToCheck; i++) {
    if (wordData[lo + i] != _M) return false;
  }
  return true;
}

// bl::BitSet - Dynamic - Splice Operation
// =======================================

/// Replaces segments at the given `index` by segments defined by
/// `insertData` and `insertCount` (internal).
BLResult _spliceInternal(
    BLObjectCore self,
    Uint32List segmentData,
    int segmentCount,
    int index,
    int deleteCount,
    Uint32List insertData,
    int insertCount,
    bool canModify) {
  final int finalSegmentCount = segmentCount + insertCount - deleteCount;
  final int additionalSegmentCount = insertCount - deleteCount;

  if (canModify) {
    final BLBitSetImpl selfImpl = _getImpl(self);
    if (selfImpl.segmentCapacity >= finalSegmentCount) {
      selfImpl.segmentCount = finalSegmentCount;

      if (deleteCount != insertCount) {
        _copySegments(segmentData, index + insertCount, segmentData,
            index + deleteCount, segmentCount - index - deleteCount);
      }

      _copySegments(segmentData, index, insertData, 0, insertCount);
      return _resetCachedCardinality(self);
    }
  }

  final BLObjectCore tmp = BLObjectCore.view(self.d.clone());
  final int implSize = _expandImplSize(
      _implSizeFromCapacity(segmentCount + additionalSegmentCount));
  final BLResult r = _initDynamic(self, implSize);
  if (r != BLResultCode.kSuccess) {
    self.d.copyFrom(tmp.d);
    return r;
  }

  final BLBitSetImpl selfImpl = _getImpl(self);
  selfImpl.segmentCount = segmentCount + additionalSegmentCount;

  _copySegments(selfImpl.segmentData, 0, segmentData, 0, index);
  _copySegments(selfImpl.segmentData, index, insertData, 0, insertCount);
  _copySegments(selfImpl.segmentData, index + insertCount, segmentData,
      index + deleteCount, segmentCount - index - deleteCount);

  return _releaseInstance(tmp);
}

// bl::BitSet - API - Init & Destroy
// =================================

/// `bl_bit_set_init()`.
BLResult blBitSetInit(BLObjectCore self) => _initSsoEmpty(self);

/// `bl_bit_set_init_move()`.
BLResult blBitSetInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isBitSet);
  self.d.copyFrom(other.d);
  return _initSsoEmpty(other);
}

/// `bl_bit_set_init_weak()`.
BLResult blBitSetInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isBitSet);
  self.d.copyFrom(other.d);
  return _retainInstance(self);
}

/// `bl_bit_set_init_range()`.
BLResult blBitSetInitRange(BLObjectCore self, int startBit, int endBit) {
  final int mask = startBit < endBit ? _M : 0;
  _initSsoRange(self, startBit & mask, endBit & mask);
  return mask != 0
      ? BLResultCode.kSuccess
      : blMakeError(BLResultCode.kErrorInvalidValue);
}

/// `bl_bit_set_destroy()`.
BLResult blBitSetDestroy(BLObjectCore self) {
  assert(self.d.isBitSet);
  return _releaseInstance(self);
}

// bl::BitSet - API - Reset
// ========================

/// `bl_bit_set_reset()`.
BLResult blBitSetReset(BLObjectCore self) {
  assert(self.d.isBitSet);
  _releaseInstance(self);
  return _initSsoEmpty(self);
}

// bl::BitSet - API - Assign BitSet
// ================================

/// `bl_bit_set_assign_move()`.
BLResult blBitSetAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isBitSet);
  assert(other.d.isBitSet);
  final BLObjectCore tmp = BLObjectCore.view(other.d.clone());
  _initSsoEmpty(other);
  return _replaceInstance(self, tmp);
}

/// `bl_bit_set_assign_weak()`.
BLResult blBitSetAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isBitSet);
  assert(other.d.isBitSet);
  _retainInstance(other);
  return _replaceInstance(self, other);
}

/// `bl_bit_set_assign_deep()`.
BLResult blBitSetAssignDeep(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isBitSet);
  assert(other.d.isBitSet);

  if (other.d.sso) return _replaceInstance(self, other);

  final BLBitSetImpl otherImpl = _getImpl(other);
  final int segmentCount = otherImpl.segmentCount;

  if (segmentCount == 0) return blBitSetClear(self);

  if (!self.d.sso) {
    final BLBitSetImpl selfImpl = _getImpl(self);
    if (_isImplMutable(selfImpl) && selfImpl.segmentCapacity >= segmentCount) {
      _copySegments(
          selfImpl.segmentData, 0, otherImpl.segmentData, 0, segmentCount);
      selfImpl.segmentCount = segmentCount;
      _resetCachedCardinality(self);
      return BLResultCode.kSuccess;
    }
  }

  final BLObjectCore tmp = BLObjectCore();
  final int tmpImplSize = _implSizeFromCapacity(segmentCount);

  final BLResult r = _initDynamicWithData(
      tmp, tmpImplSize, otherImpl.segmentData, segmentCount);
  if (r != BLResultCode.kSuccess) return r;
  return _replaceInstance(self, tmp);
}

// bl::BitSet - API - Assign Range
// ===============================

/// `bl_bit_set_assign_range()`.
BLResult blBitSetAssignRange(BLObjectCore self, int startBit, int endBit) {
  assert(self.d.isBitSet);

  if (startBit >= endBit) {
    if (startBit > endBit) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    } else {
      return blBitSetClear(self);
    }
  }

  if (!self.d.sso) {
    final BLBitSetImpl selfImpl = _getImpl(self);
    if (_isImplMutable(selfImpl)) {
      final int segmentCount = _segmentCountFromRange(startBit, endBit);

      if (selfImpl.segmentCapacity >= segmentCount) {
        selfImpl.segmentCount =
            _initSegmentsFromRange(selfImpl.segmentData, startBit, endBit);
        return _resetCachedCardinality(self);
      }
    }

    // If we cannot use dynamic BitSet let's just release it and use SSO
    // Range.
    _releaseInstance(self);
  }

  return _initSsoRange(self, startBit, endBit);
}

// bl::BitSet - API - Assign Words
// ===============================

/// `normalize_word_data_params()` - [params] is `[startWord, wordOffset,
/// wordCount]` (updated in place).
BLResult _normalizeWordDataParams(List<int> params, List<int> wordData) {
  int startWord = params[0];
  int wo = params[1];
  final int wordCount = params[2];

  if (startWord > _kLastWord) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  if (wordCount >= _kLastWord + 1 - startWord) {
    if (wordCount > _kLastWord + 1 - startWord) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }

    // Make sure the last word doesn't have the last bit set. This bit is not
    // indexable, so refuse it.
    if (wordCount > 0 && (wordData[wo + wordCount - 1] & 1) != 0) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
  }

  // Skip zero words from the beginning and from the end.
  int end = wo + wordCount;

  while (wo != end && wordData[wo] == 0) {
    wo++;
    startWord++;
  }

  while (wo != end && wordData[end - 1] == 0) {
    end--;
  }

  params[0] = startWord;
  params[1] = wo;
  params[2] = end - wo;
  return BLResultCode.kSuccess;
}

/// `bl_bit_set_assign_words()`.
BLResult blBitSetAssignWords(
    BLObjectCore self, int startWord, List<int> wordData, int wordCount,
    [int wordOffset = 0]) {
  assert(self.d.isBitSet);

  final List<int> params = <int>[startWord, wordOffset, wordCount];
  final BLResult nr = _normalizeWordDataParams(params, wordData);
  if (nr != BLResultCode.kSuccess) return nr;
  startWord = params[0];
  int wo = params[1];
  wordCount = params[2];

  if (wordCount == 0) return blBitSetClear(self);

  final BLObjectCore tmp = BLObjectCore();
  final int wordIndexEnd = startWord + wordCount;
  final int startWordAlignedToSegment = _alignWordDownToSegment(startWord);

  bool changedInPlace = false;
  int mutableSegmentCapacity = 0;
  Uint32List dstBuf = Uint32List(0);
  int dstSegment = 0;

  // Avoid analysis if the BitSet is dynamic, mutable, and has enough
  // capacity to hold the whole data in dense segments.
  if (!self.d.sso) {
    final BLBitSetImpl selfImpl = _getImpl(self);
    if (_isImplMutable(selfImpl)) {
      mutableSegmentCapacity = selfImpl.segmentCapacity;

      final int endWordAlignedUpToSegment =
          _alignWordUpToSegment(startWord + wordCount);
      final int worstCaseSegmentsRequirement =
          (endWordAlignedUpToSegment - startWordAlignedToSegment) ~/
              _kSegmentWordCount;

      changedInPlace = mutableSegmentCapacity >= worstCaseSegmentsRequirement;
      dstBuf = selfImpl.segmentData;
    }
  }

  if (!changedInPlace) {
    final _WordDataAnalysis analysis =
        _analyzeWordDataForAssignment(startWord, wordData, wo, wordCount);
    changedInPlace = mutableSegmentCapacity >= analysis.segmentCount;

    // A second chance or SSO attempt.
    if (!changedInPlace) {
      if (wordCount <= _kSSOWordCount) {
        final int ssoStartWord = _min(startWord, _kSSOLastWord);
        final int ssoWordOffset = startWord - ssoStartWord;

        _initSsoDense(tmp, ssoStartWord);
        for (int i = 0; i < wordCount; i++) {
          tmp.d.u32[ssoWordOffset + i] = wordData[wo + i];
        }
        return _replaceInstance(self, tmp);
      }

      // NOTE: 4 or more segments never describe a range - the maximum is 3.
      final List<int> range = <int>[0, 0];
      if (analysis.segmentCount <= 3 &&
          analysis.zeroSegmentCount == 0 &&
          _getRangeFromAnalyzedWordData(
              startWord, wordData, wo, wordCount, range)) {
        _initSsoRange(tmp, range[0], range[1]);
        return _replaceInstance(self, tmp);
      }

      // Allocate a new Impl.
      final int implSize = _implSizeFromCapacity(_max(
          analysis.segmentCount, _capacityFromImplSize(_kInitialImplSize)));
      final BLResult r = _initDynamic(tmp, implSize);
      if (r != BLResultCode.kSuccess) return r;
      dstBuf = _getImpl(tmp).segmentData;
      dstSegment = 0;
    }
  }

  {
    int wordIndex = _alignWordDownToSegment(startWord);
    final int endWordAlignedDownToSegment =
        _alignWordDownToSegment(startWord + wordCount);

    // The leading segment requires special handling if it doesn't start on a
    // segment boundary.
    if (wordIndex != startWord) {
      final int segmentWordOffset = startWord - wordIndex;
      final int segmentWordCount =
          _min(wordCount, _kSegmentWordCount - segmentWordOffset);

      _initDenseSegment(dstBuf, dstSegment, wordIndex);
      final int o = _segDataOffset(dstSegment) + segmentWordOffset;
      for (int i = 0; i < segmentWordCount; i++) {
        dstBuf[o + i] = wordData[wo + i];
      }

      dstSegment++;
      wo += segmentWordCount;
      wordIndex += _kSegmentWordCount;
    }

    // Process words that form whole segments.
    while (wordIndex < endWordAlignedDownToSegment) {
      final bool isFull = _isSegmentDataFilled(wordData, wo);
      final bool isZero = _isSegmentDataZero(wordData, wo);

      // Handle adding of Range segments.
      if (isFull) {
        int currentWordData = wo + _kSegmentWordCount;
        int segmentEndIndex = wordIndex + _kSegmentWordCount;

        while (segmentEndIndex < endWordAlignedDownToSegment &&
            _isSegmentDataFilled(wordData, currentWordData)) {
          currentWordData += _kSegmentWordCount;
          segmentEndIndex += _kSegmentWordCount;
        }

        // Only add a Range segment if the range spans across at least 2 dense
        // segments.
        if (segmentEndIndex - wordIndex > _kSegmentWordCount) {
          _initRangeSegment(dstBuf, dstSegment, wordIndex, segmentEndIndex);

          dstSegment++;
          wo = currentWordData;
          wordIndex = segmentEndIndex;
          continue;
        }
      }

      if (!isZero) {
        _initDenseSegmentWithData(dstBuf, dstSegment, wordIndex, wordData, wo);
        dstSegment++;
      }

      wo += _kSegmentWordCount;
      wordIndex += _kSegmentWordCount;
    }

    // Trailing segment requires special handling, if it doesn't end on a
    // segment boundary.
    //
    // Deviation: upstream tests `word_index != word_index_end`, which is also
    // true when all words fit the leading segment and end before its
    // boundary (`word_index` is then past `word_index_end`): it then copies
    // `uint32_t(word_index_end - word_index)` (~4G) words and crashes
    // (proven by running upstream: `assign_words(2, {0x80000000}, 1)` on a
    // mutable dynamic BitSet segfaults). The port only adds a trailing
    // segment when there are trailing words.
    if (wordIndex < wordIndexEnd) {
      _initDenseSegment(dstBuf, dstSegment, wordIndex);
      final int o = _segDataOffset(dstSegment);
      for (int i = 0; i < wordIndexEnd - wordIndex; i++) {
        dstBuf[o + i] = wordData[wo + i];
      }

      dstSegment++;
    }
  }

  if (changedInPlace) {
    final BLBitSetImpl selfImpl = _getImpl(self);
    selfImpl.segmentCount = dstSegment;
    return _resetCachedCardinality(self);
  } else {
    final BLBitSetImpl tmpImpl = _getImpl(tmp);
    tmpImpl.segmentCount = dstSegment;
    return _replaceInstance(self, tmp);
  }
}

// bl::BitSet - API - Accessors
// ============================

/// `bl_bit_set_is_empty()`.
bool blBitSetIsEmpty(BLObjectCore self) {
  assert(self.d.isBitSet);

  if (self.d.sso) return _isSsoEmpty(self);

  final int cardinality = _getCachedCardinality(self);
  if (cardinality != 0) return false;

  final BLBitSetImpl selfImpl = _getImpl(self);
  final Uint32List segmentData = selfImpl.segmentData;
  final int segmentCount = selfImpl.segmentCount;

  for (int i = 0; i < segmentCount; i++) {
    if (_segAllOnes(segmentData, i) ||
        !_isSegmentDataZero(segmentData, _segDataOffset(i))) {
      return false;
    }
  }

  return true;
}

/// `bl_bit_set_get_data()`.
BLResult blBitSetGetData(BLObjectCore self, BLBitSetData out) {
  assert(self.d.isBitSet);

  if (self.d.sso) {
    out.segmentData = out.ssoSegments;
    out.segmentCount = _makeSegmentsFromSsoBitSet(out.ssoSegments, self);
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);
    out.segmentData = selfImpl.segmentData;
    out.segmentCount = selfImpl.segmentCount;
  }

  return BLResultCode.kSuccess;
}

/// `bl_bit_set_get_segment_count()`.
int blBitSetGetSegmentCount(BLObjectCore self) {
  assert(self.d.isBitSet);

  if (self.d.sso) {
    if (self.d.isBitSetRange) {
      final int start = self.d.u32[0];
      final int end = self.d.u32[1];
      if (start >= end) {
        return 0;
      } else {
        return _segmentCountFromRange(start, end);
      }
    } else {
      final int startWord = _getSsoWordIndex(self);
      final int lastWord = startWord + _kSSOWordCount - 1;
      final int firstSegmentId = startWord ~/ _kSegmentWordCount;
      final int lastSegmentId = lastWord ~/ _kSegmentWordCount;
      return 1 + (firstSegmentId != lastSegmentId ? 1 : 0);
    }
  }

  return _getImpl(self).segmentCount;
}

/// `bl_bit_set_get_segment_capacity()`.
int blBitSetGetSegmentCapacity(BLObjectCore self) {
  assert(self.d.isBitSet);
  if (self.d.sso) return 0;
  return _getImpl(self).segmentCapacity;
}

// bl::BitSet - API - Bit Test Operations
// ======================================

/// `bl_bit_set_has_bit()`.
bool blBitSetHasBit(BLObjectCore self, int bitIndex) {
  assert(self.d.isBitSet);

  final int wordIndex = _wordIndexOf(bitIndex);

  if (self.d.sso) {
    if (self.d.isBitSetRange) {
      return _rangeHasIndex(self.d.u32[0], self.d.u32[1], bitIndex);
    }

    final int startWord = _getSsoWordIndex(self);
    if (_infoHasIndex(startWord, _kSSOWordCount, bitIndex)) {
      return bitSetOps.hasBit(self.d.u32[wordIndex - startWord], bitIndex % 32);
    } else {
      return false;
    }
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);
    final Uint32List segmentData = selfImpl.segmentData;

    final int segmentCount = selfImpl.segmentCount;
    final int segmentIndex =
        _lowerBoundSegment(segmentData, 0, segmentCount, wordIndex);

    if (segmentIndex >= segmentCount) return false;

    if (!_hasSegmentWordIndex(segmentData, segmentIndex, wordIndex)) {
      return false;
    }

    return _segAllOnes(segmentData, segmentIndex) ||
        _testSegmentBit(segmentData, segmentIndex, bitIndex);
  }
}

/// `bl_bit_set_has_bits_in_range()`.
bool blBitSetHasBitsInRange(BLObjectCore self, int startBit, int endBit) {
  assert(self.d.isBitSet);
  const ParametrizedBitOps ops = bitSetOps;

  if (startBit >= endBit) return false;

  int lastBit = endBit - 1;

  int curWord;
  int endWord;

  Uint32List segBuf;
  int segmentPtr;
  int segmentEnd;

  if (self.d.sso) {
    if (self.d.isBitSetRange) {
      final int s = _max(self.d.u32[0], startBit);
      final int e = _min(self.d.u32[1], endBit);
      return s < e;
    }

    final int infoStartWord = _getSsoWordIndex(self);
    startBit = _max(startBit, _infoStartBit(infoStartWord));
    lastBit = _min(lastBit, _infoLastBit(infoStartWord, _kSSOWordCount));

    if (startBit > lastBit) return false;

    endBit = lastBit + 1;

    curWord = _wordIndexOf(startBit);
    endWord = _wordIndexOf(lastBit) + 1;

    segBuf = Uint32List(_kStride);
    _initDenseSegment(segBuf, 0, curWord);
    final int n = infoStartWord + _kSSOWordCount - curWord;
    for (int i = 0; i < n; i++) {
      segBuf[1 + i] = self.d.u32[curWord - infoStartWord + i];
    }

    segmentPtr = 0;
    segmentEnd = 1;
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);

    curWord = _wordIndexOf(startBit);
    endWord = _wordIndexOf(lastBit) + 1;

    segBuf = selfImpl.segmentData;
    segmentPtr = 0;
    segmentEnd = selfImpl.segmentCount;
    segmentPtr += _lowerBoundSegment(segBuf, 0, selfImpl.segmentCount, curWord);

    // False if the range doesn't overlap any segment.
    if (segmentPtr == segmentEnd ||
        endWord <= _segStartWord(segBuf, segmentPtr)) {
      return false;
    }
  }

  // We handle start of the range separately as we have to construct a mask
  // that would have the start index and possibly also an end index.
  if (_hasSegmentWordIndex(segBuf, segmentPtr, curWord)) {
    if (_segAllOnes(segBuf, segmentPtr)) return true;

    final int index = startBit % 32;
    final int mask =
        ops.nonZeroStartMaskAt(_min(32 - index, endBit - startBit), index);

    if ((segBuf[_segDataOffset(segmentPtr) +
                ((curWord - _segDenseStartWord(segBuf, segmentPtr)) & _M)] &
            mask) !=
        0) {
      return true;
    }

    if (++curWord >= endWord) return false;
  }

  // It's guaranteed that if we are here the range is aligned at word boundary.
  do {
    curWord = _max(_segStartWord(segBuf, segmentPtr), curWord);
    if (curWord >= endWord) return false;

    int n = (_min(_segEndWord(segBuf, segmentPtr), endWord) - curWord) & _M;
    if (n != 0) {
      if (_segAllOnes(segBuf, segmentPtr)) return true;

      do {
        final int bits = segBuf[_segDataOffset(segmentPtr) +
            ((curWord - _segDenseStartWord(segBuf, segmentPtr)) & _M)];
        curWord++;

        if (bits != 0) {
          final int count =
              curWord != endWord ? 32 : (((endBit - 1) & _M) % 32) + 1;
          final int mask = ops.nonZeroStartMask(count);
          return (bits & mask) != 0;
        }
      } while (--n != 0);
    }
  } while (++segmentPtr < segmentEnd);

  return false;
}

// bl::BitSet - API - Subsumes & Intersects Test
// =============================================

/// `bl_bit_set_subsumes()`.
bool blBitSetSubsumes(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isBitSet);
  assert(b.d.isBitSet);

  Uint32List aSegmentData;
  Uint32List bSegmentData;
  int aSegmentCount;
  int bSegmentCount;

  if (a.d.sso) {
    aSegmentData = Uint32List(3 * _kStride);
    aSegmentCount = _makeSegmentsFromSsoBitSet(aSegmentData, a);
  } else {
    aSegmentData = _getImpl(a).segmentData;
    aSegmentCount = _getImpl(a).segmentCount;
  }

  if (b.d.sso) {
    bSegmentData = Uint32List(3 * _kStride);
    bSegmentCount = _makeSegmentsFromSsoBitSet(bSegmentData, b);
  } else {
    bSegmentData = _getImpl(b).segmentData;
    bSegmentCount = _getImpl(b).segmentCount;
  }

  return _testOp(aSegmentData, aSegmentCount, bSegmentData, bSegmentCount,
          _kOpSubsumes) !=
      0;
}

/// `bl_bit_set_intersects()`.
bool blBitSetIntersects(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isBitSet);
  assert(b.d.isBitSet);

  Uint32List aSegmentData;
  int aSegmentCount;

  // Make 'a' the SSO BitSet to make the logic simpler as the intersection is
  // commutative.
  if (b.d.sso) {
    final BLObjectCore t = a;
    a = b;
    b = t;
  }

  // Handle intersection of SSO BitSets.
  if (a.d.sso) {
    if (a.d.isBitSetRange) {
      return blBitSetHasBitsInRange(b, a.d.u32[0], a.d.u32[1]);
    }

    if (b.d.sso) {
      if (b.d.isBitSetRange) {
        return blBitSetHasBitsInRange(a, b.d.u32[0], b.d.u32[1]);
      }

      // Both 'a' and 'b' are SSO Dense representations.
      int aWordIndex = _getSsoWordIndex(a);
      int bWordIndex = _getSsoWordIndex(b);

      Uint32List aWordData = a.d.u32;
      Uint32List bWordData = b.d.u32;

      // Make `aWordIndex <= bWordIndex`.
      if (aWordIndex > bWordIndex) {
        final Uint32List td = aWordData;
        aWordData = bWordData;
        bWordData = td;
        final int ti = aWordIndex;
        aWordIndex = bWordIndex;
        bWordIndex = ti;
      }

      final int distance = bWordIndex - aWordIndex;
      if (distance >= _kSSOWordCount) return false;

      int n = _kSSOWordCount - distance;
      do {
        n--;
        if ((aWordData[distance + n] & bWordData[n]) != 0) return true;
      } while (n != 0);

      return false;
    }

    aSegmentData = Uint32List(3 * _kStride);
    aSegmentCount = _initSegmentsFromDenseData(
        aSegmentData, _getSsoWordIndex(a), a.d.u32, 0, _kSSOWordCount);
  } else {
    aSegmentData = _getImpl(a).segmentData;
    aSegmentCount = _getImpl(a).segmentCount;
  }

  final Uint32List bSegmentData = _getImpl(b).segmentData;
  final int bSegmentCount = _getImpl(b).segmentCount;

  return _testOp(aSegmentData, aSegmentCount, bSegmentData, bSegmentCount,
          _kOpIntersects) !=
      0;
}

// bl::BitSet - API - Range Query
// ==============================

/// `bl_bit_set_get_range()` - stores `[start, end]` to [out].
bool blBitSetGetRange(BLObjectCore self, List<int> out) {
  assert(self.d.isBitSet);
  const ParametrizedBitOps ops = bitSetOps;

  if (self.d.sso) {
    if (self.d.isBitSetRange) {
      out[0] = self.d.u32[0];
      out[1] = self.d.u32[1];
      return true;
    } else {
      final _PDA pa = _preciseDataAnalysis(
          _getSsoWordIndex(self), self.d.u32, 0, _kSSOWordCount);

      out[0] = pa.start;
      out[1] = pa.end;
      return !pa.isEmpty;
    }
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);
    final Uint32List b = selfImpl.segmentData;

    int segmentPtr = 0;
    int segmentEnd = selfImpl.segmentCount;

    int firstBit = 0;
    while (segmentPtr != segmentEnd) {
      if (_segAllOnes(b, segmentPtr)) {
        firstBit = _segStartBit(b, segmentPtr);
        break;
      }

      final int bit = ops.bitArrayFirstBit(
          b, _kSegmentWordCount, _segDataOffset(segmentPtr));
      if (bit >= 0) {
        firstBit = (bit + _segStartBit(b, segmentPtr)) & _M;
        break;
      }

      segmentPtr++;
    }

    if (segmentPtr == segmentEnd) {
      out[0] = 0;
      out[1] = 0;
      return false;
    }

    int lastBit = 0;
    while (segmentPtr != segmentEnd) {
      segmentEnd--;

      if (_segAllOnes(b, segmentEnd)) {
        lastBit = _segLastBit(b, segmentEnd);
        break;
      }

      final int bit = ops.bitArrayLastBit(
          b, _kSegmentWordCount, _segDataOffset(segmentEnd));
      if (bit >= 0) {
        lastBit = (bit + _segStartBit(b, segmentEnd)) & _M;
        break;
      }
      // Upstream leaves `last_bit` set to `all_ones` when no bit was found.
      lastBit = _M;
    }

    out[0] = firstBit;
    out[1] = (lastBit + 1) & _M;
    return true;
  }
}

// bl::BitSet - API - Cardinality Query
// ====================================

final class _SegmentCardinalityAggregator {
  int denseCardinalityInBits = 0;
  int rangeCardinalityInWords = 0;

  int get value => (denseCardinalityInBits + rangeCardinalityInWords * 32) & _M;

  void aggregate(Uint32List b, int i) {
    if (_segAllOnes(b, i)) {
      rangeCardinalityInWords = (rangeCardinalityInWords +
              _segRangeEndWord(b, i) -
              _segRangeStartWord(b, i)) &
          _M;
    } else {
      denseCardinalityInBits +=
          _bitCount(b, _segDataOffset(i), _kSegmentWordCount);
    }
  }

  void aggregateAll(Uint32List b, int first, int count) {
    for (int i = 0; i < count; i++) {
      aggregate(b, first + i);
    }
  }
}

/// `bl_bit_set_get_cardinality()`.
int blBitSetGetCardinality(BLObjectCore self) {
  assert(self.d.isBitSet);

  if (self.d.sso) {
    if (self.d.isBitSetRange) return (self.d.u32[1] - self.d.u32[0]) & _M;
    return _bitCount(self.d.u32, 0, _kSSOWordCount);
  }

  int cardinality = _getCachedCardinality(self);
  if (cardinality != 0) return cardinality;

  final BLBitSetImpl selfImpl = _getImpl(self);
  final _SegmentCardinalityAggregator aggregator =
      _SegmentCardinalityAggregator();

  aggregator.aggregateAll(selfImpl.segmentData, 0, selfImpl.segmentCount);
  cardinality = aggregator.value;

  _updateCachedCardinality(self, cardinality);
  return cardinality;
}

/// `bl_bit_set_get_cardinality_in_range()`.
int blBitSetGetCardinalityInRange(BLObjectCore self, int startBit, int endBit) {
  assert(self.d.isBitSet);

  if (startBit >= endBit) return 0;

  // SSO BitSet
  if (self.d.sso) {
    if (self.d.isBitSetRange) {
      final int s = _max(self.d.u32[0], startBit);
      final int e = _min(self.d.u32[1], endBit);
      return s >= e ? 0 : e - s;
    } else {
      final Uint32List tmp = Uint32List(_kSSOWordCount);
      final int wordCount = _chopSsoDenseData(self, tmp, startBit, endBit);

      if (wordCount == 0) return 0;

      return _bitCount(tmp, 0, wordCount);
    }
  }

  // Dynamic BitSet
  final BLBitSetImpl selfImpl = _getImpl(self);
  final Uint32List segmentData = selfImpl.segmentData;
  final int segmentCount = selfImpl.segmentCount;

  if (segmentCount == 0) return BLResultCode.kSuccess;

  final _ChoppedSegments chopped = _ChoppedSegments();
  _chopSegments(segmentData, segmentCount, startBit, endBit, chopped);

  if (chopped.isEmpty) return 0;

  // Use the default cardinality getter if the BitSet was not chopped at all,
  // because it's cached.
  if (chopped.middleIdx == 0 &&
      chopped.middleCount == segmentCount &&
      (chopped.leadingCount | chopped.trailingCount) == 0) {
    return blBitSetGetCardinality(self);
  }

  final _SegmentCardinalityAggregator aggregator =
      _SegmentCardinalityAggregator();
  aggregator.aggregateAll(segmentData, chopped.middleIdx, chopped.middleCount);
  aggregator.aggregateAll(
      chopped.extraData, 0, chopped.leadingCount + chopped.trailingCount);
  return aggregator.value;
}

// bl::BitSet - API - Equality & Comparison
// ========================================

/// `bl_bit_set_equals()`.
bool blBitSetEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isBitSet);
  assert(b.d.isBitSet);

  if (a.d.equals(b.d)) return true;

  Uint32List aSegmentData;
  Uint32List bSegmentData;
  int aSegmentCount;
  int bSegmentCount;

  if (a.d.sso == b.d.sso) {
    if (a.d.sso) {
      // Both 'a' and 'b' are SSO and not binary equal - if both are in the
      // same storage mode they are definitely not equal.
      if (a.d.isBitSetRange == b.d.isBitSetRange) return false;

      // One BitSet is SSO Data and the other is SSO Range - let's make 'a' to
      // be the SSO Data one.
      if (a.d.isBitSetRange) {
        final BLObjectCore t = a;
        a = b;
        b = t;
      }

      final _PDA aPA =
          _preciseDataAnalysis(_getSsoWordIndex(a), a.d.u32, 0, _kSSOWordCount);

      return aPA.isRange && aPA.start == b.d.u32[0] && aPA.end == b.d.u32[1];
    }

    // Both 'a' and 'b' are dynamic BitSets.
    final BLBitSetImpl aImpl = _getImpl(a);
    final BLBitSetImpl bImpl = _getImpl(b);

    aSegmentData = aImpl.segmentData;
    aSegmentCount = aImpl.segmentCount;

    bSegmentData = bImpl.segmentData;
    bSegmentCount = bImpl.segmentCount;
  } else {
    // One BitSet is SSO, the other isn't - make 'a' the SSO one.
    if (!a.d.sso) {
      final BLObjectCore t = a;
      a = b;
      b = t;
    }

    aSegmentData = Uint32List(3 * _kStride);
    aSegmentCount = _makeSegmentsFromSsoBitSet(aSegmentData, a);

    final BLBitSetImpl bImpl = _getImpl(b);
    bSegmentData = bImpl.segmentData;
    bSegmentCount = bImpl.segmentCount;
  }

  return _testOp(aSegmentData, aSegmentCount, bSegmentData, bSegmentCount,
          _kOpEquals) !=
      0;
}

/// `bl_bit_set_compare()`.
int blBitSetCompare(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isBitSet);
  assert(b.d.isBitSet);

  Uint32List aSegmentData;
  Uint32List bSegmentData;
  int aSegmentCount;
  int bSegmentCount;

  if (a.d.sso) {
    aSegmentData = Uint32List(3 * _kStride);
    aSegmentCount = _makeSegmentsFromSsoBitSet(aSegmentData, a);
  } else {
    aSegmentData = _getImpl(a).segmentData;
    aSegmentCount = _getImpl(a).segmentCount;
  }

  if (b.d.sso) {
    bSegmentData = Uint32List(3 * _kStride);
    bSegmentCount = _makeSegmentsFromSsoBitSet(bSegmentData, b);
  } else {
    bSegmentData = _getImpl(b).segmentData;
    bSegmentCount = _getImpl(b).segmentCount;
  }

  return _testOp(
      aSegmentData, aSegmentCount, bSegmentData, bSegmentCount, _kOpCompare);
}

// bl::BitSet - API - Data Manipulation - Clear
// ============================================

/// `bl_bit_set_clear()`.
BLResult blBitSetClear(BLObjectCore self) {
  assert(self.d.isBitSet);

  if (!self.d.sso) {
    final BLBitSetImpl selfImpl = _getImpl(self);
    if (_isImplMutable(selfImpl)) {
      selfImpl.segmentCount = 0;
      return _resetCachedCardinality(self);
    }
    _releaseInstance(self);
  }

  return _initSsoEmpty(self);
}

// bl::BitSet - API - Data Manipulation - Shrink & Optimize
// ========================================================

int _getOptimizedSegmentCount(Uint32List b, int segmentCount) {
  int optimizedSegmentCount = 0;
  int segmentPtr = 0;
  final int segmentEnd = segmentCount;

  while (segmentPtr != segmentEnd) {
    segmentPtr++;
    optimizedSegmentCount++;

    if (!_segAllOnes(b, segmentPtr - 1)) {
      final int o = _segDataOffset(segmentPtr - 1);
      final bool isZero = _isSegmentDataZero(b, o);
      final bool isFull = _isSegmentDataFilled(b, o);
      optimizedSegmentCount -= isZero ? 1 : 0;

      if (isZero || !isFull) continue;
    }

    // Range segment or Dense segment having all ones.
    int endWord = _segEndWord(b, segmentPtr - 1);
    while (segmentPtr != segmentEnd &&
        _segStartWord(b, segmentPtr) == endWord &&
        (_segAllOnes(b, segmentPtr) ||
            _isSegmentDataFilled(b, _segDataOffset(segmentPtr)))) {
      endWord = _segEndWord(b, segmentPtr);
      segmentPtr++;
    }
  }

  return optimizedSegmentCount;
}

int _copyOptimizedSegments(
    Uint32List dst, int dstIndex, Uint32List src, int srcCount) {
  int srcData = 0;
  final int srcEnd = srcCount;

  while (srcData != srcEnd) {
    final int startWord = _segStartWord(src, srcData);
    srcData++;

    if (!_segAllOnes(src, srcData - 1)) {
      final int o = _segDataOffset(srcData - 1);
      if (_isSegmentDataZero(src, o)) continue;

      if (!_isSegmentDataFilled(src, o)) {
        _initDenseSegmentWithData(dst, dstIndex++, startWord, src, o);
        continue;
      }
    }

    // Range segment or Dense segment having all ones.
    int endWord = _segEndWord(src, srcData - 1);
    while (srcData != srcEnd &&
        _segStartWord(src, srcData) == endWord &&
        (_segAllOnes(src, srcData) ||
            _isSegmentDataFilled(src, _segDataOffset(srcData)))) {
      endWord = _segEndWord(src, srcData);
      srcData++;
    }

    _initRangeSegment(dst, dstIndex++, startWord, endWord);
  }

  return dstIndex;
}

/// `test_segments_for_range()` - NOTE: upstream never advances
/// `segment_data` in its loop, so every iteration examines the first
/// segment; the port keeps that.
bool _testSegmentsForRange(Uint32List b, int segmentCount, List<int> out) {
  int rangeStart = 0;
  int rangeEnd = 0;

  for (int i = 0; i < segmentCount; i++) {
    final int startWord = _segStartWord(b, 0);
    final int endWord = _segEndWord(b, 0);

    int localStart;
    int localEnd;

    if (_segAllOnes(b, 0)) {
      localStart = (startWord * 32) & _M;
      localEnd = (endWord * 32) & _M;
    } else {
      final _PDA pa = _preciseDataAnalysis(
          startWord, b, _segDataOffset(0), _kSegmentWordCount);
      if (!pa.isRange) return false;
      localStart = pa.start;
      localEnd = pa.end;
    }

    if (i == 0) {
      rangeStart = localStart;
      rangeEnd = localEnd;
      continue;
    }

    if (rangeEnd != localStart) {
      return false;
    } else {
      rangeEnd = localEnd;
    }
  }

  out[0] = rangeStart;
  out[1] = rangeEnd;
  return rangeStart < rangeEnd;
}

BLResult _optimizeInternal(BLObjectCore self, bool shrink) {
  if (self.d.sso) {
    if (!self.d.isBitSetRange) {
      // Switch to SSO Range if the Dense data actually form a range.
      final _PDA pa = _preciseDataAnalysis(
          _getSsoWordIndex(self), self.d.u32, 0, _kSSOWordCount);

      if (pa.isRange) return _initSsoRange(self, pa.start, pa.end);

      if (pa.isEmpty) return _initSsoEmpty(self);
    }

    return BLResultCode.kSuccess;
  }

  final BLBitSetImpl selfImpl = _getImpl(self);
  final Uint32List segmentData = selfImpl.segmentData;
  final int segmentCount = selfImpl.segmentCount;
  final int optimizedSegmentCount =
      _getOptimizedSegmentCount(segmentData, segmentCount);

  if (optimizedSegmentCount == 0) return blBitSetClear(self);

  // Switch to SSO Dense|Range in case shrink() was called and it's possible.
  if (shrink && optimizedSegmentCount <= 3) {
    final Uint32List optimizedSegmentData = Uint32List(3 * _kStride);
    _copyOptimizedSegments(optimizedSegmentData, 0, segmentData, segmentCount);

    // Try SSO range representation.
    final List<int> range = <int>[0, 0];
    if (_testSegmentsForRange(
        optimizedSegmentData, optimizedSegmentCount, range)) {
      final BLObjectCore tmp = BLObjectCore();
      _initSsoRange(tmp, range[0], range[1]);
      return _replaceInstance(self, tmp);
    }

    // Try SSO dense representation.
    if (optimizedSegmentCount <= 2) {
      if (optimizedSegmentCount == 1 ||
          _segEndWord(optimizedSegmentData, 0) ==
              _segStartWord(optimizedSegmentData, 1)) {
        final Uint32List optimizedWordData = Uint32List(_kSegmentWordCount * 2);
        for (int i = 0; i < _kSegmentWordCount; i++) {
          optimizedWordData[i] = optimizedSegmentData[1 + i];
        }
        if (optimizedSegmentCount > 1) {
          for (int i = 0; i < _kSegmentWordCount; i++) {
            optimizedWordData[_kSegmentWordCount + i] =
                optimizedSegmentData[_kStride + 1 + i];
          }
        }

        // Skip zero words from the beginning and from the end.
        int wordData = 0;
        int wordEnd = optimizedSegmentCount * _kSegmentWordCount;

        while (wordData != wordEnd && optimizedWordData[wordData] == 0) {
          wordData++;
        }

        while (wordData != wordEnd && optimizedWordData[wordEnd - 1] == 0) {
          wordEnd--;
        }

        final int startWord = _segStartWord(optimizedSegmentData, 0) + wordData;
        final int wordCount = wordEnd - wordData;

        if (wordCount <= _kSSOWordCount) {
          final int ssoStartWord = _min(startWord, _kSSOLastWord);
          final int ssoWordOffset = startWord - ssoStartWord;

          final BLObjectCore tmp = BLObjectCore();
          _initSsoDense(tmp, ssoStartWord);
          for (int i = 0; i < wordCount; i++) {
            tmp.d.u32[ssoWordOffset + i] = optimizedWordData[wordData + i];
          }
          return _replaceInstance(self, tmp);
        }
      }
    }
  }

  if (segmentCount == optimizedSegmentCount) return BLResultCode.kSuccess;

  if (_isImplMutable(selfImpl)) {
    _copyOptimizedSegments(segmentData, 0, segmentData, segmentCount);
    selfImpl.segmentCount = optimizedSegmentCount;

    // NOTE: No need to reset cardinality here as it hasn't changed.
    return BLResultCode.kSuccess;
  } else {
    final BLObjectCore tmp = BLObjectCore();
    final int implSize = _implSizeFromCapacity(optimizedSegmentCount);

    final BLResult r = _initDynamic(tmp, implSize);
    if (r != BLResultCode.kSuccess) return r;
    final BLBitSetImpl tmpImpl = _getImpl(tmp);

    _copyOptimizedSegments(tmpImpl.segmentData, 0, segmentData, segmentCount);
    tmpImpl.segmentCount = optimizedSegmentCount;

    return _replaceInstance(self, tmp);
  }
}

/// `bl_bit_set_shrink()`.
BLResult blBitSetShrink(BLObjectCore self) {
  assert(self.d.isBitSet);
  return _optimizeInternal(self, true);
}

/// `bl_bit_set_optimize()`.
BLResult blBitSetOptimize(BLObjectCore self) {
  assert(self.d.isBitSet);
  return _optimizeInternal(self, false);
}

// bl::BitSet - API - Data Manipulation - Chop
// ===========================================

/// `bl_bit_set_chop()`.
///
/// NOTE: when the impl is immutable (shared) or doesn't have the capacity,
/// upstream allocates a new impl without copying the chopped segments, so
/// the result is empty; the port keeps that behaviour (see
/// test/blend2d/bits_upstream_test.dart).
BLResult blBitSetChop(BLObjectCore self, int startBit, int endBit) {
  assert(self.d.isBitSet);

  if (startBit >= endBit) {
    if (startBit > endBit) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    } else {
      return blBitSetClear(self);
    }
  }

  // SSO BitSet
  if (self.d.sso) {
    if (self.d.isBitSetRange) {
      int s = _max(self.d.u32[0], startBit);
      int e = _min(self.d.u32[1], endBit);
      final int mask = s < e ? _M : 0;
      s &= mask;
      e &= mask;
      return _initSsoRange(self, s, e);
    } else {
      final Uint32List tmp = Uint32List(_kSSOWordCount + 2);
      final int infoStartWord = _getSsoWordIndex(self);
      final int infoWordCount = _chopSsoDenseData(self, tmp, startBit, endBit);

      // NOTE: when the range doesn't intersect, upstream's `tmp` stays
      // uninitialized and `info.word_count()` is 0; the loop below then reads
      // past the data until it finds a non-zero word. The port's `tmp` is
      // zeroed, so it ends up empty.
      int i = 0;
      while (tmp[i] == 0) {
        if (++i == infoWordCount || i >= _kSSOWordCount) {
          return _initSsoEmpty(self);
        }
      }

      tmp[_kSSOWordCount + 0] = 0;
      tmp[_kSSOWordCount + 1] = 0;

      final int startWord = _min(infoStartWord + i, _kSSOLastWord);
      final int wordOffset = startWord - infoStartWord;
      return _initSsoDenseWithData(
          self, startWord, tmp, wordOffset, _kSSOWordCount);
    }
  }

  // Dynamic BitSet
  final BLBitSetImpl selfImpl = _getImpl(self);
  final int segmentCount = selfImpl.segmentCount;
  final Uint32List segmentData = selfImpl.segmentData;

  if (segmentCount == 0) return BLResultCode.kSuccess;

  final _ChoppedSegments chopped = _ChoppedSegments();
  _chopSegments(segmentData, segmentCount, startBit, endBit, chopped);

  if (chopped.isEmpty) return blBitSetClear(self);

  final int finalCount = chopped.finalCount;
  if (_isImplMutable(selfImpl) && selfImpl.segmentCapacity >= finalCount) {
    if (chopped.leadingCount != chopped.middleIdx) {
      _copySegments(segmentData, chopped.leadingCount, segmentData,
          chopped.middleIdx, chopped.middleCount);
    }

    _copySegments(segmentData, 0, chopped.extraData, 0, chopped.leadingCount);
    _copySegments(segmentData, chopped.leadingCount + chopped.middleCount,
        chopped.extraData, chopped.trailingIndex, chopped.trailingCount);

    selfImpl.segmentCount = finalCount;
    _resetCachedCardinality(self);

    return BLResultCode.kSuccess;
  } else {
    final BLObjectCore tmp = BLObjectCore();
    final BLResult r = _initDynamic(tmp, _implSizeFromCapacity(finalCount));
    if (r != BLResultCode.kSuccess) return r;

    return _replaceInstance(self, tmp);
  }
}

// bl::BitSet - API - Data Manipulation - Add Bit
// ==============================================

/// `bl_bit_set_add_bit()`.
BLResult blBitSetAddBit(BLObjectCore self, int bitIndex) {
  assert(self.d.isBitSet);
  const ParametrizedBitOps ops = bitSetOps;

  if (bitIndex == _kInvalidIndex) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  Uint32List segmentData;
  bool canModify = false;
  int segmentCount;

  // SSO BitSet
  if (self.d.sso) {
    final Uint32List u32 = self.d.u32;
    // SSO mode - first check whether the result of the operation can still be
    // stored in SSO storage.
    if (self.d.isBitSetRange) {
      final int rStart = u32[0];
      final int rEnd = u32[1];

      // Extend the SSO range if the given `bit_index` is next to its
      // start/end.
      if (bitIndex == rEnd) return _setSsoRangeEnd(self, bitIndex + 1);

      if (bitIndex + 1 == rStart) return _setSsoRangeStart(self, bitIndex);

      // Update an empty range [0, 0) if the BitSet is empty.
      if (rStart >= rEnd) return _setSsoRange(self, bitIndex, bitIndex + 1);

      // Do nothing if the given `bit_index` lies within the SSO range.
      if (_rangeHasIndex(rStart, rEnd, bitIndex)) return BLResultCode.kSuccess;

      // Try to turn this SSO Range into a SSO Dense representation as the
      // result is not a range anymore.
      int denseFirstWord = _wordIndexOf(_min(rStart, bitIndex));
      final int denseLastWord = _wordIndexOf(_max(rEnd - 1, bitIndex));

      // We don't want the SSO data to overflow the addressable words.
      denseFirstWord = _min(denseFirstWord, _kSSOLastWord);

      if (((denseLastWord - denseFirstWord) & _M) < _kSSOWordCount) {
        _initSsoDense(self, denseFirstWord);
        ops.bitArrayFill(
            u32, rStart - _bitIndexOf(denseFirstWord), rEnd - rStart);
        ops.bitArraySetBit(u32, bitIndex - _bitIndexOf(denseFirstWord));
        return BLResultCode.kSuccess;
      }
    } else {
      // First try whether the `bit_index` bit lies within the dense SSO data.
      final int infoStartWord = _getSsoWordIndex(self);
      final int infoEndWord = infoStartWord + _kSSOWordCount;
      final int wordIndex = _wordIndexOf(bitIndex);

      if (wordIndex < infoEndWord) {
        // Just set the bit if it lies within the current window.
        final int startWord = infoStartWord;
        if (wordIndex >= startWord) {
          ops.bitArraySetBit(u32, bitIndex - _infoStartBit(infoStartWord));
          return BLResultCode.kSuccess;
        }

        // Alternatively, the `bit_index` could be slightly before the
        // `start`, and in such case we have to test whether there are zero
        // words at the end of the current data.
        final int n = _getSsoWordCountFromData(u32, _kSSOWordCount);

        if (wordIndex + _kSSOWordCount >= startWord + n) {
          final int t0 = u32[0];
          final int t1 = u32[1];

          _initSsoDense(self, wordIndex);
          final List<int> tmp = <int>[t0, t1];
          for (int i = 0; i < n; i++) {
            u32[(startWord - wordIndex) + i] = tmp[i];
          }
          u32[0] |= ops.indexAsMask(bitIndex % 32);

          return BLResultCode.kSuccess;
        }
      }

      // Now we know for sure that the given `bit_index` is outside of a
      // possible dense SSO area.
      final _PDA pa =
          _preciseDataAnalysis(infoStartWord, u32, 0, _kSSOWordCount);
      assert(!pa.isEmpty);

      if (pa.isRange) {
        if (bitIndex == pa.end) {
          return _initSsoRange(self, pa.start, bitIndex + 1);
        }

        if (bitIndex == ((pa.start - 1) & _M)) {
          return _initSsoRange(self, bitIndex, pa.end);
        }
      }
    }

    // The result of the operation cannot be represented as SSO BitSet.
    segmentData = Uint32List(3 * _kStride);
    segmentCount = _makeSegmentsFromSsoBitSet(segmentData, self);
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);
    canModify = _isImplMutable(selfImpl);
    segmentData = selfImpl.segmentData;
    segmentCount = selfImpl.segmentCount;
  }

  // Dynamic BitSet
  int segmentIndex;
  final int wordIndex = _wordIndexOf(bitIndex);

  // Optimize the search in case that add_range() is repeatedly called with an
  // increasing bit index.
  if (segmentCount != 0 &&
      _segStartWord(segmentData, segmentCount - 1) <= wordIndex) {
    segmentIndex = segmentCount -
        (_segEndWord(segmentData, segmentCount - 1) > wordIndex ? 1 : 0);
  } else {
    segmentIndex = _lowerBoundSegment(segmentData, 0, segmentCount, wordIndex);
  }

  if (segmentIndex < segmentCount) {
    if (_hasSegmentBitIndex(segmentData, segmentIndex, bitIndex)) {
      if (_segAllOnes(segmentData, segmentIndex)) return BLResultCode.kSuccess;

      if (canModify) {
        _addSegmentBit(segmentData, segmentIndex, bitIndex);
        return _resetCachedCardinality(self);
      }

      // This prevents making a deep copy in case this is an immutable BitSet
      // and the given `bit_index` bit is already set.
      if (_testSegmentBit(segmentData, segmentIndex, bitIndex)) {
        return BLResultCode.kSuccess;
      }

      final BLObjectCore tmp = BLObjectCore.view(self.d.clone());
      final int implSize = _expandImplSize(_implSizeFromCapacity(segmentCount));

      final BLResult r =
          _initDynamicWithData(self, implSize, segmentData, segmentCount);
      if (r != BLResultCode.kSuccess) {
        self.d.copyFrom(tmp.d);
        return r;
      }
      _addSegmentBit(_getImpl(self).segmentData, segmentIndex, bitIndex);
      return _releaseInstance(tmp);
    }
  }

  // If we are here it means that the given `bit_index` bit is outside of all
  // segments. This means that we need to insert a new segment to the BitSet.
  final int segmentStartWord = _wordIndexOf(bitIndex & ~_kSegmentBitMask & _M);

  if (canModify && _getImpl(self).segmentCapacity > segmentCount) {
    // Existing instance can be modified.
    final BLBitSetImpl selfImpl = _getImpl(self);

    selfImpl.segmentCount++;
    _copySegments(segmentData, segmentIndex + 1, segmentData, segmentIndex,
        segmentCount - segmentIndex);

    _initDenseSegment(segmentData, segmentIndex, segmentStartWord);
    _addSegmentBit(segmentData, segmentIndex, bitIndex);

    return _resetCachedCardinality(self);
  } else {
    // A new BitSet instance has to be created.
    final BLObjectCore tmp = BLObjectCore.view(self.d.clone());
    final int implSize =
        _expandImplSize(_implSizeFromCapacity(segmentCount + 1));

    final BLResult r = _initDynamic(self, implSize);
    if (r != BLResultCode.kSuccess) {
      self.d.copyFrom(tmp.d);
      return r;
    }
    final BLBitSetImpl selfImpl = _getImpl(self);

    _copySegments(selfImpl.segmentData, 0, segmentData, 0, segmentIndex);
    _copySegments(selfImpl.segmentData, segmentIndex + 1, segmentData,
        segmentIndex, segmentCount - segmentIndex);
    selfImpl.segmentCount = segmentCount + 1;

    _initDenseSegment(selfImpl.segmentData, segmentIndex, segmentStartWord);
    _addSegmentBit(selfImpl.segmentData, segmentIndex, bitIndex);

    return _releaseInstance(tmp);
  }
}

// bl::BitSet - API - Data Manipulation - Add Range
// ================================================

/// `bl_bit_set_add_range()`.
BLResult blBitSetAddRange(
    BLObjectCore self, int rangeStartBit, int rangeEndBit) {
  assert(self.d.isBitSet);
  const ParametrizedBitOps ops = bitSetOps;

  if (rangeStartBit >= rangeEndBit) {
    if (rangeStartBit > rangeEndBit) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    return BLResultCode.kSuccess;
  }

  Uint32List segmentData;
  bool canModify = false;
  int segmentCount;

  int rangeStartWord = _wordIndexOf(rangeStartBit);
  final int rangeLastWord = _wordIndexOf(rangeEndBit - 1);

  // SSO BitSet
  if (self.d.sso) {
    final Uint32List u32 = self.d.u32;
    if (self.d.isBitSetRange) {
      final int rStart = u32[0];
      final int rEnd = u32[1];

      // Update the SSO range if the given range extends SSO range.
      if (rangeStartBit <= rEnd && rangeEndBit >= rStart) {
        return _setSsoRange(
            self, _min(rangeStartBit, rStart), _max(rangeEndBit, rEnd));
      }

      if (rStart >= rEnd) {
        return _setSsoRange(self, rangeStartBit, rangeEndBit);
      }

      // Try to turn this SSO Range into a SSO Dense representation as the
      // result is not a range anymore.
      int denseFirstWord = _min(rangeStartWord, _wordIndexOf(rStart));
      final int denseLastWord =
          _max(rangeLastWord, _wordIndexOf((rEnd - 1) & _M));

      // We don't want the SSO data to overflow the addressable words.
      denseFirstWord = _min(denseFirstWord, _kSSOLastWord);

      if (((denseLastWord - denseFirstWord) & _M) < _kSSOWordCount) {
        _initSsoDense(self, denseFirstWord);
        ops.bitArrayFill(
            u32, rStart - _bitIndexOf(denseFirstWord), rEnd - rStart);
        ops.bitArrayFill(u32, rangeStartBit - _bitIndexOf(denseFirstWord),
            rangeEndBit - rangeStartBit);
        return BLResultCode.kSuccess;
      }
    } else {
      // First try whether the range lies within the dense SSO data.
      final int infoStartWord = _getSsoWordIndex(self);
      final int infoEndWord = infoStartWord + _kSSOWordCount;

      if (rangeLastWord < infoEndWord) {
        // Just fill the range if it lies within the current window.
        final int iStartWord = infoStartWord;
        if (rangeStartWord >= iStartWord) {
          ops.bitArrayFill(u32, rangeStartBit - _infoStartBit(infoStartWord),
              rangeEndBit - rangeStartBit);
          return BLResultCode.kSuccess;
        }

        // Alternatively, the range could be slightly before the start of the
        // dense data.
        final int n = _getSsoWordCountFromData(u32, _kSSOWordCount);

        if ((rangeLastWord - rangeStartWord) < _kSSOWordCount &&
            rangeLastWord < iStartWord + n) {
          final List<int> tmp = <int>[u32[0], u32[1]];

          _initSsoDense(self, rangeStartWord);
          for (int i = 0; i < n; i++) {
            u32[(iStartWord - rangeStartWord) + i] = tmp[i];
          }
          ops.bitArrayFill(u32, rangeStartBit - _bitIndexOf(rangeStartWord),
              rangeEndBit - rangeStartBit);
          return BLResultCode.kSuccess;
        }
      }

      // We have to guarantee that a result of any operaton in SSO mode must
      // also stay in SSO mode if representable.
      final Uint32List tmp = Uint32List(_kSSOWordCount);
      tmp[0] = u32[0];
      tmp[1] = u32[1];

      final int is0 = _max(rangeStartWord, infoStartWord);
      final int ie0 = _min(rangeLastWord + 1, infoEndWord);
      if (!(is0 >= ie0)) {
        final int iFirst = _max(_infoStartBit(infoStartWord), rangeStartBit);
        final int iLast =
            _min(_infoLastBit(infoStartWord, _kSSOWordCount), rangeEndBit - 1);
        ops.bitArrayFill(
            tmp, iFirst - _infoStartBit(infoStartWord), iLast - iFirst + 1);
      }

      final _PDA pa =
          _preciseDataAnalysis(infoStartWord, tmp, 0, _kSSOWordCount);
      assert(!pa.isEmpty);

      if (pa.isRange && rangeStartBit <= pa.end && rangeEndBit >= pa.start) {
        return _initSsoRange(
            self, _min(rangeStartBit, pa.start), _max(rangeEndBit, pa.end));
      }
    }

    // The result of the operation cannot be represented as SSO BitSet.
    segmentData = Uint32List(3 * _kStride);
    segmentCount = _makeSegmentsFromSsoBitSet(segmentData, self);
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);

    canModify = _isImplMutable(selfImpl);
    segmentData = selfImpl.segmentData;
    segmentCount = selfImpl.segmentCount;
  }

  // Dynamic BitSet

  // Optimize the search in case that add_range() is repeatedly called with
  // increasing start/end indexes.
  int segmentIndex;
  if (segmentCount != 0 &&
      _segStartWord(segmentData, segmentCount - 1) <= rangeStartWord) {
    segmentIndex = segmentCount -
        (_segEndWord(segmentData, segmentCount - 1) > rangeStartWord ? 1 : 0);
  } else {
    segmentIndex =
        _lowerBoundSegment(segmentData, 0, segmentCount, rangeStartWord);
  }

  // If the range spans across a single segment or segments that have all
  // bits set, we can avoid a more generic case.
  while (segmentIndex < segmentCount) {
    final int segment = segmentIndex;
    if (!_hasSegmentWordIndex(segmentData, segment, rangeStartWord)) break;

    if (_segAllOnes(segmentData, segment)) {
      // Skip intersecting segments, which are all ones.
      rangeStartWord = _segRangeEndWord(segmentData, segment);
      rangeStartBit = _bitIndexOf(rangeStartWord);

      // Quicky return if this Range segment completely subsumes the range to
      // be added.
      if (rangeStartBit >= rangeEndBit) return BLResultCode.kSuccess;

      segmentIndex++;
    } else {
      // Only change data within a single segment.
      if (canModify && rangeLastWord < _segDenseEndWord(segmentData, segment)) {
        _addSegmentRange(
            segmentData, segment, rangeStartBit, rangeEndBit - rangeStartBit);
        return _resetCachedCardinality(self);
      }

      break;
    }
  }

  // Build an array of segments that will replace matching segments in the
  // BitSet.
  final _StaticSegmentInserter inserter = _StaticSegmentInserter(8);
  final Uint32List ins = inserter.segments;
  int insertIndex = segmentIndex;

  do {
    // Create a Range segment if the range starts/ends a segment boundary or
    // spans across multiple segments.
    int rangeSize = rangeEndBit - rangeStartBit;
    if (_isBitAlignedToSegment(rangeStartBit) &&
        rangeSize >= _kSegmentBitCount) {
      final int segmentEndWord =
          _wordIndexOf(_alignBitDownToSegment(rangeEndBit));

      bool initRange = false;

      // Check whether it would be possible to merge this Range segment with a
      // previous Range segment.
      if (inserter.isEmpty && segmentIndex > 0) {
        final int prev = segmentIndex - 1;
        if (_segAllOnes(segmentData, prev) &&
            _segRangeEndWord(segmentData, prev) == rangeStartWord) {
          // Merging is possible - this effectively decreases the index for
          // insertion as we replace a previous segment.
          insertIndex--;

          rangeStartWord = _segStartWord(segmentData, prev);
          initRange = true;
        }
      }

      // We know that we cannot merge this range with the previous one. In
      // general it's required to have at least two segments in order to
      // create a Range segment, otherwise a regular Dense segment must be
      // used.
      if (initRange || rangeSize >= _kSegmentBitCount * 2) {
        // InitRange:
        _initRangeSegment(
            ins, inserter.current, rangeStartWord, segmentEndWord);
        inserter.advance();

        rangeStartWord = segmentEndWord;
        rangeStartBit = _bitIndexOf(rangeStartWord);

        // Discard all segments that the new Range segment overlaps.
        while (segmentIndex < segmentCount &&
            _segStartWord(segmentData, segmentIndex) < rangeStartWord) {
          segmentIndex++;
        }

        // If the last discarded segment overruns this one, then we have to
        // merge it.
        if (segmentIndex != 0) {
          final int prev = segmentIndex - 1;
          if (_segAllOnes(segmentData, prev) &&
              _segRangeEndWord(segmentData, prev) > rangeStartWord) {
            ins[inserter.prev * _kStride + 1] =
                _segRangeEndWord(segmentData, prev);
            break;
          }
        }

        if (!(rangeStartBit < rangeEndBit)) break;
        continue;
      }
    }

    // Create a Dense segment if the Range check failed.
    rangeSize =
        _min(rangeSize, _kSegmentBitCount - (rangeStartBit & _kSegmentBitMask));
    _initDenseSegmentWithRange(ins, inserter.current, rangeStartBit, rangeSize);
    inserter.advance();

    if (segmentIndex < segmentCount &&
        _hasSegmentWordIndex(segmentData, segmentIndex, rangeStartWord)) {
      if (_segAllOnes(segmentData, segmentIndex)) {
        // This cannot happen with a leading segment as the case must have
        // been already detected in the previous loop.
        assert(_isBitAlignedToSegment(rangeStartBit));
        break;
      } else {
        final int po = _segDataOffset(inserter.prev);
        final int so = _segDataOffset(segmentIndex);
        for (int k = 0; k < _kSegmentWordCount; k++) {
          ins[po + k] |= segmentData[so + k];
        }
        segmentIndex++;
      }
    }

    rangeStartBit = (rangeStartBit + rangeSize) & _M;
    rangeStartWord = _wordIndexOf(rangeStartBit);
  } while (rangeStartBit < rangeEndBit);

  if (segmentIndex < segmentCount) {
    final int next = segmentIndex;
    if (_segAllOnes(segmentData, next) &&
        _segStartWord(segmentData, next) <= _segStartWord(ins, inserter.prev)) {
      _initRangeSegment(ins, inserter.current,
          _segStartWord(ins, inserter.prev), _segEndWord(segmentData, next));
      inserter.advance();
      segmentIndex++;
    }
  }

  return _spliceInternal(self, segmentData, segmentCount, insertIndex,
      segmentIndex - insertIndex, ins, inserter.count, canModify);
}

// bl::BitSet - API - Data Manipulation - Add Words
// ================================================

/// Inserts temporary segments into segment_data (merges from the end).
void _mergeInsertedSegments(Uint32List segmentData, int segmentCount,
    Uint32List insertedData, int insertedBase, int insertedCount) {
  int p = segmentCount + insertedCount;

  int segmentEnd = segmentCount;
  int insertedEnd = insertedBase + insertedCount;

  while (0 != segmentEnd && insertedBase != insertedEnd) {
    if (_segStartWord(segmentData, segmentEnd - 1) >
        _segStartWord(insertedData, insertedEnd - 1)) {
      --segmentEnd;
      _copySegments(segmentData, --p, segmentData, segmentEnd, 1);
    } else {
      --insertedEnd;
      _copySegments(segmentData, --p, insertedData, insertedEnd, 1);
    }
  }

  while (insertedBase != insertedEnd) {
    --insertedEnd;
    _copySegments(segmentData, --p, insertedData, insertedEnd, 1);
  }

  // Make sure we ended at the correct index after merge.
  assert(p == segmentEnd);
}

void _orWords(
    Uint32List dst, int dstOffset, List<int> src, int srcOffset, int count) {
  for (int i = 0; i < count; i++) {
    dst[dstOffset + i] |= src[srcOffset + i];
  }
}

/// `bl_bit_set_add_words()`.
BLResult blBitSetAddWords(
    BLObjectCore self, int startWord, List<int> wordData, int wordCount,
    [int wordOffset = 0]) {
  assert(self.d.isBitSet);

  final List<int> params = <int>[startWord, wordOffset, wordCount];
  final BLResult nr = _normalizeWordDataParams(params, wordData);
  if (nr != BLResultCode.kSuccess) return nr;
  startWord = params[0];
  int wo = params[1];
  wordCount = params[2];

  if (wordCount == 0) return BLResultCode.kSuccess;

  Uint32List segmentData;
  int segmentCount = 0;
  int segmentCapacity = 0;

  final _DynamicSegmentInserter inserter = _DynamicSegmentInserter();

  // SSO BitSet
  if (self.d.sso) {
    // Try some optimized SSO cases first if the BitSet is in SSO mode.
    if (_isSsoEmpty(self)) {
      return blBitSetAssignWords(self, startWord, wordData, wordCount, wo);
    }

    if (!self.d.isBitSetRange) {
      final int ssoWordIndex = _getSsoWordIndex(self);
      final int ssoWordCount =
          _getSsoWordCountFromData(self.d.u32, _kSSOWordCount);

      if (startWord < ssoWordIndex) {
        final int distance = ssoWordIndex - startWord;
        if (distance + ssoWordCount <= _kSSOWordCount) {
          final BLObjectCore tmp = BLObjectCore();
          _initSsoDense(tmp, startWord);

          for (int i = 0; i < wordCount; i++) {
            tmp.d.u32[i] = wordData[wo + i];
          }
          for (int i = 0; i < ssoWordCount; i++) {
            tmp.d.u32[distance + i] |= self.d.u32[i];
          }

          self.d.copyFrom(tmp.d);
          return BLResultCode.kSuccess;
        }
      } else {
        final int distance = startWord - ssoWordIndex;
        if (distance + wordCount <= _kSSOWordCount) {
          _orWords(self.d.u32, distance, wordData, wo, wordCount);
          return BLResultCode.kSuccess;
        }
      }
    }

    segmentData = Uint32List(3 * _kStride);
    segmentCount = _makeSegmentsFromSsoBitSet(segmentData, self);
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);

    segmentData = selfImpl.segmentData;
    segmentCount = selfImpl.segmentCount;

    if (segmentCount == 0) {
      return blBitSetAssignWords(self, startWord, wordData, wordCount, wo);
    }

    if (_isImplMutable(selfImpl)) segmentCapacity = selfImpl.segmentCapacity;
  }

  // Dynamic BitSet (or SSO BitSet As Segments)
  final int startWordAlignedToSegment = _alignWordDownToSegment(startWord);
  final int endWordAlignedToSegment =
      _alignWordUpToSegment(startWord + wordCount);

  // Find the first segment we have to modify.
  assert(segmentCount > 0);
  int segmentIndex = segmentCount;

  if (_segEndWord(segmentData, segmentCount - 1) > startWordAlignedToSegment) {
    segmentIndex = _lowerBoundSegment(
        segmentData, 0, segmentCount, startWordAlignedToSegment);
  }

  final int wordIndexEnd = startWord + wordCount;
  int insertSegmentCount =
      (endWordAlignedToSegment - startWordAlignedToSegment) ~/
          _kSegmentWordCount;

  // We need a temporary storage for segments to be inserted in case that any
  // of the existing segment overlaps with word_data.
  final bool requiresTemporaryStorage =
      segmentIndex != segmentCount && insertSegmentCount > 0;

  if (requiresTemporaryStorage) {
    inserter.reset(
        Uint32List(insertSegmentCount * _kStride), 0, insertSegmentCount);
  }

  if (segmentCount + insertSegmentCount > segmentCapacity) {
    // If there is not enough capacity or the BitSet is not mutable, do a more
    // precise analysis.
    final _WordDataAnalysis analysis = _analyzeWordDataForCombining(
        startWord,
        wordData,
        wo,
        wordCount,
        segmentData,
        segmentIndex,
        segmentCount - segmentIndex);
    insertSegmentCount = analysis.segmentCount;

    if (segmentCount + insertSegmentCount > segmentCapacity) {
      // Allocate a new Impl.
      final BLObjectCore tmp = BLObjectCore();
      final int implSize = _expandImplSize(
          _implSizeFromCapacity(segmentCount + insertSegmentCount));
      final BLResult r = _initDynamic(tmp, implSize);
      if (r != BLResultCode.kSuccess) return r;

      final BLBitSetImpl newImpl = _getImpl(tmp);
      _copySegments(newImpl.segmentData, 0, segmentData, 0, segmentCount);
      segmentData = newImpl.segmentData;
      segmentCapacity = newImpl.segmentCapacity;

      _replaceInstance(self, tmp);
    }
  }

  if (!requiresTemporaryStorage) {
    inserter.reset(segmentData, segmentCount, segmentCapacity - segmentCount);
  }

  final Uint32List ins = inserter.segments;

  // Leading segment requires special handling if it doesn't start at a
  // segment boundary.
  int wordIndex = startWordAlignedToSegment;
  if (wordIndex != startWord) {
    final int segmentWordOffset = startWord - wordIndex;
    final int segmentWordCount =
        _min(wordCount, _kSegmentWordCount - segmentWordOffset);

    if (segmentIndex != segmentCount &&
        _hasSegmentWordIndex(segmentData, segmentIndex, wordIndex)) {
      if (!_segAllOnes(segmentData, segmentIndex)) {
        _orWords(segmentData, _segDataOffset(segmentIndex) + segmentWordOffset,
            wordData, wo, segmentWordCount);
      }

      if (_segEndWord(segmentData, segmentIndex) ==
          wordIndex + _kSegmentWordCount) {
        segmentIndex++;
      }
    } else {
      final int cur = inserter.current;
      _initDenseSegment(ins, cur, wordIndex);
      final int o = _segDataOffset(cur) + segmentWordOffset;
      for (int i = 0; i < segmentWordCount; i++) {
        ins[o + i] = wordData[wo + i];
      }
      inserter.advance();
    }

    wo += segmentWordCount;
    wordCount -= segmentWordCount;
    wordIndex += _kSegmentWordCount;
  }

  // Main loop - word_index is aligned to a segment boundary, so process a
  // single segment at a time.
  final int wordIndexAlignedEnd =
      wordIndex + IntOps.alignDown(wordCount, _kSegmentWordCount);
  while (wordIndex != wordIndexAlignedEnd) {
    // Combine with an existing segment, if there is an intersection.
    if (segmentIndex != segmentCount) {
      final int current = segmentIndex;
      if (_hasSegmentWordIndex(segmentData, current, wordIndex)) {
        if (_segAllOnes(segmentData, current)) {
          // Terminate if the current Range segment completely subsumes the
          // remaining words.
          if (_segRangeEndWord(segmentData, current) >= wordIndexEnd) break;

          final int skipCount =
              _segRangeEndWord(segmentData, current) - wordIndex;
          wo += skipCount;
          wordIndex += skipCount;
        } else {
          _orWords(segmentData, _segDataOffset(current), wordData, wo,
              _kSegmentWordCount);
          wo += _kSegmentWordCount;
          wordIndex += _kSegmentWordCount;
        }

        segmentIndex++;
        continue;
      }
    }

    // The data doesn't overlap with an existing segment.
    final bool qaZero = _isSegmentDataZero(wordData, wo);
    final bool qaFull = _isSegmentDataFilled(wordData, wo);
    final int initialWordIndex = wordIndex;

    // Advance here so we don't have to do it.
    wo += _kSegmentWordCount;
    wordIndex += _kSegmentWordCount;

    // Handle a zero segment.
    if (qaZero) continue;

    // Handle a full segment - either merge with the previous range segment or
    // try to find more full segments and create a new one if merging is not
    // possible.
    if (qaFull) {
      int rangeEndWord = wordIndexAlignedEnd;

      // Merge with the previous segment, if possible.
      if (segmentIndex > 0) {
        final int prev = segmentIndex - 1;
        if (_segAllOnes(segmentData, prev) &&
            _segRangeEndWord(segmentData, prev) == initialWordIndex) {
          segmentData[prev * _kStride + 1] = wordIndex;
          continue;
        }
      }

      // Merge with the next segment, if possible.
      int next = -1;
      if (segmentIndex < segmentCount) {
        next = segmentIndex;
        rangeEndWord = _min(rangeEndWord, _segEndWord(segmentData, next));

        if (_segStartWord(segmentData, next) == wordIndex) {
          if (_segAllOnes(segmentData, next)) {
            segmentData[next * _kStride] = initialWordIndex;
            continue;
          }
        }
      }

      // Analyze how many full segments are next to each other.
      while (wordIndex != rangeEndWord) {
        if (!_isSegmentDataFilled(wordData, wo)) break;

        wo += _kSegmentWordCount;
        wordIndex += _kSegmentWordCount;
      }

      // Create a Range segment if two or more full segments are next to each
      // other.
      //
      // NOTE: Upstream computes `initial_word_index - word_index` in uint32,
      // which wraps (word_index is always greater), so the condition is
      // always true; the port keeps that.
      if (((initialWordIndex - wordIndex) & _M) > _kSegmentWordCount) {
        if (next >= 0) {
          if (_segAllOnes(segmentData, next) &&
              wordIndex >= _segStartWord(segmentData, next)) {
            segmentData[next * _kStride] = initialWordIndex;
            continue;
          }

          if (wordIndex > _segStartWord(segmentData, next)) {
            _initRangeSegment(segmentData, next, initialWordIndex, wordIndex);
            segmentIndex++;
            continue;
          }
        }

        // Insert a new Range segment.
        _initRangeSegment(ins, inserter.current, initialWordIndex, wordIndex);
        inserter.advance();
        continue;
      }
    }

    // Insert a new Dense segment.
    _initDenseSegmentWithData(ins, inserter.current,
        wordIndex - _kSegmentWordCount, wordData, wo - _kSegmentWordCount);
    inserter.advance();
  }

  // Tail segment requires special handling if it doesn't end on a segment
  // boundary.
  if (wordIndex < wordIndexEnd) {
    if (segmentIndex != segmentCount &&
        _hasSegmentWordIndex(segmentData, segmentIndex, wordIndex)) {
      // Combine with an existing segment, if data and segment overlaps.
      final int current = segmentIndex;
      if (!_segAllOnes(segmentData, current)) {
        _orWords(segmentData, _segDataOffset(current), wordData, wo,
            wordIndexEnd - wordIndexAlignedEnd);
      }
      segmentIndex++;
    } else {
      // Insert a new Dense segment if data doesn't overlap with an existing
      // segment.
      final int cur = inserter.current;
      _initDenseSegment(ins, cur, wordIndex);
      final int o = _segDataOffset(cur);
      for (int i = 0; i < wordIndexEnd - wordIndexAlignedEnd; i++) {
        ins[o + i] = wordData[wo + i];
      }
      inserter.advance();
    }
  }

  // Merge temporarily created segments to BitSet, if any.
  if (!inserter.isEmpty && requiresTemporaryStorage) {
    _mergeInsertedSegments(
        segmentData, segmentCount, inserter.segments, 0, inserter.index);
  }

  _getImpl(self).segmentCount = segmentCount + inserter.index;
  _resetCachedCardinality(self);
  return BLResultCode.kSuccess;
}

// bl::BitSet - API - Data Manipulation - Clear Bit
// ================================================

/// `bl_bit_set_clear_bit()`.
BLResult blBitSetClearBit(BLObjectCore self, int bitIndex) {
  assert(self.d.isBitSet);
  const ParametrizedBitOps ops = bitSetOps;

  if (bitIndex == _kInvalidIndex) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  Uint32List segmentData;
  bool canModify = false;
  int segmentCount;

  // SSO BitSet
  if (self.d.sso) {
    final Uint32List u32 = self.d.u32;
    if (self.d.isBitSetRange) {
      final int rStart = u32[0];
      final int rEnd = u32[1];

      // Nothing to do if the `bit_index` is outside of SSO range.
      if (!_rangeHasIndex(rStart, rEnd, bitIndex)) return BLResultCode.kSuccess;

      // Shrink the SSO range if the given `bit_index` is at start/end.
      if (bitIndex == rStart) {
        // We would never allow an empty range like [12:12).
        if (bitIndex + 1 == rEnd) {
          return _initSsoEmpty(self);
        } else {
          return _setSsoRangeStart(self, bitIndex + 1);
        }
      }

      if (bitIndex == rEnd - 1) return _setSsoRangeEnd(self, bitIndex);

      // We know that the bit_index is somewhere inside the SSO range, but not
      // at the start/end.
      final int firstWord = _wordIndexOf(rStart);
      final int lastWord = _wordIndexOf(rEnd - 1);

      if (lastWord - firstWord < _kSSOWordCount) {
        _initSsoDense(self, firstWord);
        ops.bitArrayFill(u32, rStart % 32, rEnd - rStart);
        ops.bitArrayClearBit(u32, bitIndex - _bitIndexOf(firstWord));
        return BLResultCode.kSuccess;
      }
    } else {
      final int infoStartWord = _getSsoWordIndex(self);

      if (!_infoHasIndex(infoStartWord, _kSSOWordCount, bitIndex)) {
        return BLResultCode.kSuccess;
      }

      // No data shift necessary if the first word is non-zero after the
      // operation.
      ops.bitArrayClearBit(u32, bitIndex - _infoStartBit(infoStartWord));
      if (u32[0] != 0) return BLResultCode.kSuccess;

      // If the first word was cleared out, it would most likely have to be
      // shifted and start index updated.
      int i = 1;
      final List<int> buffer = <int>[u32[0], u32[1]];

      while (buffer[i] == 0) {
        if (++i == _kSSOWordCount) return _initSsoEmpty(self);
      }

      final int startWord = _min(infoStartWord + i, _kSSOLastWord);
      final int shift = startWord - infoStartWord;
      return _initSsoDenseWithData(
          self, startWord, buffer, shift, _kSSOWordCount - shift);
    }

    // The result of the operation cannot be represented as SSO BitSet.
    segmentData = Uint32List(3 * _kStride);
    segmentCount = _makeSegmentsFromSsoBitSet(segmentData, self);
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);

    canModify = _isImplMutable(selfImpl);
    segmentData = selfImpl.segmentData;
    segmentCount = selfImpl.segmentCount;
  }

  // Dynamic BitSet

  // Nothing to do if the bit of the given `bit_index` is not within any
  // segment.
  final int segmentIndex =
      _lowerBoundSegment(segmentData, 0, segmentCount, _wordIndexOf(bitIndex));
  if (segmentIndex >= segmentCount) return BLResultCode.kSuccess;

  final int segment = segmentIndex;
  if (!_hasSegmentBitIndex(segmentData, segment, bitIndex)) {
    return BLResultCode.kSuccess;
  }

  if (_segAllOnes(segmentData, segment)) {
    // The hardest case. If this segment is all ones, it's longer run of ones,
    // which means that we will have to split the segment into 2 or 3
    // segments, which would replace the original one.
    final _StaticSegmentInserter inserter = _StaticSegmentInserter(3);
    final Uint32List ins = inserter.segments;

    final int initialSegmentStartWord =
        _segRangeStartWord(segmentData, segment);
    final int middleSegmentStartWord =
        _wordIndexOf(bitIndex & ~_kSegmentBitMask & _M);
    final int finalSegmentStartWord =
        middleSegmentStartWord + _kSegmentWordCount;

    // Calculate initial segment, if exists.
    if (initialSegmentStartWord < middleSegmentStartWord) {
      if (middleSegmentStartWord - initialSegmentStartWord <=
          _kSegmentWordCount) {
        _initDenseSegmentWithOnes(
            ins, inserter.current, initialSegmentStartWord);
      } else {
        _initRangeSegment(ins, inserter.current, initialSegmentStartWord,
            middleSegmentStartWord);
      }
      inserter.advance();
    }

    // Calculate middle segment (always exists).
    _initDenseSegmentWithOnes(ins, inserter.current, middleSegmentStartWord);
    _clearSegmentBit(ins, inserter.current, bitIndex);
    inserter.advance();

    // Calculate final segment, if exists.
    final int rangeEndWord = _segRangeEndWord(segmentData, segment);
    if (finalSegmentStartWord < rangeEndWord) {
      if (rangeEndWord - finalSegmentStartWord <= _kSegmentWordCount) {
        _initDenseSegmentWithOnes(ins, inserter.current, finalSegmentStartWord);
      } else {
        _initRangeSegment(
            ins, inserter.current, finalSegmentStartWord, rangeEndWord);
      }
      inserter.advance();
    }

    return _spliceInternal(self, segmentData, segmentCount, segmentIndex, 1,
        ins, inserter.count, canModify);
  } else {
    if (canModify) {
      _clearSegmentBit(segmentData, segment, bitIndex);
      return _resetCachedCardinality(self);
    }

    // If the BitSet is immutable we have to create a new one. First copy all
    // segments, then modify the required one.
    final BLObjectCore tmp = BLObjectCore.view(self.d.clone());
    final int implSize = _expandImplSize(_implSizeFromCapacity(segmentCount));

    final BLResult r =
        _initDynamicWithData(self, implSize, segmentData, segmentCount);
    if (r != BLResultCode.kSuccess) {
      self.d.copyFrom(tmp.d);
      return r;
    }
    _clearSegmentBit(_getImpl(self).segmentData, segmentIndex, bitIndex);
    return _releaseInstance(tmp);
  }
}

// bl::BitSet - API - Data Manipulation - Clear Range
// ==================================================

/// `bl_bit_set_clear_range()`.
BLResult blBitSetClearRange(
    BLObjectCore self, int rangeStartBit, int rangeEndBit) {
  assert(self.d.isBitSet);
  const ParametrizedBitOps ops = bitSetOps;

  if (rangeStartBit >= rangeEndBit) {
    if (rangeStartBit > rangeEndBit) {
      return blMakeError(BLResultCode.kErrorInvalidValue);
    }
    return BLResultCode.kSuccess;
  }

  Uint32List segmentData;
  bool canModify = false;
  int segmentCount;

  // SSO BitSet
  if (self.d.sso) {
    final Uint32List u32 = self.d.u32;
    if (self.d.isBitSetRange) {
      final int rStart = u32[0];
      final int rEnd = u32[1];

      // NOP if the given range doesn't cross SSO range.
      final int iStart = _max(rStart, rangeStartBit);
      final int iEnd = _min(rEnd, rangeEndBit);
      if (iStart >= iEnd) return BLResultCode.kSuccess;

      if (iStart == rStart) {
        // If the given range intersects SSO range fully it would make the
        // BitSet empty.
        if (iEnd == rEnd) {
          return _initSsoEmpty(self);
        } else {
          return _setSsoRangeStart(self, iEnd);
        }
      }

      if (iEnd == rEnd) return _setSsoRangeEnd(self, iStart);

      // We know that the range is somewhere inside the SSO range, but not at
      // the start/end.
      //
      // NOTE: Upstream computes `dense_first_word - dense_last_word`, which
      // is only below `kSSOWordCount` (in uint32) when both words are equal;
      // the port keeps that.
      final int denseFirstWord = _wordIndexOf(rStart);
      final int denseLastWord = _wordIndexOf(rEnd - 1);

      if (((denseFirstWord - denseLastWord) & _M) < _kSSOWordCount) {
        _initSsoDense(self, denseFirstWord);
        ops.bitArrayFill(u32, rStart % 32, rEnd - rStart);
        ops.bitArrayClear(
            u32, iStart - _bitIndexOf(denseFirstWord), iEnd - iStart);
        return BLResultCode.kSuccess;
      }
    } else {
      final int infoStartWord = _getSsoWordIndex(self);

      final int rStart = _max(rangeStartBit, _infoStartBit(infoStartWord));
      final int rLast =
          _min(rangeEndBit - 1, _infoLastBit(infoStartWord, _kSSOWordCount));

      // Nothing to do if the given range is outside of the SSO range.
      if (rStart > rLast) return BLResultCode.kSuccess;

      // No data shift necessary if the first word is non-zero after the
      // operation.
      ops.bitArrayClear(
          u32, rStart - _infoStartBit(infoStartWord), rLast - rStart + 1);
      if (u32[0] != 0) return BLResultCode.kSuccess;

      // If the first word was cleared out, it would most likely have to be
      // shifted and start index updated.
      int i = 1;
      final List<int> buffer = <int>[u32[0], u32[1]];

      while (buffer[i] == 0) {
        if (++i == _kSSOWordCount) return _initSsoEmpty(self);
      }

      final int startWord = _min(infoStartWord + i, _kSSOLastWord);
      final int shift = startWord - infoStartWord;
      return _initSsoDenseWithData(
          self, startWord, buffer, shift, _kSSOWordCount - shift);
    }

    // The result of the operation cannot be represented as SSO BitSet.
    segmentData = Uint32List(3 * _kStride);
    segmentCount = _makeSegmentsFromSsoBitSet(segmentData, self);
  } else {
    final BLBitSetImpl selfImpl = _getImpl(self);

    canModify = _isImplMutable(selfImpl);
    segmentData = selfImpl.segmentData;
    segmentCount = selfImpl.segmentCount;
  }

  // Dynamic BitSet

  int rangeStartWord = _wordIndexOf(rangeStartBit);
  final int rangeLastWord = _wordIndexOf(rangeEndBit - 1);
  int segmentIndex =
      _lowerBoundSegment(segmentData, 0, segmentCount, rangeStartWord);

  // If no existing segment matches the range to clear, then there is nothing
  // to clear.
  if (segmentIndex >= segmentCount) return BLResultCode.kSuccess;

  // Build an array of segments that will replace matching segments in the
  // BitSet.
  final _StaticSegmentInserter inserter = _StaticSegmentInserter(8);
  final Uint32List ins = inserter.segments;
  final int insertIndex = segmentIndex;

  do {
    final int segment = segmentIndex;
    int segmentStartWord = _segStartWord(segmentData, segment);
    final int segmentEndWord = _segEndWord(segmentData, segment);

    // Discard non-intersecting areas.
    if (rangeStartWord < segmentStartWord) {
      rangeStartWord = segmentStartWord;
      rangeStartBit = _bitIndexOf(rangeStartWord);

      if (rangeStartWord > rangeLastWord) break;
    }

    // If the range to clear completely overlaps this segment, remove it.
    if (rangeLastWord >= segmentEndWord &&
        rangeStartBit == _segStartBit(segmentData, segment)) {
      continue;
    }

    // The range to clear doesn't completely overlap this segment, so clear
    // the bits required.
    if (_segAllOnes(segmentData, segment)) {
      // More complicated case - we have to split the range segment into 1 or
      // 4 segments depending on where the input range intersects with the
      // segment.

      // Handle a possible leading segment, which won't be cleared.
      final int rangeStartSegmentWord = _alignWordDownToSegment(rangeStartWord);
      if (segmentStartWord < rangeStartSegmentWord) {
        if (rangeStartSegmentWord - segmentStartWord >=
            _kSegmentWordCount * 2) {
          // If the leading range spans across two or more segments, insert a
          // Range segment.
          _initRangeSegment(
              ins, inserter.current, segmentStartWord, rangeStartSegmentWord);
          inserter.advance();
        } else {
          // If the leading range covers only a single segment, insert a Dense
          // segment.
          _initDenseSegmentWithOnes(ins, inserter.current, segmentStartWord);
          inserter.advance();
        }

        segmentStartWord = rangeStartSegmentWord;
        assert(segmentStartWord < segmentEndWord);
      }

      // Handle the intersection with the beginning of the range to clear (if
      // any), if it's not at the segment boundary.
      if (!_isBitAlignedToSegment(rangeStartBit)) {
        final int denseRangeIndex = rangeStartBit & _kSegmentBitMask;
        final int denseRangeCount = _min(
            _kSegmentBitCount - denseRangeIndex, rangeEndBit - rangeStartBit);

        _initDenseSegmentWithOnes(ins, inserter.current, segmentStartWord);
        ops.bitArrayClear(ins, denseRangeIndex, denseRangeCount,
            _segDataOffset(inserter.current));
        inserter.advance();

        rangeStartWord = segmentStartWord;
        rangeStartBit = _bitIndexOf(rangeStartWord);

        // Nothing else to do with this segment if the rest is cleared
        // entirely.
        if (segmentStartWord >= segmentEndWord ||
            rangeLastWord >= segmentEndWord) {
          continue;
        }
      }

      // Handle the intersection with the end of the range to clear (if any),
      // if it's not at the segment boundary.
      segmentStartWord = _wordIndexOf(_alignBitDownToSegment(rangeEndBit));
      if (segmentStartWord >= segmentEndWord) continue;

      if (!_isBitAlignedToSegment(rangeEndBit) &&
          rangeStartWord <= rangeLastWord) {
        const int denseRangeIndex = 0;
        final int denseRangeCount = rangeEndBit & _kSegmentBitMask;

        _initDenseSegmentWithOnes(ins, inserter.current, segmentStartWord);
        ops.bitArrayClear(ins, denseRangeIndex, denseRangeCount,
            _segDataOffset(inserter.current));
        inserter.advance();

        segmentStartWord += _kSegmentWordCount;
        rangeStartWord = segmentStartWord;
        rangeStartBit = _bitIndexOf(rangeStartWord);

        // Nothing else to do with this segment if the rest is cleared
        // entirely.
        if (segmentStartWord >= segmentEndWord ||
            rangeLastWord >= segmentEndWord) {
          continue;
        }
      }

      // Handle a possible trailing segment, which won't be cleared.
      final int trailingWordCount = segmentEndWord - segmentStartWord;
      assert(trailingWordCount >= 1);

      if (trailingWordCount >= _kSegmentWordCount * 2) {
        // If the trailing range spans across two or more segments, insert a
        // Range segment.
        _initRangeSegment(
            ins, inserter.current, segmentStartWord, segmentEndWord);
        inserter.advance();
      } else {
        // If the trailing range covers only a single segment, insert a Dense
        // segment.
        _initDenseSegmentWithOnes(ins, inserter.current, segmentStartWord);
        inserter.advance();
      }
    } else {
      final int segmentStartBit = rangeStartBit & _kSegmentBitMask;
      int segmentRange = rangeEndBit - rangeStartBit;

      if (rangeLastWord < _segEndWord(segmentData, segment)) {
        // If this is the only segment to touch, and the BitSet is mutable, do
        // it in place and return.
        if (canModify && insertIndex == segmentIndex && inserter.isEmpty) {
          ops.bitArrayClear(segmentData, segmentStartBit, segmentRange,
              _segDataOffset(segmentIndex));
          return _resetCachedCardinality(self);
        }
      } else {
        segmentRange = _kSegmentBitCount - segmentStartBit;
      }

      _copySegments(ins, inserter.current, segmentData, segment, 1);
      ops.bitArrayClear(
          ins, segmentStartBit, segmentRange, _segDataOffset(inserter.current));
      inserter.advance();
    }
  } while (++segmentIndex < segmentCount);

  return _spliceInternal(self, segmentData, segmentCount, insertIndex,
      segmentIndex - insertIndex, ins, inserter.count, canModify);
}

// bl::BitSet - API - Builder Interface
// ====================================

/// `bl_bit_set_builder_commit()`.
BLResult blBitSetBuilderCommit(
    BLObjectCore self, BLBitSetBuilderCore builder, int newAreaIndex) {
  assert(self.d.isBitSet);

  final int areaShift = builder.areaShift;
  final int wordCount = (1 << areaShift) ~/ 32;

  if (builder.areaIndex != BLBitSetBuilderCore.kInvalidAreaIndex) {
    final int startWord = _wordIndexOf((builder.areaIndex << areaShift) & _M);
    final BLResult r =
        blBitSetAddWords(self, startWord, builder.areaWords, wordCount);
    if (r != BLResultCode.kSuccess) return r;
  }

  builder.areaIndex = newAreaIndex;
  builder.areaWords.fillRange(0, wordCount, 0);

  return BLResultCode.kSuccess;
}

/// `bl_bit_set_builder_add_range()`.
BLResult blBitSetBuilderAddRange(
    BLObjectCore self, BLBitSetBuilderCore builder, int startBit, int endBit) {
  assert(self.d.isBitSet);

  if (startBit >= endBit) return BLResultCode.kSuccess;

  final int areaShift = builder.areaShift;
  final int lastBit = endBit - 1;
  final int areaIndex = startBit >>> areaShift;

  // Don't try to add long ranges here.
  if (areaIndex != (lastBit >>> areaShift)) {
    return blBitSetAddRange(self, startBit, endBit);
  }

  if (areaIndex != builder.areaIndex) {
    final BLResult r = blBitSetBuilderCommit(self, builder, areaIndex);
    if (r != BLResultCode.kSuccess) return r;
  }

  final int areaBitIndex = startBit - (areaIndex << areaShift);
  bitSetOps.bitArrayFill(builder.areaWords, areaBitIndex, endBit - startBit);

  return BLResultCode.kSuccess;
}

// bl::BitSet - Runtime Registration
// =================================

/// `bl_bit_set_rt_init()`.
void blBitSetRtInit(BLRuntimeContext rt) {
  blObjectDefaultsRaw[BLObjectType.kBitSet]
      .d
      .initStatic(const BLObjectInfo(_kSSOEmptySignature));
  // `bl_var_equals()` calls `bl_bit_set_equals()` (see var.dart).
  blVarEqualsFuncs[BLObjectType.kBitSet] = blBitSetEquals;
}

// BLBitSet - C++ API
// ==================

/// `BLBitSet` - a sparse bit set (dense segments + ranges).
final class BLBitSet extends BLObjectCore {
  /// `kSSOWordCount`.
  static const int kSSOWordCount = _kSSOWordCount;

  /// `kSSODenseSignature`.
  static const int kSSODenseSignature = _kSSODenseSignature;

  /// `kSSOEmptySignature`.
  static const int kSSOEmptySignature = _kSSOEmptySignature;

  /// Default constructed (empty SSO range) BitSet.
  BLBitSet() {
    _initRangeInternal();
  }

  /// `BLBitSet(start_bit, end_bit)` - an SSO range (empty if invalid).
  BLBitSet.range(int startBit, int endBit) {
    final int mask = startBit < endBit ? _M : 0;
    _initRangeInternal(startBit & mask, endBit & mask);
  }

  /// Copy constructor (`bl_bit_set_init_weak()`).
  BLBitSet.from(BLBitSet other) {
    blBitSetInitWeak(this, other);
  }

  /// Move constructor (`other` becomes empty).
  BLBitSet.move(BLBitSet other) {
    d.copyFrom(other.d);
    other._initRangeInternal();
  }

  /// A BitSet that views (shares) the given detail.
  BLBitSet.view(super.d) : super.view();

  void _initRangeInternal([int startBit = 0, int endBit = 0]) {
    d.initStatic(const BLObjectInfo(kSSOEmptySignature));
    d.u32[0] = startBit;
    d.u32[1] = endBit;
  }

  /// `bl_bit_set_destroy()` (the port's explicit destructor).
  BLResult destroy() => blBitSetDestroy(this);

  BLResult reset() => blBitSetReset(this);

  void swap(BLObjectCore other) => d.swap(other.d);

  bool get isEmpty => blBitSetIsEmpty(this);

  int get segmentCount => blBitSetGetSegmentCount(this);

  int get segmentCapacity =>
      d.sso ? 0 : (d.impl! as BLBitSetImpl).segmentCapacity;

  /// `get_range(&start, &end)` - [out] receives `[start, end]`.
  bool getRange(List<int> out) => blBitSetGetRange(this, out);

  int get cardinality => blBitSetGetCardinality(this);

  int cardinalityInRange(int startBit, int endBit) =>
      blBitSetGetCardinalityInRange(this, startBit, endBit);

  BLResult getData(BLBitSetData out) => blBitSetGetData(this, out);

  bool hasBit(int bitIndex) => blBitSetHasBit(this, bitIndex);

  bool hasBitsInRange(int startBit, int endBit) =>
      blBitSetHasBitsInRange(this, startBit, endBit);

  bool subsumes(BLObjectCore other) => blBitSetSubsumes(this, other);

  bool intersects(BLObjectCore other) => blBitSetIntersects(this, other);

  bool equals(BLObjectCore other) => blBitSetEquals(this, other);

  int compare(BLObjectCore other) => blBitSetCompare(this, other);

  /// `assign(BLBitSetCore&&)`.
  BLResult assignMove(BLObjectCore other) => blBitSetAssignMove(this, other);

  /// `assign(const BLBitSetCore&)`.
  BLResult assign(BLObjectCore other) => blBitSetAssignWeak(this, other);

  BLResult assignDeep(BLObjectCore other) => blBitSetAssignDeep(this, other);

  BLResult assignRange(int startBit, int endBit) =>
      blBitSetAssignRange(this, startBit, endBit);

  BLResult assignWords(int startWord, List<int> wordData, int wordCount) =>
      blBitSetAssignWords(this, startWord, wordData, wordCount);

  BLResult clear() => blBitSetClear(this);

  BLResult shrink() => blBitSetShrink(this);

  BLResult optimize() => blBitSetOptimize(this);

  BLResult chop(int startBit, int endBit) =>
      blBitSetChop(this, startBit, endBit);

  BLResult truncate(int n) => blBitSetChop(this, 0, n);

  BLResult addBit(int bitIndex) => blBitSetAddBit(this, bitIndex);

  BLResult addRange(int rangeStartBit, int rangeEndBit) =>
      blBitSetAddRange(this, rangeStartBit, rangeEndBit);

  BLResult addWords(int startWord, List<int> wordData, int wordCount) =>
      blBitSetAddWords(this, startWord, wordData, wordCount);

  BLResult clearBit(int bitIndex) => blBitSetClearBit(this, bitIndex);

  BLResult clearRange(int rangeStartBit, int rangeEndBit) =>
      blBitSetClearRange(this, rangeStartBit, rangeEndBit);

  @override
  bool operator ==(Object other) => other is BLBitSet && equals(other);

  @override
  int get hashCode => cardinality.hashCode;
}

/// `BLBitSetBuilderCore`.
class BLBitSetBuilderCore {
  static const int kInvalidAreaIndex = 0xFFFFFFFF;

  int areaShift;
  int areaIndex = kInvalidAreaIndex;

  /// `area_words()` - `1 << (area_shift - 5)` words.
  final Uint32List areaWords;

  BLBitSetBuilderCore(this.areaShift)
      : areaWords = Uint32List((1 << areaShift) ~/ 32);
}

/// `BLBitSetBuilderT<BitCount>` (`BLBitSetBuilder` is
/// `BLBitSetBuilderT<512>`, the default [areaBitCount]).
final class BLBitSetBuilder extends BLBitSetBuilderCore {
  final int areaBitCount;
  BLBitSet? _bitSet;

  BLBitSetBuilder([BLBitSet? bitSet, this.areaBitCount = 512])
      : assert(areaBitCount >= 128 && (areaBitCount & (areaBitCount - 1)) == 0),
        _bitSet = bitSet,
        super(IntOps.ctz32(areaBitCount));

  bool get isValid => _bitSet != null;

  BLBitSet? get bitSet => _bitSet;

  BLResult reset([BLBitSet? bitSet]) {
    _bitSet = bitSet;
    areaShift = IntOps.ctz32(areaBitCount);
    areaIndex = BLBitSetBuilderCore.kInvalidAreaIndex;
    return BLResultCode.kSuccess;
  }

  BLResult addBit(int bitIndex) {
    final int areaIndex = bitIndex ~/ areaBitCount;
    if (this.areaIndex != areaIndex) {
      final BLResult r = blBitSetBuilderCommit(_bitSet!, this, areaIndex);
      if (r != BLResultCode.kSuccess) return r;
    }

    bitIndex &= areaBitCount - 1;
    areaWords[bitIndex ~/ 32] |= 0x80000000 >>> (bitIndex % 32);
    return BLResultCode.kSuccess;
  }

  BLResult addRange(int startBit, int endBit) =>
      blBitSetBuilderAddRange(_bitSet!, this, startBit, endBit);

  BLResult commit([int newAreaIndex = BLBitSetBuilderCore.kInvalidAreaIndex]) =>
      blBitSetBuilderCommit(_bitSet!, this, newAreaIndex);
}

/// `BLBitSetWordIterator`.
final class BLBitSetWordIterator {
  int _segmentPtr = 0;
  int _segmentEnd = 0;
  final BLBitSetData _data = BLBitSetData();
  int _wordIndex = 0;

  BLBitSetWordIterator([BLBitSet? bitSet]) {
    if (bitSet == null) {
      reset();
    } else {
      resetTo(bitSet);
    }
  }

  void reset() {
    _segmentPtr = 0;
    _segmentEnd = 0;
    _data.reset();
    _wordIndex = 0;
  }

  void resetTo(BLObjectCore bitSet) {
    blBitSetGetData(bitSet, _data);
    _segmentPtr = 0;
    _segmentEnd = _data.segmentCount;
    _wordIndex = _segmentPtr != _segmentEnd
        ? (_segStartWord(_data.segmentData, 0) - 1) & _M
        : _M;
  }

  int nextWord() {
    if (_segmentPtr == _segmentEnd) return 0;

    final Uint32List b = _data.segmentData;
    _wordIndex = (_wordIndex + 1) & _M;
    for (;;) {
      if (_segAllOnes(b, _segmentPtr)) {
        if (_wordIndex < _segRangeEndWord(b, _segmentPtr)) return _M;
      } else {
        final int endWord = _segDenseEndWord(b, _segmentPtr);
        while (_wordIndex < endWord) {
          final int bits = b[_segDataOffset(_segmentPtr) +
              (_wordIndex & (_kSegmentWordCount - 1))];
          if (bits != 0) return bits;
          _wordIndex++;
        }
      }

      if (++_segmentPtr == _segmentEnd) return 0;
      _wordIndex = _segStartWord(b, _segmentPtr);
    }
  }

  int get bitIndex => (_wordIndex * 32) & _M;

  int get wordIndex => _wordIndex;
}

/// Internal constants (`bl::BitSetInternal`) used by tests.
abstract final class BitSetInternal {
  static const int kInvalidIndex = _kInvalidIndex;
  static const int kSegmentWordCount = _kSegmentWordCount;
  static const int kSSOWordCount = _kSSOWordCount;
  static const int kLastWord = _kLastWord;
  static const int kSSOLastWord = _kSSOLastWord;
  static const int kSegmentBitCount = _kSegmentBitCount;
  static const int kSegmentBitMask = _kSegmentBitMask;

  /// `get_sso_word_index()`.
  static int getSsoWordIndex(BLObjectCore self) => _getSsoWordIndex(self);

  /// `get_sso_dense_info(self).start_bit()`.
  static int getSsoDenseStartBit(BLObjectCore self) =>
      _infoStartBit(_getSsoWordIndex(self));

  /// `get_impl()`.
  static BLBitSetImpl getImpl(BLObjectCore self) => _getImpl(self);
}
