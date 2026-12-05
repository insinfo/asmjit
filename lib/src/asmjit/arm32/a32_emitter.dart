/// The typed AArch32 (A32) instruction API.
///
/// **No upstream counterpart** (upstream has no AArch32 backend). The mixin
/// [A32EmitterExplicit] is generated from upstream's `db/isa_aarch32.json`
/// (tool/gen_a32_db.dart): one method per instruction, named as the
/// instruction (`and_` and `yield_` as Dart cannot use the C++ names), in
/// the style of the AArch64 mixin (`a64::EmitterExplicitT`).
///
/// The condition code and the data types are parts of the instruction id
/// (`InstIdParts::kARM_Cond`, `kA32_DT`, `kA32_DT2` of asmjit/core/inst.h).
/// A method takes them as leading operands, as upstream's AArch64 API takes
/// the condition code first (`b(CondCode::kEQ, label)`):
///
/// ```dart
/// a.add(r0, r1, r2, lsl(3));                     // add r0, r1, r2, lsl #3
/// a.add(A32Cond.eq, r0, r1, 1);                  // addeq r0, r1, #1
/// a.vadd(A32DataType.i16, d0, d1, d2);           // vadd.i16 d0, d1, d2
/// a.vcvt(A32DataType.f32, A32DataType.s32, s0, s1); // vcvt.f32.s32 s0, s1
/// a.b(A32Cond.ne, label);                        // bne label
/// ```
///
/// Every method goes through `emit()`, which selects the A32 form of the
/// instruction matching the operands and encodes it (a32_emit.dart).
library;

import 'a32.dart';
import 'a32_inst_db.g.dart';

part 'a32_emitter.g.dart';

/// Emits [instId] with [ops] through [emitter]: the leading [A32Cond] and
/// [A32DataType] operands become parts of the instruction id
/// ([A32Inst.compose]), null operands (absent optional ones) are dropped.
void _a32Emit(A32EmitterExplicit emitter, int instId, List<Object?> ops) {
  var i = 0;
  var cond = A32Cond.al;
  if (i < ops.length && ops[i] is A32Cond) cond = ops[i++] as A32Cond;
  var dt = A32DataType.none;
  var dt2 = A32DataType.none;
  if (i < ops.length && ops[i] is A32DataType) dt = ops[i++] as A32DataType;
  if (i < ops.length && ops[i] is A32DataType) dt2 = ops[i++] as A32DataType;
  emitter.emit(A32Inst.compose(instId, dt: dt, dt2: dt2, cond: cond), [
    for (; i < ops.length; i++)
      if (ops[i] != null) ops[i]!
  ]);
}
