// The `compile()` bodies of the x86 compiler tests of upstream asmjit
// (asmjit-testing/tests/asmjit_test_compiler_x86.cpp, `X86Test_*`), in the
// order of upstream `compiler_add_x86_tests()`; see
// upstream_compiler_cases.dart.
import 'package:asmjit/asmjit.dart';

import 'upstream_compiler_cases.dart';

typedef _X86Body = void Function(X86Compiler cc, CaseFunctions fns);

UpstreamCompilerCase _case(String name, _X86Body body) =>
    UpstreamCompilerCase(name, (cc, fns) => body(cc as X86Compiler, fns));

/// `imm((void*)fn)`.
Imm _fn(CaseFunctions fns, String name) => Imm(fns.address(name));

/// `index.clone_as(base)`.
X86Gp _cloneAs(X86Gp index, X86Gp base) =>
    base.size == 8 ? index.as64 : index.as32;

/// The upstream x86 compiler test cases (145, the names and order of
/// test/data/asmjit_compiler_x64-sysv.txt).
final List<UpstreamCompilerCase> x86CompilerCases = [
  _case('NoCode', _noCode),
  _case('NoAlign', _noAlign),
  _case('IndirectBranchProtection', _indirectBranchProtection),
  for (var i = 0; i <= 16; i++)
    for (var a = 16; a <= 32; a += 16)
      for (final preserveFp in [true, false])
        _case(
            'AlignBase {NumArgs=$i Alignment=$a '
            'PreserveFP=${preserveFp ? 'Y' : 'N'}}',
            (cc, fns) => _alignBase(cc, i, a, preserveFp)),
  _case('JumpMerge', _jumpMerge),
  _case('JumpCross', _jumpCross),
  _case('JumpMany', _jumpMany),
  _case('JumpUnreachable1', _jumpUnreachable1),
  _case('JumpUnreachable2', _jumpUnreachable2),
  _case('JumpTable {Unknown Reg/Mem}', (cc, fns) => _jumpTable1(cc, false)),
  _case('JumpTable {Annotated}', (cc, fns) => _jumpTable1(cc, true)),
  _case('JumpTable {Jumping to Begin}', _jumpTable2),
  _case('JumpTable {Jumping to a single label}', _jumpTable3),
  _case(
      'JumpTable {Jumping to a single label and multiple labels}', _jumpTable4),
  _case('AllocBase', _allocBase),
  _case('AllocMany1', _allocMany1),
  _case('AllocMany2', _allocMany2),
  _case('AllocInt8', _allocInt8),
  _case('AllocUnhandledArg', _allocUnhandledArg),
  _case('AllocArgsIntPtr', _allocArgsIntPtr),
  _case('AllocArgsFloat', _allocArgsFloat),
  _case('AllocArgsDouble', _allocArgsDouble),
  _case('AllocArgsVec', _allocArgsVec),
  _case('AllocRetFloat1', _allocRetFloat1),
  _case('AllocRetFloat2', _allocRetFloat2),
  _case('AllocRetDouble1', _allocRetDouble1),
  _case('AllocRetDouble2', _allocRetDouble2),
  _case('AllocStack', _allocStack),
  _case('Imul1', _imul1),
  _case('Imul2', _imul2),
  _case('Idiv1', _idiv1),
  _case('Setz', _setz),
  _case('ShlRor', _shlRor),
  _case('GpbLo1', _gpbLo1),
  _case('GpbLo2', _gpbLo2),
  _case('RepMovsb', _repMovsb),
  _case('IfElse1', _ifElse1),
  _case('IfElse2', _ifElse2),
  _case('IfElse3', _ifElse3),
  _case('IfElse4', _ifElse4),
  _case('Memcpy', _memcpy),
  _case('ExtraBlock', _extraBlock),
  _case('AlphaBlend', (cc, fns) => _generateSseAlphaBlend(cc)),
  _case('AVX512_KK', _avx512Kk),
  _case('AVX512_TernLog', _avx512TernLog),
  _case('FuncArgInt8', _funcArgInt8),
  _case('FuncCallBase1', _funcCallBase1),
  _case('FuncCallBase2', _funcCallBase2),
  _case('FuncCallStd', _funcCallStd),
  _case('FuncCallFast', _funcCallFast),
  _case('FuncCallSIMD {__cdecl}', compileFuncCallSimd),
  // Upstream only adds it when built by MSVC; tool/upstream_compiler adds it
  // to the Windows configurations.
  _case('FuncCallSIMD {__vectorcall}',
      (cc, fns) => compileFuncCallSimd(cc, fns, useVectorCall: true)),
  _case('FuncCallLight', _funcCallLight),
  _case('FuncCallManyArgs', _funcCallManyArgs),
  _case('FuncCallDuplicateArgs', _funcCallDuplicateArgs),
  _case('FuncCallImmArgs', _funcCallImmArgs),
  _case('FuncCallPtrArgs', _funcCallPtrArgs),
  _case('FuncCallRefArgs', _funcCallRefArgs),
  _case('FuncCallFloatAsXmmRet', _funcCallFloatAsXmmRet),
  _case('FuncCallDoubleAsXmmRet', _funcCallDoubleAsXmmRet),
  _case('FuncCallConditional', _funcCallConditional),
  _case('FuncCallMultiple', _funcCallMultiple),
  _case('FuncCallRecursive', _funcCallRecursive),
  _case('FuncCallVarArg1', _funcCallVarArg1),
  _case('FuncCallVarArg2', _funcCallVarArg2),
  _case('FuncCallInt64Arg', _funcCallInt64Arg),
  _case('FuncCallMisc1', _funcCallMisc1),
  _case('FuncCallMisc2', (cc, fns) => _funcCallMisc23(cc, fns, false)),
  _case('FuncCallMisc3', (cc, fns) => _funcCallMisc23(cc, fns, true)),
  _case('FuncCallMisc4', _funcCallMisc4),
  _case('FuncCallMisc5', _funcCallMisc5),
  _case('FuncCallMisc6', _funcCallMisc6),
  _case('FuncCallAVXClobber', _funcCallAvxClobber),
  _case('VecToScalar', _vecToScalar),
  _case('MiscLocalConstPool',
      (cc, fns) => _miscConstPool(cc, ConstPoolScope.local)),
  _case('MiscGlobalConstPool',
      (cc, fns) => _miscConstPool(cc, ConstPoolScope.global)),
  _case('MiscMultiRet', _miscMultiRet),
  _case('MiscMultiFunc', _miscMultiFunc),
  _case('MiscUnfollow', _miscUnfollow),
];

// =============================================================================
// Base
// =============================================================================

void _noCode(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([]));
  cc.endFunc();
}

void _noAlign(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([]));
  cc.align(AlignMode.code, 0);
  cc.align(AlignMode.code, 1);
  cc.endFunc();
}

void _indirectBranchProtection(X86Compiler cc, CaseFunctions fns) {
  final func = cc.addFunc(FuncSignature.build([]));
  func.addAttributes(FuncAttributes.kIndirectBranchProtection);
  cc.endFunc();
}

void _alignBase(X86Compiler cc, int argCount, int alignment, bool preserveFp) {
  final funcNode = cc.addFunc(FuncSignature.build(
      List.filled(argCount, TypeId.int32), TypeId.int32, CallConvId.cdecl));
  if (preserveFp) funcNode.frame.setPreservedFP();

  final gpVar = cc.newGpPtr('gp_var');
  X86Gp? gpSum;
  final stack = cc.newStack(alignment, alignment);

  // Do a sum of arguments to verify a possible relocation when misaligned.
  for (var i = 0; i < argCount; i++) {
    final gpArg = cc.newGp32('gp_arg$i');
    funcNode.setArg(i, 0, gpArg);
    if (i == 0) {
      gpSum = gpArg;
    } else {
      cc.add(gpSum!, gpArg);
    }
  }

  // Check alignment of the stack (has to be 16).
  cc
    ..lea(gpVar, stack)
    ..and_(gpVar, Imm(alignment - 1));

  // Add a sum of all arguments to check if they are correct.
  if (argCount != 0) cc.or_(gpVar.as32, gpSum!);

  cc
    ..ret(gpVar)
    ..endFunc();
}

// =============================================================================
// Jump
// =============================================================================

void _jumpMerge(X86Compiler cc, CaseFunctions fns) {
  final l0 = cc.newLabel();
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final lEnd = cc.newLabel();

  final dst = cc.newGpPtr('dst');
  final val = cc.newGp32('val');

  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.uintPtr, TypeId.int32], TypeId.void_));
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, val);

  cc
    ..cmp(val, Imm(0))
    ..je(l2)
    ..cmp(val, Imm(1))
    ..je(l1)
    ..cmp(val, Imm(2))
    ..je(l0)
    ..mov(X86Mem.base(dst, size: 4), val)
    ..jmp(lEnd)
    // On purpose. This tests whether the CFG constructs a single basic-block
    // from multiple labels next to each other.
    ..bind(l0)
    ..bind(l1)
    ..bind(l2)
    ..mov(X86Mem.base(dst, size: 4), Imm(0))
    ..bind(lEnd)
    ..endFunc();
}

void _jumpCross(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([]));
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final l3 = cc.newLabel();
  cc
    ..jmp(l2)
    ..bind(l1)
    ..jmp(l3)
    ..bind(l2)
    ..jmp(l1)
    ..bind(l3)
    ..endFunc();
}

void _jumpMany(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));
  for (var i = 0; i < 1000; i++) {
    final l = cc.newLabel();
    cc
      ..jmp(l)
      ..bind(l);
  }
  final ret = cc.newGp32('ret');
  cc
    ..xor_(ret, ret)
    ..ret(ret)
    ..endFunc();
}

void _jumpUnreachable1(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([]));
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
    ..jmp(l1)
    ..bind(l5)
    ..mov(v0, Imm(0))
    ..bind(l6)
    ..jmp(l3)
    ..mov(v1, Imm(1))
    ..jmp(l1)
    ..bind(l4)
    ..jmp(l2)
    ..bind(l7)
    ..add(v0, v1)
    ..align(AlignMode.code, 16)
    ..bind(l1)
    ..ret()
    ..endFunc();
}

void _jumpUnreachable2(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([]));
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final v0 = cc.newGp32('v0');
  final v1 = cc.newGp32('v1');
  cc
    ..jmp(l1)
    ..bind(l2)
    ..mov(v0, Imm(1))
    ..mov(v1, Imm(2))
    ..cmp(v0, v1)
    ..jz(l2)
    ..jmp(l1)
    ..bind(l1)
    ..ret()
    ..endFunc();
}

/// `X86Test_JumpTable1`.
void _jumpTable1(X86Compiler cc, bool annotated) {
  final a = cc.newXmmSs('a');
  final b = cc.newXmmSs('b');
  final op = cc.newGp32('op');
  final target = cc.newGpPtr('target');
  final offset = cc.newGpPtr('offset');

  final lTable = cc.newLabel();
  final lAdd = cc.newLabel();
  final lSub = cc.newLabel();
  final lMul = cc.newLabel();
  final lDiv = cc.newLabel();
  final lEnd = cc.newLabel();

  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.float32, TypeId.float32, TypeId.uint32], TypeId.float32));
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);
  funcNode.setArg(2, 0, op);

  cc.lea(offset, X86Mem(label: lTable));
  final entry = X86Mem(
      base: offset, index: _cloneAs(op, offset), scale: 4, size: 4); // dword
  if (cc.environment.is64Bit) {
    cc.movsxd(target, entry);
  } else {
    cc.mov(target, entry);
  }
  cc.add(target, offset);

  // JumpAnnotation allows to annotate all possible jump targets of
  // instructions where it cannot be deduced from operands.
  if (annotated) {
    final annotation = cc.newJumpAnnotation()
      ..addLabel(lAdd)
      ..addLabel(lSub)
      ..addLabel(lMul)
      ..addLabel(lDiv);
    cc.jmpIndirect(target, annotation);
  } else {
    cc.jmpIndirect(target);
  }

  cc
    ..bind(lAdd)
    ..addss(a, b)
    ..jmp(lEnd)
    ..bind(lSub)
    ..subss(a, b)
    ..jmp(lEnd)
    ..bind(lMul)
    ..mulss(a, b)
    ..jmp(lEnd)
    ..bind(lDiv)
    ..divss(a, b)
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

void _jumpTable2(X86Compiler cc, CaseFunctions fns) {
  final result = cc.newGp32('result');
  final value = cc.newGp32('value');
  final target = cc.newGpPtr('target');
  final offset = cc.newGpPtr('offset');

  final lTable = cc.newLabel();
  final lBegin = cc.newLabel();
  final lCase0 = cc.newLabel();
  final lCase1 = cc.newLabel();
  final lEnd = cc.newLabel();

  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, value);

  cc
    ..bind(lBegin)
    ..lea(offset, X86Mem(label: lTable));
  final entry =
      X86Mem(base: offset, index: _cloneAs(value, offset), scale: 4, size: 4);
  if (cc.environment.is64Bit) {
    cc.movsxd(target, entry);
  } else {
    cc.mov(target, entry);
  }
  cc.add(target, offset);

  {
    final annotation = cc.newJumpAnnotation()
      ..addLabel(lCase0)
      ..addLabel(lCase1)
      ..addLabel(lBegin); // Never used, just for the purpose of the test.
    cc
      ..jmpIndirect(target, annotation)
      ..bind(lCase0)
      ..mov(result, Imm(0))
      ..jmp(lEnd)
      ..bind(lCase1)
      ..mov(result, Imm(1))
      ..jmp(lEnd);
  }

  cc
    ..bind(lEnd)
    ..ret(result)
    ..endFunc();

  cc
    ..bind(lTable)
    ..embedLabelDelta(lCase0, lTable, 4)
    ..embedLabelDelta(lCase1, lTable, 4);
}

void _jumpTable3(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  final lTarget = cc.newLabel();
  final target = cc.newGpPtr('target');
  final result = cc.newGp32('result');

  final annotation = cc.newJumpAnnotation()..addLabel(lTarget);

  cc
    ..lea(target, X86Mem(label: lTarget))
    ..jmpIndirect(target, annotation)
    ..bind(lTarget)
    ..mov(result, Imm(1234))
    ..ret(result)
    ..endFunc();
}

void _jumpTable4(X86Compiler cc, CaseFunctions fns) {
  final result = cc.newGp32('result');
  final condition = cc.newGp32('condition');

  final func = cc.addFunc(FuncSignature.build([TypeId.int32], TypeId.int32));
  func.setArg(0, 0, condition);

  final lNonZero = cc.newLabel();
  cc
    ..test(condition, condition)
    ..jnz(lNonZero);

  {
    final annotation = cc.newJumpAnnotation();
    final lTarget = cc.newLabel();
    annotation.addLabel(lTarget);

    final target = cc.newGpPtr('target');
    cc
      ..lea(target, X86Mem(label: lTarget))
      ..jmpIndirect(target, annotation)
      ..bind(lTarget)
      ..mov(result, Imm(1234))
      ..ret(result);
  }

  {
    final annotation = cc.newJumpAnnotation();
    final lTarget1 = cc.newLabel();
    final lTarget2 = cc.newLabel();
    annotation
      ..addLabel(lTarget1)
      ..addLabel(lTarget2);

    cc.bind(lNonZero);
    final target = cc.newGpPtr('target');
    cc
      ..lea(target, X86Mem(label: lTarget1))
      ..jmpIndirect(target, annotation)
      ..bind(lTarget1)
      ..mov(result, Imm(4321))
      ..ret(result)
      // Never executed.
      ..bind(lTarget2)
      ..mov(result, Imm(0))
      ..ret(result);
  }

  cc.endFunc();
}

// =============================================================================
// Alloc
// =============================================================================

void _allocBase(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));
  final v0 = cc.newGp32('v0');
  final v1 = cc.newGp32('v1');
  final v2 = cc.newGp32('v2');
  final v3 = cc.newGp32('v3');
  final v4 = cc.newGp32('v4');
  cc
    ..xor_(v0, v0)
    ..mov(v1, Imm(1))
    ..mov(v2, Imm(2))
    ..mov(v3, Imm(3))
    ..mov(v4, Imm(4))
    ..add(v0, v1)
    ..add(v0, v2)
    ..add(v0, v3)
    ..add(v0, v4)
    ..ret(v0)
    ..endFunc();
}

void _allocMany1(X86Compiler cc, CaseFunctions fns) {
  const kCount = 8;
  final a0 = cc.newGpPtr('a0');
  final a1 = cc.newGpPtr('a1');
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));
  funcNode.setArg(0, 0, a0);
  funcNode.setArg(1, 0, a1);

  // Create some variables.
  final t = cc.newGp32('t');

  // Setup variables (use mov with reg/imm to se if register allocator
  // works).
  final x = [for (var i = 0; i < kCount; i++) cc.newGp32('x$i')];
  for (var i = 0; i < kCount; i++) {
    cc.mov(x[i], Imm(i + 1));
  }
  // Make sum (addition).
  cc.xor_(t, t);
  for (var i = 0; i < kCount; i++) {
    cc.add(t, x[i]);
  }
  // Store result to a given pointer in first argument.
  cc.mov(X86Mem.base(a0, size: 4), t);
  // Clear t.
  cc.xor_(t, t);
  // Make sum (subtraction).
  for (var i = 0; i < kCount; i++) {
    cc.sub(t, x[i]);
  }
  // Store result to a given pointer in second argument.
  cc.mov(X86Mem.base(a1, size: 4), t);
  // End of function.
  cc.endFunc();
}

void _allocMany2(X86Compiler cc, CaseFunctions fns) {
  final a = cc.newGpPtr('a');
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.uintPtr], TypeId.void_));
  funcNode.setArg(0, 0, a);

  final v = [for (var i = 0; i < 32; i++) cc.newGp32('v$i')];
  for (var i = 0; i < 32; i++) {
    cc.xor_(v[i], v[i]);
  }

  final x = cc.newGp32('x');
  final l = cc.newLabel();

  cc
    ..mov(x, Imm(32))
    ..bind(l);
  for (var i = 0; i < 32; i++) {
    cc.add(v[i], Imm(i));
  }
  cc
    ..dec(x)
    ..jnz(l);
  for (var i = 0; i < 32; i++) {
    cc.mov(X86Mem.baseDisp(a, i * 4, size: 4), v[i]);
  }
  cc.endFunc();
}

void _allocInt8(X86Compiler cc, CaseFunctions fns) {
  final x = cc.newGp8('x');
  final y = cc.newGp32('y');
  final funcNode = cc.addFunc(FuncSignature.build([TypeId.int8], TypeId.int32));
  funcNode.setArg(0, 0, x);
  cc
    ..movsx(y, x)
    ..ret(y)
    ..endFunc();
}

void _allocUnhandledArg(X86Compiler cc, CaseFunctions fns) {
  final x = cc.newGp32('x');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(2, 0, x);
  cc
    ..ret(x)
    ..endFunc();
}

void _allocArgsIntPtr(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build(List.filled(8, TypeId.uintPtr), TypeId.void_));
  final v = <X86Gp>[];
  for (var i = 0; i < 8; i++) {
    v.add(cc.newGpPtr('var$i'));
    funcNode.setArg(i, 0, v[i]);
  }
  for (var i = 0; i < 8; i++) {
    cc.add(v[i], Imm(i + 1));
  }
  // Move some data into buffer provided by arguments so we can verify if it
  // really works without looking into assembler output.
  for (var i = 0; i < 8; i++) {
    cc.add(X86Mem.base(v[i], size: 1), Imm(i + 1));
  }
  cc.endFunc();
}

void _allocArgsFloat(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(FuncSignature.build(
      [...List.filled(7, TypeId.float32), TypeId.uintPtr], TypeId.void_));
  final p = cc.newGpPtr('p');
  final xv = <X86Xmm>[];
  for (var i = 0; i < 7; i++) {
    xv.add(cc.newXmmSs('xv$i'));
    funcNode.setArg(i, 0, xv[i]);
  }
  funcNode.setArg(7, 0, p);
  for (var i = 1; i < 7; i++) {
    cc.addss(xv[0], xv[i]);
  }
  cc
    ..movss(X86Mem.base(p), xv[0])
    ..endFunc();
}

void _allocArgsDouble(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(FuncSignature.build(
      [...List.filled(7, TypeId.float64), TypeId.uintPtr], TypeId.void_));
  final p = cc.newGpPtr('p');
  final xv = <X86Xmm>[];
  for (var i = 0; i < 7; i++) {
    xv.add(cc.newXmmSd('xv$i'));
    funcNode.setArg(i, 0, xv[i]);
  }
  funcNode.setArg(7, 0, p);
  for (var i = 1; i < 7; i++) {
    cc.addsd(xv[0], xv[i]);
  }
  cc
    ..movsd(X86Mem.base(p), xv[0])
    ..endFunc();
}

void _allocArgsVec(X86Compiler cc, CaseFunctions fns) {
  final a = cc.newXmm('xmm_a');
  final b = cc.newXmm('xmm_b');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32x4, TypeId.int32x4], TypeId.int32x4)); // Type::Vec128
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);
  cc
    ..paddb(a, b)
    ..ret(a)
    ..endFunc();
}

void _allocRetFloat1(X86Compiler cc, CaseFunctions fns) {
  final x = cc.newXmmSs('x');
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.float32], TypeId.float32));
  funcNode.setArg(0, 0, x);
  cc
    ..ret(x)
    ..endFunc();
}

void _allocRetFloat2(X86Compiler cc, CaseFunctions fns) {
  final x = cc.newXmmSs('x');
  final y = cc.newXmmSs('y');
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.float32, TypeId.float32], TypeId.float32));
  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);
  cc
    ..addss(x, y)
    ..ret(x)
    ..endFunc();
}

void _allocRetDouble1(X86Compiler cc, CaseFunctions fns) {
  final x = cc.newXmmSd('x');
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.float64], TypeId.float64));
  funcNode.setArg(0, 0, x);
  cc
    ..ret(x)
    ..endFunc();
}

void _allocRetDouble2(X86Compiler cc, CaseFunctions fns) {
  final x = cc.newXmmSd('x');
  final y = cc.newXmmSd('y');
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.float64));
  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);
  cc
    ..addsd(x, y)
    ..ret(x)
    ..endFunc();
}

void _allocStack(X86Compiler cc, CaseFunctions fns) {
  const kSize = 256;
  cc.addFunc(FuncSignature.build([], TypeId.int32));
  final stack = cc.newStack(kSize, 1).withSize(1);
  final i = cc.newGpPtr('i');
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();

  // Fill stack by sequence [0, 1, 2, 3 ... 255].
  cc.xor_(i, i);
  final stackWithIndex = stack.withIndex(i);
  cc
    ..bind(l1)
    ..mov(stackWithIndex, i.as8)
    ..inc(i)
    ..cmp(i, Imm(255))
    ..jle(l1)
    // Sum sequence in stack.
    ..xor_(i, i)
    ..xor_(a, a)
    ..bind(l2)
    ..movzx(b, stackWithIndex)
    ..add(a, b)
    ..inc(i)
    ..cmp(i, Imm(255))
    ..jle(l2)
    ..ret(a)
    ..endFunc();
}

// =============================================================================
// Instructions
// =============================================================================

void _imul1(X86Compiler cc, CaseFunctions fns) {
  final dstHi = cc.newGpPtr('dst_hi');
  final dstLo = cc.newGpPtr('dst_lo');
  final vHi = cc.newGp32('v_hi');
  final vLo = cc.newGp32('v_lo');
  final src = cc.newGp32('src');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.int32, TypeId.int32],
      TypeId.void_));
  funcNode.setArg(0, 0, dstHi);
  funcNode.setArg(1, 0, dstLo);
  funcNode.setArg(2, 0, vLo);
  funcNode.setArg(3, 0, src);
  cc
    ..imul(vHi, vLo, src)
    ..mov(X86Mem.base(dstHi, size: 4), vHi)
    ..mov(X86Mem.base(dstLo, size: 4), vLo)
    ..endFunc();
}

void _imul2(X86Compiler cc, CaseFunctions fns) {
  final dst = cc.newGpPtr('dst');
  final src = cc.newGpPtr('src');
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, src);
  for (var i = 0; i < 4; i++) {
    final x = cc.newGp32('x');
    final y = cc.newGp32('y');
    final hi = cc.newGp32('hi');
    cc
      ..mov(x, X86Mem.baseDisp(src, 0, size: 4))
      ..mov(y, X86Mem.baseDisp(src, 4, size: 4))
      ..imul(hi, x, y)
      ..add(X86Mem.baseDisp(dst, 0, size: 4), hi)
      ..add(X86Mem.baseDisp(dst, 4, size: 4), x);
  }
  cc.endFunc();
}

void _idiv1(X86Compiler cc, CaseFunctions fns) {
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final dummy = cc.newGp32('dummy');
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);
  cc
    ..xor_(dummy, dummy)
    ..idiv(dummy, a, b)
    ..ret(a)
    ..endFunc();
}

void _setz(X86Compiler cc, CaseFunctions fns) {
  final src0 = cc.newGp32('src0');
  final src1 = cc.newGp32('src1');
  final dst0 = cc.newGpPtr('dst0');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32, TypeId.uintPtr], TypeId.void_));
  funcNode.setArg(0, 0, src0);
  funcNode.setArg(1, 0, src1);
  funcNode.setArg(2, 0, dst0);
  cc
    ..cmp(src0, src1)
    ..setz(X86Mem.base(dst0, size: 1))
    ..endFunc();
}

void _shlRor(X86Compiler cc, CaseFunctions fns) {
  final dst = cc.newGpPtr('dst');
  final v = cc.newGp32('var');
  final vShlParam = cc.newGp32('v_shl_param');
  final vRorParam = cc.newGp32('v_ror_param');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.int32, TypeId.int32, TypeId.int32],
      TypeId.void_));
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, v);
  funcNode.setArg(2, 0, vShlParam);
  funcNode.setArg(3, 0, vRorParam);
  cc
    // Upstream's test shifts by the 32-bit registers (`cc.shl(var,
    // v_shl_param)`), which upstream's own validation rejects: built
    // with kValidateIntermediate it reports "InvalidInstruction: shl
    // a@gpd, %2@gpd" (the count operand of SHL/ROR is `cl`). The count
    // is passed as its 8-bit part, as upstream's other shifts by a
    // register do (`c.r8_lo()` in asmjit_bench_codegen_x86.cpp), when the
    // code is validated.
    ..shl(v, fns.validated ? vShlParam.as8 : vShlParam)
    ..ror(v, fns.validated ? vRorParam.as8 : vRorParam)
    ..mov(X86Mem.base(dst, size: 4), v)
    ..endFunc();
}

void _gpbLo1(X86Compiler cc, CaseFunctions fns) {
  const kCount = 32;
  final regPtr = cc.newGpPtr('reg_Ptr');
  final sum = cc.newGp32('sum');
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.uintPtr], TypeId.uint32));
  funcNode.setArg(0, 0, regPtr);
  final x = [for (var i = 0; i < kCount; i++) cc.newGp32('x$i')];

  // Init pseudo-regs with values from our array.
  for (var i = 0; i < kCount; i++) {
    cc.mov(x[i], X86Mem.baseDisp(regPtr, i * 4, size: 4));
  }
  for (var i = 2; i < kCount; i++) {
    // Add and truncate to 8 bit; no purpose, just mess with jit.
    cc
      ..add(x[i], x[i - 1])
      ..movzx(x[i], x[i].as8)
      ..movzx(x[i - 2], x[i - 1].as8)
      ..movzx(x[i - 1], x[i - 2].as8);
  }
  // Sum up all computed values.
  cc.mov(sum, Imm(0));
  for (var i = 0; i < kCount; i++) {
    cc.add(sum, x[i]);
  }
  // Return the sum.
  cc
    ..ret(sum)
    ..endFunc();
}

void _gpbLo2(X86Compiler cc, CaseFunctions fns) {
  final v = cc.newGp32('v');
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.uint32], TypeId.uint32));
  funcNode.setArg(0, 0, v);
  cc
    ..mov(v.as8, Imm(0xFF))
    ..ret(v)
    ..endFunc();
}

void _repMovsb(X86Compiler cc, CaseFunctions fns) {
  final dst = cc.newGpPtr('dst');
  final src = cc.newGpPtr('src');
  final cnt = cc.newGpPtr('cnt');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, src);
  funcNode.setArg(2, 0, cnt);
  cc
    ..rep(cnt).movs(X86Mem.base(dst, size: 1), X86Mem.base(src, size: 1))
    ..endFunc();
}

void _ifElse1(X86Compiler cc, CaseFunctions fns) {
  final v1 = cc.newGp32('v1');
  final v2 = cc.newGp32('v2');
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, v1);
  funcNode.setArg(1, 0, v2);
  cc
    ..cmp(v1, v2)
    ..jg(l1)
    ..mov(v1, Imm(1))
    ..jmp(l2)
    ..bind(l1)
    ..mov(v1, Imm(2))
    ..bind(l2)
    ..ret(v1)
    ..endFunc();
}

void _ifElse2(X86Compiler cc, CaseFunctions fns) {
  final v1 = cc.newGp32('v1');
  final v2 = cc.newGp32('v2');
  final l1 = cc.newLabel();
  final l2 = cc.newLabel();
  final l3 = cc.newLabel();
  final l4 = cc.newLabel();
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, v1);
  funcNode.setArg(1, 0, v2);
  cc
    ..jmp(l1)
    ..bind(l2)
    ..jmp(l4)
    ..bind(l1)
    ..cmp(v1, v2)
    ..jg(l3)
    ..mov(v1, Imm(1))
    ..jmp(l2)
    ..bind(l3)
    ..mov(v1, Imm(2))
    ..jmp(l2)
    ..bind(l4)
    ..ret(v1)
    ..endFunc();
}

void _ifElse3(X86Compiler cc, CaseFunctions fns) {
  final v1 = cc.newGp32('v1');
  final v2 = cc.newGp32('v2');
  final counter = cc.newGp32('counter');
  final l1 = cc.newLabel();
  final lLoop = cc.newLabel();
  final lExit = cc.newLabel();
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, v1);
  funcNode.setArg(1, 0, v2);
  cc
    ..cmp(v1, v2)
    ..jg(l1)
    ..mov(counter, Imm(0))
    ..bind(lLoop)
    ..mov(v1, counter)
    ..inc(counter)
    ..cmp(counter, Imm(1))
    ..jle(lLoop)
    ..jmp(lExit)
    ..bind(l1)
    ..mov(v1, Imm(2))
    ..bind(lExit)
    ..ret(v1)
    ..endFunc();
}

void _ifElse4(X86Compiler cc, CaseFunctions fns) {
  final v1 = cc.newGp32('v1');
  final v2 = cc.newGp32('v2');
  final counter = cc.newGp32('counter');
  final l1 = cc.newLabel();
  final lLoop1 = cc.newLabel();
  final lLoop2 = cc.newLabel();
  final lExit = cc.newLabel();
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, v1);
  funcNode.setArg(1, 0, v2);
  cc
    ..mov(counter, Imm(0))
    ..cmp(v1, v2)
    ..jg(l1)
    ..bind(lLoop1)
    ..mov(v1, counter)
    ..inc(counter)
    ..cmp(counter, Imm(1))
    ..jle(lLoop1)
    ..jmp(lExit)
    ..bind(l1)
    ..bind(lLoop2)
    ..mov(v1, counter)
    ..inc(counter)
    ..cmp(counter, Imm(2))
    ..jle(lLoop2)
    ..bind(lExit)
    ..ret(v1)
    ..endFunc();
}

void _memcpy(X86Compiler cc, CaseFunctions fns) {
  final dst = cc.newGpPtr('dst');
  final src = cc.newGpPtr('src');
  final cnt = cc.newGpPtr('cnt');
  final lLoop = cc.newLabel(); // Create base labels we use
  final lExit = cc.newLabel(); // in our function.
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, src);
  funcNode.setArg(2, 0, cnt);
  cc
    ..test(cnt, cnt) // Exit if the size is zero.
    ..jz(lExit)
    ..bind(lLoop); // Bind the loop label here.
  final tmp = cc.newGp32('tmp'); // Copy a single dword (4 bytes).
  cc
    ..mov(tmp, X86Mem.base(src, size: 4))
    ..mov(X86Mem.base(dst, size: 4), tmp)
    ..add(src, Imm(4)) // Increment dst/src pointers.
    ..add(dst, Imm(4))
    ..dec(cnt) // Loop until cnt isn't zero.
    ..jnz(lLoop)
    ..bind(lExit) // Bind the exit label here.
    ..endFunc(); // End of function.
}

void _extraBlock(X86Compiler cc, CaseFunctions fns) {
  final cond = cc.newGp32('cond');
  final ret = cc.newGp32('ret');
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, cond);
  funcNode.setArg(1, 0, a);
  funcNode.setArg(2, 0, b);

  final lRet = cc.newLabel();
  final lExtra = cc.newLabel();

  cc
    ..test(cond, cond)
    ..jnz(lExtra)
    ..mov(ret, a)
    ..add(ret, b)
    ..bind(lRet)
    ..ret(ret);

  // Emit code sequence at the end of the function.
  final prevCursor = cc.setCursor(funcNode.endNode!.prev);
  cc
    ..bind(lExtra)
    ..mov(ret, a)
    ..sub(ret, b)
    ..jmp(lRet);
  cc.setCursor(prevCursor);

  cc.endFunc();
}

/// `x86::shuffle_imm(a, b, c, d)`.
int _shuffleImm(int a, int b, int c, int d) =>
    (a << 6) | (b << 4) | (c << 2) | d;

/// Port of `generate_sse_alpha_blend_internal()`
/// (asmjit-testing/tests/asmjit_test_misc.h).
void _generateSseAlphaBlendInternal(X86Compiler cc, X86Gp dst, X86Gp src,
    X86Gp n, X86Gp gp0, List<X86Xmm> simd) {
  final i = n;
  final j = gp0;

  final vzero = simd[0];
  final v0080 = simd[1];
  final v0101 = simd[2];

  final lSmallLoop = cc.newLabel();
  final lSmallEnd = cc.newLabel();
  final lLargeLoop = cc.newLabel();
  final lLargeEnd = cc.newLabel();
  final lDone = cc.newLabel();

  void e(int id, List<Operand> ops) => cc.inst(id, ops);

  // Load SIMD Constants.
  cc
    ..xorps(vzero, vzero)
    ..mov(gp0.as32, Imm(0x00800080))
    ..movd(v0080, gp0.as32)
    ..mov(gp0.as32, Imm(0x01010101))
    ..movd(v0101, gp0.as32);
  e(X86InstId.kPshufd, [v0080, v0080, Imm(_shuffleImm(0, 0, 0, 0))]);
  e(X86InstId.kPshufd, [v0101, v0101, Imm(_shuffleImm(0, 0, 0, 0))]);

  // How many pixels have to be processed to make the loop aligned.
  cc
    ..xor_(j, j)
    ..sub(j, dst)
    ..and_(j, Imm(15))
    ..shr(j, Imm(2))
    ..jz(lSmallEnd)
    ..cmp(j, i);
  e(X86InstId.kCmovnle, [j, i]); // j = min(i, j)
  cc.sub(i, j); // i -= j

  // Small loop.
  cc.bind(lSmallLoop);
  {
    final x0 = simd[3];
    final y0 = simd[4];
    final a0 = simd[5];

    cc
      ..movd(y0, X86Mem.base(src))
      ..movd(x0, X86Mem.base(dst));

    e(X86InstId.kPcmpeqb, [a0, a0]);
    cc.pxor(a0, y0);
    e(X86InstId.kPsrlw, [a0, Imm(8)]);
    e(X86InstId.kPunpcklbw, [x0, vzero]);

    e(X86InstId.kPshuflw, [a0, a0, Imm(_shuffleImm(1, 1, 1, 1))]);
    e(X86InstId.kPunpcklbw, [y0, vzero]);

    cc.pmullw(x0, a0);
    e(X86InstId.kPaddsw, [x0, v0080]);
    e(X86InstId.kPmulhuw, [x0, v0101]);

    cc.paddw(x0, y0);
    e(X86InstId.kPackuswb, [x0, x0]);

    cc
      ..movd(X86Mem.base(dst), x0)
      ..add(dst, Imm(4))
      ..add(src, Imm(4))
      ..dec(j)
      ..jnz(lSmallLoop);
  }

  // Second section, prepare for an aligned loop.
  cc
    ..bind(lSmallEnd)
    ..test(i, i)
    ..mov(j, i)
    ..jz(lDone)
    ..and_(j, Imm(3))
    ..shr(i, Imm(2))
    ..jz(lLargeEnd);

  // Aligned loop.
  cc.bind(lLargeLoop);
  {
    final x0 = simd[3];
    final x1 = simd[4];
    final y0 = simd[5];
    final a0 = simd[6];
    final a1 = simd[7];

    cc
      ..movups(y0, X86Mem.base(src))
      ..movaps(x0, X86Mem.base(dst));

    e(X86InstId.kPcmpeqb, [a0, a0]);
    cc
      ..xorps(a0, y0)
      ..movaps(x1, x0);

    e(X86InstId.kPsrlw, [a0, Imm(8)]);
    e(X86InstId.kPunpcklbw, [x0, vzero]);

    cc.movaps(a1, a0);
    e(X86InstId.kPunpcklwd, [a0, a0]);

    e(X86InstId.kPunpckhbw, [x1, vzero]);
    e(X86InstId.kPunpckhwd, [a1, a1]);

    e(X86InstId.kPshufd, [a0, a0, Imm(_shuffleImm(3, 3, 1, 1))]);
    e(X86InstId.kPshufd, [a1, a1, Imm(_shuffleImm(3, 3, 1, 1))]);

    cc
      ..pmullw(x0, a0)
      ..pmullw(x1, a1);

    e(X86InstId.kPaddsw, [x0, v0080]);
    e(X86InstId.kPaddsw, [x1, v0080]);

    e(X86InstId.kPmulhuw, [x0, v0101]);
    e(X86InstId.kPmulhuw, [x1, v0101]);

    cc.add(src, Imm(16));
    e(X86InstId.kPackuswb, [x0, x1]);

    cc
      ..paddw(x0, y0)
      ..movaps(X86Mem.base(dst), x0)
      ..add(dst, Imm(16))
      ..dec(i)
      ..jnz(lLargeLoop);
  }

  cc
    ..bind(lLargeEnd)
    ..test(j, j)
    ..jnz(lSmallLoop)
    ..bind(lDone);
}

/// Port of `generate_sse_alpha_blend()` for a compiler.
void _generateSseAlphaBlend(X86Compiler cc) {
  final dst = cc.newGpPtr('dst');
  final src = cc.newGpPtr('src');
  final i = cc.newGpPtr('i');
  final j = cc.newGpPtr('j');
  final v = [for (var k = 0; k < 8; k++) cc.newXmm('v$k')];

  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));
  funcNode.setArg(0, 0, dst);
  funcNode.setArg(1, 0, src);
  funcNode.setArg(2, 0, i);
  _generateSseAlphaBlendInternal(cc, dst, src, i, j, v);
  cc.endFunc();
}

void _avx512Kk(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uint32], TypeId.uint32));

  final a = cc.newGpPtr('a');
  final b = cc.newGpPtr('b');
  final pred = cc.newGp32('pred');
  final result = cc.newGp32('result');

  final va = cc.newZmm('va');
  final vb = cc.newZmm('vb');
  final kIn = cc.newKd('k_in');
  final kOut = cc.newKd('k_out');

  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);
  funcNode.setArg(2, 0, pred);

  cc
    ..inst(X86InstId.kVmovdqu32, [va, X86Mem.base(a)])
    ..inst(X86InstId.kVmovdqu32, [vb, X86Mem.base(b)])
    ..inst(X86InstId.kKmovd, [kIn, pred])
    ..k(kIn).inst(X86InstId.kVpcmpeqd, [kOut, va, vb])
    ..inst(X86InstId.kKmovd, [result, kOut])
    ..ret(result)
    ..endFunc();
}

void _avx512TernLog(X86Compiler cc, CaseFunctions fns) {
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.uintPtr], TypeId.void_));
  final outPtr = cc.newGpPtr('out_ptr');
  final vec = cc.newZmm('vec');
  funcNode.setArg(0, 0, outPtr);
  cc
    ..inst(X86InstId.kVpternlogd, [vec, vec, vec, Imm(0xFF)])
    ..inst(X86InstId.kVmovdqu8, [X86Mem.base(outPtr), vec])
    ..endFunc();
}

// =============================================================================
// Function arguments and calls
// =============================================================================

void _funcArgInt8(X86Compiler cc, CaseFunctions fns) {
  final v0 = cc.newGp32('v0');
  final v1 = cc.newGp32('v1');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uint8, TypeId.uint8, TypeId.uint32], TypeId.uint32));
  funcNode.setArg(0, 0, v0);
  funcNode.setArg(1, 0, v1);
  cc
    ..add(v0, v1)
    ..ret(v0)
    ..endFunc();
}

void _funcCallBase1(X86Compiler cc, CaseFunctions fns) {
  final v0 = cc.newGp32('v0');
  final v1 = cc.newGp32('v1');
  final v2 = cc.newGp32('v2');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, v0);
  funcNode.setArg(1, 0, v1);
  funcNode.setArg(2, 0, v2);

  // Just do something.
  cc
    ..shl(v0, Imm(1))
    ..shl(v1, Imm(1))
    ..shl(v2, Imm(1));

  // Call a function.
  cc.invoke(
      _fn(fns, 'called_fn'),
      FuncSignature.build(
          [TypeId.int32, TypeId.int32, TypeId.int32], TypeId.int32))
    ..setArg(0, v2)
    ..setArg(1, v1)
    ..setArg(2, v0)
    ..setRet(0, v0);
  cc
    ..ret(v0)
    ..endFunc();
}

void _funcCallBase2(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  const kTokenSize = 32;

  final s1 = cc.newStack(kTokenSize, 32);
  final s2 = cc.newStack(kTokenSize, 32);
  final p1 = cc.newGpPtr('p1');
  final p2 = cc.newGpPtr('p2');
  final ret = cc.newGp32('ret');
  final lExit = cc.newLabel();

  // `static const char token[kTokenSize] = "-+:|abcdefghijklmnopqrstuvwxyz|"`.
  final token = Imm(fns.address('token'));

  cc
    ..lea(p1, s1)
    ..lea(p2, s2);

  // Try to corrupt the stack if wrongly allocated.
  final memcpySig = FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.uintPtr);
  cc.invoke(_fn(fns, 'memcpy'), memcpySig)
    ..setArg(0, p1)
    ..setArg(1, token)
    ..setArg(2, Imm(kTokenSize))
    ..setRet(0, p1);
  cc.invoke(_fn(fns, 'memcpy'), memcpySig)
    ..setArg(0, p2)
    ..setArg(1, token)
    ..setArg(2, Imm(kTokenSize))
    ..setRet(0, p2);
  cc.invoke(
      _fn(fns, 'memcmp'),
      FuncSignature.build(
          [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.int32))
    ..setArg(0, p1)
    ..setArg(1, p2)
    ..setArg(2, Imm(kTokenSize))
    ..setRet(0, ret);

  // This should be 0 on success, however, if both `p1` and `p2` were
  // allocated in the same address this check will still pass.
  cc
    ..cmp(ret, Imm(0))
    ..jnz(lExit)
    // Checks whether `p1` and `p2` are different (must be).
    ..xor_(ret, ret)
    ..cmp(p1, p2)
    ..setz(ret.as8)
    ..bind(lExit)
    ..ret(ret)
    ..endFunc();
}

void _funcCallStd(X86Compiler cc, CaseFunctions fns) {
  final x = cc.newGp32('x');
  final y = cc.newGp32('y');
  final z = cc.newGp32('z');
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);
  funcNode.setArg(2, 0, z);
  cc.invoke(
      _fn(fns, 'called_fn'),
      FuncSignature.build([TypeId.int32, TypeId.int32, TypeId.int32],
          TypeId.int32, CallConvId.stdCall))
    ..setArg(0, x)
    ..setArg(1, y)
    ..setArg(2, z)
    ..setRet(0, x);
  cc
    ..ret(x)
    ..endFunc();
}

void _funcCallFast(X86Compiler cc, CaseFunctions fns) {
  final v = cc.newGp32('var');
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, v);
  cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build([TypeId.int32], TypeId.int32, CallConvId.fastCall))
    ..setArg(0, v)
    ..setRet(0, v);
  cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build([TypeId.int32], TypeId.int32, CallConvId.fastCall))
    ..setArg(0, v)
    ..setRet(0, v);
  cc
    ..ret(v)
    ..endFunc();
}

/// `X86Test_FuncCallSIMD::compile()`: [useVectorCall] is upstream's
/// `__vectorcall` variant (only added when upstream is built by MSVC), which
/// calls `called_fn_vectorcall` instead of `called_fn_cdecl`.
void compileFuncCallSimd(X86Compiler cc, CaseFunctions fns,
    {bool useVectorCall = false}) {
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr, TypeId.uintPtr], TypeId.void_));
  final resultPtr = cc.newGpPtr('result_ptr');
  final aPtr = cc.newGpPtr('a_ptr');
  final bPtr = cc.newGpPtr('b_ptr');
  final pFn = cc.newGpPtr('p_fn');
  final xmmA = cc.newXmm('xmm_a');
  final xmmB = cc.newXmm('xmm_b');
  funcNode.setArg(0, 0, resultPtr);
  funcNode.setArg(1, 0, aPtr);
  funcNode.setArg(2, 0, bPtr);

  var callConvId = CallConvId.cdecl;
  var pFnImm = _fn(fns, 'called_fn_cdecl');
  if (useVectorCall) {
    callConvId = CallConvId.vectorCall;
    pFnImm = _fn(fns, 'called_fn_vectorcall');
  }

  cc
    ..mov(pFn, pFnImm)
    ..movdqu(xmmA, X86Mem.base(aPtr))
    ..movdqu(xmmB, X86Mem.base(bPtr));
  cc.invoke(
      pFn,
      FuncSignature.build(
          [TypeId.int32x4, TypeId.int32x4], TypeId.int32x4, callConvId))
    ..setArg(0, xmmA)
    ..setArg(1, xmmB)
    ..setRet(0, xmmA);
  cc
    ..movdqu(X86Mem.base(resultPtr), xmmA)
    ..endFunc();
}

void _funcCallLight(X86Compiler cc, CaseFunctions fns) {
  final f1Signature =
      FuncSignature.build(List.filled(5, TypeId.uintPtr), TypeId.void_);
  final f2Signature = FuncSignature.build(
      [TypeId.int32x4, TypeId.int32x4], TypeId.int32x4, CallConvId.lightCall2);

  final f1Node = cc.newFunc(f1Signature);
  final f2Node = cc.newFunc(f2Signature);

  {
    final aPtr = cc.newGpPtr('a_ptr');
    final bPtr = cc.newGpPtr('b_ptr');
    final cPtr = cc.newGpPtr('c_ptr');
    final dPtr = cc.newGpPtr('d_ptr');
    final pOut = cc.newGpPtr('p_out');

    final xmmA = cc.newXmm('xmm_a');
    final xmmB = cc.newXmm('xmm_b');
    final xmmC = cc.newXmm('xmm_c');
    final xmmD = cc.newXmm('xmm_d');

    cc.addFuncNode(f1Node);
    f1Node.setArg(0, 0, aPtr);
    f1Node.setArg(1, 0, bPtr);
    f1Node.setArg(2, 0, cPtr);
    f1Node.setArg(3, 0, dPtr);
    f1Node.setArg(4, 0, pOut);

    cc
      ..movups(xmmA, X86Mem.base(aPtr))
      ..movups(xmmB, X86Mem.base(bPtr))
      ..movups(xmmC, X86Mem.base(cPtr))
      ..movups(xmmD, X86Mem.base(dPtr));

    final xmmX = cc.newXmm('xmm_x');
    final xmmY = cc.newXmm('xmm_y');

    cc.invoke(LabelOp(f2Node.label), f2Signature)
      ..setArg(0, xmmA)
      ..setArg(1, xmmB)
      ..setRet(0, xmmX);
    cc.invoke(LabelOp(f2Node.label), f2Signature)
      ..setArg(0, xmmC)
      ..setArg(1, xmmD)
      ..setRet(0, xmmY);
    cc
      ..pmullw(xmmX, xmmY)
      ..movups(X86Mem.base(pOut), xmmX)
      ..endFunc();
  }

  {
    final xmmA = cc.newXmm('xmm_a');
    final xmmB = cc.newXmm('xmm_b');

    cc.addFuncNode(f2Node);
    f2Node.setArg(0, 0, xmmA);
    f2Node.setArg(1, 0, xmmB);
    cc
      ..paddw(xmmA, xmmB)
      ..ret(xmmA)
      ..endFunc();
  }
}

/// The arguments of `X86Test_FuncCallManyArgs`.
const _manyArgs = [0x03, 0x12, 0xA0, 0x0B, 0x2F, 0x02, 0x0C, 0x12, 0x18, 0x1E];

void _funcCallManyArgs(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  // Prepare.
  final v = [
    for (final n in [
      'va',
      'vb',
      'vc',
      'vd',
      've',
      'vf',
      'vg',
      'vh',
      'vi',
      'vj'
    ])
      cc.newGp32(n)
  ];
  for (var i = 0; i < 10; i++) {
    cc.mov(v[i], Imm(_manyArgs[i]));
  }

  // Function call.
  final invokeNode = cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build(List.filled(10, TypeId.int32), TypeId.int32));
  for (var i = 0; i < 10; i++) {
    invokeNode.setArg(i, v[i]);
  }
  invokeNode.setRet(0, v[0]);
  cc
    ..ret(v[0])
    ..endFunc();
}

void _funcCallDuplicateArgs(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  // Prepare.
  final a = cc.newGp32('a');
  cc.mov(a, Imm(3));

  // Call function.
  final invokeNode = cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build(List.filled(10, TypeId.int32), TypeId.int32));
  for (var i = 0; i < 10; i++) {
    invokeNode.setArg(i, a);
  }
  invokeNode.setRet(0, a);
  cc
    ..ret(a)
    ..endFunc();
}

void _funcCallImmArgs(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  // Prepare.
  final rv = cc.newGp32('rv');

  // Call function (`X86Test_FuncCallManyArgs::called_fn`).
  final invokeNode = cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build(List.filled(10, TypeId.int32), TypeId.int32));
  for (var i = 0; i < 10; i++) {
    invokeNode.setArg(i, Imm(_manyArgs[i]));
  }
  invokeNode.setRet(0, rv);
  cc
    ..ret(rv)
    ..endFunc();
}

void _funcCallPtrArgs(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  // Prepare.
  final rv = cc.newGp32('rv');

  // Call function.
  final invokeNode = cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build(List.filled(10, TypeId.uintPtr), TypeId.int32));
  for (var i = 0; i < 10; i++) {
    invokeNode.setArg(i, Imm(i + 1));
  }
  invokeNode.setRet(0, rv);
  cc
    ..ret(rv)
    ..endFunc();
}

void _funcCallRefArgs(X86Compiler cc, CaseFunctions fns) {
  // `int&` arguments are pointers.
  final funcNode = cc.addFunc(
      FuncSignature.build(List.filled(4, TypeId.uintPtr), TypeId.int32));

  // Prepare.
  final arg1 = cc.newGp32();
  final arg2 = cc.newGp32();
  final arg3 = cc.newGp32();
  final arg4 = cc.newGp32();
  final rv = cc.newGp32('rv');

  funcNode.setArg(0, 0, arg1);
  funcNode.setArg(1, 0, arg2);
  funcNode.setArg(2, 0, arg3);
  funcNode.setArg(3, 0, arg4);

  // Call function.
  cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build(List.filled(4, TypeId.uintPtr), TypeId.int32))
    ..setArg(0, arg1)
    ..setArg(1, arg2)
    ..setArg(2, arg3)
    ..setArg(3, arg4)
    ..setRet(0, rv);
  cc
    ..ret(rv)
    ..endFunc();
}

void _funcCallFloatAsXmmRet(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.float32, TypeId.float32], TypeId.float32));
  final a = cc.newXmmSs('a');
  final b = cc.newXmmSs('b');
  final ret = cc.newXmmSs('ret');
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);

  // Call function.
  cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build([TypeId.float32, TypeId.float32], TypeId.float32))
    ..setArg(0, a)
    ..setArg(1, b)
    ..setRet(0, ret);
  cc
    ..ret(ret)
    ..endFunc();
}

void _funcCallDoubleAsXmmRet(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.float64));
  final a = cc.newXmmSd('a');
  final b = cc.newXmmSd('b');
  final ret = cc.newXmmSd('ret');
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);
  cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.float64))
    ..setArg(0, a)
    ..setArg(1, b)
    ..setRet(0, ret);
  cc
    ..ret(ret)
    ..endFunc();
}

void _funcCallConditional(X86Compiler cc, CaseFunctions fns) {
  final x = cc.newGp32('x');
  final y = cc.newGp32('y');
  final op = cc.newGp32('op');

  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32, TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, x);
  funcNode.setArg(1, 0, y);
  funcNode.setArg(2, 0, op);

  final opAdd = cc.newLabel();
  final opMul = cc.newLabel();

  cc
    ..cmp(op, Imm(0))
    ..jz(opAdd)
    ..cmp(op, Imm(1))
    ..jz(opMul);

  var result = cc.newGp32('result_0');
  cc
    ..mov(result, Imm(0))
    ..ret(result)
    ..bind(opAdd);

  result = cc.newGp32('result_1');
  cc.invoke(_fn(fns, 'called_fn_add'),
      FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32))
    ..setArg(0, x)
    ..setArg(1, y)
    ..setRet(0, result);
  cc
    ..ret(result)
    ..bind(opMul);

  result = cc.newGp32('result_2');
  cc.invoke(_fn(fns, 'called_fn_mul'),
      FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32))
    ..setArg(0, x)
    ..setArg(1, y)
    ..setRet(0, result);
  cc
    ..ret(result)
    ..endFunc();
}

void _funcCallMultiple(X86Compiler cc, CaseFunctions fns) {
  final buf = cc.newGpPtr('buf');
  final acc0 = cc.newGp32('acc0');
  final acc1 = cc.newGp32('acc1');

  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.uintPtr], TypeId.int32));
  funcNode.setArg(0, 0, buf);

  cc
    ..mov(acc0, Imm(0))
    ..mov(acc1, Imm(0));

  for (var i = 0; i < 4; i++) {
    final ret = cc.newGp32('ret');
    final ptr = cc.newGpPtr('ptr');
    final idx = cc.newGp32('idx');

    cc
      ..mov(ptr, buf)
      ..mov(idx, Imm(i));
    cc.invoke(
        _fn(fns, 'called_fn'),
        FuncSignature.build(
            [TypeId.uintPtr, TypeId.int32], TypeId.int32, CallConvId.fastCall))
      ..setArg(0, ptr)
      ..setArg(1, idx)
      ..setRet(0, ret);
    cc
      ..add(acc0, ret)
      ..mov(ptr, buf)
      ..mov(idx, Imm(i));
    cc.invoke(
        _fn(fns, 'called_fn'),
        FuncSignature.build(
            [TypeId.uintPtr, TypeId.int32], TypeId.int32, CallConvId.fastCall))
      ..setArg(0, ptr)
      ..setArg(1, idx)
      ..setRet(0, ret);
    cc.sub(acc1, ret);
  }

  cc
    ..add(acc0, acc1)
    ..ret(acc0)
    ..endFunc();
}

void _funcCallRecursive(X86Compiler cc, CaseFunctions fns) {
  final val = cc.newGp32('val');
  final skip = cc.newLabel();

  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.int32], TypeId.int32));
  funcNode.setArg(0, 0, val);

  cc
    ..cmp(val, Imm(1))
    ..jle(skip);

  final tmp = cc.newGp32('tmp');
  cc
    ..mov(tmp, val)
    ..dec(tmp);

  cc.invoke(LabelOp(funcNode.label),
      FuncSignature.build([TypeId.int32], TypeId.int32))
    ..setArg(0, tmp)
    ..setRet(0, tmp);
  cc
    ..mul(cc.newGp32(), val, tmp)
    ..bind(skip)
    ..ret(val)
    ..endFunc();
}

void _funcCallVarArg1(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc
      .addFunc(FuncSignature.build(List.filled(4, TypeId.int32), TypeId.int32));
  final a0 = cc.newGp32('a0');
  final a1 = cc.newGp32('a1');
  final a2 = cc.newGp32('a2');
  final a3 = cc.newGp32('a3');

  funcNode.setArg(0, 0, a0);
  funcNode.setArg(1, 0, a1);
  funcNode.setArg(2, 0, a2);
  funcNode.setArg(3, 0, a3);

  // We call `int func(size_t, ...)`
  //   - The `va_index` must be 1 (first argument after size_t).
  //   - The full signature of varargs (int, int, int, int) must follow.
  final sig = FuncSignature.build(
      [TypeId.uintPtr, ...List.filled(4, TypeId.int32)],
      TypeId.int32,
      CallConvId.cdecl)
    ..setVaIndex(1);
  cc.invoke(_fn(fns, 'called_fn'), sig)
    ..setArg(0, Imm(4))
    ..setArg(1, a0)
    ..setArg(2, a1)
    ..setArg(3, a2)
    ..setArg(4, a3)
    ..setRet(0, a0);
  cc
    ..ret(a0)
    ..endFunc();
}

void _funcCallVarArg2(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(
      FuncSignature.build(List.filled(4, TypeId.float64), TypeId.float64));
  final a0 = cc.newXmmSd('a0');
  final a1 = cc.newXmmSd('a1');
  final a2 = cc.newXmmSd('a2');
  final a3 = cc.newXmmSd('a3');

  funcNode.setArg(0, 0, a0);
  funcNode.setArg(1, 0, a1);
  funcNode.setArg(2, 0, a2);
  funcNode.setArg(3, 0, a3);

  // We call `double func(size_t, ...)`
  //   - The `va_index` must be 1 (first argument after size_t).
  //   - The full signature of varargs (double, double, double, double) must
  //     follow.
  final sig = FuncSignature.build(
      [TypeId.uintPtr, ...List.filled(4, TypeId.float64)],
      TypeId.float64,
      CallConvId.cdecl)
    ..setVaIndex(1);
  cc.invoke(_fn(fns, 'called_fn'), sig)
    ..setArg(0, Imm(4))
    ..setArg(1, a0)
    ..setArg(2, a1)
    ..setArg(3, a2)
    ..setArg(4, a3)
    ..setRet(0, a0);
  cc
    ..ret(a0)
    ..endFunc();
}

void _funcCallInt64Arg(X86Compiler cc, CaseFunctions fns) {
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.uint64], TypeId.uint64));
  if (cc.environment.is64Bit) {
    final reg = cc.newGp64();
    funcNode.setArg(0, 0, reg);
    cc
      ..add(reg, Imm(1))
      ..ret(reg);
  } else {
    final hi = cc.newGp32('hi');
    final lo = cc.newGp32('lo');
    funcNode.setArg(0, 0, lo);
    funcNode.setArg(0, 1, hi);
    cc
      ..add(lo, Imm(1))
      ..adc(hi, Imm(0))
      ..ret(lo, hi);
  }
  cc.endFunc();
}

void _funcCallMisc1(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final r = cc.newGp32('r');
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);
  cc.invoke(_fn(fns, 'dummy'),
      FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.void_))
    ..setArg(0, a)
    ..setArg(1, b);
  cc
    ..lea(r, X86Mem(base: a, index: b))
    ..ret(r)
    ..endFunc();
}

/// `X86Test_FuncCallMisc2` and, with [negate], `X86Test_FuncCallMisc3`.
void _funcCallMisc23(X86Compiler cc, CaseFunctions fns, bool negate) {
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.uintPtr], TypeId.float64));
  final p = cc.newGpPtr('p');
  final arg = cc.newXmmSd('arg');
  final ret = cc.newXmmSd('ret');
  funcNode.setArg(0, 0, p);
  cc.movsd(arg, X86Mem.base(p));
  cc.invoke(
      _fn(fns, 'op'), FuncSignature.build([TypeId.float64], TypeId.float64))
    ..setArg(0, arg)
    ..setRet(0, ret);
  if (negate) {
    cc
      ..xorps(arg, arg)
      ..subsd(arg, ret)
      ..ret(arg);
  } else {
    cc.ret(ret);
  }
  cc.endFunc();
}

void _funcCallMisc4(X86Compiler cc, CaseFunctions fns) {
  final funcSignature = FuncSignature()
    ..setCallConvId(CallConvId.cdecl)
    ..setRet(TypeId.float64);
  cc.addFunc(funcSignature);

  final invokeSignature = FuncSignature()
    ..setCallConvId(CallConvId.cdecl)
    ..setRet(TypeId.float64);
  final invokeNode = cc.invoke(_fn(fns, 'called_fn'), invokeSignature);
  final ret = cc.newXmmSd('ret');
  invokeNode.setRet(0, ret);
  cc
    ..ret(ret)
    ..endFunc();
}

/// The register allocator should clobber the register used by the `call`
/// itself.
void _funcCallMisc5(X86Compiler cc, CaseFunctions fns) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));

  final pFn = cc.newGpPtr('p_fn');
  final vars = List<X86Gp?>.filled(16, null);
  final regCount = cc.arch == Arch.x86 ? 8 : 16;

  cc.mov(pFn, _fn(fns, 'called_fn'));

  for (var i = 0; i < regCount; i++) {
    if (i == X86RegId.rbp.index || i == X86RegId.rsp.index) continue;
    vars[i] = cc.newGp32('%$i');
    cc.mov(vars[i]!, Imm(1));
  }

  cc.invoke(pFn, FuncSignature.build([], TypeId.void_));

  for (var i = 1; i < regCount; i++) {
    if (vars[i] != null) cc.add(vars[0]!, vars[i]!);
  }
  cc
    ..ret(vars[0]!)
    ..endFunc();
}

void _funcCallMisc6(X86Compiler cc, CaseFunctions fns) {
  final funcNode =
      cc.addFunc(FuncSignature.build([TypeId.uint32], TypeId.uint32));

  const kCount = 16;

  final argVal = cc.newGp32('arg_val');
  final retVal = cc.newGp32('ret_val');

  funcNode.setArg(0, 0, argVal);
  cc.add(argVal, Imm(1));

  final v = [for (var i = 0; i < kCount; i++) cc.newGp32('v$i')];

  cc.invoke(_fn(fns, 'called_fn'),
      FuncSignature.build([TypeId.uint32], TypeId.uint32))
    ..setArg(0, argVal)
    ..setRet(0, retVal);

  for (var i = 0; i < kCount; i++) {
    cc.mov(v[i], Imm(i + 1));
  }
  for (var i = 0; i < kCount; i++) {
    cc.add(argVal, v[i]);
  }

  cc
    ..add(retVal, argVal)
    ..ret(retVal)
    ..endFunc();
}

void _funcCallAvxClobber(X86Compiler cc, CaseFunctions fns) {
  final mainFunc = cc.addFunc(
      FuncSignature.build(List.filled(3, TypeId.uintPtr), TypeId.void_));
  mainFunc.frame
    ..setAvxEnabled()
    ..setAvxCleanup();

  // We need a Windows calling convention to test this properly also on a
  // non-Windows machine.
  final helperFunc = cc.newFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.uintPtr], TypeId.void_, CallConvId.x64Windows));
  helperFunc.frame
    ..setAvxEnabled()
    ..setAvxCleanup();

  {
    final dPtr = cc.newGpPtr('d_ptr');
    final aPtr = cc.newGpPtr('a_ptr');
    final bPtr = cc.newGpPtr('b_ptr');
    final tPtr = cc.newGpPtr('t_ptr');
    final acc = <X86Ymm>[];
    final stack = cc.newStack(32, 1, 'stack');

    mainFunc.setArg(0, 0, dPtr);
    mainFunc.setArg(1, 0, aPtr);
    mainFunc.setArg(2, 0, bPtr);

    cc.lea(tPtr, stack);
    for (var i = 0; i < 8; i++) {
      acc.add(cc.newYmm('acc$i'));
      cc.inst(X86InstId.kVmovdqu, [acc[i], X86Mem.base(aPtr)]);
    }

    cc.invoke(
        LabelOp(helperFunc.label),
        FuncSignature.build([TypeId.uintPtr, TypeId.uintPtr], TypeId.void_,
            CallConvId.x64Windows))
      ..setArg(0, tPtr)
      ..setArg(1, bPtr);

    for (var i = 1; i < 8; i++) {
      cc.inst(X86InstId.kVpaddd, [acc[0], acc[0], acc[i]]);
    }

    cc
      ..inst(X86InstId.kVpaddd, [acc[0], acc[0], X86Mem.base(tPtr)])
      ..inst(X86InstId.kVmovdqu, [X86Mem.base(dPtr), acc[0]])
      ..endFunc();
  }

  {
    cc.addFuncNode(helperFunc);

    final dPtr = cc.newGpPtr('d_ptr');
    final aPtr = cc.newGpPtr('a_ptr');

    helperFunc.setArg(0, 0, dPtr);
    helperFunc.setArg(1, 0, aPtr);

    final tmp = cc.newGpPtr('tmp');
    final acc = cc.newYmm('acc');

    cc
      ..mov(tmp, Imm(1))
      // Upstream moves the 64-bit `tmp` with `vmovd(acc.xmm(), tmp)`,
      // which upstream's own validation rejects ("InvalidInstruction:
      // vmovd acc@xmm, tmp@gpq"; VMOVD takes a 32-bit register). The
      // port moves its 32-bit part when the code is validated.
      ..inst(X86InstId.kVmovd, [X86Xmm(acc.id), fns.validated ? tmp.as32 : tmp])
      ..inst(X86InstId.kVpbroadcastd, [acc, X86Xmm(acc.id)])
      ..inst(X86InstId.kVpaddd, [acc, acc, X86Mem.base(aPtr)])
      ..inst(X86InstId.kVmovdqu, [X86Mem.base(dPtr), acc])
      ..endFunc();
  }
}

// =============================================================================
// Misc
// =============================================================================

void _vecToScalar(X86Compiler cc, CaseFunctions fns) {
  const kVecCount = 64;
  final func = cc.addFunc(FuncSignature.build([TypeId.uint32], TypeId.uint32));
  final x = cc.newGp32('x');
  final t = cc.newGp32('t');
  func.setArg(0, 0, x);
  final v = <X86Xmm>[];
  for (var i = 0; i < kVecCount; i++) {
    v.add(cc.newXmm('v$i'));
    if (i != 0) cc.add(x, Imm(1));
    cc.movd(v[i], x);
  }
  cc.xor_(x, x);
  for (var i = 0; i < kVecCount; i++) {
    cc
      ..movd(t, v[i])
      ..add(x, t);
  }
  cc
    ..ret(x)
    ..endFunc();
}

/// `X86Test_MiscLocalConstPool` / `X86Test_MiscGlobalConstPool`.
void _miscConstPool(X86Compiler cc, ConstPoolScope scope) {
  cc.addFunc(FuncSignature.build([], TypeId.int32));
  final v0 = cc.newGp32('v0');
  final v1 = cc.newGp32('v1');
  final c0 = cc.newInt32Const(scope, 200);
  final c1 = cc.newInt32Const(scope, 33);
  cc
    ..mov(v0, c0)
    ..mov(v1, c1)
    ..add(v0, v1)
    ..ret(v0)
    ..endFunc();
}

void _miscMultiRet(X86Compiler cc, CaseFunctions fns) {
  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32, TypeId.int32], TypeId.int32));
  final op = cc.newGp32('op');
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final lZero = cc.newLabel();
  final lAdd = cc.newLabel();
  final lSub = cc.newLabel();
  final lMul = cc.newLabel();
  final lDiv = cc.newLabel();
  funcNode.setArg(0, 0, op);
  funcNode.setArg(1, 0, a);
  funcNode.setArg(2, 0, b);
  cc
    ..cmp(op, Imm(0))
    ..jz(lAdd)
    ..cmp(op, Imm(1))
    ..jz(lSub)
    ..cmp(op, Imm(2))
    ..jz(lMul)
    ..cmp(op, Imm(3))
    ..jz(lDiv)
    ..bind(lZero)
    ..xor_(a, a)
    ..ret(a)
    ..bind(lAdd)
    ..add(a, b)
    ..ret(a)
    ..bind(lSub)
    ..sub(a, b)
    ..ret(a)
    ..bind(lMul)
    ..imul(a, b)
    ..ret(a)
    ..bind(lDiv)
    ..cmp(b, Imm(0))
    ..jz(lZero);
  final zero = cc.newGp32('zero');
  cc
    ..xor_(zero, zero)
    ..idiv(zero, a, b)
    ..ret(a)
    ..endFunc();
}

void _miscMultiFunc(X86Compiler cc, CaseFunctions fns) {
  final f1Node = cc
      .newFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));
  final f2Node = cc
      .newFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));

  {
    final a = cc.newGp32('a');
    final b = cc.newGp32('b');

    cc.addFuncNode(f1Node);
    f1Node.setArg(0, 0, a);
    f1Node.setArg(1, 0, b);

    cc.invoke(LabelOp(f2Node.label),
        FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32))
      ..setArg(0, a)
      ..setArg(1, b)
      ..setRet(0, a);
    cc
      ..ret(a)
      ..endFunc();
  }

  {
    final a = cc.newGp32('a');
    final b = cc.newGp32('b');

    cc.addFuncNode(f2Node);
    f2Node.setArg(0, 0, a);
    f2Node.setArg(1, 0, b);

    cc
      ..add(a, b)
      ..ret(a)
      ..endFunc();
  }
}

void _miscUnfollow(X86Compiler cc, CaseFunctions fns) {
  // NOTE: Fastcall calling convention is the most appropriate here as all
  // arguments are passed via registers and there won't be any stack
  // misalignment in the `handler()`. This was failing on MacOS when
  // targeting 32-bit mode.
  final a = cc.newGp32('a');
  final b = cc.newGpPtr('b');
  final tramp = cc.newLabel();

  final funcNode = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.uintPtr], TypeId.int32, CallConvId.fastCall));
  funcNode.setArg(0, 0, a);
  funcNode.setArg(1, 0, b);

  cc
    ..cmp(a, Imm(0))
    ..jz(tramp)
    ..ret(a)
    ..bind(tramp);
  cc.unfollow().jmpIndirect(b);
  cc.endFunc();
}
