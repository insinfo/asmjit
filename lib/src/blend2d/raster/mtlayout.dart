// Native memory layout of the asynchronous rendering context (the port's
// addition, doc/design_multithread.md "Layout nativo (mtlayout.dart)").
//
// Upstream's render commands, command and job queues, jobs, the render
// batch, shared fill/stroke states, fetch data and the worker
// synchronization are plain structs shared by the user thread and the
// worker threads. The port keeps them in native memory, so that worker
// isolates (mode A) and native threads (mode B) can read them, with the
// layout of a 64-bit build on every host (pointers are always 8 bytes,
// upstream's `Ptr64`). The offsets of upstream's structs are checked against
// `offsetof()` of upstream (tool/upstream_blend2d/mtlayout_dump.cpp,
// test/blend2d/mt/mtlayout_test.dart).
//
// "Pointers" stored in these structs are native addresses, except:
//
//   - `RenderCommand::FillAnalytic::edges` holds the word index of the first
//     edge vector in the edge region of the context (raster/edgestorage.dart,
//     region mode; 0 is `nullptr`);
//   - the port's additions marked below.
//
// Native memory is accessed through [NativeMem] (`Pointer.fromAddress`
// loads and stores; synchronization uses threading/atomic.dart).

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as ffi;

/// Loads and stores of native memory by address.
abstract final class NativeMem {
  @pragma('vm:prefer-inline')
  static int u8(int a) => Pointer<Uint8>.fromAddress(a).value;
  @pragma('vm:prefer-inline')
  static int u16(int a) => Pointer<Uint16>.fromAddress(a).value;
  @pragma('vm:prefer-inline')
  static int u32(int a) => Pointer<Uint32>.fromAddress(a).value;
  @pragma('vm:prefer-inline')
  static int i32(int a) => Pointer<Int32>.fromAddress(a).value;
  @pragma('vm:prefer-inline')
  static int u64(int a) => Pointer<Uint64>.fromAddress(a).value;
  @pragma('vm:prefer-inline')
  static int i64(int a) => Pointer<Int64>.fromAddress(a).value;
  @pragma('vm:prefer-inline')
  static double f32(int a) => Pointer<Float>.fromAddress(a).value;
  @pragma('vm:prefer-inline')
  static double f64(int a) => Pointer<Double>.fromAddress(a).value;

  @pragma('vm:prefer-inline')
  static void setU8(int a, int v) => Pointer<Uint8>.fromAddress(a).value = v;
  @pragma('vm:prefer-inline')
  static void setU16(int a, int v) => Pointer<Uint16>.fromAddress(a).value = v;
  @pragma('vm:prefer-inline')
  static void setU32(int a, int v) => Pointer<Uint32>.fromAddress(a).value = v;
  @pragma('vm:prefer-inline')
  static void setI32(int a, int v) => Pointer<Int32>.fromAddress(a).value = v;
  @pragma('vm:prefer-inline')
  static void setU64(int a, int v) => Pointer<Uint64>.fromAddress(a).value = v;
  @pragma('vm:prefer-inline')
  static void setI64(int a, int v) => Pointer<Int64>.fromAddress(a).value = v;
  @pragma('vm:prefer-inline')
  static void setF32(int a, double v) =>
      Pointer<Float>.fromAddress(a).value = v;
  @pragma('vm:prefer-inline')
  static void setF64(int a, double v) =>
      Pointer<Double>.fromAddress(a).value = v;

  /// `memset(a, v, n)`.
  static void fill(int a, int n, int v) {
    if (n > 0) Pointer<Uint8>.fromAddress(a).asTypedList(n).fillRange(0, n, v);
  }

  /// `memcpy(dst, src, n)`.
  static void copy(int dst, int src, int n) {
    if (n > 0) {
      Pointer<Uint8>.fromAddress(dst)
          .asTypedList(n)
          .setAll(0, Pointer<Uint8>.fromAddress(src).asTypedList(n));
    }
  }

  /// Copies [n] bytes of [src] (from [offset]) to [dst].
  static void copyFrom(int dst, Uint8List src, int offset, int n) {
    if (n > 0) {
      Pointer<Uint8>.fromAddress(dst)
          .asTypedList(n)
          .setRange(0, n, src, offset);
    }
  }

  /// Copies [n] doubles of [src] (from [offset]) to [dst].
  static void copyFromF64(int dst, Float64List src, int offset, int n) {
    if (n > 0) {
      Pointer<Double>.fromAddress(dst)
          .asTypedList(n)
          .setRange(0, n, src, offset);
    }
  }

  /// Allocates [size] zeroed bytes aligned to [alignment] (64 by default)
  /// and returns `(raw, aligned)` addresses (`raw` is passed to [free]).
  static (int, int) allocAligned(int size, [int alignment = 64]) {
    final Pointer<Uint8> raw = ffi.calloc<Uint8>(size + alignment);
    final int aligned = (raw.address + alignment - 1) & ~(alignment - 1);
    return (raw.address, aligned);
  }

  /// Frees memory returned by [allocAligned] (its `raw` address).
  static void free(int raw) {
    if (raw != 0) ffi.calloc.free(Pointer<Uint8>.fromAddress(raw));
  }
}

/// `kRenderQueueCapacity`.
const int kRenderQueueCapacity = 256;

/// `kInvalidQuantizedCoordinate`.
const int kInvalidQuantizedCoordinate = 0xFF;

/// `RenderCommand` (64 bytes).
abstract final class RenderCommandLayout {
  static const int kSize = 64;

  /// `_payload` (32 bytes, a union).
  static const int kPayload = 0;

  // FillBox (FillBoxA, FillBoxU).
  static const int kBoxMaskFetchData = 0;
  static const int kBoxI = 16;

  // FillBoxMaskA - `mask_image_i` holds the address of a [MaskInfoLayout]
  // record (the port's change: upstream points to the `BLImageImpl`).
  static const int kBoxMaskAMaskImage = 0;
  static const int kBoxMaskAMaskOffset = 8;
  static const int kBoxMaskABoxI = 16;

  // FillAnalytic.
  static const int kAnalyticMaskFetchData = 0;
  static const int kAnalyticEdges = 8;
  static const int kAnalyticFillRule = 16;
  static const int kAnalyticFixedY0 = 20;
  static const int kAnalyticStateSlotIndex = 24;

  static const int kAlpha = 32;
  static const int kType = 36;
  static const int kFlags = 37;
  static const int kReserved = 38;

  /// `_source` (solid `prgb64` or, when the command has
  /// `kHasStyleFetchData`, the address of the `pipeline_data` member of a
  /// native `RenderFetchData` - the `FetchData` pipelines read; upstream
  /// stores the `RenderFetchData*` and calls `get_pipe_fetch_data()`).
  static const int kSource = 40;

  /// `_dispatch_data.fill_func` (the address of a JIT pipeline, 0 when the
  /// static pipeline runtime is used, see [RenderCommandQueueLayout]).
  static const int kFillFunc = 48;

  /// `_dispatch_data.fetch_func` (always 0, pipelines are one-stage).
  static const int kFetchFunc = 56;
}

/// `RenderCommandQueue` (an `ArenaListNode`).
abstract final class RenderCommandQueueLayout {
  static const int kPrev = 0;
  static const int kNext = 8;
  static const int kSize = 16;

  /// `_fetch_data_marks` (`FixedBitArray<BLBitWord, 256>` of 64-bit words).
  static const int kFetchDataMarks = 24;
  static const int kQuantizedY0 = 56;
  static const int kData = 312;

  /// `sizeof(RenderCommandQueue)` upstream.
  static const int kUpstreamSizeOf = 16696;

  /// The port's addition: the pipeline signature of each command
  /// (`uint32_t[256]`; upstream keeps the signature in a union with the
  /// dispatch data during construction only). Workers that use the static
  /// (reference) pipeline runtime resolve the fill function from it.
  static const int kSignatures = kUpstreamSizeOf;

  /// The size of the port's queue.
  static const int kSizeOf = kSignatures + kRenderQueueCapacity * 4;
}

/// `RenderJobQueue` (`RenderGenericQueue<RenderJob*>`).
abstract final class RenderJobQueueLayout {
  static const int kPrev = 0;
  static const int kNext = 8;
  static const int kSize = 16;
  static const int kData = 24;
  static const int kSizeOf = kData + kRenderQueueCapacity * 8;
}

/// `RenderJob`, `RenderJob_BaseOp` and `RenderJob_GeometryOp`.
abstract final class RenderJobLayout {
  static const int kJobType = 0;
  static const int kJobFlags = 1;
  static const int kPayloadType = 2;
  static const int kMetaTransformFixedType = 3;
  static const int kFinalTransformFixedType = 4;
  static const int kReserved = 5;
  static const int kCommandIndex = 6;
  static const int kOriginFixed = 8;
  static const int kCommandQueue = 24;

  /// `sizeof(RenderJob)`.
  static const int kSizeOf = 32;

  // RenderJob_BaseOp.
  static const int kSharedFillState = 32;
  static const int kSharedStrokeState = 40;

  /// `sizeof(RenderJob_BaseOp)` (= `sizeof(RenderJob_GeometryOp)`), the
  /// geometry data follows.
  static const int kGeometryData = 48;

  // The port's path payload (upstream embeds a weak `BLPathCore`, the port
  // copies the path to the batch arena, see renderjob.dart): size, the
  // address of the commands and of the vertices.
  static const int kPathSize = kGeometryData + 0;
  static const int kPathCommands = kGeometryData + 8;
  static const int kPathVertices = kGeometryData + 16;
  static const int kPathPayloadSize = 24;

  // RenderJob_TextOp (96 bytes): `_font` (16 bytes) and the union of
  // `_text_data` (`BLArrayView<uint8_t>`: data, size in code units) and
  // `_glyph_run` (`BLGlyphRun`). The port stores in `_font` the address of
  // a native font record ([TextFontLayout]) instead of a weak `BLFontCore`,
  // and in `_glyph_run.reserved` the kind of the placement data (fonts and
  // glyph runs are Dart objects, see renderjob.dart).
  static const int kTextFont = kGeometryData + 0;
  static const int kTextData = kGeometryData + 16;
  static const int kTextSize = kGeometryData + 24;
  static const int kGlyphRunGlyphData = kGeometryData + 16;
  static const int kGlyphRunPlacementData = kGeometryData + 24;
  static const int kGlyphRunSize = kGeometryData + 32;
  static const int kGlyphRunReserved = kGeometryData + 40;
  static const int kGlyphRunPlacementType = kGeometryData + 41;
  static const int kGlyphRunGlyphAdvance = kGeometryData + 42;
  static const int kGlyphRunPlacementAdvance = kGeometryData + 43;
  static const int kGlyphRunFlags = kGeometryData + 44;

  /// `sizeof(RenderJob_TextOp)`.
  static const int kTextOpSizeOf = 96;
}

/// The native font record of a text job (the port's addition, see
/// renderjob.dart): what a worker isolate needs to rebuild the `BLFont` of
/// the job (the face from a native copy of the font data, cached per
/// isolate by the face's unique id) and the handle of the `BLFont` the
/// batch retains (the user thread uses it directly). One record per font
/// and batch, in the batch arena.
abstract final class TextFontLayout {
  static const int kHandle = 0;
  static const int kFaceIndex = 4;
  static const int kFaceUniqueId = 8;
  static const int kData = 16;
  static const int kDataSize = 24;
  static const int kSize = 32;
  static const int kFeatureCount = 40;
  static const int kVariationCount = 44;

  /// Feature items (tag, value as 32-bit words), then variation items
  /// (tag as a 64-bit word, value as a double).
  static const int kItems = 48;
}

/// `RenderBatch` (128 bytes, cache line aligned).
abstract final class RenderBatchLayout {
  static const int kJobIndex = 0;
  static const int kAccumulatedErrorFlags = 8;
  static const int kJobListFirst = 64;
  static const int kJobListLast = 72;
  static const int kCommandListFirst = 80;
  static const int kCommandListLast = 88;
  static const int kPastBlock = 96;
  static const int kWorkerCount = 104;
  static const int kJobCount = 108;
  static const int kCommandCount = 112;
  static const int kBandCount = 116;
  static const int kStateSlotCount = 120;
  static const int kSizeOf = 128;
}

/// `SharedFillState`, `SharedBaseStrokeState` and
/// `SharedExtendedStrokeState`.
abstract final class SharedStateLayout {
  // SharedFillState.
  static const int kFinalClipBoxFixedD = 0;
  static const int kFinalTransformFixed = 32;
  static const int kToleranceFixedD = 64;
  static const int kFillStateSize = 72;

  // SharedBaseStrokeState - BLStrokeOptions (the `dash_array` is not
  // copied: the stroker doesn't implement dashes) and
  // BLApproximationOptions.
  static const int kStrokeStartCap = 0;
  static const int kStrokeEndCap = 1;
  static const int kStrokeJoin = 2;
  static const int kStrokeTransformOrder = 3;
  static const int kStrokeWidth = 8;
  static const int kStrokeMiterLimit = 16;
  static const int kStrokeDashOffset = 24;
  static const int kStrokeDashArray = 32;
  static const int kApproxFlattenMode = 48;
  static const int kApproxOffsetMode = 49;
  static const int kApproxFlattenTolerance = 56;
  static const int kApproxSimplifyTolerance = 64;
  static const int kApproxOffsetParameter = 72;
  static const int kBaseStrokeStateSize = 80;

  // SharedExtendedStrokeState.
  static const int kUserTransform = 80;
  static const int kMetaTransformFixed = 112;
  static const int kExtendedStrokeStateSize = 144;
}

/// `RenderFetchData` in native memory.
///
/// The header and the pipeline data (`Pipeline::FetchData`, 176 bytes) have
/// upstream's layout. The `style` member (a `BLObjectCore`, which only the
/// user thread touches) holds the port's handle of the Dart
/// `RenderFetchData` (its index in the batch's handle table), and the
/// record is followed by the port's description of the memory the pipeline
/// data points to (so that workers using the reference pipelines can create
/// typed views of it).
abstract final class RenderFetchDataLayout {
  static const int kSignature = 0;
  static const int kBatchId = 4;
  static const int kRefCount = 8;
  static const int kExtra = 12;
  static const int kPipelineData = 16;
  static const int kPipelineDataSize = 176;

  /// `style` - the port's handle (`uint32_t`).
  static const int kHandle = 192;
  static const int kDestroyFunc = 208;

  /// `sizeof(RenderFetchData)` upstream.
  static const int kUpstreamSizeOf = 224;

  /// Pattern source buffer (`uint8_t*`) and its size in bytes.
  static const int kSrcBase = 224;
  static const int kSrcLength = 232;

  /// Gradient LUT size in bytes.
  static const int kLutLength = 240;

  static const int kSizeOf = 256;
}

/// The port's record of a mask image used by `FillBoxMaskA` commands (see
/// [RenderCommandLayout.kBoxMaskAMaskImage]): the members of `BLImageImpl`
/// the command reads (also read by the native band phase,
/// native/nativebatchlayout.dart), then the port's additions.
abstract final class MaskInfoLayout {
  /// `pixel_data` (the address of the pixel [0, 0]), `stride`, `depth`.
  static const int kPixelData = 0;
  static const int kStride = 8;
  static const int kDepth = 16;

  /// Index of the retained image in the batch's handle table.
  static const int kHandle = 20;

  /// Address of the first byte of the pixel buffer and its size in bytes
  /// (workers using the reference pipelines create a view of it).
  static const int kBase = 24;
  static const int kLength = 32;
  static const int kWidth = 40;
  static const int kHeight = 44;
  static const int kSizeOf = 48;
}

/// `WorkerSynchronization` (three cache lines; the `PortableData` line
/// holds the port's `BLMutex` and two `BLConditionVariable`s).
abstract final class WorkerSynchronizationLayout {
  static const int kUseFutex = 0;
  static const int kJobsRunningCount = 64;
  static const int kThreadsRunningCount = 68;
  static const int kWaitingForCompletion = 72;
  static const int kFutexJobsFinished = 128;
  static const int kFutexBandsFinished = 132;
  static const int kMutex = 192;
  static const int kJobsCondition = 256;
  static const int kDoneCondition = 320;
  static const int kSizeOf = 384;
}

/// The port's native record of a worker (`WorkData` members that the worker
/// thread needs, written by the user thread, see workerproc.dart).
abstract final class WorkerSlotLayout {
  /// `_batch` (`RenderBatch*`, atomic).
  static const int kBatch = 0;
  static const int kWorkerId = 8;

  /// Unique id of the rendering context attachment (workers rebuild their
  /// Dart state when it changes).
  static const int kContextId = 16;
  static const int kSynchronization = 24;

  // `ctx_data` - the destination (buffer address and size, offset of the
  // pixel [0, 0], stride, size, format, flags) and the pixel origin.
  static const int kDstBase = 32;
  static const int kDstLength = 40;
  static const int kDstPixelOffset = 48;
  static const int kDstStride = 56;
  static const int kDstWidth = 64;
  static const int kDstHeight = 68;
  static const int kDstFormat = 72;
  static const int kDstFlags = 76;
  static const int kPixelOriginX = 80;
  static const int kPixelOriginY = 84;

  static const int kBandHeight = 88;
  static const int kBandCount = 92;
  static const int kCommandQuantizationShift = 96;
  static const int kWorkZoneBlockSize = 100;

  // The edge region and the slice of this worker (word indexes).
  static const int kRegionBase = 104;
  static const int kRegionSize = 112;
  static const int kSliceStart = 120;
  static const int kSliceEnd = 128;

  /// 0 = static (reference) pipelines, 1 = JIT pipelines.
  static const int kPipeKind = 136;

  /// Seed of the chaos test (0 = disabled), see workerproc.dart.
  static const int kChaosSeed = 140;

  /// Number of batches processed by the worker (statistics).
  static const int kBatchCounter = 144;

  static const int kSizeOf = 192;
}
