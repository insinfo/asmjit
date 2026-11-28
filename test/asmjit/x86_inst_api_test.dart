// Port of the unit tests of asmjit/x86/x86instapi.cpp
// (`x86_inst_api_cpu_features`, `x86_inst_api_rm_features`) and tests of the
// validation wiring (DiagnosticOptions::kValidateAssembler and
// kValidateIntermediate, ValidationFlags::kEnableVirtRegs).
import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/host.dart';

CpuFeatureSet _features(int instId, List<Object> ops,
    {int options = 0, BaseReg? extraReg}) {
  final f = CpuFeatureSet();
  expect(
      InstAPI.queryFeatures(Arch.x64, instId, ops, f,
          options: options, extraReg: extraReg),
      AsmJitError.ok);
  return f;
}

String _rmFeature(int instId, List<Object> ops) {
  final rwi = InstRWInfo();
  expect(InstAPI.queryRWInfo(Arch.x64, instId, ops, rwi), AsmJitError.ok);
  return rwi.rmFeature;
}

void main() {
  final eax = X86Gp.r32(0), al = X86Gp.r8(0), rax = X86Gp.r64(0);
  final rbx = X86Gp.r64(3), ebx = X86Gp.r32(3);
  final xmm1 = X86Xmm(1), xmm2 = X86Xmm(2), xmm3 = X86Xmm(3);
  final ymm1 = X86Ymm(1), ymm2 = X86Ymm(2), ymm3 = X86Ymm(3);
  final mm1 = X86Mm(1);
  final k1 = X86KReg(1);

  group('x86_inst_api_cpu_features', () {
    test('SSE2+ features of legacy instructions', () {
      expect(_features(X86InstId.kPaddd, [xmm1, xmm2]).has(X86Feature.kSSE2),
          isTrue);
      expect(_features(X86InstId.kAddsubpd, [xmm1, xmm2]).has(X86Feature.kSSE3),
          isTrue);
      expect(_features(X86InstId.kPshufb, [xmm1, xmm2]).has(X86Feature.kSSSE3),
          isTrue);
      expect(
          _features(X86InstId.kBlendpd, [xmm1, xmm2, Imm(1)])
              .has(X86Feature.kSSE4_1),
          isTrue);
      expect(_features(X86InstId.kCrc32, [eax, al]).has(X86Feature.kSSE4_2),
          isTrue);
    });

    test('AVX+ features of AVX instructions', () {
      bool has(int id, List<Object> ops, int f) => _features(id, ops).has(f);
      expect(
          has(X86InstId.kVpaddd, [xmm1, xmm2, xmm3], X86Feature.kAVX), isTrue);
      expect(
          has(X86InstId.kVpaddd, [ymm1, ymm2, ymm3], X86Feature.kAVX2), isTrue);
      expect(has(X86InstId.kVaddsubpd, [xmm1, xmm2, xmm3], X86Feature.kAVX),
          isTrue);
      expect(has(X86InstId.kVaddsubpd, [ymm1, ymm2, ymm3], X86Feature.kAVX),
          isTrue);
      expect(
          has(X86InstId.kVpshufb, [xmm1, xmm2, xmm3], X86Feature.kAVX), isTrue);
      expect(has(X86InstId.kVpshufb, [ymm1, ymm2, ymm3], X86Feature.kAVX2),
          isTrue);
      expect(
          has(X86InstId.kVblendpd, [xmm1, xmm2, xmm3, Imm(1)], X86Feature.kAVX),
          isTrue);
      expect(
          has(X86InstId.kVblendpd, [ymm1, ymm2, ymm3, Imm(1)], X86Feature.kAVX),
          isTrue);
      expect(has(X86InstId.kVpunpcklbw, [xmm1, xmm2, xmm3], X86Feature.kAVX),
          isTrue);
      expect(has(X86InstId.kVpunpcklbw, [ymm1, ymm2, ymm3], X86Feature.kAVX2),
          isTrue);
    });

    test('AVX2 / AVX512 features of vpgatherxx instructions', () {
      var f = _features(
          X86InstId.kVpgatherdd, [xmm1, X86Mem(base: rax, index: xmm2), xmm3]);
      expect(f.has(X86Feature.kAVX2), isTrue);
      expect(f.has(X86Feature.kAVX512_F), isFalse);

      // NOTE: This instruction is unencodable, but sometimes this signature is
      // used to check the support (without the {k}).
      f = _features(
          X86InstId.kVpgatherdd, [xmm1, X86Mem(base: rax, index: xmm2)]);
      expect(f.has(X86Feature.kAVX2), isFalse);
      expect(f.has(X86Feature.kAVX512_F), isTrue);

      f = _features(
          X86InstId.kVpgatherdd, [xmm1, X86Mem(base: rax, index: xmm2)],
          extraReg: k1);
      expect(f.has(X86Feature.kAVX2), isFalse);
      expect(f.has(X86Feature.kAVX512_F), isTrue);
    });
  });

  group('x86_inst_api_rm_features', () {
    test('RM/feature of PEXTRW', () {
      expect(_rmFeature(X86InstId.kPextrw, [eax, mm1, Imm(1)]), '');
      expect(_rmFeature(X86InstId.kPextrw, [eax, xmm1, Imm(1)]), 'SSE4_1');
    });

    test('RM/feature of AVX512 shift instructions', () {
      expect(_rmFeature(X86InstId.kVpslld, [xmm1, xmm2, Imm(8)]), 'AVX512_F');
      expect(_rmFeature(X86InstId.kVpsllq, [ymm1, ymm2, Imm(8)]), 'AVX512_F');
      expect(_rmFeature(X86InstId.kVpsrad, [xmm1, xmm2, Imm(8)]), 'AVX512_F');
      expect(_rmFeature(X86InstId.kVpsrld, [ymm1, ymm2, Imm(8)]), 'AVX512_F');
      expect(_rmFeature(X86InstId.kVpsrlq, [xmm1, xmm2, Imm(8)]), 'AVX512_F');
      expect(_rmFeature(X86InstId.kVpslldq, [xmm1, xmm2, Imm(8)]), 'AVX512_BW');
      expect(_rmFeature(X86InstId.kVpsllw, [ymm1, ymm2, Imm(8)]), 'AVX512_BW');
      expect(_rmFeature(X86InstId.kVpsraw, [xmm1, xmm2, Imm(8)]), 'AVX512_BW');
      expect(_rmFeature(X86InstId.kVpsrldq, [ymm1, ymm2, Imm(8)]), 'AVX512_BW');
      expect(_rmFeature(X86InstId.kVpsrlw, [xmm1, xmm2, Imm(8)]), 'AVX512_BW');
      expect(_rmFeature(X86InstId.kVpslld, [xmm1, xmm2, xmm3]), '');
      expect(_rmFeature(X86InstId.kVpsllw, [xmm1, xmm2, xmm3]), '');
    });
  });

  group('validation', () {
    test('InstAPI.validate dispatches by architecture', () {
      expect(InstAPI.validate(Arch.x86, X86InstId.kAdd, [eax, rbx]),
          AsmJitError.invalidUseOfGpq);
      expect(InstAPI.validate(Arch.x64, X86InstId.kAdd, [eax, rbx]),
          AsmJitError.invalidInstruction);
      expect(InstAPI.validate(Arch.x64, X86InstId.kAdd, [rax, rbx]),
          AsmJitError.ok);
      // Upstream's AArch64 validate() is a TODO that accepts everything.
      expect(InstAPI.validate(Arch.aarch64, A64InstId.kAdd, [eax]),
          AsmJitError.ok);
      expect(InstAPI.validate(Arch.unknown, X86InstId.kAdd, []),
          AsmJitError.invalidArch);
    });

    test('virtual registers need ValidationFlags.kEnableVirtRegs', () {
      final v = X86Gp.r32(Globals.kMinVirtId + 3);
      expect(x86Validate(true, X86InstId.kAdd, [v, ebx]),
          AsmJitError.illegalVirtReg);
      expect(
          x86Validate(true, X86InstId.kAdd, [v, ebx],
              validationFlags: ValidationFlags.kEnableVirtRegs),
          AsmJitError.ok);
      expect(
          x86Validate(
              true, X86InstId.kMov, [eax, X86Mem.base(X86Gp.r64(v.id))]),
          AsmJitError.illegalVirtReg);
      // A physical id that is not a register of the target.
      expect(x86Validate(false, X86InstId.kAdd, [X86Gp.r32(8), ebx]),
          AsmJitError.invalidPhysId);
      expect(x86Validate(true, X86InstId.kAdd, [X86Gp.r32(40), ebx]),
          AsmJitError.invalidPhysId);
    });

    test('the assembler validates only with kValidateAssembler', () {
      final code = CodeHolder(env: Environment.x64SysV());
      final a = X86Assembler(code);
      // Without validation the encoder sees the invalid operands.
      expect(() => a.emit(X86InstId.kAdd, [eax, rbx]),
          throwsA(isA<X86EmitError>()));

      a.diagnosticOptions = DiagnosticOptions.kValidateAssembler;
      expect(
          () => a.emit(X86InstId.kAdd, [eax, rbx]),
          throwsA(isA<AsmJitException>()
              .having((e) => e.code, 'code', AsmJitError.invalidInstruction)));

      // The state of the next instruction is reset after a failure.
      a.instOptions = X86EmitOptions.kX86_Lock;
      expect(
          () => a.emit(X86InstId.kAdd, [eax, ebx]),
          throwsA(isA<AsmJitException>()
              .having((e) => e.code, 'code', AsmJitError.invalidLockPrefix)));
      a.emit(X86InstId.kAdd, [eax, ebx]);
      expect(code.text.buffer.bytes, [0x01, 0xD8]);
    });

    test('a validation error is reported to the error handler', () {
      final code = CodeHolder(env: Environment.x86());
      final a = X86Assembler(code)
        ..diagnosticOptions = DiagnosticOptions.kValidateAssembler;
      final handler = _RecordingHandler();
      a.setErrorHandler(handler);
      expect(() => a.emit(X86InstId.kAdd, [eax, rbx]),
          throwsA(isA<AsmJitException>()));
      expect(handler.errors, [AsmJitError.invalidUseOfGpq]);
    });

    test('the compiler validates with kValidateIntermediate', () {
      final cc = X86Compiler(env: x64TestEnv());
      final a = cc.newGp32('a');
      final b = cc.newGp64('b');
      // Off by default: an invalid instruction is added.
      cc.inst(X86InstId.kAdd, [a, b]);

      cc.diagnosticOptions = DiagnosticOptions.kValidateIntermediate;
      // Virtual registers are accepted (`is_compiler()`).
      cc.add(a, a);
      cc.mov(X86Mem.base(b, disp: 4), a);
      expect(
          () => cc.inst(X86InstId.kAdd, [a, b]),
          throwsA(isA<AsmJitException>()
              .having((e) => e.code, 'code', AsmJitError.invalidInstruction)));
    });

    test('a function compiles and serializes with validation', () {
      final code = CodeHolder(env: x64TestEnv());
      final cc = X86Compiler(env: code.env, labelManager: code.labelManager)
        ..diagnosticOptions = DiagnosticOptions.kValidateIntermediate |
            DiagnosticOptions.kValidateAssembler;
      final dst = cc.newGpPtr('dst');
      final val = cc.newGp32('val');
      final signature = FuncSignature()
        ..setRet(TypeId.void_)
        ..addArg(TypeId.uintPtr)
        ..addArg(TypeId.int32);
      final func = cc.addFunc(signature);
      func.setArg(0, 0, dst);
      func.setArg(1, 0, val);
      final done = cc.newLabel();
      cc.cmp(val, Imm(0));
      cc.je(done);
      cc.mov(X86Mem.base(dst, disp: 4, size: 4), val);
      cc.bind(done);
      cc.endFunc();
      cc.finalize();
      // `Compiler::finalize()` passes the diagnostic options to the
      // assembler, which validates what the register allocator produced.
      final a = X86Assembler(code);
      cc.serializeToAssembler(a);
      expect(a.diagnosticOptions & DiagnosticOptions.kValidateAssembler,
          DiagnosticOptions.kValidateAssembler);
      expect(code.text.buffer.length, greaterThan(0));
    });
  });
}

class _RecordingHandler implements ErrorHandler {
  final errors = <AsmJitError>[];
  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) =>
      errors.add(err);
}
