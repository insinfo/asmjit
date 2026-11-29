// Port of blend2d/opentype/otglyf_p.h and otglyf.cpp (TrueType 'glyf' and
// 'loca' tables).
//
// Only upstream's scalar `get_glyph_outlines()` is ported; the SIMD
// variants (otglyf_asimd/avx2/sse4_2, otglyfsimdimpl_p.h) are faster
// implementations of the same decoder.

import 'dart:typed_data';

import '../core/api.dart';
import '../core/fontface.dart';
import '../core/geometry.dart';
import '../core/matrix.dart';
import '../core/path.dart';
import '../core/result.dart';
import '../support/math.dart';
import '../support/scopedbuffer.dart';
import 'otdefs.dart';
import 'otface.dart';

// bl::OpenType - LocaTable & GlyfTable
// ====================================

/// `LocaTable`.
abstract final class LocaTable {
  // Minimum size would be 2 records (4 bytes) if the font has only 1 glyph
  // and uses 16-bit LOCA.
  static const int kBaseSize = 4;
}

/// `GlyfTable`.
abstract final class GlyfTable {
  static const int kBaseSize = 10;

  /// `sizeof(GlyphData)` (number_of_contours, x_min, y_min, x_max, y_max).
  static const int kGlyphDataSize = 10;

  /// `GlyphData` field offsets.
  static const int kNumberOfContours = 0;
  static const int kXMin = 2;
  static const int kYMin = 4;
  static const int kXMax = 6;
  static const int kYMax = 8;
}

/// `GlyfTable::Simple::Flags`.
abstract final class GlyfSimpleFlags {
  static const int kOnCurvePoint = 0x01;
  static const int kXIsByte = 0x02;
  static const int kYIsByte = 0x04;
  static const int kRepeatFlag = 0x08;
  static const int kXIsSameOrXByteIsPositive = 0x10;
  static const int kYIsSameOrYByteIsPositive = 0x20;

  // We internally only use flags within this mask.
  static const int kImportantFlagsMask = 0x3F;
}

/// `GlyfTable::Compound::Flags`.
abstract final class GlyfCompoundFlags {
  static const int kArgsAreWords = 0x0001;
  static const int kArgsAreXYValues = 0x0002;
  static const int kRoundXYToGrid = 0x0004;
  static const int kWeHaveScale = 0x0008;
  static const int kMoreComponents = 0x0020;
  static const int kWeHaveScaleXY = 0x0040;
  static const int kWeHave2x2 = 0x0080;
  static const int kWeHaveInstructions = 0x0100;
  static const int kUseMyMetrics = 0x0200;
  static const int kOverlappedCompound = 0x0400;
  static const int kScaledComponentOffset = 0x0800;
  static const int kUnscaledComponentOffset = 0x1000;
  static const int kAnyCompoundScale =
      kWeHaveScale | kWeHaveScaleXY | kWeHave2x2;
  static const int kAnyCompoundOffset =
      kScaledComponentOffset | kUnscaledComponentOffset;
}

/// `GlyfData`.
final class GlyfData {
  /// Content of 'glyf' table.
  final RawTable glyfTable = RawTable();

  /// Content of 'loca' table.
  final RawTable locaTable = RawTable();
}

/// `CompoundEntry::kMaxLevel`.
const int _kCompoundMaxLevel = 16;

// bl::OpenType::GlyfImpl - FlagToSizeTable
// ========================================

/// `FlagToSizeGen::value(i)`.
int _flagToSize(int i) {
  final int x = (i & (GlyfSimpleFlags.kXIsByte >> 1)) != 0
      ? 1
      : (i & (GlyfSimpleFlags.kXIsSameOrXByteIsPositive >> 1)) != 0
          ? 0
          : 2;
  final int y = (i & (GlyfSimpleFlags.kYIsByte >> 1)) != 0
      ? 1
      : (i & (GlyfSimpleFlags.kYIsSameOrYByteIsPositive >> 1)) != 0
          ? 0
          : 2;
  return (x << 0) | (y << 16);
}

/// `vertex_size_table` - the number of bytes vertex data consumes per each
/// flag (`(Y << 16) | X`, indexed by `flag >> 1`). It's used to calculate
/// the size of X and Y arrays of all contours a simple glyph is composed of
/// to speed up decoding.
final Uint32List vertexSizeTable = Uint32List.fromList(List<int>.generate(
    (GlyfSimpleFlags.kImportantFlagsMask + 1) >> 1, _flagToSize));

// bl::OpenType::GlyfImpl - GetGlyphBounds
// =======================================

BLResult _getGlyphBounds(BLFontFacePrivateImpl faceImpl, Uint32List glyphData,
    int glyphIndex, int glyphAdvance, List<BLBoxI> boxes, int count) {
  BLResult result = BLResultCode.kSuccess;

  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;
  final RawTable glyfTable = otFaceImpl.glyf.glyfTable;
  final RawTable locaTable = otFaceImpl.glyf.locaTable;
  final int locaOffsetSize = otFaceImpl.locaOffsetSize;

  final Uint8List glyfData = glyfTable.data;
  final Uint8List locaData = locaTable.data;
  final int glyfBase = glyfTable.offset;
  final int locaBase = locaTable.offset;
  final int glyfSize = glyfTable.size;
  final int locaSize = locaTable.size;

  int g = glyphIndex;
  for (int i = 0; i < count; i++) {
    final int glyphId = glyphData[g] & 0xFFFF;
    g += glyphAdvance;

    int offset;
    int endOff;
    bool valid = false;

    // NOTE: Maximum glyph_id is 65535, so we are always safe here regarding
    // multiplying the `glyph_id` by 2 or 4 to calculate the correct index.
    if (locaOffsetSize == 2) {
      final int index = glyphId * 2;
      if (index + 2 * 2 <= locaSize) {
        offset = rdU16(locaData, locaBase + index + 0) * 2;
        endOff = rdU16(locaData, locaBase + index + 2) * 2;
        valid = true;
      } else {
        offset = 0;
        endOff = 0;
      }
    } else {
      final int index = glyphId * 4;
      if (index + 4 * 2 <= locaSize) {
        offset = rdU32(locaData, locaBase + index + 0);
        endOff = rdU32(locaData, locaBase + index + 4);
        valid = true;
      } else {
        offset = 0;
        endOff = 0;
      }
    }

    if (valid && endOff <= glyfSize) {
      if (offset < endOff) {
        final int remainingSize = endOff - offset;
        if (remainingSize >= GlyfTable.kGlyphDataSize) {
          final int p = glyfBase + offset;
          final int xMin = rdI16(glyfData, p + GlyfTable.kXMin);
          final int xMax = rdI16(glyfData, p + GlyfTable.kXMax);

          // Y coordinates in fonts are bottom to top, we convert them to
          // top-to-bottom.
          final int yMin = -rdI16(glyfData, p + GlyfTable.kYMax);
          final int yMax = -rdI16(glyfData, p + GlyfTable.kYMin);

          boxes[i].reset(xMin, yMin, xMax, yMax);
          continue;
        }
      } else {
        // Blank glyph data (all zeros).
        boxes[i].reset(0, 0, 0, 0);
        continue;
      }
    }

    // Invalid data or the glyph is not defined. In either case we just zero
    // the box.
    boxes[i].reset(0, 0, 0, 0);
    result = BLResultCode.kErrorInvalidData;
  }

  return result;
}

// bl::OpenType::GlyfImpl - GetGlyphOutlines
// =========================================

// Scratch data of `get_glyph_outlines()` (upstream keeps it on the stack;
// the function is not reentrant and never calls back).

/// `CompoundEntry::gPtr` (absolute offsets into the font data).
final Int64List _compoundGPtr = Int64List(_kCompoundMaxLevel);

/// `CompoundEntry::remaining_size`.
final Int64List _compoundRemainingSize = Int64List(_kCompoundMaxLevel);

/// `CompoundEntry::compound_flags`.
final Int32List _compoundFlags = Int32List(_kCompoundMaxLevel);

/// `CompoundEntry::transform`.
final List<BLMatrix2D> _compoundTransform =
    List<BLMatrix2D>.generate(_kCompoundMaxLevel, (_) => BLMatrix2D());

final PathAppender _appender = PathAppender();

/// `SIZE_MAX` as used by `off_curve_start`.
const int _kNoOffCurveStart = -1;

BLResult _getGlyphOutlines(
    BLFontFacePrivateImpl faceImpl,
    int glyphId,
    BLMatrix2D userTransform,
    BLPath out,
    List<int> contourCountOut,
    ScopedBuffer tmpBuffer) {
  final OTFaceImpl otFaceImpl = faceImpl as OTFaceImpl;

  if (glyphId >= otFaceImpl.faceInfo.glyphCount) {
    return blMakeError(BLResultCode.kErrorInvalidGlyph);
  }

  final RawTable glyfTable = otFaceImpl.glyf.glyfTable;
  final RawTable locaTable = otFaceImpl.glyf.locaTable;
  final int locaOffsetSize = otFaceImpl.locaOffsetSize;

  final Uint8List glyfData = glyfTable.data;
  final Uint8List locaData = locaTable.data;
  final int glyfBase = glyfTable.offset;
  final int locaBase = locaTable.offset;
  final int glyfSize = glyfTable.size;
  final int locaSize = locaTable.size;

  final Int64List compoundGPtr = _compoundGPtr;
  final Int64List compoundRemainingSize = _compoundRemainingSize;
  final Int32List compoundFlags = _compoundFlags;
  final List<BLMatrix2D> compoundTransform = _compoundTransform;

  int gPtr = 0;
  int remainingSize = 0;
  int compoundLevel = 0;

  // Only matrix and compound_flags are important in the root entry.
  compoundGPtr[0] = 0;
  compoundRemainingSize[0] = 0;
  compoundFlags[0] = GlyfCompoundFlags.kArgsAreXYValues;
  compoundTransform[0].resetTo(userTransform);

  final PathAppender appender = _appender;
  appender.reset();
  int contourCountTotal = 0;

  bool invalidData = false;

  mainLoop:
  for (;;) {
    int offset;
    int endOff;

    // NOTE: Maximum glyph_id is 65535, so we are always safe here regarding
    // multiplying the `glyph_id` by 2 or 4 to calculate the correct index.
    if (locaOffsetSize == 2) {
      final int index = glyphId * 2;
      if (index + 2 * 2 > locaSize) {
        invalidData = true;
        break mainLoop;
      }
      offset = rdU16(locaData, locaBase + index + 0) * 2;
      endOff = rdU16(locaData, locaBase + index + 2) * 2;
    } else {
      final int index = glyphId * 4;
      if (index + 4 * 2 > locaSize) {
        invalidData = true;
        break mainLoop;
      }
      offset = rdU32(locaData, locaBase + index + 0);
      endOff = rdU32(locaData, locaBase + index + 4);
    }

    bool continueCompound = false;

    // Simple or Empty Glyph
    // ---------------------

    if (offset >= endOff || endOff > glyfSize) {
      // Only ALLOWED when `offset == end_off`.
      if (offset != endOff || endOff > glyfSize) {
        invalidData = true;
        break mainLoop;
      }
    } else {
      gPtr = glyfBase + offset;
      remainingSize = endOff - offset;

      if (remainingSize < GlyfTable.kGlyphDataSize) {
        invalidData = true;
        break mainLoop;
      }

      final int contourCountSigned =
          rdI16(glyfData, gPtr + GlyfTable.kNumberOfContours);
      if (contourCountSigned > 0) {
        final int contourCount = contourCountSigned;

        // Minimum data size is:
        //   10                       [GlyphData header]
        //   (number_of_contours * 2) [end_pts_of_contours]
        //   2                        [instruction_length]
        gPtr += GlyfTable.kGlyphDataSize;
        remainingSize -= GlyfTable.kGlyphDataSize + contourCount * 2 + 2;
        if (remainingSize < 0) {
          invalidData = true;
          break mainLoop;
        }

        final int contourArray = gPtr;
        gPtr += contourCount * 2;
        contourCountTotal += contourCount;

        // We don't use hinting instructions, so skip them.
        final int instructionCount = rdU16(glyfData, gPtr);
        remainingSize -= instructionCount;
        if (remainingSize < 0) {
          invalidData = true;
          break mainLoop;
        }

        gPtr += 2 + instructionCount;
        final int gEnd = gPtr + remainingSize;

        // Number of vertices in TrueType sense (could be less than a number
        // of points required by BLPath representation, especially if TT
        // outline contains consecutive off-curve points).
        final int ttVertexCount =
            rdU16(glyfData, contourArray + (contourCount - 1) * 2) + 1;

        // Only try to decode vertices if there is more than 1.
        if (ttVertexCount > 1) {
          // Read TrueType Flags Data
          // ------------------------

          final Uint8List fData = tmpBuffer.alloc(ttVertexCount);

          // Sizes of x_coordinates[] and y_coordinates[] arrays in TrueType
          // data.
          int xCoordinatesSize;
          int yCoordinatesSize;

          // Number of consecutive off curve vertices making a spline. We need
          // this number to be able to calculate the number of BLPath vertices
          // we will need to convert this glyph into BLPath data.
          int offCurveSplineCount = 0;

          const int kOffCurveSplineMask = GlyfSimpleFlags.kOnCurvePoint |
              (GlyfSimpleFlags.kOnCurvePoint << 7);

          {
            // Number of bytes required by both X and Y coordinates as a
            // packed `(Y << 16) | X` value.
            int xyCoordinatesSize = 0;

            // We parse flags one-by-one and calculate the size required by
            // vertices by using our FLAG tables so we don't have to do bounds
            // checking during vertex decoding.
            int i = 0;
            int f = GlyfSimpleFlags.kOnCurvePoint;

            do {
              if (gPtr == gEnd) {
                invalidData = true;
                break mainLoop;
              }

              final int ttFlag =
                  glyfData[gPtr++] & GlyfSimpleFlags.kImportantFlagsMask;
              final int vertexSize = vertexSizeTable[ttFlag >> 1];

              f = ((f << 7) | ttFlag) & 0xFF;
              fData[i++] = f;

              xyCoordinatesSize += vertexSize;
              if ((f & kOffCurveSplineMask) == 0) offCurveSplineCount++;

              // Most of flags are not repeated. Some contours have no
              // repeated flags at all, so make this likely.
              if ((f & GlyfSimpleFlags.kRepeatFlag) == 0) continue;

              if (gPtr == gEnd) {
                invalidData = true;
                break mainLoop;
              }

              // When `kRepeatFlag` is set it means that the next byte
              // contains how many times it should repeat (the specification
              // doesn't mention zero length, so we won't fail and just
              // silently consume the byte).
              final int n = glyfData[gPtr++];
              if (n > ttVertexCount - i) {
                invalidData = true;
                break mainLoop;
              }

              f = ((f << 7) | ttFlag) & 0xFF;

              xyCoordinatesSize += n * vertexSize;
              if ((f & GlyfSimpleFlags.kOnCurvePoint) == 0) {
                offCurveSplineCount += n;
              }

              fData.fillRange(i, i + n, f);
              i += n;
            } while (i < ttVertexCount);

            xCoordinatesSize = xyCoordinatesSize & 0xFFFF;
            yCoordinatesSize = xyCoordinatesSize >> 16;
          }

          remainingSize = gEnd - gPtr;
          if (xCoordinatesSize + yCoordinatesSize > remainingSize) {
            invalidData = true;
            break mainLoop;
          }

          // Read TrueType Vertex Data
          // -------------------------

          // Vertex data in `glyf` table doesn't map 1:1 to how BLPath stores
          // its data. Multiple off-point curves in TrueType data are
          // decomposed into a quad spline, which is one vertex larger (BLPath
          // doesn't offer multiple off-point quads). This means that the
          // number of vertices required by BLPath can be greater than the
          // number of vertices stored in TrueType 'glyf' data. However, we
          // should know exactly how many vertices we have to add to
          // `tt_vertex_count` as we calculated `off_curve_spline_count`
          // during flags decoding.
          //
          // The number of resulting vertices is thus:
          //   - `tt_vertex_count` - base number of vertices stored in
          //     TrueType data.
          //   - `off_curve_spline_count` - the number of additional vertices
          //     we will need to add for each off-curve spline used in
          //     TrueType data.
          //   - `contour_count` - Number of contours, we multiply this by 3
          //     as we want to include one 'MoveTo', 'Close', and one
          //     additional off-curve spline point per each contour in case it
          //     starts - ends with an off-curve point.
          int maxVertexCount =
              ttVertexCount + offCurveSplineCount + contourCount * 3;

          // Increase max_vertex_count if the path was not allocated yet -
          // this avoids a possible realloc of compound glyphs.
          if (out.capacity == 0 && compoundLevel > 0) maxVertexCount += 128;

          final BLResult r = appender.beginAppend(out, maxVertexCount);
          if (r != BLResultCode.kSuccess) return r;

          final Uint8List cmdData = appender.cmdData;
          final Float64List vtxData = appender.vtxData;

          // Since we know exactly how many bytes both vertex arrays consume
          // we can decode both X and Y coordinates at the same time. This
          // gives us also the opportunity to start appending to BLPath
          // immediately.
          //
          // `GlyfVertexDecoder` (inlined).
          final BLMatrix2D transform = compoundTransform[compoundLevel];
          int xCoordPtr = gPtr;
          int yCoordPtr = gPtr + xCoordinatesSize;
          final double m00 = transform.m00;
          final double m01 = transform.m01;
          final double m10 = transform.m10;
          final double m11 = transform.m11;

          // Vertices are stored relative to each other, this is the current
          // point.
          double currentX = transform.m20;
          double currentY = transform.m21;

          // Current vertex index in TT sense, advanced until
          // `tt_vertex_count`, which must be end index of the last contour.
          int i = 0;

          for (int contourIndex = 0;
              contourIndex < contourCount;
              contourIndex++) {
            final int iEnd =
                rdU16(glyfData, contourArray + contourIndex * 2) + 1;
            if (iEnd <= i || iEnd > ttVertexCount) {
              invalidData = true;
              break mainLoop;
            }

            // We need to be able to handle a case in which the contour data
            // starts off-curve.
            int offCurveStart = _kNoOffCurveStart;

            // We do the first vertex here as we want to emit 'MoveTo' and we
            // want to remember it for a possible off-curve start.
            int f = fData[i];

            // `vertex_decoder.decode_next(f)`.
            int x16 = 0;
            int y16 = 0;
            if ((f & GlyfSimpleFlags.kXIsByte) != 0) {
              x16 = glyfData[xCoordPtr];
              if ((f & GlyfSimpleFlags.kXIsSameOrXByteIsPositive) == 0) {
                x16 = -x16;
              }
              xCoordPtr += 1;
            } else if ((f & GlyfSimpleFlags.kXIsSameOrXByteIsPositive) == 0) {
              x16 = rdI16(glyfData, xCoordPtr);
              xCoordPtr += 2;
            }
            if ((f & GlyfSimpleFlags.kYIsByte) != 0) {
              y16 = glyfData[yCoordPtr];
              if ((f & GlyfSimpleFlags.kYIsSameOrYByteIsPositive) == 0) {
                y16 = -y16;
              }
              yCoordPtr += 1;
            } else if ((f & GlyfSimpleFlags.kYIsSameOrYByteIsPositive) == 0) {
              y16 = rdI16(glyfData, yCoordPtr);
              yCoordPtr += 2;
            }
            currentX += x16.toDouble() * m00 + y16.toDouble() * m10;
            currentY += x16.toDouble() * m01 + y16.toDouble() * m11;

            if ((f & GlyfSimpleFlags.kOnCurvePoint) != 0) {
              appender.moveTo(currentX, currentY);
            } else {
              offCurveStart = appender.currentIndex(out);
            }

            if (++i >= iEnd) continue;

            // Initial 'MoveTo' coordinates.
            final double initialX = currentX;
            final double initialY = currentY;

            for (;;) {
              f = fData[i];

              // `vertex_decoder.decode_next(f)`.
              x16 = 0;
              y16 = 0;
              if ((f & GlyfSimpleFlags.kXIsByte) != 0) {
                x16 = glyfData[xCoordPtr];
                if ((f & GlyfSimpleFlags.kXIsSameOrXByteIsPositive) == 0) {
                  x16 = -x16;
                }
                xCoordPtr += 1;
              } else if ((f & GlyfSimpleFlags.kXIsSameOrXByteIsPositive) == 0) {
                x16 = rdI16(glyfData, xCoordPtr);
                xCoordPtr += 2;
              }
              if ((f & GlyfSimpleFlags.kYIsByte) != 0) {
                y16 = glyfData[yCoordPtr];
                if ((f & GlyfSimpleFlags.kYIsSameOrYByteIsPositive) == 0) {
                  y16 = -y16;
                }
                yCoordPtr += 1;
              } else if ((f & GlyfSimpleFlags.kYIsSameOrYByteIsPositive) == 0) {
                y16 = rdI16(glyfData, yCoordPtr);
                yCoordPtr += 2;
              }
              final double deltaX = x16.toDouble() * m00 + y16.toDouble() * m10;
              final double deltaY = x16.toDouble() * m01 + y16.toDouble() * m11;

              currentX += deltaX;
              currentY += deltaY;

              if ((f & kOffCurveSplineMask) != 0) {
                // BL_PATH_CMD_QUAD - 1 == BL_PATH_CMD_ON.
                final int cmd =
                    BLPathCmd.kQuad - (f & GlyfSimpleFlags.kOnCurvePoint);
                appender.addVertex(cmd, currentX, currentY);
              } else {
                final double onX = currentX - deltaX * 0.5;
                final double onY = currentY - deltaY * 0.5;
                appender.addVertex(BLPathCmd.kOn, onX, onY);
                appender.addVertex(BLPathCmd.kQuad, currentX, currentY);
              }

              if (++i >= iEnd) break;
            }

            if (offCurveStart != _kNoOffCurveStart) {
              double finalX = vtxData[offCurveStart * 2 + 0];
              double finalY = vtxData[offCurveStart * 2 + 1];

              cmdData[offCurveStart] = BLPathCmd.kMove;

              if ((f & GlyfSimpleFlags.kOnCurvePoint) == 0) {
                final double onX = (currentX + initialX) * 0.5;
                final double onY = (currentY + initialY) * 0.5;
                appender.addVertex(BLPathCmd.kOn, onX, onY);
                finalX = (initialX + finalX) * 0.5;
                finalY = (initialY + finalY) * 0.5;
              }

              appender.addVertex(BLPathCmd.kQuad, initialX, initialY);
              appender.addVertex(BLPathCmd.kOn, finalX, finalY);
            } else if ((f & GlyfSimpleFlags.kOnCurvePoint) == 0) {
              appender.addVertex(BLPathCmd.kOn, initialX, initialY);
            }

            appender.close();
          }
          appender.done(out);
        }
      } else if (contourCountSigned == -1) {
        gPtr += GlyfTable.kGlyphDataSize;
        remainingSize -= GlyfTable.kGlyphDataSize;

        if (++compoundLevel >= _kCompoundMaxLevel) {
          invalidData = true;
          break mainLoop;
        }

        continueCompound = true;
      } else {
        // Cannot be less than -1, only -1 specifies compound glyph, lesser
        // value is invalid according to the specification.
        if (contourCountSigned < -1) {
          invalidData = true;
          break mainLoop;
        }

        // Otherwise the glyph has no contours.
      }
    }

    // Compound Glyph
    // --------------

    if (!continueCompound && compoundLevel != 0) {
      while (
          (compoundFlags[compoundLevel] & GlyfCompoundFlags.kMoreComponents) ==
              0) {
        if (--compoundLevel == 0) break;
      }

      if (compoundLevel != 0) {
        gPtr = compoundGPtr[compoundLevel];
        remainingSize = compoundRemainingSize[compoundLevel];
        continueCompound = true;
      }
    }

    if (continueCompound) {
      // The structure that we are going to read is as follows:
      //
      //   [Header]
      //     uint16_t flags;
      //     uint16_t glyph_id;
      //
      //   [Translation]
      //     a) int8_t arg1/arg2;
      //     b) int16_t arg1/arg2;
      //
      //   [Scale/Affine]
      //     a) <None>
      //     b) int16_t scale;
      //     c) int16_t scale_x, scale_y;
      //     d) int16_t m00, m01, m10, m11;

      remainingSize -= 6;
      if (remainingSize < 0) {
        invalidData = true;
        break mainLoop;
      }

      final int flags = rdU16(glyfData, gPtr);
      glyphId = rdU16(glyfData, gPtr + 2);
      if (glyphId >= otFaceImpl.faceInfo.glyphCount) {
        invalidData = true;
        break mainLoop;
      }

      int arg1 = rdI8(glyfData, gPtr + 4);
      int arg2 = rdI8(glyfData, gPtr + 5);
      gPtr += 6;

      if ((flags & GlyfCompoundFlags.kArgsAreWords) != 0) {
        remainingSize -= 2;
        if (remainingSize < 0) {
          invalidData = true;
          break mainLoop;
        }

        arg1 = ((arg1 << 8) | (arg2 & 0xFF)).toSigned(32);
        arg2 = rdI16(glyfData, gPtr);
        gPtr += 2;
      }

      if ((flags & GlyfCompoundFlags.kArgsAreXYValues) == 0) {
        // This makes them unsigned.
        arg1 &= 0xFFFF;
        arg2 &= 0xFFFF;

        // TODO: [OpenType] GLYF ArgsAreXYValues not implemented. I don't know
        // how atm.
      }

      const double kScaleF2x14 = 1.0 / 16384.0;

      final BLMatrix2D cm = compoundTransform[compoundLevel];
      cm.reset(1.0, 0.0, 0.0, 1.0, arg1.toDouble(), arg2.toDouble());

      if ((flags & GlyfCompoundFlags.kAnyCompoundScale) != 0) {
        if ((flags & GlyfCompoundFlags.kWeHaveScale) != 0) {
          // Simple scaling:
          //   [Sc, 0]
          //   [0, Sc]
          remainingSize -= 2;
          if (remainingSize < 0) {
            invalidData = true;
            break mainLoop;
          }

          final double scale = rdI16(glyfData, gPtr).toDouble() * kScaleF2x14;
          cm.m00 = scale;
          cm.m11 = scale;
          gPtr += 2;
        } else if ((flags & GlyfCompoundFlags.kWeHaveScaleXY) != 0) {
          // Simple scaling:
          //   [Sx, 0]
          //   [0, Sy]
          remainingSize -= 4;
          if (remainingSize < 0) {
            invalidData = true;
            break mainLoop;
          }

          cm.m00 = rdI16(glyfData, gPtr + 0).toDouble() * kScaleF2x14;
          cm.m11 = rdI16(glyfData, gPtr + 2).toDouble() * kScaleF2x14;
          gPtr += 4;
        } else {
          // Affine case:
          //   [A, B]
          //   [C, D]
          remainingSize -= 8;
          if (remainingSize < 0) {
            invalidData = true;
            break mainLoop;
          }

          cm.m00 = rdI16(glyfData, gPtr + 0).toDouble() * kScaleF2x14;
          cm.m01 = rdI16(glyfData, gPtr + 2).toDouble() * kScaleF2x14;
          cm.m10 = rdI16(glyfData, gPtr + 4).toDouble() * kScaleF2x14;
          cm.m11 = rdI16(glyfData, gPtr + 6).toDouble() * kScaleF2x14;
          gPtr += 8;
        }

        // Translation scale should only happen when `kArgsAreXYValues` is
        // set. The default behavior according to the specification is
        // `kUnscaledComponentOffset`, which can be overridden by
        // `kScaledComponentOffset`. However, if both or neither are set then
        // the behavior is the same as `kUnscaledComponentOffset`.
        if ((flags &
                (GlyfCompoundFlags.kArgsAreXYValues |
                    GlyfCompoundFlags.kAnyCompoundOffset)) ==
            (GlyfCompoundFlags.kArgsAreXYValues |
                GlyfCompoundFlags.kScaledComponentOffset)) {
          // This is what FreeType does and what's not 100% according to the
          // specification. However, according to FreeType this would produce
          // much better offsets so we will match FreeType instead of
          // following the specification.
          cm.m20 *= Math.sqrt(Math.madd(cm.m00, cm.m00, cm.m01 * cm.m01));
          cm.m21 *= Math.sqrt(Math.madd(cm.m10, cm.m10, cm.m11 * cm.m11));
        }
      }

      compoundGPtr[compoundLevel] = gPtr;
      compoundRemainingSize[compoundLevel] = remainingSize;
      compoundFlags[compoundLevel] = flags;
      multiply(cm, cm, compoundTransform[compoundLevel - 1]);
      continue mainLoop;
    }

    break;
  }

  if (invalidData) {
    contourCountOut[0] = 0;
    return blMakeError(BLResultCode.kErrorInvalidData);
  }

  contourCountOut[0] = contourCountTotal;
  return BLResultCode.kSuccess;
}

// bl::OpenType::GlyfImpl - Init
// =============================

/// `GlyfImpl::init()`.
BLResult init(OTFaceImpl otFaceImpl, OTFaceTables tables) {
  otFaceImpl.faceInfo.outlineType = BLFontOutlineType.kTrueType;
  otFaceImpl.glyf.glyfTable.assign(tables.glyf);
  otFaceImpl.glyf.locaTable.assign(tables.loca);
  otFaceImpl.funcs.getGlyphBounds = _getGlyphBounds;
  otFaceImpl.funcs.getGlyphOutlines = _getGlyphOutlines;
  return BLResultCode.kSuccess;
}
