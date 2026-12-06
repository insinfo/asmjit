/// AsmJit AArch32 (A32, ARM state) backend: registers, operands, the
/// assembler, the builder and the compiler.
///
/// Upstream asmjit has no AArch32 backend (only the instruction database
/// `db/isa_aarch32.json`); this one is generated from that database and
/// validated against LLVM. Import it with a prefix, as its register names
/// (`r0`, `d0`, `sp`, `lr`...) are also AArch64 ones:
///
/// ```dart
/// import 'package:asmjit/asmjit.dart';
/// import 'package:asmjit/a32.dart' as a32;
///
/// final a = A32Assembler(CodeHolder(env: Environment.arm()));
/// a.add(a32.r0, a32.r0, a32.r1);
/// a.bx(a32.lr);
/// ```
library;

export 'src/asmjit/arm32/a32.dart';
export 'src/asmjit/arm32/a32_assembler.dart';
export 'src/asmjit/arm32/a32_builder.dart';
export 'src/asmjit/arm32/a32_compiler.dart';
export 'src/asmjit/arm32/a32_emit.dart'
    show A32EmitError, encodeAArch32Imm, decodeAArch32Imm, a32EncodeOne;
export 'src/asmjit/arm32/a32_emitter.dart';
export 'src/asmjit/arm32/a32_formatter.dart';
export 'src/asmjit/arm32/a32_inst_api.dart';
export 'src/asmjit/arm32/a32_inst_db.g.dart' show A32InstId, kA32InstNames;
