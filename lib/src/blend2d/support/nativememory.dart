// Native memory blocks exposed to Dart as `Uint8List` views (the port's
// addition; upstream's data is native memory by definition).
//
// Pixel data of images created by the port lives in native memory so that
// native code (JIT pipelines, other isolates and native threads, see
// doc/design_multithread.md) can use it through a pointer, while Dart code
// keeps using `Uint8List` + byte index as everywhere else in the port.
//
// Lifetime: a block allocated by [NativeMemory.allocBytes] is owned by the
// returned `Uint8List` itself (`Pointer.asTypedList` with a native
// finalizer): it is released when the list, and every view of it, becomes
// unreachable. The block size is reported to the GC as external memory, so
// large images drive collections. Releasing an image impl (upstream's
// `free_impl`) only drops the impl's reference to the list, which keeps
// Dart code memory-safe: a `BLImageData` obtained earlier stays valid as
// long as it is referenced. Native code that only holds the address (native
// threads, other isolates) must make sure that the owner keeps a reference
// to the image while it is in use - exactly what upstream requires from its
// users and what the rendering context does (it keeps the image attached).
//
// [NativeMemory.addressOf] returns the address of a list registered here
// (allocated blocks and views created by [NativeMemory.view]); other lists
// (Dart heap lists, sublist views) are not native and callers must fall
// back to copying.

import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as ffi;

/// Native memory exposed as `Uint8List` views.
abstract final class NativeMemory {
  /// Alignment of blocks returned by [allocBytes] (a cache line, which is
  /// also upstream's `kLargeDataAlignment` of image data).
  static const int kDefaultAlignment = 64;

  /// Bytes that follow every block returned by [allocBytes]: SIMD code
  /// may read (never write) a vector past the last byte of a buffer.
  static const int kReadSlack = 64;

  static final Expando<int> _addresses = Expando<int>('native_address');

  /// Allocates a zeroed native block of [size] bytes aligned to
  /// [alignment] (a power of two) and returns a `Uint8List` view that owns
  /// it (see the lifetime notes above). [slack] zeroed bytes follow the
  /// block (at least [kReadSlack]).
  ///
  /// Throws [ArgumentError] if [size] is negative or the allocation fails
  /// and returns an empty Dart list (not native) when [size] is zero.
  static Uint8List allocBytes(int size,
      {int alignment = kDefaultAlignment, int slack = kReadSlack}) {
    if (size == 0) return Uint8List(0);
    final Pointer<Void> raw = _rawAlloc(size, alignment, slack);
    final Pointer<Uint8> p = _aligned(raw, alignment).cast<Uint8>();
    final Uint8List list =
        p.asTypedList(size, finalizer: ffi.calloc.nativeFree, token: raw);
    _addresses[list] = p.address;
    return list;
  }

  /// [allocBytes] for [count] `uint32_t` elements.
  static Uint32List allocUint32(int count,
      {int alignment = kDefaultAlignment, int slack = kReadSlack}) {
    if (count == 0) return Uint32List(0);
    final Pointer<Void> raw = _rawAlloc(count * 4, alignment, slack);
    final Pointer<Uint32> p = _aligned(raw, alignment).cast<Uint32>();
    final Uint32List list =
        p.asTypedList(count, finalizer: ffi.calloc.nativeFree, token: raw);
    _addresses[list] = p.address;
    return list;
  }

  /// [allocBytes] for [count] `uint64_t` elements.
  static Uint64List allocUint64(int count,
      {int alignment = kDefaultAlignment, int slack = kReadSlack}) {
    if (count == 0) return Uint64List(0);
    final Pointer<Void> raw = _rawAlloc(count * 8, alignment, slack);
    final Pointer<Uint64> p = _aligned(raw, alignment).cast<Uint64>();
    final Uint64List list =
        p.asTypedList(count, finalizer: ffi.calloc.nativeFree, token: raw);
    _addresses[list] = p.address;
    return list;
  }

  static Pointer<Void> _rawAlloc(int size, int alignment, int slack) {
    if (size < 0) throw ArgumentError.value(size, 'size');
    if (alignment <= 0 || (alignment & (alignment - 1)) != 0) {
      throw ArgumentError.value(alignment, 'alignment');
    }
    return ffi
        .calloc<Uint8>(size + alignment - 1 + math.max(slack, kReadSlack))
        .cast<Void>();
  }

  static Pointer<Void> _aligned(Pointer<Void> raw, int alignment) =>
      Pointer<Void>.fromAddress(
          (raw.address + alignment - 1) & ~(alignment - 1));

  /// Returns a `Uint8List` view of [size] bytes at [address] that does not
  /// own the memory (external data: the caller keeps it alive), registered
  /// so that [addressOf] returns [address].
  static Uint8List view(int address, int size) {
    if (address == 0 || size <= 0) return Uint8List(0);
    final Uint8List list =
        Pointer<Uint8>.fromAddress(address).asTypedList(size);
    _addresses[list] = address;
    return list;
  }

  /// The native address of the first element of [list], or 0 when [list]
  /// was not created by [allocBytes], [allocUint32], [allocUint64] or
  /// [view].
  static int addressOf(TypedData list) => _addresses[list] ?? 0;

  /// Whether [list] is a native block or view created here.
  static bool isNative(TypedData list) => _addresses[list] != null;
}
