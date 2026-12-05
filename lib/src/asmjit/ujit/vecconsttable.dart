/// Vector Constants Table
///
/// Ported from asmjit/ujit/vecconsttable.h and vecconsttable.cpp.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// A field of [VecConstTable] (`VecConstNative<T>` or `VecConst128<T>` of
/// upstream).
///
/// Upstream identifies a constant by its address inside the table; the port
/// identifies it by this descriptor, and [VecConstTable.offsetOf] gives its
/// place in a table.
class VecConst {
  /// The name of the field in upstream's `VecConstTable`.
  final String name;

  /// The first 16 bytes of the constant (a 128-bit lane, little endian), or
  /// all the bytes of a [VecConst.raw] field.
  final Uint8List lane;

  /// Whether the constant is `VecConstNative` (32 bytes on x86, 16 bytes on
  /// AArch64: the 128-bit lane repeated); otherwise it is `VecConst128` (or
  /// a [VecConst.raw] field).
  final bool native;

  /// The alignment of a [VecConst.raw] field (0 for the other constants,
  /// which are aligned to their size).
  final int rawAlignment;

  VecConst._(this.name, this.lane, this.native) : rawAlignment = 0;

  /// Any other field of a struct derived from `VecConstTable` (a derived
  /// table can hold `VecConst256`, `VecConst512` or plain arrays such as
  /// `uint64_t[65]`): [bytes] placed at the next multiple of [alignment].
  VecConst.raw(this.name, Uint8List bytes, {required int alignment})
      : lane = bytes,
        native = false,
        rawAlignment = alignment;

  /// `VecConstNative<uint64_t> {{ REPEAT_128B(l, h) }}`: a native constant
  /// whose 128-bit lane is [l] (low) and [h] (high), repeated.
  factory VecConst.native128x64(String name, int h, int l) {
    final d = ByteData(16)
      ..setUint64(0, l, Endian.little)
      ..setUint64(8, h, Endian.little);
    return VecConst._(name, d.buffer.asUint8List(), true);
  }

  /// Whether this is a [VecConst.raw] field.
  bool get isRaw => rawAlignment != 0;

  /// The alignment of the field in a table whose native width is
  /// [nativeWidth] bytes.
  int alignIn(int nativeWidth) => isRaw ? rawAlignment : sizeIn(nativeWidth);

  /// `make_const<VecConstNative<uint64_t>>(v)`: [v] in every 64-bit element.
  factory VecConst.native64(String name, int v) {
    final d = ByteData(16)
      ..setUint64(0, v, Endian.little)
      ..setUint64(8, v, Endian.little);
    return VecConst._(name, d.buffer.asUint8List(), true);
  }

  /// `make_const<VecConstNative<uint32_t|float>>(v)`: the 32-bit pattern [v]
  /// in every 32-bit element.
  factory VecConst.native32(String name, int v) =>
      VecConst.native64(name, (v << 32) | (v & 0xFFFFFFFF));

  /// `make_const<VecConst128<uint64_t>>(h, l)`.
  factory VecConst.v128x64(String name, int h, int l) {
    final d = ByteData(16)
      ..setUint64(0, l, Endian.little)
      ..setUint64(8, h, Endian.little);
    return VecConst._(name, d.buffer.asUint8List(), false);
  }

  /// The size of the constant in a table whose native width is
  /// [nativeWidth] bytes.
  int sizeIn(int nativeWidth) =>
      isRaw ? lane.length : (native ? nativeWidth : 16);

  /// The bytes of the constant in a table whose native width is
  /// [nativeWidth] bytes.
  Uint8List bytesIn(int nativeWidth) {
    if (isRaw) return lane;
    final n = sizeIn(nativeWidth);
    final out = Uint8List(n);
    for (var i = 0; i < n; i += 16) {
      out.setRange(i, i + 16, lane);
    }
    return out;
  }

  /// The first two 64-bit elements (`u0`, `u1` of `_new_vec_const()`).
  int get u0 => ByteData.sublistView(lane).getUint64(0, Endian.little);
  int get u1 => ByteData.sublistView(lane).getUint64(8, Endian.little);

  @override
  String toString() => 'VecConst($name)';
}

/// The table of vector constants used by UniCompiler (`VecConstTable`).
///
/// Upstream defines it as a struct whose fields are 32 bytes on x86
/// (`VecConstNative` is `VecConst256` there) and 16 bytes on AArch64; the port
/// has one table per layout ([x86] and [a64]) and a UniCompiler uses the one
/// of its target. The table lives in native memory (allocated on first use of
/// [address]) and the generated code addresses it absolutely, as upstream
/// addresses its static `vec_const_table`.
///
/// A table can be extended with more constants ([VecConstTable.extend]), like
/// a struct derived from upstream's `VecConstTable` passed as
/// `VecConstTableRef`.
class VecConstTable {
  static final VecConst p_0000000000000000 =
      VecConst.native64('p_0000000000000000', 0x0000000000000000);
  static final VecConst p_FFFFFFFFFFFFFFFF =
      VecConst.native64('p_FFFFFFFFFFFFFFFF', 0xFFFFFFFFFFFFFFFF);

  static final VecConst p_8080808080808080 =
      VecConst.native64('p_8080808080808080', 0x8080808080808080);
  static final VecConst p_8000800080008000 =
      VecConst.native64('p_8000800080008000', 0x8000800080008000);
  static final VecConst p_8000000080000000 =
      VecConst.native64('p_8000000080000000', 0x8000000080000000);
  static final VecConst p_8000000000000000 =
      VecConst.native64('p_8000000000000000', 0x8000000000000000);

  static final VecConst p_7F7F7F7F7F7F7F7F =
      VecConst.native64('p_7F7F7F7F7F7F7F7F', 0x7F7F7F7F7F7F7F7F);
  static final VecConst p_7FFF7FFF7FFF7FFF =
      VecConst.native64('p_7FFF7FFF7FFF7FFF', 0x7FFF7FFF7FFF7FFF);
  static final VecConst p_7FFFFFFF7FFFFFFF =
      VecConst.native64('p_7FFFFFFF7FFFFFFF', 0x7FFFFFFF7FFFFFFF);
  static final VecConst p_7FFFFFFFFFFFFFFF =
      VecConst.native64('p_7FFFFFFFFFFFFFFF', 0x7FFFFFFFFFFFFFFF);

  static final VecConst p_0100010001000100 =
      VecConst.native64('p_0100010001000100', 0x0100010001000100);
  static final VecConst p_00FF00FF00FF00FF =
      VecConst.native64('p_00FF00FF00FF00FF', 0x00FF00FF00FF00FF);
  static final VecConst p_0F0F0F0F0F0F0F0F =
      VecConst.native64('p_0F0F0F0F0F0F0F0F', 0x0F0F0F0F0F0F0F0F);

  static final VecConst p_1010101010101010 =
      VecConst.native64('p_1010101010101010', 0x1010101010101010);

  static final VecConst p_FFFFFFFF00000000 =
      VecConst.native64('p_FFFFFFFF00000000', 0xFFFFFFFF00000000);

  static final VecConst p_0000800000008000 =
      VecConst.native64('p_0000800000008000', 0x0000800000008000);

  /// `make_const<VecConst128<uint32_t>>(0u, 0u, 0u, 0x80000000u)`.
  static final VecConst sign32_scalar =
      VecConst.v128x64('sign32_scalar', 0, 0x0000000080000000);

  /// `make_const<VecConst128<uint64_t>>(0u, 0x8000000000000000u)`.
  static final VecConst sign64_scalar =
      VecConst.v128x64('sign64_scalar', 0, 0x8000000000000000);

  /// 0.49999997 (0.5f - 1ulp).
  static final VecConst f32_0_5_minus_1ulp =
      VecConst.native64('f32_0_5_minus_1ulp', 0x3EFFFFFF3EFFFFFF);
  static final VecConst f32_0_5 = VecConst.native32('f32_0_5', 0x3F000000);
  static final VecConst f32_1 = VecConst.native32('f32_1', 0x3F800000);

  /// 8388608.0f.
  static final VecConst f32_round_magic =
      VecConst.native32('f32_round_magic', 0x4B000000);

  /// 0.49999999999999994 (0.5 - 1ulp).
  static final VecConst f64_0_5_minus_1ulp =
      VecConst.native64('f64_0_5_minus_1ulp', 0x3FDFFFFFFFFFFFFF);
  static final VecConst f64_0_5 =
      VecConst.native64('f64_0_5', 0x3FE0000000000000);
  static final VecConst f64_1 = VecConst.native64('f64_1', 0x3FF0000000000000);

  /// 4503599627370496.0.
  static final VecConst f64_round_magic =
      VecConst.native64('f64_round_magic', 0x4330000000000000);

  /// The fields of upstream's `VecConstTable`, in declaration order.
  static final List<VecConst> fields = [
    p_0000000000000000,
    p_FFFFFFFFFFFFFFFF,
    p_8080808080808080,
    p_8000800080008000,
    p_8000000080000000,
    p_8000000000000000,
    p_7F7F7F7F7F7F7F7F,
    p_7FFF7FFF7FFF7FFF,
    p_7FFFFFFF7FFFFFFF,
    p_7FFFFFFFFFFFFFFF,
    p_0100010001000100,
    p_00FF00FF00FF00FF,
    p_0F0F0F0F0F0F0F0F,
    p_1010101010101010,
    p_FFFFFFFF00000000,
    p_0000800000008000,
    sign32_scalar,
    sign64_scalar,
    f32_0_5_minus_1ulp,
    f32_0_5,
    f32_1,
    f32_round_magic,
    f64_0_5_minus_1ulp,
    f64_0_5,
    f64_1,
    f64_round_magic,
  ];

  /// `vec_const_table` of an x86 build (`VecConstNative` = 32 bytes).
  static final VecConstTable x86 = VecConstTable._(fields, 32);

  /// `vec_const_table` of an AArch64 build (`VecConstNative` = 16 bytes).
  static final VecConstTable a64 = VecConstTable._(fields, 16);

  /// The constants of the table, in order.
  final List<VecConst> entries;

  /// The size of a `VecConstNative` field (32 on x86, 16 on AArch64).
  final int nativeWidth;

  final Map<VecConst, int> _offsets = {};
  late final int size;
  int _address = 0;

  /// An address reported by [address] instead of the table's native memory,
  /// for code-generation tests that never execute the code: the listings of
  /// upstream are recorded on 64-bit hosts, where the table lies above 4 GiB
  /// and is loaded with a 64-bit immediate; on a 32-bit host the real
  /// address fits a 32-bit immediate and the code size differs.
  int? addressOverride;

  VecConstTable._(List<VecConst> entries, this.nativeWidth,
      {VecConstTable? base, int minStructAlignment = 16})
      : entries = List.unmodifiable(entries) {
    // Struct layout: every field is aligned to its size (`ASMJIT_ALIGNAS`),
    // and so is the struct. The fields of a derived struct follow the base
    // subobject (`sizeof(base)` bytes).
    var offset = 0;
    var align = minStructAlignment;
    var first = 0;
    if (base != null) {
      for (final c in base.entries) {
        _offsets[c] = base._offsets[c]!;
      }
      offset = base.size;
      first = base.entries.length;
      if (base._align > align) align = base._align;
    }
    for (var i = first; i < this.entries.length; i++) {
      final c = this.entries[i];
      final n = c.sizeIn(nativeWidth);
      final a = c.alignIn(nativeWidth);
      offset = (offset + a - 1) & ~(a - 1);
      if (_offsets.containsKey(c)) {
        throw ArgumentError('duplicate constant ${c.name}');
      }
      _offsets[c] = offset;
      offset += n;
      if (a > align) align = a;
    }
    _align = align;
    size = (offset + align - 1) & ~(align - 1);
  }

  /// The alignment of the struct.
  late final int _align;

  /// A table with the constants of [base] followed by [extra] (a struct
  /// derived from `VecConstTable`).
  factory VecConstTable.extend(VecConstTable base, List<VecConst> extra) =>
      VecConstTable._([...base.entries, ...extra], base.nativeWidth,
          base: base);

  /// The constructor of a class that models a struct derived from
  /// [base] (its fields followed by [extra]); the struct is aligned to at
  /// least [minStructAlignment] bytes (`BL_ALIGN_TYPE(T, 64)` upstream).
  VecConstTable.derived(VecConstTable base, List<VecConst> extra,
      {int minStructAlignment = 16})
      : this._([...base.entries, ...extra], base.nativeWidth,
            base: base, minStructAlignment: minStructAlignment);

  /// Whether [c] is a constant of this table.
  bool contains(VecConst c) => _offsets.containsKey(c);

  /// The offset of [c] from the start of the table.
  int offsetOf(VecConst c) {
    final offset = _offsets[c];
    if (offset == null) {
      throw ArgumentError('${c.name} is not a constant of the VecConstTable');
    }
    return offset;
  }

  /// The table contents.
  Uint8List image() {
    final out = Uint8List(size);
    for (final c in entries) {
      final o = _offsets[c]!;
      out.setRange(o, o + c.sizeIn(nativeWidth), c.bytesIn(nativeWidth));
    }
    return out;
  }

  /// The address of the table in native memory (64-byte aligned). The table
  /// is allocated and filled on first use and never freed, like upstream's
  /// static `vec_const_table`.
  int get address {
    final override = addressOverride;
    if (override != null) return override;
    if (_address == 0) {
      final mem = calloc.allocate<Uint8>(size + 64);
      final aligned = (mem.address + 63) & ~63;
      Pointer<Uint8>.fromAddress(aligned).asTypedList(size).setAll(0, image());
      _address = aligned;
    }
    return _address;
  }
}

/// `VecConstTableRef`: the constant table a UniCompiler uses.
class VecConstTableRef {
  final VecConstTable table;

  /// The size of the table in bytes (`sizeof(T)` upstream).
  final int size;

  VecConstTableRef(this.table) : size = table.size;
}
