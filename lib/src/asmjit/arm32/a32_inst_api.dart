/// AArch32 (A32) instruction API: names, validation, read/write
/// information and CPU features.
///
/// **No upstream counterpart** (upstream has no AArch32 backend). The
/// functions follow the `InstAPI` hooks of the other backends
/// (arm/a64_inst_api.dart): the names come from the instruction database,
/// [a32Validate] checks that an A32 form of the instruction matches the
/// operands (the encoder's matching, without writing anything),
/// [a32QueryRWInfo] gives the read/write information the register
/// allocator needs and [a32QueryFeatures] reports the extensions of the
/// matching form (database `ext`).
library;

import '../core/error.dart';
import '../core/globals.dart';
import '../core/inst_api.dart';
import '../core/labels.dart';
import '../core/operand.dart';
import '../runtime/cpuinfo.dart' show ArmFeature, CpuFeatures;
import 'a32.dart';
import 'a32_emit.dart';
import 'a32_inst_db.g.dart';

final Map<String, int> _idsByName = {
  for (final (i, n) in kA32InstNames.indexed) n: i
};

/// `InstAPI::string_to_inst_id()`: the id of the instruction named [s]
/// (lowercase, without condition code or data type), or [InstAPI.kIdNone].
int a32StringToInstId(String s) => _idsByName[s] ?? InstAPI.kIdNone;

/// `InstAPI::inst_id_to_string()`: the name of the instruction [instId]
/// (its real id), or null.
String? a32InstIdToString(int instId) {
  final id = instId & 0xFFFF;
  return id < kA32InstNames.length ? kA32InstNames[id] : null;
}

/// `InstAPI::validate()`: [AsmJitError.ok] if an A32 form of [instId]
/// (composed with its data types and condition code) accepts [operands].
///
/// With [ValidationFlags.kEnableVirtRegs] (the compilers) virtual registers
/// are accepted: each one is replaced by a physical register of its type
/// that no other operand uses before matching (the forms are matched by the
/// operand types, as upstream validates the virtual registers of
/// `x86::Compiler` by their type).
AsmJitError a32Validate(int instId, List<Object?> operands,
    {int options = 0, BaseReg? extraReg, int validationFlags = 0}) {
  try {
    final ops = [
      for (final o in operands)
        if (o != null) o
    ];
    a32Match(
        instId,
        (validationFlags & ValidationFlags.kEnableVirtRegs) != 0
            ? a32WithPhysRegs(ops)
            : ops);
    return AsmJitError.ok;
  } on A32EmitError catch (e) {
    return e.asmJitError;
  }
}

/// `InstAPI::query_features()`: the CPU features of the A32 form of
/// [instId] that matches [operands] (its database extensions).
AsmJitError a32QueryFeatures(
    int instId, List<Object?> operands, CpuFeatures out) {
  final A32Match m;
  try {
    m = a32Match(instId, [
      for (final o in operands)
        if (o != null && o is! Label) o
    ]);
  } on A32EmitError catch (e) {
    return e.asmJitError;
  }
  for (final ext in m.form.ext.split(' ')) {
    final feature = _features[ext];
    if (feature != null) out.add(feature);
  }
  return AsmJitError.ok;
}

/// Database extensions of `isa_aarch32.json` and their `CpuFeatures::ARM`.
const Map<String, int> _features = {
  'ASIMD': ArmFeature.kASIMD,
  'FP': ArmFeature.kFP,
  'FP16': ArmFeature.kFP16,
  'VFPv4': ArmFeature.kFP,
  'IDIVA': ArmFeature.kIDIVA,
  'CRC32': ArmFeature.kCRC32,
  'AES': ArmFeature.kAES,
  'SHA1': ArmFeature.kSHA1,
  'SHA256': ArmFeature.kSHA256,
  'BF16': ArmFeature.kBF16,
  'DOTPROD': ArmFeature.kDOTPROD,
  'FCMA': ArmFeature.kFCMA,
  'FHM': ArmFeature.kFHM,
  'I8MM': ArmFeature.kI8MM,
  'JSCVT': ArmFeature.kJSCVT,
  'RDM': ArmFeature.kRDM,
  'SB': ArmFeature.kSB,
  'RAS': ArmFeature.kRAS,
  'PAN': ArmFeature.kPAN,
  'CLRBHB': ArmFeature.kCLRBHB,
  'FP16CONV': ArmFeature.kFP16CONV,
};

// ===========================================================================
// Virtual registers
// ===========================================================================

bool _isVirt(BaseReg? r) => r != null && r.id >= Globals.kMinVirtId;

/// [ops] with every virtual register replaced by a physical register of the
/// same type that no other operand uses (distinct virtual registers get
/// distinct physical ones), to match the instruction forms by the operand
/// types.
List<Object> a32WithPhysRegs(List<Object> ops) {
  var usedGp = (1 << A32Gp.kIdSp) | (1 << A32Gp.kIdPc);
  var usedS = 0; // The S registers (s0-s31) used.
  var hasVirt = false;

  void markVec(A32Vec v) {
    switch (v.sizeBits) {
      case 32:
        usedS |= 1 << v.id;
      case 64:
        if (v.id < 16) usedS |= 3 << (v.id * 2);
      default:
        if (v.id < 8) usedS |= 15 << (v.id * 4);
    }
  }

  void scan(Object o) {
    switch (o) {
      case A32Gp():
        if (_isVirt(o)) {
          hasVirt = true;
        } else {
          usedGp |= 1 << o.id;
        }
      case A32Vec():
        if (_isVirt(o)) {
          hasVirt = true;
        } else {
          markVec(o);
        }
      case A32Mem():
        if (o.base != null) scan(o.base!);
        if (o.index != null) scan(o.index!);
      case A32ShiftOp():
        if (o.reg != null) scan(o.reg!);
      case A32RegList():
        usedGp |= o.mask;
      case A32VecList():
        for (final r in o.regs) {
          scan(r);
        }
    }
  }

  for (final o in ops) {
    scan(o);
  }
  if (!hasVirt) return ops;

  final gpMap = <int, int>{};
  final vecMap = <(int, int), int>{};

  A32Gp gp(A32Gp r) {
    if (!_isVirt(r)) return r;
    return A32Gp(gpMap.putIfAbsent(r.id, () {
      var id = 0;
      while (id < 15 && (usedGp >> id) & 1 != 0) {
        id++;
      }
      usedGp |= 1 << id;
      return id;
    }));
  }

  A32Vec vec(A32Vec r) {
    if (!_isVirt(r)) return r;
    final id = vecMap.putIfAbsent((r.id, r.sizeBits), () {
      final count = switch (r.sizeBits) {
        32 => 1,
        64 => 2,
        _ => 4,
      };
      final mask = (1 << count) - 1;
      for (var s = 0; s + count <= 32; s += count) {
        if ((usedS >> s) & mask == 0) {
          final v = A32Vec(s ~/ count, r.sizeBits);
          markVec(v);
          return v.id;
        }
      }
      return 0;
    });
    return A32Vec(id, r.sizeBits, r.elementIndex);
  }

  Object map(Object o) => switch (o) {
        A32Gp() => gp(o),
        A32Vec() => vec(o),
        A32Mem() when _isVirt(o.base) || _isVirt(o.index) => A32Mem.raw(
            base: o.base == null ? null : gp(o.base!),
            label: o.label,
            offset: o.offset,
            index: o.index == null ? null : gp(o.index!),
            indexSubtract: o.indexSubtract,
            shift: o.shift,
            shiftAmount: o.shiftAmount,
            mode: o.mode,
            size: o.size),
        A32ShiftOp() when _isVirt(o.reg) => A32ShiftOp.reg(o.shift, gp(o.reg!)),
        _ => o,
      };

  return [for (final o in ops) map(o)];
}

// ===========================================================================
// Read/write information
// ===========================================================================

/// The read/write categories of the A32 instructions ([a32QueryRWInfo]).
///
/// The instruction database has no operand access information (only the
/// flags an instruction reads and writes, `io`), so the categories follow
/// the ARM assembly convention: the first register operand is written and
/// the others are read, except for the instructions listed in
/// [_rwCategory].
abstract final class _RW {
  /// The first operand is written, the others are read.
  static const int kDefault = 0;

  /// Every operand is read (compares, stores, branches, hints).
  static const int kRead = 1;

  /// The first operand is written by a store-exclusive (the status), the
  /// others are read.
  static const int kStoreEx = 2;

  /// The first two operands are written (long multiplies, `ldrd`, `vmov`
  /// to two core registers).
  static const int kW2 = 3;

  /// The first two operands are read and written (long multiply-accumulate,
  /// `vswp`, `vzip`...).
  static const int kX2 = 4;

  /// The first operand is read and written (accumulating and partially
  /// writing instructions: `movt`, `bfi`, `vmla`, `vbsl`...).
  static const int kX = 5;
}

final Map<int, int> _rwCategory = () {
  const read = [
    'cmp', 'cmn', 'tst', 'teq', 'vcmp', 'vcmpe', //
    'b', 'bl', 'blx', 'bx', 'bxj',
    'str', 'strb', 'strh', 'strd', 'strt', 'strbt', 'strht',
    'stl', 'stlb', 'stlh', 'push', 'stmia', 'stmib', 'stmda', 'stmdb',
    'vstr', 'vstmia', 'vstmdb', 'vpush', 'vst1', 'vst2', 'vst3', 'vst4',
    'msr', 'vmsr', 'pld', 'pldw', 'pli', 'mcr', 'mcr2', 'mcrr', 'mcrr2',
    'nop', 'svc', 'bkpt', 'udf', 'hlt', 'hvc', 'smc', 'dmb', 'dsb', 'isb',
    'sev', 'sevl', 'wfe', 'wfi', 'yield', 'csdb', 'esb', 'pssbb', 'ssbb',
    'sb', 'clrex', 'clrbhb', 'setend', 'setpan', 'cps', 'cpsid', 'cpsie',
    'dbg', 'eret', 'rfeda', 'rfedb', 'rfeia', 'rfeib', 'srsda', 'srsdb',
    'srsia', 'srsib',
  ];
  const storeEx = [
    'strex', 'strexb', 'strexh', 'strexd', //
    'stlex', 'stlexb', 'stlexh', 'stlexd',
  ];
  const w2 = [
    'umull', 'umulls', 'smull', 'smulls', 'ldrd', 'ldrexd', 'ldaexd', //
    'mrrc', 'mrrc2',
  ];
  const x2 = [
    'umlal', 'umlals', 'smlal', 'smlals', 'umaal', 'smlalbb', 'smlalbt', //
    'smlaltb', 'smlaltt', 'smlald', 'smlaldx', 'smlsld', 'smlsldx',
    'vswp', 'vtrn', 'vuzp', 'vzip',
  ];
  const x = [
    'movt', 'bfi', 'bfc', //
    'vmla', 'vmls', 'vnmla', 'vnmls', 'vfma', 'vfms', 'vfnma', 'vfnms',
    'vbsl', 'vbif', 'vbit', 'vaba', 'vabal', 'vmlal', 'vmlsl', 'vqdmlal',
    'vqdmlsl', 'vqrdmlah', 'vqrdmlsh', 'vsra', 'vrsra', 'vsli', 'vsri',
    'vtbx', 'vdot', 'vsdot', 'vudot', 'vusdot', 'vsudot', 'vmmla', 'vsmmla',
    'vummla', 'vusmmla', 'vcmla', 'vfmal', 'vfmsl', 'vfmab', 'vfmat',
    'vpadal', 'vins', 'vcvtb', 'vcvtt', 'aesd', 'aese', 'sha1c', 'sha1m',
    'sha1p', 'sha1su0', 'sha1su1', 'sha256h', 'sha256h2', 'sha256su0',
    'sha256su1',
  ];
  final map = <int, int>{};
  void add(List<String> names, int category) {
    for (final n in names) {
      final id = a32StringToInstId(n);
      if (id == InstAPI.kIdNone) throw StateError('A32 instruction $n');
      map[id] = category;
    }
  }

  add(read, _RW.kRead);
  add(storeEx, _RW.kStoreEx);
  add(w2, _RW.kW2);
  add(x2, _RW.kX2);
  add(x, _RW.kX);
  return map;
}();

void _resetOp(OpRWInfo op, int rwFlags) {
  op.opFlags = rwFlags;
  op.physId = 0xFF;
  op.rmSize = 0;
  op.readByteMask = op.isRead ? -1 : 0;
  op.writeByteMask = op.isWrite ? -1 : 0;
  op.extendByteMask = 0;
  op.consecutiveLeadCount = 0;
}

/// `InstAPI::query_rw_info()` for A32: fills [out] with the read/write
/// information of [instId] (composed with its data types and condition
/// code, [A32Inst.compose]) with [operands].
///
/// **No upstream counterpart.** The categories of [_RW] give the access of
/// the register operands; a register written by a conditionally executed
/// instruction (a condition other than AL) is read and written, as it
/// keeps its value when the condition fails, and so is a register with an
/// element index (`d0[1]`, partially written). The base of a memory
/// operand with writeback (`[r0, #4]!`, `[r0], #4`, `ldm r0!`) is read and
/// written, the index is read; the register of a shift by register
/// (`lsl r3`) is read. `mov Rd, Rm` and `vmov` between two registers of the
/// same type are moves ([InstRWFlags.kMovOp]). Register lists
/// ([A32RegList], [A32VecList]) have no read/write information: they hold
/// physical registers, which the register allocator does not allocate.
AsmJitError a32QueryRWInfo(int instId, List<Object> operands, InstRWInfo out) {
  final realId = A32Inst.realId(instId);
  if (realId >= A32InstId.kCount) return AsmJitError.invalidInstruction;

  final conditional = A32Inst.cond(instId) != A32Cond.al;
  final opCount = operands.length;
  out.instFlags = InstRWFlags.kNone;
  out.opCount = opCount;
  out.rmFeature = '';
  out.extraReg.clear();
  out.readFlags = CpuRWFlags.kNone;
  out.writeFlags = CpuRWFlags.kNone;

  var category = _rwCategory[realId] ?? _RW.kDefault;
  if (realId == A32InstId.kVmov &&
      opCount >= 3 &&
      ((operands[0] is A32Gp && operands[1] is A32Gp) ||
          (operands[0] is A32Vec && operands[1] is A32Vec))) {
    // `vmov Rd, Rd2, Dm` and `vmov Sd, Sd2, Rs, Rs2`.
    category = _RW.kW2;
  }

  for (var i = 0; i < opCount; i++) {
    final op = out.operands[i];
    final src = operands[i];

    var flags = OpRWFlags.kRead;
    switch (category) {
      case _RW.kDefault:
      case _RW.kStoreEx:
        if (i == 0) flags = OpRWFlags.kWrite;
      case _RW.kW2:
        if (i < 2) flags = OpRWFlags.kWrite;
      case _RW.kX2:
        if (i < 2) flags = OpRWFlags.kRW;
      case _RW.kX:
        if (i == 0) flags = OpRWFlags.kRW;
    }
    if ((flags & OpRWFlags.kWrite) != 0 &&
        (conditional || (src is A32Vec && src.hasElementIndex))) {
      flags = OpRWFlags.kRW;
    }

    switch (src) {
      case BaseReg():
        _resetOp(op, flags);
      case A32Mem():
        _resetOp(op, OpRWFlags.kRead);
        if (src.hasBase) {
          op.addOpFlags(src.isFixedOffset
              ? OpRWFlags.kMemBaseRead
              : OpRWFlags.kMemBaseRW);
        }
        if (src.hasIndex) op.addOpFlags(OpRWFlags.kMemIndexRead);
      case A32ShiftOp() when src.isReg:
        _resetOp(op, OpRWFlags.kRead);
      default:
        op.clear();
    }
  }

  if (!conditional &&
      opCount == 2 &&
      (realId == A32InstId.kMov || realId == A32InstId.kVmov)) {
    final a = operands[0];
    final b = operands[1];
    if ((a is A32Gp && b is A32Gp) ||
        (a is A32Vec &&
            b is A32Vec &&
            a.sizeBits == b.sizeBits &&
            !a.hasElementIndex &&
            !b.hasElementIndex)) {
      out.instFlags |= InstRWFlags.kMovOp;
    }
  }

  return AsmJitError.ok;
}
