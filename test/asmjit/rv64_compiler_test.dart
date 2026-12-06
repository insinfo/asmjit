// Compiles the RISC-V 64 compiler cases (test/support/rv64_compiler_cases.dart)
// with RVCompiler and the register allocator, and executes them: natively on
// RISC-V 64 hosts (the linux-riscv64 CI job, under QEMU) and in the
// simulator of test/support/rv64_sim.dart on the other hosts.
//
// No upstream counterpart (upstream asmjit has no RISC-V backend); the
// cases port upstream's AArch64 and x86 compiler tests.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;
import 'package:ffi/ffi.dart' as pkgffi;
import 'package:test/test.dart';

import '../support/host.dart';
import '../support/rv64_compiler_cases.dart';
import '../support/rv64_sim.dart';

/// The environment of the simulated code (riscv64 Linux).
const _simEnv = Environment(
    arch: Arch.riscv64,
    platform: TargetPlatform.linux,
    platformABI: PlatformABI.gnu,
    objectFormat: ObjectFormat.jit);

/// Compiles [c] for [env]; [log] receives the assembly.
CodeHolder _compile(
    RVCompilerCase c, Environment env, RVCallees fns, StringLogger log) {
  final code = CodeHolder(env: env)..setLogger(log);
  final cc = rv.RVCompiler(env: code.env, labelManager: code.labelManager)
    ..diagnosticOptions = DiagnosticOptions.kValidateAssembler |
        DiagnosticOptions.kValidateIntermediate
    ..encodingOptions = c.encodingOptions;
  c.compile(cc, fns);
  cc.finalize();
  cc.serializeToAssembler(rv.RV64Assembler(code));
  return code;
}

// Simulator
// ---------

double _bitsF64(int b) => (ByteData(8)..setInt64(0, b)).getFloat64(0);
int _f64Bits(double d) => (ByteData(8)..setFloat64(0, d)).getInt64(0);
int _f32Bits(double d) => (ByteData(4)..setFloat32(0, d)).getUint32(0);

/// The callees as host functions of [sim].
class _SimCallees implements RVCallees {
  final RV64Sim sim;
  final Map<String, int> _addresses = {};

  _SimCallees(this.sim) {
    int gp(int i) => sim.x[10 + i];
    _addresses['sub2'] =
        sim.addHostFunction((s) => s.x[10] = calleeSub2(gp(0), gp(1)));
    _addresses['subF64'] = sim.addHostFunction(
        (s) => s.setD(10, calleeSubF64(s.getD(10), s.getD(11))));
    _addresses['sum12'] = sim.addHostFunction((s) {
      final args = [
        for (var k = 0; k < 8; k++) gp(k),
        for (var k = 0; k < 4; k++) s.read64(s.x[2] + 8 * k),
      ];
      s.x[10] = calleeSum12(args);
    });
    _addresses['mixed'] = sim.addHostFunction((s) {
      // a: a0, b: fa0, c: a1, d: fa1, e: a2, f: fa2, g: a3, h: fa3.
      s.setD(
          10,
          calleeMixed(gp(0), s.getD(10), gp(1).toSigned(32), s.getS(11), gp(2),
              s.getD(12), gp(3) & 0xFF, s.getS(13)));
    });
    _addresses['dmany'] = sim.addHostFunction((s) {
      s.setD(
          10,
          calleeDMany([
            for (var k = 0; k < 8; k++) s.getD(10 + k),
            _bitsF64(gp(0)),
            _bitsF64(gp(1)),
          ]));
    });
    _addresses['ident'] = sim.addHostFunction((s) => s.x[10] = gp(0));
    _addresses['snprintf'] = sim.addHostFunction(_snprintf);
  }

  /// `snprintf(buf, size, fmt, ...)` for `%ld`, `%d` and `%.<n>f`: the
  /// variadic arguments are in a3-a7 (doubles by their bits).
  void _snprintf(RV64Sim s) {
    final buf = s.x[10];
    final size = s.x[11];
    var fmt = s.x[12];
    var next = 13;
    int arg() => s.x[next++];
    final out = StringBuffer();
    for (;; fmt++) {
      final c = s.read8(fmt);
      if (c == 0) break;
      if (c != 0x25 /* % */) {
        out.writeCharCode(c);
        continue;
      }
      var spec = '';
      for (;;) {
        final d = String.fromCharCode(s.read8(++fmt));
        spec += d;
        if ('dfx'.contains(d)) break;
      }
      if (spec == 'ld') {
        out.write(arg());
      } else if (spec == 'd') {
        out.write(arg().toSigned(32));
      } else if (spec.startsWith('.') && spec.endsWith('f')) {
        final digits = int.parse(spec.substring(1, spec.length - 1));
        out.write(_bitsF64(arg()).toStringAsFixed(digits));
      } else {
        throw RV64SimError('snprintf: %$spec');
      }
    }
    final text = out.toString();
    final n = text.length < size ? text.length : size - 1;
    for (var k = 0; k < n; k++) {
      s.write8(buf + k, text.codeUnitAt(k));
    }
    s.write8(buf + n, 0);
    s.x[10] = text.length;
  }

  @override
  int address(String name) => _addresses[name]!;
}

/// A case executed in the simulator.
class _SimExec extends RVExec {
  final RV64Sim sim;
  final int entry;

  _SimExec(this.sim, this.entry);

  @override
  int i(List<int> args) {
    sim.call(entry, ints: args.take(8).toList(), stack: args.skip(8).toList());
    return sim.a0;
  }

  /// Places FP arguments as LP64D does: `fa0`-`fa7`, then `a0`-`a7` (their
  /// bits), then the stack.
  void _callFp(List<double> args, int Function(double) bits, bool isF32) {
    final fp = args.take(8).toList();
    final rest = [for (final v in args.skip(8)) bits(v)];
    sim.call(entry,
        doubles: isF32 ? const [] : fp,
        floats: isF32 ? fp : const [],
        ints: rest.take(8).toList(),
        stack: rest.skip(8).toList());
  }

  @override
  double d(List<double> args) {
    _callFp(args, _f64Bits, false);
    return sim.fa0;
  }

  @override
  double f(List<double> args) {
    _callFp(args, _f32Bits, true);
    return sim.fa0s;
  }

  @override
  double ffi(double a, double b, int c) {
    sim.call(entry, floats: [a, b], ints: [c.toSigned(32)]);
    return sim.fa0s;
  }

  @override
  double dIdId(int a, double b, int c, double d) {
    sim.call(entry, ints: [a, c], doubles: [b, d]);
    return sim.fa0;
  }

  @override
  int alloc(int size) => sim.alloc(size);
  @override
  int read8(int address) => sim.read8(address);
  @override
  int read32(int address) => sim.read32(address);
  @override
  int read64(int address) => sim.read64(address);
  @override
  double readF64(int address) => sim.readF64(address);
  @override
  void write8(int address, int value) => sim.write8(address, value);
  @override
  void write32(int address, int value) => sim.write32(address, value);
  @override
  void write64(int address, int value) => sim.write64(address, value);
}

// Native (RISC-V 64 hosts)
// ------------------------

typedef _SumN = Int64 Function(Int64, Int64, Int64, Int64, Int64, Int64, Int64,
    Int64, Int64, Int64, Int64, Int64);
typedef _MixedN = Double Function(
    Int64, Double, Int32, Float, Int64, Double, Uint8, Float);
typedef _DManyN = Double Function(Double, Double, Double, Double, Double,
    Double, Double, Double, Double, Double);

int _nSub2(int a, int b) => calleeSub2(a, b);
double _nSubF64(double a, double b) => calleeSubF64(a, b);
int _nSum12(int a0, int a1, int a2, int a3, int a4, int a5, int a6, int a7,
        int a8, int a9, int a10, int a11) =>
    calleeSum12([a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11]);
double _nMixed(
        int a, double b, int c, double d, int e, double f, int g, double h) =>
    calleeMixed(a, b, c, d, e, f, g, h);
double _nDMany(double d0, double d1, double d2, double d3, double d4, double d5,
        double d6, double d7, double d8, double d9) =>
    calleeDMany([d0, d1, d2, d3, d4, d5, d6, d7, d8, d9]);
int _nIdent(int x) => calleeIdent(x);

class _NativeCallees implements RVCallees {
  late final Map<String, int> _addresses = {
    'sub2':
        Pointer.fromFunction<Int64 Function(Int64, Int64)>(_nSub2, 0).address,
    'subF64':
        Pointer.fromFunction<Double Function(Double, Double)>(_nSubF64, 0.0)
            .address,
    'sum12': Pointer.fromFunction<_SumN>(_nSum12, 0).address,
    'mixed': Pointer.fromFunction<_MixedN>(_nMixed, 0.0).address,
    'dmany': Pointer.fromFunction<_DManyN>(_nDMany, 0.0).address,
    'ident': Pointer.fromFunction<Int64 Function(Int64)>(_nIdent, 0).address,
    'snprintf': DynamicLibrary.process().lookup<Void>('snprintf').address,
  };

  @override
  int address(String name) => _addresses[name]!;
}

typedef _I = Int64;

class _NativeExec extends RVExec {
  final Pointer<Void> fn;
  final List<Pointer<Uint8>> _allocs = [];

  _NativeExec(this.fn);

  void dispose() {
    for (final p in _allocs) {
      pkgffi.calloc.free(p);
    }
  }

  @override
  int i(List<int> a) {
    final p = fn;
    return switch (a.length) {
      0 =>
        p.cast<NativeFunction<_I Function()>>().asFunction<int Function()>()(),
      1 => p
          .cast<NativeFunction<_I Function(_I)>>()
          .asFunction<int Function(int)>()(a[0]),
      2 => p
          .cast<NativeFunction<_I Function(_I, _I)>>()
          .asFunction<int Function(int, int)>()(a[0], a[1]),
      3 => p
          .cast<NativeFunction<_I Function(_I, _I, _I)>>()
          .asFunction<int Function(int, int, int)>()(a[0], a[1], a[2]),
      4 => p
              .cast<NativeFunction<_I Function(_I, _I, _I, _I)>>()
              .asFunction<int Function(int, int, int, int)>()(
          a[0], a[1], a[2], a[3]),
      5 => p
              .cast<NativeFunction<_I Function(_I, _I, _I, _I, _I)>>()
              .asFunction<int Function(int, int, int, int, int)>()(
          a[0], a[1], a[2], a[3], a[4]),
      6 => p
              .cast<NativeFunction<_I Function(_I, _I, _I, _I, _I, _I)>>()
              .asFunction<int Function(int, int, int, int, int, int)>()(
          a[0], a[1], a[2], a[3], a[4], a[5]),
      7 => p
              .cast<NativeFunction<_I Function(_I, _I, _I, _I, _I, _I, _I)>>()
              .asFunction<int Function(int, int, int, int, int, int, int)>()(
          a[0], a[1], a[2], a[3], a[4], a[5], a[6]),
      8 => p
          .cast<NativeFunction<_I Function(_I, _I, _I, _I, _I, _I, _I, _I)>>()
          .asFunction<
              int Function(int, int, int, int, int, int, int,
                  int)>()(a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]),
      9 => p
          .cast<
              NativeFunction<_I Function(_I, _I, _I, _I, _I, _I, _I, _I, _I)>>()
          .asFunction<
              int Function(int, int, int, int, int, int, int, int,
                  int)>()(a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8]),
      10 => p
              .cast<
                  NativeFunction<
                      _I Function(_I, _I, _I, _I, _I, _I, _I, _I, _I, _I)>>()
              .asFunction<
                  int Function(
                      int, int, int, int, int, int, int, int, int, int)>()(
          a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9]),
      11 => p
              .cast<
                  NativeFunction<
                      _I Function(_I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I)>>()
              .asFunction<
                  int Function(
                      int, int, int, int, int, int, int, int, int, int, int)>()(
          a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9], a[10]),
      12 => p
              .cast<
                  NativeFunction<
                      _I Function(
                          _I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I)>>()
              .asFunction<
                  int Function(int, int, int, int, int, int, int, int, int, int,
                      int, int)>()(a[0], a[1], a[2], a[3], a[4], a[5], a[6],
          a[7], a[8], a[9], a[10], a[11]),
      13 => p
              .cast<
                  NativeFunction<
                      _I Function(
                          _I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I)>>()
              .asFunction<
                  int Function(int, int, int, int, int, int, int, int, int, int,
                      int, int, int)>()(a[0], a[1], a[2], a[3], a[4], a[5],
          a[6], a[7], a[8], a[9], a[10], a[11], a[12]),
      14 => p
              .cast<
                  NativeFunction<
                      _I Function(_I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I,
                          _I, _I)>>()
              .asFunction<
                  int Function(int, int, int, int, int, int, int, int, int, int,
                      int, int, int, int)>()(a[0], a[1], a[2], a[3], a[4], a[5],
          a[6], a[7], a[8], a[9], a[10], a[11], a[12], a[13]),
      15 => p
              .cast<
                  NativeFunction<
                      _I Function(_I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I,
                          _I, _I, _I)>>()
              .asFunction<
                  int Function(int, int, int, int, int, int, int, int, int, int,
                      int, int, int, int, int)>()(a[0], a[1], a[2], a[3], a[4],
          a[5], a[6], a[7], a[8], a[9], a[10], a[11], a[12], a[13], a[14]),
      16 => p
              .cast<
                  NativeFunction<
                      _I Function(_I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I, _I,
                          _I, _I, _I, _I)>>()
              .asFunction<
                  int Function(int, int, int, int, int, int, int, int, int, int,
                      int, int, int, int, int, int)>()(
          a[0],
          a[1],
          a[2],
          a[3],
          a[4],
          a[5],
          a[6],
          a[7],
          a[8],
          a[9],
          a[10],
          a[11],
          a[12],
          a[13],
          a[14],
          a[15]),
      _ => throw ArgumentError(a.length),
    };
  }

  @override
  double d(List<double> a) {
    final p = fn;
    return switch (a.length) {
      1 => p
          .cast<NativeFunction<Double Function(Double)>>()
          .asFunction<double Function(double)>()(a[0]),
      2 => p
          .cast<NativeFunction<Double Function(Double, Double)>>()
          .asFunction<double Function(double, double)>()(a[0], a[1]),
      3 => p
              .cast<NativeFunction<Double Function(Double, Double, Double)>>()
              .asFunction<double Function(double, double, double)>()(
          a[0], a[1], a[2]),
      10 => p.cast<NativeFunction<_DManyN>>().asFunction<
              double Function(double, double, double, double, double, double,
                  double, double, double, double)>()(
          a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9]),
      12 => p
              .cast<
                  NativeFunction<
                      Double Function(
                          Double,
                          Double,
                          Double,
                          Double,
                          Double,
                          Double,
                          Double,
                          Double,
                          Double,
                          Double,
                          Double,
                          Double)>>()
              .asFunction<
                  double Function(
                      double,
                      double,
                      double,
                      double,
                      double,
                      double,
                      double,
                      double,
                      double,
                      double,
                      double,
                      double)>()(a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7],
          a[8], a[9], a[10], a[11]),
      _ => throw ArgumentError(a.length),
    };
  }

  @override
  double f(List<double> a) {
    final p = fn;
    return switch (a.length) {
      2 => p
          .cast<NativeFunction<Float Function(Float, Float)>>()
          .asFunction<double Function(double, double)>()(a[0], a[1]),
      11 => p
              .cast<
                  NativeFunction<
                      Float Function(Float, Float, Float, Float, Float, Float,
                          Float, Float, Float, Float, Float)>>()
              .asFunction<
                  double Function(double, double, double, double, double,
                      double, double, double, double, double, double)>()(
          a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9], a[10]),
      _ => throw ArgumentError(a.length),
    };
  }

  @override
  double ffi(double a, double b, int c) => fn
      .cast<NativeFunction<Float Function(Float, Float, Uint32)>>()
      .asFunction<double Function(double, double, int)>()(a, b, c);

  @override
  double dIdId(int a, double b, int c, double d) => fn
      .cast<NativeFunction<Double Function(Int64, Double, Int64, Double)>>()
      .asFunction<double Function(int, double, int, double)>()(a, b, c, d);

  @override
  int alloc(int size) {
    final p = pkgffi.calloc<Uint8>(size == 0 ? 1 : size);
    _allocs.add(p);
    return p.address;
  }

  Pointer<Uint8> _p(int a) => Pointer<Uint8>.fromAddress(a);
  @override
  int read8(int address) => _p(address).value;
  @override
  int read32(int address) => _p(address).cast<Uint32>().value;
  @override
  int read64(int address) => _p(address).cast<Int64>().value;
  @override
  double readF64(int address) => _p(address).cast<Double>().value;
  @override
  void write8(int address, int value) => _p(address).value = value;
  @override
  void write32(int address, int value) =>
      _p(address).cast<Uint32>().value = value;
  @override
  void write64(int address, int value) =>
      _p(address).cast<Int64>().value = value;
}

void main() {
  test('RV64 compiler: annotated and debugged register allocation', () {
    // Every case compiles with the annotations and the debug output of the
    // register allocator (formatting virtual registers, register homes,
    // rounding modes...).
    for (final c in rv64CompilerCases) {
      final code = CodeHolder(env: _simEnv);
      final log = StringLogger();
      code.setLogger(log);
      final cc = rv.RVCompiler(env: code.env, labelManager: code.labelManager)
        ..setLogger(log)
        ..diagnosticOptions =
            DiagnosticOptions.kRAAnnotate | DiagnosticOptions.kRADebugAll;
      c.compile(cc, _SimCallees(RV64Sim()));
      cc.finalize();
      cc.serializeToAssembler(rv.RV64Assembler(code));
      expect(log.content, contains('[build_cfg_nodes]'), reason: c.name);
    }
  });

  group('RV64 compiler (simulated)', () {
    for (final c in rv64CompilerCases) {
      test(c.name, () {
        final sim = RV64Sim();
        final fns = _SimCallees(sim);
        final log = StringLogger();
        try {
          final code = _compile(c, _simEnv, fns, log);
          c.run(_SimExec(sim, sim.load(code)));
        } catch (e) {
          printOnFailure(log.content);
          rethrow;
        }
      });
    }
  }, skip: hostIsRiscv64 ? 'executed natively on RISC-V 64 hosts' : false);

  group('RV64 compiler (JIT)', () {
    late JitRuntime rt;
    late _NativeCallees fns;
    setUpAll(() {
      rt = JitRuntime();
      fns = _NativeCallees();
    });
    tearDownAll(() => rt.dispose());

    for (final c in rv64CompilerCases) {
      test(c.name, () {
        final log = StringLogger();
        final code = _compile(c, rt.environment, fns, log);
        final fn = rt.add(code);
        final exec = _NativeExec(fn.pointer);
        try {
          c.run(exec);
        } catch (e) {
          printOnFailure(log.content);
          rethrow;
        } finally {
          exec.dispose();
        }
      });
    }
  }, skip: skipUnlessRiscv64Host);
}
