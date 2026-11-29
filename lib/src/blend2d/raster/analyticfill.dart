// The synchronous analytic fill of the raster engine:
//
//   - [WorkData]: the subset of blend2d/raster/workdata_p.h / workdata.cpp
//     used by edge building and analytic filling (work arena, zero buffer,
//     edge storage and edge builder), and
//   - [fillAnalytic]: `CommandProcSync::fill_analytic()` of
//     blend2d/raster/rendercommandprocsync_p.h, which rasterizes the edges
//     of an [EdgeStorage] band by band with [AnalyticRasterizer] and calls
//     the pipeline's fill function for each band, and
//
// `AnalyticMaskFill` (the reference pipeline's analytic fill storing its
// masks to an A8 buffer, used by the tests) lives in
// pipeline/reference/analyticmaskfill.dart and is re-exported here.
import 'dart:typed_data';

import '../core/geometry.dart';
import '../core/result.dart';
import 'analyticrasterizer.dart';
import 'edgebuilder.dart';
import 'edgestorage.dart';
import '../pipeline/pipedefs.dart'
    show A8Info, FillData, kBLPipePixelsPerOneBit;

export '../pipeline/reference/analyticmaskfill.dart' show AnalyticMaskFill;

/// Pipeline fill function (`Pipeline::FillFunc` of an analytic fill).
typedef AnalyticFillFunc = void Function(FillData fillData);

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

  final fillData = FillData();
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
