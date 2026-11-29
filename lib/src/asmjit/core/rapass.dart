// Port of asmjit/core/rapass_p.h and rapass.cpp: the register allocation
// pass used by `BaseCompiler` (`BaseRAPass`).
//
// The architecture specific parts (`on_init()`, `build_cfg_nodes()`,
// `rewrite()`, `emit_*()`) are implemented by `X86RAPass`
// (x86/x86_rapass.dart) and `A64RAPass` (arm/a64_rapass.dart).

import 'dart:typed_data';

import 'arch.dart';
import 'compiler.dart';
import 'emit_helper.dart';
import 'error.dart';
import 'func.dart';
import 'globals.dart';
import 'formatter.dart';
import 'labels.dart';
import 'logger.dart';
import 'raassignment.dart';
import 'racfgblock.dart';
import 'radefs.dart';
import 'rainst.dart';
import 'ralocal.dart';
import 'rareg.dart';
import 'rastack.dart';
import 'reg_type.dart';
import 'reg_utils.dart';
import 'type.dart';

export 'racfgblock.dart';
export 'radefs.dart';
export 'rainst.dart';
export 'rareg.dart';
export 'rastack.dart';

/// The index of the lowest set bit of [v] (not 0).
int _ctz(int v) {
  return (v & -v).bitLength - 1;
}

int _clz32(int v) => 32 - (v & 0xFFFFFFFF).bitLength;

/// `RAConsecutiveReg`.
class _RAConsecutiveReg {
  final RAWorkReg workReg;
  final RAWorkReg? parentReg;
  _RAConsecutiveReg(this.workReg, this.parentReg);
}

/// Thrown by the pass to report an error (`ASMJIT_PROPAGATE`), turned into
/// an [AsmJitException] by [BaseRAPass.run].
class _RAError implements Exception {
  final AsmJitError error;
  _RAError(this.error);
}

/// `BaseRAPass`: register allocation pass used by `BaseCompiler`.
abstract class BaseRAPass extends CompilerPass {
  /// `kCallArgWeight`.
  static const int kCallArgWeight = 80;

  BaseRAPass(super.compiler);

  /// Returns the associated `BaseCompiler` (`cc()`).
  BaseCompiler get cc => compiler;

  /// Function being processed.
  FuncNode? func;

  /// Stop node.
  BaseNode? stop;

  /// Start of the code that was injected.
  BaseNode? injectionStart;

  /// End of the code that was injected.
  BaseNode? injectionEnd;

  /// Blocks (first block is the entry, always exists).
  final List<RABlock> blocks = [];

  /// Function exit blocks (usually one, but can contain more).
  final List<RABlock> exits = [];

  /// Post order view (POV).
  final List<RABlock> pov = [];

  /// Number of instruction nodes.
  int instructionCount = 0;

  /// Number of created blocks (internal).
  int createdBlockCount = 0;

  /// Shared assignment blocks.
  final List<RASharedAssignment> sharedAssignments = [];

  /// Timestamp generator (incremental).
  int _lastTimestamp = 0;

  /// Architecture traits.
  late ArchTraits archTraits;

  /// Index to physical registers in `PhysToWorkMap`.
  final RARegIndex physRegIndex = RARegIndex();

  /// Count of physical registers in `PhysToWorkMap`.
  final RARegCount physRegCount = RARegCount();

  /// Total number of physical registers.
  int physRegTotal = 0;

  /// Indexes of a possible scratch registers that can be selected if
  /// necessary.
  final List<int> scratchRegIndexes = [kRegIdBad, kRegIdBad];

  /// Registers available for allocation.
  final RARegMask availableRegs = RARegMask();

  /// Registers clobbered by the function.
  final RARegMask clobberedRegs = RARegMask();

  /// Work registers (registers used by the function).
  final List<RAWorkReg> workRegs = [];

  /// Work registers per register group.
  final List<List<RAWorkReg>> _workRegsOfGroup =
      List.generate(kNumVirtGroups, (_) => <RAWorkReg>[]);

  /// Count of work registers that live across multiple basic blocks.
  int multiWorkRegCount = 0;

  /// Count of work registers, incremented before allocating _work_regs
  /// array.
  int totalWorkRegCount = 0;

  /// Register allocation strategy per register group.
  final List<RAStrategy> strategy =
      List.generate(kNumVirtGroups, (_) => RAStrategy());

  /// Global max live-count (from all blocks) per register group.
  final RALiveCount globalLiveMaxCount = RALiveCount();

  /// Global live spans per register group.
  final List<List<RAPhysLiveSpans>?> _globalLiveSpans =
      List<List<RAPhysLiveSpans>?>.filled(kNumVirtGroups, null);

  /// Temporary stack slot.
  BaseMem? temporaryMem;

  /// Stack pointer.
  late BaseReg sp;

  /// Frame pointer.
  late BaseReg fp;

  /// Stack manager.
  final RAStackAllocator stackAllocator = RAStackAllocator();

  /// Function arguments assignment.
  final FuncArgsAssignment argsAssignment = FuncArgsAssignment();

  /// Some StackArgs have to be assigned to StackSlots.
  int numStackArgsToStackSlots = 0;

  /// Maximum name-size computed from all WorkRegs
  /// (`_max_work_reg_name_size`).
  int maxWorkRegNameSize = 0;

  /// Logger, disabled if null (`_logger`).
  Logger? logger;

  /// Format options, copied from Logger, or zeroed if there is no logger
  /// (`_format_options`).
  FormatOptions formatOptions = FormatOptions();

  /// Diagnostic options, copied from the compiler, or zeroed if there is no
  /// logger (`_diagnostic_options`).
  int diagnosticOptions = 0;

  /// Returns [logger] if the given diagnostic [option] is set (`logger_if()`).
  Logger? loggerIf(int option) =>
      (diagnosticOptions & option) != 0 ? logger : null;

  /// Tests whether the given diagnostic [option] is enabled
  /// (`has_diagnostic_option()`).
  bool hasDiagnosticOption(int option) => (diagnosticOptions & option) != 0;

  /// The emit helper of the architecture (`_emit_helper_ptr`), emitting
  /// into the compiler at its cursor.
  BaseEmitHelper get emitHelper;

  // Accessors
  // ---------

  int get endPosition => instructionCount * 2;

  void makeUnavailable(RegGroup group, int regId) =>
      availableRegs[group] = availableRegs[group] & ~(1 << regId);

  void makeUnavailableMasks(List<int> regs) {
    for (var i = 0; i < kNumVirtGroups; i++) {
      availableRegs.masks[i] &= ~regs[i];
    }
  }

  // Run
  // ---

  @override
  void run(NodeList nodes) {
    final err = runPass();
    if (err != AsmJitError.ok) {
      throw AsmJitException(err, 'RAPass: ${err.name}');
    }
  }

  /// `run()`.
  AsmJitError runPass() {
    // Find the first function node by skipping all nodes that are not of
    // `NodeType::kFunc` type. If there is no function in the whole code, we
    // would just return early and not setup anything.
    BaseNode? node = cc.nodes.first;
    for (;;) {
      if (node == null) {
        // The code has no function.
        return AsmJitError.ok;
      }
      if (node.nodeType == NodeType.func) break;
      node = node.next;
    }

    var err = AsmJitError.ok;
    FuncNode? func = node as FuncNode;

    _prepareLogging(cc.logger);
    do {
      // Try to find a second function in the code in order to know whether
      // this function is last.
      node = func!.endNode;
      FuncNode? nextFunc;

      while (node != null) {
        if (node.nodeType == NodeType.func) {
          nextFunc = node as FuncNode;
          break;
        }
        node = node.next;
      }

      err = runOnFunction(func, nextFunc != null);
      if (err != AsmJitError.ok) break;

      func = nextFunc;
    } while (func != null);
    _cleanupLogging();

    return err;
  }

  /// `RAPass_prepare_logging()`.
  void _prepareLogging(Logger? logger) {
    final diag = cc.diagnosticOptions;

    this.logger = logger;

    if (logger != null) {
      formatOptions = logger.options;
      diagnosticOptions = diag;
    } else {
      formatOptions = FormatOptions();
      diagnosticOptions = diag &
          ~(DiagnosticOptions.kRADebugCFG |
              DiagnosticOptions.kRADebugUnreachable);
    }
  }

  /// `RAPass_cleanup_logging()`.
  void _cleanupLogging() {
    logger = null;
    formatOptions = FormatOptions();
    diagnosticOptions = DiagnosticOptions.kNone;
  }

  /// `run_on_function()`.
  AsmJitError runOnFunction(FuncNode func, bool last) {
    // Initialize all core structures to use `func`.
    final end = func.endNode!;

    this.func = func;
    stop = end.next;
    injectionStart = null;
    injectionEnd = end;

    _prepareForFunction(func.detail);

    // Initialize architecture-specific members.
    onInit();

    // Perform all allocation steps required.
    AsmJitError err;
    try {
      err = onPerformAllSteps();
    } on _RAError catch (e) {
      err = e.error;
    }

    // Must be called regardless of the allocation status.
    onDone();

    // Reset possible connections introduced by the register allocator.
    _resetVirtRegData();

    // Reset all core structures and everything that depends on the
    // function.
    _cleanupAfterFunction();

    this.func = null;
    stop = null;
    injectionStart = null;
    injectionEnd = null;

    // We alter the compiler cursor, because it doesn't make sense to
    // reference it after the compilation - some nodes may disappear and the
    // old cursor could be unreachable, so just set the cursor to the last
    // node for better safety.
    cc.setCursor(cc.nodes.last);
    return err;
  }

  void _resetVirtRegData() {
    for (final workReg in workRegs) {
      final virtReg = workReg.virtReg;

      // Update the information regarding the stack of the virtual register.
      if (workReg.hasStackSlot) {
        final slot = workReg.stackSlot!;
        virtReg.assignStackSlot(slot.offset);
      }

      // Reset work reg association so it cannot be used by accident
      // (RAWorkReg data will be destroyed).
      virtReg.workReg = null;
    }
  }

  void _prepareForFunction(FuncDetail funcDetail) {
    argsAssignment.reset(funcDetail);
    stackAllocator.reset();
  }

  void _cleanupAfterFunction() {
    blocks.clear();
    exits.clear();
    pov.clear();
    instructionCount = 0;
    createdBlockCount = 0;
    sharedAssignments.clear();
    _lastTimestamp = 0;
    physRegIndex.reset();
    physRegCount.reset();
    physRegTotal = 0;
    scratchRegIndexes[0] = kRegIdBad;
    scratchRegIndexes[1] = kRegIdBad;
    availableRegs.reset();
    clobberedRegs.reset();
    workRegs.clear();
    for (final regs in _workRegsOfGroup) {
      regs.clear();
    }
    multiWorkRegCount = 0;
    totalWorkRegCount = 0;
    for (final s in strategy) {
      s.reset();
    }
    _globalLiveSpans.fillRange(0, kNumVirtGroups, null);
    globalLiveMaxCount.reset();
    temporaryMem = null;
    stackAllocator.reset();
    argsAssignment.reset(null);
    numStackArgsToStackSlots = 0;
    maxWorkRegNameSize = 0;
  }

  /// `on_perform_all_steps()`.
  AsmJitError onPerformAllSteps() {
    _check(buildCfgNodes());
    _check(buildCfgViews());
    _check(removeUnreachableCode());

    _check(buildCfgDominators());
    _check(buildRegIds());
    _check(buildLiveness());
    _check(assignArgIndexToWorkRegs());

    if (hasDiagnosticOption(DiagnosticOptions.kRAAnnotate)) {
      _check(annotateCode());
    }

    _check(runGlobalAllocator());
    _check(runLocalAllocator());

    _check(updateStackFrame());
    _check(insertPrologEpilog());

    _check(rewrite());

    return AsmJitError.ok;
  }

  static void _check(AsmJitError err) {
    if (err != AsmJitError.ok) throw _RAError(err);
  }

  // Events
  // ------

  /// Called by [runOnFunction] before the register allocation to initialize
  /// architecture-specific data and constraints.
  void onInit() {}

  /// Called by [runOnFunction] after register allocation to clean
  /// everything up. Called even if the register allocation failed.
  void onDone() {}

  // CFG - Basic-Block Management
  // ----------------------------

  /// Returns the function's entry block.
  RABlock get entryBlock {
    assert(blocks.isNotEmpty);
    return blocks[0];
  }

  int get blockCount => blocks.length;
  int get reachableBlockCount => pov.length;

  bool get hasDanglingBlocks => createdBlockCount != blockCount;

  int nextTimestamp() => ++_lastTimestamp;

  /// `new_block()`.
  RABlock newBlock([BaseNode? initialNode]) {
    final block = RABlock(() => sharedAssignments);

    block.first = initialNode;
    block.last = initialNode;

    createdBlockCount++;
    return block;
  }

  /// `new_block_or_existing_at()`: returns the block and the node where the
  /// search stopped.
  (RABlock, BaseNode?) newBlockOrExistingAt(LabelNode labelNode) {
    if (labelNode.passData != null) {
      return (labelNode.passData as RABlock, null);
    }

    final func = this.func!;
    var node = labelNode.prev;
    RABlock? block;

    // Try to find some label, but terminate the loop on any code. We try
    // hard to coalesce code that contains two consecutive labels or a
    // combination of non-code nodes between 2 or more labels.
    var numPendingLabels = 0;

    while (node != null) {
      if (node.nodeType == NodeType.label) {
        // Function has a different NodeType, just make sure this was not
        // messed up as we must never associate BasicBlock with a `func`
        // itself.
        assert(!identical(node, func));

        block = node.passData as RABlock?;
        if (block != null) {
          // Exit node has always a block associated with it. If we went here
          // it means that `label_node` passed here is after the end of the
          // function and cannot be merged with the function exit block.
          if (identical(node, func.exitNode)) block = null;
          break;
        }

        numPendingLabels++;
      } else if (node.nodeType == NodeType.align) {
        // Align node is fine.
      } else {
        break;
      }

      node = node.prev;
    }

    final stoppedAt = node;

    block ??= newBlock();

    labelNode.passData = block;
    BaseNode n = labelNode;

    while (numPendingLabels != 0) {
      n = n.prev!;
      for (;;) {
        if (n.nodeType == NodeType.label) {
          n.passData = block;
          numPendingLabels--;
          break;
        }

        n = n.prev!;
      }
    }

    if (block.first == null) {
      block.first = n;
      block.last = labelNode;
    }

    return (block, stoppedAt);
  }

  /// `add_block()`.
  AsmJitError addBlock(RABlock block) {
    block.blockId = blockCount;
    blocks.add(block);
    return AsmJitError.ok;
  }

  /// `add_exit_block()`.
  AsmJitError addExitBlock(RABlock block) {
    block.addFlags(RABlockFlags.kIsFuncExit);
    exits.add(block);
    return AsmJitError.ok;
  }

  /// `new_ra_inst()`.
  RAInst newRAInst(int instRWFlags, int flags, int tiedRegCount,
          RARegMask clobberedRegs) =>
      RAInst(instRWFlags, flags, tiedRegCount, clobberedRegs);

  /// `assign_ra_inst()`.
  AsmJitError assignRAInst(BaseNode node, RABlock block, RAInstBuilder ib) {
    final blockId = block.blockId;
    final tiedRegCount = ib.tiedRegCount;
    final raInst = newRAInst(
        ib.instRWFlags, ib.aggregatedFlags, tiedRegCount, ib.clobbered);

    final index = RARegIndex();
    final flagsFilter = ~ib.forbiddenFlags;

    index.buildIndexes(ib.count);
    raInst.tiedIndex.copyFrom(index);
    raInst.tiedCount.copyFrom(ib.count);

    for (var i = 0; i < tiedRegCount; i++) {
      final tiedReg = ib[i];
      final workReg = tiedReg.workReg;

      final group = workReg.group;
      workReg.resetTiedReg();

      if (workReg.singleBasicBlockId != blockId) {
        if (workReg.singleBasicBlockId != kBadBlockId || !tiedReg.isWriteOnly) {
          workReg.addFlags(RAWorkRegFlags.kMultiBlockUse);
        }

        workReg.singleBasicBlockId = blockId;
        tiedReg.addFlags(RATiedFlags.kFirst);
      }

      if (tiedReg.hasUseId) {
        block.addFlags(RABlockFlags.kHasFixedRegs);
        raInst.usedRegs[group] = raInst.usedRegs[group] | (1 << tiedReg.useId);
      }

      if (tiedReg.hasOutId) {
        block.addFlags(RABlockFlags.kHasFixedRegs);
      }

      final dst = raInst.tiedRegs[index.get(group)];
      index.add(group);

      dst.copyFrom(tiedReg);
      dst.flags &= flagsFilter;

      if (!tiedReg.isDuplicate) {
        dst.useRegMask &= ~ib.used[group];
      }
    }

    node.passData = raInst;
    return AsmJitError.ok;
  }

  // CFG - Build CFG
  // ---------------

  /// Traverses the whole function and constructs the CFG (`RACFGBuilderT`).
  AsmJitError buildCfgNodes();

  /// `init_shared_assignments()`: called after the CFG is built.
  AsmJitError initSharedAssignments(List<int> sharedAssignmentsMap) {
    if (sharedAssignmentsMap.isEmpty) return AsmJitError.ok;

    var count = 0;
    for (final block in blocks) {
      if (block.hasSharedAssignmentId) {
        final sharedAssignmentId =
            sharedAssignmentsMap[block.sharedAssignmentId];
        block.sharedAssignmentId = sharedAssignmentId;
        if (sharedAssignmentId + 1 > count) count = sharedAssignmentId + 1;
      }
    }

    while (sharedAssignments.length < count) {
      sharedAssignments.add(RASharedAssignment());
    }

    // Aggregate all entry scratch GP regs from blocks of the same assignment
    // to the assignment itself. It will then be used instead of RABlock's
    // own scratch regs mask, as shared assignments have precedence.
    for (final block in blocks) {
      if (block.hasJumpTable) {
        final successors = block.successors;
        if (successors.isNotEmpty) {
          final firstSuccessor = successors[0];
          // NOTE: Shared assignments connect all possible successors so we
          // only need the first to propagate exit scratch GP registers.
          if (firstSuccessor.hasSharedAssignmentId) {
            final sa = sharedAssignments[firstSuccessor.sharedAssignmentId];
            sa.addEntryScratchGpRegs(block.exitScratchGpRegs);
          } else {
            // This is only allowed if there is a single successor - in that
            // case shared assignment is not necessary.
            assert(successors.length == 1);
          }
        }
      }
      if (block.hasSharedAssignmentId) {
        final sa = sharedAssignments[block.sharedAssignmentId];
        sa.addEntryScratchGpRegs(block.ownEntryScratchGpRegs);
      }
    }

    return AsmJitError.ok;
  }

  // CFG - Views Order
  // -----------------

  /// `build_cfg_views()`: constructs the post order view.
  AsmJitError buildCfgViews() {
    final logger = loggerIf(DiagnosticOptions.kRADebugCFG);
    logger?.log('[build_cfg_views]\n');

    final count = blockCount;
    if (count == 0) return AsmJitError.ok;

    final stackBlocks = <RABlock>[];
    final stackIndexes = <int>[];

    var curBlock = blocks[0];
    var curIndex = 0;

    // This loop uses reachable bit in a RABlock to mark visited blocks.
    curBlock.makeReachable();
    for (;;) {
      while (curIndex < curBlock.successors.length) {
        final child = curBlock.successors[curIndex++];
        if (!child.isReachable) {
          // Mark the block as reachable to prevent visiting the same block
          // again.
          child.makeReachable();

          // Add the cur_block block to the stack, we will get back to it
          // later.
          stackBlocks.add(curBlock);
          stackIndexes.add(curIndex);

          // Visit the first successor.
          curBlock = child;
          curIndex = 0;
        }
      }

      curBlock.povIndex = pov.length;
      pov.add(curBlock);

      if (stackBlocks.isEmpty) break;

      curBlock = stackBlocks.removeLast();
      curIndex = stackIndexes.removeLast();
    }

    if (logger != null) {
      final sb = StringBuffer();
      for (final block in blocks) {
        sb.clear();
        if (block.successors.isNotEmpty) {
          sb.write('  #${block.blockId} -> {');
          dumpBlockIds(sb, block.successors);
          sb.write('}\n');
        } else {
          sb.write('  #${block.blockId} -> {Exit}\n');
        }
        logger.log('$sb');
      }
    }

    return AsmJitError.ok;
  }

  // CFG - Dominators
  // ----------------

  static RABlock _intersectBlocks(RABlock b1, RABlock b2) {
    while (!identical(b1, b2)) {
      while (b2.povIndex > b1.povIndex) {
        b1 = b1.idom!;
      }
      while (b1.povIndex > b2.povIndex) {
        b2 = b2.idom!;
      }
    }
    return b1;
  }

  /// `build_cfg_dominators()`: based on "A Simple, Fast Dominance
  /// Algorithm".
  AsmJitError buildCfgDominators() {
    final logger = loggerIf(DiagnosticOptions.kRADebugCFG);
    logger?.log('[build_cfg_dominators]\n');

    if (blocks.isEmpty) return AsmJitError.ok;

    final entryBlock = this.entryBlock;
    entryBlock.idom = entryBlock;

    var changed = true;
    var iterCount = 0;

    while (changed) {
      changed = false;
      iterCount++;

      for (final block in pov.reversed) {
        if (identical(block, entryBlock)) continue;

        RABlock? idom;
        final predecessors = block.predecessors;

        for (final p in predecessors.reversed) {
          if (p.idom == null) continue;
          idom = idom == null ? p : _intersectBlocks(idom, p);
        }

        if (!identical(block.idom, idom)) {
          logger?.log('  idom of #${block.blockId} -> #${idom!.blockId}\n');
          block.idom = idom;
          changed = true;
        }
      }
    }

    logger?.log('  done ($iterCount iterations)\n');
    return AsmJitError.ok;
  }

  bool _strictlyDominates(RABlock a, RABlock b) {
    assert(!identical(a, b));

    // Nothing strictly dominates the entry block.
    final entryBlock = this.entryBlock;
    if (identical(a, entryBlock)) return false;

    var idom = b.idom!;
    while (!identical(idom, a) && !identical(idom, entryBlock)) {
      idom = idom.idom!;
    }

    return !identical(idom, entryBlock);
  }

  RABlock _nearestCommonDominator(RABlock a, RABlock b) {
    if (identical(a, b)) return a;

    // If `a` strictly dominates `b` then `a` is the nearest common
    // dominator.
    if (_strictlyDominates(a, b)) return a;

    // If `b` strictly dominates `a` then `b` is the nearest common
    // dominator.
    if (_strictlyDominates(b, a)) return b;

    final entryBlock = this.entryBlock;
    final timestamp = nextTimestamp();

    // Mark all A's dominators.
    var block = a.idom!;
    while (!identical(block, entryBlock)) {
      block.timestamp = timestamp;
      block = block.idom!;
    }

    // Check all B's dominators against marked dominators of A.
    block = b.idom!;
    while (!identical(block, entryBlock)) {
      if (block.hasTimestamp(timestamp)) return block;
      block = block.idom!;
    }

    return entryBlock;
  }

  /// Tests whether the basic block [a] dominates [b] (non-strict).
  bool dominates(RABlock a, RABlock b) =>
      identical(a, b) ? true : _strictlyDominates(a, b);

  /// Tests whether the basic block [a] dominates [b] (strict).
  bool strictlyDominates(RABlock a, RABlock b) =>
      identical(a, b) ? false : _strictlyDominates(a, b);

  RABlock nearestCommonDominator(RABlock a, RABlock b) =>
      _nearestCommonDominator(a, b);

  // CFG - Utilities
  // ---------------

  /// `remove_unreachable_code()`.
  AsmJitError removeUnreachableCode() {
    final numAllBlocks = blockCount;
    final numReachableBlocks = reachableBlockCount;

    // All reachable -> nothing to do.
    if (numAllBlocks == numReachableBlocks) return AsmJitError.ok;

    final logger = loggerIf(DiagnosticOptions.kRADebugUnreachable);
    logger?.log('[remove_unreachable_code - detected '
        '${numAllBlocks - numReachableBlocks} of $numAllBlocks unreachable '
        'blocks]\n');

    for (final block in blocks) {
      if (block.isReachable) continue;

      logger
          ?.log('  removing code from unreachable block {${block.blockId}}\n');
      final first = block.first!;
      final last = block.last!;

      final beforeFirst = first.prev!;
      final afterLast = last.next;

      BaseNode? node = first;
      while (!identical(node, afterLast)) {
        final next = node!.next;
        if (node.isCode || node.isRemovable) {
          if (logger != null) {
            final sb = StringBuffer();
            Formatter.formatNode(sb, formatOptions, cc, node);
            logger.log('    $sb\n');
          }
          cc.removeNode(node);
        }
        node = next;
      }

      if (identical(beforeFirst.next, afterLast)) {
        block.first = null;
        block.last = null;
      } else {
        block.first = beforeFirst.next;
        block.last = afterLast?.prev;
      }
    }

    return AsmJitError.ok;
  }

  /// `find_successor_starting_at()`.
  BaseNode? findSuccessorStartingAt(BaseNode? node) {
    while (node != null && (node.isInformative || node.hasNoEffect)) {
      node = node.next;
    }
    return node;
  }

  /// `is_next_to()`: returns `true` of the [node] can flow to [target]
  /// without reaching code nor data.
  bool isNextTo(BaseNode node, BaseNode target) {
    BaseNode? n = node;
    for (;;) {
      n = n!.next;
      if (identical(n, target)) return true;
      if (n == null) return false;
      if (n.isCode || n.isData) return false;
    }
  }

  // Virtual Register Management
  // ---------------------------

  /// Returns a native size of the general-purpose register of the target
  /// architecture.
  int get registerSize => sp.size;

  RAWorkReg workRegById(RAWorkId workId) => workRegs[workId];

  List<RAWorkReg> workRegsOf(RegGroup group) => _workRegsOfGroup[group.index];

  int get workRegCount => totalWorkRegCount;

  int workRegCountOf(RegGroup group) => _workRegsOfGroup[group.index].length;

  void buildPhysIndex() {
    physRegIndex.buildIndexes(physRegCount);
    physRegTotal = physRegIndex.getMaxVirt() +
        physRegCount.get(RegGroup.values[kMaxVirtGroup]);
  }

  int physRegIndexOf(RegGroup group) => physRegIndex.get(group);

  RAWorkReg _asWorkRegNew(VirtReg virtReg) {
    // Checked by `as_work_reg()` - must be true.
    assert(virtReg.workReg == null);

    final regType = virtReg.regType;
    // `RegUtils::signature_of(reg_type).reg_group()`: a stack area has no
    // register type (`kNone`), whose signature is in the GP group.
    final group =
        regType == RegType.none ? RegGroup.gp : RegUtils.groupOf(regType);
    assert(group.index <= kMaxVirtGroup);

    final workRegsByGroup = workRegsOf(group);
    final workReg = RAWorkReg(virtReg, regType, group, kBadWorkId);

    virtReg.workReg = workReg;
    if (!virtReg.isStackArea) {
      workReg.regByteMask = _lsbMask64(virtReg.virtSize);
    }
    workRegsByGroup.add(workReg);

    final nameSize = virtReg.name?.length ?? 0;
    if (nameSize > maxWorkRegNameSize) maxWorkRegNameSize = nameSize;

    totalWorkRegCount++;
    return workReg;
  }

  static int _lsbMask64(int n) => n >= 64 ? -1 : (1 << n) - 1;

  /// `as_work_reg()`: creates `RAWorkReg` data for the given [virtReg]
  /// (does nothing if it already has one).
  RAWorkReg asWorkReg(VirtReg virtReg) =>
      virtReg.workReg as RAWorkReg? ?? _asWorkRegNew(virtReg);

  /// `virt_index_as_work_reg()`.
  RAWorkReg virtIndexAsWorkReg(int virtIndex) {
    final virtRegs = cc.virtRegs;
    if (virtIndex < 0 || virtIndex >= virtRegs.length) {
      throw _RAError(AsmJitError.invalidVirtId);
    }
    return asWorkReg(virtRegs[virtIndex]);
  }

  /// `_create_stack_slot()`.
  RAStackSlot _createStackSlot(RAWorkReg workReg) {
    final virtReg = workReg.virtReg;
    final slot = stackAllocator.newSlot(
        sp.id, virtReg.virtSize, virtReg.alignment, RAStackSlot.kFlagRegHome);

    workReg.stackSlot = slot;
    workReg.markStackUsed();
    return slot;
  }

  /// `get_or_create_stack_slot()`.
  RAStackSlot getOrCreateStackSlot(RAWorkReg workReg) =>
      workReg.stackSlot ?? _createStackSlot(workReg);

  /// `work_reg_as_mem()`: a "register home" memory operand of [workReg]
  /// (rewritten to its stack slot by [rewrite]).
  BaseMem workRegAsMem(RAWorkReg workReg, {int size = 0}) {
    getOrCreateStackSlot(workReg);
    return makeRegHomeMem(workReg.virtId, size);
  }

  /// A memory operand based on the virtual register [virtId] flagged as a
  /// register home (`OperandSignature::kMemRegHomeFlag`) of [size] bytes.
  BaseMem makeRegHomeMem(int virtId, int size);

  /// `new_work_to_phys_map()`.
  WorkToPhysMap newWorkToPhysMap() {
    final count = workRegCount;
    final map = WorkToPhysMap(count);
    map.reset(count);
    return map;
  }

  /// `new_phys_to_work_map()`.
  PhysToWorkMap newPhysToWorkMap() {
    final count = physRegTotal;
    final map = PhysToWorkMap(count);
    map.reset(count);
    return map;
  }

  PhysToWorkMap clonePhysToWorkMap(PhysToWorkMap map) =>
      PhysToWorkMap.clone(map);

  // Registers - Liveness Analysis and Statistics
  // --------------------------------------------

  /// `build_reg_ids()`.
  AsmJitError buildRegIds() {
    final count = totalWorkRegCount;
    final regs = List<RAWorkReg?>.filled(count, null);

    var multiId = 0;
    var singleId = count;

    for (var rg = 0; rg < kNumVirtGroups; rg++) {
      for (final workReg in _workRegsOfGroup[rg]) {
        if (workReg.isWithinSingleBasicBlock) {
          workReg.workId = --singleId;
          regs[singleId] = workReg;
        } else {
          workReg.workId = multiId;
          workReg.singleBasicBlockId = kBadBlockId;
          regs[multiId++] = workReg;
        }
      }
    }

    assert(singleId == multiId);
    multiWorkRegCount = multiId;

    workRegs
      ..clear()
      ..addAll(regs.cast<RAWorkReg>());
    return AsmJitError.ok;
  }

  /// `BaseRAPass_calculate_initial_in_out()`.
  static void _calculateInitialInOut(
      RABlock block, int liveWordCount, List<RABlock> queue, int povIndex) {
    // Calculate LIVE-OUT based on LIVE-IN of all successors and then
    // recalculate LIVE-IN based on LIVE-OUT and KILL bits.
    final successors = block.successors;
    if (successors.isNotEmpty) {
      final liveIn = block.liveIn;
      final liveOut = block.liveOut;
      final kill = block.kill;

      for (final successor in successors.reversed) {
        if (successor.povIndex > povIndex && !successor.isEnqueued) {
          successor.addFlags(RABlockFlags.kIsEnqueued);
          queue.add(successor);
          continue;
        }

        final successorLiveIn = successor.liveIn;
        for (var bw = 0; bw < liveWordCount; bw++) {
          final sc = successorLiveIn[bw];
          final inBits = liveIn[bw] | sc;
          final outBits = liveOut[bw] | sc;

          liveIn[bw] = inBits & ~kill[bw];
          liveOut[bw] = outBits;
        }
      }
    }
  }

  /// `BaseRAPass_recalculateInOut()`.
  static int _recalculateInOut(
      RABlock block, int liveWordCount, RABlock successor) {
    final liveIn = block.liveIn;
    final liveOut = block.liveOut;
    final kill = block.kill;
    final successorLiveIn = successor.liveIn;

    var changed = 0;

    for (var i = 0; i < liveWordCount; i++) {
      final succIn = successorLiveIn[i];
      final inBits = liveIn[i];
      final outBits = liveOut[i];
      final killBits = kill[i];

      final newIn = (inBits | succIn) & ~killBits;
      final newOut = outBits | succIn;

      liveIn[i] = newIn;
      liveOut[i] = newOut;

      changed |= inBits ^ newIn;
    }

    return changed;
  }

  /// `BaseRAPass_calculateInOutKill()`.
  AsmJitError _calculateInOutKill(Uint32List nUsesPerWorkReg,
      Uint32List nOutsPerWorkReg, Uint32List nInstsPerBlock) {
    final multiWorkRegCountAsBitWords = RABits.sizeInWords(multiWorkRegCount);

    const kLiveFlag = RAWorkRegFlags.kSingleBlockLiveFlag;
    const kVisitedFlag = RAWorkRegFlags.kSingleBlockVisitedFlag;

    // Calculate GEN and KILL and then initial LIVE-IN and LIVE-OUT bits.
    //
    // GEN is mapped to LIVE-IN, because it's not needed after LIVE-IN is
    // calculated, which is essentially `LIVE-IN = GEN & ~KILL` - so once we
    // know GEN and KILL for each block, calculating LIVE-IN is trivial.
    for (final block in pov) {
      block.allocLiveBits(multiWorkRegCount);

      BaseNode node = block.last!;
      final stop = block.first!;

      final liveIn = block.liveIn; // LIVE-IN which maps to GEN as well.
      final kill = block.kill; // KILL only.

      var instCount = 0;
      for (;;) {
        if (node.isInst) {
          final raInst = node.passData as RAInst;
          final tiedRegs = raInst.tiedRegs;
          final count = raInst.tiedTotal;

          for (var j = 0; j < count; j++) {
            final tiedReg = tiedRegs[j];
            final workReg = tiedReg.workReg;
            final workId = workReg.workId;

            // Update `n_uses` and `n_outs`.
            nUsesPerWorkReg[workId] += 1;
            if (tiedReg.isWrite) nOutsPerWorkReg[workId] += 1;

            final isKill = tiedReg.isWriteOnly;
            var tiedFlags = tiedReg.flags;

            // Mark as:
            //   KILL - if this VirtReg is killed afterwards.
            //   LAST - if this VirtReg is last in this basic block.
            if (workReg.isWithinSingleBasicBlock) {
              final wasKill = !workReg.hasFlag(kLiveFlag);
              final wasLast = !workReg.hasFlag(kVisitedFlag);

              if (wasKill) tiedFlags |= RATiedFlags.kKill;
              if (wasLast) tiedFlags |= RATiedFlags.kLast;

              workReg.addFlags(kVisitedFlag);
              if (isKill != wasKill) workReg.xorFlags(kLiveFlag);
            } else {
              final wasKill = RABits.bitAt(kill, workId);
              final wasLast = !RABits.bitAt(liveIn, workId);

              if (wasKill) tiedFlags |= RATiedFlags.kKill;
              if (wasLast) tiedFlags |= RATiedFlags.kLast;

              // KILL if the register is write only, otherwise GEN.
              if (!isKill) RABits.setBit(liveIn, workId, true);
              RABits.xorBit(kill, workId, isKill != wasKill);
            }

            tiedReg.flags = tiedFlags;

            if (tiedReg.isLeadConsecutive) workReg.markLeadConsecutive();

            if (tiedReg.hasConsecutiveParent) {
              final consecutiveParentReg = tiedReg.consecutiveParent!;
              consecutiveParentReg.addImmediateConsecutive(workId);
            }
          }

          instCount++;
        }

        if (identical(node, stop)) break;

        node = node.prev!;
      }

      nInstsPerBlock[block.blockId] = instCount;

      // Calculate initial LIVE-IN from GEN - LIVE-IN = GEN & ~KILL.
      for (var i = 0; i < liveIn.length; i++) {
        liveIn[i] &= ~kill[i];
      }
    }

    // Calculate initial values of LIVE-OUT and update LIVE-IN accordingly to
    // LIVE-OUT.
    //
    // This step requires a queue, however, we only add a node's successors
    // to the queue, which post-order-index is greater than the
    // post-order-index of the block being processed. This makes the next
    // pass much faster to converge.
    var numVisits = 0;
    if (multiWorkRegCountAsBitWords > 0) {
      final queue = <RABlock>[];

      for (var povIndex = 0; povIndex < pov.length; povIndex++) {
        final block = pov[povIndex];
        _calculateInitialInOut(
            block, multiWorkRegCountAsBitWords, queue, povIndex);
      }

      // Iteratively keep recalculating LIVE-IN and LIVE-OUT once there are
      // no more changes to the bits. This is needed as there may be cycles
      // in the CFG, which have to be propagated. This algorithm essentially
      // uses a work queue where nodes that change are pushed to propagate
      // the changes to all predecessor nodes.
      while (queue.isNotEmpty) {
        numVisits++;

        final block = queue.removeLast();
        block.clearFlags(RABlockFlags.kIsEnqueued);

        for (final predecessor in block.predecessors) {
          final changed = _recalculateInOut(
              predecessor, multiWorkRegCountAsBitWords, block);
          if (changed != 0 && !predecessor.isEnqueued) {
            predecessor.addFlags(RABlockFlags.kIsEnqueued);
            queue.add(predecessor);
          }
        }
      }
    }

    _numVisits = numVisits;
    return AsmJitError.ok;
  }

  /// `num_visits_out` of `BaseRAPass_calculateInOutKill()`.
  int _numVisits = 0;

  /// `build_liveness()`.
  AsmJitError buildLiveness() {
    final logger = loggerIf(DiagnosticOptions.kRADebugLiveness);
    logger?.log('[build_liveness]\n');

    final numAllBlocks = blockCount;
    final numWorkRegs = workRegCount;
    final multiWorkRegCount = this.multiWorkRegCount;

    if (numWorkRegs == 0) {
      logger?.log('  done (no virtual registers)\n');
      return AsmJitError.ok;
    }

    // Number of USEs, OUTs of each RAWorkReg and instructions of each
    // RABlock.
    final nUsesPerWorkReg = Uint32List(numWorkRegs);
    final nOutsPerWorkReg = Uint32List(numWorkRegs);
    final nInstsPerBlock = Uint32List(numAllBlocks);

    // Calculate GEN/KILL and then IN/OUT of Each Block
    // ------------------------------------------------
    var err =
        _calculateInOutKill(nUsesPerWorkReg, nOutsPerWorkReg, nInstsPerBlock);
    if (err != AsmJitError.ok) return err;

    if (logger != null) {
      logger.log('  LiveIn/Out Done ($_numVisits visits)\n');
      final sb = StringBuffer();
      for (var i = 0; i < numAllBlocks; i++) {
        final block = blocks[i];
        sb
          ..clear()
          ..write('  {#${block.blockId}}\n');
        dumpBlockLiveness(sb, block);
        logger.log('$sb');
      }
    }

    // Assign block and instruction positions, build LiveCount and LiveSpans
    // ---------------------------------------------------------------------

    // This is a starting position, reserving [0, 1] for function arguments.
    var position = 2;

    for (var i = 0; i < numAllBlocks; i++) {
      final block = blocks[i];
      if (!block.isReachable) continue;

      BaseNode node = block.first!;
      final stop = block.last!;
      final liveOut = block.liveOut;

      final endPosition = position + nInstsPerBlock[i] * 2;
      block.firstPosition = position;
      block.endPosition = endPosition;

      final curLiveCount = RALiveCount();
      final maxLiveCount = RALiveCount();

      // Process LIVE-IN.
      final liveIn = block.liveIn;
      for (var w = 0; w < liveIn.length; w++) {
        for (var word = liveIn[w]; word != 0; word &= word - 1) {
          final workReg = workRegs[(w << 5) + _ctz(word)];
          curLiveCount[workReg.group]++;
          workReg.liveSpans.openAt(position, endPosition);
        }
      }

      for (;;) {
        if (node.isInst) {
          final inst = node as InstNode;
          final raInst = inst.passData as RAInst;

          final tiedRegs = raInst.tiedRegs;
          final count = raInst.tiedTotal;

          inst.position = position;
          raInst.liveCount.init(curLiveCount);

          for (var j = 0; j < count; j++) {
            final tiedReg = tiedRegs[j];
            final workReg = tiedReg.workReg;
            final workId = workReg.workId;

            // Create refs and writes.
            workReg.refs.add(node);
            if (tiedReg.isWrite) workReg.writes.add(node);

            // We couldn't calculate this in previous steps, but since we know
            // all LIVE-OUT at this point it becomes trivial. If this is the
            // last instruction that uses this `work_reg` and it's not
            // LIVE-OUT then it is a KILL here.
            if (tiedReg.isLast &&
                (workId >= multiWorkRegCount ||
                    !RABits.bitAt(liveOut, workId))) {
              tiedReg.addFlags(RATiedFlags.kKill);
            }

            final liveSpans = workReg.liveSpans;
            final notRead = tiedReg.isRead ? 0 : 1;
            final wasOpen = liveSpans.openAt(position + notRead, endPosition);

            final group = workReg.group;
            if (!wasOpen) {
              curLiveCount[group]++;
              raInst.liveCount[group]++;
            }

            if (tiedReg.isKill) {
              liveSpans.closeAt(position + notRead + 1);
              curLiveCount[group]--;
            }

            // Update `RAWorkReg::use_id_mask` and `RAWorkReg::hint_reg_id`.
            if (tiedReg.hasUseId) {
              final useId = tiedReg.useId;
              workReg.addUseIdMask(1 << useId);
              if (!workReg.hasHintRegId &&
                  (raInst.clobberedRegs[group] >> useId) & 1 == 0) {
                workReg.setHintRegId(useId);
              }
            }

            if (tiedReg.useRegMask != 0) {
              workReg.restrictPreferredMask(tiedReg.useRegMask);
              if (workReg.isLeadConsecutive) {
                workReg.restrictConsecutiveMask(tiedReg.useRegMask);
              }
            }

            if (tiedReg.outRegMask != 0) {
              workReg.restrictPreferredMask(tiedReg.outRegMask);
              if (workReg.isLeadConsecutive) {
                workReg.restrictConsecutiveMask(tiedReg.outRegMask);
              }
            }

            // Update `RAWorkReg::clobber_survival_mask`.
            if (raInst.clobberedRegs[group] != 0 && !tiedReg.isOutOrKill) {
              workReg.addClobberSurvivalMask(raInst.clobberedRegs[group]);
            }
          }

          if (node is InvokeNode) {
            func!.frame
                .updateCallStackAlignment(node.detail.naturalStackAlignment());
          }

          position += 2;
          maxLiveCount.max(raInst.liveCount);
        }

        if (identical(node, stop)) break;

        node = node.next!;
      }

      block.maxLiveCount.init(maxLiveCount);
      globalLiveMaxCount.max(maxLiveCount);
      assert(position == block.endPosition);
    }

    // Calculate WorkReg statistics
    // ----------------------------
    for (var i = 0; i < numWorkRegs; i++) {
      final workReg = workRegs[i];

      final spans = workReg.liveSpans;
      final width = spans.width;
      final freq = width != 0 ? f32(workReg.refs.length / width) : 0.0;

      final stats = workReg.liveStats;
      stats.width = width;
      stats.freq = freq;
      stats.priority =
          f32(freq + f32(workReg.virtReg.weight.toDouble() * f32(0.01)));
    }

    if (logger != null) {
      final sb = StringBuffer();
      dumpLiveSpans(sb);
      logger.log('$sb');
    }

    err = AsmJitError.ok;
    return err;
  }

  /// `assign_arg_index_to_work_regs()`.
  AsmJitError assignArgIndexToWorkRegs() {
    final liveIn = entryBlock.liveIn;
    final argCount = func!.argCount;
    final multiWorkRegCount = this.multiWorkRegCount;

    for (var argIndex = 0; argIndex < argCount; argIndex++) {
      for (var valueIndex = 0;
          valueIndex < Globals.kMaxValuePack;
          valueIndex++) {
        // Unassigned argument.
        final regArg = func!.argPack(argIndex)[valueIndex];
        if (!regArg.isReg || !cc.isVirtIdValid(regArg.id)) continue;

        final virtReg = cc.virtRegById(regArg.id);
        if (virtReg == null) continue;

        // Unreferenced argument.
        final workReg = virtReg.workReg as RAWorkReg?;
        if (workReg == null) continue;

        // Overwritten argument.
        final workId = workReg.workId;
        if (workId >= multiWorkRegCount || !RABits.bitAt(liveIn, workId)) {
          continue;
        }

        workReg.setArgIndex(argIndex, valueIndex);
        final arg = func!.detail.arg(argIndex, valueIndex);

        if (arg.isReg && RegUtils.groupOf(arg.fullRegType) == workReg.group) {
          workReg.setHintRegId(arg.regId);
        }
      }
    }

    return AsmJitError.ok;
  }

  // Allocation - Global
  // -------------------

  /// `run_global_allocator()`.
  AsmJitError runGlobalAllocator() {
    var err = initGlobalLiveSpans();
    if (err != AsmJitError.ok) return err;

    for (final group in raVirtGroups) {
      err = binPack(group);
      if (err != AsmJitError.ok) return err;
    }

    return AsmJitError.ok;
  }

  /// `init_global_live_spans()`.
  AsmJitError initGlobalLiveSpans() {
    for (final group in raVirtGroups) {
      final physCount = physRegCount.get(group);
      List<RAPhysLiveSpans>? liveSpans;

      if (physCount != 0) {
        liveSpans = List.generate(physCount, (_) => RAPhysLiveSpans());
      }

      _globalLiveSpans[group.index] = liveSpans;
    }

    return AsmJitError.ok;
  }

  /// `bin_pack()`.
  AsmJitError binPack(RegGroup group) {
    if (workRegCountOf(group) == 0) return AsmJitError.ok;

    final logger = loggerIf(DiagnosticOptions.kRADebugAssignment);
    if (logger != null) {
      final available = this.availableRegs[group];
      logger.log('[bin_pack] Available=${_popcnt(available)} '
          '(0x${available.toRadixString(16).toUpperCase().padLeft(8, '0')}) '
          'Count=${workRegCountOf(group)} RegGroup=${group.value}\n');
    }

    final physCount = physRegCount.get(group);

    final consecutiveRegs = <_RAConsecutiveReg>[];
    final tmpSpans = RAPhysLiveSpans();

    final workRegs = [...workRegsOf(group)];
    supportSort<RAWorkReg>(
        workRegs, (a, b) => f32(b.liveStats.priority - a.liveStats.priority));

    var numWorkRegs = workRegs.length;
    final availableRegs = this.availableRegs[group];
    final preservedRegs = func!.frame.preservedRegs(group);
    final globalLiveSpans = _globalLiveSpans[group.index]!;

    // First try to pack everything that provides register-id hint as these
    // are most likely function arguments and fixed (pre-colored) virtual
    // registers.
    if (workRegs.isNotEmpty) {
      var dstIndex = 0;

      for (var index = 0; index < numWorkRegs; index++) {
        final workReg = workRegs[index];

        if (workReg.isLeadConsecutive) {
          consecutiveRegs.add(_RAConsecutiveReg(workReg, null));
          workReg.markProcessedConsecutive();
        }

        if (workReg.hasHintRegId) {
          final physId = workReg.hintRegId;
          if ((availableRegs >> physId) & 1 != 0) {
            final live = globalLiveSpans[physId];
            final ok = tmpSpans.nonOverlappingUnionOf(live, workReg.liveSpans);

            if (ok) {
              live.swap(tmpSpans);
              workReg.setHomeRegId(physId);
              workReg.markAllocated();
              continue;
            }
          }
        }

        workRegs[dstIndex++] = workReg;
      }

      workRegs.length = dstIndex;
      numWorkRegs = dstIndex;
    }

    // Allocate consecutive registers - both leads and all consecutives. This
    // is important and prioritized over the rest, because once a lead is
    // allocated we really need to allocate its consecutives, otherwise we may
    // bin pack other registers into their places, which would result in
    // wrong hints to the local allocator, and then into many moves or
    // spills.
    if (consecutiveRegs.isNotEmpty) {
      // This loop appends all other consecutive registers into
      // `consecutive_regs` array. Leads are at the beginning, non-leads
      // follow.
      for (var i = 0;;) {
        final stop = consecutiveRegs.length;
        if (i == stop) break;

        while (i < stop) {
          final workReg = consecutiveRegs[i].workReg;
          if (workReg.hasImmediateConsecutives) {
            for (final consecutiveWorkId
                in workReg.immediateConsecutives.setBits) {
              final consecutiveReg = workRegById(consecutiveWorkId);
              if (!consecutiveReg.isProcessedConsecutive) {
                consecutiveRegs.add(_RAConsecutiveReg(consecutiveReg, workReg));
                consecutiveReg.markProcessedConsecutive();
              }
            }
          }
          i++;
        }
      }

      for (final consecutiveReg in consecutiveRegs) {
        final workReg = consecutiveReg.workReg;
        if (workReg.isAllocated) continue;

        final parentReg = consecutiveReg.parentReg;
        var physRegs = 0;

        if (parentReg == null) {
          physRegs = availableRegs & workReg.preferredMask;
          if (physRegs == 0) {
            physRegs = availableRegs & workReg.consecutiveMask;

            // NOTE: This should never be true as it would mean we would
            // never allocate this virtual register (not here, and not later
            // when local register allocator processes RATiedReg sets).
            if (physRegs == 0) return AsmJitError.consecutiveRegsAllocation;
          }
        } else if (parentReg.hasHomeRegId) {
          final consecutiveId = parentReg.homeRegId + 1;

          // NOTE: We don't support wrapping. If this goes beyond all allocable
          // registers there is something wrong.
          if (consecutiveId > 31 || (availableRegs >> consecutiveId) & 1 == 0) {
            return AsmJitError.consecutiveRegsAllocation;
          }

          workReg.setHintRegId(consecutiveId);
          physRegs = 1 << consecutiveId;
        }

        while (physRegs != 0) {
          final physId = 31 - _clz32(physRegs);

          final live = globalLiveSpans[physId];
          final ok = tmpSpans.nonOverlappingUnionOf(live, workReg.liveSpans);

          if (ok) {
            workReg.setHomeRegId(physId);
            workReg.markAllocated();
            live.swap(tmpSpans);
            break;
          }

          physRegs ^= 1 << physId;
        }
      }
    }

    // Try to pack the rest.
    if (workRegs.isNotEmpty) {
      var dstIndex = 0;

      for (var index = 0; index < numWorkRegs; index++) {
        final workReg = workRegs[index];

        if (workReg.isAllocated) continue;

        var remainingPhysRegs = availableRegs;
        if (remainingPhysRegs & workReg.preferredMask != 0) {
          remainingPhysRegs &= workReg.preferredMask;
        }

        var physRegs = remainingPhysRegs & ~preservedRegs;
        remainingPhysRegs &= preservedRegs;

        for (;;) {
          if (physRegs == 0) {
            if (remainingPhysRegs == 0) break;
            physRegs = remainingPhysRegs;
            remainingPhysRegs = 0;
          }

          var physId = _ctz(physRegs);

          if (workReg.clobberSurvivalMask != 0) {
            var preferredMask =
                (physRegs | remainingPhysRegs) & workReg.clobberSurvivalMask;
            if (preferredMask != 0) {
              if (preferredMask & ~remainingPhysRegs != 0) {
                preferredMask &= ~remainingPhysRegs;
              }
              physId = _ctz(preferredMask);
            }
          }

          final live = globalLiveSpans[physId];
          final ok = tmpSpans.nonOverlappingUnionOf(live, workReg.liveSpans);

          if (ok) {
            workReg.setHomeRegId(physId);
            workReg.markAllocated();
            live.swap(tmpSpans);
            break;
          }

          physRegs &= ~(1 << physId);
          remainingPhysRegs &= ~(1 << physId);
        }

        // Keep it in `work_regs` if it was not allocated.
        if (physRegs == 0) workRegs[dstIndex++] = workReg;
      }

      workRegs.length = dstIndex;
      numWorkRegs = dstIndex;
    }

    if (logger != null) {
      for (var physId = 0; physId < physCount; physId++) {
        final live = globalLiveSpans[physId];
        if (live.isEmpty) continue;

        final sb = StringBuffer();
        _dumpSpans(sb, physId, live);
        logger.log('$sb');
      }
    }

    if (workRegs.isEmpty) {
      logger?.log('  completed.\n');
    } else {
      strategy[group.index].setType(RAStrategyType.kComplex);
      for (final workReg in workRegs) {
        workReg.markStackPreferred();
      }

      if (logger != null) {
        final count = workRegs.length;
        final sb = StringBuffer()..write('  Unassigned ($count): ');
        for (var i = 0; i < numWorkRegs; i++) {
          final workReg = workRegs[i];
          if (i != 0) sb.write(', ');
          Formatter.formatVirtRegName(sb, workReg.virtReg);
        }
        sb.write('\n');
        logger.log('$sb');
      }
    }

    return AsmJitError.ok;
  }

  /// `RAPass_dump_spans()`.
  static void _dumpSpans(
      StringBuffer sb, int index, RAPhysLiveSpans liveSpans) {
    sb.write('  ${index.toString().padLeft(2, '0')}: ');

    for (var i = 0; i < liveSpans.size; i++) {
      if (i != 0) sb.write(', ');
      sb.write('[${liveSpans.a(i)}:${liveSpans.b(i)}]');
    }

    sb.write('\n');
  }

  static int _popcnt(int v) {
    var n = 0;
    for (var x = v & 0xFFFFFFFF; x != 0; x &= x - 1) {
      n++;
    }
    return n;
  }

  // Logging
  // -------

  /// `RAPass_formatLiveness()`.
  static void _formatLiveness(StringBuffer sb, RAInst raInst) {
    final tiedCount = raInst.tiedCountTotal;

    for (var i = 0; i < tiedCount; i++) {
      final tiedReg = raInst.tiedAt(i);

      if (i != 0) sb.write(' ');

      Formatter.formatVirtRegName(sb, tiedReg.workReg.virtReg);
      sb.write('{');
      sb.write(tiedReg.isReadWrite
          ? 'X'
          : tiedReg.isRead
              ? 'R'
              : tiedReg.isWrite
                  ? 'W'
                  : '?');

      if (tiedReg.isLeadConsecutive) {
        sb.write('|Lead[${tiedReg.consecutiveData + 1}]');
      }

      if (tiedReg.hasUseId) {
        sb.write('|Use=${tiedReg.useId}');
      } else if (tiedReg.isUse) {
        sb.write('|Use');
      }

      if (tiedReg.isUseConsecutive && !tiedReg.isLeadConsecutive) {
        sb.write('+${tiedReg.consecutiveData}');
      }

      if (tiedReg.hasOutId) {
        sb.write('|Out=${tiedReg.outId}');
      } else if (tiedReg.isOut) {
        sb.write('|Out');
      }

      if (tiedReg.isOutConsecutive && !tiedReg.isLeadConsecutive) {
        sb.write('+${tiedReg.consecutiveData}');
      }

      if (tiedReg.isFirst) sb.write('|First');
      if (tiedReg.isLast) sb.write('|Last');
      if (tiedReg.isKill) sb.write('|Kill');

      sb.write('}');
    }
  }

  /// `annotate_code()`: replaces the inline comment of every node of the
  /// blocks by the node formatted before the allocation (with the liveness
  /// of the tied registers with `DiagnosticOptions.kRADebugLiveness`).
  AsmJitError annotateCode() {
    final sb = StringBuffer();

    for (final block in blocks) {
      var node = block.first;
      if (node == null) continue;

      final last = block.last;
      for (;;) {
        sb.clear();
        Formatter.formatNode(sb, formatOptions, cc, node!);

        if (hasDiagnosticOption(DiagnosticOptions.kRADebugLiveness) &&
            node.isInst &&
            node.passData is RAInst) {
          final raInst = node.passData as RAInst;
          if (raInst.tiedCountTotal > 0) {
            if (sb.length < 40) sb.write(' ' * (40 - sb.length));
            sb.write(' | ');
            _formatLiveness(sb, raInst);
          }
        }

        node.comment = '$sb';
        if (identical(node, last)) break;
        node = node.next;
      }
    }

    return AsmJitError.ok;
  }

  /// The comment the `emit_move()`, `emit_swap()`, `emit_load()` and
  /// `emit_save()` of the architectures give the instructions they emit
  /// with `DiagnosticOptions.kRAAnnotate` (`<MOVE> name`...), or null.
  String? raComment(String prefix, RAWorkReg workReg, [RAWorkReg? other]) {
    if (!hasDiagnosticOption(DiagnosticOptions.kRAAnnotate)) return null;
    final sb = StringBuffer();
    Formatter.formatVirtRegNameWithPrefix(sb, prefix, workReg.virtReg);
    if (other != null) {
      Formatter.formatVirtRegNameWithPrefix(sb, ', ', other.virtReg);
    }
    return '$sb';
  }

  /// `dump_block_ids()`.
  void dumpBlockIds(StringBuffer sb, List<RABlock> blocks) {
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      sb.write(i == 0 ? '#${block.blockId}' : ', #${block.blockId}');
    }
  }

  /// `dump_block_liveness()`.
  void dumpBlockLiveness(StringBuffer sb, RABlock block) {
    for (var liveType = 0; liveType < RABlock.kLiveCount; liveType++) {
      final infoName = liveType == RABlock.kLiveIn
          ? 'IN  '
          : liveType == RABlock.kLiveOut
              ? 'OUT '
              : 'KILL';

      final bits = RABits.setBits(block.liveBits(liveType)).toList();
      if (bits.isNotEmpty) {
        var first = true;

        sb.write('    $infoName [');
        for (final workId in bits) {
          final workReg = workRegs[workId];
          if (!first) sb.write(', ');

          Formatter.formatVirtRegName(sb, workReg.virtReg);
          first = false;
        }
        sb.write(']\n');
      }
    }
  }

  /// `%0.5f` of C's printf: [v] (not negative) rounded to 5 decimals with
  /// the exact binary value, ties to even (`toStringAsFixed()` rounds the
  /// ties of 0.015625 up).
  static String _formatFixed5(double v) {
    final bytes = ByteData(8)..setFloat64(0, v);
    final bits = bytes.getUint64(0);
    final exp = (bits >> 52) & 0x7FF;
    var mant = BigInt.from(bits & 0xFFFFFFFFFFFFF);
    var e = exp - 1075;
    if (exp == 0) {
      e = -1074;
    } else {
      mant += BigInt.one << 52;
    }
    var scaled = mant * BigInt.from(100000);
    BigInt q;
    if (e >= 0) {
      q = scaled << e;
    } else {
      final denom = BigInt.one << -e;
      q = scaled ~/ denom;
      final r2 = (scaled - q * denom) * BigInt.two;
      if (r2 > denom || (r2 == denom && q.isOdd)) q += BigInt.one;
    }
    final digits = q.toString().padLeft(6, '0');
    return '${digits.substring(0, digits.length - 5)}.'
        '${digits.substring(digits.length - 5)}';
  }

  /// `dump_live_spans()`.
  void dumpLiveSpans(StringBuffer sb) {
    final maxSize = maxWorkRegNameSize;

    for (final workReg in workRegs) {
      final stats = workReg.liveStats;

      sb.write('  ');
      final oldSize = sb.length;

      Formatter.formatVirtRegName(sb, workReg.virtReg);
      if (sb.length < oldSize + maxSize) {
        sb.write(' ' * (oldSize + maxSize - sb.length));
      }

      sb.write(' {ra_id=${'${workReg.workId}'.padRight(5)} '
          'virt_id=${'${workReg.virtId}'.padRight(5)} '
          'width=${'${stats.width}'.padRight(5)} '
          'freq=${_formatFixed5(stats.freq)} '
          'priority=${_formatFixed5(stats.priority)} ');

      if (workReg.isWithinSingleBasicBlock) {
        sb.write('bb=#${'${workReg.singleBasicBlockId}'.padRight(4)}');
      } else {
        sb.write('bb=<...>');
      }

      sb.write('}: ');

      final liveSpans = workReg.liveSpans;
      for (var x = 0; x < liveSpans.size; x++) {
        final liveSpan = liveSpans.data[x];
        if (x != 0) sb.write(', ');
        sb.write('[${liveSpan.a}:${liveSpan.b}]');
      }

      sb.write('\n');
    }
  }

  // Allocation - Local
  // ------------------

  /// `run_local_allocator()`.
  AsmJitError runLocalAllocator() {
    final lra = RALocalAllocator(this);
    var err = lra.init();
    if (err != AsmJitError.ok) return err;

    if (blockCount == 0) return AsmJitError.ok;

    // The allocation is done when this reaches zero.
    var blocksRemaining = reachableBlockCount;

    // Current block.
    var blockId = 0;
    var block = blocks[blockId];

    // The first block (entry) must always be reachable.
    assert(block.isReachable);

    // Assign function arguments for the initial block. The `lra` is valid
    // now.
    err = lra.makeInitialAssignment();
    if (err != AsmJitError.ok) return err;
    err = setBlockEntryAssignment(block, block, lra.curAssignment);
    if (err != AsmJitError.ok) return err;

    // The loop starts from the first block and iterates blocks in order,
    // however, the algorithm also allows to jump to any other block when
    // finished if it's a jump target. In-order iteration just makes sure that
    // all blocks are visited.
    for (;;) {
      final first = block.first!;
      final last = block.last!;
      final terminator = block.hasTerminator ? last : null;

      final beforeFirst = first.prev!;
      final afterLast = last.next;

      var isUnconditionalJump = false;
      final consecutive = block.hasSuccessors ? block.successors[0] : null;

      lra.block = block;
      block.makeAllocated();

      BaseNode? node = first;
      while (!identical(node, afterLast)) {
        final next = node!.next;
        if (node.isInst) {
          final inst = node as InstNode;

          if (identical(inst, terminator)) {
            final successors = block.successors;
            if (block.hasConsecutive) {
              err = lra.allocBranch(inst, successors.last, successors.first);
              if (err != AsmJitError.ok) return err;

              node = next;
              continue;
            } else if (successors.length > 1) {
              final cont = block.hasConsecutive ? successors.first : null;
              err = lra.allocJumpTable(inst, successors, cont);
              if (err != AsmJitError.ok) return err;

              node = next;
              continue;
            } else {
              // Otherwise this is an unconditional jump, special handling
              // isn't required.
              isUnconditionalJump = true;
            }
          }

          err = lra.allocInstruction(inst);
          if (err != AsmJitError.ok) return err;
          if (inst.nodeType == NodeType.invoke) {
            err = emitPreCall(inst as InvokeNode);
          } else {
            err = lra.spillAfterAllocation(inst);
          }
          if (err != AsmJitError.ok) return err;
        }
        node = next;
      }

      if (consecutive != null) {
        final prev = afterLast != null ? afterLast.prev! : cc.nodes.last!;
        cc.setCursor(isUnconditionalJump ? prev.prev : prev);

        if (consecutive.hasEntryAssignment) {
          err = lra.switchToAssignment(consecutive.entryPhysToWorkMap!,
              consecutive.liveIn, consecutive.isAllocated, false);
          if (err != AsmJitError.ok) return err;
        } else {
          err = lra.spillRegsBeforeEntry(consecutive);
          if (err != AsmJitError.ok) return err;
          err = setBlockEntryAssignment(consecutive, block, lra.curAssignment);
          if (err != AsmJitError.ok) return err;
          lra.curAssignment.copyFromPhysToWork(consecutive.entryPhysToWorkMap!);
        }
      }

      // Important as the local allocator can insert instructions before and
      // after any instruction within the basic block.
      block.first = beforeFirst.next;
      block.last = afterLast != null ? afterLast.prev : cc.nodes.last;

      if (--blocksRemaining == 0) break;

      // Switch to the next consecutive block, if any.
      if (consecutive != null) {
        block = consecutive;
        if (!block.isAllocated) continue;
      }

      // Get the next block.
      for (;;) {
        if (++blockId >= blockCount) blockId = 0;

        block = blocks[blockId];
        if (!block.isReachable ||
            block.isAllocated ||
            !block.hasEntryAssignment) {
          continue;
        }

        break;
      }

      // If we switched to another block we have to update the local
      // allocator.
      err = lra.replaceAssignment(block.entryPhysToWorkMap!);
      if (err != AsmJitError.ok) return err;
    }

    clobberedRegs.or(lra.clobberedRegs);
    return AsmJitError.ok;
  }

  /// `set_block_entry_assignment()`.
  AsmJitError setBlockEntryAssignment(
      RABlock block, RABlock fromBlock, RAAssignment fromAssignment) {
    if (block.hasSharedAssignmentId) {
      final sharedAssignmentId = block.sharedAssignmentId;

      // Shouldn't happen. Entry assignment of a block that has a
      // shared-state will assign to all blocks with the same
      // shared_assignment_id. It's a bug if the shared state has been
      // already assigned.
      if (!sharedAssignments[sharedAssignmentId].isEmpty) {
        return AsmJitError.invalidState;
      }

      return setSharedAssignment(sharedAssignmentId, fromAssignment);
    }

    final physToWorkMap = clonePhysToWorkMap(fromAssignment.physToWorkMap);
    block.setEntryAssignment(physToWorkMap);

    // True if this is the first (entry) block, nothing to do in this case.
    if (identical(block, fromBlock)) {
      // Entry block should never have a shared state.
      if (block.hasSharedAssignmentId) return AsmJitError.invalidState;
      return AsmJitError.ok;
    }

    final liveOut = fromBlock.liveOut;
    final liveIn = block.liveIn;

    // It's possible that `from_block` has LIVE-OUT regs that `block` doesn't
    // have in LIVE-IN, these have to be unassigned.
    for (var w = 0; w < liveOut.length; w++) {
      for (var word = liveOut[w] & ~liveIn[w]; word != 0; word &= word - 1) {
        final workId = (w << 5) + _ctz(word);
        final workReg = workRegById(workId);

        final group = workReg.group;
        final physId = fromAssignment.workToPhysId(group, workId);

        if (physId != RAAssignment.kPhysNone) {
          physToWorkMap.unassign(
              group, physId, physRegIndex.get(group) + physId);
        }
      }
    }

    return blockEntryAssigned(physToWorkMap);
  }

  /// `set_shared_assignment()`.
  AsmJitError setSharedAssignment(
      int sharedAssignmentId, RAAssignment fromAssignment) {
    assert(sharedAssignments[sharedAssignmentId].isEmpty);

    final physToWorkMap = clonePhysToWorkMap(fromAssignment.physToWorkMap);

    final sa = sharedAssignments[sharedAssignmentId];
    sa.assignPhysToWorkMap(physToWorkMap);
    sa.liveIn = Uint32List(RABits.sizeInWords(multiWorkRegCount));

    final sharedLiveIn = sa.liveIn;
    final sharedAssigned = List<int>.filled(kNumVirtGroups, 0);

    for (final block in blocks) {
      if (block.sharedAssignmentId == sharedAssignmentId) {
        assert(!block.hasEntryAssignment);

        final entryPhysToWorkMap =
            clonePhysToWorkMap(fromAssignment.physToWorkMap);
        block.setEntryAssignment(entryPhysToWorkMap);

        final liveIn = block.liveIn;
        for (var i = 0; i < sharedLiveIn.length; i++) {
          sharedLiveIn[i] |= liveIn[i];
        }

        for (final group in raVirtGroups) {
          sharedAssigned[group.index] |= entryPhysToWorkMap.assigned[group];

          final physBaseIndex = physRegIndex.get(group);
          for (var bits1 = (entryPhysToWorkMap.assigned[group]) & 0xFFFFFFFF;
              bits1 != 0;
              bits1 &= bits1 - 1) {
            final physId = _ctz(bits1);
            final workId = entryPhysToWorkMap.workIds[physBaseIndex + physId];

            // Should not happen as a register that only lives in a single
            // basic block should not appear in the map.
            assert(workId < multiWorkRegCount);

            if (!RABits.bitAt(liveIn, workId)) {
              entryPhysToWorkMap.unassign(
                  group, physId, physBaseIndex + physId);
            }
          }
        }
      }
    }

    for (final group in raVirtGroups) {
      final physBaseIndex = physRegIndex.get(group);
      for (var bits2 = (availableRegs[group] & ~sharedAssigned[group.index]) &
              0xFFFFFFFF;
          bits2 != 0;
          bits2 &= bits2 - 1) {
        final physId = _ctz(bits2);
        if ((physToWorkMap.assigned[group] >> physId) & 1 != 0) {
          physToWorkMap.unassign(group, physId, physBaseIndex + physId);
        }
      }
    }

    return blockEntryAssigned(physToWorkMap);
  }

  /// `block_entry_assigned()`: called after the RA assignment has been
  /// assigned to a block (cannot change the assignment, but can examine
  /// it).
  AsmJitError blockEntryAssigned(PhysToWorkMap physToWorkMap) {
    for (final group in raVirtGroups) {
      if (!strategy[group.index].isComplex) continue;

      final physBaseIndex = physRegIndex.get(group);
      for (var bits3 = (physToWorkMap.assigned[group]) & 0xFFFFFFFF;
          bits3 != 0;
          bits3 &= bits3 - 1) {
        final physId = _ctz(bits3);
        final workId = physToWorkMap.workIds[physBaseIndex + physId];
        final workReg = workRegById(workId);
        workReg.addAllocatedMask(1 << physId);
      }
    }

    return AsmJitError.ok;
  }

  // Allocation - Utilities
  // ----------------------

  /// `use_temporary_mem()`.
  BaseMem useTemporaryMem(int size, int alignment) {
    assert(alignment <= 64);

    final tmp = temporaryMem;
    if (tmp == null) {
      temporaryMem = cc.newStackRegHome(size, alignment);
    } else {
      final virtId = cc.memBaseId(tmp);
      final virtReg = cc.virtRegById(virtId)!;
      cc.setStackSize(virtId, virtReg.virtSize > size ? virtReg.virtSize : size,
          virtReg.alignment > alignment ? virtReg.alignment : alignment);
    }

    return temporaryMem!;
  }

  // Function Prolog & Epilog
  // ------------------------

  /// `update_stack_frame()`.
  AsmJitError updateStackFrame() {
    final frame = func!.frame;

    for (final group in raVirtGroups) {
      frame.addDirtyRegs(group, clobberedRegs[group]);
    }
    frame.setLocalStackAlignment(stackAllocator.alignment);

    // If there are stack arguments that are not assigned to registers upon
    // entry and the function doesn't require dynamic stack alignment we
    // keep these arguments where they are. This will also mark all stack
    // slots that match these arguments as allocated.
    if (numStackArgsToStackSlots != 0) {
      final err = _markStackArgsToKeep();
      if (err != AsmJitError.ok) return err;
    }

    // Calculate offsets of all stack slots and update StackSize to reflect
    // the calculated local stack size.
    stackAllocator.calculateStackFrame();
    frame.setLocalStackSize(stackAllocator.stackSize);

    // Update the stack frame based on `_args_assignment` and finalize it.
    // Finalization means to apply final calculation to the stack layout.
    var err = argsAssignment.updateFuncFrame(frame);
    if (err != AsmJitError.ok) return err;
    err = frame.finalize();
    if (err != AsmJitError.ok) return err;

    // StackAllocator allocates all stots starting from [0], adjust them when
    // necessary.
    if (frame.localStackOffset != 0) {
      stackAllocator.adjustSlotOffsets(frame.localStackOffset);
    }

    // Again, if there are stack arguments allocated in function's stack we
    // have to handle them. This handles all cases (either regular or dynamic
    // stack alignment).
    if (numStackArgsToStackSlots != 0) {
      err = _updateStackArgs();
      if (err != AsmJitError.ok) return err;
    }

    return AsmJitError.ok;
  }

  /// `_mark_stack_args_to_keep()`.
  AsmJitError _markStackArgsToKeep() {
    final frame = func!.frame;
    final hasSaReg = frame.hasPreservedFP || !frame.hasDynamicAlignment();

    final numWorkRegs = workRegCount;

    for (var workId = 0; workId < numWorkRegs; workId++) {
      final workReg = workRegs[workId];

      if (workReg.hasFlag(RAWorkRegFlags.kStackArgToStack)) {
        assert(workReg.hasArgIndex);
        final srcArg = func!.detail.arg(workReg.argIndex);

        // If the register doesn't have stack slot then we failed. It doesn't
        // make much sense as it was marked as `kFlagStackArgToStack`, which
        // requires the WorkReg was live-in upon function entry.
        final slot = workReg.stackSlot;
        if (slot == null) return AsmJitError.invalidState;

        if (hasSaReg && srcArg.isStack && !srcArg.isIndirect) {
          final typeSize = srcArg.typeId.sizeInBytes;
          if (typeSize == slot.size) {
            slot.addFlags(RAStackSlot.kFlagStackArg);
            continue;
          }
        }

        // NOTE: Update StackOffset here so when
        // `_args_assignment.update_func_frame()` is called it will take into
        // consideration moving to stack slots. Without this we may miss some
        // scratch registers later.
        final dstArg =
            argsAssignment.arg(workReg.argIndex, workReg.argValueIndex);
        dstArg.assignStackOffset(0);
      }
    }

    return AsmJitError.ok;
  }

  /// `_update_stack_args()`.
  AsmJitError _updateStackArgs() {
    final frame = func!.frame;
    final numWorkRegs = workRegCount;

    for (var workId = 0; workId < numWorkRegs; workId++) {
      final workReg = workRegs[workId];
      if (workReg.hasFlag(RAWorkRegFlags.kStackArgToStack)) {
        assert(workReg.hasArgIndex);
        final slot = workReg.stackSlot;

        if (slot == null) return AsmJitError.invalidState;

        if (slot.isStackArg) {
          final srcArg = func!.detail.arg(workReg.argIndex);
          if (frame.hasPreservedFP) {
            slot.baseRegId = fp.id;
            slot.offset = frame.saOffsetFromSa + srcArg.stackOffset;
          } else {
            slot.offset = frame.saOffsetFromSp + srcArg.stackOffset;
          }
        } else {
          final dstArg =
              argsAssignment.arg(workReg.argIndex, workReg.argValueIndex);
          dstArg.setStackOffset(slot.offset);
        }
      }
    }

    return AsmJitError.ok;
  }

  /// `insert_prolog_epilog()`.
  AsmJitError insertPrologEpilog() {
    final frame = func!.frame;

    cc.setCursor(func);
    var err = emitProlog(frame);
    if (err != AsmJitError.ok) return err;
    err = emitHelper.emitArgsAssignment(frame, argsAssignment);
    if (err != AsmJitError.ok) return err;

    cc.setCursor(func!.exitNode);
    err = emitEpilog(frame);
    if (err != AsmJitError.ok) return err;

    return AsmJitError.ok;
  }

  /// `cc().emit_prolog(frame)`.
  AsmJitError emitProlog(FuncFrame frame);

  /// `cc().emit_epilog(frame)`.
  AsmJitError emitEpilog(FuncFrame frame);

  // Instruction Rewriter
  // --------------------

  /// `rewrite_iterate()`: calls [fn] with `(first, stop, block)` for the
  /// injected code (if any) and every block in reverse post order.
  AsmJitError rewriteIterate(
      AsmJitError Function(BaseNode? first, BaseNode? stop, RABlock? block)
          fn) {
    // First iteration is not a block - it's possible register/stack changes
    // at the end of the function.
    RABlock? block;

    var first = injectionStart;
    var stop = injectionEnd;

    var povIndex = pov.length;

    // If no injection happened, just do basic blocks.
    if (first == null) {
      // The size of POV is always greater than zero, because there is always
      // at least one basic block.
      assert(povIndex > 0);

      block = pov[--povIndex];
      first = block.first;
      stop = block.last!.next;
    }

    for (;;) {
      final err = fn(first, stop, block);
      if (err != AsmJitError.ok) return err;

      if (povIndex == 0) break;

      block = pov[--povIndex];
      first = block.first;
      stop = block.last!.next;
    }

    return AsmJitError.ok;
  }

  /// `rewrite()`.
  AsmJitError rewrite();

  // Emit
  // ----

  AsmJitError emitMove(RAWorkReg workReg, int dstPhysId, int srcPhysId);

  AsmJitError emitSwap(
      RAWorkReg aReg, int aPhysId, RAWorkReg bReg, int bPhysId);

  AsmJitError emitLoad(RAWorkReg workReg, int dstPhysId);

  AsmJitError emitSave(RAWorkReg workReg, int srcPhysId);

  AsmJitError emitJump(Label label);

  AsmJitError emitPreCall(InvokeNode invokeNode) => AsmJitError.ok;

  // Helpers used by the architecture passes.
  // -----------------------------------------

  /// The physical register of [type] with id [physId] (`Reg(signature,
  /// phys_id)`).
  BaseReg makeReg(RegType type, int physId);

  /// Throws the error of [err] (`ASMJIT_PROPAGATE` inside nested helpers).
  static void propagate(AsmJitError err) => _check(err);

  /// The type of a virtual register as seen by the allocator.
  static TypeId typeIdOfVirtReg(VirtReg vr) => vr.typeId;
}
