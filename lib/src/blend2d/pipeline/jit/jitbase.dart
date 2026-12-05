// Port of blend2d/pipeline/jit/jitbase_p.h.

part of 'jit.dart';

// Strong Enums
// ------------

/// `enum class PixelCount : uint32_t` - a number of pixels.
typedef PixelCount = int;

// Vec Width Utils
// ---------------

/// `VecWidthUtils::vec_width_for_byte_count()`: the ideal SIMD width for the
/// requested [byteCount] considering the given [maxVecWidth].
///
/// The returned VecWidth is at most [maxVecWidth], but could be lesser in
/// case the whole VecWidth is not required to process the requested
/// [byteCount].
VecWidth vecWidthForByteCount(VecWidth maxVecWidth, int byteCount) =>
    VecWidth.values[math.min(maxVecWidth.id, (byteCount + 15) >> 5)];

/// `VecWidthUtils::vec_count_for_byte_count()`: the number of registers
/// that would be necessary to hold the requested [byteCount], considering
/// the given [maxVecWidth].
int vecCountForByteCount(VecWidth maxVecWidth, int byteCount) {
  final shift = maxVecWidth.id + 4;
  return (byteCount + ((1 << shift) - 1)) >> shift;
}

/// `VecWidthUtils::vec_width_of(reg)`.
VecWidth vecWidthOfReg(BaseReg reg) => VecWidthUtils.vecWidthOf(reg);

/// `VecWidthUtils::vec_width_of(vw, data_width, n)`.
VecWidth vecWidthOfN(VecWidth vw, DataWidth dataWidth, int n) =>
    VecWidth.values[math.min((n << dataWidth.id) >> 5, vw.id)];

/// `VecWidthUtils::vec_count_of(vw, data_width, n)`.
int vecCountOf(VecWidth vw, DataWidth dataWidth, int n) {
  final shift = vw.id + 4;
  final totalWidth = n << dataWidth.id;
  return (totalWidth + ((1 << shift) - 1)) >> shift;
}

// Register views
// --------------

/// The register views of upstream's `Gp` and `Vec` used by the pipeline
/// code (`r32()`, `r64()`, `xmm()`, `clone_as()`, the AArch64 element views
/// `b16()`, `h8()`...), for registers of either architecture.
extension JitRegOps on BaseReg {
  /// `Gp::r32()` (`w` on AArch64).
  BaseReg get r32 {
    final r = this;
    return r is A64Gp ? r.w : (r as X86Gp).as32;
  }

  /// `Gp::r64()` (`x` on AArch64).
  BaseReg get r64 {
    final r = this;
    return r is A64Gp ? r.x : (r as X86Gp).as64;
  }

  /// `Vec::v128()` / `Vec::xmm()`.
  BaseReg get v128 => cloneAsWidth(VecWidth.k128);

  /// `Vec::xmm()`.
  BaseReg get xmm => cloneAsWidth(VecWidth.k128);

  /// `Vec::ymm()`.
  BaseReg get ymm => cloneAsWidth(VecWidth.k256);

  /// `Vec::zmm()`.
  BaseReg get zmm => cloneAsWidth(VecWidth.k512);

  /// `clone_as(ref)`: this register viewed with the type (size) of [ref].
  BaseReg cloneAs(BaseReg ref) {
    if (isGp) return ref.size == 8 ? r64 : r32;
    return cloneAsWidth(VecWidthUtils.vecWidthOf(ref));
  }

  /// `is_vec128()`.
  bool get isVec128 => type == RegType.vec128;

  /// `is_vec256()`.
  bool get isVec256 => type == RegType.vec256;

  /// `is_vec512()`.
  bool get isVec512 => type == RegType.vec512;

  /// The AArch64 views of a vector register (`b()`, `b16()`...).
  A64Vec get _a => A64Vec(id, 128);
  A64Vec get b => _a.b;
  A64Vec get b8 => _a.b8;
  A64Vec get b16 => _a.b16;
  A64Vec get h => _a.h;
  A64Vec get h4 => _a.h4;
  A64Vec get h8 => _a.h8;
  A64Vec get s => _a.s;
  A64Vec get s2 => _a.s2;
  A64Vec get s4 => _a.s4;
  A64Vec get d => _a.d;
  A64Vec get d2 => _a.d2;
  A64Vec get q => _a.q;
}

/// `ScopedInjector(cc, &hook)`: runs [body] with the cursor of [cc] at the
/// node returned by [getHook]; afterwards the hook is the last injected node
/// ([setHook]) and the cursor returns to where it was, unless the hook was
/// the cursor.
void scopedInject(BaseCompiler cc, BaseNode? Function() getHook,
    void Function(BaseNode? node) setHook, void Function() body) {
  final hook = getHook();
  final prev = cc.cursor;
  cc.setCursor(hook);
  final hookWasCursor = identical(hook, prev);
  body();
  setHook(cc.cursor);
  if (!hookWasCursor) cc.setCursor(prev);
}

// Conditions
// ----------

/// An operand of a condition: an `int` is an immediate (`Imm`).
Operand _condOp(Object o) => o is int ? Imm(o) : o as Operand;

/// `and_z(a, b)`.
UniCondition andZ(Object a, Object b) =>
    UniCondition.and_z(_condOp(a), _condOp(b));

/// `and_nz(a, b)`.
UniCondition andNz(Object a, Object b) =>
    UniCondition.and_nz(_condOp(a), _condOp(b));

/// `or_z(a, b)`.
UniCondition orZ(Object a, Object b) =>
    UniCondition.or_z(_condOp(a), _condOp(b));

/// `or_nz(a, b)`.
UniCondition orNz(Object a, Object b) =>
    UniCondition.or_nz(_condOp(a), _condOp(b));

/// `xor_z(a, b)`.
UniCondition xorZ(Object a, Object b) =>
    UniCondition.xor_z(_condOp(a), _condOp(b));

/// `xor_nz(a, b)`.
UniCondition xorNz(Object a, Object b) =>
    UniCondition.xor_nz(_condOp(a), _condOp(b));

/// `add_z(a, b)`.
UniCondition addZ(Object a, Object b) =>
    UniCondition.add_z(_condOp(a), _condOp(b));

/// `add_nz(a, b)`.
UniCondition addNz(Object a, Object b) =>
    UniCondition.add_nz(_condOp(a), _condOp(b));

/// `add_c(a, b)`.
UniCondition addC(Object a, Object b) =>
    UniCondition.add_c(_condOp(a), _condOp(b));

/// `add_nc(a, b)`.
UniCondition addNc(Object a, Object b) =>
    UniCondition.add_nc(_condOp(a), _condOp(b));

/// `add_s(a, b)`.
UniCondition addS(Object a, Object b) =>
    UniCondition.add_s(_condOp(a), _condOp(b));

/// `add_ns(a, b)`.
UniCondition addNs(Object a, Object b) =>
    UniCondition.add_ns(_condOp(a), _condOp(b));

/// `sub_z(a, b)`.
UniCondition subZ(Object a, Object b) =>
    UniCondition.sub_z(_condOp(a), _condOp(b));

/// `sub_nz(a, b)`.
UniCondition subNz(Object a, Object b) =>
    UniCondition.sub_nz(_condOp(a), _condOp(b));

/// `sub_c(a, b)`.
UniCondition subC(Object a, Object b) =>
    UniCondition.sub_c(_condOp(a), _condOp(b));

/// `sub_nc(a, b)`.
UniCondition subNc(Object a, Object b) =>
    UniCondition.sub_nc(_condOp(a), _condOp(b));

/// `sub_s(a, b)`.
UniCondition subS(Object a, Object b) =>
    UniCondition.sub_s(_condOp(a), _condOp(b));

/// `sub_ns(a, b)`.
UniCondition subNs(Object a, Object b) =>
    UniCondition.sub_ns(_condOp(a), _condOp(b));

/// `sub_ugt(a, b)`.
UniCondition subUgt(Object a, Object b) =>
    UniCondition.sub_ugt(_condOp(a), _condOp(b));

/// `shr_z(a, b)`.
UniCondition shrZ(Object a, Object b) =>
    UniCondition.shr_z(_condOp(a), _condOp(b));

/// `shr_nz(a, b)`.
UniCondition shrNz(Object a, Object b) =>
    UniCondition.shr_nz(_condOp(a), _condOp(b));

/// `cmp_eq(a, b)`.
UniCondition cmpEq(Object a, Object b) =>
    UniCondition.cmp_eq(_condOp(a), _condOp(b));

/// `cmp_ne(a, b)`.
UniCondition cmpNe(Object a, Object b) =>
    UniCondition.cmp_ne(_condOp(a), _condOp(b));

/// `scmp_lt(a, b)`.
UniCondition scmpLt(Object a, Object b) =>
    UniCondition.scmp_lt(_condOp(a), _condOp(b));

/// `scmp_le(a, b)`.
UniCondition scmpLe(Object a, Object b) =>
    UniCondition.scmp_le(_condOp(a), _condOp(b));

/// `scmp_gt(a, b)`.
UniCondition scmpGt(Object a, Object b) =>
    UniCondition.scmp_gt(_condOp(a), _condOp(b));

/// `scmp_ge(a, b)`.
UniCondition scmpGe(Object a, Object b) =>
    UniCondition.scmp_ge(_condOp(a), _condOp(b));

/// `ucmp_lt(a, b)`.
UniCondition ucmpLt(Object a, Object b) =>
    UniCondition.ucmp_lt(_condOp(a), _condOp(b));

/// `ucmp_le(a, b)`.
UniCondition ucmpLe(Object a, Object b) =>
    UniCondition.ucmp_le(_condOp(a), _condOp(b));

/// `ucmp_gt(a, b)`.
UniCondition ucmpGt(Object a, Object b) =>
    UniCondition.ucmp_gt(_condOp(a), _condOp(b));

/// `ucmp_ge(a, b)`.
UniCondition ucmpGe(Object a, Object b) =>
    UniCondition.ucmp_ge(_condOp(a), _condOp(b));

/// `bt_z(a, b)`.
UniCondition btZ(Object a, Object b) =>
    UniCondition.bt_z(_condOp(a), _condOp(b));

/// `bt_nz(a, b)`.
UniCondition btNz(Object a, Object b) =>
    UniCondition.bt_nz(_condOp(a), _condOp(b));

/// `test_z(a[, b])`.
UniCondition testZ(Object a, [Object? b]) =>
    UniCondition.test_z(_condOp(a), b == null ? null : _condOp(b));

/// `test_nz(a[, b])`.
UniCondition testNz(Object a, [Object? b]) =>
    UniCondition.test_nz(_condOp(a), b == null ? null : _condOp(b));
