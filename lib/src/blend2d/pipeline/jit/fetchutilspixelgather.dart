// Port of blend2d/pipeline/jit/fetchutilspixelgather_p.h and
// fetchutilspixelgather.cpp.

part of 'jit.dart';

/// Interleave callback is used to interleave a sequence of code into pixel
/// fetching sequence (`InterleaveCallback`). There are two scenarios in
/// general:
///
///   - Fetching is performed by scalar loads and shuffles to form the
///     destination pixel. In this case individual fetches can be interleaved
///     with another code to hide the latency of reading from memory and
///     shuffling.
///   - Fetching is performed by hardware (vpgatherxx). In this case the
///     interleave code is inserted after gather to hide its latency (i.e. to
///     not immediately depend on gathered content).
///
/// Upstream passes a function pointer and a `void* data`; the port passes a
/// closure (the `cb_data` of upstream is captured by it).
typedef InterleaveCallback = void Function(int step);

/// `dummy_interleave_callback()`.
void dummyInterleaveCallback(int step) {}

/// `FetchUtils::IndexLayout`.
enum IndexLayout {
  /// Consecutive unsigned 16-bit indexes.
  kUInt16,

  /// Consecutive unsigned 32-bit indexes.
  kUInt32,

  /// Unsigned 16-bit indexes in lo 32-bit words (or, even 16-bit indexes).
  kUInt32Lo16,

  /// Unsigned 16-bit indexes in hi 32-bit words (or, odd 16-bit indexes).
  kUInt32Hi16,
}

/// Index extractor makes it easy to extract indexes from SIMD registers
/// (`FetchUtils::IndexExtractor`). We have learned the hard way that the
/// best way of extracting indexes is to use stack instead of dedicated
/// instructions like PEXTRW/PEXTRD. The problem of such instructions is that
/// they have high latency on many older micro-architectures. Newer
/// architectures decreased the latency, but even 2-3 cycles is worse than
/// fetching the index from stack.
final class IndexExtractor {
  static const int kTypeNone = 0;
  static const int kTypeInt16 = 1;
  static const int kTypeUInt16 = 2;
  static const int kTypeInt32 = 3;
  static const int kTypeUInt32 = 4;
  static const int kTypeCount = 5;

  final PipeCompiler _pc;
  BaseReg? _vec;
  BaseMem? _mem;
  int _type = kTypeNone;
  int _indexSize = 0;
  int _memSize = 0;

  /// Creates a zero-initialized `IndexExtractor`.
  ///
  /// You must call `begin()` to make it usable.
  IndexExtractor(this._pc);

  /// Begins index extraction from a SIMD register (`begin(type, vec)`) or
  /// from memory (`begin(type, mem, mem_size)`).
  void begin(int type, Object vecOrMem, [int memSize = 0]) {
    assert(type != kTypeNone);
    assert(type < kTypeCount);

    if (vecOrMem is BaseMem) {
      _type = type;
      _vec = null;
      _mem = vecOrMem;
      _memSize = memSize & 0xFFFF;

      switch (_type) {
        case kTypeInt16:
        case kTypeUInt16:
          _indexSize = 2;
        case kTypeInt32:
        case kTypeUInt32:
          _indexSize = 4;
        default:
          throw StateError('not reached');
      }
      return;
    }

    final vec = vecOrMem as BaseReg;
    if (_pc.isX86Family) {
      final mem = _pc.tmpStack(StackId.kIndex, vec.size);

      _pc.vStoreavec(mem, vec, Alignment.byte16);
      begin(type, mem, vec.size);
    } else {
      _type = type;
      _vec = vec;

      switch (_type) {
        case kTypeInt16:
        case kTypeUInt16:
          _indexSize = 2;
        case kTypeInt32:
        case kTypeUInt32:
          _indexSize = 4;
        default:
          throw StateError('not reached');
      }
    }
  }

  /// Extracts the given `index` into the destination register `dst`.
  void extract(BaseReg dst, int index) {
    assert(dst.size >= 4);
    assert(_type != kTypeNone);

    if (_vec == null) {
      assert((index + 1) * _indexSize <= _memSize);
      final m = _mem!.cloneAdjusted(index * _indexSize);

      switch (_type) {
        case kTypeInt16:
          _pc.loadI16(dst, m);
          return;
        case kTypeUInt16:
          _pc.loadU16(dst, m);
          return;
        case kTypeInt32:
          _pc.loadI32(dst, m);
          return;
        case kTypeUInt32:
          _pc.loadU32(dst, m);
          return;
        default:
          throw StateError('not reached');
      }
    } else {
      if (_pc.isX86Family) {
        throw StateError('not reached');
      }

      final cc = _pc.a64cc;
      final v = A64Vec(_vec!.id, 128);
      switch (_type) {
        case kTypeInt16:
          cc.smov(dst as A64Gp, v.at(2, index));
          return;
        case kTypeUInt16:
          cc.umov(dst.r32 as A64Gp, v.at(2, index));
          return;
        case kTypeInt32:
          cc.smov(dst as A64Gp, v.at(3, index));
          return;
        case kTypeUInt32:
          cc.umov(dst.r32 as A64Gp, v.at(3, index));
          return;
        default:
          throw StateError('not reached');
      }
    }
  }
}

/// `FetchContext::FetchMode`.
enum FetchMode {
  /// Uninitialized.
  kNone,

  /// Fetching packed A8 pixels from A8 buffer.
  kA8FromA8_PA,

  /// Fetching unpacked A8 pixels from A8 buffer.
  kA8FromA8_UA,

  /// Fetching packed A8 pixels from RGBA32 buffer.
  kA8FromRGBA32_PA,

  /// Fetching unpacked A8 pixels from RGBA32 buffer.
  kA8FromRGBA32_UA,

  /// Fetching packed RGBA32 pixels from A8 buffer.
  kRGBA32FromA8_PC,

  /// Fetching unpacked RGBA32 pixels from A8 buffer.
  kRGBA32FromA8_UC,

  /// Fetching packed RGBA32 pixels from RGBA32 buffer.
  kRGBA32FromRGBA32_PC,

  /// Fetching unpacked RGBA32 pixels from RGBA32 buffer.
  kRGBA32FromRGBA32_UC,

  /// Fetching packed RGBA64 pixels from RGBA64 buffer.
  kRGBA64FromRGBA64_PC,
}

/// `FetchContext::WideningOp`: widening operation that will be used to
/// widen vectors (128-bit -> 256-bit and 256-bit -> 512-bit).
enum WideningOp {
  /// No operation (widening is disabled or not supported due to
  /// architecture constraints).
  kNone,

  /// Interleave two vectors into a larger vector.
  kInterleave,

  /// Unpack vector (convert from packed pixel format to unpacked).
  kUnpack,

  /// Unpack 2 128-bit vectors.
  kUnpack2x,

  /// Repeats a vector - repeats DCBA to DDCCBBAA.
  kRepeat,

  /// Repeats a vector of 8 packed A8 pixels into 8 unpacked RGBA32 pixels
  /// (AVX-512 only).
  kRepeat8xA8ToRGBA32_UC_AVX512,
}

/// Context that is used to fetch more than 1 pixel - used by SIMD fetchers
/// that fetch 2, 4, 8, 16, or 32 pixels per a single loop iteration
/// (`FetchUtils::FetchContext`).
final class FetchContext {
  /// Pipeline compiler.
  final PipeCompiler _pc;

  /// Target pixel.
  final Pixel _pixel;

  /// Required fetch flags, possibly enhanced to make the fetching logic
  /// simpler.
  int _fetchFlags;

  /// Pixel fetch information.
  final PixelFetchInfo _fetchInfo;

  /// The index of the pixel to be fetched next, starts at 0.
  int _pixelIndex = 0;

  /// The current vector index where the pixel will be fetched, incremented
  /// by `_vec_step`.
  int _vecIndex = 0;

  /// The step `_vec_index` is incremented by when a vector lane reaches its
  /// end.
  int _vecStep = 0;

  /// The current lane index where the next pixel will be fetched.
  int _laneIndex = 0;

  /// Number of lanes to fetch pixels to - when `_lane_index` reaches
  /// `_lane_count` it's zeroed and `_vec_index` incremented by `_vec_step`.
  int _laneCount = 0;

  /// Fetch mode - selects the approach used to fetch pixels.
  FetchMode _fetchMode = FetchMode.kNone;

  /// Fetch is predicated and never contains all the pixels (the fetcher can
  /// avoid checking the last pixel).
  final GatherMode _gatherMode;

  /// Number of 128-bit vectors to fetch into.
  int _p128Count = 0;

  /// Fetch was completed, `end()` was already called (never read upstream).
  // ignore: unused_field
  bool _fetchDone = false;

  /// Temporary vector register that can be used as a load destination
  /// before inserting to any of _p128[].
  final List<BaseReg?> _pTmp = List.filled(2, null);

  /// Temporaries used by the fetcher.
  ///
  /// The maximum vector width of pTmp is 128-bits, because in general we
  /// cannot do element-wise insertion to wider vectors.
  final List<BaseReg?> _p128 = List.filled(8, null);

  // X86 only.

  /// Accumulator used by Alpha only fetches.
  BaseReg? _aAcc;

  /// Current index in `_a_acc` register.
  int _aAccIndex = 0;

  /// 256-bit wide vectors that can be used by pipelines taking advantage of
  /// AVX2 and AVX-512 extensions.
  final VecArray _p256 = VecArray();

  /// 512-bit wide vectors that can be used by pipelines taking advantage of
  /// AVX-512 extensions.
  final VecArray _p512 = VecArray();

  /// Widening operation used to widen 128-bit vectors to 256-bit vectors.
  WideningOp _widening256Op = WideningOp.kNone;

  /// Widening operation used to widen 256-bit vectors to 512-bit vectors.
  WideningOp _widening512Op = WideningOp.kNone;

  FetchContext(
      this._pc, this._pixel, PixelCount n, int flags, PixelFetchInfo fInfo,
      [this._gatherMode = GatherMode.kFetchAll])
      : _fetchFlags = flags,
        _fetchInfo = PixelFetchInfo.from(fInfo) {
    _init(n);
  }

  int get fetchFormat => _fetchInfo.format;
  FetchMode get fetchMode => _fetchMode;
  GatherMode get gatherMode => _gatherMode;

  void _init(PixelCount n) {
    assert(n >= 4);

    _pixel.setCount(n);
    _fetchMode = FetchMode.kNone;
    _fetchDone = false;

    _initFetchMode();
    _initFetchRegs();
    _initTargetPixel();
  }

  void _initFetchMode() {
    switch (_pixel.type) {
      case PixelType.kA8:
        if ((_fetchFlags & PixelFlags.kPA_PI_UA_UI) == 0) {
          _fetchFlags |= PixelFlags.kPA;
        }

        switch (fetchFormat) {
          case FormatExt.kA8:
            if ((_fetchFlags & PixelFlags.kPA) != 0) {
              _fetchMode = FetchMode.kA8FromA8_PA;
            } else {
              _fetchMode = FetchMode.kA8FromA8_UA;
            }

          case FormatExt.kPRGB32:
          case FormatExt.kFRGB32:
          case FormatExt.kZERO32:
            if ((_fetchFlags & PixelFlags.kPA) != 0) {
              _fetchMode = FetchMode.kA8FromRGBA32_PA;
            } else {
              _fetchMode = FetchMode.kA8FromRGBA32_UA;
            }

          default:
            throw StateError('not reached');
        }

      case PixelType.kRGBA32:
        if ((_fetchFlags & (PixelFlags.kPA_PI_UA_UI | PixelFlags.kPC_UC)) ==
            0) {
          _fetchFlags |= PixelFlags.kPC;
        }

        switch (fetchFormat) {
          case FormatExt.kA8:
            if ((_fetchFlags & PixelFlags.kPC) != 0) {
              _fetchMode = FetchMode.kRGBA32FromA8_PC;
            } else {
              _fetchMode = FetchMode.kRGBA32FromA8_UC;
            }

          case FormatExt.kPRGB32:
          case FormatExt.kFRGB32:
          case FormatExt.kXRGB32:
          case FormatExt.kZERO32:
            if ((_fetchFlags & PixelFlags.kPC) != 0) {
              _fetchMode = FetchMode.kRGBA32FromRGBA32_PC;
            } else {
              _fetchMode = FetchMode.kRGBA32FromRGBA32_UC;
            }

          default:
            throw StateError('not reached');
        }

      case PixelType.kRGBA64:
        _fetchMode = FetchMode.kRGBA64FromRGBA64_PC;

      default:
        throw StateError('not reached');
    }
  }

  static int _vec128RegCountFromBytes(int n) => (n + 15) ~/ 16;

  void _initFetchRegs() {
    final pc = _pc;
    final x86 = pc.isX86Family;
    final pixelCount = _pixel.count;
    assert(pixelCount >= 2);

    var alphaAccSize = 0;
    var defaultWideningOp = WideningOp.kInterleave;

    _pixelIndex = 0;
    _vecIndex = 0;
    _vecStep = 1;
    _laneIndex = 0;

    var fullByteCount = 0;
    var p128VecCount = 0;

    final packed = _fetchMode == FetchMode.kA8FromA8_PA ||
        _fetchMode == FetchMode.kA8FromRGBA32_PA ||
        _fetchMode == FetchMode.kRGBA32FromA8_PC ||
        _fetchMode == FetchMode.kRGBA32FromA8_UC ||
        _fetchMode == FetchMode.kRGBA32FromRGBA32_PC ||
        _fetchMode == FetchMode.kRGBA64FromRGBA64_PC;

    switch (_fetchMode) {
      case FetchMode.kA8FromA8_PA:
      case FetchMode.kA8FromA8_UA:
      case FetchMode.kA8FromRGBA32_PA:
      case FetchMode.kA8FromRGBA32_UA:
        if (x86) {
          alphaAccSize = packed && pixelCount <= 4 ? 4 : pc.registerSize;
        }

        _laneCount = math.min(packed ? 16 : 8, pixelCount);

        fullByteCount = packed ? pixelCount : pixelCount * 2;
        p128VecCount = _vec128RegCountFromBytes(fullByteCount);

      case FetchMode.kRGBA32FromA8_PC:
        if (x86) {
          alphaAccSize = packed && pixelCount <= 4 ? 4 : pc.registerSize;
        }

        _laneCount = math.min(8 << (pc.use512BitSimd ? 1 : 0), pixelCount);

        fullByteCount = pixelCount * 4;
        p128VecCount = math.max(
            _vec128RegCountFromBytes(fullByteCount) >> pc.vecWidth.id, 1);

        if (x86) {
          defaultWideningOp = WideningOp.kRepeat;
        }

      case FetchMode.kRGBA32FromA8_UC:
        if (x86) {
          alphaAccSize = packed && pixelCount <= 4 ? 4 : pc.registerSize;
        }

        _laneCount = math.min(8, pixelCount);

        fullByteCount = pixelCount * 8;

        if (x86 && pc.use512BitSimd && pixelCount >= 8) {
          defaultWideningOp = WideningOp.kRepeat8xA8ToRGBA32_UC_AVX512;
          p128VecCount = (pixelCount + 7) ~/ 8;
        } else if (x86 && pc.use256BitSimd && pixelCount >= 4) {
          defaultWideningOp = WideningOp.kUnpack2x;
          p128VecCount = (pixelCount + 1) ~/ 2;
          _vecStep = 2;
        } else {
          p128VecCount = (pixelCount + 1) ~/ 2;
          _vecStep = math.min(p128VecCount, 4);
        }

      case FetchMode.kRGBA32FromRGBA32_PC:
        _laneCount = math.min(4, pixelCount);

        fullByteCount = pixelCount * 4;
        p128VecCount = _vec128RegCountFromBytes(fullByteCount);

      case FetchMode.kRGBA32FromRGBA32_UC:
        _laneCount = math.min(2 << (pc.use256BitSimd ? 1 : 0), pixelCount);

        fullByteCount = pixelCount * 8;
        p128VecCount = _vec128RegCountFromBytes(
            fullByteCount >> (pc.use256BitSimd ? 1 : 0));

      case FetchMode.kRGBA64FromRGBA64_PC:
        _laneCount = 2;

        fullByteCount = pixelCount * 8;
        p128VecCount = _vec128RegCountFromBytes(fullByteCount);

      default:
        throw StateError('not reached');
    }

    assert(p128VecCount != 0);
    _p128Count = p128VecCount & 0xFF;

    _pTmp[0] = pc.newVec128('@pTmp[0]');
    _pTmp[1] = pc.newVec128('@pTmp[1]');

    for (var i = 0; i < p128VecCount; i++) {
      _p128[i] = pc.newVec128('@p128[$i]');
    }

    if (x86) {
      // Let's only use GP accumulator on X86 platform as that's pretty easy to
      // implement and it's fast. Other platforms seem to be just okay with
      // SIMD lane to lane insertion.
      if (alphaAccSize > 4) {
        _aAcc = pc.newGp64('@a_acc');
      } else if (alphaAccSize > 0) {
        _aAcc = pc.newGp32('@a_acc');
      }

      _widening256Op = WideningOp.kNone;
      _widening512Op = WideningOp.kNone;

      if (pc.use256BitSimd && fullByteCount > 16) {
        final p256VecCount = (fullByteCount + 31) ~/ 32;
        pc.newVec256Array(_p256, p256VecCount, '@p256');

        if (pc.use512BitSimd && fullByteCount > 32) {
          final p512VecCount = (fullByteCount + 63) ~/ 64;
          pc.newVec512Array(_p512, p512VecCount, '@p512');

          _widening256Op = defaultWideningOp;
          _widening512Op = packed ? defaultWideningOp : WideningOp.kUnpack;
        } else {
          _widening256Op = packed ? defaultWideningOp : WideningOp.kUnpack;
          _widening512Op = WideningOp.kNone;
        }
      }
    }
  }

  void _initTargetPixel() {
    List<BaseReg> vArray = [
      for (var i = 0; i < _p128Count; i++) _p128[i]!,
    ];

    if (_pc.isX86Family) {
      if (_p512.size != 0) {
        vArray = [for (var i = 0; i < _p512.size; i++) _p512[i]];
      } else if (_p256.size != 0) {
        vArray = [for (var i = 0; i < _p256.size; i++) _p256[i]];
      }
    }

    switch (_pixel.type) {
      case PixelType.kA8:
        if ((_fetchFlags & PixelFlags.kPA) != 0) {
          _pixel.pa.init(vArray);
          _pc.rename(_pixel.pa, 'pa', prefix: _pixel.name);
        } else {
          _pixel.ua.init(vArray);
          _pc.rename(_pixel.ua, 'ua', prefix: _pixel.name);
        }

      case PixelType.kRGBA32:
        if ((_fetchFlags & PixelFlags.kPC) != 0) {
          _pixel.pc.init(vArray);
          _pc.rename(_pixel.pc, 'pc', prefix: _pixel.name);
        } else {
          _pixel.uc.init(vArray);
          _pc.rename(_pixel.uc, 'uc', prefix: _pixel.name);
        }

      case PixelType.kRGBA64:
        _pixel.uc.init(vArray);
        _pc.rename(_pixel.uc, 'uc', prefix: _pixel.name);

      default:
        throw StateError('not reached');
    }
  }

  void fetchPixel(BaseMem src) {
    final pc = _pc;
    final pixelCount = _pixel.count;
    assert(_pixelIndex < pixelCount);

    final v = _p128[_vecIndex]!;

    var m = src;

    var quantity =
        (_pixelIndex + 2 == pixelCount && _gatherMode == GatherMode.kNeverFull)
            ? 2
            : 1;

    switch (_fetchMode) {
      case FetchMode.kA8FromA8_PA:
      case FetchMode.kA8FromA8_UA:
      case FetchMode.kA8FromRGBA32_PA:
      case FetchMode.kA8FromRGBA32_UA:
      case FetchMode.kRGBA32FromA8_PC:
      case FetchMode.kRGBA32FromA8_UC:
        final fetchPacked = _fetchMode == FetchMode.kA8FromA8_PA ||
            _fetchMode == FetchMode.kA8FromRGBA32_PA ||
            _fetchMode == FetchMode.kRGBA32FromA8_PC ||
            _fetchMode == FetchMode.kRGBA32FromA8_UC;

        final a8FromRgba32 = _fetchMode == FetchMode.kA8FromRGBA32_PA ||
            _fetchMode == FetchMode.kA8FromRGBA32_UA;

        if (pc.isArm64) {
          if (_laneIndex == 0) {
            if (a8FromRgba32 && _fetchInfo.fetchAlphaOffset != 0) {
              pc.vLoadu32(v, m);
              pc.vSrliU32(v, v, 24);
            } else {
              pc.vLoad8(v, m);
            }
          } else {
            var srcLane = 0;
            if (a8FromRgba32 && _fetchInfo.fetchAlphaOffset != 0) {
              pc.vLoadu32(_pTmp[0]!, m);
              srcLane = 3;
            } else {
              pc.vLoad8(_pTmp[0]!, m);
            }

            pc.a64cc.ins(
                A64Vec(v.id, 128)
                    .at(1, fetchPacked ? _laneIndex : _laneIndex * 2),
                A64Vec(_pTmp[0]!.id, 128).at(1, srcLane));
          }
        } else {
          final aAcc = _aAcc!;
          final accByteSize = aAcc.size;

          if (a8FromRgba32) {
            m = m.cloneAdjusted(_fetchInfo.fetchAlphaOffset);
          }

          if (_aAccIndex == 0) {
            pc.loadU8(aAcc, m);
          } else {
            pc.loadMergeU8(aAcc, m);
          }

          pc.ror(aAcc, aAcc, (fetchPacked ? 8 : 16) * quantity);

          final accBytesScale = fetchPacked ? 1 : 2;
          final accBytes = (_aAccIndex + quantity) * accBytesScale;

          _aAccIndex++;

          if (accBytes >= accByteSize || _pixelIndex + quantity >= pixelCount) {
            if (accByteSize == 4) {
              final dstLaneIndex =
                  (fetchPacked ? _laneIndex : _laneIndex * 2) ~/ 4;

              if (dstLaneIndex == 0) {
                pc.sMov(v, aAcc);
              } else if (!pc.hasSse41) {
                if (dstLaneIndex == 1) {
                  pc.sMov(_pTmp[0]!, aAcc);
                  pc.vInterleaveLoU32(v, v, _pTmp[0]!);
                } else if (dstLaneIndex == 2) {
                  pc.sMov(_pTmp[0]!, aAcc);
                } else if (dstLaneIndex == 3) {
                  pc.sMov(_pTmp[1]!, aAcc);
                  pc.vInterleaveLoU32(_pTmp[0]!, _pTmp[0]!, _pTmp[1]!);
                  pc.vInterleaveLoU64(v, v, _pTmp[0]!);
                }
              } else {
                pc.sInsertU32(v, aAcc, dstLaneIndex);
              }
            } else {
              final dstLaneIndex =
                  (fetchPacked ? _laneIndex : _laneIndex * 2) ~/ 8;
              if (dstLaneIndex == 0) {
                pc.sMov(v, aAcc);
              } else if (!pc.hasSse41) {
                pc.sMov(_pTmp[0]!, aAcc);
                pc.vInterleaveLoU64(v, v, _pTmp[0]!);
              } else {
                pc.sInsertU64(v, aAcc, dstLaneIndex);
              }
            }

            _aAccIndex = 0;
          }
        }

      case FetchMode.kRGBA32FromRGBA32_PC:
      case FetchMode.kRGBA32FromRGBA32_UC:
        if (_laneIndex == 0) {
          pc.vLoadu32(v, m);
        } else {
          if (pc.isX86Family && !pc.hasSse41) {
            if (_laneIndex == 1) {
              pc.vLoadu32(_pTmp[0]!, m);
              pc.vInterleaveLoU32(v, v, _pTmp[0]!);
            } else if (_laneIndex == 2) {
              pc.vLoadu32(_pTmp[0]!, m);

              // If quantity == 2 it means we are avoiding the last pixel and
              // the following branch would never get called.
              if (quantity == 2) {
                pc.vInterleaveLoU64(v, v, _pTmp[0]!);
              }
            } else {
              pc.vLoadu32(_pTmp[1]!, m);
              pc.vInterleaveLoU32(_pTmp[0]!, _pTmp[0]!, _pTmp[1]!);
              pc.vInterleaveLoU64(v, v, _pTmp[0]!);
            }
          } else {
            pc.vInsertU32(v, m, _laneIndex);
          }
        }

      case FetchMode.kRGBA64FromRGBA64_PC:
        if (_laneIndex == 0) {
          pc.vLoadu64(v, m);
        } else {
          pc.vInsertU64(v, m, _laneIndex);
        }

      default:
        throw StateError('not reached');
    }

    // NOTE: This is better to be done with a loop as it perfectly emulates
    // the "fetch" of a possible last pixel, which was avoided. Theoretically
    // we could just do `_lane_index += quantity` here, but it could be source
    // of future bugs if more features are added.
    do {
      if (++_laneIndex >= _laneCount) {
        _laneIndex = 0;
        _doneVec(_vecIndex);
        _vecIndex += _vecStep;
      }

      _pixelIndex++;
    } while (--quantity != 0);
  }

  /// `_fetch_all()`.
  void _fetchAll(BaseMem src, int srcShift, IndexExtractor extractor,
      List<int> indexes, InterleaveCallback cb) {
    final pc = _pc;

    // Fetching all pixels assumes no pixels were fetched previously.
    assert(_pixelIndex == 0);

    final pixelCount = _pixel.count;

    final idx0 = pc.newGpz('@idx0');
    final idx1 = pc.newGpz('@idx1');

    final src0 = src.cloneWithIndex(idx0, srcShift);
    final src1 = src.cloneWithIndex(idx1, srcShift);

    switch (pixelCount) {
      case 2:
        extractor.extract(idx0, indexes[0]);
        extractor.extract(idx1, indexes[1]);

        cb(0);
        fetchPixel(src0);

        cb(1);
        fetchPixel(src1);

        cb(0xFF);

      case 4:
        extractor.extract(idx0, indexes[0]);
        extractor.extract(idx1, indexes[1]);

        cb(0);
        fetchPixel(src0);
        extractor.extract(idx0, indexes[2]);

        cb(1);
        fetchPixel(src1);

        if (_gatherMode == GatherMode.kFetchAll) {
          extractor.extract(idx1, indexes[3]);
        }

        cb(2);
        fetchPixel(src0);

        cb(3);
        if (_gatherMode == GatherMode.kFetchAll) fetchPixel(src1);

        cb(0xFF);

      case 8:
      case 16:
        final hasFastInsert32 = pc.isX86Family ? pc.hasSse41 : true;

        if (_fetchMode == FetchMode.kRGBA32FromRGBA32_PC && hasFastInsert32) {
          for (var i = 0; i < pixelCount; i += 8) {
            final v0 = _p128[_vecIndex]!;
            final v1 = _p128[_vecIndex + _vecStep]!;

            extractor.extract(idx0, indexes[i + 0]);
            extractor.extract(idx1, indexes[i + 4]);

            cb(i + 0);
            pc.vLoada32(v0, src0);
            extractor.extract(idx0, indexes[i + 1]);

            cb(i + 1);
            pc.vLoada32(v1, src1);
            extractor.extract(idx1, indexes[i + 5]);

            cb(i + 2);
            pc.vInsertU32(v0, src0, 1);
            extractor.extract(idx0, indexes[i + 2]);

            cb(i + 3);
            pc.vInsertU32(v1, src1, 1);
            extractor.extract(idx1, indexes[i + 6]);

            cb(i + 4);
            pc.vInsertU32(v0, src0, 2);
            extractor.extract(idx0, indexes[i + 3]);

            cb(i + 5);
            pc.vInsertU32(v1, src1, 2);

            if (_gatherMode == GatherMode.kFetchAll) {
              extractor.extract(idx1, indexes[i + 7]);
            }

            cb(i + 6);
            pc.vInsertU32(v0, src0, 3);

            _pixelIndex += 4;
            _doneVec(_vecIndex);
            _vecIndex += _vecStep;

            cb(i + 7);
            if (_gatherMode == GatherMode.kFetchAll) {
              pc.vInsertU32(v1, src1, 3);
            }

            _pixelIndex += 4;
            _doneVec(_vecIndex);
            _vecIndex += _vecStep;
          }
        } else {
          for (var i = 0; i < pixelCount; i += 8) {
            extractor.extract(idx0, indexes[i + 0]);
            extractor.extract(idx1, indexes[i + 1]);

            cb(i + 0);
            fetchPixel(src0);
            extractor.extract(idx0, indexes[i + 2]);

            cb(i + 1);
            fetchPixel(src1);
            extractor.extract(idx1, indexes[i + 3]);

            cb(i + 2);
            fetchPixel(src0);
            extractor.extract(idx0, indexes[i + 4]);

            cb(i + 3);
            fetchPixel(src1);
            extractor.extract(idx1, indexes[i + 5]);

            cb(i + 4);
            fetchPixel(src0);
            extractor.extract(idx0, indexes[i + 6]);

            cb(i + 5);
            fetchPixel(src1);
            if (_gatherMode == GatherMode.kFetchAll) {
              extractor.extract(idx1, indexes[i + 7]);
            }

            cb(i + 6);
            fetchPixel(src0);

            cb(i + 7);
            if (_gatherMode == GatherMode.kFetchAll) fetchPixel(src1);
          }
        }

        cb(0xFF);

      default:
        throw StateError('not reached');
    }
  }

  void _doneVec(int index) {
    final pc = _pc;
    BaseReg p128(int i) => _p128[i]!;

    if (_fetchMode == FetchMode.kRGBA32FromA8_PC) {
      if (_laneCount <= 4) {
        pc.vInterleaveLoU8(p128(index + 0), p128(index + 0), p128(index + 0));
      }

      if (_laneCount <= 8) {
        pc.vInterleaveLoU8(p128(index + 0), p128(index + 0), p128(index + 0));
      }

      if (_vecStep == 2) {
        pc.vInterleaveHiU8(p128(index + 1), p128(index + 0), p128(index + 0));
        pc.vInterleaveLoU8(p128(index + 0), p128(index + 0), p128(index + 0));
      }
    }

    if (_fetchMode == FetchMode.kRGBA32FromA8_UC) {
      if (pc.isX86Family && _widening512Op != WideningOp.kNone) {
        // Keep it AS IS as we are widening 8 packed bytes to 64 unpacked
        // bytes - a single byte to [0A 0A 0A 0A].
        assert(_pixel.count >= 8);
      } else if (pc.isX86Family && _widening256Op != WideningOp.kNone) {
        assert(_pixel.count >= 4);
        assert(_widening256Op == WideningOp.kUnpack2x);

        // [a7 a7 a6 a6 a5 a5 a4 a4 a3 a3 a2 a2 a1 a1 a0 a0]
        pc.vInterleaveLoU8(p128(index + 0), p128(index + 0), p128(index + 0));
        // [a7 a7 a7 a7 a6 a6 a6 a6 a5 a5 a5 a5 a4 a4 a4 a4]
        pc.vInterleaveHiU8(p128(index + 1), p128(index + 0), p128(index + 0));
        // [a3 a3 a3 a3 a2 a2 a2 a2 a1 a1 a1 a1 a0 a0 a0 a0]
        pc.vInterleaveLoU8(p128(index + 0), p128(index + 0), p128(index + 0));
      } else {
        switch (_vecStep) {
          case 1:
            // [?? ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? a1 a1 a0 a0]
            pc.vInterleaveLoU8(
                p128(index + 0), p128(index + 0), p128(index + 0));
            // [?? ?? ?? ?? ?? ?? ?? ?? a1 a1 a1 a1 a0 a0 a0 a0]
            pc.vInterleaveLoU8(
                p128(index + 0), p128(index + 0), p128(index + 0));
            // [00 a1 00 a1 00 a1 00 a1 00 a0 00 a0 00 a0 00 a0]
            pc.vCvtU8LoToU16(p128(index + 0), p128(index + 0));

          case 2:
            // [?? ?? ?? ?? ?? ?? ?? ?? a3 a3 a2 a2 a1 a1 a0 a0]
            pc.vInterleaveLoU8(
                p128(index + 0), p128(index + 0), p128(index + 0));
            // [a3 a3 a3 a3 a2 a2 a2 a2 a1 a1 a1 a1 a0 a0 a0 a0]
            pc.vInterleaveLoU8(
                p128(index + 0), p128(index + 0), p128(index + 0));
            // [00 a3 00 a3 00 a3 00 a3 00 a2 00 a2 00 a2 00 a2]
            pc.vCvtU8HiToU16(p128(index + 1), p128(index + 0));
            // [00 a1 00 a1 00 a1 00 a1 00 a0 00 a0 00 a0 00 a0]
            pc.vCvtU8LoToU16(p128(index + 0), p128(index + 0));

          case 4:
            // [a7 a7 a6 a6 a5 a5 a4 a4 a3 a3 a2 a2 a1 a1 a0 a0]
            pc.vInterleaveLoU8(
                p128(index + 0), p128(index + 0), p128(index + 0));
            // [a7 a7 a7 a7 a6 a6 a6 a6 a5 a5 a5 a5 a4 a4 a4 a4]
            pc.vInterleaveHiU8(
                p128(index + 2), p128(index + 0), p128(index + 0));
            // [a3 a3 a3 a3 a2 a2 a2 a2 a1 a1 a1 a1 a0 a0 a0 a0]
            pc.vInterleaveLoU8(
                p128(index + 0), p128(index + 0), p128(index + 0));
            // [00 a7 00 a7 00 a7 00 a7 00 a6 00 a6 00 a6 00 a6]
            pc.vCvtU8HiToU16(p128(index + 3), p128(index + 2));
            // [00 a5 00 a5 00 a5 00 a5 00 a4 00 a4 00 a4 00 a4]
            pc.vCvtU8LoToU16(p128(index + 2), p128(index + 2));
            // [00 a3 00 a3 00 a3 00 a3 00 a2 00 a2 00 a2 00 a2]
            pc.vCvtU8HiToU16(p128(index + 1), p128(index + 0));
            // [00 a1 00 a1 00 a1 00 a1 00 a0 00 a0 00 a0 00 a0]
            pc.vCvtU8LoToU16(p128(index + 0), p128(index + 0));

          default:
            throw StateError('not reached');
        }
      }
    }

    if (_fetchMode == FetchMode.kRGBA32FromRGBA32_UC) {
      if (_laneCount == 2) {
        pc.vCvtU8LoToU16(p128(index), p128(index));
      }
    }

    if (!pc.isX86Family) return;

    // Firstly, widen to 256-bit wide registers and then decide whether to
    // widen to 512-bit registers. In general both can execute if we want to
    // for example interleave and then unpack. However, if both widening
    // operations are to interleave, then they would not execute both here
    // (as interleave to 512-bit requires 4 128-bit registers).
    final ct = pc.ct;
    var widen512 = false;

    switch (_widening256Op) {
      case WideningOp.kNone:
        break;

      case WideningOp.kInterleave:
        // We can interleave two vectors once we processed them, so check
        // whether the currently processed vector was odd.
        if ((index & 0x1) == 1) {
          final index256 = index ~/ 2;
          final index128a = index - 1;
          final index128b = index;

          pc.vInsertV128(
              _p256[index256], p128(index128a).ymm, p128(index128b), 1);
          widen512 = true;
        }

      case WideningOp.kUnpack:
        pc.vCvtU8LoToU16(_p256[index], p128(index));
      // Only used to unpack to 128-bit vector to 256-bit vector, so keep
      // `widen512` false.

      case WideningOp.kUnpack2x:
        // Only used to unpack to 128-bit vectors to 256-bit vectors, so keep
        // `widen512` false.
        pc.vCvtU8LoToU16(_p256[index + 0], p128(index + 0));
        pc.vCvtU8LoToU16(_p256[index + 1], p128(index + 1));

      case WideningOp.kRepeat:
        if (_widening512Op == WideningOp.kUnpack) {
          pc.vCvtU8ToU32(_p512[index], p128(index));
          pc.vSwizzlevU8(
              _p512[index],
              _p512[index],
              pc.simdConstSimilarTo(
                  ct.swizu8_xxx3xxx2xxx1xxx0_to_z3z3z2z2z1z1z0z0,
                  Bcst.kNA,
                  _p512[index]));
        } else if (_widening512Op == WideningOp.kRepeat) {
          pc.vCvtU8ToU32(_p512[index], p128(index));
          pc.vSwizzlevU8(
              _p512[index],
              _p512[index],
              pc.simdConstSimilarTo(
                  ct.swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000,
                  Bcst.kNA,
                  _p512[index]));
        } else {
          pc.vCvtU8LoToU16(_p256[index], p128(index));
          pc.vMulU16(
              _p256[index],
              _p256[index],
              pc.simdConstSimilarTo(
                  ct.p_0101010101010101, Bcst.k32, _p256[index]));
          widen512 = true;
        }

      case WideningOp.kRepeat8xA8ToRGBA32_UC_AVX512:
        // This case widens 128-bit vector directly to a 512-bit vector, so
        // keep `widen512` as false.
        if (pc.hasAvx512Vbmi) {
          final pred = pc.simdVecConstSimilarTo(
              ct.permu8_a8_to_rgba32_uc, Bcst.kNA_Unique, _p512[index]);
          pc.vPermuteU8(_p512[index], pred, p128(index).zmm);
        } else {
          pc.x86cc.vpmovzxbq(_p512[index], p128(index));
          pc.vSwizzleLoU16x4(_p512[index], _p512[index], swizzle4(0, 0, 0, 0));
          pc.vSwizzleHiU16x4(_p512[index], _p512[index], swizzle4(0, 0, 0, 0));
        }
    }

    // Secondly, widen to 512-bit wide registers.
    //
    // NOTE: Widening to 512-bit registers is there more for testing than
    // practical use, because in general we expect that gathers would be
    // faster than scalar loads in AVX-512 mode. However, since DOWNFALL made
    // gathers pretty slow after a microcode update it's still possible we
    // would hit this path in production.
    if (widen512) {
      switch (_widening512Op) {
        case WideningOp.kNone:
          break;

        case WideningOp.kInterleave:
          if ((index & 0x3) == 3) {
            final index512 = index ~/ 4;
            final index256a = (index ~/ 2) - 1;
            final index256b = index ~/ 2;

            pc.vInsertV256(
                _p512[index512], _p256[index256a].zmm, _p256[index256b], 1);
          }

        case WideningOp.kUnpack:
          if ((index & 0x1) == 1) {
            final index512 = index ~/ 2;
            final index256 = index ~/ 2;
            pc.vCvtU8LoToU16(_p512[index512], _p256[index256]);
          }

        case WideningOp.kRepeat:
          if ((index & 0x1) == 1) {
            final index512 = index ~/ 2;
            final index256 = index;

            pc.vCvtU8LoToU16(_p512[index512], _p256[index256]);
            // NOTE: Upstream uses `_p512[index]` as the "similar to" operand
            // of the constant (all are 512-bit registers).
            pc.vMulU16(
                _p512[index512],
                _p512[index512],
                pc.simdConstSimilarTo(
                    ct.p_0101010101010101, Bcst.k32, _p512[index]));
          }

        default:
          throw StateError('not reached');
      }
    }
  }

  /// Fetches all pixels and allows to interleave the fetch sequence with a
  /// function [interleaveFunc] (`fetch_all()`).
  void fetchAll(BaseMem src, int srcShift, IndexExtractor extractor,
          List<int> indexes, InterleaveCallback interleaveFunc) =>
      _fetchAll(src, srcShift, extractor, indexes, interleaveFunc);

  void end() {}
}

// bl::Pipeline::JIT::FetchUtils - Convert Gathered Pixels
// =======================================================

void _convertGatheredPixels(
    PipeCompiler pc, Pixel p, PixelCount n, int flags, VecArray gPix) {
  if (p.isA8) {
    pc.vSrliU32(gPix, gPix, 24);

    if ((flags & PixelFlags.kPA) != 0) {
      final paVecWidth = pc.vecWidthOfPixels(DataWidth.k8, n);
      final paRegCount = pc.vecCountOf_(DataWidth.k8, n);

      pc.newVecArray(p.pa, paRegCount, paVecWidth, 'pa', prefix: p.name);
      assert(p.pa.size == 1);

      if (pc.isX86Family && pc.hasAvx512) {
        pc.x86cc.vpmovdb(p.pa[0], gPix[0]);
      } else {
        pc.xPacksI16U8(p.pa[0].cloneAs(gPix[0]), gPix[0], gPix[0]);
        pc.xPacksI16U8(p.pa[0], p.pa[0], p.pa[0]);
      }
    } else {
      final uaVecWidth = pc.vecWidthOfPixels(DataWidth.k16, n);
      final uaRegCount = pc.vecCountOf_(DataWidth.k16, n);

      pc.newVecArray(p.ua, uaRegCount, uaVecWidth, 'ua', prefix: p.name);
      assert(p.ua.size == 1);

      if (pc.isX86Family && pc.hasAvx512) {
        pc.x86cc.vpmovdw(p.ua[0], gPix[0]);
      } else {
        pc.xPacksI16U8(p.ua[0].cloneAs(gPix[0]), gPix[0], gPix[0]);
      }
    }
  } else if (p.isRGBA32) {
    p.pc.initFrom(gPix);
    pc.rename(p.pc, 'pc', prefix: p.name);
  } else {
    if (pc.isX86Family && !pc.use256BitSimd && gPix[0].isVec256) {
      final uc1 = pc.newVec128('${p.name}uc1');
      p.uc.init([gPix[0].xmm, uc1]);
      pc.x86cc.vextracti128(uc1, gPix[0], 1);
    } else {
      p.uc.initFrom(gPix);
      pc.rename(p.uc, 'uc', prefix: p.name);
    }
  }
}

// bl::Pipeline::JIT::FetchUtils - Gather Pixels
// =============================================

const List<int> _gatherOddIndexes = [1, 3, 5, 7, 9, 11, 13, 15];
const List<int> _gatherEvenIndexes = [0, 2, 4, 6, 8, 10, 12, 14];
const List<int> _gatherConsecutiveIndexes = [0, 1, 2, 3, 4, 5, 6, 7];

/// `FetchUtils::gather_pixels()` ([cb] is upstream's callback and its
/// `cb_data`, or the `interleave_func` of the template overload).
void gatherPixels(
    PipeCompiler pc,
    Pixel p,
    PixelCount n,
    int flags,
    PixelFetchInfo fInfo,
    BaseMem src,
    BaseReg idx,
    int shift,
    IndexLayout indexLayout,
    GatherMode mode,
    InterleaveCallback cb) {
  var mem = src;

  if (pc.isX86Family) {
    final bpp = fInfo.bpp;

    // Disabled gather means that we would gather to a wider register than
    // enabled by the pipeline.
    final disabledGather = pc.vecWidth == VecWidth.k128 && n * bpp > 16;

    // Forced gather means that we have to use gather because of the width of
    // gathered data.
    final forcedGather = pc.hasAvx512 && n > 8;

    if (!disabledGather &&
        (pc.hasCpuHint(CpuHints.kVecFastGather) || forcedGather)) {
      // NOTE: Gathers are provided by AVX2 and later, thus if we are here it
      // means at least AVX2 is available.
      assert(pc.hasAvx2);

      final cc = pc.x86cc;
      final count = p.count;

      if (bpp == 4) {
        final pixels = VecArray();

        if (n <= 4) {
          pc.newVec128Array(pixels, 1, 'pc', prefix: p.name);
        } else if (n <= 8) {
          pc.newVec256Array(pixels, 1, 'pc', prefix: p.name);
        } else {
          pc.newVec512Array(pixels, 1, 'pc', prefix: p.name);
        }

        var gatherIndex = idx.cloneAs(pixels[0]);

        switch (indexLayout) {
          case IndexLayout.kUInt16:
            gatherIndex = pc.newSimilarReg(pixels[0], 'gather_index');
            cc.vpmovzxwd(gatherIndex, idx.xmm);

          case IndexLayout.kUInt32:
          case IndexLayout.kUInt32Lo16:
            // UInt32Lo16 expects that the high part is zero, so we can treat
            // it as 32-bit index.
            break;

          case IndexLayout.kUInt32Hi16:
            gatherIndex = pc.newSimilarReg(pixels[0], 'gather_index');
            pc.vSrliU32(gatherIndex, idx.cloneAs(gatherIndex), 16);
        }

        mem = mem.cloneWithIndex(gatherIndex, shift);

        pc.vZeroI(pixels[0]);
        if (pc.hasAvx512) {
          final pred = cc.newKw('pred');
          cc.kxnorw(pred, pred, pred);
          cc.k(pred).vpgatherdd(pixels[0], mem);
        } else {
          final pred = pc.newSimilarReg(pixels[0], 'pred');
          pc.vOnesI(pred);
          cc.vpgatherdd(pixels[0], mem, pred);
        }

        for (var i = 0; i < count; i++) {
          cb(i);
        }

        _convertGatheredPixels(pc, p, n, flags, pixels);
        cb(0xFF);
        return;
      }

      if (bpp == 8) {
        final pixels = VecArray();

        if (n <= 4) {
          pc.newVec256Array(pixels, 1, 'pc', prefix: p.name);
        } else if (pc.use512BitSimd) {
          pc.newVec512Array(pixels, n ~/ 8, 'pc', prefix: p.name);
        } else {
          pc.newVec256Array(pixels, 2, 'pc', prefix: p.name);
        }

        var gatherIndex = idx.cloneAs(pixels[0]);

        switch (indexLayout) {
          case IndexLayout.kUInt16:
            gatherIndex = pc.newSimilarReg(pixels[0], 'gather_index');
            cc.vpmovzxwd(gatherIndex, idx.xmm);

          case IndexLayout.kUInt32:
          case IndexLayout.kUInt32Lo16:
            // UInt32Lo16 expects that the high part is zero, so we can treat
            // it as 32-bit index.
            break;

          case IndexLayout.kUInt32Hi16:
            gatherIndex = pc.newSimilarReg(pixels[0], 'gather_index');
            pc.vSrliU32(gatherIndex, idx.cloneAs(gatherIndex), 16);
        }

        if (pc.use512BitSimd && n >= 8) {
          mem = mem.cloneWithIndex(gatherIndex.ymm, shift);
        } else {
          mem = mem.cloneWithIndex(gatherIndex.xmm, shift);
        }

        for (var i = 0; i < pixels.size; i++) {
          if (i == 1) {
            if (pc.use512BitSimd && n == 16) {
              final gi2 = pc.newSimilarReg(gatherIndex, 'gatherIndex2');
              cc.vextracti32x8(gi2.ymm, gatherIndex.zmm, 1);
              mem = mem.cloneWithIndex(gi2.ymm, shift);
            } else {
              final gi2 = pc.newSimilarReg(gatherIndex, 'gatherIndex2');
              cc.vextracti128(gi2.xmm, gatherIndex.ymm, 1);
              mem = mem.cloneWithIndex(gi2.xmm, shift);
            }
          }

          pc.vZeroI(pixels[i]);
          if (pc.hasAvx512) {
            final pred = cc.newKw('pred');
            cc.kxnorw(pred, pred, pred);
            cc.k(pred).vpgatherdq(pixels[i], mem);
          } else {
            final pred = pc.newSimilarReg(pixels[i], 'pred');
            pc.vOnesI(pred);
            cc.vpgatherdq(pixels[i], mem, pred);
          }

          final granularity = pixels[i].size ~/ 8;
          for (var step = 0; step < granularity; step++) {
            cb(i * granularity + step);
          }
        }

        _convertGatheredPixels(pc, p, n, flags, pixels);
        cb(0xFF);
        return;
      }
    }
  }

  var indexType = 0;
  List<int> indexSequence;

  switch (indexLayout) {
    case IndexLayout.kUInt16:
      indexType = IndexExtractor.kTypeUInt16;
      indexSequence = _gatherConsecutiveIndexes;

    case IndexLayout.kUInt32:
      indexType = IndexExtractor.kTypeUInt32;
      indexSequence = _gatherConsecutiveIndexes;

    case IndexLayout.kUInt32Lo16:
      indexType = IndexExtractor.kTypeUInt16;
      indexSequence = _gatherEvenIndexes;

    case IndexLayout.kUInt32Hi16:
      indexType = IndexExtractor.kTypeUInt16;
      indexSequence = _gatherOddIndexes;
  }

  final indexExtractor = IndexExtractor(pc);
  indexExtractor.begin(indexType, idx);

  final fCtx = FetchContext(pc, p, n, flags, fInfo, mode);
  fCtx._fetchAll(src, shift, indexExtractor, indexSequence, cb);
  fCtx.end();
}
