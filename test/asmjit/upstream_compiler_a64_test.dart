// Ports of the upstream AArch64 compiler tests
// (asmjit-testing/tests/asmjit_test_compiler_a64.cpp): each test compiles the
// upstream case (the port of its `compile()` in
// test/support/upstream_compiler_a64_cases.dart) with A64Compiler and checks
// what upstream `run()` checks, executed under the JIT on AArch64 hosts.
import 'dart:ffi';

import 'package:asmjit/asmjit.dart';
import 'package:ffi/ffi.dart';
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/upstream_compiler_cases.dart';

typedef _N0 = Uint32 Function();
typedef _D0 = int Function();
typedef _N1 = Uint32 Function(Uint32);
typedef _D1 = int Function(int);
typedef _N2 = Uint32 Function(Uint32, Uint32);
typedef _D2 = int Function(int, int);
typedef _N3 = Uint32 Function(Uint32, Uint32, Uint32);
typedef _D3 = int Function(int, int, int);
typedef _N4 = Uint32 Function(Uint32, Uint32, Uint32, Uint32);
typedef _D4 = int Function(int, int, int, int);
typedef _N5 = Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D5 = int Function(int, int, int, int, int);
typedef _N6 = Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D6 = int Function(int, int, int, int, int, int);
typedef _N7 = Uint32 Function(
    Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D7 = int Function(int, int, int, int, int, int, int);
typedef _N8 = Uint32 Function(
    Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D8 = int Function(int, int, int, int, int, int, int, int);
typedef _N9 = Uint32 Function(
    Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D9 = int Function(int, int, int, int, int, int, int, int, int);
typedef _N10 = Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32, Uint32,
    Uint32, Uint32, Uint32, Uint32);
typedef _D10 = int Function(int, int, int, int, int, int, int, int, int, int);
typedef _N11 = Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32, Uint32,
    Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D11 = int Function(
    int, int, int, int, int, int, int, int, int, int, int);
typedef _N12 = Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32, Uint32,
    Uint32, Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D12 = int Function(
    int, int, int, int, int, int, int, int, int, int, int, int);
typedef _N13 = Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32, Uint32,
    Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D13 = int Function(
    int, int, int, int, int, int, int, int, int, int, int, int, int);
typedef _N14 = Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32, Uint32,
    Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D14 = int Function(
    int, int, int, int, int, int, int, int, int, int, int, int, int, int);
typedef _N15 = Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32, Uint32,
    Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32, Uint32);
typedef _D15 = int Function(
    int, int, int, int, int, int, int, int, int, int, int, int, int, int, int);
typedef _N16 = Uint32 Function(
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32,
    Uint32);
typedef _D16 = int Function(int, int, int, int, int, int, int, int, int, int,
    int, int, int, int, int, int);

typedef _VoidPtr3Native = Void Function(Pointer, Pointer, Pointer);
typedef _VoidPtr3Dart = void Function(Pointer, Pointer, Pointer);
typedef _IntNative = Int32 Function();
typedef _IntDart = int Function();
typedef _BranchNative = Void Function(Pointer<Uint8>, IntPtr);
typedef _BranchDart = void Function(Pointer<Uint8>, int);
typedef _FloatOpNative = Float Function(Float, Float, Uint32);
typedef _FloatOpDart = double Function(double, double, int);

typedef _U32x2Native = Uint32 Function(Uint32, Uint32);
typedef _U32x2Dart = int Function(int, int);
typedef _F64x2Native = Double Function(Double, Double);
typedef _F64x2Dart = double Function(double, double);

/// `called_fn` of A64Test_Invoke1.
int _subU32(int x, int y) => (x - y) & 0xFFFFFFFF;

/// `called_fn` of A64Test_Invoke2/3.
double _subF64(double x, double y) => x - y;

/// Calls the `uint32_t f(uint32_t...)` at [p] with the arguments 1..[n].
int _callGpArgs(Pointer<Void> p, int n) => switch (n) {
      0 => p.cast<NativeFunction<_N0>>().asFunction<_D0>()(),
      1 => p.cast<NativeFunction<_N1>>().asFunction<_D1>()(1),
      2 => p.cast<NativeFunction<_N2>>().asFunction<_D2>()(1, 2),
      3 => p.cast<NativeFunction<_N3>>().asFunction<_D3>()(1, 2, 3),
      4 => p.cast<NativeFunction<_N4>>().asFunction<_D4>()(1, 2, 3, 4),
      5 => p.cast<NativeFunction<_N5>>().asFunction<_D5>()(1, 2, 3, 4, 5),
      6 => p.cast<NativeFunction<_N6>>().asFunction<_D6>()(1, 2, 3, 4, 5, 6),
      7 => p.cast<NativeFunction<_N7>>().asFunction<_D7>()(1, 2, 3, 4, 5, 6, 7),
      8 =>
        p.cast<NativeFunction<_N8>>().asFunction<_D8>()(1, 2, 3, 4, 5, 6, 7, 8),
      9 => p.cast<NativeFunction<_N9>>().asFunction<_D9>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9),
      10 => p.cast<NativeFunction<_N10>>().asFunction<_D10>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10),
      11 => p.cast<NativeFunction<_N11>>().asFunction<_D11>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11),
      12 => p.cast<NativeFunction<_N12>>().asFunction<_D12>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12),
      13 => p.cast<NativeFunction<_N13>>().asFunction<_D13>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13),
      14 => p.cast<NativeFunction<_N14>>().asFunction<_D14>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14),
      15 => p.cast<NativeFunction<_N15>>().asFunction<_D15>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15),
      16 => p.cast<NativeFunction<_N16>>().asFunction<_D16>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16),
      _ => throw ArgumentError(n),
    };

void main() {
  late JitRuntime rt;
  setUp(() => rt = JitRuntime());
  tearDown(() => rt.dispose());

  /// Compiles the upstream case [name] (upstream_compiler_cases.dart), whose
  /// callees are [fns], for the host and adds it to the runtime.
  Pointer<Void> compileCase(String name, [Map<String, int> fns = const {}]) {
    final code = CodeHolder(env: rt.environment);
    // Both validations (as upstream's UniCompiler test suite; upstream's
    // compiler tests do not enable them).
    final cc = A64Compiler(env: code.env, labelManager: code.labelManager)
      ..diagnosticOptions = DiagnosticOptions.kValidateAssembler |
          DiagnosticOptions.kValidateIntermediate;
    compilerCaseNamed(a64CompilerCases, name).compile(cc, CaseFunctionMap(fns));
    cc.finalize();
    cc.serializeToAssembler(A64Assembler(code));
    return rt.add(code).pointer;
  }

  group('A64Test', () {
    for (var argCount = 0; argCount <= 16; argCount++) {
      for (final preserveFp in [true, false]) {
        final name =
            'GpArgs {NumArgs=$argCount PreserveFP=${preserveFp ? 'Y' : 'N'}}';
        test(name, () {
          final fn = compileCase(name);
          expect(_callGpArgs(fn, argCount), argCount * (argCount + 1) ~/ 2);
        });
      }
    }

    test('Simd1', () {
      final fn = compileCase('Simd1');
      using((arena) {
        final dst = arena<Uint32>(4);
        final a = arena<Uint32>(4);
        final b = arena<Uint32>(4);
        for (final (i, (x, y))
            in [(0, 99), (1, 17), (2, 33), (255, 1)].indexed) {
          a[i] = x;
          b[i] = y;
        }
        fn.cast<NativeFunction<_VoidPtr3Native>>().asFunction<_VoidPtr3Dart>()(
            dst, a, b);
        // A byte add, so uint8_t(255 + 1) == 0.
        expect([for (var i = 0; i < 4; i++) dst[i]], [99, 18, 35, 0]);
      });
    });

    for (var regCount = 2; regCount < 64; regCount++) {
      final name = 'GpRegs {NumRegs=$regCount}';
      test(name, () {
        final fn = compileCase(name);
        expect(fn.cast<NativeFunction<_IntNative>>().asFunction<_IntDart>()(),
            (regCount | 1) * ((regCount + 1) ~/ 2));
      });
    }

    test('Adr', () {
      final fn = compileCase('Adr');
      expect(fn.cast<NativeFunction<_IntNative>>().asFunction<_IntDart>()(), 3);
    });

    test('Branch1', () {
      final fn = compileCase('Branch1');
      using((arena) {
        final array = arena<Uint8>(16);
        fn.cast<NativeFunction<_BranchNative>>().asFunction<_BranchDart>()(
            array, 16);
        expect([for (var i = 0; i < 16; i++) array[i]],
            [for (var i = 0; i < 16; i++) i]);
      });
    });

    test('Invoke1', () {
      final fn = compileCase('Invoke1', {
        'called_fn': Pointer.fromFunction<_U32x2Native>(_subU32, 0).address,
      });
      expect(
          fn.cast<NativeFunction<_U32x2Native>>().asFunction<_U32x2Dart>()(
              49, 7),
          42);
    });

    for (final (name, swap) in [('Invoke2', false), ('Invoke3', true)]) {
      test(name, () {
        final fn = compileCase(name, {
          'called_fn': Pointer.fromFunction<_F64x2Native>(_subF64, 0.0).address,
        });
        final f =
            fn.cast<NativeFunction<_F64x2Native>>().asFunction<_F64x2Dart>();
        expect(f(49, 7), swap ? _subF64(7, 49) : _subF64(49, 7));
      });
    }

    for (final name in [
      'JumpTable {Unknown Target}',
      'JumpTable {Annotated}',
    ]) {
      test(name, () {
        final fn = compileCase(name);
        final f = fn
            .cast<NativeFunction<_FloatOpNative>>()
            .asFunction<_FloatOpDart>();
        expect([f(33, 14, 0), f(33, 14, 1), f(10, 6, 2), f(80, 8, 3)],
            [47.0, 19.0, 60.0, 10.0]);
      });
    }
  }, skip: skipUnlessA64Host);
}
