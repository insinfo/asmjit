// Port of asmjit/core/racfgbuilder_p.h: `RACFGBuilderT`, the CFG builder
// shared by the architecture register allocation passes.

import 'compiler.dart';
import 'error.dart';
import 'formatter.dart';
import 'globals.dart';
import 'inst_api.dart';
import 'logger.dart';
import 'rapass.dart';

/// `RACFGBuilderT<This>`: the architecture provides [onInstruction],
/// [onBeforeInvoke], [onInvoke], [onBeforeRet] and [onRet].
abstract class RACFGBuilderT {
  // NOTE: This is a bit hacky. There are some nodes which are processed
  // twice (see `on_before_invoke()` and `on_before_ret()`) as they can insert
  // some nodes around them. Since we don't have any flags to mark these we
  // just use their position that is [at that time] unassigned.
  static const int kNodePositionUnassigned = 0;
  static const int kNodePositionDidOnBefore = 0xFFFFFFFF;

  final BaseRAPass pass;
  final BaseCompiler cc;

  RABlock? curBlock;
  RABlock? _retBlock;
  FuncNode? _funcNode;
  final RARegsStats _blockRegStats = RARegsStats();
  int _exitLabelId = Globals.kInvalidId;
  final List<int> _sharedAssignmentsMap = [];

  // Only used by logging, it's fine to be here to prevent more #ifdefs...
  bool _hasCode = false;
  RABlock? _lastLoggedBlock;

  Logger? _logger;
  FormatOptions _formatOptions = FormatOptions();

  RACFGBuilderT(this.pass) : cc = pass.cc {
    _logger = pass.hasDiagnosticOption(DiagnosticOptions.kRADebugCFG)
        ? pass.logger
        : null;
    if (_logger != null) {
      _formatOptions = _logger!.options;
    }
  }

  static const int kRootIndentation = 2;
  static const int kCodeIndentation = 4;

  FuncNode get funcNode => _funcNode!;

  /// `on_instruction()`: fills [ib] and returns the control flow of [inst]
  /// (`InstControlFlow`).
  int onInstruction(InstNode inst, RAInstBuilder ib);

  AsmJitError onBeforeInvoke(InvokeNode invokeNode);
  AsmJitError onInvoke(InvokeNode invokeNode, RAInstBuilder ib);
  AsmJitError onBeforeRet(FuncRetNode funcRet);
  AsmJitError onRet(FuncRetNode funcRet, RAInstBuilder ib);

  /// `run()`.
  AsmJitError run() {
    log('[build_cfg_nodes]\n');
    var err = prepare();
    if (err != AsmJitError.ok) return err;

    logNode(_funcNode!, kRootIndentation);
    logBlock(curBlock!, kRootIndentation);

    final entryBlock = curBlock;
    BaseNode? node = _funcNode!.next;
    if (node == null) return AsmJitError.invalidState;

    curBlock!.first = _funcNode;
    curBlock!.last = _funcNode;

    final ib = RAInstBuilder();
    final blocksWithUnknownJumps = <RABlock>[];

    for (;;) {
      var next = node!.next;
      assert(node.position == kNodePositionUnassigned ||
          node.position == kNodePositionDidOnBefore);

      if (node.isInst) {
        // Instruction | Jump | Invoke | Return
        // ------------------------------------

        // Handle `InstNode`, `InvokeNode`, and `FuncRetNode`. All of them
        // share the same interface that provides operands that have
        // read/write semantics.
        if (curBlock == null) {
          // Unreachable code has to be removed, we cannot allocate registers
          // in such code as we cannot do proper liveness analysis in such
          // case.
          removeNode(node);
          node = next;
          continue;
        }

        _hasCode = true;

        if (node is InvokeNode || node is FuncRetNode) {
          if (node.position != kNodePositionDidOnBefore) {
            // Call and Reg are complicated as they may insert some
            // surrounding code around them. The simplest approach is to get
            // the previous node, call the `on_before_xxx()` handlers and then
            // check whether anything changed and restart if so. By restart we
            // mean that the current `node` would go back to the first
            // possible inserted node by `on_before_invoke()` or
            // `on_before_ret()`.
            final prev = node.prev!;

            if (node.nodeType == NodeType.invoke) {
              err = onBeforeInvoke(node as InvokeNode);
            } else {
              err = onBeforeRet(node as FuncRetNode);
            }
            if (err != AsmJitError.ok) return err;

            if (!identical(prev, node.prev)) {
              // If this was the first node in the block and something was
              // inserted before it then we have to update the first block.
              if (identical(curBlock!.first, node)) {
                curBlock!.first = prev.next;
              }

              node.position = kNodePositionDidOnBefore;
              node = prev.next!;

              // `on_before_invoke()` and `on_before_ret()` can only insert
              // instructions.
              assert(node.isInst);
            }

            // Necessary if something was inserted after `node`, but nothing
            // before.
            next = node.next;
          } else {
            // Change the position back to its original value.
            node.position = kNodePositionUnassigned;
          }
        }

        final inst = node as InstNode;
        logNode(inst, kCodeIndentation);

        ib.reset(curBlock!.blockId);
        var cf = onInstruction(inst, ib);

        if (node is InvokeNode) {
          err = onInvoke(node, ib);
          if (err != AsmJitError.ok) return err;
        }

        if (node is FuncRetNode) {
          err = onRet(node, ib);
          if (err != AsmJitError.ok) return err;
          cf = InstControlFlow.kReturn;
        }

        if (cf == InstControlFlow.kJump) {
          var fixedRegCount = 0;
          for (final tiedReg in ib.tiedRegs) {
            final workReg = tiedReg.workReg;
            if (workReg.group == RegGroup.gp) {
              var useId = tiedReg.useId;
              if (useId == kRegIdBad) {
                useId = pass.scratchRegIndexes[fixedRegCount++];
                tiedReg.setUseId(useId);
              }
              curBlock!.addExitScratchGpRegs(1 << useId);
            }
          }
        }

        err = pass.assignRAInst(inst, curBlock!, ib);
        if (err != AsmJitError.ok) return err;
        _blockRegStats.combineWith(ib.stats);

        if (cf != InstControlFlow.kRegular) {
          // Support for conditional and unconditional jumps.
          if (cf == InstControlFlow.kJump || cf == InstControlFlow.kBranch) {
            curBlock!.last = node;
            curBlock!.addFlags(RABlockFlags.kHasTerminator);
            curBlock!.makeConstructed(_blockRegStats);

            if ((inst.options & kInstOptionUnfollow) == 0) {
              // Jmp/Jcc/Call/Loop/etc... require at least 1 operand that
              // describes the jump target.
              final operands = inst.operands;
              if (operands.isEmpty) return AsmJitError.invalidState;

              if (operands.last is LabelOp) {
                // Labels are easy for constructing the control flow.
                final labelNode =
                    cc.labelNodeOf((operands.last as LabelOp).label.id);
                if (labelNode == null) return AsmJitError.invalidLabel;

                final (targetBlock, _) = pass.newBlockOrExistingAt(labelNode);

                targetBlock.makeTargetable();
                curBlock!.appendSuccessor(targetBlock);
              } else {
                // Not a label - could be jump with reg/mem operand, which
                // means that it can go anywhere. Such jumps must either be
                // annotated so the CFG can be properly constructed, otherwise
                // we assume the worst case - can jump to any basic block.
                JumpAnnotation? jumpAnnotation;
                curBlock!.addFlags(RABlockFlags.kHasJumpTable);

                if (inst is JumpNode) jumpAnnotation = inst.annotation;

                if (jumpAnnotation != null) {
                  final timestamp = pass.nextTimestamp();
                  for (final id in jumpAnnotation.labelIds) {
                    final labelNode = cc.labelNodeOf(id);
                    if (labelNode == null) return AsmJitError.invalidLabel;

                    final (targetBlock, _) =
                        pass.newBlockOrExistingAt(labelNode);

                    // Prevents adding basic-block successors multiple times.
                    if (!targetBlock.hasTimestamp(timestamp)) {
                      targetBlock.timestamp = timestamp;
                      targetBlock.makeTargetable();
                      curBlock!.appendSuccessor(targetBlock);
                    }
                  }
                  err = shareAssignmentAcrossSuccessors(curBlock!);
                  if (err != AsmJitError.ok) return err;
                } else {
                  blocksWithUnknownJumps.add(curBlock!);
                }
              }
            }

            if (cf == InstControlFlow.kJump) {
              // Unconditional jump makes the code after the jump unreachable,
              // which will be removed instantly during the CFG construction;
              // as we cannot allocate registers for instructions that are not
              // part of any block. Of course we can leave these instructions
              // as they are, however, that would only postpone the problem as
              // assemblers can't encode instructions that use virtual
              // registers.
              curBlock = null;
            } else {
              node = next;
              if (node == null) return AsmJitError.invalidState;

              RABlock consecutiveBlock;
              if (node.nodeType == NodeType.label) {
                if (node.passData != null) {
                  consecutiveBlock = node.passData as RABlock;
                } else {
                  consecutiveBlock = pass.newBlock(node);
                  node.passData = consecutiveBlock;
                }
              } else {
                consecutiveBlock = pass.newBlock(node);
              }

              curBlock!.addFlags(RABlockFlags.kHasConsecutive);
              curBlock!.prependSuccessor(consecutiveBlock);

              curBlock = consecutiveBlock;
              _hasCode = false;
              _blockRegStats.reset();

              if (curBlock!.isConstructed) break;
              err = pass.addBlock(consecutiveBlock);
              if (err != AsmJitError.ok) return err;

              logBlock(curBlock!, kRootIndentation);
              continue;
            }
          }

          if (cf == InstControlFlow.kReturn) {
            curBlock!.last = node;
            curBlock!.makeConstructed(_blockRegStats);
            curBlock!.appendSuccessor(_retBlock!);

            curBlock = null;
          }
        }
      } else if (node.nodeType == NodeType.label) {
        // Label - Basic-Block Management
        // ------------------------------
        if (curBlock == null) {
          // If the current code is unreachable the label makes it reachable
          // again. We may remove the whole block in the future if it's not
          // referenced though.
          curBlock = node.passData as RABlock?;

          if (curBlock != null) {
            // If the label has a block assigned we can either continue with
            // it or skip it if the block has been constructed already.
            if (curBlock!.isConstructed) break;
          } else {
            // No block assigned - create a new one and assign it.
            curBlock = pass.newBlock(node);
            node.passData = curBlock;
          }

          curBlock!.makeTargetable();
          _hasCode = false;
          _blockRegStats.reset();
          err = pass.addBlock(curBlock!);
          if (err != AsmJitError.ok) return err;
        } else {
          if (node.passData != null) {
            final consecutive = node.passData as RABlock;
            consecutive.makeTargetable();

            if (identical(curBlock, consecutive)) {
              // The label currently processed is part of the current block.
              // This is only possible for multiple labels that are right next
              // to each other or labels that are separated by non-code nodes
              // like directives and comments.
              if (_hasCode) return AsmJitError.invalidState;
            } else {
              // Label makes the current block constructed. There is a chance
              // that the Label is not used, but we don't know that at this
              // point. In the worst case there would be two blocks next to
              // each other, it's just fine.
              assert(!identical(curBlock!.last, node));
              curBlock!.last = node.prev;
              curBlock!.addFlags(RABlockFlags.kHasConsecutive);
              curBlock!.makeConstructed(_blockRegStats);

              curBlock!.appendSuccessor(consecutive);
              err = pass.addBlock(consecutive);
              if (err != AsmJitError.ok) return err;

              curBlock = consecutive;
              _hasCode = false;
              _blockRegStats.reset();
            }
          } else {
            // First time we see this label.
            if (_hasCode || identical(curBlock, entryBlock)) {
              // Cannot continue the current block if it already contains some
              // code or it's a block entry. We need to create a new block and
              // make it a successor.
              assert(!identical(curBlock!.last, node));
              curBlock!.last = node.prev;
              curBlock!.addFlags(RABlockFlags.kHasConsecutive);
              curBlock!.makeConstructed(_blockRegStats);

              final consecutive = pass.newBlock(node);
              consecutive.makeTargetable();

              curBlock!.appendSuccessor(consecutive);
              err = pass.addBlock(consecutive);
              if (err != AsmJitError.ok) return err;

              curBlock = consecutive;
              _hasCode = false;
              _blockRegStats.reset();
            }

            node.passData = curBlock;
          }
        }

        if (curBlock != null && !identical(curBlock, _lastLoggedBlock)) {
          logBlock(curBlock!, kRootIndentation);
        }
        logNode(node, kRootIndentation);

        // Unlikely: Assume that the exit label is reached only once per
        // function.
        if ((node as LabelNode).labelId == _exitLabelId) {
          curBlock!.last = node;
          curBlock!.makeConstructed(_blockRegStats);
          err = pass.addExitBlock(curBlock!);
          if (err != AsmJitError.ok) return err;

          curBlock = null;
        }
      } else {
        // Other Nodes | Function Exit
        // ---------------------------
        logNode(node, kCodeIndentation);

        if (node.nodeType == NodeType.sentinel) {
          if (identical(node, _funcNode!.endNode)) {
            // Make sure we didn't flow here if this is the end of the
            // function sentinel.
            if (curBlock != null && _hasCode) return AsmJitError.invalidState;
            break;
          }
        } else if (node.nodeType == NodeType.func) {
          // RAPass can only compile a single function at a time. If we
          // encountered a function it must be the current one, bail if not.
          if (!identical(node, _funcNode)) return AsmJitError.invalidState;
          // PASS if this is the first node.
        } else {
          // PASS if this is a non-interesting or unknown node.
        }
      }

      // Advance to the next node.
      node = next;

      // NOTE: We cannot encounter a NULL node, because every function must
      // be terminated by a sentinel (`stop`) node. If we encountered a NULL
      // node it means that something went wrong and this node list is
      // corrupted; bail in such case.
      if (node == null) return AsmJitError.invalidState;
    }

    if (pass.hasDanglingBlocks) return AsmJitError.invalidState;

    for (final block in blocksWithUnknownJumps) {
      err = handleBlockWithUnknownJump(block);
      if (err != AsmJitError.ok) return err;
    }

    return pass.initSharedAssignments(_sharedAssignmentsMap);
  }

  /// `prepare()`.
  AsmJitError prepare() {
    final func = pass.func!;

    // Create entry and exit blocks.
    _funcNode = func;
    final (retBlock, node) = pass.newBlockOrExistingAt(func.exitNode!);
    _retBlock = retBlock;

    retBlock.makeTargetable();
    var err = pass.addExitBlock(retBlock);
    if (err != AsmJitError.ok) return err;

    if (!identical(node, func)) {
      curBlock = pass.newBlock();
    } else {
      // Function that has no code at all.
      curBlock = retBlock;
    }

    // Reset everything we may need.
    _blockRegStats.reset();
    _exitLabelId = func.exitNode!.labelId;

    // Initially we assume there is no code in the function body.
    _hasCode = false;
    return pass.addBlock(curBlock!);
  }

  void removeNode(BaseNode node) {
    logNode(node, kRootIndentation, '<Removed>');
    cc.removeNode(node);
  }

  // Logging
  // -------

  void log(String s) => _logger?.log(s);

  void logBlock(RABlock block, [int indentation = 0]) {
    if (_logger != null) _logBlock(block, indentation);
  }

  void logNode(BaseNode node, [int indentation = 0, String? action]) {
    if (_logger != null) _logNode(node, indentation, action);
  }

  void _logBlock(RABlock block, int indentation) {
    _logger!.log('${' ' * indentation}{#${block.blockId}}\n');
    _lastLoggedBlock = block;
  }

  void _logNode(BaseNode node, int indentation, String? action) {
    final sb = StringBuffer(' ' * indentation);
    if (action != null) {
      sb
        ..write(action)
        ..write(' ');
    }
    Formatter.formatNode(sb, _formatOptions, cc, node);
    sb.write('\n');
    _logger!.log('$sb');
  }

  /// `handle_block_with_unknown_jump()`.
  AsmJitError handleBlockWithUnknownJump(RABlock block) {
    // NOTE: Iterate from `1` as the first block is the entry block, we don't
    // allow the entry to be a successor of any block as it contains a
    // function prolog sequence, which just cannot be re-executed (executed
    // twice).
    final blocks = pass.blocks;
    final consecutive = block.consecutive;

    for (var i = 1; i < blocks.length; i++) {
      final candidate = blocks[i];
      if (identical(candidate, consecutive) || !candidate.isTargetable) {
        continue;
      }
      block.appendSuccessor(candidate);
    }

    return shareAssignmentAcrossSuccessors(block);
  }

  /// `share_assignment_across_successors()`.
  AsmJitError shareAssignmentAcrossSuccessors(RABlock block) {
    if (block.successors.length <= 1) return AsmJitError.ok;

    final consecutive = block.consecutive;
    var sharedAssignmentId = Globals.kInvalidId;

    for (final successor in block.successors) {
      if (identical(successor, consecutive)) continue;

      if (successor.hasSharedAssignmentId) {
        if (sharedAssignmentId == Globals.kInvalidId) {
          sharedAssignmentId = successor.sharedAssignmentId;
        } else {
          _sharedAssignmentsMap[successor.sharedAssignmentId] =
              sharedAssignmentId;
        }
      } else {
        if (sharedAssignmentId == Globals.kInvalidId) {
          sharedAssignmentId = newSharedAssignmentId();
        }
        successor.sharedAssignmentId = sharedAssignmentId;
      }
    }

    return AsmJitError.ok;
  }

  /// `new_shared_assignment_id()`.
  int newSharedAssignmentId() {
    final id = _sharedAssignmentsMap.length;
    _sharedAssignmentsMap.add(id);
    return id;
  }
}
