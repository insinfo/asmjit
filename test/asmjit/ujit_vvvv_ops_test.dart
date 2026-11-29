// UniOpVVVV ops shared by the x86 and AArch64 backends, executed on the host
// and compared with a Dart reference model.
//
// The products of the float inputs are exact, so fused (FMA) and separate
// multiply + add give the same result. Each op runs with every register
// aliasing of dst and the sources and with memory src2/src3; on x86 also with
// SSE2 only, SSE4.1, AVX without FMA (on AVX2 hosts) and the host features.
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/ujit_run.dart';
import '../support/ujit_x64_code.dart';

class _Case {
  final UniOpVVVV op;
  final Uint8List a, b, c;
  final Uint8List Function(Uint8List a, Uint8List b, Uint8List c) ref;
  final int bytes;
  _Case(this.op, this.a, this.b, this.c, this.ref, [this.bytes = 16]);
}

Uint8List _u8(List<int> v) => Uint8List.fromList(v);
Uint8List _f32s(List<double> v) => Float32List.fromList(v).buffer.asUint8List();
Uint8List _f64s(List<double> v) => Float64List.fromList(v).buffer.asUint8List();
List<double> _f32(Uint8List b) =>
    Float32List.view(Uint8List.fromList(b).buffer).toList();
List<double> _f64(Uint8List b) =>
    Float64List.view(Uint8List.fromList(b).buffer).toList();

List<_Case> _cases() {
  final out = <_Case>[];
  final ia = _u8(List.generate(16, (i) => 0x31 * i + 7));
  final ib = _u8(List.generate(16, (i) => 0x5B * i + 0x81));
  final ic = _u8(List.generate(16, (i) => 0x17 * i + 0xF0));
  // Masks with whole-byte 0x00/0xFF values (pblendvb uses the byte MSB, the
  // other lowerings select bits).
  final msk = _u8([for (var i = 0; i < 16; i++) (i * 5) % 3 == 0 ? 0xFF : 0]);
  out.add(_Case(
      UniOpVVVV.blendvU8,
      ia,
      ib,
      msk,
      (a, b, m) =>
          _u8([for (var i = 0; i < 16; i++) m[i] != 0 ? b[i] : a[i]])));

  Uint8List mla(Uint8List a, Uint8List b, Uint8List c, int bytes) {
    final x = ByteData.sublistView(a), y = ByteData.sublistView(b);
    final z = ByteData.sublistView(c), out = ByteData(16);
    for (var i = 0; i < 16; i += bytes) {
      if (bytes == 2) {
        out.setUint16(
            i,
            (x.getUint16(i, Endian.little) * y.getUint16(i, Endian.little) +
                    z.getUint16(i, Endian.little)) &
                0xFFFF,
            Endian.little);
      } else {
        out.setUint32(
            i,
            (x.getUint32(i, Endian.little) * y.getUint32(i, Endian.little) +
                    z.getUint32(i, Endian.little)) &
                0xFFFFFFFF,
            Endian.little);
      }
    }
    return out.buffer.asUint8List();
  }

  out.add(_Case(UniOpVVVV.mAddU16, ia, ib, ic, (a, b, c) => mla(a, b, c, 2)));
  out.add(_Case(UniOpVVVV.mAddU32, ia, ib, ic, (a, b, c) => mla(a, b, c, 4)));

  final fa = _f32s([1.5, -2.0, 3.0, 0.25]);
  final fb = _f32s([2.0, 4.5, -1.0, 8.0]);
  final fc = _f32s([0.5, 1.0, -3.0, 2.0]);
  final da = _f64s([1.5, -2.0]);
  final db = _f64s([2.0, 4.5]);
  final dc = _f64s([0.5, -3.0]);
  for (final (name, f) in [
    ('mAdd', (double a, double b, double c) => a * b + c),
    ('mSub', (double a, double b, double c) => a * b - c),
    ('nmAdd', (double a, double b, double c) => -a * b + c),
    ('nmSub', (double a, double b, double c) => -a * b - c),
  ]) {
    for (final (suffix, f64, scalar) in [
      ('F32S', false, true),
      ('F64S', true, true),
      ('F32', false, false),
      ('F64', true, false),
    ]) {
      final op = UniOpVVVV.values.byName('$name$suffix');
      if (f64) {
        out.add(_Case(op, da, db, dc, (a, b, c) {
          final x = _f64(a), y = _f64(b), z = _f64(c);
          return _f64s([for (var i = 0; i < 2; i++) f(x[i], y[i], z[i])]);
        }, scalar ? 8 : 16));
      } else {
        out.add(_Case(op, fa, fb, fc, (a, b, c) {
          final x = _f32(a), y = _f32(b), z = _f32(c);
          return _f32s([for (var i = 0; i < 4; i++) f(x[i], y[i], z[i])]);
        }, scalar ? 4 : 16));
      }
    }
  }
  return out;
}

String _hex(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

final _host = hostIsX64 ? CpuInfo.host().features : null;

final _featureSets = <String, CpuFeatures?>{
  if (hostIsX64) ...{
    'sse2': null,
    'sse4.1': CpuFeatures()
      ..addAll(const [
        X86Feature.kSSE,
        X86Feature.kSSE2,
        X86Feature.kSSE3,
        X86Feature.kSSSE3,
        X86Feature.kSSE4_1
      ]),
    if (_host!.x86.hasAvx2)
      'avx2-nofma': CpuFeatures()
        ..addAll(const [
          X86Feature.kSSE,
          X86Feature.kSSE2,
          X86Feature.kSSE3,
          X86Feature.kSSSE3,
          X86Feature.kSSE4_1,
          X86Feature.kSSE4_2,
          X86Feature.kPOPCNT,
          X86Feature.kAVX,
          X86Feature.kAVX2
        ]),
  },
  'host': _host,
};

void main() {
  final cases = _cases();

  test('every UniOpVVVV has a case', () {
    final covered = {for (final c in cases) c.op};
    expect(UniOpVVVV.values.where((op) => !covered.contains(op)), isEmpty);
  });

  // Upstream emits `vpblendvb zmm, zmm, zmm, zmm` here (no such instruction:
  // LLVM decodes its bytes as <unknown>, AVX-512 CPUs raise SIGILL); the port
  // uses the AVX-512BW form. Checked on every host, the bytes were decoded
  // with LLVM (`objdump -d`):
  //   vmovups zmm2, [rdi]; vmovups zmm1, [rdi+0x40]; vmovups zmm0, [rdi+0x80]
  //   vpmovb2m k1, zmm0; vmovdqa32 zmm3, [rsp]
  //   vpblendmb zmm3 {k1}, zmm2, zmm1; vmovups [rdi+0xC0], zmm3
  // The destination of the merge-masked `vpblendmb` is read (RW info of the
  // `{k}` form) but never written before, so the register allocator loads it
  // from its stack slot, as upstream does for a register used before it is
  // assigned.
  test('blendvU8 at 512 bits: vpmovb2m + vpblendmb', () {
    final code = ujitX64Code((uc, p) {
      X86Mem at(int i) => X86Mem.baseDisp(p, i * 64, size: 64);
      final a = uc.newVec('a'), b = uc.newVec('b');
      final m = uc.newVec('m'), d = uc.newVec('d');
      uc.emitVM(UniOpVM.load512U32, a, at(0));
      uc.emitVM(UniOpVM.load512U32, b, at(1));
      uc.emitVM(UniOpVM.load512U32, m, at(2));
      uc.emit4v(UniOpVVVV.blendvU8, d, a, b, m);
      uc.emitMV(UniOpMV.store512U32, at(3), d);
    });
    expect(
        hexOf(code),
        contains('62F17C48101762F17C48104F0162F17C4810470262F27E4829C8'
            '62F17D486F1C2462F26D4966D962F17C48115F03'));
  });

  // 256-bit vectors (AVX2): the ops work per 128-bit lane; the high lane gets
  // rotated inputs and the expected result is the reference of each lane.
  final runs = <(String, CpuFeatures?, VecWidth)>[
    for (final fs in _featureSets.entries) (fs.key, fs.value, VecWidth.k128),
    if (_host?.x86.hasAvx2 ?? false) ...[
      ('avx2-nofma-256', _featureSets['avx2-nofma'], VecWidth.k256),
      ('host-256', _host, VecWidth.k256),
    ],
    if (hostHasUjitAvx512) ('host-512', _host, VecWidth.k512),
  ];
  for (final (fsName, features, width) in runs) {
    final lanes = switch (width) {
      VecWidth.k256 => 2,
      VecWidth.k512 => 4,
      _ => 1,
    };
    for (final layout in [
      'dst',
      'dst=src1',
      'dst=src2',
      'dst=src3',
      'src2=mem',
      'src3=mem',
    ]) {
      group('UniOpVVVV $fsName $layout', () {
        for (final c in cases) {
          test(c.op.name, () {
            // Inputs of the high lane; the blendv mask keeps 0x00/0xFF bytes.
            final hi =
                c.op == UniOpVVVV.blendvU8 ? (c.b, c.a, c.c) : (c.b, c.c, c.a);
            // Even lanes get (a, b, c), odd lanes the rotated inputs.
            final ins = [
              for (var i = 0; i < lanes; i++) i.isEven ? (c.a, c.b, c.c) : hi
            ];
            Uint8List lanesOf(
                    Uint8List Function((Uint8List, Uint8List, Uint8List)) f) =>
                Uint8List.fromList([for (final l in ins) ...f(l)]);
            final r = runUjit((cc, d, a, b, cv, m) {
              switch (layout) {
                case 'dst':
                  cc.emit4v(c.op, d, a, b, cv);
                case 'dst=src1':
                  cc.emit4v(c.op, a, a, b, cv);
                  cc.emit2v(UniOpVV.mov, d, a);
                case 'dst=src2':
                  cc.emit4v(c.op, b, a, b, cv);
                  cc.emit2v(UniOpVV.mov, d, b);
                case 'dst=src3':
                  cc.emit4v(c.op, cv, a, b, cv);
                  cc.emit2v(UniOpVV.mov, d, cv);
                case 'src2=mem':
                  // The memory slot is overwritten with `b` after `c` was
                  // loaded into its register.
                  cc.emitMV(
                      switch (width) {
                        VecWidth.k256 => UniOpMV.store256U32,
                        VecWidth.k512 => UniOpMV.store512U32,
                        _ => UniOpMV.store128U32,
                      },
                      m,
                      b);
                  cc.emit4v(c.op, d, a, m, cv);
                default:
                  cc.emit4v(c.op, d, a, b, m);
              }
            }, lanesOf((l) => l.$1), lanesOf((l) => l.$2), lanesOf((l) => l.$3),
                features: features, width: width);
            final expected = [
              for (final l in ins) ...c.ref(l.$1, l.$2, l.$3),
            ];
            final n = c.bytes < 16 ? c.bytes : r.length;
            expect(_hex(r.sublist(0, n)), _hex(expected.sublist(0, n)));
          });
        }
      }, skip: skipUnlessJitHost);
    }
  }
}
