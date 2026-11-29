/// AsmJit Compiler Infrastructure
///
/// Port of asmjit/core/compiler.h
///
/// Compiler is a high-level code-generation tool that provides register allocation
/// and automatic handling of function calling conventions.

import 'environment.dart';
import 'func.dart';
import 'globals.dart';
import 'labels.dart';
import 'error.dart';
import 'builder.dart';
import 'reg_utils.dart';
import 'arch.dart';
import 'const_pool.dart';
import 'type.dart';
import 'support.dart' as support;
import 'emitter.dart';
import 'formatter.dart';
import 'inst_api.dart';
import '../runtime/cpuinfo.dart' show CpuFeatures;
import 'reg_type.dart';

export 'builder.dart';
export 'emitter.dart';

/// Scope of a constant (`ConstPoolScope`).
enum ConstPoolScope {
  /// Local constant, emitted at the end of the current function.
  local,

  /// Global constant, emitted at the end of the code.
  global,
}

/// Jump annotation used to annotate jumps.
class JumpAnnotation {
  final BaseCompiler compiler;
  final int annotationId;
  final List<int> labelIds = [];

  JumpAnnotation(this.compiler, this.annotationId);

  bool hasLabel(Label label) => hasLabelId(label.id);
  bool hasLabelId(int labelId) => labelIds.contains(labelId);

  AsmJitError addLabel(Label label) => addLabelId(label.id);
  AsmJitError addLabelId(int labelId) {
    labelIds.add(labelId);
    return AsmJitError.ok;
  }
}

/// Jump instruction with [JumpAnnotation].
class JumpNode extends InstNode {
  JumpAnnotation? annotation;

  JumpNode(int instId, List<Operand> operands,
      {int options = 0, this.annotation})
      : super(instId, operands, options: options, type: NodeType.jump);
}

/// `VirtRegFlags`.
abstract final class VirtRegFlags {
  static const int kNone = 0x00;

  /// The virtual register is only used as an argument.
  static const int kIsFixed = 0x01;

  /// Virtual register is a stack area (`new_stack()`).
  static const int kIsStackArea = 0x02;

  /// Virtual register has a stack slot assigned by the register allocator.
  static const int kHasStackSlot = 0x04;
}

/// Virtual register data (`VirtReg`).
class VirtReg {
  /// Virtual ID.
  final int id;

  /// Register type of the virtual register (`reg_type()`).
  final RegType regType;

  /// Virtual size (in bytes) (`virt_size()`).
  int virtSize;

  /// Alignment (in bytes), a power of 2 (`alignment()`).
  int alignment;

  /// Type ID.
  final TypeId typeId;

  /// Name (optional).
  String? name;

  /// `VirtRegFlags` without the alignment.
  int regFlags;

  /// Virtual register weight for alloc/spill decisions (`weight()`).
  int weight = 0;

  /// Home register hint (`home_id_hint()`), `Reg::kIdBad` if none.
  int homeIdHint = 0xFF;

  /// Stack offset assigned by the register allocator (`stack_offset()`).
  int stackOffset = 0;

  /// Reference to `RAWorkReg`, used during register allocation.
  Object? workReg;

  VirtReg(this.id, this.regType, this.virtSize, this.alignment, this.typeId,
      {this.name, this.regFlags = VirtRegFlags.kNone});

  /// The operand signature (legacy accessor).
  OperandSignature get signature =>
      OperandSignature.fromRegTypeAndGroup(regType, RegUtils.groupOf(regType));

  /// Virtual size (legacy accessor of [virtSize]).
  int get size => virtSize;
  set size(int v) => virtSize = v;

  bool get isFixed => (regFlags & VirtRegFlags.kIsFixed) != 0;
  bool get isStackArea => (regFlags & VirtRegFlags.kIsStackArea) != 0;
  bool get hasStackSlot => (regFlags & VirtRegFlags.kHasStackSlot) != 0;

  /// Whether this is a stack area (legacy accessor of [isStackArea]).
  bool get isStack => isStackArea;

  bool get hasHomeIdHint => homeIdHint != 0xFF;
  void setHomeIdHint(int id) => homeIdHint = id & 0xFF;
  void resetHomeIdHint() => homeIdHint = 0xFF;

  void setWeight(int w) => weight = w & 0xFF;

  /// `assign_stack_slot()`.
  void assignStackSlot(int offset) {
    regFlags |= VirtRegFlags.kHasStackSlot;
    stackOffset = offset;
  }

  // Flags constants (legacy).
  static const int kIsStack = VirtRegFlags.kIsStackArea;
}

/// A register of an argument pack of a [FuncNode] (`RegOnly`).
class RegOnly {
  RegType type = RegType.none;
  int id = 0;

  bool get isReg => type != RegType.none;

  /// Alias of [id].
  int get regId => id;

  void init(RegType type, int id) {
    this.type = type;
    this.id = id;
  }

  void reset() {
    type = RegType.none;
    id = 0;
  }
}

/// `FuncNode::ArgPack`: the virtual registers of one function argument.
class FuncNodeArgPack {
  final List<RegOnly> _values =
      List.generate(Globals.kMaxValuePack, (_) => RegOnly());

  RegOnly operator [](int valueIndex) => _values[valueIndex];
}

/// Function node represents a function used by [BaseCompiler].
class FuncNode extends LabelNode {
  final FuncDetail funcDetail = FuncDetail();
  final FuncFrame funcFrame = FuncFrame();

  /// Function exit label (`exit_node()`).
  LabelNode? exitNode;

  /// Function end sentinel (`end_node()`).
  SentinelNode? end;

  /// Arguments mapped to virtual registers (`_args`).
  List<FuncNodeArgPack>? _argPacks;

  FuncNode([int labelId = Globals.kInvalidId])
      : super(Label(labelId), type: NodeType.func);

  LabelNode? get exitNodeVal => exitNode;

  Label get exitLabel => exitNode!.label;

  SentinelNode? get endNode => end;

  FuncDetail get detail => funcDetail;

  FuncFrame get frame => funcFrame;

  FuncFrameAttributes get attributes =>
      FuncFrameAttributes(attributes: funcFrame.attributes);

  void addAttributes(int attrs) => funcFrame.addAttributes(attrs);

  int get argCount => funcDetail.argCount;

  List<FuncNodeArgPack>? get argPacks => _argPacks;

  bool get hasRet => funcDetail.hasRet();

  /// `arg_pack(arg_index)`.
  FuncNodeArgPack argPack(int argIndex) {
    if (_argPacks == null || argIndex >= _argPacks!.length) {
      throw RangeError.index(argIndex, _argPacks ?? [], "argPacks");
    }
    return _argPacks![argIndex];
  }

  /// `set_arg(arg_index, value_index, reg)`.
  void setArg(int argIndex, int valueIndex, BaseReg virtReg) {
    if (_argPacks == null) return;
    _argPacks![argIndex][valueIndex].init(virtReg.type, virtReg.id);
  }
}

/// Function return, used by [BaseCompiler].
class FuncRetNode extends InstNode {
  FuncRetNode(List<Operand> operands)
      : super(kInstIdAbstract, operands, type: NodeType.funcRet);
}

/// Function invocation, used by [BaseCompiler] (`InvokeNode`).
///
/// Operand 0 is the call target (an immediate address, a label, a register
/// or a memory operand); the arguments and return values are operand packs
/// (`OperandPack`) that the register allocator assigns to the locations
/// given by the [detail] of the signature.
class InvokeNode extends InstNode {
  final FuncDetail funcDetail = FuncDetail();

  /// Function return value(s) (`_rets`).
  final List<Operand> _rets =
      List<Operand>.filled(Globals.kMaxValuePack, const NoneOperand());

  /// Function arguments (`_args`), one operand pack per argument.
  List<List<Operand>> _args = const [];

  InvokeNode(int instId, List<Operand> operands, {int options = 0})
      : super(instId, operands, options: options, type: NodeType.invoke) {
    flags |= NodeFlags.isRemovable;
  }

  AsmJitError init(FuncSignature signature, Environment env) {
    final err = funcDetail.init(signature, env);
    if (err == AsmJitError.ok) {
      _args = List.generate(
          funcDetail.argCount,
          (_) =>
              List<Operand>.filled(Globals.kMaxValuePack, const NoneOperand()));
    }
    return err;
  }

  FuncDetail get detail => funcDetail;

  Operand get target => operands[0];

  bool get hasRet => funcDetail.hasRet();
  int get argCount => funcDetail.argCount;

  /// `ret(value_index)`.
  Operand ret([int valueIndex = 0]) => _rets[valueIndex];

  /// `arg(arg_index, value_index)`.
  Operand arg(int argIndex, [int valueIndex = 0]) =>
      _args[argIndex][valueIndex];

  /// `set_ret(value_index, reg)`.
  void setRet(int valueIndex, BaseReg reg) => _rets[valueIndex] = reg;

  /// `set_arg(arg_index, reg_or_imm)`: [op] is a register or an [Imm].
  void setArg(int argIndex, Operand op) => _args[argIndex][0] = op;

  /// `set_arg(arg_index, value_index, reg_or_imm)`.
  void setArgValue(int argIndex, int valueIndex, Operand op) =>
      _args[argIndex][valueIndex] = op;
}

/// Abstract Compiler Pass.
abstract class CompilerPass {
  final BaseCompiler compiler;
  CompilerPass(this.compiler);
  void run(NodeList nodes);
}

/// BaseCompiler implementation.
class BaseCompiler extends BaseBuilder {
  FuncNode? _func;
  Environment _env;

  /// Stores array of virtual registers.
  final List<VirtReg> _virtRegs = [];

  /// Stores jump annotations.
  final List<JumpAnnotation> _jumpAnnotations = [];

  /// Local and global constant pools.
  late final ConstPool? _constPools;

  /// CPU features of the target (`code()->cpu_features()`); the register
  /// allocator checks them before patching a register operand to memory.
  CpuFeatures cpuFeatures = CpuFeatures();

  BaseCompiler({Environment? env, LabelManager? labelManager})
      : _env = env ?? Environment.host(),
        super(labelManager: labelManager ?? LabelManager()) {
    _constPools = ConstPool(this.labelManager!);
  }

  /// Finalizes the compiler (runs passes).
  void finalize() {
    runPasses();
  }

  /// Serializes the builder's IR to an assembler.
  void serializeToAssembler(BaseEmitter assembler) {
    throw UnimplementedError(
        "serializeToAssembler not implemented in BaseCompiler");
  }

  /// `InstAPI::validate()` of the target architecture with
  /// `ValidationFlags::kEnableVirtRegs` (`is_compiler()`).
  @override
  AsmJitError validateInstruction(
          int instId, List<Operand> operands, int options, BaseReg? extraReg) =>
      InstAPI.validate(arch, instId, operands,
          options: options,
          extraReg: extraReg,
          validationFlags: ValidationFlags.kEnableVirtRegs);

  /// `Formatter::format_instruction()` of the target architecture.
  @override
  void formatInstruction(StringBuffer sb, int formatFlags, int instId,
          List<Operand> operands, int options, BaseReg? extraReg) =>
      Formatter.formatInstruction(sb, formatFlags, this, arch, instId, operands,
          options: options, extraReg: extraReg);

  Environment get environment => _env;
  Environment get env => _env;
  Arch get arch => _env.arch;

  FuncNode? get func => _func;

  /// Virtual registers (`virt_regs()`), indexed by `virt_id - kMinVirtId`.
  List<VirtReg> get virtRegs => _virtRegs;

  /// Whether [id] is the id of a virtual register of this compiler
  /// (`is_virt_id_valid()`).
  bool isVirtIdValid(int id) {
    final index = id - Globals.kMinVirtId;
    return index >= 0 && index < _virtRegs.length;
  }

  /// The virtual register with the operand id [id] (`virt_reg_by_id()`), or
  /// null if [id] is not a virtual register of this compiler.
  VirtReg? virtRegById(int id) {
    final index = id - Globals.kMinVirtId;
    return index >= 0 && index < _virtRegs.length ? _virtRegs[index] : null;
  }

  /// Sets function argument pack.
  void setArg(int argIndex, BaseReg reg) {
    if (_func == null) throw AsmJitError.invalidState; // Must be in function
    _func!.setArg(argIndex, 0, reg);
  }

  /// Get jump annotations.
  List<JumpAnnotation> get jumpAnnotations =>
      List.unmodifiable(_jumpAnnotations);

  /// Get constant pools.
  ConstPool? get constPools => _constPools;

  /// The local and global constant pools being filled (`_const_pools`).
  final List<ConstPoolNode?> _constPoolNodes = [null, null];

  /// Adds the constant [data] to the pool of [scope] (`_new_const()`) and
  /// returns the pool label and the offset of the constant in it; the
  /// architecture makes the memory operand `[label + offset]`.
  (Label, int) newConstData(ConstPoolScope scope, List<int> data) {
    final pool = _constPoolNodes[scope.index] ??= ConstPoolNode(newLabel());
    return (pool.label, pool.add(data));
  }

  /// `GlobalConstPoolPass`: flushes the global constant pool at the end of
  /// the code.
  void flushGlobalConstPool() {
    final pool = _constPoolNodes[ConstPoolScope.global.index];
    if (pool != null) {
      nodes.append(pool);
      registerLabelNode(pool);
      _constPoolNodes[ConstPoolScope.global.index] = null;
    }
  }

  /// `new_virt_reg()`: a virtual register of [typeId]; the register type is
  /// the one of [signature].
  VirtReg newVirtReg(TypeId typeId, OperandSignature signature,
      [String? name]) {
    final index = _virtRegs.length;
    final regType = RegType.values[
        (signature.value >> OperandSignature.kRegTypeShift) &
            OperandSignature.kRegTypeMask];

    final size = typeId.sizeInBytes;
    final alignmentLog2 = 31 - _clz32((size < 64 ? size : 64) | 1);

    final vReg = VirtReg(
        Globals.kMinVirtId + index, regType, size, 1 << alignmentLog2, typeId,
        name: name);
    _virtRegs.add(vReg);
    return vReg;
  }

  static int _clz32(int v) {
    var n = 0;
    for (var bit = 31; bit >= 0; bit--) {
      if ((v >> bit) & 1 != 0) break;
      n++;
    }
    return n;
  }

  /// `_new_stack()`: the virtual register of a new stack area of [size]
  /// bytes; the architecture creates the memory operand (a register home of
  /// the virtual register).
  VirtReg createStackVirtReg(int size, int alignment, [String? name]) {
    if (size == 0 || !support.isZeroOrPowerOf2(alignment)) {
      throw AsmJitException(AsmJitError.invalidArgument, 'newStack');
    }

    if (alignment == 0) alignment = 1;
    if (alignment > 64) alignment = 64;

    final vReg = newVirtReg(TypeId.void_, const OperandSignature(0), name);
    vReg.virtSize = size;
    vReg.alignment = alignment;
    vReg.regFlags |= VirtRegFlags.kIsStackArea;

    return vReg;
  }

  /// A register home memory operand of a new stack area (`_new_stack()`),
  /// created by the architecture compiler.
  BaseMem newStackRegHome(int size, int alignment, [String? name]) =>
      throw UnimplementedError('newStack is not implemented for $arch');

  /// The base id of the memory operand [mem] (`base_id()`).
  int memBaseId(BaseMem mem) => mem.base?.id ?? 0;

  /// `set_stack_size()`.
  AsmJitError setStackSize(int virtId, int newSize, int newAlignment) {
    if (!isVirtIdValid(virtId)) return AsmJitError.invalidVirtId;
    if (!support.isZeroOrPowerOf2(newAlignment)) {
      return AsmJitError.invalidArgument;
    }

    final virtReg = virtRegById(virtId)!;
    if (newSize != 0) virtReg.virtSize = newSize;
    if (newAlignment != 0) {
      virtReg.alignment = newAlignment < 64 ? newAlignment : 64;
    }

    // This is required if the RAPass is already running. There is a chance
    // that a stack-slot has been already allocated and in that case it has
    // to be updated as well, otherwise we would allocate wrong amount of
    // memory.
    final workReg = virtReg.workReg;
    if (workReg != null) {
      final slot = (workReg as dynamic).stackSlot;
      if (slot != null) {
        slot.size = virtReg.virtSize;
        slot.alignment = virtReg.alignment;
      }
    }
    return AsmJitError.ok;
  }

  /// `new_func_node()`: the function node with its exit label and end
  /// sentinel (the exit label is created first, as upstream).
  FuncNode newFunc(FuncSignature signature) {
    final exitNode = LabelNode(newLabel());
    final func = FuncNode(newLabel().id);
    func.exitNode = exitNode;
    func.end = SentinelNode(SentinelType.funcEnd);

    final err = func.funcDetail.init(signature, _env);
    if (err != AsmJitError.ok) {
      throw AsmJitException(err, "Failed to initialize function detail");
    }

    // If the Target guarantees greater stack alignment than required by the
    // calling convention then override it as we can prevent having to
    // perform dynamic stack alignment
    final environmentStackAlignment = _env.stackAlignment;
    if (func.funcDetail.callConv.naturalStackAlignment <
        environmentStackAlignment) {
      func.funcDetail.callConv
          .setNaturalStackAlignment(environmentStackAlignment);
    }

    // Initialize the function frame.
    final frameErr = func.frame.init(func.funcDetail);
    if (frameErr != AsmJitError.ok) {
      throw AsmJitException(frameErr, "Failed to initialize function frame");
    }

    // Allocate space for function arguments.
    func._argPacks = List.generate(func.argCount, (_) => FuncNodeArgPack());

    registerLabelNode(exitNode);
    registerLabelNode(func);
    return func;
  }

  FuncNode addFunc(FuncSignature signature) {
    final func = newFunc(signature);
    return addFuncNode(func);
  }

  /// `add_func()`: adds [func], its exit label and its end sentinel; the
  /// cursor is left after the function node.
  FuncNode addFuncNode(FuncNode func) {
    _func = func;
    addNode(func); // Function node.
    final prev = cursor; // {CURSOR}.
    addNode(func.exitNode!); // Function exit label.
    addNode(func.end!); // Function end sentinel.
    setCursor(prev);
    return func;
  }

  final List<CompilerPass> _passes = [];

  /// Adds a jump to [target] (a label, register or memory operand) whose
  /// possible targets are [annotation] (`emit_annotated_jump()`).
  JumpNode emitAnnotatedJump(int instId, Operand target,
      [JumpAnnotation? annotation]) {
    final node =
        JumpNode(instId, [target], options: instOptions, annotation: annotation)
          ..extraReg = extraReg;
    instOptions = 0;
    extraReg = null;
    addNode(node);
    return node;
  }

  void addPass(CompilerPass pass) {
    _passes.add(pass);
  }

  void runPasses() {
    for (final pass in _passes) {
      pass.run(nodes);
    }
    flushGlobalConstPool();
  }

  /// Ends the current function (`end_func()`); the cursor moves to its end
  /// sentinel.
  AsmJitError endFunc() {
    final func = _func;
    if (func == null) return AsmJitError.invalidState;

    // Add the local constant pool at the end of the function (if exists).
    final localPool = _constPoolNodes[ConstPoolScope.local.index];
    if (localPool != null) {
      setCursor(func.end!.prev);
      addNode(localPool);
      registerLabelNode(localPool);
      _constPoolNodes[ConstPoolScope.local.index] = null;
    }

    // Mark as finished.
    _func = null;
    setCursor(func.end);
    return AsmJitError.ok;
  }

  /// Create new FuncRetNode (`new_func_ret_node()`).
  FuncRetNode newFuncRetNode(Operand o0, Operand o1) {
    return FuncRetNode([
      if (!o0.isNone || !o1.isNone) o0,
      if (!o1.isNone) o1,
    ]);
  }

  /// Add FuncRetNode to instruction stream.
  FuncRetNode addFuncRetNode(Operand o0, Operand o1) {
    final node = newFuncRetNode(o0, o1);
    addNode(node);
    return node;
  }

  /// Add return instruction.
  AsmJitError addRet(Operand o0, Operand o1) {
    addFuncRetNode(o0, o1);
    return AsmJitError.ok;
  }

  /// Create new InvokeNode (`new_invoke_node()`).
  InvokeNode newInvokeNode(
      int instId, Operand target, FuncSignature signature) {
    final node = InvokeNode(instId, [target]);
    final err = node.init(signature, _env);
    if (err != AsmJitError.ok) {
      throw AsmJitException(err, "Failed to initialize invoke node");
    }
    return node;
  }

  /// Add InvokeNode to instruction stream.
  InvokeNode addInvokeNode(
      int instId, Operand target, FuncSignature signature) {
    final node = newInvokeNode(instId, target, signature);
    node.options |= instOptions;
    instOptions = 0;
    addNode(node);
    return node;
  }

  /// Create new jump annotation.
  JumpAnnotation newJumpAnnotation() {
    final annotation = JumpAnnotation(this, _jumpAnnotations.length);
    _jumpAnnotations.add(annotation);
    return annotation;
  }
}
