/// AsmJit - JIT Assembler for Dart
///
/// A port of the AsmJit library from C++ to Dart.
/// Provides JIT code generation capabilities using FFI.
library asmjit;

// Core
export 'src/asmjit/core/error.dart';
export 'src/asmjit/core/globals.dart';
export 'src/asmjit/core/environment.dart';
export 'src/asmjit/core/arch.dart';
export 'src/asmjit/core/code_buffer.dart';
export 'src/asmjit/core/code_holder.dart';
export 'src/asmjit/core/code_writer.dart';
export 'src/asmjit/core/fixup.dart';
export 'src/asmjit/core/labels.dart';
export 'src/asmjit/core/operand.dart';
export 'src/asmjit/core/reg_type.dart';
export 'src/asmjit/core/const_pool.dart';
export 'src/asmjit/core/formatter.dart'
    hide appendUint, appendInt, appendHex, padEnd;
export 'src/asmjit/core/logger.dart';
export 'src/asmjit/core/emitter.dart';
export 'src/asmjit/core/assembler.dart';
export 'src/asmjit/core/inst_api.dart';
export 'src/asmjit/core/type.dart';
export 'src/asmjit/core/condcode.dart';
export 'src/asmjit/core/func.dart';

// UJIT (Universal JIT)
export 'src/asmjit/ujit/ujitbase.dart';
export 'src/asmjit/ujit/uniop.dart';
export 'src/asmjit/ujit/unicondition.dart';
export 'src/asmjit/ujit/unicompiler.dart';
export 'src/asmjit/ujit/vecconsttable.dart';

export 'src/asmjit/core/builder.dart'
    hide Operand, NodeType, InstNode, LabelNode;
export 'src/asmjit/core/compiler.dart';

// Runtime
export 'src/asmjit/runtime/libc.dart';
export 'src/asmjit/runtime/virtmem.dart';
export 'src/asmjit/runtime/jit_allocator.dart'
    show
        JitAllocator,
        JitAllocatorCreateParams,
        JitAllocatorOptions,
        JitAllocatorSpan,
        JitAllocatorSpanFlags,
        JitAllocatorStatistics,
        JitAllocatorWriteScope,
        JitAllocatorWriteScopeData;
export 'src/asmjit/runtime/jit_runtime.dart';
export 'src/asmjit/runtime/cpuinfo.dart'
    show
        ArmFeature,
        CpuFeatures,
        CpuFeaturesArm,
        CpuFeaturesX86,
        CpuHints,
        CpuInfo,
        X86Feature;

// x86
export 'src/asmjit/x86/x86.dart';
export 'src/asmjit/x86/x86_operands.dart';
export 'src/asmjit/x86/x86_cond.dart';
export 'src/asmjit/x86/x86_assembler.dart';
export 'src/asmjit/x86/x86_emit.dart' show X86EmitOptions, X86EmitError;
export 'src/asmjit/x86/x86_opcode.dart'
    show X86Encoding, X86InstDbFlags, X86Avx512Flags;
export 'src/asmjit/x86/x86_builder.dart';
export 'src/asmjit/x86/x86_compiler.dart';
export 'src/asmjit/x86/x86_emitter.dart';
export 'src/asmjit/x86/x86_func.dart';
export 'src/asmjit/x86/x86_simd.dart';
export 'src/asmjit/x86/x86_inst_db.g.dart';
export 'src/asmjit/x86/x86_inst_api.dart'
    show x86Validate, x86QueryFeatures, x86IsDefinedId;
export 'src/asmjit/x86/x86_serializer.dart';
export 'src/asmjit/x86/x86_formatter.dart';

// ARM64
export 'src/asmjit/arm/a64.dart' hide sp;
export 'src/asmjit/arm/a64_assembler.dart';
export 'src/asmjit/arm/a64_emit.dart' show A64EmitError;
export 'src/asmjit/arm/a64_predicate.dart';
export 'src/asmjit/arm/a64_builder.dart';
export 'src/asmjit/arm/a64_compiler.dart';
export 'src/asmjit/arm/a64_emitter.dart';
export 'src/asmjit/arm/a64_code_builder.dart';
export 'src/asmjit/arm/a64_func.dart';
export 'src/asmjit/arm/a64_inst_db.g.dart';
export 'src/asmjit/arm/a64_inst_api.dart';
export 'src/asmjit/arm/a64_serializer.dart';
export 'src/asmjit/arm/a64_formatter.dart';

// RISC-V 64 (no upstream counterpart). The register constants are exported
// by package:asmjit/riscv.dart, to be imported with a prefix.
export 'src/asmjit/riscv/rv_assembler.dart';
export 'src/asmjit/riscv/rv_emitter.dart';
export 'src/asmjit/riscv/rv_formatter.dart';
export 'src/asmjit/riscv/rv_inst_api.dart';
export 'src/asmjit/riscv/rv_inst_db.g.dart';
export 'src/asmjit/riscv/rv_operand.dart'
    show RVGp, RVFp, RVMem, RVRoundingMode, RVFence;

// AArch32 (A32): the classes; the registers and operand helpers (`r0`,
// `d0`, `ptr()`, `lsl()`...) are in package:asmjit/a32.dart.
export 'src/asmjit/arm32/a32.dart'
    show
        A32Gp,
        A32Vec,
        A32Cond,
        A32Shift,
        A32DataType,
        A32Inst,
        A32ShiftOp,
        A32RegList,
        A32VecList,
        A32OffsetMode,
        A32Mem;
export 'src/asmjit/arm32/a32_assembler.dart';
export 'src/asmjit/arm32/a32_builder.dart';
export 'src/asmjit/arm32/a32_compiler.dart';
export 'src/asmjit/arm32/a32_emit.dart' show A32EmitError;
export 'src/asmjit/arm32/a32_emit_helper.dart'
    show A32EmitHelper, A32EmitterTarget, a32RegOf;
export 'src/asmjit/arm32/a32_func.dart';
export 'src/asmjit/arm32/a32_rapass.dart' show A32RAPass, a32EmitMovImm32;
export 'src/asmjit/arm32/a32_serializer.dart';
export 'src/asmjit/arm32/a32_emitter.dart';
export 'src/asmjit/arm32/a32_formatter.dart';
export 'src/asmjit/arm32/a32_inst_api.dart';
export 'src/asmjit/arm32/a32_inst_db.g.dart' show A32InstId, kA32InstNames;

// Inline
export 'src/inline/inline_bytes.dart';
export 'src/inline/inline_asm.dart';
