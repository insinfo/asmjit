// Upstream assembler goldens (asmjit-testing/tests/
// asmjit_test_assembler_{x86,x64,a64}.cpp) emitted with instruction
// validation enabled, as upstream's `asmjit_test_assembler --validate`
// (`DiagnosticOptions::kValidateAssembler`): every case must still pass
// validation and match upstream byte for byte (upstream passes all of them
// with --validate). The same ratchet of unsupported cases applies (see
// test/support/asm_goldens.dart).
import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/a64_goldens.dart';
import '../support/asm_goldens.dart';
import '../support/x86_goldens.dart';

void main() {
  group('x86 --validate', () {
    assemblerGoldens('x86',
        (expr) => assembleX86Golden(expr, Environment.x86(), validate: true));
  });
  group('x64 --validate', () {
    assemblerGoldens(
        'x64',
        (expr) =>
            assembleX86Golden(expr, Environment.x64SysV(), validate: true));
  });
  group('a64 --validate', () {
    assemblerGoldens('a64', (expr) => assembleA64Golden(expr, validate: true));
  });
}
