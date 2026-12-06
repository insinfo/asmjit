import 'arch.dart';
import 'error.dart';
import 'globals.dart';
import 'operand.dart' show RegGroup;
import 'reg_utils.dart';
import 'support.dart';

/// Architecture-specific constraints used by the register allocator.
class RAConstraints {
  final List<RegMask> _availableRegs = List.filled(Globals.numVirtGroups, 0);

  /// Returns the available registers for [group].
  RegMask availableRegs(RegGroup group) => _availableRegs[group.index];

  /// Initializes constraints for the given [arch].
  AsmJitError init(Arch arch) {
    switch (arch) {
      case Arch.x86:
      case Arch.x64:
        final registerCount = arch == Arch.x86 ? 8 : 16;
        _availableRegs[RegGroup.gp.index] =
            lsbMask(registerCount) & ~bitMask(4);
        _availableRegs[RegGroup.vec.index] = lsbMask(registerCount);
        _availableRegs[RegGroup.mask.index] = lsbMask(8);
        _availableRegs[RegGroup.x86Mm.index] = lsbMask(8);
        return AsmJitError.ok;

      case Arch.aarch64:
        // `~Support::bit_mask<RegMask>(18, 31u)`: x18 (platform register)
        // and x31 (SP/ZR).
        _availableRegs[RegGroup.gp.index] =
            0xFFFFFFFF & ~(bitMask(18) | bitMask(31));
        _availableRegs[RegGroup.vec.index] = 0xFFFFFFFF;
        _availableRegs[RegGroup.mask.index] = 0;
        _availableRegs[RegGroup.x86Mm.index] = 0;
        return AsmJitError.ok;

      case Arch.riscv64:
        // RISC-V (no upstream counterpart): every register but `zero`,
        // `sp`, `gp` and `tp` (x0, x2, x3, x4); all of `f0`-`f31`.
        _availableRegs[RegGroup.gp.index] =
            0xFFFFFFFF & ~(bitMask(0) | bitMask(2) | bitMask(3) | bitMask(4));
        _availableRegs[RegGroup.vec.index] = 0xFFFFFFFF;
        _availableRegs[RegGroup.mask.index] = 0;
        _availableRegs[RegGroup.x86Mm.index] = 0;
        return AsmJitError.ok;

      case Arch.arm:
        // AArch32 (no upstream counterpart): r0-r12 and LR (not SP and PC);
        // the vector group are the D registers d0-d15 (s0-s31), see
        // arm32/a32_func.dart.
        _availableRegs[RegGroup.gp.index] =
            0xFFFF & ~(bitMask(13) | bitMask(15));
        _availableRegs[RegGroup.vec.index] = 0xFFFF;
        _availableRegs[RegGroup.mask.index] = 0;
        _availableRegs[RegGroup.x86Mm.index] = 0;
        return AsmJitError.ok;

      default:
        return AsmJitError.invalidArch;
    }
  }
}
