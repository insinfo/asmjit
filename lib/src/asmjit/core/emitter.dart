/// AsmJit Emitter Infrastructure
///
/// Minimal stubs required by Blend2D pipeline integration.

import 'code_holder.dart';
import 'error.dart';
import 'logger.dart';

/// `DiagnosticOptions` (asmjit/core/emitter.h).
class DiagnosticOptions {
  static const int kNone = 0;

  /// Perform strict validation in the architecture assemblers' `emit()`
  /// (`InstAPI.validate()` before the instruction is encoded).
  static const int kValidateAssembler = 0x00000001;

  /// Perform strict validation in the compilers' `emit()` (the instruction
  /// is validated before it is added to the node list).
  static const int kValidateIntermediate = 0x00000002;

  static const int kRAAnnotate = 0x00000080;
  static const int kRADebugCFG = 0x00000100;
  static const int kRADebugLiveness = 0x00000200;
  static const int kRADebugAssignment = 0x00000400;
  static const int kRADebugUnreachable = 0x00000800;
  static const int kRADebugAll = 0x0000FF00;
}

/// Encoding options used by assemblers/compilers.
class EncodingOptions {
  static const int kNone = 0;
  static const int kOptimizeForSize = 1 << 0;
  static const int kOptimizedAlign = 1 << 1;
}

/// Error handler interface.
abstract class ErrorHandler {
  void handleError(AsmJitError err, String message, BaseEmitter? origin);
}

/// Base emitter class (assembler or compiler).
class BaseEmitter {
  final CodeHolder code;
  ErrorHandler? errorHandler;

  /// The logger set by [setLogger] (`EmitterFlags::kOwnLogger`), or null.
  Logger? _ownLogger;

  int encodingOptions = EncodingOptions.kNone;
  int diagnosticOptions = DiagnosticOptions.kNone;

  /// Number of instructions emitted.
  int instructionCount = 0;

  BaseEmitter(this.code);

  /// The logger of this emitter (`logger()`): its own logger, or the
  /// logger of [code].
  Logger? get logger => _ownLogger ?? code.logger;

  /// Whether the emitter has a logger (`has_logger()`).
  bool get hasLogger => logger != null;

  /// Whether the emitter has its own logger (`has_own_logger()`).
  bool get hasOwnLogger => _ownLogger != null;

  /// Sets the logger of this emitter (`set_logger()`); null resets it to the
  /// logger of [code].
  void setLogger(Logger? logger) {
    _ownLogger = logger;
  }

  /// Resets the logger to the one of [code] (`reset_logger()`).
  void resetLogger() => setLogger(null);

  /// Inline comment of the next instruction or label (`inline_comment()`),
  /// appended to its logged line; reset after every instruction and label.
  String? inlineComment;

  /// Sets the inline comment of the next instruction or label
  /// (`set_inline_comment()`).
  void setInlineComment(String? s) => inlineComment = s;

  /// Resets the inline comment (`reset_inline_comment()`).
  void resetInlineComment() => inlineComment = null;

  /// Resets the state of the next instruction (`reset_state()`): its
  /// options, extra register and inline comment. The architecture
  /// assemblers also reset their instruction options and extra register.
  void resetState() => resetInlineComment();

  /// Sets an error handler.
  void setErrorHandler(ErrorHandler handler) {
    errorHandler = handler;
  }

  /// Logs [message] as is if a logger is attached (`logger()->log()`).
  void log(String message) {
    logger?.log(message);
  }

  /// Reports an error to the handler (if any), as `report_error()`; the
  /// message defaults to `DebugUtils::error_as_string()` of [err].
  void reportError(AsmJitError err, [String? message]) {
    errorHandler?.handleError(err, message ?? errorAsString(err), this);
  }
}
