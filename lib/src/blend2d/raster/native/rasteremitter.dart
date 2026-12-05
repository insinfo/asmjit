// Native (JIT) code generator of the analytic rasterizer
// (blend2d/raster/analyticrasterizer_p.h): `AnalyticRasterizer::prepare()`,
// `advanceToY()` and `rasterize<OPTIONS>()` emitted with the port's UJIT
// (`UniCompiler`) for x86-64 and AArch64 - phase 3 of
// doc/design_multithread.md (the band phase of mode B runs native code).
//
// The emitters are a line by line translation of upstream's templates (and
// of the Dart port in ../analyticrasterizer.dart, which is bit-exact with
// upstream): `OPTIONS` are generation-time constants, `goto` labels are
// labels, the rasterizer members are virtual registers. Integer semantics
// are upstream's: the state is 32-bit (`int`/`uint32_t`, wrapping), the
// divisions of `prepare()` and `acc_err_multi_step()` are 64-bit, pointers
// and strides are 64-bit.
//
// The bit-buffer uses `PrivateBitWordOps` (`BitOrder::kPrivate`): LSB first
// on x86, MSB first on AArch64, which is what the JIT pipelines read.

import 'package:asmjit/asmjit.dart';

import '../../pipeline/jit/jit.dart' show JitRegOps;

/// `A8Info::kScale`, `kShift` and `kMask`.
const int _kScale = 256;
const int _kShift = 8;
const int _kMask = 255;

/// `AnalyticState::Flags`.
const int _kFlagInitialScanline = 0x1;
const int _kFlagVertOrSingle = 0x2;
const int _kFlagRightToLeft = 0x4;

/// Layout of the native rasterizer data (64-bit targets).
abstract final class NativeRasterLayout {
  /// `AnalyticState` (20 32-bit members in upstream's order: `_ex0, _ey0,
  /// _ex1, _ey1, _fx0, _fy0, _fx1, _fy1, _xErr, _yErr, _xDlt, _yDlt, _xRem,
  /// _yRem, _xLift, _yLift, _dx, _dy, _savedFy1, _flags`).
  static const int kStateSize = 80;

  /// Member indexes of `AnalyticState` (offset = index * 4).
  static const List<String> kStateMembers = <String>[
    'ex0', 'ey0', 'ex1', 'ey1', 'fx0', 'fy0', 'fx1', 'fy1', //
    'xErr', 'yErr', 'xDlt', 'yDlt', 'xRem', 'yRem', 'xLift', 'yLift',
    'dx', 'dy', 'savedFy1', 'flags',
  ];

  // `AnalyticRasterizer` (the state followed by the rasterizer members, in
  // upstream's order).

  /// `_cell_storage.bit_ptr_top`.
  static const int kBitPtrTop = 80;

  /// `_cell_storage.bit_stride`.
  static const int kBitStride = 88;

  /// `_cell_storage.cell_ptr_top`.
  static const int kCellPtrTop = 96;

  /// `_cell_storage.cell_stride`.
  static const int kCellStride = 104;

  /// `_sign_mask`.
  static const int kSignMask = 112;

  /// `_band_height`.
  static const int kBandHeight = 116;

  /// `_band_offset`.
  static const int kBandOffset = 120;

  /// `_band_end`.
  static const int kBandEnd = 124;

  /// `_cellMinX`.
  static const int kCellMinX = 128;

  /// `_cellMaxX`.
  static const int kCellMaxX = 132;

  /// `sizeof(AnalyticRasterizer)`.
  static const int kRasterizerSize = 136;

  // `AnalyticActiveEdge<int>` (`sizeof() == 112` on 64-bit targets, as
  // recorded from upstream in test/data/blend2d_raster_misc.txt).

  /// `state`.
  static const int kActiveState = 0;

  /// `sign_bit`.
  static const int kActiveSignBit = 80;

  /// `cur` (`const EdgePoint<int>*`).
  static const int kActiveCur = 88;

  /// `end`.
  static const int kActiveEnd = 96;

  /// `next`.
  static const int kActiveNext = 104;

  /// `sizeof(AnalyticActiveEdge<int>)`.
  static const int kActiveEdgeSize = 112;
}

/// Helpers over [UniCompiler] for scalar (GP) code: 32-bit and 64-bit
/// virtual registers, memory operands and conditional jumps.
class NativeGpGen {
  NativeGpGen(this.uc);

  final UniCompiler uc;

  bool get isX86 => uc.isX86Family;

  /// `BitOrder::kPrivate` is MSB first (AArch64 and other non-x86 targets).
  bool get msb => !uc.isX86Family;

  BaseReg g32(String name) => uc.newGp32(name);
  BaseReg g64(String name) => uc.newGp64(name);

  Label newLabel() => uc.newLabel();
  void bind(Label l) => uc.bind(l);

  /// Unconditional jump.
  void jmp(Label l) => uc.j(LabelOp(l));

  /// Conditional jump.
  void jIf(Label l, UniCondition c) => uc.j(LabelOp(l), c);

  void mov(BaseReg d, Operand s) => uc.mov(d, s);
  void add(BaseReg d, BaseReg a, Operand b) => uc.add(d, a, b);
  void sub(BaseReg d, BaseReg a, Operand b) => uc.sub(d, a, b);
  void and_(BaseReg d, BaseReg a, Operand b) => uc.and_(d, a, b);
  void or_(BaseReg d, BaseReg a, Operand b) => uc.or_(d, a, b);
  void xor_(BaseReg d, BaseReg a, Operand b) => uc.xor_(d, a, b);
  void shl(BaseReg d, BaseReg a, Operand b) => uc.shl(d, a, b);
  void shr(BaseReg d, BaseReg a, Operand b) => uc.shr(d, a, b);
  void sar(BaseReg d, BaseReg a, Operand b) => uc.sar(d, a, b);
  void mul(BaseReg d, BaseReg a, Operand b) => uc.mul(d, a, b);
  void udiv(BaseReg d, BaseReg a, Operand b) => uc.udiv(d, a, b);
  void umod(BaseReg d, BaseReg a, Operand b) => uc.umod(d, a, b);
  void neg(BaseReg d, BaseReg s) => uc.neg(d, s);
  void umin(BaseReg d, BaseReg a, Operand b) => uc.umin(d, a, b);
  void umax(BaseReg d, BaseReg a, Operand b) => uc.umax(d, a, b);
  void smin(BaseReg d, BaseReg a, Operand b) => uc.smin(d, a, b);
  void smax(BaseReg d, BaseReg a, Operand b) => uc.smax(d, a, b);

  /// `[base + disp]`.
  BaseMem m(BaseReg base, [int disp = 0]) => memPtr(base, disp);

  void load32(BaseReg d32, BaseReg base, [int disp = 0]) =>
      uc.loadU32(d32, m(base, disp));
  void load64(BaseReg d64, BaseReg base, [int disp = 0]) =>
      uc.load(d64, m(base, disp));
  void loadU8(BaseReg d32, BaseReg base, [int disp = 0]) =>
      uc.loadU8(d32, m(base, disp));
  void store32(BaseReg base, int disp, BaseReg s32) =>
      uc.storeU32(m(base, disp), s32.r32);
  void store64(BaseReg base, int disp, BaseReg s64) =>
      uc.store(m(base, disp), s64);
  void storeU8(BaseReg base, int disp, BaseReg s32) =>
      uc.storeU8(m(base, disp), s32);

  /// A new 64-bit register with [r32] zero extended.
  BaseReg zext(BaseReg r32, [String name = 'zx']) {
    final BaseReg t = g64(name);
    uc.mov(t.r32, r32.r32);
    return t;
  }

  /// A new 64-bit register with [r32] sign extended.
  BaseReg sext(BaseReg r32, [String name = 'sx']) {
    final BaseReg t = g64(name);
    if (isX86) {
      (uc.cc as X86Compiler).movsxd(t as X86Gp, r32.r32 as X86Gp);
    } else {
      (uc.cc as A64Compiler).sxtw(t as A64Gp, r32.r32 as A64Gp);
    }
    return t;
  }

  /// `dst = base + idx * scale + disp` (64-bit, [idx64] a 64-bit register).
  BaseReg addr(BaseReg base, BaseReg idx64, int scale, [String n = 'addr']) {
    final BaseReg t = g64(n);
    uc.addExt(t, base, idx64, scale);
    return t;
  }

  /// `[mem] |= v` (64-bit).
  void orMem64(BaseMem mem, BaseReg v64) {
    final BaseReg t = g64('or_tmp');
    uc.load(t, mem);
    uc.or_(t, t, v64);
    uc.store(mem, t);
  }

  /// `[mem] += v` (32-bit).
  void addMem32(BaseMem mem, BaseReg v32) => uc.memAddU32(mem, v32.r32);

  /// Calls the native function at [fn] (a 64-bit register) with pointer
  /// arguments (C calling convention of the host), returning nothing.
  void callPtrArgs(BaseReg fn, List<BaseReg> args, {BaseReg? ret32}) {
    final FuncSignature sig = FuncSignature.build(
        <TypeId>[for (int i = 0; i < args.length; i++) TypeId.uintPtr],
        ret32 != null ? TypeId.uint32 : TypeId.void_,
        CallConvId.cdecl);
    final InvokeNode node = isX86
        ? (uc.cc as X86Compiler).invoke(fn, sig)
        : (uc.cc as A64Compiler).invoke(fn, sig);
    for (int i = 0; i < args.length; i++) {
      node.setArg(i, args[i]);
    }
    if (ret32 != null) node.setRet(0, ret32);
  }

  /// Converts a word index (32-bit, 0 = `nullptr`) of the edge memory
  /// into an address in [dst] (`base + 4 * index`, 0 for 0).
  void edgeAddress(BaseReg dst, BaseReg index32, BaseReg base) {
    final Label lNull = newLabel();
    mov(dst, const Imm(0));
    jIf(lNull, UniCondition.cmp_eq(index32, const Imm(0)));
    uc.addExt(dst, base, zext(index32), 4);
    bind(lNull);
  }
}

/// Emits the members of `AnalyticRasterizer` as inline code operating on
/// virtual registers.
final class RasterizerEmitter extends NativeGpGen {
  RasterizerEmitter(super.uc) {
    ex0 = g32('ex0');
    ey0 = g32('ey0');
    ex1 = g32('ex1');
    ey1 = g32('ey1');
    fx0 = g32('fx0');
    fy0 = g32('fy0');
    fx1 = g32('fx1');
    fy1 = g32('fy1');
    xErr = g32('xErr');
    yErr = g32('yErr');
    xDlt = g32('xDlt');
    yDlt = g32('yDlt');
    xRem = g32('xRem');
    yRem = g32('yRem');
    xLift = g32('xLift');
    yLift = g32('yLift');
    dx = g32('dx');
    dy = g32('dy');
    savedFy1 = g32('savedFy1');
    flags = g32('flags');

    signMask = g32('signMask');
    bandOffset = g32('bandOffset');
    bandEnd = g32('bandEnd');
    cellMinX = g32('cellMinX');
    cellMaxX = g32('cellMaxX');

    bitPtrTop = g64('bitPtrTop');
    bitStride = g64('bitStride');
    cellPtrTop = g64('cellPtrTop');
    cellStride = g64('cellStride');
  }

  // AnalyticState.
  late final BaseReg ex0, ey0, ex1, ey1;
  late final BaseReg fx0, fy0, fx1, fy1;
  late final BaseReg xErr, yErr, xDlt, yDlt, xRem, yRem, xLift, yLift;
  late final BaseReg dx, dy, savedFy1, flags;

  // AnalyticRasterizer.
  late final BaseReg signMask, bandOffset, bandEnd, cellMinX, cellMaxX;
  late final BaseReg bitPtrTop, bitStride, cellPtrTop, cellStride;

  /// The registers of `AnalyticState` in the native layout order.
  List<BaseReg> get stateRegs => <BaseReg>[
        ex0, ey0, ex1, ey1, fx0, fy0, fx1, fy1, //
        xErr, yErr, xDlt, yDlt, xRem, yRem, xLift, yLift,
        dx, dy, savedFy1, flags,
      ];

  /// `restore(state)` - loads `AnalyticState` from `[base + disp]`.
  void restoreState(BaseReg base, [int disp = 0]) {
    final List<BaseReg> regs = stateRegs;
    for (int i = 0; i < regs.length; i++) {
      load32(regs[i], base, disp + i * 4);
    }
  }

  /// `save(state)` - stores `AnalyticState` to `[base + disp]`.
  void saveState(BaseReg base, [int disp = 0]) {
    final List<BaseReg> regs = stateRegs;
    for (int i = 0; i < regs.length; i++) {
      store32(base, disp + i * 4, regs[i]);
    }
  }

  /// Loads the rasterizer members (not the state) from a native
  /// `AnalyticRasterizer` ([NativeRasterLayout]).
  void loadRasterizer(BaseReg base) {
    load64(bitPtrTop, base, NativeRasterLayout.kBitPtrTop);
    load64(bitStride, base, NativeRasterLayout.kBitStride);
    load64(cellPtrTop, base, NativeRasterLayout.kCellPtrTop);
    load64(cellStride, base, NativeRasterLayout.kCellStride);
    load32(signMask, base, NativeRasterLayout.kSignMask);
    load32(bandOffset, base, NativeRasterLayout.kBandOffset);
    load32(bandEnd, base, NativeRasterLayout.kBandEnd);
    load32(cellMinX, base, NativeRasterLayout.kCellMinX);
    load32(cellMaxX, base, NativeRasterLayout.kCellMaxX);
  }

  /// Stores the members [rasterize] modifies besides the state.
  void storeBounds(BaseReg base) {
    store32(base, NativeRasterLayout.kCellMinX, cellMinX);
    store32(base, NativeRasterLayout.kCellMaxX, cellMaxX);
  }

  /// `set_sign_mask_from_bit(sign_bit)`.
  void setSignMaskFromBit(BaseReg signBit32) => neg(signMask, signBit32);

  /// `reset_bounds()`.
  void resetBounds() {
    mov(cellMinX, Imm(0xFFFFFFFF));
    mov(cellMaxX, Imm(0));
  }

  // AnalyticUtils
  // -------------

  /// `apply_sign_mask(x)` into [dst] (32-bit).
  void applySignMask(BaseReg dst, BaseReg x) {
    xor_(dst, x, signMask);
    sub(dst, dst, signMask);
  }

  /// `acc_err_step(acc, iter, step, correction)` ([step] null = 0).
  void accErrStep(
      BaseReg acc, BaseReg iter, BaseReg? step, BaseReg correction) {
    if (step != null) sub(iter, iter, step);
    final BaseReg mask = g32('mask');
    sar(mask, iter, Imm(31));
    sub(acc, acc, mask);
    and_(mask, mask, correction);
    add(iter, iter, mask);
  }

  /// `acc_err_multi_step(acc, iter, step, correction, count)`.
  void accErrMultiStep(BaseReg acc, BaseReg iter, BaseReg step,
      BaseReg correction, BaseReg count) {
    // int64_t i = int64_t(U(iter));
    final BaseReg i = zext(iter, 'ms_i');
    // i -= int64_t(uint64_t(step) * uint32_t(count));
    final BaseReg s = sext(step, 'ms_step');
    final BaseReg c = zext(count, 'ms_count');
    mul(s, s, c);
    sub(i, i, s);

    final Label done = newLabel();
    jIf(done, UniCondition.scmp_ge(i, const Imm(0)));
    // int n = int(((uint64_t(-i) + U(correction) - 1u) / uint64_t(correction)));
    final BaseReg corr = zext(correction, 'ms_corr');
    final BaseReg n = g64('ms_n');
    neg(n, i);
    add(n, n, corr);
    sub(n, n, const Imm(1));
    udiv(n, n, corr);
    // acc += AccT(n);
    add(acc, acc, n.r32);
    // i += int64_t(correction) * n;  (n is an `int`)
    final BaseReg corrS = sext(correction, 'ms_corrs');
    final BaseReg nS = sext(n.r32, 'ms_ns');
    mul(corrS, corrS, nS);
    add(i, i, corrS);
    bind(done);
    // iter = IterT(i);
    mov(iter, i.r32);
  }

  // Prepare
  // -------

  /// `prepare(p0, p1)`: jumps to [lFalse] when it returns false, falls
  /// through when it returns true (32-bit coordinates).
  void emitPrepare(
      BaseReg p0x, BaseReg p0y, BaseReg p1x, BaseReg p1y, Label lFalse) {
    final Label lDone = newLabel();

    jIf(lFalse, UniCondition.cmp_eq(p0y, p1y));

    sub(dx, p1x, p0x);
    sub(dy, p1y, p0y);
    mov(flags, const Imm(_kFlagInitialScanline));

    final Label lPos = newLabel();
    jIf(lPos, UniCondition.scmp_ge(dx, const Imm(0)));
    or_(flags, flags, const Imm(_kFlagRightToLeft));
    neg(dx, dx);
    bind(lPos);

    final BaseReg p1yM1 = g32('p1y_m1');
    sub(p1yM1, p1y, const Imm(1));

    sar(ex0, p0x, const Imm(_kShift));
    sar(ey0, p0y, const Imm(_kShift));
    sar(ex1, p1x, const Imm(_kShift));
    sar(ey1, p1yM1, const Imm(_kShift));

    and_(fx0, p0x, const Imm(_kMask));
    and_(fy0, p0y, const Imm(_kMask));
    and_(fx1, p1x, const Imm(_kMask));
    and_(fy1, p1yM1, const Imm(_kMask));
    add(fy1, fy1, const Imm(1));

    mov(savedFy1, fy1);
    final Label lSameY = newLabel();
    jIf(lSameY, UniCondition.cmp_eq(ey0, ey1));
    mov(fy1, const Imm(_kScale));
    bind(lSameY);

    // if (_ex0 == _ex1 && (_ey0 == _ey1 || _dx == 0)) -> vert or single.
    final Label lNotVS = newLabel();
    final Label lVS = newLabel();
    jIf(lNotVS, UniCondition.cmp_ne(ex0, ex1));
    jIf(lVS, UniCondition.cmp_eq(ey0, ey1));
    jIf(lNotVS, UniCondition.cmp_ne(dx, const Imm(0)));
    bind(lVS);
    or_(flags, flags, const Imm(_kFlagVertOrSingle));
    jmp(lDone);

    bind(lNotVS);
    final BaseReg dx64 = zext(dx, 'dx64');
    final BaseReg dy64 = zext(dy, 'dy64');
    final BaseReg base = g64('base');
    final BaseReg q = g64('q');

    // x_base = uint64_t(uint32_t(_dx)) * kScale; _xLift / _xRem.
    shl(base, dx64, const Imm(_kShift));
    udiv(q, base, dy64);
    mov(xLift, q.r32);
    umod(q, base, dy64);
    mov(xRem, q.r32);

    // y_base = uint64_t(uint32_t(_dy)) * kScale; _yLift / _yRem.
    shl(base, dy64, const Imm(_kShift));
    udiv(q, base, dx64);
    mov(yLift, q.r32);
    umod(q, base, dx64);
    mov(yRem, q.r32);

    mov(xDlt, dx);
    mov(yDlt, dy);

    sar(xErr, dy, const Imm(1));
    sub(xErr, xErr, const Imm(1));
    sar(yErr, dx, const Imm(1));
    sub(yErr, yErr, const Imm(1));

    final BaseReg t32 = g32('t');
    final BaseReg p = g64('p');

    final Label lSkipX = newLabel();
    jIf(lSkipX, UniCondition.cmp_eq(ey0, ey1));
    // p = uint64_t(kScale - uint32_t(_fy0)) * uint32_t(_dx);
    mov(t32, const Imm(_kScale));
    sub(t32, t32, fy0);
    mov(p.r32, t32);
    mul(p, p, dx64);
    udiv(q, p, dy64);
    mov(xDlt, q.r32);
    umod(q, p, dy64);
    sub(xErr, xErr, q.r32);
    accErrStep(xDlt, xErr, null, dy);
    bind(lSkipX);

    final Label lSkipY = newLabel();
    jIf(lSkipY, UniCondition.cmp_eq(ex0, ex1));
    // p = uint64_t(RTL ? uint32_t(_fx0) : kScale - uint32_t(_fx0)) * dy;
    final Label lRtl = newLabel();
    mov(t32, fx0);
    jIf(lRtl, UniCondition.test_nz(flags, const Imm(_kFlagRightToLeft)));
    mov(t32, const Imm(_kScale));
    sub(t32, t32, fx0);
    bind(lRtl);
    mov(p.r32, t32);
    mul(p, p, dy64);
    udiv(q, p, dx64);
    mov(yDlt, q.r32);
    umod(q, p, dx64);
    sub(yErr, yErr, q.r32);
    accErrStep(yDlt, yErr, null, dx);
    bind(lSkipY);

    add(yDlt, yDlt, fy0);
    bind(lDone);
  }

  // Advance
  // -------

  /// `advanceToY(y_target)`.
  void emitAdvanceToY(BaseReg yTarget) {
    final Label lEnd = newLabel();
    final Label lTail = newLabel();
    final Label lVS = newLabel();

    jIf(lEnd, UniCondition.scmp_le(yTarget, ey0));
    jIf(lVS, UniCondition.test_nz(flags, const Imm(_kFlagVertOrSingle)));

    final BaseReg ny = g32('ny');
    final BaseReg t = g32('t');
    final BaseReg nx = g32('nx');
    sub(ny, yTarget, ey0);

    // _xDlt += _xLift * (ny - 1);
    sub(t, ny, const Imm(1));
    final BaseReg t2 = g32('t2');
    mul(t2, xLift, t);
    add(xDlt, xDlt, t2);
    accErrMultiStep(xDlt, xErr, xRem, dy, t);

    final Label lLtr = newLabel();
    final Label lJoin = newLabel();
    jIf(lLtr, UniCondition.test_z(flags, const Imm(_kFlagRightToLeft)));
    {
      // Right to left.
      sub(fx0, fx0, xDlt);
      final Label lA = newLabel();
      jIf(lA, UniCondition.scmp_ge(fx0, const Imm(0)));
      sar(nx, fx0, const Imm(_kShift));
      neg(nx, nx);
      sub(ex0, ex0, nx);
      and_(fx0, fx0, const Imm(_kMask));
      accErrMultiStep(yDlt, yErr, yRem, dx, nx);
      mul(t2, yLift, nx);
      add(yDlt, yDlt, t2);
      bind(lA);

      final Label lB = newLabel();
      jIf(lB, UniCondition.scmp_ge(dy, dx));
      jIf(lB, UniCondition.cmp_ne(fx0, const Imm(0)));
      mov(fx0, const Imm(_kScale));
      sub(ex0, ex0, const Imm(1));
      accErrStep(yDlt, yErr, yRem, dx);
      add(yDlt, yDlt, yLift);
      bind(lB);

      final Label lElse = newLabel();
      jIf(lElse, UniCondition.cmp_ne(yTarget, ey1));
      jIf(lElse, UniCondition.scmp_lt(dy, dx));
      mov(fy1, savedFy1);
      sub(xDlt, ex0, ex1);
      shl(xDlt, xDlt, const Imm(_kShift));
      add(xDlt, xDlt, fx0);
      sub(xDlt, xDlt, fx1);
      jmp(lJoin);
      bind(lElse);
      mov(xDlt, xLift);
      accErrStep(xDlt, xErr, xRem, dy);
      jmp(lJoin);
    }
    bind(lLtr);
    {
      add(fx0, fx0, xDlt);
      final Label lC = newLabel();
      jIf(lC, UniCondition.scmp_lt(fx0, const Imm(_kScale)));
      sar(nx, fx0, const Imm(_kShift));
      add(ex0, ex0, nx);
      and_(fx0, fx0, const Imm(_kMask));
      accErrMultiStep(yDlt, yErr, yRem, dx, nx);
      mul(t2, yLift, nx);
      add(yDlt, yDlt, t2);
      bind(lC);

      final Label lElse = newLabel();
      jIf(lElse, UniCondition.cmp_ne(yTarget, ey1));
      jIf(lElse, UniCondition.scmp_lt(dy, dx));
      mov(fy1, savedFy1);
      sub(xDlt, ex1, ex0);
      shl(xDlt, xDlt, const Imm(_kShift));
      add(xDlt, xDlt, fx1);
      sub(xDlt, xDlt, fx0);
      jmp(lJoin);
      bind(lElse);
      mov(xDlt, xLift);
      accErrStep(xDlt, xErr, xRem, dy);
    }
    bind(lJoin);

    final Label lD = newLabel();
    jIf(lD, UniCondition.scmp_lt(dy, dx));
    and_(yDlt, yDlt, const Imm(_kMask));
    jmp(lTail);
    bind(lD);
    // int y = ny; if (_flags & kFlagInitialScanline) y--; _yDlt -= y * kScale;
    and_(t, flags, const Imm(_kFlagInitialScanline));
    sub(t, ny, t);
    shl(t, t, const Imm(_kShift));
    sub(yDlt, yDlt, t);
    jmp(lTail);

    bind(lVS);
    jIf(lTail, UniCondition.cmp_ne(yTarget, ey1));
    mov(fy1, savedFy1);

    bind(lTail);
    mov(fy0, const Imm(0));
    mov(ey0, yTarget);
    and_(flags, flags, const Imm(~_kFlagInitialScanline & 0xFFFFFFFF));
    bind(lEnd);
  }

  // Rasterize
  // ---------

  /// `rasterize<OPTIONS>()`: jumps to [lTrue] or [lFalse] (the result).
  void emitRasterize(int options, Label lTrue, Label lFalse) {
    _RasterizeEmitter(this, options, lTrue, lFalse).emit();
  }
}

/// One expansion of `rasterize<OPTIONS>()`.
final class _RasterizeEmitter {
  _RasterizeEmitter(this.e, this.options, this.lTrue, this.lFalse)
      : banding = (options & kOptionBandingMode) != 0,
        bandOffsetOpt = (options & kOptionBandOffset) != 0,
        easy = (options & kOptionEasyBitStride) != 0,
        record = (options & kOptionRecordMinXMaxX) != 0;

  static const int kOptionBandingMode = 0x0004;
  static const int kOptionBandOffset = 0x0008;
  static const int kOptionEasyBitStride = 0x0010;
  static const int kOptionRecordMinXMaxX = 0x0020;

  final RasterizerEmitter e;
  final int options;
  final Label lTrue;
  final Label lFalse;
  final bool banding;
  final bool bandOffsetOpt;
  final bool easy;
  final bool record;

  late final BaseReg i = e.g32('i');
  late final BaseReg bitPtr = e.g64('bitPtr');
  late final BaseReg cellPtr = e.g64('cellPtr');
  late final BaseReg fullCover = e.g32('fullCover');
  late final Operand bitStrideOp = easy ? const Imm(8) : e.bitStride;

  // Helpers
  // -------

  void updateMinX(BaseReg x) {
    if (record) e.umin(e.cellMinX, e.cellMinX, x);
  }

  void updateMaxX(BaseReg x) {
    if (record) e.umax(e.cellMaxX, e.cellMaxX, x);
  }

  /// `BitOps::index_as_mask(index)` (64-bit) of a 32-bit [index] (only its
  /// low 6 bits are used).
  BaseReg indexAsMask(BaseReg index32) {
    final BaseReg m = e.g64('bit_mask');
    if (e.msb) {
      e.mov(m, const Imm(0x8000000000000000));
      e.shr(m, m, index32.r64);
    } else {
      e.mov(m, const Imm(1));
      e.shl(m, m, index32.r64);
    }
    return m;
  }

  /// `BitOps::shift_to_end(x, n)` in place (64-bit [x], 32-bit [n] < 64).
  void shiftToEnd(BaseReg x, BaseReg n32) {
    if (e.msb) {
      e.shr(x, x, n32.r64);
    } else {
      e.shl(x, x, n32.r64);
    }
  }

  /// `cell_merge(cell_ptr, x + delta, cover, area)`.
  void cellMerge(BaseReg x32, int delta, BaseReg cover, BaseReg area) {
    final BaseReg a = e.addr(cellPtr, e.zext(x32), 4);
    final BaseReg t = e.g32('cm');
    e.shl(t, cover, const Imm(9));
    e.sub(t, t, area);
    e.addMem32(e.m(a, delta * 4), t);
    e.addMem32(e.m(a, delta * 4 + 4), area);
  }

  /// `cell_ptr[x + delta] += v`.
  void cellAdd(BaseReg x32, int delta, BaseReg v) {
    final BaseReg a = e.addr(cellPtr, e.zext(x32), 4);
    e.addMem32(e.m(a, delta * 4), v);
  }

  /// `bit_set<OPTIONS>(bit_ptr, x)` where `x = (ex + delta) / 4`.
  void bitSetEx(BaseReg ex, [int delta = 0]) {
    final BaseReg x = e.g32('bx');
    if (delta == 0) {
      e.shr(x, ex, const Imm(2));
    } else {
      e.add(x, ex, Imm(delta));
      e.shr(x, x, const Imm(2));
    }
    bitSet(x);
  }

  void bitSet(BaseReg x) {
    final BaseReg mask = indexAsMask(x);
    if (easy) {
      e.orMem64(e.m(bitPtr), mask);
    } else {
      // BitOps::bit_array_set_bit(bit_ptr, x).
      final BaseReg w = e.g32('bw');
      e.shr(w, x, const Imm(6));
      final BaseReg a = e.addr(bitPtr, e.zext(w), 8);
      e.orMem64(e.m(a), mask);
    }
  }

  /// `bit_fill<OPTIONS>(bit_ptr, first, last)` (bit indexes).
  void bitFill(BaseReg first, BaseReg last) {
    final BaseReg ones = e.g64('ones');
    final BaseReg mask = e.g64('fill_mask');
    final BaseReg lastMask = e.g64('last_mask');
    // ones ^ index_as_mask(0).
    final int onesExceptFirst =
        e.msb ? 0x7FFFFFFFFFFFFFFF : 0xFFFFFFFFFFFFFFFE.toSigned(64);
    if (easy) {
      e.mov(mask, const Imm(-1));
      shiftToEnd(mask, first);
      e.mov(lastMask, Imm(onesExceptFirst));
      shiftToEnd(lastMask, last);
      e.xor_(mask, mask, lastMask);
      e.orMem64(e.m(bitPtr), mask);
      return;
    }

    final BaseReg idxCur = e.g32('idx_cur');
    final BaseReg idxEnd = e.g32('idx_end');
    final BaseReg sh = e.g32('sh');
    e.shr(idxCur, first, const Imm(6));
    e.shr(idxEnd, last, const Imm(6));

    e.mov(mask, const Imm(-1));
    e.and_(sh, first, const Imm(63));
    shiftToEnd(mask, sh);

    final Label lSame = e.newLabel();
    e.jIf(lSame, UniCondition.cmp_eq(idxCur, idxEnd));
    {
      final BaseReg a = e.addr(bitPtr, e.zext(idxCur), 8);
      e.orMem64(e.m(a), mask);
      e.mov(ones, const Imm(-1));
      e.mov(mask, ones);
      final Label lLoop = e.newLabel();
      final Label lLoopEnd = e.newLabel();
      e.bind(lLoop);
      e.add(idxCur, idxCur, const Imm(1));
      e.jIf(lLoopEnd, UniCondition.cmp_eq(idxCur, idxEnd));
      final BaseReg a2 = e.addr(bitPtr, e.zext(idxCur), 8);
      e.store64(a2, 0, ones);
      e.jmp(lLoop);
      e.bind(lLoopEnd);
    }
    e.bind(lSame);

    e.mov(lastMask, Imm(onesExceptFirst));
    e.and_(sh, last, const Imm(63));
    shiftToEnd(lastMask, sh);
    e.xor_(mask, mask, lastMask);
    final BaseReg a = e.addr(bitPtr, e.zext(idxCur), 8);
    e.orMem64(e.m(a), mask);
  }

  void advanceRow() {
    e.add(bitPtr, bitPtr, bitStrideOp);
    e.add(cellPtr, cellPtr, e.cellStride);
  }

  /// `dst = apply_sign_mask(a - b)` (32-bit).
  void coverOf(BaseReg dst, BaseReg a, BaseReg b) {
    e.sub(dst, a, b);
    e.applySignMask(dst, dst);
  }

  /// `_fy1 = _ey0 == _ey1 ? _savedFy1 : kScale`.
  void fy1Border() {
    final Label l = e.newLabel();
    e.mov(e.fy1, const Imm(_kScale));
    e.jIf(l, UniCondition.cmp_ne(e.ey0, e.ey1));
    e.mov(e.fy1, e.savedFy1);
    e.bind(l);
  }

  // Emit
  // ----

  void emit() {
    // int _ey1_end = _ey1; banding: _ey1_end = bl_min(_ey1_end, int(_band_end));
    final BaseReg ey1End = e.g32('ey1End');
    if (banding) {
      e.smin(ey1End, e.ey1, e.bandEnd);
    } else {
      e.mov(ey1End, e.ey1);
    }

    // size_t i = unsigned(_ey1_end) - unsigned(_ey0);
    e.sub(i, ey1End, e.ey0);
    final BaseReg yOffset = e.g32('yOffset');
    if (bandOffsetOpt) {
      e.sub(yOffset, e.ey0, e.bandOffset);
    } else {
      e.mov(yOffset, e.ey0);
    }

    final BaseReg y64 = e.zext(yOffset, 'y64');
    final BaseReg t64 = e.g64('t64');
    e.mul(t64, y64, bitStrideOp);
    e.add(bitPtr, e.bitPtrTop, t64);
    e.mul(t64, y64, e.cellStride);
    e.add(cellPtr, e.cellPtrTop, t64);

    if (banding) {
      // _ey0 += int(i) + 1;
      e.add(e.ey0, e.ey0, i);
      e.add(e.ey0, e.ey0, const Imm(1));
    }

    // full_cover = apply_sign_mask(kScale).
    e.mov(fullCover, const Imm(_kScale));
    e.applySignMask(fullCover, fullCover);

    final Label lHorz = e.newLabel();
    final Label lVertNotSingle = e.newLabel();
    e.jIf(lVertNotSingle,
        UniCondition.test_z(e.flags, const Imm(_kFlagVertOrSingle)));
    _emitVertOrSingle();

    e.bind(lVertNotSingle);
    e.jIf(lHorz, UniCondition.scmp_lt(e.dy, e.dx));
    if (banding) {
      // i += (_ey0 <= _ey1);
      final Label l = e.newLabel();
      e.jIf(l, UniCondition.scmp_gt(e.ey0, e.ey1));
      e.add(i, i, const Imm(1));
      e.bind(l);
    }
    final Label lVertLtr = e.newLabel();
    e.jIf(lVertLtr, UniCondition.test_z(e.flags, const Imm(_kFlagRightToLeft)));
    _emitVertRightToLeft();
    e.bind(lVertLtr);
    _emitVertLeftToRight();

    e.bind(lHorz);
    final BaseReg jj = e.g32('j');
    final BaseReg xLocal = e.g32('xLocal');
    final BaseReg cover = e.g32('cover');
    final BaseReg area = e.g32('area');
    e.mov(jj, const Imm(1));
    e.shl(xLocal, e.ex0, const Imm(_kShift));
    e.add(xLocal, xLocal, e.fx0);
    final Label lHorzLtr = e.newLabel();
    e.jIf(lHorzLtr, UniCondition.test_z(e.flags, const Imm(_kFlagRightToLeft)));
    _emitHorzRightToLeft(jj, xLocal, cover, area);
    e.bind(lHorzLtr);
    _emitHorzLeftToRight(jj, xLocal, cover, area);
  }

  void _emitVertOrSingle() {
    final BaseReg area = e.g32('area');
    final BaseReg cover = e.g32('cover');
    final BaseReg ca = e.g32('ca');
    e.add(area, e.fx0, e.fx1);

    updateMinX(e.ex0);
    updateMaxX(e.ex0);

    // bit_index = unsigned(_ex0) / BL_PIPE_PIXELS_PER_ONE_BIT;
    final BaseReg bitIndex = e.g32('bitIndex');
    e.shr(bitIndex, e.ex0, const Imm(2));
    final BaseReg sh = e.g32('sh');
    e.and_(sh, bitIndex, const Imm(63));
    final BaseReg bitMask = indexAsMask(sh);

    // bit_ptr += bit_index / bit_size_of<BLBitWord>(); cell_ptr += _ex0;
    e.shr(sh, bitIndex, const Imm(6));
    e.uc.addExt(bitPtr, bitPtr, e.zext(sh), 8);
    e.uc.addExt(cellPtr, cellPtr, e.zext(e.ex0), 4);

    void merge(BaseReg cov) {
      e.mul(ca, cov, area);
      final BaseReg t = e.g32('cm');
      e.shl(t, cov, const Imm(9));
      e.sub(t, t, ca);
      e.addMem32(e.m(cellPtr), t);
      e.addMem32(e.m(cellPtr, 4), ca);
      e.orMem64(e.m(bitPtr), bitMask);
    }

    coverOf(cover, e.fy1, e.fy0);
    merge(cover);

    if (banding) {
      final Label lNz = e.newLabel();
      e.jIf(lNz, UniCondition.cmp_ne(i, const Imm(0)));
      e.jIf(lTrue, UniCondition.scmp_gt(e.ey0, e.ey1));
      e.mov(e.fy0, const Imm(0));
      fy1Border();
      e.jmp(lFalse);
      e.bind(lNz);
    } else {
      e.jIf(lTrue, UniCondition.cmp_eq(i, const Imm(0)));
    }

    advanceRow();
    e.mov(cover, fullCover);

    final Label lLoop = e.newLabel();
    final Label lLoopEnd = e.newLabel();
    e.bind(lLoop);
    e.sub(i, i, const Imm(1));
    e.jIf(lLoopEnd, UniCondition.cmp_eq(i, const Imm(0)));
    merge(cover);
    advanceRow();
    e.jmp(lLoop);
    e.bind(lLoopEnd);

    if (banding) {
      final Label lLast = e.newLabel();
      e.jIf(lLast, UniCondition.scmp_gt(e.ey0, e.ey1));
      merge(cover);
      e.mov(e.fy0, const Imm(0));
      fy1Border();
      e.jmp(lFalse);
      e.bind(lLast);
    }

    e.applySignMask(cover, e.savedFy1);
    merge(cover);
    e.jmp(lTrue);
  }

  void _emitVertRightToLeft() {
    final BaseReg area = e.g32('area');
    final BaseReg cov0 = e.g32('cov0');
    final BaseReg cov1 = e.g32('cov1');
    final BaseReg t = e.g32('t');

    updateMaxX(e.ex0);

    final Label lOuter = e.newLabel();
    e.bind(lOuter);
    {
      e.mov(area, e.fx0);
      e.sub(e.fx0, e.fx0, e.xDlt);

      final Label lSingle = e.newLabel();
      final Label lAfter = e.newLabel();
      e.jIf(lSingle, UniCondition.scmp_ge(e.fx0, const Imm(0)));
      e.sub(e.ex0, e.ex0, const Imm(1));
      e.add(e.fx0, e.fx0, const Imm(_kScale));
      e.and_(e.yDlt, e.yDlt, const Imm(_kMask));

      final Label lTwo = e.newLabel();
      e.jIf(lTwo, UniCondition.cmp_ne(area, const Imm(0)));
      e.mov(area, const Imm(_kScale));
      e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
      e.add(e.yDlt, e.yDlt, e.yLift);
      e.jmp(lSingle);

      e.bind(lTwo);
      bitSetEx(e.ex0, 0);
      bitSetEx(e.ex0, 1);
      coverOf(cov0, e.yDlt, e.fy0);
      e.mul(area, cov0, area);
      cellMerge(e.ex0, 1, cov0, area);

      coverOf(cov0, e.fy1, e.yDlt);
      e.add(t, e.fx0, const Imm(_kScale));
      e.mul(area, cov0, t);
      cellMerge(e.ex0, 0, cov0, area);

      e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
      e.add(e.yDlt, e.yDlt, e.yLift);
      e.jmp(lAfter);

      e.bind(lSingle);
      bitSetEx(e.ex0);
      coverOf(cov0, e.fy1, e.fy0);
      e.add(t, area, e.fx0);
      e.mul(area, cov0, t);
      cellMerge(e.ex0, 0, cov0, area);

      e.bind(lAfter);
      e.mov(e.fy0, const Imm(0));
      advanceRow();

      final Label lNz = e.newLabel();
      e.jIf(lNz, UniCondition.cmp_ne(i, const Imm(0)));
      updateMinX(e.ex0);
      if (banding) {
        e.jIf(lTrue, UniCondition.scmp_gt(e.ey0, e.ey1));
        e.mov(e.xDlt, e.xLift);
        e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);
        e.jmp(lFalse);
      } else {
        e.jmp(lTrue);
      }
      e.bind(lNz);

      // All scanlines between [_ey0:_ey1], exclusive.
      final Label lInner = e.newLabel();
      final Label lInnerEnd = e.newLabel();
      e.bind(lInner);
      e.sub(i, i, const Imm(1));
      e.jIf(lInnerEnd, UniCondition.cmp_eq(i, const Imm(0)));
      {
        e.mov(e.xDlt, e.xLift);
        e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);

        e.mov(area, e.fx0);
        e.sub(e.fx0, e.fx0, e.xDlt);

        final Label lSingleIn = e.newLabel();
        e.jIf(lSingleIn, UniCondition.scmp_ge(e.fx0, const Imm(0)));
        e.sub(e.ex0, e.ex0, const Imm(1));
        e.add(e.fx0, e.fx0, const Imm(_kScale));
        e.and_(e.yDlt, e.yDlt, const Imm(_kMask));

        final Label lTwoIn = e.newLabel();
        e.jIf(lTwoIn, UniCondition.cmp_ne(area, const Imm(0)));
        e.mov(area, const Imm(_kScale));
        e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
        e.add(e.yDlt, e.yDlt, e.yLift);
        e.jmp(lSingleIn);

        e.bind(lTwoIn);
        bitSetEx(e.ex0, 0);
        bitSetEx(e.ex0, 1);
        e.add(bitPtr, bitPtr, bitStrideOp);

        e.applySignMask(cov1, e.yDlt);
        e.mul(area, cov1, area);
        cellAdd(e.ex0, 2, area);

        e.sub(cov0, fullCover, cov1);
        e.shl(cov1, cov1, const Imm(9));
        e.sub(cov1, cov1, area);
        e.add(t, e.fx0, const Imm(_kScale));
        e.mul(area, cov0, t);

        e.shl(cov0, cov0, const Imm(9));
        e.sub(cov0, cov0, area);
        e.add(cov1, cov1, area);

        cellAdd(e.ex0, 0, cov0);
        cellAdd(e.ex0, 1, cov1);
        e.add(cellPtr, cellPtr, e.cellStride);

        e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
        e.add(e.yDlt, e.yDlt, e.yLift);
        e.jmp(lInner);

        e.bind(lSingleIn);
        bitSetEx(e.ex0);
        e.add(bitPtr, bitPtr, bitStrideOp);
        e.add(t, area, e.fx0);
        e.mul(area, fullCover, t);
        cellMerge(e.ex0, 0, fullCover, area);
        e.add(cellPtr, cellPtr, e.cellStride);
        e.jmp(lInner);
      }
      e.bind(lInnerEnd);

      if (banding) {
        final Label lElse = e.newLabel();
        e.jIf(lElse, UniCondition.scmp_lt(e.ey0, e.ey1));
        e.mov(e.fy1, e.savedFy1);
        _xDltLastRtl();
        e.jIf(lOuter, UniCondition.cmp_ne(e.ey0, e.ey1));
        updateMinX(e.ex0);
        e.jmp(lFalse);
        e.bind(lElse);
        updateMinX(e.ex0);
        e.mov(e.xDlt, e.xLift);
        e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);
        e.jmp(lFalse);
      } else {
        e.mov(e.fy1, e.savedFy1);
        _xDltLastRtl();
        e.jmp(lOuter);
      }
    }
  }

  /// `_xDlt = ((_ex0 - _ex1) << A8Info::kShift) + _fx0 - _fx1`.
  void _xDltLastRtl() {
    e.sub(e.xDlt, e.ex0, e.ex1);
    e.shl(e.xDlt, e.xDlt, const Imm(_kShift));
    e.add(e.xDlt, e.xDlt, e.fx0);
    e.sub(e.xDlt, e.xDlt, e.fx1);
  }

  /// `_xDlt = ((_ex1 - _ex0) << A8Info::kShift) + _fx1 - _fx0`.
  void _xDltLastLtr() {
    e.sub(e.xDlt, e.ex1, e.ex0);
    e.shl(e.xDlt, e.xDlt, const Imm(_kShift));
    e.add(e.xDlt, e.xDlt, e.fx1);
    e.sub(e.xDlt, e.xDlt, e.fx0);
  }

  void _emitVertLeftToRight() {
    final BaseReg area = e.g32('area');
    final BaseReg cov0 = e.g32('cov0');
    final BaseReg cov1 = e.g32('cov1');
    final BaseReg t = e.g32('t');

    updateMinX(e.ex0);

    final Label lOuter = e.newLabel();
    e.bind(lOuter);
    {
      e.mov(area, e.fx0);
      e.add(e.fx0, e.fx0, e.xDlt);
      bitSetEx(e.ex0);

      final Label lTwo = e.newLabel();
      final Label lAfter = e.newLabel();
      e.jIf(lTwo, UniCondition.scmp_gt(e.fx0, const Imm(_kScale)));
      coverOf(cov0, e.fy1, e.fy0);
      e.add(t, area, e.fx0);
      e.mul(area, cov0, t);
      cellMerge(e.ex0, 0, cov0, area);

      e.jIf(lAfter, UniCondition.cmp_ne(e.fx0, const Imm(_kScale)));
      e.add(e.ex0, e.ex0, const Imm(1));
      e.mov(e.fx0, const Imm(0));
      e.add(e.yDlt, e.yDlt, e.yLift);
      e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
      e.jmp(lAfter);

      e.bind(lTwo);
      e.add(e.ex0, e.ex0, const Imm(1));
      e.and_(e.fx0, e.fx0, const Imm(_kMask));
      e.and_(e.yDlt, e.yDlt, const Imm(_kMask));
      bitSetEx(e.ex0);

      coverOf(cov0, e.yDlt, e.fy0);
      e.add(t, area, const Imm(_kScale));
      e.mul(area, cov0, t);
      cellMerge(e.ex0, -1, cov0, area);

      coverOf(cov0, e.fy1, e.yDlt);
      e.mul(area, cov0, e.fx0);
      cellMerge(e.ex0, 0, cov0, area);

      e.add(e.yDlt, e.yDlt, e.yLift);
      e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);

      e.bind(lAfter);
      e.mov(e.fy0, const Imm(0));
      advanceRow();

      final Label lNz = e.newLabel();
      e.jIf(lNz, UniCondition.cmp_ne(i, const Imm(0)));
      updateMaxX(e.ex0);
      if (banding) {
        e.jIf(lTrue, UniCondition.scmp_gt(e.ey0, e.ey1));
        e.add(e.yDlt, e.yDlt, e.yLift);
        e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
        e.jmp(lFalse);
      } else {
        e.jmp(lTrue);
      }
      e.bind(lNz);

      final Label lInner = e.newLabel();
      final Label lInnerTail = e.newLabel();
      final Label lInnerEnd = e.newLabel();
      e.bind(lInner);
      e.sub(i, i, const Imm(1));
      e.jIf(lInnerEnd, UniCondition.cmp_eq(i, const Imm(0)));
      {
        e.mov(e.xDlt, e.xLift);
        e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);

        e.mov(area, e.fx0);
        e.add(e.fx0, e.fx0, e.xDlt);
        bitSetEx(e.ex0);

        final Label lTwoIn = e.newLabel();
        e.jIf(lTwoIn, UniCondition.scmp_gt(e.fx0, const Imm(_kScale)));
        e.add(bitPtr, bitPtr, bitStrideOp);
        e.add(t, area, e.fx0);
        e.mul(area, fullCover, t);
        cellMerge(e.ex0, 0, fullCover, area);
        e.add(cellPtr, cellPtr, e.cellStride);

        e.jIf(lInner, UniCondition.scmp_lt(e.fx0, const Imm(_kScale)));
        e.add(e.ex0, e.ex0, const Imm(1));
        e.mov(e.fx0, const Imm(0));
        e.jmp(lInnerTail);

        e.bind(lTwoIn);
        e.and_(e.fx0, e.fx0, const Imm(_kMask));
        e.and_(e.yDlt, e.yDlt, const Imm(_kMask));

        e.applySignMask(cov0, e.yDlt);
        e.add(t, area, const Imm(_kScale));
        e.mul(cov1, cov0, t);

        e.shl(cov0, cov0, const Imm(9));
        e.sub(cov0, cov0, cov1);
        cellAdd(e.ex0, 0, cov0);
        e.add(e.ex0, e.ex0, const Imm(1));

        e.mov(t, const Imm(_kScale));
        e.sub(t, t, e.yDlt);
        e.applySignMask(cov0, t);
        e.mul(area, cov0, e.fx0);

        e.shl(cov0, cov0, const Imm(9));
        e.sub(cov0, cov0, area);
        e.add(cov0, cov0, cov1);
        cellAdd(e.ex0, 0, cov0);
        cellAdd(e.ex0, 1, area);
        e.add(cellPtr, cellPtr, e.cellStride);

        bitSetEx(e.ex0);
        e.add(bitPtr, bitPtr, bitStrideOp);

        e.bind(lInnerTail);
        e.add(e.yDlt, e.yDlt, e.yLift);
        e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
        e.jmp(lInner);
      }
      e.bind(lInnerEnd);

      if (banding) {
        final Label lElse = e.newLabel();
        e.jIf(lElse, UniCondition.scmp_lt(e.ey0, e.ey1));
        e.mov(e.fy1, e.savedFy1);
        _xDltLastLtr();
        e.jIf(lOuter, UniCondition.cmp_ne(e.ey0, e.ey1));
        updateMaxX(e.ex0);
        e.jmp(lFalse);
        e.bind(lElse);
        updateMaxX(e.ex0);
        e.mov(e.xDlt, e.xLift);
        e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);
        e.jmp(lFalse);
      } else {
        e.mov(e.fy1, e.savedFy1);
        _xDltLastLtr();
        e.jmp(lOuter);
      }
    }
  }

  /// `acc_err_step(cover, _yErr, _yRem, _dx); _yDlt += cover; cover =
  /// apply_sign_mask(cover); area = cover * kScale` (the inner cell loop of
  /// horizontal lines).
  void _horzCellStep(BaseReg cover, BaseReg area) {
    e.mov(cover, e.yLift);
    e.accErrStep(cover, e.yErr, e.yRem, e.dx);
    e.add(e.yDlt, e.yDlt, cover);
    e.applySignMask(cover, cover);
    e.shl(area, cover, const Imm(_kShift));
  }

  void _emitHorzRightToLeft(
      BaseReg jj, BaseReg xLocal, BaseReg cover, BaseReg area) {
    final BaseReg t = e.g32('t');
    final BaseReg exLocal = e.g32('exLocal');
    final BaseReg fxLocal = e.g32('fxLocal');
    final BaseReg b0 = e.g32('b0');
    final BaseReg b1 = e.g32('b1');

    final Label lInside = e.newLabel();
    final Label lSkip = e.newLabel();
    final Label lNoInit = e.newLabel();

    updateMaxX(e.ex0);

    e.jIf(lNoInit,
        UniCondition.test_z(e.flags, const Imm(_kFlagInitialScanline)));
    {
      e.and_(e.flags, e.flags, const Imm(~_kFlagInitialScanline & 0xFFFFFFFF));
      e.mov(jj, i);
      e.mov(i, const Imm(1));

      coverOf(cover, e.yDlt, e.fy0);
      e.sub(t, e.fx0, e.xDlt);
      e.jIf(lInside, UniCondition.scmp_lt(t, const Imm(0)));

      e.sub(xLocal, xLocal, e.xDlt);
      bitSetEx(e.ex0);

      coverOf(cover, e.fy1, e.fy0);
      e.add(t, e.fx0, e.fx0);
      e.sub(t, t, e.xDlt);
      e.mul(area, cover, t);
      cellMerge(e.ex0, 0, cover, area);

      final Label l1 = e.newLabel();
      e.jIf(l1, UniCondition.test_nz(xLocal, const Imm(_kMask)));
      e.add(e.yDlt, e.yDlt, e.yLift);
      e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
      e.bind(l1);

      e.mov(e.xDlt, e.xLift);
      e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);
      advanceRow();
      e.sub(i, i, const Imm(1));
    }
    e.bind(lNoInit);

    final Label lOuter = e.newLabel();
    final Label lWhile = e.newLabel();
    final Label lWhileEnd = e.newLabel();
    e.bind(lOuter);
    e.bind(lWhile);
    e.jIf(lWhileEnd, UniCondition.cmp_eq(i, const Imm(0)));
    // ex0 = (xLocal - 1) >> kShift; fx0 = ((xLocal - 1) & kMask) + 1;
    _exFxFromXLocalRtl(xLocal);

    e.bind(lSkip);
    e.sub(e.yDlt, e.yDlt, const Imm(_kScale));
    e.applySignMask(cover, e.yDlt);

    e.bind(lInside);
    e.sub(xLocal, xLocal, e.xDlt);
    e.sar(exLocal, xLocal, const Imm(_kShift));
    e.and_(fxLocal, xLocal, const Imm(_kMask));

    e.shr(b0, exLocal, const Imm(2));
    e.shr(b1, e.ex0, const Imm(2));
    bitFill(b0, b1);
    e.mul(area, cover, e.fx0);

    final Label lCell = e.newLabel();
    final Label lCellEnd = e.newLabel();
    e.bind(lCell);
    e.jIf(lCellEnd, UniCondition.cmp_eq(e.ex0, exLocal));
    cellMerge(e.ex0, 0, cover, area);
    _horzCellStep(cover, area);
    e.sub(e.ex0, e.ex0, const Imm(1));
    e.jmp(lCell);
    e.bind(lCellEnd);

    coverOf(t, e.fy1, e.yDlt);
    e.add(cover, cover, t);
    e.add(t, fxLocal, const Imm(_kScale));
    e.mul(area, cover, t);
    cellMerge(e.ex0, 0, cover, area);

    final Label l2 = e.newLabel();
    e.jIf(l2, UniCondition.cmp_ne(fxLocal, const Imm(0)));
    e.add(e.yDlt, e.yDlt, e.yLift);
    e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
    e.bind(l2);

    e.mov(e.xDlt, e.xLift);
    e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);
    advanceRow();
    e.sub(i, i, const Imm(1));
    e.jmp(lWhile);
    e.bind(lWhileEnd);

    e.mov(e.fy0, const Imm(0));
    e.mov(e.fy1, const Imm(_kScale));

    final Label lJnz = e.newLabel();
    e.jIf(lJnz, UniCondition.cmp_ne(jj, const Imm(0)));
    updateMinX(e.ex0);
    if (banding) {
      _exFxFromXLocalRtl(xLocal);
      e.jIf(lTrue, UniCondition.scmp_gt(e.ey0, e.ey1));
      e.jmp(lFalse);
    } else {
      e.jmp(lTrue);
    }
    e.bind(lJnz);

    e.sub(i, jj, const Imm(1));
    e.mov(jj, const Imm(1));
    e.jIf(lOuter, UniCondition.cmp_ne(i, const Imm(0)));
    e.mov(i, const Imm(1));
    e.mov(jj, const Imm(0));
    if (banding) e.jIf(lOuter, UniCondition.scmp_le(e.ey0, e.ey1));

    // _xDlt = x_local - ((_ex1 << kShift) + _fx1);
    e.shl(t, e.ex1, const Imm(_kShift));
    e.add(t, t, e.fx1);
    e.sub(e.xDlt, xLocal, t);
    e.mov(e.fy1, e.savedFy1);
    _exFxFromXLocalRtl(xLocal);

    e.sub(t, e.fx0, e.xDlt);
    e.jIf(lSkip, UniCondition.scmp_lt(t, const Imm(0)));
    e.applySignMask(cover, e.fy1);
    e.add(t, e.fx0, e.fx0);
    e.sub(t, t, e.xDlt);
    e.mul(area, cover, t);
    cellMerge(e.ex0, 0, cover, area);
    bitSetEx(e.ex0);
    updateMinX(e.ex0);
    e.jmp(lTrue);
  }

  /// `_ex0 = (x_local - 1) >> kShift; _fx0 = ((x_local - 1) & kMask) + 1;`
  void _exFxFromXLocalRtl(BaseReg xLocal) {
    final BaseReg t = e.g32('xl1');
    e.sub(t, xLocal, const Imm(1));
    e.sar(e.ex0, t, const Imm(_kShift));
    e.and_(e.fx0, t, const Imm(_kMask));
    e.add(e.fx0, e.fx0, const Imm(1));
  }

  /// `_ex0 = x_local >> kShift; _fx0 = x_local & kMask;`
  void _exFxFromXLocalLtr(BaseReg xLocal) {
    e.sar(e.ex0, xLocal, const Imm(_kShift));
    e.and_(e.fx0, xLocal, const Imm(_kMask));
  }

  void _emitHorzLeftToRight(
      BaseReg jj, BaseReg xLocal, BaseReg cover, BaseReg area) {
    final BaseReg t = e.g32('t');
    final BaseReg exLocal = e.g32('exLocal');
    final BaseReg fxLocal = e.g32('fxLocal');
    final BaseReg b0 = e.g32('b0');
    final BaseReg b1 = e.g32('b1');

    final Label lInside = e.newLabel();
    final Label lSkip = e.newLabel();
    final Label lNoInit = e.newLabel();

    updateMinX(e.ex0);

    e.jIf(lNoInit,
        UniCondition.test_z(e.flags, const Imm(_kFlagInitialScanline)));
    {
      e.and_(e.flags, e.flags, const Imm(~_kFlagInitialScanline & 0xFFFFFFFF));
      e.mov(jj, i);
      e.mov(i, const Imm(1));

      coverOf(cover, e.yDlt, e.fy0);
      final BaseReg s = e.g32('s');
      e.add(s, e.fx0, e.xDlt);
      e.jIf(lInside, UniCondition.scmp_gt(s, const Imm(_kScale)));

      e.add(xLocal, xLocal, e.xDlt);
      bitSetEx(e.ex0);

      coverOf(cover, e.fy1, e.fy0);
      e.add(t, e.fx0, e.fx0);
      e.add(t, t, e.xDlt);
      e.mul(area, cover, t);
      cellMerge(e.ex0, 0, cover, area);

      final Label l1 = e.newLabel();
      e.jIf(l1, UniCondition.cmp_ne(s, const Imm(_kScale)));
      e.add(e.yDlt, e.yDlt, e.yLift);
      e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
      e.bind(l1);

      e.mov(e.xDlt, e.xLift);
      e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);
      advanceRow();
      e.sub(i, i, const Imm(1));
    }
    e.bind(lNoInit);

    final Label lOuter = e.newLabel();
    final Label lWhile = e.newLabel();
    final Label lWhileEnd = e.newLabel();
    e.bind(lOuter);
    e.bind(lWhile);
    e.jIf(lWhileEnd, UniCondition.cmp_eq(i, const Imm(0)));
    _exFxFromXLocalLtr(xLocal);

    e.bind(lSkip);
    e.sub(e.yDlt, e.yDlt, const Imm(_kScale));
    e.applySignMask(cover, e.yDlt);

    e.bind(lInside);
    e.add(xLocal, xLocal, e.xDlt);
    final BaseReg xl1 = e.g32('xl1');
    e.sub(xl1, xLocal, const Imm(1));
    e.sar(exLocal, xl1, const Imm(_kShift));
    e.and_(fxLocal, xl1, const Imm(_kMask));
    e.add(fxLocal, fxLocal, const Imm(1));

    e.shr(b0, e.ex0, const Imm(2));
    e.shr(b1, exLocal, const Imm(2));
    bitFill(b0, b1);
    e.add(t, e.fx0, const Imm(_kScale));
    e.mul(area, cover, t);

    final Label lCell = e.newLabel();
    final Label lCellEnd = e.newLabel();
    e.bind(lCell);
    e.jIf(lCellEnd, UniCondition.cmp_eq(e.ex0, exLocal));
    cellMerge(e.ex0, 0, cover, area);
    _horzCellStep(cover, area);
    e.add(e.ex0, e.ex0, const Imm(1));
    e.jmp(lCell);
    e.bind(lCellEnd);

    coverOf(t, e.fy1, e.yDlt);
    e.add(cover, cover, t);
    e.mul(area, cover, fxLocal);
    cellMerge(e.ex0, 0, cover, area);

    final Label l2 = e.newLabel();
    e.jIf(l2, UniCondition.cmp_ne(fxLocal, const Imm(_kScale)));
    e.add(e.yDlt, e.yDlt, e.yLift);
    e.accErrStep(e.yDlt, e.yErr, e.yRem, e.dx);
    e.bind(l2);

    e.mov(e.xDlt, e.xLift);
    e.accErrStep(e.xDlt, e.xErr, e.xRem, e.dy);
    advanceRow();
    e.sub(i, i, const Imm(1));
    e.jmp(lWhile);
    e.bind(lWhileEnd);

    e.mov(e.fy0, const Imm(0));
    e.mov(e.fy1, const Imm(_kScale));

    final Label lJnz = e.newLabel();
    e.jIf(lJnz, UniCondition.cmp_ne(jj, const Imm(0)));
    updateMaxX(e.ex0);
    if (banding) {
      _exFxFromXLocalLtr(xLocal);
      e.jIf(lTrue, UniCondition.scmp_gt(e.ey0, e.ey1));
      e.jmp(lFalse);
    } else {
      e.jmp(lTrue);
    }
    e.bind(lJnz);

    e.sub(i, jj, const Imm(1));
    e.mov(jj, const Imm(1));
    e.jIf(lOuter, UniCondition.cmp_ne(i, const Imm(0)));
    e.mov(i, const Imm(1));
    e.mov(jj, const Imm(0));
    if (banding) e.jIf(lOuter, UniCondition.scmp_le(e.ey0, e.ey1));

    // _xDlt = ((_ex1 << kShift) + _fx1) - x_local;
    e.shl(t, e.ex1, const Imm(_kShift));
    e.add(t, t, e.fx1);
    e.sub(e.xDlt, t, xLocal);
    e.mov(e.fy1, e.savedFy1);
    _exFxFromXLocalLtr(xLocal);

    e.add(t, e.fx0, e.xDlt);
    e.jIf(lSkip, UniCondition.scmp_gt(t, const Imm(_kScale)));
    e.applySignMask(cover, e.fy1);
    e.add(t, e.fx0, e.fx0);
    e.add(t, t, e.xDlt);
    e.mul(area, cover, t);
    cellMerge(e.ex0, 0, cover, area);
    bitSetEx(e.ex0);
    updateMaxX(e.ex0);
    e.jmp(lTrue);
  }
}
