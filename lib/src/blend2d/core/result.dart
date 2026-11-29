// Port of `BLResultCode` (blend2d/core/api.h): the result codes returned by
// Blend2D functions. Generated from the upstream header by a one-off script
// (names converted to Dart constants; values identical to upstream).

/// Blend2D result code (`BLResult`, a `uint32_t` in C): [BLResultCode.kSuccess]
/// or one of the `kError*` values.
typedef BLResult = int;

/// `BLResultCode` (blend2d/core/api.h).
abstract final class BLResultCode {
  static const int kSuccess = 0x0; // BL_SUCCESS
  /// First error code.
  static const int kErrorStartIndex = 0x10000; // BL_ERROR_START_INDEX
  /// Out of memory                 [ENOMEM].
  static const int kErrorOutOfMemory = 0x10000; // BL_ERROR_OUT_OF_MEMORY
  /// Invalid value/argument        [EINVAL].
  static const int kErrorInvalidValue = 0x10001; // BL_ERROR_INVALID_VALUE
  /// Invalid state                 [EFAULT].
  static const int kErrorInvalidState = 0x10002; // BL_ERROR_INVALID_STATE
  /// Invalid handle or file.       [EBADF].
  static const int kErrorInvalidHandle = 0x10003; // BL_ERROR_INVALID_HANDLE
  /// Invalid conversion.
  static const int kErrorInvalidConversion =
      0x10004; // BL_ERROR_INVALID_CONVERSION
  /// Overflow or value too large   [EOVERFLOW].
  static const int kErrorOverflow = 0x10005; // BL_ERROR_OVERFLOW
  /// Object not initialized.
  static const int kErrorNotInitialized = 0x10006; // BL_ERROR_NOT_INITIALIZED
  /// Not implemented               [ENOSYS].
  static const int kErrorNotImplemented = 0x10007; // BL_ERROR_NOT_IMPLEMENTED
  /// Operation not permitted       [EPERM].
  static const int kErrorNotPermitted = 0x10008; // BL_ERROR_NOT_PERMITTED
  /// IO error                      [EIO].
  static const int kErrorIo = 0x10009; // BL_ERROR_IO
  /// Device or resource busy       [EBUSY].
  static const int kErrorBusy = 0x1000A; // BL_ERROR_BUSY
  /// Operation interrupted         [EINTR].
  static const int kErrorInterrupted = 0x1000B; // BL_ERROR_INTERRUPTED
  /// Try again                     [EAGAIN].
  static const int kErrorTryAgain = 0x1000C; // BL_ERROR_TRY_AGAIN
  /// Timed out                     [ETIMEDOUT].
  static const int kErrorTimedOut = 0x1000D; // BL_ERROR_TIMED_OUT
  /// Broken pipe                   [EPIPE].
  static const int kErrorBrokenPipe = 0x1000E; // BL_ERROR_BROKEN_PIPE
  /// File is not seekable          [ESPIPE].
  static const int kErrorInvalidSeek = 0x1000F; // BL_ERROR_INVALID_SEEK
  /// Too many levels of symlinks   [ELOOP].
  static const int kErrorSymlinkLoop = 0x10010; // BL_ERROR_SYMLINK_LOOP
  /// File is too large             [EFBIG].
  static const int kErrorFileTooLarge = 0x10011; // BL_ERROR_FILE_TOO_LARGE
  /// File/directory already exists [EEXIST].
  static const int kErrorAlreadyExists = 0x10012; // BL_ERROR_ALREADY_EXISTS
  /// Access denied                 [EACCES].
  static const int kErrorAccessDenied = 0x10013; // BL_ERROR_ACCESS_DENIED
  /// Media changed                 [Windows::ERROR_MEDIA_CHANGED].
  static const int kErrorMediaChanged = 0x10014; // BL_ERROR_MEDIA_CHANGED
  /// The file/FS is read-only      [EROFS].
  static const int kErrorReadOnlyFs = 0x10015; // BL_ERROR_READ_ONLY_FS
  /// Device doesn't exist          [ENXIO].
  static const int kErrorNoDevice = 0x10016; // BL_ERROR_NO_DEVICE
  /// Not found, no entry (fs)      [ENOENT].
  static const int kErrorNoEntry = 0x10017; // BL_ERROR_NO_ENTRY
  /// No media in drive/device      [ENOMEDIUM].
  static const int kErrorNoMedia = 0x10018; // BL_ERROR_NO_MEDIA
  /// No more data / end of file    [ENODATA].
  static const int kErrorNoMoreData = 0x10019; // BL_ERROR_NO_MORE_DATA
  /// No more files                 [ENMFILE].
  static const int kErrorNoMoreFiles = 0x1001A; // BL_ERROR_NO_MORE_FILES
  /// No space left on device       [ENOSPC].
  static const int kErrorNoSpaceLeft = 0x1001B; // BL_ERROR_NO_SPACE_LEFT
  /// Directory is not empty        [ENOTEMPTY].
  static const int kErrorNotEmpty = 0x1001C; // BL_ERROR_NOT_EMPTY
  /// Not a file                    [EISDIR].
  static const int kErrorNotFile = 0x1001D; // BL_ERROR_NOT_FILE
  /// Not a directory               [ENOTDIR].
  static const int kErrorNotDirectory = 0x1001E; // BL_ERROR_NOT_DIRECTORY
  /// Not same device               [EXDEV].
  static const int kErrorNotSameDevice = 0x1001F; // BL_ERROR_NOT_SAME_DEVICE
  /// Not a block device            [ENOTBLK].
  static const int kErrorNotBlockDevice = 0x10020; // BL_ERROR_NOT_BLOCK_DEVICE
  /// File/path name is invalid     [n/a].
  static const int kErrorInvalidFileName =
      0x10021; // BL_ERROR_INVALID_FILE_NAME
  /// File/path name is too long    [ENAMETOOLONG].
  static const int kErrorFileNameTooLong =
      0x10022; // BL_ERROR_FILE_NAME_TOO_LONG
  /// Too many open files           [EMFILE].
  static const int kErrorTooManyOpenFiles =
      0x10023; // BL_ERROR_TOO_MANY_OPEN_FILES
  /// Too many open files by OS     [ENFILE].
  static const int kErrorTooManyOpenFilesByOs =
      0x10024; // BL_ERROR_TOO_MANY_OPEN_FILES_BY_OS
  /// Too many symbolic links on FS [EMLINK].
  static const int kErrorTooManyLinks = 0x10025; // BL_ERROR_TOO_MANY_LINKS
  /// Too many threads              [EAGAIN].
  static const int kErrorTooManyThreads = 0x10026; // BL_ERROR_TOO_MANY_THREADS
  /// Thread pool is exhausted and couldn't acquire the requested thread count.
  static const int kErrorThreadPoolExhausted =
      0x10027; // BL_ERROR_THREAD_POOL_EXHAUSTED
  /// File is empty (not specific to any OS error).
  static const int kErrorFileEmpty = 0x10028; // BL_ERROR_FILE_EMPTY
  /// File open failed              [Windows::ERROR_OPEN_FAILED].
  static const int kErrorOpenFailed = 0x10029; // BL_ERROR_OPEN_FAILED
  /// Not a root device/directory   [Windows::ERROR_DIR_NOT_ROOT].
  static const int kErrorNotRootDevice = 0x1002A; // BL_ERROR_NOT_ROOT_DEVICE
  /// Unknown system error that failed to translate to Blend2D result code.
  static const int kErrorUnknownSystemError =
      0x1002B; // BL_ERROR_UNKNOWN_SYSTEM_ERROR
  /// Invalid data alignment.
  static const int kErrorInvalidAlignment =
      0x1002C; // BL_ERROR_INVALID_ALIGNMENT
  /// Invalid data signature or header.
  static const int kErrorInvalidSignature =
      0x1002D; // BL_ERROR_INVALID_SIGNATURE
  /// Invalid or corrupted data.
  static const int kErrorInvalidData = 0x1002E; // BL_ERROR_INVALID_DATA
  /// Invalid string (invalid data of either UTF8, UTF16, or UTF32).
  static const int kErrorInvalidString = 0x1002F; // BL_ERROR_INVALID_STRING
  /// Invalid key or property.
  static const int kErrorInvalidKey = 0x10030; // BL_ERROR_INVALID_KEY
  /// Truncated data (more data required than memory/stream provides).
  static const int kErrorDataTruncated = 0x10031; // BL_ERROR_DATA_TRUNCATED
  /// Input data too large to be processed.
  static const int kErrorDataTooLarge = 0x10032; // BL_ERROR_DATA_TOO_LARGE
  /// Decompression failed due to invalid data (RLE, Huffman, etc).
  static const int kErrorDecompressionFailed =
      0x10033; // BL_ERROR_DECOMPRESSION_FAILED
  /// Invalid geometry (invalid path data or shape).
  static const int kErrorInvalidGeometry = 0x10034; // BL_ERROR_INVALID_GEOMETRY
  /// Returned when there is no matching vertex in path data.
  static const int kErrorNoMatchingVertex =
      0x10035; // BL_ERROR_NO_MATCHING_VERTEX
  /// Invalid create flags (BLContext).
  static const int kErrorInvalidCreateFlags =
      0x10036; // BL_ERROR_INVALID_CREATE_FLAGS
  /// No matching cookie (BLContext).
  static const int kErrorNoMatchingCookie =
      0x10037; // BL_ERROR_NO_MATCHING_COOKIE
  /// No states to restore (BLContext).
  static const int kErrorNoStatesToRestore =
      0x10038; // BL_ERROR_NO_STATES_TO_RESTORE
  /// Cannot save state as the number of saved states reached the limit (BLContext).
  static const int kErrorTooManySavedStates =
      0x10039; // BL_ERROR_TOO_MANY_SAVED_STATES
  /// The size of the image is too large.
  static const int kErrorImageTooLarge = 0x1003A; // BL_ERROR_IMAGE_TOO_LARGE
  /// Image codec for a required format doesn't exist.
  static const int kErrorImageNoMatchingCodec =
      0x1003B; // BL_ERROR_IMAGE_NO_MATCHING_CODEC
  /// Unknown or invalid file format that cannot be read.
  static const int kErrorImageUnknownFileFormat =
      0x1003C; // BL_ERROR_IMAGE_UNKNOWN_FILE_FORMAT
  /// Image codec doesn't support reading the file format.
  static const int kErrorImageDecoderNotProvided =
      0x1003D; // BL_ERROR_IMAGE_DECODER_NOT_PROVIDED
  /// Image codec doesn't support writing the file format.
  static const int kErrorImageEncoderNotProvided =
      0x1003E; // BL_ERROR_IMAGE_ENCODER_NOT_PROVIDED
  /// Multiple IHDR chunks are not allowed (PNG).
  static const int kErrorPngMultipleIhdr =
      0x1003F; // BL_ERROR_PNG_MULTIPLE_IHDR
  /// Invalid IDAT chunk (PNG).
  static const int kErrorPngInvalidIdat = 0x10040; // BL_ERROR_PNG_INVALID_IDAT
  /// Invalid IEND chunk (PNG).
  static const int kErrorPngInvalidIend = 0x10041; // BL_ERROR_PNG_INVALID_IEND
  /// Invalid PLTE chunk (PNG).
  static const int kErrorPngInvalidPlte = 0x10042; // BL_ERROR_PNG_INVALID_PLTE
  /// Invalid tRNS chunk (PNG).
  static const int kErrorPngInvalidTrns = 0x10043; // BL_ERROR_PNG_INVALID_TRNS
  /// Invalid filter type (PNG).
  static const int kErrorPngInvalidFilter =
      0x10044; // BL_ERROR_PNG_INVALID_FILTER
  /// Unsupported feature (JPEG).
  static const int kErrorJpegUnsupportedFeature =
      0x10045; // BL_ERROR_JPEG_UNSUPPORTED_FEATURE
  /// Invalid SOS marker or header (JPEG).
  static const int kErrorJpegInvalidSos = 0x10046; // BL_ERROR_JPEG_INVALID_SOS
  /// Invalid SOF marker (JPEG).
  static const int kErrorJpegInvalidSof = 0x10047; // BL_ERROR_JPEG_INVALID_SOF
  /// Multiple SOF markers (JPEG).
  static const int kErrorJpegMultipleSof =
      0x10048; // BL_ERROR_JPEG_MULTIPLE_SOF
  /// Unsupported SOF marker (JPEG).
  static const int kErrorJpegUnsupportedSof =
      0x10049; // BL_ERROR_JPEG_UNSUPPORTED_SOF
  /// Font doesn't have any data as it's not initialized.
  static const int kErrorFontNotInitialized =
      0x1004A; // BL_ERROR_FONT_NOT_INITIALIZED
  /// Font or font face was not matched (BLFontManager).
  static const int kErrorFontNoMatch = 0x1004B; // BL_ERROR_FONT_NO_MATCH
  /// Font has no character to glyph mapping data.
  static const int kErrorFontNoCharacterMapping =
      0x1004C; // BL_ERROR_FONT_NO_CHARACTER_MAPPING
  /// Font has missing an important table.
  static const int kErrorFontMissingImportantTable =
      0x1004D; // BL_ERROR_FONT_MISSING_IMPORTANT_TABLE
  /// Font feature is not available.
  static const int kErrorFontFeatureNotAvailable =
      0x1004E; // BL_ERROR_FONT_FEATURE_NOT_AVAILABLE
  /// Font has an invalid CFF data.
  static const int kErrorFontCffInvalidData =
      0x1004F; // BL_ERROR_FONT_CFF_INVALID_DATA
  /// Font program terminated because the execution reached the limit.
  static const int kErrorFontProgramTerminated =
      0x10050; // BL_ERROR_FONT_PROGRAM_TERMINATED
  /// Glyph substitution requires too much space and was terminated.
  static const int kErrorGlyphSubstitutionTooLarge =
      0x10051; // BL_ERROR_GLYPH_SUBSTITUTION_TOO_LARGE
  /// Invalid glyph identifier.
  static const int kErrorInvalidGlyph = 0x10052; // BL_ERROR_INVALID_GLYPH
}

/// The upstream name (`BL_ERROR_*`, `BL_SUCCESS`) of [code], or null.
String? blResultCodeName(BLResult code) => _names[code];

const Map<int, String> _names = {
  0x0: 'BL_SUCCESS',
  0x10000: 'BL_ERROR_OUT_OF_MEMORY',
  0x10001: 'BL_ERROR_INVALID_VALUE',
  0x10002: 'BL_ERROR_INVALID_STATE',
  0x10003: 'BL_ERROR_INVALID_HANDLE',
  0x10004: 'BL_ERROR_INVALID_CONVERSION',
  0x10005: 'BL_ERROR_OVERFLOW',
  0x10006: 'BL_ERROR_NOT_INITIALIZED',
  0x10007: 'BL_ERROR_NOT_IMPLEMENTED',
  0x10008: 'BL_ERROR_NOT_PERMITTED',
  0x10009: 'BL_ERROR_IO',
  0x1000A: 'BL_ERROR_BUSY',
  0x1000B: 'BL_ERROR_INTERRUPTED',
  0x1000C: 'BL_ERROR_TRY_AGAIN',
  0x1000D: 'BL_ERROR_TIMED_OUT',
  0x1000E: 'BL_ERROR_BROKEN_PIPE',
  0x1000F: 'BL_ERROR_INVALID_SEEK',
  0x10010: 'BL_ERROR_SYMLINK_LOOP',
  0x10011: 'BL_ERROR_FILE_TOO_LARGE',
  0x10012: 'BL_ERROR_ALREADY_EXISTS',
  0x10013: 'BL_ERROR_ACCESS_DENIED',
  0x10014: 'BL_ERROR_MEDIA_CHANGED',
  0x10015: 'BL_ERROR_READ_ONLY_FS',
  0x10016: 'BL_ERROR_NO_DEVICE',
  0x10017: 'BL_ERROR_NO_ENTRY',
  0x10018: 'BL_ERROR_NO_MEDIA',
  0x10019: 'BL_ERROR_NO_MORE_DATA',
  0x1001A: 'BL_ERROR_NO_MORE_FILES',
  0x1001B: 'BL_ERROR_NO_SPACE_LEFT',
  0x1001C: 'BL_ERROR_NOT_EMPTY',
  0x1001D: 'BL_ERROR_NOT_FILE',
  0x1001E: 'BL_ERROR_NOT_DIRECTORY',
  0x1001F: 'BL_ERROR_NOT_SAME_DEVICE',
  0x10020: 'BL_ERROR_NOT_BLOCK_DEVICE',
  0x10021: 'BL_ERROR_INVALID_FILE_NAME',
  0x10022: 'BL_ERROR_FILE_NAME_TOO_LONG',
  0x10023: 'BL_ERROR_TOO_MANY_OPEN_FILES',
  0x10024: 'BL_ERROR_TOO_MANY_OPEN_FILES_BY_OS',
  0x10025: 'BL_ERROR_TOO_MANY_LINKS',
  0x10026: 'BL_ERROR_TOO_MANY_THREADS',
  0x10027: 'BL_ERROR_THREAD_POOL_EXHAUSTED',
  0x10028: 'BL_ERROR_FILE_EMPTY',
  0x10029: 'BL_ERROR_OPEN_FAILED',
  0x1002A: 'BL_ERROR_NOT_ROOT_DEVICE',
  0x1002B: 'BL_ERROR_UNKNOWN_SYSTEM_ERROR',
  0x1002C: 'BL_ERROR_INVALID_ALIGNMENT',
  0x1002D: 'BL_ERROR_INVALID_SIGNATURE',
  0x1002E: 'BL_ERROR_INVALID_DATA',
  0x1002F: 'BL_ERROR_INVALID_STRING',
  0x10030: 'BL_ERROR_INVALID_KEY',
  0x10031: 'BL_ERROR_DATA_TRUNCATED',
  0x10032: 'BL_ERROR_DATA_TOO_LARGE',
  0x10033: 'BL_ERROR_DECOMPRESSION_FAILED',
  0x10034: 'BL_ERROR_INVALID_GEOMETRY',
  0x10035: 'BL_ERROR_NO_MATCHING_VERTEX',
  0x10036: 'BL_ERROR_INVALID_CREATE_FLAGS',
  0x10037: 'BL_ERROR_NO_MATCHING_COOKIE',
  0x10038: 'BL_ERROR_NO_STATES_TO_RESTORE',
  0x10039: 'BL_ERROR_TOO_MANY_SAVED_STATES',
  0x1003A: 'BL_ERROR_IMAGE_TOO_LARGE',
  0x1003B: 'BL_ERROR_IMAGE_NO_MATCHING_CODEC',
  0x1003C: 'BL_ERROR_IMAGE_UNKNOWN_FILE_FORMAT',
  0x1003D: 'BL_ERROR_IMAGE_DECODER_NOT_PROVIDED',
  0x1003E: 'BL_ERROR_IMAGE_ENCODER_NOT_PROVIDED',
  0x1003F: 'BL_ERROR_PNG_MULTIPLE_IHDR',
  0x10040: 'BL_ERROR_PNG_INVALID_IDAT',
  0x10041: 'BL_ERROR_PNG_INVALID_IEND',
  0x10042: 'BL_ERROR_PNG_INVALID_PLTE',
  0x10043: 'BL_ERROR_PNG_INVALID_TRNS',
  0x10044: 'BL_ERROR_PNG_INVALID_FILTER',
  0x10045: 'BL_ERROR_JPEG_UNSUPPORTED_FEATURE',
  0x10046: 'BL_ERROR_JPEG_INVALID_SOS',
  0x10047: 'BL_ERROR_JPEG_INVALID_SOF',
  0x10048: 'BL_ERROR_JPEG_MULTIPLE_SOF',
  0x10049: 'BL_ERROR_JPEG_UNSUPPORTED_SOF',
  0x1004A: 'BL_ERROR_FONT_NOT_INITIALIZED',
  0x1004B: 'BL_ERROR_FONT_NO_MATCH',
  0x1004C: 'BL_ERROR_FONT_NO_CHARACTER_MAPPING',
  0x1004D: 'BL_ERROR_FONT_MISSING_IMPORTANT_TABLE',
  0x1004E: 'BL_ERROR_FONT_FEATURE_NOT_AVAILABLE',
  0x1004F: 'BL_ERROR_FONT_CFF_INVALID_DATA',
  0x10050: 'BL_ERROR_FONT_PROGRAM_TERMINATED',
  0x10051: 'BL_ERROR_GLYPH_SUBSTITUTION_TOO_LARGE',
  0x10052: 'BL_ERROR_INVALID_GLYPH',
};
