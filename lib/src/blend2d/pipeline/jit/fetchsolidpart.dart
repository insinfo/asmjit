// Port of blend2d/pipeline/jit/fetchsolidpart_p.h and fetchsolidpart.cpp.

part of 'jit.dart';

/// Pipeline solid-fetch part (`FetchSolidPart`).
class FetchSolidPart extends FetchPart {
  /// Pointer to the fetch data (`_fetch_data`).
  BaseReg? _fetchData;

  /// Source pixel, expanded to the whole register if necessary.
  final Pixel _pixel = Pixel.named('solid');

  FetchSolidPart(PipeCompiler pc, int format)
      : super(pc, FetchType.kSolid, format) {
    // Advancing has no cost.
    _partFlags |= PipePartFlags.kAdvanceXIsSimple;
    // Solid fetcher doesn't access memory, so masked access is always
    // available.
    _partFlags |= PipePartFlags.kMaskedAccess;

    _maxPixels = FetchPart.kUnlimitedMaxPixels;
    _maxVecWidthSupported = pc.kMaxPlatformWidth;
    _pixel.setCount(1);
  }

  // Prepare
  // -------

  @override
  void preparePart() {}

  // Init & Fini
  // -----------

  @override
  void _initPart(PipeFunction fn, BaseReg? x, BaseReg? y) {
    _fetchData = fn.fetchData;

    if (_pixel.type != _pixelType) {
      _pixel.setType(_pixelType);
    } else {
      // The type should never change after it's been assigned.
      assert(_pixel.type == _pixelType);
    }
  }

  @override
  void _finiPart() {}

  // InitSolidFlags
  // --------------

  /// Injects code at the beginning of the pipeline that is required to
  /// prepare the requested variables that will be used by a special compositor
  /// that can composite the destination with solid pixels. Multiple calls to
  /// `initSolidFlags()` are allowed and this feature is used to setup
  /// variables required by various parts of the pipeline.
  void initSolidFlags(int flags) {
    scopedInject(cc, () => _globalHook, (n) => _globalHook = n, () {
      final s = _pixel;

      switch (s.type) {
        case PixelType.kA8:
          if ((flags & (PixelFlags.kSA | PixelFlags.kPA_PI_UA_UI)) != 0 &&
              s.sa == null) {
            s.sa = pc.newGp32('solid.sa');
            pc.loadU8(s.sa!, memPtr(_fetchData!, 3));
          }

          if ((flags & PixelFlags.kPA_PI_UA_UI) != 0 && s.ua.isEmpty) {
            s.ua.init([pc.newVec('solid.ua')]);
            pc.vBroadcastU16z(s.ua[0], s.sa!);
          }

        case PixelType.kRGBA32:
          if ((flags & (PixelFlags.kPC_UC | PixelFlags.kPA_PI_UA_UI)) != 0 &&
              s.pc.isEmpty) {
            s.pc.init([pc.newVec('solid.pc')]);
            pc.vBroadcastU32(s.pc[0], memPtr(_fetchData!));
          }

        default:
          throw StateError('not reached');
      }

      satisfySolidPixels(pc, s, flags);
    });
  }

  // Fetch
  // -----

  @override
  void fetch(Pixel p, PixelCount n, int flags, PixelPredicate predicate) {
    assert(_pixel.type == p.type);

    p.setCount(n);
    final s = _pixel;

    switch (p.type) {
      case PixelType.kA8:
        if (n == 1) {
          if ((flags & PixelFlags.kSA) != 0) {
            initSolidFlags(PixelFlags.kSA);

            if ((flags & PixelFlags.kImmutable) != 0) {
              if ((flags & PixelFlags.kSA) != 0) {
                p.sa = s.sa;
              }
            } else {
              if ((flags & PixelFlags.kSA) != 0) {
                p.sa = pc.newGp32('${p.name}sa');
                pc.mov(p.sa!, s.sa!);
              }
            }
          }
        } else {
          initSolidFlags(
              flags & (PixelFlags.kPA | PixelFlags.kUA | PixelFlags.kUI));

          final paVecWidth = pc.vecWidthOfPixels(DataWidth.k8, n);
          final uaVecWidth = pc.vecWidthOfPixels(DataWidth.k16, n);

          final paCount = pc.vecCountOf_(DataWidth.k8, n);
          final uaCount = pc.vecCountOf_(DataWidth.k16, n);

          if ((flags & PixelFlags.kImmutable) != 0) {
            if ((flags & PixelFlags.kPA) != 0) {
              p.pa.initFrom(s.pa.cloneAs(paVecWidth));
            }
            if ((flags & PixelFlags.kUA) != 0) {
              p.ua.initFrom(s.ua.cloneAs(uaVecWidth));
            }
            if ((flags & PixelFlags.kUI) != 0) {
              p.ui.initFrom(s.ui.cloneAs(uaVecWidth));
            }
          } else {
            if ((flags & PixelFlags.kPA) != 0) {
              pc.newVecArray(p.pa, paCount, paVecWidth, 'pa', prefix: p.name);
              pc.vMov(p.pa, s.pa[0].cloneAs(p.pa[0]));
            }

            if ((flags & PixelFlags.kUA) != 0) {
              pc.newVecArray(p.ua, uaCount, uaVecWidth, 'ua', prefix: p.name);
              pc.vMov(p.ua, s.ua[0].cloneAs(p.ua[0]));
            }

            if ((flags & PixelFlags.kUI) != 0) {
              pc.newVecArray(p.ui, uaCount, uaVecWidth, 'ui', prefix: p.name);
              pc.vMov(p.ui, s.ui[0].cloneAs(p.ui[0]));
            }
          }
        }

      case PixelType.kRGBA32:
        initSolidFlags(flags & (PixelFlags.kPC_UC | PixelFlags.kPA_PI_UA_UI));

        final pcWidth = pc.vecWidthOfPixels(DataWidth.k32, n);
        final ucWidth = pc.vecWidthOfPixels(DataWidth.k64, n);

        final pcCount = pc.vecCountOf_(DataWidth.k32, n);
        final ucCount = pc.vecCountOf_(DataWidth.k64, n);

        if ((flags & PixelFlags.kImmutable) != 0) {
          if ((flags & PixelFlags.kPC) != 0) {
            p.pc.initFrom(s.pc.cloneAs(pcWidth));
          }
          if ((flags & PixelFlags.kUC) != 0) {
            p.uc.initFrom(s.uc.cloneAs(ucWidth));
          }
          if ((flags & PixelFlags.kUA) != 0) {
            p.ua.initFrom(s.ua.cloneAs(ucWidth));
          }
          if ((flags & PixelFlags.kUI) != 0) {
            p.ui.initFrom(s.ui.cloneAs(ucWidth));
          }
        } else {
          if ((flags & PixelFlags.kPC) != 0) {
            pc.newVecArray(p.pc, pcCount, pcWidth, 'pc', prefix: p.name);
            pc.vMov(p.pc, s.pc[0].cloneAs(p.pc[0]));
          }

          if ((flags & PixelFlags.kUC) != 0) {
            pc.newVecArray(p.uc, ucCount, ucWidth, 'uc', prefix: p.name);
            pc.vMov(p.uc, s.uc[0].cloneAs(p.uc[0]));
          }

          if ((flags & PixelFlags.kUA) != 0) {
            pc.newVecArray(p.ua, ucCount, ucWidth, 'ua', prefix: p.name);
            pc.vMov(p.ua, s.ua[0].cloneAs(p.ua[0]));
          }

          if ((flags & PixelFlags.kUI) != 0) {
            pc.newVecArray(p.ui, ucCount, ucWidth, 'ui', prefix: p.name);
            pc.vMov(p.ui, s.ui[0].cloneAs(p.ui[0]));
          }
        }

      default:
        throw StateError('not reached');
    }

    satisfyPixels(pc, p, flags);
  }
}
