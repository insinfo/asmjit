// Atomic operations on native memory (threading/nativeatomic.dart): the
// semantics of every operation on every backend the host can run, and
// several isolates hammering shared counters.

import 'dart:ffi';
import 'dart:isolate';

import 'package:asmjit/src/blend2d/threading/nativeatomic.dart';
import 'package:ffi/ffi.dart' as ffi;
import 'package:test/test.dart';

const int kIsolates = 4;
const int kIterations = 20000;

/// Shared block layout (byte offsets).
const int kAdd32 = 0;
const int kCas32 = 64;
const int kAdd64 = 128;
const int kCas64 = 192;
const int kBits32 = 256;
const int kBits64 = 320;
const int kLock = 384;
const int kGuarded = 448;
const int kXor32 = 512;
const int kBlockSize = 576;

Pointer<Uint32> _u32(int base, int offset) =>
    Pointer<Uint32>.fromAddress(base + offset);
Pointer<Uint64> _u64(int base, int offset) =>
    Pointer<Uint64>.fromAddress(base + offset);

/// The work of one isolate: [index] selects its bits. Returns the number of
/// unexpected results.
int _hammer(NativeAtomicOps ops, int base, int index, int iterations) {
  int errors = 0;
  final int myBit32 = 1 << index;
  final int myBit64 = 1 << (index + 40);
  for (int i = 0; i < iterations; i++) {
    ops.fetchAdd32(_u32(base, kAdd32), 1);
    ops.fetchAdd64(_u64(base, kAdd64), 0x100000001);
    ops.fetchSub64(_u64(base, kAdd64), 1);

    // CAS increments.
    int v = ops.load32(_u32(base, kCas32));
    for (;;) {
      final int prev = ops.compareExchange32(_u32(base, kCas32), v, v + 1);
      if (prev == v) break;
      v = prev;
    }
    int w = ops.load64(_u64(base, kCas64));
    for (;;) {
      final int prev =
          ops.compareExchange64(_u64(base, kCas64), w, w + 0x10000000F);
      if (prev == w) break;
      w = prev;
    }

    // Each isolate owns one bit: set it (it must have been clear), then
    // clear it (it must have been set).
    if (ops.fetchOr32(_u32(base, kBits32), myBit32) & myBit32 != 0) errors++;
    if (ops.fetchAnd32(_u32(base, kBits32), ~myBit32) & myBit32 == 0) {
      errors++;
    }
    if (ops.fetchOr64(_u64(base, kBits64), myBit64) & myBit64 != 0) errors++;
    if (ops.fetchAnd64(_u64(base, kBits64), ~myBit64) & myBit64 == 0) {
      errors++;
    }
    ops.fetchXor32(_u32(base, kXor32), myBit32);

    // Spin lock (exchange + release store) protecting a plain counter.
    while (ops.exchange32(_u32(base, kLock), 1) != 0) {}
    final Pointer<Uint64> guarded = _u64(base, kGuarded);
    guarded.value = guarded.value + 3;
    ops.store32(_u32(base, kLock), 0);
  }
  ops.fence();
  return errors;
}

void _isolateMain(List<Object> args) {
  final NativeAtomicBackend backend =
      NativeAtomicBackend.values[args[0] as int];
  final int base = args[1] as int;
  final int index = args[2] as int;
  final SendPort done = args[3] as SendPort;
  done.send(
      _hammer(NativeAtomicOps.forBackend(backend), base, index, kIterations));
}

void main() {
  for (final NativeAtomicBackend backend in NativeAtomicOps.supportedBackends) {
    group('$backend', () {
      late NativeAtomicOps ops;
      late Pointer<Uint8> block;

      setUpAll(() => ops = NativeAtomicOps.forBackend(backend));
      setUp(() => block = ffi.calloc<Uint8>(kBlockSize));
      tearDown(() => ffi.calloc.free(block));

      test('32-bit operations', () {
        final Pointer<Uint32> p = block.cast<Uint32>();
        ops.store32(p, 0xFFFFFFF0);
        expect(ops.load32(p), 0xFFFFFFF0);
        expect(ops.fetchAdd32(p, 0x20), 0xFFFFFFF0);
        expect(p.value, 0x10); // wraps
        expect(ops.fetchSub32(p, 0x11), 0x10);
        expect(p.value, 0xFFFFFFFF);
        expect(ops.fetchAnd32(p, 0x0F0F0F0F), 0xFFFFFFFF);
        expect(p.value, 0x0F0F0F0F);
        expect(ops.fetchOr32(p, 0xF0000000), 0x0F0F0F0F);
        expect(p.value, 0xFF0F0F0F);
        expect(ops.fetchXor32(p, 0xFFFFFFFF), 0xFF0F0F0F);
        expect(p.value, 0x00F0F0F0);
        expect(ops.exchange32(p, 0x80000001), 0x00F0F0F0);
        expect(p.value, 0x80000001);
        expect(ops.compareExchange32(p, 1, 2), 0x80000001);
        expect(p.value, 0x80000001);
        expect(ops.compareExchange32(p, 0x80000001, 7), 0x80000001);
        expect(p.value, 7);
        // Neighbors are untouched.
        expect((block + 4).cast<Uint32>().value, 0);
        ops.fence();
      });

      test('64-bit operations', () {
        final Pointer<Uint64> p = (block + 8).cast<Uint64>();
        ops.store64(p, 0x00000000FFFFFFFF);
        expect(ops.load64(p), 0x00000000FFFFFFFF);
        expect(ops.fetchAdd64(p, 1), 0x00000000FFFFFFFF);
        expect(p.value, 0x0000000100000000); // carry into the high word
        expect(ops.fetchSub64(p, 1), 0x0000000100000000);
        expect(p.value, 0x00000000FFFFFFFF);
        expect(ops.fetchSub64(p, 0x100000000), 0x00000000FFFFFFFF);
        expect(p.value, -1);
        ops.store64(p, -1);
        expect(ops.fetchAnd64(p, 0x7F00FF0000FF00FF), -1);
        expect(p.value, 0x7F00FF0000FF00FF);
        expect(ops.fetchOr64(p, -0x8000000000000000), 0x7F00FF0000FF00FF);
        expect(p.value, 0x7F00FF0000FF00FF | -0x8000000000000000);
        expect(ops.fetchXor64(p, -1), 0x7F00FF0000FF00FF | -0x8000000000000000);
        expect(p.value, ~(0x7F00FF0000FF00FF | -0x8000000000000000));
        final int before = p.value;
        expect(ops.exchange64(p, 0x123456789ABCDEF0), before);
        expect(p.value, 0x123456789ABCDEF0);
        expect(ops.compareExchange64(p, 0x123456789ABCDEF1, 5),
            0x123456789ABCDEF0);
        expect(p.value, 0x123456789ABCDEF0);
        expect(ops.compareExchange64(p, 0x123456789ABCDEF0, -5),
            0x123456789ABCDEF0);
        expect(p.value, -5);
        expect(block.cast<Uint64>().value, 0);
        expect((block + 16).cast<Uint64>().value, 0);
      });

      test('$kIsolates isolates hammer shared counters', () async {
        final int base = block.address;
        _u32(base, kXor32).value = 0;
        final ReceivePort done = ReceivePort();
        final List<Isolate> isolates = <Isolate>[
          for (int i = 0; i < kIsolates; i++)
            await Isolate.spawn(
                _isolateMain, <Object>[backend.index, base, i, done.sendPort]),
        ];
        // The test isolate takes part too.
        expect(_hammer(ops, base, kIsolates, kIterations), 0);
        expect(await done.take(kIsolates).toList(),
            List<int>.filled(kIsolates, 0));
        done.close();
        expect(isolates.length, kIsolates);

        const int n = (kIsolates + 1) * kIterations;
        expect(_u32(base, kAdd32).value, n);
        expect(_u32(base, kCas32).value, n);
        expect(_u64(base, kAdd64).value, n * 0x100000000);
        expect(_u64(base, kCas64).value, n * 0x10000000F);
        expect(_u32(base, kBits32).value, 0);
        expect(_u64(base, kBits64).value, 0);
        expect(_u32(base, kLock).value, 0);
        expect(_u64(base, kGuarded).value, n * 3);
        // kIterations is even: every bit was toggled an even number of
        // times.
        expect(_u32(base, kXor32).value, 0);
      }, timeout: const Timeout(Duration(minutes: 2)));
    });
  }

  test('default backend', () {
    expect(NativeAtomicOps.supportedBackends,
        contains(NativeAtomicOps.defaultBackend));
    expect(NativeAtomicOps.instance.backend, NativeAtomicOps.defaultBackend);
  });
}
