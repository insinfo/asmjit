// Port of asmjit-testing/tests/asmjit_test_unicompiler.cpp with the host
// features: the last x86 SIMD profile of `test_x86_ops()` ([ALL]) and
// `test_a64_ops()` (`test_simd_ops<VecWidth::k128>()` on AArch64).
import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/upstream_unicompiler_suite.dart';

void main() {
  group('upstream unicompiler', () {
    defineX86SimdProfiles(14, 14);

    group('aarch64 128-bit', () {
      defineSimdOps(CpuInfo.host().features, VecWidth.k128,
          skip: skipUnlessA64Host);
    });
  });
}
