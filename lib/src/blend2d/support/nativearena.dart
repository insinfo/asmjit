// An arena allocator of native memory (the port's counterpart of
// blend2d/support/arenaallocator_p.h for memory shared with worker isolates
// and native threads).
//
// Used by the asynchronous rendering context (`WorkerManager::_allocator`):
// render batches, command and job queues, jobs, shared states and fetch
// data are allocated here by the user thread and read by the workers. The
// semantics follow `ArenaAllocator`: allocations are bump-pointer
// allocations in blocks, `clear()` rewinds to the first block keeping all
// blocks (so steady-state rendering doesn't allocate), `reset()` frees all
// blocks. Addresses are absolute and never move.
//
// Unlike the edge arena (raster/edgestorage.dart) the placement of these
// allocations doesn't affect what is rendered, so the blocks are plain
// `calloc()`ed memory (64-byte aligned).

import 'dart:ffi';

import 'package:ffi/ffi.dart' as ffi;

/// Arena allocator of native memory (see the file comment).
final class NativeArena {
  /// `ArenaAllocator(block_size, block_alignment)`.
  NativeArena(this.blockSize, [this.blockAlignment = 8]);

  /// Default size of a block.
  final int blockSize;

  /// Default alignment of allocations ([alloc] without alignment).
  final int blockAlignment;

  final List<int> _raw = <int>[];
  final List<int> _data = <int>[];
  final List<int> _size = <int>[];

  int _block = -1;
  int _ptr = 0;
  int _end = 0;

  /// Number of blocks.
  int get blockCount => _data.length;

  /// Bytes allocated by all blocks.
  int get reservedBytes {
    int n = 0;
    for (final int s in _size) {
      n += s;
    }
    return n;
  }

  /// Current pointer.
  int get ptr => _ptr;

  /// `remaining_size()`.
  int get remainingSize => _end - _ptr;

  /// `align(alignment)`.
  void align(int alignment) {
    final int p = (_ptr + alignment - 1) & ~(alignment - 1);
    _ptr = p < _end ? p : _end;
  }

  /// `ensure(size)` - returns false on failure.
  bool ensure(int size) {
    if (size <= remainingSize) return true;
    return _allocSlow(0, 1) != 0;
  }

  /// `alloc(size, alignment)` - returns the address or 0 on failure.
  @pragma('vm:prefer-inline')
  int alloc(int size, [int alignment = 0]) {
    final int a = alignment == 0 ? blockAlignment : alignment;
    final int p = (_ptr + a - 1) & ~(a - 1);
    if (_block >= 0 && size <= _end - p) {
      _ptr = p + size;
      return p;
    }
    return _allocSlow(size, a);
  }

  /// `allocNoAlign(size)`.
  @pragma('vm:prefer-inline')
  int allocNoAlign(int size) {
    final int p = _ptr;
    if (_block >= 0 && size <= _end - p) {
      _ptr = p + size;
      return p;
    }
    return _allocSlow(size, 1);
  }

  /// `alloc_zeroed(size, alignment)`.
  int allocZeroed(int size, [int alignment = 0]) {
    final int p = alloc(size, alignment);
    if (p != 0 && size > 0) {
      Pointer<Uint8>.fromAddress(p).asTypedList(size).fillRange(0, size, 0);
    }
    return p;
  }

  int _allocSlow(int size, int alignment) {
    // Try the following blocks first (the arena was cleared).
    int next = _block + 1;
    while (next < _data.length) {
      final int p = (_data[next] + alignment - 1) & ~(alignment - 1);
      final int e = _data[next] + _size[next];
      if (size <= e - p) {
        _block = next;
        _ptr = p + size;
        _end = e;
        return p;
      }
      next++;
    }

    final int blockBytes =
        size + alignment > blockSize ? size + alignment : blockSize;
    final Pointer<Uint8> raw;
    try {
      raw = ffi.calloc<Uint8>(blockBytes + 64);
    } on Object {
      return 0;
    }
    if (raw.address == 0) return 0;
    final int data = (raw.address + 63) & ~63;
    _raw.add(raw.address);
    _data.add(data);
    _size.add(blockBytes);

    _block = _data.length - 1;
    final int p = (data + alignment - 1) & ~(alignment - 1);
    _ptr = p + size;
    _end = data + blockBytes;
    return p;
  }

  /// `clear()` - invalidates all allocations and rewinds to the first block
  /// (keeps the blocks).
  void clear() {
    if (_data.isEmpty) return;
    _block = 0;
    _ptr = _data[0];
    _end = _data[0] + _size[0];
  }

  /// `reset()` - frees all blocks.
  void reset() {
    for (final int raw in _raw) {
      ffi.calloc.free(Pointer<Uint8>.fromAddress(raw));
    }
    abandon();
  }

  /// Forgets all blocks without freeing them (the port's addition: memory
  /// that other threads may still read is leaked instead of freed).
  void abandon() {
    _raw.clear();
    _data.clear();
    _size.clear();
    _block = -1;
    _ptr = 0;
    _end = 0;
  }
}
