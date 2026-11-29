// Port of blend2d/core/fonttagdata_p.h (tag helpers) and fonttagset_p.h /
// fonttagset.cpp (bl::FontTagData::TagSet and its specializations).
//
// `FixedBitArray<BLBitWord, N>` uses 64-bit words (`BLBitWord` of a 64-bit
// build); `flatten_to()` iterates it LSB first like upstream.

import 'dart:typed_data';

import '../support/algorithm.dart';
import '../support/bitops.dart';
import '../support/fixedbitarray.dart';
import 'api.dart';
import 'array.dart';
import 'fonttagdata.dart';
import 'result.dart';

/// `kCharRangeInTag`.
const int kCharRangeInTag = 95;

/// `kUniqueTagCount`.
const int kUniqueTagCount =
    kCharRangeInTag * kCharRangeInTag * kCharRangeInTag * kCharRangeInTag;

/// `is_valid_tag()`.
bool isValidTag(int tag) {
  const int kSubPattern = 32;
  const int kAddPattern = 127 - 126;
  final int x =
      (tag - blMakeTag(kSubPattern, kSubPattern, kSubPattern, kSubPattern)) &
          0xFFFFFFFF;
  final int y =
      (tag + blMakeTag(kAddPattern, kAddPattern, kAddPattern, kAddPattern)) &
          0xFFFFFFFF;
  return ((x | y) & 0x80808080) == 0;
}

/// `is_open_type_collection_tag()`.
bool isOpenTypeCollectionTag(int tag) =>
    tag == blMakeTag(0x74, 0x74, 0x63, 0x66); // 'ttcf'

/// `is_open_type_version_tag()`.
bool isOpenTypeVersionTag(int tag) =>
    tag == blMakeTag(0x4F, 0x54, 0x54, 0x4F) || // 'OTTO'
    tag == blMakeTag(0, 1, 0, 0) ||
    tag == blMakeTag(0x74, 0x72, 0x75, 0x65); // 'true'

/// `tag_to_ascii()`.
String tagToAscii(int tag) {
  final StringBuffer sb = StringBuffer();
  for (int i = 0; i < 4; i++) {
    final int c = (tag >> (24 - i * 8)) & 0xFF;
    sb.writeCharCode((c < 32 || c > 126) ? 0x3F : c);
  }
  return sb.toString();
}

/// `finalize_tag_array()`.
BLResult finalizeTagArray(BLArray<int> tags) {
  int size = tags.size;

  if (size > 1) {
    final BLArrayDataOut out = BLArrayDataOut();
    final BLResult r = tags.makeMutable(out);
    if (r != BLResultCode.kSuccess) return r;

    final List<int> data = List<int>.generate(size, tags.at, growable: false);
    quickSort<int>(data, size, (int a, int b) => a < b ? -1 : (a > b ? 1 : 0));

    int j = 1;
    int prevTag = data[0];

    for (int i = 1; i < size; i++) {
      final int currentTag = data[i];
      if (currentTag == prevTag) continue;

      data[j++] = currentTag;
      prevTag = currentTag;
    }

    size = j;
    for (int i = 0; i < size; i++) {
      tags.replace(i, data[i]);
    }
    tags.resize(size, 0);
  }

  return tags.shrink();
}

/// `flatten_tag_set_to()`.
BLResult flattenTagSetTo(
    BLArray<int> dst,
    Uint32List knownIdToTagTable,
    List<int> knownTagData,
    int knownTagDataSize,
    int knownTagCount,
    BLArray<int> unknownTags) {
  final int unknownTagCount = unknownTags.size;
  final int tagCount = knownTagCount + unknownTagCount;
  final List<int> dstData = List<int>.filled(tagCount, 0);

  int dstDataIndex = 0;
  int unknownTagIndex = 0;

  final BitVectorIterator it = BitVectorIterator(
      ParametrizedBitOps.lsb64, knownTagData, knownTagDataSize);
  while (it.hasNext()) {
    final int tagId = it.next();
    final int knownTag = knownIdToTagTable[tagId];

    while (unknownTagIndex < unknownTagCount &&
        unknownTags.at(unknownTagIndex) < knownTag) {
      dstData[dstDataIndex++] = unknownTags.at(unknownTagIndex++);
    }

    dstData[dstDataIndex++] = knownTag;
  }

  while (unknownTagIndex < unknownTagCount) {
    dstData[dstDataIndex++] = unknownTags.at(unknownTagIndex++);
  }

  return dst.modifyV(BLModifyOp.kAssignFit, dstData);
}

/// `TagSet<kKnownTagCount>`.
abstract class TagSet {
  final BLArray<int> unknownTags = BLArray.uint32();
  final FixedBitArray knownTags;
  int knownTagCount = 0;

  TagSet(int count) : knownTags = FixedBitArray(count);

  int tagToId(int tag);

  Uint32List get idToTagTable;

  /// `_has_tag()`.
  ///
  /// Upstream searches the unknown tags for `id` (which is `kInvalidId`
  /// here) instead of `tag`; kept as is.
  bool hasTagWithId(int tag, int id) {
    if (id != kInvalidId) return knownTags.bitAt(id);

    final int size = unknownTags.size;
    final List<int> data = List<int>.generate(size, unknownTags.at);
    final int index = lowerBound<int>(data, size, id);
    return index < size && unknownTags.at(index) == tag;
  }

  BLResult addTagWithId(int tag, int id) {
    if (id != kInvalidId) {
      return addKnownTagId(id);
    } else {
      return addUnknownTag(tag);
    }
  }

  BLResult addKnownTagId(int id) {
    knownTagCount += knownTags.bitAt(id) ? 0 : 1;
    knownTags.setAt(id);
    return BLResultCode.kSuccess;
  }

  BLResult addUnknownTag(int tag) => unknownTags.append(tag);

  /// `finalize()`.
  BLResult finalize() => finalizeTagArray(unknownTags);

  bool hasTag(int tag) => hasTagWithId(tag, tagToId(tag));

  bool hasKnownTag(int id) => knownTags.bitAt(id);

  BLResult addTag(int tag) => addTagWithId(tag, tagToId(tag));

  BLResult flattenTo(BLArray<int> dst) => flattenTagSetTo(dst, idToTagTable,
      knownTags.data, knownTags.sizeInWords, knownTagCount, unknownTags);

  void reset() {
    unknownTags.reset();
    knownTags.clearAll();
    knownTagCount = 0;
  }
}

/// `ScriptTagSet`.
final class ScriptTagSet extends TagSet {
  ScriptTagSet() : super(kScriptIdCount);

  @override
  int tagToId(int tag) => scriptTagToId(tag);

  @override
  Uint32List get idToTagTable => scriptIdToTagTable;
}

/// `LanguageTagSet`.
final class LanguageTagSet extends TagSet {
  LanguageTagSet() : super(kLanguageIdCount);

  @override
  int tagToId(int tag) => languageTagToId(tag);

  @override
  Uint32List get idToTagTable => languageIdToTagTable;
}

/// `FeatureTagSet`.
final class FeatureTagSet extends TagSet {
  FeatureTagSet() : super(kFeatureIdCount);

  @override
  int tagToId(int tag) => featureTagToId(tag);

  @override
  Uint32List get idToTagTable => featureIdToTagTable;
}

/// `BaselineTagSet`.
final class BaselineTagSet extends TagSet {
  BaselineTagSet() : super(kBaselineIdCount);

  @override
  int tagToId(int tag) => baselineTagToId(tag);

  @override
  Uint32List get idToTagTable => baselineIdToTagTable;
}

/// `VariationTagSet`.
final class VariationTagSet extends TagSet {
  VariationTagSet() : super(kVariationIdCount);

  @override
  int tagToId(int tag) => variationTagToId(tag);

  @override
  Uint32List get idToTagTable => variationIdToTagTable;
}
