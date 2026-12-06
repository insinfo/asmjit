/// AsmJit Formatter
///
/// Port of asmjit/core/formatter.h / formatter_p.h / formatter.cpp:
/// [FormatFlags], [FormatIndentationGroup], [FormatPaddingGroup],
/// [FormatOptions] and the [Formatter] functions that format operands,
/// instructions, data and Builder/Compiler nodes. The architecture specific
/// parts are `X86Formatter` (x86/x86_formatter.dart) and `ArmFormatter` /
/// `A64Formatter` (arm/a64_formatter.dart).
///
/// Strings are built in a [StringBuffer] (upstream `String`); the functions
/// throw [AsmJitException] where upstream returns an error.
///
/// The emitter passed to the functions is optional, as upstream: a
/// `BaseEmitter` (assemblers) or a `BaseBuilder` / `BaseCompiler`; it is
/// needed to format named labels and virtual registers.
///
/// [AsmFormatter] (hex dumps) is a helper of the port, not part of upstream.
library;

import 'dart:typed_data';

import '../arm/a64_builder.dart';
import '../arm/a64_code_builder.dart';
import '../arm/a64_formatter.dart';
import '../arm32/a32_builder.dart';
import '../arm32/a32_formatter.dart';
import '../riscv/rv_formatter.dart';
import '../x86/x86.dart';
import '../x86/x86_builder.dart';
import '../x86/x86_formatter.dart';
import 'arch.dart';
import 'compiler.dart';
import 'error.dart';
import 'func.dart';
import 'globals.dart';
import 'labels.dart';
import 'reg_type.dart';
import 'type.dart';

/// Format flags used by `Logger` and [FormatOptions] (`FormatFlags`).
abstract final class FormatFlags {
  /// No formatting flags.
  static const int kNone = 0;

  /// Show also a binary representation of each logged instruction
  /// (Assembler).
  static const int kMachineCode = 0x00000001;

  /// Show aliases of some instructions that have them (x86 `cmov<cc>`,
  /// `j<cc>`, `set<cc>`).
  static const int kShowAliases = 0x00000008;

  /// Show a text explanation of some immediate values.
  static const int kExplainImms = 0x00000010;

  /// Use hexadecimal notation of immediate values.
  static const int kHexImms = 0x00000020;

  /// Use hexadecimal notation of addresses and offsets in addresses.
  static const int kHexOffsets = 0x00000040;

  /// Show casts between virtual register types (Compiler).
  static const int kRegCasts = 0x00000100;

  /// Show positions associated with nodes (Compiler).
  static const int kPositions = 0x00000200;

  /// Always format a register type (Compiler).
  static const int kRegType = 0x00000400;
}

/// Format indentation group, used by [FormatOptions]
/// (`FormatIndentationGroup`).
enum FormatIndentationGroup {
  /// Indentation used for instructions and directives.
  code,

  /// Indentation used for labels and function nodes.
  label,

  /// Indentation used for comments (not inline comments).
  comment,

  /// Reserved for future use.
  reserved,
}

/// Format padding group, used by [FormatOptions] (`FormatPaddingGroup`).
enum FormatPaddingGroup {
  /// Describes padding of a regular line, which can represent instruction,
  /// data, or assembler directives.
  regularLine,

  /// Describes padding of machine code dump that is visible next to the
  /// instruction, if enabled.
  machineCode,
}

/// Formatting options used by `Logger` and [Formatter] (`FormatOptions`).
class FormatOptions {
  /// Format flags ([FormatFlags]).
  int _flags = FormatFlags.kNone;

  /// Indentations for each indentation group.
  final Uint8List _indentation =
      Uint8List(FormatIndentationGroup.values.length);

  /// Paddings for each padding group.
  final Uint16List _padding = Uint16List(FormatPaddingGroup.values.length);

  FormatOptions();

  /// A copy of these options (upstream copies `FormatOptions` by value).
  FormatOptions clone() => FormatOptions()
    .._flags = _flags
    .._indentation.setAll(0, _indentation)
    .._padding.setAll(0, _padding);

  /// Resets FormatOptions to its default initialized state.
  void reset() {
    _flags = FormatFlags.kNone;
    _indentation.fillRange(0, _indentation.length, 0);
    _padding.fillRange(0, _padding.length, 0);
  }

  /// Returns format flags.
  int get flags => _flags;

  /// Tests whether the given [flag] is set in format flags.
  bool hasFlag(int flag) => (_flags & flag) != 0;

  /// Resets all format flags to [flags].
  void setFlags(int flags) => _flags = flags;

  /// Adds [flags] to format flags.
  void addFlags(int flags) => _flags |= flags;

  /// Removes [flags] from format flags.
  void clearFlags(int flags) => _flags &= ~flags;

  /// Returns indentation for the given indentation [group].
  int indentation(FormatIndentationGroup group) => _indentation[group.index];

  /// Sets indentation for the given indentation [group].
  void setIndentation(FormatIndentationGroup group, int n) =>
      _indentation[group.index] = n;

  /// Resets indentation for the given indentation [group] to zero.
  void resetIndentation(FormatIndentationGroup group) =>
      _indentation[group.index] = 0;

  /// Returns padding for the given padding [group].
  int padding(FormatPaddingGroup group) => _padding[group.index];

  /// Sets padding for the given padding [group].
  void setPadding(FormatPaddingGroup group, int n) => _padding[group.index] = n;

  /// Resets padding for the given padding [group] to zero, which means that
  /// a default padding will be used based on the target architecture
  /// properties.
  void resetPadding(FormatPaddingGroup group) => _padding[group.index] = 0;
}

/// `String_base_n`.
const String _baseN = '0123456789ABCDEF';

/// Appends [i] as an unsigned 64-bit number (`String::append_uint()`):
/// [base] 2, 8, 10 or 16, zero padded to [width] digits, `0x` prefixed with
/// [alternate] (`StringFormatFlags::kAlternate`).
void appendUint(StringBuffer sb, int i,
    {int base = 10, int width = 0, bool alternate = false}) {
  _appendNumber(sb, i, base, width, alternate, false);
}

/// Appends [i] as a signed 64-bit number (`String::append_int()`).
void appendInt(StringBuffer sb, int i, {int base = 10, int width = 0}) {
  _appendNumber(sb, i, base, width, false, true);
}

/// `String::_op_number()`.
void _appendNumber(
    StringBuffer sb, int i, int base, int width, bool alternate, bool signed) {
  if (base == 0) base = 10;
  final orig = i;
  var sign = '';
  if (signed && i < 0) {
    i = -i; // Support::neg() (wraps for INT64_MIN as upstream).
    sign = '-';
  }

  final digits = <String>[];
  switch (base) {
    case 2:
    case 8:
    case 16:
      final shift = base == 2 ? 1 : (base == 8 ? 3 : 4);
      final mask = base - 1;
      do {
        digits.add(_baseN[i & mask]);
        i = i >>> shift;
      } while (i != 0);
    case 10:
      // Unsigned division of the 64-bit value.
      var v = BigInt.from(i).toUnsigned(64);
      final ten = BigInt.from(10);
      do {
        digits.add(_baseN[(v % ten).toInt()]);
        v = v ~/ ten;
      } while (v != BigInt.zero);
    default:
      throw AsmJitException(AsmJitError.invalidArgument, 'base $base');
  }

  final numberSize = digits.length;
  var prefix = '';
  if (alternate) {
    if (base == 8 && orig != 0) prefix = '0';
    if (base == 16) prefix = '0x';
  }
  prefix = '$sign$prefix';

  if (width > 256) width = 256;
  width = width <= numberSize ? 0 : width - numberSize;

  sb.write(prefix);
  for (var n = 0; n < width; n++) {
    sb.write('0');
  }
  for (var n = numberSize - 1; n >= 0; n--) {
    sb.write(digits[n]);
  }
}

/// Appends [data] as uppercase hexadecimal digits (`String::append_hex()`).
void appendHex(StringBuffer sb, List<int> data) {
  for (final b in data) {
    sb.write(_baseN[(b >> 4) & 0xF]);
    sb.write(_baseN[b & 0xF]);
  }
}

/// Pads [sb] with spaces to [n] characters (`String::pad_end()`).
void padEnd(StringBuffer sb, int n) {
  final size = sb.length;
  if (n > size) sb.write(' ' * (n - size));
}

/// `word_name_table`.
const _wordNameTable = [
  'db',
  'dw',
  'dd',
  'dq',
  'byte',
  'half',
  'word',
  'hword',
  'dword',
  'qword',
  'xword',
  'short',
  'long',
  'quad',
];

/// `ArchTraits::type_name_id_by_index()`: indexes of [_wordNameTable] of
/// 1, 2, 4 and 8 byte quantities.
List<int> _typeNameIdTable(Arch arch) => arch.isX86Family
    ? const [0, 1, 2, 3] // kDB, kDW, kDD, kDQ
    : const [4, 7, 6, 10]; // kByte, kHWord, kWord, kXWord

/// Provides formatting functionality to format operands, instructions, and
/// nodes (`Formatter`).
abstract final class Formatter {
  /// `default_padding_table` of `padding_from_options()`.
  static const _defaultPaddingTable = [44, 26];

  /// The padding of [group]: the one of [formatOptions] or the default
  /// (`padding_from_options()`).
  static int paddingFromOptions(
      FormatOptions formatOptions, FormatPaddingGroup group) {
    final padding = formatOptions.padding(group);
    return padding != 0 ? padding : _defaultPaddingTable[group.index];
  }

  /// `Operand::virt_id_to_index()`.
  static int _virtIdToIndex(int id) => id - Globals.kMinVirtId;

  /// Appends the name of [virtReg], or `%<index>` (`format_virt_reg_name()`).
  static void formatVirtRegName(StringBuffer sb, VirtReg virtReg) {
    final name = virtReg.name;
    if (name != null && name.isNotEmpty) {
      sb.write(name);
    } else {
      sb.write('%${_virtIdToIndex(virtReg.id)}');
    }
  }

  /// [formatVirtRegName] after [prefix]
  /// (`format_virt_reg_name_with_prefix()`).
  static void formatVirtRegNameWithPrefix(
      StringBuffer sb, String prefix, VirtReg vReg) {
    sb.write(prefix);
    formatVirtRegName(sb, vReg);
  }

  /// Appends a formatted [typeId] (`format_type_id()`).
  static void formatTypeId(StringBuffer sb, TypeId typeId) {
    if (typeId == TypeId.void_) {
      sb.write('void');
      return;
    }

    if (!typeId.isValid) {
      sb.write('unknown');
      return;
    }

    final typeSize = typeId.sizeInBytes;
    final scalarType = typeId.scalarType;

    final typeName = switch (scalarType) {
      TypeId.intPtr => 'intptr',
      TypeId.uintPtr => 'uintptr',
      TypeId.int8 => 'int8',
      TypeId.uint8 => 'uint8',
      TypeId.int16 => 'int16',
      TypeId.uint16 => 'uint16',
      TypeId.int32 => 'int32',
      TypeId.uint32 => 'uint32',
      TypeId.int64 => 'int64',
      TypeId.uint64 => 'uint64',
      TypeId.float32 => 'float32',
      TypeId.float64 => 'float64',
      TypeId.float80 => 'float80',
      TypeId.mask8 => 'mask8',
      TypeId.mask16 => 'mask16',
      TypeId.mask32 => 'mask32',
      TypeId.mask64 => 'mask64',
      TypeId.mmx32 => 'mmx32',
      TypeId.mmx64 => 'mmx64',
      _ => 'unknown',
    };

    final baseSize = scalarType.sizeInBytes;
    if (typeSize > baseSize) {
      final count = typeSize ~/ baseSize;
      sb.write('${typeName}x$count');
    } else {
      sb.write(typeName);
    }
  }

  /// Appends a formatted [featureId] (`format_feature()`): the name of an
  /// `X86Feature` id on x86 architectures and of an `ArmFeature` id on ARM
  /// architectures (see `CpuFeatures`).
  static void formatFeature(StringBuffer sb, Arch arch, int featureId) {
    if (arch.isX86Family) {
      X86Formatter.formatFeature(sb, featureId);
      return;
    }
    if (_isFamilyArm(arch)) {
      ArmFormatter.formatFeature(sb, featureId);
      return;
    }
    throw AsmJitException(AsmJitError.invalidArch, 'format_feature');
  }

  /// Label names and validity of the label ids of [emitter].
  static LabelManager? _labelManagerOf(Object? emitter) => switch (emitter) {
        BaseEmitter() => emitter.code.labelManager,
        A64CodeBuilder() => emitter.code.labelManager,
        BaseBuilder() => emitter.labelManager,
        _ => null,
      };

  /// Appends a formatted label (`format_label()`).
  ///
  /// The emitter is optional, but it's required to format named labels
  /// properly, otherwise the label is formatted as an anonymous one.
  static void formatLabel(
      StringBuffer sb, int formatFlags, Object? emitter, int labelId) {
    final lm = _labelManagerOf(emitter);
    if (lm != null) {
      if (labelId < 0 || labelId >= lm.labelCount) {
        sb.write('<InvalidLabel:${labelId & 0xFFFFFFFF}>');
        return;
      }

      final le = lm.getState(Label(labelId));
      final name = le.name;
      if (name != null && name.isNotEmpty) {
        if (le.hasParent) {
          final parentId = le.parentId;
          final pe = lm.getState(Label(parentId));
          final parentName = pe.name;
          if (parentName != null && parentName.isNotEmpty) {
            sb.write(parentName);
          } else {
            sb.write('L$parentId');
          }
          sb.write('.');
        }

        if (le.labelType == LabelType.anonymous) {
          sb.write('L$labelId@');
        }
        sb.write(name);
        return;
      }
    }

    sb.write('L$labelId');
  }

  /// Appends a formatted register (`format_register()`).
  static void formatRegister(StringBuffer sb, int formatFlags, Object? emitter,
      Arch arch, RegType regType, int regId) {
    if (arch.isX86Family) {
      X86Formatter.formatRegister(
          sb, formatFlags, emitter, arch, regType, regId);
      return;
    }
    if (arch.family == ArchFamily.arm) {
      A32Formatter.formatRegister(sb, regType, regId);
      return;
    }
    if (_isFamilyArm(arch)) {
      ArmFormatter.formatRegister(
          sb, formatFlags, emitter, arch, regType, regId);
      return;
    }
    if (arch.isRiscvFamily) {
      RVFormatter.formatRegisterType(sb, formatFlags, emitter, regType, regId);
      return;
    }
    throw AsmJitException(AsmJitError.invalidArch, 'format_register');
  }

  /// Appends a formatted operand (`format_operand()`): a register, a memory
  /// operand, an immediate (`int`, `double` or `Imm`) or a label.
  static void formatOperand(
      StringBuffer sb, int formatFlags, Object? emitter, Arch arch, Object op) {
    if (arch.isX86Family) {
      X86Formatter.formatOperand(sb, formatFlags, emitter, arch, op);
      return;
    }
    if (arch.family == ArchFamily.arm) {
      A32Formatter.formatOperand(sb, formatFlags, emitter, op);
      return;
    }
    if (_isFamilyArm(arch)) {
      ArmFormatter.formatOperand(sb, formatFlags, emitter, arch, op);
      return;
    }
    if (arch.isRiscvFamily) {
      RVFormatter.formatAnyOperand(sb, formatFlags, emitter, op);
      return;
    }
    throw AsmJitException(AsmJitError.invalidArch, 'format_operand');
  }

  /// Appends a formatted data-type (`format_data_type()`).
  static void formatDataType(
      StringBuffer sb, int formatFlags, Arch arch, TypeId typeId) {
    if (arch == Arch.unknown) {
      throw AsmJitException(AsmJitError.invalidArch, 'format_data_type');
    }

    final typeSize = typeId.sizeInBytes;
    if (typeSize == 0 || typeSize > 8) {
      throw AsmJitException(AsmJitError.invalidState, 'format_data_type');
    }

    final typeSizeLog2 = _ctz(typeSize);
    sb.write(_wordNameTable[_typeNameIdTable(arch)[typeSizeLog2]]);
  }

  /// `format_data_helper()`.
  static void _formatDataHelper(StringBuffer sb, String typeName, int typeSize,
      List<int> data, int itemCount) {
    sb.write('.');
    sb.write(typeName);
    sb.write(' ');

    var p = 0;
    for (var i = 0; i < itemCount; i++) {
      if (i != 0) sb.write(', ');

      var v = 0;
      for (var b = typeSize - 1; b >= 0; b--) {
        v = (v << 8) | (data[p + b] & 0xFF);
      }

      appendUint(sb, v, base: 16, width: typeSize * 2, alternate: true);
      p += typeSize;
    }
  }

  /// Appends formatted [data] of [itemCount] items of [typeId]
  /// (`format_data()`).
  static void formatData(StringBuffer sb, int formatFlags, Arch arch,
      TypeId typeId, List<int> data, int itemCount,
      [int repeatCount = 1]) {
    if (arch == Arch.unknown) {
      throw AsmJitException(AsmJitError.invalidArch, 'format_data');
    }

    var typeSize = typeId.sizeInBytes;
    if (typeSize == 0) {
      throw AsmJitException(AsmJitError.invalidState, 'format_data');
    }

    if ((typeSize & (typeSize - 1)) != 0) {
      itemCount *= typeSize;
      typeSize = 1;
    }

    while (typeSize > 8) {
      typeSize >>= 1;
      itemCount <<= 1;
    }

    final typeSizeLog2 = _ctz(typeSize);
    final wordName = _wordNameTable[_typeNameIdTable(arch)[typeSizeLog2]];

    if (repeatCount > 1) sb.write('.repeat $repeatCount ');

    _formatDataHelper(sb, wordName, typeSize, data, itemCount);
  }

  /// Appends a formatted instruction (`format_instruction()`): [instId] is
  /// the port's instruction id of [arch], [options] the `InstOptions` and
  /// [extraReg] the extra register of the instruction (`BaseInst`).
  static void formatInstruction(StringBuffer sb, int formatFlags,
      Object? emitter, Arch arch, int instId, List<Object> operands,
      {int options = 0, Object? extraReg}) {
    if (arch.isX86Family) {
      X86Formatter.formatInstruction(
          sb, formatFlags, emitter, arch, instId, operands,
          options: options, extraReg: extraReg);
      return;
    }
    if (arch.family == ArchFamily.aarch64) {
      A64Formatter.formatInstruction(
          sb, formatFlags, emitter, arch, instId, operands);
      return;
    }
    if (arch.isRiscvFamily) {
      RVFormatter.formatInstruction(
          sb, formatFlags, emitter, arch, instId, operands);
      return;
    }
    if (arch.family == ArchFamily.arm) {
      A32Formatter.formatInstruction(
          sb, formatFlags, emitter, instId, operands);
      return;
    }
    throw AsmJitException(AsmJitError.invalidArch, 'format_instruction');
  }

  // ---------------------------------------------------------------------------
  // Builder / Compiler
  // ---------------------------------------------------------------------------

  /// The architecture of [builder] (`builder->arch()`).
  static Arch _archOf(BaseBuilder builder) => switch (builder) {
        BaseCompiler() => builder.arch,
        A64CodeBuilder() => builder.env.arch,
        X86Builder() => builder.code.env.arch,
        A64Builder() => builder.code.env.arch,
        A32Builder() => builder.code.env.arch,
        _ => throw AsmJitException(AsmJitError.invalidArch, 'builder'),
      };

  /// `format_func_value()`.
  static void _formatFuncValue(
      StringBuffer sb, int formatFlags, BaseCompiler emitter, FuncValue value) {
    formatTypeId(sb, value.typeId);

    if (value.isAssigned) {
      sb.write('@');

      if (value.isIndirect) sb.write('[');

      // NOTE: It should be either reg or stack, but never both. We use two
      // IFs on purpose so if the FuncValue is both it would show in logs.
      if (value.isReg) {
        formatRegister(sb, formatFlags, emitter, emitter.arch,
            value.fullRegType, value.regId);
      }

      if (value.isStack) sb.write('[${value.stackOffset.toSigned(32)}]');

      if (value.isIndirect) sb.write(']');
    }
  }

  /// `format_func_value_pack()`; [virtRegs] are the virtual registers of an
  /// argument pack of a function node.
  static void _formatFuncValuePack(StringBuffer sb, int formatFlags,
      BaseCompiler cc, FuncValuePack pack, FuncNodeArgPack? virtRegs) {
    final count = pack.count();
    if (count == 0) {
      sb.write('void');
      return;
    }

    if (count > 1) sb.write('[');

    for (var valueIndex = 0; valueIndex < count; valueIndex++) {
      final value = pack[valueIndex];
      if (!value.isInitialized) break;

      if (valueIndex != 0) sb.write(', ');

      _formatFuncValue(sb, formatFlags, cc, value);

      if (virtRegs != null) {
        VirtReg? virtReg;
        const nullReg = '<none>';

        final vr = virtRegs[valueIndex];
        if (vr.isReg) virtReg = cc.virtRegById(vr.regId);

        sb.write(' ');

        if (virtReg != null) {
          formatVirtRegName(sb, virtReg);
        } else {
          sb.write(nullReg);
        }
      }
    }

    if (count > 1) sb.write(']');
  }

  /// `format_func_rets()`.
  static void _formatFuncRets(
      StringBuffer sb, int formatFlags, BaseCompiler cc, FuncDetail fd) {
    _formatFuncValuePack(sb, formatFlags, cc, fd.rets, null);
  }

  /// `format_func_args()`.
  static void _formatFuncArgs(StringBuffer sb, int formatFlags, BaseCompiler cc,
      FuncDetail fd, List<FuncNodeArgPack>? argPacks) {
    final argCount = fd.argCount;
    if (argCount == 0) {
      sb.write('void');
      return;
    }

    for (var argIndex = 0; argIndex < argCount; argIndex++) {
      if (argIndex != 0) sb.write(', ');
      _formatFuncValuePack(
          sb,
          formatFlags,
          cc,
          fd.args[argIndex],
          argPacks != null && argIndex < argPacks.length
              ? argPacks[argIndex]
              : null);
    }
  }

  /// Appends a formatted [node] of [builder] (`format_node()`).
  static void formatNode(StringBuffer sb, FormatOptions formatOptions,
      BaseBuilder builder, BaseNode node) {
    final flags = formatOptions.flags;
    if (node.position != 0 && formatOptions.hasFlag(FormatFlags.kPositions)) {
      sb.write('<${node.position.toString().padLeft(5, '0')}> ');
    }

    final startLineIndex = sb.length;

    switch (node.nodeType) {
      case NodeType.inst:
      case NodeType.jump:
        final instNode = node as InstNode;
        formatInstruction(sb, flags, builder, _archOf(builder), instNode.instId,
            instNode.operands,
            options: instNode.options, extraReg: instNode.extraReg);

      case NodeType.section:
        final sectionNode = node as SectionNode;
        sb.write('.section ${sectionNode.name}');

      case NodeType.label:
        final labelNode = node as LabelNode;
        formatLabel(sb, flags, builder, labelNode.labelId);
        sb.write(':');

      case NodeType.align:
        final alignNode = node as AlignNode;
        sb.write('.align ${alignNode.alignment} '
            '(${alignNode.alignMode == AlignMode.code ? 'code' : 'data'})');

      case NodeType.embedData:
        final embedNode = node as EmbedDataNode;
        final typeId = _dataTypeIdBySize(embedNode.typeSize);
        final itemCount = embedNode.data.length ~/ embedNode.typeSize;
        sb.write('.');
        formatDataType(sb, flags, _archOf(builder), typeId);
        sb.write(' {Count=$itemCount Repeat=1 '
            'TotalSize=${embedNode.data.length}}');

      case NodeType.embedLabel:
        final embedNode = node as EmbedLabelNode;
        sb.write('.label ');
        formatLabel(sb, flags, builder, embedNode.label.id);

      case NodeType.embedLabelDelta:
        final embedNode = node as EmbedLabelDeltaNode;
        sb.write('.label (');
        formatLabel(sb, flags, builder, embedNode.label.id);
        sb.write(' - ');
        formatLabel(sb, flags, builder, embedNode.base.id);
        sb.write(')');

      case NodeType.constPool:
        final constPoolNode = node as ConstPoolNode;
        sb.write('[ConstPool Size=${constPoolNode.size} '
            'Alignment=${constPoolNode.alignment}]');

      case NodeType.comment:
        final commentNode = node as CommentNode;
        sb.write('; ${commentNode.text}');
        return;

      case NodeType.sentinel:
        final sentinelNode = node as SentinelNode;
        final sentinelName = switch (sentinelNode.sentinelType) {
          SentinelType.funcEnd => '[FuncEnd]',
          _ => '[Sentinel]',
        };
        sb.write(sentinelName);

      case NodeType.func:
        final funcNode = node as FuncNode;
        if (builder is BaseCompiler) {
          formatLabel(sb, flags, builder, funcNode.labelId);
          sb.write(': ');

          _formatFuncRets(sb, flags, builder, funcNode.detail);
          sb.write(' Func(');
          _formatFuncArgs(
              sb, flags, builder, funcNode.detail, funcNode.argPacks);
          sb.write(')');
        }

      case NodeType.funcRet:
        final retNode = node as InstNode;
        sb.write('[FuncRet]');

        for (var i = 0; i < 2 && i < retNode.operands.length; i++) {
          final op = retNode.operands[i];
          if (!op.isNone) {
            sb.write(i == 0 ? ' ' : ', ');
            formatOperand(sb, flags, builder, _archOf(builder), op);
          }
        }

      case NodeType.invoke:
        final invokeNode = node as InstNode;
        formatInstruction(sb, flags, builder, _archOf(builder),
            invokeNode.instId, invokeNode.operands,
            options: invokeNode.options, extraReg: invokeNode.extraReg);

      default:
        sb.write('[UserNode:${node.nodeType.index}]');
    }

    final inlineComment = node.comment;
    if (inlineComment != null && inlineComment.isNotEmpty) {
      final requiredPadding =
          paddingFromOptions(formatOptions, FormatPaddingGroup.regularLine);
      final currentPadding = sb.length - startLineIndex;

      if (currentPadding < requiredPadding) {
        sb.write(' ' * (requiredPadding - currentPadding));
      }

      sb.write('; ');
      sb.write(inlineComment);
    }
  }

  /// Appends the formatted nodes of [builder] from [begin] (the first node
  /// by default) up to [end] (exclusive, the end of the list by default),
  /// each followed by '\n' (`format_node_list()`).
  static void formatNodeList(
      StringBuffer sb, FormatOptions formatOptions, BaseBuilder builder,
      [BaseNode? begin, BaseNode? end]) {
    var node = begin ?? builder.nodes.first;
    while (node != null && !identical(node, end)) {
      formatNode(sb, formatOptions, builder, node);
      sb.write('\n');
      node = node.next;
    }
  }

  /// `data_type_id_by_size_table`.
  static TypeId _dataTypeIdBySize(int size) => switch (size) {
        1 => TypeId.uint8,
        2 => TypeId.uint16,
        4 => TypeId.uint32,
        8 => TypeId.uint64,
        _ => TypeId.void_,
      };

  /// `Environment::is_family_arm()`.
  static bool _isFamilyArm(Arch arch) =>
      arch.family == ArchFamily.arm || arch.family == ArchFamily.aarch64;

  static int _ctz(int v) {
    var n = 0;
    while (v & 1 == 0 && n < 64) {
      v >>>= 1;
      n++;
    }
    return n;
  }
}

/// Hex dump helpers of the port (not part of upstream).
class AsmFormatter {
  /// Format a byte as two-digit hex.
  static String hex8(int value) {
    return (value & 0xFF).toRadixString(16).padLeft(2, '0');
  }

  /// Format a 16-bit value as hex.
  static String hex16(int value) {
    return (value & 0xFFFF).toRadixString(16).padLeft(4, '0');
  }

  /// Format a 32-bit value as hex.
  static String hex32(int value) {
    return (value & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  }

  /// Format a 64-bit value as hex.
  static String hex64(int value) {
    return value.toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }

  /// Format an address with prefix.
  static String formatAddress(int address) {
    return '0x${address.toRadixString(16)}';
  }

  /// Format bytes as hex string.
  static String formatBytes(List<int> bytes, {String separator = ' '}) {
    return bytes.map((b) => hex8(b)).join(separator);
  }

  /// Format bytes as a hex dump with optional address.
  static String hexDump(
    Uint8List bytes, {
    int baseAddress = 0,
    int bytesPerLine = 16,
    bool showAscii = true,
  }) {
    final lines = <String>[];

    for (int i = 0; i < bytes.length; i += bytesPerLine) {
      final end = (i + bytesPerLine).clamp(0, bytes.length);
      final chunk = bytes.sublist(i, end);

      final address = hex64(baseAddress + i);

      final hexPart = chunk.map((b) => hex8(b)).join(' ');
      final padding = '   ' * (bytesPerLine - chunk.length);

      String line = '$address  $hexPart$padding';

      if (showAscii) {
        final ascii = chunk.map((b) {
          // Printable ASCII range
          return (b >= 0x20 && b <= 0x7E) ? String.fromCharCode(b) : '.';
        }).join();
        line = '$line  |$ascii|';
      }

      lines.add(line);
    }

    return lines.join('\n');
  }

  /// Format a register name.
  static String formatReg(X86Gp reg) {
    return reg.toString();
  }

  /// Format a simple instruction with operands.
  static String formatInstruction(String mnemonic, List<String> operands) {
    if (operands.isEmpty) {
      return mnemonic;
    }
    return '$mnemonic ${operands.join(', ')}';
  }
}
