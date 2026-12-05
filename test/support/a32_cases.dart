// Instruction cases of the AArch32 (A32) encoding goldens, shared by the
// generator (tool/gen_a32_goldens.dart, which assembles them with LLVM) and
// the test (test/asmjit/a32_encoding_goldens_test.dart, which encodes them
// with the port): for every A32 form of the database, operand combinations
// at the encoding limits (lowest and highest registers, immediates and
// offsets, every data type) and random ones, deterministic per form.
//
// Only the combinations the port's encoder accepts are cases; LLVM is the
// oracle for their bytes (and lists the ones it rejects).
import 'package:asmjit/src/asmjit/arm32/a32.dart';
import 'package:asmjit/src/asmjit/arm32/a32_emit.dart';
import 'package:asmjit/src/asmjit/arm32/a32_formatter.dart';
import 'package:asmjit/src/asmjit/arm32/a32_inst_db.g.dart';
import 'package:asmjit/src/asmjit/arm32/a32_instdb.dart';

import 'test_random.dart';

/// An instruction of the goldens.
final class A32Case {
  final int instId;
  final List<Object> ops;

  /// The formatter's text (the input of LLVM).
  final String text;

  /// The port's encoding.
  final int opcode;

  A32Case(this.instId, this.ops, this.text, this.opcode);

  /// `text|bytes` (the unit hashed by the goldens).
  String get line => '$text|${A32Formatter.opcodeHex(opcode)}';
}

/// Maximum number of cases of a form.
const int kA32MaxCasesPerForm = 12;

/// Number of cases of a form written explicitly to the goldens (the others
/// are hashed).
const int kA32ExplicitCases = 3;

/// FNV-1a (64-bit) of [lines], each followed by '\n'.
String a32HashLines(Iterable<String> lines) {
  var h = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  for (final line in lines) {
    for (final c in '$line\n'.codeUnits) {
      h ^= c;
      h = (h * prime) & 0xFFFFFFFFFFFFFFFF;
    }
  }
  return '${(h >>> 32).toRadixString(16).padLeft(8, '0')}'
      '${(h & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}';
}

/// The data types accepted by [mask] (`A32Form.dtMask`).
List<A32DataType> _dtsOf(int mask) {
  if (mask == 0xFFFF) {
    return const [A32DataType.none, A32DataType.s16, A32DataType.s32];
  }
  return [
    for (final dt in A32DataType.values)
      if ((mask >> dt.value) & 1 != 0) dt
  ];
}

int _fieldBitsOf(A32Form form, int field) {
  var mask = 0;
  for (final occ in form.fields) {
    if (occ & 0xFF != field) continue;
    mask |= ((1 << ((occ >> 24) & 0xFF)) - 1) << ((occ >> 16) & 0xFF);
  }
  var bits = 0;
  while (mask >> bits != 0) {
    bits++;
  }
  return bits;
}

bool _hasField(A32Form form, int field) =>
    form.fields.any((occ) => occ & 0xFF == field);

/// Picks values: 0 = lowest, 1 = highest, 2 = random.
class _Picker {
  final TestRandom rnd;
  final int mode;
  _Picker(this.rnd, this.mode);

  T pick<T>(List<T> values) {
    if (values.isEmpty) throw StateError('no candidates');
    return switch (mode) {
      0 => values.first,
      1 => values.last,
      _ => values[rnd.nextUint32() % values.length],
    };
  }

  int rand(int n) => rnd.nextUint32() % n;
}

List<int> _range(int lo, int hi) => [for (var i = lo; i <= hi; i++) i];

/// Register ids allowed by the restriction of [spec] (ids among [all]).
List<int> _regsFor(A32OpSpec spec, List<int> all, List<int> regIds) {
  return all.where((id) {
    switch (spec.restrict) {
      case A32Restrict.kNe:
        return id != spec.restrictValue;
      case A32Restrict.kEq:
        return id == spec.restrictValue;
      case A32Restrict.kLe:
        return id <= spec.restrictValue;
      case A32Restrict.kNotSpPc:
        return id != 13 && id != 15;
      case A32Restrict.kNeOp:
        return id != regIds[spec.restrictValue];
    }
    return true;
  }).toList();
}

/// Candidate immediates of the operand [spec].
List<Object> _immCandidates(
    A32Form form, A32OpSpec spec, A32DataType dt, _Picker p) {
  final name = spec.name;
  final esize = dt.size * 8;
  switch (name) {
    case 'immA':
      final r = p.rand(16) * 2;
      final b = 1 + p.rand(255);
      final rot = r == 0 ? b : ((b >>> r) | (b << (32 - r))) & 0xFFFFFFFF;
      return [0, 1, 255, 0x3FC, 0xAB0000, rot, 0xF000000F, 0xFF000000];
    case 'immVFP':
      return [1.0, -2.0, 0.125, 0.5, 3.0, -1.5, 31.0];
    case 'immV':
      final b = p.rand(256);
      return switch (esize) {
        8 => [0, b, 0xFF],
        16 => [0, b, b << 8, 0xFF00],
        32 => [0, b, b << 8, b << 16, b << 24, (b << 8) | 0xFF, 0xFFFF],
        64 => [0, 0xFF00FF00FF00FF00, 0x00000000FFFFFFFF, -1],
        _ => [0],
      };
    case 'rot1':
      return [90, 270];
    case 'rot2':
      return [0, 90, 180, 270];
    case 'fbits':
      return [0, 1, 2, 7, 8, 15, 16, 31, 32, 1 + p.rand(16)];
    case 'sat':
      return [0, 1, 2, 15, 16, 31, 32, 1 + p.rand(16)];
    case 'lsb':
      return [0, 1, 7, 16, 31, p.rand(32)];
    case 'width':
      return [1, 2, 8, 16, 32, 1 + p.rand(16)];
    case 'n':
      if (esize > 0 && (spec.field < 0)) {
        return [0, 1, 2, esize ~/ 2, esize - 1, esize, 1 + p.rand(esize)];
      }
  }
  final bits = spec.field >= 0 ? _fieldBitsOf(form, spec.field) : 8;
  final max = (1 << bits) - 1;
  final values = <int>{0, 1, 2, 3, 7, 8, 15, 16, 31, 32, 63, 64, 255, max};
  values.add(p.rand(max + 1));
  if (spec.restrict == A32Restrict.kLe) {
    values.removeWhere((v) => v > spec.restrictValue);
    values.add(spec.restrictValue);
  }
  return values.where((v) => v <= max).toList()..sort();
}

List<A32ShiftOp?> _shiftCandidates(A32OpSpec spec, _Picker p) {
  final r = 1 + p.rand(31);
  final out = <A32ShiftOp?>[];
  switch (spec.shiftKind) {
    case A32ShiftKind.kAny:
      out.addAll([
        lsl(0),
        lsl(1),
        lsl(r),
        lsl(31),
        lsr(1),
        lsr(r),
        lsr(32),
        asr(1),
        asr(r),
        asr(32),
        ror(1),
        ror(r),
        ror(31),
        rrx,
      ]);
    case A32ShiftKind.kLsl:
      out.addAll([lsl(0), lsl(1), lsl(r), lsl(31)]);
    case A32ShiftKind.kAsr:
      out.addAll([asr(1), asr(r), asr(32)]);
    case A32ShiftKind.kRor:
      out.addAll([ror(0), ror(8), ror(16), ror(24)]);
    case A32ShiftKind.kLslOrAsr:
      out.addAll([lsl(0), lsl(1), lsl(r), lsl(31), asr(1), asr(r), asr(32)]);
  }
  if (spec.isOptional) out.insert(0, null);
  return out;
}

/// Builds the operands of [form] for [dt] (null when no combination is
/// found).
List<Object>? _operands(
    A32Form form, A32DataType dt, A32DataType dt2, _Picker p) {
  final specs = form.ops;
  final ops = <Object>[];
  final regIds = List<int>.filled(specs.length, -1);
  // GP registers already used: the others are preferred (LLVM rejects
  // many UNPREDICTABLE combinations the database allows, such as a load
  // with writeback to its base register).
  final used = <int>{};
  List<int> fresh(List<int> all) {
    final f = all.where((r) => !used.contains(r)).toList();
    return f.isEmpty ? all : f;
  }

  for (var i = 0; i < specs.length; i++) {
    final spec = specs[i];
    final nextConsecutive = i + 1 < specs.length &&
        (specs[i + 1].flags & A32OpFlags.kConsecutive) != 0 &&
        specs[i + 1].kind == A32OpKind.kGp;
    switch (spec.kind) {
      case A32OpKind.kGp:
        if ((spec.flags & A32OpFlags.kConsecutive) != 0) {
          final id = regIds[i - 1] + 1;
          regIds[i] = id;
          ops.add(A32Gp(id));
          break;
        }
        var all = _regsFor(spec, _range(0, 15), regIds);
        // LDRD/STRD/LDREXD... take an even register pair below r14.
        if (nextConsecutive)
          all = all.where((r) => r.isEven && r < 14).toList();
        if ((spec.flags & A32OpFlags.kSingleList) != 0) {
          all = all.where((r) => r != 13 && r != 15).toList();
        }
        final id = p.pick(fresh(all));
        used.add(id);
        if (nextConsecutive) used.add(id + 1);
        regIds[i] = id;
        ops.add((spec.flags & A32OpFlags.kSingleList) != 0
            ? A32RegList(1 << id)
            : A32Gp(id));
      case A32OpKind.kVecS:
      case A32OpKind.kVecD:
      case A32OpKind.kVecQ:
        final size = switch (spec.kind) {
          A32OpKind.kVecS => 32,
          A32OpKind.kVecD => 64,
          _ => 128,
        };
        final step = size == 128 ? 2 : 1;
        int id;
        if ((spec.flags & A32OpFlags.kConsecutive) != 0) {
          id = regIds[i - 1] + step;
        } else {
          var all = _range(0, size == 128 ? 15 : 31);
          if (spec.restrict != A32Restrict.kNone) {
            all = _regsFor(
                spec, all, [for (final r in regIds) size == 128 ? r ~/ 2 : r]);
          }
          // Room for the consecutive registers that follow.
          var following = 0;
          for (var j = i + 1;
              j < specs.length &&
                  (specs[j].flags & A32OpFlags.kConsecutive) != 0;
              j++) {
            following++;
          }
          all = all
              .where((r) => r + following <= (size == 128 ? 15 : 31))
              .toList();
          id = p.pick(all);
          if (size == 128) id *= 2;
        }
        regIds[i] = id;
        var v = A32Vec(size == 128 ? id ~/ 2 : id, size);
        if (spec.hasElement) {
          final bits = _hasField(form, A32Field.fi)
              ? _fieldBitsOf(form, A32Field.fi)
              : 0;
          v = v[p.pick(_range(0, (1 << bits) - 1))];
        }
        ops.add(v);
      case A32OpKind.kCReg:
      case A32OpKind.kCoproc:
        ops.add(p.pick(_range(0, 15)));
      case A32OpKind.kGpList:
        final base = ops.isNotEmpty && ops[0] is A32Mem
            ? (ops[0] as A32Mem).base?.id
            : null;
        final choices = [0x0001, 0x8000, 0x4010, 0x00FF, 0x5FFF];
        var mask = p.mode == 2 ? 1 + p.rand(0xFFFF) : p.pick(choices);
        mask &= ~(1 << 13);
        if (base != null) mask &= ~(1 << base);
        if (mask == 0) mask = 1;
        ops.add(A32RegList(mask));
      case A32OpKind.kVecSList:
      case A32OpKind.kVecDList:
        final s = spec.kind == A32OpKind.kVecSList;
        final first = p.pick(_range(0, 31));
        final maxCount = s ? 32 - first : (32 - first).clamp(1, 16);
        final count = p.pick(_range(1, maxCount));
        ops.add(A32VecList(A32Vec(first, s ? 32 : 64), count));
      case A32OpKind.kVecNList:
        final maxFirst = spec.restrict == A32Restrict.kLe
            ? spec.restrictValue
            : 32 - spec.count * spec.stride;
        final first = p.pick(_range(0, maxFirst));
        regIds[i] = first;
        var v = A32Vec.d(first);
        if (spec.hasElement) {
          final bits = _fieldBitsOf(form, A32Field.fi);
          v = v[p.pick(_range(0, (1 << bits) - 1))];
        }
        ops.add(spec.count == 1 && p.mode == 2 && p.rand(2) == 0
            ? v
            : A32VecList(v, spec.count, spec.stride));
      case A32OpKind.kZero:
        ops.add(0);
      case A32OpKind.kImm:
        if (spec.isOptional && p.mode == 0) break;
        ops.add(p.pick(_immCandidates(form, spec, dt, p)));
      case A32OpKind.kRel:
        final r = p.rand(1 << 16) * 4;
        final values = switch (form.relFormat) {
          A32RelFormat.kAdr => [0, 4, -4, 256, -256, 0x3FC, -0xFF000],
          A32RelFormat.kBlx => [0, 2, -6, 8, r + 2, -0x2000000, 0x1FFFFFE],
          _ => [0, 4, -8, 8, r, -r, -0x2000000, 0x1FFFFFC],
        };
        ops.add(p.pick(values));
      case A32OpKind.kShiftImm:
        final sh = p.pick(_shiftCandidates(spec, p));
        if (sh != null) ops.add(sh);
      case A32OpKind.kShiftReg:
        ops.add(A32ShiftOp.reg(
            p.pick(
                const [A32Shift.lsl, A32Shift.lsr, A32Shift.asr, A32Shift.ror]),
            A32Gp(p.pick(_regsFor(spec, _range(0, 14), regIds)))));
      case A32OpKind.kMem:
        ops.add(_mem(form, spec, dt, p, regIds, fresh, used));
      default:
        return null;
    }
  }
  return ops;
}

A32Mem _mem(A32Form form, A32OpSpec spec, A32DataType dt, _Picker p,
    List<int> regIds, List<int> Function(List<int>) fresh, Set<int> used) {
  var bases = _regsFor(spec, _range(0, 15), regIds);
  if (spec.field < 0 && spec.restrict == A32Restrict.kEq) {
    bases = [spec.restrictValue];
  }
  final base = A32Gp(p.pick(fresh(bases)));
  used.add(base.id);
  final modes = [
    if ((spec.memModes & A32MemModes.kFixed) != 0) A32OffsetMode.fixed,
    if ((spec.memModes & A32MemModes.kPre) != 0) A32OffsetMode.preIndex,
    if ((spec.memModes & A32MemModes.kPost) != 0) A32OffsetMode.postIndex,
  ];
  final mode = p.pick(modes);

  if (spec.memFixed != 0) {
    var size = spec.memFixed;
    if ((spec.flags & A32OpFlags.kMemFixedBySize) != 0) size *= dt.size;
    return p.rand(2) == 0
        ? A32Mem(base, size).post()
        : A32Mem.raw(base: base, mode: A32OffsetMode.preIndex);
  }
  if (spec.memIndexField >= 0) {
    var idx = _range(0, 14);
    if (spec.memIndexRestrict == A32Restrict.kNotSpPc) {
      idx = idx.where((r) => r != 13).toList();
    }
    final index = A32Gp(p.pick(fresh(idx)));
    final subtract = (spec.flags & A32OpFlags.kMemIndexSigned) != 0 &&
        (p.mode == 1 || (p.mode == 2 && p.rand(2) == 0));
    var shift = A32Shift.lsl;
    var amount = 0;
    if ((spec.flags & A32OpFlags.kMemIndexShift) != 0 && p.mode != 0) {
      final sh = p.pick(_shiftCandidates(
          A32OpSpec(A32OpKind.kShiftImm, shiftKind: spec.shiftKind), p));
      if (sh != null) {
        shift = sh.shift;
        amount = sh.amount;
      }
    }
    return A32Mem.raw(
        base: base,
        index: index,
        indexSubtract: subtract,
        shift: shift,
        shiftAmount: amount,
        mode: mode);
  }
  if (spec.memOffsetField >= 0) {
    final bits = _fieldBitsOf(form, spec.memOffsetField);
    final max = ((1 << bits) - 1) * spec.memOffsetMul;
    final signed = (spec.flags & A32OpFlags.kMemOffsetSigned) != 0;
    final r = p.rand((1 << bits)) * spec.memOffsetMul;
    final offsets = [0, spec.memOffsetMul, r, max];
    if (signed) offsets.addAll([-spec.memOffsetMul, -r, -max]);
    offsets.sort();
    final off = p.pick(offsets);
    return A32Mem.raw(base: base, offset: off, mode: mode);
  }
  return A32Mem.raw(base: base, mode: mode);
}

/// The cases of the form [formIndex] of `kA32Forms`.
List<A32Case> a32CasesOf(int formIndex) {
  final form = kA32Forms[formIndex];
  final rnd = TestRandom(formIndex + 1);
  final cases = <A32Case>[];
  final seen = <String>{};
  final dts = _dtsOf(form.dtMask);
  final dt2s = _dtsOf(form.dt2Mask);
  final conds = [
    A32Cond.al,
    if (form.hasCond) ...A32Cond.values.where((c) => c != A32Cond.na),
  ];

  void tryAdd(A32DataType dt, A32DataType dt2, A32Cond cond, _Picker p) {
    final ops = _operands(form, dt, dt2, p);
    if (ops == null) return;
    final instId = A32Inst.compose(form.instId, dt: dt, dt2: dt2, cond: cond);
    final A32Match m;
    try {
      m = a32Match(instId, ops);
    } on A32EmitError {
      return;
    }
    // Only cases encoded by this form (an earlier form of the instruction
    // may match the same operands).
    if (!identical(m.form, form)) return;
    final int opcode;
    try {
      opcode = a32EncodeOne(instId, ops);
    } on A32EmitError {
      return;
    }
    final text = A32Formatter.instructionToString(instId, ops);
    if (!seen.add(text)) return;
    cases.add(A32Case(instId, ops, text, opcode));
  }

  for (final dt in dts) {
    for (final dt2 in dt2s) {
      for (var mode = 0; mode < 2; mode++) {
        tryAdd(dt, dt2, A32Cond.al, _Picker(rnd, mode));
      }
    }
  }
  for (var attempt = 0;
      attempt < 40 && cases.length < kA32MaxCasesPerForm;
      attempt++) {
    final p = _Picker(rnd, 2);
    final dt = p.pick(dts);
    final dt2 = p.pick(dt2s);
    final cond = attempt.isEven ? A32Cond.al : p.pick(conds);
    tryAdd(dt, dt2, cond, p);
  }
  return cases;
}
