// The compiler test cases of upstream asmjit
// (asmjit-testing/tests/asmjit_test_compiler_x86.cpp, `X86Test_*`, and
// asmjit_test_compiler_a64.cpp, `A64Test_*`): for every upstream test case
// its name (`TestCase::name()`) and the body of its `compile()`, in the order
// upstream registers them (the order of test/data/asmjit_compiler_*.txt).
//
// A `compile` function receives an already constructed X86Compiler or
// A64Compiler (for any Environment) and does exactly what upstream
// `compile()` does; it does not depend on the host. The addresses of the
// native functions (and data) upstream passes as immediates come from
// [CaseFunctions].
import 'package:asmjit/asmjit.dart';

export 'upstream_compiler_a64_cases.dart' show a64CompilerCases;
export 'upstream_compiler_x86_cases.dart'
    show x86CompilerCases, compileFuncCallSimd;

/// Resolves the addresses of the external functions (and data) an upstream
/// test case uses, by the name of the upstream symbol: `called_fn`,
/// `called_fn_add`, `called_fn_mul`, `called_fn_cdecl`, `dummy`, `op`,
/// `memcpy`, `memcmp` and `token` (the string of FuncCallBase2).
abstract class CaseFunctions {
  int address(String name);

  /// Whether the code is built with `kValidateIntermediate` (the execution
  /// tests): a few upstream test cases use operands that upstream's own
  /// validation rejects, which the port replaces by valid ones then (see
  /// ShlRor and FuncCallAVXClobber). Without validation (the comparison of
  /// the logs) the operands are upstream's.
  bool get validated;
}

/// [CaseFunctions] from a map of real addresses (for executing the code).
class CaseFunctionMap implements CaseFunctions {
  final Map<String, int> addresses;

  const CaseFunctionMap(this.addresses);

  @override
  bool get validated => true;

  @override
  int address(String name) =>
      addresses[name] ?? (throw ArgumentError.value(name, 'name', 'unknown'));
}

/// [CaseFunctions] returning distinct fake addresses of at least 2^32 (which
/// `normalizeCompilerLog()` replaces by `<addr>`), for building the code
/// without executing it.
class DummyCaseFunctions implements CaseFunctions {
  final Map<String, int> _addresses = {};

  @override
  bool get validated => false;

  @override
  int address(String name) => _addresses.putIfAbsent(
      name, () => 0x7F0012345000 + 0x1000 * _addresses.length);
}

/// An upstream compiler test case.
class UpstreamCompilerCase {
  /// Exactly upstream `TestCase::name()`.
  final String name;

  /// The body of upstream `compile()` (the compiler is an X86Compiler for
  /// [x86CompilerCases] and an A64Compiler for [a64CompilerCases]).
  final void Function(BaseCompiler cc, CaseFunctions fns) compile;

  const UpstreamCompilerCase(this.name, this.compile);

  @override
  String toString() => name;
}

/// The case named [name] of [cases].
UpstreamCompilerCase compilerCaseNamed(
        List<UpstreamCompilerCase> cases, String name) =>
    cases.firstWhere((c) => c.name == name,
        orElse: () => throw ArgumentError.value(name, 'name', 'no such case'));
