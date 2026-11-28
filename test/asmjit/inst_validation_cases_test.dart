// Upstream's errors for valid, invalid and edge-case instructions, recorded
// by tool/gen_inst_validation_cases.dart into
// test/data/inst_validation_cases.txt (hand-written cases plus random operand
// combinations of every upstream x86 instruction and of AArch64
// instructions). For each case the port must give the same answer as
// upstream:
//
//   - validate: InstAPI::validate() (`x86Validate()` / `a64Validate()`);
//   - assembler --validate: the assembler with
//     DiagnosticOptions::kValidateAssembler (error or emitted bytes);
//   - assembler: the assembler without validation (error or emitted bytes).
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/a64_goldens.dart';
import '../support/x86_goldens.dart';

String _hex(List<int> b) =>
    b.map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

/// Upstream `DebugUtils::error_as_string()` of [err].
String _errName(AsmJitError err) => err == AsmJitError.ok
    ? 'Ok'
    : '${err.name[0].toUpperCase()}${err.name.substring(1)}';

/// The answer of an assembler: `Ok:<bytes>` or the upstream error name.
String _asmResult(void Function() emit, CodeHolder code) {
  try {
    emit();
    return 'Ok:${_hex(code.text.buffer.bytes)}';
  } on AsmJitException catch (e) {
    return _errName(e.code);
  } on X86EmitError catch (e) {
    return e.error;
  } on A64EmitError catch (e) {
    return e.error;
  } catch (e) {
    return 'Exception:${e.runtimeType}';
  }
}

/// The port's answers (validate, assembler --validate, assembler) for an
/// x86 case.
List<String> _x86(String arch, String expr) {
  final env = arch == 'x86' ? Environment.x86() : Environment.x64SysV();
  String validate() {
    final code = CodeHolder(env: env, baseAddress: 0);
    final label = code.newLabel();
    final inst = parseX86Golden(expr, label: label);
    return _errName(x86Validate(arch == 'x64', inst.id, inst.ops,
        options: inst.options, extraReg: inst.extraReg));
  }

  String assemble(bool validate) {
    final code = CodeHolder(env: env, baseAddress: 0);
    final label = code.newLabel();
    code.bind(label);
    final a = X86Assembler(code);
    if (validate) a.diagnosticOptions = DiagnosticOptions.kValidateAssembler;
    return _asmResult(() {
      final inst = parseX86Golden(expr, label: label);
      a.instOptions = inst.options;
      a.extraReg = inst.extraReg;
      a.emit(inst.id, inst.ops);
    }, code);
  }

  return [validate(), assemble(true), assemble(false)];
}

/// The port's answers for an AArch64 case.
List<String> _a64(String expr) {
  String validate() {
    final code = CodeHolder(env: Environment.aarch64(), baseAddress: 0);
    final (id, ops) = parseA64Golden(expr, code);
    return _errName(InstAPI.validate(Arch.aarch64, id, ops));
  }

  String assemble(bool validate) {
    final code = CodeHolder(env: Environment.aarch64(), baseAddress: 0);
    final a = A64Assembler(code);
    if (validate) a.diagnosticOptions = DiagnosticOptions.kValidateAssembler;
    return _asmResult(() {
      final (id, ops) = parseA64Golden(expr, code);
      a.emit(id, ops);
    }, code);
  }

  return [validate(), assemble(true), assemble(false)];
}

/// Cases where the port deliberately answers differently, by case and
/// column ('<arch>\t<expression>\t<column>').
const _deviations = {
  // The port's generic `A64Assembler.emit()` also provides the explicit
  // API's `ret()` alias (`ret(x30)`), which the register allocator relies
  // on; upstream's generic `emit(Inst::kIdRet)` has no operand.
  'a64\temit(Inst::kIdRet)\t1',
  'a64\temit(Inst::kIdRet)\t2',
};

void main() {
  final cases = [
    for (final line
        in File('test/data/inst_validation_cases.txt').readAsLinesSync())
      if (!line.startsWith('#') && line.isNotEmpty) line.split('\t')
  ];

  const columns = ['validate', 'assembler --validate', 'assembler'];
  for (final arch in ['x86', 'x64', 'a64']) {
    for (var col = 0; col < 3; col++) {
      test('$arch ${columns[col]}', () {
        final list = cases.where((c) => c[0] == arch).toList();
        final errors = <String>[];
        for (final c in list) {
          final expr = c[4];
          List<String> got;
          try {
            got = arch == 'a64' ? _a64(expr) : _x86(arch, expr);
          } catch (e) {
            got = List.filled(3, 'Exception:$e');
          }
          if (_deviations.contains('$arch\t$expr\t$col')) continue;
          if (got[col] != c[1 + col]) {
            errors.add('$expr: expected ${c[1 + col]}, got ${got[col]}');
          }
        }
        expect(errors, isEmpty,
            reason: '${errors.length} of ${list.length}:\n'
                '${errors.take(60).join('\n')}');
      });
    }
  }
}
