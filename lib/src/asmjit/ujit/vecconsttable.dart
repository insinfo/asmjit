/// Vector Constants Table
///
/// Ported from asmjit/ujit/vecconsttable.h

import 'dart:typed_data';
import 'dart:ffi'; // For Pointer, Uint8
import 'package:ffi/ffi.dart'; // For calloc

/// A vector constant.
///
/// Represents data that can be embedded into the instruction stream or constant pool.
class VecConst {
  final int width; // Width in bytes (16 for 128-bit, 32 for 256-bit)
  final Uint8List data;

  const VecConst(this.width, this.data);

  // Helper to create 128-bit constant from 64-bit values (repeated 2 times)
  factory VecConst.u64x2(int v0, int v1) {
    final data = ByteData(16);
    data.setUint64(0, v0, Endian.little);
    data.setUint64(8, v1, Endian.little);
    return VecConst(16, data.buffer.asUint8List());
  }

  // Repeated value
  factory VecConst.splat64(int v) {
    // For 256-bit (32 bytes)
    final data = ByteData(32);
    for (int i = 0; i < 4; i++) {
      data.setUint64(i * 8, v, Endian.little);
    }
    // Defaulting to 256 for "Native" on x86/64
    return VecConst(32, data.buffer.asUint8List());
  }

  factory VecConst.splat64_128(int v) {
    final data = ByteData(16);
    data.setUint64(0, v, Endian.little);
    data.setUint64(8, v, Endian.little);
    return VecConst(16, data.buffer.asUint8List());
  }

  /// Constants are compared by content, so a constant built at emit time
  /// (e.g. a TBL predicate) is shared like upstream's `simd_const_16b()`.
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! VecConst || other.width != width) return false;
    for (var i = 0; i < data.length; i++) {
      if (data[i] != other.data[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(width, Object.hashAll(data));
}

/// A table of common vector constants.
class VecConstTable {
  /// Room for 32 constants of 32 bytes. The 21 constants below take 672
  /// bytes; with 512 the table overflowed once enough of them had been used
  /// in one isolate (upstream's UniCompiler test suite reaches that).
  static const int kSize = 1024;
  static Pointer<Uint8>? _memory;
  static int _alignedAddress = 0;

  static final Map<VecConst, int> _offsets = {};

  // Standard constants
  static final VecConst p_0000000000000000 = _register(VecConst.splat64(0));
  static final VecConst p_FFFFFFFFFFFFFFFF = _register(VecConst.splat64(-1));

  // Sign bits of 8/16-bit elements and integer helpers.
  static final VecConst p_8080808080808080 =
      _register(VecConst.splat64(0x8080808080808080));
  static final VecConst p_8000800080008000 =
      _register(VecConst.splat64(0x8000800080008000));
  static final VecConst p_0000800000008000 =
      _register(VecConst.splat64(0x0000800000008000));
  static final VecConst p_0F0F0F0F0F0F0F0F =
      _register(VecConst.splat64(0x0F0F0F0F0F0F0F0F));
  static final VecConst p_1010101010101010 =
      _register(VecConst.splat64(0x1010101010101010));
  static final VecConst p_0100010001000100 =
      _register(VecConst.splat64(0x0100010001000100));

  // Sign bit of the scalar (lane 0) f32 / f64 only.
  static final VecConst sign32_scalar =
      _register(VecConst.u64x2(0x0000000080000000, 0));
  static final VecConst sign64_scalar =
      _register(VecConst.u64x2(0x8000000000000000, 0));

  // Float32 Neg/Abs
  static final VecConst p_8000000080000000 =
      _register(VecConst.splat64(0x8000000080000000));
  static final VecConst p_7FFFFFFF7FFFFFFF =
      _register(VecConst.splat64(0x7FFFFFFF7FFFFFFF));

  // Float64 Neg/Abs
  static final VecConst p_8000000000000000 =
      _register(VecConst.splat64(0x8000000000000000));
  static final VecConst p_7FFFFFFFFFFFFFFF =
      _register(VecConst.splat64(0x7FFFFFFFFFFFFFFF));
  static final VecConst p_FFFFFFFF00000000 =
      _register(VecConst.splat64(0xFFFFFFFF00000000));

  // 1.0 and the rounding magic numbers (2^23 / 2^52): adding and
  // subtracting them rounds to an integer in the current rounding mode.
  static final VecConst f32_1 = _register(VecConst.splat64(0x3F8000003F800000));
  static final VecConst f32_round_magic =
      _register(VecConst.splat64(0x4B0000004B000000));
  static final VecConst f64_1 = _register(VecConst.splat64(0x3FF0000000000000));
  static final VecConst f64_round_magic =
      _register(VecConst.splat64(0x4330000000000000));

  // 0.5 minus one ulp: floor(x + this) rounds halves up without rounding
  // values just below .5 up (used by roundHalfUp).
  static final VecConst f32_0_5_minus_1ulp =
      _register(VecConst.splat64(0x3EFFFFFF3EFFFFFF));
  static final VecConst f64_0_5_minus_1ulp =
      _register(VecConst.splat64(0x3FDFFFFFFFFFFFFF));

  static int _currentOffset = 0;

  static VecConst _register(VecConst vc) {
    if (_currentOffset + vc.width > kSize) {
      throw StateError('VecConstTable overflow');
    }
    _offsets[vc] = _currentOffset;
    // Constants are registered lazily (static finals); keep an already
    // materialized global table in sync.
    if (_memory != null) {
      Pointer<Uint8>.fromAddress(_alignedAddress)
          .asTypedList(kSize)
          .setRange(_currentOffset, _currentOffset + vc.width, vc.data);
    }
    _currentOffset += vc.width;
    // Align next to 32 bytes to be safe/perf friendly
    if (_currentOffset % 32 != 0) {
      _currentOffset = (_currentOffset + 31) & ~31;
    }
    return vc;
  }

  /// Returns the offset of the constant in the table.
  static int getOffset(VecConst c) {
    if (!_offsets.containsKey(c)) {
      // Ideally we should support ad-hoc registration, but for now specific constants only
      throw ArgumentError('VecConst not registered in table');
    }
    return _offsets[c]!;
  }

  /// Contents of the table (every constant registered so far at its offset),
  /// padded to [kSize]; embedded by UniCompiler as a function-local table.
  static Uint8List image() {
    final out = Uint8List(kSize);
    _offsets.forEach(
        (vc, offset) => out.setRange(offset, offset + vc.width, vc.data));
    return out;
  }

  /// Returns the base address of the table (aligned).
  /// Initializes memory on first call.
  static int getAddress() {
    if (_memory == null) {
      // Allocate with padding for alignment (64 bytes alignment)
      final totalSize = kSize + 64;
      _memory = calloc.allocate<Uint8>(totalSize);

      int addr = _memory!.address;
      // Align to 64 bytes
      _alignedAddress = (addr + 63) & ~63;

      // Populate
      final view =
          Pointer<Uint8>.fromAddress(_alignedAddress).asTypedList(kSize);
      // We can't use view.setRange efficiently strictly with typed_data without copy
      // But we can iterate.

      _offsets.forEach((vc, offset) {
        final data = vc.data;
        for (int i = 0; i < vc.width; i++) {
          // Safe because we registered them and checked bounds
          view[offset + i] = data[i];
        }
      });
    }
    return _alignedAddress;
  }
}

class VecConstTableRef {
  final VecConstTable? table;
  final int size; // Size in bytes

  const VecConstTableRef(this.table, this.size);
}
