/// AsmJit Constant Pool
///
/// Ported from asmjit/core/constpool.h / constpool.cpp (`ConstPool`): a pool
/// of constants of 1, 2, 4, 8, 16, 32 or 64 bytes, each aligned to its size,
/// with deduplication (one RB-tree per size), reuse of the alignment gaps,
/// and the 4..32-byte parts of every constant shared with later constants
/// of that size.
library;

import 'dart:typed_data';

import '../support/arena_tree.dart';
import 'error.dart';

/// A gap of the pool created by two differently aligned constants
/// (`ConstPool::Gap`).
final class _ConstPoolGap {
  /// The next gap (`_next`).
  _ConstPoolGap? next;

  /// Offset of the gap (`_offset`).
  int offset = 0;

  /// Remaining bytes of the gap, basically the gap size (`_size`).
  int size = 0;
}

/// A constant of the pool (`ConstPool::Node`).
final class ConstPoolEntry extends ArenaTreeNode {
  /// Whether this constant is shared with another (`_shared`): the part of
  /// a larger constant, not written by [ConstPool.fill].
  final bool shared;

  /// Data offset from the beginning of the pool (`_offset`).
  final int offset;

  /// The data of the constant (`data()`).
  final Uint8List data;

  ConstPoolEntry._(this.offset, this.shared, this.data);
}

/// `ConstPool::Compare`: `memcmp()` of the data of the tree's size.
int _compare(Uint8List a, Uint8List b, int bOffset, int size) {
  for (var i = 0; i < size; i++) {
    final d = a[i] - b[bOffset + i];
    if (d != 0) return d;
  }
  return 0;
}

/// A tree of the constants of one size (`ConstPool::Tree`).
final class _ConstPoolTree {
  /// RB tree (`_tree`).
  late final ArenaTree<ConstPoolEntry> tree = ArenaTree<ConstPoolEntry>(
      (a, b) => _compare(a.data, b.data, 0, dataSize));

  /// Size of the tree, number of nodes (`_size`).
  int size = 0;

  /// Size of the data (`_data_size`).
  int dataSize;

  _ConstPoolTree(this.dataSize);

  void reset() {
    tree.reset();
    size = 0;
  }

  bool get isEmpty => size == 0;

  /// `get()`: the constant equal to the [dataSize] bytes of [data] at
  /// [offset].
  ConstPoolEntry? get(Uint8List data, int offset) => tree.get<int>(
      offset, (node, off) => _compare(node.data, data, off, dataSize));

  void insert(ConstPoolEntry node) {
    tree.insert(node);
    size++;
  }

  /// `for_each()`: visits the nodes in order.
  void forEach(void Function(ConstPoolEntry node) visitor) {
    ArenaTreeNode? node = tree.root;
    if (node == null) return;

    final stack = <ArenaTreeNode>[];

    for (;;) {
      final left = node!.left;
      if (left != null) {
        stack.add(node);
        node = left;
        continue;
      }

      for (;;) {
        visitor(node as ConstPoolEntry);
        node = node.right;

        if (node != null) break;
        if (stack.isEmpty) return;

        node = stack.removeLast();
      }
    }
  }

  /// `new_node_t()`.
  static ConstPoolEntry newNode(
          Uint8List data, int dataOffset, int size, int offset, bool shared) =>
      ConstPoolEntry._(offset, shared,
          Uint8List.fromList(data.sublist(dataOffset, dataOffset + size)));
}

/// Constant pool (`ConstPool`).
class ConstPool {
  /// Index of a given size in the const-pool table (`ConstPool::Index`).
  static const int kIndex1 = 0;
  static const int kIndex2 = 1;
  static const int kIndex4 = 2;
  static const int kIndex8 = 3;
  static const int kIndex16 = 4;
  static const int kIndex32 = 5;
  static const int kIndex64 = 6;
  static const int kIndexCount = 7;

  /// Tree per size (`_tree`).
  final List<_ConstPoolTree> _tree =
      List.generate(kIndexCount, (i) => _ConstPoolTree(1 << i));

  /// Gaps per size (`_gaps`).
  final List<_ConstPoolGap?> _gaps = List.filled(kIndexCount, null);

  /// Gaps pool (`_gap_pool`).
  _ConstPoolGap? _gapPool;

  int _size = 0;
  int _alignment = 0;
  int _minItemSize = 0;

  /// Creates a new constant pool.
  ConstPool() {
    reset();
  }

  /// Resets this constant pool (`reset()`).
  void reset() {
    var dataSize = 1;

    for (var i = 0; i < kIndexCount; i++) {
      _tree[i].reset();
      _tree[i].dataSize = dataSize;
      _gaps[i] = null;
      dataSize <<= 1;
    }

    _gapPool = null;
    _size = 0;
    _alignment = 0;
    _minItemSize = 0;
  }

  /// Tests whether the constant-pool is empty (`is_empty()`).
  bool get isEmpty => _size == 0;

  /// Returns the size of the constant-pool in bytes (`size()`).
  int get size => _size;

  /// Returns minimum alignment (`alignment()`).
  int get alignment => _alignment;

  /// Returns the minimum size of all items added to the constant pool
  /// (`min_item_size()`).
  int get minItemSize => _minItemSize;

  /// `ConstPool_allocGap()`.
  _ConstPoolGap _allocGap() {
    final gap = _gapPool;
    if (gap == null) return _ConstPoolGap();
    _gapPool = gap.next;
    return gap;
  }

  /// `ConstPool_freeGap()`.
  void _freeGap(_ConstPoolGap gap) {
    gap.next = _gapPool;
    _gapPool = gap;
  }

  /// `ConstPool_addGap()`.
  void _addGap(int offset, int size) {
    assert(size > 0);

    while (size > 0) {
      int gapIndex;
      int gapSize;

      if (size >= 32 && (offset & 31) == 0) {
        gapIndex = kIndex32;
        gapSize = 32;
      } else if (size >= 16 && (offset & 15) == 0) {
        gapIndex = kIndex16;
        gapSize = 16;
      } else if (size >= 8 && (offset & 7) == 0) {
        gapIndex = kIndex8;
        gapSize = 8;
      } else if (size >= 4 && (offset & 3) == 0) {
        gapIndex = kIndex4;
        gapSize = 4;
      } else if (size >= 2 && (offset & 1) == 0) {
        gapIndex = kIndex2;
        gapSize = 2;
      } else {
        gapIndex = kIndex1;
        gapSize = 1;
      }

      final gap = _allocGap();
      gap.next = _gaps[gapIndex];
      _gaps[gapIndex] = gap;

      gap.offset = offset;
      gap.size = gapSize;

      offset += gapSize;
      size -= gapSize;
    }
  }

  /// Adds a constant to the constant pool (`add()`) and returns its offset.
  ///
  /// The constant must have a size of 1, 2, 4, 8, 16, 32 or 64 bytes
  /// (otherwise [AsmJitError.invalidArgument] is thrown). The constant is
  /// added to the pool only if it doesn't exist, otherwise the offset of
  /// the cached value is returned.
  ///
  /// AsmJit is able to subdivide added constants, so for example adding
  /// the 8-byte constant 0x1122334455667788 creates these slots:
  ///
  ///     8-byte: 0x1122334455667788
  ///     4-byte: 0x11223344, 0x55667788
  ///
  /// A constant that has already been added is not reallocated: adding a
  /// 4-byte constant and then an 8-byte constant having the same 4-byte
  /// pattern uses two independent slots.
  ///
  /// As upstream, the gap search reads the gaps of the size of the constant
  /// once per larger size (`_gaps[tree_index]` in the loop over
  /// `gap_index`): every gap it reads is consumed and the last one is used.
  int add(List<int> data) {
    const kMaxSize = 1 << (kIndexCount - 1);
    final size = data.length;
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);

    // Avoid sizes outside of the supported range.
    if (size == 0 || size > kMaxSize) {
      throw AsmJitException(
          AsmJitError.invalidArgument, 'Invalid constant size: $size');
    }

    var treeIndex = _ctz(size);

    // Avoid sizes, which are not aligned to power of 2.
    if ((1 << treeIndex) != size) {
      throw AsmJitException(
          AsmJitError.invalidArgument, 'Invalid constant size: $size');
    }

    var node = _tree[treeIndex].get(bytes, 0);
    if (node != null) return node.offset;

    // Before incrementing the current offset try if there is a gap that can
    // be used for the requested data.
    var offset = -1;
    var gapIndex = treeIndex;

    while (gapIndex != kIndexCount - 1) {
      final gap = _gaps[treeIndex];

      // Check if there is a gap.
      if (gap != null) {
        final gapOffset = gap.offset;
        var gapSize = gap.size;

        // Destroy the gap for now.
        _gaps[treeIndex] = gap.next;
        _freeGap(gap);

        offset = gapOffset;
        assert(offset % size == 0);

        gapSize -= size;
        if (gapSize > 0) _addGap(gapOffset, gapSize);
      }

      gapIndex++;
    }

    if (offset == -1) {
      // Get how many bytes have to be skipped so the address is aligned
      // accordingly to the 'size'.
      final diff = (size - (_size & (size - 1))) & (size - 1);

      if (diff != 0) {
        _addGap(_size, diff);
        _size += diff;
      }

      offset = _size;
      _size += size;
    }

    // Add the initial node to the right index.
    node = _ConstPoolTree.newNode(bytes, 0, size, offset, false);
    _tree[treeIndex].insert(node);
    if (size > _alignment) _alignment = size;

    // Now create a bunch of shared constants that are based on the data
    // pattern. We stop at size 4, it probably doesn't make sense to split
    // constants down to 1 byte.
    var pCount = 1;
    var smallerSize = size;

    while (smallerSize > 4) {
      pCount <<= 1;
      smallerSize >>= 1;

      assert(treeIndex != 0);
      treeIndex--;

      var dataPtr = 0;
      for (var i = 0; i < pCount; i++, dataPtr += smallerSize) {
        if (_tree[treeIndex].get(bytes, dataPtr) != null) continue;

        _tree[treeIndex].insert(_ConstPoolTree.newNode(
            bytes, dataPtr, smallerSize, offset + (i * smallerSize), true));
      }
    }

    _minItemSize =
        _minItemSize == 0 ? size : (size < _minItemSize ? size : _minItemSize);
    return offset;
  }

  /// Fills [dst] (at [dstOffset]) with the content of this constant pool
  /// (`fill()`): [size] bytes, the gaps zeroed.
  void fill(List<int> dst, [int dstOffset = 0]) {
    // Clears possible gaps, asmjit should never emit garbage to the output.
    dst.fillRange(dstOffset, dstOffset + _size, 0);

    for (var i = 0; i < kIndexCount; i++) {
      final dataSize = 1 << i;
      _tree[i].forEach((node) {
        if (!node.shared) {
          dst.setRange(dstOffset + node.offset,
              dstOffset + node.offset + dataSize, node.data);
        }
      });
    }
  }

  /// The content of this constant pool, [size] bytes ([fill]).
  Uint8List toBytes() {
    final out = Uint8List(_size);
    fill(out);
    return out;
  }

  static int _ctz(int x) {
    var n = 0;
    while ((x & 1) == 0) {
      x >>= 1;
      n++;
    }
    return n;
  }
}
