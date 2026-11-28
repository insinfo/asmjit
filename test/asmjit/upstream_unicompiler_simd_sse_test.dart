// Port of asmjit-testing/tests/asmjit_test_unicompiler.cpp, x86 SIMD
// profiles 0-5 of `test_x86_ops()` (SSE2, +SSE3, +SSSE3, +SSE4.1,
// +SSE4.2/BMI/LZCNT/POPCNT, +PCLMULQDQ), filtered by the host features:
// `test_simd_ops<VecWidth::k128>()` for each profile.
import 'package:test/test.dart';

import '../support/upstream_unicompiler_suite.dart';

void main() {
  group('upstream unicompiler', () => defineX86SimdProfiles(0, 5));
}
