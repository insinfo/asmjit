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
// Only 64-bit targets are supported (pointers are written as 64-bit values);
// on other hosts [JitPipelineCall.isSupported] is false and the runtime is
// not used (upstream falls back to the static runtime when JIT is
// unavailable).

part of 'jit.dart';

typedef _NativeFillFunc = Void Function(
    Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _DartFillFunc = void Function(
    Pointer<Void>, Pointer<Void>, Pointer<Void>);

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

  Uint8List view(int size) => ensure(size).asTypedList(size);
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

  static final Expando<_DartFillFunc> _funcs = Expando('fill_func');

  static final _NativeBuffer _ctx = _NativeBuffer();
  static final _NativeBuffer _fill = _NativeBuffer();
  static final _NativeBuffer _fetch = _NativeBuffer();
  static final _NativeBuffer _dst = _NativeBuffer();
  static final _NativeBuffer _src = _NativeBuffer();
  static final _NativeBuffer _lut = _NativeBuffer();
  static final _NativeBuffer _cmds = _NativeBuffer();
  static final _NativeBuffer _masks = _NativeBuffer();
  static final _NativeBuffer _bits = _NativeBuffer();
  static final _NativeBuffer _cells = _NativeBuffer();

  /// Whether the bit words of analytic fills are MSB-first
  /// (`BitOrder::kPrivate` of AArch64 and other non-x86 targets); the
  /// port's rasterizer always produces LSB-first words.
  static final bool _bitsMsb = !Environment.host().arch.isX86Family;

  /// Runs [func] (`FillFunc`) on [ctxData], [fillData] and [fetchData] with
  /// the fill type and formats of [signature].
  static void run(JitFunction func, ContextData ctxData, FillData fillData,
          FetchData fetchData,
          [int signature = 0]) =>
      _run(func, ctxData, fillData, fetchData, signature, 1);

  /// Marshals the data once and calls [func] [count] times on the native
  /// copies (a benchmark helper: it measures the pipeline alone; the
  /// results are copied back after the last call).
  static void runRepeated(JitFunction func, ContextData ctxData,
          FillData fillData, FetchData fetchData, int signature, int count) =>
      _run(func, ctxData, fillData, fetchData, signature, count);

  static void _run(JitFunction func, ContextData ctxData, FillData fillData,
      FetchData fetchData, int signature, int count) {
    final call = _funcs[func] ??= func.pointer
        .cast<NativeFunction<_NativeFillFunc>>()
        .asFunction<_DartFillFunc>();
    final sig = Signature(signature);
    final layout = PipeLayout.p64;

    // Destination rows touched by the fill.
    final box = fillData.box;
    final dst = ctxData.dst;
    final dstData = dst.pixelData!;
    final y0 = math.max(box.y0, 0);
    final y1 = math.min(box.y1, dst.size.h);
    final stride = dst.stride;
    final rowBytes = stride.abs();
    final rows = math.max(y1 - y0, 0);
    final dstAddress = NativeMemory.addressOf(dstData);
    // Native destination: the pipeline writes the pixels in place.
    // Otherwise the rows are copied to native memory and back; they keep
    // the alignment they have relative to row 0 (which is 64-byte aligned,
    // as image data): the code paths of a pipeline depend on the alignment
    // of the destination pointer.
    final dstNative = dstAddress != 0
        ? Pointer<Uint8>.fromAddress(dstAddress + dst.pixelOffset + y0 * stride)
        : _copyDstIn(dstData, dst.pixelOffset, stride, y0, y1, rows);

    // ContextData: `pixel_data` points to row 0 (rows y0..y1 are valid).
    final ctxBd = _bd(_ctx, layout.contextDataSize);
    ctxBd.setUint64(layout.ctx('dst.pixel_data'),
        dstNative.address - y0 * stride, Endian.host);
    ctxBd.setInt64(layout.ctx('dst.stride'), stride, Endian.host);
    ctxBd.setInt32(layout.ctx('dst.size.w'), dst.size.w, Endian.host);
    ctxBd.setInt32(layout.ctx('dst.size.h'), dst.size.h, Endian.host);
    ctxBd.setUint32(layout.ctx('dst.format'), dst.format, Endian.host);
    ctxBd.setUint32(layout.ctx('dst.flags'), dst.flags, Endian.host);
    ctxBd.setInt32(
        layout.ctx('pixel_origin.x'), ctxData.pixelOrigin.x, Endian.host);
    ctxBd.setInt32(
        layout.ctx('pixel_origin.y'), ctxData.pixelOrigin.y, Endian.host);

    final fill = _bd(_fill, layout.fillDataSize);
    fill.setInt32(layout.fill('common.box.x0'), box.x0, Endian.host);
    fill.setInt32(layout.fill('common.box.y0'), box.y0, Endian.host);
    fill.setInt32(layout.fill('common.box.x1'), box.x1, Endian.host);
    fill.setInt32(layout.fill('common.box.y1'), box.y1, Endian.host);
    fill.setUint32(layout.fill('common.alpha'), fillData.alpha, Endian.host);

    // Mask commands and their mask data.
    final cmdList = fillData.maskCommandData;
    final cmdFirst = fillData.maskCommandIndex;
    final cmdCount =
        sig.fillType == FillType.kMask ? cmdList.length - cmdFirst : 0;
    final maskBases = Map<Uint8List, int>.identity();
    if (cmdCount > 0) {
      var maskBytes = 0;
      for (var i = 0; i < cmdCount; i++) {
        final data = cmdList[cmdFirst + i].maskData;
        if (data != null && !maskBases.containsKey(data)) {
          maskBases[data] = maskBytes;
          maskBytes += (data.length + 63) & ~63;
        }
      }
      final masks = _masks.ensure(maskBytes + 1);
      for (final e in maskBases.entries) {
        _at(masks, e.value).asTypedList(e.key.length).setAll(0, e.key);
        maskBases[e.key] = masks.address + e.value;
      }
      final cmdBytes = cmdCount * layout.maskCommandSize;
      final cmds = _bd(_cmds, cmdBytes);
      for (var i = 0; i < cmdCount; i++) {
        final cmd = cmdList[cmdFirst + i];
        final o = i * layout.maskCommandSize;
        cmds.setUint32(o + layout.maskCommand('_x0'), cmd.x0Raw, Endian.host);
        cmds.setUint32(
            o + layout.maskCommand('_x1_and_type'), cmd.x1AndType, Endian.host);
        final data = cmd.maskData;
        cmds.setUint64(
            o + layout.maskCommand('_value.data'),
            data != null && !cmd.isConstMask
                ? maskBases[data]! + cmd.value
                : cmd.value,
            Endian.host);
        cmds.setUint64(o + layout.maskCommand('_mask_advance'),
            cmd.maskAdvanceRaw, Endian.host);
      }
      fill.setUint64(layout.fill('mask.mask_command_data'), _cmds.ptr.address,
          Endian.host);
    }

    // Analytic fills: bit and cell buffers of the rows of the box.
    var bitWords = 0, cellCount = 0;
    var bitsInPlace = false, cellsInPlace = false;
    if (sig.fillType == FillType.kAnalytic) {
      fill.setUint32(layout.fill('analytic.fill_rule_mask'),
          fillData.fillRuleMask, Endian.host);
      bitWords = math.min(rows * (fillData.bitStride >> 3),
          fillData.bits.length - fillData.bitTopPtr);
      cellCount = math.min(rows * (fillData.cellStride >> 2),
          fillData.cells.length - fillData.cellTopPtr);
      // Native bit and cell buffers (the zero buffer of the rendering
      // context) are used in place; the bit words are reversed in place
      // when the pipeline reads them MSB-first.
      final bitsAddress = NativeMemory.addressOf(fillData.bits);
      final cellsAddress = NativeMemory.addressOf(fillData.cells);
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
        if (_bitsMsb) {
          _reverseBitWords(
              fillData.bits, fillData.bitTopPtr, fillData.bitTopPtr + bitWords);
        }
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
              i * 8, _bitsMsb ? _reverseBits64(w) : w, Endian.host);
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
      fill.setUint64(
          layout.fill('analytic.bit_top_ptr'), bits.address, Endian.host);
      fill.setUint64(
          layout.fill('analytic.bit_stride'), fillData.bitStride, Endian.host);
      fill.setUint64(
          layout.fill('analytic.cell_top_ptr'), cells.address, Endian.host);
      fill.setUint64(layout.fill('analytic.cell_stride'), fillData.cellStride,
          Endian.host);
    }

    _writeFetchData(sig.fetchType, fetchData, layout);

    for (var i = 0; i < count; i++) {
      call(_ctx.ptr.cast(), _fill.ptr.cast(), _fetch.ptr.cast());
    }

    // Copy back what the pipeline wrote.
    if (dstAddress == 0) {
      for (var y = y0; y < y1; y++) {
        final to = dst.pixelOffset + y * stride;
        final n = math.min(rowBytes, dstData.length - to);
        if (n > 0) {
          dstData.setRange(
              to, to + n, _at(dstNative, (y - y0) * rowBytes).asTypedList(n));
        }
      }
    }

    if (cmdCount > 0) {
      final cmds = ByteData.sublistView(
          _cmds.ptr.asTypedList(cmdCount * layout.maskCommandSize));
      for (var i = 0; i < cmdCount; i++) {
        final cmd = cmdList[cmdFirst + i];
        final o = i * layout.maskCommandSize;
        cmd.x0Raw = cmds.getUint32(o + layout.maskCommand('_x0'), Endian.host);
        final data = cmd.maskData;
        if (data != null && !cmd.isConstMask) {
          cmd.value = cmds.getUint64(
                  o + layout.maskCommand('_value.ptr'), Endian.host) -
              maskBases[data]!;
        }
      }
    }

    if (bitWords > 0) {
      if (bitsInPlace) {
        if (_bitsMsb) {
          _reverseBitWords(
              fillData.bits, fillData.bitTopPtr, fillData.bitTopPtr + bitWords);
        }
      } else {
        // NOTE: The bit words go through ByteData: storing to an external
        // Uint64List view crashed the Dart VM (3.6, arm64) with SIGBUS.
        final bitsView =
            ByteData.sublistView(_bits.ptr.asTypedList(bitWords * 8));
        for (var i = 0; i < bitWords; i++) {
          final w = bitsView.getUint64(i * 8, Endian.host);
          fillData.bits[fillData.bitTopPtr + i] =
              _bitsMsb ? _reverseBits64(w) : w;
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

  /// Writes [ctxData] and [fetchData] (of the fetch type of [signature])
  /// with upstream's layout to the native buffers of this class and
  /// returns their addresses `(ctx_data, fetch_data)` - for native code
  /// that calls pipelines directly (the native band phase of
  /// doc/design_multithread.md). Null when the destination pixels are not
  /// native memory. The data is valid until the next call of this class.
  static (int, int)? nativeContextAndFetch(
      ContextData ctxData, FetchData fetchData, int signature) {
    final dst = ctxData.dst;
    final dstData = dst.pixelData;
    if (dstData == null) return null;
    final dstAddress = NativeMemory.addressOf(dstData);
    if (dstAddress == 0) return null;
    final layout = PipeLayout.p64;
    final ctxBd = _bd(_ctx, layout.contextDataSize);
    ctxBd.setUint64(layout.ctx('dst.pixel_data'), dstAddress + dst.pixelOffset,
        Endian.host);
    ctxBd.setInt64(layout.ctx('dst.stride'), dst.stride, Endian.host);
    ctxBd.setInt32(layout.ctx('dst.size.w'), dst.size.w, Endian.host);
    ctxBd.setInt32(layout.ctx('dst.size.h'), dst.size.h, Endian.host);
    ctxBd.setUint32(layout.ctx('dst.format'), dst.format, Endian.host);
    ctxBd.setUint32(layout.ctx('dst.flags'), dst.flags, Endian.host);
    ctxBd.setInt32(
        layout.ctx('pixel_origin.x'), ctxData.pixelOrigin.x, Endian.host);
    ctxBd.setInt32(
        layout.ctx('pixel_origin.y'), ctxData.pixelOrigin.y, Endian.host);
    _writeFetchData(Signature(signature).fetchType, fetchData, layout);
    return (_ctx.ptr.address, _fetch.ptr.address);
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

  static ByteData _bd(_NativeBuffer b, int size) {
    final list = b.view(size);
    list.fillRange(0, size, 0);
    return ByteData.sublistView(list);
  }

  static void _writeFetchData(int fetchType, FetchData f, PipeLayout layout) =>
      writeFetchData(fetchType, f, layout, _bd(_fetch, layout.fetchDataSize),
          (int size, bool lut) => (lut ? _lut : _src).ensure(size).address);

  /// Writes [f] (of [fetchType]) with upstream's `FetchData` layout to [d].
  /// Data the pipeline reads through pointers and that isn't native memory
  /// (gradient LUTs, pattern pixels of Dart buffers) is copied to native
  /// memory obtained from [alloc] (`size` bytes; `lut` tells which one), which
  /// must stay valid while the fetch data is used. [alloc] may return the
  /// negated address of a LUT copy it already holds (nothing is copied).
  static void writeFetchData(int fetchType, FetchData f, PipeLayout layout,
      ByteData d, int Function(int size, bool lut) alloc) {
    if (fetchType == FetchType.kSolid) {
      d.setUint64(layout.solid('prgb64'), f.solid.prgb64, Endian.host);
      return;
    }

    if (fetchType >= FetchType.kPatternAnyFirst &&
        fetchType <= FetchType.kPatternAnyLast) {
      final p = f.pattern;
      final src = p.src;
      final h = src.size.h;
      final stride = src.stride;
      final srcAddress = NativeMemory.addressOf(src.pixelData);
      if (srcAddress != 0) {
        // Native source: the pipeline reads the pixels in place.
        d.setUint64(layout.pattern('src.pixel_data'),
            srcAddress + src.pixelOffset, Endian.host);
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
        final native = Pointer<Uint8>.fromAddress(alloc(n + 1, false));
        if (n > 0) native.asTypedList(n).setRange(0, n, src.pixelData, from);
        d.setUint64(layout.pattern('src.pixel_data'),
            native.address + (src.pixelOffset - from), Endian.host);
      }
      d.setInt64(layout.pattern('src.stride'), stride, Endian.host);
      d.setInt32(layout.pattern('src.size.w'), src.size.w, Endian.host);
      d.setInt32(layout.pattern('src.size.h'), src.size.h, Endian.host);

      if (fetchType <= FetchType.kPatternSimpleLast) {
        final s = p.simple;
        d.setInt32(layout.pattern('simple.tx'), s.tx, Endian.host);
        d.setInt32(layout.pattern('simple.ty'), s.ty, Endian.host);
        d.setInt32(layout.pattern('simple.rx'), s.rx, Endian.host);
        d.setInt32(layout.pattern('simple.ry'), s.ry, Endian.host);
        final ix = layout.pattern('simple.ix');
        for (var i = 0; i < 16; i++) {
          d.setUint8(ix + i, s.ix[i]);
        }
        d.setUint32(layout.pattern('simple.wa'), s.wa, Endian.host);
        d.setUint32(layout.pattern('simple.wb'), s.wb, Endian.host);
        d.setUint32(layout.pattern('simple.wc'), s.wc, Endian.host);
        d.setUint32(layout.pattern('simple.wd'), s.wd, Endian.host);
        final v = s.vExtendData;
        final vs = layout.pattern('simple.v_extend_data.stride');
        final vy = layout.pattern('simple.v_extend_data.y_stop');
        for (var i = 0; i < 2; i++) {
          d.setInt64(vs + i * 8, v.stride[i], Endian.host);
          d.setInt64(vy + i * 8, v.yStop[i], Endian.host);
        }
        d.setInt64(layout.pattern('simple.v_extend_data.y_rewind_offset'),
            v.yRewindOffset, Endian.host);
        d.setInt64(
            layout.pattern('simple.v_extend_data.pixel_ptr_rewind_offset'),
            v.pixelPtrRewindOffset,
            Endian.host);
      } else {
        final a = p.affine;
        void i64(String field, int v) =>
            d.setInt64(layout.pattern('affine.$field'), v, Endian.host);
        void i32(String field, int v) =>
            d.setInt32(layout.pattern('affine.$field'), v, Endian.host);
        i64('xx', a.xx);
        i64('xy', a.xy);
        i64('yx', a.yx);
        i64('yy', a.yy);
        i64('tx', a.tx);
        i64('ty', a.ty);
        i64('ox', a.ox);
        i64('oy', a.oy);
        i64('rx', a.rx);
        i64('ry', a.ry);
        i64('xx2', a.xx2);
        i64('xy2', a.xy2);
        i32('min_x', a.minX);
        i32('min_y', a.minY);
        i32('max_x', a.maxX);
        i32('max_y', a.maxY);
        i32('cor_x', a.corX);
        i32('cor_y', a.corY);
        d.setFloat64(layout.pattern('affine.tw'), a.tw, Endian.host);
        d.setFloat64(layout.pattern('affine.th'), a.th, Endian.host);
        final am = layout.pattern('affine.addr_mul32');
        d.setUint32(am, a.addrMul[0], Endian.host);
        d.setUint32(am + 4, a.addrMul[1], Endian.host);
      }
      return;
    }

    if (fetchType >= FetchType.kGradientAnyFirst &&
        fetchType <= FetchType.kGradientAnyLast) {
      final g = f.gradient;
      final lutBytes = g.lut.data.lengthInBytes;
      final lutAddress = alloc(lutBytes + 4, true);
      final lut = Pointer<Uint8>.fromAddress(lutAddress.abs());
      if (lutAddress > 0) {
        lut.asTypedList(lutBytes).setAll(0,
            g.lut.data.buffer.asUint8List(g.lut.data.offsetInBytes, lutBytes));
      }
      d.setUint64(layout.gradient('lut.data'), lut.address, Endian.host);
      d.setUint32(layout.gradient('lut.size'), g.lut.size, Endian.host);

      if (fetchType <= FetchType.kGradientLinearLast) {
        final l = g.linear;
        final pt = layout.gradient('linear.pt');
        d.setInt64(pt, l.pt0, Endian.host);
        d.setInt64(pt + 8, l.pt1, Endian.host);
        d.setInt64(layout.gradient('linear.dy'), l.dy, Endian.host);
        d.setInt64(layout.gradient('linear.dt'), l.dt, Endian.host);
        d.setUint32(layout.gradient('linear.maxi'), l.maxi, Endian.host);
        d.setUint32(layout.gradient('linear.rori'), l.rori, Endian.host);
      } else if (fetchType <= FetchType.kGradientRadialLast) {
        final r = g.radial;
        void f64(String field, double v) =>
            d.setFloat64(layout.gradient('radial.$field'), v, Endian.host);
        f64('tx', r.tx);
        f64('ty', r.ty);
        f64('yx', r.yx);
        f64('yy', r.yy);
        f64('amul4', r.amul4);
        f64('inv2a', r.inv2a);
        f64('sq_fr', r.sqFr);
        f64('sq_inv2a', r.sqInv2a);
        f64('b0', r.b0);
        f64('dd0', r.dd0);
        f64('by', r.by);
        f64('ddy', r.ddy);
        d.setFloat32(layout.gradient('radial.f32_ddd'), r.f32Ddd, Endian.host);
        d.setFloat32(layout.gradient('radial.f32_bd'), r.f32Bd, Endian.host);
        d.setUint32(layout.gradient('radial.maxi'), r.maxi, Endian.host);
        d.setUint32(layout.gradient('radial.rori'), r.rori, Endian.host);
      } else {
        final c = g.conic;
        void f64(String field, double v) =>
            d.setFloat64(layout.gradient('conic.$field'), v, Endian.host);
        f64('tx', c.tx);
        f64('ty', c.ty);
        f64('yx', c.yx);
        f64('yy', c.yy);
        final q = layout.gradient('conic.q_coeff');
        for (var i = 0; i < 4; i++) {
          d.setFloat32(q + i * 4, c.qCoeff[i], Endian.host);
        }
        final nd = layout.gradient('conic.n_div_1_2_4');
        for (var i = 0; i < 3; i++) {
          d.setFloat32(nd + i * 4, c.nDiv124[i], Endian.host);
        }
        d.setFloat32(layout.gradient('conic.offset'), c.offset, Endian.host);
        d.setFloat32(layout.gradient('conic.xx'), c.xx, Endian.host);
        d.setUint32(layout.gradient('conic.maxi'), c.maxi, Endian.host);
        d.setUint32(layout.gradient('conic.rori'), c.rori, Endian.host);
      }
    }
  }

  static void _reverseBitWords(Uint64List words, int from, int to) {
    for (var i = from; i < to; i++) {
      final w = words[i];
      if (w != 0) words[i] = _reverseBits64(w);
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
