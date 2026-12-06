// The generated functions of the native band phase for the targets of the
// code listings (shared by native_band_code_test.dart and
// tool/gen_native_band_code.dart).
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/raster/native/bandemitter.dart';
import 'package:asmjit/src/blend2d/raster/native/bandprocemitter.dart';
import 'package:asmjit/src/blend2d/raster/native/nativecodegen.dart';

/// Targets: name -> environment (baseline CPU features).
final Map<String, Environment> nativeBandTargets = <String, Environment>{
  'x64-sysv': Environment.x64SysV(),
  'x64-win': Environment.x64Windows(),
  // Explicit platforms: `Environment.aarch64()` takes the ABI of the host,
  // and the Apple ABI reserves x18 (the code differs on Linux/Windows hosts).
  'a64': const Environment(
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

/// Functions: name -> emitter (`uint32_t f(void*)`).
final Map<String, void Function(UniCompiler, FuncNode)> nativeBandFunctions =
    <String, void Function(UniCompiler, FuncNode)>{
  'fill_analytic_sync': emitFillAnalyticSync,
  'process_bands': emitProcessBands,
};

/// The machine code of [function] for [target] ([logger] gets the listing).
Uint8List nativeBandCode(String target, String function, {Logger? logger}) =>
    NativeCodeGen.assemble(
        nativeBandTargets[target]!,
        FuncSignature.build(
            <TypeId>[TypeId.uintPtr], TypeId.uint32, CallConvId.cdecl),
        nativeBandFunctions[function]!,
        logger: logger);

/// FNV-1a (64-bit) of [bytes] as 16 hex digits.
String fnv64Hex(Uint8List bytes) {
  int h = 0xcbf29ce484222325;
  for (final int b in bytes) {
    h = (h ^ b) * 0x100000001b3;
  }
  return (h >>> 32).toRadixString(16).padLeft(8, '0') +
      (h & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
}
