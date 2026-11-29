/// Logging helpers of the assemblers.
///
/// Port of the logging part of asmjit/core/emitterutils.cpp
/// (`EmitterUtils::finish_formatted_line()`, `log_label_bound()`,
/// `log_instruction_emitted()` and `log_instruction_failed()`).
library;

import 'assembler.dart';
import 'emitter.dart';
import 'error.dart';
import 'formatter.dart';
import 'logger.dart';

/// `EmitterUtils`.
abstract final class EmitterUtils {
  /// Finishes a logged line (`finish_formatted_line()`): pads it and appends
  /// the machine code [binData] (when not null; its last [offsetSize] bytes
  /// before the [immSize] bytes of the immediate are shown as `..`, they are
  /// patched later) and the [comment], then '\n'.
  ///
  /// A null [binData] is upstream's `bin_size == SIZE_MAX` (no machine code
  /// column); an empty one is a machine code column without data.
  static void finishFormattedLine(StringBuffer sb, FormatOptions formatOptions,
      List<int>? binData, int offsetSize, int immSize, String? comment) {
    final binSize = binData?.length ?? 0;
    final commentSize = comment?.length ?? 0;

    if ((binData != null && binSize != 0) || commentSize != 0) {
      var sep = ';';
      var padding = Formatter.paddingFromOptions(
          formatOptions, FormatPaddingGroup.regularLine);

      for (var i = binData == null ? 1 : 0; i < 2; i++) {
        padEnd(sb, padding);

        if (sep.isNotEmpty) {
          sb.write(sep);
          sb.write(' ');
        }

        // Append binary data or comment.
        if (i == 0) {
          final data = binData!;
          appendHex(sb, data.sublist(0, binSize - offsetSize - immSize));
          sb.write('.' * (offsetSize * 2));
          appendHex(sb, data.sublist(binSize - immSize));
          if (commentSize == 0) break;
        } else {
          sb.write(comment);
        }

        sep = '|';
        padding += Formatter.paddingFromOptions(
            formatOptions, FormatPaddingGroup.machineCode);
      }
    }

    sb.write('\n');
  }

  /// Logs a label bound by [self] (`log_label_bound()`).
  static void logLabelBound(BaseAssembler self, int labelId) {
    final logger = self.logger!;

    final sb = StringBuffer();
    final hasMachineCode = logger.hasFlag(FormatFlags.kMachineCode);

    sb.write(' ' * logger.indentation(FormatIndentationGroup.label));
    Formatter.formatLabel(sb, logger.flags, self, labelId);
    sb.write(':');
    finishFormattedLine(sb, logger.options, hasMachineCode ? const [] : null, 0,
        0, self.inlineComment);
    logger.logBuffer(sb);
  }

  /// Logs an instruction emitted by [self] (`log_instruction_emitted()`):
  /// [format] appends the formatted instruction (`format_instruction()` of
  /// the architecture), [machineCode] are the bytes it emitted, [relSize]
  /// the size of a displacement patched later and [immSize] the size of the
  /// immediate that follows it.
  static void logInstructionEmitted(
      BaseAssembler self,
      void Function(StringBuffer sb, int formatFlags) format,
      List<int> machineCode,
      int relSize,
      int immSize) {
    final Logger logger = self.logger!;

    final sb = StringBuffer();
    final formatFlags = logger.flags;

    sb.write(' ' * logger.indentation(FormatIndentationGroup.code));
    format(sb, formatFlags);

    if ((formatFlags & FormatFlags.kMachineCode) != 0) {
      finishFormattedLine(sb, logger.options, machineCode, relSize, immSize,
          self.inlineComment);
    } else {
      finishFormattedLine(sb, logger.options, null, 0, 0, self.inlineComment);
    }
    logger.logBuffer(sb);
  }

  /// The message of a failed instruction (`log_instruction_failed()`): the
  /// error name, the instruction appended by [format] with
  /// [FormatFlags.kRegType] and the [inlineComment] (`" ; " comment`).
  static String instructionFailedMessage(
      AsmJitError err,
      void Function(StringBuffer sb, int formatFlags) format,
      String? inlineComment) {
    final sb = StringBuffer();
    sb.write(errorAsString(err));
    sb.write(': ');

    // Upstream ignores the result of `format_instruction()`: what was
    // formatted before an error stays in the message.
    try {
      format(sb, FormatFlags.kRegType);
    } on Object {
      // Keep the partially formatted instruction.
    }

    if (inlineComment != null) {
      sb.write(' ; ');
      sb.write(inlineComment);
    }
    return sb.toString();
  }

  /// Reports an instruction [self] failed to emit (`log_instruction_failed()`):
  /// formats the message ([instructionFailedMessage]), resets the state of
  /// [self] (`reset_state()`) and reports [err] with the message to the
  /// error handler (`report_error()`). Returns the message; the caller
  /// throws (upstream returns the error).
  static String logInstructionFailed(BaseEmitter self, AsmJitError err,
      void Function(StringBuffer sb, int formatFlags) format) {
    final message = instructionFailedMessage(err, format, self.inlineComment);
    self.resetState();
    self.reportError(err, message);
    return message;
  }
}
