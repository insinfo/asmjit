// Fetch data and mask images of the asynchronous rendering context in
// native memory (the port's addition, doc/design_multithread.md "Pipelines
// nos workers").
//
// Upstream's commands point to `RenderFetchData` that the user thread
// creates and the workers read. The port's `RenderFetchData` is a Dart
// object (raster/renderfetchdata.dart), so the first time a batch uses one
// it is written to the batch arena as a native `RenderFetchData`
// ([RenderFetchDataLayout]): the header and `Pipeline::FetchData` with
// upstream's 64-bit layout (`PipeLayout.p64`, what JIT pipelines read), plus
// the port's handle and buffer sizes. Workers then
//
//   - pass the address of the native pipeline data to JIT pipelines, and
//   - decode it back into a Dart `FetchData` for the reference pipelines
//     ([NativeFetchDataDecoder], typed views of the same native memory).
//
// Pixels of pattern sources and of mask images are used in place when they
// are native (images created by the port); other buffers (external Dart
// data) and gradient lookup tables are copied to the batch arena - the
// port's deviation from upstream, which retains the style objects (the
// batch retains them as well, so the copy has the same content).

import 'dart:ffi';
import 'dart:typed_data';

import '../core/image.dart' show BLImagePrivateImpl;
import '../pipeline/jit/jit.dart' show PipeLayout;
import '../pipeline/pipedefs.dart';
import '../support/nativearena.dart';
import '../support/nativememory.dart';
import 'mtlayout.dart';
import 'renderfetchdata.dart';

// Offsets of `Pipeline::FetchData` members (64-bit layout), resolved once.
final class _FetchOffsets {
  _FetchOffsets(PipeLayout l)
      : solidPrgb64 = l.solid('prgb64'),
        srcPixelData = l.pattern('src.pixel_data'),
        srcStride = l.pattern('src.stride'),
        srcW = l.pattern('src.size.w'),
        srcH = l.pattern('src.size.h'),
        sTx = l.pattern('simple.tx'),
        sTy = l.pattern('simple.ty'),
        sRx = l.pattern('simple.rx'),
        sRy = l.pattern('simple.ry'),
        sIx = l.pattern('simple.ix'),
        sWa = l.pattern('simple.wa'),
        sWb = l.pattern('simple.wb'),
        sWc = l.pattern('simple.wc'),
        sWd = l.pattern('simple.wd'),
        vStride = l.pattern('simple.v_extend_data.stride'),
        vYStop = l.pattern('simple.v_extend_data.y_stop'),
        vYRewind = l.pattern('simple.v_extend_data.y_rewind_offset'),
        vPtrRewind = l.pattern('simple.v_extend_data.pixel_ptr_rewind_offset'),
        aXx = l.pattern('affine.xx'),
        aMinX = l.pattern('affine.min_x'),
        aTw = l.pattern('affine.tw'),
        aTh = l.pattern('affine.th'),
        aAddrMul = l.pattern('affine.addr_mul32'),
        lutData = l.gradient('lut.data'),
        lutSize = l.gradient('lut.size'),
        linPt = l.gradient('linear.pt'),
        linDy = l.gradient('linear.dy'),
        linDt = l.gradient('linear.dt'),
        linMaxi = l.gradient('linear.maxi'),
        linRori = l.gradient('linear.rori'),
        radTx = l.gradient('radial.tx'),
        radF32Ddd = l.gradient('radial.f32_ddd'),
        radF32Bd = l.gradient('radial.f32_bd'),
        radMaxi = l.gradient('radial.maxi'),
        radRori = l.gradient('radial.rori'),
        conTx = l.gradient('conic.tx'),
        conQ = l.gradient('conic.q_coeff'),
        conN = l.gradient('conic.n_div_1_2_4'),
        conOffset = l.gradient('conic.offset'),
        conXx = l.gradient('conic.xx'),
        conMaxi = l.gradient('conic.maxi'),
        conRori = l.gradient('conic.rori');

  final int solidPrgb64;
  final int srcPixelData, srcStride, srcW, srcH;
  final int sTx, sTy, sRx, sRy, sIx, sWa, sWb, sWc, sWd;
  final int vStride, vYStop, vYRewind, vPtrRewind;

  /// `affine.xx` - the 12 64-bit members (xx..xy2) follow each other, then
  /// the 6 32-bit members (min_x..cor_y).
  final int aXx, aMinX, aTw, aTh, aAddrMul;
  final int lutData, lutSize;
  final int linPt, linDy, linDt, linMaxi, linRori;

  /// `radial.tx` - the 12 doubles (tx..ddy) follow each other.
  final int radTx, radF32Ddd, radF32Bd, radMaxi, radRori;

  /// `conic.tx` - the 4 doubles (tx, ty, yx, yy) follow each other.
  final int conTx, conQ, conN, conOffset, conXx, conMaxi, conRori;
}

final _FetchOffsets _o = _FetchOffsets(PipeLayout.p64);

/// Writes [fd] to a new native `RenderFetchData` in [arena] (see the file
/// comment) and returns its address (0 on out of memory). [handle] is the
/// index of [fd] in the batch's handle table.
int writeNativeFetchData(
    NativeArena arena, RenderFetchDataHeader fd, int batchId, int handle) {
  final int rec = arena.alloc(RenderFetchDataLayout.kSizeOf, 16);
  if (rec == 0) return 0;

  final int signature = fd.signature.value & ~Signature.kMaskPendingFlag;
  NativeMem.setU32(rec + RenderFetchDataLayout.kSignature, signature);
  NativeMem.setU32(rec + RenderFetchDataLayout.kBatchId, batchId);
  NativeMem.setU32(rec + RenderFetchDataLayout.kRefCount, 0);
  NativeMem.setU32(rec + RenderFetchDataLayout.kExtra,
      (fd.extraFormat & 0xFF) | ((fd.extraCustom0 & 0xFF) << 8));
  NativeMem.setU32(rec + RenderFetchDataLayout.kHandle, handle);
  NativeMem.setU64(rec + RenderFetchDataLayout.kHandle + 8, 0);
  NativeMem.setU64(rec + RenderFetchDataLayout.kDestroyFunc, 0);
  NativeMem.setU64(rec + RenderFetchDataLayout.kSrcBase, 0);
  NativeMem.setU64(rec + RenderFetchDataLayout.kSrcLength, 0);
  NativeMem.setU64(rec + RenderFetchDataLayout.kLutLength, 0);

  final int d = rec + RenderFetchDataLayout.kPipelineData;
  NativeMem.fill(d, RenderFetchDataLayout.kPipelineDataSize, 0);

  final FetchData f = fd.pipelineData;
  final int fetchType = Signature(signature).fetchType;

  if (fetchType == FetchType.kSolid) {
    NativeMem.setU64(d + _o.solidPrgb64, f.solid.prgb64);
    return rec;
  }

  if (fetchType >= FetchType.kPatternAnyFirst &&
      fetchType <= FetchType.kPatternAnyLast) {
    final FetchPatternData p = f.pattern;
    final FetchPatternSourceData src = p.src;
    final Uint8List data = src.pixelData;
    int base = NativeMemory.addressOf(data);
    int length = data.length;
    int pixelOffset = src.pixelOffset;
    if (base == 0 && length != 0) {
      // Not native: copy the buffer to the arena.
      base = arena.alloc(length + 64, 64);
      if (base == 0) return 0;
      Pointer<Uint8>.fromAddress(base).asTypedList(length).setAll(0, data);
    }
    NativeMem.setU64(rec + RenderFetchDataLayout.kSrcBase, base);
    NativeMem.setU64(rec + RenderFetchDataLayout.kSrcLength, length);

    NativeMem.setU64(d + _o.srcPixelData, base + pixelOffset);
    NativeMem.setI64(d + _o.srcStride, src.stride);
    NativeMem.setI32(d + _o.srcW, src.size.w);
    NativeMem.setI32(d + _o.srcH, src.size.h);

    if (fetchType <= FetchType.kPatternSimpleLast) {
      final FetchPatternSimpleData s = p.simple;
      NativeMem.setI32(d + _o.sTx, s.tx);
      NativeMem.setI32(d + _o.sTy, s.ty);
      NativeMem.setI32(d + _o.sRx, s.rx);
      NativeMem.setI32(d + _o.sRy, s.ry);
      for (int i = 0; i < 16; i++) {
        NativeMem.setU8(d + _o.sIx + i, s.ix[i]);
      }
      NativeMem.setU32(d + _o.sWa, s.wa);
      NativeMem.setU32(d + _o.sWb, s.wb);
      NativeMem.setU32(d + _o.sWc, s.wc);
      NativeMem.setU32(d + _o.sWd, s.wd);
      final FetchPatternVertExtendData v = s.vExtendData;
      for (int i = 0; i < 2; i++) {
        NativeMem.setI64(d + _o.vStride + i * 8, v.stride[i]);
        NativeMem.setI64(d + _o.vYStop + i * 8, v.yStop[i]);
      }
      NativeMem.setI64(d + _o.vYRewind, v.yRewindOffset);
      NativeMem.setI64(d + _o.vPtrRewind, v.pixelPtrRewindOffset);
    } else {
      final FetchPatternAffineData a = p.affine;
      final int x = d + _o.aXx;
      NativeMem.setI64(x + 0, a.xx);
      NativeMem.setI64(x + 8, a.xy);
      NativeMem.setI64(x + 16, a.yx);
      NativeMem.setI64(x + 24, a.yy);
      NativeMem.setI64(x + 32, a.tx);
      NativeMem.setI64(x + 40, a.ty);
      NativeMem.setI64(x + 48, a.ox);
      NativeMem.setI64(x + 56, a.oy);
      NativeMem.setI64(x + 64, a.rx);
      NativeMem.setI64(x + 72, a.ry);
      NativeMem.setI64(x + 80, a.xx2);
      NativeMem.setI64(x + 88, a.xy2);
      final int m = d + _o.aMinX;
      NativeMem.setI32(m + 0, a.minX);
      NativeMem.setI32(m + 4, a.minY);
      NativeMem.setI32(m + 8, a.maxX);
      NativeMem.setI32(m + 12, a.maxY);
      NativeMem.setI32(m + 16, a.corX);
      NativeMem.setI32(m + 20, a.corY);
      NativeMem.setF64(d + _o.aTw, a.tw);
      NativeMem.setF64(d + _o.aTh, a.th);
      NativeMem.setU32(d + _o.aAddrMul, a.addrMul[0]);
      NativeMem.setU32(d + _o.aAddrMul + 4, a.addrMul[1]);
    }
    return rec;
  }

  if (fetchType >= FetchType.kGradientAnyFirst &&
      fetchType <= FetchType.kGradientAnyLast) {
    final FetchGradientData g = f.gradient;
    final Uint32List lut = g.lut.data;
    final int lutBytes = lut.lengthInBytes;
    int lutAddress = NativeMemory.addressOf(lut);
    if (lutAddress == 0 && lutBytes != 0) {
      lutAddress = arena.alloc(lutBytes + 16, 16);
      if (lutAddress == 0) return 0;
      Pointer<Uint32>.fromAddress(lutAddress)
          .asTypedList(lut.length)
          .setAll(0, lut);
    }
    NativeMem.setU64(rec + RenderFetchDataLayout.kLutLength, lutBytes);
    NativeMem.setU64(d + _o.lutData, lutAddress);
    NativeMem.setU32(d + _o.lutSize, g.lut.size);

    if (fetchType <= FetchType.kGradientLinearLast) {
      final FetchGradientLinearData l = g.linear;
      NativeMem.setI64(d + _o.linPt, l.pt0);
      NativeMem.setI64(d + _o.linPt + 8, l.pt1);
      NativeMem.setI64(d + _o.linDy, l.dy);
      NativeMem.setI64(d + _o.linDt, l.dt);
      NativeMem.setU32(d + _o.linMaxi, l.maxi);
      NativeMem.setU32(d + _o.linRori, l.rori);
    } else if (fetchType <= FetchType.kGradientRadialLast) {
      final FetchGradientRadialData r = g.radial;
      final int x = d + _o.radTx;
      NativeMem.setF64(x + 0, r.tx);
      NativeMem.setF64(x + 8, r.ty);
      NativeMem.setF64(x + 16, r.yx);
      NativeMem.setF64(x + 24, r.yy);
      NativeMem.setF64(x + 32, r.amul4);
      NativeMem.setF64(x + 40, r.inv2a);
      NativeMem.setF64(x + 48, r.sqFr);
      NativeMem.setF64(x + 56, r.sqInv2a);
      NativeMem.setF64(x + 64, r.b0);
      NativeMem.setF64(x + 72, r.dd0);
      NativeMem.setF64(x + 80, r.by);
      NativeMem.setF64(x + 88, r.ddy);
      NativeMem.setF32(d + _o.radF32Ddd, r.f32Ddd);
      NativeMem.setF32(d + _o.radF32Bd, r.f32Bd);
      NativeMem.setU32(d + _o.radMaxi, r.maxi);
      NativeMem.setU32(d + _o.radRori, r.rori);
    } else {
      final FetchGradientConicData c = g.conic;
      final int x = d + _o.conTx;
      NativeMem.setF64(x + 0, c.tx);
      NativeMem.setF64(x + 8, c.ty);
      NativeMem.setF64(x + 16, c.yx);
      NativeMem.setF64(x + 24, c.yy);
      for (int i = 0; i < 4; i++) {
        NativeMem.setF32(d + _o.conQ + i * 4, c.qCoeff[i]);
      }
      for (int i = 0; i < 3; i++) {
        NativeMem.setF32(d + _o.conN + i * 4, c.nDiv124[i]);
      }
      NativeMem.setF32(d + _o.conOffset, c.offset);
      NativeMem.setF32(d + _o.conXx, c.xx);
      NativeMem.setU32(d + _o.conMaxi, c.maxi);
      NativeMem.setU32(d + _o.conRori, c.rori);
    }
  }
  return rec;
}

/// Writes a [MaskInfoLayout] record of [impl] to [arena] (0 on out of
/// memory); non-native pixels are copied to the arena.
int writeNativeMaskInfo(
    NativeArena arena, BLImagePrivateImpl impl, int handle) {
  final int rec = arena.alloc(MaskInfoLayout.kSizeOf, 8);
  if (rec == 0) return 0;
  final Uint8List data = impl.pixelData;
  int base = NativeMemory.addressOf(data);
  final int length = data.length;
  if (base == 0 && length != 0) {
    base = arena.alloc(length + 64, 64);
    if (base == 0) return 0;
    Pointer<Uint8>.fromAddress(base).asTypedList(length).setAll(0, data);
  }
  NativeMem.setU64(rec + MaskInfoLayout.kPixelData, base + impl.pixelOffset);
  NativeMem.setU64(rec + MaskInfoLayout.kBase, base);
  NativeMem.setU64(rec + MaskInfoLayout.kLength, length);
  NativeMem.setI64(rec + MaskInfoLayout.kStride, impl.stride);
  NativeMem.setU32(rec + MaskInfoLayout.kDepth, impl.depth);
  NativeMem.setU32(rec + MaskInfoLayout.kHandle, handle);
  NativeMem.setI32(rec + MaskInfoLayout.kWidth, impl.size.w);
  NativeMem.setI32(rec + MaskInfoLayout.kHeight, impl.size.h);
  return rec;
}

/// Typed views of native buffers, cached by address (a worker creates each
/// view once per buffer; buffers of a batch stay valid until the next
/// batch, see [clear]).
final class NativeViewCache {
  final Map<int, Uint8List> _bytes = <int, Uint8List>{};
  final Map<int, Uint32List> _words = <int, Uint32List>{};

  /// A `Uint8List` of [length] bytes at [address] (registered as native,
  /// see support/nativememory.dart).
  Uint8List bytes(int address, int length) {
    final Uint8List? v = _bytes[address];
    if (v != null && v.length == length) return v;
    final Uint8List n = NativeMemory.view(address, length);
    _bytes[address] = n;
    return n;
  }

  /// A `Uint32List` of [length] words at [address].
  Uint32List words(int address, int length) {
    final Uint32List? v = _words[address];
    if (v != null && v.length == length) return v;
    final Uint32List n = length == 0
        ? Uint32List(0)
        : Pointer<Uint32>.fromAddress(address).asTypedList(length);
    _words[address] = n;
    return n;
  }

  /// Forgets all views (buffers copied to the batch arena are reused by the
  /// next batch).
  void clear() {
    _bytes.clear();
    _words.clear();
  }
}

/// Decodes native `RenderFetchData` records into Dart [FetchData] objects
/// for the reference pipelines (one decoder per worker; decoded objects are
/// cached by address until [reset]).
final class NativeFetchDataDecoder {
  final NativeViewCache views = NativeViewCache();
  final Map<int, FetchData> _decoded = <int, FetchData>{};
  final List<FetchData> _pool = <FetchData>[];
  int _used = 0;

  /// Forgets everything decoded (called when a batch starts).
  void reset() {
    _decoded.clear();
    _used = 0;
    views.clear();
  }

  /// The Dart [FetchData] of the native record at [rec].
  FetchData decode(int rec) {
    final FetchData? cached = _decoded[rec];
    if (cached != null) return cached;

    if (_used == _pool.length) _pool.add(FetchData());
    final FetchData f = _pool[_used++];
    _decodeInto(rec, f);
    _decoded[rec] = f;
    return f;
  }

  void _decodeInto(int rec, FetchData f) {
    final int d = rec + RenderFetchDataLayout.kPipelineData;
    final int signature = NativeMem.u32(rec + RenderFetchDataLayout.kSignature);
    final int fetchType = Signature(signature).fetchType;

    if (fetchType == FetchType.kSolid) {
      f.solid.prgb64 = NativeMem.u64(d + _o.solidPrgb64);
      return;
    }

    if (fetchType >= FetchType.kPatternAnyFirst &&
        fetchType <= FetchType.kPatternAnyLast) {
      final FetchPatternData p = f.pattern;
      final FetchPatternSourceData src = p.src;
      final int base = NativeMem.u64(rec + RenderFetchDataLayout.kSrcBase);
      final int length = NativeMem.u64(rec + RenderFetchDataLayout.kSrcLength);
      src.pixelData = length == 0 ? Uint8List(0) : views.bytes(base, length);
      src.pixelOffset = NativeMem.u64(d + _o.srcPixelData) - base;
      src.stride = NativeMem.i64(d + _o.srcStride);
      src.size.reset(NativeMem.i32(d + _o.srcW), NativeMem.i32(d + _o.srcH));

      if (fetchType <= FetchType.kPatternSimpleLast) {
        final FetchPatternSimpleData s = p.simple;
        s.tx = NativeMem.i32(d + _o.sTx);
        s.ty = NativeMem.i32(d + _o.sTy);
        s.rx = NativeMem.i32(d + _o.sRx);
        s.ry = NativeMem.i32(d + _o.sRy);
        final Uint8List ix = Uint8List(16);
        for (int i = 0; i < 16; i++) {
          ix[i] = NativeMem.u8(d + _o.sIx + i);
        }
        s.ix = ix;
        s.wa = NativeMem.u32(d + _o.sWa);
        s.wb = NativeMem.u32(d + _o.sWb);
        s.wc = NativeMem.u32(d + _o.sWc);
        s.wd = NativeMem.u32(d + _o.sWd);
        final FetchPatternVertExtendData v = s.vExtendData;
        for (int i = 0; i < 2; i++) {
          v.stride[i] = NativeMem.i64(d + _o.vStride + i * 8);
          v.yStop[i] = NativeMem.i64(d + _o.vYStop + i * 8);
        }
        v.yRewindOffset = NativeMem.i64(d + _o.vYRewind);
        v.pixelPtrRewindOffset = NativeMem.i64(d + _o.vPtrRewind);
      } else {
        final FetchPatternAffineData a = p.affine;
        final int x = d + _o.aXx;
        a.xx = NativeMem.i64(x + 0);
        a.xy = NativeMem.i64(x + 8);
        a.yx = NativeMem.i64(x + 16);
        a.yy = NativeMem.i64(x + 24);
        a.tx = NativeMem.i64(x + 32);
        a.ty = NativeMem.i64(x + 40);
        a.ox = NativeMem.i64(x + 48);
        a.oy = NativeMem.i64(x + 56);
        a.rx = NativeMem.i64(x + 64);
        a.ry = NativeMem.i64(x + 72);
        a.xx2 = NativeMem.i64(x + 80);
        a.xy2 = NativeMem.i64(x + 88);
        final int m = d + _o.aMinX;
        a.minX = NativeMem.i32(m + 0);
        a.minY = NativeMem.i32(m + 4);
        a.maxX = NativeMem.i32(m + 8);
        a.maxY = NativeMem.i32(m + 12);
        a.corX = NativeMem.i32(m + 16);
        a.corY = NativeMem.i32(m + 20);
        a.tw = NativeMem.f64(d + _o.aTw);
        a.th = NativeMem.f64(d + _o.aTh);
        a.addrMul[0] = NativeMem.u32(d + _o.aAddrMul);
        a.addrMul[1] = NativeMem.u32(d + _o.aAddrMul + 4);
      }
      return;
    }

    if (fetchType >= FetchType.kGradientAnyFirst &&
        fetchType <= FetchType.kGradientAnyLast) {
      final FetchGradientData g = f.gradient;
      final int lutBytes =
          NativeMem.u64(rec + RenderFetchDataLayout.kLutLength);
      g.lut.data = views.words(NativeMem.u64(d + _o.lutData), lutBytes >> 2);
      g.lut.size = NativeMem.u32(d + _o.lutSize);

      if (fetchType <= FetchType.kGradientLinearLast) {
        final FetchGradientLinearData l = g.linear;
        l.pt0 = NativeMem.i64(d + _o.linPt);
        l.pt1 = NativeMem.i64(d + _o.linPt + 8);
        l.dy = NativeMem.i64(d + _o.linDy);
        l.dt = NativeMem.i64(d + _o.linDt);
        l.maxi = NativeMem.u32(d + _o.linMaxi);
        l.rori = NativeMem.u32(d + _o.linRori);
      } else if (fetchType <= FetchType.kGradientRadialLast) {
        final FetchGradientRadialData r = g.radial;
        final int x = d + _o.radTx;
        r.tx = NativeMem.f64(x + 0);
        r.ty = NativeMem.f64(x + 8);
        r.yx = NativeMem.f64(x + 16);
        r.yy = NativeMem.f64(x + 24);
        r.amul4 = NativeMem.f64(x + 32);
        r.inv2a = NativeMem.f64(x + 40);
        r.sqFr = NativeMem.f64(x + 48);
        r.sqInv2a = NativeMem.f64(x + 56);
        r.b0 = NativeMem.f64(x + 64);
        r.dd0 = NativeMem.f64(x + 72);
        r.by = NativeMem.f64(x + 80);
        r.ddy = NativeMem.f64(x + 88);
        r.f32Ddd = NativeMem.f32(d + _o.radF32Ddd);
        r.f32Bd = NativeMem.f32(d + _o.radF32Bd);
        r.maxi = NativeMem.u32(d + _o.radMaxi);
        r.rori = NativeMem.u32(d + _o.radRori);
      } else {
        final FetchGradientConicData c = g.conic;
        final int x = d + _o.conTx;
        c.tx = NativeMem.f64(x + 0);
        c.ty = NativeMem.f64(x + 8);
        c.yx = NativeMem.f64(x + 16);
        c.yy = NativeMem.f64(x + 24);
        for (int i = 0; i < 4; i++) {
          c.qCoeff[i] = NativeMem.f32(d + _o.conQ + i * 4);
        }
        for (int i = 0; i < 3; i++) {
          c.nDiv124[i] = NativeMem.f32(d + _o.conN + i * 4);
        }
        c.offset = NativeMem.f32(d + _o.conOffset);
        c.xx = NativeMem.f32(d + _o.conXx);
        c.maxi = NativeMem.u32(d + _o.conMaxi);
        c.rori = NativeMem.u32(d + _o.conRori);
      }
    }
  }
}
