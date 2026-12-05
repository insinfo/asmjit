// Shared helpers of blend2d_raster_*_test.dart: recomputes the cases of
// test/data/blend2d_raster_{fill,lines,misc}.txt (recorded from upstream
// Blend2D by tool/upstream_blend2d_raster/raster_dump.cpp) with the Dart
// port and formats the results exactly like the dump, so a test compares
// the result part of each line as a string.
//
// Hashes are FNV-1a (64-bit) over 64-bit values; cells are hashed as
// (index, value) pairs of the non-zero cells and bits by their logical
// index (`0x8000000000000000 | index`) - see raster_dump.cpp.
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart' show BLModifyOp;
import 'package:asmjit/src/blend2d/core/geometry.dart';
import 'package:asmjit/src/blend2d/core/matrix.dart';
import 'package:asmjit/src/blend2d/core/path.dart';
import 'package:asmjit/src/blend2d/core/image.dart' show BLImageData;
import 'package:asmjit/src/blend2d/pipeline/pipedefs.dart'
    show ContextData, DispatchData, FetchData, FillData;
import 'package:asmjit/src/blend2d/pipeline/reference/analyticmaskfill.dart';
import 'package:asmjit/src/blend2d/raster/analyticrasterizer.dart';
import 'package:asmjit/src/blend2d/raster/edgestorage.dart';
import 'package:asmjit/src/blend2d/raster/rastercontextops.dart';
import 'package:asmjit/src/blend2d/raster/rendercommandprocsync.dart';
import 'package:asmjit/src/blend2d/support/bitops.dart';

import 'geometry_data.dart';

/// FNV-1a (64-bit) over 64-bit values.
final class Fnv64 {
  int h = 0xcbf29ce484222325;

  @pragma('vm:prefer-inline')
  void mix(int v) {
    h = (h ^ v) * 0x100000001b3;
  }
}

/// Formats a 64-bit value as 16 hex digits.
String hex64(int v) =>
    (v >>> 32).toRadixString(16).padLeft(8, '0') +
    (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');

/// `hash_cells_and_bits()` of raster_dump.cpp: [rows] rows of the bit and
/// cell buffers starting at [bitPtr] / [cellPtr] (strides in bytes).
int hashCellsAndBits(Uint64List bits, int bitPtr, int bitStride,
    Uint32List cells, int cellPtr, int cellStride, int rows) {
  assert(ParametrizedBitOps.privateBitWordOps.isLSB);
  final h = Fnv64();
  final cw = cellStride >> 2;
  for (var y = 0; y < rows; y++) {
    final row = cellPtr + y * cw;
    for (var x = 0; x < cw; x++) {
      final v = cells[row + x];
      if (v != 0) {
        h.mix(y * cw + x);
        h.mix(v);
      }
    }
  }
  final bw = bitStride >> 3;
  final nb = bw * 64;
  for (var y = 0; y < rows; y++) {
    final row = bitPtr + y * bw;
    for (var k = 0; k < bw; k++) {
      var w = bits[row + k];
      // LSB bit order: the logical index of bit `b` is `k * 64 + b`.
      var b = 0;
      while (w != 0) {
        if ((w & 1) != 0) h.mix((1 << 63) | (y * nb + k * 64 + b));
        w >>>= 1;
        b++;
      }
    }
  }
  return h.h;
}

BLMatrix2D _matrix(Tokens t) =>
    BLMatrix2D(t.d(), t.d(), t.d(), t.d(), t.d(), t.d());

/// Reads `<n> <cmds> <vertices>` (raster_dump.cpp `put_cmds()`) into [p].
void readCmds(Tokens t, BLPath p) {
  final n = t.n();
  final cmds = t.s();
  p.clear();
  if (n == 0) return;
  final index = [0];
  p.modifyOp(BLModifyOp.kAssignFit, n, index);
  final impl = p.impl;
  for (var i = 0; i < n; i++) {
    impl.commandData[i] = int.parse(cmds[i], radix: 16);
    impl.vertexData[i * 2] = t.d();
    impl.vertexData[i * 2 + 1] = t.d();
  }
}

/// `zigzag_points()` of raster_dump.cpp.
Float64List zigzagPoints(int w, int h, int n, int seed) {
  final out = Float64List(n * 2);
  var s = seed;
  final rangeX = w * 2 * 16;
  final rangeY = h * 2 * 16;
  for (var i = 0; i < n; i++) {
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    final a = (s >>> 8) % rangeX;
    s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
    final b = (s >>> 8) % rangeY;
    out[i * 2] = a / 16.0 - w * 0.5;
    out[i * 2 + 1] = b / 16.0 - h * 0.5;
  }
  return out;
}

/// The analytic fill used by [runFillCase]: rasterizes the edge storage of
/// [wd] with [fillRule] and calls [fillFunc] for each band (default:
/// `CommandProcSync::fill_analytic()` of the port).
typedef FillAnalyticImpl = void Function(
    WorkData wd, int fillRule, void Function(FillData fd) fillFunc);

void _dartFillAnalytic(
    WorkData wd, int fillRule, void Function(FillData fd) fillFunc) {
  fillAnalytic(
      wd,
      DispatchData()
        ..init((ContextData ctx, FillData fd, FetchData fetch) => fillFunc(fd)),
      255,
      wd.edgeStorage,
      fillRule,
      FetchData());
}

/// Runs a `fill` case (the part of the line before ` = `) and returns the
/// results formatted like raster_dump.cpp (the part after ` = `, without
/// the libm calls).
String runFillCase(String input, {FillAnalyticImpl? fillImpl}) {
  final t = Tokens(input);
  t.expect('F');
  t.n(); // id
  final w = t.n();
  final h = t.n();
  final bh = t.n();
  final blk = t.n();
  final rule = t.n();
  final clip = BLBox(t.d(), t.d(), t.d(), t.d());
  final tolSq = t.d();
  final nops = t.n();

  final wd = WorkData(null, WorkData.kSyncWorkerId, blk);
  wd.initContextData(BLImageData()..size.reset(w, h), BLPointI());
  wd.initBandData(bh, (h + bh - 1) ~/ bh);
  wd.ensureZeroBuffer();

  final eb = wd.edgeBuilder;
  eb.setClipBox(clip);
  eb.setFlattenToleranceSq(tolSq);

  final mask = Uint8List(w * h);
  final maskFill = AnalyticMaskFill(mask, w);

  final out = StringBuffer();
  void put(Object s) {
    if (out.isNotEmpty) out.write(' ');
    out.write(s);
  }

  final calls = <String>[];
  void fillFunc(FillData fd) {
    final hash = hashCellsAndBits(fd.bits, fd.bitTopPtr, fd.bitStride, fd.cells,
        fd.cellTopPtr, fd.cellStride, bh);
    calls.add('${fd.box.x0} ${fd.box.x1} ${fd.box.y0} ${fd.box.y1} '
        '${hex64(hash)}');
    maskFill.fillFunc(fd);
  }

  for (var k = 0; k < nops; k++) {
    final kind = t.s();
    int r;
    switch (kind) {
      case 'P':
        final tt = t.n();
        final m = _matrix(t);
        final n = t.n();
        final pts = Float64List.fromList(t.ds(n * 2));
        r = addFilledPolygonEdges(wd, pts, 0, n, m, tt);
      case 'I':
        final tt = t.n();
        final m = _matrix(t);
        final n = t.n();
        final pts = Int32List(n * 2);
        for (var i = 0; i < n * 2; i++) {
          pts[i] = t.n();
        }
        r = addFilledPolygonEdgesI(wd, pts, 0, n, m, tt);
      case 'Z':
        final tt = t.n();
        final m = _matrix(t);
        final n = t.n();
        final seed = t.n();
        r = addFilledPolygonEdges(wd, zigzagPoints(w, h, n, seed), 0, n, m, tt);
      case 'T':
        final tt = t.n();
        final m = _matrix(t);
        final path = BLPath();
        readCmds(t, path);
        r = addFilledPathEdges(wd, path.view, m, tt);
      case 'S':
        final order = t.n();
        final tt = t.n();
        final m = _matrix(t);
        BLMatrix2D? um;
        BLMatrix2D? mm;
        var mtt = 0;
        if (order != BLStrokeTransformOrder.kAfter) {
          um = _matrix(t);
          mtt = t.n();
          mm = _matrix(t);
        }
        final so = BLStrokeOptions()
          ..startCap = t.n()
          ..endCap = t.n()
          ..join = t.n()
          ..transformOrder = order
          ..width = t.d()
          ..miterLimit = t.d();
        final ao = BLApproximationOptions(
            flattenMode: t.n(),
            offsetMode: t.n(),
            flattenTolerance: t.d(),
            simplifyTolerance: t.d(),
            offsetParameter: t.d());
        final path = BLPath();
        readCmds(t, path);
        r = addStrokedPathEdges(wd, _Accessor(so, ao, m, tt, um, mm, mtt),
            BLPoint(m.m20, m.m21), path);
      default:
        throw FormatException('unknown op $kind');
    }

    put('R${r.toRadixString(16)}');

    // Edge storage.
    final es = wd.edgeStorage;
    final bb = es.boundingBox;
    put(bb.x0);
    put(bb.y0);
    put(bb.x1);
    put(bb.y1);

    final mem = wd.workZone.mem;
    final eh = Fnv64();
    var nEdges = 0, nPts = 0;
    final full = StringBuffer();
    for (var band = 0; band < es.bandCount; band++) {
      for (var e = es.bandEdges[band * 2];
          e != 0;
          e = EdgeVector.next(mem, e)) {
        final count = EdgeVector.count(mem, e);
        final sign = EdgeVector.signBit(mem, e);
        eh.mix(band);
        eh.mix(sign);
        eh.mix(count);
        full.write(' $band:$sign:$count');
        for (var i = 0; i < count; i++) {
          final p = EdgeVector.pointAt(e, i);
          eh.mix(mem[p]);
          eh.mix(mem[p + 1]);
          full.write(':${mem[p]},${mem[p + 1]}');
        }
        nEdges++;
        nPts += count;
      }
    }
    put('E');
    put(nEdges);
    put(nPts);
    put(hex64(eh.h));
    if (nPts <= 48) {
      put('V');
      out.write(full);
      put('v');
    }

    // Fill (`fill_clipped_edges<kSync>()`).
    if (es.isEmpty || bb.y0 >= bb.y1) {
      put('F-');
    } else {
      calls.clear();
      (fillImpl ?? _dartFillAnalytic)(wd, rule, fillFunc);
      put('F');
      put(calls.length);
      for (final c in calls) {
        put(c);
      }
    }
  }

  // Zero buffer left non-zero.
  final requiredWidth = (w + 1 + 4 + 3) & ~3;
  final bitStride = ((requiredWidth ~/ 4 + 63) >> 6) * 8;
  final cellStride = requiredWidth * 4;
  put('Z');
  put(hex64(hashCellsAndBits(
      wd.zeroBits, 0, bitStride, wd.zeroCells, 0, cellStride, bh)));

  // Mask.
  final mh = Fnv64();
  var nz = 0;
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] != 0) {
      mh.mix(i);
      mh.mix(mask[i]);
      nz++;
    }
  }
  put('M');
  put(nz);
  put(hex64(mh.h));
  if (mask.length <= 400) {
    final s = StringBuffer();
    for (final v in mask) {
      s.write(v.toRadixString(16).padLeft(2, '0'));
    }
    put(s);
  }

  return out.toString();
}

/// Runs a `lines` case (the part before ` = `) and returns the results.
String runLinesCase(String input) {
  final t = Tokens(input);
  t.expect('L');
  t.n(); // id
  final w = t.n();
  final h = t.n();
  final bh = t.n();
  final options = t.n();
  final sign = t.n();
  final x0 = t.n(), y0 = t.n(), x1 = t.n(), y1 = t.n();

  const kOptBO = AnalyticRasterizer.kOptionBandOffset;
  const kOptBM = AnalyticRasterizer.kOptionBandingMode;
  const kOptEasy = AnalyticRasterizer.kOptionEasyBitStride;

  final easy = (options & kOptEasy) != 0;
  final requiredWidth = (w + 1 + 4 + 3) & ~3;
  final bitStride = easy ? 8 : ((requiredWidth ~/ 4 + 63) >> 6) * 8;
  final cellStride = requiredWidth * 4;
  final rows = h + 1;

  final bits = Uint64List(rows * bitStride ~/ 8);
  final cells = Uint32List(rows * cellStride ~/ 4);

  final ras = AnalyticRasterizer();
  final banding = (options & kOptBM) != 0;
  var bandY0 = y0 >> 8;
  if (!banding) bandY0 = (options & kOptBO) != 0 ? bandY0 : 0;
  ras.init(
      bits, 0, bitStride, cells, 0, cellStride, bandY0, banding ? bh : rows);
  ras.setSignMaskFromBit(sign);
  if (banding) {
    final e = (y1 - 1) >> 8;
    ras.bandEnd = bandY0 + bh - 1 < e ? bandY0 + bh - 1 : e;
  }

  final out = StringBuffer();
  final prepared = ras.prepare(x0, y0, x1, y1);
  out.write(prepared ? '1' : '0');
  if (prepared) {
    final hs = Fnv64();
    var bands = 0;
    for (;;) {
      final done = ras.rasterize(options);
      bands++;
      var row0 = 0;
      var nrows = rows;
      if (banding) {
        row0 = (options & kOptBO) != 0 ? 0 : ras.bandOffset;
        nrows = bh < rows - row0 ? bh : rows - row0;
      }
      final bitRow = row0 * (bitStride >> 3);
      final cellRow = row0 * (cellStride >> 2);
      hs.mix(done ? 1 : 0);
      for (final v in [
        ras.ex0, ras.ey0, ras.ex1, ras.ey1, ras.fx0, ras.fy0, ras.fx1, //
        ras.fy1, ras.xErr, ras.yErr, ras.xDlt, ras.yDlt, ras.xRem, //
        ras.yRem, ras.xLift, ras.yLift, ras.dx, ras.dy, ras.savedFy1, //
        ras.flags, ras.cellMinX, ras.cellMaxX
      ]) {
        hs.mix(v);
      }
      hs.mix(hashCellsAndBits(
          bits, bitRow, bitStride, cells, cellRow, cellStride, nrows));
      bits.fillRange(bitRow, bitRow + nrows * (bitStride >> 3), 0);
      cells.fillRange(cellRow, cellRow + nrows * (cellStride >> 2), 0);
      if (done || !banding) break;

      final bandY1 = ras.bandOffset + bh;
      ras.bandOffset = bandY1;
      final e = (y1 - 1) >> 8;
      ras.bandEnd = bandY1 + bh - 1 < e ? bandY1 + bh - 1 : e;
      ras.resetBounds();
    }
    out.write(' $bands ${hex64(hs.h)}');
  }
  return out.toString();
}

/// Splits a data line into the input (before ` = `) and the expected
/// results (between ` = ` and the libm calls).
(String, String) splitCase(String line) {
  final k = line.indexOf(' = ');
  final rest = casePart(line.substring(k + 3));
  return (line.substring(0, k), rest);
}

/// The first difference between two result strings (token-wise).
String describeDiff(String got, String expected) {
  final a = got.split(' '), b = expected.split(' ');
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) {
      final from = i < 6 ? 0 : i - 6;
      return 'token $i: got "${a[i]}", expected "${b[i]}"\n'
          '  got:      ${a.sublist(from, (i + 6).clamp(0, a.length)).join(' ')}\n'
          '  expected: ${b.sublist(from, (i + 6).clamp(0, b.length)).join(' ')}';
    }
  }
  return 'length ${a.length} != ${b.length}';
}

/// The [StateAccessor] of a stroke case: [finalTransform] and
/// [metaTransform] are the fixed transforms including the origin (upstream's
/// raster_dump passes them as `final_transform_fixed(origin_fixed)` and
/// `meta_transform_fixed(origin_fixed)`).
final class _Accessor implements StateAccessor {
  @override
  final BLStrokeOptions strokeOptions;
  @override
  final BLApproximationOptions approximationOptions;
  final BLMatrix2D finalTransform;
  @override
  final int finalTransformFixedType;
  final BLMatrix2D? user;
  final BLMatrix2D? meta;
  @override
  final int metaTransformFixedType;

  _Accessor(
      this.strokeOptions,
      this.approximationOptions,
      this.finalTransform,
      this.finalTransformFixedType,
      this.user,
      this.meta,
      this.metaTransformFixedType);

  @override
  BLMatrix2D userTransform() => user!;

  @override
  BLMatrix2D finalTransformFixed(BLPoint originFixed) => finalTransform;

  @override
  BLMatrix2D metaTransformFixed(BLPoint originFixed) => meta!;
}
