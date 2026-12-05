// Port of blend2d-testing/tests/bl_test_context_utilities.h (namespace
// ContextTests): the enums and options of the rendering context testers,
// the random data generator and ContextTester, which renders a random
// sequence of commands (the scenes of bl_test_context_simple, _jit and
// _mt).
//
// Upstream builds its geometry with calls like
// `BLPoint(next_x_coord_d(), next_y_coord_d())`, whose argument evaluation
// order C++ leaves unspecified; the port evaluates them left to right like
// clang (the compiler upstream's reference data was recorded with). A GCC
// build of upstream can generate different scenes.
//
// C++ destructors are explicit `reset()` / `end()` calls here (the port has
// no destructors, see doc/roteiro_blend2d.md).
library;

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/compop.dart';
import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/fontdata.dart';
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/font.dart';
import 'package:asmjit/src/blend2d/core/format.dart';
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/gradient.dart';
import 'package:asmjit/src/blend2d/core/image.dart';
import 'package:asmjit/src/blend2d/core/path.dart';
import 'package:asmjit/src/blend2d/core/pattern.dart';
import 'package:asmjit/src/blend2d/core/random.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/core/runtime.dart';
import 'package:asmjit/src/blend2d/core/var.dart';
import 'package:asmjit/src/blend2d/support/math.dart';

import 'printf.dart';

/// `CommandId`.
abstract final class CommandId {
  static const int kFillRectI = 0;
  static const int kFillRectD = 1;
  static const int kFillMultipleRects = 2;
  static const int kFillRound = 3;
  static const int kFillTriangle = 4;
  static const int kFillPoly10 = 5;
  static const int kFillPathQuad = 6;
  static const int kFillPathCubic = 7;
  static const int kFillText = 8;
  static const int kStrokeRectI = 9;
  static const int kStrokeRectD = 10;
  static const int kStrokeMultipleRects = 11;
  static const int kStrokeRound = 12;
  static const int kStrokeTriangle = 13;
  static const int kStrokePoly10 = 14;
  static const int kStrokePathQuad = 15;
  static const int kStrokePathCubic = 16;
  static const int kStrokeText = 17;
  static const int kAll = 18;

  static const int kMaxValue = kAll;
  static const int kUnknown = 0xFFFFFFFF;
}

/// `CompOp`.
abstract final class CompOp {
  static const int kSrcOver = BLCompOp.kSrcOver;
  static const int kSrcCopy = BLCompOp.kSrcCopy;

  static const int kRandom = 2;
  static const int kAll = 3;

  static const int kMaxValue = kAll;
  static const int kUnknown = 0xFFFFFFFF;
}

/// `OpacityOp`.
abstract final class OpacityOp {
  static const int kOpaque = 0;
  static const int kSemi = 1;
  static const int kTransparent = 2;

  static const int kRandom = 3;
  static const int kAll = 4;

  static const int kMaxValue = kAll;
  static const int kUnknown = 0xFFFFFFFF;
}

/// `StyleId`.
abstract final class StyleId {
  static const int kSolid = 0;
  static const int kSolidOpaque = 1;
  static const int kGradientLinear = 2;
  static const int kGradientLinearDither = 3;
  static const int kGradientRadial = 4;
  static const int kGradientRadialDither = 5;
  static const int kGradientConic = 6;
  static const int kGradientConicDither = 7;
  static const int kPatternAligned = 8;
  static const int kPatternFx = 9;
  static const int kPatternFy = 10;
  static const int kPatternFxFy = 11;
  static const int kPatternAffineNearest = 12;
  static const int kPatternAffineBilinear = 13;

  static const int kRandom = 14;
  static const int kRandomStable = 15;
  static const int kRandomUnstable = 16;

  static const int kAll = 17;
  static const int kAllStable = 18;
  static const int kAllUnstable = 19;

  static const int kMaxValue = kAllUnstable;
  static const int kUnknown = 0xFFFFFFFF;
}

/// `StyleOp`.
abstract final class StyleOp {
  static const int kExplicit = 0;
  static const int kImplicit = 1;

  static const int kRandom = 2;
  static const int kAll = 3;

  static const int kMaxValue = kAll;
  static const int kUnknown = 0xFFFFFFFF;
}

bool isRandomStyle(int styleId) =>
    styleId >= StyleId.kRandom && styleId <= StyleId.kRandomUnstable;

int maximumPixelDifferenceOf(int styleId) {
  switch (styleId) {
    // These use FMA, thus Portable VS JIT implementation could differ.
    case StyleId.kGradientRadial:
    case StyleId.kGradientRadialDither:
    case StyleId.kGradientConic:
    case StyleId.kGradientConicDither:
    case StyleId.kRandom:
    case StyleId.kRandomUnstable:
      return 2;

    default:
      return 0;
  }
}

/// `StringUtils`.
abstract final class StringUtils {
  static bool strieq(String a, String b) {
    if (a.length != b.length) return false;

    for (int i = 0; i < a.length; i++) {
      int ac = a.codeUnitAt(i);
      int bc = b.codeUnitAt(i);

      if (ac >= 0x61 && ac <= 0x7A) ac -= 0x20;
      if (bc >= 0x61 && bc <= 0x7A) bc -= 0x20;

      if (ac != bc) return false;
    }

    return true;
  }

  static String boolToString(bool value) => value ? 'true' : 'false';

  static String cpuX86FeatureToString(int feature) {
    switch (feature) {
      case BLRuntimeCpuFeatures.kX86Sse2:
        return 'sse2';
      case BLRuntimeCpuFeatures.kX86Sse3:
        return 'sse3';
      case BLRuntimeCpuFeatures.kX86Ssse3:
        return 'ssse3';
      case BLRuntimeCpuFeatures.kX86Sse4_1:
        return 'sse4.1';
      case BLRuntimeCpuFeatures.kX86Sse4_2:
        return 'sse4.2';
      case BLRuntimeCpuFeatures.kX86Avx:
        return 'avx';
      case BLRuntimeCpuFeatures.kX86Avx2:
        return 'avx2';
      case BLRuntimeCpuFeatures.kX86Avx512:
        return 'avx512';

      default:
        return 'unknown';
    }
  }

  static String formatToString(int format) {
    switch (format) {
      case BLFormat.kNone:
        return 'none';
      case BLFormat.kPRGB32:
        return 'prgb32';
      case BLFormat.kXRGB32:
        return 'xrgb32';
      case BLFormat.kA8:
        return 'a8';

      default:
        return 'unknown';
    }
  }

  static String styleIdToString(int styleId) {
    switch (styleId) {
      case StyleId.kSolid:
        return 'solid';
      case StyleId.kSolidOpaque:
        return 'solid-opaque';
      case StyleId.kGradientLinear:
        return 'gradient-linear';
      case StyleId.kGradientLinearDither:
        return 'gradient-linear-dither';
      case StyleId.kGradientRadial:
        return 'gradient-radial';
      case StyleId.kGradientRadialDither:
        return 'gradient-radial-dither';
      case StyleId.kGradientConic:
        return 'gradient-conic';
      case StyleId.kGradientConicDither:
        return 'gradient-conic-dither';
      case StyleId.kPatternAligned:
        return 'pattern-aligned';
      case StyleId.kPatternFx:
        return 'pattern-fx';
      case StyleId.kPatternFy:
        return 'pattern-fy';
      case StyleId.kPatternFxFy:
        return 'pattern-fx-fy';
      case StyleId.kPatternAffineNearest:
        return 'pattern-affine-nearest';
      case StyleId.kPatternAffineBilinear:
        return 'pattern-affine-bilinear';
      case StyleId.kRandom:
        return 'random';
      case StyleId.kRandomStable:
        return 'random-stable';
      case StyleId.kRandomUnstable:
        return 'random-unstable';
      case StyleId.kAll:
        return 'all';
      case StyleId.kAllStable:
        return 'all-stable';
      case StyleId.kAllUnstable:
        return 'all-unstable';

      default:
        return 'unknown';
    }
  }

  static String styleOpToString(int styleOp) {
    switch (styleOp) {
      case StyleOp.kExplicit:
        return 'explicit';
      case StyleOp.kImplicit:
        return 'implicit';
      case StyleOp.kRandom:
        return 'random';

      default:
        return 'unknown';
    }
  }

  static String compOpToString(int compOp) {
    switch (compOp) {
      case CompOp.kSrcOver:
        return 'src-over';
      case CompOp.kSrcCopy:
        return 'src-copy';
      case CompOp.kRandom:
        return 'random';
      case CompOp.kAll:
        return 'all';

      default:
        return 'unknown';
    }
  }

  static String opacityOpToString(int opacity) {
    switch (opacity) {
      case OpacityOp.kOpaque:
        return 'opaque';
      case OpacityOp.kSemi:
        return 'semi';
      case OpacityOp.kTransparent:
        return 'transparent';
      case OpacityOp.kRandom:
        return 'random';
      case OpacityOp.kAll:
        return 'all';

      default:
        return 'unknown';
    }
  }

  static String commandIdToString(int command) {
    switch (command) {
      case CommandId.kFillRectI:
        return 'fill-rect-i';
      case CommandId.kFillRectD:
        return 'fill-rect-d';
      case CommandId.kFillMultipleRects:
        return 'fill-multiple-rects';
      case CommandId.kFillRound:
        return 'fill-round';
      case CommandId.kFillTriangle:
        return 'fill-triangle';
      case CommandId.kFillPoly10:
        return 'fill-poly-10';
      case CommandId.kFillPathQuad:
        return 'fill-path-quad';
      case CommandId.kFillPathCubic:
        return 'fill-path-cubic';
      case CommandId.kFillText:
        return 'fill-text';
      case CommandId.kStrokeRectI:
        return 'stroke-rect-i';
      case CommandId.kStrokeRectD:
        return 'stroke-rect-d';
      case CommandId.kStrokeMultipleRects:
        return 'stroke-multiple-rects';
      case CommandId.kStrokeRound:
        return 'stroke-round';
      case CommandId.kStrokeTriangle:
        return 'stroke-triangle';
      case CommandId.kStrokePoly10:
        return 'stroke-poly-10';
      case CommandId.kStrokePathQuad:
        return 'stroke-path-quad';
      case CommandId.kStrokePathCubic:
        return 'stroke-path-cubic';
      case CommandId.kStrokeText:
        return 'stroke-text';
      case CommandId.kAll:
        return 'all';

      default:
        return 'unknown';
    }
  }

  static int parseFormat(String s) {
    for (int i = 0; i <= BLFormat.kMaxValue; i++) {
      if (strieq(s, formatToString(i))) return i;
    }
    return BLFormat.kNone;
  }

  static int parseStyleId(String s) {
    for (int i = 0; i <= StyleId.kMaxValue; i++) {
      if (strieq(s, styleIdToString(i))) return i;
    }
    return StyleId.kUnknown;
  }

  static int parseStyleOp(String s) {
    for (int i = 0; i <= StyleOp.kMaxValue; i++) {
      if (strieq(s, styleOpToString(i))) return i;
    }
    return StyleOp.kUnknown;
  }

  static int parseCompOp(String s) {
    for (int i = 0; i <= CompOp.kMaxValue; i++) {
      if (strieq(s, compOpToString(i))) return i;
    }
    return CompOp.kUnknown;
  }

  static int parseOpacityOp(String s) {
    for (int i = 0; i <= OpacityOp.kMaxValue; i++) {
      if (strieq(s, opacityOpToString(i))) return i;
    }
    return OpacityOp.kUnknown;
  }

  static int parseCommandId(String s) {
    for (int i = 0; i <= CommandId.kMaxValue; i++) {
      if (strieq(s, commandIdToString(i))) return i;
    }
    return CommandId.kUnknown;
  }
}

/// Where the testers print their reports (`printf()` / `puts()` upstream);
/// tests replace it to capture the output.
void Function(String text) testOutput = _stdoutWrite;

void _stdoutWrite(String text) => _stdout.write(text);

final StringSink _stdout = _StdoutSink();

final class _StdoutSink implements StringSink {
  final StringBuffer _line = StringBuffer();

  @override
  void write(Object? object) {
    final String s = '$object';
    final int nl = s.lastIndexOf('\n');
    if (nl < 0) {
      _line.write(s);
      return;
    }
    _line.write(s.substring(0, nl));
    // ignore: avoid_print
    print(_line.toString());
    _line.clear();
    _line.write(s.substring(nl + 1));
  }

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) => write('$object\n');
}

/// `printf(fmt, ...)`.
void printf(String fmt, [List<Object?> args = const []]) =>
    testOutput(sprintf(fmt, args));

/// `Logger`.
final class Logger {
  static const int kDebug = 0;
  static const int kInfo = 1;
  static const int kSilent = 2;

  int _verbosity;

  Logger(this._verbosity);

  int get verbosity => _verbosity;

  int setVerbosity(int value) {
    final int prev = _verbosity;
    _verbosity = value;
    return prev;
  }

  void print(String fmt, [List<Object?>? args]) {
    if (args == null) {
      // `puts()` appends a new line.
      testOutput('$fmt\n');
    } else {
      printf(fmt, args);
    }
  }

  void debug(String fmt, [List<Object?>? args]) {
    if (_verbosity <= kDebug) print(fmt, args);
  }

  void info(String fmt, [List<Object?>? args]) {
    if (_verbosity <= kInfo) print(fmt, args);
  }
}

/// `TestCases`.
final class TestCases {
  /// List of pixel formats to test.
  final List<int> formatIds = [];

  /// List of commands to test.
  final List<int> commandIds = [];

  /// List of styles test.
  final List<int> styleIds = [];

  /// List of styles operations to test (implicit, explicit, random).
  final List<int> styleOps = [];

  /// List of composition operators to test (or that should be randomized in
  /// random case).
  final List<int> compOps = [];

  /// List of opacity operators to test (or that should be randomized in
  /// random case).
  final List<int> opacityOps = [];
}

/// `TestOptions`.
final class TestOptions {
  int width = 0;
  int height = 0;
  int format = 0;
  int count = 0;
  int threadCount = 0;
  int seed = 0;
  int compOp = CompOp.kSrcOver;
  int opacityOp = OpacityOp.kOpaque;
  int styleId = StyleId.kSolid;
  int styleOp = StyleOp.kRandom;
  int command = CommandId.kAll;
  String? font;
  int fontSize = 0;
  int faceIndex = 0;

  bool quiet = false;
  bool flushSync = false;
  bool storeImages = false;

  TestOptions copy() => TestOptions()
    ..width = width
    ..height = height
    ..format = format
    ..count = count
    ..threadCount = threadCount
    ..seed = seed
    ..compOp = compOp
    ..opacityOp = opacityOp
    ..styleId = styleId
    ..styleOp = styleOp
    ..command = command
    ..font = font
    ..fontSize = fontSize
    ..faceIndex = faceIndex
    ..quiet = quiet
    ..flushSync = flushSync
    ..storeImages = storeImages;
}

/// `RandomDataGenerator`.
final class RandomDataGenerator {
  static const int kModeInBounds = 0;

  final BLRandom _rnd = BLRandom(0x123456789ABCDEF);
  int _mode = kModeInBounds;
  BLBox _bounds = BLBox();
  final BLSize _size = BLSize();

  int get mode => _mode;
  set mode(int mode) => _mode = mode;

  BLBox get bounds => _bounds;
  void setBounds(BLBox bounds) {
    _bounds = bounds;
    _size.reset(_bounds.x1 - _bounds.x0, _bounds.y1 - _bounds.y0);
  }

  BLSize get size => _size;

  void seed(int value) => _rnd.reset(value);

  int nextCompOp() => _rnd.nextUInt32() % CompOp.kRandom;
  int nextPatternExtend() => _rnd.nextUInt32() % (BLExtendMode.kMaxValue + 1);
  int nextGradientExtend() =>
      _rnd.nextUInt32() % (BLExtendMode.kSimpleMaxValue + 1);

  int nextUInt32() => _rnd.nextUInt32();
  int nextUInt64() => _rnd.nextUInt64();
  double nextDouble() => _rnd.nextDouble();

  BLRgba32 nextRgb32() => BLRgba32(_rnd.nextUInt32() | 0xFF000000);
  BLRgba32 nextRgba32() => BLRgba32(_rnd.nextUInt32());

  // `int(double)` truncates toward zero, like `toInt()`.
  int nextXCoordI() => ((_rnd.nextDouble() * _size.w) + _bounds.x0).toInt();
  int nextYCoordI() => ((_rnd.nextDouble() * _size.h) + _bounds.y0).toInt();

  double nextXCoordD() => (_rnd.nextDouble() * _size.w) + _bounds.x0;
  double nextYCoordD() => (_rnd.nextDouble() * _size.h) + _bounds.y0;

  BLPoint nextPointD() => BLPoint(nextXCoordD(), nextYCoordD());
  BLPointI nextPointI() => BLPointI(nextXCoordI(), nextYCoordI());

  BLBox nextBoxD() {
    final double x0 = nextXCoordD();
    final double y0 = nextYCoordD();
    final double x1 = nextXCoordD();
    final double y1 = nextYCoordD();
    return BLBox(blMin(x0, x1), blMin(y0, y1), blMax(x0, x1), blMax(y0, y1));
  }

  BLBoxI nextBoxI() {
    int x0 = nextXCoordI();
    int y0 = nextYCoordI();
    int x1 = nextXCoordI();
    int y1 = nextYCoordI();

    if (x0 > x1) {
      final int t = x0;
      x0 = x1;
      x1 = t;
    }
    if (y0 > y1) {
      final int t = y0;
      y0 = y1;
      y1 = t;
    }

    if (x0 == x1) x1++;
    if (y0 == y1) y1++;

    return BLBoxI(x0, y0, x1, y1);
  }

  BLRectI nextRectI() {
    final BLBoxI box = nextBoxI();
    return BLRectI(box.x0, box.y0, box.x1 - box.x0, box.y1 - box.y0);
  }

  BLRect nextRectD() {
    final BLBox box = nextBoxD();
    return BLRect(box.x0, box.y0, box.x1 - box.x0, box.y1 - box.y0);
  }

  BLTriangle nextTriangle() {
    final double x0 = nextXCoordD();
    final double y0 = nextYCoordD();
    final double x1 = nextXCoordD();
    final double y1 = nextYCoordD();
    final double x2 = nextXCoordD();
    final double y2 = nextYCoordD();
    return BLTriangle(x0, y0, x1, y1, x2, y2);
  }
}

/// `ContextTester::Op`.
enum ContextTesterOp { kFill, kStroke }

/// `ContextTester`.
final class ContextTester {
  static const int kTextureCount = 8;

  final TestCases _testCases;

  final RandomDataGenerator _rnd = RandomDataGenerator();
  final BLRandom _rndSync = BLRandom(0);
  final BLRandom _rndCompOp = BLRandom();
  final BLRandom _rndOpacityOp = BLRandom();
  final BLRandom _rndOpacityValue = BLRandom();
  final BLRandom _rndStyleOp = BLRandom();
  final String _prefix;
  final BLImage _img = BLImage();
  final BLContext _ctx = BLContext();
  int _compOp = 0;
  int _opacityOp = 0;
  int _styleId = 0;
  int _styleOp = 0;
  bool _flushSync = false;

  final List<BLImage> _textures =
      List<BLImage>.generate(kTextureCount, (_) => BLImage());
  final BLFontData _fontData = BLFontData();

  ContextTester(this._testCases, this._prefix);

  BLResult init(int w, int h, int format, BLContextCreateInfo cci) {
    BLResult r = _img.create(w, h, format);
    if (r != BLResultCode.kSuccess) return r;
    r = _ctx.begin(_img, cci);
    if (r != BLResultCode.kSuccess) return r;

    const double oob = 30;

    _rnd.setBounds(BLBox(0.0 - oob, 0.0 - oob, w + oob, h + oob));
    _ctx.clearAll();
    _ctx.setFillStyle(BLRgba32(0xFFFFFFFF));

    for (int i = 0; i < kTextureCount; i++) {
      r = initTexture(i);
      if (r != BLResultCode.kSuccess) return r;
    }

    return BLResultCode.kSuccess;
  }

  BLResult initTexture(int id) {
    const List<int> sizes = [17, 19, 47, 63, 121, 345, 417, 512];

    const List<int> formats = [
      BLFormat.kPRGB32,
      BLFormat.kA8,
      BLFormat.kPRGB32,
      BLFormat.kPRGB32,
      BLFormat.kPRGB32,
      BLFormat.kA8,
      BLFormat.kPRGB32,
      BLFormat.kPRGB32
    ];

    final int size = sizes[id];
    final int format = formats[id];

    BLResult r = _textures[id].create(size, size, format);
    if (r != BLResultCode.kSuccess) return r;

    // Disable JIT here as we may be testing it in the future. If there is
    // a bug in JIT we want to find it by tests, and not to face it here...
    final BLContextCreateInfo cci = BLContextCreateInfo();
    cci.flags = BLContextCreateFlags.kDisableJit;

    final BLContext ctx = BLContext();

    r = ctx.begin(_textures[id], cci);
    if (r != BLResultCode.kSuccess) return r;
    ctx.clearAll();

    final double s = size.toDouble();
    final double half = s * 0.5;

    ctx.fillCircle(BLCircle(half, half, half * 1.00), BLRgba32(0xFFFFFFFF));
    ctx.fillCircle(
        BLCircle(half + half * 0.33, half, half * 0.66), BLRgba32(0xFFFF0000));
    ctx.fillCircle(BLCircle(half, half, half * 0.33), BLRgba32(0xFF0000FF));

    // `~BLContext()`.
    ctx.reset();
    return BLResultCode.kSuccess;
  }

  void seed(int seed) => _rnd.seed(seed);

  void setOptions(int compOp, int opacityOp, int styleId, int styleOp) {
    _compOp = compOp;
    _opacityOp = opacityOp;
    _styleId = styleId;
    _styleOp = styleOp;
  }

  void setFontData(BLFontData fontData) => _fontData.assign(fontData);
  void setFlushSync(bool value) => _flushSync = value;

  String get prefix => _prefix;
  BLImage get image => _img;

  void reset() {
    _ctx.reset();
    _img.reset();
  }

  void started(String testName) {
    _rndSync.reset(0xA29CF911A3B729AF);
    _rndCompOp.reset(0xBF4D32C15432343F);
    _rndOpacityOp.reset(0xFA4DF28C54880133);
    _rndOpacityValue.reset(0xF987FCABB3434DDD);
    _rndStyleOp.reset(0x23BF4E98B4F3AABD);
  }

  void finished(String testName) {
    _ctx.flush(BLContextFlushFlags.kSync);
  }

  void recordIteration(int n) {
    if (_flushSync && _rndSync.nextUInt32() > 0xF0000000) {
      _ctx.flush(BLContextFlushFlags.kSync);
    }
  }

  int nextStyleId() {
    int styleId = _styleId;
    if (isRandomStyle(styleId)) {
      styleId =
          _testCases.styleIds[_rnd.nextUInt32() % _testCases.styleIds.length];
    }
    return styleId;
  }

  int nextStyleOp() {
    if (_styleOp == StyleOp.kRandom) {
      return _testCases
          .styleOps[_rndStyleOp.nextUInt32() % _testCases.styleOps.length];
    } else {
      return _styleOp;
    }
  }

  void setupCommonOptions(BLContext ctx) {
    if (_compOp == CompOp.kRandom) {
      ctx.setCompOp(_testCases
          .compOps[_rndCompOp.nextUInt32() % _testCases.compOps.length]);
    }

    if (_opacityOp == OpacityOp.kRandom || _opacityOp == OpacityOp.kSemi) {
      int op = _opacityOp;
      if (op == OpacityOp.kRandom) {
        op = _testCases.opacityOps[
            _rndOpacityOp.nextUInt32() % _testCases.opacityOps.length];
      }

      double alpha = 0.0;
      switch (op) {
        case OpacityOp.kOpaque:
          alpha = 1.0;
        case OpacityOp.kSemi:
          alpha = _rndOpacityValue.nextDouble();
        case OpacityOp.kTransparent:
          alpha = 0.0;
        default:
          break;
      }

      _ctx.setGlobalAlpha(alpha);
    }
  }

  void setupStyleOptions(BLContext ctx, int styleId) {
    switch (styleId) {
      case StyleId.kGradientLinear:
      case StyleId.kGradientRadial:
      case StyleId.kGradientConic:
        ctx.setGradientQuality(BLGradientQuality.kNearest);

      case StyleId.kGradientLinearDither:
      case StyleId.kGradientRadialDither:
      case StyleId.kGradientConicDither:
        ctx.setGradientQuality(BLGradientQuality.kDither);

      case StyleId.kPatternAligned:
      case StyleId.kPatternAffineNearest:
        ctx.setPatternQuality(BLPatternQuality.kNearest);

      case StyleId.kPatternFx:
      case StyleId.kPatternFy:
      case StyleId.kPatternFxFy:
      case StyleId.kPatternAffineBilinear:
        ctx.setPatternQuality(BLPatternQuality.kBilinear);

      default:
        break;
    }
  }

  BLVar materializeStyle(int styleId) {
    const double kPI = 3.14159265358979323846;

    switch (styleId) {
      case StyleId.kSolidOpaque:
        return BLVar.fromRgba32(_rnd.nextRgb32());

      case StyleId.kGradientLinear:
      case StyleId.kGradientLinearDither:
        final BLPoint pt0 = _rnd.nextPointD();
        final BLPoint pt1 = _rnd.nextPointD();

        final BLGradient gradient = BLGradient.linear(
            BLLinearGradientValues(pt0.x, pt0.y, pt1.x, pt1.y));
        gradient.addStopRgba32(0.0, _rnd.nextRgba32());
        gradient.addStopRgba32(0.5, _rnd.nextRgba32());
        gradient.addStopRgba32(1.0, _rnd.nextRgba32());
        gradient.setExtendMode(_rnd.nextGradientExtend());
        return BLVar.move(gradient);

      case StyleId.kGradientRadial:
      case StyleId.kGradientRadialDither:
        // NOTE: It's tricky with radial gradients as FMA and non-FMA
        // implementations will have a different output. So, we quantize
        // input coordinates to integers to minimize the damage, although we
        // cannot avoid it even in this case.
        final double rad = (_rnd.nextDouble() * 500 + 20).floorToDouble();
        final double dist = (_rnd.nextDouble() * (rad - 10)).floorToDouble();

        final double angle = _rnd.nextDouble() * kPI;
        final double as = blSin(angle);
        final double ac = blCos(angle);

        final BLPoint pt0 = BLPoint.fromPointI(_rnd.nextPointI());
        final BLPoint pt1 = BLPoint((-as * dist).floorToDouble() + pt0.x,
            (ac * dist).floorToDouble() + pt0.y);

        final BLGradient gradient = BLGradient.radial(
            BLRadialGradientValues(pt0.x, pt0.y, pt1.x, pt1.y, rad));
        final BLRgba32 c = _rnd.nextRgba32();
        gradient.addStopRgba32(0.0, c);
        gradient.addStopRgba32(0.5, _rnd.nextRgba32());
        gradient.addStopRgba32(1.0, c);
        gradient.setExtendMode(_rnd.nextGradientExtend());
        return BLVar.move(gradient);

      case StyleId.kGradientConic:
      case StyleId.kGradientConicDither:
        final BLPoint pt0 = BLPoint.fromPointI(_rnd.nextPointI());
        final double angle = _rnd.nextDouble() * kPI;

        final BLGradient gradient =
            BLGradient.conic(BLConicGradientValues(pt0.x, pt0.y, angle));
        gradient.addStopRgba32(0.0, _rnd.nextRgba32());
        gradient.addStopRgba32(0.33, _rnd.nextRgba32());
        gradient.addStopRgba32(0.66, _rnd.nextRgba32());
        gradient.addStopRgba32(1.0, _rnd.nextRgba32());
        return BLVar.move(gradient);

      case StyleId.kPatternAligned:
      case StyleId.kPatternFx:
      case StyleId.kPatternFy:
      case StyleId.kPatternFxFy:
        const double kFracMin = 0.004;
        const double kFracMax = 0.994;

        final int textureId = _rnd.nextUInt32() % kTextureCount;
        final int extendMode = _rnd.nextUInt32() % (BLExtendMode.kMaxValue + 1);

        final BLPattern pattern =
            BLPattern.withImage(_textures[textureId], extendMode: extendMode);
        final double tx =
            (_rnd.nextDouble() * (_rnd.size.w + 200) - 100.0).floorToDouble();
        final double ty =
            (_rnd.nextDouble() * (_rnd.size.h + 200) - 100.0).floorToDouble();
        pattern.translate(tx, ty);

        if (styleId == StyleId.kPatternFx || styleId == StyleId.kPatternFxFy) {
          pattern.translate(
              blClamp(_rnd.nextDouble(), kFracMin, kFracMax), 0.0);
        }

        if (styleId == StyleId.kPatternFy || styleId == StyleId.kPatternFxFy) {
          pattern.translate(
              0.0, blClamp(_rnd.nextDouble(), kFracMin, kFracMax));
        }

        return BLVar.move(pattern);

      case StyleId.kPatternAffineNearest:
      case StyleId.kPatternAffineBilinear:
        final int textureId = _rnd.nextUInt32() % kTextureCount;
        final int extendMode = _rnd.nextUInt32() % (BLExtendMode.kMaxValue + 1);

        final BLPattern pattern = BLPattern.withImage(_textures[textureId]);
        pattern.setExtendMode(extendMode);
        pattern.rotate(_rnd.nextDouble() * (kPI * 2.0));
        final double tx = _rnd.nextDouble() * 300;
        final double ty = _rnd.nextDouble() * 300;
        pattern.translate(tx, ty);
        pattern.scale((_rnd.nextDouble() + 0.2) * 2.4);
        return BLVar.move(pattern);

      case StyleId.kSolid:
      default:
        return BLVar.fromRgba32(_rnd.nextRgba32());
    }
  }

  void clear() => _ctx.clearAll();

  void render(int commandId, int n, TestOptions options) {
    final String testName = StringUtils.commandIdToString(commandId);
    started(testName);

    if (_compOp != CompOp.kRandom) {
      _ctx.setCompOp(_compOp);
    }

    if (_opacityOp != OpacityOp.kRandom) {
      _ctx.setGlobalAlpha(_opacityOp == OpacityOp.kOpaque ? 1.0 : 0.0);
    }

    switch (commandId) {
      case CommandId.kFillRectI:
        renderRectI(ContextTesterOp.kFill, n);
      case CommandId.kFillRectD:
        renderRectD(ContextTesterOp.kFill, n);
      case CommandId.kFillMultipleRects:
        renderMultipleRects(ContextTesterOp.kFill, n);
      case CommandId.kFillRound:
        renderRoundedRect(ContextTesterOp.kFill, n);
      case CommandId.kFillTriangle:
        renderTriangle(ContextTesterOp.kFill, n);
      case CommandId.kFillPoly10:
        renderPoly10(ContextTesterOp.kFill, n);
      case CommandId.kFillPathQuad:
        renderPathQuads(ContextTesterOp.kFill, n);
      case CommandId.kFillPathCubic:
        renderPathCubics(ContextTesterOp.kFill, n);
      case CommandId.kFillText:
        renderText(ContextTesterOp.kFill, n, options.faceIndex,
            options.fontSize.toSigned(32).toDouble());
      case CommandId.kStrokeRectI:
        renderRectI(ContextTesterOp.kStroke, n);
      case CommandId.kStrokeRectD:
        renderRectD(ContextTesterOp.kStroke, n);
      case CommandId.kStrokeMultipleRects:
        renderMultipleRects(ContextTesterOp.kStroke, n);
      case CommandId.kStrokeRound:
        renderRoundedRect(ContextTesterOp.kStroke, n);
      case CommandId.kStrokeTriangle:
        renderTriangle(ContextTesterOp.kStroke, n);
      case CommandId.kStrokePoly10:
        renderPoly10(ContextTesterOp.kStroke, n);
      case CommandId.kStrokePathQuad:
        renderPathQuads(ContextTesterOp.kStroke, n);
      case CommandId.kStrokePathCubic:
        renderPathCubics(ContextTesterOp.kStroke, n);
      case CommandId.kStrokeText:
        renderText(ContextTesterOp.kStroke, n, options.faceIndex,
            options.fontSize.toSigned(32).toDouble());
      default:
        break;
    }

    finished(testName);
  }

  void renderPath(ContextTesterOp op, BLPath path, int styleId) {
    final BLVar style = materializeStyle(styleId);

    if (nextStyleOp() == StyleOp.kExplicit) {
      if (op == ContextTesterOp.kFill) {
        _ctx.fillPath(path, style);
      } else {
        _ctx.strokePath(path, style);
      }
    } else {
      if (op == ContextTesterOp.kFill) {
        _ctx.setFillStyle(style);
        _ctx.fillPath(path);
      } else {
        _ctx.setStrokeStyle(style);
        _ctx.strokePath(path);
      }
    }

    style.reset();
  }

  void renderRectI(ContextTesterOp op, int n) {
    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      final BLRectI rect = _rnd.nextRectI();
      final BLVar style = materializeStyle(styleId);

      if (nextStyleOp() == StyleOp.kExplicit) {
        if (op == ContextTesterOp.kFill) {
          _ctx.fillRect(rect, style);
        } else {
          _ctx.strokeRect(rect, style);
        }
      } else {
        if (op == ContextTesterOp.kFill) {
          _ctx.setFillStyle(style);
          _ctx.fillRect(rect);
        } else {
          _ctx.setStrokeStyle(style);
          _ctx.strokeRect(rect);
        }
      }
      style.reset();
      recordIteration(i);
    }
  }

  void renderRectD(ContextTesterOp op, int n) {
    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      final BLRect rect = _rnd.nextRectD();
      final BLVar style = materializeStyle(styleId);

      if (nextStyleOp() == StyleOp.kExplicit) {
        if (op == ContextTesterOp.kFill) {
          _ctx.fillRect(rect, style);
        } else {
          _ctx.strokeRect(rect, style);
        }
      } else {
        // Upstream passes the style explicitly here too.
        if (op == ContextTesterOp.kFill) {
          _ctx.setFillStyle(style);
          _ctx.fillRect(rect, style);
        } else {
          _ctx.setStrokeStyle(style);
          _ctx.strokeRect(rect, style);
        }
      }

      style.reset();
      recordIteration(i);
    }
  }

  void renderMultipleRects(ContextTesterOp op, int n) {
    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      final BLPath path = BLPath();
      path.addRectD(_rnd.nextRectD());
      path.addRectD(_rnd.nextRectD());

      renderPath(op, path, styleId);
      path.reset();
      recordIteration(i);
    }
  }

  void renderRoundedRect(ContextTesterOp op, int n) {
    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      final BLRect rect = _rnd.nextRectD();
      final BLPoint r = _rnd.nextPointD();

      final BLVar style = materializeStyle(styleId);

      // Upstream passes `rect.w` as the x coordinate.
      final BLRoundRect rr =
          BLRoundRect(rect.w, rect.y, rect.w, rect.h, r.x, r.y);

      if (nextStyleOp() == StyleOp.kExplicit) {
        if (op == ContextTesterOp.kFill) {
          _ctx.fillRoundRect(rr, style);
        } else {
          _ctx.strokeRoundRect(rr, style);
        }
      } else {
        if (op == ContextTesterOp.kFill) {
          _ctx.setFillStyle(style);
          _ctx.fillRoundRect(rr);
        } else {
          _ctx.setStrokeStyle(style);
          _ctx.strokeRoundRect(rr);
        }
      }

      style.reset();
      recordIteration(i);
    }
  }

  void renderTriangle(ContextTesterOp op, int n) {
    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      final BLTriangle t = _rnd.nextTriangle();
      final BLVar style = materializeStyle(styleId);

      if (nextStyleOp() == StyleOp.kExplicit) {
        if (op == ContextTesterOp.kFill) {
          _ctx.fillTriangle(t, style);
        } else {
          _ctx.strokeTriangle(t, style);
        }
      } else {
        if (op == ContextTesterOp.kFill) {
          _ctx.setFillStyle(style);
          _ctx.fillTriangle(t);
        } else {
          _ctx.setStrokeStyle(style);
          _ctx.strokeTriangle(t);
        }
      }

      style.reset();
      recordIteration(i);
    }
  }

  void renderPoly10(ContextTesterOp op, int n) {
    const int kPointCount = 10;
    final List<BLPoint> pt =
        List<BLPoint>.generate(kPointCount, (_) => BLPoint());

    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      for (int j = 0; j < kPointCount; j++) {
        pt[j] = _rnd.nextPointD();
      }

      final BLVar style = materializeStyle(styleId);

      if (nextStyleOp() == StyleOp.kExplicit) {
        if (op == ContextTesterOp.kFill) {
          _ctx.fillPolygon(pt, style);
        } else {
          _ctx.strokePolygon(pt, style);
        }
      } else {
        if (op == ContextTesterOp.kFill) {
          _ctx.setFillStyle(style);
          _ctx.fillPolygon(pt);
        } else {
          _ctx.setStrokeStyle(style);
          _ctx.strokePolygon(pt);
        }
      }
      style.reset();
      recordIteration(i);
    }
  }

  void renderPathQuads(ContextTesterOp op, int n) {
    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      final BLPath path = BLPath();
      final BLPoint p0 = _rnd.nextPointD();
      path.moveTo(p0.x, p0.y);
      final BLPoint p1 = _rnd.nextPointD();
      final BLPoint p2 = _rnd.nextPointD();
      path.quadTo(p1.x, p1.y, p2.x, p2.y);

      renderPath(op, path, styleId);
      path.reset();
      recordIteration(i);
    }
  }

  void renderPathCubics(ContextTesterOp op, int n) {
    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      final BLPath path = BLPath();
      final BLPoint p0 = _rnd.nextPointD();
      path.moveTo(p0.x, p0.y);
      final BLPoint p1 = _rnd.nextPointD();
      final BLPoint p2 = _rnd.nextPointD();
      final BLPoint p3 = _rnd.nextPointD();
      path.cubicTo(p1.x, p1.y, p2.x, p2.y, p3.x, p3.y);

      renderPath(op, path, styleId);
      path.reset();
      recordIteration(i);
    }
  }

  void renderText(ContextTesterOp op, int n, int faceIndex, double fontSize) {
    const String alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz01234567890!@#\$%^&*()_{}:;<>?|';

    for (int i = 0; i < n; i++) {
      final int styleId = nextStyleId();

      setupCommonOptions(_ctx);
      setupStyleOptions(_ctx, styleId);

      final BLFontFace face = BLFontFace();
      face.createFromData(_fontData, faceIndex);

      final BLFont font = BLFont();
      font.createFromFace(face, fontSize);

      // We want to render at least two text runs so there is a chance that
      // text processing and rendering happens in parallel in case the
      // rendering context uses multi-threading.
      final int rnd0 = _rnd.nextUInt32();
      final int rnd1 = _rnd.nextUInt32();

      String chars(int rnd) => String.fromCharCodes([
            for (int k = 0; k < 32; k += 8)
              alphabet.codeUnitAt(((rnd >>> k) & 0xFF) % alphabet.length)
          ]);

      final String str0 = chars(rnd0);
      final String str1 = chars(rnd1);

      final BLPoint pt0 = _rnd.nextPointD();
      final BLPoint pt1 = _rnd.nextPointD();
      final BLVar style = materializeStyle(styleId);

      if (nextStyleOp() == StyleOp.kExplicit) {
        if (op == ContextTesterOp.kFill) {
          _ctx.fillUtf8Text(pt0, font, str0, style);
          _ctx.fillUtf8Text(pt1, font, str1, style);
        } else {
          _ctx.strokeUtf8Text(pt0, font, str0, style);
          _ctx.strokeUtf8Text(pt1, font, str1, style);
        }
      } else {
        if (op == ContextTesterOp.kFill) {
          _ctx.setFillStyle(style);
          _ctx.fillUtf8Text(pt0, font, str0);
          _ctx.fillUtf8Text(pt1, font, str1);
        } else {
          _ctx.setStrokeStyle(style);
          _ctx.strokeUtf8Text(pt0, font, str0);
          _ctx.strokeUtf8Text(pt1, font, str1);
        }
      }

      style.reset();
      font.reset();
      face.reset();
      recordIteration(i);
    }
  }
}
