/// The `BLArray<uint8_t>` (blend2d/core/array.h) interface used by the
/// DEFLATE decoder and encoder, as a thin adapter over the port of
/// `BLArray` ([BLArray.uint8]): capacities, SSO (12 bytes), `reserve()` and
/// the growth of `modify_op(BL_MODIFY_OP_APPEND_GROW)` are upstream's.
///
/// [data] is the current item storage: it changes whenever the array
/// reallocates (after [reserve], [appendGrow]...), so callers fetch it again
/// after such calls (upstream re-reads the data pointer the same way). Only
/// the first [capacity] bytes of it belong to the array.
library;

import 'dart:typed_data';

import '../core/api.dart';
import '../core/array.dart';
import '../core/result.dart';

export '../core/api.dart' show BLModifyOp;

/// Growable array of bytes (`BLArray<uint8_t>`).
final class ByteArray {
  /// `BLArray<uint8_t>::kSSOCapacity` (`BLObjectDetail::kStaticDataSize`).
  static const int kSSOCapacity = 12;

  /// The array.
  final BLArray<int> array = BLArray.uint8();

  final BLArrayDataOut _out = BLArrayDataOut();

  ByteArray();

  /// Creates an array that holds a copy of [bytes] (`assign_data()`).
  ByteArray.fromBytes(List<int> bytes) {
    appendData(bytes);
  }

  /// The item storage (see the library documentation).
  Uint8List get data => ArrayInternal.getBytes(array);

  /// `size()`.
  int get size => ArrayInternal.getSize(array);

  /// `capacity()`.
  int get capacity => ArrayInternal.getCapacity(array);

  /// `empty()`.
  bool get isEmpty => size == 0;

  /// The used bytes as a view (`view()`).
  Uint8List view() => Uint8List.sublistView(data, 0, size);

  /// A copy of the used bytes.
  Uint8List toBytes() => Uint8List.fromList(view());

  /// `clear()`.
  BLResult clear() => blArrayClear(array);

  /// `reset()`.
  BLResult reset() => blArrayReset(array);

  /// `reserve(n)` (`bl_array_reserve`).
  BLResult reserve(int n) => blArrayReserve(array, n);

  /// `ArrayInternal::set_size()`.
  void setSize(int n) => ArrayInternal.setSize(array, n);

  /// `truncate(n)`.
  BLResult truncate(int n) {
    final int s = size;
    return blArrayResize(array, n < s ? n : s, null);
  }

  /// `modify_op(BL_MODIFY_OP_APPEND_GROW, n, &data)`: appends [n] bytes and
  /// returns the offset of the first appended byte in [data]. Throws if the
  /// allocation fails (upstream returns the error to the caller).
  int appendGrow(int n) {
    final BLResult r = blArrayModifyOp(array, BLModifyOp.kAppendGrow, n, _out);
    if (r != BLResultCode.kSuccess) {
      throw StateError('BLArray::modify_op() failed: $r');
    }
    return _out.index;
  }

  /// `append(b)`.
  void append(int b) {
    final int i = appendGrow(1);
    data[i] = b;
  }

  /// `append_data(bytes)`.
  void appendData(List<int> bytes, [int start = 0, int? end]) {
    end ??= bytes.length;
    final int i = appendGrow(end - start);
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
