import 'dart:typed_data';

import '../core/compiler.dart';
import 'x86_assembler.dart';
import '../core/labels.dart';
import '../core/environment.dart';
import 'x86_inst_db.g.dart';
import 'x86.dart';
import 'x86_operands.dart';
import 'x86_simd.dart';
import '../core/reg_type.dart';
import '../core/builder.dart' as ir;
import 'x86_serializer.dart';
import 'x86_rapass.dart';
import '../core/reg_utils.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/type.dart';
import 'x86_emit.dart' show X86EmitOptions;
import 'x86_emit_helper.dart';
import 'x86_emitter.dart';

/// X86 Compiler.
class X86Compiler extends BaseCompiler with X86EmitterExplicit<X86Compiler> {
  X86Compiler({Environment? env, LabelManager? labelManager})
      : super(env: env, labelManager: labelManager) {
    // Passes must be ordered!
    // `x86::Compiler::on_attach()`.
    addPass(X86RAPass(this));
  }

  /// New virtual register of [typeId] whose operand signature is
  /// [regType] (`new_virt_reg()`), so its size is the declared one even when
  /// an instruction uses a narrower view of it.
  int _newTypedVirtId(TypeId typeId, RegType regType, String? name) =>
      newVirtReg(
              typeId,
              OperandSignature.fromRegTypeAndGroup(
                  regType, RegUtils.groupOf(regType)),
              name)
          .id;

  X86Gp newGp(RegType type, [String? name]) {
    switch (type) {
      case RegType.gp8Lo:
        return X86Gp.r8(_newTypedVirtId(TypeId.int8, type, name));
      case RegType.gp16:
        return X86Gp.r16(_newTypedVirtId(TypeId.int16, type, name));
      case RegType.gp64:
        return X86Gp.r64(_newTypedVirtId(TypeId.int64, type, name));
      default:
        return X86Gp.r32(_newTypedVirtId(TypeId.int32, RegType.gp32, name));
    }
  }

  X86Gp newGp8([String? name]) => newGp(RegType.gp8Lo, name);
  X86Gp newGp16([String? name]) => newGp(RegType.gp16, name);
  X86Gp newGp32([String? name]) => newGp(RegType.gp32, name);
  X86Gp newGp64([String? name]) => newGp(RegType.gp64, name);
  X86Gp newGpPtr([String? name]) =>
      newGp(arch.is64Bit ? RegType.gp64 : RegType.gp32, name);

  X86Xmm newXmm([String? name]) =>
      X86Xmm(_newTypedVirtId(TypeId.int32x4, RegType.vec128, name));
  X86Ymm newYmm([String? name]) =>
      X86Ymm(_newTypedVirtId(TypeId.int32x8, RegType.vec256, name));
  X86Zmm newZmm([String? name]) =>
      X86Zmm(_newTypedVirtId(TypeId.int32x16, RegType.vec512, name));
  X86KReg newKReg([String? name]) =>
      X86KReg(_newTypedVirtId(TypeId.mask64, RegType.mask, name));

  /// A vector register of [typeId] (`new_reg<Vec>(type_id)`): XMM, YMM or
  /// ZMM by the size of the type.
  BaseReg newVecOfType(TypeId typeId, [String? name]) =>
      switch (typeId.sizeInBytes) {
        64 => X86Zmm(_newTypedVirtId(typeId, RegType.vec512, name)),
        32 => X86Ymm(_newTypedVirtId(typeId, RegType.vec256, name)),
        _ => X86Xmm(_newTypedVirtId(typeId, RegType.vec128, name)),
      };

  /// `new_xmm_ss()`: XMM register holding a scalar `float`.
  X86Xmm newXmmSs([String? name]) =>
      X86Xmm(_newTypedVirtId(TypeId.float32x1, RegType.vec128, name));

  /// `new_xmm_sd()`: XMM register holding a scalar `double`.
  X86Xmm newXmmSd([String? name]) =>
      X86Xmm(_newTypedVirtId(TypeId.float64x1, RegType.vec128, name));

  /// `new_kb()`, `new_kw()`, `new_kd()`, `new_kq()`: AVX-512 mask registers.
  X86KReg newKb([String? name]) =>
      X86KReg(_newTypedVirtId(TypeId.mask8, RegType.mask, name));
  X86KReg newKw([String? name]) =>
      X86KReg(_newTypedVirtId(TypeId.mask16, RegType.mask, name));
  X86KReg newKd([String? name]) =>
      X86KReg(_newTypedVirtId(TypeId.mask32, RegType.mask, name));
  X86KReg newKq([String? name]) =>
      X86KReg(_newTypedVirtId(TypeId.mask64, RegType.mask, name));

  /// Create new 128-bit vector register (XMM).
  X86Xmm newXmmF32x1([String? name]) => newXmmSs(name);
  X86Xmm newXmmF64x1([String? name]) => newXmmSd(name);

  /// `new_vec128_f32x4()` / `new_xmm_ps()` (`TypeId::kFloat32x4`).
  X86Xmm newXmmF32x4([String? name]) =>
      X86Xmm(_newTypedVirtId(TypeId.float32x4, RegType.vec128, name));

  /// `new_vec128_f64x2()` / `new_xmm_pd()` (`TypeId::kFloat64x2`).
  X86Xmm newXmmF64x2([String? name]) =>
      X86Xmm(_newTypedVirtId(TypeId.float64x2, RegType.vec128, name));
  X86Xmm newXmmInt32x4([String? name]) => newXmm(name);
  X86Xmm newXmmInt64x2([String? name]) => newXmm(name);
  X86Xmm newXmmInt8x16([String? name]) => newXmm(name);
  X86Xmm newXmmInt16x8([String? name]) => newXmm(name);

  /// Create new 256-bit vector register (YMM).
  X86Ymm newYmmF32x8([String? name]) => newYmm(name);
  X86Ymm newYmmF64x4([String? name]) => newYmm(name);
  X86Ymm newYmmInt32x8([String? name]) => newYmm(name);
  X86Ymm newYmmInt64x4([String? name]) => newYmm(name);
  X86Ymm newYmmInt8x32([String? name]) => newYmm(name);
  X86Ymm newYmmInt16x16([String? name]) => newYmm(name);

  /// Create new 512-bit vector register (ZMM).
  X86Zmm newZmmF32x16([String? name]) => newZmm(name);
  X86Zmm newZmmF64x8([String? name]) => newZmm(name);
  X86Zmm newZmmInt32x16([String? name]) => newZmm(name);
  X86Zmm newZmmInt64x8([String? name]) => newZmm(name);
  X86Zmm newZmmInt8x64([String? name]) => newZmm(name);
  X86Zmm newZmmInt16x32([String? name]) => newZmm(name);

  // ===========================================================================
  // Constants (x86::Compiler::new_const() ...)
  // ===========================================================================

  /// `new_const(scope, data, size)`: a RIP-relative memory operand of the
  /// constant [data] in the constant pool of [scope].
  X86RipMem newConst(ConstPoolScope scope, List<int> data) {
    final (label, offset) = newConstData(scope, data);
    return X86RipMem(label: label, displacement: offset, size: data.length);
  }

  static List<int> _bytesOf(int value, int size) =>
      [for (var i = 0; i < size; i++) (value >> (8 * i)) & 0xFF];

  X86RipMem newByteConst(ConstPoolScope scope, int value) =>
      newConst(scope, _bytesOf(value, 1));
  X86RipMem newInt16Const(ConstPoolScope scope, int value) =>
      newConst(scope, _bytesOf(value, 2));
  X86RipMem newInt32Const(ConstPoolScope scope, int value) =>
      newConst(scope, _bytesOf(value, 4));
  X86RipMem newInt64Const(ConstPoolScope scope, int value) =>
      newConst(scope, _bytesOf(value, 8));
  X86RipMem newFloatConst(ConstPoolScope scope, double value) {
    final bd = ByteData(4)..setFloat32(0, value, Endian.little);
    return newConst(scope, bd.buffer.asUint8List());
  }

  X86RipMem newDoubleConst(ConstPoolScope scope, double value) {
    final bd = ByteData(8)..setFloat64(0, value, Endian.little);
    return newConst(scope, bd.buffer.asUint8List());
  }

  // ===========================================================================
  // Instruction options (x86::EmitterExplicitT)
  // ===========================================================================

  /// `unfollow()`: the register allocator does not follow the next jump
  /// (it has no successors).
  X86Compiler unfollow() {
    instOptions |= X86EmitOptions.kUnfollow;
    return this;
  }

  /// `new_stack()`: a memory operand of a new stack area of [size] bytes
  /// (a register home of its virtual register, without size, as upstream).
  X86Mem newStack(int size, [int alignment = 1, String? name]) =>
      newStackRegHome(size, alignment, name);

  @override
  X86Mem newStackRegHome(int size, int alignment, [String? name]) {
    final vReg = createStackVirtReg(size, alignment, name);
    return X86Mem(
        base: arch.is64Bit ? X86Gp.r64(vReg.id) : X86Gp.r32(vReg.id),
        regHome: true);
  }

  /// Create new memory operand with index.
  X86Mem newMemWithIndex(X86Mem base, X86Gp index, [int shift = 0]) {
    return X86Mem.baseIndexScale(
        base.base ?? X86Gp.rsp, index, shift > 0 ? shift : 1,
        disp: base.displacement, size: base.size);
  }

  void finalize() {
    runPasses();
  }

  @override

  /// Emits the function prolog described by [frame] (`emit_prolog()`:
  /// `x86::EmitHelper` with the AVX state of the frame).
  @override
  AsmJitError emitProlog(FuncFrame frame) => X86EmitHelper(this,
          avxEnabled: frame.isAvxEnabled(),
          avx512Enabled: frame.isAvx512Enabled())
      .emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  @override
  AsmJitError emitEpilog(FuncFrame frame) => X86EmitHelper(this,
          avxEnabled: frame.isAvxEnabled(),
          avx512Enabled: frame.isAvx512Enabled())
      .emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  @override
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      X86EmitHelper(this,
              avxEnabled: frame.isAvxEnabled(),
              avx512Enabled: frame.isAvx512Enabled())
          .emitArgsAssignment(frame, args);

  @override
  void serializeToAssembler(BaseEmitter assembler) {
    if (assembler is! X86Assembler) {
      throw ArgumentError('X86Compiler requires X86Assembler');
    }
    // `Compiler::finalize()`: the assembler gets the compiler's encoding and
    // diagnostic options (`add_encoding_options()`,
    // `add_diagnostic_options()`) and reports to the same error handler
    // (upstream both use the error handler of the CodeHolder).
    assembler.encodingOptions |= encodingOptions;
    assembler.diagnosticOptions |= diagnosticOptions;
    assembler.errorHandler ??= errorHandler;
    final serializer = X86Serializer(assembler);
    ir.serializeNodes(nodes, serializer);
  }

  // ===========================================================================
  // Basic instructions
  // ===========================================================================

  /// Returns from the function (`ret()`, `ret(o0)`, `ret(o0, o1)` of
  /// `x86::Compiler`: `add_ret()`), the return values in [o0] and [o1].
  void ret([Operand? o0, Operand? o1]) {
    addNode(FuncRetNode([if (o0 != null) o0, if (o1 != null) o1]));
  }

  void retImm(int imm16) => inst(X86InstId.kRet, [Imm(imm16)]);

  // ===========================================================================
  // Arithmetic
  // ===========================================================================

  void not(Operand dst) => inst(X86InstId.kNot, [dst]);

  // ===========================================================================
  // Control Flow
  // ===========================================================================

  /// `jmp(target)` of [X86EmitterExplicit], or `jmp(target, annotation)`
  /// (`x86::Compiler`): a jump to a register or memory [o0] (a jump table)
  /// whose possible targets are [annotation].
  @override
  void jmp(Object o0, [JumpAnnotation? annotation]) {
    if (annotation == null) {
      super.jmp(o0);
    } else {
      emitAnnotatedJump(X86InstId.kJmp, operandOf(o0), annotation);
    }
  }

  /// Jump to a register or memory [target] (a jump table) whose possible
  /// targets are [annotation] (`jmp(target, annotation)`); without one the
  /// register allocator assumes it can reach any block.
  JumpNode jmpIndirect(Operand target, [JumpAnnotation? annotation]) =>
      emitAnnotatedJump(X86InstId.kJmp, target, annotation);

  /// Calls [target] (an [Imm] address, a [LabelOp] / function label, a
  /// register or a memory operand) with [signature] (`invoke()`); the
  /// arguments and return values are set on the returned [InvokeNode].
  InvokeNode invoke(Operand target, FuncSignature signature) =>
      addInvokeNode(X86InstId.kCall, target, signature);

  // ===========================================================================
  // SIMD (Manual additions)
  // ===========================================================================

  // String instructions (explicit memory operands, `movs(dst, src)`).

  // SSE.
}
