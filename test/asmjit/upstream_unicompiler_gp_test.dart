// Port of the GP part of asmjit-testing/tests/asmjit_test_unicompiler.cpp
// (`test_gp_ops()`): conditions (branch, cmov, select), M, RM, MR, RR and RRR
// operations, with upstream's inputs and expected values.
//
// x86: the GP profiles of `test_x86_ops()` filtered by the host features
// (baseline, +ADX/BMI, +BMI2/LZCNT/MOVBE/POPCNT, all host features). AArch64: the
// host features (`test_a64_ops()`).
import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/upstream_unicompiler_suite.dart';

void main() {
  group('x86', () {
    if (!hostIsX64) {
      test('GP ops', () {}, skip: skipUnlessX64Host);
      return;
    }
    for (final profile in x86GpProfiles(CpuInfo.host().features)) {
      group('GP ops [${profile.name}]', () => defineGpOps(profile.features));
    }
  });

  group('aarch64', () {
    defineGpOps(CpuInfo.host().features, skip: skipUnlessA64Host);
  });
}
