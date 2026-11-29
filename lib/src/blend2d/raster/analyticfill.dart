// The synchronous analytic fill of the raster engine:
//
//   - [WorkData]: the subset of blend2d/raster/workdata_p.h / workdata.cpp
//     used by edge building and analytic filling (work arena, zero buffer,
//     edge storage and edge builder), and
//   - [fillAnalytic]: `CommandProcSync::fill_analytic()` of
//     blend2d/raster/rendercommandprocsync_p.h, which rasterizes the edges
//     of an [EdgeStorage] band by band with [AnalyticRasterizer] and calls
//     the pipeline's fill function for each band, and
//   - [AnalyticMaskFill]: the coverage part of the reference pipeline's
//     `FillAnalytic_Base<CompOp>::fill_func()`
//     (blend2d/pipeline/reference/fillgeneric_p.h) - scans the bit-buffer,
//     accumulates cells, converts them to a mask with `calc_mask()` (fill
//     rule and global alpha) and clears the cells and bits it consumed. The
//     compositor writes the mask to an A8 buffer (a `CompOp` that stores
//     `msk`), which is what the tests compare with upstream.
//
// NOTE: [AnalyticMaskFill] belongs to blend2d/pipeline/ - it lives here
// until the reference pipeline is ported.
import 'dart:typed_data';

import '../core/geometry.dart';
import '../core/result.dart';
import '../support/bitops.dart';
import '../support/intops.dart';
import 'analyticrasterizer.dart';
import 'edgebuilder.dart';
import 'edgestorage.dart';

/// `FillRuleMask` (blend2d/pipeline/pipedefs_p.h).
abstract final class FillRuleMask {
  static const int kNonZeroMask = 0xFFFFFFFF;
  static const int kEvenOddMask = 0x000001FF;
}

/// `FillData::Analytic` (blend2d/pipeline/pipedefs_p.h).
final class FillDataAnalytic {
  /// Fill boundary.
  final BLBoxI box = BLBoxI();

  /// Alpha value (range depends on format).
  int alpha = 0;

  /// All ones if NonZero or 0x01FF if EvenOdd.
  int fillRuleMask = 0;

  /// Shadow bit-buffer (marks a group of cells which are non-zero).
  Uint64List bits = Uint64List(0);

  /// `bit_top_ptr` (index into [bits]).
  int bitTopPtr = 0;

  /// Bit-buffer stride (in bytes).
  int bitStride = 0;

  /// Cell buffer.
  Uint32List cells = Uint32List(0);

  /// `cell_top_ptr` (index into [cells]).
  int cellTopPtr = 0;

  /// Cell stride (in bytes).
  int cellStride = 0;

  /// `init_analytic(alpha, fill_rule, bit_top_ptr, bit_stride, cell_top_ptr,
  /// cell_stride)`.
  bool initAnalytic(int alpha, int fillRule, Uint64List bits, int bitTopPtr,
      int bitStride, Uint32List cells, int cellTopPtr, int cellStride) {
    this.alpha = alpha;
    fillRuleMask = fillRule == BLFillRule.kNonZero
        ? FillRuleMask.kNonZeroMask
        : FillRuleMask.kEvenOddMask;
    this.bits = bits;
    this.bitTopPtr = bitTopPtr;
    this.bitStride = bitStride;
    this.cells = cells;
    this.cellTopPtr = cellTopPtr;
    this.cellStride = cellStride;
    return true;
  }
}

/// Pipeline fill function (`Pipeline::FillFunc` of an analytic fill).
typedef AnalyticFillFunc = void Function(FillDataAnalytic fillData);

/// Work data (the subset of `bl::RasterEngine::WorkData` used by edge
/// building and the synchronous analytic fill).
final class WorkData {
  /// `sizeof(EdgeList<int>)` (two pointers of a 64-bit build).
  static const int kEdgeListSize = 16;

  /// Size of the destination (`ctx_data.dst.size`).
  final BLSizeI dstSize = BLSizeI();

  /// Band height.
  int _bandHeight = 0;

  /// Arena memory used by the worker context (`work_zone(65536, 8)`).
  final EdgeArena workZone;

  /// The last state of the zone to be reverted to in case of failure.
  int workState = 0;

  /// Zero memory filled by rasterizers and zeroed back by pipelines: the
  /// bit-buffer and the cell buffer (upstream keeps both in one buffer).
  Uint64List zeroBits = Uint64List(0);
  Uint32List zeroCells = Uint32List(0);

  /// Edge storage.
  final EdgeStorage edgeStorage = EdgeStorage();

  /// Edge builder.
  late final EdgeBuilder edgeBuilder = EdgeBuilder(workZone, edgeStorage);

  // Pool of `AnalyticActiveEdge<int>` objects (upstream allocates them from
  // `work_zone`; their arena allocation is still performed, see
  // [fillAnalytic], as it affects where the next edges are allocated).
  final List<AnalyticActiveEdge> _activeEdges = <AnalyticActiveEdge>[];
  int _activeEdgeCount = 0;

  /// `WorkData(ctx_impl, synchronization, worker_id)`.
  ///
  /// [workZoneBlockSize] is the block size of the work arena (65536
  /// upstream; tests use smaller blocks to exercise edge vector splitting).
  WorkData([int workZoneBlockSize = 65536])
      : workZone = EdgeArena(workZoneBlockSize, 8);

  /// `band_height()`.
  int get bandHeight => _bandHeight;

  /// `band_count()`.
  int get bandCount => edgeStorage.bandCount;

  /// `init_context_data(dst_data, pixel_origin)` (the size only).
  void initContextData(int w, int h) {
    dstSize.reset(w, h);
  }

  /// `init_band_data(band_height, band_count, command_quantization_shift)`.
  BLResult initBandData(int bandHeight, int bandCount) {
    // Can only happen if the storage was already allocated.
    if (bandCount <= edgeStorage.bandCapacity) {
      _bandHeight = bandHeight;
      edgeStorage.initData(edgeStorage.bandEdges, bandCount,
          edgeStorage.bandCapacity, bandHeight);
    } else {
      final edges = Int32List(bandCount * 2);
      final old = edgeStorage.bandCapacity;
      if (old != 0) edges.setRange(0, old * 2, edgeStorage.bandEdges);
      _bandHeight = bandHeight;
      edgeStorage.initData(edges, bandCount, bandCount, bandHeight);
    }
    return BLResultCode.kSuccess;
  }

  /// Ensures the zero buffer can hold the bit and cell buffers of
  /// [fillAnalytic] for the current destination width and band height.
  void ensureZeroBuffer() {
    final w = dstSize.w;
    final requiredWidth =
        _alignUp(w + 1 + kBLPipePixelsPerOneBit, kBLPipePixelsPerOneBit);
    final bitStrideW = (requiredWidth ~/ kBLPipePixelsPerOneBit + 63) >> 6;
    final bitsSize = _bandHeight * bitStrideW;
    final cellsSize = _bandHeight * requiredWidth;
    if (zeroBits.length < bitsSize) zeroBits = Uint64List(bitsSize);
    if (zeroCells.length < cellsSize) zeroCells = Uint32List(cellsSize);
  }

  /// `start_over()`.
  void startOver() {
    workZone.clear();
    workState = 0;
    edgeStorage.clear();
  }

  /// `save_state()`.
  void saveState() {
    workState = workZone.saveState();
  }

  /// `restore_state()`.
  void restoreState() {
    workZone.restoreState(workState);
  }

  /// `revert_edge_builder()`.
  void revertEdgeBuilder() {
    edgeBuilder.mergeBoundingBox();
    edgeStorage.clear();
    workZone.restoreState(workState);
  }

  /// `work_zone->alloc(sizeof(AnalyticActiveEdge<int>))`.
  AnalyticActiveEdge _allocActiveEdge() {
    workZone.alloc(kAnalyticActiveEdgeSize);
    if (_activeEdgeCount == _activeEdges.length) {
      _activeEdges.add(AnalyticActiveEdge());
    }
    return _activeEdges[_activeEdgeCount++];
  }
}

/// `sizeof(AnalyticActiveEdge<int>)` of a 64-bit build.
const int kAnalyticActiveEdgeSize = 112;

int _alignUp(int x, int alignment) => (x + alignment - 1) & ~(alignment - 1);

/// `CommandProcSync::fill_analytic(work_data, dispatch_data, alpha,
/// edge_storage, fill_rule, fetch_data)`.
BLResult fillAnalytic(WorkData workData, AnalyticFillFunc fillFunc, int alpha,
    EdgeStorage edgeStorage, int fillRule) {
  // Rasterizer options to use - do not change unless you are improving the
  // existing rasterizers.
  const kRasterizerOptions = AnalyticRasterizer.kOptionBandOffset |
      AnalyticRasterizer.kOptionRecordMinXMaxX;
  const kBandingOptions =
      kRasterizerOptions | AnalyticRasterizer.kOptionBandingMode;

  // Should have been verified by the caller.
  assert(edgeStorage.boundingBox.y0 < edgeStorage.boundingBox.y1);

  final bandHeight = edgeStorage.bandHeight;
  final bandHeightMask = bandHeight - 1;

  final yStart = edgeStorage.boundingBox.y0 >>> A8Info.kShift;
  final yEnd = (edgeStorage.boundingBox.y1 + A8Info.kMask) >>> A8Info.kShift;

  final requiredWidth = _alignUp(
      workData.dstSize.w + 1 + kBLPipePixelsPerOneBit, kBLPipePixelsPerOneBit);

  final bitStride = ((requiredWidth ~/ kBLPipePixelsPerOneBit + 63) >> 6) * 8;
  final cellStride = requiredWidth * 4;

  workData.ensureZeroBuffer();
  final cellStorage = AnalyticCellStorage();
  cellStorage.init(
      workData.zeroBits, 0, bitStride, workData.zeroCells, 0, cellStride);

  AnalyticActiveEdge? active;
  AnalyticActiveEdge? pooled;

  final mem = workData.workZone.mem;
  final bandEdges = edgeStorage.bandEdges;
  var bandId = edgeStorage.bandStartFromBBox();
  final bandEnd = edgeStorage.bandEndFromBBox();

  final dstWidth = workData.dstSize.w;

  final fillData = FillDataAnalytic();
  fillData.initAnalytic(
      alpha,
      fillRule,
      cellStorage.bits,
      cellStorage.bitPtrTop,
      cellStorage.bitStride,
      cellStorage.cells,
      cellStorage.cellPtrTop,
      cellStorage.cellStride);

  final ras = AnalyticRasterizer();
  ras.init(
      cellStorage.bits,
      cellStorage.bitPtrTop,
      cellStorage.bitStride,
      cellStorage.cells,
      cellStorage.cellPtrTop,
      cellStorage.cellStride,
      bandId * bandHeight,
      bandHeight);
  ras.bandOffset = yStart;

  // `goto` targets into the active edge loop.
  const kEntryLoop = 0;
  const kEntryRasterize = 1;
  const kEntrySaveState = 2;

  do {
    var edges = bandEdges[bandId * 2];
    bandEdges[bandId * 2] = 0;
    bandEdges[bandId * 2 + 1] = 0;

    // `AnalyticActiveEdge<int>** pPrev = &active` - `prev == null` stands
    // for `&active`, otherwise for `&prev->next`.
    AnalyticActiveEdge? prev;
    var current = active;

    ras.resetBounds();
    final e = (bandId + 1) * bandHeight;
    ras.bandEnd = (e < yEnd ? e : yEnd) - 1;

    var entry = kEntryLoop;
    for (;;) {
      while (current != null) {
        if (entry == kEntryLoop) {
          ras.restore(current.state);
          ras.setSignMaskFromBit(current.signBit);
        }

        var saveState = entry == kEntrySaveState;
        entry = kEntryLoop;

        if (!saveState) {
          // Rasterize:
          for (;;) {
            if (ras.rasterize(kBandingOptions)) {
              // The edge is fully rasterized.
              var pts = current!.cur;
              var again = false;
              while (pts != current.end) {
                pts += 2;
                if (!ras.prepareAt(mem, pts)) continue;

                current.cur = pts;
                if (ras.ey0 <= ras.bandEnd) {
                  again = true; // goto Rasterize;
                } else {
                  saveState = true; // goto SaveState;
                }
                break;
              }
              if (again) continue;
              if (saveState) break;

              final old = current;
              current = current.next;

              old.next = pooled;
              pooled = old;
              break;
            }

            saveState = true;
            break;
          }
        }

        if (saveState) {
          // SaveState:
          // The edge is not fully rasterized and crosses the band.
          ras.save(current!.state);

          if (prev == null) {
            active = current;
          } else {
            prev.next = current;
          }
          prev = current;
          current = current.next;
        }
      }

      if (edges == 0) break;

      pooled ??= workData._allocActiveEdge()..next = null;

      var jumped = false;
      edgesLoop:
      do {
        var pts = edges + EdgeVector.kPts + 2;
        final end = edges + EdgeVector.kPts + EdgeVector.count(mem, edges) * 2;

        final signBit = EdgeVector.signBit(mem, edges);
        ras.setSignMaskFromBit(signBit);

        edges = EdgeVector.next(mem, edges);
        do {
          pts += 2;
          if (!ras.prepareAt(mem, pts)) continue;

          if (ras.ey1 <= ras.bandEnd) {
            ras.rasterize(kRasterizerOptions);
          } else {
            current = pooled!;
            pooled = current.next;

            current.signBit = signBit;
            current.cur = pts;
            current.end = end;
            current.next = null;

            entry = ras.ey0 <= ras.bandEnd ? kEntryRasterize : kEntrySaveState;
            jumped = true;
            break edgesLoop;
          }
        } while (pts != end);
      } while (edges != 0);

      if (!jumped) break;
    }

    // Makes `active` or the last `AnalyticActiveEdge->next` null. It's
    // important, because we don't unlink during edge pooling as it's just
    // faster to do it here.
    if (prev == null) {
      active = null;
    } else {
      prev.next = null;
    }

    if (ras.hasBounds()) {
      final x1 = _alignUp(ras.cellMaxX + 1, kBLPipePixelsPerOneBit);
      fillData.box.x0 = ras.cellMinX;
      fillData.box.x1 = dstWidth < x1 ? dstWidth : x1;
      fillData.box.y0 = ras.bandOffset;
      fillData.box.y1 = ras.bandEnd + 1;

      fillFunc(fillData);
    }

    ras.bandOffset = (ras.bandOffset + bandHeight) & ~bandHeightMask;
  } while (++bandId < bandEnd);

  workData.workZone.clear();
  workData._activeEdgeCount = 0;
  return BLResultCode.kSuccess;
}

/// The coverage computation of the reference pipeline's analytic fill
/// (`FillAnalytic_Base<CompOp>::fill_func()`) with a compositor that
/// stores the mask (`msk`) of each composited pixel to an A8 buffer.
final class AnalyticMaskFill {
  static const int _kPixelsPerOneBit = 4;
  static const int _kPixelsPerBitWord = _kPixelsPerOneBit * 64;

  /// Bit operations (`PrivateBitWordOps`, used through the specialized
  /// helpers at the end of this file).
  static const ParametrizedBitOps bitOps = ParametrizedBitOps.privateBitWordOps;

  /// Destination A8 pixels.
  final Uint8List dst;

  /// Destination stride (bytes).
  final int dstStride;

  AnalyticMaskFill(this.dst, this.dstStride);

  /// `calc_mask(cov, fill_rule_mask, global_alpha)`.
  @pragma('vm:prefer-inline')
  static int calcMask(int cov, int fillRuleMask, int globalAlpha) {
    const c = A8Info.kScale;
    // IntOps::sar(cov, A8Info::kShift + 1u) of the uint32_t `cov`.
    final m = (((cov.toSigned(32) >> (A8Info.kShift + 1)) & fillRuleMask) - c)
        .toSigned(32);
    var a = m < 0 ? -m : m;
    if (a > c) a = c;

    return (a * globalAlpha) >> 8;
  }

  /// [calcMask] of `cov` kept as a signed 32-bit value and the fill rule
  /// mask as a signed value (`-1` for non-zero): `(sar & mask) - 256` of
  /// upstream's `uint32_t` arithmetic is the same number as the signed one
  /// as `|cov >> 9| < 2^23` (no wrap-around).
  @pragma('vm:prefer-inline')
  static int _calcMaskSigned(int cov, int fillRuleMask, int globalAlpha) {
    const c = A8Info.kScale;
    final m = ((cov >> (A8Info.kShift + 1)) & fillRuleMask) - c;
    var a = m < 0 ? -m : m;
    if (a > c) a = c;

    return (a * globalAlpha) >> 8;
  }

  /// `fill_func(ctx_data, fill_data, fetch_data)`.
  void fillFunc(FillDataAnalytic fillData) {
    var y = fillData.box.y0;
    final dstStride = this.dstStride;
    final dst = this.dst;
    var dstPtr = y * dstStride;

    final bits = fillData.bits;
    final cells = fillData.cells;
    var bitPtr = fillData.bitTopPtr;
    var bitPtrEnd = 0;
    var cellPtr = fillData.cellTopPtr;

    final bitStride = fillData.bitStride >> 3;
    final cellStride = fillData.cellStride >> 2;

    final globalAlpha = fillData.alpha;
    // Signed (see [_calcMaskSigned]).
    final fillRuleMask = fillData.fillRuleMask.toSigned(32);

    y = fillData.box.y1 - y;

    var x0 = 0;
    final xEnd = fillData.box.x1;
    var xOff = 0;

    var i = 0;
    var cov = 0;
    var msk = 0;

    var bitWord = 0;
    var bitWordTmp = 0;

    // Scanline loop (`L_Scanline_Init` is the first label executed).
    var firstScanline = true;
    for (;;) {
      if (!firstScanline) {
        if (--y == 0) return;

        bitPtr = bitPtrEnd;
        dstPtr += dstStride;
        cellPtr += cellStride;
      }
      firstScanline = false;

      // L_Scanline_Init:
      // This loop is used to quickly test bit_words in `bit_ptr`. In some
      // cases the whole scanline could be empty, so this loop makes sure we
      // won't enter more complicated loops if this happens. It's also used
      // to quickly find the first bit, which is non-zero - in that case it
      // jumps directly to BitMatch section.
      var found = false;
      for (;;) {
        xOff = 0;
        bitWord = 0;
        bitPtrEnd = bitPtr + bitStride;

        do {
          bitWord |= bits[bitPtr++];
          if (bitWord != 0) {
            found = true;
            break;
          }

          xOff += _kPixelsPerBitWord;
        } while (bitPtr != bitPtrEnd);

        if (found) break;
        if (--y == 0) return;
        dstPtr += dstStride;
        cellPtr += cellStride;
      }

      // L_BitScan_Init:
      //
      // Called by Scanline iterator on the first non-zero BitWord it
      // matches. The responsibility of BitScan is to find the first bit in
      // the passed BitWord followed by matching the bit that ends this
      // match. This would essentially produce the first [x0, x1) span that
      // has to be composited as 'VMask' loop.
      x0 = _countZerosFromStart(bitWord);
      bits[bitPtr - 1] = 0;
      bitWordTmp = _shiftToEnd(-1, x0);
      x0 = x0 * _kPixelsPerOneBit + xOff;

      // Load the given cells to `m0` and clear the BitWord and all cells it
      // represents in memory. This is important as the compositor has to
      // clear the memory during composition. If this is a rare case where
      // `x0` points at the end of the raster there is still one cell that is
      // non-zero. This makes sure it's cleared.
      dstPtr += x0;
      cellPtr += x0;

      // Rare case - line rasterized at the end of the raster boundary. In
      // 99% cases this is a clipped line that was rasterized as
      // vertical-only line at the end of the render box. This is a
      // completely valid case that produces nothing.
      if (x0 >= xEnd) {
        // L_Scanline_Done0:
        cells[cellPtr] = 0;
        // L_Scanline_Done1:
        dstPtr -= x0;
        cellPtr -= x0;
        continue;
      }

      // Setup compositor and source/destination parts.
      cov = 256 << (A8Info.kShift + 1);
      msk = 0;

      // State of the bit scanner: `_kMatch`, `_kNext` or `_kEnd`.
      const kMatch = 0;
      const kNext = 1;
      const kEnd = 2;
      int scan;

      // If `bit_word ^ bit_word_tmp` results in non-zero value it means that
      // the current span ends within the same BitWord, otherwise the span
      // crosses multiple BitWords.
      bitWord ^= bitWordTmp;
      if (bitWord != 0) {
        scan = kMatch;
      } else {
        // Okay, so the span crosses multiple BitWords. Firstly we have to
        // make sure this was not the last one. If that's the case we must
        // terminate the scanning immediately.
        i = 64;
        scan = bitPtr == bitPtrEnd ? kEnd : kNext;
      }

      for (;;) {
        if (scan == kNext) {
          // L_BitScan_Next:
          // A BitScan loop - iterates over all consecutive BitWords and
          // finds those that don't have all bits set to 1.
          scan = kEnd;
          for (;;) {
            bitWord = -1 ^ bits[bitPtr];
            bits[bitPtr++] = 0;
            xOff += _kPixelsPerBitWord;

            if (bitWord != 0) {
              scan = kMatch;
              break;
            }

            if (bitPtr == bitPtrEnd) break;
          }
        }

        if (scan == kMatch) {
          // L_BitScan_Match:
          i = _countZerosFromStart(bitWord);
        }

        // L_BitScan_End:
        bitWordTmp = _shiftToEnd(-1, i);
        i *= _kPixelsPerOneBit;
        bitWord ^= bitWordTmp;
        i += xOff;

        // In cases where the raster width is not a multiply of
        // `pixels_per_one_bit` we must make sure we won't overflow it.
        if (i > xEnd) i = xEnd;

        // `i` is now the number of pixels (and cells) to composite by using
        // `v_mask`.
        i -= x0;
        x0 += i;

        // VLoop
        // -----

        for (;;) {
          // VLoop_CalcMsk:
          cov = (cov + cells[cellPtr]).toSigned(32);
          cells[cellPtr] = 0;

          msk = _calcMaskSigned(cov, fillRuleMask, globalAlpha);
          if (i == 0) break;

          i--;
          cellPtr++;
          // comp_op.composite_pixel_masked(dst_ptr, msk).
          dst[dstPtr++] = msk;
        }

        if (x0 >= xEnd) break; // goto L_Scanline_Done1;

        // BitGap
        // ------

        // If we are here we are at the end of `v_mask` loop. There are two
        // possibilities:
        //
        //   1. There is a gap between bits in a single or multiple BitWords.
        //      This means that there is a possibility for a `c_mask` loop
        //      which could be solid, masked, or have zero-mask (a real gap).
        //
        //   2. This was the last span and there are no more bits in
        //      consecutive BitWords. We will not consider this as a special
        //      case and just process the remaining BitWords in a normal way
        //      (scanning until the end of the current scanline).
        var done = false;
        while (bitWord == 0) {
          xOff += _kPixelsPerBitWord;
          if (bitPtr == bitPtrEnd) {
            done = true;
            break;
          }
          bitWord = bits[bitPtr++];
        }
        if (done) break; // goto L_Scanline_Done1;

        i = _countZerosFromStart(bitWord);
        bitWord ^= _shiftToEnd(-1, i);
        bits[bitPtr - 1] = 0;

        i = i * _kPixelsPerOneBit + xOff - x0;
        x0 += i;
        cellPtr += i;

        assert(x0 <= xEnd);

        if (msk == 0) {
          dstPtr += i;
        } else {
          // comp_op.compositeCSpan(dst_ptr, i, msk).
          for (final e = dstPtr + i; dstPtr < e; dstPtr++) {
            dst[dstPtr] = msk;
          }
        }

        scan = bitWord != 0 ? kMatch : kNext;
      }

      // L_Scanline_Done1:
      dstPtr -= x0;
      cellPtr -= x0;
    }
  }
}

// `PrivateBitWordOps` primitives specialized for its bit order
// (`ParametrizedBitOps.privateBitWordOps`: LSB first, 64-bit words) - the
// generic `ParametrizedBitOps` dispatches on the order and word size at run
// time, which costs too much in the rasterization loops.

@pragma('vm:prefer-inline')
int _shiftToEnd(int x, int n) {
  assert(ParametrizedBitOps.privateBitWordOps.isLSB);
  return x << n;
}

@pragma('vm:prefer-inline')
int _countZerosFromStart(int x) => IntOps.ctz64(x);
