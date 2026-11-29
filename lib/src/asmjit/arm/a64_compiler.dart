import '../core/compiler.dart';
import 'a64_assembler.dart';
import 'a64_emit_helper.dart';
import 'a64_emitter.dart';
import '../core/labels.dart';
import '../core/rapass.dart';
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
import '../core/raarch.dart';

/// AArch64 Instruction Analyzer.
class A64InstructionAnalyzer extends InstructionAnalyzer {
  @override
  bool isJoin(ir.InstNode node) {
    return false; // Basic implementation
  }

  @override
  bool isJump(ir.InstNode node) {
    final id = node.instId;
    return id == A64InstId.kB ||
        id == A64InstId.kB_cond ||
        id == A64InstId.kBl ||
        id == A64InstId.kBr ||
        id == A64InstId.kBlr ||
        id == A64InstId.kRet ||
        id == A64InstId.kCbz ||
        id == A64InstId.kCbnz ||
        id == A64InstId.kTbz ||
        id == A64InstId.kTbnz;
  }

  @override
  bool isUnconditionalJump(ir.InstNode node) {
    final id = node.instId;
    return id == A64InstId.kB || id == A64InstId.kBr || id == A64InstId.kRet;
  }

  @override
  bool isReturn(ir.InstNode node) {
    return node.instId == A64InstId.kRet;
  }

  @override
  Label? getJumpTarget(ir.InstNode node) {
    // Check operands for label
    if (node.hasNoOperands) return null;
    final op = node.operands[0];
    if (op is ir.LabelOp) {
      return op.label;
    }
    // For CBZ/CBNZ target is usually second operand
    if (node.operands.length > 1 && node.operands.last is ir.LabelOp) {
      return (node.operands.last as ir.LabelOp).label;
    }
    return null;
  }

  @override
  void analyze(ir.BaseNode node, Set<BaseReg> def, Set<BaseReg> use) {
    if (node is! ir.InstNode) return;

    // Very basic analysis for MVP register allocation.
    // 1. Destination is usually operand 0 (Def).
    // 2. Sources are usually operands 1..N (Use).
    // EXCEPTIONS:
    // - STR (Store): Op0 is source (Use), Op1 is address (Use).
    // - CMP (Observe): All operands are Use.

    final id = node.instId;
    final ops = node.operands;

    if (ops.isEmpty) return;

    bool isStore =
        id == A64InstId.kStr || id == A64InstId.kStp || id == A64InstId.kSt1;
    bool isCmp =
        id == A64InstId.kCmp || id == A64InstId.kCmn || id == A64InstId.kTst;

    if (isStore || isCmp) {
      for (final op in ops) {
        if (op is BaseReg) use.add(op);
        if (op is A64Mem) {
          if (op.base != null) use.add(op.base!);
          if (op.index != null) use.add(op.index!);
        }
      }
      return;
    }

    // Default Case: Op0 is Def, rest are Use.
    final op0 = ops[0];
    if (op0 is BaseReg) {
      def.add(op0);
    }

    for (var i = 1; i < ops.length; i++) {
      final op = ops[i];
      if (op is BaseReg) use.add(op);
      if (op is A64Mem) {
        if (op.base != null) use.add(op.base!);
        if (op.index != null) use.add(op.index!);
      }
    }
  }
}

/// AArch64 Compiler.
class A64Compiler extends BaseCompiler with A64EmitterExplicit<A64Compiler> {
  @override
  BaseMem newStackSlot(int baseId, int offset, int size) {
    return A64Mem.baseOffset(sp, offset);
  }

  A64Compiler({Environment? env, LabelManager? labelManager})
      : super(env: env, labelManager: labelManager) {
    addPass(CFGBuilder(this, A64InstructionAnalyzer()));
    addPass(RAPass(this));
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
  A64Vec newVecS([String? name]) => newVec(32, name);
  A64Vec newVecD([String? name]) => newVec(64, name);
  A64Vec newVecQ([String? name]) => newVec(128, name);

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

  @override
  RAArch createRAArch() => A64RAArch();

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
    // `Compiler::finalize()`: the assembler gets the compiler's diagnostic
    // options (`add_diagnostic_options()`) and reports to the same error
    // handler (upstream both use the error handler of the CodeHolder).
    assembler.diagnosticOptions |= diagnosticOptions;
    assembler.errorHandler ??= errorHandler;
    final serializer = A64Serializer(assembler);
    ir.serializeNodes(nodes, serializer);
  }

  @override
  void emitMove(Operand dst, Operand src) {
    // AArch64 uses MOV for GP (alias of ORR/ADD) and FMOV/ORR for FP/SIMD.
    // The Assembler's kMov should handle aliasing if implemented, or we map to kMov.
    // Assuming A64InstId.kMov handles basic moves.
    inst(A64InstId.kMov, [dst, src]);
  }

  @override
  void emitSwap(Operand a, Operand b) {
    // AArch64 has no single instruction SWAP.
    // Must be handled by RA using temporary registers (3 moves).
    // If called here, it implies we need to emit swap instructions.
    // Without a scratch register, we can't easily swap two registers without XOR trick or stack.
    throw UnimplementedError(
        'emitSwap not implemented for AArch64 (requires scratch reg)');
  }
}
