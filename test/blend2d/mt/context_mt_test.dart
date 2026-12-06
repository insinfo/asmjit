// The asynchronous (multithreaded) rendering context compared with
// upstream's (doc/design_multithread.md, "Estratégia de validação").
//
// Every scene of test/data/blend2d_context.txt and
// test/data/blend2d_context_mtscenes.txt is rendered with
// `BLContextCreateInfo.threadCount` = 1, 2, 4 and 8 (worker isolates of the
// global thread pool, the user thread is worker 0) and the reference
// pipelines, and must give upstream's result with the same thread count
// (test/data/blend2d_context_mt<N>.txt, recorded by
// tool/upstream_blend2d/context_dump.cpp with CONTEXT_DUMP_THREADS=N; see
// tool/gen_blend2d_data.dart `contextmt`). Upstream's asynchronous context
// was patched for the data (tool/upstream_blend2d/patches/):
//
//   - workdata_revert_edge_builder.diff: a render call or a job that fails
//     reverts the edge builder and corrupts the ascending edges of commands
//     recorded earlier in the batch (upstream crashes in mt_state_2);
//   - rastercontext_sync_work_state.diff: after a batch the user thread's
//     edge builder keeps the integer clip box of the last job it processed
//     (upstream's output then depends on the scheduling with 2+ threads).
//
// Where upstream's asynchronous context differs from its synchronous one is
// checked too (the list is in [_kMtDiffersFromSync]).

import 'package:asmjit/asmjit.dart' show Arch, Environment;
import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart'
    show PipeDynamicRuntime;
import 'package:asmjit/src/blend2d/raster/workermanager.dart';
import 'package:test/test.dart';

import '../context_data.dart';
import '../geometry_data.dart';
import 'mt_support.dart';

/// Scenes of the multithreaded set that hit undefined behavior of upstream
/// (`init_pattern_affine()` of a pattern area of height 0 divides by zero;
/// arm64 gives 0, the port throws): name and format.
const Set<String> _kUpstreamUndefinedBehavior = <String>{'mt_size_1 1'};

/// Scenes (name and format) whose pixels upstream's asynchronous context
/// renders differently from its synchronous one (any thread count): fills
/// of masks with alpha (`FillBoxMaskA`: the synchronous context uses
/// `kVMaskA8WithGA` when the alpha is 255, the asynchronous one when it's
/// not).
/// Scenes whose upstream JIT result isn't reproducible:
///
///   - `rnd30` (A8) depends on the address of the destination (see
///     test/blend2d/jit/jit_context_test.dart: upstream's AArch64 JIT
///     pipelines for analytic SrcCopy fills of A8 destinations depend on
///     alignment);
///   - `mt_rnd3` (A8) is nondeterministic in upstream's asynchronous context
///     with JIT pipelines and 2+ threads (measured with the patched
///     context_dump, CONTEXT_DUMP_SET=mt CONTEXT_DUMP_JIT=1: 2 distinct
///     results in 10 runs with 2 threads, 8 in 10 runs with 4 threads); the
///     port gives the same set of results, in mode A and mode B alike (the
///     reference pipelines are deterministic; doc/design_multithread.md
///     §15).
const Set<String> _kJitAlignmentDependent = <String>{'rnd30 3', 'mt_rnd3 3'};

const Set<String> _kMtDiffersFromSync = <String>{
  'blit_7 2',
  'blit_7 3',
  'mt_styles_4 3',
};

final class _Scene {
  _Scene(this.key, this.script, this.libm, this.st);

  final String key;
  final String script;
  final String libm;
  final String st;
}

List<_Scene> _scenes() {
  final List<_Scene> out = <_Scene>[];
  for (final String file in <String>[
    'blend2d_context.txt',
    'blend2d_context_mtscenes.txt'
  ]) {
    for (final String line in readData(file).skip(1)) {
      final (String scene, String expected, String libm) = splitScene(line);
      final List<String> f = scene.split(' ');
      out.add(_Scene('${f[0]} ${f[3]}', scene, libm, expected));
    }
  }
  return out;
}

List<String> _upstreamResults(String file) => <String>[
      for (final String line in readData(file))
        if (!line.startsWith('#')) line.substring(line.indexOf(' ') + 1),
    ];

void main() {
  final BLFontFace face = BLFontFace();
  final List<_Scene> scenes = _scenes();

  setUpAll(() async {
    expect(face.createFromFile('test/data/fonts/ABeeZee-Regular.ttf'),
        BLResultCode.kSuccess);
    await mtSetUpThreadPool(7);
  });

  String render(_Scene s, int threadCount, int flags,
      [int backend = BLContextThreadingBackend.kIsolates,
      bool pipelined = false]) {
    mtLibmTable!.load(s.libm.split(' '));
    final LibmReplay replay = LibmReplay(s.libm.split(' '));
    try {
      return withLibm(
          replay,
          () => SceneRunner(face, s.script,
                  createFlags: flags,
                  threadCount: threadCount,
                  threadingBackend: backend,
                  pipelinedBatches: pipelined)
              .run());
    } catch (err, st) {
      return 'exception: $err\n$st';
    }
  }

  test('thread_count property and workers', () {
    for (final int n in <int>[1, 2, 4, 8]) {
      final BLImage img = BLImage();
      img.create(64, 64, BLFormat.kPRGB32);
      final BLContext ctx = BLContext();
      expect(
          ctx.begin(
              img,
              BLContextCreateInfo(
                  flags: BLContextCreateFlags.kDisableJit, threadCount: n)),
          BLResultCode.kSuccess);
      expect(ctx.threadCount, n);
      expect(ctx.end(), BLResultCode.kSuccess);
    }

    // `FALLBACK_TO_SYNC` with one thread renders synchronously.
    final BLImage img = BLImage();
    img.create(16, 16, BLFormat.kPRGB32);
    final BLContext ctx = BLContext();
    ctx.begin(
        img,
        BLContextCreateInfo(
            flags: BLContextCreateFlags.kFallbackToSync, threadCount: 1));
    expect(ctx.threadCount, 0);
    ctx.end();
  });

  for (final int n in <int>[1, 2, 4, 8]) {
    test('scenes, thread_count = $n (reference pipelines)', () {
      final List<String> expected =
          _upstreamResults('blend2d_context_mt$n.txt');
      expect(expected.length, scenes.length);
      final List<String> failures = <String>[];
      int nondeterministic = 0;
      for (int i = 0; i < scenes.length; i++) {
        final _Scene s = scenes[i];
        if (_kUpstreamUndefinedBehavior.contains(s.key)) continue;
        if (expected[i] == 'nondeterministic') {
          nondeterministic++;
          continue;
        }
        final String got = render(s, n, BLContextCreateFlags.kDisableJit);
        if (got != expected[i]) {
          failures.add('${s.key}:\n  got      $got\n  expected ${expected[i]}');
        }
      }
      expect(mtLibmTable!.missing, 0, reason: 'libm calls of the workers');
      expect(nondeterministic, 0);
      expect(failures, isEmpty,
          reason: '${failures.length} scenes differ:\n'
              '${failures.take(6).join('\n')}');
    });
  }

  final bool jitA64 =
      PipeDynamicRuntime.isAvailable && Environment.host().arch == Arch.aarch64;
  // Mode A (isolates), mode B variants B1 (native threads), B2 (hybrid:
  // jobs on isolates, bands on native threads) and B3 (pipelined batches,
  // with B1 or B2 jobs).
  for (final (int n, int backend, bool pipelined) in <(int, int, bool)>[
    for (final int n in <int>[1, 2, 4, 8]) ...<(int, int, bool)>[
      (n, BLContextThreadingBackend.kIsolates, false),
      (n, BLContextThreadingBackend.kNativeThreads, false),
    ],
    for (final int n in <int>[2, 8])
      (n, BLContextThreadingBackend.kHybrid, false),
    for (final int n in <int>[1, 4])
      (n, BLContextThreadingBackend.kNativeThreads, true),
    for (final int n in <int>[2, 8])
      (n, BLContextThreadingBackend.kHybrid, true),
  ]) {
    final String mode = switch (backend) {
          BLContextThreadingBackend.kIsolates => 'isolates',
          BLContextThreadingBackend.kNativeThreads => 'native threads',
          _ => 'hybrid',
        } +
        (pipelined ? ', pipelined' : '');
    test('scenes, thread_count = $n (JIT pipelines, $mode)', () {
      final List<String> expected =
          _upstreamResults('blend2d_context_mt${n}_jit_a64.txt');
      expect(expected.length, scenes.length);
      final List<String> failures = <String>[];
      for (int i = 0; i < scenes.length; i++) {
        final _Scene s = scenes[i];
        if (_kUpstreamUndefinedBehavior.contains(s.key) ||
            _kJitAlignmentDependent.contains(s.key) ||
            expected[i] == 'nondeterministic') {
          continue;
        }
        final String got = render(s, n, 0, backend, pipelined);
        if (got != expected[i]) {
          failures.add('${s.key}:\n  got      $got\n  expected ${expected[i]}');
        }
      }
      expect(mtLibmTable!.missing, 0, reason: 'libm calls of the workers');
      expect(failures, isEmpty,
          reason: '${failures.length} scenes differ:\n'
              '${failures.take(6).join('\n')}');
    },
        skip: jitA64
            ? null
            : 'upstream JIT data recorded on AArch64 (other hosts: the next '
                'test)');
  }

  // Hosts with JIT pipelines other than AArch64 (no upstream data): the
  // pixels of the JIT pipelines with 4 threads must equal the synchronous
  // ones, except where upstream's MT differs from its synchronous context
  // and A8 destinations (upstream's JIT pipelines of analytic SrcCopy fills
  // of A8 depend on the alignment of the band, see _kJitAlignmentDependent).
  test('JIT pipelines, thread_count = 4 equals synchronous (pixels)', () {
    final List<String> failures = <String>[];
    for (final _Scene s in scenes) {
      if (_kUpstreamUndefinedBehavior.contains(s.key) ||
          _kMtDiffersFromSync.contains(s.key) ||
          s.key.endsWith(' 3')) {
        continue;
      }
      final String st = render(s, 0, 0);
      final String mt = render(s, 4, 0);
      if (st.split(' ').first != mt.split(' ').first) {
        failures.add('${s.key}: sync $st, 4 threads $mt');
      }
    }
    expect(failures, isEmpty,
        reason: '${failures.length} scenes differ:\n'
            '${failures.take(6).join('\n')}');
  },
      skip: PipeDynamicRuntime.isAvailable && !jitA64
          ? null
          : 'covered by the upstream data on AArch64 / no JIT');

  // Chaos test (doc/design_multithread.md, "Teste de caos"): workers spin a
  // random time before each job, band and barrier; the result must not
  // change.
  test('chaos', () {
    const List<String> names = <String>[
      'mt_batches',
      'mt_jobs_0',
      'mt_jobs_3',
      'mt_styles_1',
      'mt_state_0',
      'mt_state_2',
      'mt_size_0',
      'mt_rnd1',
      'mt_rnd7',
    ];
    final List<String> failures = <String>[];
    try {
      for (final int n in <int>[2, 4, 8]) {
        final List<String> expected =
            _upstreamResults('blend2d_context_mt$n.txt');
        for (int i = 0; i < scenes.length; i++) {
          final _Scene s = scenes[i];
          if (!names.contains(s.key.split(' ').first) ||
              _kUpstreamUndefinedBehavior.contains(s.key)) {
            continue;
          }
          for (int seed = 1; seed <= 3; seed++) {
            BLRasterMtDebug.chaosSeed = seed * 7919 + n;
            final String got = render(s, n, BLContextCreateFlags.kDisableJit);
            if (got != expected[i]) failures.add('${s.key} n=$n seed=$seed');
          }
        }
      }
    } finally {
      BLRasterMtDebug.chaosSeed = 0;
    }
    expect(failures, isEmpty);
  });

  test("upstream's asynchronous pixels equal the synchronous ones", () {
    // Results (op results and error flags) differ in expected ways - jobs
    // report errors through the error flags, the pipeline is resolved before
    // edges are built - but the pixels only in the listed scenes.
    final List<String> differs = <String>[];
    for (final int n in <int>[1, 2, 4, 8]) {
      final List<String> expected =
          _upstreamResults('blend2d_context_mt$n.txt');
      for (int i = 0; i < scenes.length; i++) {
        final String mt = expected[i];
        if (mt == 'nondeterministic') continue;
        if (mt.split(' ').first != scenes[i].st.split(' ').first) {
          differs.add(scenes[i].key);
        }
      }
    }
    expect(differs.toSet(), _kMtDiffersFromSync);
  });
}
