// Port of blend2d/core/string_test.cpp.

import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/string.dart';
import 'package:test/test.dart';

const int kSuccess = BLResultCode.kSuccess;

int _c(String s) => s.codeUnitAt(0);

void verifyString(BLString s) {
  final int size = StringInternal.getSize(s);
  final Uint8List data = StringInternal.getData(s);

  expect(data[size], 0, reason: "BLString's data is not null terminated");
  if (s.d.sso) {
    for (int i = size; i < BLString.kSSOCapacity; i++) {
      expect(data[i], 0,
          reason: "BLString's SSO data is invalid - found non-null character "
              'at [$i], after string size $size');
    }
  }
}

void main() {
  test('string_allocation_strategy', () {
    // Upstream appends 10M characters and only logs capacity changes; the
    // port checks the same growth with 1M characters (test time).
    final BLString s = BLString();
    const int kNumItems = 1000000;
    int capacity = s.capacity;
    final List<int> capacities = <int>[capacity];

    for (int i = 0; i < kNumItems; i++) {
      final int c = _c('a') + (i % (_c('z') - _c('a')));
      s.appendChar(c);
      if (capacity != s.capacity) {
        capacity = s.capacity;
        capacities.add(capacity);
      }
    }
    expect(s.size, kNumItems);
    // Growth: SSO -> power of 2 impl sizes (minus the impl header and the
    // null terminator) up to BL_ALLOC_GROW_LIMIT.
    expect(capacities.take(4), <int>[14, 47, 111, 239]);
  });

  test('SSO representation', () {
    final BLString s = BLString();
    for (int i = 0; i < BLString.kSSOCapacity; i++) {
      final int c = _c('a') + i;
      expect(s.appendChar(c), kSuccess);
      expect(s.d.sso, isTrue);
      expect(s.d.u8[i], c);
      verifyString(s);
    }
  });

  test('Assignment and comparison', () {
    final BLString s = BLString();
    expect(s.assignChar(_c('b')), kSuccess);
    verifyString(s);
    expect(s.size, 1);
    expect(s[0], _c('b'));
    expect(s.equals('b'), isTrue);
    expect(s.equalsData(Uint8List.fromList('b'.codeUnits), 1), isTrue);

    Uint8List z(String t) => Uint8List.fromList(<int>[...t.codeUnits, 0]);

    expect(s.compare(z('a')), greaterThan(0));
    expect(s.compare('a'), greaterThan(0));
    expect(s.compare(z('a?')), greaterThan(0));
    expect(s.compare('a?'), greaterThan(0));
    expect(s.compare(z('b')), 0);
    expect(s.compare('b'), 0);
    expect(s.compare(z('b?')), lessThan(0));
    expect(s.compare('b?'), lessThan(0));
    expect(s.compare(z('c')), lessThan(0));
    expect(s.compare('c'), lessThan(0));
    expect(s.compare(z('c?')), lessThan(0));
    expect(s.compare('c?'), lessThan(0));

    expect(s.assignChar(_c('b'), 4), kSuccess);
    verifyString(s);
    expect(s.size, 4);
    expect(s[0], _c('b'));
    expect(s[1], _c('b'));
    expect(s[2], _c('b'));
    expect(s[3], _c('b'));
    expect(s.equals(z('bbbb')), isTrue);
    expect(s.equals('bbbb'), isTrue);
    expect(s.compare(z('bbbb')), 0);
    expect(s.compare('bbbb'), 0);
    expect(s.compare(z('bbba')), greaterThan(0));
    expect(s.compare('bbba'), greaterThan(0));
    expect(s.compare(z('bbbc')), lessThan(0));
    expect(s.compare('bbbc'), lessThan(0));

    expect(s.assign(z('abc')), kSuccess);
    verifyString(s);
    expect(s.size, 3);
    expect(s[0], _c('a'));
    expect(s[1], _c('b'));
    expect(s[2], _c('c'));
    expect(s.equals(z('abc')), isTrue);
    expect(s.equals('abc'), isTrue);
  });

  test('String manipulation', () {
    final BLString s = BLString();
    expect(s.assign('abc'), kSuccess);
    verifyString(s);

    expect(s.append('xyz'), kSuccess);
    verifyString(s);
    expect(s.equals('abcxyz'), isTrue);

    expect(s.insert(2, s.view()), kSuccess);
    verifyString(s);
    expect(s.equals('ababcxyzcxyz'), isTrue);

    expect(s.removeRange(BLRange(1, 11)), kSuccess);
    verifyString(s);
    expect(s.equals('az'), isTrue);

    expect(s.insert(1, s.view()), kSuccess);
    verifyString(s);
    expect(s.equals('aazz'), isTrue);

    expect(s.insert(1, 'xxx'), kSuccess);
    verifyString(s);
    expect(s.equals('axxxazz'), isTrue);

    expect(s.removeRange(BLRange(4, 6)), kSuccess);
    verifyString(s);
    expect(s.equals('axxxz'), isTrue);

    BLString x = BLString.copy(s);
    expect(s.insert(3, 'INSERTED'), kSuccess);
    verifyString(s);
    expect(s.equals('axxINSERTEDxz'), isTrue);

    x.assign(s);
    verifyString(x);

    expect(s.removeRange(BLRange(1, 11)), kSuccess);
    verifyString(s);
    expect(s.equals('axz'), isTrue);

    expect(s.insert(3, 'APPENDED'), kSuccess);
    verifyString(s);
    expect(s.equals('axzAPPENDED'), isTrue);

    expect(s.reserve(1024), kSuccess);
    expect(s.capacity, greaterThanOrEqualTo(1024));
    expect(s.shrink(), kSuccess);
    expect(s.capacity, lessThan(1024));
    x = BLString();
    expect(x.isEmpty, isTrue);
  });

  test('String formatting', () {
    final BLString s = BLString();
    expect(s.assignFormat('%d', <Object?>[1000]), kSuccess);
    expect(s.equals('1000'), isTrue);
  });

  test('String search', () {
    final BLString s = BLString();
    expect(s.assign('abcdefghijklmnop-ponmlkjihgfedcba'), kSuccess);
    expect(s.indexOf(_c('a')), 0);
    expect(s.indexOf(_c('a'), 1), 32);
    expect(s.indexOf(_c('b')), 1);
    expect(s.indexOf(_c('b'), 1), 1);
    expect(s.indexOf(_c('b'), 2), 31);
    expect(s.lastIndexOf(_c('b')), 31);
    expect(s.lastIndexOf(_c('b'), 30), 1);
    expect(s.indexOf(_c('z')), blSizeMax);
    expect(s.indexOf(_c('z'), blSizeMax), blSizeMax);
    expect(s.lastIndexOf(_c('z')), blSizeMax);
    expect(s.lastIndexOf(_c('z'), 0), blSizeMax);
    expect(s.lastIndexOf(_c('z'), blSizeMax), blSizeMax);
  });
}
