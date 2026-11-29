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

/// Every feature named by the profiles 0..13 of `test_x86_ops()` (the union
/// of the profiles filtered by a host that has every x86 feature).
final CpuFeatures _allProfileFeatures = () {
  final every = CpuFeatures();
  for (var id = 0; id <= X86Feature.kMaxValue; id++) {
    every.add(id);
  }
  final union = CpuFeatures();
  for (final profile in x86SimdProfiles(every)) {
    if (profile.index <= 13) union.addAll(profile.features.ids.toList());
  }
  return union;
}();

void main() {
  for (final profile in x86SimdProfiles(_allProfileFeatures)) {
    group('x86-64 #${profile.index} [${profile.name}] (compiled only)', () {
      group('128-bit', () {
        defineSimdOps(profile.features, VecWidth.k128, execute: false);
      });
      if (profile.features.has(X86Feature.kAVX2)) {
        group('256-bit', () {
          defineSimdOps(profile.features, VecWidth.k256, execute: false);
        });
      }
      if (profile.features.has(X86Feature.kAVX512_F)) {
        group('512-bit', () {
          defineSimdOps(profile.features, VecWidth.k512, execute: false);
        });
      }
    });
  }
}
