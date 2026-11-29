// Port of the parts of blend2d/core/filesystem.h and filesystem.cpp used by
// the image codecs: `BLFileSystem::read_file()` and
// `BLFileSystem::write_file()` (`bl_file_system_read_file()`,
// `bl_file_system_write_file()`).
//
// `BLFile` (open/seek/read/write/truncate, file info, memory mapping) is not
// ported: the functions use `dart:io` files directly, in the same order of
// operations as upstream (open, query size, read / open with
// write|create|truncate, write). Memory mapped reading
// (`BL_FILE_READ_MMAP_*`) has no `dart:io` equivalent; the flags are
// accepted and the file is always read into the array (upstream's fallback
// path).
//
// I/O errors come from `dart:io` as exceptions; their OS error codes are
// mapped to `BLResult` like upstream's `bl_result_from_posix_error()` /
// `bl_result_from_win_error()` for the error codes that have the same value
// on every POSIX host Dart supports (Linux, macOS, Android, iOS) and the
// common Windows ones. Other codes are passed through when they are below
// `BL_ERROR_START_INDEX` (as upstream does).

import 'dart:io';
import 'dart:typed_data';

import 'api.dart';
import 'array.dart';
import 'object.dart';
import 'result.dart';

/// `BLFileReadFlags` - file read flags used by [BLFileSystem.readFile].
abstract final class BLFileReadFlags {
  /// No flags.
  static const int kNoFlags = 0;

  /// Use memory mapping to read the content of the file (not available in
  /// the port, see the file comment).
  static const int kMmapEnabled = 0x00000001;

  /// Avoid memory mapping of small files.
  static const int kMmapAvoidSmall = 0x00000002;

  /// Do not fallback to regular read if memory mapping fails.
  static const int kMmapNoFallback = 0x00000008;
}

/// `BLFileSystem` - filesystem utilities.
abstract final class BLFileSystem {
  /// `BLFileSystem::read_file()` - reads the whole file [fileName] into
  /// [dst] (a `BLArray<uint8_t>`). [maxSize] limits the number of bytes read
  /// (0 = no limit).
  static BLResult readFile(String fileName, BLArrayCore dst,
          [int maxSize = 0, int readFlags = BLFileReadFlags.kNoFlags]) =>
      blFileSystemReadFile(fileName, dst, maxSize, readFlags);

  /// `BLFileSystem::write_file()` - writes [size] bytes of [data] (all of it
  /// by default) to [fileName] (created or truncated).
  static BLResult writeFile(String fileName, Uint8List data, [int? size]) =>
      blFileSystemWriteFile(fileName, data, size ?? data.length, null);

  /// `BLFileSystem::write_file(file_name, const BLArray<uint8_t>&)`.
  static BLResult writeFileFromArray(String fileName, BLArrayCore array) =>
      blFileSystemWriteFile(fileName, ArrayInternal.getBytes(array),
          ArrayInternal.getSize(array), null);
}

/// Output of [blFileSystemWriteFile] (`size_t* bytes_written_out`).
final class BLFileBytesWritten {
  int value = 0;
}

/// `bl_file_system_read_file()`.
BLResult blFileSystemReadFile(
    String fileName, BLArrayCore dst, int maxSize, int readFlags) {
  if (dst.d.rawType != BLObjectType.kArrayUInt8) {
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  blArrayClear(dst);

  RandomAccessFile file;
  try {
    file = File(fileName).openSync(mode: FileMode.read);
  } on FileSystemException catch (e) {
    return blMakeError(_resultFromFileSystemException(e));
  }

  try {
    int size64;
    try {
      size64 = file.lengthSync();
    } on FileSystemException catch (e) {
      return blMakeError(_resultFromFileSystemException(e));
    }

    if (size64 == 0) {
      return BLResultCode.kSuccess;
    }

    if (maxSize != 0) {
      size64 = size64 < maxSize ? size64 : maxSize;
    }

    final int size = size64;

    final BLArrayDataOut out = BLArrayDataOut();
    final BLResult r = blArrayModifyOp(dst, BLModifyOp.kAssignFit, size, out);
    if (r != BLResultCode.kSuccess) return r;

    final Uint8List data = ArrayInternal.getBytes(dst);
    int bytesRead = 0;
    BLResult result = BLResultCode.kSuccess;
    try {
      while (bytesRead < size) {
        final int n =
            file.readIntoSync(data, out.index + bytesRead, out.index + size);
        if (n == 0) break;
        bytesRead += n;
      }
    } on FileSystemException catch (e) {
      result = blMakeError(_resultFromFileSystemException(e));
    }

    ArrayInternal.setSize(dst, bytesRead);
    return result;
  } finally {
    file.closeSync();
  }
}

/// `bl_file_system_write_file()`.
BLResult blFileSystemWriteFile(String fileName, Uint8List data, int size,
    BLFileBytesWritten? bytesWrittenOut) {
  bytesWrittenOut?.value = 0;

  RandomAccessFile file;
  try {
    file = File(fileName).openSync(mode: FileMode.writeOnly);
  } on FileSystemException catch (e) {
    return blMakeError(_resultFromFileSystemException(e));
  }

  try {
    if (size == 0) return BLResultCode.kSuccess;
    file.writeFromSync(data, 0, size);
    bytesWrittenOut?.value = size;
    return BLResultCode.kSuccess;
  } on FileSystemException catch (e) {
    return blMakeError(_resultFromFileSystemException(e));
  } finally {
    file.closeSync();
  }
}

BLResult _resultFromFileSystemException(FileSystemException e) {
  final OSError? osError = e.osError;
  if (osError == null) return BLResultCode.kErrorUnknownSystemError;
  return Platform.isWindows
      ? _resultFromWinError(osError.errorCode)
      : _resultFromPosixError(osError.errorCode);
}

/// The subset of `bl_result_from_posix_error()` whose errno values are the
/// same on Linux, Android, macOS and iOS.
BLResult _resultFromPosixError(int e) {
  switch (e) {
    case 1: // EPERM
      return BLResultCode.kErrorNotPermitted;
    case 2: // ENOENT
      return BLResultCode.kErrorNoEntry;
    case 5: // EIO
      return BLResultCode.kErrorIo;
    case 6: // ENXIO
      return BLResultCode.kErrorNoDevice;
    case 9: // EBADF
      return BLResultCode.kErrorInvalidHandle;
    case 12: // ENOMEM
      return BLResultCode.kErrorOutOfMemory;
    case 13: // EACCES
      return BLResultCode.kErrorAccessDenied;
    case 14: // EFAULT
      return BLResultCode.kErrorInvalidState;
    case 15: // ENOTBLK
      return BLResultCode.kErrorNotBlockDevice;
    case 16: // EBUSY
      return BLResultCode.kErrorBusy;
    case 17: // EEXIST
      return BLResultCode.kErrorAlreadyExists;
    case 18: // EXDEV
      return BLResultCode.kErrorNotSameDevice;
    case 19: // ENODEV
      return BLResultCode.kErrorNoDevice;
    case 20: // ENOTDIR
      return BLResultCode.kErrorNotDirectory;
    case 21: // EISDIR
      return BLResultCode.kErrorNotFile;
    case 22: // EINVAL
      return BLResultCode.kErrorInvalidValue;
    case 23: // ENFILE
      return BLResultCode.kErrorTooManyOpenFilesByOs;
    case 24: // EMFILE
      return BLResultCode.kErrorTooManyOpenFiles;
    case 27: // EFBIG
      return BLResultCode.kErrorFileTooLarge;
    case 28: // ENOSPC
      return BLResultCode.kErrorNoSpaceLeft;
    case 29: // ESPIPE
      return BLResultCode.kErrorInvalidSeek;
    case 30: // EROFS
      return BLResultCode.kErrorReadOnlyFs;
  }

  // Pass the system error if it's below our error indexing.
  if (e != 0 && (e & 0xFFFFFFFF) < BLResultCode.kErrorStartIndex) {
    return e & 0xFFFFFFFF;
  } else {
    return BLResultCode.kErrorUnknownSystemError;
  }
}

/// The most common cases of `bl_result_from_win_error()`.
BLResult _resultFromWinError(int e) {
  switch (e) {
    case 0x00000000: // ERROR_SUCCESS
      return BLResultCode.kSuccess;
    case 0x00000001: // ERROR_INVALID_FUNCTION
      return BLResultCode.kErrorNotPermitted;
    case 0x00000002: // ERROR_FILE_NOT_FOUND
    case 0x00000003: // ERROR_PATH_NOT_FOUND
    case 0x0000000F: // ERROR_INVALID_DRIVE
      return BLResultCode.kErrorNoEntry;
    case 0x00000004: // ERROR_TOO_MANY_OPEN_FILES
      return BLResultCode.kErrorTooManyOpenFiles;
    case 0x00000005: // ERROR_ACCESS_DENIED
      return BLResultCode.kErrorAccessDenied;
    case 0x00000006: // ERROR_INVALID_HANDLE
      return BLResultCode.kErrorInvalidHandle;
    case 0x00000008: // ERROR_NOT_ENOUGH_MEMORY
    case 0x0000000E: // ERROR_OUTOFMEMORY
      return BLResultCode.kErrorOutOfMemory;
    case 0x00000013: // ERROR_WRITE_PROTECT
      return BLResultCode.kErrorReadOnlyFs;
    case 0x00000027: // ERROR_HANDLE_DISK_FULL
    case 0x00000070: // ERROR_DISK_FULL
      return BLResultCode.kErrorNoSpaceLeft;
    case 0x00000050: // ERROR_FILE_EXISTS
    case 0x000000B7: // ERROR_ALREADY_EXISTS
      return BLResultCode.kErrorAlreadyExists;
    case 0x00000057: // ERROR_INVALID_PARAMETER
      return BLResultCode.kErrorInvalidValue;
    case 0x0000006E: // ERROR_OPEN_FAILED
      return BLResultCode.kErrorOpenFailed;
    case 0x0000007B: // ERROR_INVALID_NAME
    case 0x000000A1: // ERROR_BAD_PATHNAME
      return BLResultCode.kErrorInvalidFileName;
  }

  // Pass the system error if it's below our error indexing.
  if (e != 0 && (e & 0xFFFFFFFF) < BLResultCode.kErrorStartIndex) {
    return e & 0xFFFFFFFF;
  } else {
    return BLResultCode.kErrorUnknownSystemError;
  }
}
