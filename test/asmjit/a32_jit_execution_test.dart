// Executes JIT-compiled A32 code on 32-bit ARM Linux hosts (the CI runs the
// linux-arm32 job under QEMU): arithmetic, conditional execution, loads and
// stores, branches and calls, literal pools, VFP and ASIMD. The functions
// follow the AAPCS with the hard-float variant of Linux armhf (integer
// arguments in r0-r3, floating point ones in d0-d7/s0-s15).
//
// Other hosts skip these tests (test/support/host.dart); the encodings are
// validated against LLVM by test/asmjit/a32_encoding_goldens_test.dart.
import 'dart:ffi';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/a32.dart' as a32;
import 'package:ffi/ffi.dart' as pkgffi;
import 'package:test/test.dart';

import '../support/host.dart';

typedef _I2Native = Int32 Function(Int32, Int32);
typedef _I2Dart = int Function(int, int);
typedef _I1Native = Int32 Function(Int32);
typedef _I1Dart = int Function(int);
typedef _I0Native = Int32 Function();
typedef _I0Dart = int Function();
typedef _PtrNative = Void Function(Pointer<Int32>);
typedef _PtrDart = void Function(Pointer<Int32>);
typedef _Ptr3Native = Void Function(
    Pointer<Int32>, Pointer<Int32>, Pointer<Int32>);
typedef _Ptr3Dart = void Function(
    Pointer<Int32>, Pointer<Int32>, Pointer<Int32>);
typedef _SumNative = Int32 Function(Pointer<Int32>, Int32);
typedef _SumDart = int Function(Pointer<Int32>, int);
typedef _D2Native = Double Function(Double, Double);
typedef _D2Dart = double Function(double, double);
typedef _D0Native = Double Function();
typedef _D0Dart = double Function();
typedef _IToDNative = Double Function(Int32);
typedef _IToDDart = double Function(int);
typedef _DToINative = Int32 Function(Double);
typedef _DToIDart = int Function(double);
typedef _F2Native = Float Function(Float, Float);
typedef _F2Dart = double Function(double, double);

/// Thrown by the assemble-only `jit()`: the function was assembled.
class _Assembled implements Exception {}

void main() {
  // On every host: each function assembles (A32 environment, labels
  // resolved), without being executed.
  group('A32 JIT functions assemble', () {
    _tests((name, body) {
      test(name, () => expect(body, throwsA(isA<_Assembled>())));
    }, (build) {
      final code = CodeHolder(env: Environment.arm());
      build(A32Assembler(code));
      code.flatten();
      code.resolveCrossSectionFixups();
      expect(code.hasUnresolvedFixups, isFalse);
      throw _Assembled();
    });
  });

  group('A32 JIT execution', () {
    late JitRuntime rt;

    setUp(() => rt = JitRuntime());
    tearDown(() => rt.dispose());

    _tests(test, (build) {
      final code = CodeHolder(env: rt.environment);
      build(A32Assembler(code));
      return rt.add(code).pointer;
    });
  }, skip: skipUnlessArm32Host);
}

/// The functions: [test] registers a test, [jit] assembles a function and
/// returns its address.
void _tests(void Function(String name, void Function() body) test,
    Pointer<Void> Function(void Function(A32Assembler a) build) jit) {
  {
    test('add r0, r0, r1', () {
      final f = jit((a) {
        a.add(a32.r0, a32.r0, a32.r1);
        a.bx(a32.lr);
      }).cast<NativeFunction<_I2Native>>().asFunction<_I2Dart>();
      expect(f(40, 2), 42);
      expect(f(-5, 3), -2);
    });

    test('shifted operands and immediates', () {
      // (a << 3) - (b >> 1) + 0xFF00
      final f = jit((a) {
        a.mov(a32.r0, a32.r0, a32.lsl(3));
        a.sub(a32.r0, a32.r0, a32.r1, a32.asr(1));
        a.add(a32.r0, a32.r0, 0xFF00);
        a.bx(a32.lr);
      }).cast<NativeFunction<_I2Native>>().asFunction<_I2Dart>();
      expect(f(5, 10), (5 << 3) - (10 >> 1) + 0xFF00);
      expect(f(-1, -8), -8 + 4 + 0xFF00);
    });

    test('conditional execution (signed max)', () {
      final f = jit((a) {
        a.cmp(a32.r0, a32.r1);
        a.mov(A32Cond.lt, a32.r0, a32.r1);
        a.bx(a32.lr);
      }).cast<NativeFunction<_I2Native>>().asFunction<_I2Dart>();
      expect(f(3, 7), 7);
      expect(f(7, 3), 7);
      expect(f(-3, -7), -3);
    });

    test('loop with labels (sum 1..n)', () {
      final f = jit((a) {
        final loop = a.newLabel();
        final done = a.newLabel();
        a.mov(a32.r1, 0);
        a.cmp(a32.r0, 0);
        a.b(A32Cond.eq, done);
        a.bind(loop);
        a.add(a32.r1, a32.r1, a32.r0);
        a.subs(a32.r0, a32.r0, 1);
        a.b(A32Cond.ne, loop);
        a.bind(done);
        a.mov(a32.r0, a32.r1);
        a.bx(a32.lr);
      }).cast<NativeFunction<_I1Native>>().asFunction<_I1Dart>();
      expect(f(0), 0);
      expect(f(10), 55);
      expect(f(1000), 500500);
    });

    test('loads and stores through a pointer', () {
      // p[2] = p[0] + p[1]; p[3] = (uint8)p[0] (ldrb); p[4] = -p[1] (rsb)
      final f = jit((a) {
        a.ldr(a32.r1, a32.ptr(a32.r0));
        a.ldr(a32.r2, a32.ptr(a32.r0, 4));
        a.add(a32.r3, a32.r1, a32.r2);
        a.str(a32.r3, a32.ptr(a32.r0, 8));
        a.ldrb(a32.r3, a32.ptr(a32.r0));
        a.str(a32.r3, a32.ptr(a32.r0, 12));
        a.rsb(a32.r2, a32.r2, 0);
        a.mov(a32.r3, 16);
        a.str(a32.r2, a32.ptrIndex(a32.r0, a32.r3));
        a.bx(a32.lr);
      }).cast<NativeFunction<_PtrNative>>().asFunction<_PtrDart>();
      final p = pkgffi.calloc<Int32>(5);
      try {
        p[0] = 0x1234;
        p[1] = 0x55;
        f(p);
        expect(p[2], 0x1234 + 0x55);
        expect(p[3], 0x34);
        expect(p[4], -0x55);
      } finally {
        pkgffi.calloc.free(p);
      }
    });

    test('post-index addressing (array sum)', () {
      // sum(p, n): ldr r3, [r0], #4 in a loop.
      final f = jit((a) {
        final loop = a.newLabel();
        a.mov(a32.r2, 0);
        a.bind(loop);
        a.ldr(a32.r3, a32.ptrPost(a32.r0, 4));
        a.add(a32.r2, a32.r2, a32.r3);
        a.subs(a32.r1, a32.r1, 1);
        a.b(A32Cond.ne, loop);
        a.mov(a32.r0, a32.r2);
        a.bx(a32.lr);
      }).cast<NativeFunction<_SumNative>>().asFunction<_SumDart>();
      final p = pkgffi.calloc<Int32>(8);
      try {
        var expected = 0;
        for (var i = 0; i < 8; i++) {
          p[i] = i * 3 + 1;
          expected += p[i];
        }
        expect(f(p, 8), expected);
      } finally {
        pkgffi.calloc.free(p);
      }
    });

    test('push/pop and a call (bl) to a local function', () {
      // f(x) = square(x) + x
      final f = jit((a) {
        final square = a.newLabel();
        a.push(a32.regList([a32.r4, a32.lr]));
        a.mov(a32.r4, a32.r0);
        a.bl(square);
        a.add(a32.r0, a32.r0, a32.r4);
        a.pop(a32.regList([a32.r4, a32.pc]));
        a.bind(square);
        a.mul(a32.r0, a32.r0, a32.r0);
        a.bx(a32.lr);
      }).cast<NativeFunction<_I1Native>>().asFunction<_I1Dart>();
      expect(f(7), 56);
      expect(f(-3), 6);
    });

    test('call through a register (adr + blx)', () {
      // g(x) = inc(x) * 2, inc(x) = x + 100 (called through r1).
      final g = jit((a) {
        final inc = a.newLabel();
        a.push(a32.regList([a32.r4, a32.lr]));
        a.adr(a32.r1, inc);
        a.blx(a32.r1);
        a.add(a32.r0, a32.r0, a32.r0);
        a.pop(a32.regList([a32.r4, a32.pc]));
        a.bind(inc);
        a.add(a32.r0, a32.r0, 100);
        a.bx(a32.lr);
      }).cast<NativeFunction<_I1Native>>().asFunction<_I1Dart>();
      expect(g(5), 210);
    });

    test('constants: movw/movt, mvn and the literal pool', () {
      final f = jit((a) {
        a.movImm32(a32.r0, 0x12345678);
        a.movImm32(a32.r1, 0xFFFFFF00);
        a.add(a32.r0, a32.r0, a32.r1);
        a.ldrLiteral(a32.r2, 0x0BADF00D);
        a.eor(a32.r0, a32.r0, a32.r2);
        a.bx(a32.lr);
        a.embedLiteralPool();
      }).cast<NativeFunction<_I0Native>>().asFunction<_I0Dart>();
      expect(f(), ((0x12345678 + 0xFFFFFF00) ^ 0x0BADF00D).toSigned(32));
    });

    test('bit field and extend instructions', () {
      // ubfx(r0, 4, 8) + sxtb(r1)
      final f = jit((a) {
        a.ubfx(a32.r0, a32.r0, 4, 8);
        a.sxtb(a32.r1, a32.r1);
        a.add(a32.r0, a32.r0, a32.r1);
        a.bx(a32.lr);
      }).cast<NativeFunction<_I2Native>>().asFunction<_I2Dart>();
      expect(f(0xABCD, 0x80), 0xBC - 128);
      expect(f(0x0FF0, 0x7F), 0xFF + 0x7F);
    });

    test('VFP: double arithmetic', () {
      // (a * b) + b - a / 2
      final f = jit((a) {
        a.vmov(A32DataType.f64, a32.d2, 0.5);
        a.vmul(A32DataType.f64, a32.d3, a32.d0, a32.d1);
        a.vadd(A32DataType.f64, a32.d3, a32.d3, a32.d1);
        a.vmul(A32DataType.f64, a32.d2, a32.d0, a32.d2);
        a.vsub(A32DataType.f64, a32.d0, a32.d3, a32.d2);
        a.bx(a32.lr);
      }).cast<NativeFunction<_D2Native>>().asFunction<_D2Dart>();
      expect(f(3.0, 4.0), 3.0 * 4.0 + 4.0 - 1.5);
      expect(f(-2.5, 0.25), -2.5 * 0.25 + 0.25 + 1.25);
    });

    test('VFP: single precision, sqrt and divide', () {
      // sqrt(a) / b
      final f = jit((a) {
        a.vsqrt(A32DataType.f32, a32.s0, a32.s0);
        a.vdiv(A32DataType.f32, a32.s0, a32.s0, a32.s1);
        a.bx(a32.lr);
      }).cast<NativeFunction<_F2Native>>().asFunction<_F2Dart>();
      expect(f(16.0, 2.0), 2.0);
      expect(f(2.25, 0.5), 3.0);
    });

    test('VFP: compare, vmrs and conditional move (max)', () {
      final f = jit((a) {
        a.vcmp(A32DataType.f64, a32.d0, a32.d1);
        a.vmrs(a32.pc); // vmrs APSR_nzcv, fpscr
        a.vmov(A32Cond.lt, A32DataType.f64, a32.d0, a32.d1);
        a.bx(a32.lr);
      }).cast<NativeFunction<_D2Native>>().asFunction<_D2Dart>();
      expect(f(1.5, 2.5), 2.5);
      expect(f(2.5, 1.5), 2.5);
      expect(f(-1.0, -3.0), -1.0);
    });

    test('VFP: integer to double', () {
      final toDouble = jit((a) {
        a.vmov(a32.s0, a32.r0);
        a.vcvt(A32DataType.f64, A32DataType.s32, a32.d0, a32.s0);
        a.bx(a32.lr);
      }).cast<NativeFunction<_IToDNative>>().asFunction<_IToDDart>();
      expect(toDouble(-7), -7.0);
      expect(toDouble(123456), 123456.0);
    });

    test('VFP: double to integer (round towards zero)', () {
      final toInt = jit((a) {
        a.vcvt(A32DataType.s32, A32DataType.f64, a32.s0, a32.d0);
        a.vmov(a32.r0, a32.s0);
        a.bx(a32.lr);
      }).cast<NativeFunction<_DToINative>>().asFunction<_DToIDart>();
      expect(toInt(3.99), 3);
      expect(toInt(-3.99), -3);
    });

    test('VFP: literal pool double (vldr)', () {
      final f = jit((a) {
        a.vldrLiteral(a32.d0, 3.25);
        a.vldrLiteral(a32.d1, -0.125);
        a.vadd(A32DataType.f64, a32.d0, a32.d0, a32.d1);
        a.bx(a32.lr);
        a.embedLiteralPool();
      }).cast<NativeFunction<_D0Native>>().asFunction<_D0Dart>();
      expect(f(), 3.125);
    });

    test('VFP: vpush/vpop of callee-saved registers', () {
      final f = jit((a) {
        a.vpush(A32DataType.f64, a32.vecList(a32.d8, 2));
        a.vmov(A32DataType.f64, a32.d8, a32.d0);
        a.vadd(A32DataType.f64, a32.d9, a32.d8, a32.d1);
        a.vmov(A32DataType.f64, a32.d0, a32.d9);
        a.vpop(A32DataType.f64, a32.vecList(a32.d8, 2));
        a.bx(a32.lr);
      }).cast<NativeFunction<_D2Native>>().asFunction<_D2Dart>();
      expect(f(1.25, 2.5), 3.75);
    });

    test('ASIMD: vld1/vadd/vst1 on four int32 lanes', () {
      // c[i] = a[i] + b[i] * 2
      final f = jit((a) {
        a.vld1(A32DataType.s32, a32.vecList(a32.d0, 2), a32.ptr(a32.r0));
        a.vld1(A32DataType.s32, a32.vecList(a32.d2, 2), a32.ptr(a32.r1));
        a.vshl(A32DataType.s32, a32.q1, a32.q1, 1);
        a.vadd(A32DataType.i32, a32.q0, a32.q0, a32.q1);
        a.vst1(A32DataType.s32, a32.vecList(a32.d0, 2), a32.ptr(a32.r2));
        a.bx(a32.lr);
      }).cast<NativeFunction<_Ptr3Native>>().asFunction<_Ptr3Dart>();
      final p = pkgffi.calloc<Int32>(12);
      try {
        for (var i = 0; i < 4; i++) {
          p[i] = i + 1;
          p[4 + i] = 10 * (i + 1);
        }
        f(p, p + 4, p + 8);
        expect([for (var i = 0; i < 4; i++) p[8 + i]], [21, 42, 63, 84]);
      } finally {
        pkgffi.calloc.free(p);
      }
    });

    test('ASIMD: vdup, vmul and a lane move to a core register', () {
      // (x * x) of each lane of vdup(x), lane 3 + lane 0.
      final f = jit((a) {
        a.vdup(A32DataType.s32, a32.q0, a32.r0);
        a.vmul(A32DataType.i32, a32.q0, a32.q0, a32.q0);
        a.vmov(A32DataType.s32, a32.r0, a32.d1[1]);
        a.vmov(A32DataType.s32, a32.r1, a32.d0[0]);
        a.add(a32.r0, a32.r0, a32.r1);
        a.bx(a32.lr);
      }).cast<NativeFunction<_I1Native>>().asFunction<_I1Dart>();
      expect(f(9), 162);
    });
  }
}
