/// AsmJit RISC-V 64 (RV64GC) backend.
///
/// **No upstream counterpart**: upstream asmjit has no RISC-V backend; this
/// one follows the design of its AArch64 backend, with the instruction data
/// of the official RISC-V opcode database (riscv/riscv-opcodes).
///
/// The register constants (`a0`, `sp`, `x0`, `f0`, `fa0`...) clash with
/// the AArch64 ones of `package:asmjit/asmjit.dart`, so import this library
/// with a prefix:
///
/// ```dart
/// import 'package:asmjit/asmjit.dart';
/// import 'package:asmjit/riscv.dart' as rv;
///
/// final code = CodeHolder(env: const Environment(arch: Arch.riscv64));
/// final a = rv.RV64Assembler(code);
/// a.add(rv.a0, rv.a0, rv.a1);
/// a.ret();
/// ```
library asmjit.riscv;

export 'src/asmjit/riscv/rv_assembler.dart';
export 'src/asmjit/riscv/rv_builder.dart';
export 'src/asmjit/riscv/rv_compiler.dart';
export 'src/asmjit/riscv/rv_emit.dart'
    show RVEmitError, rvSelectForm, rvCanonicalOps;
export 'src/asmjit/riscv/rv_emit_helper.dart';
export 'src/asmjit/riscv/rv_emitter.dart';
export 'src/asmjit/riscv/rv_formatter.dart';
export 'src/asmjit/riscv/rv_func.dart';
export 'src/asmjit/riscv/rv_inst_api.dart';
export 'src/asmjit/riscv/rv_inst_db.g.dart';
export 'src/asmjit/riscv/rv_instdb.dart';
export 'src/asmjit/riscv/rv_operand.dart';
export 'src/asmjit/riscv/rv_rapass.dart';
export 'src/asmjit/riscv/rv_serializer.dart';
