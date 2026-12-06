// The native pipeline data a JIT pipeline reads (the port's addition):
// upstream passes pointers to `ContextData`, `FillData` and `FetchData` to the
// generated function, and the pixels, masks, cells and lookup tables are in
// native memory. The port keeps these structs and buffers as Dart objects,
// so a call marshals them into native memory with upstream's layout
// ([PipeLayout]) and copies back what the pipeline writes (destination
// pixels, the zeroed cells and bits of analytic fills, the repeat counts and
// mask pointers of mask commands).
//
// Pixels of images created by the port are native memory already
// (support/nativememory.dart): when the destination or the pattern source
// is native, the pipeline gets its address directly and nothing is copied.
// Other pixel data (external Dart buffers, the A8 scratch mask of the
// reference analytic fill) goes through the copying path.
//
// The marshalling runs once per render call of the synchronous context, so
// it is kept cheap: constant offsets ([_L], checked against [PipeLayout]),
// plain `Pointer` stores into one native block that is not re-zeroed per
// call (see [JitPipelineCall._block]), the gradient LUT copied only when it
// changes, and leaf FFI calls (pipelines never call back into Dart).
//
// Only 64-bit targets are supported (pointers are written as 64-bit values);
// on other hosts [JitPipelineCall.isSupported] is false and the runtime is
// not used (upstream falls back to the static runtime when JIT is
// unavailable).

part of 'jit.dart';

typedef _NativeFillFunc = Void Function(IntPtr, IntPtr, IntPtr);
typedef _DartFillFunc = void Function(int, int, int);

/// A grow-only native buffer.
final class _NativeBuffer {
  Pointer<Uint8> ptr = nullptr;
  int capacity = 0;

  Pointer<Uint8> ensure(int size) {
    if (size > capacity) {
      if (ptr != nullptr) ffi.calloc.free(ptr);
      capacity = math.max(size, capacity * 2);
      // 64 bytes of slack: SIMD code may read (never write) a vector past
      // the last byte of a source.
      ptr = ffi.calloc<Uint8>(capacity + 64);
    }
    return ptr;
  }
}

/// Offsets of the pipeline data members in the 64-bit layout
/// ([PipeLayout.p64], checked by [JitPipelineCall.checkLayout]) - constants,
/// so that the per-call marshalling compiles to plain stores.
abstract final class _L {
  // ContextData.
  static const int ctxPixelData = 0;
  static const int ctxStride = 8;
  static const int ctxW = 16;
  static const int ctxH = 20;
  static const int ctxFormat = 24;
  static const int ctxFlags = 28;
  static const int ctxOriginX = 32;
  static const int ctxOriginY = 36;
  static const int ctxSize = 40;

  // FillData.
  static const int fillX0 = 0;
  static const int fillY0 = 4;
  static const int fillX1 = 8;
  static const int fillY1 = 12;
  static const int fillAlpha = 16;
  static const int fillRuleMask = 20;
  static const int fillMaskCommandData = 24;
  static const int fillBitTopPtr = 24;
  static const int fillBitStride = 32;
  static const int fillCellTopPtr = 40;
  static const int fillCellStride = 48;
  static const int fillSize = 56;

  // MaskCommand.
  static const int mcX0 = 0;
  static const int mcX1AndType = 4;
  static const int mcValue = 8;
  static const int mcMaskAdvance = 16;
  static const int mcSize = 24;

  // FetchData::Solid.
  static const int solidPrgb64 = 0;

  // FetchData::Pattern.
  static const int srcPixelData = 0;
  static const int srcStride = 8;
  static const int srcW = 16;
  static const int srcH = 20;
  static const int sTx = 32;
  static const int sTy = 36;
  static const int sRx = 40;
  static const int sRy = 44;
  static const int sIx = 48;
  static const int sWa = 64;
  static const int sWb = 68;
  static const int sWc = 72;
  static const int sWd = 76;
  static const int vStride = 80;
  static const int vYStop = 96;
  static const int vYRewind = 112;
  static const int vPtrRewind = 120;

  /// `affine.xx` - the 12 64-bit members `xx..xy2` follow each other, then
  /// the 6 32-bit members `min_x..cor_y`.
  static const int aXx = 32;
  static const int aMinX = 128;
  static const int aTw = 152;
  static const int aTh = 160;
  static const int aAddrMul = 168;

  // FetchData::Gradient.
  static const int lutData = 0;
  static const int lutSize = 8;
  static const int linPt = 16;
  static const int linDy = 32;
  static const int linDt = 40;
  static const int linMaxi = 48;
  static const int linRori = 52;

  /// `radial.tx` - the 12 doubles `tx..ddy` follow each other.
  static const int radTx = 16;
  static const int radF32Ddd = 112;
  static const int radF32Bd = 116;
  static const int radMaxi = 120;
  static const int radRori = 124;

  /// `conic.tx` - the 4 doubles `tx, ty, yx, yy` follow each other.
  static const int conTx = 16;
  static const int conQ = 48;
  static const int conN = 64;
  static const int conOffset = 76;
  static const int conXx = 80;
  static const int conMaxi = 84;
  static const int conRori = 88;
  static const int fetchSize = 176;

  // The native block of [JitPipelineCall]: ContextData, FillData and
  // FetchData at 64-byte aligned offsets.
  static const int blockCtx = 0;
  static const int blockFill = 64;
  static const int blockFetch = 128;
  static const int blockSize = 320;
}

@pragma('vm:prefer-inline')
void _u32(int a, int v) => Pointer<Uint32>.fromAddress(a).value = v;
@pragma('vm:prefer-inline')
void _i32(int a, int v) => Pointer<Int32>.fromAddress(a).value = v;
@pragma('vm:prefer-inline')
void _u64(int a, int v) => Pointer<Uint64>.fromAddress(a).value = v;
@pragma('vm:prefer-inline')
void _f32(int a, double v) => Pointer<Float>.fromAddress(a).value = v;
@pragma('vm:prefer-inline')
void _f64(int a, double v) => Pointer<Double>.fromAddress(a).value = v;

/// Zeroes [size] bytes (a multiple of 8) at the 8-byte aligned address [a].
void _zero(int a, int size) {
  for (int i = 0; i < size; i += 8) {
    Pointer<Uint64>.fromAddress(a + i).value = 0;
  }
}

/// A native pipeline bound to the fill and fetch types of its signature;
/// [fill] is the [FillFunc] that the dynamic runtime stores in
/// `DispatchData` (see [JitPipelineCall.fillFunc]).
final class _JitFillFunc {
  final _DartFillFunc call;
  final int fillType;
  final int fetchType;
  late final FillFunc fill = _fill;

  /// [JitPipelineCall._block] (a field load instead of the lazy static).
  final int block = JitPipelineCall._block;

  /// Whether the pipeline reads MSB-first bit words ([JitPipelineCall._bitsMsb]).
  final bool bitsMsb = JitPipelineCall._bitsMsb;

  _JitFillFunc(JitFunction func, int signature)
      : call = func.pointer
            .cast<NativeFunction<_NativeFillFunc>>()
            .asFunction<_DartFillFunc>(isLeaf: true),
        fillType = Signature(signature).fillType,
        fetchType = Signature(signature).fetchType;

  /// The [FillFunc] of rendering contexts: their mask commands are
  /// initialized before each fill (`BoxUToMaskData`, `fill_box_masked_a`),
  /// so what the pipeline writes to them (repeat counts, advanced mask
  /// pointers) is not read back.
  void _fill(ContextData ctxData, FillData fillData, FetchData fetchData) =>
      JitPipelineCall._run(this, ctxData, fillData, fetchData, 1, false);
}

/// Calls of native pipelines with the Dart pipeline data.
abstract final class JitPipelineCall {
  /// Whether native pipelines can be called on this host (64-bit only).
  ///
  /// Upstream generates pipelines only for x86 and AArch64
  /// (`BL_JIT_ARCH_X86`/`BL_JIT_ARCH_A64`); the port additionally needs a
  /// 64-bit host (the native data layout is the 64-bit one). Other hosts
  /// (riscv64, arm32, ia32) use the static (reference) runtime.
  static bool get isSupported {
    if (sizeOf<IntPtr>() != 8) return false;
    final arch = Environment.host().arch;
    return arch == Arch.x64 || arch == Arch.aarch64;
  }

  /// The bound pipelines, per function and signature.
  static final Expando<Map<int, _JitFillFunc>> _funcs = Expando('fill_func');

  /// The native `ContextData`, `FillData` and `FetchData` (see [_L]); never
  /// freed. The members a call does not write keep the values of the last
  /// call of the same fill / fetch type, which wrote the same members: the
  /// structs are zeroed when the type changes, so a pipeline sees the same
  /// bytes as if they were zeroed before each call.
  static final int _block = _allocBlock();
  static int _fillTypeWritten = -1;
  static int _fetchTypeWritten = -1;

  static final _NativeBuffer _dst = _NativeBuffer();
  static final _NativeBuffer _src = _NativeBuffer();
  static final _NativeBuffer _lut = _NativeBuffer();
  static final _NativeBuffer _cmds = _NativeBuffer();
  static final _NativeBuffer _masks = _NativeBuffer();
  static final _NativeBuffer _bits = _NativeBuffer();
  static final _NativeBuffer _cells = _NativeBuffer();
  static final _NativeBuffer _scratch = _NativeBuffer();

  /// The gradient LUT whose copy is in [_lut] (`BLGradientLUT`s never
  /// change, see `FetchGradientLut.owner`).
  static BLGradientLUT? _lutCopied;

  /// Distinct mask buffers of the mask commands of a call and the native
  /// addresses of their copies.
  static List<Uint8List?> _maskData = List<Uint8List?>.filled(4, null);
  static Int64List _maskBase = Int64List(4);
  static int _maskCount = 0;

  static int _allocBlock() {
    assert(checkLayout());
    final int raw = ffi.calloc<Uint8>(_L.blockSize + 64).address;
    return (raw + 63) & ~63;
  }

  /// Whether the constant offsets of the native marshalling match
  /// [PipeLayout.p64] (asserted on first use).
  static bool checkLayout() {
    final l = PipeLayout.p64;
    final List<(int, int)> pairs = [
      (_L.ctxPixelData, l.ctx('dst.pixel_data')),
      (_L.ctxStride, l.ctx('dst.stride')),
      (_L.ctxW, l.ctx('dst.size.w')),
      (_L.ctxH, l.ctx('dst.size.h')),
      (_L.ctxFormat, l.ctx('dst.format')),
      (_L.ctxFlags, l.ctx('dst.flags')),
      (_L.ctxOriginX, l.ctx('pixel_origin.x')),
      (_L.ctxOriginY, l.ctx('pixel_origin.y')),
      (_L.ctxSize, l.contextDataSize),
      (_L.fillX0, l.fill('common.box.x0')),
      (_L.fillY0, l.fill('common.box.y0')),
      (_L.fillX1, l.fill('common.box.x1')),
      (_L.fillY1, l.fill('common.box.y1')),
      (_L.fillAlpha, l.fill('common.alpha')),
      (_L.fillRuleMask, l.fill('analytic.fill_rule_mask')),
      (_L.fillMaskCommandData, l.fill('mask.mask_command_data')),
      (_L.fillBitTopPtr, l.fill('analytic.bit_top_ptr')),
      (_L.fillBitStride, l.fill('analytic.bit_stride')),
      (_L.fillCellTopPtr, l.fill('analytic.cell_top_ptr')),
      (_L.fillCellStride, l.fill('analytic.cell_stride')),
      (_L.fillSize, l.fillDataSize),
      (_L.mcX0, l.maskCommand('_x0')),
      (_L.mcX1AndType, l.maskCommand('_x1_and_type')),
      (_L.mcValue, l.maskCommand('_value.data')),
      (_L.mcValue, l.maskCommand('_value.ptr')),
      (_L.mcMaskAdvance, l.maskCommand('_mask_advance')),
      (_L.mcSize, l.maskCommandSize),
      (_L.solidPrgb64, l.solid('prgb64')),
      (_L.srcPixelData, l.pattern('src.pixel_data')),
      (_L.srcStride, l.pattern('src.stride')),
      (_L.srcW, l.pattern('src.size.w')),
      (_L.srcH, l.pattern('src.size.h')),
      (_L.sTx, l.pattern('simple.tx')),
      (_L.sTy, l.pattern('simple.ty')),
      (_L.sRx, l.pattern('simple.rx')),
      (_L.sRy, l.pattern('simple.ry')),
      (_L.sIx, l.pattern('simple.ix')),
      (_L.sWa, l.pattern('simple.wa')),
      (_L.sWb, l.pattern('simple.wb')),
      (_L.sWc, l.pattern('simple.wc')),
      (_L.sWd, l.pattern('simple.wd')),
      (_L.vStride, l.pattern('simple.v_extend_data.stride')),
      (_L.vYStop, l.pattern('simple.v_extend_data.y_stop')),
      (_L.vYRewind, l.pattern('simple.v_extend_data.y_rewind_offset')),
      (
        _L.vPtrRewind,
        l.pattern('simple.v_extend_data.pixel_ptr_rewind_offset')
      ),
      (_L.aXx, l.pattern('affine.xx')),
      (_L.aXx + 8, l.pattern('affine.xy')),
      (_L.aXx + 16, l.pattern('affine.yx')),
      (_L.aXx + 24, l.pattern('affine.yy')),
      (_L.aXx + 32, l.pattern('affine.tx')),
      (_L.aXx + 40, l.pattern('affine.ty')),
      (_L.aXx + 48, l.pattern('affine.ox')),
      (_L.aXx + 56, l.pattern('affine.oy')),
      (_L.aXx + 64, l.pattern('affine.rx')),
      (_L.aXx + 72, l.pattern('affine.ry')),
      (_L.aXx + 80, l.pattern('affine.xx2')),
      (_L.aXx + 88, l.pattern('affine.xy2')),
      (_L.aMinX, l.pattern('affine.min_x')),
      (_L.aMinX + 4, l.pattern('affine.min_y')),
      (_L.aMinX + 8, l.pattern('affine.max_x')),
      (_L.aMinX + 12, l.pattern('affine.max_y')),
      (_L.aMinX + 16, l.pattern('affine.cor_x')),
      (_L.aMinX + 20, l.pattern('affine.cor_y')),
      (_L.aTw, l.pattern('affine.tw')),
      (_L.aTh, l.pattern('affine.th')),
      (_L.aAddrMul, l.pattern('affine.addr_mul32')),
      (_L.lutData, l.gradient('lut.data')),
      (_L.lutSize, l.gradient('lut.size')),
      (_L.linPt, l.gradient('linear.pt')),
      (_L.linDy, l.gradient('linear.dy')),
      (_L.linDt, l.gradient('linear.dt')),
      (_L.linMaxi, l.gradient('linear.maxi')),
      (_L.linRori, l.gradient('linear.rori')),
      (_L.radTx, l.gradient('radial.tx')),
      (_L.radTx + 8, l.gradient('radial.ty')),
      (_L.radTx + 16, l.gradient('radial.yx')),
      (_L.radTx + 24, l.gradient('radial.yy')),
      (_L.radTx + 32, l.gradient('radial.amul4')),
      (_L.radTx + 40, l.gradient('radial.inv2a')),
      (_L.radTx + 48, l.gradient('radial.sq_fr')),
      (_L.radTx + 56, l.gradient('radial.sq_inv2a')),
      (_L.radTx + 64, l.gradient('radial.b0')),
      (_L.radTx + 72, l.gradient('radial.dd0')),
      (_L.radTx + 80, l.gradient('radial.by')),
      (_L.radTx + 88, l.gradient('radial.ddy')),
      (_L.radF32Ddd, l.gradient('radial.f32_ddd')),
      (_L.radF32Bd, l.gradient('radial.f32_bd')),
      (_L.radMaxi, l.gradient('radial.maxi')),
      (_L.radRori, l.gradient('radial.rori')),
      (_L.conTx, l.gradient('conic.tx')),
      (_L.conTx + 8, l.gradient('conic.ty')),
      (_L.conTx + 16, l.gradient('conic.yx')),
      (_L.conTx + 24, l.gradient('conic.yy')),
      (_L.conQ, l.gradient('conic.q_coeff')),
      (_L.conN, l.gradient('conic.n_div_1_2_4')),
      (_L.conOffset, l.gradient('conic.offset')),
      (_L.conXx, l.gradient('conic.xx')),
      (_L.conMaxi, l.gradient('conic.maxi')),
      (_L.conRori, l.gradient('conic.rori')),
      (_L.fetchSize, l.fetchDataSize),
    ];
    for (final (int a, int b) in pairs) {
      if (a != b) return false;
    }
    return _L.blockFill >= _L.ctxSize &&
        _L.blockFetch - _L.blockFill >= _L.fillSize &&
        _L.blockSize - _L.blockFetch >= _L.fetchSize;
  }

  /// Whether the bit words of analytic fills are MSB-first
  /// (`BitOrder::kPrivate` of AArch64 and other non-x86 targets); the
  /// port's rasterizer produces LSB-first words unless asked otherwise
  /// (`AnalyticRasterizer.bitsMsb`, `FillData.bitsMsb`).
  static final bool _bitsMsb = !Environment.host().arch.isX86Family;

  /// Whether JIT pipelines read MSB-first bit words on this host.
  static bool get pipelineBitsMsb => _bitsMsb;

  /// The [FillFunc] of the native pipeline [func] compiled for [signature]:
  /// it marshals the Dart pipeline data to native memory and calls [func]
  /// (one function object per pipeline, created on first use).
  static FillFunc fillFunc(JitFunction func, int signature) =>
      _bind(func, signature).fill;

  static _JitFillFunc _bind(JitFunction func, int signature) {
    final Map<int, _JitFillFunc> m = _funcs[func] ??= <int, _JitFillFunc>{};
    return m[signature] ??= _JitFillFunc(func, signature);
  }

  /// Runs [func] (`FillFunc`) on [ctxData], [fillData] and [fetchData] with
  /// the fill type and formats of [signature].
  static void run(JitFunction func, ContextData ctxData, FillData fillData,
          FetchData fetchData,
          [int signature = 0]) =>
      _run(_bind(func, signature), ctxData, fillData, fetchData, 1, true);

  /// Marshals the data once and calls [func] [count] times on the native
  /// copies (a benchmark helper: it measures the pipeline alone; the
  /// results are copied back after the last call).
  static void runRepeated(JitFunction func, ContextData ctxData,
          FillData fillData, FetchData fetchData, int signature, int count) =>
      _run(_JitFillFunc(func, signature), ctxData, fillData, fetchData, count,
          true);

  static void _run(_JitFillFunc func, ContextData ctxData, FillData fillData,
      FetchData fetchData, int count, bool readBackMasks) {
    final int fillType = func.fillType;
    final int block = func.block;
    final int ctx = block + _L.blockCtx;
    final int fill = block + _L.blockFill;
    final int fetch = block + _L.blockFetch;

    // Destination rows touched by the fill.
    final box = fillData.box;
    final dst = ctxData.dst;
    final int stride = dst.stride;
    final int dstAddress = ctxData.dstDataAddress;
    final int dstH = dst.size.h;
    final int y0 = math.max(box.y0, 0);
    final int y1 = math.min(box.y1, dstH);
    // Native destination: the pipeline writes the pixels in place.
    // Otherwise the rows are copied to native memory and back; they keep
    // the alignment they have relative to row 0 (which is 64-byte aligned,
    // as image data): the code paths of a pipeline depend on the alignment
    // of the destination pointer.
    final int dstNative = dstAddress != 0
        ? dstAddress + dst.pixelOffset + y0 * stride
        : _copyDstIn(dst.pixelData!, dst.pixelOffset, stride, y0, y1,
                math.max(y1 - y0, 0))
            .address;

    // ContextData: `pixel_data` points to row 0 (rows y0..y1 are valid).
    _u64(ctx + _L.ctxPixelData, dstNative - y0 * stride);
    _u64(ctx + _L.ctxStride, stride);
    _i32(ctx + _L.ctxW, dst.size.w);
    _i32(ctx + _L.ctxH, dstH);
    _u32(ctx + _L.ctxFormat, dst.format);
    _u32(ctx + _L.ctxFlags, dst.flags);
    _i32(ctx + _L.ctxOriginX, ctxData.pixelOrigin.x);
    _i32(ctx + _L.ctxOriginY, ctxData.pixelOrigin.y);

    if (fillType != _fillTypeWritten) {
      _zero(fill, _L.fillSize);
      _fillTypeWritten = fillType;
    }
    _i32(fill + _L.fillX0, box.x0);
    _i32(fill + _L.fillY0, box.y0);
    _i32(fill + _L.fillX1, box.x1);
    _i32(fill + _L.fillY1, box.y1);
    _u32(fill + _L.fillAlpha, fillData.alpha);

    // Mask commands and their mask data.
    int cmdCount = 0;
    if (fillType == FillType.kMask) {
      cmdCount = _writeMaskCommands(fillData);
      _u64(fill + _L.fillMaskCommandData, cmdCount > 0 ? _cmds.ptr.address : 0);
    }

    // Analytic fills: bit and cell buffers of the rows of the box.
    var bitWords = 0, cellCount = 0;
    var bitsInPlace = false, cellsInPlace = false;
    // Whether the bit words are reversed for the pipeline and back.
    final bool reverseBits = func.bitsMsb != fillData.bitsMsb;
    if (fillType == FillType.kAnalytic) {
      final rows = math.max(y1 - y0, 0);
      _u32(fill + _L.fillRuleMask, fillData.fillRuleMask);
      bitWords = math.min(rows * (fillData.bitStride >> 3),
          fillData.bits.length - fillData.bitTopPtr);
      cellCount = math.min(rows * (fillData.cellStride >> 2),
          fillData.cells.length - fillData.cellTopPtr);
      // Native bit and cell buffers (the zero buffer of the rendering
      // context) are used in place; the bit words are reversed in place
      // when the pipeline reads them MSB-first and the rasterizer did not
      // write them so (`FillData.bitsMsb`).
      final bitsAddress = fillData.bitsAddress;
      final cellsAddress = fillData.cellsAddress;
      final Pointer<Uint64> bits;
      final Pointer<Uint32> cells;
      // Upstream's bit and cell buffers are band-sized; the pipeline may
      // clear a few vectors past the last row it processes, so one more
      // zeroed row (and some bytes) follows the copied rows (native zero
      // buffers are allocated with the same slack).
      if (bitsAddress != 0) {
        bitsInPlace = true;
        bits =
            Pointer<Uint64>.fromAddress(bitsAddress + fillData.bitTopPtr * 8);
        if (reverseBits) _reverseBitWordsAt(bits.address, bitWords);
      } else {
        final bitSlack = fillData.bitStride + 256;
        bits = _bits.ensure(bitWords * 8 + bitSlack).cast<Uint64>();
        bits
            .cast<Uint8>()
            .asTypedList(bitWords * 8 + bitSlack)
            .fillRange(bitWords * 8, bitWords * 8 + bitSlack, 0);
        final bitsView =
            ByteData.sublistView(bits.cast<Uint8>().asTypedList(bitWords * 8));
        for (var i = 0; i < bitWords; i++) {
          final w = fillData.bits[fillData.bitTopPtr + i];
          bitsView.setUint64(
              i * 8, reverseBits ? _reverseBits64(w) : w, Endian.host);
        }
      }
      if (cellsAddress != 0) {
        cellsInPlace = true;
        cells =
            Pointer<Uint32>.fromAddress(cellsAddress + fillData.cellTopPtr * 4);
      } else {
        final cellSlack = fillData.cellStride + 1024;
        cells = _cells.ensure(cellCount * 4 + cellSlack).cast<Uint32>();
        cells
            .cast<Uint8>()
            .asTypedList(cellCount * 4 + cellSlack)
            .fillRange(cellCount * 4, cellCount * 4 + cellSlack, 0);
        cells
            .asTypedList(cellCount)
            .setRange(0, cellCount, fillData.cells, fillData.cellTopPtr);
      }
      _u64(fill + _L.fillBitTopPtr, bits.address);
      _u64(fill + _L.fillBitStride, fillData.bitStride);
      _u64(fill + _L.fillCellTopPtr, cells.address);
      _u64(fill + _L.fillCellStride, fillData.cellStride);
    }

    _writeFetchDataTo(fetch, func.fetchType, fetchData);

    final _DartFillFunc call = func.call;
    for (var i = 0; i < count; i++) {
      call(ctx, fill, fetch);
    }

    // Copy back what the pipeline wrote.
    if (dstAddress == 0) {
      final Uint8List dstData = dst.pixelData!;
      final int rowBytes = stride.abs();
      for (var y = y0; y < y1; y++) {
        final to = dst.pixelOffset + y * stride;
        final n = math.min(rowBytes, dstData.length - to);
        if (n > 0) {
          dstData.setRange(
              to,
              to + n,
              Pointer<Uint8>.fromAddress(dstNative + (y - y0) * rowBytes)
                  .asTypedList(n));
        }
      }
    }

    if (cmdCount > 0 && readBackMasks) _readMaskCommands(fillData, cmdCount);

    if (bitWords > 0) {
      if (bitsInPlace) {
        if (reverseBits) {
          _reverseBitWordsAt(
              fillData.bitsAddress + fillData.bitTopPtr * 8, bitWords);
        }
      } else {
        // NOTE: The bit words go through ByteData: storing to an external
        // Uint64List view crashed the Dart VM (3.6, arm64) with SIGBUS.
        final bitsView =
            ByteData.sublistView(_bits.ptr.asTypedList(bitWords * 8));
        for (var i = 0; i < bitWords; i++) {
          final w = bitsView.getUint64(i * 8, Endian.host);
          fillData.bits[fillData.bitTopPtr + i] =
              reverseBits ? _reverseBits64(w) : w;
        }
      }
    }
    if (cellCount > 0 && !cellsInPlace) {
      fillData.cells.setRange(
          fillData.cellTopPtr,
          fillData.cellTopPtr + cellCount,
          _cells.ptr.cast<Uint32>().asTypedList(cellCount));
    }
  }

  /// The index of [data] in [_maskData] (-1 if it is not there).
  static int _maskIndex(Uint8List data) {
    final List<Uint8List?> list = _maskData;
    final int n = _maskCount;
    for (var i = 0; i < n; i++) {
      if (identical(list[i], data)) return i;
    }
    return -1;
  }

  /// Appends [data] at the offset [base] of the mask buffer.
  static void _addMaskData(Uint8List data, int base) {
    final int n = _maskCount;
    if (n == _maskData.length) {
      _maskData = List<Uint8List?>.filled(n * 2, null)..setAll(0, _maskData);
      _maskBase = Int64List(n * 2)..setAll(0, _maskBase);
    }
    _maskData[n] = data;
    _maskBase[n] = base;
    _maskCount = n + 1;
  }

  /// The number of mask commands of [fillData] that a pipeline reads: from
  /// the first one to the `EndOrRepeat` command whose group covers the last
  /// row of the box (a group runs for its repeat count of rows, 0 being
  /// 2^32 rows) or to the end of the list. Commands after it (unused
  /// entries of `BoxUToMaskData`) are never read.
  static int _maskCommandCount(FillData fillData) {
    final cmdList = fillData.maskCommandData;
    final cmdFirst = fillData.maskCommandIndex;
    final int len = cmdList.length;
    int rows = fillData.box.y1 - fillData.box.y0;
    for (var i = cmdFirst; i < len; i++) {
      final cmd = cmdList[i];
      if ((cmd.x1AndType & MaskCommand.kTypeMask) ==
          MaskCommandType.kEndOrRepeat) {
        final int n = cmd.x0Raw;
        if (n == 0) return i + 1 - cmdFirst;
        rows -= n;
        if (rows <= 0) return i + 1 - cmdFirst;
      }
    }
    return len - cmdFirst;
  }

  /// Writes the mask commands of [fillData] that a pipeline reads (see
  /// [_maskCommandCount]) and copies of the mask buffers they point to
  /// (each at a 64-byte aligned offset); returns the number of commands.
  static int _writeMaskCommands(FillData fillData) {
    final cmdList = fillData.maskCommandData;
    final cmdFirst = fillData.maskCommandIndex;
    final cmdCount = _maskCommandCount(fillData);
    for (var i = 0; i < _maskCount; i++) {
      _maskData[i] = null;
    }
    _maskCount = 0;
    if (cmdCount <= 0) return 0;

    var maskBytes = 0;
    Uint8List? last;
    for (var i = 0; i < cmdCount; i++) {
      final data = cmdList[cmdFirst + i].maskData;
      if (data != null && !identical(data, last)) {
        last = data;
        if (_maskIndex(data) < 0) {
          _addMaskData(data, maskBytes);
          maskBytes += (data.length + 63) & ~63;
        }
      }
    }
    final List<Uint8List?> maskData = _maskData;
    final Int64List maskBase = _maskBase;
    final int masks = _masks.ensure(maskBytes + 1).address;
    for (var i = 0; i < _maskCount; i++) {
      final Uint8List data = maskData[i]!;
      final int base = masks + maskBase[i];
      Pointer<Uint8>.fromAddress(base).asTypedList(data.length).setAll(0, data);
      maskBase[i] = base;
    }

    final int cmds = _cmds.ensure(cmdCount * _L.mcSize).address;
    for (var i = 0; i < cmdCount; i++) {
      final cmd = cmdList[cmdFirst + i];
      final int o = cmds + i * _L.mcSize;
      final int x1AndType = cmd.x1AndType;
      _u32(o + _L.mcX0, cmd.x0Raw);
      _u32(o + _L.mcX1AndType, x1AndType);
      final data = cmd.maskData;
      final int value = cmd.value;
      _u64(
          o + _L.mcValue,
          data != null &&
                  (x1AndType & MaskCommand.kTypeMask) != MaskCommandType.kCMask
              ? maskBase[_maskIndex(data)] + value
              : value);
      _u64(o + _L.mcMaskAdvance, cmd.maskAdvanceRaw);
    }
    return cmdCount;
  }

  /// Reads back the repeat counts and mask pointers that the pipeline
  /// updated in the commands written by [_writeMaskCommands].
  static void _readMaskCommands(FillData fillData, int cmdCount) {
    final cmdList = fillData.maskCommandData;
    final cmdFirst = fillData.maskCommandIndex;
    final int cmds = _cmds.ptr.address;
    for (var i = 0; i < cmdCount; i++) {
      final cmd = cmdList[cmdFirst + i];
      final int o = cmds + i * _L.mcSize;
      cmd.x0Raw = Pointer<Uint32>.fromAddress(o + _L.mcX0).value;
      final data = cmd.maskData;
      if (data != null &&
          (cmd.x1AndType & MaskCommand.kTypeMask) != MaskCommandType.kCMask) {
        cmd.value = Pointer<Uint64>.fromAddress(o + _L.mcValue).value -
            _maskBase[_maskIndex(data)];
      }
    }
  }

  /// Writes [ctxData] and [fetchData] (of the fetch type of [signature])
  /// with upstream's layout to the native buffers of this class and
  /// returns their addresses `(ctx_data, fetch_data)` - for native code
  /// that calls pipelines directly (the native band phase of
  /// doc/design_multithread.md). Null when the destination pixels are not
  /// native memory. The data is valid until the next call of this class.
  static (int, int)? nativeContextAndFetch(
      ContextData ctxData, FetchData fetchData, int signature) {
    final dst = ctxData.dst;
    final int dstAddress = ctxData.dstDataAddress;
    if (dstAddress == 0) return null;
    final int ctx = _block + _L.blockCtx;
    final int fetch = _block + _L.blockFetch;
    _u64(ctx + _L.ctxPixelData, dstAddress + dst.pixelOffset);
    _u64(ctx + _L.ctxStride, dst.stride);
    _i32(ctx + _L.ctxW, dst.size.w);
    _i32(ctx + _L.ctxH, dst.size.h);
    _u32(ctx + _L.ctxFormat, dst.format);
    _u32(ctx + _L.ctxFlags, dst.flags);
    _i32(ctx + _L.ctxOriginX, ctxData.pixelOrigin.x);
    _i32(ctx + _L.ctxOriginY, ctxData.pixelOrigin.y);
    _writeFetchDataTo(fetch, Signature(signature).fetchType, fetchData);
    return (ctx, fetch);
  }

  /// Copies the destination rows [y0]..[y1] to native memory (keeping
  /// their alignment relative to a 64-byte aligned row 0) and returns the
  /// address of row [y0].
  static Pointer<Uint8> _copyDstIn(Uint8List dstData, int pixelOffset,
      int stride, int y0, int y1, int rows) {
    final rowBytes = stride.abs();
    final skew = (y0 * stride) & 63;
    final dstBase = _dst.ensure(rows * rowBytes + 128);
    final dstNative = _at(dstBase, ((-dstBase.address) & 63) + skew);
    for (var y = y0; y < y1; y++) {
      final from = pixelOffset + y * stride;
      final n = math.min(rowBytes, dstData.length - from);
      if (n > 0) {
        _at(dstNative, (y - y0) * rowBytes)
            .asTypedList(n)
            .setRange(0, n, dstData, from);
      }
    }
    return dstNative;
  }

  static Pointer<Uint8> _at(Pointer<Uint8> p, int offset) =>
      Pointer<Uint8>.fromAddress(p.address + offset);

  /// Writes [f] (of [fetchType]) to the native `FetchData` at [fetch] (the
  /// one of the native block), zeroed first when the previous call wrote
  /// another fetch type.
  static void _writeFetchDataTo(int fetch, int fetchType, FetchData f) {
    if (fetchType != _fetchTypeWritten) {
      _zero(fetch, _L.fetchSize);
      _fetchTypeWritten = fetchType;
    }
    _writeFetchDataNative(fetchType, f, fetch, null);
  }

  /// The buffers of this class for data that the fetch data points to:
  /// pattern pixels ([lut] false) or a gradient LUT, which is not copied
  /// again when it is the [owner] LUT copied last (the negated address is
  /// returned, see [writeFetchData]).
  static int _allocCopy(int size, bool lut, BLGradientLUT? owner) {
    if (!lut) return _src.ensure(size).address;
    if (owner != null &&
        identical(owner, _lutCopied) &&
        size <= _lut.capacity) {
      return -_lut.ptr.address;
    }
    _lutCopied = owner;
    return _lut.ensure(size).address;
  }

  /// Writes [f] (of [fetchType]) with upstream's `FetchData` layout to [d]
  /// (the 64-bit [layout]; the bytes of [d] that [fetchType] does not use
  /// are kept). Data the pipeline reads through pointers and that isn't
  /// native memory (gradient LUTs, pattern pixels of Dart buffers) is
  /// copied to native memory obtained from [alloc] (`size` bytes; `lut`
  /// tells which one), which must stay valid while the fetch data is used.
  /// [alloc] may return the negated address of a LUT copy it already holds
  /// (nothing is copied).
  static void writeFetchData(int fetchType, FetchData f, PipeLayout layout,
      ByteData d, int Function(int size, bool lut) alloc) {
    assert(identical(layout, PipeLayout.p64));
    final int size = math.min(d.lengthInBytes, _L.fetchSize);
    final int scratch = _scratch.ensure(_L.fetchSize).address;
    final Uint8List native =
        Pointer<Uint8>.fromAddress(scratch).asTypedList(_L.fetchSize);
    final Uint8List bytes = d.buffer.asUint8List(d.offsetInBytes, size);
    native.setRange(0, size, bytes);
    _writeFetchDataNative(fetchType, f, scratch, alloc);
    bytes.setRange(0, size, native);
  }

  /// Writes [f] (of [fetchType]) with upstream's `FetchData` layout to the
  /// native memory at [d] (see [writeFetchData]; with a null [alloc] the
  /// buffers of this class are used).
  static void _writeFetchDataNative(int fetchType, FetchData f, int d,
      int Function(int size, bool lut)? alloc) {
    if (fetchType == FetchType.kSolid) {
      _u64(d + _L.solidPrgb64, f.solid.prgb64);
      return;
    }

    if (fetchType >= FetchType.kPatternAnyFirst &&
        fetchType <= FetchType.kPatternAnyLast) {
      final p = f.pattern;
      final src = p.src;
      final h = src.size.h;
      final stride = src.stride;
      final srcAddress = src.dataAddress;
      if (srcAddress != 0) {
        // Native source: the pipeline reads the pixels in place.
        _u64(d + _L.srcPixelData, srcAddress + src.pixelOffset);
      } else {
        // Rows 0..h of the source (with the pixel offset of row 0).
        final first = h > 0
            ? math.min(src.pixelOffset, src.pixelOffset + (h - 1) * stride)
            : 0;
        final last = h > 0
            ? math.max(src.pixelOffset, src.pixelOffset + (h - 1) * stride) +
                stride.abs()
            : 0;
        final from = math.max(first, 0);
        final to = math.min(last, src.pixelData.length);
        final n = math.max(to - from, 0);
        final native = Pointer<Uint8>.fromAddress(alloc != null
            ? alloc(n + 1, false)
            : _allocCopy(n + 1, false, null));
        if (n > 0) native.asTypedList(n).setRange(0, n, src.pixelData, from);
        _u64(d + _L.srcPixelData, native.address + (src.pixelOffset - from));
      }
      _u64(d + _L.srcStride, stride);
      _i32(d + _L.srcW, src.size.w);
      _i32(d + _L.srcH, src.size.h);

      if (fetchType <= FetchType.kPatternSimpleLast) {
        final s = p.simple;
        _i32(d + _L.sTx, s.tx);
        _i32(d + _L.sTy, s.ty);
        _i32(d + _L.sRx, s.rx);
        _i32(d + _L.sRy, s.ry);
        final Uint8List ix = s.ix;
        for (var i = 0; i < 16; i++) {
          Pointer<Uint8>.fromAddress(d + _L.sIx + i).value = ix[i];
        }
        _u32(d + _L.sWa, s.wa);
        _u32(d + _L.sWb, s.wb);
        _u32(d + _L.sWc, s.wc);
        _u32(d + _L.sWd, s.wd);
        final v = s.vExtendData;
        _u64(d + _L.vStride, v.stride[0]);
        _u64(d + _L.vStride + 8, v.stride[1]);
        _u64(d + _L.vYStop, v.yStop[0]);
        _u64(d + _L.vYStop + 8, v.yStop[1]);
        _u64(d + _L.vYRewind, v.yRewindOffset);
        _u64(d + _L.vPtrRewind, v.pixelPtrRewindOffset);
      } else {
        final a = p.affine;
        final int o = d + _L.aXx;
        _u64(o, a.xx);
        _u64(o + 8, a.xy);
        _u64(o + 16, a.yx);
        _u64(o + 24, a.yy);
        _u64(o + 32, a.tx);
        _u64(o + 40, a.ty);
        _u64(o + 48, a.ox);
        _u64(o + 56, a.oy);
        _u64(o + 64, a.rx);
        _u64(o + 72, a.ry);
        _u64(o + 80, a.xx2);
        _u64(o + 88, a.xy2);
        final int m = d + _L.aMinX;
        _i32(m, a.minX);
        _i32(m + 4, a.minY);
        _i32(m + 8, a.maxX);
        _i32(m + 12, a.maxY);
        _i32(m + 16, a.corX);
        _i32(m + 20, a.corY);
        _f64(d + _L.aTw, a.tw);
        _f64(d + _L.aTh, a.th);
        _u32(d + _L.aAddrMul, a.addrMul[0]);
        _u32(d + _L.aAddrMul + 4, a.addrMul[1]);
      }
      return;
    }

    if (fetchType >= FetchType.kGradientAnyFirst &&
        fetchType <= FetchType.kGradientAnyLast) {
      final g = f.gradient;
      final Uint32List lutData = g.lut.data;
      final lutBytes = lutData.lengthInBytes;
      final lutAddress = alloc != null
          ? alloc(lutBytes + 4, true)
          : _allocCopy(lutBytes + 4, true,
              identical(g.lut.owner?.data, lutData) ? g.lut.owner : null);
      final lut = Pointer<Uint8>.fromAddress(lutAddress.abs());
      if (lutAddress > 0) {
        lut.asTypedList(lutBytes).setAll(
            0, lutData.buffer.asUint8List(lutData.offsetInBytes, lutBytes));
      }
      _u64(d + _L.lutData, lut.address);
      _u32(d + _L.lutSize, g.lut.size);

      if (fetchType <= FetchType.kGradientLinearLast) {
        final l = g.linear;
        _u64(d + _L.linPt, l.pt0);
        _u64(d + _L.linPt + 8, l.pt1);
        _u64(d + _L.linDy, l.dy);
        _u64(d + _L.linDt, l.dt);
        _u32(d + _L.linMaxi, l.maxi);
        _u32(d + _L.linRori, l.rori);
      } else if (fetchType <= FetchType.kGradientRadialLast) {
        final r = g.radial;
        final int o = d + _L.radTx;
        _f64(o, r.tx);
        _f64(o + 8, r.ty);
        _f64(o + 16, r.yx);
        _f64(o + 24, r.yy);
        _f64(o + 32, r.amul4);
        _f64(o + 40, r.inv2a);
        _f64(o + 48, r.sqFr);
        _f64(o + 56, r.sqInv2a);
        _f64(o + 64, r.b0);
        _f64(o + 72, r.dd0);
        _f64(o + 80, r.by);
        _f64(o + 88, r.ddy);
        _f32(d + _L.radF32Ddd, r.f32Ddd);
        _f32(d + _L.radF32Bd, r.f32Bd);
        _u32(d + _L.radMaxi, r.maxi);
        _u32(d + _L.radRori, r.rori);
      } else {
        final c = g.conic;
        final int o = d + _L.conTx;
        _f64(o, c.tx);
        _f64(o + 8, c.ty);
        _f64(o + 16, c.yx);
        _f64(o + 24, c.yy);
        for (var i = 0; i < 4; i++) {
          _f32(d + _L.conQ + i * 4, c.qCoeff[i]);
        }
        for (var i = 0; i < 3; i++) {
          _f32(d + _L.conN + i * 4, c.nDiv124[i]);
        }
        _f32(d + _L.conOffset, c.offset);
        _f32(d + _L.conXx, c.xx);
        _u32(d + _L.conMaxi, c.maxi);
        _u32(d + _L.conRori, c.rori);
      }
    }
  }

  /// Reverses the bits of the [count] native 64-bit words at [address].
  static void _reverseBitWordsAt(int address, int count) {
    final int end = address + count * 8;
    for (var a = address; a < end; a += 8) {
      final Pointer<Uint64> p = Pointer<Uint64>.fromAddress(a);
      final int w = p.value;
      if (w != 0) p.value = _reverseBits64(w);
    }
  }

  static int _reverseBits64(int x) {
    if (x == 0) return 0;
    x = ((x >>> 1) & 0x5555555555555555) | ((x & 0x5555555555555555) << 1);
    x = ((x >>> 2) & 0x3333333333333333) | ((x & 0x3333333333333333) << 2);
    x = ((x >>> 4) & 0x0F0F0F0F0F0F0F0F) | ((x & 0x0F0F0F0F0F0F0F0F) << 4);
    x = ((x >>> 8) & 0x00FF00FF00FF00FF) | ((x & 0x00FF00FF00FF00FF) << 8);
    x = ((x >>> 16) & 0x0000FFFF0000FFFF) | ((x & 0x0000FFFF0000FFFF) << 16);
    return (x >>> 32) | (x << 32);
  }
}
