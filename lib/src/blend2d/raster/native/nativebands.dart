// The native band phase driven from Dart (doc/design_multithread.md, mode B
// variant B1 - edges are built by the producer, the bands are processed by
// generated code on the calling thread and on native worker threads).
//
// [NativeBandBatch] records the render commands of the synchronous
// context (box fills, masked box fills and analytic fills of JIT pipelines)
// in the native layouts of nativebatchlayout.dart instead of executing
// them; [NativeBandRenderer.flush] processes the batch: band `b` is
// rendered by worker `b mod (n + 1)` with the generated `process_bands()`
// (bandprocemitter.dart), worker 0 being the calling thread and workers
// 1..n native threads (threading/nativethread.dart).
//
// This is the port's bridge until the asynchronous context (phase 1) records
// its batches in native memory: it keeps the order of the commands (a
// command that can't run natively flushes the batch first and runs in
// Dart) and the output of the synchronous context, except where upstream's
// asynchronous context differs from its synchronous one (box fills split
// per band, `FillBoxMaskA` choosing the opposite mask command type for
// alpha >= 255 as upstream's `CommandProcAsync`, see the design document).
// Limits of the bridge (documented deviations): styles, masks and pattern
// images are not retained by the batch, so they must not be modified
// before [NativeBandRenderer.flush]; a pattern whose source is the
// destination sees the pixels at flush time.

import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:ffi/ffi.dart' as ffi;

import '../../core/geometry.dart';
import '../../core/image.dart';
import '../../core/result.dart';
import '../../pipeline/jit/jit.dart' show JitPipelineCall, PipeLayout;
import '../../pipeline/pipedefs.dart';
import '../../support/nativememory.dart';
import '../../threading/atomic.dart';
import '../../threading/futex.dart';
import '../../threading/nativethread.dart';
import '../../threading/thread.dart';
import '../../threading/threadpool.dart';
import '../edgestorage.dart';
import '../rastercontext.dart' show BLRasterContextImpl;
import '../rendercommand.dart' show RenderCommandFillBoxMaskA;
import '../mtlayout.dart' show NativeMem;
import '../workdata.dart';
import '../workersynchronization.dart';
import 'bandprocemitter.dart';
import 'nativebatchlayout.dart';
import 'nativecodegen.dart';
import 'rasteremitter.dart';

typedef _ProcN = Uint32 Function(Pointer<Void>);
typedef _ProcD = int Function(Pointer<Void>);

/// A chunked native arena: allocations never move, [reset] keeps the
/// first chunk.
final class NativeArena {
  NativeArena([this.chunkSize = 256 * 1024]);

  final int chunkSize;
  final List<Pointer<Uint8>> _chunks = <Pointer<Uint8>>[];
  final List<int> _sizes = <int>[];
  int _chunk = -1;
  int _ptr = 0;
  int _end = 0;

  /// Allocates [size] zeroed bytes aligned to [alignment] (a power of 2).
  int alloc(int size, [int alignment = 16]) {
    int p = (_ptr + alignment - 1) & ~(alignment - 1);
    if (_chunk < 0 || p + size > _end) {
      _next(size + alignment);
      p = (_ptr + alignment - 1) & ~(alignment - 1);
    }
    _ptr = p + size;
    Pointer<Uint8>.fromAddress(p).asTypedList(size).fillRange(0, size, 0);
    return p;
  }

  void _next(int minSize) {
    // Reuse the next chunk if it is large enough.
    while (++_chunk < _chunks.length) {
      if (_sizes[_chunk] >= minSize) {
        _ptr = _chunks[_chunk].address;
        _end = _ptr + _sizes[_chunk];
        return;
      }
    }
    final int size = minSize > chunkSize ? minSize : chunkSize;
    final Pointer<Uint8> p = ffi.calloc<Uint8>(size);
    _chunks.add(p);
    _sizes.add(size);
    _chunk = _chunks.length - 1;
    _ptr = p.address;
    _end = _ptr + size;
  }

  /// Invalidates all allocations.
  void reset() {
    _chunk = -1;
    _ptr = 0;
    _end = 0;
  }

  void dispose() {
    for (final Pointer<Uint8> p in _chunks) {
      ffi.calloc.free(p);
    }
    _chunks.clear();
    _sizes.clear();
    reset();
  }
}

/// The generated band-phase functions of the host (one per process and
/// isolate; the code is never released, native threads may run it).
final class NativeBandCode {
  NativeBandCode._(NativeCodeGen gen) {
    final JitFunction proc = gen.compile(
        NativeCodeGen.sig(<TypeId>[TypeId.uintPtr], TypeId.uint32),
        emitProcessBands);
    processBandsAddress = proc.address;
    final Pointer<NativeFunction<_ProcN>> p =
        proc.pointer.cast<NativeFunction<_ProcN>>();
    processBandsLeaf = p.asFunction<_ProcD>(isLeaf: true);
    processBands = p.asFunction<_ProcD>();
    workerEntryAddress = gen
        .compile(NativeCodeGen.sig(<TypeId>[TypeId.uintPtr, TypeId.uintPtr]),
            (UniCompiler uc, FuncNode f) {
      _emitBandWorkerEntry(uc, processBandsAddress);
    }).address;
  }

  static NativeBandCode? _instance;

  /// The code (null on hosts without [NativeBandSupport] or without the
  /// native thread primitives).
  static NativeBandCode? get instance {
    if (!NativeBandSupport.isAvailable) return null;
    return _instance ??= NativeBandCode._(NativeCodeGen(JitRuntime()));
  }

  /// `uint32_t process_bands(NativeWorkData*)`.
  late final int processBandsAddress;
  late final _ProcD processBands;
  late final _ProcD processBandsLeaf;

  /// `void entry(BLThread*, NativeWorkData*)` (`worker_thread_entry()`):
  /// runs `process_bands()` and `WorkerSynchronization::thread_done()`.
  late final int workerEntryAddress;
}

/// `WorkerSynchronization` subset of the band phase (native, 2 cache
/// lines): `threads_running_count` and `futex_bands_finished`, plus the
/// port's batch-done callback (pipelined batches: `void f(int64_t seq)`,
/// a `NativeCallable.listener` of `BLContext.flushAsync()`, called by the
/// last worker of a batch with [kBatchSeq] before it signals
/// `futex_bands_finished`).
abstract final class NativeBandSyncLayout {
  static const int kThreadsRunningCount = 0;
  static const int kOnBatchDone = 8;
  static const int kBatchSeq = 16;
  static const int kFutexBandsFinished = 64;
  static const int kSize = 128;
}

/// `NativeWorkData` field holding the address of the synchronization block.
const int kNativeWorkDataSync = 600;

/// Emits `worker_thread_entry(thread, work_data)`.
void _emitBandWorkerEntry(UniCompiler uc, int processBands) {
  final NativeGpGen g = NativeGpGen(uc);
  final BaseReg thread = g.g64('thread');
  final BaseReg wd = g.g64('wd');
  uc.setArg(0, thread);
  uc.setArg(1, wd);
  final NativeThreadCode code = NativeThreadCode.instance!;

  final BaseReg fn = g.g64('fn');
  final BaseReg ret = g.g32('ret');
  g.mov(fn, Imm(processBands));
  g.callPtrArgs(fn, <BaseReg>[wd], ret32: ret);

  // WorkerSynchronization::thread_done().
  final BaseReg sync = g.g64('sync');
  final BaseReg addr = g.g64('addr');
  final BaseReg v = g.g64('v');
  final BaseReg prev = g.g32('prev');
  g.load64(sync, wd, kNativeWorkDataSync);
  g.add(addr, sync, const Imm(NativeBandSyncLayout.kThreadsRunningCount));
  g.mov(v, const Imm(0xFFFFFFFF));
  g.mov(fn, Imm(code.atomicAdd32));
  g.callPtrArgs(fn, <BaseReg>[addr, v], ret32: prev);
  final Label lDone = g.newLabel();
  g.jIf(lDone, UniCondition.cmp_ne(prev, const Imm(1)));

  // The batch-done callback (before the batch is signaled as finished: the
  // producer may release the callback once it sees the batch finished).
  final Label lNoCallback = g.newLabel();
  g.load64(fn, sync, NativeBandSyncLayout.kOnBatchDone);
  g.jIf(lNoCallback, UniCondition.cmp_eq(fn, const Imm(0)));
  g.load64(v, sync, NativeBandSyncLayout.kBatchSeq);
  g.callPtrArgs(fn, <BaseReg>[v]);
  g.bind(lNoCallback);

  g.add(addr, sync, const Imm(NativeBandSyncLayout.kFutexBandsFinished));
  g.mov(v, const Imm(1));
  g.mov(fn, Imm(code.atomicAdd32));
  g.callPtrArgs(fn, <BaseReg>[addr, v], ret32: prev);
  g.mov(fn, Imm(code.futexWakeOne));
  g.callPtrArgs(fn, <BaseReg>[addr]);
  g.bind(lDone);
  uc.ret();
}

/// A batch of commands in native memory (see the file comment).
final class NativeBandBatch {
  NativeBandBatch(
      {required this.bandHeight,
      required this.bandCount,
      required this.quantizationShiftAA,
      required this.dstWidth});

  final int bandHeight;
  final int bandCount;
  final int quantizationShiftAA;
  final int dstWidth;

  int get quantizationShiftFp => quantizationShiftAA + 8;

  final NativeArena arena = NativeArena();

  /// The edge memory (word-addressed, word 0 is `nullptr`).
  Int32List _edges = Int32List(0);
  int _edgesAddress = 0;
  int _edgeWords = 4;
  Pointer<Uint8> _edgesRaw = nullptr;

  int _firstQueue = 0;
  int _queue = 0;
  int _queueSize = 0;

  /// Number of recorded commands.
  int commandCount = 0;

  /// Number of analytic commands (`state_slot_count`).
  int stateSlotCount = 0;

  /// Number of edge vectors (bounds the active edges of a worker).
  int vectorCount = 0;

  final Map<Object, int> _luts = Map<Object, int>.identity();

  int get edgeBase => _edgesAddress;

  /// The first command queue (`_command_list.first()`).
  int get firstQueue => _firstQueue;

  bool get isEmpty => commandCount == 0;

  /// The next command (zeroed), appending a queue when needed.
  int _newCommand(int qy0) {
    if (_queue == 0 || _queueSize == NativeCommandQueueLayout.kCapacity) {
      final int q = arena.alloc(NativeCommandQueueLayout.kSize, 64);
      Pointer<Uint8>.fromAddress(q + NativeCommandQueueLayout.kQuantizedY0)
          .asTypedList(256)
          .fillRange(0, 256, 0xFF);
      if (_queue != 0) {
        _setU64(_queue + NativeCommandQueueLayout.kSizeField, _queueSize);
        _setU64(_queue + NativeCommandQueueLayout.kNext, q);
      } else {
        _firstQueue = q;
      }
      _queue = q;
      _queueSize = 0;
    }
    final int index = _queueSize++;
    Pointer<Uint8>.fromAddress(
            _queue + NativeCommandQueueLayout.kQuantizedY0 + index)
        .value = qy0 & 0xFF;
    commandCount++;
    return _queue +
        NativeCommandQueueLayout.kCommands +
        index * NativeCommandLayout.kSize;
  }

  /// Stores the queue size of the last queue (`finalize_batch()`).
  void finalize() {
    if (_queue != 0) {
      _setU64(_queue + NativeCommandQueueLayout.kSizeField, _queueSize);
    }
  }

  static void _setU64(int address, int v) =>
      Pointer<Uint64>.fromAddress(address).value = v;
  static void _setU32(int address, int v) =>
      Pointer<Uint32>.fromAddress(address).value = v & 0xFFFFFFFF;
  static void _setI32(int address, int v) =>
      Pointer<Int32>.fromAddress(address).value = v;

  /// Initializes the common members of a command.
  void _initCommand(
      int cmd, int type, int alpha, DispatchData dd, FetchData fetchData) {
    _setU32(cmd + NativeCommandLayout.kAlpha, alpha);
    Pointer<Uint8>.fromAddress(cmd + NativeCommandLayout.kType).value = type;
    _setU64(cmd + NativeCommandLayout.kFillFunc, dd.nativeFillFunc);
    final int fetchType = Signature(dd.nativeSignature).fetchType;
    if (fetchType == FetchType.kSolid) {
      _setU64(cmd + NativeCommandLayout.kSource, fetchData.solid.prgb64);
    } else {
      // The fetch data is shared by consecutive commands with the same
      // style (upstream retains one `RenderFetchData` per style and batch);
      // gradient LUTs are shared by every command of the batch using the
      // same LUT.
      final PipeLayout layout = PipeLayout.p64;
      final int size = layout.fetchDataSize;
      final Uint8List scratch = _fetchScratch;
      scratch.fillRange(0, size, 0);
      _lutSource = fetchType >= FetchType.kGradientAnyFirst &&
              fetchType <= FetchType.kGradientAnyLast
          ? fetchData.gradient.lut.data
          : null;
      if (fetchType >= FetchType.kPatternAnyFirst &&
          fetchType <= FetchType.kPatternAnyLast) {
        _retained.add(fetchData.pattern.src.pixelData);
      }
      JitPipelineCall.writeFetchData(fetchType, fetchData, layout,
          ByteData.sublistView(scratch, 0, size), _alloc);
      int fd = _lastFetchData;
      if (fd == 0 || !_sameBytes(scratch, fd, size)) {
        fd = arena.alloc(size, 16);
        Pointer<Uint8>.fromAddress(fd)
            .asTypedList(size)
            .setRange(0, size, scratch);
        _lastFetchData = fd;
      }
      _setU64(cmd + NativeCommandLayout.kSource, fd);
      Pointer<Uint8>.fromAddress(cmd + NativeCommandLayout.kFlags).value =
          NativeCommandFlags.kHasStyleFetchData;
    }
  }

  final Uint8List _fetchScratch = Uint8List(1024);
  int _lastFetchData = 0;

  /// The pixel buffers of the pattern sources referenced by native addresses
  /// in the fetch data of the batch, kept reachable until the batch is
  /// reset: they are native memory freed by a finalizer, so a pattern the
  /// caller drops before the flush would otherwise be freed by a GC while the
  /// commands still point to it (the native band test failed intermittently).
  final List<Object> _retained = <Object>[];
  TypedData? _lutSource;

  /// Whether the [size] bytes (a multiple of 8) of [a] equal the native
  /// bytes at [address].
  static bool _sameBytes(Uint8List a, int address, int size) {
    final Uint64List x = a.buffer.asUint64List(a.offsetInBytes, size >> 3);
    final Uint64List y =
        Pointer<Uint64>.fromAddress(address).asTypedList(size >> 3);
    for (int i = 0; i < x.length; i++) {
      if (x[i] != y[i]) return false;
    }
    return true;
  }

  int _alloc(int size, bool lut) {
    // A gradient LUT is filled once when it is created (BLGradientLUT) and
    // never changes: one copy per LUT and batch.
    final TypedData? src = _lutSource;
    if (lut && src != null) {
      final int? cached = _luts[src];
      if (cached != null) return -cached;
      return _luts[src] = arena.alloc(size, 64);
    }
    return arena.alloc(size, 64);
  }

  void _box(int cmd, BLBoxI box) {
    _setI32(cmd + NativeCommandLayout.kBoxX0, box.x0);
    _setI32(cmd + NativeCommandLayout.kBoxY0, box.y0);
    _setI32(cmd + NativeCommandLayout.kBoxX1, box.x1);
    _setI32(cmd + NativeCommandLayout.kBoxY1, box.y1);
  }

  /// `fill_clipped_box_a<kAsync>()`.
  void addFillBoxA(
      int alpha, BLBoxI boxA, DispatchData dd, FetchData fetchData) {
    final int cmd = _newCommand(boxA.y0 >> quantizationShiftAA);
    _initCommand(cmd, NativeCommandType.kFillBoxA, alpha, dd, fetchData);
    _box(cmd, boxA);
  }

  /// `fill_clipped_box_u<kAsync>()`.
  void addFillBoxU(
      int alpha, BLBoxI boxU, DispatchData dd, FetchData fetchData) {
    final int cmd = _newCommand(boxU.y0 >> quantizationShiftFp);
    _initCommand(cmd, NativeCommandType.kFillBoxU, alpha, dd, fetchData);
    _box(cmd, boxU);
  }

  /// `fill_clipped_box_masked_a<kAsync>()` ([maskPixels] is the native
  /// address of row 0 of the mask image).
  void addFillBoxMaskA(int alpha, RenderCommandFillBoxMaskA payload,
      int maskPixels, DispatchData dd, FetchData fetchData) {
    final BLBoxI boxA = payload.boxI;
    final int cmd = _newCommand(boxA.y0 >> quantizationShiftAA);
    _initCommand(cmd, NativeCommandType.kFillBoxMaskA, alpha, dd, fetchData);
    _box(cmd, boxA);
    final int img = arena.alloc(NativeMaskImageLayout.kSize, 8);
    final BLImagePrivateImpl maskImpl = payload.maskImageI!;
    _setU64(img + NativeMaskImageLayout.kPixelData, maskPixels);
    _setU64(img + NativeMaskImageLayout.kStride, maskImpl.stride);
    _setU32(img + NativeMaskImageLayout.kDepth, maskImpl.depth);
    _setU64(cmd + NativeCommandLayout.kMaskImage, img);
    _setI32(cmd + NativeCommandLayout.kMaskOffsetX, payload.maskOffsetI.x);
    _setI32(cmd + NativeCommandLayout.kMaskOffsetY, payload.maskOffsetI.y);
  }

  void _ensureEdgeWords(int words) {
    if (_edgeWords + words <= _edges.length) return;
    int n = _edges.isEmpty ? 64 * 1024 : _edges.length * 2;
    while (n < _edgeWords + words) {
      n *= 2;
    }
    // The edge memory of a batch never moves once a command references it
    // (word indexes are relative to its base, which the workers read at
    // flush time), so growing just copies.
    final Pointer<Uint8> raw = ffi.calloc<Uint8>(n * 4 + 64);
    final Int32List view =
        Pointer<Int32>.fromAddress((raw.address + 63) & ~63).asTypedList(n);
    if (_edges.isNotEmpty) view.setRange(0, _edgeWords, _edges);
    if (_edgesRaw != nullptr) ffi.calloc.free(_edgesRaw);
    _edgesRaw = raw;
    _edges = view;
    _edgesAddress = (raw.address + 63) & ~63;
  }

  /// `fill_clipped_edges<kAsync>()`: copies the edges of [storage] (in
  /// [zone]) flattened in band order (`flatten_edge_links()`) and resets
  /// the storage as the synchronous fill does.
  void addFillAnalytic(int alpha, EdgeStorage storage, EdgeArena zone,
      int fillRule, DispatchData dd, FetchData fetchData) {
    final BLBoxI bbox = storage.boundingBox;
    final int cmd = _newCommand(bbox.y0 >> quantizationShiftFp);
    _initCommand(cmd, NativeCommandType.kFillAnalytic, alpha, dd, fetchData);

    final int bandStart = storage.bandStartFromBBox();
    final int bandEnd = storage.bandEndFromBBox();
    final Int32List bandLists = storage.bandEdges;
    final Int32List mem = zone.mem;

    int words = 0;
    for (int b = bandStart; b < bandEnd; b++) {
      for (int e = bandLists[b * 2]; e != 0; e = EdgeVector.next(mem, e)) {
        words += EdgeVector.kPts + EdgeVector.count(mem, e) * 2;
      }
    }
    _ensureEdgeWords(words);
    final Int32List out = _edges;
    int first = 0;
    int prev = -1;
    int q = _edgeWords;
    for (int b = bandStart; b < bandEnd; b++) {
      for (int e = bandLists[b * 2]; e != 0; e = EdgeVector.next(mem, e)) {
        final int n = EdgeVector.kPts + EdgeVector.count(mem, e) * 2;
        out.setRange(q, q + n, mem, e);
        out[q + EdgeVector.kNext] = 0;
        if (prev < 0) {
          first = q;
        } else {
          out[prev + EdgeVector.kNext] = q;
        }
        prev = q;
        q += n;
        vectorCount++;
      }
      bandLists[b * 2] = 0;
      bandLists[b * 2 + 1] = 0;
    }
    _edgeWords = q;

    _setU64(cmd + NativeCommandLayout.kAnalyticEdges, first);
    _setU32(cmd + NativeCommandLayout.kAnalyticFillRule, fillRule);
    _setI32(cmd + NativeCommandLayout.kAnalyticFixedY0, bbox.y0);
    _setU32(cmd + NativeCommandLayout.kAnalyticStateSlot, stateSlotCount++);
  }

  /// Forgets all commands (the memory is kept).
  void reset() {
    arena.reset();
    _firstQueue = 0;
    _queue = 0;
    _queueSize = 0;
    commandCount = 0;
    stateSlotCount = 0;
    vectorCount = 0;
    _edgeWords = 4;
    _luts.clear();
    _lastFetchData = 0;
    _retained.clear();
  }

  void dispose() {
    arena.dispose();
    if (_edgesRaw != nullptr) ffi.calloc.free(_edgesRaw);
    _edgesRaw = nullptr;
    _edges = Int32List(0);
  }
}

/// The per-worker native data of a [NativeBandPhase].
final class _Worker {
  _Worker(this.id) {
    raw = ffi.calloc<Uint8>(NativeWorkDataLayout.kSize + 64);
    address = (raw.address + 63) & ~63;
  }

  final int id;
  late final Pointer<Uint8> raw;
  late final int address;

  Uint64List bits = Uint64List(0);
  bool ownsZeroBuffer = false;
  Uint32List cells = Uint32List(0);
  Pointer<Uint8> scratch = nullptr;
  int scratchSize = 0;

  void ensureScratch(int size) {
    if (size <= scratchSize) return;
    if (scratch != nullptr) ffi.malloc.free(scratch);
    scratchSize = size > scratchSize * 2 ? size : scratchSize * 2;
    // Not zeroed: the slots are initialized in the first band of their
    // command, the pending bits are covered by the global mask until they
    // are written, active edges are initialized when allocated (a large
    // zeroed block would be written by `calloc()` on every allocation).
    scratch = ffi.malloc<Uint8>(scratchSize + 64);
  }

  void dispose() {
    if (scratch != nullptr) ffi.malloc.free(scratch);
    ffi.calloc.free(raw);
  }
}

/// The band phase of a batch in native memory (upstream's
/// `process_commands()` on every worker, doc/design_multithread.md mode B
/// variant B1): band `b` is processed by worker `b mod (n + 1)` with the
/// generated `process_bands()`, worker 0 being the calling thread and
/// workers 1..n native threads of [pool]. Used by the asynchronous
/// rendering context (raster/rastercontext_async.dart) and by
/// [NativeBandRenderer].
final class NativeBandPhase {
  NativeBandPhase(this.code, {this.pool});

  final NativeBandCode code;

  /// The pool of the native threads ([blNativeThreadPoolGlobal] by
  /// default).
  BLThreadPool? pool;

  final List<_Worker> _workers = <_Worker>[];
  final Pointer<Uint8> _syncRaw =
      ffi.calloc<Uint8>(NativeBandSyncLayout.kSize + 64);
  late final int _sync = (_syncRaw.address + 63) & ~63;
  final NativeScratchHolder _ctx = NativeScratchHolder();

  List<BLThread?> _threads = const <BLThread?>[];
  int _threadsAcquired = 0;

  /// Number of native worker threads acquired.
  int get workerThreadCount => _threadsAcquired;

  /// Acquires [n] native worker threads (once; fewer when the pool is
  /// exhausted, which doesn't change what is rendered).
  void acquireThreads(int n) {
    if (n <= 0 || _threadsAcquired == n) return;
    releaseThreads();
    final BLThreadPool p = pool ??= blNativeThreadPoolGlobal();
    _threads = List<BLThread?>.filled(n, null);
    final BLThreadPoolReason reason = BLThreadPoolReason();
    _threadsAcquired = p.acquireThreads(_threads, n, 0, reason);
  }

  /// Gives the worker threads back to their pool.
  void releaseThreads() {
    if (_threadsAcquired > 0) {
      pool!.releaseThreads(_threads, _threadsAcquired);
      _threadsAcquired = 0;
    }
  }

  _Worker _worker(int i) {
    while (_workers.length <= i) {
      _workers.add(_Worker(_workers.length));
    }
    return _workers[i];
  }

  /// Processes the bands of the `RenderBatch` at [batch] (its command list,
  /// band, command and state slot counts; `worker_count` is written here)
  /// and returns the accumulated error flags of the workers. [edgeBase] is
  /// the address of word 0 of the edge memory, [vectorCount] bounds the
  /// active edges of a worker, [bits0] / [cells0] are the zero buffer of
  /// the calling thread (native memory).
  int run(
      {required int batch,
      required int bandHeight,
      required int quantizationShiftAA,
      required ContextData ctxData,
      required int edgeBase,
      required int vectorCount,
      required Uint64List bits0,
      required Uint32List cells0}) {
    assert(!pipelined && !_running);
    final int workerCount = _threadsAcquired + 1;
    _prepare(workerCount, batch, bandHeight, quantizationShiftAA, ctxData,
        edgeBase, vectorCount, bits0, cells0);
    _running = true;
    _startThreads(1, workerCount);

    // The user thread is worker 0.
    code.processBands(Pointer<Void>.fromAddress(_workers[0].address));
    return _wait(workerCount, 1);
  }

  /// Pipelined batches (variant B3): starts the band phase of [batch] on
  /// the native threads only (worker `i` is thread `i`) and returns at
  /// once; [wait] waits for it. The arguments are [run]'s (the zero buffer
  /// of worker 0 is the first thread's own). [seq] is passed to the
  /// batch-done callback ([onBatchDone]).
  void start(
      {required int batch,
      required int bandHeight,
      required int quantizationShiftAA,
      required ContextData ctxData,
      required int edgeBase,
      required int vectorCount,
      required int seq}) {
    assert(pipelined && !_running && _threadsAcquired > 0);
    final int workerCount = _threadsAcquired;
    _prepare(workerCount, batch, bandHeight, quantizationShiftAA, ctxData,
        edgeBase, vectorCount, null, null);
    NativeMem.setU64(_sync + NativeBandSyncLayout.kBatchSeq, seq);
    NativeMem.setU64(_sync + NativeBandSyncLayout.kOnBatchDone, onBatchDone);
    runningBatchCallback = onBatchDone;
    _runningWorkers = workerCount;
    _running = true;
    _startThreads(0, workerCount);
  }

  /// Waits for the batch started by [start] and returns the accumulated
  /// error flags of its workers (0 when no batch is in flight).
  int wait() {
    if (!_running) return 0;
    return _wait(_runningWorkers, 0);
  }

  /// Whether a batch started by [start] is in flight (not waited for).
  bool get isRunning => _running;

  /// Whether the batch started by [start] is done (doesn't wait).
  bool get isDone =>
      !_running ||
      blAtomicFetchStrong32(Pointer<Uint32>.fromAddress(
              _sync + NativeBandSyncLayout.kThreadsRunningCount)) ==
          0;

  /// Native function `void f(int64_t seq)` called by the last worker of a
  /// pipelined batch (0: none), see [NativeBandSyncLayout].
  int onBatchDone = 0;

  /// The batch-done callback of the batch started by [start].
  int runningBatchCallback = 0;

  /// Whether the band phase runs pipelined (see [start]).
  bool pipelined = false;

  bool _running = false;
  int _runningWorkers = 0;

  /// Waits until no worker runs (at most [timeoutMs] milliseconds) and
  /// returns whether they are idle (`WorkerManager.reset()`).
  bool waitIdle(int timeoutMs) {
    if (!_running) return true;
    final Pointer<Uint32> running = Pointer<Uint32>.fromAddress(
        _sync + NativeBandSyncLayout.kThreadsRunningCount);
    final Stopwatch sw = Stopwatch()..start();
    for (;;) {
      final int n = blAtomicFetchStrong32(running);
      if (n == 0) {
        _running = false;
        return true;
      }
      if (sw.elapsedMilliseconds >= timeoutMs) return false;
      Futex.wait(running, n, 1000);
    }
  }

  /// Starts workers [first]..[end - 1] on threads `i - 1 + first`... (one
  /// per thread). A thread that can't take the work (busy: a bug) has its
  /// bands processed by the calling thread, so that the output and the
  /// barrier stay complete.
  void _startThreads(int first, int end) {
    final int threadBase = first == 0 ? 0 : -1;
    for (int i = first; i < end; i++) {
      final BLResult r = _threads[i + threadBase]!
          .runNative(code.workerEntryAddress, _workers[i].address);
      if (r != BLResultCode.kSuccess) {
        code.processBands(Pointer<Void>.fromAddress(_workers[i].address));
        _threadDone();
      }
    }
  }

  /// `WorkerSynchronization::thread_done()` from Dart.
  void _threadDone() {
    final Pointer<Uint32> running = Pointer<Uint32>.fromAddress(
        _sync + NativeBandSyncLayout.kThreadsRunningCount);
    if (blAtomicFetchSubStrong32(running) != 1) return;
    final Pointer<Uint32> finished = Pointer<Uint32>.fromAddress(
        _sync + NativeBandSyncLayout.kFutexBandsFinished);
    blAtomicFetchAddStrong32(finished);
    Futex.wakeOne(finished);
  }

  /// `wait_for_threads_to_finish()` of workers [first]..[workerCount - 1]
  /// and the error flags of all workers.
  int _wait(int workerCount, int first) {
    final Pointer<Uint32> finished = Pointer<Uint32>.fromAddress(
        _sync + NativeBandSyncLayout.kFutexBandsFinished);
    if (workerCount > first) {
      final Stopwatch? sw =
          WorkerSynchronization.watchdogMs > 0 ? (Stopwatch()..start()) : null;
      for (;;) {
        if (blAtomicFetchStrong32(finished) != 0) break;
        Futex.wait(finished, 0, WorkerSynchronization.kWaitSliceMs * 1000);
        if (sw != null &&
            sw.elapsedMilliseconds > WorkerSynchronization.watchdogMs) {
          throw WorkerWatchdogError('native band phase: threads_running_count='
              '${blAtomicFetchRelaxed32(Pointer<Uint32>.fromAddress(_sync + NativeBandSyncLayout.kThreadsRunningCount))}');
        }
      }
      blAtomicStoreRelaxed32(finished, 0);
    }
    _running = false;
    int errorFlags = 0;
    for (int i = 0; i < workerCount; i++) {
      errorFlags |= Pointer<Uint32>.fromAddress(
              _workers[i].address + NativeWorkDataLayout.kAccumulatedErrorFlags)
          .value;
    }
    return errorFlags;
  }

  void _prepare(
      int workerCount,
      int batch,
      int bandHeight,
      int quantizationShiftAA,
      ContextData ctxData,
      int edgeBase,
      int vectorCount,
      Uint64List? bits0,
      Uint32List? cells0) {
    final int dstWidth = ctxData.dst.size.w;
    final int commandCount =
        Pointer<Uint32>.fromAddress(batch + NativeBatchLayout.kCommandCount)
            .value;
    final int stateSlotCount =
        Pointer<Uint32>.fromAddress(batch + NativeBatchLayout.kStateSlotCount)
            .value;
    Pointer<Uint32>.fromAddress(batch + NativeBatchLayout.kWorkerCount).value =
        workerCount;

    // ContextData (shared, read-only during the band phase).
    final (int, int)? ctx =
        JitPipelineCall.nativeContextAndFetch(ctxData, FetchData(), 0);
    if (ctx == null) {
      throw StateError('the destination of a native band batch must be '
          'native memory');
    }
    final int ctxAddress = _ctx.copy(ctx.$1, PipeLayout.p64.contextDataSize);

    final int requiredWidth = (dstWidth + 1 + 4 + 3) & ~3;
    final int bitStride = ((requiredWidth ~/ 4 + 63) >> 6) * 8;
    final int cellStride = requiredWidth * 4;
    final int bh = bandHeight;
    final int scratchSize = stateSlotCount * 16 +
        ((commandCount + 63) >> 6) * 8 +
        128 +
        (vectorCount + 1) * NativeRasterLayout.kActiveEdgeSize;

    for (int i = 0; i < workerCount; i++) {
      final _Worker w = _worker(i);
      if (i == 0 && bits0 != null && cells0 != null) {
        w.bits = bits0;
        w.cells = cells0;
        w.ownsZeroBuffer = false;
      } else if (!w.ownsZeroBuffer ||
          w.bits.length < bh * (bitStride >> 3) ||
          w.cells.length < bh * (cellStride >> 2)) {
        w.bits = NativeMemory.allocUint64(bh * (bitStride >> 3),
            slack: bitStride + 256);
        w.cells = NativeMemory.allocUint32(bh * (cellStride >> 2),
            slack: cellStride + 1024);
        w.ownsZeroBuffer = true;
      }
      w.ensureScratch(scratchSize);
      final ByteData d = ByteData.sublistView(
          Pointer<Uint8>.fromAddress(w.address)
              .asTypedList(NativeWorkDataLayout.kSize));
      d.setUint32(NativeWorkDataLayout.kWorkerId, i, Endian.host);
      d.setUint32(NativeWorkDataLayout.kBandHeight, bh, Endian.host);
      d.setUint32(NativeWorkDataLayout.kCommandQuantizationShiftAA,
          quantizationShiftAA, Endian.host);
      d.setUint32(NativeWorkDataLayout.kDstWidth, dstWidth, Endian.host);
      d.setUint64(NativeWorkDataLayout.kBatch, batch, Endian.host);
      d.setUint64(NativeWorkDataLayout.kCtxData, ctxAddress, Endian.host);
      d.setUint64(NativeWorkDataLayout.kZeroBits,
          NativeMemory.addressOf(w.bits), Endian.host);
      d.setUint64(NativeWorkDataLayout.kBitStride, bitStride, Endian.host);
      d.setUint64(NativeWorkDataLayout.kZeroCells,
          NativeMemory.addressOf(w.cells), Endian.host);
      d.setUint64(NativeWorkDataLayout.kCellStride, cellStride, Endian.host);
      d.setUint64(NativeWorkDataLayout.kEdgeBase, edgeBase, Endian.host);
      final int scratch = (w.scratch.address + 63) & ~63;
      d.setUint64(NativeWorkDataLayout.kScratch, scratch, Endian.host);
      d.setUint64(
          NativeWorkDataLayout.kScratchEnd, scratch + scratchSize, Endian.host);
      d.setUint32(NativeWorkDataLayout.kAccumulatedErrorFlags, 0, Endian.host);
      d.setUint64(kNativeWorkDataSync, _sync, Endian.host);
    }

    // WorkerSynchronization::before_start().
    final Pointer<Uint32> running = Pointer<Uint32>.fromAddress(
        _sync + NativeBandSyncLayout.kThreadsRunningCount);
    final Pointer<Uint32> finished = Pointer<Uint32>.fromAddress(
        _sync + NativeBandSyncLayout.kFutexBandsFinished);
    blAtomicStoreRelaxed32(
        running, bits0 == null ? workerCount : workerCount - 1);
    blAtomicStoreStrong32(finished, 0);
    NativeMem.setU64(_sync + NativeBandSyncLayout.kOnBatchDone, 0);
  }

  /// Forgets the native memory without freeing it (workers that didn't
  /// finish may still use it, see `WorkerManager.reset()`); the threads
  /// are not given back to the pool.
  void abandon() {
    _threadsAcquired = 0;
    _workers.clear();
  }

  /// Releases the threads and the native memory.
  void dispose() {
    assert(!_running);
    releaseThreads();
    for (final _Worker w in _workers) {
      w.dispose();
    }
    _workers.clear();
    _ctx.dispose();
    ffi.calloc.free(_syncRaw);
  }
}

/// Records the commands of a synchronous [BLRasterContextImpl] into a
/// [NativeBandBatch] and processes them with the native band phase on
/// `threadCount` threads (the calling thread plus `threadCount - 1` native
/// threads).
final class NativeBandRenderer {
  NativeBandRenderer._(this.ctxImpl, this.threadCount, NativeBandCode code)
      : _phase = NativeBandPhase(code);

  static final Expando<NativeBandRenderer> _attached =
      Expando<NativeBandRenderer>('native_band_renderer');

  /// Attaches a renderer to the context implementation [ctxImpl] (a raster
  /// context created for an image). [threadCount]: total number of
  /// workers (1 = the calling thread only). Returns null when the host has
  /// no native band support.
  static NativeBandRenderer? attach(BLRasterContextImpl ctxImpl,
      {int threadCount = 1, BLThreadPool? pool}) {
    final NativeBandCode? code = NativeBandCode.instance;
    if (code == null) return null;
    final NativeBandRenderer r =
        NativeBandRenderer._(ctxImpl, threadCount, code);
    r._phase.pool = pool;
    _attached[ctxImpl.syncWorkData] = r;
    _attachedCount++;
    return r;
  }

  /// The renderer recording the commands of [workData], if any.
  static NativeBandRenderer? of(WorkData workData) =>
      _attachedCount == 0 ? null : _attached[workData];

  static int _attachedCount = 0;

  final BLRasterContextImpl ctxImpl;
  final int threadCount;
  final NativeBandPhase _phase;

  NativeBandBatch? _batch;
  final Pointer<Uint8> _batchRaw =
      ffi.calloc<Uint8>(NativeBatchLayout.kSize + 64);
  late final int _batchAddress = (_batchRaw.address + 63) & ~63;

  /// Number of worker threads obtained from the pool (0..threadCount-1).
  int get workerThreadCount => _phase.workerThreadCount;

  /// Number of flushed batches (statistics).
  int flushCount = 0;

  WorkData get _wd => ctxImpl.syncWorkData;

  NativeBandBatch get _currentBatch => _batch ??= NativeBandBatch(
      bandHeight: _wd.bandHeight,
      bandCount: _wd.bandCount,
      quantizationShiftAA: _wd.commandQuantizationShiftAA,
      dstWidth: _wd.dstSize.w);

  /// Whether [dd] is a pipeline the native band phase can call.
  static bool _canRun(DispatchData dd) =>
      dd.nativeFillFunc != 0 && dd.fetchFunc == null;

  bool _canRecord(DispatchData dd) {
    if (_canRun(dd)) {
      // `handle_queues_full_or_pools_exhausted()`: a full batch is flushed
      // (upstream's only back-pressure).
      final NativeBandBatch? b = _batch;
      if (b != null && b.commandCount >= commandQueueLimit) flush();
      return true;
    }
    flush();
    return false;
  }

  /// `command_queue_limit` of `BLContextCreateInfo` (upstream's default,
  /// aligned to the queue capacity).
  int commandQueueLimit = 10240;

  /// Hooks of `CommandProcSync` (rendercommandprocsync.dart): record the
  /// command and return true, or flush and return false (the caller runs
  /// the Dart path).
  bool recordFillBoxA(
      int alpha, BLBoxI boxA, DispatchData dd, FetchData fetchData) {
    if (!_canRecord(dd)) return false;
    _currentBatch.addFillBoxA(alpha, boxA, dd, fetchData);
    return true;
  }

  bool recordFillBoxU(
      int alpha, BLBoxI boxU, DispatchData dd, FetchData fetchData) {
    if (!_canRecord(dd)) return false;
    _currentBatch.addFillBoxU(alpha, boxU, dd, fetchData);
    return true;
  }

  bool recordFillBoxMaskA(int alpha, RenderCommandFillBoxMaskA payload,
      DispatchData dd, FetchData fetchData) {
    final BLImagePrivateImpl? mask = payload.maskImageI;
    final int maskAddress =
        mask == null ? 0 : NativeMemory.addressOf(mask.pixelData);
    if (maskAddress == 0) {
      flush();
      return false;
    }
    if (!_canRecord(dd)) return false;
    _currentBatch.addFillBoxMaskA(
        alpha, payload, maskAddress + mask!.pixelOffset, dd, fetchData);
    return true;
  }

  bool recordFillAnalytic(int alpha, EdgeStorage storage, int fillRule,
      DispatchData dd, FetchData fetchData) {
    if (!_canRecord(dd)) return false;
    final WorkData wd = _wd;
    _currentBatch.addFillAnalytic(
        alpha, storage, wd.workZone, fillRule, dd, fetchData);
    wd.workZone.clear();
    wd.releaseActiveEdges();
    return true;
  }

  /// Processes the recorded commands (`flush_render_batch()`): returns the
  /// accumulated error flags of the workers.
  int flush() {
    final NativeBandBatch? batch = _batch;
    if (batch == null || batch.isEmpty) return 0;
    batch.finalize();
    flushCount++;

    _phase.acquireThreads(threadCount - 1);
    final WorkData wd = _wd;

    // RenderBatch.
    final ByteData b = ByteData.sublistView(
        Pointer<Uint8>.fromAddress(_batchAddress)
            .asTypedList(NativeBatchLayout.kSize));
    b.setUint32(NativeBatchLayout.kAccumulatedErrorFlags, 0, Endian.host);
    b.setUint64(
        NativeBatchLayout.kCommandListFirst, batch.firstQueue, Endian.host);
    b.setUint32(
        NativeBatchLayout.kCommandCount, batch.commandCount, Endian.host);
    b.setUint32(NativeBatchLayout.kBandCount, batch.bandCount, Endian.host);
    b.setUint32(
        NativeBatchLayout.kStateSlotCount, batch.stateSlotCount, Endian.host);

    // The user thread uses the zero buffer of the sync work data.
    wd.ensureZeroBuffer();
    final int errorFlags = _phase.run(
        batch: _batchAddress,
        bandHeight: batch.bandHeight,
        quantizationShiftAA: batch.quantizationShiftAA,
        ctxData: wd.ctxData,
        edgeBase: batch.edgeBase,
        vectorCount: batch.vectorCount,
        bits0: wd.zeroBits,
        cells0: wd.zeroCells);

    batch.reset();
    return errorFlags;
  }

  /// Flushes and detaches from the context; the worker threads go back to
  /// their pool.
  void detach() {
    flush();
    _attached[ctxImpl.syncWorkData] = null;
    _attachedCount--;
    _phase.dispose();
    _batch?.dispose();
    _batch = null;
    ffi.calloc.free(_batchRaw);
  }
}

/// A native copy of a small struct.
final class NativeScratchHolder {
  Pointer<Uint8> _p = nullptr;
  int _size = 0;

  int copy(int from, int size) {
    if (size > _size) {
      if (_p != nullptr) ffi.calloc.free(_p);
      _p = ffi.calloc<Uint8>(size);
      _size = size;
    }
    _p
        .asTypedList(size)
        .setAll(0, Pointer<Uint8>.fromAddress(from).asTypedList(size));
    return _p.address;
  }

  void dispose() {
    if (_p != nullptr) ffi.calloc.free(_p);
    _p = nullptr;
    _size = 0;
  }
}
