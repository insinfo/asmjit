// Port of asmjit-testing/tests/asmjit_test_unicompiler.cpp, x86 SIMD
// profiles 6-9 of `test_x86_ops()` (+AVX, +AVX2, +F16C/FMA/VAES/VPCLMULQDQ,
// +AVX_VNNI...), filtered by the host features: `test_simd_ops<k128>()` and,
// with AVX2, `test_simd_ops<k256>()`. Hosts without AVX reduce these
// profiles to earlier ones, so no AVX code runs there.
import 'package:test/test.dart';

import '../support/upstream_unicompiler_suite.dart';

void main() {
  group('upstream unicompiler', () => defineX86SimdProfiles(6, 9));
}
