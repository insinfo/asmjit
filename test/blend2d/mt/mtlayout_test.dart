// The native layout of the asynchronous rendering context
// (lib/src/blend2d/raster/mtlayout.dart) against `offsetof()` / `sizeof()`
// of upstream's structs (test/data/blend2d_mtlayout.txt, recorded by
// tool/upstream_blend2d/mtlayout_dump.cpp with a 64-bit build).

import 'package:asmjit/src/blend2d/raster/mtlayout.dart';
import 'package:test/test.dart';

import '../geometry_data.dart';

void main() {
  final Map<String, int> upstream = <String, int>{
    for (final String line in readData('blend2d_mtlayout.txt'))
      line.substring(0, line.lastIndexOf(' ')):
          int.parse(line.substring(line.lastIndexOf(' ') + 1)),
  };

  final Map<String, int> port = <String, int>{
    'RenderCommand.sizeof': RenderCommandLayout.kSize,
    'RenderCommand._payload': RenderCommandLayout.kPayload,
    'RenderCommand._alpha': RenderCommandLayout.kAlpha,
    'RenderCommand._type': RenderCommandLayout.kType,
    'RenderCommand._flags': RenderCommandLayout.kFlags,
    'RenderCommand._reserved': RenderCommandLayout.kReserved,
    'RenderCommand._source': RenderCommandLayout.kSource,
    'RenderCommand._dispatch_data': RenderCommandLayout.kFillFunc,
    'RenderCommand._dispatch_data.fill_func': RenderCommandLayout.kFillFunc,
    'RenderCommand._dispatch_data.fetch_func': RenderCommandLayout.kFetchFunc,
    'RenderCommand::FillBox.mask_fetch_data':
        RenderCommandLayout.kBoxMaskFetchData,
    'RenderCommand::FillBox.box_i': RenderCommandLayout.kBoxI,
    'RenderCommand::FillBoxMaskA.mask_image_i':
        RenderCommandLayout.kBoxMaskAMaskImage,
    'RenderCommand::FillBoxMaskA.mask_offset_i':
        RenderCommandLayout.kBoxMaskAMaskOffset,
    'RenderCommand::FillBoxMaskA.box_i': RenderCommandLayout.kBoxMaskABoxI,
    'RenderCommand::FillAnalytic.mask_fetch_data':
        RenderCommandLayout.kAnalyticMaskFetchData,
    'RenderCommand::FillAnalytic.edges': RenderCommandLayout.kAnalyticEdges,
    'RenderCommand::FillAnalytic.fill_rule':
        RenderCommandLayout.kAnalyticFillRule,
    'RenderCommand::FillAnalytic.fixed_y0':
        RenderCommandLayout.kAnalyticFixedY0,
    'RenderCommand::FillAnalytic.state_slot_index':
        RenderCommandLayout.kAnalyticStateSlotIndex,
    'kRenderQueueCapacity': kRenderQueueCapacity,
    'RenderCommandQueue.sizeof': RenderCommandQueueLayout.kUpstreamSizeOf,
    'RenderCommandQueue._list_nodes': RenderCommandQueueLayout.kPrev,
    'RenderCommandQueue._size': RenderCommandQueueLayout.kSize,
    'RenderCommandQueue._fetch_data_marks':
        RenderCommandQueueLayout.kFetchDataMarks,
    'RenderCommandQueue._quantizedY0': RenderCommandQueueLayout.kQuantizedY0,
    'RenderCommandQueue._data': RenderCommandQueueLayout.kData,
    'RenderJobQueue._list_nodes': RenderJobQueueLayout.kPrev,
    'RenderJobQueue._size': RenderJobQueueLayout.kSize,
    'RenderJobQueue.sizeof': RenderJobQueueLayout.kData,
    'RenderJobQueue.size_of': RenderJobQueueLayout.kSizeOf,
    'RenderJob.sizeof': RenderJobLayout.kSizeOf,
    'RenderJob._job_type': RenderJobLayout.kJobType,
    'RenderJob._job_flags': RenderJobLayout.kJobFlags,
    'RenderJob._payload_type': RenderJobLayout.kPayloadType,
    'RenderJob._meta_transform_fixed_type':
        RenderJobLayout.kMetaTransformFixedType,
    'RenderJob._final_transform_fixed_type':
        RenderJobLayout.kFinalTransformFixedType,
    'RenderJob._reserved': RenderJobLayout.kReserved,
    'RenderJob._command_index': RenderJobLayout.kCommandIndex,
    'RenderJob._origin_fixed': RenderJobLayout.kOriginFixed,
    'RenderJob._command_queue': RenderJobLayout.kCommandQueue,
    'RenderJob_BaseOp.sizeof': RenderJobLayout.kGeometryData,
    'RenderJob_BaseOp._shared_fill_state': RenderJobLayout.kSharedFillState,
    'RenderJob_BaseOp._shared_stroke_state': RenderJobLayout.kSharedStrokeState,
    'RenderJob_GeometryOp.sizeof': RenderJobLayout.kGeometryData,
    // The port doesn't create text jobs (raster/renderjob.dart).
    'RenderJob_TextOp.sizeof': RenderJobLayout.kTextOpSizeOf,
    'RenderBatch.sizeof': RenderBatchLayout.kSizeOf,
    'RenderBatch._job_index': RenderBatchLayout.kJobIndex,
    'RenderBatch._accumulated_error_flags':
        RenderBatchLayout.kAccumulatedErrorFlags,
    'RenderBatch._job_list': RenderBatchLayout.kJobListFirst,
    'RenderBatch._command_list': RenderBatchLayout.kCommandListFirst,
    'RenderBatch._past_block': RenderBatchLayout.kPastBlock,
    'RenderBatch._worker_count': RenderBatchLayout.kWorkerCount,
    'RenderBatch._job_count': RenderBatchLayout.kJobCount,
    'RenderBatch._command_count': RenderBatchLayout.kCommandCount,
    'RenderBatch._band_count': RenderBatchLayout.kBandCount,
    'RenderBatch._state_slot_count': RenderBatchLayout.kStateSlotCount,
    'SharedFillState.sizeof': SharedStateLayout.kFillStateSize,
    'SharedFillState.final_clip_box_fixed_d':
        SharedStateLayout.kFinalClipBoxFixedD,
    'SharedFillState.final_transform_fixed':
        SharedStateLayout.kFinalTransformFixed,
    'SharedFillState.toleranceFixedD': SharedStateLayout.kToleranceFixedD,
    'SharedBaseStrokeState.sizeof': SharedStateLayout.kBaseStrokeStateSize,
    'SharedBaseStrokeState.stroke_options': SharedStateLayout.kStrokeStartCap,
    'SharedBaseStrokeState.approximation_options':
        SharedStateLayout.kApproxFlattenMode,
    'SharedExtendedStrokeState.sizeof':
        SharedStateLayout.kExtendedStrokeStateSize,
    'SharedExtendedStrokeState.user_transform':
        SharedStateLayout.kUserTransform,
    'SharedExtendedStrokeState.meta_transform_fixed':
        SharedStateLayout.kMetaTransformFixed,
    'BLStrokeOptionsCore.sizeof': SharedStateLayout.kApproxFlattenMode,
    'BLStrokeOptionsCore.start_cap': SharedStateLayout.kStrokeStartCap,
    'BLStrokeOptionsCore.end_cap': SharedStateLayout.kStrokeEndCap,
    'BLStrokeOptionsCore.join': SharedStateLayout.kStrokeJoin,
    'BLStrokeOptionsCore.transform_order':
        SharedStateLayout.kStrokeTransformOrder,
    'BLStrokeOptionsCore.width': SharedStateLayout.kStrokeWidth,
    'BLStrokeOptionsCore.miter_limit': SharedStateLayout.kStrokeMiterLimit,
    'BLStrokeOptionsCore.dash_offset': SharedStateLayout.kStrokeDashOffset,
    'BLStrokeOptionsCore.dash_array': SharedStateLayout.kStrokeDashArray,
    'BLApproximationOptions.sizeof': SharedStateLayout.kBaseStrokeStateSize -
        SharedStateLayout.kApproxFlattenMode,
    'BLApproximationOptions.flatten_mode': 0,
    'BLApproximationOptions.offset_mode': SharedStateLayout.kApproxOffsetMode -
        SharedStateLayout.kApproxFlattenMode,
    'BLApproximationOptions.flatten_tolerance':
        SharedStateLayout.kApproxFlattenTolerance -
            SharedStateLayout.kApproxFlattenMode,
    'BLApproximationOptions.simplify_tolerance':
        SharedStateLayout.kApproxSimplifyTolerance -
            SharedStateLayout.kApproxFlattenMode,
    'BLApproximationOptions.offset_parameter':
        SharedStateLayout.kApproxOffsetParameter -
            SharedStateLayout.kApproxFlattenMode,
    'RenderFetchDataHeader.sizeof': RenderFetchDataLayout.kPipelineData,
    'RenderFetchDataHeader.signature': RenderFetchDataLayout.kSignature,
    'RenderFetchDataHeader.batch_id': RenderFetchDataLayout.kBatchId,
    'RenderFetchDataHeader.ref_count': RenderFetchDataLayout.kRefCount,
    'RenderFetchDataHeader.extra': RenderFetchDataLayout.kExtra,
    'RenderFetchData.sizeof': RenderFetchDataLayout.kUpstreamSizeOf,
    'RenderFetchData.pipeline_data': RenderFetchDataLayout.kPipelineData,
    'RenderFetchData.style': RenderFetchDataLayout.kHandle,
    'RenderFetchData.destroy_func': RenderFetchDataLayout.kDestroyFunc,
    'Pipeline::FetchData.sizeof': RenderFetchDataLayout.kPipelineDataSize,
    'WorkerSynchronization.sizeof': WorkerSynchronizationLayout.kSizeOf,
    'WorkerSynchronization._header': WorkerSynchronizationLayout.kUseFutex,
    'WorkerSynchronization._status':
        WorkerSynchronizationLayout.kJobsRunningCount,
    'WorkerSynchronization._portable_data': WorkerSynchronizationLayout.kMutex,
    'WorkerSynchronization::Status.jobs_running_count': 0,
    'WorkerSynchronization::Status.threads_running_count':
        WorkerSynchronizationLayout.kThreadsRunningCount -
            WorkerSynchronizationLayout.kJobsRunningCount,
    'WorkerSynchronization::Status.waiting_for_completion':
        WorkerSynchronizationLayout.kWaitingForCompletion -
            WorkerSynchronizationLayout.kJobsRunningCount,
    'WorkerSynchronization::Status.futex_jobs_finished':
        WorkerSynchronizationLayout.kFutexJobsFinished -
            WorkerSynchronizationLayout.kJobsRunningCount,
    'WorkerSynchronization::Status.futex_bands_finished':
        WorkerSynchronizationLayout.kFutexBandsFinished -
            WorkerSynchronizationLayout.kJobsRunningCount,
  };

  test('every member of upstream is checked', () {
    expect(upstream.keys.toSet().difference(port.keys.toSet()), isEmpty);
  });

  test('offsets and sizes', () {
    final List<String> diff = <String>[
      for (final MapEntry<String, int> e in upstream.entries)
        if (port.containsKey(e.key) && port[e.key] != e.value)
          '${e.key}: port ${port[e.key]}, upstream ${e.value}',
    ];
    expect(diff, isEmpty);
  });
}
