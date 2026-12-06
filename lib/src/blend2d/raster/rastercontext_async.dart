// Port of the asynchronous rendering parts of blend2d/raster/rastercontext.cpp
// (the `kRM == kAsync` instantiations of the render call templates, the
// render batch, shared states, jobs and the enqueue machinery).
//
// Upstream instantiates the frontends twice (`raster_impl_virt_sync` and
// `raster_impl_virt_async`); the port keeps one virtual table and the
// internal render functions dispatch on `is_sync()` (the resolve functions
// handle `kMTFullOrExhausted` in both modes - the flag is never set in
// synchronous mode, so this is upstream's sync behavior there).
//
// Port-specific behavior is documented in doc/design_multithread.md and in
// the files it refers to: commands, jobs and states in native memory
// (mtlayout.dart), native fetch data (mtfetchdata.dart), text edges built
// by the user thread (renderjob.dart), the edge region (edgestorage.dart).

part of 'rastercontext.dart';

// bl::RasterEngine - ContextImpl - Internals - Async - Render Batch
// =================================================================

/// `release_batch_fetch_data()`.
void _releaseBatchFetchData(BLRasterContextImpl ctxImpl, int queue) {
  final WorkerManager mgr = ctxImpl.workerMgr!;
  while (queue != 0) {
    final int commandData = queue + RenderCommandQueueLayout.kData;
    for (int i = 0; i < kRenderQueueCapacity ~/ 64; i++) {
      int bits = NativeMem.u64(
          queue + RenderCommandQueueLayout.kFetchDataMarks + i * 8);
      while (bits != 0) {
        final int lowBit = bits & -bits;
        final int bitIndex = lowBit < 0 ? 63 : lowBit.bitLength - 1;
        bits &= bits - 1;

        final int command =
            commandData + (i * 64 + bitIndex) * RenderCommandLayout.kSize;
        final int flags = NativeMem.u8(command + RenderCommandLayout.kFlags);

        if ((flags & RenderCommandFlags.kRetainsStyleFetchData) != 0) {
          final int rec = NativeMem.u64(command + RenderCommandLayout.kSource) -
              RenderFetchDataLayout.kPipelineData;
          mgr.fetchDataHandles[
                  NativeMem.u32(rec + RenderFetchDataLayout.kHandle)]
              .release(ctxImpl);
        }

        if ((flags & RenderCommandFlags.kRetainsMaskImageData) != 0) {
          final int info =
              NativeMem.u64(command + RenderCommandLayout.kBoxMaskAMaskImage);
          ImageInternal.releaseImplMaybe(
              mgr.maskHandles[NativeMem.u32(info + MaskInfoLayout.kHandle)]);
        }
      }
    }
    queue = NativeMem.u64(queue + RenderCommandQueueLayout.kNext);
  }
}

/// `flush_render_batch()`.
BLResult _flushRenderBatch(BLRasterContextImpl ctxImpl) {
  final WorkerManager mgr = ctxImpl.workerMgr!;
  if (mgr.hasPendingCommands) {
    mgr.finalizeBatch();
    if (mgr.nativeBands != null) return _flushRenderBatchNative(ctxImpl);

    final WorkerSynchronization synchronization = mgr.synchronization;
    final int batch = mgr.currentBatch;
    final int threadCount = mgr.threadCount;

    if (threadCount != 0) {
      final BLImageData dst = ctxImpl.dstData;
      final Uint8List data = dst.pixelData!;
      final BLPointI origin = ctxImpl.syncWorkData.ctxData.pixelOrigin;
      final int dstBase = NativeMemory.addressOf(data);
      for (int i = 0; i < threadCount; i++) {
        mgr.initSlotBatch(i, batch);
        mgr.initSlotContextData(
            i,
            dstBase,
            data.length,
            dst.pixelOffset,
            dst.stride,
            dst.size.w,
            dst.size.h,
            dst.format,
            dst.flags,
            origin.x,
            origin.y);
      }
    }

    // Just to make sure that all the changes are visible to the threads.
    synchronization.beforeStart(
        threadCount, NativeMem.u32(batch + RenderBatchLayout.kJobCount) > 0);

    for (int i = 0; i < threadCount; i++) {
      mgr.workerThreads[i]!.run(rasterWorkerThreadEntry, mgr.slot(i));
    }

    // User thread acts as a worker too.
    {
      synchronization.threadStarted();

      final WorkData workData = ctxImpl.syncWorkData;
      final BLBox clipBoxD = workData.edgeBuilder.clipBoxD.copy();

      final WorkerContext worker0 = ctxImpl._worker0!;
      worker0.chaos = BLRasterMtDebug.chaosSeed;
      processWorkData(worker0, batch);
      workData.edgeBuilder.setClipBox(clipBoxD);
    }

    if (threadCount != 0) {
      synchronization.waitForThreadsToFinish();
      ctxImpl.syncWorkData.accumulateErrorFlag(BLAtomic.load32Acquire(
          batch + RenderBatchLayout.kAccumulatedErrorFlags));
    }

    _releaseBatchFetchData(
        ctxImpl, NativeMem.u64(batch + RenderBatchLayout.kCommandListFirst));
    mgr.fetchDataHandles.clear();
    mgr.maskHandles.clear();

    mgr.allocator.clear();
    mgr.initFirstBatch();

    ctxImpl.syncWorkData.startOver();
    ctxImpl.contextFlags &= ~ContextFlags.kSharedStateAllFlags;
    ctxImpl.sharedFillState = 0;
    ctxImpl.sharedStrokeState = 0;
  }

  return BLResultCode.kSuccess;
}

/// `flush_render_batch()` of mode B (doc/design_multithread.md, variant
/// B1): the user thread processes all jobs (the job phase with one worker),
/// then the generated band phase runs on the user thread and on the native
/// threads (raster/native/nativebands.dart). The batch must be finalized.
BLResult _flushRenderBatchNative(BLRasterContextImpl ctxImpl) {
  final WorkerManager mgr = ctxImpl.workerMgr!;
  final int batch = mgr.currentBatch;
  final WorkData workData = ctxImpl.syncWorkData;

  // Phase 1 - jobs, by the user thread.
  mgr.synchronization
      .beforeStart(0, NativeMem.u32(batch + RenderBatchLayout.kJobCount) > 0);
  final BLBox clipBoxD = workData.edgeBuilder.clipBoxD.copy();
  final WorkerContext worker0 = ctxImpl._worker0!;
  worker0.chaos = BLRasterMtDebug.chaosSeed;
  processJobsOnly(worker0, batch);
  workData.edgeBuilder.setClipBox(clipBoxD);

  // Phase 2 - bands.
  final int errorFlags = mgr.nativeBands!.run(
      batch: batch,
      bandHeight: workData.bandHeight,
      quantizationShiftAA: workData.commandQuantizationShiftAA,
      ctxData: workData.ctxData,
      edgeBase: mgr.region!.address,
      vectorCount: _countEdgeVectors(batch, workData.workZone.mem),
      bits0: workData.zeroBits,
      cells0: workData.zeroCells);
  workData.accumulateErrorFlag(errorFlags);

  _releaseBatchFetchData(
      ctxImpl, NativeMem.u64(batch + RenderBatchLayout.kCommandListFirst));
  mgr.fetchDataHandles.clear();
  mgr.maskHandles.clear();

  mgr.allocator.clear();
  mgr.initFirstBatch();

  workData.startOver();
  ctxImpl.contextFlags &= ~ContextFlags.kSharedStateAllFlags;
  ctxImpl.sharedFillState = 0;
  ctxImpl.sharedStrokeState = 0;
  return BLResultCode.kSuccess;
}

/// The number of edge vectors of the analytic commands of [batch] (it
/// bounds the active edges of a worker of the native band phase).
int _countEdgeVectors(int batch, Int32List mem) {
  int n = 0;
  int q = NativeMem.u64(batch + RenderBatchLayout.kCommandListFirst);
  while (q != 0) {
    final int size = NativeMem.u64(q + RenderCommandQueueLayout.kSize);
    for (int i = 0; i < size; i++) {
      final int cmd =
          q + RenderCommandQueueLayout.kData + i * RenderCommandLayout.kSize;
      if (NativeMem.u8(cmd + RenderCommandLayout.kType) !=
          RenderCommandType.kFillAnalytic) {
        continue;
      }
      for (int e = NativeMem.u64(cmd + RenderCommandLayout.kAnalyticEdges);
          e != 0;
          e = EdgeVector.next(mem, e)) {
        n++;
      }
    }
    q = NativeMem.u64(q + RenderCommandQueueLayout.kNext);
  }
  return n;
}

// bl::RasterEngine - ContextImpl - Internals - Render Call - Data Allocation
// ==========================================================================

/// `mark_queue_full_or_exhausted()`.
@pragma('vm:prefer-inline')
void _markQueueFullOrExhausted(BLRasterContextImpl ctxImpl, bool flag) {
  if (flag) ctxImpl.contextFlags |= ContextFlags.kMTFullOrExhausted;
}

/// Whether the user thread's slice of the edge region is more than 75%
/// used (the port's back-pressure, doc/design_multithread.md
/// "Back-pressure": a flush releases it).
bool _isEdgeSliceFull(BLRasterContextImpl ctxImpl) {
  final EdgeArena arena = ctxImpl.syncWorkData.workZone;
  return arena.sliceUsedWords * 4 > arena.sliceWords * 3;
}

/// `advance_fetch_ptr()`.
void _advanceFetchPtr(BLRasterContextImpl ctxImpl) {
  final WorkerManager mgr = ctxImpl.workerMgr!;
  mgr.advanceFetchDataPool();
  _markQueueFullOrExhausted(ctxImpl, mgr.isFetchDataPoolExhausted);
}

/// `handle_queues_full_or_pools_exhausted()` - called when a command/job
/// queue is full or when pool(s) get exhausted.
///
/// The purpose of this function is to make sure that ALL queues are not
/// full and that no pools are exhausted, because the dispatching relies on
/// the availability of these resources.
BLResult _handleQueuesFullOrPoolsExhausted(BLRasterContextImpl ctxImpl) {
  // Should only be called when we know at that least one queue / buffer
  // needs refill.
  assert((ctxImpl.contextFlags & ContextFlags.kMTFullOrExhausted) != 0);

  final WorkerManager mgr = ctxImpl.workerMgr!;

  if (mgr.isCommandQueueFull) {
    mgr.beforeGrowCommandQueue();
    if (mgr.isBatchFull) {
      final BLResult r = _flushRenderBatch(ctxImpl);
      if (r != BLResultCode.kSuccess) return r;
      // NOTE: After a successful flush the queues and pools should already
      // be allocated.
      ctxImpl.contextFlags &= ~ContextFlags.kMTFullOrExhausted;
      return BLResultCode.kSuccess;
    }

    final BLResult r = mgr.growCommandQueue();
    if (r != BLResultCode.kSuccess) return r;
  }

  // The port's addition: flush when the edge slice of the user thread fills
  // up (doesn't change what is rendered, only when it's rendered).
  if (_isEdgeSliceFull(ctxImpl)) {
    final BLResult r = _flushRenderBatch(ctxImpl);
    if (r != BLResultCode.kSuccess) return r;
    ctxImpl.contextFlags &= ~ContextFlags.kMTFullOrExhausted;
    return BLResultCode.kSuccess;
  }

  if (mgr.isJobQueueFull) {
    final BLResult r = mgr.growJobQueue();
    if (r != BLResultCode.kSuccess) return r;
  }

  if (mgr.isFetchDataPoolExhausted) mgr.preallocateFetchDataPool();

  if (mgr.isSharedDataPoolExhausted) {
    final BLResult r = mgr.preallocateSharedDataPool();
    if (r != BLResultCode.kSuccess) return r;
  }

  ctxImpl.contextFlags &= ~ContextFlags.kMTFullOrExhausted;
  return BLResultCode.kSuccess;
}

/// The part of `BL_CONTEXT_RESOLVE_GENERIC_OP()` that handles full queues
/// and exhausted pools: [resolvedFlags] are the flags resolved with
/// `kMTFullOrExhausted`; returns the flags without it (the render call
/// bails out if they are `kNoOperation` or higher).
int _resolveGenericFlags(BLRasterContextImpl ctxImpl, int resolvedFlags) {
  if (resolvedFlags >= ContextFlags.kNoOperation) {
    if ((resolvedFlags & ContextFlags.kMTFullOrExhausted) == 0) {
      return resolvedFlags;
    }

    _handleQueuesFullOrPoolsExhaustedOrThrow(ctxImpl);
    resolvedFlags &= ~ContextFlags.kMTFullOrExhausted;
  }
  return resolvedFlags;
}

/// [_handleQueuesFullOrPoolsExhausted] that throws on failure (it can only
/// fail when native memory can't be allocated, which Dart reports by
/// throwing anyway).
void _handleQueuesFullOrPoolsExhaustedOrThrow(BLRasterContextImpl ctxImpl) {
  final BLResult r = _handleQueuesFullOrPoolsExhausted(ctxImpl);
  if (r != BLResultCode.kSuccess) {
    throw StateError(
        'rendering context: out of memory (0x${r.toRadixString(16)})');
  }
}

/// `finalize_explicit_op<kAsync>()` - [result] is the render call's result.
BLResult _finalizeExplicitOp(BLRasterContextImpl ctxImpl, BLResult result) {
  final RenderFetchData? fetchData = ctxImpl._explicitFetchData;
  if (fetchData == null) return result;
  ctxImpl._explicitFetchData = null;

  // The reference count of FetchData is always incremented when a command
  // using it is enqueued. Initially it's zero, so check for one.
  if (fetchData.refCount == 1) {
    ObjectInternal.retainInstance(fetchData.style);
    _advanceFetchPtr(ctxImpl);
  }
  return result;
}

/// The fetch data of a blit (`RenderFetchDataStorage<kRM>`).
RenderFetchData _blitFetchData(BLRasterContextImpl ctxImpl) {
  if (ctxImpl.isSync) return ctxImpl._syncFetchData;
  final RenderFetchData fetchData = ctxImpl.workerMgr!.fetchDataPoolCurrent;
  fetchData.initHeader(0);
  ctxImpl._explicitFetchData = fetchData;
  return fetchData;
}

// bl::RasterEngine - ContextImpl - Internals - Async - Dispatch Data
// =================================================================

/// `ensure_fetch_and_dispatch_data(ctx_impl, signature, fetch_data,
/// command->pipe_dispatch_data())` - stores the address of the JIT pipeline
/// (0 with the static runtime) to the command at [command] and the
/// signature to its queue.
BLResult _ensureCommandDispatchData(BLRasterContextImpl ctxImpl, int signature,
    RenderFetchDataHeader fetchData, int command) {
  final BLResult r = _ensureFetchAndDispatchData(
      ctxImpl, signature, fetchData, ctxImpl._dispatchData);
  if (r != BLResultCode.kSuccess) return r;

  final int resolved = signature & ~Signature.kMaskPendingFlag & 0xFFFFFFFF;
  int fillFunc = 0;
  final PipeRuntime? runtime = ctxImpl.pipeProvider.runtime;
  if (runtime is PipeDynamicRuntime) {
    if (resolved == ctxImpl._lastJitSignature) {
      fillFunc = ctxImpl._lastJitAddress;
    } else {
      fillFunc = runtime.fillFunc(resolved)?.address ?? 0;
      ctxImpl._lastJitSignature = resolved;
      ctxImpl._lastJitAddress = fillFunc;
    }
  }
  NativeMem.setU64(command + RenderCommandLayout.kFillFunc, fillFunc);
  NativeMem.setU64(command + RenderCommandLayout.kFetchFunc, 0);
  ctxImpl.workerMgr!.initSignature(resolved);
  return BLResultCode.kSuccess;
}

/// `RenderCommand::init_command(alpha)`.
@pragma('vm:prefer-inline')
void _initCommand(int command, int alpha) {
  NativeMem.setU32(command + RenderCommandLayout.kAlpha, alpha);
  NativeMem.setU8(command + RenderCommandLayout.kType, RenderCommandType.kNone);
  NativeMem.setU8(
      command + RenderCommandLayout.kFlags, RenderCommandFlags.kNoFlags);
  NativeMem.setU16(command + RenderCommandLayout.kReserved, 0);
}

void _initCommandBox(int command, int type, int x0, int y0, int x1, int y1) {
  NativeMem.setU64(command + RenderCommandLayout.kBoxMaskFetchData, 0);
  NativeMem.setI32(command + RenderCommandLayout.kBoxI, x0);
  NativeMem.setI32(command + RenderCommandLayout.kBoxI + 4, y0);
  NativeMem.setI32(command + RenderCommandLayout.kBoxI + 8, x1);
  NativeMem.setI32(command + RenderCommandLayout.kBoxI + 12, y1);
  NativeMem.setU8(command + RenderCommandLayout.kType, type);
}

/// `RenderCommand::init_fill_analytic(edges, fixed_y0, fill_rule)`.
void _initCommandAnalytic(int command, int edges, int fixedY0, int fillRule) {
  NativeMem.setU64(command + RenderCommandLayout.kAnalyticMaskFetchData, 0);
  NativeMem.setU64(command + RenderCommandLayout.kAnalyticEdges, edges);
  NativeMem.setI32(command + RenderCommandLayout.kAnalyticFixedY0, fixedY0);
  NativeMem.setU32(command + RenderCommandLayout.kAnalyticFillRule, fillRule);
  NativeMem.setU8(
      command + RenderCommandLayout.kType, RenderCommandType.kFillAnalytic);
}

// bl::RasterEngine - ContextImpl - Internals - Asynchronous Rendering - Shared State
// ==================================================================================

/// `get_shared_fill_state()`.
int _getSharedFillState(BLRasterContextImpl ctxImpl) {
  int sharedFillState = ctxImpl.sharedFillState;

  if ((ctxImpl.contextFlags & ContextFlags.kSharedStateFill) == 0) {
    final WorkerManager mgr = ctxImpl.workerMgr!;
    sharedFillState =
        mgr.allocateFromSharedDataPool(SharedStateLayout.kFillStateSize);
    writeSharedFillState(sharedFillState, ctxImpl.finalClipBoxFixedD,
        ctxImpl.finalTransformFixed, ctxImpl.internalState.toleranceFixedD);

    ctxImpl.sharedFillState = sharedFillState;
    ctxImpl.contextFlags |= ContextFlags.kSharedStateFill;
    _markQueueFullOrExhausted(ctxImpl, mgr.isSharedDataPoolExhausted);
  }

  return sharedFillState;
}

/// `get_shared_stroke_state()`.
int _getSharedStrokeState(BLRasterContextImpl ctxImpl) {
  int sharedStrokeState = ctxImpl.sharedStrokeState;

  final int transformOrder = ctxImpl.strokeOptions.transformOrder;
  final int sharedFlags = transformOrder == BLStrokeTransformOrder.kAfter
      ? ContextFlags.kSharedStateStrokeBase
      : ContextFlags.kSharedStateStrokeBase |
          ContextFlags.kSharedStateStrokeExt;

  if ((ctxImpl.contextFlags & sharedFlags) != sharedFlags) {
    final WorkerManager mgr = ctxImpl.workerMgr!;
    final int stateSize = transformOrder == BLStrokeTransformOrder.kAfter
        ? SharedStateLayout.kBaseStrokeStateSize
        : SharedStateLayout.kExtendedStrokeStateSize;
    sharedStrokeState = mgr.allocateFromSharedDataPool(stateSize);

    writeSharedBaseStrokeState(
        sharedStrokeState, ctxImpl.strokeOptions, ctxImpl.approximationOptions);

    if (transformOrder != BLStrokeTransformOrder.kAfter) {
      writeSharedExtendedStrokeState(
          sharedStrokeState, ctxImpl.userTransform, ctxImpl.metaTransformFixed);
    }

    ctxImpl.sharedStrokeState = sharedStrokeState;
    ctxImpl.contextFlags |= sharedFlags;
    _markQueueFullOrExhausted(ctxImpl, mgr.isSharedDataPoolExhausted);
  }

  return sharedStrokeState;
}

// bl::RasterEngine - ContextImpl - Internals - Asynchronous Rendering - Enqueue
// =============================================================================

/// `enqueue_command()` - the command finalizer of upstream is applied by
/// the caller before (the analytic state slot, the job) or after (the
/// retained mask) this call.
BLResult _enqueueCommand(BLRasterContextImpl ctxImpl, int command, int qy0,
    RenderFetchDataHeader fetchData) {
  final WorkerManager mgr = ctxImpl.workerMgr!;

  if (fetchData.isSolid) {
    NativeMem.setU64(command + RenderCommandLayout.kSource,
        fetchData.pipelineData.solid.prgb64);
  } else {
    final RenderFetchData fd = fetchData as RenderFetchData;
    final int batchId = mgr.currentBatchId;
    final int fdRetain = fd.batchId != batchId ? 1 : 0;

    if (fdRetain != 0) {
      // The first use of the fetch data in this batch: write its native copy.
      final int rec = writeNativeFetchData(
          mgr.allocator, fd, batchId, mgr.addFetchDataHandle(fd));
      if (rec == 0) return blMakeError(BLResultCode.kErrorOutOfMemory);
      fd.nativeAddress = rec;
    }

    fd.batchId = batchId;
    fd.retain(fdRetain);

    final int flags = (fdRetain << 5) | RenderCommandFlags.kHasStyleFetchData;
    NativeMem.setU8(command + RenderCommandLayout.kFlags,
        NativeMem.u8(command + RenderCommandLayout.kFlags) | flags);
    NativeMem.setU64(command + RenderCommandLayout.kSource,
        fd.nativeAddress + RenderFetchDataLayout.kPipelineData);

    mgr.markFetchData(fdRetain);
  }

  mgr.initQuantizedY0(qy0);
  mgr.advanceCommand();
  _markQueueFullOrExhausted(ctxImpl, mgr.isCommandQueueFull);

  return BLResultCode.kSuccess;
}

/// `enqueue_command_with_fill_job()` / `enqueue_command_with_stroke_job()`
/// of a geometry job: [path] or the simple geometry [shape] of [shapeType].
BLResult _enqueueCommandWithGeometryJob(
    BLRasterContextImpl ctxImpl,
    int signature,
    RenderFetchDataHeader fetchData,
    bool stroke,
    BLPoint originFixed,
    BLPath? path,
    int shapeType,
    Object? shape) {
  const int kNoCoord = kInvalidQuantizedCoordinate;

  final WorkerManager mgr = ctxImpl.workerMgr!;
  final int command = mgr.currentCommand;

  BLResult r =
      _ensureCommandDispatchData(ctxImpl, signature, fetchData, command);
  if (r != BLResultCode.kSuccess) return r;

  // `new_fill_job()` / `new_stroke_job()`.
  final int payloadSize = path != null
      ? renderJobPathDataSize(path)
      : geometryTypeSizeTable[shapeType];
  final int job = mgr.allocator.alloc(
      (RenderJobLayout.kGeometryData +
              payloadSize +
              WorkerManager.kAllocatorAlignment -
              1) &
          ~(WorkerManager.kAllocatorAlignment - 1),
      WorkerManager.kAllocatorAlignment);
  if (job == 0) return blMakeError(BLResultCode.kErrorOutOfMemory);

  final int sharedFillState = _getSharedFillState(ctxImpl);
  final int sharedStrokeState = stroke ? _getSharedStrokeState(ctxImpl) : 0;

  // The command finalizer.
  NativeMem.setU32(command + RenderCommandLayout.kAnalyticStateSlotIndex,
      mgr.nextStateSlotIndex());

  renderJobInit(
      job,
      stroke ? RenderJobType.kStrokeGeometry : RenderJobType.kFillGeometry,
      mgr.commandQueue,
      mgr.commandIndex,
      sharedFillState,
      sharedStrokeState);
  renderJobSetOriginAndTypes(job, originFixed, ctxImpl.metaTransformFixedType,
      ctxImpl.finalTransformFixedType);
  if (path != null) {
    renderJobSetGeometryWithPath(job, path);
  } else {
    renderJobSetGeometryWithShape(job, shapeType, shape!);
  }
  mgr.addJob(job);
  _markQueueFullOrExhausted(ctxImpl, mgr.isJobQueueFull);

  r = _enqueueCommand(ctxImpl, command, kNoCoord, fetchData);
  return r;
}

// bl::RasterEngine - ContextImpl - Internals - Fill Clipped Box (Async)
// =====================================================================

BLResult _fillClippedBoxAAsync(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, BLBoxI boxA) {
  final int command = ctxImpl.workerMgr!.currentCommand;

  signature |= FillType.kBoxA << Signature.kShiftFillType;
  final BLResult r =
      _ensureCommandDispatchData(ctxImpl, signature, fetchData, command);
  if (r != BLResultCode.kSuccess) return r;

  _initCommand(command, alpha);
  _initCommandBox(
      command, RenderCommandType.kFillBoxA, boxA.x0, boxA.y0, boxA.x1, boxA.y1);

  final int qy0 = (boxA.y0 >> ctxImpl.commandQuantizationShiftAA) & 0xFF;
  return _enqueueCommand(ctxImpl, command, qy0, fetchData);
}

BLResult _fillClippedBoxUAsync(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, BLBoxI boxU) {
  final int command = ctxImpl.workerMgr!.currentCommand;

  signature |= FillType.kMask << Signature.kShiftFillType;
  final BLResult r =
      _ensureCommandDispatchData(ctxImpl, signature, fetchData, command);
  if (r != BLResultCode.kSuccess) return r;

  _initCommand(command, alpha);
  _initCommandBox(
      command, RenderCommandType.kFillBoxU, boxU.x0, boxU.y0, boxU.x1, boxU.y1);

  final int qy0 = (boxU.y0 >> ctxImpl.commandQuantizationShiftFp) & 0xFF;
  return _enqueueCommand(ctxImpl, command, qy0, fetchData);
}

BLResult _fillClippedBoxFAsync(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, BLBoxI boxU) {
  final int command = ctxImpl.workerMgr!.currentCommand;
  _initCommand(command, alpha);

  final int qy0 = (boxU.y0 >> ctxImpl.commandQuantizationShiftFp) & 0xFF;

  if (isBoxAligned24x8(boxU)) {
    signature |= FillType.kBoxA << Signature.kShiftFillType;
    _initCommandBox(command, RenderCommandType.kFillBoxA, boxU.x0 >> 8,
        boxU.y0 >> 8, boxU.x1 >> 8, boxU.y1 >> 8);
  } else {
    signature |= FillType.kMask << Signature.kShiftFillType;
    _initCommandBox(command, RenderCommandType.kFillBoxU, boxU.x0, boxU.y0,
        boxU.x1, boxU.y1);
  }

  final BLResult r =
      _ensureCommandDispatchData(ctxImpl, signature, fetchData, command);
  if (r != BLResultCode.kSuccess) return r;
  return _enqueueCommand(ctxImpl, command, qy0, fetchData);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Clipped Edges (Async)
// =======================================================================

BLResult _fillClippedEdgesAsync(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, int fillRule) {
  final WorkerManager mgr = ctxImpl.workerMgr!;
  final int command = mgr.currentCommand;

  final WorkData workData = ctxImpl.syncWorkData;
  final EdgeStorage edgeStorage = workData.edgeStorage;

  // NOTE: This doesn't happen often, but it's possible if for example the
  // data in bands is all horizontal lines or no data at all.
  if (edgeStorage.isEmpty ||
      edgeStorage.boundingBox.y0 >= edgeStorage.boundingBox.y1) {
    return BLResultCode.kSuccess;
  }

  final int qy0 =
      (edgeStorage.boundingBox.y0 >> ctxImpl.commandQuantizationShiftFp) & 0xFF;

  signature |= FillType.kAnalytic << Signature.kShiftFillType;
  _initCommand(command, alpha);
  _initCommandAnalytic(
      command,
      edgeStorage.flattenEdgeLinks(workData.workZone.mem),
      edgeStorage.boundingBox.y0,
      fillRule);
  edgeStorage.resetBoundingBox();

  final BLResult result =
      _ensureCommandDispatchData(ctxImpl, signature, fetchData, command);
  if (result != BLResultCode.kSuccess) {
    // Must revert the edge builder if we have failed here as we cannot
    // execute the render call.
    workData.revertEdgeBuilder();
    return result;
  }

  // The command finalizer.
  NativeMem.setU32(command + RenderCommandLayout.kAnalyticStateSlotIndex,
      mgr.nextStateSlotIndex());
  final BLResult r = _enqueueCommand(ctxImpl, command, qy0, fetchData);
  if (_isEdgeSliceFull(ctxImpl)) _markQueueFullOrExhausted(ctxImpl, true);
  return r;
}

/// Reverts the edge builder of the user thread when its edge slice is
/// exhausted (`BL_ERROR_OUT_OF_MEMORY`).
BLResult _edgeSliceExhausted(BLRasterContextImpl ctxImpl) {
  final WorkData workData = ctxImpl.syncWorkData;
  workData.revertEdgeBuilder();
  return workData.accumulateError(BLResultCode.kErrorOutOfMemory);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Unclipped Path (Async)
// ========================================================================

BLResult _fillUnclippedPathWithOriginAsync(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPoint originFixed,
    BLPath path,
    int fillRule) {
  if (path.size <= blRasterContextMinimumAsyncPathSize) {
    final BLMatrix2D ft = ctxImpl.finalTransformFixed;
    final BLMatrix2D transform = BLMatrix2D(
        ft.m00, ft.m01, ft.m10, ft.m11, originFixed.x, originFixed.y);

    final int transformType =
        _maxI(ctxImpl.finalTransformFixedType, BLTransformType.kTranslate);
    return _fillUnclippedPathT(ctxImpl, signature, alpha, fetchData, path,
        fillRule, transform, transformType);
  }

  signature |= FillType.kAnalytic << Signature.kShiftFillType;

  final int command = ctxImpl.workerMgr!.currentCommand;
  _initCommand(command, alpha);
  _initCommandAnalytic(command, 0, 0, fillRule);
  return _enqueueCommandWithGeometryJob(ctxImpl, signature, fetchData, false,
      originFixed, path, BLGeometryType.kPath, null);
}

// bl::RasterEngine - ContextImpl - Internals - Fill Unclipped Geometry (Async)
// ============================================================================

BLResult _fillUnclippedGeometryAsync(BLRasterContextImpl ctxImpl, int signature,
    int alpha, RenderFetchDataHeader fetchData, int type, Object? data) {
  final int fillRule = ctxImpl.fillRule;

  switch (type) {
    case BLGeometryType.kPolygonI:
    case BLGeometryType.kPolylineI:
      final List<BLPointI> array = data as List<BLPointI>;
      if (array.length < 3) return BLResultCode.kSuccess;
      return _fillUnclippedPolygonI(
          ctxImpl,
          signature,
          alpha,
          fetchData,
          _pointsToInt32List(array),
          array.length,
          fillRule,
          ctxImpl.finalTransformFixed,
          ctxImpl.finalTransformFixedType);

    case BLGeometryType.kPolygonD:
    case BLGeometryType.kPolylineD:
      final List<BLPoint> array = data as List<BLPoint>;
      if (array.length < 3) return BLResultCode.kSuccess;
      return _fillUnclippedPolygonD(
          ctxImpl,
          signature,
          alpha,
          fetchData,
          _pointsToFloat64List(array),
          array.length,
          fillRule,
          ctxImpl.finalTransformFixed,
          ctxImpl.finalTransformFixedType);

    case BLGeometryType.kArrayViewRectI:
    case BLGeometryType.kArrayViewRectD:
    case BLGeometryType.kArrayViewBoxI:
    case BLGeometryType.kArrayViewBoxD:
    case BLGeometryType.kPath:
      BLPath path;
      if (type != BLGeometryType.kPath) {
        path = ctxImpl.syncWorkData.tmpPath[3];
        path.clear();
        final BLResult r = path.addGeometry(type, data);
        if (r != BLResultCode.kSuccess) return r;
      } else {
        path = data as BLPath;
      }

      if (path.size <= blRasterContextMinimumAsyncPathSize) {
        return _fillUnclippedPath(
            ctxImpl, signature, alpha, fetchData, path, fillRule);
      }

      final BLPoint originFixed = BLPoint(
          ctxImpl.finalTransformFixed.m20, ctxImpl.finalTransformFixed.m21);

      signature |= FillType.kAnalytic << Signature.kShiftFillType;

      final int command = ctxImpl.workerMgr!.currentCommand;
      _initCommand(command, alpha);
      _initCommandAnalytic(command, 0, 0, fillRule);
      return _enqueueCommandWithGeometryJob(ctxImpl, signature, fetchData,
          false, originFixed, path, BLGeometryType.kPath, null);

    default:
      if (!isSimpleGeometryType(type)) {
        return blMakeError(BLResultCode.kErrorInvalidValue);
      }

      final BLPoint originFixed = BLPoint(
          ctxImpl.finalTransformFixed.m20, ctxImpl.finalTransformFixed.m21);

      signature |= FillType.kAnalytic << Signature.kShiftFillType;

      final int command = ctxImpl.workerMgr!.currentCommand;
      _initCommand(command, alpha);
      _initCommandAnalytic(command, 0, 0, fillRule);
      return _enqueueCommandWithGeometryJob(
          ctxImpl, signature, fetchData, false, originFixed, null, type, data);
  }
}

// bl::RasterEngine - ContextImpl - Internals - Fill Mask (Async)
// ==============================================================

BLResult _fillClippedBoxMaskedAAsync(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLBoxI boxA,
    BLImage mask,
    BLPointI maskOffsetI) {
  final WorkerManager mgr = ctxImpl.workerMgr!;
  final int command = mgr.currentCommand;

  signature |= FillType.kMask << Signature.kShiftFillType;
  BLResult r =
      _ensureCommandDispatchData(ctxImpl, signature, fetchData, command);
  if (r != BLResultCode.kSuccess) return r;

  // The port keeps the mask image reachable in the batch's handle table
  // and passes its pixels to the workers through a native record.
  final BLImagePrivateImpl maskImpl = ImageInternal.getImpl(mask);
  mgr.maskHandles.add(maskImpl);
  final int info =
      writeNativeMaskInfo(mgr.allocator, maskImpl, mgr.maskHandles.length - 1);
  if (info == 0) return blMakeError(BLResultCode.kErrorOutOfMemory);

  _initCommand(command, alpha);
  NativeMem.setU64(command + RenderCommandLayout.kBoxMaskAMaskImage, info);
  NativeMem.setI32(
      command + RenderCommandLayout.kBoxMaskAMaskOffset, maskOffsetI.x);
  NativeMem.setI32(
      command + RenderCommandLayout.kBoxMaskAMaskOffset + 4, maskOffsetI.y);
  NativeMem.setI32(command + RenderCommandLayout.kBoxMaskABoxI, boxA.x0);
  NativeMem.setI32(command + RenderCommandLayout.kBoxMaskABoxI + 4, boxA.y0);
  NativeMem.setI32(command + RenderCommandLayout.kBoxMaskABoxI + 8, boxA.x1);
  NativeMem.setI32(command + RenderCommandLayout.kBoxMaskABoxI + 12, boxA.y1);
  NativeMem.setU8(
      command + RenderCommandLayout.kType, RenderCommandType.kFillBoxMaskA);

  final int qy0 = (boxA.y0 >> ctxImpl.commandQuantizationShiftAA) & 0xFF;

  r = _enqueueCommand(ctxImpl, command, qy0, fetchData);
  // The command finalizer (NOTE: upstream retains the mask image but never
  // sets `kRetainsMaskImageData`, so the reference is not released by
  // `release_batch_fetch_data()`).
  ObjectInternal.retainImplMaybe(maskImpl);
  return r;
}

// bl::RasterEngine - ContextImpl - Internals - Stroke (Async)
// ===========================================================

BLResult _strokeUnclippedPathAsync(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPoint originFixed,
    BLPath path) {
  signature |= FillType.kAnalytic << Signature.kShiftFillType;

  final int command = ctxImpl.workerMgr!.currentCommand;
  _initCommand(command, alpha);
  _initCommandAnalytic(command, 0, 0, BLFillRule.kNonZero);
  return _enqueueCommandWithGeometryJob(ctxImpl, signature, fetchData, true,
      originFixed, path, BLGeometryType.kPath, null);
}

BLResult _strokeUnclippedGeometryAsync(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    int type,
    Object? data) {
  BLPath? path;
  if (isSimpleGeometryType(type)) {
    // Stored by value.
  } else if (type != BLGeometryType.kPath) {
    final BLPath temporaryPath = ctxImpl.syncWorkData.tmpPath[3];
    temporaryPath.clear();
    final BLResult r = temporaryPath.addGeometry(type, data);
    if (r != BLResultCode.kSuccess) return r;

    type = BLGeometryType.kPath;
    path = temporaryPath;
  } else {
    path = data as BLPath;
  }

  final BLPoint originFixed =
      BLPoint(ctxImpl.finalTransformFixed.m20, ctxImpl.finalTransformFixed.m21);

  signature |= FillType.kAnalytic << Signature.kShiftFillType;

  final int command = ctxImpl.workerMgr!.currentCommand;
  _initCommand(command, alpha);
  _initCommandAnalytic(command, 0, 0, BLFillRule.kNonZero);
  return _enqueueCommandWithGeometryJob(
      ctxImpl, signature, fetchData, true, originFixed, path, type, data);
}

// bl::RasterEngine - ContextImpl - Internals - Text (Async)
// ========================================================

/// `fill_unclipped_text<kAsync>()` and `stroke_unclipped_text<kAsync>()`.
///
/// Upstream enqueues a text job (`enqueue_fill_or_stroke_text()`,
/// `enqueue_fill_or_stroke_glyph_run()`); the port builds the edges in the
/// user thread (see renderjob.dart) with the semantics of the job: the
/// pipeline is resolved first (its error is the result of the render call)
/// and the errors of shaping and of edge building are not returned (a job
/// can't return them, the edge builder accumulates its errors).
BLResult _unclippedTextAsync(
    BLRasterContextImpl ctxImpl,
    int signature,
    int alpha,
    RenderFetchDataHeader fetchData,
    BLPoint origin,
    BLFont font,
    int opType,
    Object data,
    bool stroke) {
  if (opType <= BLTextEncoding.kMaxValue) {
    final BLContextTextView view = data as BLContextTextView;
    if (view.size == 0) return BLResultCode.kSuccess;
  } else if (opType != BLContextRenderTextOp.kGlyphRun) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  // `enqueue_command_with_fill_or_stroke_job()` resolves the pipeline first.
  final BLResult r = _ensureFetchAndDispatchData(
      ctxImpl,
      signature | (FillType.kAnalytic << Signature.kShiftFillType),
      fetchData,
      ctxImpl._dispatchData);
  if (r != BLResultCode.kSuccess) return r;

  // The job.
  final BLGlyphRun? glyphRun = _glyphRunFromTextOp(ctxImpl, font, opType, data);
  if (glyphRun == null || glyphRun.isEmpty) return BLResultCode.kSuccess;

  final BLPoint originFixed =
      ctxImpl.finalTransformFixed.mapPoint(origin.x, origin.y);
  final WorkData workData = ctxImpl.syncWorkData;
  workData.saveState();

  final BLResult er;
  try {
    er = stroke
        ? addStrokedGlyphRunEdges(
            workData, DirectStateAccessor(ctxImpl), originFixed, font, glyphRun)
        : addFilledGlyphRunEdges(workData, DirectStateAccessor(ctxImpl),
            originFixed, font, glyphRun);
  } on EdgeArenaExhausted {
    _edgeSliceExhausted(ctxImpl);
    return BLResultCode.kSuccess;
  }
  if (er != BLResultCode.kSuccess) return BLResultCode.kSuccess;

  return _fillClippedEdgesAsync(
      ctxImpl, signature, alpha, fetchData, BLFillRule.kNonZero);
}
