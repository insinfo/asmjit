// Port of blend2d/raster/rendercommandprocasync_p.h (`CommandProcAsync`):
// processing of render commands of a batch by bands (the band phase of the
// asynchronous rendering context).
//
// Commands are read from native memory ([RenderCommandLayout]). The state
// of each analytic command (`SlotData`: the edges that didn't start yet and
// the active edges with the saved rasterizer state) and the pending command
// bit set are private to the worker, so they are Dart lists here (upstream
// allocates them from the worker's arena; the allocations are still made in
// the arena so that its blocks evolve as upstream's). Pipelines are called
// through the worker's [MtPipeCaller].

import 'dart:typed_data';

import '../core/context.dart' show BLContextErrorFlags;
import '../pipeline/pipedefs.dart';
import 'analyticrasterizer.dart';
import 'edgestorage.dart';
import 'mtlayout.dart';
import 'mtpipeline.dart';
import 'rendercommand.dart';
import 'workdata.dart';

/// `CommandProcAsync::CommandStatus`.
abstract final class CommandStatus {
  static const int kContinue = 0;
  static const int kDone = 1;
}

/// `sizeof(SlotData)` of a 64-bit build.
const int _kSlotDataSize = 16;

/// `CommandProcAsync::ProcData` - the band processing state of a worker
/// (reused for every batch).
final class ProcData {
  ProcData(this.workData, this.pipe);

  final WorkData workData;
  final MtPipeCaller pipe;

  /// `_batch` (address of the `RenderBatch`).
  int batch = 0;

  int bandY0 = 0;
  int bandY1 = 0;
  int bandFixedY0 = 0;
  int bandFixedY1 = 0;

  // `SlotData::Analytic` of each state slot: `edges` (word index into the
  // edge region) and `active`.
  Int64List _slotEdges = Int64List(0);
  List<AnalyticActiveEdge?> _slotActive = <AnalyticActiveEdge?>[];
  int stateSlotCount = 0;

  /// `_pending_command_bit_set_data` (64 commands per word, LSB first).
  Uint64List pendingBitSet = Uint64List(0);
  int pendingBitSetSize = 0;
  int pendingBitSetMask = 0;

  /// `_pooled_edges`.
  AnalyticActiveEdge? pooledEdges;

  // Scratch of the pipeline calls (upstream keeps them on the stack).
  final FillData fillData = FillData();
  final BoxUToMaskData boxUToMaskData = BoxUToMaskData();
  final List<MaskCommand> maskCommands =
      List<MaskCommand>.generate(2, (int i) => MaskCommand());
  final AnalyticCellStorage cellStorage = AnalyticCellStorage();
  final AnalyticRasterizer ras = AnalyticRasterizer();

  /// `init_proc_data()` - returns false on out of memory.
  bool initProcData(int batch) {
    this.batch = batch;
    bandY0 = 0;
    bandY1 = 0;
    bandFixedY0 = 0;
    bandFixedY1 = 0;
    pooledEdges = null;

    final int commandCount =
        NativeMem.u32(batch + RenderBatchLayout.kCommandCount);
    final int stateSlotCount =
        NativeMem.u32(batch + RenderBatchLayout.kStateSlotCount);

    final int bitWordCount = (commandCount + 63) >> 6;
    final int remainingBits = commandCount & 63;

    // Upstream allocates both from the work zone.
    try {
      workData.workZone.alloc(stateSlotCount * _kSlotDataSize);
      workData.workZone.alloc(bitWordCount * 8);
    } on EdgeArenaExhausted {
      return false;
    }

    if (_slotEdges.length < stateSlotCount) {
      _slotEdges = Int64List(stateSlotCount);
      _slotActive = List<AnalyticActiveEdge?>.filled(stateSlotCount, null,
          growable: true);
    }
    if (pendingBitSet.length < bitWordCount) {
      pendingBitSet = Uint64List(bitWordCount);
    }

    this.stateSlotCount = stateSlotCount;
    pendingBitSetSize = bitWordCount;

    // Initialize the last BitWord as it can have bits that are outside of the
    // command count. We rely on these bits, they cannot be wrong...
    if (bitWordCount != 0) {
      pendingBitSet[bitWordCount - 1] =
          remainingBits != 0 ? (1 << remainingBits) - 1 : -1;
    }

    pendingBitSetMask = bitWordCount > 1 ? -1 : 0;
    return true;
  }

  /// `init_band(band_id, band_height, fp_scale)`.
  void initBand(int bandId, int bandHeight, int fpScale) {
    bandY0 = bandId * bandHeight;
    bandY1 = bandY0 + bandHeight;
    bandFixedY0 = bandY0 * fpScale;
    bandFixedY1 = bandY1 * fpScale;
  }

  /// `clear_pending_command_bit_set_mask()`.
  void clearPendingCommandBitSetMask() => pendingBitSetMask = 0;

  /// Releases the references to active edges (the pool of the work data
  /// owns them).
  void releaseSlots() {
    for (int i = 0; i < stateSlotCount; i++) {
      _slotActive[i] = null;
    }
    pooledEdges = null;
  }
}

/// `fill_box_a()`.
int fillBoxA(ProcData procData, int cmd, int signature) {
  final int bx0 = NativeMem.i32(cmd + RenderCommandLayout.kBoxI);
  final int by0 = NativeMem.i32(cmd + RenderCommandLayout.kBoxI + 4);
  final int bx1 = NativeMem.i32(cmd + RenderCommandLayout.kBoxI + 8);
  final int by1 = NativeMem.i32(cmd + RenderCommandLayout.kBoxI + 12);

  final int y0 = by0 > procData.bandY0 ? by0 : procData.bandY0;
  final int y1 = by1 < procData.bandY1 ? by1 : procData.bandY1;

  if (y0 < y1) {
    final FillData fillData = procData.fillData;
    fillData.initBoxA8bpc(
        NativeMem.u32(cmd + RenderCommandLayout.kAlpha), bx0, y0, bx1, y1);
    procData.pipe.fill(cmd, signature, fillData);
  }

  return by1 <= procData.bandY1 ? CommandStatus.kDone : CommandStatus.kContinue;
}

/// `fill_box_u()`.
int fillBoxU(ProcData procData, int cmd, int signature) {
  final int bx0 = NativeMem.i32(cmd + RenderCommandLayout.kBoxI);
  final int by0 = NativeMem.i32(cmd + RenderCommandLayout.kBoxI + 4);
  final int bx1 = NativeMem.i32(cmd + RenderCommandLayout.kBoxI + 8);
  final int by1 = NativeMem.i32(cmd + RenderCommandLayout.kBoxI + 12);

  final int y0 = by0 > procData.bandFixedY0 ? by0 : procData.bandFixedY0;
  final int y1 = by1 < procData.bandFixedY1 ? by1 : procData.bandFixedY1;

  if (y0 < y1) {
    final FillData fillData = procData.fillData;
    if (fillData.initBoxU8bpc24x8(
        NativeMem.u32(cmd + RenderCommandLayout.kAlpha),
        bx0,
        y0,
        bx1,
        y1,
        procData.boxUToMaskData)) {
      procData.pipe.fill(cmd, signature, fillData);
    }
  }

  return by1 <= procData.bandFixedY1
      ? CommandStatus.kDone
      : CommandStatus.kContinue;
}

/// Views of mask images of `FillBoxMaskA` commands (decoded once per batch
/// by each worker).
final Map<int, Uint8List> _maskViews = <int, Uint8List>{};

/// Forgets the mask views of the previous batch.
void clearMaskViews() => _maskViews.clear();

Uint8List _maskView(ProcData procData, int info) {
  final Uint8List? v = _maskViews[info];
  if (v != null) return v;
  final Uint8List n = procData.pipe.decoder.views.bytes(
      NativeMem.u64(info + MaskInfoLayout.kBase),
      NativeMem.u64(info + MaskInfoLayout.kLength));
  _maskViews[info] = n;
  return n;
}

/// `fillBoxMaskA()`.
int fillBoxMaskA(ProcData procData, int cmd, int signature) {
  final int bx0 = NativeMem.i32(cmd + RenderCommandLayout.kBoxMaskABoxI);
  final int by0 = NativeMem.i32(cmd + RenderCommandLayout.kBoxMaskABoxI + 4);
  final int bx1 = NativeMem.i32(cmd + RenderCommandLayout.kBoxMaskABoxI + 8);
  final int by1 = NativeMem.i32(cmd + RenderCommandLayout.kBoxMaskABoxI + 12);

  final int y0 = by0 > procData.bandY0 ? by0 : procData.bandY0;
  final int y1 = by1 < procData.bandY1 ? by1 : procData.bandY1;

  if (y0 < y1) {
    final int info =
        NativeMem.u64(cmd + RenderCommandLayout.kBoxMaskAMaskImage);
    final int maskX =
        NativeMem.u32(cmd + RenderCommandLayout.kBoxMaskAMaskOffset);
    final int maskY =
        NativeMem.u32(cmd + RenderCommandLayout.kBoxMaskAMaskOffset + 4) +
            (y0 - by0);

    final int stride = NativeMem.i64(info + MaskInfoLayout.kStride);
    final int depth = NativeMem.u32(info + MaskInfoLayout.kDepth);
    final int maskIndex = NativeMem.u64(info + MaskInfoLayout.kPixelData) -
        NativeMem.u64(info + MaskInfoLayout.kBase) +
        maskY * stride +
        maskX * (depth ~/ 8);

    final int alpha = NativeMem.u32(cmd + RenderCommandLayout.kAlpha);
    final List<MaskCommand> maskCommands = procData.maskCommands;
    // NOTE: Upstream's asynchronous fill uses `kVMaskA8WithoutGA` when the
    // alpha is 255; the synchronous one (rendercommandprocsync.dart) has it
    // the other way around.
    final int vMaskCmd = alpha >= 255
        ? MaskCommandType.kVMaskA8WithoutGA
        : MaskCommandType.kVMaskA8WithGA;

    maskCommands[0].initVMask(
        vMaskCmd, bx0, bx1, _maskView(procData, info), maskIndex, stride);
    maskCommands[1].initRepeat();

    final FillData fillData = procData.fillData;
    fillData.initMaskA(alpha, bx0, y0, bx1, y1, maskCommands, 0);
    procData.pipe.fill(cmd, signature, fillData);
  }

  return by1 <= procData.bandY1 ? CommandStatus.kDone : CommandStatus.kContinue;
}

int _alignUp(int x, int alignment) => (x + alignment - 1) & ~(alignment - 1);

// The `goto` targets of `fill_analytic()`.
const int _kStepLoop = 0;
const int _kStepAdvanceY = 1;
const int _kStepRasterize = 2;
const int _kStepEdgeDone = 3;
const int _kStepSaveState = 4;

/// `fill_analytic()`.
int fillAnalytic(ProcData procData, int cmd, int signature, int prevBandFy1,
    int nextBandFy0) {
  // Rasterizer options to use - do not change unless you are improving the
  // existing rasterizers.
  const int kRasterizerOptions = AnalyticRasterizer.kOptionBandOffset |
      AnalyticRasterizer.kOptionRecordMinXMaxX;
  const int kBandingOptions =
      kRasterizerOptions | AnalyticRasterizer.kOptionBandingMode;

  final WorkData workData = procData.workData;
  final int slotIndex =
      NativeMem.u32(cmd + RenderCommandLayout.kAnalyticStateSlotIndex);

  final int bandFixedY0 = procData.bandFixedY0;
  final int bandFixedY1 = procData.bandFixedY1;

  int edges;
  AnalyticActiveEdge? active;

  {
    final int cmdFy0 =
        NativeMem.i32(cmd + RenderCommandLayout.kAnalyticFixedY0);
    final bool isFirstBand = prevBandFy1 < cmdFy0;

    if (isFirstBand) {
      // If it's the first band we have to initialize the state. This must be
      // done only once per command.
      edges = NativeMem.u64(cmd + RenderCommandLayout.kAnalyticEdges);
      active = null;

      procData._slotEdges[slotIndex] = edges;
      procData._slotActive[slotIndex] = active;

      // Everything clipped out, or all lines horizontal, etc...
      if (edges == 0) return CommandStatus.kDone;
    } else {
      // If the state has been already initialized, we have to take the
      // remaining `edges` and `active` ones from it.
      edges = procData._slotEdges[slotIndex];
      active = procData._slotActive[slotIndex];
    }

    // Don't do anything if we haven't advanced enough.
    if ((cmdFy0 & 0xFFFFFFFF) >= bandFixedY1) return CommandStatus.kContinue;
  }

  final int bandY0 = procData.bandY0;
  final int bandY1 = procData.bandY1;
  final int bandHeight = workData.bandHeight;

  final int dstWidth = workData.dstSize.w;
  final int requiredWidth =
      _alignUp(dstWidth + 1 + kBLPipePixelsPerOneBit, kBLPipePixelsPerOneBit);
  final int bitStride =
      ((requiredWidth ~/ kBLPipePixelsPerOneBit + 63) >> 6) * 8;
  final int cellStride = requiredWidth * 4;

  final AnalyticCellStorage cellStorage = procData.cellStorage;
  cellStorage.init(
      workData.zeroBits, 0, bitStride, workData.zeroCells, 0, cellStride);

  AnalyticActiveEdge? pooled = procData.pooledEdges;

  final FillData fillData = procData.fillData;
  fillData.initAnalytic(
      NativeMem.u32(cmd + RenderCommandLayout.kAlpha),
      NativeMem.u32(cmd + RenderCommandLayout.kAnalyticFillRule),
      cellStorage.bits,
      cellStorage.bitPtrTop,
      cellStorage.bitStride,
      cellStorage.cells,
      cellStorage.cellPtrTop,
      cellStorage.cellStride);

  final AnalyticRasterizer ras = procData.ras;
  ras.init(
      cellStorage.bits,
      cellStorage.bitPtrTop,
      cellStorage.bitStride,
      cellStorage.cells,
      cellStorage.cellPtrTop,
      cellStorage.cellStride,
      bandY0,
      bandHeight);

  final Int32List mem = workData.workZone.mem;

  // `AnalyticActiveEdge<int>** pPrev = &active` - `prev == null` stands for
  // `&active`, otherwise for `&prev->next`.
  AnalyticActiveEdge? prev;
  AnalyticActiveEdge? current = active;

  ras.resetBounds();
  ras.bandEnd = bandY1 - 1;

  int entry = _kStepLoop;
  for (;;) {
    while (current != null) {
      int step;
      if (entry == _kStepLoop) {
        // Skipped.
        ras.setSignMaskFromBit(current.signBit);
        if (current.state.ey1 < bandY0) {
          step = _kStepEdgeDone;
        } else {
          ras.restore(current.state);
          step = _kStepAdvanceY;
        }
      } else {
        step = entry;
        entry = _kStepLoop;
      }

      for (;;) {
        if (step == _kStepAdvanceY) {
          // Important - since we only process a single band here we have to
          // skip into the correct band as it's not guaranteed that the next
          // band would be consecutive.
          ras.advanceToY(bandY0);
          step = _kStepRasterize;
        }

        if (step == _kStepRasterize) {
          if (ras.rasterize(kBandingOptions)) {
            step = _kStepEdgeDone;
          } else {
            step = _kStepSaveState;
          }
        }

        if (step == _kStepEdgeDone) {
          // The edge is fully rasterized.
          final AnalyticActiveEdge edge = current!;
          int pts = edge.cur;
          step = _kStepLoop;
          while (pts != edge.end) {
            pts += 2;
            if (mem[pts - 1] <= bandFixedY0 || !ras.prepareAt(mem, pts)) {
              continue;
            }

            edge.cur = pts;
            if ((ras.ey0 & 0xFFFFFFFF) > ras.bandEnd) {
              step = _kStepSaveState;
            } else if (ras.ey0 < bandY0) {
              step = _kStepAdvanceY;
            } else {
              step = _kStepRasterize;
            }
            break;
          }
          if (step != _kStepLoop) continue;

          final AnalyticActiveEdge old = edge;
          current = edge.next;

          old.next = pooled;
          pooled = old;
          break;
        }

        // SaveState:
        // The edge is not fully rasterized and crosses the band.
        assert(step == _kStepSaveState);
        ras.save(current!.state);

        if (prev == null) {
          active = current;
        } else {
          prev.next = current;
        }
        prev = current;
        current = current.next;
        break;
      }
    }

    if (edges == 0) break;

    if (pooled == null) {
      try {
        pooled = workData.allocActiveEdge()..next = null;
      } on EdgeArenaExhausted {
        // Failed to allocate memory for the current edge.
        workData.accumulateErrorFlag(BLContextErrorFlags.kOutOfMemory);
        return CommandStatus.kDone;
      }
    }

    bool jumped = false;
    edgesLoop:
    do {
      int pts = edges + EdgeVector.kPts + 2;
      final int end =
          edges + EdgeVector.kPts + EdgeVector.count(mem, edges) * 2;

      if (mem[pts - 1] >= bandFixedY1) break;

      final int signBit = EdgeVector.signBit(mem, edges);
      ras.setSignMaskFromBit(signBit);

      edges = EdgeVector.next(mem, edges);
      if (mem[end - 1] <= bandFixedY0) continue;

      do {
        pts += 2;
        if (mem[pts - 1] <= bandFixedY0 || !ras.prepareAt(mem, pts)) continue;

        ras.advanceToY(bandY0);
        if ((ras.ey1 & 0xFFFFFFFF) <= ras.bandEnd) {
          ras.rasterize(kRasterizerOptions);
        } else {
          final AnalyticActiveEdge edge = pooled!;
          pooled = edge.next;

          edge.signBit = signBit;
          edge.cur = pts;
          edge.end = end;
          edge.next = null;
          current = edge;

          if ((ras.ey0 & 0xFFFFFFFF) > ras.bandEnd) {
            entry = _kStepSaveState;
          } else if (ras.ey0 < bandY0) {
            entry = _kStepAdvanceY;
          } else {
            entry = _kStepRasterize;
          }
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

  // Pooled active edges can be reused, we cannot return them to the
  // allocator.
  procData.pooledEdges = pooled;
  procData._slotEdges[slotIndex] = edges;
  procData._slotActive[slotIndex] = active;

  if (ras.hasBounds()) {
    final int x1 = _alignUp(ras.cellMaxX + 1, kBLPipePixelsPerOneBit);
    fillData.box.x0 = ras.cellMinX;
    fillData.box.x1 = dstWidth < x1 ? dstWidth : x1;
    fillData.box.y0 = ras.bandOffset;
    fillData.box.y1 = ras.bandEnd + 1;

    procData.pipe.fill(cmd, signature, fillData);
  }

  return edges == 0 && active == null
      ? CommandStatus.kDone
      : CommandStatus.kContinue;
}

/// `process_command()`.
int processCommand(ProcData procData, int cmd, int signature, int prevBandFy1,
    int nextBandFy0) {
  switch (NativeMem.u8(cmd + RenderCommandLayout.kType)) {
    case RenderCommandType.kFillBoxA:
      return fillBoxA(procData, cmd, signature);
    case RenderCommandType.kFillBoxU:
      return fillBoxU(procData, cmd, signature);
    case RenderCommandType.kFillAnalytic:
      return fillAnalytic(procData, cmd, signature, prevBandFy1, nextBandFy0);
    case RenderCommandType.kFillBoxMaskA:
      return fillBoxMaskA(procData, cmd, signature);
    default:
      return CommandStatus.kDone;
  }
}
