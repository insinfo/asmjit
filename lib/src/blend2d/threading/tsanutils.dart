// Port of blend2d/threading/tsanutils_p.h (`bl::Threading::Barrier`,
// `TSanBarrier`).
//
// There is no thread sanitizer for Dart code, so `TSanBarrier` is always
// the no-op variant (upstream's build without `BL_SANITIZE_THREAD`).

import 'dart:ffi';

import 'atomic.dart';

/// `bl::Threading::Barrier` - a memory barrier built on an atomic word in
/// native memory: `release()` once before worker threads start and
/// `acquire()` by each worker thread.
final class Barrier {
  Barrier.at(int address) : barrier = Pointer<Uint32>.fromAddress(address);

  /// `uint32_t barrier`.
  final Pointer<Uint32> barrier;

  void release() => blAtomicStoreStrong32(barrier, 0);

  void acquire() => blAtomicFetchStrong32(barrier);
}

/// `bl::Threading::TSanBarrier` (no-op).
final class TSanBarrier {
  const TSanBarrier();

  void release() {}

  void acquire() {}
}
