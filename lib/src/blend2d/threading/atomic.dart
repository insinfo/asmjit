// Port of blend2d/threading/atomic_p.h (and the atomic helpers of
// blend2d/core/api-impl.h) on top of the native atomics of
// nativeatomic.dart.
//
// Upstream's functions are templates over the integer type; the port has a
// `32` and a `64` variant of each one taking a `Pointer<Uint32>` /
// `Pointer<Uint64>` to native memory. Every operation is at least as strong
// as upstream's memory order (see nativeatomic.dart): relaxed variants are
// kept so ported code reads like upstream.
//
// `BLAtomic` is the address-based interface of the multithreading design
// (doc/design_multithread.md, "Primitivas"): the same operations on raw
// addresses (`int`), plus `instructionSync()` and `spinPause()`.

import 'dart:ffi';

import 'nativeatomic.dart';

NativeAtomicOps get _ops => NativeAtomicOps.instance;

// Threading - Atomic Operations (atomic_p.h)
// ==========================================

/// `bl_atomic_thread_fence()` (always sequentially consistent).
void blAtomicThreadFence() => _ops.fence();

/// `bl_atomic_fetch_relaxed()`.
int blAtomicFetchRelaxed32(Pointer<Uint32> p) => _ops.load32(p);
int blAtomicFetchRelaxed64(Pointer<Uint64> p) => _ops.load64(p);

/// `bl_atomic_fetch_strong()` (acquire).
int blAtomicFetchStrong32(Pointer<Uint32> p) => _ops.load32(p);
int blAtomicFetchStrong64(Pointer<Uint64> p) => _ops.load64(p);

/// `bl_atomic_store_relaxed()`.
void blAtomicStoreRelaxed32(Pointer<Uint32> p, int value) =>
    _ops.store32(p, value);
void blAtomicStoreRelaxed64(Pointer<Uint64> p, int value) =>
    _ops.store64(p, value);

/// `bl_atomic_store_strong()` (release).
void blAtomicStoreStrong32(Pointer<Uint32> p, int value) =>
    _ops.store32(p, value);
void blAtomicStoreStrong64(Pointer<Uint64> p, int value) =>
    _ops.store64(p, value);

/// `bl_atomic_fetch_or_relaxed()`.
int blAtomicFetchOrRelaxed32(Pointer<Uint32> p, int value) =>
    _ops.fetchOr32(p, value);
int blAtomicFetchOrRelaxed64(Pointer<Uint64> p, int value) =>
    _ops.fetchOr64(p, value);

/// `bl_atomic_fetch_or_strong()` (acq_rel).
int blAtomicFetchOrStrong32(Pointer<Uint32> p, int value) =>
    _ops.fetchOr32(p, value);
int blAtomicFetchOrStrong64(Pointer<Uint64> p, int value) =>
    _ops.fetchOr64(p, value);

/// `bl_atomic_fetch_or_seq_cst()`.
int blAtomicFetchOrSeqCst32(Pointer<Uint32> p, int value) =>
    _ops.fetchOr32(p, value);
int blAtomicFetchOrSeqCst64(Pointer<Uint64> p, int value) =>
    _ops.fetchOr64(p, value);

/// `bl_atomic_fetch_and_relaxed()`.
int blAtomicFetchAndRelaxed32(Pointer<Uint32> p, int value) =>
    _ops.fetchAnd32(p, value);
int blAtomicFetchAndRelaxed64(Pointer<Uint64> p, int value) =>
    _ops.fetchAnd64(p, value);

/// `bl_atomic_fetch_and_strong()` (acq_rel).
int blAtomicFetchAndStrong32(Pointer<Uint32> p, int value) =>
    _ops.fetchAnd32(p, value);
int blAtomicFetchAndStrong64(Pointer<Uint64> p, int value) =>
    _ops.fetchAnd64(p, value);

/// `bl_atomic_fetch_and_seq_cst()`.
int blAtomicFetchAndSeqCst32(Pointer<Uint32> p, int value) =>
    _ops.fetchAnd32(p, value);
int blAtomicFetchAndSeqCst64(Pointer<Uint64> p, int value) =>
    _ops.fetchAnd64(p, value);

/// `bl_atomic_compare_exchange()` - `std::atomic_compare_exchange_strong()`:
/// on failure the current value is stored to [expected].
bool blAtomicCompareExchange32(
    Pointer<Uint32> p, Pointer<Uint32> expected, int desired) {
  final int e = expected.value;
  final int prev = _ops.compareExchange32(p, e, desired);
  if (prev == e) return true;
  expected.value = prev;
  return false;
}

bool blAtomicCompareExchange64(
    Pointer<Uint64> p, Pointer<Uint64> expected, int desired) {
  final int e = expected.value;
  final int prev = _ops.compareExchange64(p, e, desired);
  if (prev == e) return true;
  expected.value = prev;
  return false;
}

// Atomic Operations (api-impl.h)
// ==============================

/// `bl_atomic_fetch_add_relaxed()`.
int blAtomicFetchAddRelaxed32(Pointer<Uint32> p, [int n = 1]) =>
    _ops.fetchAdd32(p, n);
int blAtomicFetchAddRelaxed64(Pointer<Uint64> p, [int n = 1]) =>
    _ops.fetchAdd64(p, n);

/// `bl_atomic_fetch_add_strong()`.
int blAtomicFetchAddStrong32(Pointer<Uint32> p, [int n = 1]) =>
    _ops.fetchAdd32(p, n);
int blAtomicFetchAddStrong64(Pointer<Uint64> p, [int n = 1]) =>
    _ops.fetchAdd64(p, n);

/// `bl_atomic_fetch_sub_relaxed()`.
int blAtomicFetchSubRelaxed32(Pointer<Uint32> p, [int n = 1]) =>
    _ops.fetchSub32(p, n);
int blAtomicFetchSubRelaxed64(Pointer<Uint64> p, [int n = 1]) =>
    _ops.fetchSub64(p, n);

/// `bl_atomic_fetch_sub_strong()`.
int blAtomicFetchSubStrong32(Pointer<Uint32> p, [int n = 1]) =>
    _ops.fetchSub32(p, n);
int blAtomicFetchSubStrong64(Pointer<Uint64> p, [int n = 1]) =>
    _ops.fetchSub64(p, n);

// BLAtomic - address-based interface (doc/design_multithread.md)
// ==============================================================

/// Atomic operations on native addresses (leaf FFI calls to generated
/// code; see nativeatomic.dart for the backends and memory orders).
abstract final class BLAtomic {
  static int load32Acquire(int addr) =>
      _ops.load32(Pointer<Uint32>.fromAddress(addr));
  static int load64Acquire(int addr) =>
      _ops.load64(Pointer<Uint64>.fromAddress(addr));
  static void store32Release(int addr, int v) =>
      _ops.store32(Pointer<Uint32>.fromAddress(addr), v);
  static void store64Release(int addr, int v) =>
      _ops.store64(Pointer<Uint64>.fromAddress(addr), v);
  static int fetchAdd32(int addr, int v) =>
      _ops.fetchAdd32(Pointer<Uint32>.fromAddress(addr), v);
  static int fetchAdd64(int addr, int v) =>
      _ops.fetchAdd64(Pointer<Uint64>.fromAddress(addr), v);
  static int fetchSub32(int addr, int v) =>
      _ops.fetchSub32(Pointer<Uint32>.fromAddress(addr), v);
  static int fetchSub64(int addr, int v) =>
      _ops.fetchSub64(Pointer<Uint64>.fromAddress(addr), v);
  static int fetchOr32(int addr, int v) =>
      _ops.fetchOr32(Pointer<Uint32>.fromAddress(addr), v);
  static int fetchOr64(int addr, int v) =>
      _ops.fetchOr64(Pointer<Uint64>.fromAddress(addr), v);
  static int fetchAnd32(int addr, int v) =>
      _ops.fetchAnd32(Pointer<Uint32>.fromAddress(addr), v);
  static int fetchAnd64(int addr, int v) =>
      _ops.fetchAnd64(Pointer<Uint64>.fromAddress(addr), v);
  static int fetchXor32(int addr, int v) =>
      _ops.fetchXor32(Pointer<Uint32>.fromAddress(addr), v);
  static int exchange32(int addr, int v) =>
      _ops.exchange32(Pointer<Uint32>.fromAddress(addr), v);
  static int exchange64(int addr, int v) =>
      _ops.exchange64(Pointer<Uint64>.fromAddress(addr), v);

  /// Returns the previous value (equal to [expected] on success).
  static int compareExchange32(int addr, int expected, int desired) => _ops
      .compareExchange32(Pointer<Uint32>.fromAddress(addr), expected, desired);
  static int compareExchange64(int addr, int expected, int desired) => _ops
      .compareExchange64(Pointer<Uint64>.fromAddress(addr), expected, desired);

  /// `dmb ish` / `mfence`.
  static void fullFence() => _ops.fence();

  /// `isb` on AArch64, nothing on x86.
  static void instructionSync() => _ops.instructionSync();

  /// `yield` / `pause`.
  static void spinPause() => _ops.pause();

  /// The backend of this host.
  static NativeAtomicBackend get backend => _ops.backend;

  /// Addresses of the native routines (see
  /// [NativeAtomicOps.functionAddresses]).
  static Map<String, int> get functionAddresses => _ops.functionAddresses;
}
