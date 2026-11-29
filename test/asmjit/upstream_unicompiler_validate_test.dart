// The SIMD functions of asmjit-testing/tests/asmjit_test_unicompiler.cpp
// compiled for x86-64 with every CPU profile of `test_x86_ops()` (not
// filtered by the host), at 128, 256 (AVX2) and 512 (AVX512_F) bits, with
// both validations of upstream's JIT context (kValidateAssembler and
// kValidateIntermediate), on any host and without executing them.
//
// Upstream runs its suite only with the profiles of the host; the port also
// compiles the others because no local machine has AVX-512 (execution of
// those profiles happens on the CI runners that have it).
import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/upstream_unicompiler_suite.dart';

/// Every feature named by the profiles of `test_x86_ops()` that
/// [CpuFeatures] models.
final CpuFeatures _allProfileFeatures = featuresFromSet({
  'CMOV', 'FPU', 'SSE', 'SSE2', 'SSE3', 'SSSE3', 'SSE4_1', 'SSE4_2', //
  'ADX', 'BMI', 'BMI2', 'LZCNT', 'POPCNT', 'PCLMULQDQ', 'AVX', 'AVX2',
  'F16C', 'FMA', 'VAES', 'VPCLMULQDQ', 'AVX512_F', 'AVX512_BW', 'AVX512_DQ',
  'AVX512_CD', 'AVX512_VL', 'AVX512_VNNI', 'X64',
});

void main() {
  for (final profile in x86SimdProfiles(_allProfileFeatures)) {
    final f = profile.filtered;
    group('x86-64 #${profile.index} [${profile.name}] (compiled only)', () {
      group('128-bit', () {
        defineSimdOps(profile.features, VecWidth.k128, execute: false);
      });
      if (f.contains('AVX2')) {
        group('256-bit', () {
          defineSimdOps(profile.features, VecWidth.k256, execute: false);
        });
      }
      if (f.contains('AVX512_F')) {
        group('512-bit', () {
          defineSimdOps(profile.features, VecWidth.k512, execute: false);
        });
      }
    });
  }
}
