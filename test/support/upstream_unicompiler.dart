// Port of asmjit-testing/tests/asmjit_test_unicompiler.cpp: the JIT context,
// the function builders (`create_func_xxx`), the runners (`test_vecop_xxx`),
// `test_simd_ops<kVecWidth>()`, `test_gp_ops()` and the CPU feature profiles
// of `test_x86_ops()` / `test_a64_ops()`.
//
// Each upstream "Testing ..." section is a Dart test; failures are collected
// (upstream's EXPECT continues after a failure) and reported at the end of the
// section with the inputs, the expected and observed vectors and the code.
import 'dart:ffi';
import 'dart:io' show Platform, stderr;
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:ffi/ffi.dart' as pkgffi;

import 'upstream_unicompiler_data.dart';
import 'upstream_unicompiler_meta.dart';
import 'upstream_unicompiler_refs.dart';

export 'upstream_unicompiler_data.dart';
export 'upstream_unicompiler_refs.dart';

int byteWidthFromVecWidth(VecWidth vw) => 16 << vw.id;

/// `ASMJIT_ARCH_BITS`.
final int _archBits = sizeOf<IntPtr>() * 8;

/// `UJIT_UC_TRACE=1` prints each compiled SIMD function (op, variation and
/// machine code) before it runs, to locate a crashing one.
final bool _traceEnabled = Platform.environment['UJIT_UC_TRACE'] == '1';

void _trace(Enum op, int variation, String code) {
  if (_traceEnabled) stderr.writeln('${op.name} v$variation $code');
}

// ujit::UniCompiler - Tests - JIT Function Prototypes
// ===================================================

typedef _CondRRN = Uint32 Function(Int32, Int32);
typedef _CondRRD = int Function(int, int);
typedef _CondRIN = Uint32 Function(Int32);
typedef _CondRID = int Function(int);
typedef _MN = Void Function(Pointer<Uint8>);
typedef _MD = void Function(Pointer<Uint8>);
typedef _RMN = UintPtr Function(UintPtr, Pointer<Uint8>);
typedef _RMD = int Function(int, Pointer<Uint8>);
typedef _MRN = Void Function(Pointer<Uint8>, UintPtr);
typedef _MRD = void Function(Pointer<Uint8>, int);
typedef _RRN = Uint32 Function(Uint32);
typedef _RRD = int Function(int);
typedef _RRRN = Uint32 Function(Uint32, Uint32);
typedef _RRRD = int Function(int, int);
typedef _VVN = Void Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _VVD = void Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _VVVN = Void Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>);
typedef _VVVD = void Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>);
typedef _VVVVN = Void Function(
    Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>);
typedef _VVVVD = void Function(
    Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>);

// ujit::UniCompiler - Tests - JIT Context for Testing
// ===================================================

final class JitContext {
  final JitRuntime rt = JitRuntime();
  CpuFeatures features;

  /// `StringLogger logger`: the code of the last function, logged by the
  /// assembler the compiler is serialized to.
  final StringLogger logger = StringLogger();

  late CodeHolder code;
  late BaseCompiler cc;
  late bool _isA64;

  /// Failures of the current section (upstream's EXPECT does not stop).
  final List<String> failures = [];

  /// Whether the SIMD functions are executed. A context that does not
  /// execute only compiles them, for x86-64 on any host, so that both
  /// validations check the code of CPU profiles the host does not have (the
  /// port's addition: no local machine has AVX-512).
  final bool execute;

  /// The environment of a context that does not execute (x64 SysV by
  /// default).
  final Environment? env;

  JitContext(this.features, {this.execute = true, this.env});

  void prepare() {
    code = CodeHolder(
        env: execute ? rt.environment : (env ?? Environment.x64SysV()));
    logger.clear();
    code.setLogger(logger);
    _isA64 = code.env.arch == Arch.aarch64;
    cc = _isA64
        ? A64Compiler(env: code.env, labelManager: code.labelManager)
        : X86Compiler(env: code.env, labelManager: code.labelManager);
    cc.diagnosticOptions |= DiagnosticOptions.kRAAnnotate |
        DiagnosticOptions.kValidateAssembler |
        DiagnosticOptions.kValidateIntermediate;
  }

  /// `UniCompiler uc(&ctx.cc, ctx.features, ctx.cpu_hints)`.
  UniCompiler newUniCompiler() => UniCompiler(cc, features: features);

  JitFunction finish() {
    cc.finalize();
    cc.serializeToAssembler(_isA64 ? A64Assembler(code) : X86Assembler(code));
    return rt.add(code);
  }

  /// `logger_content()`.
  String loggerContent() => logger.data();

  void expect(bool condition, String Function() message) {
    if (!condition) failures.add(message());
  }

  void expectEq(int observed, int expected, [String what = '']) {
    if (observed != expected) {
      failures.add('$what: observed $observed (0x${_hex(observed)}), '
          'expected $expected (0x${_hex(expected)})');
    }
  }

  void dispose() => rt.dispose();
}

String _hex(int v) => BigInt.from(v).toUnsigned(64).toRadixString(16);

/// `mem_ptr(ptr)`.
BaseMem memPtr(BaseReg ptr) =>
    ptr is A64Gp ? A64Mem.baseOffset(ptr, 0) : X86Mem.baseDisp(ptr, 0);

/// `v_loaduvec()`: `emit_vm(UniOpVM::kLoadN_U32, dst, src, Alignment(1))`.
void _vLoaduvec(UniCompiler uc, BaseReg dst, BaseMem src) =>
    uc.emitVM(UniOpVM.loadNU32, dst, src, alignment: Alignment.byte1);

/// `v_storeuvec()`: `emit_mv(UniOpMV::kStoreN_U32, dst, src, Alignment(1))`.
void _vStoreuvec(UniCompiler uc, BaseMem dst, BaseReg src) =>
    uc.emitMV(UniOpMV.storeNU32, dst, src, alignment: Alignment.byte1);

/// `v_zero_i()`: `v_xor_i32(dst, dst, dst)`.
void _vZeroI(UniCompiler uc, BaseReg dst) =>
    uc.emit3v(UniOpVVV.xorU32, dst, dst, dst);

// ujit::UniCompiler - Tests - Conditional Operations - Functions
// ==============================================================

JitFunction createFuncCondRR(
    JitContext ctx, UniOpCond op, int condCode, int variation) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(VecWidth.k128);

  uc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32], TypeId.uint32, CallConvId.cdecl));

  final a = uc.newGp32('a');
  final b = uc.newGp32('b');
  final result = uc.newGp32('result');

  uc.setArg(0, a);
  uc.setArg(1, b);

  switch (variation) {
    case 0:
      // Test a conditional branch based on the given condition.
      final done = uc.newLabel();
      uc.emitMov(result, const Imm(1));
      uc.emitJIf(done, UniCondition(op, condCode, a, b));
      uc.emitMov(result, const Imm(0));
      uc.bind(done);

    case 1:
      // Test a cmov functionality.
      final trueValue = uc.newGp32('true_value');
      uc.emitMov(result, const Imm(0));
      uc.emitMov(trueValue, const Imm(1));
      uc.emitCmov(result, trueValue, UniCondition(op, condCode, a, b));

    case 2:
      // Test a select functionality.
      final falseValue = uc.newGp32('false_value');
      final trueValue = uc.newGp32('true_value');
      uc.emitMov(falseValue, const Imm(0));
      uc.emitMov(trueValue, const Imm(1));
      uc.emitSelect(
          result, trueValue, falseValue, UniCondition(op, condCode, a, b));
  }

  uc.ret([result]);
  uc.endFunc();

  return ctx.finish();
}

JitFunction createFuncCondRI(
    JitContext ctx, UniOpCond op, int condCode, Imm bImm) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(VecWidth.k128);

  uc.addFunc(
      FuncSignature.build([TypeId.int32], TypeId.uint32, CallConvId.cdecl));

  final a = uc.newGp32('a');
  final result = uc.newGp32('result');
  final done = uc.newLabel();

  uc.setArg(0, a);
  uc.emitMov(result, const Imm(1));
  uc.emitJIf(done, UniCondition(op, condCode, a, bImm));
  uc.emitMov(result, const Imm(0));
  uc.bind(done);
  uc.ret([result]);

  uc.endFunc();
  return ctx.finish();
}

// ujit::UniCompiler - Tests - Conditional Operations - Runner
// ===========================================================

void testConditionalOp(
    JitContext ctx, UniOpCond op, int condCode, int a, int b, bool expected) {
  for (var variation = 0; variation < 3; variation++) {
    final fnRR = createFuncCondRR(ctx, op, condCode, variation);
    final codeRR = ctx.loggerContent();
    final fnRI = createFuncCondRI(ctx, op, condCode, Imm(b));
    final codeRI = ctx.loggerContent();

    final observedRR = fnRR.pointer
        .cast<NativeFunction<_CondRRN>>()
        .asFunction<_CondRRD>()(a, b);
    ctx.expect(
        observedRR == (expected ? 1 : 0),
        () => 'Operation failed (RR): ${op.name} cond=$condCode '
            'variation=$variation\n'
            '      Input #1: $a\n'
            '      Input #2: $b\n'
            '      Expected: ${expected ? 1 : 0}\n'
            '      Observed: $observedRR\n'
            'Assembly:\n$codeRR');

    final observedRI =
        fnRI.pointer.cast<NativeFunction<_CondRIN>>().asFunction<_CondRID>()(a);
    ctx.expect(
        observedRI == (expected ? 1 : 0),
        () => 'Operation failed (RI): ${op.name} cond=$condCode\n'
            '      Input #1: $a\n'
            '      Input #2: $b\n'
            '      Expected: ${expected ? 1 : 0}\n'
            '      Observed: $observedRI\n'
            'Assembly:\n$codeRI');

    ctx.rt.reset();
  }
}

/// `int32_t(x)` of a uint32 literal.
int _i32(int x) => x.toSigned(32);

void testCondOps(JitContext ctx) {
  void t(UniOpCond op, int cond, int a, int b, bool expected) =>
      testConditionalOp(ctx, op, cond, a, b, expected);
  const cmp = UniOpCond.compare;
  const tst = UniOpCond.test;
  const bt = UniOpCond.bitTest;
  const and = UniOpCond.assignAnd;
  const or = UniOpCond.assignOr;
  const xor = UniOpCond.assignXor;
  const add = UniOpCond.assignAdd;
  const sub = UniOpCond.assignSub;
  const shr = UniOpCond.assignShr;

  t(cmp, CondCode.kEqual, 0, 0, true);
  t(cmp, CondCode.kEqual, 1, 1, true);
  t(cmp, CondCode.kEqual, 1, 2, false);
  t(cmp, CondCode.kEqual, 100, 31, false);

  t(cmp, CondCode.kNotEqual, 0, 0, false);
  t(cmp, CondCode.kNotEqual, 1, 1, false);
  t(cmp, CondCode.kNotEqual, 1, 2, true);
  t(cmp, CondCode.kNotEqual, 100, 31, true);

  t(cmp, CondCode.kUnsignedGT, 0, 0, false);
  t(cmp, CondCode.kUnsignedGT, 1, 0, true);
  t(cmp, CondCode.kUnsignedGT, 111111, 0, true);
  t(cmp, CondCode.kUnsignedGT, 111111, 222, true);
  t(cmp, CondCode.kUnsignedGT, 222, 111111, false);
  t(cmp, CondCode.kUnsignedGT, 222, 111, true);

  t(cmp, CondCode.kUnsignedGE, 0, 0, true);
  t(cmp, CondCode.kUnsignedGE, 1, 0, true);
  t(cmp, CondCode.kUnsignedGE, 111111, 0, true);
  t(cmp, CondCode.kUnsignedGE, 111111, 111111, true);
  t(cmp, CondCode.kUnsignedGE, 111111, 222, true);
  t(cmp, CondCode.kUnsignedGE, 222, 111111, false);

  t(cmp, CondCode.kUnsignedLT, 0, 0, false);
  t(cmp, CondCode.kUnsignedLT, 1, 0, false);
  t(cmp, CondCode.kUnsignedLT, 0, 1, true);
  t(cmp, CondCode.kUnsignedLT, 111111, 0, false);
  t(cmp, CondCode.kUnsignedLT, 111111, 222, false);
  t(cmp, CondCode.kUnsignedLT, 222, 111111, true);
  t(cmp, CondCode.kUnsignedLT, 222, 111, false);

  t(cmp, CondCode.kUnsignedLE, 0, 0, true);
  t(cmp, CondCode.kUnsignedLE, 1, 0, false);
  t(cmp, CondCode.kUnsignedLE, 0, 1, true);
  t(cmp, CondCode.kUnsignedLE, 111111, 0, false);
  t(cmp, CondCode.kUnsignedLE, 111111, 222, false);
  t(cmp, CondCode.kUnsignedLE, 222, 111111, true);
  t(cmp, CondCode.kUnsignedLE, 22222, 22222, true);

  t(cmp, CondCode.kSignedGT, 0, 0, false);
  t(cmp, CondCode.kSignedGT, 1, 0, true);
  t(cmp, CondCode.kSignedGT, 111111, 0, true);
  t(cmp, CondCode.kSignedGT, 111111, -222, true);
  t(cmp, CondCode.kSignedGT, -222, 111111, false);
  t(cmp, CondCode.kSignedGT, -222, -111, false);
  t(cmp, CondCode.kSignedGT, -111, -1, false);

  t(cmp, CondCode.kSignedGE, 0, 0, true);
  t(cmp, CondCode.kSignedGE, 1, 0, true);
  t(cmp, CondCode.kSignedGE, 111111, 0, true);
  t(cmp, CondCode.kSignedGE, 111111, 111111, true);
  t(cmp, CondCode.kSignedGE, 111111, -222, true);
  t(cmp, CondCode.kSignedGE, -222, 111111, false);
  t(cmp, CondCode.kSignedGE, -111, -1, false);
  t(cmp, CondCode.kSignedGE, -111, -111, true);

  t(cmp, CondCode.kSignedLT, 0, 0, false);
  t(cmp, CondCode.kSignedLT, 1, 0, false);
  t(cmp, CondCode.kSignedLT, 111111, 0, false);
  t(cmp, CondCode.kSignedLT, 111111, -222, false);
  t(cmp, CondCode.kSignedLT, -222, 111111, true);
  t(cmp, CondCode.kSignedLT, -222, -111, true);
  t(cmp, CondCode.kSignedLT, -111, -1, true);
  t(cmp, CondCode.kSignedLT, -1, -1, false);

  t(cmp, CondCode.kSignedLE, 0, 0, true);
  t(cmp, CondCode.kSignedLE, 1, 0, false);
  t(cmp, CondCode.kSignedLE, 111111, 0, false);
  t(cmp, CondCode.kSignedLE, 111111, -222, false);
  t(cmp, CondCode.kSignedLE, -222, 111111, true);
  t(cmp, CondCode.kSignedLE, -222, -111, true);
  t(cmp, CondCode.kSignedLE, -111, -1, true);
  t(cmp, CondCode.kSignedLE, -1, -1, true);

  t(tst, CondCode.kZero, 0, 0, true);
  t(tst, CondCode.kZero, 1, 0, true);
  t(tst, CondCode.kZero, 111111, 0, true);
  t(tst, CondCode.kZero, 111111, -222, false);
  t(tst, CondCode.kZero, -222, 111111, false);

  t(tst, CondCode.kNotZero, 0, 0, false);
  t(tst, CondCode.kNotZero, 1, 0, false);
  t(tst, CondCode.kNotZero, 111111, 0, false);
  t(tst, CondCode.kNotZero, 111111, -222, true);
  t(tst, CondCode.kNotZero, -222, 111111, true);

  t(bt, CondCode.kBTZero, _i32(0x0), 0, true);
  t(bt, CondCode.kBTZero, _i32(0x1), 0, false);
  t(bt, CondCode.kBTZero, _i32(0xFF), 7, false);
  t(bt, CondCode.kBTZero, _i32(0xFF), 9, true);
  t(bt, CondCode.kBTZero, _i32(0xFFFFFFFF), 31, false);
  t(bt, CondCode.kBTZero, _i32(0x7FFFFFFF), 31, true);

  t(bt, CondCode.kBTNotZero, _i32(0x0), 0, false);
  t(bt, CondCode.kBTNotZero, _i32(0x1), 0, true);
  t(bt, CondCode.kBTNotZero, _i32(0xFF), 7, true);
  t(bt, CondCode.kBTNotZero, _i32(0xFF), 9, false);
  t(bt, CondCode.kBTNotZero, _i32(0xFFFFFFFF), 31, true);
  t(bt, CondCode.kBTNotZero, _i32(0x7FFFFFFF), 31, false);

  t(and, CondCode.kZero, _i32(0x00000000), _i32(0x00000000), true);
  t(and, CondCode.kZero, _i32(0x00000001), _i32(0x00000000), true);
  t(and, CondCode.kZero, _i32(0x000000FF), _i32(0x00000000), true);
  t(and, CondCode.kZero, _i32(0x000000FF), _i32(0x000000FF), false);
  t(and, CondCode.kZero, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(and, CondCode.kZero, _i32(0x7FFFFFFF), _i32(0x80000000), true);

  t(and, CondCode.kNotZero, _i32(0x00000000), _i32(0x00000000), false);
  t(and, CondCode.kNotZero, _i32(0x00000001), _i32(0x00000000), false);
  t(and, CondCode.kNotZero, _i32(0x000000FF), _i32(0x00000000), false);
  t(and, CondCode.kNotZero, _i32(0x000000FF), _i32(0x000000FF), true);
  t(and, CondCode.kNotZero, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(and, CondCode.kNotZero, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(or, CondCode.kZero, _i32(0x00000000), _i32(0x00000000), true);
  t(or, CondCode.kZero, _i32(0x00000001), _i32(0x00000000), false);
  t(or, CondCode.kZero, _i32(0x000000FF), _i32(0x00000000), false);
  t(or, CondCode.kZero, _i32(0x000000FF), _i32(0x000000FF), false);
  t(or, CondCode.kZero, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(or, CondCode.kZero, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(or, CondCode.kNotZero, _i32(0x00000000), _i32(0x00000000), false);
  t(or, CondCode.kNotZero, _i32(0x00000001), _i32(0x00000000), true);
  t(or, CondCode.kNotZero, _i32(0x000000FF), _i32(0x00000000), true);
  t(or, CondCode.kNotZero, _i32(0x000000FF), _i32(0x000000FF), true);
  t(or, CondCode.kNotZero, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(or, CondCode.kNotZero, _i32(0x7FFFFFFF), _i32(0x80000000), true);

  t(xor, CondCode.kZero, _i32(0x00000000), _i32(0x00000000), true);
  t(xor, CondCode.kZero, _i32(0x00000001), _i32(0x00000000), false);
  t(xor, CondCode.kZero, _i32(0x000000FF), _i32(0x00000000), false);
  t(xor, CondCode.kZero, _i32(0x000000FF), _i32(0x000000FF), true);
  t(xor, CondCode.kZero, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(xor, CondCode.kZero, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(xor, CondCode.kNotZero, _i32(0x00000000), _i32(0x00000000), false);
  t(xor, CondCode.kNotZero, _i32(0x00000001), _i32(0x00000000), true);
  t(xor, CondCode.kNotZero, _i32(0x000000FF), _i32(0x00000000), true);
  t(xor, CondCode.kNotZero, _i32(0x000000FF), _i32(0x000000FF), false);
  t(xor, CondCode.kNotZero, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(xor, CondCode.kNotZero, _i32(0x7FFFFFFF), _i32(0x80000000), true);

  t(add, CondCode.kZero, _i32(0x00000000), _i32(0x00000000), true);
  t(add, CondCode.kZero, _i32(0xFF000000), _i32(0x01000000), true);
  t(add, CondCode.kZero, _i32(0x000000FF), _i32(0x00000000), false);
  t(add, CondCode.kZero, _i32(0x000000FF), _i32(0x000000FF), false);
  t(add, CondCode.kZero, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(add, CondCode.kZero, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(add, CondCode.kNotZero, _i32(0x00000000), _i32(0x00000000), false);
  t(add, CondCode.kNotZero, _i32(0xFF000000), _i32(0x01000000), false);
  t(add, CondCode.kNotZero, _i32(0x000000FF), _i32(0x00000000), true);
  t(add, CondCode.kNotZero, _i32(0x000000FF), _i32(0x000000FF), true);
  t(add, CondCode.kNotZero, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(add, CondCode.kNotZero, _i32(0x7FFFFFFF), _i32(0x80000000), true);

  t(add, CondCode.kCarry, _i32(0x00000000), _i32(0x00000000), false);
  t(add, CondCode.kCarry, _i32(0xFF000000), _i32(0x01000000), true);
  t(add, CondCode.kCarry, _i32(0x000000FF), _i32(0x00000000), false);
  t(add, CondCode.kCarry, _i32(0x000000FF), _i32(0x000000FF), false);
  t(add, CondCode.kCarry, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(add, CondCode.kCarry, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(add, CondCode.kNotCarry, _i32(0x00000000), _i32(0x00000000), true);
  t(add, CondCode.kNotCarry, _i32(0xFF000000), _i32(0x01000000), false);
  t(add, CondCode.kNotCarry, _i32(0x000000FF), _i32(0x00000000), true);
  t(add, CondCode.kNotCarry, _i32(0x000000FF), _i32(0x000000FF), true);
  t(add, CondCode.kNotCarry, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(add, CondCode.kNotCarry, _i32(0x7FFFFFFF), _i32(0x80000000), true);

  t(add, CondCode.kSign, _i32(0x00000000), _i32(0x00000000), false);
  t(add, CondCode.kSign, _i32(0xFF000000), _i32(0x01000000), false);
  t(add, CondCode.kSign, _i32(0x000000FF), _i32(0x80000000), true);
  t(add, CondCode.kSign, _i32(0x000000FF), _i32(0x800000FF), true);
  t(add, CondCode.kSign, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(add, CondCode.kSign, _i32(0x7FFFFFFF), _i32(0x80000000), true);

  t(add, CondCode.kNotSign, _i32(0x00000000), _i32(0x00000000), true);
  t(add, CondCode.kNotSign, _i32(0xFF000000), _i32(0x01000000), true);
  t(add, CondCode.kNotSign, _i32(0x000000FF), _i32(0x80000000), false);
  t(add, CondCode.kNotSign, _i32(0x000000FF), _i32(0x800000FF), false);
  t(add, CondCode.kNotSign, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(add, CondCode.kNotSign, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(sub, CondCode.kZero, _i32(0x00000000), _i32(0x00000000), true);
  t(sub, CondCode.kZero, _i32(0xFF000000), _i32(0x01000000), false);
  t(sub, CondCode.kZero, _i32(0x000000FF), _i32(0x00000000), false);
  t(sub, CondCode.kZero, _i32(0x000000FF), _i32(0x000000FF), true);
  t(sub, CondCode.kZero, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(sub, CondCode.kZero, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(sub, CondCode.kNotZero, _i32(0x00000000), _i32(0x00000000), false);
  t(sub, CondCode.kNotZero, _i32(0xFF000000), _i32(0x01000000), true);
  t(sub, CondCode.kNotZero, _i32(0x000000FF), _i32(0x00000000), true);
  t(sub, CondCode.kNotZero, _i32(0x000000FF), _i32(0x000000FF), false);
  t(sub, CondCode.kNotZero, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(sub, CondCode.kNotZero, _i32(0x7FFFFFFF), _i32(0x80000000), true);

  t(sub, CondCode.kUnsignedLT, _i32(0x00000000), _i32(0x00000000), false);
  t(sub, CondCode.kUnsignedLT, _i32(0xFF000000), _i32(0x01000000), false);
  t(sub, CondCode.kUnsignedLT, _i32(0x000000FF), _i32(0x00000000), false);
  t(sub, CondCode.kUnsignedLT, _i32(0x000000FF), _i32(0x000000FF), false);
  t(sub, CondCode.kUnsignedLT, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(sub, CondCode.kUnsignedLT, _i32(0x7FFFFFFF), _i32(0x80000000), true);
  t(sub, CondCode.kUnsignedLT, _i32(0x00000111), _i32(0x0000F0FF), true);

  t(sub, CondCode.kUnsignedGE, _i32(0x00000000), _i32(0x00000000), true);
  t(sub, CondCode.kUnsignedGE, _i32(0xFF000000), _i32(0x01000000), true);
  t(sub, CondCode.kUnsignedGE, _i32(0x000000FF), _i32(0x00000000), true);
  t(sub, CondCode.kUnsignedGE, _i32(0x000000FF), _i32(0x000000FF), true);
  t(sub, CondCode.kUnsignedGE, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(sub, CondCode.kUnsignedGE, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(sub, CondCode.kSign, _i32(0x00000000), _i32(0x00000000), false);
  t(sub, CondCode.kSign, _i32(0x00000000), _i32(0xFFFFFFFF), false);
  t(sub, CondCode.kSign, _i32(0x00000000), _i32(0x00000001), true);
  t(sub, CondCode.kSign, _i32(0x00000001), _i32(0x00000010), true);
  t(sub, CondCode.kSign, _i32(0xFFFFFFFF), _i32(0xFF000000), false);
  t(sub, CondCode.kSign, _i32(0x7FFFFFFF), _i32(0x80000000), true);

  t(sub, CondCode.kNotSign, _i32(0x00000000), _i32(0x00000000), true);
  t(sub, CondCode.kNotSign, _i32(0x00000000), _i32(0xFFFFFFFF), true);
  t(sub, CondCode.kNotSign, _i32(0x00000000), _i32(0x00000001), false);
  t(sub, CondCode.kNotSign, _i32(0x00000001), _i32(0x00000010), false);
  t(sub, CondCode.kNotSign, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(sub, CondCode.kNotSign, _i32(0x7FFFFFFF), _i32(0x80000000), false);

  t(sub, CondCode.kUnsignedGT, _i32(0x00000000), _i32(0x00000000), false);
  t(sub, CondCode.kUnsignedGT, _i32(0xFF000000), _i32(0x01000000), true);
  t(sub, CondCode.kUnsignedGT, _i32(0x000000FF), _i32(0x00000000), true);
  t(sub, CondCode.kUnsignedGT, _i32(0x000000FF), _i32(0x000000FF), false);
  t(sub, CondCode.kUnsignedGT, _i32(0xFFFFFFFF), _i32(0xFF000000), true);
  t(sub, CondCode.kUnsignedGT, _i32(0x7FFFFFFF), _i32(0x80000000), false);
  t(sub, CondCode.kUnsignedGT, _i32(0x00000111), _i32(0x0000F0FF), false);

  t(shr, CondCode.kZero, _i32(0x00000000), 1, true);
  t(shr, CondCode.kZero, _i32(0x000000FF), 8, true);
  t(shr, CondCode.kZero, _i32(0x000000FF), 7, false);
  t(shr, CondCode.kZero, _i32(0xFFFFFFFF), 31, false);
  t(shr, CondCode.kZero, _i32(0x7FFFFFFF), 31, true);

  t(shr, CondCode.kNotZero, _i32(0x00000000), 1, false);
  t(shr, CondCode.kNotZero, _i32(0x000000FF), 8, false);
  t(shr, CondCode.kNotZero, _i32(0x000000FF), 7, true);
  t(shr, CondCode.kNotZero, _i32(0xFFFFFFFF), 31, true);
  t(shr, CondCode.kNotZero, _i32(0x7FFFFFFF), 31, false);
}

// ujit::UniCompiler - Tests - M Operations
// ========================================

JitFunction createFuncM(JitContext ctx, UniOpM op) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(VecWidth.k128);

  uc.addFunc(
      FuncSignature.build([TypeId.uintPtr], TypeId.void_, CallConvId.cdecl));

  final ptr = uc.newGpz('ptr');
  uc.setArg(0, ptr);
  uc.emitM(op, memPtr(ptr));

  uc.endFunc();
  return ctx.finish();
}

/// A native byte buffer for the GP memory tests.
final class _Bytes {
  final Pointer<Uint8> ptr;
  final Uint8List bytes;
  _Bytes._(this.ptr) : bytes = ptr.asTypedList(8);
  factory _Bytes() => _Bytes._(pkgffi.calloc<Uint8>(8));

  void setString(String s) => bytes.setAll(0, s.codeUnits);

  /// `memcmp(buffer + offset, s, s.length) == 0`.
  bool equals(String s, [int offset = 0]) {
    for (var i = 0; i < s.length; i++) {
      if (bytes[offset + i] != s.codeUnitAt(i)) return false;
    }
    return true;
  }

  String get hex =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  ByteData get data => ByteData.sublistView(bytes);

  /// The union members `u8` (a uint16_t in upstream), `u16`, `u32`, `u64`.
  set u8(int v) => data.setUint16(0, v, Endian.little);
  int get u8 => data.getUint16(0, Endian.little);
  set u16(int v) => data.setUint16(0, v, Endian.little);
  int get u16 => data.getUint16(0, Endian.little);
  set u32(int v) => data.setUint32(0, v, Endian.little);
  int get u32 => data.getUint32(0, Endian.little);
  set u64(int v) => data.setInt64(0, v, Endian.little);
  int get u64 => data.getInt64(0, Endian.little);

  void free() => pkgffi.calloc.free(ptr);
}

void testMOps(JitContext ctx) {
  final buffer = _Bytes();
  final p = buffer.ptr;
  void call(JitFunction fn, int offset) =>
      fn.pointer.cast<NativeFunction<_MN>>().asFunction<_MD>()(p + offset);
  void check(String expected, String what) =>
      ctx.expect(buffer.equals(expected), () => '$what: buffer ${buffer.hex}');

  final fnZeroU8 = createFuncM(ctx, UniOpM.storeZeroU8);
  buffer.setString('ABCDEFGH');
  call(fnZeroU8, 0);
  check('\x00BCDEFGH', 'store_zero_u8 +0');
  call(fnZeroU8, 5);
  check('\x00BCDE\x00GH', 'store_zero_u8 +5');

  final fnZeroU16 = createFuncM(ctx, UniOpM.storeZeroU16);
  buffer.setString('ABCDEFGH');
  call(fnZeroU16, 0);
  check('\x00\x00CDEFGH', 'store_zero_u16 +0');
  call(fnZeroU16, 4);
  check('\x00\x00CD\x00\x00GH', 'store_zero_u16 +4');

  final fnZeroU32 = createFuncM(ctx, UniOpM.storeZeroU32);
  buffer.setString('ABCDEFGH');
  call(fnZeroU32, 0);
  check('\x00\x00\x00\x00EFGH', 'store_zero_u32 +0');
  call(fnZeroU32, 4);
  check('\x00\x00\x00\x00\x00\x00\x00\x00', 'store_zero_u32 +4');

  if (_archBits >= 64) {
    final fnZeroU64 = createFuncM(ctx, UniOpM.storeZeroU64);
    buffer.setString('ABCDEFGH');
    call(fnZeroU64, 0);
    check('\x00\x00\x00\x00\x00\x00\x00\x00', 'store_zero_u64');
  }

  final fnZeroReg = createFuncM(ctx, UniOpM.storeZeroReg);
  buffer.setString('ABCDEFGH');
  call(fnZeroReg, 0);
  if (_archBits >= 64) {
    check('\x00\x00\x00\x00\x00\x00\x00\x00', 'store_zero_reg');
  } else {
    check('\x00\x00\x00\x00EFGH', 'store_zero_reg');
  }

  buffer.free();
  ctx.rt.reset();
}

// ujit::UniCompiler - Tests - RM Operations
// =========================================

JitFunction createFuncRM(JitContext ctx, UniOpRM op) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(VecWidth.k128);

  uc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr], TypeId.uintPtr, CallConvId.cdecl));

  final reg = uc.newGpz('reg');
  final ptr = uc.newGpz('ptr');

  uc.setArg(0, reg);
  uc.setArg(1, ptr);

  uc.emitRM(op, reg, memPtr(ptr));
  uc.ret([reg]);

  uc.endFunc();
  return ctx.finish();
}

/// `uintptr_t(intptr_t(x))` as returned by the FFI.
int _uptr(int x) => _archBits >= 64 ? x : x & 0xFFFFFFFF;

void testRMOps(JitContext ctx) {
  final mem = _Bytes();
  int call(JitFunction fn, int reg) =>
      fn.pointer.cast<NativeFunction<_RMN>>().asFunction<_RMD>()(reg, mem.ptr);

  final fnLoadI8 = createFuncRM(ctx, UniOpRM.loadI8);
  mem.u8 = 6 & 0xFF;
  ctx.expectEq(call(fnLoadI8, 0), _uptr(6), 'load_i8 6');

  mem.u8 = -6 & 0xFF;
  ctx.expectEq(call(fnLoadI8, 0), _uptr(-6), 'load_i8 -6');

  final fnLoadU8 = createFuncRM(ctx, UniOpRM.loadU8);
  mem.u8 = 0x80;
  ctx.expectEq(call(fnLoadU8, 0), 0x80, 'load_u8 0x80');

  mem.u8 = 0xFF;
  ctx.expectEq(call(fnLoadU8, 0), 0xFF, 'load_u8 0xFF');

  final fnLoadI16 = createFuncRM(ctx, UniOpRM.loadI16);
  mem.u16 = 666 & 0xFFFF;
  ctx.expectEq(call(fnLoadI16, 0), _uptr(666), 'load_i16 666');

  mem.u16 = -666 & 0xFFFF;
  ctx.expectEq(call(fnLoadI16, 0), _uptr(-666), 'load_i16 -666');

  final fnLoadU16 = createFuncRM(ctx, UniOpRM.loadU16);
  mem.u16 = 0x8000;
  ctx.expectEq(call(fnLoadU16, 0), 0x8000, 'load_u16 0x8000');

  mem.u16 = 0xFEED;
  ctx.expectEq(call(fnLoadU16, 0), 0xFEED, 'load_u16 0xFEED');

  final fnLoadI32 = createFuncRM(ctx, UniOpRM.loadI32);
  mem.u32 = 666666 & 0xFFFFFFFF;
  ctx.expectEq(call(fnLoadI32, 0), _uptr(666666), 'load_i32 666666');

  mem.u32 = -666666 & 0xFFFFFFFF;
  ctx.expectEq(call(fnLoadI32, 0), _uptr(-666666), 'load_i32 -666666');

  final fnLoadU32 = createFuncRM(ctx, UniOpRM.loadU32);
  mem.u32 = 0x12345678;
  ctx.expectEq(call(fnLoadU32, 0), 0x12345678, 'load_u32');

  if (_archBits >= 64) {
    final fnLoadI64 = createFuncRM(ctx, UniOpRM.loadI64);
    mem.u64 = 0xF123456789ABCDEF;
    ctx.expectEq(call(fnLoadI64, 0), 0xF123456789ABCDEF, 'load_i64');

    final fnLoadU64 = createFuncRM(ctx, UniOpRM.loadU64);
    mem.u64 = 0xF123456789ABCDEF;
    ctx.expectEq(call(fnLoadU64, 0), 0xF123456789ABCDEF, 'load_u64');
  }

  final fnLoadReg = createFuncRM(ctx, UniOpRM.loadReg);
  mem.u64 = 0xF123456789ABCDEF;
  if (_archBits >= 64) {
    ctx.expectEq(call(fnLoadReg, 0), 0xF123456789ABCDEF, 'load_reg');
  } else {
    ctx.expectEq(call(fnLoadReg, 0), 0x89ABCDEF, 'load_reg');
  }

  final fnLoadMergeU8 = createFuncRM(ctx, UniOpRM.loadMergeU8);
  mem.u8 = 0xAA;
  ctx.expectEq(call(fnLoadMergeU8, 0x1F2FFF00), 0x1F2FFFAA, 'load_merge_u8');

  final fnLoadShiftU8 = createFuncRM(ctx, UniOpRM.loadShiftU8);
  mem.u8 = 0xAA;
  ctx.expectEq(call(fnLoadShiftU8, 0x002FFF00), 0x2FFF00AA, 'load_shift_u8');

  final fnLoadMergeU16 = createFuncRM(ctx, UniOpRM.loadMergeU16);
  mem.u16 = 0xAABB;
  ctx.expectEq(call(fnLoadMergeU16, 0x1F2F0000), 0x1F2FAABB, 'load_merge_u16');

  final fnLoadShiftU16 = createFuncRM(ctx, UniOpRM.loadShiftU16);
  mem.u16 = 0xAABB;
  ctx.expectEq(call(fnLoadShiftU16, 0x00001F2F), 0x1F2FAABB, 'load_shift_u16');

  mem.free();
  ctx.rt.reset();
}

// ujit::UniCompiler - Tests - MR Operations
// =========================================

JitFunction createFuncMR(JitContext ctx, UniOpMR op) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(VecWidth.k128);

  uc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr], TypeId.void_, CallConvId.cdecl));

  final ptr = uc.newGpz('ptr');
  final reg = uc.newGpz('reg');

  uc.setArg(0, ptr);
  uc.setArg(1, reg);

  uc.emitMR(op, memPtr(ptr), reg);

  uc.endFunc();
  return ctx.finish();
}

void testMROps(JitContext ctx) {
  final mem = _Bytes();
  void call(JitFunction fn, int reg) =>
      fn.pointer.cast<NativeFunction<_MRN>>().asFunction<_MRD>()(mem.ptr, reg);
  void check(String expected, String what, [int offset = 0]) => ctx.expect(
      mem.equals(expected, offset), () => '$what: buffer ${mem.hex}');

  final fnStoreU8 = createFuncMR(ctx, UniOpMR.storeU8);
  mem.setString('ABCDEFGH');
  call(fnStoreU8, 0x7A);
  check('zBCDEFGH', 'store_u8');

  final fnStoreU16 = createFuncMR(ctx, UniOpMR.storeU16);
  mem.setString('ABCDEFGH');
  call(fnStoreU16, 0x7A7A);
  check('zzCDEFGH', 'store_u16');

  final fnStoreU32 = createFuncMR(ctx, UniOpMR.storeU32);
  mem.setString('ABCDEFGH');
  call(fnStoreU32, 0x7A7A7A7A);
  check('zzzzEFGH', 'store_u32');

  if (_archBits >= 64) {
    final fnStoreU64 = createFuncMR(ctx, UniOpMR.storeU64);
    mem.setString('ABCDEFGH');
    call(fnStoreU64, 0x7A7A7A7A7A7A7A7A);
    check('zzzzzzzz', 'store_u64');
  }

  final fnStoreReg = createFuncMR(ctx, UniOpMR.storeReg);
  mem.setString('ABCDEFGH');
  if (_archBits >= 64) {
    call(fnStoreReg, 0x7A7A7A7A7A7A7A7A);
    check('zzzzzzzz', 'store_reg');
  } else {
    call(fnStoreReg, 0x7A7A7A7A);
    check('zzzzEFGH', 'store_reg');
  }

  final fnAddU8 = createFuncMR(ctx, UniOpMR.addU8);
  mem.u64 = 0;
  mem.u8 = 42;
  call(fnAddU8, 13);
  ctx.expectEq(mem.u8, 55, 'add_u8');
  check('\x00\x00\x00\x00\x00\x00\x00', 'add_u8 rest', 1);

  final fnAddU16 = createFuncMR(ctx, UniOpMR.addU16);
  mem.u64 = 0;
  mem.u16 = 442;
  call(fnAddU16, 335);
  ctx.expectEq(mem.u16, 777, 'add_u16');
  check('\x00\x00\x00\x00\x00\x00', 'add_u16 rest', 2);

  final fnAddU32 = createFuncMR(ctx, UniOpMR.addU32);
  mem.u64 = 0;
  mem.u32 = 442332;
  call(fnAddU32, 335223);
  ctx.expectEq(mem.u32, 777555, 'add_u32');
  check('\x00\x00\x00\x00', 'add_u32 rest', 4);

  if (_archBits >= 64) {
    final fnAddU64 = createFuncMR(ctx, UniOpMR.addU64);
    mem.u64 = 0xF123456789ABCDEF;
    call(fnAddU64, 0x0102030405060708);
    ctx.expectEq(mem.u64, 0xF225486B8EB1D4F7, 'add_u64');
  }

  final fnAddReg = createFuncMR(ctx, UniOpMR.addReg);
  mem.u64 = 0xFFFFFFFFFFFFFFFF;
  if (_archBits >= 64) {
    call(fnAddReg, 1);
    ctx.expectEq(mem.u64, 0, 'add_reg');
  } else {
    mem.u32 = 0x01020304;
    call(fnAddReg, 0x02030405);
    ctx.expectEq(mem.u32, 0x03050709, 'add_reg');
    check('\xFF\xFF\xFF\xFF', 'add_reg rest', 4);
  }

  mem.free();
  ctx.rt.reset();
}

// ujit::UniCompiler - Tests - RR Operations
// =========================================

JitFunction createFuncRR(JitContext ctx, UniOpRR op) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(VecWidth.k128);

  uc.addFunc(
      FuncSignature.build([TypeId.uint32], TypeId.uint32, CallConvId.cdecl));

  final r = uc.newGp32('r');
  uc.setArg(0, r);
  uc.emit2i(op, r, r);
  uc.ret([r]);

  uc.endFunc();
  return ctx.finish();
}

/// `uint32_t(x)`.
int _u32(int x) => x & 0xFFFFFFFF;

void testRROps(JitContext ctx) {
  int Function(int) fn(UniOpRR op) => createFuncRR(ctx, op)
      .pointer
      .cast<NativeFunction<_RRN>>()
      .asFunction<_RRD>();

  final fnAbs = fn(UniOpRR.abs);
  ctx.expectEq(fnAbs(0), 0, 'abs');
  ctx.expectEq(fnAbs(1), 1, 'abs');
  ctx.expectEq(fnAbs(_u32(-1)), 1, 'abs');
  ctx.expectEq(fnAbs(_u32(-333)), 333, 'abs');
  ctx.expectEq(fnAbs(0x80000000), 0x80000000, 'abs');

  final fnNeg = fn(UniOpRR.neg);
  ctx.expectEq(fnNeg(0), 0, 'neg');
  ctx.expectEq(fnNeg(1), _u32(-1), 'neg');
  ctx.expectEq(fnNeg(_u32(-1)), 1, 'neg');
  ctx.expectEq(fnNeg(_u32(-333)), 333, 'neg');
  ctx.expectEq(fnNeg(333), _u32(-333), 'neg');
  ctx.expectEq(fnNeg(0x80000000), 0x80000000, 'neg');

  final fnNot = fn(UniOpRR.not);
  ctx.expectEq(fnNot(0), 0xFFFFFFFF, 'not');
  ctx.expectEq(fnNot(1), 0xFFFFFFFE, 'not');
  ctx.expectEq(fnNot(0xFFFFFFFF), 0, 'not');
  ctx.expectEq(fnNot(0x12333245), _u32(~0x12333245), 'not');
  ctx.expectEq(fnNot(0x80000000), 0x7FFFFFFF, 'not');

  final fnBswap32 = fn(UniOpRR.bSwap);
  ctx.expectEq(fnBswap32(0x11223344), 0x44332211, 'bswap');
  ctx.expectEq(fnBswap32(0xFFFF0000), 0x0000FFFF, 'bswap');
  ctx.expectEq(fnBswap32(0x00000000), 0x00000000, 'bswap');

  final fnClz32 = fn(UniOpRR.clz);
  ctx.expectEq(fnClz32(0x80000000), 0, 'clz');
  ctx.expectEq(fnClz32(0x40000000), 1, 'clz');
  ctx.expectEq(fnClz32(0x00800000), 8, 'clz');
  ctx.expectEq(fnClz32(0x00008000), 16, 'clz');
  ctx.expectEq(fnClz32(0x00000080), 24, 'clz');
  ctx.expectEq(fnClz32(0x00000001), 31, 'clz');

  final fnCtz32 = fn(UniOpRR.ctz);
  ctx.expectEq(fnCtz32(0x80000000), 31, 'ctz');
  ctx.expectEq(fnCtz32(0x40000000), 30, 'ctz');
  ctx.expectEq(fnCtz32(0x00800000), 23, 'ctz');
  ctx.expectEq(fnCtz32(0x00008000), 15, 'ctz');
  ctx.expectEq(fnCtz32(0x00000080), 7, 'ctz');
  ctx.expectEq(fnCtz32(0x00000001), 0, 'ctz');

  final fnReflect = fn(UniOpRR.reflect);
  ctx.expectEq(fnReflect(0x00000000), 0x00000000, 'reflect');
  ctx.expectEq(fnReflect(0x00FF0000), 0x00FF0000, 'reflect');
  ctx.expectEq(fnReflect(0x000000FF), 0x000000FF, 'reflect');
  ctx.expectEq(fnReflect(0x80000000), 0x7FFFFFFF, 'reflect');
  ctx.expectEq(fnReflect(0xFFFFFFFF), 0x00000000, 'reflect');
  ctx.expectEq(fnReflect(0x88FF0000), 0x7700FFFF, 'reflect');

  ctx.rt.reset();
}

// ujit::UniCompiler - Tests - RRR Operations
// ==========================================

JitFunction createFuncRRR(JitContext ctx, UniOpRRR op) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(VecWidth.k128);

  uc.addFunc(FuncSignature.build(
      [TypeId.uint32, TypeId.uint32], TypeId.uint32, CallConvId.cdecl));

  final a = uc.newGp32('a');
  final b = uc.newGp32('b');
  final result = uc.newGp32('result');

  uc.setArg(0, a);
  uc.setArg(1, b);

  uc.emit3i(op, result, a, b);
  uc.ret([result]);

  uc.endFunc();
  return ctx.finish();
}

JitFunction createFuncRRI(JitContext ctx, UniOpRRR op, Imm bImm) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(VecWidth.k128);

  uc.addFunc(
      FuncSignature.build([TypeId.uint32], TypeId.uint32, CallConvId.cdecl));

  final a = uc.newGp32('a');
  final result = uc.newGp32('result');

  uc.setArg(0, a);

  uc.emit3i(op, result, a, bImm);
  uc.ret([result]);

  uc.endFunc();
  return ctx.finish();
}

void testRRROp(JitContext ctx, UniOpRRR op, int a, int b, int expected) {
  a = _u32(a);
  b = _u32(b);
  expected = _u32(expected);

  final fnRRR = createFuncRRR(ctx, op);
  final codeRRR = ctx.loggerContent();
  final observedRRR =
      fnRRR.pointer.cast<NativeFunction<_RRRN>>().asFunction<_RRRD>()(a, b);
  ctx.expect(
      observedRRR == expected,
      () => 'Operation failed (RRR): ${op.name}\n'
          '      Input #1: $a\n'
          '      Input #2: $b\n'
          '      Expected: $expected\n'
          '      Observed: $observedRRR\n'
          'Assembly:\n$codeRRR');

  final fnRRI = createFuncRRI(ctx, op, Imm(b));
  final codeRRI = ctx.loggerContent();
  final observedRRI =
      fnRRI.pointer.cast<NativeFunction<_RRN>>().asFunction<_RRD>()(a);
  ctx.expect(
      observedRRI == expected,
      () => 'Operation failed (RRI): ${op.name}\n'
          '      Input #1: $a\n'
          '      Input #2: $b\n'
          '      Expected: $expected\n'
          '      Observed: $observedRRI\n'
          'Assembly:\n$codeRRI');

  ctx.rt.reset();
}

void testRRROps(JitContext ctx) {
  void t(UniOpRRR op, int a, int b, int expected) =>
      testRRROp(ctx, op, a, b, expected);
  const int32Min = -0x80000000;
  const int32Max = 0x7FFFFFFF;

  t(UniOpRRR.and, 0, 0, 0);
  t(UniOpRRR.and, 0xFF, 0x11, 0x11);
  t(UniOpRRR.and, 0x11, 0xFF, 0x11);
  t(UniOpRRR.and, 0xFF11, 0x1111, 0x1111);
  t(UniOpRRR.and, 0x1111, 0xFF11, 0x1111);
  t(UniOpRRR.and, 0x0000FFFF, 0xFFFF0000, 0);
  t(UniOpRRR.and, 0xFFFFFFFF, 0xFFFF0000, 0xFFFF0000);
  t(UniOpRRR.and, 0x11111111, 0x11223344, 0x11001100);

  t(UniOpRRR.or, 0, 0, 0);
  t(UniOpRRR.or, 0xFF, 0x11, 0xFF);
  t(UniOpRRR.or, 0x11, 0xFF, 0xFF);
  t(UniOpRRR.or, 0xFF11, 0x1111, 0xFF11);
  t(UniOpRRR.or, 0x1111, 0xFF11, 0xFF11);
  t(UniOpRRR.or, 0x0000FFFF, 0xFFFF0001, 0xFFFFFFFF);
  t(UniOpRRR.or, 0xFFFFFFFF, 0xFF000000, 0xFFFFFFFF);
  t(UniOpRRR.or, 0x11111111, 0x00223344, 0x11333355);

  t(UniOpRRR.xor, 0, 0, 0);
  t(UniOpRRR.xor, 0xFF, 0x11, 0xEE);
  t(UniOpRRR.xor, 0x11, 0xFF, 0xEE);
  t(UniOpRRR.xor, 0xFF11, 0x1111, 0xEE00);
  t(UniOpRRR.xor, 0x1111, 0xFF11, 0xEE00);
  t(UniOpRRR.xor, 0x0000FFFF, 0xFFFF0001, 0xFFFFFFFE);
  t(UniOpRRR.xor, 0xFFFFFFFF, 0xFF000000, 0x00FFFFFF);
  t(UniOpRRR.xor, 0x11111111, 0x00223344, 0x11332255);

  t(UniOpRRR.bic, 0, 0, 0);
  t(UniOpRRR.bic, 0xFF, 0x11, 0xEE);
  t(UniOpRRR.bic, 0x11, 0xFF, 0x00);
  t(UniOpRRR.bic, 0xFF11, 0x1111, 0xEE00);
  t(UniOpRRR.bic, 0x1111, 0xFF11, 0x0000);
  t(UniOpRRR.bic, 0x0000FFFF, 0xFFFF0000, 0x0000FFFF);
  t(UniOpRRR.bic, 0xFFFFFFFF, 0xFFFF0000, 0x0000FFFF);
  t(UniOpRRR.bic, 0x11111111, 0x11223344, 0x00110011);

  t(UniOpRRR.add, 0, 0, 0);
  t(UniOpRRR.add, 1, 2, 3);
  t(UniOpRRR.add, 0xFF000000, 0x00FFFFFF, 0xFFFFFFFF);
  t(UniOpRRR.add, 1, 0xFFF, 0x1000);
  t(UniOpRRR.add, 1, 0xFFF000, 0xFFF001);

  t(UniOpRRR.sub, 1, 2, 0xFFFFFFFF);

  t(UniOpRRR.mul, 1000, 999, 999000);
  t(UniOpRRR.mul, 0xFFFF, 0x00010001, 0xFFFFFFFF);

  t(UniOpRRR.uDiv, 100000, 1000, 100);

  t(UniOpRRR.uMod, 1999, 1000, 999);

  t(UniOpRRR.sMin, 1111, 0, 0);
  t(UniOpRRR.sMin, -1111, 0, -1111);
  t(UniOpRRR.sMin, 1, 22, 1);
  t(UniOpRRR.sMin, 1, 0, 0);
  t(UniOpRRR.sMin, 100101033, 999, 999);
  t(UniOpRRR.sMin, 100101033, 112, 112);
  t(UniOpRRR.sMin, 112, 1125532, 112);
  t(UniOpRRR.sMin, 1111, -1, -1);
  t(UniOpRRR.sMin, -1111, -1, -1111);
  t(UniOpRRR.sMin, -1, -22, -22);
  t(UniOpRRR.sMin, -1, -128, -128);
  t(UniOpRRR.sMin, -128, -1, -128);
  t(UniOpRRR.sMin, -128, 9, -128);
  t(UniOpRRR.sMin, 12444, -1, -1);

  t(UniOpRRR.sMax, 1, 22, 22);
  t(UniOpRRR.sMax, 1, 0, 1);
  t(UniOpRRR.sMax, 100101033, 999, 100101033);
  t(UniOpRRR.sMax, 100101033, 112, 100101033);
  t(UniOpRRR.sMax, 112, 1125532, 1125532);
  t(UniOpRRR.sMax, 1111, -1, 1111);
  t(UniOpRRR.sMax, -1111, -1, -1);
  t(UniOpRRR.sMax, -1, -22, -1);
  t(UniOpRRR.sMax, -1, -128, -1);
  t(UniOpRRR.sMax, -128, -1, -1);
  t(UniOpRRR.sMax, -128, 9, 9);
  t(UniOpRRR.sMax, 12444, -1, 12444);

  t(UniOpRRR.uMin, 1, 22, 1);
  t(UniOpRRR.uMin, 22, 1, 1);
  t(UniOpRRR.uMin, 1, 255, 1);
  t(UniOpRRR.uMin, 255, 1, 1);
  t(UniOpRRR.uMin, 1023, 255, 255);
  t(UniOpRRR.uMin, 255, 1023, 255);
  t(UniOpRRR.uMin, 0xFFFFFFFF, 255, 255);
  t(UniOpRRR.uMin, 255, 0xFFFFFFFF, 255);
  t(UniOpRRR.uMin, 0xFFFFFFFF, 0xFFFFFF00, 0xFFFFFF00);
  t(UniOpRRR.uMin, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF);

  t(UniOpRRR.uMax, 1, 22, 22);
  t(UniOpRRR.uMax, 22, 1, 22);
  t(UniOpRRR.uMax, 1, 255, 255);
  t(UniOpRRR.uMax, 255, 1, 255);
  t(UniOpRRR.uMax, 1023, 255, 1023);
  t(UniOpRRR.uMax, 255, 1023, 1023);
  t(UniOpRRR.uMax, 0xFFFFFFFF, 255, 0xFFFFFFFF);
  t(UniOpRRR.uMax, 255, 0xFFFFFFFF, 0xFFFFFFFF);
  t(UniOpRRR.uMax, 0xFFFFFFFF, 0xFFFFFF00, 0xFFFFFFFF);
  t(UniOpRRR.uMax, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF);

  t(UniOpRRR.sll, 1, 1, 1 << 1);
  t(UniOpRRR.sll, 1, 22, 1 << 22);
  t(UniOpRRR.sll, 1, 31, 1 << 31);
  t(UniOpRRR.sll, 0x7FFFFFFF, 1, 0xFFFFFFFE);

  t(UniOpRRR.srl, 1, 1, 1 >> 1);
  t(UniOpRRR.srl, 1, 22, 1 >> 22);
  t(UniOpRRR.srl, 1, 31, 1 >> 31);
  t(UniOpRRR.srl, 0x7FFFFFFF, 1, 0x7FFFFFFF >> 1);

  t(UniOpRRR.sra, 1, 1, 1 >> 1);
  t(UniOpRRR.sra, 1, 22, 1 >> 22);
  t(UniOpRRR.sra, 1, 31, 1 >> 31);
  t(UniOpRRR.sra, 0x7FFFFFFF, 1, 0x7FFFFFFF >> 1);
  t(UniOpRRR.sra, 0xF0000000, 4, 0xFF000000);
  t(UniOpRRR.sra, 0x80000000, 31, 0xFFFFFFFF);

  t(UniOpRRR.rol, 0x11223344, 8, 0x22334411);
  t(UniOpRRR.rol, 0x11223344, 16, 0x33441122);
  t(UniOpRRR.rol, 0xFCFFDABB, 1, 0xF9FFB577);

  t(UniOpRRR.ror, 0x11223344, 8, 0x44112233);
  t(UniOpRRR.ror, 0x11223344, 16, 0x33441122);
  t(UniOpRRR.ror, 0xF0000000, 1, 0x78000000);

  t(UniOpRRR.sBound, 0, 244, 0);
  t(UniOpRRR.sBound, 42, 244, 42);
  t(UniOpRRR.sBound, 1111, 244, 244);
  t(UniOpRRR.sBound, 9999999, 111244, 111244);
  t(UniOpRRR.sBound, -1, 1000, 0);
  t(UniOpRRR.sBound, int32Min, 100000, 0);
  t(UniOpRRR.sBound, int32Max, 0, 0);
  t(UniOpRRR.sBound, int32Max, 100000, 100000);
  t(UniOpRRR.sBound, int32Max, int32Max, int32Max);
}

// ujit::UniCompiler - Tests - SIMD - Functions
// ============================================

// The following variations are supported:
//   - 0 - separate destination & source registers
//   - 1 - destination register is a source register as well
//   - 2 - source is a memory operand
//   - 3 - source register is a GP register (only for broadcasts from a GP
//         register, otherwise maps to 0)
const int kNumVariationsVV = 3;
const int kNumVariationsVVBroadcast = 4;

JitFunction createFuncVV(
    JitContext ctx, VecWidth vw, UniOpVV op, int variation) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(vw);

  uc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr], TypeId.void_, CallConvId.cdecl));

  final dstPtr = uc.newGpz('dst_ptr');
  final srcPtr = uc.newGpz('src_ptr');

  uc.setArg(0, dstPtr);
  uc.setArg(1, srcPtr);

  final dstVec = uc.newVecWithWidth(vw, 'dst_vec');

  // There are some instructions that fill the high part of the register, so
  // just zero the destination to make sure that we can test this function
  // (that the low part is actually zeroed and doesn't contain garbage).
  _vZeroI(uc, dstVec);

  if (variation == 3 &&
      (op == UniOpVV.broadcastU8 ||
          op == UniOpVV.broadcastU8Z ||
          op == UniOpVV.broadcastU32 ||
          op == UniOpVV.broadcastU64 ||
          op == UniOpVV.broadcastF32 ||
          op == UniOpVV.broadcastF64)) {
    // This is used to test broadcasts from a GP register to a vector register.
    final srcGp = uc.newGpz('src_gp');

    switch (op) {
      case UniOpVV.broadcastU8:
      case UniOpVV.broadcastU8Z:
        uc.emitRM(UniOpRM.loadU8, srcGp, memPtr(srcPtr));
        uc.emit2v(op, dstVec, srcGp);

      case UniOpVV.broadcastU16:
      case UniOpVV.broadcastU16Z:
        uc.emitRM(UniOpRM.loadU16, srcGp, memPtr(srcPtr));
        uc.emit2v(op, dstVec, srcGp);

      case UniOpVV.broadcastU32:
      case UniOpVV.broadcastF32:
        uc.emitRM(UniOpRM.loadU32, srcGp, memPtr(srcPtr));
        uc.emit2v(op, dstVec, srcGp);

      case UniOpVV.broadcastU64:
      case UniOpVV.broadcastF64:
        // Prevent using 64-bit registers on 32-bit architectures (that would
        // fail).
        if (uc.is64Bit) {
          uc.emitRM(UniOpRM.loadU64, srcGp, memPtr(srcPtr));
          uc.emit2v(op, dstVec, srcGp);
        } else {
          uc.emit2v(op, dstVec, memPtr(srcPtr));
        }

      default:
        throw StateError('not reached');
    }
  } else if (variation == 2) {
    uc.emit2v(op, dstVec, memPtr(srcPtr));
  } else if (variation == 1) {
    _vLoaduvec(uc, dstVec, memPtr(srcPtr));
    uc.emit2v(op, dstVec, dstVec);
  } else {
    final srcVec = uc.newVecWithWidth(vw, 'src_vec');
    _vLoaduvec(uc, srcVec, memPtr(srcPtr));
    uc.emit2v(op, dstVec, srcVec);
  }

  _vStoreuvec(uc, memPtr(dstPtr), dstVec);

  uc.endFunc();
  return ctx.finish();
}

// The following variations are supported:
//   - 0 - separate destination & source registers
//   - 1 - destination register is a source register as well
//   - 2 - source is a memory operand
const int kNumVariationsVVI = 3;

JitFunction createFuncVVI(
    JitContext ctx, VecWidth vw, UniOpVVI op, int imm, int variation) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(vw);

  uc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr], TypeId.void_, CallConvId.cdecl));

  final dstPtr = uc.newGpz('dst_ptr');
  final srcPtr = uc.newGpz('src_ptr');

  uc.setArg(0, dstPtr);
  uc.setArg(1, srcPtr);

  final srcVec = uc.newVecWithWidth(vw, 'src_vec');

  switch (variation) {
    case 1:
      _vLoaduvec(uc, srcVec, memPtr(srcPtr));
      uc.emit2vi(op, srcVec, srcVec, imm);
      _vStoreuvec(uc, memPtr(dstPtr), srcVec);

    case 2:
      final dstVec = uc.newVecWithWidth(vw, 'dst_vec');
      uc.emit2vi(op, dstVec, memPtr(srcPtr), imm);
      _vStoreuvec(uc, memPtr(dstPtr), dstVec);

    default:
      // There are some instructions that fill the high part of the register,
      // so just zero the destination to make sure that we can test this
      // function (that the low part is actually zeroed and doesn't contain
      // garbage).
      final dstVec = uc.newVecWithWidth(vw, 'dst_vec');
      _vZeroI(uc, dstVec);

      _vLoaduvec(uc, srcVec, memPtr(srcPtr));
      uc.emit2vi(op, dstVec, srcVec, imm);
      _vStoreuvec(uc, memPtr(dstPtr), dstVec);
  }

  uc.endFunc();
  return ctx.finish();
}

// The following variations are supported:
//   - 0 - separate destination & source registers
//   - 1 - destination register is the same as the first source register
//   - 2 - destination register is the same as the second source register
//   - 3 - separate destination & source registers, the second source is a
//         memory operand
//   - 4 - destination register is the same as the first source register,
//         second source is a memory operand
const int kNumVariationsVVV = 5;

JitFunction createFuncVVV(
    JitContext ctx, VecWidth vw, UniOpVVV op, int variation) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(vw);

  uc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr],
      TypeId.void_,
      CallConvId.cdecl));

  final dstPtr = uc.newGpz('dst_ptr');
  final src1Ptr = uc.newGpz('src1_ptr');
  final src2Ptr = uc.newGpz('src2_ptr');

  uc.setArg(0, dstPtr);
  uc.setArg(1, src1Ptr);
  uc.setArg(2, src2Ptr);

  final src1Vec = uc.newVecWithWidth(vw, 'src1_vec');
  final src2Vec = uc.newVecWithWidth(vw, 'src2_vec');

  switch (variation) {
    case 1:
      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      _vLoaduvec(uc, src2Vec, memPtr(src2Ptr));
      uc.emit3v(op, src1Vec, src1Vec, src2Vec);
      _vStoreuvec(uc, memPtr(dstPtr), src1Vec);

    case 2:
      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      _vLoaduvec(uc, src2Vec, memPtr(src2Ptr));
      uc.emit3v(op, src2Vec, src1Vec, src2Vec);
      _vStoreuvec(uc, memPtr(dstPtr), src2Vec);

    case 3:
      final dstVec = uc.newVecWithWidth(vw, 'dst_vec');
      _vZeroI(uc, dstVec);

      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      uc.emit3v(op, dstVec, src1Vec, memPtr(src2Ptr));
      _vStoreuvec(uc, memPtr(dstPtr), dstVec);

    case 4:
      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      uc.emit3v(op, src1Vec, src1Vec, memPtr(src2Ptr));
      _vStoreuvec(uc, memPtr(dstPtr), src1Vec);

    default:
      // There are some instructions that fill the high part of the register,
      // so just zero the destination to make sure that we can test this
      // function (that the low part is actually zeroed and doesn't contain
      // garbage).
      final dstVec = uc.newVecWithWidth(vw, 'dst_vec');
      _vZeroI(uc, dstVec);

      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      _vLoaduvec(uc, src2Vec, memPtr(src2Ptr));
      uc.emit3v(op, dstVec, src1Vec, src2Vec);
      _vStoreuvec(uc, memPtr(dstPtr), dstVec);
  }

  uc.endFunc();
  return ctx.finish();
}

const int kNumVariationsVVVI = 5;

JitFunction createFuncVVVI(
    JitContext ctx, VecWidth vw, UniOpVVVI op, int imm, int variation) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(vw);

  uc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr],
      TypeId.void_,
      CallConvId.cdecl));

  final dstPtr = uc.newGpz('dst_ptr');
  final src1Ptr = uc.newGpz('src1_ptr');
  final src2Ptr = uc.newGpz('src2_ptr');

  uc.setArg(0, dstPtr);
  uc.setArg(1, src1Ptr);
  uc.setArg(2, src2Ptr);

  final src1Vec = uc.newVecWithWidth(vw, 'src1_vec');
  final src2Vec = uc.newVecWithWidth(vw, 'src2_vec');

  switch (variation) {
    case 1:
      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      _vLoaduvec(uc, src2Vec, memPtr(src2Ptr));
      uc.emit3vi(op, src1Vec, src1Vec, src2Vec, imm);
      _vStoreuvec(uc, memPtr(dstPtr), src1Vec);

    case 2:
      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      _vLoaduvec(uc, src2Vec, memPtr(src2Ptr));
      uc.emit3vi(op, src2Vec, src1Vec, src2Vec, imm);
      _vStoreuvec(uc, memPtr(dstPtr), src2Vec);

    case 3:
      final dstVec = uc.newVecWithWidth(vw, 'dst_vec');
      _vZeroI(uc, dstVec);

      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      uc.emit3vi(op, dstVec, src1Vec, memPtr(src2Ptr), imm);
      _vStoreuvec(uc, memPtr(dstPtr), dstVec);

    case 4:
      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      uc.emit3vi(op, src1Vec, src1Vec, memPtr(src2Ptr), imm);
      _vStoreuvec(uc, memPtr(dstPtr), src1Vec);

    default:
      // There are some instructions that fill the high part of the register,
      // so just zero the destination to make sure that we can test this
      // function (that the low part is actually zeroed and doesn't contain
      // garbage).
      final dstVec = uc.newVecWithWidth(vw, 'dst_vec');
      _vZeroI(uc, dstVec);

      _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
      _vLoaduvec(uc, src2Vec, memPtr(src2Ptr));
      uc.emit3vi(op, dstVec, src1Vec, src2Vec, imm);
      _vStoreuvec(uc, memPtr(dstPtr), dstVec);
  }

  uc.endFunc();
  return ctx.finish();
}

// The following variations are supported:
//   - 0 - separate destination & source registers
//   - 1 - destination register is the first source register
//   - 2 - destination register is the second source register
//   - 3 - destination register is the third source register
const int kNumVariationsVVVV = 4;

JitFunction createFuncVVVV(
    JitContext ctx, VecWidth vw, UniOpVVVV op, int variation) {
  ctx.prepare();

  final uc = ctx.newUniCompiler();
  uc.initVecWidth(vw);

  uc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr],
      TypeId.void_,
      CallConvId.cdecl));

  final dstPtr = uc.newGpz('dst_ptr');
  final src1Ptr = uc.newGpz('src1_ptr');
  final src2Ptr = uc.newGpz('src2_ptr');
  final src3Ptr = uc.newGpz('src3_ptr');

  uc.setArg(0, dstPtr);
  uc.setArg(1, src1Ptr);
  uc.setArg(2, src2Ptr);
  uc.setArg(3, src3Ptr);

  final src1Vec = uc.newVecWithWidth(vw, 'src1_vec');
  final src2Vec = uc.newVecWithWidth(vw, 'src2_vec');
  final src3Vec = uc.newVecWithWidth(vw, 'src3_vec');

  _vLoaduvec(uc, src1Vec, memPtr(src1Ptr));
  _vLoaduvec(uc, src2Vec, memPtr(src2Ptr));
  _vLoaduvec(uc, src3Vec, memPtr(src3Ptr));

  switch (variation) {
    case 1:
      uc.emit4v(op, src1Vec, src1Vec, src2Vec, src3Vec);
      _vStoreuvec(uc, memPtr(dstPtr), src1Vec);

    case 2:
      uc.emit4v(op, src2Vec, src1Vec, src2Vec, src3Vec);
      _vStoreuvec(uc, memPtr(dstPtr), src2Vec);

    case 3:
      uc.emit4v(op, src3Vec, src1Vec, src2Vec, src3Vec);
      _vStoreuvec(uc, memPtr(dstPtr), src3Vec);

    default:
      // There are some instructions that fill the high part of the register,
      // so just zero the destination to make sure that we can test this
      // function (that the low part is actually zeroed and doesn't contain
      // garbage).
      final dstVec = uc.newVecWithWidth(vw, 'dst_vec');
      _vZeroI(uc, dstVec);

      uc.emit4v(op, dstVec, src1Vec, src2Vec, src3Vec);
      _vStoreuvec(uc, memPtr(dstPtr), dstVec);
  }

  uc.endFunc();
  return ctx.finish();
}

// ujit::UniCompiler - Tests - SIMD - Verification
// ===============================================

/// Native vectors passed to the JIT code: [count] vectors of [w] bytes, each
/// 16-byte aligned (as upstream's `alignas(16) VecOverlay`) and, for 256/512
/// bits, deliberately not aligned to their width.
final class _NativeVecs {
  final Pointer<Uint8> _raw;
  final List<Pointer<Uint8>> ptrs;
  final List<VecOverlay> vecs;

  _NativeVecs._(this._raw, this.ptrs, int w)
      : vecs = [for (final p in ptrs) VecOverlay.native(p, w)];

  factory _NativeVecs(int w, int count) {
    final stride = w + 64;
    final raw = pkgffi.calloc<Uint8>(stride * count + 64 + 16);
    final base = (raw.address + 63) & ~63;
    return _NativeVecs._(
        raw,
        [
          for (var i = 0; i < count; i++)
            Pointer<Uint8>.fromAddress(base + 16 + i * stride)
        ],
        w);
  }

  void free() => pkgffi.calloc.free(_raw);
}

/// Records the first failing iteration of a function (upstream reports every
/// one) and the number of failing iterations.
final class _FailureLog {
  final JitContext ctx;
  String? first;
  int count = 0;
  _FailureLog(this.ctx);

  void add(String Function() message) {
    if (count++ == 0) first = message();
  }

  void flush() {
    if (count != 0) {
      ctx.failures.add('$first\n($count of $kTestIterCount iterations failed)');
    }
  }
}

String _vvFailed(UniOpVV op, int variation, VecOverlay arg0,
    VecOverlay observed, VecOverlay expected, String assembly) {
  final (name, opInfo) = vecOpMetaVV[op]!;
  return "Operation '$name' (variation $variation) failed:\n"
      '      Input #0: ${vecStringify(arg0, opInfo.arg(0))}\n'
      '      Expected: ${vecStringify(expected, opInfo.ret)}\n'
      '      Observed: ${vecStringify(observed, opInfo.ret)}\n'
      'Assembly:\n$assembly';
}

String _vviFailed(UniOpVVI op, int variation, VecOverlay arg0,
    VecOverlay observed, VecOverlay expected, int imm, String assembly) {
  final (name, opInfo) = vecOpMetaVVI[op]!;
  return "Operation '$name' (variation $variation) failed:\n"
      '      Input #0: ${vecStringify(arg0, opInfo.arg(0))}\n'
      '      ImmValue: $imm (0x${imm.toRadixString(16).padLeft(8, '0')})\n'
      '      Expected: ${vecStringify(expected, opInfo.ret)}\n'
      '      Observed: ${vecStringify(observed, opInfo.ret)}\n'
      'Assembly:\n$assembly';
}

String _vvvFailed(UniOpVVV op, int variation, VecOverlay arg0, VecOverlay arg1,
    VecOverlay observed, VecOverlay expected, String assembly) {
  final (name, opInfo) = vecOpMetaVVV[op]!;
  return "Operation '$name' (variation $variation) failed:\n"
      '      Input #0: ${vecStringify(arg0, opInfo.arg(0))}\n'
      '      Input #1: ${vecStringify(arg1, opInfo.arg(1))}\n'
      '      Expected: ${vecStringify(expected, opInfo.ret)}\n'
      '      Observed: ${vecStringify(observed, opInfo.ret)}\n'
      'Assembly:\n$assembly';
}

String _vvviFailed(
    UniOpVVVI op,
    int variation,
    VecOverlay arg0,
    VecOverlay arg1,
    VecOverlay observed,
    VecOverlay expected,
    int imm,
    String assembly) {
  final (name, opInfo) = vecOpMetaVVVI[op]!;
  return "Operation '$name' (variation $variation) failed:\n"
      '      Input #1: ${vecStringify(arg0, opInfo.arg(0))}\n'
      '      Input #2: ${vecStringify(arg1, opInfo.arg(1))}\n'
      '      ImmValue: $imm (0x${imm.toRadixString(16).padLeft(8, '0')})\n'
      '      Expected: ${vecStringify(expected, opInfo.ret)}\n'
      '      Observed: ${vecStringify(observed, opInfo.ret)}\n'
      'Assembly:\n$assembly';
}

String _vvvvFailed(
    UniOpVVVV op,
    int variation,
    VecOverlay arg0,
    VecOverlay arg1,
    VecOverlay arg2,
    VecOverlay observed,
    VecOverlay expected,
    String assembly) {
  final (name, opInfo) = vecOpMetaVVVV[op]!;
  return "Operation '$name' (variation $variation) failed\n"
      '      Input #1: ${vecStringify(arg0, opInfo.arg(0))}\n'
      '      Input #2: ${vecStringify(arg1, opInfo.arg(1))}\n'
      '      Input #3: ${vecStringify(arg2, opInfo.arg(2))}\n'
      '      Expected: ${vecStringify(expected, opInfo.ret)}\n'
      '      Observed: ${vecStringify(observed, opInfo.ret)}\n'
      'Assembly:\n$assembly';
}

// ujit::UniCompiler - Tests - Integer Operations - VV
// ===================================================

void testVecopVV(JitContext ctx, VecWidth vw, UniOpVV op, VVOp genericOp,
    [int variation = 0, Constraint constraint = const ConstraintNone()]) {
  final kW = byteWidthFromVecWidth(vw);

  final compiledApply = createFuncVV(ctx, vw, op, variation);
  final assembly = ctx.loggerContent();
  _trace(op, variation, assembly);
  if (!ctx.execute) return;
  final call =
      compiledApply.pointer.cast<NativeFunction<_VVN>>().asFunction<_VVD>();
  final dg = DataGenInt(kRandomSeed);

  final opInfo = vecOpMetaVV[op]!.$2;
  final mem = _NativeVecs(kW, 2);
  final observed = mem.vecs[0], a = mem.vecs[1];
  final log = _FailureLog(ctx);

  for (var iter = 0; iter < kTestIterCount; iter++) {
    a.clear();
    observed.clear();

    fillRandomData(dg, a, opInfo.arg(0));
    constraint.apply(a);

    call(mem.ptrs[0], mem.ptrs[1]);
    final expected = genericOp(a);

    if (!vecEq(observed, expected, opInfo.ret)) {
      log.add(() => _vvFailed(op, variation, a, observed, expected, assembly));
    }
  }

  log.flush();
  mem.free();
  ctx.rt.release(compiledApply);
}

// ujit::UniCompiler - Tests - SIMD - Integer Operations - VVI
// ===========================================================

void testVecopVVI(
    JitContext ctx, VecWidth vw, UniOpVVI op, VVIOp genericOp, int imm,
    [int variation = 0, Constraint constraint = const ConstraintNone()]) {
  final kW = byteWidthFromVecWidth(vw);

  final compiledApply = createFuncVVI(ctx, vw, op, imm, variation);
  final assembly = ctx.loggerContent();
  _trace(op, variation, assembly);
  if (!ctx.execute) return;
  final call =
      compiledApply.pointer.cast<NativeFunction<_VVN>>().asFunction<_VVD>();
  final dg = DataGenInt(kRandomSeed);

  final opInfo = vecOpMetaVVI[op]!.$2;
  final mem = _NativeVecs(kW, 2);
  final observed = mem.vecs[0], a = mem.vecs[1];
  final log = _FailureLog(ctx);

  for (var iter = 0; iter < kTestIterCount; iter++) {
    a.clear();
    observed.clear();

    fillRandomData(dg, a, opInfo.arg(0));
    constraint.apply(a);

    call(mem.ptrs[0], mem.ptrs[1]);
    final expected = genericOp(a, imm);

    if (!vecEq(observed, expected, opInfo.ret)) {
      log.add(() =>
          _vviFailed(op, variation, a, observed, expected, imm, assembly));
    }
  }

  log.flush();
  mem.free();
  ctx.rt.release(compiledApply);
}

// ujit::UniCompiler - Tests - SIMD - Integer Operations - VVV
// ===========================================================

void testVecopVVV(JitContext ctx, VecWidth vw, UniOpVVV op, VVVOp genericOp,
    [int variation = 0, Constraint constraint = const ConstraintNone()]) {
  final kW = byteWidthFromVecWidth(vw);

  final compiledApply = createFuncVVV(ctx, vw, op, variation);
  final assembly = ctx.loggerContent();
  _trace(op, variation, assembly);
  if (!ctx.execute) return;
  final call =
      compiledApply.pointer.cast<NativeFunction<_VVVN>>().asFunction<_VVVD>();
  final dg = DataGenInt(kRandomSeed);

  final opInfo = vecOpMetaVVV[op]!.$2;
  final mem = _NativeVecs(kW, 3);
  final observed = mem.vecs[0], a = mem.vecs[1], b = mem.vecs[2];
  final log = _FailureLog(ctx);

  for (var iter = 0; iter < kTestIterCount; iter++) {
    a.clear();
    b.clear();
    observed.clear();

    fillRandomData(dg, a, opInfo.arg(0));
    fillRandomData(dg, b, opInfo.arg(1));
    constraint.apply(a);
    constraint.apply(b);

    call(mem.ptrs[0], mem.ptrs[1], mem.ptrs[2]);
    final expected = genericOp(a, b);

    if (!vecEq(observed, expected, opInfo.ret)) {
      log.add(
          () => _vvvFailed(op, variation, a, b, observed, expected, assembly));
    }
  }

  log.flush();
  mem.free();
  ctx.rt.release(compiledApply);
}

// ujit::UniCompiler - Tests - SIMD - Integer Operations - VVVI
// ============================================================

void testVecopVVVI(
    JitContext ctx, VecWidth vw, UniOpVVVI op, VVVIOp genericOp, int imm,
    [int variation = 0, Constraint constraint = const ConstraintNone()]) {
  final kW = byteWidthFromVecWidth(vw);

  final compiledApply = createFuncVVVI(ctx, vw, op, imm, variation);
  final assembly = ctx.loggerContent();
  _trace(op, variation, assembly);
  if (!ctx.execute) return;
  final call =
      compiledApply.pointer.cast<NativeFunction<_VVVN>>().asFunction<_VVVD>();
  final dg = DataGenInt(kRandomSeed);

  final opInfo = vecOpMetaVVVI[op]!.$2;
  final mem = _NativeVecs(kW, 3);
  final observed = mem.vecs[0], a = mem.vecs[1], b = mem.vecs[2];
  final log = _FailureLog(ctx);

  for (var iter = 0; iter < kTestIterCount; iter++) {
    a.clear();
    b.clear();
    observed.clear();

    fillRandomData(dg, a, opInfo.arg(0));
    fillRandomData(dg, b, opInfo.arg(1));
    constraint.apply(a);
    constraint.apply(b);

    call(mem.ptrs[0], mem.ptrs[1], mem.ptrs[2]);
    final expected = genericOp(a, b, imm);

    if (!vecEq(observed, expected, opInfo.ret)) {
      log.add(() =>
          _vvviFailed(op, variation, a, b, observed, expected, imm, assembly));
    }
  }

  log.flush();
  mem.free();
  ctx.rt.release(compiledApply);
}

// ujit::UniCompiler - Tests - SIMD - Integer Operations - VVVV
// ============================================================

void testVecopVVVV(JitContext ctx, VecWidth vw, UniOpVVVV op, VVVVOp genericOp,
    [int variation = 0, Constraint constraint = const ConstraintNone()]) {
  final kW = byteWidthFromVecWidth(vw);

  final compiledApply = createFuncVVVV(ctx, vw, op, variation);
  final assembly = ctx.loggerContent();
  _trace(op, variation, assembly);
  if (!ctx.execute) return;
  final call =
      compiledApply.pointer.cast<NativeFunction<_VVVVN>>().asFunction<_VVVVD>();
  final dg = DataGenInt(kRandomSeed);

  final opInfo = vecOpMetaVVVV[op]!.$2;
  final mem = _NativeVecs(kW, 4);
  final observed = mem.vecs[0], a = mem.vecs[1], b = mem.vecs[2];
  final c = mem.vecs[3];
  final log = _FailureLog(ctx);

  for (var iter = 0; iter < kTestIterCount; iter++) {
    a.clear();
    b.clear();
    c.clear();
    observed.clear();

    fillRandomData(dg, a, opInfo.arg(0));
    fillRandomData(dg, b, opInfo.arg(1));
    fillRandomData(dg, c, opInfo.arg(2));
    constraint.apply(a);
    constraint.apply(b);
    constraint.apply(c);

    call(mem.ptrs[0], mem.ptrs[1], mem.ptrs[2], mem.ptrs[3]);
    final expected = genericOp(a, b, c);

    if (!vecEq(observed, expected, opInfo.ret)) {
      log.add(() =>
          _vvvvFailed(op, variation, a, b, c, observed, expected, assembly));
    }
  }

  log.flush();
  mem.free();
  // Upstream does not release the VVVV functions.
}
