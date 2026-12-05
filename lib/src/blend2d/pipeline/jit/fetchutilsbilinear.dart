// Port of blend2d/pipeline/jit/fetchutilsbilinear_p.h.

part of 'jit.dart';

// Bilinear interpolation with calculated weights
// ==============================================
//
//   P' = [Px0y0 * (256 - Wx) * (256 - Wy) +
//         Px1y0 * (Wx      ) * (256 - Wy) +
//         Px0y1 * (256 - Wx) * (Wy      ) +
//         Px1y1 * (Wx      ) * (Wy      ) ]
//
//   P' = [Px0y0 * (256 - Wx) + Px1y0 * Wx] * (256 - Wy) +
//        [Px0y1 * (256 - Wx) + Px1y1 * Wx] * Wy
//
//   P' = [Px0y0 * (256 - Wy) + Px0y1 * Wy] * (256 - Wx) +
//        [Px1y0 * (256 - Wy) + Px1y1 * Wy] * Wx

/// `FetchUtils::filter_bilinear_a8_1x()`: fetches 1xA8 pixel by doing a
/// bilinear interpolation with its neighbors ([pixels] and [stride] are a
/// GP register or a memory operand).
///
/// Weights = {256-wy, wy, 256-wy, wy, 256-wx, wx, 256-wx, wx}
void filterBilinearA8_1x(
    PipeCompiler pc,
    BaseReg out,
    Object pixels,
    Object stride,
    PixelFetchInfo fInfo,
    int indexShift,
    BaseReg indexes,
    BaseReg weights) {
  final extractor = IndexExtractor(pc);

  final pixSrcRow0 = pc.newGpz('pix_src_row0');
  final pixSrcRow1 = pc.newGpz('pix_src_row1');
  final pixSrcOff = pc.newGpz('pix_src_off');
  final pixAcc = pc.newGp32('pix_acc');
  final wTmp = pc.newVec128('wTmp');

  extractor.begin(IndexExtractor.kTypeUInt32, indexes);
  extractor.extract(pixSrcRow0, 2);
  extractor.extract(pixSrcRow1, 3);

  final fetchAlphaOffset = fInfo.fetchAlphaOffset;

  pc.mul(pixSrcRow0, pixSrcRow0, stride);
  pc.mul(pixSrcRow1, pixSrcRow1, stride);
  pc.add(pixSrcRow0, pixSrcRow0, pixels);
  pc.add(pixSrcRow1, pixSrcRow1, pixels);

  final BaseMem row0m;
  final BaseMem row1m;

  if (pc.isX86Family) {
    row0m = memPtrIndex(pixSrcRow0, pixSrcOff, indexShift, fetchAlphaOffset);
    row1m = memPtrIndex(pixSrcRow1, pixSrcOff, indexShift, fetchAlphaOffset);
  } else {
    if (fetchAlphaOffset != 0) {
      final pixSrcRow0a = pc.newSimilarReg(pixSrcRow0, '@row0_alpha');
      final pixSrcRow1a = pc.newSimilarReg(pixSrcRow1, '@row1_alpha');

      pc.add(pixSrcRow0a, pixSrcRow0, fetchAlphaOffset);
      pc.add(pixSrcRow1a, pixSrcRow1, fetchAlphaOffset);

      row0m = memPtrIndex(pixSrcRow0a, pixSrcOff, indexShift);
      row1m = memPtrIndex(pixSrcRow1a, pixSrcOff, indexShift);
    } else {
      row0m = memPtrIndex(pixSrcRow0, pixSrcOff, indexShift);
      row1m = memPtrIndex(pixSrcRow1, pixSrcOff, indexShift);
    }
  }

  extractor.extract(pixSrcOff, 0);
  pc.loadU8(pixAcc, row0m); // [0    , 0    , 0    , Px0y0]
  pc.loadShiftU8(pixAcc, row1m); // [0    , 0    , Px0y0, Px0y1]

  extractor.extract(pixSrcOff, 1);
  pc.loadShiftU8(pixAcc, row0m); // [0    , Px0y0, Px0y1, Px1y0]
  pc.loadShiftU8(pixAcc, row1m); // [Px0y0, Px0y1, Px1y0, Px1y1]

  pc.sMovU32(out, pixAcc);
  pc.vSwizzleU32x4(wTmp, weights, swizzle4(3, 3, 2, 2));

  pc.vCvtU8LoToU16(out, out);
  pc.vMhaddI16ToI32(out, out, wTmp);
  pc.vSrliU16(out, out, 8);
  pc.vPacksI32I16(out, out, out);
  pc.vMhaddI16ToI32(out, out, weights);
  pc.vSrliU16(out, out, 8);
}

/// `FetchUtils::filter_bilinear_argb32_1x()`: fetches 1xPRGB pixel by doing
/// a bilinear interpolation with its neighbors ([pixels] and [stride] are a
/// GP register or a memory operand).
///
/// Weights = {256-wy, 256-wy, wy, wy, 256-wx, 256-wx, wx, wx}
void filterBilinearArgb32_1x(PipeCompiler pc, BaseReg out, Object pixels,
    Object stride, BaseReg indexes, BaseReg weights) {
  final extractor = IndexExtractor(pc);

  final pixSrcRow0 = pc.newGpz('pix_src_row0');
  final pixSrcRow1 = pc.newGpz('pix_src_row1');
  final pixSrcOff = pc.newGpz('pix_src_off');

  final pixTop = pc.newVec128('pix_top');
  final pixBot = pc.newVec128('pix_bot');

  final pixTmp0 = out;
  final pixTmp1 = pc.newVec128('pix_tmp1');

  extractor.begin(IndexExtractor.kTypeUInt32, indexes);
  extractor.extract(pixSrcRow0, 2);
  extractor.extract(pixSrcRow1, 3);

  pc.mul(pixSrcRow0, pixSrcRow0, stride);
  pc.mul(pixSrcRow1, pixSrcRow1, stride);
  pc.add(pixSrcRow0, pixSrcRow0, pixels);
  pc.add(pixSrcRow1, pixSrcRow1, pixels);

  extractor.extract(pixSrcOff, 0);
  pc.vLoada32(pixTop, memPtrIndex(pixSrcRow0, pixSrcOff, 2));
  pc.vLoada32(pixBot, memPtrIndex(pixSrcRow1, pixSrcOff, 2));
  extractor.extract(pixSrcOff, 1);

  fetchSecond32bitElement(pc, pixTop, memPtrIndex(pixSrcRow0, pixSrcOff, 2));
  fetchSecond32bitElement(pc, pixBot, memPtrIndex(pixSrcRow1, pixSrcOff, 2));

  pc.vSwizzleU32x4(pixTmp0, weights, swizzle4(3, 3, 3, 3));
  pc.vCvtU8LoToU16(pixTop, pixTop);

  pc.vSwizzleU32x4(pixTmp1, weights, swizzle4(2, 2, 2, 2));
  pc.vCvtU8LoToU16(pixBot, pixBot);

  pc.vMulU16(pixTop, pixTop, pixTmp0);
  pc.vMulU16(pixBot, pixBot, pixTmp1);

  pc.vAddI16(pixBot, pixBot, pixTop);
  pc.vSrliU16(pixBot, pixBot, 8);

  pc.vSwizzleU32x4(pixTop, weights, swizzle4(0, 0, 1, 1));
  pc.vMulU16(pixTop, pixTop, pixBot);

  pc.vSwizzleU32x4(pixTmp0, pixTop, swizzle4(1, 0, 3, 2));
  pc.vAddI16(pixTmp0, pixTmp0, pixTop);
  pc.vSrliU16(pixTmp0, pixTmp0, 8);
}
