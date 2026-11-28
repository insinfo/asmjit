// Logs of assembler sequences (labels, jumps, align, embedded data,
// sections, comments, indentation) and Compiler node dumps
// (`Formatter.formatNodeList()`) compared with what upstream asmjit prints
// for the same sequences: test/data/asmjit_formatter_logs.txt is the output
// of tool/upstream_formatter/emitter_logs.cpp (see build.sh there).
import 'dart:convert';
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

/// [upstream] laid out as the port's Compiler builds the same function. The
/// formatted nodes are the same, but the port's Compiler
/// - has no `.section .text` node at the start (upstream `BaseBuilder`
///   adds one when attached),
/// - adds an entry block label right after the function node, and
/// - allocates the labels in another order (upstream: exit label L0,
///   function label L1, then the user's labels; the port: function label L0,
///   entry block L1, exit label L2, then the user's labels),
/// so the section line is dropped, the label ids of upstream are renamed by
/// [labels] and the [entry] label line is inserted after the function line.
String _portLayout(String upstream, Map<int, int> labels, String entry) {
  final out = StringBuffer();
  for (final line in const LineSplitter().convert(upstream)) {
    if (line == '.section .text') continue;
    final renamed = line.replaceAllMapped(
        RegExp(r'\bL(\d+)\b'), (m) => 'L${labels[int.parse(m[1]!)]}');
    out.writeln(renamed);
    if (line.contains(' Func(')) out.writeln('$entry:');
  }
  return out.toString();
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
  cc.ret([t]);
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
  cc.xorps(x, x);
  // Upstream `set_inline_comment()` before the instruction.
  cc.cursor!.setComment('zero x');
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
  cc.ret([t]);
  cc.endFunc();
  return _dump(cc);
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

  group('compiler node dumps', () {
    const labels = {1: 0, 0: 2, 2: 3};
    test('x86 function', () {
      expect(_x86CompilerFunc(FormatFlags.kNone),
          _portLayout(upstream['x86_compiler_func']!, labels, 'L1'));
      expect(_x86CompilerFunc(FormatFlags.kRegType),
          _portLayout(upstream['x86_compiler_func_regtype']!, labels, 'L1'));
    });
    test('x86 void function', () {
      expect(_x86CompilerVoid(),
          _portLayout(upstream['x86_compiler_void']!, labels, 'L1'));
    });
    test('a64 function', () {
      expect(_a64CompilerFunc(),
          _portLayout(upstream['a64_compiler_func']!, labels, 'L1'));
    });
  });
}
