// Port of asmtk's test/asmtk_test_x86handler.cpp: an unknown symbol handler
// turns `TestA` into a register and `TestB` into an immediate. The output
// (the handler's prints and the log of the assembler) must be the one of
// upstream, recorded in test/data/asmtk_x86handler.txt by
// tool/upstream_asmtk. The code is x86-64 and only encoded, so it uses an
// x64 environment on any host.
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/asmtk.dart';
import 'package:test/test.dart';

/// `FileLogger(stdout)`: the output of the test goes to [out].
final class _OutLogger extends Logger {
  final StringBuffer out;
  _OutLogger(this.out);

  @override
  void logRaw(String data) => out.write(data);
}

/// `printf("%p")` of the handler data, as on the host the golden was
/// recorded on (macOS prints a null pointer as `0x0`).
String _pointer(Object? data) => data == null ? '0x0' : '$data';

String _run() {
  final out = StringBuffer();

  AsmJitError unknownSymbolHandler(
      AsmParser parser, AsmOperand dst, String name) {
    final data = parser.unknownSymbolHandlerData;

    out.write("SymbolHandler called on symbol '$name' "
        '(data ${_pointer(data)})\n');

    if (name == 'TestA') {
      dst.value = rcx;
      return AsmJitError.ok;
    }

    if (name == 'TestB') {
      dst.value = const Imm(0x4000);
      return AsmJitError.ok;
    }

    // Dst is initially an empty operand (none), if it's not changed AsmTK
    // will create label for it by default. Don't return error in any case
    // as that will terminate the parsing and return immediately.
    return AsmJitError.ok;
  }

  // Initialize Environment with X64 architecture.
  final environment = Environment.x64SysV();
  const baseAddress = 0x1000;

  final logger = _OutLogger(out)..addFlags(FormatFlags.kMachineCode);

  // Initialize CodeHolder.
  final code = CodeHolder(env: environment, baseAddress: baseAddress);

  code.setLogger(logger);
  final a = X86Assembler(code);

  final parser = AsmParser(a);
  parser.setUnknownSymbolHandler(unknownSymbolHandler);

  final err = parser.parse('mov rax, TestA\ncall TestB\n');
  if (err != AsmJitError.ok) {
    out.write('[FAILURE] AsmParser.parse(): ${err.name}\n');
  } else {
    out.write('[SUCCESS]\n');
  }
  return '$out';
}

void main() {
  test('upstream asmtk_test_x86handler output', () {
    expect(_run(), File('test/data/asmtk_x86handler.txt').readAsStringSync());
  });

  test('a symbol the handler leaves alone becomes a label', () {
    final code = CodeHolder(env: Environment.x64SysV());
    final parser = AsmParser(X86Assembler(code));
    final names = <String>[];
    parser.setUnknownSymbolHandler((p, dst, name) {
      names.add(name);
      return AsmJitError.ok;
    }, 'data');
    expect(parser.unknownSymbolHandlerData, 'data');
    expect(parser.parse('jmp Other'), AsmJitError.ok);
    expect(names, ['Other']);
    expect(code.labelIdByName('Other'), isNot(Globals.kInvalidId));
  });

  test('an error of the handler terminates the parsing', () {
    final code = CodeHolder(env: Environment.x64SysV());
    final parser = AsmParser(X86Assembler(code));
    parser.setUnknownSymbolHandler((p, dst, name) => AsmJitError.invalidState);
    expect(parser.parse('jmp Other\nnop'), AsmJitError.invalidState);
    expect(code.text.buffer.bytes, isEmpty);
    parser.resetUnknownSymbolHandler();
    expect(parser.unknownSymbolHandler, isNull);
  });
}
