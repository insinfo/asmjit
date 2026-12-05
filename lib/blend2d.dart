/// Blend2D: port of the Blend2D 2D vector graphics engine
/// (referencias/blend2d-master) to Dart. See doc/roteiro_blend2d.md.
library;

export 'src/blend2d/core/geometry.dart';
export 'src/blend2d/core/matrix.dart'
    show
        BLMatrix2D,
        BLTransformType,
        BLTransformOp,
        blMatrix2DSetIdentity,
        blMatrix2DSetTranslation,
        blMatrix2DSetScaling,
        blMatrix2DSetSkewing,
        blMatrix2DSetRotation,
        blMatrix2DGetType,
        blMatrix2DApplyOp,
        blMatrix2DInvert,
        blMatrix2DMapPointDArray,
        blMatrix2DMapPointDArrayPoints;
export 'src/blend2d/core/path.dart'
    show
        BLPathCmd,
        BLPathFlags,
        BLPathReverseMode,
        BLStrokeJoin,
        BLStrokeCapPosition,
        BLStrokeCap,
        BLStrokeTransformOrder,
        BLFlattenMode,
        BLOffsetMode,
        BLApproximationOptions,
        blDefaultApproximationOptions,
        BLStrokeOptions,
        BLPathView,
        BLPathStrokeSinkFunc,
        BLPath,
        blPathStrokeToSink;
export 'src/blend2d/core/api.dart';
export 'src/blend2d/core/array.dart' hide ArrayInternal;
export 'src/blend2d/core/bitarray.dart' hide bitArrayOps;
export 'src/blend2d/core/bitset.dart' hide BitSetInternal, bitSetOps;
export 'src/blend2d/core/compop.dart' show BLCompOp;
export 'src/blend2d/core/context.dart'
    hide BLContextVirt, BLContextImpl, ContextInternal, blContextRtInit;
export 'src/blend2d/core/format.dart' hide FormatInternal;
export 'src/blend2d/core/filesystem.dart'
    show
        BLFileReadFlags,
        BLFileSystem,
        BLFileBytesWritten,
        blFileSystemReadFile,
        blFileSystemWriteFile;
export 'src/blend2d/core/image.dart' hide ImageInternal;
export 'src/blend2d/core/imagecodec.dart'
    hide blImageCodecRtInit, blRegisterBuiltInCodecs;
export 'src/blend2d/core/imagedecoder.dart'
    hide blImageDecoderRtInit, blImageInfoCopy;
export 'src/blend2d/core/imageencoder.dart' hide blImageEncoderRtInit;
export 'src/blend2d/core/object.dart';
export 'src/blend2d/core/pixelconverter.dart'
    show
        BLPixelConverter,
        BLPixelConverterCore,
        BLPixelConverterCreateFlags,
        BLPixelConverterFunc,
        BLPixelConverterOptions,
        blPixelConverterAssign,
        blPixelConverterConvert,
        blPixelConverterCreate,
        blPixelConverterDestroy,
        blPixelConverterInit,
        blPixelConverterInitWeak,
        blPixelConverterReset;
export 'src/blend2d/core/random.dart' hide RandomInternal;
export 'src/blend2d/core/result.dart';
export 'src/blend2d/core/rgba.dart';
export 'src/blend2d/core/runtime.dart';
export 'src/blend2d/core/string.dart' hide StringInternal;
export 'src/blend2d/core/var.dart';
export 'src/blend2d/core/font.dart'
    show BLFont, BLFontPrivateImpl, BLPathSinkFunc;
export 'src/blend2d/core/fontdata.dart'
    show BLFontData, BLFontDataFlags, BLFontTable;
export 'src/blend2d/core/fontdefs.dart';
export 'src/blend2d/core/fontface.dart'
    show
        BLFontFace,
        BLFontFaceDiagFlags,
        BLFontFaceFlags,
        BLFontFaceInfo,
        BLFontOutlineType;
export 'src/blend2d/core/fontfeaturesettings.dart'
    show
        BLFontFeatureItem,
        BLFontFeatureSettings,
        BLFontFeatureSettingsView,
        blFontFeatureInvalidValue;
export 'src/blend2d/core/fontmanager.dart'
    show BLFontManager, BLFontQueryProperties;
export 'src/blend2d/core/fontvariationsettings.dart'
    show
        BLFontVariationItem,
        BLFontVariationSettings,
        BLFontVariationSettingsView;
export 'src/blend2d/core/glyphbuffer.dart'
    show BLDebugMessageSinkFunc, BLGlyphBuffer;
export 'src/blend2d/core/glyphrun.dart';
export 'src/blend2d/core/gradient.dart'
    show
        BLGradient,
        BLGradientType,
        BLGradientValue,
        BLGradientQuality,
        BLGradientStop,
        BLLinearGradientValues,
        BLRadialGradientValues,
        BLConicGradientValues;
export 'src/blend2d/core/pattern.dart' show BLPattern, BLPatternQuality;
