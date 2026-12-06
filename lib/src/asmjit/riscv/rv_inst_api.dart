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

/// The register-register instruction of each I-type ALU instruction: the
/// register allocator (`RVRAPass`) loads an immediate that does not fit
/// 12 bits into a register (`li`) and uses this instruction instead.
const Map<int, int> kRVImmToRegInst = {
  RVInstId.kAddi: RVInstId.kAdd,
  RVInstId.kAddiw: RVInstId.kAddw,
  RVInstId.kAndi: RVInstId.kAnd,
  RVInstId.kOri: RVInstId.kOr,
  RVInstId.kXori: RVInstId.kXor,
  RVInstId.kSlti: RVInstId.kSlt,
  RVInstId.kSltiu: RVInstId.kSltu,
};

/// Whether [instId] with [ops] is `la rd, offset(base)`: the "load address
/// of a memory operand" of the Compiler (`RVCompiler.loadAddressOf()`, the
/// role of upstream's AArch64 `adr` with a memory operand), rewritten by
/// `RVRAPass` to `addi rd, base, offset` (or `li` + `add`).
bool rvIsLoadAddressOf(int instId, List<Object?> ops) =>
    instId == RVInstId.kLa &&
    ops.length == 2 &&
    ops[0] is RVGp &&
    ops[1] is RVMem;

/// `validate()`: whether [operands] are valid operands of [instId] (their
/// kinds, register constraints and immediate ranges, as the encoder checks
/// them). Virtual registers are accepted with
/// [ValidationFlags.kEnableVirtRegs] (the Compiler), as are the immediates
/// and memory offsets `RVRAPass` legalizes (an I-type ALU immediate or the
/// offset of a 32-bit load, store, atomic or `jalr` that does not fit its
/// field, see [kRVImmToRegInst]), register homes and [rvIsLoadAddressOf].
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
  final virt = (validationFlags & ValidationFlags.kEnableVirtRegs) != 0;
  if (virt && rvIsLoadAddressOf(instId, ops)) return AsmJitError.ok;
  final formIndex = rvSelectForm(info, ops);
  if (formIndex < 0) return AsmJitError.invalidInstruction;
  if (info.isMacro) {
    if (ops.first case RVGp(id: final id) when id < 0 || id > 31) {
      return virt ? AsmJitError.ok : AsmJitError.invalidPhysId;
    }
    return AsmJitError.ok;
  }
  final form = info.forms[formIndex];
  final legalizes = virt && !info.isCompressed;
  final checked = [
    for (final (i, o) in ops.indexed)
      if (virt && o is RVGp && !o.isPhysical)
        const RVGp(8)
      else if (virt && o is RVFp && !o.isPhysical)
        const RVFp(8)
      else if (o is RVMem && (legalizes || (virt && !o.base.isPhysical)))
        RVMem(o.base.isPhysical ? o.base : const RVGp(8),
            legalizes || o.regHome ? 0 : o.offset)
      else if (legalizes &&
          i == 2 &&
          form.ops.length == 3 &&
          kRVImmToRegInst.containsKey(instId) &&
          rvIsImm(o))
        0
      else
        o
  ];
  try {
    _validator.encode(info, form, checked, pc: 0, dryRun: true);
  } on RVEmitError catch (e) {
    return e.error;
  }
  return AsmJitError.ok;
}

/// The rd field (`rd`, bits 11:7) of the 32-bit formats.
const int _kFieldRd = 7 | 5 << 8;

/// The major opcodes whose bits 11:7 are not a destination register
/// (STORE, STORE-FP, BRANCH).
const _kNoRdOpcodes = {0x23, 0x27, 0x63};

/// The GP registers [instId] with [operands] writes without having them as
/// operands (a bit mask of their ids): `ra` of the calls (`jal offset`,
/// `jalr rs1`, `c.jalr`, `call`), `t1` of `tail`, and generally the
/// destination fixed by the encoding of an alias. `RVRAPass` marks them as
/// clobbered.
int rvImplicitWriteRegs(int instId, List<Object> operands) {
  if (instId < 0 || instId >= kRVInstDb.length) return 0;
  switch (instId) {
    case RVInstId.kCall:
    case RVInstId.kC_jalr:
      return 1 << RVGp.kIdRa;
    case RVInstId.kTail:
      return 1 << 6;
  }
  final info = kRVInstDb[instId];
  if (info.isMacro || info.isCompressed) return 0;
  final formIndex = rvSelectForm(info, operands);
  if (formIndex < 0) return 0;
  final form = info.forms[formIndex];
  if (_kNoRdOpcodes.contains(form.match & 0x7F)) return 0;
  if (form.mask & 0xF80 != 0xF80) return 0;
  if (form.ops.any((o) => o.fields.contains(_kFieldRd))) return 0;
  final rd = (form.match >> 7) & 31;
  return rd == 0 ? 0 : 1 << rd;
}

/// The stores (they write memory).
const _kStores = {
  'sb', 'sh', 'sw', 'sd', 'fsw', 'fsd', //
  'c.sw', 'c.sd', 'c.fsd', 'c.swsp', 'c.sdsp', 'c.fsdsp', //
};

/// Compressed instructions that only read their registers.
const _kCompressedReadOnly = {'c.beqz', 'c.bnez', 'c.jr', 'c.jalr'};

/// Compressed instructions that write their first operand without reading
/// it (the others with more than one operand have `rd` = `rs1`).
const _kCompressedWriteOnly = {
  'c.li', 'c.lui', 'c.mv', 'c.addi4spn', 'c.lw', 'c.ld', 'c.fld', //
  'c.lwsp', 'c.ldsp', 'c.fldsp',
};

/// `query_rw_info()`: the read/write information of [instId] with
/// [operands] (`InstRWInfo`).
///
/// - 32-bit instructions: a register encoded in the `rd` field is written
///   (the destination of every format but S and B), the others (`rs1`,
///   `rs2`, `rs3`) are read; an alias is described by its own encoding
///   (`jalr rs1` and `csrw csr, rs1` read `rs1`).
/// - Compressed instructions: the first register is written (read too when
///   it is also the first source, as `c.addi rd, imm` = `addi rd, rd,
///   imm`), the others are read; stores, `c.beqz`, `c.bnez`, `c.jr` and
///   `c.jalr` only read.
/// - `li` and `la` write their register.
/// - Memory operands read their base; loads and `lr` read memory, stores
///   and `sc` write it, AMOs read and write it (`jalr` does not access it).
/// - The destination of the AMOs and of `sc` must differ from the sources
///   ([OpRWFlags.kUnique], as LLVM's `@earlyclobber`).
/// - `mv`, `fmv.s` and `fmv.d` are moves ([InstRWFlags.kMovOp]).
///
/// Registers are 8 bytes, written whole (the `w` instructions sign extend,
/// the single precision ones NaN-box). Rounding modes, CSRs, fence sets,
/// immediates and labels are not registers. [rvImplicitWriteRegs] gives
/// the registers written without being operands.
AsmJitError rvQueryRWInfo(int instId, List<Object> operands, InstRWInfo out) {
  if (instId < 0 || instId >= kRVInstDb.length) {
    return AsmJitError.invalidInstruction;
  }
  final info = kRVInstDb[instId];
  out.reset();
  out.opCount = operands.length;

  if (rvIsLoadAddressOf(instId, operands)) {
    out.operand(0).reset(OpRWFlags.kWrite, 8);
    out.operand(1)
      ..reset(OpRWFlags.kNone, 0)
      ..addOpFlags(OpRWFlags.kMemBaseRead);
    return AsmJitError.ok;
  }

  final formIndex = rvSelectForm(info, operands);
  if (formIndex < 0) return AsmJitError.invalidInstruction;
  final form = info.forms[formIndex];
  final name = info.name;

  final isStore = _kStores.contains(name);
  final isAmo = name.startsWith('amo');
  final isSc = name.startsWith('sc.');

  if (instId == RVInstId.kMv ||
      instId == RVInstId.kFmv_s ||
      instId == RVInstId.kFmv_d) {
    out.instFlags |= InstRWFlags.kMovOp;
  }

  // Whether the register operand [i] (of [spec]) is written.
  bool written(int i, RVOpSpec spec) {
    if (info.isMacro) return i == 0;
    if (info.isCompressed) {
      if (isStore || _kCompressedReadOnly.contains(name)) return false;
      return i == 0;
    }
    return spec.fields.contains(_kFieldRd);
  }

  // Whether the written operand [i] is also read (`rd` = `rs1`).
  bool alsoRead(int i) =>
      info.isCompressed &&
      i == 0 &&
      form.ops.length > 1 &&
      !_kCompressedWriteOnly.contains(name);

  for (var i = 0; i < operands.length && i < out.operands.length; i++) {
    final op = out.operand(i);
    final o = operands[i];
    final spec = i < form.ops.length ? form.ops[i] : null;
    if (o is RVMem) {
      final int flags;
      if (instId == RVInstId.kJalr) {
        flags = OpRWFlags.kNone;
      } else if (isAmo) {
        flags = OpRWFlags.kRW;
      } else if (isStore || isSc) {
        flags = OpRWFlags.kWrite;
      } else {
        flags = OpRWFlags.kRead;
      }
      op.reset(flags, flags == OpRWFlags.kNone ? 0 : 8);
      op.addOpFlags(OpRWFlags.kMemBaseRead);
    } else if (o is BaseReg && spec != null) {
      if (spec.kind == RVOpKind.kSp) {
        op.reset(OpRWFlags.kRW, 8);
        continue;
      }
      var flags = OpRWFlags.kRead;
      if (written(i, spec)) {
        flags = alsoRead(i) ? OpRWFlags.kRW : OpRWFlags.kWrite;
        if (isAmo || isSc) flags |= OpRWFlags.kUnique;
      }
      op.reset(flags, 8);
    } else {
      op.reset(OpRWFlags.kNone, 0);
    }
  }
  return AsmJitError.ok;
}
