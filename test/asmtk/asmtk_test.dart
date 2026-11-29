// Tests of the asmtk port beyond the upstream test programs: the tokens of
// AsmTokenizer against upstream's (test/data/asmtk_tokens.txt, recorded by
// tool/upstream_asmtk), multi-line sources (labels, local labels) and the
// API of the port. The expected results of the sources are what upstream
// asmtk gives for them. The code is only encoded (never run), so the x86-64
// sources use an x64 environment on any host.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/asmtk.dart';
import 'package:test/test.dart';

String _hex(List<int> bytes) => [
      for (final b in bytes) b.toRadixString(16).padLeft(2, '0')
    ].join().toUpperCase();

/// The tokens of [text] as tool/upstream_asmtk prints them.
String _tokens(String text, int flags) {
  final input = utf8.encode(text);
  final tokenizer = AsmTokenizer()..setInput(input);
  final out = <String>[];
  for (;;) {
    final token = AsmToken()..reset();
    final type = tokenizer.next(token, flags);
    final value = (BigInt.from(token.u64Value).toUnsigned(64))
        .toRadixString(16)
        .toUpperCase();
    out.add('${type.index}:${token.data}:${token.data + token.size}:$value');
    if (type == AsmTokenType.kEnd || type == AsmTokenType.kInvalid) break;
  }
  return out.join(' ');
}

(AsmJitError, String) _parse(String source, {Environment? env}) {
  final code = CodeHolder(env: env ?? Environment.x64SysV());
  final err = AsmParser(X86Assembler(code)).parse(source);
  return (err, _hex(code.text.buffer.bytes));
}

void main() {
  group('AsmTokenizer', () {
    final lines = [
      for (final l in File('test/data/asmtk_tokens.txt').readAsLinesSync())
        if (!l.startsWith('#')) l
    ];

    test('tokens of upstream', () {
      final errors = <String>[];
      for (final l in lines) {
        // The text can contain tabs; the two token lists follow it.
        final t2 = l.lastIndexOf('\t');
        final t1 = l.lastIndexOf('\t', t2 - 1);
        final text = l.substring(0, t1);
        final plain = _tokens(text, ParseFlags.kNone);
        final symbols =
            _tokens(text, ParseFlags.kParseSymbol | ParseFlags.kIncludeDashes);
        if (plain != l.substring(t1 + 1, t2)) {
          errors.add('$text: got $plain, want ${l.substring(t1 + 1, t2)}');
        }
        if (symbols != l.substring(t2 + 1)) {
          errors.add('$text: got $symbols, want ${l.substring(t2 + 1)}');
        }
      }
      expect(lines, isNotEmpty);
      expect(errors, isEmpty, reason: errors.take(20).join('\n'));
    });

    test('token accessors', () {
      final tokenizer = AsmTokenizer()..setInput(utf8.encode('mov 0x1234'));
      final token = AsmToken();
      expect(tokenizer.next(token), AsmTokenType.kSym);
      expect(token.text, 'mov');
      expect(token.isChars('mov'), isTrue);
      expect(token.isChars('mo'), isFalse);
      expect(token.dataAt(1), 0x6F);
      tokenizer.putBack(token);
      expect(tokenizer.next(token), AsmTokenType.kSym);
      expect(tokenizer.next(token), AsmTokenType.kU64);
      expect(token.u64Value, 0x1234);
      expect(token.valueBytes, [0x34, 0x12, 0, 0, 0, 0, 0, 0]);
      expect(tokenizer.next(token), AsmTokenType.kEnd);
    });

    test('a 64-bit value above 2^63', () {
      final tokenizer = AsmTokenizer()
        ..setInput(utf8.encode('0xFFFFFFFFFFFFFFFE'));
      final token = AsmToken();
      expect(tokenizer.next(token), AsmTokenType.kU64);
      expect(token.u64Value, -2);
      expect(
          token.valueBytes, [0xFE, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
    });
  });

  group('WordParser', () {
    test('compares up to 4 characters in the low 32 bits', () {
      final s = utf8.encode('DWORD');
      final w = WordParser();
      for (var i = 0; i < 5; i++) {
        w.addLowercasedChar(s, 0, i);
      }
      expect(w.test('dword'), isTrue);
      expect(w.test('dwor'), isTrue);
      expect(w.test('dwo'), isFalse);
      w.reset();
      w.addChar(s, 0, 0);
      expect(w.test('D'), isTrue);
    });
  });

  group('StrToD', () {
    test('converts the C locale syntax', () {
      final s = StrToD();
      expect(s.isOk, isTrue);
      expect(s.conv('1.5e3x'), (1500.0, 5));
      expect(s.conv('  -0.25'), (-0.25, 7));
      expect(s.conv('0x1.8p1'), (3.0, 7));
      expect(s.conv('inf').$1, double.infinity);
      expect(s.conv('nan').$1.isNaN, isTrue);
      expect(s.conv('x'), (0.0, 0));
    });
  });

  group('AsmParser', () {
    test('labels across lines', () {
      expect(
          _parse('start:\n  mov eax, 0\nloop:\n  inc eax\n  cmp eax, 10\n'
              '  jl loop\n  jmp done\n  nop\ndone:\n  ret\n'),
          (AsmJitError.ok, 'B800000000FFC083F80A7CF9E90100000090C3'));
    });

    test('local labels belong to the last global label', () {
      final code = CodeHolder(env: Environment.x64SysV());
      final parser = AsmParser(X86Assembler(code));
      expect(parser.parse('a:\n.l: jmp .l\nb:\n.l: jmp .l\njmp a.l\njmp b.l\n'),
          AsmJitError.ok);
      expect(_hex(code.text.buffer.bytes), 'EBFEEBFEEBFAEBFA');
      final a = code.labelIdByName('a');
      final b = code.labelIdByName('b');
      expect(code.labelIdByName('l', a), isNot(Globals.kInvalidId));
      expect(code.labelIdByName('l', b), isNot(Globals.kInvalidId));
      expect(code.labelIdByName('l'), Globals.kInvalidId);
      expect(code.labelEntryOf(Label(code.labelIdByName('l', a))).labelType,
          LabelType.local);
    });

    test('a local label needs a global label', () {
      expect(_parse('.l: nop').$1, AsmJitError.invalidParentLabel);
    });

    test('a label bound twice', () {
      expect(_parse('a:\na:').$1, AsmJitError.labelAlreadyBound);
    });

    test('the logged local label has its parent', () {
      final code = CodeHolder(env: Environment.x64SysV());
      final logger = StringLogger();
      code.setLogger(logger);
      expect(AsmParser(X86Assembler(code)).parse('f:\n.l: jmp .l'),
          AsmJitError.ok);
      expect(logger.data(), 'f:\nf.l:\nshort jmp f.l\n');
    });

    test('current command offset and end of input', () {
      final code = CodeHolder(env: Environment.x64SysV());
      final parser = AsmParser(X86Assembler(code));
      expect(parser.setInput('nop\n  foo eax\n'), isFalse);
      expect(parser.parseCommand(), AsmJitError.ok);
      expect(parser.isEndOfInput, isFalse);
      expect(parser.parseCommand(), AsmJitError.invalidInstruction);
      expect(parser.currentCommandOffset, 6);
      expect(parser.setInput(''), isTrue);
    });

    test('parses bytes', () {
      final code = CodeHolder(env: Environment.x64SysV());
      final parser = AsmParser(X86Assembler(code));
      final bytes = Uint8List.fromList(utf8.encode('nop\nret'));
      expect(parser.parseBytes(bytes, 3), AsmJitError.ok);
      expect(_hex(code.text.buffer.bytes), '90');
      expect(parser.input, bytes);
    });

    // Upstream's `parse_command()` leaves the operands of `ins` and `outs`
    // uninitialized for the string aliases without operands (`insb`,
    // `outsd`...): `Operand_ operands[6]` has no constructor and
    // `x86_fixup_instruction()` sets count to 2 without writing them, so
    // upstream validates and encodes stack garbage (logging the operand
    // types upstream sees: 7 and 0 for `outsb` after other commands, which
    // fails with InvalidState). The port's operands start none, which
    // validates and fails to encode with InvalidInstruction.
    test('string aliases of ins and outs without operands', () {
      for (final text in ['insb', 'insw', 'insd', 'outsb', 'outsw', 'outsd']) {
        expect(_parse(text).$1, AsmJitError.invalidInstruction, reason: text);
      }
      expect(_parse('insb', env: Environment.x86()).$1,
          AsmJitError.invalidInstruction);
    });
  });

  group('InstAPI.stringToInstId', () {
    test('names and aliases', () {
      expect(InstAPI.stringToInstId(Arch.x64, 'mov'), X86InstId.kMov);
      expect(InstAPI.stringToInstId(Arch.x86, 'sal'), X86InstId.kShl);
      expect(InstAPI.stringToInstId(Arch.x64, 'wait'), X86InstId.kFwait);
      expect(InstAPI.stringToInstId(Arch.x64, 'jae'), X86InstId.kJnb);
      expect(InstAPI.stringToInstId(Arch.x64, 'cmova'), X86InstId.kCmovnbe);
      expect(InstAPI.stringToInstId(Arch.x64, 'setpe'), X86InstId.kSetp);
      // Not upstream instructions or aliases.
      expect(InstAPI.stringToInstId(Arch.x64, 'MOV'), InstAPI.kIdNone);
      expect(InstAPI.stringToInstId(Arch.x64, 'ccmpb'), InstAPI.kIdNone);
      expect(InstAPI.stringToInstId(Arch.x64, 'ccmpnae'), InstAPI.kIdNone);
      expect(InstAPI.stringToInstId(Arch.x64, ''), InstAPI.kIdNone);
    });
  });

  group('assembleString', () {
    test('assembles code', () {
      final code =
          assembleString('mov rax, 42\nret\n', env: Environment.x64SysV());
      expect(_hex(code.text.buffer.bytes), '48C7C02A000000C3');
    });

    test('throws the parse error', () {
      expect(
          () => assembleString('foo', env: Environment.x64SysV()),
          throwsA(isA<AsmJitException>()
              .having((e) => e.code, 'code', AsmJitError.invalidInstruction)));
    });
  });
}
