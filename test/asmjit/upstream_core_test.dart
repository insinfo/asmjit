// Core APIs compared with what upstream asmjit returns for the same calls:
// test/data/upstream_core.txt is the output of tool/upstream_core/core_dump.cpp
// (see tool/upstream_core/build.sh). Each `=== <name>` case is rebuilt with
// the port and printed in the same format:
//
//   - `DebugUtils::error_as_string()` of every `Error` value (the port's
//     [AsmJitError] has upstream's values, in upstream's order);
//   - `Imm` of integers, doubles and floats (type, value, `is_*()`,
//     `value_as<T>()`, sign/zero extension, `Formatter::format_operand()`);
//   - an `a64::Builder` with double immediates;
//   - `ConstPool` layouts of sequences of `add()` and `embed_const_pool()`
//     through the builders;
//   - `InstAPI::string_to_inst_id()` for AArch64 (with the upstream bug
//     documented in [a64StringToInstId]);
//   - `CodeHolder` sections, `flatten()`, `relocate_to_base()`,
//     `copy_section_data()` and `copy_flattened_data()`.
//
// Everything is only encoded, so it runs on any host.
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/asmjit/arm/a64_emit.dart' show A64Emitter;
import 'package:asmjit/src/asmjit/arm/a64_encoding_data.g.dart'
    show kA64UpInstNames;
import 'package:test/test.dart';

/// The cases of test/data/upstream_core.txt, by name.
final Map<String, List<String>> _cases = () {
  final cases = <String, List<String>>{};
  List<String>? current;
  for (final line in File('test/data/upstream_core.txt').readAsLinesSync()) {
    if (line.startsWith('=== ')) {
      current = cases[line.substring(4)] = [];
    } else {
      current!.add(line);
    }
  }
  return cases;
}();

String _hex(List<int> bytes, [int? n]) => [
      for (final b in bytes.take(n ?? bytes.length))
        b.toRadixString(16).padLeft(2, '0')
    ].join().toUpperCase();

/// `%016llX` of a 64-bit value.
String _hex64(int v) =>
    '${((v >> 32) & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}'
            '${(v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}'
        .toUpperCase();

List<int> _unhex(String s) => [
      for (var i = 0; i < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16)
    ];

/// The upstream name of the error of [f] (`Ok` if it succeeds).
String _err(void Function() f) {
  try {
    f();
    return 'Ok';
  } on AsmJitException catch (e) {
    return errorAsString(e.code);
  }
}

int _f32Bits(double v) =>
    (ByteData(4)..setFloat32(0, v, Endian.little)).getUint32(0, Endian.little);

double _f32FromBits(int v) =>
    (ByteData(4)..setUint32(0, v, Endian.little)).getFloat32(0, Endian.little);

double _f64FromBits(int v) =>
    (ByteData(8)..setInt64(0, v, Endian.little)).getFloat64(0, Endian.little);

int _f64Bits(double v) =>
    (ByteData(8)..setFloat64(0, v, Endian.little)).getInt64(0, Endian.little);

String _formatImm(Imm imm, Arch arch, int flags) {
  final sb = StringBuffer();
  Formatter.formatOperand(sb, flags, null, arch, imm);
  return ' [$sb]';
}

String _dumpImm(String desc, Imm imm) {
  final sb = StringBuffer();
  int b(bool v) => v ? 1 : 0;
  sb.write('$desc type=${imm.type.index} value=${_hex64(imm.value)}');
  sb.write(' is=${b(imm.isInt)}${b(imm.isDouble)}${b(imm.isInt8)}'
      '${b(imm.isUint8)}${b(imm.isInt16)}${b(imm.isUint16)}'
      '${b(imm.isInt32)}${b(imm.isUint32)}');
  sb.write(' as=${imm.valueAsInt8},${imm.valueAsUint8},${imm.valueAsInt16},'
      '${imm.valueAsUint16},${imm.valueAsInt32},${imm.valueAsUint32},'
      '${imm.valueAsInt64}');
  sb.write(' f64=${_hex64(_f64Bits(imm.valueAsDouble))} '
      'f32=${_f32Bits(imm.valueAsFloat).toRadixString(16).padLeft(8, '0').toUpperCase()}');
  sb.write(' lohi=${imm.intLo32},${imm.intHi32},${imm.uintLo32},'
      '${imm.uintHi32}');
  sb.write(' ext=${_hex64(imm.signExtendInt8().value)},'
      '${_hex64(imm.signExtendInt16().value)},'
      '${_hex64(imm.signExtendInt32().value)},'
      '${_hex64(imm.zeroExtendUint8().value)},'
      '${_hex64(imm.zeroExtendUint16().value)},'
      '${_hex64(imm.zeroExtendUint32().value)}:'
      '${imm.zeroExtendUint32().type.index}');
  sb.write(_formatImm(imm, Arch.x64, FormatFlags.kNone));
  sb.write(_formatImm(imm, Arch.x64, FormatFlags.kHexImms));
  sb.write(_formatImm(imm, Arch.aarch64, FormatFlags.kNone));
  sb.write(_formatImm(imm, Arch.aarch64, FormatFlags.kHexImms));
  return sb.toString();
}

/// A 64-bit value of 16 hex digits.
int _parseHex64(String s) =>
    (int.parse(s.substring(0, 8), radix: 16) << 32) |
    int.parse(s.substring(8), radix: 16);

Imm _immOf(String desc) {
  final v = desc.substring(2);
  return switch (desc[0]) {
    'i' => Imm(int.parse(v)),
    'd' => Imm.fromDouble(_f64FromBits(_parseHex64(v))),
    'f' => Imm.fromDouble(_f32FromBits(int.parse(v, radix: 16))),
    _ => throw StateError(desc),
  };
}

/// Replays the `add` lines of a ConstPool case and prints them as upstream.
List<String> _replayPool(List<String> lines) {
  final pool = ConstPool();
  final out = <String>[];
  for (final line in lines) {
    if (!line.startsWith('add ')) continue;
    final hex = line.split(' ')[1];
    final data = _unhex(hex);
    try {
      final off = pool.add(data);
      out.add('add $hex off=$off size=${pool.size} align=${pool.alignment} '
          'min=${pool.minItemSize}');
    } on AsmJitException catch (e) {
      out.add('add $hex err=${errorAsString(e.code)}');
    }
  }
  final buf = Uint8List(pool.size + 1)..fillRange(0, pool.size + 1, 0xCC);
  pool.fill(buf);
  out.add('fill ${_hex(buf, pool.size)}');
  return out;
}

String _dumpNodes(BaseBuilder b) {
  final sb = StringBuffer();
  Formatter.formatNodeList(sb, FormatOptions(), b);
  return sb.toString();
}

List<String> _builderConstPool(Arch arch) {
  final code = CodeHolder(env: Environment(arch: arch));
  final logger = StringLogger();
  code.setLogger(logger);
  final BaseBuilder b = arch == Arch.x64 ? X86Builder(code) : A64Builder(code);

  final pool = b.newConstPoolNode();
  pool.add(_unhex('0000803F'));
  pool.add(_unhex('0000000000000040'));
  pool.add(List.generate(16, (i) => i));
  pool.add(_unhex('3412'));

  if (b is X86Builder) {
    b.nop();
  } else {
    (b as A64Builder).nop();
  }
  b.addNode(pool);

  final out = StringBuffer(_dumpNodes(b));
  out.writeln('--- log');
  if (b is X86Builder) {
    b.finalize();
  } else {
    (b as A64Builder).finalize();
  }
  out.write(logger.data());
  out.writeln('--- code');
  out.writeln(_hex(code.text.buffer.bytes));
  return out.toString().split('\n')..removeLast();
}

// CodeHolder helpers, printing as core_dump.cpp.

String _flagsHex(SectionFlags f) =>
    f.value.toRadixString(16).padLeft(4, '0').toUpperCase();

void _printSections(List<String> out, CodeHolder code) {
  for (final s in code.sectionsByOrder) {
    out.add("section ${s.id} '${s.name}' flags=${_flagsHex(s.flags)} "
        'align=${s.alignment} order=${s.order} offset=${s.offset} '
        'buffer=${s.bufferSize} virtual=${s.virtualSize} real=${s.realSize}');
  }
  out.add('code_size ${code.codeSize}');
}

void _printFlattened(List<String> out, CodeHolder code, int flags, int extra) {
  final size = code.codeSize + extra;
  final buf = Uint8List(size)..fillRange(0, size, 0xCC);
  final err = _err(() => code.copyFlattenedData(buf, flags));
  out.add('flattened flags=$flags extra=$extra err=$err ${_hex(buf)}');
}

void _printSectionCopy(
    List<String> out, CodeHolder code, int id, int flags, int size) {
  final buf = Uint8List(size)..fillRange(0, size, 0xCC);
  final err = _err(() => code.copySectionData(buf, id, flags));
  out.add('copy_section $id flags=$flags size=$size err=$err ${_hex(buf)}');
}

List<String> _codeHolderX64() {
  final out = <String>[];
  final code = CodeHolder(env: Environment.x64SysV());
  final a = X86Assembler(code);

  final text = code.text;
  out.add("text '${text.name}' flags=${_flagsHex(text.flags)} "
      'align=${text.alignment} order=${text.order} '
      'count=${code.sectionCount}');

  late Section data, rodata, bss, cmt;
  out.add(
      'new .data ${_err(() => data = code.newSection('.data', SectionFlags.none, alignment: 8))}');
  out.add(
      'new .rodata ${_err(() => rodata = code.newSection('.rodata', SectionFlags.readOnly, alignment: 64, order: 1))}');
  out.add(
      'new .bss ${_err(() => bss = code.newSection('.bss', SectionFlags.zeroInitialized, alignment: 16, order: 1))}');
  out.add(
      'new .comment ${_err(() => cmt = code.newSection('.comment', SectionFlags.comment, alignment: 0, order: 2))}');
  out.add(
      'new align3 ${_err(() => code.newSection('.x', SectionFlags.none, alignment: 3))}');
  out.add(
      'new name35 ${_err(() => code.newSection('abcdefghij' * 3 + 'abcde', SectionFlags.none, order: 5))}');
  out.add(
      'new name36 ${_err(() => code.newSection('abcdefghij' * 3 + 'abcdef', SectionFlags.none, order: 5))}');
  out.add('count ${code.sectionCount}');

  for (final n in [
    '.text',
    '.data',
    '.rodata',
    '.bss',
    '.comment',
    'abcdefghij' * 3 + 'abcde',
    '.tex',
    ''
  ]) {
    out.add("by_name '$n' ${code.sectionByName(n)?.id ?? -1}");
  }

  final lData = a.newLabel();
  final lRo = a.newLabel();
  final lEnd = a.newLabel();

  a.lea(rax, X86RipMem.label(lData));
  a.mov(ecx, X86RipMem(label: lRo, displacement: 4, size: 4));
  a.jmp(lEnd);
  a.nop();
  a.bind(lEnd);
  a.ret();

  a.section(data);
  a.embedUInt32(0x11223344);
  a.bind(lData);
  a.embedUInt64(0x5566778899AABBCC);

  a.section(rodata);
  a.bind(lRo);
  a.embedUInt32(1);
  a.embedUInt32(2);
  a.embedLabelDelta(lEnd, lRo, 4);

  bss.virtualSize = 40;

  a.section(cmt);
  a.embedUInt8(0x7F);
  a.embedUInt8(0x45);

  out.add('--- before flatten');
  _printSections(out, code);
  out.add('flatten ${_err(code.flatten)}');
  _printSections(out, code);
  out.add('unresolved ${code.unresolvedFixupCount}');
  out.add('resolve ${_err(code.resolveCrossSectionFixups)}');
  out.add('unresolved ${code.unresolvedFixupCount}');
  var reduction = 0;
  out.add(
      'relocate ${_err(() => reduction = code.relocateToBase(0x10000).codeSizeReduction)}');
  out.add('reduction $reduction');
  _printSections(out, code);

  const pad = CopySectionFlags.kPadSectionBuffer;
  const padTarget = CopySectionFlags.kPadTargetBuffer;
  _printFlattened(out, code, CopySectionFlags.kNone, 0);
  _printFlattened(out, code, pad, 0);
  _printFlattened(out, code, padTarget, 8);
  _printFlattened(out, code, pad | padTarget, 8);
  _printFlattened(out, code, CopySectionFlags.kNone, 0);

  for (var id = 0; id < code.sectionCount + 1; id++) {
    final n = id < code.sectionCount ? code.sectionById(id).bufferSize : 0;
    _printSectionCopy(out, code, id, CopySectionFlags.kNone, n);
    _printSectionCopy(out, code, id, pad, n + 3);
    _printSectionCopy(out, code, id, CopySectionFlags.kNone, n + 3);
    if (n != 0) _printSectionCopy(out, code, id, CopySectionFlags.kNone, n - 1);
  }

  final short = Uint8List(code.codeSize - 1);
  out.add('flattened short ${_err(() => code.copyFlattenedData(short))}');
  return out;
}

List<String> _codeHolderAddrtab(int base) {
  final out = <String>[];
  final code = CodeHolder(env: Environment.x64SysV());
  final a = X86Assembler(code);
  final data = code.newSection('.data', SectionFlags.none, alignment: 8);

  a.jmp(0x7FFF00001000);
  a.call(0x7FFF00002000);
  a.call(0x7FFF00001000);
  a.jmp(base + 0x40);
  a.section(data);
  a.embedUInt32(0xDEADBEEF);

  _printSections(out, code);
  out.add('flatten ${_err(code.flatten)}');
  _printSections(out, code);
  var reduction = 0;
  out.add(
      'relocate ${_err(() => reduction = code.relocateToBase(base).codeSizeReduction)}');
  out.add('reduction $reduction');
  _printSections(out, code);
  _printFlattened(out, code, CopySectionFlags.kPadSectionBuffer, 0);
  return out;
}

List<String> _codeHolderOrder() {
  final out = <String>[];
  final code = CodeHolder(env: Environment.x64SysV());
  final a = X86Assembler(code);
  final first =
      code.newSection('.first', SectionFlags.none, alignment: 4, order: -5);
  final last =
      code.newSection('.last', SectionFlags.none, alignment: 32, order: 5);
  a.nop();
  a.nop();
  a.nop();
  a.section(first);
  a.embedUInt8(0xAA);
  a.embedUInt8(0xBB);
  a.embedUInt8(0xCC);
  a.section(last);
  a.embedUInt8(0xDD);

  out.add('flatten ${_err(code.flatten)}');
  _printSections(out, code);
  _printFlattened(
      out,
      code,
      CopySectionFlags.kPadSectionBuffer | CopySectionFlags.kPadTargetBuffer,
      0);
  return out;
}

List<String> _codeHolderA64() {
  final out = <String>[];
  final code = CodeHolder(env: Environment.aarch64());
  final a = A64Assembler(code);
  final data = code.newSection('.data', SectionFlags.none, alignment: 16);

  final lData = a.newLabel();
  final lFn = a.newLabel();
  a.adr(x0, lData);
  a.ldr(w1, A64Mem.base(x0));
  a.b(lFn);
  a.nop();
  a.bind(lFn);
  a.ret(x30);

  a.section(data);
  a.embedUInt32(0x01020304);
  a.bind(lData);
  a.embedUInt32(0x05060708);
  a.embedLabelDelta(lFn, lData, 4);

  out.add('flatten ${_err(code.flatten)}');
  _printSections(out, code);
  out.add('resolve ${_err(code.resolveCrossSectionFixups)}');
  var reduction = 0;
  out.add(
      'relocate ${_err(() => reduction = code.relocateToBase(0x100004000).codeSizeReduction)}');
  out.add('reduction $reduction');
  _printFlattened(out, code, CopySectionFlags.kPadSectionBuffer, 0);
  return out;
}

/// The `environment` case: [Arch] helpers, `stack_alignment()` of every
/// platform and the [ArchTraits] of the architectures upstream has traits
/// for (and two it has none for).
List<String> _environment() {
  int b(bool v) => v ? 1 : 0;
  final out = <String>[];
  for (var a = 0; a <= Arch.maxValue.value; a++) {
    final arch = Arch.fromValue(a);
    // 14 is not an architecture (between kThumb_BE and kMIPS32_BE).
    if (arch == Arch.unknown && a != 0) {
      out.add('arch $a skipped');
      out.add('');
      continue;
    }
    final env = Environment(arch: arch);
    out.add('arch $a 32=${b(env.is32Bit)} 64=${b(env.is64Bit)} '
        'le=${b(env.isLittleEndian)} be=${b(env.isBigEndian)} '
        'x86=${b(env.isX86Family)} arm=${b(env.isArmFamily)} '
        'a32=${b(env.isAArch32Family)} a64=${b(env.isAArch64Family)} '
        'mips=${b(env.isMipsFamily)} riscv=${b(env.isRiscvFamily)} '
        'thumb=${b(env.isArchThumb)} reg=${env.registerSize} '
        'valid=${b(Environment.isValidArch(arch))}');
    out.add([
      for (final p in TargetPlatform.values)
        Environment(arch: arch, platform: p).stackAlignment
    ].join());
  }

  for (final arch in [
    Arch.x86,
    Arch.x64,
    Arch.aarch64,
    Arch.arm,
    Arch.riscv64
  ]) {
    final t = ArchTraits.forArch(arch);
    final hints = [
      for (final g in [
        RegGroup.gp,
        RegGroup.vec,
        RegGroup.mask,
        RegGroup.extra
      ])
        t.instFeatureHints(g)
    ].join(',');
    out.add('traits ${arch.value} sp=${t.spRegId} fp=${t.fpRegId} '
        'lr=${t.linkRegId} pc=${t.pcRegId} hw=${t.hwStackAlignment} '
        'min=${t.minStackOffset} max=${t.maxStackOffset} '
        'types=${t.supportedRegTypes.toRadixString(16).padLeft(8, '0').toUpperCase()} '
        'hints=$hints link=${b(t.hasLinkReg)}');
    final types = <int>[];
    for (var i = 0; i < 32; i++) {
      final typeId = TypeId.values.where((id) => id.value == 32 + i);
      types.add(typeId.isEmpty ? 0 : t.typeIdToRegType(typeId.first).value);
    }
    out.add('type_to_reg ${types.join(' ')}');
  }
  return out;
}

/// The recorded `f32=` of a NaN as this host converts it: the data comes
/// from an arm64 build, where double-to-float conversion keeps the NaN
/// payload (as x86); RISC-V's FCVT.S.D always produces the canonical NaN
/// (7FC00000), so upstream built for riscv64 gives that value too.
String _hostFloatNaN(String line) {
  final hostCanonicalizesNaN = Platform.version.contains('riscv');
  if (!hostCanonicalizesNaN) return line;
  return line.replaceAllMapped(RegExp(r'f32=([0-9A-F]{8})'), (m) {
    final bits = int.parse(m[1]!, radix: 16);
    final isNaN = (bits & 0x7F800000) == 0x7F800000 && (bits & 0x007FFFFF) != 0;
    return isNaN ? 'f32=7FC00000' : m[0]!;
  });
}

void main() {
  test('error values and error_as_string()', () {
    final lines = _cases['errors']!;
    expect(AsmJitError.values.length, kAsmJitErrorMaxValue.index + 1);
    for (final line in lines) {
      final sp = line.indexOf(' ');
      final value = int.parse(line.substring(0, sp));
      final name = line.substring(sp + 1);
      expect(errorValueAsString(value), name, reason: 'Error $value');
      if (value < AsmJitError.values.length) {
        final err = AsmJitError.values[value];
        expect(errorAsString(err), name);
        expect(errorFromString(name), err);
      }
    }
  });

  test('Imm of integers, doubles and floats', () {
    for (final line in _cases['imm']!) {
      final desc = line.substring(0, line.indexOf(' '));
      expect(_dumpImm(desc, _immOf(desc)), _hostFloatNaN(line));
    }
  });

  test('a64::Builder with double immediates', () {
    final lines = _cases['a64_builder_doubles']!;
    final code = CodeHolder(env: Environment.aarch64());
    final b = A64Builder(code);
    b.fmov(d0, 1.5);
    b.fmov(s1, -0.5);
    b.fmov(d2, Imm.fromDouble(2.0));
    b.fmov(v3.s4, 0.25);
    b.fmov(v4.d2, -31.0);
    b.fmov(const A64Vec(5, 16), 1.0);
    b.fmov(d6, Imm.fromDouble(_f32FromBits(_f32Bits(0.1))));

    final out = StringBuffer(_dumpNodes(b));
    out.writeln('--- code');
    // 0.1f is not encodable: finalize() fails at the last node, as upstream.
    expect(b.finalize, throwsA(isA<A64EmitError>()));
    out.writeln(_hex(code.text.buffer.bytes));

    out.writeln('--- error');
    final a = A64Assembler(CodeHolder(env: Environment.aarch64()));
    try {
      a.fmov(d0, 0.1);
      out.writeln('Ok');
    } on A64EmitError catch (e) {
      out.writeln(e.error);
    }
    expect(out.toString().split('\n')..removeLast(), lines);
  });

  group('ConstPool', () {
    for (final name in _cases.keys.where((k) => k.startsWith('constpool '))) {
      test(name.substring(10), () {
        expect(_replayPool(_cases[name]!), _cases[name]);
      });
    }

    test('embed_const_pool() through the builders (x64)', () {
      expect(_builderConstPool(Arch.x64), _cases['builder_const_pool x64']);
    });

    test('embed_const_pool() through the builders (a64)', () {
      expect(_builderConstPool(Arch.aarch64), _cases['builder_const_pool a64']);
    });
  });

  test('AArch64 string_to_inst_id()', () {
    final lines = _cases['a64_names']!;
    var upstreamMisses = 0;
    for (final line in lines.where((l) => l.startsWith('id '))) {
      final f = line.split(' ');
      final upId = int.parse(f[1]);
      if (upId == 0 || f.length != 4) continue;
      final name = f[2];
      final back = int.parse(f[3]);
      expect(A64Formatter.upstreamInstName(upId), name);

      // The port's id covers the scalar and the vector upstream instruction
      // of the name.
      final id = InstAPI.stringToInstId(Arch.aarch64, name);
      expect(id, isNot(InstAPI.kIdNone), reason: name);
      final ids = {
        A64Emitter.upstreamInstId(id, const []),
        A64Emitter.upstreamInstId(id, const [v0]),
      };
      expect(ids, contains(upId), reason: name);
      if (back != upId) {
        // Upstream's lookup fails (or finds the other form of the name).
        upstreamMisses++;
        expect(back == 0 || ids.contains(back), isTrue, reason: name);
      }
    }
    expect(upstreamMisses, 219);
    expect(kA64UpInstNames.length, 776);

    // Names that are not instructions; upstream finds none of them.
    for (final line in lines.where((l) => l.startsWith('lookup '))) {
      final m = RegExp(r"^lookup '(.*)' (\d+)$").firstMatch(line)!;
      final name = m[1]!;
      final upId = int.parse(m[2]!);
      final id = a64StringToInstId(name);
      if (upId != 0) {
        expect(
            A64Emitter.upstreamInstId(id, const []) == upId ||
                A64Emitter.upstreamInstId(id, const [v0]) == upId,
            isTrue,
            reason: name);
      } else if (const {'not', 'rev', 'dup', 'ins', 'ret', 'addv'}
          .contains(name)) {
        // The upstream bug: these are instructions.
        expect(id, isNot(InstAPI.kIdNone), reason: name);
      } else {
        expect(id, InstAPI.kIdNone, reason: name);
      }
    }
  });

  test('TypeUtils of every TypeId', () {
    int b(bool v) => v ? 1 : 0;
    final byValue = {for (final id in TypeId.values) id.value: id};
    var checked = 0;
    for (final line in _cases['types']!) {
      final value = int.parse(line.split(' ')[1]);
      final id = byValue[value];
      // Values without a TypeId (1..31 and the holes 57, 58, 60) are not
      // types.
      if (id == null) continue;
      final d4 = id.deabstract(4).value, d8 = id.deabstract(8).value;
      expect(
          'type $value scalar=${id.scalarType.value} size=${id.sizeInBytes} '
          'valid=${b(id.isValid)} scalar?=${b(id.isScalar)} '
          'abs=${b(id.isAbstract)} int=${b(id.isInt)} float=${b(id.isFloat)} '
          'mask=${b(id.isMask)} mmx=${b(id.isMmx)} vec=${b(id.isVec)} '
          'v32=${b(id.isVec32)} v64=${b(id.isVec64)} v128=${b(id.isVec128)} '
          'v256=${b(id.isVec256)} v512=${b(id.isVec512)} d4=$d4 d8=$d8',
          line);
      checked++;
    }
    expect(checked, TypeId.values.length);
    expect(TypeId.float32.scalarToVector(TypeId.int8x16), TypeId.float32x4);
    expect(TypeId.uint16.scalarToVector(TypeId.int8x32), TypeId.uint16x16);
  });

  test('Environment and ArchTraits', () {
    final expected = [..._cases['environment']!];
    // The port has no Arch of value 14 (not an upstream architecture).
    final i = expected.indexWhere((l) => l.startsWith('arch 14 '));
    expected.replaceRange(i, i + 2, ['arch 14 skipped', '']);
    // Upstream has no RISC-V backend (`no_arch_traits`); the port's are
    // ArchTraits.riscv64.
    final t = expected.indexWhere((l) => l.startsWith('traits 4 '));
    expected.replaceRange(t, t + 2, [
      'traits 4 sp=2 fp=8 lr=1 pc=255 hw=16 min=2047 max=2047 '
          'types=00000440 hints=2,2,0,0 link=1',
      'type_to_reg 6 6 6 6 6 6 6 6 6 6 10 10 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 '
          '0 0 0 0 0',
    ]);
    // Upstream has no AArch32 backend (`no_arch_traits` for `Arch::kARM`);
    // the port's are ArchTraits.arm (see `ArchTraits.forArch`).
    final a = expected.indexWhere((l) => l.startsWith('traits 5 '));
    expected.replaceRange(a, a + 2, [
      'traits 5 sp=13 fp=11 lr=14 pc=15 hw=8 min=4095 max=4095 '
          'types=00000E20 hints=2,2,0,0 link=1',
      'type_to_reg 5 5 5 5 5 5 5 5 0 0 9 10 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 '
          '0 0 0 0 0',
    ]);
    expect(_environment(), expected);
  });

  group('CodeHolder', () {
    test('sections, flatten(), relocation, copy_*_data() (x64)', () {
      expect(_codeHolderX64(), _cases['codeholder x64']);
    });

    test('address table, rel32 reachable', () {
      expect(_codeHolderAddrtab(0x7FFF00000000),
          _cases['codeholder addrtab 7FFF00000000']);
    });

    test('address table, rel32 not reachable', () {
      expect(_codeHolderAddrtab(0x100000000000),
          _cases['codeholder addrtab 100000000000']);
    });

    test('a section ordered before .text (alignment 0)', () {
      expect(_codeHolderOrder(), _cases['codeholder order']);
    });

    test('sections and relocation (AArch64)', () {
      expect(_codeHolderA64(), _cases['codeholder a64']);
    });

    test('reset() keeps only .text', () {
      final code = CodeHolder(env: Environment.x64SysV());
      code.newSection('.data', SectionFlags.none);
      code.text.buffer.emit8(0x90);
      code.reset();
      expect(code.sectionCount, 1);
      expect(code.text.bufferSize, 0);
      expect(code.sectionByName('.data'), isNull);
    });
  });
}
