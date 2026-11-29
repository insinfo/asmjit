// Port of blend2d/core/fontdata.h, fontdata_p.h and fontdata.cpp
// (BLFontData).
//
// `BLFontTable` is the same thing as `bl::OpenType::RawTable` in the port
// (a `(data, offset, size)` view, see opentype/otdefs.dart).
//
// File reading (`bl_font_data_create_from_file()`) uses `dart:io`; the
// `BLFileReadFlags` argument is accepted and ignored (upstream uses it only
// to choose memory mapping). A missing file gives `BL_ERROR_NO_ENTRY`, other
// I/O failures `BL_ERROR_INVALID_STATE` (upstream maps OS errors).

import 'dart:io' show File, FileSystemException;
import 'api.dart';
import 'dart:typed_data';

import '../opentype/otdefs.dart';
import 'array.dart';
import 'fontdefs.dart';
import 'fonttagdata.dart' as ftd;
import 'fonttagset.dart';
import 'object.dart';
import 'result.dart';

/// `BLFontTable`.
typedef BLFontTable = RawTable;

/// `BLFontDataFlags`.
abstract final class BLFontDataFlags {
  static const int kNoFlags = 0;
  static const int kCollection = 0x00000001;
}

/// `BL_FONT_DATA_MAX_FACE_COUNT`.
const int blFontDataMaxFaceCount = 256;

/// `BLFontDataVirt`.
final class BLFontDataVirt extends BLObjectVirt {
  final BLResult Function(
      BLFontDataPrivateImpl impl, int faceIndex, BLArray<int> out) getTableTags;
  final int Function(BLFontDataPrivateImpl impl, int faceIndex,
      List<BLFontTable> dst, List<int> tags, int n) getTables;

  const BLFontDataVirt({
    required super.destroy,
    required this.getTableTags,
    required this.getTables,
  });
}

/// `BLFontDataPrivateImpl` (`BLFontDataImpl` + `face_cache`).
class BLFontDataPrivateImpl extends BLObjectVirtImpl {
  int faceType = BLFontFaceType.kNone;
  int faceCount = 0;
  int flags = 0;

  /// `face_cache` (unused upstream besides its allocation).
  List<Object?> faceCache = const <Object?>[];

  BLFontDataPrivateImpl(BLFontDataVirt super.virt);

  BLFontDataVirt get fontDataVirt => virt as BLFontDataVirt;
}

/// `MemFontDataImpl`.
final class MemFontDataImpl extends BLFontDataPrivateImpl {
  /// Font data.
  Uint8List data = Uint8List(0);

  /// Size of `data` [in bytes].
  int dataSize = 0;

  /// Offset to an array that contains offsets for each font face.
  int offsetArrayIndex = 0;

  /// If the `data` is not external it's held by this array.
  BLArray<int> dataArray = BLArray.uint8();

  MemFontDataImpl(super.virt);
}

// bl::FontData - Null Impl
// ========================

BLResult _nullDestroyImpl(BLObjectImpl impl) => BLResultCode.kSuccess;

BLResult _nullGetTableTagsImpl(
        BLFontDataPrivateImpl impl, int faceIndex, BLArray<int> out) =>
    out.clear();

int _nullGetTablesImpl(BLFontDataPrivateImpl impl, int faceIndex,
    List<BLFontTable> dst, List<int> tags, int n) {
  for (int i = 0; i < n; i++) {
    dst[i].reset();
  }
  return 0;
}

const BLFontDataVirt _defaultVirt = BLFontDataVirt(
  destroy: _nullDestroyImpl,
  getTableTags: _nullGetTableTagsImpl,
  getTables: _nullGetTablesImpl,
);

final BLFontDataPrivateImpl _defaultImpl = BLFontDataPrivateImpl(_defaultVirt);

// bl::FontData - Memory Impl
// ==========================

/// `SFNTHeader` size and `SFNTHeader::TableRecord` size.
const int _kSFNTHeaderSize = 12;
const int _kSFNTTableRecordSize = 16;

BLResult _memRealDestroy(MemFontDataImpl impl) {
  if (ObjectInternal.isImplExternal(impl)) {
    ObjectInternal.callExternalDestroyFunc(impl, impl.data);
  }
  impl.faceCache = const <Object?>[];
  impl.dataArray.reset();
  return ObjectInternal.freeImpl(impl);
}

BLResult _memDestroyImpl(BLObjectImpl impl) =>
    _memRealDestroy(impl as MemFontDataImpl);

BLResult _memGetTableTagsImpl(
    BLFontDataPrivateImpl impl_, int faceIndex, BLArray<int> out) {
  final MemFontDataImpl impl = impl_ as MemFontDataImpl;
  final Uint8List fontData = impl.data;
  final int dataSize = impl.dataSize;

  if (faceIndex >= impl.faceCount) {
    out.clear();
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  int headerOffset = 0;
  if (impl.offsetArrayIndex != 0) {
    headerOffset = rdU32(fontData, impl.offsetArrayIndex + faceIndex * 4);
  }

  if (headerOffset <= dataSize - _kSFNTHeaderSize) {
    if (isOpenTypeVersionTag(rdU32(fontData, headerOffset))) {
      final int tableCount = rdU16(fontData, headerOffset + 4);
      final int minDataSize =
          _kSFNTHeaderSize + tableCount * _kSFNTTableRecordSize;

      if (dataSize - headerOffset >= minDataSize) {
        final List<int> tags = List<int>.generate(
            tableCount,
            (int i) => rdU32(fontData,
                headerOffset + _kSFNTHeaderSize + i * _kSFNTTableRecordSize),
            growable: false);
        return out.assignV(tags);
      }
    }
  }

  out.clear();
  return blMakeError(BLResultCode.kErrorInvalidData);
}

int _memGetTablesImpl(BLFontDataPrivateImpl impl_, int faceIndex,
    List<BLFontTable> dst, List<int> tags, int n) {
  final MemFontDataImpl impl = impl_ as MemFontDataImpl;
  final Uint8List fontData = impl.data;
  final int dataSize = impl.dataSize;

  for (int i = 0; i < n; i++) {
    dst[i].reset();
  }

  if (faceIndex < impl.faceCount) {
    int headerOffset = 0;
    if (impl.offsetArrayIndex != 0) {
      headerOffset = rdU32(fontData, impl.offsetArrayIndex + faceIndex * 4);
    }

    if (headerOffset <= dataSize - _kSFNTHeaderSize) {
      if (isOpenTypeVersionTag(rdU32(fontData, headerOffset))) {
        final int tableCount = rdU16(fontData, headerOffset + 4);

        final int minDataSize =
            _kSFNTHeaderSize + tableCount * _kSFNTTableRecordSize;
        if (dataSize - headerOffset >= minDataSize) {
          final int tables = headerOffset + _kSFNTHeaderSize;
          int matchCount = 0;

          if (n >= 3 && n < 255) {
            final int kTableIdCountAligned = (ftd.kTableIdCount + 15) & ~15;
            final Uint8List tableIdToIndex = Uint8List(kTableIdCountAligned)
              ..fillRange(0, kTableIdCountAligned, 0xFF);

            int i = 0;
            while (i < n) {
              final int tableId = ftd.tableTagToId(tags[i]);
              if (tableId == ftd.kInvalidId) break;
              tableIdToIndex[tableId] = i;
              i++;
            }

            if (i == n) {
              for (int tableIndex = 0; tableIndex < tableCount; tableIndex++) {
                final int rec = tables + tableIndex * _kSFNTTableRecordSize;
                final int tableTag = rdU32(fontData, rec);
                final int tableId = ftd.tableTagToId(tableTag);

                if (tableId == ftd.kInvalidId) continue;

                i = tableIdToIndex[tableId];
                if (i != 0xFF) {
                  final int tableOffset = rdU32(fontData, rec + 8);
                  final int tableSize = rdU32(fontData, rec + 12);

                  if (tableOffset < dataSize &&
                      tableSize != 0 &&
                      tableSize <= dataSize - tableOffset) {
                    dst[i].reset(fontData, tableOffset, tableSize);
                    matchCount++;
                  }
                }
              }
            }

            return matchCount;
          }

          // Linear search.
          for (int tagIndex = 0; tagIndex < n; tagIndex++) {
            final int tag = tags[tagIndex];
            for (int tableIndex = 0; tableIndex < tableCount; tableIndex++) {
              final int rec = tables + tableIndex * _kSFNTTableRecordSize;
              if (rdU32(fontData, rec) == tag) {
                final int tableOffset = rdU32(fontData, rec + 8);
                final int tableSize = rdU32(fontData, rec + 12);

                if (tableOffset < dataSize &&
                    tableSize != 0 &&
                    tableSize <= dataSize - tableOffset) {
                  dst[tagIndex].reset(fontData, tableOffset, tableSize);
                  matchCount++;
                }
                break;
              }
            }
          }

          return matchCount;
        }
      }
    }
  }

  return 0;
}

const BLFontDataVirt _memFontDataVirt = BLFontDataVirt(
  destroy: _memDestroyImpl,
  getTableTags: _memGetTableTagsImpl,
  getTables: _memGetTablesImpl,
);

// bl::FontData - API
// ==================

/// `BLFontDataCore` / `BLFontData`.
final class BLFontData extends BLObjectCore {
  /// `bl_font_data_init()`.
  BLFontData() {
    blFontDataInit(this);
  }

  /// A view of the given detail.
  BLFontData.view(super.d) : super.view();

  /// `BLFontData(const BLFontData&)` - weak copy.
  BLFontData.from(BLFontData other) {
    blFontDataInitWeak(this, other);
  }

  BLFontDataPrivateImpl get impl => d.impl! as BLFontDataPrivateImpl;

  BLResult reset() => blFontDataReset(this);

  void swap(BLFontData other) => d.swap(other.d);

  BLResult assignMove(BLFontData other) => blFontDataAssignMove(this, other);

  BLResult assign(BLFontData other) => blFontDataAssignWeak(this, other);

  bool get isValid => impl.faceCount != 0;

  bool get isEmpty => !isValid;

  bool equals(BLFontData other) => blFontDataEquals(this, other);

  BLResult createFromFile(String fileName, [int readFlags = 0]) =>
      blFontDataCreateFromFile(this, fileName, readFlags);

  /// `create_from_data(const BLArray<uint8_t>&)`.
  BLResult createFromDataArray(BLArray<int> data) =>
      blFontDataCreateFromDataArray(this, data);

  /// `create_from_data(data, size, destroy_func, user_data)`.
  BLResult createFromData(Uint8List data,
          [int? dataSize,
          BLDestroyExternalDataFunc? destroyFunc,
          Object? userData]) =>
      blFontDataCreateFromData(
          this, data, dataSize ?? data.length, destroyFunc, userData);

  int get faceType => impl.faceType;
  int get faceCount => impl.faceCount;
  int get flags => impl.flags;
  bool get isCollection => (impl.flags & BLFontDataFlags.kCollection) != 0;

  BLResult getTableTags(int faceIndex, BLArray<int> dst) =>
      impl.fontDataVirt.getTableTags(impl, faceIndex, dst);

  int getTable(int faceIndex, BLFontTable dst, int tag) => impl.fontDataVirt
      .getTables(impl, faceIndex, <BLFontTable>[dst], <int>[tag], 1);

  int getTables(int faceIndex, List<BLFontTable> dst, List<int> tags,
          [int? count]) =>
      impl.fontDataVirt
          .getTables(impl, faceIndex, dst, tags, count ?? tags.length);
}

/// `bl_font_data_init()`.
BLResult blFontDataInit(BLObjectCore self) {
  self.d.copyFrom(blObjectDefaults[BLObjectType.kFontData].d);
  return BLResultCode.kSuccess;
}

/// `bl_font_data_init_move()`.
BLResult blFontDataInitMove(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontData);
  self.d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFontData].d);
  return BLResultCode.kSuccess;
}

/// `bl_font_data_init_weak()`.
BLResult blFontDataInitWeak(BLObjectCore self, BLObjectCore other) {
  assert(!identical(self, other));
  assert(other.d.isFontData);
  return blObjectPrivateInitWeakTagged(self, other);
}

/// `bl_font_data_destroy()`.
BLResult blFontDataDestroy(BLObjectCore self) {
  assert(self.d.isFontData);
  return ObjectInternal.releaseVirtualInstance(self);
}

/// `bl_font_data_reset()`.
BLResult blFontDataReset(BLObjectCore self) {
  assert(self.d.isFontData);
  return ObjectInternal.replaceVirtualInstance(
      self, blObjectDefaults[BLObjectType.kFontData]);
}

/// `bl_font_data_assign_move()`.
BLResult blFontDataAssignMove(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontData);
  assert(other.d.isFontData);
  final BLObjectCore tmp = BLObjectCore()..d.copyFrom(other.d);
  other.d.copyFrom(blObjectDefaults[BLObjectType.kFontData].d);
  return ObjectInternal.replaceVirtualInstance(self, tmp);
}

/// `bl_font_data_assign_weak()`.
BLResult blFontDataAssignWeak(BLObjectCore self, BLObjectCore other) {
  assert(self.d.isFontData);
  assert(other.d.isFontData);
  return ObjectInternal.assignVirtualInstance(self, other);
}

/// `bl_font_data_equals()`.
bool blFontDataEquals(BLObjectCore a, BLObjectCore b) {
  assert(a.d.isFontData);
  assert(b.d.isFontData);
  return identical(a.d.impl, b.d.impl);
}

/// `bl_font_data_create_from_file()`.
BLResult blFontDataCreateFromFile(
    BLObjectCore self, String fileName, int readFlags) {
  assert(self.d.isFontData);

  Uint8List bytes;
  try {
    bytes = File(fileName).readAsBytesSync();
  } on FileSystemException catch (e) {
    final int? code = e.osError?.errorCode;
    // ENOENT (2) on POSIX, ERROR_FILE_NOT_FOUND / ERROR_PATH_NOT_FOUND on
    // Windows.
    if (code == 2 || code == 3) {
      return blMakeError(BLResultCode.kErrorNoEntry);
    }
    return blMakeError(BLResultCode.kErrorInvalidState);
  }

  final BLArray<int> buffer = BLArray.uint8();
  if (bytes.isNotEmpty) {
    final BLResult r =
        buffer.assignData(BLArrayView.ofBytes(bytes, bytes.length));
    if (r != BLResultCode.kSuccess) return r;
  }

  if (buffer.isEmpty) return blMakeError(BLResultCode.kErrorFileEmpty);

  final BLResult r = blFontDataCreateFromDataArray(self, buffer);
  buffer.reset();
  return r;
}

BLResult _createFromDataInternal(
    BLObjectCore self,
    Uint8List data,
    int dataSize,
    BLDestroyExternalDataFunc? destroyFunc,
    Object? userData,
    BLArray<int>? array) {
  // min(SFNTHeader::kBaseSize, TTCFHeader::kBaseSize).
  const int kBaseSize = 12;
  if (dataSize < kBaseSize) return blMakeError(BLResultCode.kErrorInvalidData);

  if (dataSize > 0xFFFFFFFF) {
    return blMakeError(BLResultCode.kErrorDataTooLarge);
  }

  final int headerTag = rdU32(data, 0);
  int faceCount = 1;
  int dataFlags = 0;

  int offsetArrayIndex = 0;

  if (isOpenTypeCollectionTag(headerTag)) {
    // TTCFHeader::kBaseSize.
    if (dataSize < 12) return blMakeError(BLResultCode.kErrorInvalidData);

    faceCount = rdU32(data, 8);
    if (faceCount == 0 || faceCount > blFontDataMaxFaceCount) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    // TTCFHeader::calc_size().
    int ttcHeaderSize = 12;
    if (rdU32(data, 4) >= 0x00020000) ttcHeaderSize += 12;
    ttcHeaderSize += faceCount * 4;
    if (ttcHeaderSize > dataSize) {
      return blMakeError(BLResultCode.kErrorInvalidData);
    }

    offsetArrayIndex = 12;
    dataFlags |= BLFontDataFlags.kCollection;
  } else {
    if (!isOpenTypeVersionTag(headerTag)) {
      return blMakeError(BLResultCode.kErrorInvalidSignature);
    }
  }

  final BLObjectCore newO = BLObjectCore();
  final int info = BLObjectInfo.packTypeWithMarker(BLObjectType.kFontData);
  final MemFontDataImpl newImpl = MemFontDataImpl(_memFontDataVirt);

  final BLResult r = destroyFunc == null
      ? blObjectAllocImpl(newO, info, newImpl)
      : blObjectAllocImplExternal(
          newO, info, newImpl, 0, true, destroyFunc, userData);
  if (r != BLResultCode.kSuccess) return r;

  newImpl.faceType = BLFontFaceType.kOpenType;
  newImpl.faceCount = faceCount;
  newImpl.flags = dataFlags;
  newImpl.faceCache = List<Object?>.filled(faceCount, null);

  if (array != null) {
    newImpl.dataArray.assign(array);
    data = ArrayInternal.getBytes(newImpl.dataArray);
  }

  newImpl.data = data;
  newImpl.dataSize = dataSize;
  newImpl.offsetArrayIndex = offsetArrayIndex;

  return ObjectInternal.replaceVirtualInstance(self, newO);
}

/// `bl_font_data_create_from_data_array()`.
BLResult blFontDataCreateFromDataArray(
    BLObjectCore self, BLArrayCore dataArray) {
  assert(self.d.isFontData);

  if (dataArray.d.rawType != BLObjectType.kArrayUInt8) {
    return blMakeError(BLResultCode.kErrorInvalidValue);
  }

  final BLArray<int> array = dataArray as BLArray<int>;
  final Uint8List data = ArrayInternal.getBytes(array);
  final int dataSize = array.size;

  return _createFromDataInternal(self, data, dataSize, null, null, array);
}

/// `bl_font_data_create_from_data()`.
BLResult blFontDataCreateFromData(
        BLObjectCore self,
        Uint8List data,
        int dataSize,
        BLDestroyExternalDataFunc? destroyFunc,
        Object? userData) =>
    _createFromDataInternal(self, data, dataSize, destroyFunc, userData, null);

BLFontDataPrivateImpl _getImpl(BLObjectCore self) =>
    self.d.impl! as BLFontDataPrivateImpl;

/// `bl_font_data_get_face_count()`.
int blFontDataGetFaceCount(BLObjectCore self) => _getImpl(self).faceCount;

/// `bl_font_data_get_face_type()`.
int blFontDataGetFaceType(BLObjectCore self) => _getImpl(self).faceType;

/// `bl_font_data_get_flags()`.
int blFontDataGetFlags(BLObjectCore self) => _getImpl(self).flags;

/// `bl_font_data_get_table_tags()`.
BLResult blFontDataGetTableTags(
    BLObjectCore self, int faceIndex, BLArray<int> dst) {
  final BLFontDataPrivateImpl impl = _getImpl(self);
  return impl.fontDataVirt.getTableTags(impl, faceIndex, dst);
}

/// `bl_font_data_get_tables()`.
int blFontDataGetTables(BLObjectCore self, int faceIndex, List<BLFontTable> dst,
    List<int> tags, int count) {
  final BLFontDataPrivateImpl impl = _getImpl(self);
  return impl.fontDataVirt.getTables(impl, faceIndex, dst, tags, count);
}

/// `bl_font_data_rt_init()`.
void blFontDataRtInit(Object? rt) {
  blObjectDefaultsRaw[BLObjectType.kFontData].d.initDynamic(
      BLObjectInfo.fromTypeWithMarker(BLObjectType.kFontData), _defaultImpl);
}
