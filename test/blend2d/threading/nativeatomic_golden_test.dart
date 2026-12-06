// The machine code of the atomic functions (threading/nativeatomic.dart)
// for AArch32, RISC-V 64 and 32-bit x86 equals the bytes recorded in
// test/data/nativeatomic_goldens.txt, whose LLVM disassembly
// (tool/gen_atomic_goldens.dart) documents and checks what each function
// does. Runs on every host; the code itself executes on the matching CI
// hosts (nativeatomic_test.dart, litmus_test.dart).
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/threading/nativeatomic.dart';
import 'package:test/test.dart';

const Map<String, Environment> _envs = <String, Environment>{
  'arm32': Environment(arch: Arch.arm, objectFormat: ObjectFormat.jit),
  'riscv64': Environment(arch: Arch.riscv64, objectFormat: ObjectFormat.jit),
  'x86': Environment(arch: Arch.x86, objectFormat: ObjectFormat.jit),
};

String _hex(Uint8List b) =>
    b.map((int v) => v.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final Map<String, Map<String, String>> golden =
      <String, Map<String, String>>{};
  for (final String line
      in File('test/data/nativeatomic_goldens.txt').readAsLinesSync()) {
    if (line.startsWith('#') || line.startsWith(' ')) continue;
    final List<String> p = line.split(' ');
    (golden[p[0]] ??= <String, String>{})[p[1]] = p[2];
  }

  for (final MapEntry<String, Environment> e in _envs.entries) {
    test('${e.key} atomics match the LLVM-checked goldens', () {
      final NativeAtomicBackend backend =
          NativeAtomicBackend.values.byName(e.key);
      final Map<String, Uint8List> code =
          NativeAtomicOps.assembleForTesting(e.value, backend);
      final Map<String, String> expected = golden[e.key]!;
      expect(code.keys.toSet(), expected.keys.toSet());
      for (final MapEntry<String, Uint8List> f in code.entries) {
        expect(_hex(f.value), expected[f.key], reason: f.key);
      }
    });
  }

  test('the hosts of the new backends use them', () {
    final Arch arch = Environment.host().arch;
    if (arch == Arch.arm) {
      expect(NativeAtomicOps.defaultBackend, NativeAtomicBackend.arm32);
    } else if (arch == Arch.riscv64) {
      expect(NativeAtomicOps.defaultBackend, NativeAtomicBackend.riscv64);
    } else {
      expect(NativeAtomicOps.supportedBackends,
          isNot(contains(NativeAtomicBackend.arm32)));
      expect(NativeAtomicOps.supportedBackends,
          isNot(contains(NativeAtomicBackend.riscv64)));
    }
  });
}
