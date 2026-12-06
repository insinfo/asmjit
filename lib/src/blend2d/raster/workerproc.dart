// Port of blend2d/raster/workerproc_p.h and workerproc.cpp (`WorkerProc`):
// processing of a render batch by a worker - the job phase, the barrier
// and the band phase - used both by the user thread (worker 0, with the
// rendering context's `sync_work_data`) and by worker isolates (mode A of
// doc/design_multithread.md).
//
// Dart-specific parts:
//
//   - [WorkerContext] bundles the Dart state a worker needs (its `WorkData`,
//     band processing state, pipeline caller, job scratch). A worker isolate
//     builds it from its native worker slot ([WorkerSlotLayout]) the first
//     time it serves a rendering context and keeps it while the context stays
//     attached (cached by slot address and context id), so steady-state
//     batches don't allocate.
//   - Exceptions (bugs) never skip a barrier: each job runs in its own
//     try/catch, the barrier of the job phase and `thread_done()` are in
//     `finally` blocks, and the error becomes
//     `BL_CONTEXT_ERROR_FLAG_UNKNOWN_ERROR` (doc/design_multithread.md,
//     "Erros"; the last message is kept in [lastWorkerError]).
//   - The chaos test (doc/design_multithread.md, "Teste de caos") inserts
//     random spins before each job, band and barrier when the slot's chaos
//     seed is non-zero.
//   - The SIMD command matcher of `process_band()` is the scalar loop.

import 'dart:ffi';
import 'dart:typed_data';

import '../core/context.dart' show BLContextErrorFlags;
import '../core/geometry.dart';
import '../core/image.dart' show BLImageData;
import '../support/nativememory.dart';
import '../support/virtualmemory.dart';
import '../threading/atomic.dart';
import '../threading/thread.dart' show BLThread;
import 'mtlayout.dart';
import 'mtpipeline.dart';
import 'rendercommandprocasync.dart';
import 'renderjobproc.dart';
import 'workdata.dart';
import 'workersynchronization.dart';

// TODO: [Rendering Context] HARDCODED.
const int _fpScale = 256;

/// The last exception caught by a worker of this isolate (debugging aid).
String? lastWorkerError;

/// The Dart state of a worker (see the file comment).
final class WorkerContext {
  WorkerContext(this.workData) : pipe = MtPipeCaller() {
    procData = ProcData(workData, pipe);
  }

  final WorkData workData;
  final MtPipeCaller pipe;
  late final ProcData procData;
  final JobProcData jobProcData = JobProcData();

  /// Unique id of the context attachment the state was built for.
  int contextId = 0;

  /// Chaos test state (0 = disabled).
  int chaos = 0;

  /// Number of the batch's jobs this worker processed (statistics).
  int jobsProcessed = 0;

  /// Releases native scratch memory.
  void dispose() => pipe.dispose();

  /// A random spin (chaos test).
  void chaosDelay() {
    int s = chaos;
    if (s == 0) return;
    s = (s * 1103515245 + 12345) & 0x7FFFFFFF;
    chaos = s == 0 ? 1 : s;
    int n = (s >>> 8) & 0x3FF;
    // One in eight delays is long (a few thousand spins).
    if ((s & 0x7) == 0) n <<= 3;
    for (int i = 0; i < n; i++) {
      BLAtomic.spinPause();
    }
  }
}

int _ctz64(int x) {
  final int lowBit = x & -x;
  return lowBit < 0 ? 63 : lowBit.bitLength - 1;
}

// bl::RasterEngine::WorkerProc - ProcessJobs
// ==========================================

void _processJobs(WorkerContext wc, int batch) {
  final WorkData workData = wc.workData;
  final int jobCount = NativeMem.u32(batch + RenderBatchLayout.kJobCount);

  if (jobCount == 0) {
    workData.synchronization!.noJobsToWaitFor();
    return;
  }

  try {
    int queue = NativeMem.u64(batch + RenderBatchLayout.kJobListFirst);
    assert(queue != 0);

    int queueIndex = 0;
    int queueEnd =
        queueIndex + NativeMem.u64(queue + RenderJobQueueLayout.kSize);
    final int jobIndexAddress = batch + RenderBatchLayout.kJobIndex;

    wc.jobProcData.accessor.reset();
    for (;;) {
      wc.chaosDelay();
      final int jobIndex = BLAtomic.fetchAdd64(jobIndexAddress, 1);
      if (jobIndex >= jobCount) break;

      while (jobIndex >= queueEnd) {
        queue = NativeMem.u64(queue + RenderJobQueueLayout.kNext);
        assert(queue != 0);

        queueIndex = queueEnd;
        queueEnd =
            queueIndex + NativeMem.u64(queue + RenderJobQueueLayout.kSize);
      }

      final int job = NativeMem.u64(
          queue + RenderJobQueueLayout.kData + (jobIndex - queueIndex) * 8);
      assert(job != 0);

      try {
        processJob(workData, wc.jobProcData, job);
        wc.jobsProcessed++;
      } catch (e, st) {
        lastWorkerError = '$e\n$st';
        workData.accumulateErrorFlag(BLContextErrorFlags.kUnknownError);
      }
    }
  } finally {
    workData.avoidCacheLineSharing();
    wc.chaosDelay();
    workData.synchronization!.waitForJobsToFinish();
  }
}

// bl::RasterEngine::WorkerProc - ProcessBand
// ==========================================

void _processBand(
    WorkerContext wc, int currentBandId, int prevBandId, int nextBandId) {
  final ProcData procData = wc.procData;

  // Should not happen.
  if (procData.pendingBitSetSize == 0) return;

  final int batch = procData.batch;
  final WorkData workData = wc.workData;

  // Initialize the `proc_data` with the current band.
  procData.initBand(currentBandId, workData.bandHeight, _fpScale);

  final Uint64List bitSet = procData.pendingBitSet;
  int bitSetPtr = 0;
  final int bitSetEndMinus1 = procData.pendingBitSetSize - 1;
  int pendingGlobalMask = procData.pendingBitSetMask;

  int commandQueue = NativeMem.u64(batch + RenderBatchLayout.kCommandListFirst);
  int commandIndex = 0;
  int commandEnd = NativeMem.u64(commandQueue + RenderCommandQueueLayout.kSize);

  int prevBandFy1 = (prevBandId + 1) * workData.bandHeightFixed - 1;
  final int nextBandFy0 = nextBandId * workData.bandHeightFixed;

  if (currentBandId == prevBandId) prevBandFy1 = -1;

  final int bandQy0 =
      (procData.bandY0 >>> workData.commandQuantizationShiftAA) & 0xFF;

  for (;;) {
    int pendingMask = pendingGlobalMask | bitSet[bitSetPtr];

    if (pendingMask != 0) {
      final int qy0Base =
          commandQueue + RenderCommandQueueLayout.kQuantizedY0 + commandIndex;
      final int dataBase = commandQueue +
          RenderCommandQueueLayout.kData +
          commandIndex * RenderCommandLayout.kSize;
      final int sigBase = commandQueue +
          RenderCommandQueueLayout.kSignatures +
          commandIndex * 4;

      int it = pendingMask;
      while (it != 0) {
        final int bitIndex = _ctz64(it);
        it &= it - 1;
        if (bandQy0 >= NativeMem.u8(qy0Base + bitIndex)) {
          final int status = processCommand(
              procData,
              dataBase + bitIndex * RenderCommandLayout.kSize,
              NativeMem.u32(sigBase + bitIndex * 4),
              prevBandFy1,
              nextBandFy0);
          pendingMask ^= status << bitIndex;
        }
      }

      bitSet[bitSetPtr] = pendingMask;
    }

    if (++bitSetPtr >= bitSetEndMinus1) {
      pendingGlobalMask = 0;
      if (bitSetPtr > bitSetEndMinus1) break;
    }

    commandIndex += 64;

    if (commandIndex == commandEnd) {
      commandQueue =
          NativeMem.u64(commandQueue + RenderCommandQueueLayout.kNext);
      assert(commandQueue != 0);

      commandIndex = 0;
      commandEnd = NativeMem.u64(commandQueue + RenderCommandQueueLayout.kSize);
    }
  }

  procData.clearPendingCommandBitSetMask();
}

// bl::RasterEngine::WorkerProc - ProcessCommands
// ==============================================

void _processCommands(WorkerContext wc, int batch) {
  final WorkData workData = wc.workData;
  final int zoneState = workData.workZone.saveState();
  final ProcData procData = wc.procData;

  if (!procData.initProcData(batch)) {
    workData.accumulateErrorFlag(BLContextErrorFlags.kOutOfMemory);
    return;
  }

  try {
    final int workerCount =
        NativeMem.u32(batch + RenderBatchLayout.kWorkerCount);
    final int bandCount = NativeMem.u32(batch + RenderBatchLayout.kBandCount);

    // We can process several consecutive bands at once when there is enough
    // of bands for all the threads.
    //
    // TODO: [Rendering Context] At the moment this feature is not used as it
    // regressed bl_bench using 4+ threads.
    const int consecutiveBandCount = 1;

    int bandId = workData.workerId * consecutiveBandCount;
    int consecutiveIndex = 0;

    int currentBandId = bandId + consecutiveIndex;
    int prevBandId = currentBandId;

    while (currentBandId < bandCount) {
      // Calculate the next band so we can pass it to `process_band()`.
      if (++consecutiveIndex == consecutiveBandCount) {
        consecutiveIndex = 0;
        bandId += workerCount * consecutiveBandCount;
      }

      final int nextBandId = bandId + consecutiveIndex;
      wc.chaosDelay();
      _processBand(wc, currentBandId, prevBandId, nextBandId);

      prevBandId = currentBandId;
      currentBandId = nextBandId;
    }
  } finally {
    procData.releaseSlots();
    workData.releaseActiveEdges();
    workData.workZone.restoreState(zoneState);
  }
}

// bl::RasterEngine::WorkerProc - Finished
// =======================================

void _finished(WorkerContext wc, int batch) {
  final WorkData workData = wc.workData;
  workData.resetBatch();

  if (workData.isSync) return;

  final int accumulatedErrorFlags = workData.accumulatedErrorFlags;
  if (accumulatedErrorFlags == 0) return;

  // `batch->accumulate_error_flags(accumulated_error_flags)`.
  BLAtomic.fetchOr32(
      batch + RenderBatchLayout.kAccumulatedErrorFlags, accumulatedErrorFlags);
  workData.cleanAccumulatedErrorFlags();
}

// bl::RasterEngine::WorkerProc - ProcessWorkData
// ==============================================

/// `process_work_data()` - can be also called by the rendering context from
/// user thread.
void processWorkData(WorkerContext wc, int batch) {
  final WorkData workData = wc.workData;

  bool jobsDone = false;
  try {
    // NOTE: The zone must be cleared when the worker thread starts
    // processing jobs and commands. The reason is that once we finish job
    // processing other threads can still use data produced by such job, so
    // even when we are done we cannot really clear the allocator, we must
    // wait until all threads are done with the current batch, and that is
    // basically only guaranteed when we enter the proc again (or by the
    // rendering context once it finishes).
    if (!workData.isSync) workData.startOver();

    // Fix the alignment of the arena allocator in case it's currently not
    // aligned - this prevents possible sharing of a cache line that was used
    // for something that could be used by all worker threads with a possible
    // allocation that is only intended to be used by the worker - for a
    // memory region that the worker can write to frequently (like active
    // edges during rasterization).
    workData.avoidCacheLineSharing();

    wc.pipe.beginBatch(workData.ctxData);
    clearMaskViews();

    // Pass 1 - Process jobs.
    //
    // Once the thread acquires a job to process no other thread can have
    // that job. Jobs can be processed in any order, however, we just use
    // atomics to increment the job counter and each thread acquires the next
    // in the queue.
    jobsDone = true;
    _processJobs(wc, batch);

    // Pass 2 - Process commands.
    //
    // Commands are processed after the last job finishes. Command are
    // processed multiple times per each band. Threads process all commands
    // in a band and then move to the next available band. This ensures that
    // even when there is something more complicated in one band than in all
    // other bands the distribution of threads should be fair as other
    // threads won't wait for a particular band to be rendered.
    _processCommands(wc, batch);
  } catch (e, st) {
    lastWorkerError = '$e\n$st';
    workData.accumulateErrorFlag(BLContextErrorFlags.kUnknownError);
    if (!jobsDone) _passJobsBarrier(workData, batch);
  }

  // Propagates accumulated error flags into the batch.
  _finished(wc, batch);
}

/// The job phase of the batch [batch] processed by [wc] alone (mode B,
/// variant B1: the user thread processes every job before the native band
/// phase; `before_start(0, has_jobs)` must have been called).
void processJobsOnly(WorkerContext wc, int batch) {
  final WorkData workData = wc.workData;
  try {
    workData.avoidCacheLineSharing();
    _processJobs(wc, batch);
  } catch (e, st) {
    lastWorkerError = '$e\n$st';
    workData.accumulateErrorFlag(BLContextErrorFlags.kUnknownError);
  }
  workData.resetBatch();
}

/// `process_work_data()` of a worker isolate of mode B variant B2: the job
/// phase only (the band phase runs on native threads once every job is
/// done).
void _processJobsOnlyWorker(WorkerContext wc, int batch) {
  final WorkData workData = wc.workData;
  bool jobsDone = false;
  try {
    // The edges of the previous batch were read by its band phase, which
    // is over (see processWorkData()).
    workData.startOver();
    workData.avoidCacheLineSharing();
    jobsDone = true;
    _processJobs(wc, batch);
  } catch (e, st) {
    lastWorkerError = '$e\n$st';
    workData.accumulateErrorFlag(BLContextErrorFlags.kUnknownError);
    if (!jobsDone) _passJobsBarrier(workData, batch);
  }
  _finished(wc, batch);
}

/// Takes part in the barrier of the job phase without processing jobs (a
/// worker that failed before reaching it).
void _passJobsBarrier(WorkData workData, int batch) {
  final WorkerSynchronization? sync = workData.synchronization;
  if (sync == null || batch == 0) return;
  if (NativeMem.u32(batch + RenderBatchLayout.kJobCount) == 0) {
    sync.noJobsToWaitFor();
  } else {
    sync.waitForJobsToFinish();
  }
}

// bl::RasterEngine::WorkerProc - WorkerThreadEntry
// ================================================

/// The worker states of this isolate (key: worker slot address).
final Map<int, WorkerContext> _isolateWorkers = <int, WorkerContext>{};

/// Number of worker states of this isolate (statistics).
int get isolateWorkerCount => _isolateWorkers.length;

WorkerContext _workerContextOf(int slot) {
  final int contextId = NativeMem.u64(slot + WorkerSlotLayout.kContextId);
  final WorkerContext? cached = _isolateWorkers[slot];
  if (cached != null && cached.contextId == contextId) return cached;
  cached?.dispose();

  final WorkData workData = WorkData(
      null,
      NativeMem.u32(slot + WorkerSlotLayout.kWorkerId),
      NativeMem.u32(slot + WorkerSlotLayout.kWorkZoneBlockSize));
  workData.slot = slot;
  workData.synchronization = WorkerSynchronization.at(
      NativeMem.u64(slot + WorkerSlotLayout.kSynchronization));
  workData.initBandData(
      NativeMem.u32(slot + WorkerSlotLayout.kBandHeight),
      NativeMem.u32(slot + WorkerSlotLayout.kBandCount),
      NativeMem.u32(slot + WorkerSlotLayout.kCommandQuantizationShift));

  final BLImageData dst = BLImageData();
  final int dstBase = NativeMem.u64(slot + WorkerSlotLayout.kDstBase);
  final int dstLength = NativeMem.u64(slot + WorkerSlotLayout.kDstLength);
  dst.pixelData = NativeMemory.view(dstBase, dstLength);
  dst.pixelOffset = NativeMem.i64(slot + WorkerSlotLayout.kDstPixelOffset);
  dst.stride = NativeMem.i64(slot + WorkerSlotLayout.kDstStride);
  dst.size.reset(NativeMem.i32(slot + WorkerSlotLayout.kDstWidth),
      NativeMem.i32(slot + WorkerSlotLayout.kDstHeight));
  dst.format = NativeMem.u32(slot + WorkerSlotLayout.kDstFormat);
  dst.flags = NativeMem.u32(slot + WorkerSlotLayout.kDstFlags);
  workData.initContextData(
      dst,
      BLPointI(NativeMem.i32(slot + WorkerSlotLayout.kPixelOriginX),
          NativeMem.i32(slot + WorkerSlotLayout.kPixelOriginY)));

  final int regionBase = NativeMem.u64(slot + WorkerSlotLayout.kRegionBase);
  final int regionSize = NativeMem.u64(slot + WorkerSlotLayout.kRegionSize);
  workData.workZone.useRegion(
      Pointer<Int32>.fromAddress(regionBase).asTypedList(regionSize >> 2),
      NativeMem.u64(slot + WorkerSlotLayout.kSliceStart),
      NativeMem.u64(slot + WorkerSlotLayout.kSliceEnd),
      VirtualRegion.attach(regionBase, regionSize));
  workData.ensureZeroBuffer();

  final WorkerContext wc = WorkerContext(workData)..contextId = contextId;
  _isolateWorkers[slot] = wc;
  return wc;
}

/// Forgets the cached state of the worker slot at [slot] (called in the
/// worker isolate when the slot is released).
void forgetWorkerSlot(int slot) => _isolateWorkers.remove(slot)?.dispose();

/// The synchronization of the worker slot at [slot] (the cached worker
/// state's when it was built for the slot's current attachment, so that
/// steady-state batches don't allocate).
WorkerSynchronization _synchronizationOf(int slot) {
  final WorkerContext? cached = _isolateWorkers[slot];
  final int sync = NativeMem.u64(slot + WorkerSlotLayout.kSynchronization);
  final WorkerSynchronization? s = cached?.workData.synchronization;
  if (s != null && s.address == sync) return s;
  return WorkerSynchronization.at(sync);
}

/// `worker_thread_entry()` - the work function of a worker isolate
/// (`BLThread.run(rasterWorkerThreadEntry, slot)`, [data] is the address of
/// the worker's native slot).
void rasterWorkerThreadEntry(BLThread thread, int data) =>
    _workerThreadEntry(data, false);

/// The work function of a worker isolate that only takes part in the job
/// phase (mode B variant B2, doc/design_multithread.md: native threads
/// process the bands after the job barrier). [data] is the address of the
/// worker's native slot.
void rasterJobWorkerThreadEntry(BLThread thread, int data) =>
    _workerThreadEntry(data, true);

void _workerThreadEntry(int slot, bool jobsOnly) {
  final WorkerSynchronization sync = _synchronizationOf(slot);

  sync.threadStarted();
  WorkerContext? wc;
  int batch = 0;
  try {
    // Code published by the user thread (JIT pipelines) must be visible.
    BLAtomic.instructionSync();
    wc = _workerContextOf(slot);
    wc.chaos = NativeMem.u32(slot + WorkerSlotLayout.kChaosSeed);
    batch = wc.workData.acquireBatch();
    if (jobsOnly) {
      _processJobsOnlyWorker(wc, batch);
    } else {
      processWorkData(wc, batch);
    }
    NativeMem.setU64(slot + WorkerSlotLayout.kBatchCounter,
        NativeMem.u64(slot + WorkerSlotLayout.kBatchCounter) + 1);
  } catch (e, st) {
    // The worker state couldn't be created: still take part in the job
    // barrier, the other workers wait for this one.
    lastWorkerError = '$e\n$st';
    if (wc == null) {
      batch = NativeMem.u64(slot + WorkerSlotLayout.kBatch);
      if (batch != 0) {
        final int jobCount = NativeMem.u32(batch + RenderBatchLayout.kJobCount);
        if (jobCount == 0) {
          sync.noJobsToWaitFor();
        } else {
          sync.waitForJobsToFinish();
        }
        BLAtomic.fetchOr32(batch + RenderBatchLayout.kAccumulatedErrorFlags,
            BLContextErrorFlags.kUnknownError);
      }
    }
  } finally {
    sync.threadDone();
  }
}
