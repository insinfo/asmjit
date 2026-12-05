// Port of blend2d/pipeline/jit/compoppart.cpp (second half): the RGBA32
// composition of `CompOpPart` (CMask init/fini/proc and VMask proc of all
// composition operators).

part of 'jit.dart';

// bl::Pipeline::JIT::CompOpPart - CMask - Proc - RGBA
// ===================================================

/// `x_pack_pixels()` (static in compoppart.cpp).
VecArray _xPackPixels(
    PipeCompiler pc, VecArray src, PixelCount n, String name) {
  final out = VecArray();

  if (pc.isX86Family && !pc.hasAvx) {
    out.initFrom(src.even());
    pc.xPacksI16U8(out, out, src.odd());
  } else {
    xPackPixel(pc, out, src, n * 4, '', name);
  }

  return out;
}

/// `CompOpPart_negateMask()` (static in compoppart.cpp).
void _compOpPartNegateMask(CompOpPart self, VecArray vn, VecArray vm) {
  final pc = self.pc;

  switch (self.coverageFormat) {
    case PixelCoverageFormat.kPacked:
      pc.vNotU32(vn, vm);

    case PixelCoverageFormat.kUnpacked:
      pc.vInv255U16(vn, vm);

    default:
      throw StateError('not reached');
  }
}

/// The RGBA32 part of [CompOpPart] (compoppart.cpp).
extension CompOpPartRgba32 on CompOpPart {
  // bl::Pipeline::JIT::CompOpPart - CMask - Init & Fini - RGBA
  // ==========================================================

  void cMaskInitRgba32(BaseReg? vm) {
    final hasMask = vm != null;
    final useDa = hasDa;

    if (srcPart.isSolid) {
      final solidPart = srcPart as FetchSolidPart;
      final s = solidPart._pixel;
      final o = _solidOpt;

      // CMaskInit - RGBA32 - Solid - SrcCopy
      // ------------------------------------

      if (isSrcCopy) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          solidPart.initSolidFlags(PixelFlags.kPC);

          o.px = s.pc[0];
        } else {
          if (pc.isArm64) {
            // Xca = (Sca * m)
            // Xa  = (Sa  * m)
            // Im  = (1 - m)
            solidPart.initSolidFlags(PixelFlags.kPC);

            o.ux = pc.newSimilarReg(s.pc[0], 'solid.ux');
            o.vn = vm;

            pc.vMulwLoU8(o.ux!, s.pc[0], vm);
            pc.vNotU32(o.vn!, vm);
          } else {
            // Xca = (Sca * m) + 0.5 <Rounding>
            // Xa  = (Sa  * m) + 0.5 <Rounding>
            // Im  = (1 - m)
            solidPart.initSolidFlags(PixelFlags.kUC);

            o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
            o.vn = vm;

            pc.vMulU16(o.ux!, s.uc[0], o.vn!);
            pc.vAddI16(o.ux!, o.ux!,
                pc.simdConstSimilarTo(ct.p_0080008000800080, Bcst.kNA, o.ux!));
            pc.vInv255U16(o.vn!, o.vn!);
          }
        }
      }

      // CMaskInit - RGBA32 - Solid - SrcOver
      // ------------------------------------

      else if (isSrcOver) {
        if (pc.isArm64) {
          if (!hasMask) {
            // Xca = Sca
            // Xa  = Sa
            // Yca = 1 - Sa
            // Ya  = 1 - Sa
            solidPart.initSolidFlags(
                PixelFlags.kPC | PixelFlags.kPI | PixelFlags.kImmutable);

            o.px = s.pc[0];
            o.py = s.pi[0];
          } else {
            // Xca = Sca * m
            // Xa  = Sa  * m
            // Yca = 1 - (Sa * m)
            // Ya  = 1 - (Sa * m)
            solidPart.initSolidFlags(PixelFlags.kPC | PixelFlags.kImmutable);

            o.px = pc.newSimilarReg(s.pc[0], 'solid.px');
            o.py = pc.newSimilarReg(s.pc[0], 'solid.py');

            pc.vMulwLoU8(o.px!, s.pc[0], vm);
            div255Pack(pc, o.px!, o.px!);
            pc.vSwizzleU32x4(o.px!, o.px!, swizzle4(0, 0, 0, 0));

            pc.vNotU32(o.py!, o.px!);
            pc.vSwizzlevU8(
                o.py!,
                o.py!,
                pc.simdVecConstSimilarTo(
                    ct.swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000,
                    Bcst.kNA,
                    o.py!));
          }
        } else {
          if (!hasMask) {
            // Xca = Sca * 1 + 0.5 <Rounding>
            // Xa  = Sa  * 1 + 0.5 <Rounding>
            // Yca = 1 - Sa
            // Ya  = 1 - Sa
            solidPart.initSolidFlags(
                PixelFlags.kUC | PixelFlags.kUI | PixelFlags.kImmutable);

            o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
            o.uy = s.ui[0];

            pc.vSlliI16(o.ux!, s.uc[0], 8);
            pc.vSubI16(o.ux!, o.ux!, s.uc[0]);
            pc.vAddI16(o.ux!, o.ux!,
                pc.simdConstSimilarTo(ct.p_0080008000800080, Bcst.kNA, o.ux!));
          } else {
            // Xca = Sca * m + 0.5 <Rounding>
            // Xa  = Sa  * m + 0.5 <Rounding>
            // Yca = 1 - (Sa * m)
            // Ya  = 1 - (Sa * m)
            solidPart.initSolidFlags(PixelFlags.kUC | PixelFlags.kImmutable);

            o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
            o.uy = pc.newSimilarReg(s.uc[0], 'solid.uy');

            pc.vMulU16(o.uy!, s.uc[0], vm);
            pc.vDiv255U16(o.uy!);

            pc.vSlliI16(o.ux!, o.uy!, 8);
            pc.vSubI16(o.ux!, o.ux!, o.uy!);
            pc.vAddI16(o.ux!, o.ux!,
                pc.simdConstSimilarTo(ct.p_0080008000800080, Bcst.kNA, o.ux!));

            pc.vExpandAlpha16(o.uy!, o.uy!);
            pc.vInv255U16(o.uy!, o.uy!);
          }
        }
      }

      // CMaskInit - RGBA32 - Solid - SrcIn | SrcOut
      // -------------------------------------------

      else if (isSrcIn || isSrcOut) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = s.uc[0];
        } else {
          // Xca = Sca * m
          // Xa  = Sa  * m
          // Im  = 1   - m
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
          o.vn = vm;

          pc.vMulU16(o.ux!, s.uc[0], vm);
          pc.vDiv255U16(o.ux!);
          pc.vInv255U16(vm, vm);
        }
      }

      // CMaskInit - RGBA32 - Solid - SrcAtop & Xor & Darken & Lighten
      // -------------------------------------------------------------

      else if (isSrcAtop || isXor || isDarken || isLighten) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          // Yca = 1 - Sa
          // Ya  = 1 - Sa
          solidPart.initSolidFlags(PixelFlags.kUC | PixelFlags.kUI);

          o.ux = s.uc[0];
          o.uy = s.ui[0];
        } else {
          // Xca = Sca * m
          // Xa  = Sa  * m
          // Yca = 1 - (Sa * m)
          // Ya  = 1 - (Sa * m)
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
          o.uy = vm;

          pc.vMulU16(o.ux!, s.uc[0], o.uy!);
          pc.vDiv255U16(o.ux!);

          pc.vExpandAlpha16(o.uy!, o.ux!, 0);
          pc.vSwizzleU32x4(o.uy!, o.uy!, swizzle4(0, 0, 0, 0));
          pc.vInv255U16(o.uy!, o.uy!);
        }
      }

      // CMaskInit - RGBA32 - Solid - Dst
      // --------------------------------

      else if (isDstCopy) {
        throw StateError('not reached');
      }

      // CMaskInit - RGBA32 - Solid - DstOver
      // ------------------------------------

      else if (isDstOver) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = s.uc[0];
        } else {
          // Xca = Sca * m
          // Xa  = Sa  * m
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
          pc.vMulU16(o.ux!, s.uc[0], vm);
          pc.vDiv255U16(o.ux!);
        }
      }

      // CMaskInit - RGBA32 - Solid - DstIn
      // ----------------------------------

      else if (isDstIn) {
        if (!hasMask) {
          // Xca = Sa
          // Xa  = Sa
          solidPart.initSolidFlags(PixelFlags.kUA);

          o.ux = s.ua[0];
        } else {
          // Xca = 1 - m.(1 - Sa)
          // Xa  = 1 - m.(1 - Sa)
          solidPart.initSolidFlags(PixelFlags.kUA);

          o.ux = pc.newSimilarReg(s.ua[0], 'solid.ux');
          pc.vMov(o.ux!, s.ua[0]);
          pc.vInv255U16(o.ux!, o.ux!);
          pc.vMulU16(o.ux!, o.ux!, vm);
          pc.vDiv255U16(o.ux!);
          pc.vInv255U16(o.ux!, o.ux!);
        }
      }

      // CMaskInit - RGBA32 - Solid - DstOut
      // -----------------------------------

      else if (isDstOut) {
        if (!hasMask) {
          // Xca = 1 - Sa
          // Xa  = 1 - Sa
          if (useDa) {
            solidPart.initSolidFlags(PixelFlags.kUI);

            o.ux = s.ui[0];
          }
          // Xca = 1 - Sa
          // Xa  = 1
          else {
            solidPart.initSolidFlags(PixelFlags.kUA);

            o.ux = pc.newSimilarReg(s.ua[0], 'solid.ux');
            pc.vMov(o.ux!, s.ua[0]);
            pc.vNegRgb8W(o.ux!, o.ux!);
          }
        } else {
          // Xca = 1 - (Sa * m)
          // Xa  = 1 - (Sa * m)
          if (useDa) {
            solidPart.initSolidFlags(PixelFlags.kUA);

            o.ux = vm;
            pc.vMulU16(o.ux!, o.ux!, s.ua[0]);
            pc.vDiv255U16(o.ux!);
            pc.vInv255U16(o.ux!, o.ux!);
          }
          // Xca = 1 - (Sa * m)
          // Xa  = 1
          else {
            solidPart.initSolidFlags(PixelFlags.kUA);

            o.ux = vm;
            pc.vMulU16(o.ux!, o.ux!, s.ua[0]);
            pc.vDiv255U16(o.ux!);
            pc.vInv255U16(o.ux!, o.ux!);
            pc.vFillAlpha255W(o.ux!, o.ux!);
          }
        }
      }

      // CMaskInit - RGBA32 - Solid - DstAtop
      // ------------------------------------

      else if (isDstAtop) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          // Yca = Sa
          // Ya  = Sa
          solidPart.initSolidFlags(PixelFlags.kUC | PixelFlags.kUA);

          o.ux = s.uc[0];
          o.uy = s.ua[0];
        } else {
          // Xca = Sca.m
          // Xa  = Sa .m
          // Yca = Sa .m + (1 - m)
          // Ya  = Sa .m + (1 - m)

          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
          o.uy = pc.newSimilarReg(s.uc[0], 'solid.uy');
          pc.vMulU16(o.ux!, s.uc[0], vm);
          pc.vInv255U16(o.uy!, vm);
          pc.vDiv255U16(o.ux!);
          pc.vAddI16(o.uy!, o.uy!, o.ux!);
          pc.vExpandAlpha16(o.uy!, o.uy!);
        }
      }

      // CMaskInit - RGBA32 - Solid - Plus
      // ---------------------------------

      else if (isPlus) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          solidPart.initSolidFlags(PixelFlags.kPC);

          o.px = s.pc[0];
        } else {
          // Xca = Sca * m
          // Xa  = Sa  * m
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.px = pc.newSimilarReg(s.pc[0], 'solid.px');
          pc.vMulU16(o.px!, s.uc[0], vm);
          pc.vDiv255U16(o.px!);
          pc.vPacksI16U8(o.px!, o.px!, o.px!);
        }
      }

      // CMaskInit - RGBA32 - Solid - Minus
      // ----------------------------------

      else if (isMinus) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = 0
          // Yca = Sca
          // Ya  = Sa
          if (useDa) {
            solidPart.initSolidFlags(PixelFlags.kUC);

            o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
            o.uy = s.uc[0];
            pc.vMov(o.ux!, o.uy!);
            pc.vZeroAlphaW(o.ux!, o.ux!);
          } else {
            solidPart.initSolidFlags(PixelFlags.kPC);

            o.px = pc.newSimilarReg(s.pc[0], 'solid.px');
            pc.vMov(o.px!, s.pc[0]);
            pc.vZeroAlphaB(o.px!, o.px!);
          }
        } else {
          // Xca = Sca
          // Xa  = 0
          // Yca = Sca
          // Ya  = Sa
          // M   = m       <Alpha channel is set to 256>
          // N   = 1 - m   <Alpha channel is set to 0  >
          if (useDa) {
            solidPart.initSolidFlags(PixelFlags.kUC);

            o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
            o.uy = pc.newSimilarReg(s.uc[0], 'solid.uy');
            o.vm = vm;
            o.vn = pc.newSimilarReg(s.uc[0], 'vn');

            pc.vZeroAlphaW(o.ux!, s.uc[0]);
            pc.vMov(o.uy!, s.uc[0]);

            pc.vInv255U16(o.vn!, o.vm!);
            pc.vZeroAlphaW(o.vm!, o.vm!);
            pc.vZeroAlphaW(o.vn!, o.vn!);
            pc.vFillAlpha255W(o.vm!, o.vm!);
          } else {
            solidPart.initSolidFlags(PixelFlags.kUC);

            o.ux = pc.newSimilarReg(s.uc[0], 'ux');
            o.vm = vm;
            o.vn = pc.newSimilarReg(s.uc[0], 'vn');
            pc.vZeroAlphaW(o.ux!, s.uc[0]);
            pc.vInv255U16(o.vn!, o.vm!);
          }
        }
      }

      // CMaskInit - RGBA32 - Solid - Modulate
      // -------------------------------------

      else if (isModulate) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = s.uc[0];
        } else {
          // Xca = Sca * m + (1 - m)
          // Xa  = Sa  * m + (1 - m)
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
          pc.vMulU16(o.ux!, s.uc[0], vm);
          pc.vDiv255U16(o.ux!);
          pc.vAddI16(o.ux!, o.ux!,
              pc.simdConstSimilarTo(ct.p_00FF00FF00FF00FF, Bcst.kNA, o.ux!));
          pc.vSubI16(o.ux!, o.ux!, vm);
        }
      }

      // CMaskInit - RGBA32 - Solid - Multiply
      // -------------------------------------

      else if (isMultiply) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          // Yca = Sca + (1 - Sa)
          // Ya  = Sa  + (1 - Sa)
          if (useDa) {
            solidPart.initSolidFlags(PixelFlags.kUC | PixelFlags.kUI);

            o.ux = s.uc[0];
            o.uy = pc.newSimilarReg(s.uc[0], 'solid.uy');

            pc.vMov(o.uy!, s.ui[0]);
            pc.vAddI16(o.uy!, o.uy!, o.ux!);
          }
          // Yca = Sca + (1 - Sa)
          // Ya  = Sa  + (1 - Sa)
          else {
            solidPart.initSolidFlags(PixelFlags.kUC | PixelFlags.kUI);

            o.uy = pc.newSimilarReg(s.uc[0], 'solid.uy');
            pc.vMov(o.uy!, s.ui[0]);
            pc.vAddI16(o.uy!, o.uy!, s.uc[0]);
          }
        } else {
          // Xca = Sca * m
          // Xa  = Sa  * m
          // Yca = Sca * m + (1 - Sa * m)
          // Ya  = Sa  * m + (1 - Sa * m)
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
          o.uy = pc.newSimilarReg(s.uc[0], 'solid.uy');

          pc.vMulU16(o.ux!, s.uc[0], vm);
          pc.vDiv255U16(o.ux!);
          pc.vSwizzleLoU16x4(o.uy!, o.ux!, swizzle4(3, 3, 3, 3));
          pc.vInv255U16(o.uy!, o.uy!);
          pc.vSwizzleU32x4(o.uy!, o.uy!, swizzle4(0, 0, 0, 0));
          pc.vAddI16(o.uy!, o.uy!, o.ux!);
        }
      }

      // CMaskInit - RGBA32 - Solid - Screen
      // -----------------------------------

      else if (isScreen) {
        if (pc.isArm64) {
          if (!hasMask) {
            // Xca = Sca
            // Xa  = Sa
            // Yca = 1 - Sca
            // Ya  = 1 - Sa
            solidPart.initSolidFlags(PixelFlags.kPC | PixelFlags.kImmutable);

            o.px = s.pc[0];
            o.py = pc.newSimilarReg(s.pc[0], 'solid.py');

            pc.vNotU32(o.py!, o.px!);
          } else {
            // Xca = Sca * m
            // Xa  = Sa  * m
            // Yca = 1 - (Sca * m)
            // Ya  = 1 - (Sa  * m)
            solidPart.initSolidFlags(PixelFlags.kPC | PixelFlags.kImmutable);

            o.px = pc.newSimilarReg(s.pc[0], 'solid.px');
            o.py = pc.newSimilarReg(s.pc[0], 'solid.py');

            pc.vMulwLoU8(o.px!, s.pc[0], vm);
            div255Pack(pc, o.px!, o.px!);
            pc.vSwizzleU32x4(o.px!, o.px!, swizzle4(0, 0, 0, 0));

            pc.vNotU32(o.py!, o.px!);
          }
        } else {
          if (!hasMask) {
            // Xca = Sca * 1 + 0.5 <Rounding>
            // Xa  = Sa  * 1 + 0.5 <Rounding>
            // Yca = 1 - Sca
            // Ya  = 1 - Sa

            solidPart.initSolidFlags(PixelFlags.kUC);

            o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
            o.uy = pc.newSimilarReg(s.uc[0], 'solid.uy');

            // NOTE: Upstream computes `uy` from `ux` before `ux` is
            // initialized (kept as upstream).
            pc.vInv255U16(o.uy!, o.ux!);
            pc.vSlliI16(o.ux!, s.uc[0], 8);
            pc.vSubI16(o.ux!, o.ux!, s.uc[0]);
            pc.vAddI16(o.ux!, o.ux!,
                pc.simdConstSimilarTo(ct.p_0080008000800080, Bcst.kNA, o.ux!));
          } else {
            // Xca = Sca * m + 0.5 <Rounding>
            // Xa  = Sa  * m + 0.5 <Rounding>
            // Yca = 1 - (Sca * m)
            // Ya  = 1 - (Sa  * m)
            solidPart.initSolidFlags(PixelFlags.kUC);

            o.ux = pc.newSimilarReg(s.uc[0], 'solid.ux');
            o.uy = pc.newSimilarReg(s.uc[0], 'solid.uy');

            pc.vMulU16(o.uy!, s.uc[0], vm);
            pc.vDiv255U16(o.uy!);
            pc.vSlliI16(o.ux!, o.uy!, 8);
            pc.vSubI16(o.ux!, o.ux!, o.uy!);
            pc.vAddI16(o.ux!, o.ux!,
                pc.simdConstSimilarTo(ct.p_0080008000800080, Bcst.kNA, o.ux!));
            pc.vInv255U16(o.uy!, o.uy!);
          }
        }
      }

      // CMaskInit - RGBA32 - Solid - LinearBurn & Difference & Exclusion
      // ----------------------------------------------------------------

      else if (isLinearBurn || isDifference || isExclusion) {
        if (!hasMask) {
          // Xca = Sca
          // Xa  = Sa
          // Yca = Sa
          // Ya  = Sa
          solidPart.initSolidFlags(PixelFlags.kUC | PixelFlags.kUA);

          o.ux = s.uc[0];
          o.uy = s.ua[0];
        } else {
          // Xca = Sca * m
          // Xa  = Sa  * m
          // Yca = Sa  * m
          // Ya  = Sa  * m
          solidPart.initSolidFlags(PixelFlags.kUC);

          o.ux = pc.newSimilarReg(s.uc[0], 'ux');
          o.uy = pc.newSimilarReg(s.uc[0], 'uy');

          pc.vMulU16(o.ux!, s.uc[0], vm);
          pc.vDiv255U16(o.ux!);
          pc.vSwizzleLoU16x4(o.uy!, o.ux!, swizzle4(3, 3, 3, 3));
          pc.vSwizzleU32x4(o.uy!, o.uy!, swizzle4(0, 0, 0, 0));
        }
      }

      // CMaskInit - RGBA32 - Solid - TypeA (Non-Opaque)
      // -----------------------------------------------

      else if ((compOpFlags & CompOpFlags.kTypeA) != 0 && hasMask) {
        // Multiply the source pixel with the mask if `TypeA`.
        solidPart.initSolidFlags(PixelFlags.kUC);

        final pre = _solidPre;
        pre.setCount(1);
        pre.uc.init([pc.newSimilarReg(s.uc[0], 'pre.uc')]);

        pc.vMulU16(pre.uc[0], s.uc[0], vm);
        pc.vDiv255U16(pre.uc[0]);
      }

      // CMaskInit - RGBA32 - Solid - No Optimizations
      // ---------------------------------------------

      else {
        // No optimization. The compositor will simply use the mask provided.
        _mask.vm = vm;
      }
    } else {
      _mask.vm = vm;

      // CMaskInit - RGBA32 - NonSolid - SrcCopy
      // ---------------------------------------

      if (isSrcCopy) {
        if (hasMask) {
          _mask.vn = pc.newSimilarReg(vm, 'vn');
          if (coverageFormat == PixelCoverageFormat.kPacked) {
            pc.vNotU32(_mask.vn!, vm);
          } else {
            pc.vInv255U16(_mask.vn!, vm);
          }
        }
      }
    }

    _cMaskLoopInit(hasMask ? CMaskLoopType.kVariant : CMaskLoopType.kOpaque);
  }

  void cMaskFiniRgba32() {
    if (srcPart.isSolid) {
      _solidOpt.reset();
      _solidPre.reset();
    } else {
      // TODO: [JIT] ???
    }

    _mask.reset();
    _cMaskLoopFini();
  }

  void cMaskProcRgba32Vec(
      Pixel out, PixelCount n, int flags, PixelPredicate predicate) {
    final hasMask = isLoopCMask;

    final vw = pc.vecWidthOfPixels(DataWidth.k64, n);
    final fullN = pc.vecCountOf_(DataWidth.k64, n);
    final useHi = n > 1 ? 1 : 0;

    out.setCount(n);

    if (srcPart.isSolid) {
      final d = Pixel.named('d', pixelType);
      final o = _solidOpt;

      final xv = VecArray();
      final yv = VecArray();
      final zv = VecArray();
      pc.newVecArray(xv, fullN, vw, 'x');
      pc.newVecArray(yv, fullN, vw, 'y');
      pc.newVecArray(zv, fullN, vw, 'z');

      final useDa = hasDa;

      // CMaskProc - RGBA32 - SrcCopy
      // ----------------------------

      if (isSrcCopy) {
        if (!hasMask) {
          // Dca' = Xca
          // Da'  = Xa
          out.pc.initFrom(VecArray.from1(o.px!).cloneAs(vw));
          out.makeImmutable();
        } else {
          if (pc.isArm64) {
            dstFetch(d, n, PixelFlags.kPC, predicate);

            mulU8Widen(pc, xv, d.pc, o.vn!, n * 4);
            pc.vAddU16(xv, xv, o.ux!);
            combineDiv255AndOutRGBA32(pc, out, flags, xv);
          } else {
            // Dca' = Xca + Dca.(1 - m)
            // Da'  = Xa  + Da .(1 - m)
            dstFetch(d, n, PixelFlags.kUC, predicate);
            final dv = d.uc;

            final sUx = o.ux!.cloneAs(dv[0]);
            final sVn = o.vn!.cloneAs(dv[0]);

            pc.vMulU16(dv, dv, sVn);
            pc.vAddI16(dv, dv, sUx);
            pc.vMul257HiU16(dv, dv);
            out.uc.initFrom(dv);
          }
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - SrcOver & Screen
      // -------------------------------------

      if (isSrcOver || isScreen) {
        if (pc.isArm64) {
          dstFetch(d, n, PixelFlags.kPC, predicate);

          mulU8Widen(pc, xv, d.pc, o.py!, n * 4);
          div255Pack(pc, d.pc, xv);
          pc.vAddU8(d.pc, d.pc, o.px!);
          out.pc.initFrom(d.pc);
        } else {
          // Dca' = Xca + Dca.Yca
          // Da'  = Xa  + Da .Ya
          dstFetch(d, n, PixelFlags.kUC, predicate);
          final dv = d.uc;

          final sUx = o.ux!.cloneAs(dv[0]);
          final sUy = o.uy!.cloneAs(dv[0]);

          pc.vMulU16(dv, dv, sUy);
          pc.vAddI16(dv, dv, sUx);
          pc.vMul257HiU16(dv, dv);

          out.uc.initFrom(dv);
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - SrcIn
      // --------------------------

      if (isSrcIn) {
        // Dca' = Xca.Da
        // Da'  = Xa .Da
        if (!hasMask) {
          dstFetch(d, n, PixelFlags.kUA, predicate);
          final dv = d.ua;

          final sUx = o.ux!.cloneAs(dv[0]);

          pc.vMulU16(dv, dv, sUx);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }
        // Dca' = Xca.Da + Dca.(1 - m)
        // Da'  = Xa .Da + Da .(1 - m)
        else {
          dstFetch(d, n, PixelFlags.kUC | PixelFlags.kUA, predicate);
          final dv = d.uc;
          final da = d.ua;

          final sUx = o.ux!.cloneAs(dv[0]);
          final sVn = o.vn!.cloneAs(dv[0]);

          pc.vMulU16(dv, dv, sVn);
          pc.vMaddU16(dv, da, sUx, dv);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - SrcOut
      // ---------------------------

      if (isSrcOut) {
        // Dca' = Xca.(1 - Da)
        // Da'  = Xa .(1 - Da)
        if (!hasMask) {
          dstFetch(d, n, PixelFlags.kUI, predicate);
          final dv = d.ui;

          final sUx = o.ux!.cloneAs(dv[0]);

          pc.vMulU16(dv, dv, sUx);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }
        // Dca' = Xca.(1 - Da) + Dca.(1 - m)
        // Da'  = Xa .(1 - Da) + Da .(1 - m)
        else {
          dstFetch(d, n, PixelFlags.kUC, predicate);
          final dv = d.uc;

          final sUx = o.ux!.cloneAs(dv[0]);
          final sVn = o.vn!.cloneAs(dv[0]);

          pc.vExpandAlpha16(xv, dv, useHi);
          pc.vInv255U16(xv, xv);
          pc.vMulU16(xv, xv, sUx);
          pc.vMulU16(dv, dv, sVn);
          pc.vAddI16(dv, dv, xv);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - SrcAtop
      // ----------------------------

      if (isSrcAtop) {
        // Dca' = Xca.Da + Dca.Yca
        // Da'  = Xa .Da + Da .Ya
        dstFetch(d, n, PixelFlags.kUC, predicate);
        final dv = d.uc;

        final sUx = o.ux!.cloneAs(dv[0]);
        final sUy = o.uy!.cloneAs(dv[0]);

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vMulU16(dv, dv, sUy);
        pc.vMulU16(xv, xv, sUx);

        pc.vAddI16(dv, dv, xv);
        pc.vDiv255U16(dv);

        out.uc.initFrom(dv);
        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - Dst
      // ------------------------

      if (isDstCopy) {
        // Dca' = Dca
        // Da'  = Da
        throw StateError('not reached');
      }

      // CMaskProc - RGBA32 - DstOver
      // ----------------------------

      if (isDstOver) {
        // Dca' = Xca.(1 - Da) + Dca
        // Da'  = Xa .(1 - Da) + Da
        dstFetch(d, n, PixelFlags.kPC | PixelFlags.kUI, predicate);
        final dv = d.ui;

        final sUx = o.ux!.cloneAs(dv[0]);

        pc.vMulU16(dv, dv, sUx);
        pc.vDiv255U16(dv);

        var dh = _xPackPixels(pc, dv, n, 'd');
        dh = dh.cloneAs(vecWidthOfReg(d.pc[0]));
        pc.vAddI32(dh, dh, d.pc);

        out.pc.initFrom(dh);
        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - DstIn & DstOut
      // -----------------------------------

      if (isDstIn || isDstOut) {
        // Dca' = Xca.Dca
        // Da'  = Xa .Da
        dstFetch(d, n, PixelFlags.kUC, predicate);
        final dv = d.uc;

        final sUx = o.ux!.cloneAs(dv[0]);

        pc.vMulU16(dv, dv, sUx);
        pc.vDiv255U16(dv);

        out.uc.initFrom(dv);
        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - DstAtop | Xor | Multiply
      // ---------------------------------------------

      if (isDstAtop || isXor || isMultiply) {
        if (useDa) {
          // Dca' = Xca.(1 - Da) + Dca.Yca
          // Da'  = Xa .(1 - Da) + Da .Ya
          dstFetch(d, n, PixelFlags.kUC, predicate);
          final dv = d.uc;

          final sUx = o.ux!.cloneAs(dv[0]);
          final sUy = o.uy!.cloneAs(dv[0]);

          pc.vExpandAlpha16(xv, dv, useHi);
          pc.vMulU16(dv, dv, sUy);
          pc.vInv255U16(xv, xv);
          pc.vMulU16(xv, xv, sUx);

          pc.vAddI16(dv, dv, xv);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        } else {
          // Dca' = Dca.Yca
          // Da'  = Da .Ya
          dstFetch(d, n, PixelFlags.kUC, predicate);
          final dv = d.uc;

          final sUy = o.uy!.cloneAs(dv[0]);

          pc.vMulU16(dv, dv, sUy);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - Plus
      // -------------------------

      if (isPlus) {
        // Dca' = Clamp(Dca + Sca)
        // Da'  = Clamp(Da  + Sa )
        dstFetch(d, n, PixelFlags.kPC, predicate);
        final dv = d.pc;

        final sPx = o.px!.cloneAs(dv[0]);

        pc.vAddsU8(dv, dv, sPx);

        out.pc.initFrom(dv);
        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - Minus
      // --------------------------

      if (isMinus) {
        if (!hasMask) {
          if (useDa) {
            // Dca' = Clamp(Dca - Xca) + Yca.(1 - Da)
            // Da'  = Da + Ya.(1 - Da)
            dstFetch(d, n, PixelFlags.kUC, predicate);
            final dv = d.uc;

            final sUx = o.ux!.cloneAs(dv[0]);
            final sUy = o.uy!.cloneAs(dv[0]);

            pc.vExpandAlpha16(xv, dv, useHi);
            pc.vInv255U16(xv, xv);
            pc.vMulU16(xv, xv, sUy);
            pc.vSubsU16(dv, dv, sUx);
            pc.vDiv255U16(xv);

            pc.vAddI16(dv, dv, xv);
            out.uc.initFrom(dv);
          } else {
            // Dca' = Clamp(Dca - Xca)
            // Da'  = <unchanged>
            dstFetch(d, n, PixelFlags.kPC, predicate);
            final dh = d.pc;

            final sPx = o.px!.cloneAs(dh[0]);

            pc.vSubsU8(dh, dh, sPx);
            out.pc.initFrom(dh);
          }
        } else {
          if (useDa) {
            // Dca' = (Clamp(Dca - Xca) + Yca.(1 - Da)).m + Dca.(1 - m)
            // Da'  = Da + Ya.(1 - Da)
            dstFetch(d, n, PixelFlags.kUC, predicate);
            final dv = d.uc;

            final sUx = o.ux!.cloneAs(dv[0]);
            final sUy = o.uy!.cloneAs(dv[0]);
            final sVn = o.vn!.cloneAs(dv[0]);
            final sVm = o.vm!.cloneAs(dv[0]);

            pc.vExpandAlpha16(xv, dv, useHi);
            pc.vInv255U16(xv, xv);
            pc.vMulU16(yv, dv, sVn);
            pc.vSubsU16(dv, dv, sUx);
            pc.vMulU16(xv, xv, sUy);
            pc.vDiv255U16(xv);
            pc.vAddI16(dv, dv, xv);
            pc.vMulU16(dv, dv, sVm);

            pc.vAddI16(dv, dv, yv);
            pc.vDiv255U16(dv);
            out.uc.initFrom(dv);
          } else {
            // Dca' = Clamp(Dca - Xca).m + Dca.(1 - m)
            // Da'  = <unchanged>
            dstFetch(d, n, PixelFlags.kUC, predicate);
            final dv = d.uc;

            final sUx = o.ux!.cloneAs(dv[0]);
            final sVn = o.vn!.cloneAs(dv[0]);
            final sVm = o.vm!.cloneAs(dv[0]);

            pc.vMulU16(yv, dv, sVn);
            pc.vSubsU16(dv, dv, sUx);
            pc.vMulU16(dv, dv, sVm);

            pc.vAddI16(dv, dv, yv);
            pc.vDiv255U16(dv);
            out.uc.initFrom(dv);
          }
        }

        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - Modulate
      // -----------------------------

      if (isModulate) {
        dstFetch(d, n, PixelFlags.kUC, predicate);
        final dv = d.uc;

        final sUx = o.ux!.cloneAs(dv[0]);

        // Dca' = Dca.Xca
        // Da'  = Da .Xa
        pc.vMulU16(dv, dv, sUx);
        pc.vDiv255U16(dv);

        if (!useDa) pc.vFillAlpha255W(dv, dv);

        out.uc.initFrom(dv);
        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - Darken & Lighten
      // -------------------------------------

      if (isDarken || isLighten) {
        // Dca' = minmax(Dca + Xca.(1 - Da), Xca + Dca.Yca)
        // Da'  = Xa + Da.Ya
        dstFetch(d, n, PixelFlags.kUC, predicate);
        final dv = d.uc;

        final sUx = o.ux!.cloneAs(dv[0]);
        final sUy = o.uy!.cloneAs(dv[0]);

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vInv255U16(xv, xv);
        pc.vMulU16(xv, xv, sUx);
        pc.vDiv255U16(xv);
        pc.vAddI16(xv, xv, dv);
        pc.vMulU16(dv, dv, sUy);
        pc.vDiv255U16(dv);
        pc.vAddI16(dv, dv, sUx);

        if (isDarken) {
          pc.vMinU8(dv, dv, xv);
        } else {
          pc.vMaxU8(dv, dv, xv);
        }

        out.uc.initFrom(dv);
        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - LinearBurn
      // -------------------------------

      if (isLinearBurn) {
        // Dca' = Dca + Xca - Yca.Da
        // Da'  = Da  + Xa  - Ya .Da
        dstFetch(d, n, PixelFlags.kUC, predicate);
        final dv = d.uc;

        final sUx = o.ux!.cloneAs(dv[0]);
        final sUy = o.uy!.cloneAs(dv[0]);

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vMulU16(xv, xv, sUy);
        pc.vAddI16(dv, dv, sUx);
        pc.vDiv255U16(xv);
        pc.vSubsU16(dv, dv, xv);

        out.uc.initFrom(dv);
        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - Difference
      // -------------------------------

      if (isDifference) {
        // Dca' = Dca + Sca - 2.min(Sca.Da, Dca.Sa)
        // Da'  = Da  + Sa  -   min(Sa .Da, Da .Sa)
        dstFetch(d, n, PixelFlags.kUC, predicate);
        final dv = d.uc;

        final sUx = o.ux!.cloneAs(dv[0]);
        final sUy = o.uy!.cloneAs(dv[0]);

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vMulU16(yv, sUy, dv);
        pc.vMulU16(xv, xv, sUx);
        pc.vAddI16(dv, dv, sUx);
        pc.vMinU16(yv, yv, xv);
        pc.vDiv255U16(yv);
        pc.vSubI16(dv, dv, yv);
        pc.vZeroAlphaW(yv, yv);
        pc.vSubI16(dv, dv, yv);

        out.uc.initFrom(dv);
        satisfyPixels(pc, out, flags);
        return;
      }

      // CMaskProc - RGBA32 - Exclusion
      // ------------------------------

      if (isExclusion) {
        // Dca' = Dca + Xca - 2.Xca.Dca
        // Da'  = Da + Xa - Xa.Da
        dstFetch(d, n, PixelFlags.kUC, predicate);
        final dv = d.uc;

        final sUx = o.ux!.cloneAs(dv[0]);

        pc.vMulU16(xv, dv, sUx);
        pc.vAddI16(dv, dv, sUx);
        pc.vDiv255U16(xv);
        pc.vSubI16(dv, dv, xv);
        pc.vZeroAlphaW(xv, xv);
        pc.vSubI16(dv, dv, xv);

        out.uc.initFrom(dv);
        satisfyPixels(pc, out, flags);
        return;
      }
    }

    final vm = VecArray();
    if (_mask.vm != null) {
      vm.init([_mask.vm!]);
    }

    vMaskProcRgba32Vec(
        out, n, flags, vm, PixelCoverageFlags.kImmutable, predicate);
  }

  // bl::Pipeline::JIT::CompOpPart - VMask - RGBA32 (Vec)
  // ====================================================

  void vMaskProcRgba32Vec(Pixel out, PixelCount n, int flags, VecArray vm_,
      int coverageFlags, PixelPredicate predicate) {
    final vw = pc.vecWidthOfPixels(DataWidth.k64, n);
    final fullN = pc.vecCountOf_(DataWidth.k64, n);

    final useHi = n > 1 ? 1 : 0;
    final nSplit = fullN == 1 ? 1 : 2;

    final vm = vm_.cloneAs(vw);
    final hasMask = !vm.isEmpty;

    final useDa = hasDa;
    var useSa = hasSa || isLoopCMask || hasMask;

    final xv = VecArray();
    final yv = VecArray();
    final zv = VecArray();
    pc.newVecArray(xv, fullN, vw, 'x');
    pc.newVecArray(yv, fullN, vw, 'y');
    pc.newVecArray(zv, fullN, vw, 'z');

    final d = Pixel.named('d', PixelType.kRGBA32);
    final s = Pixel.named('s', PixelType.kRGBA32);

    out.setCount(n);

    // VMaskProc - RGBA32 - SrcCopy
    // ----------------------------

    if (isSrcCopy) {
      // Composition:
      //   Da - Optional.
      //   Sa - Optional.

      if (!hasMask) {
        // Dca' = Sca
        // Da'  = Sa
        srcFetch(out, n, flags, predicate);
      } else {
        // Dca' = Sca.m + Dca.(1 - m)
        // Da'  = Sa .m + Da .(1 - m)
        if (pc.isArm64) {
          srcFetch(s, n, PixelFlags.kPC | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kPC, predicate);

          final vs = s.pc;
          final vd = d.pc;
          final vn = VecArray();

          mulU8Widen(pc, xv, vs, vm, n * 4);
          vMaskProcRgba32InvertMask(vn, vm, coverageFlags);

          maddU8Widen(pc, xv, vd, vn, n * 4);
          vMaskProcRgba32InvertDone(vn, vm, coverageFlags);

          combineDiv255AndOutRGBA32(pc, out, flags, xv);
        } else {
          srcFetch(s, n, PixelFlags.kUC, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final vs = s.uc;
          final vd = d.uc;

          pc.vMulU16(vs, vs, vm);

          final vn = VecArray();
          vMaskProcRgba32InvertMask(vn, vm, coverageFlags);

          pc.vMulU16(vd, vd, vn);
          pc.vAddI16(vd, vd, vs);
          vMaskProcRgba32InvertDone(vn, vm, coverageFlags);

          pc.vDiv255U16(vd);
          out.uc.initFrom(vd);
        }
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - SrcOver
    // ----------------------------

    if (isSrcOver) {
      // Composition:
      //   Da - Optional.
      //   Sa - Required, otherwise SRC_COPY.

      if (pc.isArm64) {
        if (!hasMask) {
          srcFetch(
              s,
              n,
              PixelFlags.kPC | PixelFlags.kPI | PixelFlags.kImmutable,
              predicate);
          dstFetch(d, n, PixelFlags.kPC, predicate);

          mulU8Widen(pc, xv, d.pc, s.pi, n * 4);
          div255Pack(pc, d.pc, xv);
          pc.vAddU8(d.pc, d.pc, s.pc);
          out.pc.initFrom(d.pc);
        } else {
          srcFetch(s, n, PixelFlags.kPC | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kPC, predicate);

          final xvHalf = xv.half();
          final yvHalf = yv.half();

          mulU8Widen(pc, xv, s.pc, vm, n * 4);
          div255Pack(pc, xvHalf, xv);

          pc.vSwizzlevU8(
              yvHalf,
              xvHalf,
              pc.simdVecConstSimilarTo(
                  ct.swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000,
                  Bcst.kNA,
                  yvHalf));
          pc.vNotU32(yvHalf, yvHalf);

          mulU8Widen(pc, zv, d.pc, yvHalf, n * 4);
          div255Pack(pc, d.pc, zv);
          pc.vAddU8(d.pc, d.pc, xvHalf);
          out.pc.initFrom(d.pc);
        }
      } else {
        if (!hasMask) {
          // Dca' = Sca + Dca.(1 - Sa)
          // Da'  = Sa  + Da .(1 - Sa)
          srcFetch(
              s,
              n,
              PixelFlags.kPC | PixelFlags.kUI | PixelFlags.kImmutable,
              predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final uv = s.ui;
          final dv = d.uc;

          pc.vMulU16(dv, dv, uv);
          pc.vDiv255U16(dv);

          var dh = _xPackPixels(pc, dv, n, 'd');
          dh = dh.cloneAs(vecWidthOfReg(s.pc[0]));
          pc.vAddI32(dh, dh, s.pc);

          out.pc.initFrom(dh);
        } else {
          // Dca' = Sca.m + Dca.(1 - Sa.m)
          // Da'  = Sa .m + Da .(1 - Sa.m)
          srcFetch(s, n, PixelFlags.kUC, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vMulU16(sv, sv, vm);
          pc.vDiv255U16(sv);

          pc.vExpandAlpha16(xv, sv, useHi);
          pc.vInv255U16(xv, xv);
          pc.vMulU16(dv, dv, xv);
          pc.vDiv255U16(dv);

          pc.vAddI16(dv, dv, sv);
          out.uc.initFrom(dv);
        }
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - SrcIn
    // --------------------------

    if (isSrcIn) {
      // Composition:
      //   Da - Required, otherwise SRC_COPY.
      //   Sa - Optional.

      if (!hasMask) {
        // Dca' = Sca.Da
        // Da'  = Sa .Da
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUA, predicate);

        final sv = s.uc;
        final dv = d.ua;

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      } else {
        // Dca' = Sca.m.Da + Dca.(1 - m)
        // Da'  = Sa .m.Da + Da .(1 - m)
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final dv = d.uc;

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vMulU16(xv, xv, sv);
        pc.vDiv255U16(xv);
        pc.vMulU16(xv, xv, vm);

        final vn = VecArray();
        vMaskProcRgba32InvertMask(vn, vm, coverageFlags);

        pc.vMulU16(dv, dv, vn);
        vMaskProcRgba32InvertDone(vn, vm, coverageFlags);

        pc.vAddI16(dv, dv, xv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - SrcOut
    // ---------------------------

    if (isSrcOut) {
      // Composition:
      //   Da - Required, otherwise CLEAR.
      //   Sa - Optional.

      if (!hasMask) {
        // Dca' = Sca.(1 - Da)
        // Da'  = Sa .(1 - Da)
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUI, predicate);

        final sv = s.uc;
        final dv = d.ui;

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      } else {
        // Dca' = Sca.(1 - Da).m + Dca.(1 - m)
        // Da'  = Sa .(1 - Da).m + Da .(1 - m)
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final dv = d.uc;

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vInv255U16(xv, xv);

        pc.vMulU16(xv, xv, sv);
        pc.vDiv255U16(xv);
        pc.vMulU16(xv, xv, vm);

        final vn = VecArray();
        vMaskProcRgba32InvertMask(vn, vm, coverageFlags);

        pc.vMulU16(dv, dv, vn);
        vMaskProcRgba32InvertDone(vn, vm, coverageFlags);

        pc.vAddI16(dv, dv, xv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - SrcAtop
    // ----------------------------

    if (isSrcAtop) {
      // Composition:
      //   Da - Required.
      //   Sa - Required.

      if (!hasMask) {
        // Dca' = Sca.Da + Dca.(1 - Sa)
        // Da'  = Sa .Da + Da .(1 - Sa) = Da
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kUI | PixelFlags.kImmutable,
            predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final uv = s.ui;
        final dv = d.uc;

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vMulU16(dv, dv, uv);
        pc.vMulU16(xv, xv, sv);
        pc.vAddI16(dv, dv, xv);
        pc.vDiv255U16(dv);

        out.uc.initFrom(dv);
      } else {
        // Dca' = Sca.Da.m + Dca.(1 - Sa.m)
        // Da'  = Sa .Da.m + Da .(1 - Sa.m) = Da
        srcFetch(s, n, PixelFlags.kUC, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final dv = d.uc;

        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);

        pc.vExpandAlpha16(xv, sv, useHi);
        pc.vInv255U16(xv, xv);
        pc.vExpandAlpha16(yv, dv, useHi);
        pc.vMulU16(dv, dv, xv);
        pc.vMulU16(yv, yv, sv);
        pc.vAddI16(dv, dv, yv);
        pc.vDiv255U16(dv);

        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Dst
    // ------------------------

    if (isDstCopy) {
      // Dca' = Dca
      // Da'  = Da
      throw StateError('not reached');
    }

    // VMaskProc - RGBA32 - DstOver
    // ----------------------------

    if (isDstOver) {
      // Composition:
      //   Da - Required, otherwise DST_COPY.
      //   Sa - Optional.

      if (!hasMask) {
        // Dca' = Dca + Sca.(1 - Da)
        // Da'  = Da  + Sa .(1 - Da)
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kPC | PixelFlags.kUI, predicate);

        final sv = s.uc;
        final dv = d.ui;

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);

        var dh = _xPackPixels(pc, dv, n, 'd');
        dh = dh.cloneAs(vecWidthOfReg(d.pc[0]));
        pc.vAddI32(dh, dh, d.pc);

        out.pc.initFrom(dh);
      } else {
        // Dca' = Dca + Sca.m.(1 - Da)
        // Da'  = Da  + Sa .m.(1 - Da)
        srcFetch(s, n, PixelFlags.kUC, predicate);
        dstFetch(d, n, PixelFlags.kPC | PixelFlags.kUI, predicate);

        final sv = s.uc;
        final dv = d.ui;

        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);

        var dh = _xPackPixels(pc, dv, n, 'd');
        dh = dh.cloneAs(vecWidthOfReg(d.pc[0]));
        pc.vAddI32(dh, dh, d.pc);

        out.pc.initFrom(dh);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - DstIn
    // --------------------------

    if (isDstIn) {
      // Composition:
      //   Da - Optional.
      //   Sa - Required, otherwise DST_COPY.

      if (!hasMask) {
        // Dca' = Dca.Sa
        // Da'  = Da .Sa
        srcFetch(s, n, PixelFlags.kUA | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.ua;
        final dv = d.uc;

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      } else {
        // Dca' = Dca.(1 - m.(1 - Sa))
        // Da'  = Da .(1 - m.(1 - Sa))
        srcFetch(s, n, PixelFlags.kUI, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.ui;
        final dv = d.uc;

        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
        pc.vInv255U16(sv, sv);

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - DstOut
    // ---------------------------

    if (isDstOut) {
      // Composition:
      //   Da - Optional.
      //   Sa - Required, otherwise CLEAR.

      if (!hasMask) {
        // Dca' = Dca.(1 - Sa)
        // Da'  = Da .(1 - Sa)
        srcFetch(s, n, PixelFlags.kUI | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.ui;
        final dv = d.uc;

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      } else {
        // Dca' = Dca.(1 - Sa.m)
        // Da'  = Da .(1 - Sa.m)
        srcFetch(s, n, PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.ua;
        final dv = d.uc;

        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
        pc.vInv255U16(sv, sv);

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      if (!useDa) fillAlphaChannel(pc, out);
      return;
    }

    // VMaskProc - RGBA32 - DstAtop
    // ----------------------------

    if (isDstAtop) {
      // Composition:
      //   Da - Required.
      //   Sa - Required.

      if (!hasMask) {
        // Dca' = Dca.Sa + Sca.(1 - Da)
        // Da'  = Da .Sa + Sa .(1 - Da)
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kUA | PixelFlags.kImmutable,
            predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final uv = s.ua;
        final dv = d.uc;

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vMulU16(dv, dv, uv);
        pc.vInv255U16(xv, xv);
        pc.vMulU16(xv, xv, sv);

        pc.vAddI16(dv, dv, xv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      } else {
        // Dca' = Dca.(1 - m.(1 - Sa)) + Sca.m.(1 - Da)
        // Da'  = Da .(1 - m.(1 - Sa)) + Sa .m.(1 - Da)
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kUI, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final uv = s.ui;
        final dv = d.uc;

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vMulU16(sv, sv, vm);
        pc.vMulU16(uv, uv, vm);

        pc.vDiv255U16(sv);
        pc.vDiv255U16(uv);
        pc.vInv255U16(xv, xv);
        pc.vInv255U16(uv, uv);
        pc.vMulU16(xv, xv, sv);
        pc.vMulU16(dv, dv, uv);

        pc.vAddI16(dv, dv, xv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Xor
    // ------------------------

    if (isXor) {
      // Composition:
      //   Da - Required.
      //   Sa - Required.

      if (!hasMask) {
        // Dca' = Dca.(1 - Sa) + Sca.(1 - Da)
        // Da'  = Da .(1 - Sa) + Sa .(1 - Da)
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kUI | PixelFlags.kImmutable,
            predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final uv = s.ui;
        final dv = d.uc;

        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vMulU16(dv, dv, uv);
        pc.vInv255U16(xv, xv);
        pc.vMulU16(xv, xv, sv);

        pc.vAddI16(dv, dv, xv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      } else {
        // Dca' = Dca.(1 - Sa.m) + Sca.m.(1 - Da)
        // Da'  = Da .(1 - Sa.m) + Sa .m.(1 - Da)
        srcFetch(s, n, PixelFlags.kUC, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final dv = d.uc;

        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);

        pc.vExpandAlpha16(xv, sv, useHi);
        pc.vExpandAlpha16(yv, dv, useHi);
        pc.vInv255U16(xv, xv);
        pc.vInv255U16(yv, yv);
        pc.vMulU16(dv, dv, xv);
        pc.vMulU16(sv, sv, yv);

        pc.vAddI16(dv, dv, sv);
        pc.vDiv255U16(dv);
        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Plus
    // -------------------------

    if (isPlus) {
      if (!hasMask) {
        // Dca' = Clamp(Dca + Sca)
        // Da'  = Clamp(Da  + Sa )
        srcFetch(s, n, PixelFlags.kPC | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kPC, predicate);

        final sh = s.pc;
        final dh = d.pc;

        pc.vAddsU8(dh, dh, sh);
        out.pc.initFrom(dh);
      } else {
        // Dca' = Clamp(Dca + Sca.m)
        // Da'  = Clamp(Da  + Sa .m)
        srcFetch(s, n, PixelFlags.kUC, predicate);
        dstFetch(d, n, PixelFlags.kPC, predicate);

        final sv = s.uc;
        final dh = d.pc;

        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);

        final sh = _xPackPixels(pc, sv, n, 's');
        pc.vAddsU8(dh, dh, sh.cloneAs(vecWidthOfReg(dh[0])));

        out.pc.initFrom(dh);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Minus
    // --------------------------

    if (isMinus) {
      if (!hasMask) {
        // Dca' = Clamp(Dca - Sca) + Sca.(1 - Da)
        // Da'  = Da + Sa.(1 - Da)
        if (useDa) {
          srcFetch(s, n, PixelFlags.kUC, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vExpandAlpha16(xv, dv, useHi);
          pc.vInv255U16(xv, xv);
          pc.vMulU16(xv, xv, sv);
          pc.vZeroAlphaW(sv, sv);
          pc.vDiv255U16(xv);

          pc.vSubsU16(dv, dv, sv);
          pc.vAddI16(dv, dv, xv);
          out.uc.initFrom(dv);
        }
        // Dca' = Clamp(Dca - Sca)
        // Da'  = <unchanged>
        else {
          srcFetch(s, n, PixelFlags.kPC, predicate);
          dstFetch(d, n, PixelFlags.kPC, predicate);

          final sh = s.pc;
          final dh = d.pc;

          pc.vZeroAlphaB(sh, sh);
          pc.vSubsU8(dh, dh, sh);

          out.pc.initFrom(dh);
        }
      } else {
        // Dca' = (Clamp(Dca - Sca) + Sca.(1 - Da)).m + Dca.(1 - m)
        // Da'  = Da + Sa.m(1 - Da)
        if (useDa) {
          srcFetch(s, n, PixelFlags.kUC, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vExpandAlpha16(xv, dv, useHi);
          pc.vMov(yv, dv);
          pc.vInv255U16(xv, xv);
          pc.vSubsU16(dv, dv, sv);
          pc.vMulU16(sv, sv, xv);

          pc.vZeroAlphaW(dv, dv);
          pc.vDiv255U16(sv);
          pc.vAddI16(dv, dv, sv);
          pc.vMulU16(dv, dv, vm);

          pc.vZeroAlphaW(vm, vm);
          pc.vInv255U16(vm, vm);

          pc.vMulU16(yv, yv, vm);

          if ((coverageFlags & PixelCoverageFlags.kImmutable) != 0) {
            pc.vInv255U16(vm[0], vm[0]);
            pc.vSwizzleU32x4(vm[0], vm[0], swizzle4(2, 2, 0, 0));
          }

          pc.vAddI16(dv, dv, yv);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }
        // Dca' = Clamp(Dca - Sca).m + Dca.(1 - m)
        // Da'  = <unchanged>
        else {
          srcFetch(s, n, PixelFlags.kUC, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vInv255U16(xv, vm);
          pc.vZeroAlphaW(sv, sv);

          pc.vMulU16(xv, xv, dv);
          pc.vSubsU16(dv, dv, sv);
          pc.vMulU16(dv, dv, vm);

          pc.vAddI16(dv, dv, xv);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Modulate
    // -----------------------------

    if (isModulate) {
      final dv = d.uc;
      final sv = s.uc;

      if (!hasMask) {
        // Dca' = Dca.Sca
        // Da'  = Da .Sa
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);
      } else {
        // Dca' = Dca.(Sca.m + 1 - m)
        // Da'  = Da .(Sa .m + 1 - m)
        srcFetch(s, n, PixelFlags.kUC, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
        pc.vAddI16(
            sv, sv, pc.simdConstSimilarTo(ct.p_00FF00FF00FF00FF, Bcst.kNA, sv));
        pc.vSubI16(sv, sv, vm);
        pc.vMulU16(dv, dv, sv);
        pc.vDiv255U16(dv);

        out.uc.initFrom(dv);
      }

      if (!useDa) pc.vFillAlpha255W(dv, dv);

      out.uc.initFrom(dv);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Multiply
    // -----------------------------

    if (isMultiply) {
      if (!hasMask) {
        if (useDa && useSa) {
          // Dca' = Dca.(Sca + 1 - Sa) + Sca.(1 - Da)
          // Da'  = Da .(Sa  + 1 - Sa) + Sa .(1 - Da)
          srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          // SPLIT.
          for (var i = 0; i < nSplit; i++) {
            final sh = sv.evenOdd(i);
            final dh = dv.evenOdd(i);
            final xh = xv.evenOdd(i);
            final yh = yv.evenOdd(i);

            pc.vExpandAlpha16(yh, sh, useHi);
            pc.vExpandAlpha16(xh, dh, useHi);
            pc.vInv255U16(yh, yh);
            pc.vAddI16(yh, yh, sh);
            pc.vInv255U16(xh, xh);
            pc.vMulU16(dh, dh, yh);
            pc.vMulU16(xh, xh, sh);
            pc.vAddI16(dh, dh, xh);
          }

          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        } else if (useDa) {
          // Dca' = Sc.(Dca + 1 - Da)
          // Da'  = 1 .(Da  + 1 - Da) = 1
          srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vExpandAlpha16(xv, dv, useHi);
          pc.vInv255U16(xv, xv);
          pc.vAddI16(dv, dv, xv);
          pc.vMulU16(dv, dv, sv);

          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        } else if (hasSa) {
          // Dc'  = Dc.(Sca + 1 - Sa)
          // Da'  = Da.(Sa  + 1 - Sa)
          srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vExpandAlpha16(xv, sv, useHi);
          pc.vInv255U16(xv, xv);
          pc.vAddI16(xv, xv, sv);
          pc.vMulU16(dv, dv, xv);

          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        } else {
          // Dc' = Dc.Sc
          srcFetch(s, n, PixelFlags.kUC | PixelFlags.kImmutable, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vMulU16(dv, dv, sv);
          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }
      } else {
        if (useDa) {
          // Dca' = Dca.(Sca.m + 1 - Sa.m) + Sca.m(1 - Da)
          // Da'  = Da .(Sa .m + 1 - Sa.m) + Sa .m(1 - Da)
          srcFetch(s, n, PixelFlags.kUC, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vMulU16(sv, sv, vm);
          pc.vDiv255U16(sv);

          // SPLIT.
          for (var i = 0; i < nSplit; i++) {
            final sh = sv.evenOdd(i);
            final dh = dv.evenOdd(i);
            final xh = xv.evenOdd(i);
            final yh = yv.evenOdd(i);

            pc.vExpandAlpha16(yh, sh, useHi);
            pc.vExpandAlpha16(xh, dh, useHi);
            pc.vInv255U16(yh, yh);
            pc.vAddI16(yh, yh, sh);
            pc.vInv255U16(xh, xh);
            pc.vMulU16(dh, dh, yh);
            pc.vMulU16(xh, xh, sh);
            pc.vAddI16(dh, dh, xh);
          }

          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        } else {
          srcFetch(s, n, PixelFlags.kUC, predicate);
          dstFetch(d, n, PixelFlags.kUC, predicate);

          final sv = s.uc;
          final dv = d.uc;

          pc.vMulU16(sv, sv, vm);
          pc.vDiv255U16(sv);

          pc.vExpandAlpha16(xv, sv, useHi);
          pc.vInv255U16(xv, xv);
          pc.vAddI16(xv, xv, sv);
          pc.vMulU16(dv, dv, xv);

          pc.vDiv255U16(dv);
          out.uc.initFrom(dv);
        }
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Overlay
    // ----------------------------

    if (isOverlay) {
      srcFetch(s, n, PixelFlags.kUC, predicate);
      dstFetch(d, n, PixelFlags.kUC, predicate);

      final sv = s.uc;
      final dv = d.uc;

      if (hasMask) {
        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
        useSa = true;
      }

      if (useSa) {
        // if (2.Dca < Da)
        //   Dca' = Dca + Sca - (Dca.Sa + Sca.Da - 2.Sca.Dca)
        //   Da'  = Da  + Sa  - (Da .Sa + Sa .Da - 2.Sa .Da ) - Sa.Da
        //   Da'  = Da  + Sa  - Sa.Da
        // else
        //   Dca' = Dca + Sca + (Dca.Sa + Sca.Da - 2.Sca.Dca) - Sa.Da
        //   Da'  = Da  + Sa  + (Da .Sa + Sa .Da - 2.Sa .Da ) - Sa.Da
        //   Da'  = Da  + Sa  - Sa.Da

        for (var i = 0; i < nSplit; i++) {
          final sh = sv.evenOdd(i);
          final dh = dv.evenOdd(i);

          final xh = xv.evenOdd(i);
          final yh = yv.evenOdd(i);
          final zh = zv.evenOdd(i);

          if (!useDa) pc.vFillAlpha255W(dh, dh);

          pc.vExpandAlpha16(xh, dh, useHi);
          pc.vExpandAlpha16(yh, sh, useHi);

          pc.vMulU16(xh, xh, sh); // Sca.Da
          pc.vMulU16(yh, yh, dh); // Dca.Sa
          pc.vMulU16(zh, dh, sh); // Dca.Sca

          pc.vAddI16(sh, sh, dh); // Dca + Sca
          pc.vSubI16(xh, xh, zh); // Sca.Da - Dca.Sca
          pc.vZeroAlphaW(zh, zh);
          pc.vAddI16(xh, xh, yh); // Dca.Sa + Sca.Da - Dca.Sca
          pc.vExpandAlpha16(yh, dh, useHi); // Da
          pc.vSubI16(xh, xh, zh); // [C=Dca.Sa + Sca.Da - 2.Dca.Sca] [A=Sa.Da]

          pc.vSlliI16(dh, dh, 1); // 2.Dca
          pc.vCmpGtI16(yh, yh, dh); // 2.Dca < Da
          pc.vDiv255U16(xh);
          pc.vOrI64(yh, yh,
              pc.simdConstSimilarTo(ct.p_FFFF000000000000, Bcst.k64, yh));

          pc.vExpandAlpha16(zh, xh, useHi);
          // if (2.Dca < Da)
          //   X = [C = -(Dca.Sa + Sca.Da - 2.Sca.Dca)] [A = -Sa.Da]
          // else
          //   X = [C =  (Dca.Sa + Sca.Da - 2.Sca.Dca)] [A = -Sa.Da]
          pc.vXorI32(xh, xh, yh);
          pc.vSubI16(xh, xh, yh);

          // if (2.Dca < Da)
          //   Y = [C = 0] [A = 0]
          // else
          //   Y = [C = Sa.Da] [A = 0]
          pc.vBicI32(yh, zh, yh);

          pc.vAddI16(sh, sh, xh);
          pc.vSubI16(sh, sh, yh);
        }

        out.uc.initFrom(sv);
      } else if (useDa) {
        // if (2.Dca < Da)
        //   Dca' = Sc.(1 + 2.Dca - Da)
        //   Da'  = 1
        // else
        //   Dca' = 2.Dca - Da + Sc.(1 - (2.Dca - Da))
        //   Da'  = 1

        pc.vExpandAlpha16(xv, dv, useHi); // Da
        pc.vSlliI16(dv, dv, 1); // 2.Dca

        pc.vCmpGtI16(yv, xv, dv); //  (2.Dca < Da) ? -1 : 0
        pc.vSubI16(xv, xv, dv); // -(2.Dca - Da)

        pc.vXorI32(xv, xv, yv);
        pc.vSubI16(xv, xv, yv); // 2.Dca < Da ? 2.Dca - Da : -(2.Dca - Da)
        pc.vBicI32(yv, xv, yv); // 2.Dca < Da ? 0          : -(2.Dca - Da)
        pc.vAddI16(
            xv, xv, pc.simdConstSimilarTo(ct.p_00FF00FF00FF00FF, Bcst.kNA, xv));

        pc.vMulU16(xv, xv, sv);
        pc.vDiv255U16(xv);
        pc.vSubI16(xv, xv, yv);

        out.uc.initFrom(xv);
      } else {
        // if (2.Dc < 1)
        //   Dc'  = 2.Dc.Sc
        // else
        //   Dc'  = 2.Dc + 2.Sc - 1 - 2.Dc.Sc

        pc.vMulU16(xv, dv, sv); // Dc.Sc
        pc.vCmpGtI16(
            yv,
            dv,
            pc.simdConstSimilarTo(
                ct.p_007F007F007F007F, Bcst.kNA, yv)); // !(2.Dc < 1)
        pc.vAddI16(dv, dv, sv); // Dc + Sc
        pc.vDiv255U16(xv);

        pc.vSlliI16(dv, dv, 1); // 2.Dc + 2.Sc
        pc.vSlliI16(xv, xv, 1); // 2.Dc.Sc
        pc.vSubI16(
            dv,
            dv,
            pc.simdConstSimilarTo(
                ct.p_00FF00FF00FF00FF, Bcst.kNA, dv)); // 2.Dc + 2.Sc - 1

        pc.vXorI32(xv, xv, yv);
        pc.vAndI32(dv, dv, yv); // 2.Dc < 1 ? 0 : 2.Dc + 2.Sc - 1
        pc.vSubI16(xv, xv, yv); // 2.Dc < 1 ? 2.Dc.Sc : -2.Dc.Sc
        pc.vAddI16(
            dv, dv, xv); // 2.Dc < 1 ? 2.Dc.Sc : 2.Dc + 2.Sc - 1 - 2.Dc.Sc

        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Screen
    // ---------------------------

    if (isScreen) {
      if (pc.isArm64) {
        srcFetch(s, n, PixelFlags.kPC | PixelFlags.kImmutable, predicate);
        dstFetch(d, n, PixelFlags.kPC, predicate);

        final xvHalf = xv.half();
        final yvHalf = yv.half();

        var src = s.pc;

        if (hasMask) {
          mulU8Widen(pc, xv, src, vm, n * 4);
          div255Pack(pc, xvHalf, xv);
          src = xvHalf;
        }

        pc.vNotU32(yvHalf, src);

        mulU8Widen(pc, zv, d.pc, yvHalf, n * 4);
        div255Pack(pc, d.pc, zv);

        pc.vAddU8(d.pc, d.pc, src);
        out.pc.initFrom(d.pc);
      } else {
        // Dca' = Sca + Dca.(1 - Sca)
        // Da'  = Sa  + Da .(1 - Sa)
        srcFetch(
            s,
            n,
            PixelFlags.kUC |
                (hasMask ? PixelFlags.kNone : PixelFlags.kImmutable),
            predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final dv = d.uc;

        if (hasMask) {
          pc.vMulU16(sv, sv, vm);
          pc.vDiv255U16(sv);
        }

        pc.vInv255U16(xv, sv);
        pc.vMulU16(dv, dv, xv);
        pc.vDiv255U16(dv);
        pc.vAddI16(dv, dv, sv);
        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Darken & Lighten
    // -------------------------------------

    if (isDarken || isLighten) {
      final minOrMax = isDarken ? UniOpVVV.minU8 : UniOpVVV.maxU8;

      srcFetch(s, n, PixelFlags.kUC, predicate);
      dstFetch(d, n, PixelFlags.kUC, predicate);

      final sv = s.uc;
      final dv = d.uc;

      if (hasMask) {
        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
        useSa = true;
      }

      if (useSa && useDa) {
        // Dca' = minmax(Dca + Sca.(1 - Da), Sca + Dca.(1 - Sa))
        // Da'  = Sa + Da.(1 - Sa)
        for (var i = 0; i < nSplit; i++) {
          final sh = sv.evenOdd(i);
          final dh = dv.evenOdd(i);
          final xh = xv.evenOdd(i);
          final yh = yv.evenOdd(i);

          pc.vExpandAlpha16(xh, dh, useHi);
          pc.vExpandAlpha16(yh, sh, useHi);

          pc.vInv255U16(xh, xh);
          pc.vInv255U16(yh, yh);

          pc.vMulU16(xh, xh, sh);
          pc.vMulU16(yh, yh, dh);
          pc.vDiv255U16_2x(xh, yh);

          pc.vAddI16(dh, dh, xh);
          pc.vAddI16(sh, sh, yh);

          pc.emit3v(minOrMax, dh, dh, sh);
        }

        out.uc.initFrom(dv);
      } else if (useDa) {
        // Dca' = minmax(Dca + Sc.(1 - Da), Sc)
        // Da'  = 1
        pc.vExpandAlpha16(xv, dv, useHi);
        pc.vInv255U16(xv, xv);
        pc.vMulU16(xv, xv, sv);
        pc.vDiv255U16(xv);
        pc.vAddI16(dv, dv, xv);
        pc.emit3v(minOrMax, dv, dv, sv);

        out.uc.initFrom(dv);
      } else if (useSa) {
        // Dc' = minmax(Dc, Sca + Dc.(1 - Sa))
        pc.vExpandAlpha16(xv, sv, useHi);
        pc.vInv255U16(xv, xv);
        pc.vMulU16(xv, xv, dv);
        pc.vDiv255U16(xv);
        pc.vAddI16(xv, xv, sv);
        pc.emit3v(minOrMax, dv, dv, xv);

        out.uc.initFrom(dv);
      } else {
        // Dc' = minmax(Dc, Sc)
        pc.emit3v(minOrMax, dv, dv, sv);

        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - ColorDodge (SCALAR)
    // ----------------------------------------

    if (isColorDodge && n == 1) {
      // Dca' = min(Dca.Sa.Sa / max(Sa - Sca, 0.001), Sa.Da) + Sca.(1 - Da) + Dca.(1 - Sa);
      // Da'  = min(Da .Sa.Sa / max(Sa - Sa , 0.001), Sa.Da) + Sa .(1 - Da) + Da .(1 - Sa);

      srcFetch(s, n, PixelFlags.kUC, predicate);
      dstFetch(d, n, PixelFlags.kPC, predicate);

      final s0 = s.uc[0];
      final d0 = d.pc[0];
      final x0 = xv[0];
      final y0 = yv[0];
      final z0 = zv[0];

      if (hasMask) {
        pc.vMulU16(s0, s0, vm[0]);
        pc.vDiv255U16(s0);
      }

      pc.vCvtU8ToU32(d0, d0);
      pc.vCvtU16LoToU32(s0, s0);

      pc.vCvtI32ToF32(y0, s0);
      pc.vCvtI32ToF32(z0, d0);
      pc.vPacksI32I16(d0, d0, s0);

      pc.vExpandAlphaPS(x0, y0);
      pc.vXorF32(
          y0, y0, pc.simdConstSimilarTo(ct.p_8000000080000000, Bcst.k32, y0));
      pc.vMulF32(z0, z0, x0);
      pc.vAndF32(
          y0,
          y0,
          pc.simdConstSimilarTo(
              ct.p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0, Bcst.kNA, y0));
      pc.vAddF32(y0, y0, x0);

      pc.vMaxF32(y0, y0, pc.simdConstSimilarTo(ct.f32_1e_m3, Bcst.k32, y0));
      pc.vDivF32(z0, z0, y0);

      pc.vSwizzleU32x4(s0, d0, swizzle4(1, 1, 3, 3));
      pc.vExpandAlphaHi16(s0, s0);
      pc.vExpandAlphaLo16(s0, s0);
      pc.vInv255U16(s0, s0);
      pc.vMulU16(d0, d0, s0);
      pc.vSwizzleU32x4(s0, d0, swizzle4(1, 0, 3, 2));
      pc.vAddI16(d0, d0, s0);

      pc.vMulF32(z0, z0, x0);
      pc.vExpandAlphaPS(x0, z0);
      pc.vMinF32(z0, z0, x0);

      pc.vCvtTruncF32ToI32(z0, z0);
      pc.xPackU32ToU16Lo(z0, z0);
      pc.vAddI16(d0, d0, z0);

      pc.vDiv255U16(d0);
      out.uc.init([d0]);

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - ColorBurn (SCALAR)
    // ---------------------------------------

    if (isColorBurn && n == 1) {
      // Dca' = Sa.Da - min(Sa.Da, (Da - Dca).Sa.Sa / max(Sca, 0.001)) + Sca.(1 - Da) + Dca.(1 - Sa)
      // Da'  = Sa.Da - min(Sa.Da, (Da - Da ).Sa.Sa / max(Sa , 0.001)) + Sa .(1 - Da) + Da .(1 - Sa)
      srcFetch(s, n, PixelFlags.kUC, predicate);
      dstFetch(d, n, PixelFlags.kPC, predicate);

      final s0 = s.uc[0];
      final d0 = d.pc[0];
      final x0 = xv[0];
      final y0 = yv[0];
      final z0 = zv[0];

      if (hasMask) {
        pc.vMulU16(s0, s0, vm[0]);
        pc.vDiv255U16(s0);
      }

      pc.vCvtU8ToU32(d0, d0);
      pc.vCvtU16LoToU32(s0, s0);

      pc.vCvtI32ToF32(y0, s0);
      pc.vCvtI32ToF32(z0, d0);
      pc.vPacksI32I16(d0, d0, s0);

      pc.vExpandAlphaPS(x0, y0);
      pc.vMaxF32(y0, y0, pc.simdConstSimilarTo(ct.f32_1e_m3, Bcst.k32, y0));
      pc.vMulF32(z0, z0, x0); // Dca.Sa

      pc.vExpandAlphaPS(x0, z0); // Sa.Da
      pc.vXorF32(
          z0, z0, pc.simdConstSimilarTo(ct.p_8000000080000000, Bcst.k32, z0));

      pc.vAndF32(
          z0,
          z0,
          pc.simdConstSimilarTo(
              ct.p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0, Bcst.kNA, z0));
      pc.vAddF32(z0, z0, x0); // (Da - Dxa).Sa
      pc.vDivF32(z0, z0, y0);

      pc.vSwizzleU32x4(s0, d0, swizzle4(1, 1, 3, 3));
      pc.vExpandAlphaHi16(s0, s0);
      pc.vExpandAlphaLo16(s0, s0);
      pc.vInv255U16(s0, s0);
      pc.vMulU16(d0, d0, s0);
      pc.vSwizzleU32x4(s0, d0, swizzle4(1, 0, 3, 2));
      pc.vAddI16(d0, d0, s0);

      pc.vExpandAlphaPS(x0, y0); // Sa
      pc.vMulF32(z0, z0, x0);
      pc.vExpandAlphaPS(x0, z0); // Sa.Da
      pc.vMinF32(z0, z0, x0);
      pc.vAndF32(
          z0,
          z0,
          pc.simdConstSimilarTo(
              ct.p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0, Bcst.kNA, z0));
      pc.vSubF32(x0, x0, z0);

      pc.vCvtTruncF32ToI32(x0, x0);
      pc.xPackU32ToU16Lo(x0, x0);
      pc.vAddI16(d0, d0, x0);

      pc.vDiv255U16(d0);
      out.uc.init([d0]);

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - LinearBurn
    // -------------------------------

    if (isLinearBurn) {
      srcFetch(
          s,
          n,
          PixelFlags.kUC | (hasMask ? PixelFlags.kNone : PixelFlags.kImmutable),
          predicate);
      dstFetch(d, n, PixelFlags.kUC, predicate);

      final sv = s.uc;
      final dv = d.uc;

      if (hasMask) {
        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
      }

      if (useDa && useSa) {
        // Dca' = Dca + Sca - Sa.Da
        // Da'  = Da  + Sa  - Sa.Da
        pc.vExpandAlpha16(xv, sv, useHi);
        pc.vExpandAlpha16(yv, dv, useHi);
        pc.vMulU16(xv, xv, yv);
        pc.vDiv255U16(xv);
        pc.vAddI16(dv, dv, sv);
        pc.vSubsU16(dv, dv, xv);
      } else if (useDa || useSa) {
        pc.vExpandAlpha16(xv, useDa ? dv : sv, useHi);
        pc.vAddI16(dv, dv, sv);
        pc.vSubsU16(dv, dv, xv);
      } else {
        // Dca' = Dc + Sc - 1
        pc.vAddI16(dv, dv, sv);
        pc.vSubsU16(
            dv, dv, pc.simdConstSimilarTo(ct.p_000000FF00FF00FF, Bcst.kNA, dv));
      }

      out.uc.initFrom(dv);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - LinearLight
    // --------------------------------

    if (isLinearLight && n == 1) {
      srcFetch(s, n, PixelFlags.kUC, predicate);
      dstFetch(d, n, PixelFlags.kUC, predicate);

      final sv = s.uc;
      final dv = d.uc;

      if (hasMask) {
        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
        useSa = true;
      }

      if (useSa || useDa) {
        // Dca' = min(max((Dca.Sa + 2.Sca.Da - Sa.Da), 0), Sa.Da) + Sca.(1 - Da) + Dca.(1 - Sa)
        // Da'  = min(max((Da .Sa + 2.Sa .Da - Sa.Da), 0), Sa.Da) + Sa .(1 - Da) + Da .(1 - Sa)

        final d0 = dv[0];
        final s0 = sv[0];
        final x0 = xv[0];
        final y0 = yv[0];

        pc.vExpandAlphaLo16(y0, d0);
        pc.vExpandAlphaLo16(x0, s0);

        pc.vInterleaveLoU64(d0, d0, s0);
        pc.vInterleaveLoU64(x0, x0, y0);

        pc.vMov(s0, d0);
        pc.vMulU16(d0, d0, x0);
        pc.vInv255U16(x0, x0);
        pc.vDiv255U16(d0);

        pc.vMulU16(s0, s0, x0);
        pc.vSwapU64(x0, s0);
        pc.vSwapU64(y0, d0);
        pc.vAddI16(s0, s0, x0);
        pc.vAddI16(d0, d0, y0);
        pc.vExpandAlphaLo16(x0, y0);
        pc.vAddI16(d0, d0, y0);
        pc.vDiv255U16(s0);

        pc.vSubsU16(d0, d0, x0);
        pc.vMinI16(d0, d0, x0);

        pc.vAddI16(d0, d0, s0);
        out.uc.init([d0]);
      } else {
        // Dc' = min(max((Dc + 2.Sc - 1), 0), 1)
        pc.vSlliI16(sv, sv, 1);
        pc.vAddI16(dv, dv, sv);
        pc.vSubsU16(
            dv, dv, pc.simdConstSimilarTo(ct.p_000000FF00FF00FF, Bcst.kNA, dv));
        pc.vMinI16(
            dv, dv, pc.simdConstSimilarTo(ct.p_00FF00FF00FF00FF, Bcst.kNA, dv));

        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - PinLight
    // -----------------------------

    if (isPinLight) {
      srcFetch(s, n, PixelFlags.kUC, predicate);
      dstFetch(d, n, PixelFlags.kUC, predicate);

      final sv = s.uc;
      final dv = d.uc;

      if (hasMask) {
        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);

        useSa = true;
      }

      if (useSa && useDa) {
        // if 2.Sca <= Sa
        //   Dca' = min(Dca + Sca - Sca.Da, Dca + Sca + Sca.Da - Dca.Sa)
        //   Da'  = min(Da  + Sa  - Sa .Da, Da  + Sa  + Sa .Da - Da .Sa) = Da + Sa.(1 - Da)
        // else
        //   Dca' = max(Dca + Sca - Sca.Da, Dca + Sca + Sca.Da - Dca.Sa - Da.Sa)
        //   Da'  = max(Da  + Sa  - Sa .Da, Da  + Sa  + Sa .Da - Da .Sa - Da.Sa) = Da + Sa.(1 - Da)

        pc.vExpandAlpha16(yv, sv, useHi); // Sa
        pc.vExpandAlpha16(xv, dv, useHi); // Da

        pc.vMulU16(yv, yv, dv); // Dca.Sa
        pc.vMulU16(xv, xv, sv); // Sca.Da
        pc.vAddI16(dv, dv, sv); // Dca + Sca
        pc.vDiv255U16_2x(yv, xv);

        pc.vSubI16(yv, yv, dv); // Dca.Sa - Dca - Sca
        pc.vSubI16(dv, dv, xv); // Dca + Sca - Sca.Da
        pc.vSubI16(xv, xv, yv); // Dca + Sca + Sca.Da - Dca.Sa

        pc.vExpandAlpha16(yv, sv, useHi); // Sa
        pc.vSlliI16(sv, sv, 1); // 2.Sca
        pc.vCmpGtI16(sv, sv, yv); // !(2.Sca <= Sa)

        pc.vSubI16(zv, dv, xv);
        pc.vExpandAlpha16(zv, zv, useHi); // -Da.Sa
        pc.vAndI32(zv, zv, sv); // 2.Sca <= Sa ? 0 : -Da.Sa
        pc.vAddI16(xv, xv,
            zv); // 2.Sca <= Sa ? Dca + Sca + Sca.Da - Dca.Sa : Dca + Sca + Sca.Da - Dca.Sa - Da.Sa

        // if 2.Sca <= Sa:
        //   min(dv, xv)
        // else
        //   max(dv, xv) <- ~min(~dv, ~xv)
        pc.vXorI32(dv, dv, sv);
        pc.vXorI32(xv, xv, sv);
        pc.vMinI16(dv, dv, xv);
        pc.vXorI32(dv, dv, sv);

        out.uc.initFrom(dv);
      } else if (useDa) {
        // if 2.Sc <= 1
        //   Dca' = min(Dca + Sc - Sc.Da, Sc + Sc.Da)
        //   Da'  = min(Da  + 1  - 1 .Da, 1  + 1 .Da) = 1
        // else
        //   Dca' = max(Dca + Sc - Sc.Da, Sc + Sc.Da - Da)
        //   Da'  = max(Da  + 1  - 1 .Da, 1  + 1 .Da - Da) = 1

        pc.vExpandAlpha16(xv, dv, useHi); // Da
        pc.vMulU16(xv, xv, sv); // Sc.Da
        pc.vAddI16(dv, dv, sv); // Dca + Sc
        pc.vDiv255U16(xv);

        pc.vCmpGtI16(
            yv,
            sv,
            pc.simdConstSimilarTo(
                ct.p_007F007F007F007F, Bcst.kNA, yv)); // !(2.Sc <= 1)
        pc.vAddI16(sv, sv, xv); // Sc + Sc.Da
        pc.vSubI16(dv, dv, xv); // Dca + Sc - Sc.Da
        pc.vExpandAlpha16(xv, xv); // Da
        pc.vAndI32(xv, xv, yv); // 2.Sc <= 1 ? 0 : Da
        pc.vSubI16(sv, sv, xv); // 2.Sc <= 1 ? Sc + Sc.Da : Sc + Sc.Da - Da

        // if 2.Sc <= 1:
        //   min(dv, sv)
        // else
        //   max(dv, sv) <- ~min(~dv, ~sv)
        pc.vXorI32(dv, dv, yv);
        pc.vXorI32(sv, sv, yv);
        pc.vMinI16(dv, dv, sv);
        pc.vXorI32(dv, dv, yv);

        out.uc.initFrom(dv);
      } else if (useSa) {
        // if 2.Sca <= Sa
        //   Dc' = min(Dc, Dc + 2.Sca - Dc.Sa)
        // else
        //   Dc' = max(Dc, Dc + 2.Sca - Dc.Sa - Sa)

        pc.vExpandAlpha16(xv, sv, useHi); // Sa
        pc.vSlliI16(sv, sv, 1); // 2.Sca
        pc.vCmpGtI16(yv, sv, xv); // !(2.Sca <= Sa)
        pc.vAndI32(yv, yv, xv); // 2.Sca <= Sa ? 0 : Sa
        pc.vMulU16(xv, xv, dv); // Dc.Sa
        pc.vAddI16(sv, sv, dv); // Dc + 2.Sca
        pc.vDiv255U16(xv);
        pc.vSubI16(sv, sv, yv); // 2.Sca <= Sa ? Dc + 2.Sca : Dc + 2.Sca - Sa
        pc.vCmpEqI16(
            yv,
            yv,
            pc.simdConstSimilarTo(
                ct.p_0000000000000000, Bcst.kNA, yv)); // 2.Sc <= 1
        pc.vSubI16(sv, sv,
            xv); // 2.Sca <= Sa ? Dc + 2.Sca - Dc.Sa : Dc + 2.Sca - Dc.Sa - Sa

        // if 2.Sc <= 1:
        //   min(dv, sv)
        // else
        //   max(dv, sv) <- ~min(~dv, ~sv)
        pc.vXorI32(dv, dv, yv);
        pc.vXorI32(sv, sv, yv);
        pc.vMaxI16(dv, dv, sv);
        pc.vXorI32(dv, dv, yv);

        out.uc.initFrom(dv);
      } else {
        // if 2.Sc <= 1
        //   Dc' = min(Dc, 2.Sc)
        // else
        //   Dc' = max(Dc, 2.Sc - 1)

        pc.vSlliI16(sv, sv, 1); // 2.Sc
        pc.vMinI16(xv, sv, dv); // min(Dc, 2.Sc)

        pc.vCmpGtI16(
            yv,
            sv,
            pc.simdConstSimilarTo(
                ct.p_00FF00FF00FF00FF, Bcst.kNA, yv)); // !(2.Sc <= 1)
        pc.vSubI16(
            sv,
            sv,
            pc.simdConstSimilarTo(
                ct.p_00FF00FF00FF00FF, Bcst.kNA, sv)); // 2.Sc - 1
        pc.vMaxI16(dv, dv, sv); // max(Dc, 2.Sc - 1)

        pc.vBlendvU8(
            xv, xv, dv, yv); // 2.Sc <= 1 ? min(Dc, 2.Sc) : max(Dc, 2.Sc - 1)
        out.uc.initFrom(xv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - HardLight
    // ------------------------------

    if (isHardLight) {
      // if (2.Sca < Sa)
      //   Dca' = Dca + Sca - (Dca.Sa + Sca.Da - 2.Sca.Dca)
      //   Da'  = Da  + Sa  - Sa.Da
      // else
      //   Dca' = Dca + Sca + (Dca.Sa + Sca.Da - 2.Sca.Dca) - Sa.Da
      //   Da'  = Da  + Sa  - Sa.Da
      srcFetch(s, n, PixelFlags.kUC, predicate);
      dstFetch(d, n, PixelFlags.kUC, predicate);

      final sv = s.uc;
      final dv = d.uc;

      if (hasMask) {
        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
      }

      // SPLIT.
      for (var i = 0; i < nSplit; i++) {
        final sh = sv.evenOdd(i);
        final dh = dv.evenOdd(i);
        final xh = xv.evenOdd(i);
        final yh = yv.evenOdd(i);
        final zh = zv.evenOdd(i);

        pc.vExpandAlpha16(xh, dh, useHi);
        pc.vExpandAlpha16(yh, sh, useHi);

        pc.vMulU16(xh, xh, sh); // Sca.Da
        pc.vMulU16(yh, yh, dh); // Dca.Sa
        pc.vMulU16(zh, dh, sh); // Dca.Sca

        pc.vAddI16(dh, dh, sh);
        pc.vSubI16(xh, xh, zh);
        pc.vAddI16(xh, xh, yh);
        pc.vSubI16(xh, xh, zh);

        pc.vExpandAlpha16(yh, yh, useHi);
        pc.vExpandAlpha16(zh, sh, useHi);
        pc.vDiv255U16_2x(xh, yh);

        pc.vSlliI16(sh, sh, 1);
        pc.vCmpGtI16(zh, zh, sh);

        pc.vXorI32(xh, xh, zh);
        pc.vSubI16(xh, xh, zh);
        pc.vZeroAlphaW(zh, zh);
        pc.vBicI32(zh, yh, zh);
        pc.vAddI16(dh, dh, xh);
        pc.vSubI16(dh, dh, zh);
      }

      out.uc.initFrom(dv);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - SoftLight (SCALAR)
    // ---------------------------------------

    if (isSoftLight && n == 1) {
      // Dc = Dca/Da
      //
      // Dca' =
      //   if 2.Sca - Sa <= 0
      //     Dca + Sca.(1 - Da) + (2.Sca - Sa).Da.[[              Dc.(1 - Dc)           ]]
      //   else if 2.Sca - Sa > 0 and 4.Dc <= 1
      //     Dca + Sca.(1 - Da) + (2.Sca - Sa).Da.[[ 4.Dc.(4.Dc.Dc + Dc - 4.Dc + 1) - Dc]]
      //   else
      //     Dca + Sca.(1 - Da) + (2.Sca - Sa).Da.[[             sqrt(Dc) - Dc          ]]
      // Da'  = Da + Sa - Sa.Da
      srcFetch(s, n, PixelFlags.kUC, predicate);
      dstFetch(d, n, PixelFlags.kPC, predicate);

      final s0 = s.uc[0];
      final d0 = d.pc[0];

      final a0 = pc.newVec128('a0');
      final b0 = pc.newVec128('b0');
      final x0 = xv[0];
      final y0 = yv[0];
      final z0 = zv[0];

      if (hasMask) {
        pc.vMulU16(s0, s0, vm[0]);
        pc.vDiv255U16(s0);
      }

      pc.vCvtU8ToU32(d0, d0);
      pc.vCvtU16LoToU32(s0, s0);
      pc.vBroadcastV128F32(x0, pc.getMemConst(ct.f32_1div255));

      pc.vCvtI32ToF32(s0, s0);
      pc.vCvtI32ToF32(d0, d0);

      pc.vMulF32(s0, s0, x0); // Sca (0..1)
      pc.vMulF32(d0, d0, x0); // Dca (0..1)

      pc.vExpandAlphaPS(b0, d0); // Da
      pc.vMulF32(x0, s0, b0); // Sca.Da
      pc.vMaxF32(b0, b0,
          pc.simdConstSimilarTo(ct.f32_1e_m3, Bcst.k32, b0)); // max(Da, 0.001)

      pc.vDivF32(a0, d0, b0); // Dc <- Dca/Da
      pc.vAddF32(d0, d0, s0); // Dca + Sca

      pc.vExpandAlphaPS(y0, s0); // Sa

      pc.vSubF32(d0, d0, x0); // Dca + Sca.(1 - Da)
      pc.vAddF32(s0, s0, s0); // 2.Sca
      pc.vMulF32(z0, a0, pc.simdConstSimilarTo(ct.f32_4, Bcst.k32, z0)); // 4.Dc

      pc.vSqrtF32(x0, a0); // sqrt(Dc)
      pc.vSubF32(s0, s0, y0); // 2.Sca - Sa

      pc.vMov(y0, z0); // 4.Dc
      pc.vMaddF32(z0, z0, a0, a0); // 4.Dc.Dc + Dc
      pc.vMulF32(s0, s0, b0); // (2.Sca - Sa).Da

      pc.vSubF32(z0, z0, y0); // 4.Dc.Dc + Dc - 4.Dc
      pc.vBroadcastV128F32(b0, pc.getMemConst(ct.f32_1)); // 1

      pc.vAddF32(z0, z0, b0); // 4.Dc.Dc + Dc - 4.Dc + 1
      pc.vMulF32(z0, z0, y0); // 4.Dc(4.Dc.Dc + Dc - 4.Dc + 1)
      pc.vCmpLeF32(y0, y0, b0); // 4.Dc <= 1

      pc.vAndF32(z0, z0, y0);
      pc.vBicF32(y0, x0, y0);

      pc.vZeroF(x0);
      pc.vOrF32(z0, z0, y0); // (4.Dc(4.Dc.Dc + Dc - 4.Dc + 1)) or sqrt(Dc)

      pc.vCmpLtF32(x0, x0, s0); // 2.Sca - Sa > 0
      pc.vSubF32(
          z0, z0, a0); // [[4.Dc(4.Dc.Dc + Dc - 4.Dc + 1) or sqrt(Dc)]] - Dc

      pc.vSubF32(b0, b0, a0); // 1 - Dc
      pc.vAndF32(z0, z0, x0);

      pc.vMulF32(b0, b0, a0); // Dc.(1 - Dc)
      pc.vBicF32(x0, b0, x0);
      pc.vAndF32(
          s0,
          s0,
          pc.simdConstSimilarTo(
              ct.p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0, Bcst.kNA, s0)); // Zero alpha.

      pc.vOrF32(z0, z0, x0);
      pc.vMulF32(s0, s0, z0);

      pc.vAddF32(d0, d0, s0);
      pc.vMulF32(d0, d0, pc.simdConstSimilarTo(ct.f32_255, Bcst.k32, d0));

      pc.vCvtRoundF32ToI32(d0, d0);
      pc.vPacksI32I16(d0, d0, d0);
      pc.vPacksI16U8(d0, d0, d0);
      out.pc.init([d0]);

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Difference
    // -------------------------------

    if (isDifference) {
      // Dca' = Dca + Sca - 2.min(Sca.Da, Dca.Sa)
      // Da'  = Da  + Sa  -   min(Sa .Da, Da .Sa)
      if (!hasMask) {
        srcFetch(s, n, PixelFlags.kUC | PixelFlags.kUA, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final uv = s.ua;
        final dv = d.uc;

        // SPLIT.
        for (var i = 0; i < nSplit; i++) {
          final sh = sv.evenOdd(i);
          final uh = uv.evenOdd(i);
          final dh = dv.evenOdd(i);
          final xh = xv.evenOdd(i);

          pc.vExpandAlpha16(xh, dh, useHi);
          pc.vMulU16(uh, uh, dh);
          pc.vMulU16(xh, xh, sh);
          pc.vAddI16(dh, dh, sh);
          pc.vMinU16(uh, uh, xh);
        }

        pc.vDiv255U16(uv);
        pc.vSubI16(dv, dv, uv);

        pc.vZeroAlphaW(uv, uv);
        pc.vSubI16(dv, dv, uv);
        out.uc.initFrom(dv);
      }
      // Dca' = Dca + Sca.m - 2.min(Sca.Da, Dca.Sa).m
      // Da'  = Da  + Sa .m -   min(Sa .Da, Da .Sa).m
      else {
        srcFetch(s, n, PixelFlags.kUC, predicate);
        dstFetch(d, n, PixelFlags.kUC, predicate);

        final sv = s.uc;
        final dv = d.uc;

        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);

        // SPLIT.
        for (var i = 0; i < nSplit; i++) {
          final sh = sv.evenOdd(i);
          final dh = dv.evenOdd(i);
          final xh = xv.evenOdd(i);
          final yh = yv.evenOdd(i);

          pc.vExpandAlpha16(yh, sh, useHi);
          pc.vExpandAlpha16(xh, dh, useHi);
          pc.vMulU16(yh, yh, dh);
          pc.vMulU16(xh, xh, sh);
          pc.vAddI16(dh, dh, sh);
          pc.vMinU16(yh, yh, xh);
        }

        pc.vDiv255U16(yv);
        pc.vSubI16(dv, dv, yv);

        pc.vZeroAlphaW(yv, yv);
        pc.vSubI16(dv, dv, yv);
        out.uc.initFrom(dv);
      }

      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Exclusion
    // ------------------------------

    if (isExclusion) {
      // Dca' = Dca + Sca - 2.Sca.Dca
      // Da'  = Da + Sa - Sa.Da
      srcFetch(
          s,
          n,
          PixelFlags.kUC | (hasMask ? PixelFlags.kNone : PixelFlags.kImmutable),
          predicate);
      dstFetch(d, n, PixelFlags.kUC, predicate);

      final sv = s.uc;
      final dv = d.uc;

      if (hasMask) {
        pc.vMulU16(sv, sv, vm);
        pc.vDiv255U16(sv);
      }

      pc.vMulU16(xv, dv, sv);
      pc.vAddI16(dv, dv, sv);
      pc.vDiv255U16(xv);
      pc.vSubI16(dv, dv, xv);

      pc.vZeroAlphaW(xv, xv);
      pc.vSubI16(dv, dv, xv);

      out.uc.initFrom(dv);
      satisfyPixels(pc, out, flags);
      return;
    }

    // VMaskProc - RGBA32 - Invalid
    // ----------------------------

    throw StateError('not reached');
  }

  void vMaskProcRgba32InvertMask(VecArray vn, VecArray vm, int coverageFlags) {
    final size = vm.size;

    if (cMaskLoopType == CMaskLoopType.kVariant) {
      if (_mask.vn != null) {
        var ok = true;

        // TODO: [JIT] A leftover from a template-based code, I don't
        // understand it anymore and it seems it's unnecessary so verify this
        // and all places that hit `ok == false`.
        for (var i = 0; i < math.min(vn.size, size); i++) {
          if (vn[i].id != vm[i].id) ok = false;
        }

        if (ok) {
          vn.init([_mask.vn!.cloneAs(vm[0])]);
          return;
        }
      }
    }

    if (vn.isEmpty) pc.newVecArrayLike(vn, size, vm[0], 'vn');

    _compOpPartNegateMask(this, vn, vm);
  }

  void vMaskProcRgba32InvertDone(VecArray vn, VecArray vm, int coverageFlags) {
    if ((coverageFlags & PixelCoverageFlags.kImmutable) == 0) return;

    // The inverted mask must be the same, masks cannot be empty as this is
    // called after `v_mask_proc_rgba32_invert_mask()`.
    assert(!vn.isEmpty);
    assert(!vm.isEmpty);
    assert(vn.size == vm.size);

    if (vn[0].id != vm[0].id) return;

    _compOpPartNegateMask(this, vn, vn);
  }
}
