// Helpers of the native band-phase tests: the cases of
// test/data/blend2d_raster_lines.txt run with the generated rasterizer
// kernels (lib/src/blend2d/raster/native/rasterkernels.dart) on native
// buffers, formatted like raster_data.dart's `runLinesCase()`.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart' show Environment;
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart' show FillData;
import 'package:asmjit/src/blend2d/raster/native/nativefill.dart';
import 'package:asmjit/src/blend2d/raster/native/rasteremitter.dart';
import 'package:asmjit/src/blend2d/raster/workdata.dart';
import 'package:asmjit/src/blend2d/support/nativememory.dart';
import 'package:asmjit/src/blend2d/raster/native/rasterkernels.dart';
import 'package:ffi/ffi.dart' as ffi;

import 'geometry_data.dart';
import 'raster_data.dart';

/// Whether the native bit words are MSB first (`BitOrder::kPrivate`).
final bool nativeBitsMsb = !Environment.host().arch.isX86Family;

/// Reverses the bits of a 64-bit word.
int reverseBits64(int x) {
  if (x == 0) return 0;
  x = ((x >>> 1) & 0x5555555555555555) | ((x & 0x5555555555555555) << 1);
  x = ((x >>> 2) & 0x3333333333333333) | ((x & 0x3333333333333333) << 2);
  x = ((x >>> 4) & 0x0F0F0F0F0F0F0F0F) | ((x & 0x0F0F0F0F0F0F0F0F) << 4);
  x = ((x >>> 8) & 0x00FF00FF00FF00FF) | ((x & 0x00FF00FF00FF00FF) << 8);
  x = ((x >>> 16) & 0x0000FFFF0000FFFF) | ((x & 0x0000FFFF0000FFFF) << 16);
  return (x >>> 32) | (x << 32);
}

/// Native bit words ([count] words at [address]) as LSB-first words.
Uint64List lsbBitWords(int address, int count) {
  final ByteData bd = ByteData.sublistView(
      Pointer<Uint8>.fromAddress(address).asTypedList(count * 8));
  final Uint64List out = Uint64List(count);
  for (int i = 0; i < count; i++) {
    final int w = bd.getUint64(i * 8, Endian.host);
    out[i] = nativeBitsMsb ? reverseBits64(w) : w;
  }
  return out;
}

/// A native `AnalyticRasterizer` ([NativeRasterLayout]).
final class NativeRas {
  NativeRas() : ptr = ffi.calloc<Uint8>(NativeRasterLayout.kRasterizerSize);

  final Pointer<Uint8> ptr;

  late final ByteData _bd =
      ByteData.sublistView(ptr.asTypedList(NativeRasterLayout.kRasterizerSize));

  int field(String name) => _bd.getInt32(
      NativeRasterLayout.kStateMembers.indexOf(name) * 4, Endian.host);

  int i32(int offset) => _bd.getInt32(offset, Endian.host);
  int u32(int offset) => _bd.getUint32(offset, Endian.host);
  void setI32(int offset, int v) => _bd.setInt32(offset, v, Endian.host);
  void setU32(int offset, int v) =>
      _bd.setUint32(offset, v & 0xFFFFFFFF, Endian.host);
  void setU64(int offset, int v) => _bd.setUint64(offset, v, Endian.host);

  /// `init(bit_ptr_top, bit_stride, cell_ptr_top, cell_stride, band_offset,
  /// band_height)`.
  void init(int bitPtrTop, int bitStride, int cellPtrTop, int cellStride,
      int bandOffset, int bandHeight) {
    for (final String f in const <String>[
      'xErr', 'yErr', 'xDlt', 'yDlt', 'xRem', 'yRem', 'xLift', 'yLift', //
      'flags'
    ]) {
      setI32(NativeRasterLayout.kStateMembers.indexOf(f) * 4, 0);
    }
    setU64(NativeRasterLayout.kBitPtrTop, bitPtrTop);
    setU64(NativeRasterLayout.kBitStride, bitStride);
    setU64(NativeRasterLayout.kCellPtrTop, cellPtrTop);
    setU64(NativeRasterLayout.kCellStride, cellStride);
    setU32(NativeRasterLayout.kSignMask, 0);
    setU32(NativeRasterLayout.kBandHeight, bandHeight);
    setU32(NativeRasterLayout.kBandOffset, bandOffset);
    setU32(NativeRasterLayout.kBandEnd, bandOffset + bandHeight - 1);
    resetBounds();
  }

  void resetBounds() {
    setU32(NativeRasterLayout.kCellMinX, 0xFFFFFFFF);
    setU32(NativeRasterLayout.kCellMaxX, 0);
  }

  int get bandOffset => u32(NativeRasterLayout.kBandOffset);
  set bandOffset(int v) => setU32(NativeRasterLayout.kBandOffset, v);
  set bandEnd(int v) => setU32(NativeRasterLayout.kBandEnd, v);
  set signMask(int v) => setU32(NativeRasterLayout.kSignMask, v);

  void free() => ffi.calloc.free(ptr);
}

/// `runLinesCase()` of raster_data.dart with the native kernels.
String runNativeLinesCase(NativeRasterKernels k, String input) {
  final Tokens t = Tokens(input);
  t.expect('L');
  t.n(); // id
  final int w = t.n();
  final int h = t.n();
  final int bh = t.n();
  final int options = t.n();
  final int sign = t.n();
  final int x0 = t.n(), y0 = t.n(), x1 = t.n(), y1 = t.n();

  const int kOptBO = 0x0008;
  const int kOptBM = 0x0004;
  const int kOptEasy = 0x0010;

  final bool easy = (options & kOptEasy) != 0;
  final int requiredWidth = (w + 1 + 4 + 3) & ~3;
  final int bitStride = easy ? 8 : ((requiredWidth ~/ 4 + 63) >> 6) * 8;
  final int cellStride = requiredWidth * 4;
  final int rows = h + 1;

  final int bitBytes = rows * bitStride;
  final int cellBytes = rows * cellStride;
  final Pointer<Uint8> bits = ffi.calloc<Uint8>(bitBytes + 64);
  final Pointer<Uint8> cells = ffi.calloc<Uint8>(cellBytes + 64);
  final NativeRas ras = NativeRas();
  try {
    final bool banding = (options & kOptBM) != 0;
    int bandY0 = y0 >> 8;
    if (!banding) bandY0 = (options & kOptBO) != 0 ? bandY0 : 0;
    ras.init(bits.address, bitStride, cells.address, cellStride, bandY0,
        banding ? bh : rows);
    ras.signMask = -sign;
    if (banding) {
      final int e = (y1 - 1) >> 8;
      ras.bandEnd = bandY0 + bh - 1 < e ? bandY0 + bh - 1 : e;
    }

    final StringBuffer out = StringBuffer();
    final bool prepared = k.prepare(ras.ptr.cast(), x0, y0, x1, y1) != 0;
    out.write(prepared ? '1' : '0');
    if (prepared) {
      final Fnv64 hs = Fnv64();
      int bands = 0;
      final Uint32List cellView =
          cells.cast<Uint32>().asTypedList(cellBytes ~/ 4);
      for (;;) {
        final bool done = k.rasterize(ras.ptr.cast(), options) != 0;
        bands++;
        int row0 = 0;
        int nrows = rows;
        if (banding) {
          row0 = (options & kOptBO) != 0 ? 0 : ras.bandOffset;
          nrows = bh < rows - row0 ? bh : rows - row0;
        }
        final int bitRow = row0 * (bitStride >> 3);
        final int cellRow = row0 * (cellStride >> 2);
        hs.mix(done ? 1 : 0);
        for (final String f in NativeRasterLayout.kStateMembers) {
          hs.mix(ras.field(f));
        }
        hs.mix(ras.u32(NativeRasterLayout.kCellMinX));
        hs.mix(ras.u32(NativeRasterLayout.kCellMaxX));
        final Uint64List lsb = lsbBitWords(bits.address, bitBytes ~/ 8);
        hs.mix(hashCellsAndBits(
            lsb, bitRow, bitStride, cellView, cellRow, cellStride, nrows));
        bits
            .asTypedList(bitBytes)
            .fillRange(bitRow * 8, (bitRow + nrows * (bitStride >> 3)) * 8, 0);
        cellView.fillRange(cellRow, cellRow + nrows * (cellStride >> 2), 0);
        if (done || !banding) break;

        final int bandY1 = ras.bandOffset + bh;
        ras.bandOffset = bandY1;
        final int e = (y1 - 1) >> 8;
        ras.bandEnd = bandY1 + bh - 1 < e ? bandY1 + bh - 1 : e;
        ras.resetBounds();
      }
      out.write(' $bands ${hex64(hs.h)}');
    }
    return out.toString();
  } finally {
    ras.free();
    ffi.calloc.free(bits);
    ffi.calloc.free(cells);
  }
}

typedef _FillCallbackN = Void Function(
    Pointer<Void>, Pointer<Void>, Pointer<Void>);

/// Reverses the bit words `[from, to)` of [words] in place.
void reverseBitWordsInPlace(Uint64List words, int from, int to) {
  for (int i = from; i < to; i++) {
    final int w = words[i];
    if (w != 0) words[i] = reverseBits64(w);
  }
}

/// A [FillAnalyticImpl] running the generated `fill_analytic()` of
/// lib/src/blend2d/raster/native/ (the per-band `fill_func` is a Dart
/// callback that sees the cells and bits in LSB order, like the Dart
/// rasterizer produces them).
void nativeFillAnalytic(
    WorkData wd, int fillRule, void Function(FillData fd) fillFunc) {
  final NativeAnalyticFill nf = NativeAnalyticFill.instance!;
  final int w = wd.dstSize.w;
  final int requiredWidth = (w + 1 + 4 + 3) & ~3;
  final int bitStride = ((requiredWidth ~/ 4 + 63) >> 6) * 8;
  final int cellStride = requiredWidth * 4;
  final int bh = wd.bandHeight;
  final int bandWords = bh * (bitStride >> 3);
  final Uint64List bits = wd.zeroBits;
  final Uint32List cells = wd.zeroCells;

  final FillData fd = FillData()
    ..initAnalytic(255, fillRule, bits, 0, bitStride, cells, 0, cellStride);
  final Pointer<Uint8> nativeFill = ffi.calloc<Uint8>(64);
  final ByteData nfd = ByteData.sublistView(nativeFill.asTypedList(64));

  void callback(Pointer<Void> ctx, Pointer<Void> fill, Pointer<Void> fetch) {
    fd.box.x0 = nfd.getInt32(0, Endian.host);
    fd.box.y0 = nfd.getInt32(4, Endian.host);
    fd.box.x1 = nfd.getInt32(8, Endian.host);
    fd.box.y1 = nfd.getInt32(12, Endian.host);
    if (nativeBitsMsb) reverseBitWordsInPlace(bits, 0, bandWords);
    fillFunc(fd);
    if (nativeBitsMsb) reverseBitWordsInPlace(bits, 0, bandWords);
  }

  final NativeCallable<_FillCallbackN> cb =
      NativeCallable<_FillCallbackN>.isolateLocal(callback);
  try {
    if (nativeBitsMsb) reverseBitWordsInPlace(bits, 0, bits.length);
    final int r = nf.run(
        zone: wd.workZone,
        storage: wd.edgeStorage,
        fillFunc: cb.nativeFunction.address,
        ctxData: 0,
        fillData: nativeFill.address,
        fetchData: 0,
        bits: NativeMemory.addressOf(bits),
        bitStride: bitStride,
        cells: NativeMemory.addressOf(cells),
        cellStride: cellStride,
        dstWidth: w,
        callsDart: true);
    if (nativeBitsMsb) reverseBitWordsInPlace(bits, 0, bits.length);
    if (r != 0) throw StateError('native fill_analytic failed: $r');
    wd.workZone.clear();
    wd.releaseActiveEdges();
  } finally {
    cb.close();
    ffi.calloc.free(nativeFill);
  }
}
