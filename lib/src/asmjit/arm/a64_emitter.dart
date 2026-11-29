/// The typed AArch64 instruction API (upstream `asmjit/arm/a64emitter.h`).
///
/// [A64EmitterExplicit] (`a64::EmitterExplicitT`) is generated from the
/// upstream declarations (`assets/db/a64_emitter.txt`,
/// `tool/gen_a64_emitter.dart`) and mixed into [A64Assembler], [A64Builder]
/// and [A64Compiler], as upstream, so the same code emits through any of
/// them:
///
/// ```dart
/// void gen<T extends A64EmitterExplicit<T>>(T cc) {
///   cc.add(x0, x1, x2, A64ShiftOp(A64Shift.lsl, 3));
///   cc.add(v0.s4(), v1.s4(), v2.s4());
///   cc.b_ne(label);
/// }
/// ```
///
/// Dart has no overloading: every upstream overload set is one method with
/// the upstream name (`and_` as upstream; `b_eq`...), as many positional
/// parameters as its longest overload (the ones past the shortest overload
/// are optional) and the operand class of the upstream types where all
/// overloads agree (`A64Gp`, `A64Vec`, `A64Mem`), `Operand` for several of
/// them and `Object` where an immediate is accepted (`int`, `double`, [Imm],
/// a shift such as `A64ShiftOp(A64Shift.lsl, 12)`, a condition such as
/// [A64Cond.eq] or a predicate) or a [Label]. With assertions enabled the
/// operands are checked against the upstream overloads (C++ does it at
/// compile time); every instruction goes through `emit()`, the port of
/// upstream `_emit()`, which validates and encodes it. The vector forms of
/// upstream (`Inst::kIdAdd_v`) are the same port id as the scalar ones;
/// `emit()` selects them by the operands, as upstream overload resolution.
library;

import '../core/builder.dart' show BaseBuilder;
import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/labels.dart';
import '../core/operand.dart';
import 'a64.dart';
import 'a64_inst_db.g.dart';

part 'a64_emitter.g.dart';

/// The builder node operand of an `emit()` operand of the AArch64 emitters
/// ([BaseBuilder.operandOf]): a condition code becomes an [A64CondOp].
Operand? a64OperandOf(Object o) => switch (o) {
      A64Cond() => A64CondOp(o),
      _ => null,
    };

bool _isImm(Object? o) =>
    o is int ||
    o is double ||
    o is Imm ||
    o is A64ShiftOp ||
    o is A64Cond ||
    o is A64CondOp;

bool _isLabel(Object? o) => o is Label || o is LabelOp;

/// Run-time test of an operand kind of the generated overload signatures.
bool _isKind(String kind, Object? o) => switch (kind) {
      'G' => o is A64Gp,
      'V' => o is A64Vec,
      'M' => o is A64Mem,
      'I' => _isImm(o),
      'L' => _isLabel(o),
      'c' => o is A64Cond,
      _ => false,
    };

const _kindNames = {
  'G': 'Gp',
  'V': 'Vec',
  'M': 'Mem',
  'I': 'Imm',
  'L': 'Label',
  'c': 'CondCode',
};

/// Whether [ops] (trailing nulls are absent operands) match one of the
/// upstream overloads [sigs] of [name]; throws [ArgumentError] otherwise.
/// Called in `assert()` by the generated methods.
bool _checkOverloads(String name, List<String> sigs, List<Object?> ops) {
  var n = ops.length;
  while (n > 0 && ops[n - 1] == null) {
    n--;
  }
  for (final sig in sigs) {
    if (sig.length != n) continue;
    var ok = true;
    for (var i = 0; i < n && ok; i++) {
      ok = _isKind(sig[i], ops[i]);
    }
    if (ok) return true;
  }
  final forms = sigs
      .map((s) => '$name(${s.split('').map((k) => _kindNames[k]).join(', ')})')
      .join(', ');
  throw ArgumentError(
      'a64 $name(${ops.take(n).join(', ')}) matches no upstream overload '
      '($forms)');
}
