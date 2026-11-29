// Port of upstream asmjit-testing/tests/asmjit_test_environment.cpp: prints
// the build options and the CPU, and checks the virtual memory and the
// JitRuntime of the host (see test/support/asmjit_test_environment.dart).
//
// Usage: dart run tool/asmjit_test_environment.dart
import 'dart:io';

import '../test/support/asmjit_test_environment.dart';

void main() {
  final r = runTestEnvironment();
  stdout.write(r.out);
  if (r.failures.isNotEmpty) {
    stderr.writeln('Failed: ${r.failures.join(', ')}');
    exitCode = 1;
  }
}
