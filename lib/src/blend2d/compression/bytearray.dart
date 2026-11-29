/// A private stand-in for `BLArray<uint8_t>` (blend2d/core/array.h), used by
/// the DEFLATE decoder and encoder until the port of `BLArray` from core/
/// lands; it should then be replaced by it.
///
/// Only the parts the compression code relies on are modeled, with the same
/// capacity semantics as upstream: an empty array starts in the small (SSO)
/// storage of `kSSOCapacity` (12) bytes and `reserve(n)` allocates exactly
/// `n` bytes, because the DEFLATE decoder chooses its code paths from the
/// capacity of the destination.
library;

import 'dart:typed_data';

import '../core/result.dart';

/// `BLModifyOp` (blend2d/core/api.h) - private copy, see the library
/// documentation.
abstract final class BLModifyOp {
  /// Assign operation, which reserves space only to fit the requested input.
  static const int kAssignFit = 0;

  /// Assign operation, which takes into consideration successive appends.
  static const int kAssignGrow = 1;

  /// Append operation, which reserves space only to fit the current and
  /// appended content.
  static const int kAppendFit = 2;

  /// Append operation, which takes into consideration successive appends.
  static const int kAppendGrow = 3;
}

/// Growable array of bytes (`BLArray<uint8_t>`).
final class ByteArray {
  /// `BLArray<uint8_t>::kSSOCapacity` (`BLObjectDetail::kStaticDataSize`).
  static const int kSSOCapacity = 12;

  /// The storage; its length is the capacity.
  Uint8List data;

  /// Number of used bytes (`size()`).
  int size = 0;

  ByteArray() : data = Uint8List(kSSOCapacity);

  /// Creates an array that holds a copy of [bytes].
  ByteArray.fromBytes(List<int> bytes)
      : data = Uint8List(
            bytes.length < kSSOCapacity ? kSSOCapacity : bytes.length) {
    data.setRange(0, bytes.length, bytes);
    size = bytes.length;
  }

  /// `capacity()`.
  int get capacity => data.length;

  /// `empty()`.
  bool get isEmpty => size == 0;

  /// The used bytes as a view (`view()`).
  Uint8List view() => Uint8List.sublistView(data, 0, size);

  /// A copy of the used bytes.
  Uint8List toBytes() => Uint8List.fromList(view());

  /// `clear()`: sets the size to zero, keeps the storage.
  BLResult clear() {
    size = 0;
    return BLResultCode.kSuccess;
  }

  /// `reset()`: releases the storage (back to the SSO capacity).
  BLResult reset() {
    data = Uint8List(kSSOCapacity);
    size = 0;
    return BLResultCode.kSuccess;
  }

  /// `reserve(n)` (`bl_array_reserve`): makes the capacity at least [n];
  /// a dynamic reallocation allocates exactly `max(n, size)` bytes.
  BLResult reserve(int n) {
    if (n <= data.length) return BLResultCode.kSuccess;
    if (n < size) n = size;
    final newData = Uint8List(n <= kSSOCapacity ? kSSOCapacity : n);
    newData.setRange(0, size, data);
    data = newData;
    return BLResultCode.kSuccess;
  }

  /// `ArrayInternal::set_size()`.
  void setSize(int n) {
    size = n;
  }

  /// `truncate(n)`.
  BLResult truncate(int n) {
    if (n < size) size = n;
    return BLResultCode.kSuccess;
  }

  /// `modify_op(BL_MODIFY_OP_APPEND_GROW, n, &data)`: appends [n] bytes
  /// (growing the capacity to a power of 2 like `bl_object_expand_impl_size`
  /// does below its grow limit) and returns the offset of the first appended
  /// byte. The content of the appended bytes is unspecified.
  int appendGrow(int n) {
    final offset = size;
    final sizeAfter = size + n;
    if (sizeAfter > data.length) {
      var cap = sizeAfter;
      if (cap > kSSOCapacity) {
        var p = 64;
        while (p < cap) {
          p <<= 1;
        }
        cap = p;
      }
      final newData = Uint8List(cap);
      newData.setRange(0, size, data);
      data = newData;
    }
    size = sizeAfter;
    return offset;
  }

  /// `append(b)`.
  void append(int b) {
    final i = appendGrow(1);
    data[i] = b;
  }

  /// `append_data(bytes)`.
  void appendData(List<int> bytes, [int start = 0, int? end]) {
    end ??= bytes.length;
    final i = appendGrow(end - start);
    data.setRange(i, i + end - start, bytes, start);
  }

  /// `operator[]`.
  int operator [](int index) {
    if (index < 0 || index >= size) {
      throw RangeError.index(index, this, 'index', null, size);
    }
    return data[index];
  }
}
