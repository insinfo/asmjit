// Native (JIT) code of the analytic fill: `CommandProcSync::fill_analytic()`
// (blend2d/raster/rendercommandprocsync_p.h) generated with the UJIT. The
// generated function walks the edges of an edge storage band by band,
// rasterizes them with the inline rasterizer of rasteremitter.dart and
// calls the pipeline's `fill_func` (a JIT pipeline, or any C function with
// its signature) for each band - no Dart code runs between the bands.
//
// Edges are in the layout of `EdgeVector<int>` of a 64-bit build with
// links stored as 32-bit word indexes of the edge memory (the layout of
// `EdgeArena` in ../edgestorage.dart: `next` at word 0, `count_and_sign` at
// word 2, points from word 4; index 0 is `nullptr`); the native code
// addresses them as `edge_base + 4 * index`. Active edges are native
// `AnalyticActiveEdge<int>` records ([NativeRasterLayout]) taken from a
// pool given by the caller (`work_zone->alloc()` of upstream).

import 'package:asmjit/asmjit.dart';

import 'rasteremitter.dart';

/// Arguments of the native `fill_analytic()` (a native struct the caller
/// fills).
abstract final class NativeFillAnalyticArgs {
  /// Address of word 0 of the edge memory.
  static const int kEdgeBase = 0;

  /// `EdgeList<int>` of each band as two 32-bit word indexes (first, last;
  /// only `first` is read), as `EdgeStorage.bandEdges` of the port.
  static const int kBandEdges = 8;

  /// Pool of `AnalyticActiveEdge<int>` records: next free record.
  static const int kPoolPtr = 16;

  /// End of the pool.
  static const int kPoolEnd = 24;

  /// `fill_func`.
  static const int kFillFunc = 32;

  /// `&work_data.ctx_data`.
  static const int kCtxData = 40;

  /// `&fill_data` (initialized with `init_analytic()` by the caller; the
  /// box is written for each band).
  static const int kFillData = 48;

  /// `fetch_data`.
  static const int kFetchData = 56;

  /// `cell_storage.bit_ptr_top`.
  static const int kBitPtrTop = 64;

  /// `cell_storage.bit_stride`.
  static const int kBitStride = 72;

  /// `cell_storage.cell_ptr_top`.
  static const int kCellPtrTop = 80;

  /// `cell_storage.cell_stride`.
  static const int kCellStride = 88;

  /// `edge_storage->bandStartFromBBox()`.
  static const int kBandStart = 96;

  /// `edge_storage->bandEndFromBBox()`.
  static const int kBandEnd = 100;

  /// `edge_storage->band_height()`.
  static const int kBandHeight = 104;

  /// `y_start`.
  static const int kYStart = 108;

  /// `y_end`.
  static const int kYEnd = 112;

  /// `dst_width`.
  static const int kDstWidth = 116;

  /// The size of the struct.
  static const int kSize = 120;

  /// Result of the function when the pool of active edges is exhausted
  /// (`BL_ERROR_OUT_OF_MEMORY` of upstream's `work_zone->alloc()`).
  static const int kResultOutOfMemory = 1;
}

/// Offsets of `FillData::Analytic::box` (`BLBoxI`) in a 64-bit build.
const int _kFillBoxX0 = 0;
const int _kFillBoxY0 = 4;
const int _kFillBoxX1 = 8;
const int _kFillBoxY1 = 12;

/// Rasterizer options of the analytic fill (`kRasterizerOptions`).
const int kNativeRasterizerOptions = 0x0008 | 0x0020;

/// `kRasterizerOptions | AnalyticRasterizer::kOptionBandingMode`.
const int kNativeBandingOptions = kNativeRasterizerOptions | 0x0004;

/// Emits the active-edge and new-edge loops shared by the synchronous and
/// the asynchronous analytic fill.
final class AnalyticFillEmitter {
  AnalyticFillEmitter(this.e);

  final RasterizerEmitter e;

  /// Loads the 4 coordinates of the line ending at the point before [pts]
  /// (`pts[-2], pts[-1]`) and prepares it; jumps to [lFalse] when there is
  /// nothing to rasterize.
  void prepareAt(BaseReg pts, Label lFalse) {
    final BaseReg x0 = e.g32('px0');
    final BaseReg y0 = e.g32('py0');
    final BaseReg x1 = e.g32('px1');
    final BaseReg y1 = e.g32('py1');
    e.load32(x0, pts, -16);
    e.load32(y0, pts, -12);
    e.load32(x1, pts, -8);
    e.load32(y1, pts, -4);
    e.emitPrepare(x0, y0, x1, y1, lFalse);
  }

  /// `*pPrev = value` where [prev] is the previous active edge or 0 for
  /// `&active`.
  void storePrev(BaseReg prev, BaseReg active, BaseReg value) {
    final Label lHead = e.newLabel();
    final Label lDone = e.newLabel();
    e.jIf(lHead, UniCondition.cmp_eq(prev, const Imm(0)));
    e.store64(prev, NativeRasterLayout.kActiveNext, value);
    e.jmp(lDone);
    e.bind(lHead);
    e.mov(active, value);
    e.bind(lDone);
  }
}

/// Emits `CommandProcSync::fill_analytic()` as a function
/// `uint32_t f(NativeFillAnalyticArgs* args)` (0 on success).
void emitFillAnalyticSync(UniCompiler uc, FuncNode f) {
  final RasterizerEmitter e = RasterizerEmitter(uc);
  final AnalyticFillEmitter a = AnalyticFillEmitter(e);
  const int kOff = NativeRasterLayout.kActiveNext;

  final BaseReg args = e.g64('args');
  uc.setArg(0, args);

  final BaseReg edgeBase = e.g64('edgeBase');
  final BaseReg bandEdges = e.g64('bandEdges');
  final BaseReg poolPtr = e.g64('poolPtr');
  final BaseReg poolEnd = e.g64('poolEnd');
  final BaseReg bandId = e.g32('bandId');
  final BaseReg bandIdEnd = e.g32('bandIdEnd');
  final BaseReg bandHeight = e.g32('bandHeight');
  final BaseReg yEnd = e.g32('yEnd');
  final BaseReg dstWidth = e.g32('dstWidth');

  e.load64(edgeBase, args, NativeFillAnalyticArgs.kEdgeBase);
  e.load64(bandEdges, args, NativeFillAnalyticArgs.kBandEdges);
  e.load64(poolPtr, args, NativeFillAnalyticArgs.kPoolPtr);
  e.load64(poolEnd, args, NativeFillAnalyticArgs.kPoolEnd);
  e.load64(e.bitPtrTop, args, NativeFillAnalyticArgs.kBitPtrTop);
  e.load64(e.bitStride, args, NativeFillAnalyticArgs.kBitStride);
  e.load64(e.cellPtrTop, args, NativeFillAnalyticArgs.kCellPtrTop);
  e.load64(e.cellStride, args, NativeFillAnalyticArgs.kCellStride);
  e.load32(bandId, args, NativeFillAnalyticArgs.kBandStart);
  e.load32(bandIdEnd, args, NativeFillAnalyticArgs.kBandEnd);
  e.load32(bandHeight, args, NativeFillAnalyticArgs.kBandHeight);
  e.load32(yEnd, args, NativeFillAnalyticArgs.kYEnd);
  e.load32(dstWidth, args, NativeFillAnalyticArgs.kDstWidth);

  // ras.init(...); ras._band_offset = y_start;
  for (final BaseReg r in <BaseReg>[
    e.xErr, e.yErr, e.xDlt, e.yDlt, e.xRem, e.yRem, e.xLift, e.yLift, //
    e.flags, e.signMask
  ]) {
    e.mov(r, const Imm(0));
  }
  e.load32(e.bandOffset, args, NativeFillAnalyticArgs.kYStart);

  final BaseReg active = e.g64('active');
  final BaseReg pooled = e.g64('pooled');
  final BaseReg current = e.g64('current');
  final BaseReg prev = e.g64('prev');
  final BaseReg edges = e.g64('edges');
  final BaseReg pts = e.g64('pts');
  final BaseReg end = e.g64('end');
  final BaseReg signBit = e.g32('signBit');
  final BaseReg t32 = e.g32('t32');
  final BaseReg t64 = e.g64('t64');
  final BaseReg result = e.g32('result');
  e.mov(active, const Imm(0));
  e.mov(pooled, const Imm(0));
  e.mov(result, const Imm(0));

  final Label lBand = e.newLabel();
  final Label lActiveLoop = e.newLabel();
  final Label lActiveDone = e.newLabel();
  final Label lRasterize = e.newLabel();
  final Label lEdgeDone = e.newLabel();
  final Label lSaveState = e.newLabel();
  final Label lNoEdges = e.newLabel();
  final Label lReturn = e.newLabel();

  e.bind(lBand);
  {
    // EdgeVector<int>* edges = band_edges[band_id].first();
    final BaseReg bi = e.zext(bandId, 'bi');
    final BaseReg bePtr = e.addr(bandEdges, bi, 8);
    e.load32(t32, bePtr);
    e.edgeAddress(edges, t32, edgeBase);

    // pPrev = &active; current = *pPrev;
    e.mov(prev, const Imm(0));
    e.mov(current, active);

    // ras.reset_bounds(); ras._band_end = min((band_id + 1) * bh, y_end) - 1;
    e.resetBounds();
    e.add(t32, bandId, const Imm(1));
    e.mul(t32, t32, bandHeight);
    e.umin(t32, t32, yEnd);
    e.sub(e.bandEnd, t32, const Imm(1));
  }

  // while (current) { ... }
  e.bind(lActiveLoop);
  e.jIf(lActiveDone, UniCondition.cmp_eq(current, const Imm(0)));
  e.restoreState(current, NativeRasterLayout.kActiveState);
  e.load32(signBit, current, NativeRasterLayout.kActiveSignBit);
  e.setSignMaskFromBit(signBit);

  e.bind(lRasterize);
  e.emitRasterize(kNativeBandingOptions, lEdgeDone, lSaveState);

  // The edge is fully rasterized.
  e.bind(lEdgeDone);
  {
    final Label lPts = e.newLabel();
    final Label lPtsDone = e.newLabel();
    e.load64(pts, current, NativeRasterLayout.kActiveCur);
    e.load64(end, current, NativeRasterLayout.kActiveEnd);
    e.bind(lPts);
    e.jIf(lPtsDone, UniCondition.cmp_eq(pts, end));
    e.add(pts, pts, const Imm(8));
    a.prepareAt(pts, lPts);
    e.store64(current, NativeRasterLayout.kActiveCur, pts);
    e.jIf(lRasterize, UniCondition.ucmp_le(e.ey0, e.bandEnd));
    e.jmp(lSaveState);

    e.bind(lPtsDone);
    // old = current; current = current->next; old->next = pooled; pooled = old;
    e.mov(t64, current);
    e.load64(current, current, kOff);
    e.store64(t64, kOff, pooled);
    e.mov(pooled, t64);
    e.jmp(lActiveLoop);
  }

  // The edge is not fully rasterized and crosses the band.
  e.bind(lSaveState);
  e.saveState(current, NativeRasterLayout.kActiveState);
  a.storePrev(prev, active, current);
  e.mov(prev, current);
  e.load64(current, current, kOff);
  e.jmp(lActiveLoop);

  e.bind(lActiveDone);
  e.jIf(lNoEdges, UniCondition.cmp_eq(edges, const Imm(0)));
  {
    final Label lHavePooled = e.newLabel();
    e.jIf(lHavePooled, UniCondition.cmp_ne(pooled, const Imm(0)));
    e.add(t64, poolPtr, const Imm(NativeRasterLayout.kActiveEdgeSize));
    final Label lAlloc = e.newLabel();
    e.jIf(lAlloc, UniCondition.ucmp_le(t64, poolEnd));
    e.mov(result, const Imm(NativeFillAnalyticArgs.kResultOutOfMemory));
    e.jmp(lReturn);
    e.bind(lAlloc);
    e.mov(pooled, poolPtr);
    e.mov(poolPtr, t64);
    e.mov(t64, const Imm(0));
    e.store64(pooled, kOff, t64);
    e.bind(lHavePooled);

    final Label lEdgeVec = e.newLabel();
    final Label lPtsCont = e.newLabel();
    final Label lPts = e.newLabel();
    final Label lLong = e.newLabel();
    e.bind(lEdgeVec);
    // pts = edges->pts + 1; end = edges->pts + edges->count();
    e.load32(t32, edges, 8);
    e.and_(signBit, t32, const Imm(1));
    e.shr(t32, t32, const Imm(1));
    e.add(pts, edges, const Imm(16 + 8));
    e.uc.addExt(end, edges, e.zext(t32), 8);
    e.add(end, end, const Imm(16));
    e.setSignMaskFromBit(signBit);
    // edges = edges->next;
    e.load32(t32, edges, 0);
    e.edgeAddress(edges, t32, edgeBase);

    e.bind(lPts);
    e.add(pts, pts, const Imm(8));
    a.prepareAt(pts, lPtsCont);
    e.jIf(lLong, UniCondition.ucmp_gt(e.ey1, e.bandEnd));
    e.emitRasterize(kNativeRasterizerOptions, lPtsCont, lPtsCont);

    e.bind(lLong);
    // current = pooled; pooled = current->next; ...
    e.mov(current, pooled);
    e.load64(pooled, current, kOff);
    e.store32(current, NativeRasterLayout.kActiveSignBit, signBit);
    e.store64(current, NativeRasterLayout.kActiveCur, pts);
    e.store64(current, NativeRasterLayout.kActiveEnd, end);
    e.mov(t64, const Imm(0));
    e.store64(current, kOff, t64);
    e.jIf(lRasterize, UniCondition.ucmp_le(e.ey0, e.bandEnd));
    e.jmp(lSaveState);

    e.bind(lPtsCont);
    e.jIf(lPts, UniCondition.cmp_ne(pts, end));
    e.jIf(lEdgeVec, UniCondition.cmp_ne(edges, const Imm(0)));
  }
  e.bind(lNoEdges);

  // *pPrev = nullptr;
  e.mov(t64, const Imm(0));
  a.storePrev(prev, active, t64);

  {
    final Label lNoBounds = e.newLabel();
    e.jIf(lNoBounds, UniCondition.ucmp_gt(e.cellMinX, e.cellMaxX));
    final BaseReg fillData = e.g64('fillData');
    e.load64(fillData, args, NativeFillAnalyticArgs.kFillData);
    // x1 = min(dst_width, align_up(_cellMaxX + 1, 4)).
    e.add(t32, e.cellMaxX, const Imm(4));
    e.and_(t32, t32, const Imm(0xFFFFFFFC));
    e.umin(t32, t32, dstWidth);
    e.store32(fillData, _kFillBoxX0, e.cellMinX);
    e.store32(fillData, _kFillBoxX1, t32);
    e.store32(fillData, _kFillBoxY0, e.bandOffset);
    e.add(t32, e.bandEnd, const Imm(1));
    e.store32(fillData, _kFillBoxY1, t32);

    final BaseReg fn = e.g64('fillFunc');
    final BaseReg ctx = e.g64('ctxData');
    final BaseReg fetch = e.g64('fetchData');
    e.load64(fn, args, NativeFillAnalyticArgs.kFillFunc);
    e.load64(ctx, args, NativeFillAnalyticArgs.kCtxData);
    e.load64(fetch, args, NativeFillAnalyticArgs.kFetchData);
    e.callPtrArgs(fn, <BaseReg>[ctx, fillData, fetch]);
    e.bind(lNoBounds);
  }

  // ras._band_offset = (ras._band_offset + band_height) & ~band_height_mask;
  e.add(e.bandOffset, e.bandOffset, bandHeight);
  e.sub(t32, bandHeight, const Imm(1));
  e.xor_(t32, t32, const Imm(0xFFFFFFFF));
  e.and_(e.bandOffset, e.bandOffset, t32);

  e.add(bandId, bandId, const Imm(1));
  e.jIf(lBand, UniCondition.ucmp_lt(bandId, bandIdEnd));

  e.bind(lReturn);
  e.store64(args, NativeFillAnalyticArgs.kPoolPtr, poolPtr);
  uc.ret(<Operand>[result]);
}
