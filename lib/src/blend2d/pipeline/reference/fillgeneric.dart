// Port of blend2d/pipeline/reference/fillgeneric_p.h (`FillBoxA_Base`,
// `FillMask_Base`, `FillAnalytic_Base` and `FillDispatch`).
//
// The fill functions take the compositor ([CompOpBase], upstream's `CompOp`
// template parameter, which is a local object of the fill function) as their
// first argument; [makeFillFunc] binds one compositor to a [FillFunc].
// `FillAnalytic_Base` jumps between its labels with `goto`; the port keeps
// the same blocks and transitions as a small state machine (states change
// per span, not per pixel). Pointers are indexes: bytes for the destination,
// words for the bit buffer and cells for the cell buffer (see pipedefs.dart).

import 'dart:typed_data';

import '../../support/intops.dart';
import '../pipedefs.dart';
import 'compopgeneric.dart';

/// `FillBoxA_Base<CompOp>::fill_func()`.
void fillBoxA(CompOpBase compOp, ContextData ctxData, FillData fillData,
    FetchData fetchData) {
  final int bpp = compOp.dstBpp;

  int dstStride = ctxData.dst.stride;
  int dstPtr = ctxData.dst.pixelOffset;

  final int y0 = fillData.box.y0 & 0xFFFFFFFF;
  dstPtr += y0 * dstStride;

  final int x0 = fillData.box.x0 & 0xFFFFFFFF;
  dstPtr += x0 * bpp;

  final int w = (fillData.box.x1 - fillData.box.x0) & 0xFFFFFFFF;
  int h = (fillData.box.y1 - fillData.box.y0) & 0xFFFFFFFF;

  dstStride -= w * bpp;
  final int msk = fillData.alpha;

  compOp.bindDst(ctxData);
  compOp.rectInitFetch(ctxData, fetchData, x0, y0, w);

  assert(h > 0);
  if (compOp.optimizeOpaque && msk == 255) {
    while (h != 0) {
      compOp.rectStartX(x0);
      dstPtr = compOp.compositeCSpanOpaque(dstPtr, w);
      dstPtr += dstStride;
      compOp.advanceY();
      h--;
    }
  } else {
    while (h != 0) {
      compOp.rectStartX(x0);
      dstPtr = compOp.compositeCSpanMasked(dstPtr, w, msk);
      dstPtr += dstStride;
      compOp.advanceY();
      h--;
    }
  }
}

/// `FillMask_Base<CompOp>::fill_func()`.
void fillMask(CompOpBase compOp, ContextData ctxData, FillData fillData,
    FetchData fetchData) {
  final int bpp = compOp.dstBpp;

  int dstPtr = ctxData.dst.pixelOffset;
  final int dstStride = ctxData.dst.stride;

  final int y0 = fillData.box.y0 & 0xFFFFFFFF;
  dstPtr += y0 * dstStride;

  compOp.bindDst(ctxData);
  compOp.spanInitY(ctxData, fetchData, y0);

  final int alpha = fillData.alpha;
  final List<MaskCommand> cmds = fillData.maskCommandData;
  int cmdPtr = fillData.maskCommandIndex;

  int h = (fillData.box.y1 - y0) & 0xFFFFFFFF;

  for (;;) {
    int x1AndType = cmds[cmdPtr].x1AndType;
    int x = cmds[cmdPtr].x0;

    final int cmdBegin = cmdPtr;

    // This is not really common to not be true, however, it's possible to
    // skip entire scanlines with kEndOrRepeat command, which is zero.
    if ((x1AndType & MaskCommand.kTypeMask) != 0) {
      compOp.spanStartX(x);
      dstPtr += x * bpp;

      int i = x1AndType >>> MaskCommand.kTypeBits;
      int cmdType = x1AndType & MaskCommand.kTypeMask;

      i -= x;
      x += i;

      MaskCommand cmd = cmds[cmdPtr];
      int maskValue = cmd.value;
      cmdPtr++;

      for (;;) {
        if (cmdType == MaskCommandType.kCMask) {
          assert(maskValue <= 255);
          dstPtr = compOp.compositeCSpan(dstPtr, i, maskValue);
        } else {
          // Increments the advance in the mask command in case it would be
          // repeated.
          cmd.value = maskValue + cmd.maskAdvance;
          if (cmdType == MaskCommandType.kVMaskA8WithoutGA) {
            dstPtr = compOp.compositeVSpanWithoutGA(
                dstPtr, cmd.maskData!, maskValue, alpha, i);
          } else {
            dstPtr = compOp.compositeVSpanWithGA(
                dstPtr, cmd.maskData!, maskValue, i);
          }
        }

        x1AndType = cmds[cmdPtr].x1AndType;

        // Terminates this command span.
        if ((x1AndType & MaskCommand.kTypeMask) == 0) break;

        final int x0 = cmds[cmdPtr].x0;
        if (x != x0) {
          compOp.spanAdvanceX(x0, (x0 - x) & 0xFFFFFFFF);
          x = x0;
        }

        i = (x1AndType >>> MaskCommand.kTypeBits) - x;
        x += i;
        cmdType = x1AndType & MaskCommand.kTypeMask;

        cmd = cmds[cmdPtr];
        maskValue = cmd.value;
        cmdPtr++;
      }

      compOp.spanEndX(x);
      dstPtr -= x * bpp;
    }

    int repeatCount = cmds[cmdPtr].repeatCount;
    if (--h == 0) break;

    cmdPtr++;
    dstPtr += dstStride;

    compOp.advanceY();
    repeatCount = (repeatCount - 1) & 0xFFFFFFFF;
    cmds[cmdPtr - 1].updateRepeatCount(repeatCount);

    if (repeatCount != 0) cmdPtr = cmdBegin;
  }
}

// FillAnalytic states (labels of `FillAnalytic_Base::fill_func()`).
const int _kScanlineInit = 0;
const int _kScanlineAdvance = 1;
const int _kBitScanInit = 2;
const int _kBitScanNext = 3;
const int _kBitScanMatch = 4;
const int _kBitScanEnd = 5;
const int _kScanlineDone0 = 6;
const int _kScanlineDone1 = 7;

/// `FillAnalytic_Base<CompOp>::kPixelsPerOneBit`.
const int _kPixelsPerOneBit = 4;

/// `FillAnalytic_Base<CompOp>::kPixelsPerBitWord` (`BLBitWord` is 64-bit).
const int _kPixelsPerBitWord = _kPixelsPerOneBit * 64;

/// `PrivateBitWordOps::kNumBits`.
const int _kNumBits = 64;

/// Masks of the `VLoop` composited per `compositeVSpanWithGA()` call.
const int _kVMaskBatch = 256;

/// VLoops of at most this many pixels are composited pixel by pixel.
const int _kVMaskPerPixel = 4;
final Uint8List _vMask = Uint8List(_kVMaskBatch);

/// `FillAnalytic_Base<CompOp>::fill_func()`.
void fillAnalytic(CompOpBase compOp, ContextData ctxData, FillData fillData,
    FetchData fetchData) {
  final int bpp = compOp.dstBpp;

  int y = fillData.box.y0 & 0xFFFFFFFF;
  final int dstStride = ctxData.dst.stride;
  int dstPtr = ctxData.dst.pixelOffset + y * dstStride;

  final Uint64List bits = fillData.bits;
  int bitPtr = fillData.bitTopPtr;
  int bitPtrEnd = 0;
  final Uint32List cells = fillData.cells;
  int cellPtr = fillData.cellTopPtr;

  final int bitStride = fillData.bitStride >> 3;
  final int cellStride = fillData.cellStride >> 2;

  final int globalAlpha = fillData.alpha;
  final int fillRuleMask = fillData.fillRuleMask;

  compOp.bindDst(ctxData);
  compOp.spanInitY(ctxData, fetchData, y);

  y = (fillData.box.y1 & 0xFFFFFFFF) - y;

  int x0 = 0;
  final int xEnd = fillData.box.x1 & 0xFFFFFFFF;
  int xOff = 0;

  int i = 0;
  int cov = 0;
  int msk = 0;

  int bitWord = 0;
  int bitWordTmp;

  int state = _kScanlineInit;

  for (;;) {
    switch (state) {
      // Scanline Iterator
      // -----------------

      // This loop is used to quickly test bit_words in `bit_ptr`. In some
      // cases the whole scanline could be empty, so this loop makes sure we
      // won't enter more complicated loops if this happens. It's also used to
      // quickly find the first bit, which is non-zero - in that case it jumps
      // directly to BitMatch section.
      case _kScanlineAdvance:
        dstPtr += dstStride;
        cellPtr += cellStride;
        compOp.advanceY();
        state = _kScanlineInit;
        continue;

      case _kScanlineInit:
        xOff = 0;
        bitWord = 0;
        bitPtrEnd = bitPtr + bitStride;

        do {
          bitWord |= bits[bitPtr++];
          if (bitWord != 0) break;
          xOff += _kPixelsPerBitWord;
        } while (bitPtr != bitPtrEnd);

        if (bitWord != 0) {
          state = _kBitScanInit;
          continue;
        }

        if (--y == 0) return;
        state = _kScanlineAdvance;
        continue;

      // BitScan
      // -------

      // Called by Scanline iterator on the first non-zero BitWord it
      // matches. The responsibility of BitScan is to find the first bit in
      // the passed BitWord followed by matching the bit that ends this
      // match. This would essentially produce the first [x0, x1) span that
      // has to be composited as 'VMask' loop.
      case _kBitScanInit:
        x0 = IntOps.ctz64(bitWord);
        bits[bitPtr - 1] = 0;
        bitWordTmp = -1 << x0;
        x0 = x0 * _kPixelsPerOneBit + xOff;

        // Load the given cells to `m0` and clear the BitWord and all cells it
        // represents in memory. This is important as the compositor has to
        // clear the memory during composition. If this is a rare case where
        // `x0` points at the end of the raster there is still one cell that
        // is non-zero. This makes sure it's cleared.
        dstPtr += x0 * bpp;
        cellPtr += x0;
        compOp.spanStartX(x0);

        // Rare case - line rasterized at the end of the raster boundary. In
        // 99% cases this is a clipped line that was rasterized as
        // vertical-only line at the end of the render box. This is a
        // completely valid case that produces nothing.
        if (x0 >= xEnd) {
          state = _kScanlineDone0;
          continue;
        }

        // Setup compositor and source/destination parts.
        cov = 256 << (A8Info.kShift + 1);
        msk = 0;

        // If `bit_word ^ bit_word_tmp` results in non-zero value it means
        // that the current span ends within the same BitWord, otherwise the
        // span crosses multiple BitWords.
        bitWord ^= bitWordTmp;
        if (bitWord != 0) {
          state = _kBitScanMatch;
          continue;
        }

        // Okay, so the span crosses multiple BitWords. Firstly we have to
        // make sure this was not the last one. If that's the case we must
        // terminate the scanning immediately.
        i = _kNumBits;
        if (bitPtr == bitPtrEnd) {
          state = _kBitScanEnd;
          continue;
        }

        state = _kBitScanNext;
        continue;

      // A BitScan loop - iterates over all consecutive BitWords and finds
      // those that don't have all bits set to 1.
      case _kBitScanNext:
        for (;;) {
          bitWord = ~bits[bitPtr];
          bits[bitPtr++] = 0;
          xOff += _kPixelsPerBitWord;

          if (bitWord != 0) {
            state = _kBitScanMatch;
            break;
          }

          if (bitPtr == bitPtrEnd) {
            state = _kBitScanEnd;
            break;
          }
        }
        continue;

      case _kBitScanMatch:
        i = IntOps.ctz64(bitWord);
        state = _kBitScanEnd;
        continue;

      case _kBitScanEnd:
        // `shift_to_end(ones(), i)` - `i` can be `kNumBits`, the shift count
        // is masked like the hardware does.
        bitWordTmp = -1 << (i & 63);
        i *= _kPixelsPerOneBit;
        bitWord ^= bitWordTmp;
        i += xOff;

        // In cases where the raster width is not a multiply of
        // `pixels_per_one_bit` we must make sure we won't overflow it.
        if (i > xEnd) i = xEnd;

        // `i` is now the number of pixels (and cells) to composite by using
        // `v_mask`.
        i -= x0;
        x0 += i;

        // VLoop
        // -----

        cov = (cov + cells[cellPtr]).toSigned(32);
        cells[cellPtr] = 0;
        msk = _calcMask(cov, fillRuleMask, globalAlpha);

        // Upstream composites each pixel with `composite_pixel_masked()`
        // right after computing its mask; the port collects up to
        // `_kVMaskBatch` masks and composites them with
        // `compositeVSpanWithGA()`, which applies the same per-pixel
        // operation (the compositor doesn't read the cells). Short loops
        // composite pixel by pixel like upstream (less overhead).
        if (i <= _kVMaskPerPixel) {
          while (i != 0) {
            i--;
            cellPtr++;
            dstPtr = compOp.compositePixelMasked(dstPtr, msk);

            cov = (cov + cells[cellPtr]).toSigned(32);
            cells[cellPtr] = 0;
            msk = _calcMask(cov, fillRuleMask, globalAlpha);
          }
        }
        while (i != 0) {
          final int n = i < _kVMaskBatch ? i : _kVMaskBatch;
          final Uint8List vMask = _vMask;
          for (int k = 0; k < n; k++) {
            vMask[k] = msk;
            cellPtr++;

            cov = (cov + cells[cellPtr]).toSigned(32);
            cells[cellPtr] = 0;
            msk = _calcMask(cov, fillRuleMask, globalAlpha);
          }
          dstPtr = compOp.compositeVSpanWithGA(dstPtr, vMask, 0, n);
          i -= n;
        }

        if (x0 >= xEnd) {
          state = _kScanlineDone1;
          continue;
        }

        // BitGap
        // ------

        // If we are here we are at the end of `v_mask` loop. There are two
        // possibilities:
        //
        //   1. There is a gap between bits in a single or multiple BitWords.
        //      This means that there is a possibility for a `c_mask` loop
        //      which could be solid, masked, or have zero-mask (a real gap).
        //
        //   2. This was the last span and there are no more bits in
        //      consecutive BitWords. We will not consider this as a special
        //      case and just process the remaining BitWords in a normal way
        //      (scanning until the end of the current scanline).
        bool done = false;
        while (bitWord == 0) {
          xOff += _kPixelsPerBitWord;
          if (bitPtr == bitPtrEnd) {
            done = true;
            break;
          }
          bitWord = bits[bitPtr++];
        }

        if (done) {
          state = _kScanlineDone1;
          continue;
        }

        i = IntOps.ctz64(bitWord);
        bitWord ^= -1 << i;
        bits[bitPtr - 1] = 0;

        i = i * _kPixelsPerOneBit + xOff - x0;
        x0 += i;
        cellPtr += i;

        assert(x0 <= xEnd);

        if (msk == 0) {
          dstPtr += i * bpp;
          compOp.spanAdvanceX(x0, i);
        } else {
          dstPtr = compOp.compositeCSpan(dstPtr, i, msk);
        }

        state = bitWord != 0 ? _kBitScanMatch : _kBitScanNext;
        continue;

      case _kScanlineDone0:
        cells[cellPtr] = 0;
        state = _kScanlineDone1;
        continue;

      case _kScanlineDone1:
        dstPtr -= x0 * bpp;
        cellPtr -= x0;
        compOp.spanEndX(x0);

        if (--y == 0) return;

        bitPtr = bitPtrEnd;
        state = _kScanlineAdvance;
        continue;
    }
  }
}

/// `FillAnalytic_Base<CompOp>::calc_mask()`.
@pragma('vm:prefer-inline')
int _calcMask(int cov, int fillRuleMask, int globalAlpha) {
  const int c = A8Info.kScale;
  int m = (((cov >> (A8Info.kShift + 1)) & fillRuleMask) - c).toSigned(32);
  if (m < 0) m = -m;
  if (m > c) m = c;

  return (m * globalAlpha) >>> 8;
}

/// `FillDispatch<kFillType, CompOp>::Fill::fill_func` bound to [compOp].
///
/// The compositor (with its fetcher) is reused by every call of the returned
/// function; it's fully reinitialized by each fill (upstream creates it on
/// the stack).
FillFunc makeFillFunc(int fillType, CompOpBase compOp) {
  switch (fillType) {
    case FillType.kBoxA:
      return (ContextData ctxData, FillData fillData, FetchData fetchData) =>
          fillBoxA(compOp, ctxData, fillData, fetchData);
    case FillType.kMask:
      return (ContextData ctxData, FillData fillData, FetchData fetchData) =>
          fillMask(compOp, ctxData, fillData, fetchData);
    case FillType.kAnalytic:
      return (ContextData ctxData, FillData fillData, FetchData fetchData) =>
          fillAnalytic(compOp, ctxData, fillData, fetchData);
    default:
      throw ArgumentError.value(fillType, 'fillType');
  }
}
