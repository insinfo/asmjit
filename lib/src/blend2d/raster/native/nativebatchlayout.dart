// Native layouts of the band phase of an asynchronous batch, shared by the
// Dart code that records a batch and the generated code that processes it
// (doc/design_multithread.md, §5.2 "Layout nativo"; 64-bit targets).
//
// `RenderCommand` (64 bytes), `RenderCommandQueue` and `RenderBatch` follow
// upstream (blend2d/raster/rendercommand_p.h, renderqueue_p.h,
// renderbatch_p.h) and the layout of §5.2, so the phase-2 code can consume
// the batches of the Dart asynchronous context once it records them in
// native memory. Deviations, all documented in §5.2 or here:
//
//   - `FillAnalytic.edges` is a 64-bit word index into the edge memory of
//     the batch (`edge_base + 4 * index`, 0 = `nullptr`), the global-index
//     scheme of the native edge region; `EdgeVector.next` links are 32-bit
//     word indexes as in `EdgeArena`.
//   - `RenderCommand::_source.fetch_data` points directly at the pipeline
//     `FetchData` (upstream points at a `RenderFetchData` whose
//     `pipeline_data` member is the `FetchData`).
//   - `FillBoxMaskA.mask_image_i` points at a [NativeMaskImageLayout]
//     record (the members of `BLImageImpl` the command reads).
//   - `RenderCommandQueue` has the port's `signature[256]` array (§5.2).
//   - The per-worker data ([NativeWorkDataLayout]) is the subset of
//     `WorkData` the band phase reads, plus scratch buffers.

/// `RenderCommandType`.
abstract final class NativeCommandType {
  static const int kNone = 0;
  static const int kFillBoxA = 1;
  static const int kFillBoxU = 2;
  static const int kFillAnalytic = 3;
  static const int kFillBoxMaskA = 4;
}

/// `RenderCommandFlags` (the ones the band phase reads).
abstract final class NativeCommandFlags {
  static const int kHasStyleFetchData = 0x10;
}

/// `RenderCommand` (64 bytes).
abstract final class NativeCommandLayout {
  static const int kSize = 64;

  // Payload (32 bytes).

  /// `FillBox.mask_fetch_data` / `FillAnalytic.mask_fetch_data`.
  static const int kMaskFetchData = 0;

  /// `FillBox.box_i` (`FillBoxU`: 24.8 fixed point).
  static const int kBoxX0 = 16;
  static const int kBoxY0 = 20;
  static const int kBoxX1 = 24;
  static const int kBoxY1 = 28;

  /// `FillBoxMaskA.mask_image_i`.
  static const int kMaskImage = 0;

  /// `FillBoxMaskA.mask_offset_i`.
  static const int kMaskOffsetX = 8;
  static const int kMaskOffsetY = 12;

  /// `FillAnalytic.edges` (word index, see the file comment).
  static const int kAnalyticEdges = 8;

  /// `FillAnalytic.fill_rule`.
  static const int kAnalyticFillRule = 16;

  /// `FillAnalytic.fixed_y0`.
  static const int kAnalyticFixedY0 = 20;

  /// `FillAnalytic.state_slot_index`.
  static const int kAnalyticStateSlot = 24;

  /// `_alpha`.
  static const int kAlpha = 32;

  /// `_type`.
  static const int kType = 36;

  /// `_flags`.
  static const int kFlags = 37;

  /// `_source` (solid `prgb64` or the fetch data pointer).
  static const int kSource = 40;

  /// `_dispatch_data.fill_func`.
  static const int kFillFunc = 48;

  /// `_dispatch_data.fetch_func`.
  static const int kFetchFunc = 56;
}

/// `RenderCommandQueue` (256 commands).
abstract final class NativeCommandQueueLayout {
  static const int kCapacity = 256;

  /// `ArenaList` link to the next queue.
  static const int kNext = 0;

  /// `_size`.
  static const int kSizeField = 8;

  /// `_fetch_data_marks` (unused by the band phase).
  static const int kFetchDataMarks = 16;

  /// `_quantizedY0[256]`.
  static const int kQuantizedY0 = 48;

  /// `signature[256]` (the port's addition, §5.2).
  static const int kSignature = 304;

  /// `_data[256]` (64-byte aligned).
  static const int kCommands = 1344;

  /// The size of a queue.
  static const int kSize = kCommands + kCapacity * NativeCommandLayout.kSize;
}

/// `RenderBatch` (two cache lines, §5.2).
abstract final class NativeBatchLayout {
  /// `_job_index` (fetch_add counter of phase 1).
  static const int kJobIndex = 0;

  /// `_accumulated_error_flags`.
  static const int kAccumulatedErrorFlags = 8;

  /// `_job_list.first` / `.last`.
  static const int kJobListFirst = 64;
  static const int kJobListLast = 72;

  /// `_command_list.first` / `.last`.
  static const int kCommandListFirst = 80;
  static const int kCommandListLast = 88;

  static const int kWorkerCount = 96;
  static const int kJobCount = 100;
  static const int kCommandCount = 104;
  static const int kBandCount = 108;
  static const int kStateSlotCount = 112;
  static const int kBatchId = 116;

  static const int kSize = 128;
}

/// The members of `BLImageImpl` a `FillBoxMaskA` command reads.
abstract final class NativeMaskImageLayout {
  static const int kPixelData = 0;
  static const int kStride = 8;
  static const int kDepth = 16;
  static const int kSize = 24;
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
