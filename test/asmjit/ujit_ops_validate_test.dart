// Every UJIT vector op compiled for x86-64 with forced CPU features (SSE2 up
// to AVX-512) at 128, 256 and 512 bits, in several operand layouts, with both
// validations of upstream's JIT context (kValidateAssembler and
// kValidateIntermediate). Nothing is executed, so the AVX2 and AVX-512 code
// is validated on any host (no local machine has AVX-512; on the CI runners
// that have it, an invalid instruction would only show up as a SIGILL or as
// a validation error in the execution tests).
//
// An op that the UniCompiler does not lower for a feature set or width
// (UnsupportedError and similar) is not a failure here; the ops tests check
// which ops exist. A validation error (AsmJitException) is.
import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

import '../support/ujit_x64_code.dart';

CpuFeatures _features(List<int> ids) => CpuFeatures()..addAll(ids);

final _sse2 = _features(const [X86Feature.kSSE, X86Feature.kSSE2]);
final _sse41 = _features(const [
  X86Feature.kSSE,
  X86Feature.kSSE2,
  X86Feature.kSSE3,
  X86Feature.kSSSE3,
  X86Feature.kSSE4_1,
  X86Feature.kSSE4_2,
  X86Feature.kPOPCNT,
]);
final _avx = CpuFeatures.from(_sse41)..add(X86Feature.kAVX);
final _avx2 = CpuFeatures.from(_avx)
  ..addAll(const [
    X86Feature.kAVX2,
    X86Feature.kFMA,
    X86Feature.kF16C,
    X86Feature.kBMI,
    X86Feature.kBMI2,
    X86Feature.kLZCNT,
  ]);

/// Feature sets and the widths they are compiled at.
final _profiles = <(String, CpuFeatures, List<VecWidth>)>[
  ('SSE2', _sse2, [VecWidth.k128]),
  ('SSE4.1', _sse41, [VecWidth.k128]),
  ('AVX', _avx, [VecWidth.k128]),
  ('AVX2+FMA', _avx2, [VecWidth.k128, VecWidth.k256]),
  (
    'AVX-512',
    kUjitAvx512Features,
    [VecWidth.k128, VecWidth.k256, VecWidth.k512]
  ),
];

/// Compiles [emit]; returns the validation error, or null when the code is
/// valid or the op is not lowered for these features.
String? _check(CpuFeatures f, VecWidth w, UjitX64Emit emit) {
  try {
    ujitX64Compile(emit, features: f, width: w);
    return null;
  } on AsmJitException catch (e) {
    return e.message;
  } on UnsupportedError {
    return null;
  } on ArgumentError {
    return null;
  }
}

/// Ops whose operands must be wider than [w] or 128 bits (upstream uses
/// them only so; at other widths upstream emits the same invalid
/// instructions): inserting 128/256-bit parts, 4x64-bit swizzles, and the
/// `loadInsertF32x2/F64` loads that, unlike the other loadInsert ops, do not
/// take the XMM part of the destination upstream.
bool _excluded(Enum op, VecWidth w) {
  final n = op.name;
  if (n.startsWith('insertV128')) return w == VecWidth.k128;
  if (n.startsWith('insertV256')) return w != VecWidth.k512;
  if (n == 'swizzleF64x4' || n == 'swizzleU64x4') return w == VecWidth.k128;
  if (n == 'loadInsertF32x2' || n == 'loadInsertF64') {
    return w != VecWidth.k128;
  }
  return false;
}

void _group<T extends Enum>(String name, List<T> ops,
    List<(String, void Function(UniCompiler, X86Gp, T))> layouts) {
  group(name, () {
    for (final (pname, f, widths) in _profiles) {
      for (final w in widths) {
        test('$pname ${w.name}', () {
          final errors = <String>[];
          for (final op in ops) {
            if (_excluded(op, w)) continue;
            for (final (lname, emit) in layouts) {
              final err = _check(f, w, (uc, p) => emit(uc, p, op));
              if (err != null) errors.add('${op.name} ($lname): $err');
            }
          }
          expect(errors, isEmpty, reason: errors.join('\n'));
        });
      }
    }
  });
}

X86Mem _m(X86Gp p, [int off = 0]) => X86Mem.baseDisp(p, off);

void main() {
  _group<UniOpVV>('UniOpVV', UniOpVV.values, [
    ('dst', (uc, p, op) => uc.emit2v(op, uc.newVec('d'), uc.newVec('a'))),
    (
      'dst=src',
      (uc, p, op) {
        final a = uc.newVec('a');
        uc.emit2v(op, a, a);
      }
    ),
    ('src=mem', (uc, p, op) => uc.emit2v(op, uc.newVec('d'), _m(p))),
  ]);

  _group<UniOpVVI>('UniOpVVI', UniOpVVI.values, [
    ('dst', (uc, p, op) => uc.emit2vi(op, uc.newVec('d'), uc.newVec('a'), 1)),
    (
      'dst=src',
      (uc, p, op) {
        final a = uc.newVec('a');
        uc.emit2vi(op, a, a, 1);
      }
    ),
    ('src=mem', (uc, p, op) => uc.emit2vi(op, uc.newVec('d'), _m(p), 1)),
  ]);

  _group<UniOpVVV>('UniOpVVV', UniOpVVV.values, [
    (
      'dst',
      (uc, p, op) =>
          uc.emit3v(op, uc.newVec('d'), uc.newVec('a'), uc.newVec('b'))
    ),
    (
      'dst=a',
      (uc, p, op) {
        final a = uc.newVec('a');
        uc.emit3v(op, a, a, uc.newVec('b'));
      }
    ),
    (
      'dst=b',
      (uc, p, op) {
        final b = uc.newVec('b');
        uc.emit3v(op, b, uc.newVec('a'), b);
      }
    ),
    (
      'b=mem',
      (uc, p, op) => uc.emit3v(op, uc.newVec('d'), uc.newVec('a'), _m(p))
    ),
  ]);

  _group<UniOpVVVI>('UniOpVVVI', UniOpVVVI.values, [
    (
      'dst',
      (uc, p, op) =>
          uc.emit3vi(op, uc.newVec('d'), uc.newVec('a'), uc.newVec('b'), 1)
    ),
    (
      'dst=b',
      (uc, p, op) {
        final b = uc.newVec('b');
        uc.emit3vi(op, b, uc.newVec('a'), b, 1);
      }
    ),
    (
      'b=mem',
      (uc, p, op) => uc.emit3vi(op, uc.newVec('d'), uc.newVec('a'), _m(p), 1)
    ),
  ]);

  _group<UniOpVVVV>('UniOpVVVV', UniOpVVVV.values, [
    (
      'dst',
      (uc, p, op) => uc.emit4v(
          op, uc.newVec('d'), uc.newVec('a'), uc.newVec('b'), uc.newVec('c'))
    ),
    (
      'dst=a',
      (uc, p, op) {
        final a = uc.newVec('a');
        uc.emit4v(op, a, a, uc.newVec('b'), uc.newVec('c'));
      }
    ),
    (
      'dst=c',
      (uc, p, op) {
        final c = uc.newVec('c');
        uc.emit4v(op, c, uc.newVec('a'), uc.newVec('b'), c);
      }
    ),
    (
      'c=mem',
      (uc, p, op) =>
          uc.emit4v(op, uc.newVec('d'), uc.newVec('a'), uc.newVec('b'), _m(p))
    ),
  ]);

  _group<UniOpVM>('UniOpVM', UniOpVM.values, [
    ('load', (uc, p, op) => uc.emitVM(op, uc.newVec('d'), _m(p, 8))),
  ]);

  _group<UniOpMV>('UniOpMV', UniOpMV.values, [
    ('store', (uc, p, op) => uc.emitMV(op, _m(p, 8), uc.newVec('s'))),
  ]);
}
