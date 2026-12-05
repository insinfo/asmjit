// The native analytic fill in the synchronous rendering context: when the
// pipeline of a command is a JIT pipeline, `CommandProcSync::fill_analytic()`
// runs as generated code (bandemitter.dart) that rasterizes every band and
// calls the pipeline directly - the "native band phase, one thread" of
// doc/design_multithread.md (phase 3), usable without any worker.
//
// It is opt-in ([NativeBandConfig.syncAnalyticFill]) and falls back to the
// Dart path when the host has no native band support, the pipeline isn't a
// JIT pipeline or the destination pixels aren't native memory.

import 'dart:ffi';
import 'dart:typed_data';

import '../../core/geometry.dart';
import '../../core/result.dart';
import '../../pipeline/jit/jit.dart' show JitPipelineCall, PipeLayout;
import '../../pipeline/pipedefs.dart';
import '../../support/nativememory.dart';
import '../edgestorage.dart';
import '../workdata.dart';
import 'nativefill.dart';

/// Switches of the native band phase (the port's addition).
abstract final class NativeBandConfig {
  /// Whether the synchronous context runs analytic fills of JIT pipelines
  /// with the generated rasterizer and band loop.
  static bool syncAnalyticFill = false;
}

final NativeScratch _fillData = NativeScratch();

int _alignUp(int x, int alignment) => (x + alignment - 1) & ~(alignment - 1);

/// `CommandProcSync::fill_analytic()` in native code, or null when the
/// native path can't be used (the caller runs the Dart one).
BLResult? nativeSyncFillAnalytic(WorkData workData, DispatchData dispatchData,
    int alpha, EdgeStorage edgeStorage, int fillRule, FetchData fetchData) {
  if (!NativeBandConfig.syncAnalyticFill ||
      dispatchData.nativeFillFunc == 0 ||
      dispatchData.fetchFunc != null) {
    return null;
  }
  final NativeAnalyticFill? nf = NativeAnalyticFill.instance;
  if (nf == null) return null;

  workData.ensureZeroBuffer();
  final int bits = NativeMemory.addressOf(workData.zeroBits);
  final int cells = NativeMemory.addressOf(workData.zeroCells);
  if (bits == 0 || cells == 0) return null;

  final (int, int)? data = JitPipelineCall.nativeContextAndFetch(
      workData.ctxData, fetchData, dispatchData.nativeSignature);
  if (data == null) return null;

  final int dstWidth = workData.dstSize.w;
  final int requiredWidth =
      _alignUp(dstWidth + 1 + kBLPipePixelsPerOneBit, kBLPipePixelsPerOneBit);
  final int bitStride =
      ((requiredWidth ~/ kBLPipePixelsPerOneBit + 63) >> 6) * 8;
  final int cellStride = requiredWidth * 4;

  // `fill_data.init_analytic(alpha, fill_rule, ...)`.
  final PipeLayout layout = PipeLayout.p64;
  final int fill = _fillData.ensure(layout.fillDataSize, zero: true);
  final ByteData fd = ByteData.sublistView(
      Pointer<Uint8>.fromAddress(fill).asTypedList(layout.fillDataSize));
  fd.setUint32(layout.fill('analytic.alpha'), alpha, Endian.host);
  fd.setUint32(
      layout.fill('analytic.fill_rule_mask'),
      fillRule == BLFillRule.kNonZero
          ? FillRuleMask.kNonZeroMask
          : FillRuleMask.kEvenOddMask,
      Endian.host);
  fd.setUint64(layout.fill('analytic.bit_top_ptr'), bits, Endian.host);
  fd.setUint64(layout.fill('analytic.bit_stride'), bitStride, Endian.host);
  fd.setUint64(layout.fill('analytic.cell_top_ptr'), cells, Endian.host);
  fd.setUint64(layout.fill('analytic.cell_stride'), cellStride, Endian.host);

  final int r = nf.run(
      zone: workData.workZone,
      storage: edgeStorage,
      fillFunc: dispatchData.nativeFillFunc,
      ctxData: data.$1,
      fillData: fill,
      fetchData: data.$2,
      bits: bits,
      bitStride: bitStride,
      cells: cells,
      cellStride: cellStride,
      dstWidth: dstWidth);

  workData.workZone.clear();
  workData.releaseActiveEdges();
  return r == 0 ? BLResultCode.kSuccess : BLResultCode.kErrorOutOfMemory;
}
