/// AsmTk - Assembler toolkit based on AsmJit.
///
/// Port of asmtk (asmtk/asmtk.h): [AsmParser] parses x86/x86-64 assembly
/// text and emits it to an [X86Assembler]; [AsmTokenizer] splits the text
/// into tokens. Upstream's elfdefs.h (ELF constants, not used by the parser)
/// is not ported.
library;

import 'package:asmjit/asmjit.dart';

import 'asmparser.dart';

export 'asmparser.dart';
export 'asmtokenizer.dart';
export 'parserutils.dart' show WordParser;
export 'strtod.dart';

/// Parses [source] into a new [CodeHolder] for [env] (the host by default)
/// with an [AsmParser] and an [X86Assembler] (a convenience of the port).
///
/// Throws [AsmJitException] with the error of [AsmParser.parse] and the
/// offset of the command that failed.
CodeHolder assembleString(String source, {Environment? env}) {
  final code = CodeHolder(env: env);
  final parser = AsmParser(X86Assembler(code));
  final err = parser.parse(source);
  if (err != AsmJitError.ok) {
    throw AsmJitException(
        err, 'asmtk: ${err.name} at offset ${parser.currentCommandOffset}');
  }
  return code;
}
