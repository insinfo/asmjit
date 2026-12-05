// Execution parity of the JIT pipelines the port generates, on the random
// fills of test/blend2d/pipeline_upstream_test.dart (BoxA/BoxU/analytic
// fills of PRGB32/XRGB32/A8 with solid, pattern and gradient sources, with
// valid pixels):
//
// (b) with upstream's JIT pipelines (test/data/blend2d_pipeline_jit_
//     <profile>.txt, tool/upstream_blend2d/pipeline_dump.cpp `jit`): every
//     destination (and the cells and bits of analytic fills after the fill;
//     600 more cases with destinations up to 300 pixels wide and analytic
//     boxes that don't start at zero)
//     must be identical, for the profiles the host can execute (a64 on
//     AArch64, SSE2/SSE4.1 on x86-64);
// (a) with the reference pipeline, whose results are upstream's, for the
//     host CPU and the other x86 profiles the host has (AVX2, AVX-512 with
//     masked-op hints): identical destinations, except radial gradients,
//     which may differ by 2 as upstream's bl_test_context_jit allows (FMA),
//     dithered gradients into A8 destinations, which upstream's JIT doesn't
//     dither, and analytic SrcCopy fills of A8 destinations, where
//     upstream's JIT differs from its reference depending on the alignment
//     of the destination (both checked by (b)).
//
// Hosts without JIT pipelines (32-bit) skip the tests, as upstream falls
// back to the static runtime.
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:test/test.dart';

import '../../support/blend2d_jit.dart';
import '../pipeline_upstream_test.dart' as cases;

const List<int> _sse2 = [X86Feature.kSSE, X86Feature.kSSE2];
const List<int> _sse41 = [
  X86Feature.kSSE,
  X86Feature.kSSE2,
  X86Feature.kSSE3,
  X86Feature.kSSSE3,
  X86Feature.kSSE4_1
];
const List<int> _avx2 = [
  ..._sse41,
  X86Feature.kSSE4_2,
  X86Feature.kAVX,
  X86Feature.kAVX2,
  X86Feature.kBMI,
  X86Feature.kBMI2,
  X86Feature.kFMA
];

CpuFeatures _features(List<int> ids) {
  final f = CpuFeatures();
  for (final id in ids) {
    f.add(id);
  }
  return f;
}

bool get _isX86 => Environment.host().arch.isX86Family;

final String? _skip =
    JitPipelineCall.isSupported ? null : 'JIT pipelines need a 64-bit host';

/// Whether case [line] (a pipeline_upstream_test line) is run with JIT
/// pipelines: A8 destinations with XRGB32 pattern sources are never
/// compiled upstream (simplified to a solid fill by the rendering context).
/// The cases of pipeline_upstream_test plus the 600 wider ones of the JIT
/// data (pipeline_dump.cpp `jit`).
const int _caseCount = 3600;

bool _jitCase(String line) {
  final f = line.split(' ');
  return !(f[2] == '3' && f[8] == '1' && f[9] == '2');
}

void main() {
  final host = CpuInfo.host();

  // (b) Upstream's JIT results.
  final upstreamProfiles = <(String, List<int>?)>[
    if (!_isX86) ('a64', null),
    if (_isX86) ('sse2', _sse2),
    if (_isX86) ('sse41', _sse41),
  ];
  for (final (name, ids) in upstreamProfiles) {
    final has = ids == null || ids.every(host.features.has);
    test('JIT ($name) matches upstream JIT pipelines', () {
      final upstream = <int, String>{};
      for (final line in File('test/data/blend2d_pipeline_jit_$name.txt')
          .readAsLinesSync()) {
        if (line.startsWith('#')) continue;
        final i = line.indexOf(' ');
        upstream[int.parse(line.substring(0, i))] = line.substring(i + 1);
      }
      final rt = PipeDynamicRuntime();
      if (ids != null) rt.setCpuFeatures(_features(ids), 0);
      addTearDown(rt.dispose);

      var compared = 0;
      final failures = <String>[];
      for (var k = 0; k < upstream.length; k++) {
        final expected = upstream[k]!;
        final line = cases.runCase(k, runtime: rt, validPixels: true);
        final actual = jitExecTail(line);
        if (actual == 'skip' && expected == 'skip') continue;
        if (actual != expected) {
          failures.add('case $k: $actual, upstream $expected\n  $line');
        }
        compared++;
      }
      expect(failures, isEmpty,
          reason: '${failures.length} fills differ:\n'
              '${failures.take(10).join('\n')}');
      expect(compared, greaterThan(3000));
    }, skip: _skip ?? (has ? null : 'the host has no $name'));
  }

  // (a) The reference pipeline.
  final profiles = <(String, CpuFeatures, int)>[
    ('host', CpuFeatures.from(host.features), host.hints),
    if (_isX86 && _avx2.every(host.features.has)) ('avx2', _features(_avx2), 0),
    if (_isX86 && host.features.has(X86Feature.kAVX512_BW))
      ('avx512m', CpuFeatures.from(host.features), jitAvx512Hints),
  ];
  for (final (name, features, hints) in profiles) {
    test('JIT ($name) matches the reference pipeline', () {
      final rt = PipeDynamicRuntime()..setCpuFeatures(features, hints);
      addTearDown(rt.dispose);

      var compared = 0;
      final failures = <String>[];
      for (var k = 0; k < _caseCount; k++) {
        final refLine = cases.runCase(k, validPixels: true);
        if (!_jitCase(refLine)) continue;
        if (refLine.endsWith('pending') || refLine.endsWith('NI')) continue;
        final f = refLine.split(' ');
        // f: 'f' k dstFmt compOp fillType w h dstStride fetchKind ...
        final gradient = f[8] == '2';
        final radial = gradient && f[9] == '1';
        final dither = gradient && f[11] == '2';
        if (dither && f[2] == '3') continue;
        // Analytic SrcCopy fills of A8 destinations: upstream's JIT differs
        // from its reference pipeline for some destination alignments
        // (case 3409, `pipeline_dump jit` vs `jitref`; (b) checks the JIT).
        if (f[2] == '3' && f[3] == '1' && f[4] == '3') continue;

        final refDst = Uint8List.fromList(cases.dst);
        final jitLine = cases.runCase(k, runtime: rt, validPixels: true);

        final h = int.parse(f[6]), stride = int.parse(f[7]);
        var maxDiff = 0;
        for (var i = 0; i < stride * h; i++) {
          final d = (refDst[i] - cases.dst[i]).abs();
          if (d > maxDiff) maxDiff = d;
        }
        compared++;
        if (maxDiff > (radial ? 2 : 0)) {
          failures.add('case $k: max diff $maxDiff\n  ref: $refLine\n  jit: '
              '$jitLine');
        }
      }
      expect(failures, isEmpty,
          reason: '${failures.length} fills differ:\n'
              '${failures.take(10).join('\n')}');
      expect(compared, greaterThan(1500));
    }, skip: _skip);
  }
}
