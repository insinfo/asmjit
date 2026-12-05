// A small parser of the RISC-V assembly syntax of the goldens
// (test/data/rv64_*.txt, LLVM's syntax as rv_formatter.dart prints it):
// turns `addi a0, sp, -8`, `ld t0, 8(sp)`, `fadd.d fa0, fa1, fa2, rtz`,
// `fence rw, w`, `csrrs a0, fflags, zero` or `beq a0, a1, L` into an
// instruction id and the operands of `RV64Assembler.emit()`.
import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;

final _gpByName = {
  for (final (i, n) in rv.kRVGpNames.indexed) n: i,
  for (var i = 0; i < 32; i++) 'x$i': i,
  'fp': 8,
};

final _fpByName = {
  for (final (i, n) in rv.kRVFpNames.indexed) n: i,
  for (var i = 0; i < 32; i++) 'f$i': i,
};

final _csrByName = {
  for (final e in rv.kRVCsrNames.entries) e.value: e.key,
};

int? _int(String s) {
  final neg = s.startsWith('-');
  final t = neg ? s.substring(1) : s;
  if (!t.startsWith('0x')) return int.tryParse(s);
  final v = int.tryParse(t.substring(2), radix: 16);
  return v == null ? null : (neg ? -v : v);
}

/// Parses the operand [s] of kind [spec]; null if it is not one. Names that
/// are not registers are labels of [labels] (created by [newLabel]).
Object? _operand(rv.RVOpSpec spec, String s, Map<String, Label> labels,
    Label Function()? newLabel) {
  switch (spec.kind) {
    case rv.RVOpKind.kGp:
    case rv.RVOpKind.kSp:
      final id = _gpByName[s];
      return id == null ? null : rv.RVGp(id);
    case rv.RVOpKind.kFp:
      final id = _fpByName[s];
      return id == null ? null : rv.RVFp(id);
    case rv.RVOpKind.kMem:
      final m = RegExp(r'^(-?\w*)\((\w+)\)$').firstMatch(s);
      if (m == null) return null;
      final base = _gpByName[m[2]!];
      final off = m[1]!.isEmpty ? 0 : _int(m[1]!);
      if (base == null || off == null) return null;
      return rv.RVMem(rv.RVGp(base), off);
    case rv.RVOpKind.kImm:
      return _int(s);
    case rv.RVOpKind.kRel:
      final v = _int(s);
      if (v != null) return v;
      if (newLabel == null ||
          !RegExp(r'^[A-Za-z_.][\w.]*$').hasMatch(s) ||
          _gpByName.containsKey(s)) {
        return null;
      }
      return labels.putIfAbsent(s, newLabel);
    case rv.RVOpKind.kCsr:
      return _csrByName[s] ?? _int(s);
    case rv.RVOpKind.kFence:
      if (s == '0') return 0;
      var v = 0;
      for (final c in s.split('')) {
        final bit = const {'i': 8, 'o': 4, 'r': 2, 'w': 1}[c];
        if (bit == null) return null;
        v |= bit;
      }
      return v;
    case rv.RVOpKind.kRm:
      for (final m in rv.RVRoundingMode.values) {
        if (m.name == s) return m;
      }
      return null;
  }
  return null;
}

/// A parsed instruction: its id and operands.
typedef RVParsedInst = (int instId, List<Object> ops);

/// Parses the instruction [line]; labels are looked up in (and added to)
/// [labels] with [newLabel]. Throws [FormatException] if it cannot be
/// parsed.
RVParsedInst parseRVInst(String line,
    {Map<String, Label>? labels, Label Function()? newLabel}) {
  line = line.trim();
  final sp = line.indexOf(RegExp(r'\s'));
  final name = sp < 0 ? line : line.substring(0, sp);
  final rest = sp < 0 ? '' : line.substring(sp + 1).trim();
  final id = rv.rvStringToInstId(name);
  if (id == InstAPI.kIdNone) throw FormatException('unknown $name', line);
  final args = rest.isEmpty ? const <String>[] : rest.split(RegExp(r',\s*'));
  final info = rv.kRVInstDb[id];
  for (final form in info.forms) {
    if (args.length < form.minOps || args.length > form.ops.length) continue;
    final ops = <Object>[];
    for (var i = 0; i < args.length; i++) {
      final o = _operand(form.ops[i], args[i], labels ?? {}, newLabel);
      if (o == null) break;
      ops.add(o);
    }
    if (ops.length == args.length) return (id, ops);
  }
  throw FormatException('cannot parse operands', line);
}

/// FNV-1a 64 of [bytes] as 16 hex digits.
String fnv64Hex(List<int> bytes) {
  var h = 0xcbf29ce484222325;
  for (final b in bytes) {
    h ^= b & 0xFF;
    h *= 0x100000001b3;
  }
  return (h >>> 32).toRadixString(16).padLeft(8, '0') +
      (h & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
}

/// Lowercase hex of [bytes].
String hexOf(List<int> bytes) =>
    bytes.map((b) => (b & 0xFF).toRadixString(16).padLeft(2, '0')).join();
