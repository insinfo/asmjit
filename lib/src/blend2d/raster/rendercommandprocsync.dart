// Port of blend2d/raster/rendercommandprocsync_p.h (`CommandProcSync`):
// synchronous processing of render commands - box fills, masked box fills
// and the analytic fill, which rasterizes the edges of an [EdgeStorage]
// band by band with [AnalyticRasterizer] and calls the pipeline's fill
// function for each band.

import '../core/geometry.dart';
import '../core/result.dart';
import '../pipeline/jit/jit.dart' show JitPipelineCall;
import '../pipeline/pipedefs.dart';
import 'analyticrasterizer.dart';
import 'edgestorage.dart';
import 'native/nativebands.dart' show NativeBandRenderer;
import 'native/nativesync.dart' show nativeSyncFillAnalytic;
import 'rendercommand.dart';
import 'workdata.dart';

export 'workdata.dart' show WorkData, kAnalyticActiveEdgeSize;

/// Scratch objects of `CommandProcSync` (upstream keeps them on the stack).
final FillData _fillData = FillData();
final BoxUToMaskData _boxUToMaskData = BoxUToMaskData();
final List<MaskCommand> _maskCommands =
    List<MaskCommand>.generate(2, (int i) => MaskCommand());
final AnalyticCellStorage _cellStorage = AnalyticCellStorage();
final AnalyticRasterizer _ras = AnalyticRasterizer();

/// `CommandProcSync::fill_box_a()`.
BLResult fillBoxA(WorkData workData, DispatchData dispatchData, int alpha,
    BLBoxI boxA, FetchData fetchData) {
  // The port's native band phase (native/nativebands.dart, opt-in).
  final NativeBandRenderer? bands = NativeBandRenderer.of(workData);
  if (bands != null &&
      bands.recordFillBoxA(alpha, boxA, dispatchData, fetchData)) {
    return BLResultCode.kSuccess;
  }

  final FillData fillData = _fillData;
  fillData.initBoxA8bpc(alpha, boxA.x0, boxA.y0, boxA.x1, boxA.y1);

  final FillFunc fillFunc = dispatchData.fillFunc!;
  final FetchFunc? fetchFunc = dispatchData.fetchFunc;

  if (fetchFunc == null) {
    fillFunc(workData.ctxData, fillData, fetchData);
  } else {
    // TODO:
  }

  return BLResultCode.kSuccess;
}

/// `CommandProcSync::fill_box_u()`.
BLResult fillBoxU(WorkData workData, DispatchData dispatchData, int alpha,
    BLBoxI boxU, FetchData fetchData) {
  final NativeBandRenderer? bands = NativeBandRenderer.of(workData);
  if (bands != null &&
      bands.recordFillBoxU(alpha, boxU, dispatchData, fetchData)) {
    return BLResultCode.kSuccess;
  }

  final FillData fillData = _fillData;
  final BoxUToMaskData boxUToMaskData = _boxUToMaskData;

  if (!fillData.initBoxU8bpc24x8(
      alpha, boxU.x0, boxU.y0, boxU.x1, boxU.y1, boxUToMaskData)) {
    return BLResultCode.kSuccess;
  }

  final FillFunc fillFunc = dispatchData.fillFunc!;
  final FetchFunc? fetchFunc = dispatchData.fetchFunc;

  if (fetchFunc == null) {
    fillFunc(workData.ctxData, fillData, fetchData);
  } else {
    // TODO:
  }

  return BLResultCode.kSuccess;
}

/// `CommandProcSync::fill_box_masked_a()`.
BLResult fillBoxMaskedA(WorkData workData, DispatchData dispatchData, int alpha,
    RenderCommandFillBoxMaskA payload, FetchData fetchData) {
  final NativeBandRenderer? bands = NativeBandRenderer.of(workData);
  if (bands != null &&
      bands.recordFillBoxMaskA(alpha, payload, dispatchData, fetchData)) {
    return BLResultCode.kSuccess;
  }

  final maskImpl = payload.maskImageI!;
  final BLPointI maskOffset = payload.maskOffsetI;
  final int maskData = maskImpl.pixelOffset +
      maskImpl.stride * maskOffset.y +
      maskOffset.x * (maskImpl.depth ~/ 8);
  final BLBoxI boxI = payload.boxI;

  final List<MaskCommand> maskCommands = _maskCommands;
  final int vMaskCmd = alpha >= 255
      ? MaskCommandType.kVMaskA8WithGA
      : MaskCommandType.kVMaskA8WithoutGA;

  maskCommands[0].initVMask(vMaskCmd, boxI.x0, boxI.x1, maskImpl.pixelData,
      maskData, maskImpl.stride);
  maskCommands[1].initRepeat();

  final FillData fillData = _fillData;
  fillData.initMaskA(
      alpha, boxI.x0, boxI.y0, boxI.x1, boxI.y1, maskCommands, 0);

  final FillFunc fillFunc = dispatchData.fillFunc!;
  fillFunc(workData.ctxData, fillData, fetchData);

  return BLResultCode.kSuccess;
}

int _alignUp(int x, int alignment) => (x + alignment - 1) & ~(alignment - 1);

/// `CommandProcSync::fill_analytic(work_data, dispatch_data, alpha,
/// edge_storage, fill_rule, fetch_data)`.
BLResult fillAnalytic(WorkData workData, DispatchData dispatchData, int alpha,
    EdgeStorage edgeStorage, int fillRule, FetchData fetchData) {
  // Rasterizer options to use - do not change unless you are improving the
  // existing rasterizers.
  const int kRasterizerOptions = AnalyticRasterizer.kOptionBandOffset |
      AnalyticRasterizer.kOptionRecordMinXMaxX;
  const int kBandingOptions =
      kRasterizerOptions | AnalyticRasterizer.kOptionBandingMode;

  // Should have been verified by the caller.
  assert(edgeStorage.boundingBox.y0 < edgeStorage.boundingBox.y1);

  // The port's native band phase (native/nativebands.dart and
  // native/nativesync.dart, opt-in).
  final NativeBandRenderer? bands = NativeBandRenderer.of(workData);
  if (bands != null &&
      bands.recordFillAnalytic(
          alpha, edgeStorage, fillRule, dispatchData, fetchData)) {
    return BLResultCode.kSuccess;
  }
  final BLResult? nativeResult = nativeSyncFillAnalytic(
      workData, dispatchData, alpha, edgeStorage, fillRule, fetchData);
  if (nativeResult != null) return nativeResult;

  // The port's deviation: the bounds of the edges of this fill instead of
  // upstream's bounding box, which accumulates all fills (see
  // `EdgeStorage.fillY0`); the other bands and rows have no edges and no
  // cells, so the pixels are the same.
  if (edgeStorage.isFillEmpty || edgeStorage.fillY0 >= edgeStorage.fillY1) {
    workData.workZone.clear();
    return BLResultCode.kSuccess;
  }

  final int bandHeight = edgeStorage.bandHeight;
  final int bandHeightMask = bandHeight - 1;

  final int yStart = edgeStorage.fillY0 >>> A8Info.kShift;
  final int yEnd = (edgeStorage.fillY1 + A8Info.kMask) >>> A8Info.kShift;

  final int requiredWidth = _alignUp(
      workData.dstSize.w + 1 + kBLPipePixelsPerOneBit, kBLPipePixelsPerOneBit);

  final int bitStride =
      ((requiredWidth ~/ kBLPipePixelsPerOneBit + 63) >> 6) * 8;
  final int cellStride = requiredWidth * 4;

  workData.ensureZeroBuffer();
  final AnalyticCellStorage cellStorage = _cellStorage;
  cellStorage.init(
      workData.zeroBits, 0, bitStride, workData.zeroCells, 0, cellStride);

  AnalyticActiveEdge? active;
  AnalyticActiveEdge? pooled;

  final mem = workData.workZone.mem;
  final bandEdges = edgeStorage.bandEdges;
  int bandId = edgeStorage.bandStartFromFillBounds();
  final int bandEnd = edgeStorage.bandEndFromFillBounds();

  final int dstWidth = workData.dstSize.w;

  final FillFunc fillFunc = dispatchData.fillFunc!;
  final FillData fillData = _fillData;
  fillData.initAnalytic(
      alpha,
      fillRule,
      cellStorage.bits,
      cellStorage.bitPtrTop,
      cellStorage.bitStride,
      cellStorage.cells,
      cellStorage.cellPtrTop,
      cellStorage.cellStride);

  final AnalyticRasterizer ras = _ras;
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

  // The port's addition: JIT pipelines of non-x86 hosts read MSB-first bit
  // words (upstream's `BitOrder::kPrivate` there), so the rasterizer writes
  // them in that order instead of the reference pipelines' LSB-first one.
  final bool bitsMsb =
      dispatchData.nativeFillFunc != 0 && JitPipelineCall.pipelineBitsMsb;
  fillData.bitsMsb = bitsMsb;
  ras.bitsMsb = bitsMsb;

  // `goto` targets into the active edge loop.
  const int kEntryLoop = 0;
  const int kEntryRasterize = 1;
  const int kEntrySaveState = 2;

  do {
    int edges = bandEdges[bandId * 2];
    bandEdges[bandId * 2] = 0;
    bandEdges[bandId * 2 + 1] = 0;

    // `AnalyticActiveEdge<int>** pPrev = &active` - `prev == null` stands
    // for `&active`, otherwise for `&prev->next`.
    AnalyticActiveEdge? prev;
    AnalyticActiveEdge? current = active;

    ras.resetBounds();
    final int e = (bandId + 1) * bandHeight;
    ras.bandEnd = (e < yEnd ? e : yEnd) - 1;

    int entry = kEntryLoop;
    for (;;) {
      while (current != null) {
        if (entry == kEntryLoop) {
          ras.restore(current.state);
          ras.setSignMaskFromBit(current.signBit);
        }

        bool saveState = entry == kEntrySaveState;
        entry = kEntryLoop;

        if (!saveState) {
          // Rasterize:
          for (;;) {
            if (ras.rasterize(kBandingOptions)) {
              // The edge is fully rasterized.
              int pts = current!.cur;
              bool again = false;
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

              final AnalyticActiveEdge old = current;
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

      pooled ??= workData.allocActiveEdge()..next = null;

      bool jumped = false;
      edgesLoop:
      do {
        int pts = edges + EdgeVector.kPts + 2;
        final int end =
            edges + EdgeVector.kPts + EdgeVector.count(mem, edges) * 2;

        final int signBit = EdgeVector.signBit(mem, edges);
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
      final int x1 = _alignUp(ras.cellMaxX + 1, kBLPipePixelsPerOneBit);
      fillData.box.x0 = ras.cellMinX;
      fillData.box.x1 = dstWidth < x1 ? dstWidth : x1;
      fillData.box.y0 = ras.bandOffset;
      fillData.box.y1 = ras.bandEnd + 1;

      fillFunc(workData.ctxData, fillData, fetchData);
    }

    ras.bandOffset = (ras.bandOffset + bandHeight) & ~bandHeightMask;
  } while (++bandId < bandEnd);

  workData.workZone.clear();
  workData.releaseActiveEdges();
  return BLResultCode.kSuccess;
}
