/// The typed RISC-V instruction API.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend.
/// [RVEmitterExplicit] has the role of upstream `a64::EmitterExplicitT`: it
/// is generated (tool/gen_rv_db.dart) from the instruction database, one
/// method per instruction, named as the instruction with `.` replaced by
/// `_` (`fadd_d`, `c_addi`, `amoadd_w_aqrl`; `and_`, `or_`, `xor_`, `not_`
/// as upstream names them), with the operands of the assembly syntax:
///
/// ```dart
/// a.addi(rv.a0, rv.a0, 1);              // addi a0, a0, 1
/// a.ld(rv.t0, rv.ptr(rv.sp, 8));        // ld t0, 8(sp)
/// a.fadd_d(rv.fa0, rv.fa0, rv.fa1, RVRoundingMode.rtz);
/// a.beq(rv.a0, rv.zero, label);
/// a.li(rv.a0, 0x123456789ABCDEF0);      // lui/addi/slli... sequence
/// ```
///
/// Immediates are `int` (or `Imm`); pc-relative targets are a `Label` or an
/// absolute address; the rounding mode is optional (`dyn` by default).
/// Every instruction goes through `emit()`, which checks and encodes it.
library;

import '../core/environment.dart';
import '../core/error.dart';
import '../core/func.dart';
import 'rv_inst_db.g.dart';
import 'rv_operand.dart';

part 'rv_emitter.g.dart';
