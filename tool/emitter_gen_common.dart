// Shared code of tool/gen_x86_emitter.dart and tool/gen_a64_emitter.dart:
// turns the overload sets of upstream `EmitterExplicitT` /
// `EmitterImplicitT` (vendored in assets/db/<arch>_emitter.txt) into Dart
// methods.
//
// Dart has no overloading, so every upstream overload set (all the
// `ASMJIT_INST_*` declarations and hand-written functions of one name)
// becomes ONE method:
//
//  * named as upstream (`add`, `and_`, `vpaddd`, `b_eq`...); a Dart keyword
//    gets a trailing underscore (`in` -> `in_`), as upstream does for C++
//    keywords (`and_`, `or_`, `not_`, `int_`);
//  * with as many positional parameters as the longest overload; the
//    parameters past the shortest overload are optional, so
//    `imul(a, b)` and `imul(a, b, 8)` are the same method;
//  * a parameter has the operand class of the upstream type when every
//    overload agrees (`X86Gp` for `Gp`), `Operand` when it is a register or
//    memory operand of several classes, and `Object` when an overload takes
//    an immediate (`int` or `Imm`) or a `Label` there (they are not
//    `Operand`s in the port);
//  * in debug builds (assertions enabled) the operands are checked against
//    the upstream overloads, which C++ resolves at compile time; release
//    builds pass them to `emit()`, which validates and encodes them as
//    upstream `_emitI()` -> `_emit()` does (an error throws);
//  * upstream returns `Error`; the port's `emit()` throws, so the methods
//    return `void`, and options (`short_()`, `k()`, `z()`...) return the
//    emitter (`This`), as upstream returns `This&`.
//
// Overloads that emit something else than `emit(id, operands)` (the
// `imul(Gp, Imm)` alias, the condition-code forms `j(cc, label)`, the
// implicit string instructions `movsb()`...) are selected at run time by
// their operand count and classes.

/// One upstream overload: its operand kinds (one character each).
class Overload {
  final String kinds;
  final List<String> types;
  Overload(this.kinds, this.types);
}

/// The emission of a group of overloads: `emit(<id>, <ops>)`.
class Variant {
  /// Dart expression of the instruction id.
  final String idExpr;

  /// Operand expressions; null emits the method's parameters as they are.
  final List<String>? ops;
  final List<Overload> overloads = [];
  Variant(this.idExpr, this.ops);

  String get key => '$idExpr|${ops?.join(',')}';
}

/// All the overloads of one name in one mixin.
class Method {
  final String name;
  final List<Variant> variants = [];
  bool isOverride = false;
  Method(this.name);

  void add(String idExpr, List<String>? ops, Overload o) {
    final v = Variant(idExpr, ops);
    final existing = variants.where((x) => x.key == v.key).firstOrNull;
    (existing ?? (variants..add(v)).last).overloads.add(o);
  }

  Iterable<Overload> get overloads => variants.expand((v) => v.overloads);
}

/// A kind of operand: the upstream types it stands for, the class of the
/// port and the run-time test.
class Kind {
  final String char;

  /// Dart type of a parameter that only takes this kind, or null if the
  /// kind has no single class (e.g. x86 `Vec` is `X86Xmm|X86Ymm|X86Zmm`).
  final String? dartType;

  /// Whether the kind is a register or a memory operand (an `Operand`).
  final bool isOperand;

  /// Run-time test, `$` is the operand.
  final String test;
  const Kind(this.char, this.dartType, this.isOperand, this.test);
}

const dartKeywords = {
  'assert', 'break', 'case', 'catch', 'class', 'const', 'continue', //
  'default', 'do', 'else', 'enum', 'extends', 'false', 'final', 'finally',
  'for', 'if', 'in', 'is', 'new', 'null', 'rethrow', 'return', 'super',
  'switch', 'this', 'throw', 'true', 'try', 'var', 'void', 'while', 'with',
};

String dartName(String name) => dartKeywords.contains(name) ? '${name}_' : name;

/// `not_taken` -> `notTaken`, keeping a trailing underscore (`short_`).
String camelCase(String name) {
  final trailing = name.endsWith('_');
  final parts =
      (trailing ? name.substring(0, name.length - 1) : name).split('_');
  final s = parts.first +
      parts.skip(1).map((p) => p[0].toUpperCase() + p.substring(1)).join();
  return trailing ? '${s}_' : s;
}

/// Renders [m] as a Dart method of a mixin whose emission hook is
/// `emit(int, List<Object>)` and whose overload check is
/// `_checkOverloads(name, sigs, ops)`.
String renderMethod(Method m, Map<String, Kind> kinds, {String? doc}) {
  final all = m.overloads.toList();
  final maxArity =
      all.map((o) => o.kinds.length).reduce((a, b) => a > b ? a : b);
  final minArity =
      all.map((o) => o.kinds.length).reduce((a, b) => a < b ? a : b);

  String paramType(int i) {
    final ks = {
      for (final o in all)
        if (o.kinds.length > i) o.kinds[i]
    };
    if (ks.length == 1 && kinds[ks.first]!.dartType != null) {
      return kinds[ks.first]!.dartType!;
    }
    if (ks.every((k) => kinds[k]!.isOperand)) return 'Operand';
    return 'Object';
  }

  final params = <String>[];
  for (var i = 0; i < maxArity; i++) {
    final t = paramType(i);
    params.add(i < minArity ? '$t o$i' : '$t? o$i');
  }
  final req = params.take(minArity).join(', ');
  final opt = params.skip(minArity).join(', ');
  final sig = [
    if (req.isNotEmpty) req,
    if (opt.isNotEmpty) '[$opt]',
  ].join(', ');

  // A variant is selected by its operand count, so its optional operands
  // are not null.
  String nonNull(String expr) => expr.replaceAllMapped(RegExp(r'\bo(\d+)\b'),
      (m) => int.parse(m[1]!) >= minArity ? '${m[0]}!' : m[0]!);

  String opsOf(List<String>? ops) {
    if (ops != null) return '[${ops.map(nonNull).join(', ')}]';
    return '[${[
      for (var i = 0; i < maxArity; i++)
        i < minArity ? 'o$i' : 'if (o$i != null) o$i'
    ].join(', ')}]';
  }

  // The condition that selects a non-default variant.
  String condOf(Variant v) {
    final terms = <String>[];
    for (final o in v.overloads) {
      final t = <String>[];
      final n = o.kinds.length;
      if (n < maxArity) t.add('o$n == null');
      if (n > minArity && n > 0) t.add('o${n - 1} != null');
      for (var i = 0; i < n; i++) {
        final k = kinds[o.kinds[i]]!;
        // The parameter type already guarantees the kind.
        if (i < minArity && k.dartType != null && paramType(i) == k.dartType) {
          continue;
        }
        t.add(k.test.replaceAll(r'$', 'o$i'));
      }
      terms.add(t.isEmpty ? 'true' : t.join(' && '));
    }
    return terms.length == 1
        ? terms.first
        : terms.map((t) => '($t)').join(' || ');
  }

  final sb = StringBuffer();
  if (doc != null) sb.writeln('  /// $doc');
  if (m.isOverride) sb.writeln('  @override');
  final dn = dartName(m.name);
  final sigs = all.map((o) => "'${o.kinds}'").toSet().join(', ');
  final args = [for (var i = 0; i < maxArity; i++) 'o$i'].join(', ');
  sb.writeln('  void $dn($sig) {');
  sb.writeln("    assert(_checkOverloads('$dn', const [$sigs], [$args]));");
  // The default variant is the one with the most overloads that emits the
  // parameters as they are.
  final variants = [...m.variants];
  variants.sort((a, b) {
    final da = a.ops == null ? 0 : 1, db = b.ops == null ? 0 : 1;
    if (da != db) return db - da;
    return a.overloads.length - b.overloads.length;
  });
  for (var i = 0; i < variants.length; i++) {
    final v = variants[i];
    final call = 'emit(${nonNull(v.idExpr)}, ${opsOf(v.ops)});';
    if (i == variants.length - 1) {
      sb.writeln('    $call');
    } else {
      sb.writeln('    if (${condOf(v)}) {');
      sb.writeln('      $call');
      sb.writeln('      return;');
      sb.writeln('    }');
    }
  }
  sb.writeln('  }');
  return sb.toString();
}
