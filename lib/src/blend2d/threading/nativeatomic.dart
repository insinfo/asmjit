// Atomic operations on native memory shared by isolates and native threads
// (the port's addition: upstream uses `std::atomic<T>`, see atomic_p.h).
//
// Dart has no atomics on native memory (dart:ffi of the minimum supported
// SDK, 3.6, has none; `dart:concurrent` of newer SDKs only provides an
// isolate-owned mutex and condition variable), so the operations are tiny
// machine-code functions generated at run time with the port's asmjit and
// called through FFI leaf calls (a few nanoseconds per call in AOT code):
//
//   - x86 (64-bit and 32-bit): `lock xadd`, `lock cmpxchg`, `xchg` (stores
//     are `xchg`, i.e. sequentially consistent), `mfence` (`lock or [esp], 0`
//     on 32-bit hosts, which may lack SSE2); 64-bit operations of 32-bit
//     hosts use `lock cmpxchg8b` (as upstream's `BL_TARGET_HAS_ATOMIC_64B`
//     assumes on every X86).
//   - AArch64: `ldar`/`stlr` loads and stores; read-modify-write operations
//     use LSE (`ldaddal`, `ldclral`, `ldsetal`, `ldeoral`, `swpal`, `casal`)
//     when `CpuInfo` reports FEAT_LSE, else `ldaxr`/`stlxr` loops; fences
//     are `dmb ish`.
//   - AArch32 (32-bit ARM Linux, ARMv7): `ldrex`/`strex` loops (`ldrexd`/
//     `strexd` for 64-bit words) between `dmb ish` barriers (the C11 →
//     ARMv7 mapping of sequentially consistent operations), `dmb ish`
//     fences, `yield` and `isb sy`; generated with the port's A32
//     assembler.
//   - RISC-V 64 (RV64GC): AMOs with `.aqrl` (`amoadd`, `amoand`, `amoor`,
//     `amoxor`, `amoswap`), `lr.aqrl`/`sc.rl` loops for compare-and-exchange
//     (the psABI mapping of sequentially consistent operations), loads
//     `fence rw,rw; l; fence r,rw`, stores `fence rw,w; s; fence rw,rw`,
//     fences `fence rw,rw`, `pause` (Zihintpause, a `fence w,0` hint) and
//     `fence.i`; generated with the port's RV64 assembler.
//   - Other hosts (until the port's asmjit targets them): every operation
//     runs under one of 64 process-global
//     `pthread_mutex_t` locks selected by the address (`mutex` backend).
//     Operations are atomic only with respect to other operations of this
//     backend - native code that uses real atomic instructions on the same
//     memory doesn't see them as atomic. Locks are taken with a leaf
//     `pthread_mutex_trylock()` first and a non-leaf `pthread_mutex_lock()`
//     when contended (an isolate blocked in a leaf call can't reach a
//     safepoint, see osapi.dart).
//
// All read-modify-write operations are sequentially consistent (stronger
// than the relaxed and acquire-release orders upstream asks for, never
// weaker); loads are acquire and stores release (sequentially consistent
// together, as `ldar`/`stlr` and x86's `mov`/`xchg`).
//
// Each isolate generates its own copy of the functions on first use
// (`NativeAtomicOps.instance`); the memory they operate on is what is
// shared.

import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/a32.dart' as a32;
import 'package:asmjit/asmjit.dart';
import 'package:asmjit/riscv.dart' as rv;

import 'osapi.dart';
import 'processglobal.dart';

/// The implementation of [NativeAtomicOps].
enum NativeAtomicBackend {
  /// x86 `lock`-prefixed instructions (64-bit and 32-bit hosts).
  x86,

  /// AArch64 LSE atomics (FEAT_LSE).
  a64Lse,

  /// AArch64 load-acquire exclusive / store-release exclusive loops.
  a64Llsc,

  /// AArch32 `ldrex`/`strex` loops with `dmb ish` barriers.
  arm32,

  /// RISC-V 64 AMOs and `lr`/`sc` loops (the A extension).
  riscv64,

  /// Process-global mutexes (hosts without a JIT backend).
  mutex,
}

typedef _Load32N = Uint32 Function(Pointer<Uint32>);
typedef _Load32D = int Function(Pointer<Uint32>);
typedef _Store32N = Void Function(Pointer<Uint32>, Uint32);
typedef _Store32D = void Function(Pointer<Uint32>, int);
typedef _Rmw32N = Uint32 Function(Pointer<Uint32>, Uint32);
typedef _Rmw32D = int Function(Pointer<Uint32>, int);
typedef _Cas32N = Uint32 Function(Pointer<Uint32>, Uint32, Uint32);
typedef _Cas32D = int Function(Pointer<Uint32>, int, int);

typedef _Load64N = Uint64 Function(Pointer<Uint64>);
typedef _Load64D = int Function(Pointer<Uint64>);
typedef _Store64N = Void Function(Pointer<Uint64>, Uint64);
typedef _Store64D = void Function(Pointer<Uint64>, int);
typedef _Rmw64N = Uint64 Function(Pointer<Uint64>, Uint64);
typedef _Rmw64D = int Function(Pointer<Uint64>, int);
typedef _Cas64N = Uint64 Function(Pointer<Uint64>, Uint64, Uint64);
typedef _Cas64D = int Function(Pointer<Uint64>, int, int);

typedef _FenceN = Void Function();
typedef _FenceD = void Function();

/// The read-modify-write operations generated for each width.
enum _Op { add, and, or, xor, xchg }

/// Atomic operations on 32-bit and 64-bit native words.
///
/// 32-bit results are unsigned (`0..2^32-1`); 64-bit values are Dart ints
/// (two's complement). Words must be naturally aligned.
final class NativeAtomicOps {
  NativeAtomicOps._(this.backend);

  /// The operations of the best backend of the host, generated on first
  /// use in each isolate.
  static final NativeAtomicOps instance =
      NativeAtomicOps.forBackend(defaultBackend);

  /// The backend [instance] uses on this host.
  static NativeAtomicBackend get defaultBackend {
    final Arch arch = Environment.host().arch;
    if (arch == Arch.x64 || arch == Arch.x86) return NativeAtomicBackend.x86;
    if (arch == Arch.aarch64) {
      return CpuInfo.host().features.arm.hasLse
          ? NativeAtomicBackend.a64Lse
          : NativeAtomicBackend.a64Llsc;
    }
    if (arch == Arch.arm) return NativeAtomicBackend.arm32;
    if (arch == Arch.riscv64) return NativeAtomicBackend.riscv64;
    return NativeAtomicBackend.mutex;
  }

  /// The backends that can run on this host ([defaultBackend] and, for
  /// testing, the slower ones).
  static List<NativeAtomicBackend> get supportedBackends {
    final Arch arch = Environment.host().arch;
    return <NativeAtomicBackend>[
      if (arch == Arch.x64 || arch == Arch.x86) NativeAtomicBackend.x86,
      if (arch == Arch.aarch64 && CpuInfo.host().features.arm.hasLse)
        NativeAtomicBackend.a64Lse,
      if (arch == Arch.aarch64) NativeAtomicBackend.a64Llsc,
      if (arch == Arch.arm) NativeAtomicBackend.arm32,
      if (arch == Arch.riscv64) NativeAtomicBackend.riscv64,
      if (!hostIsWindows) NativeAtomicBackend.mutex,
    ];
  }

  /// Creates the operations of [backend] (which must be one of
  /// [supportedBackends]).
  factory NativeAtomicOps.forBackend(NativeAtomicBackend backend) {
    final NativeAtomicOps ops = NativeAtomicOps._(backend);
    switch (backend) {
      case NativeAtomicBackend.x86:
      case NativeAtomicBackend.a64Lse:
      case NativeAtomicBackend.a64Llsc:
      case NativeAtomicBackend.arm32:
      case NativeAtomicBackend.riscv64:
        ops._initJit();
      case NativeAtomicBackend.mutex:
        ops._initMutex();
    }
    return ops;
  }

  final NativeAtomicBackend backend;

  JitRuntime? _rt;

  late final _Load32D _load32;
  late final _Store32D _store32;
  late final List<_Rmw32D> _rmw32;
  late final _Cas32D _cas32;
  late final _Load64D _load64;
  late final _Store64D _store64;
  late final List<_Rmw64D> _rmw64;
  late final _Cas64D _cas64;
  late final _FenceD _fence;
  _FenceD _pause = _noop;
  _FenceD _isb = _noop;

  static void _noop() {}

  final Map<String, int> _addresses = <String, int>{};

  /// Addresses of the generated native functions by name (`load32`,
  /// `store32`, `add32`, `and32`, `or32`, `xor32`, `xchg32`, `cas32`, the
  /// same with `64`, `fence`, `pause`, `isb`), so that generated code and
  /// native threads can call them (C ABI of the host: pointer first, then
  /// the values; results as `uint32_t`/`uint64_t`). Empty for the `mutex`
  /// backend, whose operations exist only in Dart.
  Map<String, int> get functionAddresses =>
      Map<String, int>.unmodifiable(_addresses);

  // 32-bit operations
  // -----------------

  /// Load (acquire).
  int load32(Pointer<Uint32> p) => _load32(p);

  /// Store (release).
  void store32(Pointer<Uint32> p, int value) => _store32(p, value);

  /// `fetch_add()` - returns the previous value.
  int fetchAdd32(Pointer<Uint32> p, int value) =>
      _rmw32[0](p, value & 0xFFFFFFFF);

  /// `fetch_sub()` - returns the previous value.
  int fetchSub32(Pointer<Uint32> p, int value) =>
      _rmw32[0](p, (-value) & 0xFFFFFFFF);

  /// `fetch_and()` - returns the previous value.
  int fetchAnd32(Pointer<Uint32> p, int value) =>
      _rmw32[1](p, value & 0xFFFFFFFF);

  /// `fetch_or()` - returns the previous value.
  int fetchOr32(Pointer<Uint32> p, int value) =>
      _rmw32[2](p, value & 0xFFFFFFFF);

  /// `fetch_xor()` - returns the previous value.
  int fetchXor32(Pointer<Uint32> p, int value) =>
      _rmw32[3](p, value & 0xFFFFFFFF);

  /// `exchange()` - returns the previous value.
  int exchange32(Pointer<Uint32> p, int value) =>
      _rmw32[4](p, value & 0xFFFFFFFF);

  /// Strong compare-and-exchange: stores [desired] if the word equals
  /// [expected]; returns the previous value (equal to [expected] on
  /// success).
  int compareExchange32(Pointer<Uint32> p, int expected, int desired) =>
      _cas32(p, expected & 0xFFFFFFFF, desired & 0xFFFFFFFF);

  // 64-bit operations
  // -----------------

  /// Load (acquire).
  int load64(Pointer<Uint64> p) => _load64(p);

  /// Store (release).
  void store64(Pointer<Uint64> p, int value) => _store64(p, value);

  /// `fetch_add()` - returns the previous value.
  int fetchAdd64(Pointer<Uint64> p, int value) => _rmw64[0](p, value);

  /// `fetch_sub()` - returns the previous value.
  int fetchSub64(Pointer<Uint64> p, int value) => _rmw64[0](p, -value);

  /// `fetch_and()` - returns the previous value.
  int fetchAnd64(Pointer<Uint64> p, int value) => _rmw64[1](p, value);

  /// `fetch_or()` - returns the previous value.
  int fetchOr64(Pointer<Uint64> p, int value) => _rmw64[2](p, value);

  /// `fetch_xor()` - returns the previous value.
  int fetchXor64(Pointer<Uint64> p, int value) => _rmw64[3](p, value);

  /// `exchange()` - returns the previous value.
  int exchange64(Pointer<Uint64> p, int value) => _rmw64[4](p, value);

  /// Strong compare-and-exchange (see [compareExchange32]).
  int compareExchange64(Pointer<Uint64> p, int expected, int desired) =>
      _cas64(p, expected, desired);

  /// Sequentially consistent fence (`std::atomic_thread_fence()`).
  void fence() => _fence();

  /// Spin-wait hint (`pause` on x86, `yield` on AArch64; upstream's
  /// `bl_thread_pause()`).
  void pause() => _pause();

  /// Instruction synchronization barrier (`isb` on AArch64, nothing on x86):
  /// makes code generated by another thread visible to this one.
  void instructionSync() => _isb();

  // JIT backends
  // ------------

  /// Assembles the functions of a JIT [backend] for [env], by name
  /// (`load32`, `store32`, `add32`, `and32`, `or32`, `xor32`, `xchg32`,
  /// `cas32`, the same with `64`, and `fence`).
  static Map<String, CodeHolder> _assemble(
      Environment env, NativeAtomicBackend backend) {
    final _JitGen gen = switch (backend) {
      NativeAtomicBackend.x86 => _X86Gen(env),
      NativeAtomicBackend.a64Lse => _A64Gen(lse: true),
      NativeAtomicBackend.a64Llsc => _A64Gen(lse: false),
      NativeAtomicBackend.arm32 => _A32Gen(),
      NativeAtomicBackend.riscv64 => _RV64Gen(),
      NativeAtomicBackend.mutex =>
        throw ArgumentError.value(backend, 'backend', 'not a JIT backend'),
    };

    final Map<String, CodeHolder> out = <String, CodeHolder>{};
    void add(String name, void Function(BaseAssembler a) body) {
      final CodeHolder code = CodeHolder(env: env);
      body(switch (env.arch) {
        Arch.x86 || Arch.x64 => X86Assembler(code),
        Arch.arm => a32.A32Assembler(code),
        Arch.riscv64 => rv.RV64Assembler(code),
        _ => A64Assembler(code),
      });
      out[name] = code;
    }

    for (final int bits in const <int>[32, 64]) {
      add('load$bits', (a) => gen.load(a, bits));
      add('store$bits', (a) => gen.store(a, bits));
      for (final _Op op in _Op.values) {
        add('${op.name}$bits', (a) => gen.rmw(a, bits, op));
      }
      add('cas$bits', (a) => gen.cas(a, bits));
    }
    add('fence', gen.fence);
    add('pause', gen.pause);
    add('isb', gen.isb);
    return out;
  }

  /// The machine code of the functions of a JIT [backend] for [env] (see
  /// [_assemble] for the names) - lets tests check code they can't run
  /// (32-bit x86 on 64-bit hosts).
  static Map<String, Uint8List> assembleForTesting(
          Environment env, NativeAtomicBackend backend) =>
      <String, Uint8List>{
        for (final MapEntry<String, CodeHolder> e
            in _assemble(env, backend).entries)
          e.key: e.value.finalize().textBytes,
      };

  void _initJit() {
    final JitRuntime rt = _rt = JitRuntime();
    final Map<String, CodeHolder> code = _assemble(rt.environment, backend);
    Pointer<NativeFunction<T>> fn<T extends Function>(String name) {
      final Pointer<Void> p = rt.add(code[name]!).pointer;
      _addresses[name] = p.address;
      return p.cast<NativeFunction<T>>();
    }

    _load32 = fn<_Load32N>('load32').asFunction<_Load32D>(isLeaf: true);
    _store32 = fn<_Store32N>('store32').asFunction<_Store32D>(isLeaf: true);
    _rmw32 = <_Rmw32D>[
      for (final _Op op in _Op.values)
        fn<_Rmw32N>('${op.name}32').asFunction<_Rmw32D>(isLeaf: true),
    ];
    _cas32 = fn<_Cas32N>('cas32').asFunction<_Cas32D>(isLeaf: true);
    _load64 = fn<_Load64N>('load64').asFunction<_Load64D>(isLeaf: true);
    _store64 = fn<_Store64N>('store64').asFunction<_Store64D>(isLeaf: true);
    _rmw64 = <_Rmw64D>[
      for (final _Op op in _Op.values)
        fn<_Rmw64N>('${op.name}64').asFunction<_Rmw64D>(isLeaf: true),
    ];
    _cas64 = fn<_Cas64N>('cas64').asFunction<_Cas64D>(isLeaf: true);
    _fence = fn<_FenceN>('fence').asFunction<_FenceD>(isLeaf: true);
    _pause = fn<_FenceN>('pause').asFunction<_FenceD>(isLeaf: true);
    _isb = fn<_FenceN>('isb').asFunction<_FenceD>(isLeaf: true);
  }

  /// Releases the generated code (the functions must not be used anymore;
  /// [instance] is never disposed).
  void dispose() {
    _rt?.dispose();
    _rt = null;
  }

  // Mutex backend
  // -------------

  static const int _kLockCount = 64;
  static const int _kLockSize = 128;

  void _initMutex() {
    final PosixApi api = PosixApi.instance;
    // The lock table is shared by all isolates of the process (and
    // initialized before it is published, see processglobal.dart).
    final int table = ProcessGlobal.block(
        'atomic_locks', _kLockCount * _kLockSize, (int address) {
      for (int i = 0; i < _kLockCount; i++) {
        api.mutexInit(
            Pointer<Void>.fromAddress(address + i * _kLockSize), nullptr);
      }
    });

    Pointer<Void> lockFor(int address) => Pointer<Void>.fromAddress(table +
        (((address >> 3) ^ (address >> 9)) & (_kLockCount - 1)) * _kLockSize);

    T locked<T>(int address, T Function() body) {
      final Pointer<Void> m = lockFor(address);
      if (api.mutexTryLock(m) != 0) api.mutexLock(m);
      try {
        return body();
      } finally {
        api.mutexUnlock(m);
      }
    }

    int rmw(int old, int value, _Op op) => switch (op) {
          _Op.add => old + value,
          _Op.and => old & value,
          _Op.or => old | value,
          _Op.xor => old ^ value,
          _Op.xchg => value,
        };

    _load32 = (Pointer<Uint32> p) => locked(p.address, () => p.value);
    _store32 =
        (Pointer<Uint32> p, int v) => locked(p.address, () => p.value = v);
    _rmw32 = <_Rmw32D>[
      for (final _Op op in _Op.values)
        (Pointer<Uint32> p, int v) => locked(p.address, () {
              final int old = p.value;
              p.value = rmw(old, v, op) & 0xFFFFFFFF;
              return old;
            }),
    ];
    _cas32 =
        (Pointer<Uint32> p, int expected, int desired) => locked(p.address, () {
              final int old = p.value;
              if (old == expected) p.value = desired;
              return old;
            });
    _load64 = (Pointer<Uint64> p) => locked(p.address, () => p.value);
    _store64 =
        (Pointer<Uint64> p, int v) => locked(p.address, () => p.value = v);
    _rmw64 = <_Rmw64D>[
      for (final _Op op in _Op.values)
        (Pointer<Uint64> p, int v) => locked(p.address, () {
              final int old = p.value;
              p.value = rmw(old, v, op);
              return old;
            }),
    ];
    _cas64 =
        (Pointer<Uint64> p, int expected, int desired) => locked(p.address, () {
              final int old = p.value;
              if (old == expected) p.value = desired;
              return old;
            });
    // Taking and releasing a lock is a full barrier.
    _fence = () => locked(0, () {});
  }
}

// Code generators
// ---------------

abstract class _JitGen {
  void load(BaseAssembler a, int bits);
  void store(BaseAssembler a, int bits);
  void rmw(BaseAssembler a, int bits, _Op op);
  void cas(BaseAssembler a, int bits);
  void fence(BaseAssembler a);
  void pause(BaseAssembler a);
  void isb(BaseAssembler a);
}

/// x86 code: 64-bit hosts (SysV or Win64 arguments) and 32-bit hosts
/// (cdecl: arguments on the stack, 64-bit values in two slots and returned
/// in `edx:eax`).
final class _X86Gen implements _JitGen {
  _X86Gen(Environment env)
      : is64 = env.is64Bit,
        win64 = env.is64Bit && env.isPlatformWindows;

  final bool is64;
  final bool win64;

  X86Gp get _a0 => win64 ? rcx : rdi;
  X86Gp get _a1 => win64 ? rdx : rsi;
  X86Gp get _a2 => win64 ? r8 : rdx;

  X86Gp _w(X86Gp r, int bits) => bits == 32 ? X86Gp.r32(r.id) : r;

  X86Mem _m(X86Gp base, int bits, [int disp = 0]) =>
      bits == 32 ? dwordPtr(base, disp) : qwordPtr(base, disp);

  @override
  void load(BaseAssembler asm, int bits) {
    final X86Assembler a = asm as X86Assembler;
    if (is64) {
      a.mov(_w(rax, bits), _m(_a0, bits));
    } else if (bits == 32) {
      a.mov(ecx, dwordPtr(esp, 4));
      a.mov(eax, dwordPtr(ecx));
    } else {
      // `lock cmpxchg8b` with edx:eax == ecx:ebx == 0 reads the value (and
      // writes it back unchanged when it is zero).
      a.push(ebx);
      a.push(esi);
      a.mov(esi, dwordPtr(esp, 12));
      a.xor_(eax, eax);
      a.xor_(edx, edx);
      a.xor_(ebx, ebx);
      a.xor_(ecx, ecx);
      a.lock().cmpxchg8b(qwordPtr(esi), edx, eax, ecx, ebx);
      a.pop(esi);
      a.pop(ebx);
    }
    a.ret();
  }

  @override
  void store(BaseAssembler asm, int bits) {
    final X86Assembler a = asm as X86Assembler;
    if (is64) {
      // `xchg` with memory is implicitly locked (sequentially consistent).
      a.xchg(_m(_a0, bits), _w(_a1, bits));
      a.ret();
    } else {
      rmw(asm, bits, _Op.xchg);
    }
  }

  @override
  void rmw(BaseAssembler asm, int bits, _Op op) {
    final X86Assembler a = asm as X86Assembler;
    if (is64 || bits == 32) {
      final X86Gp ptr = is64 ? _a0 : ecx;
      final X86Gp val = is64 ? _w(_a1, bits) : edx;
      final X86Gp ret = _w(rax, bits);
      if (!is64) {
        a.mov(ecx, dwordPtr(esp, 4));
        a.mov(edx, dwordPtr(esp, 8));
      }
      switch (op) {
        case _Op.add:
          a.mov(ret, val);
          a.lock().xadd(_m(ptr, bits), ret);
        case _Op.xchg:
          a.mov(ret, val);
          a.xchg(_m(ptr, bits), ret);
        case _Op.and:
        case _Op.or:
        case _Op.xor:
          final X86Gp tmp = is64 ? _w(r10, bits) : esi;
          if (!is64) a.push(esi);
          final Label loop = a.newLabel();
          a.mov(ret, _m(ptr, bits));
          a.bind(loop);
          a.mov(tmp, ret);
          switch (op) {
            case _Op.and:
              a.and_(tmp, val);
            case _Op.or:
              a.or_(tmp, val);
            default:
              a.xor_(tmp, val);
          }
          a.lock().cmpxchg(_m(ptr, bits), tmp, ret);
          a.jnz(loop);
          if (!is64) a.pop(esi);
      }
      a.ret();
      return;
    }

    // 64-bit on a 32-bit host: `lock cmpxchg8b` loop. After two pushes the
    // arguments are `ptr` at [esp+12] and the value at [esp+16..23].
    a.push(ebx);
    a.push(esi);
    a.mov(esi, dwordPtr(esp, 12));
    if (op == _Op.xchg) {
      a.mov(ebx, dwordPtr(esp, 16));
      a.mov(ecx, dwordPtr(esp, 20));
    }
    a.mov(eax, dwordPtr(esi));
    a.mov(edx, dwordPtr(esi, 4));
    final Label loop = a.newLabel();
    a.bind(loop);
    if (op != _Op.xchg) {
      a.mov(ebx, eax);
      a.mov(ecx, edx);
      switch (op) {
        case _Op.add:
          a.add(ebx, dwordPtr(esp, 16));
          a.adc(ecx, dwordPtr(esp, 20));
        case _Op.and:
          a.and_(ebx, dwordPtr(esp, 16));
          a.and_(ecx, dwordPtr(esp, 20));
        case _Op.or:
          a.or_(ebx, dwordPtr(esp, 16));
          a.or_(ecx, dwordPtr(esp, 20));
        default:
          a.xor_(ebx, dwordPtr(esp, 16));
          a.xor_(ecx, dwordPtr(esp, 20));
      }
    }
    a.lock().cmpxchg8b(qwordPtr(esi), edx, eax, ecx, ebx);
    a.jnz(loop);
    a.pop(esi);
    a.pop(ebx);
    a.ret();
  }

  @override
  void cas(BaseAssembler asm, int bits) {
    final X86Assembler a = asm as X86Assembler;
    if (is64) {
      a.mov(_w(rax, bits), _w(_a1, bits));
      a.lock().cmpxchg(_m(_a0, bits), _w(_a2, bits), _w(rax, bits));
    } else if (bits == 32) {
      a.mov(ecx, dwordPtr(esp, 4));
      a.mov(eax, dwordPtr(esp, 8));
      a.mov(edx, dwordPtr(esp, 12));
      a.lock().cmpxchg(dwordPtr(ecx), edx, eax);
    } else {
      a.push(ebx);
      a.push(esi);
      a.mov(esi, dwordPtr(esp, 12));
      a.mov(eax, dwordPtr(esp, 16));
      a.mov(edx, dwordPtr(esp, 20));
      a.mov(ebx, dwordPtr(esp, 24));
      a.mov(ecx, dwordPtr(esp, 28));
      a.lock().cmpxchg8b(qwordPtr(esi), edx, eax, ecx, ebx);
      a.pop(esi);
      a.pop(ebx);
    }
    a.ret();
  }

  @override
  void fence(BaseAssembler asm) {
    final X86Assembler a = asm as X86Assembler;
    if (is64) {
      a.mfence();
    } else {
      a.lock().or_(dwordPtr(esp), 0);
    }
    a.ret();
  }

  @override
  void pause(BaseAssembler asm) {
    final X86Assembler a = asm as X86Assembler;
    a.pause();
    a.ret();
  }

  @override
  void isb(BaseAssembler asm) {
    // x86 keeps instruction fetch coherent with stores (a serializing
    // instruction isn't needed for cross-modifying code that is published
    // with a release store and read with an acquire load).
    (asm as X86Assembler).ret();
  }
}

/// AArch64 code (arguments in x0..x2, result in x0).
final class _A64Gen implements _JitGen {
  _A64Gen({required this.lse});

  final bool lse;

  A64Gp _r(int id, int bits) => bits == 32 ? A64Gp(id, 32) : A64Gp(id, 64);

  /// `dmb ish`.
  static const int _kIsh = 0xB;

  /// `isb sy`.
  static const int _kSy = 0xF;

  @override
  void load(BaseAssembler asm, int bits) {
    final A64Assembler a = asm as A64Assembler;
    a.ldar(_r(0, bits), A64Mem.base(x0));
    a.ret(x30);
  }

  @override
  void store(BaseAssembler asm, int bits) {
    final A64Assembler a = asm as A64Assembler;
    a.stlr(_r(1, bits), A64Mem.base(x0));
    a.ret(x30);
  }

  @override
  void rmw(BaseAssembler asm, int bits, _Op op) {
    final A64Assembler a = asm as A64Assembler;
    final A64Gp v = _r(1, bits);
    final A64Mem m = A64Mem.base(x0);
    if (lse) {
      final A64Gp r = _r(0, bits);
      switch (op) {
        case _Op.add:
          a.ldaddal(v, r, m);
        case _Op.and:
          // `ldclr` clears the bits set in the operand.
          a.mvn(v, v);
          a.ldclral(v, r, m);
        case _Op.or:
          a.ldsetal(v, r, m);
        case _Op.xor:
          a.ldeoral(v, r, m);
        case _Op.xchg:
          a.swpal(v, r, m);
      }
      a.ret(x30);
      return;
    }

    final A64Gp old = _r(3, bits);
    final A64Gp upd = _r(4, bits);
    final Label loop = a.newLabel();
    a.bind(loop);
    a.ldaxr(old, m);
    switch (op) {
      case _Op.add:
        a.add(upd, old, v);
      case _Op.and:
        a.and_(upd, old, v);
      case _Op.or:
        a.orr(upd, old, v);
      case _Op.xor:
        a.eor(upd, old, v);
      case _Op.xchg:
        break;
    }
    // NOTE: asmjit takes the operand size of `stlxr` from the status
    // register (`check_signature(o0, o1)`): `stlxr x5, x4, [x0]` encodes
    // the 64-bit form with status in w5.
    a.stlxr(_r(5, bits), op == _Op.xchg ? v : upd, m);
    a.cbnz(w5, loop);
    a.mov(_r(0, bits), old);
    a.ret(x30);
  }

  @override
  void cas(BaseAssembler asm, int bits) {
    final A64Assembler a = asm as A64Assembler;
    final A64Gp expected = _r(1, bits);
    final A64Gp desired = _r(2, bits);
    final A64Mem m = A64Mem.base(x0);
    if (lse) {
      // `casal` loads the previous value into the compare register.
      a.casal(expected, desired, m);
      a.mov(_r(0, bits), expected);
      a.ret(x30);
      return;
    }

    final A64Gp old = _r(3, bits);
    final Label loop = a.newLabel();
    final Label fail = a.newLabel();
    a.bind(loop);
    a.ldaxr(old, m);
    a.cmp(old, expected);
    a.bne(fail);
    a.stlxr(_r(5, bits), desired, m);
    a.cbnz(w5, loop);
    a.mov(_r(0, bits), old);
    a.ret(x30);
    a.bind(fail);
    a.clrex(0xF);
    a.mov(_r(0, bits), old);
    a.ret(x30);
  }

  @override
  void fence(BaseAssembler asm) {
    final A64Assembler a = asm as A64Assembler;
    a.dmb(_kIsh);
    a.ret(x30);
  }

  @override
  void pause(BaseAssembler asm) {
    final A64Assembler a = asm as A64Assembler;
    a.yield();
    a.ret(x30);
  }

  @override
  void isb(BaseAssembler asm) {
    final A64Assembler a = asm as A64Assembler;
    a.isb(_kSy);
    a.ret(x30);
  }
}

/// AArch32 code (AAPCS: arguments in r0..r3, 64-bit values in even/odd
/// register pairs - `r2:r3` for the second argument of 64-bit functions,
/// the third one on the stack - and results in r0 or r0:r1).
///
/// Sequentially consistent operations follow the C11 → ARMv7 mapping:
/// `dmb ish` before and after every read-modify-write, loads are followed
/// by `dmb ish` and stores surrounded by it.
final class _A32Gen implements _JitGen {
  /// `dmb ish` / `isb sy` options.
  static const int _kIsh = 0xB;
  static const int _kSy = 0xF;

  static const a32.A32Gp r0 = a32.r0, r1 = a32.r1, r2 = a32.r2, r3 = a32.r3;
  static const a32.A32Gp r4 = a32.r4, r5 = a32.r5, r6 = a32.r6, r7 = a32.r7;
  static const a32.A32Gp r12 = a32.r12;

  void _ret(a32.A32Assembler a) => a.bx(a32.lr);

  @override
  void load(BaseAssembler asm, int bits) {
    final a32.A32Assembler a = asm as a32.A32Assembler;
    if (bits == 32) {
      a.ldr(r0, a32.ptr(r0));
    } else {
      // `ldrexd` is single-copy atomic for 64 bits (`ldrd` isn't without
      // LPAE); the exclusive monitor is released by `clrex`.
      a.ldrexd(r2, r3, a32.ptr(r0));
      a.clrex();
      a.mov(r0, r2);
      a.mov(r1, r3);
    }
    a.dmb(_kIsh);
    _ret(a);
  }

  @override
  void store(BaseAssembler asm, int bits) {
    final a32.A32Assembler a = asm as a32.A32Assembler;
    if (bits == 32) {
      a.dmb(_kIsh);
      a.str(r1, a32.ptr(r0));
      a.dmb(_kIsh);
      _ret(a);
      return;
    }
    rmw(asm, bits, _Op.xchg);
  }

  @override
  void rmw(BaseAssembler asm, int bits, _Op op) {
    final a32.A32Assembler a = asm as a32.A32Assembler;
    final Label loop = a.newLabel();
    if (bits == 32) {
      // r1 = value, r2 = old, r3 = new, r12 = status.
      a.dmb(_kIsh);
      a.bind(loop);
      a.ldrex(r2, a32.ptr(r0));
      switch (op) {
        case _Op.add:
          a.add(r3, r2, r1);
        case _Op.and:
          a.and_(r3, r2, r1);
        case _Op.or:
          a.orr(r3, r2, r1);
        case _Op.xor:
          a.eor(r3, r2, r1);
        case _Op.xchg:
          break;
      }
      a.strex(r12, op == _Op.xchg ? r1 : r3, a32.ptr(r0));
      a.cmp(r12, 0);
      a.b(A32Cond.ne, loop);
      a.dmb(_kIsh);
      a.mov(r0, r2);
      _ret(a);
      return;
    }

    // 64 bits: value in r2:r3, old in r4:r5, new in r6:r7.
    a.push(a32.regList(<a32.A32Gp>[r4, r5, r6, r7]));
    a.dmb(_kIsh);
    a.bind(loop);
    a.ldrexd(r4, r5, a32.ptr(r0));
    switch (op) {
      case _Op.add:
        a.adds(r6, r4, r2);
        a.adc(r7, r5, r3);
      case _Op.and:
        a.and_(r6, r4, r2);
        a.and_(r7, r5, r3);
      case _Op.or:
        a.orr(r6, r4, r2);
        a.orr(r7, r5, r3);
      case _Op.xor:
        a.eor(r6, r4, r2);
        a.eor(r7, r5, r3);
      case _Op.xchg:
        a.mov(r6, r2);
        a.mov(r7, r3);
    }
    a.strexd(r12, r6, r7, a32.ptr(r0));
    a.cmp(r12, 0);
    a.b(A32Cond.ne, loop);
    a.dmb(_kIsh);
    a.mov(r0, r4);
    a.mov(r1, r5);
    a.pop(a32.regList(<a32.A32Gp>[r4, r5, r6, r7]));
    _ret(a);
  }

  @override
  void cas(BaseAssembler asm, int bits) {
    final a32.A32Assembler a = asm as a32.A32Assembler;
    final Label loop = a.newLabel();
    final Label fail = a.newLabel();
    final Label done = a.newLabel();
    if (bits == 32) {
      // r1 = expected, r2 = desired, r3 = old, r12 = status.
      a.dmb(_kIsh);
      a.bind(loop);
      a.ldrex(r3, a32.ptr(r0));
      a.cmp(r3, r1);
      a.b(A32Cond.ne, fail);
      a.strex(r12, r2, a32.ptr(r0));
      a.cmp(r12, 0);
      a.b(A32Cond.ne, loop);
      a.b(done);
      a.bind(fail);
      a.clrex();
      a.bind(done);
      a.dmb(_kIsh);
      a.mov(r0, r3);
      _ret(a);
      return;
    }

    // 64 bits: expected in r2:r3, desired at [sp] (r6:r7 after the push),
    // old in r4:r5.
    a.push(a32.regList(<a32.A32Gp>[r4, r5, r6, r7]));
    a.ldr(r6, a32.ptr(a32.sp, 16));
    a.ldr(r7, a32.ptr(a32.sp, 20));
    a.dmb(_kIsh);
    a.bind(loop);
    a.ldrexd(r4, r5, a32.ptr(r0));
    a.cmp(r4, r2);
    a.cmp(A32Cond.eq, r5, r3);
    a.b(A32Cond.ne, fail);
    a.strexd(r12, r6, r7, a32.ptr(r0));
    a.cmp(r12, 0);
    a.b(A32Cond.ne, loop);
    a.b(done);
    a.bind(fail);
    a.clrex();
    a.bind(done);
    a.dmb(_kIsh);
    a.mov(r0, r4);
    a.mov(r1, r5);
    a.pop(a32.regList(<a32.A32Gp>[r4, r5, r6, r7]));
    _ret(a);
  }

  @override
  void fence(BaseAssembler asm) {
    final a32.A32Assembler a = asm as a32.A32Assembler;
    a.dmb(_kIsh);
    _ret(a);
  }

  @override
  void pause(BaseAssembler asm) {
    final a32.A32Assembler a = asm as a32.A32Assembler;
    a.yield_();
    _ret(a);
  }

  @override
  void isb(BaseAssembler asm) {
    final a32.A32Assembler a = asm as a32.A32Assembler;
    a.isb(_kSy);
    _ret(a);
  }
}

/// RISC-V 64 code (arguments in a0..a2, result in a0; 32-bit values are
/// sign-extended in registers, as the psABI requires).
///
/// Sequentially consistent operations follow the psABI mapping (RISC-V
/// ISA manual, "Code Porting and Mapping Guidelines"): AMOs `.aqrl`,
/// `lr.aqrl`/`sc.rl` loops, loads `fence rw,rw; l; fence r,rw` and stores
/// `fence rw,w; s` (plus a trailing `fence rw,rw`, stronger than needed).
final class _RV64Gen implements _JitGen {
  static const int _kRW = rv.RVFence.kRW;
  static const int _kR = rv.RVFence.kR;
  static const int _kW = rv.RVFence.kW;

  @override
  void load(BaseAssembler asm, int bits) {
    final rv.RV64Assembler a = asm as rv.RV64Assembler;
    a.fence(_kRW, _kRW);
    if (bits == 32) {
      a.lw(rv.a0, rv.ptr(rv.a0));
    } else {
      a.ld(rv.a0, rv.ptr(rv.a0));
    }
    a.fence(_kR, _kRW);
    a.ret();
  }

  @override
  void store(BaseAssembler asm, int bits) {
    final rv.RV64Assembler a = asm as rv.RV64Assembler;
    a.fence(_kRW, _kW);
    if (bits == 32) {
      a.sw(rv.a1, rv.ptr(rv.a0));
    } else {
      a.sd(rv.a1, rv.ptr(rv.a0));
    }
    a.fence(_kRW, _kRW);
    a.ret();
  }

  @override
  void rmw(BaseAssembler asm, int bits, _Op op) {
    final rv.RV64Assembler a = asm as rv.RV64Assembler;
    final rv.RVMem m = rv.ptr(rv.a0);
    if (bits == 32) {
      switch (op) {
        case _Op.add:
          a.amoadd_w_aqrl(rv.a0, rv.a1, m);
        case _Op.and:
          a.amoand_w_aqrl(rv.a0, rv.a1, m);
        case _Op.or:
          a.amoor_w_aqrl(rv.a0, rv.a1, m);
        case _Op.xor:
          a.amoxor_w_aqrl(rv.a0, rv.a1, m);
        case _Op.xchg:
          a.amoswap_w_aqrl(rv.a0, rv.a1, m);
      }
    } else {
      switch (op) {
        case _Op.add:
          a.amoadd_d_aqrl(rv.a0, rv.a1, m);
        case _Op.and:
          a.amoand_d_aqrl(rv.a0, rv.a1, m);
        case _Op.or:
          a.amoor_d_aqrl(rv.a0, rv.a1, m);
        case _Op.xor:
          a.amoxor_d_aqrl(rv.a0, rv.a1, m);
        case _Op.xchg:
          a.amoswap_d_aqrl(rv.a0, rv.a1, m);
      }
    }
    a.ret();
  }

  @override
  void cas(BaseAssembler asm, int bits) {
    final rv.RV64Assembler a = asm as rv.RV64Assembler;
    final rv.RVMem m = rv.ptr(rv.a0);
    final Label loop = a.newLabel();
    final Label done = a.newLabel();
    // t0 = old, t1 = status.
    if (bits == 32) {
      // `lr.w` sign-extends: compare with the sign-extended expected value.
      a.sext_w(rv.a1, rv.a1);
      a.bind(loop);
      a.lr_w_aqrl(rv.t0, m);
      a.bne(rv.t0, rv.a1, done);
      a.sc_w_rl(rv.t1, rv.a2, m);
      a.bnez(rv.t1, loop);
    } else {
      a.bind(loop);
      a.lr_d_aqrl(rv.t0, m);
      a.bne(rv.t0, rv.a1, done);
      a.sc_d_rl(rv.t1, rv.a2, m);
      a.bnez(rv.t1, loop);
    }
    a.bind(done);
    a.mv(rv.a0, rv.t0);
    a.ret();
  }

  @override
  void fence(BaseAssembler asm) {
    final rv.RV64Assembler a = asm as rv.RV64Assembler;
    a.fence(_kRW, _kRW);
    a.ret();
  }

  @override
  void pause(BaseAssembler asm) {
    final rv.RV64Assembler a = asm as rv.RV64Assembler;
    a.pause();
    a.ret();
  }

  @override
  void isb(BaseAssembler asm) {
    final rv.RV64Assembler a = asm as rv.RV64Assembler;
    a.fence_i();
    a.ret();
  }
}
