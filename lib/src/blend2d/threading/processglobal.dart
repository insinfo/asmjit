// Process-global native memory blocks (the port's addition).
//
// Upstream's globals (`static GlobalState global_state[]` of the unique id
// generator, ...) are shared by all threads of the process. Static fields
// of Dart are per isolate, so state that must be shared by every isolate
// (and native thread) of the process lives in a native block that is found
// by name: the first user allocates the block and publishes its address in
// an environment variable of the process (the only process-wide name space
// reachable from Dart without native code); later users read it back.
//
// POSIX: `setenv(name, value, 0)` never overwrites, so when two isolates
// race the first published block wins (glibc and Apple's libc serialize
// `setenv()` with a lock) and the loser frees its block. Windows has no
// "don't overwrite" variant: a race between two first users of the same
// name can create two blocks, so blocks should be created before workers
// are spawned (the thread pool does it). Blocks are never freed (as
// upstream's globals) and are zeroed; an `init` function prepares a block
// before it is published, so users never see an uninitialized block.

import 'dart:ffi';
import 'dart:io' show pid;

import 'package:ffi/ffi.dart' as ffi;

import 'osapi.dart';

/// Process-global native memory blocks shared by all isolates.
abstract final class ProcessGlobal {
  static final Map<String, int> _cache = <String, int>{};

  /// Returns the address of the zeroed process-global block named [name]
  /// of [size] bytes (64-byte aligned), allocating it on first use in the
  /// process and calling [init] on it before it is published. All users of
  /// a name must agree on its size and initialization.
  static int block(String name, int size, [void Function(int address)? init]) {
    final int? cached = _cache[name];
    if (cached != null) return cached;

    // The process id is part of the name: child processes inherit the
    // environment, but not the memory.
    final String varName = 'ASMJIT_BL_GLOBAL_${name.toUpperCase()}_$pid';
    int address = _read(varName);
    if (address == 0) {
      final Pointer<Uint8> raw = ffi.calloc<Uint8>(size + 64);
      final int aligned = (raw.address + 63) & ~63;
      init?.call(aligned);
      _publish(varName, aligned);
      address = _read(varName);
      if (address != aligned) ffi.calloc.free(raw);
    }
    _cache[name] = address;
    return address;
  }

  static int _read(String varName) {
    final Pointer<Char> name = varName.toNativeUtf8().cast<Char>();
    try {
      if (hostIsWindows) {
        final Pointer<Char> buf = ffi.calloc<Char>(64);
        try {
          final int n =
              WindowsApi.instance.getEnvironmentVariable(name, buf, 64);
          if (n == 0 || n >= 64) return 0;
          return int.tryParse(buf.cast<ffi.Utf8>().toDartString(), radix: 16) ??
              0;
        } finally {
          ffi.calloc.free(buf);
        }
      }
      final Pointer<Char> value = PosixApi.instance.getenv(name);
      if (value == nullptr) return 0;
      return int.tryParse(value.cast<ffi.Utf8>().toDartString(), radix: 16) ??
          0;
    } finally {
      ffi.calloc.free(name);
    }
  }

  static void _publish(String varName, int address) {
    final Pointer<Char> name = varName.toNativeUtf8().cast<Char>();
    final Pointer<Char> value =
        address.toRadixString(16).toNativeUtf8().cast<Char>();
    try {
      if (hostIsWindows) {
        // Re-check right before writing to narrow the race (see above).
        if (_read(varName) == 0) {
          WindowsApi.instance.setEnvironmentVariable(name, value);
        }
      } else {
        PosixApi.instance.setenv(name, value, 0);
      }
    } finally {
      ffi.calloc.free(name);
      ffi.calloc.free(value);
    }
  }
}
