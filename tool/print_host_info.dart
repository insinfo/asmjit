/// Prints the host environment as seen by asmjit (used by CI logs).
///
/// The CPU part is the `print_cpu_info()` output of upstream's
/// `asmjit_test_environment` (asmjit-testing/commons/asmjitutils.h).
///
/// With `--dump`, prints `CpuInfo.host()` in the format of
/// tool/upstream_cpuinfo/cpuinfo_dump.cpp (every field, the feature ids and
/// `Formatter::format_feature()` of all ids) to be compared with upstream.
///
/// Usage: dart run tool/print_host_info.dart [--dump]
import 'dart:ffi';
import 'dart:io';

import 'package:asmjit/asmjit.dart';

/// Upstream `Arch` values (asmjit/core/archtraits.h, little endian).
const _upstreamArch = {
  Arch.unknown: 0,
  Arch.x86: 1,
  Arch.x64: 2,
  Arch.riscv32: 3,
  Arch.riscv64: 4,
  Arch.arm: 5,
  Arch.aarch64: 6,
  Arch.loongarch64: 8,
  Arch.mips32: 9,
  Arch.mips64: 10,
};

const _hintNames = [
  'VecMaskedOps8',
  'VecMaskedOps16',
  'VecMaskedOps32',
  'VecMaskedOps64',
  'VecFastIntMul32',
  'VecFastIntMul64',
  'VecFastGather',
  'VecMaskedStore',
];

String _hex(int v) => '0x${v.toRadixString(16).toUpperCase().padLeft(8, '0')}';

String _feature(Arch arch, int id) {
  final sb = StringBuffer();
  Formatter.formatFeature(sb, arch, id);
  return sb.toString();
}

/// Whether `Formatter.formatFeature()` supports [arch].
bool _hasFeatureNames(Arch arch) => arch.isX86Family || arch.isArmFamily;

void _dump(CpuInfo cpu) {
  final out = StringBuffer()
    ..writeln('arch: ${_upstreamArch[cpu.arch]}')
    ..writeln('sub_arch: 0') // `SubArch::kUnknown`, the only value.
    ..writeln('was_detected: ${cpu.wasDetected}')
    ..writeln('vendor: ${cpu.vendor}')
    ..writeln('brand: ${cpu.brand}')
    ..writeln('family_id: ${_hex(cpu.familyId)}')
    ..writeln('model_id: ${_hex(cpu.modelId)}')
    ..writeln('brand_id: ${_hex(cpu.brandId)}')
    ..writeln('stepping: ${cpu.stepping}')
    ..writeln('processor_type: ${cpu.processorType}')
    ..writeln('max_logical_processors: ${cpu.maxLogicalProcessors}')
    ..writeln('cache_line_size: ${cpu.cacheLineSize}')
    ..writeln('hw_thread_count: ${cpu.hwThreadCount}')
    ..write('features:');
  for (final id in cpu.features.ids) {
    final name = _hasFeatureNames(cpu.arch) ? _feature(cpu.arch, id) : '?';
    out.write(' $name($id)');
  }
  out
    ..writeln()
    ..write('hints:');
  for (var i = 0; i < 8; i++) {
    if ((cpu.hints & (1 << i)) != 0) out.write(' ${_hintNames[i]}');
  }
  out.writeln();
  for (final (arch, name) in [(Arch.x64, 'x64'), (Arch.aarch64, 'aarch64')]) {
    out.write('format_feature($name):');
    for (var id = 0; id < 256; id++) {
      out.write(' ${_feature(arch, id)}');
    }
    out.writeln();
  }
  stdout.write(out);
}

void main(List<String> args) {
  final cpu = CpuInfo.host();
  if (args.contains('--dump')) {
    _dump(cpu);
    return;
  }

  final env = Environment.host();
  stdout
    ..writeln('Dart:        ${Platform.version}')
    ..writeln('ABI:         ${Abi.current()}')
    ..writeln('Environment: $env')
    ..writeln('Executes:    ${env.arch} JIT code')
    ..writeln();

  // CPU Information
  // ---------------

  String hex(int v) => '${_hex(v)} ($v)';
  stdout
    ..writeln('CPU Info:')
    ..writeln('  Vendor                  : ${cpu.vendor}')
    ..writeln('  Brand                   : ${cpu.brand}')
    ..writeln('  Model ID                : ${hex(cpu.modelId)}')
    ..writeln('  Brand ID                : ${hex(cpu.brandId)}')
    ..writeln('  Family ID               : ${hex(cpu.familyId)}')
    ..writeln('  Stepping                : ${cpu.stepping}')
    ..writeln('  Processor Type          : ${cpu.processorType}')
    ..writeln('  Max logical Processors  : ${cpu.maxLogicalProcessors}')
    ..writeln('  Cache-Line Size         : ${cpu.cacheLineSize}')
    ..writeln('  HW-Thread Count         : ${cpu.hwThreadCount}')
    ..writeln();

  // CPU Features
  // ------------

  if (_hasFeatureNames(cpu.arch)) {
    stdout.writeln('CPU Features:');
    for (final id in cpu.features.ids) {
      stdout.writeln('  ${_feature(cpu.arch, id)}');
    }
    stdout.writeln();
  }

  // CPU Hints
  // ---------

  stdout.writeln('CPU Hints:');
  for (var i = 0; i < 8; i++) {
    if ((cpu.hints & (1 << i)) != 0) stdout.writeln('  ${_hintNames[i]}');
  }
  stdout.writeln();
}
