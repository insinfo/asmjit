/// Logging helpers of the assemblers.
///
/// Port of the logging part of asmjit/core/emitterutils.cpp
/// (`EmitterUtils::finish_formatted_line()`, `log_label_bound()` and
/// `log_instruction_emitted()`).
library;

import 'assembler.dart';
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
}
