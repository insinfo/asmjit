// AArch64 UniCompiler loads and stores whose lowering depends on the address
// form, as in upstream's unicompiler_a64.cpp: element inserts use LD1 for a
// plain `[base]` and a load + MOV otherwise, element extracts use ST1 for
// `[base]`, broadcasts use LD1R for `[base]`, and `vec_load_mem()` computes
// the address first when a shifted index does not match the access size.
// Also checks that the CSSC forms of the GP operations encode.
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/ujit_run.dart';

Uint8List _u8(List<int> v) => Uint8List.fromList(v);

String _hex(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

/// `[base]` (a register holding the address of [m]), `[base, #3]`, or
/// `[base, index, lsl #shift]` with a zero index.
BaseMem _form(UniCompiler cc, BaseMem m, String form) {
  final mem = m as A64Mem;
  final t = cc.newGpPtr('t') as A64Gp;
  cc.emit3i(UniOpRRR.add, t, mem.base!, Imm(mem.offset));
  if (form == 'base') return A64Mem.base(t);
  if (form == 'base+3') return A64Mem.baseOffset(t, 3);
  final shift = int.parse(form.substring('index<<'.length));
  final i = cc.newGpPtr('i') as A64Gp;
  cc.emitMov(i, Imm(0));
  return A64Mem.baseIndex(t, i, shift: shift);
}

void main() {
  final a = _u8(List.generate(16, (i) => 0xC0 + i));
  final mem = _u8([
    0x81, 0x7F, 0x02, 0xFE, 0x13, 0xE4, 0x75, 0x96, //
    0xA7, 0x58, 0x39, 0xCA, 0x1B, 0x8C, 0x6D, 0x4E,
  ]);
  // The window read from the address of each form.
  List<int> window(String form) =>
      form == 'base+3' ? [...mem.sublist(3), 0, 0, 0] : mem;

  group('A64 address forms', () {
    // loadInsert: element size of each op (upstream opcode_info_2vm).
    const inserts = {
      UniOpVM.loadInsertU8: 1,
      UniOpVM.loadInsertU16: 2,
      UniOpVM.loadInsertU32: 4,
      UniOpVM.loadInsertU64: 8,
      UniOpVM.loadInsertF32: 4,
      UniOpVM.loadInsertF32x2: 8,
      UniOpVM.loadInsertF64: 8,
    };
    for (final form in ['base', 'base+3']) {
      inserts.forEach((op, size) {
        for (var idx = 0; idx < 16 ~/ size; idx++) {
          test('${op.name}[$idx] $form', () {
            final r = runUjit((cc, d, x, y, z, m) {
              cc.emit2v(UniOpVV.mov, d, x);
              cc.emitVM(op, d, _form(cc, m, form), idx: idx);
            }, a, a, mem);
            final expected = Uint8List.fromList(a)
              ..setRange(idx * size, idx * size + size, window(form));
            expect(_hex(r), _hex(expected));
          });
        }
      });

      const broadcasts = {
        UniOpVV.broadcastU8Z: 1,
        UniOpVV.broadcastU8: 1,
        UniOpVV.broadcastU16Z: 2,
        UniOpVV.broadcastU16: 2,
        UniOpVV.broadcastU32: 4,
        UniOpVV.broadcastF32: 4,
        UniOpVV.broadcastU64: 8,
        UniOpVV.broadcastF64: 8,
      };
      broadcasts.forEach((op, size) {
        test('${op.name} $form', () {
          final r = runUjit((cc, d, x, y, z, m) {
            cc.emit2v(op, d, _form(cc, m, form));
          }, a, a, mem);
          final e = window(form).sublist(0, size);
          expect(_hex(r), _hex([for (var i = 0; i < 16 ~/ size; i++) ...e]));
        });
      });

      for (final op in [
        UniOpMV.storeExtractU16,
        UniOpMV.storeExtractU32,
        UniOpMV.storeExtractU64
      ]) {
        final size = switch (op) {
          UniOpMV.storeExtractU16 => 2,
          UniOpMV.storeExtractU32 => 4,
          _ => 8,
        };
        for (var idx = 0; idx < 16 ~/ size; idx++) {
          test('${op.name}[$idx] $form', () {
            final r = runUjit((cc, d, x, y, z, m) {
              cc.emitMV(op, _form(cc, m, form), x, idx: idx);
              cc.emitVM(UniOpVM.load128U32, d, m);
            }, a, a, mem);
            final at = form == 'base+3' ? 3 : 0;
            final expected = Uint8List.fromList(mem)
              ..setRange(at, at + size, a.sublist(idx * size));
            expect(_hex(r), _hex(expected));
          });
        }
      }
    }

    // `vec_load_mem()`: LDR takes an index shifted by the access size only;
    // other shifts compute the address in a temporary first.
    for (final (op, size) in [
      (UniOpVM.load32U32, 4),
      (UniOpVM.load64U64, 8),
      (UniOpVM.load128U32, 16),
    ]) {
      for (final shift in [0, 2, 3, 4]) {
        test('${op.name} [base, index, lsl #$shift]', () {
          final r = runUjit((cc, d, x, y, z, m) {
            cc.emitVM(op, d, _form(cc, m, 'index<<$shift'));
          }, a, a, mem);
          expect(_hex(r),
              _hex([...mem.sublist(0, size), ...List.filled(16 - size, 0)]));
        });
      }
    }
  }, skip: skipUnlessA64Host);

  // CSSC (FEAT_CSSC) forms of emit_2i/emit_3i and adds_u8: compiled with
  // CSSC in the CPU features and assembled with validation (the host need
  // not have CSSC).
  test('A64 CSSC forms encode', () {
    final code = CodeHolder(env: Environment.aarch64());
    final cc = A64Compiler(env: code.env, labelManager: code.labelManager);
    cc.diagnosticOptions |= DiagnosticOptions.kValidateAssembler |
        DiagnosticOptions.kValidateIntermediate;
    final features = CpuFeatures()
      ..add(ArmFeature.kARMv8a)
      ..add(ArmFeature.kASIMD)
      ..add(ArmFeature.kCSSC);
    final uc = UniCompiler(cc, features: features);
    uc.addFunc(FuncSignature.build([TypeId.int64], TypeId.int64));
    final x = uc.newGp64('x');
    final y = uc.newGp64('y');
    uc.setArg(0, x);
    uc.emit2i(UniOpRR.abs, y, x);
    uc.emit2i(UniOpRR.ctz, y, y);
    for (final op in [
      UniOpRRR.sMin,
      UniOpRRR.sMax,
      UniOpRRR.uMin,
      UniOpRRR.uMax
    ]) {
      uc.emit3i(op, y, y, x);
      uc.emit3i(op, y, y, Imm(100));
    }
    uc.ret([y]);
    uc.endFunc();

    final sb = StringBuffer();
    for (BaseNode? n = cc.nodes.first; n != null; n = n.next) {
      if (n is InstNode) {
        Formatter.formatNode(sb, FormatOptions(), cc, n);
        sb.write('\n');
      }
    }
    final listing = sb.toString();
    for (final inst in ['abs', 'ctz', 'smin', 'smax', 'umin', 'umax']) {
      expect(listing, contains('$inst '));
    }
    expect(listing, isNot(contains('csel')));

    cc.finalize();
    cc.serializeToAssembler(A64Assembler(code));
    expect(code.codeSize, greaterThan(0));
  });
}
