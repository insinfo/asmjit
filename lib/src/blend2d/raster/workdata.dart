// Port of blend2d/raster/workdata_p.h and workdata.cpp (`WorkData`).
//
// The zero buffer (`ZeroBuffer`, memory filled by rasterizers and zeroed
// back by pipelines) is kept as two typed lists: the bit-buffer
// ([WorkData.zeroBits]) and the cell buffer ([WorkData.zeroCells]); upstream
// keeps both in one buffer. Both are native memory (support/nativememory.dart)
// so JIT pipelines clear them in place; each is followed by one zeroed row
// and some bytes, as upstream's pipelines may clear a few vectors past the
// last row they process (upstream's bits are followed by the cells and the
// cells by 16 words).

import 'dart:ffi';
import 'dart:typed_data';

import '../core/context.dart' show BLClipMode, BLContextErrorFlags;
import '../core/geometry.dart';
import '../core/glyphbuffer.dart';
import '../core/image.dart' show BLImageData;
import '../core/path.dart';
import '../core/result.dart';
import '../pipeline/pipedefs.dart' show ContextData, kBLPipePixelsPerOneBit;
import '../support/nativememory.dart';
import '../threading/atomic.dart';
import 'analyticrasterizer.dart' show AnalyticActiveEdge;
import 'edgebuilder.dart';
import 'edgestorage.dart';
import 'mtlayout.dart';
import 'workersynchronization.dart';

/// `sizeof(AnalyticActiveEdge<int>)` of a 64-bit build.
const int kAnalyticActiveEdgeSize = 112;

/// `bl::RasterEngine::WorkData` - provides data used by both
/// single-threaded and multi-threaded render command processing.
///
/// Single-threaded rendering context uses this data synchronously to process
/// commands that are required before using pipelines.
final class WorkData {
  /// `kSyncWorkerId`.
  static const int kSyncWorkerId = 0;

  /// `kEdgeListSize` - `sizeof(EdgeList<int>)` (two pointers of a 64-bit
  /// build).
  static const int kEdgeListSize = 16;

  /// Rendering context impl (`BLRasterContextImpl*`).
  Object? ctxImpl;

  /// Worker synchronization (asynchronous rendering).
  WorkerSynchronization? synchronization;

  /// Batch data to process in case this data is used in a worker thread
  /// (`_batch`, the address of a `RenderBatch`).
  ///
  /// The `WorkData` of a worker isolate keeps it in its native worker slot
  /// ([slot]), which the user thread writes.
  int _batch = 0;

  /// The native worker slot of a worker isolate ([WorkerSlotLayout]), 0 for
  /// the user thread.
  int slot = 0;

  /// Context data used by pipelines (either the destination data or layer).
  final ContextData ctxData = ContextData();

  /// Clip mode.
  int clipMode = BLClipMode.kAlignedRect;

  /// Quantization shift of vertical coordinates - used to store quantized
  /// coordinates in command queue (aligned coordinates).
  int _commandQuantizationShiftAA = 0;

  /// Quantization shift of vertical coordinates - used to store quantized
  /// coordinates in command queue (fractional coordinates).
  int _commandQuantizationShiftFp = 0;

  /// Id of the worker that uses this WorkData.
  final int _workerId;

  /// Band height.
  int _bandHeight = 0;

  /// Accumulated error flags.
  int _accumulatedErrorFlags = 0;

  /// Temporary paths.
  final List<BLPath> tmpPath = <BLPath>[BLPath(), BLPath(), BLPath(), BLPath()];

  /// Temporary glyph buffer used by high-level text rendering calls.
  final BLGlyphBuffer glyphBuffer = BLGlyphBuffer();

  /// Arena memory used by the worker context.
  final EdgeArena workZone;

  /// The last state of the zone to be reverted to in case of failure.
  int workState = 0;

  /// The end of the current arena block when the state was saved (the
  /// port's addition, see [revertEdgeBuilder]).
  int workEnd = 0;

  /// Zero memory filled by rasterizers and zeroed back by pipelines: the
  /// bit-buffer and the cell buffer.
  Uint64List zeroBits = Uint64List(0);
  Uint32List zeroCells = Uint32List(0);

  /// Edge storage.
  final EdgeStorage edgeStorage = EdgeStorage();

  /// Edge builder.
  late final EdgeBuilder edgeBuilder = EdgeBuilder(workZone, edgeStorage);

  // Pool of `AnalyticActiveEdge<int>` objects (upstream allocates them from
  // `work_zone`; their arena allocation is still performed, see
  // [allocActiveEdge], as it affects where the next edges are allocated).
  final List<AnalyticActiveEdge> _activeEdges = <AnalyticActiveEdge>[];
  int _activeEdgeCount = 0;

  /// `WorkData(ctx_impl, synchronization, worker_id)`.
  ///
  /// [workZoneBlockSize] is the block size of the work arena (65536
  /// upstream; tests use smaller blocks to exercise edge vector splitting).
  WorkData(
      [this.ctxImpl,
      int workerId = kSyncWorkerId,
      int workZoneBlockSize = 65536])
      : _workerId = workerId,
        workZone = EdgeArena(workZoneBlockSize, 8);

  /// `init_batch(batch)`.
  void initBatch(int batch) {
    if (slot != 0) {
      blAtomicStoreStrong64(
          Pointer<Uint64>.fromAddress(slot + WorkerSlotLayout.kBatch), batch);
    } else {
      _batch = batch;
    }
  }

  /// `reset_batch()`.
  void resetBatch() => initBatch(0);

  /// `acquire_batch()`.
  int acquireBatch() => slot != 0
      ? blAtomicFetchStrong64(
          Pointer<Uint64>.fromAddress(slot + WorkerSlotLayout.kBatch))
      : _batch;

  /// `avoid_cache_line_sharing()`.
  void avoidCacheLineSharing() => workZone.align(64);

  /// `init_context_data(dst_data, pixel_origin)`.
  void initContextData(BLImageData dstData, BLPointI pixelOrigin) {
    final BLImageData dst = ctxData.dst;
    dst.pixelData = dstData.pixelData;
    dst.pixelOffset = dstData.pixelOffset;
    dst.stride = dstData.stride;
    dst.size.reset(dstData.size.w, dstData.size.h);
    dst.format = dstData.format;
    dst.flags = dstData.flags;
    ctxData.pixelOrigin.reset(pixelOrigin.x, pixelOrigin.y);
  }

  /// `init_band_data(band_height, band_count, command_quantization_shift)`.
  BLResult initBandData(int bandHeight, int bandCount,
      [int commandQuantizationShift = 0]) {
    // Can only happen if the storage was already allocated.
    if (bandCount <= edgeStorage.bandCapacity) {
      _bandHeight = bandHeight;
      edgeStorage.initData(edgeStorage.bandEdges, bandCount,
          edgeStorage.bandCapacity, bandHeight);
    } else {
      final Int32List edges = Int32List(bandCount * 2);
      final int old = edgeStorage.bandCapacity;
      if (old != 0) edges.setRange(0, old * 2, edgeStorage.bandEdges);
      _bandHeight = bandHeight;
      edgeStorage.initData(edges, bandCount, bandCount, bandHeight);
    }

    _commandQuantizationShiftAA = commandQuantizationShift;
    _commandQuantizationShiftFp = commandQuantizationShift + 8;
    return BLResultCode.kSuccess;
  }

  /// `is_sync()`.
  bool get isSync => _workerId == kSyncWorkerId;

  /// `dst_size()`.
  BLSizeI get dstSize => ctxData.dst.size;

  /// `worker_id()`.
  int get workerId => _workerId;

  /// `band_height()`.
  int get bandHeight => _bandHeight;

  /// `band_height_fixed()`.
  int get bandHeightFixed => _bandHeight << 8;

  /// `band_count()`.
  int get bandCount => edgeStorage.bandCount;

  /// `command_quantization_shift_aa()`.
  int get commandQuantizationShiftAA => _commandQuantizationShiftAA;

  /// `command_quantization_shift_fp()`.
  int get commandQuantizationShiftFp => _commandQuantizationShiftFp;

  /// `accumulated_error_flags()`.
  int get accumulatedErrorFlags => _accumulatedErrorFlags;

  /// `accumulate_error_flag(flag)`.
  void accumulateErrorFlag(int flag) => _accumulatedErrorFlags |= flag;

  /// `clean_accumulated_error_flags()`.
  void cleanAccumulatedErrorFlags() => _accumulatedErrorFlags = 0;

  /// `start_over()`.
  void startOver() {
    workZone.clear();
    workState = 0;
    workEnd = 0;
    edgeStorage.clear();
  }

  /// `save_state()` (also saves the end of the current block, see
  /// [revertEdgeBuilder]).
  void saveState() {
    workState = workZone.saveState();
    workEnd = workZone.end;
  }

  /// `restore_state()`.
  void restoreState() {
    workZone.restoreState(workState);
  }

  /// `revert_edge_builder()`.
  ///
  /// NOTE: Upstream restores only the pointer of the arena (`save_state()`
  /// is `_ptr`) and `restore_state()` resets the end of the block, but the
  /// edge builder allocates ascending edge vectors from the end of the block
  /// downwards. The synchronous context clears the arena after every fill,
  /// so it doesn't matter there; the asynchronous one keeps the edges of all
  /// commands of a batch, and after a revert (a render call or a job that
  /// fails) the next ascending vectors overwrite ascending vectors of
  /// commands recorded earlier - upstream then reads garbage edges and
  /// crashes (proven with tool/upstream_blend2d/context_dump.cpp
  /// `CONTEXT_DUMP_SET=mt CONTEXT_DUMP_THREADS=1`, scene `mt_state_2`; patch:
  /// tool/upstream_blend2d/patches/workdata_revert_edge_builder.diff). The
  /// port restores the end saved by [saveState] as well.
  void revertEdgeBuilder() {
    edgeBuilder.mergeBoundingBox();
    edgeStorage.clear();
    workZone.restoreState(workState);
    final int end = workEnd;
    if (end != 0 && workZone.ptr <= end && end <= workZone.end) {
      workZone.setEnd(end);
    }
  }

  /// `accumulate_error(error)` - accumulates the error result into error
  /// flags of this work-data. Used by both synchronous and asynchronous
  /// rendering context to accumulate errors that may happen during the
  /// rendering.
  BLResult accumulateError(BLResult error) {
    switch (error) {
      // Should not happen.
      case BLResultCode.kSuccess:
        break;
      case BLResultCode.kErrorInvalidValue:
        _accumulatedErrorFlags |= BLContextErrorFlags.kInvalidValue;
      case BLResultCode.kErrorInvalidGeometry:
        _accumulatedErrorFlags |= BLContextErrorFlags.kInvalidGeometry;
      case BLResultCode.kErrorInvalidGlyph:
        _accumulatedErrorFlags |= BLContextErrorFlags.kInvalidGlyph;
      case BLResultCode.kErrorFontNotInitialized:
        _accumulatedErrorFlags |= BLContextErrorFlags.kInvalidFont;
      case BLResultCode.kErrorThreadPoolExhausted:
        _accumulatedErrorFlags |= BLContextErrorFlags.kThreadPoolExhausted;
      case BLResultCode.kErrorOutOfMemory:
        _accumulatedErrorFlags |= BLContextErrorFlags.kOutOfMemory;
      default:
        _accumulatedErrorFlags |= BLContextErrorFlags.kUnknownError;
    }
    return error;
  }

  // Zero Buffer
  // -----------

  /// `zero_buffer.ensure()` - ensures the zero buffer can hold the bit and
  /// cell buffers of `fill_analytic()` for the current destination width
  /// and band height.
  void ensureZeroBuffer() {
    final int w = dstSize.w;
    final int requiredWidth =
        _alignUp(w + 1 + kBLPipePixelsPerOneBit, kBLPipePixelsPerOneBit);
    final int bitStrideW = (requiredWidth ~/ kBLPipePixelsPerOneBit + 63) >> 6;
    final int bitsSize = _bandHeight * bitStrideW;
    final int cellsSize = _bandHeight * requiredWidth;
    if (zeroBits.length < bitsSize) {
      zeroBits =
          NativeMemory.allocUint64(bitsSize, slack: bitStrideW * 8 + 256);
    }
    if (zeroCells.length < cellsSize) {
      zeroCells =
          NativeMemory.allocUint32(cellsSize, slack: requiredWidth * 4 + 1024);
    }
  }

  // Active Edges
  // ------------

  /// `work_zone->alloc(sizeof(AnalyticActiveEdge<int>))`.
  AnalyticActiveEdge allocActiveEdge() {
    workZone.alloc(kAnalyticActiveEdgeSize);
    if (_activeEdgeCount == _activeEdges.length) {
      _activeEdges.add(AnalyticActiveEdge());
    }
    return _activeEdges[_activeEdgeCount++];
  }

  /// Returns all active edges to the pool (`work_zone->clear()`).
  void releaseActiveEdges() => _activeEdgeCount = 0;
}

int _alignUp(int x, int alignment) => (x + alignment - 1) & ~(alignment - 1);
