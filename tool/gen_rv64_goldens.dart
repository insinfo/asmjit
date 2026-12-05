// Generates the RISC-V 64 goldens of the assembler and the formatter from
// LLVM (llvm-mc), the reference for the bytes of the port's RISC-V backend
// (upstream asmjit has no RISC-V backend to compare with):
//
//   test/data/rv64_goldens.txt   every instruction of RV64GC (and every
//                                alias) with random and edge operands: all
//                                registers, immediates at the limits of
//                                their encodings, every rounding mode,
//                                CSRs, fence sets; plus operands LLVM
//                                rejects (out of range, misaligned, wrong
//                                register class)
//   test/data/rv64_li.txt        `li rd, imm` for 64-bit constants
//   test/data/rv64_programs.txt  programs with labels (branches, jumps,
//                                compressed branches, `call`/`tail`/`la`,
//                                `.p2align`) assembled to an object file
//
// Each instruction line of rv64_goldens.txt is written by the port's
// formatter (rv_formatter.dart), in the syntax of LLVM's disassembler, and
// assembled by `llvm-mc -triple=riscv64 -M no-aliases -show-encoding`:
//
//   <input>\t<LLVM text>\t<bytes>\t<bytes with +c>   (accepted)
//   <input>\t!                                       (rejected by LLVM)
//
// where <bytes with +c> is what LLVM emits for the line with the C
// extension enabled (implicit compression, compared with
// EncodingOptions.kOptimizeForSize), `-` for branches and jumps, which
// the port never compresses implicitly.
//
// Usage: dart run tool/gen_rv64_goldens.dart [llvm bin dir]
//        (default /opt/homebrew/opt/llvm/bin: `brew install llvm`)
import 'dart:io';
import 'dart:math';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;

const _attrs = '+m,+a,+f,+d';
const _attrsC = '+m,+a,+f,+d,+c';

late String _llvm;
final _tmp = Directory.systemTemp.createTempSync('rv64_goldens');

void main(List<String> args) {
  _llvm = args.isNotEmpty ? args[0] : '/opt/homebrew/opt/llvm/bin';
  try {
    _instructions();
    _li();
    _programs();
  } finally {
    _tmp.deleteSync(recursive: true);
  }
}

// =============================================================================
// llvm-mc
// =============================================================================

/// Assembles [lines] with [attrs]: the `(text, bytes)` of each line, or
/// null for the lines LLVM rejects. Every accepted line must be one
/// instruction.
List<(String, String)?> _assembleLines(List<String> lines, String attrs) {
  final f = File('${_tmp.path}/in.s')
    ..writeAsStringSync('${lines.join('\n')}\n');
  final r = Process.runSync('$_llvm/llvm-mc', [
    '-triple=riscv64',
    '-mattr=$attrs',
    '-M',
    'no-aliases',
    '-show-encoding',
    f.path
  ]);
  final errors = <int>{
    for (final m
        in RegExp(r'in\.s:(\d+):\d+: error:').allMatches(r.stderr as String))
      int.parse(m[1]!)
  };
  final out = [
    for (final l in (r.stdout as String).split('\n'))
      if (l.contains('# encoding:')) l
  ];
  final result = <(String, String)?>[];
  var j = 0;
  for (var i = 1; i <= lines.length; i++) {
    if (errors.contains(i)) {
      result.add(null);
      continue;
    }
    final l = out[j++];
    final text = l
        .substring(0, l.indexOf('#'))
        .trim()
        .replaceFirst('\t', ' ')
        .replaceAll(RegExp(r'\s+$'), '');
    final bytes = RegExp(r'0x([0-9a-f]{2})')
        .allMatches(l.substring(l.indexOf('[')))
        .map((m) => m[1]!)
        .join();
    result.add((text, bytes));
  }
  if (j != out.length) throw StateError('unmatched llvm-mc output');
  return result;
}

/// Assembles the program [text] into an object file and returns its
/// `.text` bytes (hex), or null if LLVM rejects it.
String? _assembleProgram(String text) {
  final s = File('${_tmp.path}/p.s')
    ..writeAsStringSync('.option exact\n$text\n');
  final o = '${_tmp.path}/p.o', bin = '${_tmp.path}/p.bin';
  final r = Process.runSync('$_llvm/llvm-mc', [
    '-triple=riscv64',
    '-mattr=$_attrsC,-relax',
    '-filetype=obj',
    s.path,
    '-o',
    o
  ]);
  if (r.exitCode != 0) return null;
  final c = Process.runSync(
      '$_llvm/llvm-objcopy', ['-O', 'binary', '--only-section=.text', o, bin]);
  if (c.exitCode != 0) throw StateError('llvm-objcopy: ${c.stderr}');
  final rel = Process.runSync('$_llvm/llvm-readelf', ['-r', o]);
  if ((rel.stdout as String).contains('R_RISCV')) {
    throw StateError('relocations left in:\n$text');
  }
  return File(bin)
      .readAsBytesSync()
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}

// =============================================================================
// Instructions
// =============================================================================

final _r = Random(0x5256);

/// The input line of [id] with [ops]: the port's formatter, except that a
/// CSR is written as a number (LLVM names only the CSRs of the extensions it
/// implements, riscv-opcodes lists more; LLVM prints the name it knows).
String _format(int id, List<Object> ops) {
  final sb = StringBuffer();
  rv.RVFormatter.formatInstruction(sb, 0, null, Arch.riscv64, id, ops);
  var text = sb.toString();
  final info = rv.kRVInstDb[id];
  final form = info.forms[rv.rvSelectForm(info, ops)];
  final i = form.ops.indexWhere((s) => s.kind == rv.RVOpKind.kCsr);
  if (i >= 0 && i < ops.length) {
    final v = ops[i] as int;
    final name = rv.kRVCsrNames[v];
    if (name != null) {
      text = text.replaceFirst(RegExp('(?<=[ ,])$name(?=,|\$)'), '$v');
    }
  }
  return text;
}

List<int> _regIds(rv.RVOpSpec s) {
  var ids = s.hasFlag(rv.RVOpFlags.kRegCompressed)
      ? [for (var i = 8; i < 16; i++) i]
      : [for (var i = 0; i < 32; i++) i];
  if (s.hasFlag(rv.RVOpFlags.kRegNonZero)) ids.remove(0);
  if (s.hasFlag(rv.RVOpFlags.kRegNotSp)) ids.remove(2);
  return ids;
}

/// The range of the immediate of [s] in the units of the assembly syntax:
/// (min, max, step).
(int, int, int) _immRange(rv.RVOpSpec s) {
  final step = 1 << s.immLo;
  final int min, max;
  if (s.hasFlag(rv.RVOpFlags.kSigned)) {
    min = -(1 << s.immHi);
    max = (1 << s.immHi) - 1 - (step - 1);
  } else {
    min = 0;
    max = (1 << (s.immHi + 1)) - step;
  }
  return (min, max, step);
}

/// The assembly value of the immediate [v] of [s] (upper immediates are
/// written as their 20-bit field).
int _asmImm(rv.RVOpSpec s, int v) =>
    s.hasFlag(rv.RVOpFlags.kUpper) ? (v >> 12) & 0xFFFFF : v;

int _randImm(rv.RVOpSpec s) {
  final (min, max, step) = _immRange(s);
  final n = (max - min) ~/ step + 1;
  final i = n > (1 << 31) ? _r.nextInt(1 << 31) : _r.nextInt(n);
  var v = min + i * step;
  if (v == 0 && s.hasFlag(rv.RVOpFlags.kNonZero)) v = step;
  return v;
}

List<int> _edgeImms(rv.RVOpSpec s) {
  final (min, max, step) = _immRange(s);
  final nz = s.hasFlag(rv.RVOpFlags.kNonZero);
  return [
    for (final v in [min, max, 0, step, -step, min + step, max - step])
      if (v >= min && v <= max && !(nz && v == 0)) v
  ];
}

final _csrNumbers = rv.kRVCsrNames.keys.toList();

/// Valid operands for [form], the [k]-th combination.
List<Object> _genOps(rv.RVInstForm form, int k) {
  final ops = <Object>[];
  for (final s in form.ops) {
    switch (s.kind) {
      case rv.RVOpKind.kGp:
        final ids = _regIds(s);
        ops.add(rv.RVGp(ids[_r.nextInt(ids.length)]));
      case rv.RVOpKind.kFp:
        final ids = _regIds(s);
        ops.add(rv.RVFp(ids[_r.nextInt(ids.length)]));
      case rv.RVOpKind.kSp:
        ops.add(rv.sp);
      case rv.RVOpKind.kMem:
        final ids = _regIds(s);
        final base = s.hasFlag(rv.RVOpFlags.kBaseSp)
            ? rv.sp
            : rv.RVGp(ids[_r.nextInt(ids.length)]);
        final edges = s.hasImm ? _edgeImms(s) : const [0];
        final off = !s.hasImm
            ? 0
            : k < edges.length
                ? edges[k]
                : _randImm(s);
        ops.add(rv.RVMem(base, off));
      case rv.RVOpKind.kImm:
      case rv.RVOpKind.kRel:
        final edges = _edgeImms(s);
        ops.add(_asmImm(s, k < edges.length ? edges[k] : _randImm(s)));
      case rv.RVOpKind.kCsr:
        ops.add(_r.nextInt(4) == 0
            ? _r.nextInt(4096)
            : _csrNumbers[_r.nextInt(_csrNumbers.length)]);
      case rv.RVOpKind.kFence:
        ops.add(_r.nextInt(16));
      case rv.RVOpKind.kRm:
        final modes = [null, ...rv.RVRoundingMode.values];
        final m = modes[k % modes.length];
        if (m != null) ops.add(m);
    }
  }
  return ops;
}

/// Operands of [form] LLVM should reject, derived from [valid].
List<List<Object>> _genInvalid(rv.RVInstForm form, List<Object> valid) {
  final out = <List<Object>>[];
  void replace(int i, Object o) => out.add([...valid]..[i] = o);
  for (var i = 0; i < form.ops.length && i < valid.length; i++) {
    final s = form.ops[i];
    switch (s.kind) {
      case rv.RVOpKind.kGp:
      case rv.RVOpKind.kFp:
        Object reg(int id) =>
            s.kind == rv.RVOpKind.kGp ? rv.RVGp(id) : rv.RVFp(id);
        if (s.hasFlag(rv.RVOpFlags.kRegCompressed)) {
          replace(i, reg(7));
          replace(i, reg(16));
        }
        if (s.hasFlag(rv.RVOpFlags.kRegNonZero)) replace(i, reg(0));
        if (s.hasFlag(rv.RVOpFlags.kRegNotSp)) replace(i, reg(2));
      case rv.RVOpKind.kSp:
        replace(i, rv.a0);
      case rv.RVOpKind.kMem:
        final mem = valid[i] as rv.RVMem;
        if (s.hasFlag(rv.RVOpFlags.kBaseSp)) {
          replace(i, rv.RVMem(rv.a0, mem.offset));
        } else if (s.hasFlag(rv.RVOpFlags.kRegCompressed)) {
          replace(i, rv.RVMem(rv.a7, mem.offset));
        }
        if (!s.hasImm) {
          replace(i, rv.RVMem(mem.base, 4));
        } else {
          for (final v in _badImms(s)) {
            replace(i, rv.RVMem(mem.base, v));
          }
        }
      case rv.RVOpKind.kImm:
      case rv.RVOpKind.kRel:
        for (final v in _badImms(s)) {
          replace(i, v);
        }
      case rv.RVOpKind.kCsr:
        replace(i, 4096);
    }
  }
  return out;
}

/// Immediates out of the range of [s], in assembly units.
List<int> _badImms(rv.RVOpSpec s) {
  if (s.hasFlag(rv.RVOpFlags.kUpper)) {
    return s.immHi == 31
        ? [0x100000, -1]
        : [0, 32, 0xFFFDF]; // c.lui: 1..31, 0xFFFE0..0xFFFFF
  }
  final (min, max, step) = _immRange(s);
  return [
    max + step,
    min - step,
    if (step > 1) min + step ~/ 2,
    if (s.hasFlag(rv.RVOpFlags.kNonZero)) 0,
  ];
}

void _instructions() {
  final base = <String>[];
  final comp = <String>[];
  final isRel = <String, bool>{};
  for (var id = 0; id < rv.RVInstId.kCount; id++) {
    final info = rv.kRVInstDb[id];
    if (info.isMacro) continue;
    final lines = info.isCompressed ? comp : base;
    for (final (fi, form) in info.forms.indexed) {
      final n = fi == 0 ? 12 : 3;
      for (var k = 0; k < n; k++) {
        final ops = _genOps(form, k);
        final line = _format(id, ops);
        lines.add(line);
        isRel[line] = form.ops.any((s) => s.kind == rv.RVOpKind.kRel);
        if (fi == 0 && k == 0) {
          for (final bad in _genInvalid(form, ops)) {
            final l = _format(id, bad);
            lines.add(l);
            isRel[l] = isRel[line]!;
          }
        }
      }
    }
  }
  final baseOut = _assembleLines(base, _attrs);
  final baseOutC = _assembleLines(base, _attrsC);
  final compOut = _assembleLines(comp, _attrsC);

  final out = StringBuffer()
    ..writeln('# Generated by tool/gen_rv64_goldens.dart from llvm-mc '
        '(${_llvmVersion()}); do not edit.')
    ..writeln('# <input>\\t<LLVM text>\\t<bytes>\\t<bytes with +c, - for '
        'branches>, or <input>\\t! when LLVM rejects it');
  var valid = 0, invalid = 0;
  void write(String line, (String, String)? r, (String, String)? rc) {
    if (r == null) {
      out.writeln('$line\t!');
      invalid++;
      return;
    }
    valid++;
    out.writeln([line, r.$1, r.$2, isRel[line]! ? '-' : rc!.$2].join('\t'));
  }

  for (var i = 0; i < base.length; i++) {
    write(base[i], baseOut[i], baseOutC[i]);
  }
  for (var i = 0; i < comp.length; i++) {
    write(comp[i], compOut[i], compOut[i]);
  }
  File('test/data/rv64_goldens.txt').writeAsStringSync(out.toString());
  stdout.writeln('test/data/rv64_goldens.txt: $valid accepted, '
      '$invalid rejected');
}

String _llvmVersion() {
  final r = Process.runSync('$_llvm/llvm-mc', ['--version']);
  return RegExp(r'LLVM version ([\d.]+)').firstMatch(r.stdout as String)?[0] ??
      'LLVM';
}

// =============================================================================
// li
// =============================================================================

void _li() {
  int r64() => (_r.nextInt(1 << 32) << 32) | _r.nextInt(1 << 32);
  final values = <int>[
    0, 1, -1, 31, 32, -32, -33, 2047, 2048, -2048, -2049, 4096, 0x7FF, //
    0x800, 0xFFF, 0x1000, 0x17FF, 0x1800, 0x7FFFF7FF, 0x7FFFF800, //
    0x7FFFFFFF, -0x80000000, 0x80000000, 0xFFFFFFFF, 0x100000000, //
    0x7FFFFFFFFFFFFFFF, -0x8000000000000000, 0x123456789ABCDEF0, //
    0x0000FFFF00000000, 0xFFF0000000000FFF, 0x3FF00000000000, //
    0x5555555555555555, -0x5555555555555556,
  ];
  for (var i = 0; i < 64; i++) {
    values.add(1 << i);
    values.add(~(1 << i));
    values.add((1 << i) - 1);
  }
  for (var i = 0; i < 500; i++) {
    values.add(switch (i % 6) {
      0 => r64(),
      1 => _r.nextInt(1 << 32).toSigned(32),
      2 => r64() >> _r.nextInt(64),
      3 => r64() << _r.nextInt(64),
      4 => (r64() & 0xFFF) << _r.nextInt(52),
      _ => ~(r64() << _r.nextInt(64)),
    });
  }

  final lines = <String>[];
  for (final (i, v) in values.indexed) {
    lines.add('li ${rv.kRVGpNames[1 + i % 31]}, $v');
  }
  final out = StringBuffer()
    ..writeln('# Generated by tool/gen_rv64_goldens.dart from llvm-mc '
        '(${_llvmVersion()}); do not edit.')
    ..writeln('# <rd>\\t<imm>\\t<bytes>\\t<bytes with +c>');
  final plain = _assembleSequences(lines, _attrs);
  final comp = _assembleSequences(lines, _attrsC);
  for (final (i, v) in values.indexed) {
    out.writeln([rv.kRVGpNames[1 + i % 31], v, plain[i], comp[i]].join('\t'));
  }
  File('test/data/rv64_li.txt').writeAsStringSync(out.toString());
  stdout.writeln('test/data/rv64_li.txt: ${values.length} constants');
}

/// The bytes of each of [lines] that may expand to several instructions
/// (separated by `ebreak`).
List<String> _assembleSequences(List<String> lines, String attrs) {
  final f = File('${_tmp.path}/li.s')
    ..writeAsStringSync(lines.map((l) => '$l\nunimp\n').join());
  final r = Process.runSync('$_llvm/llvm-mc',
      ['-triple=riscv64', '-mattr=$attrs', '-show-encoding', f.path]);
  if (r.exitCode != 0) throw StateError('llvm-mc: ${r.stderr}');
  final result = <String>[];
  var cur = StringBuffer();
  for (final l in (r.stdout as String).split('\n')) {
    if (!l.contains('# encoding:')) continue;
    if (l.trim().startsWith('unimp') || l.trim().startsWith('c.unimp')) {
      result.add(cur.toString());
      cur = StringBuffer();
      continue;
    }
    cur.write(RegExp(r'0x([0-9a-f]{2})')
        .allMatches(l.substring(l.indexOf('[')))
        .map((m) => m[1]!)
        .join());
  }
  if (result.length != lines.length) throw StateError('li mismatch');
  return result;
}

// =============================================================================
// Programs
// =============================================================================

/// Programs with labels: `name:` binds a label, `.zero N` and `.p2align N`
/// are data and alignment; everything else is an instruction.
final _programList = <String, String>{
  'branches forward and backward': '''
start:
beq a0, a1, fwd
bne a2, a3, start
blt a4, a5, fwd
bge s0, s1, start
bltu t0, t1, fwd
bgeu t2, t3, start
beqz a0, fwd
bnez a1, start
bgt a0, a1, fwd
ble a2, a3, start
bgtu a4, a5, fwd
bleu s0, s1, start
bgez a0, fwd
bltz a1, start
bgtz a2, fwd
blez a3, start
jal ra, start
jal zero, fwd
j start
jal fwd
fwd:
ret''',
  'B-type range': '''
beq a0, a1, far
.zero 4090
far:
bne a0, a1, back
back:
.zero 4092
blt a0, a1, back''',
  'B-type out of range': '''
beq a0, a1, far
.zero 4092
far:
ret''',
  'J-type range': '''
jal ra, far
.zero 1048570
far:
jal zero, back
back:
.zero 1048572
jal ra, back''',
  'J-type out of range': '''
j far
.zero 1048572
far:
ret''',
  'compressed branches': '''
start:
c.beqz a0, fwd
c.bnez s1, start
c.j fwd
c.beqz a5, start
c.j start
c.nop
fwd:
c.jr ra''',
  'compressed branch range': '''
c.beqz a0, far
.zero 250
far:
c.bnez a0, back
back:
.zero 252
c.beqz s0, back
c.j far2
.zero 2042
far2:
c.j back2
back2:
.zero 2044
c.j back2''',
  'compressed branch out of range': '''
c.beqz a0, far
.zero 254
far:
ret''',
  'call tail la': '''
start:
call fwd
tail start
la a0, fwd
la t3, start
call start
fwd:
tail fwd
ret''',
  'call far': '''
call far
la a1, far
.zero 1600000
far:
la a2, back
call back
back:
.zero 2000000
tail back
la s1, back''',
  'align': '''
c.addi a0, 1
.p2align 2
addi a0, a0, 1
.p2align 4
c.li a1, 3
.p2align 3
beq a0, a1, end
.p2align 5
end:
ret''',
};

void _programs() {
  final out = StringBuffer()
    ..writeln('# Generated by tool/gen_rv64_goldens.dart from llvm-mc '
        '(${_llvmVersion()}, -filetype=obj, `.option exact`); do not edit.')
    ..writeln('# @program <name>, its lines, then @expect <.text bytes>, '
        'fnv64:<hash>:<size> for large ones, or ! when LLVM rejects it.');
  for (final MapEntry(key: name, value: text) in _programList.entries) {
    final bytes = _assembleProgram(text);
    out
      ..writeln('@program $name')
      ..writeln(text);
    if (bytes == null) {
      out.writeln('@expect !');
    } else if (bytes.length > 1024) {
      out.writeln('@expect fnv64:${_fnv64Hex(bytes)}:${bytes.length ~/ 2}');
    } else {
      out.writeln('@expect $bytes');
    }
  }
  File('test/data/rv64_programs.txt').writeAsStringSync(out.toString());
  stdout.writeln('test/data/rv64_programs.txt: ${_programList.length} '
      'programs');
}

/// FNV-1a 64 of the bytes of [hex] (as test/support/rv_asm.dart).
String _fnv64Hex(String hex) {
  var h = 0xcbf29ce484222325;
  for (var i = 0; i < hex.length; i += 2) {
    h ^= int.parse(hex.substring(i, i + 2), radix: 16);
    h *= 0x100000001b3;
  }
  return (h >>> 32).toRadixString(16).padLeft(8, '0') +
      (h & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
}
