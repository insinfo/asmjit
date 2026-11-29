// Port of blend2d/pipeline/reference/pixelbufferptr_p.h (`PixelBufferPtr`).
//
// The pointer is a byte index into a pixel buffer (see pipedefs.dart).
// Upstream doesn't use the class in the reference pipeline at the moment;
// it is ported for completeness.

/// `bl::Pipeline::Reference::PixelBufferPtr<BytesPerPixel>`.
final class PixelBufferPtr {
  /// `kBytesPerPixel`.
  final int bytesPerPixel;

  int ptr;
  int stride;

  PixelBufferPtr(this.bytesPerPixel, [this.ptr = 0, this.stride = 0]);

  /// `init_rect(x, y, width)`.
  ///
  /// Each AdvanceY would advance to the beginning of the next scanline from
  /// the end of the current scanline. Since this is a FillRect operation we
  /// assume that we would never skip a scanline, which makes this trick
  /// possible.
  void initRect(int x, int y, int width) {
    advanceY(y);
    advanceX(x);
    stride -= (width & 0xFFFFFFFF) * bytesPerPixel;
  }

  /// `init_generic(y)`.
  void initGeneric(int y) => advanceY(y);

  /// `advance_x(x)`.
  void advanceX([int x = 1]) => ptr += (x & 0xFFFFFFFF) * bytesPerPixel;

  /// `advance_y(y)`.
  void advanceY([int y = 1]) => ptr += (y & 0xFFFFFFFF) * stride;

  /// `deadvanceX(x)`.
  void deadvanceX(int x) => ptr -= (x & 0xFFFFFFFF) * bytesPerPixel;
}
