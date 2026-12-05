/// Port of blend2d/compression/matchfinder_p.h: the Lempel-Ziv matchfinders
/// of the DEFLATE encoder (hash chains for the greedy/lazy compressors and
/// binary trees for the near-optimal compressor). Based on code written in
/// 2014-2016 by Eric Biggers (libdeflate, CC0).
///
/// Positions (`mf_pos_t`, `int16_t`) are kept in [Int16List]s; `in_base`
/// pointers are indices into the input [Uint8List]. The SSE2/AVX2 variants of
/// `matchfinder_init()` and `matchfinder_rebase()` compute the same values as
/// the scalar loops ported here.
library;

import 'dart:typed_data';

import 'deflatedefs.dart';

/// `MATCHFINDER_WINDOW_SIZE`.
const int kMatchfinderWindowSize = kMaxWindowSize;

/// `MATCHFINDER_WINDOW_SIZE_NEG`.
const int kMatchfinderWindowSizeNeg = -kMatchfinderWindowSize;

/// `matchfinder_init()`: initializes the hash table portion of the
/// matchfinder.
@pragma('vm:prefer-inline')
void matchfinderInit(Int16List data, int numEntries) {
  data.fillRange(0, numEntries, kMatchfinderWindowSizeNeg);
}

/// `matchfinder_rebase()`: slides the matchfinder by WINDOW_SIZE bytes.
///
/// This must be called just after each WINDOW_SIZE bytes have been run
/// through the matchfinder. This will subtract WINDOW_SIZE bytes from each
/// entry in the array specified. Underflow is detected and replaced with
/// signed saturation. This ensures that once the sliding window has passed
/// over a position, that position forever remains out of bounds.
void matchfinderRebase(Int16List data, int numEntries) {
  // Branchless version for 32768 byte windows. If the value was already
  // negative, clear all bits except the sign bit; this changes the value to
  // -32768. Otherwise, set the sign bit; this is equivalent to subtracting
  // 32768.
  //
  // The port does it four entries at a time (the role of upstream's SIMD
  // variants) with 16-bit lanes of 64-bit words: `m` is 0x7FFF in the lanes
  // that are negative, so `(w | 0x8000) & ~m` gives 0x8000 (-32768) there
  // and `v | 0x8000` (`v - 32768`) elsewhere.
  var i = 0;
  if ((data.offsetInBytes & 7) == 0) {
    const int signs = 0x8000800080008000;
    final Uint64List words =
        data.buffer.asUint64List(data.offsetInBytes, numEntries >> 2);
    for (var j = 0; j < words.length; j++) {
      final int w = words[j];
      final int m = ((w & signs) >>> 15) * 0x7FFF;
      words[j] = (w | signs) & ~m;
    }
    i = words.length << 2;
  }
  for (; i < numEntries; i++) {
    final v = data[i];
    data[i] = v < 0 ? kMatchfinderWindowSizeNeg : v - kMatchfinderWindowSize;
  }
}

/// `lz_hash()`: given a sequence prefix held in the low-order bits of a
/// 32-bit value, multiply by a carefully-chosen large constant. Discard any
/// bits of the product that don't fit in a 32-bit value, but take the
/// next-highest [numBits] bits of the product as the hash value, as those
/// have the most randomness.
@pragma('vm:prefer-inline')
int lzHash(int seq, int numBits) =>
    ((seq * 0x1E35A7BD) & 0xFFFFFFFF) >>> (32 - numBits);

/// `lz_extend()`: returns the number of bytes at [matchPtr] that match the
/// bytes at [strPtr] (both indices of [data]), up to a maximum of [maxLen].
/// Initially, [startLen] bytes are matched.
@pragma('vm:prefer-inline')
int lzExtend(Uint8List data, ByteData view, int strPtr, int matchPtr,
    int startLen, int maxLen) {
  var len = startLen;

  while (len + 8 <= maxLen) {
    final v = view.getInt64(matchPtr + len, Endian.little) ^
        view.getInt64(strPtr + len, Endian.little);
    if (v != 0) {
      // `len += ctz(v_word) >> 3`.
      var x = v;
      while ((x & 0xFF) == 0) {
        x >>>= 8;
        len++;
      }
      return len;
    }
    len += 8;
  }

  while (len < maxLen && data[matchPtr + len] == data[strPtr + len]) {
    len++;
  }
  return len;
}

// Lempel-Ziv matchfinding with a hash table of binary trees
// ==========================================================
//
// This is a Binary Trees (bt) based matchfinder.
//
// The main data structure is a hash table where each hash bucket contains a
// binary tree of sequences whose first 4 bytes share the same hash code. Each
// sequence is identified by its starting position in the input buffer. Each
// binary tree is always sorted such that each left child represents a
// sequence lexicographically lesser than its parent and each right child
// represents a sequence lexicographically greater than its parent.
//
// The algorithm processes the input buffer sequentially. At each byte
// position, the hash code of the first 4 bytes of the sequence beginning at
// that position (the sequence being matched against) is computed. This
// identifies the hash bucket to use for that position. Then, a new binary tree
// node is created to represent the current sequence. Then, in a single tree
// traversal, the hash bucket's binary tree is searched for matches and is
// re-rooted at the new node.

const int kBtMatchfinderHash3Order = 16;
const int kBtMatchfinderHash3Ways = 2;
const int kBtMatchfinderHash4Order = 16;

/// `BT_MATCHFINDER_TOTAL_HASH_LENGTH`.
const int kBtMatchfinderTotalHashLength =
    (1 << kBtMatchfinderHash3Order) * kBtMatchfinderHash3Ways +
        (1 << kBtMatchfinderHash4Order);

/// The minimum permissible value of 'max_len' for
/// `bt_matchfinder_get_matches()` and `bt_matchfinder_skip_position()`. There
/// must be sufficiently many bytes remaining to load a 32-bit integer from the
/// next position (`BT_MATCHFINDER_REQUIRED_NBYTES`).
const int kBtMatchfinderRequiredNBytes = 5;

/// `bt_matchfinder`: `hash3_tab[1 << 16][2]`, `hash4_tab[1 << 16]` and
/// `child_tab[2 * 32768]` in one array (in this order, like the upstream
/// struct, which is rebased as a whole).
final class BtMatchfinder {
  static const int kHash3Tab = 0;
  static const int kHash4Tab =
      (1 << kBtMatchfinderHash3Order) * kBtMatchfinderHash3Ways;
  static const int kChildTab = kHash4Tab + (1 << kBtMatchfinderHash4Order);
  static const int kTotalSize = kChildTab + 2 * kMatchfinderWindowSize;

  final Int16List data = Int16List(kTotalSize);
}

/// `bt_matchfinder_init()`: prepares the matchfinder for a new input buffer.
void btMatchfinderInit(BtMatchfinder mf) {
  matchfinderInit(mf.data, kBtMatchfinderTotalHashLength);
}

/// `bt_matchfinder_slide_window()`.
void btMatchfinderSlideWindow(BtMatchfinder mf) {
  matchfinderRebase(mf.data, BtMatchfinder.kTotalSize);
}

/// `bt_left_child()` (as an index of [BtMatchfinder.data]).
@pragma('vm:prefer-inline')
int _btLeftChild(int node) =>
    BtMatchfinder.kChildTab + 2 * (node & (kMatchfinderWindowSize - 1)) + 0;

/// `bt_right_child()` (as an index of [BtMatchfinder.data]).
@pragma('vm:prefer-inline')
int _btRightChild(int node) =>
    BtMatchfinder.kChildTab + 2 * (node & (kMatchfinderWindowSize - 1)) + 1;

/// `bt_matchfinder_advance_one_byte()`: advances the binary tree matchfinder
/// by one byte, optionally recording matches.
///
/// [inBase] and [curPos] give the position (`in_base + cur_pos`) in [inp].
/// [nextHashes] holds the two precomputed hashes. Matches are recorded at
/// [matchPtr] of [matchLength]/[matchOffset] (the `lz_match` array) when
/// [recordMatches]; the returned value is the next free slot, and
/// [BtMatchfinderResult.bestLen] receives `best_len_ret`.
@pragma('vm:prefer-inline')
int btMatchfinderAdvanceOneByte(
    BtMatchfinder mf,
    Uint8List inp,
    ByteData view,
    int inBase,
    int curPos,
    int maxLen,
    int niceLen,
    int maxSearchDepth,
    Uint32List nextHashes,
    BtMatchfinderResult result,
    Uint16List matchLength,
    Uint16List matchOffset,
    int matchPtr,
    bool recordMatches) {
  final tab = mf.data;
  final inNext = inBase + curPos;
  var depthRemaining = maxSearchDepth;
  final cutoff = curPos - kMatchfinderWindowSize;
  var bestLen = 3;
  final nextHashSeq = view.getUint32(inNext + 1, Endian.little);

  final hash3 = nextHashes[0];
  final hash4 = nextHashes[1];

  nextHashes[0] = lzHash(nextHashSeq & 0xFFFFFF, kBtMatchfinderHash3Order);
  nextHashes[1] = lzHash(nextHashSeq, kBtMatchfinderHash4Order);

  final h3 = BtMatchfinder.kHash3Tab + hash3 * kBtMatchfinderHash3Ways;
  var curNode = tab[h3 + 0];
  tab[h3 + 0] = curPos;

  final curNode2 = tab[h3 + 1];
  tab[h3 + 1] = curNode;

  if (recordMatches && curNode > cutoff) {
    final seq3 = view.getUint32(inNext, Endian.little) & 0xFFFFFF;
    if (seq3 == (view.getUint32(inBase + curNode, Endian.little) & 0xFFFFFF)) {
      matchLength[matchPtr] = 3;
      matchOffset[matchPtr] = inNext - (inBase + curNode);
      matchPtr++;
    } else {
      if (curNode2 > cutoff &&
          seq3 ==
              (view.getUint32(inBase + curNode2, Endian.little) & 0xFFFFFF)) {
        matchLength[matchPtr] = 3;
        matchOffset[matchPtr] = inNext - (inBase + curNode2);
        matchPtr++;
      }
    }
  }

  final h4 = BtMatchfinder.kHash4Tab + hash4;
  curNode = tab[h4];
  tab[h4] = curPos;

  var pendingLtPtr = _btLeftChild(curPos);
  var pendingGtPtr = _btRightChild(curPos);

  if (curNode <= cutoff) {
    tab[pendingLtPtr] = kMatchfinderWindowSizeNeg;
    tab[pendingGtPtr] = kMatchfinderWindowSizeNeg;
    result.bestLen = bestLen;
    return matchPtr;
  }

  var bestLtLen = 0;
  var bestGtLen = 0;
  var len = 0;

  for (;;) {
    final matchptr = inBase + curNode;

    if (inp[matchptr + len] == inp[inNext + len]) {
      len = lzExtend(inp, view, inNext, matchptr, len + 1, maxLen);
      if (!recordMatches || len > bestLen) {
        if (recordMatches) {
          bestLen = len;
          matchLength[matchPtr] = len;
          matchOffset[matchPtr] = inNext - matchptr;
          matchPtr++;
        }
        if (len >= niceLen) {
          tab[pendingLtPtr] = tab[_btLeftChild(curNode)];
          tab[pendingGtPtr] = tab[_btRightChild(curNode)];
          result.bestLen = bestLen;
          return matchPtr;
        }
      }
    }

    if (inp[matchptr + len] < inp[inNext + len]) {
      tab[pendingLtPtr] = curNode;
      pendingLtPtr = _btRightChild(curNode);
      curNode = tab[pendingLtPtr];
      bestLtLen = len;
      if (bestGtLen < len) len = bestGtLen;
    } else {
      tab[pendingGtPtr] = curNode;
      pendingGtPtr = _btLeftChild(curNode);
      curNode = tab[pendingGtPtr];
      bestGtLen = len;
      if (bestLtLen < len) len = bestLtLen;
    }

    if (curNode <= cutoff || --depthRemaining == 0) {
      tab[pendingLtPtr] = kMatchfinderWindowSizeNeg;
      tab[pendingGtPtr] = kMatchfinderWindowSizeNeg;
      result.bestLen = bestLen;
      return matchPtr;
    }
  }
}

/// Holds the `best_len_ret` output of [btMatchfinderAdvanceOneByte].
final class BtMatchfinderResult {
  int bestLen = 0;
}

// Lempel-Ziv matchfinding with a hash table of linked lists
// ==========================================================
//
// This is a Hash Chains (hc) based matchfinder.
//
// The main data structure is a hash table where each hash bucket contains a
// linked list (or "chain") of sequences whose first 4 bytes share the same
// hash code. Each sequence is identified by its starting position in the input
// buffer.
//
// The algorithm processes the input buffer sequentially. At each byte
// position, the hash code of the first 4 bytes of the sequence beginning at
// that position (the sequence being matched against) is computed. This
// identifies the hash bucket to use for that position. Then, this hash
// bucket's linked list is searched for matches. Then, a new linked list node
// is created to represent the current sequence and is prepended to the list.
//
// The main hash table and chains handle length 4+ matches. Length 3 matches
// are handled by a separate hash table with no chains.

const int kHcMatchfinderHash3Order = 15;
const int kHcMatchfinderHash4Order = 16;

/// `HC_MATCHFINDER_TOTAL_HASH_LENGTH`.
const int kHcMatchfinderTotalHashLength =
    (1 << kHcMatchfinderHash3Order) + (1 << kHcMatchfinderHash4Order);

/// `hc_matchfinder`: `hash3_tab[1 << 15]`, `hash4_tab[1 << 16]` and
/// `next_tab[32768]` in one array (in this order, like the upstream struct,
/// which is rebased as a whole).
final class HcMatchfinder {
  static const int kHash3Tab = 0;
  static const int kHash4Tab = 1 << kHcMatchfinderHash3Order;
  static const int kNextTab = kHash4Tab + (1 << kHcMatchfinderHash4Order);
  static const int kTotalSize = kNextTab + kMatchfinderWindowSize;

  final Int16List data;

  /// [data] as 64-bit words (for [_hcSlideWindowInline]).
  final Uint64List words;

  HcMatchfinder() : this._(Int16List(kTotalSize));

  HcMatchfinder._(this.data)
      : words = data.buffer.asUint64List(0, kTotalSize >> 2);

  /// `in_base` - the place in the input data the matchfinder currently
  /// stores positions relative to (`in_base_p` of the functions below).
  int inBase = 0;
}

/// `hc_matchfinder_init()`: prepares the matchfinder for a new input buffer.
void hcMatchfinderInit(HcMatchfinder mf) {
  matchfinderInit(mf.data, kHcMatchfinderTotalHashLength);
}

/// `hc_matchfinder_slide_window()`.
void hcMatchfinderSlideWindow(HcMatchfinder mf) {
  matchfinderRebase(mf.data, HcMatchfinder.kTotalSize);
}

/// [hcMatchfinderSlideWindow] written without calls (the four-entries loop
/// of [matchfinderRebase] over [HcMatchfinder.words]), so that the parse
/// loops of the compressors, which inline it, make no calls (values that
/// live across a call are spilled and reloaded in every iteration of the
/// loop that contains it, even when the call is rare).
@pragma('vm:prefer-inline')
void _hcSlideWindowInline(HcMatchfinder mf) {
  const int signs = 0x8000800080008000;
  final Uint64List words = mf.words;
  for (var j = 0; j < words.length; j++) {
    final int w = words[j];
    final int m = ((w & signs) >>> 15) * 0x7FFF;
    words[j] = (w | signs) & ~m;
  }
}

/// `hc_matchfinder_longest_match()`: finds the longest match longer than
/// [bestLen] bytes at [inNext] of [inp]; `*in_base_p` is
/// [HcMatchfinder.inBase].
///
/// Returns the length of the match found, or [bestLen] if no match longer
/// than [bestLen] was found; the offset is returned in
/// [HcMatchfinderResult.offset].
@pragma('vm:prefer-inline')
int hcMatchfinderLongestMatch(
    HcMatchfinder mf,
    Uint8List inp,
    ByteData view,
    int inNext,
    int bestLen,
    int maxLen,
    int niceLen,
    int maxSearchDepth,
    Uint32List nextHashes,
    HcMatchfinderResult result) {
  final tab = mf.data;
  var depthRemaining = maxSearchDepth;
  var bestMatchptr = inNext;
  var curPos = inNext - mf.inBase;

  if (curPos == kMatchfinderWindowSize) {
    _hcSlideWindowInline(mf);
    mf.inBase += kMatchfinderWindowSize;
    curPos = 0;
  }

  final inBase = mf.inBase;
  final cutoff = curPos - kMatchfinderWindowSize;

  out:
  {
    // Can we read 4 bytes from 'in_next + 1'?
    if (maxLen >= 5) {
      int matchptr;

      // Get the precomputed hash codes.
      final hash3 = nextHashes[0];
      final hash4 = nextHashes[1];

      // From the hash buckets, get the first node of each linked list.
      final curNode3 = tab[HcMatchfinder.kHash3Tab + hash3];
      var curNode4 = tab[HcMatchfinder.kHash4Tab + hash4];

      // Update for length 3 matches. This replaces the singleton node in the
      // 'hash3' bucket with the node for the current sequence.
      tab[HcMatchfinder.kHash3Tab + hash3] = curPos;

      // Update for length 4 matches. This prepends the node for the current
      // sequence to the linked list in the 'hash4' bucket.
      tab[HcMatchfinder.kHash4Tab + hash4] = curPos;
      tab[HcMatchfinder.kNextTab + curPos] = curNode4;

      // Compute the next hash codes.
      final nextHashSeq = view.getUint32(inNext + 1, Endian.little);

      nextHashes[0] = lzHash(nextHashSeq & 0xFFFFFF, kHcMatchfinderHash3Order);
      nextHashes[1] = lzHash(nextHashSeq, kHcMatchfinderHash4Order);

      if (bestLen < 4) {
        // No match of length >= 4 found yet?

        // Check for a length 3 match if needed.
        if (curNode3 <= cutoff) break out;

        final seq4 = view.getUint32(inNext, Endian.little);
        if (bestLen < 3) {
          matchptr = inBase + curNode3;
          if ((view.getUint32(matchptr, Endian.little) & 0xFFFFFF) ==
              (seq4 & 0xFFFFFF)) {
            bestLen = 3;
            bestMatchptr = matchptr;
          }
        }

        // Check for a length 4 match.
        if (curNode4 <= cutoff) break out;

        for (;;) {
          // No length 4 match found yet. Check the first 4 bytes.
          matchptr = inBase + curNode4;
          if (view.getUint32(matchptr, Endian.little) == seq4) break;

          // The first 4 bytes did not match; keep trying...
          curNode4 = tab[HcMatchfinder.kNextTab +
              (curNode4 & (kMatchfinderWindowSize - 1))];
          if (curNode4 <= cutoff || --depthRemaining == 0) break out;
        }

        // Found a match of length >= 4. Extend it to its full length.
        bestMatchptr = matchptr;
        bestLen = lzExtend(inp, view, inNext, bestMatchptr, 4, maxLen);
        if (bestLen >= niceLen) break out;
        curNode4 = tab[
            HcMatchfinder.kNextTab + (curNode4 & (kMatchfinderWindowSize - 1))];
        if (curNode4 <= cutoff || --depthRemaining == 0) break out;
      } else {
        if (curNode4 <= cutoff || bestLen >= niceLen) break out;
      }

      // Check for matches of length >= 5.
      for (;;) {
        for (;;) {
          matchptr = inBase + curNode4;

          // Already found a length 4 match. Try for a longer match; start by
          // checking either the last 4 bytes and the first 4 bytes, or the
          // last byte. (The last byte, the one which would extend the match
          // length by 1, is the most important.)
          if (view.getUint32(matchptr + bestLen - 3, Endian.little) ==
                  view.getUint32(inNext + bestLen - 3, Endian.little) &&
              view.getUint32(matchptr, Endian.little) ==
                  view.getUint32(inNext, Endian.little)) {
            break;
          }

          // Continue to the next node in the list.
          curNode4 = tab[HcMatchfinder.kNextTab +
              (curNode4 & (kMatchfinderWindowSize - 1))];
          if (curNode4 <= cutoff || --depthRemaining == 0) break out;
        }

        final len = lzExtend(inp, view, inNext, matchptr, 4, maxLen);

        if (len > bestLen) {
          // This is the new longest match.
          bestLen = len;
          bestMatchptr = matchptr;
          if (bestLen >= niceLen) break out;
        }

        // Continue to the next node in the list.
        curNode4 = tab[
            HcMatchfinder.kNextTab + (curNode4 & (kMatchfinderWindowSize - 1))];
        if (curNode4 <= cutoff || --depthRemaining == 0) break out;
      }
    }
  }

  result.offset = inNext - bestMatchptr;
  return bestLen;
}

/// Holds the `offset_ret` output of [hcMatchfinderLongestMatch].
final class HcMatchfinderResult {
  int offset = 0;
}

/// `hc_matchfinder_skip_positions()`: advances the matchfinder by [count]
/// positions (> 0) from [inNext] without searching for matches; returns
/// `in_next + count`.
@pragma('vm:prefer-inline')
int hcMatchfinderSkipPositions(HcMatchfinder mf, ByteData view, int inNext,
    int inEnd, int count, Uint32List nextHashes) {
  if (count + 5 > inEnd - inNext) {
    return inNext + count;
  }

  final tab = mf.data;
  var remaining = count;
  var curPos = inNext - mf.inBase;

  var hash3 = nextHashes[0];
  var hash4 = nextHashes[1];

  do {
    if (curPos == kMatchfinderWindowSize) {
      _hcSlideWindowInline(mf);
      mf.inBase += kMatchfinderWindowSize;
      curPos = 0;
    }

    tab[HcMatchfinder.kHash3Tab + hash3] = curPos;
    tab[HcMatchfinder.kNextTab + curPos] = tab[HcMatchfinder.kHash4Tab + hash4];
    tab[HcMatchfinder.kHash4Tab + hash4] = curPos;

    final nextHashSeq = view.getUint32(++inNext, Endian.little);
    hash3 = lzHash(nextHashSeq & 0xFFFFFF, kHcMatchfinderHash3Order);
    hash4 = lzHash(nextHashSeq, kHcMatchfinderHash4Order);
    curPos++;
  } while (--remaining != 0);

  nextHashes[0] = hash3;
  nextHashes[1] = hash4;

  return inNext;
}
