// Port of asmjit-testing/tests/asmjit_test_instinfo.cpp: prints the
// read/write information (InstAPI::query_rw_info()), the CPU flags and the
// CPU features (InstAPI::query_features()) of a set of x64 instructions, and
// compares the text with the output of upstream's asmjit_test_instinfo
// recorded in test/data/asmjit_test_instinfo.txt by
// tool/gen_inst_validation_cases.dart.
//
// The first line of each upstream block is the instruction formatted by
// `Formatter::format_instruction()`; it names the case and is not compared.
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

String _accessLetter(bool r, bool w) => r && w
    ? 'X'
    : r
        ? 'R'
        : w
            ? 'W'
            : '_';

/// `%016llX` of a 64-bit mask.
String _hex16(int v) => [v >>> 32, v & 0xFFFFFFFF]
    .map((w) => w.toRadixString(16).toUpperCase().padLeft(8, '0'))
    .join();

/// `print_info()` without the formatted instruction line.
String _printInfo(Arch arch, int instId, List<Object> operands,
    {int options = 0, BaseReg? extraReg}) {
  final sb = StringBuffer();

  // Read & Write Information
  // ------------------------

  final rw = InstRWInfo();
  InstAPI.queryRWInfo(arch, instId, operands, rw,
      options: options, extraReg: extraReg);

  sb.write('  Operands:\n');
  for (var i = 0; i < rw.opCount; i++) {
    final op = rw.operand(i);

    sb.write('    [$i] Op=${_accessLetter(op.isRead, op.isWrite)} '
        'Read=${_hex16(op.readByteMask)} '
        'Write=${_hex16(op.writeByteMask)} '
        'Extend=${_hex16(op.extendByteMask)}');

    if (op.hasOpFlag(OpRWFlags.kMemBaseRW)) {
      sb.write(
          ' Base=${_accessLetter(op.hasOpFlag(OpRWFlags.kMemBaseRead), op.hasOpFlag(OpRWFlags.kMemBaseWrite))}');
      if (op.hasOpFlag(OpRWFlags.kMemBasePreModify)) sb.write(' <PRE>');
      if (op.hasOpFlag(OpRWFlags.kMemBasePostModify)) sb.write(' <POST>');
    }

    if (op.hasOpFlag(OpRWFlags.kMemIndexRW)) {
      sb.write(
          ' Index=${_accessLetter(op.hasOpFlag(OpRWFlags.kMemIndexRead), op.hasOpFlag(OpRWFlags.kMemIndexWrite))}');
    }

    sb.write('\n');
  }

  // CPU Flags (Read/Write)
  // ----------------------

  if ((rw.readFlags | rw.writeFlags) != CpuRWFlags.kNone) {
    sb.write('  Flags: \n');

    const flagMapTable = [
      (CpuRWFlags.kX86_CF, 'CF'),
      (CpuRWFlags.kX86_OF, 'OF'),
      (CpuRWFlags.kX86_SF, 'SF'),
      (CpuRWFlags.kX86_ZF, 'ZF'),
      (CpuRWFlags.kX86_AF, 'AF'),
      (CpuRWFlags.kX86_PF, 'PF'),
      (CpuRWFlags.kX86_DF, 'DF'),
      (CpuRWFlags.kX86_IF, 'IF'),
      (CpuRWFlags.kX86_AC, 'AC'),
      (CpuRWFlags.kX86_C0, 'C0'),
      (CpuRWFlags.kX86_C1, 'C1'),
      (CpuRWFlags.kX86_C2, 'C2'),
      (CpuRWFlags.kX86_C3, 'C3'),
    ];

    sb.write('    ');
    for (final (flag, name) in flagMapTable) {
      final c = _accessLetter(
          (rw.readFlags & flag) != 0, (rw.writeFlags & flag) != 0);
      if (c != '_') sb.write('$name=$c ');
    }

    sb.write('\n');
  }

  // CPU Features
  // ------------

  final features = CpuFeatures();
  InstAPI.queryFeatures(arch, instId, operands, features,
      options: options, extraReg: extraReg);

  if (!features.isEmpty) {
    sb.write('  Features:\n');
    sb.write('    ');
    sb.write(features.ids.map((id) => _featureName(arch, id)).join(' & '));
    sb.write('\n');
  }

  return '$sb';
}

/// `test_x86_arch()`.
List<String> _testX86Arch() {
  const arch = Arch.x64;
  final eax = X86Gp.r32(0), ebx = X86Gp.r32(3);
  final rax = X86Gp.r64(0), rsi = X86Gp.r64(6);
  final xmm0 = X86Xmm(0), xmm1 = X86Xmm(1), xmm2 = X86Xmm(2);
  final ymm0 = X86Ymm(0), ymm1 = X86Ymm(1), ymm2 = X86Ymm(2);
  final ymm30 = X86Ymm(30), ymm31 = X86Ymm(31);
  final zmm0 = X86Zmm(0), zmm1 = X86Zmm(1), zmm2 = X86Zmm(2);
  final mm1 = X86Mm(1), mm2 = X86Mm(2);
  final k1 = X86KReg(1);
  final ptrRsi = X86Mem.base(rsi);

  String info(int id, List<Object> ops, {int options = 0, BaseReg? k}) =>
      _printInfo(arch, id, ops, options: options, extraReg: k);

  return [
    info(X86InstId.kAdd, [eax, ebx]),
    info(X86InstId.kXor, [eax, eax]),
    info(X86InstId.kLods, [eax, X86Mem.base(rsi, size: 4)]),
    info(X86InstId.kPshufd, [xmm0, xmm1, Imm(0)]),
    info(X86InstId.kPabsb, [mm1, mm2]),
    info(X86InstId.kPabsb, [xmm1, xmm2]),
    info(X86InstId.kPextrw, [eax, mm1, Imm(0)]),
    info(X86InstId.kPextrw, [eax, xmm1, Imm(0)]),
    info(X86InstId.kPextrw, [X86Mem.base(rax), xmm1, Imm(0)]),
    info(X86InstId.kVpdpbusd, [xmm0, xmm1, xmm2]),
    info(X86InstId.kVpdpbusd, [xmm0, xmm1, xmm2],
        options: X86EmitOptions.kX86_Vex),
    info(X86InstId.kVaddpd, [ymm0, ymm1, ymm2]),
    info(X86InstId.kVaddpd, [ymm0, ymm30, ymm31]),
    info(X86InstId.kVaddpd, [zmm0, zmm1, zmm2]),
    info(X86InstId.kVpternlogd, [zmm0, zmm0, zmm0, Imm(0xFF)]),
    info(X86InstId.kVpternlogq, [zmm0, zmm1, zmm2, Imm(0x33)]),
    info(X86InstId.kVaddpd, [zmm0, zmm1, zmm2], k: k1),
    info(X86InstId.kVaddpd, [zmm0, zmm1, zmm2],
        options: X86EmitOptions.kX86_ZMask, k: k1),
    info(X86InstId.kVcvtdq2pd, [xmm0, xmm1]),
    info(X86InstId.kVcvtdq2pd, [ymm0, xmm1]),
    info(X86InstId.kVcvtdq2pd, [zmm0, ymm1]),
    info(X86InstId.kVcvtdq2pd, [xmm0, ptrRsi]),
    info(X86InstId.kVcvtdq2pd, [ymm0, ptrRsi]),
    info(X86InstId.kVcvtdq2pd, [zmm0, ptrRsi]),
  ];
}

void main() {
  // Blocks of upstream's output: the formatted instruction and its info.
  final text = File('test/data/asmjit_test_instinfo.txt')
      .readAsLinesSync()
      .where((l) => !l.startsWith('#'))
      .join('\n');
  final blocks = [
    for (final b in text.split('\n\n'))
      if (b.trim().isNotEmpty) b
  ];

  final got = _testX86Arch();
  test('same number of cases as upstream', () {
    expect(got.length, blocks.length);
  });
  for (var i = 0; i < blocks.length && i < got.length; i++) {
    final header = blocks[i].substring(0, blocks[i].indexOf('\n'));
    final body = blocks[i].substring(header.length + 1);
    test(header, () {
      expect(got[i].trimRight(), body.trimRight());
    });
  }
}

/// `Formatter::format_feature()` of [id].
String _featureName(Arch arch, int id) {
  final sb = StringBuffer();
  Formatter.formatFeature(sb, arch, id);
  return sb.toString();
}
