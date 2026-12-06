// Prints the offsets and sizes of upstream's asynchronous rendering
// structures (render commands, queues, jobs, batch, shared states, fetch
// data, worker synchronization) - test/data/blend2d_mtlayout.txt, compared
// with lib/src/blend2d/raster/mtlayout.dart by
// test/blend2d/mt/mtlayout_test.dart.
//
// The port keeps these structures in native memory with the layout of a
// 64-bit build on every host (doc/design_multithread.md, "Layout nativo"):
// generate the data with a 64-bit build (arm64 and x86_64 give the same
// output). Each line is `<name> <value>`.

#include <blend2d/blend2d.h>
#include <blend2d/raster/rastercontext_p.h>
#include <blend2d/raster/renderbatch_p.h>
#include <blend2d/raster/rendercommand_p.h>
#include <blend2d/raster/renderfetchdata_p.h>
#include <blend2d/raster/renderjob_p.h>
#include <blend2d/raster/renderqueue_p.h>
#include <blend2d/raster/statedata_p.h>
#include <blend2d/raster/workersynchronization_p.h>

#include <stddef.h>
#include <stdio.h>

using namespace bl::RasterEngine;

#pragma clang diagnostic ignored "-Winvalid-offsetof"

#define P(NAME, VALUE) printf("%s %d\n", NAME, int(VALUE))
#define OFF(T, M) P(#T "." #M, offsetof(T, M))
#define SIZE(T) P(#T ".sizeof", sizeof(T))

int main() {
  // RenderCommand.
  SIZE(RenderCommand);
  OFF(RenderCommand, _payload);
  OFF(RenderCommand, _alpha);
  OFF(RenderCommand, _type);
  OFF(RenderCommand, _flags);
  OFF(RenderCommand, _reserved);
  OFF(RenderCommand, _source);
  OFF(RenderCommand, _dispatch_data);
  P("RenderCommand._dispatch_data.fill_func", offsetof(RenderCommand, _dispatch_data) + offsetof(bl::Pipeline::DispatchData, fill_func));
  P("RenderCommand._dispatch_data.fetch_func", offsetof(RenderCommand, _dispatch_data) + offsetof(bl::Pipeline::DispatchData, fetch_func));
  OFF(RenderCommand::FillBox, mask_fetch_data);
  OFF(RenderCommand::FillBox, box_i);
  OFF(RenderCommand::FillBoxMaskA, mask_image_i);
  OFF(RenderCommand::FillBoxMaskA, mask_offset_i);
  OFF(RenderCommand::FillBoxMaskA, box_i);
  OFF(RenderCommand::FillAnalytic, mask_fetch_data);
  OFF(RenderCommand::FillAnalytic, edges);
  OFF(RenderCommand::FillAnalytic, fill_rule);
  OFF(RenderCommand::FillAnalytic, fixed_y0);
  OFF(RenderCommand::FillAnalytic, state_slot_index);

  // Queues.
  P("kRenderQueueCapacity", kRenderQueueCapacity);
  SIZE(RenderCommandQueue);
  OFF(RenderCommandQueue, _list_nodes);
  OFF(RenderCommandQueue, _size);
  OFF(RenderCommandQueue, _fetch_data_marks);
  OFF(RenderCommandQueue, _quantizedY0);
  OFF(RenderCommandQueue, _data);
  SIZE(RenderJobQueue);
  OFF(RenderJobQueue, _list_nodes);
  OFF(RenderJobQueue, _size);
  P("RenderJobQueue.size_of", RenderJobQueue::size_of());

  // Jobs.
  SIZE(RenderJob);
  OFF(RenderJob, _job_type);
  OFF(RenderJob, _job_flags);
  OFF(RenderJob, _payload_type);
  OFF(RenderJob, _meta_transform_fixed_type);
  OFF(RenderJob, _final_transform_fixed_type);
  OFF(RenderJob, _reserved);
  OFF(RenderJob, _command_index);
  OFF(RenderJob, _origin_fixed);
  OFF(RenderJob, _command_queue);
  SIZE(RenderJob_BaseOp);
  OFF(RenderJob_BaseOp, _shared_fill_state);
  OFF(RenderJob_BaseOp, _shared_stroke_state);
  SIZE(RenderJob_GeometryOp);
  SIZE(RenderJob_TextOp);

  // Batch.
  SIZE(RenderBatch);
  OFF(RenderBatch, _job_index);
  OFF(RenderBatch, _accumulated_error_flags);
  OFF(RenderBatch, _job_list);
  OFF(RenderBatch, _command_list);
  OFF(RenderBatch, _past_block);
  OFF(RenderBatch, _worker_count);
  OFF(RenderBatch, _job_count);
  OFF(RenderBatch, _command_count);
  OFF(RenderBatch, _band_count);
  OFF(RenderBatch, _state_slot_count);

  // Shared states.
  SIZE(SharedFillState);
  OFF(SharedFillState, final_clip_box_fixed_d);
  OFF(SharedFillState, final_transform_fixed);
  OFF(SharedFillState, toleranceFixedD);
  SIZE(SharedBaseStrokeState);
  OFF(SharedBaseStrokeState, stroke_options);
  OFF(SharedBaseStrokeState, approximation_options);
  SIZE(SharedExtendedStrokeState);
  OFF(SharedExtendedStrokeState, user_transform);
  OFF(SharedExtendedStrokeState, meta_transform_fixed);
  SIZE(BLStrokeOptionsCore);
  OFF(BLStrokeOptionsCore, start_cap);
  OFF(BLStrokeOptionsCore, end_cap);
  OFF(BLStrokeOptionsCore, join);
  OFF(BLStrokeOptionsCore, transform_order);
  OFF(BLStrokeOptionsCore, width);
  OFF(BLStrokeOptionsCore, miter_limit);
  OFF(BLStrokeOptionsCore, dash_offset);
  OFF(BLStrokeOptionsCore, dash_array);
  SIZE(BLApproximationOptions);
  OFF(BLApproximationOptions, flatten_mode);
  OFF(BLApproximationOptions, offset_mode);
  OFF(BLApproximationOptions, flatten_tolerance);
  OFF(BLApproximationOptions, simplify_tolerance);
  OFF(BLApproximationOptions, offset_parameter);

  // Fetch data.
  SIZE(RenderFetchDataHeader);
  OFF(RenderFetchDataHeader, signature);
  OFF(RenderFetchDataHeader, batch_id);
  OFF(RenderFetchDataHeader, ref_count);
  OFF(RenderFetchDataHeader, extra);
  SIZE(RenderFetchData);
  OFF(RenderFetchData, pipeline_data);
  OFF(RenderFetchData, style);
  OFF(RenderFetchData, destroy_func);
  P("Pipeline::FetchData.sizeof", sizeof(bl::Pipeline::FetchData));

  // Worker synchronization.
  SIZE(WorkerSynchronization);
  OFF(WorkerSynchronization, _header);
  OFF(WorkerSynchronization, _status);
  OFF(WorkerSynchronization, _portable_data);
  OFF(WorkerSynchronization::Status, jobs_running_count);
  OFF(WorkerSynchronization::Status, threads_running_count);
  OFF(WorkerSynchronization::Status, waiting_for_completion);
  OFF(WorkerSynchronization::Status, futex_jobs_finished);
  OFF(WorkerSynchronization::Status, futex_bands_finished);
  return 0;
}
