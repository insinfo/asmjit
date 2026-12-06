// A small RV64GC instruction-set simulator for the tests: it runs the code
// of the RISC-V backend on hosts that are not RISC-V 64 (the code also runs
// natively on the linux-riscv64 CI job, see test/support/host.dart).
//
// No upstream counterpart (upstream asmjit has no RISC-V backend). The
// decoder is driven by the instruction database of the backend
// (rv_inst_db.g.dart, generated from the official riscv-opcodes): the
// match/mask of every base instruction and where its operands are encoded;
// the semantics follow the RISC-V unprivileged ISA manual (RV64I, M, A, F,
// D, C, Zicsr). It checks what a caller can observe of the LP64D ABI: the
// callee-saved registers (`s0`-`s11`, `fs0`-`fs11`, `gp`, `tp`) and `sp`
// are restored, `sp` is 16-byte aligned at every call, and the host
// functions ([RV64Sim.addHostFunction]) clobber every caller-saved
// register, so code that relies on them across a call fails.
//
// Not modelled: floating-point exception flags, the rounding modes of the
// arithmetic (round to nearest even; the conversions to integers honour
// every mode), fused multiply-add (computed with one rounding in double,
// two for single precision), misaligned accesses and privileged state.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;

/// A failure of the simulated code: an invalid access, an illegal
/// instruction, a broken ABI rule or too many steps.
class RV64SimError implements Exception {
  final String message;
  RV64SimError(this.message);
  @override
  String toString() => 'RV64SimError: $message';
}

/// A decoded instruction: the name of its base instruction and the values
/// of its operands (registers, immediates, `base` + `offset` of memory).
class _Dec {
  final String name;
  final List<int> v;
  final int size;
  _Dec(this.name, this.v, this.size);
}

class _Pattern {
  final int match, mask, size;
  final rv.RVInstInfo info;
  final rv.RVInstForm form;
  _Pattern(this.match, this.mask, this.size, this.info, this.form);
}

final List<_Pattern> _patterns = () {
  final list = <_Pattern>[];
  for (final info in rv.kRVInstDb) {
    if (info.isPseudo || info.isMacro) continue;
    final form = info.forms.first;
    list.add(_Pattern(form.match, form.mask, info.size, info, form));
  }
  int bits(int v) {
    var n = 0;
    for (; v != 0; v &= v - 1) {
      n++;
    }
    return n;
  }

  list.sort((a, b) => bits(b.mask).compareTo(bits(a.mask)));
  return list;
}();

int _immOf(rv.RVOpSpec spec, int word) {
  var v = 0;
  for (final e in spec.scatter) {
    if ((word >> (e >> 8)) & 1 != 0) v |= 1 << (e & 0xFF);
  }
  if (spec.hasFlag(rv.RVOpFlags.kSigned)) v = v.toSigned(spec.immHi + 1);
  return v;
}

int _fieldOf(int field, int word) =>
    (word >> (field & 0xFF)) & ((1 << (field >> 8)) - 1);

_Dec _decode(int word, int size) {
  for (final p in _patterns) {
    if (p.size != size || (word & p.mask) != p.match) continue;
    final v = <int>[];
    for (final spec in p.form.ops) {
      switch (spec.kind) {
        case rv.RVOpKind.kGp:
        case rv.RVOpKind.kFp:
          var id = _fieldOf(spec.fields.first, word);
          if (spec.hasFlag(rv.RVOpFlags.kRegCompressed)) id += 8;
          v.add(id);
        case rv.RVOpKind.kSp:
          v.add(2);
        case rv.RVOpKind.kMem:
          var base = 2;
          if (!spec.hasFlag(rv.RVOpFlags.kBaseSp)) {
            base = _fieldOf(spec.fields.first, word);
            if (spec.hasFlag(rv.RVOpFlags.kRegCompressed)) base += 8;
          }
          v.add(base);
          v.add(spec.hasImm ? _immOf(spec, word) : 0);
        case rv.RVOpKind.kImm:
        case rv.RVOpKind.kRel:
          v.add(_immOf(spec, word));
        case rv.RVOpKind.kCsr:
        case rv.RVOpKind.kFence:
        case rv.RVOpKind.kRm:
          v.add(_fieldOf(spec.fields.first, word));
      }
    }
    return _expandCompressed(p.info.name, v, size);
  }
  throw RV64SimError('illegal instruction 0x${word.toRadixString(16)}');
}

/// The base instruction of a compressed one.
_Dec _expandCompressed(String name, List<int> v, int size) {
  if (!name.startsWith('c.')) return _Dec(name, v, size);
  return switch (name) {
    'c.addi' ||
    'c.addiw' ||
    'c.slli' ||
    'c.srli' ||
    'c.srai' ||
    'c.andi' =>
      _Dec(name.substring(2), [v[0], v[0], v[1]], size),
    'c.li' => _Dec('addi', [v[0], 0, v[1]], size),
    'c.lui' => _Dec('lui', [v[0], v[1]], size),
    'c.mv' => _Dec('add', [v[0], 0, v[1]], size),
    'c.add' ||
    'c.sub' ||
    'c.xor' ||
    'c.or' ||
    'c.and' ||
    'c.subw' ||
    'c.addw' =>
      _Dec(name.substring(2), [v[0], v[0], v[1]], size),
    'c.lw' ||
    'c.ld' ||
    'c.fld' ||
    'c.sw' ||
    'c.sd' ||
    'c.fsd' =>
      _Dec(name.substring(2), v, size),
    'c.lwsp' ||
    'c.ldsp' ||
    'c.fldsp' ||
    'c.swsp' ||
    'c.sdsp' ||
    'c.fsdsp' =>
      _Dec(name.substring(2, name.length - 2), v, size),
    'c.j' => _Dec('jal', [0, v[0]], size),
    'c.jr' => _Dec('jalr', [0, v[0], 0], size),
    'c.jalr' => _Dec('jalr', [1, v[0], 0], size),
    'c.beqz' => _Dec('beq', [v[0], 0, v[1]], size),
    'c.bnez' => _Dec('bne', [v[0], 0, v[1]], size),
    'c.addi4spn' => _Dec('addi', [v[0], 2, v[2]], size),
    'c.addi16sp' => _Dec('addi', [2, 2, v[1]], size),
    'c.nop' => _Dec('addi', [0, 0, 0], size),
    'c.ebreak' => _Dec('ebreak', const [], size),
    _ => throw RV64SimError('unsupported compressed instruction $name'),
  };
}

/// A memory region of the simulated address space.
class _Region {
  final int start;
  final Uint8List bytes;
  final ByteData data;
  _Region(this.start, this.bytes) : data = ByteData.sublistView(bytes);
  int get end => start + bytes.length;
}

/// The simulated machine.
class RV64Sim {
  /// The integer registers `x0`-`x31`.
  final List<int> x = List.filled(32, 0);

  /// The bits of the floating point registers `f0`-`f31`.
  final List<int> f = List.filled(32, 0);

  int pc = 0;
  int fcsr = 0;
  int instret = 0;

  /// The number of instructions a [call] may execute.
  int maxSteps = 50000000;

  final List<_Region> _regions = [];
  final Map<int, _Dec> _decoded = {};
  final Map<int, void Function(RV64Sim)> _hostFns = {};
  int _nextAlloc = 0x20000000;
  int _nextHost = 0x7F000000;
  int _reservation = -1;

  static const int kStackSize = 1 << 20;
  static const int kStackTop = 0x40000000;
  static const int kReturnAddress = 0x7EFFFFF0;
  static const int kCodeBase = 0x10000;

  RV64Sim() {
    _regions.add(_Region(kStackTop - kStackSize, Uint8List(kStackSize)));
  }

  // Memory
  // ------

  _Region _region(int address, int size) {
    for (final r in _regions) {
      if (address >= r.start && address + size <= r.end) return r;
    }
    throw RV64SimError('access of $size bytes at 0x${address.toRadixString(16)}'
        ' (pc 0x${pc.toRadixString(16)})');
  }

  /// Allocates [size] bytes of zeroed memory and returns its address.
  int alloc(int size, {int alignment = 16}) {
    final start = (_nextAlloc + alignment - 1) & -alignment;
    _regions.add(_Region(start, Uint8List(size == 0 ? 1 : size)));
    _nextAlloc = start + size + 4096;
    return start;
  }

  /// Loads the code of [code] at [kCodeBase] (or after the code loaded
  /// before) and returns its address.
  int load(CodeHolder code) {
    code.resolveLabelFixups();
    final base = alloc(code.codeSize + 64, alignment: 4096);
    code.relocateToBase(base);
    final r = _region(base, 1);
    code.copyFlattenedData(r.bytes, CopySectionFlags.kPadSectionBuffer);
    return base;
  }

  /// Registers [fn] as a function called at the returned address: it reads
  /// its arguments from the registers (and the stack at `sp`) and writes
  /// its return values; every other caller-saved register is clobbered.
  int addHostFunction(void Function(RV64Sim sim) fn) {
    final address = _nextHost;
    _nextHost += 16;
    _hostFns[address] = fn;
    return address;
  }

  int read8(int a) => _region(a, 1).data.getUint8(a - _region(a, 1).start);
  int read16(int a) {
    final r = _region(a, 2);
    return r.data.getUint16(a - r.start, Endian.little);
  }

  int read32(int a) {
    final r = _region(a, 4);
    return r.data.getUint32(a - r.start, Endian.little);
  }

  int read64(int a) {
    final r = _region(a, 8);
    return r.data.getInt64(a - r.start, Endian.little);
  }

  void write8(int a, int v) {
    final r = _region(a, 1);
    r.data.setUint8(a - r.start, v & 0xFF);
  }

  void write16(int a, int v) {
    final r = _region(a, 2);
    r.data.setUint16(a - r.start, v & 0xFFFF, Endian.little);
  }

  void write32(int a, int v) {
    final r = _region(a, 4);
    r.data.setUint32(a - r.start, v & 0xFFFFFFFF, Endian.little);
  }

  void write64(int a, int v) {
    final r = _region(a, 8);
    r.data.setInt64(a - r.start, v, Endian.little);
  }

  double readF64(int a) => _bitsToF64(read64(a));
  void writeF64(int a, double v) => write64(a, _f64ToBits(v));
  double readF32(int a) => _bitsToF32(read32(a));
  void writeF32(int a, double v) => write32(a, _f32ToBits(v));

  // Floating point registers
  // ------------------------

  static final _bd = ByteData(8);
  static double _bitsToF64(int b) => (_bd..setInt64(0, b)).getFloat64(0);
  static int _f64ToBits(double d) => (_bd..setFloat64(0, d)).getInt64(0);
  static double _bitsToF32(int b) =>
      (_bd..setUint32(0, b & 0xFFFFFFFF)).getFloat32(0);
  static int _f32ToBits(double d) => (_bd..setFloat32(0, d)).getUint32(0);

  /// The canonical NaN of single precision.
  static const int _kNaN32 = 0x7FC00000;

  /// The double in `f[i]`.
  double getD(int i) => _bitsToF64(f[i]);

  /// The float in `f[i]` (the canonical NaN if it is not NaN-boxed).
  double getS(int i) {
    final b = f[i];
    if ((b >> 32) != -1) return _bitsToF32(_kNaN32);
    return _bitsToF32(b);
  }

  void setD(int i, double v) => f[i] = _f64ToBits(v);

  /// NaN-boxes the float [v] into `f[i]`.
  void setS(int i, double v) => f[i] = _f32ToBits(v) | ~0xFFFFFFFF;

  static double _roundF32(double v) => _bitsToF32(_f32ToBits(v));

  // Calls
  // -----

  static const _calleeSavedGp = [3, 4, 8, 9, 18, 19, 20, 21, 22, 23, 24, 25];
  static const _calleeSavedGp2 = [26, 27];
  static const _calleeSavedFp = [8, 9, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27];

  /// Calls the function at [entry] with the integer arguments [ints] (in
  /// `a0`-`a7`), the FP arguments [doubles] (`fa0`-`fa7`, as doubles) or
  /// [floats] (NaN-boxed), and [stack] (8-byte slots at `sp`). Returns when
  /// the function returns; the results are in [x] and [f] (`a0`, `fa0`).
  void call(int entry,
      {List<int> ints = const [],
      List<double> doubles = const [],
      List<double> floats = const [],
      List<int> stack = const []}) {
    for (var i = 0; i < 32; i++) {
      x[i] = 0x5A5A0000 + i * 0x1111;
      f[i] = 0x7FF0DEAD00000000 + i;
    }
    x[0] = 0;
    for (final (i, v) in ints.indexed) {
      x[10 + i] = v;
    }
    for (final (i, v) in doubles.indexed) {
      setD(10 + i, v);
    }
    for (final (i, v) in floats.indexed) {
      setS(10 + i, v);
    }
    final sp = kStackTop - 1024 - ((stack.length * 8 + 15) & ~15);
    for (final (i, v) in stack.indexed) {
      write64(sp + 8 * i, v);
    }
    x[2] = sp;
    x[1] = kReturnAddress;
    final saved = [
      for (final r in [..._calleeSavedGp, ..._calleeSavedGp2]) x[r]
    ];
    final savedFp = [for (final r in _calleeSavedFp) f[r]];

    pc = entry;
    _run();

    if (x[2] != sp) {
      throw RV64SimError('sp not restored: 0x${x[2].toRadixString(16)}'
          ' != 0x${sp.toRadixString(16)}');
    }
    for (final (i, r) in [..._calleeSavedGp, ..._calleeSavedGp2].indexed) {
      if (x[r] != saved[i]) {
        throw RV64SimError('callee-saved x$r not restored');
      }
    }
    for (final (i, r) in _calleeSavedFp.indexed) {
      if (f[r] != savedFp[i]) {
        throw RV64SimError('callee-saved f$r not restored');
      }
    }
  }

  /// `a0` after a [call].
  int get a0 => x[10];

  /// `fa0` as a double after a [call].
  double get fa0 => getD(10);

  /// `fa0` as a float after a [call].
  double get fa0s => getS(10);

  void _run() {
    var steps = 0;
    while (pc != kReturnAddress) {
      final host = _hostFns[pc];
      if (host != null) {
        if (x[2] & 15 != 0) {
          throw RV64SimError('sp not 16-byte aligned at a call');
        }
        final ra = x[1];
        host(this);
        // Clobber the caller-saved registers but the return values.
        for (final r in const [5, 6, 7, 12, 13, 14, 15, 16, 17, 28, 29, 30]) {
          x[r] = 0xBAD0000 + r;
        }
        x[31] = 0xBAD0031;
        for (final r in [0, 1, 2, 3, 4, 5, 6, 7, 12, 13, 14, 15, 16, 17]) {
          f[r] = 0x7FF8BAD000000000 + r;
        }
        for (var r = 28; r < 32; r++) {
          f[r] = 0x7FF8BAD000000000 + r;
        }
        x[1] = 0xBAD0001;
        pc = ra;
        continue;
      }
      if (++steps > maxSteps) throw RV64SimError('too many steps');
      _step();
    }
  }

  _Dec _fetch(int address) {
    final cached = _decoded[address];
    if (cached != null) return cached;
    final lo = read16(address);
    final _Dec d;
    if (lo & 3 == 3) {
      d = _decode(read32(address), 4);
    } else {
      d = _decode(lo, 2);
    }
    _decoded[address] = d;
    return d;
  }

  void _setX(int rd, int v) {
    if (rd != 0) x[rd] = v.toSigned(64);
  }

  static int _sext32(int v) => v.toSigned(32);
  static int _u32(int v) => v & 0xFFFFFFFF;

  static final BigInt _mask64 = (BigInt.one << 64) - BigInt.one;
  static BigInt _ubig(int v) => BigInt.from(v) & _mask64;

  int _mulh(int a, int b, bool aSigned, bool bSigned) {
    final x = aSigned ? BigInt.from(a) : _ubig(a);
    final y = bSigned ? BigInt.from(b) : _ubig(b);
    return ((x * y) >> 64).toSigned(64).toInt();
  }

  static bool _ult(int a, int b) =>
      (a ^ 0x8000000000000000).toSigned(64) <
      (b ^ 0x8000000000000000).toSigned(64);

  int _csr(int csr) => switch (csr) {
        0x001 => fcsr & 0x1F,
        0x002 => (fcsr >> 5) & 7,
        0x003 => fcsr & 0xFF,
        0xC00 || 0xC01 || 0xC02 => instret,
        _ => throw RV64SimError('unsupported CSR 0x${csr.toRadixString(16)}'),
      };

  void _setCsr(int csr, int v) {
    switch (csr) {
      case 0x001:
        fcsr = (fcsr & ~0x1F) | (v & 0x1F);
      case 0x002:
        fcsr = (fcsr & 0x1F) | ((v & 7) << 5);
      case 0x003:
        fcsr = v & 0xFF;
      default:
        throw RV64SimError('unsupported CSR write 0x${csr.toRadixString(16)}');
    }
  }

  /// [v] rounded to an integer by the rounding mode [rm] (7: `frm`).
  double _roundBy(double v, int rm) {
    if (rm == 7) rm = (fcsr >> 5) & 7;
    switch (rm) {
      case 0: // rne
        final r = v.roundToDouble();
        if ((r - v).abs() == 0.5 && r % 2 != 0) return r - (r - v) * 2;
        return r;
      case 1: // rtz
        return v.truncateToDouble();
      case 2: // rdn
        return v.floorToDouble();
      case 3: // rup
        return v.ceilToDouble();
      case 4: // rmm
        return v.roundToDouble();
      default:
        throw RV64SimError('invalid rounding mode $rm');
    }
  }

  /// `fcvt` to an integer of [bits] bits ([signed]), saturating as the
  /// ISA specifies (NaN converts to the maximum).
  int _toInt(double v, int rm, int bits, bool signed) {
    if (v.isNaN) {
      if (!signed) return bits == 32 ? -1 : -1;
      return bits == 32 ? 0x7FFFFFFF : 0x7FFFFFFFFFFFFFFF;
    }
    final r = _roundBy(v, rm);
    if (signed) {
      final max = bits == 32 ? 2147483647.0 : 9223372036854775807.0;
      final min = bits == 32 ? -2147483648.0 : -9223372036854775808.0;
      if (r >= max) return bits == 32 ? 0x7FFFFFFF : 0x7FFFFFFFFFFFFFFF;
      if (r <= min) {
        return bits == 32 ? -0x80000000 : -0x8000000000000000;
      }
      return r.toInt();
    }
    if (r <= 0) return 0;
    if (bits == 32) {
      if (r >= 4294967295.0) return -1;
      return _sext32(r.toInt());
    }
    if (r >= 18446744073709551615.0) return -1;
    if (r >= 9223372036854775808.0) {
      return (BigInt.from(r)).toSigned(64).toInt();
    }
    return r.toInt();
  }

  static double _fromU64(int v) => v >= 0 ? v.toDouble() : _ubig(v).toDouble();

  int _fclass(double v, bool isNegZeroCheck) {
    if (v.isNaN) return 1 << 9;
    if (v.isInfinite) return v < 0 ? 1 : 1 << 7;
    if (v == 0) return v.isNegative ? 1 << 3 : 1 << 4;
    return v < 0 ? 1 << 1 : 1 << 6;
  }

  static double _fmin(double a, double b) {
    if (a.isNaN) return b.isNaN ? double.nan : b;
    if (b.isNaN) return a;
    if (a == 0 && b == 0) return a.isNegative ? a : b;
    return a < b ? a : b;
  }

  static double _fmax(double a, double b) {
    if (a.isNaN) return b.isNaN ? double.nan : b;
    if (b.isNaN) return a;
    if (a == 0 && b == 0) return a.isNegative ? b : a;
    return a > b ? a : b;
  }

  void _amo(String op, List<int> v, bool w) {
    final rd = v[0], rs2 = v[1], addr = x[v[2]];
    final old = w ? _sext32(read32(addr)) : read64(addr);
    final b = w ? _sext32(x[rs2]) : x[rs2];
    final int n;
    switch (op) {
      case 'swap':
        n = b;
      case 'add':
        n = old + b;
      case 'and':
        n = old & b;
      case 'or':
        n = old | b;
      case 'xor':
        n = old ^ b;
      case 'max':
        n = old > b ? old : b;
      case 'min':
        n = old < b ? old : b;
      case 'maxu':
        n = _ult(old, b) ? b : old;
      case 'minu':
        n = _ult(old, b) ? old : b;
      default:
        throw RV64SimError('amo$op');
    }
    if (w) {
      write32(addr, n);
    } else {
      write64(addr, n);
    }
    _setX(rd, old);
  }

  void _step() {
    final d = _fetch(pc);
    final v = d.v;
    var next = pc + d.size;
    instret++;
    var name = d.name;

    // The AMOs, LR and SC (their .aq/.rl/.aqrl variants alike).
    if (name.startsWith('amo') ||
        name.startsWith('lr.') ||
        name.startsWith('sc.')) {
      final parts = name.split('.');
      final w = parts[1] == 'w';
      if (parts[0] == 'lr') {
        final addr = x[v[1]];
        _reservation = addr;
        _setX(v[0], w ? _sext32(read32(addr)) : read64(addr));
      } else if (parts[0] == 'sc') {
        final addr = x[v[2]];
        if (_reservation == addr) {
          if (w) {
            write32(addr, x[v[1]]);
          } else {
            write64(addr, x[v[1]]);
          }
          _setX(v[0], 0);
        } else {
          _setX(v[0], 1);
        }
        _reservation = -1;
      } else {
        _amo(parts[0].substring(3), v, w);
      }
      pc = next;
      return;
    }

    switch (name) {
      // RV64I
      case 'lui':
        _setX(v[0], v[1]);
      case 'auipc':
        _setX(v[0], pc + v[1]);
      case 'jal':
        _setX(v[0], next);
        next = pc + v[1];
      case 'jalr':
        final target = (x[v[1]] + v[2]) & ~1;
        _setX(v[0], next);
        next = target;
      case 'beq':
        if (x[v[0]] == x[v[1]]) next = pc + v[2];
      case 'bne':
        if (x[v[0]] != x[v[1]]) next = pc + v[2];
      case 'blt':
        if (x[v[0]] < x[v[1]]) next = pc + v[2];
      case 'bge':
        if (x[v[0]] >= x[v[1]]) next = pc + v[2];
      case 'bltu':
        if (_ult(x[v[0]], x[v[1]])) next = pc + v[2];
      case 'bgeu':
        if (!_ult(x[v[0]], x[v[1]])) next = pc + v[2];
      case 'lb':
        _setX(v[0], read8(x[v[1]] + v[2]).toSigned(8));
      case 'lh':
        _setX(v[0], read16(x[v[1]] + v[2]).toSigned(16));
      case 'lw':
        _setX(v[0], _sext32(read32(x[v[1]] + v[2])));
      case 'ld':
        _setX(v[0], read64(x[v[1]] + v[2]));
      case 'lbu':
        _setX(v[0], read8(x[v[1]] + v[2]));
      case 'lhu':
        _setX(v[0], read16(x[v[1]] + v[2]));
      case 'lwu':
        _setX(v[0], read32(x[v[1]] + v[2]));
      case 'sb':
        write8(x[v[1]] + v[2], x[v[0]]);
      case 'sh':
        write16(x[v[1]] + v[2], x[v[0]]);
      case 'sw':
        write32(x[v[1]] + v[2], x[v[0]]);
      case 'sd':
        write64(x[v[1]] + v[2], x[v[0]]);
      case 'addi':
        _setX(v[0], x[v[1]] + v[2]);
      case 'slti':
        _setX(v[0], x[v[1]] < v[2] ? 1 : 0);
      case 'sltiu':
        _setX(v[0], _ult(x[v[1]], v[2]) ? 1 : 0);
      case 'xori':
        _setX(v[0], x[v[1]] ^ v[2]);
      case 'ori':
        _setX(v[0], x[v[1]] | v[2]);
      case 'andi':
        _setX(v[0], x[v[1]] & v[2]);
      case 'slli':
        _setX(v[0], x[v[1]] << v[2]);
      case 'srli':
        _setX(v[0], x[v[1]] >>> v[2]);
      case 'srai':
        _setX(v[0], x[v[1]] >> v[2]);
      case 'add':
        _setX(v[0], x[v[1]] + x[v[2]]);
      case 'sub':
        _setX(v[0], x[v[1]] - x[v[2]]);
      case 'sll':
        _setX(v[0], x[v[1]] << (x[v[2]] & 63));
      case 'slt':
        _setX(v[0], x[v[1]] < x[v[2]] ? 1 : 0);
      case 'sltu':
        _setX(v[0], _ult(x[v[1]], x[v[2]]) ? 1 : 0);
      case 'xor':
        _setX(v[0], x[v[1]] ^ x[v[2]]);
      case 'srl':
        _setX(v[0], x[v[1]] >>> (x[v[2]] & 63));
      case 'sra':
        _setX(v[0], x[v[1]] >> (x[v[2]] & 63));
      case 'or':
        _setX(v[0], x[v[1]] | x[v[2]]);
      case 'and':
        _setX(v[0], x[v[1]] & x[v[2]]);
      case 'addiw':
        _setX(v[0], _sext32(x[v[1]] + v[2]));
      case 'slliw':
        _setX(v[0], _sext32(x[v[1]] << v[2]));
      case 'srliw':
        _setX(v[0], _sext32(_u32(x[v[1]]) >> v[2]));
      case 'sraiw':
        _setX(v[0], _sext32(x[v[1]]) >> v[2]);
      case 'addw':
        _setX(v[0], _sext32(x[v[1]] + x[v[2]]));
      case 'subw':
        _setX(v[0], _sext32(x[v[1]] - x[v[2]]));
      case 'sllw':
        _setX(v[0], _sext32(x[v[1]] << (x[v[2]] & 31)));
      case 'srlw':
        _setX(v[0], _sext32(_u32(x[v[1]]) >> (x[v[2]] & 31)));
      case 'sraw':
        _setX(v[0], _sext32(x[v[1]]) >> (x[v[2]] & 31));
      case 'fence':
      case 'fence.i':
      case 'fence.tso':
      case 'pause':
        break;
      case 'ecall':
      case 'ebreak':
        throw RV64SimError('$name at 0x${pc.toRadixString(16)}');

      // M
      case 'mul':
        _setX(v[0], x[v[1]] * x[v[2]]);
      case 'mulh':
        _setX(v[0], _mulh(x[v[1]], x[v[2]], true, true));
      case 'mulhsu':
        _setX(v[0], _mulh(x[v[1]], x[v[2]], true, false));
      case 'mulhu':
        _setX(v[0], _mulh(x[v[1]], x[v[2]], false, false));
      case 'div':
        final a = x[v[1]], b = x[v[2]];
        _setX(
            v[0],
            b == 0
                ? -1
                : (a == -0x8000000000000000 && b == -1)
                    ? a
                    : a ~/ b);
      case 'divu':
        final a = x[v[1]], b = x[v[2]];
        _setX(v[0], b == 0 ? -1 : (_ubig(a) ~/ _ubig(b)).toSigned(64).toInt());
      case 'rem':
        final a = x[v[1]], b = x[v[2]];
        _setX(
            v[0],
            b == 0
                ? a
                : (a == -0x8000000000000000 && b == -1)
                    ? 0
                    : a.remainder(b));
      case 'remu':
        final a = x[v[1]], b = x[v[2]];
        _setX(v[0],
            b == 0 ? a : (_ubig(a).remainder(_ubig(b))).toSigned(64).toInt());
      case 'mulw':
        _setX(v[0], _sext32(x[v[1]] * x[v[2]]));
      case 'divw':
        final a = _sext32(x[v[1]]), b = _sext32(x[v[2]]);
        _setX(
            v[0],
            b == 0
                ? -1
                : (a == -0x80000000 && b == -1)
                    ? a
                    : _sext32(a ~/ b));
      case 'divuw':
        final a = _u32(x[v[1]]), b = _u32(x[v[2]]);
        _setX(v[0], b == 0 ? -1 : _sext32(a ~/ b));
      case 'remw':
        final a = _sext32(x[v[1]]), b = _sext32(x[v[2]]);
        _setX(
            v[0],
            b == 0
                ? a
                : (a == -0x80000000 && b == -1)
                    ? 0
                    : _sext32(a.remainder(b)));
      case 'remuw':
        final a = _u32(x[v[1]]), b = _u32(x[v[2]]);
        _setX(v[0], b == 0 ? _sext32(a) : _sext32(a.remainder(b)));

      // Zicsr
      case 'csrrw':
      case 'csrrs':
      case 'csrrc':
        final old = _csr(v[1]);
        final src = x[v[2]];
        if (name == 'csrrw') {
          _setCsr(v[1], src);
        } else if (v[2] != 0) {
          _setCsr(v[1], name == 'csrrs' ? old | src : old & ~src);
        }
        _setX(v[0], old);
      case 'csrrwi':
      case 'csrrsi':
      case 'csrrci':
        final old = _csr(v[1]);
        final src = v[2];
        if (name == 'csrrwi') {
          _setCsr(v[1], src);
        } else if (src != 0) {
          _setCsr(v[1], name == 'csrrsi' ? old | src : old & ~src);
        }
        _setX(v[0], old);

      // F and D: loads, stores, moves.
      case 'flw':
        f[v[0]] = read32(x[v[1]] + v[2]) | ~0xFFFFFFFF;
      case 'fld':
        f[v[0]] = read64(x[v[1]] + v[2]);
      case 'fsw':
        write32(x[v[1]] + v[2], f[v[0]]);
      case 'fsd':
        write64(x[v[1]] + v[2], f[v[0]]);
      case 'fmv.x.w':
        _setX(v[0], _sext32(f[v[1]]));
      case 'fmv.w.x':
        f[v[0]] = (x[v[1]] & 0xFFFFFFFF) | ~0xFFFFFFFF;
      case 'fmv.x.d':
        _setX(v[0], f[v[1]]);
      case 'fmv.d.x':
        f[v[0]] = x[v[1]];
      default:
        if (!_stepFp(name, v)) {
          throw RV64SimError('unsupported instruction $name');
        }
    }
    pc = next;
  }

  /// The F/D arithmetic, comparisons and conversions.
  bool _stepFp(String name, List<int> v) {
    final dot = name.lastIndexOf('.');
    if (!name.startsWith('f') || dot < 0) return false;
    final op = name.substring(0, dot);
    final suffix = name.substring(dot + 1);

    if (op.startsWith('fcvt.')) {
      // fcvt.<dst>.<src>
      final dst = op.substring(5);
      final src = suffix;
      final rm = v.length > 2 ? v[2] : 7;
      double getSrc() => src == 'd' ? getD(v[1]) : getS(v[1]);
      switch (dst) {
        case 'w':
          _setX(v[0], _sext32(_toInt(getSrc(), rm, 32, true)));
        case 'wu':
          _setX(v[0], _toInt(getSrc(), rm, 32, false));
        case 'l':
          _setX(v[0], _toInt(getSrc(), rm, 64, true));
        case 'lu':
          _setX(v[0], _toInt(getSrc(), rm, 64, false));
        case 's':
        case 'd':
          final double value = switch (src) {
            'w' => _sext32(x[v[1]]).toDouble(),
            'wu' => _u32(x[v[1]]).toDouble(),
            'l' => x[v[1]].toDouble(),
            'lu' => _fromU64(x[v[1]]),
            'd' => getD(v[1]),
            's' => getS(v[1]),
            _ => throw RV64SimError(name),
          };
          if (dst == 'd') {
            setD(v[0], value);
          } else {
            setS(v[0], _roundF32(value));
          }
        default:
          return false;
      }
      return true;
    }

    final isD = suffix == 'd';
    if (!isD && suffix != 's') return false;
    double g(int i) => isD ? getD(v[i]) : getS(v[i]);
    void set(double r) {
      if (isD) {
        setD(v[0], r);
      } else {
        setS(v[0], _roundF32(r));
      }
    }

    int bitsOf(int i) => isD ? f[v[i]] : f[v[i]] & 0xFFFFFFFF;
    final signBit = isD ? 1 << 63 : 1 << 31;

    switch (op) {
      case 'fadd':
        set(g(1) + g(2));
      case 'fsub':
        set(g(1) - g(2));
      case 'fmul':
        set(g(1) * g(2));
      case 'fdiv':
        set(g(1) / g(2));
      case 'fsqrt':
        final a = g(1);
        set(a < 0 ? double.nan : math.sqrt(a));
      case 'fmin':
        set(_fmin(g(1), g(2)));
      case 'fmax':
        set(_fmax(g(1), g(2)));
      case 'fmadd':
        set(g(1) * g(2) + g(3));
      case 'fmsub':
        set(g(1) * g(2) - g(3));
      case 'fnmsub':
        set(-(g(1) * g(2)) + g(3));
      case 'fnmadd':
        set(-(g(1) * g(2)) - g(3));
      case 'fsgnj':
      case 'fsgnjn':
      case 'fsgnjx':
        final a = bitsOf(1), b = bitsOf(2);
        final int sign = switch (op) {
          'fsgnj' => b & signBit,
          'fsgnjn' => ~b & signBit,
          _ => (a ^ b) & signBit,
        };
        final r = (a & ~signBit) | sign;
        if (isD) {
          f[v[0]] = r;
        } else {
          f[v[0]] = (r & 0xFFFFFFFF) | ~0xFFFFFFFF;
        }
      case 'feq':
        _setX(v[0], g(1) == g(2) ? 1 : 0);
      case 'flt':
        _setX(v[0], g(1) < g(2) ? 1 : 0);
      case 'fle':
        _setX(v[0], g(1) <= g(2) ? 1 : 0);
      case 'fclass':
        _setX(v[0], _fclass(g(1), true));
      default:
        return false;
    }
    return true;
  }
}
