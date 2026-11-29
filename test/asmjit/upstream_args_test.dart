// Shuffling of function arguments (FuncArgsContext +
// EmitHelper::emit_args_assignment()) compared with upstream asmjit:
// test/data/upstream_args.txt is the output of
// tool/upstream_func/args_dump.cpp, which runs emit_prolog() and
// emit_args_assignment() for random and edge-case signatures, calling
// conventions, frames and assignments of the arguments to registers and to
// the stack in x86, x64 and AArch64 environments and logs the emitted
// moves, swaps, loads and stores. This test parses the description of every
// case, does the same with the port and compares the log (and the error of
// the step that fails, if any) line by line.
//
// `ARGS_REPORT=<file>` writes the port's text of every case to a file.
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/asmjit/core/reg_utils.dart' show Reg;
import 'package:test/test.dart';

const _dataFile = 'test/data/upstream_args.txt';

final _envs = <String, Environment>{
  'x86-linux': const Environment(
      arch: Arch.x86,
      platform: TargetPlatform.linux,
      platformABI: PlatformABI.gnu),
  'x86-win': const Environment(
      arch: Arch.x86,
      platform: TargetPlatform.windows,
      platformABI: PlatformABI.msvc),
  'x64-sysv': const Environment(
      arch: Arch.x64,
      platform: TargetPlatform.linux,
      platformABI: PlatformABI.gnu),
  'x64-win': const Environment(
      arch: Arch.x64,
      platform: TargetPlatform.windows,
      platformABI: PlatformABI.msvc),
  'a64-linux': const Environment(
      arch: Arch.aarch64,
      platform: TargetPlatform.linux,
      platformABI: PlatformABI.gnu),
  'a64-apple': const Environment(
      arch: Arch.aarch64,
      platform: TargetPlatform.osx,
      platformABI: PlatformABI.darwin),
};

final _typeIds = {for (final t in TypeId.values) t.value: t};
final _callConvs = {for (final c in CallConvId.values) c.value: c};

/// A case of args_dump.cpp: the three description lines and the expected
/// text (the log and the `err` line).
class _Case {
  final String env;
  final String header;
  final String frame;
  final String assign;
  final String expected;
  _Case(this.env, this.header, this.frame, this.assign, this.expected);
}

List<_Case> _parse(String data) {
  final cases = <_Case>[];
  final lines = data.split('\n');
  var i = 0;
  while (i < lines.length) {
    final header = lines[i++];
    if (!header.startsWith('=== ')) continue;
    final start = i;
    while (i < lines.length && !lines[i].startsWith('=== ')) {
      i++;
    }
    final body = lines.sublist(start, i);
    if (i == lines.length && body.isNotEmpty && body.last.isEmpty) {
      body.removeLast();
    }
    final env = header.split(' ')[2];
    if (body.first.startsWith('err ')) {
      cases.add(_Case(env, header, '', '', '${body.join('\n')}\n'));
    } else {
      cases.add(_Case(env, header, body[0], body[1],
          body.length > 2 ? '${body.sublist(2).join('\n')}\n' : ''));
    }
  }
  return cases;
}

/// `key=value` fields of a description line.
Map<String, String> _fields(String line) => {
      for (final f in line.split(' ').skip(1))
        if (f.contains('='))
          f.substring(0, f.indexOf('=')): f.substring(f.indexOf('=') + 1)
    };

class _FirstError implements ErrorHandler {
  AsmJitError? error;

  @override
  void handleError(AsmJitError err, String message, BaseEmitter? origin) {
    error ??= err;
  }
}

/// The port's text of [c] (what args_dump.cpp prints after the description).
String _run(_Case c) {
  final env = _envs[c.env]!;
  final h = _fields(c.header.substring(4));
  final sig = FuncSignature(
      callConvId: _callConvs[int.parse(h['cc']!)]!,
      vaIndex: int.parse(h['va']!),
      retType: _typeIds[int.parse(h['ret']!)]!);
  if (h['args']!.isNotEmpty) {
    for (final a in h['args']!.split(',')) {
      sig.addArg(_typeIds[int.parse(a)]!);
    }
  }

  final fd = FuncDetail();
  var err = fd.init(sig, env);
  if (err != AsmJitError.ok) return 'err detail ${err.index}\n';

  final frame = FuncFrame();
  err = frame.init(fd);
  if (err != AsmJitError.ok) return 'err frame ${err.index}\n';

  final f = _fields(c.frame);
  final dirty = f['dirty']!.split(',');
  if (f['fp'] == '1') frame.setPreservedFP();
  if (f['avx'] == '1') frame.setAvxEnabled();
  final localSize = int.parse(f['lsize']!);
  final localAlign = int.parse(f['lalign']!);
  final callSize = int.parse(f['csize']!);
  if (localSize != 0) frame.setLocalStackSize(localSize);
  if (localAlign != 0) frame.setLocalStackAlignment(localAlign);
  if (callSize != 0) frame.setCallStackSize(callSize);
  frame
    ..addDirtyRegs(RegGroup.gp, int.parse(dirty[0], radix: 16))
    ..addDirtyRegs(RegGroup.vec, int.parse(dirty[1], radix: 16));

  final args = FuncArgsAssignment(fd);
  final sa = int.parse(f['sa']!);
  if (sa != Reg.kIdBad) args.setSaRegId(sa);
  for (final a in c.assign.split(' ').skip(1)) {
    final eq = a.indexOf('=');
    final index = a.substring(0, eq).split('.').map(int.parse).toList();
    final colon = a.indexOf(':t');
    final typeId = _typeIds[int.parse(a.substring(colon + 2))]!;
    final dst = a.substring(eq + 1, colon);
    if (dst.startsWith('s')) {
      args.assignStackInPack(
          index[0], index[1], int.parse(dst.substring(1)), typeId);
    } else {
      final reg = dst.substring(1).split('.').map(int.parse).toList();
      args.assignRegInPack(index[0], index[1],
          Reg(regType: RegType.fromValue(reg[0]), id: reg[1]), typeId);
    }
  }

  err = args.updateFuncFrame(frame);
  if (err != AsmJitError.ok) return 'err update ${err.index}\n';
  err = frame.finalize();
  if (err != AsmJitError.ok) return 'err finalize ${err.index}\n';

  final logger = _LimitLogger();
  final code = CodeHolder(env: env)..setLogger(logger);
  final errors = _FirstError();
  final isA64 = env.arch == Arch.aarch64;
  final BaseEmitter a = isA64 ? A64Assembler(code) : X86Assembler(code);
  a.setErrorHandler(errors);

  String bytes() {
    final b = code.getSection(0)!.buffer.bytes;
    return 'code ${[
      for (final x in b) x.toRadixString(16).padLeft(2, '0')
    ].join().toUpperCase()}\n';
  }

  AsmJitError step(AsmJitError Function() fn) {
    try {
      return fn();
    } on _Loop {
      rethrow;
    } catch (_) {
      // The port throws where upstream returns the error it reported.
      if (errors.error == null) rethrow;
      return errors.error!;
    }
  }

  try {
    var stepName = 'prolog';
    err = step(() => isA64
        ? (a as A64Assembler).emitProlog(frame)
        : (a as X86Assembler).emitProlog(frame));
    if (err == AsmJitError.ok) {
      stepName = 'args';
      err = step(() => isA64
          ? (a as A64Assembler).emitArgsAssignment(frame, args)
          : (a as X86Assembler).emitArgsAssignment(frame, args));
    }
    return '${logger.data()}'
        '${err != AsmJitError.ok ? 'err $stepName ${err.index}\n' : ''}'
        '${bytes()}';
  } on _Loop {
    return '${logger.data()}err loop\n';
  }
}

/// `kMaxLogLines` of args_dump.cpp.
const _maxLogLines = 200;

class _Loop implements Exception {}

/// `LimitLogger` of args_dump.cpp: a [StringLogger] that ends the case
/// after [_maxLogLines] lines.
class _LimitLogger extends StringLogger {
  int _lines = 0;

  @override
  void logRaw(String data) {
    _lines += '\n'.allMatches(data).length;
    super.logRaw(data);
    if (_lines >= _maxLogLines) throw _Loop();
  }
}

/// Upstream's `RegUtils::signature_of_vec_by_size()` gives the register
/// types kVec32 and kVec64 for 4 and 8 bytes, which x86 has no registers of
/// (`<Reg-9>`/`<Reg-10>` in the log, encoded as XMM: the code bytes are
/// compared too); the port uses XMM (see x86_emit_helper.dart).
final _vecBySize = RegExp(r'<Reg-(?:9|10)>\?(\d+)');

String _expected(String text) =>
    text.replaceAllMapped(_vecBySize, (m) => 'xmm${m[1]}');

void main() {
  final cases = _parse(File(_dataFile).readAsStringSync());
  final report = Platform.environment['ARGS_REPORT'];
  final reportSb = StringBuffer();

  for (final env in _envs.keys) {
    test(env, () {
      var count = 0;
      final failures = <String>[];
      for (final c in cases.where((c) => c.env == env)) {
        count++;
        String port;
        try {
          port = _run(c);
        } catch (e) {
          port = 'EXCEPTION $e\n';
        }
        if (report != null) {
          reportSb
            ..writeln(c.header)
            ..write(port);
        }
        if (port != _expected(c.expected)) {
          failures.add('${c.header}\n${c.frame}\n${c.assign}\n'
              '--- upstream\n${c.expected}--- port\n$port');
        }
      }
      expect(count, greaterThan(0));
      expect(failures, isEmpty,
          reason: '${failures.length} of $count cases differ; the first:\n'
              '${failures.take(5).join('\n')}');
    });
  }

  // Deviation (see `_vecTypeBySize()` in x86_emit_helper.dart): upstream
  // swaps two `double` arguments with registers of a 16-byte size computed
  // as `ctz(0)`; its arm64 build logs
  //   movaps <Reg-10>?2, <Reg-10>?0
  //   movaps <Reg-10>?0, <Reg-10>?1
  // and fails with kInvalidInstruction, its x86-64 build adds
  // `movaps <Reg-7>?1, <Reg-7>?2`. args_dump.cpp avoids these cases.
  test('x64-sysv swap of two double arguments (deviation)', () {
    final env = _envs['x64-sysv']!;
    final fd = FuncDetail()
      ..init(
          FuncSignature.build([TypeId.float64, TypeId.float64], TypeId.void_),
          env);
    final frame = FuncFrame()..init(fd);
    final args = FuncArgsAssignment(fd)
      ..assignReg(0, Reg(regType: RegType.vec128, id: 1))
      ..assignReg(1, Reg(regType: RegType.vec128, id: 0));
    expect(args.updateFuncFrame(frame), AsmJitError.ok);
    expect(frame.finalize(), AsmJitError.ok);
    final logger = StringLogger();
    final code = CodeHolder(env: env)..setLogger(logger);
    expect(X86Assembler(code).emitArgsAssignment(frame, args), AsmJitError.ok);
    expect(logger.data(),
        'movaps xmm2, xmm0\nmovaps xmm0, xmm1\nmovaps xmm1, xmm2\n');
  });

  if (report != null) {
    tearDownAll(() => File(report).writeAsStringSync('$reportSb'));
  }
}
