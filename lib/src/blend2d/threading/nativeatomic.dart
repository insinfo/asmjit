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
//   - Other hosts (arm32, riscv64, ... until the port's asmjit targets
//     them): every operation runs under one of 64 process-global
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

import 'package:asmjit/asmjit.dart';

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
      NativeAtomicBackend.mutex =>
        throw ArgumentError.value(backend, 'backend', 'not a JIT backend'),
    };

    final Map<String, CodeHolder> out = <String, CodeHolder>{};
    void add(String name, void Function(BaseAssembler a) body) {
      final CodeHolder code = CodeHolder(env: env);
      body(env.arch.isX86Family ? X86Assembler(code) : A64Assembler(code));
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
