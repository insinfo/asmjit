// Ports of the x86 compiler tests of upstream asmjit
// (asmjit-testing/tests/asmjit_test_compiler_x86.cpp, `X86Test_*`): each
// test compiles the upstream case (the port of its `compile()` in
// test/support/upstream_compiler_x86_cases.dart) and checks what upstream
// `run()` checks.
import 'dart:ffi';
import 'dart:io';

import 'package:asmjit/asmjit.dart' hide calloc;
import 'package:ffi/ffi.dart';
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/upstream_compiler_cases.dart';

typedef _VoidNative = Void Function();
typedef _VoidDart = void Function();
typedef _IntNative = Int32 Function();
typedef _IntDart = int Function();
typedef _Int2Native = Int32 Function(Int32, Int32);
typedef _Int2Dart = int Function(int, int);
typedef _Int3Native = Int32 Function(Int32, Int32, Int32);
typedef _Int3Dart = int Function(int, int, int);
typedef _PtrNative = Void Function(Pointer<Int32>);
typedef _PtrDart = void Function(Pointer<Int32>);
typedef _Ptr2Native = Void Function(Pointer<Int32>, Pointer<Int32>);
typedef _Ptr2Dart = void Function(Pointer<Int32>, Pointer<Int32>);
typedef _N1 = Void Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>);
typedef _D1 = void Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>);
typedef _N2 = Void Function(
    Float, Float, Float, Float, Float, Float, Float, Pointer<Float>);
typedef _D2 = void Function(
    double, double, double, double, double, double, double, Pointer<Float>);
typedef _N3 = Void Function(
    Double, Double, Double, Double, Double, Double, Double, Pointer<Double>);
typedef _D3 = void Function(
    double, double, double, double, double, double, double, Pointer<Double>);
typedef _N4 = Void Function(Pointer<Int32>, Pointer<Int32>, Int32, Int32);
typedef _D4 = void Function(Pointer<Int32>, Pointer<Int32>, int, int);
typedef _N5 = Void Function(Int32, Int32, Pointer<Int8>);
typedef _D5 = void Function(int, int, Pointer<Int8>);
typedef _N6 = Void Function(Pointer<Int32>, Int32, Int32, Int32);
typedef _D6 = void Function(Pointer<Int32>, int, int, int);
typedef _N7 = Void Function(Pointer<Utf8>, Pointer<Utf8>, IntPtr);
typedef _D7 = void Function(Pointer<Utf8>, Pointer<Utf8>, int);
typedef _N8 = Void Function(Pointer<Uint32>, Pointer<Uint32>, IntPtr);
typedef _D8 = void Function(Pointer<Uint32>, Pointer<Uint32>, int);
typedef _N9 = Uint32 Function(Uint8, Uint8, Uint32);
typedef _D9 = int Function(int, int, int);

/// Calls the AlignBase function [p] with the arguments 1..[n].
int _callAlignBase(Pointer<Void> p, int n) {
  switch (n) {
    case 0:
      return p
          .cast<NativeFunction<Uint32 Function()>>()
          .asFunction<int Function()>()();
    case 1:
      return p
          .cast<NativeFunction<Uint32 Function(Uint32)>>()
          .asFunction<int Function(int)>()(1);
    case 2:
      return p
          .cast<NativeFunction<Uint32 Function(Uint32, Uint32)>>()
          .asFunction<int Function(int, int)>()(1, 2);
    case 3:
      return p
          .cast<NativeFunction<Uint32 Function(Uint32, Uint32, Uint32)>>()
          .asFunction<int Function(int, int, int)>()(1, 2, 3);
    case 4:
      return p
          .cast<
              NativeFunction<Uint32 Function(Uint32, Uint32, Uint32, Uint32)>>()
          .asFunction<int Function(int, int, int, int)>()(1, 2, 3, 4);
    case 5:
      return p
          .cast<
              NativeFunction<
                  Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32)>>()
          .asFunction<int Function(int, int, int, int, int)>()(1, 2, 3, 4, 5);
    case 6:
      return p
              .cast<
                  NativeFunction<
                      Uint32 Function(
                          Uint32, Uint32, Uint32, Uint32, Uint32, Uint32)>>()
              .asFunction<int Function(int, int, int, int, int, int)>()(
          1, 2, 3, 4, 5, 6);
    case 7:
      return p
              .cast<
                  NativeFunction<
                      Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32,
                          Uint32, Uint32)>>()
              .asFunction<int Function(int, int, int, int, int, int, int)>()(
          1, 2, 3, 4, 5, 6, 7);
    case 8:
      return p
              .cast<
                  NativeFunction<
                      Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32,
                          Uint32, Uint32, Uint32)>>()
              .asFunction<
                  int Function(int, int, int, int, int, int, int, int)>()(
          1, 2, 3, 4, 5, 6, 7, 8);
    case 9:
      return p
              .cast<
                  NativeFunction<
                      Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32,
                          Uint32, Uint32, Uint32, Uint32)>>()
              .asFunction<
                  int Function(int, int, int, int, int, int, int, int, int)>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9);
    case 10:
      return p
          .cast<
              NativeFunction<
                  Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32,
                      Uint32, Uint32, Uint32, Uint32, Uint32)>>()
          .asFunction<
              int Function(int, int, int, int, int, int, int, int, int,
                  int)>()(1, 2, 3, 4, 5, 6, 7, 8, 9, 10);
    case 11:
      return p
          .cast<
              NativeFunction<
                  Uint32 Function(Uint32, Uint32, Uint32, Uint32, Uint32,
                      Uint32, Uint32, Uint32, Uint32, Uint32, Uint32)>>()
          .asFunction<
              int Function(int, int, int, int, int, int, int, int, int, int,
                  int)>()(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11);
    case 12:
      return p
          .cast<
              NativeFunction<
                  Uint32 Function(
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
                      Uint32)>>()
          .asFunction<
              int Function(int, int, int, int, int, int, int, int, int, int,
                  int, int)>()(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12);
    case 13:
      return p
          .cast<
              NativeFunction<
                  Uint32 Function(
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
                      Uint32)>>()
          .asFunction<
              int Function(int, int, int, int, int, int, int, int, int, int,
                  int, int, int)>()(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13);
    case 14:
      return p
          .cast<
              NativeFunction<
                  Uint32 Function(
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
                      Uint32)>>()
          .asFunction<
              int Function(
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int)>()(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14);
    case 15:
      return p
          .cast<
              NativeFunction<
                  Uint32 Function(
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
                      Uint32)>>()
          .asFunction<
              int Function(
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int,
                  int)>()(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
    case 16:
      return p
              .cast<
                  NativeFunction<
                      Uint32 Function(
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
                          Uint32)>>()
              .asFunction<
                  int Function(int, int, int, int, int, int, int, int, int, int,
                      int, int, int, int, int, int)>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16);
  }
  throw ArgumentError.value(n);
}

/// `X86Test_AlphaBlend::blend_src_over()`.
int _blendSrcOver(int d, int s) {
  final saInv = (~s & 0xFFFFFFFF) >> 24;

  var d20 = d & 0x00FF00FF;
  var d31 = (d >> 8) & 0x00FF00FF;

  d20 = (d20 * saInv) & 0xFFFFFFFF;
  d31 = (d31 * saInv) & 0xFFFFFFFF;

  d20 = (((d20 + ((d20 >> 8) & 0x00FF00FF) + 0x00800080) & 0xFF00FF00) >> 8);
  d31 = ((d31 + ((d31 >> 8) & 0x00FF00FF) + 0x00800080) & 0xFF00FF00);

  return (d20 + d31 + s) & 0xFFFFFFFF;
}

final bool _hasAvx512f = hostIsX86 && CpuInfo.host().features.x86.hasAvx512F;

void main() {
  late JitRuntime rt;
  setUp(() => rt = JitRuntime());
  tearDown(() => rt.dispose());

  /// Compiles the upstream case [name] (upstream_compiler_cases.dart) for
  /// the host and adds it to the runtime.
  Pointer<Void> compileCase(String name) {
    final code = CodeHolder(env: rt.environment);
    // Both validations (as upstream's UniCompiler test suite; upstream's
    // compiler tests do not enable them).
    final cc = X86Compiler(env: code.env, labelManager: code.labelManager)
      ..diagnosticOptions = DiagnosticOptions.kValidateAssembler |
          DiagnosticOptions.kValidateIntermediate;
    compilerCaseNamed(x86CompilerCases, name)
        .compile(cc, const CaseFunctionMap({}));
    cc.finalize();
    cc.serializeToAssembler(X86Assembler(code));
    return rt.add(code).pointer;
  }

  group('Base', () {
    test('NoCode', () {
      final p = compileCase('NoCode');
      p.cast<NativeFunction<_VoidNative>>().asFunction<_VoidDart>()();
    }, skip: skipUnlessX86Host);

    test('NoAlign', () {
      final p = compileCase('NoAlign');
      p.cast<NativeFunction<_VoidNative>>().asFunction<_VoidDart>()();
    }, skip: skipUnlessX86Host);

    test('IndirectBranchProtection', () {
      final p = compileCase('IndirectBranchProtection');
      p.cast<NativeFunction<_VoidNative>>().asFunction<_VoidDart>()();
    }, skip: skipUnlessX86Host);
  });

  group('AlignBase', () {
    for (var argCount = 0; argCount <= 16; argCount++) {
      for (final alignment in [16, 32]) {
        for (final preserveFp in [true, false]) {
          final name = 'AlignBase {NumArgs=$argCount Alignment=$alignment '
              'PreserveFP=${preserveFp ? 'Y' : 'N'}}';
          test(name, () {
            final p = compileCase(name);
            final result = _callAlignBase(p, argCount);
            final expected = argCount * (argCount + 1) ~/ 2;
            expect([result >> 28, result & 0x0FFFFFFF],
                [expected >> 28, expected & 0x0FFFFFFF]);
          }, skip: skipUnlessX86Host);
        }
      }
    }
  });

  group('Jump', () {
    test('JumpMerge', () {
      final p = compileCase('JumpMerge');
      final f = p
          .cast<NativeFunction<Void Function(Pointer<Int32>, Int32)>>()
          .asFunction<void Function(Pointer<Int32>, int)>();
      final arr = calloc<Int32>(5);
      try {
        for (var i = 0; i < 5; i++) {
          arr[i] = -1;
        }
        for (var i = 0; i < 5; i++) {
          f(arr + i, i);
        }
        expect([for (var i = 0; i < 5; i++) arr[i]], [0, 0, 0, 3, 4]);
      } finally {
        calloc.free(arr);
      }
    }, skip: skipUnlessX86Host);

    test('JumpCross', () {
      final p = compileCase('JumpCross');
      p.cast<NativeFunction<_VoidNative>>().asFunction<_VoidDart>()();
    }, skip: skipUnlessX86Host);

    test('JumpMany', () {
      final p = compileCase('JumpMany');
      expect(p.cast<NativeFunction<_IntNative>>().asFunction<_IntDart>()(), 0);
    }, skip: skipUnlessX86Host);

    test('JumpUnreachable1', () {
      final p = compileCase('JumpUnreachable1');
      p.cast<NativeFunction<_VoidNative>>().asFunction<_VoidDart>()();
    }, skip: skipUnlessX86Host);

    test('JumpUnreachable2', () {
      final p = compileCase('JumpUnreachable2');
      p.cast<NativeFunction<_VoidNative>>().asFunction<_VoidDart>()();
    }, skip: skipUnlessX86Host);

    for (final name in [
      'JumpTable {Unknown Reg/Mem}',
      'JumpTable {Annotated}',
    ]) {
      test(name, () {
        final p = compileCase(name);
        final f = p
            .cast<NativeFunction<Float Function(Float, Float, Uint32)>>()
            .asFunction<double Function(double, double, int)>();
        // kOperatorAdd, kOperatorSub, kOperatorMul, kOperatorDiv.
        expect([f(33, 14, 0), f(33, 14, 1), f(10, 6, 2), f(80, 8, 3)],
            [47.0, 19.0, 60.0, 10.0]);
      }, skip: skipUnlessX86Host);
    }

    test('JumpTable {Jumping to Begin}', () {
      final p = compileCase('JumpTable {Jumping to Begin}');
      final f = p
          .cast<NativeFunction<Int32 Function(Int32)>>()
          .asFunction<int Function(int)>();
      expect([f(0), f(1)], [0, 1]);
    }, skip: skipUnlessX86Host);

    test('JumpTable {Jumping to a single label}', () {
      final p = compileCase('JumpTable {Jumping to a single label}');
      expect(
          p.cast<NativeFunction<_IntNative>>().asFunction<_IntDart>()(), 1234);
    }, skip: skipUnlessX86Host);

    test('JumpTable {Jumping to a single label and multiple labels}', () {
      final p = compileCase(
          'JumpTable {Jumping to a single label and multiple labels}');
      final f = p
          .cast<NativeFunction<Int32 Function(Int32)>>()
          .asFunction<int Function(int)>();
      expect([f(0), f(1)], [1234, 4321]);
    }, skip: skipUnlessX86Host);
  });

  group('Alloc', () {
    test('AllocBase', () {
      final p = compileCase('AllocBase');
      expect(p.cast<NativeFunction<_IntNative>>().asFunction<_IntDart>()(),
          1 + 2 + 3 + 4);
    }, skip: skipUnlessX86Host);

    test('AllocMany1', () {
      final p = compileCase('AllocMany1');
      final buf = calloc<Int32>(2);
      try {
        p.cast<NativeFunction<_Ptr2Native>>().asFunction<_Ptr2Dart>()(
            buf, buf + 1);
        expect([buf[0], buf[1]], [36, -36]);
      } finally {
        calloc.free(buf);
      }
    }, skip: skipUnlessX86Host);

    test('AllocMany2', () {
      final p = compileCase('AllocMany2');
      final buf = calloc<Int32>(32);
      try {
        p.cast<NativeFunction<_PtrNative>>().asFunction<_PtrDart>()(buf);
        expect([for (var i = 0; i < 32; i++) buf[i]],
            [for (var i = 0; i < 32; i++) i * 32]);
      } finally {
        calloc.free(buf);
      }
    }, skip: skipUnlessX86Host);

    test('AllocInt8', () {
      final p = compileCase('AllocInt8');
      final f = p
          .cast<NativeFunction<Int32 Function(Int8)>>()
          .asFunction<int Function(int)>();
      expect(f(-13), -13);
    }, skip: skipUnlessX86Host);

    test('AllocUnhandledArg', () {
      final p = compileCase('AllocUnhandledArg');
      expect(
          p.cast<NativeFunction<_Int3Native>>().asFunction<_Int3Dart>()(
              42, 155, 199),
          199);
    }, skip: skipUnlessX86Host);

    test('AllocArgsIntPtr', () {
      final p = compileCase('AllocArgsIntPtr');
      final buf = calloc<Uint8>(9);
      try {
        p.cast<NativeFunction<_N1>>().asFunction<_D1>()(
            buf, buf, buf, buf, buf, buf, buf, buf);
        expect(
            [for (var i = 0; i < 9; i++) buf[i]], [0, 1, 2, 3, 4, 5, 6, 7, 8]);
      } finally {
        calloc.free(buf);
      }
    }, skip: skipUnlessX86Host);

    test('AllocArgsFloat', () {
      final p = compileCase('AllocArgsFloat');
      final out = calloc<Float>();
      try {
        p.cast<NativeFunction<_N2>>().asFunction<_D2>()(
            1, 2, 3, 4, 5, 6, 7, out);
        expect(out.value, 1.0 + 2.0 + 3.0 + 4.0 + 5.0 + 6.0 + 7.0);
      } finally {
        calloc.free(out);
      }
    }, skip: skipUnlessX86Host);

    test('AllocArgsDouble', () {
      final p = compileCase('AllocArgsDouble');
      final out = calloc<Double>();
      try {
        p.cast<NativeFunction<_N3>>().asFunction<_D3>()(
            1, 2, 3, 4, 5, 6, 7, out);
        expect(out.value, 1.0 + 2.0 + 3.0 + 4.0 + 5.0 + 6.0 + 7.0);
      } finally {
        calloc.free(out);
      }
    }, skip: skipUnlessX86Host);

    test('AllocArgsVec', () {
      final p = compileCase('AllocArgsVec');
      // `__m128i (*)(__m128i, __m128i)` cannot be called through dart:ffi
      // (no vector types), so a caller written with the assembler (SysV, or
      // cdecl with the pointers on the stack on a 32-bit host) loads the
      // vectors from memory, calls it and stores the result.
      final code = CodeHolder(env: rt.environment);
      final a = X86Assembler(code);
      if (rt.environment.is32Bit) {
        a
          ..emit(X86InstId.kMov, [eax, X86Mem.baseDisp(esp, 4)])
          ..emit(X86InstId.kMovdqu, [xmm0, X86Mem.base(eax)])
          ..emit(X86InstId.kMov, [eax, X86Mem.baseDisp(esp, 8)])
          ..emit(X86InstId.kMovdqu, [xmm1, X86Mem.base(eax)])
          ..emit(X86InstId.kMov, [eax, Imm(p.address)])
          ..emit(X86InstId.kCall, [eax])
          ..emit(X86InstId.kMov, [eax, X86Mem.baseDisp(esp, 12)])
          ..emit(X86InstId.kMovdqu, [X86Mem.base(eax), xmm0])
          ..emit(X86InstId.kRet, []);
      } else {
        a
          ..emit(X86InstId.kPush, [rbx])
          ..emit(X86InstId.kMov, [rbx, rdx])
          ..emit(X86InstId.kMovdqu, [xmm0, X86Mem.base(rdi)])
          ..emit(X86InstId.kMovdqu, [xmm1, X86Mem.base(rsi)])
          ..emit(X86InstId.kMov, [rax, Imm(p.address)])
          ..emit(X86InstId.kCall, [rax])
          ..emit(X86InstId.kMovdqu, [X86Mem.base(rbx), xmm0])
          ..emit(X86InstId.kPop, [rbx])
          ..emit(X86InstId.kRet, []);
      }
      final caller = rt.add(code).pointer;
      final data = calloc<Uint8>(48);
      try {
        for (var i = 0; i < 16; i++) {
          data[i] = i;
          data[16 + i] = 15 - i;
        }
        caller
            .cast<
                NativeFunction<
                    Void Function(
                        Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>>()
            .asFunction<
                void Function(Pointer<Uint8>, Pointer<Uint8>,
                    Pointer<Uint8>)>()(data, data + 16, data + 32);
        expect(
            [for (var i = 0; i < 16; i++) data[32 + i]], List.filled(16, 15));
      } finally {
        calloc.free(data);
      }
      // Not supported on Windows (upstream does not add it there).
    },
        skip: hostIsX86 && Platform.isWindows
            ? 'not supported on Windows (upstream does not add it there)'
            : skipUnlessX86Host);

    test('AllocRetFloat1', () {
      final p = compileCase('AllocRetFloat1');
      final f = p
          .cast<NativeFunction<Float Function(Float)>>()
          .asFunction<double Function(double)>();
      expect(f(42), 42.0);
    }, skip: skipUnlessX86Host);

    test('AllocRetFloat2', () {
      final p = compileCase('AllocRetFloat2');
      final f = p
          .cast<NativeFunction<Float Function(Float, Float)>>()
          .asFunction<double Function(double, double)>();
      expect(f(1, 2), 1.0 + 2.0);
    }, skip: skipUnlessX86Host);

    test('AllocRetDouble1', () {
      final p = compileCase('AllocRetDouble1');
      final f = p
          .cast<NativeFunction<Double Function(Double)>>()
          .asFunction<double Function(double)>();
      expect(f(42), 42.0);
    }, skip: skipUnlessX86Host);

    test('AllocRetDouble2', () {
      final p = compileCase('AllocRetDouble2');
      final f = p
          .cast<NativeFunction<Double Function(Double, Double)>>()
          .asFunction<double Function(double, double)>();
      expect(f(1, 2), 1.0 + 2.0);
    }, skip: skipUnlessX86Host);

    test('AllocStack', () {
      final p = compileCase('AllocStack');
      expect(
          p.cast<NativeFunction<_IntNative>>().asFunction<_IntDart>()(), 32640);
    }, skip: skipUnlessX86Host);
  });

  group('Instructions', () {
    test('Imul1', () {
      final p = compileCase('Imul1');
      final buf = calloc<Int32>(2);
      try {
        p.cast<NativeFunction<_N4>>().asFunction<_D4>()(buf, buf + 1, 4, 4);
        expect([buf[0], buf[1]], [0, 16]);
      } finally {
        calloc.free(buf);
      }
    }, skip: skipUnlessX86Host);

    test('Imul2', () {
      final p = compileCase('Imul2');
      final dst = calloc<Int32>(2);
      final src = calloc<Int32>(2);
      try {
        src[0] = 4;
        src[1] = 9;
        p.cast<NativeFunction<_Ptr2Native>>().asFunction<_Ptr2Dart>()(dst, src);
        expect([dst[0], dst[1]], [0, (4 * 9) * 4]);
      } finally {
        calloc.free(dst);
        calloc.free(src);
      }
    }, skip: skipUnlessX86Host);

    test('Idiv1', () {
      final p = compileCase('Idiv1');
      expect(
          p.cast<NativeFunction<_Int2Native>>().asFunction<_Int2Dart>()(
              2999, 245),
          2999 ~/ 245);
    }, skip: skipUnlessX86Host);

    test('Setz', () {
      final p = compileCase('Setz');
      final f = p.cast<NativeFunction<_N5>>().asFunction<_D5>();
      final buf = calloc<Int8>(4);
      try {
        f(0, 0, buf + 0); // We are expecting 1 (0 == 0).
        f(0, 1, buf + 1); // We are expecting 0 (0 != 1).
        f(1, 0, buf + 2); // We are expecting 0 (1 != 0).
        f(1, 1, buf + 3); // We are expecting 1 (1 == 1).
        expect([for (var i = 0; i < 4; i++) buf[i]], [1, 0, 0, 1]);
      } finally {
        calloc.free(buf);
      }
    }, skip: skipUnlessX86Host);

    test('ShlRor', () {
      final p = compileCase('ShlRor');
      final out = calloc<Int32>();
      try {
        p.cast<NativeFunction<_N6>>().asFunction<_D6>()(out, 0xFF, 16, 8);
        expect(out.value, 0x0000FF00);
      } finally {
        calloc.free(out);
      }
    }, skip: skipUnlessX86Host);

    test('GpbLo1', () {
      const kCount = 32;
      final p = compileCase('GpbLo1');
      final buf = List.filled(kCount, 1);
      for (var i = 2; i < kCount; i++) {
        buf[i] += buf[i - 1];
        buf[i] = buf[i] & 0xFF;
        buf[i - 2] = buf[i - 1] & 0xFF;
        buf[i - 1] = buf[i - 2] & 0xFF;
      }
      final expectRet = buf.reduce((a, b) => a + b);
      final mem = calloc<Uint32>(kCount);
      try {
        for (var i = 0; i < kCount; i++) {
          mem[i] = 1;
        }
        final f = p
            .cast<NativeFunction<Uint32 Function(Pointer<Uint32>)>>()
            .asFunction<int Function(Pointer<Uint32>)>();
        expect(f(mem), expectRet);
      } finally {
        calloc.free(mem);
      }
    }, skip: skipUnlessX86Host);

    test('GpbLo2', () {
      final p = compileCase('GpbLo2');
      final f = p
          .cast<NativeFunction<Uint32 Function(Uint32)>>()
          .asFunction<int Function(int)>();
      expect(f(0x12345678), 0x123456FF);
    }, skip: skipUnlessX86Host);

    test('RepMovsb', () {
      final p = compileCase('RepMovsb');
      final dst = calloc<Uint8>(20).cast<Utf8>();
      final src = 'Hello AsmJit!'.toNativeUtf8();
      try {
        p.cast<NativeFunction<_N7>>().asFunction<_D7>()(
            dst, src, src.length + 1);
        expect(dst.toDartString(), 'Hello AsmJit!');
      } finally {
        calloc.free(dst);
        calloc.free(src);
      }
    }, skip: skipUnlessX86Host);

    test('IfElse1', () {
      final p = compileCase('IfElse1');
      final f = p.cast<NativeFunction<_Int2Native>>().asFunction<_Int2Dart>();
      expect([f(0, 1), f(1, 0)], [1, 2]);
    }, skip: skipUnlessX86Host);

    test('IfElse2', () {
      final p = compileCase('IfElse2');
      final f = p.cast<NativeFunction<_Int2Native>>().asFunction<_Int2Dart>();
      expect([f(0, 1), f(1, 0)], [1, 2]);
    }, skip: skipUnlessX86Host);

    test('IfElse3', () {
      final p = compileCase('IfElse3');
      final f = p.cast<NativeFunction<_Int2Native>>().asFunction<_Int2Dart>();
      expect([f(0, 1), f(1, 0)], [1, 2]);
    }, skip: skipUnlessX86Host);

    test('IfElse4', () {
      final p = compileCase('IfElse4');
      final f = p.cast<NativeFunction<_Int2Native>>().asFunction<_Int2Dart>();
      expect([f(0, 1), f(1, 0)], [1, 2]);
    }, skip: skipUnlessX86Host);

    test('Memcpy', () {
      const kCount = 32;
      final p = compileCase('Memcpy');
      final dst = calloc<Uint32>(kCount);
      final src = calloc<Uint32>(kCount);
      try {
        for (var i = 0; i < kCount; i++) {
          src[i] = i;
        }
        p.cast<NativeFunction<_N8>>().asFunction<_D8>()(dst, src, kCount);
        expect([for (var i = 0; i < kCount; i++) dst[i]],
            [for (var i = 0; i < kCount; i++) i]);
      } finally {
        calloc.free(dst);
        calloc.free(src);
      }
    }, skip: skipUnlessX86Host);

    test('AlphaBlend', () {
      const kCount = 17;
      final p = compileCase('AlphaBlend');
      const dstConstData = [
        0x00000000,
        0x10101010,
        0x20100804,
        0x30200003,
        0x40204040,
        0x5000004D,
        0x60302E2C,
        0x706F6E6D,
        0x807F4F2F,
        0x90349001,
        0xA0010203,
        0xB03204AB,
        0xC023AFBD,
        0xD0D0D0C0,
        0xE0AABBCC,
        0xFFFFFFFF,
        0xF8F4F2F1
      ];
      const srcConstData = [
        0xE0E0E0E0,
        0xA0008080,
        0x341F1E1A,
        0xFEFEFEFE,
        0x80302010,
        0x49490A0B,
        0x998F7798,
        0x00000000,
        0x01010101,
        0xA0264733,
        0xBAB0B1B9,
        0xFF000000,
        0xDAB0A0C1,
        0xE0BACFDA,
        0x99887766,
        0xFFFFFF80,
        0xEE0A5FEC
      ];
      // Has to be aligned.
      final storage = calloc<Uint32>(2 * (kCount + 3) + 4);
      try {
        final base = (storage.address + 15) & ~15;
        final dstBuffer = Pointer<Uint32>.fromAddress(base);
        final srcBuffer = dstBuffer + (kCount + 3);
        for (var i = 0; i < kCount; i++) {
          dstBuffer[i] = dstConstData[i];
          srcBuffer[i] = srcConstData[i];
        }
        final expBuffer = [
          for (var i = 0; i < kCount; i++)
            _blendSrcOver(dstConstData[i], srcConstData[i])
        ];
        p
            .cast<
                NativeFunction<
                    Void Function(Pointer<Uint32>, Pointer<Uint32>, IntPtr)>>()
            .asFunction<
                void Function(Pointer<Uint32>, Pointer<Uint32>,
                    int)>()(dstBuffer, srcBuffer, kCount);
        expect([for (var i = 0; i < kCount; i++) dstBuffer[i]], expBuffer);
      } finally {
        calloc.free(storage);
      }
    }, skip: skipUnlessX86Host);

    // Upstream adds the AVX-512 tests only when the host has AVX512_F.
    test('AVX512_KK', () {
      final p = compileCase('AVX512_KK');
      const srcA = [0, 1, 0, 1, 1, 1, 0, 1, 0, 1, 1, 1, 1, 1, 1, 1];
      const srcB = [0, 0, 1, 1, 0, 0, 0, 0, 0, 1, 0, 1, 0, 1, 0, 1];
      final m = calloc<Uint32>(32);
      try {
        for (var i = 0; i < 16; i++) {
          m[i] = srcA[i];
          m[16 + i] = srcB[i];
        }
        final ret = p
                .cast<
                    NativeFunction<
                        Uint32 Function(
                            Pointer<Uint32>, Pointer<Uint32>, Uint32)>>()
                .asFunction<
                    int Function(Pointer<Uint32>, Pointer<Uint32>, int)>()(
            m, m + 16, 0xF0F0);
        expect(ret, 0xA040);
      } finally {
        calloc.free(m);
      }
    },
        skip: !hostIsX86
            ? skipUnlessX86Host
            : _hasAvx512f
                ? false
                : 'requires AVX512_F (as upstream)');

    test('AVX512_TernLog', () {
      final p = compileCase('AVX512_TernLog');
      final out = calloc<Uint32>(16);
      try {
        p
            .cast<NativeFunction<Void Function(Pointer<Uint32>)>>()
            .asFunction<void Function(Pointer<Uint32>)>()(out);
        expect(
            [for (var i = 0; i < 16; i++) out[i]], List.filled(16, 0xFFFFFFFF));
      } finally {
        calloc.free(out);
      }
    },
        skip: !hostIsX86
            ? skipUnlessX86Host
            : _hasAvx512f
                ? false
                : 'requires AVX512_F (as upstream)');

    test('ExtraBlock', () {
      final p = compileCase('ExtraBlock');
      final f = p.cast<NativeFunction<_Int3Native>>().asFunction<_Int3Dart>();
      expect([f(0, 4, 5), f(1, 4, 5)], [4 + 5, 4 - 5]);
    }, skip: skipUnlessX86Host);
  });

  group('FuncArgs', () {
    test('FuncArgInt8', () {
      final p = compileCase('FuncArgInt8');
      final arg = p.address & 0xFFFFFFFF;
      expect(
          p.cast<NativeFunction<_N9>>().asFunction<_D9>()(
              arg & 0xFF, arg & 0xFF, arg),
          (arg & 0xFF) * 2);
    }, skip: skipUnlessX86Host);
  });

  group('Misc', () {
    for (final name in ['MiscLocalConstPool', 'MiscGlobalConstPool']) {
      test(name, () {
        final p = compileCase(name);
        expect(
            p.cast<NativeFunction<_IntNative>>().asFunction<_IntDart>()(), 233);
      }, skip: skipUnlessX86Host);
    }

    // Upstream runs it with setjmp()/longjmp(): `handler()` longjmps back
    // to the caller of the generated function, which dart:ffi cannot do (a
    // Dart callback cannot unwind native frames). The function is compiled
    // and the unfollowed jump checked to be emitted without successors.
    test('MiscUnfollow (compile only)', () {
      final code = CodeHolder(env: x64TestEnv());
      final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
      compilerCaseNamed(x86CompilerCases, 'MiscUnfollow')
          .compile(cc, const CaseFunctionMap({}));
      // The `cc.unfollow().jmp(b)` of the case.
      final jmp = cc.nodes.instructions
          .whereType<JumpNode>()
          .singleWhere((n) => n.operands.first is BaseReg);

      expect(jmp.options & kInstOptionUnfollow, isNot(0));
      cc.finalize();
      cc.serializeToAssembler(X86Assembler(code));
      // `jmp b` was rewritten to a physical register.
      expect((jmp.operands[0] as BaseReg).isPhysical, isTrue);
    });

    test('VecToScalar', () {
      final p = compileCase('VecToScalar');
      final f = p
          .cast<NativeFunction<Uint32 Function(Uint32)>>()
          .asFunction<int Function(int)>();
      expect(f(1), 2080); // 1 + 2 + 3 + ... + 64
    }, skip: skipUnlessX86Host);

    test('MiscMultiRet', () {
      final p = compileCase('MiscMultiRet');
      final f = p.cast<NativeFunction<_Int3Native>>().asFunction<_Int3Dart>();
      const a = 44;
      const b = 3;
      expect([f(0, a, b), f(1, a, b), f(2, a, b), f(3, a, b)],
          [a + b, a - b, a * b, a ~/ b]);
    }, skip: skipUnlessX86Host);
  });
}
