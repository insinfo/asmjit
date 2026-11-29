// Port of blend2d/core/bitarray.h, bitarray_p.h and bitarray.cpp.
//
// SSO: up to 3 words (96 bits) live in `BLObjectDetail.u32[0..2]` with the
// size in the 'p' field, like upstream. Dynamic: [BLBitArrayImpl] holds the
// size/capacity (in bits) and a `Uint32List` of the word capacity. Impl
// sizes follow upstream (`sizeof(BLBitArrayImpl) = 8`, 4 bytes per word).
//
// Word data passed by upstream as `(const uint32_t* word_data, uint32_t
// word_count)` is a `List<int>` plus a count (and an optional offset).

import 'dart:typed_data';

import '../support/bitops.dart';
import '../support/intops.dart';
import 'api.dart';
import 'object.dart';
import 'result.dart';
import 'runtime.dart';
import 'var.dart' show blVarEqualsFuncs;

/// `bl::BitArrayOps` (`ParametrizedBitOps<BitOrder::kMSB, uint32_t>`).
const ParametrizedBitOps bitArrayOps = ParametrizedBitOps.msb32;

/// `BLBitArrayImpl`.
final class BLBitArrayImpl extends BLObjectImpl {
  /// Size in bit units.
  int size = 0;

  /// Capacity in bit units.
  int capacity = 0;

  /// `data()` - the words that follow the impl upstream.
  final Uint32List words;

  BLBitArrayImpl(int wordCapacity) : words = Uint32List(wordCapacity);
}

// bl::BitArray - Private - Commons
// ================================

const int _kSSOWordCount = 3;
const int _kSSOWordCapacity = _kSSOWordCount;
const int _kSSOBitCapacity = _kSSOWordCapacity * 32;
const int _kBitMask = 31;
const int _kImplHeaderSize = 8; // sizeof(BLBitArrayImpl)

const int _kSSOEmptySignature = BLObjectInfoBits.kMFlag |
    (BLObjectType.kBitArray << BLObjectInfoShift.kType);

int _bitIndexOf(int wordIndex) => wordIndex * 32;
int _wordIndexOf(int bitIndex) => bitIndex ~/ 32;

int _wordCountFromBitCount(int bitCount) => ((bitCount + _kBitMask) ~/ 32);

int _bitCountFromWordCount(int wordCount) {
  final int n = wordCount * 32;
  return n < 0xFFFFFFFF ? n : 0xFFFFFFFF;
}

int _implSizeFromWordCapacity(int wordCapacity) =>
    _kImplHeaderSize + wordCapacity * 4;

int _wordCapacityFromImplSize(int implSize) =>
    (implSize - _kImplHeaderSize) ~/ 4;

int _expandImplSize(int implSize) => blObjectExpandImplSize(implSize);

int _min(int a, int b) => b < a ? b : a;

BLBitArrayImpl _getImpl(BLObjectCore self) => self.d.impl! as BLBitArrayImpl;

bool _isImplMutable(BLBitArrayImpl impl) => ObjectInternal.isImplMutable(impl);

BLResult _retainInstance(BLObjectCore self, [int n = 1]) =>
    ObjectInternal.retainInstance(self, n);

BLResult _releaseImpl(BLBitArrayImpl impl) =>
    ObjectInternal.derefImplAndTestForce(impl)
        ? ObjectInternal.freeImpl(impl)
        : BLResultCode.kSuccess;

BLResult _releaseInstance(BLObjectCore self) => self.d.isRefCountedObject
    ? _releaseImpl(_getImpl(self))
    : BLResultCode.kSuccess;

BLResult _replaceInstance(BLObjectCore self, BLObjectCore other) {
  final BLObjectImpl? impl = self.d.impl;
  final BLObjectInfo info = self.d.info;
  self.d.copyFrom(other.d);
  return info.isRefCountedObject
      ? _releaseImpl(impl! as BLBitArrayImpl)
      : BLResultCode.kSuccess;
}

int _getSsoSize(BLObjectCore self) => self.d.pField;

/// `BitData` - data pointer (words) + size in bits.
final class _BitData {
  Uint32List data;
  int size;
  _BitData(this.data, this.size);
}

_BitData _unpack(BLObjectCore self) {
  if (self.d.sso) return _BitData(self.d.u32, self.d.pField);
  final BLBitArrayImpl impl = _getImpl(self);
  return _BitData(impl.words, impl.size);
}

int _getSize(BLObjectCore self) =>
    self.d.sso ? self.d.pField : _getImpl(self).size;

int _getCapacity(BLObjectCore self) =>
    self.d.sso ? _kSSOWordCount * 32 : _getImpl(self).capacity;

// bl::BitArray - Private - SSO Representation
// ===========================================

BLResult _initSso(BLObjectCore self, [int size = 0]) {
  self.d.initStatic(BLObjectInfo(_kSSOEmptySignature | (size & 0xFF)));
  return BLResultCode.kSuccess;
}

void _setSsoSize(BLObjectCore self, int newSize) {
  assert(self.d.sso);
  self.d.info = self.d.info
      .withField(BLObjectInfoShift.kP, BLObjectInfoBits.kPMask, newSize);
}

// bl::BitArray - Private - Memory Management
// ==========================================

BLResult _initDynamic(BLObjectCore self, int implSize, [int size = 0]) {
  assert(size <= 0xFFFFFFFF);
  final BLObjectInfo info =
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kBitArray);
  if (implSize > blObjectImplMaxSize) {
    return blMakeError(BLResultCode.kErrorOutOfMemory);
  }
  final int wordCapacity = _wordCapacityFromImplSize(implSize);
  final BLBitArrayImpl impl = BLBitArrayImpl(wordCapacity);
  final BLResult r = blObjectAllocImpl(self, info.bits, impl, implSize);
  if (r != BLResultCode.kSuccess) return r;

  impl.capacity = _bitCountFromWordCount(wordCapacity);
  impl.size = size;
  return BLResultCode.kSuccess;
}

void _fillWords(Uint32List data, int offset, int value, int count) {
  for (int i = 0; i < count; i++) {
    data[offset + i] = value;
  }
}

void _copyWords(
    Uint32List dst, int dstOffset, List<int> src, int srcOffset, int count) {
  for (int i = 0; i < count; i++) {
    dst[dstOffset + i] = src[srcOffset + i];
  }
}

// bl::BitArray - Private - Modify Op
// ==================================

/// A helper function that makes the BitArray mutable, but only if `from` is
/// within its bounds.
BLResult _makeMutableForModifyOp(
    BLObjectCore self, int from, List<_BitData?> out) {
  if (self.d.sso) {
    final int size = _getSsoSize(self);
    if (from >= size) return blMakeError(BLResultCode.kErrorInvalidValue);

    out[0] = _BitData(self.d.u32, _getSsoSize(self));
    return BLResultCode.kSuccess;
  } else {
    final BLBitArrayImpl selfImpl = _getImpl(self);
    final int size = selfImpl.size;

    if (from >= size) return blMakeError(BLResultCode.kErrorInvalidValue);

    if (_isImplMutable(selfImpl)) {
      out[0] = _BitData(selfImpl.words, size);
      return BLResultCode.kSuccess;
    }

    final BLObjectCore newO = BLObjectCore();
    if (size <= _kSSOBitCapacity) {
      // NOTE: Upstream doesn't copy the shared words to the new SSO storage
      // here (the content is lost); the port keeps that behaviour.
      _initSso(newO, size);
      out[0] = _BitData(self.d.u32, size);
      return _replaceInstance(self, newO);
    }

    final BLResult r = _initDynamic(
        newO, _implSizeFromWordCapacity(_wordCountFromBitCount(size)), size);
    if (r != BLResultCode.kSuccess) return r;
    // NOTE: Upstream doesn't copy the shared words to the new impl either.
    out[0] = _BitData(_getImpl(newO).words, size);
    return _replaceInstance(self, newO);
  }
}

/// Returns the original size of the BitArray in `bitIndexOut[0]` (basically
/// the index where to append the bits).
BLResult _makeMutableForAppendOp(BLObjectCore self, int appendBitCount,
    List<int> bitIndexOut, List<_BitData?> out) {
  assert(appendBitCount > 0);

  _BitData d;
  if (self.d.sso) {
    d = _BitData(self.d.u32, _getSsoSize(self));
    bitIndexOut[0] = d.size;

    final int remainingCapacity = _kSSOBitCapacity - d.size;
    if (appendBitCount <= remainingCapacity) {
      final int newSize = d.size + appendBitCount;
      _setSsoSize(self, newSize);
      out[0] = _BitData(d.data, newSize);
      return BLResultCode.kSuccess;
    }

    if (appendBitCount > 0xFFFFFFFF - d.size) {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }
  } else {
    final BLBitArrayImpl selfImpl = _getImpl(self);
    d = _BitData(selfImpl.words, selfImpl.size);
    bitIndexOut[0] = d.size;

    final int remainingCapacity = selfImpl.capacity - d.size;
    final bool mutable = _isImplMutable(selfImpl);

    if (mutable && appendBitCount <= remainingCapacity) {
      final int newSize = d.size + appendBitCount;
      final int fromWord = _wordIndexOf(d.size + _kBitMask);
      final int lastWord = _wordIndexOf(newSize - 1);

      _fillWords(d.data, fromWord, 0, lastWord - fromWord + 1);
      selfImpl.size = newSize;

      out[0] = _BitData(d.data, newSize);
      return BLResultCode.kSuccess;
    }
  }

  // `IntOps::add_overflow()` on `size_t` (64-bit size model).
  final int newSize = d.size + appendBitCount;

  final int oldWordCount = _wordCountFromBitCount(d.size);
  final int newWordCount = _wordCountFromBitCount(newSize);
  final int implSize = _implSizeFromWordCapacity(newWordCount);

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = _initDynamic(newO, _expandImplSize(implSize), newSize);
  if (r != BLResultCode.kSuccess) return r;

  final BLBitArrayImpl newImpl = _getImpl(newO);
  _copyWords(newImpl.words, 0, d.data, 0, oldWordCount);
  _fillWords(newImpl.words, oldWordCount, 0, newWordCount - oldWordCount);

  out[0] = _BitData(newImpl.words, newSize);
  return _replaceInstance(self, newO);
}

// bl::BitArray - Private - Combine Op
// ===================================

BLResult _combineWordData(BitOperator bitOp, _BitData d, int bitIndex,
    List<int> wordData, int wordOffset, int wordCount) {
  const ParametrizedBitOps ops = bitArrayOps;

  final int bitEnd = bitIndex + _min(_bitIndexOf(wordCount), d.size - bitIndex);
  int bitCount = bitEnd - bitIndex;

  final int wordIndex = _wordIndexOf(bitIndex);
  final Uint32List dst = d.data;
  final int bitShift = bitIndex & _kBitMask;

  // Special case - if `word_data` is aligned to a word boundary, we don't
  // have to shift the input BitWords.
  if (bitShift == 0) {
    wordCount = _min(_wordCountFromBitCount(bitCount), wordCount);

    final int endBitCount = bitEnd & _kBitMask;
    final int end = wordCount - (endBitCount != 0 ? 1 : 0);

    ops.bitArrayCombineWords(bitOp, dst, wordIndex, wordData, wordOffset, end);
    if (endBitCount != 0) {
      dst[wordIndex + end] = bitOp.opMasked(dst[wordIndex + end],
          wordData[wordOffset + end], ops.nonZeroStartMask(endBitCount));
    }

    return BLResultCode.kSuccess;
  }

  int w = wordData[wordOffset];
  final int bitShiftInv = 32 - bitShift;

  // Special case - if the number of processed bits is less than number of
  // the remaining bits in the current BitWord.
  if (bitCount <= bitShiftInv) {
    final int mask = ops.nonZeroStartMaskAt(bitCount, bitShift);
    dst[wordIndex] =
        bitOp.opMasked(dst[wordIndex], ops.shiftToEnd(w, bitShift), mask);
    return BLResultCode.kSuccess;
  }

  // Process the first BitWord, which is not fully combined (must combine
  // under a write-mask).
  dst[wordIndex] = bitOp.opMasked(dst[wordIndex], ops.shiftToEnd(w, bitShift),
      ops.nonZeroEndMask(bitShiftInv));
  bitCount -= bitShiftInv;

  // Process guaranteed BitWord quantities.
  int i = 1;
  final int n = _wordIndexOf(bitCount);

  while (i <= n) {
    final int prevWordBits = ops.shiftToStart(w, bitShiftInv);
    w = wordData[wordOffset + i];
    dst[wordIndex + i] = bitOp.op(
        dst[wordIndex + i], prevWordBits | ops.shiftToEnd(w, bitShift));
    i++;
  }

  bitCount &= _kBitMask;
  if (bitCount == 0) return BLResultCode.kSuccess;

  int lastWordBits = ops.shiftToStart(w, bitShiftInv);
  if (bitShiftInv < bitCount) {
    // NOTE: Upstream can read one word past `word_data` here; the bits it
    // contributes are always masked out below, so a missing word reads as 0.
    final int k = wordOffset + i;
    lastWordBits |=
        ops.shiftToEnd(k < wordData.length ? wordData[k] : 0, bitShift);
  }

  dst[wordIndex + i] = bitOp.opMasked(
      dst[wordIndex + i], lastWordBits, ops.nonZeroStartMask(bitCount));
  return BLResultCode.kSuccess;
}

// bl::BitArray - API - Init & Destroy
// ===================================

/// `bl_bit_array_init()`.
BLResult blBitArrayInit(BLObjectCore self) => _initSso(self);

/// `bl_bit_array_init_move()`.
BLResult blBitArrayInitMove(BLObjectCore self, BLObjectCore other) {
  assert(other.d.isBitArray);
  final BLObjectDetail tmp = other.d.clone();
  _initSso(other);
  self.d.copyFrom(tmp);
  return BLResultCode.kSuccess;
}

/// `bl_bit_array_init_weak()`.
BLResult blBitArrayInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isBitArray);
  self.d.copyFrom(other.d);
  return _retainInstance(self);
}

/// `bl_bit_array_destroy()`.
BLResult blBitArrayDestroy(BLObjectCore self) {
  assert(self.d.isBitArray);
  return _releaseInstance(self);
}

// bl::BitArray - API - Reset
// ==========================

/// `bl_bit_array_reset()`.
BLResult blBitArrayReset(BLObjectCore self) {
  assert(self.d.isBitArray);
  _releaseInstance(self);
  return _initSso(self);
}

// bl::BitArray - API - Assign
// ===========================

/// `bl_bit_array_assign_move()`.
BLResult blBitArrayAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isBitArray);
  assert(other.d.isBitArray);
  final BLObjectCore tmp = BLObjectCore.view(other.d.clone());
  _initSso(other);
  return _replaceInstance(self, tmp);
}

/// `bl_bit_array_assign_weak()`.
BLResult blBitArrayAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isBitArray);
  assert(other.d.isBitArray);
  _retainInstance(other);
  return _replaceInstance(self, other);
}

/// `bl_bit_array_assign_words()`.
///
/// Deviation: upstream's dynamic path has an inverted capacity condition and
/// copies `word_count` words into a 3-word SSO storage when the words don't
/// fit the impl (a stack buffer overflow when `word_count > 3`). The port
/// takes that path only when the words fit SSO and otherwise allocates a new
/// impl (what the code below that condition does), see the report in
/// test/blend2d/bits_upstream_test.dart.
BLResult blBitArrayAssignWords(
    BLObjectCore self, List<int> wordData, int wordCount,
    [int wordOffset = 0]) {
  assert(self.d.isBitArray);

  if (self.d.sso) {
    if (wordCount <= _kSSOWordCapacity) {
      _setSsoSize(self, wordCount * 32);
      _copyWords(self.d.u32, 0, wordData, wordOffset, wordCount);
      _fillWords(self.d.u32, wordCount, 0, _kSSOWordCapacity - wordCount);
      return BLResultCode.kSuccess;
    }
  } else {
    final BLBitArrayImpl selfImpl = _getImpl(self);
    final int capacityInWords = _wordCountFromBitCount(selfImpl.capacity);
    final bool immutable = !_isImplMutable(selfImpl);

    if ((immutable || wordCount > capacityInWords) &&
        wordCount <= _kSSOWordCapacity) {
      final BLObjectCore newO = BLObjectCore();
      _initSso(newO, wordCount * 32);
      _copyWords(newO.d.u32, 0, wordData, wordOffset, wordCount);
      return _replaceInstance(self, newO);
    }
  }

  final BLObjectCore newO = BLObjectCore();
  final BLResult r = _initDynamic(newO, _implSizeFromWordCapacity(wordCount));
  if (r != BLResultCode.kSuccess) return r;

  final BLBitArrayImpl newImpl = _getImpl(newO);
  _copyWords(newImpl.words, 0, wordData, wordOffset, wordCount);
  return _replaceInstance(self, newO);
}

// bl::BitArray - API - Accessors
// ==============================

/// `bl_bit_array_is_empty()`.
bool blBitArrayIsEmpty(BLObjectCore self) {
  assert(self.d.isBitArray);
  return _getSize(self) == 0;
}

/// `bl_bit_array_get_size()`.
int blBitArrayGetSize(BLObjectCore self) {
  assert(self.d.isBitArray);
  return _getSize(self);
}

/// `bl_bit_array_get_word_count()`.
int blBitArrayGetWordCount(BLObjectCore self) {
  assert(self.d.isBitArray);
  return _wordCountFromBitCount(_getSize(self));
}

/// `bl_bit_array_get_capacity()`.
int blBitArrayGetCapacity(BLObjectCore self) {
  assert(self.d.isBitArray);
  return _getCapacity(self);
}

/// `bl_bit_array_get_data()` - the word storage (SSO storage is the detail
/// itself: only the first [blBitArrayGetWordCount] words are meaningful).
Uint32List blBitArrayGetData(BLObjectCore self) {
  assert(self.d.isBitArray);
  return _unpack(self).data;
}

/// `bl_bit_array_get_cardinality()`.
int blBitArrayGetCardinality(BLObjectCore self) {
  assert(self.d.isBitArray);
  final _BitData d = _unpack(self);

  if (d.size == 0) return 0;

  final PopCounterHarleySeal32 counter = PopCounterHarleySeal32();
  counter.addArray(d.data, 0, _wordCountFromBitCount(d.size));
  return counter.get();
}

/// `bl_bit_array_get_cardinality_in_range()`.
int blBitArrayGetCardinalityInRange(
    BLObjectCore self, int startBit, int endBit) {
  assert(self.d.isBitArray);
  const ParametrizedBitOps ops = bitArrayOps;
  final _BitData d = _unpack(self);

  final int start = startBit;
  final int end = _min(endBit, d.size);

  if (start >= end) return 0;

  final int startWord = _wordIndexOf(start);
  final int lastWord = _wordIndexOf(end - 1);

  final PopCounterHarleySeal32 counter = PopCounterHarleySeal32();
  if (startWord == lastWord) {
    // Special case - the range is within a single BitWord.
    final int mask = ops.nonZeroStartMaskAt(end - start, startBit & 31);
    counter.addItem(d.data[startWord] & mask);
  } else {
    final int startMask = ops.nonZeroEndMask(32 - (start & _kBitMask));
    final int endMask = ops.nonZeroStartMask(((end - 1) & _kBitMask) + 1);

    counter.addItem(d.data[startWord] & startMask);
    counter.addArray(d.data, startWord + 1, lastWord - startWord - 1);
    counter.addItem(d.data[lastWord] & endMask);
  }
  return counter.get();
}

/// `bl_bit_array_has_bit()`.
bool blBitArrayHasBit(BLObjectCore self, int bitIndex) {
  assert(self.d.isBitArray);
  final _BitData d = _unpack(self);

  if (bitIndex >= d.size) return false;

  return bitArrayOps.bitArrayTestBit(d.data, bitIndex);
}

/// `bl_bit_array_has_bits_in_range()`.
bool blBitArrayHasBitsInRange(BLObjectCore self, int startBit, int endBit) {
  assert(self.d.isBitArray);
  const ParametrizedBitOps ops = bitArrayOps;
  final _BitData d = _unpack(self);

  final int start = startBit;
  final int end = _min(d.size, endBit);

  if (start >= end) return false;

  final int startWord = _wordIndexOf(start);
  final int endWord = _wordIndexOf(end);

  if (startWord == endWord) {
    // Special case - the range is within a single BitWord.
    final int mask = ops.nonZeroStartMaskAt(end - start, start & 31);
    return (d.data[startWord] & mask) != 0;
  }

  final int startMask = ops.nonZeroEndMask(32 - (start & _kBitMask));
  if ((d.data[startWord] & startMask) != 0) return true;

  for (int i = startWord + 1; i < endWord; i++) {
    if (d.data[i] != 0) return true;
  }

  // NOTE: When `end` is aligned to a word, upstream computes
  // `non_zero_start_mask(0)`, which is all ones (see bitops.dart), and reads
  // the word at `end_word`, which is outside of the BitArray: the info word
  // of the detail in SSO mode (so a 96-bit SSO BitArray reports bits in
  // [0, 96) even if all are zero) or stale words of the impl. The port reads
  // the same words; a word past the impl's capacity (heap memory upstream)
  // reads as zero.
  final int endMask = ops.nonZeroStartMask(end & _kBitMask);
  final int endWordBits = endWord < d.data.length ? d.data[endWord] : 0;
  return (endWordBits & endMask) != 0;
}

// bl::BitArray - API - Testing
// ============================

/// `bl_bit_array_subsumes()`.
bool blBitArraySubsumes(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isBitArray);
  assert(b.d.isBitArray);

  final _BitData ad = _unpack(a);
  final _BitData bd = _unpack(b);

  final int sharedWordCount = _wordCountFromBitCount(_min(ad.size, bd.size));
  for (int i = 0; i < sharedWordCount; i++) {
    if ((ad.data[i] & bd.data[i]) != bd.data[i]) return false;
  }

  final int bWordCount = _wordCountFromBitCount(bd.size);
  for (int i = sharedWordCount; i < bWordCount; i++) {
    if (bd.data[i] != 0) return false;
  }

  return true;
}

/// `bl_bit_array_intersects()`.
bool blBitArrayIntersects(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isBitArray);
  assert(b.d.isBitArray);

  final _BitData ad = _unpack(a);
  final _BitData bd = _unpack(b);

  final int sharedWordCount = _wordCountFromBitCount(_min(ad.size, bd.size));
  for (int i = 0; i < sharedWordCount; i++) {
    if ((ad.data[i] & bd.data[i]) != 0) return true;
  }

  return false;
}

/// `bl_bit_array_get_range()` - returns `(found, start, end)` in [out]
/// (`[start, end]`).
bool blBitArrayGetRange(BLObjectCore self, List<int> out) {
  assert(self.d.isBitArray);
  const ParametrizedBitOps ops = bitArrayOps;
  final _BitData d = _unpack(self);

  final int wordCount = _wordCountFromBitCount(d.size);

  for (int i = 0; i < wordCount; i++) {
    int bits = d.data[i];
    if (bits != 0) {
      final int start = _bitIndexOf(i) + ops.countZerosFromStart(bits);

      for (int j = wordCount; j != 0; j--) {
        bits = d.data[j - 1];
        if (bits != 0) {
          final int end = _bitIndexOf(j) - ops.countZerosFromEnd(bits);
          out[0] = start;
          out[1] = end;
          return true;
        }
      }
    }
  }

  // There are no bits set in this BitArray.
  out[0] = 0;
  out[1] = 0;
  return false;
}

// bl::BitArray - API - Equality & Comparison
// ==========================================

/// `bl_bit_array_equals()`.
bool blBitArrayEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isBitArray);
  assert(b.d.isBitArray);

  final _BitData ad = _unpack(a);
  final _BitData bd = _unpack(b);

  if (ad.size != bd.size) return false;

  final int wordCount = _wordCountFromBitCount(ad.size);
  for (int i = 0; i < wordCount; i++) {
    if (ad.data[i] != bd.data[i]) return false;
  }

  return true;
}

/// `bl_bit_array_compare()`.
int blBitArrayCompare(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isBitArray);
  assert(b.d.isBitArray);

  final _BitData ad = _unpack(a);
  final _BitData bd = _unpack(b);

  final int minSize = _min(ad.size, bd.size);
  final int wordCount = _wordCountFromBitCount(minSize);

  // We don't need any masking here - bits in a BitWord that are outside of a
  // BitArray range must be zero.
  for (int i = 0; i < wordCount; i++) {
    if (ad.data[i] != bd.data[i]) {
      return bitArrayOps.compare(ad.data[i], bd.data[i]);
    }
  }

  return ad.size < bd.size ? -1 : (ad.size > bd.size ? 1 : 0);
}

// bl::BitArray - API - Manipulation - Clear
// =========================================

/// `bl_bit_array_clear()`.
BLResult blBitArrayClear(BLObjectCore self) {
  assert(self.d.isBitArray);

  if (self.d.sso) return _initSso(self);

  final BLBitArrayImpl selfImpl = _getImpl(self);
  if (_isImplMutable(selfImpl)) {
    selfImpl.size = 0;
    return BLResultCode.kSuccess;
  } else {
    _releaseInstance(self);
    _initSso(self);
    return BLResultCode.kSuccess;
  }
}

// bl::BitArray - API - Manipulation - Resize
// ==========================================

/// `bl_bit_array_resize()`.
BLResult blBitArrayResize(BLObjectCore self, int nBits) {
  assert(self.d.isBitArray);
  const ParametrizedBitOps ops = bitArrayOps;

  _BitData d;
  if (self.d.sso) {
    d = _BitData(self.d.u32, _getSsoSize(self));
    if (nBits <= _kSSOBitCapacity) {
      if (nBits < d.size) {
        // SSO mode requires ALL bits outside of the range to be set to zero.
        int i = _wordIndexOf(nBits);

        if ((nBits & _kBitMask) != 0) {
          d.data[i] &= ops.nonZeroStartMask(nBits & _kBitMask);
          i++;
        }

        while (i < _kSSOWordCapacity) {
          d.data[i++] = 0;
        }
      }

      _setSsoSize(self, nBits);
      return BLResultCode.kSuccess;
    }
  } else {
    final BLBitArrayImpl selfImpl = _getImpl(self);
    final bool immutable = !_isImplMutable(selfImpl);

    d = _BitData(selfImpl.words, selfImpl.size);
    if (!immutable && nBits <= selfImpl.capacity) {
      if (nBits < d.size) {
        final int i = _wordIndexOf(nBits);
        if ((nBits & _kBitMask) != 0) {
          d.data[i] &= ops.nonZeroStartMask(nBits & _kBitMask);
        }
      } else {
        final int from = _wordIndexOf(d.size + _kBitMask);
        final int end = _wordCountFromBitCount(nBits);
        _fillWords(d.data, from, 0, end - from);
      }

      selfImpl.size = nBits;
      return BLResultCode.kSuccess;
    }
  }

  final BLObjectCore newO = BLObjectCore();
  Uint32List dst;

  if (nBits <= _kSSOBitCapacity) {
    _initSso(newO, nBits);
    dst = newO.d.u32;
  } else {
    final int implSize =
        _implSizeFromWordCapacity(_wordCountFromBitCount(nBits));
    final BLResult r = _initDynamic(newO, implSize, nBits);
    if (r != BLResultCode.kSuccess) return r;
    dst = _getImpl(newO).words;
  }

  final int bitCount = _min(nBits, d.size);
  final int wordCount = _wordCountFromBitCount(bitCount);

  _copyWords(dst, 0, d.data, 0, wordCount);

  final int lastWordBitCount = bitCount & _kBitMask;
  if (lastWordBitCount != 0) {
    dst[wordCount - 1] &= ops.nonZeroStartMask(lastWordBitCount);
  }

  return _replaceInstance(self, newO);
}

// bl::BitArray - API - Manipulation - Reserve
// ===========================================

/// `bl_bit_array_reserve()`.
BLResult blBitArrayReserve(BLObjectCore self, int nBits) {
  assert(self.d.isBitArray);

  _BitData d;
  if (self.d.sso) {
    if (nBits <= _kSSOBitCapacity) return BLResultCode.kSuccess;
    d = _BitData(self.d.u32, _getSsoSize(self));
  } else {
    final BLBitArrayImpl selfImpl = _getImpl(self);
    final bool immutable = !_isImplMutable(selfImpl);

    if (!immutable && nBits <= selfImpl.capacity) return BLResultCode.kSuccess;

    d = _BitData(selfImpl.words, selfImpl.size);
  }

  // Deviation: a shared (immutable) dynamic BitArray always takes this path,
  // even when `nBits < size`; upstream then allocates `nBits` bits and copies
  // `size` bits into them (a heap overflow, proven by running upstream with
  // libgmalloc). The port allocates at least `size` bits in that case.
  final int implSize = _implSizeFromWordCapacity(
      _wordCountFromBitCount(nBits < d.size ? d.size : nBits));
  final BLObjectCore newO = BLObjectCore();
  final BLResult r = _initDynamic(newO, implSize, d.size);
  if (r != BLResultCode.kSuccess) return r;

  final BLBitArrayImpl newImpl = _getImpl(newO);
  _copyWords(newImpl.words, 0, d.data, 0, _wordCountFromBitCount(d.size));
  return _replaceInstance(self, newO);
}

// bl::BitArray - API - Manipulation - Shrink
// ==========================================

/// `bl_bit_array_shrink()`.
BLResult blBitArrayShrink(BLObjectCore self) {
  assert(self.d.isBitArray);

  if (self.d.sso) return BLResultCode.kSuccess;

  final BLBitArrayImpl impl = _getImpl(self);
  final int size = impl.size;
  final int capacity = impl.capacity;

  if (size <= _kSSOBitCapacity) {
    final BLObjectCore newO = BLObjectCore();
    _initSso(newO, size);
    _copyWords(newO.d.u32, 0, impl.words, 0, _wordCountFromBitCount(size));
    return _replaceInstance(self, newO);
  }

  final int currentImplSize =
      _implSizeFromWordCapacity(_wordCountFromBitCount(capacity));
  final int optimalImplSize =
      _implSizeFromWordCapacity(_wordCountFromBitCount(size));

  if (optimalImplSize + blObjectImplAlignment <= currentImplSize) {
    final BLObjectCore newO = BLObjectCore();
    final BLResult r = _initDynamic(newO, optimalImplSize, size);
    if (r != BLResultCode.kSuccess) return r;

    final BLBitArrayImpl newImpl = _getImpl(newO);
    _copyWords(newImpl.words, 0, impl.words, 0, _wordCountFromBitCount(size));
    return _replaceInstance(self, newO);
  }

  return BLResultCode.kSuccess;
}

// bl::BitArray - API - Manipulation - Set / Fill
// ==============================================

/// `bl_bit_array_set_bit()`.
BLResult blBitArraySetBit(BLObjectCore self, int bitIndex) {
  assert(self.d.isBitArray);
  final List<_BitData?> d = <_BitData?>[null];
  final BLResult r = _makeMutableForModifyOp(self, bitIndex, d);
  if (r != BLResultCode.kSuccess) return r;

  bitArrayOps.bitArraySetBit(d[0]!.data, bitIndex);
  return BLResultCode.kSuccess;
}

/// `bl_bit_array_fill_range()`.
BLResult blBitArrayFillRange(BLObjectCore self, int startBit, int endBit) {
  assert(self.d.isBitArray);

  if (startBit >= endBit) return blMakeError(BLResultCode.kErrorInvalidValue);

  final List<_BitData?> d = <_BitData?>[null];
  final BLResult r = _makeMutableForModifyOp(self, startBit, d);
  if (r != BLResultCode.kSuccess) return r;

  final int end = _min(endBit, d[0]!.size);
  bitArrayOps.bitArrayFill(d[0]!.data, startBit, end - startBit);
  return BLResultCode.kSuccess;
}

/// `bl_bit_array_fill_words()`.
BLResult blBitArrayFillWords(
    BLObjectCore self, int bitIndex, List<int> wordData, int wordCount,
    [int wordOffset = 0]) {
  assert(self.d.isBitArray);
  final List<_BitData?> d = <_BitData?>[null];
  final BLResult r = _makeMutableForModifyOp(self, bitIndex, d);
  if (r != BLResultCode.kSuccess) return r;

  _combineWordData(
      BitOperator.or, d[0]!, bitIndex, wordData, wordOffset, wordCount);
  return BLResultCode.kSuccess;
}

// bl::BitArray - API - Manipulation - Clear
// =========================================

/// `bl_bit_array_clear_bit()`.
BLResult blBitArrayClearBit(BLObjectCore self, int bitIndex) {
  assert(self.d.isBitArray);
  final List<_BitData?> d = <_BitData?>[null];
  final BLResult r = _makeMutableForModifyOp(self, bitIndex, d);
  if (r != BLResultCode.kSuccess) return r;

  bitArrayOps.bitArrayClearBit(d[0]!.data, bitIndex);
  return BLResultCode.kSuccess;
}

/// `bl_bit_array_clear_range()`.
BLResult blBitArrayClearRange(BLObjectCore self, int startBit, int endBit) {
  assert(self.d.isBitArray);

  if (startBit >= endBit) return blMakeError(BLResultCode.kErrorInvalidValue);

  final List<_BitData?> d = <_BitData?>[null];
  final BLResult r = _makeMutableForModifyOp(self, startBit, d);
  if (r != BLResultCode.kSuccess) return r;

  final int end = _min(endBit, d[0]!.size);
  bitArrayOps.bitArrayClear(d[0]!.data, startBit, end - startBit);
  return BLResultCode.kSuccess;
}

/// `bl_bit_array_clear_word()`.
BLResult blBitArrayClearWord(BLObjectCore self, int bitIndex, int wordValue) =>
    blBitArrayClearWords(self, bitIndex, <int>[wordValue], 1);

/// `bl_bit_array_clear_words()`.
BLResult blBitArrayClearWords(
    BLObjectCore self, int bitIndex, List<int> wordData, int wordCount,
    [int wordOffset = 0]) {
  assert(self.d.isBitArray);
  final List<_BitData?> d = <_BitData?>[null];
  final BLResult r = _makeMutableForModifyOp(self, bitIndex, d);
  if (r != BLResultCode.kSuccess) return r;

  _combineWordData(
      BitOperator.andNot, d[0]!, bitIndex, wordData, wordOffset, wordCount);
  return BLResultCode.kSuccess;
}

// bl::BitArray - API - Manipulation - Replace
// ===========================================

/// `bl_bit_array_replace_op()` - returns the (zeroed) word storage of
/// [nBits] bits in [dataOut] (`[0]`).
BLResult blBitArrayReplaceOp(
    BLObjectCore self, int nBits, List<Uint32List?> dataOut) {
  assert(self.d.isBitArray);

  final BLObjectCore newO = BLObjectCore();
  final int wordCount = _wordCountFromBitCount(nBits);
  Uint32List dst;

  // Not a real loop, just to be able to jump to the end.
  do {
    if (self.d.sso) {
      if (nBits <= _kSSOBitCapacity) {
        _initSso(self, nBits);
        dataOut[0] = self.d.u32;
        return BLResultCode.kSuccess;
      }
    } else {
      final BLBitArrayImpl selfImpl = _getImpl(self);
      final bool immutable = !_isImplMutable(selfImpl);

      if (!immutable && nBits <= selfImpl.capacity) {
        dst = selfImpl.words;
        selfImpl.size = nBits;
        // Using the passed instance's Impl, it's mutable and it has enough
        // capacity.
        break;
      } else if (nBits <= _kSSOBitCapacity) {
        _releaseInstance(self);
        _initSso(self, nBits);
        dataOut[0] = self.d.u32;
        return BLResultCode.kSuccess;
      }
    }

    final int implSize =
        _implSizeFromWordCapacity(_wordCountFromBitCount(nBits));
    final BLResult r = _initDynamic(newO, implSize, nBits);
    if (r != BLResultCode.kSuccess) return r;

    _releaseInstance(self);
    dst = _getImpl(newO).words;
    self.d.copyFrom(newO.d);
  } while (false);

  _fillWords(dst, 0, 0, wordCount);
  dataOut[0] = dst;
  return BLResultCode.kSuccess;
}

/// `bl_bit_array_replace_bit()`.
BLResult blBitArrayReplaceBit(BLObjectCore self, int bitIndex, bool bitValue) {
  assert(self.d.isBitArray);
  return bitValue
      ? blBitArraySetBit(self, bitIndex)
      : blBitArrayClearBit(self, bitIndex);
}

/// `bl_bit_array_replace_word()`.
BLResult blBitArrayReplaceWord(BLObjectCore self, int bitIndex, int wordValue) {
  assert(self.d.isBitArray);
  return blBitArrayReplaceWords(self, bitIndex, <int>[wordValue], 1);
}

/// `bl_bit_array_replace_words()`.
BLResult blBitArrayReplaceWords(
    BLObjectCore self, int bitIndex, List<int> wordData, int wordCount,
    [int wordOffset = 0]) {
  assert(self.d.isBitArray);
  final List<_BitData?> d = <_BitData?>[null];
  final BLResult r = _makeMutableForModifyOp(self, bitIndex, d);
  if (r != BLResultCode.kSuccess) return r;

  _combineWordData(
      BitOperator.assign, d[0]!, bitIndex, wordData, wordOffset, wordCount);
  return BLResultCode.kSuccess;
}

// bl::BitArray - API - Manipulation - Append
// ==========================================

/// `bl_bit_array_append_bit()`.
BLResult blBitArrayAppendBit(BLObjectCore self, bool bitValue) {
  assert(self.d.isBitArray);

  final List<_BitData?> d = <_BitData?>[null];
  final List<int> bitIndex = <int>[0];
  final BLResult r = _makeMutableForAppendOp(self, 1, bitIndex, d);
  if (r != BLResultCode.kSuccess) return r;

  bitArrayOps.bitArrayOrBit(d[0]!.data, bitIndex[0], bitValue);
  return BLResultCode.kSuccess;
}

/// `bl_bit_array_append_word()`.
BLResult blBitArrayAppendWord(BLObjectCore self, int wordValue) =>
    blBitArrayAppendWords(self, <int>[wordValue], 1);

/// `bl_bit_array_append_words()`.
BLResult blBitArrayAppendWords(
    BLObjectCore self, List<int> wordData, int wordCount,
    [int wordOffset = 0]) {
  assert(self.d.isBitArray);

  if (wordCount == 0) return BLResultCode.kSuccess;

  final List<_BitData?> d = <_BitData?>[null];
  final List<int> bitIndex = <int>[0];
  final BLResult r = _makeMutableForAppendOp(self, wordCount * 32, bitIndex, d);
  if (r != BLResultCode.kSuccess) return r;

  _combineWordData(
      BitOperator.or, d[0]!, bitIndex[0], wordData, wordOffset, wordCount);
  return BLResultCode.kSuccess;
}

// bl::BitArray - Runtime Registration
// ===================================

/// `bl_bit_array_rt_init()`.
void blBitArrayRtInit(BLRuntimeContext rt) {
  _initSso(blObjectDefaultsRaw[BLObjectType.kBitArray]);
  // `bl_var_equals()` calls `bl_bit_array_equals()` (see var.dart).
  blVarEqualsFuncs[BLObjectType.kBitArray] = blBitArrayEquals;
}

// BLBitArray - C++ API
// ====================

/// `BLBitArray` - a dense bit array.
final class BLBitArray extends BLObjectCore {
  /// `kSSOWordCount`.
  static const int kSSOWordCount = _kSSOWordCount;

  /// `kSSOEmptySignature`.
  static const int kSSOEmptySignature = _kSSOEmptySignature;

  /// Default constructed (empty SSO) bit array.
  BLBitArray() {
    d.initStatic(const BLObjectInfo(kSSOEmptySignature));
  }

  /// Copy constructor (`bl_bit_array_init_weak()`).
  BLBitArray.from(BLBitArray other) {
    blBitArrayInitWeak(this, other);
  }

  /// Move constructor (`other` becomes empty).
  BLBitArray.move(BLBitArray other) {
    d.copyFrom(other.d);
    other.d.initStatic(const BLObjectInfo(kSSOEmptySignature));
  }

  /// A bit array that views (shares) the given detail (`dcast()` of an
  /// object known to be a BLBitArray).
  BLBitArray.view(super.d) : super.view();

  BLBitArrayImpl get _impl => d.impl! as BLBitArrayImpl;

  /// `bl_bit_array_destroy()` (the port's explicit destructor).
  BLResult destroy() => blBitArrayDestroy(this);

  BLResult reset() {
    final BLResult result = blBitArrayReset(this);
    assert(result == BLResultCode.kSuccess);
    assert(d.infoBits == kSSOEmptySignature);
    return result;
  }

  void swap(BLObjectCore other) => d.swap(other.d);

  bool get isEmpty => blBitArrayIsEmpty(this);

  int get size => d.sso ? d.pField : _impl.size;

  int get wordCount => (size + 31) ~/ 32;

  int get capacity => d.sso ? kSSOWordCount * 32 : _impl.capacity;

  int get cardinality => blBitArrayGetCardinality(this);

  int cardinalityInRange(int startBit, int endBit) =>
      blBitArrayGetCardinalityInRange(this, startBit, endBit);

  /// `data()` - the word storage (see [blBitArrayGetData]).
  Uint32List get data => d.sso ? d.u32 : _impl.words;

  bool hasBit(int bitIndex) => blBitArrayHasBit(this, bitIndex);

  bool hasBitsInRange(int startBit, int endBit) =>
      blBitArrayHasBitsInRange(this, startBit, endBit);

  bool subsumes(BLObjectCore other) => blBitArraySubsumes(this, other);

  bool intersects(BLObjectCore other) => blBitArrayIntersects(this, other);

  bool equals(BLObjectCore other) => blBitArrayEquals(this, other);

  int compare(BLObjectCore other) => blBitArrayCompare(this, other);

  /// `assign(BLBitArrayCore&&)`.
  BLResult assignMove(BLObjectCore other) => blBitArrayAssignMove(this, other);

  /// `assign(const BLBitArrayCore&)`.
  BLResult assign(BLObjectCore other) => blBitArrayAssignWeak(this, other);

  BLResult assignWords(List<int> wordData, int wordCount) =>
      blBitArrayAssignWords(this, wordData, wordCount);

  BLResult clear() => blBitArrayClear(this);

  BLResult resize(int nBits) => blBitArrayResize(this, nBits);

  /// `reserve()` - note upstream's C++ wrapper calls `bl_bit_array_resize()`
  /// (the port keeps that).
  BLResult reserve(int nBits) => blBitArrayResize(this, nBits);

  BLResult shrink() => blBitArrayShrink(this);

  BLResult setBit(int bitIndex) => blBitArraySetBit(this, bitIndex);

  BLResult fillRange(int startBit, int endBit) =>
      blBitArrayFillRange(this, startBit, endBit);

  BLResult fillWords(int bitIndex, List<int> wordData, int wordCount) =>
      blBitArrayFillWords(this, bitIndex, wordData, wordCount);

  BLResult clearBit(int bitIndex) => blBitArrayClearBit(this, bitIndex);

  BLResult clearRange(int startBit, int endBit) =>
      blBitArrayClearRange(this, startBit, endBit);

  BLResult clearWord(int bitIndex, int wordValue) =>
      blBitArrayClearWord(this, bitIndex, wordValue);

  BLResult clearWords(int bitIndex, List<int> wordData, int wordCount) =>
      blBitArrayClearWords(this, bitIndex, wordData, wordCount);

  BLResult replaceOp(int nBits, List<Uint32List?> dataOut) =>
      blBitArrayReplaceOp(this, nBits, dataOut);

  BLResult replaceBit(int bitIndex, bool bitValue) =>
      blBitArrayReplaceBit(this, bitIndex, bitValue);

  BLResult replaceWord(int bitIndex, int wordValue) =>
      blBitArrayReplaceWord(this, bitIndex, wordValue);

  BLResult replaceWords(int bitIndex, List<int> wordData, int wordCount) =>
      blBitArrayReplaceWords(this, bitIndex, wordData, wordCount);

  BLResult appendBit(bool bitValue) => blBitArrayAppendBit(this, bitValue);

  BLResult appendWord(int wordValue) => blBitArrayAppendWord(this, wordValue);

  BLResult appendWords(List<int> wordData, int wordCount) =>
      blBitArrayAppendWords(this, wordData, wordCount);

  @override
  bool operator ==(Object other) => other is BLBitArray && equals(other);

  @override
  int get hashCode => Object.hash(size, cardinality);
}
