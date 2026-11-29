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
//   - assembler: the assembler without validation (error or emitted bytes);
//   - query_features / query_rw_info: InstAPI::query_features() and
//     query_rw_info() of the instructions upstream's builder accepted.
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

/// `%llX`.
String _hexU(int v) => v >= 0
    ? v.toRadixString(16).toUpperCase()
    : (v >>> 32).toRadixString(16).toUpperCase() +
        (v & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0');

/// The features and read/write information of the instruction, in the
/// format of the upstream recorder.
List<String> _instInfo(Arch arch, int id, List<Object> ops,
    {int options = 0, BaseReg? extraReg}) {
  final features = CpuFeatures();
  final fErr = InstAPI.queryFeatures(arch, id, ops, features,
      options: options, extraReg: extraReg);
  final f = fErr != AsmJitError.ok
      ? 'E:${_errName(fErr)}'
      : features.isEmpty
          ? '-'
          : features.ids.map((i) => _featureName(arch, i)).join('|');

  final rw = InstRWInfo();
  final rwErr = InstAPI.queryRWInfo(arch, id, ops, rw,
      options: options, extraReg: extraReg);
  if (rwErr != AsmJitError.ok) return [f, 'E:${_errName(rwErr)}'];
  final sb = StringBuffer('${_hexU(rw.instFlags)}.${_hexU(rw.readFlags)}.'
      '${_hexU(rw.writeFlags)}.${rw.rmFeature.isEmpty ? '-' : rw.rmFeature}');
  for (var i = 0; i < rw.opCount; i++) {
    final op = rw.operand(i);
    sb.write(' ${_hexU(op.opFlags)},${_hexU(op.readByteMask)},'
        '${_hexU(op.writeByteMask)},${_hexU(op.extendByteMask)},'
        '${op.physId},${op.rmSize},${op.consecutiveLeadCount}');
  }
  return [f, '$sb'];
}

/// The port's answers (validate, assembler --validate, assembler, features,
/// rw info) for an x86 case; the features and rw info only when [recorded]
/// (upstream's builder accepted the instruction).
List<String> _x86(String arch, String expr, bool recorded) {
  final env = arch == 'x86' ? Environment.x86() : Environment.x64SysV();
  final code = CodeHolder(env: env, baseAddress: 0);
  final inst = parseX86Golden(expr, label: code.newLabel());
  final validate = _errName(x86Validate(arch == 'x64', inst.id, inst.ops,
      options: inst.options, extraReg: inst.extraReg));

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

  return [
    validate,
    assemble(true),
    assemble(false),
    ...recorded
        ? _instInfo(arch == 'x64' ? Arch.x64 : Arch.x86, inst.id, inst.ops,
            options: inst.options, extraReg: inst.extraReg)
        : ['-', '-'],
  ];
}

/// The port's answers for an AArch64 case.
List<String> _a64(String expr, bool recorded) {
  final code = CodeHolder(env: Environment.aarch64(), baseAddress: 0);
  final (id, ops) = parseA64Golden(expr, code);
  final validate = _errName(InstAPI.validate(Arch.aarch64, id, ops));

  String assemble(bool validate) {
    final code = CodeHolder(env: Environment.aarch64(), baseAddress: 0);
    final a = A64Assembler(code);
    if (validate) a.diagnosticOptions = DiagnosticOptions.kValidateAssembler;
    return _asmResult(() {
      final (id, ops) = parseA64Golden(expr, code);
      a.emit(id, ops);
    }, code);
  }

  return [
    validate,
    assemble(true),
    assemble(false),
    ...recorded ? _instInfo(Arch.aarch64, id, ops) : ['-', '-'],
  ];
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

  // The port's answers, computed once per case.
  final answers = <List<String>, List<String>>{};
  List<String> answer(List<String> c) => answers.putIfAbsent(c, () {
        final expr = c[6];
        final recorded = c[4] != '-' || c[5] != '-';
        try {
          return c[0] == 'a64'
              ? _a64(expr, recorded)
              : _x86(c[0], expr, recorded);
        } catch (e) {
          return List.filled(5, 'Exception:$e');
        }
      });

  const columns = [
    'validate',
    'assembler --validate',
    'assembler',
    'query_features',
    'query_rw_info',
  ];
  for (final arch in ['x86', 'x64', 'a64']) {
    for (var col = 0; col < columns.length; col++) {
      test('$arch ${columns[col]}', () {
        final list = cases.where((c) => c[0] == arch).toList();
        final errors = <String>[];
        for (final c in list) {
          final expr = c[6];
          if (_deviations.contains('$arch\t$expr\t$col')) continue;
          final got = answer(c)[col];
          if (got != c[1 + col]) {
            errors.add('$expr: expected ${c[1 + col]}, got $got');
          }
        }
        expect(errors, isEmpty,
            reason: '${errors.length} of ${list.length}:\n'
                '${errors.take(60).join('\n')}');
      });
    }
  }
}

/// `Formatter::format_feature()` of [id].
String _featureName(Arch arch, int id) {
  final sb = StringBuffer();
  Formatter.formatFeature(sb, arch, id);
  return sb.toString();
}
