/// AsmJit AArch64 Formatter
///
/// Port of asmjit/arm/armformatter.cpp (`arm::FormatterInternal`: condition
/// codes, shift operations, registers and operands) and
/// asmjit/arm/a64formatter.cpp (`a64::FormatterInternal`: instructions).
///
/// Operands are the port's operand objects ([A64Gp], [A64Vec], [A64Mem],
/// `int` / `double` / [Imm] immediates, [A64ShiftOp] and [A64Cond], which
/// upstream passes as immediates, and labels), read in upstream's terms as
/// a64_emit.dart does.
library;

import 'dart:typed_data';

import '../core/arch.dart';
import '../core/compiler.dart';
import '../core/error.dart';
import '../core/formatter.dart';
import '../core/globals.dart';
import '../core/labels.dart';
import '../core/reg_type.dart';
import '../runtime/cpuinfo.dart' show ArmFeature;
import 'a64.dart';
import 'a64_emit.dart' show A64Emitter;
import 'a64_encoding_data.g.dart' show kA64UpInstNames;

/// `RegType` values used here.
const int _kGp32 = 5, _kGp64 = 6, _kVec8 = 7, _kVec128 = 11, _kVec64 = 10;

/// `a64::VecElementType::kMaxValue`.
const int _kVecElementTypeMaxValue = 6;

/// `format_element_data_table`: letter, element count, only index.
const _formatElementDataTable = [
  ('?', 0, 0), // None
  ('b', 16, 0), // bX or b[index]
  ('h', 8, 0), // hX or h[index]
  ('s', 4, 0), // sX or s[index]
  ('d', 2, 0), // dX or d[index]
  ('b', 4, 1), // ?? or b4[index]
  ('h', 2, 1), // ?? or h2[index]
  ('?', 0, 0), // invalid (possibly stored in Operand)
  ('?', 0, 0), // invalid (never stored in Operand, bug...)
];

/// Upstream `CondCode` of an [A64Cond] (`kAL` = 0, `kNA` = 1, `kEQ` = 2...).
int _condCode(A64Cond c) => c == A64Cond.al
    ? 0
    : c == A64Cond.nv
        ? 1
        : c.encoding + 2;

/// The register type of an AArch64 register in upstream's terms.
int _vecType(int bits) => switch (bits) {
      8 => 7,
      16 => 8,
      32 => 9,
      64 => 10,
      _ => 11,
    };

/// `VecElementType` implied by a vector arrangement.
int _layoutElement(A64Layout l) => switch (l) {
      A64Layout.b8 || A64Layout.b16 => 1,
      A64Layout.h4 || A64Layout.h8 => 2,
      A64Layout.s2 || A64Layout.s4 => 3,
      A64Layout.d1 || A64Layout.d2 => 4,
      _ => 0,
    };

/// `arm::FormatterInternal`.
abstract final class ArmFormatter {
  /// `feature_string_data` / `feature_string_index` of `format_feature()`
  /// (the `CpuFeatures::ARM` names and `<Unknown>`).
  static const List<String> _featureStrings = [
    'None',
    'ARMv6',
    'ARMv7',
    'ARMv8a',
    'THUMB',
    'THUMBv2',
    'ABLE',
    'ADERR',
    'AES',
    'AFP',
    'AIE',
    'AMU1',
    'AMU1_1',
    'ANERR',
    'ASIMD',
    'BF16',
    'BRBE',
    'BTI',
    'BWE',
    'CCIDX',
    'CHK',
    'CLRBHB',
    'CMOW',
    'CMPBR',
    'CONSTPACFIELD',
    'CPA',
    'CPA2',
    'CPUID',
    'CRC32',
    'CSSC',
    'CSV2',
    'CSV2_3',
    'CSV3',
    'D128',
    'DGH',
    'DIT',
    'DOTPROD',
    'DPB',
    'DPB2',
    'EBEP',
    'EBF16',
    'ECBHB',
    'ECV',
    'EDHSR',
    'EDSP',
    'F8E4M3',
    'F8E5M2',
    'F8F16MM',
    'F8F32MM',
    'FAMINMAX',
    'FCMA',
    'FGT',
    'FGT2',
    'FHM',
    'FLAGM',
    'FLAGM2',
    'FMAC',
    'FP',
    'FP16',
    'FP16CONV',
    'FP8',
    'FP8DOT2',
    'FP8DOT4',
    'FP8FMA',
    'FPMR',
    'FPRCVT',
    'FRINTTS',
    'GCS',
    'HACDBS',
    'HAFDBS',
    'HAFT',
    'HDBSS',
    'HBC',
    'HCX',
    'HPDS',
    'HPDS2',
    'I8MM',
    'IDIVA',
    'IDIVT',
    'ITE',
    'JSCVT',
    'LOR',
    'LRCPC',
    'LRCPC2',
    'LRCPC3',
    'LS64',
    'LS64_ACCDATA',
    'LS64_V',
    'LS64WB',
    'LSE',
    'LSE128',
    'LSE2',
    'LSFE',
    'LSUI',
    'LUT',
    'LVA',
    'LVA3',
    'MEC',
    'MOPS',
    'MPAM',
    'MTE',
    'MTE2',
    'MTE3',
    'MTE4',
    'MTE_ASYM_FAULT',
    'MTE_ASYNC',
    'MTE_CANONICAL_TAGS',
    'MTE_NO_ADDRESS_TAGS',
    'MTE_PERM_S1',
    'MTE_STORE_ONLY',
    'MTE_TAGGED_FAR',
    'MTPMU',
    'NMI',
    'NV',
    'NV2',
    'OCCMO',
    'PAN',
    'PAN2',
    'PAN3',
    'PAUTH',
    'PFAR',
    'PMU',
    'PMULL',
    'PRFMSLC',
    'RAS',
    'RAS1_1',
    'RAS2',
    'RASSA2',
    'RDM',
    'RME',
    'RNG',
    'RNG_TRAP',
    'RPRES',
    'RPRFM',
    'S1PIE',
    'S1POE',
    'S2PIE',
    'S2POE',
    'SB',
    'SCTLR2',
    'SEBEP',
    'SEL2',
    'SHA1',
    'SHA256',
    'SHA3',
    'SHA512',
    'SM3',
    'SM4',
    'SME',
    'SME2',
    'SME2_1',
    'SME2_2',
    'SME_AES',
    'SME_B16B16',
    'SME_B16F32',
    'SME_BI32I32',
    'SME_F16F16',
    'SME_F16F32',
    'SME_F32F32',
    'SME_F64F64',
    'SME_F8F16',
    'SME_F8F32',
    'SME_FA64',
    'SME_I16I32',
    'SME_I16I64',
    'SME_I8I32',
    'SME_LUTv2',
    'SME_MOP4',
    'SME_TMOP',
    'SPE',
    'SPE1_1',
    'SPE1_2',
    'SPE1_3',
    'SPE1_4',
    'SPE_ALTCLK',
    'SPE_CRR',
    'SPE_EFT',
    'SPE_FDS',
    'SPE_FPF',
    'SPE_SME',
    'SPECRES',
    'SPECRES2',
    'SPMU',
    'SSBS',
    'SSBS2',
    'SSVE_AES',
    'SSVE_BITPERM',
    'SSVE_FEXPA',
    'SSVE_FP8DOT2',
    'SSVE_FP8DOT4',
    'SSVE_FP8FMA',
    'SVE',
    'SVE2',
    'SVE2_1',
    'SVE2_2',
    'SVE_AES',
    'SVE_AES2',
    'SVE_B16B16',
    'SVE_BF16',
    'SVE_BFSCALE',
    'SVE_BITPERM',
    'SVE_EBF16',
    'SVE_ELTPERM',
    'SVE_F16MM',
    'SVE_F32MM',
    'SVE_F64MM',
    'SVE_I8MM',
    'SVE_PMULL128',
    'SVE_SHA3',
    'SVE_SM4',
    'SYSINSTR128',
    'SYSREG128',
    'THE',
    'TLBIOS',
    'TLBIRANGE',
    'TLBIW',
    'TME',
    'TRF',
    'UAO',
    'VFP_D32',
    'VHE',
    'VMID16',
    'WFXT',
    'XNX',
    'XS',
    '<Unknown>',
  ];

  /// Appends the name of the [ArmFeature] [featureId] (`format_feature()`).
  ///
  /// Ids above `ArmFeature.kMaxValue` are formatted as `<Unknown>`.
  static void formatFeature(StringBuffer sb, int featureId) {
    final id = featureId & 0xFFFFFFFF;
    const limit = ArmFeature.kMaxValue + 1;
    sb.write(_featureStrings[id < limit ? id : limit]);
  }

  static const _condCodeStrings = [
    'al', 'na', 'eq', 'ne', 'hs', 'lo', 'mi', 'pl', 'vs', 'vc', 'hi', 'ls', //
    'ge', 'lt', 'gt', 'le', '<Unknown>',
  ];

  /// Appends the condition code [cc] (upstream `CondCode` value,
  /// `format_cond_code()`).
  static void formatCondCode(StringBuffer sb, int cc) {
    sb.write(_condCodeStrings[cc < 16 ? cc : 16]);
  }

  /// Appends the shift operation [shiftOp] (upstream `ShiftOp` value,
  /// `format_shift_op()`).
  static void formatShiftOp(StringBuffer sb, int shiftOp) {
    sb.write(switch (shiftOp) {
      0x00 => 'lsl',
      0x01 => 'lsr',
      0x02 => 'asr',
      0x03 => 'ror',
      0x04 => 'rrx',
      0x05 => 'msl',
      0x06 => 'uxtb',
      0x07 => 'uxth',
      0x08 => 'uxtw',
      0x09 => 'uxtx',
      0x0A => 'sxtb',
      0x0B => 'sxth',
      0x0C => 'sxtw',
      0x0D => 'sxtx',
      _ => '<Unknown>',
    });
  }

  /// Appends a formatted register (`format_register()`); [elementType] is
  /// the `VecElementType` and [elementIndex] the element index or -1.
  static void formatRegister(StringBuffer sb, int flags, Object? emitter,
          Arch arch, RegType regType, int regId,
          [int elementType = 0, int elementIndex = -1]) =>
      _formatRegister(sb, flags, emitter, arch, regType.value, regId,
          elementType, elementIndex);

  static void _formatRegister(StringBuffer sb, int flags, Object? emitter,
      Arch arch, int regType, int regId,
      [int elementType = 0, int elementIndex = -1]) {
    const bhsdq = 'bhsdq';

    var isVirtRegFormatted = false;

    if (regId >= Globals.kMinVirtId && emitter is BaseCompiler) {
      final virtReg = emitter.virtRegById(regId);
      if (virtReg != null) {
        Formatter.formatVirtRegName(sb, virtReg);
        isVirtRegFormatted = true;
      }
    }

    if (!isVirtRegFormatted) {
      var letter = '';
      switch (regType) {
        case >= _kVec8 && <= _kVec128:
          letter = bhsdq[regType - _kVec8];
          if (elementType != 0) letter = 'v';

        case _kGp32:
          if (arch.is64Bit) {
            letter = 'w';

            if (regId == A64Gp.kIdZr) {
              sb.write('wzr');
              return;
            }

            if (regId == A64Gp.kIdSp) {
              sb.write('wsp');
              return;
            }
          } else {
            letter = 'r';
          }

        case _kGp64 when arch.is64Bit:
          if (regId == A64Gp.kIdZr) {
            sb.write('xzr');
            return;
          }

          if (regId == A64Gp.kIdSp) {
            sb.write('sp');
            return;
          }

          letter = 'x';

        // X registers are undefined in 32-bit mode.
        default:
          sb.write('<Reg-$regType>?${regId & 0xFFFFFFFF}');
      }

      if (letter.isNotEmpty) sb.write('$letter${regId & 0xFFFFFFFF}');
    }

    if (elementType != 0) {
      final et = elementType < _kVecElementTypeMaxValue + 1
          ? elementType
          : _kVecElementTypeMaxValue + 1;

      final (letter, count, _) = _formatElementDataTable[et];
      var elementCount = count;

      if (regType == _kVec64) elementCount ~/= 2;

      sb.write('.');
      if (elementCount != 0) sb.write(elementCount);
      sb.write(letter);
    }

    if (elementIndex >= 0) sb.write('[$elementIndex]');
  }

  /// Appends a formatted register list of [regType] and the registers of
  /// [regMask] (`format_register_list()`).
  static void formatRegisterList(StringBuffer sb, int flags, Object? emitter,
      Arch arch, RegType regType, int regMask) {
    var first = true;

    sb.write('{');
    while (regMask != 0) {
      var start = 0;
      while ((regMask >> start) & 1 == 0) {
        start++;
      }
      var count = 0;

      var mask = 1 << start;
      do {
        regMask &= ~mask;
        mask <<= 1;
        count++;
      } while ((regMask & mask) != 0);

      if (!first) sb.write(', ');

      formatRegister(sb, flags, emitter, arch, regType, start);
      if (count >= 2) {
        sb.write('-');
        formatRegister(sb, flags, emitter, arch, regType, start + count - 1);
      }

      first = false;
    }
    sb.write('}');
  }

  /// `Imm` value of a `double` (upstream stores its bit pattern).
  static int _doubleBits(double v) =>
      (ByteData(8)..setFloat64(0, v)).getInt64(0);

  /// Appends a formatted operand (`format_operand()`).
  static void formatOperand(
      StringBuffer sb, int flags, Object? emitter, Arch arch, Object op) {
    if (op is A64Gp) {
      _formatRegister(
          sb, flags, emitter, arch, op.is64Bit ? _kGp64 : _kGp32, op.id);
      return;
    }
    if (op is A64Vec) {
      _formatRegister(sb, flags, emitter, arch, _vecType(op.sizeBits), op.id,
          op.elementType ?? _layoutElement(op.layout), op.elementIndex);
      return;
    }
    if (op is BaseReg) {
      _formatRegister(sb, flags, emitter, arch, op.type.value, op.id);
      return;
    }

    if (op is A64Mem) {
      final base = op.base, index = op.index, label = op.label;
      final isPostIndex = op.addrMode == A64AddrMode.postIndex;
      final isPreIndex = op.addrMode == A64AddrMode.preIndex;
      sb.write('[');

      if (label != null || base != null) {
        if (label != null) {
          Formatter.formatLabel(sb, flags, emitter, label.id);
        } else {
          var modifiedFlags = flags;
          if (op.regHome) {
            sb.write('&');
            modifiedFlags &= ~FormatFlags.kRegCasts;
          }
          _formatRegister(sb, modifiedFlags, emitter, arch,
              base!.is64Bit ? _kGp64 : _kGp32, base.id);
        }
      } else {
        // ARM really requires base.
        if (index != null || op.displacement != 0) sb.write('<None>');
      }

      // The post index makes it look like there was another operand, but
      // it's still the part of AsmJit's `arm::Mem` operand so it's
      // consistent with other architectures.
      if (isPostIndex) sb.write(']');

      if (index != null) {
        sb.write(', ');
        _formatRegister(sb, flags, emitter, arch,
            index.is64Bit ? _kGp64 : _kGp32, index.id);
      }

      if (op.displacement != 0) {
        sb.write(', ');

        final off = op.displacement;
        var base = 10;

        if ((flags & FormatFlags.kHexOffsets) != 0 && (off < 0 || off > 9)) {
          base = 16;
        }

        if (base == 10) {
          appendInt(sb, off);
        } else {
          sb.write('0x');
          appendUint(sb, off, base: base);
        }
      }

      if (op.shift != 0) {
        sb.write(' ');
        if (!isPreIndex && !isPostIndex) formatShiftOp(sb, op.extend ?? 0);
        sb.write(' ${op.shift}');
      }

      if (!isPostIndex) sb.write(']');

      if (isPreIndex) sb.write('!');

      return;
    }

    if (op is int ||
        op is double ||
        op is Imm ||
        op is A64ShiftOp ||
        op is A64Cond ||
        op is A64CondOp) {
      final (val, predicate) = switch (op) {
        int() => (op, 0),
        double() => (_doubleBits(op), 0),
        Imm() => (op.value, 0),
        A64ShiftOp() => (op.amount, op.shift.encoding),
        A64Cond() => (_condCode(op), 0),
        A64CondOp() => (_condCode(op.cond), 0),
        _ => (0, 0),
      };

      if (predicate != 0) {
        formatShiftOp(sb, predicate);
        sb.write(' ');
      }

      if ((flags & FormatFlags.kHexImms) != 0 && (val < 0 || val > 9)) {
        sb.write('0x');
        appendUint(sb, val, base: 16);
      } else {
        appendInt(sb, val);
      }
      return;
    }

    if (op is Label) {
      Formatter.formatLabel(sb, flags, emitter, op.id);
      return;
    }
    if (op is LabelOp) {
      Formatter.formatLabel(sb, flags, emitter, op.label.id);
      return;
    }

    sb.write('<None>');
  }
}

/// `a64::FormatterInternal`.
abstract final class A64Formatter {
  /// Name of the upstream instruction [upId]
  /// (`InstInternal::inst_id_to_string()`; AArch64 has no alias formats).
  static String upstreamInstName(int upId) {
    final n = kA64UpInstNames[upId];
    return n.endsWith('_v') ? n.substring(0, n.length - 2) : n;
  }

  /// Appends a formatted instruction (`format_instruction()`) of the port's
  /// [instId] and [operands]: they are mapped to the upstream instruction,
  /// condition code and operands the encoder uses.
  static void formatInstruction(StringBuffer sb, int formatFlags,
      Object? emitter, Arch arch, int instId, List<Object> operands) {
    final int upId, cc;
    final List<Object> ops;
    try {
      (upId, cc, ops) = A64Emitter.toUpstream(instId, operands);
    } on ArgumentError {
      throw AsmJitException(AsmJitError.invalidInstruction, 'a64 #$instId');
    }
    formatUpstreamInstruction(sb, formatFlags, emitter, arch, upId, cc, ops);
  }

  /// Appends a formatted instruction of the upstream instruction [upId]
  /// with the condition code [cc] (`BaseInst::arm_cond_code()`).
  static void formatUpstreamInstruction(StringBuffer sb, int formatFlags,
      Object? emitter, Arch arch, int upId, int cc, List<Object> operands) {
    // Format instruction options and instruction mnemonic.
    if (upId != 0 && upId < kA64UpInstNames.length) {
      sb.write(upstreamInstName(upId));
    } else {
      sb.write('[InstId=#${upId & 0xFFFFFFFF}]');
    }

    if (cc != 0) {
      sb.write('.');
      ArmFormatter.formatCondCode(sb, cc);
    }

    for (var i = 0; i < operands.length; i++) {
      final op = operands[i];
      if (op is NoneOperand) break;

      sb.write(i == 0 ? ' ' : ', ');
      ArmFormatter.formatOperand(sb, formatFlags, emitter, arch, op);
    }
  }
}
