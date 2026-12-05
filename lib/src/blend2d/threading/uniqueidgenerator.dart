// Port of blend2d/threading/uniqueidgenerator_p.h and uniqueidgenerator.cpp
// (`BLUniqueIdGenerator`).
//
// Upstream's `global_state` is a process global, so ids are unique in the
// whole process. In the port it is a process-global native block
// (processglobal.dart) shared by all isolates; the thread-local cache
// (`tls_id_state`) is an isolate-local static (an isolate runs on one
// thread at a time).

import 'dart:ffi';

import 'package:asmjit/asmjit.dart' show Arch, Environment;

import 'atomic.dart';
import 'processglobal.dart';

/// `BLUniqueIdGenerator::Domain`.
abstract final class BLUniqueIdDomain {
  static const int kAny = 0;
  static const int kContext = 1;

  static const int kMaxValue = 1;
}

/// `BLUniqueIdGenerator`.
abstract final class BLUniqueIdGenerator {
  /// `BL_CACHE_LINE_SIZE`.
  static const int _kCacheLineSize = 64;

  /// `BL_TARGET_HAS_ATOMIC_64B` (64-bit targets and X86).
  static final bool _hasAtomic64 = sizeOf<IntPtr>() == 8 ||
      Environment.host().arch == Arch.x86 ||
      Environment.host().arch == Arch.x64;

  /// `static GlobalState global_state[Domain::kMaxValue + 1]` (one cache
  /// line per domain).
  static final int _globalState = ProcessGlobal.block('unique_id_generator',
      (BLUniqueIdDomain.kMaxValue + 1) * _kCacheLineSize);

  /// `GlobalState::fetch_add()`.
  static int _fetchAdd(int domainIndex, int n) {
    final int state = _globalState + domainIndex * _kCacheLineSize;
    if (_hasAtomic64) {
      // 64-Bit Atomics Implementation.
      return blAtomicFetchAddStrong64(Pointer<Uint64>.fromAddress(state), n);
    }

    // 32-Bit Atomics Implementation.
    //
    // This implementation doesn't always return an incrementing value as
    // it's not the point. The requirement is to never return the same
    // value, so it sacrifices one bit in `_lo` counter that would tell us to
    // increment `_hi` counter and try again.
    final Pointer<Uint32> hi = Pointer<Uint32>.fromAddress(state);
    final Pointer<Uint32> lo = Pointer<Uint32>.fromAddress(state + 4);
    const int kThresholdLo32 = 0x80000000;

    for (;;) {
      final int hiValue = blAtomicFetchStrong32(hi);
      final int loValue = blAtomicFetchAddStrong32(lo, n);

      // This MUST support even cases when the thread executing this
      // function right now is terminated. When we reach the threshold we
      // increment `_hi`, which would contain a new HIGH value that will be
      // used immediately, then we remove the threshold mark from LOW value
      // and try to get a new LOW and HIGH values to return.
      if ((loValue & kThresholdLo32) != 0) {
        blAtomicFetchAddStrong32(hi);

        // If the thread is interrupted here we only incremented the HIGH
        // value. In this case another thread that might call `next()` would
        // end up right here trying to clear `kThresholdLo32` from LOW value
        // as well, which is fine.
        blAtomicFetchAndStrong32(lo, ~kThresholdLo32);
        continue;
      }

      return (hiValue << 32) | loValue;
    }
  }

  // UniqueIdGenerator - API - TLS Support
  // =====================================

  // Unique ID generator with TLS support caches each `kLocalCacheCount`
  // count of IDs by using a thread local storage and only requests next
  // `kLocalCacheCount` IDs when the local cache was exhausted.
  static const int _kLocalCacheCount = 256;
  static final List<int> _tlsIdState =
      List<int>.filled(BLUniqueIdDomain.kMaxValue + 1, 0);

  /// `generate_id(domain)`.
  static int generateId(int domain) {
    if ((_tlsIdState[domain] & (_kLocalCacheCount - 1)) == 0) {
      _tlsIdState[domain] = _fetchAdd(domain, _kLocalCacheCount);
    }
    return ++_tlsIdState[domain];
  }
}
