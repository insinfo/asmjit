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
/// take the XMM part of the destination upstream; and the [layout]s of
/// `permuteU64` that upstream's register allocator makes invalid.
bool _excluded(Enum op, VecWidth w, String layout) {
  final n = op.name;
  if (n.startsWith('insertV128')) return w == VecWidth.k128;
  if (n.startsWith('insertV256')) return w != VecWidth.k512;
  if (n == 'swizzleF64x4' || n == 'swizzleU64x4') return w == VecWidth.k128;
  if (n == 'loadInsertF32x2' || n == 'loadInsertF64') {
    return w != VecWidth.k128;
  }
  // VPERMD/VPERMQ have no 128-bit form.
  if (n == 'permuteU32') return w == VecWidth.k128;
  // The register allocator gives an uninitialized `a` of VPERMQ its stack
  // slot as a memory operand in the middle position (`vpermq ymm0,
  // ymmword ptr [rsp], ymm1`), which only the `vpermq ymm, ymm/m256, imm8`
  // form allows: upstream does the same (see the `permuteU64` test below).
  if (n == 'permuteU64') {
    return w == VecWidth.k128 || layout == 'dst' || layout == 'dst=a';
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
            for (final (lname, emit) in layouts) {
              if (_excluded(op, w, lname)) continue;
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

/// `new_vec_array(arr, 2, uc.vec_width(), name)`.
VecArray _arr(UniCompiler uc, String name) {
  final out = VecArray();
  uc.newVecArray(out, 2, uc.vecWidth, name);
  return out;
}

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
    (
      'aligned',
      (uc, p, op) =>
          uc.emitVM(op, uc.newVec('d'), _m(p, 64), alignment: Alignment.natural)
    ),
    (
      'index',
      (uc, p, op) => uc.emitVM(op, uc.newVec('d'), _mi(uc, p, 8)),
    ),
    for (final idx in [1, 2, 3])
      (
        'idx=$idx',
        (uc, p, op) {
          if (!op.name.startsWith('loadInsert')) return;
          uc.emitVM(op, uc.newVec('d'), _m(p, 8), idx: idx);
        }
      ),
    (
      'OpArray',
      (uc, p, op) =>
          uc.emitVM(op, _arr(uc, 'd'), _m(p, 8), alignment: Alignment.natural)
    ),
  ]);

  _group<UniOpMV>('UniOpMV', UniOpMV.values, [
    ('store', (uc, p, op) => uc.emitMV(op, _m(p, 8), uc.newVec('s'))),
    (
      'aligned',
      (uc, p, op) =>
          uc.emitMV(op, _m(p, 64), uc.newVec('s'), alignment: Alignment.natural)
    ),
    ('index', (uc, p, op) => uc.emitMV(op, _mi(uc, p, 8), uc.newVec('s'))),
    for (final idx in [1, 2, 3])
      (
        'idx=$idx',
        (uc, p, op) {
          if (!op.name.startsWith('storeExtract')) return;
          if (op == UniOpMV.storeExtractU64 && idx > 1) return;
          uc.emitMV(op, _m(p, 8), uc.newVec('s'), idx: idx);
        }
      ),
    (
      'OpArray',
      (uc, p, op) =>
          uc.emitMV(op, _m(p, 8), _arr(uc, 's'), alignment: Alignment.natural)
    ),
  ]);

  _group<UniOpVR>('UniOpVR', UniOpVR.values, [
    for (final idx in [0, 1, 2, 3])
      for (final bits in [32, 64])
        (
          'idx=$idx gp$bits',
          (uc, p, op) {
            final n = op.name;
            final maxIdx = n.endsWith('U8')
                ? 15
                : n.endsWith('U16')
                    ? 7
                    : n.endsWith('U32')
                        ? 3
                        : n.endsWith('U64')
                            ? 1
                            : 0;
            if (idx > maxIdx) return;
            // 64-bit elements need a 64-bit GP register (as upstream).
            if (n.endsWith('U64') && bits == 32) return;
            final gp = bits == 64 ? uc.newGp64('g') : uc.newGp32('g');
            final v = uc.newVec('v');
            if (n.startsWith('extract') ||
                n.startsWith('cvtTrunc') ||
                n.startsWith('cvtRound')) {
              uc.emit2vs(op, gp, v, idx);
            } else if (n == 'mov' || n.startsWith('movU')) {
              uc.emit2vs(op, gp, v, idx);
              uc.emit2vs(op, v, gp, idx);
            } else {
              uc.emit2vs(op, v, gp, idx);
            }
          }
        ),
    (
      'mem',
      (uc, p, op) {
        final n = op.name;
        if (n.startsWith('cvtInt')) {
          uc.emit2vs(op, uc.newVec('v'), _m(p, 8));
        } else if (n.startsWith('cvtTrunc') || n.startsWith('cvtRound')) {
          uc.emit2vs(op, uc.newGp64('g'), _m(p, 8));
        }
      }
    ),
  ]);

  _gpGroup();

  // Upstream behaviour (tool/upstream_repro/ujit_permute_u64.cpp, upstream
  // built and run with both validations): the x86 RW info lets operand 1 of
  // VPERMQ be memory (the `vpermq ymm, ymm/m256, imm8` form), so the
  // register allocator uses the stack slot of an uninitialized `a` there,
  // and the three-operand form fails with kInvalidInstruction in upstream
  // too. With an initialized `a` the code is valid.
  group('permuteU64 (upstream behaviour)', () {
    for (final (w, reg, mem) in [
      (VecWidth.k256, 'ymm', 'ymmword'),
      (VecWidth.k512, 'zmm', 'zmmword'),
    ]) {
      test('uninitialized a ${w.name}', () {
        for (final dstIsA in [false, true]) {
          expect(
              _check(kUjitAvx512Features, w, (uc, p) {
                final a = uc.newVec('a');
                uc.emit3v(UniOpVVV.permuteU64, dstIsA ? a : uc.newVec('d'), a,
                    uc.newVec('b'));
              }),
              'InvalidInstruction: vpermq ${reg}0, $mem ptr [rsp], ${reg}1');
        }
      });

      test('initialized a ${w.name}', () {
        expect(
            _check(kUjitAvx512Features, w, (uc, p) {
              final a = uc.newVec('a');
              final b = uc.newVec('b');
              uc.emitVM(UniOpVM.loadNU32, a, _m(p));
              uc.emitVM(UniOpVM.loadNU32, b, _m(p, 64));
              uc.emit3v(UniOpVVV.permuteU64, a, a, b);
              uc.emitMV(UniOpMV.storeNU32, _m(p), a);
            }),
            isNull);
      });
    }
  });
}

/// `[p + i * 8 + disp]` with a fresh index register.
X86Mem _mi(UniCompiler uc, X86Gp p, int disp) =>
    X86Mem.baseIndexScale(p, uc.newGp64('i'), 8, disp: disp);

/// The general purpose operations (`emit_2i`, `emit_3i`, `emit_rm`,
/// `emit_mr`, `emit_m`, `emit_cmov`, `emit_select`, `emit_j_if` and the GP
/// helpers) with register, memory and immediate operands, with the baseline
/// and the BMI/BMI2/LZCNT/MOVBE features.
void _gpGroup() {
  final profiles = <(String, CpuFeatures)>[
    ('SSE2', _sse2),
    ('AVX2+BMI2', CpuFeatures.from(_avx2)..add(X86Feature.kMOVBE)),
  ];
  final emits = <(String, void Function(UniCompiler, X86Gp))>[];
  for (final bits in [32, 64]) {
    BaseReg gp(UniCompiler uc, String n) =>
        bits == 64 ? uc.newGp64(n) : uc.newGp32(n);
    for (final op in UniOpRR.values) {
      emits.add((
        '${op.name} r$bits',
        (uc, p) => uc.emit2i(op, gp(uc, 'd'), gp(uc, 's'))
      ));
      emits.add((
        '${op.name} m$bits',
        (uc, p) => uc.emit2i(op, gp(uc, 'd'), _m(p, 8))
      ));
    }
    for (final op in UniOpRRR.values) {
      for (final b in [
        if (op.index < UniOpRRR.sll.index || op.index > UniOpRRR.ror.index)
          const Imm(4096),
        const Imm(0),
        const Imm(1),
        const Imm(7),
        const Imm(-1)
      ]) {
        emits.add((
          '${op.name} r$bits,imm${b.value}',
          (uc, p) => uc.emit3i(op, gp(uc, 'd'), gp(uc, 'a'), b)
        ));
        emits.add((
          '${op.name} m$bits,imm${b.value}',
          (uc, p) => uc.emit3i(op, gp(uc, 'd'), _m(p, 8), b)
        ));
      }
      emits.add((
        '${op.name} r$bits,r',
        (uc, p) => uc.emit3i(op, gp(uc, 'd'), gp(uc, 'a'), gp(uc, 'b'))
      ));
      emits.add((
        '${op.name} r$bits,m',
        (uc, p) => uc.emit3i(op, gp(uc, 'd'), gp(uc, 'a'), _m(p, 8))
      ));
      emits.add((
        '${op.name} m$bits,r',
        (uc, p) => uc.emit3i(op, gp(uc, 'd'), _m(p, 8), gp(uc, 'b'))
      ));
      emits.add((
        '${op.name} dst=a',
        (uc, p) {
          final a = gp(uc, 'a');
          uc.emit3i(op, a, a, gp(uc, 'b'));
        }
      ));
      emits.add((
        '${op.name} dst=b',
        (uc, p) {
          final b = gp(uc, 'b');
          uc.emit3i(op, b, gp(uc, 'a'), b);
        }
      ));
    }
  }
  for (final op in UniOpRM.values) {
    emits.add((
      '${op.name} r64',
      (uc, p) => uc.emitRM(op, uc.newGp64('d'), _mi(uc, p, 8))
    ));
    if (op != UniOpRM.loadI64 && op != UniOpRM.loadU64) {
      emits.add((
        '${op.name} r32',
        (uc, p) => uc.emitRM(op, uc.newGp32('d'), _m(p, 8))
      ));
    }
  }
  for (final op in UniOpMR.values) {
    emits.add((
      '${op.name} r64',
      (uc, p) => uc.emitMR(op, _mi(uc, p, 8), uc.newGp64('s'))
    ));
  }
  for (final op in UniOpM.values) {
    emits.add(('${op.name}', (uc, p) => uc.emitM(op, _mi(uc, p, 8))));
  }
  final conds = <(String, UniCondition Function(Operand, Operand))>[
    ('and_z', UniCondition.and_z),
    ('add_c', UniCondition.add_c),
    ('sub_ugt', UniCondition.sub_ugt),
    ('shr_nz', UniCondition.shr_nz),
    ('scmp_lt', UniCondition.scmp_lt),
    ('ucmp_ge', UniCondition.ucmp_ge),
    ('test_nz', UniCondition.test_nz),
    ('bt_z', UniCondition.bt_z),
  ];
  for (final (name, cond) in conds) {
    for (final b in [const Imm(3), null]) {
      final bn = b == null ? 'r' : 'imm';
      emits.add((
        'cmov $name $bn',
        (uc, p) {
          final a = uc.newGp64('a');
          uc.emitCmov(uc.newGp64('d'), _m(p, 8), cond(a, b ?? uc.newGp64('b')));
        }
      ));
      emits.add((
        'select $name $bn',
        (uc, p) {
          final a = uc.newGp64('a');
          uc.emitSelect(uc.newGp64('d'), uc.newGp64('x'), const Imm(5),
              cond(a, b ?? uc.newGp64('b')));
        }
      ));
      emits.add((
        'jif $name $bn',
        (uc, p) {
          final l = uc.newLabel();
          uc.emitJIf(l, cond(uc.newGp64('a'), b ?? uc.newGp64('b')));
          uc.bind(l);
        }
      ));
    }
  }
  emits.addAll([
    (
      'addsU8',
      (uc, p) => uc.addsU8(uc.newGp32('d'), uc.newGp32('a'), uc.newGp32('b'))
    ),
    ('invU8', (uc, p) => uc.invU8(uc.newGp32('d'), uc.newGp32('a'))),
    ('div255U32', (uc, p) => uc.div255U32(uc.newGp32('d'), uc.newGp32('a'))),
    ('mul257Hu16', (uc, p) => uc.mul257Hu16(uc.newGp32('d'), uc.newGp32('a'))),
    for (final b in [1, 2, 3, 4, 8])
      (
        'addScaled $b',
        (uc, p) => uc.addScaled(uc.newGp64('d'), uc.newGp64('a'), b)
      ),
    for (final s in [1, 2, 3, 5, 8])
      (
        'addExt $s',
        (uc, p) =>
            uc.addExt(uc.newGp64('d'), uc.newGp64('a'), uc.newGp64('i'), s, 16)
      ),
    ('lea', (uc, p) => uc.lea(uc.newGp32('d'), _mi(uc, p, 4))),
  ]);

  group('GP', () {
    for (final (pname, f) in profiles) {
      test(pname, () {
        final errors = <String>[];
        for (final (name, emit) in emits) {
          final err = _check(f, VecWidth.k128, emit);
          if (err != null) errors.add('$name: $err');
        }
        expect(errors, isEmpty, reason: errors.join('\n'));
      });
    }
  });
}
