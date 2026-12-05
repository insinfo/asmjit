// Port of blend2d/pipeline/jit/fetchpart_p.h and fetchpart.cpp.

part of 'jit.dart';

/// Pipeline fetch part (`FetchPart`).
class FetchPart extends PipePart {
  static const int kUnlimitedMaxPixels = 64;

  /// Fetch part type.
  final int _fetchType;

  /// Information about a fetched pixel.
  final PixelFetchInfo _fetchInfo;

  /// Pixel type.
  PixelType _pixelType = PixelType.kNone;

  /// True if the fetching should happen in alpha mode (no RGB).
  bool _alphaFetch = false;

  /// Source bytes-per-pixel (only required by pattern fetcher).
  int _bpp = 0;

  /// Maximum pixel step that the fetcher can fetch at a time (0=unlimited).
  int _maxPixels = 1;

  /// Pixel granularity passed to init().
  int _pixelGranularity = 0;

  FetchPart(PipeCompiler pc, this._fetchType, int format)
      : _fetchInfo = PixelFetchInfo.ofFormat(format),
        super(pc, PipePartType.kFetch) {
    _bpp = blFormatInfo[format].depth ~/ 8;
  }

  // Accessors
  // ---------

  /// Returns the fetch type.
  int get fetchType => _fetchType;

  /// Tests whether the fetch-type equals `value`.
  bool isFetchType(int value) => _fetchType == value;

  /// Tests whether the fetch-type is between `first..last`, inclusive.
  bool isFetchTypeRange(int first, int last) =>
      _fetchType >= first && _fetchType <= last;

  /// Tests whether the fetch-type is solid.
  bool get isSolid => isFetchType(FetchType.kSolid);

  /// Tests whether the fetch-type is gradient.
  bool get isGradient =>
      isFetchTypeRange(FetchType.kGradientAnyFirst, FetchType.kGradientAnyLast);

  /// Tests whether the fetch-type is linear gradient.
  bool get isLinearGradient => isFetchTypeRange(
      FetchType.kGradientLinearFirst, FetchType.kGradientLinearLast);

  /// Tests whether the fetch-type is radial gradient.
  bool get isRadialGradient => isFetchTypeRange(
      FetchType.kGradientRadialFirst, FetchType.kGradientRadialLast);

  /// Tests whether the fetch-type is conic gradient.
  bool get isConicGradient => isFetchTypeRange(
      FetchType.kGradientConicFirst, FetchType.kGradientConicLast);

  /// Tests whether the fetch-type is pattern.
  bool get isPattern =>
      isFetchTypeRange(FetchType.kPatternAnyFirst, FetchType.kPatternAnyLast);

  /// Tests whether the fetch is the destination (special type).
  bool get isPixelPtr => isFetchType(FetchType.kPixelPtr);

  /// Returns information about a fetched pixel (a copy, as upstream returns
  /// it by value).
  PixelFetchInfo get fetchInfo => PixelFetchInfo.from(_fetchInfo);

  /// Returns source pixel format.
  int get format => _fetchInfo.format;

  /// Returns source pixel format information.
  BLFormatInfo get formatInfo => _fetchInfo.formatInfo;

  /// Tests whether the fetched pixels contain RGB channels.
  bool get hasRGB => _fetchInfo.hasRGB;

  /// Tests whether the fetched pixels contain Alpha channel.
  bool get hasAlpha => _fetchInfo.hasAlpha;

  /// Returns source bytes-per-pixel (only used when `is_pattern()` is
  /// true).
  int get bpp => _bpp;

  /// Returns the maximum pixels the fetch part can fetch at a time.
  int get maxPixels => _maxPixels;

  /// Tests whether the fetching should happen in alpha-only mode.
  bool get isAlphaFetch => _alphaFetch;

  /// Returns the pixel granularity passed to `FetchPath::init()`.
  int get pixelGranularity => _pixelGranularity;

  // Initialization & Finalization
  // -----------------------------

  void init(PipeFunction fn, BaseReg? x, BaseReg? y, PixelType pixelType,
      int pixelGranularity) {
    addPartFlags(x != null ? PipePartFlags.kRectFill : PipePartFlags.kNone);
    _pixelType = pixelType;
    _pixelGranularity = pixelGranularity;

    // Initialize alpha fetch information. The fetch would be A8 if either the
    // requested pixel is alpha-only or the source pixel format is alpha-only
    // (or both).
    _alphaFetch = _pixelType == PixelType.kA8 || format == FormatExt.kA8;

    _initPart(fn, x, y);
    _initGlobalHook(cc.cursor);
  }

  void fini() {
    removePartFlags(PipePartFlags.kRectFill);
    _finiPart();
    _finiGlobalHook();
    _pixelType = PixelType.kNone;
    _pixelGranularity = 0;
  }

  void _initPart(PipeFunction fn, BaseReg? x, BaseReg? y) {}

  void _finiPart() {}

  // Interface
  // ---------

  /// Advances the current y coordinate by one pixel.
  void advanceY() {
    // Nothing by default.
  }

  /// Initializes the current horizontal cursor of the current scanline to
  /// `x`.
  ///
  /// This initializer is generally called once per scanline to setup the
  /// current position by initializing it to `x`. The position is then
  /// advanced automatically by pixel fetchers and by `advance_x()`, which is
  /// used when there is a gap in the scanline that has to be skipped.
  void startAtX(BaseReg? x) {
    // Nothing by default.
  }

  /// Advances the current x coordinate by `diff` pixels. The final x
  /// position after advance will be `x`. The fetcher can decide whether to
  /// use `x`, `diff`, or both.
  void advanceX(BaseReg? x, BaseReg? diff) {
    // Nothing by default.
  }

  /// Called as a prolog before fetching multiple pixels at once. This must
  /// be called before any loop that would call `fetch()` with `n` greater
  /// than 1 unless the fetcher is in a vector mode because of
  /// `pixel_granularity`.
  void enterN() {
    // Nothing by default.
  }

  /// Called as an epilog after fetching multiple pixels at once. This must
  /// be called after a loop that uses `fetch()` with `n` greater than 1
  /// unless the fetcher is in a vector mode because of `pixel_granularity`.
  void leaveN() {
    // Nothing by default.
  }

  /// Called before a loop that calls `fetch()` with `n` greater than 1. In
  /// some cases there will be some instructions placed between `prefetch()`
  /// and `fetch()`, which means that if the fetcher requires an expensive
  /// operation that has greater latency then it would be better to place
  /// that code into the prefetch area.
  void prefetchN() {
    // Nothing by default.
  }

  /// Cancels the effect of `prefetch_n()` and also automatic prefetch that
  /// happens inside `fetch()` with `n` greater than 1. Must be called after a
  /// loop that calls `fetch()` to fetch multiple pixels, or immediately after
  /// `prefetch_n()` if no loop would be entered, but prefetch_n() was
  /// already used.
  void postfetchN() {
    // Nothing by default.
  }

  /// Fetches N pixels to `p` and advances by N.
  void fetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    throw StateError('not reached');
  }
}
