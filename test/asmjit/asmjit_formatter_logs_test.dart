// Logs of assembler sequences (labels, jumps, align, embedded data,
// sections, comments, indentation), Compiler node dumps
// (`Formatter.formatNodeList()`) and the messages of failed instructions
// (`EmitterUtils::log_instruction_failed()`) compared with what upstream
// asmjit prints for the same sequences: test/data/asmjit_formatter_logs.txt
// is the output of tool/upstream_formatter/emitter_logs.cpp (see build.sh
// there).
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/asmjit/core/builder.dart' as ir;
import 'package:test/test.dart';

const _allFlags = FormatFlags.kMachineCode |
    FormatFlags.kExplainImms |
    FormatFlags.kShowAliases |
    FormatFlags.kHexImms |
    FormatFlags.kHexOffsets;

/// The cases of the upstream output, by name.
Map<String, String> _upstream() {
  final cases = <String, String>{};
  String? name;
  final sb = StringBuffer();
  void flush() {
    if (name != null) cases[name] = sb.toString();
    sb.clear();
  }

  for (final l
      in File('test/data/asmjit_formatter_logs.txt').readAsLinesSync()) {
    if (l.startsWith('=== ')) {
      flush();
      name = l.substring(4);
    } else {
      sb.writeln(l);
    }
  }
  flush();
  return cases;
}

String _x64Labels(int flags) {
  final logger = StringLogger()..setFlags(flags);
  final code = CodeHolder(env: Environment.x64SysV(), baseAddress: 0)
    ..setLogger(logger);
  final a = X86Assembler(code);

  final l0 = a.newLabel();
  final entry = a.newNamedLabel('entry');
  a.bind(entry);
  a.emit(X86InstId.kMov, [eax, 1]);
  a.emit(X86InstId.kJmp, [l0]);
  a.emit(X86InstId.kJnz, [l0]);
  a.emit(X86InstId.kLea, [rcx, X86Mem(label: l0)]);
  a.setInlineComment('comment of add');
  a.emit(X86InstId.kAdd, [eax, 2]);
  a.align(AlignMode.code, 16);
  a.align(AlignMode.code, 16);
  a.setInlineComment('bound here');
  a.bind(l0);
  a.emit(X86InstId.kJmp, [l0]);
  a.emit(X86InstId.kJz, [l0]);
  a.emit(X86InstId.kVpshufd, [X86Xmm(0), X86Xmm(1), 0x1B]);
  a.ret();
  return logger.data();
}

String _x64Data(int flags) {
  final logger = StringLogger()..setFlags(flags);
  final code = CodeHolder(env: Environment.x64SysV(), baseAddress: 0)
    ..setLogger(logger);
  final a = X86Assembler(code);

  final l0 = a.newLabel();
  final l1 = a.newLabel();
  a.bind(l0);
  a.embed([1, 2, 3, 0xFF]);
  a.embedUInt8(0x7F);
  a.embedUInt16(0x1234, 2);
  a.embedUInt32(0x12345678, 3);
  a.embedUInt64(0x123456789ABCDEF0);
  a.align(AlignMode.data, 8);
  a.align(AlignMode.zero, 16);
  a.bind(l1);
  a.embedLabelDelta(l1, l0, 4);
  a.embedLabelDelta(l1, l0);
  a.comment('; a comment line');

  final data = code.newSection('.data', SectionFlags.none, alignment: 8);
  a.section(data);
  a.embedUInt32(0xCAFE);
  a.section(code.text);
  a.ret();
  return logger.data();
}

String _x64Indent() {
  final logger = StringLogger()
    ..setFlags(FormatFlags.kMachineCode)
    ..setIndentation(FormatIndentationGroup.code, 4)
    ..setIndentation(FormatIndentationGroup.label, 2)
    ..setPadding(FormatPaddingGroup.regularLine, 30)
    ..setPadding(FormatPaddingGroup.machineCode, 20);
  final code = CodeHolder(env: Environment.x64SysV(), baseAddress: 0)
    ..setLogger(logger);
  final a = X86Assembler(code);

  final l0 = a.newLabel();
  a.setInlineComment('label comment');
  a.bind(l0);
  a.setInlineComment('instruction comment');
  a.emit(X86InstId.kMov, [rax, rbx]);
  a.align(AlignMode.code, 8);
  a.emit(X86InstId.kJmp, [l0]);
  return logger.data();
}

String _a64Labels(int flags) {
  final logger = StringLogger()..setFlags(flags);
  final code = CodeHolder(env: Environment.aarch64(), baseAddress: 0)
    ..setLogger(logger);
  final a = A64Assembler(code);

  final l0 = a.newLabel();
  final l1 = a.newLabel();
  final done = a.newNamedLabel('done');
  a.bind(l0);
  a.emit(A64InstId.kMov, [w0, 1]);
  a.emit(A64InstId.kB, [l1]);
  a.emit(A64InstId.kB_cond, [l1, A64Cond.ne]);
  a.emit(A64InstId.kCbz, [x1, done]);
  a.setInlineComment('comment of add');
  a.emit(A64InstId.kAdd, [x0, x1, x2, const A64ShiftOp(A64Shift.lsl, 3)]);
  a.emit(A64InstId.kLdr, [x2, A64Mem.baseOffset(x3, -8)]);
  a.align(AlignMode.code, 16);
  a.bind(l1);
  a.emit(A64InstId.kB, [l0]);
  a.bind(done);
  a.embed([1, 2, 3]);
  a.align(AlignMode.data, 8);
  a.embedUInt32(0x12345678, 2);
  a.embedUInt64(1);
  a.embedLabelDelta(l1, l0, 4);
  a.emit(A64InstId.kRet, [x30]);
  return logger.data();
}

String _dump(BaseBuilder builder, [int flags = FormatFlags.kNone]) {
  final sb = StringBuffer();
  Formatter.formatNodeList(sb, FormatOptions()..setFlags(flags), builder);
  return sb.toString();
}

String _x86CompilerFunc(int flags) {
  final code = CodeHolder(env: Environment.x64SysV(), baseAddress: 0);
  final cc = X86Compiler(env: code.env, labelManager: code.labelManager);

  final f = cc.addFunc(FuncSignature.build(
      [TypeId.int32, TypeId.int32, TypeId.uintPtr], TypeId.int32));
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final p = cc.newGpPtr('p');
  final t = cc.newGp32();
  final q = cc.newGp64();
  f.setArg(0, 0, a);
  f.setArg(1, 0, b);
  f.setArg(2, 0, p);

  final lSkip = cc.newLabel();
  final lNamed = code.newNamedLabel('named');
  cc.mov(t, a);
  cc.add(t, b);
  cc.cmp(t, const Imm(10));
  cc.jle(lSkip);
  cc.mov(X86Mem.base(p, size: 4), t);
  cc.movsxd(q, t);
  cc.add(q.as32, const Imm(1));
  cc.bind(lSkip);
  cc.imul(t, b, const Imm(3));
  cc.bind(lNamed);
  cc.ret(t);
  cc.endFunc();
  return _dump(cc, flags);
}

String _x86CompilerVoid() {
  final code = CodeHolder(env: Environment.x64SysV(), baseAddress: 0);
  final cc = X86Compiler(env: code.env, labelManager: code.labelManager);

  cc.addFunc(FuncSignature.build([]));
  final x = cc.newXmm('x');
  final y = cc.newXmmSd('y');
  cc.comment('body');
  cc.setInlineComment('zero x');
  cc.xorps(x, x);
  cc.addsd(y, x);
  cc.align(AlignMode.code, 16);
  cc.ret();
  cc.endFunc();
  return _dump(cc);
}

String _a64CompilerFunc() {
  final code = CodeHolder(env: Environment.aarch64(), baseAddress: 0);
  final cc = A64Compiler(env: code.env, labelManager: code.labelManager);

  final f = cc
      .addFunc(FuncSignature.build([TypeId.int32, TypeId.int32], TypeId.int32));
  final a = cc.newGp32('a');
  final b = cc.newGp32('b');
  final t = cc.newGp32();
  f.setArg(0, 0, a);
  f.setArg(1, 0, b);

  final l0 = cc.newLabel();
  cc.inst(A64InstId.kAdd, [t, a, b]);
  cc.inst(A64InstId.kCmp, [t, const Imm(10)]);
  cc.inst(A64InstId.kB_cond, [A64CondOp(A64Cond.le), ir.LabelOp(l0)],
      type: ir.NodeType.jump);
  cc.inst(A64InstId.kSub, [t, t, const Imm(1)]);
  cc.bind(l0);
  cc.ret(t);
  cc.endFunc();
  return _dump(cc);
}

/// Records what the error handler gets: `<error>|<message>` per error.
final class _RecordingErrorHandler implements ErrorHandler {
  final StringBuffer messages = StringBuffer();

  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) =>
      messages.writeln('${errorAsString(err)}|$message');
}

/// Runs [emit], which fails as upstream returns an error: the port throws
/// (AsmJitException for validation errors, the encoders' errors otherwise).
void _failing(void Function() emit) {
  try {
    emit();
  } on AsmJitException {
    return;
  } on X86EmitError {
    return;
  } on A64EmitError {
    return;
  }
  fail('the instruction did not fail');
}

String _failures(_RecordingErrorHandler eh, StringLogger logger) =>
    '${eh.messages}--- log\n${logger.data()}';

String _x64Failed(bool validate) {
  final logger = StringLogger();
  final eh = _RecordingErrorHandler();
  final code = CodeHolder(env: Environment.x64SysV(), baseAddress: 0)
    ..setLogger(logger);
  final a = X86Assembler(code)..setErrorHandler(eh);
  if (validate) a.diagnosticOptions |= DiagnosticOptions.kValidateAssembler;

  // Without validation upstream encodes the instructions the encoder does
  // not check; the port's encoder, a port of upstream's, does the same.
  void emit(int instId, List<Object> ops) {
    if (validate) {
      _failing(() => a.emit(instId, ops));
    } else {
      a.emit(instId, ops);
    }
  }

  a.emit(X86InstId.kMov, [eax, 1]);
  _failing(() => a.emit(X86InstId.kAdd, [eax, rbx]));
  a.setInlineComment('comment of the failed add');
  _failing(() => a.emit(X86InstId.kAdd, [eax, rbx]));
  a.emit(X86InstId.kAdd, [eax, ebx]);
  a.instOptions = X86EmitOptions.kX86_Lock;
  emit(X86InstId.kAdd, [eax, ebx]);
  emit(X86InstId.kAddss, [xmm0, X86Mem.baseDisp(rax, 0, size: 16)]);
  emit(X86InstId.kAddss, [
    xmm0,
    X86Mem(base: rax, index: rcx, scale: 4, displacement: 16, size: 16)
  ]);
  a.extraReg = k1;
  a.instOptions = X86EmitOptions.kX86_ZMask;
  emit(X86InstId.kVmovd, [xmm0, eax]);
  a.extraReg = k1;
  emit(X86InstId.kVpaddd, [zmm0, zmm1, ymm2]);
  emit(X86InstId.kShl, [eax, ecx]);
  emit(X86InstId.kMov, [eax, const Imm(0x123456789)]);
  a.ret();
  return _failures(eh, logger);
}

String _x86FailedValidate() {
  final logger = StringLogger();
  final eh = _RecordingErrorHandler();
  final code = CodeHolder(env: Environment.x86(), baseAddress: 0)
    ..setLogger(logger);
  final a = X86Assembler(code)
    ..setErrorHandler(eh)
    ..diagnosticOptions = DiagnosticOptions.kValidateAssembler;

  _failing(() => a.emit(X86InstId.kAdd, [eax, rbx]));
  _failing(() => a.emit(X86InstId.kMov, [X86Gp.r32(8), eax]));
  a.ret();
  return _failures(eh, logger);
}

String _x64CompilerFailed() {
  final logger = StringLogger();
  final eh = _RecordingErrorHandler();
  final code = CodeHolder(env: Environment.x64SysV(), baseAddress: 0)
    ..setLogger(logger);
  final cc = X86Compiler(env: code.env, labelManager: code.labelManager)
    ..setErrorHandler(eh)
    ..diagnosticOptions = DiagnosticOptions.kValidateIntermediate;

  final f = cc.addFunc(FuncSignature.build(
      [TypeId.uintPtr, TypeId.int32, TypeId.int32], TypeId.void_));
  final p = cc.newGpPtr('p');
  final a = cc.newGp32('a');
  final b = cc.newGp32();
  final x = cc.newXmm('x');
  final y = cc.newXmmF32x1();
  f.setArg(0, 0, p);
  f.setArg(1, 0, a);
  f.setArg(2, 0, b);

  _failing(
      () => cc.inst(X86InstId.kAddss, [x, X86Mem.baseDisp(p, 0, size: 16)]));
  cc.setInlineComment('compiler comment');
  _failing(() => cc.inst(X86InstId.kAddss, [
        y,
        X86Mem(base: p, index: a.as64, scale: 4, displacement: 4, size: 16)
      ]));
  _failing(() => cc.inst(X86InstId.kShl, [a, b]));
  _failing(() => cc.inst(X86InstId.kAdd, [a, p]));
  cc.inst(X86InstId.kMovd, [x, b]);
  cc.endFunc();
  return _failures(eh, logger);
}

String _a64Failed() {
  final logger = StringLogger();
  final eh = _RecordingErrorHandler();
  final code = CodeHolder(env: Environment.aarch64(), baseAddress: 0)
    ..setLogger(logger);
  final a = A64Assembler(code)
    ..setErrorHandler(eh)
    ..diagnosticOptions = DiagnosticOptions.kValidateAssembler;

  a.emit(A64InstId.kAdd, [w0, w1, w2]);
  _failing(() => a.emit(A64InstId.kAdd, [w0, x1, x2]));
  a.setInlineComment('comment of the failed sub');
  _failing(() => a.emit(A64InstId.kSub, [x0, x1, -1]));
  a.emit(A64InstId.kLdr, [x0, A64Mem.baseOffset(x1, 3)]);
  _failing(() => a.emit(A64InstId.kAdd, [v0.s4, v1.s4, v2.h8]));
  // Fails as STUR, the alternative upstream tries for an offset LDR/STR
  // cannot encode.
  _failing(() => a.emit(
      A64InstId.kStr, [d0, A64Mem.baseOffset(const A64Gp(31, 64), 38408)]));
  a.emit(A64InstId.kRet, [x30]);
  return _failures(eh, logger);
}

void main() {
  final upstream = _upstream();

  group('assembler logs', () {
    test('x64 labels, jumps, align, inline comments', () {
      expect(_x64Labels(FormatFlags.kNone), upstream['x64_labels']);
      expect(_x64Labels(_allFlags), upstream['x64_labels_all']);
    });
    test('x64 embedded data, label deltas, sections, comments', () {
      expect(_x64Data(FormatFlags.kNone), upstream['x64_data']);
      expect(_x64Data(_allFlags), upstream['x64_data_all']);
    });
    test('x64 indentation and padding', () {
      expect(_x64Indent(), upstream['x64_indent']);
    });
    test('a64 labels, branches, align and data', () {
      expect(_a64Labels(FormatFlags.kNone), upstream['a64_labels']);
      expect(_a64Labels(_allFlags), upstream['a64_labels_all']);
    });
  });

  // `EmitterUtils::log_instruction_failed()`: the messages the error handler
  // gets and what is logged around the failed instructions.
  group('failed instructions', () {
    test('x64 assembler (encoder errors)', () {
      expect(_x64Failed(false), upstream['x64_failed']);
    });
    test('x64 assembler with kValidateAssembler', () {
      expect(_x64Failed(true), upstream['x64_failed_validate']);
    });
    test('x86 assembler with kValidateAssembler', () {
      expect(_x86FailedValidate(), upstream['x86_failed_validate']);
    });
    test('x64 compiler with kValidateIntermediate', () {
      expect(_x64CompilerFailed(), upstream['x64_compiler_failed']);
    });
    test('a64 assembler', () {
      expect(_a64Failed(), upstream['a64_failed']);
    });
  });

  // The port's Compiler builds the nodes as upstream: the `.text` section
  // node first, then the function node (upstream registers the exit label
  // first, so the function label is L1 and the exit label L0).
  group('compiler node dumps', () {
    test('x86 function', () {
      expect(
          _x86CompilerFunc(FormatFlags.kNone), upstream['x86_compiler_func']!);
      expect(_x86CompilerFunc(FormatFlags.kRegType),
          upstream['x86_compiler_func_regtype']!);
    });
    test('x86 void function', () {
      expect(_x86CompilerVoid(), upstream['x86_compiler_void']!);
    });
    test('a64 function', () {
      expect(_a64CompilerFunc(), upstream['a64_compiler_func']!);
    });

    // A stack area is the home of its virtual register: `[&name]`, as in
    // upstream's listing of the SSE2 `swizzlevU8` (tool/upstream_ujit,
    // `x86_dump` sse2:128), which goes through `tmp_stack`.
    test('x86 UniCompiler tmp_stack (reg home)', () {
      final code = CodeHolder(env: Environment.x64SysV());
      final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
      final uc = UniCompiler(cc,
          features: CpuFeatures()
            ..addAll(const [X86Feature.kSSE, X86Feature.kSSE2]));
      uc.addFunc(FuncSignature.build([TypeId.intPtr], TypeId.void_));
      uc.emit3v(
          UniOpVVV.swizzlevU8, uc.newVec('d'), uc.newVec('a'), uc.newVec('b'));
      final sb = StringBuffer();
      for (BaseNode? node = cc.nodes.first; node != null; node = node.next) {
        if (node is InstNode) {
          Formatter.formatNode(sb, FormatOptions(), cc, node);
          sb.write('\n');
        }
      }
      final lines = '$sb'.split('\n');
      expect(
          lines,
          containsAllInOrder([
            'mov byte ptr [&tmp_stack+16], 0',
            'movzx @acc, byte ptr [&tmp_stack+32]',
            'movzx @idx, byte ptr [&tmp_stack+33]',
            'movzx @acc, byte ptr [&tmp_stack+@acc]',
            'mov @acc, byte ptr [&tmp_stack+@idx]',
            'movd d, @acc',
          ]));
      expect(lines.where((l) => l.contains('[tmp_stack')), isEmpty);
    });
  });
}
