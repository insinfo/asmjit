// Executes JIT-compiled RISC-V 64 code on RISC-V 64 hosts (Linux riscv64;
// the linux-riscv64 CI job runs it under QEMU): integer arithmetic and
// 64-bit constants, the M and A extensions, loads and stores, branches,
// calls, F/D arithmetic, conversions and rounding modes, CSRs, compressed
// code, sections. On other hosts only the code generation runs (every case
// is assembled), the execution is skipped.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;
import 'package:ffi/ffi.dart' as pkgffi;
import 'package:test/test.dart';

import '../support/host.dart';

typedef _I0N = Int64 Function();
typedef _I0D = int Function();
typedef _I1N = Int64 Function(Int64);
typedef _I1D = int Function(int);
typedef _I2N = Int64 Function(Int64, Int64);
typedef _I2D = int Function(int, int);
typedef _P1N = Int64 Function(Pointer<Void>);
typedef _P1D = int Function(Pointer<Void>);
typedef _P2N = Int64 Function(Pointer<Void>, Int64);
typedef _P2D = int Function(Pointer<Void>, int);
typedef _P3N = Int64 Function(Pointer<Void>, Int64, Int64);
typedef _P3D = int Function(Pointer<Void>, int, int);
typedef _D2N = Double Function(Double, Double);
typedef _D2D = double Function(double, double);
typedef _D3N = Double Function(Double, Double, Double);
typedef _D3D = double Function(double, double, double);
typedef _F2N = Float Function(Float, Float);
typedef _F2D = double Function(double, double);
typedef _DtoIN = Int64 Function(Double);
typedef _DtoID = int Function(double);
typedef _D2toIN = Int64 Function(Double, Double);
typedef _D2toID = int Function(double, double);
typedef _ItoDN = Double Function(Int64);
typedef _ItoDD = double Function(int);
typedef _DtoDN = Double Function(Double);
typedef _DtoDD = double Function(double);

typedef _Build = void Function(rv.RV64Assembler a);

/// A JIT function of the test: its code ([build]) and the checks of its
/// execution ([run], given its address).
class _Case {
  final String name;
  final _Build build;
  final void Function(Pointer<Void> fn) run;
  final bool compress;
  const _Case(this.name, this.build, this.run, {this.compress = false});
}

final _mask64 = (BigInt.one << 64) - BigInt.one;
BigInt _u(int v) => BigInt.from(v) & _mask64;
BigInt _s(int v) => BigInt.from(v);
int _hi64(BigInt p) => (p >> 64).toSigned(64).toInt();
int _sext32(int v) => v.toSigned(32);
int _u32(int v) => v & 0xFFFFFFFF;

/// The M extension, as the ISA manual specifies it (division by zero and
/// overflow included).
int _mExt(String op, int a, int b) {
  const min = -0x8000000000000000;
  switch (op) {
    case 'mul':
      return a * b;
    case 'mulh':
      return _hi64(_s(a) * _s(b));
    case 'mulhu':
      return _hi64(_u(a) * _u(b));
    case 'mulhsu':
      return _hi64(_s(a) * _u(b));
    case 'div':
      if (b == 0) return -1;
      if (a == min && b == -1) return min;
      return a ~/ b;
    case 'divu':
      if (b == 0) return -1;
      return (_u(a) ~/ _u(b)).toSigned(64).toInt();
    case 'rem':
      if (b == 0) return a;
      if (a == min && b == -1) return 0;
      return a.remainder(b);
    case 'remu':
      if (b == 0) return a;
      return (_u(a).remainder(_u(b))).toSigned(64).toInt();
    case 'mulw':
      return _sext32(a * b);
    case 'divw':
      final x = _sext32(a), y = _sext32(b);
      if (y == 0) return -1;
      if (x == -0x80000000 && y == -1) return x;
      return _sext32(x ~/ y);
    case 'divuw':
      final x = _u32(a), y = _u32(b);
      if (y == 0) return -1;
      return _sext32(x ~/ y);
    case 'remw':
      final x = _sext32(a), y = _sext32(b);
      if (y == 0) return x;
      if (x == -0x80000000 && y == -1) return 0;
      return _sext32(x.remainder(y));
    case 'remuw':
      final x = _u32(a), y = _u32(b);
      if (y == 0) return _sext32(x);
      return _sext32(x.remainder(y));
  }
  throw ArgumentError(op);
}

const _mOperands = [
  (7, 3),
  (-7, 3),
  (7, -3),
  (-7, -3),
  (0x123456789ABCDEF, 0x7FFF),
  (-0x8000000000000000, -1),
  (-0x8000000000000000, 1),
  (0x7FFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF),
  (-1, -1),
  (5, 0),
  (-5, 0),
  (0x80000000, 0xFFFFFFFF),
  (-0x80000000, -1),
];

int _call0(Pointer<Void> fn) =>
    fn.cast<NativeFunction<_I0N>>().asFunction<_I0D>()();
int _call1(Pointer<Void> fn, int a) =>
    fn.cast<NativeFunction<_I1N>>().asFunction<_I1D>()(a);
int _call2(Pointer<Void> fn, int a, int b) =>
    fn.cast<NativeFunction<_I2N>>().asFunction<_I2D>()(a, b);
double _callD2(Pointer<Void> fn, double a, double b) =>
    fn.cast<NativeFunction<_D2N>>().asFunction<_D2D>()(a, b);

int _nativeTriple(int x) => 3 * x;

/// Stores [bytes] in a new native buffer for [body].
void _withBuffer(List<int> bytes, void Function(Pointer<Uint8> p) body) {
  final p = pkgffi.calloc<Uint8>(bytes.length);
  try {
    p.asTypedList(bytes.length).setAll(0, bytes);
    body(p);
  } finally {
    pkgffi.calloc.free(p);
  }
}

double _f32(double v) => (Float32List(1)..[0] = v)[0];

int _bitsOf(double v) => (ByteData(8)..setFloat64(0, v)).getInt64(0);

List<_Case> _cases() {
  final cases = <_Case>[];

  cases.add(_Case('add a0, a0, a1', (a) {
    a.add(rv.a0, rv.a0, rv.a1);
    a.ret();
  }, (fn) {
    expect(_call2(fn, 40, 2), 42);
    expect(_call2(fn, -5, 3), -2);
    expect(_call2(fn, 0x7FFFFFFFFFFFFFFF, 1), -0x8000000000000000);
  }));

  // 64-bit constants (li).
  const constants = [
    0, 1, -1, 2047, -2048, 0x800, 0x7FFFFFFF, -0x80000000, 0x80000000, //
    0xFFFFFFFF, 0x100000000, 0x123456789ABCDEF0, 0x7FFFFFFFFFFFFFFF,
    -0x8000000000000000, 0x0000FFFF00000000, -0x0123456789ABCDEF,
    0x5555555555555555, 0x00FF00FF00FF00FF, 0x17FF, 0x3FF00000000000,
  ];
  for (final c in constants) {
    cases.add(_Case('li a0, $c', (a) {
      a.li(rv.a0, c);
      a.ret();
    }, (fn) => expect(_call0(fn), c)));
    cases.add(_Case('li t3, $c (compressed)', (a) {
      a.li(rv.t3, c);
      a.mv(rv.a0, rv.t3);
      a.ret();
    }, (fn) => expect(_call0(fn), c), compress: true));
  }

  // Loop with labels: sum of 1..n.
  void sumLoop(rv.RV64Assembler a) {
    final loop = a.newLabel(), done = a.newLabel();
    a.li(rv.a1, 0);
    a.beqz(rv.a0, done);
    a.bind(loop);
    a.add(rv.a1, rv.a1, rv.a0);
    a.addi(rv.a0, rv.a0, -1);
    a.bnez(rv.a0, loop);
    a.bind(done);
    a.mv(rv.a0, rv.a1);
    a.ret();
  }

  void checkSum(Pointer<Void> fn) {
    expect(_call1(fn, 0), 0);
    expect(_call1(fn, 10), 55);
    expect(_call1(fn, 1000), 500500);
  }

  cases.add(_Case('loop (sum 1..n)', sumLoop, checkSum));
  cases.add(
      _Case('loop (sum 1..n, compressed)', sumLoop, checkSum, compress: true));

  // Integer ALU, shifts and comparisons.
  final alu = <String, (_Build, int Function(int, int))>{
    'sub': ((a) => a.sub(rv.a0, rv.a0, rv.a1), (x, y) => x - y),
    'and': ((a) => a.and_(rv.a0, rv.a0, rv.a1), (x, y) => x & y),
    'or': ((a) => a.or_(rv.a0, rv.a0, rv.a1), (x, y) => x | y),
    'xor': ((a) => a.xor_(rv.a0, rv.a0, rv.a1), (x, y) => x ^ y),
    'sll': ((a) => a.sll(rv.a0, rv.a0, rv.a1), (x, y) => x << (y & 63)),
    'srl': ((a) => a.srl(rv.a0, rv.a0, rv.a1), (x, y) => x >>> (y & 63)),
    'sra': ((a) => a.sra(rv.a0, rv.a0, rv.a1), (x, y) => x >> (y & 63)),
    'slt': ((a) => a.slt(rv.a0, rv.a0, rv.a1), (x, y) => x < y ? 1 : 0),
    'sltu': (
      (a) => a.sltu(rv.a0, rv.a0, rv.a1),
      (x, y) => _u(x) < _u(y) ? 1 : 0
    ),
    'addw': ((a) => a.addw(rv.a0, rv.a0, rv.a1), (x, y) => _sext32(x + y)),
    'subw': ((a) => a.subw(rv.a0, rv.a0, rv.a1), (x, y) => _sext32(x - y)),
    'sllw': (
      (a) => a.sllw(rv.a0, rv.a0, rv.a1),
      (x, y) => _sext32(x << (y & 31))
    ),
    'srlw': (
      (a) => a.srlw(rv.a0, rv.a0, rv.a1),
      (x, y) => _sext32(_u32(x) >> (y & 31))
    ),
    'sraw': (
      (a) => a.sraw(rv.a0, rv.a0, rv.a1),
      (x, y) => _sext32(x) >> (y & 31)
    ),
    'addi -2048': ((a) => a.addi(rv.a0, rv.a0, -2048), (x, _) => x - 2048),
    'andi 0x7F0': ((a) => a.andi(rv.a0, rv.a0, 0x7F0), (x, _) => x & 0x7F0),
    'ori -16': ((a) => a.ori(rv.a0, rv.a0, -16), (x, _) => x | -16),
    'xori -1 (not)': ((a) => a.not_(rv.a0, rv.a0), (x, _) => ~x),
    'neg': ((a) => a.neg(rv.a0, rv.a0), (x, _) => -x),
    'negw': ((a) => a.negw(rv.a0, rv.a0), (x, _) => _sext32(-x)),
    'slli 63': ((a) => a.slli(rv.a0, rv.a0, 63), (x, _) => x << 63),
    'srli 13': ((a) => a.srli(rv.a0, rv.a0, 13), (x, _) => x >>> 13),
    'srai 40': ((a) => a.srai(rv.a0, rv.a0, 40), (x, _) => x >> 40),
    'slliw 31': ((a) => a.slliw(rv.a0, rv.a0, 31), (x, _) => _sext32(x << 31)),
    'srliw 3': (
      (a) => a.srliw(rv.a0, rv.a0, 3),
      (x, _) => _sext32(_u32(x) >> 3)
    ),
    'sraiw 31': ((a) => a.sraiw(rv.a0, rv.a0, 31), (x, _) => _sext32(x) >> 31),
    'addiw 1': ((a) => a.addiw(rv.a0, rv.a0, 1), (x, _) => _sext32(x + 1)),
    'slti -1': ((a) => a.slti(rv.a0, rv.a0, -1), (x, _) => x < -1 ? 1 : 0),
    'sltiu -1': (
      (a) => a.sltiu(rv.a0, rv.a0, -1),
      (x, _) => _u(x) < _u(-1) ? 1 : 0
    ),
    'seqz': ((a) => a.seqz(rv.a0, rv.a0), (x, _) => x == 0 ? 1 : 0),
    'snez': ((a) => a.snez(rv.a0, rv.a0), (x, _) => x != 0 ? 1 : 0),
    'sltz': ((a) => a.sltz(rv.a0, rv.a0), (x, _) => x < 0 ? 1 : 0),
    'sgtz': ((a) => a.sgtz(rv.a0, rv.a0), (x, _) => x > 0 ? 1 : 0),
    'sext.w': ((a) => a.sext_w(rv.a0, rv.a0), (x, _) => _sext32(x)),
    'zext.b': ((a) => a.zext_b(rv.a0, rv.a0), (x, _) => x & 0xFF),
    'lui + auipc - auipc': (
      (a) {
        a.lui(rv.a0, 0xABCDE);
        a.auipc(rv.t0, 0x12345);
        a.auipc(rv.t1, 0x12345);
        a.sub(rv.t0, rv.t0, rv.t1); // -4
        a.add(rv.a0, rv.a0, rv.t0);
      },
      (x, _) => _sext32(0xABCDE000) - 4
    ),
  };
  const aluOperands = [
    (0, 0),
    (1, 1),
    (-1, 63),
    (0x123456789ABCDEF0, 7),
    (-0x8000000000000000, 64 + 5),
    (0x7FFFFFFF, 1),
    (0x80000000, 33),
    (-12345, -3),
  ];
  for (final MapEntry(key: name, value: (build, ref)) in alu.entries) {
    cases.add(_Case(name, (a) {
      build(a);
      a.ret();
    }, (fn) {
      for (final (x, y) in aluOperands) {
        expect(_call2(fn, x, y), ref(x, y), reason: '$name($x, $y)');
      }
    }));
  }

  // M extension.
  for (final op in [
    'mul', 'mulh', 'mulhu', 'mulhsu', 'div', 'divu', 'rem', 'remu', //
    'mulw', 'divw', 'divuw', 'remw', 'remuw',
  ]) {
    cases.add(_Case('M: $op', (a) {
      a.emit(rv.rvStringToInstId(op), [rv.a0, rv.a0, rv.a1]);
      a.ret();
    }, (fn) {
      for (final (x, y) in _mOperands) {
        expect(_call2(fn, x, y), _mExt(op, x, y), reason: '$op($x, $y)');
      }
    }));
  }

  // Branches (and their aliases): f(a, b) = cond ? 1 : 0.
  final branches = <String, bool Function(int, int)>{
    'beq': (x, y) => x == y,
    'bne': (x, y) => x != y,
    'blt': (x, y) => x < y,
    'bge': (x, y) => x >= y,
    'bltu': (x, y) => _u(x) < _u(y),
    'bgeu': (x, y) => _u(x) >= _u(y),
    'bgt': (x, y) => x > y,
    'ble': (x, y) => x <= y,
    'bgtu': (x, y) => _u(x) > _u(y),
    'bleu': (x, y) => _u(x) <= _u(y),
  };
  const branchOperands = [
    (0, 0), (1, 2), (2, 1), (-1, 1), (1, -1), (-5, -5), //
    (-0x8000000000000000, 0x7FFFFFFFFFFFFFFF),
  ];
  for (final MapEntry(key: name, value: ref) in branches.entries) {
    for (final forward in [true, false]) {
      cases.add(_Case('$name ${forward ? 'forward' : 'backward'}', (a) {
        final taken = a.newLabel(), start = a.newLabel();
        if (!forward) {
          a.j(start);
          a.bind(taken);
          a.li(rv.a0, 1);
          a.ret();
          a.bind(start);
        }
        a.emit(rv.rvStringToInstId(name), [rv.a0, rv.a1, taken]);
        a.li(rv.a0, 0);
        a.ret();
        if (forward) {
          a.bind(taken);
          a.li(rv.a0, 1);
          a.ret();
        }
      }, (fn) {
        for (final (x, y) in branchOperands) {
          expect(_call2(fn, x, y), ref(x, y) ? 1 : 0, reason: '$name $x, $y');
        }
      }));
    }
  }
  final zeroBranches = <String, bool Function(int)>{
    'beqz': (x) => x == 0,
    'bnez': (x) => x != 0,
    'bltz': (x) => x < 0,
    'bgez': (x) => x >= 0,
    'bgtz': (x) => x > 0,
    'blez': (x) => x <= 0,
  };
  for (final MapEntry(key: name, value: ref) in zeroBranches.entries) {
    cases.add(_Case(name, (a) {
      final taken = a.newLabel();
      a.emit(rv.rvStringToInstId(name), [rv.a0, taken]);
      a.li(rv.a0, 0);
      a.ret();
      a.bind(taken);
      a.li(rv.a0, 1);
      a.ret();
    }, (fn) {
      for (final x in [0, 1, -1, 0x7FFFFFFFFFFFFFFF, -0x8000000000000000]) {
        expect(_call1(fn, x), ref(x) ? 1 : 0, reason: '$name $x');
      }
    }));
  }

  // Loads and stores through a pointer.
  final loadBytes = [
    for (var i = 0; i < 32; i++) (i * 37 + 0x85) & 0xFF,
  ];
  final bd = ByteData.sublistView(Uint8List.fromList(loadBytes));
  final loads = <String, (int, int)>{
    'lb': (3, bd.getInt8(3)),
    'lbu': (3, bd.getUint8(3)),
    'lh': (6, bd.getInt16(6, Endian.little)),
    'lhu': (6, bd.getUint16(6, Endian.little)),
    'lw': (12, bd.getInt32(12, Endian.little)),
    'lwu': (12, bd.getUint32(12, Endian.little)),
    'ld': (24, bd.getInt64(24, Endian.little)),
  };
  for (final MapEntry(key: name, value: (off, expected)) in loads.entries) {
    cases.add(_Case('$name $off(a0)', (a) {
      // Through a base 2048 bytes before the data: the largest negative
      // offset.
      a.addi(rv.t0, rv.a0, 2047);
      a.addi(rv.t0, rv.t0, 1);
      a.emit(rv.rvStringToInstId(name), [rv.a0, rv.ptr(rv.t0, off - 2048)]);
      a.ret();
    }, (fn) {
      _withBuffer(loadBytes, (p) {
        final f = fn.cast<NativeFunction<_P1N>>().asFunction<_P1D>();
        expect(f(p.cast()), expected);
      });
    }));
  }
  cases.add(_Case('sb/sh/sw/sd', (a) {
    a.sb(rv.a1, rv.ptr(rv.a0, 1));
    a.sh(rv.a1, rv.ptr(rv.a0, 2));
    a.sw(rv.a1, rv.ptr(rv.a0, 4));
    a.sd(rv.a1, rv.ptr(rv.a0, 8));
    a.srli(rv.a1, rv.a1, 8);
    a.sd(rv.a1, rv.ptr(rv.a0, 2047 - 7));
    a.li(rv.a0, 0);
    a.ret();
  }, (fn) {
    _withBuffer(List.filled(2048, 0), (p) {
      final f = fn.cast<NativeFunction<_P2N>>().asFunction<_P2D>();
      const v = 0x1122334455667788;
      expect(f(p.cast(), v), 0);
      final b = ByteData.sublistView(p.asTypedList(2048));
      expect(b.getUint8(0), 0);
      expect(b.getUint8(1), 0x88);
      expect(b.getUint16(2, Endian.little), 0x7788);
      expect(b.getUint32(4, Endian.little), 0x55667788);
      expect(b.getInt64(8, Endian.little), v);
      expect(b.getInt64(2040, Endian.little), v >>> 8);
    });
  }));

  // A extension.
  final amos = <String, (int Function(int, int), bool)>{
    'amoadd.d': ((m, v) => m + v, false),
    'amoswap.d.aq': ((m, v) => v, false),
    'amoand.d.rl': ((m, v) => m & v, false),
    'amoor.d.aqrl': ((m, v) => m | v, false),
    'amoxor.d': ((m, v) => m ^ v, false),
    'amomax.d': ((m, v) => m > v ? m : v, false),
    'amomin.d': ((m, v) => m < v ? m : v, false),
    'amomaxu.d': ((m, v) => _u(m) > _u(v) ? m : v, false),
    'amominu.d': ((m, v) => _u(m) < _u(v) ? m : v, false),
    'amoadd.w': ((m, v) => m + v, true),
    'amoswap.w': ((m, v) => v, true),
    'amomax.w': ((m, v) => _sext32(m) > _sext32(v) ? m : v, true),
    'amominu.w': ((m, v) => _u32(m) < _u32(v) ? m : v, true),
  };
  for (final MapEntry(key: name, value: (op, word)) in amos.entries) {
    cases.add(_Case(name, (a) {
      a.emit(rv.rvStringToInstId(name), [rv.a2, rv.a1, rv.ptr(rv.a0)]);
      a.mv(rv.a0, rv.a2);
      a.ret();
    }, (fn) {
      final f = fn.cast<NativeFunction<_P2N>>().asFunction<_P2D>();
      for (final (m, v) in [
        (5, 3),
        (-7, 100),
        (0x7FFFFFFF00000001, -2),
        (0x80000000, 0x7FFFFFFF)
      ]) {
        final p = pkgffi.calloc<Int64>(2);
        try {
          p[0] = m;
          p[1] = 0x0BADF00D;
          final old = f(p.cast(), v);
          if (word) {
            expect(old, _sext32(m), reason: '$name old');
            expect(_u32(p[0]), _u32(op(m, v)), reason: '$name mem');
            expect(p[0] >> 32, m >> 32, reason: '$name upper word kept');
          } else {
            expect(old, m, reason: '$name old');
            expect(p[0], op(m, v), reason: '$name mem');
          }
          expect(p[1], 0x0BADF00D);
        } finally {
          pkgffi.calloc.free(p);
        }
      }
    }));
  }
  cases.add(_Case('lr.d/sc.d compare-and-swap', (a) {
    // cas(p, expected, desired): the old value.
    final retry = a.newLabel(), done = a.newLabel();
    a.bind(retry);
    a.lr_d_aqrl(rv.a3, rv.ptr(rv.a0));
    a.bne(rv.a3, rv.a1, done);
    a.sc_d_aqrl(rv.a4, rv.a2, rv.ptr(rv.a0));
    a.bnez(rv.a4, retry);
    a.bind(done);
    a.mv(rv.a0, rv.a3);
    a.ret();
  }, (fn) {
    final f = fn.cast<NativeFunction<_P3N>>().asFunction<_P3D>();
    final p = pkgffi.calloc<Int64>(1);
    try {
      p.value = 10;
      expect(f(p.cast(), 10, 20), 10);
      expect(p.value, 20);
      expect(f(p.cast(), 10, 30), 20);
      expect(p.value, 20);
    } finally {
      pkgffi.calloc.free(p);
    }
  }));
  cases.add(_Case('lr.w/sc.w increment', (a) {
    final retry = a.newLabel();
    a.bind(retry);
    a.lr_w(rv.a3, rv.ptr(rv.a0));
    a.addiw(rv.a3, rv.a3, 1);
    a.sc_w(rv.a4, rv.a3, rv.ptr(rv.a0));
    a.bnez(rv.a4, retry);
    a.mv(rv.a0, rv.a3);
    a.ret();
  }, (fn) {
    final f = fn.cast<NativeFunction<_P1N>>().asFunction<_P1D>();
    final p = pkgffi.calloc<Int32>(1);
    try {
      p.value = 0x7FFFFFFF;
      expect(f(p.cast()), -0x80000000);
      expect(p.value, -0x80000000);
    } finally {
      pkgffi.calloc.free(p);
    }
  }));

  // Calls.
  cases.add(_Case('call / tail / jal / jalr to local functions', (a) {
    // f(x) = sq(x) + twice(x) + 1, sq by `call`, twice by `jal ra` and
    // `jalr` through `la`, the epilogue by `tail`.
    final sq = a.newLabel(), twice = a.newLabel(), epilog = a.newLabel();
    a.addi(rv.sp, rv.sp, -32);
    a.sd(rv.ra, rv.ptr(rv.sp, 24));
    a.sd(rv.s0, rv.ptr(rv.sp, 16));
    a.sd(rv.s1, rv.ptr(rv.sp, 8));
    a.mv(rv.s0, rv.a0);
    a.call(sq);
    a.mv(rv.s1, rv.a0);
    a.mv(rv.a0, rv.s0);
    a.jal(rv.ra, twice);
    a.add(rv.s1, rv.s1, rv.a0);
    a.mv(rv.a0, rv.s0);
    a.la(rv.t2, twice);
    a.jalr(rv.ra, rv.ptr(rv.t2));
    a.add(rv.a0, rv.a0, rv.s1);
    a.addi(rv.a0, rv.a0, 1);
    a.tail(epilog);
    a.bind(sq);
    a.mul(rv.a0, rv.a0, rv.a0);
    a.ret();
    a.bind(twice);
    a.slli(rv.a0, rv.a0, 1);
    a.jr(rv.ra);
    a.bind(epilog);
    a.ld(rv.s1, rv.ptr(rv.sp, 8));
    a.ld(rv.s0, rv.ptr(rv.sp, 16));
    a.ld(rv.ra, rv.ptr(rv.sp, 24));
    a.addi(rv.sp, rv.sp, 32);
    a.ret();
  }, (fn) {
    for (final x in [0, 1, 7, -3, 1000]) {
      expect(_call1(fn, x), x * x + 4 * x + 1);
    }
  }));
  final native =
      Pointer.fromFunction<Int64 Function(Int64)>(_nativeTriple, 0).address;
  cases.add(_Case('jalr to a native function', (a) {
    a.addi(rv.sp, rv.sp, -16);
    a.sd(rv.ra, rv.ptr(rv.sp, 8));
    a.addi(rv.a0, rv.a0, 1);
    a.li(rv.t0, native);
    a.jalr(rv.ra, rv.ptr(rv.t0));
    a.addi(rv.a0, rv.a0, 2);
    a.ld(rv.ra, rv.ptr(rv.sp, 8));
    a.addi(rv.sp, rv.sp, 16);
    a.ret();
  }, (fn) {
    expect(_call1(fn, 5), 20);
    expect(_call1(fn, -1), 2);
  }));

  // Sections, la and data.
  cases.add(_Case('la into a .data section', (a) {
    final data = a.code.newSection('.data', SectionFlags.none, alignment: 8);
    final table = a.newLabel();
    a.la(rv.t0, table);
    a.slli(rv.a0, rv.a0, 3);
    a.add(rv.t0, rv.t0, rv.a0);
    a.ld(rv.a0, rv.ptr(rv.t0));
    a.ret();
    a.section(data);
    a.bind(table);
    for (final v in [11, -22, 0x123456789ABCDEF, 44]) {
      a.embedUInt64(v);
    }
  }, (fn) {
    expect(_call1(fn, 0), 11);
    expect(_call1(fn, 1), -22);
    expect(_call1(fn, 2), 0x123456789ABCDEF);
    expect(_call1(fn, 3), 44);
  }));
  cases.add(_Case('jump table (embedLabelDelta)', (a) {
    final table = a.newLabel();
    final targets = [for (var i = 0; i < 3; i++) a.newLabel()];
    a.la(rv.t0, table);
    a.slli(rv.t1, rv.a0, 2);
    a.add(rv.t1, rv.t1, rv.t0);
    a.lw(rv.t1, rv.ptr(rv.t1));
    a.add(rv.t0, rv.t0, rv.t1);
    a.jr(rv.t0);
    for (final (i, t) in targets.indexed) {
      a.bind(t);
      a.li(rv.a0, 100 + i);
      a.ret();
    }
    a.align(AlignMode.data, 4);
    a.bind(table);
    for (final t in targets) {
      a.embedLabelDelta(t, table, 4);
    }
  }, (fn) {
    expect(_call1(fn, 0), 100);
    expect(_call1(fn, 1), 101);
    expect(_call1(fn, 2), 102);
  }));

  // Fences, alignment and compressed instructions.
  cases.add(_Case('fence, fence.i, pause, align', (a) {
    a.fence(rv.RVFence.kRW, rv.RVFence.kRW);
    a.fence_tso();
    a.fence_i();
    a.pause();
    a.c_li(rv.a0, 7);
    a.align(AlignMode.code, 32);
    a.c_addi(rv.a0, 5);
    a.align(AlignMode.code, 16);
    a.nop();
    a.ret();
  }, (fn) => expect(_call0(fn), 12)));
  cases.add(_Case('explicit compressed instructions', (a) {
    // f(a, b) = ((a + b) << 2) - b + 31 ... in RVC.
    final skip = a.newLabel();
    a.c_add(rv.a0, rv.a1);
    a.c_slli(rv.a0, 2);
    a.c_mv(rv.a2, rv.a1);
    a.c_sub(rv.a0, rv.a2);
    a.c_addi(rv.a0, 31);
    a.c_beqz(rv.a2, skip);
    a.c_addiw(rv.a0, 0);
    a.bind(skip);
    a.c_addi16sp(rv.sp, -16);
    a.c_sdsp(rv.a0, rv.ptr(rv.sp, 8));
    a.c_ldsp(rv.a3, rv.ptr(rv.sp, 8));
    a.c_addi4spn(rv.a4, rv.sp, 8);
    a.c_ld(rv.a5, rv.ptr(rv.a4));
    a.c_addi16sp(rv.sp, 16);
    a.c_mv(rv.a0, rv.a5);
    a.c_jr(rv.ra);
  }, (fn) {
    int ref(int x, int y) {
      final r = ((x + y) << 2) - y + 31;
      return y != 0 ? _sext32(r) : r;
    }

    for (final (x, y) in [(1, 2), (-100, 0), (0x40000000, 0x40000000)]) {
      expect(_call2(fn, x, y), ref(x, y));
    }
  }));

  // F and D.
  final dOps = <String, double Function(double, double)>{
    'fadd.d': (x, y) => x + y,
    'fsub.d': (x, y) => x - y,
    'fmul.d': (x, y) => x * y,
    'fdiv.d': (x, y) => x / y,
    'fmin.d': (x, y) => x < y ? x : y,
    'fmax.d': (x, y) => x > y ? x : y,
    'fsgnj.d': (x, y) => y.isNegative ? -x.abs() : x.abs(),
    'fsgnjn.d': (x, y) => y.isNegative ? x.abs() : -x.abs(),
    'fsgnjx.d': (x, y) => y.isNegative ? -x : x,
  };
  for (final MapEntry(key: name, value: ref) in dOps.entries) {
    cases.add(_Case(name, (a) {
      a.emit(rv.rvStringToInstId(name), [rv.fa0, rv.fa0, rv.fa1]);
      a.ret();
    }, (fn) {
      for (final (x, y) in [(1.5, 2.25), (-3.0, 0.5), (1e300, 1e10)]) {
        expect(_callD2(fn, x, y), ref(x, y), reason: '$name($x, $y)');
      }
    }));
  }
  cases.add(_Case('fsqrt.d, fneg.d, fabs.d, fmv.d', (a) {
    a.fsqrt_d(rv.ft0, rv.fa0);
    a.fneg_d(rv.ft1, rv.fa1);
    a.fabs_d(rv.ft1, rv.ft1);
    a.fmv_d(rv.ft2, rv.ft1);
    a.fadd_d(rv.fa0, rv.ft0, rv.ft2);
    a.ret();
  }, (fn) {
    expect(_callD2(fn, 16.0, -2.5), 6.5);
    expect(_callD2(fn, 2.0, 3.0), 1.4142135623730951 + 3.0);
  }));
  final fused = <String, double Function(double, double, double)>{
    'fmadd.d': (x, y, z) => x * y + z,
    'fmsub.d': (x, y, z) => x * y - z,
    'fnmadd.d': (x, y, z) => -(x * y) - z,
    'fnmsub.d': (x, y, z) => -(x * y) + z,
  };
  for (final MapEntry(key: name, value: ref) in fused.entries) {
    cases.add(_Case(name, (a) {
      a.emit(rv.rvStringToInstId(name), [rv.fa0, rv.fa0, rv.fa1, rv.fa2]);
      a.ret();
    }, (fn) {
      final f = fn.cast<NativeFunction<_D3N>>().asFunction<_D3D>();
      // Exact products, so the fused result equals the reference.
      for (final (x, y, z) in [(1.5, 2.0, 0.25), (-3.0, 4.0, 10.0)]) {
        expect(f(x, y, z), ref(x, y, z), reason: '$name($x, $y, $z)');
      }
    }));
  }
  cases.add(_Case('F: fadd.s, fmul.s, fcvt.d.s, fcvt.s.d', (a) {
    a.fadd_s(rv.ft0, rv.fa0, rv.fa1);
    a.fmul_s(rv.ft0, rv.ft0, rv.fa1);
    a.fcvt_d_s(rv.ft1, rv.ft0);
    a.fcvt_s_d(rv.fa0, rv.ft1);
    a.ret();
  }, (fn) {
    final f = fn.cast<NativeFunction<_F2N>>().asFunction<_F2D>();
    expect(f(1.5, 2.0), 7.0);
    expect(f(0.1, 0.2), _f32(_f32(_f32(0.1) + _f32(0.2)) * _f32(0.2)));
  }));
  cases.add(_Case('feq.d, flt.d, fle.d', (a) {
    a.feq_d(rv.t0, rv.fa0, rv.fa1);
    a.flt_d(rv.t1, rv.fa0, rv.fa1);
    a.fle_d(rv.t2, rv.fa0, rv.fa1);
    a.slli(rv.t1, rv.t1, 1);
    a.slli(rv.t2, rv.t2, 2);
    a.or_(rv.a0, rv.t0, rv.t1);
    a.or_(rv.a0, rv.a0, rv.t2);
    a.ret();
  }, (fn) {
    final f = fn.cast<NativeFunction<_D2toIN>>().asFunction<_D2toID>();
    expect(f(1.0, 1.0), 1 | 4);
    expect(f(1.0, 2.0), 2 | 4);
    expect(f(2.0, 1.0), 0);
    expect(f(double.nan, 1.0), 0);
  }));
  cases.add(_Case('fclass.d', (a) {
    a.fclass_d(rv.a0, rv.fa0);
    a.ret();
  }, (fn) {
    final f = fn.cast<NativeFunction<_DtoIN>>().asFunction<_DtoID>();
    expect(f(double.negativeInfinity), 1 << 0);
    expect(f(-1.0), 1 << 1);
    expect(f(-0.0), 1 << 3);
    expect(f(0.0), 1 << 4);
    expect(f(5e-324), 1 << 5);
    expect(f(1.0), 1 << 6);
    expect(f(double.infinity), 1 << 7);
    expect(f(double.nan), anyOf(1 << 8, 1 << 9));
  }));
  // fcvt.l.d with every static rounding mode and with the dynamic one.
  final roundings = <rv.RVRoundingMode, int Function(double)>{
    rv.RVRoundingMode.rne: (x) {
      final r = x.roundToDouble();
      // Ties to even.
      return ((x - x.truncateToDouble()).abs() == 0.5 && r.toInt().isOdd)
          ? (r - x.sign).toInt()
          : r.toInt();
    },
    rv.RVRoundingMode.rtz: (x) => x.truncate(),
    rv.RVRoundingMode.rdn: (x) => x.floor(),
    rv.RVRoundingMode.rup: (x) => x.ceil(),
    rv.RVRoundingMode.rmm: (x) => x.round(),
  };
  for (final MapEntry(key: mode, value: ref) in roundings.entries) {
    cases.add(_Case('fcvt.l.d ${mode.name}', (a) {
      a.fcvt_l_d(rv.a0, rv.fa0, mode);
      a.ret();
    }, (fn) {
      final f = fn.cast<NativeFunction<_DtoIN>>().asFunction<_DtoID>();
      for (final x in [2.5, -2.5, 3.5, 1.7, -1.7, 0.0, 1e15 + 0.5]) {
        expect(f(x), ref(x), reason: 'fcvt.l.d $x, ${mode.name}');
      }
    }));
    cases.add(_Case('fsrm + fcvt.w.d dyn (${mode.name})', (a) {
      a.fsrmi(rv.t0, mode.value);
      a.fcvt_w_d(rv.a0, rv.fa0);
      a.fsrm(rv.zero, rv.t0);
      a.ret();
    }, (fn) {
      final f = fn.cast<NativeFunction<_DtoIN>>().asFunction<_DtoID>();
      for (final x in [2.5, -2.5, 1.7, -1.7]) {
        expect(f(x), ref(x), reason: 'fcvt.w.d $x, ${mode.name}');
      }
    }));
  }
  cases.add(_Case('fcvt.d.l, fcvt.d.lu, fcvt.d.w', (a) {
    a.fcvt_d_l(rv.ft0, rv.a0);
    a.fcvt_d_lu(rv.ft1, rv.a0);
    a.fcvt_d_w(rv.ft2, rv.a0);
    a.fadd_d(rv.fa0, rv.ft0, rv.ft1);
    a.fadd_d(rv.fa0, rv.fa0, rv.ft2);
    a.ret();
  }, (fn) {
    final f = fn.cast<NativeFunction<_ItoDN>>().asFunction<_ItoDD>();
    expect(f(5), 15.0);
    expect(f(-1), -1.0 + 18446744073709551615.0 - 1.0);
  }));
  cases.add(_Case('fmv.x.d, fmv.d.x, fld, fsd', (a) {
    a.fmv_x_d(rv.a0, rv.fa0);
    a.addi(rv.sp, rv.sp, -16);
    a.sd(rv.a0, rv.ptr(rv.sp, 0));
    a.fld(rv.ft0, rv.ptr(rv.sp, 0));
    a.fneg_d(rv.ft0, rv.ft0);
    a.fsd(rv.ft0, rv.ptr(rv.sp, 8));
    a.ld(rv.a0, rv.ptr(rv.sp, 8));
    a.addi(rv.sp, rv.sp, 16);
    a.fmv_d_x(rv.fa0, rv.a0);
    a.ret();
  }, (fn) {
    final f = fn.cast<NativeFunction<_DtoDN>>().asFunction<_DtoDD>();
    expect(f(1.25), -1.25);
    expect(_bitsOf(f(-0.0)), _bitsOf(0.0));
  }));
  cases.add(_Case('frflags after fdiv.d (fflags CSR)', (a) {
    a.csrw(rv.RVCsr.kFflags, rv.zero);
    a.fdiv_d(rv.ft0, rv.fa0, rv.fa1);
    a.frflags(rv.a0);
    a.csrrs(rv.a1, rv.RVCsr.kFflags, rv.zero);
    a.sub(rv.a1, rv.a1, rv.a0); // csrrs reads the same flags
    a.add(rv.a0, rv.a0, rv.a1);
    a.fsflags(rv.zero, rv.zero);
    a.ret();
  }, (fn) {
    final f = fn.cast<NativeFunction<_D2toIN>>().asFunction<_D2toID>();
    expect(f(1.0, 0.0), 0x08); // DZ
    expect(f(0.0, 0.0), 0x10); // NV
    expect(f(1.0, 3.0), 0x01); // NX
    expect(f(1.0, 2.0), 0);
  }));

  return cases;
}

void main() {
  final cases = _cases();

  group('RV64 code generation of the execution tests', () {
    // RV64_DUMP=<file>: writes the code of every case as assembly data
    // (`.byte`), to be disassembled with llvm-mc + llvm-objdump.
    test('every case assembles', () {
      final dumpPath = Platform.environment['RV64_DUMP'];
      final dump = StringBuffer();
      for (final c in cases) {
        final code = CodeHolder(env: const Environment(arch: Arch.riscv64));
        final a = rv.RV64Assembler(code);
        if (c.compress) a.encodingOptions |= EncodingOptions.kOptimizeForSize;
        a.diagnosticOptions |= DiagnosticOptions.kValidateAssembler;
        c.build(a);
        code.flatten();
        code.resolveCrossSectionFixups();
        expect(code.hasUnresolvedFixups, isFalse, reason: c.name);
        expect(code.text.buffer.length, greaterThan(0), reason: c.name);
        if (dumpPath != null) {
          final bytes = Uint8List(code.codeSize);
          code.copyFlattenedData(bytes);
          dump
            ..writeln('case${dump.length}_'
                '${c.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}:')
            ..writeln('.byte ${bytes.join(', ')}');
        }
      }
      if (dumpPath != null) File(dumpPath).writeAsStringSync(dump.toString());
    });
  });

  group('RV64 JIT execution', skip: skipUnlessRiscv64Host, () {
    late JitRuntime rt;
    setUpAll(() => rt = JitRuntime());
    tearDownAll(() => rt.dispose());

    for (final c in cases) {
      test(c.name, () {
        final code = CodeHolder(env: rt.environment);
        final a = rv.RV64Assembler(code);
        if (c.compress) a.encodingOptions |= EncodingOptions.kOptimizeForSize;
        c.build(a);
        final fn = rt.add(code);
        c.run(fn.pointer);
      });
    }
  });
}
