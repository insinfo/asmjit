// Port of blend2d/pipeline/jit/fetchpixelptrpart_p.h and
// fetchpixelptrpart.cpp.

part of 'jit.dart';

/// Pixel pointer fetch part (`FetchPixelPtrPart`).
///
/// This is a correct approach for fetching pixels from a destination
/// (the pointer is managed by the fill part).
class FetchPixelPtrPart extends FetchPart {
  /// Pixel pointer.
  BaseReg? _ptr;

  /// Pixel pointer alignment (updated by FillPart|CompOpPart).
  Alignment _alignment = Alignment.byte1;

  FetchPixelPtrPart(super.pc, super.fetchType, super.format) {
    _partFlags |= PipePartFlags.kMaskedAccess | PipePartFlags.kAdvanceXIsSimple;
    _maxVecWidthSupported = pc.kMaxPlatformWidth;
    _maxPixels = FetchPart.kUnlimitedMaxPixels;
  }

  /// Initializes the pixel pointer to `p`.
  void initPtr(BaseReg p) => _ptr = p;

  /// Returns the pixel-pointer.
  BaseReg get ptr => _ptr!;

  /// Returns the pixel-pointer alignment.
  Alignment get alignment => _alignment;

  /// Sets the pixel-pointer alignment.
  void setAlignment(Alignment alignment) => _alignment = alignment;

  /// Resets the pixel-pointer alignment.
  void resetAlignment() => _alignment = Alignment.byte1;

  @override
  void fetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    fetchPixels(pc, p, n, flags, fetchInfo, _ptr!, _alignment,
        AdvanceMode.kNoAdvance, predicate);
  }
}
