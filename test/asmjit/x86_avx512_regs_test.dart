// Register allocation with 32 vector registers on x86-64: a function with
// AVX-512 enabled (`FuncFrame::set_avx512_enabled()`, set by the
// UniCompiler when it has AVX-512) allocates XMM/YMM/ZMM0-31, as upstream
// `X86RAPass::on_init()`. Registers 16-31 exist only with EVEX encodings:
// instructions without an EVEX form keep their operands in 0-15 and VEX
// instructions that can be transformed become EVEX (upstream `rewrite()`).
//
// The encoding tests build x86-64 code with forced CPU features and run on
// every host; the execution tests run under high register pressure and
// compare with a reference model (the AVX-512 ones only on hosts with
// AVX-512 F/CD/BW/DQ/VL, the others also with 16 registers and spills).
import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart' hide calloc, free;
import 'package:ffi/ffi.dart' as pkgffi;
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/ujit_x64_code.dart';

typedef _FnNative = Void Function(Pointer<Uint8>);
typedef _FnDart = void Function(Pointer<Uint8>);

final _avx2Features = CpuFeatures()
  ..addAll(const [
    X86Feature.kSSE,
    X86Feature.kSSE2,
    X86Feature.kSSE3,
    X86Feature.kSSSE3,
    X86Feature.kSSE4_1,
    X86Feature.kSSE4_2,
    X86Feature.kPOPCNT,
    X86Feature.kAVX,
    X86Feature.kAVX2,
    X86Feature.kFMA
  ]);

/// Vector register operands (not memory) of [node].
Iterable<BaseReg> _vecRegs(InstNode node) => node.operands
    .whereType<BaseReg>()
    .where((r) => r.isPhysical && r.group == RegGroup.vec);

/// Instructions that use a vector register above 15.
List<InstNode> _highVecInsts(X86Compiler cc) => [
      for (final n in cc.nodes.nodes)
        if (n is InstNode && _vecRegs(n).any((r) => r.id >= 16)) n
    ];

int _maxVecId(X86Compiler cc) {
  var maxId = -1;
  for (final n in cc.nodes.nodes) {
    if (n is! InstNode) continue;
    for (final r in _vecRegs(n)) {
      if (r.id > maxId) maxId = r.id;
    }
  }
  return maxId;
}

String _name(int instId) => kX86InstDb[instId].name;

/// Every instruction with a register above 15 has an EVEX form.
void _expectEvexEncodable(X86Compiler cc) {
  for (final n in _highVecInsts(cc)) {
    expect(kX86InstDb[n.instId].dbFlags & X86InstDbFlags.kEvex, isNot(0),
        reason: '${_name(n.instId)} ${n.operands} has no EVEX form');
  }
}

/// Vector registers saved by the prolog (upstream `emit_prolog()`: the GP
/// pushes and stack adjustment followed by the vector stores to
/// `[rsp + extra_reg_save_offset + x]`), with the store instruction.
Map<int, int> _savedVecRegs(X86Compiler cc) {
  final saved = <int, int>{};
  var node = cc.nodes.nodes.firstWhere((n) => n is FuncNode).next;
  while (node != null) {
    if (node is InstNode) {
      final ops = node.operands;
      final isVecStore = ops.length == 2 &&
          ops[0] is X86Mem &&
          (ops[0] as X86Mem).base?.id == X86RegId.rsp.index &&
          ops[1] is BaseReg &&
          (ops[1] as BaseReg).group == RegGroup.vec;
      final isGpFrameInst = ops.isNotEmpty &&
          ops.every((o) =>
              o is Imm ||
              (o is BaseReg && o.group == RegGroup.gp) ||
              (o is X86Mem && o.base?.id == X86RegId.rsp.index));
      if (isVecStore) {
        saved[(ops[1] as BaseReg).id] = node.instId;
      } else if (!isGpFrameInst || saved.isNotEmpty) {
        break;
      }
    }
    node = node.next;
  }
  return saved;
}

// ---------------------------------------------------------------------------
// UniCompiler: 28 vectors live at once.
// ---------------------------------------------------------------------------

const _k = 28;

int _bytesOf(VecWidth w) => switch (w) {
      VecWidth.k256 => 32,
      VecWidth.k512 => 64,
      _ => 16,
    };

/// Loads `_k` vectors from `p`, adds each to the next one (all live), blends
/// four of them at 128/256 bits (VPBLENDVB has no EVEX form, so they must
/// get registers 0-15) and stores them back.
void _emitPressure(UniCompiler uc, X86Gp p, VecWidth width) {
  final n = _bytesOf(width);
  final load = switch (width) {
    VecWidth.k256 => UniOpVM.load256U32,
    VecWidth.k512 => UniOpVM.load512U32,
    _ => UniOpVM.load128U32,
  };
  final store = switch (width) {
    VecWidth.k256 => UniOpMV.store256U32,
    VecWidth.k512 => UniOpMV.store512U32,
    _ => UniOpMV.store128U32,
  };
  X86Mem at(int i) => X86Mem.baseDisp(p, i * n, size: n);
  final v = [for (var i = 0; i < _k; i++) uc.newVec('v$i')];
  for (var i = 0; i < _k; i++) {
    uc.emitVM(load, v[i], at(i));
  }
  for (var i = 0; i < _k; i++) {
    uc.emit3v(UniOpVVV.addU32, v[i], v[i], v[(i + 1) % _k]);
  }
  uc.emit4v(UniOpVVVV.blendvU8, v[20], v[21], v[22], v[23]);
  for (var i = 0; i < _k; i++) {
    uc.emitMV(store, at(i), v[i]);
  }
}

/// Inputs of [_emitPressure]: vector 23 (the blend mask) has 0x00/0xFF
/// bytes and vector 24 is zero, so the mask is still whole bytes when the
/// blend runs (every lowering then agrees).
Uint8List _pressureInput(int n) {
  final out = Uint8List(_k * n);
  var seed = 0x2545F491;
  for (var i = 0; i < out.length; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
    out[i] = seed >> 16;
  }
  for (var j = 0; j < n; j++) {
    out[23 * n + j] = (j * 7) % 3 == 0 ? 0xFF : 0x00;
    out[24 * n + j] = 0;
  }
  return out;
}

Uint8List _pressureModel(Uint8List input, int n) {
  final v = [
    for (var i = 0; i < _k; i++)
      Uint32List.fromList(Uint32List.view(
          Uint8List.fromList(input.sublist(i * n, (i + 1) * n)).buffer))
  ];
  for (var i = 0; i < _k; i++) {
    final b = v[(i + 1) % _k];
    for (var l = 0; l < v[i].length; l++) {
      v[i][l] = (v[i][l] + b[l]) & 0xFFFFFFFF;
    }
  }
  final a = v[21].buffer.asUint8List(), b = v[22].buffer.asUint8List();
  final m = v[23].buffer.asUint8List(), d = v[20].buffer.asUint8List();
  for (var j = 0; j < n; j++) {
    d[j] = (m[j] & 0x80) != 0 ? b[j] : a[j];
  }
  return Uint8List.fromList([for (final x in v) ...x.buffer.asUint8List()]);
}

Uint8List _runPressure(CpuFeatures? features, VecWidth width) {
  final n = _bytesOf(width);
  final rt = JitRuntime();
  try {
    final code = CodeHolder(env: rt.environment);
    final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
    final uc = UniCompiler(cc, features: features)..initVecWidth(width);
    uc.addFunc(
        FuncSignature.build([TypeId.intPtr], TypeId.void_, CallConvId.cdecl));
    final p = uc.newGpPtr('p') as X86Gp;
    uc.setArg(0, p);
    _emitPressure(uc, p, width);
    uc.ret();
    uc.endFunc();
    cc.finalize();
    cc.serializeToAssembler(X86Assembler(code));
    final fn = rt.add(code);
    final input = _pressureInput(n);
    final raw = pkgffi.calloc<Uint8>(input.length + n);
    try {
      final buf = Pointer<Uint8>.fromAddress((raw.address + n - 1) & ~(n - 1));
      buf.asTypedList(input.length).setAll(0, input);
      fn.pointer.cast<NativeFunction<_FnNative>>().asFunction<_FnDart>()(buf);
      return Uint8List.fromList(buf.asTypedList(input.length));
    } finally {
      pkgffi.calloc.free(raw);
    }
  } finally {
    rt.dispose();
  }
}

// ---------------------------------------------------------------------------
// X86Compiler: 30 YMM registers live at once.
// ---------------------------------------------------------------------------

const _kc = 30;

/// `void f(uint8_t* p)` on 30 YMM vectors at `p` (all live): VMOVDQU and
/// VPAND (VEX, transformable to EVEX), VPADDD (EVEX), VPBLENDVB and
/// VPMOVMSKB (VEX only); the mask of vector 5 is stored after the vectors.
void _emitCompilerPressure(X86Compiler cc, {required bool avx512}) {
  final f = cc.addFunc(FuncSignature.build([TypeId.intPtr], TypeId.void_));
  if (avx512) {
    // AVX-512 implies AVX (upstream `EmitHelper::reset()`).
    f.frame.setAvx512Enabled();
  } else {
    f.frame.setAvxEnabled();
  }
  final p = cc.newGpPtr('p');
  f.setArg(0, 0, p);
  X86Mem at(int i) => X86Mem.baseDisp(p, i * 32, size: 32);
  final v = [for (var i = 0; i < _kc; i++) cc.newYmm('v$i')];
  for (var i = 0; i < _kc; i++) {
    cc.inst(X86InstId.kVmovdqu, [v[i], at(i)]);
  }
  for (var i = 0; i < _kc; i++) {
    cc.inst(X86InstId.kVpaddd, [v[i], v[i], v[(i + 1) % _kc]]);
  }
  for (var i = 0; i < _kc; i += 2) {
    cc.inst(X86InstId.kVpand, [v[i], v[i], v[(i + 3) % _kc]]);
  }
  cc.inst(X86InstId.kVpblendvb, [v[1], v[1], v[2], v[3]]);
  final mask = cc.newGp32('mask');
  cc.inst(X86InstId.kVpmovmskb, [mask, v[5]]);
  cc.inst(X86InstId.kMov, [X86Mem.baseDisp(p, _kc * 32, size: 4), mask]);
  for (var i = 0; i < _kc; i++) {
    cc.inst(X86InstId.kVmovdqu, [at(i), v[i]]);
  }
  cc.endFunc();
}

Uint8List _compilerInput() {
  final out = Uint8List(_kc * 32 + 32);
  var seed = 0x1234567;
  for (var i = 0; i < _kc * 32; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
    out[i] = seed >> 16;
  }
  return out;
}

Uint8List _compilerModel(Uint8List input) {
  final v = [
    for (var i = 0; i < _kc; i++)
      Uint32List.fromList(Uint32List.view(
          Uint8List.fromList(input.sublist(i * 32, (i + 1) * 32)).buffer))
  ];
  for (var i = 0; i < _kc; i++) {
    final b = v[(i + 1) % _kc];
    for (var l = 0; l < 8; l++) {
      v[i][l] = (v[i][l] + b[l]) & 0xFFFFFFFF;
    }
  }
  for (var i = 0; i < _kc; i += 2) {
    final b = v[(i + 3) % _kc];
    for (var l = 0; l < 8; l++) {
      v[i][l] &= b[l];
    }
  }
  final d = v[1].buffer.asUint8List(), b = v[2].buffer.asUint8List();
  final m = v[3].buffer.asUint8List();
  for (var j = 0; j < 32; j++) {
    if ((m[j] & 0x80) != 0) d[j] = b[j];
  }
  var mask = 0;
  final s = v[5].buffer.asUint8List();
  for (var j = 0; j < 32; j++) {
    if ((s[j] & 0x80) != 0) mask |= 1 << j;
  }
  final out = Uint8List(_kc * 32 + 32);
  for (var i = 0; i < _kc; i++) {
    out.setAll(i * 32, v[i].buffer.asUint8List());
  }
  ByteData.sublistView(out).setUint32(_kc * 32, mask, Endian.little);
  return out;
}

Uint8List _runCompilerPressure({required bool avx512}) {
  final rt = JitRuntime();
  try {
    final code = CodeHolder(env: rt.environment);
    final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
    _emitCompilerPressure(cc, avx512: avx512);
    cc.finalize();
    cc.serializeToAssembler(X86Assembler(code));
    final fn = rt.add(code);
    final input = _compilerInput();
    final buf = pkgffi.calloc<Uint8>(input.length);
    try {
      buf.asTypedList(input.length).setAll(0, input);
      fn.pointer.cast<NativeFunction<_FnNative>>().asFunction<_FnDart>()(buf);
      return Uint8List.fromList(buf.asTypedList(input.length));
    } finally {
      pkgffi.calloc.free(buf);
    }
  } finally {
    rt.dispose();
  }
}

X86Compiler _compileForX64(void Function(X86Compiler cc) body,
    [Environment? env]) {
  final code = CodeHolder(env: env ?? Environment.x64SysV());
  final cc = X86Compiler(env: code.env, labelManager: code.labelManager);
  body(cc);
  cc.finalize();
  cc.serializeToAssembler(X86Assembler(code));
  code.finalize();
  return cc;
}

void main() {
  group('encoding (any host)', () {
    test('UniCompiler vector register count', () {
      UniCompiler uc(CpuFeatures f) =>
          UniCompiler(X86Compiler(env: Environment.x64SysV()), features: f);
      expect(uc(kUjitAvx512Features).vecRegCount, 32);
      expect(uc(_avx2Features).vecRegCount, 16);
    });

    for (final width in [VecWidth.k128, VecWidth.k256, VecWidth.k512]) {
      test('UniCompiler with AVX-512, ${width.name}: 32 registers', () {
        final (_, cc) = ujitX64Compile((uc, p) => _emitPressure(uc, p, width),
            width: width);
        // 28 live vectors fit without spills: only the 28 loads and stores
        // touch memory.
        final memVec = [
          for (final n in cc.nodes.nodes)
            if (n is InstNode &&
                n.operands.any((o) => o is X86Mem) &&
                _vecRegs(n).isNotEmpty)
              n
        ];
        expect(memVec, hasLength(2 * _k));
        expect(_maxVecId(cc), greaterThanOrEqualTo(16));
        expect(_highVecInsts(cc), isNotEmpty);
        _expectEvexEncodable(cc);
        // VPBLENDVB (128/256 bits) has no EVEX form; the 512-bit blend is
        // VPMOVB2M + VPBLENDMB.
        for (final n in cc.nodes.nodes) {
          if (n is InstNode && n.instId == X86InstId.kVpblendvb) {
            expect(width, isNot(VecWidth.k512));
            expect(_vecRegs(n).every((r) => r.id < 16), isTrue);
          }
        }
        // SysV: no vector register is callee-saved.
        expect(_savedVecRegs(cc), isEmpty);
      });
    }

    test('UniCompiler without AVX-512: registers 0-15 only', () {
      final (_, cc) = ujitX64Compile(
          (uc, p) => _emitPressure(uc, p, VecWidth.k256),
          features: _avx2Features,
          width: VecWidth.k256);
      expect(_maxVecId(cc), 15);
    });

    test('Win64 with AVX-512: XMM6-15 saved, XMM16-31 volatile', () {
      final (_, cc) = ujitX64Compile(
          (uc, p) => _emitPressure(uc, p, VecWidth.k256),
          width: VecWidth.k256,
          env: Environment.x64Windows());
      expect(_maxVecId(cc), greaterThanOrEqualTo(16));
      _expectEvexEncodable(cc);
      // The prolog saves the callee-saved registers the function uses (the
      // dirty ones, upstream `FuncFrame::saved_regs()`): the allocator takes
      // the volatile 0-5 and 16-31 first, so 28 live vectors need 6 of
      // XMM6-15.
      final saved = _savedVecRegs(cc);
      final used = {
        for (final n in cc.nodes.nodes)
          if (n is InstNode)
            for (final r in _vecRegs(n))
              if (r.id >= 6 && r.id < 16) r.id
      };
      expect(saved.keys.toSet(), used);
      expect(saved.keys.every((id) => id >= 6 && id < 16), isTrue);
      expect(saved, hasLength(_k - 22));
    });

    test('light call with AVX-512: XMM16-31 saved with vmovups', () {
      // A light call preserves every vector register but the first n
      // (upstream x86func.cpp: `~lsb_mask(n)`), so registers 16-31 used by
      // the function are saved by its prolog; they have no SSE encoding.
      final cc = _compileForX64((cc) {
        final f = cc.addFunc(FuncSignature.build(
            [TypeId.intPtr], TypeId.void_, CallConvId.lightCall2));
        // Upstream `get_xmm_mov_inst()` picks the save instruction from
        // `is_avx_enabled()` (`movaps` without it, which cannot encode
        // XMM16-31), so AVX is enabled together with AVX-512 as the
        // UniCompiler does.
        f.frame.setAvxEnabled();
        f.frame.setAvx512Enabled();
        final p = cc.newGpPtr('p');
        f.setArg(0, 0, p);
        X86Mem at(int i) => X86Mem.baseDisp(p, i * 16, size: 16);
        final v = [for (var i = 0; i < 24; i++) cc.newXmm('v$i')];
        for (var i = 0; i < 24; i++) {
          cc.inst(X86InstId.kVmovups, [v[i], at(i)]);
        }
        for (var i = 0; i < 24; i++) {
          cc.inst(X86InstId.kVpaddd, [v[i], v[i], v[(i + 1) % 24]]);
        }
        for (var i = 0; i < 24; i++) {
          cc.inst(X86InstId.kVmovups, [at(i), v[i]]);
        }
        cc.endFunc();
      });
      _expectEvexEncodable(cc);
      final saved = _savedVecRegs(cc);
      final high = saved.keys.where((id) => id >= 16).toList();
      expect(high, isNotEmpty);
      for (final id in high) {
        // `vmovaps` with an aligned save area, `vmovups` otherwise (both are
        // encoded with EVEX for XMM16-31).
        expect(_name(saved[id]!), anyOf('vmovaps', 'vmovups'),
            reason: 'xmm$id');
      }
      expect(saved.keys.where((id) => id < 2), isEmpty);
    });

    test('Compiler with AVX-512: VEX instructions become EVEX', () {
      final cc =
          _compileForX64((cc) => _emitCompilerPressure(cc, avx512: true));
      expect(_maxVecId(cc), greaterThanOrEqualTo(16));
      _expectEvexEncodable(cc);
      final high = _highVecInsts(cc).map((n) => _name(n.instId)).toSet();
      // `transform_vex_to_evex()` of the upstream rewrite.
      expect(high, containsAll(['vmovdqu32', 'vpandd', 'vpaddd']));
      expect(high, isNot(contains('vmovdqu')));
      expect(high, isNot(contains('vpand')));
      for (final n in cc.nodes.nodes) {
        if (n is InstNode &&
            (n.instId == X86InstId.kVpblendvb ||
                n.instId == X86InstId.kVpmovmskb)) {
          expect(_vecRegs(n).every((r) => r.id < 16), isTrue,
              reason: '${_name(n.instId)} ${n.operands}');
        }
      }
    });

    test('Compiler without AVX-512: registers 0-15 only', () {
      final cc =
          _compileForX64((cc) => _emitCompilerPressure(cc, avx512: false));
      expect(_maxVecId(cc), 15);
    });
  });

  group('execution', () {
    // The reference model, also checked with 16 registers (spills).
    test('UniCompiler 128-bit, host features', () {
      final n = _bytesOf(VecWidth.k128);
      expect(_runPressure(CpuInfo.host().features, VecWidth.k128),
          _pressureModel(_pressureInput(n), n));
    }, skip: skipUnlessX64Host);

    test('UniCompiler 256-bit, AVX2 (16 registers)', () {
      final n = _bytesOf(VecWidth.k256);
      expect(_runPressure(_avx2Features, VecWidth.k256),
          _pressureModel(_pressureInput(n), n));
    },
        skip: !hostIsX64
            ? skipUnlessX64Host
            : hostX86Features.hasAvx2 && hostX86Features.hasFma
                ? false
                : 'requires AVX2 and FMA');

    for (final width in [VecWidth.k128, VecWidth.k256, VecWidth.k512]) {
      test('UniCompiler ${width.name}, AVX-512 (32 registers)', () {
        final n = _bytesOf(width);
        // The host features: AVX-512 F/CD/BW/DQ/VL give 32 registers.
        final features = CpuInfo.host().features;
        expect(
            UniCompiler(X86Compiler(env: Environment.host()),
                    features: features)
                .vecRegCount,
            32);
        expect(_runPressure(features, width),
            _pressureModel(_pressureInput(n), n));
      },
          skip: hostHasUjitAvx512
              ? false
              : 'requires AVX-512 F/CD/BW/DQ/VL (executes EVEX code)');
    }

    test('Compiler, AVX2 (16 registers)', () {
      expect(_runCompilerPressure(avx512: false),
          _compilerModel(_compilerInput()));
    },
        skip: !hostIsX64
            ? skipUnlessX64Host
            : hostX86Features.hasAvx2
                ? false
                : 'requires AVX2');

    test('Compiler, AVX-512 (32 registers)', () {
      expect(
          _runCompilerPressure(avx512: true), _compilerModel(_compilerInput()));
    },
        skip: hostHasUjitAvx512
            ? false
            : 'requires AVX-512 F/CD/BW/DQ/VL (executes EVEX code)');
  });
}
