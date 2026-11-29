// Port of asmtk's test/asmtk_test_x86cmd.cpp, a command-line instruction
// encoder: it reads lines from the standard input, parses each of them into
// the same code and prints the machine code of each instruction ('.print'
// dumps the whole code, '.clear' starts again, '.exit' stops).
//
// The test feeds test/data/asmtk_x86cmd_session.txt to the port and compares
// what it prints with what upstream prints for the same session and
// arguments (test/data/asmtk_x86cmd_{x64,x86}.txt, recorded by
// tool/upstream_asmtk). The code is only encoded, so it runs on any host.
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/asmtk.dart';
import 'package:test/test.dart';

/// The names of upstream's `Error` values, by value (asmjit/core/globals.h):
/// what the program prints as the number of an error. The port's
/// [AsmJitError] lists them in another order (and has a few others).
const _kUpstreamErrors = [
  'Ok', 'OutOfMemory', 'InvalidArgument', 'InvalidState', 'InvalidArch', //
  'NotInitialized', 'AlreadyInitialized', 'FeatureNotEnabled',
  'TooManyHandles', 'TooLarge', 'NoCodeGenerated', 'InvalidDirective',
  'InvalidLabel', 'TooManyLabels', 'LabelAlreadyBound',
  'LabelAlreadyDefined', 'LabelNameTooLong', 'InvalidLabelName',
  'InvalidParentLabel', 'InvalidSection', 'TooManySections',
  'InvalidSectionName', 'TooManyRelocations', 'InvalidRelocEntry',
  'RelocOffsetOutOfRange', 'InvalidAssignment', 'InvalidInstruction',
  'InvalidRegType', 'InvalidRegGroup', 'InvalidPhysId', 'InvalidVirtId',
  'InvalidElementIndex', 'InvalidPrefixCombination', 'InvalidLockPrefix',
  'InvalidXAcquirePrefix', 'InvalidXReleasePrefix', 'InvalidRepPrefix',
  'InvalidRexPrefix', 'InvalidExtraReg', 'InvalidKMaskUse',
  'InvalidKZeroUse', 'InvalidBroadcast', 'InvalidEROrSAE', 'InvalidAddress',
  'InvalidAddressIndex', 'InvalidAddressScale', 'InvalidAddress64Bit',
  'InvalidAddress64BitZeroExtension', 'InvalidDisplacement',
  'InvalidSegment', 'InvalidImmediate', 'InvalidOperandSize',
  'AmbiguousOperandSize', 'OperandSizeMismatch', 'InvalidOption',
  'OptionAlreadyDefined', 'InvalidTypeId', 'InvalidUseOfGpbHi',
  'InvalidUseOfGpq', 'InvalidUseOfF80', 'NotConsecutiveRegs',
  'ConsecutiveRegsAllocation', 'IllegalVirtReg', 'TooManyVirtRegs',
  'NoMorePhysRegs', 'OverlappedRegs', 'OverlappingStackRegWithRegArg',
  'ExpressionLabelNotBound', 'ExpressionOverflow',
  'FailedToOpenAnonymousMemory', 'FailedToOpenFile', 'ProtectionFailure',
];

/// `hexToU64()`.
int? _hexToU64(String src) {
  var val = 0;
  for (final c in src.codeUnits) {
    int d;
    if (c >= 0x30 && c <= 0x39) {
      d = c - 0x30;
    } else if (c >= 0x61 && c <= 0x66) {
      d = c - 0x61 + 10;
    } else if (c >= 0x41 && c <= 0x46) {
      d = c - 0x41 + 10;
    } else {
      return null;
    }
    val = (val << 4) | d;
  }
  return val;
}

/// `dumpCode()`.
void _dumpCode(StringSink out, List<int> buf) {
  const kCharsPerLine = 39;

  var i = 0;
  while (i < buf.length) {
    final end =
        i + (buf.length - i < kCharsPerLine ? buf.length - i : kCharsPerLine);
    final hex = StringBuffer();
    while (i < end) {
      hex.write(buf[i].toRadixString(16).padLeft(2, '0').toUpperCase());
      i++;
    }
    out.writeln(hex);
  }
}

/// `isSpace()`.
bool _isSpace(int c) => c == 0x20 || c == 0x0D || c == 0x0A || c == 0x09;

/// `isCommand()`.
bool _isCommand(String str, String cmd) {
  var start = 0;
  var end = str.length;
  while (start < end && _isSpace(str.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isSpace(str.codeUnitAt(end - 1))) {
    end--;
  }
  return str.substring(start, end) == cmd;
}

/// `CmdLine::value_of()`.
String? _valueOf(List<String> argv, String key) {
  for (final arg in argv) {
    if (arg.startsWith(key)) {
      if (arg.length > key.length && arg[key.length] == '=') {
        return arg.substring(key.length + 1);
      }
      return arg.substring(key.length);
    }
  }
  return null;
}

/// `main()` of asmtk_test_x86cmd with the arguments [argv] (without the
/// program name) and the standard input [input]; prints to [out] and
/// returns the exit code.
int x86cmd(List<String> argv, List<String> input, StringSink out) {
  var archArg = _valueOf(argv, '--arch');
  final baseArg = _valueOf(argv, '--base');

  final host = Environment.host();
  var arch = host.arch;
  int? baseAddress;

  if (archArg != null) {
    if (archArg == 'x86') {
      arch = Arch.x86;
    } else if (archArg == 'x64') {
      arch = Arch.x64;
    } else {
      out.writeln('Invalid --arch parameter');
      return 1;
    }
  } else {
    archArg = arch == Arch.x86 ? 'x86' : 'x64';
  }

  if (baseArg != null) {
    final size = baseArg.length;
    final maxSize = host.arch == Arch.x64 ? 16 : 8;

    if (size == 0 || size > maxSize || _hexToU64(baseArg) == null) {
      out.writeln('Invalid --base parameter');
      return 1;
    }
    baseAddress = _hexToU64(baseArg);
  }

  out
    ..writeln('===============================================================')
    ..writeln('AsmTk [Assembler toolkit based on AsmJit]')
    ..writeln('  - A simple command-line based instruction encoder')
    ..writeln('  - Architecture=$archArg [select by --arch=x86|x64]')
    ..writeln('  - Base-Address=$baseArg [select by --base=hex]')
    ..writeln('---------------------------------------------------------------')
    ..writeln('Input:')
    ..writeln('  - Enter instruction and its operands to be encoded.')
    ..writeln("  - Enter '.clear' to clear everything.")
    ..writeln("  - Enter '.print' to print the current code.")
    ..writeln("  - Enter '.exit' (or Ctrl+D) to exit.")
    ..writeln(
        '===============================================================');

  final environment =
      arch == Arch.x86 ? Environment.x86() : Environment.x64SysV();

  final logger = StringLogger()..addFlags(FormatFlags.kMachineCode);

  late CodeHolder code;
  late AsmParser p;

  // `code.init()`, `code.set_logger()` and the attached assembler. Upstream
  // re-attaches the same assembler and parser to the code on '.clear'; the
  // port's assembler cannot be re-attached, so '.clear' makes a new one and
  // a new parser.
  void init() {
    code = CodeHolder(env: environment, baseAddress: baseAddress);
    code.setLogger(logger);
    p = AsmParser(X86Assembler(code));
  }

  init();

  for (var line in input) {
    if (line.endsWith('\n')) line = line.substring(0, line.length - 1);

    if (line.isEmpty) continue;

    if (_isCommand(line, '.exit')) break;

    if (_isCommand(line, '.clear')) {
      // Detaches everything.
      init();
      continue;
    }

    if (_isCommand(line, '.print')) {
      _dumpCode(out, code.text.buffer.bytes);
      continue;
    }

    logger.clear();
    final err = p.parse(line);

    if (err == AsmJitError.ok) {
      final log = logger.data();
      final size = log.length;
      var i = 0;

      // Skip the instruction part, and keep only the comment part.
      for (; i < size; i++) {
        if (log[i] == ';') {
          i += 2;
          break;
        }
      }

      if (i < size) out.write(log.substring(i));
    } else {
      final name =
          err.name.substring(0, 1).toUpperCase() + err.name.substring(1);
      final value = _kUpstreamErrors.indexOf(name);
      final hex = value.toRadixString(16).toUpperCase().padLeft(8, '0');
      out.writeln('ERROR: 0x$hex: $name');
    }
  }

  return 0;
}

void main() {
  final session = File('test/data/asmtk_x86cmd_session.txt').readAsLinesSync();

  for (final arch in ['x64', 'x86']) {
    test('upstream asmtk_test_x86cmd session ($arch)', () {
      final out = StringBuffer();
      expect(x86cmd(['--arch=$arch', '--base=1000'], session, out), 0);
      expect(
          '$out', File('test/data/asmtk_x86cmd_$arch.txt').readAsStringSync());
    });
  }

  test('invalid arguments', () {
    final out = StringBuffer();
    expect(x86cmd(['--arch=arm'], const [], out), 1);
    expect(x86cmd(['--arch=x64', '--base=xyz'], const [], out), 1);
    expect('$out', 'Invalid --arch parameter\nInvalid --base parameter\n');
  });
}
