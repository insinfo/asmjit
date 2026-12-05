// Runs the generated `CommandProcSync::fill_analytic()` (bandemitter.dart)
// on an edge storage built by the Dart edge builder.
//
// Edge memory: when [EdgeArena.mem] is native memory (support/
// nativememory.dart) the generated code reads it in place; otherwise the
// edge vectors of the fill are copied into a compact native buffer (with
// their `next` links rewritten), which costs O(points) and keeps the
// word-index layout of the edge vectors.

import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:ffi/ffi.dart' as ffi;

import '../../core/geometry.dart';
import '../../support/nativememory.dart';
import '../edgestorage.dart';
import 'bandemitter.dart';
import 'nativecodegen.dart';
import 'rasteremitter.dart';

typedef _FillN = Uint32 Function(Pointer<Void>);
typedef _FillD = int Function(Pointer<Void>);

/// A grow-only native buffer.
final class NativeScratch {
  Pointer<Uint8> _raw = nullptr;
  int _capacity = 0;
  int _address = 0;

  /// The address of at least [size] bytes (64-byte aligned, zeroed when
  /// [zero] is true).
  int ensure(int size, {bool zero = false}) {
    if (size > _capacity) {
      if (_raw != nullptr) ffi.calloc.free(_raw);
      _capacity = size > _capacity * 2 ? size : _capacity * 2;
      _raw = ffi.calloc<Uint8>(_capacity + 64);
      _address = (_raw.address + 63) & ~63;
    } else if (zero) {
      Pointer<Uint8>.fromAddress(_address)
          .asTypedList(size)
          .fillRange(0, size, 0);
    }
    return _address;
  }

  int get address => _address;
}

/// The generated analytic fill of the host.
final class NativeAnalyticFill {
  NativeAnalyticFill._(NativeCodeGen gen) {
    final JitFunction fn = gen.compile(
        NativeCodeGen.sig(<TypeId>[TypeId.uintPtr], TypeId.uint32),
        emitFillAnalyticSync);
    final Pointer<NativeFunction<_FillN>> p =
        fn.pointer.cast<NativeFunction<_FillN>>();
    _leaf = p.asFunction<_FillD>(isLeaf: true);
    _nonLeaf = p.asFunction<_FillD>();
  }

  static NativeAnalyticFill? _instance;

  /// The generated function (null on hosts without [NativeBandSupport]).
  static NativeAnalyticFill? get instance {
    if (!NativeBandSupport.isAvailable) return null;
    return _instance ??= NativeAnalyticFill._(NativeCodeGen(JitRuntime()));
  }

  late final _FillD _leaf;
  late final _FillD _nonLeaf;

  /// Number of fills run (statistics for tests and benchmarks).
  int runCount = 0;

  final NativeScratch _args = NativeScratch();
  final NativeScratch _edges = NativeScratch();
  final NativeScratch _bandEdges = NativeScratch();
  final NativeScratch _pool = NativeScratch();

  /// Rasterizes the edges of [storage] (allocated in [zone]) band by band
  /// and calls [fillFunc] (`void f(ctx_data*, fill_data*, fetch_data*)`)
  /// for each band with bounds, as `CommandProcSync::fill_analytic()`.
  ///
  /// [fillData] must be initialized with `init_analytic()` (alpha, fill
  /// rule, cell storage). [bits] / [cells] are the zero buffer (native).
  /// [callsDart]: [fillFunc] is a Dart callback (the call can't be a leaf
  /// call). Returns 0 or [NativeFillAnalyticArgs.kResultOutOfMemory].
  ///
  /// The band lists of [storage] are reset (as upstream does while it
  /// walks them); the caller clears the work zone afterwards.
  int run(
      {required EdgeArena zone,
      required EdgeStorage storage,
      required int fillFunc,
      required int ctxData,
      required int fillData,
      required int fetchData,
      required int bits,
      required int bitStride,
      required int cells,
      required int cellStride,
      required int dstWidth,
      bool callsDart = false}) {
    final int bandHeight = storage.bandHeight;
    final BLBoxI bbox = storage.boundingBox;
    final int yStart = bbox.y0 >>> A8Info.kShift;
    final int yEnd = (bbox.y1 + A8Info.kMask) >>> A8Info.kShift;
    final int bandStart = storage.bandStartFromBBox();
    final int bandEnd = storage.bandEndFromBBox();
    final Int32List bandLists = storage.bandEdges;
    final Int32List mem = zone.mem;

    final int bandEdgesAddr = _bandEdges.ensure(bandEnd * 8);
    final Int32List nativeBandEdges =
        Pointer<Int32>.fromAddress(bandEdgesAddr).asTypedList(bandEnd * 2);

    int edgeBase = NativeMemory.addressOf(mem);
    int vectorCount = 0;
    if (edgeBase != 0) {
      for (int b = bandStart; b < bandEnd; b++) {
        nativeBandEdges[b * 2] = bandLists[b * 2];
        for (int e = bandLists[b * 2]; e != 0; e = EdgeVector.next(mem, e)) {
          vectorCount++;
        }
      }
    } else {
      // Compact copy: count the words first.
      int words = 4;
      for (int b = bandStart; b < bandEnd; b++) {
        for (int e = bandLists[b * 2]; e != 0; e = EdgeVector.next(mem, e)) {
          words += EdgeVector.kPts + EdgeVector.count(mem, e) * 2;
          vectorCount++;
        }
      }
      edgeBase = _edges.ensure(words * 4);
      final Int32List out =
          Pointer<Int32>.fromAddress(edgeBase).asTypedList(words);
      int q = 4;
      for (int b = bandStart; b < bandEnd; b++) {
        int prev = -1;
        nativeBandEdges[b * 2] = 0;
        for (int e = bandLists[b * 2]; e != 0; e = EdgeVector.next(mem, e)) {
          final int n = EdgeVector.kPts + EdgeVector.count(mem, e) * 2;
          out.setRange(q, q + n, mem, e);
          out[q + EdgeVector.kNext] = 0;
          if (prev < 0) {
            nativeBandEdges[b * 2] = q;
          } else {
            out[prev + EdgeVector.kNext] = q;
          }
          prev = q;
          q += n;
        }
      }
    }
    // Upstream resets each band list while it walks it.
    for (int b = bandStart; b < bandEnd; b++) {
      bandLists[b * 2] = 0;
      bandLists[b * 2 + 1] = 0;
    }

    // Each edge vector is active at most once at a time.
    final int poolBytes =
        (vectorCount + 1) * NativeRasterLayout.kActiveEdgeSize;
    final int pool = _pool.ensure(poolBytes);

    final int args = _args.ensure(NativeFillAnalyticArgs.kSize);
    final ByteData a = ByteData.sublistView(Pointer<Uint8>.fromAddress(args)
        .asTypedList(NativeFillAnalyticArgs.kSize));
    void u64(int o, int v) => a.setUint64(o, v, Endian.host);
    void u32(int o, int v) => a.setUint32(o, v, Endian.host);
    u64(NativeFillAnalyticArgs.kEdgeBase, edgeBase);
    u64(NativeFillAnalyticArgs.kBandEdges, bandEdgesAddr);
    u64(NativeFillAnalyticArgs.kPoolPtr, pool);
    u64(NativeFillAnalyticArgs.kPoolEnd, pool + poolBytes);
    u64(NativeFillAnalyticArgs.kFillFunc, fillFunc);
    u64(NativeFillAnalyticArgs.kCtxData, ctxData);
    u64(NativeFillAnalyticArgs.kFillData, fillData);
    u64(NativeFillAnalyticArgs.kFetchData, fetchData);
    u64(NativeFillAnalyticArgs.kBitPtrTop, bits);
    u64(NativeFillAnalyticArgs.kBitStride, bitStride);
    u64(NativeFillAnalyticArgs.kCellPtrTop, cells);
    u64(NativeFillAnalyticArgs.kCellStride, cellStride);
    u32(NativeFillAnalyticArgs.kBandStart, bandStart);
    u32(NativeFillAnalyticArgs.kBandEnd, bandEnd);
    u32(NativeFillAnalyticArgs.kBandHeight, bandHeight);
    u32(NativeFillAnalyticArgs.kYStart, yStart);
    u32(NativeFillAnalyticArgs.kYEnd, yEnd);
    u32(NativeFillAnalyticArgs.kDstWidth, dstWidth);

    runCount++;
    final Pointer<Void> p = Pointer<Void>.fromAddress(args);
    return callsDart ? _nonLeaf(p) : _leaf(p);
  }
}
