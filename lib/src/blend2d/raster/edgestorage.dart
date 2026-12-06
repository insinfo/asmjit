// Port of blend2d/raster/edgestorage_p.h (`EdgePoint`, `EdgeVector`,
// `EdgeList`, `EdgeStorage`) plus [EdgeArena], the subset of
// blend2d/support/arenaallocator_p.h / arenaallocator.cpp
// (`ArenaAllocator`) the edge builder and the analytic fill use.
//
// Memory model: upstream allocates `EdgeVector<int>` records from an
// `ArenaAllocator` - descending edges grow forward from the arena pointer
// and ascending edges backward from the end of the current block - and
// links them by pointers. Here the arena is a single word-addressed
// `Int32List` ([EdgeArena.mem]) and a "pointer" is a word index into it
// (`byte offset / 4`, `0` is `nullptr`). Records keep the byte layout of a
// 64-bit build:
//
//   EdgeVector<int> (24 bytes, alignas(8)):
//     [e + 0] next            (pointer; [e + 1] unused high half)
//     [e + 2] count_and_sign  (size_t; [e + 3] unused high half)
//     [e + 4] pts[0].x, [e + 5] pts[0].y, [e + 6] pts[1].x, ...
//
// and the arena blocks have the sizes of a 64-bit build (malloc'ed blocks
// with a 24-byte `Block` header and `BL_ALLOC_OVERHEAD` of 32 bytes), so the
// edge vectors are split at exactly the same points as upstream on every
// host (the data recorded from upstream compares bit-exactly).
//
// NOTE: [EdgeArena] is a private copy of `ArenaAllocator` semantics for the
// raster engine, to be unified with blend2d/support/ once it's ported.
//
// Region mode (asynchronous rendering, doc/design_multithread.md "Regiões
// de memória", phase 0.3): [EdgeArena.mem] is an `Int32List` view of a
// region reserved once per rendering context (support/virtualmemory.dart),
// shared by every worker, and each worker's arena carves its blocks from
// its own slice of the region ([EdgeArena.useRegion]). Edge pointers are
// then word indexes valid in every isolate (and `base + 4 * index` for
// native code) and never move. Blocks are placed exactly as in list mode
// (same sizes, same alignment relative to the slice start), so edge vectors
// are split at the same points; a slice that is too small to hold a new
// block throws [EdgeArenaExhausted] (upstream's `BL_ERROR_OUT_OF_MEMORY`).
// The synchronous rendering context keeps the growable list.
import 'dart:typed_data';

import '../core/geometry.dart';
import '../core/result.dart';
import '../pipeline/pipedefs.dart' show A8Info;
import '../support/virtualmemory.dart';

// `A8Info` and `BL_PIPE_PIXELS_PER_ONE_BIT` are defined by the pipeline
// (blend2d/pipeline/pipedefs_p.h); re-exported for the rasterizer users.
export '../pipeline/pipedefs.dart' show A8Info, kBLPipePixelsPerOneBit;

const int _kIntMax = 0x7FFFFFFF;
const int _kIntMin = -0x80000000;

// bl::RasterEngine - EdgeVector
// =============================

/// Layout of `EdgeVector<int>` records in [EdgeArena.mem] (word offsets).
abstract final class EdgeVector {
  /// Offset of `next`.
  static const int kNext = 0;

  /// Offset of `count_and_sign`.
  static const int kCountAndSign = 2;

  /// Offset of `pts[0]`.
  static const int kPts = 4;

  /// `sizeof(EdgeVector<int>)` in bytes.
  static const int kSizeOf = 24;

  /// `sizeof(EdgePoint<int>)` in bytes.
  static const int kPointSizeOf = 8;

  /// `EdgeVector<int>::min_size_of()` in bytes.
  static const int kMinSizeOf = kSizeOf + kPointSizeOf;

  /// `edge->count()`.
  @pragma('vm:prefer-inline')
  static int count(Int32List mem, int edge) => mem[edge + kCountAndSign] >>> 1;

  /// `edge->sign_bit()`.
  @pragma('vm:prefer-inline')
  static int signBit(Int32List mem, int edge) =>
      mem[edge + kCountAndSign] & 0x1;

  /// `edge->next`.
  @pragma('vm:prefer-inline')
  static int next(Int32List mem, int edge) => mem[edge + kNext];

  /// Word index of `edge->pts[i].x` (`.y` is the next word).
  @pragma('vm:prefer-inline')
  static int pointAt(int edge, int i) => edge + kPts + i * 2;
}

/// `pack_count_and_sign_bit(count, sign_bit)`.
@pragma('vm:prefer-inline')
int packCountAndSignBit(int count, int signBit) {
  assert(signBit <= 0x1);
  return (count << 1) | signBit;
}

// bl::ArenaAllocator (subset)
// ===========================

/// Thrown by [EdgeArena] in region mode when its slice can't hold a new block
/// (upstream's allocator returns `nullptr`, reported as
/// `BL_ERROR_OUT_OF_MEMORY`).
final class EdgeArenaExhausted implements Exception {
  const EdgeArenaExhausted();

  @override
  String toString() => 'EdgeArenaExhausted';
}

/// Arena memory allocator (`ArenaAllocator`) holding edge vectors - see the
/// file header for the memory model.
///
/// Pointers ([ptr], [end], the results of [alloc]) are word indexes into
/// [mem] (byte address = `4 * index`); sizes are in bytes (multiples of 4,
/// upstream's edge records are multiples of 8).
final class EdgeArena {
  /// `kMinBlockSize`.
  static const int kMinBlockSize = 1024;

  /// `sizeof(Block)` of a 64-bit build (prev, next, size).
  static const int kBlockSize = 24;

  /// `BL_ALLOC_OVERHEAD` of a 64-bit build (`sizeof(void*) * 4`).
  static const int kAllocOverhead = 32;

  /// `BL_ALLOC_ALIGNMENT` (the alignment upstream assumes `malloc()` gives).
  static const int kAllocAlignment = 8;

  /// The memory of all blocks (word addressed, word 0 is `nullptr`).
  Int32List mem = Int32List(1024);

  // Blocks (`Block::prev`, `Block::next`, `Block::size`, `Block::data()`).
  // Block indexes; -1 is `nullptr` and the zero block (no block allocated)
  // is represented by `_block == -1`.
  final List<int> _blockPrev = <int>[];
  final List<int> _blockNext = <int>[];
  final List<int> _blockSizeBytes = <int>[];
  final List<int> _blockData = <int>[];

  // Words of `mem` used by blocks.
  int _memUsed = 4;

  // Region mode: the slice of `mem` this arena owns (word indexes; `_sliceEnd`
  // is 0 in list mode) and the committed part of it (Windows).
  int _sliceStart = 0;
  int _sliceEnd = 0;
  int _committedEnd = 0;
  VirtualRegion? _region;

  /// Pointer in the current block (word index).
  int _ptr = 0;

  /// End of the current block (word index).
  int _end = 0;

  /// Current block (-1 = zero block).
  int _block = -1;

  int _blockAlignmentShift = 0;
  int _minBlockSizeShift = 0;
  int _maxBlockSizeShift = 0;
  int _blockCount = 0;

  /// `ArenaAllocator(block_size, block_alignment)`.
  EdgeArena(int blockSize, [int blockAlignment = 1]) {
    _init(blockSize, blockAlignment);
  }

  void _init(int blockSize, int blockAlignment) {
    assert(blockSize >= kMinBlockSize);
    assert(blockAlignment <= 64);

    _assignZeroBlock();

    final blockSizeShift = blockSize.bitLength; // 64 - clz(block_size)
    final blockAlignmentShift = (blockAlignment | (1 << 3)).bitLength;

    _blockAlignmentShift = blockAlignmentShift;
    _minBlockSizeShift = blockSizeShift;
    // (1 << 25) Equals 32 MiB blocks (should be enough for all cases).
    _maxBlockSizeShift = 25;
    _blockCount = 0;
  }

  void _assignZeroBlock() {
    _ptr = 0;
    _end = 0;
    _block = -1;
  }

  void _assignBlock(int block) {
    _ptr = _alignUp(_blockData[block], blockAlignment);
    _end = _blockData[block] + (_blockSizeBytes[block] >> 2);
    _block = block;
  }

  /// `IntOps::align_up(ptr, alignment)` of a word index ([alignment] in
  /// bytes, at least 4).
  @pragma('vm:prefer-inline')
  static int _alignUp(int p, int alignment) {
    final a = alignment >> 2;
    return (p + a - 1) & -a;
  }

  /// `block_alignment()`.
  int get blockAlignment => 1 << _blockAlignmentShift;

  /// `remaining_size()` in bytes.
  @pragma('vm:prefer-inline')
  int get remainingSize => (_end - _ptr) << 2;

  /// `ptr()` (word index).
  @pragma('vm:prefer-inline')
  int get ptr => _ptr;

  /// `end()` (word index).
  @pragma('vm:prefer-inline')
  int get end => _end;

  /// `set_ptr(ptr)`.
  @pragma('vm:prefer-inline')
  void setPtr(int p) {
    assert(p >= _ptr && p <= _end);
    _ptr = p;
  }

  /// `set_end(end)`.
  @pragma('vm:prefer-inline')
  void setEnd(int p) {
    assert(p >= _ptr && p <= _end);
    _end = p;
  }

  /// `reset()`: invalidates all blocks (here: forgets them).
  void reset() {
    _assignZeroBlock();
    _blockCount = 0;
    _blockPrev.clear();
    _blockNext.clear();
    _blockSizeBytes.clear();
    _blockData.clear();
    _memUsed = _sliceStart + 4;
  }

  /// Switches to region mode (see the file comment): [regionMem] is a view
  /// of the whole region and the arena uses the words [sliceStart] (a
  /// multiple of 16, a slice starting at 0 never returns `nullptr` as its
  /// first block starts at word 4) to [sliceEnd]. [region] commits pages on
  /// hosts that need it. All blocks are forgotten.
  void useRegion(Int32List regionMem, int sliceStart, int sliceEnd,
      [VirtualRegion? region]) {
    assert((sliceStart & 15) == 0 && sliceEnd <= regionMem.length);
    mem = regionMem;
    _sliceStart = sliceStart;
    _sliceEnd = sliceEnd;
    _committedEnd = sliceStart;
    _region = region;
    reset();
  }

  /// Switches back to list mode (a new growable list, all blocks are
  /// forgotten).
  void useList() {
    if (_sliceEnd == 0) return;
    mem = Int32List(1024);
    _sliceStart = 0;
    _sliceEnd = 0;
    _committedEnd = 0;
    _region = null;
    reset();
  }

  /// Whether the arena uses a slice of a shared region.
  bool get isRegion => _sliceEnd != 0;

  /// The first word of the slice (region mode).
  int get sliceStart => _sliceStart;

  /// Words of the slice used by blocks (region mode).
  int get sliceUsedWords => _memUsed - _sliceStart;

  /// Words of the slice (region mode; 0 in list mode).
  int get sliceWords => _sliceEnd - _sliceStart;

  /// `clear()`: invalidates all allocations and moves the current block
  /// pointer to the first block (keeps the blocks).
  void clear() {
    var cur = _block;
    if (cur < 0) return; // Zero block.
    while (_blockPrev[cur] >= 0) {
      cur = _blockPrev[cur];
    }
    _assignBlock(cur);
  }

  /// `ensure(size)`: ensures the remaining size is at least [size] bytes.
  ///
  /// NOTE: Upstream returns `BL_ERROR_OUT_OF_MEMORY` when `malloc()` fails;
  /// Dart throws instead, so this always succeeds.
  @pragma('vm:prefer-inline')
  BLResult ensure(int size) {
    if (size <= remainingSize) return BLResultCode.kSuccess;
    _alloc(0, 1);
    return BLResultCode.kSuccess;
  }

  /// `alloc(size)`: returns the word index of [size] bytes.
  @pragma('vm:prefer-inline')
  int alloc(int size) {
    if (size > remainingSize) return _alloc(size, 1);
    final p = _ptr;
    _ptr += size >> 2;
    return p;
  }

  /// `align(alignment)` - aligns the current pointer to [alignment] bytes
  /// (relative to the start of `mem`, which stands for a 64-byte aligned
  /// address).
  void align(int alignment) {
    final p = _alignUp(_ptr, alignment);
    _ptr = p < _end ? p : _end;
  }

  /// `save_state()`.
  int saveState() => _ptr;

  /// `restore_state(p)`.
  void restoreState(int p) {
    var block = _block;
    if (block < 0) {
      // Zero block: `p` can only be its data (nothing to restore).
      return;
    }

    while (p < _blockData[block] ||
        p >= _blockData[block] + (_blockSizeBytes[block] >> 2)) {
      if (_blockPrev[block] < 0) {
        // Special case - can happen in case that the allocator didn't have
        // allocated any block when `save_state()` was called. In that case
        // we won't restore to the shared null block, instead we restore to
        // the first block the allocator has.
        p = _alignUp(_blockData[block], blockAlignment);
        break;
      }
      block = _blockPrev[block];
    }

    _block = block;
    _ptr = p;
    _end = _blockData[block] + (_blockSizeBytes[block] >> 2);
  }

  /// Number of blocks allocated (`_block_count`).
  int get blockCount => _blockCount;

  /// Byte address of the current block's data (`_block->data()`).
  int get blockDataBytes => _block < 0 ? 0 : _blockData[_block] << 2;

  int _alloc(int size, int alignment) {
    final curBlock = _block;
    final next = curBlock >= 0 ? _blockNext[curBlock] : -1;

    final defaultBlockAlignment = blockAlignment;
    final requiredBlockAlignment =
        alignment > defaultBlockAlignment ? alignment : defaultBlockAlignment;
    assert(requiredBlockAlignment >= 4 && requiredBlockAlignment <= 64);

    // If the `Arena` has been cleared the current block doesn't have to be
    // the last one. Check if there is a block that can be used instead of
    // allocating a new one. If there is a `next` block it's completely
    // unused, we don't have to check for remaining bytes in that case.
    if (next >= 0) {
      final p = _alignUp(_blockData[next], requiredBlockAlignment);
      final e = _blockData[next] + (_blockSizeBytes[next] >> 2);

      if (size <= (e - p) << 2) {
        _block = next;
        _ptr = p + (size >> 2);
        _end = e;
        return p;
      }
    }

    // Calculates the "default" size of a next block - in most cases this
    // would be enough for the allocation. In general we want to gradually
    // increase block size when more and more blocks are allocated until the
    // maximum block size. Since we use shifts (aka log2(size) sizes) we just
    // need block count and minumum/maximum block size shift to calculate the
    // final size.
    var defaultBlockSizeShift = _blockCount + _minBlockSizeShift;
    if (defaultBlockSizeShift > _maxBlockSizeShift) {
      defaultBlockSizeShift = _maxBlockSizeShift;
    }
    final defaultBlockSize = 1 << defaultBlockSizeShift;

    // Allocate a new block. We have to accommodate all possible overheads so
    // after the memory is allocated and then properly aligned there will be
    // size for the requested memory.
    final alignmentOverhead = requiredBlockAlignment -
        (requiredBlockAlignment < kAllocAlignment
            ? requiredBlockAlignment
            : kAllocAlignment);
    final blockSizeOverhead = kBlockSize + kAllocOverhead + alignmentOverhead;

    // If the requested size is larger than a default calculated block size
    // -> increase block size so the allocation would be enough to fit the
    // requested size.
    var finalBlockSize = defaultBlockSize;

    if (size > defaultBlockSize - blockSizeOverhead) {
      finalBlockSize = size + alignmentOverhead + kBlockSize;
    } else {
      finalBlockSize -= kAllocOverhead;
    }

    // final_block_size includes the struct size, which must be avoided when
    // assigning the size to a newly allocated block.
    final realBlockSize = finalBlockSize - kBlockSize;

    final newBlock = _newBlock(finalBlockSize);

    if (curBlock >= 0) {
      _blockPrev[newBlock] = curBlock;
      _blockNext[curBlock] = newBlock;

      // Does only happen if there is a next block, but the requested memory
      // can't fit into it. In this case a new buffer is allocated and
      // inserted between the current block and the next one.
      if (next >= 0) {
        _blockNext[newBlock] = next;
        _blockPrev[next] = newBlock;
      }
    }

    final p = _alignUp(_blockData[newBlock], requiredBlockAlignment);
    final e = _blockData[newBlock] + (realBlockSize >> 2);

    _ptr = p + (size >> 2);
    _end = e;
    _block = newBlock;
    _blockCount++;

    assert(_ptr <= _end);
    return p;
  }

  // `::malloc(final_block_size)`: the block starts at a 16-byte aligned
  // address (malloc alignment of 64-bit macOS/Linux/Windows), its data
  // after the 24-byte `Block` header (so `data()` is 8 mod 16, like
  // upstream's blocks).
  int _newBlock(int finalBlockSize) {
    final base = _alignUp(_memUsed, 16);
    final data = base + (kBlockSize >> 2);
    final required = base + ((finalBlockSize + 3) >> 2);
    if (_sliceEnd != 0) {
      if (required > _sliceEnd) throw const EdgeArenaExhausted();
      if (required > _committedEnd) {
        final region = _region;
        if (region != null && VirtualRegion.needsCommit) {
          if (!region.commit(
              _committedEnd * 4, (required - _committedEnd) * 4)) {
            throw const EdgeArenaExhausted();
          }
        }
        _committedEnd = (required + VirtualRegion.kGranularity ~/ 4 - 1) &
            ~(VirtualRegion.kGranularity ~/ 4 - 1);
      }
    } else if (required > mem.length) {
      var newLength = mem.length * 2;
      while (newLength < required) {
        newLength *= 2;
      }
      final newMem = Int32List(newLength);
      newMem.setRange(0, _memUsed, mem);
      mem = newMem;
    }
    _memUsed = required;

    _blockPrev.add(-1);
    _blockNext.add(-1);
    _blockSizeBytes.add(finalBlockSize - kBlockSize);
    _blockData.add(data);
    return _blockData.length - 1;
  }
}

// bl::RasterEngine - EdgeStorage
// ==============================

/// Edge storage (`EdgeStorage<int>`): the start edge vectors of each band
/// and the bounding box of all edges in fixed point.
///
/// The `EdgeList<int>` of band `i` is `bandEdges[i * 2]` (first) and
/// `bandEdges[i * 2 + 1]` (last), pointers into [EdgeArena.mem].
final class EdgeStorage {
  /// Start edge vectors of each band (`EdgeList<int>[]`).
  Int32List? _bandEdges;

  /// Length of `_band_edges` array.
  int _bandCount = 0;

  /// Capacity of `_band_edges` array.
  int _bandCapacity = 0;

  /// Height of a single band (in pixels).
  int _bandHeight = 0;

  /// Shift to get a band_id from a fixed-point y coordinate.
  int _fixedBandHeightShift = 0;

  /// Bounding box in fixed-point.
  final BLBoxI _boundingBox = BLBoxI();

  /// The port's addition: the vertical bounds (fixed-point) of the edges
  /// added since the last synchronous analytic fill (see [fillY0]).
  int _fillY0 = _kIntMax;
  int _fillY1 = _kIntMin;

  /// `EdgeStorage()`.
  EdgeStorage() {
    reset();
  }

  /// `reset()`.
  void reset() {
    _bandEdges = null;
    _bandCount = 0;
    _bandCapacity = 0;
    _bandHeight = 0;
    _fixedBandHeightShift = 0;
    resetBoundingBox();
  }

  /// `clear()`.
  void clear() {
    if (!isEmpty) {
      final bandStart = bandStartFromBBox();
      final bandEnd = bandEndFromBBox();
      final bandEdges = _bandEdges!;

      for (var i = bandStart; i < bandEnd; i++) {
        bandEdges[i * 2] = 0;
        bandEdges[i * 2 + 1] = 0;
      }

      resetBoundingBox();
    }
  }

  /// `is_empty()`.
  bool get isEmpty => _boundingBox.y0 == _kIntMax;

  /// `band_edges()`.
  Int32List get bandEdges => _bandEdges!;

  /// `band_count()`.
  int get bandCount => _bandCount;

  /// `band_capacity()`.
  int get bandCapacity => _bandCapacity;

  /// `band_height()`.
  int get bandHeight => _bandHeight;

  /// `fixed_band_height_shift()`.
  int get fixedBandHeightShift => _fixedBandHeightShift;

  /// `bounding_box()` (live reference, like upstream's `_bounding_box`).
  BLBoxI get boundingBox => _boundingBox;

  /// `init_data(band_edges, band_count, band_capacity, band_height)`.
  ///
  /// [bandEdges] must hold at least `bandCapacity * 2` zeroed entries.
  void initData(
      Int32List bandEdges, int bandCount, int bandCapacity, int bandHeight) {
    assert(bandEdges.length >= bandCapacity * 2);
    _bandEdges = bandEdges;
    _bandCount = bandCount;
    _bandCapacity = bandCapacity;
    _bandHeight = bandHeight;
    // IntOps::ctz(band_height) + Pipeline::A8Info::kShift.
    _fixedBandHeightShift =
        (bandHeight & -bandHeight).bitLength - 1 + A8Info.kShift;
  }

  /// `reset_bounding_box()`.
  void resetBoundingBox() {
    _boundingBox.reset(_kIntMax, _kIntMax, _kIntMin, _kIntMin);
    resetFillBounds();
  }

  /// The top of the edges added since the last [resetFillBounds] (the
  /// port's addition): upstream's synchronous context never resets
  /// [boundingBox] after an analytic fill (only the asynchronous one does),
  /// so it grows with every fill and each synchronous fill visits the bands
  /// and rows of all previous fills - where nothing is rendered, as their
  /// edges were consumed. `CommandProcSync::fill_analytic` uses these bounds
  /// instead (same pixels); [boundingBox] keeps upstream's value, which
  /// decides whether a fill is attempted at all (its result code).
  int get fillY0 => _fillY0;

  /// The bottom of the edges added since the last [resetFillBounds].
  int get fillY1 => _fillY1;

  /// Whether no edges were added since the last [resetFillBounds].
  bool get isFillEmpty => _fillY0 == _kIntMax;

  /// Merges the vertical bounds of new edges (with the bounding box).
  void mergeFillBounds(int y0, int y1) {
    if (y0 < _fillY0) _fillY0 = y0;
    if (y1 > _fillY1) _fillY1 = y1;
  }

  /// Resets the bounds returned by [fillY0] and [fillY1].
  void resetFillBounds() {
    _fillY0 = _kIntMax;
    _fillY1 = _kIntMin;
  }

  /// [bandStartFromBBox] of the fill bounds.
  int bandStartFromFillBounds() =>
      (_fillY0 & 0xFFFFFFFF) >>> _fixedBandHeightShift;

  /// [bandEndFromBBox] of the fill bounds.
  int bandEndFromFillBounds() {
    final e = ((_fillY1 & 0xFFFFFFFF) >>> _fixedBandHeightShift) + 1;
    return e < _bandCount ? e : _bandCount;
  }

  /// `bandStartFromBBox()`.
  int bandStartFromBBox() =>
      (_boundingBox.y0 & 0xFFFFFFFF) >>> _fixedBandHeightShift;

  /// `bandEndFromBBox()`.
  int bandEndFromBBox() {
    // NOTE: Calculating `band_end` is tricky, because in some rare cases the
    // bounding box can end exactly at some band's initial coordinate. In
    // such case we don't know whether the band has data there or not, so we
    // must consider it initially.
    final e = ((_boundingBox.y1 & 0xFFFFFFFF) >>> _fixedBandHeightShift) + 1;
    return e < _bandCount ? e : _bandCount;
  }

  /// `flatten_edge_links()`: links the edges of all bands into a single
  /// list and returns its first edge (the bands are reset).
  int flattenEdgeLinks(Int32List mem) {
    final bandEdges = _bandEdges!;

    var bandId = bandStartFromBBox();
    final bandEnd = bandEndFromBBox();

    final first = bandEdges[bandId * 2];
    var current = bandEdges[bandId * 2 + 1];

    // The first band must always be non-null as it starts the edges.
    assert(first != 0);
    assert(current != 0);

    bandEdges[bandId * 2] = 0;
    bandEdges[bandId * 2 + 1] = 0;
    while (++bandId < bandEnd) {
      final bandFirst = bandEdges[bandId * 2];
      if (bandFirst == 0) continue;
      mem[current + EdgeVector.kNext] = bandFirst;
      current = bandEdges[bandId * 2 + 1];
      bandEdges[bandId * 2] = 0;
      bandEdges[bandId * 2 + 1] = 0;
    }

    return first;
  }
}
