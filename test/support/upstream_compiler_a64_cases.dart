// The `compile()` bodies of the AArch64 compiler tests of upstream asmjit
// (asmjit-testing/tests/asmjit_test_compiler_a64.cpp, `A64Test_*`), in the
// order of upstream `compiler_add_a64_tests()`; see
// upstream_compiler_cases.dart.
import 'package:asmjit/asmjit.dart';

import 'upstream_compiler_cases.dart';

typedef _A64Body = void Function(A64Compiler cc, CaseFunctions fns);

UpstreamCompilerCase _case(String name, _A64Body body) =>
    UpstreamCompilerCase(name, (cc, fns) => body(cc as A64Compiler, fns));

/// The upstream AArch64 compiler test cases (104, the names and order of
/// test/data/asmjit_compiler_a64-linux.txt).
final List<UpstreamCompilerCase> a64CompilerCases = [
  for (var i = 0; i <= 16; i++)
    for (final preserveFp in [true, false])
      _case('GpArgs {NumArgs=$i PreserveFP=${preserveFp ? 'Y' : 'N'}}',
          (cc, fns) => _gpArgs(cc, i, preserveFp)),
  for (var i = 2; i < 64; i++)
    _case('GpRegs {NumRegs=$i}', (cc, fns) => _manyRegs(cc, i)),
  _case('Simd1', _simd1),
  _case('Adr', _adr),
  _case('Branch1', _branch1),
  _case('Invoke1', _invoke1),
  _case('Invoke2', (cc, fns) => _invoke23(cc, fns, false)),
  _case('Invoke3', (cc, fns) => _invoke23(cc, fns, true)),
  _case('JumpTable {Unknown Target}', (cc, fns) => _jumpTable(cc, false)),
  _case('JumpTable {Annotated}', (cc, fns) => _jumpTable(cc, true)),
];

void _gpArgs(A64Compiler cc, int argCount, bool preserveFp) {
  final signature = FuncSignature()..setRet(TypeId.int32);
  for (var i = 0; i < argCount; i++) {
    signature.addArg(TypeId.int32);
  }

  final funcNode = cc.addFunc(signature);
  if (preserveFp) funcNode.frame.setPreservedFP();

  A64Gp sum;
  if (argCount != 0) {
    sum = cc.newGp32('i0');
    funcNode.setArg(0, 0, sum);
    for (var i = 1; i < argCount; i++) {
      final iReg = cc.newGp32('i$i');
      funcNode.setArg(i, 0, iReg);
      cc.inst(A64InstId.kAdd, [sum, sum, iReg]);
    }
  } else {
    sum = cc.newGp32('i');
    cc.mov(sum, Imm(0));
  }

  cc
    ..ret(sum)
    ..endFunc();
}

void _simd1(A64Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));

  final dst = cc.newGpPtr('dst');
  final src1 = cc.newGpPtr('src1');
  final src2 = cc.newGpPtr('src2');

  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, src1);
  funcNode.setArg(2, 0, src2);

  final v1 = cc.newVecQ('vec1');
  final v2 = cc.newVecQ('vec2');
  final v3 = cc.newVecQ('vec3');

  cc
    ..inst(A64InstId.kLdr, [v2, A64Mem.base(src1)])
    ..inst(A64InstId.kLdr, [v3, A64Mem.base(src2)])
    ..inst(A64InstId.kAdd, [
      A64Vec(v1.id, 128, A64Layout.b16),
      A64Vec(v2.id, 128, A64Layout.b16),
      A64Vec(v3.id, 128, A64Layout.b16),
    ])
    ..inst(A64InstId.kStr, [v1, A64Mem.base(dst)])
    ..endFunc();
}

/// `A64Test_ManyRegs`.
void _manyRegs(A64Compiler cc, int regCount) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  final regs = <A64Gp>[];
  for (var i = 0; i < regCount; i++) {
    regs.add(cc.newGp32('reg$i'));
    cc.mov(regs[i], Imm(i + 1));
  }

  final sum = cc.newGp32('sum');
  cc.mov(sum, Imm(0));

  for (var i = 0; i < regCount; i++) {
    cc.inst(A64InstId.kAdd, [sum, sum, regs[i]]);
  }

  cc
    ..ret(sum)
    ..endFunc();
}

void _adr(A64Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  final addr = cc.newGpPtr('addr');
  final val = cc.newGpPtr('val');

  final lTable = cc.newLabel();

  cc
    ..inst(A64InstId.kAdr, [addr, LabelOp(lTable)])
    ..inst(A64InstId.kLdrsw, [val, A64Mem.baseOffset(addr, 8)])
    ..ret(val)
    ..endFunc();

  // `embed_int32(1)` ... `embed_int32(5)`.
  cc.bind(lTable);
  for (var i = 1; i <= 5; i++) {
    cc.embedData([i, 0, 0, 0], typeSize: 4);
  }
}

void _branch1(A64Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));

  final p = cc.newGpPtr('p');
  final count = cc.newGpPtr('count');
  final i = cc.newGpPtr('i');
  final l = cc.newLabel();

  funcNode.setArg(0, 0, p);
  funcNode.setArg(1, 0, count);

  cc
    ..mov(i, Imm(0))
    ..bind(l)
    ..inst(A64InstId.kStrb, [i.w, A64Mem.baseIndex(p, i)])
    ..inst(A64InstId.kAdd, [i, i, Imm(1)])
    ..inst(A64InstId.kCmp, [i, count])
    // `b_ne(L)`.
    ..inst(A64InstId.kB_cond, [A64CondOp(A64Cond.ne), LabelOp(l)],
        type: NodeType.jump)
    ..endFunc();
}

void _invoke1(A64Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.uint32, TypeId.uint32], TypeId.uint32));

  final x = cc.newGp32('x');
  final y = cc.newGp32('y');
  final r = cc.newGp32('r');
  final fn = cc.newGpPtr('fn');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc.mov(fn, Imm(fns.address('called_fn')));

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
void _invoke23(A64Compiler cc, CaseFunctions fns, bool swap) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.float64));

  final x = cc.newVecD('x');
  final y = cc.newVecD('y');
  final r = cc.newVecD('r');
  final fn = cc.newGpPtr('fn');

  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);

  cc.mov(fn, Imm(fns.address('called_fn')));

  cc.invoke(
      fn, FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.float64))
    ..setArg(0, swap ? y : x)
    ..setArg(1, swap ? x : y)
    ..setRet(0, r);

  cc
    ..ret(r)
    ..endFunc();
}

/// `A64Test_JumpTable`.
void _jumpTable(A64Compiler cc, bool annotated) {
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
    ..inst(A64InstId.kAdr, [target, LabelOp(lTable)])
    ..inst(A64InstId.kLdrsw, [
      offset,
      A64Mem.baseIndex(target, op, shift: 2, extend: A64Shift.sxtw.encoding)
    ])
    ..inst(A64InstId.kAdd, [target, target, offset]);

  // JumpAnnotation allows to annotate all possible jump targets of
  // instructions where it cannot be deduced from operands.
  if (annotated) {
    final annotation = cc.newJumpAnnotation()
      ..addLabel(lAdd)
      ..addLabel(lSub)
      ..addLabel(lMul)
      ..addLabel(lDiv);
    cc.br(target, annotation);
  } else {
    cc.br(target);
  }

  cc
    ..bind(lAdd)
    ..fadd(a, a, b)
    ..inst(A64InstId.kB, [LabelOp(lEnd)], type: NodeType.jump)
    ..bind(lSub)
    ..fsub(a, a, b)
    ..inst(A64InstId.kB, [LabelOp(lEnd)], type: NodeType.jump)
    ..bind(lMul)
    ..fmul(a, a, b)
    ..inst(A64InstId.kB, [LabelOp(lEnd)], type: NodeType.jump)
    ..bind(lDiv)
    ..fdiv(a, a, b)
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
