// Port of blend2d/pipeline/jit/compoputils_p.h (namespace `CompOpUtils`).

part of 'jit.dart';

// AArch64 only.

/// `CompOpUtils::mul_u8_widen()` (AArch64).
void mulU8Widen(
    PipeCompiler pc, VecArray dst, Object src0, Object src1, int count) {
  pc.vMulwLoU8(dst.even(), src0, src1);
  if (count > 8) pc.vMulwHiU8(dst.odd(), src0, src1);
}

/// `CompOpUtils::madd_u8_widen()` (AArch64).
void maddU8Widen(
    PipeCompiler pc, VecArray dst, Object src0, Object src1, int count) {
  pc.vMaddwLoU8(dst.even(), src0, src1);
  if (count > 8) pc.vMaddwHiU8(dst.odd(), src0, src1);
}

/// `CompOpUtils::div255_pack(pc, dst, src)` (AArch64): [dst] and [src]
/// are both a `Vec` or both a `VecArray`.
void div255Pack(PipeCompiler pc, Object dst, Object src) {
  if (dst is BaseReg) {
    src as BaseReg;
    pc.vSrliRndAccU16(src, src, 8);
    pc.a64cc.rshrn(dst.b8, src.h8, 8);
    return;
  }
  dst as VecArray;
  src as VecArray;
  pc.vSrliRndAccU16(src, src, 8);
  for (var i = 0; i < src.size; i++) {
    if ((i & 1) == 0) {
      pc.a64cc.rshrn(dst[i ~/ 2].b8, src[i].h8, 8);
    } else {
      pc.a64cc.rshrn2(dst[i ~/ 2].b16, src[i].h8, 8);
    }
  }
}

/// `CompOpUtils::combine_div255_and_out_a8()`.
void combineDiv255AndOutA8(
    PipeCompiler pc, Pixel out, int flags, VecArray pix) {
  if (pc.isArm64 && (flags & PixelFlags.kUA) == 0) {
    pc.vSrliRndAccU16(pix, pix, 8);
    for (var i = 0; i < pix.size; i++) {
      if ((i & 1) == 0) {
        pc.a64cc.rshrn(pix[i ~/ 2].b8, pix[i].h8, 8);
      } else {
        pc.a64cc.rshrn2(pix[i ~/ 2].b16, pix[i].h8, 8);
      }
    }
    out.pa.initFrom(pix.half());
  } else {
    pc.vDiv255U16(pix);
    out.ua.initFrom(pix);
  }
}

/// `CompOpUtils::combineDiv255AndOutRGBA32()`.
void combineDiv255AndOutRGBA32(
    PipeCompiler pc, Pixel out, int flags, VecArray pix) {
  if (pc.isArm64 && (flags & PixelFlags.kUC) == 0) {
    pc.vSrliRndAccU16(pix, pix, 8);
    for (var i = 0; i < pix.size; i++) {
      if ((i & 1) == 0) {
        pc.a64cc.rshrn(pix[i ~/ 2].b8, pix[i].h8, 8);
      } else {
        pc.a64cc.rshrn2(pix[i ~/ 2].b16, pix[i].h8, 8);
      }
    }
    out.pc.initFrom(pix.half());
  } else {
    pc.vDiv255U16(pix);
    out.uc.initFrom(pix);
  }
}
