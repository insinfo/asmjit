// RISC-V 64 compiler test cases: functions compiled with RVCompiler and the
// register allocator (RVRAPass), and the checks of their execution.
//
// No upstream counterpart (upstream asmjit has no RISC-V backend). The
// cases port upstream's AArch64 compiler tests
// (asmjit-testing/tests/asmjit_test_compiler_a64.cpp: GpArgs, GpRegs,
// Branch1, Invoke1-3, JumpTable) and the architecture-neutral x86 ones
// (asmjit_test_compiler_x86.cpp: Jump*, Alloc*, IfElse, Memcpy, FuncCall*,
// MiscMultiRet...) to RISC-V, and add what is specific to RISC-V: the
// LP64D convention (stack arguments, floats by the integer convention,
// variadic calls, the widening of 32-bit integers), immediates and offsets
// that do not fit 12 bits, large frames, dynamic stack alignment,
// compressed instructions and atomics.
//
// A case is executed natively on RISC-V 64 hosts (the linux-riscv64 CI job)
// and in the simulator of test/support/rv64_sim.dart elsewhere
// (test/asmjit/rv64_compiler_test.dart).
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;
import 'package:test/test.dart';

/// The callees of the cases: [address] of the function [name] (in the
/// process, or a host function of the simulator).
abstract class RVCallees {
  int address(String name);
}

/// A compiled function of a case: calls with the signatures the cases use,
/// and memory the function can access.
abstract class RVExec {
  /// `int64_t f(int64_t...)` (up to 16 arguments).
  int i(List<int> args);

  /// `double f(double...)` (up to 12 arguments).
  double d(List<double> args);

  /// `float f(float...)` (up to 12 arguments).
  double f(List<double> args);

  /// `float f(float, float, uint32_t)`.
  double ffi(double a, double b, int c);

  /// `double f(int64_t, double, int64_t, double)`.
  double dIdId(int a, double b, int c, double d);

  /// Allocates [size] zeroed bytes and returns their address.
  int alloc(int size);

  int read8(int address);
  int read32(int address);
  int read64(int address);
  double readF64(int address);
  void write8(int address, int value);
  void write32(int address, int value);
  void write64(int address, int value);

  /// The NUL terminated string at [address].
  String readString(int address) {
    final sb = StringBuffer();
    for (var a = address;; a++) {
      final c = read8(a);
      if (c == 0) break;
      sb.writeCharCode(c);
    }
    return sb.toString();
  }

  /// Writes [s] NUL terminated to new memory and returns its address.
  int string(String s) {
    final p = alloc(s.length + 1);
    for (var k = 0; k < s.length; k++) {
      write8(p + k, s.codeUnitAt(k));
    }
    return p;
  }
}

/// A compiler test case.
class RVCompilerCase {
  final String name;
  final void Function(rv.RVCompiler cc, RVCallees fns) compile;
  final void Function(RVExec e) run;

  /// The encoding options of the compiler
  /// (`EncodingOptions.kOptimizeForSize` compresses).
  final int encodingOptions;

  const RVCompilerCase(this.name, this.compile, this.run,
      {this.encodingOptions = 0});
}

// Callees
// -------

/// `int64_t sub2(int64_t a, int64_t b)`.
int calleeSub2(int a, int b) => a - b;

/// `double subF64(double a, double b)`.
double calleeSubF64(double a, double b) => a - b;

/// `int64_t sum12(int64_t a0, ..., int64_t a11)`: sum of `(i + 1) * a_i`.
int calleeSum12(List<int> a) {
  var r = 0;
  for (var k = 0; k < a.length; k++) {
    r += (k + 1) * a[k];
  }
  return r;
}

/// `double mixed(int64_t a, double b, int32_t c, float d, int64_t e,
/// double f, uint8_t g, float h)`.
double calleeMixed(
        int a, double b, int c, double d, int e, double f, int g, double h) =>
    a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g + 8 * h;

/// `double dmany(double d0, ..., double d9)`: sum of `(i + 1) * d_i` (the
/// 9th and 10th arguments are passed in `a0` and `a1`).
double calleeDMany(List<double> d) {
  var r = 0.0;
  for (var k = 0; k < d.length; k++) {
    r += (k + 1) * d[k];
  }
  return r;
}

/// `int64_t ident(int64_t x)`: what the callee receives in `a0`.
int calleeIdent(int x) => x;

/// The values the cases pass to `sum12`.
const _sum12Args = [1, -2, 3, -4, 5, -6, 7, -8, 9, -10, 11, -12];

/// `float` rounding.
double _f32(double v) => (Float32List(1)..[0] = v)[0];

FuncSignature _sig(List<TypeId> args, [TypeId ret = TypeId.void_]) =>
    FuncSignature.build(args, ret);

TypeId get _i64 => TypeId.int64;
TypeId get _i32 => TypeId.int32;
TypeId get _ptr => TypeId.uintPtr;
TypeId get _f64 => TypeId.float64;

/// The RISC-V compiler cases.
final List<RVCompilerCase> rv64CompilerCases = [
  // Ports of upstream's AArch64 compiler tests.
  for (var n = 0; n <= 16; n++)
    for (final preserveFp in [true, false])
      RVCompilerCase(
          'GpArgs {NumArgs=$n PreserveFP=${preserveFp ? 'Y' : 'N'}}',
          (cc, fns) => _gpArgs(cc, n, preserveFp),
          (e) =>
              expect(e.i([for (var k = 1; k <= n; k++) k]), n * (n + 1) ~/ 2)),
  for (final n in [2, 3, 8, 16, 24, 27, 28, 31, 32, 48, 63])
    RVCompilerCase('GpRegs {NumRegs=$n}', (cc, fns) => _manyRegs(cc, n),
        (e) => expect(e.i([]), n * (n + 1) ~/ 2)),
  RVCompilerCase('Branch1', _branch1, (e) {
    final p = e.alloc(16);
    e.i([p, 16]);
    expect([for (var k = 0; k < 16; k++) e.read8(p + k)],
        [for (var k = 0; k < 16; k++) k]);
  }),
  RVCompilerCase('Invoke1', _invoke1, (e) => expect(e.i([49, 7]), 42)),
  RVCompilerCase('Invoke2', (cc, fns) => _invoke23(cc, fns, false),
      (e) => expect(e.d([49, 7]), 42.0)),
  RVCompilerCase('Invoke3', (cc, fns) => _invoke23(cc, fns, true),
      (e) => expect(e.d([49, 7]), -42.0)),
  for (final annotated in [false, true])
    RVCompilerCase(
        'JumpTable {${annotated ? 'Annotated' : 'Unknown Target'}}',
        (cc, fns) => _jumpTable(cc, annotated),
        (e) => expect([
              e.ffi(33, 14, 0),
              e.ffi(33, 14, 1),
              e.ffi(10, 6, 2),
              e.ffi(80, 8, 3)
            ], [
              47.0,
              19.0,
              60.0,
              10.0
            ])),

  // Ports of upstream's x86 compiler tests (architecture neutral).
  RVCompilerCase('JumpMerge', _jumpMerge, (e) {
    final p = e.alloc(8);
    for (final (v, expected) in [(0, 0), (1, 0), (2, 0), (3, 3), (-7, -7)]) {
      e.write32(p, 0x5555);
      e.i([p, v]);
      expect(e.read32(p).toSigned(32), expected);
    }
  }),
  RVCompilerCase('JumpCross', _jumpCross, (e) => e.i([])),
  RVCompilerCase('JumpMany', _jumpMany, (e) => expect(e.i([]), 0)),
  RVCompilerCase('JumpUnreachable1', _jumpUnreachable1, (e) => e.i([])),
  RVCompilerCase('JumpUnreachable2', _jumpUnreachable2, (e) => e.i([])),
  RVCompilerCase('AllocBase', _allocBase, (e) => expect(e.i([]), 10)),
  RVCompilerCase('AllocMany1', _allocMany1, (e) {
    final p = e.alloc(16);
    e.i([p, p + 8]);
    expect([e.read32(p).toSigned(32), e.read32(p + 8).toSigned(32)], [36, -36]);
  }),
  RVCompilerCase('AllocMany2', _allocMany2, (e) {
    final p = e.alloc(32 * 4);
    e.i([p]);
    expect([for (var k = 0; k < 32; k++) e.read32(p + 4 * k)],
        [for (var k = 0; k < 32; k++) k]);
  }),
  RVCompilerCase('AllocArgsDouble', _allocArgsDouble, (e) {
    final p = e.alloc(8);
    e.dIdId(p, 1.5, 3, 2.25);
    expect(e.readF64(p), 1.5 + 3 * 2.25);
  }),
  RVCompilerCase('AllocRetDouble', _allocRetDouble,
      (e) => expect(e.d([1.25, 2.5, 4.0]), 1.25 * 2.5 - 4.0)),
  RVCompilerCase('AllocRetFloat', _allocRetFloat,
      (e) => expect(e.f([1.5, 0.25]), _f32(1.5 / 0.25 + 0.25))),
  RVCompilerCase(
      'AllocStack', _allocStack, (e) => expect(e.i([]), 255 * 256 ~/ 2)),
  RVCompilerCase('IfElse1', _ifElse1, (e) {
    expect(e.i([0, 1]), 1);
    expect(e.i([1, 0]), 2);
    expect(e.i([5, 5]), 2);
  }),
  RVCompilerCase('Memcpy', _memcpy, (e) {
    const n = 37;
    final src = e.alloc(n * 4);
    final dst = e.alloc(n * 4);
    for (var k = 0; k < n; k++) {
      e.write32(src + 4 * k, k * 3 + 1);
    }
    e.i([dst, src, n]);
    expect([for (var k = 0; k < n; k++) e.read32(dst + 4 * k)],
        [for (var k = 0; k < n; k++) k * 3 + 1]);
  }),
  RVCompilerCase('FuncCallManyArgs', _funcCallManyArgs,
      (e) => expect(e.i([]), calleeSum12(_sum12Args))),
  RVCompilerCase('FuncCallDuplicateArgs', _funcCallDuplicateArgs,
      (e) => expect(e.i([3]), calleeSum12(List.filled(12, 3)))),
  RVCompilerCase('FuncCallImmArgs', _funcCallImmArgs,
      (e) => expect(e.i([]), calleeSum12(_sum12Args))),
  RVCompilerCase('FuncCallRecursive', _funcCallRecursive, (e) {
    int fib(int n) => n <= 2 ? 1 : fib(n - 1) + fib(n - 2);
    expect(e.i([1]), 1);
    expect(e.i([15]), fib(15));
  }),
  RVCompilerCase('FuncCallMultiple', _funcCallMultiple,
      (e) => expect(e.i([100]), 100 - 1 - (100 - 2) - (3 - 100) + 2)),
  RVCompilerCase('FuncCallConditional', _funcCallConditional, (e) {
    expect(e.i([10, 4, 0]), 6);
    expect(e.i([10, 4, 1]), -6);
  }),
  RVCompilerCase(
      'FuncCallMixedArgs',
      _funcCallMixedArgs,
      (e) => expect(
          e.i([]), calleeMixed(1, 2.5, -3, 0.5, 5, 6.25, 255, 1.5).toInt())),
  RVCompilerCase('FuncCallFloatsByIntConvention', _funcCallDMany, (e) {
    final args = [for (var k = 0; k < 10; k++) k * 1.5 + 0.25];
    expect(e.d(args), calleeDMany(args));
  }),
  RVCompilerCase('FuncCallExtendArgs', _funcCallExtendArgs, (e) {
    final p = e.alloc(32);
    e.i([p]);
    // uint32_t 0xFFFFFFFF is sign extended, uint8_t 0xFF and uint16_t
    // 0x8000 zero extended, int16_t -2 sign extended (LP64D).
    expect([for (var k = 0; k < 4; k++) e.read64(p + 8 * k)],
        [-1, 0xFF, 0x8000, -2]);
  }),
  RVCompilerCase('FuncCallVarArg', _funcCallVarArg, (e) {
    final buf = e.alloc(64);
    final fmt = e.string('%ld|%.2f|%d|%.1f');
    e.i([buf, fmt]);
    expect(e.readString(buf), '-42|3.25|7|-0.5');
  }),
  RVCompilerCase('FuncCallLabel', _funcCallLabel,
      (e) => expect(e.i([20, 22]), (20 + 22) * 2)),
  RVCompilerCase('MiscMultiRet', _miscMultiRet, (e) {
    expect(e.i([0, 7, 3]), 10);
    expect(e.i([1, 7, 3]), 4);
    expect(e.i([2, 7, 3]), 21);
    expect(e.i([3, 7, 3]), 2);
  }),

  // RISC-V specific cases.
  RVCompilerCase('StackArgs {Callee}', _stackArgsCallee, (e) {
    final args = [for (var k = 1; k <= 14; k++) k * k - 20];
    var expected = 0;
    for (var k = 0; k < args.length; k++) {
      expected += (k + 1) * args[k];
    }
    expect(e.i(args), expected);
  }),
  for (final preserveFp in [false, true])
    RVCompilerCase(
        'StackArgs {Callee, spilled, PreserveFP=${preserveFp ? 'Y' : 'N'}}',
        (cc, fns) => _stackArgsSpilled(cc, preserveFp), (e) {
      final args = [for (var k = 1; k <= 16; k++) k * 3 - 7];
      var expected = 0;
      for (var k = 0; k < args.length; k++) {
        expected += (k + 1) * args[k];
      }
      expect(e.i(args), expected + 30 * 31 ~/ 2);
    }),
  RVCompilerCase('StackArgs {Callee, Uint32}', _stackArgsCalleeU32, (e) {
    // The 10th argument is a uint32_t: passed sign extended (-1), it is
    // zero extended into the 64-bit register.
    expect(e.i([0, 0, 0, 0, 0, 0, 0, 0, 0, -1, 0xFFFF]), 0xFFFFFFFF + 0xFFFF);
  }),
  RVCompilerCase('FloatArgs {Callee, by GP and stack}', _floatArgsCallee, (e) {
    final args = [for (var k = 0; k < 12; k++) k * 0.5 - 1];
    var expected = 0.0;
    for (var k = 0; k < args.length; k++) {
      expected += (k + 1) * args[k];
    }
    expect(e.d(args), expected);
  }),
  RVCompilerCase('FloatArgs {Callee, float}', _floatArgsCalleeF32, (e) {
    final args = [for (var k = 0; k < 11; k++) k * 0.75 - 2];
    var expected = 0.0;
    for (var k = 0; k < args.length; k++) {
      expected = _f32(expected + args[k]);
    }
    expect(e.f(args), expected);
  }),
  RVCompilerCase('LargeImmediates', _largeImmediates, (e) {
    final p = e.alloc(8192);
    for (var k = 0; k < 1024; k++) {
      e.write64(p + 8 * k, k * 7);
    }
    expect(e.i([p, 1000]),
        1000 + 5000 + 0x12345 + 375 * 7 + 1000 * 7 + (1000 & 0xFFF0) + 1);
  }),
  RVCompilerCase('SpillsAcrossCalls', _spillsAcrossCalls, (e) {
    var expected = 0;
    for (var k = 0; k < 40; k++) {
      expected += (k * 3 + 1) - (k + 2);
    }
    expect(e.i([1]), expected + 1);
  }),
  RVCompilerCase('SpillsFp', _spillsFp, (e) {
    var expected = 0.0;
    for (var k = 0; k < 40; k++) {
      expected += k * 0.5 + 1;
    }
    expect(e.d([1.0]), expected * 1.0 + 1.0);
  }),
  RVCompilerCase('LargeFrame', _largeFrame, (e) {
    var expected = 0;
    for (var k = 0; k < 600; k++) {
      expected += k;
    }
    expect(e.i([600]), expected + 40 * 41 ~/ 2);
  }),
  RVCompilerCase('LargeFrame {PreserveFP}', _largeFrameFp, (e) {
    expect(e.i([3, 4, 5, 6, 7, 8, 9, 10, 11, 12]), 3 * 4 + 11 + 12 + 4000);
  }),
  RVCompilerCase('DynamicAlignment', _dynamicAlignment, (e) {
    final r = e.i([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    expect(r & 63, 0);
  }),
  RVCompilerCase('DynamicAlignment {Stack args}', _dynamicAlignmentArgs,
      (e) => expect(e.i([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]), 19)),
  RVCompilerCase('Atomics', _atomics, (e) {
    final p = e.alloc(16);
    e.write64(p, 40);
    e.write32(p + 8, 5);
    expect(e.i([p, 2]), 40 + 5);
    expect([e.read64(p), e.read32(p + 8)], [42, 7]);
  }),
  RVCompilerCase('Compressed {AllocMany1}', _allocMany1, (e) {
    final p = e.alloc(16);
    e.i([p, p + 8]);
    expect([e.read32(p).toSigned(32), e.read32(p + 8).toSigned(32)], [36, -36]);
  }, encodingOptions: EncodingOptions.kOptimizeForSize),
  RVCompilerCase('Compressed {FuncCallManyArgs}', _funcCallManyArgs,
      (e) => expect(e.i([]), calleeSum12(_sum12Args)),
      encodingOptions: EncodingOptions.kOptimizeForSize),
  RVCompilerCase('CompressedInstructions', _compressedInstructions,
      (e) => expect(e.i([5, 6]), 5 + 6 + 3 + 6)),
  RVCompilerCase(
      'MiscMultiFunc', _miscMultiFunc, (e) => expect(e.i([10, 32]), 42)),
  RVCompilerCase('Conversions', _conversions, (e) {
    expect(e.i([-7]), (-7.0 * 2.5).truncate() + (-7.0 * 2.5).floor());
    expect(e.i([9]), (9 * 2.5).truncate() + (9 * 2.5).floor());
  }),
];

/// `num / den` in the new FP register of [cc] ([isF32]: a float).
rv.RVFp _fconst(rv.RVCompiler cc, int num, int den, {bool isF32 = false}) {
  final r = isF32 ? cc.newFp32() : cc.newFp64();
  final q = isF32 ? cc.newFp32() : cc.newFp64();
  final g = cc.newGp();
  cc.li(g, num);
  if (isF32) {
    cc
      ..fcvt_s_l(r, g)
      ..li(g, den)
      ..fcvt_s_l(q, g)
      ..fdiv_s(r, r, q);
  } else {
    cc
      ..fcvt_d_l(r, g)
      ..li(g, den)
      ..fcvt_d_l(q, g)
      ..fdiv_d(r, r, q);
  }
  return r;
}

// Ports of the AArch64 tests
// --------------------------

void _gpArgs(rv.RVCompiler cc, int argCount, bool preserveFp) {
  final signature = FuncSignature()..setRet(TypeId.int32);
  for (var k = 0; k < argCount; k++) {
    signature.addArg(TypeId.int32);
  }

  final funcNode = cc.addFunc(signature);
  if (preserveFp) funcNode.frame.setPreservedFP();

  rv.RVGp sum;
  if (argCount != 0) {
    sum = cc.newGp32('i0');
    funcNode.setArg(0, 0, sum);
    for (var k = 1; k < argCount; k++) {
      final iReg = cc.newGp32('i$k');
      funcNode.setArg(k, 0, iReg);
      cc.addw(sum, sum, iReg);
    }
  } else {
    sum = cc.newGp32('i');
    cc.li(sum, 0);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

/// `A64Test_ManyRegs`.
void _manyRegs(rv.RVCompiler cc, int regCount) {
  cc.addFunc(_sig([], _i32));

  final regs = <rv.RVGp>[];
  for (var k = 0; k < regCount; k++) {
    regs.add(cc.newGp32('reg$k'));
    cc.li(regs[k], k + 1);
  }

  final sum = cc.newGp32('sum');
  cc.li(sum, 0);

  for (var k = 0; k < regCount; k++) {
    cc.addw(sum, sum, regs[k]);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

void _branch1(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_ptr, _ptr]));

  final p = cc.newGpPtr('p');
  final count = cc.newGpPtr('count');
  final i = cc.newGpPtr('i');
  final addr = cc.newGpPtr('addr');
  final l = cc.newLabel();

  funcNode.setArg(0, 0, p);
  funcNode.setArg(1, 0, count);

  cc
    ..li(i, 0)
    ..bind(l)
    ..add(addr, p, i)
    ..sb(i, rv.ptr(addr))
    ..addi(i, i, 1)
    ..bne(i, count, l)
    ..endFunc();
}

void _invoke1(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64, _i64], _i64));

  final x = cc.newGp('x');
  final y = cc.newGp('y');
  final r = cc.newGp('r');
  final fn = cc.newGpPtr('fn');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc.li(fn, fns.address('sub2'));

  cc.invoke(fn, _sig([_i64, _i64], _i64))
    ..setArg(0, x)
    ..setArg(1, y)
    ..setRet(0, r);

  cc
    ..ret(r)
    ..endFunc();
}

/// `A64Test_Invoke2` and, with [swap], `A64Test_Invoke3`.
void _invoke23(rv.RVCompiler cc, RVCallees fns, bool swap) {
  final funcNode = cc.addFunc(_sig([_f64, _f64], _f64));

  final x = cc.newFp64('x');
  final y = cc.newFp64('y');
  final r = cc.newFp64('r');
  final fn = cc.newGpPtr('fn');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc.li(fn, fns.address('subF64'));

  cc.invoke(fn, _sig([_f64, _f64], _f64))
    ..setArg(0, swap ? y : x)
    ..setArg(1, swap ? x : y)
    ..setRet(0, r);

  cc
    ..ret(r)
    ..endFunc();
}

/// `A64Test_JumpTable`.
void _jumpTable(rv.RVCompiler cc, bool annotated) {
  final funcNode = cc.addFunc(
      _sig([TypeId.float32, TypeId.float32, TypeId.uint32], TypeId.float32));

  final a = cc.newFp32('a');
  final b = cc.newFp32('b');
  final op = cc.newGp32('op');

  final target = cc.newGpPtr('target');
  final offset = cc.newGpPtr('offset');

  final lEnd = cc.newLabel();
  final lTable = cc.newLabel();
  final lAdd = cc.newLabel();
  final lSub = cc.newLabel();
  final lMul = cc.newLabel();
  final lDiv = cc.newLabel();

  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);
  funcNode.setArg(2, 0, op);

  cc
    ..la(target, lTable)
    ..slli(offset, op, 2)
    ..add(offset, offset, target)
    ..lw(offset, rv.ptr(offset))
    ..add(target, target, offset);

  if (annotated) {
    final annotation = cc.newJumpAnnotation()
      ..addLabel(lAdd)
      ..addLabel(lSub)
      ..addLabel(lMul)
      ..addLabel(lDiv);
    cc.jr(target, annotation);
  } else {
    cc.jr(target);
  }

  cc
    ..bind(lAdd)
    ..fadd_s(a, a, b)
    ..j(lEnd)
    ..bind(lSub)
    ..fsub_s(a, a, b)
    ..j(lEnd)
    ..bind(lMul)
    ..fmul_s(a, a, b)
    ..j(lEnd)
    ..bind(lDiv)
    ..fdiv_s(a, a, b)
    ..bind(lEnd)
    ..ret(a)
    ..endFunc();

  cc
    ..bind(lTable)
    ..embedLabelDelta(lAdd, lTable, 4)
    ..embedLabelDelta(lSub, lTable, 4)
    ..embedLabelDelta(lMul, lTable, 4)
    ..embedLabelDelta(lDiv, lTable, 4);
}

// Ports of the x86 tests
// ----------------------

void _jumpMerge(rv.RVCompiler cc, RVCallees fns) {
  final l0 = cc.newLabel();
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final lEnd = cc.newLabel();

  final dst = cc.newGpPtr('dst');
  final val = cc.newGp32('val');
  final t = cc.newGp32('t');

  final funcNode = cc.addFunc(_sig([_ptr, _i32]));
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, val);

  cc
    ..beqz(val, l2)
    ..li(t, 1)
    ..beq(val, t, l1)
    ..li(t, 2)
    ..beq(val, t, l0)
    ..sw(val, rv.ptr(dst))
    ..j(lEnd)
    // On purpose. This tests whether the CFG constructs a single basic-block
    // from multiple labels next to each other.
    ..bind(l0)
    ..bind(l1)
    ..bind(l2)
    ..sw(rv.zero, rv.ptr(dst))
    ..bind(lEnd)
    ..endFunc();
}

void _jumpCross(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([]));
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final l3 = cc.newLabel();
  cc
    ..j(l2)
    ..bind(l1)
    ..j(l3)
    ..bind(l2)
    ..j(l1)
    ..bind(l3)
    ..endFunc();
}

void _jumpMany(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([], _i32));
  for (var k = 0; k < 1000; k++) {
    final l = cc.newLabel();
    cc
      ..j(l)
      ..bind(l);
  }
  final ret = cc.newGp32('ret');
  cc
    ..li(ret, 0)
    ..ret(ret)
    ..endFunc();
}

void _jumpUnreachable1(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([]));
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final l3 = cc.newLabel();
  final l4 = cc.newLabel();
  final l5 = cc.newLabel();
  final l6 = cc.newLabel();
  final l7 = cc.newLabel();

  final v0 = cc.newGp32('v0');
  final v1 = cc.newGp32('v1');

  cc
    ..bind(l2)
    ..bind(l3)
    ..j(l1)
    ..bind(l5)
    ..li(v0, 0)
    ..bind(l6)
    ..j(l3)
    ..li(v1, 1)
    ..j(l1)
    ..bind(l4)
    ..j(l2)
    ..bind(l7)
    ..add(v0, v0, v1)
    ..align(AlignMode.code, 16)
    ..bind(l1)
    ..ret()
    ..endFunc();
}

void _jumpUnreachable2(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([]));
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final v0 = cc.newGp32('v0');
  final v1 = cc.newGp32('v1');
  cc
    ..j(l1)
    ..bind(l2)
    ..li(v0, 1)
    ..li(v1, 2)
    ..beq(v0, v1, l2)
    ..j(l1)
    ..bind(l1)
    ..ret()
    ..endFunc();
}

void _allocBase(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([], _i32));
  final v0 = cc.newGp32('v0');
  final v1 = cc.newGp32('v1');
  final v2 = cc.newGp32('v2');
  final v3 = cc.newGp32('v3');
  final v4 = cc.newGp32('v4');
  cc
    ..li(v0, 0)
    ..li(v1, 1)
    ..li(v2, 2)
    ..li(v3, 3)
    ..li(v4, 4)
    ..addw(v0, v0, v1)
    ..addw(v0, v0, v2)
    ..addw(v0, v0, v3)
    ..addw(v0, v0, v4)
    ..ret(v0)
    ..endFunc();
}

void _allocMany1(rv.RVCompiler cc, RVCallees fns) {
  const kCount = 8;
  final a0 = cc.newGpPtr('a0');
  final a1 = cc.newGpPtr('a1');
  final funcNode = cc.addFunc(_sig([_ptr, _ptr]));
  funcNode.setArg(0, 0, a0);
  funcNode.setArg(1, 0, a1);

  final t = cc.newGp32('t');
  final x = [for (var k = 0; k < kCount; k++) cc.newGp32('x$k')];
  for (var k = 0; k < kCount; k++) {
    cc.li(x[k], k + 1);
  }
  // Make sum (addition).
  cc.li(t, 0);
  for (var k = 0; k < kCount; k++) {
    cc.addw(t, t, x[k]);
  }
  cc.sw(t, rv.ptr(a0));
  // Make sum (subtraction).
  cc.li(t, 0);
  for (var k = 0; k < kCount; k++) {
    cc.subw(t, t, x[k]);
  }
  cc.sw(t, rv.ptr(a1));
  cc.endFunc();
}

/// `X86Test_AllocMany2`: 32 variables live in a loop.
void _allocMany2(rv.RVCompiler cc, RVCallees fns) {
  final a = cc.newGpPtr('a');
  final funcNode = cc.addFunc(_sig([_ptr]));
  funcNode.setArg(0, 0, a);

  final v = [for (var k = 0; k < 32; k++) cc.newGp32('v$k')];
  for (var k = 0; k < 32; k++) {
    cc.li(v[k], 0);
  }

  final x = cc.newGp32('x');
  final l = cc.newLabel();

  cc
    ..li(x, 32)
    ..bind(l);
  for (var k = 0; k < 32; k++) {
    // v[k] += (x >= 33 - k): over x = 32..1, v[k] ends as k.
    final t = cc.newGp32('t$k');
    cc
      ..slti(t, x, 32 - k + 1)
      ..xori(t, t, 1)
      ..addw(v[k], v[k], t);
  }
  cc
    ..addiw(x, x, -1)
    ..bnez(x, l);
  for (var k = 0; k < 32; k++) {
    cc.sw(v[k], rv.ptr(a, 4 * k));
  }
  cc.endFunc();
}

void _allocArgsDouble(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_ptr, _f64, _i64, _f64], _f64));
  final p = cc.newGpPtr('p');
  final a = cc.newFp64('a');
  final n = cc.newGp('n');
  final b = cc.newFp64('b');
  funcNode
    ..setArg(0, 0, p)
    ..setArg(1, 0, a)
    ..setArg(2, 0, n)
    ..setArg(3, 0, b);
  final t = cc.newFp64('t');
  cc
    ..fcvt_d_l(t, n)
    ..fmadd_d(t, t, b, a)
    ..fsd(t, rv.ptr(p))
    ..ret(t)
    ..endFunc();
}

void _allocRetDouble(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_f64, _f64, _f64], _f64));
  final a = cc.newFp64('a');
  final b = cc.newFp64('b');
  final c = cc.newFp64('c');
  funcNode
    ..setArg(0, 0, a)
    ..setArg(1, 0, b)
    ..setArg(2, 0, c);
  cc
    ..fmul_d(a, a, b)
    ..fsub_d(a, a, c)
    ..ret(a)
    ..endFunc();
}

void _allocRetFloat(rv.RVCompiler cc, RVCallees fns) {
  final funcNode =
      cc.addFunc(_sig([TypeId.float32, TypeId.float32], TypeId.float32));
  final a = cc.newFp32('a');
  final b = cc.newFp32('b');
  funcNode
    ..setArg(0, 0, a)
    ..setArg(1, 0, b);
  cc
    ..fdiv_s(a, a, b)
    ..fadd_s(a, a, b)
    ..ret(a)
    ..endFunc();
}

void _allocStack(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([], _i32));
  final stack = cc.newStack(256, 1);
  final base = cc.newGpPtr('base');
  final p = cc.newGpPtr('p');
  final i = cc.newGpPtr('i');
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final limit = cc.newGp('limit');
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();

  // Fill stack by sequence [0, 1, 2, 3 ... 255].
  cc
    ..loadAddressOf(base, stack)
    ..li(i, 0)
    ..li(limit, 256)
    ..bind(l1)
    ..add(p, base, i)
    ..sb(i, rv.ptr(p))
    ..addi(i, i, 1)
    ..blt(i, limit, l1)
    // Sum sequence in stack.
    ..li(i, 0)
    ..li(a, 0)
    ..bind(l2)
    ..add(p, base, i)
    ..lbu(b, rv.ptr(p))
    ..addw(a, a, b)
    ..addi(i, i, 1)
    ..blt(i, limit, l2)
    ..ret(a)
    ..endFunc();
}

void _ifElse1(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i32, _i32], _i32));
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final lA = cc.newLabel();
  final lB = cc.newLabel();
  funcNode
    ..setArg(0, 0, a)
    ..setArg(1, 0, b);
  cc
    ..blt(a, b, lA)
    ..j(lB)
    ..bind(lA)
    ..li(a, 1)
    ..ret(a)
    ..bind(lB)
    ..li(a, 2)
    ..ret(a)
    ..endFunc();
}

void _memcpy(rv.RVCompiler cc, RVCallees fns) {
  final dst = cc.newGpPtr('dst');
  final src = cc.newGpPtr('src');
  final cnt = cc.newGpPtr('cnt');
  final lLoop = cc.newLabel();
  final lExit = cc.newLabel();
  final funcNode = cc.addFunc(_sig([_ptr, _ptr, _ptr]));
  funcNode
    ..setArg(0, 0, dst)
    ..setArg(1, 0, src)
    ..setArg(2, 0, cnt);
  final tmp = cc.newGp32('tmp');
  cc
    ..beqz(cnt, lExit)
    ..bind(lLoop)
    ..lw(tmp, rv.ptr(src))
    ..sw(tmp, rv.ptr(dst))
    ..addi(src, src, 4)
    ..addi(dst, dst, 4)
    ..addi(cnt, cnt, -1)
    ..bnez(cnt, lLoop)
    ..bind(lExit)
    ..endFunc();
}

void _funcCallManyArgs(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([], _i64));
  final regs = [
    for (var k = 0; k < 12; k++) cc.newGp('v$k'),
  ];
  for (var k = 0; k < 12; k++) {
    cc.li(regs[k], _sum12Args[k]);
  }
  final r = cc.newGp('r');
  final inv =
      cc.invoke(fns.address('sum12'), _sig(List.filled(12, _i64), _i64));
  for (var k = 0; k < 12; k++) {
    inv.setArg(k, regs[k]);
  }
  inv.setRet(0, r);
  cc
    ..ret(r)
    ..endFunc();
}

void _funcCallDuplicateArgs(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64], _i64));
  final a = cc.newGp('a');
  funcNode.setArg(0, 0, a);
  final r = cc.newGp('r');
  final inv =
      cc.invoke(fns.address('sum12'), _sig(List.filled(12, _i64), _i64));
  for (var k = 0; k < 12; k++) {
    inv.setArg(k, a);
  }
  inv.setRet(0, r);
  cc
    ..ret(r)
    ..endFunc();
}

void _funcCallImmArgs(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([], _i64));
  final r = cc.newGp('r');
  final inv =
      cc.invoke(fns.address('sum12'), _sig(List.filled(12, _i64), _i64));
  for (var k = 0; k < 12; k++) {
    inv.setArg(k, Imm(_sum12Args[k]));
  }
  inv.setRet(0, r);
  cc
    ..ret(r)
    ..endFunc();
}

void _funcCallRecursive(rv.RVCompiler cc, RVCallees fns) {
  final val = cc.newGp32('val');
  final skip = cc.newLabel();
  final funcNode = cc.addFunc(_sig([_i32], _i32));
  funcNode.setArg(0, 0, val);
  final two = cc.newGp32('two');
  cc
    ..li(two, 2)
    ..ble(val, two, skip);

  final tmp = cc.newGp32('tmp');
  final tmp2 = cc.newGp32('tmp2');
  cc.addiw(tmp, val, -1);
  cc.invoke(funcNode.label, _sig([_i32], _i32))
    ..setArg(0, tmp)
    ..setRet(0, tmp);
  cc.addiw(tmp2, val, -2);
  cc.invoke(funcNode.label, _sig([_i32], _i32))
    ..setArg(0, tmp2)
    ..setRet(0, tmp2);
  cc
    ..addw(val, tmp, tmp2)
    ..ret(val);

  cc
    ..bind(skip)
    ..li(val, 1)
    ..ret(val)
    ..endFunc();
}

/// Several calls whose arguments and results overlap.
void _funcCallMultiple(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64], _i64));
  final x = cc.newGp('x');
  funcNode.setArg(0, 0, x);
  final fn = cc.newGpPtr('fn');
  final r1 = cc.newGp('r1');
  final r2 = cc.newGp('r2');
  final r3 = cc.newGp('r3');
  cc.li(fn, fns.address('sub2'));
  // r1 = x - 1; r2 = x - 2; r3 = 3 - x; result = r1 - r2 - r3 + 2.
  cc.invoke(fn, _sig([_i64, _i64], _i64))
    ..setArg(0, x)
    ..setArg(1, Imm(1))
    ..setRet(0, r1);
  cc.invoke(fn, _sig([_i64, _i64], _i64))
    ..setArg(0, x)
    ..setArg(1, Imm(2))
    ..setRet(0, r2);
  final three = cc.newGp('three');
  cc.li(three, 3);
  cc.invoke(fn, _sig([_i64, _i64], _i64))
    ..setArg(0, three)
    ..setArg(1, x)
    ..setRet(0, r3);
  cc
    ..sub(r1, r1, r2)
    ..sub(r1, r1, r3)
    ..addi(r1, r1, 2)
    ..ret(r1)
    ..endFunc();
}

void _funcCallConditional(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64, _i64, _i64], _i64));
  final x = cc.newGp('x');
  final y = cc.newGp('y');
  final op = cc.newGp('op');
  funcNode
    ..setArg(0, 0, x)
    ..setArg(1, 0, y)
    ..setArg(2, 0, op);
  final result = cc.newGp('result');
  final lSwap = cc.newLabel();
  final lEnd = cc.newLabel();
  cc.bnez(op, lSwap);
  cc.invoke(fns.address('sub2'), _sig([_i64, _i64], _i64))
    ..setArg(0, x)
    ..setArg(1, y)
    ..setRet(0, result);
  cc
    ..j(lEnd)
    ..bind(lSwap);
  cc.invoke(fns.address('sub2'), _sig([_i64, _i64], _i64))
    ..setArg(0, y)
    ..setArg(1, x)
    ..setRet(0, result);
  cc
    ..bind(lEnd)
    ..ret(result)
    ..endFunc();
}

/// A call with integer and FP arguments of several types.
void _funcCallMixedArgs(rv.RVCompiler cc, RVCallees fns) {
  cc.addFunc(_sig([], _i64));
  final a = cc.newGp('a');
  final c = cc.newGp32('c');
  final e = cc.newGp('e');
  cc
    ..li(a, 1)
    ..li(c, -3)
    ..li(e, 5);
  final b = _fconst(cc, 5, 2);
  final d = _fconst(cc, 1, 2, isF32: true);
  final f = _fconst(cc, 25, 4);
  final r = cc.newFp64('r');
  final ri = cc.newGp('ri');
  cc.invoke(
      fns.address('mixed'),
      _sig([
        _i64,
        _f64,
        _i32,
        TypeId.float32,
        _i64,
        _f64,
        TypeId.uint8,
        TypeId.float32,
      ], _f64))
    ..setArg(0, a)
    ..setArg(1, b)
    ..setArg(2, c)
    ..setArg(3, d)
    ..setArg(4, e)
    ..setArg(5, f)
    ..setArg(6, Imm(0x1FF))
    ..setArg(7, Imm.fromDouble(1.5))
    ..setRet(0, r);
  cc
    ..fcvt_l_d(ri, r, rv.RVRoundingMode.rtz)
    ..ret(ri)
    ..endFunc();
}

/// 10 doubles to `dmany`: the 9th and 10th go by the integer convention
/// (`a0`, `a1`); the function receives 10 doubles likewise.
void _funcCallDMany(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig(List.filled(10, _f64), _f64));
  final args = [for (var k = 0; k < 10; k++) cc.newFp64('d$k')];
  for (var k = 0; k < 8; k++) {
    funcNode.setArg(k, 0, args[k]);
  }
  // The 9th and 10th arguments are in a0 and a1: their bits.
  final g8 = cc.newGp('g8');
  final g9 = cc.newGp('g9');
  funcNode
    ..setArg(8, 0, g8)
    ..setArg(9, 0, g9);
  cc
    ..fmv_d_x(args[8], g8)
    ..fmv_d_x(args[9], g9);
  final r = cc.newFp64('r');
  final inv =
      cc.invoke(fns.address('dmany'), _sig(List.filled(10, _f64), _f64));
  for (var k = 0; k < 10; k++) {
    inv.setArg(k, args[k]);
  }
  inv.setRet(0, r);
  cc
    ..ret(r)
    ..endFunc();
}

/// Immediates of 32-bit and narrower types passed to a callee that reads
/// 64-bit registers: LP64D widens them.
void _funcCallExtendArgs(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_ptr]));
  final p = cc.newGpPtr('p');
  funcNode.setArg(0, 0, p);
  final types = [TypeId.uint32, TypeId.uint8, TypeId.uint16, TypeId.int16];
  final values = [0xFFFFFFFF, 0x1FF, 0x18000, 0xFFFE];
  for (var k = 0; k < 4; k++) {
    final r = cc.newGp('r$k');
    cc.invoke(fns.address('ident'), _sig([types[k]], _i64))
      ..setArg(0, Imm(values[k]))
      ..setRet(0, r);
    cc.sd(r, rv.ptr(p, 8 * k));
  }
  cc.endFunc();
}

/// `snprintf(buf, 64, fmt, -42L, 3.25, 7, -0.5)`: variadic doubles go in
/// GP registers.
void _funcCallVarArg(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_ptr, _ptr], _i64));
  final buf = cc.newGpPtr('buf');
  final fmt = cc.newGpPtr('fmt');
  funcNode
    ..setArg(0, 0, buf)
    ..setArg(1, 0, fmt);
  final d = _fconst(cc, 13, 4); // 3.25
  final r = cc.newGp('r');
  final sig = FuncSignature.build(
      [_ptr, TypeId.uint64, _ptr, _i64, _f64, _i32, _f64], TypeId.int32)
    ..setVaIndex(3);
  cc.invoke(fns.address('snprintf'), sig)
    ..setArg(0, buf)
    ..setArg(1, Imm(64))
    ..setArg(2, fmt)
    ..setArg(3, Imm(-42))
    ..setArg(4, d)
    ..setArg(5, Imm(7))
    ..setArg(6, Imm.fromDouble(-0.5))
    ..setRet(0, r);
  cc
    ..ret(r)
    ..endFunc();
}

/// Two functions in one compiler: the first calls the second by label.
void _funcCallLabel(rv.RVCompiler cc, RVCallees fns) {
  final second = cc.newFunc(_sig([_i64, _i64], _i64));

  final funcNode = cc.addFunc(_sig([_i64, _i64], _i64));
  final a = cc.newGp('a');
  final b = cc.newGp('b');
  funcNode
    ..setArg(0, 0, a)
    ..setArg(1, 0, b);
  final r = cc.newGp('r');
  cc.invoke(second.label, _sig([_i64, _i64], _i64))
    ..setArg(0, a)
    ..setArg(1, b)
    ..setRet(0, r);
  cc
    ..slli(r, r, 1)
    ..ret(r)
    ..endFunc();

  cc.addFuncNode(second);
  final x = cc.newGp('x');
  final y = cc.newGp('y');
  second
    ..setArg(0, 0, x)
    ..setArg(1, 0, y);
  cc
    ..add(x, x, y)
    ..ret(x)
    ..endFunc();
}

void _miscMultiRet(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64, _i64, _i64], _i64));
  final op = cc.newGp('op');
  final a = cc.newGp('a');
  final b = cc.newGp('b');
  final t = cc.newGp('t');
  final lZero = cc.newLabel();
  final lAdd = cc.newLabel();
  final lSub = cc.newLabel();
  final lMul = cc.newLabel();
  final lDiv = cc.newLabel();
  funcNode
    ..setArg(0, 0, op)
    ..setArg(1, 0, a)
    ..setArg(2, 0, b);
  cc
    ..beqz(op, lAdd)
    ..li(t, 1)
    ..beq(op, t, lSub)
    ..li(t, 2)
    ..beq(op, t, lMul)
    ..li(t, 3)
    ..beq(op, t, lDiv)
    ..bind(lZero)
    ..li(a, 0)
    ..ret(a)
    ..bind(lAdd)
    ..add(a, a, b)
    ..ret(a)
    ..bind(lSub)
    ..sub(a, a, b)
    ..ret(a)
    ..bind(lMul)
    ..mul(a, a, b)
    ..ret(a)
    ..bind(lDiv)
    ..beqz(b, lZero)
    ..div(a, a, b)
    ..ret(a)
    ..endFunc();
}

// RISC-V specific cases
// ---------------------

/// A function with 14 integer arguments (6 on the stack).
void _stackArgsCallee(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig(List.filled(14, _i64), _i64));
  final args = [for (var k = 0; k < 14; k++) cc.newGp('a$k')];
  for (var k = 0; k < 14; k++) {
    funcNode.setArg(k, 0, args[k]);
  }
  final sum = cc.newGp('sum');
  final t = cc.newGp('t');
  cc.li(sum, 0);
  for (var k = 0; k < 14; k++) {
    cc
      ..li(t, k + 1)
      ..mul(t, t, args[k])
      ..add(sum, sum, t);
  }
  cc
    ..ret(sum)
    ..endFunc();
}

/// 16 integer arguments and 30 more values live at once: the arguments
/// passed on the stack stay in their slots (`RAStackSlot.kFlagStackArg`,
/// addressed from `sp` or, with the frame pointer, from the CFA).
void _stackArgsSpilled(rv.RVCompiler cc, bool preserveFp) {
  final funcNode = cc.addFunc(_sig(List.filled(16, _i64), _i64));
  if (preserveFp) funcNode.frame.setPreservedFP();
  final args = [for (var k = 0; k < 16; k++) cc.newGp('a$k')];
  for (var k = 0; k < 16; k++) {
    funcNode.setArg(k, 0, args[k]);
  }
  final v = [for (var k = 0; k < 30; k++) cc.newGp('v$k')];
  for (var k = 0; k < 30; k++) {
    cc.li(v[k], k + 1);
  }
  final sum = cc.newGp('sum');
  final t = cc.newGp('t');
  cc.li(sum, 0);
  for (var k = 0; k < 16; k++) {
    cc
      ..li(t, k + 1)
      ..mul(t, t, args[k])
      ..add(sum, sum, t);
  }
  for (var k = 0; k < 30; k++) {
    cc.add(sum, sum, v[k]);
  }
  cc
    ..ret(sum)
    ..endFunc();
}

/// A uint32_t and a uint16_t argument passed on the stack, assigned to
/// 64-bit registers: zero extended.
void _stackArgsCalleeU32(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(
      _sig([...List.filled(9, _i64), TypeId.uint32, TypeId.uint16], _i64));
  final x = cc.newGp('x');
  final y = cc.newGp('y');
  funcNode
    ..setArg(9, 0, x)
    ..setArg(10, 0, y);
  cc
    ..add(x, x, y)
    ..ret(x)
    ..endFunc();
}

/// A function with 12 double arguments: 8 in `fa0`-`fa7`, 2 in `a0`-`a1`
/// (their bits), 2... on the integer registers `a2`, `a3` too (LP64D
/// passes a real by the integer convention when the FP registers are
/// exhausted, the stack only when both are).
void _floatArgsCallee(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig(List.filled(12, _f64), _f64));
  final sum = cc.newFp64('sum');
  final t = cc.newFp64('t');
  final w = cc.newFp64('w');
  final g = cc.newGp('g');
  cc
    ..li(g, 0)
    ..fmv_d_x(sum, g);
  for (var k = 0; k < 12; k++) {
    final rv.RVFp v;
    if (k < 8) {
      v = cc.newFp64('d$k');
      funcNode.setArg(k, 0, v);
    } else {
      final bits = cc.newGp('g$k');
      funcNode.setArg(k, 0, bits);
      v = cc.newFp64('d$k');
      cc.fmv_d_x(v, bits);
    }
    cc
      ..li(g, k + 1)
      ..fcvt_d_l(w, g)
      ..fmul_d(t, v, w)
      ..fadd_d(sum, sum, t);
  }
  cc
    ..ret(sum)
    ..endFunc();
}

/// 11 floats: 8 in `fa0`-`fa7`, 3 in `a0`-`a2` (their bits).
void _floatArgsCalleeF32(rv.RVCompiler cc, RVCallees fns) {
  final funcNode =
      cc.addFunc(_sig(List.filled(11, TypeId.float32), TypeId.float32));
  final sum = cc.newFp32('sum');
  final g = cc.newGp('g');
  cc
    ..li(g, 0)
    ..fmv_w_x(sum, g);
  for (var k = 0; k < 11; k++) {
    final rv.RVFp v;
    if (k < 8) {
      v = cc.newFp32('f$k');
      funcNode.setArg(k, 0, v);
    } else {
      final bits = cc.newGp('g$k');
      funcNode.setArg(k, 0, bits);
      v = cc.newFp32('f$k');
      cc.fmv_w_x(v, bits);
    }
    cc.fadd_s(sum, sum, v);
  }
  cc
    ..ret(sum)
    ..endFunc();
}

/// Immediates and offsets that do not fit 12 bits (legalized by the
/// register allocator).
void _largeImmediates(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_ptr, _i64], _i64));
  final p = cc.newGpPtr('p');
  final x = cc.newGp('x');
  funcNode
    ..setArg(0, 0, p)
    ..setArg(1, 0, x);
  final r = cc.newGp('r');
  final t = cc.newGp('t');
  final q = cc.newGpPtr('q');
  cc
    ..addi(r, x, 5000) // x + 5000
    ..addi(r, r, 0x12345) // + 0x12345
    ..ld(t, rv.ptr(p, 375 * 8)) // 3000: + 375 * 7
    ..add(r, r, t)
    ..slli(q, x, 3)
    ..add(q, q, p)
    ..addi(q, q, -4000)
    ..ld(t, rv.ptr(q, 4000)) // p[x] = x * 7
    ..add(r, r, t)
    ..andi(t, x, 0xFFF0) // x & 0xFFF0
    ..add(r, r, t)
    ..sltiu(t, x, 5000) // 1
    ..add(r, r, t)
    ..sd(r, rv.ptr(p, 8000))
    ..ld(r, rv.ptr(p, 8000))
    ..ret(r)
    ..endFunc();
}

/// 40 values live across calls (callee-saved registers and spills).
void _spillsAcrossCalls(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64], _i64));
  final one = cc.newGp('one');
  funcNode.setArg(0, 0, one);
  final v = [for (var k = 0; k < 40; k++) cc.newGp('v$k')];
  for (var k = 0; k < 40; k++) {
    cc.li(v[k], k * 3 + 1);
  }
  final fn = cc.newGpPtr('fn');
  cc.li(fn, fns.address('sub2'));
  for (var k = 0; k < 40; k++) {
    final r = cc.newGp('r$k');
    final m = cc.newGp('m$k');
    cc.li(m, k + 2);
    cc.invoke(fn, _sig([_i64, _i64], _i64))
      ..setArg(0, v[k])
      ..setArg(1, m)
      ..setRet(0, r);
    cc.mv(v[k], r);
  }
  final sum = cc.newGp('sum');
  cc.mv(sum, one);
  for (var k = 0; k < 40; k++) {
    cc.add(sum, sum, v[k]);
  }
  cc
    ..ret(sum)
    ..endFunc();
}

/// 40 doubles live across calls.
void _spillsFp(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_f64], _f64));
  final one = cc.newFp64('one');
  funcNode.setArg(0, 0, one);
  final v = [for (var k = 0; k < 40; k++) cc.newFp64('v$k')];
  final g = cc.newGp('g');
  final half = cc.newFp64('half');
  cc
    ..li(g, 2)
    ..fcvt_d_l(half, g)
    ..fdiv_d(half, one, half);
  for (var k = 0; k < 40; k++) {
    cc
      ..li(g, k)
      ..fcvt_d_l(v[k], g)
      ..fmul_d(v[k], v[k], half);
  }
  for (var k = 0; k < 40; k++) {
    final r = cc.newFp64('r$k');
    final m = cc.newFp64('m$k');
    cc
      ..fsub_d(m, half, one) // -0.5
      ..fsub_d(m, m, half); // -1.0
    cc.invoke(fns.address('subF64'), _sig([_f64, _f64], _f64))
      ..setArg(0, v[k])
      ..setArg(1, m)
      ..setRet(0, r);
    cc.fmv_d(v[k], r);
  }
  final sum = cc.newFp64('sum');
  cc.fmv_d(sum, one);
  for (var k = 0; k < 40; k++) {
    cc.fadd_d(sum, sum, v[k]);
  }
  cc
    ..ret(sum)
    ..endFunc();
}

/// A stack area of 4800 bytes and spills beyond the 12-bit offsets.
void _largeFrame(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64], _i64));
  final n = cc.newGp('n');
  funcNode.setArg(0, 0, n);
  final stack = cc.newStack(600 * 8, 8);
  final base = cc.newGpPtr('base');
  final i = cc.newGp('i');
  final p = cc.newGpPtr('p');
  final sum = cc.newGp('sum');
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  cc
    ..loadAddressOf(base, stack)
    ..li(i, 0)
    ..bind(l1)
    ..slli(p, i, 3)
    ..add(p, p, base)
    ..sd(i, rv.ptr(p))
    ..addi(i, i, 1)
    ..blt(i, n, l1);
  // 40 values live across the sum loop: spilled beyond 4800 bytes.
  final v = [for (var k = 0; k < 40; k++) cc.newGp('v$k')];
  for (var k = 0; k < 40; k++) {
    cc.li(v[k], k + 1);
  }
  cc
    ..li(i, 0)
    ..li(sum, 0)
    ..bind(l2)
    ..slli(p, i, 3)
    ..add(p, p, base)
    ..ld(p, rv.ptr(p))
    ..add(sum, sum, p)
    ..addi(i, i, 1)
    ..blt(i, n, l2);
  for (var k = 0; k < 40; k++) {
    cc.add(sum, sum, v[k]);
  }
  // The first and the last element of the stack area, directly.
  final t = cc.newGp('t');
  cc
    ..ld(t, stack)
    ..add(sum, sum, t)
    ..ld(t, stack.cloneAdjusted(599 * 8))
    ..sub(sum, sum, t)
    ..addi(sum, sum, 599)
    ..ret(sum)
    ..endFunc();
}

/// A large frame with the frame pointer and stack arguments.
void _largeFrameFp(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig(List.filled(10, _i64), _i64));
  funcNode.frame.setPreservedFP();
  final a = cc.newGp('a');
  final b = cc.newGp('b');
  final c = cc.newGp('c');
  final d = cc.newGp('d');
  funcNode
    ..setArg(0, 0, a)
    ..setArg(1, 0, b)
    ..setArg(8, 0, c)
    ..setArg(9, 0, d);
  final stack = cc.newStack(4000, 16);
  final base = cc.newGpPtr('base');
  final t = cc.newGp('t');
  cc
    ..loadAddressOf(base, stack)
    ..li(t, 4000)
    ..sd(t, rv.ptr(base, 3992))
    ..mul(a, a, b)
    ..add(a, a, c)
    ..add(a, a, d)
    ..ld(t, stack.cloneAdjusted(3992))
    ..add(a, a, t)
    ..ret(a)
    ..endFunc();
}

/// A stack area aligned to 64 bytes (dynamic alignment, which needs the
/// frame pointer): returns its address.
void _dynamicAlignment(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig(List.filled(10, _i64), _i64));
  funcNode.frame.setPreservedFP();
  final stack = cc.newStack(64, 64);
  final base = cc.newGpPtr('base');
  final t = cc.newGp('t');
  cc
    ..loadAddressOf(base, stack)
    ..li(t, 7)
    ..sd(t, rv.ptr(base))
    ..ret(base)
    ..endFunc();
}

/// Dynamic alignment with arguments read from the stack.
void _dynamicAlignmentArgs(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig(List.filled(10, _i64), _i64));
  funcNode.frame.setPreservedFP();
  final x = cc.newGp('x');
  final y = cc.newGp('y');
  funcNode
    ..setArg(8, 0, x)
    ..setArg(9, 0, y);
  final stack = cc.newStack(64, 64);
  final base = cc.newGpPtr('base');
  cc
    ..loadAddressOf(base, stack)
    ..sd(x, rv.ptr(base, 8))
    ..ld(x, rv.ptr(base, 8))
    ..add(x, x, y)
    ..ret(x)
    ..endFunc();
}

/// AMOs and LR/SC with virtual registers.
void _atomics(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_ptr, _i64], _i64));
  final p = cc.newGpPtr('p');
  final x = cc.newGp('x');
  funcNode
    ..setArg(0, 0, p)
    ..setArg(1, 0, x);
  final old = cc.newGp('old');
  final q = cc.newGpPtr('q');
  final w = cc.newGp32('w');
  final s = cc.newGp('s');
  final lRetry = cc.newLabel();
  cc
    ..amoadd_d_aqrl(old, x, rv.ptr(p)) // *p += 2, old = 40
    ..addi(q, p, 8)
    ..bind(lRetry)
    ..lr_w(w, rv.ptr(q)) // w = 5
    ..addiw(s, w, 2)
    ..sc_w(s, s, rv.ptr(q))
    ..bnez(s, lRetry)
    ..add(old, old, w)
    ..ret(old)
    ..endFunc();
}

/// Explicit compressed instructions: their registers are restricted to
/// x8-x15 by the allocator.
void _compressedInstructions(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64, _i64], _i64));
  final a = cc.newGp('a');
  final b = cc.newGp('b');
  funcNode
    ..setArg(0, 0, a)
    ..setArg(1, 0, b);
  final c = cc.newGp('c');
  cc
    ..c_mv(c, b)
    ..c_add(c, a) // a + b
    ..c_addi(c, 3)
    ..c_and(b, b) // b & b
    ..c_add(c, b)
    ..c_sub(c, a)
    ..c_add(c, a)
    ..ret(c)
    ..endFunc();
}

/// Two functions in one compiler (`X86Test_MiscMultiFunc`): the first calls
/// the second by label.
void _miscMultiFunc(rv.RVCompiler cc, RVCallees fns) {
  final f1 = cc.newFunc(_sig([_i64, _i64], _i64));
  final f2 = cc.newFunc(_sig([_i64, _i64], _i64));

  cc.addFuncNode(f1);
  final a = cc.newGp('a');
  final b = cc.newGp('b');
  f1
    ..setArg(0, 0, a)
    ..setArg(1, 0, b);
  cc.invoke(f2.label, _sig([_i64, _i64], _i64))
    ..setArg(0, a)
    ..setArg(1, b)
    ..setRet(0, a);
  cc
    ..ret(a)
    ..endFunc();

  cc.addFuncNode(f2);
  final x = cc.newGp('x');
  final y = cc.newGp('y');
  f2
    ..setArg(0, 0, x)
    ..setArg(1, 0, y);
  cc
    ..add(x, x, y)
    ..ret(x)
    ..endFunc();
}

/// Conversions with static rounding modes.
void _conversions(rv.RVCompiler cc, RVCallees fns) {
  final funcNode = cc.addFunc(_sig([_i64], _i64));
  final x = cc.newGp('x');
  funcNode.setArg(0, 0, x);
  final d = cc.newFp64('d');
  final k = cc.newFp64('k');
  final t = cc.newGp('t');
  final r = cc.newGp('r');
  cc
    ..fcvt_d_l(d, x)
    ..li(t, 5)
    ..fcvt_d_l(k, t)
    ..fmul_d(d, d, k)
    ..li(t, 2)
    ..fcvt_d_l(k, t)
    ..fdiv_d(d, d, k) // x * 2.5
    ..fcvt_l_d(r, d, rv.RVRoundingMode.rtz)
    ..fcvt_l_d(t, d, rv.RVRoundingMode.rdn)
    ..add(r, r, t)
    ..ret(r)
    ..endFunc();
}
