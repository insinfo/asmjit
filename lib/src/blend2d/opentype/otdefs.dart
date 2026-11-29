// Port of blend2d/opentype/otdefs_p.h.
//
// Dart representation of OpenType data: upstream maps packed big-endian
// structs over the font data (`Table<T>`, `UInt16`, `Offset32`, ...). The
// port keeps the font data as one `Uint8List` and expresses pointers as
// byte offsets into it: a [RawTable] is `(data, offset, size)` (upstream's
// `const uint8_t* data` + `uint32_t size`), and fields are read with the
// big-endian helpers below at `table.offset + field_offset`. Field offsets
// of upstream's structs are spelled out where the struct is used.

import 'dart:typed_data';

final Uint8List _emptyData = Uint8List(0);

/// `GlyphRange`.
final class GlyphRange {
  int glyphMin;
  int glyphMax;

  GlyphRange([this.glyphMin = 0, this.glyphMax = 0]);

  bool contains(int glyphId) => glyphId >= glyphMin && glyphId <= glyphMax;
}

/// `OffsetRange`.
final class OffsetRange {
  int start;
  int end;

  OffsetRange([this.start = 0, this.end = 0]);

  bool contains(int offset) => offset >= start && offset < end;
}

/// `DataRange`.
final class DataRange {
  int offset;
  int size;

  DataRange([this.offset = 0, this.size = 0]);

  void reset([int offset = 0, int size = 0]) {
    this.offset = offset;
    this.size = size;
  }

  void assign(DataRange other) {
    offset = other.offset;
    size = other.size;
  }
}

/// `RawTable` / `Table<T>` - a read only view of a font table or a part of
/// it: bytes `data[offset, offset + size)`.
final class RawTable {
  /// The underlying font data (upstream's pointer base).
  Uint8List data;

  /// Offset of the first byte of the table in [data].
  int offset;

  /// Size of the table in bytes.
  int size;

  RawTable([Uint8List? data, this.offset = 0, this.size = 0])
      : data = data ?? _emptyData;

  RawTable.copy(RawTable other)
      : data = other.data,
        offset = other.offset,
        size = other.size;

  /// `operator bool()`.
  bool get isNotEmpty => size != 0;

  bool get isEmpty => size == 0;

  void reset([Uint8List? data, int offset = 0, int size = 0]) {
    this.data = data ?? _emptyData;
    this.offset = offset;
    this.size = size;
  }

  void assign(RawTable other) {
    data = other.data;
    offset = other.offset;
    size = other.size;
  }

  /// `fits(n_bytes)`.
  bool fits(int nBytes) => nBytes <= size;

  /// `readU8(offset)`.
  @pragma('vm:prefer-inline')
  int readU8(int off) {
    assert(off < size);
    return data[offset + off];
  }

  /// `readU16(offset)` (big endian).
  @pragma('vm:prefer-inline')
  int readU16(int off) {
    assert(off + 2 <= size);
    final int p = offset + off;
    return (data[p] << 8) | data[p + 1];
  }

  /// Reads an `Int16` field.
  @pragma('vm:prefer-inline')
  int readI16(int off) => readU16(off).toSigned(16);

  /// Reads a `UInt24` field.
  @pragma('vm:prefer-inline')
  int readU24(int off) {
    final int p = offset + off;
    return (data[p] << 16) | (data[p + 1] << 8) | data[p + 2];
  }

  /// Reads a `UInt32` field.
  @pragma('vm:prefer-inline')
  int readU32(int off) {
    final int p = offset + off;
    return (data[p] << 24) |
        (data[p + 1] << 16) |
        (data[p + 2] << 8) |
        data[p + 3];
  }

  /// Reads an `Int32` field.
  @pragma('vm:prefer-inline')
  int readI32(int off) => readU32(off).toSigned(32);

  /// `sub_table(offset)` (clamped).
  RawTable subTable(int off) {
    if (off > size) off = size;
    return RawTable(data, offset + off, size - off);
  }

  /// `sub_table_unchecked(offset)`.
  RawTable subTableUnchecked(int off) {
    assert(off <= size);
    return RawTable(data, offset + off, size - off);
  }

  @override
  String toString() => 'RawTable(offset=$offset, size=$size)';
}

/// `bl_font_table_fits_n()`.
bool blFontTableFitsN(RawTable table, int requiredSize, [int offset = 0]) =>
    (table.size - offset) >= requiredSize;

// Big-endian readers over raw data (`UInt16::value()` etc.).

@pragma('vm:prefer-inline')
int rdU8(Uint8List d, int p) => d[p];

@pragma('vm:prefer-inline')
int rdI8(Uint8List d, int p) => d[p].toSigned(8);

@pragma('vm:prefer-inline')
int rdU16(Uint8List d, int p) => (d[p] << 8) | d[p + 1];

@pragma('vm:prefer-inline')
int rdI16(Uint8List d, int p) => ((d[p] << 8) | d[p + 1]).toSigned(16);

@pragma('vm:prefer-inline')
int rdU24(Uint8List d, int p) => (d[p] << 16) | (d[p + 1] << 8) | d[p + 2];

@pragma('vm:prefer-inline')
int rdU32(Uint8List d, int p) =>
    (d[p] << 24) | (d[p + 1] << 16) | (d[p + 2] << 8) | d[p + 3];

@pragma('vm:prefer-inline')
int rdI32(Uint8List d, int p) => rdU32(d, p).toSigned(32);

/// `TagRef16` size (`UInt32 tag` + `Offset16 offset`).
const int kTagRef16Size = 6;
