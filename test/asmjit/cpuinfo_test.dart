// Tests of the port of asmjit/core/cpuinfo.h/.cpp: CpuFeatures, the feature
// ids and names (`Formatter::format_feature()`), the x86 detection with
// recorded `cpuid` / `xgetbv` values (XCR0 post-processing, vendor and brand
// normalization, CPU hints), the ARM detection paths (HWCAPS, Apple family
// matrix and sysctl, Windows) and the host CpuInfo (the CPU part of
// asmjit-testing/tests/asmjit_test_environment.cpp).
//
// test/data/upstream_cpuinfo.txt was recorded from upstream with
// tool/upstream_cpuinfo.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/asmjit/runtime/cpuinfo.dart'
    show
        AppleFamilyId,
        appleDetectAarch64FeaturesViaSysctl,
        detectAarch64FeaturesViaAppleFamilyId,
        detectArmCpuApple,
        detectArmCpuViaHwCaps,
        detectArmCpuWindows,
        detectX86Cpu,
        hostSysctlByName,
        populateArmv8aFeatures,
        populateArmv9aFeatures,
        x86CpuidStubs;
import 'package:test/test.dart';

import '../support/host.dart';

/// `name: values` lines of test/data/upstream_cpuinfo.txt.
final Map<String, String> _golden = () {
  final out = <String, String>{};
  for (final line in File('test/data/upstream_cpuinfo.txt').readAsLinesSync()) {
    if (line.startsWith('#') || line.startsWith('brand[')) continue;
    final i = line.indexOf(':');
    out[line.substring(0, i)] = line.substring(i + 1).trim();
  }
  return out;
}();

List<int> _goldenIds(String name) => [
      for (final s in _golden[name]!.split(' '))
        if (s.isNotEmpty) int.parse(s)
    ];

String _featureName(Arch arch, int id) {
  final sb = StringBuffer();
  Formatter.formatFeature(sb, arch, id);
  return '$sb';
}

/// A `cpuid` source answering the recorded [leaves] (`(eax, ecx)` keys;
/// leaves without a sub-leaf use ECX = 0) and zeros otherwise.
List<int> Function(int, int) _cpuid(Map<(int, int), List<int>> leaves) =>
    (eax, ecx) => leaves[(eax, ecx)] ?? const [0, 0, 0, 0];

/// `cpuid` leaves 0x80000002..4 holding the 48-byte [brand].
Map<(int, int), List<int>> _brandLeaves(String brand) {
  final bytes = Uint8List(48)..setAll(0, brand.codeUnits);
  final v = ByteData.sublistView(bytes);
  return {
    for (var leaf = 0; leaf < 3; leaf++)
      (0x80000002 + leaf, 0): [
        for (var r = 0; r < 4; r++)
          v.getUint32(leaf * 16 + r * 4, Endian.little)
      ],
  };
}

int _bits(List<int> bits) => bits.fold(0, (m, b) => m | (1 << b));

/// The vendor registers (EBX, EDX, ECX) of [vendor].
List<int> _vendorRegs(String vendor) {
  final v = ByteData.sublistView(Uint8List.fromList(vendor.codeUnits));
  return [
    v.getUint32(0, Endian.little),
    v.getUint32(4, Endian.little),
    v.getUint32(8, Endian.little),
  ];
}

/// Recorded `cpuid` of a Sapphire Rapids like CPU (family 6, model 0x8F)
/// with AVX-512, AMX and AVX10.2.
Map<(int, int), List<int>> _intelAvx512Leaves(
    {String vendor = 'GenuineIntel'}) {
  final v = _vendorRegs(vendor);
  return {
    (0x0, 0): [0x24, v[0], v[2], v[1]],
    (0x1, 0): [
      0x000806F8,
      0x00400800,
      _bits([0, 1, 9, 12, 13, 19, 20, 22, 23, 25, 26, 27, 28, 29, 30]),
      _bits([0, 4, 5, 8, 15, 19, 23, 24, 25, 26, 28]),
    ],
    (0x7, 0): [
      1,
      _bits([3, 5, 8, 9, 16, 17, 19, 28, 30, 31]),
      _bits([1, 8, 9, 10, 11]),
      _bits([22, 23, 24, 25]),
    ],
    (0x7, 1): [
      _bits([4, 5]),
      0,
      0,
      _bits([19])
    ],
    (0x24, 0): [0, 2, 0, 0],
    (0x80000000, 0): [0x80000008, 0, 0, 0],
    (0x80000001, 0): [
      0,
      0,
      _bits([0, 5, 8]),
      _bits([20, 27, 29])
    ],
    ..._brandLeaves('  Intel(R) Xeon(R)  Platinum  8573C @ 2.30GHz '),
  };
}

CpuInfo _detect(Map<(int, int), List<int>> leaves, int xcr0,
    {bool isApple = false}) {
  final cpu = CpuInfo()..initArch(Arch.x64);
  detectX86Cpu(cpu, _cpuid(leaves), (ecx) => ecx == 0 ? [xcr0, 0] : [0, 0],
      isApple: isApple);
  cpu.updateHints();
  return cpu;
}

/// `recalculate_hints()` is the one of the host architecture family (as
/// upstream, a compile-time choice): the x86 hints are checked on x86 hosts.
void _expectX86Hints(int actual, int x86Hints) => expect(
    actual,
    Arch.host.isX86Family
        ? x86Hints
        : CpuInfo.recalculateHints(CpuInfo(), CpuFeatures()));

Uint8List _assemble(Environment env, void Function(X86Assembler a) body) {
  final code = CodeHolder(env: env);
  body(X86Assembler(code));
  return Uint8List.fromList(code.text.buffer.bytes);
}

void main() {
  group('CpuFeatures', () {
    test('add, add_if, remove, has_any, has_all, equals, iterator', () {
      final f = CpuFeatures();
      expect(f.isEmpty, isTrue);
      expect(f.bitWordCount, CpuFeatures.kNumBitWords);
      f
        ..add(X86Feature.kSSE2)
        ..addAll(const [X86Feature.kAVX2, X86Feature.kAMX_TRANSPOSE, 255])
        ..addIf(false, X86Feature.kAVX)
        ..addAllIf(true, const [X86Feature.kMT, 64, 63]);
      expect(f.ids, [
        X86Feature.kMT,
        63,
        64,
        X86Feature.kSSE2,
        X86Feature.kAVX2,
        X86Feature.kAMX_TRANSPOSE,
        255
      ]);
      expect(f.has(255), isTrue);
      expect(f.has(X86Feature.kAVX), isFalse);
      expect(f.hasAny(const [X86Feature.kAVX, X86Feature.kAVX2]), isTrue);
      expect(f.hasAny(const [X86Feature.kAVX, X86Feature.kFMA]), isFalse);

      final g = CpuFeatures.from(f);
      expect(g, f);
      expect(g.hashCode, f.hashCode);
      expect(f.hasAll(g), isTrue);
      g.remove(255);
      expect(g == f, isFalse);
      expect(f.hasAll(g), isTrue);
      expect(g.hasAll(f), isFalse);
      g.removeAll(const [63, 64]);
      expect(g.ids, [
        X86Feature.kMT,
        X86Feature.kSSE2,
        X86Feature.kAVX2,
        X86Feature.kAMX_TRANSPOSE
      ]);
      g.reset();
      expect(g.isEmpty, isTrue);
      expect(f.has(255), isTrue, reason: 'the copy is independent');
    });

    test('x86() and arm() views', () {
      final f = CpuFeatures()..addAll(const [X86Feature.kAVX512_F, 7]);
      expect(f.x86.hasAvx512F, isTrue);
      expect(f.x86.hasBmi2, isTrue); // X86Feature.kBMI2 == 7.
      expect(f.arm.hasEdsp, isFalse);
      expect(ArmFeature.kAES, 8);
      f.arm.add(ArmFeature.kAES);
      expect(f.arm.hasAes, isTrue);
      expect(f.x86.has(X86Feature.kCET_IBT), isTrue); // Same bit (8).
    });

    test('remove_avx(), remove_avx512(), remove_amx()', () {
      final all = CpuFeatures();
      for (var i = 1; i <= X86Feature.kAMX_TRANSPOSE; i++) {
        all.add(i);
      }
      final noAvx = CpuFeatures.from(all)..x86.removeAvx();
      expect(noAvx.x86.hasAvx, isFalse);
      expect(noAvx.x86.hasXop, isFalse);
      expect(noAvx.x86.hasAvx512Vl, isFalse);
      expect(noAvx.x86.hasAvx10_1, isFalse);
      expect(noAvx.x86.hasAmxAvx512, isFalse);
      expect(noAvx.x86.hasAmxTile, isTrue);
      expect(noAvx.x86.hasSse4_2, isTrue);

      final noAmx = CpuFeatures.from(all)..x86.removeAmx();
      expect(noAmx.x86.hasAmxTile, isFalse);
      expect(noAmx.x86.hasAmxTranspose, isFalse);
      expect(noAmx.x86.hasAvx512F, isTrue);
    });

    test('remove_avx10() removes AVX10_1 and AVX10_2 (upstream bug fixed)', () {
      // Upstream `remove(kAVX10_1 | kAVX10_2)` removes id 139 | 140 == 143.
      expect(
          X86Feature.kAVX10_1 | X86Feature.kAVX10_2, X86Feature.kAMX_COMPLEX);
      expect(_goldenIds('remove_avx10'),
          [X86Feature.kAVX10_1, X86Feature.kAVX10_2]);

      final f = CpuFeatures()
        ..addAll(const [
          X86Feature.kAVX10_1,
          X86Feature.kAVX10_2,
          X86Feature.kAMX_COMPLEX,
        ]);
      f.x86.removeAvx10();
      expect(f.ids, [X86Feature.kAMX_COMPLEX]);
    });
  });

  group('feature ids and Formatter.formatFeature()', () {
    test('ids and kMaxValue as upstream', () {
      expect(X86Feature.kNone, 0);
      expect(X86Feature.kAMX_TRANSPOSE, 150);
      expect(X86Feature.kMaxValue, X86Feature.kAMX_TILE);
      expect(ArmFeature.kXS, 224);
      expect(ArmFeature.kMaxValue, ArmFeature.kXS);
    });

    for (final (arch, name) in [(Arch.x64, 'x64'), (Arch.aarch64, 'aarch64')]) {
      test('format_feature($name) of all ids', () {
        final names = [for (var id = 0; id < 256; id++) _featureName(arch, id)];
        expect(names.join(' '), _golden['format_feature($name)']);
      });
    }

    test('other architecture families', () {
      expect(_featureName(Arch.x86, X86Feature.kAVX512_F), 'AVX512_F');
      expect(_featureName(Arch.arm, ArmFeature.kTHUMBv2), 'THUMBv2');
      expect(
          () => _featureName(Arch.riscv64, 1), throwsA(isA<AsmJitException>()));
    });
  });

  group('x86 detection (recorded cpuid)', () {
    test('XCR0 with the AVX-512 and AMX states', () {
      final cpu = _detect(_intelAvx512Leaves(), 0x600E7);
      expect(cpu.wasDetected, isTrue);
      expect(cpu.vendor, 'INTEL');
      expect(cpu.brand, ' Intel(R) Xeon(R) Platinum 8573C@2.30GHz');
      expect(cpu.familyId, 6);
      expect(cpu.modelId, 0x8F);
      expect(cpu.stepping, 8);
      expect(cpu.brandId, 0);
      expect(cpu.processorType, 0);
      expect(cpu.maxLogicalProcessors, 0x40);
      expect(cpu.cacheLineSize, 64);
      expect([
        for (final id in cpu.features.ids) _featureName(Arch.x64, id)
      ], [
        'MT', 'NX', 'ADX', 'BMI', 'BMI2', 'CLFLUSH', 'CMOV', 'CMPXCHG16B', //
        'CMPXCHG8B', 'ERMS', 'FXSR', 'I486', 'LAHFSAHF', 'LZCNT', 'MOVBE',
        'MSR', 'OSXSAVE', 'POPCNT', 'PREFETCHW', 'RDRAND', 'RDTSC', 'RDTSCP',
        'XSAVE', 'FPU', 'MMX', 'MMX2', 'SSE', 'SSE2', 'SSE3', 'SSSE3',
        'SSE4_1', 'SSE4_2', 'PCLMULQDQ', 'AVX', 'AVX2', 'AVX_VNNI', 'F16C',
        'FMA', 'AVX512_BF16', 'AVX512_BW', 'AVX512_CD', 'AVX512_DQ',
        'AVX512_F', 'AVX512_FP16', 'AVX512_VBMI', 'AVX512_VL', 'AVX512_VNNI',
        'AESNI', 'GFNI', 'VAES', 'VPCLMULQDQ', 'AVX10_1', 'AVX10_2',
        'AMX_BF16', 'AMX_INT8', 'AMX_TILE',
      ]);
      _expectX86Hints(
          cpu.hints,
          CpuHints.kVecMaskedOps8 |
              CpuHints.kVecMaskedOps16 |
              CpuHints.kVecMaskedOps32 |
              CpuHints.kVecMaskedOps64 |
              CpuHints.kVecFastGather);
    });

    test('XCR0 without the AVX-512 states disables AVX-512 and AVX10', () {
      final f = _detect(_intelAvx512Leaves(), 0x7).features.x86;
      expect(f.hasAvx2 && f.hasFma && f.hasF16c && f.hasAvxVnni, isTrue);
      expect(f.hasVaes && f.hasGfni && f.hasVpclmulqdq, isTrue);
      for (final id in [
        X86Feature.kAVX512_F,
        X86Feature.kAVX512_BW,
        X86Feature.kAVX512_VBMI,
        X86Feature.kAVX512_FP16,
        X86Feature.kAVX512_BF16,
        X86Feature.kAVX10_1,
        X86Feature.kAMX_TILE,
        X86Feature.kAMX_INT8,
      ]) {
        expect(f.has(id), isFalse, reason: _featureName(Arch.x64, id));
      }
    });

    test('XCR0 without the YMM state disables AVX and its extensions', () {
      final f = _detect(_intelAvx512Leaves(), 0x3).features.x86;
      expect(f.hasSse4_2 && f.hasPclmulqdq && f.hasAesni, isTrue);
      expect(
          f.hasAny(const [
            X86Feature.kAVX,
            X86Feature.kAVX2,
            X86Feature.kFMA,
            X86Feature.kF16C,
            X86Feature.kAVX_VNNI,
            X86Feature.kAVX512_F,
          ]),
          isFalse);
      // Not AVX dependent upstream.
      expect(f.hasVaes && f.hasGfni && f.hasBmi2, isTrue);
    });

    test('no OSXSAVE: XCR0 is not read', () {
      final leaves = _intelAvx512Leaves();
      leaves[(0x1, 0)] = [...leaves[(0x1, 0)]!]..[2] &= ~(1 << 27);
      final cpu = CpuInfo();
      detectX86Cpu(cpu, _cpuid(leaves), (_) => fail('xgetbv executed'),
          isApple: false);
      expect(cpu.features.x86.hasAvx, isFalse);
      expect(cpu.features.x86.hasXsave, isTrue);
    });

    test('Apple: on-demand AVX-512 (XCR0[7:5] not required)', () {
      final f = _detect(_intelAvx512Leaves(), 0x7, isApple: true).features.x86;
      expect(f.hasAvx512F && f.hasAvx512Vbmi && f.hasAvx10_2, isTrue);
      expect(f.hasAmxTile, isFalse);
    });

    test('vendors and AMD specific bits and hints', () {
      final leaves = _intelAvx512Leaves(vendor: 'AuthenticAMD');
      // Family 0x19 (0xF + 0x0A), ALTMOVCR8 (CPUID 0x80000001 ECX[4]).
      leaves[(0x1, 0)] = [...leaves[(0x1, 0)]!]..[0] = 0x00A00F11;
      leaves[(0x80000001, 0)] = [
        0,
        0,
        _bits([4, 5]),
        0
      ];
      final cpu = _detect(leaves, 0xE7);
      expect(cpu.vendor, 'AMD');
      expect(cpu.familyId, 0x19);
      expect(cpu.modelId, 0x01);
      expect(cpu.features.x86.hasAltmovcr8, isTrue);
      _expectX86Hints(
          cpu.hints,
          CpuHints.kVecMaskedOps8 |
              CpuHints.kVecMaskedOps16 |
              CpuHints.kVecMaskedOps32 |
              CpuHints.kVecMaskedOps64 |
              CpuHints.kVecFastIntMul32 |
              CpuHints.kVecFastIntMul64 |
              CpuHints.kVecFastGather |
              CpuHints.kVecMaskedStore);

      // ALTMOVCR8 only on AMD.
      expect(_detect(_intelAvx512Leaves(), 0xE7).features.x86.hasAltmovcr8,
          isFalse);
      expect(
          _detect(_intelAvx512Leaves(vendor: 'CentaurHauls'), 0).vendor, 'VIA');
      expect(
          _detect(_intelAvx512Leaves(vendor: 'VIA\x00VIA\x00VIA\x00'), 0)
              .vendor,
          'VIA');
      expect(_detect(_intelAvx512Leaves(vendor: 'HygonGenuine'), 0).vendor,
          'UNKNOWN');
    });

    test('simplify_cpu_brand() as upstream', () {
      final re = RegExp(r'^brand\[(.*)\] => \[(.*)\]$');
      final lines = File('test/data/upstream_cpuinfo.txt')
          .readAsLinesSync()
          .where((l) => l.startsWith('brand['));
      expect(lines, isNotEmpty);
      for (final line in lines) {
        final m = re.firstMatch(line)!;
        final leaves = {
          (0x0, 0): [0, 0, 0, 0],
          (0x80000000, 0): [0x80000004, 0, 0, 0],
          ..._brandLeaves(m[1]!),
        };
        final cpu = CpuInfo();
        detectX86Cpu(cpu, _cpuid(leaves), (_) => [0, 0], isApple: false);
        expect(cpu.brand, m[2], reason: line);
      }
    });
  });

  group('x86 cpuid/xgetbv stubs', () {
    test('match the assembler encoding', () {
      final (cpuid64, xgetbv64) = x86CpuidStubs(Abi.linuxX64);
      expect(
          cpuid64,
          _assemble(Environment.x64SysV(), (a) {
            a.push(rbx);
            a.emit(X86InstId.kMov, [r10, rdi]);
            a.emit(X86InstId.kMov, [eax, esi]);
            a.emit(X86InstId.kMov, [ecx, edx]);
            a.emit(X86InstId.kCpuid, []);
            a.emit(X86InstId.kMov, [dwordPtr(r10), eax]);
            a.emit(X86InstId.kMov, [dwordPtr(r10, 4), ebx]);
            a.emit(X86InstId.kMov, [dwordPtr(r10, 8), ecx]);
            a.emit(X86InstId.kMov, [dwordPtr(r10, 12), edx]);
            a.pop(rbx);
            a.ret();
          }));
      expect(
          xgetbv64,
          _assemble(Environment.x64SysV(), (a) {
            a.emit(X86InstId.kMov, [ecx, esi]);
            a.emit(X86InstId.kXgetbv, [edx, eax, ecx]);
            a.emit(X86InstId.kMov, [dwordPtr(rdi), eax]);
            a.emit(X86InstId.kMov, [dwordPtr(rdi, 4), edx]);
            a.ret();
          }));

      final (cpuidWin, xgetbvWin) = x86CpuidStubs(Abi.windowsX64);
      expect(
          cpuidWin,
          _assemble(Environment.x64Windows(), (a) {
            a.push(rbx);
            a.emit(X86InstId.kMov, [r10, rcx]);
            a.emit(X86InstId.kMov, [eax, edx]);
            a.emit(X86InstId.kMov, [ecx, r8d]);
            a.emit(X86InstId.kCpuid, []);
            a.emit(X86InstId.kMov, [dwordPtr(r10), eax]);
            a.emit(X86InstId.kMov, [dwordPtr(r10, 4), ebx]);
            a.emit(X86InstId.kMov, [dwordPtr(r10, 8), ecx]);
            a.emit(X86InstId.kMov, [dwordPtr(r10, 12), edx]);
            a.pop(rbx);
            a.ret();
          }));
      expect(
          xgetbvWin,
          _assemble(Environment.x64Windows(), (a) {
            a.emit(X86InstId.kMov, [r10, rcx]);
            a.emit(X86InstId.kMov, [ecx, edx]);
            a.emit(X86InstId.kXgetbv, [edx, eax, ecx]);
            a.emit(X86InstId.kMov, [dwordPtr(r10), eax]);
            a.emit(X86InstId.kMov, [dwordPtr(r10, 4), edx]);
            a.ret();
          }));

      final (cpuid32, xgetbv32) = x86CpuidStubs(Abi.linuxIA32);
      expect(x86CpuidStubs(Abi.windowsIA32).$1, cpuid32);
      expect(
          cpuid32,
          _assemble(Environment.x86(), (a) {
            a.push(ebx);
            a.push(edi);
            a.emit(X86InstId.kMov, [edi, dwordPtr(esp, 12)]);
            a.emit(X86InstId.kMov, [eax, dwordPtr(esp, 16)]);
            a.emit(X86InstId.kMov, [ecx, dwordPtr(esp, 20)]);
            a.emit(X86InstId.kCpuid, []);
            a.emit(X86InstId.kMov, [dwordPtr(edi), eax]);
            a.emit(X86InstId.kMov, [dwordPtr(edi, 4), ebx]);
            a.emit(X86InstId.kMov, [dwordPtr(edi, 8), ecx]);
            a.emit(X86InstId.kMov, [dwordPtr(edi, 12), edx]);
            a.pop(edi);
            a.pop(ebx);
            a.ret();
          }));
      expect(
          xgetbv32,
          _assemble(Environment.x86(), (a) {
            a.push(edi);
            a.emit(X86InstId.kMov, [edi, dwordPtr(esp, 8)]);
            a.emit(X86InstId.kMov, [ecx, dwordPtr(esp, 12)]);
            a.emit(X86InstId.kXgetbv, [edx, eax, ecx]);
            a.emit(X86InstId.kMov, [dwordPtr(edi), eax]);
            a.emit(X86InstId.kMov, [dwordPtr(edi, 4), edx]);
            a.pop(edi);
            a.ret();
          }));
    });
  });

  group('ARM detection', () {
    test('populate_armv8a_features() / populate_armv9a_features()', () {
      for (var v = 0; v <= 10; v++) {
        final f = CpuFeatures();
        populateArmv8aFeatures(f.arm, v);
        expect(f.ids, _goldenIds('armv8a($v)'), reason: 'ARMv8.$v');
      }
      for (var v = 0; v <= 6; v++) {
        final f = CpuFeatures();
        populateArmv9aFeatures(f.arm, v);
        expect(f.ids, _goldenIds('armv9a($v)'), reason: 'ARMv9.$v');
      }
    });

    test('Apple family id matrix', () {
      final keys = _golden.keys.where((k) => k.startsWith('apple_family('));
      expect(keys, hasLength(20));
      for (final key in keys) {
        final m =
            RegExp(r'apple_family\(0x([0-9A-F]+),(\d)\)').firstMatch(key)!;
        final cpu = CpuInfo()..familyId = int.parse(m[1]!, radix: 16);
        expect(detectAarch64FeaturesViaAppleFamilyId(cpu), m[2] == '1',
            reason: key);
        expect(cpu.features.ids, _goldenIds(key), reason: key);
      }
    });

    test('Apple detection with recorded sysctl values', () {
      Uint8List u32(int v) =>
          Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.host);
      final values = <String, Uint8List>{
        'hw.cpufamily': u32(AppleFamilyId.kDONAN),
        'machdep.cpu.logical_per_package': u32(10),
        'machdep.cpu.brand_string': Uint8List(64)
          ..setAll(0, 'Apple M4'.codeUnits),
      };
      final cpu = CpuInfo()..initArch(Arch.aarch64);
      // hw.cachelinesize is 64-bit, a 4-byte read fails (as upstream).
      detectArmCpuApple(cpu, (name, size) {
        final v = values[name];
        return v == null || v.length > size ? null : v;
      }, aarch32: false);
      expect(cpu.wasDetected, isTrue);
      expect(cpu.vendor, 'APPLE');
      expect(cpu.brand, 'Apple M4');
      expect(cpu.familyId, AppleFamilyId.kDONAN);
      expect(cpu.cacheLineSize, 0);
      expect(cpu.maxLogicalProcessors, 10);
      final expected = CpuFeatures()
        ..addAll(_goldenIds('apple_family(0x6F5129AC,1)'))
        ..addAll(const [
          ArmFeature.kARMv6,
          ArmFeature.kARMv7,
          ArmFeature.kARMv8a,
        ]);
      expect(cpu.features.ids, expected.ids);

      // Unknown family: hw.optional.* (FP16 implies FP16CONV).
      final unknown = CpuInfo();
      detectArmCpuApple(unknown, (name, size) {
        if (name == 'hw.optional.arm.FEAT_FP16' ||
            name == 'hw.optional.armv8_crc32') {
          return Uint8List(size)..[0] = 1;
        }
        return null;
      }, aarch32: false);
      expect(unknown.features.arm.hasFp16, isTrue);
      expect(unknown.features.arm.hasFp16conv, isTrue);
      expect(unknown.features.arm.hasCrc32, isTrue);
      expect(unknown.features.arm.hasAes, isFalse);
    });

    test('Linux HWCAPS (AArch64)', () {
      final cpu = CpuInfo();
      // FP ASIMD AES PMULL SHA1 SHA2 CRC32 ATOMICS ASIMDHP CPUID PACA.
      detectArmCpuViaHwCaps(
          cpu, _bits([0, 1, 3, 4, 5, 6, 7, 8, 10, 11, 30]), _bits([1, 18, 63]),
          aarch32: false);
      expect(cpu.wasDetected, isTrue);
      expect([
        for (final id in cpu.features.ids) _featureName(Arch.aarch64, id)
      ], [
        'ARMv6', 'ARMv7', 'ARMv8a', 'AES', 'ASIMD', 'CPUID', 'CRC32', //
        'FP', 'FP16', 'FP16CONV', 'IDIVA', 'LSE', 'MTE', 'PMULL', 'SHA1',
        'SHA256', 'SVE2',
      ]);
    });

    test('Linux HWCAPS (AArch32)', () {
      final cpu = CpuInfo();
      // EDSP NEON VFPv3 VFPv4 IDIVA IDIVT VFPD32 | AES PMULL SHA1 SHA2 CRC32.
      detectArmCpuViaHwCaps(
          cpu, _bits([7, 12, 13, 16, 17, 18, 19]), _bits([0, 1, 2, 3, 4]),
          aarch32: true);
      expect([
        for (final id in cpu.features.ids) _featureName(Arch.arm, id)
      ], [
        'ARMv7', 'ARMv8a', 'AES', 'ASIMD', 'CRC32', 'EDSP', 'FMAC', 'FP', //
        'IDIVA', 'IDIVT', 'PMULL', 'SHA1', 'SHA256', 'VFP_D32',
      ]);

      final vfp = CpuInfo();
      detectArmCpuViaHwCaps(vfp, _bits([13]), 0, aarch32: true);
      expect([for (final id in vfp.features.ids) _featureName(Arch.arm, id)],
          ['ARMv7', 'FP']);
    });

    test('Windows IsProcessorFeaturePresent()', () {
      final cpu = CpuInfo();
      detectArmCpuWindows(cpu, (id) => id == 30 || id == 43, aarch32: false);
      final expected = CpuFeatures()
        ..addAll(const [
          ArmFeature.kARMv6,
          ArmFeature.kARMv7,
          ArmFeature.kARMv8a,
          ArmFeature.kAES,
          ArmFeature.kDOTPROD,
          ArmFeature.kPMULL,
          ArmFeature.kSHA1,
          ArmFeature.kSHA256,
        ]);
      populateArmv8aFeatures(expected.arm, 0);
      expect(cpu.features.ids, expected.ids);

      final a32 = CpuInfo();
      detectArmCpuWindows(a32, (id) => id == 29, aarch32: true);
      expect(a32.features.arm.hasThumbV2 && a32.features.arm.hasEdsp, isTrue);
      expect(a32.features.arm.hasArmv8a && a32.features.arm.hasVfpD32, isTrue);
    });
  });

  group('CpuInfo.host()', () {
    final host = Arch.host;

    test('architecture, fields and hints', () {
      final info = CpuInfo.host();
      expect(identical(info, CpuInfo.host()), isTrue);
      expect(info.arch, host);
      expect(info.subArch, SubArch.unknown);
      expect(info.hwThreadCount, greaterThan(0));
      expect(info.wasDetected, host.isX86Family || host.isArmFamily);
      expect(info.hints, CpuInfo.recalculateHints(info, info.features));
      if (!host.isX86Family && !host.isArmFamily) {
        expect(info.features.isEmpty, isTrue);
        expect(info.hints, CpuHints.kNone);
      }
      if (host.isArmFamily) {
        expect(info.hints, CpuHints.kVecFastIntMul32);
      }
      printOnFailure('$info');
    });

    test('x86: baseline features, vendor and brand', () {
      final info = CpuInfo.host();
      final f = info.features.x86;
      expect(
          f.hasI486 && f.hasFpu && f.hasCmov && f.hasSse && f.hasSse2, isTrue);
      expect(['AMD', 'INTEL', 'VIA', 'UNKNOWN'], contains(info.vendor));
      expect(info.brand.contains('  '), isFalse);
      expect(info.cacheLineSize, greaterThan(0));
      if (Arch.host == Arch.x64) expect(f.hasCmpxchg16b, isTrue);
      // AVX-512 and AVX10 need AVX, AVX needs XSAVE+OSXSAVE.
      if (f.hasAvx) expect(f.hasXsave && f.hasOsxsave, isTrue);
      if (f.hasAvx2) expect(f.hasAvx, isTrue);
    }, skip: host.isX86Family ? false : 'x86 host');

    test('AArch64: baseline features', () {
      final f = CpuInfo.host().features.arm;
      expect(f.hasArmv8a && f.hasAsimd && f.hasFp && f.hasIdiva, isTrue);
      expect(f.hasFp16 ? f.hasFp16conv : true, isTrue);
    }, skip: host == Arch.aarch64 ? false : 'AArch64 host');

    test('Apple: sysctl based detection of the host', () {
      // The path upstream takes for unknown family ids (compared with
      // upstream on the development machine; every Apple Silicon CPU has
      // FEAT_AES and FEAT_FP16).
      final cpu = CpuInfo();
      appleDetectAarch64FeaturesViaSysctl(cpu, hostSysctlByName);
      expect(cpu.features.arm.hasAes && cpu.features.arm.hasFp16, isTrue);
    }, skip: host == Arch.aarch64 && Platform.isMacOS ? false : 'Apple host');

    test('hostX86Features', () {
      // Not x86-64: empty (the host features may be empty too, as on
      // riscv64, where nothing is detected).
      if (hostIsX64) {
        expect(hostX86Features.equals(CpuInfo.host().features), isTrue);
      } else {
        expect(hostX86Features.isEmpty, isTrue);
      }
    });
  });
}
