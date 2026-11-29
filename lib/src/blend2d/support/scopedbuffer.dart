// Port of blend2d/support/scopedbuffer_p.h (bl::ScopedBuffer,
// bl::ScopedBufferTmp<N>).
//
// The buffer is a `Uint8List` that grows on demand; `alloc()` returns it
// (its length may exceed the requested size, like upstream's capacity).
// Callers that need typed views create them over [ScopedBuffer.alloc]'s
// result (`buffer.asFloat64List()` etc.).

import 'dart:typed_data';

/// `bl::ScopedBuffer`.
class ScopedBuffer {
  Uint8List? _mem;
  int _capacity = 0;

  ScopedBuffer();

  /// `get()`.
  Uint8List? get() => _mem;

  int get capacity => _capacity;

  /// `alloc(size)`.
  Uint8List alloc(int size) {
    final Uint8List? mem = _mem;
    if (mem != null && size <= _capacity) return mem;
    // Keep 8-byte multiples so 64-bit typed views can be created.
    final Uint8List m = Uint8List((size + 7) & ~7);
    _mem = m;
    _capacity = size;
    return m;
  }

  /// `alloc_zeroed(size)`.
  Uint8List allocZeroed(int size) {
    final Uint8List p = alloc(size);
    p.fillRange(0, size, 0);
    return p;
  }

  void reset() {
    _mem = null;
    _capacity = 0;
  }
}

/// `bl::ScopedBufferTmp<N>` - starts with an `N` bytes buffer.
class ScopedBufferTmp extends ScopedBuffer {
  final int _n;

  ScopedBufferTmp(this._n) {
    _mem = Uint8List((_n + 7) & ~7);
    _capacity = _n;
  }

  @override
  void reset() {
    _mem = Uint8List((_n + 7) & ~7);
    _capacity = _n;
  }
}
