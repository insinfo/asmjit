// Port of upstream asmjit-testing/tests/asmjit_test_environment.cpp (see
// test/support/asmjit_test_environment.dart; tool/asmjit_test_environment.dart
// prints the report): every virtual memory and JitRuntime step of the host
// must succeed, and the empty function written to each kind of memory must
// run. On macOS arm64 the report of the port and of upstream (built from
// asmjit-testing) are the same, addresses aside.
import 'package:test/test.dart';

import '../support/asmjit_test_environment.dart';

void main() {
  test('asmjit_test_environment', () {
    final r = runTestEnvironment();
    final out = '${r.out}';
    expect(r.failures, isEmpty, reason: out);

    expect(out, startsWith('AsmJit Environment Test v1.21.0 [Arch='));
    for (final section in [
      'Build Options:',
      'Build Backends:',
      'Build Features:',
      'CPU Info:',
      'CPU Features:',
      'CPU Hints:',
      'Large/Huge Pages Info:',
      'Hardened Environment Info:',
      'Virtual Memory Allocation (RW - Flipping Permissions RW<->RX):',
    ]) {
      expect(out, contains('$section\n'));
    }
    if (testEnvironmentHasJit) {
      expect(out, contains('JitRuntime (<no params>):\n'));
      expect(out, contains('  Runtime.release() result: success\n'));
    }
  });
}
