part of 'unicompiler.dart';

/// `UniOpVMInfo` of the A64 backend (unicompiler_a64.cpp): the conversion
/// applied after a load (`cvt_op`: a [UniOpVV] index, or 1 for the U8->U64
/// loads), the memory size (0 = the register size) and the element size.
class _A64VMInfo {
  final int cvtOp;
  final int memSize;
  final int element;
  const _A64VMInfo(this.cvtOp, this.memSize, this.element);
}

/// AArch64-specific functionality for UniCompiler.
mixin UniCompilerA64 on UniCompilerBase {
  /// Port of `UniCompiler::_init_extensions()` (unicompiler_a64.cpp).
  void _initExtensionsA64(CpuFeatures cpuFeatures) {
    var gpExtMask = 0;
    var asimdExtMask = 0;
    final f = cpuFeatures.arm;

    if (f.hasCssc) gpExtMask |= 1 << A64GPExt.kCSSC.index;
    if (f.hasFlagm) gpExtMask |= 1 << A64GPExt.kFLAGM.index;
    if (f.hasFlagm2) gpExtMask |= 1 << A64GPExt.kFLAGM2.index;
    if (f.hasLs64) gpExtMask |= 1 << A64GPExt.kLS64.index;
    if (f.hasLs64V) gpExtMask |= 1 << A64GPExt.kLS64_V.index;
    if (f.hasLse) gpExtMask |= 1 << A64GPExt.kLSE.index;
    if (f.hasLse128) gpExtMask |= 1 << A64GPExt.kLSE128.index;
    if (f.hasLse2) gpExtMask |= 1 << A64GPExt.kLSE2.index;

    if (f.hasAsimd) asimdExtMask |= 1 << ASIMDExt.kASIMD.index;
    if (f.hasBf16) asimdExtMask |= 1 << ASIMDExt.kBF16.index;
    if (f.hasDotprod) asimdExtMask |= 1 << ASIMDExt.kDOTPROD.index;
    if (f.hasFcma) asimdExtMask |= 1 << ASIMDExt.kFCMA.index;
    if (f.hasFhm) asimdExtMask |= 1 << ASIMDExt.kFHM.index;
    if (f.hasFp16) asimdExtMask |= 1 << ASIMDExt.kFP16.index;
    if (f.hasFp16conv) asimdExtMask |= 1 << ASIMDExt.kFP16CONV.index;
    if (f.hasFp8) asimdExtMask |= 1 << ASIMDExt.kFP8.index;
    if (f.hasFrintts) asimdExtMask |= 1 << ASIMDExt.kFRINTTS.index;
    if (f.hasI8mm) asimdExtMask |= 1 << ASIMDExt.kI8MM.index;
    if (f.hasJscvt) asimdExtMask |= 1 << ASIMDExt.kJSCVT.index;
    if (f.hasPmull) asimdExtMask |= 1 << ASIMDExt.kPMULL.index;
    if (f.hasRdm) asimdExtMask |= 1 << ASIMDExt.kRDM.index;
    if (f.hasSha1) asimdExtMask |= 1 << ASIMDExt.kSHA1.index;
    if (f.hasSha256) asimdExtMask |= 1 << ASIMDExt.kSHA256.index;
    if (f.hasSha3) asimdExtMask |= 1 << ASIMDExt.kSHA3.index;
    if (f.hasSha512) asimdExtMask |= 1 << ASIMDExt.kSHA512.index;
    if (f.hasSm3) asimdExtMask |= 1 << ASIMDExt.kSM3.index;
    if (f.hasSm4) asimdExtMask |= 1 << ASIMDExt.kSM4.index;

    _gpExtMask = gpExtMask;
    _asimdExtMask = asimdExtMask;
  }

  // ============================================================================
  // [Vector Instructions - UniOp Information]
  // ============================================================================

  /// `opcode_info_2vm` (unicompiler_a64.cpp), one entry per [UniOpVM] value.
  static final List<_A64VMInfo> _opcodeInfo2vm = [
    const _A64VMInfo(0, 1, 0), // load8
    const _A64VMInfo(0, 2, 1), // load16U16
    const _A64VMInfo(0, 4, 2), // load32U32
    const _A64VMInfo(0, 4, 2), // load32F32
    const _A64VMInfo(0, 8, 2), // load64U32
    const _A64VMInfo(0, 8, 3), // load64U64
    const _A64VMInfo(0, 8, 2), // load64F32
    const _A64VMInfo(0, 8, 3), // load64F64
    const _A64VMInfo(0, 16, 2), // load128U32
    const _A64VMInfo(0, 16, 3), // load128U64
    const _A64VMInfo(0, 16, 2), // load128F32
    const _A64VMInfo(0, 16, 3), // load128F64
    const _A64VMInfo(0, 32, 2), // load256U32
    const _A64VMInfo(0, 32, 3), // load256U64
    const _A64VMInfo(0, 32, 2), // load256F32
    const _A64VMInfo(0, 32, 3), // load256F64
    const _A64VMInfo(0, 64, 2), // load512U32
    const _A64VMInfo(0, 64, 3), // load512U64
    const _A64VMInfo(0, 64, 2), // load512F32
    const _A64VMInfo(0, 64, 3), // load512F64
    const _A64VMInfo(0, 0, 2), // loadNU32
    const _A64VMInfo(0, 0, 3), // loadNU64
    const _A64VMInfo(0, 0, 2), // loadNF32
    const _A64VMInfo(0, 0, 3), // loadNF64
    const _A64VMInfo(1, 2, 0), // loadCvt16U8ToU64
    const _A64VMInfo(1, 4, 0), // loadCvt32U8ToU64
    const _A64VMInfo(1, 8, 0), // loadCvt64U8ToU64
    _vm(UniOpVV.cvtI8LoToI16, 4), // loadCvt32I8ToI16
    _vm(UniOpVV.cvtU8LoToU16, 4), // loadCvt32U8ToU16
    _vm(UniOpVV.cvtI8ToI32, 4), // loadCvt32I8ToI32
    _vm(UniOpVV.cvtU8ToU32, 4), // loadCvt32U8ToU32
    _vm(UniOpVV.cvtI16LoToI32, 4), // loadCvt32I16ToI32
    _vm(UniOpVV.cvtU16LoToU32, 4), // loadCvt32U16ToU32
    _vm(UniOpVV.cvtI32LoToI64, 4), // loadCvt32I32ToI64
    _vm(UniOpVV.cvtU32LoToU64, 4), // loadCvt32U32ToU64
    _vm(UniOpVV.cvtI8LoToI16, 8), // loadCvt64I8ToI16
    _vm(UniOpVV.cvtU8LoToU16, 8), // loadCvt64U8ToU16
    _vm(UniOpVV.cvtI8ToI32, 8), // loadCvt64I8ToI32
    _vm(UniOpVV.cvtU8ToU32, 8), // loadCvt64U8ToU32
    _vm(UniOpVV.cvtI16LoToI32, 8), // loadCvt64I16ToI32
    _vm(UniOpVV.cvtU16LoToU32, 8), // loadCvt64U16ToU32
    _vm(UniOpVV.cvtI32LoToI64, 8), // loadCvt64I32ToI64
    _vm(UniOpVV.cvtU32LoToU64, 8), // loadCvt64U32ToU64
    _vm(UniOpVV.cvtI8LoToI16, 16), // loadCvt128I8ToI16
    _vm(UniOpVV.cvtU8LoToU16, 16), // loadCvt128U8ToU16
    _vm(UniOpVV.cvtI8ToI32, 16), // loadCvt128I8ToI32
    _vm(UniOpVV.cvtU8ToU32, 16), // loadCvt128U8ToU32
    _vm(UniOpVV.cvtI16LoToI32, 16), // loadCvt128I16ToI32
    _vm(UniOpVV.cvtU16LoToU32, 16), // loadCvt128U16ToU32
    _vm(UniOpVV.cvtI32LoToI64, 16), // loadCvt128I32ToI64
    _vm(UniOpVV.cvtU32LoToU64, 16), // loadCvt128U32ToU64
    _vm(UniOpVV.cvtI8LoToI16, 32), // loadCvt256I8ToI16
    _vm(UniOpVV.cvtU8LoToU16, 32), // loadCvt256U8ToU16
    _vm(UniOpVV.cvtI16LoToI32, 32), // loadCvt256I16ToI32
    _vm(UniOpVV.cvtU16LoToU32, 32), // loadCvt256U16ToU32
    _vm(UniOpVV.cvtI32LoToI64, 32), // loadCvt256I32ToI64
    _vm(UniOpVV.cvtU32LoToU64, 32), // loadCvt256U32ToU64
    const _A64VMInfo(1, 0, 0), // loadCvtNU8ToU64
    _vm(UniOpVV.cvtI8LoToI16, 0), // loadCvtNI8ToI16
    _vm(UniOpVV.cvtU8LoToU16, 0), // loadCvtNU8ToU16
    _vm(UniOpVV.cvtI8ToI32, 0), // loadCvtNI8ToI32
    _vm(UniOpVV.cvtU8ToU32, 0), // loadCvtNU8ToU32
    _vm(UniOpVV.cvtI16LoToI32, 0), // loadCvtNI16ToI32
    _vm(UniOpVV.cvtU16LoToU32, 0), // loadCvtNU16ToU32
    _vm(UniOpVV.cvtI32LoToI64, 0), // loadCvtNI32ToI64
    _vm(UniOpVV.cvtU32LoToU64, 0), // loadCvtNU32ToU64
    const _A64VMInfo(0, 1, 0), // loadInsertU8
    const _A64VMInfo(0, 2, 1), // loadInsertU16
    const _A64VMInfo(0, 4, 2), // loadInsertU32
    const _A64VMInfo(0, 8, 3), // loadInsertU64
    const _A64VMInfo(0, 4, 2), // loadInsertF32
    const _A64VMInfo(0, 8, 3), // loadInsertF32x2
    const _A64VMInfo(0, 8, 3), // loadInsertF64
  ];

  static _A64VMInfo _vm(UniOpVV cvt, int memSize) =>
      _A64VMInfo(cvt.index, memSize, 0);

  /// `opcode_info_2mv` (unicompiler_a64.cpp), one entry per [UniOpMV] value
  /// (the narrowing stores are commented out in upstream and absent in the
  /// port's enum).
  static const List<_A64VMInfo> _opcodeInfo2mv = [
    _A64VMInfo(0, 1, 0), // store8
    _A64VMInfo(0, 2, 1), // store16U16
    _A64VMInfo(0, 4, 2), // store32U32
    _A64VMInfo(0, 4, 2), // store32F32
    _A64VMInfo(0, 8, 2), // store64U32
    _A64VMInfo(0, 8, 3), // store64U64
    _A64VMInfo(0, 8, 2), // store64F32
    _A64VMInfo(0, 8, 3), // store64F64
    _A64VMInfo(0, 16, 2), // store128U32
    _A64VMInfo(0, 16, 3), // store128U64
    _A64VMInfo(0, 16, 2), // store128F32
    _A64VMInfo(0, 16, 3), // store128F64
    _A64VMInfo(0, 32, 2), // store256U32
    _A64VMInfo(0, 32, 3), // store256U64
    _A64VMInfo(0, 32, 2), // store256F32
    _A64VMInfo(0, 32, 3), // store256F64
    _A64VMInfo(0, 64, 2), // store512U32
    _A64VMInfo(0, 64, 3), // store512U64
    _A64VMInfo(0, 64, 2), // store512F32
    _A64VMInfo(0, 64, 3), // store512F64
    _A64VMInfo(0, 0, 2), // storeNU32
    _A64VMInfo(0, 0, 3), // storeNU64
    _A64VMInfo(0, 0, 2), // storeNF32
    _A64VMInfo(0, 0, 3), // storeNF64
    _A64VMInfo(0, 2, 1), // storeExtractU16
    _A64VMInfo(0, 4, 2), // storeExtractU32
    _A64VMInfo(0, 8, 3), // storeExtractU64
  ];

  // ============================================================================
  // [Vector Instructions - Utility Functions]
  // ============================================================================

  /// `float_mode_mem_size_table`.
  static const _floatModeMemSizeTable = [0, 4, 8, 0, 0];

  static const _fullLayouts = [
    A64Layout.b16,
    A64Layout.h8,
    A64Layout.s4,
    A64Layout.d2
  ];
  static const _loLayouts = [
    A64Layout.b8,
    A64Layout.h4,
    A64Layout.s2,
    A64Layout.d1
  ];

  void _a64(int instId, List<Operand> ops) => cc.inst(instId, ops);

  /// [reg] as an [A64Vec] (keeps its size, arrangement and element).
  static A64Vec _vecOf(Operand reg) {
    if (reg is A64Vec) return reg;
    if (reg is BaseReg && reg.isVec) return A64Vec(reg.id, reg.size * 8);
    throw ArgumentError('Expected a vector register, got $reg');
  }

  /// `Vec::clone_as(ref)`: register [reg] with the signature of [ref].
  static A64Vec _cloneAs(Operand reg, A64Vec ref) => A64Vec((reg as BaseReg).id,
      ref.sizeBits, ref.layout, ref.elementType, ref.elementIndex);

  /// `is_same_vec()`.
  static bool _isSameVec(BaseReg a, Operand b) =>
      b is BaseReg && b.isVec && a.id == b.id;

  /// `vec_set_vec_type()`: the scalar register of element size [sz] (0..3,
  /// 4 = 128 bits).
  static A64Vec _vecSetVecType(Operand vec, int sz) =>
      A64Vec((vec as BaseReg).id, 8 << sz);

  /// `vec_set_type()`: [vec] with element type [sz] (`.16b`, `.8h`, ... for
  /// a 128-bit register, `.8b`, `.4h`, ... for a 64-bit one).
  static A64Vec _vecSetType(Operand vec, int sz) {
    final v = _vecOf(vec);
    if (v.sizeBits == 64) return A64Vec(v.id, 64, _loLayouts[sz]);
    return A64Vec(v.id, 128, _fullLayouts[sz]);
  }

  /// `vec_set_type_and_index()`: element [idx] of size [sz] (`v.s(idx)`).
  static A64Vec _vecSetTypeAndIndex(Operand vec, int sz, int idx) =>
      A64Vec((vec as BaseReg).id, 128).at(sz + 1, idx);

  /// Element [index] of [reg] (upstream `v.b(i)`, `h(i)`, `s(i)`, `d(i)`);
  /// [el] is the element size log2 (0 = B ... 3 = D).
  static A64Vec _vElem(BaseReg reg, int el, int index) =>
      A64Vec(reg.id, 128).at(el + 1, index);

  /// `v.b16()`, `v.h8()`, `v.s4()`, `v.d2()` ([lo]: `b8()`...`d1()`).
  static A64Vec _vArr(BaseReg reg, int el, {bool lo = false}) =>
      A64Vec(reg.id, lo ? 64 : 128, (lo ? _loLayouts : _fullLayouts)[el]);

  /// `Mem::add_offset_lo32()` of the forms an [A64Mem] can hold.
  static A64Mem _memAddOffset(A64Mem m, int offset) {
    if (offset == 0) return m;
    if (m.label != null) return A64Mem.label(m.label!, m.offset + offset);
    if (m.index != null) {
      throw UnsupportedError('UniCompiler A64: [base, index] + offset');
    }
    if (m.isPreIndex) return A64Mem.preIndex(m.base!, m.offset + offset);
    if (m.isPostIndex) return A64Mem.postIndex(m.base!, m.offset + offset);
    return A64Mem.baseOffset(m.base!, m.offset + offset, size: m.size);
  }

  static bool _memHasOffset(A64Mem m) => m.offset != 0;

  /// `vec_load_mem()`: loads [memSize] bytes; a shifted index must match
  /// the access size, other shifts are applied to the address first.
  void _vecLoadMemA64(Operand dst_, A64Mem src, int memSize) {
    final dst = dst_ as BaseReg;
    if (src.index != null && src.shift != 0) {
      // AArch64 limitation: index shift can be the same size as the size of
      // the read operation, so H << 1, S << 2, etc... Other shift values are
      // not supported at the architectural level, so we have to precalculate
      // the address.
      final shift = src.shift;
      if (memSize != (1 << shift) || _memHasOffset(src)) {
        final base = src.base!;
        final index = src.index!;
        final shiftOp = A64ShiftOp(A64Shift.lsl, shift);
        if (src.isPreIndex) {
          _a64(A64InstId.kAdd, [base, base, index, shiftOp]);
          src = A64Mem.baseOffset(base, src.offset);
        } else {
          final tmp = (this as UniCompiler).newGpz('@mem_addr') as A64Gp;
          _a64(A64InstId.kAdd, [tmp, base, index, shiftOp]);
          src = A64Mem.baseOffset(tmp, src.offset);
        }
      }
    }

    switch (memSize) {
      case 1:
      case 2:
      case 4:
      case 8:
      case 16:
        _a64(A64InstId.kLdr, [A64Vec(dst.id, memSize * 8), src]);
      default:
        throw StateError('vec_load_mem: invalid size $memSize');
    }
  }

  /// `vec_from_mem()`.
  A64Vec _vecFromMemA64(A64Mem op, A64Vec ref, [int memSize = 0]) {
    final vec = newVecWithWidth(VecWidth.k128, '@tmp');
    if (memSize == 0) memSize = ref.size;
    _vecLoadMemA64(vec, op, memSize);
    return _cloneAs(vec, ref);
  }

  /// `as_vec(uc, op, ref, mem_size)`.
  A64Vec _asVec(Operand op, A64Vec ref, [int memSize = 0]) {
    if (op is BaseReg && op.isVec) return _cloneAs(op, ref);
    return _vecFromMemA64(op as A64Mem, ref, memSize);
  }

  /// `as_vec(uc, op, ref, FloatMode)`.
  A64Vec _asVecFm(Operand op, A64Vec ref, int fm) {
    if (op is BaseReg && op.isVec) return _cloneAs(op, ref);
    return _vecFromMemA64(op as A64Mem, ref, _floatModeMemSizeTable[fm]);
  }

  /// `vec_mov()`.
  A64Vec _vecMovA64(Operand dst_, Operand src_) {
    final dst = _vecSetType(dst_, 0);

    if (src_ is BaseReg && src_.isVec) {
      if (dst.id != src_.id) {
        final src = _vecSetType(src_, 0);
        _a64(A64InstId.kMov, [dst, src]);
      }
      return dst;
    }

    if (src_ is A64Mem) {
      _vecLoadMemA64(dst, src_, dst.size);
      return dst;
    }

    throw ArgumentError('vec_mov: invalid source $src_');
  }

  /// `vec_neg()`: bitwise NOT of the scalar/vector value.
  void _vecNegA64(A64Vec dst, A64Vec src, int fm) {
    if (fm == kFmF32S) {
      // Deviation from upstream, which emits `mvn s0, s0` (`mvn_(dst.s(),
      // src.s())`): MVN has no 32-bit form and running upstream reports
      // InvalidInstruction (tool/upstream_ujit, cmpNeF32S/cmpUnordF32S). The
      // port inverts the low 64 bits, like the F64S form.
      _a64(A64InstId.kMvn, [_vArr(dst, 0, lo: true), _vArr(src, 0, lo: true)]);
    } else if (fm == kFmF64S) {
      _a64(A64InstId.kMvn, [_vecSetVecType(dst, 3), _vecSetVecType(src, 3)]);
    } else {
      _a64(A64InstId.kMvn, [A64Vec(dst.id, 128), A64Vec(src.id, 128)]);
    }
  }

  /// `new_similar_reg(dst, name)` for a vector register.
  A64Vec _newSimilarVecA64(A64Vec ref, String name) =>
      _cloneAs(newVecWithWidth(VecWidth.k128, name), ref);

  /// `simd_vec_zero(similar_to)`.
  A64Vec _simdVecZeroA64() => _vecOf((this as UniCompiler)
      .simdVecConst(VecConstTable.p_0000000000000000, Bcst.k32, VecWidth.k128));

  /// `simd_vec_const(c, bcst, similar_to)`.
  A64Vec _simdVecConstA64(VecConst c, Bcst bcst) =>
      _vecOf((this as UniCompiler).simdVecConst(c, bcst, VecWidth.k128));

  /// Constants created by `simd_const_16b()` (`_vec_consts_ex`), keyed by
  /// function: the port's UniCompiler can emit several functions, so a
  /// constant register is only reused within the function that loaded it.
  final List<(FuncNode?, Uint8List, int)> _vecConstsExA64 = [];

  /// `simd_const_16b()`: a 16-byte constant from the function's local
  /// constant pool, loaded at the function hook.
  A64Vec _simdConst16bA64(Uint8List data16) {
    final func = cc.func;
    for (final (f, data, virtRegId) in _vecConstsExA64) {
      if (identical(f, func) && _sameBytes(data, data16)) {
        return A64Vec(virtRegId, 128);
      }
    }

    final vec = newVecWithWidth(VecWidth.k128, 'const');
    _vecConstsExA64.add((func, Uint8List.fromList(data16), vec.id));

    final (label, offset) = cc.newConstData(ConstPoolScope.local, data16);
    final mem = A64Mem.label(label, offset);
    _injectA64(
        () => _emitVMA64(UniOpVM.loadNU32, vec, mem, Alignment.natural, 0));
    return _vecOf(vec);
  }

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// `ScopedInjector(cc, &_func_init_hook)`: runs [body] at the function
  /// hook and advances the hook past the injected code.
  void _injectA64(void Function() body) {
    final hook = _funcInitHook;
    if (hook == null) {
      body();
      return;
    }
    final prev = cc.cursor;
    final hookWasCursor = identical(prev, hook);
    cc.setCursor(hook);
    body();
    _funcInitHook = cc.cursor;
    if (!hookWasCursor) cc.setCursor(prev);
  }

  /// `v_load_iany()` (unicompiler.h).
  void _vLoadIanyA64(A64Vec dst, A64Mem src, int nBytes) {
    final op = switch (nBytes) {
      1 => UniOpVM.load8,
      2 => UniOpVM.load16U16,
      4 => UniOpVM.load32U32,
      8 => UniOpVM.load64U32,
      16 => UniOpVM.load128U32,
      _ => throw StateError('v_load_iany: invalid size $nBytes'),
    };
    _emitVMA64(op, dst, src, Alignment.byte1, 0);
  }

  // ============================================================================
  // [Vector Instructions - Emit 2V]
  // ============================================================================

  /// Port of `UniCompiler::emit_2v()` (unicompiler_a64.cpp).
  void _emit2vA64(UniOpVV op, Operand dst_, Operand src_) {
    var dst = _vecOf(dst_);
    final opInfo = kA64OpcodeInfo2v[op.index];
    var instId = opInfo.instId;

    switch (op) {
      case UniOpVV.mov:
        if (src_ is BaseReg && src_.isVec) {
          final src = _vecOf(src_);
          if (dst.size < 16 || src.size < 16) {
            _a64(A64InstId.kMov, [dst.b8, src.b8]);
          } else {
            _a64(A64InstId.kMov, [dst.b16, src.b16]);
          }
          return;
        }
        _vecMovA64(dst, src_);
        return;

      case UniOpVV.movU64:
        dst = dst.d;
        final src = _asVec(src_, dst);
        _a64(A64InstId.kMov, [dst.b8, src.b8]);
        return;

      case UniOpVV.broadcastU8Z:
      case UniOpVV.broadcastU16Z:
      case UniOpVV.broadcastU8:
      case UniOpVV.broadcastU16:
      case UniOpVV.broadcastU32:
      case UniOpVV.broadcastF32:
      case UniOpVV.broadcastU64:
      case UniOpVV.broadcastF64:
        final elementSize = opInfo.dstElement;
        dst = _vecSetType(dst, elementSize);

        var src = src_;
        if (src is A64Mem) {
          // NOTE: ld1r instruction is pretty limited - it offers only
          // `[base]` or `[base + offset|index]@` (post-index) addressing.
          // This means that it's sometimes just better to emit a regular load
          // folowed by dup than to actually use ld1r.
          if (src.index == null && !_memHasOffset(src)) {
            _a64(A64InstId.kLd1r, [dst, src]);
            return;
          }
          _vLoadIanyA64(dst, src, 1 << opInfo.srcElement);
          src = dst;
        }

        if (src is BaseReg && src.isVec) {
          _a64(A64InstId.kDup, [dst, _vecSetTypeAndIndex(src, elementSize, 0)]);
          return;
        } else if (src is BaseReg && src.isGp) {
          _a64(
              A64InstId.kDup, [dst, A64Gp(src.id, elementSize <= 2 ? 32 : 64)]);
          return;
        }
        throw ArgumentError('emit_2v($op): invalid source $src_');

      case UniOpVV.broadcastV128U32:
      case UniOpVV.broadcastV128U64:
      case UniOpVV.broadcastV128F32:
      case UniOpVV.broadcastV128F64:
        // 128-bit broadcast is an alias of mov as we have only 128-bit
        // vectors...
        _emit2vA64(UniOpVV.mov, dst, src_);
        return;

      case UniOpVV.broadcastV256U32:
      case UniOpVV.broadcastV256U64:
      case UniOpVV.broadcastV256F32:
      case UniOpVV.broadcastV256F64:
        // Unsupported as NEON has only 128-bit vectors.
        throw UnsupportedError(
            'UniCompiler A64: $op (NEON has only 128-bit vectors)');

      case UniOpVV.absI8:
      case UniOpVV.absI16:
      case UniOpVV.absI32:
      case UniOpVV.absI64:
      case UniOpVV.notU32:
      case UniOpVV.notU64:
      case UniOpVV.notF32:
      case UniOpVV.notF64:
        var src = _asVec(src_, dst);
        dst = _vecSetType(dst, opInfo.dstElement);
        src = _vecSetType(src, opInfo.srcElement);
        _a64(instId, [dst, src]);
        return;

      case UniOpVV.cvtI8ToI32:
      case UniOpVV.cvtU8ToU32:
        final src = _asVec(src_, dst);
        _a64(instId, [dst.h8, src.b8, Imm(0)]);
        _a64(instId, [dst.s4, dst.h4, Imm(0)]);
        return;

      case UniOpVV.cvtI8LoToI16:
      case UniOpVV.cvtI8HiToI16:
      case UniOpVV.cvtU8LoToU16:
      case UniOpVV.cvtU8HiToU16:
      case UniOpVV.cvtI16LoToI32:
      case UniOpVV.cvtI16HiToI32:
      case UniOpVV.cvtU16LoToU32:
      case UniOpVV.cvtU16HiToU32:
      case UniOpVV.cvtI32LoToI64:
      case UniOpVV.cvtI32HiToI64:
      case UniOpVV.cvtU32LoToU64:
      case UniOpVV.cvtU32HiToU64:
        dst = _vecSetType(dst, opInfo.dstElement);

        A64Vec src;
        if (opInfo.srcPart == kPartLo) {
          src = _asVec(src_, dst, 8);
          src = A64Vec(src.id, 64);
        } else if (src_ is BaseReg && src_.isVec) {
          src = _vecOf(src_);
        } else {
          final m = _memAddOffset(src_ as A64Mem, 8);
          src = _vecFromMemA64(m, dst, 8);
          src = A64Vec(src.id, 64);

          // Since we have loaded from memory, we want to use the low-part
          // variant of the instruction.
          instId = kA64OpcodeInfo2v[op.index - 1].instId;
        }

        src = _vecSetType(src, opInfo.srcElement);
        _a64(instId, [dst, src, Imm(0)]);
        return;

      case UniOpVV.rcpF32:
      case UniOpVV.rcpF64:
        // Intrinsic.
        var one = _simdVecConstA64(
            opInfo.srcElement == 2 ? VecConstTable.f32_1 : VecConstTable.f64_1,
            Bcst.kNA);
        var src = _asVec(src_, dst);

        dst = _vecSetType(dst, opInfo.dstElement);
        one = _vecSetType(one, opInfo.dstElement);
        src = _vecSetType(src, opInfo.dstElement);

        _a64(A64InstId.kFdiv, [dst, one, src]);
        return;

      case UniOpVV.absF32S:
      case UniOpVV.negF32S:
      case UniOpVV.truncF32S:
      case UniOpVV.floorF32S:
      case UniOpVV.ceilF32S:
      case UniOpVV.roundEvenF32S:
      case UniOpVV.roundHalfAwayF32S:
      case UniOpVV.sqrtF32S:
        dst = A64Vec(dst.id, 32);
        final src = _asVec(src_, dst);
        _a64(instId, [dst, src]);
        return;

      case UniOpVV.absF64S:
      case UniOpVV.negF64S:
      case UniOpVV.truncF64S:
      case UniOpVV.floorF64S:
      case UniOpVV.ceilF64S:
      case UniOpVV.roundEvenF64S:
      case UniOpVV.roundHalfAwayF64S:
      case UniOpVV.sqrtF64S:
        dst = A64Vec(dst.id, 64);
        final src = _asVec(src_, dst);
        _a64(instId, [dst, src]);
        return;

      case UniOpVV.roundHalfUpF32S:
      case UniOpVV.roundHalfUpF64S:
      case UniOpVV.roundHalfUpF32:
      case UniOpVV.roundHalfUpF64:
        // Intrinsic.
        var one = _simdVecConstA64(
            opInfo.srcElement == 2
                ? VecConstTable.f32_0_5_minus_1ulp
                : VecConstTable.f64_0_5_minus_1ulp,
            Bcst.kNA);
        var src = _asVec(src_, dst);

        if (op == UniOpVV.roundHalfUpF32S) {
          dst = A64Vec(dst.id, 32);
          src = A64Vec(src.id, 32);
          one = A64Vec(one.id, 32);
        } else if (op == UniOpVV.roundHalfUpF64S) {
          dst = A64Vec(dst.id, 64);
          src = A64Vec(src.id, 64);
          one = A64Vec(one.id, 64);
        } else {
          dst = _vecSetType(dst, opInfo.dstElement);
          one = _vecSetType(one, opInfo.srcElement);
          src = _vecSetType(src, opInfo.srcElement);
        }

        _a64(A64InstId.kFadd, [dst, src, one]);
        _a64(A64InstId.kFrintm, [dst, dst]);
        return;

      case UniOpVV.absF32:
      case UniOpVV.absF64:
      case UniOpVV.negF32:
      case UniOpVV.negF64:
      case UniOpVV.truncF32:
      case UniOpVV.truncF64:
      case UniOpVV.floorF32:
      case UniOpVV.floorF64:
      case UniOpVV.ceilF32:
      case UniOpVV.ceilF64:
      case UniOpVV.roundEvenF32:
      case UniOpVV.roundEvenF64:
      case UniOpVV.roundHalfAwayF32:
      case UniOpVV.roundHalfAwayF64:
      case UniOpVV.sqrtF32:
      case UniOpVV.sqrtF64:
      case UniOpVV.cvtI32ToF32:
      case UniOpVV.cvtRoundF32ToI32:
      case UniOpVV.cvtTruncF32ToI32:
        var src = _asVec(src_, dst);
        dst = _vecSetType(dst, opInfo.dstElement);
        src = _vecSetType(src, opInfo.srcElement);
        _a64(instId, [dst, src]);
        return;

      case UniOpVV.cvtF32ToF64S:
      case UniOpVV.cvtF64ToF32S:
        var src = _asVec(src_, dst);
        dst = _vecSetVecType(dst, opInfo.dstElement);
        src = _vecSetVecType(src, opInfo.srcElement);
        _a64(A64InstId.kFcvt, [dst, src]);
        return;

      case UniOpVV.cvtF32HiToF64:
      case UniOpVV.cvtF32LoToF64:
        if (op == UniOpVV.cvtF32HiToF64 && src_ is A64Mem) {
          var src = A64Vec(_asVec(_memAddOffset(src_, 8), dst, 8).id, 64);
          dst = _vecSetType(dst, opInfo.dstElement);
          src = _vecSetType(src, opInfo.srcElement);
          _a64(kA64OpcodeInfo2v[op.index - 1].instId, [dst, src]);
          return;
        }

        var src = _asVec(src_, dst, 8);
        if (opInfo.srcPart == kPartLo) src = A64Vec(src.id, 64);
        dst = _vecSetType(dst, opInfo.dstElement);
        src = _vecSetType(src, opInfo.srcElement);
        _a64(instId, [dst, src]);
        return;

      case UniOpVV.cvtI32HiToF64:
      case UniOpVV.cvtI32LoToF64:
        if (op == UniOpVV.cvtI32HiToF64 && src_ is A64Mem) {
          var src = A64Vec(_asVec(_memAddOffset(src_, 8), dst, 8).id, 64);
          dst = _vecSetType(dst, opInfo.dstElement);
          src = _vecSetType(src, opInfo.srcElement);
          _a64(kA64OpcodeInfo2v[op.index - 1].instId, [dst, src, Imm(0)]);
          _a64(A64InstId.kScvtf, [dst.d2, dst.d2]);
          return;
        }

        var src = _asVec(src_, dst, 8);
        if (opInfo.srcPart == kPartLo) src = A64Vec(src.id, 64);
        dst = _vecSetType(dst, opInfo.dstElement);
        src = _vecSetType(src, opInfo.srcElement);
        _a64(instId, [dst, src, Imm(0)]);
        _a64(A64InstId.kScvtf, [dst.d2, dst.d2]);
        return;

      case UniOpVV.cvtF64ToF32Lo:
      case UniOpVV.cvtF64ToF32Hi:
        dst = dst.q;
        var src = _asVec(src_, dst);
        if (opInfo.dstPart == kPartLo) dst = dst.d;
        dst = _vecSetType(dst, opInfo.dstElement);
        src = _vecSetType(src, opInfo.srcElement);
        _a64(instId, [dst, src]);
        return;

      case UniOpVV.cvtTruncF64ToI32Lo:
      case UniOpVV.cvtRoundF64ToI32Lo:
      case UniOpVV.cvtTruncF64ToI32Hi:
      case UniOpVV.cvtRoundF64ToI32Hi:
        dst = dst.q;
        final src = _asVec(src_, dst);
        final tmp = _newSimilarVecA64(dst, '@tmp');

        _a64(instId, [tmp.d2, src.d2]);

        if (opInfo.dstPart == kPartLo) {
          _a64(A64InstId.kSqxtn, [dst.s2, tmp.d2]);
        } else {
          _a64(A64InstId.kSqxtn2, [dst.s4, tmp.d2]);
        }
        return;
    }
  }

  // ============================================================================
  // [Vector Instructions - Emit 2VS]
  // ============================================================================

  /// Port of `emit_2vs()` (ujit/unicompiler_a64.cpp): moves between GP and
  /// vector registers, element insertion/extraction and int/float
  /// conversions ([UniOpVR]).
  void _emit2vsA64(UniOpVR op, Operand dst_, Operand src_, int idx) {
    final opInfo = kA64OpcodeInfo2vs[op.index];
    bool isGp(Operand o) => o is BaseReg && o.isGp;
    bool isVec(Operand o) => o is BaseReg && o.isVec;

    switch (op) {
      case UniOpVR.mov:
        if (isGp(dst_) && isVec(src_)) {
          final d = dst_ as BaseReg;
          if (d.size == 4) {
            _a64(A64InstId.kMov, [dst_, _vElem(src_ as BaseReg, 2, 0)]);
          } else {
            _a64(A64InstId.kMov, [dst_, _vElem(src_ as BaseReg, 3, 0)]);
          }
          return;
        }
        if (isVec(dst_) && isGp(src_)) {
          if ((src_ as BaseReg).size == 4) {
            _a64(A64InstId.kFmov, [_vecSetVecType(dst_, 2), src_]);
          } else {
            _a64(A64InstId.kFmov, [_vecSetVecType(dst_, 3), src_]);
          }
          return;
        }
        throw ArgumentError(
            'emit_2vs(mov): expected a GP and a vector register');

      case UniOpVR.movU32:
      case UniOpVR.movU64:
        if (isGp(dst_) && isVec(src_)) {
          if (op == UniOpVR.movU32) {
            _a64(A64InstId.kMov, [
              A64Gp((dst_ as BaseReg).id, 32),
              _vElem(src_ as BaseReg, 2, 0)
            ]);
          } else {
            _a64(A64InstId.kMov, [
              A64Gp((dst_ as BaseReg).id, 64),
              _vElem(src_ as BaseReg, 3, 0)
            ]);
          }
          return;
        }
        if (isVec(dst_) && isGp(src_)) {
          if (op == UniOpVR.movU32) {
            _a64(A64InstId.kFmov,
                [_vecSetVecType(dst_, 2), A64Gp((src_ as BaseReg).id, 32)]);
          } else {
            _a64(A64InstId.kFmov,
                [_vecSetVecType(dst_, 3), A64Gp((src_ as BaseReg).id, 64)]);
          }
          return;
        }
        throw ArgumentError(
            'emit_2vs($op): expected a GP and a vector register');

      case UniOpVR.insertU8:
      case UniOpVR.insertU16:
      case UniOpVR.insertU32:
      case UniOpVR.insertU64:
        final dst = _vecSetTypeAndIndex(dst_, opInfo.dstElement, idx);
        final src =
            A64Gp((src_ as BaseReg).id, op == UniOpVR.insertU64 ? 64 : 32);
        _a64(A64InstId.kMov, [dst, src]);
        return;

      case UniOpVR.extractU8:
      case UniOpVR.extractU16:
      case UniOpVR.extractU32:
      case UniOpVR.extractU64:
        final dst =
            A64Gp((dst_ as BaseReg).id, op == UniOpVR.extractU64 ? 64 : 32);
        final src = _vecSetTypeAndIndex(src_, opInfo.dstElement, idx);
        _a64(A64InstId.kMov, [dst, src]);
        return;

      case UniOpVR.cvtIntToF32:
      case UniOpVR.cvtIntToF64:
        final dst = _vecSetVecType(dst_, opInfo.dstElement);
        _a64(A64InstId.kScvtf, [dst, src_]);
        return;

      case UniOpVR.cvtTruncF32ToInt:
      case UniOpVR.cvtRoundF32ToInt:
      case UniOpVR.cvtTruncF64ToInt:
      case UniOpVR.cvtRoundF64ToInt:
        final src = _vecSetVecType(src_, opInfo.srcElement);
        _a64(opInfo.instId, [dst_, src]);
        return;
    }
  }

  // ============================================================================
  // [Vector Instructions - Emit 2VM / MV]
  // ============================================================================

  /// Port of `UniCompiler::emit_vm()` (unicompiler_a64.cpp).
  void _emitVMA64(
      UniOpVM op, BaseReg dst_, A64Mem src, Alignment alignment, int idx) {
    var dst = _vecOf(dst_);
    final opInfo = _opcodeInfo2vm[op.index];

    switch (op) {
      case UniOpVM.load8:
      case UniOpVM.load16U16:
      case UniOpVM.load32U32:
      case UniOpVM.load32F32:
      case UniOpVM.load64U32:
      case UniOpVM.load64U64:
      case UniOpVM.load64F32:
      case UniOpVM.load64F64:
      case UniOpVM.load128U32:
      case UniOpVM.load128U64:
      case UniOpVM.load128F32:
      case UniOpVM.load128F64:
        _vecLoadMemA64(dst, src, opInfo.memSize);
        return;

      case UniOpVM.loadNU32:
      case UniOpVM.loadNU64:
      case UniOpVM.loadNF32:
      case UniOpVM.loadNF64:
        _vecLoadMemA64(dst.q, src, 16);
        return;

      case UniOpVM.loadCvtNU8ToU64:
      case UniOpVM.loadCvt16U8ToU64:
        // Deviation from upstream, which emits `ldrh tmp, [src]`, `mov
        // dst.b(), tmp`, `lsr tmp, tmp, 8`, `mov dst.b(8), tmp`: `mov b0, w0`
        // is not an instruction (running upstream reports InvalidInstruction,
        // tool/upstream_ujit) and the other bytes of `dst` are never
        // cleared. The port loads the two bytes and zero-extends them with
        // the widening conversions the other kLoadCvt* operations use.
        _vecLoadMemA64(dst, src, 2);
        _emit2vA64(UniOpVV.cvtU8LoToU16, dst, dst);
        _emit2vA64(UniOpVV.cvtU16LoToU32, dst, dst);
        _emit2vA64(UniOpVV.cvtU32LoToU64, dst, dst);
        return;

      case UniOpVM.loadCvt32I8ToI16:
      case UniOpVM.loadCvt32U8ToU16:
      case UniOpVM.loadCvt32I8ToI32:
      case UniOpVM.loadCvt32U8ToU32:
      case UniOpVM.loadCvt32I16ToI32:
      case UniOpVM.loadCvt32U16ToU32:
      case UniOpVM.loadCvt32I32ToI64:
      case UniOpVM.loadCvt32U32ToU64:
      case UniOpVM.loadCvt64I8ToI16:
      case UniOpVM.loadCvt64U8ToU16:
      case UniOpVM.loadCvt64I16ToI32:
      case UniOpVM.loadCvt64U16ToU32:
      case UniOpVM.loadCvt64I32ToI64:
      case UniOpVM.loadCvt64U32ToU64:
        _vecLoadMemA64(dst, src, opInfo.memSize);
        _emit2vA64(UniOpVV.values[opInfo.cvtOp], dst, dst);
        return;

      case UniOpVM.loadCvtNI8ToI16:
      case UniOpVM.loadCvtNI8ToI32:
      case UniOpVM.loadCvtNU8ToU16:
      case UniOpVM.loadCvtNU8ToU32:
      case UniOpVM.loadCvtNI16ToI32:
      case UniOpVM.loadCvtNU16ToU32:
      case UniOpVM.loadCvtNI32ToI64:
      case UniOpVM.loadCvtNU32ToU64:
        _vecLoadMemA64(dst, src, dst.size ~/ 2);
        _emit2vA64(UniOpVV.values[opInfo.cvtOp], dst, dst);
        return;

      case UniOpVM.loadInsertU8:
      case UniOpVM.loadInsertU16:
      case UniOpVM.loadInsertU32:
      case UniOpVM.loadInsertF32:
      case UniOpVM.loadInsertU64:
      case UniOpVM.loadInsertF32x2:
      case UniOpVM.loadInsertF64:
        if (src.index == null && !_memHasOffset(src)) {
          dst = _vecSetTypeAndIndex(dst, opInfo.element, idx);
          _a64(A64InstId.kLd1, [dst, src]);
        } else {
          var tmp = _newSimilarVecA64(dst, '@tmp');
          _vLoadIanyA64(tmp, src, opInfo.memSize);

          dst = _vecSetTypeAndIndex(dst, opInfo.element, idx);
          tmp = _vecSetTypeAndIndex(tmp, opInfo.element, 0);
          _a64(A64InstId.kMov, [dst, tmp]);
        }
        return;

      default:
        // Unsupported as NEON has only 128-bit vectors.
        throw UnsupportedError(
            'UniCompiler A64: $op (NEON has only 128-bit vectors)');
    }
  }

  /// Port of `UniCompiler::emit_vm(op, OpArray dst, ...)`
  /// (unicompiler_a64.cpp): consecutive registers are loaded in pairs.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _emitVMArrayA64(
      UniOpVM op, OpArray dst_, A64Mem src, Alignment alignment, int idx) {
    var i = 0;
    final n = dst_.size;
    if (n == 0) return;

    final opInfo = _opcodeInfo2vm[op.index];
    final overriddenMemSize = opInfo.memSize;
    var memSize =
        overriddenMemSize != 0 ? overriddenMemSize : (dst_[0] as BaseReg).size;

    if (op.index <= UniOpVM.loadNF64.index &&
        src.index == null &&
        !_memHasOffset(src) &&
        memSize >= 4) {
      while (i + 2 <= n) {
        final dst0 = dst_[i + 0] as BaseReg;
        final dst1 = dst_[i + 1] as BaseReg;
        final bits = memSize == 4
            ? 32
            : memSize == 8
                ? 64
                : 128;
        _a64(A64InstId.kLdp,
            [A64Vec(dst0.id, bits), A64Vec(dst1.id, bits), src]);
        src = _memAddOffset(src, memSize * 2);
        i += 2;
      }
    }

    while (i < n) {
      final dst = dst_[i] as BaseReg;
      memSize = dst.size;
      _emitVMA64(op, dst, src, Alignment.byte1, idx);
      src = _memAddOffset(src, memSize);
      i++;
    }
  }

  /// Port of `UniCompiler::emit_mv()` (unicompiler_a64.cpp).
  void _emitMVA64(
      UniOpMV op, A64Mem dst, BaseReg src_, Alignment alignment, int idx) {
    final src = _vecOf(src_);

    switch (op) {
      case UniOpMV.store8:
        _a64(A64InstId.kStr, [src.b, dst]);
        return;

      case UniOpMV.store16U16:
        _a64(A64InstId.kStr, [src.h, dst]);
        return;

      case UniOpMV.store32U32:
      case UniOpMV.store32F32:
        _a64(A64InstId.kStr, [src.s, dst]);
        return;

      case UniOpMV.store64U32:
      case UniOpMV.store64U64:
      case UniOpMV.store64F32:
      case UniOpMV.store64F64:
        _a64(A64InstId.kStr, [src.d, dst]);
        return;

      case UniOpMV.store128U32:
      case UniOpMV.store128U64:
      case UniOpMV.store128F32:
      case UniOpMV.store128F64:
        _a64(A64InstId.kStr, [src.q, dst]);
        return;

      case UniOpMV.storeNU32:
      case UniOpMV.storeNU64:
      case UniOpMV.storeNF32:
      case UniOpMV.storeNF64:
        _a64(A64InstId.kStr, [src, dst]);
        return;

      case UniOpMV.storeExtractU16:
      case UniOpMV.storeExtractU32:
      case UniOpMV.storeExtractU64:
        final el = _opcodeInfo2mv[op.index].element;
        if (idx == 0) {
          _a64(A64InstId.kStr, [A64Vec(src.id, 8 << el), dst]);
        } else if (dst.index == null && !_memHasOffset(dst)) {
          _a64(A64InstId.kSt1, [_vElem(src, el, idx), dst]);
        } else {
          // Deviation from upstream, which emits `st1 src.h(idx), [dst]`
          // for any address: ST1 (single structure) only has `[base]` and
          // post-index addressing, and running upstream with `[p, 16]` or
          // `[p, i]` reports InvalidAddress (tool/upstream_ujit). Like the
          // kLoadInsert* fallback of emit_vm(), the port moves the element
          // to a temporary and stores its low element.
          final tmp = _newSimilarVecA64(src, '@tmp');
          _a64(A64InstId.kMov, [_vElem(tmp, el, 0), _vElem(src, el, idx)]);
          _a64(A64InstId.kStr, [A64Vec(tmp.id, 8 << el), dst]);
        }
        return;

      default:
        // Unsupported as NEON has only 128-bit vectors.
        throw UnsupportedError(
            'UniCompiler A64: $op (NEON has only 128-bit vectors)');
    }
  }

  /// Port of `UniCompiler::emit_mv(op, Mem dst, OpArray src, ...)`
  /// (unicompiler_a64.cpp): consecutive registers are stored in pairs.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _emitMVArrayA64(
      UniOpMV op, A64Mem dst, OpArray src_, Alignment alignment, int idx) {
    var i = 0;
    final n = src_.size;
    if (n == 0) return;

    final opInfo = _opcodeInfo2mv[op.index];
    final overriddenMemSize = opInfo.memSize;
    final memSize =
        overriddenMemSize != 0 ? overriddenMemSize : (src_[0] as BaseReg).size;

    if (op.index <= UniOpMV.storeNF64.index && memSize >= 4) {
      final goodOffset = ((dst.offset & 0xFFFFFFFF) & (memSize - 1)) == 0;

      if (goodOffset) {
        while (i + 2 <= n) {
          final src0 = src_[i + 0] as BaseReg;
          final src1 = src_[i + 1] as BaseReg;
          final bits = memSize == 4
              ? 32
              : memSize == 8
                  ? 64
                  : 128;
          _a64(A64InstId.kStp,
              [A64Vec(src0.id, bits), A64Vec(src1.id, bits), dst]);
          dst = _memAddOffset(dst, memSize * 2);
          i += 2;
        }
      }
    }

    while (i < n) {
      final src = src_[i] as BaseReg;
      _emitMVA64(op, dst, src, Alignment.byte1, idx);
      dst = _memAddOffset(dst, memSize);
      i++;
    }
  }

  // ============================================================================
  // [Vector Instructions - Emit 3V]
  // ============================================================================

  /// `emit_3v_op()`.
  void _emit3vOp(
      int instId,
      A64Vec dst,
      A64Vec src1,
      Operand src2_,
      int floatMode,
      int dstElement,
      int dstPart,
      int srcElement,
      int srcPart,
      int reversed) {
    A64Vec src2;

    switch (floatMode) {
      case kFmF32S:
        dst = dst.s;
        src1 = src1.s;
        src2 = _asVec(src2_, dst, 4);
      case kFmF64S:
        dst = dst.d;
        src1 = src1.d;
        src2 = _asVec(src2_, dst, 8);
      default:
        src2 = _asVec(src2_, dst);

        if (dstPart == kPartLo) dst = dst.d;
        if (srcPart == kPartLo) {
          src1 = src1.d;
          src2 = src2.d;
        }

        dst = _vecSetType(dst, dstElement);
        src1 = _vecSetType(src1, srcElement);
        src2 = _vecSetType(src2, srcElement);
    }

    if (reversed != 0) {
      _a64(instId, [dst, src2, src1]);
    } else {
      _a64(instId, [dst, src1, src2]);
    }
  }

  void _emit3vOpInfo(int instId, A64Vec dst, A64Vec src1, Operand src2_,
          A64UniOpVInfo i, int reversed) =>
      _emit3vOp(instId, dst, src1, src2_, i.floatMode, i.dstElement, i.dstPart,
          i.srcElement, i.srcPart, reversed);

  /// Port of `UniCompiler::emit_3v()` (unicompiler_a64.cpp).
  void _emit3vA64(UniOpVVV op, Operand dst_, Operand src1_, Operand src2_) {
    final dst = _vecOf(dst_);
    var src1 = _cloneAs(src1_, dst);

    if (op.index >= kA64OpcodeInfo3v.length) {
      // kPermute* are declared only for ASMJIT_UJIT_X86 upstream.
      throw UnsupportedError('UniCompiler A64: $op is an X86 operation');
    }
    final opInfo = kA64OpcodeInfo3v[op.index];
    final instId = opInfo.instId;

    if (_isSameVec(src1, src2_)) {
      switch (opInfo.sameVecOp) {
        case kSameZero:
          _a64(A64InstId.kMovi, [dst.b16, Imm(0)]);
          return;
        case kSameOnes:
          _a64(A64InstId.kMovi, [dst.b16, Imm(0xFF)]);
          return;
        case kSameSrc:
          _vecMovA64(dst, src1);
          return;
      }
    }

    switch (op) {
      // dst = a - (floor(a / b) * b).
      case UniOpVVV.modF32S:
      case UniOpVVV.modF64S:
      case UniOpVVV.modF32:
      case UniOpVVV.modF64:
        final src2 = _asVecFm(src2_, dst, opInfo.floatMode);
        final tmp = _newSimilarVecA64(dst, '@tmp1');

        final off = op.index - UniOpVVV.modF32S.index;
        final subOp = UniOpVVV.values[UniOpVVV.subF32S.index + off];
        final mulOp = UniOpVVV.values[UniOpVVV.mulF32S.index + off];
        final divOp = UniOpVVV.values[UniOpVVV.divF32S.index + off];
        final truncOp = UniOpVV.values[UniOpVV.truncF32S.index + off];

        _emit3vA64(divOp, tmp, src1, src2);
        _emit2vA64(truncOp, tmp, tmp);
        _emit3vA64(mulOp, tmp, tmp, src2);
        _emit3vA64(subOp, dst, src1, tmp);
        return;

      case UniOpVVV.mulU64:
        final src2 = _asVec(src2_, dst);
        final tmp1 = _newSimilarVecA64(dst, '@tmp1');
        final tmp2 = _newSimilarVecA64(dst, '@tmp2');
        final tmp3 = _newSimilarVecA64(dst, '@tmp3');

        _a64(A64InstId.kRev64, [tmp1.s4, src1.s4]);
        _a64(A64InstId.kXtn, [tmp2.s2, src1.d2]);
        _a64(A64InstId.kMul, [tmp1.s4, tmp1.s4, src2.s4]);
        _a64(A64InstId.kXtn, [tmp3.s2, src2.d2]);
        _a64(A64InstId.kUaddlp, [tmp1.d2, tmp1.s4]);
        _a64(A64InstId.kShl, [dst.d2, tmp1.d2, Imm(32)]);
        _a64(A64InstId.kUmlal, [dst.d2, tmp2.s2, tmp3.s2]);
        return;

      case UniOpVVV.mulhI16:
        final src2 = _asVec(src2_, dst);
        final tmp = _newSimilarVecA64(dst, '@tmp');

        _a64(A64InstId.kSmull, [tmp.s4, src1.h4, src2.h4]);
        _a64(A64InstId.kSmull2, [dst.s4, src1.h8, src2.h8]);
        _a64(A64InstId.kUzp2, [dst.h8, tmp.h8, dst.h8]);
        return;

      case UniOpVVV.mulhU16:
        final src2 = _asVec(src2_, dst);
        final tmp = _newSimilarVecA64(dst, '@tmp');

        _a64(A64InstId.kUmull, [tmp.s4, src1.h4, src2.h4]);
        _a64(A64InstId.kUmull2, [dst.s4, src1.h8, src2.h8]);
        _a64(A64InstId.kUzp2, [dst.h8, tmp.h8, dst.h8]);
        return;

      case UniOpVVV.mulU64LoU32:
        final src2 = _asVec(src2_, dst);
        final tmp1 = _newSimilarVecA64(dst, '@tmp1');
        final tmp2 = _newSimilarVecA64(dst, '@tmp2');
        var tmp3 = dst;

        if (dst.id == src1.id || dst.id == src2.id) {
          tmp3 = _newSimilarVecA64(dst, '@tmp3');
        }

        _a64(A64InstId.kXtn, [tmp1.s2, src1.d2]);
        _a64(A64InstId.kShl, [tmp3.d2, src2.d2, Imm(32)]);
        _a64(A64InstId.kXtn, [tmp2.s2, src2.d2]);
        _a64(A64InstId.kMul, [dst.s4, tmp3.s4, src1.s4]);
        _a64(A64InstId.kUmlal, [dst.d2, tmp1.s2, tmp2.s2]);
        return;

      case UniOpVVV.mHAddI16I32:
        final src2 = _asVec(src2_, dst);

        final al = _newSimilarVecA64(dst, '@al');
        final ah = _newSimilarVecA64(dst, '@ah');
        final bl = _newSimilarVecA64(dst, '@bl');
        final bh = _newSimilarVecA64(dst, '@bh');

        _a64(A64InstId.kXtn, [al.h4, src1.s4]);
        _a64(A64InstId.kXtn, [bl.h4, src2.s4]);

        _a64(A64InstId.kShrn, [ah.h4, src1.s4, Imm(16)]);
        _a64(A64InstId.kShrn, [bh.h4, src2.s4, Imm(16)]);

        _a64(A64InstId.kSmull, [dst.s4, al.h4, bl.h4]);
        _a64(A64InstId.kSmlal, [dst.s4, ah.h4, bh.h4]);
        return;

      case UniOpVVV.minI64:
      case UniOpVVV.minU64:
      case UniOpVVV.maxI64:
      case UniOpVVV.maxU64:
        var src2 = _asVec(src2_, dst);

        // Min/Max is commutative, so let's make dst only overlap src1.
        if (dst.id == src2.id) {
          final t = src1;
          src1 = src2;
          src2 = t;
        }

        final dstOverlapsSrc = dst.id == src1.id;

        var tmp = dst;
        if (dstOverlapsSrc) {
          tmp = _newSimilarVecA64(dst, '@tmp');
        }

        // Let's emit a nicer sequence for u64 maximum.
        if (op == UniOpVVV.maxU64) {
          _a64(A64InstId.kUqsub, [tmp.d2, src1.d2, src2.d2]);
          _a64(A64InstId.kAdd, [dst.d2, tmp.d2, src2.d2]);
          return;
        }

        _a64(instId, [tmp.d2, src1.d2, src2.d2]);

        if (opInfo.imm != 0) {
          _emit4vA64(UniOpVVVV.blendvU8, dst, src2, src1, tmp);
        } else {
          _emit4vA64(UniOpVVVV.blendvU8, dst, src1, src2, tmp);
        }
        return;

      case UniOpVVV.cmpNeF32S:
      case UniOpVVV.cmpNeF64S:
      case UniOpVVV.cmpNeF32:
      case UniOpVVV.cmpNeF64:
        _emit3vOpInfo(instId, dst, src1, src2_, opInfo, 0);
        _vecNegA64(dst, dst, opInfo.floatMode);
        return;

      case UniOpVVV.cmpOrdF32S:
      case UniOpVVV.cmpOrdF64S:
      case UniOpVVV.cmpOrdF32:
      case UniOpVVV.cmpOrdF64:
      case UniOpVVV.cmpUnordF32S:
      case UniOpVVV.cmpUnordF64S:
      case UniOpVVV.cmpUnordF32:
      case UniOpVVV.cmpUnordF64:
        if (_isSameVec(src1, src2_)) {
          _emit3vOpInfo(A64InstId.kFcmeq, dst, src1, src1, opInfo, 0);
        } else {
          // This takes advantage of the following:
          //
          // When FPCR.AH is 0, the behavior is as follows (ASSUMED):
          //
          //   - Negative zero compares less than positive zero.
          //   - When FPCR.DN is 0, if either element is a NaN, the result is
          //     a quiet NaN.
          //   - When FPCR.DN is 1, if either element is a NaN, the result is
          //     Default NaN.
          //
          // When FPCR.AH is 1, the behavior is as follows (USED FOR X86
          // EMULATION - NOT ASSUMED):
          //
          //   - If both elements are zeros, regardless of the sign of either
          //     zero, the result is the second element.
          //   - If either element is a NaN, regardless of the value of
          //     FPCR.DN, the result is the second element.
          final src2 = _asVecFm(src2_, dst, opInfo.floatMode);
          _emit3vOpInfo(A64InstId.kFmin, dst, src1, src2, opInfo, 0);
          _emit3vOpInfo(A64InstId.kFcmeq, dst, dst, dst, opInfo, 0);
        }

        if (opInfo.imm != 0) _vecNegA64(dst, dst, opInfo.floatMode);
        return;

      case UniOpVVV.hAddF64:
        final tmp = _newSimilarVecA64(dst, '@tmp');
        final src2 = _asVec(src2_, dst);

        if (src1.id == src2.id) {
          _a64(A64InstId.kExt, [tmp.b16, src1.b16, src1.b16, Imm(8)]);
          _a64(A64InstId.kFadd, [dst.d2, src1.d2, tmp.d2]);
        } else {
          _a64(A64InstId.kZip1, [tmp.d2, src1.d2, src2.d2]);
          _a64(A64InstId.kZip2, [dst.d2, src1.d2, src2.d2]);
          _a64(A64InstId.kFadd, [dst.d2, dst.d2, tmp.d2]);
        }
        return;

      case UniOpVVV.combineLoHiU64:
      case UniOpVVV.combineLoHiF64:
        // Intrinsic - dst = {src1.u64[0], src2.64[1]} - combining low part of
        // src1 and high part of src1.
        final src2 = _asVec(src2_, dst);

        // `EXT dst, a, b, #n` -> `dst = b:a >> #n*8`
        _a64(A64InstId.kExt, [
          _vecSetType(dst, 0),
          _vecSetType(src2, 0),
          _vecSetType(src1, 0),
          Imm(8)
        ]);
        return;

      case UniOpVVV.combineHiLoU64:
      case UniOpVVV.combineHiLoF64:
        // Intrinsic - dst = {src1.u64[1], src2.64[0]} - combining high part of
        // src1 and low part of src2.
        final src2 = _asVec(src2_, dst);

        if (_isSameVec(dst, src1)) {
          if (_isSameVec(dst, src2)) return;
          _a64(A64InstId.kMov, [_vElem(dst, 3, 0), _vElem(src2, 3, 0)]);
        } else if (_isSameVec(dst, src2)) {
          _a64(A64InstId.kMov, [_vElem(dst, 3, 1), _vElem(src1, 3, 1)]);
        } else {
          _a64(A64InstId.kMov, [dst.b16, src1.b16]);
          _a64(A64InstId.kMov, [_vElem(dst, 3, 0), _vElem(src2, 3, 0)]);
        }
        return;

      case UniOpVVV.packsI16I8:
      case UniOpVVV.packsI16U8:
      case UniOpVVV.packsI32I16:
      case UniOpVVV.packsI32U16:
        const packLoInst = [
          A64InstId.kSqxtn,
          A64InstId.kSqxtun,
          A64InstId.kSqxtn,
          A64InstId.kSqxtun
        ];
        const packHiInst = [
          A64InstId.kSqxtn2,
          A64InstId.kSqxtun2,
          A64InstId.kSqxtn2,
          A64InstId.kSqxtun2
        ];

        final id = op.index - UniOpVVV.packsI16I8.index;

        var src2 = _asVec(src2_, dst);
        src1 = _vecSetType(src1, opInfo.srcElement);
        src2 = _vecSetType(src2, opInfo.srcElement);

        if (src1.id == src2.id) {
          final dstD = _vecSetType(dst.d, opInfo.dstElement);
          _a64(packLoInst[id], [dstD, src1]);
          _a64(A64InstId.kMov, [_vElem(dst, 3, 1), _vElem(dst, 3, 0)]);
        } else {
          var tmp = dst;
          if (dst.id == src1.id || dst.id == src2.id) {
            tmp = _newSimilarVecA64(dst, '@tmp');
          }

          final tmpD = _vecSetType(tmp.d, opInfo.dstElement);
          tmp = _vecSetType(tmp, opInfo.dstElement);

          _a64(packLoInst[id], [tmpD, src1]);
          _a64(packHiInst[id], [tmp, src2]);

          if (dst.id != tmp.id) {
            _a64(A64InstId.kMov, [dst.b16, tmp.b16]);
          }
        }
        return;

      default:
        if (instId < 0) {
          // An operation without an instruction (upstream emits kIdNone).
          throw UnimplementedError('_emit3vA64: $op');
        }
        _emit3vOpInfo(instId, dst, src1, src2_, opInfo, opInfo.reverse);
        return;
    }
  }

  // ============================================================================
  // [Vector Instructions - Emit 2VI]
  // ============================================================================

  /// Port of `UniCompiler::emit_2vi()` (unicompiler_a64.cpp). Swizzle
  /// immediates are [Swizzle2] / [Swizzle4] values, as in upstream.
  void _emit2viA64(UniOpVVI op, Operand dst_, Operand src_, int imm) {
    var dst = _vecOf(dst_);

    final opInfo = kA64OpcodeInfo2vi[op.index];
    final instId = opInfo.instId;

    switch (op) {
      case UniOpVVI.sllbU128:
      case UniOpVVI.srlbU128:
        if (imm < 0 || imm >= 16) throw ArgumentError('byte shift $imm');

        var src = _asVec(src_, dst);

        // If the shift is used to extract a high 64-bit element and zero the
        // rest of the register.
        if (op == UniOpVVI.srlbU128 && imm == 8) {
          _a64(A64InstId.kDup, [dst.d, _vElem(src, 3, 1)]);
          return;
        }

        // If the shift is used to extract the last 32-bit element and zero
        // the rest of the register.
        if (op == UniOpVVI.srlbU128 && imm == 12) {
          _a64(A64InstId.kDup, [dst.s, _vElem(src, 2, 3)]);
          return;
        }

        // Deviation from upstream, which emits `ext dst, zero, src, #16` for
        // sllbU128 by 0 (running it reports InvalidImmediate).
        if (op == UniOpVVI.sllbU128 && imm == 0) {
          _vecMovA64(dst, src);
          return;
        }

        var zero = _simdVecZeroA64();
        dst = _vecSetType(dst, 0);
        src = _vecSetType(src, 0);
        zero = _vecSetType(zero, 0);

        if (op == UniOpVVI.sllbU128) {
          _a64(A64InstId.kExt, [dst, zero, src, Imm(16 - imm)]);
        } else {
          _a64(A64InstId.kExt, [dst, src, zero, Imm(imm)]);
        }
        return;

      case UniOpVVI.swizzleU16x4:
      case UniOpVVI.swizzleLoU16x4:
      case UniOpVVI.swizzleHiU16x4:
        final src = _asVec(src_, dst);

        final predData = Uint8List.fromList(List.generate(16, (i) => i));

        final d = (imm >> 23) & (0x3 << 1);
        final c = (imm >> 15) & (0x3 << 1);
        final b = (imm >> 7) & (0x3 << 1);
        final a = (imm << 1) & (0x3 << 1);

        if (op != UniOpVVI.swizzleHiU16x4) {
          predData.setAll(0, [a, a + 1, b, b + 1, c, c + 1, d, d + 1]);
        }

        if (op != UniOpVVI.swizzleLoU16x4) {
          predData.setAll(
              8, [a + 8, a + 9, b + 8, b + 9, c + 8, c + 9, d + 8, d + 9]);
        }

        final pred = _simdConst16bA64(predData);
        _a64(A64InstId.kTbl, [dst.b16, src.b16, pred.b16]);
        return;

      case UniOpVVI.swizzleU32x4:
      case UniOpVVI.swizzleF32x4:
        final src = _asVec(src_, dst);
        _emitSwizzle32A64(dst, src, imm);
        return;

      case UniOpVVI.swizzleU64x2:
      case UniOpVVI.swizzleF64x2:
        final src = _asVec(src_, dst);

        // Use `dup` to broadcast one 64-bit elements.
        if (imm == swizzle2(0, 0).value || imm == swizzle2(1, 1).value) {
          final idx = imm & 0x1;
          _a64(A64InstId.kDup, [dst.d2, _vElem(src, 3, idx)]);
          return;
        }

        // Use `ext` to swap two 64-bit elements.
        if (imm == swizzle2(0, 1).value) {
          _a64(A64InstId.kExt, [dst.b16, src.b16, src.b16, Imm(8)]);
          return;
        }

        // NOP...
        if (imm == swizzle2(1, 0).value) {
          _a64(A64InstId.kMov, [dst.b16, src.b16]);
          return;
        }

        throw ArgumentError(
            'invalid Swizzle2 value 0x${imm.toRadixString(16)}');

      case UniOpVVI.swizzleF64x4:
      case UniOpVVI.swizzleU64x4:
      case UniOpVVI.extractV128I32:
      case UniOpVVI.extractV128I64:
      case UniOpVVI.extractV128F32:
      case UniOpVVI.extractV128F64:
      case UniOpVVI.extractV256I32:
      case UniOpVVI.extractV256I64:
      case UniOpVVI.extractV256F32:
      case UniOpVVI.extractV256F64:
        // Unsupported as NEON has only 128-bit vectors.
        throw UnsupportedError(
            'UniCompiler A64: $op (NEON has only 128-bit vectors)');

      default:
        var src = _asVec(src_, dst);

        // Deviation from upstream: USHR/SSHR cannot encode a shift by 0 and
        // upstream reports InvalidImmediate (`ushr v0.4s, v0.4s, 0`) for an
        // op the x86 backend accepts; a shift by 0 is a move.
        if (imm == 0 &&
            op.index >= UniOpVVI.srlU16.index &&
            op.index <= UniOpVVI.sraI64.index) {
          _vecMovA64(dst, src);
          return;
        }

        if (op == UniOpVVI.srlnLoU16 ||
            op == UniOpVVI.srlnLoU32 ||
            op == UniOpVVI.srlnLoU64) {
          // Deviation from upstream, whose opcode_info_2vi marks the source
          // of kSrlnLo* as the low part (the kSrlnRndLo* entries mark the
          // destination): upstream emits `shrn v0.16b, v0.4h, #n` and
          // running it reports InvalidInstruction (tool/upstream_ujit). The
          // port narrows into the low half of the destination, like RSHRN.
          dst = dst.d;
        } else {
          if (opInfo.dstPart == kPartLo) dst = dst.d;
          if (opInfo.srcPart == kPartLo) src = src.d;
        }

        dst = _vecSetType(dst, opInfo.dstElement);
        src = _vecSetType(src, opInfo.srcElement);

        _a64(instId, [dst, src, Imm(imm)]);
        return;
    }
  }

  /// Port of `emit_swizzle32_impl()` (unicompiler_a64.cpp): a 32-bit swizzle
  /// as up to three moves, inserts, DUP, EXT, REV64 or ZIP/UZP/TRN
  /// operations taken from [kA64Swizzle32Data] (TBL when not defined).
  void _emitSwizzle32A64(A64Vec dst, A64Vec src, int imm) {
    if ((imm & 0xFCFCFCFC) != 0) {
      throw ArgumentError('invalid Swizzle4 value 0x${imm.toRadixString(16)}');
    }

    final tableIndex = ((imm & 0x03000000) >> (24 - 6)) |
        ((imm & 0x00030000) >> (16 - 4)) |
        ((imm & 0x00000300) >> (8 - 2)) |
        (imm & 0x00000003);
    final swiz = kA64Swizzle32Data[tableIndex];

    // `Swizzle32Data::is_defined()`.
    if ((swiz & 0xFF) != 0) {
      final opSrc = [src, src];
      A64Vec opDst;

      for (var i = 0; i < 3; i++) {
        final op = (swiz >> (i * 8)) & 0xFF;
        final target = (swiz >> (24 + i * 2)) & 3;

        if (op == 0) break;

        if (target == 0) {
          opDst = dst;
        } else {
          opDst = _newSimilarVecA64(dst, '@tmp');
        }

        switch (op & 0xF) {
          case 1: // kMov
            _vecMovA64(opDst, opSrc[0]);
          case 2: // kIns
            final srcLane = (op >> 4) & 3;
            final dstLane = (op >> 6) & 3;
            _a64(A64InstId.kMov,
                [_vElem(opDst, 2, dstLane), _vElem(opDst, 2, srcLane)]);
          case 3: // kDup
            final idx = (op >> 4) & 3;
            _a64(A64InstId.kDup, [opDst.s4, _vElem(opSrc[0], 2, idx)]);
          case 4: // kExt
            final n = (op >> 2) & (0x3 << 2);
            _a64(A64InstId.kExt,
                [opDst.b16, opSrc[0].b16, opSrc[1].b16, Imm(n)]);
          case 5: // kRev64
            _a64(A64InstId.kRev64, [opDst.s4, opSrc[0].s4]);
          case 7: // kZipUnzip
            const zipUnzipInst = [
              A64InstId.kZip1,
              A64InstId.kZip2,
              A64InstId.kUzp1,
              A64InstId.kUzp2,
              A64InstId.kTrn1,
              A64InstId.kTrn2,
            ];

            final instId = zipUnzipInst[(op >> 4) & 0x7];
            if ((op & (1 << 7)) == 0) {
              _a64(instId, [opDst.s4, opSrc[0].s4, opSrc[1].s4]);
            } else {
              _a64(instId, [opDst.d2, opSrc[0].d2, opSrc[1].d2]);
            }
          default:
            throw StateError(
                'invalid swizzle operation 0x${op.toRadixString(16)}');
        }

        if ((target & 1) != 0) opSrc[0] = opDst;
        if ((target & 2) != 0) opSrc[1] = opDst;
      }
    } else {
      final predData = Uint8List.fromList(List.generate(16, (i) => i));

      final d = (imm >> 22) & (0x3 << 2);
      final c = (imm >> 14) & (0x3 << 2);
      final b = (imm >> 6) & (0x3 << 2);
      final a = (imm << 2) & (0x3 << 2);

      predData.setAll(0, [
        a, a + 1, a + 2, a + 3, //
        b, b + 1, b + 2, b + 3,
        c, c + 1, c + 2, c + 3,
        d, d + 1, d + 2, d + 3,
      ]);

      final pred = _simdConst16bA64(predData);
      _a64(A64InstId.kTbl, [dst.b16, src.b16, pred.b16]);
    }
  }

  // ============================================================================
  // [Vector Instructions - Emit 3VI]
  // ============================================================================

  /// Port of `emit_3vi()` (unicompiler_a64.cpp). Interleaved shuffle
  /// immediates are [Swizzle4] / [Swizzle2] values, as in upstream.
  void _emit3viA64(
      UniOpVVVI op, Operand dst_, Operand src1_, Operand src2_, int imm) {
    var dst = _vecOf(dst_);
    var src1 = _cloneAs(src1_, dst);

    switch (op) {
      case UniOpVVVI.alignrU128:
        if (imm < 0 || imm >= 16) throw ArgumentError('alignr imm $imm');

        if (imm == 0) {
          _vecMovA64(dst, src2_);
          return;
        }

        var src2 = _asVec(src2_, dst);
        dst = _vecSetType(dst, 0);
        src1 = _vecSetType(src1, 0);
        src2 = _vecSetType(src2, 0);
        _a64(A64InstId.kExt, [dst, src2, src1, Imm(imm)]);
        return;

      case UniOpVVVI.interleaveShuffleU32x4:
      case UniOpVVVI.interleaveShuffleF32x4:
        if ((imm & 0xFCFCFCFC) != 0) {
          throw ArgumentError(
              'invalid Swizzle4 value 0x${imm.toRadixString(16)}');
        }

        final src2 = _asVec(src2_, dst);
        _emitInterleavedShuffle32A64(dst, src1, src2, imm);
        return;

      case UniOpVVVI.interleaveShuffleU64x2:
      case UniOpVVVI.interleaveShuffleF64x2:
        if ((imm & 0xFFFCFEFE) != 0) {
          throw ArgumentError(
              'invalid Swizzle2 value 0x${imm.toRadixString(16)}');
        }

        final src2 = _asVec(src2_, dst);

        if (src1.id == src2.id) {
          _emit2viA64(UniOpVVI.swizzleU64x2, dst, src1, imm);
          return;
        }

        if (imm == swizzle2(0, 0).value) {
          _a64(A64InstId.kZip1, [dst.d2, src1.d2, src2.d2]);
        } else if (imm == swizzle2(1, 1).value) {
          _a64(A64InstId.kZip2, [dst.d2, src1.d2, src2.d2]);
        } else if (imm == swizzle2(1, 0).value) {
          _emit3vA64(UniOpVVV.combineHiLoU64, dst, src2, src1);
        } else {
          _emit3vA64(UniOpVVV.combineLoHiU64, dst, src2, src1);
        }
        return;

      case UniOpVVVI.insertV128U32:
      case UniOpVVVI.insertV128F32:
      case UniOpVVVI.insertV128U64:
      case UniOpVVVI.insertV128F64:
      case UniOpVVVI.insertV256U32:
      case UniOpVVVI.insertV256F32:
      case UniOpVVVI.insertV256U64:
      case UniOpVVVI.insertV256F64:
        // Unsupported as NEON has only 128-bit vectors.
        throw UnsupportedError(
            'UniCompiler A64: $op (NEON has only 128-bit vectors)');
    }
  }

  /// Port of `emit_interleaved_shuffle32_impl()` (unicompiler_a64.cpp): the
  /// low two lanes are picked from [src1] and the high two from [src2] by up
  /// to three operations taken from [kA64InterleavedShuffle32Ops] (or the
  /// table that avoids inserting into `src2` when it is the destination).
  void _emitInterleavedShuffle32A64(
      A64Vec dst, A64Vec src1, A64Vec src2, int imm) {
    if (src1.id == src2.id) {
      _emitSwizzle32A64(dst, src1, imm);
      return;
    }

    final tableIndex = ((imm & 0x03000000) >> (24 - 6)) |
        ((imm & 0x00030000) >> (16 - 4)) |
        ((imm & 0x00000300) >> (8 - 2)) |
        (imm & 0x00000003);

    // By default the cost matrix tries to avoid inserting A to DST to
    // minimize the number of instructions in case that `dst == a`, which is
    // common. However, we have a also a table that penalizes inserting B to
    // DST, so select the best version.
    final ops = dst.id != src2.id
        ? kA64InterleavedShuffle32Ops[tableIndex]
        : kA64InterleavedShuffle32OpsDstSameAsB[tableIndex];

    const kOpRev64 = 0, kOpInsS = 1, kOpInsD = 2, kOpPerm = 3, kOpDup = 4;
    int opAt(int i) => (ops >> (i * 11)) & 0x7FF;
    bool isInsOp(int op) => (op >> 8) == kOpInsS || (op >> 8) == kOpInsD;

    final regs = <A64Vec?>[src1, src2, null, null, null];

    final count = 1 + (opAt(1) != 0 ? 1 : 0) + ((ops >> 22) != 0 ? 1 : 0);
    final srcUseMask = [0, 0, 0, 0];
    var dstIndex = count - 1;

    {
      var i = count;
      var allUseMask = 0;

      while (i != 0) {
        i--;
        final op = opAt(i);

        // Calculate masks that follow.
        allUseMask |= 1 << ((op >> 4) & 3);
        allUseMask |= 1 << ((op >> 6) & 3);
        srcUseMask[i] = allUseMask;

        // Calculate the last operation where we need a new destination
        // (inserts insert to the last).
        if (isInsOp(op)) {
          // The last destination would be the previous operation (if not
          // another insert).
          dstIndex = i - 1;
        }
      }
    }

    var opIndex = 2;
    A64Vec? finalDst;

    for (var i = 0; i < count; i++) {
      final op = opAt(i);

      if (i > 0 && !isInsOp(op)) {
        opIndex++;
      }

      A64Vec opDst;
      if (i < dstIndex) {
        if (regs[opIndex] != null) {
          opDst = regs[opIndex]!;
        } else {
          opDst = _newSimilarVecA64(dst, '@shuf_tmp_${opIndex - 2}');
        }
      } else {
        if (finalDst == null) {
          var msk = 0;
          if (dst.id == src1.id) {
            msk = 0x1;
          } else if (dst.id == src2.id) {
            msk = 0x2;
          }

          if ((srcUseMask[i + 1] & msk) != 0) {
            // In this case the destination is in conflict with one of the
            // source registers. We have to create a new virtual register and
            // then move it to the real `dst` to not mess up the shuffle.
            finalDst = _newSimilarVecA64(dst, '@shuf_dst');
          } else {
            // Perfect - the destination is not in conflict with any source
            // register.
            finalDst = dst;
          }
        }
        opDst = finalDst;
      }

      final aIndex = (op >> 4) & 3;
      final bIndex = (op >> 6) & 3;

      switch (op >> 8) {
        case kOpInsS:
          final srcLane = op & 3;
          final dstLane = (op >> 2) & 3;
          _a64(A64InstId.kMov,
              [_vElem(opDst, 2, dstLane), _vElem(regs[aIndex]!, 2, srcLane)]);
        case kOpInsD:
          final srcLane = op & 3;
          final dstLane = (op >> 2) & 3;
          _a64(A64InstId.kMov,
              [_vElem(opDst, 3, dstLane), _vElem(regs[aIndex]!, 3, srcLane)]);
        case kOpPerm:
          const permInst = [
            A64InstId.kZip1,
            A64InstId.kZip2,
            A64InstId.kUzp1,
            A64InstId.kUzp2,
            A64InstId.kTrn1,
            A64InstId.kTrn2,
            A64InstId.kExt,
            A64InstId.kExt,
          ];

          final instId = permInst[op & 7];
          final a = regs[aIndex]!;
          final b = regs[bIndex]!;

          if (instId == A64InstId.kExt) {
            _a64(A64InstId.kExt,
                [opDst.b16, a.b16, b.b16, Imm(((op & 0x1) << 2) + (op & 0x8))]);
          } else if ((op & 0x8) == 0) {
            _a64(instId, [opDst.s4, a.s4, b.s4]);
          } else {
            _a64(instId, [opDst.d2, a.d2, b.d2]);
          }
        case kOpRev64:
          _a64(A64InstId.kRev64, [opDst.s4, regs[aIndex]!.s4]);
        case kOpDup:
          final idx = op & 3;
          _a64(A64InstId.kDup, [opDst.s4, _vElem(regs[aIndex]!, 2, idx)]);
        default:
          throw StateError(
              'invalid shuffle operation 0x${op.toRadixString(16)}');
      }

      regs[opIndex] = opDst;
    }

    _vecMovA64(dst, finalDst!);
  }

  // ============================================================================
  // [Vector Instructions - Emit 4V]
  // ============================================================================

  /// `opcode_info_4v` (unicompiler_a64.cpp): (instruction, float mode,
  /// element size (dst and src), imm = negate the accumulator).
  static const _a64OpcodeInfo4v = <(int, int, int, int)>[
    (A64InstId.kBsl, kFmNone, 0, 0), // blendvU8
    (A64InstId.kMla, kFmNone, 1, 0), // mAddU16
    (A64InstId.kMla, kFmNone, 2, 0), // mAddU32
    (A64InstId.kFmadd, kFmF32S, 2, 0), // mAddF32S
    (A64InstId.kFmadd, kFmF64S, 3, 0), // mAddF64S
    (A64InstId.kFmla, kFmF32V, 2, 0), // mAddF32
    (A64InstId.kFmla, kFmF64V, 3, 0), // mAddF64
    (A64InstId.kFnmsub, kFmF32S, 2, 0), // mSubF32S
    (A64InstId.kFnmsub, kFmF64S, 3, 0), // mSubF64S
    (A64InstId.kFmla, kFmF32V, 2, 1), // mSubF32
    (A64InstId.kFmla, kFmF64V, 3, 1), // mSubF64
    (A64InstId.kFmsub, kFmF32S, 2, 0), // nmAddF32S
    (A64InstId.kFmsub, kFmF64S, 3, 0), // nmAddF64S
    (A64InstId.kFmls, kFmF32V, 2, 0), // nmAddF32
    (A64InstId.kFmls, kFmF64V, 3, 0), // nmAddF64
    (A64InstId.kFnmadd, kFmF32S, 2, 0), // nmSubF32S
    (A64InstId.kFnmadd, kFmF64S, 3, 0), // nmSubF64S
    (A64InstId.kFmls, kFmF32V, 2, 1), // nmSubF32
    (A64InstId.kFmls, kFmF64V, 3, 1), // nmSubF64
  ];

  /// Port of `UniCompiler::emit_4v()` (unicompiler_a64.cpp).
  void _emit4vA64(
      UniOpVVVV op, Operand dst_, Operand src1_, Operand src2_, Operand src3_) {
    var dst = _vecOf(dst_);
    var src1 = _cloneAs(src1_, dst);

    final (instId, floatMode, element, imm) = _a64OpcodeInfo4v[op.index];

    switch (op) {
      case UniOpVVVV.blendvU8:
        var src2 = _asVec(src2_, dst);
        var src3 = _asVec(src3_, dst);

        dst = _vecSetType(dst, element);
        src1 = _vecSetType(src1, element);
        src2 = _vecSetType(src2, element);
        src3 = _vecSetType(src3, element);

        // We can pick between these depending on register arrangement:
        //   - BSL (bitwise select)
        //   - BIT (bitwise insert if true)
        //   - BIF (bitwise insert if false)

        if (dst.id == src1.id) {
          _a64(A64InstId.kBit, [dst, src2, src3]);
          return;
        }

        if (dst.id == src2.id) {
          _a64(A64InstId.kBif, [dst, src1, src3]);
          return;
        }

        _vecMovA64(dst, src3);
        _a64(A64InstId.kBsl, [dst, src2, src1]);
        return;

      case UniOpVVVV.mAddF32S:
      case UniOpVVVV.mAddF64S:
      case UniOpVVVV.mSubF32S:
      case UniOpVVVV.mSubF64S:
      case UniOpVVVV.nmAddF32S:
      case UniOpVVVV.nmAddF64S:
      case UniOpVVVV.nmSubF32S:
      case UniOpVVVV.nmSubF64S:
        A64Vec src2;
        A64Vec src3;

        if (floatMode == kFmF32S) {
          dst = dst.s;
          src1 = src1.s;
          src2 = _asVec(src2_, dst, 4);
          src3 = _asVec(src3_, dst, 4);
        } else {
          dst = dst.d;
          src1 = src1.d;
          src2 = _asVec(src2_, dst, 8);
          src3 = _asVec(src3_, dst, 8);
        }

        _a64(instId, [dst, src1, src2, src3]);
        return;

      case UniOpVVVV.mAddU16:
      case UniOpVVVV.mAddU32:
      case UniOpVVVV.mAddF32:
      case UniOpVVVV.mAddF64:
      case UniOpVVVV.mSubF32:
      case UniOpVVVV.mSubF64:
      case UniOpVVVV.nmAddF32:
      case UniOpVVVV.nmAddF64:
      case UniOpVVVV.nmSubF32:
      case UniOpVVVV.nmSubF64:
        var src2 = _asVec(src2_, dst);
        A64Vec src3;

        final negateAcc = imm != 0;
        final dstOverlaps = dst.id == src1.id || dst.id == src2.id;
        final destructible = _isSameVec(dst, src3_) || src3_ is! BaseReg;

        if (!dstOverlaps && src3_ is A64Mem) {
          _vecLoadMemA64(dst, src3_, dst.size);
          src3 = dst;
        } else {
          src3 = _asVec(src3_, dst);
        }

        dst = _vecSetType(dst, element);
        src1 = _vecSetType(src1, element);
        src2 = _vecSetType(src2, element);
        src3 = _vecSetType(src3, element);

        if (destructible) {
          if (negateAcc) _a64(A64InstId.kFneg, [src3, src3]);

          _a64(instId, [src3, src1, src2]);

          if (dst.id != src3.id) _a64(A64InstId.kMov, [dst, src3]);
          return;
        }

        var tmp = dst;

        if (dstOverlaps) {
          tmp = _newSimilarVecA64(dst, '@tmp');
          tmp = _vecSetType(tmp, element);
        }

        if (negateAcc) {
          _a64(A64InstId.kFneg, [tmp, src3]);
        } else {
          _a64(A64InstId.kMov, [tmp, src3]);
        }

        _a64(instId, [tmp, src1, src2]);

        if (dst.id != tmp.id) _a64(A64InstId.kMov, [dst, tmp]);
        return;
    }
  }

  // ---------------------------------------------------------------------------
  // General purpose instructions: port of gp_emit_mem_op/gp_force_reg,
  // ConditionApplier, emit_mov/emit_m/emit_rm/emit_mr/emit_cmov/emit_select/
  // emit_2i/emit_3i/emit_j_if (ujit/unicompiler_a64.cpp).
  //
  // `has_cssc()` reads the CSSC feature of the CpuFeatures given to the
  // UniCompiler (upstream's `_init_extensions()` sets GPExt::kCSSC from it).
  // ---------------------------------------------------------------------------

  /// `Inst::kIdNone` (the generated A64 database has no such id).
  static const _kInstNoneA64 = -1;

  static A64Gp _gpAs(BaseReg r, A64Gp ref) => A64Gp(r.id, ref.sizeBits);

  static A64Gp _gpZeroAs(A64Gp ref) => ref.is64Bit ? xzr : wzr;

  A64Gp _newSimilarGpA64(A64Gp ref, [String? name]) =>
      (cc as A64Compiler).newGp(ref.type, name);

  /// `gp_emit_mem_op()`: a shifted index must match the access size, other
  /// shifts are applied to a temporary address.
  void _gpEmitMemOpA64(A64Gp r, A64Mem m, int instId, int memSize) {
    if (m.index != null && m.shift != 0) {
      final size = memSize != 0 ? memSize : r.size;
      if (size != 1 << m.shift) {
        final tmp = _newSimilarGpA64(xzr, '@mem_addr');
        _a64(A64InstId.kAdd, [
          tmp,
          m.base!,
          m.index!,
          A64ShiftOp(A64Shift.lsl, m.shift),
        ]);
        m = A64Mem.base(tmp);
      }
    }
    _a64(instId, [r, m]);
  }

  /// `gp_force_reg()`: [op] as a register of the size of [ref].
  A64Gp _gpForceRegA64(Operand op, A64Gp ref) {
    if (op is BaseReg) return _gpAs(op, ref);
    if (op is Imm && op.value == 0) return _gpZeroAs(ref);

    final reg = _newSimilarGpA64(ref, '@tmp');
    if (op is A64Mem) {
      _gpEmitMemOpA64(reg, op, A64InstId.kLdr, reg.size);
    } else {
      _a64(A64InstId.kMov, [reg, op]);
    }
    return reg;
  }

  /// `a64::Utils::is_logical_imm()`.
  static bool _isLogicalImm(int value, int width) =>
      A64Encoder.encodeLogicalImm(value, width) != null;

  /// `a64::Utils::is_add_sub_imm()` (the value as an unsigned 64-bit
  /// integer).
  static bool _isAddSubImm(int value) =>
      (value >= 0 && value <= 0xFFF) || (value & ~0xFFF000) == 0;

  /// The AArch64 condition of a [CondCode] value.
  static A64Cond _a64Cond(int cond) => switch (cond) {
        CondCode.kEqual => A64Cond.eq,
        CondCode.kNotEqual => A64Cond.ne,
        CondCode.kSignedLT => A64Cond.lt,
        CondCode.kSignedGE => A64Cond.ge,
        CondCode.kSignedLE => A64Cond.le,
        CondCode.kSignedGT => A64Cond.gt,
        CondCode.kUnsignedLT => A64Cond.cc,
        CondCode.kUnsignedGE => A64Cond.cs,
        CondCode.kUnsignedLE => A64Cond.ls,
        CondCode.kUnsignedGT => A64Cond.hi,
        CondCode.kOverflow => A64Cond.vs,
        CondCode.kNotOverflow => A64Cond.vc,
        CondCode.kSign => A64Cond.mi,
        CondCode.kNotSign => A64Cond.pl,
        _ => throw ArgumentError('No AArch64 condition for CondCode $cond'),
      };

  /// `ConditionApplier::optimize()` + `emit()`: emits the instruction that
  /// sets the flags and returns the condition to test.
  int _applyConditionA64(UniCondition condition) {
    var op = condition.op;
    var cond = condition.cond;
    final a = condition.a as A64Gp;
    var b = condition.b;
    final width = a.sizeBits;

    // The Dart CondCode is shared by both backends and its kBTZero /
    // kBTNotZero are the x86 carry conditions; on AArch64 (as in upstream
    // `arm::CondCode`) they are kZero / kNotZero.
    if (op == UniOpCond.bitTest) {
      cond = cond == CondCode.kBTNotZero ? CondCode.kNotZero : CondCode.kZero;
    }

    // Likewise kCarry / kNotCarry are the x86 CF conditions (kUnsignedLT /
    // kUnsignedGE). After ADDS the carry is CS (upstream `arm::CondCode::
    // kCarry` == kCS); after SUBS / CMP the borrow is CC, which is what the
    // generic mapping below gives.
    if (op == UniOpCond.assignAdd &&
        (cond == CondCode.kCarry || cond == CondCode.kNotCarry)) {
      cond =
          cond == CondCode.kCarry ? CondCode.kUnsignedGE : CondCode.kUnsignedLT;
    }

    // optimize()
    switch (op) {
      case UniOpCond.compare:
        // `reverse_cond()` keeps EQ / NE.
        if (b is Imm &&
            b.value == 0 &&
            (cond == CondCode.kEqual || cond == CondCode.kNotEqual)) {
          op = UniOpCond.test;
          b = a;
        }
      case UniOpCond.bitTest:
        if (b is Imm) {
          // Deviation from upstream, which computes the mask as the 32-bit
          // `1u << bit_index`; running upstream with bt_nz(a, Imm(40))
          // emits `tst x0, 256` (bit 8), and an index outside 0..31 is an
          // undefined shift in C++ (bt_nz(a, Imm(-1)) emits `tst x0,
          // 2147483648`, Imm(4096) `tst x0, 1`). The port takes the index
          // modulo the register width, like x86 `bt`.
          op = UniOpCond.test;
          b = Imm(1 << (b.value & (width - 1)));
        }
      default:
        break;
    }

    // emit()
    switch (op) {
      case UniOpCond.assignAnd:
        if (b is Imm && _isLogicalImm(b.value, width)) {
          _a64(A64InstId.kAnds, [a, a, b]);
        } else {
          _a64(A64InstId.kAnds, [a, a, _gpForceRegA64(b, a)]);
        }
      case UniOpCond.assignAdd:
      case UniOpCond.assignSub:
        final instId =
            op == UniOpCond.assignAdd ? A64InstId.kAdds : A64InstId.kSubs;
        if (b is Imm && _isAddSubImm(b.value)) {
          _a64(instId, [a, a, b]);
        } else {
          _a64(instId, [a, a, _gpForceRegA64(b, a)]);
        }
      case UniOpCond.assignXor:
      case UniOpCond.assignOr:
        if (op == UniOpCond.assignXor &&
            b is Imm &&
            (b.value == -1 || (width == 32 && b.value == 0xFFFFFFFF))) {
          _a64(A64InstId.kMvn, [a, a]);
          _a64(A64InstId.kTst, [a, a]);
          return cond;
        }
        final instId =
            op == UniOpCond.assignOr ? A64InstId.kOrr : A64InstId.kEor;
        if (b is Imm && _isLogicalImm(b.value, width)) {
          _a64(instId, [a, a, b]);
        } else {
          _a64(instId, [a, a, _gpForceRegA64(b, a)]);
        }
        _a64(A64InstId.kTst, [a, a]);
      case UniOpCond.assignShr:
        if (b is Imm) {
          _a64(A64InstId.kAdds, [
            a,
            _gpZeroAs(a),
            a,
            A64ShiftOp(A64Shift.lsr, b.value & 0xFFFFFFFF),
          ]);
        } else {
          _a64(A64InstId.kLsr, [a, a, _gpForceRegA64(b, a)]);
          _a64(A64InstId.kTst, [a, a]);
        }
      case UniOpCond.test:
        if (b is Imm && _isLogicalImm(b.value, width)) {
          _a64(A64InstId.kTst, [a, b]);
        } else {
          _a64(A64InstId.kTst, [a, _gpForceRegA64(b, a)]);
        }
      case UniOpCond.compare:
        if (b is Imm && _isAddSubImm(b.value)) {
          _a64(A64InstId.kCmp, [a, b]);
        } else {
          _a64(A64InstId.kCmp, [a, _gpForceRegA64(b, a)]);
        }
      case UniOpCond.bitTest:
        final tmp = _newSimilarGpA64(a);
        _a64(A64InstId.kLsr, [tmp, a, _gpForceRegA64(b, a)]);
        _a64(A64InstId.kTst, [tmp, Imm(1)]);
    }
    return cond;
  }

  /// `emit_mov()`.
  void _emitMovA64(BaseReg dst_, Operand src) {
    final dst = dst_ as A64Gp;
    if (src is A64Mem) {
      _gpEmitMemOpA64(dst, src, A64InstId.kLdr, dst.size);
    } else {
      _a64(A64InstId.kMov, [dst, src is BaseReg ? _gpAs(src, dst) : src]);
    }
  }

  /// `emit_m()`.
  void _emitMA64(UniOpM op, A64Mem m) {
    const stInst = [
      (_kInstNoneA64, 0), // prefetch
      (A64InstId.kStr, 0), // storeZeroReg
      (A64InstId.kStrb, 1), // storeZeroU8
      (A64InstId.kStrh, 2), // storeZeroU16
      (A64InstId.kStr, 4), // storeZeroU32
      (A64InstId.kStr, 8), // storeZeroU64
    ];
    final zero =
        op == UniOpM.storeZeroReg || op == UniOpM.storeZeroU64 ? xzr : wzr;
    final (instId, memSize) = stInst[op.index];
    if (instId == _kInstNoneA64) return;
    _gpEmitMemOpA64(zero, m, instId, memSize);
  }

  /// `emit_rm()`.
  void _emitRMA64(UniOpRM op, BaseReg dst, A64Mem src) {
    const ldInst = [
      (A64InstId.kLdr, 0), // loadReg
      (A64InstId.kLdrsb, 1), // loadI8
      (A64InstId.kLdrb, 1), // loadU8
      (A64InstId.kLdrsh, 2), // loadI16
      (A64InstId.kLdrh, 2), // loadU16
      (A64InstId.kLdr, 4), // loadI32
      (A64InstId.kLdr, 4), // loadU32
      (A64InstId.kLdr, 8), // loadI64
      (A64InstId.kLdr, 8), // loadU64
      (A64InstId.kLdrb, 1), // loadMergeU8
      (A64InstId.kLdrb, 1), // loadShiftU8
      (A64InstId.kLdrh, 2), // loadMergeU16
      (A64InstId.kLdrh, 2), // loadShiftU16
    ];
    var r = dst as A64Gp;
    var (instId, memSize) = ldInst[op.index];

    switch (op) {
      case UniOpRM.loadShiftU8:
      case UniOpRM.loadShiftU16:
        final tmp = _newSimilarGpA64(r);
        _gpEmitMemOpA64(tmp.w, src, instId, memSize);
        _a64(
            A64InstId.kOrr, [r, tmp, r, A64ShiftOp(A64Shift.lsl, memSize * 8)]);
      case UniOpRM.loadMergeU8:
      case UniOpRM.loadMergeU16:
        final tmp = _newSimilarGpA64(r);
        _gpEmitMemOpA64(tmp.w, src, instId, memSize);
        _a64(A64InstId.kOrr, [r, r, tmp]);
      default:
        if (op == UniOpRM.loadI32 && r.is64Bit) instId = A64InstId.kLdrsw;
        if (op == UniOpRM.loadU8 ||
            op == UniOpRM.loadU16 ||
            op == UniOpRM.loadU32) {
          r = r.w;
        }
        _gpEmitMemOpA64(r, src, instId, memSize);
    }
  }

  /// `emit_mr()`.
  void _emitMRA64(UniOpMR op, A64Mem m, BaseReg src) {
    const opInfo = [
      (_kInstNoneA64, A64InstId.kStr, 0), // storeReg
      (_kInstNoneA64, A64InstId.kStrb, 1), // storeU8
      (_kInstNoneA64, A64InstId.kStrh, 2), // storeU16
      (_kInstNoneA64, A64InstId.kStr, 4), // storeU32
      (_kInstNoneA64, A64InstId.kStr, 8), // storeU64
      (A64InstId.kAdd, A64InstId.kStr, 0), // addReg
      (A64InstId.kAdd, A64InstId.kStrb, 1), // addU8
      (A64InstId.kAdd, A64InstId.kStrh, 2), // addU16
      (A64InstId.kAdd, A64InstId.kStr, 4), // addU32
      (A64InstId.kAdd, A64InstId.kStr, 8), // addU64
    ];
    var r = src as A64Gp;
    final (opInst, storeInst, size) = opInfo[op.index];
    if (size >= 1 && size <= 4) r = r.w;

    if (opInst == _kInstNoneA64) {
      _a64(storeInst, [r, m]);
      return;
    }
    final tmp = _newSimilarGpA64(r, '@tmp');
    switch (size) {
      case 0:
        _emitRMA64(UniOpRM.loadReg, tmp, m);
      case 1:
        _emitRMA64(UniOpRM.loadU8, tmp, m);
      case 2:
        _emitRMA64(UniOpRM.loadU16, tmp, m);
      case 4:
        _emitRMA64(UniOpRM.loadU32, tmp, m);
      case 8:
        _emitRMA64(UniOpRM.loadU64, tmp, m);
    }
    _a64(opInst, [tmp, tmp, r]);
    _a64(storeInst, [tmp, m]);
  }

  /// `emit_cmov()`.
  void _emitCmovA64(UniCondition condition, BaseReg dst_, Operand sel) {
    final dst = dst_ as A64Gp;
    final cond = _applyConditionA64(condition);
    _a64(A64InstId.kCsel,
        [dst, _gpForceRegA64(sel, dst), dst, A64CondOp(_a64Cond(cond))]);
  }

  /// `emit_select()`.
  void _emitSelectA64(
      UniCondition condition, BaseReg dst_, Operand sel1_, Operand sel2_) {
    final dst = dst_ as A64Gp;
    final cond = _applyConditionA64(condition);
    final sel1 = _gpForceRegA64(sel1_, dst);
    final sel2 = _gpForceRegA64(sel2_, dst);
    _a64(A64InstId.kCsel, [dst, sel1, sel2, A64CondOp(_a64Cond(cond))]);
  }

  /// `emit_j_if()`.
  void _emitJIfA64Impl(Label target, UniCondition condition) {
    final cond = _applyConditionA64(condition);
    // The condition goes first: the register allocator (as upstream, where
    // the condition is part of the instruction id) takes the jump target
    // from the last operand.
    _a64(A64InstId.kB_cond, [A64CondOp(_a64Cond(cond)), LabelOp(target)]);
  }

  /// `emit_2i()`.
  void _emit2iA64(UniOpRR op, BaseReg dst_, Operand src_) {
    final dst = dst_ as A64Gp;
    if (src_ is! BaseReg && src_ is! A64Mem) {
      throw ArgumentError('emit_2i: $op with $src_');
    }
    final src = _gpForceRegA64(src_, dst);

    switch (op) {
      case UniOpRR.abs:
        if (_hasCsscA64) {
          _a64(A64InstId.kAbs, [dst, src]);
        } else {
          _a64(A64InstId.kCmp, [src, Imm(0)]);
          _a64(A64InstId.kCneg, [dst, src, const A64CondOp(A64Cond.mi)]);
        }
      case UniOpRR.neg:
        _a64(A64InstId.kNeg, [dst, src]);
      case UniOpRR.not:
        _a64(A64InstId.kMvn, [dst, src]);
      case UniOpRR.bSwap:
        _a64(A64InstId.kRev, [dst, src]);
      case UniOpRR.clz:
        _a64(A64InstId.kClz, [dst, src]);
      case UniOpRR.ctz:
        if (_hasCsscA64) {
          _a64(A64InstId.kCtz, [dst, src]);
        } else {
          _a64(A64InstId.kRbit, [dst, src]);
          _a64(A64InstId.kClz, [dst, dst]);
        }
      case UniOpRR.reflect:
        _a64(A64InstId.kEor,
            [dst, src, src, A64ShiftOp(A64Shift.asr, dst.sizeBits - 1)]);
    }
  }

  static bool _isOp3iCommutativeA64(UniOpRRR op) =>
      op == UniOpRRR.and ||
      op == UniOpRRR.or ||
      op == UniOpRRR.xor ||
      op == UniOpRRR.add ||
      op == UniOpRRR.mul ||
      op == UniOpRRR.sMin ||
      op == UniOpRRR.sMax ||
      op == UniOpRRR.uMin ||
      op == UniOpRRR.uMax;

  static const _logicalInst = [
    A64InstId.kAnd,
    A64InstId.kOrr,
    A64InstId.kEor,
    A64InstId.kBic,
  ];

  static const _shiftInst = [A64InstId.kLsl, A64InstId.kLsr, A64InstId.kAsr];

  /// `emit_3i()`.
  void _emit3iA64(UniOpRRR op, BaseReg dst_, Operand src1, Operand src2) {
    final dst = dst_ as A64Gp;
    final width = dst.sizeBits;

    if (src1 is! BaseReg) {
      if (src2 is BaseReg && _isOp3iCommutativeA64(op)) {
        final t = src1;
        src1 = src2;
        src2 = t;
      } else {
        src1 = _gpForceRegA64(src1, dst);
      }
    }

    // ArithOp Reg, Reg, Imm
    if (src2 is Imm) {
      final a = _gpAs(src1, dst);
      final b = src2;

      switch (op) {
        case UniOpRRR.xor:
        case UniOpRRR.and:
        case UniOpRRR.or:
        case UniOpRRR.bic:
          if (op == UniOpRRR.xor &&
              (b.value == -1 ||
                  ((b.value & 0xFFFFFFFF) == 0xFFFFFFFF && width == 32))) {
            _a64(A64InstId.kMvn, [dst, a]);
            return;
          }
          if (_isLogicalImm(b.value, width)) {
            _a64(_logicalInst[op.index - UniOpRRR.and.index], [dst, a, b]);
            return;
          }
        case UniOpRRR.add:
        case UniOpRRR.sub:
          var value = b.value;
          var reverse = value < 0;
          if (reverse) value = -value;
          if (op == UniOpRRR.sub) reverse = !reverse;
          // TODO: [JIT] Just testing the idea of patching the previous
          // instruction to have a post-index addressing (upstream's
          // experiment: `ldr|str x, [a]` followed by `add a, a, imm`
          // becomes `ldr|str x, [a], imm`).
          if (!reverse && value >= 0 && value < 256 && dst.id == a.id) {
            final prevInst = cc.cursor;
            if (prevInst is InstNode &&
                prevInst.nodeType == NodeType.inst &&
                (prevInst.instId == A64InstId.kLdr ||
                    prevInst.instId == A64InstId.kStr)) {
              final memIndex = prevInst.operands.length - 1;
              final memOp = prevInst.operands[memIndex];
              if (memOp is A64Mem &&
                  memOp.base != null &&
                  memOp.base!.id == a.id &&
                  memOp.base!.type == a.type &&
                  !memOp.hasIndex &&
                  memOp.displacement == 0) {
                prevInst.operands[memIndex] = A64Mem.raw(
                    base: memOp.base,
                    displacement: value,
                    addrMode: A64AddrMode.postIndex,
                    size: memOp.size,
                    extend: memOp.extend,
                    label: memOp.label,
                    regHome: memOp.regHome);
                return;
              }
            }
          }

          if (value >= 0 && value <= 0xFFF) {
            _a64(reverse ? A64InstId.kSub : A64InstId.kAdd,
                [dst, a, Imm(value)]);
            return;
          }
        case UniOpRRR.mul:
          var value = b.value;
          // `value > 0u` on the unsigned 64-bit value.
          if (value != 0) {
            if (value & (value - 1) == 0) {
              _a64(A64InstId.kLsl, [dst, a, Imm(_ctz64(value))]);
              return;
            }
            // Multiplication with `power_of_2 + 1`.
            value--;
            if (value != 0 && value & (value - 1) == 0) {
              _a64(A64InstId.kAdd,
                  [dst, a, a, A64ShiftOp(A64Shift.lsl, _ctz64(value))]);
              return;
            }
          }
        case UniOpRRR.sMin:
        case UniOpRRR.sMax:
          final value = b.value;
          if (value == 0 || value == -1) {
            // smin(a, 0) == and(a, expand_msb(a)), smin(a, -1) == orn(...),
            // smax(a, 0) == bic(...), smax(a, -1) == orr(...).
            //
            // Deviation from upstream, whose table has ORR for smin(a, -1)
            // and ORN for smax(a, -1). Running upstream on AArch64 gives
            // smin(7, -1) = 7, smin(-5, -1) = -1, smax(7, -1) = -1 and
            // smax(-5, -1) = -5.
            const instTable = [
              A64InstId.kAnd,
              A64InstId.kOrn,
              A64InstId.kBic,
              A64InstId.kOrr,
            ];
            final instId = instTable[
                (op.index - UniOpRRR.sMin.index) * 2 + (value == -1 ? 1 : 0)];
            _a64(instId, [dst, a, a, A64ShiftOp(A64Shift.asr, width - 1)]);
            return;
          }

          if (_hasCsscA64 && value >= -128 && value <= 127) {
            _a64(_sminmaxInst[op.index - UniOpRRR.sMin.index], [dst, a, b]);
            return;
          }
        case UniOpRRR.uMin:
        case UniOpRRR.uMax:
          final value = b.value;
          if (_hasCsscA64 && value >= 0 && value <= 255) {
            _a64(_uminmaxInst[op.index - UniOpRRR.uMin.index], [dst, a, b]);
            return;
          }
        case UniOpRRR.sll:
        case UniOpRRR.srl:
        case UniOpRRR.sra:
          _a64(_shiftInst[op.index - UniOpRRR.sll.index], [dst, a, b]);
          return;
        case UniOpRRR.rol:
        case UniOpRRR.ror:
          var value = b.value & (width - 1);
          // Deviation from upstream, which emits `ror dst, a, #width` for a
          // rotation left by 0 (`width - 0`); running upstream fails with
          // InvalidImmediate. The rotation amount is taken modulo `width`.
          if (op == UniOpRRR.rol) value = (width - value) & (width - 1);
          _a64(A64InstId.kRor, [dst, a, Imm(value)]);
          return;
        default:
          // Unhandled instruction means to use a register instead of
          // immediate.
          break;
      }
    }

    // ArithOp Reg, Reg, Reg
    final a = _gpAs(src1, dst);
    final b = _gpForceRegA64(src2, dst);

    switch (op) {
      case UniOpRRR.and:
      case UniOpRRR.or:
      case UniOpRRR.xor:
      case UniOpRRR.bic:
        _a64(_logicalInst[op.index - UniOpRRR.and.index], [dst, a, b]);
      case UniOpRRR.add:
        _a64(A64InstId.kAdd, [dst, a, b]);
      case UniOpRRR.sub:
        _a64(A64InstId.kSub, [dst, a, b]);
      case UniOpRRR.mul:
        _a64(A64InstId.kMul, [dst, a, b]);
      case UniOpRRR.uDiv:
        _a64(A64InstId.kUdiv, [dst, a, b]);
      case UniOpRRR.uMod:
        final tmp = _newSimilarGpA64(dst, '@tmp');
        _a64(A64InstId.kUdiv, [tmp, a, b]);
        _a64(A64InstId.kMul, [tmp, tmp, b]);
        _a64(A64InstId.kSub, [dst, a, tmp]);
      case UniOpRRR.sMin:
      case UniOpRRR.sMax:
        if (_hasCsscA64) {
          _a64(_sminmaxInst[op.index - UniOpRRR.sMin.index], [dst, a, b]);
        } else {
          _a64(A64InstId.kCmp, [a, b]);
          _a64(A64InstId.kCsel, [
            dst,
            a,
            b,
            A64CondOp(op == UniOpRRR.sMin ? A64Cond.lt : A64Cond.gt)
          ]);
        }
      case UniOpRRR.uMin:
      case UniOpRRR.uMax:
        if (_hasCsscA64) {
          _a64(_uminmaxInst[op.index - UniOpRRR.uMin.index], [dst, a, b]);
        } else {
          _a64(A64InstId.kCmp, [a, b]);
          _a64(A64InstId.kCsel, [
            dst,
            a,
            b,
            A64CondOp(op == UniOpRRR.uMin ? A64Cond.cc : A64Cond.hi)
          ]);
        }
      case UniOpRRR.sll:
      case UniOpRRR.srl:
      case UniOpRRR.sra:
        _a64(_shiftInst[op.index - UniOpRRR.sll.index], [dst, a, b]);
      case UniOpRRR.rol:
        final tmp = _newSimilarGpA64(dst, '@rol_rev');
        _a64(A64InstId.kNeg, [tmp, b]);
        _a64(A64InstId.kRor, [dst, a, tmp]);
      case UniOpRRR.ror:
        _a64(A64InstId.kRor, [dst, a, b]);
      case UniOpRRR.sBound:
        // Deviation from upstream, which writes `bic dst, a, a, asr` before
        // the `csel` that reads `b`; with `dst == b` running upstream gives
        // sbound(7, 3) = 7. The BIC result goes to a temporary then.
        final t = dst.id == b.id ? _newSimilarGpA64(dst, '@tmp') : dst;
        _a64(A64InstId.kCmp, [a, b]);
        _a64(A64InstId.kBic, [t, a, a, A64ShiftOp(A64Shift.asr, width - 1)]);
        _a64(A64InstId.kCsel, [dst, t, b, const A64CondOp(A64Cond.lt)]);
    }
  }

  static const _sminmaxInst = [A64InstId.kSmin, A64InstId.kSmax];
  static const _uminmaxInst = [A64InstId.kUmin, A64InstId.kUmax];

  /// `has_cssc()`.
  bool get _hasCsscA64 => hasA64GpExt(A64GPExt.kCSSC);

  // ---------------------------------------------------------------------------
  // General purpose helpers: adds_u8, inv_u8, div_255_u32, mul_257_hu16,
  // add_scaled, add_ext and lea (ujit/unicompiler_a64.cpp).
  // ---------------------------------------------------------------------------

  /// `adds_u8()`: `dst = min(src1 + src2, 255)`.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _addsU8A64(BaseReg dst_, BaseReg src1, BaseReg src2) {
    final dst = dst_ as A64Gp;
    _a64(A64InstId.kAdd, [dst, src1, src2]);
    if (_hasCsscA64) {
      _a64(A64InstId.kUmin, [dst, dst, Imm(255)]);
      return;
    }

    final tmp = _newSimilarGpA64(dst, '@tmp');
    _a64(A64InstId.kCmp, [dst, Imm(255)]);
    _a64(A64InstId.kMov, [tmp, Imm(255)]);
    _a64(A64InstId.kCsel, [dst, dst, tmp, const A64CondOp(A64Cond.cc)]);
  }

  /// `inv_u8()`: `dst = src ^ 0xFF`.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _invU8A64(BaseReg dst, BaseReg src) {
    _a64(A64InstId.kEor, [dst, src, Imm(0xFF)]);
  }

  /// `div_255_u32()`.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _div255U32A64(BaseReg dst, BaseReg src) {
    // dst = src + 128;
    // dst = (dst + (dst >> 8)) >> 8
    _a64(A64InstId.kAdd, [dst, src, Imm(128)]);
    _a64(A64InstId.kAdd, [dst, dst, dst, A64ShiftOp(A64Shift.lsr, 8)]);
    _a64(A64InstId.kLsr, [dst, dst, Imm(8)]);
  }

  /// `mul_257_hu16()`.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _mul257Hu16A64(BaseReg dst, BaseReg src) {
    _a64(A64InstId.kAdd, [dst, src, src, A64ShiftOp(A64Shift.lsl, 8)]);
    _a64(A64InstId.kLsr, [dst, dst, Imm(16)]);
  }

  /// `add_scaled()`: `dst += a * b`.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _addScaledA64(BaseReg dst_, BaseReg a_, int b) {
    final dst = dst_ as A64Gp;
    final a = _gpAs(a_, dst);

    if (_isPowerOf2U32(b)) {
      final shift = _ctz64(b & 0xFFFFFFFF);
      _a64(A64InstId.kAdd, [dst, dst, a, A64ShiftOp(A64Shift.lsl, shift)]);
    } else if (b == 3 && dst.id == a.id) {
      _a64(A64InstId.kAdd, [dst, dst, dst, A64ShiftOp(A64Shift.lsl, 1)]);
    } else {
      final tmp = _newSimilarGpA64(dst, '@tmp');
      _a64(A64InstId.kMov, [tmp, Imm(b)]);
      _a64(A64InstId.kMadd, [dst, a, tmp, dst]);
    }
  }

  /// `add_ext()`: `dst = src + idx * scale + disp`.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _addExtA64(BaseReg dst_, BaseReg src_, BaseReg idx_, int scale,
      [int disp = 0]) {
    if (scale == 0) throw ArgumentError('add_ext: scale must not be 0');

    final dst = dst_ as A64Gp;
    final src = _gpAs(src_, dst);
    final idx = _gpAs(idx_, dst);

    if (_isPowerOf2U32(scale)) {
      _a64(A64InstId.kAdd,
          [dst, src, idx, A64ShiftOp(A64Shift.lsl, _ctz64(scale))]);
    } else {
      final tmp = _newSimilarGpA64(dst, '@tmp');

      if (scale == 3) {
        _a64(A64InstId.kAdd, [tmp, src, idx, A64ShiftOp(A64Shift.lsl, 1)]);
        _a64(A64InstId.kAdd, [dst, tmp, idx]);
      } else {
        _a64(A64InstId.kMov, [tmp, Imm(scale)]);
        _a64(A64InstId.kMul, [tmp, tmp, idx]);
        _a64(A64InstId.kAdd, [dst, src, tmp]);
      }
    }

    if (disp != 0) {
      if (disp > 0) {
        _a64(A64InstId.kAdd, [dst, dst, Imm(disp)]);
      } else {
        _a64(A64InstId.kSub, [dst, dst, Imm(-disp)]);
      }
    }
  }

  /// `lea()`: `dst = address of src`.
  // Called through the public wrappers of unicompiler.dart.
  // ignore: unused_element
  void _leaA64(BaseReg dst, A64Mem src) {
    final base = src.base!;

    if (src.index != null) {
      _addExtA64(dst, base, src.index!, 1 << src.shift, src.offset);
    } else if (src.offset != 0) {
      _a64(A64InstId.kAdd, [dst, base, Imm(src.offset)]);
    } else {
      _a64(A64InstId.kMov, [dst, base]);
    }
  }

  /// `Support::is_power_of_2()` of a 32-bit value.
  static bool _isPowerOf2U32(int v) {
    final u = v & 0xFFFFFFFF;
    return u != 0 && (u & (u - 1)) == 0;
  }

  static int _ctz64(int v) {
    var n = 0;
    while (v & 1 == 0) {
      v = v >>> 1;
      n++;
    }
    return n;
  }
}
