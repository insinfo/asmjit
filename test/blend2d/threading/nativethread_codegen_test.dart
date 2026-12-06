// The native thread code (futex shims) is generated for every target and
// futex backend on any host, so code paths that only run on other hosts
// (e.g. the Linux `syscall` path on macOS) are compiled - with the register
// allocator's asserts - everywhere. A Linux AArch64 runner once failed an RA
// assert there while macOS hosts never generated that code.
import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/threading/futex.dart';
import 'package:asmjit/src/blend2d/threading/nativethread.dart';
import 'package:test/test.dart';

void main() {
  final Map<String, Environment> targets = <String, Environment>{
    'x64-sysv': Environment.x64SysV(),
    'x64-win': Environment.x64Windows(),
    'a64-apple': const Environment(
        arch: Arch.aarch64,
        platform: TargetPlatform.osx,
        platformABI: PlatformABI.darwin,
        objectFormat: ObjectFormat.jit),
    'a64-linux': const Environment(
        arch: Arch.aarch64,
        platform: TargetPlatform.linux,
        platformABI: PlatformABI.gnu,
        objectFormat: ObjectFormat.jit),
  };
  for (final MapEntry<String, Environment> t in targets.entries) {
    for (final FutexBackend b in FutexBackend.values) {
      if (b == FutexBackend.none) continue;
      test('${t.key} ${b.name}', () {
        final code = debugAssembleFutexShims(t.value, b);
        for (final MapEntry<String, dynamic> e in code.entries) {
          expect((e.value as List<int>).isNotEmpty, isTrue, reason: e.key);
        }
      });
    }
  }
}
