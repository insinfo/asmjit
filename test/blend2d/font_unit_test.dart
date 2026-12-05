// Port of upstream's font unit tests:
//
//   - blend2d/core/fontfeaturesettings_test.cpp
//   - blend2d/core/fontvariationsettings_test.cpp
//   - blend2d/core/fonttagdataids_test.cpp
//   - blend2d/core/fonttagdatainfo_test.cpp
//   - blend2d/core/font_test.cpp
//
// `INFO()` messages that only report progress are omitted.

import 'dart:io';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/bitset.dart';
import 'package:asmjit/src/blend2d/core/fontdata.dart';
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/fontfeaturesettings.dart';
import 'package:asmjit/src/blend2d/core/fonttagdata.dart';
import 'package:asmjit/src/blend2d/core/fonttagset.dart';
import 'package:asmjit/src/blend2d/core/fontvariationsettings.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/support/math.dart';
import 'package:test/test.dart';

int tag(String s) => blMakeTag(
    s.codeUnitAt(0), s.codeUnitAt(1), s.codeUnitAt(2), s.codeUnitAt(3));

void expectSuccess(BLResult r) => expect(r, BLResultCode.kSuccess);

/// `kCharRangeInTag` based tag of the allocation strategy tests.
int allocationTag(int i) {
  const int kCharRange = kCharRangeInTag;
  return blMakeTag(
      0x20 + (i ~/ (kCharRange * kCharRange * kCharRange)),
      0x20 + (i ~/ (kCharRange * kCharRange)) % kCharRange,
      0x20 + (i ~/ kCharRange) % kCharRange,
      0x20 + (i % kCharRange));
}

// bl::FontFeatureSettings - Tests
// ===============================

void verifyFontFeatureSettings(BLFontFeatureSettings ffs) {
  final BLFontFeatureSettingsView view = BLFontFeatureSettingsView();
  ffs.getView(view);

  if (view.size == 0) return;

  int prevTag = view[0].tag;
  for (int i = 1; i < view.size; i++) {
    expect(prevTag < view[i].tag, isTrue,
        reason: 'BLFontFeatureSettings is corrupted - previous tag '
            '0x${prevTag.toRadixString(16)} is not less than current tag '
            '0x${view[i].tag.toRadixString(16)} at [$i]');
    prevTag = view[i].tag;
  }
}

bool hasBitId(int featureId) => featureInfoTable(featureId).hasBitId;

void fontFeatureSettingsTests() {
  test('fontfeaturesettings_allocation_strategy', () {
    final BLFontFeatureSettings ffs = BLFontFeatureSettings();
    int capacity = ffs.capacity;

    const int kNumItems = kUniqueTagCount ~/ 100;

    for (int i = 0; i < kNumItems; i++) {
      ffs.setValue(allocationTag(i), i & 0xFFFF);
      if (capacity != ffs.capacity) {
        // INFO("Capacity increased from %zu to %zu [ImplSize=%zu]\n", ...).
        expect(implSizeFromCapacity(ffs.capacity), greaterThan(0));
        capacity = ffs.capacity;
      }
    }

    verifyFontFeatureSettings(ffs);
  });

  group('fontfeaturesettings', () {
    // These are not sorted on purpose to test whether BLFontFeatureSettings
    // would sort them during insertion.
    final List<int> fatTags = <int>[
      tag('rand'),
      tag('aalt'),
      tag('ss09'),
      tag('ss04'),
    ];

    test('SSO initial state', () {
      final BLFontFeatureSettings ffs = BLFontFeatureSettings();

      expect(ffs.d.sso, isTrue);
      expect(ffs.isEmpty, isTrue);
      expect(ffs.size, 0);
      expect(ffs.capacity, BLFontFeatureSettings.kSSOCapacity);

      // SSO mode should present all available features as invalid
      // (unassigned).
      for (int featureId = 0; featureId < kFeatureIdCount; featureId++) {
        final int featureTag = featureIdToTagTable[featureId];
        expect(ffs.getValue(featureTag), blFontFeatureInvalidValue);
      }

      // Trying to get an unknown tag should fail.
      expect(ffs.getValue(tag('----')), blFontFeatureInvalidValue);
      expect(ffs.getValue(tag('aaaa')), blFontFeatureInvalidValue);
      expect(ffs.getValue(tag('zzzz')), blFontFeatureInvalidValue);
    });

    test('SSO bit tag/value storage', () {
      final BLFontFeatureSettings ffs = BLFontFeatureSettings();

      // SSO storage must allow to store ALL font features that have bit
      // mapping.
      int numTags = 0;
      for (int featureId = 0; featureId < kFeatureIdCount; featureId++) {
        if (hasBitId(featureId)) {
          numTags++;
          final int featureTag = featureIdToTagTable[featureId];

          expectSuccess(ffs.setValue(featureTag, 1));
          expect(ffs.getValue(featureTag), 1);
          expect(ffs.size, numTags);
          expect(ffs.d.sso, isTrue);

          verifyFontFeatureSettings(ffs);
        }
      }

      // Set all features to zero (disabled, but still present in the
      // mapping).
      for (int featureId = 0; featureId < kFeatureIdCount; featureId++) {
        if (hasBitId(featureId)) {
          final int featureTag = featureIdToTagTable[featureId];

          expectSuccess(ffs.setValue(featureTag, 0));
          expect(ffs.getValue(featureTag), 0);
          expect(ffs.size, numTags);
          expect(ffs.d.sso, isTrue);
          verifyFontFeatureSettings(ffs);
        }
      }

      // Remove all features.
      for (int featureId = 0; featureId < kFeatureIdCount; featureId++) {
        if (hasBitId(featureId)) {
          numTags--;
          final int featureTag = featureIdToTagTable[featureId];

          expectSuccess(ffs.removeValue(featureTag));
          expect(ffs.getValue(featureTag), blFontFeatureInvalidValue);
          expect(ffs.size, numTags);
          expect(ffs.d.sso, isTrue);

          verifyFontFeatureSettings(ffs);
        }
      }

      expect(ffs.isEmpty, isTrue);
      expect(ffs, BLFontFeatureSettings());
    });

    test('SSO bit tag/value storage limitations', () {
      final BLFontFeatureSettings ffs = BLFontFeatureSettings();

      // Trying to set any other value than 0-1 with bit tags fails.
      for (int featureId = 0; featureId < kFeatureIdCount; featureId++) {
        if (hasBitId(featureId)) {
          final int featureTag = featureIdToTagTable[featureId];
          expect(ffs.setValue(featureTag, 2), BLResultCode.kErrorInvalidValue);
        }
      }

      expect(ffs.isEmpty, isTrue);
    });

    test('SSO bit tag/value storage + fat tag/value storage', () {
      final BLFontFeatureSettings ffs = BLFontFeatureSettings();
      int numTags = 0;

      // Add fat tag/value data.
      for (int i = 0; i < fatTags.length; i++) {
        numTags++;

        expectSuccess(ffs.setValue(fatTags[i], 15));
        expect(ffs.getValue(fatTags[i]), 15);
        expect(ffs.size, numTags);
        expect(ffs.d.sso, isTrue);

        verifyFontFeatureSettings(ffs);

        // Verify that changing a fat tag's value is working properly (it's
        // bit twiddling).
        expectSuccess(ffs.setValue(fatTags[i], 1));
        expect(ffs.getValue(fatTags[i]), 1);
        expect(ffs.size, numTags);
        expect(ffs.d.sso, isTrue);

        verifyFontFeatureSettings(ffs);
      }

      // Add bit tag/value data.
      for (int featureId = 0; featureId < kFeatureIdCount; featureId++) {
        if (hasBitId(featureId)) {
          numTags++;
          final int featureTag = featureIdToTagTable[featureId];

          expectSuccess(ffs.setValue(featureTag, 1));
          expect(ffs.getValue(featureTag), 1);
          expect(ffs.size, numTags);
          expect(ffs.d.sso, isTrue);

          verifyFontFeatureSettings(ffs);
        }
      }

      // Remove fat tag/value data.
      for (int i = 0; i < fatTags.length; i++) {
        numTags--;

        expectSuccess(ffs.removeValue(fatTags[i]));
        expect(ffs.size, numTags);
        expect(ffs.d.sso, isTrue);

        verifyFontFeatureSettings(ffs);
      }

      // Remove bit tag/value data.
      for (int featureId = 0; featureId < kFeatureIdCount; featureId++) {
        if (hasBitId(featureId)) {
          numTags--;
          final int featureTag = featureIdToTagTable[featureId];

          expectSuccess(ffs.removeValue(featureTag));
          expect(ffs.size, numTags);
          expect(ffs.d.sso, isTrue);

          verifyFontFeatureSettings(ffs);
        }
      }

      expect(ffs.isEmpty, isTrue);
      expect(ffs, BLFontFeatureSettings());
    });

    test('SSO tag/value equality', () {
      final BLFontFeatureSettings ffsA = BLFontFeatureSettings();
      final BLFontFeatureSettings ffsB = BLFontFeatureSettings();

      // Assign bit tag/value data.
      for (int i = 0; i < kFeatureIdCount; i++) {
        final int featureId = i;
        if (hasBitId(featureId)) {
          final int featureTag = featureIdToTagTable[featureId];
          expectSuccess(ffsA.setValue(featureTag, 1));
          verifyFontFeatureSettings(ffsA);
        }
      }

      for (int i = 0; i < kFeatureIdCount; i++) {
        final int featureId = kFeatureIdCount - 1 - i;
        if (hasBitId(featureId)) {
          final int featureTag = featureIdToTagTable[featureId];
          expectSuccess(ffsB.setValue(featureTag, 1));
          verifyFontFeatureSettings(ffsB);
        }
      }

      expect(ffsA, ffsB);

      // Assign fat tag/value data.
      for (int i = 0; i < fatTags.length; i++) {
        expectSuccess(ffsA.setValue(fatTags[i], i));
        verifyFontFeatureSettings(ffsA);
      }

      for (int iRev = 0; iRev < fatTags.length; iRev++) {
        final int i = fatTags.length - 1 - iRev;
        expectSuccess(ffsB.setValue(fatTags[i], i));
        verifyFontFeatureSettings(ffsB);
      }

      expect(ffsA, ffsB);

      // Remove fat tag/value data.
      for (int i = 0; i < fatTags.length; i++) {
        expectSuccess(ffsA.removeValue(fatTags[i]));
        verifyFontFeatureSettings(ffsA);
      }

      for (int iRev = 0; iRev < fatTags.length; iRev++) {
        final int i = fatTags.length - 1 - iRev;
        expectSuccess(ffsB.removeValue(fatTags[i]));
        verifyFontFeatureSettings(ffsB);
      }

      expect(ffsA, ffsB);
    });

    test('Dynamic representation', () {
      final BLFontFeatureSettings ffs = BLFontFeatureSettings();

      for (int i = 0; i < kFeatureIdCount; i++) {
        final int featureId = kFeatureIdCount - 1 - i;
        final int featureTag = featureIdToTagTable[featureId];
        expectSuccess(ffs.setValue(featureTag, 1));
        expect(ffs.getValue(featureTag), 1);
        expect(ffs.size, i + 1);
        verifyFontFeatureSettings(ffs);
      }

      expect(ffs.d.sso, isFalse);

      for (int i = 0; i < kFeatureIdCount; i++) {
        final int featureId = kFeatureIdCount - 1 - i;
        final int featureTag = featureIdToTagTable[featureId];

        if (!hasBitId(featureId)) {
          expectSuccess(ffs.setValue(featureTag, 65535));
          expect(ffs.getValue(featureTag), 65535);
        } else {
          expectSuccess(ffs.setValue(featureTag, 0));
          expect(ffs.getValue(featureTag), 0);
        }

        verifyFontFeatureSettings(ffs);
      }

      expect(ffs.d.sso, isFalse);

      for (int i = 0; i < kFeatureIdCount; i++) {
        final int featureId = i;
        final int featureTag = featureIdToTagTable[featureId];

        expectSuccess(ffs.removeValue(featureTag));
        expect(ffs.getValue(featureTag), blFontFeatureInvalidValue);

        verifyFontFeatureSettings(ffs);
      }

      expect(ffs.isEmpty, isTrue);
      expect(ffs.size, 0);
      expect(ffs.d.sso, isFalse);
    });

    test('Dynamic tag/value equality', () {
      final BLFontFeatureSettings ffs1 = BLFontFeatureSettings();
      final BLFontFeatureSettings ffs2 = BLFontFeatureSettings();

      for (int i = 0; i < kFeatureIdCount; i++) {
        expectSuccess(ffs1.setValue(featureIdToTagTable[i], 1));
        expectSuccess(
            ffs2.setValue(featureIdToTagTable[kFeatureIdCount - 1 - i], 1));

        verifyFontFeatureSettings(ffs1);
        verifyFontFeatureSettings(ffs2);
      }

      expect(ffs1, ffs2);
    });

    test('Dynamic tag/value vs SSO tag/value equality', () {
      final BLFontFeatureSettings ffs1 = BLFontFeatureSettings();
      final BLFontFeatureSettings ffs2 = BLFontFeatureSettings();

      for (int i = 0; i < kFeatureIdCount; i++) {
        if (hasBitId(i)) {
          expectSuccess(ffs1.setValue(featureIdToTagTable[i], 1));
          expectSuccess(ffs2.setValue(featureIdToTagTable[i], 1));

          verifyFontFeatureSettings(ffs1);
          verifyFontFeatureSettings(ffs2);
        }
      }

      expect(ffs1, ffs2);

      // Make ffs1 go out of SSO mode.
      expectSuccess(ffs1.setValue(tag('aaaa'), 1000));
      expectSuccess(ffs1.removeValue(tag('aaaa')));
      expect(ffs1, ffs2);
      expect(ffs2, ffs1);

      // Make ffs2 go out of SSO mode.
      expectSuccess(ffs2.setValue(tag('aaaa'), 1000));
      expectSuccess(ffs2.removeValue(tag('aaaa')));
      expect(ffs1, ffs2);
      expect(ffs2, ffs1);
    });
  });
}

// bl::FontVariationSettings - Tests
// =================================

void verifyFontVariationSettings(BLFontVariationSettings ffs) {
  final BLFontVariationSettingsView view = BLFontVariationSettingsView();
  ffs.getView(view);

  if (view.size == 0) return;

  // Upstream never updates `prev_tag` here, so every tag is compared with
  // the first one - ported as is.
  final int prevTag = view[0].tag;
  for (int i = 1; i < view.size; i++) {
    expect(prevTag < view[i].tag, isTrue,
        reason: 'BLFontVariationSettings is corrupted - previous tag '
            '0x${prevTag.toRadixString(16)} is not less than current tag '
            '0x${view[i].tag.toRadixString(16)} at [$i]');
  }
}

void fontVariationSettingsTests() {
  test('font_variation_settings_allocation_strategy', () {
    final BLFontVariationSettings ffs = BLFontVariationSettings();
    int capacity = ffs.capacity;

    const int kNumItems = kUniqueTagCount ~/ 100;

    for (int i = 0; i < kNumItems; i++) {
      ffs.setValue(allocationTag(i), (i & 0xFFFF).toDouble());
      if (capacity != ffs.capacity) {
        // INFO("Capacity increased from %zu to %zu [ImplSize=%zu]\n", ...).
        capacity = ffs.capacity;
      }
    }

    verifyFontVariationSettings(ffs);
  });

  group('font_variation_settings', () {
    // These are not sorted on purpose - we want BLFontVariationSettings to
    // sort them.
    final List<int> ssoTags = <int>[tag('wght'), tag('ital'), tag('wdth')];

    final List<int> dynamicTags = <int>[
      tag('wght'),
      tag('ital'),
      tag('wdth'),
      tag('slnt'),
      tag('opsz'),
    ];

    test('SSO representation', () {
      final BLFontVariationSettings ffs = BLFontVariationSettings();

      expect(ffs.d.sso, isTrue);
      expect(ffs.isEmpty, isTrue);
      expect(ffs.size, 0);
      expect(ffs.capacity, BLFontVariationSettings.kSSOCapacity);

      // Getting an unknown tag should return invalid value.
      expect(Math.isNaN(ffs.getValue(tag('----'))), isTrue);

      for (int i = 0; i < ssoTags.length; i++) {
        expectSuccess(ffs.setValue(ssoTags[i], 1));
        expect(ffs.getValue(ssoTags[i]), 1.0);
        expect(ffs.size, i + 1);
        expect(ffs.d.sso, isTrue);
        verifyFontVariationSettings(ffs);
      }

      for (int i = 0; i < ssoTags.length; i++) {
        expectSuccess(ffs.setValue(ssoTags[i], 0));
        expect(ffs.getValue(ssoTags[i]), 0.0);
        expect(ffs.size, ssoTags.length);
        expect(ffs.d.sso, isTrue);
        verifyFontVariationSettings(ffs);
      }

      for (int i = 0; i < ssoTags.length; i++) {
        expectSuccess(ffs.removeValue(ssoTags[i]));
        expect(Math.isNaN(ffs.getValue(ssoTags[i])), isTrue);
        expect(ffs.size, ssoTags.length - i - 1);
        expect(ffs.d.sso, isTrue);
        verifyFontVariationSettings(ffs);
      }
    });

    test('SSO border cases', () {
      // First variation ids use R/I bits, which is used for reference
      // counted dynamic objects. What we want to test here is that this bit
      // is not checked when destroying SSO instances.
      final BLFontVariationSettings settings = BLFontVariationSettings();
      settings.setValue(variationIdToTagTable[0], 0.5);
      settings.setValue(variationIdToTagTable[1], 0.5);
      expect(settings.reset(), BLResultCode.kSuccess);
    });

    test('Dynamic representation', () {
      final BLFontVariationSettings ffs = BLFontVariationSettings();

      expect(ffs.d.sso, isTrue);
      expect(ffs.isEmpty, isTrue);
      expect(ffs.size, 0);
      expect(ffs.capacity, BLFontVariationSettings.kSSOCapacity);

      // Getting an unknown tag should return invalid value.
      expect(Math.isNaN(ffs.getValue(tag('----'))), isTrue);

      for (int i = 0; i < dynamicTags.length; i++) {
        expectSuccess(ffs.setValue(dynamicTags[i], 1));
        expect(ffs.getValue(dynamicTags[i]), 1.0);
        expect(ffs.size, i + 1);
        verifyFontVariationSettings(ffs);
      }

      expect(ffs.d.sso, isFalse);

      for (int i = 0; i < dynamicTags.length; i++) {
        expectSuccess(ffs.setValue(dynamicTags[i], 0));
        expect(ffs.getValue(dynamicTags[i]), 0.0);
        expect(ffs.size, dynamicTags.length);
        verifyFontVariationSettings(ffs);
      }

      expect(ffs.d.sso, isFalse);

      for (int i = 0; i < dynamicTags.length; i++) {
        expectSuccess(ffs.removeValue(dynamicTags[i]));
        expect(Math.isNaN(ffs.getValue(dynamicTags[i])), isTrue);
        expect(ffs.size, dynamicTags.length - i - 1);
        verifyFontVariationSettings(ffs);
      }

      expect(ffs.d.sso, isFalse);
    });

    test('Equality', () {
      final BLFontVariationSettings ffs1 = BLFontVariationSettings();
      final BLFontVariationSettings ffs2 = BLFontVariationSettings();

      for (int i = 0; i < ssoTags.length; i++) {
        expectSuccess(ffs1.setValue(ssoTags[i], 1));
        expectSuccess(ffs2.setValue(ssoTags[ssoTags.length - i - 1], 1));
      }

      expect(ffs1.equals(ffs2), isTrue);

      // Make ffs1 go out of SSO mode.
      expectSuccess(ffs1.setValue(tag('aaaa'), 1));
      expectSuccess(ffs1.removeValue(tag('aaaa')));
      expect(ffs1.equals(ffs2), isTrue);

      // Make ffs2 go out of SSO mode.
      expectSuccess(ffs2.setValue(tag('aaaa'), 1));
      expectSuccess(ffs2.removeValue(tag('aaaa')));
      expect(ffs1.equals(ffs2), isTrue);
    });
  });
}

// bl::FontTagData - Tests
// =======================

void verifyTags(
    String category, List<int> tags, int count, int Function(int) tagToId) {
  if (count == 0) return;

  // Verifying whether the tag data is sorted.
  int prev = tags[0];
  for (int i = 1; i < count; i++) {
    expect(prev < tags[i], isTrue, reason: '$category tag data not sorted');
    prev = tags[i];
  }

  // Verifying whether the tag to id translation is correct.
  for (int i = 0; i < count; i++) {
    final int id = tagToId(tags[i]);
    expect(id, i, reason: '$category tag to id');
  }
}

void fontTagDataTests() {
  test('fonttagdata_ids', () {
    verifyTags('table_id', tableIdToTagTable, kTableIdCount, tableTagToId);
    verifyTags('script_id', scriptIdToTagTable, kScriptIdCount, scriptTagToId);
    verifyTags(
        'language_id', languageIdToTagTable, kLanguageIdCount, languageTagToId);
    verifyTags(
        'feature_id', featureIdToTagTable, kFeatureIdCount, featureTagToId);
    verifyTags(
        'baseline_id', baselineIdToTagTable, kBaselineIdCount, baselineTagToId);
    verifyTags('variation_id', variationIdToTagTable, kVariationIdCount,
        variationTagToId);
  });

  test('font_tag_data_info', () {
    // Make sure that feature_bit_id_to_feature_id_table contains a correct
    // reverse mapping.
    for (int bitId = 0; bitId < 32; bitId++) {
      final int bitIdToFeatureId = featureBitIdToFeatureIdTable[bitId];
      final int featureIdToBitId = featureInfoTable(bitIdToFeatureId).bitId;

      expect(featureIdToBitId, bitId,
          reason: 'FeatureInfoTable and FeatureBitIdToFeatureIdTable mismatch'
              ' - bit_id($bitId != $featureIdToBitId)'
              ' (feature_id=$bitIdToFeatureId))');
    }
  });
}

// bl::Font - Tests
// ================

void fontTests() {
  test('font', () {
    final BLFontData fontData = BLFontData();
    final BLFontFace fontFace = BLFontFace();

    // Testing creation of BLFontData from raw buffer.
    expectSuccess(fontData.createFromData(
        File('test/data/fonts/ABeeZee-Regular.ttf').readAsBytesSync()));
    expectSuccess(fontFace.createFromData(fontData, 0));

    // Testing retrieving unicode character coverage from BLFontFace.
    final BLBitSet characterCoverage = BLBitSet();
    expectSuccess(fontFace.getCharacterCoverage(characterCoverage));

    // The font provides 252 characters - verify at least this.
    final int cardinality = characterCoverage.cardinality;
    expect(cardinality, 252);
  });
}

void main() {
  fontFeatureSettingsTests();
  fontVariationSettingsTests();
  fontTagDataTests();
  fontTests();
}
