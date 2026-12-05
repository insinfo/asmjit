// Runs code "in" a working directory without changing the process' working
// directory (`Directory.current` is shared by all test suites the runner
// executes concurrently in one process): an IOOverrides zone resolves the
// relative paths of `File()` / `Directory()` against the given directory.
// The ported samples and testers open their files with relative paths, like
// upstream's.
library;

import 'dart:io';

final class _WorkDirOverrides extends IOOverrides {
  final String base;

  _WorkDirOverrides(this.base);

  String _resolve(String path) =>
      path.startsWith('/') || path.contains(':\\') || path.startsWith('\\')
          ? path
          : '$base${Platform.pathSeparator}$path';

  @override
  File createFile(String path) => super.createFile(_resolve(path));

  @override
  Directory createDirectory(String path) =>
      super.createDirectory(_resolve(path));

  @override
  Directory getCurrentDirectory() => super.createDirectory(base);
}

/// Runs [body] with relative file paths resolved against [dir].
T runInDirectory<T>(String dir, T Function() body) =>
    IOOverrides.runWithIOOverrides(body, _WorkDirOverrides(dir));
