// 256-bit UniCompiler broadcasts with AVX but without AVX2 (the vector width
// forced to 256 bits; upstream's `max_vec_width_from_cpu_features()`
// requires AVX2 for it).
//
// Deviation from upstream (a proven upstream bug,
// tool/upstream_repro/ujit_avx_broadcast.cpp): upstream completes the
// broadcasts from GP and XMM registers, and the 8/16-bit ones from memory,
// with `vinsertf128 ymm, ymm, xmm, 0`, which leaves the upper 16 bytes 0.
// The port inserts the low half into lane 1.
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/ujit_run.dart';
import '../support/ujit_x64_code.dart';

/// AVX without AVX2.
final _avx = CpuFeatures()
  ..addAll(const [
    X86Feature.kSSE,
    X86Feature.kSSE2,
    X86Feature.kSSE3,
    X86Feature.kSSSE3,
    X86Feature.kSSE4_1,
    X86Feature.kSSE4_2,
    X86Feature.kPOPCNT,
    X86Feature.kAVX,
  ]);

/// Element size in bytes of the broadcasts.
const _ops = {
  UniOpVV.broadcastU8: 1,
  UniOpVV.broadcastU16: 2,
  UniOpVV.broadcastU32: 4,
  UniOpVV.broadcastU64: 8,
  UniOpVV.broadcastF32: 4,
  UniOpVV.broadcastF64: 8,
};

enum _Src { mem, gp, xmm }

void _emit(
    UniCompiler uc, UniOpVV op, _Src src, BaseReg d, BaseReg a, BaseMem mem) {
  switch (src) {
    case _Src.mem:
      uc.emit2v(op, d, mem);
    case _Src.gp:
      final g = uc.newGp64('g');
      if (op == UniOpVV.broadcastU8Z) {
        uc.loadU8((g as X86Gp).as32, mem);
      } else {
        uc.loadU64(g, mem);
      }
      uc.emit2v(op, d, g);
    case _Src.xmm:
      uc.emit2v(op, d, X86Xmm(a.id));
  }
}

void main() {
  final hasAvx = hostIsX64 && hostX86Features.hasAvx;

  group('AVX 256-bit broadcast (deviation)', () {
    for (final MapEntry(key: op, value: size) in _ops.entries) {
      for (final src in _Src.values) {
        test('${op.name} from ${src.name} listing', () {
          final (_, cc) = ujitX64Compile((uc, p) {
            final d = uc.newVec('d');
            final a = uc.newVec('a');
            uc.emitVM(UniOpVM.load256U32, a, X86Mem.baseDisp(p, 0));
            _emit(uc, op, src, d, a, X86Mem.baseDisp(p, 32));
            uc.emitMV(UniOpMV.store256U32, X86Mem.baseDisp(p, 64), d);
          }, features: _avx, width: VecWidth.k256);
          final inserts = <String>[];
          for (BaseNode? n = cc.nodes.first; n != null; n = n.next) {
            if (n is InstNode && n.instId == X86InstId.kVinsertf128) {
              final sb = StringBuffer();
              Formatter.formatNode(sb, FormatOptions(), cc, n);
              inserts.add('$sb');
            }
          }
          // Only memory broadcasts of 32/64-bit elements use
          // VBROADCASTSS/SD.
          final viaInsert = src != _Src.mem || size <= 2;
          expect(inserts, hasLength(viaInsert ? 1 : 0));
          for (final i in inserts) {
            expect(i, matches(r'^vinsertf128 ymm\d+, ymm\d+, xmm\d+, 1$'));
          }
        });

        test('${op.name} from ${src.name}', () {
          final a = Uint8List.fromList(List.generate(32, (i) => 0x40 + i));
          final c = Uint8List.fromList(List.generate(32, (i) => 0x10 + i));
          final out = runUjit((uc, d, va, vb, vc, mem) {
            _emit(uc, op, src, d, va, mem);
          }, a, Uint8List(32), c, features: _avx, width: VecWidth.k256);
          final from = src == _Src.xmm ? a : c;
          expect(out, [for (var i = 0; i < 32; i++) from[i % size]]);
        }, skip: hasAvx ? false : 'requires an x86-64 host with AVX');
      }
    }

    test('broadcastU8Z from gp', () {
      final c = Uint8List(32)..[0] = 0x5A;
      final out = runUjit((uc, d, va, vb, vc, mem) {
        _emit(uc, UniOpVV.broadcastU8Z, _Src.gp, d, va, mem);
      }, Uint8List(32), Uint8List(32), c, features: _avx, width: VecWidth.k256);
      expect(out, List.filled(32, 0x5A));
    }, skip: hasAvx ? false : 'requires an x86-64 host with AVX');
  });
}
