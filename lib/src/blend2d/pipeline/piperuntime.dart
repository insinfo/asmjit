// Port of blend2d/pipeline/piperuntime_p.h and piperuntime.cpp
// (`PipeRuntime`, `PipeProvider`, `PipeLookupCache`).
//
// The lookup cache has `N = 8` entries (upstream uses 16 on X86 hosts to be
// SSE2 friendly and 8 elsewhere; the size only affects how many pipelines are
// cached, not their results). The SIMD array lookup is the scalar loop.

import '../core/result.dart';
import 'pipedefs.dart';

/// `bl::Pipeline::PipeRuntimeType`.
abstract final class PipeRuntimeType {
  /// Static runtime that doesn't use JIT (can be either a reference
  /// reference in pure C++ or a SIMD optimized one).
  static const int kStatic = 0;

  /// JIT runtime, which provides dynamic pipeline construction.
  static const int kJIT = 1;
}

/// `bl::Pipeline::PipeRuntimeFlags`.
abstract final class PipeRuntimeFlags {
  static const int kNone = 0;
  static const int kIsolated = 0x01;
}

/// `PipeRuntime::Funcs::test` / `get` signature.
typedef PipeRuntimeGetFunc = BLResult Function(
    PipeRuntime self, int signature, DispatchData out, PipeLookupCache? cache);

/// `PipeRuntime::Funcs` - functions exposed by the runtime that are copied
/// to `PipeProvider` to make them local in the rendering context.
final class PipeRuntimeFuncs {
  PipeRuntimeGetFunc? test;
  PipeRuntimeGetFunc? get;

  void assign(PipeRuntimeFuncs other) {
    test = other.test;
    get = other.get;
  }
}

/// `bl::Pipeline::PipeRuntime` - a base class used by either the dynamic
/// (JIT) or the static runtime. The purpose of this class is to create an
/// interface that is used by the rendering context so it doesn't have to
/// know which kind of pipelines it uses.
class PipeRuntime {
  /// Type of the runtime, see [PipeRuntimeType] (`_runtime_type`; Dart's
  /// `Object.runtimeType` takes the plain name).
  int pipeRuntimeType = PipeRuntimeType.kStatic;

  /// Runtime flags.
  int runtimeFlags = PipeRuntimeFlags.kNone;

  /// Size of this runtime in bytes (informative in the port).
  int runtimeSize = 0;

  /// Runtime destructor.
  void Function(PipeRuntime self)? destroyFunc;

  /// Functions exposed by the runtime.
  final PipeRuntimeFuncs funcs = PipeRuntimeFuncs();

  void destroy() => destroyFunc!(this);
}

/// `bl::Pipeline::PipeProvider` - pipeline provider.
final class PipeProvider {
  PipeRuntime? _runtime;
  final PipeRuntimeFuncs _funcs = PipeRuntimeFuncs();

  bool get isInitialized => _runtime != null;

  void init(PipeRuntime runtime) {
    _runtime = runtime;
    _funcs.assign(runtime.funcs);
  }

  void reset() {
    _runtime = null;
    _funcs.test = null;
    _funcs.get = null;
  }

  PipeRuntime? get runtime => _runtime;

  BLResult test(int signature, DispatchData out, PipeLookupCache? cache) =>
      _funcs.test!(_runtime!, signature, out, cache);

  BLResult get(int signature, DispatchData out, PipeLookupCache? cache) =>
      _funcs.get!(_runtime!, signature, out, cache);
}

/// `bl::Pipeline::PipeLookupCache` - a local cache used by the rendering
/// engine to store `N` recently used pipelines so it doesn't have to use
/// `PipeProvider` that that has a considerably higher overhead.
final class PipeLookupCache {
  /// Number of cached pipelines, must be multiply of 4.
  static const int N = 8;

  /// Array of signatures for the lookup, uninitialized signatures are zero.
  final List<int> signatures = List<int>.filled(N, 0);

  /// Index where the next signature will be written (incremental, wraps to
  /// zero).
  int currentIndex = 0;

  /// Array of functions matching signatures stored in [signatures].
  final List<DispatchData> dispatchDataArray =
      List<DispatchData>.generate(N, (int i) => DispatchData());

  void reset() {
    signatures.fillRange(0, N, 0);
    currentIndex = 0;
  }

  DispatchData dispatchData(int index) => dispatchDataArray[index];

  void store(int signature, DispatchData dispatchData) {
    assert(signature != 0);
    signatures[currentIndex] = signature;
    dispatchDataArray[currentIndex].assign(dispatchData);
    currentIndex = (currentIndex + 1) % N;
  }
}

/// `IndexMatch` - result of [cacheLookup].
extension type const PipeLookupIndexMatch(int index) {
  bool get matched => index < PipeLookupCache.N;
}

/// `cache_lookup()`.
PipeLookupIndexMatch cacheLookup(PipeLookupCache cache, int signature) {
  int i;
  for (i = 0; i < PipeLookupCache.N; i++) {
    if (cache.signatures[i] == signature) break;
  }
  return PipeLookupIndexMatch(i);
}
