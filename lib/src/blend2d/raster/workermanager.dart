// Port of blend2d/raster/workermanager_p.h and workermanager.cpp
// (`WorkerManager`, `PreallocatedStructPool`, `PreallocatedBytePool`), of
// the queue appenders of blend2d/raster/renderqueue_p.h
// (`RenderCommandAppender`, `RenderQueueGenericAppender`) and of
// `ArenaList` operations on native queues.
//
// The batch, the queues, jobs, shared states and native fetch data are
// allocated from a [NativeArena] (`_allocator`, 128 KiB blocks) as
// upstream's arena. Dart-specific parts (doc/design_multithread.md):
//
//   - The fetch data pool hands out Dart `RenderFetchData` objects (the
//     native copy is written when a batch first uses one, see
//     raster/mtfetchdata.dart); the batch keeps the Dart objects it retains
//     in handle tables so that they stay reachable until the batch is done.
//   - Each worker has a native slot ([WorkerSlotLayout]) with what the
//     worker isolate needs to build its Dart state; the producer writes it.
//   - The edges of all workers live in one region reserved per attachment
//     (support/virtualmemory.dart), one slice per worker (slice 0: the user
//     thread), so edge indexes are valid in every isolate.
//   - Threads come from the global pool (`bl_thread_pool_global()`), whose
//     isolates run [rasterWorkerThreadEntry]; `ISOLATED_THREAD_POOL`
//     creates a private pool with the same backend.

import 'dart:ffi';
import 'dart:typed_data';

import '../core/api.dart' show blMakeError;
import '../core/context.dart';
import '../core/image.dart' show BLImagePrivateImpl;
import '../core/result.dart';
import '../core/runtime.dart' show BLRuntimeLimits;
import '../support/nativearena.dart';
import '../support/virtualmemory.dart';
import '../threading/thread.dart';
import '../threading/threadpool.dart';
import 'mtlayout.dart';
import 'native/nativebands.dart' show NativeBandCode, NativeBandPhase;
import 'rasterdefs.dart';
import 'renderfetchdata.dart';
import 'workerproc.dart';
import 'workersynchronization.dart';

/// Sizes of the edge region slices (doc/design_multithread.md, "Regiões de
/// memória"): the preferred size of a slice and the smallest one tried when
/// a reservation fails.
int get _preferredSliceBytes =>
    VirtualRegion.is64Bit ? 256 * 1024 * 1024 : 16 * 1024 * 1024;
const int _minSliceBytes = 1024 * 1024;

/// `sizeof(SharedFillState) + sizeof(SharedExtendedStrokeState)`.
const int _kCombinedStateSize = SharedStateLayout.kFillStateSize +
    SharedStateLayout.kExtendedStrokeStateSize;

/// Debugging hooks of the asynchronous rendering context (tests).
abstract final class BLRasterMtDebug {
  /// Seed of the chaos test (0 = disabled): workers spin a random time
  /// before each job, band and barrier.
  static int chaosSeed = 0;

  /// Unique ids of context attachments (worker isolates rebuild their state
  /// when the id of a slot changes).
  static int _nextContextId = 1;

  static int nextContextId() => _nextContextId++;
}

/// `WorkerManager`.
final class WorkerManager {
  /// `kAllocatorAlignment`.
  static const int kAllocatorAlignment = 8;

  /// Arena allocator used to allocate commands, jobs, and related data.
  final NativeArena allocator = NativeArena(131072, kAllocatorAlignment);

  /// Current batch where objects are appended to (address).
  int currentBatch = 0;

  // Command appender (`RenderCommandAppender`): queue address and index.
  int _commandQueue = 0;
  int _commandIndex = 0;

  // Job appender (`RenderJobAppender`): queue address and index.
  int _jobQueue = 0;
  int _jobIndex = 0;

  // Preallocated fetch data (`PreallocatedStructPool<RenderFetchData>`) -
  // indexes into [_fetchDataObjects].
  final List<RenderFetchData> _fetchDataObjects = <RenderFetchData>[];
  int _fetchDataPtr = 0;
  int _fetchDataEnd = 0;

  // Preallocated shared data pool (`PreallocatedBytePool`).
  int _sharedDataPtr = 0;
  int _sharedDataEnd = 0;

  /// Thread-pool that owns worker threads.
  BLThreadPool? threadPool;

  /// Worker threads acquired from [threadPool].
  List<BLThread?> workerThreads = <BLThread?>[];

  /// Native slots of the worker threads (`_work_data_storage`).
  final List<int> _slots = <int>[];
  final List<int> _slotsRaw = <int>[];

  /// Work synchronization (native).
  int _synchronizationRaw = 0;
  late WorkerSynchronization synchronization;

  /// Indicates that a worker manager is active.
  bool isActive = false;

  /// Number of worker threads.
  int threadCount = 0;

  /// Number of bands.
  int bandCount = 0;

  /// Batch id, an incrementing number that is assigned to FetchData.
  int batchId = 1;

  /// Number of commands in the queue.
  int commandQueueCount = 0;

  /// Maximum number of commands in a queue.
  int commandQueueLimit = 0;

  /// Count of data slots.
  int stateSlotCount = 0;

  /// The edge region of the attachment and the size of a slice (words).
  VirtualRegion? region;
  Int32List? regionView;
  int sliceWords = 0;

  /// Unique id of the attachment.
  int contextId = 0;

  /// The Dart objects retained by the current batch (handle tables).
  final List<RenderFetchData> fetchDataHandles = <RenderFetchData>[];
  final List<BLImagePrivateImpl> maskHandles = <BLImagePrivateImpl>[];

  /// The native band phase (mode B), null when the workers are isolates.
  NativeBandPhase? nativeBands;

  /// The worker slot of thread [i].
  int slot(int i) => _slots[i];

  // Explicit Initialization
  // -----------------------

  /// `init(ctx_impl, create_info)` - [bandHeight], [bandCount] and
  /// [commandQuantizationShift] are the context's; [jit] selects JIT
  /// pipelines; [onError] accumulates errors to the user thread's work
  /// data.
  BLResult init(
      BLContextCreateInfo createInfo,
      int bandHeight,
      int bandCount,
      int commandQuantizationShift,
      bool jit,
      BLResult Function(BLResult) onError,
      {NativeBandCode? nativeBandCode}) {
    final int initFlags = createInfo.flags;
    int threadCount = createInfo.threadCount;
    int commandQueueLimit =
        (createInfo.commandQueueLimit + kRenderQueueCapacity - 1) &
            ~(kRenderQueueCapacity - 1);

    assert(!isActive);
    assert(threadCount > 0);

    // We must enforce some hard limit here...
    if (threadCount > BLRuntimeLimits.kMaxThreadCount) {
      threadCount = BLRuntimeLimits.kMaxThreadCount;
    }

    // If the command queue limit is not specified, use the default.
    if (commandQueueLimit == 0) {
      commandQueueLimit = blRasterContextDefaultCommandQueueLimit;
    }

    // We count the user thread as a worker thread as well. In this case this
    // one doesn't need a separate work_data as it can use the
    // 'sync_work_data' owned by the rendering context.
    final int workerCount = threadCount - 1;

    // Fallback to synchronous rendering immediately if this combination was
    // selected.
    if (workerCount == 0 &&
        (initFlags & BLContextCreateFlags.kFallbackToSync) != 0) {
      return BLResultCode.kSuccess;
    }

    // Forces the zone-allocator to preallocate the first block of memory, if
    // not allocated yet.
    const int batchContextSize = RenderBatchLayout.kSizeOf +
        RenderJobQueueLayout.kSizeOf +
        RenderCommandQueueLayout.kSizeOf;
    if (!allocator.ensure(batchContextSize)) {
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    contextId = BLRasterMtDebug.nextContextId();
    final (int syncRaw, int syncAddress) =
        NativeMem.allocAligned(WorkerSynchronizationLayout.kSizeOf);
    _synchronizationRaw = syncRaw;
    synchronization = WorkerSynchronization.initAt(syncAddress);

    int n = 0;
    if (nativeBandCode != null) {
      // Mode B: native threads run the band phase (the user thread runs the
      // jobs), only the user thread's edge slice is needed.
      final NativeBandPhase phase = NativeBandPhase(nativeBandCode);
      phase.acquireThreads(workerCount);
      n = phase.workerThreadCount;
      nativeBands = phase;
    } else if (workerCount != 0) {
      // Get global thread-pool or create an isolated one.
      final BLThreadPool pool = (initFlags &
                  BLContextCreateFlags.kIsolatedThreadPool) !=
              0
          ? blThreadPoolCreate(
              BLIsolateThreadBackend(<BLThreadFunc>[rasterWorkerThreadEntry]))
          : blThreadPoolGlobal().addRef();

      // Acquire threads passed to thread-pool.
      final BLThreadPoolReason reason = BLThreadPoolReason();
      final List<BLThread?> threads = List<BLThread?>.filled(workerCount, null);
      n = pool.acquireThreads(threads, workerCount, 0, reason);

      if (reason.value != BLResultCode.kSuccess) onError(reason.value);

      // The edge region: one slice per worker, the user thread included.
      if (n != 0 && !_reserveRegion(n + 1)) {
        onError(blMakeError(BLResultCode.kErrorOutOfMemory));
        pool.releaseThreads(threads, n);
        n = 0;
      }

      if (n == 0) {
        pool.release();

        // Fallback to synchronous rendering - nothing else to clean up as we
        // haven't initialized anything.
        if ((initFlags & BLContextCreateFlags.kFallbackToSync) != 0) {
          _freeSynchronization();
          return BLResultCode.kSuccess;
        }
      } else {
        // Initialize worker contexts.
        for (int i = 0; i < n; i++) {
          final (int raw, int address) =
              NativeMem.allocAligned(WorkerSlotLayout.kSizeOf);
          _slotsRaw.add(raw);
          _slots.add(address);
          _initSlot(address, i + 1, bandHeight, bandCount,
              commandQuantizationShift, jit);
        }
        threadPool = pool;
        workerThreads = threads;
      }
    }

    if (region == null && !_reserveRegion(1)) {
      _freeSynchronization();
      return blMakeError(BLResultCode.kErrorOutOfMemory);
    }

    this.threadCount = n;
    isActive = true;
    this.bandCount = bandCount;
    this.commandQueueLimit = commandQueueLimit;

    initFirstBatch();
    return BLResultCode.kSuccess;
  }

  bool _reserveRegion(int slices) {
    int sliceBytes = _preferredSliceBytes;
    while (sliceBytes >= _minSliceBytes) {
      final VirtualRegion? r = VirtualRegion.reserve(sliceBytes * slices);
      if (r != null) {
        region = r;
        sliceWords = sliceBytes >> 2;
        regionView = Pointer<Int32>.fromAddress(r.address)
            .asTypedList((sliceBytes * slices) >> 2);
        return true;
      }
      sliceBytes >>= 1;
    }
    return false;
  }

  void _initSlot(int s, int workerId, int bandHeight, int bandCount,
      int commandQuantizationShift, bool jit) {
    NativeMem.fill(s, WorkerSlotLayout.kSizeOf, 0);
    NativeMem.setU32(s + WorkerSlotLayout.kWorkerId, workerId);
    NativeMem.setU64(s + WorkerSlotLayout.kContextId, contextId);
    NativeMem.setU64(
        s + WorkerSlotLayout.kSynchronization, synchronization.address);
    NativeMem.setU32(s + WorkerSlotLayout.kBandHeight, bandHeight);
    NativeMem.setU32(s + WorkerSlotLayout.kBandCount, bandCount);
    NativeMem.setU32(s + WorkerSlotLayout.kCommandQuantizationShift,
        commandQuantizationShift);
    NativeMem.setU32(s + WorkerSlotLayout.kWorkZoneBlockSize, 65536);
    final VirtualRegion r = region!;
    NativeMem.setU64(s + WorkerSlotLayout.kRegionBase, r.address);
    NativeMem.setU64(s + WorkerSlotLayout.kRegionSize, r.size);
    NativeMem.setU64(s + WorkerSlotLayout.kSliceStart, workerId * sliceWords);
    NativeMem.setU64(
        s + WorkerSlotLayout.kSliceEnd, (workerId + 1) * sliceWords);
    NativeMem.setU32(s + WorkerSlotLayout.kPipeKind, jit ? 1 : 0);
  }

  void _freeSynchronization() {
    if (_synchronizationRaw != 0) {
      synchronization.destroy();
      NativeMem.free(_synchronizationRaw);
      _synchronizationRaw = 0;
    }
  }

  /// Writes the destination and the pixel origin (`init_context_data()`) to
  /// the slot of thread [i]; [dstBase] is the address of the pixel buffer.
  void initSlotContextData(int i, int dstBase, int dstLength, int pixelOffset,
      int stride, int w, int h, int format, int flags, int ox, int oy) {
    final int s = _slots[i];
    NativeMem.setU64(s + WorkerSlotLayout.kDstBase, dstBase);
    NativeMem.setU64(s + WorkerSlotLayout.kDstLength, dstLength);
    NativeMem.setI64(s + WorkerSlotLayout.kDstPixelOffset, pixelOffset);
    NativeMem.setI64(s + WorkerSlotLayout.kDstStride, stride);
    NativeMem.setI32(s + WorkerSlotLayout.kDstWidth, w);
    NativeMem.setI32(s + WorkerSlotLayout.kDstHeight, h);
    NativeMem.setU32(s + WorkerSlotLayout.kDstFormat, format);
    NativeMem.setU32(s + WorkerSlotLayout.kDstFlags, flags);
    NativeMem.setI32(s + WorkerSlotLayout.kPixelOriginX, ox);
    NativeMem.setI32(s + WorkerSlotLayout.kPixelOriginY, oy);
    NativeMem.setU32(s + WorkerSlotLayout.kChaosSeed,
        BLRasterMtDebug.chaosSeed == 0 ? 0 : BLRasterMtDebug.chaosSeed + i + 1);
  }

  /// `init_batch(batch)` of the work data of thread [i].
  void initSlotBatch(int i, int batch) {
    NativeMem.setU64(_slots[i] + WorkerSlotLayout.kBatch, batch);
  }

  /// `init_first_batch()`.
  void initFirstBatch() {
    final int batch = allocator.allocZeroed(RenderBatchLayout.kSizeOf, 64);

    // We have preallocated enough, cannot happen.
    assert(batch != 0);

    final int commandQueue = newCommandQueue();
    final int jobQueue = newJobQueue();
    _listReset(batch + RenderBatchLayout.kCommandListFirst, commandQueue);
    _listReset(batch + RenderBatchLayout.kJobListFirst, jobQueue);

    currentBatch = batch;
    _jobQueue = jobQueue;
    _jobIndex = 0;
    _commandQueue = commandQueue;
    _commandIndex = 0;

    _fetchDataPtr = 0;
    _fetchDataEnd = 0;
    preallocateFetchDataPool();
    preallocateSharedDataPool();

    commandQueueCount = 0;
    stateSlotCount = 0;
  }

  /// `reset()` - releases all acquired threads and destroys all work
  /// contexts.
  ///
  /// It's only safe to call `reset()` after all threads have finalized
  /// their work.
  void reset() {
    if (!isActive) return;
    isActive = false;

    if (nativeBands != null) {
      nativeBands!.dispose();
      nativeBands = null;
      threadCount = 0;
    }

    final BLThreadPool? pool = threadPool;
    if (pool != null) {
      pool.releaseThreads(workerThreads, threadCount);
      pool.release();

      threadPool = null;
      workerThreads = <BLThread?>[];
      threadCount = 0;
    }

    for (final int raw in _slotsRaw) {
      NativeMem.free(raw);
    }
    _slots.clear();
    _slotsRaw.clear();
    _freeSynchronization();

    region?.release();
    region = null;
    regionView = null;
    sliceWords = 0;

    allocator.reset();
    fetchDataHandles.clear();
    maskHandles.clear();

    commandQueueCount = 0;
    commandQueueLimit = 0;
    stateSlotCount = 0;
  }

  // ArenaList
  // ---------

  static void _listReset(int list, int node) {
    NativeMem.setU64(node, 0);
    NativeMem.setU64(node + 8, 0);
    NativeMem.setU64(list, node);
    NativeMem.setU64(list + 8, node);
  }

  static void _listAppend(int list, int node) {
    final int last = NativeMem.u64(list + 8);
    NativeMem.setU64(node, last);
    NativeMem.setU64(node + 8, 0);
    NativeMem.setU64(last + 8, node);
    NativeMem.setU64(list + 8, node);
  }

  // Command Data
  // ------------

  /// `current_command()`.
  @pragma('vm:prefer-inline')
  int get currentCommand =>
      _commandQueue +
      RenderCommandQueueLayout.kData +
      _commandIndex * RenderCommandLayout.kSize;

  /// The queue and index of the current command.
  int get commandQueue => _commandQueue;
  int get commandIndex => _commandIndex;

  /// `next_state_slot_index()`.
  int nextStateSlotIndex() => stateSlotCount++;

  /// `is_command_queue_full()`.
  bool get isCommandQueueFull => _commandIndex == kRenderQueueCapacity;

  /// `has_pending_commands()`.
  bool get hasPendingCommands {
    final int first =
        NativeMem.u64(currentBatch + RenderBatchLayout.kCommandListFirst);
    final int last =
        NativeMem.u64(currentBatch + RenderBatchLayout.kCommandListLast);
    return first != last || _commandIndex != 0;
  }

  /// `new_command_queue()`.
  int newCommandQueue() {
    final int q = allocator.alloc(
        (RenderCommandQueueLayout.kSizeOf + kAllocatorAlignment - 1) &
            ~(kAllocatorAlignment - 1),
        kAllocatorAlignment);
    if (q == 0) return 0;
    // `RenderCommandQueue()` - `reset()`.
    NativeMem.setU64(q + RenderCommandQueueLayout.kSize, 0);
    NativeMem.fill(q + RenderCommandQueueLayout.kFetchDataMarks, 32, 0);
    NativeMem.fill(q + RenderCommandQueueLayout.kQuantizedY0,
        kRenderQueueCapacity, kInvalidQuantizedCoordinate);
    return q;
  }

  /// `before_grow_command_queue()`.
  void beforeGrowCommandQueue() => commandQueueCount += kRenderQueueCapacity;

  /// `_grow_command_queue()`.
  BLResult growCommandQueue() {
    // Can only be called when the current command queue is full.
    assert(isCommandQueueFull);

    final int last =
        NativeMem.u64(currentBatch + RenderBatchLayout.kCommandListLast);
    NativeMem.setU64(last + RenderCommandQueueLayout.kSize, _commandIndex);
    _addBatchU32(RenderBatchLayout.kCommandCount, _commandIndex);

    final int q = newCommandQueue();
    if (q == 0) return blMakeError(BLResultCode.kErrorOutOfMemory);

    _listAppend(currentBatch + RenderBatchLayout.kCommandListFirst, q);
    _commandQueue = q;
    _commandIndex = 0;
    return BLResultCode.kSuccess;
  }

  /// `RenderCommandAppender::advance()`.
  @pragma('vm:prefer-inline')
  void advanceCommand() {
    assert(!isCommandQueueFull);
    _commandIndex++;
  }

  /// `RenderCommandAppender::mark_fetch_data(v)`.
  void markFetchData(int v) {
    if (v == 0) return;
    final int w = _commandQueue +
        RenderCommandQueueLayout.kFetchDataMarks +
        (_commandIndex >> 6) * 8;
    NativeMem.setU64(w, NativeMem.u64(w) | (1 << (_commandIndex & 63)));
  }

  /// `RenderCommandAppender::initQuantizedY0(qy0)`.
  void initQuantizedY0(int qy0) => NativeMem.setU8(
      _commandQueue + RenderCommandQueueLayout.kQuantizedY0 + _commandIndex,
      qy0);

  /// Stores the pipeline signature of the current command (the port's
  /// addition, see [RenderCommandQueueLayout.kSignatures]).
  void initSignature(int signature) => NativeMem.setU32(
      _commandQueue + RenderCommandQueueLayout.kSignatures + _commandIndex * 4,
      signature);

  void _addBatchU32(int offset, int n) {
    final int a = currentBatch + offset;
    NativeMem.setU32(a, NativeMem.u32(a) + n);
  }

  // Job Data
  // --------

  /// `is_job_queue_full()`.
  bool get isJobQueueFull => _jobIndex == kRenderQueueCapacity;

  /// `new_job_queue()`.
  int newJobQueue() {
    final int q =
        allocator.alloc(RenderJobQueueLayout.kSizeOf, kAllocatorAlignment);
    if (q == 0) return 0;
    NativeMem.setU64(q + RenderJobQueueLayout.kSize, 0);
    return q;
  }

  /// `_grow_job_queue()`.
  BLResult growJobQueue() {
    // Can only be called when the current job queue is full.
    assert(isJobQueueFull);

    final int last =
        NativeMem.u64(currentBatch + RenderBatchLayout.kJobListLast);
    NativeMem.setU64(last + RenderJobQueueLayout.kSize, _jobIndex);
    _addBatchU32(RenderBatchLayout.kJobCount, _jobIndex);

    final int q = newJobQueue();
    if (q == 0) return blMakeError(BLResultCode.kErrorOutOfMemory);

    _listAppend(currentBatch + RenderBatchLayout.kJobListFirst, q);
    _jobQueue = q;
    _jobIndex = 0;
    return BLResultCode.kSuccess;
  }

  /// `add_job(job)`.
  void addJob(int job) {
    assert(!isJobQueueFull);
    NativeMem.setU64(
        _jobQueue + RenderJobQueueLayout.kData + _jobIndex * 8, job);
    _jobIndex++;
  }

  // Fetch Data
  // ----------

  /// `is_fetch_data_pool_exhausted()`.
  bool get isFetchDataPoolExhausted => _fetchDataPtr >= _fetchDataEnd;

  /// `_preallocate_fetch_data_pool()`.
  void preallocateFetchDataPool() {
    _fetchDataEnd = _fetchDataPtr + 32;
    while (_fetchDataObjects.length < _fetchDataEnd) {
      _fetchDataObjects.add(RenderFetchData());
    }
  }

  /// `_fetch_data_pool.ptr`.
  RenderFetchData get fetchDataPoolCurrent => _fetchDataObjects[_fetchDataPtr];

  /// `_fetch_data_pool.advance()`.
  void advanceFetchDataPool() {
    assert(!isFetchDataPoolExhausted);
    _fetchDataPtr++;
  }

  /// Adds [fd] to the handle table of the batch and returns its handle.
  int addFetchDataHandle(RenderFetchData fd) {
    fetchDataHandles.add(fd);
    return fetchDataHandles.length - 1;
  }

  // Shared Data
  // -----------

  /// `is_shared_data_pool_exhausted()`.
  bool get isSharedDataPoolExhausted => _sharedDataPtr >= _sharedDataEnd;

  /// `_preallocate_shared_data_pool()`.
  BLResult preallocateSharedDataPool() {
    const int kMinimumSize = _kCombinedStateSize;
    const int kDefaultSize = _kCombinedStateSize * 20;
    const int kExtraSize = _kCombinedStateSize;

    allocator.align(16);

    final int remaining = allocator.remainingSize;
    int n = kDefaultSize;

    // Just consume everything in case the buffer is not long enough to hold
    // the `default_size`, however, also check whether it can hold
    // `minimum_byte_count`.
    if (remaining >= kMinimumSize + kExtraSize &&
        remaining < kDefaultSize + kExtraSize) {
      n = remaining - kExtraSize;
    }

    final int p = allocator.alloc(n + kExtraSize, 16);
    if (p == 0) return blMakeError(BLResultCode.kErrorOutOfMemory);

    _sharedDataPtr = p;
    _sharedDataEnd = p + n;
    return BLResultCode.kSuccess;
  }

  /// `allocate_from_shared_data_pool(size)`.
  int allocateFromSharedDataPool(int size) {
    final int p = _sharedDataPtr;
    _sharedDataPtr += size;
    return p;
  }

  // Work Batch
  // ----------

  /// `current_batch_id()`.
  int get currentBatchId => batchId;

  /// `is_batch_full()`.
  bool get isBatchFull => commandQueueCount >= commandQueueLimit;

  /// `finalize_batch()`.
  void finalizeBatch() {
    final int lastJobQueue =
        NativeMem.u64(currentBatch + RenderBatchLayout.kJobListLast);
    final int lastCommandQueue =
        NativeMem.u64(currentBatch + RenderBatchLayout.kCommandListLast);

    NativeMem.setU64(lastJobQueue + RenderJobQueueLayout.kSize, _jobIndex);
    NativeMem.setU64(
        lastCommandQueue + RenderCommandQueueLayout.kSize, _commandIndex);

    NativeMem.setU32(
        currentBatch + RenderBatchLayout.kWorkerCount, threadCount + 1);
    _addBatchU32(RenderBatchLayout.kJobCount, _jobIndex);
    _addBatchU32(RenderBatchLayout.kCommandCount, _commandIndex);
    NativeMem.setU32(
        currentBatch + RenderBatchLayout.kStateSlotCount, stateSlotCount);
    NativeMem.setU32(currentBatch + RenderBatchLayout.kBandCount, bandCount);

    if (++batchId > 0xFFFFFFFF) batchId = 1;

    commandQueueCount = 0;
    stateSlotCount = 0;
  }
}
