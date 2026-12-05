// Port of blend2d/pipeline/jit/pipedebug_p.h.
//
// A debugging aid that emits calls to printing callbacks into a pipeline.
// Upstream embeds the addresses of its static callbacks and of the `key`
// C strings as immediates. The jit library does not use dart:ffi, so the
// host that wants to debug a pipeline provides the addresses: the native
// callbacks (with upstream's signatures, e.g. made by `Pointer.fromFunction`
// around the `format*` functions below) in the static `*Cb` fields, and the
// `key` as the address of a NUL-terminated string.

part of 'jit.dart';

/// Pipeline debugging (`PipeDebug`).
abstract final class PipeDebug {
  /// Address of `void cb(const char* key, int32_t value)` (`_printGp32Cb`).
  static int printGp32Cb = 0;

  /// Address of `void cb(const char* key, int64_t value)` (`_printGp64Cb`).
  static int printGp64Cb = 0;

  /// Address of `void cb(const char* key, const void* data)`
  /// (`_print_xmm_pi_cb`).
  static int printXmmPiCb = 0;

  /// Address of `void cb(const char* key, const void* data)`
  /// (`_printScalarF32`).
  static int printScalarF32Cb = 0;

  /// Address of `void cb(const char* key, const void* data)`
  /// (`_print_xmm_ps_cb`).
  static int printXmmPsCb = 0;

  /// Address of `void cb(const char* key, const void* data)`
  /// (`_print_xmm_pd_cb`).
  static int printXmmPdCb = 0;

  /// `print_gp()`: [key] is the address of a NUL-terminated string.
  static void printGp(PipeCompiler pc, int key, BaseReg reg) {
    final InvokeNode invokeNode;
    final funcPtr = pc.newGpz('func_ptr');

    if (reg.size <= 4) {
      pc.mov(funcPtr, Imm(printGp32Cb));
      invokeNode = _invoke(
          pc,
          funcPtr,
          FuncSignature.build(
              [TypeId.uintPtr, TypeId.int32], TypeId.void_, CallConvId.cdecl));
    } else {
      pc.mov(funcPtr, Imm(printGp64Cb));
      invokeNode = _invoke(
          pc,
          funcPtr,
          FuncSignature.build(
              [TypeId.uintPtr, TypeId.int64], TypeId.void_, CallConvId.cdecl));
    }

    invokeNode.setArg(0, Imm(key));
    invokeNode.setArg(1, reg);
  }

  /// `cc->invoke(&invoke_node, target, signature)`.
  static InvokeNode _invoke(
          PipeCompiler pc, BaseReg target, FuncSignature signature) =>
      pc.isX86Family
          ? pc.x86cc.invoke(target, signature)
          : pc.a64cc.invoke(target, signature);

  /// `load_address()`: `lea` on X86, `load_address_of()` on AArch64 (the
  /// port's A64Compiler has no `load_address_of()`; the UniCompiler `lea`
  /// helper computes the same address).
  static void loadAddress(PipeCompiler pc, BaseReg dst, BaseMem mem) {
    if (pc.isX86Family) {
      pc.x86cc.lea(dst as X86Gp, mem as X86Mem);
    } else {
      pc.lea(dst, mem);
    }
  }

  static void _printVec(PipeCompiler pc, int key, BaseReg reg, int cb,
      void Function(BaseMem m) store) {
    final m = pc.newStack(16, 16, 'dump_mem');
    final a = pc.newGpPtr('dump_tmp');

    store(m);
    loadAddress(pc, a, m);

    final funcPtr = pc.newGpz('func_ptr');
    pc.mov(funcPtr, Imm(cb));

    final invokeNode = _invoke(
        pc,
        funcPtr,
        FuncSignature.build(
            [TypeId.uintPtr, TypeId.int32], TypeId.void_, CallConvId.cdecl));

    invokeNode.setArg(0, Imm(key));
    invokeNode.setArg(1, a);
  }

  /// `printVecU32()`.
  static void printVecU32(PipeCompiler pc, int key, BaseReg reg) =>
      _printVec(pc, key, reg, printXmmPiCb, (m) => pc.vStoreu128(m, reg));

  /// `printScalarF32()`.
  static void printScalarF32(PipeCompiler pc, int key, BaseReg reg) =>
      _printVec(pc, key, reg, printScalarF32Cb, (m) => pc.vStoreu32(m, reg));

  /// `printVecF32()`.
  static void printVecF32(PipeCompiler pc, int key, BaseReg reg) =>
      _printVec(pc, key, reg, printXmmPsCb, (m) => pc.vStoreu128(m, reg));

  /// `printVecF64()`.
  static void printVecF64(PipeCompiler pc, int key, BaseReg reg) =>
      _printVec(pc, key, reg, printXmmPdCb, (m) => pc.vStoreu128(m, reg));

  // Formatting of the callbacks (`bl_runtime_message_fmt()` arguments).

  static String _hex(int v, int digits) => BigInt.from(v)
      .toUnsigned(digits * 4)
      .toRadixString(16)
      .toUpperCase()
      .padLeft(digits, '0');

  /// `_printGp32Cb()`: `"%s=%08X (%u) (%d)\n"`.
  static String formatGp32(String key, int value) {
    final u = value & 0xFFFFFFFF;
    final i = value.toSigned(32);
    return '$key=${_hex(u, 8)} ($u) ($i)\n';
  }

  /// `_printGp64Cb()`: `"%s=%016X (%llu) (%lld)\n"`.
  static String formatGp64(String key, int value) {
    final u = BigInt.from(value).toUnsigned(64);
    return '$key=${_hex(value, 16)} ($u) ($value)\n';
  }

  /// `_print_xmm_pi_cb()`.
  static String formatXmmPi(String key, List<int> u) {
    final h = [for (var i = 0; i < 4; i++) '0x${_hex(u[i], 8)}'];
    return '$key=[${h.join(' | ')}] '
        '(${u[0].toSigned(32)} ${u[1].toSigned(32)} ${u[2].toSigned(32)} '
        '${u[3].toSigned(32)})\n';
  }

  /// `_printScalarF32()`.
  static String formatScalarF32(String key, int bits, double f) =>
      '$key=[0x${_hex(bits, 8)} (${_g9(f)})]\n';

  /// `_print_xmm_ps_cb()`.
  static String formatXmmPs(String key, List<int> bits, List<double> f) =>
      '$key=[${[
        for (var i = 0; i < 4; i++) '0x${_hex(bits[i], 8)} (${_g9(f[i])})'
      ].join('  |  ')}]\n';

  /// `_print_xmm_pd_cb()`.
  static String formatXmmPd(String key, List<int> bits, List<double> d) =>
      '$key=[${[
        for (var i = 0; i < 2; i++) '0x${_hex(bits[i], 16)} (${_g9(d[i])})'
      ].join('  |  ')}]\n';

  /// An approximation of `%3.9g`.
  static String _g9(double v) => v.toStringAsPrecision(9).padLeft(3);
}
