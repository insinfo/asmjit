// The native pipeline data a JIT pipeline reads (the port's addition):
// upstream passes pointers to `ContextData`, `FillData` and `FetchData` to the
// generated function; the port keeps these structs as Dart objects, so a call
// marshals them into native memory with upstream's layout ([PipeLayout]).

part of 'jit.dart';

/// Calls of native pipelines with the Dart pipeline data.
abstract final class JitPipelineCall {
  /// Runs [func] (`FillFunc`) on [ctxData], [fillData] and [fetchData].
  static void run(JitFunction func, ContextData ctxData, FillData fillData,
      FetchData fetchData) {
    throw UnsupportedError('JIT pipelines need native pipeline data');
  }
}
