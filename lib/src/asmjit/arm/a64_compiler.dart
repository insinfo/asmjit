import '../core/compiler.dart';
import 'a64_assembler.dart';
import 'a64_emit_helper.dart';
import 'a64_emitter.dart';
import '../core/labels.dart';
import '../core/environment.dart';
import 'a64_inst_db.g.dart';
import 'a64.dart';
import '../core/reg_type.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/type.dart';
import '../core/reg_utils.dart';
import '../core/builder.dart' as ir;
import 'a64_serializer.dart';
import 'a64_rapass.dart';

/// AArch64 Compiler.
class A64Compiler extends BaseCompiler with A64EmitterExplicit<A64Compiler> {
  A64Compiler({Environment? env, LabelManager? labelManager})
      : super(env: env, labelManager: labelManager) {
    // `a64::Compiler::on_attach()`.
    addPass(A64RAPass(this));
  }

  A64Gp newGp(RegType type, [String? name]) {
    final is32 = type == RegType.gp32;
    final vreg = newVirtReg(
        is32 ? TypeId.int32 : TypeId.int64,
        OperandSignature.fromRegTypeAndGroup(
            is32 ? RegType.gp32 : RegType.gp64, RegGroup.gp),
        name);
    return A64Gp(vreg.id, is32 ? 32 : 64);
  }

  A64Gp newGp32([String? name]) => newGp(RegType.gp32, name);
  A64Gp newGp64([String? name]) => newGp(RegType.gp64, name);

  // AArch64 usually uses 64-bit pointers
  A64Gp newGpPtr([String? name]) => newGp(RegType.gp64, name);

  /// New virtual SIMD&FP register. The allocator always treats it as a full
  /// 128-bit register; [size] only selects the default view.
  A64Vec newVec(int size, [String? name]) {
    final vreg = newVirtReg(
        TypeId.int8x16,
        OperandSignature.fromRegTypeAndGroup(RegType.vec128, RegGroup.vec),
        name);
    return A64Vec(vreg.id, size);
  }

  // Aliases for typed vectors
  A64Vec newVecB([String? name]) => newVec(8, name);
  A64Vec newVecH([String? name]) => newVec(16, name);

  /// `new_vec_s()`: a 32-bit register (`TypeId::kFloat32`, `kVec32`).
  A64Vec newVecS([String? name]) =>
      _newTypedVec(TypeId.float32, RegType.vec32, 32, name);

  /// `new_vec_d()`: a 64-bit register (`TypeId::kFloat64`, `kVec64`).
  A64Vec newVecD([String? name]) =>
      _newTypedVec(TypeId.float64, RegType.vec64, 64, name);

  /// `new_vec_q()`: a 128-bit register (`TypeId::kInt32x4`, `kVec128`).
  A64Vec newVecQ([String? name]) =>
      _newTypedVec(TypeId.int32x4, RegType.vec128, 128, name);

  A64Vec _newTypedVec(TypeId typeId, RegType type, int bits, String? name) {
    final vreg = newVirtReg(
        typeId, OperandSignature.fromRegTypeAndGroup(type, RegGroup.vec), name);
    return A64Vec(vreg.id, bits);
  }

  /// Calls [target] (a register, memory, label or [Imm] address) with
  /// [signature] (`invoke()`, always emitted as BLR as upstream); the
  /// arguments and return values are set on the returned [InvokeNode].
  InvokeNode invoke(Operand target, FuncSignature signature) =>
      addInvokeNode(A64InstId.kBlr, target, signature);

  /// `br(target)` of [A64EmitterExplicit], or `br(target, annotation)`
  /// (`a64::Compiler`): a branch to a register [o0] (a jump table) whose
  /// possible targets are [annotation]; without one the register allocator
  /// assumes it can reach any block.
  @override
  void br(Object o0, [JumpAnnotation? annotation]) {
    if (annotation == null) {
      super.br(o0 as A64Gp);
    } else {
      emitAnnotatedJump(A64InstId.kBr, operandOf(o0), annotation);
    }
  }

  /// Returns from the function (`ret()`, `ret(o0)`, `ret(o0, o1)` of
  /// `a64::Compiler`: `add_ret()`), the return values in [o0] and [o1]; it
  /// hides the RET instruction of [A64EmitterExplicit], as upstream.
  @override
  void ret([Operand? o0, Operand? o1]) {
    addNode(FuncRetNode([if (o0 != null) o0, if (o1 != null) o1]));
  }

  @override
  ir.Operand operandOf(Object o) => a64OperandOf(o) ?? super.operandOf(o);

  void bHi(Label target) =>
      inst(A64InstId.kB_cond, [A64CondOp(A64Cond.hi), ir.LabelOp(target)],
          type: ir.NodeType.jump);

  void finalize() {
    runPasses();
  }

  /// `new_stack()`: a memory operand of a new stack area of [size] bytes
  /// (a register home of its virtual register, as upstream).
  A64Mem newStack(int size, [int alignment = 1, String? name]) =>
      newStackRegHome(size, alignment, name);

  @override
  A64Mem newStackRegHome(int size, int alignment, [String? name]) {
    final vReg = createStackVirtReg(size, alignment, name);
    return A64Mem.raw(base: A64Gp(vReg.id, 64), regHome: true);
  }

  /// Emits the function prolog described by [frame] (`emit_prolog()`).
  @override
  AsmJitError emitProlog(FuncFrame frame) =>
      A64EmitHelper(this).emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  @override
  AsmJitError emitEpilog(FuncFrame frame) =>
      A64EmitHelper(this).emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  @override
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      A64EmitHelper(this).emitArgsAssignment(frame, args);

  @override
  void serializeToAssembler(BaseEmitter assembler) {
    if (assembler is! A64Assembler) {
      throw ArgumentError('A64Compiler requires A64Assembler');
    }
    // `Compiler::finalize()`: the assembler gets the compiler's encoding and
    // diagnostic options (`add_encoding_options()`,
    // `add_diagnostic_options()`) and reports to the same error handler
    // (upstream both use the error handler of the CodeHolder).
    assembler.encodingOptions |= encodingOptions;
    assembler.diagnosticOptions |= diagnosticOptions;
    assembler.errorHandler ??= errorHandler;
    final serializer = A64Serializer(assembler);
    ir.serializeNodes(nodes, serializer);
  }
}
