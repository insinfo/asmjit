// Native layouts of the band phase of an asynchronous batch, shared by the
// Dart code that records a batch and the generated code that processes it
// (doc/design_multithread.md, §5.2 "Layout nativo"; 64-bit targets).
//
// `RenderCommand` (64 bytes), `RenderCommandQueue`, `RenderBatch` and the
// mask image record are the single definition of raster/mtlayout.dart
// (upstream's layout, checked against `offsetof()`), so the generated band
// phase consumes the batches the asynchronous context records. Deviations,
// all documented in §5.2, mtlayout.dart or here:
//
//   - `FillAnalytic.edges` is a 64-bit word index into the edge memory of
//     the batch (`edge_base + 4 * index`, 0 = `nullptr`), the global-index
//     scheme of the native edge region; `EdgeVector.next` links are 32-bit
//     word indexes as in `EdgeArena`.
//   - `RenderCommand::_source.fetch_data` points directly at the pipeline
//     `FetchData` (upstream points at a `RenderFetchData` whose
//     `pipeline_data` member is the `FetchData`).
//   - `FillBoxMaskA.mask_image_i` points at a [NativeMaskImageLayout]
//     record (`MaskInfoLayout`: the members of `BLImageImpl` the command
//     reads).
//   - `RenderCommandQueue` has the port's `signature[256]` array (§5.2).
//   - The per-worker data ([NativeWorkDataLayout]) is the subset of
//     `WorkData` the band phase reads, plus scratch buffers.

import '../mtlayout.dart';
import '../rendercommand.dart' show RenderCommandFlags, RenderCommandType;

/// `RenderCommandType`.
abstract final class NativeCommandType {
  static const int kNone = RenderCommandType.kNone;
  static const int kFillBoxA = RenderCommandType.kFillBoxA;
  static const int kFillBoxU = RenderCommandType.kFillBoxU;
  static const int kFillAnalytic = RenderCommandType.kFillAnalytic;
  static const int kFillBoxMaskA = RenderCommandType.kFillBoxMaskA;
}

/// `RenderCommandFlags` (the ones the band phase reads).
abstract final class NativeCommandFlags {
  static const int kHasStyleFetchData = RenderCommandFlags.kHasStyleFetchData;
}

/// `RenderCommand` (64 bytes) - the offsets of mtlayout.dart.
abstract final class NativeCommandLayout {
  static const int kSize = RenderCommandLayout.kSize;

  // Payload (32 bytes).

  /// `FillBox.mask_fetch_data` / `FillAnalytic.mask_fetch_data`.
  static const int kMaskFetchData = RenderCommandLayout.kBoxMaskFetchData;

  /// `FillBox.box_i` (`FillBoxU`: 24.8 fixed point).
  static const int kBoxX0 = RenderCommandLayout.kBoxI;
  static const int kBoxY0 = RenderCommandLayout.kBoxI + 4;
  static const int kBoxX1 = RenderCommandLayout.kBoxI + 8;
  static const int kBoxY1 = RenderCommandLayout.kBoxI + 12;

  /// `FillBoxMaskA.mask_image_i`.
  static const int kMaskImage = RenderCommandLayout.kBoxMaskAMaskImage;

  /// `FillBoxMaskA.mask_offset_i`.
  static const int kMaskOffsetX = RenderCommandLayout.kBoxMaskAMaskOffset;
  static const int kMaskOffsetY = RenderCommandLayout.kBoxMaskAMaskOffset + 4;

  /// `FillAnalytic.edges` (word index, see the file comment).
  static const int kAnalyticEdges = RenderCommandLayout.kAnalyticEdges;

  /// `FillAnalytic.fill_rule`.
  static const int kAnalyticFillRule = RenderCommandLayout.kAnalyticFillRule;

  /// `FillAnalytic.fixed_y0`.
  static const int kAnalyticFixedY0 = RenderCommandLayout.kAnalyticFixedY0;

  /// `FillAnalytic.state_slot_index`.
  static const int kAnalyticStateSlot =
      RenderCommandLayout.kAnalyticStateSlotIndex;

  /// `_alpha`.
  static const int kAlpha = RenderCommandLayout.kAlpha;

  /// `_type`.
  static const int kType = RenderCommandLayout.kType;

  /// `_flags`.
  static const int kFlags = RenderCommandLayout.kFlags;

  /// `_source` (solid `prgb64` or the fetch data pointer).
  static const int kSource = RenderCommandLayout.kSource;

  /// `_dispatch_data.fill_func`.
  static const int kFillFunc = RenderCommandLayout.kFillFunc;

  /// `_dispatch_data.fetch_func`.
  static const int kFetchFunc = RenderCommandLayout.kFetchFunc;
}

/// `RenderCommandQueue` (256 commands) - upstream's layout plus the port's
/// `signature[256]` (mtlayout.dart).
abstract final class NativeCommandQueueLayout {
  static const int kCapacity = kRenderQueueCapacity;

  /// `ArenaList` link to the next queue (`_list_nodes[1]`).
  static const int kNext = RenderCommandQueueLayout.kNext;

  /// `_size`.
  static const int kSizeField = RenderCommandQueueLayout.kSize;

  /// `_fetch_data_marks` (unused by the band phase).
  static const int kFetchDataMarks = RenderCommandQueueLayout.kFetchDataMarks;

  /// `_quantizedY0[256]`.
  static const int kQuantizedY0 = RenderCommandQueueLayout.kQuantizedY0;

  /// `signature[256]` (the port's addition, §5.2).
  static const int kSignature = RenderCommandQueueLayout.kSignatures;

  /// `_data[256]`.
  static const int kCommands = RenderCommandQueueLayout.kData;

  /// The size of a queue.
  static const int kSize = RenderCommandQueueLayout.kSizeOf;
}

/// `RenderBatch` (two cache lines, upstream's layout, mtlayout.dart).
abstract final class NativeBatchLayout {
  /// `_job_index` (fetch_add counter of phase 1).
  static const int kJobIndex = RenderBatchLayout.kJobIndex;

  /// `_accumulated_error_flags`.
  static const int kAccumulatedErrorFlags =
      RenderBatchLayout.kAccumulatedErrorFlags;

  /// `_job_list.first` / `.last`.
  static const int kJobListFirst = RenderBatchLayout.kJobListFirst;
  static const int kJobListLast = RenderBatchLayout.kJobListLast;

  /// `_command_list.first` / `.last`.
  static const int kCommandListFirst = RenderBatchLayout.kCommandListFirst;
  static const int kCommandListLast = RenderBatchLayout.kCommandListLast;

  static const int kWorkerCount = RenderBatchLayout.kWorkerCount;
  static const int kJobCount = RenderBatchLayout.kJobCount;
  static const int kCommandCount = RenderBatchLayout.kCommandCount;
  static const int kBandCount = RenderBatchLayout.kBandCount;
  static const int kStateSlotCount = RenderBatchLayout.kStateSlotCount;

  static const int kSize = RenderBatchLayout.kSizeOf;
}

/// The members of `BLImageImpl` a `FillBoxMaskA` command reads.
abstract final class NativeMaskImageLayout {
  static const int kPixelData = MaskInfoLayout.kPixelData;
  static const int kStride = MaskInfoLayout.kStride;
  static const int kDepth = MaskInfoLayout.kDepth;
  static const int kSize = MaskInfoLayout.kSizeOf;
}

/// `bl::Pipeline::MaskCommand` of a 64-bit build.
abstract final class NativeMaskCommandLayout {
  static const int kX0 = 0;
  static const int kX1AndType = 4;
  static const int kValue = 8;
  static const int kMaskAdvance = 16;
  static const int kSize = 24;
}

/// Per-worker data of the band phase (the subset of `WorkData` it reads,
/// plus scratch buffers), 64-byte aligned.
abstract final class NativeWorkDataLayout {
  /// `worker_id()`.
  static const int kWorkerId = 0;

  /// `band_height()`.
  static const int kBandHeight = 4;

  /// `command_quantization_shift_aa()`.
  static const int kCommandQuantizationShiftAA = 8;

  /// `dst_size().w`.
  static const int kDstWidth = 12;

  /// The batch (`RenderBatch*`).
  static const int kBatch = 16;

  /// `&ctx_data` (native `ContextData`).
  static const int kCtxData = 24;

  /// Zero buffer: bits, bit stride, cells, cell stride.
  static const int kZeroBits = 32;
  static const int kBitStride = 40;
  static const int kZeroCells = 48;
  static const int kCellStride = 56;

  /// Base address of the edge memory of the batch.
  static const int kEdgeBase = 64;

  /// Scratch memory (`work_zone`): state slots, the pending bit set and
  /// active edges; start and end.
  static const int kScratch = 72;
  static const int kScratchEnd = 80;

  /// `accumulated_error_flags()` (written by the band phase).
  static const int kAccumulatedErrorFlags = 88;

  /// `FillData` scratch (56 bytes).
  static const int kFillData = 96;

  /// `BoxUToMaskData`: 12 mask commands, then 96 bytes of mask data.
  static const int kBoxUMaskCommands = 160;
  static const int kBoxUMaskData = kBoxUMaskCommands + 12 * 24;

  /// The 2 mask commands of `FillBoxMaskA`.
  static const int kMaskACommands = kBoxUMaskData + 96;

  static const int kSize = 640;
}

/// `BL_CONTEXT_ERROR_FLAG_OUT_OF_MEMORY`.
const int kNativeContextErrorFlagOutOfMemory = 0x40000000;
