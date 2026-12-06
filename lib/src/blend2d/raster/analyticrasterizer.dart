// Port of blend2d/raster/analyticrasterizer_p.h: `AnalyticCellStorage`,
// `AnalyticUtils`, `AnalyticState`, `AnalyticActiveEdge` and
// `AnalyticRasterizer` - rasterizes edges (fixed point 24.8 lines) into a
// dense cell buffer (cover/area per pixel, `uint32_t`) and a shadow
// bit-buffer (one bit per `BL_PIPE_PIXELS_PER_ONE_BIT` cells).
//
// Representation: the cell buffer is a `Uint32List` and the bit-buffer a
// `Uint64List` of 64-bit `BLBitWord`s (`PrivateBitWordOps` of
// blend2d/support/bitops.dart); upstream's pointers are indexes into them,
// strides are in bytes like upstream. The `OPTIONS` template parameter is a
// runtime `options` argument. Integer arithmetic is done on Dart ints:
// cover/area values are kept signed (upstream's `uint32_t` arithmetic is
// modulo 2^32, which the `Uint32List` stores reproduce), state values never
// leave the `int` range for valid inputs (results of `prepare()`'s 64-bit
// divisions are wrapped to 32 bits like upstream's conversions).
import 'dart:typed_data';

import '../support/bitops.dart';
import 'edgestorage.dart';

/// Analytic rasterizer cell and bit-vector storage (`AnalyticCellStorage`).
final class AnalyticCellStorage {
  /// BitWord buffer.
  Uint64List bits = Uint64List(0);

  /// BitWord index at top-left corner (`bit_ptr_top`).
  int bitPtrTop = 0;

  /// BitWord stride [in bytes].
  int bitStride = 0;

  /// Cell buffer.
  Uint32List cells = Uint32List(0);

  /// Cell index at top-left corner (`cell_ptr_top`).
  int cellPtrTop = 0;

  /// Cell stride [in bytes].
  int cellStride = 0;

  /// `init(bit_ptr_top, bit_stride, cell_ptr_top, cell_stride)`.
  void init(Uint64List bits, int bitPtrTop, int bitStride, Uint32List cells,
      int cellPtrTop, int cellStride) {
    this.bits = bits;
    this.bitPtrTop = bitPtrTop;
    this.bitStride = bitStride;
    this.cells = cells;
    this.cellPtrTop = cellPtrTop;
    this.cellStride = cellStride;
  }

  /// `reset()`.
  void reset() {
    bits = Uint64List(0);
    bitPtrTop = 0;
    bitStride = 0;
    cells = Uint32List(0);
    cellPtrTop = 0;
    cellStride = 0;
  }
}

/// Analytic rasterizer utilities (`AnalyticUtils`).
abstract final class AnalyticUtils {
  /// `apply_sign_mask(x, mask)`: a sign mask must have all bits either zero
  /// (no change) or ones (inverts the sign).
  @pragma('vm:prefer-inline')
  static int applySignMask(int x, int mask) => (x ^ mask) - mask;
}

/// Analytic rasterizer state (`AnalyticState`).
///
/// This state can be used to temporarily terminate rasterization. It's used
/// in case that the context uses banding (large inputs) or asynchronous
/// rendering possibly combined with multithreading.
base class AnalyticState {
  /// This flag is always set by `AnalyticRasterizer::prepare()`, however,
  /// it can be ignored completely if the line is not horizontally oriented.
  static const int kFlagInitialScanline = 0x00000001;

  /// Flag set if the line is strictly vertical (dy == 0) or if it fits into
  /// a single cell. These are two special cases handled differently.
  static const int kFlagVertOrSingle = 0x00000002;

  /// Set if the line is rasterized from right to left.
  static const int kFlagRightToLeft = 0x00000004;

  int ex0 = 0, ey0 = 0, ex1 = 0, ey1 = 0;
  int fx0 = 0, fy0 = 0, fx1 = 0, fy1 = 0;

  int xErr = 0, yErr = 0;
  int xDlt = 0, yDlt = 0;
  int xRem = 0, yRem = 0;
  int xLift = 0, yLift = 0;

  int dx = 0, dy = 0;
  int savedFy1 = 0;
  int flags = 0;

  /// Copies the state (`*this = other`).
  @pragma('vm:prefer-inline')
  void assignState(AnalyticState s) {
    ex0 = s.ex0;
    ey0 = s.ey0;
    ex1 = s.ex1;
    ey1 = s.ey1;
    fx0 = s.fx0;
    fy0 = s.fy0;
    fx1 = s.fx1;
    fy1 = s.fy1;
    xErr = s.xErr;
    yErr = s.yErr;
    xDlt = s.xDlt;
    yDlt = s.yDlt;
    xRem = s.xRem;
    yRem = s.yRem;
    xLift = s.xLift;
    yLift = s.yLift;
    dx = s.dx;
    dy = s.dy;
    savedFy1 = s.savedFy1;
    flags = s.flags;
  }
}

/// `AnalyticActiveEdge<int>`.
final class AnalyticActiveEdge {
  /// Rasterizer state.
  final AnalyticState state = AnalyticState();

  /// Sign bit, for making cover/area negative.
  int signBit = 0;

  /// Start of point data (advanced during rasterization) - word index of
  /// an `EdgePoint<int>` in [EdgeArena.mem].
  int cur = 0;

  /// End of point data.
  int end = 0;

  /// Next active edge (single-linked list).
  AnalyticActiveEdge? next;
}

const int _kScale = A8Info.kScale;
const int _kShift = A8Info.kShift;
const int _kMask = A8Info.kMask;
const int _kOnes = -1;

// `goto` targets of the horizontal loops of `rasterize()`.
const int _kHorzTop = 0;
const int _kHorzSkip = 1;
const int _kHorzInside = 2;

/// Analytic rasterizer (`AnalyticRasterizer`).
///
/// This rasterizer is designed to provide some customization through
/// `OPTIONS`. It's well suited for both small and large paths having any
/// number of input vertices. The algorithm is based on AGG rasterizer, but
/// was improved to always render from top to bottom (to support banding)
/// and to use dense cell representation instead of cell spans or any other
/// sparse cell representation.
///
/// To mark cells that are non-zero (and have to be processed by the
/// compositor) it uses a fixed bit vectors per each scanline where 1 bit
/// represents N cells (and thus N target pixels). This has a huge advantage
/// as the compositor can skip pixels in hundreds by just checking the bit
/// vector without having to process cells that are zero.
///
/// Since the rasterizer requires dense cell buffer and expects this buffer
/// to be zero initialized, the compositor should zero all cells and bits it
/// processes so the buffer is ready for another rasterization.
final class AnalyticRasterizer extends AnalyticState {
  /// Rasterizer uses banding technique.
  static const int kOptionBandingMode = 0x0004;

  /// Takes `_band_offset` into consideration.
  static const int kOptionBandOffset = 0x0008;

  /// BitStride is equal to sizeof(BLBitWord).
  static const int kOptionEasyBitStride = 0x0010;

  /// Record minimum and maximum X coordinate so the compositor can optimize
  /// bit scanning - this means it would start at BitWord that has minimum X
  /// and end at BitWord that has maximum X.
  static const int kOptionRecordMinXMaxX = 0x0020;

  /// `sizeof(BLBitWord)`.
  static const int kBitWordSize = 8;

  /// Bit operations that the rasterizer uses (`PrivateBitWordOps`, used
  /// through the specialized helpers at the end of this file).
  static const ParametrizedBitOps bitOps = ParametrizedBitOps.privateBitWordOps;

  /// BitWords and Cells, initialized by `init()`, never modified.
  final AnalyticCellStorage cellStorage = AnalyticCellStorage();

  // Shortcuts of [cellStorage] (strides in elements).
  Uint64List _bits = Uint64List(0);
  Uint32List _cells = Uint32List(0);
  int _bitStrideW = 0;
  int _cellStrideW = 0;

  /// Sign mask (`0` or `-1`, i.e. all ones).
  int signMask = 0;

  /// Height of a rendering band (number of scanlines).
  int bandHeight = 0;

  /// Offset to the first scanline in the current band.
  int bandOffset = 0;

  /// End of the current band (_band_offset + _band_height - 1).
  int bandEnd = 0;

  /// Recorded minimum X, only updated when `kOptionRecordMinXMaxX` is set.
  int cellMinX = 0;

  /// Recorded maximum X, only updated when `kOptionRecordMinXMaxX` is set.
  int cellMaxX = 0;

  /// The port's addition: `0` when bit words are written LSB-first (the
  /// port's `PrivateBitWordOps`, read by the reference pipelines), `63` when
  /// they are written MSB-first - upstream's `BitOrder::kPrivate` of
  /// non-x86 targets, which JIT pipelines read there (see [bitsMsb]).
  int _bitFlip = 0;

  /// Whether bit words are written MSB-first (for a JIT pipeline on a
  /// non-x86 host, which then reads them in place without reversing them).
  bool get bitsMsb => _bitFlip != 0;
  set bitsMsb(bool msb) => _bitFlip = msb ? 63 : 0;

  // Initialization
  // --------------

  /// `init(bit_ptr_top, bit_stride, cell_ptr_top, cell_stride, band_offset,
  /// band_height)` (strides in bytes).
  void init(Uint64List bits, int bitPtrTop, int bitStride, Uint32List cells,
      int cellPtrTop, int cellStride, int bandOffset, int bandHeight) {
    // Reset most members so the compiler doesn't think some of them are used
    // uninitialized in case we save state of a vertical only line, etc...
    //
    // We don't reset coords & dx/dy as they are always properly set by
    // `prepare()`.
    xErr = 0;
    yErr = 0;
    xDlt = 0;
    yDlt = 0;
    xRem = 0;
    yRem = 0;
    xLift = 0;
    yLift = 0;
    flags = 0;

    // AnalyticRasterizer members.
    cellStorage.init(bits, bitPtrTop, bitStride, cells, cellPtrTop, cellStride);
    _bits = bits;
    _cells = cells;
    _bitStrideW = bitStride >> 3;
    _cellStrideW = cellStride >> 2;
    signMask = 0;
    this.bandHeight = bandHeight;
    this.bandOffset = bandOffset;
    bandEnd = bandOffset + bandHeight - 1;

    resetBounds();
  }

  // Accessors
  // ---------

  /// `bit_ptr_top()`.
  int get bitPtrTop => cellStorage.bitPtrTop;

  /// `bit_stride<OPTIONS>()` (in BitWords).
  @pragma('vm:prefer-inline')
  int _bitStrideOf(int options) =>
      (options & kOptionEasyBitStride) != 0 ? 1 : _bitStrideW;

  /// `cell_ptr_top()`.
  int get cellPtrTop => cellStorage.cellPtrTop;

  /// `cell_stride()` (in bytes).
  int get cellStride => cellStorage.cellStride;

  /// `set_sign_mask_from_bit(sign_bit)`.
  @pragma('vm:prefer-inline')
  void setSignMaskFromBit(int signBit) {
    signMask = -signBit;
  }

  // Global Bounds
  // -------------

  /// `has_bounds()`.
  bool hasBounds() => cellMinX <= cellMaxX;

  /// `reset_bounds()`.
  void resetBounds() {
    cellMinX = 0xFFFFFFFF;
    cellMaxX = 0;
  }

  // Save & Restore
  // --------------

  /// `save(state)`.
  @pragma('vm:prefer-inline')
  void save(AnalyticState state) {
    state.assignState(this);
  }

  /// `restore(state)`.
  @pragma('vm:prefer-inline')
  void restore(AnalyticState state) {
    assignState(state);
  }

  // Prepare
  // -------

  /// `prepare_ref(p0, p1)`.
  bool prepareRef(int p0x, int p0y, int p1x, int p1y) {
    // Line should be already reversed in case it has a negative sign.
    assert(p0y <= p1y);

    // Should not happen regularly, but in some edge cases this can happen in
    // cases where a curve was flattened into line segments that don't change
    // vertically or produced by `EdgeBuilderFromSource` that doesn't
    // eliminate strictly horizontal edges.
    if (p0y == p1y) return false;

    var dx = p1x - p0x;
    final dy = p1y - p0y;
    var flags = AnalyticState.kFlagInitialScanline;

    if (dx < 0) {
      flags |= AnalyticState.kFlagRightToLeft;
      dx = -dx;
    }
    this.dx = dx;
    this.dy = dy;

    ex0 = p0x >> _kShift;
    ey0 = p0y >> _kShift;
    ex1 = p1x >> _kShift;
    ey1 = (p1y - 1) >> _kShift;

    fx0 = p0x & _kMask;
    fy0 = p0y & _kMask;
    fx1 = p1x & _kMask;
    fy1 = ((p1y - 1) & _kMask) + 1;

    savedFy1 = fy1;
    if (ey0 != ey1) fy1 = _kScale;

    if (ex0 == ex1 && (ey0 == ey1 || dx == 0)) {
      this.flags = flags | AnalyticState.kFlagVertOrSingle;
      return true;
    }
    this.flags = flags;

    final xBase = dx * _kScale;
    final yBase = dy * _kScale;

    xLift = (xBase ~/ dy).toSigned(32);
    xRem = (xBase % dy).toSigned(32);

    yLift = (yBase ~/ dx).toSigned(32);
    yRem = (yBase % dx).toSigned(32);

    xDlt = dx;
    yDlt = dy;

    xErr = (dy >> 1) - 1;
    yErr = (dx >> 1) - 1;

    if (ey0 != ey1) {
      final p = (_kScale - fy0) * dx;
      xDlt = (p ~/ dy).toSigned(32);
      xErr -= (p % dy).toSigned(32);
      // acc_err_step(_xDlt, _xErr, 0, _dy).
      final m = xErr >> 63;
      xDlt -= m;
      xErr += m & dy;
    }

    if (ex0 != ex1) {
      final p = ((flags & AnalyticState.kFlagRightToLeft) != 0
              ? fx0
              : _kScale - fx0) *
          dy;
      yDlt = (p ~/ dx).toSigned(32);
      yErr -= (p % dx).toSigned(32);
      // acc_err_step(_yDlt, _yErr, 0, _dx).
      final m = yErr >> 63;
      yDlt -= m;
      yErr += m & dx;
    }

    yDlt += fy0;
    return true;
  }

  /// `prepare(p0, p1)`.
  @pragma('vm:prefer-inline')
  bool prepare(int p0x, int p0y, int p1x, int p1y) =>
      prepareRef(p0x, p0y, p1x, p1y);

  /// `prepare(pts[-2], pts[-1])` of an edge vector point at word index [p]
  /// of [mem] (the line from `mem[p - 4], mem[p - 3]` to `mem[p - 2],
  /// mem[p - 1]`).
  @pragma('vm:prefer-inline')
  bool prepareAt(Int32List mem, int p) =>
      prepareRef(mem[p - 4], mem[p - 3], mem[p - 2], mem[p - 1]);

  // Error Accumulation (AnalyticUtils::acc_err_step / acc_err_multi_step)
  // ---------------------------------------------------------------------

  /// `acc_err_step(_xDlt, _xErr, _xRem, _dy)`.
  @pragma('vm:prefer-inline')
  void _accErrStepX() {
    final iter = xErr - xRem;
    // Contains all ones if the iterator has underflown (requires correction).
    final mask = iter >> 63;
    xDlt -= mask; // if (iter < 0) acc++;
    xErr = iter + (mask & dy); // if (iter < 0) iter += correction;
  }

  /// `acc_err_step(_yDlt, _yErr, _yRem, _dx)`.
  @pragma('vm:prefer-inline')
  void _accErrStepY() {
    final iter = yErr - yRem;
    final mask = iter >> 63;
    yDlt -= mask;
    yErr = iter + (mask & dx);
  }

  /// `acc_err_multi_step(acc, iter, step, correction, count)` - returns the
  /// `acc` increment and stores the new `iter` to [_multiIter].
  @pragma('vm:prefer-inline')
  int _accErrMultiStep(int iter, int step, int correction, int count) {
    var i = iter & 0xFFFFFFFF;
    i -= step * (count & 0xFFFFFFFF);

    var n = 0;
    if (i < 0) {
      n = ((-i) + (correction & 0xFFFFFFFF) - 1) ~/ correction;
      i += correction * n;
    }

    _multiIter = i.toSigned(32);
    return n;
  }

  int _multiIter = 0;

  // Advance
  // -------

  /// `advanceToY(y_target)`.
  void advanceToY(int yTarget) {
    if (yTarget <= ey0) return;
    assert(yTarget <= ey1);

    if ((flags & AnalyticState.kFlagVertOrSingle) == 0) {
      final ny = yTarget - ey0;

      xDlt += xLift * (ny - 1);
      xDlt += _accErrMultiStep(xErr, xRem, dy, ny - 1);
      xErr = _multiIter;

      if ((flags & AnalyticState.kFlagRightToLeft) != 0) {
        fx0 -= xDlt;
        if (fx0 < 0) {
          final nx = -(fx0 >> _kShift);
          assert(nx <= ex0 - ex1);
          ex0 -= nx;
          fx0 &= _kMask;

          yDlt += _accErrMultiStep(yErr, yRem, dx, nx);
          yErr = _multiIter;
          yDlt += yLift * nx;
        }

        if (!(dy >= dx)) {
          if (fx0 == 0) {
            fx0 = _kScale;
            ex0--;

            _accErrStepY();
            yDlt += yLift;
          }
        }

        if (yTarget == ey1 && dy >= dx) {
          fy1 = savedFy1;
          xDlt = ((ex0 - ex1) << _kShift) + fx0 - fx1;
          assert(xDlt >= 0);
        } else {
          xDlt = xLift;
          _accErrStepX();
        }
      } else {
        fx0 += xDlt;
        if (fx0 >= _kScale) {
          final nx = fx0 >> _kShift;
          assert(nx <= ex1 - ex0);
          ex0 += nx;
          fx0 &= _kMask;

          yDlt += _accErrMultiStep(yErr, yRem, dx, nx);
          yErr = _multiIter;
          yDlt += yLift * nx;
        }

        if (yTarget == ey1 && dy >= dx) {
          fy1 = savedFy1;
          xDlt = ((ex1 - ex0) << _kShift) + fx1 - fx0;
          assert(xDlt >= 0);
        } else {
          xDlt = xLift;
          _accErrStepX();
        }
      }

      if (dy >= dx) {
        yDlt &= _kMask;
      } else {
        var y = ny;
        if ((flags & AnalyticState.kFlagInitialScanline) != 0) y--;
        yDlt -= y * _kScale;
        assert(yDlt >= 0);
      }
    } else {
      if (yTarget == ey1) fy1 = savedFy1;
    }

    fy0 = 0;
    ey0 = yTarget;
    flags &= ~AnalyticState.kFlagInitialScanline;
  }

  // Rasterize
  // ---------

  /// `rasterize<OPTIONS>()`: rasterizes the prepared line (or the part of it
  /// within the current band in banding mode). Returns `true` if the line
  /// was fully rasterized.
  bool rasterize(int options) {
    assert(ey0 >= bandOffset);

    final banding = (options & kOptionBandingMode) != 0;
    final cells = _cells;
    final bits = _bits;
    final flip = _bitFlip;
    final bitStride = _bitStrideOf(options);
    final cellStride = _cellStrideW;
    final sm = signMask;

    // Adjust `_ey1_end` in case the line crosses the current band and
    // banding is enabled.
    var ey1End = ey1;
    if (banding && bandEnd < ey1End) ey1End = bandEnd;

    // Number of scanlines to rasterize excluding the first one.
    var i = ey1End - ey0;
    var yOffset = ey0;

    if ((options & kOptionBandOffset) != 0) yOffset -= bandOffset;

    var bitPtr = cellStorage.bitPtrTop + yOffset * bitStride;
    var cellPtr = cellStorage.cellPtrTop + yOffset * cellStride;

    if (banding) {
      // Advance `_ey0` so it's valid for a next band if it crosses the
      // current one.
      ey0 += i + 1;
    }

    final fullCover = (_kScale ^ sm) - sm;
    if ((flags & AnalyticState.kFlagVertOrSingle) != 0) {
      // ....x....    .........
      // ....x....    .........
      // ....x.... or ....x....
      // ....x....    .........
      // ....x....    .........
      int cover;
      final area = fx0 + fx1;

      _updateMinX(options, ex0);
      _updateMaxX(options, ex0);

      final bitIndex = ex0 >>> 2; // / BL_PIPE_PIXELS_PER_ONE_BIT
      final bitMask = _indexAsMask((bitIndex & 63) ^ flip);

      bitPtr += bitIndex >>> 6;
      cellPtr += ex0;

      // First scanline or a line that occupies a single cell only. In case
      // of banding support this code can run multiple times, but it's safe
      // as we adjust both `_fy0` and `_fy1` accordingly.
      cover = ((fy1 - fy0) ^ sm) - sm;

      _cellMerge(cells, cellPtr, cover, cover * area);
      bits[bitPtr] |= bitMask;

      if (banding) {
        if (i == 0) {
          // Single cell line.
          if (ey0 > ey1) return true;

          // Border case: If the next scanline is end-of-line we must update
          // both `_fy0` and `_fy1` as we will only go through the same code
          // again.
          fy0 = 0;
          fy1 = ey0 == ey1 ? savedFy1 : _kScale;
          return false;
        }
      } else {
        // Single cell line.
        if (i == 0) return true;
      }

      // All scanlines between [_ey0:_ey1], exclusive.
      bitPtr += bitStride;
      cellPtr += cellStride;

      cover = fullCover;
      while (--i != 0) {
        _cellMerge(cells, cellPtr, cover, cover * area);
        cellPtr += cellStride;

        bits[bitPtr] |= bitMask;
        bitPtr += bitStride;
      }

      if (banding) {
        if (ey0 <= ey1) {
          // Handle end-of-band case - renders the last scanline.
          _cellMerge(cells, cellPtr, cover, cover * area);
          bits[bitPtr] |= bitMask;

          // Border case: If the next scanline is end-of-line we must update
          // `_fy1` as we will only go through the initial cell next time.
          fy0 = 0;
          fy1 = ey0 == ey1 ? savedFy1 : _kScale;
          return false;
        }
      }

      // Special case - last scanline of the line.
      cover = (savedFy1 ^ sm) - sm;
      _cellMerge(cells, cellPtr, cover, cover * area);
      bits[bitPtr] |= bitMask;

      // Line ends within this band.
      return true;
    } else if (dy >= dx) {
      if (banding && ey0 <= ey1) i++;

      if ((flags & AnalyticState.kFlagRightToLeft) != 0) {
        // ......x..
        // .....xx..
        // ....xx...
        // ...xx....
        // ...x.....
        _updateMaxX(options, ex0);

        for (;;) {
          // First and/or last scanline is a special-case that must consider
          // `_fy0` and `_fy1`. If this is a rasterizer that uses banding
          // then this case will also be executed as a start of each band,
          // which is fine as it can handle all cases by design.
          var area = fx0;
          int cov0, cov1;

          fx0 -= xDlt;
          var single = true;
          if (fx0 < 0) {
            ex0--;
            fx0 += _kScale;
            yDlt &= _kMask;

            if (area == 0) {
              area = _kScale;
              _accErrStepY();
              yDlt += yLift;
              // goto VertRightToLeftSingleFirstOrLast;
            } else {
              single = false;
              _bitSet(options, bits, bitPtr, (ex0 + 0) >>> 2, flip);
              _bitSet(options, bits, bitPtr, (ex0 + 1) >>> 2, flip);
              cov0 = ((yDlt - fy0) ^ sm) - sm;
              area = cov0 * area;
              _cellMerge(cells, cellPtr + ex0 + 1, cov0, area);

              cov0 = ((fy1 - yDlt) ^ sm) - sm;
              area = cov0 * (fx0 + _kScale);
              _cellMerge(cells, cellPtr + ex0, cov0, area);

              _accErrStepY();
              yDlt += yLift;
            }
          }
          if (single) {
            // VertRightToLeftSingleFirstOrLast:
            _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);
            cov0 = ((fy1 - fy0) ^ sm) - sm;
            area = cov0 * (area + fx0);
            _cellMerge(cells, cellPtr + ex0, cov0, area);
          }

          fy0 = 0;
          bitPtr += bitStride;
          cellPtr += cellStride;

          if (i == 0) {
            _updateMinX(options, ex0);
            if (banding) {
              if (ey0 > ey1) return true;

              xDlt = xLift;
              _accErrStepX();
              return false;
            } else {
              return true;
            }
          }

          // All scanlines between [_ey0:_ey1], exclusive.
          while (--i != 0) {
            xDlt = xLift;
            _accErrStepX();

            area = fx0;
            fx0 -= xDlt;

            var singleInLoop = true;
            if (fx0 < 0) {
              ex0--;
              fx0 += _kScale;
              yDlt &= _kMask;

              if (area == 0) {
                area = _kScale;
                _accErrStepY();
                yDlt += yLift;
                // goto VertRightToLeftSingleInLoop;
              } else {
                singleInLoop = false;
                _bitSet(options, bits, bitPtr, (ex0 + 0) >>> 2, flip);
                _bitSet(options, bits, bitPtr, (ex0 + 1) >>> 2, flip);
                bitPtr += bitStride;

                cov1 = (yDlt ^ sm) - sm;
                area = cov1 * area;
                cells[cellPtr + ex0 + 2] += area;

                cov0 = fullCover - cov1;
                cov1 = (cov1 << 9) - area;
                area = cov0 * (fx0 + _kScale);

                cov0 = (cov0 << 9) - area;
                cov1 = cov1 + area;

                cells[cellPtr + ex0 + 0] += cov0;
                cells[cellPtr + ex0 + 1] += cov1;
                cellPtr += cellStride;

                _accErrStepY();
                yDlt += yLift;
              }
            }
            if (singleInLoop) {
              // VertRightToLeftSingleInLoop:
              _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);
              bitPtr += bitStride;
              area = fullCover * (area + fx0);

              _cellMerge(cells, cellPtr + ex0, fullCover, area);
              cellPtr += cellStride;
            }
          }

          if (banding) {
            if (ey0 >= ey1) {
              // Last scanline, we will do it either now or in the next band
              // (border-case).
              fy1 = savedFy1;
              xDlt = ((ex0 - ex1) << _kShift) + fx0 - fx1;
              assert(xDlt >= 0);

              // Border case, last scanline is the first scanline in the
              // next band.
              if (ey0 == ey1) {
                _updateMinX(options, ex0);
                return false;
              }
            } else {
              _updateMinX(options, ex0);
              xDlt = xLift;
              _accErrStepX();
              return false;
            }
          } else {
            // Prepare the last scanline.
            fy1 = savedFy1;
            xDlt = ((ex0 - ex1) << _kShift) + fx0 - fx1;
            assert(xDlt >= 0);
          }
        }
      } else {
        // ..x......
        // ..xx.....
        // ...xx....
        // ....xx...
        // .....x...
        _updateMinX(options, ex0);

        for (;;) {
          // First and/or last scanline is a special-case that must consider
          // `_fy0` and `_fy1`. If this is a rasterizer that uses banding
          // then this case will also be executed as a start of each band,
          // which is fine as it can handle all cases by design.
          var area = fx0;
          int cov0, cov1;

          fx0 += xDlt;
          _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);

          if (fx0 <= _kScale) {
            cov0 = ((fy1 - fy0) ^ sm) - sm;
            area = cov0 * (area + fx0);
            _cellMerge(cells, cellPtr + ex0, cov0, area);

            if (fx0 == _kScale) {
              ex0++;
              fx0 = 0;
              yDlt += yLift;
              _accErrStepY();
            }
          } else {
            ex0++;
            fx0 &= _kMask;
            yDlt &= _kMask;
            _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);

            cov0 = ((yDlt - fy0) ^ sm) - sm;
            area = cov0 * (area + _kScale);
            _cellMerge(cells, cellPtr + ex0 - 1, cov0, area);

            cov0 = ((fy1 - yDlt) ^ sm) - sm;
            area = cov0 * fx0;
            _cellMerge(cells, cellPtr + ex0, cov0, area);

            yDlt += yLift;
            _accErrStepY();
          }

          fy0 = 0;
          bitPtr += bitStride;
          cellPtr += cellStride;

          if (i == 0) {
            _updateMaxX(options, ex0);

            if (banding) {
              if (ey0 > ey1) return true;
              yDlt += yLift;
              _accErrStepY();
              return false;
            } else {
              // If this was the only scanline (first and last at the same
              // time) it would end here.
              return true;
            }
          }

          // All scanlines between [_ey0:_ey1], exclusive.
          while (--i != 0) {
            xDlt = xLift;
            _accErrStepX();

            area = fx0;
            fx0 += xDlt;
            _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);

            if (fx0 <= _kScale) {
              bitPtr += bitStride;
              area = fullCover * (area + fx0);

              _cellMerge(cells, cellPtr + ex0, fullCover, area);
              cellPtr += cellStride;

              if (fx0 < _kScale) continue;

              ex0++;
              fx0 = 0;
            } else {
              fx0 &= _kMask;
              yDlt &= _kMask;

              cov0 = (yDlt ^ sm) - sm;
              cov1 = cov0 * (area + _kScale);

              cov0 = (cov0 << 9) - cov1;
              cells[cellPtr + ex0 + 0] += cov0;
              ex0++;

              cov0 = ((_kScale - yDlt) ^ sm) - sm;
              area = cov0 * fx0;

              cov0 = (cov0 << 9) - area + cov1;
              cells[cellPtr + ex0 + 0] += cov0;
              cells[cellPtr + ex0 + 1] += area;
              cellPtr += cellStride;

              _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);
              bitPtr += bitStride;
            }

            yDlt += yLift;
            _accErrStepY();
          }

          if (banding) {
            // Last scanline, we will do it either now or in the next band
            // (border-case).
            if (ey0 >= ey1) {
              fy1 = savedFy1;
              xDlt = ((ex1 - ex0) << _kShift) + fx1 - fx0;
              assert(xDlt >= 0);

              // Border case, last scanline is the first scanline in the
              // next band.
              if (ey0 == ey1) {
                _updateMaxX(options, ex0);
                return false;
              }
            } else {
              _updateMaxX(options, ex0);
              xDlt = xLift;
              _accErrStepX();
              return false;
            }
          } else {
            // Prepare the last scanline.
            fy1 = savedFy1;
            xDlt = ((ex1 - ex0) << _kShift) + fx1 - fx0;
          }
        }
      }
    } else {
      // Since both first and last scanlines are special we set `i` to one
      // and then repeatedly to number of scanlines in the middle, and then
      // to `1` again for the last one. Since this is a horizontally oriented
      // line this overhead is fine and makes the rasterizer cleaner.
      var j = 1;
      var xLocal = (ex0 << _kShift) + fx0;

      var cover = 0;
      var area = 0;
      var entry = _kHorzTop;

      if ((flags & AnalyticState.kFlagRightToLeft) != 0) {
        // .........
        // ......xxx
        // ..xxxxx..
        // xxx......
        // .........
        _updateMaxX(options, ex0);

        if ((flags & AnalyticState.kFlagInitialScanline) != 0) {
          flags &= ~AnalyticState.kFlagInitialScanline;

          j = i;
          i = 1;

          cover = ((yDlt - fy0) ^ sm) - sm;
          assert(cover >= -_kScale && cover <= _kScale);

          if (fx0 - xDlt < 0) {
            entry = _kHorzInside; // goto HorzRightToLeftInside;
          } else {
            xLocal -= xDlt;
            _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);

            cover = ((fy1 - fy0) ^ sm) - sm;
            area = cover * (fx0 * 2 - xDlt);
            _cellMerge(cells, cellPtr + ex0, cover, area);

            if ((xLocal & _kMask) == 0) {
              yDlt += yLift;
              _accErrStepY();
            }

            xDlt = xLift;
            _accErrStepX();

            bitPtr += bitStride;
            cellPtr += cellStride;

            i--;
          }
        }

        for (;;) {
          while (i != 0 || entry != _kHorzTop) {
            if (entry == _kHorzTop) {
              ex0 = (xLocal - 1) >> _kShift;
              fx0 = ((xLocal - 1) & _kMask) + 1;
            }

            if (entry != _kHorzInside) {
              // HorzRightToLeftSkip:
              yDlt -= _kScale;
              cover = (yDlt ^ sm) - sm;
              assert(cover >= -_kScale && cover <= _kScale);
            }
            entry = _kHorzTop;

            // HorzRightToLeftInside:
            xLocal -= xDlt;
            {
              final exLocal = xLocal >> _kShift;
              final fxLocal = xLocal & _kMask;

              _bitFill(options, bits, bitPtr, exLocal >>> 2, ex0 >>> 2, flip);
              area = cover * fx0;

              while (ex0 != exLocal) {
                _cellMerge(cells, cellPtr + ex0, cover, area);

                // acc_err_step(cover, _yErr, _yRem, _dx).
                cover = yLift;
                final iter = yErr - yRem;
                final mask = iter >> 63;
                cover -= mask;
                yErr = iter + (mask & dx);
                yDlt += cover;

                cover = (cover ^ sm) - sm;
                area = cover * _kScale;

                ex0--;
              }

              cover += ((fy1 - yDlt) ^ sm) - sm;
              area = cover * (fxLocal + _kScale);
              _cellMerge(cells, cellPtr + ex0, cover, area);

              if (fxLocal == 0) {
                yDlt += yLift;
                _accErrStepY();
              }
            }

            xDlt = xLift;
            _accErrStepX();

            bitPtr += bitStride;
            cellPtr += cellStride;

            i--;
          }

          fy0 = 0;
          fy1 = _kScale;

          if (banding) {
            if (j == 0) {
              _updateMinX(options, ex0);
              ex0 = (xLocal - 1) >> _kShift;
              fx0 = ((xLocal - 1) & _kMask) + 1;
              return ey0 > ey1;
            }
          } else {
            if (j == 0) {
              _updateMinX(options, ex0);
              return true;
            }
          }

          i = j - 1;
          j = 1;

          if (i == 0) {
            i = 1;
            j = 0;

            final isLast = banding ? ey0 > ey1 : true;
            if (!isLast) continue;

            xDlt = xLocal - ((ex1 << _kShift) + fx1);
            fy1 = savedFy1;

            ex0 = (xLocal - 1) >> _kShift;
            fx0 = ((xLocal - 1) & _kMask) + 1;

            if (fx0 - xDlt >= 0) {
              cover = (fy1 ^ sm) - sm;
              area = cover * (fx0 * 2 - xDlt);

              _cellMerge(cells, cellPtr + ex0, cover, area);
              _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);

              _updateMinX(options, ex0);
              return true;
            }

            entry = _kHorzSkip; // goto HorzRightToLeftSkip;
          }
        }
      } else {
        // .........
        // xxx......
        // ..xxxxx..
        // ......xxx
        // .........
        _updateMinX(options, ex0);

        if ((flags & AnalyticState.kFlagInitialScanline) != 0) {
          flags &= ~AnalyticState.kFlagInitialScanline;

          j = i;
          i = 1;

          cover = ((yDlt - fy0) ^ sm) - sm;
          if (fx0 + xDlt > _kScale) {
            entry = _kHorzInside; // goto HorzLeftToRightInside;
          } else {
            xLocal += xDlt;
            _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);

            // First scanline is only a single pixel, we deal with it here as
            // it's a special case.
            cover = ((fy1 - fy0) ^ sm) - sm;
            area = cover * (fx0 * 2 + xDlt);
            _cellMerge(cells, cellPtr + ex0, cover, area);

            if (fx0 + xDlt == _kScale) {
              yDlt += yLift;
              _accErrStepY();
            }

            xDlt = xLift;
            _accErrStepX();

            bitPtr += bitStride;
            cellPtr += cellStride;

            i--;
          }
        }

        for (;;) {
          while (i != 0 || entry != _kHorzTop) {
            if (entry == _kHorzTop) {
              ex0 = xLocal >> _kShift;
              fx0 = xLocal & _kMask;
            }

            if (entry != _kHorzInside) {
              // HorzLeftToRightSkip:
              yDlt -= _kScale;
              cover = (yDlt ^ sm) - sm;
              assert(cover >= -_kScale && cover <= _kScale);
            }
            entry = _kHorzTop;

            // HorzLeftToRightInside:
            xLocal += xDlt;
            {
              assert(ex0 != (xLocal >> _kShift));

              final exLocal = (xLocal - 1) >> _kShift;
              final fxLocal = ((xLocal - 1) & _kMask) + 1;

              _bitFill(options, bits, bitPtr, ex0 >>> 2, exLocal >>> 2, flip);
              area = cover * (fx0 + _kScale);

              while (ex0 != exLocal) {
                _cellMerge(cells, cellPtr + ex0, cover, area);

                // acc_err_step(cover, _yErr, _yRem, _dx).
                cover = yLift;
                final iter = yErr - yRem;
                final mask = iter >> 63;
                cover -= mask;
                yErr = iter + (mask & dx);
                yDlt += cover;

                cover = (cover ^ sm) - sm;
                area = cover * _kScale;

                ex0++;
              }

              cover += ((fy1 - yDlt) ^ sm) - sm;
              area = cover * fxLocal;
              _cellMerge(cells, cellPtr + ex0, cover, area);

              if (fxLocal == _kScale) {
                yDlt += yLift;
                _accErrStepY();
              }
            }

            xDlt = xLift;
            _accErrStepX();

            bitPtr += bitStride;
            cellPtr += cellStride;

            i--;
          }

          fy0 = 0;
          fy1 = _kScale;

          if (banding) {
            if (j == 0) {
              _updateMaxX(options, ex0);
              ex0 = xLocal >> _kShift;
              fx0 = xLocal & _kMask;
              return ey0 > ey1;
            }
          } else {
            if (j == 0) {
              _updateMaxX(options, ex0);
              return true;
            }
          }

          i = j - 1;
          j = 1;

          if (i == 0) {
            i = 1;
            j = 0;

            final isLast = banding ? ey0 > ey1 : true;
            if (!isLast) continue;

            xDlt = ((ex1 << _kShift) + fx1) - xLocal;
            fy1 = savedFy1;

            ex0 = xLocal >> _kShift;
            fx0 = xLocal & _kMask;

            if (fx0 + xDlt <= _kScale) {
              cover = (fy1 ^ sm) - sm;
              area = cover * (fx0 * 2 + xDlt);

              _cellMerge(cells, cellPtr + ex0, cover, area);
              _bitSet(options, bits, bitPtr, ex0 >>> 2, flip);

              _updateMaxX(options, ex0);
              return true;
            }

            entry = _kHorzSkip; // goto HorzLeftToRightSkip;
          }
        }
      }
    }
  }

  // Min/Max Helpers
  // ---------------

  @pragma('vm:prefer-inline')
  void _updateMinX(int options, int x) {
    if ((options & kOptionRecordMinXMaxX) != 0 && x < cellMinX) cellMinX = x;
  }

  @pragma('vm:prefer-inline')
  void _updateMaxX(int options, int x) {
    if ((options & kOptionRecordMinXMaxX) != 0 && cellMaxX < x) cellMaxX = x;
  }

  // Cell Helpers
  // ------------

  /// `cell_merge(cell_ptr, x, cover, area)` with `cell_ptr + x` = [i].
  @pragma('vm:prefer-inline')
  static void _cellMerge(Uint32List cells, int i, int cover, int area) {
    assert(i >= 0);
    cells[i + 0] += (cover << 9) - area;
    cells[i + 1] += area;
  }

  // Shadow Bit-Array Helpers
  // ------------------------

  /// `bit_set<OPTIONS>(bit_ptr, x)`: sets bit [x] to 1 in a bit-vector
  /// starting at [bitPtr] ([flip]: see [_bitFlip]).
  @pragma('vm:prefer-inline')
  static void _bitSet(
      int options, Uint64List bits, int bitPtr, int x, int flip) {
    if ((options & kOptionEasyBitStride) != 0) {
      bits[bitPtr] |= _indexAsMask(x ^ flip);
    } else {
      // BitOps::bit_array_set_bit(bit_ptr, x).
      bits[bitPtr + (x >>> 6)] |= _indexAsMask((x & 63) ^ flip);
    }
  }

  /// `bit_fill<OPTIONS>(bit_ptr, first, last)`: fills bits between [first]
  /// and [last] (inclusive) in a bit-vector starting at [bitPtr] ([flip]:
  /// see [_bitFlip]).
  @pragma('vm:prefer-inline')
  static void _bitFill(
      int options, Uint64List bits, int bitPtr, int first, int last, int flip) {
    assert(first <= last);

    if ((options & kOptionEasyBitStride) != 0) {
      assert(first < 64);
      assert(last < 64);

      bits[bitPtr] |= _shiftToEnd(_kOnes, first, flip) ^
          _shiftToEnd(_kOnes ^ _indexAsMask(flip), last, flip);
    } else {
      var idxCur = first >>> 6;
      final idxEnd = last >>> 6;

      var mask = _shiftToEnd(_kOnes, first & 63, flip);
      if (idxCur != idxEnd) {
        bits[bitPtr + idxCur] |= mask;
        mask = _kOnes;

        while (++idxCur != idxEnd) {
          bits[bitPtr + idxCur] = mask;
        }
      }

      mask ^= _shiftToEnd(_kOnes ^ _indexAsMask(flip), last & 63, flip);
      bits[bitPtr + idxCur] |= mask;
    }
  }
}

// `PrivateBitWordOps` primitives specialized for its bit order
// (`ParametrizedBitOps.privateBitWordOps`: LSB first, 64-bit words) - the
// generic `ParametrizedBitOps` dispatches on the order and word size at run
// time, which costs too much in the rasterization loops. MSB-first words
// (`AnalyticRasterizer.bitsMsb`) use the LSB index xor 63 and shift right
// to the end.

@pragma('vm:prefer-inline')
int _indexAsMask(int index) {
  assert(ParametrizedBitOps.privateBitWordOps.isLSB);
  return 1 << index;
}

@pragma('vm:prefer-inline')
int _shiftToEnd(int x, int n, int flip) => flip == 0 ? x << n : x >>> n;
