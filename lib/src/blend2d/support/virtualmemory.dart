// Reserved native memory regions (the port's addition; upstream allocates
// the memory shared by its worker threads with `malloc()`, see
// doc/design_multithread.md, "Regiões de memória").
//
// The edge storage of the asynchronous rendering context must have stable
// addresses that every worker (isolates of mode A, native threads of
// mode B) can use while the owner keeps allocating: a region is reserved
// once (virtual address space only) and used as a single `Int32List` view
// in every isolate, so edge "pointers" are word indexes valid everywhere.
//
//   - POSIX (Linux, Android, macOS, iOS): `mmap(PROT_READ | PROT_WRITE,
//     MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE)` - pages are committed by
//     the kernel on first touch and read as zero.
//   - Windows: `VirtualAlloc(MEM_RESERVE, PAGE_NOACCESS)`, the owner of a
//     range commits it (`MEM_COMMIT`, zeroed) before writing to it
//     ([VirtualRegion.commit]).
//
// Reservations that fail (32-bit address space, strict overcommit) are
// retried with a smaller size by the caller.

import 'dart:ffi';

import '../threading/osapi.dart' show hostIsApple, hostIsWindows;

// `off_t` is `long` on every supported POSIX host (32-bit Linux without
// `_FILE_OFFSET_BITS=64` and all 64-bit hosts).
typedef _MmapN = Pointer<Void> Function(
    Pointer<Void>, Size, Int, Int, Int, Long);
typedef _MmapD = Pointer<Void> Function(Pointer<Void>, int, int, int, int, int);
typedef _MunmapN = Int Function(Pointer<Void>, Size);
typedef _MunmapD = int Function(Pointer<Void>, int);

typedef _VirtualAllocN = Pointer<Void> Function(
    Pointer<Void>, Size, Uint32, Uint32);
typedef _VirtualAllocD = Pointer<Void> Function(Pointer<Void>, int, int, int);
typedef _VirtualFreeN = Int32 Function(Pointer<Void>, Size, Uint32);
typedef _VirtualFreeD = int Function(Pointer<Void>, int, int);

final class _Posix {
  _Posix._();
  static final _Posix instance = _Posix._();

  final DynamicLibrary _lib = DynamicLibrary.process();
  late final _MmapD mmap =
      _lib.lookupFunction<_MmapN, _MmapD>('mmap', isLeaf: true);
  late final _MunmapD munmap =
      _lib.lookupFunction<_MunmapN, _MunmapD>('munmap', isLeaf: true);

  static const int kProtRead = 1;
  static const int kProtWrite = 2;
  static const int kMapPrivate = 2;

  static int get kMapAnonymous => hostIsApple ? 0x1000 : 0x20;

  // MIPS uses other values; the port doesn't run there.
  static int get kMapNoReserve => hostIsApple ? 0x40 : 0x4000;
}

final class _Windows {
  _Windows._();
  static final _Windows instance = _Windows._();

  final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');
  late final _VirtualAllocD virtualAlloc = _kernel32
      .lookupFunction<_VirtualAllocN, _VirtualAllocD>('VirtualAlloc',
          isLeaf: true);
  late final _VirtualFreeD virtualFree = _kernel32
      .lookupFunction<_VirtualFreeN, _VirtualFreeD>('VirtualFree',
          isLeaf: true);

  static const int kMemCommit = 0x1000;
  static const int kMemReserve = 0x2000;
  static const int kMemRelease = 0x8000;
  static const int kPageNoAccess = 0x01;
  static const int kPageReadWrite = 0x04;
}

/// A reserved region of virtual memory (see the file comment).
final class VirtualRegion {
  VirtualRegion._(this.address, this.size);

  /// Granularity of [commit] (Windows) and alignment of [size].
  static const int kGranularity = 64 * 1024;

  /// The base address (page aligned).
  final int address;

  /// The size in bytes.
  final int size;

  bool _released = false;

  /// Whether pages must be committed by [commit] before they are written
  /// (Windows).
  static bool get needsCommit => hostIsWindows;

  /// Whether the host is a 64-bit one (reservations are large there).
  static bool get is64Bit => sizeOf<IntPtr>() == 8;

  /// A handle of a region reserved by another isolate (only [commit] may be
  /// used; the owner releases it).
  factory VirtualRegion.attach(int address, int size) =>
      VirtualRegion._(address, size).._released = true;

  /// Reserves [size] bytes (rounded up to [kGranularity]); returns null when
  /// the reservation fails.
  static VirtualRegion? reserve(int size) {
    if (size <= 0) return null;
    size = (size + kGranularity - 1) & ~(kGranularity - 1);
    try {
      if (hostIsWindows) {
        final _Windows w = _Windows.instance;
        final Pointer<Void> p = w.virtualAlloc(
            nullptr, size, _Windows.kMemReserve, _Windows.kPageNoAccess);
        if (p.address == 0) return null;
        return VirtualRegion._(p.address, size);
      } else {
        final _Posix px = _Posix.instance;
        final Pointer<Void> p = px.mmap(
            nullptr,
            size,
            _Posix.kProtRead | _Posix.kProtWrite,
            _Posix.kMapPrivate | _Posix.kMapAnonymous | _Posix.kMapNoReserve,
            -1,
            0);
        // MAP_FAILED is `(void*)-1`.
        if (p.address == 0 || p.address == -1 || p.address == 0xFFFFFFFF) {
          return null;
        }
        return VirtualRegion._(p.address, size);
      }
    } on Object {
      return null;
    }
  }

  /// Commits the bytes [offset]..[offset] + [length] of the region (no-op
  /// outside of Windows). Returns false on failure.
  bool commit(int offset, int length) {
    if (!hostIsWindows || length <= 0) return true;
    final int start = offset & ~(kGranularity - 1);
    final int end = (offset + length + kGranularity - 1) & ~(kGranularity - 1);
    final Pointer<Void> p = _Windows.instance.virtualAlloc(
        Pointer<Void>.fromAddress(address + start),
        (end > size ? size : end) - start,
        _Windows.kMemCommit,
        _Windows.kPageReadWrite);
    return p.address != 0;
  }

  /// Releases the region (idempotent).
  void release() {
    if (_released) return;
    _released = true;
    if (hostIsWindows) {
      _Windows.instance.virtualFree(
          Pointer<Void>.fromAddress(address), 0, _Windows.kMemRelease);
    } else {
      _Posix.instance.munmap(Pointer<Void>.fromAddress(address), size);
    }
  }

  /// Whether [release] was called.
  bool get isReleased => _released;
}
