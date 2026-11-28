// Upstream AArch64 assembler goldens (asmjit-testing/tests/
// asmjit_test_assembler_a64.cpp), emitted through the generic
// `A64Assembler.emit(instId, operands)` path; see
// test/support/asm_goldens.dart for the data and the ratchet of unsupported
// cases and test/support/a64_goldens.dart for the expression evaluator.
import '../support/a64_goldens.dart';
import '../support/asm_goldens.dart';

void main() => assemblerGoldens('a64', assembleA64Golden);
