// A32 compiler test cases: functions built with A32Compiler (register
// allocation, calling conventions, prolog/epilog), most of them adapted
// from upstream's AArch64 compiler tests
// (asmjit-testing/tests/asmjit_test_compiler_a64.cpp: GpArgs, ManyRegs,
// Adr, Branch1, Invoke1-3, JumpTable) and the rest specific to A32 (VFP
// registers that overlap, back-filled `float` arguments, 64-bit integers
// in register pairs, stack arguments, conditional execution, recursion).
//
// Upstream has no AArch32 backend, so there are no upstream logs to
// compare with: test/asmjit/a32_compiler_test.dart executes the cases on
// 32-bit ARM hosts (the CI's QEMU linux-arm32 job) and, on every host,
// compares the generated code with test/data/a32_compiler_cases.txt,
// whose instruction encodings tool/gen_a32_compiler_goldens.dart checks
// with llvm-mc.
import 'dart:ffi';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/a32.dart' as a32;
import 'package:ffi/ffi.dart';

import 'upstream_compiler_cases.dart' show CaseFunctions;

/// An A32 compiler test case: [compile] builds the function with the
/// addresses of [CaseFunctions], [run] calls it (on a 32-bit ARM host) and
/// returns what is compared with [expected].
class A32CompilerCase {
  final String name;
  final void Function(A32Compiler cc, CaseFunctions fns) compile;
  final Object? Function(Pointer<Void> fn) run;
  final Object? expected;

  const A32CompilerCase(this.name, this.compile, this.run, this.expected);
}

/// The environment the cases are built for: 32-bit ARM Linux (armhf), the
/// host environment of the CI's linux-arm32 job (16-byte stack alignment,
/// as upstream's `Environment::stack_alignment()` for 32-bit Linux).
const Environment a32CaseEnvironment = Environment(
  arch: Arch.arm,
  platform: TargetPlatform.linux,
  platformABI: PlatformABI.gnu,
  objectFormat: ObjectFormat.jit,
);

// ===========================================================================
// Callees (called through FFI callbacks)
// ===========================================================================

/// `called_fn` of Invoke1.
int _subU32(int x, int y) => (x - y) & 0xFFFFFFFF;

/// `called_fn` of Invoke2/3.
double _subF64(double x, double y) => x - y;

/// `called_fn` of InvokeFloat.
double _mulSubF32(double x, double y) => x * 2 - y;

/// `called_fn` of InvokeStackArgs.
int _weighted6(int a, int b, int c, int d, int e, int f) =>
    a + b * 2 + c * 3 + d * 4 + e * 5 + f * 6;

/// `called_fn` of InvokeMixed.
double _mixed(int a, double b, double c, int d, double e, double f) =>
    a + b * 2 + c * 3 + d * 4 + e * 5 + f * 6;

/// `called_fn` of InvokeInt64.
int _mulAddI64(int a, int b, int c) => a * b + c;

typedef _U32x2N = Uint32 Function(Uint32, Uint32);
typedef _F64x2N = Double Function(Double, Double);
typedef _F32x2N = Float Function(Float, Float);
typedef _I32x6N = Int32 Function(Int32, Int32, Int32, Int32, Int32, Int32);
typedef _MixedN = Double Function(Int32, Double, Float, Int32, Double, Float);
typedef _I64N = Int64 Function(Int64, Int32, Int64);

/// The callees of the cases, by name (`called_fn_*`).
Map<String, int> a32CaseCallees() => {
      'called_fn_u32': Pointer.fromFunction<_U32x2N>(_subU32, 0).address,
      'called_fn_f64': Pointer.fromFunction<_F64x2N>(_subF64, 0.0).address,
      'called_fn_f32': Pointer.fromFunction<_F32x2N>(_mulSubF32, 0.0).address,
      'called_fn_i32x6': Pointer.fromFunction<_I32x6N>(_weighted6, 0).address,
      'called_fn_mixed': Pointer.fromFunction<_MixedN>(_mixed, 0.0).address,
      'called_fn_i64': Pointer.fromFunction<_I64N>(_mulAddI64, 0).address,
    };

// ===========================================================================
// Native signatures of the cases
// ===========================================================================

typedef _I0N = Int32 Function();
typedef _I0D = int Function();
typedef _I2N = Int32 Function(Int32, Int32);
typedef _I2D = int Function(int, int);
typedef _U2N = Uint32 Function(Uint32, Uint32);
typedef _U2D = int Function(int, int);
typedef _D0N = Double Function();
typedef _D0D = double Function();
typedef _D2N = Double Function(Double, Double);
typedef _D2D = double Function(double, double);
typedef _F2N = Float Function(Float, Float);
typedef _F2D = double Function(double, double);
typedef _F0N = Float Function();
typedef _F0D = double Function();
typedef _BranchN = Void Function(Pointer<Uint8>, IntPtr);
typedef _BranchD = void Function(Pointer<Uint8>, int);
typedef _FloatOpN = Float Function(Float, Float, Uint32);
typedef _FloatOpD = double Function(double, double, int);
typedef _MixN = Double Function(Float, Double, Float, Double, Float);
typedef _MixD = double Function(double, double, double, double, double);
typedef _F20N = Float Function(
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float,
    Float);
typedef _F20D = double Function(
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double,
    double);
typedef _D10N = Double Function(Double, Double, Double, Double, Double, Double,
    Double, Double, Double, Double);
typedef _D10D = double Function(double, double, double, double, double, double,
    double, double, double, double);
typedef _I64ArgsN = Int64 Function(Int32, Int64, Int32, Int64);
typedef _I64ArgsD = int Function(int, int, int, int);
typedef _I1N = Int32 Function(Int32);
typedef _I1D = int Function(int);

int _callGpArgs(Pointer<Void> p, int n) {
  // The arguments 1..n of `int f(int...)`; FFI needs a fixed signature, so
  // the function is called through a trampoline signature with 16
  // arguments (the extra ones are ignored by the callee under the AAPCS).
  final f = p
      .cast<
          NativeFunction<
              Int32 Function(
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32,
                  Int32)>>()
      .asFunction<
          int Function(int, int, int, int, int, int, int, int, int, int, int,
              int, int, int, int, int)>();
  return f(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16);
}

// ===========================================================================
// Cases
// ===========================================================================

/// The A32 compiler test cases.
final List<A32CompilerCase> a32CompilerCases = [
  for (var i = 0; i <= 16; i++)
    for (final preserveFp in [true, false])
      A32CompilerCase(
          'GpArgs {NumArgs=$i PreserveFP=${preserveFp ? 'Y' : 'N'}}',
          (cc, fns) => _gpArgs(cc, i, preserveFp),
          (fn) => _callGpArgs(fn, i),
          i * (i + 1) ~/ 2),
  for (var i = 2; i < 64; i++)
    A32CompilerCase(
        'GpRegs {NumRegs=$i}',
        (cc, fns) => _manyRegs(cc, i),
        (fn) => fn.cast<NativeFunction<_I0N>>().asFunction<_I0D>()(),
        (i | 1) * ((i + 1) ~/ 2)),
  for (final n in [8, 16, 24, 31])
    A32CompilerCase(
        'VfpRegs {Type=f64 NumRegs=$n}',
        (cc, fns) => _vfpRegs(cc, n, true),
        (fn) => fn.cast<NativeFunction<_D0N>>().asFunction<_D0D>()(),
        n * (n + 1) / 2),
  for (final n in [8, 16, 24, 31])
    A32CompilerCase(
        'VfpRegs {Type=f32 NumRegs=$n}',
        (cc, fns) => _vfpRegs(cc, n, false),
        (fn) => fn.cast<NativeFunction<_F0N>>().asFunction<_F0D>()(),
        n * (n + 1) / 2),
  A32CompilerCase('Adr', _adr,
      (fn) => fn.cast<NativeFunction<_I0N>>().asFunction<_I0D>()(), 3),
  A32CompilerCase('Branch1', _branch1, (fn) {
    return using((arena) {
      final array = arena<Uint8>(16);
      fn.cast<NativeFunction<_BranchN>>().asFunction<_BranchD>()(array, 16);
      return [for (var i = 0; i < 16; i++) array[i]];
    });
  }, [for (var i = 0; i < 16; i++) i]),
  A32CompilerCase('Invoke1', _invoke1,
      (fn) => fn.cast<NativeFunction<_U2N>>().asFunction<_U2D>()(49, 7), 42),
  for (final (name, swap) in [('Invoke2', false), ('Invoke3', true)])
    A32CompilerCase(
        name,
        (cc, fns) => _invoke23(cc, fns, swap),
        (fn) => fn.cast<NativeFunction<_D2N>>().asFunction<_D2D>()(49, 7),
        swap ? 7.0 - 49.0 : 49.0 - 7.0),
  A32CompilerCase(
      'InvokeFloat',
      _invokeFloat,
      (fn) => fn.cast<NativeFunction<_F2N>>().asFunction<_F2D>()(3, 10),
      // called_fn(y, x) + x = 10 * 2 - 3 + 3.
      20.0),
  A32CompilerCase(
      'InvokeStackArgs',
      _invokeStackArgs,
      (fn) => fn.cast<NativeFunction<_I2N>>().asFunction<_I2D>()(10, 100),
      // a=10 b=2 c=3 d=4 e=100 f=6, then + a.
      10 + 4 + 9 + 16 + 500 + 36 + 10),
  A32CompilerCase(
      'InvokeMixed',
      _invokeMixed,
      (fn) => fn.cast<NativeFunction<_D2N>>().asFunction<_D2D>()(1.5, 2.0),
      // (1, x=1.5, y=2.0 as float, 4, x, 0.5): 1 + 3 + 6 + 16 + 7.5 + 3.
      36.5),
  A32CompilerCase(
      'InvokeInt64',
      _invokeInt64,
      (fn) => fn.cast<NativeFunction<_I2N>>().asFunction<_I2D>()(0x40000000, 6),
      // a = 0x40000000 * 4 (as int64), b = 6, c = -1: a * b + c, low 32
      // bits added to the high ones.
      _foldI64(0x100000000 * 6 - 1)),
  for (final annotated in [false, true])
    A32CompilerCase('JumpTable {${annotated ? 'Annotated' : 'Unknown Target'}}',
        (cc, fns) => _jumpTable(cc, annotated), (fn) {
      final f = fn.cast<NativeFunction<_FloatOpN>>().asFunction<_FloatOpD>();
      return [f(33, 14, 0), f(33, 14, 1), f(10, 6, 2), f(80, 8, 3)];
    }, [47.0, 19.0, 60.0, 10.0]),
  A32CompilerCase(
      'FloatArgsMixed',
      _floatArgsMixed,
      (fn) =>
          fn.cast<NativeFunction<_MixN>>().asFunction<_MixD>()(1, 2, 3, 4, 5),
      55.0),
  A32CompilerCase(
      'FloatArgs {Count=20}',
      _floatArgs20,
      (fn) => fn.cast<NativeFunction<_F20N>>().asFunction<_F20D>()(1, 2, 3, 4,
          5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20),
      // Weighted by the position: sum(i * i).
      2870.0),
  A32CompilerCase(
      'DoubleArgs {Count=10}',
      _doubleArgs10,
      (fn) => fn.cast<NativeFunction<_D10N>>().asFunction<_D10D>()(
          1, 2, 3, 4, 5, 6, 7, 8, 9, 10),
      385.0),
  A32CompilerCase(
      'Int64Args',
      _int64Args,
      (fn) => fn.cast<NativeFunction<_I64ArgsN>>().asFunction<_I64ArgsD>()(
          -5, 0x1FFFFFFFF, 7, 0x200000001),
      0x1FFFFFFFF + 0x200000001 - 5 + 7),
  A32CompilerCase('CondExec', _condExec, (fn) {
    final f = fn.cast<NativeFunction<_I2N>>().asFunction<_I2D>();
    return [f(3, 9), f(9, 3), f(-4, -8), f(5, 5)];
  },
      // max(a, b) * 2 + (a > b ? 1 : 0).
      [18, 19, -7, 10]),
  A32CompilerCase(
      'SpillAcrossCall',
      _spillAcrossCall,
      (fn) => fn.cast<NativeFunction<_U2N>>().asFunction<_U2D>()(100, 1),
      // sum(i + 1 for i < 16) + (100 - 1).
      136 + 99),
  A32CompilerCase('Recursive {Fib}', _fib,
      (fn) => fn.cast<NativeFunction<_I1N>>().asFunction<_I1D>()(15), 610),
  A32CompilerCase(
      'NewStack',
      _newStack,
      (fn) => fn.cast<NativeFunction<_I2N>>().asFunction<_I2D>()(5, 7),
      5 + 7 * 2 + 12 * 3),
  A32CompilerCase('LiteralPool', _literalPool,
      (fn) => fn.cast<NativeFunction<_D0N>>().asFunction<_D0D>()(), 123459.25),
];

/// The 32-bit integer returned for the 64-bit [v]: its low and high halves
/// added (InvokeInt64 returns `lo + hi`).
int _foldI64(int v) =>
    ((v & 0xFFFFFFFF) + ((v >> 32) & 0xFFFFFFFF)).toSigned(32);

/// `A64Test_GpArgs`.
void _gpArgs(A32Compiler cc, int argCount, bool preserveFp) {
  final signature = FuncSignature()..setRet(TypeId.int32);
  for (var i = 0; i < argCount; i++) {
    signature.addArg(TypeId.int32);
  }

  final funcNode = cc.addFunc(signature);
  if (preserveFp) funcNode.frame.setPreservedFP();

  A32Gp sum;
  if (argCount != 0) {
    sum = cc.newGp32('i0');
    funcNode.setArg(0, 0, sum);
    for (var i = 1; i < argCount; i++) {
      final iReg = cc.newGp32('i$i');
      funcNode.setArg(i, 0, iReg);
      cc.add(sum, sum, iReg);
    }
  } else {
    sum = cc.newGp32('i');
    cc.mov(sum, 0);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

/// `A64Test_ManyRegs`.
void _manyRegs(A32Compiler cc, int regCount) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  final regs = <A32Gp>[];
  for (var i = 0; i < regCount; i++) {
    regs.add(cc.newGp32('reg$i'));
    cc.mov(regs[i], i + 1);
  }

  final sum = cc.newGp32('sum');
  cc.mov(sum, 0);

  for (var i = 0; i < regCount; i++) {
    cc.add(sum, sum, regs[i]);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

/// [regCount] `double` (or `float`) registers live at the same time (the
/// VFP version of ManyRegs): more than 16 spill.
void _vfpRegs(A32Compiler cc, int regCount, bool f64) {
  final dt = f64 ? A32DataType.f64 : A32DataType.f32;
  cc.addFunc(FuncSignature.build([], f64 ? TypeId.float64 : TypeId.float32));

  final regs = <A32Vec>[];
  for (var i = 0; i < regCount; i++) {
    regs.add(f64 ? cc.newVecD('v$i') : cc.newVecS('v$i'));
    cc.vmov(dt, regs[i], (i + 1).toDouble());
  }

  final sum = f64 ? cc.newVecD('sum') : cc.newVecS('sum');
  cc.vmov(dt, sum, regs[0]);
  for (var i = 1; i < regCount; i++) {
    cc.vadd(dt, sum, sum, regs[i]);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

/// `A64Test_Adr`.
void _adr(A32Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  final addr = cc.newGpPtr('addr');
  final val = cc.newGp32('val');
  final lTable = cc.newLabel();

  cc
    ..adr(addr, lTable)
    ..ldr(val, a32.ptr(addr, 8))
    ..ret(val)
    ..endFunc();

  cc.bind(lTable);
  for (var i = 1; i <= 5; i++) {
    cc.embedData([i, 0, 0, 0], typeSize: 4);
  }
}

/// `A64Test_Branch1`.
void _branch1(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));

  final p = cc.newGpPtr('p');
  final count = cc.newGpPtr('count');
  final i = cc.newGpPtr('i');
  final l = cc.newLabel();

  funcNode.setArg(0, 0, p);
  funcNode.setArg(1, 0, count);

  cc
    ..mov(i, 0)
    ..bind(l)
    ..strb(i, a32.ptrIndex(p, i))
    ..add(i, i, 1)
    ..cmp(i, count)
    ..b(A32Cond.ne, l)
    ..endFunc();
}

/// `A64Test_Invoke1`.
void _invoke1(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.uint32, TypeId.uint32], TypeId.uint32));

  final x = cc.newGp32('x');
  final y = cc.newGp32('y');
  final r = cc.newGp32('r');
  final fn = cc.newGpPtr('fn');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc.movImm32(fn, fns.address('called_fn_u32'));

  cc.invoke(
      fn, FuncSignature.build([TypeId.uint32, TypeId.uint32], TypeId.uint32))
    ..setArg(0, x)
    ..setArg(1, y)
    ..setRet(0, r);

  cc
    ..ret(r)
    ..endFunc();
}

/// `A64Test_Invoke2` and, with [swap], `A64Test_Invoke3`.
void _invoke23(A32Compiler cc, CaseFunctions fns, bool swap) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.float64));

  final x = cc.newVecD('x');
  final y = cc.newVecD('y');
  final r = cc.newVecD('r');
  final fn = cc.newGpPtr('fn');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc.movImm32(fn, fns.address('called_fn_f64'));

  cc.invoke(
      fn, FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.float64))
    ..setArg(0, swap ? y : x)
    ..setArg(1, swap ? x : y)
    ..setRet(0, r);

  cc
    ..ret(r)
    ..endFunc();
}

/// `float f(float x, float y) { return called_fn(y, x) + x; }`: the second
/// `float` argument of the call is passed in `s1` (the high half of `d0`).
void _invokeFloat(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.float32, TypeId.float32], TypeId.float32));

  final x = cc.newVecS('x');
  final y = cc.newVecS('y');
  final r = cc.newVecS('r');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc.invoke(fns.address('called_fn_f32'),
      FuncSignature.build([TypeId.float32, TypeId.float32], TypeId.float32))
    ..setArg(0, y)
    ..setArg(1, x)
    ..setRet(0, r);

  cc
    ..vadd(A32DataType.f32, r, r, x)
    ..ret(r)
    ..endFunc();
}

/// `int f(int x, int y) { return called_fn(x, 2, 3, 4, y, 6) + x; }`: two
/// arguments on the stack, immediates materialized by the allocator.
void _invokeStackArgs(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));

  final x = cc.newGp32('x');
  final y = cc.newGp32('y');
  final r = cc.newGp32('r');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc.invoke(
      fns.address('called_fn_i32x6'),
      FuncSignature.build([
        TypeId.int32,
        TypeId.int32,
        TypeId.int32,
        TypeId.int32,
        TypeId.int32,
        TypeId.int32
      ], TypeId.int32))
    ..setArg(0, x)
    ..setArg(1, Imm(2))
    ..setArg(2, Imm(3))
    ..setArg(3, Imm(4))
    ..setArg(4, y)
    ..setArg(5, Imm(6))
    ..setRet(0, r);

  cc
    ..add(r, r, x)
    ..ret(r)
    ..endFunc();
}

/// `double f(double x, double y)`: calls `called_fn(int, double, float,
/// int, double, float)` with `(1, x, (float)y, 4, x, 0.5f)`.
void _invokeMixed(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.float64));

  final x = cc.newVecD('x');
  final y = cc.newVecD('y');
  final yf = cc.newVecS('yf');
  final half = cc.newVecS('half');
  final r = cc.newVecD('r');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc
    ..vcvt(A32DataType.f32, A32DataType.f64, yf, y)
    ..vmov(A32DataType.f32, half, 0.5);

  cc.invoke(
      fns.address('called_fn_mixed'),
      FuncSignature.build([
        TypeId.int32,
        TypeId.float64,
        TypeId.float32,
        TypeId.int32,
        TypeId.float64,
        TypeId.float32
      ], TypeId.float64))
    ..setArg(0, Imm(1))
    ..setArg(1, x)
    ..setArg(2, yf)
    ..setArg(3, Imm(4))
    ..setArg(4, x)
    ..setArg(5, half)
    ..setRet(0, r);

  cc
    ..ret(r)
    ..endFunc();
}

/// `int f(int x, int y)`: calls `int64_t called_fn(int64_t a, int b,
/// int64_t c)` with `(x * 4, y, -1)` (`a` in `r0:r1`, `b` in `r2`, `c` on
/// the stack) and returns the sum of the two halves of the result.
void _invokeInt64(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));

  final x = cc.newGp32('x');
  final y = cc.newGp32('y');
  final aLo = cc.newGp32('a_lo');
  final aHi = cc.newGp32('a_hi');
  final cLo = cc.newGp32('c_lo');
  final cHi = cc.newGp32('c_hi');
  final rLo = cc.newGp32('r_lo');
  final rHi = cc.newGp32('r_hi');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc
    ..lsl(aLo, x, 2)
    ..asr(aHi, x, 30)
    ..mvn(cLo, 0)
    ..mvn(cHi, 0);

  cc.invoke(
      fns.address('called_fn_i64'),
      FuncSignature.build(
          [TypeId.int64, TypeId.int32, TypeId.int64], TypeId.int64))
    ..setArgValue(0, 0, aLo)
    ..setArgValue(0, 1, aHi)
    ..setArg(1, y)
    ..setArgValue(2, 0, cLo)
    ..setArgValue(2, 1, cHi)
    ..setRet(0, rLo)
    ..setRet(1, rHi);

  cc
    ..add(rLo, rLo, rHi)
    ..ret(rLo)
    ..endFunc();
}

/// `A64Test_JumpTable`: `adr`, a load of the offset and `bx`.
void _jumpTable(A32Compiler cc, bool annotated) {
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.float32, TypeId.float32, TypeId.uint32], TypeId.float32));

  final a = cc.newVecS('a');
  final b = cc.newVecS('b');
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
    ..adr(target, lTable)
    ..ldr(offset, a32.ptrIndex(target, op, amount: 2))
    ..add(target, target, offset);

  // JumpAnnotation allows to annotate all possible jump targets of
  // instructions where it cannot be deduced from operands.
  if (annotated) {
    final annotation = cc.newJumpAnnotation()
      ..addLabel(lAdd)
      ..addLabel(lSub)
      ..addLabel(lMul)
      ..addLabel(lDiv);
    cc.bx(target, annotation);
  } else {
    cc.bx(target);
  }

  const f32 = A32DataType.f32;
  cc
    ..bind(lAdd)
    ..vadd(f32, a, a, b)
    ..b(lEnd)
    ..bind(lSub)
    ..vsub(f32, a, a, b)
    ..b(lEnd)
    ..bind(lMul)
    ..vmul(f32, a, a, b)
    ..b(lEnd)
    ..bind(lDiv)
    ..vdiv(f32, a, a, b)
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

/// `double f(float a, double b, float c, double d, float e)`: `a` in `s0`,
/// `b` in `d1`, `c` in `s1` (back-filled), `d` in `d2`, `e` in `s6`;
/// returns `a + 2b + 3c + 4d + 5e`.
void _floatArgsMixed(A32Compiler cc, CaseFunctions fns) {
  final types = [
    TypeId.float32,
    TypeId.float64,
    TypeId.float32,
    TypeId.float64,
    TypeId.float32
  ];
  final funcNode = cc.addFunc(FuncSignature.build(types, TypeId.float64));
  const f64 = A32DataType.f64;

  final sum = cc.newVecD('sum');
  final k = cc.newVecD('k');
  final t = cc.newVecD('t');
  for (var i = 0; i < types.length; i++) {
    final A32Vec v;
    if (types[i] == TypeId.float32) {
      v = cc.newVecS('a$i');
      funcNode.setArg(i, 0, v);
      cc.vcvt(f64, A32DataType.f32, t, v);
    } else {
      v = cc.newVecD('a$i');
      funcNode.setArg(i, 0, v);
      cc.vmov(f64, t, v);
    }
    cc.vmov(f64, k, (i + 1).toDouble());
    // VFP has no immediate 0.0: the first product initializes the sum.
    i == 0 ? cc.vmul(f64, sum, t, k) : cc.vmla(f64, sum, t, k);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

/// `float f(float a0, ..., float a19)`: 16 in `s0`-`s15`, 4 on the stack;
/// returns `sum((i + 1) * a_i)`.
void _floatArgs20(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build(List.filled(20, TypeId.float32), TypeId.float32));
  const f32 = A32DataType.f32;

  final sum = cc.newVecS('sum');
  final k = cc.newVecS('k');
  for (var i = 0; i < 20; i++) {
    final v = cc.newVecS('a$i');
    funcNode.setArg(i, 0, v);
    cc.vmov(f32, k, (i + 1).toDouble());
    i == 0 ? cc.vmul(f32, sum, v, k) : cc.vmla(f32, sum, v, k);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

/// `double f(double a0, ..., double a9)`: 8 in `d0`-`d7`, 2 on the stack;
/// returns `sum((i + 1) * a_i)`.
void _doubleArgs10(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build(List.filled(10, TypeId.float64), TypeId.float64));
  const f64 = A32DataType.f64;

  final sum = cc.newVecD('sum');
  final k = cc.newVecD('k');
  for (var i = 0; i < 10; i++) {
    final v = cc.newVecD('a$i');
    funcNode.setArg(i, 0, v);
    cc.vmov(f64, k, (i + 1).toDouble());
    i == 0 ? cc.vmul(f64, sum, v, k) : cc.vmla(f64, sum, v, k);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

/// `int64_t f(int a, int64_t b, int c, int64_t d)`: `a` in `r0`, `b` in
/// `r2:r3`, `c` and `d` on the stack (`d` 8-byte aligned); returns `a + b
/// + c + d` in `r0:r1`.
void _int64Args(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int64, TypeId.int32, TypeId.int64], TypeId.int64));

  final a = cc.newGp32('a');
  final bLo = cc.newGp32('b_lo');
  final bHi = cc.newGp32('b_hi');
  final c = cc.newGp32('c');
  final dLo = cc.newGp32('d_lo');
  final dHi = cc.newGp32('d_hi');
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, bLo);
  funcNode.setArg(1, 1, bHi);
  funcNode.setArg(2, 0, c);
  funcNode.setArg(3, 0, dLo);
  funcNode.setArg(3, 1, dHi);

  cc
    ..adds(bLo, bLo, dLo)
    ..adc(bHi, bHi, dHi)
    ..adds(bLo, bLo, a)
    ..adc(bHi, bHi, a, a32.asr(31))
    ..adds(bLo, bLo, c)
    ..adc(bHi, bHi, c, a32.asr(31))
    ..ret(bLo, bHi)
    ..endFunc();
}

/// `int f(int a, int b) { return max(a, b) * 2 + (a > b); }` with
/// conditionally executed instructions.
void _condExec(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));

  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final r = cc.newGp32('r');
  final g = cc.newGp32('g');
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);

  cc
    ..mov(r, a)
    ..mov(g, 0)
    ..cmp(a, b)
    ..mov(A32Cond.lt, r, b)
    ..mov(A32Cond.gt, g, 1)
    ..add(r, g, r, a32.lsl(1))
    ..ret(r)
    ..endFunc();
}

/// `unsigned f(unsigned x, unsigned y)`: 16 values live across a call
/// (more than the callee-saved registers); returns their sum plus
/// `called_fn(x, y)`.
void _spillAcrossCall(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.uint32, TypeId.uint32], TypeId.uint32));

  final x = cc.newGp32('x');
  final y = cc.newGp32('y');
  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  final regs = <A32Gp>[];
  for (var i = 0; i < 16; i++) {
    regs.add(cc.newGp32('v$i'));
    cc.mov(regs[i], i + 1);
  }

  final r = cc.newGp32('r');
  cc.invoke(fns.address('called_fn_u32'),
      FuncSignature.build([TypeId.uint32, TypeId.uint32], TypeId.uint32))
    ..setArg(0, x)
    ..setArg(1, y)
    ..setRet(0, r);

  for (final v in regs) {
    cc.add(r, r, v);
  }
  cc
    ..ret(r)
    ..endFunc();
}

/// `int fib(int n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }`: calls
/// to the function's own label (`bl`).
void _fib(A32Compiler cc, CaseFunctions fns) {
  final signature = FuncSignature.build([TypeId.int32], TypeId.int32);
  final funcNode = cc.addFunc(signature);

  final n = cc.newGp32('n');
  final t = cc.newGp32('t');
  final r1 = cc.newGp32('r1');
  final r2 = cc.newGp32('r2');
  final lRec = cc.newLabel();
  funcNode.setArg(0, 0, n);

  cc
    ..cmp(n, 2)
    ..b(A32Cond.ge, lRec)
    ..ret(n)
    ..bind(lRec)
    ..sub(t, n, 1);
  cc.invoke(funcNode.label, signature)
    ..setArg(0, t)
    ..setRet(0, r1);
  cc.sub(t, n, 2);
  cc.invoke(funcNode.label, signature)
    ..setArg(0, t)
    ..setRet(0, r2);
  cc
    ..add(r1, r1, r2)
    ..ret(r1)
    ..endFunc();
}

/// `int f(int a, int b)`: a 12-byte stack area (`new_stack()`) holding `a`,
/// `b * 2` and 12; returns `[0] + [1] + [2] * 3`.
void _newStack(A32Compiler cc, CaseFunctions fns) {
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));

  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final t = cc.newGp32('t');
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);

  final stack = cc.newStack(12, 4, 'area');
  A32Mem at(int offset) =>
      A32Mem.raw(base: stack.base, offset: offset, regHome: true);

  cc
    ..str(a, at(0))
    ..add(b, b, b)
    ..str(b, at(4))
    ..mov(t, 12)
    ..str(t, at(8))
    ..ldr(a, at(0))
    ..ldr(b, at(4))
    ..ldr(t, at(8))
    ..add(a, a, b)
    ..add(t, t, t, a32.lsl(1))
    ..add(a, a, t)
    ..ret(a)
    ..endFunc();
}

/// `double f()`: a `double` and an integer from the local constant pool
/// (`vldr`, `ldr` relative to PC); returns `3.25 + 123456`.
void _literalPool(A32Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.float64));

  final d = cc.newVecD('d');
  final i = cc.newGp32('i');
  final s = cc.newVecS('s');
  final t = cc.newVecD('t');
  const f64 = A32DataType.f64;

  cc
    ..vldrLiteral(d, 3.25)
    ..ldrLiteral(i, 123456)
    ..vmov(s, i)
    ..vcvt(f64, A32DataType.s32, t, s)
    ..vadd(f64, d, d, t)
    ..ret(d)
    ..endFunc();
}
