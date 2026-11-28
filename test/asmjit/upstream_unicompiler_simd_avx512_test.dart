// Port of asmjit-testing/tests/asmjit_test_unicompiler.cpp, x86 SIMD
// profiles 10-13 of `test_x86_ops()` (+AVX512_F/BW/DQ/CD/VL, +IFMA/VBMI,
// +VNNI..., +BF16/FP16), filtered by the host features: 128, 256 and 512-bit
// `test_simd_ops()`. Hosts without AVX-512 reduce these profiles to earlier
// ones, so no AVX-512 code runs there.
import 'package:test/test.dart';

import '../support/upstream_unicompiler_suite.dart';

void main() {
  group('upstream unicompiler', () => defineX86SimdProfiles(10, 13));
}
