// Calls of pipelines by the workers of the asynchronous rendering context
// (the port's addition, doc/design_multithread.md "Pipelines nos workers").
//
// A render command in native memory ([RenderCommandLayout]) carries the
// address of a JIT pipeline (`_dispatch_data.fill_func`) or 0 when the
// context uses the static (reference) pipeline runtime; the queue carries
// the pipeline signature of each command (the port's addition). Each worker
// (the user thread as worker 0 and every worker isolate) owns an
// [MtPipeCaller]:
//
//   - JIT: the worker's `ContextData` and `FillData` are written to native
//     scratch memory with upstream's layout (`PipeLayout.p64`) and the
//     pipeline is called by address through a leaf FFI call (the pointer to
//     `FetchData` is the command's solid source or the pipeline data of the
//     native `RenderFetchData`, nothing is copied per call). Analytic fills
//     use the worker's native zero buffer in place (its bit words are
//     reversed in place where pipelines read them MSB-first, as
//     `JitPipelineCall` does).
//   - Reference: the fill function is resolved from the signature by the
//     static runtime of the worker's isolate and the native fetch data is
//     decoded into a Dart `FetchData` (raster/mtfetchdata.dart, cached per
//     batch).

import 'dart:ffi';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart' show Environment;

import '../core/geometry.dart' show BLBoxI;
import '../pipeline/jit/jit.dart' show PipeLayout;
import '../pipeline/pipedefs.dart';
import '../pipeline/reference/fixedpiperuntime.dart';
import '../support/nativememory.dart';
import 'mtfetchdata.dart';
import 'mtlayout.dart';
import 'rendercommand.dart';

typedef _NativeFillFunc = Void Function(
    Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _DartFillFunc = void Function(
    Pointer<Void>, Pointer<Void>, Pointer<Void>);

// Offsets of the pipeline data members (64-bit layout), resolved once.
final class _PipeOffsets {
  _PipeOffsets(PipeLayout l)
      : ctxSize = l.contextDataSize,
        ctxPixelData = l.ctx('dst.pixel_data'),
        ctxStride = l.ctx('dst.stride'),
        ctxW = l.ctx('dst.size.w'),
        ctxH = l.ctx('dst.size.h'),
        ctxFormat = l.ctx('dst.format'),
        ctxFlags = l.ctx('dst.flags'),
        ctxOriginX = l.ctx('pixel_origin.x'),
        ctxOriginY = l.ctx('pixel_origin.y'),
        fillSize = l.fillDataSize,
        fillX0 = l.fill('common.box.x0'),
        fillY0 = l.fill('common.box.y0'),
        fillX1 = l.fill('common.box.x1'),
        fillY1 = l.fill('common.box.y1'),
        fillAlpha = l.fill('common.alpha'),
        fillMaskCommands = l.fill('mask.mask_command_data'),
        fillRuleMask = l.fill('analytic.fill_rule_mask'),
        fillBitTop = l.fill('analytic.bit_top_ptr'),
        fillBitStride = l.fill('analytic.bit_stride'),
        fillCellTop = l.fill('analytic.cell_top_ptr'),
        fillCellStride = l.fill('analytic.cell_stride'),
        mcSize = l.maskCommandSize,
        mcX0 = l.maskCommand('_x0'),
        mcX1AndType = l.maskCommand('_x1_and_type'),
        mcValue = l.maskCommand('_value.data'),
        mcAdvance = l.maskCommand('_mask_advance');

  final int ctxSize, ctxPixelData, ctxStride, ctxW, ctxH, ctxFormat, ctxFlags;
  final int ctxOriginX, ctxOriginY;
  final int fillSize, fillX0, fillY0, fillX1, fillY1, fillAlpha;
  final int fillMaskCommands, fillRuleMask, fillBitTop, fillBitStride;
  final int fillCellTop, fillCellStride;
  final int mcSize, mcX0, mcX1AndType, mcValue, mcAdvance;
}

final _PipeOffsets _o = _PipeOffsets(PipeLayout.p64);

/// Whether the bit words of analytic fills are MSB-first for JIT pipelines
/// (`BitOrder::kPrivate` of AArch64 and other non-x86 targets); the port's
/// rasterizer always produces LSB-first words.
final bool _bitsMsb = !Environment.host().arch.isX86Family;

/// Maximum number of mask commands of a fill (BoxU uses at most 12).
const int _kMaxMaskCommands = 16;

/// Bytes of the scratch buffer of non-native mask data (BoxU masks).
const int _kMaskScratchSize = 256;

/// Calls pipelines for one worker (see the file comment).
final class MtPipeCaller {
  MtPipeCaller() {
    final (int raw, int aligned) = NativeMem.allocAligned(_o.ctxSize +
        _o.fillSize +
        _kMaxMaskCommands * _o.mcSize +
        _kMaskScratchSize +
        256);
    _raw = raw;
    _ctx = aligned;
    _fill = _ctx + ((_o.ctxSize + 63) & ~63);
    _maskCommands = _fill + ((_o.fillSize + 63) & ~63);
    _maskScratch = _maskCommands + _kMaxMaskCommands * _o.mcSize;
  }

  late final int _raw;
  late final int _ctx;
  late final int _fill;
  late final int _maskCommands;
  late final int _maskScratch;

  /// Decoder of native fetch data (reference pipelines).
  final NativeFetchDataDecoder decoder = NativeFetchDataDecoder();

  final Map<int, _DartFillFunc> _jitFuncs = <int, _DartFillFunc>{};
  final Map<int, FillFunc> _refFuncs = <int, FillFunc>{};
  final DispatchData _dispatchData = DispatchData();
  final FetchData _solidFetchData = FetchData();
  final List<Uint8List> _maskLists = <Uint8List>[];
  final List<int> _maskAddresses = <int>[];

  ContextData? _ctxData;

  /// Frees the native scratch memory.
  void dispose() {
    NativeMem.free(_raw);
  }

  /// Called when a batch starts: [ctxData] is the destination of the worker
  /// (its pixels must be native memory).
  void beginBatch(ContextData ctxData) {
    _ctxData = ctxData;
    decoder.reset();

    final int c = _ctx;
    NativeMem.setU64(c + _o.ctxPixelData, _pixelAddress(ctxData));
    NativeMem.setI64(c + _o.ctxStride, ctxData.dst.stride);
    NativeMem.setI32(c + _o.ctxW, ctxData.dst.size.w);
    NativeMem.setI32(c + _o.ctxH, ctxData.dst.size.h);
    NativeMem.setU32(c + _o.ctxFormat, ctxData.dst.format);
    NativeMem.setU32(c + _o.ctxFlags, ctxData.dst.flags);
    NativeMem.setI32(c + _o.ctxOriginX, ctxData.pixelOrigin.x);
    NativeMem.setI32(c + _o.ctxOriginY, ctxData.pixelOrigin.y);
  }

  /// Calls the pipeline of the command at [cmd] (signature [signature]) on
  /// [fillData].
  void fill(int cmd, int signature, FillData fillData) {
    final int fillFunc = NativeMem.u64(cmd + RenderCommandLayout.kFillFunc);
    final bool hasFetchData = (NativeMem.u8(cmd + RenderCommandLayout.kFlags) &
            RenderCommandFlags.kHasStyleFetchData) !=
        0;
    final int source = cmd + RenderCommandLayout.kSource;

    if (fillFunc != 0) {
      final int fetch = hasFetchData
          ? NativeMem.u64(source) + RenderFetchDataLayout.kPipelineData
          : source;
      _callJit(fillFunc, Signature(signature).fillType, fillData, fetch);
    } else {
      final FetchData fetchData;
      if (hasFetchData) {
        fetchData = decoder.decode(NativeMem.u64(source));
      } else {
        fetchData = _solidFetchData;
        fetchData.solid.prgb64 = NativeMem.u64(source);
      }
      _refFunc(signature)(_ctxData!, fillData, fetchData);
    }
  }

  FillFunc _refFunc(int signature) {
    final FillFunc? f = _refFuncs[signature];
    if (f != null) return f;
    final PipeStaticRuntime rt = PipeStaticRuntime.global;
    rt.funcs.get!(rt, signature, _dispatchData, null);
    final FillFunc func = _dispatchData.fillFunc!;
    _refFuncs[signature] = func;
    return func;
  }

  void _callJit(int address, int fillType, FillData fillData, int fetch) {
    final _DartFillFunc call = _jitFuncs[address] ??=
        Pointer<NativeFunction<_NativeFillFunc>>.fromAddress(address)
            .asFunction<_DartFillFunc>(isLeaf: true);

    final int f = _fill;
    final BLBoxI box = fillData.box;
    NativeMem.setI32(f + _o.fillX0, box.x0);
    NativeMem.setI32(f + _o.fillY0, box.y0);
    NativeMem.setI32(f + _o.fillX1, box.x1);
    NativeMem.setI32(f + _o.fillY1, box.y1);
    NativeMem.setU32(f + _o.fillAlpha, fillData.alpha);

    int bitWords = 0;
    Uint64List? bits;
    int bitTop = 0;

    if (fillType == FillType.kMask) {
      _writeMaskCommands(fillData);
      NativeMem.setU64(f + _o.fillMaskCommands, _maskCommands);
    } else if (fillType == FillType.kAnalytic) {
      bits = fillData.bits;
      bitTop = fillData.bitTopPtr;
      final int rows = box.y1 - box.y0;
      bitWords = rows * (fillData.bitStride >> 3);
      if (bitWords > bits.length - bitTop) bitWords = bits.length - bitTop;
      if (bitWords < 0) bitWords = 0;
      if (_bitsMsb) _reverseBitWords(bits, bitTop, bitTop + bitWords);

      NativeMem.setU32(f + _o.fillRuleMask, fillData.fillRuleMask);
      NativeMem.setU64(
          f + _o.fillBitTop, NativeMemory.addressOf(bits) + bitTop * 8);
      NativeMem.setU64(f + _o.fillBitStride, fillData.bitStride);
      NativeMem.setU64(f + _o.fillCellTop,
          NativeMemory.addressOf(fillData.cells) + fillData.cellTopPtr * 4);
      NativeMem.setU64(f + _o.fillCellStride, fillData.cellStride);
    }

    call(Pointer<Void>.fromAddress(_ctx), Pointer<Void>.fromAddress(f),
        Pointer<Void>.fromAddress(fetch));

    if (bits != null && _bitsMsb) {
      _reverseBitWords(bits, bitTop, bitTop + bitWords);
    }
  }

  void _writeMaskCommands(FillData fillData) {
    final List<MaskCommand> list = fillData.maskCommandData;
    final int first = fillData.maskCommandIndex;
    int count = list.length - first;
    if (count > _kMaxMaskCommands) count = _kMaxMaskCommands;

    // Mask data: native buffers are used in place, others are copied to the
    // scratch buffer.
    _maskLists.clear();
    _maskAddresses.clear();
    int scratch = 0;
    for (int i = 0; i < count; i++) {
      final MaskCommand cmd = list[first + i];
      final Uint8List? data = cmd.maskData;
      if (data == null || cmd.isConstMask) continue;
      bool known = false;
      for (int k = 0; k < _maskLists.length; k++) {
        if (identical(_maskLists[k], data)) {
          known = true;
          break;
        }
      }
      if (known) continue;
      int address = NativeMemory.addressOf(data);
      if (address == 0) {
        address = _maskScratch + scratch;
        final int n = data.length;
        if (scratch + n > _kMaskScratchSize) {
          throw StateError('mask data too large for the scratch buffer');
        }
        Pointer<Uint8>.fromAddress(address).asTypedList(n).setAll(0, data);
        scratch += (n + 15) & ~15;
      }
      _maskLists.add(data);
      _maskAddresses.add(address);
    }

    for (int i = 0; i < count; i++) {
      final MaskCommand cmd = list[first + i];
      final int o = _maskCommands + i * _o.mcSize;
      NativeMem.setU32(o + _o.mcX0, cmd.x0Raw);
      NativeMem.setU32(o + _o.mcX1AndType, cmd.x1AndType);
      final Uint8List? data = cmd.maskData;
      int value = cmd.value;
      if (data != null && !cmd.isConstMask) {
        for (int k = 0; k < _maskLists.length; k++) {
          if (identical(_maskLists[k], data)) {
            value += _maskAddresses[k];
            break;
          }
        }
      }
      NativeMem.setU64(o + _o.mcValue, value);
      NativeMem.setU64(o + _o.mcAdvance, cmd.maskAdvanceRaw);
    }
  }

  static void _reverseBitWords(Uint64List words, int from, int to) {
    for (int i = from; i < to; i++) {
      final int w = words[i];
      if (w != 0) words[i] = _reverseBits64(w);
    }
  }

  static int _reverseBits64(int x) {
    x = ((x >>> 1) & 0x5555555555555555) | ((x & 0x5555555555555555) << 1);
    x = ((x >>> 2) & 0x3333333333333333) | ((x & 0x3333333333333333) << 2);
    x = ((x >>> 4) & 0x0F0F0F0F0F0F0F0F) | ((x & 0x0F0F0F0F0F0F0F0F) << 4);
    x = ((x >>> 8) & 0x00FF00FF00FF00FF) | ((x & 0x00FF00FF00FF00FF) << 8);
    x = ((x >>> 16) & 0x0000FFFF0000FFFF) | ((x & 0x0000FFFF0000FFFF) << 16);
    return (x >>> 32) | (x << 32);
  }
}

/// The native address of the pixel [0, 0] of a `ContextData` destination
/// (0 when it isn't native memory).
int _pixelAddress(ContextData ctxData) {
  final Uint8List? data = ctxData.dst.pixelData;
  if (data == null) return 0;
  final int base = NativeMemory.addressOf(data);
  return base == 0 ? 0 : base + ctxData.dst.pixelOffset;
}
