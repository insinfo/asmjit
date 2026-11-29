/// AsmJit Error Handling
///
/// Provides error codes and exception classes for AsmJit.
/// Ported from asmjit/core/globals.h

/// AsmJit error codes (`Error`).
///
/// The same values, in the same order, as upstream's `Error` enum
/// (asmjit/core/globals.h): [Enum.index] is the numeric value of the
/// upstream error (`Error::kInvalidInstruction` is
/// `AsmJitError.invalidInstruction.index`), and [errorAsString] its name.
enum AsmJitError {
  /// No error (success).
  ok,

  /// Out of memory.
  outOfMemory,

  /// Invalid argument.
  invalidArgument,

  /// Invalid state.
  ///
  /// If this error is returned it means that either you are doing something
  /// wrong or AsmJit caught itself by doing something wrong. This error should
  /// never be ignored.
  invalidState,

  /// Invalid or incompatible architecture.
  invalidArch,

  /// The object is not initialized.
  notInitialized,

  /// The object is already initialized.
  alreadyInitialized,

  /// Either a built-in feature was disabled at compile time and it's not
  /// available or the feature is not available on the target platform.
  ///
  /// For example trying to allocate large pages on unsupported platform would
  /// return this error.
  featureNotEnabled,

  /// Too many handles (Windows) or file descriptors (Unix/Posix).
  tooManyHandles,

  /// Code generated is larger than allowed.
  tooLarge,

  /// No code generated.
  ///
  /// Returned by runtime if the CodeHolder contains no code.
  noCodeGenerated,

  /// Invalid directive.
  invalidDirective,

  /// Attempt to use uninitialized label.
  invalidLabel,

  /// Label index overflow - a single `BaseAssembler` instance can hold almost
  /// 2^32 (4 billion) labels. If there is an attempt to create more labels then
  /// this error is returned.
  tooManyLabels,

  /// Label is already bound.
  labelAlreadyBound,

  /// Label is already defined (named labels).
  labelAlreadyDefined,

  /// Label name is too long.
  labelNameTooLong,

  /// Label must always be local if it's anonymous (without a name).
  invalidLabelName,

  /// Parent id passed to `CodeHolder::new_named_label_id()` was either invalid
  /// or parent is not supported by the requested ``LabelType``.
  invalidParentLabel,

  /// Invalid section.
  invalidSection,

  /// Too many sections (section index overflow).
  tooManySections,

  /// Invalid section name (most probably too long).
  invalidSectionName,

  /// Relocation index overflow (too many relocations).
  tooManyRelocations,

  /// Invalid relocation entry.
  invalidRelocEntry,

  /// Reloc entry contains address that is out of range (unencodable).
  relocOffsetOutOfRange,

  /// Invalid assignment to a register, function argument, or function return
  /// value.
  invalidAssignment,

  /// Invalid instruction.
  invalidInstruction,

  /// Invalid register type.
  invalidRegType,

  /// Invalid register group.
  invalidRegGroup,

  /// Invalid physical register id.
  invalidPhysId,

  /// Invalid virtual register id.
  invalidVirtId,

  /// Invalid element index (ARM).
  invalidElementIndex,

  /// Invalid prefix combination (X86|X64).
  invalidPrefixCombination,

  /// Invalid LOCK prefix (X86|X64).
  invalidLockPrefix,

  /// Invalid XACQUIRE prefix (X86|X64).
  invalidXAcquirePrefix,

  /// Invalid XRELEASE prefix (X86|X64).
  invalidXReleasePrefix,

  /// Invalid REP prefix (X86|X64).
  invalidRepPrefix,

  /// Invalid REX prefix (X86|X64).
  invalidRexPrefix,

  /// Invalid {...} register (X86|X64).
  invalidExtraReg,

  /// Invalid {k} use (not supported by the instruction) (X86|X64).
  invalidKMaskUse,

  /// Invalid {k}{z} use (not supported by the instruction) (X86|X64).
  invalidKZeroUse,

  /// Invalid broadcast - Currently only related to invalid use of AVX-512
  /// {1tox} (X86|X64).
  invalidBroadcast,

  /// Invalid 'embedded-rounding' {er} or 'suppress-all-exceptions' {sae}
  /// (AVX-512) (X86|X64).
  invalidEROrSAE,

  /// Invalid address used (not encodable).
  invalidAddress,

  /// Invalid index register used in memory address (not encodable).
  invalidAddressIndex,

  /// Invalid address scale (not encodable).
  invalidAddressScale,

  /// Invalid use of 64-bit address.
  invalidAddress64Bit,

  /// Invalid use of 64-bit address that require 32-bit zero-extension (X64).
  invalidAddress64BitZeroExtension,

  /// Invalid displacement (not encodable).
  invalidDisplacement,

  /// Invalid segment (X86|X86_64).
  invalidSegment,

  /// Invalid immediate (out of bounds on X86 and invalid pattern on ARM).
  invalidImmediate,

  /// Invalid operand size.
  invalidOperandSize,

  /// Ambiguous operand size (memory has zero size while it's required to
  /// determine the operation type.
  ambiguousOperandSize,

  /// Mismatching operand size (size of multiple operands doesn't match the
  /// operation size).
  operandSizeMismatch,

  /// Invalid option.
  invalidOption,

  /// Option already defined.
  optionAlreadyDefined,

  /// Invalid TypeId.
  invalidTypeId,

  /// Invalid use of a 8-bit GPB-HIGH register.
  invalidUseOfGpbHi,

  /// Invalid use of a 64-bit GPQ register in 32-bit mode.
  invalidUseOfGpq,

  /// Invalid use of an 80-bit float (`TypeId::kFloat80`).
  invalidUseOfF80,

  /// Instruction requires the use of consecutive registers, but registers in
  /// operands weren't (AVX512, ASIMD load/store, etc...).
  notConsecutiveRegs,

  /// Failed to allocate consecutive registers - allocable registers either too
  /// restricted or a bug in RW info.
  consecutiveRegsAllocation,

  /// Illegal virtual register - reported by instruction validation.
  illegalVirtReg,

  /// AsmJit cannot create more virtual registers.
  tooManyVirtRegs,

  /// AsmJit requires a physical register, but no one is available.
  noMorePhysRegs,

  /// A variable has been assigned more than once to a function argument
  /// (`BaseCompiler`).
  overlappedRegs,

  /// Invalid register to hold stack arguments offset.
  overlappingStackRegWithRegArg,

  /// Unbound label cannot be evaluated by expression.
  expressionLabelNotBound,

  /// Arithmetic overflow during expression evaluation.
  expressionOverflow,

  /// Failed to open anonymous memory handle or file descriptor.
  failedToOpenAnonymousMemory,

  /// Failed to open a file.
  ///
  /// Note: This is a generic error that is used by internal filesystem API.
  failedToOpenFile,

  /// Protection failure can be returned from a virtual memory allocator or when
  /// trying to change memory access permissions.
  protectionFailure,
}

/// `Error::kMaxValue`: the last valid error.
const AsmJitError kAsmJitErrorMaxValue = AsmJitError.protectionFailure;

/// `DebugUtils::error_as_string()`: the name of [err] as upstream prints it
/// (`InvalidInstruction`...).
String errorAsString(AsmJitError err) =>
    '${err.name[0].toUpperCase()}${err.name.substring(1)}';

/// `DebugUtils::error_as_string()` of an upstream error value: the name of
/// the error [value], or `<Unknown>` when it is not a valid error (upstream
/// clamps the value to `kMaxValue + 1`).
String errorValueAsString(int value) =>
    value >= 0 && value <= kAsmJitErrorMaxValue.index
        ? errorAsString(AsmJitError.values[value])
        : '<Unknown>';

/// The error named [name] by [errorAsString] (the encoders report upstream
/// error names).
AsmJitError errorFromString(String name) =>
    AsmJitError.values.byName(name[0].toLowerCase() + name.substring(1));

/// Exception thrown by AsmJit operations.
class AsmJitException implements Exception {
  /// The error code.
  final AsmJitError code;

  /// Human-readable error message.
  final String message;

  /// Optional cause exception.
  final Object? cause;

  const AsmJitException(this.code, this.message, [this.cause]);

  /// Creates an out-of-memory exception.
  factory AsmJitException.outOfMemory([String? details]) => AsmJitException(
        AsmJitError.outOfMemory,
        details ?? 'Out of memory',
      );

  /// Creates an invalid argument exception.
  factory AsmJitException.invalidArgument(String message) => AsmJitException(
        AsmJitError.invalidArgument,
        message,
      );

  /// Creates a feature not enabled exception.
  factory AsmJitException.featureNotEnabled(String feature) => AsmJitException(
        AsmJitError.featureNotEnabled,
        'Feature not enabled: $feature',
      );

  @override
  String toString() {
    final buffer = StringBuffer('AsmJitException[${code.name}]: $message');
    if (cause != null) {
      buffer.write(' (cause: $cause)');
    }
    return buffer.toString();
  }
}

/// Result type for operations that can fail.
///
/// Provides a Rust-like Result pattern for error handling.
class AsmResult<T> {
  final T? _value;
  final AsmJitException? _error;

  const AsmResult._(this._value, this._error);

  /// Creates a successful result.
  const AsmResult.ok(T value) : this._(value, null);

  /// Creates a failed result.
  const AsmResult.err(AsmJitException error) : this._(null, error);

  /// Whether this result is successful.
  bool get isOk => _error == null;

  /// Whether this result is an error.
  bool get isErr => _error != null;

  /// Gets the value if successful, or null otherwise.
  T? get value => _value;

  /// Gets the error if failed, or null otherwise.
  AsmJitException? get error => _error;

  /// Unwraps the value, throwing if this result is an error.
  T unwrap() {
    if (_error != null) throw _error;
    return _value as T;
  }

  /// Unwraps the value, returning a default if this result is an error.
  T unwrapOr(T defaultValue) {
    if (_error != null) return defaultValue;
    return _value as T;
  }

  /// Maps the value if successful, preserving errors.
  AsmResult<U> map<U>(U Function(T) transform) {
    if (_error != null) return AsmResult.err(_error);
    return AsmResult.ok(transform(_value as T));
  }

  /// Chains another operation that can fail.
  AsmResult<U> andThen<U>(AsmResult<U> Function(T) operation) {
    if (_error != null) return AsmResult.err(_error);
    return operation(_value as T);
  }
}
