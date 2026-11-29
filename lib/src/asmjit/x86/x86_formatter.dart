/// AsmJit x86/x64 Formatter
///
/// Port of asmjit/x86/x86formatter.cpp (`x86::FormatterInternal`):
/// registers, operands (memory operands, immediates and labels), the
/// explanation of immediates (`FormatFlags.kExplainImms`) and instructions
/// with their options (`{vex}`, `lock`, `rep`, AVX-512 `{k}{z}`, `{1toN}`,
/// `{sae}` and embedded rounding).
///
/// Operands are the port's operand objects (registers, [X86Mem],
/// [X86RipMem], `int` / [Imm] immediates and labels), read in upstream's
/// terms (register type and id, memory base/index types, ...) as
/// x86_emit.dart does.
library;

import '../core/arch.dart';
import '../core/compiler.dart';
import '../core/formatter.dart';
import '../core/globals.dart';
import '../core/labels.dart';
import '../core/reg_type.dart';
import '../runtime/cpuinfo.dart' show X86Feature;
import 'x86.dart';
import 'x86_emit.dart' show X86EmitOptions;
import 'x86_inst_db.g.dart';
import 'x86_operands.dart';

typedef _IO = X86EmitOptions;

/// `RegFormatInfo::TypeEntry` strings by upstream `RegType` value.
const Map<int, String> _typeStrings = {
  31: 'rip', // kPC
  2: 'gpb', // kGp8Lo
  3: 'gpb.hi', // kGp8Hi
  4: 'gpw', // kGp16
  5: 'gpd', // kGp32
  6: 'gpq', // kGp64
  11: 'xmm', // kVec128
  12: 'ymm', // kVec256
  13: 'zmm', // kVec512
  16: 'k', // kMask
  28: 'mm', // kX86_Mm
  25: 'seg', // kSegment
  26: 'cr', // kControl
  27: 'dr', // kDebug
  29: 'st', // kX86_St
  30: 'bnd', // kX86_Bnd
  17: 'tmm', // kTile
};

/// `RegFormatInfo::NameEntry`: register count, name format (`%u` is the
/// id) and the special names (the first ids) by upstream `RegType` value.
const Map<int, (int, String, String, List<String>)> _nameEntries = {
  31: (1, 'rip', '', ['rip']), // kPC
  2: (32, 'r', 'b', ['al', 'cl', 'dl', 'bl', 'spl', 'bpl', 'sil', 'dil']),
  3: (4, 'r', 'h', ['ah', 'ch', 'dh', 'bh']), // kGp8Hi
  4: (32, 'r', 'w', ['ax', 'cx', 'dx', 'bx', 'sp', 'bp', 'si', 'di']),
  5: (32, 'r', 'd', ['eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi']),
  6: (32, 'r', '', ['rax', 'rcx', 'rdx', 'rbx', 'rsp', 'rbp', 'rsi', 'rdi']),
  11: (32, 'xmm', '', []), // kVec128
  12: (32, 'ymm', '', []), // kVec256
  13: (32, 'zmm', '', []), // kVec512
  16: (8, 'k', '', []), // kMask
  28: (8, 'mm', '', []), // kX86_Mm
  25: (7, 'seg', '', ['n/a', 'es', 'cs', 'ss', 'ds', 'fs', 'gs']), // kSegment
  26: (16, 'cr', '', []), // kControl
  27: (16, 'dr', '', []), // kDebug
  29: (8, 'st', '', []), // kX86_St
  30: (4, 'bnd', '', []), // kX86_Bnd
  17: (8, 'tmm', '', []), // kTile
};

/// Names of the segment registers (`name_strings + 224 + seg * 4`).
const _segmentNames = ['n/a', 'es', 'cs', 'ss', 'ds', 'fs', 'gs', 'n/a'];

/// `RegType::kMaxValue`.
const int _kRegTypeMaxValue = 31;

/// `get_address_size_string()`.
String _getAddressSizeString(int size) => switch (size) {
      1 => 'byte ptr ',
      2 => 'word ptr ',
      4 => 'dword ptr ',
      6 => 'fword ptr ',
      8 => 'qword ptr ',
      10 => 'tbyte ptr ',
      16 => 'xmmword ptr ',
      32 => 'ymmword ptr ',
      64 => 'zmmword ptr ',
      _ => '',
    };

/// Upstream `RegType` value of a register operand.
int _regTypeOf(BaseReg r) => r is X86Gp
    ? (r.isHighByte
        ? RegType.gp8Hi.value
        : switch (r.bits) {
            8 => RegType.gp8Lo.value,
            16 => RegType.gp16.value,
            32 => RegType.gp32.value,
            _ => RegType.gp64.value,
          })
    : r.type.value;

/// The size of a register operand (`Reg::size()`).
int _regSizeOf(BaseReg r) => r is X86Gp ? r.bits ~/ 8 : r.size;

/// `x86::FormatterInternal`.
abstract final class X86Formatter {
  /// `feature_string_data` / `feature_string_index` of `format_feature()`
  /// (the `CpuFeatures::X86` names and `<Unknown>`).
  static const List<String> _featureStrings = [
    'None',
    'MT',
    'NX',
    'ADX',
    'ALTMOVCR8',
    'APX_F',
    'BMI',
    'BMI2',
    'CET_IBT',
    'CET_SS',
    'CET_SSS',
    'CLDEMOTE',
    'CLFLUSH',
    'CLFLUSHOPT',
    'CLWB',
    'CLZERO',
    'CMOV',
    'CMPCCXADD',
    'CMPXCHG16B',
    'CMPXCHG8B',
    'ENCLV',
    'ENQCMD',
    'ERMS',
    'FSGSBASE',
    'FSRM',
    'FSRC',
    'FSRS',
    'FXSR',
    'FXSROPT',
    'FZRM',
    'HRESET',
    'I486',
    'INVLPGB',
    'LAHFSAHF',
    'LAM',
    'LWP',
    'LZCNT',
    'MCOMMIT',
    'MONITOR',
    'MONITORX',
    'MOVBE',
    'MOVDIR64B',
    'MOVDIRI',
    'MOVRS',
    'MPX',
    'MSR',
    'MSRLIST',
    'MSR_IMM',
    'MSSE',
    'OSXSAVE',
    'OSPKE',
    'PCONFIG',
    'POPCNT',
    'PREFETCHI',
    'PREFETCHW',
    'PREFETCHWT1',
    'PTWRITE',
    'RAO_INT',
    'RMPQUERY',
    'RDPID',
    'RDPRU',
    'RDRAND',
    'RDSEED',
    'RDTSC',
    'RDTSCP',
    'RTM',
    'SEAM',
    'SERIALIZE',
    'SEV',
    'SEV_ES',
    'SEV_SNP',
    'SKINIT',
    'SMAP',
    'SME',
    'SMEP',
    'SMX',
    'SVM',
    'TBM',
    'TSE',
    'TSXLDTRK',
    'UINTR',
    'VMX',
    'WAITPKG',
    'WBNOINVD',
    'WRMSRNS',
    'XSAVE',
    'XSAVEC',
    'XSAVEOPT',
    'XSAVES',
    'FPU',
    'MMX',
    'MMX2',
    '3DNOW',
    '3DNOW2',
    'GEODE',
    'SSE',
    'SSE2',
    'SSE3',
    'SSSE3',
    'SSE4_1',
    'SSE4_2',
    'SSE4A',
    'PCLMULQDQ',
    'AVX',
    'AVX2',
    'AVX_IFMA',
    'AVX_NE_CONVERT',
    'AVX_VNNI',
    'AVX_VNNI_INT16',
    'AVX_VNNI_INT8',
    'F16C',
    'FMA',
    'FMA4',
    'XOP',
    'AVX512_BF16',
    'AVX512_BITALG',
    'AVX512_BW',
    'AVX512_CD',
    'AVX512_DQ',
    'AVX512_F',
    'AVX512_FP16',
    'AVX512_IFMA',
    'AVX512_VBMI',
    'AVX512_VBMI2',
    'AVX512_VL',
    'AVX512_VNNI',
    'AVX512_VP2INTERSECT',
    'AVX512_VPOPCNTDQ',
    'AESNI',
    'GFNI',
    'SHA',
    'SHA512',
    'SM3',
    'SM4',
    'VAES',
    'VPCLMULQDQ',
    'KL',
    'AESKLE',
    'AESKLEWIDE_KL',
    'AVX10_1',
    'AVX10_2',
    'AMX_AVX512',
    'AMX_BF16',
    'AMX_COMPLEX',
    'AMX_FP16',
    'AMX_FP8',
    'AMX_INT8',
    'AMX_MOVRS',
    'AMX_TF32',
    'AMX_TILE',
    'AMX_TRANSPOSE',
    '<Unknown>',
  ];

  /// Appends the name of the [X86Feature] [featureId] (`format_feature()`).
  ///
  /// As upstream, ids above `X86Feature.kMaxValue` (which is `kAMX_TILE`,
  /// not the last id) are formatted as `AMX_TRANSPOSE`, not `<Unknown>`.
  static void formatFeature(StringBuffer sb, int featureId) {
    final id = featureId & 0xFFFFFFFF;
    const limit = X86Feature.kMaxValue + 1;
    sb.write(_featureStrings[id < limit ? id : limit]);
  }

  /// Appends a formatted register of upstream type [type] and [id]
  /// (`format_register()`).
  static void formatRegister(StringBuffer sb, int formatFlags, Object? emitter,
          Arch arch, RegType type, int id) =>
      _formatRegister(sb, formatFlags, emitter, arch, type.value, id);

  static void _formatRegister(StringBuffer sb, int formatFlags, Object? emitter,
      Arch arch, int type, int id) {
    if (id >= Globals.kMinVirtId) {
      if (emitter is BaseCompiler) {
        final virtReg = emitter.virtRegById(id);
        if (virtReg != null) {
          Formatter.formatVirtRegName(sb, virtReg);

          final virtType = virtReg.signature.regType;
          final formatType = (formatFlags & FormatFlags.kRegType) != 0 ||
              ((formatFlags & FormatFlags.kRegCasts) != 0 && virtType != type);

          if (formatType && type <= _kRegTypeMaxValue) {
            final typeString = _typeStrings[type];
            if (typeString != null) sb.write('@$typeString');
          }

          return;
        }
      }
    }

    if (type <= _kRegTypeMaxValue) {
      final nameEntry = _nameEntries[type];

      if (nameEntry != null) {
        final (count, prefix, suffix, special) = nameEntry;
        if (id >= 0 && id < special.length) {
          sb.write(special[id]);
          return;
        }

        if (id >= 0 && id < count) {
          sb.write('$prefix$id$suffix');
          return;
        }
      }

      final typeString = _typeStrings[type];
      if (typeString != null) {
        sb.write('$typeString@${id & 0xFFFFFFFF}');
        return;
      }
    }

    sb.write('<Reg-$type>?${id & 0xFFFFFFFF}');
  }

  /// Appends a formatted operand (`format_operand()`).
  static void formatOperand(
      StringBuffer sb, int formatFlags, Object? emitter, Arch arch, Object op) {
    if (op is BaseReg) {
      _formatRegister(sb, formatFlags, emitter, arch, _regTypeOf(op), op.id);
      return;
    }

    if (op is X86Mem || op is X86RipMem) {
      // The memory operand in upstream's terms.
      final int size;
      final int seg;
      final int addrType;
      final Label? baseLabel;
      final BaseReg? base;
      final BaseReg? index;
      final int shift;
      final int offset;
      if (op is X86Mem) {
        size = op.size;
        seg = op.segment == null ? 0 : op.segment!.index + 1;
        addrType = op.addrType;
        baseLabel = op.label;
        base = op.base;
        index = op.index;
        shift = switch (op.scale) { 2 => 1, 4 => 2, 8 => 3, _ => 0 };
        offset = op.displacement;
      } else {
        op as X86RipMem;
        size = op.size;
        seg = 0;
        addrType = 0;
        baseLabel = op.label;
        base = null;
        index = null;
        shift = 0;
        offset = op.displacement;
      }
      // X86RipMem without a label: base is RIP (`RegType::kPC`, id 0).
      final hasRipBase = op is X86RipMem && baseLabel == null;
      final hasBase = baseLabel != null || base != null || hasRipBase;
      final hasIndex = index != null;

      sb.write(_getAddressSizeString(size));

      // Segment override prefix.
      if (seg != 0 && seg < 7) sb.write('${_segmentNames[seg]}:');

      sb.write('[');
      switch (addrType) {
        case 1:
          sb.write('abs ');
        case 2:
          sb.write('rel ');
      }

      var opSign = '';
      if (hasBase) {
        opSign = '+';
        if (baseLabel != null) {
          Formatter.formatLabel(sb, formatFlags, emitter, baseLabel.id);
        } else if (hasRipBase) {
          _formatRegister(sb, formatFlags, emitter, arch, RegType.pc.value, 0);
        } else {
          var modifiedFlags = formatFlags;
          if (op is X86Mem && op.regHome) {
            sb.write('&');
            modifiedFlags &= ~FormatFlags.kRegCasts;
          }
          _formatRegister(
              sb, modifiedFlags, emitter, arch, _regTypeOf(base!), base.id);
        }
      }

      if (hasIndex) {
        if (opSign.isNotEmpty) sb.write(opSign);

        opSign = '+';
        _formatRegister(
            sb, formatFlags, emitter, arch, _regTypeOf(index), index.id);
        if (shift != 0) sb.write('*${1 << shift}');
      }

      var off = offset;
      if (off != 0 || !(hasBase || hasIndex)) {
        if (off < 0) {
          opSign = '-';
          off = -off;
        }

        if (opSign.isNotEmpty) sb.write(opSign);

        var base = 10;
        if ((formatFlags & FormatFlags.kHexOffsets) != 0 &&
            (off < 0 || off > 9)) {
          sb.write('0x');
          base = 16;
        }

        appendUint(sb, off, base: base);
      }

      sb.write(']');
      return;
    }

    if (op is int || op is Imm) {
      final val = op is Imm ? op.value : op as int;

      if ((formatFlags & FormatFlags.kHexImms) != 0 && (val < 0 || val > 9)) {
        sb.write('0x');
        appendUint(sb, val, base: 16);
      } else {
        appendInt(sb, val);
      }
      return;
    }

    if (op is Label) {
      Formatter.formatLabel(sb, formatFlags, emitter, op.id);
      return;
    }
    if (op is LabelOp) {
      Formatter.formatLabel(sb, formatFlags, emitter, op.label.id);
      return;
    }

    sb.write('<None>');
  }

  // ---------------------------------------------------------------------------
  // Format Immediate (Extension)
  // ---------------------------------------------------------------------------

  static const _kImmCharStart = '{';
  static const _kImmCharEnd = '}';
  static const _kImmCharOr = '|';

  /// `FormatterInternal_format_imm_shuf()`.
  static void _formatImmShuf(StringBuffer sb, int imm8, int bits, int count) {
    final mask = (1 << bits) - 1;
    final lastPredicateShift = bits * (count - 1);

    for (var i = 0; i < count; i++, imm8 = (imm8 << bits) & 0xFFFFFFFF) {
      final index = (imm8 >> lastPredicateShift) & mask;
      sb.write(i == 0 ? _kImmCharStart : _kImmCharOr);
      sb.write(index);
    }

    sb.write(_kImmCharEnd);
  }

  /// `FormatterInternal_format_imm_bits()`.
  static void _formatImmBits(
      StringBuffer sb, int imm8, List<_ImmBits> bits, int count) {
    var n = 0;

    for (var i = 0; i < count; i++) {
      final spec = bits[i];

      final value = (imm8 & spec.mask) >> spec.shift;
      final String str;

      switch (spec.mode) {
        case _ImmBits.kModeLookup:
          str = spec.text[value];
        default: // _ImmBits.kModeFormat
          str = spec.text[0].replaceAll('%d', '$value');
      }

      if (str.isEmpty) continue;

      sb.write(++n == 1 ? _kImmCharStart : _kImmCharOr);
      sb.write(str);
    }

    if (n != 0) sb.write(_kImmCharEnd);
  }

  /// `FormatterInternal_format_imm_text()`.
  static void _formatImmText(
      StringBuffer sb, int imm8, int bits, int advance, List<String> text,
      [int count = 1]) {
    final mask = (1 << bits) - 1;
    var pos = 0;

    for (var i = 0; i < count; i++, imm8 >>= bits, pos += advance) {
      final value = (imm8 & mask) + pos;
      sb.write(i == 0 ? _kImmCharStart : _kImmCharOr);
      sb.write(text[value]);
    }

    sb.write(_kImmCharEnd);
  }

  static const _vcmpx = [
    'EQ_OQ', 'LT_OS', 'LE_OS', 'UNORD_Q', 'NEQ_UQ', 'NLT_US', 'NLE_US', //
    'ORD_Q', 'EQ_UQ', 'NGE_US', 'NGT_US', 'FALSE_OQ', 'NEQ_OQ', 'GE_OS',
    'GT_OS', 'TRUE_UQ', 'EQ_OS', 'LT_OQ', 'LE_OQ', 'UNORD_S', 'NEQ_US',
    'NLT_UQ', 'NLE_UQ', 'ORD_S', 'EQ_US', 'NGE_UQ', 'NGT_UQ', 'FALSE_OS',
    'NEQ_OS', 'GE_OQ', 'GT_OQ', 'TRUE_US',
  ];

  // Why to make it compatible...
  static const _vpcmpx = [
    'EQ', 'LT', 'LE', 'FALSE', 'NEQ', 'GE', 'GT', 'TRUE' //
  ];
  static const _vpcomx = [
    'LT', 'LE', 'GT', 'GE', 'EQ', 'NEQ', 'FALSE', 'TRUE' //
  ];

  static const _vshufpd = [
    'A0', 'A1', 'B0', 'B1', 'A2', 'A3', 'B2', 'B3', 'A4', 'A5', 'B4', 'B5', //
    'A6', 'A7', 'B6', 'B7',
  ];
  static const _vshufps = [
    'A0', 'A1', 'A2', 'A3', 'A0', 'A1', 'A2', 'A3', 'B0', 'B1', 'B2', 'B3', //
    'B0', 'B1', 'B2', 'B3',
  ];

  static const _vfpclassxx = [
    _ImmBits(0x07, 0, _ImmBits.kModeLookup, [
      'QNAN', '+0', '-0', '+INF', '-INF', 'DENORMAL', '-FINITE', 'SNAN' //
    ]),
  ];

  static const _vfixupimmxx = [
    _ImmBits(0x01, 0, _ImmBits.kModeLookup, ['', '+INF_IE']),
    _ImmBits(0x02, 1, _ImmBits.kModeLookup, ['', '-VE_IE']),
    _ImmBits(0x04, 2, _ImmBits.kModeLookup, ['', '-INF_IE']),
    _ImmBits(0x08, 3, _ImmBits.kModeLookup, ['', 'SNAN_IE']),
    _ImmBits(0x10, 4, _ImmBits.kModeLookup, ['', 'ONE_IE']),
    _ImmBits(0x20, 5, _ImmBits.kModeLookup, ['', 'ONE_ZE']),
    _ImmBits(0x40, 6, _ImmBits.kModeLookup, ['', 'ZERO_IE']),
    _ImmBits(0x80, 7, _ImmBits.kModeLookup, ['', 'ZERO_ZE']),
  ];

  static const _vgetmantxx = [
    _ImmBits(0x03, 0, _ImmBits.kModeLookup,
        ['[1, 2)', '[.5, 2)', '[.5, 1)', '[.75, 1.5)']),
    _ImmBits(0x04, 2, _ImmBits.kModeLookup, ['', 'NO_SIGN']),
    _ImmBits(0x08, 3, _ImmBits.kModeLookup, ['', 'QNAN_IF_SIGN']),
  ];

  static const _vmpsadbw = [
    _ImmBits(0x40, 6, _ImmBits.kModeLookup, ['BLK1[4]', 'BLK1[5]']),
    _ImmBits(0x30, 4, _ImmBits.kModeLookup,
        ['BLK2[4]', 'BLK2[5]', 'BLK2[6]', 'BLK2[7]']),
    _ImmBits(0x04, 2, _ImmBits.kModeLookup, ['BLK1[0]', 'BLK1[1]']),
    _ImmBits(0x03, 0, _ImmBits.kModeLookup,
        ['BLK2[0]', 'BLK2[1]', 'BLK2[2]', 'BLK2[3]']),
  ];

  static const _vpclmulqdq = [
    _ImmBits(0x10, 4, _ImmBits.kModeLookup, ['LQ', 'HQ']),
    _ImmBits(0x01, 0, _ImmBits.kModeLookup, ['LQ', 'HQ']),
  ];

  static const _vperm2x128 = [
    _ImmBits(0xB0, 4, _ImmBits.kModeLookup, [
      'A0', 'A1', 'B0', 'B1', '', '', '', '', '0', '0', '0', '0' //
    ]),
    _ImmBits(0x0B, 0, _ImmBits.kModeLookup, [
      'A0', 'A1', 'B0', 'B1', '', '', '', '', '0', '0', '0', '0' //
    ]),
  ];

  static const _vrangexx = [
    _ImmBits(0x0C, 2, _ImmBits.kModeLookup,
        ['SIGN_A', 'SIGN_B', 'SIGN_0', 'SIGN_1']),
    _ImmBits(
        0x03, 0, _ImmBits.kModeLookup, ['MIN', 'MAX', 'MIN_ABS', 'MAX_ABS']),
  ];

  static const _vreducexxVrndscalexx = [
    _ImmBits(0x07, 0, _ImmBits.kModeLookup,
        ['', '', '', '', 'ROUND', 'FLOOR', 'CEIL', 'TRUNC']),
    _ImmBits(0x08, 3, _ImmBits.kModeLookup, ['', 'SAE']),
    _ImmBits(0xF0, 4, _ImmBits.kModeFormat, ['LEN=%d']),
  ];

  static const _vroundxx = [
    _ImmBits(0x07, 0, _ImmBits.kModeLookup,
        ['ROUND', 'FLOOR', 'CEIL', 'TRUNC', 'CURRENT', '', '', '']),
    _ImmBits(0x08, 3, _ImmBits.kModeLookup, ['', 'SUPPRESS']),
  ];

  /// `FormatterInternal_explain_const()`.
  static void _explainConst(
      StringBuffer sb, int formatFlags, int instId, int vecSize, int imm) {
    final u8 = imm & 0xFF;
    switch (instId) {
      case X86InstId.kVblendpd:
      case X86InstId.kBlendpd:
        _formatImmShuf(sb, u8, 1, vecSize ~/ 8);

      case X86InstId.kVblendps:
      case X86InstId.kBlendps:
        _formatImmShuf(sb, u8, 1, vecSize ~/ 4);

      case X86InstId.kVcmppd:
      case X86InstId.kVcmpps:
      case X86InstId.kVcmpsd:
      case X86InstId.kVcmpss:
        _formatImmText(sb, u8, 5, 0, _vcmpx);

      case X86InstId.kCmppd:
      case X86InstId.kCmpps:
      case X86InstId.kCmpsd:
      case X86InstId.kCmpss:
        _formatImmText(sb, u8, 3, 0, _vcmpx);

      case X86InstId.kVdbpsadbw:
        _formatImmShuf(sb, u8, 2, 4);

      case X86InstId.kVdppd:
      case X86InstId.kVdpps:
      case X86InstId.kDppd:
      case X86InstId.kDpps:
        _formatImmShuf(sb, u8, 1, 8);

      case X86InstId.kVmpsadbw:
      case X86InstId.kMpsadbw:
        _formatImmBits(
            sb, u8, _vmpsadbw, (vecSize ~/ 8) < 4 ? vecSize ~/ 8 : 4);

      case X86InstId.kVpblendw:
      case X86InstId.kPblendw:
        _formatImmShuf(sb, u8, 1, 8);

      case X86InstId.kVpblendd:
        _formatImmShuf(sb, u8, 1, (vecSize ~/ 4) < 8 ? vecSize ~/ 4 : 8);

      case X86InstId.kVpclmulqdq:
      case X86InstId.kPclmulqdq:
        _formatImmBits(sb, u8, _vpclmulqdq, _vpclmulqdq.length);

      case X86InstId.kVroundpd:
      case X86InstId.kVroundps:
      case X86InstId.kVroundsd:
      case X86InstId.kVroundss:
      case X86InstId.kRoundpd:
      case X86InstId.kRoundps:
      case X86InstId.kRoundsd:
      case X86InstId.kRoundss:
        _formatImmBits(sb, u8, _vroundxx, _vroundxx.length);

      case X86InstId.kVshufpd:
      case X86InstId.kShufpd:
        _formatImmText(
            sb, u8, 1, 2, _vshufpd, (vecSize ~/ 8) < 8 ? vecSize ~/ 8 : 8);

      case X86InstId.kVshufps:
      case X86InstId.kShufps:
        _formatImmText(sb, u8, 2, 4, _vshufps, 4);

      case X86InstId.kVcvtps2ph:
        _formatImmBits(sb, u8, _vroundxx, 1);

      case X86InstId.kVperm2f128:
      case X86InstId.kVperm2i128:
        _formatImmBits(sb, u8, _vperm2x128, _vperm2x128.length);

      case X86InstId.kVpermilpd:
        _formatImmShuf(sb, u8, 1, vecSize ~/ 8);

      case X86InstId.kVpermilps:
        _formatImmShuf(sb, u8, 2, 4);

      case X86InstId.kVpshufd:
      case X86InstId.kPshufd:
        _formatImmShuf(sb, u8, 2, 4);

      case X86InstId.kVpshufhw:
      case X86InstId.kVpshuflw:
      case X86InstId.kPshufhw:
      case X86InstId.kPshuflw:
      case X86InstId.kPshufw:
        _formatImmShuf(sb, u8, 2, 4);

      case X86InstId.kVfixupimmpd:
      case X86InstId.kVfixupimmps:
      case X86InstId.kVfixupimmsd:
      case X86InstId.kVfixupimmss:
        _formatImmBits(sb, u8, _vfixupimmxx, _vfixupimmxx.length);

      case X86InstId.kVfpclasspd:
      case X86InstId.kVfpclassps:
      case X86InstId.kVfpclasssd:
      case X86InstId.kVfpclassss:
        _formatImmBits(sb, u8, _vfpclassxx, _vfpclassxx.length);

      case X86InstId.kVgetmantpd:
      case X86InstId.kVgetmantps:
      case X86InstId.kVgetmantsd:
      case X86InstId.kVgetmantss:
        _formatImmBits(sb, u8, _vgetmantxx, _vgetmantxx.length);

      case X86InstId.kVpcmpb:
      case X86InstId.kVpcmpd:
      case X86InstId.kVpcmpq:
      case X86InstId.kVpcmpw:
      case X86InstId.kVpcmpub:
      case X86InstId.kVpcmpud:
      case X86InstId.kVpcmpuq:
      case X86InstId.kVpcmpuw:
        _formatImmText(sb, u8, 3, 0, _vpcmpx);

      case X86InstId.kVpcomb:
      case X86InstId.kVpcomd:
      case X86InstId.kVpcomq:
      case X86InstId.kVpcomw:
      case X86InstId.kVpcomub:
      case X86InstId.kVpcomud:
      case X86InstId.kVpcomuq:
      case X86InstId.kVpcomuw:
        _formatImmText(sb, u8, 3, 0, _vpcomx);

      case X86InstId.kVpermq:
      case X86InstId.kVpermpd:
        _formatImmShuf(sb, u8, 2, 4);

      case X86InstId.kVpternlogd:
      case X86InstId.kVpternlogq:
        _formatImmShuf(sb, u8, 1, 8);

      case X86InstId.kVrangepd:
      case X86InstId.kVrangeps:
      case X86InstId.kVrangesd:
      case X86InstId.kVrangess:
        _formatImmBits(sb, u8, _vrangexx, _vrangexx.length);

      case X86InstId.kVreducepd:
      case X86InstId.kVreduceps:
      case X86InstId.kVreducesd:
      case X86InstId.kVreducess:
      case X86InstId.kVrndscalepd:
      case X86InstId.kVrndscaleps:
      case X86InstId.kVrndscalesd:
      case X86InstId.kVrndscaless:
        _formatImmBits(
            sb, u8, _vreducexxVrndscalexx, _vreducexxVrndscalexx.length);

      case X86InstId.kVshuff32x4:
      case X86InstId.kVshuff64x2:
      case X86InstId.kVshufi32x4:
      case X86InstId.kVshufi64x2:
        final count = (vecSize ~/ 16) > 2 ? vecSize ~/ 16 : 2;
        final bits = count <= 2 ? 1 : 2;
        _formatImmShuf(sb, u8, bits, count);

      default:
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // Format Instruction
  // ---------------------------------------------------------------------------

  /// Name of [instId] (`InstInternal::inst_id_to_string()`), with the alias
  /// format with [aliases] (`InstStringifyOptions::kAliases`).
  static String instName(int instId, {bool aliases = false}) {
    final name = kX86InstDb[instId].name;
    return aliases ? (kX86InstAliasFormats[instId] ?? name) : name;
  }

  /// Appends a formatted instruction (`format_instruction()`): [instId] is
  /// an [X86InstId], [options] its [X86EmitOptions] and [extraReg] its extra
  /// register (AVX-512 `{k}` selector or REP counter).
  static void formatInstruction(StringBuffer sb, int formatFlags,
      Object? emitter, Arch arch, int instId, List<Object> operands,
      {int options = 0, Object? extraReg}) {
    final extra = extraReg is BaseReg ? extraReg : null;

    // Format instruction options and instruction mnemonic.
    if (instId >= 0 && instId < kX86InstDb.length) {
      // VEX|EVEX options.
      if ((options & _IO.kX86_Vex) != 0) sb.write('{vex} ');
      if ((options & _IO.kX86_Vex3) != 0) sb.write('{vex3} ');
      if ((options & _IO.kX86_Evex) != 0) sb.write('{evex} ');

      // MOD/RM and MOD/MR options
      if ((options & _IO.kX86_ModRM) != 0) {
        sb.write('{modrm} ');
      } else if ((options & _IO.kX86_ModMR) != 0) {
        sb.write('{modmr} ');
      }

      // SHORT|LONG options.
      if ((options & _IO.kShortForm) != 0) sb.write('short ');
      if ((options & _IO.kLongForm) != 0) sb.write('long ');

      // LOCK|XACQUIRE|XRELEASE options.
      if ((options & _IO.kX86_XAcquire) != 0) sb.write('xacquire ');
      if ((options & _IO.kX86_XRelease) != 0) sb.write('xrelease ');
      if ((options & _IO.kX86_Lock) != 0) sb.write('lock ');

      // REP|REPNE options.
      if ((options & (_IO.kX86_Rep | _IO.kX86_Repne)) != 0) {
        sb.write((options & _IO.kX86_Rep) != 0 ? 'rep ' : 'repnz ');
        if (extra != null) {
          sb.write('{');
          formatOperand(sb, formatFlags, emitter, arch, extra);
          sb.write('} ');
        }
      }

      // REX options.
      if ((options & _IO.kX86_Rex) != 0) sb.write('rex ');

      sb.write(instName(instId,
          aliases: (formatFlags & FormatFlags.kShowAliases) != 0));
    } else {
      sb.write('[InstId=#${instId & 0xFFFFFFFF}]');
    }

    for (var i = 0; i < operands.length; i++) {
      final op = operands[i];

      if (op is NoneOperand) break;

      sb.write(i == 0 ? ' ' : ', ');
      formatOperand(sb, formatFlags, emitter, arch, op);

      if ((op is int || op is Imm) &&
          (formatFlags & FormatFlags.kExplainImms) != 0) {
        var vecSize = 16;
        for (final o in operands) {
          if (o is BaseReg) {
            final size = _regSizeOf(o);
            if (size > vecSize) vecSize = size;
          }
        }
        _explainConst(
            sb, formatFlags, instId, vecSize, op is Imm ? op.value : op as int);
      }

      // Support AVX-512 masking - {k}{z}.
      if (i == 0) {
        if (extra != null && extra.group == RegGroup.mask) {
          sb.write(' {');
          _formatRegister(
              sb, formatFlags, emitter, arch, _regTypeOf(extra), extra.id);
          sb.write('}');

          if ((options & _IO.kX86_ZMask) != 0) sb.write('{z}');
        } else if ((options & _IO.kX86_ZMask) != 0) {
          sb.write(' {z}');
        }
      }

      // Support AVX-512 broadcast - {1tox}.
      final broadcast = op is X86Mem
          ? op.broadcast
          : op is X86RipMem
              ? op.broadcast
              : 0;
      if (broadcast != 0) sb.write(' {1to${1 << broadcast}}');
    }

    // Support AVX-512 embedded rounding and suppress-all-exceptions {sae}.
    if ((options & (_IO.kX86_ER | _IO.kX86_SAE)) != 0) {
      if ((options & _IO.kX86_ER) != 0) {
        final bits = (options & _IO.kX86_ERMask) >> 21;

        const roundingModes = ['rn', 'rd', 'ru', 'rz'];
        sb.write(', {${roundingModes[bits]}-sae}');
      } else {
        sb.write(', {sae}');
      }
    }
  }
}

/// `ImmBits`: a bit field of an immediate and its text.
final class _ImmBits {
  static const int kModeLookup = 0;
  static const int kModeFormat = 1;

  final int mask;
  final int shift;
  final int mode;

  /// The packed strings of upstream (one per value of the field), or the
  /// format of [kModeFormat].
  final List<String> text;

  const _ImmBits(this.mask, this.shift, this.mode, this.text);
}
