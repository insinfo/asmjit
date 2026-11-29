/// The typed x86 instruction API (upstream `asmjit/x86/x86emitter.h`).
///
/// [X86EmitterExplicit] (`x86::EmitterExplicitT`) and [X86EmitterImplicit]
/// (`x86::EmitterImplicitT`) are generated from the upstream declarations
/// (`assets/db/x86_emitter.txt`, `tool/gen_x86_emitter.dart`) and mixed into
/// [X86Assembler], [X86Builder] (both implicit, as upstream) and
/// [X86Compiler] (explicit only), so the same code emits through any of
/// them:
///
/// ```dart
/// void gen<T extends X86EmitterExplicit<T>>(T cc) {
///   cc.mov(eax, 1);
///   cc.add(eax, dwordPtr(rcx, 8));
///   cc.k(k1).z().vaddps(zmm0, zmm1, zmm2);
///   cc.short_().jnz(label);
/// }
/// ```
///
/// Dart has no overloading: every upstream overload set is one method with
/// the upstream name (`and_`, `or_`, `not_`, `int_`; `in_` for the Dart
/// keyword), as many positional parameters as its longest overload (the
/// ones past the shortest overload are optional) and the operand class of
/// the upstream types where all overloads agree (`X86Gp`, `BaseMem`...),
/// `Operand` for several register/memory classes and `Object` where an
/// immediate (`int` or [Imm]) or a [Label] is accepted. With assertions
/// enabled the operands are checked against the upstream overloads (C++
/// does it at compile time); every instruction goes through `emit()`, the
/// port of upstream `_emit()`, which validates and encodes it.
///
/// Options return the emitter, as upstream's `This&`: `rep(zcx)`,
/// `lock()`, `short_()`, `long_()`, `k(kreg)`, `z()`, `sae()`, `rnSae()`...
/// (non-instruction helpers are camelCase as in the rest of the port:
/// `modRm()`, `notTaken()`, `ptrZsi()`, `intptrPtr()`).
library;

import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import '../core/labels.dart';
import '../core/operand.dart';
import 'x86.dart';
import 'x86_cond.dart';
import 'x86_emit.dart' show X86EmitOptions;
import 'x86_inst_db.g.dart';
import 'x86_operands.dart';
import 'x86_simd.dart';

part 'x86_emitter.g.dart';

bool _isVec(Object? o) => o is X86Xmm || o is X86Ymm || o is X86Zmm;

bool _isImm(Object? o) => o is int || o is Imm;

bool _isLabel(Object? o) => o is Label || o is LabelOp;

/// Run-time test of an operand kind of the generated overload signatures.
bool _isKind(String kind, Object? o) => switch (kind) {
      'G' => o is X86Gp,
      'V' => _isVec(o),
      'M' => o is BaseMem,
      'I' => _isImm(o),
      'L' => _isLabel(o),
      'K' => o is X86KReg,
      'm' => o is X86Mm,
      's' => o is X86St,
      'b' => o is X86Bnd,
      'S' => o is X86SReg,
      'C' => o is X86CReg,
      'D' => o is X86DReg,
      'T' => o is X86Tmm,
      'c' => o is X86Cond,
      _ => false,
    };

const _kindNames = {
  'G': 'Gp', 'V': 'Vec', 'M': 'Mem', 'I': 'Imm', 'L': 'Label', //
  'K': 'KReg', 'm': 'Mm', 's': 'St', 'b': 'Bnd', 'S': 'SReg', 'C': 'CReg',
  'D': 'DReg', 'T': 'Tmm', 'c': 'CondCode',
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
      'x86 $name(${ops.take(n).join(', ')}) matches no upstream overload '
      '($forms)');
}
