/// AsmJit Logger
///
/// Port of asmjit/core/logger.h / logger.cpp: [Logger] (the logging
/// interface with its [FormatOptions]), [FileLogger] and [StringLogger].
///
/// Emitters log through the logger of their [CodeHolder] (or their own, see
/// `BaseEmitter.setLogger()`): the x86 and AArch64 assemblers log every
/// emitted instruction, bound label, alignment and embedded data, formatted
/// by `Formatter` (formatter.dart).
library;

import 'dart:io';

import 'formatter.dart';

/// Logging interface (`Logger`) with formatting options.
///
/// The base implementation discards everything (it would sink to
/// `/dev/null`); subclasses override [logRaw].
class Logger {
  /// Format options (`_options`).
  FormatOptions options = FormatOptions();

  Logger();

  /// Sets formatting options of this Logger to [options] (`set_options()`).
  void setOptions(FormatOptions options) => this.options = options.clone();

  /// Resets formatting options of this Logger to defaults
  /// (`reset_options()`).
  void resetOptions() => options.reset();

  /// Returns formatting flags ([FormatFlags]).
  int get flags => options.flags;

  /// Tests whether the logger has the given [flag] enabled (`has_flag()`).
  bool hasFlag(int flag) => options.hasFlag(flag);

  /// Sets formatting flags to [flags] (`set_flags()`).
  void setFlags(int flags) => options.setFlags(flags);

  /// Enables the given formatting [flags] (`add_flags()`).
  void addFlags(int flags) => options.addFlags(flags);

  /// Disables the given formatting [flags] (`clear_flags()`).
  void clearFlags(int flags) => options.clearFlags(flags);

  /// Returns indentation of the given indentation [group].
  int indentation(FormatIndentationGroup group) => options.indentation(group);

  /// Sets indentation of the given indentation [group] to [n] spaces.
  void setIndentation(FormatIndentationGroup group, int n) =>
      options.setIndentation(group, n);

  /// Resets indentation of the given indentation [group] to 0 spaces.
  void resetIndentation(FormatIndentationGroup group) =>
      options.resetIndentation(group);

  /// Returns padding of the given padding [group].
  int padding(FormatPaddingGroup group) => options.padding(group);

  /// Sets padding of the given padding [group] to [n].
  void setPadding(FormatPaddingGroup group, int n) =>
      options.setPadding(group, n);

  /// Resets padding of the given padding [group] to 0, which means that a
  /// default will be used.
  void resetPadding(FormatPaddingGroup group) => options.resetPadding(group);

  /// Logs [data] (`_log()`); must be reimplemented. The data is passed as
  /// is (no newline is added).
  void logRaw(String data) {
    // Do not error in this case - the logger would just sink to /dev/null.
  }

  /// Logs string [data] (`log()`).
  void log(String data) => logRaw(data);

  /// Logs the content of [sb] (`log(const String&)`).
  void logBuffer(StringBuffer sb) => logRaw(sb.toString());
}

/// Logger that can log to a file or any [IOSink] (`FileLogger`).
class FileLogger extends Logger {
  /// The logging output stream, or null if the logger has no output stream
  /// (logging is then disabled).
  IOSink? file;

  /// Creates a new `FileLogger` that logs to [file].
  FileLogger([this.file]);

  /// Sets the logging output stream to [file] or null (`set_file()`).
  void setFile(IOSink? file) => this.file = file;

  @override
  void logRaw(String data) {
    file?.write(data);
  }
}

/// Logger that stores everything in an internal string buffer
/// (`StringLogger`).
class StringLogger extends Logger {
  final StringBuffer _content = StringBuffer();

  StringLogger();

  /// Returns the content of the logger (`content()` / `data()`).
  String get content => _content.toString();

  /// Returns aggregated logger data (`data()`).
  String data() => _content.toString();

  /// Returns size of the data returned by [data] (`data_size()`).
  int get dataSize => _content.length;

  /// Clears the accumulated logger data (`clear()`).
  void clear() => _content.clear();

  @override
  void logRaw(String data) => _content.write(data);

  @override
  String toString() => _content.toString();
}
