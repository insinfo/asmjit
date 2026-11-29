// Ports of the function call tests of upstream asmjit
// (asmjit-testing/tests/asmjit_test_compiler_x86.cpp, `X86Test_FuncCall*`
// and `X86Test_MiscMultiFunc`): each test compiles the upstream case (the
// port of its `compile()` in test/support/upstream_compiler_x86_cases.dart)
// and checks what upstream `run()` checks.
//
// The C++ functions upstream calls are Dart callbacks here
// (`Pointer.fromFunction`), or libc for memcpy/memcmp, passed to the case as
// its `CaseFunctions`. The variadic callees of FuncCallVarArg1/2 are
// fixed-signature Dart callbacks: on SysV and Win64 a variadic caller passes
// the leading integer/double arguments in the same registers (and stack
// slots) a non-variadic callee reads them from.
import 'dart:ffi';
import 'dart:io';

import 'package:asmjit/asmjit.dart' hide calloc;
import 'package:ffi/ffi.dart';
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/upstream_compiler_cases.dart';

typedef _I3N = Int32 Function(Int32, Int32, Int32);
typedef _I3D = int Function(int, int, int);
typedef _I2N = Int32 Function(Int32, Int32);
typedef _I2D = int Function(int, int);
typedef _I1N = Int32 Function(Int32);
typedef _I1D = int Function(int);
typedef _I0N = Int32 Function();
typedef _I0D = int Function();
typedef _I10N = Int32 Function(
    Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32);
typedef _P10N = Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr,
    IntPtr, IntPtr, IntPtr, IntPtr);
typedef _Ref4N = Int32 Function(
    Pointer<Int32>, Pointer<Int32>, Pointer<Int32>, Pointer<Int32>);
typedef _Ref4D = int Function(
    Pointer<Int32>, Pointer<Int32>, Pointer<Int32>, Pointer<Int32>);
typedef _F2N = Float Function(Float, Float);
typedef _F2D = double Function(double, double);
typedef _D2N = Double Function(Double, Double);
typedef _D2D = double Function(double, double);
typedef _D1N = Double Function(Double);

int _base1Fn(int a, int b, int c) => (a + b) * c;
int _stdFn(int a, int b, int c) => (a + b) * c;
int _fastFn(int a) => a * a;
int _manyArgsFn(
        int a, int b, int c, int d, int e, int f, int g, int h, int i, int j) =>
    ((a * b * c * d * e) + (f * g * h * i * j)).toSigned(32);
int _ptrArgsFn(
        int a, int b, int c, int d, int e, int f, int g, int h, int i, int j) =>
    a + b + c + d + e + f + g + h + i + j;
int _refArgsFn(
    Pointer<Int32> a, Pointer<Int32> b, Pointer<Int32> c, Pointer<Int32> d) {
  a.value += a.value;
  b.value += b.value;
  c.value += c.value;
  d.value += d.value;
  return a.value + b.value + c.value + d.value;
}

double _floatMulFn(double a, double b) => a * b;
double _doubleMulFn(double a, double b) => a * b;
int _addFn(int x, int y) => x + y;
int _mulFn(int x, int y) => x * y;
int _multipleFn(Pointer<Int32> pInt, int index) => pInt[index];
int _varArgIntFn(int n, int a, int b, int c, int d) => a + b + c + d;
double _varArgDoubleFn(int n, double a, double b, double c, double d) =>
    a + b + c + d;
void _dummyFn(int a, int b) {}
double _squareFn(double a) => a * a;
double _misc4Fn() => 3.14;
void _voidFn() {}
int _incFn(int x) => (x + 1) & 0xFFFFFFFF;

void main() {
  late JitRuntime rt;
  setUp(() => rt = JitRuntime());
  tearDown(() => rt.dispose());

  final isWin64 = hostIsX64 && Platform.isWindows;
  final isWindows = hostIsX86 && Platform.isWindows;
  final is32Bit = hostIsX86 && !hostIsX64;

  /// Compiles [body] for the host with the callees [fns] and adds it to the
  /// runtime.
  Pointer<Void> compileWith(
      void Function(X86Compiler cc, CaseFunctions fns) body,
      Map<String, int> fns) {
    final code = CodeHolder(env: rt.environment);
    // Both validations (as upstream's UniCompiler test suite; upstream's
    // compiler tests do not enable them).
    final cc = X86Compiler(env: code.env, labelManager: code.labelManager)
      ..diagnosticOptions = DiagnosticOptions.kValidateAssembler |
          DiagnosticOptions.kValidateIntermediate;
    body(cc, CaseFunctionMap(fns));
    cc.finalize();
    cc.serializeToAssembler(X86Assembler(code));
    return rt.add(code).pointer;
  }

  /// Compiles the upstream case [name] (upstream_compiler_cases.dart), whose
  /// callees are [fns].
  Pointer<Void> compileCase(String name, [Map<String, int> fns = const {}]) =>
      compileWith(
          (cc, fns) =>
              compilerCaseNamed(x86CompilerCases, name).compile(cc, fns),
          fns);

  Pointer<Void> assemble(void Function(X86Assembler a) body) {
    final code = CodeHolder(env: rt.environment);
    body(X86Assembler(code));
    return rt.add(code).pointer;
  }

  test('FuncCallBase1', () {
    final p = compileCase('FuncCallBase1',
        {'called_fn': Pointer.fromFunction<_I3N>(_base1Fn, 0).address});
    expect(p.cast<NativeFunction<_I3N>>().asFunction<_I3D>()(3, 2, 1), 36);
  }, skip: skipUnlessX86Host);

  test('FuncCallBase2', () {
    // `static const char token[32]` (31 characters and the terminating NUL).
    final token = '-+:|abcdefghijklmnopqrstuvwxyz|'.toNativeUtf8();
    addTearDown(() => calloc.free(token));
    final memcpy = libc.lookup<NativeFunction<Void Function()>>('memcpy');
    final memcmp = libc.lookup<NativeFunction<Void Function()>>('memcmp');
    final p = compileCase('FuncCallBase2', {
      'memcpy': memcpy.address,
      'memcmp': memcmp.address,
      'token': token.address,
    });
    // Must be zero, stack addresses must be different.
    expect(p.cast<NativeFunction<_I0N>>().asFunction<_I0D>()(), 0);
  }, skip: skipUnlessX86Host);

  test('FuncCallStd', () {
    // `int __stdcall called_fn(int a, int b, int c)`: a Dart callback is
    // cdecl, which is stdcall in 64-bit mode only; on a 32-bit host the
    // callee is written with the assembler (it pops its arguments).
    final calledFn = is32Bit
        ? assemble((a) => a
          ..emit(X86InstId.kMov, [eax, X86Mem.baseDisp(esp, 4)])
          ..emit(X86InstId.kAdd, [eax, X86Mem.baseDisp(esp, 8)])
          ..emit(X86InstId.kImul, [eax, X86Mem.baseDisp(esp, 12)])
          ..emit(X86InstId.kRet, [Imm(12)]))
        : Pointer.fromFunction<_I3N>(_stdFn, 0);
    final p = compileCase('FuncCallStd', {'called_fn': calledFn.address});
    expect(p.cast<NativeFunction<_I3N>>().asFunction<_I3D>()(1, 42, 3),
        _stdFn(1, 42, 3));
  }, skip: skipUnlessX86Host);

  test('FuncCallFast', () {
    // `int __fastcall called_fn(int a)`: on a 32-bit host the callee is
    // written with the assembler (the argument is in ECX).
    final calledFn = is32Bit
        ? assemble((a) => a
          ..emit(X86InstId.kMov, [eax, ecx])
          ..emit(X86InstId.kImul, [eax, eax])
          ..emit(X86InstId.kRet, []))
        : Pointer.fromFunction<_I1N>(_fastFn, 0);
    final p = compileCase('FuncCallFast', {'called_fn': calledFn.address});
    expect(p.cast<NativeFunction<_I1N>>().asFunction<_I1D>()(9),
        (9 * 9) * (9 * 9));
  }, skip: skipUnlessX86Host);

  // Upstream adds the vectorcall variant only when built by MSVC (Windows
  // hosts here).
  for (final useVectorCall in [false, true]) {
    test('FuncCallSIMD {${useVectorCall ? '__vectorcall' : '__cdecl'}}', () {
      // `__m128i called_fn_cdecl(__m128i a, __m128i b)` (or
      // `called_fn_vectorcall()`): written with the assembler for the host
      // ABI (Win64 passes __m128i by reference, vectorcall in XMM0/XMM1).
      final calledFn = assemble((a) {
        if (isWin64 && !useVectorCall) {
          a
            ..emit(X86InstId.kMovdqu, [xmm0, X86Mem.base(rcx)])
            ..emit(X86InstId.kMovdqu, [xmm1, X86Mem.base(rdx)]);
        }
        a
          ..emit(X86InstId.kPaddb, [xmm0, xmm1])
          ..emit(X86InstId.kRet, []);
      });
      // The `__vectorcall` variant is not in x86CompilerCases (upstream
      // only adds it when built by MSVC).
      final p = compileWith(
          (cc, fns) =>
              compileFuncCallSimd(cc, fns, useVectorCall: useVectorCall),
          // Upstream takes the address of `called_fn_cdecl` in both
          // variants (and replaces it by `called_fn_vectorcall`).
          {
            'called_fn_cdecl': calledFn.address,
            if (useVectorCall) 'called_fn_vectorcall': calledFn.address,
          });
      final data = calloc<Uint8>(48);
      try {
        for (var i = 0; i < 16; i++) {
          data[i] = i;
          data[16 + i] = 15 - i;
        }
        p
            .cast<
                NativeFunction<
                    Void Function(
                        Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>>()
            .asFunction<
                void Function(Pointer<Uint8>, Pointer<Uint8>,
                    Pointer<Uint8>)>()(data + 32, data, data + 16);
        expect(
            [for (var i = 0; i < 16; i++) data[32 + i]], List.filled(16, 15));
      } finally {
        calloc.free(data);
      }
    },
        skip: useVectorCall && !isWindows
            ? 'vectorcall exists only on Windows (MSVC)'
            : skipUnlessX86Host);
  }

  test('FuncCallLight', () {
    final p = compileCase('FuncCallLight');
    final m = calloc<Int16>(40);
    try {
      const a = [0, 1, 2, 3, 4, 5, 6, 7];
      const b = [7, 6, 5, 4, 3, 2, 1, 0];
      const c = [1, 3, 9, 7, 5, 4, 2, 1];
      const d = [2, 0, -6, -4, -2, -1, 1, 2];
      for (var i = 0; i < 8; i++) {
        m[i] = a[i];
        m[8 + i] = b[i];
        m[16 + i] = c[i];
        m[24 + i] = d[i];
      }
      p
          .cast<
              NativeFunction<
                  Void Function(Pointer<Int16>, Pointer<Int16>, Pointer<Int16>,
                      Pointer<Int16>, Pointer<Int16>)>>()
          .asFunction<
              void Function(
                  Pointer<Int16>,
                  Pointer<Int16>,
                  Pointer<Int16>,
                  Pointer<Int16>,
                  Pointer<Int16>)>()(m, m + 8, m + 16, m + 24, m + 32);
      expect([for (var i = 0; i < 8; i++) m[32 + i]], List.filled(8, 7 * 3));
    } finally {
      calloc.free(m);
    }
  }, skip: skipUnlessX86Host);

  test('FuncCallManyArgs', () {
    final p = compileCase('FuncCallManyArgs',
        {'called_fn': Pointer.fromFunction<_I10N>(_manyArgsFn, 0).address});
    expect(
        p.cast<NativeFunction<_I0N>>().asFunction<_I0D>()(),
        _manyArgsFn(
            0x03, 0x12, 0xA0, 0x0B, 0x2F, 0x02, 0x0C, 0x12, 0x18, 0x1E));
  }, skip: skipUnlessX86Host);

  test('FuncCallDuplicateArgs', () {
    final p = compileCase('FuncCallDuplicateArgs',
        {'called_fn': Pointer.fromFunction<_I10N>(_manyArgsFn, 0).address});
    expect(p.cast<NativeFunction<_I0N>>().asFunction<_I0D>()(),
        _manyArgsFn(3, 3, 3, 3, 3, 3, 3, 3, 3, 3));
  }, skip: skipUnlessX86Host);

  test('FuncCallImmArgs', () {
    final p = compileCase('FuncCallImmArgs',
        {'called_fn': Pointer.fromFunction<_I10N>(_manyArgsFn, 0).address});
    expect(
        p.cast<NativeFunction<_I0N>>().asFunction<_I0D>()(),
        _manyArgsFn(
            0x03, 0x12, 0xA0, 0x0B, 0x2F, 0x02, 0x0C, 0x12, 0x18, 0x1E));
  }, skip: skipUnlessX86Host);

  test('FuncCallPtrArgs', () {
    final p = compileCase('FuncCallPtrArgs',
        {'called_fn': Pointer.fromFunction<_P10N>(_ptrArgsFn, 0).address});
    expect(p.cast<NativeFunction<_I0N>>().asFunction<_I0D>()(), 55);
  }, skip: skipUnlessX86Host);

  test('FuncCallRefArgs', () {
    final p = compileCase('FuncCallRefArgs',
        {'called_fn': Pointer.fromFunction<_Ref4N>(_refArgsFn, 0).address});
    final m = calloc<Int32>(4);
    try {
      for (var i = 0; i < 4; i++) {
        m[i] = i + 1;
      }
      final r = p.cast<NativeFunction<_Ref4N>>().asFunction<_Ref4D>()(
          m, m + 1, m + 2, m + 3);
      expect([r, m[0], m[1], m[2], m[3]], [20, 2, 4, 6, 8]);
    } finally {
      calloc.free(m);
    }
  }, skip: skipUnlessX86Host);

  test('FuncCallFloatAsXmmRet', () {
    final p = compileCase('FuncCallFloatAsXmmRet',
        {'called_fn': Pointer.fromFunction<_F2N>(_floatMulFn, 0.0).address});
    expect(p.cast<NativeFunction<_F2N>>().asFunction<_F2D>()(15.5, 2.0), 31.0);
  }, skip: skipUnlessX86Host);

  test('FuncCallDoubleAsXmmRet', () {
    final p = compileCase('FuncCallDoubleAsXmmRet',
        {'called_fn': Pointer.fromFunction<_D2N>(_doubleMulFn, 0.0).address});
    expect(p.cast<NativeFunction<_D2N>>().asFunction<_D2D>()(15.5, 2.0), 31.0);
  }, skip: skipUnlessX86Host);

  test('FuncCallConditional', () {
    final p = compileCase('FuncCallConditional', {
      'called_fn_add': Pointer.fromFunction<_I2N>(_addFn, 0).address,
      'called_fn_mul': Pointer.fromFunction<_I2N>(_mulFn, 0).address,
    });
    final f = p.cast<NativeFunction<_I3N>>().asFunction<_I3D>();
    expect([f(4, 8, 0), f(4, 8, 1)], [_addFn(4, 8), _mulFn(4, 8)]);
  }, skip: skipUnlessX86Host);

  test('FuncCallMultiple', () {
    // `int __fastcall called_fn(int* p_int, int index)`: on a 32-bit host
    // the callee is written with the assembler (the arguments are in ECX
    // and EDX).
    final calledFn = is32Bit
        ? assemble((a) => a
          ..emit(X86InstId.kMov,
              [eax, X86Mem(base: ecx, index: edx, scale: 4, size: 4)])
          ..emit(X86InstId.kRet, []))
        : Pointer.fromFunction<Int32 Function(Pointer<Int32>, Int32)>(
            _multipleFn, 0);
    final p = compileCase('FuncCallMultiple', {'called_fn': calledFn.address});
    final m = calloc<Int32>(4);
    try {
      for (final (i, v) in [127, 87, 23, 17].indexed) {
        m[i] = v;
      }
      expect(
          p
              .cast<NativeFunction<Int32 Function(Pointer<Int32>)>>()
              .asFunction<int Function(Pointer<Int32>)>()(m),
          0);
    } finally {
      calloc.free(m);
    }
  }, skip: skipUnlessX86Host);

  test('FuncCallRecursive', () {
    final p = compileCase('FuncCallRecursive');
    expect(p.cast<NativeFunction<_I1N>>().asFunction<_I1D>()(5),
        1 * 2 * 3 * 4 * 5);
  }, skip: skipUnlessX86Host);

  test('FuncCallVarArg1', () {
    final p = compileCase('FuncCallVarArg1', {
      'called_fn': Pointer.fromFunction<
              Int32 Function(
                  IntPtr, Int32, Int32, Int32, Int32)>(_varArgIntFn, 0)
          .address,
    });
    expect(
        p
            .cast<NativeFunction<Int32 Function(Int32, Int32, Int32, Int32)>>()
            .asFunction<int Function(int, int, int, int)>()(1, 2, 3, 4),
        1 + 2 + 3 + 4);
  }, skip: skipUnlessX86Host);

  test('FuncCallVarArg2', () {
    final p = compileCase('FuncCallVarArg2', {
      'called_fn': Pointer.fromFunction<
              Double Function(
                  IntPtr, Double, Double, Double, Double)>(_varArgDoubleFn, 0.0)
          .address,
    });
    expect(
        p
                .cast<
                    NativeFunction<
                        Double Function(Double, Double, Double, Double)>>()
                .asFunction<double Function(double, double, double, double)>()(
            1, 2, 3, 4),
        1.0 + 2.0 + 3.0 + 4.0);
  }, skip: skipUnlessX86Host);

  test('FuncCallInt64Arg', () {
    final p = compileCase('FuncCallInt64Arg');
    expect(
        p
            .cast<NativeFunction<Uint64 Function(Uint64)>>()
            .asFunction<int Function(int)>()(0xFFFFFFFF),
        0x100000000);
  }, skip: skipUnlessX86Host);

  test('FuncCallMisc1', () {
    final p = compileCase('FuncCallMisc1', {
      'dummy':
          Pointer.fromFunction<Void Function(Int32, Int32)>(_dummyFn).address,
    });
    expect(p.cast<NativeFunction<_I2N>>().asFunction<_I2D>()(44, 199), 243);
  }, skip: skipUnlessX86Host);

  test('FuncCallMisc2', () {
    final p = compileCase('FuncCallMisc2',
        {'op': Pointer.fromFunction<_D1N>(_squareFn, 0.0).address});
    final m = calloc<Double>()..value = 2;
    try {
      expect(
          p
              .cast<NativeFunction<Double Function(Pointer<Double>)>>()
              .asFunction<double Function(Pointer<Double>)>()(m),
          _squareFn(2));
    } finally {
      calloc.free(m);
    }
  }, skip: skipUnlessX86Host);

  test('FuncCallMisc3', () {
    final p = compileCase('FuncCallMisc3',
        {'op': Pointer.fromFunction<_D1N>(_squareFn, 0.0).address});
    final m = calloc<Double>()..value = 2;
    try {
      expect(
          p
              .cast<NativeFunction<Double Function(Pointer<Double>)>>()
              .asFunction<double Function(Pointer<Double>)>()(m),
          -_squareFn(2));
    } finally {
      calloc.free(m);
    }
  }, skip: skipUnlessX86Host);

  test('FuncCallMisc4', () {
    final p = compileCase('FuncCallMisc4', {
      'called_fn':
          Pointer.fromFunction<Double Function()>(_misc4Fn, 0.0).address,
    });
    expect(
        p
            .cast<NativeFunction<Double Function()>>()
            .asFunction<double Function()>()(),
        3.14);
  }, skip: skipUnlessX86Host);

  // The register allocator should clobber the register used by the `call`
  // itself.
  test('FuncCallMisc5', () {
    final p = compileCase('FuncCallMisc5', {
      'called_fn': Pointer.fromFunction<Void Function()>(_voidFn).address,
    });
    // `sizeof(void*) == 4 ? 6 : 14` (8 or 16 registers, minus ESP/EBP).
    expect(
        p.cast<NativeFunction<_I0N>>().asFunction<_I0D>()(), is32Bit ? 6 : 14);
  }, skip: skipUnlessX86Host);

  test('FuncCallMisc6', () {
    final p = compileCase('FuncCallMisc6', {
      'called_fn':
          Pointer.fromFunction<Uint32 Function(Uint32)>(_incFn, 0).address,
    });
    expect(
        p
            .cast<NativeFunction<Uint32 Function(Uint32)>>()
            .asFunction<int Function(int)>()(111),
        111 + 112 + 2 + (1 + 16) * 8);
  }, skip: skipUnlessX86Host);

  // Upstream adds this test only when the host has AVX2 and in 64-bit mode
  // (it calls a CallConvId.x64Windows function).
  test('FuncCallAVXClobber', () {
    final p = compileCase('FuncCallAVXClobber');
    const aData = [1, 2, 3, 4, 5, 6, 7, 8];
    const bData = [6, 3, 5, 9, 1, 8, 7, 2];
    final m = calloc<Uint32>(24);
    try {
      for (var i = 0; i < 8; i++) {
        m[8 + i] = aData[i];
        m[16 + i] = bData[i];
      }
      p
          .cast<
              NativeFunction<
                  Void Function(
                      Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>)>>()
          .asFunction<
              void Function(Pointer<Uint32>, Pointer<Uint32>,
                  Pointer<Uint32>)>()(m, m + 8, m + 16);
      expect([for (var i = 0; i < 8; i++) m[i]],
          [for (var i = 0; i < 8; i++) aData[i] * 8 + bData[i] + 1]);
    } finally {
      calloc.free(m);
    }
  },
      skip: !hostIsX64
          ? 'requires an x86-64 host (as upstream)'
          : hostX86Features.hasAvx2
              ? false
              : 'requires AVX2 (as upstream)');

  test('MiscMultiFunc', () {
    final p = compileCase('MiscMultiFunc');
    expect(p.cast<NativeFunction<_I2N>>().asFunction<_I2D>()(56, 22), 56 + 22);
  }, skip: skipUnlessX86Host);
}
