// Shared by tool/gen_blend2d_jit_data.dart and test/blend2d/jit/: the
// pipeline signatures whose listings are compared with upstream, the CPU
// profiles, and the normalization of the final assembly.
import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/core/compop.dart';
import 'package:asmjit/src/blend2d/core/compopinfo.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart';
import 'package:asmjit/src/blend2d/tables/jittables.dart';

import 'ujit_suite_logs.dart';

/// The CPU profiles of the listings: `<profile>` is a profile of
/// tool/upstream_blend2d/jit_dump.cpp (`sse2`, `sse41`, `avx2fma`,
/// `avx512`; `a64`) and `<hints>` the CpuHints given to the compiler.
class JitProfile {
  final String name;
  final String features;
  final int hints;
  const JitProfile(this.name, this.features, this.hints);

  bool get isA64 => features == 'a64';

  CpuFeatures get cpuFeatures => ujitSuiteFeatures(features);

  /// x64 SysV for x86 (the x86_64 macOS build of upstream), AArch64 Apple
  /// for `a64` (the arm64 macOS build).
  Environment get environment => isA64
      ? const Environment(
          arch: Arch.aarch64,
          platform: TargetPlatform.osx,
          platformABI: PlatformABI.darwin,
          objectFormat: ObjectFormat.jit)
      : Environment.x64SysV();
}

/// The AVX-512 hints of a CPU with fast masked loads/stores (Zen 4, Intel
/// since Ice Lake): `kVecMaskedOps8|16|32|64 | kVecMaskedStore`.
const int jitAvx512Hints = CpuHints.kVecMaskedOps8 |
    CpuHints.kVecMaskedOps16 |
    CpuHints.kVecMaskedOps32 |
    CpuHints.kVecMaskedOps64 |
    CpuHints.kVecMaskedStore;

const List<JitProfile> jitProfiles = [
  JitProfile('sse2', 'sse2', 0),
  JitProfile('sse41', 'sse41', 0),
  JitProfile('avx2fma', 'avx2fma', 0),
  JitProfile('avx512', 'avx512', 0),
  JitProfile('avx512m', 'avx512', jitAvx512Hints),
  JitProfile('a64', 'a64', 0),
];

JitProfile jitProfileByName(String name) =>
    jitProfiles.firstWhere((p) => p.name == name);

int _sig(int dst, int src, int compOp, int fill, int fetch) =>
    (dst << Signature.kShiftDstFormat) |
    (src << Signature.kShiftSrcFormat) |
    (compOp << Signature.kShiftCompOp) |
    (fill << Signature.kShiftFillType) |
    (fetch << Signature.kShiftFetchType);

/// The signatures of the listing comparison: the signature bits of the
/// composition operator, destination and source formats are simplified as
/// the rendering context does (`comp_op_simplify_info()`), so the
/// combinations are the ones upstream compiles.
///
/// - every operator x destination (PRGB32, XRGB32, A8) x source (PRGB32,
///   XRGB32) x fill type (BoxA, Mask, Analytic) with a solid source;
/// - every non-solid fetch type x SrcCopy/SrcOver/Plus/Multiply x
///   destination (PRGB32, XRGB32, A8) x source (PRGB32, XRGB32, A8) x fill
///   type;
/// - every operator with a pattern (affine bilinear) and a gradient
///   (linear) source, PRGB32 destination, analytic fill.
List<int> jitListingSignatures() {
  final out = <int>{};
  const dsts = [FormatExt.kPRGB32, FormatExt.kXRGB32, FormatExt.kA8];
  const fills = [FillType.kBoxA, FillType.kMask, FillType.kAnalytic];

  void add(int compOp, int dst, int src, int fill, int fetch) {
    final info = compOpSimplifyInfo(compOp, dst, src);
    if (info.compOp == CompOpExt.kDstCopy) return;
    if (info.compOp == CompOpExt.kClear) return;
    // AlphaInv is an A8-only operator (`CompOpPart::prepare_part()` hits
    // BL_NOT_REACHED() for RGBA32 pixels).
    if (info.compOp == CompOpExt.kAlphaInv && info.dstFormat != FormatExt.kA8) {
      return;
    }
    var fetchType = fetch;
    var srcFormat = info.srcFormat;
    if (info.solidId != CompOpSolidId.kNone) {
      // The source is replaced by a solid color.
      fetchType = FetchType.kSolid;
    }
    if (srcFormat == FormatExt.kNone) srcFormat = FormatExt.kPRGB32;
    // Aligned blits are rectangular only (`FetchSimplePatternPart` asserts
    // `is_rect_fill()`).
    if (fetchType == FetchType.kPatternAlignedBlit && fill != FillType.kBoxA) {
      return;
    }
    out.add(_sig(info.dstFormat, srcFormat, info.compOp, fill, fetchType));
  }

  for (var compOp = 0; compOp < kCompOpExtCount; compOp++) {
    for (final dst in dsts) {
      for (final src in const [FormatExt.kPRGB32, FormatExt.kXRGB32]) {
        for (final fill in fills) {
          add(compOp, dst, src, fill, FetchType.kSolid);
        }
      }
    }
  }

  for (var fetch = FetchType.kPatternAnyFirst;
      fetch <= FetchType.kGradientAnyLast;
      fetch++) {
    for (final compOp in const [
      CompOpExt.kSrcCopy,
      CompOpExt.kSrcOver,
      CompOpExt.kPlus,
      CompOpExt.kMultiply
    ]) {
      for (final dst in dsts) {
        for (final src in dsts) {
          // Gradients are always PRGB32.
          if (fetch >= FetchType.kGradientAnyFirst &&
              src != FormatExt.kPRGB32) {
            continue;
          }
          for (final fill in fills) {
            add(compOp, dst, src, fill, fetch);
          }
        }
      }
    }
  }

  for (var compOp = 0; compOp < kCompOpExtCount; compOp++) {
    for (final fetch in const [
      FetchType.kPatternAffineBIAny,
      FetchType.kGradientLinearNNPad
    ]) {
      add(compOp, FormatExt.kPRGB32, FormatExt.kPRGB32, FillType.kAnalytic,
          fetch);
    }
  }

  final list = out.toList()..sort();
  return list;
}

/// The listing of the pipeline [signature] compiled by the port for
/// [profile] (the final assembly as the StringLogger of the CodeHolder logs
/// it), `!null` if the compiler returns no function.
String jitPipelineListing(int signature, JitProfile profile) {
  _useFixedTableAddresses();
  final code = CodeHolder(env: profile.environment);
  final logger = StringLogger();
  code.setLogger(logger);
  final ok = compileFillFuncCode(code, signature,
      features: profile.cpuFeatures, cpuHints: profile.hints);
  if (!ok) return '!null\n';
  return '${logger.data()}[size ${code.codeSize}]\n';
}

/// Listings are compared with upstream logs recorded on 64-bit macOS hosts,
/// where the constant tables lie above 4 GiB (heap addresses like
/// 0x00000001xxxxxxxx): a 64-bit immediate on x86-64 and a MOVZ + 2 MOVK
/// sequence on AArch64. The real address depends on the host and the SDK
/// (on a 32-bit host it fits 32 bits and the code is shorter; on AArch64 the
/// number of MOVK depends on which 16-bit parts are zero), so the listings
/// (generated, never executed) always use fixed addresses of that shape.
void _useFixedTableAddresses() {
  for (final (t, fake) in [
    (JitCommonTable.x86, 0x0000000104A3C580),
    (JitCommonTable.a64, 0x0000000104B3D5C0),
  ]) {
    t.addressOverride ??= fake;
  }
}

/// The values the code loads as the constant table pointer in this process
/// (the address plus the +128 offset of `common_table_ptr` on x86).
final Set<String> _tableAddresses = {
  for (final t in [JitCommonTable.x86, JitCommonTable.a64])
    for (final off in const [0, 128]) '${t.address + off}',
};

/// The normalization of a listing: no comments (kRAAnnotate), no trailing
/// spaces, absolute addresses (the constant table) as `<addr>`.
///
/// A listing of a pipeline the compiler rejects (upstream prints the
/// `!error` lines of its error handler before `!null`) is `!null`.
String jitListingNormalize(String log) {
  if (log.split('\n').contains('!null')) return '!null\n';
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
    line = line.replaceAllMapped(RegExp(r'0x[0-9A-Fa-f]{9,}'), (m) => '<addr>');
    if (line.isEmpty) continue;
    out.writeln(line);
  }
  return out.toString();
}

/// The proven upstream bugs the port deviates from, applied to upstream's
/// normalized listings of [profile] before they are compared or hashed:
///
/// - the SSE2 emulation of `kSwizzlev_U8` in `UniCompiler::emit_3v()`
///   (profiles without SSSE3) loads the 0x0F mask with `vmovaps` (VEX, an
///   illegal instruction on CPUs without AVX) and stores 16 bytes through a
///   byte-sized stack operand; the port emits `movaps` and a 16-byte operand
///   (lib/src/asmjit/ujit/unicompiler_x86.dart `_swizzlevU8Sse2X86`).
String jitUpstreamFixups(String normalized, JitProfile profile) {
  if (profile.isA64 || profile.cpuFeatures.has(X86Feature.kSSSE3)) {
    return normalized;
  }
  if (!normalized.contains(RegExp(r'^vmovaps xmm', multiLine: true))) {
    return normalized;
  }
  // The code size differs too (VEX `vmovaps` is longer), so the size line
  // of these listings is not compared.
  return normalized
      .replaceAll(RegExp(r'^movaps byte ptr \[', multiLine: true),
          'movaps xmmword ptr [')
      .replaceAll(RegExp(r'^vmovaps xmm', multiLine: true), 'movaps xmm')
      .replaceAll(RegExp(r'^\[size \d+\]\n', multiLine: true), '');
}

/// The port's listing compared with a fixed-up upstream listing (the size
/// line is dropped where [jitUpstreamFixups] dropped it).
String jitPortForComparison(String normalized, String fixedUpstream) {
  if (fixedUpstream.contains(RegExp(r'^\[size \d+\]', multiLine: true))) {
    return normalized;
  }
  return normalized.replaceAll(RegExp(r'^\[size \d+\]\n', multiLine: true), '');
}

/// FNV-1a 64-bit hash of [s] as 16 hex digits.
String jitListingHash(String s) {
  var h = 0xcbf29ce484222325;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return BigInt.from(h).toUnsigned(64).toRadixString(16).padLeft(16, '0');
}

/// Parses `=== <signature>` blocks of a listing dump.
Map<int, String> jitListingParse(String text) {
  final out = <int, String>{};
  int? cur;
  final sb = StringBuffer();
  void flush() {
    if (cur != null) out[cur] = sb.toString();
    sb.clear();
  }

  for (final line in text.split('\n')) {
    if (line.startsWith('=== ')) {
      flush();
      cur = int.parse(line.substring(4).trim(), radix: 16);
    } else if (cur != null && line.isNotEmpty) {
      sb.writeln(line);
    }
  }
  flush();
  return out;
}

/// The tail of a pipeline_dump / pipeline_upstream_test line that holds the
/// results: the destination hash (plus the bits and cells hashes of
/// analytic fills), or `skip`, `NI`, `pending`.
String jitExecTail(String line) {
  final f = line.split(' ');
  final last = f.last;
  if (last == 'skip' || last == 'NI' || last == 'pending') return last;
  final analytic = f[4] == '3';
  return f.sublist(f.length - (analytic ? 3 : 1)).join(' ');
}
