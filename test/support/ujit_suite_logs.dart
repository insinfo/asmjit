// The functions of upstream's UniCompiler test suite (create_func_vv ...
// create_func_m of asmjit-testing/tests/asmjit_test_unicompiler.cpp, ported
// in upstream_unicompiler.dart) built for a CPU profile without executing
// them, and their final assembly normalized as the upstream logs of
// test/data/ujit_suite_<profile>_<width>.txt (tool/upstream_ujit/
// suite_dump.cpp, run_suite.py).
import 'package:asmjit/asmjit.dart';

import 'upstream_unicompiler.dart';

/// The cumulative x86 CPU profiles of tool/upstream_ujit (`add_profile()`).
const List<String> ujitSuiteX86Profiles = [
  'sse2',
  'sse3',
  'ssse3',
  'sse41',
  'sse42',
  'avx',
  'avx2',
  'avx2fma',
  'avx512',
  'avx512x',
];

/// The CPU features of [profile] (an x86 profile or `a64`).
CpuFeatures ujitSuiteFeatures(String profile) {
  final f = CpuFeatures();
  if (profile == 'a64') {
    return f
      ..add(ArmFeature.kARMv8a)
      ..add(ArmFeature.kASIMD)
      ..add(ArmFeature.kFP);
  }
  const steps = <List<int>>[
    [X86Feature.kSSE, X86Feature.kSSE2],
    [X86Feature.kSSE3],
    [X86Feature.kSSSE3],
    [X86Feature.kSSE4_1],
    [X86Feature.kSSE4_2, X86Feature.kPOPCNT, X86Feature.kPCLMULQDQ],
    [X86Feature.kAVX],
    [
      X86Feature.kAVX2,
      X86Feature.kBMI,
      X86Feature.kBMI2,
      X86Feature.kLZCNT,
      X86Feature.kF16C,
      X86Feature.kMOVBE,
    ],
    [X86Feature.kFMA],
    [
      X86Feature.kAVX512_F,
      X86Feature.kAVX512_CD,
      X86Feature.kAVX512_BW,
      X86Feature.kAVX512_DQ,
      X86Feature.kAVX512_VL,
    ],
    [
      X86Feature.kAVX512_VBMI,
      X86Feature.kAVX512_VBMI2,
      X86Feature.kAVX512_BF16,
      X86Feature.kAVX512_FP16,
      X86Feature.kAVX512_IFMA,
      X86Feature.kAVX512_VNNI,
      X86Feature.kAVX512_VPOPCNTDQ,
      X86Feature.kAVX512_BITALG,
      X86Feature.kGFNI,
      X86Feature.kVAES,
      X86Feature.kVPCLMULQDQ,
    ],
  ];
  final n = ujitSuiteX86Profiles.indexOf(profile);
  if (n < 0) throw ArgumentError('unknown profile $profile');
  for (var i = 0; i <= n; i++) {
    for (final id in steps[i]) {
      f.add(id);
    }
  }
  return f;
}

/// A context that builds the functions of [profile] without executing them
/// (x64 SysV, or AArch64 Apple as the arm64 macOS build of upstream).
JitContext ujitSuiteContext(String profile) =>
    JitContext(ujitSuiteFeatures(profile),
        execute: false,
        env: profile == 'a64'
            ? const Environment(
                arch: Arch.aarch64,
                platform: TargetPlatform.osx,
                platformABI: PlatformABI.darwin,
                objectFormat: ObjectFormat.jit)
            : Environment.x64SysV());

String _norm(String s) => s.replaceAll('_', '').toLowerCase();

T _byNorm<T extends Enum>(List<T> values, String name) =>
    values.firstWhere((v) => _norm(v.name) == name);

/// Builds the case `<group> <op> <variation> <imm>` with [ctx] and returns
/// the logger content (or `!exception <error>`).
String ujitSuiteRunCase(JitContext ctx, VecWidth vw, String group,
    String opName, int variation, int imm) {
  try {
    switch (group) {
      case 'VV':
        createFuncVV(ctx, vw, _byNorm(UniOpVV.values, opName), variation);
      case 'VVI':
        createFuncVVI(
            ctx, vw, _byNorm(UniOpVVI.values, opName), imm, variation);
      case 'VVV':
        createFuncVVV(ctx, vw, _byNorm(UniOpVVV.values, opName), variation);
      case 'VVVI':
        createFuncVVVI(
            ctx, vw, _byNorm(UniOpVVVI.values, opName), imm, variation);
      case 'VVVV':
        createFuncVVVV(ctx, vw, _byNorm(UniOpVVVV.values, opName), variation);
      case 'RR':
        createFuncRR(ctx, _byNorm(UniOpRR.values, opName));
      case 'RRR':
        createFuncRRR(ctx, _byNorm(UniOpRRR.values, opName));
      case 'RRI':
        createFuncRRI(ctx, _byNorm(UniOpRRR.values, opName), Imm(imm));
      case 'RM':
        createFuncRM(ctx, _byNorm(UniOpRM.values, opName));
      case 'MR':
        createFuncMR(ctx, _byNorm(UniOpMR.values, opName));
      case 'M':
        createFuncM(ctx, _byNorm(UniOpM.values, opName));
      default:
        throw ArgumentError('unknown group $group');
    }
  } catch (e) {
    return '!exception $e\n';
  }
  return ctx.loggerContent();
}

/// The values the code loads as the constant table pointer in this process
/// (the address, plus the +128 offset of `common_table_ptr` on x86): on a
/// 32-bit host they are below 2^32, so they are replaced by value as well.
final Set<String> _tableAddresses = {
  for (final t in [VecConstTable.x86, VecConstTable.a64])
    for (final off in const [0, 128]) '${t.address + off}',
};

/// The normalization of the logs: no comments (upstream annotates the code
/// with kRAAnnotate, the port doesn't), no trailing spaces, absolute
/// addresses (the constant table) as `<addr>`.
String ujitSuiteNormalize(String log) {
  final out = StringBuffer();
  for (var line in log.split('\n')) {
    final c = line.indexOf(';');
    if (c >= 0) line = line.substring(0, c);
    line = line.trimRight();
    line = line.replaceAllMapped(RegExp(r'\b[0-9]{6,}\b'), (m) {
      final v = BigInt.parse(m.group(0)!);
      return v >= BigInt.one << 32 || _tableAddresses.contains(m.group(0))
          ? '<addr>'
          : m.group(0)!;
    });
    if (line.isEmpty) continue;
    out.writeln(line);
  }
  return out.toString();
}

/// Parses `=== <case>` blocks.
Map<String, String> ujitSuiteParse(String text) {
  final out = <String, String>{};
  String? cur;
  final sb = StringBuffer();
  void flush() {
    if (cur != null) out[cur] = sb.toString();
    sb.clear();
  }

  for (final line in text.split('\n')) {
    if (line.startsWith('#')) continue;
    if (line.startsWith('=== ')) {
      flush();
      cur = line.substring(4);
    } else if (cur != null && line.isNotEmpty) {
      sb.writeln(line);
    }
  }
  flush();
  return out;
}
