// Listing parity of the JIT pipeline generator: the final assembly of every
// pipeline of test/data/blend2d_jit_signatures.txt compiled by the port for
// each CPU profile (x86-64 SSE2, SSE4.1, AVX2+FMA, AVX-512 without and with
// masked-op hints; AArch64) must be the one upstream Blend2D generates
// (test/data/blend2d_jit_listing_<profile>.txt, tool/gen_blend2d_jit_data.dart).
// Code is only generated, never executed, so this runs on any host.
import 'dart:io';

import 'package:test/test.dart';

import '../../support/blend2d_jit.dart';

/// Signatures whose listings differ because of a proven upstream bug the
/// port does not reproduce: `v_blendv_u8` at 512 bits, which upstream emits
/// as `vpblendvb zmm` (no EVEX form exists; the bytes are an invalid
/// instruction) and the port as `vpmovb2m` + `vpblendmb`
/// (lib/src/asmjit/ujit/unicompiler_x86.dart, doc/roteiro_novo.md). Only
/// PinLight of opaque formats uses it.
const Map<String, Set<int>> _knownDeviations = {
  'avx512': {0x00005822, 0x00009822, 0x0000D822},
  'avx512m': {0x00005822, 0x00009822, 0x0000D822},
};

class _Data {
  final Map<int, (String, int)> hashes = {};
  final Map<int, String> full = {};
}

_Data _read(String profile) {
  final d = _Data();
  int? cur;
  final sb = StringBuffer();
  void flush() {
    if (cur != null) d.full[cur] = sb.toString();
    sb.clear();
  }

  for (final line
      in File('test/data/blend2d_jit_listing_$profile.txt').readAsLinesSync()) {
    if (line.startsWith('#')) continue;
    if (line.startsWith('=== ')) {
      flush();
      cur = int.parse(line.substring(4), radix: 16);
    } else if (cur != null) {
      sb.writeln(line);
    } else {
      final p = line.split(' ');
      d.hashes[int.parse(p[0], radix: 16)] = (p[1], int.parse(p[2]));
    }
  }
  flush();
  return d;
}

String _hex(int s) => s.toRadixString(16).toUpperCase().padLeft(8, '0');

void main() {
  for (final profile in jitProfiles) {
    test('${profile.name} listings', () {
      final data = _read(profile.name);
      expect(data.hashes.length, jitListingSignatures().length);
      final failures = <String>[];
      var same = 0;
      for (final e in data.hashes.entries) {
        final sig = e.key;
        final norm = jitListingNormalize(jitPipelineListing(sig, profile));
        final fixed = e.value.$1;
        // The size line is not part of upstream listings fixed up by
        // jitUpstreamFixups().
        final full = data.full[sig];
        var port = norm;
        if (full != null) port = jitPortForComparison(norm, full);
        var hash = jitListingHash(port);
        if (hash != fixed) {
          // Listings fixed up without their size line (SSE2 swizzlev).
          final noSize = jitPortForComparison(norm, '');
          if (jitListingHash(noSize) == fixed) hash = fixed;
        }
        final deviation =
            _knownDeviations[profile.name]?.contains(sig) ?? false;
        if (deviation) {
          if (hash == fixed || !norm.contains('vpblendmb')) {
            failures.add('${_hex(sig)}: known deviation not seen');
          }
          continue;
        }
        if (hash == fixed) {
          same++;
          continue;
        }
        var msg = '${_hex(sig)}: hash $hash, upstream $fixed '
            '(${'\n'.allMatches(norm).length} vs ${e.value.$2} lines)';
        if (full != null) {
          final a = full.split('\n'), b = port.split('\n');
          var i = 0;
          while (i < a.length && i < b.length && a[i] == b[i]) {
            i++;
          }
          msg += '\n  line ${i + 1}: upstream `${i < a.length ? a[i] : ''}`'
              ' port `${i < b.length ? b[i] : ''}`';
        }
        failures.add(msg);
      }
      expect(failures, isEmpty,
          reason: '${failures.length} listings differ:\n'
              '${failures.take(20).join('\n')}');
      expect(same + (_knownDeviations[profile.name]?.length ?? 0),
          data.hashes.length);
    });
  }
}
