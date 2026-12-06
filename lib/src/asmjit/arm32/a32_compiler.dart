/// AArch32 (A32) Compiler.
///
/// **No upstream counterpart** (upstream has no AArch32 backend); mirrors
/// upstream's `a64::Compiler` (arm/a64compiler.h, ported in
/// arm/a64_compiler.dart): virtual registers, functions, `invoke()`,
/// `ret()`, stack areas and the register allocation pass ([A32RAPass]).
///
/// ```dart
/// final cc = A32Compiler(env: code.env, labelManager: code.labelManager);
/// final f = cc.addFunc(FuncSignature.build(
///     [TypeId.int32, TypeId.int32], TypeId.int32));
/// final a = cc.newGp32('a');
/// final b = cc.newGp32('b');
/// f.setArg(0, 0, a);
/// f.setArg(1, 0, b);
/// cc.add(a, a, b);
/// cc.ret(a);
/// cc.endFunc();
/// cc.finalize();
/// cc.serializeToAssembler(A32Assembler(code));
/// ```
///
/// The VFP registers: [newVecS] (`float`, `s` registers) and [newVecD]
/// (`double`, `d` registers) virtual registers are allocated to `d0`-`d15`
/// (see a32_rapass.dart); 128-bit (Q) virtual registers are not supported
/// by the register allocator.
library;

import 'dart:typed_data';

import '../core/builder.dart' as ir;
import '../core/compiler.dart';
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/labels.dart';
import '../core/reg_type.dart';
import '../core/type.dart';
import '../core/reg_utils.dart' show OperandSignature;
import 'a32.dart';
import 'a32_assembler.dart';
import 'a32_emit_helper.dart';
import 'a32_emitter.dart';
import 'a32_inst_db.g.dart';
import 'a32_rapass.dart';
import 'a32_serializer.dart';

/// AArch32 Compiler (`a32::Compiler`).
class A32Compiler extends BaseCompiler with A32EmitterExplicit<A32Compiler> {
  A32Compiler({Environment? env, LabelManager? labelManager})
      : super(env: env ?? Environment.arm(), labelManager: labelManager) {
    // `on_attach()`.
    addPass(A32RAPass(this));
  }

  /// A new virtual GP register (32-bit, `new_gp32()`).
  A32Gp newGp32([String? name]) {
    final vreg = newVirtReg(TypeId.int32,
        OperandSignature.fromRegTypeAndGroup(RegType.gp32, RegGroup.gp), name);
    return A32Gp(vreg.id);
  }

  /// `new_gp()`: the GP registers of AArch32 are 32-bit.
  A32Gp newGp([String? name]) => newGp32(name);

  /// `new_gp_ptr()`: a pointer-sized (32-bit) GP register.
  A32Gp newGpPtr([String? name]) {
    final vreg = newVirtReg(TypeId.uintPtr.deabstract(4),
        OperandSignature.fromRegTypeAndGroup(RegType.gp32, RegGroup.gp), name);
    return A32Gp(vreg.id);
  }

  /// `new_vec_s()`: a `float` register (`TypeId::kFloat32`, an `s`
  /// register).
  A32Vec newVecS([String? name]) {
    final vreg = newVirtReg(
        TypeId.float32,
        OperandSignature.fromRegTypeAndGroup(RegType.vec32, RegGroup.vec),
        name);
    return A32Vec.s(vreg.id);
  }

  /// `new_vec_d()`: a `double` register (`TypeId::kFloat64`, a `d`
  /// register).
  A32Vec newVecD([String? name]) {
    final vreg = newVirtReg(
        TypeId.float64,
        OperandSignature.fromRegTypeAndGroup(RegType.vec64, RegGroup.vec),
        name);
    return A32Vec.d(vreg.id);
  }

  /// Calls [target] with [signature] (`invoke()`): a [Label] is called with
  /// `bl`, a register with `blx`, and an address (`int` or [Imm]) is loaded
  /// into a new virtual register ([movImm32]) and called with `blx`. The
  /// arguments and return values are set on the returned [InvokeNode].
  InvokeNode invoke(Object target, FuncSignature signature) {
    if (target is int || target is Imm) {
      final address = target is Imm ? target.value : target as int;
      final reg = newGpPtr('invoke_target');
      movImm32(reg, address);
      target = reg;
    }
    final op = operandOf(target);
    return addInvokeNode(
        op is LabelOp ? A32InstId.kBl : A32InstId.kBlx, op, signature);
  }

  /// `bx(target)` of [A32EmitterExplicit], or `bx(target, annotation)`: a
  /// jump to a register [o0] (a jump table) whose possible targets are the
  /// labels of [o1] (a [JumpAnnotation]); without one the register
  /// allocator assumes it can reach any block.
  @override
  void bx([Object? o0, Object? o1]) {
    if (o1 is JumpAnnotation) {
      emitAnnotatedJump(A32InstId.kBx, operandOf(o0!), o1);
    } else {
      super.bx(o0, o1);
    }
  }

  /// Returns from the function (`ret()`, `ret(o0)`, `ret(o0, o1)`:
  /// `add_ret()`), the return values in [o0] and [o1] (two GP registers for
  /// a 64-bit integer).
  void ret([Operand? o0, Operand? o1]) {
    addNode(FuncRetNode([if (o0 != null) o0, if (o1 != null) o1]));
  }

  /// Loads the 32-bit [value] into [rd]: `mov` or `mvn` of an ARM modified
  /// immediate, otherwise `movw` and `movt` (`A32Assembler.movImm32()`).
  void movImm32(A32Gp rd, int value) => a32EmitMovImm32(emit, rd, value);

  /// `ldr rd, =value`: loads [value] from the local constant pool of the
  /// function (placed after its end, which must be within 4 KB).
  void ldrLiteral(A32Gp rd, int value) {
    final data = ByteData(4)..setUint32(0, value & 0xFFFFFFFF, Endian.little);
    final (label, offset) =
        newConstData(ConstPoolScope.local, data.buffer.asUint8List());
    ldr(rd, A32Mem.label(label, offset));
  }

  /// `vldr vd, =value`: loads the `double` (D register) or `float` (S
  /// register) [value] from the local constant pool (within 1 KB).
  void vldrLiteral(A32Vec vd, double value) {
    final bytes = vd.isD
        ? (ByteData(8)..setFloat64(0, value, Endian.little))
        : (ByteData(4)..setFloat32(0, value, Endian.little));
    final (label, offset) =
        newConstData(ConstPoolScope.local, bytes.buffer.asUint8List());
    emit(a32VldrVstrId(A32InstId.kVldr, vd.sizeBits),
        [vd, A32Mem.label(label, offset)]);
  }

  void finalize() {
    runPasses();
  }

  /// `new_stack()`: a memory operand of a new stack area of [size] bytes
  /// (a register home of its virtual register, as upstream).
  A32Mem newStack(int size, [int alignment = 1, String? name]) =>
      newStackRegHome(size, alignment, name);

  @override
  A32Mem newStackRegHome(int size, int alignment, [String? name]) {
    final vReg = createStackVirtReg(size, alignment, name);
    return A32Mem.raw(base: A32Gp(vReg.id), regHome: true);
  }

  /// Emits the function prolog described by [frame] (`emit_prolog()`).
  AsmJitError emitProlog(FuncFrame frame) =>
      A32EmitHelper(this, environment).emitProlog(frame);

  /// Emits the function epilog described by [frame] (`emit_epilog()`).
  AsmJitError emitEpilog(FuncFrame frame) =>
      A32EmitHelper(this, environment).emitEpilog(frame);

  /// Emits the moves that assign the function arguments [args]
  /// (`emit_args_assignment()`).
  AsmJitError emitArgsAssignment(FuncFrame frame, FuncArgsAssignment args) =>
      A32EmitHelper(this, environment).emitArgsAssignment(frame, args);

  @override
  void serializeToAssembler(BaseEmitter assembler) {
    if (assembler is! A32Assembler) {
      throw ArgumentError('A32Compiler requires A32Assembler');
    }
    // `Compiler::finalize()`: the assembler gets the compiler's encoding and
    // diagnostic options and reports to the same error handler.
    assembler.encodingOptions |= encodingOptions;
    assembler.diagnosticOptions |= diagnosticOptions;
    assembler.errorHandler ??= errorHandler;
    ir.serializeNodes(nodes, A32Serializer(assembler));
  }
}
