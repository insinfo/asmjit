/// RISC-V 64 Compiler.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. This
/// mirrors upstream `a64::Compiler` (asmjit/arm/a64compiler.h,
/// arm/a64_compiler.dart): the typed instruction API with virtual
/// registers, functions with the LP64D convention (rv_func.dart), calls
/// (`invoke()`), returns and the register allocation of [RVRAPass].
library;

import '../core/arch.dart';
import '../core/builder.dart' as ir;
import '../core/compiler.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/labels.dart';
import '../core/reg_type.dart';
import '../core/reg_utils.dart' show OperandSignature;
import '../core/type.dart';
import 'rv_assembler.dart';
import 'rv_emit_helper.dart';
import 'rv_emitter.dart';
import 'rv_inst_db.g.dart';
import 'rv_operand.dart';
import 'rv_rapass.dart';
import 'rv_serializer.dart';

/// RISC-V 64 Compiler (the role of `a64::Compiler`).
///
/// Virtual registers: [newGp] (64-bit, `int64_t`), [newGp32] (a 32-bit
/// value, spilled with `sw` and reloaded with `lw`: RV64 keeps 32-bit
/// values sign extended), [newGpPtr], [newFp32] (`float`) and [newFp64]
/// (`double`); [newStack] for stack memory. Functions follow the LP64D
/// convention; as upstream, the values passed to calls and returned are not
/// converted: a 32-bit integer argument must be sign extended (LP64D) by
/// the code that computes it (`addiw`, `lw`...).
class RVCompiler extends BaseCompiler with RVEmitterExplicit<RVCompiler> {
  RVCompiler({Environment? env, LabelManager? labelManager})
      : super(
            env: env ??
                const Environment(
                    arch: Arch.riscv64, objectFormat: ObjectFormat.jit),
            labelManager: labelManager) {
    // `on_attach()`.
    addPass(RVRAPass(this));
  }

  RVGp _newGp(TypeId typeId, String? name) {
    final vreg = newVirtReg(typeId,
        OperandSignature.fromRegTypeAndGroup(RegType.gp64, RegGroup.gp), name);
    return RVGp(vreg.id);
  }

  RVFp _newFp(TypeId typeId, String? name) {
    final vreg = newVirtReg(
        typeId,
        OperandSignature.fromRegTypeAndGroup(RegType.vec64, RegGroup.vec),
        name);
    return RVFp(vreg.id);
  }

  /// A new 64-bit GP virtual register (`int64_t`).
  RVGp newGp([String? name]) => _newGp(TypeId.int64, name);

  /// A new 64-bit GP virtual register (`int64_t`), as [newGp].
  RVGp newGp64([String? name]) => _newGp(TypeId.int64, name);

  /// A new GP virtual register holding a 32-bit value (`int32_t`).
  RVGp newGp32([String? name]) => _newGp(TypeId.int32, name);

  /// A new GP virtual register holding a pointer (`uintptr_t`).
  RVGp newGpPtr([String? name]) => _newGp(TypeId.uint64, name);

  /// A new FP virtual register holding a `float`.
  RVFp newFp32([String? name]) => _newFp(TypeId.float32, name);

  /// A new FP virtual register holding a `double`.
  RVFp newFp64([String? name]) => _newFp(TypeId.float64, name);

  /// Calls [target] with [signature] (`invoke()`): a [Label] or
  /// [ir.LabelOp] (`call`, +-2GiB), a register (`jalr`), or an absolute
  /// address as an `int` or [ir.Imm] (loaded with `li` and called with
  /// `jalr`). The arguments and return values are set on the returned
  /// [InvokeNode].
  InvokeNode invoke(Object target, FuncSignature signature) {
    final op = operandOf(target);
    return addInvokeNode(
        op is ir.LabelOp ? RVInstId.kCall : RVInstId.kJalr, op, signature);
  }

  /// `jr(rs1)` of [RVEmitterExplicit], or `jr(rs1, annotation)`: an
  /// indirect jump through [o0] (a jump table) whose possible targets are
  /// [annotation]; without one the register allocator assumes it can reach
  /// any block.
  @override
  void jr(RVGp o0, [JumpAnnotation? annotation]) {
    if (annotation == null) {
      super.jr(o0);
    } else {
      emitAnnotatedJump(RVInstId.kJr, o0, annotation);
    }
  }

  /// Returns from the function (`ret()`, `ret(o0)`, `ret(o0, o1)`:
  /// `add_ret()`), the return values in [o0] and [o1]; it hides the `ret`
  /// instruction of [RVEmitterExplicit], as upstream's compilers do.
  @override
  void ret([ir.Operand? o0, ir.Operand? o1]) {
    addNode(FuncRetNode([if (o0 != null) o0, if (o1 != null) o1]));
  }

  /// Loads the address of [mem] into [rd] (`load_address_of()`, the role of
  /// upstream's AArch64 `adr` with a memory operand): `la rd, mem`,
  /// rewritten by the register allocator to `addi rd, base, offset`. With
  /// a [newStack] memory operand this is the address of the stack area.
  void loadAddressOf(RVGp rd, RVMem mem) => emit(RVInstId.kLa, [rd, mem]);

  @override
  void finalize() {
    runPasses();
  }

  /// `new_stack()`: a memory operand of a new stack area of [size] bytes
  /// (a register home of its virtual register, as upstream).
  RVMem newStack(int size, [int alignment = 1, String? name]) =>
      newStackRegHome(size, alignment, name);

  @override
  RVMem newStackRegHome(int size, int alignment, [String? name]) {
    final vReg = createStackVirtReg(size, alignment, name);
    return RVMem.regHome(RVGp(vReg.id));
  }

  /// Emits the function prolog described by [frame] (`emit_prolog()`).
  @override
  AsmJitError emitProlog(FuncFrame frame) =>
      RVEmitHelper(this).emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  @override
  AsmJitError emitEpilog(FuncFrame frame) =>
      RVEmitHelper(this).emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  @override
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      RVEmitHelper(this).emitArgsAssignment(frame, args);

  @override
  void serializeToAssembler(BaseEmitter assembler) {
    if (assembler is! RV64Assembler) {
      throw ArgumentError('RVCompiler requires RV64Assembler');
    }
    // `Compiler::finalize()`: the assembler gets the compiler's encoding and
    // diagnostic options and reports to the same error handler.
    assembler.encodingOptions |= encodingOptions;
    assembler.diagnosticOptions |= diagnosticOptions;
    assembler.errorHandler ??= errorHandler;
    ir.serializeNodes(nodes, RVSerializer(assembler));
  }
}
