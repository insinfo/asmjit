/// RISC-V instruction API: names, validation and read/write information.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend. These
/// have the role of upstream `a64::InstInternal` (asmjit/arm/a64instapi.cpp)
/// behind `InstAPI` (`string_to_inst_id()`, `validate()`,
/// `query_rw_info()`).
library;

import '../core/code_holder.dart';
import '../core/environment.dart';
import '../core/arch.dart';
import '../core/error.dart';
import '../core/inst_api.dart';
import '../core/operand.dart';
import 'rv_emit.dart';
import 'rv_inst_db.g.dart';
import 'rv_instdb.dart';
import 'rv_operand.dart';

final Map<String, int> _rvInstIdsByName = {
  for (final (i, info) in kRVInstDb.indexed) info.name: i
};

/// `string_to_inst_id()`: the id of the instruction named [s] (`add`,
/// `fadd.d`, `amoadd.w.aqrl`, `c.addi`...), or [InstAPI.kIdNone].
int rvStringToInstId(String s) => _rvInstIdsByName[s] ?? InstAPI.kIdNone;

/// The name of the instruction [instId] (`inst_id_to_string()`).
String rvInstIdToString(int instId) =>
    instId >= 0 && instId < kRVInstDb.length ? kRVInstDb[instId].name : '';

/// An encoder that encodes without writing (pc-relative operands are only
/// checked to be labels or addresses).
final RVEncoder _validator = RVEncoder(
    CodeHolder(env: const Environment(arch: Arch.riscv64)),
    CodeHolder(env: const Environment(arch: Arch.riscv64)).text);

/// `validate()`: whether [operands] are valid operands of [instId] (their
/// kinds, register constraints and immediate ranges, as the encoder checks
/// them). Virtual registers are accepted with
/// [ValidationFlags.kEnableVirtRegs].
AsmJitError rvValidate(int instId, List<Object?> operands,
    {int validationFlags = 0}) {
  if (instId < 0 || instId >= kRVInstDb.length) {
    return AsmJitError.invalidInstruction;
  }
  final info = kRVInstDb[instId];
  final ops = [
    for (final o in operands)
      if (o != null) o
  ];
  final formIndex = rvSelectForm(info, ops);
  if (formIndex < 0) return AsmJitError.invalidInstruction;
  if (info.isMacro) {
    if (ops.first case RVGp(id: final id) when id < 0 || id > 31) {
      return (validationFlags & ValidationFlags.kEnableVirtRegs) != 0
          ? AsmJitError.ok
          : AsmJitError.invalidPhysId;
    }
    return AsmJitError.ok;
  }
  final virt = (validationFlags & ValidationFlags.kEnableVirtRegs) != 0;
  final checked = [
    for (final o in ops)
      if (virt && o is RVGp && !o.isPhysical)
        const RVGp(8)
      else if (virt && o is RVFp && !o.isPhysical)
        const RVFp(8)
      else if (virt && o is RVMem && !o.base.isPhysical)
        RVMem(const RVGp(8), o.offset)
      else
        o
  ];
  try {
    _validator.encode(info, info.forms[formIndex], checked,
        pc: 0, dryRun: true);
  } on RVEmitError catch (e) {
    return e.error;
  }
  return AsmJitError.ok;
}

/// `query_rw_info()`: register operands written by the instruction are the
/// destination (the first operand when it is a register, except for
/// branches and stores), every other operand is read; memory operands read
/// their base.
AsmJitError rvQueryRWInfo(int instId, List<Object> operands, InstRWInfo out) {
  if (instId < 0 || instId >= kRVInstDb.length) {
    return AsmJitError.invalidInstruction;
  }
  final info = kRVInstDb[instId];
  final formIndex = rvSelectForm(info, operands);
  if (formIndex < 0) return AsmJitError.invalidInstruction;
  final form = info.forms[formIndex];
  final isStore = form.ops.length == 2 &&
      form.ops[1].kind == RVOpKind.kMem &&
      _isStoreName(info.name);
  final writesFirst = form.ops.isNotEmpty &&
      (form.ops[0].kind == RVOpKind.kGp || form.ops[0].kind == RVOpKind.kFp) &&
      !isStore &&
      !form.ops.any((o) => o.kind == RVOpKind.kRel && !_isJal(info.name)) &&
      !_readsOnly.contains(info.name);
  out.reset();
  out.opCount = operands.length;
  for (var i = 0; i < operands.length && i < out.operands.length; i++) {
    final op = out.operand(i);
    final o = operands[i];
    if (o is RVMem) {
      op.reset(isStore ? OpRWFlags.kWrite : OpRWFlags.kRead, 8);
      op.addOpFlags(OpRWFlags.kMemBaseRead);
    } else if (o is BaseReg) {
      var flags = OpRWFlags.kRead;
      if (i == 0 && writesFirst) {
        // The tied compressed forms (`c.addi rd, imm`) also read it.
        final tied = info.isCompressed &&
            form.ops.length > 1 &&
            !_writeOnlyCompressed.contains(info.name);
        flags = tied ? OpRWFlags.kRW : OpRWFlags.kWrite;
      }
      op.reset(flags, o.size);
    }
  }
  return AsmJitError.ok;
}

bool _isJal(String name) => name == 'jal' || name == 'j';

bool _isStoreName(String name) {
  final n = name.startsWith('c.') ? name.substring(2) : name;
  return const {
    'sb', 'sh', 'sw', 'sd', 'fsw', 'fsd', 'swsp', 'sdsp', 'fsdsp', //
  }.contains(n);
}

/// Instructions whose first register operand is only read.
const _readsOnly = {
  'c.jr', 'c.jalr', 'jr', 'csrw', 'csrs', 'csrc', //
};

/// Compressed instructions that write their first operand without reading
/// it.
const _writeOnlyCompressed = {
  'c.li', 'c.lui', 'c.mv', 'c.addi4spn', 'c.lw', 'c.ld', 'c.fld', //
  'c.lwsp', 'c.ldsp', 'c.fldsp',
};
